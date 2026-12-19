# Commands shared by desvio and the hooks in desvio.conf.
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
def --wrapped in_tree [command: string ...args: string] {
    cd $env.DESVIO_WORKTREE
    ^$command ...$args
}

def nul_paths [] { $in | split row (char nul) | where {|p| $p != '' } }

def find_config [] {
    let file = $env.DESVIO_CONFIG? | default ''
    if $file != '' {
        if ($file | path expand | path type) != file { die $"no config at $DESVIO_CONFIG: ($file)" }
        return ($file | path expand --no-symlink)
    }
    for dir in [$env.PWD $env.DESVIO_HOME] {
        let path = $dir | path join desvio.conf
        if ($path | path expand | path type) == file { return ($path | path expand --no-symlink) }
    }
    die $"no desvio.conf found.
  Looked for: $DESVIO_CONFIG, ./desvio.conf, ($env.DESVIO_HOME)/desvio.conf
  Write one with: desvio init
  Or point at one: desvio --config /path/to/desvio.conf build"
}

def config_relative [file] {
    if ($file | str starts-with '~/') { return ($file | path expand --no-symlink) }
    $env.DESVIO_CONFIG_FILE | path dirname | path join $file | path expand --no-symlink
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
  Set DESVIO_BASE in ($env.DESVIO_CONFIG_FILE), or run:
    git -C ($env.DESVIO_REPO) remote set-head ($remote) --auto"
}

def --env configure [] {
    if ($env.DESVIO_REPO? | is-empty) { die $"DESVIO_REPO is not set in ($env.DESVIO_CONFIG_FILE)" }
    $env.DESVIO_REPO = config_relative $env.DESVIO_REPO
    if (gitr rev-parse --git-dir | complete).exit_code != 0 {
        die $"DESVIO_REPO is not a git checkout: ($env.DESVIO_REPO)"
    }

    $env.DESVIO_REMOTE = $env.DESVIO_REMOTE? | default -e origin
    $env.DESVIO_BRANCH = $env.DESVIO_BRANCH? | default -e desvio
    $env.DESVIO_NAME = $env.DESVIO_NAME? | default -e $env.DESVIO_BRANCH
    $env.DESVIO_STATE = config_relative ($env.DESVIO_STATE? | default -e state)
    $env.DESVIO_MANIFEST = config_relative ($env.DESVIO_MANIFEST? | default -e manifest.txt)
    # Git registers the physical path, including when a parent is a symlink.
    let tree = config_relative ($env.DESVIO_WORKTREE? | default -e build-tree)
    $env.DESVIO_WORKTREE = $tree | path dirname | path expand | path join ($tree | path basename) | path expand
    $env.DESVIO_AUTO_RESOLVE = $env.DESVIO_AUTO_RESOLVE? | default -e '1' | into string
    $env.DESVIO_RESOLVER_MODEL = $env.DESVIO_RESOLVER_MODEL? | default -e opus
    $env.DESVIO_RESOLVER_EFFORT = $env.DESVIO_RESOLVER_EFFORT? | default -e high
    if ($env.DESVIO_BASE? | is-empty) { $env.DESVIO_BASE = default_base }
    if ($env.DESVIO_MANIFEST | path expand | path type) != file { die $"no manifest at ($env.DESVIO_MANIFEST)" }
    mkdir $env.DESVIO_STATE
}

# Include name and presence so a missing input differs from an empty file.
def stamp_digest [files] {
    cd $env.DESVIO_WORKTREE
    let inputs = $files | each {|f|
        let hash = if ($f | path expand | path type) == file {
            open --raw $f | ^git hash-object --stdin | str trim
        } else { 'absent' }
        $"($f)(char nul)($hash)(char nul)"
    }
    $inputs | str join | ^git hash-object --stdin | str trim
}

def stamp_changed [name ...files: string] {
    let file = $env.DESVIO_STATE | path join $"stamp-($name)"
    not ($file | path exists) or (open --raw $file | str trim) != (stamp_digest $files)
}

def stamp_write [name ...files: string] {
    $"(stamp_digest $files)\n" | save -f ($env.DESVIO_STATE | path join $"stamp-($name)")
}

def resolver_log [topic path?: string] {
    let name = if $path == null { $topic } else { $"($topic)--($path)" }
    $env.DESVIO_STATE | path join $"resolve-($name | str replace -a '/' '-').log"
}

def has_hook [name] { (which $name | where type == custom | is-not-empty) }

def clean_tree [] {
    let extra = $env.DESVIO_CLEAN_KEEP? | default '' | split row -r '\s+' | compact --empty
    gitw clean -fdq ...$extra
}
