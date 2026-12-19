#!/usr/bin/env -S nu -n
source lib/harness.nu

let gate = 'if (gitw grep -q BROKEN | complete).exit_code == 0 { exit 1 }'

def --env setup [] {
    fixture_new
    topic_branch aaa aaa.txt "aaa"
    topic_branch poison poison.txt "BROKEN"
    topic_branch zzz zzz.txt "zzz"
}

it "it names the branch that broke the gate"
setup
fixture_config {verify: $gate}
manifest aaa poison zzz
run_desvio build --bisect-gate

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "poison broke the gate" "it names the culprit"
assert_contains $env.OUT "after poison" "and the merge it fails at"
assert_contains $env.OUT "fails on its own too" "it says the branch is broken alone"
assert_contains $env.OUT "rebase" "and tells you to rebase it"
assert_not_contains $env.OUT "is ready" "no green banner"

it "the gate's exit status survives the bisect"
setup
fixture_config {verify: 'if (gitw grep -q BROKEN | complete).exit_code == 0 { exit 3 }'}
manifest aaa poison zzz
run_desvio build --bisect-gate
assert_eq 3 $env.STATUS "the gate's status is the build's"

it "with nobody to ask it only says how to find out"
setup
fixture_config {verify: $gate}
manifest aaa poison zzz
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_not_contains $env.OUT "Bisect now?" "it does not ask a terminal that is not there"
assert_contains $env.OUT "nix run .#desvio-build -- --bisect-gate" "it prints the command"
assert_contains $env.OUT "verifyQuick" "and suggests the fast hook"
assert_not_contains $env.OUT "bisecting" "and does not bisect uninvited"

it "on a terminal it offers the bisect, and Enter accepts"
setup
fixture_config {verify: $gate}
manifest aaa poison zzz
run_desvio_answering "" build

assert_contains $env.OUT "Bisect now?" "it asks"
assert_contains $env.OUT "poison broke the gate" "and a bare Enter runs it"
check ($env.STATUS != 0) "the build still fails"

it "y accepts too"
setup
fixture_config {verify: $gate}
manifest aaa poison zzz
run_desvio_answering "y" build
assert_contains $env.OUT "poison broke the gate" "y bisects"

it "answering no declines and leaves the command behind"
setup
fixture_config {verify: $gate}
manifest aaa poison zzz
run_desvio_answering "n" build

assert_contains $env.OUT "the gate failed" "the failure is still reported"
assert_not_contains $env.OUT "bisecting" "nothing is bisected"
assert_contains $env.OUT "nix run .#desvio-build -- --bisect-gate" "and the command is still there"
check ($env.STATUS != 0) "the build still fails"

it "--bisect-gate and DESVIO_BISECT_GATE=1 skip the question"
setup
fixture_config {verify: $gate}
manifest aaa poison zzz
run_desvio_answering "n" build --bisect-gate
assert_not_contains $env.OUT "Bisect now?" "the flag is the answer, so nothing is asked"
assert_contains $env.OUT "poison broke the gate" "and it bisects regardless of what was typed"

fixture_config {verify: $gate}
$env.DESVIO_BISECT_GATE = '1'
manifest aaa poison zzz
run_desvio_answering "n" build
assert_not_contains $env.OUT "Bisect now?" "the config knob answers it too"
assert_contains $env.OUT "poison broke the gate" "and bisects"

it "--no-bisect-gate and DESVIO_BISECT_GATE=0 never ask"
setup
fixture_config {verify: $gate}
manifest aaa poison zzz
run_desvio_answering "y" build --no-bisect-gate
assert_not_contains $env.OUT "Bisect now?" "the flag is the answer here as well"
assert_not_contains $env.OUT "bisecting" "and it is no"

fixture_config {verify: $gate}
$env.DESVIO_BISECT_GATE = '1'
manifest aaa poison zzz
run_desvio_answering "y" build --no-bisect-gate
assert_not_contains $env.OUT "bisecting" "the flag beats the config"

fixture_config {verify: $gate}
$env.DESVIO_BISECT_GATE = '0'
manifest aaa poison zzz
run_desvio_answering "y" build
assert_not_contains $env.OUT "Bisect now?" "the config can pin it off, terminal or not"

it "when the base itself fails, no branch is accused"
setup
upstream_commit poison.txt BROKEN "base: broke it upstream"
fixture_config {verify: $gate}
manifest aaa zzz
run_desvio build --bisect-gate

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "the base did" "it blames the base"

assert_not_contains $env.OUT "aaa broke the gate" "and accuses no branch"
assert_not_contains $env.OUT "zzz broke the gate" "nor the other one"
assert_not_contains $env.OUT "the manifest line" "and prints no accusation block"
assert_contains $env.OUT "DESVIO_CLEAN_KEEP" "it raises the leftovers possibility"

