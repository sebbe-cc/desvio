#!/usr/bin/env -S nu -n
source lib/harness.nu

def --env setup [] {
    fixture_new
    topic_branch alpha file.txt "alpha-line"
    topic_branch beta  shared.txt "beta-line"
}

it "every contributing branch produces a merge commit"
setup
fixture_config
manifest alpha beta
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_eq "2" (^git -C $env.WORKTREE log --oneline --merges | lines | length) "two branches, two merge commits"
assert_contains $env.OUT "alpha → 1 file" "the file count is reported per branch"

assert_contains $env.OUT "[1/2] alpha → 1 file" "the line says how far along the build is"
assert_contains $env.OUT "[2/2] beta" "and counts to the end of the manifest"

assert_contains $env.OUT "built as" "the summary says what was built"
assert_contains ($env.OUT | parse -r "built as\n(?P<branch>.*)" | get 0.branch) "integration" "and names the branch the assembly is on, not just the display name"

it "a branch already upstream is called out as a dead manifest line"
setup

^git -C $env.REPO push -q origin alpha:main
fixture_config
manifest alpha
run_desvio build

assert_eq 0 $env.STATUS "the build still succeeds"
assert_contains $env.OUT "contributed NOTHING" "it says the branch added nothing"
assert_contains $env.OUT "dead manifest lines: alpha" "and lists it as dead"
assert_contains $env.OUT "drop this manifest line" "the summary says what to do"

assert_contains $env.OUT "alpha: change file.txt" "it names the commit its work landed in"

it "a branch whose work landed upstream rewritten is called out, not counted as 0 files"
setup

^git -C $env.REPO checkout -q main
repo_append file.txt alpha-line
^git -C $env.REPO add -A
^git -C $env.REPO commit -qm "upstream: alpha, squashed"
^git -C $env.REPO push -q origin main
fixture_config
manifest alpha
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_not_contains $env.OUT "0 files" "it never reports the merge as a file count"
assert_contains $env.OUT "no changes: it merged, and not one file differs" "the merge line says the branch brought nothing"
assert_contains $env.OUT "nothing in this branch is missing from the build" "and the summary marks the line rather than showing it as a clean merge"
assert_contains $env.OUT "under different commits" "it names the cause it can see: the content is in, the shas are not"

it "a branch with no commits of its own is not called a dead manifest line"
setup
^git -C $env.REPO branch never-touched main
fixture_config
manifest never-touched
run_desvio build

assert_eq 0 $env.STATUS "the build still succeeds"
assert_contains $env.OUT "no commits of its own" "it says the branch is empty"
assert_contains $env.OUT "branches with no commits at all: never-touched" "and lists it apart from the dead lines"
assert_not_contains $env.OUT "dead manifest lines" "it is NOT a dead line"
assert_not_contains $env.OUT "drop this manifest line" "and must not say to drop it"
assert_contains $env.OUT "uncommitted" "it points at where the work probably is"

it "a branch an earlier manifest line already contains is named against that line"
setup

^git -C $env.REPO branch -f beta alpha
^git -C $env.REPO checkout -q beta
"on-top\n" | save -f $"($env.REPO)/on-top.txt"
^git -C $env.REPO add on-top.txt
^git -C $env.REPO commit -q -m "beta on top of alpha"
^git -C $env.REPO checkout -q main
fixture_config
manifest beta alpha
run_desvio build

assert_eq 0 $env.STATUS "the build still succeeds"
assert_contains $env.OUT "'beta' is merged above it" "it names the branch that has it"
assert_contains $env.OUT "dead manifest lines: alpha" "and that line really is dead"

it "hooks run in order: preflight, install, seed, build, verify"
setup
fixture_config ...[
    'def desvio_preflight [] { "preflight\n" | save -a ($env.DESVIO_STATE | path join order) }'
    'def desvio_install [] { "install\n" | save -a ($env.DESVIO_STATE | path join order) }'
    'def desvio_seed [] { "seed\n" | save -a ($env.DESVIO_STATE | path join order) }'
    'def desvio_build [] { "build\n" | save -a ($env.DESVIO_STATE | path join order) }'
    'def desvio_verify [] { "verify\n" | save -a ($env.DESVIO_STATE | path join order) }'
]
manifest alpha
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_eq "preflight
install
seed
build
verify" (open -r ($env.BUILD | path join state order) | str trim --right) "all five ran, in that order"

it "a preflight that dies stops the build before anything is merged"
setup
fixture_config 'def desvio_preflight [] { die "a daemon is still running" }'
manifest alpha
run_desvio build

