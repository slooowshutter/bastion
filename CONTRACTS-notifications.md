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

## Review transitions

Notify for In review → Ready to merge and for In review or Ready to merge → Merged. Require two successive published observations with increasing nonzero progress timestamps for the same ready Git workspace, project, branch, repository and review. Omit Chief projects, Chief-steered workspaces, transfers and archives. Require unambiguous placement and matching canonical GitHub URLs for the open and merge rows. The pull must be open or merged. Require the merge row to agree with the stage. For Ready to merge require the agent, commit and questions steps and every other applicable step before merge to be done. Never interpret a missing check as a successful check.

No initial, duplicate, stale, changed-target or catch-up notifications. Check again before delivery, including after any permission wait. Unconfirmed or disabled settings authorize no review alerts. Retain the existing per-device notification gap separately per workspace and kind. Never consume a chat's gap. Apply the existing presence rules. The phone handles confirmed local review alerts while its presence is active and the Mac may push to absent phones. On the phone, begin a fresh baseline on reconnect, re-pair, preference change or loss of the live stream. Do not retry.

These are informational notifications only. Use title “Bastion” and body “A pull request is ready to merge.” or “A pull request was merged.” The identifier, thread and APNs collapse key are review:ready:<workspace UUID> or review:merged:<workspace UUID>. A remote pw carries only v=2 and k=readyToMerge or merged. A local notification has empty userInfo. No category, action, chat routing, project names, repository text, notes or URLs are sent. Opening an alert must not start a command or navigate to an inferred chat.
