def usage [command = ''] {
    match $command {
        build => { print r#'usage: nix run .#desvio-build -- [<base>] [options]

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

  nix run .#desvio-build                       # the remote's default branch
  nix run .#desvio-build -- v1.4.0             # a release tag
  nix run .#desvio-build -- origin/main~10     # ten back'# }
        abort => { print r#'usage: nix run .#desvio-abort

Throw away a merge left half-finished in the build tree — the state a conflicted
build leaves behind when it stops and asks you to resolve by hand.

The build tree goes back to the last merge that succeeded. Nothing else moves:
not your topic branches, not the manifest, not what rerere has recorded. The
build tree is rebuilt from the base on every run anyway, so there is nothing in
there to lose.

With no merge in progress it says so and exits 0 — safe to run without looking.

  nix run .#desvio-abort                      # give up on the conflict
  # Comment the branch out of config.desvio.manifest or rebase it.
  nix run .#desvio-build'# }
    }
}
