# Check of E803b (commit ffd11ec4, `deploy/deploy-host.sh`)

Ran: `bash -n` (ok); `shellcheck` (exit 1: one SC2029 info, on dead line 270, see 3); the dry runs `build-box`, `--test --now build-box`, `--remove build-box`, `--test --restart-keeper build-box` (as expected); `cargo test -p bastion-cli --test e803b_deploy --test e13a_deploy` once, no gate running: 3 + 6 passed.

Counts: 1 blocker, 0 major, 5 minor.

## Findings

1. **blocker**: `deploy/deploy-host.sh` lines 226-228. The two `cp` write over `engine/target/deploy-programs/macos-arm64/bastiond` and `bastion` in place (same inode). The tool runs that `bastiond --build` on the client (`machine_install.rs` 177, `build_of` 676), so after the first deploy the kernel has the file's code signature cached. On Apple Silicon, the next deploy of a new build copies new bytes over that inode and the tool's `--build` is killed (SIGKILL). The tool then fails at step 3, so the deploy can't complete. The host is not changed, unless `--restart-keeper` was given (see 2). Evidence, run in /tmp on this Mac (arm64): compile two programs, `cp a out/prog; ./out/prog` gives exit 3, `cp b out/prog` (same inode) then `./out/prog` gives **exit 137**. Copying identical bytes still runs. `rm -f` then `cp` runs (exit 0). The dry-run tests can't see this. Smallest fix: before line 226, `run rm -rf "$programs/macos-arm64"`, or `run rm -f` the two files before each `cp`.

2. **minor**: lines 230-233. With `--restart-keeper`, the Keeper is stopped (every terminal ends) before the tool's probe, root, copy, build check and turn wait. If any of those fails (finding 1, a probe that is not ready, `turns` after 10 minutes), the host keeps its old engine with no Keeper until the next deploy or login. The old script stopped the Keeper at step 7, after the copy, the signing and the turn wait. Card and 5.4 ask for "stops the Keeper first", so this follows the contract. Chats are not cut: agent processes are children of the engine, not of the Keeper (CONTRACTS-3 decision 6). Smallest fix: run `"$tool" machine probe "$host" --update <test options>` before `stop_keeper`, or tell the lead that a failed `--restart-keeper` deploy leaves no Keeper.

3. **minor**: lines 250-253, 269-271, 290-292, 315-317. The SSH `else` branches (`scp`, `ssh ... chat list`, `scp` of the plists) can no longer run, because every SSH host exits at line 238. The card says those steps "stay for `--local` only". Line 270 is also the one `shellcheck` flags (SC2029, exit 1). Smallest fix: keep only the `--local` side of these four `if`s.

4. **minor**: lines 197-199. `--remove <host>` runs `engine/target/release/bastion` without building it. In a clean checkout it fails with "No such file or directory". After an old build it runs that commit's `machine remove`. The old `--remove` needed no build. Smallest fix: before line 198, `[ "$dry" = 1 ] || [ -x "$tool" ] || { printf 'deploy-host.sh: %s is missing: build first\n' "$tool" >&2; exit 1; }`. The stale case would need the remove moved after the build.

5. **minor**: lines 2-3, 10, 14, 129. The header still describes the old remote steps (`--now` "see step 4b", which now runs for `--local` only; `--remove` "removes their LaunchAgent files"). Nothing says an SSH host now goes through `bastion machine install --update` / `remove`. Smallest fix: one header line for that, and change "step 4b" to "the tool's turn wait".

6. **minor** (for the owner, no code fix in this card): `--test` now passes the tool's test options. So the first `--test` deploy on the 14 writes `/opt/bastion-test/state/settings.json` with `{"projects_folder": "/opt/bastion-test/projects"}` when that file is missing (`deploy/machine.sh` 76-78, rule 7). From then on, the test engine clones and creates in `/opt/bastion-test/projects` and no longer in `~/Documents/Code`. The contract wants this, but the owner will see the change. Fix: say it in the card report or the owner note.

