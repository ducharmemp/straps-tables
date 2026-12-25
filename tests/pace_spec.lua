dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local tables = require("straps_tables")
local pace = require("straps_tables.pace")
local text = require("straps_tables.text")
local table_model = require("straps_tables.table")
local tree_model = require("straps_tables.tree")

local unpack = unpack or table.unpack
local function pack(...) return { n = select("#", ...), ... } end

local work = assert(vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ":h"))) .. "/pace_" .. vim.uv.hrtime()
vim.fn.mkdir(work, "p")
local function write(name, lines)
  local path = work .. "/" .. name
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  assert(vim.fn.writefile(lines, path) == 0)
  return path
end

local cfg = tables.config

local function drive(thunk, setup)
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
  if setup then setup(ctx) end
  co = coroutine.create(function()
    local ok, a, b = pcall(thunk, ctx)
    if ok then out = { a, b } else raised = tostring(a) end
    finished = true
  end)
  assert(coroutine.resume(co))
  vim.wait(20000, function() return finished end, 10)
  assert(finished, "drive: thunk did not finish")
  assert(not raised, raised)
  return out[1], out[2]
end

local function counting(slice, thunk)
  local saved, count = pace.slice_ms, 0
  pace.slice_ms = slice
  local out, err = drive(thunk, function(ctx)
    local await = ctx.await
    ctx.await = function(start) count = count + 1; return await(start) end
  end)
  pace.slice_ms = saved
  assert.is_not_nil(out, err)
  return count, out
end

