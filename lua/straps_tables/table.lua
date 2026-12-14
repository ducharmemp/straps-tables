local M = {}

local text = require("straps_tables.text")
local refs = require("straps_tables.refs")

local TOP_KEYS = { columns = true, rows = true, source = true, title = true, split = true, sort = true }
local SOURCE_KEYS = { format = true, path = true, bufnr = true, start_line = true, end_line = true, columns = true }
local TYPES = { text = true, number = true, ref = true }
local MAX_DECIMALS = 6

local function array(t)
  return type(t) == "table" and vim.islist(t)
end

local function known(t, allowed, what)
  for key in pairs(t) do
    if not allowed[key] then return nil, what .. " has unknown key " .. tostring(key) end
  end
  return true
end

local function column_spec(raw, i, where)
  if type(raw) == "string" then raw = { name = raw } end
  local what = ("%s[%d]"):format(where, i)
  if type(raw) ~= "table" or vim.islist(raw) then return nil, what .. " must be an object or a column name" end
  local ok, err = known(raw, { name = true, type = true, unit = true }, what)
  if not ok then return nil, err end
  if type(raw.name) ~= "string" or not raw.name:find("%S") or text.has_control(raw.name) then
    return nil, what .. ".name must be a non-empty single-line string"
  end
  if raw.type ~= nil and not TYPES[raw.type] then return nil, what .. '.type must be "text", "number" or "ref"' end
  if raw.unit ~= nil and (type(raw.unit) ~= "string" or raw.unit == "" or text.has_control(raw.unit) or text.width(raw.unit) > 20) then
    return nil, what .. ".unit must be a non-empty single-line string of at most 20 cells"
  end
  return { name = raw.name, type = raw.type, unit = raw.unit }
end

local function decimals(v)
  if math.abs(v) < 0.5 * 10 ^ -MAX_DECIMALS then return 0 end
  local mantissa, exponent = ("%.15g"):format(math.abs(v)):match("^([^e]+)e?([+-]?%d*)$")
  local places = #(mantissa:match("%.(%d+)$") or "") - (tonumber(exponent) or 0)
  return math.max(0, math.min(places, MAX_DECIMALS))
end

local function as_number(value, typed)
  local tabular = require("straps.tabular")
  if type(value) == "number" then return tabular.number(value, false) end
  if type(value) == "string" then
    local n = tabular.number(value, true)
    if n and (typed or vim.trim(value) == ("%." .. decimals(n) .. "f"):format(n)) then return n end
  end
end

