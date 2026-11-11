#!/bin/bash
# Deploys the engine to a host and starts its LaunchAgent again (cards E13a
# and E13, ARCHITECTURE.md section 4.3, CONTRACTS.md sections 9.1 and 9.3).
#
#   deploy/deploy-host.sh [--dry-run] [--print-plist] [--test] (--local | <ssh host>)
#   deploy/deploy-host.sh [--dry-run] [--test] --remove (--local | <ssh host>)
#   deploy/deploy-host.sh [--test] --token <device name> (--local | <ssh host>)
#
#   --test         the test engine: its own label, root and port, beside the stable one
#   --remove       stops the job and removes its LaunchAgent file. The root stays
#   --token NAME   makes a device token on the host and prints "device <id>" and
#                  "token <token>": what a client needs to pair. Nothing is deployed
#
# The role `host` listens on the tailnet only, so Tailscale must be connected on
# the host. With no tailnet the engine does not start, and `doctor` says so.
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$script_dir/.." && pwd -P)"
template="$script_dir/launchagent.plist.template"

dry=0
print_plist=0
test_engine=0
remove=0
token_name=""
want_token_name=0
target_set=0
local_target=0
host=""

usage() {
    printf 'usage: deploy-host.sh [--dry-run] [--print-plist] [--test] [--remove | --token <device name>] (--local | <ssh host>)\n' >&2
}

for arg in "$@"; do
    if [ "$want_token_name" = 1 ]; then
        token_name="$arg"
        want_token_name=0
        continue
    fi
    case "$arg" in
        --dry-run) dry=1 ;;
        --remove) remove=1 ;;
        --token) want_token_name=1 ;;
        --print-plist) print_plist=1 ;;
        --test) test_engine=1 ;;
        --local)
            if [ "$target_set" = 1 ]; then usage; exit 2; fi
            target_set=1
            local_target=1
            ;;
        -*)
            usage
            exit 2
            ;;
        *)
            if [ "$target_set" = 1 ]; then usage; exit 2; fi
            target_set=1
            host="$arg"
            ;;
    esac
done

if [ "$target_set" != 1 ] || [ "$want_token_name" = 1 ]; then
    usage
    exit 2
fi

if [ "$test_engine" = 1 ]; then
    label="dev.pitwall.engine.test"
    port=7434
    suffix="-test"
else
    label="dev.pitwall.engine"
    port=7433
    suffix=""
fi

if [ "$local_target" = 1 ]; then
    root="$HOME/.pitwall$suffix"
    home="$HOME"
    uid="$(id -u)"
elif [ "$dry" = 1 ] || [ "$print_plist" = 1 ]; then
    root="/opt/pitwall$suffix"
    # Nothing may touch the host here: the name and the ID of this Mac stand in.
    home="/Users/$(id -un)"
    uid="$(id -u)"