## Checked, no finding

- Stable and test can't swap. `root`, `port` and the suffix all come from the one `--test` flag (lines 78-88, 193). Without `--test`, no test option is passed. `bastion`'s global `--root` reads no environment variable (`bastion.rs` 20-22). Rule 7 refuses a partial set. `stop_keeper` uses the `.test` Keeper label for `--test`.
- The Keeper is not restarted without `--restart-keeper`. The tool runs `gui_job keeper || bootstrap` (`machine.sh` 113) and boots out the engine only.
- No host is left without an engine through a missing wait. The tool waits up to `MACHINE_JOB_WAIT` (40 s, longer than ExitTimeOut 30) for the old job to go before `bootstrap` (`machine.sh` 108-114). The programs are renamed only after the build check and the turn wait.
- `--now` is passed only when asked. The tool's turn wait uses the old `bastion`, as before.
- The device token stays private. No `--device-name` is passed. `--token` is unchanged (prints the token by design, logs nothing).
- `--remove` touches what it did before (the Keeper, then a pause, then the engine, then both plists), plus `<root>/state/service.json`, which only the tool's install makes. The root and its data stay.
- The host name never reaches a shell string. It goes to the tool as an argument (rule 1 checks it) and to `ssh` as an argument in `stop_keeper`. A leading `-` is refused at line 61.
- The E13a tests pass for the right reason. They drive only `--local` and `--print-plist`, whose code the commit leaves as it was. `--print-plist home-mac` exits at line 179, before the new code.
- No file outside the card changed: only `deploy/deploy-host.sh`.

## Round 2

Checked `git diff ffd11ec4..67dc56e6`. Ran: `bash -n` (ok); `shellcheck` (exit 0, nothing printed); `cargo test -p bastion-cli --test e803b_deploy --test e803b_deploy_twice --test e13a_deploy` once, with no gate running: 3 + 1 + 6 passed.

Counts: 0 blocker, 0 major, 2 minor new (7, 8). Of round 1, finding 1 is fixed, 3 and 5 are fixed, 4 is fixed for a missing tool only, and 2 and 6 are still open as written.

- **Finding 1 is fixed for real.** Line 231 is now `run rm -rf "$programs/macos-arm64"`, before the `mkdir` and the two `cp`, so each deploy writes new files (new inodes). I repeated the round 1 test in /tmp with the same steps (remove the folder, `mkdir -p`, `cp`, run) across four builds of different sizes, a, b, a, b: exits 3, 0, 3, 0, none killed. The control in the same run (a `cp` over the program that ran, same inode) still gives exit 137. So the old sequence would still be killed, and the new one is not. The `rm -rf` path is `$repo/engine/target/deploy-programs/macos-arm64`, and `$repo` comes from `pwd -P`, so it is never empty. A dry run only prints it.
- The `--local` steps are unchanged in effect. The removed `else` branches were reached only by an SSH host, and since round 1 every SSH host has exited at the tool call. The E13a tests still pass.
- `--remove` now stops with "is missing: build first" when the tool is not built (no check in a dry run). A stale tool from an older commit is still used as it is, so finding 4 stays minor.

7. **minor**: `engine/cli/tests/e803b_deploy_twice.rs` (new file). The card says "You may change: deploy/deploy-host.sh" and "Tests that you add: none in Rust", and AGENTS.md rule 2 limits changes to that list. You named the test in your command, so you know about it. The test only checks that the dry-run order is `rm -rf`, then `mkdir`, then `cp`; it can't show the kill itself. Smallest fix: keep it if you accept it, or drop the file.

8. **minor**: line 15. `--remove` still says it "removes their LaunchAgent files". For an SSH host it now also removes `<root>/state/service.json`, through the tool. Harmless (only the tool's install makes that file). Smallest fix: none needed, or say "the services" instead of "their LaunchAgent files".
