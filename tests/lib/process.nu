# Record each child PID before exec so the tests only signal their own fixtures.
def await_pid [file] {
    for _ in 1..100 {
        let pid = try { open --raw $file | into int }
        if $pid != null { return $pid }
        sleep 50ms
    }
    error make -u $"process never started: ($file)"
}

def spawn_sleep [dir] {
    let file = $dir | path join sleep.pid
    rm -f $file
    job spawn {
        cd $dir
        ^$nu.current-exe -n -c '$nu.pid | into string | save sleep.pid; exec sleep 60' | complete | ignore
    } | ignore
    await_pid $file
}

def wait_gone [pid] {
    for _ in 1..100 {
        if not (alive $pid) { return }
        sleep 50ms
    }
    error make -u $"pid ($pid) did not exit"
}
