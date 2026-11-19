# Check of card E801b (commit 0e677c39), `pitwall machine probe`

Checker: Opus, read-only. Read: `git show 0e677c39`, `tasks/E801b.md`, `CONTRACTS-8.md` 1, 4.1 to 4.5, 11, 12, 14 (D1, D3), `AGENTS.md`, `engine/cli/src/machine_ssh.rs`, `engine/cli/tests/e801b_machine_probe.rs`, `engine/cli/tests/support/machine_fakes.rs`, `engine/cli/src/doctor.rs` (`git_new_enough`), `engine/net/src/pairing.rs` (`forbidden`), `engine/net/src/ws.rs` (`TailnetSelf::load`, `json_of`, `is_tailnet_address`), `apple/MacApp/Sources/PitwallMacUI/Hosts/AddMachineSheet.swift`. No real `ssh` was run.

Test run (once, no gate running): `cd engine && cargo test -p pitwall-cli e801b_` passed 10 of 10 unit tests (`machine::tests`) and 19 of 19 acceptance tests.

Counts: 0 blocker, 1 major, 6 minor.

## Checked, nothing found

- Only `engine/cli/src/machine.rs` changed. No public name, signature or doc comment changed. No `not_built("E801b")` is left, and no `Cargo.toml` or lock file changed.
- `crate::doctor::git_new_enough`: a public function of the skeleton (S8b, d21fb001) that E810 built (1205fe9c, 59644cab, merged on this base). Calling it changes no file and keeps the git rule in one place with `doctor` (12: "doctor uses it"). It reads only `git version <major>.<minor>`, so a crafted line cannot pass a git older than 2.31. Fine.
- Rule 5, cleaning. Every machine string that reaches `value` or `text` goes through `clean` (control characters and `forbidden` removed, then 200 characters): the user (213), `BackendState` (253), `icloud` (318), `linger` (332), each tool version (346, 360, 369, 378) and the engine build (225, also used in the text at 387 and on the end line). The values of `system`, `root`, `desktop` and `systemd` are fixed words, and the `tailnet` value is an `Ipv4Addr`. The SSH name and the root inside texts were already checked by rules 1 and 8. `host_name` is cleaned, cut to `DEVICE_NAME_MAX`, and becomes `machine` when empty. Whatever the machine prints, the output is at most 17 check lines plus the end line, sent to standard output in one write, with the log on standard error. `Probed.user` and `Probed.home` stay raw, as their doc comment says, and the probe never prints them.
- Parsing. Each line is split at its first space only, and an unknown key is ignored. `one_of` only accepts exact words. `digits` takes digits only, and the multiply is checked (`checked_mul`). The machine's JSON must be an object. serde_json's depth limit stops very deep nesting. Indexing a `Value` never panics. There is no `unwrap` or `expect` outside the tests, and the error branch of `json_line` cannot be reached and is logged.
- Tailnet rule (D1), all parts are there. The machine's IPs must all be tailnet addresses (parsed with `std::net` and a prefix shift), with at least one IPv4. `Tags` absent, `null` or `[]` counts as no tag, and anything else counts as tagged. `UserID` is compared as a JSON value, and a `null` client `UserID` is refused. The client's `Peer` map must hold that IPv4 with the same `UserID` and no tags. The client's status decides; the machine's status only has to agree. `address` is set only when the rule passes.
- `ssh` passes only when the status is `Some(0)`, the output was not cut, and the last line is `end ok`.
- `required`, `--update` and `ready` follow 4.4 and rule 9. The OS-only checks come from the checked `os` word.
- The key order of 4.5 comes from `#[derive(Serialize)]` structs. Nothing uses `json!` or `Map`.
- Exit status: 2 with `pitwall: <text>` on standard error and nothing on standard output for `NotSshName`, `Options` and `LineEnd`; 0 only when `ready`; 1 otherwise.
- D3: the probe runs only ssh (with `BatchMode`, through E801a) and `tailscale status --json`, and writes nothing.
- Timeouts. `run_script` kills and reaps ssh at `MACHINE_PROBE_TIMEOUT` (E801a). The client's `tailscale` runs at the same time under its own `MACHINE_PROBE_TIMEOUT` with `kill_on_drop(true)`, so when the time runs out it is dropped and gets SIGKILL. `tokio::join!` keeps one probe to about 60 s. There is no blocking call in async code.
- Unit tests. The 7 cases the card lists all exist and test the rule: the JSON array, `UserID` as text against a number in both directions, the peer IPv4 among other addresses (garbage included), `disk_kib` with a sign, a space, full-width digits or an overflow, `tool gh` with no space, `end ok` first, and `clean` at 200 characters and with a lone U+200D. There are also tests for the 255 sentence and for `gb`.

