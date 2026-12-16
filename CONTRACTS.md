# Bastion: contracts of part 1

Date: 11 Nov 2026. This file, `proto/`, the signature files and the acceptance tests are the contracts (IMPLEMENTATION.md section 1). They rank above the cards, ARCHITECTURE.md and PLAN.md. Only the lead changes them, in a commit of its own.

A builder reads the sections that its card names. Every number that code needs is in section 5. A builder never invents a number.

Section 13 lists what the lead decided here that ARCHITECTURE.md left open.

## 1. Words

| Word | Meaning |
|---|---|
| Host | A machine that runs the engine `bastiond` |
| Client | The Mac app, or the tool `bastion` |
| Carrier | What moves frames between a client and a host: a WebSocket, or the local socket |
| Frame | One unit on a carrier. A message frame or a terminal frame (section 2) |
| Message | A protobuf `ClientMessage` or `HostMessage` (`proto/bastion/v1/bastion.proto`) |
| Stream | A named flow that a client subscribes to: `host` or `term:<terminal_id>` |
| Handle | A number from 1 to 65535 that the client gives to one subscription |
| Epoch | A number of a stream that grows when its history breaks. The first one is 1 |
| Offset | The count of raw bytes of one terminal since it was made. It never starts again |
| Position | `{epoch, at}`. `at` is an offset for a terminal and a sequence number for `host` |
| Snapshot | Bytes that bring an empty terminal view to the current state of a terminal |

## 2. Frames

A frame is one binary WebSocket message, or one record on the local socket (2.3). The first byte is the kind. All numbers are little-endian.

### 2.1 Message frame

| Bytes | Field | Value |
|---|---|---|
| 0 | kind | `0x01` |
| 1 to the end | body | The protobuf bytes of `ClientMessage` (from a client) or `HostMessage` (from a host). Can be empty |

The whole frame is at most 1,048,576 bytes (1 MiB).

### 2.2 Terminal frame

| Bytes | Field | Type | Meaning |
|---|---|---|---|
| 0 | kind | u8 | `0x02` |
| 1 | flags | u8 | Bit 0 `FLAG_INPUT`. Bit 1 `FLAG_SNAPSHOT`. A receiver ignores the other bits |
| 2 to 3 | stream | u16 | The handle of the subscription |
| 4 to 7 | epoch | u32 | The epoch of the terminal |
| 8 to 15 | offset | u64 | See below |
| 16 to the end | payload | bytes | 1 to 65,520 bytes |

The whole frame is at most 65,536 bytes (64 KiB), header included. A frame with no payload is an error.

| Flags | Direction | `offset` | Payload |
|---|---|---|---|
| none | host to client | The offset of the first payload byte in the log | Bytes of the log |
| `FLAG_SNAPSHOT` | host to client | The index of the first payload byte in the snapshot | A part of a snapshot |
| `FLAG_INPUT` | client to host | 0 | Input for the process |

A terminal frame in the wrong direction is an error: `FLAG_INPUT` at a client, or no `FLAG_INPUT` at a host.

### 2.3 Records on the local socket

A Unix socket is a byte stream. Each frame travels as one record: a u32 length, then that many bytes. The length is 1 to 1,048,576. A length outside that range is an error, known after 4 bytes.

### 2.4 Errors of a frame, and the JSON form

- A bad frame closes the connection. The host sends `goodbye` with `BAD_FRAME` first when it can. Bad frames: no bytes, an unknown kind, over the limit, a terminal frame under 17 bytes, a wrong direction, protobuf that does not parse, an envelope with no body, a WebSocket text message.
- An unknown protobuf field is not an error. An unknown enum number is not an error.
- `bastion frames --json` prints one line for each frame. A message frame: `{"kind":"message","direction":"client","message":{...}}`, with the proto3 JSON form of the envelope. A terminal frame: `{"kind":"terminal","flags":1,"stream":3,"epoch":2,"offset":"0","payload_len":5,"payload":"aGVsbG8="}`. No other program maps a frame to JSON.

### 2.5 Golden frames

`tests/fixtures/frames/` holds one `.bin` file for each kind of frame, and `manifest.json`. `scripts/gen-golden-frames.py` makes them from the `.textproto` files in `src/` with `protoc`, which is neither of our two codecs. The Rust codec and the Swift codec must each read every file and write the same bytes again.

## 3. The schema, IDs and names

- The schema is `proto/bastion/v1/bastion.proto`. Its head lists four rules: additive changes only, fields in rising number order with a oneof last, no maps, no absolute host path.
- An ID is a UUID of version 4 in lower case with hyphens, 36 characters. Commands, terminals, devices, sessions and hosts use it. The client makes command, device and session IDs. The host makes terminal and host IDs.
- Stream names: `host` and `term:<terminal_id>`.
- `PROTOCOL_VERSION` is 2, with `PROTOCOL_VERSION_MIN` 1 (part 7: CONTRACTS-7.md section 2).
- The build string is opaque. It is information, not a check (CONTRACTS-7.md 2.1): a build that differs is one `info` line in the engine log. A plain build has the string `dev`. The deploy script sets the commit.

## 4. A connection

### 4.1 Steps

1. The carrier opens. For a WebSocket, the checks of section 11.1 come first.
2. The client sends `hello` as its first frame, within 10 seconds. From part 7 the first frame is `hello` or `pair_request` (CONTRACTS-7.md 4.3).
3. The host checks, in this order: the version range of CONTRACTS-7.md 2.2 (in place of the build match of part 1), then the device and its token. A keyed `hello` goes through CONTRACTS-7.md 3.2.
4. The host sends `welcome`, or `reject` and closes.
5. The host handles each entry of `hello.resume` as a `subscribe`.
6. After `welcome`, any message can travel. A second `hello` is a bad frame.

### 4.2 The reject table

Each line has a test in the conformance suite (`engine/net/tests/common/`), with the name `conf_reject_<case>`, except the row `build`, whose test is `conf_build_differs_is_accepted` (CONTRACTS-7.md 2.2). `conf_welcome` expects `protocol` 2.

