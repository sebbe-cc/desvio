#!/usr/bin/env -S nu -n
source lib/harness.nu

def --env setup_two_conflicts [] {
    fixture_new
    ^git -C $env.REPO checkout -q -B conflicting origin/main
    repo_append file.txt topic-a
    repo_append shared.txt topic-b
    ^git -C $env.REPO add -A
    ^git -C $env.REPO commit -qm "conflicting: change both files"
    ^git -C $env.REPO checkout -q main
    upstream_commit file.txt "upstream-a" "base: third"
    upstream_commit shared.txt "upstream-b" "base: fourth"
}

it "a resolver that leaves markers in one file commits nothing"
setup_two_conflicts

fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' 'def desvio_resolve_conflict [topic subject] { "resolved" | save -f ($env.DESVIO_WORKTREE | path join file.txt) }'
manifest conflicting
run_desvio build

assert_contains $env.OUT "conflict markers survived into the staged tree" "the lie is caught"
assert_contains $env.OUT "shared.txt" "it names the file that still has markers"
assert_contains $env.OUT "Nothing was committed" "it says nothing was committed"

assert_eq (^git -C $env.REPO rev-parse origin/main) (^git -C $env.REPO rev-parse refs/heads/integration) "the integration branch did not advance past the base"

it "a clean resolve is not mistaken for a failure"
setup_two_conflicts
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' (resolver_keep_both)
manifest conflicting
run_desvio build

assert_eq 0 $env.STATUS "a fully resolved merge succeeds"
assert_not_contains $env.OUT "markers survived" "no false positive from grep exiting 1"
assert_contains $env.OUT "auto-resolved" "and it is reported as auto-resolved"

it "a resolver that deletes the conflicted file does not crash the check"
setup_two_conflicts
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' 'def desvio_resolve_conflict [topic subject] {
    for f in (gitw diff --name-only --diff-filter=U -z | nul_paths) {
        rm ($env.DESVIO_WORKTREE | path join $f)
    }
}'
manifest conflicting
run_desvio build

assert_eq 0 $env.STATUS "deleting both sides is a valid resolution"
assert_not_contains $env.OUT "markers survived" "no marker check crash on a missing file"

it "--no-resolve stops at the conflict and leaves it in place"
setup_two_conflicts
fixture_config
manifest conflicting
run_desvio build --no-resolve

assert_contains $env.OUT "auto-resolution is off" "it says why it stopped"
assert_contains $env.OUT "The conflict is LEFT IN PLACE" "and that the tree is yours to fix"
assert_contains (^git -C $env.WORKTREE ls-files -u) "file.txt" "the unmerged entries are still there"

finish
