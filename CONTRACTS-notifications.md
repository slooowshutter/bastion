# Phone alerts on each Mac

Extension of CONTRACTS-7 §§7.1–4, 8.1 and 12. The three existing kinds of agent alert may be muted independently on each Mac for the current paired phone. The default delivers Needs you, Finished and Failed. No other alerts are generated. Muting does not modify any other device, an approval, the agent or the Mac's notifications.

## Commands

Protocol 2 only, app only, on the ordinary command lane. Check the same keyed, unrevoked WebSocket caller as register_push, with a connection and a valid device UUID. A local socket, CLI, missing, invalid or revoked key cannot manage phone alerts. No command supplies a target device. The owner can change them without first requesting an Apple push token.

- read_phone_alerts (358) returns phone_alerts (223), the current flags and revision for this phone, with no cached command result.
- change_phone_alerts (359) takes the last confirmed revision and three explicit mute choices. Compare the revision and save the complete replacement in the same critical section. A stale revision yields FAILED_PRECONDITION. Success always gets a fresh UUID v4 and the stored result is only done. Never store or log any push token with the preferences.

The iPhone shows the selected Mac and distinguishes confirmed, pending, unknown, and unavailable settings. Its local notices respect the same filters for that pairing. Confirm a change by reading back on the same connection. Never retry a mutation automatically or mark a switch saved after an uncertain result. On older engines report that an update is needed. Retain the iOS permission controls.

## Persistence and delivery

The host keeps one state/phone-alerts-<device UUID>.pb per device that has changed its settings. Pairing again with a new UUID gets the defaults. Registering, rotating or removing a push token leaves those preferences alone. The folder and file must be opened without following links. Require a private regular file, a single link, a canonical encoding of PhoneAlerts and a valid revision. Bound the file by the largest serialized record (one device UUID as revision, every flag true). A missing file means no muted kinds and an empty revision. An unreadable or malformed file cannot be overwritten by this command. Use the existing atomic write helper with mode 0600. No database or devices.json changes.

Evaluate the filter for the phone before reserving its notification interval. A suppressed alert is never queued for later. Do not send to a phone whose settings cannot be read. Log the cause without contents. Preserve the existing cleanup of revoked devices and bad tokens, the exact APNs payload, presence and chat suppression rules. A notification already handed off for delivery can still arrive.

## Review alert choices

Two independent switches let this phone opt in when a pull request becomes ready to merge and when it merges. Both start off. These settings are separate from agent alerts. Old clients can continue changing agent alerts without resetting the new choices.

Use the same protocol version, command lane, caller verification and per-device access rules as the chat alert commands. The app-only read_review_alerts (361) returns review_alerts (224) with a revision and both settings. The app-only change_review_alerts (362) requires the expected revision and both explicit boolean choices. Hold the same lock while checking and writing. A stale revision gets FAILED_PRECONDITION. Success returns a stored done receipt and installs a fresh UUID v4 revision. Read the actual settings back on the same connection before presenting a confirmed change. Do not retry an uncertain change.

Use state/review-alerts-<device UUID>.pb with exactly the same private file protections as the chat alert preferences. Bound the canonical ReviewAlerts record by its largest valid encoding. A missing file has an empty revision and both choices off. A malformed record cannot be overwritten by this command and authorizes no notifications.
