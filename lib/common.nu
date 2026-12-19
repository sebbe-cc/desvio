def paint [color text] {
    if (is-terminal --stdout) { $"(ansi $color)($text)(ansi reset)" } else { $text }
}

def log [msg] { print $"\n(paint blue_bold '[desvio]') ($msg)" }
def warn [msg] { print $"(paint yellow_bold '[desvio]') ($msg)" }
def die [msg] { error make -u $"[desvio] ERROR: ($msg)" }
def step [msg] { log $"  ($env.DESVIO_STEP? | default '')($msg)" }
def step_warn [msg] { warn $"  ($env.DESVIO_STEP? | default '')($msg)" }
def rule [] { print (paint dark_gray '────────────────────────────────────────────────────────────────────────') }
def short [oid] { $oid | str substring 0..<9 }
def plural [n noun] {
    let suffix = if $n == 1 { '' } else if $noun =~ '(ch|sh|s|x|z)$' { 'es' } else { 's' }
    $"($n) ($noun)($suffix)"
}

def --wrapped gitr [...args: string] { ^git -C $env.DESVIO_REPO ...$args }
def --wrapped gitw [...args: string] { ^git -C $env.DESVIO_WORKTREE ...$args }

def nul_paths [] { $in | split row (char nul) | where {|p| $p != '' } }

def root_relative [file] {
    if ($file | str starts-with '~/') { return ($file | path expand --no-symlink) }
    $env.DESVIO_ROOT | path join $file | path expand --no-symlink
}

def default_base [] {
    let remote = $env.DESVIO_REMOTE
    let head = gitr symbolic-ref --quiet $"refs/remotes/($remote)/HEAD" | complete
    if $head.exit_code == 0 { return ($head.stdout | str trim | str replace 'refs/remotes/' '') }
    for name in [master main trunk] {
        let ref = $"($remote)/($name)"
        if (gitr rev-parse --verify --quiet $"refs/remotes/($ref)" | complete).exit_code == 0 { return $ref }
    }
    die $"cannot work out the default branch of '($remote)'.
  Set config.desvio.base, or run:
    git -C ($env.DESVIO_REPO) remote set-head ($remote) --auto"
}

def --env configure [] {
    if ($env.DESVIO_REPO? | is-empty) { die "Set config.desvio.repo to a live checkout" }
    $env.DESVIO_REPO = root_relative $env.DESVIO_REPO
    if (gitr rev-parse --git-dir | complete).exit_code != 0 {
        die $"DESVIO_REPO is not a git checkout: ($env.DESVIO_REPO)"
    }

    $env.DESVIO_REMOTE = $env.DESVIO_REMOTE? | default -e origin
    $env.DESVIO_BRANCH = $env.DESVIO_BRANCH? | default -e desvio
    $env.DESVIO_NAME = $env.DESVIO_NAME? | default -e $env.DESVIO_BRANCH
    $env.DESVIO_STATE = root_relative ($env.DESVIO_STATE? | default -e state)
    $env.DESVIO_MANIFEST = root_relative ($env.DESVIO_MANIFEST? | default -e manifest.txt)
    # Git registers the physical path, including when a parent is a symlink.
    let tree = root_relative ($env.DESVIO_WORKTREE? | default -e build-tree)
    $env.DESVIO_WORKTREE = $tree | path dirname | path expand | path join ($tree | path basename) | path expand
    $env.DESVIO_AUTO_RESOLVE = $env.DESVIO_AUTO_RESOLVE? | default -e '1' | into string
    $env.DESVIO_RESOLVER_MODEL = $env.DESVIO_RESOLVER_MODEL? | default -e opus
    $env.DESVIO_RESOLVER_EFFORT = $env.DESVIO_RESOLVER_EFFORT? | default -e high
    if ($env.DESVIO_BASE? | is-empty) { $env.DESVIO_BASE = default_base }
    if ($env.DESVIO_MANIFEST | path expand | path type) != file { die $"no manifest at ($env.DESVIO_MANIFEST)" }
    mkdir $env.DESVIO_STATE
}

def has_hook [name] { $name in $env.DESVIO_HOOKS }

def run_hook [name ...args: string] {
    let cmd = $env.DESVIO_HOOKS | get $name
    cd $env.DESVIO_WORKTREE
    ^$cmd.0 ...($cmd | skip) ...$args
}

def resolver_log [topic path?: string] {
    let name = if $path == null { $topic } else { $"($topic)--($path)" }
    $env.DESVIO_STATE | path join $"resolve-($name | str replace -a '/' '-').log"
}

def clean_tree [] {
    let extra = $env.DESVIO_CLEAN_KEEP? | default '' | split row -r '\s+' | compact --empty
    gitw clean -fdq ...$extra
}