assert_contains $env.OUT "a daemon is still running" "the preflight message is shown"
assert_eq "0" (^git -C $env.WORKTREE log --oneline --merges | lines | length) "nothing was merged"

it "a failing gate fails the build"
setup
fixture_config 'def desvio_verify [] { exit 3 }'
manifest alpha
run_desvio build

assert_eq 3 $env.STATUS "the gate's exit status is the build's"
assert_contains $env.OUT "gate: desvio_verify" "it says it ran the gate"
assert_not_contains $env.OUT "is ready" "no green banner over a failed gate"

it "a gate whose first command fails does not pass because its last one succeeded"
setup
fixture_config 'def desvio_verify [] { ^false; ^true }'
manifest alpha
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_not_contains $env.OUT "is ready" "and prints no green banner"

it "a failing desvio_build fails the build and is attributed like a gate failure"
setup
fixture_config 'def desvio_build [] { exit 2 }'
manifest alpha
run_desvio build

assert_eq 2 $env.STATUS "the hook's own exit status is the build's"
assert_contains $env.OUT "the build failed" "the banner names it a build failure, not a gate failure"
assert_contains $env.OUT "desvio_build exited 2" "and names the hook that failed"
assert_not_contains $env.OUT "is ready" "no green banner over a failed build"

it "a failing desvio_install is attributed the same way"
setup
fixture_config 'def desvio_install [] { exit 5 }'
manifest alpha
run_desvio build

assert_eq 5 $env.STATUS "the hook's own exit status is the build's"
assert_contains $env.OUT "install failed" "the banner names install, not the gate"
assert_contains $env.OUT "desvio_install exited 5" "and names the hook that failed"
assert_not_contains $env.OUT "is ready" "no green banner over a failed install"

it "a build whose first command fails does not pass because its last one succeeded"
setup
fixture_config 'def desvio_build [] { ^false; ^true }'
manifest alpha
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_not_contains $env.OUT "is ready" "and prints no green banner"

it "no gate at all is loud but not fatal"
setup
fixture_config
manifest alpha
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "this build was not verified" "it warns"
assert_contains $env.OUT "no gate configured" "and the summary records it"

it "--assemble-only stops before install and gate"
setup
fixture_config ...[
    'def desvio_install [] { "install\n" | save -a ($env.DESVIO_STATE | path join order) }'
    'def desvio_verify [] { "verify\n" | save -a ($env.DESVIO_STATE | path join order) }'
]
manifest alpha
run_desvio build --assemble-only

assert_eq 0 $env.STATUS "it succeeds"
assert_contains $env.OUT "skipping install and gate" "it says what it skipped"
assert_eq "1" (^git -C $env.WORKTREE log --oneline --merges | lines | length) "but the merge did happen"
assert_eq "0" (if ($env.BUILD | path join state order | path exists) { 1 } else { 0 }) "no hook ran"

it "--keep-going abandons one branch, keeps the rest, exits non-zero"
def --env setup_conflict_plus_harmless [] {
    fixture_new
    topic_branch conflicting file.txt "topic-line"
    topic_branch harmless shared.txt "harmless-line"
    upstream_commit file.txt "upstream-line" "base: third"
}
setup_conflict_plus_harmless

fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' 'def desvio_resolve_conflict [topic subject] { die "resolver failed" }'
manifest conflicting harmless
run_desvio build --keep-going

assert_contains $env.OUT "abandoning this branch" "it abandons the conflicting branch"
assert_contains $env.OUT "left out of this build: conflicting" "and says which"
assert_contains $env.OUT "harmless" "the other branch still merged"
assert_eq "1" (^git -C $env.WORKTREE log --oneline --merges | lines | length) "only the harmless branch is in the result"
check ($env.STATUS != 0) "exit status is non-zero"

it "--keep-going applies to --no-resolve too"
setup_conflict_plus_harmless
fixture_config
manifest conflicting harmless
run_desvio build --keep-going --no-resolve

assert_contains $env.OUT "abandoning this branch" "the conflicting branch is abandoned"
assert_contains $env.OUT "left out of this build: conflicting" "and named in the summary"
assert_contains $env.OUT "harmless" "the other branch still merged"
check ($env.STATUS != 0) "exit status is non-zero"

it "--no-resolve alone still stops at the first conflict"
setup_conflict_plus_harmless
fixture_config
manifest conflicting harmless
run_desvio build --no-resolve

assert_contains $env.OUT "auto-resolution is off" "it dies at the first conflict"
assert_not_contains $env.OUT "abandoning this branch" "nothing is abandoned"

finish
