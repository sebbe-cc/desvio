{
  inputs,
  pkgs,
  system,
}:
let
  consumer =
    config:
    (inputs.adios-flake.lib.mkFlake {
      inherit inputs;
      systems = [ system ];
      modules = [ inputs.self.flakeModule ];
      config.desvio = {
        repo = "my repo";
      }
      // config;
    }).apps.${system};
  rejected = config: !(builtins.tryEval (consumer config).desvio-build.program).success;
  apps = consumer {
    branch = "integration";
    name = ''A "quoted" $name'';
    base = "origin/main";
    manifest = [ "feature # a real merge" ];
    autoResolve = true;
    runtimeInputs = { pkgs, ... }: [ pkgs.diffutils ];
    hooks = {
      preflight = _: "test -f base";
      install = _: ''echo install >> "$DESVIO_STATE/order"'';
      seed = _: ''echo seed >> "$DESVIO_STATE/order"'';
      build = _: [
        "cmp"
        "base"
        "feature"
      ];
      verify =
        { pkgs, ... }:
        pkgs.writeShellScript "verify" ''
          set -eu
          test "$DESVIO_AUTO_RESOLVE" = 1
          test "$PWD" = "$DESVIO_WORKTREE"
          echo "$DESVIO_NAME" >> "$DESVIO_STATE/order"
          exit "''${FAIL_VERIFY:-0}"
        '';
      resolveConflict = _: ''
        test "$1" = feature
        test "$2" = 'feature $subject'
        echo resolved > conflict
      '';
      resolveDeletion = _: ''
        test "$3" = "deleted file"
        test "$4" = deleted-by-them
        touch "$DESVIO_STATE/asked"
        echo keep
      '';
      nextSteps = _: ''echo done >> "$DESVIO_STATE/order"'';
    };
    tasks.inspect =
      { pkgs, ... }:
      pkgs.writeShellScriptBin "inspect" ''
        printf '<%s>\n' fixed "$@"
      '';
  };
in
assert rejected { hooks.verfiy = _: "true"; };
assert rejected { hooks.verify = _: [ ]; };
assert rejected { tasks.abort = _: "true"; };
assert rejected { extraConfig = "old hook"; };
pkgs.runCommand "desvio-module-check" { nativeBuildInputs = [ pkgs.git ]; } ''
  export HOME=$PWD
  git init -q -b main "my repo"
  git -C "my repo" config user.name test
  git -C "my repo" config user.email test@example.invalid
  touch "my repo/base" "my repo/conflict"
  echo original > "my repo/deleted file"
  git -C "my repo" add .
  git -C "my repo" commit -qm base
  git -C "my repo" checkout -qb feature
  touch "my repo/feature"
  echo topic > "my repo/conflict"
  git -C "my repo" rm -q "deleted file"
  git -C "my repo" add .
  git -C "my repo" commit -qm 'feature $subject'
  git -C "my repo" checkout -q main
  echo upstream > "my repo/conflict"
  echo upstream > "my repo/deleted file"
  git -C "my repo" commit -qam upstream
  git -C "my repo" remote add origin "$PWD/my repo"

  PATH=/no-tools ${apps.desvio-build.program}
  test "$(git -C build-tree branch --show-current)" = integration
  test "$(cat build-tree/conflict)" = resolved
  test "$(cat 'build-tree/deleted file')" = upstream
  test -f state/asked
  printf '%s\n' install seed 'A "quoted" $name' done | diff - state/order
  ${apps.desvio-inspect.program} 'two words' "" "*" --help > args
  printf '<%s>\n' fixed 'two words' "" "*" --help | diff - args
  status=0
  FAIL_VERIFY=7 ${apps.desvio-build.program} --no-bisect-gate || status=$?
  test "$status" = 7
  test ! -d state/build.lock
  ${apps.desvio-abort.program}
  touch "$out"
''