| Case | What the client did | Answer of the host |
|---|---|---|
| `silent` | No frame for 10 seconds | Close. No message |
| `not_hello` | A first frame that is not `hello` or `pair_request`, or that is over `MAX_HELLO_BYTES` | `goodbye` with `BAD_FRAME`, close |
| `protocol` | The range `protocol_min` to `protocol` of `hello` has no version in common with the host (CONTRACTS-7.md 2.2; the test sends 3 to 3). A range that is not one (`protocol` 0, or `protocol_min` above it) is a bad frame | `reject` `UPDATE_REQUIRED`, with `host_build`, and, for a client that said 2 or more, `protocol_min` and `protocol_max` of the host |
| `build` | `hello.build` is not the build of the host | Not a refusal: `welcome` (CONTRACTS-7.md 2.1 rule 2) |
| `unknown_device` | A device ID that the host does not know | `reject` `UNKNOWN_DEVICE` |
| `wrong_token` | A known device with a wrong token | `reject` `UNKNOWN_DEVICE` (the same answer) |
| `revoked` | A revoked device, with any token | `reject` `REVOKED` |
| `too_large` | A frame over 1 MiB, before or after `welcome` | Close. The frame is never held in memory |

The checks of the WebSocket listener (an `Origin` header, a wrong `Host` header, a peer that is not the owner) answer before the handshake, with HTTP 403. Section 11.1.

### 4.3 Liveness

- The client sends `ping` every 10 seconds. The host answers `pong` with the same `nonce` at once.
- The client closes when two pings in a row got no pong: at the third tick with both still open.
- The host closes when it got no frame at all for 25 seconds, with `goodbye` `PING_TIMEOUT`. That is two missed pings, and half an interval for the third one to arrive.
- The host also closes when the client takes no frame for 25 seconds: a client that sends pings but does not read is gone too. Such a client gets no `goodbye`, because it would not read it. The end of a connection never waits more than 2 seconds for a client that does not read.
- The client also sends one ping when the Mac wakes or the app becomes active. No pong in 2 seconds: the client closes the socket and connects again.

### 4.4 States of a connection, client side

| State | Meaning | Next |
|---|---|---|
| `disconnected` | No carrier. Also the start state | `connecting` |
| `connecting` | The carrier opens | `handshaking`, or `disconnected` on an error |
| `handshaking` | `hello` is sent, or on its way. The 10 seconds cover the send and the wait for the answer | `ready` on `welcome`, `rejected` on `reject`, `disconnected` on an error or 10 seconds |
| `ready` | Messages travel. Each stream is `catching_up` or `current` | `disconnected` |
| `rejected(code)` | The host refused. No retry until the owner acts | `connecting`, by the owner |
| `unverified` | Part 7, a keyed connection: the host failed a check of CONTRACTS-7.md 3.2 (device rule 2) | `connecting`, with the waits below |
| `keyMissing` | Part 7, a keyed connection: the device key is gone (CONTRACTS-7.md 3.2, device rule 3). No retry until the owner acts | `connecting`, by the owner |

Part 7: becoming active does not restart a record that is `rejected` or `keyMissing` (CONTRACTS-7.md 10).

A stream is `catching_up` from its `subscribe` until its resume answer is applied (section 6.3). The view shows a "catching up" mark for that time. A connected socket alone never means that a view is current.

After `disconnected` the client connects again: at once, then after 1, 2 and 5 seconds, then every 5 seconds.
The waits start again from the first one only after a connection stayed `ready` for 5 seconds (`STABLE_AFTER`). A connection that ends sooner goes on with the next wait, so a host that welcomes and then closes is not dialed in a loop.

### 4.5 States of a connection, host side

`accepted` (carrier open) → `handshaking` (waits for `hello`) → `ready` → `closed`. `closed` has a reason in the engine log: the peer closed, `reject`, a bad frame, the ping timeout, or the engine stops (`goodbye` `SHUTTING_DOWN`).

## 5. Limits

The Rust names are in `engine/core/src/limits.rs`. The Swift names are in `apple/BastionKit/Sources/BastionKit/Limits.swift`. The last column says where the number comes from: A is ARCHITECTURE.md, L is the lead in Step 0 (section 13).

