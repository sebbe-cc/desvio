def snapshot_refs [] {
    let own = $"refs/heads/($env.DESVIO_BRANCH)"
    gitr for-each-ref '--format=%(objectname) %(refname)' refs/heads
        | lines | parse '{oid} {ref}' | where ref != $own
}

def assert_refs_unchanged [before] {
    let now = snapshot_refs
    if $before == $now { return }
    let restore = $before | each {|old|
        let cur = $now | where ref == $old.ref | get -o 0.oid | default deleted
        if $cur != $old.oid {
            warn $"($old.ref) moved: (short $old.oid) → ($cur)"
            $"    git -C ($env.DESVIO_REPO) update-ref ($old.ref) ($old.oid)"
        }
    }
    if ($restore | is-not-empty) {
        die $"local branches moved while the merge was running.
  NOTHING has been restored — the change could be yours.
  Check ($env.DESVIO_REPO) first. If the move was unintended, restore with:
($restore | str join (char nl))"
    }
    warn 'new branches appeared during the merge — none of yours moved'
}

def assert_no_markers [topic] {
    let files = gitw diff --cached --name-only -z --diff-filter=ACMRT | nul_paths
    if ($files | is-empty) { return }
    let matches = gitw --literal-pathspecs grep --cached -l -z -E '^(<<<<<<<|>>>>>>>)' -- ...$files | complete
    if $matches.exit_code == 1 { return }
    if $matches.exit_code != 0 { die $"could not check for conflict markers: ($matches.stderr)" }
    die $"'($topic)': conflict markers survived into the staged tree:
    ($matches.stdout | nul_paths | str join "\n    ")
  Nothing was committed. Tree is at ($env.DESVIO_WORKTREE)."
}

def rename_sources [base side] {
    gitw diff --name-status -M -C --diff-filter=RC -z $base $side
        | nul_paths | chunks 3 | each { $in.1 }
}

# The index has one row per stage. Split only the first tab, since paths can
# themselves contain tabs and newlines.
def classify_conflicts [] {
    let groups = gitw ls-files -u -z | nul_paths | each {|row|
        let parts = $row | split row -n 2 (char tab)
        let meta = $parts.0 | split row ' '
        {path: $parts.1 mode: $meta.0 oid: $meta.1 stage: $meta.2}
    } | group-by --to-table path
    let paths = $groups.path
    let base = gitw merge-base HEAD MERGE_HEAD | str trim
    let ours = rename_sources $base HEAD
    let theirs = rename_sources $base MERGE_HEAD
    $groups | each {|group|
        let p = $group.path
        let rows = $group.items
        let clash = $paths | any {|q| ($q | str starts-with $"($p)/") or ($p | str starts-with $"($q)/") }
        let class = if $clash or '160000' in $rows.mode {
            'other'
        } else if '2' in $rows.stage and '3' in $rows.stage {
            'content'
        } else if '2' in $rows.stage and $p not-in $theirs {
            'deleted-by-them'
        } else if '3' in $rows.stage and $p not-in $ours {
            'deleted-by-us'
        } else { 'other' }

        # Keep the existing on-disk key format, independent of the topic tip.
        let cache = if $class =~ '^deleted-' {
            let ancestor = $rows | where stage == '1' | get -o 0.oid | default ''
            let survivor = $rows | last | get oid
            let key = [$p $class $ancestor $survivor] | str join (char nul) | ^git hash-object --stdin | str trim
            $env.DESVIO_STATE | path join decisions $key
        }
        {path: $p class: $class cache: $cache}
    }
}

def forget_recorded [topic conflicts] {
    for c in $conflicts {
        if $c.cache != null { rm -f $c.cache }
        if $c.class == content and (gitw --literal-pathspecs rerere forget -- $c.path | complete).exit_code != 0 {
            step_warn $"($topic) — nothing recorded to forget for ($c.path)"
        }
    }
    step $"($topic) — forgot the recorded resolution, resolving from scratch"
}

def fingerprint [] {
    [
        (gitw status --porcelain -z | ^git hash-object --stdin | str trim)
        (gitw diff --binary | ^git hash-object --stdin | str trim)
        (gitw ls-files --stage -z | ^git hash-object --stdin | str trim)
    ]
}

def ask_claude [prompt file tools] {
    if (which ^claude | is-empty) { die "no 'claude' on PATH — cannot auto-resolve" }
    cd $env.DESVIO_WORKTREE
    ^claude -p $prompt --model $env.DESVIO_RESOLVER_MODEL --effort $env.DESVIO_RESOLVER_EFFORT ...$tools --output-format text
        | tee { save --raw -f $file }
        | lines | each {|line| print $"       │ ($line)" } | ignore
    open --raw $file | lines
}

