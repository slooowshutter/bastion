#!/bin/bash
# Part 14 with the REAL agents (CONTRACTS-14.md 10.3, card E1403): one chat
# that goes Claude Code, Codex, OpenCode, Codex, Claude Code. A local engine
# on a temp root, as smoke-real.sh. It costs a few cents of the accounts that
# `claude` and `codex` are logged in with on this Mac (account a), and uses a
# free model of OpenCode. The lead runs it by hand: it is never in the gate.
#
#   tests/chat/swap-real.sh
#   CODEX_MODEL=gpt-5.5 OPENCODE_MODEL=opencode/deepseek-v4.1-flash-free tests/chat/swap-real.sh
#   SKIP_CODEX=1 tests/chat/swap-real.sh     Claude Code, OpenCode, Claude Code only
#   SKIP_OPENCODE=1 tests/chat/swap-real.sh  Claude Code, Codex, Claude Code, Codex only
#
# Each agent is asked what earlier agents were told, so an answer holds the
# words only when the handoff (an agent new to the chat) or its own session
# (an agent that comes back) carried them. The last Claude Code turn must run
# in the native session of the first.
set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
top="/tmp/pw-swap-real"
root="$top/root"
engine=""
claude_model="${CLAUDE_MODEL:-haiku}"
codex_model="${CODEX_MODEL-}"
opencode_model="${OPENCODE_MODEL:-opencode/deepseek-v4.1-flash-free}"
cleanup() {
    [ -z "$engine" ] || kill -TERM "$engine" 2>/dev/null || true
    sleep 1
    [ -n "${KEEP:-}" ] || rm -rf "$top"
}
trap cleanup EXIT
rm -rf "$top"