| Name | Value | What | From |
|---|---|---|---|
| `TALK_SAMPLE_HZ` | 16,000 Hz | Mono PCM for Talk | CONTRACTS-11.md §3 |
| `TALK_HOLD_TAIL_MS` | 1,200 ms | Capture after releasing the focused Talk key | CONTRACTS-mac-talk.md §2 |
| `HABIT_MAX` | 32 | Weekly project reports per host, leaving room for every run and note inside IDEA_LIST_BYTES | CONTRACTS-habits.md |
| `HABIT_HISTORY` | 6 | Latest reports kept for one habit | CONTRACTS-habits.md |
| `HABIT_BRIEF_LINES` | 6 | Visible lines before expanding a habit note | CONTRACTS-preview-display.md |
| `REDIS_SEPARATOR_MAX` | 3 | Characters in a local Redis key separator | CONTRACTS-preview-display.md |
| `DATA_PREVIEW_MATCHES_MAX` | 10,000 | Counted matches in an inspected text preview | CONTRACTS-preview-display.md |
| `HABIT_UPCOMING` | 5 | Upcoming weekly slots that can be skipped or restored | CONTRACTS-habits.md |
| `HABIT_EPOCH_MS` | 367,200,000 ms | First Monday at 06:00 UTC after the Unix epoch | CONTRACTS-habits.md |
| `HABIT_WEEK_MS` | 604,800,000 ms | Report duration and weekly period | CONTRACTS-habits.md |
| `HABIT_CHECK_EVERY` | 60 seconds | Clock check for due habits | CONTRACTS-habits.md |
| `HABIT_PAST_MS` | 14,400,000 ms | Activity history in Around now | CONTRACTS-habits.md |
| `HABIT_FUTURE_MS` | 28,800,000 ms | Upcoming report window | CONTRACTS-habits.md |
| `HABIT_BUCKET_MS` | 600,000 ms | Completed tool calls per interval | CONTRACTS-habits.md |
| `HABIT_AXIS_MS` | 7,200,000 ms | Activity chart time label interval | CONTRACTS-habits.md |
| `MAX_TERMINAL_FRAME` | 65,536 bytes | A terminal frame, header included | A 5.1 |
| `MAX_TERMINAL_PAYLOAD` | 65,520 bytes | The payload of a terminal frame | A 5.1 |
| `MAX_MESSAGE_FRAME` | 1,048,576 bytes | A message frame, and a record | A 5.1 |
| `ARTIFACT_PREVIEW_WIDTH` | 1,280 CSS pixels | Width of an isolated page thumbnail | testing-ui ArtifactThumb |
| `ARTIFACT_PREVIEW_HEIGHT` | 800 CSS pixels | Height of an isolated page thumbnail | testing-ui ArtifactThumb |
| `ARTIFACT_PREVIEW_TIMEOUT` | Same as `SEARCH_TIMEOUT` | Maximum wait for a local page thumbnail from a workspace | A3939, as for a local search |
| `ARTIFACT_GRID_TWO` | 640 points | Minimum content width for two saved artifact columns | testing-ui dashboard Artifacts |
| `ARTIFACT_GRID_THREE` | 1,040 points | Minimum content width for three saved artifact columns | testing-ui dashboard Artifacts |
| `RESUME_WINDOW_BYTES` | 33,554,432 bytes (32 MiB) | A viewer this far behind or less gets exact bytes | A 6 |
| `SNAPSHOT_LINES` | 5,000 lines | Scrollback in a snapshot, above the screen | A 6 |
| `OUTPUT_WINDOW` | 5 ms | Output is grouped in windows of this length | A 6 |
| `INPUT_MAX_AGE` | 2 seconds | A client drops input that waited longer | A 6 |
| `PING_INTERVAL` | 10 seconds | Time between pings | A 5.3 |
| `PING_TIMEOUT` | 25 seconds | Two missed pings, plus half an interval | A 5.3 |
| `HANDSHAKE_TIMEOUT` | 10 seconds | `hello` must arrive this soon | L |
| `MAX_HELLO_BYTES` | 65,536 bytes | The first frame of a connection, before the token is checked | L |
| `PROBE_TIMEOUT` | 2 seconds | The pong of the wake probe | L |
| `STABLE_AFTER` | 5 seconds | A connection that stayed ready this long starts the reconnect waits again (client only) | L |
| `LOG_DAY_LIMIT_BYTES` | 268,435,456 bytes (256 MiB) | Bytes of one UTC day in one terminal log | A 4.5 |
| `LOG_SEGMENT_BYTES` | 8,388,608 bytes (8 MiB) | One segment file of a log | L |
| `ENGINE_LOG_BYTES` | 536,870,912 bytes (512 MiB) | At a start, an engine log or a Keeper log larger than this moves to `.log.1`, in place of the older one. So one log keeps at most about twice this on disk (owner, 12 Nov, note 43) | L |
| `STOP_STEP_WAIT` | 2 seconds | The wait after each step of the stop sequence | L |
| `SEQUENCE_HOLD` | 50 ms | An unfinished escape sequence is held back this long | L |
| `SEQUENCE_HOLD_BYTES` | 4,096 bytes | An unfinished escape sequence is held back up to this size | L |
| `SNAPSHOT_HEAD_BYTES` | 65,536 bytes | A snapshot inside an unfinished sequence is at most this far behind the end of the log (7.6) | L |
| `INPUT_QUEUE_BYTES` | 4,194,304 bytes (4 MiB) | Input that waits for a program that does not read it. More is refused with `LIMIT_EXCEEDED` (7.8) | L |
| `ANSWER_QUEUE_BYTES` | 65,536 bytes | Answers to terminal queries are dropped while more than this waits for the program (7.5) | L |
| `OUTPUT_SLICE_BYTES` | 4,096 bytes | The screen model takes output in pieces of this size, and handles input, a stop or a snapshot between two pieces | L |
| `TITLE_MAX_BYTES` | 256 bytes | The title of a terminal. A longer one is cut at a character border | L |
| `REDRAW_PAUSE` | 30 ms | Between the two size changes that make a program draw again | L |
| `KEYBOARD_STACK_MAX` | 16 entries | The keyboard protocol stack of a terminal | L |
| `COMMAND_RESULT_TTL` | 7 days | A stored command result is kept this long | A 4.5 |
| `MIN_TERMINAL_SIZE`, `MAX_TERMINAL_SIZE` | 2, 1,000 | Columns and rows of a terminal | L |
| `DEFAULT_COLS`, `DEFAULT_ROWS` | 80, 24 | The size when `open_terminal` gives 0 and 0 | L |
| `CLIENT_SCROLLBACK_LINES` | 50,000 lines | Scrollback of a terminal view in the app | L |
| `REDIS_DEFAULT_PORT` | 6379 | Default port when the selected address omits one | CONTRACTS-redis.md §1 |
| `DATA_PLAN_ESTIMATE_FACTOR` | 4 | Highlight a PostgreSQL step only when one per-loop row count exceeds the other by more than this factor | testing-ui SQL console, Plan |
| `PORT_STABLE`, `PORT_TEST` | 7433, 7434 | The two engines of a host | L |
| `MAX_SOCKET_PATH` | 103 bytes | The path of a Unix socket on macOS | macOS |
| `DISK_LOW_BYTES` | 30 GB | `bastion doctor` warns below this free space | A 4.5 |
| `CLIENT_OUTPUT_HELD_BYTES` | 4,194,304 bytes (4 MiB) | Terminal output that a connection of the app read and that no view took yet. Above it the app stops reading that socket (section 12) (client only) | L |
| `ENGINE_STOP_WAIT` | 12 seconds | The app waits this long for the planned stop of its Local engine before it kills it: the wait for `goodbye` (2 seconds), three steps of the stop sequence, and a margin (client only) | L |

Part 4 adds the limits of CONTRACTS-4.md section 16.

Machine load (CONTRACTS-load.md) keeps at most `MACHINE_LOAD_HISTORY` (30 days, the Month range). Samples reuse `HOT_SAMPLE_EVERY` from CONTRACTS-8 §19. No timers or files are added.

## 6. Streams

### 6.1 The six rules

They are the rules of ARCHITECTURE.md section 5.4. Each one names its tests.

