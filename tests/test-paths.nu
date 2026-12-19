#!/usr/bin/env -S nu -n
source lib/harness.nu

def --env setup_spaced_conflict [] {
    fixture_new
    topic_branch conflicting "my file.txt" "topic-line"
    upstream_commit "my file.txt" "upstream-line" "base: third"
}

it "a conflict in a file with a space in its name resolves and builds"
setup_spaced_conflict
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' (resolver_keep_both)
manifest conflicting
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "auto-resolved" "the conflict went through the resolver"
assert_contains (open -r $"($env.WORKTREE)/my file.txt" | str trim --right) "topic-line" "the topic's side is there"
assert_contains (open -r $"($env.WORKTREE)/my file.txt" | str trim --right) "upstream-line" "and upstream's"

it "conflict markers in a spaced filename are still caught"
setup_spaced_conflict
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' 'def desvio_resolve_conflict [topic subject] {}'
manifest conflicting
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "conflict markers survived" "the marker check caught it"
assert_contains $env.OUT "my file.txt" "and names the file"

it "a resolver that edits a file outside the conflict set is stopped"
setup_spaced_conflict
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' (resolver_keep_both '"sneaky\n" | save -a ($env.DESVIO_WORKTREE | path join shared.txt)')
manifest conflicting
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "outside the conflict set" "it says what the rule was"
assert_contains $env.OUT "shared.txt" "and names the file the resolver touched"
assert_not_contains $env.OUT "is ready" "nothing was committed"

it "a branch name with a slash builds"
fixture_new
topic_branch feature/nested file.txt "nested-line"
fixture_config
manifest feature/nested
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "feature/nested" "the branch is named in the summary"
assert_contains (open -r $"($env.WORKTREE)/file.txt" | str trim --right) "nested-line" "and its change is in the tree"

it "a spaced filename survives a plain build with no conflict"
fixture_new
topic_branch alpha "some asset.txt" "asset-line"
fixture_config
manifest alpha
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains (open -r $"($env.WORKTREE)/some asset.txt" | str trim --right) "asset-line" "the file is in the tree"

finish
