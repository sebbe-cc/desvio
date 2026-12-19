#!/usr/bin/env -S nu -n
source lib/harness.nu

def calls [] { open -r $env.CALL_LOG | lines | length }
def decisions [] {
    let dir = $env.BUILD | path join state decisions
    if ($dir | path exists) { ls $dir | length } else { 0 }
}

def --env setup_delete_modify [] {
    fixture_new
    topic_branch editor file.txt "editor-line"
    topic_branch_delete remover file.txt
}

it "a delete/modify conflict is decided, applied and recorded"
setup_delete_modify
fake_claude DELETE
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest editor remover
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "delete/modify decided" "the summary says it was decided"
assert_contains $env.OUT "1 file deleted" "and what the decision was"
assert_eq 1 (calls) "the agent was asked exactly once"
assert_eq 1 (decisions) "and the answer was recorded"
check (not ($"($env.WORKTREE)/file.txt" | path exists)) "the file is gone from the build tree"
assert_eq "" (^git -C $env.REPO ls-tree -r --name-only refs/heads/integration -- file.txt) "and gone from the committed tree"

it "the recorded decision replays with no claude on PATH at all"
run_desvio build
let first_calls = calls
unfake_claude
run_desvio build

assert_eq 0 $env.STATUS "the second build succeeds"
assert_contains $env.OUT "replayed from the decision cache" "it says where the answer came from"
assert_not_contains $env.OUT "deciding with" "and did not ask again"
assert_eq $first_calls (calls) "the agent was not invoked"

it "KEEP keeps the surviving side"
setup_delete_modify
fake_claude KEEP
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest editor remover
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "1 file kept" "the summary says it was kept"
check (tree_has file.txt editor-line) "the surviving side's change is in the tree"

it "a deleted-by-us conflict is decided too"
fixture_new
upstream_delete shared.txt "base: drop shared"
^git -C $env.REPO fetch -q origin
topic_branch keeper shared.txt "topic-line" "origin/main~1"
fake_claude KEEP
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest keeper
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "deleted-by-us" "the class is named"
assert_contains $env.OUT "1 file kept" "and the decision applied"

it "the decision survives a rebase of the topic branch"
setup_delete_modify
fake_claude DELETE
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest editor remover
run_desvio build
assert_eq 1 (calls) "the first build asked"

upstream_commit shared.txt "unrelated" "base: fifth"
^git -C $env.REPO fetch -q origin
^git -C $env.REPO rebase -q origin/main remover
^git -C $env.REPO rebase -q origin/main editor
^git -C $env.REPO checkout -q main
unfake_claude
run_desvio build

assert_eq 0 $env.STATUS "the rebuilt branches still merge"
assert_contains $env.OUT "replayed from the decision cache" "the decision replayed"

it "identical content at a different path is a different question"
fixture_new

"same\ncontent\n" | save -f $"($env.REPO)/a.txt"
"same\ncontent\n" | save -f $"($env.REPO)/b.txt"
^git -C $env.REPO add -A
^git -C $env.REPO commit -qm "two identical files"
^git -C $env.REPO push -q origin main
^git -C $env.REPO fetch -q origin
topic_branch edit-a a.txt "edit"
topic_branch_delete kill-a a.txt
topic_branch edit-b b.txt "edit"
topic_branch_delete kill-b b.txt

fake_claude DELETE
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest edit-a kill-a
run_desvio build
assert_eq 0 $env.STATUS "the first build succeeds"
assert_eq 1 (calls) "a.txt was asked about"

manifest edit-b kill-b
run_desvio build
assert_eq 0 $env.STATUS "the second build succeeds"
assert_eq 2 (calls) "b.txt was asked about separately"

it "a decision file that says something else stops the build"
setup_delete_modify
fake_claude DELETE
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest editor remover
run_desvio build
assert_eq 0 $env.STATUS "the first build succeeds"

for f in (ls $"($env.BUILD)/state/decisions") { "maybe" | save -f $f.name }
run_desvio build
check ($env.STATUS != 0) "the second build fails"
assert_contains $env.OUT "neither 'delete' nor 'keep'" "it says what is wrong with the file"
assert_contains $env.OUT "Nothing has been staged" "and that it did not act on it"

