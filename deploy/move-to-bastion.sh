#!/bin/bash
# The one move of a machine from the old name of the project to Bastion
# (28 Nov 2026). Run it once per engine, BEFORE the first deploy of a Bastion
# build there. Then deploy as usual. Delete this file once every machine moved.
#
#   deploy/move-to-bastion.sh [--test] [--now] <ssh host>   a host engine: /opt/<old>[-test] -> /opt/bastion[-test]
#   deploy/move-to-bastion.sh --mac                         this Mac: the data of the app and its Local engine
#
# A host: waits for running chat turns (not with --now), backs the database up,
# stops the old Keeper and engine (EVERY terminal of that engine ends), removes
# their LaunchAgent files, moves the root (sudo), renames the files of the old
# name inside it, repairs the git worktrees and moves the Claude Code history of
# its folders, so that old chats still resume.
#
# --mac: quits the old app, stops its Local engine and Keeper, moves
# ~/Library/Application Support/<old> (and "<old> Backups") to Bastion, does the
# same renames, repairs and history moves, moves the settings of the app to the
# new bundle ID, deletes the old app (kept in "Bastion Backups") and the
# settings that old test runs left, and moves ~/<old>-build to ~/bastion-build.
# The tokens in the Keychain are moved by the new app at its first start.
#
# The old name is spelled in parts, so that a search for it finds only the
# files of the move.
set -euo pipefail

old=pit; old="${old}wall"      # the old word in lower case
Old=Pit; Old="${Old}wall"      # and as folders were named
old_prefix="dev.$old"

test_engine=0; now=0; mac=0; host=""
for arg in "$@"; do
    case "$arg" in
        --test) test_engine=1 ;;
        --now) now=1 ;;
        --mac) mac=1 ;;
        -*) echo "usage: move-to-bastion.sh [--test] [--now] (<ssh host> | --mac)" >&2; exit 2 ;;
        *) host="$arg" ;;
    esac
done
if [ "$mac" = "$([ -n "$host" ] && echo 1 || echo 0)" ]; then
    echo "usage: move-to-bastion.sh [--test] [--now] (<ssh host> | --mac)" >&2; exit 2
fi
script_dir="$(cd "$(dirname "$0")" && pwd -P)"
keeper_retry="$(sed -n 's/^pub const KEEPER_RETRY: Duration = Duration::from_secs(\([0-9][0-9]*\));.*/\1/p' "$script_dir/../engine/core/src/limits.rs")"
[ -n "$keeper_retry" ] || { echo "move-to-bastion.sh: KEEPER_RETRY was not found in engine/core/src/limits.rs" >&2; exit 1; }

# The steps, as one script that runs on the machine that is moved. Its
# arguments: old word, Old word, old prefix, old root, new root, engine
# label, Keeper label, Claude Code prefix of the old root, of the new root,
# whether to wait for turns, whether the root needs sudo, the Keeper retry.
# shellcheck disable=SC2016
steps='
set -euo pipefail
old="$1"; old_root="$4"; new_root="$5"; engine_label="$6"; keeper_label="$7"
claude_old="$8"; claude_new="$9"; wait_turns="${10}"; use_sudo="${11}"; keeper_retry="${12}"
uid="$(id -u)"
say() { printf "move-to-bastion: %s\n" "$*" >&2; }

if [ ! -e "$old_root" ]; then
    [ -e "$new_root" ] && { say "$new_root is there and $old_root is not: moved already"; exit 0; }
    say "neither $old_root nor $new_root exists: nothing to move"; exit 0
fi
[ -e "$new_root" ] && { say "both $old_root and $new_root exist: look first, nothing was changed"; exit 1; }

# 1. Running turns end first, as for a deploy (at most 10 minutes).
tool="$old_root/bin/$old"
if [ "$wait_turns" = 1 ] && [ -x "$tool" ]; then
    for _ in $(seq 120); do
        busy="$("$tool" --root "$old_root" chat list 2>/dev/null | awk "\$2 == \"running\" || \$2 == \"starting\"" | grep -c . || true)"
        [ "$busy" = 0 ] && break
        say "$busy chat(s) run a turn: waiting for its end (--now does not wait)"
        sleep 5
    done
fi