| # | Rule | Tests |
|---|---|---|
| 1 | A client subscribes with its position. The host joins the live flow first and compares second, so no byte falls between the answer and the live flow | `e07_resume_any_cut_equals_straight`, `a04_random_cuts_lose_nothing` |
| 2 | The host sends a byte or an event only after it wrote it to the log. A number is never used twice | `e06_no_byte_is_sent_before_it_is_logged`, `e04_offsets_are_exact_after_reopen` |
| 3 | Every log stream has an epoch. A start that finds no clean-stop marker makes a new epoch. A new process on a terminal makes a new epoch. The client then drops its copy and takes a fresh one | `e04_start_without_marker_makes_new_epoch`, `e07_new_epoch_resets_viewer`, `a04_new_epoch_drops_copy` |
| 4 | A sequence number grows by 1, and a terminal frame starts where the last one ended. A lower number is a duplicate and is dropped. A gap stops the stream until the client subscribes again | `e02_cursor_rules`, `a01_cursorRules`, `a04_gap_subscribes_again` |
| 5 | Streaming text arrives as deltas with an offset and no sequence number. Part 3. No message of part 1 uses it | None in part 1 |
| 6 | The `host` stream sends a full snapshot at each subscribe | `e10_host_stream_snapshot_then_events`, `a05_snapshot_replaces_state` |

How the host keeps rules 1 and 2 for a terminal: a subscription has no queue. Its sender holds one offset, waits for the end of the log to move, reads the log from its offset and sends what it read. So a byte can only be sent after it is in the log, and a slow viewer never slows the terminal.

### 6.2 The answer to a subscribe, for a terminal

`end` is the end of the log when the subscribe is handled.

| Case, checked in this order | Answer |
|---|---|
| No position | `resume_reset`, reason `FIRST` |
| The epoch of the position is not the epoch of the terminal | `resume_reset`, reason `NEW_EPOCH` |
| `at` is over `end` | `resume_reset`, reason `AHEAD` |
| `at` equals `end` | `resume_current` |
| `end - at` is over 32 MiB | `resume_reset`, reason `TOO_FAR_BEHIND` |
| The log has a gap between `at` and `end` | `resume_reset`, reason `GAP` |
| Anything else | `resume_delta` with `from = at` and `to = end` |

- After `resume_current` and `resume_delta`, terminal frames follow, in order, from the position of the client.
- After `resume_reset` for a terminal: `snapshot_bytes` bytes in frames with `FLAG_SNAPSHOT`, then terminal frames from `offset`. `offset` is at a place between two escape sequences. After it sent the snapshot, the host changes the PTY size by one row and back, so a full-screen program draws again.
- The host can send `resume_reset` at any time with no subscribe before. It does so when a viewer falls over 32 MiB behind, or into a gap. The client handles it in the same way.
- Errors of a subscribe, as `stream_error` with `ended = true`: `INVALID_ARGUMENT` for a handle of 0, over 65535 or used before in this connection, and for a stream name that does not parse. `NOT_FOUND` for a terminal that does not exist.
- A handle is used one time in a connection, also after an `unsubscribe`. Reason: frames of the old subscription can still be on their way, and with a new handle the client can tell them apart. A client drops every frame and every message for a handle that it does not hold.
- When a terminal is closed, each of its subscriptions gets the rest of the log, then `stream_error` with `NOT_FOUND` and `ended = true`.

### 6.3 What the client does

| Answer | The client | The stream is `current` |
|---|---|---|
| `resume_current` | Keeps its copy | At once |
| `resume_delta` | Keeps its copy and applies the frames | When its offset reaches `to` |
| `resume_reset`, terminal | Resets the terminal view to `cols` by `rows` and feeds the snapshot bytes. It holds no position until all `snapshot_bytes` arrived: a connection that breaks before that subscribes again with no position. Then its position is `{epoch, offset}`, and it applies the frames. Then it fits the view to its frame again and sends that size with `resize_terminal` | When all snapshot bytes are fed |
| `resume_reset`, host | Replaces its whole state by the snapshot, and its position by `{epoch, seq}` | At once |

For each output frame the client uses `TermCursor.accept` (rule 4): `Applied` feeds the bytes, `Duplicate` and `WrongEpoch` drop the frame, `Gap` makes the client unsubscribe and subscribe again with its position.

`stream_error` with `ended = true`: with `NOT_FOUND` the terminal is gone, and the client stops watching it. With any other code (a sender of the host that failed ends its stream with `INTERNAL`) the client keeps its copy, tells the app, and subscribes again one time with its position. A stream that fails again stays behind until the next connection.

The client sends the commands that wait after a reconnect in the order in which they were made (section 8.1).

### 6.4 The `host` stream

- Its epoch is the start count of the engine. Its sequence number counts the events since that start.
- The answer to a subscribe is always `resume_reset` with reason `SNAPSHOT_ONLY` and a `HostReset`.
- Then one `host_event` for each change: `terminal_upserted` with the full `TerminalInfo` when a terminal is made or its state, epoch, size, title or exit changes. `terminal_removed` when it is closed.
- The terminals of a snapshot are in the order of `created_ms`, then of the ID.

### 6.5 Other streams

| Stream | What |
|---|---|
| `device` (part 4) | The requests of the device tool for the device of this connection. No position; a subscribe always gets a reset. Only on the WebSocket, only for a device that called `register_device` (CONTRACTS-4.md section 2). |

## 7. Terminals

### 7.1 States

| State | Meaning | Next |
|---|---|---|
| `STARTING` | The record exists and the process is not started yet | `RUNNING`, or the terminal is removed when the start fails |
| `RUNNING` | The process runs | `EXITED` |
| `EXITED` | The process ended. `exit` says how. The screen stays readable until the terminal is closed | Removed by `close_terminal` |

- `close_terminal` works in every state. It removes the terminal from the list. The log stays on disk.
- An engine start (part 1 has no Keeper): each terminal that was `RUNNING` gets a new process in the same folder, a new epoch and `restarts + 1` (7.7). Each terminal that was `EXITED` is removed.
- "Paused" is not a state of the host. The app shows it for a Local terminal while its connection is down.

### 7.2 The process

