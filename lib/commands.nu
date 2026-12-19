def run_tasks [args] {
    cd ($env.DESVIO_CONFIG_FILE | path dirname)
    let names = $args | take while {|arg| not ($arg | str starts-with '-') }
    let count = $names | length
    let tail = $args | skip $count
    let params = if $tail.0? == '--' { $tail | skip } else { $tail }
    let tasks = ls | where {|f| $f.name =~ '\.(nu|sh)$' and ($f.name | path expand | path type) == file }
        | each {|f| {name: ($f.name | path parse).stem, script: ($f.name | path expand --no-symlink), executable: ((^test -x $f.name | complete).exit_code == 0)} }
        | sort-by script | uniq-by name
    let list = $tasks | each {|t| if $t.executable { $t.name } else { $"($t.name) \(not executable\)" } }

    if $count == 0 {
        if ($params | is-not-empty) { die $"unknown option: ($params.0)  \(try: desvio help run\)" }
        if ($tasks | is-empty) {
            die $"no tasks next to ($env.DESVIO_CONFIG_FILE).
  A task is an executable <name>.nu in that directory. See: desvio help run"
        }
        print $"\ntasks next to ($env.DESVIO_CONFIG_FILE):\n"
        for name in $list { print $"  desvio run ($name)" }
        exit 2
    }
    if $count > 1 and ($params | is-not-empty) {
        die $"arguments belong to one task, and you named ($count): ($names | str join ' ')"
    }

    # Validate the whole chain before starting its first task.
    let scripts = $names | each {|name|
        if '/' in $name or $name in ['.' '..'] { die $"'($name)' is a path, and run takes a bare name" }
        let task = $tasks | where name == $name | get -o 0
        if $task == null {
            let hint = if ($list | is-empty) { '' } else { $"\n  There is:\n    ($list | str join "\n    ")" }
            die $"no task '($name)' — nothing at ($env.PWD)/($name).nu($hint)"
        }
        if not $task.executable { die $"($task.script) is not executable: chmod +x ($task.script)" }
        $task.script
    }
    for item in ($scripts | enumerate) {
        let i = $item.index
        let script = $item.item
        let suffix = if $count > 1 { $"  \(($i + 1)/($count)\)" } else { $" ($params | str join ' ')" }
        log $"run ($names | get $i)($suffix)"
        if $i + 1 == $count { exec $script ...$params }
        try { ^$script } catch {|err|
            die $"task '($names | get $i)' failed \(exit ($err.exit_code? | default 1)\) — stopped before ($names | get ($i + 1))"
        }
    }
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
        print $"       comment it out of ($env.DESVIO_MANIFEST) or rebase it before rebuilding"
    }
    print '       the build tree is back on the last merge that succeeded'
}

source resolve.nu
source bisect.nu
source build.nu

let request = $env.DESVIO_ARGS | from json
hide-env DESVIO_ARGS
try {
    configure
    if $request.command == run {
        run_tasks $request.options
    } else {
        let lock = $env.DESVIO_STATE | path join build.lock
        acquire_lock $lock
        try {
            if $request.command == abort { abort_merge } else { build $request.options }
        } finally {
            rm -f ($lock | path join pid)
            ^rmdir $lock
        }
    }
} catch {|err|
    # Keep recovery commands copyable even on narrow terminals.
    if ($err.msg | str starts-with '[desvio]') {
        print -e $err.msg
    } else {
        print -e $err.rendered
    }
    exit ($err.exit_code? | default 1)
}
