#!/bin/bash
# Deletes old build output in the card folders under ~/pitwall-build: the Rust
# `engine/target` and the Swift `.build/*-apple-macosx` of each folder. Both
# build again offline, in the sandbox: the crates of `.cargo-home` and the
# package checkouts of `.build` stay, and so do the code and the git history.
#
# A folder keeps its build output while a process runs in it or names it. It
# loses it when its card is merged (the folder has commits of its own, and a
# branch of this repository holds them), when it is under a `dead/` folder,
# or when neither it nor its git changed in 12 hours (so a card between two
# rounds keeps it). start-card.sh runs this in the background for each new card.
#
#   scripts/sweep-caches.sh [--dry-run]
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
base="$HOME/pitwall-build"
dry=0; [ "${1:-}" = --dry-run ] && dry=1
before="$(df -k "$base" | awk 'NR==2 {print $4}')"

in_use() {  # in_use <folder>: a process runs in the folder or names it on its command line
    # The list is taken before grep starts, or grep would find its own pattern.
    # Each line ends in a space, so a folder matches as "<folder>/" or
    # "<folder> ", never as the prefix of another card's folder.
    local seen
    seen="$( { ps -axww -o command=; lsof -a -d cwd -Fn 2>/dev/null | sed -n 's/^n//p'; } | sed 's/$/ /')"
    grep -qF -e "$1/" -e "$1 " <<<"$seen"
}
merged() {  # merged <folder>: the folder has commits of its own, all in a branch of this repository
    local head first
    head="$(git -C "$1" rev-parse -q --verify HEAD 2>/dev/null)" || return 1
    first="$(git -C "$1" reflog --format=%H 2>/dev/null | tail -1)"
    [ -n "$head" ] && [ "$head" != "$first" ] &&
        [ -n "$(git -C "$root" for-each-ref --count=1 --contains "$head" refs/heads 2>/dev/null)" ]
}

# find never follows a symlink, so every path it prints is inside its folder:
# only those paths are deleted. The paths of one folder come one after the other.
find "$base" -maxdepth 6 -type d \( -path '*/engine/target' -o -path '*/apple/*/.build/*-apple-macosx' \
    -o -path '*/tests/*/.build/*-apple-macosx' \) -prune -print 2>/dev/null | sort |
while IFS= read -r cache; do
    tree="$(sed -E 's#/(engine/target|(apple|tests)/[^/]+/\.build/.*)$##' <<<"$cache")"
    if [ "$tree" != "${last:-}" ]; then
        last="$tree"; go=0
        if [ "$tree" = "$base" ]; then continue
        elif in_use "$tree"; then echo "in use  $tree"; continue; fi
        case "$tree" in
            */dead/*) why=dead ;;
            *) if merged "$tree"; then why=merged
               elif [ -z "$(find "$tree" "$tree/.git/index" "$tree/.git/logs/HEAD" -maxdepth 0 -mmin -720 2>/dev/null)" ]; then why=idle
               else echo "recent  $tree"; continue; fi ;;
        esac
        go=1; echo "delete  $tree ($why)"
    fi
    [ "$go" = 1 ] && [ "$dry" = 0 ] && { rm -rf "$cache" || true; }
done
after="$(df -k "$base" | awk 'NR==2 {print $4}')"
# Time Machine's local snapshots keep the blocks of deleted files until they
# expire (24 hours) or are thinned (`tmutil thinlocalsnapshots`): the space
# freed can show 0 GB at first.
echo "$(date -u +%FT%TZ) sweep done, disk space freed: $(( (after - before) / 1048576 )) GB (local snapshots of Time Machine can hold it for a while)"
