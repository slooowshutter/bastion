#!/usr/bin/env bash
# CONTRACTS-7.md 16.1 rows 3 and 4: pairing by typing the address and the
# code, against p7_host; a deny; a wrong code, more times than one address
# may try, which cannot end the offer; then the right code.
#   tests/p7/done-type.sh
# Ends with one line: "done-type: passed" or "done-type: failed (...)".
source "$(dirname "$0")/lib.sh"

p7_device
p7_build
p7_host_start
address="127.0.0.1:$P7_PORT"
# The code as a person may type it: lower case, with dashes (the reading rule).
lower() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }

# Row 3: typed, "Click Allow on your Mac.", `pair deny`: row 8 and "Start over".
p7_fresh_install
p7_pair_new
p7_ui_start a718_simTypesCode PAIR_ADDRESS="$address" PAIR_CODE="$(lower "$P7_CODE")" PAIR_EXPECT=deny
p7_wait_mark waiting 120
device="$(p7_asker)"
[ -n "$device" ] || fail "pair list shows no asker after the typed code"
pw pair deny "$device" >/dev/null || fail "pair deny"
p7_ui_wait


# Cancel on the waiting screen goes back to the first screen, and the host
# no longer has an asker.
p7_fresh_install
p7_pair_new
p7_ui a718_simTypesCode PAIR_ADDRESS="$address" PAIR_CODE="$(lower "$P7_CODE")" PAIR_EXPECT=cancel
# The canceling phone tells the host (4.6): the asker goes, or the offer ends with it.
no_asker() { pw pair list | grep -qE "no phone asks|No pairing offer"; }
p7_until 30 "after Cancel the host still has an asker: $(pw pair list)" no_asker

# 15.1 a718_simWaitsForAllow: the waiting screen with the minutes left;
# the host shows the asker connected.
p7_fresh_install
p7_pair_new
p7_ui_start a718_simWaitsForAllow PAIR_ADDRESS="$address" PAIR_CODE="$P7_CODE"
p7_wait_mark waiting 120
pw pair list | grep -q ", connected$" || fail "pair list does not show the waiting phone as connected: $(pw pair list)"
p7_mark checked
p7_ui_wait
pw pair end >/dev/null 2>&1

# Row 4: a code whose last character differs, PAIR_TRIES_PER_PEER_MAX + 1
# times from the one address of the Simulator: row 6 each time, and the
# offer stays with no asker (one address cannot end it, 4.3 step 8).
tries_max="$(sed -n 's/^pub const PAIR_TRIES_PER_PEER_MAX: u32 = \([0-9]*\);/\1/p' "$P7_REPO/engine/core/src/limits.rs")"
[ -n "$tries_max" ] || fail "PAIR_TRIES_PER_PEER_MAX not found in limits.rs"
p7_fresh_install
p7_pair_new
last="${P7_CODE: -1}"
other="$( [ "$last" = "2" ] && echo 3 || echo 2 )"
wrong="${P7_CODE%?}$other"
p7_ui a718_simTypesCode PAIR_ADDRESS="$address" PAIR_CODE="$(lower "$wrong")" PAIR_EXPECT=row6 PAIR_TRIES="$((tries_max + 1))"
pw pair list >"$P7_WORK/pair-list.txt" || fail "pair list"
grep -q "no phone asks" "$P7_WORK/pair-list.txt" || fail "after the wrong codes the offer is not there with no asker: $(cat "$P7_WORK/pair-list.txt")"


# Then the right code reaches "Click Allow on your Mac.".
p7_ui a718_simTypesCode PAIR_ADDRESS="$address" PAIR_CODE="$(lower "$P7_CODE")" PAIR_EXPECT=wait
[ -n "$(p7_asker)" ] || fail "pair list shows no asker after the right code"
pw pair end >/dev/null 2>&1
