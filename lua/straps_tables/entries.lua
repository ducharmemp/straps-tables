local M = {}

local TABLE_DOC = "Draw a table in a scratch split beside the transcript. The user sorts with s, filters with f and opens"
  .. " path:line cells with gf. Pass columns and rows, or a CSV/JSON source file. Columns are text, number"
  .. " (right-aligned, shared decimals) or ref (path:line). Invalid input returns 'show_table: <reason>'."
  .. " See skill.tables before the first call."

local TREE_DOC = "Draw a foldable tree in a scratch split beside the transcript: each node with its value, a bar scaled"
  .. " to its largest sibling and its share of the parent. Pass nodes with parent ids, a CSV/JSON source, LSP document"
  .. " symbols for a file, or a directory walk. A parent without a value shows its children's sum. Invalid input"
  .. " returns 'show_tree: <reason>'. See skill.trees before the first call."

local function str(desc) return { type = "string", minLength = 1, description = desc } end
local function int(desc, min, max) return { type = "integer", minimum = min, maximum = max, description = desc } end

local function file_fields(props)
  props.format = { type = "string", enum = { "csv", "json" }, description = "File format." }
  props.path = str("File to read; a loaded buffer for the file takes precedence.")
  props.bufnr = int("Loaded buffer to read instead of a file.", 1)
  props.start_line = int("First buffer line, header included.", 1)
  props.end_line = int("Last buffer line.", 1)
  return props
end

local column = {
  anyOf = {
    { type = "string", minLength = 1 },
    {
      type = "object",
      additionalProperties = false,
      required = { "name" },
      properties = {
        name = str("Column name."),
        type = { type = "string", enum = { "text", "number", "ref" },
          description = "Default: number when every non-empty cell is a number, else text." },
        unit = str("Unit shown in the header."),
      },
    },
  },
}

function M.table_schema()
  return {
    type = "object",
    additionalProperties = false,
    properties = {
      title = str("Winbar title: one line of at most 200 cells."),
      split = { type = "string", enum = { "vertical", "horizontal" }, description = "Split direction." },
      columns = { type = "array", minItems = 1, items = column, description = "Required with rows." },
      rows = { type = "array", items = { type = "array" }, description = "One array of cells per row, one cell per column." },
      source = {
        type = "object",
        additionalProperties = false,
        description = "Read the table from CSV or JSON instead of columns and rows.",
        properties = file_fields({
          columns = { type = "array", minItems = 1, items = column,
            description = "Source columns to show, in order; default every column." },
        }),
      },
      sort = {
        type = "object",
        additionalProperties = false,
        required = { "column" },
        properties = {
          column = str("Column name to sort by."),
          order = { type = "string", enum = { "asc", "desc" }, description = "Default asc." },
        },
      },
    },
  }
end

function M.tree_schema()
  return {
    type = "object",
    additionalProperties = false,
    properties = {
      title = str("Winbar title: one line of at most 200 cells."),
      split = { type = "string", enum = { "vertical", "horizontal" }, description = "Split direction." },
      unit = str("Unit printed after each value."),
      nodes = {
        type = "array",
        items = {
          type = "object",
          additionalProperties = false,
          required = { "id" },
          properties = {
            id = str("Unique node id."),
            parent = str("Parent id; omit for a root."),
            label = str("Row text; defaults to id."),
            value = { type = "number", description = "Node value; a parent without one shows its children's sum." },
            ref = {
              type = "object",
              additionalProperties = false,
              required = { "path", "line" },
              properties = { path = str("File."), line = int("1-based line.", 1) },
            },
          },
        },
      },
      source = {
        type = "object",
        additionalProperties = false,
        description = "Instead of nodes: lsp_symbols alone, files alone, or a CSV/JSON file with id and parent columns.",
        properties = file_fields({
          id = str("Column holding node ids."),
          parent = str("Column holding parent ids; empty for a root."),
          label = str("Column holding row text."),
          value = str("Column holding numeric values."),
          path_column = str("Column holding a file path for the node's ref."),
          line_column = str("Column holding the ref's line."),
          lsp_symbols = {
            type = "object",
            additionalProperties = false,
            required = { "path" },
            description = "The language server's document symbols for a file already open in a Neovim buffer; values are line counts.",
            properties = { path = str("File to outline.") },
          },
          files = {
            type = "object",
            additionalProperties = false,
            required = { "path" },
            description = "A directory walk. Symlinks are listed, not followed.",
            properties = {
              path = str("Directory."),
              depth = int("Directory levels to descend; default 3.", 1, 8),
              measure = { type = "string", enum = { "bytes", "lines", "files" }, description = "Default bytes." },
              hidden = { type = "boolean", description = "Include names starting with a dot; default false." },
            },
          },
        }),
      },
    },
  }
end

M.TABLE_SRC = [[return function(input, ctx)
  return require("straps_tables").show_table(input, ctx)
end]]

M.TREE_SRC = [[return function(input, ctx)
  return require("straps_tables").show_tree(input, ctx)
end]]

M.LAYER_SRC = [[return function(opts)
  if opts and opts.subagent then return nil end
  return require("straps_tables.prompt").LAYER
end]]

M.LAYER_NAME = "fn.system_prompt_layer.tables"

function M.register_tools(define)
  define({ name = "tool.show_table", kind = "tool", doc = TABLE_DOC, input_schema = M.table_schema(),
    capability = "read", source = M.TABLE_SRC })
  define({ name = "tool.show_tree", kind = "tool", doc = TREE_DOC, input_schema = M.tree_schema(),
    capability = "read", source = M.TREE_SRC })
  local prompt = require("straps_tables.prompt")
  define({ name = "skill.tables", kind = "skill",
    doc = "Before calling show_table: columns, types, sources, sorting, and what the reply says beside a table.",
    source = prompt.TABLE_SKILL })
  define({ name = "skill.trees", kind = "skill",
    doc = "Before calling show_tree: choosing a source, ids and parents, values, and what the reply says beside a tree.",
    source = prompt.TREE_SKILL })
end

function M.register_layer(define)
  define({ name = M.LAYER_NAME, kind = "fn",
    doc = "Prompt layer: \"# Tables and trees\" section sending the agent to show_table and show_tree; nil for a spawned subagent.",
    source = M.LAYER_SRC })
end

return M
