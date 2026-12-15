# Workspace pins

This extends CONTRACTS-2 §§2 and 6.8. Pins belong to the same host as the workspace. They do not change its group, order within its group, title or level. No migration of personal appearance settings.

Protocol 2 HostSnapshot.supports_workspace_pins (31) is true when supported. Workspace.pin (21) is a WorkspacePin with pinned (bool, 1) and changed_ms (uint64, 2). Absent means the host has never recorded a pin decision. An explicit unpin retains its positive changed_ms. On protocol 1 strip the capability and the pin on every path. Older hosts retain their existing app-local pin behavior.

SetWorkspacePin (Command 367) is an app-only protocol 2 stored command with workspace_id (string 1), created_ms (uint64 2), expected_changed_ms (uint64 3, 0 for absent) and pinned (bool 4). Return the current Workspace and publish workspace_upserted on success. Validate the exact nonempty ID, creation time, ready nonarchived workspace and expected revision atomically. Reject missing, malformed, unavailable and stale targets with the existing corresponding errors. A matching unchanged decision may reuse the existing value. A first decision, including an unpin, is recorded. Use host milliseconds, advancing beyond the last revision on ties or clock rollback. Reject overflow or corrupt records without mutation.

Use a namespaced key in the existing engine table, one per workspace. Keep through restart and archive, delete in both workspace deletion transactions, never transfer in a move. Refresh the pin from storage when publishing from a long-lived copy as for the level. Preserve other metadata. No extra reads from the network and no extra watchers.

Apps act only on a verified current host, workspace, connection generation and pin revision. Don't queue offline or replay on a different connection. Render from the host stream. Existing local phone pins may remain visible for untouched workspaces only. Host decisions always win, also after unpin. Do not silently upload phone preferences. Explicit user actions may set or clear pins. Pinned workspaces appear once above their normal group with the same navigation and actions, and return there on unpin.
