source process.nu

# A live daemon reads dist lazily. Rewriting it mid-session can break the daemon.
def check_daemon_tree [pid cwd] {
    if ($cwd | is-empty) {
        error make -u $"a daemon \(pid ($pid)\) is running and this machine cannot say which tree it serves.
  Install lsof or stop the daemon, then re-run."
    }
    if (serves_tree $cwd $env.DESVIO_WORKTREE) {
        error make -u $"a daemon \(pid ($pid)\) is serving from this tree:
    ($cwd)
  Quit it first, then re-run."
    }
}

def preflight [] {
    let pid = daemon_pid ($env.PASEO_REAL_HOME? | default ($env.HOME | path join .paseo))
    if $pid != null { check_daemon_tree $pid (paseo_daemon_cwd $pid) }
}
