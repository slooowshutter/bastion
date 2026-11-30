#!/usr/bin/env bash
# CONTRACTS-7.md 16.1 rows 2 and 5: pairing with the link, against p7_host,
# then the key kept across a start of the app.
#   tests/p7/done-pair.sh
# Builds, installs the app fresh on the Simulator device "Bastion p7", and
# ends with one line: "done-pair: passed" or "done-pair: failed (...)".
source "$(dirname "$0")/lib.sh"

p7_device
p7_build
p7_host_start

# Row 2: the link opens the app, the screen asks, "Pair", "Click Allow on
# your Mac."; `pair list` shows the asker connected; `pair allow`.
p7_pair_with_link
p7_ui a718_simShowsWorkspaces WORKSPACE_ID="$P7_WORKSPACE_ID"

pw token list >"$P7_WORK/tokens.txt" || fail "token list"
grep "$P7_DEVICE_ID" "$P7_WORK/tokens.txt" | grep -qw key || fail "token list does not show $P7_DEVICE_ID as key: $(cat "$P7_WORK/tokens.txt")"

# The pinned host key of the phone is the host's: SHA-256 of `hostKey` in
# hosts.json of the app container equals the fingerprint of `doctor`.
data="$(xcrun simctl get_app_container "$P7_UDID" "$P7_BUNDLE" data)" || fail "get_app_container"
hosts="$data/Library/Application Support/Bastion/hosts.json"
[ -f "$hosts" ] || fail "no hosts.json in the app container"
pinned="$(/usr/bin/python3 -I - "$hosts" <<'PY'
import hashlib, json, sys
data = json.load(open(sys.argv[1]))
records = data if isinstance(data, list) else data.get("records", [])
keys = [r.get("hostKey") for r in records if r.get("hostKey")]
print(hashlib.sha256(bytes.fromhex(keys[0])).hexdigest() if len(keys) == 1 else "")
PY
)"
finger="$(pw doctor 2>/dev/null | sed -n 's/.*host-key.*fingerprint \([0-9a-f]*\).*/\1/p')"
[ -n "$pinned" ] && [ "$pinned" = "$finger" ] || fail "the pinned key ($pinned) is not the host key ($finger)"
say "the phone pins the host key $finger"

# Row 5: the app ends and starts again; p7_host prints a keyed connection
# of the same device for the new start.
count() { perl -pe 's/\e\[[0-9;]*m//g' "$P7_WORK/host.err" | grep -c "connection ready.*device=\"$P7_DEVICE_ID"; }
p7_ui_start a718_simKeyKeptAcrossLaunch WORKSPACE_ID="$P7_WORKSPACE_ID"
p7_wait_mark first-start 120
before="$(count)"
p7_wait_mark second-start 120
more_ready() { [ "$(count)" -gt "$before" ]; }
p7_until 30 "no new keyed connection of $P7_DEVICE_ID after the start" more_ready
p7_mark counted
p7_ui_wait
