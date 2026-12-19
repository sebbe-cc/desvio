const root = path self ../.. | path expand
const bin = path self driver.nu

# Keep real agents out even when a test fails to install its stub.
$env.PATH = $env.PATH | where {|dir| not ($dir | path join claude | path exists) }
let clean_path = $env.PATH
$env.PASS = 0
$env.FAIL = 0
$env.OUT = ''
$env.CURRENT = ''

def --env it [label] { $env.CURRENT = $label }

def --env check [ok label detail = ''] {
    if $ok {
        $env.PASS += 1
        print $"  ok    ($label)"
    } else {
        $env.FAIL += 1
        print $"  FAIL  ($env.CURRENT) — ($label)\n($detail)\n($env.OUT)"
    }
}

def --env assert_eq [expected actual label] {
    check (($expected | into string) == ($actual | into string)) $label $"expected: ($expected)\n     got: ($actual)"
}

def --env assert_contains [actual expected label] {
    check ($expected in $actual) $label $"expected to find: ($expected)"
}

def --env assert_not_contains [actual expected label] {
    check ($expected not-in $actual) $label $"should not contain: ($expected)"
}

def finish [] {
    print $"RESULT ($env.PASS) ($env.FAIL)"
    if $env.FAIL > 0 { exit 1 }
}

def --env --wrapped run_desvio [...args: string] {
    $env.OUT = ''
    let r = ^$nu.current-exe -n $bin ...$args out+err>| complete
    $env.OUT = $r.stdout
    $env.STATUS = $r.exit_code
}

def --env --wrapped run_desvio_answering [answer ...args: string] {
    let r = $"($answer)\n" | DESVIO_INTERACTIVE=1 ^$nu.current-exe -n $bin ...$args out+err>| complete
    $env.OUT = $r.stdout
    $env.STATUS = $r.exit_code
}

def --env --wrapped assert_dies_with [want ...args: string] {
    run_desvio ...$args
    check ($env.STATUS != 0 and $want in $env.OUT) $env.CURRENT $"expected failure containing: ($want)"
}

def --env fixture_new [] {
    $env.PATH = $clean_path
    # Inherited paths could redirect a fixture into a real checkout or app.
    hide-env -i ...($env | columns | where {|k| $k =~ '^(DESVIO_|PASEO_)' })
    $env.TEST_TMP = mktemp -d -t desvio-test.XXXXXX | path expand
    cd $env.TEST_TMP
    $env.HOME = $env.TEST_TMP | path join home
    $env.GIT_CONFIG_GLOBAL = $env.TEST_TMP | path join gitconfig
    $env.GIT_CONFIG_SYSTEM = '/dev/null'
    $env.GIT_AUTHOR_NAME = 'desvio-test'
    $env.GIT_AUTHOR_EMAIL = 'test@example.invalid'
    $env.GIT_COMMITTER_NAME = $env.GIT_AUTHOR_NAME
    $env.GIT_COMMITTER_EMAIL = $env.GIT_AUTHOR_EMAIL
    mkdir $env.HOME
    touch $env.GIT_CONFIG_GLOBAL
    $env.ORIGIN = $env.TEST_TMP | path join origin.git
    $env.SEED = $env.TEST_TMP | path join seed
    $env.REPO = $env.TEST_TMP | path join checkout
    $env.BUILD = $env.TEST_TMP | path join build
    $env.WORKTREE = $env.BUILD | path join build-tree
    ^git init -q --bare -b main $env.ORIGIN
    ^git init -q -b main $env.SEED
    do {
        cd $env.SEED
        "one\n" | save file.txt
        "shared\n" | save shared.txt
        ^git add -A
        ^git commit -qm "base: initial"
        "two\n" | save -a file.txt
        ^git commit -qam "base: second"
        ^git remote add origin $env.ORIGIN
        ^git push -q origin main
    }
    ^git clone -q $env.ORIGIN $env.REPO
    ^git -C $env.REPO remote set-head origin --auto out> /dev/null
}

def repo_append [file line] { $"($line)\n" | save -a ($env.REPO | path join $file) }

def upstream_commit [file line subject] {
    cd $env.SEED
    $"($line)\n" | save -a $file
    ^git add -A
    ^git commit -qm $subject
    ^git push -q origin main
}

def upstream_delete [file subject] {
    cd $env.SEED
    ^git rm -q $file
    ^git commit -qm $subject
    ^git push -q origin main
}

def topic_branch [name file line from = 'origin/main'] {
    cd $env.REPO
    ^git checkout -q -B $name $from
    repo_append $file $line
    ^git add -A
    ^git commit -qm $"($name): change ($file)"
    ^git checkout -q main
}

def topic_branch_delete [name file from = 'origin/main'] {
    cd $env.REPO
    ^git checkout -q -B $name $from
    ^git rm -q $file
    ^git commit -qm $"($name): delete ($file)"
    ^git checkout -q main
}

