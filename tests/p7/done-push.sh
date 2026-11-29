#!/usr/bin/env bash
# CONTRACTS-7.md 16.1 row 13: a push of an approval to a phone whose app is
# in the background past PHONE_BACKGROUND_KEEP, answered with its one button
# "Deny". The push is `tests/fixtures/push/approval.apns` with the live host,
# chat and request IDs, delivered by `xcrun simctl push` (no Apple account).
#   tests/p7/done-push.sh
# Ends with one line: "done-push: passed" or "done-push: failed (...)".
source "$(dirname "$0")/lib.sh"

p7_device
p7_build
p7_host_start 1000
p7_pair_with_link

# The ID of the host as the phone knows it (`firstHostID` in hosts.json).
data="$(xcrun simctl get_app_container "$P7_UDID" "$P7_BUNDLE" data)" || fail "get_app_container"
host_id="$(/usr/bin/python3 -I -c '
import json, sys
data = json.load(open(sys.argv[1]))
records = data if isinstance(data, list) else data.get("records", [])
print(records[0].get("firstHostID", "") if records else "")
' "$data/Library/Application Support/Bastion/hosts.json")"
[ -n "$host_id" ] || fail "no firstHostID in hosts.json"

closed() { perl -pe 's/\e\[[0-9;]*m//g' "$P7_WORK/host.err" | grep -c 'connection closed peer="127.0.0.1'; }
# The last approval that the stand-in asked for in `chat read`.
last_request() { pw chat read "$P7_CHAT_ID" | awk '$2 == "approval_requested" {r = $3} END {print r}'; }
p7_ui_start a718_simPushDeny NOTIFY_BODY="Asks to use Bash"
# The permission was asked and allowed right after the pairing (the
# workspaces of the first pairing): no chat needed the owner before the push,
# so no local notification came before it.
[ -z "$(last_request)" ] || fail "an approval was asked before the push"
p7_wait_mark home 120
before="$(closed)"
# Past the keep the app stops its connection (section 10): the host logs it.
more_closed() { [ "$(closed)" -gt "$before" ]; }
p7_until 60 "the app kept its connection in the background past PHONE_BACKGROUND_KEEP" more_closed
first="$(last_request)"
pw chat send "$P7_CHAT_ID" "push me" >/dev/null || fail "chat send"
new_request() { [ -n "$(last_request)" ] && [ "$(last_request)" != "$first" ]; }
p7_until 30 "the stand-in asked for no approval" new_request
request="$(last_request)"

/usr/bin/python3 -I - "$P7_REPO/tests/fixtures/push/approval.apns" "$P7_WORK/approval.apns" "$host_id" "$P7_CHAT_ID" "$request" <<'PY'
import json, sys
source, target, host, chat, request = sys.argv[1:]
body = json.load(open(source))
body["aps"]["thread-id"] = chat
# The title is the name of the live host, as the engine sends it.
body["aps"]["alert"]["title"] = "P7 host"
body["pw"].update({"h": host, "c": chat, "r": request})
json.dump(body, open(target, "w"))
PY
xcrun simctl push "$P7_UDID" "$P7_BUNDLE" "$P7_WORK/approval.apns" >/dev/null || fail "simctl push"
p7_wait_mark answered 180
p7_until 60 "chat read shows no approval_resolved deny by user after the push" \
    sh -c "'$P7_TOOL' --root '$P7_ROOT' chat read '$P7_CHAT_ID' | grep -q 'approval_resolved .*$request.* deny by user'"
p7_ui_wait
say "row 13: the push of $request, Deny, approval_resolved deny by user"
