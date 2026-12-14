local M = {}

M.LAYER = [[# Tables and trees

When a result compares three or more items across several attributes, such as
text columns or mixed units, call show_table instead of writing a Markdown table;
keep a Markdown table in the reply for one or two rows. When one numeric attribute
carries the comparison, call show_chart instead when it is registered. When a
result is a hierarchy where every node has one parent (a directory, a module's
symbols, an ownership tree, a nested size breakdown), call show_tree instead of an
indented list. A graph with shared nodes or cycles, such as most dependency graphs,
goes to show_diagram with kind = "flow" when it is registered; a flat ranking of
sizes goes to show_chart when it is registered.
For a file's structure use source.lsp_symbols; for a directory use source.files;
for data a command produced, save it as CSV or JSON and pass it as source.
State in the reply the one or two rows or nodes the conclusion rests on; the
view carries the rest. See skill.tables and skill.trees. In Straps contextual
mode, both tools are denied.]]

M.TABLE_SKILL = [[Table guidance for show_table, the long form of the "# Tables and trees" prompt section.

Use a table when the reader compares items across attributes: files with size, owner and status; benchmarks
with several metrics; options with trade-offs; test results per platform. Use show_chart instead when it is
registered and one numeric attribute carries the comparison. Keep a short Markdown table in the reply for fewer
than three rows.

Direct data: columns = ["name", { name = "size", type = "number", unit = "KiB" }, { name = "where", type = "ref" }],
rows = [["lexer", 12.5, "src/lexer.lua:40"], ...]. One cell per column; an empty string or null leaves a cell
blank. A column without a type is number when every non-empty cell is a number, else text; strings such as
1.50 or 02134 keep it text, so give type = "number" for a column of decimal strings. A ref cell is path:line or
path:line:col; the user opens it with gf. Control characters in text cells are replaced.

Source data: source = { format = "csv" or "json", path or bufnr, start_line?, end_line?, columns? }. CSV needs a
header; JSON is an array of row objects. Without source.columns every column shows, in header order (CSV) or
first-seen key order (JSON). Use source.columns to pick, order and type columns. show_table runs no command:
run the command with your normal permissions and save its output first.

sort = { column, order } sets the initial order. The user can re-sort and filter; do not pre-filter rows the
user may want. Rows over max_rows are dropped and the result says how many. Text cells wider than max_cell_width end
in an ellipsis and wide numbers show in compact form; the full value shows when the cursor is on the cell.

Beside the table, write the conclusion and name the rows it rests on. Do not repeat the table in prose.]]

M.TREE_SKILL = [[Tree guidance for show_tree, the long form of the "# Tables and trees" prompt section.

Choose the source:
- source.lsp_symbols = { path }: the language server's document symbols for one file. Each node is a symbol
  with its kind; its value is its line count, so the bars show which functions are largest. The file must
  already be open in a buffer, with an attached server that returns hierarchical symbols; the tool starts no
  language server, and the refusal says what is missing.
- source.files = { path, depth?, measure?, hidden? }: a directory walk, depth 1 to 8 (default 3). measure is
  bytes (default), lines (files over 4 MiB, and files after the first 64 MiB read, get no count) or files (a
  count). Names starting with a dot are skipped unless hidden = true. Symlinks are listed and not followed.
  Directories at the depth limit end in …, have no value, and are left out of their parents' totals.
- source = { format, path or bufnr, id, parent, label?, value?, path_column?, line_column? }: rows from CSV or
  JSON, for a hierarchy a command produced (an org chart, a package tree where each package appears once). An empty
  parent cell makes a root. Duplicate ids and parent cycles are refused; draw such data with show_diagram when it is registered.
- nodes = [{ id, parent?, label?, value?, ref? }]: a hierarchy you know, such as an ownership or design breakdown.

Values: give values to leaves and let parents sum them. A parent with its own value keeps it; when that value
is below its children's sum the row is marked ! and the result counts such rows. unit is printed after values.

The user folds subtrees with za and zM, reorders children by value with s, and opens a node's ref with gf.
Beside the tree, write the conclusion and name the nodes it rests on. Do not describe the tree level by level.]]

return M
