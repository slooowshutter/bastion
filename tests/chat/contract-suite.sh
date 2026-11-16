#!/bin/bash
# The agent contract suite of P3.10 (ARCHITECTURE.md section 7.2): what the
# engine needs of the real `claude`, checked through the engine on a temp
# root. Run it on a new version of `claude` before it is pinned. It costs a
# few cents of usage of the account that `claude` is logged in with here
# (model haiku). Never in the gate.
#
#   tests/chat/contract-suite.sh [account]        default a
#   CASES="picture hub" tests/chat/contract-suite.sh   only these cases
#   (start, allow, deny, interrupt, model, picture, hub, resume, probe,
#   hub-outside)
#
# Cases: start and stream (transient deltas), --effort, allow, deny,
# interrupt, model change, a picture (upload, then the agent names its
# color), resume after an engine restart, the tool hub (the agent lists and
# calls workspace_info), a limit probe sample, and a tool of an outside MCP
# server through the hub (hub-outside, card E418; it stops and starts the
# engine to write the server and a tool state into the store).
set -euo pipefail

account="${1:-a}"
repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
top="/tmp/pw-contract"
root="$top/root"
engine=""
cleanup() {
    [ -z "$engine" ] || kill -TERM "$engine" 2>/dev/null || true
    sleep 1
    rm -rf "$top"
}
trap cleanup EXIT
cleanup

(cd "$repo/engine" && cargo build -q -p pitwall-cli)
mkdir -p "$top/bin" "$root" "$top/home"
cp "$repo/engine/target/debug/pitwalld" "$repo/engine/target/debug/pitwall" "$top/bin/"
tool() { "$top/bin/pitwall" --root "$root" "$@"; }
has() { grep "$@" > /dev/null; }
passed=()
fail() {
    echo "CONTRACT SUITE FAILED at: $1"
    echo "passed before it: ${passed[*]:-none}"
    echo "--- the chat:"
    tool chat read "$chat" 2>&1 | cut -c1-240 | tail -40 || true
    echo "--- the log of the engine:"
    grep -v "pitwall_net::conn" "$root/state/pitwalld.log" | tail -25 | cut -c1-300 || true
    exit 1
}
ok() { passed+=("$1"); echo "ok    $1"; }
chat=""
wait_for() { # what, seconds, command...
    local what="$1" tries=$(( $2 * 5 ))
    shift 2
    until "$@" >/dev/null 2>&1; do
        tries=$((tries - 1))
        [ "$tries" -gt 0 ] || fail "$what did not happen in time"
        sleep 0.2
    done
}
start_engine() {
    SHELL=/bin/sh "$top/bin/pitwalld" --role local --root "$root" &
    engine=$!
    wait_for "the start of the engine" 20 tool term list
}
quiet_git() { git -c user.name=test -c user.email=test@example.com -c init.defaultBranch=main "$@"; }
turns() { tool chat read "$chat" | grep -c turn_completed || true; }
turns_done() { [ "$(turns)" = "$1" ]; }
request_id() { tool chat read "$chat" | grep approval_requested | tail -1 | grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | head -1; }
asked() { [ "$(tool chat read "$chat" | grep -c approval_requested)" = "$1" ]; }

main="$top/home/demo"
mkdir -p "$main"
quiet_git init -q --bare "$top/demo.git"
quiet_git -C "$main" init -q
echo "# demo" > "$main/README.md"
quiet_git -C "$main" add .
quiet_git -C "$main" commit -q -m first
quiet_git -C "$main" remote add origin "$top/demo.git"
quiet_git -C "$main" push -q origin main

start_engine
claude --version
project="$(tool project open "$main")"
workspace="$(tool workspace create "$project")"
ready() { tool workspace list | has "^$workspace  *ready"; }
wait_for "a ready workspace" 30 ready
if [ "$account" != a ]; then
    org="$(sqlite3 "$root/state/pitwall.db" "select organization_id from project where project_id='$project'")"
    sqlite3 "$root/state/pitwall.db" "insert into agent_account values ('$(uuidgen | tr A-Z a-z)', '$org', 'claude', '$account', 1)"
fi
chat="$(tool chat new "$workspace" --model haiku --account "$account")"
n=0
want() { [ -z "${CASES:-}" ] || [[ " $CASES " == *" $1 "* ]]; }

if want start; then
# 1. Start, stream, effort. `chat read --follow` prints transient deltas as they come.
tool chat send "$chat" "Count from 1 to 30, one number on each line, nothing else." > /dev/null
n=$((n + 1)); wait_for "turn $n" 120 turns_done $n
tool chat read "$chat" | has "session_started" || fail "start: no session_started"
tool chat read "$chat" | grep assistant_text | has "30" || fail "stream: the answer is not there"
ok "start and answer"
fi

