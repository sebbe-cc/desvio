def parse_manifest [] {
    # A remote can itself contain a slash. Match the longest prefix first.
    let remotes = gitr remote | lines | sort-by -r {|name| $name | str length }
    open --raw $env.DESVIO_MANIFEST | lines | each {|raw|
        let parts = $raw | split row -n 2 '#' | str trim
        let name = $parts.0
        if $name != '' {
            let remote = $remotes | where {|r| $name | str starts-with $"($r)/" } | get -o 0
            {name: $name note: ($parts.1? | default '') remote: $remote}
        }
    }
}

def fetch_remotes [topics] {
    let remotes = [$env.DESVIO_REMOTE] | append ($topics | each { $in.remote }) | uniq
    mut failed = []
    for r in $remotes {
        log $"fetching ($r)"
        let ok = try { gitr fetch $r --prune; true } catch { false }
        if not $ok {
            if $r == $env.DESVIO_REMOTE {
                die $"cannot fetch '($r)'. Check the URL, network and credentials:
    git -C ($env.DESVIO_REPO) fetch ($r)"
            }
            warn $"cannot fetch '($r)' — building on the refs from the last successful fetch"
            $failed = $failed | append $r
        }
    }
    $failed
}

def commit_oid [ref] {
    let result = gitr rev-parse --verify --quiet --end-of-options $"($ref)^{commit}" | complete
    if $result.exit_code == 0 { $result.stdout | str trim }
}

def resolve_topic [topic] {
    let name = $topic.name
    # A tag must never shadow a local or remote branch.
    let local = commit_oid $"refs/heads/($name)"
    if $local != null { return {oid: $local local: true} }
    let dest = $"refs/remotes/($name)"
    mut oid = commit_oid $dest
    if $oid == null and $topic.remote != null {
        let rest = $name | str replace $"($topic.remote)/" ''
        # Try restricted refspecs and forge refs such as pull/123/head.
        for src in [$"refs/heads/($rest)" $"refs/($rest)"] {
            if (gitr fetch --quiet $topic.remote $"+($src):($dest)" | complete).exit_code == 0 {
                $oid = commit_oid $dest
                break
            }
        }
    }
    {oid: $oid local: false}
}

def resolve_manifest [topics failed] {
    let resolved = $topics | each {|topic|
        let ref = resolve_topic $topic
        $topic | merge {oid: $ref.oid stale: (not $ref.local and $topic.remote in $failed)}
    }
    let missing = $resolved | where oid == null
    if ($missing | is-not-empty) {
        let advice = $missing | each {|t|
            let name = $t.name
            if $t.remote != null {
                let rest = $name | str replace $"($t.remote)/" ''
                $"    ($name)\n      remote ($t.remote) exists, but has no ($rest). Check git -C ($env.DESVIO_REPO) ls-remote ($t.remote)"
            } else {
                let remote = $name | split row '/' | first
                let hint = if '/' in $name { $"\n      a remote branch: git -C ($env.DESVIO_REPO) remote add ($remote) <url>" } else { '' }
                $"    ($name)\n      no local branch by that name($hint)\n      a local branch: git -C ($env.DESVIO_REPO) branch ($name) <start-point>"
            }
        }
        die $"($env.DESVIO_MANIFEST) names (plural ($missing | length) branch) that does not exist in ($env.DESVIO_REPO):
($advice | str join (char nl))
  Nothing was built. Comment a line out with '#' to sit it out for one build."
    }
    $resolved
}

def build_guards [] {
    if (gitw rev-parse -q --verify MERGE_HEAD | complete).exit_code == 0 or (gitw ls-files -u | is-not-empty) {
        die $"a merge is in progress at ($env.DESVIO_WORKTREE). Finish it:
    cd ($env.DESVIO_WORKTREE)
    git status
    ^$env.EDITOR <files>
    git add -A
    git commit --no-edit
  Then re-run to replay the recorded resolution. To give up instead: desvio abort"
    }
    if (gitw status --porcelain | is-not-empty) {
        warn 'build tree has local changes — discarding them (never edit in here)'
        gitw reset --hard --quiet
        clean_tree
    }
}

