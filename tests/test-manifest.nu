#!/usr/bin/env -S nu -n
source lib/harness.nu

def --env setup [] {
    fixture_new
    topic_branch alpha file.txt "alpha-line"
    topic_branch beta  shared.txt "beta-line"
    fixture_config
}

it "comments, blank lines and stray whitespace are ignored"
setup
"# a whole-line comment\n\n  alpha  \n\n#beta is commented out\n" | save -f $"($env.BUILD)/manifest.txt"
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "alpha" "the real branch was merged"
assert_not_contains $env.OUT "a whole-line comment" "the comment is not read as a branch"
assert_eq "1" (^git -C $env.WORKTREE log --oneline --merges | lines | length) "exactly one branch was merged"

it "an inline note is captured and printed in the summary"
setup
manifest "alpha  # rejected upstream, keeping it anyway"
run_desvio build

assert_contains $env.OUT "rejected upstream, keeping it anyway" "the note reaches the summary"

it "a branch that does not exist stops the build before anything is written"
setup
manifest ghost alpha
run_desvio build

assert_eq 1 $env.STATUS "the build fails"
assert_contains $env.OUT "does not exist" "it says the branch is not there"
assert_contains $env.OUT "ghost" "and names it"
assert_not_contains $env.OUT "is ready" "no success banner over a partial build"

it "every missing branch is named in a single message"
setup
manifest ghost phantom alpha
run_desvio build

assert_eq 1 $env.STATUS "the build fails"
assert_contains $env.OUT "ghost" "the first missing branch is named"
assert_contains $env.OUT "phantom" "and so is the second"

it "the last line is read even without a trailing newline"
setup
"alpha" | save -f $"($env.BUILD)/manifest.txt"
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "alpha" "the unterminated last line is still parsed"
assert_eq "1" (^git -C $env.WORKTREE log --oneline --merges | lines | length) "and it was actually merged"

it "an empty manifest is a legitimate build, not an error"
setup
manifest
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "manifest lists no branches" "it says what it is doing"
assert_contains $env.OUT "no branches in the manifest" "the summary says so too"
assert_eq "0" (^git -C $env.WORKTREE log --oneline --merges | lines | length) "nothing was merged"

it "order is respected"
setup
manifest beta alpha
run_desvio build

assert_contains (^git -C $env.WORKTREE log --oneline --merges | lines | first) "alpha" "the second manifest line was merged second"

it "a missing manifest file is an error, not an empty build"
setup
rm -f $"($env.BUILD)/manifest.txt"
assert_dies_with "no manifest at" build

finish
