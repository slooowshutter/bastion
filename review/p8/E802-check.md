# Check of card E802 (commit 3edf6fb6, contract copy 9216fc28)

Counts: 0 blocker, 1 major, 3 minor.

Scope respected: 3edf6fb6 changes only `deploy/machine.sh` (2 lines and 2 comments) and the new `engine/cli/tests/e802_machine_script.rs`. 9216fc28 is the lead's copy into CONTRACTS-8.md 4.3. The script inside 4.3 and `deploy/machine.sh` are byte for byte the same (I extracted the code block and ran `diff`). All 13 test names of 15.2 are there, with 10 more `e802_` tests. `rustfmt --check --edition 2024` passes on the test file.

Tests not run: `df -g ~` shows 8 GB free, below the limit of 15, so I only read the code. No gate was running.

## Findings

1. **major**: `deploy/machine.sh:36`, `:65`, `:72` (CONTRACTS-8.md 4.3 lines 177, 206, 213). If another user plants a link at the root, the script follows it. The new probe check does not stop this, and the folder the link points to receives the install.
   - Evidence: `[ -d ]` and `[ -O ]` follow links. The builder's own test `e802_probe_runs_no_program_of_another_user` relies on this: the link is the user's, its target `/usr/bin/true` is root's, and `-O` is false. So a link `/private/tmp/pw-p8` that belongs to another user and points to a folder of the owner gets these results:
     - The probe prints `root mine`.
     - `make_root` passes `root_owner`, makes `bin/` and `state/` in the target, writes the test `settings.json` there if the target has none, and runs `rm -rf <target>/state/tmp/install`.
     - `install` moves the new programs into `<target>/bin/`, writes `state/service.json` and the plists there, and bootstraps jobs whose `ProgramArguments` are `/tmp/pw-p8/bin/bastiond` (`deploy/launchagent.plist.template:9`, `keeper.plist.template:12`, both `KeepAlive`).
   - What the owner of the link can then do: swap it at any later time, and launchd runs that user's program as the owner at every restart. They can also swap it between the `-O`/`-x` tests and the run, in the probe at line 65 or in `tool` at line 26.
   - The path is public: the drill root `/tmp/pw-p8` is in CONTRACTS-8.md 16.2. If the link points to `/opt/bastion`, the drill install replaces the stable programs, overwrites the stable `service.json` with the test labels, and loads a second engine on the stable store.
   - Why major and not blocker: this needs a second local account on the drill Mac. Linux with `fs.protected_symlinks=1` (the Ubuntu default) refuses to follow such a link in `/tmp`. macOS does not. The builder's comment at line 64 names exactly this threat ("a root under /tmp can be another user's"), but the change handles only a real folder of another user.
   - Smallest fix (a contract change, needs the lead's yes):
     - Probe: `if [ -L "$PW_ROOT" ]; then say root other; elif [ -d "$PW_ROOT" ] && [ -O "$PW_ROOT" ]; then say root mine ...`.
     - Line 65: add `[ ! -L "$PW_ROOT" ] &&` in front.
     - Line 72: `{ [ ! -L "$PW_ROOT" ] && [ -d "$PW_ROOT" ] && [ -O "$PW_ROOT" ]; } || fail root_owner`.
     - A real folder of the owner directly under the sticky, root-owned `/private/tmp` cannot be swapped afterwards, so `install` needs no check of its own. For a deeper root, also require that the folder above it belongs to the user or to uid 0: `ls -ldn "$(dirname "$PW_ROOT")" | awk '{ print $3 }'`.
     - Tests: a root that is a link to a folder of the user, with `bin/bastiond` the fake. Expect `root other`, `engine none` and no `old-bastiond --build` call in the probe, and `fail root_owner` with the target unchanged in the mode `root`. This test also proves the root clause of line 65, which no test proves today (removing `[ -O "$PW_ROOT" ] &&` from line 65 keeps every test green).

2. **minor**: `deploy/machine.sh:143` (4.3 line 284). If `PW_NAME` starts with `-`, `bastion` reads it as an option.
   - Evidence: `tool token new "$PW_NAME"` runs `bastion --root R token new <name>`, and `name` is a plain clap positional (`engine/cli/src/bin/bastion.rs:294`). The name rule of CONTRACTS-7.md 1 allows a leading `-`, and `machine_ssh::assignments` refuses only line ends and NUL.
     - A name `-x` gets a clap error, so `fail token`.
     - A name `--help` prints the help with status 0, so `end ok` comes with no `device` or `token` line.
     - No code runs and nothing escapes the one argument (`e802_token_name_is_one_argument` proves that for quotes, `$( )`, backticks, `;` and `*`).
   - Smallest fix: `tool token new -- "$PW_NAME"`, plus the cases `--help` and `-x` in `e802_token_name_is_one_argument`, with `token-args` holding `--` and then the name. The other way: E801a refuses a device name that starts with `-`.

3. **minor**: `engine/cli/tests/e802_machine_script.rs:520` with `:1068-1096`. If a fake is missing, the script runs the real program, and one test uses the stable labels.
   - Evidence: the shell gets `PATH=<fakes>:/usr/bin:/bin`. Each fake is a link to the shared `e802-fake` in `CARGO_TARGET_TMPDIR` (`shared()`, lines 253-275). bash and dash skip a PATH entry whose `stat` fails. So if that file is gone mid-run (a `cargo clean`, a cleaner), `/bin/launchctl` runs for real.
   - `e802_install_macos_stable` runs with no suffix. The real call would then be `launchctl bootout gui/<uid>/com.marclamy.bastion.engine`, which stops the owner's stable engine on a Mac that runs one. This Mac has only `com.marclamy.bastion.local*`, so it is not exposed today.
   - The card says "A fake must never call the real program".
   - Smallest fix: in `World::run`, before the spawn, assert that `fs::canonicalize(self.fakes.join(name))` equals `fs::canonicalize(fake())` for `launchctl`, `systemctl`, `loginctl`, `sudo`, `codesign`, `defaults` and `sleep`.

4. **minor**: `engine/cli/tests/e802_machine_script.rs:1110-1113`. This `assert_eq!` (the units at `daemon-reload`) has no message, so a failure there does not show what the script printed. The card asks for that ("an assertion message shows the lines the script printed").
   - Lines 962, 1185 and 1188 also lack the message, but they come right after an assertion that shows the same text.
   - Smallest fix: add `"{}", run.show()`.

## Checked, no finding

- **`PW_` values as code or options.** Every use is quoted or is a plain assignment. There is no `eval`, no here-doc and no unquoted expansion, so no splitting or globbing. Arithmetic touches only `tries`. The `printf` formats are fixed and the values are arguments.
  - `PW_MODE` goes only into `case` (`e802_unknown_mode_fails` tries `$(touch)` and `; touch`).
  - `PW_ROOT` and `PW_SUFFIX` cannot start with `-` under 4.1 rules 7 and 8.
  - `PW_PATH` is the input of `sed`, not its program.
  - The `PW_` variables are not exported to children.
  - The one leading-`-` case is finding 2.
- **Mode `probe` changes nothing.** It runs only `df`, `sudo -n true`, `tailscale status`, `launchctl print`, `defaults read`, `systemctl --user show-environment`, `loginctl show-user`, `--version` of the tools, and `bastiond --build`. `bastiond --build` prints `BUILD` and returns before it touches the root (`engine/cli/src/bin/bastiond.rs:63-66`).
  - The test compares the trees of the root, `HOME` and the fakes, with sizes and times, and the exact list of calls.
  - Whether `claude`, `codex`, `opencode` or `gh` write anything on `--version` is 4.3 text and cannot be seen through fakes.
- **Install writes only where 4.3 says.** It writes only to the root, `<root>/state/services` or `~/Library/LaunchAgents` by `PW_IN_ROOT`, and `~/.config/systemd/user`.
  - `sudo` runs only as `sudo -n mkdir -p` and `sudo -n chown` (mode `root`) and `sudo -n loginctl enable-linger` (Linux, only when linger is off).
  - The tests pin the exact `sudo` calls, and the fake `sudo` refuses any call without `-n` and never runs its arguments.
- **Plants inside the root.** The staging folder is under `state/`, which is 0700. A real folder of another user gives `root other` and `fail root_owner`. A root of another user, or a program of another user, now gives `engine none`. The one gap is the link of finding 1.
- **Change 1 (`esac < /dev/null`): right and enough.** Every command that runs after the shell has read the functions is inside the `case`. The commands before it (`id`, `uname`, and `sed` reading its pipe) do not read standard input, and the only text left to eat was `say end ok`. `e802_children_do_not_read_the_script` (a `claude --version` and a `bastion doctor` that read standard input) fails without the change under both shells, because bash reads a pipe one byte at a time and dash reads small blocks.
- **Change 2 (`-O` root and program before `bastiond --build`): right.** It closes the run of another user's program in a probe of a real folder in `/tmp`, matches `root other`, and keeps `engine <build>` for the owner's root. It is not enough on its own: see finding 1.
- **Tests run against fakes, not the system.** `HOME` and the root are under `/tmp` (`tempfile ... tempdir_in("/tmp")`). The environment is cleared. `launchctl`, `systemctl`, `loginctl`, `sudo`, `codesign`, `defaults`, `tailscale`, `xcode-select`, `uname`, `sleep` and the tools are one recording fake that uses only `/bin/cat`, `/bin/rm` and `/bin/ls`. Every test runs under `/bin/sh` and `/bin/dash` (both present). The fakes are POSIX. Waits are counted through the fake `sleep`, with no real sleep and no sleep in Rust.
  - The real system is reached only on purpose: `/usr/bin/git`, which `e802_git_shim_not_run` proves is never run, and `/usr/bin/true`, a harmless target.
  - The risk if a fake goes missing is finding 3.
- **Each card line has a test that checks the rule.**
  - Order of `bootout`, then `bootstrap` of the Keeper only when it is not loaded, then the engine.
  - Codesign of both programs.
  - Rename checked by inode.
  - Units present at `daemon-reload`.
  - No `enable` for a test install, `enable` of both for a stable one.
  - `wait <n>` and `fail turns` after `PW_TURN_TRIES`, and `--now` with no look at the turns.
  - 4 `print` calls and 3 sleeps for `PW_JOB_TRIES=3`.
  - `fail engine` and `fail keeper`.
  - Remove: Keeper, pause, engine; the stable plists stay.
  - `settings.json` is never written over, `state` is 0700, and the staging folder is emptied.