## Findings

### 1. major: when ssh fails or times out, the other 10 lines state false things and offer a sudo command

`engine/cli/src/machine.rs:729` (the error path: `evaluate(&target, &ScriptRun::default(), None, update)`), and on status 255 through `evaluate` itself (the texts at 245-246, 256, 266-270, 284-290, 301-305, 347, 361, 370).

Evidence: when nothing of the script comes back, `Said` is empty, and every check fails "with its text". On the stable root, for an unknown host key (status 255, the most common failure on a first try), a dropped connection or a timeout, the probe prints:
- system: "build-box is unknown unknown."
- tailscale: "Tailscale is not installed on build-box."
- tailnet: "build-box is not on your tailnet as your own user."
- root: "/opt/pitwall is missing, and sudo needs a password there.", with the command `sudo mkdir -p /opt/pitwall && sudo chown $USER /opt/pitwall`
- disk: "build-box has 0 GB free. Pitwall needs 10 GB."
- git, gh, claude, codex, opencode: each "is needed" or "is not on the PATH".

The sheet of A802 (`AddMachineSheet.swift`, `showsCopy`) shows each of these texts, with a Copy button for every failing line that has a command. So the owner reads 10 false statements about a machine the tool never reached, and is offered a sudo command. On a timeout, the `ssh` text itself can also be false: ssh may have connected and the script hung (for example `df` on a stale mount), yet the text says ssh must work with a key. The status (1) and the `ssh` line are right. The defect is the other lines. 4.4 has no text for "not checked", so this needs the lead's word.