# 2. A copy of the database, taken while the engine still runs.
db="$old_root/state/$old.db"
if [ -f "$db" ]; then
    mkdir -p "$old_root/state/archive"
    copy="$old_root/state/archive/db-before-bastion-$(date +%Y%m%d-%H%M%S).db"
    sqlite3 "$db" ".backup '\''$copy'\''"
    say "database copied to ${copy#"$old_root"/}"
fi

# 3. The Keeper stops before its engine, so that the engine ends its terminals itself.
gone() { i=0; while launchctl print "gui/$uid/$1" > /dev/null 2>&1; do i=$((i+1)); [ "$i" -gt 400 ] && { say "the job $1 did not stop in 40 seconds"; exit 1; }; sleep 0.1; done; }
if launchctl print "gui/$uid/$keeper_label" > /dev/null 2>&1; then
    launchctl bootout "gui/$uid/$keeper_label" || true; gone "$keeper_label"; sleep "$((keeper_retry + 1))"
fi
launchctl bootout "gui/$uid/$engine_label" 2> /dev/null || true; gone "$engine_label"
rm -f "$HOME/Library/LaunchAgents/$engine_label.plist" "$HOME/Library/LaunchAgents/$keeper_label.plist"
say "stopped $engine_label and $keeper_label"

# 4. The root moves, then the files of the old name inside it. The old
# programs go: a deploy installs the new ones, and an old program would look
# for files that no longer have its names.
if [ "$use_sudo" = 1 ]; then sudo -n mv "$old_root" "$new_root"; else mkdir -p "${new_root%/*}"; mv "$old_root" "$new_root"; fi
rm -f "$new_root/bin/$old" "$new_root/bin/${old}d" "$new_root/bin/$old.prev" "$new_root/bin/${old}d.prev" "$new_root/bin/$old.new" "$new_root/bin/${old}d.new"
rm -f "$new_root/state/${old}d.sock"
rm -rf "$new_root/state/tmp/install"
for file in "$new_root"/state/*"$old"* "$new_root"/state/archive/*"$old"*; do
    [ -e "$file" ] || continue
    name="${file##*/}"; name="${name//$3./com.marclamy.bastion.}"
    mv "$file" "${file%/*}/${name//$old/bastion}"
done
if [ -f "$new_root/state/service.json" ]; then
    sed -i "" "s/$3\./com.marclamy.bastion./g" "$new_root/state/service.json"
fi
say "moved $old_root to $new_root"

# 5. The worktrees of the workspaces: their main repositories point at them by path.
for w in "$new_root"/w/*/; do
    [ -f "$w/.git" ] && { git -C "$w" worktree repair > /dev/null 2>&1 || say "git worktree repair failed in $w"; }
done

# 5b. The checkpoints and moves of chats are refs of each project: refs/<old>/
# becomes refs/bastion/, or the engine would not find them.
if [ -f "$new_root/state/bastion.db" ]; then
    sqlite3 "$new_root/state/bastion.db" "select main_path from project where kind = '\''git'\''" | while IFS= read -r repo; do
        [ -d "$repo" ] || continue
        count="$(git -C "$repo" for-each-ref "refs/$old/" | grep -c . || true)"
        [ "$count" = 0 ] && continue
        git -C "$repo" for-each-ref --format="%(objectname) %(refname)" "refs/$old/" | while read -r sha ref; do
            printf "update refs/bastion/%s %s\ndelete %s %s\n" "${ref#refs/"$old"/}" "$sha" "$ref" "$sha"
        done | git -C "$repo" update-ref --stdin && say "moved $count refs in $repo" || say "the refs of $repo did not move"
    done
fi

# 6. Claude Code keeps the history of a folder under its path: it follows the root.
for dir in "$HOME/.claude/projects/$claude_old" "$HOME/.claude/projects/$claude_old"-*; do
    [ -d "$dir" ] || continue
    rest="${dir##*/}"; rest="${rest#"$claude_old"}"
    # /opt/<old> must not take the history of /opt/<old>-test.
    case "$rest" in -test|-test-*) [ "${claude_old%-test}" = "$claude_old" ] && continue ;; esac
    target="$HOME/.claude/projects/$claude_new$rest"
    if [ -e "$target" ]; then say "kept ${dir##*/}: ${target##*/} exists"; else mv "$dir" "$target"; fi
