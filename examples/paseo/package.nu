#!/usr/bin/env -S nu -n
source lib/tasks.nu

# Expo reads the native version during web export. Widen only the known pattern.
def stamp_version [files pattern_file version] {
    for file in $files {
        let package = open --raw $file | from json | update version $version
        $package | to json --indent 2 | save -rf $file
    }
    let source = open -r $pattern_file
    let from = '/^(\d+)\.(\d+)\.(\d+)(?:-beta\.(\d+))?$/'
    let to = '/^(\d+)\.(\d+)\.(\d+)(?:-beta\.(\d+))?(?:[-+][0-9A-Za-z.-]+)?$/'
    if $from not-in $source { die 'version pattern not found — upstream changed it, re-check the patch' }
    $source | str replace -n $from $to | save -rf $pattern_file
}

def badge_icons [name] {
    let choice = $env.PASEO_LOGO_PLUS? | default auto | into string
    if $choice != '1' and ($choice != 'auto' or $name == 'Paseo') { return false }
    if (which ^magick | is-not-empty) { return true }
    if $choice == '1' { die 'ImageMagick is not installed — brew install imagemagick, or set PASEO_LOGO_PLUS=0' }
    log 'ImageMagick is not installed — packaging with the stock icon. Install it with brew install imagemagick.'
    false
}

def build_bundle [tree name id version] {
    let manifests = [packages/app/package.json packages/server/package.json]
    let pattern = 'packages/app/native-release-version.js'
    let badge = badge_icons $name
    let assets = if $badge { ['packages/desktop/assets'] } else { [] }
    let restore = [...$manifests $pattern ...$assets]
    if (^git diff --quiet -- ...$restore | complete).exit_code != 0 {
        die 'files to stamp are already modified. Restore them before packaging.'
    }
    let naming = if $name == 'Paseo' { [] } else { [$"-c.productName=($name)" $"-c.appId=($id)"] }
    try {
        log $"stamping ($version)"
        stamp_version $manifests $pattern $version
        if $badge {
            const helper = path self logo-plus
            ^$helper $tree
        }
        log '1/3 app deps (clean)'
        ^npm --prefix $tree run build:app-deps:clean
        log '2/3 expo web export'
        do {
            cd packages/app
            PASEO_WEB_PLATFORM=electron ^npx expo export --platform web
        }
        log $"3/3 electron-builder \(unsigned, no notarization, v($version), ($name).app\)"
        CSC_IDENTITY_AUTO_DISCOVERY=false ^npm run build --workspace=@getpaseo/desktop -- -c.mac.notarize=false -c.mac.target=dir $"-c.extraMetadata.version=($version)" ...$naming
    } finally {
        ^git checkout -- ...$restore
    }
}

# The daemon expects the stock helper name even when the bundle has been renamed.
def rename_bundle [packed bundle name id] {
    log $"renaming the bundle to ($name).app"
    rm -rf $bundle
    ^mv $packed $bundle
    let dir = $bundle | path join Contents/Frameworks
    let src = $dir | path join $"($name) Helper.app"
    let dest = $dir | path join 'Paseo Helper.app'
    if ($src | path type) != dir { die $"no helper bundle at ($src)" }
    rm -rf $dest
    ^cp -R $src $dest
    let mac = $dest | path join Contents/MacOS
    ^mv ($mac | path join $"($name) Helper") ($mac | path join 'Paseo Helper')
    let plist = $dest | path join Contents/Info.plist
    ^plutil -replace CFBundleExecutable -string 'Paseo Helper' $plist
    ^plutil -replace CFBundleName -string 'Paseo Helper' $plist
    ^plutil -replace CFBundleIdentifier -string $"($id).helper.daemon" $plist
}

# Build an arm64 macOS app from the existing tree. Run nix run .#desvio-install separately.
def main [] {
    load_settings
    let tree = $env.DESVIO_WORKTREE
    let name = product_name
    if ($tree | path type) != dir { die $"no build tree at ($tree) — run nix run .#desvio-build first" }
    if (^uname -m | str trim) != arm64 { die 'this script only builds the arm64 bundle' }
    cd $tree
    let slug = $name | str lowercase | str replace -ar '[^a-z0-9]+' '-' | str trim -c '-' | str replace -r '^paseo-' ''
    let id = $env.PASEO_APP_ID? | default -e $"sh.paseo.desktop.($slug)"
    let fork = $env.PASEO_FORK_NAME? | default -e $env.DESVIO_BRANCH
    let upstream = open package.json | get version
    # One semver component keeps leading zeroes valid.
    let stamp = date now | format date '%y%m%d-%H%M'
    let version = $env.PASEO_PACKAGE_VERSION? | default -e $"($upstream)-($fork).($stamp)"
    build_bundle $tree $name $id $version

    let release = $tree | path join packages/desktop/release/mac-arm64
    let packed = $release | path join Paseo.app
    let bundle = $release | path join $"($name).app"
    if ($packed | path type) != dir { die $"electron-builder produced no app at ($packed)" }
    if $packed != $bundle { rename_bundle $packed $bundle $name $id }

    # A stable upstream release outranks this prerelease. It must never auto-update.
    let updater = ^find $bundle -name app-update.yml | lines
    if ($updater | is-not-empty) { die $"the bundle ships an updater config: ($updater.0). It could overwrite this build." }
    log 're-signing the whole bundle ad-hoc'
    ^codesign --force --deep --sign - $bundle
    ^codesign --verify --deep --strict $bundle
    log $"built ($bundle)
       version:    ($version) \(upstream ($upstream)\)
       built from: (^git log -1 '--format=%h %s')
Install with nix run .#desvio-install, or run nix run .#desvio-build and nix run .#desvio-package && nix run .#desvio-install next time."
}
