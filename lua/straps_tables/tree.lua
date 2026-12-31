local M = {}

M.max_lines_total = 64 * 1024 * 1024

local text = require("straps_tables.text")
local refs = require("straps_tables.refs")
local uris = require("straps_tables.uri")
local uv = vim.uv or vim.loop

local TOP_KEYS = { nodes = true, source = true, title = true, split = true, unit = true }
local NODE_KEYS = { id = true, parent = true, label = true, value = true, ref = true }
local TABULAR_KEYS = { format = true, path = true, bufnr = true, start_line = true, end_line = true,
  id = true, parent = true, label = true, value = true, path_column = true, line_column = true }
local FILES_KEYS = { path = true, depth = true, measure = true, hidden = true }
local MAX_LINES_BYTES = 4 * 1024 * 1024

local BAR_CELLS = 16
local EIGHTHS = { "", "▏", "▎", "▍", "▌", "▋", "▊", "▉" }

local function array(t)
  return type(t) == "table" and vim.islist(t)
end

local function known(t, allowed, what)
  for key in pairs(t) do
    if not allowed[key] then return nil, what .. " has unknown key " .. tostring(key) end
  end
  return true
end

local function integer_in(v, low, high)
  return type(v) == "number" and v % 1 == 0 and v >= low and v <= high
end

local function finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function key_of(v)
  if type(v) ~= "number" then return v end
  if v ~= v or math.abs(v) == math.huge or (v % 1 == 0 and math.abs(v) >= 2 ^ 53) then return false end
  return require("straps.tabular").number_text(v)
end

local function ref_of(raw, what)
  if raw == nil then return nil end
  if type(raw) ~= "table" or vim.islist(raw) then return nil, what .. ".ref must be an object" end
  local ok, err = known(raw, { path = true, line = true }, what .. ".ref")
  if not ok then return nil, err end
  if type(raw.path) ~= "string" or raw.path == "" or text.has_control(raw.path) then
    return nil, what .. ".ref.path must be a non-empty single-line string"
  end
  if not integer_in(raw.line, 1, 2147483647) then return nil, what .. ".ref.line must be an integer from 1" end
  return { path = refs.absolute(raw.path), line = raw.line }
end

local function shown_id(id)
  return vim.fn.strcharpart((text.sanitize(id:sub(1, 240))), 0, 60)
end

