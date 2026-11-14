#!/bin/bash
# Merges a card that passed the review into the workspace of the lead
# (IMPLEMENTATION.md section 3, steps 6 and 7).
#
#   scripts/merge-card.sh <ID> "<review notes>" [rounds]
#
# It commits the work in the worktree of the card, merges the branch
# card/<ID>, takes the card out of tasks/xfail.txt, and writes the status and
# the review notes into the card. The lead runs the gate after it.
set -euo pipefail
id="${1:?usage: scripts/merge-card.sh <ID> \"<review notes>\" [rounds]}"
notes="${2:?the review notes are missing}"
rounds="${3:-1}"
root="$(cd "$(dirname "$0")/.." && pwd)"
build="${PITWALL_BUILD:-$HOME/pitwall-build}"
tree="$build/$id"
logs="$build/logs"
title="$(head -1 "$root/tasks/$id.md" | sed 's/^# //')"

# Git in the folder of a card runs with hooks and helpers off: nothing that a
# builder left there may run as the lead.
g() { git -C "$tree" -c core.hooksPath=/dev/null -c core.fsmonitor=false -c diff.external= "$@"; }
g add -A
if ! g diff --cached --quiet; then
    model="$(cat "$logs/$id.model" 2>/dev/null || echo openrouter/deepseek/deepseek-v4.1-flash:nitro)"
    g commit -q --no-verify -m "card $id: builder work" -m "Co-Authored-By: $model (OpenCode builder) <noreply@openrouter.ai>"
fi
cd "$root"
if [ -d "$tree/.git" ]; then
    # A sandboxed card is a clone: take its branch from there.
    git -c core.hooksPath=/dev/null fetch -q "$tree" "card/$id"
    git -c core.hooksPath=/dev/null merge -q --no-ff -m "Merge card $title" FETCH_HEAD
else
    git -c core.hooksPath=/dev/null merge -q --no-ff -m "Merge card $title" "card/$id"
fi

seconds="?"
if [ -f "$logs/$id.started" ] && [ -f "$logs/$id.ended" ]; then
    seconds="$(( $(cat "$logs/$id.ended") - $(cat "$logs/$id.started") ))"
fi
grep -v -x "$id" tasks/xfail.txt > tasks/xfail.txt.new && mv tasks/xfail.txt.new tasks/xfail.txt
python3 - "$id" "$notes" "$rounds" "$seconds" <<'PY'
import re, sys
card, notes, rounds, seconds = sys.argv[1:5]
path = f"tasks/{card}.md"
text = open(path).read()
text = re.sub(r"^Status: .*$", "Status: merged", text, count=1, flags=re.M)
text = text.rstrip("\n") + f"\n\nReview: merged in round {rounds}. Builder time of the first round: {seconds} seconds. {notes}\n"
open(path, "w").write(text)
PY
git add "tasks/$id.md" tasks/xfail.txt
git commit -q -m "card $id merged: status and review notes" -m "Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>"
# Once merged, the build output in the folder of the card is only cache, about
# 25 GB a card: delete it. The code and the git history of the card stay.
# find never follows a symlink a builder left, so nothing outside the card goes.
find "$tree" -maxdepth 3 -type d \( -path "$tree/engine/target" -o -path "$tree/.cargo-home" \
    -o -path "$tree/apple/*/.build" -o -path "$tree/tests/*/.build" \) -prune -exec rm -rf {} +
echo "$id merged. Now run the gate."
