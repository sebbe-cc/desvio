#!/usr/bin/env -S nu -n
source lib/harness.nu

let resolver = 'def desvio_resolve_conflict [topic subject] {
    let calls = $env.DESVIO_STATE | path join calls
    "x\n" | save -a $calls
    let n = open -r $calls | lines | length
    for f in (gitw diff --name-only --diff-filter=U -z | nul_paths) {
        $"resolution-($n)\n" | save -f ($env.DESVIO_WORKTREE | path join $f)
    }
}'

def --env setup [] {
    fixture_new
    topic_branch conflicting file.txt "topic-line"
    upstream_commit file.txt "upstream-line" "base: third"
    fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' $resolver
    manifest conflicting
}

def calls [] { open -r ($env.BUILD | path join state calls) | lines | length }
def tree_content [] { open -r ($env.WORKTREE | path join file.txt) | str trim }

it "a recorded resolution replays on every later build"
setup
run_desvio build
assert_eq 0 $env.STATUS "the first build succeeds"
assert_contains $env.OUT "conflict auto-resolved" "the first build calls the resolver"
assert_eq "1" (calls) "the resolver ran once"

run_desvio build
assert_eq 0 $env.STATUS "the second build succeeds"
assert_contains $env.OUT "replayed from rerere" "the second build replays it"
assert_eq "1" (calls) "and never calls the resolver again"
assert_eq "resolution-1" (tree_content) "the recorded resolution is what lands"

it "--forget resolves from scratch instead of replaying"
run_desvio build --forget conflicting
assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "ignoring any recorded resolution" "it says it is ignoring the cache"
assert_contains $env.OUT "forgot the recorded resolution" "and that it forgot it"
assert_not_contains $env.OUT "replayed from rerere" "nothing was replayed"
assert_eq "2" (calls) "the resolver ran a second time"
assert_eq "resolution-2" (tree_content) "and its answer is what lands"

it "the replacement is recorded, so the next plain build replays the new one"
run_desvio build
assert_eq 0 $env.STATUS "the next build succeeds"
assert_contains $env.OUT "replayed from rerere" "it replays from rerere again"
assert_eq "2" (calls) "without calling the resolver"
assert_eq "resolution-2" (tree_content) "and replays the REPLACEMENT, not the original"

it "--forget names one branch, not all of them"
setup
topic_branch other shared.txt "other-line"
manifest conflicting other
run_desvio build
assert_eq 0 $env.STATUS "the first build succeeds"

run_desvio build --forget other
assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "replayed from rerere" "the branch not named still replays"
assert_eq "1" (calls) "and the resolver is not called for it"

it "--forget on a branch with no recorded resolution is harmless"
setup
manifest conflicting
run_desvio build --forget conflicting
assert_eq 0 $env.STATUS "the build succeeds"
assert_eq "1" (calls) "the resolver ran, as it would have anyway"

it "--forget without a branch name is refused"
setup
assert_dies_with "--forget needs a branch name" build --forget

it "--forget re-decides a delete/modify conflict too"
fixture_new
topic_branch editor file.txt "editor-line"
topic_branch_delete remover file.txt

fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' 'def --env desvio_resolve_deletion [topic subject path class] {
    "x\n" | save -a ($env.DESVIO_STATE | path join calls)
    $env.DELETION_VERDICT = open -r ($env.DESVIO_STATE | path join verdict)
}'
manifest editor remover
mkdir $"($env.BUILD)/state"
"delete" | save -f $"($env.BUILD)/state/verdict"

run_desvio build
assert_eq 0 $env.STATUS "the first build succeeds"
assert_eq "1" (calls) "the deletion was decided once"

run_desvio build
assert_eq 0 $env.STATUS "the second build succeeds"
assert_contains $env.OUT "replayed from the decision cache" "the second build replays it"
assert_eq "1" (calls) "without asking again"

"keep" | save -f $"($env.BUILD)/state/verdict"
run_desvio build --forget remover
assert_eq 0 $env.STATUS "the --forget build succeeds"
assert_eq "2" (calls) "--forget asked again"
assert_contains $env.OUT "1 file kept" "and the new answer is what landed"
check (tree_has file.txt editor-line) "the file is back in the tree"

finish
