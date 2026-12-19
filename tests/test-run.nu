#!/usr/bin/env -S nu -n
source lib/harness.nu

def --env setup [] {
    fixture_new
    fixture_config
}

def task [name body] {
    let path = $env.BUILD | path join $"($name).nu"
    $"#!/usr/bin/env -S nu -n\n($body)\n" | save -f $path
    ^chmod +x $path
}

def task_env [] {
    task env 'def --wrapped main [...args: string] {
        print $"cwd=($env.PWD)"
        print $"args=($args | to json -r)"
        ^env | lines | where {|line| $line =~ "^DESVIO_"} | sort | str join (char nl)
    }'
}

def tasks_chain [] {
    for name in [one two three] {
        task $name 'let name = ($env.CURRENT_FILE | path parse).stem
        $"($name)\n" | save -a ($env.DESVIO_STATE | path join order)
        if $env.FAIL_TASK? == $name { exit 7 }'
    }
}

def order [] { open -r ($env.BUILD | path join state order) | lines | str join ' ' }

it "the config arrives in the environment, absolute"
setup
task_env
run_desvio run env
assert_eq 0 $env.STATUS "the task ran"
assert_contains $env.OUT $"DESVIO_WORKTREE=($env.BUILD | path expand)/build-tree" "worktree is absolute and resolved"
assert_contains $env.OUT $"DESVIO_REPO=($env.REPO)" "repo is exported"
assert_contains $env.OUT $"DESVIO_STATE=($env.BUILD)/state" "state is exported"
assert_contains $env.OUT $"DESVIO_MANIFEST=($env.BUILD)/manifest.txt" "manifest is exported"
assert_contains $env.OUT $"DESVIO_CONFIG_FILE=($env.BUILD)/desvio.conf" "the config path is exported"
assert_contains $env.OUT "DESVIO_BRANCH=integration" "branch is exported"
assert_contains $env.OUT "DESVIO_BASE=origin/main" "the resolved base is exported"
assert_contains $env.OUT $"cwd=($env.BUILD)" "cwd is the config directory"

it "arguments pass through untouched, including spaces, empty strings, and globs"
run_desvio run env --flag "two words" "" "*" "--help"
assert_contains $env.OUT 'args=["--flag","two words","","*","--help"]' "the task got the exact argument list"

it "the task owns the exit status"
setup
task fail 'exit 42'
run_desvio run fail
assert_eq 42 $env.STATUS "42 out means 42 back"

it "with no name it lists the tasks and exits 2"
setup
task_env
task other ''
task locked ''
^chmod -x ($env.BUILD | path join locked.nu)
run_desvio run
assert_eq 2 $env.STATUS "listing is not a success"
assert_contains $env.OUT "desvio run env" "it lists the env task"
assert_contains $env.OUT "desvio run other" "and the other one"
assert_contains $env.OUT "locked (not executable)" "and flags the one missing its bit"

it "an unknown task names what does exist"
run_desvio run nope
assert_contains $env.OUT "no task 'nope'" "it says which name failed"
assert_contains $env.OUT "There is:" "and lists the alternatives"

it "a path-shaped name is refused"
assert_dies_with 'is a path, and run takes a bare name' run sub/dir

it "a task without its executable bit says so"
assert_dies_with 'chmod +x' run locked

it "a directory with no tasks says what a task is"
setup
run_desvio run
assert_contains $env.OUT $"no tasks in ($env.BUILD)" "it names the directory it searched"
assert_contains $env.OUT "executable <name>.nu" "and what one looks like"

it "--config is honoured from an unrelated directory"
task_env
hide-env DESVIO_CONFIG
run_desvio --config build/desvio.conf run env
assert_eq 0 $env.STATUS "it ran"
assert_contains $env.OUT $"cwd=($env.BUILD)" "and still ran in the config directory"

it "several tasks run in the order they are named"
setup
tasks_chain
run_desvio run one two three
assert_eq 0 $env.STATUS "the chain succeeded"
assert_eq "one two three" (order) "in order"
assert_contains $env.OUT "run one  (1/3)" "and says where it is in the chain"
assert_contains $env.OUT "run three  (3/3)" "including the last step"

it "a failing task stops the chain"
setup
tasks_chain
$env.FAIL_TASK = 'two'
run_desvio run one two three
assert_eq 1 $env.STATUS "the chain failed"
assert_contains $env.OUT "task 'two' failed (exit 7)" "it names the task and its status"
assert_contains $env.OUT "stopped before three" "and what it did not run"
assert_eq "one two" (order) "three never ran"

it "the last task in a chain still owns the exit status"
setup
tasks_chain
$env.FAIL_TASK = 'three'
run_desvio run one three
hide-env FAIL_TASK
assert_eq 7 $env.STATUS "the exit status is the task's own"

it "a typo in a later name costs nothing"
setup
tasks_chain
assert_dies_with "no task 'instal'" run one instal
check (not ($env.BUILD | path join state order | path exists)) "one never ran"

it "arguments plus several tasks are refused"
run_desvio run one two --flag
assert_contains $env.OUT "arguments belong to one task" "it refuses the ambiguity"
assert_contains $env.OUT "you named 2: one two" "and says what it saw"

it "-- ends the task list, so a bare argument stays an argument"
setup
task_env
run_desvio run env -- one
assert_eq 0 $env.STATUS "it ran"
assert_contains $env.OUT 'args=["one"]' "one went to the task"

it "a Nu task wins over a legacy executable of the same name"
setup
task hello 'print legacy'
mv ($env.BUILD | path join hello.nu) ($env.BUILD | path join hello.sh)
run_desvio run hello
assert_contains $env.OUT 'legacy' 'existing executable tasks still work'
task hello 'print native'
run_desvio run hello
assert_contains $env.OUT 'native' 'the Nu script takes precedence'
assert_not_contains $env.OUT 'legacy' 'the task only runs once'

it "help works without a config"
fixture_new
run_desvio help run
assert_eq 0 $env.STATUS "help works"
assert_contains $env.OUT "usage: desvio run" "and prints the usage"
finish
