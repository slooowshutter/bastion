#!/bin/bash
# Starts one builder on one card, inside the sandbox (IMPLEMENTATION.md
# section 3, step 2).
#
#   scripts/start-card.sh <ID>                 a new folder and a new builder
#   scripts/start-card.sh <ID> --again <file>  a second round: the notes in <file> go to the same session
#   scripts/start-card.sh <ID> --redo <old folder> <file>   a second round in a new folder, with the work of the old one
#
# The folder of the card is ~/pitwall-build/<ID>: a clone of this repository
# on the branch card/<ID>. The builder runs through scripts/sandboxed.sh of
# THIS repository. Its log is ~/pitwall-build/logs/<ID>.log, and the commit
# it started from is in ~/pitwall-build/logs/<ID>.base. A builder cannot
# write in the logs folder. The script returns at once.
set -euo pipefail
id="${1:?usage: scripts/start-card.sh <ID> [--again <notes file>]}"
root="$(cd "$(dirname "$0")/.." && pwd -P)"
build="$HOME/pitwall-build"
tree="$build/$id"
log="$build/logs/$id.log"
model="openrouter/deepseek/deepseek-v4.1-flash:nitro"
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
    git -C "$root" rev-parse HEAD > "$build/logs/$id.base"
    # Build caches inside the folder of the card, cloned in an instant on APFS.
    for cache in engine/target apple/PitwallKit/.build apple/MacApp/.build; do
        [ -d "$root/$cache" ] && cp -cR "$root/$cache" "$tree/$cache" 2>/dev/null || true
    done
    # The module caches of Swift hold paths of the repository of the lead,
    # which the sandbox cannot read. Swift makes them again.
    find "$tree/apple" -type d -name 'ModuleCache*' -prune -exec rm -rf {} + 2>/dev/null || true
    mkdir -p "$tree/.cargo-home"
    [ -d "$HOME/.cargo/registry" ] && cp -cR "$HOME/.cargo/registry" "$tree/.cargo-home/registry"
    return 0
}

if [ "${2:-}" = "--redo" ]; then
    # A new round in a new folder: the work of the old folder is copied in,
    # and the builder gets the card and the notes of the lead. For a card
    # whose first round ran before the sandbox, or whose session is lost.
    old="${3:?--redo needs the old folder}"; notes="${4:?--redo needs a file with the notes}"
    card="$root/tasks/$id.md"
    [ -e "$tree" ] && { echo "$tree exists already" >&2; exit 2; }
    make_folder
    # The old folder was writable by its builder. So: nothing may still run
    # there (no file can change under this copy), and only the paths that the
    # card allows are taken, as plain files, with no link followed. The card
    # text is the copy of the lead.
    if pgrep -f "$(realpath "$old")" > /dev/null; then
        echo "a process still runs in $old. Wait for it, or stop it." >&2; exit 2
    fi
    allowed=()
    while IFS= read -r line; do allowed+=("$line"); done < <(
        awk '/^You may change:/{on=1; next} on && /^- /{sub(/^- /,""); sub(/ .*/,""); gsub(/`/,""); print; next} on && !/^- /{on=0}' "$card")
    old_real="$(realpath "$old")"
    for pattern in "${allowed[@]}"; do
        case "$pattern" in *..*|/*) continue ;; esac
        if [ -d "$old/$pattern" ] && [ ! -L "${old}/${pattern%/}" ]; then
            files="$(cd "$old" && find "$pattern" -type f -not -name '.*')"
        else
            files="$pattern"
        fi
        printf '%s\n' "$files" | while IFS= read -r path; do
            [ -n "$path" ] && [ -f "$old/$path" ] && [ ! -L "$old/$path" ] || continue
            case "$(realpath "$old/$path")" in "$old_real"/*) ;; *) continue ;; esac
            mkdir -p "$tree/$(dirname "$path")"
            cp -P "$old/$path" "$tree/$path"
        done
    done
    echo "--- redo $(date -u +%FT%TZ) card $id at $(git -C "$root" rev-parse --short HEAD), in the sandbox, work copied from $old" >> "$log"
    [ -f "$build/logs/$id.started" ] || date +%s > "$build/logs/$id.started"
    run_builder "$(cat "$card")

# Round 2

Your work of the first round is in this folder already: read your files first. The lead reviewed it and sends these notes. Fix every point, keep what is right, and finish again only when the gate of the card passes.

$(cat "$notes")"
    echo "$id: round 2 started in $tree (sandboxed), log $log"
    exit 0
fi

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
[ -e "$tree" ] && { echo "$tree exists already" >&2; exit 2; }

make_folder

echo "--- start $(date -u +%FT%TZ) card $id at $(git -C "$root" rev-parse --short HEAD), in the sandbox" > "$log"
date +%s > "$build/logs/$id.started"
run_builder "$(cat "$card")"
echo "$id: builder started in $tree (sandboxed), log $log"
