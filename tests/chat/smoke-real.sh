#!/bin/bash
# The first run of the REAL `claude` by the engine (CONTRACTS-3.md 6.2): a
# local engine on a temp root, one project, one workspace, one chat with the
# model haiku. It costs a few cents of usage of the account that `claude`
# is logged in with on this Mac (account a). The lead runs it by hand: it is
# never in the gate.
#
#   tests/chat/smoke-real.sh
#
# 1. A prompt with a one-word answer: the answer is in the chat.
# 2. A prompt that needs a tool: the question comes, `chat allow` answers
#    it, the file is written, and two checkpoints frame the turn.
# 3. The engine restarts. A third prompt goes on in the same session of the
#    agent (`--resume`): it knows the word of step 1.
# At the end it prints the usage rows. Everything is in /tmp/pw-chat-smoke,
# removed at the end.
set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
top="/tmp/pw-chat-smoke"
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
fail() {
    echo "CHAT SMOKE FAILED: $1"
    echo "--- the chat:"
    tool chat read "$chat" 2>&1 | cut -c1-300 | tail -40 || true
    echo "--- the log of the engine:"
    grep -v "pitwall_net::conn" "$root/state/pitwalld.log" | tail -25 | cut -c1-300 || true
    exit 1
}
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
tool doctor | grep -E "claude|chats" || true
project="$(tool project open "$main")"
workspace="$(tool workspace create "$project")"
ready() { tool workspace list | has "^$workspace  *ready"; }
wait_for "a ready workspace" 30 ready
chat="$(tool chat new "$workspace" --model haiku)"
turns_done() { [ "$(tool chat read "$chat" | grep -c turn_completed)" = "$1" ]; }

echo "--- 1. a one-word answer"
tool chat send "$chat" "Remember the word kiwi. Reply with the single word pong." > /dev/null
wait_for "the end of turn 1" 120 turns_done 1
tool chat read "$chat" | cut -c1-200
tool chat read "$chat" | has -i "pong" || fail "no pong in the chat"

echo "--- 2. a tool that needs the owner"
tool chat send "$chat" "Use the Write tool to create the file smoke.txt in the current folder with the text ok. Then reply done." > /dev/null
asked() { tool chat read "$chat" | has "approval_requested"; }
wait_for "the question of the agent" 120 asked
request="$(tool chat read "$chat" | grep approval_requested | tail -1 | grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | head -1)"
[ -n "$request" ] || fail "no request ID in: $(tool chat read "$chat" | grep approval_requested | tail -1)"
tool chat allow "$chat" "$request"
wait_for "the end of turn 2" 120 turns_done 2
tool chat read "$chat" | tail -14 | cut -c1-200
[ "$(cat "$root/w/$workspace/smoke.txt" 2>/dev/null | tr -d '\n')" = "ok" ] || fail "smoke.txt was not written"
tool checkpoint list "$workspace"
[ "$(tool checkpoint list "$workspace" | grep -c .)" -ge 1 ] || fail "no checkpoint"

echo "--- 3. the engine restarts, the chat goes on in the same session"
kill -TERM "$engine"
wait "$engine" || fail "the engine did not end with status 0"
start_engine
tool chat send "$chat" "Which word did I ask you to remember? Reply with that single word." > /dev/null
wait_for "the end of turn 3" 120 turns_done 3
tool chat read "$chat" | tail -8 | cut -c1-200
tool chat read "$chat" | tail -8 | has -i "kiwi" || fail "the agent does not know the word after the restart: no resume"

echo "--- the frames that the engine has no rule for"
tool chat raw "$chat" | cut -c1-160 | sort | uniq -c | sort -rn | head -20 || true
echo "--- usage rows (model, input_new, cache_read, cache_write, output, cost, status)"
sqlite3 -readonly "$root/state/pitwall.db" "select model, input_new, cache_read, cache_write, output, round(cost_reported_usd, 5), status from usage_turn order by ts_ms" || true
sqlite3 -readonly "$root/state/pitwall.db" "select 'total cost USD', round(sum(cost_reported_usd), 4) from usage_turn" || true
sqlite3 -readonly "$root/state/pitwall.db" "select 'tool calls', tool, status, approval from tool_call" || true
sqlite3 -readonly "$root/state/pitwall.db" "select 'limit', account, window, used_percent, status from limit_sample" || true
echo "CHAT SMOKE PASSED: an answer, an approved tool with checkpoints, and a resume after an engine restart"
