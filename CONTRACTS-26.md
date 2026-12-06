# Part 26: Phone Bridge — Live Mac Agent Access to iPhone Apps

## 1. Overview

Phone Bridge lets coding agents running on a Bastion Mac host query and control native apps on the owner's paired iPhone (`PhoneApp`) directly over the existing paired WebSocket connection.

The model is intentionally simple and live:
- When the iPhone app is open with Phone Bridge turned on (optionally with Keep Screen Awake enabled), the iPhone registers itself with each connected Mac host and subscribes to its `phone` stream.
- Whenever at least one iPhone is registered on a host, Bastion's built-in MCP hub (`mcp__bastion__phone`) automatically exposes the `phone` tool to every chat on that host.
- When an agent calls `phone`, the host forwards a `PhoneQueryRequest` over the phone's `phone` stream, waits for `AnswerPhoneQuery`, and returns structured JSON (plus an MCP `image` content block when the phone returns JPEG bytes, e.g., for `photos.get_photo`).
- If the phone is not currently connected, the tool returns a clear message telling the agent that the phone must be open with Phone Bridge enabled.

## 2. Connected iOS Sources & Actions

Every source is identified by a fixed lowercase name in `PHONE_SOURCES`:

| Source | iOS Framework | Read / Write Actions |
|---|---|---|
| `reminders` | `EventKit` (`EKEventStore`) | `list_lists`, `list`, `create`, `complete`, `update`, `delete` |
| `calendar` | `EventKit` (`EKEventStore`) | `list_calendars`, `list_events`, `create_event`, `update_event`, `delete_event` |
| `health` | `HealthKit` (`HKHealthStore`, iOS) | `summary`, `workouts`, `sleep`, `samples`, `write_sample` |
| `photos` | `Photos` (`PhotoKit`) + `Vision` (OCR & scene tags) | `list_albums`, `search` (date, GPS/near, album, screenshots, favorites, media_type, optional on-device OCR `text_query`), `get_photo` (resized JPEG + metadata + optional OCR & Vision labels), `favorite`, `create_album` |
| `contacts` | `Contacts` (`CNContactStore`) | `search`, `get`, `list`, `create` |
| `home` | `HomeKit` (`HMHomeManager`, iOS) | `list`, `set_characteristic`, `run_scene` |
| `motion` | `CoreMotion` (`CMPedometer`, `CMMotionActivityManager`, iOS) | `pedometer`, `activity` |
| `location` | `CoreLocation` (`CLLocationManager`, `CLGeocoder`) | `current`, `visits` |
| `music` | `MediaPlayer` (`MPMediaQuery`, `MPMusicPlayerController`, iOS) | `now_playing`, `search_library`, `playlists`, `control` |
| `focus` | `Intents` (`INFocusStatusCenter`, iOS) | `status` |

Additionally, `source: "capabilities"` (action `"list"`) returns the registered phones, connection status, enabled sources, and per-source actions.

## 3. Limits

Defined once in `engine/core/src/limits.rs` and `apple/BastionKit/Sources/BastionKit/Limits.swift`:

- `PHONE_NAME_MAX = 40` (characters, no control characters)
- `PHONES_MAX = 8` (registered phones per host)
- `PHONE_CAPABILITIES_MAX = 32` (capability tags per phone)
- `PHONE_PENDING_MAX = 8` (concurrent in-flight requests per phone)
- `PHONE_PARAMS_MAX_BYTES = 16_384` (max UTF-8 bytes of `params_json`)
- `PHONE_RESULT_MAX_BYTES = 262_144` (max UTF-8 bytes of `data_json`)
- `PHONE_IMAGE_MAX_BYTES = 524_288` (max bytes of `image_jpeg`, 512 KiB; fits with `data_json` inside `MAX_MESSAGE_FRAME`)
- `PHONE_QUERY_DEFAULT_TIMEOUT = 30s`
- `PHONE_QUERY_MAX_TIMEOUT = 120s`

## 4. Wire Protocol (Protocol 2 Additive)

All additions are protocol-2 only (`version >= 2`); protocol-1 connections never receive phone fields, events, or commands.

