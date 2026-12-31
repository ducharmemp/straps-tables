dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local tables = require("straps_tables")
local model = require("straps_tables.tree")
local view = require("straps_tables.view")
tables.register()

local unpack = unpack or table.unpack
local function pack(...) return { n = select("#", ...), ... } end

local work = assert(vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ":h"))) .. "/trees_" .. vim.uv.hrtime()
vim.fn.mkdir(work, "p")
vim.fn.chdir(work)
local function write(name, lines)
  local path = work .. "/" .. name
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  assert(vim.fn.writefile(lines, path) == 0)
  return path
end

local cfg = tables.config

local function drive(thunk)
  local out, raised, finished, co
  local ctx = {
    await = function(start)
      local resolved = false
      start(function(...)
        if resolved then return end
        resolved = true
        local a = pack(...)
        vim.schedule(function()
          if coroutine.status(co) == "suspended" then
            local ok, e = coroutine.resume(co, unpack(a, 1, a.n))
            if not ok then finished = true; error(e) end
          end
        end)
      end)
      return coroutine.yield()
    end,
  }
  co = coroutine.create(function()
    local ok, a, b = pcall(thunk, ctx)
    if ok then out = { a, b } else raised = tostring(a) end
    finished = true
  end)
  assert(coroutine.resume(co))
  vim.wait(10000, function() return finished end, 10)
  assert(finished, "drive: thunk did not finish")
  assert(not raised, raised)
  return out[1], out[2]
end

local function render(spec, state)
  return model.render(spec, vim.tbl_extend("force", { by_value = false }, state or {}), cfg)
end

local function last_view()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local b = vim.api.nvim_win_get_buf(win)
    if view.get(b) then return b, win end
  end
end

after_each(function()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if view.get(vim.api.nvim_win_get_buf(win)) and #vim.api.nvim_list_wins() > 1 then vim.api.nvim_win_close(win, true) end
  end
end)

local sizes = { unit = "KiB", nodes = {
  { id = "root" }, { id = "src", parent = "root" }, { id = "a.lua", parent = "src", value = 30 },
  { id = "b.lua", parent = "src", value = 10 }, { id = "doc", parent = "root", value = 60 },
} }

describe("nodes", function()
  it("sums children into parents without values", function()
    local spec = assert(model.normalize(sizes, nil, cfg))
    local by = {}
    for _, n in ipairs(spec.tree.nodes) do by[n.id] = n end
    assert.are.equal(40, by.src.total)
    assert.are.equal(100, by.root.total)
    assert.is_true(by.root.derived)
    assert.are.equal(3, spec.tree.depth)
  end)

  it("keeps a parent's own value and marks it when below the children's sum", function()
    local spec = assert(model.normalize({ nodes = { { id = "p", value = 5 }, { id = "c", parent = "p", value = 8 } } }, nil, cfg))
    assert.are.equal(5, spec.tree.nodes[1].total)
    assert.is_true(spec.tree.nodes[1].short)
    assert.are.same({ "1 nodes have a value below their children's sum (marked !)" }, spec.notes)
  end)

  local refusals = {
    { "an empty list", { nodes = {} }, "the tree has no nodes" },
    { "an unknown parent", { nodes = { { id = "a", parent = "z" } } }, 'node 1: unknown parent "z"' },
    { "a duplicate id", { nodes = { { id = "a" }, { id = "a" } } }, "node 2: duplicate id a" },
    { "a parent cycle", { nodes = { { id = "r" }, { id = "a", parent = "b" }, { id = "b", parent = "a" } } }, "parent cycle through a" },
    { "a non-finite value", { nodes = { { id = "a", value = math.huge } } }, "nodes[1].value must be a finite number" },
    { "nodes with a source", { nodes = {}, source = { files = { path = "." } } }, "source cannot be combined with nodes" },
    { "an unknown node key", { nodes = { { id = "a", size = 1 } } }, "nodes[1] has unknown key size" },
  }
  for _, case in ipairs(refusals) do
    it("refuses " .. case[1], function()
      local spec, err = model.normalize(case[2], nil, cfg)
      assert.is_nil(spec)
      assert.are.equal(case[3], err)
    end)
  end

  it("refuses a tree deeper than max_depth", function()
    local spec, err = model.normalize({ nodes = { { id = "a" }, { id = "b", parent = "a" }, { id = "c", parent = "b" } } },
      nil, vim.tbl_extend("force", cfg, { max_depth = 2 }))
    assert.is_nil(spec)
    assert.are.equal("the tree is deeper than max_depth 2", err)
  end)

  it("refuses more nodes than max_nodes", function()
    local spec, err = model.normalize({ nodes = { { id = "a" }, { id = "b" } } }, nil, vim.tbl_extend("force", cfg, { max_nodes = 1 }))
    assert.is_nil(spec)
    assert.are.equal("the tree has 2 nodes; max_nodes is 1", err)
  end)
end)

describe("labels and values", function()
  it("uses the id for an empty or blank label", function()
    local spec = assert(model.normalize({ nodes = { { id = "r", label = "" }, { id = "c", parent = "r", label = "  " } } }, nil, cfg))
    assert.are.same({ "r", "c" }, { spec.tree.nodes[1].label, spec.tree.nodes[2].label })
  end)

  it("omits bars and shares for a group with a negative value", function()
    local spec = assert(model.normalize({ nodes = { { id = "r" }, { id = "a", parent = "r", value = 10 }, { id = "b", parent = "r", value = -5 } } }, nil, cfg))
    local out = render(spec)
    assert.is_nil(out.lines[2]:find("%%"))
    assert.is_nil(out.lines[3]:find("%%"))
    assert.matches("%-5$", out.lines[3])
    assert.matches("█", out.lines[2])
  end)

  it("shows a 0.0% share for zero-valued children of a positive parent", function()
    local spec = assert(model.normalize({ nodes = { { id = "r", value = 10 }, { id = "a", parent = "r", value = 0 }, { id = "b", parent = "r", value = 0 } } }, nil, cfg))
    local out = render(spec)
    assert.matches("0%.0%%$", out.lines[2])
    assert.matches("0%.0%%$", out.lines[3])
  end)

  it("formats very small and very large values in short form", function()
    local spec = assert(model.normalize({ nodes = { { id = "r" }, { id = "a", parent = "r", value = 0.001 }, { id = "b", parent = "r", value = 1e300 } } }, nil, cfg))
    local out = render(spec)
    assert.matches("0%.001", out.lines[2])
    assert.matches("1e%+300", out.lines[3])
  end)
end)

