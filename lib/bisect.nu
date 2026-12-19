def run_gate [hooks logfile?: string] {
    cd $env.DESVIO_WORKTREE
    if $logfile != null { '' | save -f $logfile }
    try {
        for hook in $hooks {
            let cmd = $env.DESVIO_HOOKS | get $hook
            if $logfile == null {
                ^$cmd.0 ...($cmd | skip)
            } else {
                ^$cmd.0 ...($cmd | skip) out+err>> $logfile
            }
        }
        0
    } catch {|err|
        if $err.exit_code? == null { error make $err }
        $err.exit_code
    }
}

def bisect_log [k oid] { $env.DESVIO_STATE | path join $"bisect-($k)-(short $oid).log" }

def checkout_probe [oid] {
    # Never reset the integration ref while moving through the merge chain.
    gitw checkout -q --detach
    gitw reset -q --hard $oid
    clean_tree
}

def probe [oid label k hooks] {
    let file = bisect_log $k $oid
    print $"       ($label | fill -w 34) (short $oid)"
    checkout_probe $oid
    let status = run_gate $hooks $file
    if $status == 0 { print '         passed' } else { print $"         failed \(($status)\)   ($file)" }
    $status
}

def solo_probe [base topic hooks] {
    checkout_probe $base
    let merge = gitw -c rerere.enabled=false merge --no-ff --no-edit -m $"desvio solo probe: ($topic.name)" $topic.oid | complete
    if $merge.exit_code != 0 {
        gitw merge --abort | complete | ignore
        return 'conflicted'
    }
    let status = probe (gitw rev-parse HEAD | str trim) $"($topic.name) alone on the base" solo $hooks
    if $status == 0 { 'together' } else { 'alone' }
}

def bisect_gate [base final topics quick verify] {
    let n = $topics | length
    let gate = if $quick { 'verifyQuick' } else { 'verify' }
    let hooks = [install seed build $gate] | where {|h| has_hook $h }
    let what = if $verify { 'the gate' } else { 'the build' }
    if $quick { print '       probing with verifyQuick' }
    mut confirmed = false
    if $quick and $verify {
        if (probe $final 'the full assembly' $n $hooks) == 0 {
            warn "cannot say which branch — nothing to bisect with
 verifyQuick PASSES on the very assembly that verify just failed.
 Widen the quick hook or drop it, then retry with nix run .#desvio-build -- --bisect-gate."
            return
        }
        $confirmed = true
    }
    if (probe $base 'the base, none of your branches' 0 $hooks) != 0 {
        warn $"no branch of yours broke ($what) — the base did
   (short $base)   (gitr log -1 --format=%s $base)
 Check upstream, the gate, and anything preserved by DESVIO_CLEAN_KEEP.
 Try an older base with nix run .#desvio-build -- ($env.DESVIO_BASE)~10."
        if $quick and $verify { warn 'A stricter verifyQuick can also cause this result.' }
        return
    }

    mut lo = 0
    mut hi = $n
    while $hi - $lo > 1 {
        let mid = ($lo + $hi) // 2
        let t = $topics | get ($mid - 1)
        if (probe $t.merge $"after ($t.name)" $mid $hooks) == 0 {
            $lo = $mid
        } else {
            $hi = $mid
            $confirmed = true
        }
    }
    if $n == 0 or (not $confirmed and (probe $final 'the full assembly again' $n $hooks) == 0) {
        warn $"cannot say which branch — the gate is not reproducible
 Every probe passed. Check for caches or state outside the commit.
 Probe logs: ($env.DESVIO_STATE)/bisect-*.log"
        return
    }

    let t = $topics | get ($hi - 1)
    let before = if $lo == 0 { $base } else { ($topics | get ($lo - 1)).merge }
    let label = if $lo == 0 { 'the base, none of your branches' } else { $"after (($topics | get ($lo - 1)).name)" }
    let solo = if $hi > 1 { solo_probe $base $t $hooks } else { 'alone' }
    rule
    print $" ($t.name) broke ($what)"
    rule
    print $"
 passes at
   (short $before)   ($lo) of ($n) · ($label)
 fails at
   (short $t.merge)   ($hi) of ($n) · after ($t.name)
               (bisect_log $hi $t.merge)

 the manifest line
   ($t.name) ($t.note)"
    match $solo {
        alone => {
            print $" It fails on its own too. Try rebasing it on the base.
   git -C ($env.DESVIO_REPO) rebase ($env.DESVIO_BASE) ($t.name)
   nix run .#desvio-build"
        }
        together => {
            print ' It PASSES on its own. The branch works in isolation, the combination is broken.'
            print ' Check the interaction with these earlier branches and their order:'
            for prev in ($topics | take $lo) { print $"   ($prev.name)" }
        }
        conflicted => { print ' desvio could not test it alone because it conflicts on the plain base.' }
    }
    print $"
 See what that merge did
   git -C ($env.DESVIO_REPO) diff (short $before) (short $t.merge)
 Or sit it out for one build by commenting the line:
   #($t.name)    # breaks ($what)

 Binary search found this break. There may be others."
}

def build_failed [hook status base results option] {
    let headline = match $hook {
        verify => 'the gate failed'
        build => 'the build failed'
        seed => 'the seed step failed'
        install => 'install failed'
    }
    rule
    print (paint red_bold $" ($headline) — this build is not usable")
    rule
    print $" ($hook) exited ($status). The tree is exactly as it failed:
   ($env.DESVIO_BRANCH)   ($env.DESVIO_WORKTREE)
 Fixes belong on the topic branch. The next build resets this tree."
    let suspects = $results | where suspect != ''
    if ($suspects | is-not-empty) {
        warn $"The resolver already flagged (plural ($suspects | length) branch) during assembly:"
        for t in $suspects { print $"   ($t.name)\n     ($t.suspect)\n     (resolver_log $t.name)" }
        print ' Start there. It is a lead and not a verdict.'
    }
    let topics = $results | where merge != null
    let n = $topics | length
    let runs = 3 + ([$n 1] | math max | math log 2 | math ceil)
    let mode = $option | default -e ($env.DESVIO_BISECT_GATE? | default ask) | into string
    let interactive = match ($env.DESVIO_INTERACTIVE? | default "" | into string) {
        '0' => false
        '1' => true
        _ => { (is-terminal -i) and (is-terminal -o) }
    }
    let quick = has_hook verifyQuick
    if not $quick and $mode != '1' {
        print ' Speed up probes by defining config.desvio.hooks.verifyQuick.'
    }
    mut search = $mode == '1'
    if $mode == ask and $interactive {
        print -n $"\n A bisect costs about ($runs) more gate runs. Bisect now? [Y/n] "
        # 'input' requires a TTY. Wrappers can also answer over a pipe.
        let reply = (^head -n 1 | complete).stdout
        $search = $reply != '' and ($reply | str trim | str lowercase) in ['' y yes]
    }
    if not $search { print "\n To find out which branch broke it, run\n   nix run .#desvio-build -- --bisect-gate"; return }

    let final = gitw rev-parse HEAD | str trim
    let started = date now
    log $"bisecting (plural $n branch) to find out which one — about ($runs) gate runs"
    try {
        bisect_gate $base $final $topics $quick ($hook == verify)
    } finally {
        checkout_probe $final
        gitw checkout -q $env.DESVIO_BRANCH
    }
    print $" The tree is back at the full assembly (short $final). Elapsed: ((date now) - $started)"
    rule
}