it "a failure that needs two branches is reported as a combination"
fixture_new
topic_branch left  left.txt  "left"
topic_branch right right.txt "right"

fixture_config {verify: 'if ([left.txt right.txt] | all {|f| $env.DESVIO_WORKTREE | path join $f | path exists }) { exit 1 }'}
manifest left right
run_desvio build --bisect-gate

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "right broke the gate" "it names where the break appears"
assert_contains $env.OUT "PASSES on its own" "but says the branch alone is fine"
assert_contains $env.OUT "the combination is" "and calls it a combination"
assert_contains $env.OUT "left" "listing what was merged before it"

it "a quick gate that does not reproduce the failure refuses to guess"
setup
fixture_config {verify: $gate, verifyQuick: ''}
manifest aaa poison zzz
run_desvio build --bisect-gate

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "nothing to bisect with" "it refuses"
assert_contains $env.OUT "verifyQuick PASSES" "and says why"
assert_not_contains $env.OUT "broke the gate" "naming no branch at all"

it "the probes run the quick gate, and the real gate runs once"
setup
fixture_config {
    verify: '"real\n" | save -a ($env.DESVIO_STATE | path join order); if (gitw grep -q BROKEN | complete).exit_code == 0 { exit 1 }'
    verifyQuick: 'print "checking"; "quick\n" | save -a ($env.DESVIO_STATE | path join order); if (gitw grep -q BROKEN | complete).exit_code == 0 { exit 1 }'
}
manifest aaa poison zzz
run_desvio build --bisect-gate

assert_eq "1" (open -r ($env.BUILD | path join state order) | lines | where {|l| $l == "real"} | length) "the real gate ran once"
check ((open -r ($env.BUILD | path join state order) | lines | where {|l| $l == "quick"} | length) > 2) "the probes used the quick gate"
let base_log = glob ($env.BUILD | path join state 'bisect-0-*.log' | into glob) | first
run_desvio build --bisect-gate
assert_eq "checking" (open -r $base_log | str trim) "a repeated probe replaces its old log"

it "the tree is left on the integration branch, and the next build still works"
setup
fixture_config {verify: $gate, verifyQuick: $gate}
manifest aaa poison zzz
run_desvio build --bisect-gate

assert_eq "integration" (^git -C $env.WORKTREE symbolic-ref --short HEAD) "the worktree is back on the integration branch"
assert_contains (^git -C $env.WORKTREE log -1 --format=%s) "merge zzz" "and at the full assembly, not a probe"

manifest aaa zzz
run_desvio build
assert_eq 0 $env.STATUS "a later build is not poisoned by the bisect"

it "a branch that contributed nothing is never accused"
setup
^git -C $env.REPO push -q origin aaa:main
fixture_config {verify: $gate}
manifest aaa poison
run_desvio build --bisect-gate

assert_contains $env.OUT "poison broke the gate" "the real culprit is named"
assert_not_contains $env.OUT "after aaa" "the dead branch is never probed"

it "it says how many gate runs to expect before spending them"
setup
fixture_config {verify: $gate}
manifest aaa poison zzz
run_desvio build --bisect-gate
assert_contains $env.OUT "gate runs" "the budget is announced"

it "a failing build is bisected and names the branch that broke it"
setup
fixture_config {build: $gate}
manifest aaa poison zzz
run_desvio build --bisect-gate

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "the build failed" "the banner says build, not gate"
assert_contains $env.OUT "poison broke the build" "it names the culprit, worded as a build break"
assert_contains $env.OUT "after poison" "and the merge it fails at"
assert_contains $env.OUT "fails on its own too" "it says the branch is broken alone"
assert_not_contains $env.OUT "is ready" "no green banner"

it "verifyQuick does not gate the endpoint probe when the build itself failed"
setup
fixture_config {build: $gate, verifyQuick: $gate}
manifest aaa poison zzz
run_desvio build --bisect-gate

check ($env.STATUS != 0) "the build fails"

check ($env.OUT !~ "(?m)^ +the full assembly( |$)") "the substitution endpoint probe never runs"
assert_not_contains $env.OUT "nothing to bisect with" "so it never refuses on the quick hook's account"
assert_contains $env.OUT "poison broke the build" "and still reaches a verdict"

assert_contains $env.OUT "probing with verifyQuick" "the search itself still uses it"

it "an install that fails everywhere blames the base, not a branch"
setup
fixture_config {install: 'exit 1'}
manifest aaa poison zzz
run_desvio build --bisect-gate

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "the base did" "it blames the base"

assert_not_contains $env.OUT "aaa broke the build" "and accuses no branch"
assert_not_contains $env.OUT "poison broke the build" "nor the poisoned one"
assert_not_contains $env.OUT "zzz broke the build" "nor the last one"
assert_not_contains $env.OUT "the manifest line" "and prints no accusation block"

finish
