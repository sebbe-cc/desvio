{
  inputs,
  pkgs,
  system,
}:
let
  consumer = inputs.adios-flake.lib.mkFlake {
    inherit inputs;
    systems = [ system ];
    modules = [ inputs.self.flakeModule ];
    config.desvio = {
      repo = "my repo";
      branch = "integration";
      name = ''A "quoted" $name'';
      base = "origin/main";
      autoResolve = false;
      extraConfig = ''
        def desvio_verify [] {
          if $env.DESVIO_AUTO_RESOLVE != '0' { die "expected autoResolve = false" }
          $env.DESVIO_NAME | save ($env.DESVIO_STATE | path join verified)
        }
      '';
    };
  };
  desvio = consumer.apps.${system}.desvio.program;
in
pkgs.runCommand "desvio-module-check" { nativeBuildInputs = [ pkgs.git ]; } ''
  export HOME=$PWD
  git init -q -b main "my repo"
  git -C "my repo" config user.name test
  git -C "my repo" config user.email test@example.invalid
  git -C "my repo" commit -qm base --allow-empty
  git -C "my repo" remote add origin "$PWD/my repo"
  touch manifest.txt
  PATH=/no-tools ${desvio} build
  test "$(git -C build-tree branch --show-current)" = integration
  test "$(cat state/verified)" = 'A "quoted" $name'

  printf '#!%s\ntest "$DESVIO_BRANCH" = integration\n' ${pkgs.runtimeShell} > check.sh
  chmod +x check.sh
  ${desvio} run check
  touch "$out"
''
