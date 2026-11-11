#!/bin/bash
# Starts one builder on one card (IMPLEMENTATION.md section 3, step 2).
#
#   scripts/start-card.sh <ID>                 a new worktree and a new builder
#   scripts/start-card.sh <ID> --again <file>  a second round: the notes in <file> go to the same session
#
# The folder of the card is ~/pitwall-build/<ID>: a clone of this repository
# on the branch card/<ID>. The builder runs inside the sandbox of
# scripts/builder.sb (scripts/sandboxed.sh). The log of
# the builder is ~/pitwall-build/logs/<ID>.log. The script returns at once:
# the builder runs in the background.
set -euo pipefail
id="${1:?usage: scripts/start-card.sh <ID> [--again <notes file>]}"
root="$(cd "$(dirname "$0")/.." && pwd)"
build="$HOME/pitwall-build"
tree="$build/$id"
log="$build/logs/$id.log"
model="openrouter/deepseek/deepseek-v4.1-flash:nitro"
mkdir -p "$build/logs"

if [ "${2:-}" = "--again" ]; then
    notes="${3:?--again needs a file with the notes}"
    # The newest OpenCode session whose folder is the worktree of this card.
    session="$(cd "$tree" && opencode session list --format json -n 50 2>/dev/null | python3 -c '
import json, os, sys
tree = os.path.realpath(sys.argv[1])
rows = [s for s in json.load(sys.stdin) if os.path.realpath(s.get("directory", "")) == tree]
rows.sort(key=lambda s: s.get("updated", s.get("created", 0)))
print(rows[-1]["id"] if rows else "")' "$tree")"
    [ -n "$session" ] || { echo "no OpenCode session found for $tree" >&2; exit 2; }
    echo "--- round again $(date -u +%FT%TZ)" >> "$log"
    rm -f "$build/logs/$id.ended"
    ( cd "$tree" && nohup "$tree/scripts/sandboxed.sh" "$tree" opencode run --pure --auto -m "$model" --dir "$tree" --session "$session" "$(cat "$notes")" < /dev/null >> "$log" 2>&1; date +%s > "$build/logs/$id.ended" ) > /dev/null 2>&1 &
    echo "$id: second round started in session $session"
    exit 0
fi

card="$root/tasks/$id.md"
[ -f "$card" ] || { echo "no card $card" >&2; exit 2; }
[ -e "$tree" ] && { echo "$tree exists already" >&2; exit 2; }

# A clone of its own, not a git worktree: the sandbox of the builder cannot
# read the repository of the lead, and a worktree keeps its git data there.
git clone -q "$root" "$tree"
git -C "$tree" checkout -q -b "card/$id"
git -C "$tree" config pitwall.base "$(git -C "$root" rev-parse HEAD)"
git -C "$tree" remote remove origin

# Build caches, cloned in an instant on APFS, so the builder does not build
# every dependency again.
for cache in engine/target apple/PitwallKit/.build apple/MacApp/.build; do
    [ -d "$root/$cache" ] && cp -cR "$root/$cache" "$tree/$cache" 2>/dev/null || true
done

echo "--- start $(date -u +%FT%TZ) card $id at $(git -C "$root" rev-parse --short HEAD), in the sandbox" > "$log"
date +%s > "$build/logs/$id.started"
( cd "$tree" && nohup "$tree/scripts/sandboxed.sh" "$tree" opencode run --pure --auto -m "$model" --dir "$tree" "$(cat "$card")" < /dev/null >> "$log" 2>&1; date +%s > "$build/logs/$id.ended" ) > /dev/null 2>&1 &
echo "$id: builder started in $tree (sandboxed), log $log"
