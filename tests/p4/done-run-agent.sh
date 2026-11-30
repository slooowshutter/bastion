#!/bin/bash
# Card E418, CONTRACTS-4.md section 20, item 4, by hand on the 14, after
# part 5: a Claude chat calls run_agent with OpenCode and a DeepSeek model;
# the nested chat shows in the app and its result comes back (section 13).
#
#   MODEL=<provider>/<deepseek model> tests/p4/done-run-agent.sh
#
# MODEL is the DeepSeek model of the owner's own OpenCode provider, as
# OpenCode names it (`opencode models` lists them). The provider and its key
# stay in OpenCode: this script never reads them.
# Settings: see tests/p4/lib.sh.

source "$(dirname "$0")/lib.sh"

model="${MODEL:-}"

preflight
step 0b "Part 5 is here"
have opencode || fail "no opencode on the PATH: this item needs part 5 and OpenCode"
ok "opencode is on the PATH"
[ -n "$model" ] || fail "set MODEL to the DeepSeek model of your OpenCode provider, for example MODEL=deepseek/deepseek-chat"
[[ "$model" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._/:-]+$ ]] || fail "MODEL is not <provider>/<model>"
ok "the model: $model"

step 1 "A Claude chat"
make_chat claude "Make a new Claude chat in a workspace of this Mac."
n="$(count_events "$chat" turn_completed)"

step 2 "It calls run_agent with OpenCode and $model (item 4)"
since="$(now_ms)"
hands "In that chat, send this prompt:" \
      "  Use the tool run_agent of the MCP server bastion with the agent opencode, the model $model and the task: What is 17 times 23? Reply with the number only. Then tell me its answer." \
      "A card \"Run another agent\" shows. Click Allow once."
wait_until "the card of run_agent" "$wait_s" chat_has "$chat" approval_requested "mcp__bastion__run_agent"
wait_until "the card is answered: allow once, by the owner" "$wait_s" chat_has "$chat" approval_resolved "allow_once by user"
nested_made() { test -n "$(q "select chat_id from chat where parent_chat_id = '$chat' limit 1")"; }
wait_until "the nested chat in the store" "$wait_s" nested_made
nested="$(q "select chat_id from chat where parent_chat_id = '$chat' order by created_ms desc limit 1")"
is_uuid "$nested" || fail "the nested chat has no ID"
ok "the nested chat: $nested"
check "its agent is opencode" test "$(q "select agent from chat where chat_id = '$nested'")" = opencode
check "its model is $model" test "$(q "select model from chat where chat_id = '$nested'")" = "$model"
check "the journal of the Claude chat holds the note nested_run" \
    test "$(journal notes "$chat" nested_run "$since" | grep -c "\"chat_id\": \"$nested\"")" = 1
check "the Claude chat shows the event nested_run" chat_has "$chat" nested_run "$nested"
wait_until "the end of the nested turn" "$wait_s" turns_done "$nested" 1
check "the nested turn completed" last_turn_completed "$nested"
wait_until "the end of the Claude turn" "$wait_s" turns_done "$chat" $((n + 1))
check "the call of run_agent completed with the answer 391" chat_has "$chat" item_completed "tool_call  mcp__bastion__run_agent completed.*391"
check "the Claude chat names the answer 391" chat_has "$chat" assistant_text "391"
check "the nested chat has usage rows of its own" test "$(q "select count(*) from usage_turn where chat_id = '$nested'")" -ge 1

step 3 "The nested chat in the app"
hands "In the app, open the nested chat (its title is the first line of the task)."
seen="$(ask "Does it show the task and the answer 391? (y/n)")"
[ "$seen" = y ] || fail "the owner did not see the nested chat as it should be"
ok "the owner saw the nested chat"

finish
