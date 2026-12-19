{
  lib,
  types,
  writeNuScriptBin,
}:
let
  settings = with types; {
    REPO = string;
    BRANCH = string;
    NAME = string;
    BASE = string;
    REMOTE = string;
    WORKTREE = string;
    STATE = string;
    CLEAN_KEEP = string;
    AUTO_RESOLVE = bool;
    RESOLVER_MODEL = string;
    RESOLVER_EFFORT = string;
    SUSPECT = enum "suspect" [
      "warn"
      "fail"
    ];
    BISECT_GATE = union [
      bool
      (enum "bisectGate" [ "ask" ])
    ];
    INTERACTIVE = bool;
  };
  hookNames = [
    "preflight"
    "install"
    "seed"
    "build"
    "verify"
    "verifyQuick"
    "nextSteps"
    "resolveConflict"
    "resolveDeletion"
  ];
in
{
  name = "desvio";
  inputs.nixpkgs.path = "/nixpkgs";
  options =
    lib.mapAttrs' (key: type: lib.nameValuePair (lib.toCamelCase key) { inherit type; }) settings
    // {
      manifest.type = types.union [
        (types.listOf types.string)
        types.pathLike
      ];
      hooks.type = (types.struct "hooks" (lib.genAttrs hookNames (_: types.function))).override {
        total = false;
        unknown = false;
      };
      tasks.type = types.attrsOf types.function;
      runtimeInputs.type = types.function;
      extraConfig.type = types.never;
    };

  impl =
    { inputs, options, ... }:
    let
      inherit (inputs.nixpkgs) pkgs system;
      args = {
        inherit pkgs lib system;
        config = options;
      };
      command =
        name: make:
        let
          result = make args;
        in
        if builtins.isPath result || (lib.isDerivation result && result.destination or null == "") then
          [ result ]
        else if lib.isDerivation result then
          [ (lib.getExe result) ]
        else if builtins.isString result && result != "" then
          [
            (pkgs.writeShellScript "desvio-${name}" ''
              set -euo pipefail
              ${result}
            '')
          ]
        else if
          builtins.isList result
          && result != [ ]
          && builtins.all builtins.isString result
          && builtins.head result != ""
        then
          result
        else
          throw "desvio.${name} must return a command, argument list or executable";
      actions = [
        "build"
        "abort"
      ];
      tasks = options.tasks or { };
      taskNames = builtins.attrNames tasks;
      validTask =
        name: !(builtins.elem name actions) && builtins.match "[a-zA-Z0-9][a-zA-Z0-9_-]*" name != null;
      manifest = options.manifest or [ ];
      environment = lib.mapAttrs' (
        key: _:
        let
          value = options.${lib.toCamelCase key};
        in
        lib.nameValuePair "DESVIO_${key}" (
          if builtins.isBool value then (if value then "1" else "0") else value
        )
      ) (lib.filterAttrs (key: _: options ? ${lib.toCamelCase key}) settings);
      config = environment // {
        DESVIO_MANIFEST =
          if builtins.isList manifest then
            pkgs.writeText "manifest.txt" (lib.concatLines manifest)
          else
            manifest;
        DESVIO_HOOKS = lib.mapAttrs command (options.hooks or { });
        DESVIO_TASKS = lib.mapAttrs command tasks;
      };
      data = pkgs.writeText "desvio.json" (builtins.toJSON config);
      runtimeInputs = [
        pkgs.nushell
        pkgs.git
        pkgs.coreutils
        pkgs.gnugrep
      ]
      ++ lib.optionals (options ? runtimeInputs) (options.runtimeInputs args);
      app =
        name:
        let
          program = writeNuScriptBin pkgs "desvio-${name}" ''
            source ${../lib}/commands.nu
            def --wrapped main [...args: string] {
                hide-env -i ...($env | columns | where {|key| $key =~ '^DESVIO_' })
                $env.PATH = ("${lib.makeBinPath runtimeInputs}" | split row (char esep)) ++ $env.PATH
                load-env (open ${data})
                desvio "${name}" $args
            }
          '';
        in
        lib.nameValuePair "desvio-${name}" {
          type = "app";
          program = lib.getExe program;
          meta.description = "Desvio ${name}";
        };
    in
    if options ? extraConfig then
      throw "Replace config.desvio.extraConfig with config.desvio.hooks"
    else if (options.repo or "") == "" then
      throw "Set config.desvio.repo to a live checkout"
    else if !(builtins.all validTask taskNames) then
      throw "Use simple desvio task names other than build or abort"
    else
      { apps = builtins.listToAttrs (map app (actions ++ taskNames)); };
}