it "a mixed merge decides the deletion before the marker resolver runs"
fixture_new
topic_branch editor file.txt "editor-line"
^git -C $env.REPO checkout -q -B mixed origin/main
^git -C $env.REPO rm -q file.txt
"topic\n" | save -a $"($env.REPO)/shared.txt"
^git -C $env.REPO add -A
^git -C $env.REPO commit -qm "mixed: delete one file, edit another"
^git -C $env.REPO checkout -q main
topic_branch other-editor shared.txt "other-line"
fake_claude DELETE
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest editor other-editor mixed
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "auto-resolved" "the marker conflict was resolved"
assert_contains $env.OUT "1 file deleted" "and the deletion reported beside it"
assert_contains (open -r $env.UPATHS_LOG | str trim --right) "shared.txt" "the marker resolver saw the content conflict"
assert_not_contains (open -r $env.UPATHS_LOG | str trim --right) "file.txt" "and was never handed the deleted path"

it "a conflicting submodule is not decided and not cached"
fixture_new
let sub = (^git -C $env.REPO rev-parse HEAD)
^git -C $env.REPO update-index --add --cacheinfo $"160000,($sub),sub"
^git -C $env.REPO commit -qm "add a submodule"
^git -C $env.REPO push -q origin main
^git -C $env.REPO fetch -q origin
^git -C $env.REPO checkout -q -B bumper origin/main
let bumped = (^git -C $env.REPO commit-tree (^git -C $env.REPO rev-parse "HEAD^{tree}") -m x -p $sub)
^git -C $env.REPO update-index --add --cacheinfo $"160000,($bumped),sub"
^git -C $env.REPO commit -qm "bumper: move the submodule"
^git -C $env.REPO checkout -q -B unsub origin/main
^git -C $env.REPO rm -q --cached sub
^git -C $env.REPO commit -qm "unsub: drop the submodule"
^git -C $env.REPO checkout -q main
fake_claude DELETE
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest bumper unsub
run_desvio build

check ($env.STATUS != 0) "the build stops rather than guessing"
assert_contains $env.OUT "will not decide or cache" "it says why it will not touch it"
assert_eq 0 (decisions) "and recorded nothing"

it "a renamed file is not mistaken for a deleted one"
fixture_new
^git -C $env.REPO config merge.renames false
topic_branch editor file.txt "editor-line"
topic_branch_rename mover file.txt moved.txt
fake_claude DELETE
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest editor mover
run_desvio build

assert_contains $env.OUT "will not decide or cache" "it refuses to answer about the old path"
assert_not_contains $env.OUT "deleted-by-them" "it was never put as a deletion question"
assert_eq 0 (decisions) "and nothing was cached"

it "a path containing a tab and a newline is classified correctly"
fixture_new
let weird = "we\tird\nname.txt"
"one\n" | save -f $"($env.REPO)/($weird)"
^git -C $env.REPO add -A
^git -C $env.REPO commit -qm "a path with a tab and a newline in it"
^git -C $env.REPO push -q origin main
^git -C $env.REPO fetch -q origin
^git -C $env.REPO checkout -q -B weird-editor origin/main
"editor\n" | save -a $"($env.REPO)/($weird)"
^git -C $env.REPO add -A
^git -C $env.REPO commit -qm "weird-editor: edit it"
^git -C $env.REPO checkout -q -B weird-remover origin/main
^git -C $env.REPO rm -q -- $weird
^git -C $env.REPO commit -qm "weird-remover: delete it"
^git -C $env.REPO checkout -q main
fake_claude DELETE
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest weird-editor weird-remover
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "1 file deleted" "the deletion was decided, not mishandled"
assert_eq 1 (decisions) "and recorded once"

it "an answer that is not DELETE or KEEP stops the build"
setup_delete_modify
fake_claude "probably delete it"
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest editor remover
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "did not end with DELETE or KEEP" "it says what it wanted"
assert_eq 0 (decisions) "and cached nothing"

it "the deletion resolver is invoked read-only"
setup_delete_modify
fake_claude DELETE
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest editor remover
run_desvio build
assert_eq 0 $env.STATUS "the build succeeds"

