#!/bin/bash
# Checks the work of one card before the review (IMPLEMENTATION.md section 3,
# step 4). Run it in the worktree of the card.
#
#   scripts/check-card.sh <ID> [base branch]
#
# It fails when the card changed a path outside "You may change", left a
# `not_built` call of its own, or added something that rule 3, 4 or 5 of
# AGENTS.md forbids. It does not run the tests: scripts/gate.sh <ID> does.
set -uo pipefail
id="${1:?usage: scripts/check-card.sh <ID> [base branch]}"
base_branch="${2:-caracas-v1/repo-clean-build}"
root="$(git rev-parse --show-toplevel)"
cd "$root"
card="tasks/$id.md"
[ -f "$card" ] || { echo "no card $card" >&2; exit 2; }
# A sandboxed card is a clone that knows the commit it started from. A card
# from before the sandbox is a worktree: its base is the common commit.
base="$(git config pitwall.base || true)"
[ -n "$base" ] || base="$(git merge-base HEAD "$base_branch")" || { echo "no common commit with $base_branch" >&2; exit 2; }

# The paths under "You may change:", one for each line that starts with "- ".
allowed=()
while IFS= read -r line; do allowed+=("$line"); done < <(
    awk '/^You may change:/{on=1; next} on && /^- /{sub(/^- /,""); sub(/ .*/,""); gsub(/`/,""); print; next} on && !/^- /{on=0}' "$card")
[ "${#allowed[@]}" -gt 0 ] || { echo "$card has no paths under 'You may change:'" >&2; exit 2; }

changed=()
while IFS= read -r line; do [ -n "$line" ] && changed+=("$line"); done < <(
    { git diff --name-only "$base"; git ls-files --others --exclude-standard; } | sort -u)

problems=0
say() { echo "PROBLEM: $*"; problems=$((problems + 1)); }

is_allowed() {  # a path, or a folder that ends with "/", or a glob
    local path="$1" pattern
    for pattern in "${allowed[@]}"; do
        case "$pattern" in
            */) [ "${path#"$pattern"}" != "$path" ] && return 0 ;;
            *) # shellcheck disable=SC2254
               case "$path" in $pattern) return 0 ;; esac ;;
        esac
    done
    return 1
}

echo "card $id: ${#changed[@]} changed paths, base $(git rev-parse --short "$base")"
for path in "${changed[@]:-}"; do
    [ -z "$path" ] && continue
    if is_allowed "$path"; then echo "  ok   $path"; else say "$path is not under 'You may change'"; fi
done
[ "${#changed[@]}" -eq 0 ] && say "the card changed nothing"

# Bodies of this card that are still stubs.
left="$(grep -rnE "not_built\(\"$id\"\)|notBuilt\(\"$id\"\)" engine apple --include='*.rs' --include='*.swift' 2>/dev/null | grep -v '/.build/' | grep -v '/target/')"
[ -n "$left" ] && say "stubs of this card are left:"$'\n'"$left"

# What the diff adds.
added="$(git diff "$base" -- . ':(exclude)tasks' | grep -E '^\+' | grep -vE '^\+\+\+')"
for file in $(git ls-files --others --exclude-standard); do added+=$'\n'"$(sed 's/^/+/' "$file" 2>/dev/null)"; done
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
            hits="$(git diff "$base" -- "$path" 2>/dev/null | grep -E '^\+' | grep -nE '\.unwrap\(\)|\.expect\(' | head -8)"
            [ -z "$hits" ] && [ -z "$(git ls-files "$path")" ] && hits="$(grep -nE '\.unwrap\(\)|\.expect\(' "$path" | head -8)"
            [ -n "$hits" ] && echo "REVIEW: unwrap or expect in $path (fine in a test module, not on input, files, sockets or processes):"$'\n'"$hits" ;;
        apple/*/Sources/*.swift)
            hits="$(git diff "$base" -- "$path" 2>/dev/null | grep -E '^\+' | grep -nE 'try!|[A-Za-z0-9_)\]]![^=]|as!' | head -8)"
            [ -n "$hits" ] && echo "REVIEW: force unwrap or try! in $path:"$'\n'"$hits" ;;
    esac
done

if [ "$problems" -gt 0 ]; then echo "CHECK FAILED: $problems problems"; exit 1; fi
echo "CHECK PASSED"
