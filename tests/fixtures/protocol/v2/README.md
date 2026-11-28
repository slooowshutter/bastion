# The frozen session of protocol 2

Card E713 made these files, once. They never change. They have the form of
`tests/fixtures/protocol/v1/` (CONTRACTS-7.md 6.1): the same four files, the
same line form, the same manifest, and `expected-client.json` by the same
rules. The frames are the bytes that were on the wire, as in `v1/`: a tool or
a replay reads `v2/` as it reads `v1/`. The recorder and the tests are in
`engine/work/tests/e713_record.rs`.

## The files

| File | SHA-256 |
|---|---|
| `bastion.proto` | `6328901011bcc3d00903c4fffc104b10dd8f456652b2d3d7c05d2ab29b58b666` |
| `session.jsonl` | `0fecc72200d17c62ffaa920e6611dfb741b7beebbf43580626bae1186bfd8c9a` |
| `expected-client.json` | `93cee33dc9468effccd32cf39974915eaebcc206e08bc7a378f8b218daf2e678` |
| `engine/work/tests/support/record_claude.rs` | `ac4531efb2664ca81f588c17034b5f27418c8379788b6c4ef188a0897ea09a5f` |

`bastion.proto` is `proto/bastion/v1/bastion.proto` of the commit in
`manifest.json`, byte for byte: the frozen schema of protocol 2.
`manifest.json` holds the same four hashes, `"protocol":2` and the count of
frames (188). The stand-in `claude` is the script of E701.

## The tests

The tests that run in the gate read these files only; none records.

- `e713_frozen`: the hashes, the manifest, `expected-client.json` built
  again from the session, every frame read with `bastion.proto` here (a
  field number or an enum number that the schema lacks fails it), the
  versions, the fixed keys, every proof and signature (below), and no file
  that holds a leak (below).
- `e713_session_is_complete`: every kind (below) that the session must hold.
- `e713_record` records only when `BASTION_RECORD_V2` names a new folder.

## Names: nothing of the machine that recorded

The recorder gives every name itself:

- It ran this test binary again with an environment that it chose:
  `PATH` `/usr/bin:/bin:/usr/sbin:/sbin`, `HOME` `/var/empty`, `USER` and
  `LOGNAME` `bastion`, `SHELL` `/bin/sh`, `LANG` `en_US.UTF-8` and `PS1`
  `bastion$ `. The engine, the shell of the terminal and the stand-in
  `claude` got that environment and no other.
- The host is `Test Host`; its peers are all on the machine `test-machine`.
  The devices are `Test Desktop` (the token device), `Test Phone A` to
  `Test Phone F` and `Test Laptop` (a device of kind `MAC`). The workspace
  is `record`, in a temp root of the engine; no text of a frame holds that
  root.
`e713_frozen` looks in every frame and file for fixed patterns
(`LEAK_PATTERNS`): a home folder, a temp folder, the prefixes of the temp
folders of the tests, and a date (`YYYY-MM-DD`). When
it recorded, `e713_record` also looked in every frame for the home folder,
the user and the host name of the machine that recorded.

## Keys, codes and proofs

The host key is the `host` key of `tests/fixtures/keys/vectors.json`, put in
the state folder of the engine before its start. `Test Phone B`, the phone
that pairs and then connects with its key, has the `device` key and the
`device_id` of the vectors. The other devices have keys made for the run;
each shows its public key in its `pair_request`. The code of each offer is
in its `pairing_offer` result. So every proof and signature of the session
verifies with what the session shows, and `e713_frozen` checks each one:

- the request proof of each `pair_request`, with the code of an offer before
  it: the offer that lives for a request that `pair_pending` answers, the
  offer before for the five refused tries of `Test Phone F`;
- the pending proof of each `pair_pending` and the cancel proof of the
  `pair_cancel`, with the code of the request of their connection;
- the signature of each `pair_result`, with the `host_key` of the
  `pair_pending` of its connection;
- the host proof of each `key_challenge`, with its `host_key`;
- the device proof of each `key_proof`, with the `public_key` of the
  `pair_request` of that device;
