#!/usr/bin/env -S nu -n
source lib/harness.nu

fixture_new
fixture_config
let script = $env.BUILD | path join "task with spaces.nu"
'def --wrapped main [...args: string] {
    print $"cwd=($env.PWD)"
    print $"args=($args | to json -r)"
    ^env | lines | where {|line| $line =~ "^DESVIO_"} | sort | str join (char nl)
}' | save $script
$env.TEST_TASKS = {
    inspect: [$nu.current-exe -n $script]
    fail: [$nu.current-exe -n -c "exit 42"]
} | to json -r

it "tasks need an assembled worktree"
assert_dies_with 'nix run .#desvio-build' inspect
mkdir $env.WORKTREE

it "a declared task receives the build environment"
run_desvio inspect
assert_eq 0 $env.STATUS "the task ran"
assert_contains $env.OUT $"DESVIO_WORKTREE=($env.BUILD | path expand)/build-tree" "worktree is absolute and resolved"
assert_contains $env.OUT $"DESVIO_REPO=($env.REPO)" "repo is exported"
assert_contains $env.OUT $"DESVIO_STATE=($env.BUILD)/state" "state is exported"
assert_contains $env.OUT $"DESVIO_MANIFEST=($env.BUILD)/manifest.txt" "manifest is exported"
assert_contains $env.OUT $"DESVIO_ROOT=($env.BUILD)" "the launch directory is exported"
assert_contains $env.OUT "DESVIO_BRANCH=integration" "branch is exported"
assert_contains $env.OUT "DESVIO_BASE=origin/main" "the resolved base is exported"
assert_contains $env.OUT $"cwd=($env.WORKTREE)" "the task starts in the worktree"

it "arguments pass through untouched, including spaces, empty strings, and globs"
run_desvio inspect --flag "two words" "" "*" "--help"
assert_contains $env.OUT 'args=["--flag","two words","","*","--help"]' "the task got the exact argument list"

it "the task owns the exit status"
run_desvio fail
assert_eq 42 $env.STATUS "42 out means 42 back"

finish