- The program is the login shell: `$SHELL` of the engine with the argument `-l`. With no `$SHELL`: `/bin/sh -l`.
- The environment is the environment of the engine, with `TERM=xterm-256color`, `COLORTERM=truecolor`, `TERM_PROGRAM=Bastion`, and `LANG=en_US.UTF-8` when `LANG` is not set.
- The process is the leader of its own session and process group. The PTY is its controlling terminal.
- A process is its ID plus its start time. The engine checks both before it sends a signal to it.
- The stop sequence, with a wait of at most `STOP_STEP_WAIT` after each step. It goes on at once when no process of the terminal is left.
  0. Before any signal: list the processes of the terminal, each as its ID plus its start time. This list is "the recorded processes". The process that the engine started is on it in every case, also when the list cannot be read.
  1. Interrupt: `SIGINT` to the foreground process group of the terminal.
  2. Terminate: `SIGHUP` and `SIGTERM` to every recorded process that still runs, and to every process that the terminal shows now. Before steps 2 and 3, every process that the terminal shows now joins the recorded processes: one that started after step 0 would else live on after the shell ends.
  3. Kill: `SIGKILL` to the same set.
- "No process is left" means: no recorded process runs any more, and the terminal shows none.
- Why `SIGHUP` in step 2: an interactive shell ignores `SIGTERM`, and it passes `SIGHUP` to its jobs.
- The stop sequence returns in every case. When the first process still has no status 2 seconds after the last step, the status is `unknown`.
- The processes of a terminal are found by the name of its device: `/bin/ps -o pid= -t <tty name>`. This also finds a job that the shell put in its own process group.
- Why the list of step 0: when the shell ends, the system takes the terminal away from every other process of its session. After that, `ps -t` shows nothing, and a job would live on unseen. A recorded process is signalled only while its start time is still the recorded one.

### 7.3 The byte log

The file format is in the head of `engine/term/src/bytelog.rs`: a folder with `meta` (text records) and segment files of plain bytes.

- The log holds what `Screen::process` gives (7.5): the raw output with each terminal query blanked. Its length is the raw length, so offsets count raw bytes.
- A byte is "written" when `append` returned. The segment files are flushed to disk at a clean stop. After a crash of the machine the marker is missing, so the next start makes a new epoch and no client trusts its old copy.
- `meta` is flushed to disk each time `open` or a new epoch adds a record, before the call returns. Reason: the record `open` takes the clean-stop marker away, and that must be on disk before a byte of the new run is.
- A last line of `meta` with no line end is a write that a crash cut. `open` removes it. Any other line that does not parse is damage, and stops `open`.
- The `gap` record is written before its segment files are deleted.
- The daily limit: over 256 MiB in one UTC day, the first 128 MiB and the last 128 MiB of that day stay, and whole segments in the middle go. One `gap` record covers them.
- The clean-stop marker is the record `clean <end>` as the last line of `meta`.

### 7.4 The path of output

1. The session reads the PTY at full speed. It never waits for a viewer.
2. `Screen::process` takes the bytes. It gives the bytes for the log and the answers to queries. The answers go to the PTY at once.
3. Bytes for the log wait in a buffer. The first bytes after an idle time are appended at once. After that, appends happen at most every 5 ms.
4. After each append the end offset changes, and each sender wakes, reads the log and sends.
5. An unfinished escape sequence at the end of the output is held back, so that a query is never cut. It is released when it is finished, when it passes 4,096 bytes, or after 50 ms with no new output.
6. Before a snapshot is taken, the buffer of step 3 is appended. So the offset of a snapshot is the end of the log, minus the bytes of an unfinished sequence that are in the log already.

### 7.5 Terminal queries

A program asks the terminal questions. Only the host answers, because a viewer can be absent and two viewers would answer twice. In the log, each query below is replaced by NUL bytes (`0x00`) of the same length. A terminal view ignores NUL.

- A control byte that runs inside a query (`ESC [ 6`, a line feed, `n`) stays in the log at its place, because the screen model ran it and a viewer must run it too. The other bytes of the query are NUL.
- A query whose first byte is in the log already is not blanked and not answered: after the 50 ms wait for the rest of a cut sequence, or when the ESC of the query is also what ended a string that had no proper end.
- A program that asks and never reads: answers are dropped while more than `ANSWER_QUEUE_BYTES` wait for it.

| Query | Bytes | Answer of the host |
|---|---|---|
| Status | `CSI 5 n` | `CSI 0 n` |
| Cursor position | `CSI 6 n` | `CSI row ; col R` |
| Cursor position, DEC form | `CSI ? 6 n` | `CSI ? row ; col ; 1 R` |
| Device attributes | `CSI c`, `CSI 0 c` | `CSI ? 62 ; 22 c` |
| Second device attributes | `CSI > c`, `CSI > 0 c` | `CSI > 1 ; 10 ; 0 c` |
| Third device attributes | `CSI = c`, `CSI = 0 c` | None |
| Terminal name and version | `CSI > q`, `CSI > 0 q` | `DCS > \| Bastion ST` |
| State of a private mode | `CSI ? Ps $ p` | `CSI ? Ps ; v $ y`. For a mode of the list below: `v` is 1 when the mode is set and 2 when it is reset. For any other mode: 0 |
| State of an ANSI mode | `CSI Ps $ p` | None |
| Keyboard protocol flags | `CSI ? u` | None. The host does not announce this protocol in part 1 |
| Text area size | `CSI 18 t` | `CSI 8 ; rows ; cols t` |
| Other window reports | `CSI Ps t` with `Ps` 14, 15, 16, 19, 20 or 21 | None |
| Other status reports | `CSI ? Ps n` with `Ps` 15, 25, 26 or 996 | None |
| Terminal ID | `ESC Z` | None |
| Checksum of an area | `CSI ... * y` | None |
| Foreground, background, cursor color | `OSC 10 ; ?`, `OSC 11 ; ?`, `OSC 12 ; ?` | `OSC 10 ; rgb:f4f4/f4f4/f5f5`, `OSC 11 ; rgb:0000/0000/0000`, `OSC 12 ; rgb:f4f4/f4f4/f5f5`, with the end mark (BEL or ST) of the query |
| Any other OSC whose last part is `?`, for example `OSC 4 ; n ; ?` and `OSC 52 ; c ; ?` | | None |
| Graphics protocol query | `APC G ... ST` with `a=q` in its head | None |
| Capability | `DCS + q ... ST` | `DCS 0 + r ST` |
| Setting | `DCS $ q ... ST` | `DCS 0 $ r ST` |
| Answerback | `ENQ` (`0x05`) | None |

