#!/bin/bash
# Card E418, CONTRACTS-4.md section 20, item 3, by hand on the 14: the owner
# makes a sub-agent "quick" on the model haiku in the editor; a Claude chat
# on sonnet uses it, and its turn has a row of usage_turn whose model holds
# "haiku" (12.3), beside the row of the chat's model.
#
#   tests/p4/done-subagent.sh
#
# Settings: see tests/p4/lib.sh.

source "$(dirname "$0")/lib.sh"

name="quick"

preflight

step 1 "The sub-agent quick on haiku, in the editor"
hands "In Pitwall: Settings, Sub-agents (the editor). New sub-agent:" \
      "  Name: $name   Agent: Claude   Model: haiku" \
      "  Description: Lists the files of the workspace quickly." \
      "  Prompt: List the files of the current folder with the Glob or Bash tool, and give the list." \
      "  Organization: the one where you will make the chat of step 2. Save."
row="$(q "select subagent_id || ' ' || organization_id from subagent where name = '$name' and family = 'claude' order by updated_ms desc limit 1")"
[ -n "$row" ] || fail "the store has no Claude sub-agent named $name"
subagent_org="${row#* }"
ok "the store holds the sub-agent $name (${row%% *})"
check "its model holds haiku" test "$(q "select instr(lower(model), 'haiku') > 0 from subagent where subagent_id = '${row%% *}'")" = 1

step 2 "A Claude chat on sonnet"
make_chat claude \
    "Make a new Claude chat in a workspace of the same organization." \
    "Pick the model sonnet for it in the model menu of the chat."
check "the chat is in the organization of the sub-agent" test "$(org_of "$chat")" = "$subagent_org"
check "the model of the chat holds sonnet" test "$(q "select instr(lower(model), 'sonnet') > 0 from chat where chat_id = '$chat'")" = 1

step 3 "The chat uses the sub-agent, and its turn runs on haiku (item 3)"
n="$(count_events "$chat" turn_completed)"
hands "In that chat, send this prompt:" \
      "  Use the quick agent to list the files"
wait_until "the end of the turn" "$wait_s" turns_done "$chat" $((n + 1))
check "the turn completed" last_turn_completed "$chat"
check "the agent called a sub-agent (a Task or Agent tool call)" chat_has "$chat" item_completed "tool_call  (Task|Agent) "
turn="$(q "select turn_id from usage_turn where chat_id = '$chat' order by ts_ms desc limit 1")"
[ -n "$turn" ] || fail "no row of usage_turn for the chat"
echo "      the models of the turn: $(q "select group_concat(model, ', ') from usage_turn where chat_id = '$chat' and turn_id = '$turn'")"
check "a row of usage_turn of that turn has a model that holds haiku" \
    test "$(q "select count(*) from usage_turn where chat_id = '$chat' and turn_id = '$turn' and instr(lower(model), 'haiku') > 0")" -ge 1
check "a row of the same turn has the chat's model (sonnet)" \
    test "$(q "select count(*) from usage_turn where chat_id = '$chat' and turn_id = '$turn' and instr(lower(model), 'sonnet') > 0")" -ge 1

finish
