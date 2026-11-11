# 05. Client-to-host protocol, transport, and security

Date: 10 Nov 2026. Scope: the wire between a thin client (Mac now, iPhone later) and the host daemon that owns all state.

How to read the evidence marks:

- **VERIFIED** = I read the primary source today (10 Nov 2026). The source ID (for example S20) points to a URL in section 6.
- **UNVERIFIED** = from memory or from a secondary source. Check it before you depend on it.
- "Local check" = a read-only command that I ran on the laptop today.

---

## 1. Recommendation in 10 lines

1. **Transport v1:** one WebSocket (RFC 6455 over HTTP/1.1 and TCP) for each host, on the tailnet. "Local" uses the same WebSocket over a Unix domain socket. Build the client on Network.framework (`NWConnection` + `NWProtocolWebSocket`), not on `URLSessionWebSocketTask`.
2. **Connections:** one main socket carries control, chat, and terminals. The client opens extra "bulk" and "tunnel" sockets only for large transfers and port forwards. All sockets share one session ID. Maximum frame size on the main socket: 64 KiB.
3. **Sync model:** two families. Log streams (host directory, chat timelines, terminal bytes) use a cursor `{epoch, seq}` or a byte offset and resume with `current`, `delta`, or `reset`. State objects (files, git status, diffs) use revisions and resync by comparison.
4. **Commands:** each command carries a client ID (UUIDv7). The host keeps a dedupe table and echoes the ID in the event that the command causes. The client applies each event exactly once and detects gaps by sequence number.
5. **Encoding:** write the schema in Protocol Buffers (one source for Swift and Rust). Send proto3 JSON in text frames in v1. Send terminal and file bytes in binary frames with a fixed 16-byte header. Check compatibility with `buf breaking` (category `WIRE_JSON`) and with recorded fixtures. No compression in v1.
6. **Terminal:** the host never pauses a PTY for a slow viewer. Each viewer has a credit window driven by cumulative byte-offset acknowledgements. The host keeps a ring buffer (exact delta) and a headless emulator (snapshot). Do not build predictive echo in v1.
7. **Files:** revision = SHA-256 of the content. A write carries `baseRev` and the host rejects it on mismatch. Chunks are 256 KiB. The host runs `git diff` and the client renders the patch.
8. **Network v1:** Tailscale, direct. The daemon binds only to the tailnet addresses and to a Unix socket. Ports: a local listener on the laptop that tunnels through the daemon (keeps `localhost:3000`), and `tailscale serve` for the phone.
9. **Auth:** pair each device once. Each device holds a P-256 key in the Secure Enclave and signs a fresh challenge at every connect. The host signs too. No bearer token is stored. `tailscale whois` is a second check. The daemon rejects every request that has an `Origin` header.
10. **Later path:** dial through userspace Tailscale (`tailscale nc` or embedded TailscaleKit) to remove the NordVPN conflict. Add a Noise relay with QR pairing for people without Tailscale. Add QUIC only if measurements on cellular justify it.

---

## 2. Findings with evidence

### 2.1 Prior art: how other systems move bytes and resume (question 2)

| System | Transport and framing | Resume after disconnect | Flow control | Pattern to copy | Evidence |
|---|---|---|---|---|---|
| **VS Code remote** | Separate sockets for each connection type: Management, ExtensionHost, Tunnel. Own framing on each: 13-byte header = type (1) + id (4) + ack (4) + length (4). | Client reconnects with the same `reconnectionToken`. Each side keeps unacknowledged messages and sends them again. Grace time 3 hours (5 minutes "short"). Timeout 20 s, keepalive 5 s, ack at most 2 s late. | Terminal: the client acknowledges every 5,000 chars. The host **pauses the PTY** at 100,000 unacknowledged chars and resumes at 5,000. | Message IDs + acks + replay buffer. Separate sockets for tunnels. Terminal replay comes from a headless xterm serializer on the host (`XtermSerializer`) and a recorder capped at 10 MB. | VERIFIED S20, S21, S22, S23 |
| **Zed remote** | `ssh` with `ControlMaster=yes`, then a `proxy` subcommand. Protobuf `Envelope {id, responding_to, ack_id, oneof payload}` with a 4-byte little-endian length prefix over stdio. | The remote server is a daemon that listens on three Unix sockets (stdin, stdout, stderr). The client restarts `proxy --reconnect --identifier <id>`. Both sides keep a buffer of envelopes and drop those with `id <= ack_id`. `FlushBufferedMessages` sends the buffer again. Heartbeat 5 s, 5 missed, 3 reconnect attempts. Server exits after 10 idle minutes. | None at this layer. | One schema file for all messages. Cumulative ack in every envelope. Daemon survives the transport. Stable connection identifier. | VERIFIED S15, S16, S17, S18, S19 |
| **Paseo** (Apache-2.0, 23.6k stars, pushed today) | One WebSocket: JSON text frames + binary terminal frames with a 2-byte header (opcode, slot). Opcodes: Output 0x01, Input 0x02, Resize 0x03, Snapshot 0x04, Restore 0x05, ReplayBegin/Data/End 0x06 to 0x08. | Chat: cursor `{epoch, seq}`. The subscribe request carries the cursor and the daemon answers `current` or `behind`. Catch-up is paged. Deltas are not retained: history is projected items. Terminal: ANSI restore from a headless xterm, sent in chunks. | 8 MiB outbound high-water mark closes that socket. Terminal: above 4 MiB queued, the daemon stops live bytes and sends a fresh snapshot (at most 500 rows + screen). Output coalesced in 5 ms windows, leading and trailing. | Almost everything in section 2.3. Compatibility rules in section 2.4. Size claim model in section 2.5. | VERIFIED S1 to S10 |
| **Happy** (MIT, 24.6k stars) | Socket.IO to a central server at `/v1/updates`. All payloads end-to-end encrypted (AES-256-GCM or NaCl secretbox). | `update` events carry a per-user `seq`. `ephemeral` events are never stored. A new HTTP API reads with `after_seq` and `hasMore`. | None. | Split persistent from ephemeral. `expectedVersion` on every versioned field. `localId` unique constraint for idempotent sends. | VERIFIED S11 to S14 |
| **Mosh** (GPL-3.0, 1.4.0, Oct 2022) | UDP. State Synchronization Protocol: both ends hold the screen state and sync to the newest state. AES-128-OCB. | Roaming: the server answers to the source address of the newest authentic datagram. | Frame rate adapts (20 to 250 ms between frames). Intermediate states are skipped, so Control-C is always fast. | "Sync to the newest state, skip the middle" for a viewer that is behind. Prediction thresholds (section 2.5). Weakness: no scrollback. | VERIFIED S26, S27 |
| **Eternal Terminal** (Apache-2.0, 7.1.1, 29 Oct 2026) | TCP port 2022. SSH only for the first login. | `BackedReader` counts bytes read. `BackedWriter` keeps recent bytes. On reconnect each side reports its count and the other side sends the difference. | TCP only. | Byte-offset cursor for exact terminal catch-up, in both directions. | VERIFIED S28 |
| **tmux control mode** (ISC, 3.8) | Text protocol. `%begin`/`%end`/`%error` blocks for commands. `%output %<pane> <data>` notifications. | The client must refresh pane content itself with `capture-pane`. | `refresh-client -f pause-after=30`, `%pause`, `%continue`, `%extended-output` with the age in ms. | Per-pane pause when a client is too far behind. A client states its size with `refresh-client -C`. | VERIFIED S29 |
| **Jupyter** (protocol 5.5) | Five channels: shell, iopub, stdin, control, heartbeat. Header has `msg_id`, `session`, `msg_type`, `version`. Replies copy the request header into `parent_header`. | None. A client that reconnects does not get missed iopub messages. | None. | A separate control channel "to avoid queueing behind execution requests". `busy` and `idle` status around each request. | VERIFIED S30 |
| **LSP / JSON-RPC** (3.17, 3.18 is current) | `Content-Length` header + JSON-RPC 2.0. | None. | None. | `initialize` capability exchange. `$/cancelRequest`. `$/progress` tokens. Integer document versions. Dynamic registration. | VERIFIED S31 |
| **ACP** (protocol version 1) | JSON-RPC over stdio. A remote transport (Streamable HTTP + WebSocket) is an active RFD, last revised 30 Oct 2026. | The RFD says "In-flight messages are not replayed". `Last-Event-ID` resume is deferred to v2. A client reconnects and calls `session/load`. | None. | Integer protocol version: client sends its newest, agent answers the same or its newest. "Omitted capability = unsupported". ACP is an agent-side protocol. It cannot be the client-to-host protocol because it has no replay. | VERIFIED S32 |
| **Replicache** | HTTP push and pull + a "poke" hint. | Pull sends an opaque cookie. The reply has a patch and `lastMutationID`. The client drops confirmed mutations and replays pending ones on the new state. | None. | Client mutation IDs + server high-water mark = exactly-once commands. A poke carries no data. | VERIFIED S33 |
| **Phoenix channels** (1.8.16) | One socket, many topics. Envelope `topic, event, payload, ref`. | "at-most-once". The docs tell you to pass `last_seen_id` in the join and to store messages yourself. | None. | The subscribe message carries the cursor. | VERIFIED S34 |
| **Matrix** (C-S API v1.19) | HTTP long poll `/sync`. | `since` token in, `next_batch` out. A `limited` timeline has a `prev_batch` token to fill the gap. | None. | Transaction IDs: the server returns the same result for a repeated `txnId`, scoped to the device. "Limited + fetch older" equals our `reset` with `hasOlder`. | txnId rules VERIFIED S35. `since`/`limited` details UNVERIFIED (page too long to read fully today). |