# NO_BUILD=1: the binaries are in engine/target/debug already (a run on another Mac).
[ -n "${NO_BUILD:-}" ] || (cd "$repo/engine" && cargo build -q -p pitwall-cli)
mkdir -p "$top/bin" "$root" "$top/home"
cp "$repo/engine/target/debug/pitwalld" "$repo/engine/target/debug/pitwall" "$top/bin/"
tool() { "$top/bin/pitwall" --root "$root" "$@"; }
has() { grep "$@" > /dev/null; }
fail() {
    echo "SWAP REAL FAILED: $1"
    echo "--- the chat:"
    tool chat read "$chat" 2>&1 | cut -c1-300 | tail -60 || true
    echo "--- the log of the engine:"
    grep -v "pitwall_net::conn" "$root/state/pitwalld.log" | tail -30 | cut -c1-300 || true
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
db() { sqlite3 -readonly "$root/state/pitwall.db" "$@"; }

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
project="$(tool project open "$main")"
workspace="$(tool workspace create "$project")"
ready() { tool workspace list | has "^$workspace  *ready"; }
wait_for "a ready workspace" 30 ready
chat="$(tool chat new "$workspace" --model "$claude_model")"
turns_done() { [ "$(tool chat read "$chat" | grep -c turn_completed)" = "$1" ]; }
# The lines of the chat from the newest turn_started on.
last_turn() { tool chat read "$chat" | awk '/turn_started/ { buf = "" } { buf = buf $0 "\n" } END { printf "%s", buf }'; }
turn() { # number, agent, prompt, words that the answer must hold...
    local n="$1" agent="$2" prompt="$3"
    shift 3
    echo "--- turn $n: $agent"
    tool chat send "$chat" "$prompt" > /dev/null
    wait_for "the end of turn $n ($agent)" 240 turns_done "$n"
    last_turn | grep -E "assistant|item_completed|turn_completed|notice" | cut -c1-220
    last_turn | has "turn_completed  *completed" || fail "turn $n ($agent) did not complete"
    # Only the agent's answer counts: the prompt itself can hold the word.
    for word in "$@"; do
        last_turn | grep assistant_text | has -i "$word" || fail "turn $n ($agent) does not know the word $word"
    done
}
switch() { # agent, model
    echo "--- the chat goes on with $1 ($2)"
    tool chat agent "$chat" "$1" --model "$2" > /dev/null
    # An idle process is stopped first; the change runs when it has ended (2.1 rule 6).
    changed() { [ "$(db "select agent || '|' || next_agent from chat where chat_id = '$chat'")" = "$1|" ]; }
    wait_for "the change to $1" 30 changed "$1"
}

turn 1 claude "Remember the word kiwi. Reply with the single word OK." OK
claude_session="$(db "select native_session_id from chat where chat_id = '$chat'")"
[ -n "$claude_session" ] || fail "no native session of Claude Code after turn 1"

if [ -n "${SKIP_OPENCODE:-}" ]; then
    # OpenCode not installed on this Mac: Claude Code, Codex, Claude Code, Codex.
    # Each agent leaves the chat and comes back to its own session once.
    switch codex "$codex_model"
    turn 2 codex "Which word was I asked to remember earlier in this chat? Reply with that single word. Then remember the word maple." kiwi
    codex_session="$(db "select native_session_id from chat where chat_id = '$chat'")"
    switch claude "$claude_model"
    turn 3 claude "What is the newest word that I asked to be remembered in this chat? Reply with that single word only. Then remember the word cobalt." maple
    [ "$(db "select native_session_id from chat where chat_id = '$chat'")" = "$claude_session" ] || fail "Claude Code did not come back to its own session"
    switch codex "$codex_model"
    turn 4 codex "What is the newest word that I asked to be remembered in this chat? Reply with that single word only." cobalt
    [ "$(db "select native_session_id from chat where chat_id = '$chat'")" = "$codex_session" ] || fail "Codex did not come back to its own session"
    db "select turn_no, agent, agent_kind from chat_turn where chat_id = '$chat' order by turn_no"
    ls -l "$root"/w/*/.context/handoff/ 2>/dev/null || true
    db "select agent, model, count(*), round(sum(cost_reported_usd), 5) from usage_turn where chat_id = '$chat' group by agent, model" || true
    echo "SWAP REAL PASSED (no OpenCode): Claude Code, Codex, Claude Code, Codex in one chat; each answer held the words; both came back to their own sessions"
    exit 0
fi

if [ -n "${SKIP_CODEX:-}" ]; then
    # Codex not usable on this Mac (its account has no model): the same checks
    # with Claude Code, OpenCode, Claude Code.
    switch opencode "$opencode_model"
    turn 2 opencode "Which word was I asked to remember earlier in this chat? Reply with that single word. Then remember the word maple." kiwi
    switch claude "$claude_model"
    turn 3 claude "What is the newest word that I asked to be remembered in this chat? Reply with that single word only." maple
    [ "$(db "select native_session_id from chat where chat_id = '$chat'")" = "$claude_session" ] || fail "Claude Code did not come back to its own session"
    db "select turn_no, agent, agent_kind from chat_turn where chat_id = '$chat' order by turn_no"
    ls -l "$root"/w/*/.context/handoff/ 2>/dev/null || true
    echo "SWAP REAL PASSED (no Codex): Claude Code, OpenCode, Claude Code in one chat; each answer held the words; Claude Code came back to its own session"
    exit 0
fi

switch codex "$codex_model"
turn 2 codex "Which word was I asked to remember earlier in this chat? Reply with that single word. Then remember the word maple." kiwi
codex_session="$(db "select native_session_id from chat where chat_id = '$chat'")"

switch opencode "$opencode_model"
turn 3 opencode "Which two words was I asked to remember earlier in this chat? Reply with both words. Then remember the word cobalt." kiwi maple

switch codex "$codex_model"
turn 4 codex "Which was the last word that I asked to remember in this chat? Reply with that single word." cobalt
[ "$(db "select native_session_id from chat where chat_id = '$chat'")" = "$codex_session" ] || fail "Codex did not come back to its own session"

switch claude "$claude_model"
turn 5 claude "Which words was I asked to remember after your first reply in this chat? Reply with them." maple cobalt
[ "$(db "select native_session_id from chat where chat_id = '$chat'")" = "$claude_session" ] || fail "Claude Code did not come back to its own session"

echo "--- the handoff files"
ls -l "$root"/w/*/.context/handoff/ 2>/dev/null || ls -lR "$root/w" | grep -A3 handoff || true
echo "--- the rows of chat_session and the agents of the turns"
db "select agent, account, model, native_session_id <> '', last_turn_id from chat_session where chat_id = '$chat'"
db "select turn_no, agent, agent_kind from chat_turn where chat_id = '$chat' order by turn_no"
echo "--- usage by agent"
db "select agent, model, count(*), round(sum(cost_reported_usd), 5) from usage_turn where chat_id = '$chat' group by agent, model" || true
echo "SWAP REAL PASSED: Claude Code, Codex, OpenCode, Codex, Claude Code in one chat; each answer held the words; Codex and Claude Code came back to their own sessions"
