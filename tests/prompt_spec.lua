dofile(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h") .. "/helpers.lua")
local prompt = require("straps_tables.prompt")

local function flat(s) return (s:gsub("%s+", " ")) end

describe("routing guidance", function()
  it("sends tables of three or more rows to show_table and keeps Markdown for one or two", function()
    assert.truthy(flat(prompt.LAYER):find("call show_table instead of writing a Markdown table; keep a Markdown table in the reply for one or two rows", 1, true))
  end)

  it("sends single-parent hierarchies to show_tree and graphs with shared nodes to show_diagram", function()
    local layer = flat(prompt.LAYER)
    assert.truthy(layer:find("hierarchy where every node has one parent", 1, true))
    assert.truthy(layer:find("goes to show_diagram with kind = \"flow\" when it is registered", 1, true))
  end)

  it("names other plugins' tools only with a registration condition", function()
    for _, text in ipairs({ prompt.LAYER, prompt.TABLE_SKILL, prompt.TREE_SKILL }) do
      local t = flat(text)
      for _, tool in ipairs({ "show_chart", "show_diagram" }) do
        local start = 1
        while true do
          local i, j = t:find(tool, start, true)
          if not i then break end
          assert.truthy(t:sub(j + 1, j + 80):find("when it is registered", 1, true), t:sub(i, j + 80))
          start = j + 1
        end
      end
    end
  end)
end)
