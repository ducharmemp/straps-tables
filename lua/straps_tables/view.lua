local M = {}

local api = vim.api
local refs = require("straps_tables.refs")

M.NAMESPACE = "straps_tables"
M.INSPECTION_NAMESPACE = "straps_tables_inspection"
M.HISTORY_LIMIT = 20

local views = {}
local history = {}

local TABLE_OPTIONS = {
  wrap = false, number = false, relativenumber = false, list = false, spell = false, cursorcolumn = false,
  colorcolumn = "", signcolumn = "no", foldcolumn = "0", foldenable = false, statuscolumn = "", conceallevel = 0,
}
local TREE_OPTIONS = vim.tbl_extend("force", TABLE_OPTIONS, {
  foldenable = true, foldmethod = "manual", foldlevel = 99, foldtext = "", foldminlines = 0, cursorline = true,
})

function M.define_highlights()
  local links = {
    StrapsTableHeader = "Title", StrapsTableRule = "Comment", StrapsTableRef = "Underlined",
    StrapsTreeGuide = "Comment", StrapsTreeBar = "Function", StrapsTreeRef = "Underlined",
    StrapsTreeParent = "Directory", StrapsTreeLeaf = "Normal", StrapsTreeDerived = "Comment",
    StrapsTreeWarn = "DiagnosticWarn",
  }
  for group, link in pairs(links) do api.nvim_set_hl(0, group, { default = true, link = link }) end
end

local function notify(msg, level) vim.notify("straps_tables: " .. msg, level or vim.log.levels.WARN) end

function M.text_width(win)
  if not win or not api.nvim_win_is_valid(win) then return nil end
  local info = vim.fn.getwininfo(win)[1]
  return info.width - info.textoff
end

local function region_at(v, win)
  local pos = api.nvim_win_get_cursor(win)
  local row = pos[1] - 1
  local best
  for _, region in ipairs(v.by_row[row] or {}) do
    if region.col_start <= pos[2] and pos[2] < region.col_end then return region, row end
    if not best or (region.col_start <= pos[2]) then best = region end
  end
  return best, row
end

local function inspect(b, win)
  local ns = api.nvim_create_namespace(M.INSPECTION_NAMESPACE)
  api.nvim_buf_clear_namespace(b, ns, 0, -1)
  local v = views[b]
  if not v or api.nvim_win_get_buf(win) ~= b then return end
  local region, row = region_at(v, win)
  if not region then return end
  api.nvim_buf_set_extmark(b, ns, row, 0, { virt_lines = { { { v.model.inspect(v.spec, region), "Comment" } } } })
  if api.nvim__ns_set then api.nvim__ns_set(ns, { wins = { win } }) end
end

local function caption(win, v)
  local title = v.model.caption(v.spec, v.state, v.shown):gsub("%%", "%%%%")
  vim.wo[win][0].winbar = title .. " %=g? keys"
end

local function apply_folds(b, win)
  local v = views[b]
  if not v or not v.folds or api.nvim_win_get_buf(win) ~= b then return end
  api.nvim_win_call(win, function()
    vim.cmd("silent! normal! zE")
    for _, range in ipairs(v.folds) do
      if range[2] > range[1] then vim.cmd(("silent! %d,%dfold"):format(range[1], range[2])) end
    end
    vim.cmd("silent! normal! zR")
  end)
end

local function paint(b, v)
  local ns = api.nvim_create_namespace(M.NAMESPACE)
  api.nvim_buf_clear_namespace(b, ns, 0, -1)
  if not v.highlight then return end
  for _, span in ipairs(v.spans) do
    api.nvim_buf_set_extmark(b, ns, span.row, span.col_start, { end_col = span.col_end, hl_group = span.group, strict = false })
  end
end

