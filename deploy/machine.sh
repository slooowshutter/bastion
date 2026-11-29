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

# Part 24 (CONTRACTS-24.md 4.3): `bastion update` on the host itself. The
# programs of a release wait in $staged; the services stay as they are.
update() {
    mine || fail root_owner
    install_programs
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
    update) update ;;
    *) fail mode ;;
esac < /dev/null
say end ok