Every other sequence passes with no change.

The private modes that the host reports as known: 1, 6, 7, 12, 25, 47, 1000, 1002, 1003, 1004, 1005, 1006, 1047, 1048, 1049, 2004 and 2026. Modes 7 and 25 are set at the start. The others are reset at the start.

### 7.6 The snapshot

A snapshot is for a terminal view in its start state, with the size `cols` by `rows` of the `TerminalReset`. Its bytes, in this order:

1. The scrollback of the normal screen (at most 5,000 lines) and then the lines of the normal screen, as text with colors. Lines end with CR LF. A wrapped line continues with no line end.
2. The exact normal screen: a clear, each row, the cursor.
3. When the alternate screen is active: `CSI ? 1049 h`, then the exact alternate screen.
4. The input modes that the `vt100` crate keeps: keypad, cursor keys, bracketed paste, mouse mode and encoding, cursor style.
5. The modes that the engine tracks itself (`ModeTracker::restore`): every other private mode that a program named, the keyboard protocol flags, the scroll region, the title.
6. The cursor that `ESC 7` saved, when there is one: its position and its colors.
7. The cursor: shown or hidden, its position, and the current text attributes. Then the origin mode, when it is on.
8. When the output is inside a sequence that has not ended: nothing more, and the viewer reads the head of that sequence again from the log (`offset` is before the end of the log, by at most `SNAPSHOT_HEAD_BYTES`). Inside a longer one (a string of megabytes): the two bytes that open the sequence, and `offset` is the end of the log.

Two gaps are known and written in the code of `Screen::snapshot`: the scroll region is kept as one value for both screens, and a control byte that ran inside a sequence that is still open at the moment of the snapshot runs a second time in that viewer. Both wait (section 13, item 17). The first needs a program that sets a scroll region on one screen and changes the screen without a reset of the region. Terminals do not agree on that case (xterm keeps one region for both screens, others keep two), so a program that draws correctly everywhere sets the region again after each change, as vim does. The second needs output that the kernel cut inside a sequence, a control byte inside that sequence, and a viewer that connects in that same moment. Each one changes what one viewer sees until the program draws again or the size changes. No byte of the log is wrong. Measured on 11 Nov 2026: the first in 55 of 40,000 random outputs (`BASTION_FUZZ=40000 cargo test -p bastion-term --test e05_screen`), and none in the five recordings of real programs or in the 30 snapshots of the app proof.

The proof has two halves:

- Host (card E5): for each recording in `tests/fixtures/recordings/` and for many cut points, a fresh screen model that gets the snapshot of the first part and then the rest of the bytes ends in the same state as one that got all bytes.
- App (card A9): the host writes snapshots at cut points into `tests/fixtures/snapshots/`. The terminal view of the app that gets a snapshot and then the rest shows the same screen as one that got all bytes. The two emulators are different programs, so the first half alone proves nothing about the app.

### 7.7 A new process on an old terminal

At an engine start, a terminal that was `RUNNING` keeps its ID and its log. Its session:

1. Opens the log and begins a new epoch.
2. Replays the end of the old log into the screen model: at most the last 32 MiB, and nothing before the last gap.
3. Appends the restart notice to the log: sequences that leave the alternate screen, switch off the mouse, bracketed paste, cursor key, keypad, focus and keyboard protocol modes, the origin mode and the scroll region, switch line wrap on, select the ASCII character set, reset the colors and show the cursor, then the line `[host restarted]` in dim text. These sequences leave the cursor where it was: the notice comes on the line after the history and never over it. (Dropping the scroll region moves the cursor to the first line, so the host puts it back.)
4. Starts the shell in the same folder.

So a viewer sees the history, then the line, then the new shell (ARCHITECTURE.md section 6, item 9).

### 7.8 Input

- Input travels in terminal frames with `FLAG_INPUT`, on the handle of a `term:` subscription. It is not a command and has no stored result.
- The host writes the payload to the PTY when the epoch of the frame is the epoch of the terminal.
- Another epoch: the bytes are dropped, and the host sends `stream_error` with `STALE_EPOCH` and `ended = false`.
- A process that ended: dropped, `stream_error` with `TERMINAL_EXITED` and `ended = false`.
- A program that does not read its input: the host keeps at most `INPUT_QUEUE_BYTES` for it. More is dropped, with `stream_error` `LIMIT_EXCEEDED` and `ended = false`.
- `resize_terminal` never waits for input that the program has not read.
- A handle with no terminal subscription: dropped, and a line in the engine log.
- Input is sent at most one time. A client never sends again what it wrote to a socket (section 12).

## 8. Commands

### 8.1 IDs and stored results

- The client makes `command_id` once and keeps it when it sends the command again.
- The host stores the result of each `open_terminal` and `close_terminal` with a valid ID, errors included, in the state file, for 7 days. These two change the list, and a second run would do harm.
- A command with a stored ID returns that result and does nothing else, whatever its body is.
- The host runs the commands of one connection one at a time, in the order of their arrival. Two `resize_terminal` in a row end with the size of the second. The client sends the commands that wait in the order in which they were made.
- At most 256 commands of one connection wait. One more is a bad frame.
- Not stored: `resize_terminal` and `list_terminals` (a second run does no harm), a command with no body, a command with an ID that is not valid (answer `INVALID_ARGUMENT`), and a command that arrives while the engine stops (answer `SHUTTING_DOWN`).

### 8.2 The commands

| Command | Does | Result | Errors |
|---|---|---|---|
| `open_terminal` | Starts the login shell in `folder` with the size. `cols` and `rows` both 0: 80 by 24. `folder` empty: the home folder. A leading `~` is the home folder | `terminal`, in state `RUNNING` | `INVALID_ARGUMENT`: a size outside 2 to 1,000, or a folder that is not absolute after the `~` step. `NOT_FOUND`: no such folder. `SPAWN_FAILED`: the shell did not start |
| `resize_terminal` | Changes the size of the PTY and of the screen model | `terminal` | `NOT_FOUND`, `INVALID_ARGUMENT` (size), `TERMINAL_EXITED` |
| `close_terminal` | Runs the stop sequence and removes the terminal | `done` | `NOT_FOUND` |
| `list_terminals` | Nothing | `terminals`, in the order of section 6.4 | None |
| No body | Nothing | | `INVALID_ARGUMENT` |

