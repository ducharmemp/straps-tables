local M = {}

M.config = {
  max_rows = 2000,
  max_columns = 30,
  max_cell_width = 40,
  max_nodes = 2000,
  max_depth = 32,
  max_label_width = 60,
  highlight = true,
  prompt_layer = true,
  split = "vertical",
}

M.BOUNDS = {
  max_rows = { 1, 10000 },
  max_columns = { 1, 100 },
  max_cell_width = { 8, 200 },
  max_nodes = { 1, 20000 },
  max_depth = { 1, 64 },
  max_label_width = { 8, 200 },
}

local tool_registered = false
local layer_registered = false

local function straps_ready(registry)
  return registry.get("fn.system_prompt_layer.project") ~= nil
end

function M.register()
  local ok, registry = pcall(require, "straps.registry")
  if not ok then return false, "straps is not on the runtimepath" end
  local define = registry.define_default or registry.define
  local entries = require("straps_tables.entries")
  if not tool_registered then
    entries.register_tools(define)
    tool_registered = true
  end
  if M.config.prompt_layer and not layer_registered then
    if not straps_ready(registry) then return false, "prompt layer not registered: straps setup() has not run" end
    entries.register_layer(define)
    layer_registered = true
  end
  return true
end

local function remove_layer()
  local registry = require("straps.registry")
  local entries = require("straps_tables.entries")
  local current = registry.get(entries.LAYER_NAME)
  if not current or current.source ~= entries.LAYER_SRC then
    layer_registered = false
    return
  end
  local ok, err = pcall(registry.remove, entries.LAYER_NAME, { scope = "global" })
  if ok then
    layer_registered = false
  else
    vim.notify("straps_tables: cannot remove the prompt layer: " .. tostring(err), vim.log.levels.WARN)
  end
end

function M.setup(opts)
  assert(opts == nil or type(opts) == "table", "straps_tables: setup options must be a table")
  for key, value in pairs(opts or {}) do
    assert(M.config[key] ~= nil, "straps_tables: unknown option " .. tostring(key))
    assert(type(value) == type(M.config[key]), "straps_tables: invalid type for " .. key)
    local bounds = M.BOUNDS[key]
    if bounds then
      assert(value % 1 == 0 and value >= bounds[1] and value <= bounds[2],
        ("straps_tables: %s must be an integer from %d to %d"):format(key, bounds[1], bounds[2]))
    end
  end
  if opts and opts.split ~= nil then
    assert(opts.split == "vertical" or opts.split == "horizontal", "straps_tables: invalid split")
  end
  M.config = vim.tbl_extend("force", M.config, opts or {})
  if not M.config.prompt_layer and package.loaded["straps.registry"] then remove_layer() end
  local ok, why = M.register()
  if not ok then vim.notify("straps_tables: " .. why, vim.log.levels.WARN) end
  return M
end

local function result(prefix, head, spec, win)
  local view = require("straps_tables.view")
  local notes = vim.list_extend({}, spec.notes)
  local width = view.text_width(win)
  local widest = 0
  for _, line in ipairs(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)) do
    widest = math.max(widest, vim.api.nvim_strwidth(line))
  end
  if width and widest > width then notes[#notes + 1] = ("wider than the window (%d > %d cells)"):format(widest, width) end
  local title = spec.title and (" — " .. spec.title) or ""
  local out = ("%s%s (%s)"):format(prefix, title, head)
  if #notes > 0 then out = out .. "; " .. table.concat(notes, "; ") end
  return out
end

function M.show_table(input, ctx)
  local function refusal(err) return "show_table: " .. tostring(err) end
  local has_tabular = pcall(require, "straps.tabular")
  if not has_tabular then
    package.loaded["straps.tabular"] = nil
    return refusal("requires a straps revision with straps.tabular")
  end
  local ok, spec, err = pcall(require("straps_tables.table").normalize, input, M.config, ctx)
  if not ok then return refusal(spec) end
  if not spec then return refusal(err) end
  local opened, opened_err, win = pcall(require("straps_tables.view").open, "table", require("straps_tables.table"), spec,
    { split = spec.split or M.config.split, config = M.config, highlight = M.config.highlight })
  if not opened then return refusal(opened_err) end
  local head = ("%d rows, %d columns"):format(#spec.rows, #spec.columns)
  if spec.sort then
    head = head .. ("; sorted by %s %s"):format(spec.columns[spec.sort.column].name, spec.sort.order)
  end
  return result("opened a table", head, spec, win)
end

function M.show_tree(input, ctx)
  local function refusal(err) return "show_tree: " .. tostring(err) end
  local ok, spec, err = pcall(require("straps_tables.tree").normalize, input, ctx, M.config)
  if not ok then return refusal(spec) end
  if not spec then return refusal(err) end
  local opened, opened_err, win = pcall(require("straps_tables.view").open, "tree", require("straps_tables.tree"), spec,
    { split = spec.split or M.config.split, config = M.config, highlight = M.config.highlight })
  if not opened then return refusal(opened_err) end
  local head = ("%d nodes, depth %d; source: %s"):format(#spec.tree.nodes, spec.tree.depth, spec.kind)
  return result("opened a tree", head, spec, win)
end

function M.status()
  local layer_state
  if not M.config.prompt_layer then
    layer_state = "disabled by config.prompt_layer"
  elseif layer_registered then
    layer_state = "registered"
  else
    layer_state = "not registered: straps setup() has not run"
  end
  return { tools = tool_registered, prompt_layer = layer_state, config = M.config }
end

M._reset = function()
  tool_registered = false
  layer_registered = false
end

return M
