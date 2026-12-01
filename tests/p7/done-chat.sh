#!/usr/bin/env bash
# CONTRACTS-7.md 16.1 rows 7, 8, 9, 11 and 12, against p7_host, on a phone
# that pairs first (with the link): older events load; read the chat, send
# "hello", "Needs you" and "Working" on the list, "Allow once"; a terminal
# typed on the phone and seen by the host, with no size change but "Fit to
# this phone", which gives the phone's size; a local notification answered
# with "Allow"; the background past the keep and back ("Catching up…"); the
# host stopped (its row and "Try again") and back.
#   tests/p7/done-chat.sh
# Ends with one line: "done-chat: passed" or "done-chat: failed (...)".
source "$(dirname "$0")/lib.sh"

p7_device
p7_build
# The stand-in asks after 4 s: room to see "Working" and to reach the home screen.
p7_host_start 4000
p7_pair_with_link

# The events of the chat (`chat read`) and the approvals resolved in them.
# A line reads "approval_resolved  <request>  allow_once by user".
resolved() { pw chat read "$P7_CHAT_ID" | grep -c "approval_resolved .* $1 by user"; }
count() { pw chat read "$P7_CHAT_ID" | grep -c "$1"; }
last_request() { pw chat read "$P7_CHAT_ID" | awk '$2 == "approval_requested" {r = $3} END {print r}'; }


# Rows 7 and 8.
p7_ui_start a718_simChat WORKSPACE_ID="$P7_WORKSPACE_ID"
p7_wait_mark allowed 240
allowed_once() { [ "$(resolved allow_once)" -ge 1 ]; }
p7_until 20 "chat read shows no approval_resolved allow_once by user" allowed_once
pw chat read "$P7_CHAT_ID" | grep -q "hello" || fail "chat read does not show the prompt hello"
p7_wait_mark stopped 120
pw chat read "$P7_CHAT_ID" >"$P7_WORK/chat-after-stop.txt"
grep -q "stop this one" "$P7_WORK/chat-after-stop.txt" || fail "chat read does not show the second prompt"
# The stand-in replays a recording with no interrupt in it, so it does not
# end its turn on `interrupt_chat`: the stop is tapped, and only the phone's
# side is checked (the button leaves). The fixture test checks the rest.
p7_mark checked
p7_ui_wait
say "row 7: approval_resolved ALLOW_ONCE by USER; row 8: Working, Needs you, the stop button"
# The stand-in does not stop on the interrupt: its approval may still wait.
# The host denies it, so that the chat is idle (no "working" dot that pulses
# on every screen of the next tests).
pw chat deny "$P7_CHAT_ID" "$(last_request)" >/dev/null 2>&1
chat_idle() { pw chat list | awk -v id="$P7_CHAT_ID" '$1 == id {print $2}' | grep -qE '^(idle|exited)$'; }
p7_until 60 "the chat did not become idle after the stop" chat_idle

# Row 9: a terminal of the host on the phone.
term_id="$(pw term open --workspace "$P7_WORKSPACE_ID")" || fail "term open"
# A plain shell with a neutral prompt and title, so that no name of the
# user or of the Mac shows on the phone or in a screenshot.
pw term input "$term_id" "exec env -i HOME=\"\$HOME\" PATH=/usr/bin:/bin TERM=xterm-256color PS1='$ ' /bin/sh" >/dev/null || fail "term input"
pw term input "$term_id" "printf '\\033]0;sh\\007'; clear" >/dev/null || fail "term input"
size() { pw term list | awk -v id="$term_id" '$1 == id {print $3}'; }
start_size="$(size)"
[ -n "$start_size" ] || fail "term list does not show $term_id"
p7_ui_start a718_simTerminal WORKSPACE_ID="$P7_WORKSPACE_ID" TERMINAL_ID="$term_id"
p7_wait_mark gestures 180
[ "$(size)" = "$start_size" ] || fail "a pinch or a double tap changed the size: $start_size to $(size)"
p7_mark unchanged
p7_wait_mark fit 60
phone_size="$(cat "$P7_SYNC/fit")"
[ -n "$phone_size" ] && [ "$phone_size" != "$start_size" ] || fail "the phone shows no new size after Fit ($phone_size)"
host_is_phone() { [ "$(size)" = "$phone_size" ]; }
p7_until 20 "after Fit the host's size $(size) is not the phone's $phone_size" host_is_phone
fit_size="$(size)"
p7_mark sized
p7_wait_mark typed 240
p7_until 20 "term read does not show the line hi typed on the phone" sh -c "'$P7_TOOL' --root '$P7_ROOT' term read '$term_id' | grep -qx 'hi *'"
[ "$(size)" = "$fit_size" ] || fail "typing or the keyboard changed the size: $fit_size to $(size)"
p7_mark checked
p7_ui_wait
say "row 9: $start_size kept after the gestures; $fit_size after Fit, the phone's own; typed hi reached the host with no size change"

