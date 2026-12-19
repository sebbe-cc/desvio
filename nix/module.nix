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
    MANIFEST = pathLike;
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
  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      ../bin/desvio
      ../lib
    ];
  };
in
{
  name = "desvio";
  inputs.nixpkgs.path = "/nixpkgs";
  options =
    lib.mapAttrs' (key: type: lib.nameValuePair (lib.toCamelCase key) { inherit type; }) settings
    // {
      extraConfig.type = types.string;
    };

  impl =
    { inputs, options, ... }:
    let
      inherit (inputs.nixpkgs) pkgs;
      configured = options != { };
      assignment =
        key: _:
        let
          value = options.${lib.toCamelCase key} or null;
          literal = if builtins.isBool value then (if value then "1" else "0") else value;
        in
        lib.optionalString (value != null) "$env.DESVIO_${key} = ${builtins.toJSON literal}\n";
      config = pkgs.writeText "desvio.conf" ''
        $env.DESVIO_CONFIG_DIR = $env.PWD
        ${lib.concatMapAttrsStringSep "" assignment settings}
        ${options.extraConfig or ""}
      '';
      runtimeInputs = [
        pkgs.nushell
        pkgs.git
        pkgs.coreutils
        pkgs.gnugrep
      ];
      desvio = writeNuScriptBin pkgs "desvio" ''
        $env.PATH = ("${lib.makeBinPath runtimeInputs}" | split row (char esep)) ++ $env.PATH
        ${lib.optionalString configured ''$env.DESVIO_CONFIG = $env.DESVIO_CONFIG? | default -e "${config}"''}
        source ${src}/bin/desvio
      '';
    in
    {
      packages = {
        inherit desvio;
      }
      // lib.optionalAttrs configured { desvio-config = config; };
      apps.desvio = {
        type = "app";
        program = lib.getExe desvio;
        meta.description = "Assemble and verify a personal integration branch";
      };
    };
}