def no_merge [topic base previous] {
    let tip = $"(short $topic.oid) ($topic.subject)"
    let name = $topic.name
    if (gitw merge-base --is-ancestor $topic.oid $base | complete).exit_code == 0 {
        let history = (gitr reflog show --format=%H $"refs/heads/($name)" | complete).stdout | lines | uniq
        if ($history | length) == 1 {
            step_warn $"($name) — contributed NOTHING: it has no commits of its own.
  Its tip is a commit on ($env.DESVIO_BASE): ($tip)
  Look for uncommitted work in its worktree BEFORE you drop the manifest line."
            return {how: 'no commits' why: $"its tip is ($env.DESVIO_BASE)'s own ($tip)"}
        }
        step_warn $"($name) — contributed NOTHING: its commits are already in ($env.DESVIO_BASE), up to ($tip)"
        return {how: 'already upstream' why: $"its own commits are in ($env.DESVIO_BASE), up to ($tip)"}
    }
    for prev in $previous {
        if $prev.how != 'unresolved' and (gitw merge-base --is-ancestor $topic.oid $prev.oid | complete).exit_code == 0 {
            step_warn $"($name) — contributed NOTHING: '($prev.name)' is merged above it and already contains its tip ($tip)"
            return {how: 'already merged' why: $"($prev.name), earlier in the manifest, already contains it"}
        }
    }
    {how: 'already merged' why: $"something merged above it already contains ($tip)"}
}

def merge_topic [topic base previous opts] {
    let name = $topic.name
    let before = gitw rev-parse HEAD | str trim
    let forget = $name in $opts.forget
    let rr = if $forget {
        step $"($name) — --forget: ignoring any recorded resolution"
        ['-c' 'rerere.enabled=false']
    } else { [] }
    mut result = $topic | merge {
        subject: (gitw log -1 --format=%s $topic.oid | str trim --right)
        how: clean files: 0 merge: null suspect: '' why: '' decision: ''
    }
    let clean = try {
        gitw ...$rr merge --no-ff --no-edit -m $"merge ($name) into ($env.DESVIO_BRANCH)" $topic.oid
        true
    } catch { false }
    if not $clean {
        if (gitw ls-files -u | is-empty) {
            if (gitw rev-parse -q --verify MERGE_HEAD | complete).exit_code != 0 {
                die $"merge of '($name)' failed without conflicts — inspect ($env.DESVIO_WORKTREE)"
            }
            assert_no_markers $name
            gitw commit --no-edit -q
            $result.how = 'rerere'
            step $"($name) — conflict replayed from rerere"
        } else {
            let resolution = resolve_merge $result $opts $forget
            $result = $result | merge $resolution
            if $result.how == unresolved { return $result }
        }
    }
    let after = gitw rev-parse HEAD | str trim
    if $before == $after { return ($result | merge (no_merge $result $base $previous)) }
    $result.merge = $after
    $result.files = gitw diff --name-only -z $before $after | nul_paths | length
    if $result.files == 0 {
        $result.why = 'every change in it is already in the build, under different commits — a squash or rebase upstream looks like this'
        step_warn $"($name) → no changes: it merged, and not one file differs"
    } else {
        step $"($name) → (plural $result.files file)"
    }
    $result
}

def assemble [topics base opts] {
    gitw checkout -q -B $env.DESVIO_BRANCH $base
    mut results = []
    for entry in ($topics | enumerate) {
        $env.DESVIO_STEP = $"[($entry.index + 1)/($topics | length)] "
        let result = merge_topic $entry.item $base $results $opts
        $results = $results | append $result
    }
    let dead = $results | where how in ['already merged' 'already upstream'] | each { $in.name }
    let empty = $results | where how == 'no commits' | each { $in.name }
    if ($dead | is-not-empty) { warn $"dead manifest lines: ($dead | str join ' ')" }
    if ($empty | is-not-empty) {
        warn $"branches with no commits at all: ($empty | str join ' ')
  Keep the manifest lines. Check each branch's worktree for uncommitted work."
    }
    $results
}

def summary_line [t] {
    let files = plural $t.files file
    let stat = match $t.how {
        'already upstream' => 'already upstream — drop this manifest line'
        'no commits' => 'nothing was ever committed to this branch'
        'already merged' => 'contributed nothing — a branch above it already has it'
        unresolved => 'left out — conflict unresolved'
        _ if $t.files == 0 => 'no changes — nothing in this branch is missing from the build'
        _ if $t.suspect != '' => $"($files) · auto-resolved, and the resolver was NOT sure"
        auto-resolved => $"($files) · conflict auto-resolved"
        rerere => $"($files) · conflict replayed from rerere"
        decided => $"($files) · delete/modify decided"
        decided-cached => $"($files) · delete/modify replayed from the decision cache"
        _ => $files
    }
    let mark = if $t.how == unresolved { paint red_bold '✗' } else if $t.files == 0 {
        paint yellow_bold '○'
    } else if $t.suspect != '' { paint yellow_bold '!' } else { paint green_bold '●' }
    let label = if $t.note == '' { $t.name } else { $"($t.name | fill -w 38) # ($t.note)" }
    print $"   ($mark) ($label)\n       ($t.subject)\n       ($stat)"
    for line in [$t.decision $t.why $t.suspect] { if $line != '' { print $"       ($line)" } }
    if $t.suspect != '' { print $"       (resolver_log $t.name)" }
    if $t.stale { warn $"       STALE — ($t.remote) could not be fetched this build" }
}

