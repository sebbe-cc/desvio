#!/usr/bin/env -S nu -n
source lib/harness.nu

# Exercise the installer against a disposable bundle, never /Applications.
fixture_new
fixture_config
let example = $root | path join examples paseo
cp -r ($example | path join lib) $env.BUILD
for file in [install.nu paseo.conf] { cp ($example | path join $file) $env.BUILD }
$env.PASEO_APP_DEST = $env.TEST_TMP | path join Applications
$env.PASEO_USER_DATA = $env.TEST_TMP | path join 'User Data'
$env.PASEO_REAL_HOME = $env.TEST_TMP | path join daemon
let app = 'Paseo Plus.app'
let dest = $env.PASEO_APP_DEST | path join $app
let bundle = $env.WORKTREE | path join packages/desktop/release/mac-arm64 $app
let executable = $bundle | path join Contents/MacOS/Paseo
let settings = $env.PASEO_USER_DATA | path join desktop-settings.json
mkdir $dest $env.PASEO_USER_DATA ($executable | path dirname) fakebin
touch ($dest | path join old) $executable
let previous = {version: 2 settings: {custom: true daemon: {extra: 3}}}
$previous | to json | save -r $settings
"#!/usr/bin/env -S nu -n\ndef --wrapped main [...args: string] { print '1.0.0' }" | save fakebin/plutil
"#!/usr/bin/env -S nu -n\ndef --wrapped main [...args: string] { exit 1 }" | save fakebin/lsof
^chmod +x fakebin/plutil fakebin/lsof
$env.PATH = $env.PATH | prepend ($env.TEST_TMP | path join fakebin)

it "a broken staged bundle preserves the installed app and its settings"
assert_dies_with 'staged bundle has no executable' run install
check ($dest | path join old | path exists) "the previous bundle is still installed"
check ((open $settings) == $previous) "settings are untouched"

it "a successful install replaces the app and updates only the relevant settings"
^chmod +x $executable
run_desvio run install
assert_eq 0 $env.STATUS "the installer completed"
check ($dest | path join Contents/MacOS/Paseo | path exists) "the executable was installed"
check (not ($dest | path join old | path exists)) "the old bundle was replaced"
let current = open $settings
check ($current.settings.custom and $current.settings.daemon.extra == 3) "unrelated settings survived"
check ($current.settings.daemon.manageBuiltInDaemon and $current.settings.daemon.keepRunningAfterQuit) "daemon settings are pinned"
check ((open -r $"($settings).bak" | from json) == $previous) "the previous settings are backed up"

it "the product name must be a single safe path component"
$env.PASEO_PRODUCT_NAME = '../bad'
assert_dies_with 'invalid PASEO_PRODUCT_NAME' run install
finish
