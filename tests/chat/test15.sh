#!/bin/bash
# Test 15 of ARCHITECTURE.md section 16, in the gate (CONTRACTS-5.md 12.5,
# card E63): each recorded turn of each agent is played through the engine
# with the replay agents (Codex with `--hub-ready` and `--only-hub`, 19.2)
# and `usage_turn` is read. No real agent, no network, no cost.
#
#   tests/chat/test15.sh
#
# Each row is a Rust test of `engine/work/tests/e63_test15.rs`, run by its
# exact name; `pass` when it ran and passed, `FAIL` when it failed or did
# not run (a name that matches nothing runs 0 tests and would pass in
# cargo). The script exits 1 when a row fails.
#
# The numbers are those of 12.5 exactly: the sum of the five buckets of a
# row equals the total of the agent, and the five buckets of the second set
# of Codex recordings are checked one by one. ACP: a turn with no tool call
# by its sum; a turn with a tool call by a row whose five token columns are
# NULL, with its cost and its context size (the `context_window` of the
# entry of its `usage_updated` event: the row has no column for it); no row
# for the cancelled turn of `cancel` and none for the first turn of
# `interrupt`. The two unit tests of the decoders (E51, E52) hold the same
# numbers; the second turn of `load` is only theirs: it is played on process
# 2 of the recording, which holds `session/load`, and the engine sends
# `session/resume` (7.5), so no engine plays it.
set -uo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
cd "$repo/engine" || exit 2

# row | package | test binary | test name
table='
Codex text 20,430|pitwall-work|e63_test15|e63_codex_text_sums_to_20430
Codex command-approval 39,642|pitwall-work|e63_test15|e63_codex_command_approval_sums_to_39642
Codex deny 35,794 (18,084 / 17,536 / 0 / 97 / 77)|pitwall-work|e63_test15|e63_codex_deny_sums_to_35794
Codex file-change 39,643|pitwall-work|e63_test15|e63_codex_file_change_sums_to_39643
Codex interrupt: no row for turn 1, turn 2 20,526|pitwall-work|e63_test15|e63_codex_interrupt_has_no_row_for_the_first_turn
Codex resume 20,435 and 20,463|pitwall-work|e63_test15|e63_codex_resume_sums_to_20435_and_20463
Codex commit-in-worktree 104,612|pitwall-work|e63_test15|e63_codex_commit_in_worktree_sums_to_104612
Codex commit-in-worktree-unanswered 183,013, failed|pitwall-work|e63_test15|e63_codex_commit_in_worktree_unanswered_sums_to_183013_and_fails
Codex profile-commit 245,179|pitwall-work|e63_test15|e63_codex_profile_commit_sums_to_245179
Codex hub 49,912|pitwall-work|e63_test15|e63_codex_hub_sums_to_49912
Codex hub-resume 215,992 and 29,864|pitwall-work|e63_test15|e63_codex_hub_resume_sums_to_215992_and_29864
ACP text 16,908|pitwall-work|e63_test15|e63_acp_text_sums_to_16908
ACP cancel: no row for the cancelled turn, turn 2 17,124|pitwall-work|e63_test15|e63_acp_cancel_has_no_row_for_the_cancelled_turn
ACP load turn 1 16,906|pitwall-work|e63_test15|e63_acp_load_first_turn_sums_to_16906
ACP hub-resume: turn 1 NULL buckets, turn 2 17,231|pitwall-work|e63_test15|e63_acp_hub_resume_first_turn_has_null_buckets_and_the_second_sums_to_17231
ACP permission-allow: NULL buckets, context size, cost|pitwall-work|e63_test15|e63_acp_permission_allow_has_null_buckets
ACP permission-deny: NULL buckets, context size, cost|pitwall-work|e63_test15|e63_acp_permission_deny_has_null_buckets
ACP permission-edit: NULL buckets, context size, cost|pitwall-work|e63_test15|e63_acp_permission_edit_has_null_buckets
Decoder, Codex: the numbers of every recorded turn|pitwall-agent|e51_codex_decoder|e51_the_usage_of_each_recorded_turn_is_the_numbers_of_12_5
Decoder, Codex: an interrupted turn has no usage entry|pitwall-agent|e51_codex_decoder|e51_an_interrupted_turn_with_no_usage_frame_has_no_usage_entry
Decoder, ACP: the numbers of every turn with no tool call (load turn 2 too)|pitwall-agent|e52_acp_decoder|e52_the_usage_of_each_turn_with_no_tool_call_is_the_numbers_of_12_5
Decoder, ACP: a turn with a tool call has no token numbers|pitwall-agent|e52_acp_decoder|e52_a_turn_with_a_tool_call_has_no_token_numbers
'

# --- the runner (the same in test15.sh) --------------------------------
table="$(printf '%s\n' "$table" | sed '/^$/d')"
work="$(mktemp -d "${TMPDIR:-/tmp}/pw-test15.XXXXXX")"
trap 'rm -rf "$work"' EXIT

failed=0
log="$work/all.log"
: > "$log"
for package in $(printf '%s\n' "$table" | cut -d'|' -f2 | sort -u); do
    binaries=""; names=""
    while IFS='|' read -r _ pkg binary name; do
        [ "$pkg" = "$package" ] || continue
        case " $binaries " in *" --test $binary "*) ;; *) binaries="$binaries --test $binary" ;; esac
        names="$names $name"
    done <<< "$table"
    # shellcheck disable=SC2086
    cargo test -p "$package" --no-fail-fast $binaries -- --exact $names >> "$log" 2>&1 || failed=1
done

status=0
while IFS='|' read -r row _ _ name; do
    # Every test of the row: ran, and `ok`. The list of the rows is one
    # line per test; a row with two tests has two lines of the same label.
    if grep -qx "test $name ... ok" "$log"; then
        echo "$row: pass"
    else
        echo "$row: FAIL ($name)"
        status=1
    fi
done <<< "$table" | tee "$work/rows"
grep -q ': FAIL' "$work/rows" && status=1
if [ "$status" != 0 ] || [ "$failed" != 0 ]; then
    echo "--- cargo test, the lines that are not ok:"
    grep -E '^test .* \.\.\. |panicked|^error' "$log" | grep -v '\.\.\. ok$' | head -40
    echo "test 15: FAILED"
    exit 1
fi
echo "test 15: $(wc -l < "$work/rows" | tr -d ' ') tests, all pass"