local function draw(b)
  local v = views[b]
  local rendered = v.model.render(v.spec, v.state, v.config)
  v.spans, v.shown, v.folds = rendered.spans, rendered.shown, rendered.folds
  v.by_row = {}
  for _, region in ipairs(rendered.regions) do
    local list = v.by_row[region.row] or {}
    list[#list + 1] = region
    v.by_row[region.row] = list
  end
  vim.bo[b].modifiable = true
  api.nvim_buf_set_lines(b, 0, -1, false, rendered.lines)
  vim.bo[b].modifiable = false
  vim.bo[b].modified = false
  paint(b, v)
  for _, win in ipairs(vim.fn.win_findbuf(b)) do
    caption(win, v)
    apply_folds(b, win)
  end
  return rendered
end

local function open_at_cursor(b)
  local v = views[b]
  local win = api.nvim_get_current_win()
  local region = region_at(v, win)
  local ref = region and v.model.ref_of(region)
  if not ref then return notify("no reference at the cursor") end
  local ok, err = refs.open_ref(ref, win)
  if not ok then notify(err) end
end

function M.sort_column(b, column)
  local v = views[b]
  if v.kind ~= "table" then return end
  local s = v.state.sort
  if s and s.column == column then
    s.order = s.order == "asc" and "desc" or "asc"
  else
    v.state.sort = { column = column, order = "asc" }
  end
  draw(b)
end

function M.add_filter(b, column, needle)
  local v = views[b]
  if v.kind ~= "table" or type(needle) ~= "string" or needle == "" then return end
  v.state.filters[#v.state.filters + 1] = { column = column, text = needle }
  draw(b)
end

function M.clear_filters(b)
  local v = views[b]
  if v.kind ~= "table" then return end
  v.state.filters = {}
  draw(b)
end

function M.toggle_order(b)
  local v = views[b]
  if v.kind ~= "tree" then return end
  local closed = {}
  for _, win in ipairs(vim.fn.win_findbuf(b)) do
    local ids = {}
    api.nvim_win_call(win, function()
      for _, range in ipairs(v.folds or {}) do
        if range[4] and vim.fn.foldclosed(range[1]) == range[1] then ids[range[4]] = true end
      end
    end)
    closed[win] = ids
  end
  v.state.by_value = not v.state.by_value
  draw(b)
  for win, ids in pairs(closed) do
    api.nvim_win_call(win, function()
      for _, range in ipairs(v.folds or {}) do
        if ids[range[4]] then vim.cmd(("silent! %dfoldclose"):format(range[1])) end
      end
    end)
  end
end

local function column_at_cursor(b)
  local region = region_at(views[b], api.nvim_get_current_win())
  return region and region.column
end

local KEY_HELP = {
  table = {
    "Table keys",
    "Move the cursor onto a cell to see its full value below the row.",
    "s           Sort by the column under the cursor; again reverses the order.",
    "f           Keep rows whose cell in this column contains the text you enter.",
    "F           Clear every filter.",
    "gf / Enter  Open the path:line in the cell under the cursor.",
    ":ls and :buffer {number}  List and reopen retained tables and trees.",
  },
  tree = {
    "Tree keys",
    "Move the cursor onto a row to see its label, value and reference below it.",
    "za zc zo zR zM  Toggle, close, open, open all, close all subtrees (Neovim folds).",
    "s           Toggle children between input order and descending value.",
    "gf / Enter  Open the node's reference.",
    ":ls and :buffer {number}  List and reopen retained tables and trees.",
  },
}

local function settle(b, kind)
  vim.bo[b].buftype = "nofile"
  vim.bo[b].swapfile = false
  vim.bo[b].bufhidden = "hide"
  vim.bo[b].undolevels = -1
  local function map(lhs, fn, desc) vim.keymap.set("n", lhs, fn, { buffer = b, desc = desc }) end
  map("gf", function() open_at_cursor(b) end, "Open the reference at the cursor")
  map("<CR>", function() open_at_cursor(b) end, "Open the reference at the cursor")
  map("g?", function() vim.notify(table.concat(KEY_HELP[kind], "\n"), vim.log.levels.INFO) end, "List keys")
  if kind == "table" then
    map("s", function()
      local column = column_at_cursor(b)
      if column then M.sort_column(b, column) end
    end, "Sort by the column under the cursor")
    map("f", function()
      local column = column_at_cursor(b)
      if not column then return end
      vim.ui.input({ prompt = ("Keep rows whose %s contains: "):format(views[b].spec.columns[column].name) },
        function(input) M.add_filter(b, column, input) end)
    end, "Filter by the column under the cursor")
    map("F", function() M.clear_filters(b) end, "Clear filters")
  else
    map("s", function() M.toggle_order(b) end, "Toggle child order")
  end
  vim.bo[b].filetype = kind == "table" and "strapstable" or "strapstree"
  vim.bo[b].buflisted = true
end

local function configure(b, kind)
  api.nvim_create_autocmd({ "CursorMoved", "BufEnter", "WinEnter" }, { buffer = b, callback = function()
    local win = api.nvim_get_current_win()
    if views[b] then
      caption(win, views[b])
      inspect(b, win)
    end
  end })
  api.nvim_create_autocmd("BufWinEnter", { buffer = b, callback = function()
    local win = api.nvim_get_current_win()
    if not views[b] or api.nvim_win_get_buf(win) ~= b then return end
    local emptied = api.nvim_buf_line_count(b) == 1 and api.nvim_buf_get_lines(b, 0, 1, false)[1] == ""
    if vim.bo[b].buftype ~= "nofile" or emptied then
      settle(b, kind)
      draw(b)
      for option, value in pairs(kind == "table" and TABLE_OPTIONS or TREE_OPTIONS) do vim.wo[win][0][option] = value end
      caption(win, views[b])
    end
    apply_folds(b, win)
  end })
  api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, { buffer = b, callback = function()
    api.nvim_buf_clear_namespace(b, api.nvim_create_namespace(M.INSPECTION_NAMESPACE), 0, -1)
  end })
  api.nvim_create_autocmd("BufWipeout", { buffer = b, callback = function()
    vim.schedule(function()
      if not api.nvim_buf_is_valid(b) then views[b] = nil end
    end)
  end })
end

local function reserve(win)
  local live = {}
  for _, buf in ipairs(history) do
    if views[buf] and api.nvim_buf_is_valid(buf) then live[#live + 1] = buf end
  end
  history = live
  if #history < M.HISTORY_LIMIT then return end
  local previous
  for i, buf in ipairs(history) do
    local wins = vim.fn.win_findbuf(buf)
    if #wins == 0 then return i end
    if #wins == 1 and wins[1] == win then previous = i end
  end
  if not previous then error("view history is full; close a table or tree window before opening another", 0) end
  return previous
end

function M.window(split)
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if views[api.nvim_win_get_buf(win)] then return win, false end
  end
  return api.nvim_open_win(0, false, { win = -1, split = split == "horizontal" and "below" or "right" }), true
end

function M.open(kind, model, spec, opts)
  M.define_highlights()
  local win, created = M.window(opts.split)
  local ok, result = pcall(function()
    local evict = reserve(win)
    local old = api.nvim_win_get_buf(win)
    local b = api.nvim_create_buf(false, true)
    local inner_ok, err = pcall(function()
      views[b] = { kind = kind, model = model, spec = spec, config = opts.config, highlight = opts.highlight,
        state = { filters = {}, sort = spec.sort, by_value = false } }
      local base = ("straps://%s/%d"):format(kind, b)
      local name, suffix = base, 0
      while vim.fn.bufexists(name) == 1 do
        suffix = suffix + 1
        name = base .. "-" .. suffix
      end
      api.nvim_buf_set_name(b, name)
      settle(b, kind)
      vim.bo[b].buflisted = false
      draw(b)
      configure(b, kind)
      api.nvim_win_set_buf(win, b)
      for option, value in pairs(kind == "table" and TABLE_OPTIONS or TREE_OPTIONS) do vim.wo[win][0][option] = value end
      caption(win, views[b])
      apply_folds(b, win)
      vim.bo[b].buflisted = true
      if evict then api.nvim_buf_delete(history[evict], { force = true }) end
    end)
    if not inner_ok then
      if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == b then pcall(api.nvim_win_set_buf, win, old) end
      if api.nvim_buf_is_valid(b) then pcall(api.nvim_buf_delete, b, { force = true }) end
      views[b] = nil
      error(err, 0)
    end
    if evict then table.remove(history, evict) end
    history[#history + 1] = b
    return b
  end)
  if not ok then
    if created and api.nvim_win_is_valid(win) then pcall(api.nvim_win_close, win, true) end
    error(result, 0)
  end
  return result, win
end

function M.get(b) return views[b] end

return M
