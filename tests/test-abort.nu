#!/usr/bin/env -S nu -n
source lib/harness.nu

def --env conflicted [] {
    fixture_new
    topic_branch alpha file.txt "alpha-line"
    fixture_config
    manifest alpha
    run_desvio build
    ^git -C $env.REPO checkout -q -B wip origin/main
    repo_append file.txt "wip-line"
    ^git -C $env.REPO add -A
    ^git -C $env.REPO commit -qm "wip: conflicting change"
    upstream_commit file.txt "upstream-line" "base: third"
    manifest wip
    run_desvio build --no-resolve
}

it "abort clears a half-finished merge, and the next build runs"
conflicted
assert_contains $env.OUT "conflict merging 'wip'" "the fixture really is stuck"

run_desvio abort
assert_eq 0 $env.STATUS "abort succeeds"
assert_contains $env.OUT "aborted the merge of wip" "it names the branch, not a sha"

check (not (^git -C $env.WORKTREE ls-files -u | is-not-empty)) "no conflicted entries are left"

topic_branch beta shared.txt "beta-line"
manifest beta
run_desvio build
assert_eq 0 $env.STATUS "and a build with the branch dropped goes through"
assert_not_contains $env.OUT "a merge is in progress" "the guard has nothing to complain about"

it "the conflict that stops a build points at abort"
conflicted
assert_contains $env.OUT "desvio abort" "conflict_death offers it"

run_desvio build
assert_contains $env.OUT "desvio abort" "and so does the guard on the next build"

it "abort with nothing in progress is a no-op, not an error"
fixture_new
topic_branch alpha file.txt "alpha-line"
fixture_config
manifest alpha
run_desvio build

run_desvio abort
assert_eq 0 $env.STATUS "it exits 0"
assert_contains $env.OUT "no merge in progress" "and says why there was nothing to do"

it "abort before the first build says there is no tree yet"
fixture_new
topic_branch alpha file.txt "alpha-line"
fixture_config
manifest alpha

run_desvio abort
assert_eq 0 $env.STATUS "it exits 0"
assert_contains $env.OUT "nothing to abort" "and does not pretend a tree exists"

it "abort refuses a DESVIO_WORKTREE pointing at the upstream checkout"
fixture_new
topic_branch alpha file.txt "alpha-line"
fixture_config
manifest alpha
run_desvio build
('$env.DESVIO_WORKTREE = ' + ($env.REPO | to nuon)) | save -a $env.DESVIO_CONFIG

assert_dies_with "points at the upstream checkout itself" abort

it "abort clears conflicted entries left behind with no MERGE_HEAD"
conflicted
rm (^git -C $env.WORKTREE rev-parse --path-format=absolute --git-path MERGE_HEAD)

run_desvio abort
assert_eq 0 $env.STATUS "abort succeeds"
assert_contains $env.OUT "the index had conflicts left in it" "it says what it found"
check (not (^git -C $env.WORKTREE ls-files -u | is-not-empty)) "the index is clean again"

it "abort takes no arguments"
fixture_new
topic_branch alpha file.txt "alpha-line"
fixture_config
manifest alpha

assert_dies_with "abort takes no arguments" abort wip

finish