else
    root="/opt/pitwall$suffix"
    # The home folder and the user ID of the host, asked from the host itself.
    home="$(ssh "$host" 'printf %s "$HOME"')"
    uid="$(ssh "$host" id -u)"
    case "$home$uid" in
        /*[0-9]) ;;
        *) printf 'deploy-host.sh: %s did not say its home folder and user ID\n' "$host" >&2; exit 1 ;;
    esac
fi

plist="$home/Library/LaunchAgents/$label.plist"

# One function runs or prints a command, so the dry run and the real run cannot
# differ.
run() {
    if [ "$dry" = 1 ]; then
        printf '+ %s\n' "$*"
    else
        "$@"
    fi
}

# The commands after the build run on the target, here or through SSH.
on_target() {
    if [ "$local_target" = 1 ]; then
        run "$@"
    else
        # The shell of the host splits the command again: each word is quoted
        # for it, so a device name with a space stays one word.
        run ssh "$host" "$(printf '%q ' "$@")"
    fi
}

render_plist() {
    sed -e "s|@LABEL@|$label|g" \
        -e "s|@ROOT@|$root|g" \
        -e "s|@PORT@|$port|g" \
        -e "s|@HOME@|$home|g" \
        "$template"
}

if [ "$print_plist" = 1 ]; then
    render_plist
    exit 0
fi

# A device token, made on the host: the token never leaves through a file.
if [ -n "$token_name" ]; then
    on_target "$root/bin/pitwall" --root "$root" token new "$token_name"
    exit 0
fi

# The job goes away. Its root, with the terminals and the devices, stays.
if [ "$remove" = 1 ]; then
    on_target launchctl bootout "gui/$uid/$label" || true
    on_target rm -f "$plist"
    exit 0
fi

# The fixed root of an SSH host is made by one `sudo` command of the person, not
# by this script. Stop with that command when the folder is missing.
if [ "$local_target" = 0 ] && [ "$dry" = 0 ]; then
    if ! ssh "$host" test -d "$root"; then
        printf 'deploy-host.sh: %s is missing on %s.\n' "$root" "$host" >&2
        printf "Run this one command there first: sudo mkdir -p %s && sudo chown \$USER %s\n" "$root" "$root" >&2
        exit 1
    fi
fi

# 1. Build the engine with the commit in its build string. A host takes only
# a client of its own build, so two different programs must never carry the
# same string: engine code that is not committed is refused.
if [ "$dry" = 0 ] && [ -n "$(git -C "$repo" status --porcelain -- engine proto)" ]; then
    printf 'deploy-host.sh: engine/ or proto/ has changes that are not committed. Commit first: the build string names the commit\n' >&2
    exit 1
fi
build_sha="$(git -C "$repo" rev-parse --short=12 HEAD)"
( cd "$repo/engine" && run env "PITWALL_BUILD=$build_sha" cargo build --release -p pitwall-cli )

# 2. The folders of the root.
on_target mkdir -p "$root/bin"
on_target mkdir -p "$root/state"
on_target chmod 0700 "$root/state"

# 3. The two programs as the new files.
if [ "$local_target" = 1 ]; then
    run cp "$repo/engine/target/release/pitwalld" "$root/bin/pitwalld.new"
    run cp "$repo/engine/target/release/pitwall" "$root/bin/pitwall.new"
else
    run scp "$repo/engine/target/release/pitwalld" "$host:$root/bin/pitwalld.new"
    run scp "$repo/engine/target/release/pitwall" "$host:$root/bin/pitwall.new"
fi

# 4. Sign each new file. The lead puts the real identity in later.
on_target codesign --force --sign - "$root/bin/pitwalld.new"
on_target codesign --force --sign - "$root/bin/pitwall.new"

# 5. Replace each fixed path by rename.
on_target mv -f "$root/bin/pitwalld.new" "$root/bin/pitwalld"
on_target mv -f "$root/bin/pitwall.new" "$root/bin/pitwall"

# 6. Write the LaunchAgent file on the target. A new account has no such folder.
on_target mkdir -p "$home/Library/LaunchAgents"
plist_tmp="$(mktemp)"
trap 'rm -f "$plist_tmp"' EXIT
render_plist > "$plist_tmp"
if [ "$local_target" = 1 ]; then
    run cp "$plist_tmp" "$plist"
else
    run scp "$plist_tmp" "$host:$plist"
fi

# 7. Stop the old job. It fails when the job is not loaded: that is fine.
on_target launchctl bootout "gui/$uid/$label" || true
# `bootout` returns while the engine still stops its terminals, and a
# `bootstrap` of a label that is still there fails with "Input/output error".
# Wait until launchd forgot the job: at most 40 seconds, more than the
# ExitTimeOut of the LaunchAgent file.
# shellcheck disable=SC2016
on_target /bin/sh -c 'i=0; while launchctl print "$1" > /dev/null 2>&1; do i=$((i+1)); [ "$i" -gt 400 ] && { echo "deploy-host.sh: the old job did not stop in 40 seconds" >&2; exit 1; }; sleep 0.1; done' sh "gui/$uid/$label"

# 8. Start the job again.
on_target launchctl bootstrap "gui/$uid" "$plist"

# 9. Check the engine. It needs a moment to open its socket (the role `host`
# asks Tailscale first): quiet tries for at most 15 seconds, then the real one.
# shellcheck disable=SC2016
on_target /bin/sh -c 'i=0; until "$1" --root "$2" doctor > /dev/null 2>&1 || [ "$i" -ge 150 ]; do i=$((i+1)); sleep 0.1; done; exec "$1" --root "$2" doctor' sh "$root/bin/pitwall" "$root"
