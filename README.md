# straps-tables

The agent shows results as sortable, filterable tables and foldable trees; `gf` opens referenced files. An extension for [Straps](https://github.com/ducharmemp/straps).

```
name   │ time (ms) ▼ │ where
───────┼─────────────┼────────────────
lexer  │       40.00 │ lua/lexer.lua:3
señal  │       20.25 │
ast    │        0.00 │ lua/ast.lua:9
```

```
root         100 KiB  ████████████████
├─ src        40 KiB  ██████████▋        40.0%
│  ├─ a.lua   30 KiB  ████████████████   75.0%
│  └─ b.lua   10 KiB  █████▍             25.0%
└─ doc        60 KiB  ████████████████   60.0%
```

When a result compares items across several attributes, or has a hierarchy, the agent calls `show_table` or `show_tree` and the view opens in a split window beside the transcript. You sort and filter the table, fold the tree, and press `gf` on a `path:line` reference to open the file. Trees can come from a CSV or JSON file, a directory walk, or your language server's document symbols (the functions, classes and other named items it reports for a file). The agent's reply keeps only the rows that support its conclusion.

straps-tables makes no network requests of its own. Straps sends this extension's tool definitions, tool results and prompt text to your session's provider with the rest of the session; the extension sends nothing else and costs nothing on its own. See `:help straps-tables-data`.

## Requirements

Neovim 0.11 or newer (the specs pass under Neovim 0.11.5 and 0.13.0) and a Straps revision from 2026-12-13 or later; straps-suite installs one (`:help straps-tables-requirements` names the commit).

## Install

Included in [straps-suite](https://github.com/ducharmemp/straps-suite) as `extensions.tables`.

Try it: `nix run github:ducharmemp/straps-tables#trynix`. `trynix` is a flake package that starts Neovim with Straps and this extension configured. Inside it, run `:StrapsLogin` to enter an Anthropic API key, then `:Straps` to open a session.

## Quick start

In a Straps session, ask "Which directories take the most space?" A tree opens in a split. Press `za` to fold a directory, `s` to sort children by size (press it again for input order), and `g?` for every key.

## Standalone install

The plugin file registers the extension when Neovim starts, so call `setup()` only to change options or when Straps loads after startup.

lazy.nvim:

```lua
{
  'ducharmemp/straps-tables',
  lazy = false,
  dependencies = { 'ducharmemp/straps' },
  main = 'straps_tables',
  opts = {},
}
```

Keep your Straps spec with its `setup()` call; lazy.nvim runs it before this extension's setup.

vim.pack (requires Neovim 0.12):

```lua
vim.pack.add({
  'https://github.com/ducharmemp/straps',
  'https://github.com/ducharmemp/straps-tables',
})
require('straps').setup()
require('straps_tables').setup()
```

Nixvim flake inputs:

```nix
{
  inputs.straps.url = "github:ducharmemp/straps";
  inputs.straps-tables.url = "github:ducharmemp/straps-tables";
}
```

Nixvim configuration:

```nix
{
  imports = [
    inputs.straps.nixvimModules.default
    inputs.straps-tables.nixvimModules.default
  ];
  plugins.straps.enable = true;
  plugins.straps-tables.enable = true;
  plugins.straps-tables.settings = { max_rows = 5000; };
}
```

## Configuration

Pass options to `setup()` or to the Nixvim `settings` attribute:

| Option | Default | Meaning |
| --- | --- | --- |
| `split` | `"vertical"` | Direction of the view split. |
| `max_rows` | `2000` | Table rows drawn (1 to 10000). |
| `max_nodes` | `2000` | Tree nodes (1 to 20000). |

See `:help straps-tables` for every option.

## File access

A guard is a policy function you install in Straps that can block tool calls. The tools read table and tree source files and loaded buffers themselves, so a guard you attach to `read_file` does not see or block those reads. If you use a guard to limit what the agent reads, see `:help straps-tables-file-access`.

## Documentation

`:help straps-tables` covers the tool inputs, keys, sources, file access and registry entries. `:checkhealth straps_tables` checks registration, the `straps.tabular` module, and whether your `ambiwidth` or `setcellwidths()` settings misalign views.

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md) for the test commands.

## License

MIT. See [LICENSE](LICENSE).
