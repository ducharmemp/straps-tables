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

The repository has no `flake.lock`. Without `--no-write-lock-file`, Nix creates one. The flake's Straps input therefore resolves to the current default branch of Straps on each run.

`STRAPS_ROOT` names the Straps checkout the specs load, as an absolute path. The development shell sets it to the flake's Straps input unless it is already set, and `tests/helpers.lua` falls back to `.ref/straps`, then `../straps`. To test against a local Straps checkout:

```sh
STRAPS_ROOT="$PWD/../straps" nix shell nixpkgs#luajitPackages.busted nixpkgs#luajitPackages.nlua -c sh -c 'for t in tests/*_spec.lua; do busted "$t" < /dev/null || exit 1; done'
```

## Documentation

Behavior changes go in `doc/straps-tables.txt` in the same change. Change `README.md` only when the change alters the pitch, the requirements, the install steps, the quick start, the headline features or a data disclosure; the README holds no full option reference, limits or edge cases.
