def alive [pid] {
    if $pid == null or $pid <= 1 or (^kill -0 $pid | complete).exit_code != 0 { return false }
    # A terminated child may still have a PID until its parent reaps it.
    (^ps -o stat= -p $pid | complete).stdout !~ '^\s*Z'
}

def daemon_pid [home] {
    let pid = try { open -r ($home | path join paseo.pid) | from json | get pid | into int }
    if (alive $pid) { $pid }
}

def paseo_daemon_cwd [pid] {
    let cwd = try { ^readlink $"/proc/($pid)/cwd" err> /dev/null | str trim --right } catch { '' }
    let path = if ($cwd | is-not-empty) { $cwd } else {
        try {
            (^lsof -a -p $pid -d cwd -Fn | complete).stdout
                | lines | where {|line| $line =~ '^n' } | first | str substring 1..
        } catch { '' }
    }
    $path | str replace -r ' \(deleted\)$' ''
}

def serves_tree [cwd tree] { $cwd == $tree or ($cwd | str starts-with $"($tree)/") }

def descendants [pid processes] {
    mut frontier = [$pid]
    mut all = []
    while ($frontier | is-not-empty) {
        let parents = $frontier
        $frontier = $processes | where ppid in $parents | each { $in.pid }
        $all = $all | append $frontier
    }
    $all
}

def ancestors [pid processes] {
    mut current = $pid
    mut result = []
    while $current != null and $current > 1 {
        $result = $result | append $current
        let child = $current
        $current = $processes | where pid == $child | get -o 0.ppid
    }
    $result
}

def dev_processes [candidates processes] {
    let exclude = ancestors $nu.pid $processes
    $candidates | uniq | where {|pid| $pid not-in $exclude and (alive $pid) }
}

def alive_of [pids] { $pids | where {|pid| alive $pid } }

def term_then_kill [pids dry_run] {
    let targets = alive_of $pids
    if ($targets | is-empty) { return }
    for pid in $targets {
        let command = (^ps -o command= -p $pid | complete).stdout | str substring -g 0..<100 | str trim
        let action = if $dry_run { 'would kill' } else { 'kill' }
        print $"       ($action) ($pid)  ($command)"
    }
    if $dry_run { return }
    ^kill -TERM ...$targets | complete | ignore
    for _ in 1..20 {
        if (alive_of $targets | is-empty) { return }
        sleep 500ms
    }
    let left = alive_of $targets
    if ($left | is-not-empty) {
        print $"did not go on SIGTERM, sending SIGKILL: ($left | str join ' ')"
        ^kill -KILL ...$left | complete | ignore
        sleep 1sec
    }
}
