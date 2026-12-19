#!/usr/bin/env -S nu -n
source lib/harness.nu

def --env fresh [] {
    fixture_new
    mkdir fresh
    cd fresh
}

it "init writes both files and says what to do next"
fresh
run_desvio init $env.REPO
assert_eq 0 $env.STATUS "init succeeds"
check ('desvio.conf' | path exists) "desvio.conf written"
check ('manifest.txt' | path exists) "manifest.txt written"
assert_contains $env.OUT 'desvio build' "it tells you the next command"
assert_contains (open -r desvio.conf) ($env.REPO | to nuon) "the repo path is filled in"

it "the generated config is valid Nushell and defines the documented hooks"
check (open --raw desvio.conf | nu-check) "it parses"
let defined = ^$nu.current-exe -n -c 'source desvio.conf; scope commands | get name | str join (char nl)'
assert_contains $defined 'desvio_install' "desvio_install is defined"
assert_contains $defined 'desvio_verify' "desvio_verify is defined"
assert_not_contains $defined 'desvio_preflight' "the commented-out preflight is absent"

it "the generated manifest explains branch order"
assert_contains (open -r manifest.txt) 'the front is frozen, the back moves' "the rule is in the manifest"

it "init refuses to overwrite an existing config"
fresh
'keep me' | save desvio.conf
run_desvio init $env.REPO
assert_contains $env.OUT 'already exists' "it refuses"
assert_eq 'keep me' (open -r desvio.conf) "the existing file is intact"

it "init warns when the target is not a checkout"
fresh
run_desvio init
assert_contains $env.OUT 'not a git checkout' "it warns"
assert_eq 0 $env.STATUS "it still writes the files"

it "init then build works via a symlink with special characters in paths"
fresh
let repo = $env.TEST_TMP | path join 'checkout "quoted" $name (copy)'
mv $env.REPO $repo
^ln -s $bin desvio
'' | save manifest.txt
^./desvio init $repo
assert_eq '' (open -r manifest.txt) "init preserves an existing manifest"
let result = ^./desvio build --assemble-only out+err>| complete
assert_eq 0 $result.exit_code "assembly from the generated config succeeds"
assert_contains $result.stdout 'skipping install and gate' "the correct config loaded"

it "the generated npm hooks fail fast and only stamp successful installs"
mkdir fakebin
let npm = $env.PWD | path join fakebin npm
'#!/usr/bin/env -S nu -n
def main [...args: string] {
    ($args | str join " " | append "" | str join (char nl)) | save -a ($env.DESVIO_STATE | path join order)
    if $env.FAIL_NPM? == "1" { exit 7 }
}' | save $npm
^chmod +x $npm
$env.PATH = $env.PATH | prepend ($npm | path dirname)
$env.FAIL_NPM = '1'
run_desvio build
assert_eq 7 $env.STATUS "a failed install keeps its exit status"
check (not ('state/stamp-deps' | path exists)) "the failed install left no stamp"
hide-env FAIL_NPM
run_desvio build
assert_eq 0 $env.STATUS "the generated config builds"
assert_contains $env.OUT 'is ready' "the build prints a summary"
run_desvio build
assert_eq 0 $env.STATUS "the next build succeeds"
assert_contains $env.OUT 'skipping install' "the stamp was reused"
assert_eq "ci\nci\nrun typecheck\nrun lint\nrun typecheck\nrun lint" (open -r state/order | str trim) "the hooks ran in order"
finish
