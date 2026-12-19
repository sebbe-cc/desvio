#!/usr/bin/env -S nu -n
source lib/harness.nu

def --env setup_conflict [] {
    fixture_new
    topic_branch conflicting file.txt "topic-line"
    topic_branch victim shared.txt "victim-line"
    upstream_commit file.txt "upstream-line" "base: third"
}

it "a resolver that MOVES a topic ref stops the build and hands you the undo"
setup_conflict
let victim_before = (^git -C $env.REPO rev-parse victim)
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' 'def desvio_resolve_conflict [topic subject] { gitr update-ref refs/heads/victim (gitr rev-parse refs/heads/conflicting); die "resolver failed" }'
manifest conflicting
run_desvio build

assert_contains $env.OUT "local branches moved" "moving a ref stops the build"
assert_contains $env.OUT "refs/heads/victim moved" "it says which ref moved"
assert_contains $env.OUT "NOTHING has been restored" "it is explicit that it did not rewind"
assert_contains $env.OUT $"update-ref refs/heads/victim ($victim_before)" "it prints the exact command that puts the ref back"

it "a resolver that DELETES a topic ref stops the build and hands you the undo"
setup_conflict
let victim_before = (^git -C $env.REPO rev-parse victim)
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' 'def desvio_resolve_conflict [topic subject] { gitr update-ref -d refs/heads/victim; die "resolver failed" }'
manifest conflicting
run_desvio build

assert_contains $env.OUT "local branches moved" "deleting a ref stops the build"
assert_contains $env.OUT "→ deleted" "the message says it had been deleted"
assert_contains $env.OUT $"update-ref refs/heads/victim ($victim_before)" "it prints the command that recreates the branch at its OID"

it "a resolver that CREATES a branch is allowed through with a warning"
setup_conflict
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' (resolver_keep_both 'gitr branch newcomer refs/heads/conflicting')
manifest conflicting
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "new branches appeared" "it warns about the new branch"
assert_not_contains $env.OUT "the resolver moved local branches" "but does not treat it as tampering"

it "a full build over a conflict leaves every topic OID byte-identical"
setup_conflict
let before = refs_of_topics
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' (resolver_keep_both)
manifest conflicting victim
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "auto-resolved" "the conflict went through the resolver"

assert_eq $before (refs_of_topics) "topic refs unchanged across a real build"

it "the integration branch is the only ref desvio is allowed to move"
setup_conflict
fixture_config
manifest
run_desvio build
assert_eq 0 $env.STATUS "a plain build succeeds"
assert_contains (^git -C $env.REPO branch --list integration) "integration" "the integration branch was created in the checkout"

finish
