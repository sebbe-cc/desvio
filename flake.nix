{
  description = "Build a personal integration branch from a manifest of Git branches";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nushellWith.url = "github:Ypares/nushellWith";
    nushellWith.inputs.nixpkgs.follows = "nixpkgs";
    adios-flake.url = "github:Mic92/adios-flake";
    adios.follows = "adios-flake/adios";
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      nushellWith,
      adios,
      adios-flake,
    }:
    let
      flakeModule = import ./nix/module.nix {
        inherit (nixpkgs) lib;
        inherit (nushellWith.lib) writeNuScriptBin;
        inherit (adios.adios) types;
      };
    in
    adios-flake.lib.mkFlake {
      inherit inputs self;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      flake = {
        inherit flakeModule;
        templates.paseo = {
          path = ./examples/paseo/template;
          description = "Build and run Paseo Plus with Desvio";
        };
        templates.default = {
          path = ./template;
          description = "Configure a Desvio build with adios-flake";
        };
      };
      perSystem =
        { pkgs, system, ... }:
        let
          src = nixpkgs.lib.fileset.toSource {
            root = ./.;
            fileset = nixpkgs.lib.fileset.unions [
              ./lib
              ./examples/paseo
              ./tests
            ];
          };
        in
        {
          checks.runtime =
            pkgs.runCommand "desvio-runtime-check"
              {
                nativeBuildInputs = [
                  pkgs.nushell
                  pkgs.git
                  pkgs.gnugrep
                ]
                ++ pkgs.lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.procps;
              }
              ''
                export HOME="$TMPDIR"
                nu -n ${src}/tests/run.nu
                touch "$out"
              '';
          checks.module = import ./nix/check.nix { inherit inputs pkgs system; };
        };
    };
}