def topic_branch_rename [name file dest] {
    cd $env.REPO
    ^git checkout -q -B $name origin/main
    ^git mv $file $dest
    ^git commit -qm $"($name): move ($file) to ($dest)"
    ^git checkout -q main
}

def fork_path [remote] { $env.TEST_TMP | path join ($remote | str replace -a / -) }

def fork_remote [name] {
    let path = fork_path $name
    ^git clone -q --bare $env.ORIGIN $"($path).git"
    ^git clone -q $"($path).git" $"($path)-work"
    # Newer Git rejects adding a name prefixed by another remote, but reads it.
    ^git -C $env.REPO config $"remote.($name).url" $"($path).git"
    ^git -C $env.REPO config $"remote.($name).fetch" $"+refs/heads/*:refs/remotes/($name)/*"
}

def fork_branch [remote branch file line] {
    cd $"(fork_path $remote)-work"
    ^git fetch -q origin
    let ref = $"origin/($branch)"
    let start = if (^git rev-parse --verify --quiet $ref | complete).exit_code == 0 { $ref } else { 'origin/main' }
    ^git checkout -q -B $branch $start
    $"($line)\n" | save -a $file
    ^git add -A
    ^git commit -qm $"($branch): change ($file)"
    ^git push -q origin $branch
}

def fork_pr_ref [remote n file line] {
    cd $"(fork_path $remote)-work"
    ^git checkout -q -B $"pr-($n)" origin/main
    $"($line)\n" | save -a $file
    ^git add -A
    ^git commit -qm $"pr ($n): change ($file)"
    ^git push -q origin $"HEAD:refs/pull/($n)/head"
}

def fork_delete_branch [remote branch] { ^git -C $"(fork_path $remote)-work" push -q origin $":($branch)" }
def break_remote [name] { ^git -C $env.REPO remote set-url $name ($env.TEST_TMP | path join gone.git) }
def tree_has [file text] { $text in (open --raw ($env.WORKTREE | path join $file) | lines) }

def --env fixture_config [hooks: record = {} --resolve] {
    mkdir $env.BUILD
    $env.DESVIO_REPO = $env.REPO
    $env.DESVIO_BRANCH = 'integration'
    $env.DESVIO_NAME = 'test build'
    $env.DESVIO_AUTO_RESOLVE = if $resolve { '1' } else { '0' }
    $env.TEST_HOOKS = $hooks | items {|name body|
        let args = match $name {
            resolveConflict => 'topic subject'
            resolveDeletion => 'topic subject path class'
            _ => ''
        }
        let script = $env.BUILD | path join $"($name).nu"
        let common = $root | path join lib common.nu | to nuon
        $"source ($common)\ndef main [($args)] {\n($body)\n}\n" | save -f $script
        {name: $name, cmd: [$nu.current-exe -n $script]}
    } | reduce -f {} {|item hooks| $hooks | insert $item.name $item.cmd } | to json -r
    '' | save -f ($env.BUILD | path join manifest.txt)
}

def manifest [...names: string] {
    $names | append '' | str join (char nl) | save -f ($env.BUILD | path join manifest.txt)
}

def resolver_keep_both [extra = ''] {
    r#'
    for f in (gitw diff --name-only --diff-filter=U -z | nul_paths) {
        let path = $env.DESVIO_WORKTREE | path join $f
        let text = open --raw $path | str replace -arm "^(<<<<<<<.*|=======|>>>>>>>.*)\\n" ""
        $text | save -f $path
    }
    '# + $extra
}

def refs_of_topics [] {
    ^git -C $env.REPO for-each-ref '--format=%(refname) %(objectname)' refs/heads
        | lines | where {|r| not ($r | str starts-with 'refs/heads/integration ') } | sort | str join (char nl)
}

def --env fake_claude [behavior] {
    $env.FAKE_MODE = $behavior
    $env.ARGV_LOG = $env.TEST_TMP | path join claude-argv.txt
    $env.CALL_LOG = $env.TEST_TMP | path join claude-calls.txt
    $env.UPATHS_LOG = $env.TEST_TMP | path join claude-upaths.txt
    touch $env.ARGV_LOG $env.CALL_LOG $env.UPATHS_LOG
    let dir = $env.TEST_TMP | path join fakebin
    mkdir $dir
    let stub = $dir | path join claude
    open -r ($root | path join tests lib claude.nu)
        | str replace '#!/usr/bin/env -S nu' $"#!($nu.current-exe)"
        | save -f $stub
    ^chmod +x $stub
    $env.PATH = $clean_path | prepend $dir
}

def --env unfake_claude [] { $env.PATH = $clean_path }

def --env assert_argv [flag value label] {
    let args = open --raw $env.ARGV_LOG | from json
    check ([$flag $value] in ($args | window 2)) $label $"expected ($flag) ($value) in ($args | to nuon)"
}
