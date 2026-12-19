#!/usr/bin/env -S nu -n
source lib/harness.nu

it "the remote's own HEAD is used when it is set"
fixture_new
fixture_config
manifest
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "origin/main" "it built on the remote's HEAD"

it "with no remote HEAD, the fallback finds an existing branch"
fixture_new

^git -C $env.REPO symbolic-ref -d refs/remotes/origin/HEAD
fixture_config
manifest
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds without a remote HEAD"
assert_contains $env.OUT "origin/main" "the fallback resolved to origin/main"

it "when nothing resolves, it says how to fix the remote"
fixture_new

^git -C $env.REPO symbolic-ref -d refs/remotes/origin/HEAD
^git -C $env.REPO update-ref -d refs/remotes/origin/main
fixture_config
manifest
run_desvio build

assert_contains $env.OUT "cannot work out the default branch" "it refuses to guess"
assert_contains $env.OUT "remote set-head" "and gives the command that fixes it"

it "an explicit base can be a tag, a ~N ref, or a hash"
fixture_new
upstream_commit file.txt "third" "base: third"
^git -C $env.REPO fetch -q origin
^git -C $env.REPO tag v1 origin/main~1
fixture_config
manifest

run_desvio build v1
assert_eq 0 $env.STATUS "a tag works"
assert_contains $env.OUT "v1" "the summary names the tag"

run_desvio build origin/main~1
assert_eq 0 $env.STATUS "a ~N ref works"

let hash = (^git -C $env.REPO rev-parse origin/main~1)
run_desvio build $hash
assert_eq 0 $env.STATUS "a raw hash works"

it "a pinned base reports how far behind it is"
fixture_new
upstream_commit file.txt "third"  "base: third"
upstream_commit file.txt "fourth" "base: fourth"
^git -C $env.REPO fetch -q origin
fixture_config
manifest
run_desvio build origin/main~2

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "pinned" "it flags the pin"
assert_contains $env.OUT "2 commits" "and says how many commits it is missing"

it "an unresolvable base is an error with the fetch hint"
fixture_new
fixture_config
manifest
run_desvio build v99.99.99

assert_contains $env.OUT "cannot resolve" "it refuses"
assert_contains $env.OUT "fetch" "and suggests fetching for a new tag"

it "two bases at once is an error"
fixture_new
fixture_config
manifest
assert_dies_with "more than one base given" build main origin/main

finish
