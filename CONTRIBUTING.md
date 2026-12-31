# Contributing to straps-tables

## Run the tests

Run every spec in the development shell, one busted process per file:

```sh
nix develop --no-write-lock-file -c sh -c 'for t in tests/*_spec.lua; do busted "$t" < /dev/null || exit 1; done'
```

Each spec prints `N successes / 0 failures` when it passes. The loop stops at the first failing spec and skips the specs after it. Run the packaged checks with:

```sh
nix flake check --no-write-lock-file
```

`nix flake check` runs `tests` with the default Neovim, `tests-nightly` on the Neovim nightly that `flake.lock` pins, and `tests-0_11` with Neovim 0.11.5, busted and nlua from the nixpkgs revision that `flake.nix` names as `nixpkgs-0_11`. Run the specs under Neovim 0.11.5 in a shell with:

```sh
nix develop .#nvim-0_11 --no-write-lock-file -c sh -c 'for t in tests/*_spec.lua; do busted "$t" < /dev/null || exit 1; done'
```

`flake.lock` pins the flake's Straps input to one revision. The development shell and `nix flake check` test against that revision. `--no-write-lock-file` stops Nix from changing `flake.lock`.

The `tests-nightly` check exists on every system except `x86_64-darwin`. A weekly CI run uses the newest nightly.

`STRAPS_ROOT` names the Straps checkout the specs load, as an absolute path. The development shell sets it to the flake's Straps input unless it is already set, and `tests/helpers.lua` falls back to `.ref/straps`, then `../straps`. To test against a local Straps checkout:

```sh
STRAPS_ROOT="$PWD/../straps" nix shell nixpkgs#luajitPackages.busted nixpkgs#luajitPackages.nlua -c sh -c 'for t in tests/*_spec.lua; do busted "$t" < /dev/null || exit 1; done'
```

## Documentation

Behavior changes go in `doc/straps-tables.txt` in the same change. Change `README.md` only when the change alters the pitch, the requirements, the install steps, the quick start, the headline features or a data disclosure; the README holds no full option reference, limits or edge cases.
