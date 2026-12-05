#!/bin/bash
# Steering with the REAL agents (CONTRACTS-3.md section 18): a local engine
# on a temp root, one workspace, a Claude chat on haiku and a Codex chat. It
# costs a few cents of usage of the accounts that `claude` and `codex` are
# logged in with on this Mac. The lead runs it by hand: it is never in the
# gate.
#
#   tests/chat/smoke-steer-real.sh
#
# 1. Claude, during tool calls: a steered prompt goes into the turn that
#    runs. One turn, and its answer obeys the prompt.
# 2. Claude, during a long answer with no tool: the agent reads the steered
#    prompt in a turn of its own; a prompt that was queued meanwhile starts
#    only after that turn (18.6).
# 3. Codex, during commands: `turn/steer`, one turn that obeys it.
# Everything is in /tmp/pw-steer-smoke, removed at the end.
set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
top="/tmp/pw-steer-smoke"
root="$top/root"
engine=""
cleanup() {
    [ -z "$engine" ] || kill -TERM "$engine" 2>/dev/null || true
    sleep 1
    rm -rf "$top"
}
trap cleanup EXIT
cleanup

(cd "$repo/engine" && cargo build -q -p bastion-cli)
mkdir -p "$top/bin" "$root" "$top/home"
cp "$repo/engine/target/debug/bastiond" "$repo/engine/target/debug/bastion" "$top/bin/"
tool() { "$top/bin/bastion" --root "$root" "$@"; }
has() { grep "$@" > /dev/null; }
chat=""
fail() {
    echo "STEER SMOKE FAILED: $1"
    echo "--- the chat:"
    tool chat read "$chat" 2>&1 | cut -c1-200 | tail -40 || true
    echo "--- the log of the engine:"
    grep -v "bastion_net::conn" "$root/state/bastiond.log" | tail -25 | cut -c1-300 || true
    exit 1
}
wait_for() { # what, seconds, command...
    local what="$1" tries=$(( $2 * 5 ))
    shift 2
    until "$@" >/dev/null 2>&1; do
        tries=$((tries - 1))
        [ "$tries" -gt 0 ] || fail "$what did not happen in time"
        sleep 0.2
    done
}
turns_done() { [ "$(tool chat read "$chat" | grep -c turn_completed)" = "$1" ]; }
working() { tool chat read "$chat" | has "tool_call"; }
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

SHELL=/bin/sh "$top/bin/bastiond" --role local --root "$root" &
engine=$!
wait_for "the start of the engine" 20 tool term list
project="$(tool project open "$main")"
workspace="$(tool workspace create "$project")"
ready() { tool workspace list | has "^$workspace  *ready"; }
wait_for "a ready workspace" 30 ready

echo "--- 1. Claude: a steered prompt during tool calls"
chat="$(tool chat new "$workspace" --model haiku)"
tool chat send "$chat" "Use the Write tool three times, one call per message, to create a.txt, b.txt and c.txt, each holding its own letter. After the three writes, reply with one short line." > /dev/null
wait_for "the first tool call" 120 working
tool chat send "$chat" --steer "Also: end your final line with the word banana." > /dev/null
wait_for "the end of turn 1" 180 turns_done 1
tool chat read "$chat" | cut -c1-160
tool chat read "$chat" | grep "assistant_text" | tail -1 | has -i "banana" || fail "the answer does not obey the steered prompt"
[ "$(tool chat read "$chat" | grep -c turn_started)" = 1 ] || fail "the steered prompt made a turn of its own"
sleep 3
[ "$(tool chat read "$chat" | grep -c turn_completed)" = 1 ] || fail "a second turn came"

echo "--- 2. Claude: a steered prompt during a long answer, and a queued one"
chat="$(tool chat new "$workspace" --model haiku)"
tool chat send "$chat" "Count from 1 to 300. One number on each line. No other text." > /dev/null
started() { tool chat read "$chat" | has "turn_started"; }
wait_for "the start of the turn" 60 started
sleep 1.5
tool chat send "$chat" --steer "Reply with the single word: after" > /dev/null
tool chat send "$chat" "Reply with the single word: third" > /dev/null
wait_for "the three turns" 180 turns_done 3
tool chat read "$chat" | cut -c1-160
# Read once into a file: a `grep -m1` on a pipe would end the reader early,
# which `pipefail` takes as a failure.
tool chat read "$chat" > "$top/chat.txt"
third="$(grep -n "turn_started" "$top/chat.txt" | sed -n 3p | cut -d: -f1)"
answer_after="$(grep -n -i "assistant_text  *after" "$top/chat.txt" | sed -n 1p | cut -d: -f1)"
[ -n "$answer_after" ] && [ -n "$third" ] || fail "no answer 'after' or no third turn"
# The answer to the steered prompt comes before the queued prompt starts.
[ "$answer_after" -lt "$third" ] || fail "the queued prompt started before the agent read the steered one"

echo "--- 3. Codex: turn/steer during commands"
# The model of the recordings: the default of an account can be one that it may not use.
chat="$(tool chat new "$workspace" --agent codex --model gpt-5.6-luna)"
tool chat send "$chat" "Run these three shell commands one at a time, each in its own tool call: \`sleep 2; echo one\`, \`sleep 2; echo two\`, \`sleep 2; echo three\`. Then reply with one short line." > /dev/null
wait_for "the first command" 180 working
tool chat send "$chat" --steer "Also: end your final line with the word banana." > /dev/null
wait_for "the end of the Codex turn" 240 turns_done 1
tool chat read "$chat" | cut -c1-160
tool chat read "$chat" | grep "assistant_text" | tail -1 | has -i "banana" || fail "Codex did not obey the steered prompt"
[ "$(tool chat read "$chat" | grep -c turn_started)" = 1 ] || fail "the steered prompt made a Codex turn of its own"

echo "STEER SMOKE PASSED: Claude in a turn, Claude in a turn of its own with the queue waiting, and Codex"
