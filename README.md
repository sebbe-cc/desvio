<img src="static/logo-128.png" alt="" width="96" height="96">

# desvio

Keep a personal build of someone else's project.

You have branches that upstream has not merged — open pull requests, changes that were rejected, things only you want. desvio merges them onto a fresh upstream in a worktree of your own checkout, resolves the conflicts, and runs your gate. What comes out is a build you can install and use every day, rebuilt in a minute when upstream moves.

Your topic branches are never written to.

*Paseo* is Spanish for a walk. A *desvío* is the detour you take on the way.

## Quick start

Use Nix with flakes enabled on Linux or Apple Silicon macOS. Create a build directory outside the checkout you want to assemble. Keeping the flake in Git lets Nix ignore the mutable worktree and state directory.

```sh
git init my-build
cd my-build
nix flake init -t 'git+https://source.tanstack.com/@sebbe-cc/desvio.git'
git add flake.nix .gitignore
```

Edit `flake.nix`. Set `repo` to your checkout, pick a **disposable** branch, and adapt the npm commands to your project. Run `nix run .#desvio-build` from this directory. The first run writes `flake.lock`. Keep it with the flake.

For an existing [adios-flake](https://github.com/Mic92/adios-flake) project, add the `desvio` input from the [starter flake](template/flake.nix) and include the module in `mkFlake`.

```nix
modules = [ inputs.desvio.flakeModule ];
config.desvio = {
  repo = "../myproject";
  branch = "my-build";
  manifest = [
    "my-private-tweak # keep locally"
    "origin/pull/3206/head"
  ];
  autoResolve = false;
  runtimeInputs = { pkgs, ... }: [ pkgs.nodejs ];
  hooks.install = _: [ "npm" "ci" ];
  hooks.verify = _: [ "npm" "test" ];
  tasks.start = _: [ "npm" "start" "--" ];
};
```

```sh
nix run .#desvio-build
nix run .#desvio-start -- --port 8080
nix run .#desvio-abort
```

Nix evaluates the functions and packages the commands. Only running the apps touches the live checkout. Nix supplies Git and the private Nushell runtime. The built-in conflict resolver also needs Claude Code on `PATH` when enabled.

**Migrating an existing build** — keep the worktree and state directory. Move your settings and hooks from `desvio.conf` or `extraConfig` into `config.desvio`. To keep an existing manifest, set `manifest = "manifest.txt";`. Each task now has a named Nix app. The standalone CLI, config discovery and automatic scanning for task scripts have been removed.

Each build follows the same steps. Desvio fetches upstream, recreates the integration branch from the base commit, merges each manifest branch in order, runs the configured hooks and prints a summary.

```
────────────────────────────────────────────────────────────────────
 paseo-plus is ready   2026-08-14 07:50
────────────────────────────────────────────────────────────────────

 starting from
   origin/main    d012b6f07  Help agents diagnose provider problems
                  committed 4 hours ago

 your version adds   47 files changed, 2913 insertions(+), 220 deletions(-)
   ● workspace-labels            # PR #3206
       feat(app): label workspaces and filter the sidebar by label
       31 files · conflict replayed from rerere
   ● group-by-keyboard-toggle    # PR #2504
       feat(app): cycle sidebar grouping with a shortcut
       4 files
   ○ plan-visible-after-answer   # PR #3034
       feat(app): keep the plan card readable after answering
       already upstream — drop this manifest line
       its own commits are in origin/main, up to 7c41a90e2 keep the plan card…

 built as
   paseo-plus     a56070fc1
                  /Users/me/.myproject-build/build-tree
                  gate passed: verify
────────────────────────────────────────────────────────────────────
```

## Why merge, not cherry-pick

A merge resolves once against a whole topic. Cherry-pick replays a branch commit by commit, so a branch that builds on itself conflicts with itself and you answer the same question once per commit. This is the workflow git.git uses to build its `seen` branch, for the same reason.

The integration branch is disposable. desvio recreates it from the base on every run, so nothing accumulates and nothing needs cleaning up. Never commit to it.

## The manifest

Put branches in `config.desvio.manifest` in merge order. Each list item corresponds to one line in the text format below. Desvio prints comments after `#` in the summary, so use them to record why each line still exists.

```
my-private-tweak            # never upstreaming this
fix-something               # PR #1234
new-thing-i-started-today   # no PR yet
```

A line does not have to be a branch of your own. It can name a branch on any remote your checkout knows about, or a pull request directly:

```
alice/keyboard-shortcuts    # a colleague's branch, on her fork
origin/pull/3206/head       # PR #3206, no fork to add
```

The remote has to exist already — `git remote add alice <url>` — and desvio does the fetching. Every build fetches `origin` plus every remote the manifest names, so a remote line is as current as a local one without you tracking anything.

**Local wins.** A bare name means what it always meant, and even a slashed one is a local branch first: with both a local `alice/keyboard-shortcuts` and that ref on the remote, the local branch is what gets merged. So nothing you already have in a manifest changes meaning.

**A pull request is written as its ref, verbatim.** `origin/pull/3206/head` on GitHub, `origin/merge-requests/3206/head` on GitLab. desvio knows nothing about either — it takes the path you wrote and fetches it — which is also why it works on Gerrit and anything else. That fetch is also what rescues a remote whose refspec is restricted, as a single-branch clone or `git remote add -t main` leaves it.

**When a fork is unreachable, the build carries on.** Someone deletes their fork the day their PR lands; you are on a plane. desvio warns, uses the refs from the last successful fetch, and marks that branch `STALE` in the summary — because a stranger's housekeeping should not stop you building. `origin` is the exception: it is the floor every build stands on, so losing it is still fatal.

**Order matters, and the rule is: the front is frozen, the back moves.** Merges resolve against everything already merged, so a branch's conflicts are decided by what sits above it. Move a line and every line below it can conflict differently, which throws away their recorded resolutions.

- **Front** — branches that will never land upstream. They are permanent, so pay their conflict cost once, at the bottom of the stack where nothing disturbs them.
- **Middle** — open pull requests, oldest first. When one lands, delete its line; only the lines below it re-resolve.
- **Back** — whatever you started yesterday. Churn belongs where it disturbs least, and a new branch has no recorded resolutions to lose.

Size is not the criterion. A large old branch is cheaper at the front than a small new one, because it has already paid for its conflicts.

### When a branch contributes nothing

Merging it produced no commit, and desvio marks the line `○`. There are three reasons for that, they want opposite responses, and desvio names the commit it is reasoning from so you can disagree with it:

| what you see | what happened | what to do |
|---|---|---|
| `already upstream` | the branch's own commits are in the base already | delete the line |
| `nothing was ever committed to this branch` | the branch was created and never moved | **keep the line** — look for uncommitted work in its worktree |
| `a branch above it already has it` | an earlier manifest line contains this one | delete one of the two |

The second is the one worth knowing about. A branch created from the base and never committed to merges into nothing exactly like a landed one, and the subject printed under it is the *base's* commit, not yours — so the line looks like a feature that shipped when in fact nothing was ever recorded. Tools that create a branch per workspace up front make this common. desvio tells the two apart by the branch's reflog: a branch that has only ever pointed at one commit never received one. Reflogs expire and a fresh clone has none, so treat it as the strong hint it is, and read the commit desvio names.

## Conflicts

The first time a conflict appears, something has to resolve it. After that, git's [rerere](https://git-scm.com/docs/git-rerere) replays the same resolution on every rebuild, and most rebuilds spend no thought at all.

For that first time, desvio runs Claude Code on the conflicted files. A conflict during assembly is never a question about your branch — the topic is already authored, and the merge only has to reconcile it with whatever upstream did since. That is mechanical enough to delegate, and delegating it is the difference between a fork you keep and a fork you abandon.

**Your branches cannot be touched by it.** Two independent reasons:

1. The agent runs with no shell tool, so it cannot run git at all, and its writes are confined to the worktree. Your refs live in the checkout's `.git`, outside that directory. This is structural, not a promise.
2. Every **local** branch's OID is snapshotted before the agent starts and verified after. Anything that moved stops the build and prints the `update-ref` that puts it back.

Remote-tracking refs are deliberately outside that snapshot, and lose nothing by it: they are not something you can commit to, the agent has no network, and a `git fetch` restores any of them. A manifest line that names one is pinned to a single OID at the start of the build regardless, so nothing it merges can shift underneath it.

desvio does not run that `update-ref` itself, on purpose. It cannot tell a misbehaving resolver from a commit you made in another worktree while the agent was thinking, and rewinding the second one would destroy real work. It stops, shows you the before and after OIDs, and lets you decide.

Turn it off with `nix run .#desvio-build -- --no-resolve` and resolve by hand; rerere records your resolution the same way. Replace it by defining `hooks.resolveConflict` in the config.

### Giving up on a branch

A conflict is left in the build tree on purpose: resolving it there and committing is what teaches rerere the resolution, and every build after that replays it for free. When you would rather not — the branch is stale, you will rebase it tomorrow — `nix run .#desvio-abort` throws the half-finished merge away without your having to enter the tree:

```sh
nix run .#desvio-abort                     # the build tree goes back to the last merge that worked
# Comment the branch out of config.desvio.manifest or rebase it.
nix run .#desvio-build
```

It touches nothing else: not your topic branches, not the manifest, not what rerere has recorded. With no merge in progress it says so and exits 0, so it is safe to run without looking first. To resolve the conflict again from scratch because the *recorded* resolution is the problem, use `nix run .#desvio-build -- --forget <branch>` instead.

### The conflicts rerere will not record

Not every conflict has markers in it. When one side **deletes** a file the other side changed, git leaves the index with stages 1 and 2 (or 1 and 3) and the surviving side's file, whole and ordinary, in the tree. There is nothing to record a resolution against, and rerere says so: `git rerere remaining` lists the path, `git rerere status` does not, and `MERGE_RR` stays empty however many times you resolve it. That conflict comes back on every single build, at any base, for ever.

Handing it to the marker resolver is the worst available outcome — it finds no markers, has no shell to delete anything with, and so ports the other side's change into a file that side removed on purpose, at full price, every build.

So desvio classifies every unmerged path first, from one `git ls-files -u` read of stages **and** modes:

| what the index shows | what desvio does |
|---|---|
| stages 1, 2, 3 (or 2, 3) — an ordinary content conflict | the marker resolver, recorded by rerere |
| stages 1, 2 — the topic deleted it | ask one question, remember the answer |
| stages 1, 3 — the integration side deleted it | the same question, the other way round |
| a `160000` (submodule) entry, a path git also renamed, or a directory/file collision | nothing: desvio will not decide or cache it, and says so |

The question is one bit — *after this merge, does anything still need this file?* — and it is asked on its own, read-only: `Read`, `Grep` and `Glob`, with `Bash`, `Edit` and `Write` denied, and the working tree fingerprinted before and after so an agent that edits anything while answering stops the build. desvio runs the `git rm` itself; the agent has no shell and never touches the index. The reply must end with `DELETE` or `KEEP` alone on its last line, or the build stops.

The answer is then written to `state/decisions/`, keyed on the **path, the class and the two blob OIDs** — never on the topic's commit — so it survives a rebase or a base bump exactly as a rerere entry does, and replays with no agent call at all. `nix run .#desvio-build -- --forget <branch>` clears both caches for that branch, git's and desvio's.

Deletions are decided and staged *before* the marker resolver runs, so that resolver only ever sees genuine marker conflicts.

Define `hooks.resolveDeletion` in the config to answer the question yourself.

## What it writes to your checkout

desvio does not clone. The build tree is a `git worktree` of `DESVIO_REPO`, so the tree's `.git` is a pointer file back into your checkout and everything below happens in your repo:

- **The integration branch.** `refs/heads/$DESVIO_BRANCH` is created in your checkout — not in the build directory — and reset to the base commit on every build.
- **A worktree registration** under `.git/worktrees/`.
- **Objects.** Every commit, tree, and blob the assembly authors is written to your object database. The merges are real commits in your repo, reachable from the integration branch.
- **`rerere.enabled` and `rerere.autoupdate`,** set to `true` in your `.git/config` on every build. Recorded resolutions accumulate in `.git/rr-cache`, which is shared by all worktrees of the checkout.
- **Remote-tracking refs,** moved by the `git fetch --prune` at the start of each build — for `origin` and for every other remote the manifest names.

Never your topic branches: nothing commits to them, and nothing is pushed anywhere. That is what the snapshot in [Conflicts](#conflicts) guarantees.

Two consequences worth knowing. Give each build directory its own `DESVIO_BRANCH` if you run more than one against a single checkout, or they will reset each other's integration branch out from under them. And to undo one completely, `git worktree remove <tree>` then `git branch -D <branch>` in the checkout — deleting the build directory alone leaves both behind.

## The gate is the point

Assembly tells you nothing about whether the result works. Two branches that never touch the same line merge cleanly and can still be incoherent: upstream moves a shared helper, your branch calls the old one, and git has no opinion because the edits are 200 lines apart.

A real one, from the build this tool came out of. Upstream started validating persisted settings against a strict schema. A branch added a new setting. Neither edit touched the other's lines, so the merge was clean — and the app then discarded every user preference on load, silently, with the symptom appearing as "the theme dropdown does nothing". Nothing in the merge could have caught it. A typecheck caught it one line later, in a different file.

So `hooks.verify` is not optional decoration. Make it the strictest check you are willing to wait for. desvio warns on every build that has no gate.

The gate starts before `hooks.verify` runs, too. A tree that will not even build has failed it as surely as one that fails typecheck — upstream renames a function, a branch merges cleanly because it touches a different part of the same file, and adds a call to the old name. No conflict, no marker, nothing for the resolver to flag; just `hooks.build` failing twenty branches deep. desvio catches that the same way it catches a failing `hooks.verify`: the build stops, says which hook failed, and offers to find out which branch did it.

## Which branch broke the gate?

A gate failure names a file. It does not name a branch, and the branch is what you need — with sixteen manifest lines, four merges stacked above the culprit, and an error in a file none of them appear to touch, "which of mine did this" can cost more than the fix. The same is true when it is `hooks.build` that failed rather than `hooks.verify` — the branch you need is found the same way either time.

Two things answer it, cheapest first.

**The resolver's own doubt.** A conflict is often only *half* of one change: git conflicts on the part where both sides edited the same lines and merges the rest cleanly. Upstream deletes an import, your branch moves the code that used it — the deletion merges silently, the usage conflicts, and an agent that only looks at conflict regions fixes what it can see and leaves a file referencing symbols that no longer exist. Every guard passes, because there is no marker anywhere to catch.

So the resolver is asked to read each conflicted file end to end afterwards, and given a third verdict for when it cannot repair what it finds:

```
   ! markdown-skill-commands       # PR #2084
       Insert slash commands from agent output into the composer
       1 file · auto-resolved, and the resolver was NOT sure
       link.tsx references Shortcut and styles.tooltipBody with no import
       state/resolve-markdown-skill-commands.log
```

That mark is a lead, not a verdict — the gate still decides. `suspect = "fail"` stops at the merge instead, for when you would rather not wait for the gate to confirm it.

**A bisect.** The integration branch is a straight chain of merge commits, one per manifest branch, in order. So the question is answerable by re-running the gate over that chain — and when the gate fails on a terminal, desvio offers to (the same offer follows a `hooks.build` failure, not only `hooks.verify`):

```
 A bisect re-runs the gate over the merge chain — about 5 more
 gate runs, and your 3 branches stay untouched either way.

 Bisect now? [Y/n]
```

It binary-searches for the first merge where the gate breaks, then spends one more probe merging that branch onto the plain base alone — because "broken against upstream" and "broken against the branches above it" want opposite fixes, and it should not guess between them. It ends by naming the branch, its manifest line, and the command to rebase it.

The question comes *after* the failure is already on screen, so answering no costs nothing but the keystroke — and it is only ever asked when there is someone to ask. A build with its output piped, in CI, or in a cron job has no terminal, never stalls, and prints the command instead. `nix run .#desvio-build -- --bisect-gate` answers yes up front for those runs, `--no-bisect-gate` answers no, and `bisectGate` pins either answer in the config.

Use `hooks.verifyQuick` to run a faster check during probes.

```nix
config.desvio.hooks = {
  verify = _: ''
    npm run typecheck
    npm run lint
  '';
  verifyQuick = _: [ "npm" "run" "typecheck" ];
};
```

If the quick hook does not reproduce the failure, desvio says so and refuses to bisect rather than name whichever branch the search happened to stop on. It refuses in three other cases too, for the same reason: when the base itself fails the gate (upstream, not you), when nothing fails on a second run (a gate that will not fail twice cannot be bisected), and it reports a break that needs two branches as a combination rather than accusing one of them.

The tree is left exactly as it failed, including after Ctrl-C. Look at it there — but do not fix it there, because the next build resets and cleans it. Fixes belong on the topic branch.

## Configuration

Set these options under `config.desvio`. Use strings for live paths. Relative paths start in the directory where you run the app. A Nix path such as `./manifest.txt` puts a copy in the store.

| Option | Default | Purpose |
|---|---|---|
| `repo` | required | Existing Git checkout |
| `branch` | `"desvio"` | Integration branch, reset on each build |
| `name` | `branch` | Display name |
| `base` | remote HEAD | Base commit, tag or branch |
| `remote` | `"origin"` | Primary remote |
| `worktree` | `"build-tree"` | Disposable worktree |
| `state` | `"state"` | Logs, stamps, decisions and build lock |
| `manifest` | `[ ]` | Ordered list of strings, Nix path or live filename |
| `cleanKeep` | `""` | Extra `git clean` arguments such as `"-e node_modules"` |
| `autoResolve` | `true` | Enable automatic resolution, including custom resolvers |
| `resolverModel` | `"opus"` | Claude model |
| `resolverEffort` | `"high"` | Claude effort |
| `suspect` | `"warn"` | `"fail"` stops on a flagged resolution |
| `bisectGate` | `"ask"` | Set `true` or `false` to always or never bisect |
| `interactive` | terminal detection | Set `true` to read stdin or `false` to suppress prompts |
| `runtimeInputs` | no extras | Function returning packages to add to `PATH` |

### Hooks and tasks

Each hook or task is a Nix function. It receives `{ pkgs, lib, system, config }` for the current system, where `config` contains the supplied Desvio options. Use `_:` if the command needs none of these. The function can return an argument list, an executable Nix package or path, or a string of Bash commands. Strings run with `set -euo pipefail`. Use a list to pass arguments literally.

```nix
config.desvio.hooks = {
  install = _: [ "npm" "ci" ];
  build = _: "npm run build";
  verify = { pkgs, ... }: pkgs.writeShellApplication {
    name = "check-project";
    runtimeInputs = [ pkgs.nodejs ];
    text = ''
      npm run typecheck
      npm run lint
    '';
  };
};
```

Commands run in the worktree. They receive absolute paths in `DESVIO_ROOT` (the launch directory), `DESVIO_REPO`, `DESVIO_WORKTREE`, `DESVIO_MANIFEST` and `DESVIO_STATE`, plus `DESVIO_BRANCH`, `DESVIO_NAME`, `DESVIO_BASE` and `DESVIO_REMOTE`. Read these at runtime. Nix evaluates hook functions before any fetch or merge. Treat commands as trusted code and keep secrets out of the Nix store.

| Hook | When it runs |
|---|---|
| `preflight` | Before resetting or cleaning an existing tree. Exit nonzero to stop. |
| `install` | Install dependencies after assembly |
| `seed` | Supply ignored or generated files |
| `build` | Compile the project |
| `verify` | Check the result |
| `verifyQuick` | Replace `verify` during bisect probes |
| `nextSteps` | Print instructions after a successful build |
| `resolveConflict` | Resolve conflicted files. Receives the topic and subject. Leave stdout empty on success or print a concern to flag the resolution. |
| `resolveDeletion` | Receives the topic, subject, path and class (`deleted-by-them` or `deleted-by-us`). Print `delete`, `keep` or `handled`. Use `handled` only after settling the index yourself. |

All hooks are optional. A failing install, seed, build or verification command stops the sequence, preserves its exit status and offers a bisect. Write resolver diagnostics to stderr. A nonzero resolver exit leaves the conflict for inspection. When only `resolveConflict` is defined it also handles delete/modify conflicts and must settle those index entries itself.

Each entry in `tasks` adds a `desvio-<name>` app. Choose names starting with a letter or digit and use letters, digits, `_` and `-`. The names `build` and `abort` are reserved. Arguments after `--` are appended to the task command. A string task receives them as shell positional parameters. Use `nix flake show` to list apps.

```sh
nix run .#desvio-build -- --help
nix run .#desvio-build -- v1.4.0
nix run .#desvio-build -- origin/main~10
nix run .#desvio-build -- --assemble-only --no-resolve
```

## Tests

Run `nix flake check` in the Desvio repository. It runs the Git regression suite in temporary repositories and checks a consumer flake against a real merge, including both resolver hooks, task arguments and a failing gate. Conflict tests use local stand-ins for Claude.

## Known sharp edges

- **A stale rerere resolution can be wrong.** rerere matches on conflict text, so a resolution recorded from one merge can replay into a different one. desvio refuses to commit a file that still holds conflict markers, but a resolution that dropped a side leaves no markers to find. The gate is what catches it — and once a bad resolution is recorded, every later build replays it silently and reports a green *conflict replayed from rerere*. To be rid of one: `nix run .#desvio-build -- --forget <branch>`, which merges that branch with rerere off so the conflict comes back, forgets the recorded answer, and records the replacement. One build fixes it permanently. A **rebased** branch needs none of this: rerere keys on the text of the conflict, so a rebase produces a different conflict and the stale entry simply stops matching.
- **A stale deletion decision can be wrong, and nothing textual catches it.** A file judged dead stays judged dead: if a later branch adds the first reference to it, the recorded `delete` replays and takes the file out from under that reference. There are no markers for this and no check that fires — the gate is what catches it, and the gate is not universal. `nix run .#desvio-build -- --assemble-only` never runs it, and a config with no `hooks.verify` hook only warns. In those two modes a stale deletion exits 0 silently. `nix run .#desvio-build -- --forget <branch>` re-asks.
- **A clean merge is not a correct merge.** See above.
- **Bisecting shares one `node_modules`.** Probes clean with the same `DESVIO_CLEAN_KEEP` as a build, so an install hook without a lockfile stamp reinstalls at every probe. And a failure caused by something `KEEP` preserves follows the search all the way down to the base, where desvio reports it as upstream's — which is why that verdict raises the possibility itself.
- **A bisect finds *a* break, not every break.** Binary search returns a pass→fail pair it actually observed, so the branch it names is genuinely broken there. If two branches are independently broken you will find the second one on the next run.
- **One worktree.** Anything that reads the tree while desvio rewrites it will misbehave; that is what `hooks.preflight` is for.
- **A base on another remote is not fetched for you.** `nix run .#desvio-build -- fork/main` resolves against whatever `fork/main` was at your last fetch of it, unless the manifest also names a `fork/` line. The fetch set comes from the manifest, not from the base.
- **The agent needs `claude` on your PATH** and uses your account.

## Example

[`examples/paseo`](examples/paseo) is a complete working configuration for [Paseo](https://github.com/getpaseo/paseo) — preflight against a running daemon, npm install gated on the lockfile, a generated-types seed, typecheck and lint as the gate — plus the scripts that run, package, install and tear down what comes out.

## Licence

Apache 2.0.