Three patterns appear in every system that resumes correctly:

1. The receiver names the last thing it has (ack ID, byte count, cursor). The sender keeps enough to continue from there, or sends a snapshot.
2. Durable state lives on the host and survives the transport. The transport is disposable.
3. Idempotent sends need a client-made ID and a host-side record of it.

### 2.2 Transport (question 1)

**Head-of-line blocking is mostly an application problem.** Paseo measured it: "A single large `agent_stream` message (e.g. a 250KB diff payload) measurably delays terminal echo (~100ms-class dips)" on its single WebSocket (VERIFIED S5). The fix is small frames and a sender that schedules by priority. QUIC removes only the second, smaller cause: one lost packet stalls all streams on a TCP connection. On a 30 to 80 ms tailnet link that stall is one or two round trips.

**Connection migration comes from WireGuard, not from QUIC.** A WireGuard peer sends to "the most recent IP endpoint for which they authentically decrypted data" (VERIFIED S38). The tailnet addresses of the laptop and the host do not change when the laptop changes Wi-Fi. A TCP connection inside the tunnel can survive a short network change (UNVERIFIED for this exact setup: measure it). After a long sleep the TCP connection is dead in any case, so the resume protocol is necessary with every transport.

**Apple platform facts:**

| Fact | Evidence |
|---|---|
| `NetworkConnection`, `NetworkListener`, `QUIC`, and `WebSocket` (the new structured concurrency API) exist from iOS 26.0 and macOS 26.0. | VERIFIED S39 |
| In July and August 2025 the new `NetworkListener` could not accept QUIC. Apple DTS said to "hold off" on QUIC with the new API. A user reported a fix in Xcode 26 beta 6. No later confirmation found. | VERIFIED S40 |
| The older API (`NWConnection`, `NWConnectionGroup`, `NWMultiplexGroup`, `NWProtocolQUIC.Options`) has supported QUIC streams since iOS 15. | VERIFIED S39 |
| `NWEndpoint.unix(path:)` exists (macOS 10.14+, iOS 12+). | VERIFIED S39 |
| `NWProtocolWebSocket.Options` has `autoReplyPing`, `maximumMessageSize`, `setSubprotocols`, `setAdditionalHeaders`, `skipHandshake`. It has no compression option. The new `WebSocket` struct is the same. | VERIFIED S39 |
| App Transport Security "doesn't apply to calls your app makes to lower-level networking interfaces like the Network framework or CFNetwork". So `ws://` to a tailnet IP is permitted with Network.framework and is blocked by default with `URLSession`. | VERIFIED S42 |
| `URLSessionWebSocketTask` cannot connect to a Unix socket (no API for it). | UNVERIFIED (absence of an API) |
| WebTransport arrived in Safari 26.4 (24 Mar 2026), with an HTTP/2 fallback. I found no native `URLSession` API for it. | Safari: VERIFIED S41. Native API: UNVERIFIED |
| One developer reports a `libquic.dylib` crash during QUIC path migration on iOS 26. | UNVERIFIED (single report, S64) |
| An iOS app cannot keep a socket while it is suspended. Background URL sessions do not carry WebSockets. | UNVERIFIED (Apple DTS forum answers found by search, S45) |

**Verdict for each candidate:**

- **WebSocket over TCP (HTTP/1.1): choose this.** It gives message framing, text and binary frames, ping, and close codes for free. It passes through `tailscale serve`, Cloudflare, and any relay. A TCP path must exist anyway because some networks block UDP.
- **WebSocket over HTTP/2:** no gain here. Client support in Apple APIs is UNVERIFIED.
- **WebTransport or raw QUIC:** real gains are stream isolation and faster reconnect. Costs: TLS certificates are mandatory, the Apple listener API was unstable in 2025, a Swift daemon on Linux has no mature QUIC server (UNVERIFIED), and UDP can be blocked. Keep the message layer independent so that each stream kind can map to a QUIC stream later. Rust has `quinn` 0.11 (VERIFIED S57).
- **gRPC streams:** needs a full HTTP/2 stack on both sides (`grpc-swift-2` 2.4.4 exists, VERIFIED S57). It does not solve resume. More machinery, no benefit.
- **Channels over SSH (Zed approach):** excellent for bootstrap (install, start, upgrade, pair) because key authentication already works. As the data path it forces an SSH library into the iPhone app (`swift-nio-ssh` 0.15.1 or Citadel 0.12.1, VERIFIED S57) and adds a second flow-control layer. Use SSH for bootstrap only. Keep "stdio of a helper process" as a valid carrier (see NordVPN in 2.8).

**One connection or several?** One main socket plus sockets on demand:

- `main`: control, chat events, terminal frames. Frames are at most 64 KiB. The sender round-robins between channels and sends terminal bytes of the focused terminal first.
- `bulk`: opened for a file transfer or an upload above 1 MiB, and for large history pages if measurements show a problem.
- `tunnel`: one socket for each forwarded TCP connection (VS Code does the same with `ConnectionType.Tunnel`, VERIFIED S21).

This keeps the decision "one WebSocket" for everything interactive, and it removes the only real head-of-line risk.

**Liveness and reconnect numbers (copy from prior art):** application `ping` every 10 s, dead after 2 missed (Paseo, VERIFIED S3). On app foreground or on a network path change, probe at once with a 3 s timeout and reconnect without backoff. Otherwise back off from 0.25 s to 8 s with jitter. RPC timeout 60 s, separate from liveness (Paseo, VERIFIED S3).

### 2.3 State sync model (question 3)

**Two families of streams.**

| Family | Streams | Identity of "where I am" | Resume |
|---|---|---|---|
| **Log** (ordered, every event matters) | `host` (directory of workspaces, chats, terminals, checks, usage), `session:<id>` (one chat timeline), `term:<id>` (PTY bytes) | `{epoch, seq}` for JSON events. Byte `offset` for terminals. | `current`, `delta`, or `reset` |
| **State** (only the newest value matters) | `fs:<workspace>` (tree and open files), `git:<workspace>` (status, counts, checks) | A revision for each object | The client sends the revisions it holds. The host answers which are stale. |

Rules:

1. **Cursor format.** `{ "epoch": "<8 random chars>", "seq": <uint64> }`. `seq` starts at 1 and increases by 1 for each event in that stream. The host makes a new `epoch` when it cannot promise continuity: a journal was lost, a chat was projected again from the provider transcript, or a database was restored. Paseo uses the same pair (VERIFIED S4).
2. **Subscribe carries the cursor.** `stream.open {ch, stream, cursor}`. The host attaches the live feed first and compares second, so that no event falls between the snapshot and the live feed (Paseo: "The daemon attaches before it compares", VERIFIED S4).
3. **Resume answers.**
   - `current`: nothing to send.
   - `delta`: the host sends the events after the cursor. For a chat, "delta" means every projected item whose last change is newer than the cursor, plus `covers: {from, to}` so the client can move its cursor over events it does not receive one by one.
   - `reset`: the client drops its copy. The host sends a snapshot: for `host`, the full directory. For a chat, the newest complete turns (target 40 items) with `hasOlder: true`. For a terminal, see 2.5.
4. **Exactly-once apply.** For each log stream the client keeps `applied`. An event with `seq <= applied` is a duplicate: drop it. `seq == applied + 1`: apply it. `seq > applied + 1`: a gap. Stop applying that stream, call `stream.fetch {after: applied}`, and continue when the gap is closed. An event of an unknown kind still moves the cursor.
5. **Live deltas are not history.** Streaming text arrives as `item.delta` events for speed. The host stores only the projected item. A client that missed deltas gets the whole item again. Paseo states this rule and bounds every item: 64 KiB for a tool call, 256 KiB for other items, with a truncation marker (VERIFIED S4).
6. **Commands.** `req {id, method, params}`. `id` is a UUIDv7 that the client makes once and stores in an outbox until the response arrives. The host records `(deviceId, id) -> result` and returns the recorded result for a repeat (Matrix `txnId` and Happy `localId` work this way, VERIFIED S35, S11). The event that results from a command carries `clientId` = the command ID, so the client replaces its optimistic row at the correct moment.
7. **Stale commands.** The client sends queued prompts after a reconnect. It does not send again a destructive command (stop, delete, discard) that is older than 30 s: it asks the user.
8. **Presence is not delivery.** Focus and visibility reports are used for notification routing only (Paseo, VERIFIED S4).
9. **What a client subscribes to.** `host` always. `git:` and `fs:` for the open workspace. `session:` for the chat tabs that are open. `term:` for terminals of the focused workspace. The `host` stream carries a short status for every chat (state, unread, last line), so the sidebar is correct without more subscriptions.

**Retention on the host (proposal):**

| Data | Keep | Reason |
|---|---|---|
| `host` journal | Last 50,000 events or 7 days, in SQLite | A full snapshot is small, so a short journal is enough. |
| Chat items | Forever (SQLite), plus the provider transcript files | The transcript is the source of truth and can rebuild the projection. |
| Live text deltas | Not kept | Rule 5. |
| Terminal ring buffer | 8 MiB for each terminal, with a global cap (for example 512 MiB). Emulator scrollback 10,000 lines. | Exact delta for short breaks, snapshot for long breaks. |
| Command dedupe table | 7 days | Longer than any realistic outbox. |
| `fs` and `git` | No journal | State streams resync by revision. |

