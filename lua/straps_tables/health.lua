local M = {}

M.GLYPHS = { "│", "─", "┼", "├", "└", "█", "▏", "▎", "▍", "▌", "▋", "▊", "▉", "…", "▲", "▼" }

function M.wide_glyphs()
  local wide = {}
  for _, glyph in ipairs(M.GLYPHS) do
    if vim.fn.strdisplaywidth(glyph) ~= 1 then wide[#wide + 1] = glyph end
  end
  return wide, vim.o.ambiwidth == "double" and "ambiwidth=double" or "setcellwidths()"
end

function M.check()
  vim.health.start("straps_tables")
  local ok, registry = pcall(require, "straps.registry")
  if not ok then
    vim.health.error("Straps is missing from runtimepath")
    return
  end
  if pcall(require, "straps.tabular") then
    vim.health.ok("straps.tabular is available")
  else
    package.loaded["straps.tabular"] = nil
    vim.health.error("straps.tabular is missing; show_table and CSV/JSON tree sources need a newer Straps")
  end
  local status = require("straps_tables").status()
  for _, name in ipairs({ "tool.show_table", "tool.show_tree" }) do
    if registry.get(name) then vim.health.ok(name .. " registered")
    else vim.health.warn(name .. " is not registered; run setup() after Straps setup()") end
  end
  vim.health.info("prompt layer: " .. status.prompt_layer)
  local wide, cause = M.wide_glyphs()
  if #wide > 0 then
    vim.health.warn(("%s makes these glyphs wider than one cell, which misaligns tables and trees: %s")
      :format(cause, table.concat(wide, " ")))
  else
    vim.health.ok("table and tree glyphs are one cell wide")
  end
end

return M