def resolve_deletion [topic subject path class] {
    if (has_hook desvio_resolve_deletion) {
        $env.DELETION_VERDICT = ''
        desvio_resolve_deletion $topic $subject $path $class
        if $env.DELETION_VERDICT not-in [delete keep handled] {
            die $"desvio_resolve_deletion left DELETION_VERDICT as '($env.DELETION_VERDICT)' for ($path)"
        }
        return $env.DELETION_VERDICT
    }
    if (has_hook desvio_resolve_conflict) {
        desvio_resolve_conflict $topic $subject
        if (gitw --literal-pathspecs ls-files -u -- $path | is-empty) { return 'handled' }
        die $"desvio_resolve_conflict left ($path) unmerged.
  A delete/modify conflict has no markers to remove. Define desvio_resolve_deletion instead."
    }

    let them = $class == deleted-by-them
    let gone = if $them { 'MERGE_HEAD' } else { 'HEAD' }
    let survivor = if $them { 'HEAD' } else { 'MERGE_HEAD' }
    let who = if $them { $topic } else { $env.DESVIO_BRANCH }
    let deleter = gitw --literal-pathspecs log -1 '--format=%h %s%n%n%b' $gone -- $path | lines | first 30 | str join (char nl)
    let base = gitw merge-base HEAD MERGE_HEAD | str trim
    let changed = gitw --literal-pathspecs diff $base $survivor -- $path | lines | first 200 | str join (char nl)
    step $"($topic) — ($path): ($class), deciding with ($env.DESVIO_RESOLVER_MODEL) \(read-only, no shell\)"
    let file = resolver_log $topic $path
    let before = fingerprint
    let prompt = $"You are deciding ONE question about a git merge conflict. Working directory: ($env.DESVIO_WORKTREE)

A topic branch is being merged into a disposable integration branch:
  topic:  ($topic) — \"($subject)\"
  into:   ($env.DESVIO_BRANCH), which is plain upstream plus earlier topics

The conflicted path is:
  ($path)

This is a delete/modify conflict. There are NO conflict markers anywhere — do
not go looking for any. '($who)' DELETED this file. The other side modified it,
and the copy currently in the working directory is that surviving version, in
full and unmodified.

The commit that deleted it:
($deleter)

What the surviving side changed in it since the merge base, first 200 lines —
the whole file is in the working directory if you need the rest:
($changed)

Neither side is automatically right. Being merged later does not make a change
newer, and an integration branch can carry a deliberate refactor just as a topic
can. Decide on the evidence, not on which side is which.

Your job is to answer one question: after this merge, does anything still need
this file?

Read whatever you need to. Look for imports of it, re-exports of it through an
index or barrel file, and any convention by which a framework loads a file by
its PATH rather than by an import — a router directory is the usual example, and
a file loaded that way has no importers by design and is still very much alive.
If the deleting side moved the contents somewhere else, check that the new home
actually carries the behaviour the surviving side added.

You cannot edit anything and you have no shell. Do not try. Nothing you write
would be kept.

Explain your reasoning first, in a few sentences, naming the specific files you
checked. Then end your reply with EXACTLY ONE of these two words, alone on the
final line:

DELETE   — the deletion stands; nothing needs this file any more
KEEP     — the file must survive the merge; something still needs it"
    let lines = ask_claude $prompt $file [
        --allowed-tools Read Grep Glob
        --disallowed-tools Bash Task WebFetch WebSearch Edit Write NotebookEdit
    ]
    if $before != (fingerprint) {
        die $"the deletion resolver changed the working tree while answering about ($path)
  Tree: ($env.DESVIO_WORKTREE)
  Transcript: ($file)"
    }
    let verdict = $lines | str trim | compact --empty | reverse | get -o 0 | default '' | str lowercase
    if $verdict not-in [delete keep] {
        die $"the deletion resolver did not end with DELETE or KEEP for ($path)
  Its last line was: ($verdict)
  Transcript: ($file)"
    }
    step $"($topic) — ($path): ($verdict)"
    $verdict
}

