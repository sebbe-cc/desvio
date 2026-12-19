def usage [command = ''] {
    match $command {
        build => { print r#'usage: desvio build [<base>] [options]

  <base>            what to build on. Anything git resolves to a commit: a
                    branch, a tag, a hash, origin/main~5. Defaults to the
                    remote's own default branch.

  --assemble-only   merge, then stop. No install, no gate.
  --no-resolve      never call the agent; stop at the first conflict.
  --keep-going      report a failed branch and carry on with the rest.
  --bisect-gate     when the build or the gate fails, re-run it over the merge
                    chain to find the branch that broke it. On a terminal
                    desvio offers this anyway; the flag answers yes up front,
                    for unattended runs.
  --no-bisect-gate  never bisect, and never ask. Print the command instead.
  --forget <branch> ignore this branch's recorded rerere resolution and resolve
                    the conflict again from scratch. Repeatable. For when a
                    resolution was wrong and every build has been replaying it.

Use a pinned base to reproduce yesterday's build, or to sit out a broken
upstream. The merges replay the same way; only the floor moves.

  desvio build                    # the remote's default branch
  desvio build v1.4.0             # a release tag
  desvio build origin/main~10     # ten back'# }
        abort => { print r#'usage: desvio abort

Throw away a merge left half-finished in the build tree — the state a conflicted
build leaves behind when it stops and asks you to resolve by hand.

The build tree goes back to the last merge that succeeded. Nothing else moves:
not your topic branches, not the manifest, not what rerere has recorded. The
build tree is rebuilt from the base on every run anyway, so there is nothing in
there to lose.

With no merge in progress it says so and exits 0 — safe to run without looking.

  desvio abort                      # give up on the conflict
  ^$env.EDITOR manifest.txt              # comment the branch out, or rebase it
  desvio build'# }
        run => { print r#'usage: desvio run [<name>...] [args...]

  <name>   a script <name>.nu in the config directory. Several run in
           the order you name them, and the first failure stops the chain.
           Flags after one name pass through. Use -- before a bare argument.

With no name, lists what is there.

The script runs with the config loaded and exported, its cwd set to the config
directory, and these in the environment as absolute paths:

  DESVIO_WORKTREE  DESVIO_REPO   DESVIO_STATE   DESVIO_MANIFEST
  DESVIO_BRANCH    DESVIO_NAME   DESVIO_BASE    DESVIO_REMOTE
  DESVIO_CONFIG_FILE  DESVIO_CONFIG_DIR  DESVIO_VERSION

So a task is an ordinary script that reads $DESVIO_WORKTREE and needs no idea
where it was invoked from:

  print $env.DESVIO_WORKTREE

  desvio run package             # ./package.nu
  desvio run start --no-desktop
  desvio build
  desvio run package install'# }
        _ => { print r#'usage: desvio <command> [options]

  build [<base>]   assemble every branch in the manifest onto <base> and verify
  abort            throw away a merge left half-finished in the build tree
  run [<name>...]  run <name>.nu from your config directory, config loaded
  init [<repo>]    write a desvio.conf and manifest.txt here
  help [<command>] this, or a command's own options

options before the command:
  --config <file>  which desvio.conf to use
  --version

Config lookup, first hit wins:
  --config <file>, $DESVIO_CONFIG, ./desvio.conf, $DESVIO_HOME/desvio.conf

Read the branch-order doctrine in the manifest that `desvio init` writes. It is
the part people get wrong.'# }
    }
}
