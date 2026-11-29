#!/bin/bash
# Card E418, CONTRACTS-4.md section 20, items 1 and 2, by hand on the 14:
#
#   1. The owner adds Notion (https://mcp.notion.com/mcp) once in the app and
#      logs in there. A Claude chat lists its tools and calls one after one
#      card. (A Codex and an OpenCode chat: step 3, after part 5 and E417.)
#   2. Two switches of the tools panel turn off WebSearch and the Notion
#      search tool; the next process of the chat has neither.
#
#   tests/p4/done-mcp.sh                 steps 0 to 4, step 3 skipped
#   PART5=1 tests/p4/done-mcp.sh         step 3 too (Codex and OpenCode)
#
# The login runs in the app and the browser: this script never sees a token.
# Settings: see tests/p4/lib.sh.

source "$(dirname "$0")/lib.sh"

server="notion"
url="https://mcp.notion.com/mcp"

preflight
check "no access token in the log of the engine before the run" log_has_no_token

step 1 "Add Notion once, and log in (item 1)"
if [ -n "$(q "select server_id from mcp_server where name = '$server'")" ]; then
    echo "note  a server named $server is in the store already: this step checks it as it is"
    hands "In Bastion: Settings, Tools. The server $server must show Ready with its tools." \
          "If it says that it needs a login, click Log in and finish the login in the browser."
else
    hands "In Bastion on this Mac: Settings, Tools, Add server." \
          "  Name: $server   Kind: HTTP   URL: $url   Login: OAuth" \
          "  Organization: the one where you will make the chat of step 2." \
          "Click Add, then Log in. The browser opens Notion: allow Bastion, then come back to the app." \
          "Wait until the server shows Ready with its tools."
fi
sid="$(q "select server_id from mcp_server where name = '$server'")"
is_uuid "$sid" || fail "the store has no server named $server"
ok "the store holds the server $server ($sid)"
check "it is HTTP with OAuth, on, at $url" \
    test "$(q "select transport || ' ' || auth || ' ' || enabled || ' ' || url from mcp_server where server_id = '$sid'")" = "http oauth 1 $url"
check "it has a login issuer (the login finished)" test -n "$(q "select oauth_issuer from mcp_server where server_id = '$sid'")"
tools_stored() { test "$(q "select count(*) > 0 from mcp_tool where server_id = '$sid' and hub_name is not null")" = 1; }
wait_until "the tools of $server are in the store" "$wait_s" tools_stored
echo "      $(q "select count(*) from mcp_tool where server_id = '$sid' and hub_name is not null") tools offered"
# The contract's example is notion__search; the real name is whatever Notion lists.
hub="$(q "select hub_name from mcp_tool where server_id = '$sid' and substr(hub_name, 1, 8) = 'notion__' and instr(lower(hub_name), 'search') > 0 order by position limit 1")"
[ -n "$hub" ] || fail "no tool of $server has 'search' in its name"
ok "the search tool of the hub: $hub"
check "the secrets folder has mode 0700" test "$(stat -f %Lp "$root/state/secrets")" = 700
check "the secrets file has mode 0600 (its content is not read)" test "$(stat -f %Lp "$root/state/secrets/secrets.json")" = 600
check "no access token in the log of the engine" log_has_no_token

# One chat of <agent>: a card for the search tool, "Allow once", the call
# completes, and the journal holds one note hub_approval.
call_once() {
    local agent="$1" since n
    make_chat "$agent" \
        "Make a new $agent chat in a workspace of the organization of step 1." \
        "Open its tools panel: the tools of $server are there, and $hub is on."
    since="$(now_ms)"
    n="$(count_events "$chat" turn_completed)"
    hands "In that chat, send this prompt:" \
          "  Use the tool $hub of the MCP server bastion to search my Notion for \"Bastion\". Then say how many results it gave." \
          "A card \"$server: …\" shows. Click Allow once (not Always)."
    wait_until "a card for mcp__bastion__$hub" "$wait_s" chat_has "$chat" approval_requested "mcp__bastion__$hub"
    wait_until "the card is answered: allow once, by the owner" "$wait_s" chat_has "$chat" approval_resolved "allow_once by user"
    wait_until "the end of the turn" "$wait_s" turns_done "$chat" $((n + 1))
    check "the turn completed" last_turn_completed "$chat"
    check "one card in the chat, never two" test "$(count_events "$chat" approval_requested)" = 1
    check "the call of mcp__bastion__$hub completed" chat_has "$chat" item_completed "tool_call  mcp__bastion__$hub completed"
    check "the journal holds one note hub_approval for it" \
        test "$(journal notes "$chat" hub_approval "$since" | grep -c "\"server\": \"$server\"")" = 1
}

step 2 "A Claude chat lists the Notion tools and calls one after one card (item 1)"
call_once claude
claude_chat="$chat"

step 3 "A Codex chat and an OpenCode chat do the same (item 1, after part 5)"
if [ "${PART5:-}" = 1 ]; then
    call_once codex
    call_once opencode
else
    skip "step 3" "Codex and OpenCode get outside tools with card E417, after part 5. Run again with PART5=1 then."
fi

step 4 "Two switches turn off WebSearch and $hub (item 2)"
chat="$claude_chat"
org="$(org_of "$chat")"
ws="$(workspace_of "$chat")"
is_uuid "$org" && is_uuid "$ws" || fail "the chat $chat has no organization or workspace in the store"
hands "In the tools panel of the Claude chat of step 2, turn off two switches:" \
      "  WebSearch (a built-in tool) and $hub (a Notion tool)."
off() { test "$(q "select count(*) from tool_state where organization_id = '$org' and workspace_id in ('', '$ws') and key = '$1' and state = 'off'")" -ge 1; }
check "the store holds builtin:claude:WebSearch off" off "builtin:claude:WebSearch"
check "the store holds hub:$hub off" off "hub:$hub"
since="$(now_ms)"
n="$(count_events "$chat" turn_completed)"
hands "In the same chat, send this prompt:" \
      "  List the names of all your tools, one per line."
wait_until "the end of the turn" "$wait_s" turns_done "$chat" $((n + 1))
tools="$(journal init-tools "$chat" "$since" | tail -1)"
[ -n "$tools" ] || fail "no init frame of a new process in the journal since the switches (the process did not start again)"
ok "a new process started after the switches"
has_tool() { python3 -c 'import json, sys; sys.exit(0 if sys.argv[2] in json.loads(sys.argv[1]) else 1)' "$tools" "$1"; }
lacks_tool() { ! has_tool "$1"; }
check "its init frame has no WebSearch" lacks_tool WebSearch
check "its hub list has no mcp__bastion__$hub" lacks_tool "mcp__bastion__$hub"
check "its hub list still has mcp__bastion__workspace_info" has_tool mcp__bastion__workspace_info
echo "note  turn both switches on again in the tools panel when you want them back."

finish
