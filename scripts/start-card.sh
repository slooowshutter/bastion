#!/bin/bash
# Starts one builder on one card, inside the sandbox (IMPLEMENTATION.md
# section 3, step 2).
#
#   scripts/start-card.sh <ID>                 a new folder and a new builder
#   scripts/start-card.sh <ID> --again <file>  a second round: the notes in <file> go to the same session
#   scripts/start-card.sh <ID> --more <file>   a second round with a new session, for a builder of the sandbox
#   --model <name>, anywhere after <ID>: the OpenCode model (default DeepSeek V4.1 Flash).
#     It must be declared in opencode.json, and end with :nitro.
#
# BASTION_BUILD sets the build folder (default ~/bastion-build), so that
# parts built at the same time keep apart, e.g. BASTION_BUILD=~/bastion-build/p5.
#
# The folder of the card is ~/bastion-build/<ID>: a clone of this repository
# on the branch card/<ID>. The builder runs through scripts/sandboxed.sh of
# THIS repository. Its log is ~/bastion-build/logs/<ID>.log, and the commit
# it started from is in ~/bastion-build/logs/<ID>.base. A builder cannot
# write in the logs folder. The script returns at once. A new card also
# starts scripts/sweep-caches.sh in the background (its log: logs/sweep.log).
set -euo pipefail
model="openrouter/deepseek/deepseek-v4.1-flash:nitro"
args=()
while [ $# -gt 0 ]; do
    if [ "$1" = "--model" ]; then model="${2:?--model needs a name}"; shift 2; else args+=("$1"); shift; fi
done
set -- ${args[@]+"${args[@]}"}
case "$model" in *:nitro) ;; *) echo "model $model: only :nitro models" >&2; exit 2 ;; esac
grep -qF "\"${model#openrouter/}\"" "$(dirname "$0")/../opencode.json" || { echo "model $model is not declared in opencode.json" >&2; exit 2; }
id="${1:?usage: scripts/start-card.sh <ID> [--model <name>] [--again|--more <notes file>]}"
# A card ID is one plain name, so its folder can never be the logs folder,
# the lead's tools, or a folder that holds other cards.
[[ "$id" =~ ^[A-Za-z0-9_-]+$ ]] && [ "$id" != logs ] && [ "$id" != lead-bin ] || { echo "bad card ID $id" >&2; exit 2; }
root="$(cd "$(dirname "$0")/.." && pwd -P)"
build="${BASTION_BUILD:-$HOME/bastion-build}"
case "$build" in "$HOME/bastion-build"|"$HOME/bastion-build/"?*) ;; *) echo "BASTION_BUILD must be under ~/bastion-build" >&2; exit 2 ;; esac
tree="$build/$id"
log="$build/logs/$id.log"
mkdir -p "$build/logs"

run_builder() {  # run_builder <prompt> [extra opencode arguments...]
    local prompt="$1"; shift
    rm -f "$build/logs/$id.ended"
    ( nohup "$root/scripts/sandboxed.sh" "$tree" opencode run --pure --auto -m "$model" --dir "$tree" "$@" "$prompt" < /dev/null >> "$log" 2>&1
      date +%s > "$build/logs/$id.ended" ) > /dev/null 2>&1 &
}

make_folder() {
    # A clone of its own, not a git worktree: the sandbox cannot read the
    # repository of the lead, and a worktree keeps its git data there.
    # A clone can fail while git repacks the repository of the lead. Try twice.
    git clone -q "$root" "$tree" || { rm -rf "$tree"; sleep 2; git clone -q "$root" "$tree"; }
    git -C "$tree" checkout -q -b "card/$id"
    git -C "$tree" remote remove origin
    # What scripts/changed-scope.py compares with: the commit the card starts from.
    git -C "$tree" update-ref refs/remotes/origin/develop HEAD
    git -C "$root" rev-parse HEAD > "$build/logs/$id.base"
    # Build caches inside the folder of the card, cloned in an instant on APFS.
    for cache in engine/target apple/BastionKit/.build apple/MacApp/.build apple/PhoneApp/.build tests/chatlist/.build; do
        [ -d "$root/$cache" ] && cp -cR "$root/$cache" "$tree/$cache" 2>/dev/null || true
    done
    # The module caches of Swift hold paths of the repository of the lead,
    # which the sandbox cannot read. Swift makes them again.
    find "$tree/apple" "$tree/tests/chatlist" -type d -name 'ModuleCache*' -prune -exec rm -rf {} + 2>/dev/null || true
    mkdir -p "$tree/.cargo-home"
    [ -d "$HOME/.cargo/registry" ] && cp -cR "$HOME/.cargo/registry" "$tree/.cargo-home/registry"
    return 0
}

if [ "${2:-}" = "--again" ]; then
    notes="${3:?--again needs a file with the notes}"
    # The newest OpenCode session whose folder is the folder of this card.
    session="$(opencode session list --format json -n 50 2>/dev/null | python3 -c '
import json, os, sys
tree = os.path.realpath(sys.argv[1])
rows = [s for s in json.load(sys.stdin) if os.path.realpath(s.get("directory", "")) == tree]
rows.sort(key=lambda s: s.get("updated", s.get("created", 0)))
print(rows[-1]["id"] if rows else "")' "$tree")"
    [ -n "$session" ] || { echo "no OpenCode session found for $tree" >&2; exit 2; }
    echo "--- round again $(date -u +%FT%TZ)" >> "$log"
    run_builder "$(cat "$notes")" --session "$session"
    echo "$id: second round started in session $session (sandboxed)"
    exit 0
fi

card="$root/tasks/$id.md"
[ -f "$card" ] || { echo "no card $card" >&2; exit 2; }

# A second round with a NEW session, in the folder of the first round. A
# builder inside the sandbox cannot write the session store of OpenCode, so
# `--again` finds no session for it. The new builder gets the card and the
# notes, and finds the work of the first round in the folder.
if [ "${2:-}" = "--more" ]; then
    notes="${3:?--more needs a file with the notes}"
    [ -d "$tree" ] || { echo "no folder $tree" >&2; exit 2; }
    echo "--- round more $(date -u +%FT%TZ)" >> "$log"
    run_builder "$(cat "$card")

# Second round

A builder already wrote this card, in this folder. The lead looked at the work and sends it back with these notes. Read the code that is there first. Keep what works, and change only what the notes ask for.

$(cat "$notes")"
    echo "$id: second round started with a new session in $tree (sandboxed)"
    exit 0
fi

[ -e "$tree" ] && { echo "$tree exists already" >&2; exit 2; }

make_folder

echo "--- start $(date -u +%FT%TZ) card $id at $(git -C "$root" rev-parse --short HEAD), in the sandbox, model $model" > "$log"
date +%s > "$build/logs/$id.started"
echo "$model" > "$build/logs/$id.model"
run_builder "$(cat "$card")"
# Old build output of the other card folders goes, in the background: about
# 20 GB a folder (scripts/sweep-caches.sh says which folders).
nohup "$root/scripts/sweep-caches.sh" >> "$build/logs/sweep.log" 2>&1 < /dev/null &
echo "$id: builder started in $tree (sandboxed), log $log"