`open_terminal` and `resize_terminal` send `terminal_upserted` on the `host` stream. `close_terminal` sends `terminal_removed`.

### 8.3 The state file

`state/engine.json`. The engine writes a new file beside it and renames it over the old one, after each change.

```json
{
  "version": 1,
  "host_id": "<id>",
  "starts": 3,
  "terminals": [
    { "terminal_id": "<id>", "folder": "~/code", "cols": 120, "rows": 40,
      "created_ms": 1794400000000, "restarts": 0, "state": "running" }
  ],
  "results": [
    { "command_id": "<id>", "at_ms": 1794400000000, "result": "<base64 of the CommandResult bytes>" }
  ]
}
```

`state` is `running` or `exited`. A file that does not parse stops the engine with an error. The engine never replaces it by an empty one.

## 9. Paths on disk

### 9.1 The root

The layout is in the head of `engine/core/src/paths.rs`. `bastiond` takes the root with `--root`.

| Role | Default root |
|---|---|
| `host`, stable | `/opt/bastion` |
| `host`, test engine | `/opt/bastion-test` |
| `host`, with no `sudo` | `~/.bastion` |
| `local` | `~/Library/Application Support/Bastion/local` on macOS, `~/.local/share/bastion/local` on Linux |

- `state/` has mode 0700. `devices.json`, `engine.json`, `cli.token` and the socket have mode 0600.
- `state/cli.token` holds the token of the built-in device `cli`. The engine makes it at its first start. The tool `bastion` reads it, so a person on the host needs no setup.
- The device `cli` may not send the commands of CONTRACTS-4.md section 2 that change the tools, nor answer an engine question.

### 9.2 The first checks of `bastion doctor`

| Name | Passes when |
|---|---|
| `state-folder` | `state/` exists, belongs to the user and has mode 0700 |
| `engine` | The local socket answers a handshake and a ping. The detail shows the build |
| `free-disk` | The volume of the root has 30 GB free or more |
| `terminal-count` | The detail shows the PTYs in use and the limit of the system. It fails over 80 percent |

The checks of the Keychain, the logins and the power settings come with the home Mac (I2).

### 9.3 The command lines

```
bastiond --build                                          prints the build string and ends
bastiond --role host|local --root <dir> [--port <n>] [--name <text>] [--with-parent]

bastion [--root <dir>] doctor
bastion [--root <dir>] frames --json --from client|host <file>...
bastion [--root <dir>] token new <name> [--device <id>]   prints two lines: "device <id>" and "token <token>"
bastion [--root <dir>] token revoke <device id>
bastion [--root <dir>] term list
bastion [--root <dir>] term open [--folder <folder>]      prints the ID of the new terminal
bastion [--root <dir>] term input <id> <text>             sends the text and a line end
bastion [--root <dir>] term read <id>                     prints the text of the screen and ends
bastion [--root <dir>] term close <id>
bastion [--root <dir>] term attach <id>                   a live terminal. Ctrl-] ends it
```

- `bastiond --role local` listens on the local socket only. `--role host` also listens on the tailnet addresses, on `--port` (default 7433).
- `--with-parent`: `bastiond` also stops in the planned way when its standard input closes. The app starts its Local engine with it and holds the other end of a pipe, so that engine never lives on after the app, also when the app crashes (section 13, item 16).
- `bastiond` stops in the planned way on SIGTERM and SIGINT: it sends `goodbye` `SHUTTING_DOWN`, stops every terminal, writes the clean-stop markers and the state file, removes its socket, and ends with status 0.
- `--root` of `bastion` defaults to `/opt/bastion` when that folder exists, else `~/.bastion`.
- `bastion token` works on `state/devices.json` and needs no running engine. Every other `bastion` command except `frames` talks to the engine on its local socket, as the device `cli`.
- An ID can be given by its start, when only one terminal fits.
- An error is one line on stderr that starts with `bastion: ` or `bastiond: `, and the exit status is not 0.

## 10. Error codes

The codes are the `ErrorCode` enum of the schema. `message` is for people and logs. Code never reads it.

| Code | Used for |
|---|---|
| `INVALID_ARGUMENT` | A field that is missing or out of range. A bad handle or stream name |
| `NOT_FOUND` | No such terminal, stream, folder or device |
| `STALE_EPOCH` | Input for an epoch that is over |
| `TERMINAL_EXITED` | Input or resize for a terminal whose process ended |
| `LIMIT_EXCEEDED` | A limit of section 5 |
| `SPAWN_FAILED` | The shell did not start. The message holds the cause |
| `BAD_FRAME` | A frame that breaks section 2 |
| `SHUTTING_DOWN` | The engine stops |
| `PING_TIMEOUT` | No frame from the client for 25 seconds |
| `INTERNAL` | A fault of the engine. The message holds the cause |

## 11. Security

### 11.1 The WebSocket listener

Checks, in this order. Each has a test with the name `e08_<case>`.

| # | Check | When it fails |
|---|---|---|
| 1 | The engine listens only on addresses of the tailnet: `100.64.0.0/10` and `fd7a:115c:a1e0::/48`. Never `0.0.0.0`, never loopback | The engine does not start |
| 1b | The path is `/v1/socket` | HTTP 404 |
| 2 | The address of the peer is in the tailnet | HTTP 403 |
| 3 | The request has no `Origin` header | HTTP 403 |
| 4 | The `Host` header is one of the names of this host: a tailnet address, the tailnet DNS name or the short name, each with the port | HTTP 403 |
| 5 | Tailscale says that the peer belongs to the same user as this host (`tailscale whois`), and the device has no tag | HTTP 403 |
| 6 | The handshake of section 4, with the device token | `reject` |