def resolve_content [topic subject] {
    if (has_hook desvio_resolve_conflict) {
        $env.RESOLVER_SUSPECT = ''
        desvio_resolve_conflict $topic $subject
        return $env.RESOLVER_SUSPECT
    }
    let paths = gitw diff --name-only --diff-filter=U -z | nul_paths
    if ($paths | is-empty) { die 'no conflicted files to resolve' }
    let files = $paths | str join (char nl)
    step $"($topic) — resolving with ($env.DESVIO_RESOLVER_MODEL) at ($env.DESVIO_RESOLVER_EFFORT) effort \(no shell, files only\)"
    print $files
    let prompt = $"You are resolving a git merge conflict in a build tree. Working directory: ($env.DESVIO_WORKTREE)

A topic branch is being merged into a disposable integration branch:
  topic:  ($topic) — \"($subject)\"
  into:   ($env.DESVIO_BRANCH), which is plain upstream plus earlier topics

Conflicted files \(each contains <<<<<<< / ======= / >>>>>>> markers\):
($files)

'HEAD' is upstream. '($topic)' is the local feature branch.

Your job:
- Edit ONLY the files listed above, and only their conflict regions plus whatever
  minimal surrounding code the merge needs to stay coherent.
- Remove every conflict marker.
- KEEP BOTH SIDES' BEHAVIOUR. Upstream changed this code for a reason and the
  topic added a feature to it; the merged result must do both. Deleting one
  side's logic to make the markers go away is the one unacceptable outcome.
- Read the surrounding file and any file it imports before deciding. Match the
  code around you.
- Do not run tests, do not reformat, do not fix unrelated things.

A CONFLICT IS OFTEN ONLY HALF OF ONE CHANGE. Git may have merged the other half
CLEANLY, with no marker anywhere to show for it — upstream deleted an import, a
helper, a field, a style entry, and the topic moved or kept the code that uses
it. You will not see that in a conflict region, and it is the single commonest
way a merge with no markers left in it is still broken.

So once the markers are gone, read each conflicted file END TO END and check
that what the merged result now references still exists: imports, helpers,
types, constants, style keys, call signatures. Repairing that, in a file that
was already conflicted, is IN SCOPE and expected of you — it is part of the
merge, not an unrelated fix. What stays out of scope is other files and other
problems.

If a conflict cannot be resolved faithfully — the two sides genuinely contradict
each other and picking either loses behaviour — STOP, leave that file's markers
untouched, and end your reply with exactly UNRESOLVED on its own line, followed
by one sentence saying which file and why.

If you removed every marker but still believe the merged result is broken — a
symbol that no longer exists, a call whose signature moved, something you could
not repair from inside the conflicted files — end your reply with exactly
RESOLVED-SUSPECT on its own line, followed by one sentence saying what and
where. Say it here rather than only in prose: this line is the only part of your
reply desvio reads back, and it is what puts a warning next to this branch in
the build summary instead of a clean tick.

When you are done, every marker is gone, and you believe the result is sound,
end your reply with exactly RESOLVED on its own line."
    let lines = ask_claude $prompt (resolver_log $topic) [
        --permission-mode acceptEdits
        --allowed-tools Read Edit Write Grep Glob
        --disallowed-tools Bash Task WebFetch WebSearch
    ]
    let left = $paths | where {|p|
        let f = $env.DESVIO_WORKTREE | path join $p
        ($f | path type) == file and (^grep -qE '^(<<<<<<<|>>>>>>>)' $f | complete).exit_code == 0
    }
    if ($left | is-not-empty) { die $"conflict markers still present in:\n($left | str join (char nl))" }
    for line in ($lines | enumerate) {
        if $line.item =~ '^RESOLVED-SUSPECT' {
            let next = $lines | get -o ($line.index + 1) | default ''
            return ($line.item | str replace 'RESOLVED-SUSPECT' '' | str trim | default -e $next | default -e 'the resolver did not say what')
        }
    }
    ''
}

def settle [topic conflicts] {
    mut actions = []
    mut content = []
    for c in $conflicts {
        if $c.cache == null {
            if $c.class == other {
                step_warn $"($topic.name) — ($c.path): a conflict desvio will not decide or cache \(submodule, rename or directory clash\)"
            }
            $content = $content | append $c.path
            continue
        }
        let cached = $c.cache | path exists
        let act = if $cached {
            let action = open --raw $c.cache | lines | get -o 0 | default ''
            if $action not-in [delete keep] {
                die $"the decision recorded for ($c.path) says '($action)', which is neither 'delete' nor 'keep'. Nothing has been staged.
  Remove ($c.cache) and build again to decide it afresh."
            }
            step $"($topic.name) — ($c.path): ($action) replayed from the decision cache"
            $action
        } else {
            resolve_deletion $topic.name $topic.subject $c.path $c.class
        }
        match $act {
            delete => { gitw --literal-pathspecs rm -f -q -- $c.path }
            keep => { gitw --literal-pathspecs add -- $c.path }
            handled => { step $"($topic.name) — ($c.path): settled by the resolver hook" }
        }
        $actions = $actions | append ($c | merge {act: $act cached: $cached})
    }
    let suspect = if ($content | is-empty) { '' } else { resolve_content $topic.name $topic.subject }
    {actions: $actions content: $content suspect: $suspect}
}

