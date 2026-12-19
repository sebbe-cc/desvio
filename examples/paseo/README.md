# Desvio for Paseo

Use the [Paseo template](template/flake.nix) to build your own [Paseo](https://github.com/getpaseo/paseo) checkout. Create the build directory outside that checkout.

```sh
git init ~/.paseo-fork
cd ~/.paseo-fork
nix flake init -t 'git+https://source.tanstack.com/@sebbe-cc/desvio.git#paseo'
git add flake.nix .gitignore
```

Edit `config.desvio.repo` and `config.desvio.manifest` in `flake.nix`. Set the bundle name and other Paseo settings in `settings`. The flake supplies Node.js and loads the task implementations from its pinned Desvio input. Packaging and installation target Apple Silicon macOS.

The preflight hook refuses to rebuild a tree used by a daemon. It also stops if it cannot determine the daemon's working directory with `/proc` or `lsof`. The install hook runs `npm ci` when the lockfile changes and records the stamp after success. The seed hook copies missing Expo router types from the checkout. The build hook compiles the server. Verification runs typecheck and lint, with typecheck alone for bisect probes.

## Tasks

Build first, then run each task with its Nix app. Pass flags after `--`, for example `nix run .#desvio-stop -- --dry-run`.

```sh
nix run .#desvio-build
nix run .#desvio-package && nix run .#desvio-install
```

**`nix run .#desvio-start`** swaps the daemon on your real `~/.paseo` for the one in the build tree, then launches the desktop app against it. Stopping a daemon kills every agent process — conversations resume on the next prompt, but a turn in flight right now is lost, so it lists what it is about to kill and asks. `--no-desktop` starts only the daemon, `--yes` skips the prompt.

**`nix run .#desvio-stop`** tears all of it down again. Quitting the app from the Dock is not enough — `keepRunningAfterQuit`, pinned by `install.nu`, leaves the daemon serving with no window open, and every agent turn hangs off the daemon, not the window you closed. This finds the app, the daemon (on the real home and the throwaway ones `desktop.nu` and `start.nu` use), and the agent processes underneath it, and stops all three in the right order — app, then daemon, then whatever it left behind. `--dry-run` lists what it would kill without touching anything; `--keep-app` and `--keep-daemon` narrow the sweep.

**`nix run .#desvio-desktop`** launches only the desktop app, against the daemon already on `127.0.0.1:6767`. `npm run dev:desktop` cannot do this: it uses the checkout's `.dev/user-data`, where `manageBuiltInDaemon` defaults to true, so the app starts its own empty daemon and connects to that instead. The symptom is a sidebar of skeletons that never resolve and nothing in the log to explain it. So this script uses a throwaway home, pins the desktop settings, asserts that Electron agrees about the userData path, and seeds the host entry over CDP.

**`nix run .#desvio-package`** builds `Paseo.app` with its own bundled daemon. After you install it the app stops reading the build tree, so you can rebuild whenever you like. Three things in it are worth knowing before you copy it elsewhere:

- The version becomes `<upstream>-<name>.<yymmdd-HHMM>`, a semver prerelease of upstream's version. `260814-0750` is one alphanumeric identifier because semver forbids leading zeroes in a numeric one, so `.0750` would be invalid.
- That version ranks *below* upstream's stable release of the same number, so a working updater would replace your build with stock Paseo. What prevents it is that `-c.mac.target=dir` publishes nothing and therefore writes no `app-update.yml`. The script asserts the file is absent rather than assuming it.
- `packages/app/app.config.js` derives Android and iOS version numbers from `package.json` on every Expo config load, including a web-only export, and accepts only `X.Y.Z` and `X.Y.Z-beta.N`. The script widens that pattern in the tree and restores it afterwards. If upstream edits the pattern, the exact-string match fails and the script stops instead of silently skipping.

By default it installs as `Paseo Plus.app`, beside a stock Paseo rather than over it — with its own `appId`, so LaunchServices is not left choosing between two bundles claiming `sh.paseo.desktop`. Set `settings.PASEO_PRODUCT_NAME = "Paseo";` in the flake to replace stock instead. The rename is cosmetic on purpose. `main.ts` hardcodes `app.setName("Paseo")` and derives userData from that, not from the product name, so both bundles read the same hosts, settings and conversations. The same directory holds Electron's single-instance lock, which is why this gives you two icons to choose between rather than two apps to run at once: launch the second while the first is up and it just brings the first forward. It is also why `install.nu` warns if it finds a stock `Paseo.app` already there — the daemon settings below are pinned into that same shared file, so both bundles end up managing their own background daemon, not just this one.

A renamed bundle also gets a badged icon — a small plus drawn into the top-right corner, so the two apps are told apart by more than their name. `auto` (the default) badges whenever `PASEO_PRODUCT_NAME` is not `Paseo`; set `PASEO_LOGO_PLUS=0` to keep the stock icon regardless, or `1` to force the badge either way. Needs ImageMagick (`brew install imagemagick`) — under `auto` its absence is a warning, and the build proceeds with the stock icon; asked for explicitly with `=1` and nothing to badge with, it stops instead. The work happens in `logo-plus`, a helper next to these scripts rather than a task of its own — it has exactly one caller and no reason to be typed by hand. Icons under 48px keep the plain mark; below that the plus is a grey smudge, not a different icon.

The bundle is re-signed ad-hoc in full. electron-builder signs only the outer binary, and dyld refuses to map the bundled Electron Framework — a different team ID — into an ad-hoc process, so the app dies at launch before any of its own code runs.

**`nix run .#desvio-install`** puts that bundle in `/Applications` and pins `desktop-settings.json` so the app manages its own daemon. Deliberately not part of packaging: the two halves fail for unrelated reasons — Expo and electron-builder on one side, a running app or a busy port on the other — and retrying a two-second copy should not cost a five-minute rebuild. It also writes into the real userData directory, which is worth asking for rather than receiving as a side effect. Re-runnable on its own because the bundle survives rebuilds: `release/` is gitignored and desvio's `git clean` does not pass `-x`. It reads the version out of the bundle's `Info.plist`, so what it reports is what it is installing even days later. It also refuses to replace a bundle whose own daemon is still running — quitting the window is not enough, since `keepRunningAfterQuit` keeps the daemon up with no window open — and names `desvio run stop` as the way out.
