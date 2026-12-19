#!/usr/bin/env -S nu -n
source lib/harness.nu

let suspicious = resolver_keep_both '$env.RESOLVER_SUSPECT = "file.txt references a helper that upstream deleted"'

def --env setup [] {
    fixture_new
    topic_branch conflicting file.txt "topic-line"
    upstream_commit file.txt "upstream-line" "base: third"
}

it "a flagged resolution still builds, but says so in the summary"
setup
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' $suspicious
manifest conflicting
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds — a suspicion is not a veto"
assert_contains $env.OUT "the resolver was not sure" "it says so while merging"
assert_contains $env.OUT "references a helper that upstream deleted" "and what it was not sure about"
assert_contains $env.OUT "the resolver was NOT sure" "the summary marks the branch"
assert_contains $env.OUT "resolve-conflicting.log" "and points at the transcript"

it "DESVIO_SUSPECT=fail stops the build at the merge"
setup
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' '$env.DESVIO_SUSPECT = "fail"' $suspicious
manifest conflicting
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT 'DESVIO_SUSPECT=fail' "it says which knob did that"
assert_contains $env.OUT "references a helper that upstream deleted" "and repeats the reason"

it "the flag does not leak onto a later branch"
setup
topic_branch second shared.txt "second-line"

let one_only = resolver_keep_both 'if $topic == "conflicting" { $env.RESOLVER_SUSPECT = "only this one" }'
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' $one_only
manifest conflicting second
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"

assert_eq "1" ($env.OUT | lines | where {|line| "NOT sure" in $line } | length) "exactly one branch is marked"

it "a resolver that flags nothing leaves the summary alone"
setup
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' (resolver_keep_both)
manifest conflicting
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "conflict auto-resolved" "the branch is marked resolved"
assert_not_contains $env.OUT "NOT sure" "and carries no warning"

it "a gate failure repeats what the resolver flagged"
setup
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' $suspicious 'def desvio_verify [] { exit 1 }'
manifest conflicting
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "The resolver already flagged" "the gate failure names it"
assert_contains $env.OUT "a lead and not a verdict" "and does not overclaim"

finish
