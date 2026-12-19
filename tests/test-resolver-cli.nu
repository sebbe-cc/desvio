#!/usr/bin/env -S nu -n
source lib/harness.nu

def --env setup_conflict [] {
    fixture_new
    topic_branch conflicting file.txt "topic-line"
    upstream_commit file.txt "upstream-line" "base: third"
}

it "the resolver is invoked with the sandbox flags README promises"
setup_conflict
fake_claude resolve
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest conflicting
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "auto-resolved" "the conflict went through the resolver"

assert_argv "--disallowed-tools" Bash "Bash is denied"
assert_argv Bash Task "Task is denied (it could spawn a shell)"
assert_argv Task WebFetch "WebFetch is denied"
assert_argv WebFetch WebSearch "WebSearch is denied"
assert_argv "--allowed-tools" Read "Read is allowed"
assert_argv "--permission-mode" acceptEdits "it runs in acceptEdits mode"

it "--no-resolve wins even when the config enables the resolver"
setup_conflict
fake_claude resolve
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest conflicting
assert_dies_with 'auto-resolution is off' build --no-resolve
check ((open -r $env.CALL_LOG | is-empty)) "the resolver never ran"

it "the configured model and effort reach the binary"
setup_conflict
fake_claude resolve
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' '$env.DESVIO_RESOLVER_MODEL = "sonnet"' '$env.DESVIO_RESOLVER_EFFORT = "low"'
manifest conflicting
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_argv "--model" sonnet "the configured model is passed"
assert_argv "--effort" low "the configured effort is passed"

it "a resolver that says RESOLVED but leaves markers does not pass"
setup_conflict
fake_claude giveup
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest conflicting
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "conflict markers still present" "it says the markers survived"
assert_not_contains $env.OUT "auto-resolved" "and does not claim a resolution"

it "the transcript is written where the error message says it is"
setup_conflict
fake_claude resolve
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest conflicting
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
check ($"($env.BUILD)/state/resolve-conflicting.log" | path exists) "the transcript exists"

it "a branch with a slash still gets a transcript"
fixture_new
topic_branch feature/nested file.txt "topic-line"
upstream_commit file.txt "upstream-line" "base: third"
fake_claude resolve
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest feature/nested
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
check ($"($env.BUILD)/state/resolve-feature-nested.log" | path exists) "the transcript path is flattened, not nested"

it "the prompt tells the resolver a conflict is often half of one change"
setup_conflict
fake_claude resolve
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest conflicting
run_desvio build

assert_contains (open -r $env.ARGV_LOG | str trim --right) "HALF OF ONE CHANGE" "the prompt names the split-change class"
assert_contains (open -r $env.ARGV_LOG | str trim --right) "END TO END" "and asks for the whole file to be read"
assert_contains (open -r $env.ARGV_LOG | str trim --right) "RESOLVED-SUSPECT" "and offers the third verdict"

it "a RESOLVED-SUSPECT verdict reaches the summary"
setup_conflict
fake_claude suspect
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest conflicting
run_desvio build

assert_eq 0 $env.STATUS "the build still succeeds — a suspicion is not a veto"
assert_contains $env.OUT "the resolver was not sure" "it is reported while merging"
assert_contains $env.OUT "calls a helper upstream deleted" "with the reason the agent gave"
assert_contains $env.OUT "the resolver was NOT sure" "and the summary marks the branch"

finish
