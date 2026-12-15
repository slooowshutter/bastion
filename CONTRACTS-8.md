# Bastion: contracts of part 8 (other hosts)

Date: 17 Nov 2026, fourth version, after Opus check round 2 (section 18 lists what changed in rounds 1 and 2), by the writer of card C8. Part 8 is four things that the owner chose (notes/2026-11-17-owner-notes-p8.md, p8-1 and p8-2): the SSH connector, the install on a new machine (Mac and Linux), the move of a workspace between hosts, and "Take offline" and "Send back". This file, `proto/bastion/v1/bastion.proto`, `engine/migrations/0006_part8.sql`, the signature files and the acceptance tests are the contracts of part 8. They rank as `CONTRACTS.md` to `CONTRACTS-7.md` do, and every rule of those files still holds unless a line here changes it. Section 13 lists each such line.

Only the lead changes this file. A builder reads the sections that its card names. Every number is in section 12. Section 14 lists the decisions of the lead (D1 to D12) and of the writer. Section 17 holds what the code could not decide. Examples use the host `home-mac` at `100.64.0.1` and the machine `build-box`; no real address, key or token is in this file.

## 1. Words

| Word | Meaning |
|---|---|
| Machine | A Mac or a Linux computer that the owner reaches with SSH, before or after Bastion is on it |
| SSH name | What the owner types after `ssh`: a name of his `~/.ssh/config`, `host` or `user@host` (4.1) |
| The tool | The program `bastion` of the app bundle (`Contents/Helpers/bastion`), on the Mac in front of the owner. It runs `bastion machine` (sections 4 and 5) |
| The script | `deploy/machine.sh`, the one fixed shell script that the tool runs on a machine (4.3) |
| Source | The engine that holds a workspace before a move |
| Target | The engine that holds it after |
| Move | One transfer of one workspace from a source to a target, with an ID `move_id` (section 7) |
| Package | The files that a move carries, in `state/moves/<move_id>/` of the source (7.4) |
| Pack | One file of a package that holds many files, in the format of 7.5 |
| Manifest | `MoveManifest`: what a package holds, with the size and the SHA-256 of each of its files |
| Old copy | The worktree of a `MOVED` workspace that stays on the source until the owner removes it |
| Take offline | A move whose target is the Local engine of the Mac in front of the owner (section 9) |
| Send back | A move to the host that a workspace came from (`Workspace.came_from_host_id`) |

## 2. What part 8 builds, and what it does not

Built: the SSH connector and the install (sections 4 to 6), the move (sections 7 and 8), "Take offline" and "Send back" (section 9).

Not built in part 8, one line each:

- **A VM that the app creates:** waits (owner, p8-2). A VM that the owner makes by hand is a machine of section 4.
- **A relay:** waits. A machine that is not on the owner's tailnet is refused (D1).
- **Our own provider:** waits for the vendor agreements (PLAN.md section 6).
- **A standby copy** (docs/TODO.md 3.2): waits. A workspace lives on one host at a time.
- **An SSH carrier:** not built in part 8. SSH is for the probe and the install only; the protocol stays on the tailnet WebSocket (D1).
- **Windows:** no.

## 3. Commands of part 8

### 3.1 The table

Every command is a command of the upper engine (CONTRACTS-2.md section 5). The columns are those of CONTRACTS-6.md section 2. Each needs a connection of version 2 (3.3).

| Command | Result | Stored | Beside | Who may send it | Refused when (`FAILED_PRECONDITION` unless said) |
|---|---|---|---|---|---|
| `preview_move` | `move_preview` | no | yes | any device | the workspace is not `READY`; kind `FOLDER` |
| `move_out_prepare` | `move_manifest` | **yes** | yes | an approver, not `cli` (3.2) | 7.3 |
| `move_read` | `move_chunk` | no | yes | the same | the move is not prepared on this host (7.6) |
| `move_out_finish` | `workspace` | **yes** | yes | the same | the move is not prepared on this host (7.8) |
| `move_cancel` | `done` | no | yes | the same | 7.9 |
| `move_in_begin` | `move_in_status` | no | yes | the same | `INVALID_ARGUMENT`: a name of 7.7 step 2, or another manifest for a known `move_id`. What is missing comes as `lacks` |
| `move_write` | `move_written` | no | yes | the same | the move is not open on this host (7.6) |
| `move_in_finish` | `workspace` | **yes** | yes | the same | 7.8 |

`move_in_begin`, `move_write` and `move_cancel` are safe to repeat by what they do (7.6, 7.7, 7.9). `move_read` and `move_write` run beside the later commands of their connection: a disk read or an `fsync` must not hold a resize; they keep their order because the app sends the next chunk only after the answer. A resend after a failed step of `move_out_prepare` or `move_in_finish` uses a new `command_id`, as CONTRACTS-6.md decision 33 says for an archive. A command that answers at its end runs as its own task, so a client that goes away does not stop it between two steps.

### 3.2 Who may send them

"An approver, not `cli`": `DeviceStore::is_approver(device_id)` is true (a token device that is not revoked, CONTRACTS-7.md 4.5; it fails closed when `devices.json` cannot be read), read with `spawn_blocking` before `Engine::guard`, and the device is not `cli`. That is the Mac app, on the WebSocket or on the local socket of its Local engine. The guard answers with fixed texts:

- the device `cli`: `Use the app.` (an agent on the host can speak as `cli`, CONTRACTS-4.md section 2);
- any other device that is not an approver (a keyed device, a file that cannot be read): `Move a workspace from a Mac.`

`preview_move` changes nothing and is open to every device.

### 3.3 On a connection of version 1

Part 8 only adds to protocol 2 (CONTRACTS-7.md 6.5: "the schema only adds to protocol 2"). Rows for the table of CONTRACTS-7.md 2.4, written by the lead in shared change S8:

| New in part 8 | On a connection of version 1 |
|---|---|
| `Command` arms 90 to 97, `CommandResult` arms 60 to 64 | A client never sends them. A host answers `INVALID_ARGUMENT` "This command needs protocol 2." |
| `WorkspaceState.MOVING` | Sent as `ARCHIVING` (an old client then refuses the same commands) |
| `WorkspaceStep.MOVE_OUT`, `MOVE_IN` | Sent as `ARCHIVE` |
| `CheckpointKind.BEFORE_MOVE`, `BEFORE_MOVE_IN` | Sent as `BEFORE_ARCHIVE`, in `Checkpoint` and in `CheckpointEvent` |
| `Workspace.moved_to_host_id`, `moved_ms`, `came_from_host_id`, `move_id` | Not sent |
| `DeleteWorkspace.even_if_changed` | A client of version 1 does not send it; the host reads false |
| The feature `move` of `Welcome.features` | Not sent |
| `WorkspaceState.MOVED` (in the schema since part 2) | Sent as it is |

`version.rs` today drops events only. The rewrite of an enum value needs a pass in `conn.rs` (snapshots, `host` events, command results such as `list_checkpoints`) and one in the `session:` path (`CheckpointEvent`): both are S8's.

### 3.4 What the host tells the app

`Welcome.features` gets `move` from part 8 on. The app offers a move between two hosts only when both have it (section 9). The roots of the two engines may differ: a chat follows the worktree path of its target (8.3).

## 4. The SSH connector: `bastion machine probe`

### 4.1 The tool and SSH

```
bastion machine probe   <ssh name> [--update] [test options]
bastion machine install <ssh name> [--update] [--device-name <name>] [--now] [--programs <folder>] [test options]
bastion machine remove  <ssh name> [test options]
bastion machine back    <ssh name> [--now] [test options]
test options: --root <dir> --port <n> --label-suffix <s> [--ssh-config <file>]
```

The tool runs on the client Mac. It is the one place of the install logic (D2): the app runs it as a child process and shows its lines (4.5). Rules, each with a test of cards E801a and E801b:

1. **An SSH name** is 1 to `SSH_NAME_MAX` characters of `[A-Za-z0-9._@-]`, not starting with `-`. Else `bastion: not an SSH name`, status 2.
2. **Programs.** The tool runs `/usr/bin/ssh` and `/usr/bin/scp` with argument lists, and the local `tailscale`: the list of `ws.rs`, plus `/opt/homebrew/bin/tailscale`. Never a shell on the client.
3. **The SSH line**, always: `/usr/bin/ssh -o BatchMode=yes -o ConnectTimeout=<MACHINE_CONNECT_TIMEOUT> -o ServerAliveInterval=10 -T [-F <ssh config>] -- <ssh name> /bin/sh -s`. `BatchMode=yes`: never a password, a passphrase or a host-key question; a host key that `known_hosts` lacks fails, and the app says "Connect once with `ssh <name>` in a terminal to accept its key." `StrictHostKeyChecking` is never changed. The scp line has the same `-o` options and `-q`.
4. **The standard input** of that SSH run is the assignments of 4.2, then the text of the script (4.3). The remote command is the fixed text `/bin/sh -s`, so the login shell of the user (zsh, bash or fish) parses nothing of ours.
5. **No string of the machine goes into a shell string**, on the client or the machine. What the script prints is untrusted: the tool reads at most `MACHINE_OUTPUT_MAX_BYTES`, splits each line at its first space, and checks each value it uses (4.4). Every value of the machine that the tool shows (in `value` or inside `text`: a version, the user, the OS, the host name) first loses its control characters and the scalars that the name rule of CONTRACTS-7.md section 1 forbids, and is cut to 200 characters. The home folder goes only into the service files of 5.3, and only when it matches `^/[A-Za-z0-9._/-]+$` (else the install stops: "The home folder of <user> on <name> holds characters that a service file cannot hold.").
6. **Waits.** One probe: `MACHINE_PROBE_TIMEOUT`. One copy or one run of the script in `install`: `MACHINE_STEP_TIMEOUT`. At the limit the tool kills its SSH process and fails the step.
7. **Test options** (D2, D11) are given together or not at all, for `probe`, `install` and `remove` alike: `--root` an absolute folder other than `/opt/bastion`, `--port` any port but `PORT_STABLE`, `--label-suffix` 1 to 16 characters of `[a-z0-9]`. So a test install never takes the labels, the root or the port of the stable engine. With them, a root that is missing while its parent can be written passes the check `root` with no `sudo` (the script makes it with `mkdir -p`), and the step `root` writes `<root>/state/settings.json` with `{"projects_folder": "<root>/projects"}` when that file is missing: a test engine never uses a projects folder of the owner. `--ssh-config` passes `-F` to ssh and scp (the Lima VM of 6.2). Without them: root `/opt/bastion`, port `PORT_STABLE`, no suffix.
8. **Every root**, given or not, matches `^/[A-Za-z0-9._/-]+$`: it goes into `ExecStart=`, `append:` and the plist, where a space, a `%` or a `&` would break them.
9. **`--update`**, for a machine that runs Bastion already (the app's update of a host it has a record for, and `deploy-host.sh`): the required checks of 4.4 are only `ssh`, `system`, `root`, `git` and `gh`. The others are shown, not required.

### 4.2 The assignments

The tool writes, before the script, one line for each, in this order, each value in single quotes with every `'` written `'\''`:

```
PW_MODE='probe'            probe | root | install | token | remove | back
PW_ROOT='/opt/bastion'     the root
PW_PORT='7433'
PW_SUFFIX=''               the test label suffix, or empty
PW_TEST='0'                1 with the test options (4.1 rule 7)
PW_IN_ROOT='0'             1 when the text of --root starts with /tmp/ or /private/tmp/: the
                           plists then live in <root>/state/services/ (5.3)
PW_PATH='@HOME@/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin'
                           the PATH of the engine job, read from the service template of 5.3 for
                           the OS (the probe uses the macOS one; the script replaces @HOME@)
PW_BUILD='<build>'         install: the build string of the tool; the new programs must print it
PW_NOW='0'                 install: 1 with --now
PW_NAME=''                 token: the device name, checked by the name rule of CONTRACTS-7.md 1
PW_TURN_TRIES='120'        MACHINE_TURN_WAIT / MACHINE_TURN_STEP
PW_TURN_STEP='5'           MACHINE_TURN_STEP in seconds
PW_JOB_TRIES='400'         MACHINE_JOB_WAIT in tenths of a second
PW_ENGINE_TRIES='150'      MACHINE_ENGINE_WAIT in tenths of a second
PW_KEEPER_PAUSE='2'        KEEPER_RETRY + 1 second (as deploy-host.sh `stop_keeper`)
```

A value with a line end or a NUL is never written: the tool refuses it before it runs anything.

### 4.3 The script

`deploy/machine.sh`, embedded in the tool with `include_str!` (card E802 owns the file; a change of its text is a change of this contract). POSIX `sh`: it runs under `dash` (Ubuntu) and the `sh` of macOS. Every line it prints is `<word> <text>`; a stop is `fail <word>`, and the tool turns the word into its own fixed text (4.4, 5.1). Every `sudo` is `sudo -n`.

```sh
# The script of `bastion machine` (CONTRACTS-8.md 4.3). The tool sends it to
# `/bin/sh -s`, after its PW_ lines. The mode probe changes nothing.
set -u
LC_ALL=C
export LC_ALL
uid=$(id -u)
user=$(id -un)
case "$(uname -s)" in Darwin) os=macos ;; Linux) os=linux ;; *) os=other ;; esac
case "$(uname -m)" in arm64|aarch64) arch=arm64 ;; x86_64|amd64) arch=x86_64 ;; *) arch=other ;; esac
jobpath=$(printf '%s' "$PW_PATH" | sed "s|@HOME@|$HOME|g")
engine=com.marclamy.bastion.engine${PW_SUFFIX:+.$PW_SUFFIX}
keeper=com.marclamy.bastion.keeper${PW_SUFFIX:+.$PW_SUFFIX}
unit_engine=bastion-engine${PW_SUFFIX:+-$PW_SUFFIX}.service
unit_keeper=bastion-keeper${PW_SUFFIX:+-$PW_SUFFIX}.service
if [ "$PW_IN_ROOT" = 1 ]; then agents=$PW_ROOT/state/services; else agents=$HOME/Library/LaunchAgents; fi
units=$HOME/.config/systemd/user
staged=$PW_ROOT/state/tmp/install
if [ "$os" = linux ] && [ -z "${XDG_RUNTIME_DIR:-}" ] && [ -d "/run/user/$uid" ]; then
    XDG_RUNTIME_DIR=/run/user/$uid
    export XDG_RUNTIME_DIR
fi

say() { printf '%s %s\n' "$1" "$2"; }
fail() { say fail "$1"; exit 1; }
on_path() { (PATH=$jobpath; command -v "$1") 2> /dev/null; }
tool() { (PATH=$jobpath; "$PW_ROOT/bin/bastion" --root "$PW_ROOT" "$@"); }
gui_job() { launchctl print "gui/$uid/$1" > /dev/null 2>&1; }
linger() { loginctl show-user "$user" -p Linger --value 2> /dev/null; }
# The root is a folder of this user, not a link: a link under /tmp can be another user's, and can change.
mine() { [ ! -L "$PW_ROOT" ] && [ -d "$PW_ROOT" ] && [ -O "$PW_ROOT" ]; }
# One certificate and a fixed identifier keep macOS's privacy grants from one
# build to the next (deploy/signing-keychain.sh). With no keychain: ad-hoc.
sign() {
    kc=$HOME/Library/Keychains/bastion-signing.keychain-db
    if [ -f "$kc" ]; then
        security unlock-keychain -p "" "$kc" \
            && codesign --force --sign "Bastion Engine Signing" --identifier "com.marclamy.bastion.$2" --timestamp=none "$1"
    else codesign --force --sign - "$1"; fi
}

probe() {
    say os "$os"; say arch "$arch"; say user "$user"; say home "$HOME"
    volume=$PW_ROOT
    [ -d "$volume" ] || volume=$(dirname "$PW_ROOT")
    [ -d "$volume" ] || volume=/
    say disk_kib "$(df -Pk "$volume" | awk 'NR == 2 { print $4 }')"
    if mine; then say root mine
    elif [ -e "$PW_ROOT" ] || [ -L "$PW_ROOT" ]; then say root other
    elif [ -w "$(dirname "$PW_ROOT")" ]; then say root "missing writable"
    else say root missing; fi
    if sudo -n true > /dev/null 2>&1; then say sudo yes; else say sudo no; fi
    ts=$(on_path tailscale)
    mac_ts=/Applications/Tailscale.app/Contents/MacOS/Tailscale
    [ -z "$ts" ] && [ -x "$mac_ts" ] && ts=$mac_ts
    if [ -z "$ts" ]; then say tailscale missing
    else
        status=$("$ts" status --json --peers=false 2> /dev/null) || status=$("$ts" status --json 2> /dev/null) || status=
        say tailscale "$(printf '%s' "$status" | tr -d '\n')"
    fi
    for name in git gh claude codex opencode curl; do
        program=$(on_path "$name")
        # On a Mac with no developer tools /usr/bin/git is a shim that opens a dialog there.
        if [ "$program" = /usr/bin/git ] && [ "$os" = macos ] && ! xcode-select -p > /dev/null 2>&1; then program=; fi
        if [ -z "$program" ]; then say tool "$name -"
        else say tool "$name $(PATH=$jobpath "$program" --version 2> /dev/null | head -n 1)"; fi
    done
    if [ "$os" = macos ]; then
        if launchctl print "gui/$uid" > /dev/null 2>&1; then say desktop yes; else say desktop no; fi
        say icloud "$(defaults read com.apple.finder FXICloudDriveDesktop 2> /dev/null || echo 0) $(defaults read com.apple.finder FXICloudDriveDocuments 2> /dev/null || echo 0)"
    fi
    if [ "$os" = linux ]; then
        if systemctl --user show-environment > /dev/null 2>&1; then say systemd yes; else say systemd no; fi
        say linger "$(linger || echo unknown)"
    fi
    # A root under /tmp can be another user's: run only a program of this user, in a root of this user.
    if mine && [ -O "$PW_ROOT/bin/bastiond" ] && [ -x "$PW_ROOT/bin/bastiond" ]; then say engine "$("$PW_ROOT/bin/bastiond" --build 2> /dev/null)"; else say engine none; fi
}

make_root() {
    if [ ! -e "$PW_ROOT" ] && [ ! -L "$PW_ROOT" ] && ! mkdir -p "$PW_ROOT" 2> /dev/null; then
        { sudo -n mkdir -p "$PW_ROOT" && sudo -n chown "$user" "$PW_ROOT"; } > /dev/null 2>&1 || fail root_sudo
    fi
    mine || fail root_owner
    { mkdir -p "$PW_ROOT/bin" "$PW_ROOT/state" && chmod 0700 "$PW_ROOT/state"; } || fail folders
    if [ "$PW_TEST" = 1 ] && [ ! -e "$PW_ROOT/state/settings.json" ]; then
        { mkdir -p "$PW_ROOT/projects" \
            && printf '{"projects_folder": "%s/projects"}\n' "$PW_ROOT" > "$PW_ROOT/state/settings.json"; } || fail folders
    fi
    { rm -rf "$staged" && mkdir -p "$staged"; } || fail folders
    say step root
}

# The turns of chats that run end first, unless PW_NOW. The tool of now asks its engine.
wait_turns() {
    if [ "$PW_NOW" = 0 ] && [ -x "$PW_ROOT/bin/bastion" ]; then
        tries=0
        while :; do
            busy=$(tool chat list 2> /dev/null | awk '$2 == "running" || $2 == "starting"' | grep -c . || true)
            [ "$busy" = 0 ] && break
            tries=$((tries + 1))
            [ "$tries" -gt "$PW_TURN_TRIES" ] && fail turns
            say wait "$busy"
            sleep "$PW_TURN_STEP"
        done
    fi
}

# The engine that an update replaces stays as bastiond.prev and bastion.prev, for
# the mode back (CONTRACTS-8.md 5.6). The same build again keeps the one before it.
keep_previous() {
    { [ -O "$PW_ROOT/bin/bastiond" ] && [ -x "$PW_ROOT/bin/bastiond" ] && [ -x "$PW_ROOT/bin/bastion" ]; } || return 0
    old=$("$PW_ROOT/bin/bastiond" --build 2> /dev/null)
    if [ -n "$old" ] && [ "$old" != "$PW_BUILD" ]; then
        { mv -f "$PW_ROOT/bin/bastiond" "$PW_ROOT/bin/bastiond.prev" \
            && mv -f "$PW_ROOT/bin/bastion" "$PW_ROOT/bin/bastion.prev"; } || fail program
    fi
}

install_programs() {
    for program in bastiond bastion; do
        chmod 0755 "$staged/$program" || fail program
        if [ "$os" = macos ]; then sign "$staged/$program" "$program" > /dev/null 2>&1 || fail codesign; fi
    done
    [ "$("$staged/bastiond" --build 2> /dev/null)" = "$PW_BUILD" ] || fail build
    wait_turns
    keep_previous
    { mv -f "$staged/bastiond" "$PW_ROOT/bin/bastiond" && mv -f "$staged/bastion" "$PW_ROOT/bin/bastion"; } || fail program
    say step programs
}

install_macos() {
    { mkdir -p "$agents" && cp "$staged/engine.plist" "$agents/$engine.plist" \
        && cp "$staged/keeper.plist" "$agents/$keeper.plist"; } || fail service
    restart_macos
}

# The engine starts again with the program at its fixed path. A Keeper that runs stays.
restart_macos() {
    launchctl bootout "gui/$uid/$engine" > /dev/null 2>&1
    tries=0
    while gui_job "$engine"; do
        tries=$((tries + 1)); [ "$tries" -gt "$PW_JOB_TRIES" ] && fail service; sleep 0.1
    done
    gui_job "$keeper" || launchctl bootstrap "gui/$uid" "$agents/$keeper.plist" || fail service
    launchctl bootstrap "gui/$uid" "$agents/$engine.plist" || fail service
}

install_linux() {
    if [ "$(linger)" != yes ]; then sudo -n loginctl enable-linger "$user" > /dev/null 2>&1 || fail linger; fi
    { mkdir -p "$units" && cp "$staged/engine.service" "$units/$unit_engine" \
        && cp "$staged/keeper.service" "$units/$unit_keeper"; } || fail service
    systemctl --user daemon-reload || fail service
    restart_linux
    if [ -z "$PW_SUFFIX" ]; then
        systemctl --user enable "$unit_keeper" "$unit_engine" > /dev/null 2>&1 || fail service
    fi
}

restart_linux() {
    systemctl --user is-active --quiet "$unit_keeper" || systemctl --user start "$unit_keeper" || fail service
    systemctl --user restart "$unit_engine" || fail service
}

install() {
    mine || fail root_owner
    install_programs
    if [ "$os" = macos ]; then install_macos; e=$engine; k=$keeper
    else install_linux; e=$unit_engine; k=$unit_keeper; fi
    # What `doctor` checks as the services of this root (CONTRACTS-8.md 6.1).
    printf '{"engine": "%s", "keeper": "%s"}\n' "$e" "$k" > "$PW_ROOT/state/service.json" || fail service
    say step services
    started
}

# The engine answers doctor, with a Keeper.
started() {
    tries=0
    until tool doctor 2> /dev/null | awk '$1 == "ok" && $2 == "engine" { f = 1 } END { exit !f }'; do
        tries=$((tries + 1)); [ "$tries" -gt "$PW_ENGINE_TRIES" ] && fail engine; sleep 0.1
    done
    tool doctor 2> /dev/null | awk '{ print "check", $1, $2 }'
    tool doctor 2> /dev/null | grep -q "the Keeper holds" || fail keeper
    say step started
}

token() { mine || fail root_owner; tool token new -- "$PW_NAME" || fail token; }

# bin/$1 and bin/$1.prev trade places. A move that fails puts back the moves
# before it: the program is never missing, and never half traded.
trade() {
    at=$PW_ROOT/bin/$1
    had=0
    [ -e "$at" ] && had=1
    mv -f "$at.prev" "$at.back" || return 1
    if [ "$had" = 1 ] && ! mv -f "$at" "$at.prev"; then
        mv -f "$at.back" "$at.prev"
        return 1
    fi
    mv -f "$at.back" "$at" && return 0
    [ "$had" = 0 ] || mv -f "$at.prev" "$at"
    mv -f "$at.back" "$at.prev"
    return 1
}

# Back to the engine that the last update replaced (CONTRACTS-8.md 5.6). It and the
# engine of now trade places, so a second back goes forward again. The services stay.
back() {
    mine || fail root_owner
    for program in bastiond bastion; do
        { [ -O "$PW_ROOT/bin/$program.prev" ] && [ -x "$PW_ROOT/bin/$program.prev" ]; } || fail no_previous
    done
    # A previous engine that does not run here is none: refused before anything moves.
    previous=$("$PW_ROOT/bin/bastiond.prev" --build 2> /dev/null) && [ -n "$previous" ] || fail no_previous
    wait_turns
    # The two programs trade as a pair: when the second cannot, the first trades back.
    trade bastiond || fail program
    if ! trade bastion; then
        trade bastiond
        fail program
    fi
    say step programs
    if [ "$os" = macos ]; then restart_macos; else restart_linux; fi
    say step services
    started
}

remove() {
    [ -L "$PW_ROOT" ] && fail root_owner
    if [ "$os" = macos ]; then
        launchctl bootout "gui/$uid/$keeper" > /dev/null 2>&1
        sleep "$PW_KEEPER_PAUSE"
        launchctl bootout "gui/$uid/$engine" > /dev/null 2>&1
        rm -f "$agents/$keeper.plist" "$agents/$engine.plist"
    else
        systemctl --user disable --now "$unit_keeper" > /dev/null 2>&1
        sleep "$PW_KEEPER_PAUSE"
        systemctl --user disable --now "$unit_engine" > /dev/null 2>&1
        rm -f "$units/$unit_keeper" "$units/$unit_engine"
        systemctl --user daemon-reload
    fi
    rm -f "$PW_ROOT/state/service.json"
    say step removed
}

# The shell reads this script on its standard input: no program it runs may read the rest.
case "$PW_MODE" in
    probe) probe ;;
    root) make_root ;;
    install) install ;;
    token) token ;;
    remove) remove ;;
    back) back ;;
    *) fail mode ;;
esac < /dev/null
say end ok
```

The Keeper stops first in `remove`, then the engine, as `deploy-host.sh --remove` does: the engine then stops its terminals itself (CONTRACTS-2.md 8.3). The root stays. `install` keeps the engine that it replaces, and `back` puts it back (5.6).

### 4.4 The probe

`bastion machine probe` runs the script in the mode `probe`, and the local `tailscale status --json` of the client. Nothing changes on either side (D3). Each check below gives one line (4.5). "Required" checks must pass before `install` runs (with `--update`, only those of 4.1 rule 9).

| Check | From | Passes when | Required | The app shows when it fails | The one command |
|---|---|---|---|---|---|
| `ssh` | the SSH run | it ended with status 0 and `end ok` | yes | "Bastion cannot reach <name> with SSH. `ssh <name>` must work in a terminal with a key, with no password." | `ssh <name> true` |
| `system` | `os`, `arch` | `macos arm64`, `linux arm64`, `linux x86_64` | yes | "Bastion runs on Apple silicon Macs and on Linux (arm64 or x86_64). <name> is <os> <arch>." | — |
| `tailscale` | `tailscale` | the JSON parses and `BackendState` is `Running` | yes | "Tailscale is not installed on <name>." / "Tailscale is not connected on <name>." / Linux, with `tailscaled` running and no answer to the user: "<user> cannot read the status of Tailscale on <name>." | Linux: `sudo tailscale up` / `sudo tailscale set --operator=$USER` |
| `tailnet` | the machine's `Self` and the client's own status | D1: below | yes | "<name> is not on your tailnet as your own user. Bastion connects only to machines of your tailnet and user." / tagged: "<name> has a Tailscale tag. Log it in as your own user, with no tag." | Linux: `sudo tailscale up --force-reauth` |
| `root` | `root`, `sudo` | `mine`; or `missing` with `sudo yes` (install makes it); or, with test options, `missing writable` | yes | missing: "<root> is missing, and sudo needs a password there." other: "<root> belongs to another user." | `sudo mkdir -p /opt/bastion && sudo chown $USER /opt/bastion` / `sudo chown $USER /opt/bastion` |
| `disk` | `disk_kib` | at least `MACHINE_DISK_MIN_BYTES` free on the volume of the root | yes | "<name> has <n> GB free. Bastion needs <m> GB." Below `DISK_LOW_BYTES` it passes with "low" (doctor warns there too) | — |
| `desktop` (Mac) | `desktop` | `yes` | yes | "Nobody is logged in to the desktop of <name>. The engine runs in the desktop session (ARCHITECTURE.md 4.3): log in there once, and turn on automatic login." | — |
| `icloud` (Mac) | `icloud` | both values `0` | yes | "iCloud syncs Desktop and Documents on <name>. Turn it off in System Settings > Apple Account > iCloud > Drive (ARCHITECTURE.md 13, item 1)." | — |
| `systemd` (Linux) | `systemd` | `yes` | yes | "systemd does not run for <user> on <name>." | — |
| `linger` (Linux) | `linger`, `sudo` | `yes`, or `sudo yes` (install turns it on) | yes | "The services of <user> would stop when <user> logs out of <name>." | `sudo loginctl enable-linger $USER` |
| `git` | `tool git` | found, version `GIT_MIN_VERSION` or later | yes | "git <min> or later is needed on <name>." | Mac: `xcode-select --install`; Ubuntu: `sudo apt install git` |
| `gh` | `tool gh` | found | yes: the engine runs no git command without it (`Tools::find`) | "gh is needed on <name>: the engine finds git and gh together." | Mac: `brew install gh`; Ubuntu: `sudo apt install gh` (a `gh` of snap is in `/snap/bin`, not on the PATH of the engine: not supported) |
| `claude`, `codex`, `opencode` | `tool <name>` | found (the version is shown) | no | "<name> is not on the PATH of the engine on <name>. Install it there to use it." | — |
| `curl` (Linux) | `tool curl` | found | no | "curl is needed on <name> for notifications to a paired phone." | Ubuntu: `sudo apt install curl` |
| `engine` | `engine` | always | no | "Bastion build <b> is there: install updates it." / nothing | — |

**The tailnet rule (D1).** The machine passes when all hold: its `Self.TailscaleIPs` are tailnet addresses (`100.64.0.0/10`, `fd7a:115c:a1e0::/48`) with at least one IPv4; its `Self.UserID` equals the `Self.UserID` of the client's own `tailscale status --json`; its `Self.Tags` is absent or empty; and the client's own `Peer` map holds a peer whose `TailscaleIPs` contain that IPv4, with the same `UserID` and no `Tags`. These are the conditions of check 5 of CONTRACTS.md 11.1, checked before anything is installed, from the client's own Tailscale (the machine's word alone is not trusted). The engine itself only reads Tailscale (`status`, `whois`): the user needs to be its operator only when those fail.

**When SSH fails** (status 255, a timeout, or ssh does not start; lead, 19 Nov, check of E801b): the check `ssh` fails with its text, and every other check line of the probe has `"ok": false`, the text "Not checked: the machine did not answer.", an empty `value` and an empty `command` (no command to copy). No other verdict is made from a probe that did not run.

### 4.5 The lines of the tool

One JSON object per line on standard output, nothing else there. Standard error is for the log of the app. Each value is text the tool made; what comes from the machine is cleaned first (4.1 rule 5).

```
{"kind":"check","name":"<check>","ok":true,"required":true,"value":"<text>","text":"<for people>","command":"<one command, or empty>"}
{"kind":"end","ready":true,"os":"linux","arch":"arm64","host_name":"build-box","address":"100.64.0.7","engine":"<build or empty>"}
{"kind":"step","name":"<step>","state":"run|ok|fail","text":"<for people>","command":"<one command, or empty>"}
{"kind":"credential","name":"build-box","url":"ws://100.64.0.7:7433/v1/socket","device_id":"<id>","token":"<64 hex>"}
```

`host_name` is `Self.HostName` of the machine, cleaned and cut to `DEVICE_NAME_MAX` characters (`machine` when empty). `address` is the first IPv4 of the tailnet rule. The exit status is 0 only when `ready` (probe) or every step passed (install). The `credential` line is written only by `install --device-name`, only to standard output, never to a log; the app reads it from its pipe and never shows or logs it (cards A801, A808).

## 5. The install: `bastion machine install`

### 5.1 The steps

Each step prints `run`, then `ok` or `fail`. A step that fails stops the install; what the earlier steps made stays, and a second install goes on from it (each step can run again).

| # | Step | Does | Fails with (the text of the tool) |
|---|---|---|---|
| 1 | `probe` | 4.4. Not ready: stop | the failing checks |
| 2 | `root` | The script, mode `root` | `root_sudo`: "<root> is missing, and sudo needs a password." with the command of 4.4; `root_owner`; `folders` |
| 3 | `copy` | `scp` of `bastiond`, `bastion` and the two service files of 5.3, rendered for this machine, into `<root>/state/tmp/install/` | "The copy to <name> failed." |
| 4 | `install` | The script, mode `install`: the programs (checked by `--build` on the machine, signed ad hoc on a Mac, the wait for turns unless `--now`, the engine of another build that was there kept as `.prev` (5.6), renamed into `<root>/bin/`), then the services and `state/service.json`, then the engine must answer `doctor` with a Keeper | `build`, `codesign`, `turns` ("A chat of <name> still runs a turn. Install again with --now to stop it."), `linger` (with its command), `service`, `engine`, `keeper` |
| 5 | `credential` | Only with `--device-name`: the script, mode `token`, which runs `bastion token new <device name>` on the machine. The two lines `device <id>` and `token <token>` are checked (an ID and 64 hex) and become the `credential` line | `token` |

