# The frozen session of protocol 1

Card E701 made these files. They never change. CONTRACTS-7.md 6.1 says what
each file is. This file says how `expected-client.json` is made from
`session.jsonl`, so that a test in another language can check it.

`expected-client.json` is a function of `session.jsonl` alone. The test
`e701_expected_is_rebuilt_from_the_session` in
`engine/work/tests/e701_record.rs` builds it again and compares byte for byte.

## The files

| File | SHA-256 |
|---|---|
| `bastion.proto` | `0d6b1c4e505a5c3a5c015e7e92c45f150c09717f856b430c9883e8034552f1f2` |
| `session.jsonl` | `f1238a5608718f5c35893c0289c167001c7617de93d038c6c64f6e09800a2f36` |
| `expected-client.json` | `721e506addf2fee0f5fb34f2af18e45377f87c2ae0fb7a99860ecba325040e01` |
| `engine/work/tests/support/record_claude.rs` | `ac4531efb2664ca81f588c17034b5f27418c8379788b6c4ef188a0897ea09a5f` |

`manifest.json` holds the same four hashes. Its key `record_claude_sha256`
is the script of the stand-in `claude`: a replay runs the same script.

## IDs: `<id:N>`

Every ID in `expected-client.json` is written `<id:N>`. To find N:

1. Take the lines of `session.jsonl` in order, both directions.
2. Keep only message frames: the first byte of the frame is `0x01`.
   Terminal frames (`0x02`) are skipped.
3. Scan the bytes of the whole frame, kind byte included, from the start.
   At each place, take the next 36 bytes. If they are an ID, the ID gets
   the next free number (from 1) unless it has one, and the scan goes on
   after those 36 bytes. If not, the scan moves on by one byte.
4. An ID is what `is_valid_id` of `bastion_protocol::ids` takes: 36 ASCII
   characters, `0-9` and `a-f`, `-` at the places 8, 13, 18 and 23
   (from 0), and `4` at place 14.

The scan reads the raw bytes, not the decoded fields. In this session the
regular expression
`[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}`, applied
from left to right with no overlap, finds the same IDs in the same order.

Client frames count. So the `device_id`, the `session_id` of each `hello`
and every `command_id` take numbers too. The session has 18 IDs. The ones
in `expected-client.json` are:

- `<id:6>`: the workspace (first seen in the `host` snapshot, frame 4);
- `<id:8>`: the terminal (first seen in `terminal_upserted`, frame 6);
- `<id:11>`: the chat (first seen in `chat_upserted`, frame 19).

A test maps each ID that its stores hold to the name that this scan gives
to the same recorded ID.

## How the state is built

Read the frames in order. Only these change the state:

- A `subscribe` of the client: it ties `(conn, handle)` to its stream name.
- A `resume_reset` with a `host` state: its snapshot replaces the lists of
  terminals, workspaces and chats. A terminal that was removed before stays
  removed.
- A `host_event`:
  - `terminal_upserted`: puts the terminal in the list with its `cols` and
    `rows`, or replaces the one with the same ID in place.
  - `terminal_removed`: marks the terminal removed. It keeps its last
    `cols` and `rows` and its place in the list.
  - `workspace_upserted`: takes out the workspace with the same ID and puts
    the new one at the end. `workspace_removed` takes it out.
  - `chat_upserted`: replaces the chat with the same ID in place, or puts it
    at the end. `chat_removed` takes it out.
- A `session_event` whose event is `item_completed`, on a handle whose
  stream is `session:<chat_id>`: it makes an entry of that chat (below).
- A terminal frame: its payload is added to the bytes of its terminal
  (below).

Nothing else changes the state.

## The keys

- `terminals`: a list. Each has `terminal_id`, `cols`, `rows` and `state`.
- `workspaces`: a list. Each has `workspace_id`, `name` and `state`.
- `chats`: a list. Each has `chat_id`, `workspace_id`, `title`, `state` and
  `entries`.
- `terminal_bytes`: a list, one element for each terminal that had terminal
  frames, in the order of its first frame. Each has `terminal_id`,
  `snapshot` and `log`.

## States and kinds

- A state or a kind is the name of the proto enum value, without the prefix
  of its enum, in lower case. `SESSION_STATE_IDLE` is `idle`.
  `WORKSPACE_STATE_READY` is `ready`. `ITEM_KIND_USER_MESSAGE` is
  `user_message`, `ITEM_KIND_TOOL_CALL` is `tool_call`,
  `ITEM_KIND_ASSISTANT_TEXT` is `assistant_text`.
- These are the names of the proto, not of Swift. A Swift case such as
  `.userMessage` is `user_message` here.
- The `state` of a terminal is not of the proto. It is `open` or `removed`.

## Removed terminals

`"state": "removed"` means that the terminal is absent from the store of a
client. A client that holds the state of `expected-client.json` has no
terminal with that ID. The entry stays in the file only to say that the
terminal existed and was removed.

## The entries of a chat

- There is one entry for each `item_id`, in the order of the first
  `item_completed` of that item.
- A later `item_completed` of the same item replaces the earlier entry in
  place. It does not add one. The tool call has two `item_completed`
  events in this session (frame 44, running, and frame 55, completed), so
  the chat has 4 entries, not 5.
- An entry is `[kind, text]`.
- The text of a `user_message` is the text of its text blocks, joined with
  one `"\n"`. Blocks that are not text are left out.
- The text of a `tool_call` is its `name`, for example `Write`.
- The text of any other kind is its `text`.
- Transient events (`seq` 0: `item_started`, `item_delta`) make no entry.

## Terminal bytes

- For each terminal, the payloads of all its terminal frames, of both
  connections, are joined in the order of the frames.
- Snapshot bytes (flag `snapshot` set) and log bytes are joined apart.
- `snapshot` and `log` each hold `bytes`, the count of bytes, and `sha256`,
  the SHA-256 of the joined bytes in lower-case hex.
- There is no hash for each frame. How a client splits or joins its output
  does not matter: only the bytes in order do.

## Normalized text

Each text field is written with the temp root of the run replaced by
`<root>`. This session holds no temp root, so no text is changed.

## The form of the JSON

- The keys of every object are sorted by their bytes (serde_json with no
  `preserve_order`).
- Two spaces of indent, as `serde_json::to_string_pretty` writes it, and
  one line end at the end of the file.

## Known deviation: `HOME`

CONTRACTS-7.md 6.2 says "`HOME` in the temp root". Only the home folder
of the engine (`EngineOptions.home`) was in the temp root. The shell of the
terminal (`/bin/sh`) and the stand-in `claude` got the `HOME`, `USER` and
`PATH` of the process that ran the test. Nothing of them is in the frames:
the prompt is `sh-3.2$ `, and `e701_no_secret_is_recorded` checks that no
file holds the home folder, the user or the host name. A replay with
`$ENV` set for `sh` could see other terminal bytes. Terminal bytes are
volatile (6.3).
