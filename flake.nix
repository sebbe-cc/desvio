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
      flake = { inherit flakeModule; };
      modules = [ flakeModule ];
      perSystem =
        {
          pkgs,
          system,
          self',
          ...
        }:
        {
          packages.default = self'.packages.desvio;
          apps.default = self'.apps.desvio;
          checks.module = import ./nix/check.nix { inherit inputs pkgs system; };
        };
    };
}