**The programs** (D4). macOS arm64: the `bastiond` and `bastion` beside the tool (the app's own `Contents/Helpers/`). Linux arm64 and x86_64: `Contents/Resources/engines/linux-<arch>/bastiond` and `bastion` of the app bundle, static, from `scripts/build-linux.sh` (card E804), with a file `BUILD` beside them that holds their build string. `--programs <folder>` replaces both with `<folder>/<os>-<arch>/` (`macos-arm64`, `linux-arm64`, `linux-x86_64`), for `deploy-host.sh` and tests. Before any copy, step 3 checks that the programs are there and that their build is the tool's: `--build` of a macOS program, the file `BUILD` for a Linux one (a Linux program cannot run on the Mac). The script checks `--build` again on the machine (`fail build`).

### 5.2 The credential: a token over SSH

The install gives the app a device token made on the machine by `bastion token new`, read back over SSH: the path that the app uses today for a host it adds (`BastionApp --add-host` with the two lines of `deploy-host.sh --token`, `Pairing.addHost`). Not the keyed pairing of part 7. Why: the Mac app is a token device everywhere (CONTRACTS-7.md section 1); keyed pairing exists only for kind `PHONE` and needs an approver on a Mac that is already paired; and SSH already proves the owner on that machine (his key, his user), which is the proof that `bastion token new` has asked for since part 1. The token travels inside the SSH channel, then through the pipe of the app into the Keychain. It is never in a command line, a file or a log.

### 5.3 The services

**macOS:** the LaunchAgents of today: `deploy/launchagent.plist.template` and `deploy/keeper.plist.template`, labels `com.marclamy.bastion.engine` and `com.marclamy.bastion.keeper` (with `.<suffix>` for a test install), in `~/Library/LaunchAgents/`. An install whose root is under `/tmp` (the drill, D11) keeps them in `<root>/state/services/`: they load only by the script, never at a login, and go with the root.

**Linux:** two systemd user units, `bastion-engine.service` and `bastion-keeper.service` (with `-<suffix>`), in `~/.config/systemd/user/`, with linger on. A test install is started, never enabled. `deploy/bastion-engine.service.template`:

```ini
[Unit]
Description=Bastion engine @LABEL@

[Service]
ExecStart=@ROOT@/bin/bastiond --role host --root @ROOT@ --port @PORT@
WorkingDirectory=@HOME@
Environment=PATH=@HOME@/.local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
Environment=LANG=C.UTF-8
Restart=on-failure
RestartSec=5
KillMode=process
TimeoutStopSec=30
LimitNOFILE=65536
StandardOutput=append:@ROOT@/state/bastiond.out.log
StandardError=append:@ROOT@/state/bastiond.err.log

[Install]
WantedBy=default.target
```

`deploy/bastion-keeper.service.template`: the same form with `ExecStart=@ROOT@/bin/bastiond --role keeper --root @ROOT@`, `Restart=always`, `RestartSec=1`, `LimitNOFILE=4096`, the logs `keeper.out.log` and `keeper.err.log`, no `KillMode` and no `Environment`. `KillMode=process` is the `AbandonProcessGroup` of the plist: a stop of the engine sends a signal to the engine only, so the shells that the Keeper holds live on (CONTRACTS-2.md 8.3). The Keeper is its own unit, so its own control group: a restart of the engine never touches it.

**The renderer.** The tool fills `@LABEL@`, `@ROOT@`, `@PORT@` and `@HOME@` of the four templates (embedded with `include_str!`), and escapes `&`, `<` and `>` for the plists. `deploy-host.sh --print-plist` fills the same templates with `sed`. Test `e803a_plist_matches_deploy_script`: for the same values both give the same bytes. A `gh` of snap (`/snap/bin`) is not on the PATH of the unit: not supported (4.4).

### 5.4 `deploy-host.sh` and the install

`deploy-host.sh <ssh host>` calls `bastion machine install --update` for its remote work (D2: one place; no drift; `--update` keeps the required checks of an existing host, 4.1 rule 9). It keeps for itself what a developer needs: the build from source with `BASTION_BUILD` and its commit check, `--test` (passed as `--root /opt/bastion-test --port 7434 --label-suffix test`: the labels `com.marclamy.bastion.engine.test` and `com.marclamy.bastion.keeper.test` and the folder `~/Library/LaunchAgents/` of today), `--restart-keeper` (it stops the Keeper over SSH first, as today), `--token` and `--remove` (`bastion machine remove`). It passes `--programs` with a folder of its fresh build (`macos-arm64/`), so the programs it ships are the commit it built. `deploy-host.sh --dry-run <ssh host>` prints the command line of the tool that the real run would run, so the dry run and the real run do not differ. `deploy-host.sh <ssh host> --back` builds nothing and runs `bastion machine back` with `--now` and the test options as given (5.6). `deploy-host.sh --local`, `--dry-run --local` and `--print-plist` keep their code of today: the tests of card E13a stay as they are.

### 5.5 In the app

"Add a machine…" in the host menu (`HostChipMenu.swift`, card A802; the tool runs through `MachineTool` of the Mac app, A808): one field "SSH name", the button "Check" (`probe`), the list of checks with the text, the command and a "Copy" button for each failing one, and "Install" when `ready`. The steps show live. At the end the app adds the host record from the `credential` line: a new record ID, the name `name`, the short name its first word (at most 8 characters), the next free color of `Pairing.colors`, the endpoint `url`, the device ID; the token first into the Keychain, then the record (as `Pairing.addHost`). For a machine that has a record already (the same address), the app runs `install --update` without `--device-name`: an update. Then the sheet says "Log in to Claude in a terminal of <name>: run `claude` and follow its login." with a button that opens a terminal on the new host. Logins stay the vendor's own flow (D4); the install touches none.

### 5.6 Back to the previous engine (card E1902, to-do 13)

An update can be undone without losing data. The store takes care of the data (CONTRACTS-2.md 2.1); this section keeps the program to go back to.

- **The kept engine.** An update keeps the engine that it replaces as `<root>/bin/bastiond.prev` and `<root>/bin/bastion.prev`: one engine, `ENGINES_KEPT`. It is kept by rename, after the wait for turns, just before the new programs take the fixed paths. Only an engine of another build is kept: the same build again keeps the one before it. A first install keeps nothing. This holds for `bastion machine install` (the script, mode `install`) and for `deploy-host.sh --local`.
- **`bastion machine back <ssh name> [--now] [test options]`.** One step, `back`, with no probe: the script in the mode `back`, within `MACHINE_STEP_TIMEOUT`, with `PW_NOW` for `--now` and an empty `PW_BUILD`. With no probe the OS is not known, so `PW_PATH` is the PATH of the macOS template, which holds every folder of the Linux one. Status 0 when it passed, 1 when it failed, 2 for a refused argument.
- **The mode `back`.** Both `.prev` programs must be there, of this user, and executable, and `bastiond.prev --build` must answer (a previous engine that does not run on this machine is none), else `fail no_previous` and nothing changes. Then the wait for turns of the mode `install`. Then the previous engine and the engine of now trade places, so that a second `back` goes forward again. They trade as a pair: when `bastion` cannot trade, `bastiond` trades back, and a program is never missing from its fixed path. Then the engine starts again: on a Mac `bootout`, the wait for launchd, the Keeper when it does not run, `bootstrap`; on Linux the Keeper unit when it is not active, then `restart` of the engine unit. The service files and `state/service.json` stay as the install wrote them. A Keeper that runs is left alone. Last, the engine must answer `doctor` with a Keeper, as after an install.
- **Its texts.** `no_previous`: "There is no previous engine on <name> to go back to." `turns`: "A chat of <name> still runs a turn. Go back again with --now to stop it." `engine`: "The previous engine on <name> did not answer. Go back again to return to the engine it replaced." `keeper`: "The previous engine on <name> has no Keeper." Any other word has its text of 5.1.
- **`deploy-host.sh --back`.** `deploy-host.sh [--dry-run] [--test] [--restart-keeper] [--now] --back (--local | <ssh host>)`. It builds nothing. An SSH host: the tool of the last build runs `bastion machine back` (5.4). `--local`: both `.prev` programs must be there, else "there is no previous engine to go back to: <path> is missing" and status 1, and `bastiond.prev --build` must answer, else "the previous engine does not run: <path> --build failed" and status 1, in a dry run too; then step 4b (the wait for turns), the trade of places, and steps 6 to 9 of a deploy. `--back` with `--remove` or `--token` is refused, status 2.
- **What an older engine does with a newer store**: CONTRACTS-2.md 2.1. An engine of a build before card E1902 refuses any newer store, so the first build that can be gone back to is one with E1902.
- **Tested** with `e1902_` tests only (`engine/cli/tests/e1902_back.rs`): the script run by `sh` and `dash` with fakes in a temp root, the tool against the fake machine, `deploy-host.sh --back` as dry runs for an SSH host and as a real `--local --test` run under a temp `HOME` with a fake `launchctl`. Never against a real host.

## 6. Linux as a host

### 6.1 What is macOS only, and the Linux rule

| Piece | macOS | Linux |
|---|---|---|
| `procinfo::start_time` | `proc_pidinfo` | `/proc/<pid>/stat`, field 22 (exists, card E14) |
| The ports of a workspace (`ports.rs`) | `/usr/sbin/lsof` and `ps` | `/proc/net/tcp`, `tcp6`, `/proc/<pid>/fd`, `/proc/<pid>/stat` (exists, `tests/linux/ports-test.sh`) |
| `lsof` anywhere else | not used | not used |
| The Keeper: exit of a process that is not a child | `unknown` (CONTRACTS-2.md decision 12: no kqueue) | `unknown` too: the end is the end of file or `EIO` of the master plus the start time check |
| The Keeper and its socket | `SCM_RIGHTS` on `state/keeper.sock` | the same code |
| `doctor` `terminal-count` | `sysctl kern.tty.ptmx_max` | `/proc/sys/kernel/pty/nr` and `max` (exists) |
| `doctor`, other checks | | the same code; the new check `service` (card E810) reads `state/service.json` (written by the install, 4.3): macOS `launchctl print gui/<uid>/<label>` of both jobs, Linux `systemctl --user is-active` of both units and `Linger=yes`; with no such file (the Local engine, a hand start) it passes as "no service" |
| `finder_syncs`, `/usr/bin/defaults` | the Finder keys of CONTRACTS-2.md 5.4 | false (exists); a Linux host has no iCloud |
| Folders that macOS protects (CONTRACTS-2.md 5.3b) | the look waits `FOLDER_ACCESS_WAIT` | no such prompt: the look passes at once |
| LaunchAgents | 5.3 | systemd user units and linger (5.3) |
| Keychain steps | none in the engine | none. Claude keeps its login in `~/.claude/.credentials.json` and `gh` in `hosts.yml` of its `GH_CONFIG_DIR`: the vendor's files |
| The login shell (`device_run.rs`, `mcp_servers.rs`) | `id -P <uid>` | `getent passwd <uid>` (exists) |
| `codesign` | install step 4 | skipped |
| The projects folder | `~/Documents/Code` when it exists, else `~/Code` (`engine.rs`) | the same code: on a Linux host with no `~/Documents/Code`, `~/Code` |
| `tailscale` | the list of `ws.rs` | `tailscale` on the PATH; the engine only reads it (`status`, `whois`); operator only when those fail (4.4) |
| Push to Apple (`push.rs`, `apns.rs`) | `/usr/bin/curl` with HTTP/2 | the same: `curl` with HTTP/2 is needed for a paired phone (the probe line `curl`, 4.4) |
| `MAX_SOCKET_PATH` | 103 bytes | kept at 103 (Linux allows 107) |
| The account folders of an agent | `<home>/.claude-<x>`, `<home>/.codex-<x>` | the same rule under `/home/<user>` |

### 6.2 Tests in the Linux VM

A Lima VM on the 14 (owner, p8-2 c): `template://ubuntu-lts`, arm64, named `bastion-p8`, with systemd. Card I801, run by the lead with `tests/p8/linux-vm.sh`, one command at a time:

1. `scripts/build-linux.sh arm64`; the VM starts (`limactl start --name=bastion-p8 --tty=false template://ubuntu-lts` the first time).
2. `bastion machine probe lima-bastion-p8 --ssh-config ~/.lima/bastion-p8/ssh.config --root /tmp/pw-p8 --port 48010 --label-suffix p8`: every check has a line (the script runs under `dash`; `root` is `missing writable` and passes with the test options); with no Tailscale in the VM, `tailscale` fails and `install` stops at step 1 (`i801_vm_without_tailnet_is_refused`).
3. With the VM on the owner's tailnet (his hands, 16.3): `install` with the same options; `doctor` green over SSH; both units active; linger on (`i801_vm_install`).
4. `bastion term open` in the VM, `systemctl --user restart bastion-engine-p8.service`, the shell is the same process (`i801_vm_keeper_keeps_shell`): the proof of `KillMode=process`.
5. `tests/linux/terminal-test.sh` and `ports-test.sh` against that engine.
6. `bastion machine remove` with the same test options, the units are gone, `/tmp/pw-p8` removed.

x86_64 is proven by its build only: `scripts/build-linux.sh x86_64` gives a static x86_64 ELF (`e804_` in the lead's run).

## 7. The move

### 7.1 The path of a move

The app carries every byte (D6). Engines never connect to each other (CONTRACTS-4.md 14.1): no new trust between engines.

```
app → source  preview_move { workspace_id }                         → move_preview
app → target  move_in_begin { manifest head, organization_id, project_id, check_only true }
                                                                    → move_in_status (lacks, nothing changes)
              the owner presses "Move"
app → source  move_out_prepare { workspace_id, include_shared, target_host_id, full_bundle }
                                                                    → move_manifest (source MOVING)
app → target  move_in_begin { manifest, organization_id, project_id }  → move_in_status (the move opens)
for each file of the manifest, from its `received`:
  app → source move_read { move_id, file, offset }                  → move_chunk
  app → target move_write { move_id, file, offset, data }           → move_written
app → target  move_in_finish { move_id }                            → workspace READY
app → source  move_out_finish { move_id }                           → workspace MOVED
```

The "manifest head" of the first `move_in_begin` is the manifest that the app builds from the preview (`move_preview.head`): every field but `move_id`, the checkpoint fields and `files`.

**Go on.** For a workspace in `MOVING` (after a cut, a restart of the app, or in another app), the app sends `move_out_prepare` (it answers the manifest of a prepared move again, 7.3), then `move_in_begin` with it. A target that knows the `move_id` answers its `state` first (7.7 step 1), and the app does what it says: `OPEN`, it carries the bytes from `received`; `FINISHING`, it sends `move_in_finish` again; `FINISHED`, it sends `move_out_finish`; `CANCELLED`, it sends `move_cancel` to the source.

**Cancel.** The app cancels the target first, and the source only after the target answered `done` (7.9).

### 7.2 `preview_move { workspace_id }`

Gives `move_preview { bytes, shared, stays, running_chats, live_terminals, queued_chats, new_session_chats, head }`. Refused as `preview_archive` is (CONTRACTS-6.md 7.2), with the same texts. Nothing changes.

- `bytes`: the size of the package without shared folders: the files that `worktree.pack` and `chats.pack` would hold, plus `git rev-list --objects --disk-usage` of the revisions of 7.4 (git 2.31 has it).
- `shared`: each shared folder of the project with `path`, `bytes` and `files` (a walk with links not followed, cut at `MOVE_PACK_ENTRIES_MAX` files with `too_large` true).
- `stays`: what does not travel and stays in the old copy: the lost list of CONTRACTS-6.md 7.3 without the kinds that a move carries (`TOO_LARGE`, `CHANGED_COPY` and `CHANGED_BYTES` travel), so the kinds `IGNORED` and `NESTED_REPO`, with the limits and the `…` entry of 7.3.
- `running_chats`, `live_terminals`: as `archive_preview`. The move stops them.
- `queued_chats`: chats with prompts in their queue. `move_out_prepare` refuses while one has any (8.6).
- `new_session_chats`: chats whose agent session cannot travel (8.4, 8.5): their next prompt on the target starts a new session.
- `head`: the `MoveManifest` with `version`, `source_host_id`, `workspace_id`, the workspace and project fields, `needs`, and `bytes`.

### 7.3 `move_out_prepare { workspace_id, include_shared, target_host_id, full_bundle }`

**Refused before any change:** the refusals of an archive (CONTRACTS-6.md 7.2, with their texts); a chat with prompts in its queue (`a chat of this workspace has prompts in its queue: send or cancel them first`); less free space on the volume of the root than the `bytes` of a preview made now plus `MOVE_DISK_SPARE_BYTES` (`this host needs <n> GB free to make the package`); an entry of `include_shared` that is not a shared folder of the project (`INVALID_ARGUMENT` `not a shared folder of this project`); a `target_host_id` that is not a valid ID or is the host ID of this engine (`INVALID_ARGUMENT`). **A workspace in `MOVING` whose move is prepared** (step 5 done) is not refused: the answer is its manifest again, and nothing changes.

**Steps**, with the intent `move_out` (subject: the workspace), its step written before each:

1. State `MOVING`, step `MOVE_OUT`, `Workspace.move_id` a new ID, the row of `move` (side `out`). Every chat is marked as being stopped, a turn that runs is interrupted (its end is the turn boundary of D6), every process is stopped, pending approvals end: CONTRACTS-6.md 7.4 step 1. `Workspace.moved_to_host_id` is set to `target_host_id` here (so another app can "Go on" to the right host, 7.1), and cleared again whenever the workspace goes back to `READY` (lead, 17 Nov, from S8b).
2. Every terminal of the workspace is closed (7.4 step 2).
3. A checkpoint of the kind `BEFORE_MOVE`. `checkpoint.rs` treats it as `BEFORE_ARCHIVE` (S8: `matches!(kind, BeforeArchive | BeforeMove | BeforeMoveIn)` in its two places): the skip-worktree and assume-unchanged flags are cleared in the scratch index, and the owner's index is kept (CONTRACTS-6.md decision 35). It writes no note in any chat, as an archive. A failure: back to `READY`, `TOOL_FAILED` `the checkpoint failed: nothing moved`.
4. The package (7.4) in `state/moves/<move_id>/`. Above `MOVE_PACKAGE_MAX_BYTES`: back to `READY`, `LIMIT_EXCEEDED` `the package is larger than <n> GB`. A git or disk error: back to `READY`, `TOOL_FAILED` `the package could not be made. The log of the engine has the cause.`
5. The manifest is stored in the `move` row. Prepared: the answer is `move_manifest`.

"Back to `READY`": the package folder removed, `move_id` cleared, the `move` row `cancelled`, the intent closed. The chats stay stopped; their queues are empty (the refusal above). From step 1 on, the workspace refuses what an archived workspace refuses (7.12).

### 7.4 The package

`state/moves/<move_id>/`, mode 0700. Five files at most, each in the manifest with `bytes` and `sha256`, and one file that stays on the source:

| File | Holds |
|---|---|
| `repo.bundle` | `git bundle create <file> --stdin` in the main folder, with the environment of the project. Its input holds revisions only (before git 2.42 an option there is refused): `refs/heads/<branch>`; every ref that `git for-each-ref --format=%(refname) refs/bastion/cp/<workspace_id>/` lists (the checkpoints and the kept indexes); with no origin, or `full_bundle`, also `refs/heads/<base branch>` when it exists; else one line `^<object>` for each object name that `git for-each-ref --format=%(objectname) refs/remotes/origin/` prints. When git refuses an empty bundle, it is made again with no `^` line (CONTRACTS-6.md 13) |
| `worktree.pack` | Paths relative to the worktree: each file of the copy list that is in the worktree, `.context/` whole, and the lost entries of the kinds `TOO_LARGE` and `CHANGED_BYTES` of the **whole** lost list (`lost::entries`, never the page of the preview) |
| `chats.pack` | For each chat: `journal/<chat_id>/<segment>`; the agent's own session files (8.3, 8.4) under `claude/<chat_id>/` or `codex/<chat_id>/` (card E807a) |
| `shared.pack` | Only with `include_shared`: `<entry>/…` for each checked entry, from `<main>/<entry>` |
| `rows.json` | `{"version":1,"workspace":{…},"chats":[…],"checkpoints":[…]}`: the columns of the `workspace` row that travel (`name`, `branch`, `start_ref`, `created_ms`, `checkpoint_seq`), every column of each `chat` row of the workspace, every column of each `checkpoint` row of the workspace. At most `MOVE_ROWS_MAX_BYTES` |
| `lost.json` (not in the manifest; stays) | Every entry of the whole lost list with its path, kind, bytes and modification time: what 7.12 compares before the old copy is removed |

Never in a package: a shared folder that the owner did not check, an ignored folder other than `.context/`, a folder of `REBUILD_FOLDERS` or `rebuildable`, a nested repository, the git folder of the worktree (`modules/` of submodules stays in the old copy), the usage rows, and the columns `codex_config_ok`, `opencode_config_ok`, `claude_config_ok`, `nested_reported`, `archive_*` of the workspace.

### 7.5 The pack format

```
"PWPACK1\n"                                              8 bytes
entry:  kind u8 (1 file, 2 folder, 3 link) | path length u16 BE | path |
        mode u32 BE (the permission bits) | size u64 BE | data (size bytes)
end:    kind 0, and nothing after it
```

- **The writer** walks with `symlink_metadata` and follows no link. A folder comes before its entries. A file's data is its bytes; a link's data is its target text; a folder has size 0. FIFOs, sockets and devices are left out, with a log line. `chats.pack` and `worktree.pack` hold no link: a link there is left out, with a log line, and stays in the old copy (`preview_move` lists it in `stays`); the reader refuses a link in either (lead, 17 Nov, second review of E805: the engine writes below `.context/` and the copy list after the unpack, so no link may sit above those places). At most `MOVE_PACK_ENTRIES_MAX` entries and paths and link targets of at most `MOVE_PACK_PATH_MAX_BYTES` (`LIMIT_EXCEEDED`). The writer applies the path rule of the reader to every entry it would write; an entry that breaks it (a `.git` part with no regard to case, a control character such as the `\r` of `Icon\r`, a name that is not UTF-8) stops the pack with `FAILED_PRECONDITION` `<path> cannot travel: rename or remove it, then move again` (prepare goes back to `READY`, nothing travels, nothing is lost). A pack that the writer makes is always one that the reader takes (lead, 17 Nov, check of E805). **The reader** resolves each link target only through folders that this pack made: a `..` that would pop a part that is not a folder of this pack, or that would leave the root, refuses the pack.
- **The reader** refuses the whole pack (`FAILED_PRECONDITION` `the package is damaged`) for: another first line; more than `MOVE_PACK_ENTRIES_MAX` entries; a path or a link target above `MOVE_PACK_PATH_MAX_BYTES`; a path that breaks the path rule of CONTRACTS-6.md 3.1 (empty, absolute, an empty, `.` or `..` part, a NUL or a control character, not UTF-8, a `.git` part with no regard to case); a path whose parent is not a folder entry that this pack made before it; a path seen twice; a kind it does not know; data shorter than its size; anything after the end; **a link in `chats.pack`**; in `worktree.pack` and `shared.pack`, a link whose target is absolute or, joined to the folder of the link, leaves the root of the pack; in `worktree.pack`, a link at `.context` or at a path that the copy list matches. A name that the disk takes as one already made (a case or a Unicode form that the volume does not tell apart) is `FAILED_PRECONDITION` `two files of the package have the same name on this disk: <path>`.
- It unpacks into a new empty folder `state/moves/<move_id>/unpacked/<pack>/`, creates each file with `O_CREAT | O_EXCL | O_NOFOLLOW` and mode `mode & 0o777`, and creates a link only as a link. Every parent is a folder that this reader made, so no entry writes through a link. The files then move into place with `moves::move_into` (which follows no link).

### 7.6 Carrying the bytes

- `move_read { move_id, file, offset }` gives `move_chunk { file, offset, data }`: at most `MOVE_CHUNK_BYTES` from `offset`; empty `data` at or past the end. `NOT_FOUND`: no such move here, or a `file` that is not in its stored manifest. `FAILED_PRECONDITION`: the move is not prepared on this host as `out`.
- `move_write { move_id, file, offset, data }` gives `move_written { file, received, written }`. `NOT_FOUND`: a `file` that is not in the stored manifest. `data` above `MOVE_CHUNK_BYTES`, or `offset + size` above the size of that file in the manifest: `INVALID_ARGUMENT`. `offset` not equal to what the file holds now: nothing is written, `written` false, and `received` says where to go on. Else the bytes are appended, `written` true. The file gets `fsync` when it reaches its size. `received` is the length of the file on disk: no other record.
- **The app** sends one file after the other, in the order of the manifest, and reads the next chunk only after the write before it answered. After a cut it sends `move_in_begin` again (same manifest): `files[].received` says where each file stands. The app never writes a chunk to its own disk and never logs one.

### 7.7 `move_in_begin { manifest, organization_id, project_id, check_only }`

Gives `move_in_status { move_id, lacks, will_clone, replaces_old_copy, files, free_bytes, state, step, error }`. In this order:

1. **A known `move_id`.** When this host has a `move` row of side `in` with this `move_id`: a manifest with another content is `INVALID_ARGUMENT`; else the answer is its `state`, and nothing more is checked: `OPEN` (with `files[].received`), `FINISHING` (`move_in_finish` began: with its `step` and `error`), `FINISHED`, `CANCELLED`.
2. **The names**, before anything is stored or looked up. With `check_only` the manifest is a head (7.1): `move_id`, `checkpoint_n`, `checkpoint_commit`, `head_commit`, `checkpoint_max` and `files` must be empty or 0 and are not checked further; the full manifest of the second call is checked whole. `INVALID_ARGUMENT` `the manifest holds a value that this host refuses: <field>` unless all hold: `move_id`, `workspace_id`, `source_host_id`, every entry of `chat_ids` and a non-empty `organization_id` pass `is_valid_id`; each `files[].name` is one of the five names of 7.4, at most once each, and each `sha256` is 64 lower-case hex characters; `checkpoint_commit` and `head_commit` are 40 or 64 lower-case hex characters; `checkpoint_n` is 1 or more and at most `checkpoint_max`; `branch` and `base_branch` pass the branch rule of CONTRACTS-2.md 3.1 and `git check-ref-format --branch`; `project_name` passes the project-name rule of CONTRACTS-2.md 3.1, and `name` the workspace-name rule there; `origin_url` is empty or at most 2,048 bytes with no space and no control character, not starting with `-`, and starts with `https://`, `http://`, `ssh://`, `git://` or is `<user>@<host>:<path>`; each `needs` entry has an `agent_id` of the rule of CONTRACTS-5.md 3.1 and an `account` that is `a`, `provider:<p>` with `<p>` of the provider rule there, or an account name of the rule of `update_organization` (`check_name`: 1 to 64 characters, no `/`, no control character) that is not `.` or `..`.
3. **The lacks**, all of them (each failing one is one `lacks` entry with a kind and a fixed text).
4. **A stale move.** An open `in` move of the same workspace with another `move_id` that has not begun step 5 of `move_in_finish` is cancelled first (7.9). One that has holds a `MOVING` row here: the lack `WORKSPACE`.
5. **The move opens** (not with `check_only`, and only with no lack): the `move` row (side `in`, the manifest, `organization_id`, `project_id`), the folder `state/moves/<move_id>/`, and the answer lists each file with `received` 0.

With `check_only` (or with any lack) nothing is stored: steps 2 and 3 only.

| Kind | Lacks when | Text |
|---|---|---|
| `VERSION` | `manifest.version` is not 1, or the encoded manifest is above `MOVE_MANIFEST_MAX_BYTES` | "This package comes from another version of Bastion. Update both hosts." |
| `WORKSPACE` | a workspace with this ID is here in another state than `MOVED` | "This workspace is on <host> already." |
| `ORGANIZATION` | no project matches (below) and `organization_id` is not an organization here | "Choose an organization of <host>." |
| `PROJECT` | no project matches and none can be made: the origin is not a GitHub repository (CONTRACTS-6.md 5.1); or the folder that the clone or the bundle would make (`<projects folder>/<repo name>`, or `<projects folder>/<project name>` with no origin) exists; or the projects folder breaks CONTRACTS-2.md 5.4 (iCloud) or does not answer in `FOLDER_ACCESS_WAIT` (5.3b) | "Clone <origin> on <host> first." / "A folder <name> is in the projects folder of <host>: choose its project, or move it away." / the text of 5.4 or 5.3b |
| `GITHUB_LOGIN` | a clone is needed and the organization has no GitHub login here, or it is logged out | "The organization <name> has no GitHub login on <host>, so the project cannot be cloned." |
| `TOOLS` | the engine has no `git` or no `gh` (`Engine::tools` fails) | "git and gh are needed on <host>." |
| `AGENT` | an agent of `needs` is not in the registry here, or its program is not found (CONTRACTS-5.md 3.4) | "<agent> is not installed on <host>." |
| `ACCOUNT` | an account of `needs` is not `a` and not an account of the organization for that kind; or its config folder (CONTRACTS-5.md 13.1) is missing here. `provider:<p>` accounts need only the agent entry | "The account <x> of <agent> has no folder on <host>: log in to it in a terminal of <host> first." |
| `BRANCH` | the branch is the base branch of the project here; or a branch of that name is checked out in a worktree here that is not this workspace's old copy. (A branch of that name that is not checked out passes here; step 4 of 7.8 moves it only when its tip is an ancestor of the moved head) | "The branch <branch> is the base branch of the project on <host>." / "The branch <branch> is checked out in another folder of <host>." |
| `DISK` | the volume of the root has less than 3 × `manifest.bytes` + `MOVE_DISK_SPARE_BYTES` free (the package, what is unpacked, the checkout). A clone is not counted: its size is not known here; a clone that fills the disk fails step 3, before the cancel point | "<host> needs <n> GB free for this move." |

**The project and its organization.** The project, in this order: the project of the `MOVED` row of this workspace (D7); the project that the owner chose (`project_id`, a project here of kind `GIT`); a project here whose normalized origin equals the normalized `manifest.origin_url`; with a GitHub origin, a clone (`will_clone` true); with no origin, a project made from the bundle. When an existing project matches (the first three), **the workspace takes the organization of that project**: `organization_id` is not read, and the lacks `GITHUB_LOGIN` and `ACCOUNT` use that organization. `organization_id` counts only for a clone or a project made from the bundle. **The normalized origin:** trim; drop one trailing `/` and one trailing `.git`; `git@<host>:<path>` and `ssh://[<user>@]<host>[:<port>]/<path>` become `<host>/<path>`; `https://`, `http://` and `git://` drop the scheme and any `<user>@`; the host in lower case, and for `github.com` the path too. Two origins match when the texts are equal (test `e808a_origin_normalized`, with a table).

### 7.8 `move_in_finish { move_id }` and `move_out_finish { move_id }`

**`move_in_finish`**, with the intent `move_in` (subject: the workspace ID of the manifest). `NOT_FOUND`: no move with this ID here. A finished move answers the workspace as it is. `FAILED_PRECONDITION` `the package is not complete`: a file whose `received` is below its size. Steps:

1. **The lacks again**, only while the move has not reached step 5 (7.7 step 3: the organization, the accounts, the tools or the disk may have changed): a lack is `FAILED_PRECONDITION` with its text. Here `DISK` asks for what is still needed, 2 × `manifest.bytes` + `MOVE_DISK_SPARE_BYTES` (the package is on the disk already), and `WORKSPACE` and `BRANCH` leave out this move's own row and branch. Then **the hashes**: each file against its `sha256`. A file that differs is cut to 0 bytes, and the answer is `FAILED_PRECONDITION` `a file of the package was damaged on the way: it is sent again` (the app sends it again from 0).
2. **Unpack** (7.5; a folder `unpacked/` from an earlier run is removed and made again). Then **`rows.json`**, refused as `the package is damaged` unless: every chat row and every checkpoint row has the manifest's `workspace_id`; the set of `chat_id` equals `manifest.chat_ids`; every (agent, account) of a chat row is in `needs`; every `native_session_id` passes its rule (8.3, 8.4) or is empty; no `chat_id` is here in another workspace; no `native_session_id` of a chat of `claude` or `codex` is the session ID of a chat of another workspace here (their session files share one folder of the account: lead, 18 Nov, check of E807b). The workspace row of `rows.json` has the manifest's `name`, `branch` and `start_ref` (lead, 18 Nov, check of E809a: later steps use those values as checked).
3. **The project** (7.7): a clone with `clone_project` (CONTRACTS-2.md 5.1, the login of the organization, `CLONE_TIMEOUT`); or, with no origin, `git clone --branch <base branch> <bundle> <projects folder>/<project name>` then `git remote remove origin`; then the project row as `open_project` makes it.
4. **The refs.** `git bundle verify`; a missing prerequisite after one `git fetch origin`: `FAILED_PRECONDITION` `origin lacks commits that the package needs: cancel, then move again with the whole history` (the app offers that move with `full_bundle`). Then `git fetch <bundle> +refs/bastion/cp/<id>/*:refs/bastion/cp/<id>/*`, and `+refs/heads/<branch>:refs/bastion/move/<move_id>/head` when `git bundle list-heads` names that ref. **A branch with no commit of its own** (its tip is a commit that origin has, the usual case of uncommitted work) is not in a thin bundle: git leaves out every ref whose tip is one of the `--not` objects. Then the head is `manifest.head_commit`: `git update-ref refs/bastion/move/<move_id>/head <head_commit>` after `git cat-file -e <head_commit>^{commit}` passes (it passes after the `git fetch origin` above; else the same `FAILED_PRECONDITION` `origin lacks commits …`). Either way the head must equal `manifest.head_commit`, else `FAILED_PRECONDITION` `the package is damaged` (lead, 17 Nov, from the tests of S8b). **The branch:** missing here, or a branch whose tip is an ancestor of that head (`git merge-base --is-ancestor`), passes: moving it loses nothing. That covers the branch of a `MOVED` row, and the branch that "Remove the old copy" or "Remove the half-made copy" left behind (both keep the branch, CONTRACTS-6.md 7.6). Else `FAILED_PRECONDITION` `the branch <branch> on this host has commits that the moved workspace does not have`.
5. **The workspace row**, written now, before the old copy or the branch is touched: made (or the `MOVED` row updated) in `MOVING`, step `MOVE_IN`, `move_id` set, `came_from_host_id` = `manifest.source_host_id`, the project of step 3. When another workspace holds its old port block (`port_block_taken`), `port_base` becomes 0 first, as restore step 2 does. From this step on, a failure leaves this row with `error` set.
6. **The old copy** (only when the workspace was here as `MOVED`, D7, 7.11).
7. **The branch** is made at that head, or moved to it with `git update-ref refs/heads/<branch> <head> <old>`. `refs/bastion/move/<move_id>/head` is removed.
8. **The rows**, in one transaction: the workspace row gets its name (when another workspace of the project here has that name now, the next free `-<n>` of CONTRACTS-2.md 6.2), branch, `start_ref`, `created_ms`; the `chat` rows of `rows.json` (replacing rows with the same ID: only the ones of this workspace, by step 2); the `chat_turn` and `chat_prompt` rows of these chats removed; the `checkpoint` rows of the workspace replaced by those of `rows.json` (plus the row of step 6); `checkpoint_seq` the highest number; `used_name` gets the name. The allowances of project config are not carried: they are NULL (the owner allows again here, CONTRACTS-5.md 5.10).
9. **The worktree:** `git worktree add <root>/w/<workspace_id> <branch>`, the git command of CONTRACTS-6.md 7.5 step 2 (with its texts). The start `existing_branch` of CONTRACTS-6.md 13 is card E49, which is not on this branch: the move does not need it.
10. **The files of the checkpoint** `manifest.checkpoint_n` with `checkpoint::checkout` (CONTRACTS-6.md 7.5 step 3): the work is back as uncommitted, unstaged work.
11. **The files of the package:** `worktree.pack` into the worktree with `Conflict::Replace` (it holds the bytes the owner had); each folder of `shared.pack` into `<main>/<entry>` when that is missing or an empty folder, else into `state/moves/<move_id>/kept-shared/<entry>` (never into a folder that other workspaces of this host use; the sheet said so); then the steps of CONTRACTS-2.md 6.1 from `COPY` (the copy step skips a file that is there), the shared links, `.context/`, the exclude file, a port block.
12. **The chats** (section 8). Each joins the running engine through `load_one_chat` of S8.
13. **The setup command**, under CONTRACTS-2.md 6.1 step `SETUP`: it runs only when the owner approved it on this host.
14. `READY`, `move_id` cleared; the `move` row `finished`; `state/moves/<move_id>/` removed except `old-copy/` and `kept-shared/`; the intent closed.

A step from 5 on that fails leaves `MOVING` with `step` `MOVE_IN` and `error` set; the owner sends `move_in_finish` again (a new `command_id`) and it goes on from that step, or removes the half-made copy (7.9). A step before 5 that fails leaves the move open and nothing else: a resend, or a cancel. Each step can run again.

**`move_out_finish`**, on the source, once the target answered `READY` (the app sends it; the source cannot see the target, and trusts the app: a wrong finish leaves a read-only copy, never a loss). Refused unless the move is prepared here. Steps, with the intent `move_out` at step 6: state `MOVED`, `moved_to_host_id` = the `target_host_id` of prepare, `moved_ms`, `move_id` cleared; the port block is free (the unique index of ports leaves out `MOVED`); the package folder removed except `lost.json`; the `move` row `finished` (it keeps the manifest); the intent closed. The worktree stays as the old copy.

### 7.9 `move_cancel { move_id }`

- **On the source:** allowed while the move is prepared, or in steps 1 to 5 of prepare: the workspace goes back to `READY` as 7.3 says. After `move_out_finish`: `FAILED_PRECONDITION` `the move finished on this host`.
- **On the target:** allowed until step 5 of `move_in_finish` begins: `state/moves/<move_id>/` and `refs/bastion/move/<move_id>/head` are removed, the row becomes `cancelled`; a project made in step 3 and the checkpoint refs of step 4 stay (they hold nothing that a later move does not fetch again). From step 5 on: `FAILED_PRECONDITION` `the move is past the point where it can be cancelled on this host: finish it, or remove the half-made copy`. A finished move: `FAILED_PRECONDITION` `the move finished on this host`.
- An unknown or cancelled `move_id`: `done`.
- **The app** cancels the target first, and the source only after the target answered `done`. When the target cannot be reached, the app cancels the source alone only for a move that the target never opened (no `move_in_begin` of it answered a `move_id`; the app keeps that for each move it runs); else it says "Connect to <target> to cancel this move." (17.2, question 1.)

**The half-made copy.** `delete_workspace` (typed name, CONTRACTS-6.md 7.6) also takes a workspace in `MOVING` with step `MOVE_IN` and `error` set (a row of step 5): it removes the worktree, the rows of the workspace and its chats, and the journals and agent files that step 12 wrote; the `move` row becomes `cancelled`. The checkpoint refs and the branch stay: they hold the checkpoint of the old copy (7.11) and cost nothing until the owner's `git gc`. What step 6 and step 11 kept stays in `state/moves/<move_id>/`.

### 7.10 At an engine start

S8 adds the intents `move_out` and `move_in` to the dispatch of `engine.rs`, at the place of the archive intents (before `load_chats`, the goings-on after it), with the skeletons `intent_at_start` of `move_out_end.rs` and `move_finish.rs`. Their rules:

- `move_out` at steps 1 to 4: back to `READY` (7.3). At step 5: stays prepared. At step 6: `move_out_finish` goes on.
- `move_in` at steps 1 to 4: the intent is closed, the move stays open (the next `move_in_finish` removes `unpacked/` and makes it again). From step 5 on: it goes on from its step by itself, as a restore does.
- Nothing is removed at a start. `bastion doctor` (check `moves`, card E810) passes and counts the `old-copy/` and `kept-shared/` folders kept on purpose; it fails only for a folder of `state/moves/` with no `move` row.

### 7.11 Back to a host that holds the workspace as `MOVED` (D7)

Step 6 of 7.8, after the branch check of step 4 and the row of step 5:

1. `forget_chats_of(workspace)`: the engine stops holding the chats of the old copy. Until step 12, `load_chats` at a start skips the chats of a workspace with an open `move_in` intent at step 6 or later (S8), so a crash in between never cuts a journal that moved away.
2. A checkpoint of the old copy, of the kind `BEFORE_MOVE_IN` (treated as `BEFORE_ARCHIVE`, 7.3 step 3), with `checkpoint::take_after` and `last` the highest number of the rows here and of `rows.json` (its commit: the one of that number, fetched in step 4). So its number is above every number of the package, and nothing overwrites it. Its row joins those of step 8.
3. The lost entries of the old copy (CONTRACTS-6.md 7.3, rebuildable folders left out), its `.context/`, and the journals of its chats move to `state/moves/<move_id>/old-copy/` (`moves::move_into`, `Conflict::Beside`); `modules/`, `logs/` and `refs/` of its git folder go to `old-copy/git/` (CONTRACTS-6.md decision 35).
4. `git worktree remove --force` and `git worktree prune`, as an archive removes a worktree.

Nothing is lost: what a checkpoint keeps is in step 2, the rest in `old-copy/`, which only the owner removes. One workspace ID and the same chat IDs on every host.

**After the check of E809c (lead, 18 Nov):** (a) the git folder of the old copy is used only when it is `<common>/worktrees/<name>` and its `gitdir` file points back to `<folder>/.git` (else nothing of the git folder moves, a log line names it, and `git worktree prune` is not run for it); the archive keeps the same rule. (b) Each run of step 6, a resend included, takes the checkpoint of the old copy again before it removes anything (no new number when nothing changed), so edits made between a failed step 6 and its resend are kept. (c) Step 4 never replaces a ref of `refs/bastion/cp/<workspace_id>/` that points at another commit than the package's: before the fetch, each such ref is kept as `refs/bastion/kept/<workspace_id>/<n>-<move_id>`, so a checkpoint of an old copy is never lost to a later move whose numbers meet it. The layout of `old-copy/` is `files/`, `context/`, `chats/<chat_id>/`, `git/`; a file `removing` in the move folder marks that the removal of the worktree began.

### 7.12 The commands of older parts in `MOVING` and `MOVED`

Both refuse what `ARCHIVING` and `ARCHIVED` refuse (CONTRACTS-6.md section 2, "Commands of older parts in the new states"), with the texts `this workspace is moving` and `this workspace moved to another host`; `read_events`, `list_checkpoints` and the `session:` streams work. Also refused in both: `archive_workspace`, `restore_workspace`, `preview_move`.

**"Remove the old copy"**: `delete_workspace` takes a `MOVED` workspace. First, before anything is removed, it compares the worktree tree now, made in the mode of an archive (`checkpoint::worktree_tree_all`: the flags cleared, as the `BEFORE_MOVE` checkpoint was made), with the tree of checkpoint `checkpoint_n` of the manifest of its finished move, and the lost entries now with `lost.json` (path, bytes, modification time). Any difference: `FAILED_PRECONDITION` `the old copy changed after the move: <n> files`, unless `even_if_changed` is true (the app's second typed confirmation, which names the count). Then the order of CONTRACTS-6.md 7.6, with `git worktree remove --force` of its folder first, and `state/moves/<move_id>/` of that move removed. Nothing on the target is touched.

**After the check of E809d (lead, 18 Nov):** (a) a file of `.context/` whose modification time is after `moved_ms` counts as a change of the old copy (the tree and `lost.json` leave `.context/` out). (b) A delete intent left open by a failed delete goes on at an engine start only when no move of this workspace into this host finished after the intent opened; else the intent is closed and nothing is removed, so a later copy is never removed without a new typed name.

## 8. What a chat brings (D8)

### 8.1 Rows and journals

The checks of 7.8 step 2 come first. The `chat` rows travel in `rows.json` with every column (`capabilities`, `parent_chat_id`, `cuts`, `last_seq` included). The journal segments travel in `chats.pack` and go to `state/chats/<chat_id>/` (mode 0700, files 0600). Then, for each chat, `load_one_chat` of S8 runs the open of CONTRACTS-3.md 6.5, sets `parent_chat_id` as `load_chats` does, and makes it a chat of the running engine: with no `chat_turn` row it reads the journal from its start and makes the rows of `chat_turn` and `chat_prompt`. `last_seq` must come out as the one of the row; else the rule of 6.5 step 1 holds (`cuts` grows, the epoch changes). A client that watched the chat on the source then resumes on the target with `resume_current` when nothing was cut. The checkpoint rows and refs travel (7.4). The usage rows (`usage_turn`, `tool_call`, `limit_sample`) stay on the source: each host shows its own history.

### 8.2 The organization and its accounts

When an existing project of the target matches (7.7), the workspace takes that project's organization. Else (a clone, or a project made from the bundle) it is `organization_id` of `move_in_begin`, and the app chooses it (A804 has the picker): the organization of the target with the same ID (CONTRACTS-2.md decision 5 gives an organization the same ID on every host), else the one with the same name without case, else the owner picks. Its accounts and their folders must cover `needs`, else the lack `ACCOUNT` refuses the move with the reason (7.7).

### 8.3 Claude (card E800, the experiment, done)

**What E800 did** (lead, merged, record `tasks/E800.md` on the lead's branch; D9). A Claude chat on the 16 (Claude Code 2.1.322, account folder `~/.claude-b`, haiku, one short turn) in `/tmp/pw-p8/w/e800-a`. Its transcript was one file, `<account folder>/projects/-private-tmp-pw-p8-w-e800-a/<session>.jsonl` (on macOS `/tmp` is `/private/tmp`: Claude names the folder after the real path). No side folder: a turn with no tool call makes none. That file alone was copied to the 14 at the same place, with the same folder made there; `claude -p --resume <session>` on the 14 (2.1.323, in its desktop session) answered from the first turn, with the same session ID and status 0. Claude made a `memory` folder beside it there.

**The second run** (same record): a chat made in `/tmp/pw-p8/w/e800-b`, its file moved into the folder of another path, `/tmp/pw-p8/other root/w/e800-b` (`-private-tmp-pw-p8-other-root-w-e800-b`: the space became `-` too); `claude -p --resume <session>` from that folder ended with status 0, the same session, and remembered the first turn. The old lines keep the old `cwd`, new lines carry the new one. Not tried: Linux, Codex, OpenCode.

**The rule.**

1. The encoded folder, on each host: the real path of its own `<root>/w/<workspace_id>` with every character that is not an ASCII letter or digit replaced by `-` (CONTRACTS-6.md 9.1). The account folder: CONTRACTS-3.md 3.2 (alias `a`: `<home>/.claude`; `<x>`: `<home>/.claude-<x>`).
2. The source carries `<account folder>/projects/<encoded>/<native_session_id>.jsonl`, the folder `<native_session_id>/` beside it when it exists (a turn with tool calls makes one), and the folder `memory/` of that projects folder when it exists, as `claude/<chat_id>/…` of `chats.pack`, links left out (7.5). `native_session_id` must be 36 characters of hex digits and `-`; else nothing is carried for that chat.
3. The target writes them under the account folder of the chat on the target, in the projects folder encoded from **its own** real worktree path (rule 1), with the same file names: the transcript as a new file and a rename (it replaces an older copy, as CONTRACTS-6.md 9.1 does), the side folder the same way, `memory/` with `Conflict::Beside` (nothing of the target's memory is written over).
4. **The roots may differ.** The second run of E800 resumed a chat from another path; the old turns keep their old paths as text, which the agent reads as history. So Take offline works with the Local engine where it is today.
5. **If a resume fails on the target anyway** (a later Claude Code that checks more): the rule of CONTRACTS-5.md 5.5 holds: the notice "<agent> could not find the session of this chat." with the button "Start a new session". The history of the chat is in the journal and stays.
6. A chat whose transcript is not found on the source moves with its history only: 8.5.

### 8.4 Codex

The session file of CONTRACTS-5.md 13.2 step 2 (`<CODEX_HOME>/sessions/<yyyy>/<mm>/<dd>/rollout-<time>-<native_session_id>.jsonl`, found by its name, never by a pattern), as `codex/<chat_id>/<yyyy>/<mm>/<dd>/<file>` (the target refuses parts that are not 4, 2 and 2 digits, and a name that does not end with `-<native_session_id>.jsonl`); on the target to the same relative path under the `CODEX_HOME` of the account of the chat, as a new file and a rename. A resume at another `cwd` is not proven (16.4): a refused `thread/resume` gives the notice and the button of CONTRACTS-5.md 5.5.

### 8.5 OpenCode and sessions that cannot move

OpenCode keeps its sessions in one SQLite database of the user, `~/.local/share/opencode/opencode.db`, shared with his terminal use (`tests/fixtures/opencode-acp/README.md`, "Load and resume"). A session is not a file: it does not travel. For such a chat, and for a Claude or Codex chat whose file was not found, the target clears `native_session_id` and writes the note `notice` (level `info`) with the text of CONTRACTS-5.md 5.5: "A new session of the agent starts here. The agent does not remember the turns above." The history stays in the journal; the next prompt starts a new session. No new note kind: `DECODER_VERSION` does not change.

**Which chats carry session files** (lead, 17 Nov, check of E807a): a chat of the agent entry `claude` carries its Claude transcript, a chat of the entry `codex` its Codex session file. A chat of any other entry (OpenCode, `codex-local`, an entry the owner added, even of kind `claude` or `codex`) carries its journal only and starts a new session on the target, as above: nothing is lost. On the target, the rule of a session ID (`session_id_ok`) applies only to chats of `claude` and `codex`; for every other chat the target clears `native_session_id` whatever it holds, and never refuses `rows.json` for it.

### 8.6 Queued prompts

A move with a queued prompt is refused (7.3). Why: the engine has no store of drafts (a draft lives in the composer of the app), a queue that moved would wait anyway (it never goes on by itself after a start, CONTRACTS-3.md 7.4), and the sheet names the chats so the owner sends or cancels their prompts first, in one look.

## 9. Take offline and Send back (D10)

- **Take offline** is a move whose target is the Local engine of this Mac. **Send back** is the move of a workspace to the host of its `came_from_host_id`. Both run 7.1.
- **The menu of the workspace header** (card A805): "Move to ▸" with each other host record that is connected and has the feature `move`; "Take offline" (the Local engine of this Mac, where it runs today); "Send back to <host>" on a workspace whose `came_from_host_id` names a connected record. All are off while a move runs in the app: one move at a time.
- **The sheet** (card A804) shows, from `preview_move` and the check-only `move_in_begin`: what travels and its size (the work, the chats, `.context/`, the kept files), each shared folder with its size and a box, off by default; "Stays in the old copy on <source>" (`stays`, folded); the running chats ("stopped now") and the live terminals ("closed"); the queued chats (Move is off until they are empty); the new-session chats; and each lack with its text (Move is off while one is there); a picker of the target's organizations when the move needs `organization_id` (8.2), and of its projects of kind `GIT` when the lack `PROJECT` names a folder that exists (7.7); a line when a shared folder would go to `kept-shared/` (7.8 step 11). "Move" runs 7.1 with a bar of the bytes and "Cancel" (7.9: the target first) until `move_in_finish` reaches step 5. At the end the workspace shows on the target, and one line says "Moved. The old copy stays on <source> until you remove it."
- **A `MOVED` workspace** (card A805) is dim in the rail, with "On <host>" (the record of `moved_to_host_id`, else "On another host"), and is read-only. Its menu: "Show on <host>" and "Remove the old copy…" (the typed name, `delete_workspace`; when the old copy changed after the move, a second typed confirmation that names the count, 7.12).
- **A `MOVING` workspace** shows "Moving to <host>…" with the bar in the app that runs it. Another app (or the same after a restart) shows "Moving" with "Go on" and "Cancel the move" when both hosts are connected (7.1, 7.9). A target `MOVING` with an error shows "Try again" (`move_in_finish`) and "Remove the half-made copy…" (the typed name, `delete_workspace`, 7.9).
- **The phone** shows `MOVING` as "Moving" and `MOVED` as "Moved" and sends no move command (card A807, 3.2).

## 10. The store and the paths

### 10.1 Migration `0006_part8.sql`

Added at the end of `MIGRATIONS`, after `0007_part7.sql` (its place, not its number, is its version: CONTRACTS-7.md 12.2). `SCHEMA_VERSION` becomes 7. The text is the file of shared change S8.

- `workspace` gets `moved_to_host_id`, `moved_ms`, `came_from_host_id`, `move_id`.
- A new table `move`: `move_id` (key), `workspace_id`, `side` (`out` or `in`), `manifest` (the encoded `MoveManifest`), `include_shared` (JSON), `target_host_id`, `organization_id`, `project_id`, `state` (`open`, `finished`, `cancelled`), `created_ms`, `done_ms`; one open move per workspace and side (a unique index).
- The intent kinds `move_out` and `move_in` (the table of CONTRACTS-2.md 6.1, no new column).
- `MOVING` (8) holds its port block: the unique index of ports (`state NOT IN (4, 6)`) does not change.

### 10.2 Paths

```
<root>/state/moves/<move_id>/            mode 0700: the package (source), or what arrived (target)
  repo.bundle worktree.pack chats.pack shared.pack rows.json
  lost.json                               source: the whole lost list; stays after the move (7.4, 7.12)
  unpacked/<pack>/                        target: the packs, unpacked (7.5)
  old-copy/                               target, D7: what the old copy held that no checkpoint keeps (7.11)
  kept-shared/<entry>/                    target: a shared folder of the package that did not go in place (7.8)
<root>/state/service.json                 the labels or units of an install, for doctor (4.3)
<root>/state/settings.json                a test install: {"projects_folder": "<root>/projects"} (4.1 rule 7)
<root>/state/tmp/install/                 the staging folder of an install (4.3)
<root>/state/services/<label>.plist       a test install on macOS (5.3)
~/.config/systemd/user/bastion-engine.service, bastion-keeper.service      Linux (5.3)
Bastion.app/Contents/Resources/engines/linux-arm64/{bastiond,bastion,BUILD}       (5.1, card E804)
Bastion.app/Contents/Resources/engines/linux-x86_64/{bastiond,bastion,BUILD}
```

## 11. Security

| Who | Can | Cannot, and what stops it |
|---|---|---|
| The owner's Mac app (an approver) | Every command of 3.1 on every host it holds a token for: carry a workspace and its chats from one host to another | Make two engines trust each other: the bytes pass through the app, engines never connect (CONTRACTS-4.md 14.1) |
| An agent on a host, as the device `cli` | `preview_move` | Start, carry, finish or cancel a move as `cli`: `Use the app.` (3.2). Part 8 keeps no promise beyond that: an agent can make its own token with `bastion token new` (no engine needed) and speak as an approver, and it can read every file of its user (ARCHITECTURE.md 11, "full control") |
| A phone (keyed device) | `preview_move` | Any other move command: `Move a workspace from a Mac.` (3.2; `is_approver` fails closed) |
| A manifest or a package that a hostile or broken source made | Fill the target's disk up to the manifest sizes; be refused | Name a path of the target: every ID, file name, branch and name of the manifest is checked first (7.7 step 2). Take a chat of another workspace, or reach an account that no lack checked: `rows.json` is checked against the manifest (7.8 step 2). Write outside the folders of its workspace: every path passes the rule of 7.5, the parents are folders the reader made, files are made with `O_EXCL | O_NOFOLLOW`, links are made as links only, never in `chats.pack`, never escaping their pack, never at `.context` or a copy-list path. Write an agent file elsewhere: the folder under the account is the target's own (8.3, 8.4), the Codex date parts are digits, and no link travels with the agent's files. Bring an allowance of project config or a tool state: neither travels (7.4); the owner allows again on the target. Swap bytes on the way: SHA-256 of each file (7.8 step 1) |
| A machine during the install | Answer the probe with any text | Run a command on the client: the tool runs `/usr/bin/ssh` and `scp` with argument lists, and puts no string of the machine into a shell string (4.1 rule 5); the home folder must match a strict pattern before it goes into a service file. Steer the owner with its text: every value is cleaned with the name rule before the app shows it. Pass as the owner's machine: the tailnet rule checks the client's own Tailscale (4.4) |
| SSH | Carry the probe, the programs and the token, once | Carry the protocol: never (D1). Ask for a password: `BatchMode=yes`. Accept a new host key: never changed |
| The token of an install | Lives in the SSH channel, the pipe of the app, the Keychain | Reach a log, a file or a command line (5.2, 4.5) |

**Accepted in part 8:** `move_out_finish` trusts the app that the target finished (a wrong finish leaves a read-only old copy, never a loss); the bytes of a package (transcripts, journals, `.context/`) pass through the memory of the app; a `bastion machine install` with `sudo -n` allowed makes `/opt/bastion` and turns linger on without asking again.

## 12. Limits

The Rust names go into `engine/core/src/limits.rs` (shared change S8). "Client" names go into `Limits.swift` too. Each has a test at the limit in the card named.

| Name | Value | What | Test |
|---|---|---|---|
| `MOVE_CHUNK_BYTES` | 524,288 | `data` of one `move_read` or `move_write` (client too) | `e806c_read_chunk_at_limit`, `e808b_write_at_chunk_limit` |
| `MOVE_PACKAGE_MAX_BYTES` | 4,294,967,296 | The files of one package, shared folders included (client too) | `e806b_package_at_limit` |
| `MOVE_DISK_SPARE_BYTES` | 1,073,741,824 | Free bytes a target keeps above three times the package at begin and twice at finish (7.7, 7.8), and a source above the package (7.3) | `e808a_disk_at_limit`, `e806a_source_disk_refused` |
| `MOVE_PACK_ENTRIES_MAX` | 200,000 | Entries of one pack, for the writer and the reader; files counted for a shared folder | `e805_entries_at_limit` |
| `MOVE_PACK_PATH_MAX_BYTES` | 4,096 | A path, or a link target, in a pack | `e805_path_at_limit` |
| `MOVE_MANIFEST_MAX_BYTES` | 65,536 | One encoded `MoveManifest` | `e808a_manifest_at_limit` |
| `MOVE_ROWS_MAX_BYTES` | 67,108,864 | `rows.json`, read whole by the target | `e807b_rows_at_limit` |
| `MOVE_ORIGIN_MAX_BYTES` | 2,048 | `origin_url` of a manifest (7.7 step 2; client too) | `e808a_origin_at_its_limit` |
| `NAME_MAX_CHARS` | 64 characters | A project, organization, account or GitHub login name (`check_name`, CONTRACTS-2.md 3.1; client too) | `e808a_account_that_check_name_refuses` |
| `LABEL_SUFFIX_MAX` | 16 characters | The test label suffix of `bastion machine` (4.1 rule 7) | none: the existing tests of the option do not reach 16 |
| `SSH_NAME_MAX` | 253 characters | An SSH name (client too) | `e801a_ssh_name_at_limit` |
| `MACHINE_CONNECT_TIMEOUT` | 15 seconds | `ConnectTimeout` of ssh and scp | `e801a_ssh_line` |
| `MACHINE_PROBE_TIMEOUT` | 60 seconds | One run of the probe | `e801a_probe_timeout` |
| `MACHINE_STEP_TIMEOUT` | 900 seconds | One copy or one run of the script in `install` (holds `MACHINE_TURN_WAIT`) | `e803a_step_timeout` |
| `MACHINE_TURN_WAIT` | 600 seconds | The wait for running turns before the programs are replaced | `e802_turn_wait` |
| `MACHINE_TURN_STEP` | 5 seconds | Between two looks at the turns | `e802_turn_wait` |
| `MACHINE_JOB_WAIT` | 40 seconds | launchd forgets a job that stops | `e802_job_wait` |
| `MACHINE_ENGINE_WAIT` | 15 seconds | The new engine answers `doctor` | `e802_engine_wait` |
| `MACHINE_DISK_MIN_BYTES` | 10,000,000,000 | Free bytes a machine needs for the install | `e801b_disk_at_limit` |
| `MACHINE_OUTPUT_MAX_BYTES` | 1,048,576 | What the tool reads of one run of the script | `e801a_output_at_limit` |
| `GIT_MIN_VERSION` | 2.31 | git of a host (the number of CONTRACTS-2.md 11, now named; `doctor` uses it) | `e801b_git_at_limit`, `e810_git_at_limit` |
| `ENGINES_KEPT` | 1 | Engines that an update of a host keeps to go back to (5.6). The scripts hold it in the name `.prev` | `e1902_one_previous_engine_in_the_scripts` |

Reused: `PORT_STABLE`, `DEVICE_NAME_MAX`, `DISK_LOW_BYTES`, `KEEPER_RETRY`, `CLONE_TIMEOUT`, `TOOL_TIMEOUT`, `TOOL_OUTPUT_MAX_BYTES` (client too: the line limit of the machine tool), `CHECKPOINT_FILE_MAX_BYTES`, `REBUILD_FOLDERS`, `LOST_LIST_MAX`, `LOST_LIST_BYTES`.

**Test ports.** Part 8 uses 48000 to 48999: the drill engine 48000, the VM engine 48010; tests that need a fixed port take one from 48100 up.

## 13. What changes in the older contracts

| Where | Change |
|---|---|
| `CONTRACTS.md` 9.1 | The root `~/.bastion` is never made by an install of the app (D4); `bastion machine` joins 9.3 (4.1) |
| `CONTRACTS.md` 9.3, `Welcome` | `features` gets `move` (3.4) |
| `CONTRACTS-2.md` 3.3 | `MOVING` and `MOVED` are used (section 7) |
| `CONTRACTS-2.md` 6.6 | Also the intents `move_out` and `move_in` (7.10) |
| `CONTRACTS-2.md` 8.1 | The service file of the Keeper on Linux is `bastion-keeper.service` (5.3) |
| `CONTRACTS-2.md` 11, `doctor` | The number 2.31 is `GIT_MIN_VERSION`; new checks `service` and `moves` (E810) |
| `CONTRACTS-2.md` decision 24 | Stays: no `--relative-paths`. A move makes a new worktree on the target |
| `CONTRACTS-3.md` 10.2 | Kinds `BEFORE_MOVE` and `BEFORE_MOVE_IN`, treated as `BEFORE_ARCHIVE` by `checkpoint.rs`; no note in any chat (7.3) |
| `CONTRACTS-6.md` section 2, 7.6 | The rows of 3.1; `delete_workspace` also for `MOVED` (with the change check and `even_if_changed`) and for a failed `MOVING` target (7.9, 7.12) |
| `CONTRACTS-2.md` 5.1, the projects folder | A test install writes `projects_folder` under its root (4.1 rule 7) |
| `CONTRACTS-6.md` 13 | `existing_branch` stays card E49's; the move uses the command of 7.5 step 2 (7.8 step 9) |
| `CONTRACTS-7.md` 2.4 | The rows of 3.3 |
| `ARCHITECTURE.md` 4.4 | No fallback root for a machine the app adds (D4). A Linux host's main clone has another path: the memory of a project does not travel; the memory folder of a workspace does (8.3) |
| `ARCHITECTURE.md` 12 | "Part 8, first" is built without "capability routing" |
| `ARCHITECTURE.md` 22.10 | The bytes go through the app, not engine to engine (D6); the state is `MOVED` |
| `deploy/deploy-host.sh` | Its SSH path calls `bastion machine install` (5.4) |
| `scripts/build-linux.sh` | Takes `arm64`, `x86_64` or `all`, sets `BASTION_BUILD` (E804) |
| Owner notes p8-1, item 3 | "The target engine pulls the package over the tailnet, never through the laptop" is replaced by D6; the lead tells the owner (17.1, item 2) |

## 14. Decisions

### 14.1 The lead's (C8), as followed

| # | Decision | Where |
|---|---|---|
| D1 | SSH for setup only; the protocol on the tailnet WebSocket; a machine off the owner's tailnet is refused | 4.1, 4.4 |
| D2 | The install logic in `bastion` (Rust), one JSON line per step, `ssh` and `scp` with argument lists and `BatchMode=yes`, one fixed script; `deploy-host.sh` calls the tool | 4, 5.4 |
| D3 | The probe changes nothing and reports the listed facts, each with its text and command | 4.4 |
| D4 | Root `/opt/bastion` with `sudo -n` or the command; no fallback root; the programs by OS and arch; LaunchAgents and systemd user units with linger; the token as the credential; logins are the vendor's | 5 |
| D5 | The macOS-only pieces and the Linux rules; the Lima VM on the 14 | 6 |
| D6 | Prepare, begin, read and write through the app, finish, cancel; intents; no shared folder unless checked; a size limit. "At a turn boundary": a running turn is interrupted, as an archive does, and its end is the boundary (7.3 step 1) | 7 |
| D7 | Back to a `MOVED` host: a checkpoint of the old copy first | 7.11 |
| D8 | Rows, refs, journals, agent session files; usage stays; organization and accounts | 8 |
| D9 | The experiment: card E800, done and passed (8.3) | 8.3 |
| D10 | Take offline, Send back, the menu, the sheet, one move at a time | 9 |
| D11 | The drill | 16.2 |
| D12 | Additions to protocol 2, `0006_part8.sql`, limits with tests | 3.3, 10, 12 |

### 14.2 The writer's

| # | Decision | Why |
|---|---|---|
| W1 | A new state `MOVING` for both sides of a move, not `ARCHIVING` | An archive resend and a move resend do other things; `MOVED` alone is final |
| W2 | Queued prompts refuse a move (8.6) | No draft store in the engine |
| W3 | Packs in an own small format, not `tar` | No new dependency; one reader with the path rule, the same on macOS and Linux |
| W4 | `rows.json` and the journal travel; `chat_turn` and `chat_prompt` are made again by the open of a start | One tested function makes them; fewer tables to carry |
| W5 | The allowances of project config, the tool states of a workspace and the usage rows do not travel | An allowance is trust in bytes the owner saw on one host; a package must not carry trust |
| W6 | The tool renders the service templates; the script only installs files | One source for the plist and the units; `e803a_plist_matches_deploy_script` |
| W7 | An install on a root under `/tmp` keeps its plists in `<root>/state/services/` | D11: loaded from `/tmp`, nothing at the next login; the test engine of `/opt/bastion-test` keeps its place |
| W8 | `KillMode=process` on Linux | The shells must live through an engine restart, as with `AbandonProcessGroup` |
| W9 | `move_out_prepare` answers the manifest again for a prepared move | An app that lost the answer goes on |
| W10 | A target that knows a `move_id` answers where the move stands (`MoveState`) before any check | Go on and Cancel follow the target's truth, never the app's guess (check round 1, finding 3) |
| W11 | `--update` for a host that runs Bastion: fewer required checks | `deploy-host.sh` and the app's update must not fail on a check that matters only for a new machine |

## 15. The cards

### 15.1 The shared change S8 (lead), before every card

One pull request to `main`:

- `proto/bastion/v1/bastion.proto` (the draft of this card) and `bastion.pb.swift` made again; the existing test `BastionKit/Tests/BastionKitTests/A712CompatTests.swift` gets the cases of the new enum values (a change of a test that exists, listed in the pull request, as part 7's S1 did).
- `0006_part8.sql` at the end of `MIGRATIONS`, `SCHEMA_VERSION` 7 and the store tests that pin 6; in `engine/store/src/workspaces.rs` the four columns read and written (`WORKSPACE_COLUMNS`, `workspace_of`, `insert_workspace`, `update_workspace`), in place of the stub of the drafts.
- The limits in `limits.rs` and `Limits.swift`.
- In `version.rs` and `conn.rs` the rows of 3.3 and the rewrite pass for snapshots, `host` events and command results; the same in the `session:` path for `CheckpointEvent`. In `conn.rs` the feature `move`.
- In `engine.rs`: the eight arms (the stubs of `body_name` exist), `is_stored` and `beside` of 3.1, the guard of 3.2 with `is_approver` read by `spawn_blocking`, the texts of 7.12 in `not_archived`, the start dispatch of the intents `move_out` and `move_in` (7.10), and the methods `add_context`, `projects_folder`, `checked_projects_folder`, `organization_or_first` and `logged_in_env` made `pub(crate)` (E808a and E809a need them for the lacks and for step 3).
- In `checkpoint.rs` the two lines of 7.3 step 3. In `archive.rs` the helpers `archivable`, `lost_of`, `worktree_folder`, `keep_index`, `crash_point`, `own_git_folder` and `drop_worktree` become `pub(crate)`. In `chats.rs` and `chats/start.rs`: `pub(crate) async fn load_one_chat(&self, row: ChatRow) -> Result<(), EngineError>`, which runs the private `load`, sets `parent_chat_id` as `load_chats` does, then `add_chat`; and the skip of 7.11 step 1 in `load_chats`. `notes.rs` has its two kinds (in the drafts).
- `BastionKit/Connection/MoveCommands.swift` in full (builders, as `DeviceCommands.swift`).
- **Changes of tests and code that exist**, listed in the pull request: `engine/work/tests/common/archive_world.rs` (`even_if_changed: false` in `delete_body`), `BastionKit/Tests/BastionKitTests/A712CompatTests.swift` (above), and the stubs of the drafts that S8 replaces or keeps: `engine/store/src/workspaces.rs` (`workspace_of`), `engine/agent/src/notes.rs` (the two kinds), `engine/work/src/engine.rs` (`body_name`), `engine/cli/src/bin/bastion.rs` (`even_if_changed: false`). With them `cargo check --workspace --all-targets` passes.
- The skeleton files of 15.2 with `not_built` bodies; `deploy/machine.sh` with the text of 4.3; the clap entries of `bastion machine` in `bin/bastion.rs`; the failing acceptance tests of every card but E802, E804, I801 and I802 (which write their own); `tasks/xfail.txt`.
- The tests `s8_guard_cli_and_keyed`, `s8_guard_fails_closed`, `s8_v1_gets_no_move`, `s8_v1_moving_is_archiving`, `s8_welcome_has_move`, `s8_move_kinds_keep_flags` pass when S8 merges.

Merged alone, then deployed before an app of part 8 runs.

### 15.2 The cards

No two open cards change one file. `BastionKit/` is `apple/BastionKit/Sources/BastionKit/`, `BastionMacUI/` is `apple/MacApp/Sources/BastionMacUI/`.

| ID | Card | Writer | Needs | May change | Acceptance tests |
|---|---|---|---|---|---|
| E800 | The experiment of D9 | lead | — | (done, merged) | the record of 8.3 |
| E801a | The SSH runner: the name rule, the ssh and scp lines, the assignments and their quoting, the root rule, the test options, the waits, the output cap | Opus | S8 | `engine/cli/src/machine_ssh.rs` | `e801a_ssh_line`, `e801a_ssh_name_at_limit`, `e801a_assignments_quoted`, `e801a_no_line_end_in_values`, `e801a_root_rule`, `e801a_test_options_rule`, `e801a_output_at_limit`, `e801a_probe_timeout` |
| E801b | `machine probe`: the lines of the script, the cleaning of values, the checks of 4.4 and `--update`, the tailnet rule, the JSON lines | Opus | E801a | `engine/cli/src/machine.rs` | `e801b_probe_lines_parse`, `e801b_values_cleaned`, `e801b_untrusted_values_checked`, `e801b_tailnet_other_user`, `e801b_tailnet_tagged`, `e801b_tailnet_peer_missing`, `e801b_homebrew_tailscale`, `e801b_disk_at_limit`, `e801b_git_at_limit`, `e801b_gh_required`, `e801b_update_checks`, `e801b_test_root_writable` |
| E802 | The script, run directly with `/bin/sh -s` and fake `launchctl`, `systemctl`, `loginctl`, `sudo`, `xcode-select` on the PATH (writes its own acceptance tests) | Opus | S8 | `deploy/machine.sh`, `engine/cli/tests/e802_machine_script.rs` | `e802_probe_changes_nothing`, `e802_probe_missing_writable`, `e802_git_shim_not_run`, `e802_root_without_sudo_fails_with_word`, `e802_test_root_settings`, `e802_install_macos_test_root`, `e802_install_linux_units`, `e802_service_json`, `e802_build_mismatch_fails`, `e802_turn_wait`, `e802_job_wait`, `e802_engine_wait`, `e802_remove_keeps_root` (the run under `dash` is I801 step 2) |
| E803a | `machine install` and `remove`: the programs and their `BUILD` files, the renderer and the two unit templates, the copy, the steps, the credential | Opus | E801b, E802 | `engine/cli/src/machine_install.rs`, `deploy/bastion-engine.service.template`, `deploy/bastion-keeper.service.template` | `e803a_plist_matches_deploy_script`, `e803a_units_render`, `e803a_home_rule`, `e803a_programs_for_os_arch`, `e803a_linux_build_file_checked`, `e803a_step_order` (fake ssh and scp that record), `e803a_credential_only_on_stdout`, `e803a_update_has_no_token`, `e803a_step_timeout` |
| E803b | `deploy-host.sh <ssh host>` calls `install --update`; its `--dry-run <host>` prints that command line | Sonnet | E803a | `deploy/deploy-host.sh` | `e803b_dry_run_prints_tool_line`; E13a passes unchanged |
| E804 | The Linux builds, arm64 and x86_64, with `BASTION_BUILD` and a `BUILD` file; the app bundle carries them. The lead installs the x86_64 target | lead | S8 | `rust-toolchain.toml`, `scripts/build-linux.sh`, `deploy/build-app.sh`, `apple/MacApp/project.yml` (the copy phase) | `e804_build_both` (run by the lead: two static ELF of the right arch with the commit's build) |
| E805 | The pack format: writer and reader (7.5) | Opus | S8 | `engine/work/src/move_pack.rs` | `e805_round_trip`, `e805_links_not_followed`, `e805_parent_link_refused`, `e805_dotdot_refused`, `e805_git_part_refused`, `e805_twice_refused`, `e805_truncated_refused`, `e805_entries_at_limit`, `e805_path_at_limit`, `e805_link_in_chats_refused`, `e805_escaping_link_refused`, `e805_link_at_context_refused`, `e805_name_collision_text`, `e805_modes_kept` |
| E807a | The chat files on the source: journals, the Claude transcript, side folder and `memory/`, the Codex file by its name, the session ID rules, their entries of `chats.pack` | lead | E805 | `engine/work/src/move_chats_out.rs` | `e807a_claude_transcript_names`, `e807a_claude_side_folder_and_memory`, `e807a_bad_session_id_not_carried`, `e807a_codex_file_by_name`, `e807a_no_link_carried`, `e807a_opencode_journal_only` |
| E806b | The package (7.3 step 4, 7.4): the bundle, the three packs, `rows.json`, `lost.json`, the hashes and sizes of the manifest, as one function that prepare calls | lead | E805, E807a | `engine/work/src/move_package.rs` | `e806b_bundle_revisions_only`, `e806b_package_hashes`, `e806b_whole_lost_list_travels`, `e806b_shared_only_when_checked`, `e806b_package_at_limit`, `e806b_rows_json_columns`, `e806b_lost_json_written` |
| E806a | The source: `preview_move`, `move_out_prepare` steps 1 to 3 and 5 (step 4 calls E806b), the disk check, back to `READY`, the store of `move` | lead | E806b | `engine/work/src/move_out.rs`, `engine/store/src/moves.rs` | `e806a_preview_stays_and_sizes`, `e806a_queued_prompt_refused`, `e806a_folder_project_refused`, `e806a_source_disk_refused`, `e806a_stops_chats_and_terminals`, `e806a_checkpoint_before_move`, `e806a_flagged_file_in_checkpoint`, `e806a_failure_back_to_ready`, `e806a_prepare_again_gives_manifest` |
| E806c | The source, the end: `move_read`, `move_out_finish`, `move_cancel` on the source, the start rules of `move_out` | Opus | E806a | `engine/work/src/move_out_end.rs` | `e806c_read_chunk_at_limit`, `e806c_read_unknown_file`, `e806c_cancel_back_to_ready`, `e806c_cancel_after_finish_refused`, `e806c_finish_moved_frees_ports`, `e806c_finish_keeps_lost_json`, `e806c_crash_before_package_goes_back`, `e806c_crash_when_prepared_stays` |
| E808a | The target: `move_in_begin` (a known move, the names, the lacks, the project and its organization, a stale move) | Opus | E806a | `engine/work/src/move_in.rs` | `e808a_bad_names_refused`, `e808a_each_lack`, `e808a_check_only_stores_nothing`, `e808a_known_move_gives_state`, `e808a_other_manifest_refused`, `e808a_manifest_at_limit`, `e808a_disk_at_limit`, `e808a_origin_normalized`, `e808a_matched_project_org_wins`, `e808a_branch_base_or_checked_out_refused`, `e808a_new_move_replaces_stale_open` |
| E808b | The target: `move_write`, `move_cancel` on the target | Opus | E808a | `engine/work/src/move_in_write.rs` | `e808b_write_wrong_offset_not_written`, `e808b_write_at_chunk_limit`, `e808b_write_past_size_refused`, `e808b_write_unknown_file`, `e808b_cancel_drops_files`, `e808b_cancel_after_step_5_refused`, `e808b_cancel_finished_refused` |
| E807b | The chat files on the target: journals and agent files under the target's own path, the rows rebuilt, each chat loaded in the running engine, the notices (8.1 to 8.5) | lead | E807a, E808a | `engine/work/src/move_chats_in.rs` | `e807b_transcript_under_own_path`, `e807b_codex_date_digits`, `e807b_opencode_new_session_notice`, `e807b_rows_rebuilt_same_last_seq`, `e807b_rows_at_limit`, `e807b_chat_joins_running_engine`, `e807b_send_back_replaces_transcript` |
| E809a | `move_in_finish` steps 1 to 5 (the lacks again, the hashes, unpack and `rows.json`, the project, the refs and the branch check, the row and its port), the start rules of `move_in` | lead | E808b | `engine/work/src/move_finish.rs` | `e809a_lacks_again_at_finish`, `e809a_disk_counts_what_is_left`, `e809a_damaged_file_sent_again`, `e809a_foreign_chat_id_refused`, `e809a_clone_when_missing` (fake `gh`), `e809a_no_origin_from_bundle`, `e809a_diverged_branch_refused`, `e809a_ancestor_branch_passes`, `e809a_row_from_step_5`, `e809a_crash_before_step_5_leaves_open` |
| E809b | `move_in_finish` steps 7 to 14 (it calls E807b at step 12; step 6 is E809c's) | lead | E809a, E807b | `engine/work/src/move_build.rs` | `e809b_first_move_ready_on_branch`, `e809b_work_back_uncommitted`, `e809b_shared_kept_aside`, `e809b_allowances_not_carried`, `e809b_crash_goes_on_at_start`, `e809b_full_two_engine_move` (two engines in one test, the test as the app) |
| E809c | The old copy (7.11), step 6 | lead | E809b | `engine/work/src/move_old_copy.rs` | `e809c_send_back_keeps_old_copy`, `e809c_old_copy_number_above_package`, `e809c_crash_between_old_copy_and_rows`, `e809c_send_back_port_taken`, `e809c_send_back_after_old_copy_removed` |
| E809d | `delete_workspace` of a `MOVED` copy (the change check, in the mode of an archive) and of a half-made target; the `delete` intent of both at a start | lead | E809b | `engine/work/src/archive.rs` (only `delete_now` and the `delete` arm of `intent_at_start`) | `e809d_delete_old_copy`, `e809d_old_copy_changed_refused`, `e809d_flagged_file_not_a_change`, `e809d_changed_with_confirmation`, `e809d_delete_half_made`, `e809d_delete_crash_goes_on` |
| E810 | `doctor`: the checks `service` (from `state/service.json`) and `moves`, `GIT_MIN_VERSION` | Sonnet | S8 | `engine/cli/src/doctor.rs` | `e810_service_from_file`, `e810_no_service_file_passes`, `e810_moves_counts_kept`, `e810_moves_fails_on_orphan`, `e810_git_at_limit` |
| A801 | `MachineLines`: the parser of the tool's lines (checks, steps, credential) | Sonnet | S8 | `BastionKit/Hosts/MachineLines.swift`, its test file | `a801_parsesChecks`, `a801_parsesSteps`, `a801_parsesCredential`, `a801_unknownLineIgnored` |
| A808 | `MachineTool`: runs the tool as a child process (`Process` lives in the Mac app: BastionKit builds for iOS), reads its lines, never logs the credential | Sonnet | A801 | `BastionMacUI/Hosts/MachineTool.swift`, its test file | `a808_runsWithArguments`, `a808_credentialNotLogged`, `a808_exitStatusFails` |
| A802 | "Add a machine": the sheet, the menu item, the record and token from the credential (5.5) | screens (Sonnet) | A808, E803a | `BastionMacUI/Hosts/AddMachineSheet.swift`, `BastionMacUI/Hosts/HostChipMenu.swift`, `BastionMacUI/Hosts/Pairing.swift` (`addMachine`) | `a802_checksShowCommands`, `a802_installOffUntilReady`, `a802_tokenBeforeRecord`, `a802_updateKeepsRecord`, `a802_loginHint` |
| A803 | `MoveRunner`: the path of 7.1, one chunk at a time, Go on by state, Cancel target first, the damaged file sent again, progress, one move at a time | Opus | S8 | `BastionKit/Review/MoveRunner.swift`, its test file | `a803_fullPath`, `a803_readsNextAfterWrite`, `a803_goesOnFromReceived`, `a803_goOnByState`, `a803_lacksStopBeforePrepare`, `a803_cancelTargetFirst`, `a803_cancelAfterTargetReadyFinishesSource`, `a803_sourceAloneOnlyWhenTargetNeverOpened`, `a803_damagedFileSentAgain`, `a803_oneMoveAtATime`, `a803_chunksNeverLogged`, `a803_finishOutOnlyAfterReady` |
| A804 | The move sheet and its controller, with the organization and project pickers (9) | screens (Sonnet) | A803 | `BastionMacUI/Review/MoveSheet.swift`, `BastionMacUI/Review/MoveController.swift` | `a804_sharedOffByDefault`, `a804_moveOffWithLack`, `a804_moveOffWithQueued`, `a804_showsStays`, `a804_picksOrganization`, `a804_picksProject`, `a804_cancelUntilFinish` |
| A805 | The menu items, the `MOVING` and `MOVED` rows, "Remove the old copy" with its second confirmation, "Remove the half-made copy" (9) | screens (Sonnet) | A804 | `BastionMacUI/Work/WorkspaceHeader.swift`, `BastionMacUI/Work/WorkspaceListView.swift`, `BastionMacUI/Review/OldCopyView.swift` | `a805_moveToListsMoveHosts`, `a805_takeOfflineTargetsLocal`, `a805_sendBackNamesSource`, `a805_movedRowReadOnly`, `a805_removeOldCopyTypesName`, `a805_changedOldCopyAsksTwice`, `a805_removeHalfMade` |
| A807 | The phone shows `MOVING` and `MOVED` | Sonnet | S8 | `BastionPhoneUI/WorkspacesScreen.swift` | `a807_movingAndMovedRows` |
| A806 | Wiring of part 8 in `AppModel`, the host lookup by host ID | lead | A802, A805 | `BastionMacUI/AppModel.swift` | `a806_takeOfflineTargetsLocal`, `a806_sendBackTargetsCameFrom` |
| I801 | The Linux VM on the 14 (6.2) | lead | E803a, E804, E810 | `tests/p8/linux-vm.sh` | `i801_vm_without_tailnet_is_refused`, `i801_vm_install`, `i801_vm_keeper_keeps_shell` |
| I802 | The drill (16.2) | lead | every card | `tests/p8/drill.sh` | `i802_drill` |

The order, one builder and one gate at a time: S8; E805, E801a, E802; E807a, E801b; E806b, E803a; E806a, E803b; E806c, E808a; E808b, E807b; E809a, E810, E804; E809b; E809c, E809d; A801, A803; A808, A804; A802, A805; A807; A806; I801; I802. A card that calls a function of a later card (E809b at step 6, a send back) meets its `not_built` body only in a path its own tests do not take: every send back test is E809c's. Each card adds its own unit tests with its prefix.

## 16. Done when

### 16.1 In the gate

Every acceptance test of 15.2 but `e804_`, `i801_` and `i802_`, on the 16 (and on the 14 for the lead's full gate). `e809b_full_two_engine_move` is the proof of 7.1 with two real engines in one process.

### 16.2 The drill (D11, card I802, the lead, with the owner's yes p8-2 a)

Never the owner's engines, stores, projects or projects folder. Ports from 48000. A scratch repository only, with no origin.

- **The 14:** from the 16, `bastion machine install charlot-ts --root /tmp/pw-p8 --port 48000 --label-suffix p8 --device-name "<the 16>"`: the root is made with no sudo (4.1 rule 7), its `state/settings.json` gets `"projects_folder": "/tmp/pw-p8/projects"`, the LaunchAgents load from `/tmp/pw-p8/state/services/`. The scratch repository is made in `/tmp/pw-p8/projects/scratch`.
- **The 16:** a throwaway Local root at the same path `/tmp/pw-p8`; the lead writes its `state/settings.json` with `"projects_folder": "/tmp/pw-p8/projects"` before its first start.

1. A workspace on the drill engine of the 14, a Claude chat (haiku, one short turn, the owner's own login), a changed file, a staged file, an untracked file, `.context/notes.md`.
2. Take offline to the 16: the sheet, the move, `READY` on the 16 on the same branch, the work back uncommitted, the chat's history there, the 14's copy `MOVED`.
3. On the 16: one more short turn (`--resume`: the same session continues), an edit.
4. Send back: the 14 keeps a `BEFORE_MOVE_IN` checkpoint of its old copy, then holds the newer work; one more turn there resumes the same session.
5. **Another host and another path together** (8.3): Take offline again, to a second throwaway Local root `/tmp/pw-p8b` on the 16 (its own `projects_folder` `/tmp/pw-p8b/projects`); one short turn resumes the same session; Send back.
6. `bastion machine remove charlot-ts --root /tmp/pw-p8 --port 48000 --label-suffix p8`; `/tmp/pw-p8` and `/tmp/pw-p8b` removed on both Macs; the drill's projects folders of `~/.claude*/projects/` named after `/private/tmp/pw-p8…` removed.

### 16.3 What needs the owner's hands

- The VM on his tailnet once: `sudo tailscale up` in the VM and his login in the browser (I801 step 3).
- The Claude turns of the drill (his own login, his word p8-2 b); their transcripts sit in his account folder until step 6.
- On a real new machine: the one `sudo` command of the root and of linger when `sudo -n` is not allowed; the first `ssh <name>` to accept its host key; Tailscale logged in as his own user; `gh` installed.

### 16.4 Not proven

1. A Codex session that moves to another host and resumes at another `cwd` (8.4: the notice of CONTRACTS-5.md 5.5 is the fallback), and a Claude transcript from a Mac resumed on Linux.
2. A Claude chat moved to **another host and another path together** (E800 tried each alone; drill step 5 tries both).
3. `git bundle create --stdin` with git 2.31 and thousands of checkpoint refs.
4. `tailscale status --peers=false`, and `tailscale status` and `whois` as a Linux user who is not the operator.
5. `launchctl bootstrap gui/<uid>` over SSH on a Mac that was never deployed to.
6. `KillMode=process` keeping the shells of the Keeper alive across a restart of the engine unit (I801 proves it).
7. The memory folder of Claude: per worktree path (E800 saw one made beside the transcript) or per main clone (ARCHITECTURE.md 4.4).

## 17. Questions for the lead

### 17.1 Answered by the lead (second version, 17 Nov)

1. **The Local root.** The same-path rule is dropped (the second run of E800, 8.3): Take offline uses the Local engine where it is today.
2. **Who carries the bytes.** D6 holds: the app carries them; the lead tells the owner.
3. **Queued prompts.** A move with a queued prompt is refused (8.6).
4. **A `MOVED` copy used again** when the target is lost: not in part 8.
5. **E49.** The move does not need it (7.8 step 9).

### 17.2 Open, after check round 1 (each with the safe default this version takes)

1. **A source stuck in `MOVING`** because its target opened the move and then is lost for good (a laptop stolen mid-move). **Default:** the app cancels the source alone only for a move the target never opened (7.9); else nothing from the app in part 8, so two live copies never exist. The lead clears such a case by hand.
2. **An old copy that changed after the move.** **Default:** "Remove the old copy" refuses, and the app offers a second typed confirmation that names the count (7.12, `even_if_changed`).
3. **A branch of the same name on the target.** **Default (round 2):** it is moved when its tip is an ancestor of the moved head (nothing lost); it refuses when it has other commits, is the base branch, or is checked out elsewhere; the owner then renames or removes it there (7.7, 7.8 step 4).
4. **Drill step 5** (a second Local root `/tmp/pw-p8b`) goes beyond D11's single Local root, to prove another host and another path together. **Default:** included.


## 18. Check round 1: what changed

The Opus check of the second version (`logs/C8-check.md`: 3 blockers, 19 majors, 18 minors). Every finding was fixed; none was left.

| # | Finding | What this version does |
|---|---|---|
| 1 | Names of the manifest unchecked (blocker) | 7.7 step 2: every ID, file name, hash, branch, name, origin and need is checked before anything; `move_read`/`move_write` refuse a file not in the manifest |
| 2 | No way out of a failure in finish steps 3 to 6 (blocker) | The workspace row comes at step 5, before the old copy and the branch; cancel works until step 5; the PROJECT lack covers a folder that exists for an origin too, and iCloud and 5.3b |
| 3 | Cancel after the target finished makes two copies; Go on stuck (blocker) | A finished move refuses cancel on both sides; the app cancels the target first; `move_in_begin` of a known move answers its `state` (`MoveState`), and Go on follows it (7.1) |
| 4 | A stale open move blocks the next one | 7.7 step 4 cancels it when it has not reached step 5 |
| 5 | `rows.json` trusted | 7.8 step 2 checks workspace IDs, the chat ID set, the needs, session IDs and foreign chats |
| 6 | Links in packs | No link in `chats.pack`; no escaping link and none at `.context` or a copy-list path in the others; Codex date parts are digits (8.4) |
| 7 | Port block of a `MOVED` row on send back | 7.8 step 5 sets `port_base` 0 when the block is taken |
| 8 | Two organizations | A matched project's organization wins; `organization_id` counts only for a clone or a new project (7.7) |
| 9 | Move checkpoints lose decision 35 | `checkpoint.rs` treats both kinds as `BEFORE_ARCHIVE` (S8); test `e806a_flagged_file_in_checkpoint` |
| 10 | Removing a changed old copy | 7.12: compare with the checkpoint and `lost.json`; a second confirmation (`even_if_changed`) |
| 11 | Start closes every move intent | S8 adds the dispatch (7.10) |
| 12 | Files no card owns | S8 takes the four columns, the `archive.rs` helpers, "load one chat", `checkpoint.rs`; `HostChipMenu.swift` to A802; the delete arm to E809c |
| 13 | Chats in memory during D7 | 7.11 step 1 (`forget_chats_of`, the skip in `load_chats`); step 12 loads each chat |
| 14 | `gh` optional | Required in 4.4 with its commands; the lack `TOOLS`; snap `gh` not supported |
| 15 | Bundle options on stdin need git 2.42 | Revisions only on stdin, `^<object>` lines for origin |
| 16 | `--build` of a Linux program on the Mac | A `BUILD` file beside the Linux programs (5.1, E804) |
| 17 | x86_64 target needs a download | E804 is a lead card with `rust-toolchain.toml` |
| 18 | `Process` in BastionKit breaks iOS | The parser in BastionKit (A801), the runner in the Mac app (A808) |
| 19 | The drill cannot run, and would write in the owner's projects folder | `root missing writable` passes with test options; test installs and the drill's Local roots get `projects_folder` under their root; `--port` in step 6 |
| 20 | `doctor` cannot know its services | `state/service.json` written by install; `moves` counts kept folders and fails only on orphans |
| 21 | Cards too big, wrong needs | E801, E803, E806, E807, E808, E809 split; the package needs E807a |
| 22 | No pickers, no "remove the half-made copy" | A804 pickers, A805 the remove |
| 23 | Guard fails open and blocks | `is_approver` (fails closed) by `spawn_blocking`; 11 reworded |
| 24 | S8 bigger than said | 3.3 and 15.1 name the rewrite passes, `notes.rs`, `A712CompatTests.swift`; no note in any chat |
| 25 | `deploy-host.sh` takes every probe check; dry run differs | `--update` (4.1 rule 9); its dry run prints the tool's line (E803b) |
| 26 | Linux table | A `curl` row and probe line; the projects folder rule is the same; Tailscale is only read |
| 27 | `--root` has no rule | 4.1 rule 8 |
| 28 | Reader gaps | Entry count, link size, a collision text, `unpacked/` made again |
| 29 | The package used a page of the lost list | `lost::entries` in full (7.4) |
| 30 | `git init` then fetch into the checked-out branch | `git clone --branch <base> <bundle>`, then `git remote remove origin` |
| 31 | `shared.pack` merged into a used folder | `kept-shared/` instead (7.8 step 11) |
| 32 | Disk checks narrow | The source checks before prepare; the target counts three times the package; the lacks run again at finish |
| 33 | A move could fast-forward another branch | Only the branch of the `MOVED` row, else the lack `BRANCH` |
| 34 | Machine text in what the app shows | Cleaned with the name rule (4.1 rule 5) |
| 35 | The git shim opens a dialog | `xcode-select -p` first (4.3) |
| 36 | `--disk-usage` is in 2.31 | The "at least" branch dropped |
| 37 | Five text mismatches | Proto comment of `project_id`; "SSH carrier: not built"; E802 writes its own tests; `PW_IN_ROOT` by the text of `--root`; D6's turn boundary said in 7.3 step 1 |
| 38 | E800's second run was on one Mac | 16.4 item 2 and drill step 5 |
| 39 | `move_read`/`move_write` held the connection | Both run beside (3.1) |
| 40 | Homebrew `tailscale` on the client | Added to the tool's list (4.1 rule 2) |

### Round 2

The check of the third version (no blocker; 6 majors, 3 minors). All fixed.

| # | Finding | What this version does |
|---|---|---|
| 12b | Private helpers the target cards need | S8 makes `add_context`, `projects_folder`, `checked_projects_folder`, `organization_or_first` and `logged_in_env` `pub(crate)`, and adds `load_one_chat` (load, `parent_chat_id`, `add_chat`) (15.1, 7.8 step 12, 8.1) |
| 21b | E806a and E809a still too big | E806 is now E806b (the package), E806a (preview and prepare), E806c (read, finish, cancel, start); E809 is E809a (steps 1 to 5), E809b (steps 7 to 14), E809c (the old copy), E809d (delete) |
| 41 | The check-only call with a head is always refused | 7.7 step 2: a head's missing fields must be empty or 0 and are not checked |
| 42 | Send back refused after "Remove the old copy" | 7.7 `BRANCH` refuses only the base branch or a branch checked out elsewhere; 7.8 step 4 moves any branch whose tip is an ancestor of the head; test `e809c_send_back_after_old_copy_removed` |
| 43 | An E809a test reaches E809b's `not_built` | Every send back test is in E809c, the card of step 6 |
| 44 | `cargo check --all-targets` fails | `even_if_changed: false` in `engine/work/tests/common/archive_world.rs`; S8 lists every changed test and stub file (15.1) |
| 45 | The lacks again at finish | Only before step 5; `DISK` asks for 2 × the package; `WORKSPACE` and `BRANCH` leave out the move's own row and branch (7.8 step 1) |
| 46 | The old-copy comparison in the wrong mode | `checkpoint::worktree_tree_all`, as the checkpoint was made (7.12); test `e809d_flagged_file_not_a_change` |
| 47 | The account rule narrower than the engine's | `check_name` of `update_organization`, not `.` or `..` (7.7 step 2) |

**The drafts.** `cargo check --workspace --all-targets` passes with them (run once, foreground, after round 2). It needs five changes of code that exists, which S8 replaces or keeps: the four fields of `Workspace` set empty in `store/src/workspaces.rs` (`workspace_of`), the two kinds in `agent/src/notes.rs`, the eight names in `body_name` of `work/src/engine.rs`, and `even_if_changed: false` in `cli/src/bin/bastion.rs` and in the test helper `work/tests/common/archive_world.rs`.

## 19. A server Mac that comes back by itself (part 19, cards E1903 and A1903)

Added on 25 Nov 2026 for docs/TODO.md 79 and the row "Keep this Mac awake" of section 2. The phone talks to the engine of one Mac. When that Mac is sick, or waits at the login window after a restart, everything is down and nothing said why. Each engine now reads the health of its own machine, holds it awake while work runs, and can restart it.

### 19.1 The commands

Protocol 2 only (a connection of version 1 gets `INVALID_ARGUMENT` "This command needs protocol 2."). `Command` arms 190 to 194 and `CommandResult` arms 125 to 129 are part 19's; 194 and 127 to 129 are free.

| Command | Result | Stored | Beside | Refused when |
|---|---|---|---|---|
| `read_machine_health {}` | `machine_health` | no | yes | never: what cannot be read is left out or says so |
| `set_keep_awake { keep_awake }` | `machine_health` | no | yes | the device `cli`: "Use the app."; a value of no meaning: `INVALID_ARGUMENT` |
| `restart_machine { now }` | `machine_restart` | no | yes | the device `cli`: "Use the app."; the Mac would not come back by itself (19.5): `FAILED_PRECONDITION`, the reason then the fix |
| `cancel_restart {}` | `machine_restart` | no | yes | the device `cli`: "Use the app." |

A phone may send all four: it is how the owner restarts a Mac from far away. An agent on the host speaks as `cli`, so it can read the health but never restart the Mac or change how it sleeps.

### 19.2 The health (`MachineHealth`)

The engine reads, with no password: `sysctl -n kern.boottime kern.memorystatus_level kern.memorystatus_vm_pressure_level` (Linux: `/proc/stat` and `/proc/meminfo`), `statvfs` of its root, and `ps -A -o pid=,pgid=,tpgid=,uid=,time=,etime=,comm=`.

- `boot_ms`: when the machine started. The app shows "Up 130 days".
- `disk_free_bytes`, `disk_total_bytes`: the disk of the root.
- `memory_free_percent`: as `memory_pressure` says it.
- `lines`: what is wrong, problems first, each a `HealthLine` with its text and its fix:
  - `hot_process`, a problem: a process of the system (a user ID below `SYSTEM_UID_BELOW`, or a program under `/System/`, `/usr/libexec/`, `/usr/sbin/`, `/sbin/`; never the kernel) that used at least `HOT_PROCESS_CPU_PERCENT` of one CPU for `HOT_PROCESS_FOR`. "fseventsd has used all of one CPU for 3 hours." Fix: "Restart this Mac."
  - `disk`: a problem under `MACHINE_DISK_MIN_BYTES`, a warning under `DISK_LOW_BYTES`.
  - `memory`: macOS's own pressure level, 2 a warning, 4 a problem.
  - `agent_start`: the newest start since the boot (the table `chat_start`) took `START_NEAR_LIMIT` or more: a warning, "Claude starts in 41 s on account b, near the 60 s limit." A start that failed at `AGENT_INIT_WAIT`: a problem. With a hot process the fix names it.
- `accounts`: the newest start of each account of each agent since the boot, from the newest `HEALTH_STARTS_READ` starts. A start before the boot says nothing of the Mac now.

**The hot rule.** The engine samples `ps` every `HOT_SAMPLE_EVERY`, and once at the first `read_machine_health`. It keeps only the last sample and the start of each hot run. Between two samples a process's share is its CPU time used over the time between them. A run starts at the first of a row of samples at the share or above, and ends at the first sample under it. A process seen for the first time counts its whole life: hot since its start when its CPU time over its age is at the share, and its age is `HOT_PROCESS_FOR` or more. A process ID given again is a younger process: its run starts again.

### 19.3 Come back after a cut (`come_back`, macOS only)

Four rows, in this order, each with `state`, a `title`, a `value`, why in one line, the cost in plain words, where to change it, the page of System Settings that the app on that Mac opens, and `good` (the setting does not stop the Mac from coming back):

| `id` | Read with | On | Off |
|---|---|---|---|
| `auto_login` | `defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser` (a name: on; "does not exist": off) | good | After a restart, nothing of Bastion runs until someone types the password. Its cost: a person in front of the Mac gets in without the password; it needs FileVault off |
| `filevault` | `fdesetup status` | not good: the Mac asks for its password before anything starts | good; its cost: a stolen Mac's files are less protected |
| `power_restart` | `autorestart` of `pmset -g` | good | Absent on a MacBook: `NOT_OFFERED`, "Not offered on a MacBook", "The battery covers a short cut." |
| `sleep` | `sleep` and `SleepDisabled` of `pmset -g`, and "Keep awake" (19.4) | held by Bastion, or macOS never sleeps | sleeps after N minutes |

A value that cannot be read is `UNKNOWN`, with why in `value`.

### 19.4 Keep this Mac awake

A setting of each engine: `OFF`, `WHILE_WORK_RUNS` (the default) or `ALWAYS`, kept in `<root>/state/machine.json` as `{"keep_awake": "off" | "while_work_runs" | "always"}`, written whole by `set_keep_awake`, read at the start. No file, or a value it does not know: the default, and the log says why.

Every `KEEP_AWAKE_CHECK_EVERY`, and at once after `set_keep_awake`, the engine holds the Mac awake when the setting asks for it: `/usr/bin/caffeinate -i -w <engine pid>`, stopped when not. `-i` stops idle sleep only, so the screen still turns off and locks; `-w` ends it with the engine. Never `-d`. Work runs while a chat runs a turn, or a terminal of the engine runs a command in the foreground (the foreground group of its shell is not the shell's own). Habits do not exist yet. `awake_held` says whether `caffeinate` runs now. Linux: no hold.

**Checked terminal activity (E4229).** On protocol 2, `TerminalInfo` has `optional bool foreground_command = 13`. At each existing `KEEP_AWAKE_CHECK_EVERY` tick on macOS and Linux, independently of the sleep setting, the engine checks the shell's process identity and foreground group. For a registered, running shell with a matching nonzero start time and known groups, true means that the foreground group differed from the shell's own, false that they matched. An absent value means unknown, including starting and exited terminals. Short commands can fall between checks. This is a sample, never a proof of inactivity or authority for an action.

Keep this value only in memory. A change of sampled state gives a full `terminal_upserted` as in CONTRACTS.md §6.4. The list and snapshot use the same value. Version 1 omits the field everywhere. No process IDs, arguments or output are added. Discard old readings on connection loss, stream gaps, a terminal restart or exit. A partial set of samples cannot establish the exact count for a workspace or machine.

### 19.5 Restart this Mac

`restart_machine` first reads the automatic login and FileVault again. It refuses when the Mac would not come back by itself, with the reason and then the fix: FileVault on ("after a restart this Mac asks for its password before anything starts"), the automatic login off ("Bastion would wait at the login window until someone types the password"; fix: "Turn on System Settings → Users & Groups → Automatically log in as, then restart."), a login that cannot be read, or a machine that is not a Mac. `restart_refused` and `restart_fix` of the health say the same before the owner asks.

Then the restart is `WAITING`. When idle (`now` false) it waits for the turns that run, as `deploy/deploy-host.sh` does: it looks every `MACHINE_TURN_STEP` and goes on after `MACHINE_TURN_WAIT` even if one still runs. "Now" does not wait; the turns stop with the Mac. `cancel_restart` stops a restart that waits. A second `restart_machine` while one waits or was sent answers that one (with `now`, a waiting one goes now).

The ask is an Apple event to loginwindow, run as the owner with no password: `/usr/bin/osascript -e 'tell application "loginwindow" to «event aevtrest»'` (kAERestart). loginwindow asks each app to quit, then restarts. Checked on 25 Nov 2026 with an event of no meaning, from a launchd job of the owner: loginwindow answered "not handled" (-1708), not "not authorized" (-1743), and macOS asked nothing. `System Events` needs the owner's consent first ("wants to control System Events"), and `shutdown -r` needs an administrator. The state is then `SENT`. An app with a document that is not saved can stop the restart: an engine still running `RESTART_STALL` after the ask sets `FAILED` with "This Mac did not restart. An app may have stopped it…". The restart itself was not run on a real Mac; the tests use a runner of their own.

### 19.6 In the apps

- **Mac, Settings → Machines** (card A1903): each Mac's row shows "Up 130 days", its health lines with their fixes, its come-back rows (for the Mac the app runs on, a button opens the page of System Settings; for another Mac, where to change it), Keep awake, and "Restart this Mac" with "When idle" or "Now". A refused restart shows the reason and the fix in place of the button.
- **iPhone, the Machines sheet** (card A3101): each connected Mac shows its uptime, its health line and "Restart this Mac".
- **The restart, on both:** "Restarting charlot", then the time since it went away; when its engine answers again, one list of checks: the engine runs, the agents' accounts (their newest start since the restart), the agent's start time, the health line. Then "charlot is back, all good", or what is not. After `RESTART_BACK_WAIT` with no answer: "charlot has not come back", with the likely reason (the login window, or a power cut on a Mac with no start after a power failure).

### 19.7 Limits

Rust in `engine/core/src/limits.rs`; the client's in `Limits.swift`.

| Name | Value | What |
|---|---|---|
| `HOT_PROCESS_CPU_PERCENT` | 90 | A process of the system at this share of one CPU or more is hot |
| `HOT_PROCESS_FOR` | 1 hour | A hot run this long is a problem |
| `HOT_SAMPLE_EVERY` | 3 minutes | Between two samples of `ps` |
| `SYSTEM_UID_BELOW` | 500 | A user ID below it is the system's |
| `START_NEAR_LIMIT` | 30 seconds | A start this long is a warning |
| `HEALTH_STARTS_READ` | 50 | The newest starts that the health reads |
| `MACHINE_READ_TIMEOUT` | 10 seconds | One run of `sysctl`, `ps`, `pmset`, `fdesetup`, `defaults` or `osascript`; for part 21, `plutil`, `launchctl` or `mdfind` |
| `KEEP_AWAKE_CHECK_EVERY` | 30 seconds | Between two looks at the work for Keep awake |
| `RESTART_STALL` | 5 minutes | An engine still running this long after the ask: the restart did not happen |
| `RESTART_BACK_WAIT` | 10 minutes | Client only: a Mac with no answer this long after it left has not come back |
| `RESTART_SEND_TIMEOUT` | 60 seconds | The run of `osascript` that asks loginwindow to restart |
| `HOT_IN_WEEKS_FROM` | 14 days | A hot run this long is said in weeks ("18 weeks") |
| `HOT_IN_DAYS_FROM` | 2 days | A hot run this long is said in days |
| `HOT_IN_HOURS_FROM` | 2 hours | A hot run this long is said in hours; below it, "over an hour" |

Reused: `MACHINE_TURN_WAIT` and `MACHINE_TURN_STEP` (client too: the app says the wait, and looks again at a restart that waits or was asked of macOS), `AGENT_INIT_WAIT`, `DISK_LOW_BYTES`, `MACHINE_DISK_MIN_BYTES`.

**Not built in part 19:** the full onboarding screen of docs/TODO.md 79.8, the backup step, a restart of `fseventsd` alone (it needs root), spare Macs (section 80), and a login check of each Claude account (the engine has no read of a Claude login that needs no model request; the accounts' newest starts stand for it).

## 20. The speed of the tailnet (part 20, card E2001 and A2001)

Added on 27 Nov 2026 at the owner's ask: in Settings, every device of the tailnet, and the speed between the server Mac and each one, both ways. The test always runs from the host: the phone to the host, this MacBook to the host, the Mac mini to the host.

### 20.1 The commands

Protocol 2 only. `Command` arms 200 to 204 and `CommandResult` arms 130 to 134 are part 20's; 202 to 204 and 132 to 134 are free. The connection layer answers both (`Answerer::Connection`), beside the later commands of the connection: only it knows which device is connected from which address.

| Command | Result | Refused when |
|---|---|---|
| `read_tailnet {}` | `tailnet` | the engine does not listen on the tailnet (the role `local`): `FAILED_PRECONDITION` "This engine does not listen on the tailnet." |
| `test_link { address }` | `link_test` | the device `cli`: `FAILED_PRECONDITION` "Use the app." (a test sends up to hundreds of MB to a phone); an address outside the tailnet: `INVALID_ARGUMENT`; no peer has it: `NOT_FOUND` |

The engine runs the `tailscale` program that it found at its start (`TailscaleIdentity::load`): `tailscale status --json` for both, and `tailscale ping --c SPEED_PINGS --timeout 2s <address>` for a test, up to `SPEED_PING_TIMEOUT`.

### 20.2 The list and a test

`tailnet` lists every peer of `tailscale status`, online first, then by name. A peer's name is the first label of its DNS name ("iphone181"; an iPhone says "localhost" as its host name). An expired key is offline. Its path is `DIRECT` when it has a `CurAddr`, `RELAY` when it is active through a relay (`PeerRelay` gives "peer relay", else the region of `Relay`), else not known: Tailscale finds the path only when something is sent. `apps` are the names of the devices (as `devices.json` has them) connected over the tailnet from one of its addresses; `testable` when one of them asked for probes (20.3). `last` is the last test of the device since the engine started, kept in memory only.

`test_link` takes one test at a time on a host: a second waits for the first. Offline: no ping, the note "The device is offline.". Else the ping: the path of the last pong (the first ones go through a relay while Tailscale looks for a direct path), and the shortest time on that path. Then, when an app of that device is connected and asked for probes (the newest connection if several), the speed:

1. `SPEED_RTT_PROBES` empty probes one after the other; the shortest round trip is `app_rtt_ms`.
2. Download: bursts of `SPEED_CHUNK_BYTES` probes sent back to back, the first burst one chunk, each next 4 times larger, until one takes `SPEED_BURST_MIN` or is `SPEED_BURST_MAX_BYTES`. The speed is that burst's bits over its time less one round trip. So the data of a test grows with the speed: about 21 MiB each way at 100 Mbit/s, about 85 MiB at 500 Mbit/s, about 341 MiB at 1 Gbit/s. At most `SPEED_WINDOW_CHUNKS` probes of a burst are out at once: every half window, the probe one window back must have come back before the next is sent, so neither the host's queue nor the app's ever holds a whole burst.
3. Upload: the same with empty probes that each ask for a chunk back.

Each of the three steps that does not end in `SPEED_WAY_TIMEOUT` ends the test with what it measured so far, and a note. An app that did not ask for probes gets none: the note says to update it. With no app, the ping only and no note: the list says why. A connection that closes during a test ends it with "The app's connection closed during the test.".

### 20.3 The probes

`Hello.echoes` (field 9): the client answers each `speed_probe` (`HostMessage` arm 24) at once with a `speed_echo` (`ClientMessage` arm 14) of the same `id`, whose `fill` holds `answer_bytes` zero bytes, never more than `SPEED_CHUNK_BYTES`. An older app closes its connection on a frame that it does not know, so the host sends probes only to a connection over the tailnet whose `hello` set `echoes`, on protocol 2. The host waits for the echo of the last probe of each burst only: the echoes of one connection come in order. An echo from another connection, or for a probe that nobody waits for, is dropped. The Rust client (`bastion`, the moves) does not set `echoes`.

### 20.4 In the apps

The order of the tests (`TailnetSpeed`: one at a time, "Test all" asks every online device in the list's order, "Stop" drops the tests that wait, the list is read again when a run ends) and the words of the numbers (`TailnetWords`) are BastionKit's, shared by both apps.

- **Mac, Settings → Network**, after Files and logs. For each server Mac (each host but this Mac's Local engine): "From charlot", how many devices are online, and "Test all" (or "Stop"). One line for each device: its glyph by its system, its name, Bastion "Open" (green dot) or "Closed" (hollow) or "Offline", the path ("Direct" with a green dot, "Relay · par" with an amber one), the ping, the download (from the server to the device), the upload, and "Test". The system, the apps and the time of the last test are under the pointer, not on the row. Only a problem gets a line under the row: a note of the test in amber, a command that failed in red.
- **iPhone, the Network sheet**, from "Network speed" at the bottom of the Machines sheet. For each connected Mac: "From charlot" with "Test all" (or "Stop"); each device in two lines, its name, then Bastion open or closed, the path and the ping; the download and the upload one over the other at the right. A tap on a device tests it.

The list is read when the page or the sheet shows, when a host connects again while it shows, and after the last test of a run. Both apps answer probes (20.3).

### 20.5 Limits

Rust in `engine/core/src/limits.rs`; the client's in `Limits.swift`.

| Name | Value | What |
|---|---|---|
| `SPEED_CHUNK_BYTES` | 256 KiB | The most zero bytes of one probe or echo (client too) |
| `SPEED_BURST_MIN` | 1 second | A burst this long gives the speed of its way |
| `SPEED_BURST_MAX_BYTES` | 512 MiB | The largest burst of one way: matters only above about 2 Gbit/s |
| `SPEED_WINDOW_CHUNKS` | 64 | The most probes of a burst out at once (16 MiB) |
| `SPEED_WAY_TIMEOUT` | 20 seconds | The round trip, the download or the upload of one test |
| `SPEED_RTT_PROBES` | 3 | Empty probes for the app's round trip |
| `SPEED_PINGS` | 5 | `tailscale ping --c` |
| `SPEED_PING_TIMEOUT` | 15 seconds | The whole run of `tailscale ping` |

**Not built in part 20:** a test between two devices that are not the host, the speed of a device with no Bastion app open (nothing there answers), and results kept across a restart of the engine.

## 21. What Bastion can reach (part 21, card E2101 and A2101)

Added on 27 Nov 2026 at the owner's ask: show, plainly, what Bastion may do on a Mac: the permissions macOS gave it, what starts by itself, and the folders it uses. Read from the machine each time, never typed into the app.

### 21.1 The command

Protocol 2 only. `Command` arm 210 and `CommandResult` arm 135 are part 21's; 211 to 214 and 136 to 139 are free. The engine answers it (`machine/access.rs`), beside the later commands. Refused from the device `cli` ("Use the app."): the list names the owner's folders.

| Command | Result |
|---|---|
| `read_access {}` | `access { os, user, groups }` |

It never fails for what it cannot read: a part that cannot be read is left out, or says so, and the cause goes to the engine's log. Nothing asks macOS for a permission, so no read shows a prompt. Programs run through the `MachineRunner` of part 19, each up to `MACHINE_READ_TIMEOUT`: `plutil -convert json` for each job, `launchctl list` once, and `mdfind` for each app that Automation names.

### 21.2 The groups, in this order

1. **`permissions`, "macOS permissions"** (macOS only). Full Disk Access first: allowed when the engine can open the user's TCC.db (`~/Library/Application Support/com.apple.TCC/TCC.db`), not allowed on `PermissionDenied`, not known when the file is missing. With Full Disk Access, every row of the user's and the system's TCC.db (`/Library/Application Support/com.apple.TCC/TCC.db`) whose client is the engine's binary (`current_exe`, as started and without its links) or the Mac app (`com.marclamy.bastion.mac`), the engine's before the app's, in the order of the table `SERVICES` (a service not in it last, by the name macOS gives it). `auth_value` 2 is "Allowed", 3 "Limited", 0 "Not allowed", 1 "Not decided". Automation names the app it controls, by its name from Spotlight, else its bundle ID. `changed_ms` is `last_modified`. Without Full Disk Access the note says that macOS keeps the rest of the list from Bastion. Every chat and terminal is a child of the engine, so it has the engine's permissions.
2. **`jobs`, "Starts by itself"** (macOS only; left out when there is none): each `~/Library/LaunchAgents/com.marclamy.bastion.*.plist`, by label: what it runs (`ProgramArguments`, else `Program`), when (`RunAtLoad`: at login; `KeepAlive` true or a dictionary: again if it stops), and "Running" (a PID in `launchctl list`), "Not running" (listed with no PID) or "Not loaded".
3. **`folders`, "Folders"**: the note says the account the engine runs as, and that it opens any file that account can (within the macOS permissions on a Mac). Bastion's folder (the root), the projects folder when it exists, each project's main folder by name, and the config folder of each agent account that exists (`<home>/.claude`, `<home>/.claude-<x>` for an account `<x>` of an organization, the same for Codex).

`settings_url` of a group is the page of System Settings that changes it: Privacy & Security for `permissions`, Login Items & Extensions for `jobs`.

### 21.3 In the Mac app

Settings → Files and logs ends with "Access": "What Bastion can reach" and **Show…**, for the host the page shows. The sheet "What Bastion can reach on <host>" reads the list when it opens and on Refresh (the list shown stays until the answer; only the newest answer is shown), and keeps it nowhere. Each group: its title, its note, then its rows: the title, the sentence, the path; at the right the state with a green dot (on) or a hollow one, and "Since <day>" for a permission. "Open System Settings" and "Show in Finder" act on this Mac, so they show only for this Mac's Local engine; "Copy path" always. An engine older than part 21: "Update Bastion on <host> to see this.". The window's search finds the row by "permissions", "full disk", "folders" and the like.

**Not built in part 21:** the iPhone, the Keychain items and notifications of the apps (not in TCC.db), the network ports the engine listens on, systemd units on Linux, and changing a permission from Bastion.
