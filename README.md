# straps-tables

`show_table` and `show_tree` tools for [straps.nvim](https://github.com/ducharmemp/straps) agents, plus a `# Tables and trees` system-prompt section and `skill.tables` and `skill.trees` entries. They send the agent to a view when a result compares items across several attributes or has a hierarchy. Each view opens in a scratch split beside the transcript. The user sorts and filters a table, folds a tree, and opens `path:line` references with `gf`. The agent's reply keeps the rows or nodes the conclusion rests on.

```
name   │ ms (ms) ▼ │ where
───────┼───────────┼────────────────
lexer  │     40.00 │ lua/lexer.lua:3
señal  │     20.25 │
ast    │      0.00 │ lua/ast.lua:9
```

```
root         100 KiB  ████████████████
├─ src        40 KiB  ██████████▋        40.0%
│  ├─ a.lua   30 KiB  ████████████████   75.0%
│  └─ b.lua   10 KiB  █████▍             25.0%
└─ doc        60 KiB  ████████████████   60.0%
```

## Requirements

Neovim 0.12 or newer and a Straps revision that provides `straps.tabular`, the CSV/JSON reader shared with straps-chartifier and straps-diagrams. Without it, `show_table` refuses every call with `show_table: requires a straps revision with straps.tabular`, and CSV/JSON tree sources refuse with `source requires a straps revision with straps.tabular`; `:checkhealth straps_tables` reports the module.

## show_table

| Field | Meaning |
| --- | --- |
| `columns` | Column names, or `{ name, type?, unit? }`. `type` is `text`, `number` or `ref`. Without a type, a column is `number` when every non-empty cell is a number, and `text` otherwise. A string cell counts as a number only when formatting the number gives back the same text, so `02134` and `1.10` keep the column `text`. A column typed `number` takes any decimal or exponent string, such as `1.50` or `1e3`, and shows at least the decimals written in its cells. A `unit` is a non-empty string of at most 20 cells. |
| `rows` | One array per row with one cell per column. A cell is a string, number, boolean or `null`; empty strings and `null` stay blank. |
| `source` | In place of `columns` and `rows`: `{ format, path \| bufnr, start_line?, end_line?, columns? }`. `source.columns` picks, orders and types columns; without it every column shows, in CSV header order or JSON first-seen key order (JSON rows with no keys are refused with `source has no columns`), and a column whose name is empty or has a control character is refused with `source column <N> has an empty name or control characters; pick columns with source.columns`. |
| `sort` | `{ column, order? }` with `order` `asc` (default) or `desc`. |
| `title` | Winbar text, one line of at most 200 cells. |
| `split` | `vertical` or `horizontal`; used when the tab has no table or tree split yet. |

A row number in a refusal counts data rows from 1, after a CSV header. Number columns are right-aligned and share one decimal count, the largest any cell needs, up to 6. A `ref` cell is `path:line` or `path:line:col` on one line; a cell with a control character is refused. A relative path resolves against Neovim's working directory, and the cell shows the path relative to that directory or the home directory. Text cells have control and Unicode format characters, characters wider than 2 cells, and each byte that is not part of a valid UTF-8 sequence replaced with `�`, and the result counts the cells changed. Rows past `max_rows` are dropped, and the result says how many rows the input had. A value that rounds to zero at the column's decimal count shows without a sign. A number wider than `max_cell_width` shows in the `%g` form with the most significant digits that fits, and the inspector shows every digit. Column names from a CSV header or JSON keys follow the same rule as `columns`: a blank name or one with a control character is refused.

A source file follows Straps' `straps.tabular` rules: a regular file or a loaded buffer (a loaded buffer wins over the file on disk, unsaved edits included), at most 1 MiB and 10,000 rows, CSV with a unique header, and JSON as an array of row objects without duplicate keys. `show_table` runs no command.

The result is `opened a table — <title> (N rows, C columns; sorted by <column> <order>)`, followed after `; ` by the source and row count, dropped rows, replaced cells, and a warning when the table is wider than its window. A refusal is `show_table: <reason>` and opens nothing.

| Key | Action |
| --- | --- |
| `s` | Sort by the column under the cursor; pressing it again reverses the order. Empty cells sort last. Text sorts without case, using Neovim's `tolower()`, which folds non-ASCII letters too. A `ref` column sorts by path, then line number. |
| `f` | Prompt for text and keep rows whose cell in the column under the cursor contains it, without case. Filters add up. |
| `F` | Clear every filter. |
| `gf`, `<CR>` | Open the `ref` cell under the cursor in a preview window. |
| `g?` | Show the key reference. |

Moving the cursor onto a cell shows its full value below the row. The winbar shows the title, `R of N rows`, the sort and each filter.

## show_tree

Give exactly one of:

| Input | Builds |
| --- | --- |
| `nodes = [{ id, parent?, label?, value?, ref? }]` | The given hierarchy. A node without `parent` is a root. `ref` is `{ path, line }`. A JSON `null` in `parent`, `label`, `value` or `ref` counts as omitted. |
| `source = { format, path \| bufnr, start_line?, end_line?, id, parent, label?, value?, path_column?, line_column? }` | One node per CSV or JSON row; the fields name columns. An empty or blank `parent` cell makes a root, and a blank `value` cell gives no value. A field that names no column in the file is refused with `source has no column "<name>"`. `path_column` and `line_column` go together and set the ref; a row with both cells blank has no ref, and a row with a blank or multi-line path, or a line that is not a whole number from 1, is refused. |
| `source = { lsp_symbols = { path } }` | The language server's hierarchical document symbols for the file. Labels are the name and symbol kind, values are line counts, refs are the symbol's selection range. |
| `source = { files = { path, depth?, measure?, hidden? } }` | A directory walk, `depth` 1–8 (default 3). `measure` is `bytes` (default), `lines` or `files`. Names starting with a dot are skipped unless `hidden = true`. Symlinks are listed with their target and not followed. A directory at the depth limit ends in `…`, has no value, and is left out of its parents' totals; the result counts such directories. Files over 4 MiB get no line count, and after the walk has read 64 MiB for line counts the remaining files get none; the result counts both. |

`title`, `split` and `unit` are optional; `unit` is a non-empty string of at most 20 cells; `unit` defaults to `B`, `lines` or `files` for the files source and `lines` for symbols.

A parent without a value shows the sum of its children, dimmed. A parent with its own value keeps it, and when the value is below its children's sum by more than floating-point rounding (one part in 10⁹) the row shows `!` and the result counts such rows. Each row shows the value, a bar scaled to the largest sibling (eighth-cell precision), and its share of the parent's value. A label that is missing, empty or blank shows the id. Integer values below 1e15 in magnitude show every digit; other values show two decimals, or `%.3g` form when the magnitude is below 0.01 or at least 1e15. A node with a negative value gets no bar, and when any sibling is negative, no sibling in that group shows a share.

The tool refuses an unknown parent, a duplicate id, a parent cycle, a non-finite value, children whose values add up past the largest number (`the values under <id> add up past the largest number`), more than `max_nodes` direct or CSV/JSON nodes, and a tree deeper than `max_depth`. The symbols source stops at `max_nodes` and says how many symbols, descendants included, it did not draw. The files source stops at `max_nodes`, appends ` …` to each directory with undrawn entries, and counts the undrawn entries of those directories; it does not read undrawn subdirectories, so their contents are not in the count. The files tree has one more level than `depth`, for the root, so a walk that reaches `max_depth` levels below the root is refused, not cut.

The symbols source reads only a file already open in a loaded buffer, found through symlinks, and uses the buffer as it is; it loads no file, so it runs no filetype autocommand and starts no language server. It refuses with `no such file: <path>`, `<path> is not open in a buffer; open it in Neovim first`, `no LSP client attached to <path> yet; if a server is starting, retry in a few seconds`, `no attached LSP server supports document symbols`, a flat `SymbolInformation` result, `the server returned no symbols for <path>` for an empty or null result, `documentSymbol timed out` after 5 s, `documentSymbol request failed`, `documentSymbol returned a malformed result`, `documentSymbol <message>` for a server error, `cancelled` when the Straps turn is cancelled (the pending request gets `$/cancelRequest`), and `lsp_symbols requires an asynchronous Straps context` for a direct Lua call.

The result is `opened a tree — <title> (N nodes, depth D; source: <nodes|csv|json|lsp_symbols|files>)` with notes after `; `.

| Key | Action |
| --- | --- |
| `za`, `zc`, `zo`, `zR`, `zM` | Neovim folds: one manual fold per parent covers its descendants. |
| `s` | Toggle children between input order and descending value. Folds you closed stay closed. |
| `gf`, `<CR>` | Open the node's reference in a preview window. |
| `g?` | Show the key reference. |

While it reads rows, cells, nodes and directory entries, either tool lets Neovim handle input and timers after every 20 ms of work, so a large source keeps the editor responsive. Cancelling the Straps turn during that work returns `cancelled`. Drawing the view and re-sorting it run without pauses.

## Views and references

A new view reuses the table-or-tree split in the current tab or opens one. The plugin keeps up to 20 view buffers named `straps://table/<bufnr>` and `straps://tree/<bufnr>`; find them with `:ls`. At the limit, a new view evicts the oldest one not shown in any window, else the one shown only in the window it reuses, else the call is refused.

`gf` uses the preview window rules and file checks of straps-diagrams: a window already showing the file, the last preview window, a split below an editable window, or a split below the view. The target must resolve; a file already loaded in a buffer opens as it is, and any other file must be a regular readable file of at most 4 MiB and not be read through an autocommand.

## File access

`show_table` and `show_tree` with a CSV/JSON source read the named file or buffer, and the result names it. The `files` source lists directory entries and file sizes, and with `measure = "lines"` reads each file, up to 64 MiB in total. The `lsp_symbols` source reads only a buffer that is already loaded, through the language server already attached to it. The plugin declares both tools with `capability = "read"`, which the ordinary Straps gate allows without asking outside contextual mode. A `bufnr` source reads any loaded buffer, including unnamed scratch buffers that `read_file` cannot reach. These reads do not pass through a guard on `read_file`, so a guard that limits what the model reads must also inspect `source.path`, `source.bufnr`, `source.files.path` and `source.lsp_symbols.path`.

## Contextual mode

Straps refuses to construct a contextual session while an unattested extension prompt layer is registered, which includes `fn.system_prompt_layer.tables`. Call `setup({ prompt_layer = false })` to remove it. Contextual mode denies both tools.

## Install

With nixvim:

```nix
imports = [ straps.nixvimModules.default straps-tables.nixvimModules.default ];
plugins.straps.enable = true;
plugins.straps-tables.enable = true;
plugins.straps-tables.settings.max_rows = 5000;
```

With another plugin manager, put this repository on the runtimepath after straps and call, after `require("straps").setup()`:

```lua
require("straps_tables").setup({})
```

The plugin file registers at load and again on `VimEnter`; a straps loaded later needs the explicit `setup()` call. `require("straps_tables").status().prompt_layer` reports `registered`, `disabled by config.prompt_layer`, or `not registered: straps setup() has not run`.

## Configuration

Setup rejects unknown keys, wrong types and integers outside the bounds.

| Key | Default | Bounds | Meaning |
| --- | --- | --- | --- |
| `max_rows` | `2000` | 1–10000 | Table rows drawn. |
| `max_columns` | `30` | 1–100 | Table columns. |
| `max_cell_width` | `40` | 8–200 | Column width in cells; longer text and ref cells end in `…`, and a longer number shows in shortest `%g` form. |
| `max_nodes` | `2000` | 1–20000 | Tree nodes. |
| `max_depth` | `32` | 1–64 | Tree depth. |
| `max_label_width` | `60` | 8–200 | Tree label width in cells. |
| `highlight` | `true` | | Place highlight extmarks. |
| `prompt_layer` | `true` | | Register the prompt section. |
| `split` | `"vertical"` | | Default split direction. |

Highlight groups, defined with `default = true`: `StrapsTableHeader` (`Title`), `StrapsTableRule` (`Comment`), `StrapsTableRef` (`Underlined`), `StrapsTreeGuide` (`Comment`), `StrapsTreeBar` (`Function`), `StrapsTreeRef` (`Underlined`), `StrapsTreeParent` (`Directory`), `StrapsTreeLeaf` (`Normal`), `StrapsTreeDerived` (`Comment`), `StrapsTreeWarn` (`DiagnosticWarn`).

## Registry entries

| Entry | Default |
| --- | --- |
| `tool.show_table` | `require("straps_tables").show_table`; capability `read`. |
| `tool.show_tree` | `require("straps_tables").show_tree`; capability `read`. |
| `fn.system_prompt_layer.tables` | `lua/straps_tables/prompt.lua` `LAYER`. |
| `skill.tables`, `skill.trees` | `lua/straps_tables/prompt.lua` `TABLE_SKILL` and `TREE_SKILL`. |

## Tests

```sh
nix develop -c sh -c 'for t in tests/*_spec.lua; do busted "$t" < /dev/null || exit 1; done'
nix flake check
```

`STRAPS_ROOT` names the straps checkout the specs load; the devShell sets it to the flake input unless it is already set, and `tests/helpers.lua` falls back to `.ref/straps` then `../straps`. Run one busted process per spec file. Each spec prints `N successes / 0 failures`.

The flake's `straps` input does not yet contain `straps.tabular`, so `nix flake check` and the devShell loop above fail the `show_table` specs and the CSV/JSON tree specs until that input moves to a revision with the module. Until then, run the specs against a local checkout: `STRAPS_ROOT=../straps nix shell nixpkgs#luajitPackages.busted nixpkgs#luajitPackages.nlua -c sh -c 'for t in tests/*_spec.lua; do busted "$t" < /dev/null || exit 1; done'`.

## License

MIT. See [LICENSE](LICENSE).