- the signature of the signed `reject`, with the `host_key` of the
  `key_challenge` of its connection.

## What the session holds

The real engine (`bastion_work::Engine`, as in 6.2), with a temp root, on a
loopback WebSocket listener whose peers are all the owner, and on a local
socket. 17 connections; `n` in brackets.

1. Connection 1, `Test Desktop` (a token device: the approver), on the
   WebSocket: `hello` of protocol 2 with `protocol_min` 1, `welcome` of
   protocol 2, `subscribe` `host` and its snapshot [1 to 4].
2. A terminal: `open_terminal`, `subscribe` `term:<id>`, the snapshot and
   the log, the input `echo bastion-v2` and its output, `resize_terminal` to
   100 by 30 [5 to 19].
3. A chat: `create_chat`, `subscribe` `session:<id>`, `send_prompt`, the
   turn, `answer_approval` `ALLOW_ONCE`, the end of the turn [20 to 65].
4. "Add a phone", once for each end of an offer. Each offer is a
   `begin_pairing` of connection 1, its `pairing_offer` result and its
   `pair_offer_upserted`; each asker shows on connection 1 in a
   `pair_offer_upserted` (with its machine), and each end in a
   `pair_offer_ended`.
   - The approver ends its offer with `end_pairing`: `CANCELED` [66 to 71].
   - Connection 2, `Test Phone A`: `pair_request`, `pair_pending`,
     `pair_cancel`, `pair_result` `CANCELED` [72 to 80].
   - Connection 3, `Test Phone B`: `pair_request`, `pair_pending`; the
     approver sends `answer_pair` `ALLOW`; `pair_result` `ALLOWED`
     [81 to 90].
   - Connection 4, `Test Laptop`: the same, with `DENY`: `DENIED`
     [91 to 100].
   - Connection 5, `Test Phone C`, waits; connection 6, `Test Phone D`,
     proves the same code: `reject` `PAIR_REFUSED` on 6, `pair_result`
     `CANCELED` on 5, and the offer ends `CONTESTED` [101 to 110].
   - Connection 7, `Test Phone E`, waits until the offer runs out:
     `pair_result` `EXPIRED` [111 to 118].
   - Connections 8 to 12, `Test Phone F`, from three addresses of the
     tailnet, with the code of the offer before: five `reject`
     `PAIR_REFUSED`, and the offer ends `TRIES_USED` [119 to 132].
5. While an offer lives [133 to 135], connection 13, `Test Phone B` with its
   key: `hello` with `client_nonce` and `protocol_min` 2, `key_challenge`,
   `key_proof` whose `resume` subscribes `host`, `welcome`, and the snapshot
   of `host` with `pair_offer` [136 to 140]. The device commands, each
   answered `done`: `set_presence`, `register_push` (`SANDBOX`, then
   `PRODUCTION`), `remove_push` [141 to 148]. A new `begin_pairing` of
   connection 1 ends the offer that lives `REPLACED`, and an `end_pairing`
   ends the new one [149 to 158].
6. Connection 14, `Test Laptop` with its key (denied, so unknown): `hello`,
   `key_challenge`, `key_proof`, and a `reject` `UNKNOWN_DEVICE` with its
   `signature` [159 to 162].
7. Connection 15: a `hello` of protocol 3 only, and a `reject`
   `UPDATE_REQUIRED` with `protocol_min` 1 and `protocol_max` 2 [163, 164].
8. Connection 16, the tool on the local socket: `hello`, `welcome`,
   `set_push_key` with no key (push off) and `done` [165 to 168].
9. A `ping` of connection 1 and its `pong` [169, 170]; the recorder cuts
   connection 1.
10. Connection 17, `Test Desktop` again, as BastionKit connects: `hello`,
    `welcome`, `subscribe` `host`, the terminal with its last position and
    the chat with its last `seq`, the answer of each, the input
    `echo bastion-v2-again` and its output, `close_terminal`, the last
    output of the shell, `terminal_upserted` `EXITED`, the `stream_error`
    `NOT_FOUND`, `done` and `terminal_removed` [171 to 188].

## Kinds

