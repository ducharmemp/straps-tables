dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local tables = require("straps_tables")
local model = require("straps_tables.table")
local view = require("straps_tables.view")
tables.register()

local work = assert(vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ":h"))) .. "/tables_" .. vim.uv.hrtime()
vim.fn.mkdir(work, "p")
vim.fn.chdir(work)
local function write(name, lines)
  assert(vim.fn.writefile(lines, work .. "/" .. name) == 0)
  return work .. "/" .. name
end

local cfg = tables.config

local function last_view()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local b = vim.api.nvim_win_get_buf(win)
    if view.get(b) then return b, win end
  end
end

local function lines_of(b) return vim.api.nvim_buf_get_lines(b, 0, -1, false) end

after_each(function()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if view.get(vim.api.nvim_win_get_buf(win)) and #vim.api.nvim_list_wins() > 1 then vim.api.nvim_win_close(win, true) end
  end
end)

local base = {
  columns = { "name", { name = "ms", unit = "ms" }, { name = "where", type = "ref" } },
  rows = { { "lexer", 40, "src/lexer.lua:12" }, { "Ast", 0.5, "" }, { "señal", 20, "src/s.lua:3:7" } },
}

describe("normalize", function()
  it("infers number columns and shares decimals", function()
    local spec = assert(model.normalize(base, cfg))
    assert.are.equal("text", spec.columns[1].type)
    assert.are.equal("number", spec.columns[2].type)
    assert.are.same({ "40.0", "0.5", "20.0" }, vim.tbl_map(function(r) return r[2].text end, spec.rows))
  end)

  it("parses ref cells with and without a column", function()
    local spec = assert(model.normalize(base, cfg))
    assert.are.same({ path = work .. "/src/lexer.lua", line = 12 }, spec.rows[1][3].ref)
    assert.are.same({ path = work .. "/src/s.lua", line = 3 }, spec.rows[3][3].ref)
    assert.is_nil(spec.rows[2][3].ref)
  end)

  it("treats numeric strings as numbers and keeps mixed columns as text", function()
    local spec = assert(model.normalize({ columns = { "a", "b" }, rows = { { "1", "x" }, { "2.5", "3" } } }, cfg))
    assert.are.equal("number", spec.columns[1].type)
    assert.are.equal("text", spec.columns[2].type)
  end)

  it("replaces control characters in text cells and reports them", function()
    local spec = assert(model.normalize({ columns = { "a" }, rows = { { "x\ty" } } }, cfg))
    assert.are.equal("x�y", spec.rows[1][1].text)
    assert.are.same({ "1 cells had control or unprintable characters replaced" }, spec.notes)
  end)

  it("keeps the first max_rows rows and says how many there were", function()
    local rows = {}
    for i = 1, 5 do rows[i] = { tostring(i) } end
    local spec = assert(model.normalize({ columns = { "n" }, rows = rows }, vim.tbl_extend("force", cfg, { max_rows = 3 })))
    assert.are.equal(3, #spec.rows)
    assert.are.same({ "showing the first 3 of 5 rows (max_rows)" }, spec.notes)
  end)

  it("reads a CSV source in header order with an origin note", function()
    local path = write("t.csv", { "file,lines,owner", "a.lua,10,me", "b.lua,200,you" })
    local spec = assert(model.normalize({ source = { format = "csv", path = path } }, cfg))
    assert.are.same({ "file", "lines", "owner" }, vim.tbl_map(function(c) return c.name end, spec.columns))
    assert.are.equal("number", spec.columns[2].type)
    assert.are.same({ "source: " .. path .. " (2 rows)" }, spec.notes)
  end)

  it("reads a JSON source and selects columns", function()
    local path = write("t.json", { '[{"k":"x","v":1,"w":"skip"},{"k":"y","v":2,"w":"skip"}]' })
    local spec = assert(model.normalize({ source = { format = "json", path = path,
      columns = { "v", { name = "k", type = "text" } } } }, cfg))
    assert.are.same({ "v", "k" }, vim.tbl_map(function(c) return c.name end, spec.columns))
    assert.are.equal("y", spec.rows[2][2].text)
  end)

  local refusals = {
    { "no columns", { rows = {} }, "columns must be a non-empty array, or give a source" },
    { "a short row", { columns = { "a", "b" }, rows = { { "x" } } }, "rows[1] has 1 cells; columns has 2" },
    { "a bad number", { columns = { { name = "n", type = "number" } }, rows = { { "x" } } }, "row 1 column n must be a number" },
    { "a bad ref", { columns = { { name = "r", type = "ref" } }, rows = { { "nowhere" } } },
      "row 1 column r must be path:line or path:line:col" },
    { "a table cell", { columns = { "a" }, rows = { { {} } } }, "row 1 column a must be text, a number or a boolean" },
    { "duplicate columns", { columns = { "a", "a" }, rows = {} }, "duplicate column a" },
    { "an unknown key", { columns = { "a" }, rows = {}, colour = 1 }, "input has unknown key colour" },
    { "source with rows", { source = { format = "csv", path = "x" }, rows = {} }, "source cannot be combined with columns or rows" },
    { "a missing source column", { source = { format = "csv", path = "MISSING", columns = { "zz" } } }, "source path must be a regular file" },
    { "an unknown sort column", { columns = { "a" }, rows = {}, sort = { column = "b" } }, "sort.column must name a column" },
    { "a bad title", { columns = { "a" }, rows = {}, title = "x\ny" },
      "title must be a non-empty single-line string without control characters" },
  }
  for _, case in ipairs(refusals) do
    it("refuses " .. case[1], function()
      local spec, err = model.normalize(case[2], cfg)
      assert.is_nil(spec)
      assert.are.equal(case[3], err)
    end)
  end

  it("refuses a source column the file lacks", function()
    local path = write("c.csv", { "a", "1" })
    local spec, err = model.normalize({ source = { format = "csv", path = path, columns = { "zz" } } }, cfg)
    assert.is_nil(spec)
    assert.are.equal("source has no column zz", err)
  end)

  it("refuses more columns than max_columns", function()
    local spec, err = model.normalize({ columns = { "a", "b" }, rows = {} }, vim.tbl_extend("force", cfg, { max_columns = 1 }))
    assert.is_nil(spec)
    assert.are.equal("table has 2 columns; max_columns is 1", err)
  end)
end)

describe("render", function()
  local function render(input, state, config)
    local spec = assert(model.normalize(input, config or cfg))
    state = vim.tbl_extend("force", { filters = {}, sort = spec.sort }, state or {})
    return model.render(spec, state, config or cfg), spec
  end

  it("right-aligns numbers and draws a header rule", function()
    local out = render(base)
    assert.are.equal("name   │ ms (ms)   │ where", out.lines[1])
    assert.are.equal("┼┼", (out.lines[2]:gsub("─", "")))
    assert.are.equal("lexer  │      40.0 │ src/lexer.lua:12", out.lines[3])
  end)

  it("sorts numbers numerically with a header arrow", function()
    local out = render(base, { sort = { column = 2, order = "desc" } })
    assert.matches("^lexer", out.lines[3])
    assert.matches("^señal", out.lines[4])
    assert.matches("^Ast", out.lines[5])
    assert.matches("ms %(ms%) ▼", out.lines[1])
  end)

  it("sorts text without case and keeps empty cells last", function()
    local out = render({ columns = { "w" }, rows = { { "b" }, { "" }, { "A" } } }, { sort = { column = 1, order = "asc" } })
    assert.are.same({ "A", "b", "" }, { out.lines[3], out.lines[4], out.lines[5] or "" })
  end)

  it("filters by substring without case", function()
    local out = render(base, { filters = { { column = 1, text = "LEX" } } })
    assert.are.equal(1, out.shown)
    assert.matches("^lexer", out.lines[3])
  end)

  it("says when no row matches", function()
    local out = render(base, { filters = { { column = 1, text = "zzz" } } })
    assert.are.equal("(no rows match the filter)", out.lines[3])
  end)

  it("truncates cells at max_cell_width with an ellipsis", function()
    local out = render({ columns = { "a", "b" }, rows = { { string.rep("x", 30), "y" } } },
      nil, vim.tbl_extend("force", cfg, { max_cell_width = 8 }))
    assert.are.equal("xxxxxxx… │ y", out.lines[3])
  end)

  it("marks ref cells with the ref highlight", function()
    local out = render(base)
    local found
    for _, span in ipairs(out.spans) do
      if span.row == 2 and span.group == "StrapsTableRef" then found = span end
    end
    assert.is_not_nil(found)
    assert.are.equal("src/lexer.lua:12", out.lines[3]:sub(found.col_start + 1, found.col_end))
  end)
end)

describe("show_table", function()
  it("opens a split and reports rows, columns and sort", function()
    local msg = tables.show_table(vim.tbl_extend("force", base, { title = "Parse", sort = { column = "ms", order = "desc" } }))
    assert.matches("^opened a table — Parse %(3 rows, 3 columns; sorted by ms desc%)", msg)
    local b = last_view()
    assert.are.equal("strapstable", vim.bo[b].filetype)
    assert.matches("^straps://table/%d+$", vim.api.nvim_buf_get_name(b))
    assert.is_false(vim.bo[b].modifiable)
  end)

  it("returns a refusal and opens nothing for bad input", function()
    local before = #vim.api.nvim_list_wins()
    assert.are.equal("show_table: columns must be a non-empty array, or give a source", tables.show_table({ rows = {} }))
    assert.are.equal(before, #vim.api.nvim_list_wins())
  end)

  it("re-sorts, filters and clears through the view", function()
    tables.show_table(base)
    local b = last_view()
    view.sort_column(b, 2)
    assert.matches("^Ast", lines_of(b)[3])
    view.sort_column(b, 2)
    assert.matches("^lexer", lines_of(b)[3])
    view.add_filter(b, 1, "ñ")
    assert.are.equal(3, #lines_of(b))
    assert.matches("^señal", lines_of(b)[3])
    view.clear_filters(b)
    assert.are.equal(5, #lines_of(b))
  end)

  it("shows the sort and filter in the winbar", function()
    tables.show_table(vim.tbl_extend("force", base, { title = "T" }))
    local b, win = last_view()
    view.sort_column(b, 1)
    view.add_filter(b, 1, "e")
    assert.are.equal("T · 2 of 3 rows · sorted by name asc · name ∋ e %=g? keys", vim.wo[win].winbar)
  end)

  it("opens a ref cell in a preview window with gf", function()
    local target = write("target.lua", { "a", "b", "c", "d" })
    tables.show_table({ columns = { { name = "where", type = "ref" } }, rows = { { target .. ":3" } } })
    local _, win = last_view()
    vim.api.nvim_set_current_win(win)
    vim.api.nvim_win_set_cursor(win, { 3, 0 })
    vim.api.nvim_feedkeys("gf", "x", false)
    local opened
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w)) == target then opened = w end
    end
    assert.is_not_nil(opened)
    assert.are.equal(3, vim.api.nvim_win_get_cursor(opened)[1])
  end)

  it("reuses one preview window and leaves a modified buffer in place under nohidden", function()
    local one = write("preview_one.lua", { "1", "2" })
    local two = write("preview_two.lua", { "1", "2" })
    vim.cmd("only")
    local edited = vim.api.nvim_get_current_win()
    vim.cmd("enew")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "unsaved" })
    local edited_buf = vim.api.nvim_get_current_buf()
    local hidden = vim.o.hidden
    vim.o.hidden = false
    tables.show_table({ columns = { { name = "where", type = "ref" } }, rows = { { one .. ":1" }, { two .. ":2" } } })
    local _, win = last_view()
    vim.api.nvim_set_current_win(win)
    local counts = {}
    for _, row in ipairs({ 3, 4 }) do
      vim.api.nvim_win_set_cursor(win, { row, 0 })
      vim.api.nvim_feedkeys("gf", "x", false)
      counts[#counts + 1] = #vim.api.nvim_list_wins()
    end
    vim.o.hidden = hidden
    assert.are.same({ 3, 3 }, counts)
    assert.are.equal(edited_buf, vim.api.nvim_win_get_buf(edited))
    local shown
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w)) == two then shown = w end
    end
    assert.are.equal(2, vim.api.nvim_win_get_cursor(shown)[1])
    vim.api.nvim_buf_delete(edited_buf, { force = true })
  end)

  it("places no highlight extmarks with highlight = false", function()
    local saved = tables.config.highlight
    tables.config.highlight = false
    tables.show_table(base)
    tables.config.highlight = saved
    local b = last_view()
    local marks = vim.api.nvim_buf_get_extmarks(b, vim.api.nvim_create_namespace(view.NAMESPACE), 0, -1, {})
    assert.are.equal(0, #marks)
    tables.show_table(base)
    b = last_view()
    assert.is_true(#vim.api.nvim_buf_get_extmarks(b, vim.api.nvim_create_namespace(view.NAMESPACE), 0, -1, {}) > 0)
  end)

  it("shows the full cell value under the cursor row", function()
    tables.show_table({ columns = { "a" }, rows = { { string.rep("long ", 20) } } })
    local b, win = last_view()
    vim.api.nvim_set_current_win(win)
    vim.api.nvim_win_set_cursor(win, { 3, 0 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = b })
    local ns = vim.api.nvim_create_namespace(view.INSPECTION_NAMESPACE)
    local marks = vim.api.nvim_buf_get_extmarks(b, ns, 0, -1, { details = true })
    assert.are.equal(1, #marks)
    assert.are.equal("a: " .. string.rep("long ", 20), marks[1][4].virt_lines[1][1][1])
  end)

  it("reuses the split for the next table", function()
    tables.show_table(base)
    local before = #vim.api.nvim_list_wins()
    tables.show_table(base)
    assert.are.equal(before, #vim.api.nvim_list_wins())
  end)
end)

describe("sorting, filtering, number display, inspection and view history", function()
  local function render(input, state, config)
    local spec = assert(model.normalize(input, config or cfg))
    state = vim.tbl_extend("force", { filters = {}, sort = spec.sort }, state or {})
    return model.render(spec, state, config or cfg), spec
  end

  it("filters and sorts accented text without case", function()
    local out = render({ columns = { "w" }, rows = { { "ÉCOLE" }, { "école" }, { "zoo" } } },
      { filters = { { column = 1, text = "éc" } } })
    assert.are.equal(2, out.shown)
    out = render({ columns = { "w", "i" }, rows = { { "Éb", 1 }, { "éa", 2 } } }, { sort = { column = 1, order = "asc" } })
    assert.matches("^éa", out.lines[3])
  end)

  it("keeps empty cells last and ties in input order when sorting descending", function()
    local out = render({ columns = { "k", "n" }, rows = { { "a", "" }, { "b", 2 }, { "c", 2 }, { "d", 5 } } },
      { sort = { column = 2, order = "desc" } })
    assert.are.same({ "d", "b", "c", "a" }, { out.lines[3]:sub(1, 1), out.lines[4]:sub(1, 1), out.lines[5]:sub(1, 1), out.lines[6]:sub(1, 1) })
  end)

  it("matches filter text with pattern characters literally", function()
    local out = render({ columns = { "w" }, rows = { { "a.b" }, { "axb" }, { "50%" } } }, { filters = { { column = 1, text = "." } } })
    assert.are.equal(1, out.shown)
    out = render({ columns = { "w" }, rows = { { "a.b" }, { "50%" } } }, { filters = { { column = 1, text = "%" } } })
    assert.are.equal(1, out.shown)
  end)

  it("formats negative numbers and drops the sign of zero", function()
    local spec = assert(model.normalize({ columns = { "n" }, rows = { { -1.5 }, { -0.0 }, { "-0" } } }, cfg))
    assert.are.same({ "-1.5", "0.0", "0.0" }, vim.tbl_map(function(r) return r[1].text end, spec.rows))
  end)

  it("shows a number wider than its column in compact form", function()
    local out = render({ columns = { "n" }, rows = { { 1e300 }, { 0.123456 } } }, nil, vim.tbl_extend("force", cfg, { max_cell_width = 8 }))
    assert.are.equal("  1e+300", out.lines[3])
    assert.are.equal("0.123456", out.lines[4])
  end)

  it("sorts a ref column by path, then line number", function()
    local spec = assert(model.normalize({ columns = { { name = "w", type = "ref" } },
      rows = { { "b.lua:2" }, { "a.lua:100" }, { "a.lua:9" }, { "a.lua:10" } }, sort = { column = "w" } }, cfg))
    local rows = model.visible(spec, { filters = {}, sort = spec.sort })
    assert.are.same({ "a.lua:9", "a.lua:10", "a.lua:100", "b.lua:2" }, vim.tbl_map(function(r) return r[1].text end, rows))
  end)

  it("keeps as many significant digits of a wide number as the column fits", function()
    local out = render({ columns = { "n" }, rows = { { 123456789.123 } } }, nil, vim.tbl_extend("force", cfg, { max_cell_width = 12 }))
    assert.are.equal("123456789.12", out.lines[3])
  end)

  it("inspects a number cell with its column unit", function()
    local spec = assert(model.normalize({ columns = { { name = "t", type = "number", unit = "ms" } }, rows = { { 5 } } }, cfg))
    assert.are.equal("t: 5 ms", model.inspect(spec, { column = 1, data = spec.rows[1] }))
  end)

  it("cuts wide cells with one width lookup per distinct character", function()
    local text = require("straps_tables.text")
    local cell = string.rep("жэ\204\129漢€", 20)
    local strwidth, calls = vim.api.nvim_strwidth, 0
    vim.api.nvim_strwidth = function(s) calls = calls + 1; return strwidth(s) end
    local ok, cut
    for _ = 1, 1000 do ok, cut = pcall(text.truncate, cell, 10) end
    vim.api.nvim_strwidth = strwidth
    assert.is_true(ok, cut)
    assert.are.equal("жэ\204\129漢€жэ\204\129…", cut)
    assert.is_true(calls <= 1000 + 5, tostring(calls))
  end)

  it("inspects large numbers with every digit", function()
    local spec = assert(model.normalize({ columns = { "n" }, rows = { { 123456789012345678 } } }, cfg))
    assert.are.equal("n: 1.2345678901234568e+17", model.inspect(spec, { column = 1, data = spec.rows[1] }))
  end)

  it("keeps the sort arrow on a header wider than the column", function()
    local name = string.rep("h", 50)
    local out = render({ columns = { name }, rows = { { "x" } } }, { sort = { column = 1, order = "desc" } })
    assert.matches("… ▼$", out.lines[1])
  end)

  it("inspects a header cell as its column type", function()
    local spec = assert(model.normalize(base, cfg))
    assert.are.equal("ms: number", model.inspect(spec, { column = 2 }))
  end)

  it("aligns columns after wide characters and opens a ref after a CJK column", function()
    local target = write("cjk_target.lua", { "1", "2", "3", "4", "5" })
    tables.show_table({ columns = { "名前", { name = "r", type = "ref" } }, rows = { { "漢字漢字", target .. ":5" }, { "a", target .. ":2" } } })
    local b, win = last_view()
    local widths = vim.tbl_map(function(l) return vim.fn.strdisplaywidth(l) end, lines_of(b))
    assert.are.equal(widths[3], widths[4])
    vim.api.nvim_set_current_win(win)
    local line = lines_of(b)[3]
    vim.api.nvim_win_set_cursor(win, { 3, #line - 1 })
    vim.api.nvim_feedkeys("gf", "x", false)
    local opened
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w)) == target then opened = w end
    end
    assert.are.equal(5, vim.api.nvim_win_get_cursor(opened)[1])
  end)

  it("keeps 20 views and wipes the oldest hidden one", function()
    tables.show_table(base)
    local first = last_view()
    for _ = 1, 21 do tables.show_table(base) end
    local count = 0
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if view.get(b) and vim.api.nvim_buf_is_valid(b) then count = count + 1 end
    end
    assert.are.equal(20, count)
    assert.is_false(vim.api.nvim_buf_is_valid(first))
  end)

  it("does not carry tree folds or options into a table in the same window", function()
    tables.show_tree({ nodes = { { id = "a" }, { id = "b", parent = "a" } } })
    local _, win = last_view()
    tables.show_table(base)
    local b2, win2 = last_view()
    assert.are.equal(win, win2)
    assert.is_false(vim.wo[win].foldenable)
    assert.is_false(vim.wo[win].cursorline)
    assert.are.equal("strapstable", vim.bo[b2].filetype)
  end)

  it("redraws a view after :bdelete when it is shown again", function()
    tables.show_table(base)
    local b, win = last_view()
    vim.api.nvim_set_current_win(win)
    vim.cmd("bdelete " .. b)
    vim.cmd("buffer " .. b)
    assert.matches("^name", lines_of(b)[1])
    assert.are.equal("nofile", vim.bo[b].buftype)
    assert.are.equal("hide", vim.bo[b].bufhidden)
    assert.is_false(vim.bo[b].swapfile)
    assert.is_true(vim.bo[b].buflisted)
    assert.are.equal("strapstable", vim.bo[b].filetype)
    assert.is_true(vim.fn.maparg("s", "n", false, true).buffer == 1)
    assert.is_false(vim.wo[vim.api.nvim_get_current_win()].wrap)
  end)
end)

describe("rounded signs and source column names", function()
  it("drops the sign of a value shown as zero at six decimals, and of negative zero", function()
    local spec = assert(model.normalize({ columns = { { name = "n", type = "number" } }, rows = { { "-0.0000005" }, { "1" } } }, cfg))
    assert.are.equal("0.000000", spec.rows[1][1].text)
    spec = assert(model.normalize({ columns = { { name = "n", type = "number" } }, rows = { { "-0" } } }, cfg))
    assert.are.equal("n: 0", model.inspect(spec, { column = 1, data = spec.rows[1] }))
  end)

  it("drops the sign of a negative value that rounds to zero", function()
    local spec = assert(model.normalize({ columns = { "n" }, rows = { { -1e-7 }, { 1 } } }, cfg))
    assert.are.equal("0", spec.rows[1][1].text)
    spec = assert(model.normalize({ columns = { "n" }, rows = { { -4e-7 }, { 1.5 } } }, cfg))
    assert.are.equal("0.0", spec.rows[1][1].text)
  end)

  it("refuses a source column name with a newline, an escape character or no text", function()
    local function json(name, text)
      local path = vim.fn.tempname() .. ".json"
      assert(vim.fn.writefile({ text }, path) == 0)
      return model.normalize({ source = { format = "json", path = path } }, cfg)
    end
    local spec, err = json("esc", '[{"x\\u001b[31m":1}]')
    assert.is_nil(spec)
    assert.are.equal("source column 1 has an empty name or control characters; pick columns with source.columns", err)
    spec, err = json("blank", '[{"":1}]')
    assert.is_nil(spec)
    assert.are.equal("source column 1 has an empty name or control characters; pick columns with source.columns", err)
    local path = vim.fn.tempname() .. ".csv"
    local fh = assert(io.open(path, "wb")); fh:write('"a\nb",c\n1,2\n'); fh:close()
    spec, err = model.normalize({ source = { format = "csv", path = path } }, cfg)
    assert.is_nil(spec)
    assert.are.equal("source column 1 has an empty name or control characters; pick columns with source.columns", err)
  end)
end)

describe("number inference, invalid bytes, units and view eviction", function()
  it("keeps text columns whose strings would change as numbers", function()
    local spec = assert(model.normalize({ columns = { "zip", "ver", "n" }, rows = { { "02134", "1.10", "1.5" }, { "10001", "1.9", "2" } } }, cfg))
    assert.are.same({ "text", "text", "number" }, vim.tbl_map(function(c) return c.type end, spec.columns))
    assert.are.equal("02134", spec.rows[1][1].text)
    assert.are.equal("1.10", spec.rows[1][2].text)
  end)

  it("replaces overlong, out-of-range and cut-off UTF-8 sequences and C1 controls byte by byte", function()
    local text = require("straps_tables.text")
    local cases = {
      { "\193\129", "��" }, { "\192\129", "��" }, { "\224\129\129", "���" }, { "\240\128\129\129", "����" },
      { "\244\144\128\128", "����" }, { "\237\160\128", "���" }, { "a\226\130", "a��" }, { "a\194\133b", "a�b" },
      { "\224\160\128", "\224\160\128" }, { "\240\144\128\128", "\240\144\128\128" }, { "\244\143\191\191", "\244\143\191\191" },
    }
    for _, case in ipairs(cases) do
      assert.are.equal(case[2], (text.sanitize(case[1])), vim.inspect(case[1]))
    end
    assert.is_true(text.has_control("a\194\133b"))
    assert.is_false(text.has_control("a\194\160b"))
  end)

  it("replaces characters Neovim draws wider than 2 cells", function()
    local text = require("straps_tables.text")
    assert.are.same({ "a�b", true }, { text.sanitize("a\225\160\139b") })
    assert.are.same({ "a�b", true }, { text.sanitize("a\239\191\191b") })
  end)

  it("replaces only invalid bytes and counts the cell", function()
    local text = require("straps_tables.text")
    assert.are.same({ "señal�", true }, { text.sanitize("se\195\177al\255") })
    local spec = assert(model.normalize({ columns = { "w" }, rows = { { "se\195\177al\255" } } }, cfg))
    assert.matches("^1 cells", spec.notes[#spec.notes])
  end)

  it("refuses an empty unit", function()
    local spec, err = model.normalize({ columns = { { name = "n", unit = "" } }, rows = { { 1 } } }, cfg)
    assert.is_nil(spec)
    assert.are.equal("columns[1].unit must be a non-empty single-line string of at most 20 cells", err)
  end)

  it("redraws a view after :bunload when it is shown again", function()
    tables.show_table(base)
    local b, win = last_view()
    vim.api.nvim_set_current_win(win)
    vim.cmd("enew")
    vim.cmd("bunload " .. b)
    vim.cmd("buffer " .. b)
    assert.matches("^name", lines_of(b)[1])
  end)

  it("evicts the view shown only in the reused window, and refuses when every view is shown elsewhere", function()
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if view.get(b) then pcall(vim.api.nvim_buf_delete, b, { force = true }) end
    end
    vim.wait(50)
    tables.show_table(base)
    local first, win = last_view()
    local wins = { win }
    for _ = 2, 20 do
      tables.show_table(base)
      local b = last_view()
      vim.cmd("tabnew")
      vim.api.nvim_win_set_buf(0, b)
      wins[#wins + 1] = vim.api.nvim_get_current_win()
      vim.cmd("tabprevious")
    end
    vim.api.nvim_win_set_buf(win, first)
    tables.show_table(base)
    assert.is_false(vim.api.nvim_buf_is_valid(first))
    vim.cmd("tabnew")
    assert.are.equal("show_table: view history is full; close a table or tree window before opening another",
      tables.show_table(base))
  end)
end)

describe("typed number columns, ref cells and NUL bytes", function()
  it("parses decimal and exponent strings in a column typed number and keeps the written decimals", function()
    local spec = assert(model.normalize({ columns = { { name = "p", type = "number" } }, rows = { { "12.50" }, { "1e3" }, { "1.0" } } }, cfg))
    assert.are.same({ "12.50", "1000.00", "1.00" }, { spec.rows[1][1].text, spec.rows[2][1].text, spec.rows[3][1].text })
    assert.are.equal(12.5, spec.rows[1][1].number)
    spec = assert(model.normalize({ columns = { { name = "p", type = "number" } }, rows = { { "1.1234567" } } }, cfg))
    assert.are.equal("1.123457", spec.rows[1][1].text)
  end)

  it("refuses a JSON source with more keys than max_columns before copying its rows", function()
    local items = {}
    for i = 1, 5000 do items[i] = ('{"k%d":1}'):format(i) end
    local path = work .. "/many_keys.json"
    assert(vim.fn.writefile({ "[" .. table.concat(items, ",") .. "]" }, path) == 0)
    local start = vim.uv.hrtime()
    local spec, err = model.normalize({ source = { format = "json", path = path } }, cfg)
    assert.is_true((vim.uv.hrtime() - start) / 1e6 < 500)
    assert.is_nil(spec)
    assert.are.equal("table has 5000 columns; max_columns is 30; pick columns with source.columns", err)
    spec, err = model.normalize({ source = { format = "json", path = path, columns = vim.tbl_map(function(i) return "k" .. i end, vim.fn.range(1, 31)) } }, cfg)
    assert.is_nil(spec)
    assert.are.equal("table has 31 columns; max_columns is 30; pick columns with source.columns", err)
  end)

  it("shows large decimals as written and infers them as numbers", function()
    local spec = assert(model.normalize({ columns = { "n" }, rows = { { 98765432109.87 }, { 0.30000000000000004 } } }, cfg))
    assert.are.same({ "98765432109.87", "0.30" }, { spec.rows[1][1].text, spec.rows[2][1].text })
    local path = write("amounts.csv", { "amount", "5.5", "10.25", "98765432109.87" })
    spec = assert(model.normalize({ source = { format = "csv", path = path } }, cfg))
    assert.are.equal("number", spec.columns[1].type)
    assert.are.equal("98765432109.87", spec.rows[3][1].text)
    spec = assert(model.normalize({ columns = { "n" }, rows = { { 1.5e-5 }, { 1e20 } } }, cfg))
    assert.are.same({ "0.000015", "100000000000000000000.000000" }, { spec.rows[1][1].text, spec.rows[2][1].text })
  end)

  it("shows a JSON number in a text column with every significant digit", function()
    local path = work .. "/digits.json"
    assert(vim.fn.writefile({ '[{"id":1234567890123456},{"id":"n/a"},{"id":0.30000000000000004}]' }, path) == 0)
    local spec = assert(model.normalize({ source = { format = "json", path = path } }, cfg))
    assert.are.same({ "1234567890123456", "n/a", "0.30000000000000004" },
      vim.tbl_map(function(r) return r[1].text end, spec.rows))
  end)

  it("refuses a JSON source whose rows have no keys", function()
    local path = work .. "/no_keys.json"
    assert(vim.fn.writefile({ "[{}]" }, path) == 0)
    local spec, err = model.normalize({ source = { format = "json", path = path } }, cfg)
    assert.is_nil(spec)
    assert.are.equal("source has no columns", err)
  end)

  it("types a CSV column as number through source.columns", function()
    local path = write("prices.csv", { "item,price", "a,1.50", "b,10.00", "c,2.25" })
    local spec = assert(model.normalize({ source = { format = "csv", path = path, columns = { "item", { name = "price", type = "number" } } } }, cfg))
    assert.are.equal("number", spec.columns[2].type)
    assert.are.equal("10.00", spec.rows[2][2].text)
  end)

  it("refuses a ref cell with a newline or an escape character", function()
    for _, cell in ipairs({ "a\nb:3", "a\27b:3" }) do
      local spec, err = model.normalize({ columns = { { name = "at", type = "ref" } }, rows = { { cell } } }, cfg)
      assert.is_nil(spec)
      assert.are.equal("row 1 column at must be path:line or path:line:col", err)
    end
  end)

  it("notes a table wider than the window", function()
    local columns, row = {}, {}
    for i = 1, 30 do columns[i] = "column_" .. i; row[i] = string.rep("v", 20) end
    local msg = tables.show_table({ columns = columns, rows = { row, row, row } })
    assert.matches("wider than the window %(%d+ > %d+ cells%)", msg)
  end)

  it("refuses a column unit over 20 cells", function()
    local spec, err = model.normalize({ columns = { { name = "a", unit = string.rep("u", 21) } }, rows = { { 1 } } }, cfg)
    assert.is_nil(spec)
    assert.are.equal("columns[1].unit must be a non-empty single-line string of at most 20 cells", err)
  end)

  it("shows a wide number in compact form without an ellipsis", function()
    local narrow = vim.tbl_extend("force", cfg, { max_cell_width = 8 })
    local spec = assert(model.normalize({ columns = { "n" }, rows = { { 123456789012 } } }, narrow))
    local lines = model.render(spec, { filters = {} }, narrow).lines
    assert.truthy(table.concat(lines, "\n"):find("1.23e+11", 1, true))
  end)

  it("replaces format characters, encoded surrogates and 5-byte sequences in text cells", function()
    local cells = { "a\226\128\174b", "a\226\128\139b", "a\239\187\191b", "a\194\173b", "a\243\160\128\129b", "a\237\160\128b", "a\248\136\128\128\128b" }
    local rows = {}
    for i, c in ipairs(cells) do rows[i] = { c } end
    local spec = assert(model.normalize({ columns = { "t" }, rows = rows }, cfg))
    for i = 1, 4 do assert.are.equal("a�b", spec.rows[i][1].text, i) end
    assert.are.equal("a�b", spec.rows[5][1].text)
    assert.are.equal("a���b", spec.rows[6][1].text)
    assert.are.equal("a�����b", spec.rows[7][1].text)
    assert.are.same({ "7 cells had control or unprintable characters replaced" }, spec.notes)
  end)

  it("opens a table with a 200000-character cell within a second", function()
    local start = vim.uv.hrtime()
    local msg = tables.show_table({ columns = { "a" }, rows = { { string.rep("x", 200000) }, { "b" }, { "c" } } })
    assert.matches("^opened a table", msg)
    assert.is_true((vim.uv.hrtime() - start) / 1e6 < 1000)
  end)

  it("shows a number too small for the decimal count as 0", function()
    local spec = assert(model.normalize({ columns = { "a" }, rows = { { -1e-300 }, { 1.5 }, { 2 } } }, cfg))
    assert.are.same({ "0.0", "1.5", "2.0" }, { spec.rows[1][1].text, spec.rows[2][1].text, spec.rows[3][1].text })
  end)

  it("cuts a wide-character cell to the column width", function()
    local narrow = vim.tbl_extend("force", cfg, { max_cell_width = 8 })
    local spec = assert(model.normalize({ columns = { "a" }, rows = { { string.rep("中", 40) }, { "b" }, { "c" } } }, narrow))
    local lines = model.render(spec, { filters = {} }, narrow).lines
    local hit
    for _, line in ipairs(lines) do if line:find("中", 1, true) then hit = line end end
    assert.truthy(hit:find("中中中…", 1, true))
    assert.is_nil(hit:find("中中中中", 1, true))
  end)

  it("replaces a NUL byte in a text cell and counts the cell", function()
    local spec = assert(model.normalize({ columns = { "a" }, rows = { { "x\0y" }, { "z" }, { "w" } } }, cfg))
    assert.are.equal("x�y", spec.rows[1][1].text)
    assert.are.same({ "1 cells had control or unprintable characters replaced" }, spec.notes)
  end)

end)
