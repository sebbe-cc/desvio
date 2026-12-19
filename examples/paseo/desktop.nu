#!/usr/bin/env -S nu -n
source lib/tasks.nu

def port_open [port] {
    (^node -e '
        const s = require("node:net").connect(Number(process.argv[1]), "127.0.0.1");
        s.once("error", () => process.exit(1)).once("connect", () => s.end());
    ' $port | complete).exit_code == 0
}

# Launch the dev desktop against the existing daemon with throwaway user data.
def main [
    --no-seed  # Add the daemon endpoint by hand
] {
    load_settings
    let tree = $env.DESVIO_WORKTREE
    let port = $env.PASEO_REAL_PORT? | default '6767'
    let dev_port = $env.PASEO_FORK_DESKTOP_PORT? | default '6769'
    let cdp = $env.PASEO_FORK_CDP_PORT? | default '9333'
    if not ($tree | path join packages/desktop | path exists) { die $"no Paseo build at ($tree) — run nix run .#desvio-build first" }
    if not (port_open $port) {
        die $"no daemon on 127.0.0.1:($port). Start it with nix run .#desvio-start -- --no-desktop.
  Enabling built-in daemon management would start a second, empty daemon."
    }
    $env.PASEO_DEV_ROOT = $tree | path join .dev/desktop-real-daemon
    $env.PASEO_HOME = $env.PASEO_DEV_ROOT | path join .dev/paseo-home
    $env.PASEO_LISTEN = $"127.0.0.1:($dev_port)"
    $env.PASEO_DEV_MANAGED_HOME = '1'
    hide-env -i PASEO_DEV_SEED_HOME
    $env.PASEO_DEV_DAEMON_ENDPOINT = $"localhost:($port)"
    $env.PASEO_ELECTRON_USER_DATA_DIR = $env.PASEO_DEV_ROOT | path join .dev/user-data
    mkdir $env.PASEO_ELECTRON_USER_DATA_DIR
    {version: 1} | merge (desktop_settings false) | to json | save -f ($env.PASEO_ELECTRON_USER_DATA_DIR | path join desktop-settings.json)

    let resolved = (^node --input-type=module -e '
        import { pathToFileURL } from "node:url";
        const { resolveDevUserDataDir } = await import(pathToFileURL(process.argv[1]));
        console.log(resolveDevUserDataDir({
            devRoot: process.env.PASEO_DEV_ROOT,
            inheritedUserDataDir: process.env.PASEO_ELECTRON_USER_DATA_DIR,
            fallbackRoot: process.env.PASEO_DEV_ROOT,
        }));
    ' ($tree | path join packages/desktop/scripts/dev-runtime-config.mjs) | complete).stdout | str trim
    if $resolved != '' and $resolved != $env.PASEO_ELECTRON_USER_DATA_DIR {
        die $"userData mismatch — refusing to launch.
  seeded:   ($env.PASEO_ELECTRON_USER_DATA_DIR)
  Electron: ($resolved)"
    }
    let cli = $tree | path join packages/cli/bin/paseo
    let daemon = try { (PASEO_HOME=$env.PASEO_REAL_HOME ^$cli daemon status --json | complete).stdout | from json | get daemonVersion } catch { 'unknown' }
    let version = try { open ($tree | path join package.json) | get version } catch { 'unknown' }
    let seeding = if $no_seed { $"off — add localhost:($port) by hand" } else {
        if (port_open $cdp) { die $"port ($cdp) is already in use. Set PASEO_FORK_CDP_PORT or pass --no-seed." }
        $env.PASEO_ELECTRON_REMOTE_DEBUGGING_PORT = $cdp
        let server = try { open -r ($env.PASEO_REAL_HOME | path join server-id) | str trim }
        const seeder = path self lib/seed.mjs
        job spawn {
            $env.SEED_CDP_PORT = $cdp
            $env.SEED_ENDPOINT = $"localhost:($port)"
            $env.SEED_SERVER_ID = $server | default -e srv_unknown
            $env.SEED_KEY = '@paseo:daemon-registry'
            ^node $seeder
        } | ignore
        $"on — localhost:($port) added automatically \(CDP ($cdp)\)"
    }
    print $"  ($env.DESVIO_NAME) desktop → real daemon
  Daemon:     localhost:($port)
  Versions:   daemon ($daemon) vs build ($version)
  Home:       ($env.PASEO_HOME) \(throwaway\)
  userData:   ($env.PASEO_ELECTRON_USER_DATA_DIR)
  Host seed:  ($seeding)"
    ^npm --prefix $tree run dev --workspace=@getpaseo/desktop
}