A kind is a field that a frame holds (`Message.field`; an arm of a `oneof`
is a field), an enum value that a frame holds (`Enum.VALUE`), or a terminal
frame (`terminal.input`, `terminal.output`, `terminal.snapshot`).
`e713_session_is_complete` reads the two frozen schemas and the two
sessions. The session must hold:

- each arm of a `oneof` and each terminal frame that the session of `v1/`
  holds;
- each field and each enum value that `bastion.proto` here has and
  `v1/bastion.proto` has not, but the values of number 0 (`_UNSPECIFIED`),
  which proto3 never puts on the wire.

It fails with the name of each kind that the session lacks and that the
next section does not list. `e713_session_is_complete` prints each kind
that protocol 2 added with its frames.

## Kinds not recorded

- `SetPushKey.key_pem`: the key of Apple's push service is a secret: a
  recording never holds one, and `set_push_key` is recorded with no key
  (push off)
- `SetPushKey.key_id`: the host takes it only beside a key (`key_pem`),
  which a recording never holds
- `SetPushKey.team_id`: the host takes it only beside a key (`key_pem`),
  which a recording never holds

## Volatile fields

As CONTRACTS-7.md 6.3 says, these change from run to run, and a replay maps
or leaves them out; they are kept here as they were recorded: every ID and
every text that holds one; every field whose name ends in `_ms`, and
`at_ms` of each line; `Ping.nonce` and `Pong.nonce`; every `signature`,
`proof`, `host_key`, `public_key`, `host_nonce`, `client_nonce`,
`addresses`, `code` and `link`; `build`, `host_name`, `os`, `arch` and
`features`; every `epoch`; the `seq` of the `host` stream;
`AgentEvent.raw_ref.offset`; `TerminalInfo.folder` and `title`; the terminal
offsets and the payload of each terminal frame; and the order of frames of
two connections, or of two streams, between two client frames.

## IDs: `<id:N>`

The rule of the README.md of `v1/`, unchanged. The ones in
`expected-client.json` are:

- `<id:6>`: the workspace (first seen in the `host` snapshot, frame 4);
- `<id:8>`: the terminal (first seen in `terminal_upserted`, frame 6);
- `<id:11>`: the chat.

## How the state is built

`expected-client.json` is a function of `session.jsonl` alone, by the rules
of the README.md of `v1/` (the sections "How the state is built", "The
keys", "States and kinds", "Removed terminals", "The entries of a chat",
"Terminal bytes" and "The form of the JSON"), unchanged, with one more
source of streams: the `resume` of a `key_proof` ties its handles as a
`subscribe` does. The frames of pairing and of the device commands change
no state there. The text fields hold no temp root.

## For a replay of `v2/`

- Connection 1 stays open while connections 2 to 16 come and go: a replay
  runs the connections side by side, in the order of the lines.
- A replay that asks again on an offer reads the code from the
  `pairing_offer` of the recording only to check the recorded proofs: a
  live host makes a new code, so a new `pair_request` needs a new proof.
- The engine's pairing clock was moved forward by `PAIR_OFFER_TTL` and one
  second before frame 117 (the clock of the book is a seam for tests), so
  that offer 6 expired; the `expires_ms` of the later offers are on that
  moved clock.
- Connections 8 to 12 came over a socket pair that the engine served as a
  WebSocket peer of the given address (`conn::serve_from`, the seam of the
  tests of E715): a loopback listener has one peer address, and the host
  counts at most `PAIR_TRIES_PER_PEER_MAX` failed tries of one address.

## Known deviations

- The engine got the environment of the recorder (above), not one with
  `HOME` in the temp root (6.2 says so for `v1/`; the README.md of `v1/`
  notes the same deviation).
- The client is the recorder's own, not `bastion_net::client::Client`,
  which has no keyed handshake and no pairing. Its `hello` of a token
  device is the one of `Client::over`: `protocol` 2, `protocol_min` 1.
- The `terminal_upserted` `EXITED` and the last output after
  `close_terminal` are in the session as the engine sent them; the engine
  does not promise them (E709 leaves the first out of its compare).