### Commands (`Command.body`, field numbers 240–242)
- `register_phone = 240` (`RegisterPhone { name, capabilities }`) → `phone_bridge` (`PhoneBridge`). Only accepted from a paired non-local, non-`cli` device. Upserts the phone row by `Caller.device_id` and updates `ToolMemory`.
- `unregister_phone = 241` (`UnregisterPhone {}`) → `done`. Removes the phone row, cancels waiting requests, closes active `phone` streams, and emits `phone_removed`.
- `answer_phone_query = 242` (`AnswerPhoneQuery { request_id, result }`) → `done`. Delivers the result for a pending request owned by `Caller.device_id`.

### Stream `"phone"`
- `StreamName::Phone` parses `"phone"`. Requires protocol 2 and a registered non-local, non-`cli` device.
- On subscribe: sends `ResumeReset { state: Phone(PhoneReset { pending }) }`.
- Live events: `HostMessage.phone_event = 25` (`PhoneEvent { handle, oneof event { PhoneQueryRequest request = 2; string cancelled = 3; } }`).
- A phone is `connected == true` while it holds at least one active `"phone"` stream subscription.

### Host Snapshot & Events
- `HostSnapshot.phones = 22` (`repeated PhoneBridge`) — cleared on protocol 1.
- `HostEvent.phone_upserted = 34` (`PhoneBridge`) — dropped on protocol 1.
- `HostEvent.phone_removed = 35` (`Removed`) — dropped on protocol 1.

## 5. Persistence (Migration `0031_phone_bridge.sql`)

Table `phone_bridge`:
- `device_id TEXT PRIMARY KEY`
- `name TEXT NOT NULL COLLATE NOCASE UNIQUE`
- `capabilities TEXT NOT NULL` (JSON array of lowercase capability strings)
- `paired_ms INTEGER NOT NULL`
- `seen_ms INTEGER NOT NULL`

Revoked or unknown devices are purged on startup alongside `device_tool`.

## 6. MCP Hub Tool (`phone`)

- Key: `hub:phone`, offered in `offered_hub_tools` and `chat_tools` whenever `!input.phones.is_empty()` (so hosts with no registered phone behave identically to before).
- Dynamic description lists every registered phone, whether it is connected, its enabled capabilities, and the source/action reference.
- Arguments:
  - `phone` (optional string): phone name; defaults automatically when exactly one phone is registered (or exactly one is connected).
  - `source` (required string): one of the 10 sources or `"capabilities"`.
  - `action` (required string): action name for that source.
  - `params` (optional object): parameters serialized to `params_json`.
  - `timeout_s` (optional integer, 1..=`PHONE_QUERY_MAX_TIMEOUT`, default `PHONE_QUERY_DEFAULT_TIMEOUT`).
- Output:
  - If `result.ok == false`: MCP tool error with `result.error`.
  - If `result.image_jpeg` is non-empty: MCP multi-content result containing a `text` block (`data_json`) AND an `image` block (`mimeType: "image/jpeg"`, base64 data) so multimodal agents can inspect photos directly.
  - Otherwise: MCP `text` content block containing `data_json`.

## 7. iPhone App (`PhoneApp`)

- **Entry point:** Tapping "This iPhone" in `MachinesSheet` opens `PhoneBridgeSheet`.
- **Controls:**
  - Master toggle: *"Let Mac agents query this iPhone"* (persisted in `UserDefaults`, registers/unregisters on all connected Macs).
  - Keep awake toggle: *"Keep screen awake while open"* (controls `UIApplication.shared.isIdleTimerDisabled` on iOS while bridge is active).
  - *"Connect All"* button: requests iOS permissions and enables all available sources.
  - Per-source rows for all 10 sources showing permission state (`Allowed`, `Not asked`, `Denied`, `Unavailable`) and an individual enable switch (which requests OS permission when turned on).
  - Live recent activity feed showing the last 20 queries from Mac agents (time, source.action, status, duration).
- **Security & Privacy:**
  - Every source is **off by default** until the user enables it (or taps Connect All) and grants the iOS permission prompt.
  - Requests for a disabled source are immediately rejected on the iPhone with `"<source> is turned off in Bastion Phone Bridge."`.
  - Logs record only source, action, duration, and status—never personal data, photo bytes, health values, or contact details.