if want allow; then
# 2. Allow.
tool chat send "$chat" "Use the Write tool to create the file allowed.txt with the text yes. Then reply done." > /dev/null
wait_for "the question for Write" 120 asked 1
tool chat allow "$chat" "$(request_id)"
n=$((n + 1)); wait_for "turn $n" 120 turns_done $n
[ "$(cat "$root/w/$workspace/allowed.txt" 2>/dev/null | tr -d '\n')" = "yes" ] || fail "allow: the file was not written"
ok "allow"
fi

if want deny; then
# 3. Deny.
tool chat send "$chat" "Use the Write tool to create the file denied.txt with the text no. If you cannot, reply with the single word refused." > /dev/null
wait_for "the question for Write" 120 asked 2
tool chat deny "$chat" "$(request_id)" "Not now."
n=$((n + 1)); wait_for "turn $n" 120 turns_done $n
[ ! -e "$root/w/$workspace/denied.txt" ] || fail "deny: the file was written"
tool chat read "$chat" | grep "item_completed" | has -i "declined" || fail "deny: the tool call is not declined"
ok "deny"
fi

if want interrupt; then
# 4. Interrupt.
tool chat send "$chat" "Write a 2000-word essay about the history of clocks." > /dev/null
started() { tool chat read "$chat" | tail -3 | has "running\|item_"; }
wait_for "the start of the essay" 60 started
sleep 2
tool chat interrupt "$chat"
n=$((n + 1)); wait_for "turn $n" 60 turns_done $n
tool chat read "$chat" | grep turn_completed | tail -1 | has "interrupted" || fail "interrupt: the turn is not interrupted"
ok "interrupt"
fi

if want model; then
# 5. Model change, with the tool (update_chat).
if tool chat --help | has "Sets the model"; then
    tool chat model "$chat" sonnet
    tool chat send "$chat" "Reply with the single word ok." > /dev/null
    n=$((n + 1)); wait_for "turn $n" 120 turns_done $n
    tool chat read "$chat" | grep session_started | tail -1 | has -i "sonnet" || fail "model change: the session does not say sonnet"
    ok "model change"
else
    echo "skip  model change: the tool has no 'chat model' yet"
fi
fi

if want picture; then
# 6. A picture: upload, then ask for its color.
python3 - "$top/red.png" <<'PY'
import struct, sys, zlib
w = h = 64
raw = b"".join(b"\x00" + b"\xff\x00\x00" * w for _ in range(h))
def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
open(sys.argv[1], "wb").write(png)
PY
if tool chat send --help | has "attach"; then
    tool chat send "$chat" "What is the main color of the attached picture? Reply with one word." --attach "$top/red.png" > /dev/null
    n=$((n + 1)); wait_for "turn $n" 120 turns_done $n
    tool chat read "$chat" | grep assistant_text | tail -1 | has -i "red" || fail "picture: the agent did not see red"
    ls "$root/w/$workspace/.context/attachments/"*/red.png > /dev/null || fail "picture: not in .context/attachments"
    ok "picture"
else
    echo "skip  picture: the tool has no '--attach' yet"
fi
fi

if want hub; then
# 7. The tool hub.
tool chat send "$chat" "Call the tool workspace_info of the MCP server pitwall, then reply with the branch name that it gives, and nothing else." > /dev/null
n=$((n + 1)); wait_for "turn $n" 120 turns_done $n
tool chat read "$chat" | has "mcp__pitwall__workspace_info" || fail "hub: the agent did not call workspace_info"
tool chat read "$chat" | has "approval_requested.*workspace_info" && fail "hub: workspace_info asked the owner"
branch="$(git -C "$root/w/$workspace" branch --show-current)"
tool chat read "$chat" | grep assistant_text | tail -1 | has "$branch" || fail "hub: the answer does not name the branch $branch"
ok "tool hub"
fi

if want resume; then
# 8. Resume after an engine restart.
tool chat send "$chat" "Remember the word kiwi. Reply with the single word pong." > /dev/null
n=$((n + 1)); wait_for "turn $n" 120 turns_done $n
kill -TERM "$engine"; wait "$engine" || fail "the engine did not end with status 0"
start_engine
tool chat send "$chat" "Which word did I ask you to remember? Reply with that single word." > /dev/null
n=$((n + 1)); wait_for "turn $n" 120 turns_done $n
tool chat read "$chat" | grep assistant_text | tail -1 | has -i "kiwi" || fail "resume: the agent forgot the word"
ok "resume"
fi

if want probe; then
# 9. The limit probe wrote samples.
tool limits | has "probe" && ok "limit probe" || echo "warn  limit probe: no sample (the usage service may not answer now: see tests/fixtures/limit-probe)"
fi

