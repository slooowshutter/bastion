# Bastion: contract of part 24, a merge into main updates everything

**What it builds.** What the owner asked on 28 and 29 Nov (`notes/2026-11-28-owner-notes-updates.md`, up-1 to up-9): no more deploys by hand over ssh. A push to `main` builds the engine on GitHub and publishes a numbered release. The server Mac (the 14) installs it by itself once no chat runs a turn, and puts the engine of before back when the new one does not start. The same push uploads the iPhone app to TestFlight.

**Left for later, by the owner's word ("no need to think about versioning now", up-9):** a copy of the data before each update, going back to any older version, and Settings → About. The plan for them is in the notes (up-1).

**Card.** E2401, written by the lead: sections 2 to 4. The two workflows (section 1) are the lead's too.

## 1. The workflows

1. **`.github/workflows/engine-release.yml`** runs on each push to `main` that touches `engine/`, `proto/`, `deploy/`, `rust-toolchain.toml` or the workflow itself, and by hand. One run at a time.
   - **The number** is the highest tag `v<N>` plus one, starting at 1. It never repeats.
   - **The build**, on GitHub's Mac (`macos-26`, arm64): `cargo build --release --locked -p bastion-cli` with `BASTION_BUILD` = the commit's first 12 characters (as `deploy/deploy-host.sh`) and `BASTION_VERSION` = the number. The run checks that `bastiond --version` and `--build` say them.
   - **The files**: `bastion-engine-<N>-macos-arm64.tar.gz`, holding `bastiond` and `bastion` at its top, and `<that name>.sha256`: the 64 hex characters of its SHA-256, two spaces, the name.
   - **The release**: tag `v<N>` on the commit, title `Bastion <N>`, notes: the subject of each commit since the last tag (first parent), at most 16 KiB.
   - **No secret.** The host signs each program itself (`deploy/machine.sh`, `sign`), so macOS keeps its privacy grants. The job has `contents: write` only.
2. **`.github/workflows/ios-testflight.yml`** uploads a build on every push to `staging` or `main`, whatever the push changes.

The host reads the releases with no token: **the repository must be public.**

## 2. The version of an engine

1. `bastion_core::VERSION: u32`: `BASTION_VERSION` at compile time, 0 when it is not set or not a number. A build from a dev Mac is version 0.
2. `bastiond --version` prints it and a line end.

## 3. The look (bastiond)

An engine of the role `host`, on macOS, starts `<root>/bin/bastion --root <root> update` `UPDATE_FIRST_LOOK` after its start, then every `UPDATE_LOOK_EVERY`. Each run is the leader of a process group of its own, so it lives on when the script stops the engine's launchd job (launchd stops the job's group; tested on 29 Nov 2026). Its output is appended to `state/update.log`. The engine does not wait for it. Linux is left out: systemd stops every process of a unit.

## 4. `bastion update [--now]`

1. **One at a time:** `state/tmp/update.lock`, made with `create_new`. A lock older than `UPDATE_LOCK_STALE` is taken over.
2. **The look:** `curl -fsSL --max-time <UPDATE_LOOK_TIMEOUT> -H "Accept: application/vnd.github+json" <RELEASES_URL>`: the newest release, its `tag_name` (`v<N>`) and its `assets`.
3. **The decision**, with `installed` = what `<root>/bin/bastiond --version` prints (0 when it says no number):
   - N ≤ installed: up to date.
   - installed is 0: a build that the owner deployed by hand stays. `--now` installs N.
   - `state/update.json` says N failed: it is not tried again by itself. `--now` tries.
   - a chat runs a turn (`bastion chat list`, a state `running` or `starting`): a later run tries again. `--now` does not wait.
4. **The download**, into `state/tmp/update-<N>/` (mode 0700): the two files of this machine (`OS`, `ARCH`) by `browser_download_url`, each with `curl --max-time <UPDATE_DOWNLOAD_TIMEOUT> --max-filesize <UPDATE_DOWNLOAD_MAX_BYTES>`. Then: its SHA-256 is the one of the `.sha256` file; `tar -xzf` gives exactly `bastiond` and `bastion`, plain files (no link, no folder); `bastiond --version` is N and `--build` gives a build. The two programs move to `state/tmp/install`, where the script takes them. The folder is removed at the end, in every case.
5. **The install:** the script of `bastion machine` (`deploy/machine.sh`), mode `update`, run on this machine with `/bin/sh -s` (no ssh), with the values of `bastion machine` for this root: the label's suffix from `state/service.json`, `PW_BUILD` the new build, `PW_NOW` for `--now`. The mode is the install of `bastion machine install` without its service files: sign, check the build, wait for the turns, keep the engine of now as `.prev`, move the new programs in, restart the engine (the Keeper and its terminals stay), and `doctor` must say the engine answers and the Keeper holds.
6. **When it fails:**
   - `turns` (chats still ran after `MACHINE_TURN_WAIT`): nothing moved, a later run tries again, nothing is written.
   - `root_owner`, `build`, `codesign`: nothing moved; `state/update.json` says N failed.
   - any other word (the programs moved): the mode `back` with `PW_NOW` puts the engine of before back, and `state/update.json` says N failed and whether the engine of before came back.
7. **`state/update.json`**, written atomically: `{"version": N, "ok": true|false, "at_ms": …, "text": "…"}`.
8. **The status:** 0 when nothing had to happen or the install worked, 1 with the reason on standard error otherwise. Every line on standard error starts with the UTC time in seconds.

## 5. Limits

In `engine/core/src/limits.rs`.

| Name | Value | What |
|---|---|---|
| `UPDATE_FIRST_LOOK` | 2 minutes | After the start of a host's engine, before its first look |
| `UPDATE_LOOK_EVERY` | 10 minutes | Between two looks. GitHub answers 60 looks an hour from one address with no token |
| `UPDATE_LOOK_TIMEOUT` | 30 seconds | One look at GitHub |
| `UPDATE_DOWNLOAD_TIMEOUT` | 10 minutes | One file of a release |
| `UPDATE_DOWNLOAD_MAX_BYTES` | 256 MiB | One file of a release |
| `UPDATE_LOCK_STALE` | 30 minutes | A lock this old belongs to a run that died |

Reused: `MACHINE_STEP_TIMEOUT` (one run of the script), `MACHINE_TURN_WAIT`, `TOOL_TIMEOUT`.

## 6. Starting

The 14 runs a build of a dev Mac until it takes its first release: deploy this part once (`deploy/deploy-host.sh charlot`), then `ssh charlot /opt/bastion/bin/bastion --root /opt/bastion update --now`. From then on it updates itself. A later deploy by hand makes it a dev build again, which stays until the next `update --now`.

**Not built in part 24:** the Mac app's own updates (it carries its Local engine; `deploy/build-app.sh` as before), a Linux or Intel release, the Keeper's update (it stays as a deploy leaves it), the copies of the data and going back (up-1).
