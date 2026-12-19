#!/usr/bin/env -S nu -n
source ../../lib/commands.nu

def --wrapped main [action: string ...args: string] {
    cd $env.BUILD
    $env.DESVIO_HOOKS = $env.TEST_HOOKS | from json
    $env.DESVIO_TASKS = $env.TEST_TASKS? | default '{}' | from json
    desvio $action $args
}
