#!/usr/bin/env -S nu -n
source lib/tasks.nu

def --wrapped run_cli [...args: string] {
    $env.PASEO_HOME = $env.PASEO_REAL_HOME
    let cli = $env.DESVIO_WORKTREE | path join packages cli bin paseo
    ^$cli ...$args
}

def start_daemon [tree] {
    cd $tree
    $env.PASEO_HOME = $env.PASEO_REAL_HOME
    let logfile = $env.DESVIO_STATE | path join daemon-out.log
    log $"starting ($env.DESVIO_BRANCH) from ($tree) \(log: ($logfile)\)"
    # The daemon must outlive the Nu job table, including after --no-desktop.
    let pid = ^node -e '
        const fd = require("node:fs").openSync(process.argv[1], "w");
        const child = require("node:child_process").spawn("npm", ["start"], {
            detached: true, stdio: ["ignore", fd, fd]
        });
        child.once("spawn", () => { console.log(child.pid); child.unref(); });
    ' $logfile | into int
    $pid | into string | save -f ($env.DESVIO_STATE | path join daemon.pid)
    log 'waiting for it to come up'
    try {
        for _ in 1..60 {
            if (run_cli daemon status | complete).exit_code == 0 { break }
            sleep 1sec
        }
        if (run_cli daemon status | complete).exit_code != 0 {
            die $"daemon did not come up within 60s — read ($logfile)"
        }
        let daemon = daemon_pid $env.PASEO_REAL_HOME
        let cwd = if $daemon != null { paseo_daemon_cwd $daemon } else { '' }
        if $cwd == '' {
            log $"daemon up \(pid ($daemon)\) but its tree could not be verified — no /proc, no lsof"
        } else if (serves_tree $cwd $tree) {
            log $"daemon up — pid ($daemon), serving ($tree)"
        } else {
            die $"a daemon is up \(pid ($daemon)\) but serves '($cwd)'. Something else won the port. Read ($logfile)."
        }
    } catch {|err|
        if (alive $pid) {
            log $"stopping the daemon this script started \(pid ($pid)\)"
            ^kill -TERM $pid
        }
        error make $err
    }
}

# Swap the daemon on the real Paseo home and optionally launch the desktop.
def main [
    --no-desktop  # Only start the daemon
    --yes(-y)     # Stop an existing daemon without prompting
] {
    load_settings
    hide-env -i PASEO_LISTEN
    let tree = $env.DESVIO_WORKTREE
    let cli = $tree | path join packages cli bin paseo
    if not ($tree | path join packages/server/dist/scripts/supervisor-entrypoint.js | path exists) {
        die 'build tree is not built — run nix run .#desvio-build first'
    }
    if (^test -x $cli | complete).exit_code != 0 { die $"no CLI at ($cli) — run nix run .#desvio-build first" }
    let head = ^git -C $tree rev-parse --abbrev-ref HEAD | str trim
    if $head != $env.DESVIO_BRANCH { log $"build tree is on '($head)', expected '($env.DESVIO_BRANCH)' — starting it anyway" }
    let current = daemon_pid $env.PASEO_REAL_HOME
    let cwd = if $current != null { paseo_daemon_cwd $current } else { '' }
    if (serves_tree $cwd $tree) {
        log $"the daemon already serves ($tree) — leaving it alone"
    } else {
        log $"swapping the daemon on ($env.PASEO_REAL_HOME)"
        if $current != null {
            print $"       from: ($cwd | default -e 'unknown tree') \(pid ($current)\)\n       to:   ($tree)"
            show_agents $cli
            if not $yes { confirm 'Stop the daemon and swap?' }
            log 'stopping the current daemon'
            try { run_cli daemon stop } catch { die 'daemon stop failed — nothing was started' }
        }
        start_daemon $tree
    }
    if not $no_desktop {
        log 'launching the desktop app against it'
        const desktop = path self desktop.nu
        exec $nu.current-exe -n $desktop
    }
    print $"Desktop skipped. Launch it with nix run .#desvio-desktop.
To return to the released app, stop the daemon on ($env.PASEO_REAL_HOME) and open Paseo."
}