def settlement_summary [outcome] {
    let acts = $outcome.actions
    let hits = $acts | where cached == true | length
    let asks = ($acts | length) - $hits
    let parts = [delete keep] | each {|act|
        let n = $acts | where act == $act | length
        if $n > 0 {
            let verb = if $act == delete { 'deleted' } else { 'kept' }
            $"(plural $n file) ($verb)"
        }
    }
    let source = if $hits == 0 { 'decided and recorded' } else if $asks == 0 {
        'replayed from the decision cache'
    } else { $"($hits) replayed, ($asks) decided" }
    let note = if ($parts | is-empty) { '' } else { $"($parts | str join ', ') · ($source)" }
    let how = if ($outcome.content | is-not-empty) { 'auto-resolved' } else if $asks > 0 { 'decided' } else { 'decided-cached' }
    {how: $how suspect: $outcome.suspect decision: $note}
}

def resolve_merge [topic opts forget] {
    let name = $topic.name
    let conflicts = classify_conflicts
    if $forget { forget_recorded $name $conflicts }
    let resolve = $opts.resolve and $env.DESVIO_AUTO_RESOLVE == '1'
    let outcome = if $resolve {
        let before = snapshot_refs
        try {
            settle $topic $conflicts
        } catch {|err|
            print -e $err.msg
            null
        } finally {
            assert_refs_unchanged $before
        }
    }
    if $outcome == null {
        if $opts.keep {
            step_warn $"($name) — unresolved, abandoning this branch \(--keep-going\)"
            gitw merge --abort
            return {how: unresolved}
        }
        let reason = if $resolve {
            $"the resolver could not finish it.\n  Transcript: (resolver_log $name)"
        } else { 'auto-resolution is off (--no-resolve).' }
        die $"conflict merging '($name)' — ($reason)
  The conflict is LEFT IN PLACE. Resolve it by hand ONCE:
    cd ($env.DESVIO_WORKTREE)
    git status
    ^$env.EDITOR <files>
    git add -A
    git commit --no-edit
  Then re-run. rerere records the resolution and replays it next time.
  To give up on this branch instead: desvio abort"
    }

    let stray = (gitw diff --name-only -z | nul_paths)
        | append (gitw ls-files --others --exclude-standard -z | nul_paths)
        | where {|p| $p not-in $conflicts.path }
    if ($stray | is-not-empty) {
        die $"'($name)': the resolver touched files outside the conflict set:
    ($stray | str join "\n    ")
  Nothing was committed. Inspect ($env.DESVIO_WORKTREE) and (resolver_log $name)."
    }
    if ($outcome.content | is-not-empty) { gitw --literal-pathspecs add -- ...$outcome.content }
    if (gitw ls-files -u | is-not-empty) { die $"'($name)': the resolver left unmerged entries. Tree is at ($env.DESVIO_WORKTREE)." }
    assert_no_markers $name
    gitw commit --no-edit -q

    # Only a successful commit earns a cache entry.
    for a in ($outcome.actions | where cached == false and act != 'handled') {
        try {
            mkdir ($a.cache | path dirname)
            $"($a.act)\n# ($a.path)\n# ($name)\n" | save -f $a.cache
        } catch { step_warn $"($name) — could not record the decision for ($a.path). The next build will ask again." }
    }
    let summary = settlement_summary $outcome
    let said = match $summary.how {
        auto-resolved => 'conflict auto-resolved (recorded in rerere)'
        decided => 'delete/modify decided'
        _ => 'delete/modify replayed from the decision cache'
    }
    step $"($name) — ([$said $summary.decision] | compact --empty | str join ' · ')"
    if $summary.suspect != '' {
        step_warn $"($name) — the resolver was not sure: ($summary.suspect)"
        if $env.DESVIO_SUSPECT? == fail {
            die $"'($name)': the resolver flagged its own resolution and DESVIO_SUSPECT=fail.
  ($summary.suspect)
  Transcript: (resolver_log $name)"
        }
    }
    $summary
}
