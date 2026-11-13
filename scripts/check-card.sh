#!/bin/bash
# Checks the work of one card before the review (IMPLEMENTATION.md section 3,
# step 4). The lead runs it from its own repository:
#
#   scripts/check-card.sh <ID>
#
# It fails when the card changed a path outside "You may change", left a
# `not_built` call of its own, or added something that rule 3, 4 or 5 of
# AGENTS.md forbids. It runs no code of the card: scripts/card-gate.sh does
# that, inside the sandbox.
#
# What it trusts comes from the lead: the card text is the copy in this
# repository, and the base commit is in ~/pitwall-build/logs, where a builder
# cannot write. Git runs in the folder of the card with hooks and helpers off.
set -uo pipefail
id="${1:?usage: scripts/check-card.sh <ID>}"
root="$(cd "$(dirname "$0")/.." && pwd -P)"
tree="${PITWALL_BUILD:-$HOME/pitwall-build}/$id"
card="$root/tasks/$id.md"
[ -f "$card" ] || { echo "no card $card" >&2; exit 2; }
[ -d "$tree" ] || { echo "no folder $tree" >&2; exit 2; }
g() { git -C "$tree" -c core.hooksPath=/dev/null -c core.fsmonitor=false -c diff.external= "$@"; }

if [ -f "${PITWALL_BUILD:-$HOME/pitwall-build}/logs/$id.base" ]; then
    base="$(cat "${PITWALL_BUILD:-$HOME/pitwall-build}/logs/$id.base")"
else
    # A card from before the sandbox is a worktree of this repository.
    base="$(g merge-base HEAD "$(git -C "$root" rev-parse HEAD)")" || { echo "no common commit" >&2; exit 2; }
fi

# The paths under "You may change:", one for each line that starts with "- ".
allowed=()
while IFS= read -r line; do allowed+=("$line"); done < <(
    awk '/^You may change:/{on=1; next} on && /^- /{sub(/^- /,""); sub(/ .*/,""); gsub(/`/,""); print; next} on && !/^- /{on=0}' "$card")
[ "${#allowed[@]}" -gt 0 ] || { echo "$card has no paths under 'You may change:'" >&2; exit 2; }

changed=()
while IFS= read -r line; do [ -n "$line" ] && changed+=("$line"); done < <(
    { g diff --no-ext-diff --no-textconv --name-only "$base"; g ls-files --others --exclude-standard; } | sort -u)

problems=0
say() { echo "PROBLEM: $*"; problems=$((problems + 1)); }

is_allowed() {  # a path, or a folder that ends with "/"
    local path="$1" pattern
    for pattern in "${allowed[@]}"; do
        case "$pattern" in
            */) [ "${path#"$pattern"}" != "$path" ] && return 0 ;;
            *) [ "$path" = "$pattern" ] && return 0 ;;
        esac
    done
    return 1
}

echo "card $id: ${#changed[@]} changed paths, base $(printf '%s' "$base" | cut -c1-7)"
for path in "${changed[@]:-}"; do
    [ -z "$path" ] && continue
    if is_allowed "$path"; then echo "  ok   $path"; else say "$path is not under 'You may change'"; fi
done
[ "${#changed[@]}" -eq 0 ] && say "the card changed nothing"

# Bodies of this card that are still stubs.
left="$(cd "$tree" && grep -rnE "not_built\(\"$id\"\)|notBuilt\(\"$id\"\)" engine apple --include='*.rs' --include='*.swift' 2>/dev/null | grep -v '/.build/' | grep -v '/target/')"
[ -n "$left" ] && say "stubs of this card are left:"$'\n'"$left"

# What the diff adds.
added="$(g diff --no-ext-diff --no-textconv "$base" -- . | grep -E '^\+' | grep -vE '^\+\+\+')"
while IFS= read -r file; do
    [ -n "$file" ] && added+=$'\n'"$(sed 's/^/+/' "$tree/$file" 2>/dev/null)"
done < <(g ls-files --others --exclude-standard)
check_added() {  # check_added <regex> <message>
    local hits; hits="$(printf '%s\n' "$added" | grep -nE "$1" | head -5)"
    [ -n "$hits" ] && say "$2:"$'\n'"$hits"
}
check_added 'todo!\(|unimplemented!\(|fatalError\("TODO' "rule 5: a todo marker"
check_added '#\[ignore|\.disabled\(|XCTSkip|withKnownIssue' "rule 3: a skipped test"
check_added 'not_built\(|notBuilt\(' "a new stub call"
if ! grep -qiE 'unsafe is allowed|may use `unsafe`' "$card"; then
    check_added '(^|[^a-z_])unsafe[ {]|unsafe_code|nonisolated\(unsafe\)|@unchecked Sendable|unsafeBitCast' "rule 5: unsafe code, and the card does not allow it"
fi

# unwrap and expect outside tests: the lead reads each one (rule 5).
for path in "${changed[@]:-}"; do
    case "$path" in
        engine/*/src/*.rs)
            hits="$(g diff --no-ext-diff --no-textconv "$base" -- "$path" 2>/dev/null | grep -E '^\+' | grep -cE '\.unwrap\(\)|\.expect\(')"
            [ "${hits:-0}" -gt 0 ] && echo "REVIEW: $hits lines with unwrap or expect in $path (fine in a test module, not on input, files, sockets or processes)" ;;
        apple/*/Sources/*.swift)
            hits="$(g diff --no-ext-diff --no-textconv "$base" -- "$path" 2>/dev/null | grep -E '^\+' | grep -nE 'try!|[A-Za-z0-9_)\]]![^=]|as!' | head -8)"
            [ -n "$hits" ] && echo "REVIEW: force unwrap or try! in $path:"$'\n'"$hits" ;;
    esac
done

if [ "$problems" -gt 0 ]; then echo "CHECK FAILED: $problems problems"; exit 1; fi
echo "CHECK PASSED"
