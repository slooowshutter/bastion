#!/usr/bin/env bash
# Pair a fresh simulator install, relaunch, then read Chief history over the real connection.
source "$(dirname "$0")/lib.sh"

p7_device
p7_build
p7_host_start
p7_fresh_install
p7_pair_new
p7_ui_start a4804_pairedChiefRequests HOST_NAME="$P7_HOST_NAME" PAIR_CODE="$P7_CODE"
p7_wait_mark launched 120
xcrun simctl openurl "$P7_UDID" "$P7_LINK" || fail "opening the pairing link"
p7_wait_mark waiting 90
device="$(p7_asker)"
[ -n "$device" ] || fail "the phone did not request pairing"
pw pair allow "$device" >/dev/null || fail "pair allow"
p7_mark allowed
p7_ui_wait
pw token list | grep -F "$device" | grep -qw key || fail "the phone did not keep its device key"
connections="$(grep -c "connection ready.*device=\"$device" "$P7_WORK/host.err")"
[ "$connections" -ge 2 ] || fail "the paired device did not reconnect"