def summary [base results gated] {
    let stat = gitw diff --shortstat $base.oid HEAD | str trim | default -e 'no changes over the base'
    rule
    print $" (paint green_bold $'($env.DESVIO_NAME) is ready')   ($base.started)"
    rule
    print $"\n starting from\n   ($base.ref | fill -w 14) (short $base.oid)  ($base.subject)\n                  committed ($base.when)"
    if $base.behind != '0' { print $"                  pinned — ($env.DESVIO_BASE) has (plural $base.behind commit) you do NOT have" }
    print $"\n your version adds   ($stat)"
    if ($results | is-empty) { print '   nothing — plain upstream, no branches in the manifest' }
    for t in $results { summary_line $t }
    print $"\n built as\n   ($env.DESVIO_BRANCH | fill -w 14) (short (gitw rev-parse HEAD))\n                  ($env.DESVIO_WORKTREE)\n                  ($gated)"
    rule
    if (has_hook desvio_next_steps) { desvio_next_steps }
}

def build [opts] {
    let ref = $opts.base | default -e $env.DESVIO_BASE
    let started = date now | format date '%Y-%m-%d %H:%M'
    $env.LEFTHOOK = '0'
    $env.HUSKY = '0'
    $env.PRE_COMMIT_ALLOW_NO_CONFIG = '1'
    gitr config rerere.enabled "true"
    gitr config rerere.autoupdate "true"
    let manifest = parse_manifest
    let failed = fetch_remotes $manifest
    let base = commit_oid $ref
    if $base == null {
        die $"cannot resolve '($ref)' to a commit. Remote branches need the '($env.DESVIO_REMOTE)/' prefix.
  For a new tag: git -C ($env.DESVIO_REPO) fetch ($env.DESVIO_REMOTE) --tags"
    }
    if (registered) {
        assert_worktree_ours
    } else {
        log $"creating build worktree at ($env.DESVIO_WORKTREE)"
        gitr worktree add -B $env.DESVIO_BRANCH $env.DESVIO_WORKTREE $base
    }
    if (has_hook desvio_preflight) { desvio_preflight }
    build_guards
    let topics = resolve_manifest $manifest $failed
    let subject = gitr log -1 --format=%s $base | str trim --right
    let when = gitr log -1 --format=%cr $base | str trim
    let behind = (gitr rev-list --count $"($base)..($env.DESVIO_BASE)" | complete).stdout | str trim | default -e '?'
    log $"building ($env.DESVIO_BRANCH) on ($ref) @ (short $base)"
    print $"       ($subject)  \(($when)\)"
    if $behind != '0' { warn $"pinned base — ($env.DESVIO_BASE) is (plural $behind commit) ahead of it" }
    if ($topics | is-empty) { warn $"manifest lists no branches — building plain ($ref)" }
    for t in ($topics | enumerate) { print $"  ($t.index + 1)   ($t.item.name | fill -w 38) (short $t.item.oid)" }

    let results = assemble $topics $base $opts
    if $opts.assemble {
        log '--assemble-only — assembled, skipping install and gate.'
    } else {
        if not (has_hook desvio_install) { warn 'no desvio_install hook — skipping dependency install' }
        let hooks = [desvio_install desvio_seed desvio_build desvio_verify] | where {|h| has_hook $h }
        for hook in $hooks {
            if $hook == desvio_verify { log 'gate: desvio_verify' }
            let status = run_gate [$hook]
            if $status != 0 {
                build_failed $hook $status $base $results $opts.bisect
                exit $status
            }
        }
        let gated = if 'desvio_verify' in $hooks { 'gate passed: desvio_verify' } else {
            warn 'no desvio_verify hook — this build was not verified. Textual merges can still be semantically broken.'
            'no gate configured — nothing verified this build'
        }
        summary {ref: $ref oid: $base subject: $subject when: $when behind: $behind started: $started} $results $gated
    }
    let omitted = $results | where how == unresolved | each { $in.name }
    if ($omitted | is-not-empty) { warn $"left out of this build: ($omitted | str join ' ')"; exit 1 }
}