**Slow consumer.** If the outbound queue of a socket passes 8 MiB, the host closes that socket with code 4008. The client reconnects and resumes. Paseo uses the same limit (VERIFIED S3).

### 2.4 Encoding, schema, and versioning (question 4)

**Encoding options.**

| Option | For | Against |
|---|---|---|
| JSON, hand-written `Codable` | Readable. No toolchain. The agent CLIs emit JSON already. | No shared schema with a Rust daemon. `Codable` throws on an unknown enum case or a missing key unless every type is written with care. |
| MessagePack or CBOR | Smaller than JSON. | Same schema problem as JSON, and not readable. No real gain at this message rate. |
| **Protocol Buffers as the schema, proto3 JSON on the wire** | One `.proto` source. Generated code for Swift (`swift-protobuf` 1.39.0) and Rust (`prost`). Unknown fields are ignored. Enums are open. `buf breaking` rejects incompatible edits. Text frames stay readable. A later switch to binary protobuf needs no schema change. | One build step. Generated types need a small mapping layer to UI models. The two JSON mappers (swift-protobuf and `pbjson`) must agree: test with fixtures. |
| Protocol Buffers binary everywhere | Smallest and fastest. Zed does this (VERIFIED S15). | Not readable without a tool. Changes the decision "JSON events" with no measured need. |
| FlatBuffers | Zero-copy reads. | Awkward API. Solves a problem this product does not have. |
| TypeSpec or Smithy or JSON Schema | Good for HTTP APIs. | Weak or heavy code generation for Swift (UNVERIFIED). |

Recommendation: **protobuf schema, proto3 JSON in text frames, raw bytes in binary frames.** `buf` documents `WIRE_JSON` as the category that "catches changes that break binary or JSON encoding" and calls it the recommended minimum (VERIFIED S56). If the daemon is written in Swift and speed of the first version matters more, a shared Swift package of `Codable` types with the same rules is an acceptable shortcut. Move to the `.proto` source before a second implementation exists.

**Versioning. Three independent numbers**, the same idea as in the owner's other product:

1. **Protocol major** (integer). `hello` carries `{min, max}`. The host picks the highest common value. A new major is for a break only. The daemon supports major N and N-1.
2. **Capabilities** (strings, both directions). A feature is on only when both sides list it. An omitted capability means "not supported" (ACP rule, VERIFIED S32).
3. **App build and daemon build.** Information only, shown in "update the host" or "update the app" messages. `welcome` can carry `minClientBuild` so that an old phone shows a clear update screen. Define this message in v1, because an old client can only show what it already knows.

**Compatibility rules** (Paseo's written rules, VERIFIED S2, plus the owner's rules):

- Additive changes only. Never remove a field, never change a type, never make an optional field required, never reuse a field number or name.
- The receiver ignores unknown fields and unknown message kinds. An unknown event still moves the cursor.
- A new enum value or a new item kind is sent only to a client that lists the capability. Every chat item also carries `fallbackText`, so an old client can show something.
- A feature is gated in one place. No degraded copy of the feature for old hosts.
- Each compatibility shim has a tag with a name, the version that added it, and the removal condition: `// COMPAT(name): added in 0.4, remove when min client build >= 120`.
- **Proof:** keep recorded frames from every released client build and every released daemon build. CI replays old client frames against the new daemon and old daemon frames against the new client decoder. Do not edit old fixtures to make a change pass.

**Binary frame header (16 bytes, little-endian):**

```
offset 0   u8   type        (0x01 TERM_OUT, 0x02 TERM_IN, ... see 2.12)
offset 1   u8   flags       bit0 = payload is compressed, bit1 = FIN (last chunk)
offset 2   u16  reserved    (send 0, ignore on receive)
offset 4   u32  channel     (chosen by the client in stream.open)
offset 8   u64  offset      (byte offset of the first payload byte in that stream)
offset 16  ...  payload     (the WebSocket frame gives the length)
```

A receiver ignores a frame type that it does not know. The 16 bytes are small against any payload except single key presses, and a key press is rare.

**Compression.** None in v1. Reasons: Network.framework exposes no `permessage-deflate` option (VERIFIED S39). Compression of small interactive frames adds CPU and delay and saves nothing. Compression of mixed secret and attacker-controlled text on one context is a known side-channel risk. Tailnet links are fast. Reserve flag bit 0 and a capability (`zstd`). Add it later only for large payloads (snapshot, history page, file chunk, diff above 4 KiB) when the phone on cellular shows a need. Never compress images or frames below 1 KiB.

### 2.5 Terminal stream (question 5)

**Flow control: do not copy VS Code.** VS Code pauses the PTY when the client is 100,000 chars behind (VERIFIED S22). That is correct for one viewer of one terminal. Here it is wrong twice: a closed laptop must stop nothing, and a phone must not slow a build that the Mac also views. Paseo's rule is the right one: "Live worker output never waits for app delivery" and replay is "isolated per viewer" (VERIFIED S5).

Design:

1. The host reads the PTY at full speed. It feeds a headless emulator (for snapshots) and appends to a ring buffer with a 64-bit byte offset.
2. Each viewer has a window. The client sends `TERM_ACK` with the cumulative offset that its emulator has processed, every 64 KiB or every 100 ms. This is the SSH window idea (`SSH_MSG_CHANNEL_WINDOW_ADJUST`, VERIFIED S37) with cumulative values, so a lost or repeated ack does no harm.
3. If `sent - acked` passes 1 MiB, the host stops live frames for that viewer. When the viewer catches up, the host continues from the ring buffer if the offset is still there. If it is not, the host sends a snapshot. This is Mosh's "skip to the newest state" on top of TCP (VERIFIED S26).
4. Output is coalesced in a 5 ms window, leading and trailing: the first chunk after idle goes out at once. Paseo found that a trailing-only timer adds 5 ms to every key echo (VERIFIED S5).
5. Test with `yes` and Control-C, as the xterm.js guide recommends (VERIFIED S36).

**Replay after reconnect.** The client sends its processed offset. If the offset is inside the ring buffer, the host sends exactly the missing bytes (Eternal Terminal model, VERIFIED S28). If not, the host sends `SNAP_BEGIN {cols, rows, offset}`, then ANSI restore bytes in chunks, then `SNAP_END`, then live bytes from that offset. The snapshot is plain ANSI, so the client resets its emulator and feeds the bytes. No special decoder is necessary. VS Code and Paseo both do this with a headless xterm on the host (VERIFIED S23, S5). SwiftTerm has a "Bundled Headless terminal" and a UI-agnostic engine (VERIFIED S57 README).

