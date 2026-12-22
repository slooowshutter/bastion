#!/bin/bash
# Stop hook (.claude/settings.json): scripts/check.sh --quick, when this branch
# changed something it looks at. It compiles nothing, so several chats at once
# do not load the Mac. A failure goes back to Claude once; the second stop
# always passes.
[ "$(jq -r .stop_hook_active)" = true ] && exit 0
cd "$CLAUDE_PROJECT_DIR" && base="$(git merge-base HEAD origin/develop)" || exit 0
# A hook runs without a question. So a branch that changes a program of the
# check, puts a file next to one (an ignored file too: Python would import it)
# or picks another toolchain is left to CI. This is no wall against a hostile
# branch, which could change this file itself: that wall is the question of
# Claude Code whether you trust the folder.
code=(scripts .github/scripts rust-toolchain{,.toml} engine/rust-toolchain{,.toml} .cargo engine/.cargo)
own="$(git diff --name-only "$base" -- "${code[@]}"; git ls-files --others -- "${code[@]}")"
[ -z "$own" ] || exit 0
files=(engine proto apple tests/fixtures)
changed="$(git diff "$base" -- "${files[@]}"; git ls-files --others --exclude-standard -- "${files[@]}" | git hash-object --stdin-paths)"
[ -n "$changed" ] || exit 0
# The same change that passed before is not checked again: a plain question
# costs nothing.
passed="$(git rev-parse --git-dir)/stop-check-passed"
now="$(shasum <<< "$changed")"
[ "$now" = "$(cat "$passed" 2>/dev/null)" ] && exit 0
if out="$(scripts/check.sh --quick 2>&1)"; then
    echo "$now" > "$passed"
else
    jq -n --arg out "$(tail -c 4000 <<< "$out")" '{decision: "block", reason: ("scripts/check.sh --quick failed:\n" + $out)}'
fi