# Row 12: a local notification of the approval, answered from the home
# screen with "Allow" (the input holds `command` and `description`, which
# gives both buttons by the rule of 7.6 as the lead set it in round two).
before="$(resolved allow_once)"
p7_ui_start a718_simLocalApprovalNotification WORKSPACE_ID="$P7_WORKSPACE_ID" NOTIFY_BODY="Bash: echo bastion-p7" NOTIFY_ACTION=Allow
p7_wait_mark answered 180
answered() { [ "$(resolved allow_once)" -gt "$before" ]; }
p7_until 30 "chat read shows no new approval_resolved allow_once by user after the notification" answered
p7_ui_wait
say "row 12: the notification Bash: echo bastion-p7, Allow, approval_resolved allow_once by user"

# Row 11: the background past PHONE_BACKGROUND_KEEP (the host logs the
# close), a change on the host meanwhile, and back: "Catching up…", then
# the current state. The host then denies the approval that came meanwhile.
closed() { perl -pe 's/\e\[[0-9;]*m//g' "$P7_WORK/host.err" | grep -c 'connection closed peer="127.0.0.1'; }
p7_ui_start a718_simBackgroundAndBack WORKSPACE_ID="$P7_WORKSPACE_ID" PROMPT="p7-while-away"
p7_wait_mark home 120
before="$(closed)"
more_closed() { [ "$(closed)" -gt "$before" ]; }
p7_until 60 "the app kept its connection in the background past PHONE_BACKGROUND_KEEP" more_closed
asked_before="$(count approval_requested)"
pw chat send "$P7_CHAT_ID" "p7-while-away" >/dev/null || fail "chat send"
asked() { [ "$(count approval_requested)" -gt "$asked_before" ]; }
p7_until 30 "no approval asked while the phone was away" asked
p7_mark changed
p7_wait_mark back 120
p7_ui_wait
pw chat deny "$P7_CHAT_ID" "$(last_request)" >/dev/null || fail "chat deny"
say "row 11: closed after the keep, Catching up on return, then the current state"

# Older events: two turns more than a reset sends (SESSION_REPLAY_TURNS), made
# from the host, each with its approval allowed there. Last of the chat
# tests: the stand-in replays one recording, so every turn after the first
# reuses the IDs of its items, and the phone puts a later approval card at
# the place of the first item of that ID.
turns="$(sed -n 's/^pub const SESSION_REPLAY_TURNS: u32 = \([0-9]*\);/\1/p' "$P7_REPO/engine/core/src/limits.rs")"
[ -n "$turns" ] || fail "SESSION_REPLAY_TURNS not found in limits.rs"
say "making $((turns + 2)) turns on the host"
for n in $(seq -w 1 $((turns + 2))); do
    done_before="$(count turn_completed)"
    asked_before="$(count approval_requested)"
    pw chat send "$P7_CHAT_ID" "p7-older-$n" >/dev/null || fail "chat send"
    asked() { [ "$(count approval_requested)" -gt "$asked_before" ]; }
    p7_until 30 "turn $n: no approval asked" asked
    pw chat allow "$P7_CHAT_ID" "$(last_request)" >/dev/null || fail "chat allow"
    ended() { [ "$(count turn_completed)" -gt "$done_before" ]; }
    p7_until 30 "turn $n did not end" ended
done
p7_ui a718_simOlderEvents WORKSPACE_ID="$P7_WORKSPACE_ID" OLDEST="p7-older-$(seq -w 1 $((turns + 2)) | head -1)"
say "older events: the first of $((turns + 2)) turns loaded on the phone"

# The host stops: the row of the host with "Try again"; the host comes back
# on the same port, and "Try again" brings the workspaces back.
p7_ui_start a718_simHostRow WORKSPACE_ID="$P7_WORKSPACE_ID"
p7_wait_mark ready 120
p7_host_stop
p7_mark stopped
p7_wait_mark row 120
p7_host_restart
p7_mark started
p7_ui_wait
say "host row: shown while p7_host was stopped, gone after Try again"
