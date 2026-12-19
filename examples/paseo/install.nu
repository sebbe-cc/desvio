#!/usr/bin/env -S nu -n
source lib/tasks.nu

def check_running [dest tree home] {
    if (ps -l | compact command | any {|p| $"($dest)/Contents/MacOS/Paseo" in $p.command }) {
        die $"($dest) is running. Quit it before replacing the bundle."
    }
    let pid = daemon_pid $home
    if $pid != null {
        let files = ^lsof -a -p $pid -d txt -Fn | complete
        if $files.exit_code != 0 { die $"cannot check the daemon at pid ($pid). Stop it with nix run .#desvio-stop first." }
        if $"($dest)/" in $files.stdout {
            die $"the daemon this app installed \(pid ($pid)\) is still running from ($dest).
  Stop it before replacing the bundle with nix run .#desvio-stop."
        }
    }
    let listener = (^lsof -nP -iTCP:6767 -sTCP:LISTEN -t | complete).stdout | lines | get -o 0
    if $listener != null {
        let cwd = paseo_daemon_cwd $listener
        if (serves_tree $cwd $tree) {
            log $"a tree daemon \(pid ($listener)\) holds 6767. Stop it with nix run .#desvio-stop."
        } else {
            log $"something already holds 6767 \(pid ($listener), cwd ($cwd | default -e unknown)\). The app needs that port."
        }
    }
}

def install_bundle [bundle dest] {
    # Stage on the destination volume so both renames stay on one filesystem.
    let folder = mktemp -d -p ($dest | path dirname) .paseo-install.XXXXXX
    let stage = $folder | path join incoming
    let previous = $folder | path join previous
    try {
        ^cp -R $bundle $stage
        if (^test -x ($stage | path join Contents/MacOS/Paseo) | complete).exit_code != 0 {
            die $"the staged bundle has no executable at Contents/MacOS/Paseo. ($dest) is untouched."
        }
        if ($dest | path exists -n) { ^mv $dest $previous }
        try {
            ^mv $stage $dest
        } catch {|err|
            if ($previous | path exists -n) { ^mv $previous $dest }
            error make $err
        }
        rm -rf $previous
    } finally {
        # Keep the previous app recoverable if the rollback itself failed.
        if ($previous | path exists -n) { log $"previous bundle saved at ($previous)" } else { rm -rf $folder }
    }
}

def pin_settings [dir] {
    mkdir $dir
    let file = $dir | path join desktop-settings.json
    log $"pinning ($file)"
    let doc = if ($file | path exists) {
        cp -f $file $"($file).bak"
        try { open --raw $file | from json } catch {
            log $"existing settings are not valid JSON — kept at ($file).bak"
            {}
        }
    } else { {} }
    let current = if ($doc | describe | str starts-with record) { $doc } else { {} }
    let tmp = mktemp -p $dir .desktop-settings.XXXXXX
    try {
        {version: 1} | merge $current | merge deep (desktop_settings true) | to json --indent 2 | save -rf $tmp
        ^mv -f $tmp $file
    } finally {
        rm -f $tmp
    }
}

# Install the packaged macOS app and configure its built-in daemon.
def main [] {
    load_settings
    let tree = $env.DESVIO_WORKTREE
    let name = product_name
    let dir = $env.PASEO_APP_DEST? | default -e '/Applications' | path expand
    let dest = $dir | path join $"($name).app"
    let bundle = $tree | path join packages/desktop/release/mac-arm64 $"($name).app"
    let data = $env.PASEO_USER_DATA? | default -e ($env.HOME | path join 'Library/Application Support/Paseo')
    if ($bundle | path type) != dir { die $"no bundle at ($bundle). Build one first with nix run .#desvio-package" }
    if ($dir | path type) != dir { die $"no such directory: ($dir) \(PASEO_APP_DEST\)" }
    let version = (^plutil -extract CFBundleShortVersionString raw ($bundle | path join Contents/Info.plist) | complete).stdout | str trim | default -e unknown
    check_running $dest $tree $env.PASEO_REAL_HOME
    if $name != Paseo and ($dir | path join Paseo.app | path exists) {
        log $"Paseo.app is also installed. Both bundles share ($data)/desktop-settings.json.
Both will manage their own daemon and keep it running after you quit."
    }
    log $"installing ($version) to ($dest)"
    install_bundle $bundle $dest
    pin_settings $data
    log $"installed ($dest), version ($version)"
    print $"Launch it with open -n \"($dest)\".
Run one bundle at a time. The app starts its own daemon on port 6767, so leave nix run .#desvio-start off."
}
