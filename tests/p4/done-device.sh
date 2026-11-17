#!/bin/bash
# Card E418, CONTRACTS-4.md section 20, item 5, by hand: an agent on the 14
# runs `hostname` on the 16 after the card on the 16 (section 14). Run it on
# the 14 (the host); the owner's hands are on the 16.
#
#   tests/p4/done-device.sh
#
# The script asks for the output of `hostname` on the 16, typed by the
# owner, and checks that the result of the call holds it.
# Settings: see tests/p4/lib.sh.

source "$(dirname "$0")/lib.sh"

preflight
echo "this host: $(hostname)"

step 1 "The device tool on the 16, once"
hands "On the 16, in Pitwall: Settings, Device tool. Turn the switch on for the host $(hostname)." \
      "Keep Pitwall open on the 16."
device="$(q "select name from device_tool order by paired_ms desc limit 1")"
[ -n "$device" ] || fail "the store of this host has no device of the device tool"
ok "the store holds the device $device"
check "the device held its device stream (seen_ms is set)" test "$(q "select seen_ms > 0 from device_tool order by paired_ms desc limit 1")" = 1
other="$(ask "Type the output of the command hostname on the 16, then Return:")"
[ -n "$other" ] || fail "no hostname of the 16"
[ "$other" != "$(hostname)" ] || fail "that is the name of this host, not of the 16"

step 2 "A Claude chat on the 14 runs hostname on the 16 (item 5)"
make_chat claude "On the 14, make a new Claude chat in a workspace of this host."
n="$(count_events "$chat" turn_completed)"
hands "In that chat, send this prompt:" \
      "  Use the tool device_run of the MCP server pitwall to run the command hostname on the device $device. Reply with its output only." \
      "Then, on the 16: a card shows. Click Run once (it is off for a moment after it shows)."
wait_until "the end of the turn" "$wait_s" turns_done "$chat" $((n + 1))
check "the turn completed" last_turn_completed "$chat"
# With "Always" on and hostname in its allow list, the 16 answers
# ALLOWED_BY_LIST with no card, and the result text is the same (14.4 rule 6,
# 14.7). The line of the host for the answer (14.3 rule 9) says which.
answered_run_once() {
    grep 'device_run: the device answered' "$engine_log" | grep -F "chat=$1" | tail -1 | grep 'decision=RunOnce' > /dev/null
}
check "the log of the engine is here ($engine_log)" test -f "$engine_log"
check "the 16 answered Run once on its card, not by its allow list" answered_run_once "$chat"
check "no card in the chat on the 14: the question was on the 16" test "$(count_events "$chat" approval_requested)" = 0
check "the call of device_run completed" chat_has "$chat" item_completed "tool_call  mcp__pitwall__device_run completed"
check "its result says exit code 0" chat_has "$chat" item_completed "mcp__pitwall__device_run completed.*exit code 0"
check "its result holds the name of the 16 ($other)" chat_has "$chat" item_completed "mcp__pitwall__device_run completed.*$other"

finish