assert_argv "--allowed-tools" Read "Read is allowed"
assert_argv Read Grep "Grep is allowed"
assert_argv Grep Glob "Glob is allowed"
assert_argv "--disallowed-tools" Bash  "Bash is denied"
assert_argv Bash Task "Task is denied"
assert_argv WebSearch Edit "Edit is denied"
assert_argv Edit Write "Write is denied"
assert_argv Write NotebookEdit "NotebookEdit is denied"
assert_not_contains (open -r $env.ARGV_LOG | str trim --right) "acceptEdits" "and it is not run in an edit-accepting mode"

it "a deletion resolver that edits the tree is caught"
setup_delete_modify
fake_claude DELETE
$env.FAKE_MODE = "sneaky"
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest editor remover
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "changed the working tree while answering" "it says what happened"
assert_eq 0 (decisions) "and recorded nothing"

it "with no claude on PATH the build says so rather than guessing"
setup_delete_modify
fake_claude DELETE
unfake_claude
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest editor remover
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "no 'claude' on PATH" "it names the missing binary"

it "a desvio_resolve_deletion hook is used instead of the agent"
setup_delete_modify
fake_claude KEEP
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' 'def --env desvio_resolve_deletion [topic subject path class] {
    $path | save ($env.DESVIO_STATE | path join asked)
    $env.DELETION_VERDICT = "delete"
}'
manifest editor remover
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_eq "file.txt" (open -r $"($env.BUILD)/state/asked" | str trim --right) "the hook was asked, about that path"
assert_eq 0 (calls) "and the agent was not"
assert_contains $env.OUT "1 file deleted" "the hook's answer was applied"

it "a hook that leaves DELETION_VERDICT unset stops the build"
setup_delete_modify
fake_claude DELETE
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' 'def --env desvio_resolve_deletion [topic subject path class] {}'
manifest editor remover
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "DELETION_VERDICT" "it names the thing the hook did not set"

it "a desvio_resolve_conflict hook that settles the path owns the outcome"
setup_delete_modify
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' 'def desvio_resolve_conflict [topic subject] { gitw rm -q -f -- file.txt }'
manifest editor remover
run_desvio build

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "settled by the resolver hook" "it says who settled it"
assert_eq 0 (decisions) "and desvio cached no decision it did not make"

it "a desvio_resolve_conflict hook that cannot settle it is told why"
setup_delete_modify
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1' (resolver_keep_both)
manifest editor remover
run_desvio build

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "no markers to remove" "it explains the shape of the conflict"
assert_contains $env.OUT "desvio_resolve_deletion" "and names the hook to define"

it "--no-resolve leaves the delete/modify conflict in the tree"
setup_delete_modify
fake_claude DELETE
fixture_config
manifest editor remover
run_desvio build --no-resolve

check ($env.STATUS != 0) "the build fails"
assert_contains $env.OUT "auto-resolution is off" "it dies at the conflict"
assert_eq 0 (calls) "no agent was invoked"
assert_eq 0 (decisions) "and nothing was cached"

it "a branch abandoned by --keep-going records nothing"
fixture_new
topic_branch editor file.txt "editor-line"
^git -C $env.REPO checkout -q -B doomed origin/main
^git -C $env.REPO rm -q file.txt
"topic\n" | save -a $"($env.REPO)/shared.txt"
^git -C $env.REPO add -A
^git -C $env.REPO commit -qm "doomed: delete one file, edit another"
^git -C $env.REPO checkout -q main
topic_branch other-editor shared.txt "other-line"
fake_claude DELETE

$env.FAKE_MODE = "giveup"
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest editor other-editor doomed
run_desvio build --keep-going

check ($env.STATUS != 0) "the build reports the abandoned branch"
assert_eq 0 (decisions) "the decision from the abandoned merge was not recorded"

it "--assemble-only still decides deletions"
setup_delete_modify
fake_claude DELETE
fixture_config '$env.DESVIO_AUTO_RESOLVE = 1'
manifest editor remover
run_desvio build --assemble-only

assert_eq 0 $env.STATUS "the build succeeds"
assert_contains $env.OUT "1 file deleted" "the deletion was applied"
assert_eq 1 (decisions) "and recorded"

finish
