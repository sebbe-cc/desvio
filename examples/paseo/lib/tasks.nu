source process.nu

def die [message] { error make -u $"[paseo] ERROR: ($message)" }
def log [message] { print $"[paseo] ($message)" }

def --env load_settings [] {
    if ($env.DESVIO_WORKTREE? | is-empty) { die "run this task with desvio run" }
    let dir = $env.DESVIO_CONFIG_FILE | path dirname
    let file = $env.PASEO_CONF? | default ($dir | path join paseo.conf)
    if ($file | path exists) {
        let program = 'source ' + ($file | path expand | to nuon) + '
            let other = $env | columns | where {|key| $key !~ "^PASEO_" }
            $env | reject ...$other | to json -r'
        load-env (^$nu.current-exe -n -c $program | from json)
    }
    $env.PASEO_REAL_HOME = $env.PASEO_REAL_HOME? | default -e ($env.HOME | path join .paseo)
}

def product_name [] {
    let name = $env.PASEO_PRODUCT_NAME? | default Paseo
    # This name becomes the target of recursive bundle replacement.
    if $name =~ '^$|^\.$|^-|/|\.\.' { die $"invalid PASEO_PRODUCT_NAME: '($name)'" }
    $name
}

def show_agents [cli] {
    let live = try {
        (PASEO_HOME=$env.PASEO_REAL_HOME ^$cli ls -g --json | complete).stdout | from json | where status == running | collect
    } catch { [] }
    if ($live | is-empty) { return }
    log 'These live agents will be terminated:'
    for row in $live {
        let name = $row.name? | default '' | str substring -g 0..<46 | fill -w 46
        print $"  ($row.shortId? | default '' | fill -w 9) ($name) ($row.cwd? | default '')"
    }
    log 'Conversations resume on the next prompt. A turn running RIGHT NOW is lost.'
    log 'If one of them is the agent reading this, run this from a terminal instead.'
}

def confirm [prompt] {
    print -n $"($prompt) [y/N] "
    if (^head -n 1 | complete).stdout !~ '^[yY]' { die 'cancelled — nothing was stopped' }
}

def desktop_settings [built_in] {
    {
        settings: {
            releaseChannel: stable
            daemon: {manageBuiltInDaemon: $built_in keepRunningAfterQuit: true}
        }
        migrations: {legacyRendererSettingsImported: true daemonStopOnQuitDefaultApplied: true}
    }
}
