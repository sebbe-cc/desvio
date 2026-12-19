#!/usr/bin/env -S nu -n
# A local stand-in for both resolver modes.
def --wrapped main [...args: string] {
    $args | to json -r | save -f $env.ARGV_LOG
    "x\n" | save -a $env.CALL_LOG
    if 'delete/modify conflict' in $args.1 {
        if $env.FAKE_MODE == sneaky { "sneaky\n" | save -a file.txt }
        let verdict = if $env.FAKE_MODE in [sneaky giveup] { 'DELETE' } else { $env.FAKE_MODE }
        print $"I checked the importers and the barrel files.\n($verdict)"
        return
    }
    if $env.FAKE_MODE != giveup {
        for f in (^git diff --name-only --diff-filter=U -z | split row (char nul) | compact --empty) {
            $"($f)\n" | save -a $env.UPATHS_LOG
            let text = open --raw $f | str replace -arm '^(<<<<<<<.*|=======|>>>>>>>.*)\n' ''
            $text | save -f $f
        }
    }
    if $env.FAKE_MODE == suspect {
        print "RESOLVED-SUSPECT\nfile.txt calls a helper upstream deleted"
    } else { print 'RESOLVED' }
}
