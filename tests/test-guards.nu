#!/usr/bin/env -S nu -n
source lib/harness.nu

def --env setup [] {
    fixture_new
    topic_branch alpha file.txt "alpha-line"
    fixture_config
    manifest alpha
    run_desvio build
}

it "a merge left half-finished stops the next build"
setup

^git -C $env.REPO checkout -q -B wip origin/main
repo_append file.txt "wip-line"
^git -C $env.REPO add -A
^git -C $env.REPO commit -qm "wip: conflicting change"
upstream_commit file.txt "upstream-line" "base: third"
run_desvio build --no-resolve

run_desvio build
assert_contains $env.OUT "a merge is in progress" "the next build refuses"
assert_contains $env.OUT "git add -A
    git commit --no-edit" "and says how to finish it"

it "local changes in the build tree are discarded with a warning"
setup
"hand-edited\n" | save -f $"($env.WORKTREE)/file.txt"
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "discarding them" "it warns that it threw the edit away"
assert_not_contains (open -r $"($env.WORKTREE)/file.txt" | str trim --right) "hand-edited" "the edit is gone"

it "an untracked file is cleaned by default"
setup
touch $"($env.WORKTREE)/stray.txt"
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
check (not ($"($env.WORKTREE)/stray.txt" | path exists)) "the stray file is cleaned"

it "DESVIO_CLEAN_KEEP preserves what it names"
fixture_new
topic_branch alpha file.txt "alpha-line"
fixture_config '$env.DESVIO_CLEAN_KEEP = "-e node_modules -e dist"'
manifest alpha
run_desvio build

mkdir $"($env.WORKTREE)/node_modules/pkg" $"($env.WORKTREE)/dist"
touch $"($env.WORKTREE)/node_modules/pkg/index.js" $"($env.WORKTREE)/dist/out.js"
touch $"($env.WORKTREE)/stray.txt"
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
check ($"($env.WORKTREE)/node_modules/pkg/index.js" | path exists) "node_modules survived the clean"
check ($"($env.WORKTREE)/dist/out.js" | path exists) "dist survived the clean"
check (not ($"($env.WORKTREE)/stray.txt" | path exists)) "but an unlisted stray file is still cleaned"

it "a DESVIO_WORKTREE pointing at the checkout itself is refused"
fixture_new
topic_branch alpha file.txt "alpha-line"
fixture_config
manifest alpha
('$env.DESVIO_WORKTREE = ' + ($env.REPO | to nuon)) | save -a $env.DESVIO_CONFIG
repo_append file.txt "precious-uncommitted-work"

run_desvio build
assert_contains $env.OUT "points at the upstream checkout itself" "it refuses"
assert_contains (open -r $"($env.REPO)/file.txt" | str trim --right) "precious-uncommitted-work" "and the uncommitted work in it is untouched"

it "a worktree on someone else's branch is refused, not adopted"
fixture_new
topic_branch alpha file.txt "alpha-line"
fixture_config
manifest alpha
^git -C $env.REPO worktree add -q -b other $"($env.TEST_TMP)/other" origin/main
('$env.DESVIO_WORKTREE = ' + ($"($env.TEST_TMP)/other" | to nuon)) | save -a $env.DESVIO_CONFIG
"work-in-progress\n" | save -f $"($env.TEST_TMP)/other/file.txt"

run_desvio build
assert_contains $env.OUT "is on 'other'" "it names the branch it found"
assert_contains $env.OUT "worktree remove" "and says how to get rid of it if it is stale"
assert_contains (open -r $"($env.TEST_TMP)/other/file.txt" | str trim --right) "work-in-progress" "the other worktree's changes survive"

it "a second build refuses while another holds the lock"
setup
mkdir $"($env.BUILD)/state/build.lock"
$nu.pid | into string | save -f $"($env.BUILD)/state/build.lock/pid"

run_desvio build
assert_contains $env.OUT "another desvio build is already running" "it refuses"
assert_contains $env.OUT ($nu.pid | into string) "and names the pid holding it"
check ($"($env.BUILD)/state/build.lock" | path exists) "the refused build leaves the lock alone"

it "a lock left by a dead process is reclaimed"
setup
let stale = (^$nu.current-exe -n -c 'print $nu.pid')
mkdir $"($env.BUILD)/state/build.lock"
$stale | save -f $"($env.BUILD)/state/build.lock/pid"

run_desvio build
assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "stale build lock" "it says it reclaimed one"

it "the lock is released when the build finishes"
setup
run_desvio build
assert_eq 0 $env.STATUS "the build succeeds"
check (not ($"($env.BUILD)/state/build.lock" | path exists)) "the lock is gone afterwards"

it "the lock is released even when the build dies"
fixture_new
fixture_config
manifest
run_desvio build nosuchref

check ($env.STATUS != 0) "the build fails"
check (not ($"($env.BUILD)/state/build.lock" | path exists)) "the lock is gone afterwards"

it "a config pointing at a non-checkout is rejected"
fixture_new
fixture_config
manifest
'$env.DESVIO_REPO = "../not-a-repo"' | save -a $env.DESVIO_CONFIG
mkdir $"($env.TEST_TMP)/not-a-repo"
assert_dies_with "not a git checkout" build

it "a build directory reached through a symlink can be rebuilt"
fixture_new
fixture_config
manifest
ln -s $env.BUILD $"($env.TEST_TMP)/link"

run_desvio --config $"($env.TEST_TMP)/link/desvio.conf" build
assert_eq 0 $env.STATUS "the first build works"
run_desvio --config $"($env.TEST_TMP)/link/desvio.conf" build
assert_eq 0 $env.STATUS "and so does the second"
assert_contains $env.OUT ($env.BUILD | path expand | path join build-tree) "the worktree is named by its resolved path"

it "no config at all explains where it looked"
fixture_new
$env.BUILD = $"($env.TEST_TMP)/empty"
mkdir $env.BUILD
hide-env -i DESVIO_CONFIG
cd $env.BUILD
assert_dies_with "no desvio.conf found" build
run_desvio build
assert_contains $env.OUT "desvio init" "and suggests init"

finish
