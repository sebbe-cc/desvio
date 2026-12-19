#!/usr/bin/env -S nu -n
source lib/tasks.nu

# Stop the desktop, daemons, their agent processes and dev processes.
def main [
    --yes(-y)      # Skip confirmation
    --dry-run(-n)  # Print the targets without stopping anything
    --keep-app     # Leave the desktop running
    --keep-daemon  # Leave daemons and their agents running
] {
    load_settings
    let tree = $env.DESVIO_WORKTREE
    let local = $tree | path join packages/cli/bin/paseo
    let cli = if (^test -x $local | complete).exit_code == 0 { $local } else { which ^paseo | get -o 0.path }
    let homes = [
        $env.PASEO_REAL_HOME
        ($tree | path join .dev/desktop-real-daemon/.dev/paseo-home)
        ($tree | path join .dev/paseo-home)
    ]
    let processes = ps -l | select pid ppid command
    let apps = $processes | compact command | where command =~ 'Contents/MacOS/Paseo' and command !~ 'Helper' | each { $in.pid }
    let daemons = $homes | each {|home|
        let pid = daemon_pid $home
        if $pid != null { {home: $home pid: $pid} }
    }
    let servers = $daemons | each { $in.pid }
    let agents = $servers | each {|p| descendants $p $processes } | flatten | uniq
    let wrapper = try { open -r ($env.DESVIO_STATE | path join daemon.pid) | into int }
    let candidates = $processes | compact command | where {|p| $tree in $p.command } | each { $in.pid } | append $wrapper | compact
    let protected = [
        ...(if $keep_app { $apps } else { [] })
        ...(if $keep_daemon { $servers | append $agents | append $wrapper } else { [] })
    ]
    let dev = dev_processes $candidates $processes | where {|pid| $pid not-in $protected }
    let targets = $apps | append $servers | append $agents | append $dev | uniq | where {|pid| $pid not-in $protected }
    if ($targets | is-empty) { log 'nothing to stop — no app, no daemon, no dev processes'; return }

    log 'about to stop'
    if not $keep_app { print $"       app:    ($apps | str join ' ')" }
    if not $keep_daemon and ($servers | is-not-empty) {
        print $"       daemon: ($servers | str join ' ')\n       agents: ($agents | length) process\(es\) under it"
        if $cli != null { show_agents $cli }
    }
    print $"       dev:    ($dev | str join ' ')"
    if (ancestors $nu.pid $processes | any {|p| $p in $targets }) {
        log 'This kills the agent running it. Run it from a terminal instead.'
    }
    if not $yes and not $dry_run { confirm 'Stop all of it?' }

    if not $keep_app { term_then_kill $apps $dry_run }
    if not $keep_daemon {
        for daemon in $daemons {
            let home = $daemon.home
            if (daemon_pid $home) != $daemon.pid { continue }
            log $"stopping the daemon on ($home) \(pid ($daemon.pid)\)"
            if $dry_run {
                print $"       would paseo daemon stop --home ($home) --force"
            } else if $cli != null and (PASEO_HOME=$home ^$cli daemon stop --home $home --force | complete).exit_code == 0 {
                print '       stopped cleanly'
            } else {
                log 'daemon stop did not work — signalling the daemon directly'
                term_then_kill [$daemon.pid] false
            }
        }
        term_then_kill $agents $dry_run
    }
    term_then_kill $dev $dry_run
    if $dry_run { log 'dry run — nothing was stopped'; return }
    let left = alive_of $targets
    if ($left | is-not-empty) { die $"still up after SIGKILL: ($left | str join ' ')" }
    log 'all stopped'
}
