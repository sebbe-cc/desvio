{
  description = "Paseo Plus";
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    adios-flake.url = "github:Mic92/adios-flake";
    desvio.url = "git+https://source.tanstack.com/@sebbe-cc/desvio.git";
    desvio.inputs.nixpkgs.follows = "nixpkgs";
    desvio.inputs.adios-flake.follows = "adios-flake";
  };
  outputs =
    inputs@{ self, adios-flake, ... }:
    let
      settings = {
        PASEO_PRODUCT_NAME = "Paseo Plus";
        # PASEO_APP_DEST = "/Applications";
        # PASEO_LOGO_PLUS = "auto";
      };
      script =
        name:
        { pkgs, lib, ... }:
        [ "env" ]
        ++ lib.mapAttrsToList (key: value: "${key}=${value}") settings
        ++ [
          "${pkgs.nushell}/bin/nu"
          "-n"
          "${inputs.desvio}/examples/paseo/${name}.nu"
        ];
    in
    adios-flake.lib.mkFlake {
      inherit inputs self;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      modules = [ inputs.desvio.flakeModule ];
      config.desvio = {
        repo = "~/workspace/paseo";
        branch = "plus";
        name = "paseo-plus";
        base = "origin/main";
        cleanKeep = "-e node_modules -e .expo -e dist";
        manifest = [
          # "my-topic # why I keep it"
        ];
        runtimeInputs = { pkgs, ... }: [ pkgs.nodejs ];
        hooks = {
          preflight = script "preflight";
          install = _: ''
            stamp="$DESVIO_STATE/stamp-deps"
            hash=$(git hash-object package-lock.json)
            if [[ ! -f "$stamp" || $(cat "$stamp") != "$hash" ]]; then
              npm ci
              echo "$hash" > "$stamp"
            fi
          '';
          seed = _: ''
            file=packages/app/.expo/types/router.d.ts
            if [[ ! -e "$file" && -f "$DESVIO_REPO/$file" ]]; then
              mkdir -p "$(dirname "$file")"
              cp "$DESVIO_REPO/$file" "$file"
            fi
          '';
          build = _: [
            "npm"
            "run"
            "build:server"
          ];
          verify = _: ''
            npm run typecheck
            npm run lint
          '';
          verifyQuick = _: [
            "npm"
            "run"
            "typecheck"
          ];
          nextSteps = _: [
            "echo"
            "Start with nix run .#desvio-start or package with nix run .#desvio-package && nix run .#desvio-install"
          ];
        };
        tasks = {
          start = script "start";
          stop = script "stop";
          desktop = script "desktop";
          package = script "package";
          install = script "install";
        };
      };
    };
}
