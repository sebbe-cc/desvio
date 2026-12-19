#!/usr/bin/env -S nu -n
const root = path self .. | path expand

def lint [] {
    let sources = [lib/commands.nu tests/run.nu tests/lib/driver.nu tests/lib/claude.nu examples/paseo/logo-plus ...(glob tests/test-*.nu) ...(glob examples/paseo/*.nu)]
    for file in $sources {
        nu-check -d ($file | path expand) | ignore
        if $file != 'lib/commands.nu' and (^test -x $file | complete).exit_code != 0 { error make -u $"($file) is not executable" }
    }
    print '  ok    Nushell syntax and file modes'
}

def main [--no-lint --lint-only ...filters: string] {
    cd $root
    print $"nu (version | get version) · (^git --version)"
    if $lint_only or (not $no_lint and ($filters | is-empty)) { lint }
    if $lint_only { return }
    let files = glob tests/test-*.nu | sort | where {|file|
        ($filters | is-empty) or ($filters | any {|part| $part in ($file | path basename) })
    }
    if ($files | is-empty) { print -e $"no test file matches: ($filters | str join ' ')"; exit 2 }
    mut passed = 0
    mut failed = 0
    mut bad = []
    let tmp = mktemp -d -t desvio-suite.XXXXXX
    try {
        $env.TMPDIR = $tmp
        for file in $files {
            let name = $file | path basename
            print $"\n($name)"
            let result = ^$nu.current-exe -n $file out+err>| complete
            let lines = $result.stdout | lines
            let tally = $lines | parse -r '^RESULT (?P<pass>\d+) (?P<fail>\d+)$'
            print ($lines | where {|line| not ($line | str starts-with 'RESULT ') } | str join (char nl))
            if ($tally | length) == 1 {
                $passed += ($tally.0.pass | into int)
                $failed += ($tally.0.fail | into int)
            }
            if $result.exit_code != 0 or ($tally | length) != 1 { $bad = $bad | append $name }
        }
    } finally {
        rm -rf $tmp
    }
    print $"\n($passed) passed, ($failed) failed, across ($files | length) files"
    if ($bad | is-not-empty) { print -e $"files that did not pass: ($bad | str join ', ')"; exit 1 }
    if $failed > 0 { exit 1 }
}
