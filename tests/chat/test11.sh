#!/bin/bash
# Test 11 of ARCHITECTURE.md section 16, in the gate (CONTRACTS-5.md 19.2,
# card E63): the engine on a temp root with the replay agents of
# `tests/codex-stream/` and `tests/opencode-acp/` as the programs of the
# agents. No real agent, no network, no cost.
#
#   tests/chat/test11.sh
#
# Each row of the table of 19.2 is a Rust test, run by its exact name. A row
# prints `pass` when every test of it ran and passed, and `FAIL` when one
# failed or did not run (a name that matches nothing runs 0 tests and would
# pass in cargo; here it is a failure). The script exits 1 when a row fails.
#
# Most rows are tests of E59, E60, E61 and E66 that check exactly that row;
# `engine/work/tests/e63_test11.rs` holds the two that no card had (the
# schema, and the four commands of `profile-commit`). The flags that 19.2
# asks for are in the tests: every Codex row but the one of 5.8 rule 5 runs
# the replay agent with `--hub-ready --only-hub` (the wrapper of
# `common/codex_world.rs` also counts the starts and gives `--process <n>`),
# and an ACP chat is made with the model of the recording.
set -uo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
cd "$repo/engine" || exit 2

# row | package | test binary | test name
table='
Schema: every method and param key of codex/wire.rs is in the schema|pitwall-work|e63_test11|e63_schema_every_method_and_param_key_of_wire_is_in_the_schema
Schema: the check finds a key that is not a property|pitwall-work|e63_test11|e63_schema_a_key_that_is_not_a_property_is_found
Schema: no raw event in the thirteen recordings|pitwall-agent|e51_codex_decoder|e51_no_frame_of_the_thirteen_recordings_is_raw
Thread: text|pitwall-work|e59_codex|e59_a_thread_answers_with_the_command_line_of_5_1
Approval: command-approval, ALLOW_ONCE writes accept|pitwall-work|e59_codex|e59_an_approval_that_the_owner_allows
Approval: deny, DENY writes decline|pitwall-work|e59_codex|e59_an_approval_that_the_owner_denies
Approval: file-change holds the patch|pitwall-work|e59_codex|e59_the_approval_of_a_file_change_holds_its_patch
Interrupt: interrupt, then a second prompt|pitwall-work|e59_codex|e59_an_interrupt_and_the_next_turn_on_the_same_process
Resume: hub-resume after a restart|pitwall-work|e59_codex|e59_a_resume_after_a_restart_of_the_engine
Resume: resume (the first recording)|pitwall-work|e59_codex|e59_a_resume_of_the_first_recording
git commit: profile-commit, the flags of 5.7 and no sandbox|pitwall-work|e59_codex|e59_a_commit_in_a_worktree_with_the_profile_of_5_7
git commit: profile-commit, the four tool calls|pitwall-work|e63_test11|e63_profile_commit_runs_printf_add_commit_and_update_ref
git commit: commit-in-worktree, the approval path|pitwall-work|e59_codex|e59_a_commit_that_asks_with_its_reason
Hub: ready, the elicitation, mcp:pitwall|pitwall-work|e59_codex|e59_the_hub_and_the_mcp_question_as_an_approval
Server against the rule (5.8 rule 5), no --only-hub|pitwall-work|e59_codex|e59_a_server_that_starts_against_the_rule_stops_the_process
Names of the servers: config-read, the notice of 5.8 rule 4|pitwall-work|e59_codex|e59_a_server_name_that_cannot_be_turned_off_fails_the_start
Project config (5.10), Codex: refused, digest, one more byte, hooks.json|pitwall-work|e59_codex|e59_the_project_config_of_codex_is_refused_then_allowed_by_digest
Project config (5.10), Codex: a plain config.toml starts|pitwall-work|e59_codex|e59_a_plain_project_config_starts_and_one_more_file_does_not
Project config (5.10), Claude: each refused place|pitwall-work|e66_claude_config|e66_each_refused_place_starts_nothing
Project config (5.10), Claude: the plain set starts|pitwall-work|e66_claude_config|e66_a_plain_place_starts_with_no_notice
Project config (5.10), Claude: digest, one more byte, a new file|pitwall-work|e66_claude_config|e66_allowed_by_digest_then_one_more_byte_and_a_new_file
Project config (5.10), Claude: the live process is stopped|pitwall-work|e66_claude_config|e66_the_next_prompt_to_a_live_process_is_not_delivered
Project config (5.10), Claude: a write during a Codex turn|pitwall-work|e66_claude_config|e66_a_write_during_a_codex_turn_stops_the_idle_claude_process_at_its_end
Project config (5.10), OpenCode: plugin key, plugin file, plain|pitwall-work|e60_acp|e60_the_project_config_of_opencode_is_checked_before_any_program
ACP: text|pitwall-work|e60_acp|e60_text_answers_pong_with_the_process_of_7_1
ACP: permission-allow|pitwall-work|e60_acp|e60_permission_allow_runs_the_command
ACP: permission-deny|pitwall-work|e60_acp|e60_permission_deny_declines_and_ends_the_turn_with_no_text
ACP: permission-edit|pitwall-work|e60_acp|e60_permission_edit_answers_the_write_request_with_an_error
ACP: cancel keeps the text that came|pitwall-work|e60_acp|e60_cancel_keeps_the_text_that_came
ACP: hub-resume, mcpServers, then session/resume|pitwall-work|e60_acp|e60_hub_resume_then_a_resume_after_a_restart
'

# --- the runner (the same in test15.sh) --------------------------------
table="$(printf '%s\n' "$table" | sed '/^$/d')"
work="$(mktemp -d "${TMPDIR:-/tmp}/pw-test11.XXXXXX")"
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
    echo "test 11: FAILED"
    exit 1
fi
echo "test 11: $(wc -l < "$work/rows" | tr -d ' ') tests, all pass"