- The addresses of check 1 come from Tailscale itself (`tailscale status`), not from a scan of the network interfaces. Reason: another VPN can hold an address in the same range.
- When `tailscale whois` fails, the peer is refused.
- The device `cli` (section 9.1) is refused on the WebSocket, as an unknown device. It works on the local socket only.
- The WebSocket layer refuses a message over 1 MiB before it holds it.
- Tests cannot use a tailnet. `ws.rs` has one more entry for tests that listens on loopback with a fake `PeerIdentity`. `bastiond` never calls it.

### 11.2 Devices and tokens

- A token is 32 random bytes as 64 hex characters. The host stores its SHA-256, never the token.
- `bastion token new <name>` runs on the host, over SSH. It prints the device ID and the token one time.
- The app keeps the token in the Keychain. No token is ever in a card, a log, a command line or the repository.
- The check compares in constant time.
- From part 7 a device is a token device or a keyed device (CONTRACTS-7.md section 3).
- `bastion token revoke <device_id>` marks the device, token device or keyed device. Its next handshake gets `REVOKED`. A connection that is open stays open until it ends. A restart of the engine ends it at once.

### 11.3 The local socket

- The socket file has mode 0600 in a folder of mode 0700.
- The same handshake runs, with the device token. There is no Tailscale check and no HTTP.
- No loopback TCP port exists.
- The app opens a loopback port of its own only for an OAuth login (CONTRACTS-4.md 8.5). It is not a listener of the engine.

## 12. Rules of the client

- **Input queue.** Input that cannot be sent now waits with the time when it was typed. When the stream is `current` again, the client drops every entry older than 2 seconds and shows one notice with the count. It sends the rest in order.
- **Epoch.** When the epoch of a terminal changes, the client drops every waiting entry with a notice. It never sends old input to a new process.
- **At most once.** Input that was written to a socket is never sent again.
- **Frames.** Input is cut into frames of at most 65,520 bytes.
- **Shift+Enter** sends `ESC CR` (`0x1b 0x0d`). Paste uses bracketed paste when the program asked for it.
- **A slow view slows the socket.** The app counts the terminal output that a connection read and that its views did not take yet. Above `CLIENT_OUTPUT_HELD_BYTES` the connection stops reading the socket until the count is under the limit again. So the host sees a slow viewer and its own rules hold: the resume window of 6.2, and the close of a client that takes no frame (4.3). The app never drops output that it read: the position of the stream has moved past it.
- **The size after a reconnect.** When a terminal stream is `current` again, the app sends `resize_terminal` with the size of its view. A view that changed its size while the connection was down would else keep a size that the host does not have.
- **Host data is untrusted.** A title, a folder name and terminal bytes can hold anything. The app never passes them to a shell or a program on the Mac.
- **Colors and names of machines.** Each host record has one color and one short name, used everywhere (ARCHITECTURE.md section 20).

## 13. What the lead decided in Step 0

ARCHITECTURE.md left these open. The owner can change any of them. Each change is one contract commit.

1. **The local socket uses records with a length, not WebSocket.** ARCHITECTURE.md section 17, item 8 names this as the fallback. It removes one unproven point, and both sides are a few lines.
2. **`hello.resume` is answered with the normal resume answers.** `welcome` has no `resume` list. One code path.
3. **The Rust side skips an unknown protobuf field and does not write it again.** `prost` 0.14 cannot keep it. Swift keeps it. The exact build match of part 1, which kept every unknown field out, ends with part 7: CONTRACTS-7.md 2.4 and 2.5 hold.
4. **A terminal log is a folder of plain segment files and one `meta` file,** not one file. The daily limit needs to remove the middle of a day.
5. **A subscription has no queue.** Its sender reads the log. A slow viewer costs no memory and cannot slow a terminal.
6. **Input is sent at most one time,** with no acknowledgement. A lost key is typed again. A doubled Enter can run a command twice.
7. **A terminal query is replaced by NUL bytes in the log.** Offsets stay raw offsets.
8. **The keyboard protocol is not announced in part 1.** Shift+Enter is `ESC CR`. Test I1 shows if `claude` and `codex` accept it.
9. **`open_terminal.folder` is a path that the owner typed.** It is the one host path in a typed field, until part 2 has workspaces and folder tokens.
10. **A terminal whose process ended is removed at the next engine start.**
11. **The numbers with the mark L in section 5.**
12. **The tool `bastion` uses the device `cli`,** whose token is in `state/cli.token`, and only on the local socket. Known risk: with `bastion term input` and `bastion term attach`, any process of the user can type into any terminal with one command. ARCHITECTURE.md section 11 wants that path closed for agents. Part 1 has no agent and no approval. Before part 3 adds them, the settings of each agent must deny reads of `state/`, as section 11 says.
13. **The app uses the system fonts** (SF Pro and SF Mono) where design 15 uses Inter and JetBrains Mono. No font file is bundled.
14. **Not in part 1, against ARCHITECTURE.md:** the disk guard of section 4.5 (stop logs and refuse work below 30 GB) is only a warning of `bastion doctor`. The one cap on the memory of all terminals of section 6, item 3, does not exist: each terminal holds one screen model with at most 5,000 lines of scrollback.
15. **A terminal log that cannot be written** (a full disk): the engine writes the cause to its log one time. The program keeps running, and its output is lost for viewers from that point.
16. **The Local engine ends with the app.** In part 1 the Local engine is a child process of the app (ARCHITECTURE.md section 2), and the plan does not say what happens to it when the app crashes. An engine that lived on would hold the root, and the next start of the app could not start its own. So the app starts it with `--with-parent`, and the engine stops when the app is gone, in every case. The terminals of Local get a new shell at the next start of the app, with their history (7.7). This ends in part 2, when the Local engine becomes its own background service. (Done, card E32: on its standard root the Local engine is the LaunchAgent `com.marclamy.bastion.local` with its Keeper `com.marclamy.bastion.local.keeper`, and it lives on after the app. With `--root`, a try, it is still a child of the app with `--with-parent`.)
17. **The two known gaps of the snapshot wait** (7.6). A first fix of the scroll region for each screen broke the recording test and was taken out. A correct fix means a second copy of the region logic of the `vt100` crate in the mode tracker, for a case that no real program has shown. Fix the first when a real program shows a wrong scroll area after a reconnect, and the second when a view shows a line too low after a reset. The random test names every case.