describe("pausing for the event loop", function()
  it("keeps every block of a large table under 250 ms", function()
    local names, typed = {}, {}
    for j = 1, 30 do names[j] = "c" .. j; typed[j] = { name = "c" .. j, type = "number" } end
    local lines = { table.concat(names, ",") }
    for i = 1, 400 do
      local row = {}
      for j = 1, 30 do row[j] = (i + j) % 2 == 0 and ("1.5e3" .. (i % 10)) or ("-2e-30" .. (j % 10)) end
      lines[#lines + 1] = table.concat(row, ",")
    end
    local path = write("extreme.csv", lines)
    local last, longest = vim.uv.hrtime(), 0
    local timer = vim.uv.new_timer()
    timer:start(0, 5, function()
      local now = vim.uv.hrtime()
      longest = math.max(longest, (now - last) / 1e6)
      last = now
    end)
    local start = vim.uv.hrtime()
    local spec, err = drive(function(ctx)
      return table_model.normalize({ source = { format = "csv", path = path, columns = typed } }, cfg, ctx)
    end)
    longest = math.max(longest, (vim.uv.hrtime() - last) / 1e6)
    timer:stop()
    timer:close()
    local total = (vim.uv.hrtime() - start) / 1e6
    assert.is_not_nil(spec, err)
    assert.are.equal(400, #spec.rows)
    assert.is_true(longest < total / 2, ("longest block %.0f ms of %.0f ms"):format(longest, total))
    assert.is_true(longest < 250, ("longest block %.0f ms of %.0f ms"):format(longest, total))
  end)

  it("pauses once per row read while inferring types and once per row while building cells", function()
    local slow = counting(1e9, function(ctx) return table_model.normalize({ columns = { "a", "b" }, rows = { { 1, "x" }, { 2, "y" }, { 3, "z" } } }, cfg, ctx) end)
    local fast = counting(0, function(ctx) return table_model.normalize({ columns = { "a", "b" }, rows = { { 1, "x" }, { 2, "y" }, { 3, "z" } } }, cfg, ctx) end)
    assert.are.equal(0, slow)
    assert.are.equal(3 + 1 + 3, fast)
  end)

  it("pauses once per row and once per node for a CSV tree", function()
    local path = write("tree.csv", { "id,parent", "r,", "a,r", "b,r", "c,a" })
    local input = { source = { format = "csv", path = path, id = "id", parent = "parent" } }
    local slow = counting(1e9, function(ctx) return tree_model.normalize(input, ctx, cfg) end)
    local fast = counting(0, function(ctx) return tree_model.normalize(input, ctx, cfg) end)
    assert.are.equal(0, slow)
    assert.are.equal(4 + 4, fast)
  end)

  it("pauses once per directory entry and once per node for the files source", function()
    write("walk/a.txt", { "1" })
    write("walk/sub/b.txt", { "2" })
    local input = { source = { files = { path = work .. "/walk", measure = "lines" } } }
    local slow = counting(1e9, function(ctx) return tree_model.normalize(input, ctx, cfg) end)
    local fast, spec = counting(0, function(ctx) return tree_model.normalize(input, ctx, cfg) end)
    assert.are.equal(0, slow)
    assert.are.equal(4, #spec.tree.nodes)
    assert.are.equal(3 + 4, fast)
  end)

  it("returns cancelled when the turn is cancelled during a pause", function()
    local saved = pace.slice_ms
    pace.slice_ms = 0
    local function cancel(ctx) ctx.cancelled = function() return true end end
    local t_out, t_err = drive(function(ctx) return table_model.normalize({ columns = { "a" }, rows = { { 1 } } }, cfg, ctx) end, cancel)
    write("cancel/a.txt", { "1" })
    local f_out, f_err = drive(function(ctx)
      return tree_model.normalize({ source = { files = { path = work .. "/cancel" } } }, ctx, cfg)
    end, cancel)
    local n_out, n_err = drive(function(ctx) return tree_model.normalize({ nodes = { { id = "r" } } }, ctx, cfg) end, cancel)
    pace.slice_ms = saved
    assert.are.same({ nil, "cancelled" }, { t_out, t_err })
    assert.are.same({ nil, "cancelled" }, { f_out, f_err })
    assert.are.same({ nil, "cancelled" }, { n_out, n_err })
  end)

  it("returns cancelled when the turn is cancelled while table cells are built", function()
    local saved = pace.slice_ms
    pace.slice_ms = 0
    local out, err = drive(function(ctx)
      return table_model.normalize({ columns = { { name = "a", type = "number" } }, rows = { { 1 }, { 2 } } }, cfg, ctx)
    end, function(ctx) ctx.cancelled = function() return true end end)
    pace.slice_ms = saved
    assert.are.same({ nil, "cancelled" }, { out, err })
  end)

  it("returns cancelled from CSV tree rows cancelled at their first pause", function()
    local path = write("tree_once.csv", { "id,parent", "r,", "a,r" })
    local saved = pace.slice_ms
    pace.slice_ms = 0
    local out, err = drive(function(ctx)
      return tree_model.normalize({ source = { format = "csv", path = path, id = "id", parent = "parent" } }, ctx, cfg)
    end, function(ctx)
      local first = true
      ctx.cancelled = function() local now = first; first = false; return now end
    end)
    pace.slice_ms = saved
    assert.are.same({ nil, "cancelled" }, { out, err })
  end)

  it("returns cancelled from a directory walk cancelled at its first pause", function()
    local saved = pace.slice_ms
    pace.slice_ms = 0
    write("walk_once/a.txt", { "1" })
    local out, err = drive(function(ctx)
      return tree_model.normalize({ source = { files = { path = work .. "/walk_once" } } }, ctx, cfg)
    end, function(ctx)
      local first = true
      ctx.cancelled = function() local now = first; first = false; return now end
    end)
    pace.slice_ms = saved
    assert.are.same({ nil, "cancelled" }, { out, err })
  end)

  it("does not pause without a ctx", function()
    local spec = assert(table_model.normalize({ columns = { "a" }, rows = { { 1 } } }, cfg))
    assert.are.equal(1, #spec.rows)
  end)
end)

describe("text.trim_end", function()
  it("drops trailing blanks in time linear in their length", function()
    assert.are.equal("a b", text.trim_end("a b  \t "))
    assert.are.equal("", text.trim_end("   "))
    assert.are.equal("x", text.trim_end("x"))
    local long = "x" .. string.rep(" ", 20000) .. "y" .. string.rep(" ", 20000)
    local start = vim.uv.hrtime()
    assert.are.equal("x" .. string.rep(" ", 20000) .. "y", text.trim_end(long))
    assert.is_true((vim.uv.hrtime() - start) / 1e6 < 200)
  end)
end)