local function written_decimals(value)
  if type(value) ~= "string" or value:find("[eE]") then return 0 end
  return math.min(#(vim.trim(value):match("%.(%d+)$") or ""), MAX_DECIMALS)
end

local function empty(value)
  return value == nil or value == vim.NIL or (type(value) == "string" and not value:find("%S"))
end

local function infer(columns, rows, pace)
  for j, col in ipairs(columns) do
    if col.type == nil then
      local numeric, seen = true, false
      for _, row in ipairs(rows) do
        if not pace() then return nil end
        local value = row[j]
        if not empty(value) then
          seen = true
          if not as_number(value) then numeric = false; break end
        end
      end
      col.type = (numeric and seen) and "number" or "text"
    end
  end
  return true
end

local function build_cells(columns, raw_rows, pace)
  local rows, replaced = {}, 0
  for i, raw in ipairs(raw_rows) do
    if not pace() then return nil, "cancelled" end
    local row = { index = i }
    for j, col in ipairs(columns) do
      local value = raw[j]
      local cell
      if empty(value) then
        cell = { text = "" }
      elseif col.type == "number" then
        local n = as_number(value, true)
        if not n then return nil, ("row %d column %s must be a number"):format(i, col.name) end
        cell = { number = n == 0 and 0 or n, written = written_decimals(value) }
      elseif col.type == "ref" then
        local ref = type(value) == "string" and not text.has_control(value) and refs.parse(value)
        if not ref then return nil, ("row %d column %s must be path:line or path:line:col"):format(i, col.name) end
        cell = { ref = ref, text = ("%s:%d"):format(refs.shown(ref.path), ref.line) }
      else
        local s, changed = text.sanitize(value)
        if not s then return nil, ("row %d column %s must be text, a number or a boolean"):format(i, col.name) end
        if changed then replaced = replaced + 1 end
        cell = { text = s }
      end
      row[j] = cell
    end
    rows[i] = row
  end
  for j, col in ipairs(columns) do
    if col.type == "number" then
      local d = 0
      for _, row in ipairs(rows) do
        if row[j].number then d = math.max(d, decimals(row[j].number), row[j].written) end
      end
      col.decimals = d
      for _, row in ipairs(rows) do
        if row[j].number then
          local n = row[j].number
          if math.abs(n) < 0.5 * 10 ^ -d then n = 0 end
          local shown = ("%." .. d .. "f"):format(n)
          if shown:find("^%-0%.?0*$") then shown = shown:sub(2) end
          row[j].text = shown
        end
      end
    end
  end
  return rows, replaced
end

local function from_source(s, config)
  if type(s) ~= "table" or vim.islist(s) then return nil, "source must be an object" end
  local ok, err = known(s, SOURCE_KEYS, "source")
  if not ok then return nil, err end
  local tabular = require("straps.tabular")
  local rows, origin, order = tabular.read(s)
  if not rows then return nil, origin end
  local count = s.columns ~= nil and (array(s.columns) and #s.columns or 0) or #(order or {})
  if count > config.max_columns then
    return nil, ("table has %d columns; max_columns is %d; pick columns with source.columns"):format(count, config.max_columns)
  end
  local columns = {}
  if s.columns ~= nil then
    if not array(s.columns) or #s.columns == 0 then return nil, "source.columns must be a non-empty array" end
    for i, raw in ipairs(s.columns) do
      local col
      col, err = column_spec(raw, i, "source.columns")
      if not col then return nil, err end
      columns[i] = col
    end
  else
    for i, name in ipairs(order or {}) do
      local col
      col = column_spec(name, i, "source column")
      if not col then
        return nil, ("source column %d has an empty name or control characters; pick columns with source.columns"):format(i)
      end
      columns[i] = col
    end
  end
  if #columns == 0 then return nil, "source has no columns" end
  local present = {}
  for _, name in ipairs(order or {}) do present[name] = true end
  for _, col in ipairs(columns) do
    if not present[col.name] then return nil, "source has no column " .. vim.fn.strcharpart(col.name, 0, 60) end
  end
  local raw_rows = {}
  for i, obj in ipairs(rows) do
    local raw = {}
    for j, col in ipairs(columns) do raw[j] = obj[col.name] end
    raw_rows[i] = raw
  end
  return columns, raw_rows, ("%s (%d rows)"):format(origin, #rows)
end

local function direct(input)
  if not array(input.columns) or #input.columns == 0 then return nil, "columns must be a non-empty array, or give a source" end
  if not array(input.rows) then return nil, "rows must be an array" end
  local columns = {}
  for i, raw in ipairs(input.columns) do
    local col, err = column_spec(raw, i, "columns")
    if not col then return nil, err end
    columns[i] = col
  end
  for i, row in ipairs(input.rows) do
    if not array(row) and not (type(row) == "table" and next(row) == nil) then
      return nil, ("rows[%d] must be an array"):format(i)
    end
    if #row ~= #columns then
      return nil, ("rows[%d] has %d cells; columns has %d"):format(i, #row, #columns)
    end
  end
  return columns, input.rows, nil
end

function M.normalize(input, config, ctx)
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
  local columns, raw_rows, origin
  if input.source ~= nil then
    if input.columns ~= nil or input.rows ~= nil then return nil, "source cannot be combined with columns or rows" end
    columns, raw_rows, origin = from_source(input.source, config)
  else
    columns, raw_rows, origin = direct(input)
  end
  if not columns then return nil, raw_rows end
  if #columns > config.max_columns then
    return nil, ("table has %d columns; max_columns is %d"):format(#columns, config.max_columns)
  end
  local seen = {}
  for _, col in ipairs(columns) do
    if seen[col.name] then return nil, "duplicate column " .. vim.fn.strcharpart(col.name, 0, 60) end
    seen[col.name] = true
  end
  local notes = {}
  if origin then notes[#notes + 1] = "source: " .. origin end
  local total = #raw_rows
  if total > config.max_rows then
    raw_rows = vim.list_slice(raw_rows, 1, config.max_rows)
    notes[#notes + 1] = ("showing the first %d of %d rows (max_rows)"):format(config.max_rows, total)
  end
  if not infer(columns, raw_rows, pace) then return nil, "cancelled" end
  local rows, replaced = build_cells(columns, raw_rows, pace)
  if not rows then return nil, replaced end
  if replaced > 0 then notes[#notes + 1] = ("%d cells had control or unprintable characters replaced"):format(replaced) end
  local sort
  if input.sort ~= nil then
    local s = input.sort
    if type(s) ~= "table" or vim.islist(s) then return nil, "sort must be an object" end
    ok, err = known(s, { column = true, order = true }, "sort")
    if not ok then return nil, err end
    local index
    for j, col in ipairs(columns) do
      if col.name == s.column then index = j end
    end
    if not index then return nil, "sort.column must name a column" end
    if s.order ~= nil and s.order ~= "asc" and s.order ~= "desc" then return nil, 'sort.order must be "asc" or "desc"' end
    sort = { column = index, order = s.order or "asc" }
  end
  return { title = title, split = input.split, columns = columns, rows = rows, sort = sort, notes = notes,
    total = total }
end

local function compare(a, b, col, order)
  local ca, cb = a[col], b[col]
  local ka, kb = ca.number or ca.text, cb.number or cb.text
  local ea, eb = ka == "" or ka == nil, kb == "" or kb == nil
  if ea ~= eb then return eb end
  if ea or ka == kb then return a.index < b.index end
  if ca.ref and cb.ref then
    ka, kb = ca.ref.path, cb.ref.path
    if ka == kb then ka, kb = ca.ref.line, cb.ref.line end
    if ka == kb then return a.index < b.index end
    if order == "desc" then return ka > kb end
    return ka < kb
  end
  if type(ka) == "string" then
    local la, lb = vim.fn.tolower(ka), vim.fn.tolower(kb)
    if la ~= lb then ka, kb = la, lb end
  end
  if order == "desc" then return ka > kb end
  return ka < kb
end

function M.visible(spec, state)
  local out = {}
  for _, row in ipairs(spec.rows) do
    local keep = true
    for _, f in ipairs(state.filters) do
      if not vim.fn.tolower(row[f.column].text):find(vim.fn.tolower(f.text), 1, true) then keep = false; break end
    end
    if keep then out[#out + 1] = row end
  end
  local sort = state.sort
  if sort then
    table.sort(out, function(a, b) return compare(a, b, sort.column, sort.order) end)
  end
  return out
end

local function header_text(col)
  if col.unit then return ("%s (%s)"):format(col.name, col.unit) end
  return col.name
end

function M.widths(spec, config)
  local widths = {}
  for j, col in ipairs(spec.columns) do
    local w = text.width(header_text(col)) + 2
    for _, row in ipairs(spec.rows) do w = math.max(w, text.width(row[j].text)) end
    widths[j] = math.min(w, config.max_cell_width)
  end
  return widths
end

local SEP = " │ "

local function exact(n)
  local s = ("%.15g"):format(n)
  if tonumber(s) ~= n then s = ("%.17g"):format(n) end
  return s
end

local function compact(n, cells)
  for digits = 15, 1, -1 do
    local s = ("%." .. digits .. "g"):format(n)
    if text.width(s) <= cells then return s end
  end
  return text.truncate(("%.1g"):format(n), cells)
end

function M.render(spec, state, config)
  local widths = state.widths or M.widths(spec, config)
  state.widths = widths
  local lines, spans, regions = {}, {}, {}
  local function emit(cells, group_of, row_ref)
    local parts, col = {}, 0
    local row = #lines
    for j, cell_text in ipairs(cells) do
      local right = spec.columns[j].type == "number" and row_ref ~= nil
      local shown
      if right and text.width(cell_text) > widths[j] then
        shown = compact(row_ref[j].number, widths[j])
      else
        shown = text.truncate(cell_text, widths[j])
      end
      if right or j < #cells then shown = text.pad(shown, widths[j], right) end
      if j > 1 then
        parts[#parts + 1] = SEP
        spans[#spans + 1] = { row = row, col_start = col, col_end = col + #SEP, group = "StrapsTableRule" }
        col = col + #SEP
      end
      parts[#parts + 1] = shown
      local group = group_of(j)
      if group and #shown > 0 then
        spans[#spans + 1] = { row = row, col_start = col, col_end = col + #shown, group = group }
      end
      regions[#regions + 1] = { row = row, col_start = col, col_end = col + math.max(#shown, 1), column = j,
        data = row_ref }
      col = col + #shown
    end
    lines[#lines + 1] = text.trim_end(table.concat(parts))
  end
  local headers = {}
  for j, c in ipairs(spec.columns) do
    local h = header_text(c)
    if state.sort and state.sort.column == j then
      h = text.truncate(h, widths[j] - 2) .. (state.sort.order == "desc" and " ▼" or " ▲")
    end
    headers[j] = h
  end
  emit(headers, function() return "StrapsTableHeader" end, nil)
  local rule = {}
  for j = 1, #spec.columns do rule[j] = string.rep("─", widths[j]) end
  lines[#lines + 1] = table.concat(rule, "─┼─")
  spans[#spans + 1] = { row = #lines - 1, col_start = 0, col_end = #lines[#lines], group = "StrapsTableRule" }
  local visible = M.visible(spec, state)
  for _, row in ipairs(visible) do
    local cells = {}
    for j = 1, #spec.columns do cells[j] = row[j].text end
    emit(cells, function(j) return row[j].ref and "StrapsTableRef" or nil end, row)
  end
  if #visible == 0 then lines[#lines + 1] = #spec.rows == 0 and "(no rows)" or "(no rows match the filter)" end
  return { lines = lines, spans = spans, regions = regions, shown = #visible }
end

function M.caption(spec, state, shown)
  local parts = {}
  if spec.title then parts[#parts + 1] = spec.title end
  parts[#parts + 1] = ("%d of %d rows"):format(shown, #spec.rows)
  if state.sort then
    parts[#parts + 1] = ("sorted by %s %s"):format(spec.columns[state.sort.column].name, state.sort.order)
  end
  for _, f in ipairs(state.filters) do
    parts[#parts + 1] = ("%s ∋ %s"):format(spec.columns[f.column].name, f.text)
  end
  return table.concat(parts, " · ")
end

function M.inspect(spec, region)
  if not region.data then
    local col = spec.columns[region.column]
    return ("%s: %s"):format(col.name, col.type)
  end
  local cell = region.data[region.column]
  local col = spec.columns[region.column]
  if cell.ref then return ("%s: %s:%d"):format(col.name, refs.shown(cell.ref.path), cell.ref.line) end
  if cell.number then return ("%s: %s%s"):format(col.name, exact(cell.number), col.unit and (" " .. col.unit) or "") end
  return ("%s: %s"):format(col.name, cell.text)
end

function M.ref_of(region)
  return region.data and region.data[region.column].ref or nil
end

return M