done
say "done: now deploy the Bastion engine"
'

if [ -n "$host" ]; then
    suffix=""; label_suffix=""
    if [ "$test_engine" = 1 ]; then suffix="-test"; label_suffix=".test"; fi
    ssh "$host" bash -s -- "$old" "$Old" "$old_prefix" \
        "/opt/$old$suffix" "/opt/bastion$suffix" \
        "$old_prefix.engine$label_suffix" "$old_prefix.keeper$label_suffix" \
        "-opt-$old$suffix" "-opt-bastion$suffix" \
        "$([ "$now" = 1 ] && echo 0 || echo 1)" 1 "$keeper_retry" <<< "$steps"
    exit 0
fi

# --mac. The old app goes first: it would start its engine again.
support="$HOME/Library/Application Support"
# Only a running app is asked: a `tell` to an app that does not run starts it.
osascript -e "if application id \"$old_prefix.mac\" is running then tell application id \"$old_prefix.mac\" to quit" > /dev/null 2>&1 || true
for _ in $(seq 100); do pgrep -f "/Applications/$Old.app/" > /dev/null || break; sleep 0.1; done
if pgrep -f "/Applications/$Old.app/" > /dev/null; then
    echo "move-to-bastion: the old app did not quit: quit it, then run this again" >&2; exit 1
fi
bash -s -- "$old" "$Old" "$old_prefix" \
    "$support/$Old/local" "$support/Bastion/local" \
    "$old_prefix.local" "$old_prefix.local.keeper" \
    "-Users-$(id -un)-Library-Application-Support-$Old-local" "-Users-$(id -un)-Library-Application-Support-Bastion-local" \
    "$([ "$now" = 1 ] && echo 0 || echo 1)" 0 "$keeper_retry" <<< "$steps"
# The rest of the folder of the app (hosts.json, the dock), and its backups.
if [ -d "$support/$Old" ]; then
    mkdir -p "$support/Bastion"
    for item in "$support/$Old"/* "$support/$Old"/.[!.]*; do
        [ -e "$item" ] || continue
        [ -e "$support/Bastion/${item##*/}" ] && { echo "move-to-bastion: kept $item: Bastion has one" >&2; continue; }
        mv "$item" "$support/Bastion/"
    done
    rmdir "$support/$Old" 2> /dev/null || echo "move-to-bastion: $support/$Old is not empty: look at it" >&2
fi
backups="$support/Bastion Backups"
if [ -d "$support/$Old Backups" ] && [ ! -e "$backups" ]; then mv "$support/$Old Backups" "$backups"; fi
# The settings of the app follow its new bundle ID.
# `defaults export` succeeds for a domain that does not exist: `read` tells.
if defaults read "$old_prefix.mac" > /dev/null 2>&1 && ! defaults read com.marclamy.bastion.mac > /dev/null 2>&1; then
    defaults export "$old_prefix.mac" - | defaults import com.marclamy.bastion.mac -
    defaults delete "$old_prefix.mac"
fi
# The old app is kept with the backups, not in /Applications.
if [ -d "/Applications/$Old.app" ]; then
    mkdir -p "$backups/$(date +%Y-%m-%d) old app"
    mv "/Applications/$Old.app" "$backups/$(date +%Y-%m-%d) old app/"
fi
# Settings that the tests of old builds left, one file per test run.
find "$HOME/Library/Preferences" -maxdepth 1 -name "$old.*.plist" -delete
# The build folder of the builders, and the Claude Code history of its folders.
if [ -d "$HOME/$old-build" ] && [ ! -e "$HOME/bastion-build" ]; then
    if pgrep -f "$HOME/$old-build/" > /dev/null; then
        echo "move-to-bastion: something runs in ~/$old-build: it stays, move it later" >&2
    else
        mv "$HOME/$old-build" "$HOME/bastion-build"
        for dir in "$HOME/.claude/projects/-Users-$(id -un)-$old-build"-*; do
            [ -d "$dir" ] || continue
            target="$HOME/.claude/projects/-Users-$(id -un)-bastion-build${dir##*-"$old"-build}"
            [ -e "$target" ] || mv "$dir" "$target"
        done
    fi
fi
echo "move-to-bastion: this Mac moved; now install Bastion.app (deploy/build-app.sh)" >&2
