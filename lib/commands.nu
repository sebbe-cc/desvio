source common.nu
source usage.nu

def build_options [args] {
    mut opts = {base: '', assemble: false, resolve: true, keep: false, bisect: '', forget: []}
    mut forget = false
    for arg in $args {
        if $forget {
            $opts.forget = $opts.forget | append $arg
            $forget = false
            continue
        }
        match $arg {
            '--assemble-only' => { $opts.assemble = true }
            '--no-resolve' => { $opts.resolve = false }
            '--keep-going' => { $opts.keep = true }
            '--bisect-gate' => { $opts.bisect = '1' }
            '--no-bisect-gate' => { $opts.bisect = '0' }
            '--forget' => { $forget = true }
            '-h' | '--help' => { usage build; exit 0 }
            _ => {
                if ($arg | str starts-with '-') { die $"unknown option: ($arg)" }
                if $opts.base != '' { die $"more than one base given: '($opts.base)' and '($arg)'" }
                $opts.base = $arg
            }
        }
    }
    if $forget { die '--forget needs a branch name' }
    $opts
}

def acquire_lock [dir] {
    if (^mkdir $dir | complete).exit_code != 0 {
        if ($dir | path type) != dir { die $"cannot create the build lock at ($dir)" }
        let pid = try { open --raw ($dir | path join pid) | str trim } catch { '' }
        if $pid =~ '^[1-9]\d*$' and (^kill -0 $pid | complete).exit_code == 0 {
            die $"another desvio build is already running \(pid ($pid)\). Wait for it to finish."
        }
        warn $"stale build lock from pid ($pid | default -e unknown) — reclaiming it"
        rm -f ($dir | path join pid)
        ^rmdir $dir
        ^mkdir $dir
    }
    $nu.pid | into string | save ($dir | path join pid)
}

def registered [] {
    $"worktree ($env.DESVIO_WORKTREE)" in (gitr worktree list --porcelain -z | nul_paths)
}

def assert_worktree_ours [] {
    let tree = $env.DESVIO_WORKTREE
    if $tree == (gitr rev-parse --show-toplevel | str trim --right | path expand) {
        die $"DESVIO_WORKTREE points at the upstream checkout itself: ($tree)
  This tree is disposable. Set DESVIO_WORKTREE to a separate directory."
    }
    let branch = (gitw symbolic-ref -q --short HEAD | complete).stdout | str trim | default -e 'a detached HEAD'
    if $branch != $env.DESVIO_BRANCH {
        die $"the worktree at ($tree) is on '($branch)', not the integration branch '($env.DESVIO_BRANCH)'.
  If this really is a stale desvio tree, remove it:
    git -C ($env.DESVIO_REPO) worktree remove --force ($tree)"
    }
}

def abort_merge [] {
    if not (registered) { log $"no build tree at ($env.DESVIO_WORKTREE) — nothing to abort"; return }
    assert_worktree_ours
    let merging = (gitw rev-parse -q --verify MERGE_HEAD | complete).stdout | str trim
    if $merging == '' {
        if (gitw ls-files -u | is-not-empty) {
            gitw reset -q --hard HEAD
            log 'no merge was in progress, but the index had conflicts left in it — reset'
        } else {
            log $"no merge in progress at ($env.DESVIO_WORKTREE) — nothing to abort"
        }
        return
    }
    let message = gitw rev-parse --git-path MERGE_MSG | str trim
    let line = try { open --raw ($env.DESVIO_WORKTREE | path join $message) | lines | first } catch { '' }
    let suffix = $" into ($env.DESVIO_BRANCH)"
    let topic = if ($line | str starts-with 'merge ') and ($line | str ends-with $suffix) {
        $line | str substring 6.. | str replace $suffix ''
    } else { '' }
    gitw merge --abort
    if $topic == '' {
        log $"aborted the merge of (short $merging)  (gitw log -1 --format=%s $merging)"
    } else {
        log $"aborted the merge of ($topic) \((short $merging)\)"
        print $"       comment it out of config.desvio.manifest or rebase it before rebuilding"
    }
    print '       the build tree is back on the last merge that succeeded'
}

source resolve.nu
source bisect.nu
source build.nu

def desvio [action args] {
    $env.DESVIO_ROOT = $env.PWD
    $env.DESVIO_VERSION = '0.1.0'
    try {
        if $action in [build abort] and $args.0? in ['-h' '--help'] { usage $action; return }
        if $action == abort and ($args | is-not-empty) { die "abort takes no arguments" }
        let opts = if $action == build { build_options $args }
        configure
        if $action not-in [build abort] {
            let cmd = $env.DESVIO_TASKS | get $action
            if ($env.DESVIO_WORKTREE | path type) != dir { die "No worktree yet. Build it with nix run .#desvio-build first." }
            cd $env.DESVIO_WORKTREE
            exec $cmd.0 ...($cmd | skip) ...$args
        }
        let lock = $env.DESVIO_STATE | path join build.lock
        acquire_lock $lock
        try {
            if $action == abort { abort_merge } else { build $opts }
        } finally {
            rm -f ($lock | path join pid)
            ^rmdir $lock
        }
    } catch {|err|
        if ($err.msg | str starts-with '[desvio]') {
            print -e $err.msg
        } else {
            print -e $err.rendered
        }
        exit ($err.exit_code? | default 1)
    }
}