local function build(list, config, notes, pace)
  if #list == 0 then return nil, "the tree has no nodes" end
  if #list > config.max_nodes then
    return nil, ("the tree has %d nodes; max_nodes is %d"):format(#list, config.max_nodes)
  end
  local by_id, replaced = {}, 0
  for i, n in ipairs(list) do
    if not pace() then return nil, "cancelled" end
    if by_id[n.id] then return nil, ("node %d: duplicate id %s"):format(i, shown_id(n.id)) end
    local label, changed = text.sanitize((n.label ~= nil and tostring(n.label):find("%S")) and n.label or n.id)
    if changed then replaced = replaced + 1 end
    n.label = label:find("%S") and label or "?"
    n.children = {}
    n.index = i
    if n.value == 0 then n.value = 0 end
    by_id[n.id] = n
  end
  local roots = {}
  for i, n in ipairs(list) do
    if n.parent == nil then
      roots[#roots + 1] = n
    else
      local parent = by_id[n.parent]
      if not parent then return nil, ("node %d: unknown parent %s"):format(i, vim.inspect(shown_id(n.parent))) end
      parent.children[#parent.children + 1] = n
    end
  end
  local visited, depth_max = {}, 0
  local function walk(n, depth)
    if depth > config.max_depth then return nil, ("the tree is deeper than max_depth %d"):format(config.max_depth) end
    visited[n] = true
    n.depth = depth
    depth_max = math.max(depth_max, depth)
    local sum, any = 0, false
    for _, c in ipairs(n.children) do
      local ok, err = walk(c, depth + 1)
      if not ok then return nil, err end
      if c.total then sum = sum + c.total; any = true end
    end
    if n.value ~= nil then
      n.total = n.value
      if any and n.value < sum - 1e-9 * math.max(math.abs(sum), math.abs(n.value)) then n.short = true end
    elseif any then
      n.total = sum
      n.derived = true
    end
    if (any and (sum ~= sum or math.abs(sum) == math.huge)) or (n.total and (n.total ~= n.total or math.abs(n.total) == math.huge)) then
      return nil, ("the values under %s add up past the largest number"):format(shown_id(n.id))
    end
    return true
  end
  for _, r in ipairs(roots) do
    local ok, err = walk(r, 1)
    if not ok then return nil, err end
  end
  for _, n in ipairs(list) do
    if not visited[n] then return nil, "parent cycle through " .. shown_id(n.id) end
  end
  local short = 0
  for _, n in ipairs(list) do
    if n.short then short = short + 1 end
  end
  if short > 0 then notes[#notes + 1] = ("%d nodes have a value below their children's sum (marked !)"):format(short) end
  if replaced > 0 then notes[#notes + 1] = ("%d labels had control or unprintable characters replaced"):format(replaced) end
  return { roots = roots, nodes = list, depth = depth_max }
end

local function direct(nodes)
  if not array(nodes) then return nil, "nodes must be an array, or give a source" end
  local out = {}
  for i, raw in ipairs(nodes) do
    local what = ("nodes[%d]"):format(i)
    if type(raw) ~= "table" or vim.islist(raw) then return nil, what .. " must be an object" end
    local ok, err = known(raw, NODE_KEYS, what)
    if not ok then return nil, err end
    local id = key_of(raw.id)
    if type(id) ~= "string" or id == "" then return nil, what .. ".id must be a non-empty string" end
    local parent = raw.parent
    if parent == vim.NIL then parent = nil end
    parent = key_of(parent)
    if parent ~= nil and (type(parent) ~= "string" or parent == "") then return nil, what .. ".parent must be a non-empty string" end
    local label, value, raw_ref = raw.label, raw.value, raw.ref
    if label == vim.NIL then label = nil end
    if value == vim.NIL then value = nil end
    if raw_ref == vim.NIL then raw_ref = nil end
    if label ~= nil and type(label) ~= "string" then return nil, what .. ".label must be a string" end
    if value ~= nil and not finite(value) then return nil, what .. ".value must be a finite number" end
    local ref
    ref, err = ref_of(raw_ref, what)
    if err then return nil, err end
    out[i] = { id = id, parent = parent, label = label, value = value, ref = ref }
  end
  return out
end

local function tabular_source(s, notes, pace)
  local ok, err = known(s, TABULAR_KEYS, "source")
  if not ok then return nil, err end
  local has_tabular, tabular = pcall(require, "straps.tabular")
  if not has_tabular then
    package.loaded["straps.tabular"] = nil
    return nil, "source requires a straps revision with straps.tabular"
  end
  for _, key in ipairs({ "id", "parent" }) do
    if not tabular.column_name(s[key]) then return nil, "source." .. key .. " must name a column" end
  end
  for _, key in ipairs({ "label", "value", "path_column", "line_column" }) do
    if s[key] ~= nil and not tabular.column_name(s[key]) then return nil, "source." .. key .. " must name a column" end
  end
  if (s.path_column == nil) ~= (s.line_column == nil) then
    return nil, "source.path_column and source.line_column go together"
  end
  local rows, origin, columns = tabular.read(s)
  if not rows then return nil, origin end
  for _, key in ipairs({ "id", "parent", "label", "value", "path_column", "line_column" }) do
    if s[key] ~= nil and not vim.tbl_contains(columns, s[key]) then
      return nil, ("source has no column %s"):format(vim.inspect(s[key]))
    end
  end
  notes[#notes + 1] = ("source: %s (%d rows)"):format(origin, #rows)
  local out = {}
  for i, row in ipairs(rows) do
    if not pace() then return nil, "cancelled" end
    local id = key_of(row[s.id])
    if id == false then
      return nil, ("row %d column %s holds a number that cannot be kept exact; write it as a string"):format(i, s.id)
    end
    if type(id) ~= "string" or id == "" then return nil, ("row %d column %s must be a non-empty value"):format(i, s.id) end
    local parent = key_of(row[s.parent])
    if parent == false then
      return nil, ("row %d column %s holds a number that cannot be kept exact; write it as a string"):format(i, s.parent)
    end
    if parent == vim.NIL or (type(parent) == "string" and not parent:find("%S")) then parent = nil end
    if parent ~= nil and type(parent) ~= "string" then return nil, ("row %d column %s must be text"):format(i, s.parent) end
    local value
    if s.value ~= nil then
      local cell = row[s.value]
      if cell ~= nil and cell ~= vim.NIL and not (type(cell) == "string" and not cell:find("%S")) then
        value = tabular.number(cell, type(cell) == "string")
        if not value then return nil, ("row %d column %s must be a finite number"):format(i, s.value) end
      end
    end
    local label
    if s.label ~= nil then
      label = row[s.label]
      if type(label) == "number" then label = tabular.number_text(label) end
      if type(label) ~= "string" then label = nil end
    end
    local ref
    if s.path_column then
      local p, l = row[s.path_column], row[s.line_column]
      if type(l) == "string" then l = l:match("^%s*(%d+)%s*$") and tonumber(l) or l end
      local has_p = type(p) == "string" and p:find("%S")
      local has_l = l ~= nil and l ~= vim.NIL and not (type(l) == "string" and not l:find("%S"))
      if has_p or has_l then
        if not has_p or text.has_control(p) then
          return nil, ("row %d column %s must be a single-line path"):format(i, s.path_column)
        end
        if not integer_in(l, 1, 2147483647) then
          return nil, ("row %d column %s must be a line number from 1"):format(i, s.line_column)
        end
        ref = { path = refs.absolute(p), line = l }
      end
    end
    out[i] = { id = id, parent = parent, label = label, value = value, ref = ref }
  end
  return out
end

local SYMBOL_KINDS = vim.lsp.protocol.SymbolKind

local function position(range, key)
  local p = type(range) == "table" and range[key] or nil
  if type(p) == "table" and integer_in(p.line, 0, 2147483646) then return p end
end

local function lsp_symbols(s, ctx, config, notes, pace)
  if type(s) ~= "table" or vim.islist(s) then return nil, "source.lsp_symbols must be an object" end
  local ok, err = known(s, { path = true }, "source.lsp_symbols")
  if not ok then return nil, err end
  if type(s.path) ~= "string" or s.path == "" or s.path:find("[%z\n\r]") then
    return nil, "source.lsp_symbols.path must be a non-empty single-line string"
  end
  if type(ctx) ~= "table" or type(ctx.await) ~= "function" then
    return nil, "lsp_symbols requires an asynchronous Straps context"
  end
  local lsp = require("straps_tables.lsp")
  local buf, load_err = lsp.loaded_buf(s.path)
  if not buf then return nil, load_err end
  local client, live = lsp.wait_client(ctx, buf, "documentSymbolProvider")
  if lsp.cancelled(ctx) then return nil, "cancelled" end
  if not client then
    if live == 0 then return nil, "no LSP client attached to " .. s.path .. " yet; if a server is starting, retry in a few seconds" end
    return nil, "no attached LSP server supports document symbols"
  end
  local result, rerr = lsp.request(ctx, client, buf, "textDocument/documentSymbol",
    { textDocument = { uri = uris.from_buf(buf) } })
  if not result then return nil, rerr == "cancelled" and rerr or ("documentSymbol " .. rerr) end
  if not vim.islist(result) then return nil, "documentSymbol returned a malformed result" end
  if #result == 0 then return nil, "the server returned no symbols for " .. s.path end
  for _, sym in ipairs(result) do
    if type(sym) ~= "table" then return nil, "documentSymbol returned a malformed result" end
    if sym.location ~= nil then
      return nil, "the server returned flat SymbolInformation; show_tree needs hierarchical DocumentSymbol results"
    end
  end
  local path = vim.api.nvim_buf_get_name(buf)
  local out, truncated, stopped = {}, 0, false
  local function drop(sym)
    if stopped or not pace() then stopped = true; return end
    truncated = truncated + 1
    for _, child in ipairs(type(sym.children) == "table" and sym.children or {}) do
      if type(child) == "table" then drop(child) end
    end
  end
  local function add(sym, parent)
    if stopped or not pace() then stopped = true; return end
    if #out >= config.max_nodes then drop(sym); return end
    local id = tostring(#out + 1)
    local start, stop = position(sym.range, "start"), position(sym.range, "end")
    local lines = (start and stop and stop.line >= start.line) and (stop.line - start.line + 1) or nil
    local kind = SYMBOL_KINDS[sym.kind]
    local name = type(sym.name) == "string" and sym.name or "?"
    local pos = position(sym.selectionRange, "start") or start
    out[#out + 1] = {
      id = id, parent = parent, value = lines,
      label = kind and ("%s %s"):format(name, kind) or name,
      ref = pos and { path = path, line = pos.line + 1 } or nil,
    }
    for _, child in ipairs(type(sym.children) == "table" and sym.children or {}) do
      if type(child) == "table" then add(child, id) end
    end
  end
  for _, sym in ipairs(result) do
    if type(sym) == "table" then add(sym, nil) end
  end
  if stopped then return nil, "cancelled" end
  notes[#notes + 1] = "source: lsp document symbols, values in lines"
  if truncated > 0 then notes[#notes + 1] = ("truncated at max_nodes %d, %d symbols not drawn"):format(config.max_nodes, truncated) end
  return out, "lines"
end

local function count_lines(path, budget)
  local f = io.open(path, "rb")
  if not f then return nil, 0, false end
  local data = f:read(math.min(MAX_LINES_BYTES + 1, budget + 1)) or ""
  f:close()
  if #data > budget then return nil, #data, true end
  if #data > MAX_LINES_BYTES then return nil, #data, false end
  local _, n = data:gsub("\n", "")
  if #data > 0 and data:sub(-1) ~= "\n" then n = n + 1 end
  return n, #data
end

local function files(s, config, notes, pace)
  if type(s) ~= "table" or vim.islist(s) then return nil, "source.files must be an object" end
  local ok, err = known(s, FILES_KEYS, "source.files")
  if not ok then return nil, err end
  if type(s.path) ~= "string" or s.path == "" or s.path:find("[%z\n\r]") then
    return nil, "source.files.path must be a non-empty single-line string"
  end
  if s.depth ~= nil and not integer_in(s.depth, 1, 8) then return nil, "source.files.depth must be an integer from 1 to 8" end
  local measure = s.measure or "bytes"
  if measure ~= "bytes" and measure ~= "lines" and measure ~= "files" then
    return nil, 'source.files.measure must be "bytes", "lines" or "files"'
  end
  if s.hidden ~= nil and type(s.hidden) ~= "boolean" then return nil, "source.files.hidden must be a boolean" end
  local depth = s.depth or 3
  local root = refs.absolute(s.path)
  local st = uv.fs_stat(root)
  if not st or st.type ~= "directory" then return nil, "source.files.path must be a directory: " .. s.path end
  local out, truncated, skipped, unread, unmeasured, budget, over_budget, stopped = {}, 0, 0, 0, 0, M.max_lines_total, 0, false
  local function add(node)
    if #out >= config.max_nodes then return false end
    out[#out + 1] = node
    return true
  end
  local function cut(dir_node, remaining)
    truncated = truncated + remaining
    if not dir_node.label:find(" …$") then dir_node.label = dir_node.label .. " …" end
  end
  local function walk(dir, dir_node, level)
    local id = dir_node.id
    local handle = uv.fs_scandir(dir)
    if not handle then unread = unread + 1; return end
    local entries = {}
    while true do
      local name, kind = uv.fs_scandir_next(handle)
      if not name then break end
      if s.hidden or name:sub(1, 1) ~= "." then entries[#entries + 1] = { name = name, kind = kind } end
    end
    table.sort(entries, function(a, b) return a.name < b.name end)
    for index, e in ipairs(entries) do
      if stopped or not pace() then stopped = true; return end
      if #out >= config.max_nodes then cut(dir_node, #entries - index + 1); return end
      local full = dir .. "/" .. e.name
      local child = id .. "/" .. e.name
      local lst = uv.fs_lstat(full)
      local kind = lst and lst.type or e.kind
      if kind == "directory" then
        local descend = level < depth
        if not descend then unmeasured = unmeasured + 1 end
        local node = { id = child, parent = id, label = e.name .. "/" .. (descend and "" or " …") }
        add(node)
        if descend then walk(full, node, level + 1) end
      else
        local value, label = nil, e.name
        if kind == "link" then
          label = e.name .. " → " .. (uv.fs_readlink(full) or "?")
          value = measure == "files" and 1 or (measure == "bytes" and lst and lst.size or nil)
        elseif measure == "bytes" then
          value = lst and lst.size or nil
        elseif measure == "files" then
          value = 1
        elseif kind == "file" then
          local read, over
          value, read, over = count_lines(full, budget)
          budget = over and 0 or budget - read
          if over then over_budget = over_budget + 1 elseif not value then skipped = skipped + 1 end
        end
        local ref = kind == "file" and { path = full, line = 1 } or nil
        add({ id = child, parent = id, label = label, value = value, ref = ref })
      end
    end
  end
  local top = { id = ".", label = (refs.shown(root):gsub("/$", "")) .. "/" }
  add(top)
  walk(root, top, 1)
  if stopped then return nil, "cancelled" end
  notes[#notes + 1] = ("source: files under %s, depth %d, values in %s"):format(refs.shown(root), depth, measure)
  if truncated > 0 then notes[#notes + 1] = ("truncated at max_nodes %d, %d entries not drawn in the directories marked …, whose undrawn subdirectories were not read"):format(config.max_nodes, truncated) end
  if skipped > 0 then notes[#notes + 1] = ("%d files over 4 MiB or unreadable have no line count"):format(skipped) end
  if over_budget > 0 then notes[#notes + 1] = ("%d files after the first 64 MiB read have no line count"):format(over_budget) end
  if unread > 0 then notes[#notes + 1] = ("%d directories could not be read"):format(unread) end
  if unmeasured > 0 then notes[#notes + 1] = ("%d directories at the depth limit have no value and are left out of their parents' totals"):format(unmeasured) end
  return out, measure == "bytes" and "B" or measure
end

function M.normalize(input, ctx, config)
  local pace = require("straps_tables.pace").new(ctx)
  if type(input) ~= "table" then return nil, "input must be an object" end
  local ok, err = known(input, TOP_KEYS, "input")
  if not ok then return nil, err end
  local title
  title, err = text.title(input.title)
  if err then return nil, err end
  if input.split ~= nil and input.split ~= "vertical" and input.split ~= "horizontal" then
    return nil, 'split must be "vertical" or "horizontal"'
  end
  if input.unit ~= nil and (type(input.unit) ~= "string" or input.unit == "" or text.has_control(input.unit) or text.width(input.unit) > 20) then
    return nil, "unit must be a non-empty single-line string of at most 20 cells"
  end
  local notes, list, unit, kind = {}, nil, input.unit, "nodes"
  if input.source ~= nil then
    if input.nodes ~= nil then return nil, "source cannot be combined with nodes" end
    local s = input.source
    if type(s) ~= "table" or vim.islist(s) then return nil, "source must be an object" end
    local default_unit
    if s.lsp_symbols ~= nil or s.files ~= nil then
      local name = s.lsp_symbols ~= nil and "lsp_symbols" or "files"
      if next(s, nil) ~= name or next(s, name) ~= nil then return nil, ("source.%s must be the only key in source"):format(name) end
      if name == "lsp_symbols" then
        list, default_unit = lsp_symbols(s.lsp_symbols, ctx, config, notes, pace)
      else
        list, default_unit = files(s.files, config, notes, pace)
      end
      kind = name
    else
      list, default_unit = tabular_source(s, notes, pace)
      kind = s.format
    end
    if not list then return nil, default_unit end
    if unit == nil and type(default_unit) == "string" then unit = default_unit end
  else
    list, err = direct(input.nodes)
    if not list then return nil, err end
  end
  local tree
  tree, err = build(list, config, notes, pace)
  if not tree then return nil, err end
  return { title = title, split = input.split, unit = unit, tree = tree, notes = notes, kind = kind }
end

local function format_value(v, unit)
  local s
  if v % 1 == 0 and math.abs(v) < 1e15 then
    s = ("%d"):format(v)
  elseif math.abs(v) >= 0.01 and math.abs(v) < 1e15 then
    s = ("%.2f"):format(v)
  else
    s = ("%.3g"):format(v)
  end
  if unit and unit ~= "" then s = s .. " " .. unit end
  return s
end

local function bar(fraction)
  if not fraction or fraction <= 0 then return string.rep(" ", BAR_CELLS) end
  fraction = math.min(fraction, 1)
  local eighths = math.floor(fraction * BAR_CELLS * 8 + 0.5)
  local full, part = math.floor(eighths / 8), eighths % 8
  local s = string.rep("█", full) .. EIGHTHS[part + 1]
  return s .. string.rep(" ", BAR_CELLS - full - (part > 0 and 1 or 0))
end

local function ordered(children, by_value)
  if not by_value then return children end
  local out = vim.list_extend({}, children)
  table.sort(out, function(a, b)
    local va, vb = a.total, b.total
    if (va == nil) ~= (vb == nil) then return va ~= nil end
    if va == nil or va == vb then return a.index < b.index end
    return va > vb
  end)
  return out
end

function M.render(spec, state, config)
  local rows = {}
  local function walk(n, prefix, last, siblings_max, parent_total, is_root)
    local guide = is_root and "" or (prefix .. (last and "└─ " or "├─ "))
    rows[#rows + 1] = { node = n, guide = guide, siblings_max = siblings_max, parent_total = parent_total }
    local kids = ordered(n.children, state.by_value)
    local max, negative = 0, false
    for _, c in ipairs(kids) do
      if c.total and c.total > max then max = c.total end
      if c.total and c.total < 0 then negative = true end
    end
    local child_prefix = is_root and "" or (prefix .. (last and "   " or "│  "))
    for i, c in ipairs(kids) do walk(c, child_prefix, i == #kids, max, (not negative) and n.total or nil, false) end
  end
  local roots = ordered(spec.tree.roots, state.by_value)
  local root_max = 0
  for _, r in ipairs(roots) do
    if r.total and r.total > root_max then root_max = r.total end
  end
  for _, r in ipairs(roots) do walk(r, "", true, root_max, nil, true) end
  local label_w, value_w = 0, 0
  for _, row in ipairs(rows) do
    row.label = text.truncate(row.node.label, config.max_label_width)
    row.left = row.guide .. row.label .. (row.node.short and " !" or "")
    label_w = math.max(label_w, text.width(row.left))
    row.value = row.node.total and format_value(row.node.total, spec.unit) or ""
    value_w = math.max(value_w, text.width(row.value))
  end
  local lines, spans, regions, ranges = {}, {}, {}, {}
  for i, row in ipairs(rows) do
    local n = row.node
    local r = i - 1
    local left = text.pad(row.left, label_w)
    local value = text.pad(row.value, value_w, true)
    local line = left .. "  " .. value
    if n.total and row.siblings_max then
      local b = bar(row.siblings_max > 0 and n.total / row.siblings_max or 0)
      local bar_start = #line + 2
      line = line .. "  " .. b
      spans[#spans + 1] = { row = r, col_start = bar_start, col_end = bar_start + #b, group = "StrapsTreeBar" }
      if row.parent_total and row.parent_total > 0 then line = line .. "  " .. ("%5.1f%%"):format(100 * n.total / row.parent_total) end
    end
    line = text.trim_end(line)
    if #row.guide > 0 then spans[#spans + 1] = { row = r, col_start = 0, col_end = #row.guide, group = "StrapsTreeGuide" } end
    local label_start = #row.guide
    local label_end = label_start + #row.label
    if label_end > label_start then
      spans[#spans + 1] = { row = r, col_start = label_start, col_end = label_end,
        group = n.ref and "StrapsTreeRef" or (#n.children > 0 and "StrapsTreeParent" or "StrapsTreeLeaf") }
    end
    if n.short then spans[#spans + 1] = { row = r, col_start = label_end + 1, col_end = label_end + 2, group = "StrapsTreeWarn" } end
    if n.derived and #row.value > 0 then
      local vs = #left + 2
      spans[#spans + 1] = { row = r, col_start = vs, col_end = vs + #value, group = "StrapsTreeDerived" }
    end
    regions[#regions + 1] = { row = r, col_start = 0, col_end = math.max(#line, 1), node = n }
    lines[i] = line
    n.row = r
  end
  for _, row in ipairs(rows) do
    local n = row.node
    if #n.children > 0 then
      local last = n
      while #last.children > 0 do
        local kids = ordered(last.children, state.by_value)
        last = kids[#kids]
      end
      ranges[#ranges + 1] = { n.row + 1, last.row + 1, n.depth, n.id }
    end
  end
  table.sort(ranges, function(a, b) return a[3] > b[3] end)
  return { lines = lines, spans = spans, regions = regions, folds = ranges, shown = #rows }
end

function M.caption(spec, state)
  local parts = {}
  if spec.title then parts[#parts + 1] = spec.title end
  parts[#parts + 1] = ("%d nodes"):format(#spec.tree.nodes)
  parts[#parts + 1] = state.by_value and "children by value" or "children in input order"
  return table.concat(parts, " · ")
end

function M.inspect(spec, region)
  local n = region.node
  local parts = { n.label }
  if n.total then
    parts[#parts + 1] = format_value(n.total, spec.unit) .. (n.derived and " (sum of children)" or "")
  end
  if n.short then parts[#parts + 1] = "below its children's sum" end
  if n.ref then parts[#parts + 1] = ("%s:%d"):format(refs.shown(n.ref.path), n.ref.line) end
  return table.concat(parts, " · ")
end

function M.ref_of(region)
  return region.node.ref
end

return M
