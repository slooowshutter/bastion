#!/bin/bash
# E13a: deploy the engine to a host and start its LaunchAgent again.
#
#   deploy/deploy-host.sh [--dry-run] [--print-plist] [--test] (--local | <ssh host>)
#
# See tasks/E13a.md, ARCHITECTURE.md 4.3, CONTRACTS.md 9.1 and 9.3.
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$script_dir/.." && pwd -P)"
template="$script_dir/launchagent.plist.template"

dry=0
print_plist=0
test_engine=0
target_set=0
local_target=0
host=""

usage() {
    printf 'usage: deploy-host.sh [--dry-run] [--print-plist] [--test] (--local | <ssh host>)\n' >&2
}

for arg in "$@"; do
    case "$arg" in
        --dry-run) dry=1 ;;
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

if [ "$target_set" != 1 ]; then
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
else
    root="/opt/pitwall$suffix"
    # The home folder and the user id of a remote Mac are not known here. The
    # owner's Macs use the same user name, so use the local name and id.
    home="/Users/$(id -un)"
fi
uid="$(id -u)"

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
        run ssh "$host" "$@"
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

# The fixed root of an SSH host is made by one `sudo` command of the person, not
# by this script. Stop with that command when the folder is missing.
if [ "$local_target" = 0 ] && [ "$dry" = 0 ]; then
    if ! ssh "$host" test -d "$root"; then
        printf 'deploy-host.sh: %s is missing on %s.\n' "$root" "$host" >&2
        printf "Run this one command there first: sudo mkdir -p %s && sudo chown \$USER %s\n" "$root" "$root" >&2
        exit 1
    fi
fi

# 1. Build the engine with the commit in its build string.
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

# 6. Write the LaunchAgent file on the target.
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

# 8. Start the job again.
on_target launchctl bootstrap "gui/$uid" "$plist"

# 9. Check the engine.
on_target "$root/bin/pitwall" --root "$root" doctor
