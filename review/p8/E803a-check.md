# Check of card E803a (commit 868f9b1e), `pitwall machine install` and `remove`

Checker: Opus, read-only. Read: `git show 868f9b1e`, `tasks/E803a.md`, `CONTRACTS-8.md` 4.1 to 4.5, 5, 10.2, 11, 12, 14 (D2, D4), `AGENTS.md`, `engine/cli/src/machine_ssh.rs`, `engine/cli/src/machine.rs` (`evaluate_run`, `probe_with`, `not_answered`), `engine/cli/src/bin/pitwall.rs` (the `machine` entries, `token new`), `engine/net/src/pairing.rs` (`check_device_name`, `forbidden`), `deploy/machine.sh` (as 4.3), `deploy/*.plist.template`, `engine/cli/tests/e803a_*.rs`, `engine/cli/tests/support/machine_fakes.rs`. I ran no real ssh, scp, launchctl, systemctl or sudo.

Test run (once, no gate running): `cd engine && cargo test -p pitwall-cli --test e803a_machine_install` passed 12 of 12. I did not run `e803a_step_timeout` or the unit tests, because the brief allowed only the one run.

Counts: 0 blocker, 0 major, 4 minor.

## Checked, nothing found

- **Scope.** The commit changes only `engine/cli/src/machine_install.rs` and the two new unit templates. No public name, signature or doc comment changed: the diff removes only the `not_built` bodies and two imports. No `not_built("E803a")` is left. No `Cargo.toml`, lock file or test changed. No new dependency: `tempfile` was already a dev-dependency.
- **Nothing runs before the probe passes, and nothing runs after a failed step.** `checked` (SSH name, test options, device name) runs before the first line, and a refusal writes nothing to `out` (`install_within`, 255-261). Step 1 runs only mode `probe`, which changes nothing (D3). `root` runs only after a ready probe, a home that passed `check_home`, and a `PW_PATH`. Every `fail` line, and every line that cannot be written, ends in `return false` (276-277, 319-320). `programs_for`, including the local `pitwalld --build`, runs inside step 3 and before scp, as 5.1 says.
- **The token (5.2).** It is read from the lines of mode `token` in memory, and checked: the ID with `is_valid_id`, the token as 64 lower-case hex. It is written once, in the `credential` line on `out`, after the `credential ok` line. `ScriptStep::go` never logs the lines, only the status and `cut` (594-600). The error of `credential_line` names only the host. The token is never in an argument, the assignments or a file. `PW_NAME` is the checked `--device-name`, sent only in mode `token`. `check_device_name` refuses `\n`, `\r`, NUL and the other forbidden scalars, and normalizes nothing. So the name that was checked is the name sent, and the token is made for that name. The key order comes from a `#[derive(Serialize)]` struct. The pitwall tool has no tracing subscriber, so no `tracing!` line can reach stdout.
- **Values from the machine.** The home goes into a service file only after `check_home`. That uses the `check_root` pattern, so no `%`, `$`, `\`, space, `;` or `&` reaches a unit or plist (systemd specifiers and `$VAR` expansion are excluded). `os` and `arch` are exact words, and they only pick a template or a folder. The user is `clean`ed in every text. The host name and address in the credential line come cleaned from `machine.rs`. Texts and commands are built only from the SSH name (rule 1), the root (rule 8), the cleaned user and `BUILD`. No word the script prints after `fail` is ever shown; it only selects a fixed text. The assignments hold no value from the machine.
- **Test root, port and labels.** All come from `target()`. `label()` adds `.<suffix>` or `-<suffix>`, matching the script's `$engine`, `$keeper`, `$unit_engine` and `$unit_keeper`. So a test plist's `Label` is the label that the script boots out. The credential URL uses `target.port`. No test calls `install()` or `remove()`, or uses `Programs::default()` or `local_tailscale()`. The tests that use the stable target (`/opt/pitwall`, `PORT_STABLE`) all run with the fake `ssh`, `scp` and `tailscale`.
- **Unit templates.** The engine unit is byte for byte the text of 5.3, and `e803a_units_render` asserts it. The Keeper unit has the same form with `--role keeper`, `Restart=always`, `RestartSec=1`, `LimitNOFILE=4096` and the Keeper logs, and it has no `KillMode` and no `Environment`. That matches 5.3 and the Keeper plist, which has no `EnvironmentVariables` either. Both are user units that run `<root>/bin/pitwalld` as the user, from a root that `mine` checked. The only environment is the engine's `PATH` and `LANG`, from the contract.
- **Copy.** It sends exactly `pitwalld`, `pitwall`, and `engine.{plist,service}` and `keeper.{plist,service}` into `<root>/state/tmp/install/`. The temp folder is `temp_dir()/pitwall-install-<new id>`, created with mode 0700 and without `recursive`, so an existing path or link makes it fail. It is removed on every path, including errors and timeouts.
- **Timeouts.** The copy and every run of the script get `step_wait` (`MACHINE_STEP_TIMEOUT` by default). The probe gets `MACHINE_PROBE_TIMEOUT`, and `pitwalld --build` gets `TOOL_TIMEOUT` with `kill_on_drop`. When a step runs out of time, the tool kills ssh, or scp's whole process group (E801a), and fails the step. The remote shell may finish what it was doing until its next print (SIGPIPE): for example, services that were bootstrapped stay loaded. 5.1 accepts this ("what the earlier steps made stays", and each step can run again), so I make no finding.
- **`remove`.** It runs only mode `remove` on the target's own root, suffix and `PW_IN_ROOT`. It refuses before anything runs (status 2) for a bad argument.
- **Exit status.** 2 for a refused argument (`checked` or `target`), 0 when every step passed, 1 otherwise.
- **The card's unit tests.** All five cases exist and test the rule:
  - escaping of `&`, `<` and `>` (each alone in a plist), and none in a unit;
  - `label` for both OSes, with and without a suffix;
  - `credential_line` with the lines in the other order, with `end ok` between them;
  - `BUILD` with no line end, and with `\r\n`;
  - a Mac with home `/Users/marc`: the copied plists are compared, and `PW_PATH` comes from the plist.

  None mocks what it tests, and none runs a real ssh, launchctl or systemctl.
- **Rules.** No `unwrap` or `expect` outside the tests. Errors are logged with their cause. `say` and `write_line` write synchronously, but the skeleton's `&mut (dyn Write + Send)` signature requires that, so it is not the builder's choice.

## Findings

### 1. minor: when SSH fails in step 1, the step text repeats "Not checked" seven times; on a timeout, no check lines are printed

`engine/cli/src/machine_install.rs:464-491`.

Evidence. **Status 255:** `probe_with` returns `Ok`. Under the amended 4.4, `evaluate_run` marks every check but `ssh` as `ok:false` with the text "Not checked: the machine did not answer.". Eight required checks then match `needed`: `ssh`, `system`, `tailscale`, `tailnet`, `root`, `disk`, `git` and `gh`. `texts.join(" ")` therefore makes the step text "Pitwall cannot reach build-box with SSH. … Connect once with `ssh build-box` … Not checked: the machine did not answer. Not checked: the machine did not answer. …", with the "Not checked" sentence seven times. The app shows that text on the install sheet.

**Timeout, or ssh does not start:** the step fails with the `ssh` text, but no check lines are printed. `machine probe` prints the 4.4 "not checked" lines in that case, so the two paths of the same "When SSH fails" rule behave differently. On a timeout, "cannot reach … with SSH" can also be false (the same point as finding 1 of E801b).

Smallest fix: when the `ssh` check is among `failing`, use only its `text` and `command` for the step. Join the texts only when the machine answered.

### 2. minor: `root_owner` gets a sudo command that 5.1 does not give, and `chown` follows a link

`engine/cli/src/machine_install.rs:625-628`.

Evidence: 5.1 gives a command only for `root_sudo`. For `root_owner` it gives neither a text nor a command. The builder adds `sudo chown $USER <root>` on the stable root. In mode `remove`, `root_owner` means only "the root is a link" (`[ -L "$PW_ROOT" ] && fail root_owner`). In modes `install` and `token` it also covers a link, because `mine` refuses links. In that case the text "belongs to another user" is false. `chown` without `-h` (BSD and GNU) changes the owner of the link's target. That target can be any folder an admin pointed `/opt/pitwall` to, for example on another volume. The risk is low, because only root can write `/opt`.

Smallest fix: leave the command empty for `root_owner`, as 5.1 does, and keep the text. Or ask the lead to add a text for a link.

### 3. minor: with `--update --device-name`, the `tailnet` line says `"required":false`, but the install stops on it

`engine/cli/src/machine_install.rs:474-479`.

Evidence: the check lines come from `evaluate(update = true)`, where `tailnet` is not required. `needed` then makes it block whenever `device_name` is set. The app sees a check that is not required, failing, and a `probe fail` with its text. The lines contradict each other. I agree with the rule itself (see the safe defaults below); only the line is off.

Smallest fix: when `args.device_name.is_some()`, write the `tailnet` line with `required: true` (clone the `CheckLine`, set the field, then call `json()`).

### 4. minor: `programs_for` falls back to a path relative to the working directory

`engine/cli/src/machine_install.rs:158` and `162-165` (`unwrap_or(Path::new(""))`).

Evidence: if `tool` has no parent folder (`pitwall`), or its folder has no parent (`/pitwall`), the programs resolve from the current directory. The code would then copy `./pitwalld`, or `Resources/engines/linux-<arch>/`, under the working directory. `current_exe()` returns an absolute path, so this cannot happen today, and the build check still applies. It is still a silent default on the path of programs that get installed on a machine.

Smallest fix: return `MachineError::Options("The folder of this tool is not known.")` when a parent is missing.

## The builder's safe defaults

1. **Fixed texts for the words that 5.1 does not name** (`folders`, `program`, `build`, `codesign`, `service`, `engine`, `keeper`, `token`, an unknown word, and a timeout of a step): agreed. Each is a fixed sentence built from the SSH name, the root, the cleaned user or `BUILD`, and never from what the script printed. The one exception is the `root_owner` command (finding 2).
2. **No sudo command for a test root:** agreed. A test root is usually under `/tmp`, where a link or another user's folder can be planted. This matches `machine.rs` and finding 2 of the E801b check.
3. **The probe step's text on failure:** joining the failing checks' texts and taking the first command is fine when the machine answered. It is wrong when SSH failed (finding 1).
4. **`tailnet` required with `--device-name`, even with `--update`:** agreed. Without it, the URL of the credential would carry an empty address, or one the client's own Tailscale never confirmed, and the app would store a token for it. 5.5 runs an update without `--device-name`, and `deploy-host.sh --token` keeps its own path, so no update path is blocked. Only the `required` flag of the line disagrees (finding 3).
5. **A bad device name refused with status 2:** agreed. It is a refused argument, checked before anything runs, the same as the probe's.
6. **`remove` prints `run`, then `ok` or `fail`:** agreed. It is the step form of 5.1 and 4.5, and it gives the app a live line during `PW_KEEPER_PAUSE`. The doc comment of `remove_with` says "one step line `remove`". The builder's report should name that difference.

## Outside this card (not counted, for the lead)

- `mine` in `deploy/machine.sh` checks for a link only at the last part of the root. Suppose another user of the machine plants `/tmp/x -> /opt` and the owner gives `--root /tmp/x/pitwall`. Then the test install passes `mine`, puts its programs into the stable root's `bin/`, and `remove` deletes the stable `state/service.json`. This needs the owner to pick that exact path. The drill root `/tmp/pw-p8` is safe, because its last part is checked. The owners are E801a (`target`) and E802 (the script).
- If the `credential` step fails after `pitwall token new` ran (a line that does not parse, or output that was cut), the machine keeps a device with a token that nobody holds. The contract has no cleanup for it.