if want hub-outside; then
# 10. A tool of an outside server through the hub (CONTRACTS-4.md sections
# 5, 9 and 20 item 1; card E418): the server echo of tests/p4/echo_mcp.py
# over stdio, its tool say as mcp__pitwall__echo__say. The device cli cannot
# answer an engine question ("Use the app."), so: (a) the state "on" gives
# one card and nothing runs without an answer; (b) the state "always", the
# row that the owner's "Always" writes, runs the tool once with no card.
echo "skip  hub-outside of Codex and OpenCode: their suites come with part 5, and their chats get outside tools with card E417"
echo_log="$top/echo.log"
db="$root/state/pitwall.db"
calls() { if [ -f "$echo_log" ]; then grep -c '"tools/call"' "$echo_log" || true; else echo 0; fi; }
lists() { if [ -f "$echo_log" ]; then grep -c '"tools/list"' "$echo_log" || true; else echo 0; fi; }
cards() { tool chat read "$chat" | grep -c approval_requested || true; }
stop_engine() { kill -TERM "$engine"; wait "$engine" || fail "the engine did not end with status 0"; engine=""; }
org="$(sqlite3 "$db" "select p.organization_id from workspace w join project p on p.project_id = w.project_id where w.workspace_id = '$workspace'")"
stop_engine
sqlite3 "$db" "insert into mcp_server (server_id, name, transport, command, auth, enabled, created_ms) values ('$(uuidgen | tr A-Z a-z)', 'echo', 'stdio', json_array('$(command -v python3)', '$repo/tests/p4/echo_mcp.py', '--log', '$echo_log'), 'none', 1, $(date +%s)000)"
start_engine
listed() { [ "$(lists)" -ge "$1" ]; }
wait_for "the tools of the server echo" 30 listed 1
# The server logs tools/list before it answers, and the engine writes the
# rows after the answer: the store is asked until they are there.
stored() { [ "$(sqlite3 "$db" "select hub_name from mcp_tool where tool = 'say'")" = "echo__say" ]; }
wait_for "hub-outside: echo__say in the store" 30 stored
# (a)
before="$(cards)"
tool chat send "$chat" "Call the tool echo__say of the MCP server pitwall with the text quince-41. Then reply with what it answered, and nothing else." > /dev/null
hub_card() { tool chat read "$chat" | grep approval_requested | has "mcp__pitwall__echo__say"; }
wait_for "the card of echo__say" 120 hub_card
sleep 3
[ "$(cards)" = $((before + 1)) ] || fail "hub-outside: not one card for one call ($(( $(cards) - before )))"
req="$(tool chat read "$chat" | grep approval_requested | grep "mcp__pitwall__echo__say" | tail -1 | grep -oE 'hub-[0-9a-f-]{36}' | head -1)"
[ -n "$req" ] || fail "hub-outside: the card is not a question of the engine (no hub- request ID)"
refused="$(tool chat allow "$chat" "$req" 2>&1 || true)"
printf '%s\n' "$refused" | has "Use the app." || fail "hub-outside: the device cli answered an engine question"
[ "$(calls)" = 0 ] || fail "hub-outside: the tool ran with no answer"
tool chat interrupt "$chat"
n=$((n + 1)); wait_for "turn $n" 60 turns_done $n
tool chat read "$chat" | grep approval_resolved | grep "$req" | has "cancelled" || fail "hub-outside: the card was not cancelled at the interrupt"
[ "$(calls)" = 0 ] || fail "hub-outside: the tool ran after the interrupt"
ok "hub-outside: one card, and no run without the owner"
# (b)
stop_engine
sqlite3 "$db" "insert or replace into tool_state (organization_id, workspace_id, key, state, changed_ms) values ('$org', '', 'hub:echo__say', 'always', $(date +%s)000)"
start_engine
wait_for "the server echo again after the restart" 30 listed 2
before="$(cards)"
tool chat send "$chat" "Call the tool echo__say of the MCP server pitwall with the text quince-42. Then reply with what it answered, and nothing else." > /dev/null
n=$((n + 1)); wait_for "turn $n" 120 turns_done $n
[ "$(cards)" = "$before" ] || fail "hub-outside: a card came for a tool that is always allowed"
tool chat read "$chat" | grep item_completed | has "tool_call  mcp__pitwall__echo__say completed.*quince-42" || fail "hub-outside: the call of echo__say did not complete with its text"
[ "$(calls)" = 1 ] || fail "hub-outside: the server got $(calls) calls, not 1"
grep '"tools/call"' "$echo_log" | has -E '"name": ?"say"' || fail "hub-outside: the server did not get its own tool name"
tool chat read "$chat" | grep assistant_text | tail -1 | has "quince-42" || fail "hub-outside: the answer does not hold quince-42"
ok "hub-outside: the tool of an outside server ran once through the hub"
fi

echo "--- frames with no rule (raw):"
tool chat raw "$chat" | awk '{print $2}' | sort | uniq -c | sort -rn | head -10 || true
sqlite3 -readonly "$root/state/pitwall.db" "select 'total cost USD', round(sum(cost_reported_usd), 4) from usage_turn" || true
echo "CONTRACT SUITE PASSED: ${passed[*]}"