Smallest fix: in `evaluate`, `let reached = said.os.is_some();` (`os` is the script's first line). When `!reached`, push every check except `ssh` and `engine` with `ok: false`, `value: "not checked"`, an empty `text` and an empty `command`. The app then shows the value. Still one line per check, and `ready` stays false. Add a line to 4.4 for it. The acceptance tests stay green: `e801b_ssh_failure` checks only the `ssh` line and `ready`.

### 2. minor: the `root` commands are offered for a test root, where `chown` follows a link

`engine/cli/src/machine.rs:283-291`.

Evidence: the script prints `root other` for a link too (`elif [ -e "$PW_ROOT" ] || [ -L "$PW_ROOT" ]`), and `chown` without `-h` changes what the link points to. With test options the root is usually under `/tmp` (the drill, the Lima VM), where another user of the machine can plant `/tmp/pw-p8 -> /etc`, or own a real folder there. The probe then offers, with a Copy button, `sudo chown $USER /tmp/pw-p8`. That command changes the owner of the link's target, or takes the other user's folder. The `missing` command (`sudo mkdir -p … && sudo chown $USER …`) has the same race between the probe and the paste. 4.4 writes these commands for `/opt/pitwall`, whose parent only root can write to.

Smallest fix: when `target.test` is true, leave both commands empty; the text stays, and the owner picks another `--root`. Keep both commands for the stable root.

### 3. minor: `root missing writable` with `sudo yes` passes on the stable root, which the table of 4.4 does not allow

`engine/cli/src/machine.rs:280` (`Some("missing writable") => sudo || target.test`).

Evidence: 4.4 passes `mine`, `missing` with `sudo yes`, or `missing writable` with test options. The builder adds `missing writable` with `sudo yes` for the stable root. In effect this is safe: `make_root` first runs `mkdir -p` as the user (the parent is writable), then runs `mine || fail root_owner`, so the root that install uses is the user's own folder whatever happens in between. But sudo has no part in that path, because `make_root` never calls sudo when `mkdir` works. So the reason the code encodes ("passes because of sudo") is not why it is safe. By the same reasoning, `missing writable` without sudo would install too, yet the tool refuses it with "sudo needs a password there" and a sudo command. The rule is inconsistent, and the code departs from the contract without saying so (AGENTS: the contract wins, and you say so in your report).

Smallest fix: follow 4.4, `Some("missing writable") => target.test` (all acceptance tests stay green). Or the lead amends 4.4 to "`missing writable` passes", since `make_root` checks `mine` again.

### 4. minor: an unreadable `disk_kib` is reported as "0 GB free"

`engine/cli/src/machine.rs:301-305` (`gb(free.unwrap_or(0))`).

Evidence: a value that fails its check (`df` printing something other than digits, a value that overflows, or no line at all) gives "build-box has 0 GB free. Pitwall needs 10 GB." This is a false statement. The check rightly fails, but the number is invented.

Smallest fix: when `free` is `None`, use the "not checked" value of finding 1 with no number in the text (for example "<name> did not say how much space is free. Pitwall needs <m> GB."; the text is for the lead).

### 5. minor: one hanging client `tailscale` uses up the whole budget of the list

`engine/cli/src/machine.rs:684-710` (`client_status`).

Evidence: the programs are tried in turn inside one `MACHINE_PROBE_TIMEOUT`. If the first one (`tailscale` on the PATH, for example a stale install) hangs, the later ones never run, and `tailnet` fails on a good machine. The list it reuses, `ws.rs` `json_of`, gives each program 5 s (`TAILSCALE_WAIT`). The card says "each program … in turn, the first that answers … wins".

Smallest fix: wrap each `.output()` in `tokio::time::timeout(Duration::from_secs(5), …)`, go on to the next program when it runs out (`kill_on_drop` ends the old one), and keep the outer timeout.

### 6. minor: the tailnet ranges are written a second time

`engine/cli/src/machine.rs:431-433` and `617-628` (`TAILNET_V4`, `TAILNET_V6`, `on_tailnet`).

Evidence: `pitwall_net::ws::is_tailnet_address` (`engine/net/src/ws.rs:30`) is public and checks the same two ranges, and the crate already uses `pitwall_net`. The builder's copy is correct, but if one of the two ever changes, the probe and the engine would disagree about what a tailnet address is.

Smallest fix: in `first_ipv4`, use `addresses.iter().all(|a| pitwall_net::ws::is_tailnet_address(*a))`, and delete the two constants and `on_tailnet` (about 18 lines).

### 7. minor: the builder's own defaults have no test

`engine/cli/src/machine.rs:761-984`.

Evidence: no test pins down that `root missing writable` with `sudo yes` passes on the stable root (finding 3). None checks that a later duplicate key wins: `os other` then `os linux` should pass, and `os linux` then `os other` should fail. Changing either choice would leave every test green.

Smallest fix: two small unit tests, each with the lines and the expected verdict.

## The builder's safe defaults, judged

- **Timeout or no ssh: the lines with `ssh` failing, status 1.** The status and the `ssh` line are right. The other lines are finding 1.
- **`root missing writable` with `sudo yes` passes.** Safe in effect, but against the table, and sudo is not the reason it works: finding 3.
- **Status 255 adds rule 3's sentence to the `ssh` text.** This is the right place, and the app cannot show it twice. The sheet shows only the tool's `text` (or its `value`). `apple/` holds no "Connect once" anywhere, and the app never sees ssh's status, so the tool is the only place that can say it. The acceptance test checks the start of the text with `starts_with`, so the added sentence keeps it green. Status 255 covers every ssh failure (DNS, refused, `ConnectTimeout`, authentication), so the sentence also shows for those. That is harmless: running `ssh <name>` in a terminal shows the real cause.
- **`end ok` last, and a later duplicate key wins.** Both right. Login files print before the script, so the script's own lines win. The machine controls everything it prints anyway, so a duplicate cannot do more than one crafted line, and the one check that matters for trust (`tailnet`) is decided by the client's own status. One small inconsistency, with no effect on trust: a later `tool gh` line with no space after the name is skipped, so an earlier `tool gh gh version …` line still counts. For every other key, a bad later value resets the key to missing. Fix in `Said::read` (476-480): `let (name, version) = value.split_once(' ').unwrap_or((value, "-"));`.

## Notes outside this card (not counted)

- E801a, `machine_ssh.rs:382`: `run_script` passes ssh's standard error straight through (`Stdio::inherit()`). Whatever the machine prints on its standard error reaches the tool's standard error raw and with no size limit, terminal escapes included. That is the app's log, and the owner's terminal when `deploy-host.sh` runs the tool. Rule 5 covers only what the tool shows. The lead may want that output capped and cleaned.
- Contract 4.4 and 11: the tailnet rule checks the address, not the SSH host. A machine reached over SSH can print the `Self` of another of the owner's nodes, and the client's `Peer` map confirms that node, so the probe passes. The credential then points at that other node, which does not know the token the hostile machine made, so nothing is gained. Still, "a machine off the owner's tailnet is refused" holds only for an honest machine.
