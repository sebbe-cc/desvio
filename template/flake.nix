{
  description = "My Desvio build";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    adios-flake.url = "github:Mic92/adios-flake";
    desvio.url = "git+https://source.tanstack.com/@sebbe-cc/desvio.git";
    desvio.inputs.nixpkgs.follows = "nixpkgs";
    desvio.inputs.adios-flake.follows = "adios-flake";
  };
  outputs =
    inputs@{ self, adios-flake, ... }:
    adios-flake.lib.mkFlake {
      inherit inputs self;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      modules = [ inputs.desvio.flakeModule ];
      config.desvio = {
        repo = "../myproject";
        branch = "my-build";
        manifest = [
          # "my-topic # why I keep it"
        ];
        autoResolve = false;
        runtimeInputs = { pkgs, ... }: [ pkgs.nodejs ];
        hooks = {
          install = _: [
            "npm"
            "ci"
          ];
          verify = _: [
            "npm"
            "test"
          ];
        };
        tasks.start = _: [
          "npm"
          "start"
          "--"
        ];
      };
    };
}
