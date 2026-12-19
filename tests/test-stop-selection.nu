#!/usr/bin/env -S nu -n
source lib/harness.nu
source ../examples/paseo/lib/process.nu
source lib/process.nu

fixture_new
it "descendants lists a real tree breadth first"
'$nu.pid | into string | save root.pid
^$nu.current-exe -n mid.nu' | save root.nu
'$nu.pid | into string | save mid.pid
^$nu.current-exe -n leaf.nu' | save mid.nu
'$nu.pid | into string | save leaf.pid
exec sleep 60' | save leaf.nu
job spawn { ^$nu.current-exe -n root.nu | complete | ignore } | ignore
let parent = await_pid root.pid
let mid = await_pid mid.pid
let leaf = await_pid leaf.pid
try {
    let tree = descendants $parent (ps)
    check ($mid in $tree) "the direct child is found"
    check ($leaf in $tree) "the grandchild is found too"
    check ($tree == [$mid $leaf]) "the child comes before the grandchild"
} finally {
    if (alive $leaf) { ^kill -KILL $leaf }
    wait_gone $parent
}

it "ancestors includes the caller and its parent and stops at init"
let processes = ps
let ppid = ^ps -o ppid= -p $nu.pid | str trim | into int
let self = ancestors $nu.pid $processes
check ($nu.pid in $self) "includes itself"
check ($ppid in $self) "includes its parent"
check (0 not-in $self) "excludes pid 0"
check (1 not-in $self) "excludes init"

it "alive_of drops reaped pids"
let child = spawn_sleep $env.TEST_TMP
try {
    let live = alive_of [$child $leaf]
    check ($child in $live) "the live process stays"
    check ($leaf not-in $live) "the killed process is dropped"

    it "the dev sweep excludes its caller and ancestors"
    let dev = dev_processes [$nu.pid $ppid $child] $processes
    check ($nu.pid not-in $dev) "the caller is filtered out"
    check ($ppid not-in $dev) "the parent is filtered out"
    check ($child in $dev) "an unrelated process remains"

    it "term_then_kill supports a dry run and stops a normal process"
    term_then_kill [$child] true
    check (alive $child) "dry run leaves the process alone"
    term_then_kill [$child] false
    check (not (alive $child)) "gone after SIGTERM"
} finally {
    if (alive $child) { ^kill -KILL $child }
}

it "term_then_kill escalates for a process that cannot handle TERM"
let stopped = spawn_sleep $env.TEST_TMP
try {
    ^kill -STOP $stopped
    term_then_kill [$stopped] false
    wait_gone $stopped
    check (not (alive $stopped)) "gone after SIGKILL escalation"
} finally {
    if (alive $stopped) { ^kill -KILL $stopped }
}
finish
