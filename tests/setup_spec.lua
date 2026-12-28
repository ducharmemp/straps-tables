dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")

require("straps").setup({ session_dir = vim.fn.tempname() })
local registry = require("straps.registry")
local tables = require("straps_tables")
local entries = require("straps_tables.entries")
local prompt = require("straps_tables.prompt")

local function quietly(fn)
  local notify = vim.notify
  local seen = {}
  vim.notify = function(msg) seen[#seen + 1] = msg end
  local ok, err = pcall(fn)
  vim.notify = notify
  return ok, err, seen
end

describe("setup", function()
  local cases = {
    { "an unknown key", { colour = 1 }, "straps_tables: unknown option colour" },
    { "a wrong type", { max_rows = "x" }, "straps_tables: invalid type for max_rows" },
    { "an out-of-bounds integer", { max_rows = 0 }, "straps_tables: max_rows must be an integer from 1 to 10000" },
    { "a fractional integer", { max_cell_width = 9.5 }, "straps_tables: max_cell_width must be an integer from 8 to 200" },
    { "a bad split", { split = "diagonal" }, "straps_tables: invalid split" },
  }
  for _, case in ipairs(cases) do
    it("rejects " .. case[1], function()
      local ok, err = quietly(function() tables.setup(case[2]) end)
      assert.is_false(ok)
      assert.matches(vim.pesc(case[3]), err)
    end)
  end

  it("registers both tools, both skills and the prompt layer", function()
    quietly(function() tables.setup({}) end)
    for _, name in ipairs({ "tool.show_table", "tool.show_tree", "skill.tables", "skill.trees", entries.LAYER_NAME }) do
      assert.is_not_nil(registry.get(name), name)
    end
    assert.are.equal("read", registry.get("tool.show_table").capability)
    assert.are.equal("read", registry.get("tool.show_tree").capability)
    assert.are.equal("registered", tables.status().prompt_layer)
  end)

  it("puts the layer text in the composed prompt", function()
    assert.are.equal(prompt.LAYER, registry.call(entries.LAYER_NAME, {}))
    assert.matches("show_table", prompt.LAYER)
    assert.matches("show_tree", prompt.LAYER)
  end)

  it("gives a spawned subagent no layer and every other session the layer", function()
    assert.is_nil(registry.call(entries.LAYER_NAME, { subagent = true }))
    assert.are.equal(prompt.LAYER, registry.call(entries.LAYER_NAME))
    assert.are.equal(prompt.LAYER, registry.call(entries.LAYER_NAME, { subagent = false }))
    assert.is_nil(registry.call("fn.system_prompt", { subagent = true }):find("# Tables and trees", 1, true))
    assert.is_not_nil(registry.call("fn.system_prompt"):find("# Tables and trees", 1, true))
  end)
end)

describe("prompt_layer = false", function()
  it("removes the layer and keeps the tools", function()
    quietly(function() tables.setup({ prompt_layer = false }) end)
    assert.is_nil(registry.get(entries.LAYER_NAME))
    assert.is_not_nil(registry.get("tool.show_table"))
    assert.are.equal("disabled by config.prompt_layer", tables.status().prompt_layer)
  end)
end)

describe("health", function()
  it("reports registration and tabular availability without errors", function()
    local reports = {}
    local health = vim.health
    vim.health = {
      start = function() end,
      ok = function(m) reports[#reports + 1] = "ok: " .. m end,
      warn = function(m) reports[#reports + 1] = "warn: " .. m end,
      error = function(m) reports[#reports + 1] = "error: " .. m end,
      info = function(m) reports[#reports + 1] = "info: " .. m end,
    }
    require("straps_tables.health").check()
    vim.health = health
    assert.is_true(vim.tbl_contains(reports, "ok: straps.tabular is available"))
    assert.is_true(vim.tbl_contains(reports, "ok: tool.show_table registered"))
    assert.is_true(vim.tbl_contains(reports, "ok: tool.show_tree registered"))
  end)

  it("reports an error when straps.tabular fails to load", function()
    local reports = {}
    local health = vim.health
    vim.health = {
      start = function() end,
      ok = function(m) reports[#reports + 1] = "ok: " .. m end,
      warn = function(m) reports[#reports + 1] = "warn: " .. m end,
      error = function(m) reports[#reports + 1] = "error: " .. m end,
      info = function(m) reports[#reports + 1] = "info: " .. m end,
    }
    local saved = package.loaded["straps.tabular"]
    package.loaded["straps.tabular"] = nil
    package.preload["straps.tabular"] = function() error("boom", 0) end
    local ok, err = pcall(require("straps_tables.health").check)
    local left = package.loaded["straps.tabular"]
    package.preload["straps.tabular"] = nil
    package.loaded["straps.tabular"] = saved
    vim.health = health
    assert(ok, err)
    assert.is_nil(left)
    assert.is_true(vim.tbl_contains(reports, "error: straps.tabular is missing; show_table and CSV/JSON tree sources need a newer Straps"))
  end)

  it("warns when ambiwidth=double widens the glyphs", function()
    vim.o.ambiwidth = "double"
    local wide, cause = require("straps_tables.health").wide_glyphs()
    vim.o.ambiwidth = "single"
    assert.are.equal("ambiwidth=double", cause)
    assert.is_true(vim.tbl_contains(wide, "│"))
  end)
end)

describe("prompt layer removal", function()
  it("keeps a user redefinition of the layer when prompt_layer is false", function()
    tables.setup({ prompt_layer = true })
    local user_src = [[return function() return "# Tables and trees\n\nmine" end]]
    registry.define({ name = entries.LAYER_NAME, kind = "fn", source = user_src }, { scope = "global" })
    tables.setup({ prompt_layer = false })
    assert.are.equal(user_src, registry.get(entries.LAYER_NAME).source)
    registry.remove(entries.LAYER_NAME, { scope = "global" })
    tables.setup({ prompt_layer = true })
    assert.are.equal(entries.LAYER_SRC, registry.get(entries.LAYER_NAME).source)
  end)

  it("warns and keeps the layer when removing it fails, then registers it again after re-enabling", function()
    tables.setup({ prompt_layer = true })
    local remove = registry.remove
    registry.remove = function() error("locked") end
    local ok, err, seen = quietly(function() tables.setup({ prompt_layer = false }) end)
    registry.remove = remove
    assert.is_true(ok, err)
    assert.matches("^straps_tables: cannot remove the prompt layer: .*locked", seen[1])
    assert.is_not_nil(registry.get(entries.LAYER_NAME))
    tables.setup({ prompt_layer = false })
    assert.is_nil(registry.get(entries.LAYER_NAME))
    tables.setup({ prompt_layer = true })
    assert.is_not_nil(registry.get(entries.LAYER_NAME))
  end)
end)
