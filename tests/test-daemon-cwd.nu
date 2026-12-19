#!/usr/bin/env -S nu -n
source lib/harness.nu
source ../lib/common.nu
source ../examples/paseo/desvio.conf
source lib/process.nu

fixture_new
hide-env -i PASEO_REAL_HOME
$env.DESVIO_WORKTREE = $env.TEST_TMP | path expand | path join build-tree
let dir = $env.DESVIO_WORKTREE | path join packages server
let pidfile = $env.HOME | path join .paseo paseo.pid
mkdir $dir ($pidfile | path dirname)

it "desvio_preflight passes without a pidfile"
check (try { desvio_preflight; true } catch { false }) 'no daemon is allowed'

let pid = spawn_sleep $dir
try {
    it "paseo_daemon_cwd resolves a live process's real directory"
    assert_eq $dir (paseo_daemon_cwd $pid) "the actual cwd is returned"

    it "a daemon in a subdirectory blocks the build"
    {pid: $pid} | to json | save $pidfile
    let reason = try { desvio_preflight; '' } catch {|err| $err.msg }
    assert_contains $reason 'is serving from this tree' 'preflight names the running daemon'

    it "a different tree is safe, including one sharing its prefix"
    check (try { check_daemon_tree $pid ($env.TEST_TMP | path join somewhere else); true } catch { false }) "another tree passes"
    check (try { check_daemon_tree $pid $"($env.DESVIO_WORKTREE)-other/packages/server"; true } catch { false }) "the sibling tree passes"

    it "a live daemon with an unknown cwd blocks the build"
    let unknown = try { check_daemon_tree $pid ''; '' } catch {|err| $err.msg }
    assert_contains $unknown 'cannot say' 'the guard fails closed'
} finally {
    if (alive $pid) { ^kill -KILL $pid }
    wait_gone $pid
}

it "a dead pid returns no cwd and does not block the build"
assert_eq '' (paseo_daemon_cwd $pid) 'a dead process has no cwd'
check (try { desvio_preflight; true } catch { false }) 'a stale pidfile is harmless'
finish
