{
  description = "straps-tables — show_table and show_tree tools and a prompt layer so a straps agent hands tables and hierarchies over as views";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nixpkgs-0_11.url = "github:NixOS/nixpkgs/ac62194c3917d5f474c1a844b6fd6da2db95077d";
    straps.url = "git+https://github.com/ducharmemp/straps";
    straps.inputs.nixpkgs.follows = "nixpkgs";
    neovim-nightly-overlay.url = "github:nix-community/neovim-nightly-overlay";
  };

  outputs = { self, nixpkgs, nixpkgs-0_11, straps, ... }@inputs:
    let
      systems = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
      nightlyPackages = system: inputs.neovim-nightly-overlay.inputs.nixpkgs.legacyPackages.${system}.extend (_: _: {
        neovim-unwrapped = inputs.neovim-nightly-overlay.packages.${system}.default;
      });

      mkTables = pkgs: pkgs.vimUtils.buildVimPlugin {
        pname = "straps-tables";
        version = self.shortRev or self.dirtyShortRev or "dev";
        src = self;
        meta = {
          description = "Sortable tables and foldable trees in a split for straps.nvim agents";
          license = nixpkgs.lib.licenses.mit;
        };
      };

      testPackages = nvimPkgs: [ nvimPkgs.neovim nvimPkgs.luajitPackages.busted nvimPkgs.luajitPackages.nlua ];

      mkCheck = pkgs: nvimPkgs: pkgs.stdenvNoCC.mkDerivation {
        name = "straps-tables-tests";
        src = self;
        nativeBuildInputs = testPackages nvimPkgs;
        dontBuild = true;
        doCheck = true;
        checkPhase = ''
          export HOME=$TMPDIR
          export XDG_DATA_HOME=$TMPDIR/data XDG_STATE_HOME=$TMPDIR/state XDG_CACHE_HOME=$TMPDIR/cache
          export STRAPS_ROOT=${straps}
          fail=0
          for t in tests/*_spec.lua; do
            echo "== $t"
            busted "$t" || fail=1
          done
          [ "$fail" = 0 ]
        '';
        installPhase = "touch $out";
      };

      mkShell = pkgs: nvimPkgs: pkgs.mkShell {
        packages = testPackages nvimPkgs;
        shellHook = ''
          export STRAPS_ROOT=''${STRAPS_ROOT:-${straps}}
        '';
      };

      mkTrynix = pkgs: pkgs.wrapNeovimUnstable pkgs.neovim-unwrapped {
        plugins = [ straps.packages.${pkgs.stdenv.hostPlatform.system}.default (mkTables pkgs) ];
        waylandSupport = false;
        luaRcContent = ''require("straps").setup({}) require("straps_tables").setup({})'';
        wrapperArgs = [ "--prefix" "PATH" ":" (nixpkgs.lib.makeBinPath [ pkgs.curl pkgs.ripgrep ]) ];
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        straps-tables = mkTables pkgs;
        trynix = mkTrynix pkgs;
        default = straps-tables;
      });

      overlays.default = final: prev: {
        vimPlugins = prev.vimPlugins // { straps-tables = mkTables final; };
      };

      nixvimModules = rec {
        straps-tables = { lib, config, pkgs, ... }:
          let
            cfg = config.plugins.straps-tables;
          in
          {
            options.plugins.straps-tables = {
              enable = lib.mkEnableOption "straps-tables, tables and trees for straps agents";
              package = lib.mkOption {
                type = lib.types.package;
                default = mkTables pkgs;
                defaultText = lib.literalExpression ''straps-tables.packages.''${system}.default'';
                description = "The straps-tables plugin package.";
              };
              settings = lib.mkOption {
                type = with lib.types; attrsOf anything;
                default = { };
                example = {
                  max_rows = 5000;
                  split = "horizontal";
                };
                description = ''
                  Passed verbatim to require("straps_tables").setup(). See the
                  config table in lua/straps_tables/init.lua for every key.
                '';
              };
            };
            config = lib.mkIf cfg.enable {
              extraPlugins = [ cfg.package ];
              extraConfigLua = lib.mkAfter ''
                require("straps_tables").setup(${lib.generators.toLua { } cfg.settings})
              '';
            };
          };
        default = straps-tables;
      };

      checks = nixpkgs.lib.genAttrs systems (system: let pkgs = nixpkgs.legacyPackages.${system}; in {
        tests = mkCheck pkgs pkgs;
        tests-0_11 = mkCheck pkgs nixpkgs-0_11.legacyPackages.${pkgs.stdenv.hostPlatform.system};
      } // nixpkgs.lib.optionalAttrs (inputs.neovim-nightly-overlay.packages ? ${system}) {
        tests-nightly = mkCheck pkgs (nightlyPackages system);
      });

      devShells = forAllSystems (pkgs: {
        default = mkShell pkgs pkgs;
        nvim-0_11 = mkShell pkgs nixpkgs-0_11.legacyPackages.${pkgs.stdenv.hostPlatform.system};
      });
    };
}