**Resize.** One size owner for each terminal. A viewer claims the size when the user focuses or types in it. A later size change from the owner updates the PTY. A size change from another viewer is ignored (Paseo "claim" and "update", VERIFIED S5). The host puts a `TERM_SIZE` marker in the output stream at the exact offset, so a replay knows which size applied to which bytes (VS Code's recorder stores `{cols, rows, data}` entries, VERIFIED S23).

**Several viewers.** Each viewer has its own subscription, offset, and window. A viewer that is not the size owner renders the PTY size and scales or crops.

**Input.** `TERM_IN` frames carry a per-attachment input offset. At resume the host returns the input offset that it received. The client sends the missing tail again only if those keys are younger than 2 s. Older keys are dropped and the user sees a notice. A stale "y" + Return that arrives 2 hours late is dangerous.

**Predictive echo: not in v1.** Evidence:

- Mosh starts prediction when smoothed round-trip time passes 30 ms and stops below 20 ms. It underlines above 80 ms (VERIFIED S27).
- VS Code has the same default: `terminal.integrated.localEchoLatencyThreshold` = 30 ms. The setting still has the tag `preview`, and it needs a list of excluded programs (VERIFIED S24).
- So a 30 to 80 ms link is the range where both tools turn prediction on. But the terminals here show full-screen agent interfaces and build logs most of the time. Prediction is off or wrong in those. The chat composer is a native text field with no network delay.
- Decision: measure key-to-echo time first (p50 and p95). If the iPhone on cellular needs it, build the conservative Mosh policy: predict printable characters at the cursor in the normal screen only, underline until confirmed, drop all predictions on the first mismatch.

### 2.6 Files and diffs (question 6)

- **Read.** `fs.read {path, ifNoneMatch?, range?}` returns `{rev, size, mtime, mode, kind}`. Content at or below 256 KiB of UTF-8 text is inline. Larger or binary content comes as `BLOB_DATA` frames in 256 KiB chunks (Paseo's chunk size, VERIFIED S3).
- **Revision.** `rev = "sha256-" + base64url(SHA-256(content))`. The host caches `(inode, size, mtime_ns) -> rev`. VS Code uses an etag of mtime and size and fails a write with `FILE_MODIFIED_SINCE` (VERIFIED S25). A content hash is stricter and gives no false conflict when a tool rewrites the same bytes.
- **Write.** `fs.write {path, baseRev, content}`. The host takes a lock for the path, hashes the file on disk, compares with `baseRev`, writes a temporary file, and renames it. On mismatch it returns `conflict {currentRev}` and the client shows a three-way choice. A new file uses `baseRev: "none"`. An agent can still write between the compare and the rename: the window is small and cannot be removed without a lock that agents ignore.
- **Large files.** Range reads. The editor opens up to 10 MiB. Above that the client shows a read-only paged view.
- **Watch.** The `fs:<workspace>` stream takes an interest set: expanded directories and open files. Events are invalidations (`dir.changed`, `file.changed {rev}`, `overflow`), never content. On macOS use one FSEvents stream for each worktree. On Linux do not use a naive recursive watcher: prune ignored trees, cap the watcher count, and fall back to polling with a backoff of 5 s to 60 s (Paseo's lessons, VERIFIED S8). Let git decide what is ignored.
- **Diff.** The `git:<workspace>` stream sends `{rev, base, head, files: [{path, oldPath, status, additions, deletions, binary}]}`. The client asks for one file: `git.diff {path, rev}` and gets unified patch text (`git diff --no-color --no-ext-diff -M`). The client parses and renders. A patch above 512 KiB returns `tooLarge` and the client asks for ranges.
- **Binary and images.** `git diff --numstat` marks binary files. The client fetches the old blob (`git.blob {oid}`) and the new file and shows both images.
- **Uploads.** `blob.put.begin {sha256, size, name, mime}` returns the offset that the host already has (resume and dedupe). The client sends `BLOB_DATA` frames. `blob.put.end` returns the host path (for example under `.context/attachments/`). The prompt then refers to that path.

### 2.7 Port forwarding and previews (question 7)

| Option | How | Good | Bad |
|---|---|---|---|
| Tailnet address direct | Open `http://<host>.<tailnet>.ts.net:3000` | No code | Works only if the dev server binds all interfaces. The origin is not `localhost`, so cookies, OAuth redirects, and secure-context APIs can break. |
| **Tunnel through the daemon** | The client listens on `127.0.0.1:3000` on the laptop. Each accepted connection opens a `tunnel` socket to the daemon, which connects to `127.0.0.1:3000` on the host. | `http://localhost:3000` works exactly as in local development. No Tailscale feature needed. | Client code (a listener and a byte pipe). Not usable from the phone browser. |
| **`tailscale serve`** | `tailscale serve --bg --https=3000 3000` gives `https://<host>.<tailnet>.ts.net:3000` with a valid certificate. Flags `--bg`, `--https`, `--tcp`, and target `unix:/path` exist in the local 1.98.2 CLI. | Real HTTPS. Works on the phone. Zero client code. | Needs HTTPS enabled for the tailnet. One command for each port. The daemon must add and remove entries. |
| SSH `-L` | `ssh -N -L 3000:127.0.0.1:3000 host` | Zero daemon code | A second connection to manage. No iPhone. |
| Reverse proxy in the daemon | Route by `Host` header, as Paseo does with `<script>--<branch>--<project>.localhost` | Stable names for each workspace | Needs wildcard DNS and certificates for remote use (VERIFIED S7). |

Recommendation: the daemon reports listening ports of each workspace (`ports.changed`). On the Mac, use the tunnel. On the phone, use `tailscale serve`. Evidence for the commands: VERIFIED S48 (docs and local CLI help).

**iOS Simulator and device builds on the host.**

- `xcrun simctl io <device> screenshot --type=jpeg -` writes an image to stdout. `recordVideo --codec=h264|hevc` writes a file. `simctl io` has no input operation (local check, Xcode 27 beta, S62).
- v1: a preview pane that polls a screenshot once or twice a second, plus buttons for `simctl launch`, `terminate`, and `openurl`. For full control, a button that opens macOS Screen Sharing to the host (`open vnc://<host>`). Both need a logged-in GUI session on the host.
- Later: capture the Simulator window with ScreenCaptureKit, encode with VideoToolbox, send on a binary channel, and inject touches. This needs Screen Recording and Accessibility permission for the daemon (UNVERIFIED how well that works for a launch agent).
- Device builds: build on the host, then install with `xcrun devicectl` to a device that the host can reach, or use TestFlight when the phone is away (UNVERIFIED for a device behind a VPN).

### 2.8 Network path and identity (question 8)

**Tailscale facts (all VERIFIED today unless marked):**

| Topic | Fact | Source |
|---|---|---|
| Version | 1.104.5, released 3 Nov 2026. The laptop has 1.98.2. | S54, S55 |
| License | Client and `libtailscale`: BSD-3-Clause. | S50, S51 |
| Pricing | Personal: free, 6 users, unlimited user devices, 50 tagged resources. It "is only suitable for non-commercial use". Standard: 8 USD per user per month. Premium: 18 USD. | S46 |
| macOS variants | App Store and Standalone do not run before login and cannot be a Tailscale SSH server. Open source `tailscaled` can do both. Tailscale recommends Standalone. | S49 |
| Key expiry | 180 days by default. An expired key stops all connections. Disable it for the host in the admin console. Tagged devices have it off by default. | S53 |
| `tailscale serve` | Proxies a local port, a file, or `unix:/path.sock`. Needs HTTPS certificates enabled. Adds `Tailscale-User-Login` and `Tailscale-User-Name` headers, not for tagged devices, and strips them from incoming requests. | S48 |
| Peer identity | `tailscale whois [--json] ip[:port]`. LocalAPI: `GET /localapi/v0/whois?addr=`. | S50 |
| LocalAPI on macOS | The GUI variants expose LocalAPI on a localhost TCP port with a token: `/Library/Tailscale/ipnport` and `/Library/Tailscale/sameuserproof-<port>` (Standalone). The bundled CLI handles this. | S50 |
| Userspace dial | `tailscale nc <host> <port>` connects stdin and stdout to a tailnet port. `DialTCP` and `UserDial` in the LocalAPI client are marked "stable API". | S50 |
| Embedding | `tsnet` has `Listen`, `ListenTLS`, `Dial`, `LocalClient`. `libtailscale` is the C library. `TailscaleKit` (in `libtailscale/swift`) builds for macOS and iOS, needs Xcode 16.1+, supports Swift 6, and includes a `URLSession` extension. | S50, S51 |
| Grants | `{"grants":[{"src":["user@example.com"],"dst":["tag:server"],"ip":["tcp:443"]}]}`. Grants can do all that ACLs do and add app capabilities. | S52 |
| Other VPNs | Tailscale documents two workarounds for a CGNAT clash: userspace networking mode and a split tunnel. | S47 |
| iPhone | The Tailscale iOS app must be installed and its VPN must be on. iOS allows one VPN at a time. | UNVERIFIED |

**The NordVPN conflict: root cause found on the laptop (local check, S55).** With NordVPN 10.14.1 connected, its tunnel interface has an address inside the Tailscale range and a /10 mask:

```
utun6: inet 100.87.179.24 --> 100.87.179.24 netmask 0xffc00000
default  100.87.179.24  UGScg  utun6
```

`0xffc00000` is /10. So NordVPN's interface owns all of 100.64.0.0/10 as an on-link network, which is exactly the range of every tailnet address. Tailscale was stopped on the laptop at the time of the check. This matches the owner's note that NordVPN must be disconnected and that "Meshnet off" is not enough.

Workarounds, best first:

1. **Dial through userspace Tailscale, not through the OS route table.** Two forms:
   - Now: the client runs `/usr/local/bin/tailscale nc <host> <port>` and uses its stdin and stdout as the byte stream. `tailscaled` makes the connection itself, so the /10 route of NordVPN does not matter. This is the Zed pattern (a helper process is the carrier). It needs the Tailscale app to run at the same time as NordVPN.
   - Later: embed TailscaleKit in the client. The app is then its own tailnet node in userspace. No OS route, no dependency on the Tailscale app, and the same code works in the iPhone app next to another VPN. Cost: a Go runtime in the app and one more node for each client.
2. **Try the IPv6 tailnet address** of the host (`fd7a:115c:a1e0::/48`). NordVPN's /10 is IPv4 only. Five-minute test: `tailscale ip -6` on the host, then `ssh <user>@<that address>` from the laptop with NordVPN on.
3. **Disconnect NordVPN** while the IDE is in use. This is today's practice.
4. Not useful: a custom Tailscale IP pool (it stays inside 100.64.0.0/10), and app-based split tunneling in NordVPN (it sends the app's traffic to the physical interface, which cannot reach a tailnet address).

All four are UNVERIFIED in practice. Item 1 and item 2 are prototype P3 in section 5.

**What the daemon binds to (v1):**

- A Unix socket for local clients: directory mode 0700, socket mode 0600, and a peer user ID check. Keep the path short: `sun_path` is 104 bytes on macOS (local check, S62).
- TCP on the tailnet IPv4 and IPv6 addresses, one fixed high port. Watch for address changes and bind again. No listener when Tailscale is down.
- Never `0.0.0.0`. Never a loopback TCP port.
- A tailnet grant that lets only the owner's devices reach that port.
- Alternative to test: the daemon listens only on the Unix socket and `tailscale serve unix:/path.sock` publishes it with HTTPS. This removes the TCP listener. It may not work with the sandboxed GUI variants (UNVERIFIED).

**People without Tailscale: alternatives.**

| Option | What it gives | Cost and risk | Verdict |
|---|---|---|---|
| SSH tunnel | `ssh -N -L /local.sock:/remote.sock host`. OpenSSH supports socket-to-socket forwards (local check: OpenSSH 10.3). The client then uses the exact "Local" code path. Auth is SSH. | Mac client only, unless the iPhone app embeds an SSH library. The host needs a reachable SSH port. | Second carrier for v1.x. Very little code. |
| Plain WireGuard | Same as a tailnet: bind to the WireGuard address. | The user manages keys and routes. | Works with no change. |
| Cloudflare Tunnel | `cloudflared` (Apache-2.0, 2026.10.7) publishes the WebSocket on a public hostname. | TLS ends at Cloudflare, so the content is visible to it unless the app encrypts end to end. | Only together with the Noise layer. |
| iroh | 1.4.1 (22 Oct 2026). Dial by public key, QUIC, hole punching, relay fallback. `iroh-ffi` 1.2.0 has Swift bindings (SwiftPM, xcframework for iOS and macOS). | Native in Rust. Through FFI in Swift. Keys are Ed25519, so not in the Secure Enclave. Public relays are a shared service. | Strong candidate for "bring your own host" if the daemon is Rust. |
| Own relay + Noise + QR pairing | Paseo's design: the daemon dials out to a relay, the QR code carries the daemon's public key in a URL fragment, both ends run `Noise_NK_25519_ChaChaPoly_SHA256`, each frame has a counter nonce. | A relay to run. Paseo's first version (NaCl box with random nonces) had no replay protection: a recorded session could be replayed (their issue 359). Use Noise from the start. | The general answer for other people's hosts and for phones without a VPN. |

Evidence: VERIFIED S1, S6 (Paseo), S61 (iroh), S57 (cloudflared), S62 (ssh).

**Recommendation.** v1: Tailscale direct. v1.x: `tailscale nc` carrier (NordVPN) and SSH socket forward (no Tailscale). v2: a secure-channel layer (Noise NK plus the device signature) under the same messages, then a relay. v3: QUIC or iroh if measurements or "bring your own host" need it. The message layer does not change in any step.

### 2.9 Authentication, authorization, and threat model (question 9)

**Keys.**

- **Device key:** P-256 signing key made in the Secure Enclave (`SecureEnclave.P256.Signing.PrivateKey`). The Secure Enclave supports P-256 (since iOS 13 and macOS 10.15) and, from 26.0, ML-KEM and ML-DSA. It has no Curve25519 (P-256 and the 26.0 types VERIFIED S43. "No Curve25519" UNVERIFIED: no such type exists in the documentation).
- **Host key:** P-256 signing key made at first run, file mode 0600 in the daemon state directory. The client pins it at pairing, as SSH does with `known_hosts`.
- Consequence for the relay step: Noise static keys are Curve25519 and cannot live in the Secure Enclave. So use Noise NK (only the host has a static Noise key) and let the device prove itself with a Secure Enclave signature over the Noise handshake hash.

**Pairing.**

1. First Mac: the app runs `ssh <host> 'ided pair --json'` with the SSH key that already works. The daemon prints a 128-bit one-time secret (10 minutes, single use), its host public key, and its endpoints.
2. The app makes its device key and connects. `hello.pair` carries the device public key, a device name, and an HMAC of the handshake with the secret.
3. The daemon stores the device and sends a "device added" notice to all connected clients.
4. iPhone later: a paired Mac asks the host for a new secret (`host.pair.create`) and shows a QR code. An existing device approves a new device.

**Every connect.** `hello` (client nonce) -> `challenge` (host nonce + host signature) -> `auth` (device signature over both nonces, host ID, and device ID) -> `welcome`. No token is stored on the client. The signature takes a few milliseconds and needs no user prompt. A resume ticket can remove one round trip later.

**Lifetimes and revocation.** Pairing secret: 10 minutes, one use. Session: the life of the connection. Device key: until revoked. `host.devices.revoke` (or `ssh <host> 'ided devices revoke <id>'`) deletes the public key and closes that device's sockets at once.

**Second check.** For a TCP connection the daemon runs `tailscale whois --json <remote ip:port>`. It rejects a peer that the expected user does not own. It also rejects a connection that comes from the host's own node: local clients must use the Unix socket (UNVERIFIED that `whois` reports the host itself for such a connection: test it).

**Browser attacks.** A WebSocket server on localhost is reachable from any web page, and the same-origin policy does not stop it. CVE-2025-52882 was exactly this in the Claude Code IDE extensions: a missing origin check on a localhost WebSocket (CVSS 8.8, fixed June 2025, S58, read from search summaries: UNVERIFIED in detail). Controls here: no loopback TCP listener at all, reject any HTTP request that has an `Origin` header, check the `Host` header against the tailnet names (Paseo does this against DNS rebinding, VERIFIED S1), require the subprotocol `ide.v1`, and use no cookie or other ambient credential.

**Audit log.** An append-only table on the host: time, device ID, tailnet node, remote address, event (`connect`, `auth_fail`, `pair`, `revoke`, each mutating command with its method and workspace), result. No key presses and no file content.

**Threat model.**

| Attacker position | What the attacker can do with this design | Controls |
|---|---|---|
| Internet, outside the tailnet | Nothing. There is no public listener. | No Funnel. No router port forward. Bind to tailnet addresses only. |
| On the network path (Wi-Fi, ISP) | See WireGuard ciphertext: sizes and timing. | WireGuard. Noise layer later. |
| Another device or shared user in the tailnet | Reach the TCP port and start a handshake. The handshake fails without a paired device key. Can flood connections. | Grant limits the port to the owner's devices. Device signature. Rate limit. `whois` owner check. |
| Tailscale control plane compromised | Add a rogue node. It still fails the handshake. With a swapped node key it could sit in the middle of a plain WebSocket and take over a session after auth. | Accepted in v1. Noise with channel binding closes it. Tailnet Lock reduces it (UNVERIFIED). |
| Other macOS user on the host (the CI runner user) | Cannot open the Unix socket. Can reach the TCP listener through the host's own tailnet address, and fails the handshake. Can see process arguments and can reach any dev server that listens on the host's localhost. | Socket permissions and peer user ID check. Reject connections from the host's own node. No secret in a command line. State directory 0700. Tell the user that host-local dev servers are open to other local users. |
| Process of the same user on the host (an agent after prompt injection, an npm script) | Everything: the socket, the state database, the host key, the agent logins. It can pair a new device. | Outside what a wire protocol can stop. Notice to all clients when a device is added. Audit log. Sandbox for agents later. |
| Malicious web page in a browser on the laptop or the host | Nothing. Browsers cannot open a Unix socket. The TCP listener rejects `Origin`, checks `Host`, and needs a device signature. | See "Browser attacks". |
| Stolen pairing secret or QR code | Pair a device within 10 minutes, if the attacker can also reach the daemon. | Single use. Short life. Notice on all clients. Optional confirmation on a paired device. |
| Stolen laptop or phone, unlocked | Full access for as long as the attacker holds the device. | Revoke from another device or over SSH. Optional user-presence requirement on the key for destructive commands. |
| Copy of the client's disk or backup | Nothing. The key blob is useless outside that Secure Enclave. | Secure Enclave. |
| Compromised or malicious host, against the client | Send hostile terminal bytes (clipboard write with OSC 52, title report tricks), hostile HTML in a preview, hostile file names for a local sync, hostile links. | The client treats all host data as untrusted. Limit OSC 52 and hyperlinks. Previews run without network and without access to app data. Never run a host-supplied command on the laptop. The Local daemon takes commands only from the local app. |
| Relay operator (later) | Delay or drop frames. See sizes and timing. | Noise NK + device signature. Counter nonces stop replay. |

### 2.10 "Local" as a host (question 10)

| Option | Same code path as remote | Survives app quit | Works for a Linux host later | Verdict |
|---|---|---|---|---|
| In-process engine | No: a second lifecycle and no socket | No | Not relevant | Only as a test transport |
| **Bundled helper daemon over a Unix socket** | Yes: the same daemon binary, the same frames | Yes | Yes | **Choose this** |
| XPC service | No: a different message model, Apple only | Depends | No | Reject |

Details:

- Ship the daemon inside the app bundle. Register it as a launch agent with `SMAppService.agent(plistName:)` (macOS 13+, VERIFIED S44). Local terminals then survive an app restart and an app update.
- The client connects with `NWEndpoint.unix(path:)` and the same WebSocket options. The handshake skips the challenge: socket permissions and the peer user ID are the authentication.
- WebSocket over a Unix socket with `NWProtocolWebSocket` is UNVERIFIED. If it fails, use a 4-byte length prefix and a 1-byte kind on the socket. The message layer above is the same.
- Version skew exists for Local too: a helper that outlived an app update is older than the app. The app reads `welcome.serverInfo.build` and restarts the helper when no terminal is running, or asks the user. This is the same update path as for a remote host.

### 2.11 Sync for "run locally" (question 11, later)

| Tool | Version and state | License | Model | Fit |
|---|---|---|---|---|
| **Mutagen** | 0.18.1 (24 Feb 2025). Last push April 2026. Owned by Docker. | MIT for the core. Code under `sspl/` is SSPL and is in official release builds since 0.17. A build without `--sspl` is MIT only. | An agent on the host over SSH. Modes: `two-way-safe`, `two-way-resolved` (alpha wins), `one-way-safe`, `one-way-replica`. | Best model. Risk: slow maintenance and the SSPL parts. Call the user's installed binary. Do not bundle the official build. |
| Syncthing | 2.1.7 (21 Oct 2026). Very active. | MPL-2.0 | Always-on peer-to-peer. Conflicts become `<name>.sync-conflict-<date>-<time>-<modifiedBy>.<ext>` files, and those files sync too. | Too heavy and too slow to settle for an edit-run loop. |
| rsync | macOS ships `openrsync` (protocol 29, "rsync version 2.6.9 compatible"). Upstream rsync is GPL-3.0. | BSD-style for openrsync (UNVERIFIED), GPL-3.0 upstream | One-shot copy. No watch. | Good for a manual "pull now". Not a sync. |
| **Custom one-way replica on our protocol** | To build | Own code | The `fs` stream already gives changes and hashed reads. Mirror host to laptop. Write local edits back with `fs.write {baseRev}`. | Small, and it has one conflict rule for editor and sync. Second choice after a Mutagen trial. |

Evidence: VERIFIED S59, S60. Local check for `openrsync` S62.

**Exclude:** `.git/` (run needs the working tree, and a two-way sync of `.git` while agents commit can corrupt it), `node_modules/`, `.next/`, `dist/`, `build/`, `.turbo/`, `.cache/`, `DerivedData/`, `.build/`, `Pods/`, `.venv/`, `target/`, `*.log`, `.DS_Store`, and all that git ignores. Install dependencies again on the laptop: a later Linux host has other binaries.

**Conflict rule:** the host wins. Agents write there. Use `one-way-replica` (host to laptop) for run-only. If local edits are needed, use `two-way-resolved` with the host as alpha, or the custom design where a local edit is a normal `fs.write` with `baseRev`.

### 2.12 Draft protocol outline (question 12)

**Layers.** Carrier (WebSocket on TCP, WebSocket or length-prefixed frames on a Unix socket, later stdio of a helper, QUIC streams) -> secure channel (nothing in v1, Noise later) -> messages (text = one JSON message, binary = one frame with the 16-byte header).

**Connect.** `GET /v1/ws` with `Sec-WebSocket-Protocol: ide.v1`. A request with an `Origin` header gets 403. `GET /v1/health` returns only `ok` and the protocol range.

**Handshake (JSON, proto3 mapping).**

```
C -> H  {"hello":{"protocol":{"min":1,"max":1},
                  "client":{"kind":"mac","appVersion":"0.1.0","build":17},
                  "deviceId":"d_01JC...","sessionId":"S_8fk2","role":"main",
                  "caps":["term.snapshot.v1","blob.resume"],"clientNonce":"<b64 32 bytes>"}}
H -> C  {"challenge":{"protocol":1,"hostId":"h_3k9...","hostNonce":"<b64>","hostSig":"<b64>"}}
C -> H  {"auth":{"deviceSig":"<b64>","resume":[ ...see the example below... ]}}
H -> C  {"welcome":{"sessionId":"S_8fk2","hostTime":1794312000123,
                    "serverInfo":{"daemonVersion":"0.1.0","build":17,"os":"macos","arch":"arm64",
                                  "features":["term.snapshot.v1","ports"],"minClientBuild":10},
                    "limits":{"maxFrame":65536,"maxJson":1048576},
                    "resume":[ ... ]}}
   or   {"reject":{"code":"unknown_device|revoked|protocol_unsupported|update_required",
                   "minClientBuild":10,"message":"..."}}
```

Signatures cover a label, both nonces, `hostId`, and `deviceId`. On the Unix socket the host skips `challenge` and `auth.deviceSig`.

**Envelope after `welcome`.**

| Direction | Message | Fields |
|---|---|---|
| C -> H | `req` | `id` (UUIDv7), `method`, `params`, `deadlineMs?` |
| H -> C | `res` | `id`, `ok {...}` or `err {code, message, retryable, details}` |
| H -> C | `ev` | `ch`, `seq`, `at`, one event kind. For log streams. |
| H -> C | `state` | `ch`, `rev`, one state kind. For state streams. |
| both | `ping` / `pong` | `t`, and `hostTime` in `pong` |
| H -> C | `goaway` | `reason` (`restart`, `upgrade`), `retryAfterMs` |
| C -> H | `bye` | `reason` (`background`, `quit`). The host stops sending at once. |

Close codes: 4001 auth failed, 4002 update required, 4003 protocol error, 4008 slow consumer, 4009 replaced by a newer socket of the same session, 4010 device revoked, 1012 restart.

**Request types (v1 list).**

| Group | Methods |
|---|---|
| Streams | `stream.open {ch, stream, cursor?, opts?}`, `stream.close {ch}`, `stream.fetch {ch, after, limit}` |
| Host | `host.info`, `host.devices.list`, `host.devices.revoke`, `host.pair.create`, `device.registerPush` |
| Workspace | `workspace.create`, `workspace.rename`, `workspace.setStatus`, `workspace.archive`, `workspace.runScript` |
| Chat | `session.create`, `session.send {clientItemId, text, attachments, model}`, `session.interrupt`, `session.answerPermission`, `session.setModel`, `session.history {before, limit}`, `session.fork`, `session.close` |
| Terminal | `term.create {workspace, target, cwd, cols, rows}`, `term.close`, `term.claimSize` |
| Files | `fs.list`, `fs.stat`, `fs.read`, `fs.write {baseRev}`, `fs.create`, `fs.rename`, `fs.delete`, `fs.setInterest {ch, dirs, files}` |
| Git | `git.diff {path, rev}`, `git.blob {oid}`, `git.discard`, and the commit and pull request actions that the product needs |
| Blobs | `blob.put.begin`, `blob.put.end`, `blob.get` |
| Ports | `tunnel.open {port}` (first message on a `tunnel` socket), `ports.publish {port}` (runs `tailscale serve`) |

**Event and state types.**

| Stream | Kinds |
|---|---|
| `host` (log) | `workspace.upsert`, `workspace.remove`, `session.upsert` (title, state, unread, last line), `session.remove`, `terminal.upsert`, `terminal.remove`, `checks.upsert`, `account.usage`, `ports.changed`, `device.added`, `host.notice` |
| `session:<id>` (log) | `turn.start`, `item.upsert` (user text, assistant text, tool call, permission request, notice. Each has `fallbackText`), `item.delta` (append text, live only), `permission.resolved`, `turn.end {usage, stopReason}` |
| `term:<id>` (log, binary) | Binary frames, plus JSON `term.title` and `term.exit {code}` |
| `fs:<workspace>` (state) | `dir.changed {path, rev}`, `file.changed {path, rev or deleted}`, `overflow` |
| `git:<workspace>` (state) | `git.status {rev, base, head, files, additions, deletions}`, `checks.status` |

**Binary frame types.**

| Type | Name | Direction | Payload | `offset` field |
|---|---|---|---|---|
| 0x01 | `TERM_OUT` | H -> C | PTY bytes | Output offset of the first byte |
| 0x02 | `TERM_IN` | C -> H | Input bytes | Input offset for this attachment |
| 0x03 | `TERM_RESIZE` | C -> H | cols u16, rows u16, pixel width u16, pixel height u16 | 0 |
| 0x04 | `TERM_SIZE` | H -> C | cols u16, rows u16 | Output offset where the size changed |
| 0x05 | `TERM_SNAP_BEGIN` | H -> C | cols u16, rows u16, scrollback lines u32 | Output offset that the snapshot equals |
| 0x06 | `TERM_SNAP_DATA` | H -> C | ANSI restore bytes | Offset inside the snapshot |
| 0x07 | `TERM_SNAP_END` | H -> C | empty | Same as in BEGIN |
| 0x08 | `TERM_ACK` | C -> H | empty | Output offset processed by the client |
| 0x10 | `BLOB_DATA` | both | File bytes. FIN flag on the last chunk. | File offset |
| 0x11 | `BLOB_ACK` | both | empty | File offset received |
| 0x20 | `TUNNEL_DATA` | both | Raw TCP bytes (tunnel sockets only) | Stream offset |
| 0x21 | `TUNNEL_END` | both | u8 reason | 0 |

**Example: reconnect after 40 minutes with the lid closed.** Before the break the client had: `host` at `{h7Q, 9120}`, chat `s_42` at `{a1, 388}`, terminal `t_7` processed to byte 1,482,113, `README.md` open at `sha256-AAA`, git status `g_19`, and one prompt in the outbox (sent, no response seen).

```
C -> H  hello      (same deviceId, same sessionId S_8fk2)
H -> C  challenge
C -> H  auth {deviceSig, resume:[
          {ch:1, stream:"host",          cursor:{epoch:"h7Q", seq:9120}},
          {ch:2, stream:"session:s_42",  cursor:{epoch:"a1",  seq:388}},
          {ch:3, stream:"term:t_7",      offset:1482113, inputOffset:5120},
          {ch:4, stream:"fs:w_3",        dirs:["","src"], files:[{path:"README.md", rev:"sha256-AAA"}]},
          {ch:5, stream:"git:w_3",       rev:"g_19"} ]}
H -> C  welcome {resume:[
          {ch:1, mode:"delta",    from:9121, to:9160},
          {ch:2, mode:"reset",    epoch:"a1", head:1432, hasOlder:true},      (too many changes: newest turns only)
          {ch:3, mode:"snapshot", offset:9911020, inputOffset:5120},           (8.4 MiB behind, ring holds 8 MiB)
          {ch:4, mode:"state",    stale:[{path:"README.md", rev:"sha256-BBB"}], dirsChanged:["src"]},
          {ch:5, mode:"state",    rev:"g_23"} ]}
H -> C  ev {ch:1, seq:9121 ...} ... ev {ch:1, seq:9160 ...}                    (40 directory events, applied in order)
H -> C  ev {ch:2, seq:1432, item.upsert ..., covers:{from:389, to:1432}} ...   (newest complete turns)
H -> C  [TERM_SNAP_BEGIN ch3 off=9911020 120x40] [TERM_SNAP_DATA ...] [TERM_SNAP_END]
H -> C  [TERM_OUT ch3 off=9911020 ...]                                         (live output continues)
H -> C  state {ch:5, rev:"g_23", git.status {...}}
C -> H  req {id:"0192f3...", method:"session.send", params:{session:"s_42", clientItemId:"0192f3...", text:"..."}}
H -> C  res {id:"0192f3...", ok:{duplicate:true, itemSeq:1301}}                (the host had it: not run twice)
C -> H  req {id:"0192f4...", method:"fs.read", params:{path:"README.md", ifNoneMatch:"sha256-AAA"}}
```

The client shows cached content with a "reconnecting" mark during this exchange, and removes the mark for each stream when its resume answer is applied. A socket that is connected does not prove that a view is current (Paseo's rule, VERIFIED S4).

---

## 3. Options compared

### 3.1 Transport

| | WebSocket / TCP | Raw QUIC | WebTransport | gRPC streams | SSH channels |
|---|---|---|---|---|---|
| Stream isolation on packet loss | No | Yes | Yes | No | No |
| Survives a network change | Through WireGuard only | Yes, native | Yes | No | No |
| Swift client API | `NWConnection` (mature), `URLSession` | `NWConnectionGroup` (mature), `NetworkConnection` (new, had listener bugs) | Safari only | `grpc-swift-2` | Library needed on iPhone |
| Swift daemon on Linux | `swift-nio` | No mature option (UNVERIFIED) | No | Yes | `swift-nio-ssh` |
| Rust daemon | `tokio-tungstenite` | `quinn` 0.11 | `wtransport` (UNVERIFIED) | `tonic` | `russh` (UNVERIFIED) |
| Unix socket for Local | Yes | No | No | Yes | Yes |
| Passes proxies, `tailscale serve`, relays | Yes | UDP often blocked | Partly | HTTP/2 only | Port 22 |
| TLS certificate needed | No on a tailnet | Yes | Yes | In practice yes | No (host keys) |
| Work to build | Low | High | High | Medium | Medium |
| **Verdict** | **v1** | Later, behind the same messages | Only for a browser client | No | Bootstrap and fallback carrier |

### 3.2 Number of connections

| | One socket for all | Main + bulk and tunnel on demand | One socket for each terminal |
|---|---|---|---|
| Ordering between chat and terminal | Total | Total inside main | None |
| Bulk transfer can delay key echo | Yes | No | No |
| Handshakes at reconnect | 1 | 1 (others are lazy) | 1 + number of terminals |
| Complexity | Lowest | Low | Medium |
| **Verdict** | Acceptable start | **Choose** | No |

### 3.3 Network path

| | Tailscale direct | `tailscale nc` or TailscaleKit | SSH socket forward | Own relay + Noise | iroh |
|---|---|---|---|---|---|
| Works with NordVPN on | No (today) | Probably (test P3) | Only if SSH can reach the host | Yes | Yes |
| Needs a Tailscale account | Yes | Yes | No | No | No |
| iPhone | Tailscale app + VPN on | TailscaleKit: no VPN profile | SSH library | Yes | Yes (FFI) |
| End-to-end encryption | WireGuard | WireGuard | SSH | Noise | TLS 1.3 by key |
| Extra moving parts | None | A helper process or a Go runtime | One `ssh` process | A relay server | A library and relays |
| **When** | **v1** | v1.x | v1.x | v2 | v3 option |

### 3.4 Schema and encoding

| | Hand-written Codable JSON | **Protobuf schema, JSON wire** | Protobuf binary | MessagePack / CBOR |
|---|---|---|---|---|
| Readable on the wire | Yes | Yes | No | No |
| One schema for Swift and Rust | No | Yes | Yes | No |
| Automatic break detection | No | `buf breaking` | `buf breaking` | No |
| Unknown fields and enum values | Manual care | Built in | Built in | Manual care |
| Later switch to a compact wire | Rewrite | Capability flag | Done | Done |

---

## 4. Risks and unknowns

1. **NordVPN.** The cause is clear, the fixes are not tested. If userspace dialing does not work next to NordVPN, the owner must disconnect NordVPN, or the relay path moves forward.
2. **WebSocket over a Unix socket with Network.framework** is not confirmed. The fallback (length-prefixed frames) is small but is a second carrier.
3. **Secure Enclave keys in a Developer ID app and in a command-line tool.** Entitlement and signing requirements are not confirmed. Fallback: a Keychain key, which is weaker.
4. **Snapshot quality.** The whole terminal resume depends on a host-side emulator that can serialize its state to ANSI. SwiftTerm's headless engine needs a serializer of the quality of xterm's serialize addon. If the daemon is Rust, the emulator crate must offer the same.
5. **Daemon restart.** If the daemon holds the PTYs, an upgrade kills every agent. A small separate PTY holder process is necessary, and terminal epochs must follow its life, not the daemon's. VS Code and Paseo both use a separate process (VERIFIED S23, S5).
6. **Host after reboot.** The Tailscale GUI variants do not run before login (VERIFIED S49), and agent logins in the Keychain need an unlocked user session. Until a user logs in on the home Mac, nothing is reachable.
7. **Tailscale Personal plan** is "only suitable for non-commercial use" (VERIFIED S46). Use for paid work may need the Standard plan (8 USD per user per month). This is a legal reading for the owner.
8. **Two JSON mappers.** `swift-protobuf` and Rust `pbjson` must produce and accept the same proto3 JSON, including 64-bit integers as strings. Fixtures must cover this from day one.
9. **Write races.** An agent can change a file between the hash check and the rename. The design reduces the window and does not close it.
10. **iPhone notifications.** A suspended app has no socket. "Agent needs you" needs APNs, so the host needs an APNs key, or a push relay exists. For other people's hosts a push relay is unavoidable.
11. **Input replay window (2 s)** and **destructive command age (30 s)** are judgment values. Test them with real use.
12. **Head-of-line blocking** on one socket is expected to be small with 64 KiB frames. This is a prediction until P6 measures it.
13. **Same-user processes on the host** can control the daemon. No protocol feature fixes this. It needs an agent sandbox, which is another topic.
14. **Unverified items** are marked in the text: Matrix `since` details, `whois` for self connections, `tailscale serve` to a Unix socket on GUI macOS, iOS one-VPN rule, QUIC server options for Swift on Linux, ATS and HTTP/2 WebSocket details in `URLSession`.

---

## 5. What to prototype first

| # | Prototype | Time | Pass condition |
|---|---|---|---|
| P1 | **Carrier spike.** A 200-line daemon with a WebSocket on the tailnet address and on a Unix socket. A Swift client with `NWConnection` + `NWProtocolWebSocket` for both. Echo and ping. | 1 day | Both carriers work with one client code path. Round-trip time and reconnect time are measured on the real link. Lid close for 5 s, 5 min, and 1 h all recover. |
| P2 | **Terminal stream.** PTY -> ring buffer with offsets -> frames. Client acks. Headless emulator snapshot. Two viewers with different sizes. | 1 to 2 days | `yes` runs and Control-C stops it in under 150 ms. A slow viewer does not slow the PTY. Resume after 3 s is an exact delta. Resume after a long break shows the correct screen from a snapshot. |
| P3 | **NordVPN matrix.** With NordVPN connected: (a) Tailscale app on + `tailscale nc <host> <port>`, (b) the host's IPv6 tailnet address, (c) the TailscaleKit example app. Also record `route -n get <host ip>` in each case. | Half a day | At least one path reaches the host with NordVPN on. |
| P4 | **Auth spike.** Secure Enclave P-256 key in the Mac app. Pair over `ssh`. Challenge and both signatures. `tailscale whois --json`. A web page that tries to open the socket. Connection as the CI user on the host. | 1 day | A paired device connects in under 5 round trips. The web page, the CI user, and an unpaired tailnet device all fail. Revoke closes a live socket. |
| P5 | **Sync and compatibility harness.** One chat stream with `{epoch, seq}`, `current`/`delta`/`reset`, command dedupe. `.proto` + `buf breaking` in CI. Recorded fixtures replayed in both directions. | 1 to 2 days | Kill the socket at random points 1,000 times: no lost, repeated, or reordered item. An edit that removes a field fails CI. |
| P6 | **Head-of-line test.** Type in a terminal while the host sends a 5 MiB history page, first on the main socket, then on a bulk socket. | Half a day | Key echo p95 stays under 1.5 times the idle value. If not, bulk moves to its own socket by default. |

Order: P1, P3 (it can change the carrier list), P2, P4, P5, P6.

---

## 6. Sources

All read on 10 Nov 2026 unless the text marks the claim UNVERIFIED.

| ID | Source |
|---|---|
| S1 | Paseo, `SECURITY.md`: https://github.com/getpaseo/paseo/blob/main/SECURITY.md |
| S2 | Paseo, protocol compatibility: https://github.com/getpaseo/paseo/blob/main/docs/protocol-compatibility.md |
| S3 | Paseo, architecture (WebSocket protocol): https://github.com/getpaseo/paseo/blob/main/docs/architecture.md |
| S4 | Paseo, timeline sync: https://github.com/getpaseo/paseo/blob/main/docs/timeline-sync.md |
| S5 | Paseo, terminal performance: https://github.com/getpaseo/paseo/blob/main/docs/terminal-performance.md |
| S6 | Paseo, relay endpoint security (Noise NK): https://github.com/getpaseo/paseo/blob/main/docs/relay-endpoint-security.md |
| S7 | Paseo, service proxy: https://github.com/getpaseo/paseo/blob/main/docs/service-proxy.md |
| S8 | Paseo, file observation: https://github.com/getpaseo/paseo/blob/main/docs/file-observation.md |
| S9 | Paseo, terminal binary frames: https://github.com/getpaseo/paseo/blob/main/packages/protocol/src/binary-frames/terminal.ts |
| S10 | Paseo, repository and license (Apache-2.0 in `LICENSE`): https://github.com/getpaseo/paseo |
| S11 | Happy, protocol: https://github.com/slopus/happy/blob/main/docs/protocol.md |
| S12 | Happy, realtime sync and RPC: https://github.com/slopus/happy/blob/main/docs/realtime-sync-and-rpc.md |
| S13 | Happy, encryption: https://github.com/slopus/happy/blob/main/docs/encryption.md |
| S14 | Happy, reliable HTTP messages plan: https://github.com/slopus/happy/blob/main/docs/plans/reliable-http-messages-api.md |
| S15 | Zed, `Envelope`: https://github.com/zed-industries/zed/blob/main/crates/proto/proto/zed.proto |
| S16 | Zed, length-prefixed framing: https://github.com/zed-industries/zed/blob/main/crates/remote/src/protocol.rs |
| S17 | Zed, reconnect, heartbeat, ack buffer: https://github.com/zed-industries/zed/blob/main/crates/remote/src/remote_client.rs |
| S18 | Zed, remote server sockets and idle timeout: https://github.com/zed-industries/zed/blob/main/crates/remote_server/src/server.rs |
| S19 | Zed, SSH transport (`ControlMaster`, `proxy`): https://github.com/zed-industries/zed/blob/main/crates/remote/src/transport/ssh.rs |
| S20 | VS Code, persistent protocol: https://github.com/microsoft/vscode/blob/main/src/vs/base/parts/ipc/common/ipc.net.ts |
| S21 | VS Code, remote agent connection: https://github.com/microsoft/vscode/blob/main/src/vs/platform/remote/common/remoteAgentConnection.ts |
| S22 | VS Code, `FlowControlConstants`: https://github.com/microsoft/vscode/blob/main/src/vs/platform/terminal/common/terminal.ts |
| S23 | VS Code, terminal recorder and pty service: https://github.com/microsoft/vscode/blob/main/src/vs/platform/terminal/common/terminalRecorder.ts and https://github.com/microsoft/vscode/blob/main/src/vs/platform/terminal/node/ptyService.ts |
| S24 | VS Code, local echo settings: https://github.com/microsoft/vscode/blob/main/src/vs/workbench/contrib/terminalContrib/typeAhead/common/terminalTypeAheadConfiguration.ts |
| S25 | VS Code, file etag: https://github.com/microsoft/vscode/blob/main/src/vs/platform/files/common/files.ts |
| S26 | Mosh: https://mosh.org/ |
| S27 | Mosh, prediction thresholds and frame timing: https://github.com/mobile-shell/mosh/blob/master/src/frontend/terminaloverlay.h and https://github.com/mobile-shell/mosh/blob/master/src/network/transportsender.h |
| S28 | Eternal Terminal: https://eternalterminal.dev/howitworks/ and https://github.com/MisterTea/EternalTerminal |
| S29 | tmux control mode: https://github.com/tmux/tmux/wiki/Control-Mode |
| S30 | Jupyter messaging: https://jupyter-client.readthedocs.io/en/stable/messaging.html |
| S31 | LSP 3.17: https://microsoft.github.io/language-server-protocol/specifications/lsp/3.17/specification/ |
| S32 | ACP: https://agentclientprotocol.com/protocol/initialization.md , https://agentclientprotocol.com/protocol/v2/overview.md , https://agentclientprotocol.com/rfds/streamable-http-websocket-transport.md |
| S33 | Replicache: https://doc.replicache.dev/concepts/how-it-works |
| S34 | Phoenix channels: https://phoenix.hexdocs.pm/channels.html |
| S35 | Matrix client-server API v1.19: https://spec.matrix.org/latest/client-server-api/ |
| S36 | xterm.js flow control: https://xtermjs.org/docs/guides/flowcontrol/ |
| S37 | RFC 4254 (SSH connection protocol): https://www.rfc-editor.org/rfc/rfc4254.txt |
| S38 | WireGuard roaming: https://www.wireguard.com/ |
| S39 | Apple Network framework docs: https://developer.apple.com/documentation/network/networkconnection , https://developer.apple.com/documentation/network/networklistener , https://developer.apple.com/documentation/network/quic , https://developer.apple.com/documentation/network/websocket , https://developer.apple.com/documentation/network/nwprotocolwebsocket/options , https://developer.apple.com/documentation/network/nwendpoint/unix(path:) , https://developer.apple.com/documentation/network/nwprotocolquic/options |
| S40 | Apple forum, QUIC with `NetworkListener`: https://developer.apple.com/forums/thread/791774 |
| S41 | WebKit, Safari 26.4 features: https://webkit.org/blog/17862/webkit-features-for-safari-26-4/ |
| S42 | Apple, App Transport Security scope: https://developer.apple.com/documentation/security/preventing-insecure-network-connections |
| S43 | Apple CryptoKit Secure Enclave: https://developer.apple.com/documentation/cryptokit/secureenclave/p256 , https://developer.apple.com/documentation/cryptokit/secureenclave/mlkem768 , https://developer.apple.com/documentation/cryptokit/secureenclave/mldsa65 |
| S44 | Apple `SMAppService`: https://developer.apple.com/documentation/servicemanagement/smappservice |
| S45 | Apple forums on background sockets (search summaries only): https://developer.apple.com/forums/thread/716118 , https://developer.apple.com/forums/thread/740698 |
| S46 | Tailscale pricing: https://tailscale.com/pricing |
| S47 | Tailscale and other VPNs: https://tailscale.com/docs/reference/faq/other-vpns |
| S48 | Tailscale Serve: https://tailscale.com/docs/features/tailscale-serve , plus `tailscale serve --help` of the local 1.98.2 CLI |
| S49 | Tailscale macOS variants: https://tailscale.com/docs/concepts/macos-variants |
| S50 | Tailscale source: https://github.com/tailscale/tailscale/blob/main/safesocket/safesocket_darwin.go , https://github.com/tailscale/tailscale/blob/main/client/local/local.go , https://github.com/tailscale/tailscale/blob/main/cmd/tailscale/cli/whois.go , https://github.com/tailscale/tailscale/blob/main/cmd/tailscale/cli/nc.go , https://github.com/tailscale/tailscale/blob/main/tsnet/tsnet.go |
| S51 | `libtailscale` and TailscaleKit: https://github.com/tailscale/libtailscale and https://github.com/tailscale/libtailscale/tree/main/swift |
| S52 | Tailscale grants: https://tailscale.com/docs/reference/syntax/grants and https://tailscale.com/docs/features/access-control/grants |
| S53 | Tailscale key expiry: https://tailscale.com/docs/features/access-control/key-expiry |
| S54 | Tailscale release 1.104.5: https://github.com/tailscale/tailscale/releases/latest |
| S55 | Local check on the laptop: `ifconfig`, `netstat -rn -f inet`, `tailscale version`, `tailscale status`, NordVPN `Info.plist` (10.14.1) |
| S56 | Buf breaking change rules: https://buf.build/docs/breaking/rules/ |
| S57 | GitHub API, versions and licenses: https://github.com/apple/swift-protobuf (1.39.0), https://github.com/apple/swift-nio (2.105.0), https://github.com/apple/swift-nio-ssh (0.15.1), https://github.com/orlandos-nl/Citadel (0.12.1), https://github.com/grpc/grpc-swift-2 (2.4.4), https://github.com/quinn-rs/quinn (0.11.x), https://github.com/cloudflare/cloudflared (2026.10.7), https://github.com/migueldeicaza/SwiftTerm (1.99.3, MIT), https://github.com/apple/swift-crypto (5.1.1), https://github.com/tmux/tmux (3.8) |
| S58 | CVE-2025-52882: https://nvd.nist.gov/vuln/detail/CVE-2025-52882 and https://securitylabs.datadoghq.com/articles/claude-mcp-cve-2025-52882/ |
| S59 | Mutagen: https://github.com/mutagen-io/mutagen/blob/master/LICENSE , https://github.com/mutagen-io/mutagen/releases , https://mutagen.io/documentation/synchronization/ |
| S60 | Syncthing: https://github.com/syncthing/syncthing (2.1.7, MPL-2.0) and https://github.com/syncthing/docs/blob/main/users/syncing.rst |
| S61 | iroh: https://github.com/n0-computer/iroh (1.4.1) and https://github.com/n0-computer/iroh-ffi (1.2.0) |
| S62 | Local checks: `xcrun simctl io` help, `man ssh` and `ssh -V` (OpenSSH 10.3p1), `/usr/bin/rsync --version` (openrsync), `sys/un.h` (`sun_path[104]`) |
| S63 | Paseo, connected hosts (several connection candidates for each host): https://github.com/getpaseo/paseo/blob/main/docs/connected-hosts.md |
| S64 | Apple forum, `libquic` crash report during path migration: https://developer.apple.com/forums/thread/829484 |
