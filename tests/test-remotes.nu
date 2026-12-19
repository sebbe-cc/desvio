#!/usr/bin/env -S nu -n
source lib/harness.nu

def --env setup [] {
    fixture_new
    fixture_config
}

it "a branch on another remote is fetched and merged"
setup
fork_remote fork
fork_branch fork feature-x file.txt "fork-line"
manifest fork/feature-x
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "fetching fork" "the fork was fetched, not just origin"
check (tree_has file.txt "fork-line") "the fork's commit is in the tree"

it "each build re-fetches the remote, so new commits land"
setup
fork_remote fork
fork_branch fork feature-x file.txt "fork-one"
manifest fork/feature-x
run_desvio build
assert_eq 0 $env.STATUS "the first build succeeds"

fork_branch fork feature-x file.txt "fork-two"
run_desvio build
assert_eq 0 $env.STATUS "the second build succeeds"
check (tree_has file.txt "fork-two") "the commit pushed after the first build is there"

it "a local branch shadows the remote ref of the same name"
setup
fork_remote fork
fork_branch fork feature-x file.txt "from-the-remote"
topic_branch fork/feature-x file.txt "from-the-local-branch"
manifest fork/feature-x
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
check (tree_has file.txt "from-the-local-branch") "the local branch won"
check (not (tree_has file.txt "from-the-remote")) "and the remote ref was not merged"

it "a remote does not hijack a local branch that starts with its name"
setup
fork_remote feature
topic_branch feature/nested file.txt "local-nested"
manifest feature/nested
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
check (tree_has file.txt "local-nested") "the local branch was merged"

it "the longest matching remote name wins"
setup
fork_remote team
fork_remote team/alice
fork_branch team/alice topic file.txt "alice-line"
manifest team/alice/topic
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "fetching team/alice" "the longer remote was fetched"
check (tree_has file.txt "alice-line") "its branch was merged"

it "a name that resolves to nothing names both readings"
setup
manifest nosuch/feature-x
run_desvio build

assert_eq 1 $env.STATUS "the build fails"
assert_contains $env.OUT "nosuch/feature-x" "it names the line"
assert_contains $env.OUT "a local branch" "it offers the local-branch reading"
assert_contains $env.OUT "remote add nosuch" "and the remote reading"
assert_not_contains $env.OUT "is ready" "no success banner"

it "a branch on the configured remote resolves too"
setup
topic_branch feature-x file.txt "pushed-line"
^git -C $env.REPO push -q origin feature-x
^git -C $env.REPO branch -q -D feature-x
manifest origin/feature-x
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
check (tree_has file.txt "pushed-line") "the origin ref was merged"

it "local and remote lines merge in manifest order"
setup
fork_remote fork

fork_branch fork remote-topic shared.txt "remote-line"
topic_branch local-topic file.txt "local-line"
manifest local-topic fork/remote-topic
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"

assert_contains (^git -C $env.WORKTREE log --oneline --merges | lines | first) "fork/remote-topic" "the remote line was merged second"

it "a branch deleted on the fork stops the next build"
setup
fork_remote fork
fork_branch fork feature-x file.txt "fork-line"
manifest fork/feature-x
run_desvio build
assert_eq 0 $env.STATUS "the first build succeeds"

fork_delete_branch fork feature-x
run_desvio build
assert_eq 1 $env.STATUS "the second build fails"
assert_contains $env.OUT "fork/feature-x" "it names the branch that went away"

it "a remote line that contributes nothing is marked, not merged"
setup
fork_remote fork
^git -C $"($env.TEST_TMP)/fork-work" push -q origin origin/main:refs/heads/nothing
manifest fork/nothing
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "already upstream" "it says the line is dead"

it "a pull-request ref resolves and merges"
setup
fork_remote fork
fork_pr_ref fork 3206 file.txt "pr-line"
manifest fork/pull/3206/head
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
check (tree_has file.txt "pr-line") "the PR ref was merged"

it "a remote with a restricted refspec still resolves"
setup
fork_remote fork
fork_branch fork feature-x file.txt "restricted-line"
^git -C $env.REPO config remote.fork.fetch "+refs/heads/main:refs/remotes/fork/main"
manifest fork/feature-x
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
check (tree_has file.txt "restricted-line") "the branch was fetched explicitly"

it "an unreachable fork warns and builds on, and the summary says it is stale"
setup
fork_remote fork
fork_branch fork feature-x file.txt "fork-line"
manifest fork/feature-x
run_desvio build
assert_eq 0 $env.STATUS "the first build succeeds"

break_remote fork
run_desvio build
assert_eq 0 $env.STATUS "the build still succeeds with the fork gone"
assert_contains $env.OUT "cannot fetch 'fork'" "it says which remote it could not reach"
assert_contains $env.OUT "STALE" "and the summary marks the branch stale"
check (tree_has file.txt "fork-line") "the last-fetched commit was still merged"

it "an unreachable origin still stops the build"
setup
topic_branch alpha file.txt "alpha-line"
manifest alpha
break_remote origin
run_desvio build

assert_eq 1 $env.STATUS "the build fails"
assert_contains $env.OUT "cannot fetch 'origin'" "it names origin"
assert_not_contains $env.OUT "is ready" "no success banner"

it "a locally-shadowed line is not marked stale when its remote fails"
setup
fork_remote fork
fork_branch fork feature-x file.txt "from-the-remote"
topic_branch fork/feature-x file.txt "from-the-local-branch"
manifest fork/feature-x
run_desvio build
assert_eq 0 $env.STATUS "the first build succeeds"

break_remote fork
run_desvio build
assert_eq 0 $env.STATUS "the second build succeeds"
assert_not_contains $env.OUT "STALE" "the local branch is not reported as stale"

finish