describe("render", function()
  it("draws guides, values, bars scaled to the largest sibling, and shares", function()
    local out = render(assert(model.normalize(sizes, nil, cfg)))
    assert.are.same({
      "root         100 KiB  ████████████████",
      "├─ src        40 KiB  ██████████▋        40.0%",
      "│  ├─ a.lua   30 KiB  ████████████████   75.0%",
      "│  └─ b.lua   10 KiB  █████▍             25.0%",
      "└─ doc        60 KiB  ████████████████   60.0%",
    }, out.lines)
  end)

  it("orders children by value with equal values in input order and children without a value last", function()
    local spec = assert(model.normalize({ nodes = {
      { id = "r" }, { id = "x", parent = "r", value = 1 }, { id = "y", parent = "r" },
      { id = "z", parent = "r", value = 1 }, { id = "w", parent = "r", value = 2 },
    } }, nil, cfg))
    local out = render(spec, { by_value = true })
    assert.are.same({ "├─ w", "├─ x", "├─ z", "└─ y" },
      vim.tbl_map(function(l) return l:sub(1, #"├─ w") end, vim.list_slice(out.lines, 2, 5)))
  end)

  it("shows a share of 0.0% without a sign for a CSV value of -0", function()
    local path = write("negzero.csv", { "id,parent,v", "r,,", "a,r,5", "b,r,-0" })
    local out = render(assert(model.normalize({ source = { format = "csv", path = path, id = "id", parent = "parent", value = "v" } }, nil, cfg)))
    assert.is_nil(out.lines[3]:find("-0", 1, true), out.lines[3])
    assert.matches("0%.0%%$", out.lines[3])
  end)

  it("shows no share when the siblings' total is zero", function()
    local out = render(assert(model.normalize({ nodes = {
      { id = "r" }, { id = "a", parent = "r", value = 0 }, { id = "b", parent = "r", value = 0 },
    } }, nil, cfg)))
    for _, line in ipairs(out.lines) do assert.is_nil(line:find("%%"), line) end
  end)

  it("orders children by value when asked", function()
    local out = render(assert(model.normalize(sizes, nil, cfg)), { by_value = true })
    assert.matches("^├─ doc", out.lines[2])
    assert.matches("^└─ src", out.lines[3])
  end)

  it("folds each parent over its descendants, deepest first", function()
    local out = render(assert(model.normalize(sizes, nil, cfg)))
    assert.are.same({ { 2, 4, 2, "src" }, { 1, 5, 1, "root" } }, out.folds)
  end)

  it("marks a short parent with ! and a warning highlight", function()
    local out = render(assert(model.normalize({ nodes = { { id = "p", value = 5 }, { id = "c", parent = "p", value = 8 } } }, nil, cfg)))
    assert.matches("^p !", out.lines[1])
    local warn
    for _, s in ipairs(out.spans) do
      if s.group == "StrapsTreeWarn" then warn = s end
    end
    assert.are.equal("!", out.lines[1]:sub(warn.col_start + 1, warn.col_end))
  end)
end)

describe("CSV and JSON sources", function()
  it("keeps every digit of a JSON number id and refuses one that cannot be kept exact", function()
    local path = write("big_ids.json", { '[{"id":123456789012343,"p":null},{"id":123456789012344,"p":123456789012343}]' })
    local spec = assert(model.normalize({ source = { format = "json", path = path, id = "id", parent = "p" } }, nil, cfg))
    assert.are.same({ "123456789012343", "123456789012344" }, vim.tbl_map(function(n) return n.id end, spec.tree.nodes))
    assert.are.equal("123456789012343", spec.tree.nodes[2].parent)
    path = write("huge_ids.json", { '[{"id":9007199254740993,"p":null}]' })
    local _, err = model.normalize({ source = { format = "json", path = path, id = "id", parent = "p" } }, nil, cfg)
    assert.are.equal("row 1 column id holds a number that cannot be kept exact; write it as a string", err)
    path = write("huge_parent.json", { '[{"id":"a","p":1e300}]' })
    _, err = model.normalize({ source = { format = "json", path = path, id = "id", parent = "p" } }, nil, cfg)
    assert.are.equal("row 1 column p holds a number that cannot be kept exact; write it as a string", err)
  end)

  it("refuses a JSON parent that is not text and a missing or empty JSON id", function()
    for _, case in ipairs({
      { '[{"id":"a","p":true}]', "row 1 column p must be text" },
      { '[{"p":null},{"id":"b","p":null}]', "row 1 column id must be a non-empty value" },
      { '[{"id":"","p":null}]', "row 1 column id must be a non-empty value" },
    }) do
      local path = write("guard.json", { case[1] })
      local spec, err = model.normalize({ source = { format = "json", path = path, id = "id", parent = "p" } }, nil, cfg)
      assert.is_nil(spec)
      assert.are.equal(case[2], err)
    end
  end)

  it("reads a line number cell padded with blanks", function()
    local path = write("padded.csv", { "name,parent,file,line", "app,,src/app.lua, 12 " })
    local spec = assert(model.normalize({ source = { format = "csv", path = path, id = "name", parent = "parent",
      path_column = "file", line_column = "line" } }, nil, cfg))
    assert.are.same({ path = work .. "/src/app.lua", line = 12 }, spec.tree.nodes[1].ref)
  end)

  it("builds a tree from id and parent columns with refs", function()
    local path = write("deps.csv", { "name,parent,kb,file,line", "app,,,src/app.lua,1", "json,app,12,src/json.lua,4", "http,app,30,," })
    local spec = assert(model.normalize({ source = { format = "csv", path = path, id = "name", parent = "parent", value = "kb",
      path_column = "file", line_column = "line" } }, nil, cfg))
    assert.are.equal(42, spec.tree.roots[1].total)
    assert.are.same({ path = work .. "/src/json.lua", line = 4 }, spec.tree.nodes[2].ref)
    assert.is_nil(spec.tree.nodes[3].ref)

    assert.are.same({ "source: " .. path .. " (3 rows)" }, spec.notes)
    assert.are.equal("csv", spec.kind)
  end)

  it("refuses a column the file does not have", function()
    local path = write("deps2.csv", { "name,parent", "app," })
    local spec, err = model.normalize({ source = { format = "csv", path = path, id = "name", parent = "parent", value = "nope" } }, nil, cfg)
    assert.is_nil(spec)
    assert.are.equal('source has no column "nope"', err)
  end)

  it("treats a blank value cell as no value", function()
    local path = write("blankv.csv", { "name,parent,v", "app,,  ", "a,app,3" })
    local spec = assert(model.normalize({ source = { format = "csv", path = path, id = "name", parent = "parent", value = "v" } }, nil, cfg))
    assert.are.equal(3, spec.tree.roots[1].total)
  end)

  it("refuses a bad line number or path in the ref columns", function()
    local cases = {
      { { "name,parent,file,line", "a,,x.lua,0x10" }, "row 1 column line must be a line number from 1" },
      { { "name,parent,file,line", "a,,x.lua,1e300" }, "row 1 column line must be a line number from 1" },
      { { "name,parent,file,line", "a,,,4" }, "row 1 column file must be a single-line path" },
      { { "name,parent,file,line", "a,,y\27z.lua,4" }, "row 1 column file must be a single-line path" },
    }
    for k, case in ipairs(cases) do
      local path = write("badref" .. k .. ".csv", case[1])
      local spec, err = model.normalize({ source = { format = "csv", path = path, id = "name", parent = "parent",
        path_column = "file", line_column = "line" } }, nil, cfg)
      assert.is_nil(spec)
      assert.are.equal(case[2], err)
    end
  end)

  it("reads JSON with numeric ids", function()
    local path = write("t.json", { '[{"id":1,"p":null,"v":2},{"id":2,"p":1,"v":3}]' })
    local spec = assert(model.normalize({ source = { format = "json", path = path, id = "id", parent = "p", value = "v" } }, nil, cfg))
    assert.are.equal("2", spec.tree.nodes[2].id)
    assert.are.equal("1", spec.tree.nodes[2].parent)
  end)

  it("refuses a non-numeric value cell", function()
    local path = write("bad.csv", { "id,parent,v", "a,,x" })
    local spec, err = model.normalize({ source = { format = "csv", path = path, id = "id", parent = "parent", value = "v" } }, nil, cfg)
    assert.is_nil(spec)
    assert.are.equal("row 1 column v must be a finite number", err)
  end)

  it("refuses path_column without line_column", function()
    local spec, err = model.normalize({ source = { format = "csv", path = "x", id = "id", parent = "p", path_column = "f" } }, nil, cfg)
    assert.is_nil(spec)
    assert.are.equal("source.path_column and source.line_column go together", err)
  end)
end)

describe("files source", function()
  local root = work .. "/proj"
  write("proj/a.txt", { "1", "2", "3" })
  write("proj/sub/b.txt", { "x" })
  write("proj/sub/deep/c.txt", { "y", "z" })
  write("proj/.hidden", { "secret" })
  vim.uv.fs_symlink(root .. "/a.txt", root .. "/link")

  local function labels(spec)
    return vim.tbl_map(function(n) return n.label end, spec.tree.nodes)
  end

  it("measures lines, skips hidden names, lists symlinks without following them", function()
    local spec = assert(model.normalize({ source = { files = { path = root, measure = "lines" } } }, nil, cfg))
    assert.are.same({ "proj/", "a.txt", "link → " .. root .. "/a.txt", "sub/", "b.txt", "deep/", "c.txt" },
      vim.tbl_map(function(l) return (l:gsub("^.*/proj/$", "proj/")) end, labels(spec)))
    assert.are.equal(6, spec.tree.roots[1].total)
    assert.are.equal("lines", spec.unit)
  end)

  it("counts a symlink as one file under measure files", function()
    local spec = assert(model.normalize({ source = { files = { path = root, measure = "files" } } }, nil, cfg))
    assert.are.equal(4, spec.tree.roots[1].total)
  end)

  it("stops at depth and marks the cut directory", function()
    local spec = assert(model.normalize({ source = { files = { path = root, depth = 1, measure = "files" } } }, nil, cfg))
    assert.is_true(vim.tbl_contains(labels(spec), "sub/ …"))
    assert.is_false(vim.tbl_contains(labels(spec), "b.txt"))
  end)

  it("includes hidden names on request and measures bytes by default", function()
    local spec = assert(model.normalize({ source = { files = { path = root, hidden = true } } }, nil, cfg))
    assert.is_true(vim.tbl_contains(labels(spec), ".hidden"))
    assert.are.equal("B", spec.unit)
  end)

  it("truncates at max_nodes, counts the undrawn entries and marks their directories", function()
    local spec = assert(model.normalize({ source = { files = { path = root } } }, nil, vim.tbl_extend("force", cfg, { max_nodes = 4 })))
    assert.are.equal(4, #spec.tree.nodes)
    assert.are.equal("sub/ …", spec.tree.nodes[4].label)
    assert.are.equal("truncated at max_nodes 4, 2 entries not drawn in the directories marked …, whose undrawn subdirectories were not read", spec.notes[2])
    spec = assert(model.normalize({ source = { files = { path = root } } }, nil, vim.tbl_extend("force", cfg, { max_nodes = 3 })))
    assert.matches(" …$", spec.tree.nodes[1].label)
    assert.matches("max_nodes 3, 1 entries", spec.notes[2])
  end)

  it("counts lines of empty files and files without a trailing newline, and skips files over 4 MiB", function()
    local dir = work .. "/lines"
    vim.fn.mkdir(dir, "p")
    local function raw(name, data) local fh = assert(io.open(dir .. "/" .. name, "wb")); fh:write(data); fh:close() end
    raw("empty", "")
    raw("open", "a\nb")
    raw("big", string.rep("x\n", 2 * 1024 * 1024 + 1))
    local spec = assert(model.normalize({ source = { files = { path = dir, measure = "lines" } } }, nil, cfg))
    local by = {}
    for _, n in ipairs(spec.tree.nodes) do by[n.label] = n end
    assert.are.equal(0, by.empty.value)
    assert.are.equal(2, by.open.value)
    assert.is_nil(by.big.value)
    assert.are.equal("1 files over 4 MiB or unreadable have no line count", spec.notes[2])
  end)

  it("stops counting lines once the files read reach max_lines_total", function()
    local dir = work .. "/budget"
    vim.fn.mkdir(dir, "p")
    for _, name in ipairs({ "a", "b", "c", "d" }) do
      local fh = assert(io.open(dir .. "/" .. name, "wb")); fh:write(string.rep("x\n", 50)); fh:close()
    end
    local saved = model.max_lines_total
    model.max_lines_total = 250
    local ok, spec = pcall(model.normalize, { source = { files = { path = dir, measure = "lines" } } }, nil, cfg)
    model.max_lines_total = saved
    assert.is_true(ok, spec)
    local by = {}
    for _, n in ipairs(spec.tree.nodes) do by[n.label] = n end
    assert.are.same({ 50, 50 }, { by.a.value, by.b.value })
    assert.is_nil(by.c.value)
    assert.is_nil(by.d.value)
    assert.are.equal("2 files after the first 64 MiB read have no line count", spec.notes[#spec.notes])
    assert.are.equal(64 * 1024 * 1024, model.max_lines_total)
  end)

  it("labels the filesystem root with one slash", function()
    local spec = assert(model.normalize({ source = { files = { path = "/", depth = 1, measure = "files" } } }, nil,
      vim.tbl_extend("force", cfg, { max_nodes = 2 })))
    assert.are.equal("/ …", spec.tree.nodes[1].label)
  end)

  it("refuses a path that is not a directory", function()
    local spec, err = model.normalize({ source = { files = { path = root .. "/a.txt" } } }, nil, cfg)
    assert.is_nil(spec)
    assert.are.equal("source.files.path must be a directory: " .. root .. "/a.txt", err)
  end)

  it("refuses files with another source key", function()
    local spec, err = model.normalize({ source = { files = { path = root }, format = "csv" } }, nil, cfg)
    assert.is_nil(spec)
    assert.are.equal("source.files must be the only key in source", err)
  end)
end)

local server = { encoding = "utf-16", symbols = true, flat = false, linger = false, extra = false, mode = nil, log = {} }
local function fake_cmd(dispatchers)
  local closing = false
  return {
    request = function(method, params, callback)
      local result
      if method == "textDocument/documentSymbol" and server.mode == "refuse" then return false end
      if method == "textDocument/documentSymbol" and server.mode == "hang" then return true, 7 end
      if method == "textDocument/documentSymbol" and server.mode == "error" then
        vim.schedule(function() callback({ code = -32603, message = server.message or "boom" }, nil) end)
        return true, 1
      end
      if method == "initialize" then
        result = { capabilities = { positionEncoding = server.encoding, documentSymbolProvider = server.symbols } }
      elseif method == "textDocument/documentSymbol" then
        server.uri = params.textDocument.uri
        local function r(a, b) return { start = { line = a, character = 0 }, ["end"] = { line = b, character = 0 } } end
        if server.mode == "empty" then
          result = {}
        elseif server.count then
          result = {}
          for i = 1, server.count do result[i] = { name = "s" .. i, kind = 12, range = r(0, 0), selectionRange = r(0, 0) } end
        elseif server.flat then
          result = { { name = "f", kind = 12, location = { uri = params.textDocument.uri, range = r(0, 1) } } }
        else
          result = {
            { name = "M", kind = 2, range = r(0, 9), selectionRange = r(0, 0), children = {
              { name = "parse", kind = 12, range = r(1, 5), selectionRange = r(1, 1) },
              { name = "lex", kind = 12, range = r(6, 8), selectionRange = r(7, 7) },
            } },
          }
          if server.extra then
            result[2] = { name = "N", kind = 2, range = r(9, 9), selectionRange = r(9, 9), children = {
              { name = "inner", kind = 12, range = r(9, 9), selectionRange = r(9, 9) },
            } }
          end
        end
      end
      vim.schedule(function() callback(nil, result) end)
      return true, 1
    end,
    notify = function(method, params)
      server.log[#server.log + 1] = { method = method, params = params }
      return true
    end,
    is_closing = function() return closing end,
    terminate = function()
      if closing then return end
      closing = true
      if not server.linger then vim.schedule(function() dispatchers.on_exit(0, 0) end) end
    end,
  }
end

local clients = {}
local function attach(path)
  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  local id = vim.lsp.start({ name = "fake-symbols-" .. (#clients + 1) .. "-" .. vim.uv.hrtime(), cmd = fake_cmd, root_dir = work },
    { bufnr = buf, reuse_client = function() return false end })
  vim.wait(2000, function()
    local c = vim.lsp.get_client_by_id(id)
    return c and c.initialized
  end, 10)
  clients[#clients + 1] = id
end

describe("lsp_symbols source", function()
  local file = write("mod.lua", { "local M = {}", "", "", "", "", "", "", "", "", "return M" })

  it("refuses a file that is not open in a buffer and does not load it", function()
    local closed = write("closed.lua", { "return 1" })
    local fifo = work .. "/pipe.lua"
    assert(vim.fn.system({ "mkfifo", fifo }) == "" and vim.v.shell_error == 0)
    for _, path in ipairs({ closed, fifo }) do
      local spec, err = drive(function(ctx) return model.normalize({ source = { lsp_symbols = { path = path } } }, ctx, cfg) end)
      assert.is_nil(spec)
      assert.are.equal(path .. " is not open in a buffer; open it in Neovim first", err)
      assert.are.equal(0, vim.fn.bufexists(path))
    end
    local spec, err = drive(function(ctx) return model.normalize({ source = { lsp_symbols = { path = work .. "/missing.lua" } } }, ctx, cfg) end)
    assert.is_nil(spec)
    assert.are.equal("no such file: " .. work .. "/missing.lua", err)
  end)

  it("uses a buffer that is open under a relative path", function()
    attach(file)
    local spec = drive(function(ctx) return model.normalize({ source = { lsp_symbols = { path = "mod.lua" } } }, ctx, cfg) end)
    assert.are.equal(3, #spec.tree.nodes)
  end)

  it("counts the descendants of symbols dropped at max_nodes", function()
    server.extra = true
    attach(file)
    local spec = drive(function(ctx)
      return model.normalize({ source = { lsp_symbols = { path = file } } }, ctx, vim.tbl_extend("force", cfg, { max_nodes = 3 }))
    end)
    server.extra = false
    assert.are.equal(3, #spec.tree.nodes)
    assert.are.equal("truncated at max_nodes 3, 2 symbols not drawn", spec.notes[2])
  end)
  local function normalize()
    return drive(function(ctx) return model.normalize({ source = { lsp_symbols = { path = file } } }, ctx, cfg) end)
  end
  after_each(function()
    for _, id in ipairs(clients) do
      local c = vim.lsp.get_client_by_id(id)
      if c then c:stop(true) end
    end
    vim.wait(2000, function()
      for _, id in ipairs(clients) do
        if vim.lsp.get_client_by_id(id) then return false end
      end
      return true
    end, 10)
    clients = {}
    server.symbols, server.flat, server.linger, server.mode, server.log, server.message, server.count = true, false, false, nil, {}, nil, nil
  end)

  it("builds a symbol tree with line counts and refs", function()
    attach(file)
    local spec = assert(normalize())
    assert.are.equal("file://" .. file, server.uri)
    assert.are.same({ "M Module", "parse Function", "lex Function" }, vim.tbl_map(function(n) return n.label end, spec.tree.nodes))
    assert.are.same({ 10, 5, 3 }, vim.tbl_map(function(n) return n.total end, spec.tree.nodes))
    assert.are.same({ path = file, line = 2 }, spec.tree.nodes[2].ref)
    assert.are.same({ path = file, line = 8 }, spec.tree.nodes[3].ref)
    assert.are.equal("lines", spec.unit)
  end)

  it("refuses flat SymbolInformation results", function()
    server.flat = true
    attach(file)
    local spec, err = normalize()
    assert.is_nil(spec)
    assert.are.equal("the server returned flat SymbolInformation; show_tree needs hierarchical DocumentSymbol results", err)
  end)

  it("refuses when the server lacks document symbols", function()
    server.symbols = false
    attach(file)
    local spec, err = normalize()
    assert.is_nil(spec)
    assert.are.equal("no attached LSP server supports document symbols", err)
  end)

  local function with_result(result)
    local lsp = require("straps_tables.lsp")
    local saved = lsp.request
    lsp.request = function() return result end
    attach(file)
    local spec, err = normalize()
    lsp.request = saved
    return spec, err
  end

  it("refuses a result that is an object or holds a non-table entry", function()
    assert.are.same({ nil, "documentSymbol returned a malformed result" }, { with_result({ foo = 1 }) })
    assert.are.same({ nil, "documentSymbol returned a malformed result" }, { with_result({ { name = "a", kind = 12 }, 5 }) })
  end)

  it("refuses flat SymbolInformation anywhere in the list", function()
    local function r(a, b) return { start = { line = a, character = 0 }, ["end"] = { line = b, character = 0 } } end
    local spec, err = with_result({ { name = "a", kind = 12, range = r(0, 1), selectionRange = r(0, 0) },
      { name = "b", kind = 12, location = { uri = "file://" .. file, range = r(2, 3) } } })
    assert.is_nil(spec)
    assert.matches("flat SymbolInformation", err)
  end)

  it("gives no value or ref for malformed positions", function()
    local spec = assert(with_result({ { name = "a", kind = 12, range = { start = { line = "a" }, ["end"] = { line = 3 } },
      selectionRange = "bad" } }))
    assert.is_nil(spec.tree.nodes[1].value)
    assert.is_nil(spec.tree.nodes[1].ref)
  end)

  it("reports a server error", function()
    server.mode = "error"
    attach(file)
    local spec, err = normalize()
    assert.is_nil(spec)
    assert.are.equal("documentSymbol boom", err)
  end)

  it("refuses at once when the client does not send the request", function()
    server.mode = "refuse"
    attach(file)
    local start = vim.uv.now()
    local spec, err = normalize()
    assert.is_nil(spec)
    assert.are.equal("documentSymbol request failed", err)
    assert.is_true(vim.uv.now() - start < 2000)
  end)

  it("refuses an empty symbol list", function()
    server.mode = "empty"
    attach(file)
    local spec, err = normalize()
    assert.is_nil(spec)
    assert.are.equal("the server returned no symbols for " .. file, err)
  end)

  it("escapes control characters in a language server error message", function()
    server.mode, server.message = "error", "boom\27[2J\7"
    attach(file)
    local spec, err = normalize()
    assert.is_nil(spec)
    assert.are.equal("documentSymbol boom\\x1B[2J\\x07", err)
  end)

  it("ends a request at once when the buffer is unloaded", function()
    server.mode = "hang"
    attach(file)
    vim.defer_fn(function() vim.api.nvim_buf_delete(vim.fn.bufnr(file), { force = true }) end, 100)
    local start = vim.uv.hrtime()
    local spec, err = normalize()
    assert.is_nil(spec)
    assert.are.equal("documentSymbol stopped: the buffer was unloaded or its language server detached", err)
    assert.is_true((vim.uv.hrtime() - start) / 1e6 < 2500)
  end)

  it("ends a request at once when the language server stops", function()
    server.mode = "hang"
    attach(file)
    vim.defer_fn(function() for _, id in ipairs(clients) do vim.lsp.get_client_by_id(id):stop(true) end end, 100)
    local start = vim.uv.hrtime()
    local spec, err = normalize()
    assert.is_nil(spec)
    assert.are.equal("documentSymbol stopped: the buffer was unloaded or its language server detached", err)
    assert.is_true((vim.uv.hrtime() - start) / 1e6 < 2500)
  end)

  it("pauses for the event loop once per symbol read and once per node built", function()
    server.count = 50
    attach(file)
    local pace = require("straps_tables.pace")
    local function awaits(slice)
      local saved, count = pace.slice_ms, 0
      pace.slice_ms = slice
      local spec, err = drive(function(ctx)
        local wrapped = setmetatable({ await = function(start) count = count + 1; return ctx.await(start) end }, { __index = ctx })
        return model.normalize({ source = { lsp_symbols = { path = file } } }, wrapped, cfg)
      end)
      pace.slice_ms = saved
      assert.is_not_nil(spec, err)
      return count
    end
    assert.are.equal(2 * server.count, awaits(0) - awaits(1e9))
  end)

  it("stops reading symbols when the turn is cancelled", function()
    server.count = 50
    attach(file)
    local pace = require("straps_tables.pace")
    local saved = pace.slice_ms
    pace.slice_ms = 0
    local awaits = 0
    local spec, err = drive(function(ctx)
      local wrapped = setmetatable({
        cancelled = function() return awaits >= 5 end,
        await = function(start) awaits = awaits + 1; return ctx.await(start) end,
      }, { __index = ctx })
      return model.normalize({ source = { lsp_symbols = { path = file } } }, wrapped, cfg)
    end)
    pace.slice_ms = saved
    assert.is_nil(spec)
    assert.are.equal("cancelled", err)
    assert.are.equal(5, awaits)
  end)

  it("times out a request the server never answers and cancels it", function()
    server.mode = "hang"
    attach(file)
    local lsp = require("straps_tables.lsp")
    local saved = lsp.request_timeout_ms
    lsp.request_timeout_ms = 200
    local spec, err = normalize()
    lsp.request_timeout_ms = saved
    assert.is_nil(spec)
    assert.are.equal("documentSymbol timed out", err)
    local sent = false
    vim.wait(500, function()
      for _, entry in ipairs(server.log) do
        if entry.method == "$/cancelRequest" then sent = true end
      end
      return sent
    end, 10)
    assert.is_true(sent)
  end)

  it("stops on cancel and cancels the pending request", function()
    server.mode = "hang"
    attach(file)
    local spec, err = drive(function(ctx)
      local n, handlers, cancelled = 0, {}, false
      local wrapped = {
        on_cancel = function(fn) handlers[#handlers + 1] = fn end,
        cancelled = function() return cancelled end,
        await = function(start)
          n = n + 1
          if n ~= 2 then return ctx.await(start) end
          return ctx.await(function(resolve)
            start(resolve)
            cancelled = true
            for _, fn in ipairs(handlers) do fn() end
          end)
        end,
      }
      return model.normalize({ source = { lsp_symbols = { path = file } } }, wrapped, cfg)
    end)
    assert.is_nil(spec)
    assert.are.equal("cancelled", err)
    local sent = false
    vim.wait(500, function()
      for _, entry in ipairs(server.log) do
        if entry.method == "$/cancelRequest" then sent = true end
      end
      return sent
    end, 10)
    assert.is_true(sent)
  end)

  it("stops when the turn is cancelled while waiting for a client", function()
    local spec, err = drive(function()
      local wrapped = { cancelled = function() return true end, await = function() end }
      return model.normalize({ source = { lsp_symbols = { path = file } } }, wrapped, cfg)
    end)
    assert.is_nil(spec)
    assert.are.equal("cancelled", err)
  end)

  it("treats an await that returns nothing as a cancel", function()
    attach(file)
    local spec, err = drive(function(ctx)
      local n = 0
      local wrapped = { await = function(start)
        n = n + 1
        if n == 1 then return ctx.await(start) end
        start(function() end)
      end }
      return model.normalize({ source = { lsp_symbols = { path = file } } }, wrapped, cfg)
    end)
    assert.is_nil(spec)
    assert.are.equal("cancelled", err)
  end)

  it("skips a stopped client that is still listed", function()
    server.linger = true
    attach(file)
    local stale = vim.lsp.get_client_by_id(clients[#clients])
    stale:stop(true)
    vim.wait(500, function() return stale:is_stopped() end, 10)
    server.linger, server.symbols = false, false
    attach(file)
    local spec, err = normalize()
    assert.is_nil(spec)
    assert.are.equal("no attached LSP server supports document symbols", err)
  end)

  it("waits for a client that attaches after the call starts", function()
    local buf = vim.fn.bufadd(file)
    vim.fn.bufload(buf)
    vim.defer_fn(function()
      local id = vim.lsp.start({ name = "fake-symbols-late-" .. vim.uv.hrtime(), cmd = fake_cmd, root_dir = work },
        { bufnr = buf, reuse_client = function() return false end })
      clients[#clients + 1] = id
    end, 200)
    local spec, err = drive(function(ctx) return model.normalize({ source = { lsp_symbols = { path = file } } }, ctx, cfg) end)
    assert.is_not_nil(spec, err)
    assert.are.equal(3, #spec.tree.nodes)
  end)

  it("refuses when no client is attached", function()
    local lone = write("lone.lua", { "return 1" })
    vim.fn.bufload(vim.fn.bufadd(lone))
    local spec, err = drive(function(ctx) return model.normalize({ source = { lsp_symbols = { path = lone } } }, ctx, cfg) end)
    assert.is_nil(spec)
    assert.are.equal("no LSP client attached to " .. lone .. " yet; if a server is starting, retry in a few seconds", err)
  end)

  it("refuses without an asynchronous context", function()
    local spec, err = model.normalize({ source = { lsp_symbols = { path = file } } }, {}, cfg)
    assert.is_nil(spec)
    assert.are.equal("lsp_symbols requires an asynchronous Straps context", err)
  end)

  it("draws through show_tree with the source in the result", function()
    attach(file)
    local msg = drive(function(ctx) return tables.show_tree({ source = { lsp_symbols = { path = file } } }, ctx) end)
    assert.matches("^opened a tree %(3 nodes, depth 2; source: lsp_symbols%); source: lsp document symbols, values in lines", msg)
  end)
end)

describe("show_tree view", function()
  it("opens a tree buffer with manual folds per parent", function()
    local msg = tables.show_tree(vim.tbl_extend("force", sizes, { title = "Sizes" }))
    assert.matches("^opened a tree — Sizes %(5 nodes, depth 3; source: nodes%)", msg)
    local b, win = last_view()
    assert.are.equal("strapstree", vim.bo[b].filetype)
    assert.are.equal("manual", vim.wo[win].foldmethod)
    vim.api.nvim_win_call(win, function()
      assert.are.equal(1, vim.fn.foldlevel(1))
      assert.are.equal(2, vim.fn.foldlevel(3))
      vim.cmd("2foldclose")
      assert.are.equal(2, vim.fn.foldclosed(3))
    end)
  end)

  it("toggles child order and redraws the folds", function()
    tables.show_tree(sizes)
    local b, win = last_view()
    view.toggle_order(b)
    assert.matches("^├─ doc", vim.api.nvim_buf_get_lines(b, 1, 2, false)[1])
    assert.matches("children by value", vim.wo[win].winbar)
    vim.api.nvim_win_call(win, function() assert.are.equal(2, vim.fn.foldlevel(4)) end)
  end)

  it("returns a refusal for bad input", function()
    assert.are.equal("show_tree: the tree has no nodes", tables.show_tree({ nodes = {} }))
  end)
end)

describe("tree refusals, notes and view state", function()
  it("refuses an empty unit", function()
    local spec, err = model.normalize({ unit = "", nodes = { { id = "a" } } }, nil, cfg)
    assert.is_nil(spec)
    assert.are.equal("unit must be a non-empty single-line string of at most 20 cells", err)
  end)

  it("replaces a NUL byte in an id shown as a label and counts it", function()
    local msg = tables.show_tree({ nodes = { { id = "a\0b" } } })
    assert.are.equal("opened a tree (1 nodes, depth 1; source: nodes); 1 labels had control or unprintable characters replaced", msg)
  end)

  it("notes directories at the depth limit that have no value", function()
    write("limit/top.txt", { "1" })
    write("limit/src/deep/big.txt", { "x" })
    local spec = assert(model.normalize({ source = { files = { path = work .. "/limit", depth = 1 } } }, nil, cfg))
    assert.truthy(table.concat(spec.notes, "; "):find("1 directories at the depth limit have no value and are left out of their parents' totals", 1, true))
  end)

  it("notes directories that could not be read", function()
    write("locked/open.txt", { "1" })
    vim.fn.mkdir(work .. "/locked/shut", "p")
    vim.uv.fs_chmod(work .. "/locked/shut", 0)
    local spec = assert(model.normalize({ source = { files = { path = work .. "/locked" } } }, nil, cfg))
    vim.uv.fs_chmod(work .. "/locked/shut", 448)
    assert.truthy(table.concat(spec.notes, "; "):find("1 directories could not be read", 1, true))
  end)

  it("notes labels whose control characters were replaced", function()
    local spec = assert(model.normalize({ nodes = { { id = "a", label = "x\27y" } } }, nil, cfg))
    assert.truthy(table.concat(spec.notes, "; "):find("1 labels had control or unprintable characters replaced", 1, true))
  end)

  it("inspects a node with its sum, short mark and ref", function()
    local spec = assert(model.normalize({ unit = "KiB", nodes = {
      { id = "p", value = 1, ref = { path = work .. "/m.lua", line = 4 } }, { id = "c", parent = "p", value = 5 },
      { id = "q" }, { id = "d", parent = "q", value = 2 },
    } }, nil, cfg))
    local by = {}
    for _, n in ipairs(spec.tree.nodes) do by[n.id] = n end
    assert.are.equal("p · 1 KiB · below its children's sum · m.lua:4", model.inspect(spec, { node = by.p }))
    assert.are.equal("q · 2 KiB (sum of children)", model.inspect(spec, { node = by.q }))
  end)

  it("highlights a value derived from children as StrapsTreeDerived", function()
    local rendered = render(assert(model.normalize(sizes, nil, cfg)))
    local groups = {}
    for _, span in ipairs(rendered.spans) do groups[span.row] = groups[span.row] or {}; groups[span.row][span.group] = true end
    assert.is_true(groups[0].StrapsTreeDerived)
    assert.is_nil(groups[2].StrapsTreeDerived)
  end)

  it("opens a node's ref with gf", function()
    local target = write("gf_target.lua", { "a", "b", "c" })
    tables.show_tree({ nodes = { { id = "root" }, { id = "leaf", parent = "root", ref = { path = target, line = 2 } } } })
    local b, win = last_view()
    vim.api.nvim_set_current_win(win)
    vim.api.nvim_win_set_cursor(win, { 2, 0 })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("gf", true, false, true), "x", false)
    local shown
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(w)) == target then shown = w end
    end
    assert.is_not_nil(shown)
    assert.are.equal(2, vim.api.nvim_win_get_cursor(shown)[1])
    assert.are.equal(b, vim.api.nvim_win_get_buf(win))
  end)

  it("keeps closed folds closed after s reorders children", function()
    tables.show_tree(sizes)
    local b, win = last_view()
    vim.api.nvim_win_call(win, function() vim.cmd("2foldclose") end)
    view.toggle_order(b)
    local src_line
    for i, line in ipairs(vim.api.nvim_buf_get_lines(b, 0, -1, false)) do
      if line:find("src") then src_line = i end
    end
    vim.api.nvim_win_call(win, function()
      assert.are.equal(src_line, vim.fn.foldclosed(src_line))
      assert.are.equal(-1, vim.fn.foldclosed(1))
    end)
  end)

  it("opens a horizontal split", function()
    local before = vim.api.nvim_win_get_width(0)
    tables.show_tree({ split = "horizontal", nodes = { { id = "a" } } })
    local _, win = last_view()
    assert.are.equal(before, vim.api.nvim_win_get_width(win))
    assert.is_true(vim.api.nvim_win_get_height(win) < vim.o.lines - 3)
  end)
end)

describe("CSV and JSON sources without straps.tabular", function()
  local function failing(fn)
    local saved = package.loaded["straps.tabular"]
    package.loaded["straps.tabular"] = nil
    package.preload["straps.tabular"] = function() error("boom", 0) end
    local ok, a = pcall(fn)
    local left = package.loaded["straps.tabular"]
    package.preload["straps.tabular"] = nil
    package.loaded["straps.tabular"] = saved
    assert(ok, a)
    return a, left
  end

  it("refuses show_table and leaves no failed entry in package.loaded", function()
    local msg, left = failing(function() return tables.show_table({ columns = { "a" }, rows = { { "x" } } }) end)
    assert.are.equal("show_table: requires a straps revision with straps.tabular", msg)
    assert.is_nil(left)
  end)

  it("refuses a tree source and leaves no failed entry in package.loaded", function()
    local err, left = failing(function()
      return select(2, model.normalize({ source = { format = "csv", path = "x.csv", id = "i", parent = "p" } }, nil, cfg))
    end)
    assert.are.equal("source requires a straps revision with straps.tabular", err)
    assert.is_nil(left)
  end)
end)

describe("blank cells in CSV tree sources", function()
  it("treats a blank parent cell as a root and blank path and line cells as no ref", function()
    local path = write("blank_cells.csv", { "id,parent,p,l", "r, , , ", "c,r,," })
    local spec = assert(model.normalize({ source = { format = "csv", path = path, id = "id", parent = "parent",
      path_column = "p", line_column = "l" } }, nil, cfg))
    assert.are.equal(1, #spec.tree.roots)
    for _, n in ipairs(spec.tree.nodes) do assert.is_nil(n.ref) end
  end)
end)

describe("tree keys without a ref", function()
  it("reports that the cursor has no reference", function()
    tables.show_tree({ nodes = { { id = "only" } } })
    local _, win = last_view()
    vim.api.nvim_set_current_win(win)
    local seen
    local saved = vim.notify
    vim.notify = function(msg) seen = msg end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("gf", true, false, true), "x", false)
    vim.notify = saved
    assert.are.equal("straps_tables: no reference at the cursor", seen)
  end)
end)

describe("label width and key help", function()
  it("cuts a label wider than max_label_width with an ellipsis", function()
    local narrow = vim.tbl_extend("force", cfg, { max_label_width = 8 })
    local out = model.render(assert(model.normalize({ nodes = { { id = "averyveryverylonglabel", value = 5 } } }, nil, narrow)),
      { by_value = false }, narrow)
    assert.matches("^averyve… ", out.lines[1])
  end)

  it("lists the keys of a tree and of a table with g?", function()
    local seen = {}
    local saved = vim.notify
    vim.notify = function(msg) seen[#seen + 1] = msg end
    for _, open in ipairs({
      function() tables.show_tree({ nodes = { { id = "a" } } }) end,
      function() tables.show_table({ columns = { "a" }, rows = { { "x" }, { "y" }, { "z" } } }) end,
    }) do
      open()
      local _, win = last_view()
      vim.api.nvim_set_current_win(win)
      vim.api.nvim_feedkeys("g?", "x", false)
    end
    vim.notify = saved
    assert.matches("^Tree keys\n", seen[1])
    assert.truthy(seen[1]:find("Toggle children between input order and descending value.", 1, true))
    assert.matches("^Table keys\n", seen[2])
  end)
end)

describe("tree source labels and input limits", function()
  it("takes labels from source.label, turns numbers into text and falls back to the id", function()
    local path = write("labelled.csv", { "id,p,name", "1,,Root", "2,1,", "3,1,7" })
    local spec = assert(model.normalize({ source = { format = "csv", path = path, id = "id", parent = "p", label = "name" } }, nil, cfg))
    assert.are.same({ "Root", "2", "7" }, vim.tbl_map(function(n) return n.label end, spec.tree.nodes))
    local json = write("labelled.json", { '[{"id":"r","name":42},{"id":"c","p":"r","name":[1]}]' })
    spec = assert(model.normalize({ source = { format = "json", path = json, id = "id", parent = "p", label = "name" } }, nil, cfg))
    assert.are.same({ "42", "c" }, vim.tbl_map(function(n) return n.label end, spec.tree.nodes))
  end)

  it("refuses a title over 200 cells, a unit over 20 cells and lsp_symbols with another key", function()
    local _, err = model.normalize({ title = string.rep("t", 201), nodes = { { id = "a" } } }, nil, cfg)
    assert.are.equal("title exceeds 200 cells", err)
    _, err = model.normalize({ unit = string.rep("u", 21), nodes = { { id = "a" } } }, nil, cfg)
    assert.are.equal("unit must be a non-empty single-line string of at most 20 cells", err)
    _, err = model.normalize({ source = { lsp_symbols = { path = "x.lua" }, format = "csv" } }, nil, cfg)
    assert.are.equal("source.lsp_symbols must be the only key in source", err)
  end)
end)

describe("hostile node input", function()
  it("keeps the refusal reason for ids and parents with a NUL byte", function()
    local cases = {
      { { { id = "a\0b" }, { id = "a\0b" } }, "show_tree: node 2: duplicate id a�b" },
      { { { id = "a" }, { id = "b", parent = "x\0y" } }, 'show_tree: node 2: unknown parent "x�y"' },
      { { { id = "r" }, { id = "a\0", parent = "b" }, { id = "b", parent = "a\0" } }, "show_tree: parent cycle through a�" },
    }
    for _, case in ipairs(cases) do
      assert.are.equal(case[2], tables.show_tree({ nodes = case[1] }))
    end
  end)

  it("treats null label, value and ref as omitted", function()
    local spec = assert(model.normalize({ nodes = { { id = "a", label = vim.NIL, value = vim.NIL, ref = vim.NIL } } }, nil, cfg))
    local n = spec.tree.nodes[1]
    assert.are.same({ "a", nil, nil }, { n.label, n.value, n.ref })
  end)

  it("cuts a 200000-character label within a second", function()
    local start = vim.uv.hrtime()
    local msg = tables.show_tree({ nodes = { { id = string.rep("x", 200000) } } })
    assert.matches("^opened a tree", msg)
    assert.is_true((vim.uv.hrtime() - start) / 1e6 < 1000)
  end)
end)

describe("null parents, overflowing sums and wide labels", function()
  it("treats a null parent in direct nodes as a root", function()
    local spec = assert(model.normalize({ nodes = { { id = "a", parent = vim.NIL } } }, nil, cfg))
    assert.are.equal(1, #spec.tree.roots)
  end)

  it("marks a parent below its children's sum but not one equal to a sum with rounding error", function()
    local spec = assert(model.normalize({ nodes = { { id = "p", value = 3.3 }, { id = "a", parent = "p", value = 1.1 }, { id = "b", parent = "p", value = 2.2 } } }, nil, cfg))
    assert.is_nil(spec.tree.nodes[1].short)
    spec = assert(model.normalize({ nodes = { { id = "p", value = 3.29 }, { id = "a", parent = "p", value = 1.1 }, { id = "b", parent = "p", value = 2.2 } } }, nil, cfg))
    assert.is_true(spec.tree.nodes[1].short)
  end)

  it("refuses children whose values add up past the largest number", function()
    local _, err = model.normalize({ nodes = { { id = "r" }, { id = "a", parent = "r", value = 1e308 }, { id = "b", parent = "r", value = 1e308 } } }, nil, cfg)
    assert.are.equal("the values under r add up past the largest number", err)
    _, err = model.normalize({ nodes = { { id = "r", value = 1 }, { id = "a", parent = "r", value = 1.7e308 }, { id = "b", parent = "r", value = 1.7e308 } } }, nil, cfg)
    assert.are.equal("the values under r add up past the largest number", err)
  end)

  it("cuts a wide-character label to the label width", function()
    local narrow = vim.tbl_extend("force", cfg, { max_label_width = 8 })
    local out = model.render(assert(model.normalize({ nodes = { { id = string.rep("中", 40) } } }, nil, narrow)), { by_value = false }, narrow)
    assert.are.equal("中中中…", vim.trim(out.lines[1]))
  end)
end)
