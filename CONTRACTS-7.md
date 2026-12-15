# Bastion: contracts of part 7 (the iPhone app)

Date: 14 Nov 2026, sixth version, after five Opus checks (pairing by a one-time code that the Mac shows, the lead's design of round 4). The fixes of the fifth check are written here and not checked again. Part 7 is an iPhone app on the same engine and the same BastionKit code: the owner reads a chat, sends a message, answers an approval, sees his workspaces and their state, and looks at a terminal, from the phone, over Tailscale. This file and `proto/bastion/v1/bastion.proto` are the contracts of part 7. They rank as `CONTRACTS.md` to `CONTRACTS-6.md` do. Every rule of those files still holds unless a line here changes it, and section 15.3 lists each such line.

Only the lead changes this file. A builder reads the sections that its card names. Every number is in section 14. Section 17 lists what the writer decided where the card C7 was silent. Examples use the host `home-mac` at `100.64.0.1`; no real address, key or token of the owner is in this file.

Built and tested in the iOS Simulator only. The Simulator build is signed ad hoc ("Sign to Run Locally": no certificate and no account, as the Mac app bundle of this repository), because the Keychain of the Simulator refuses an app with no signature (9.3). What needs the owner's Apple developer account or a real phone is in section 16.2.

## 1. Words

| Word | Meaning |
|---|---|
| Token device | A device of `bastion token new` (CONTRACTS.md 11.2). It proves itself with its token. The Mac app and the tool `bastion` are token devices |
| Keyed device | A device that paired by approval (section 4). It proves itself with a P-256 signature at every connection (section 3). In part 7 only the phone pairs this way |
| Host key | The P-256 key pair of one engine (3.1). The phone pins its public half at pairing |
| Device key | The P-256 key pair of one keyed device for one host. The private half never leaves the phone |
| Approver | A token device on a connection of version 2, or the local socket (4.5). A keyed device is never an approver |
| Offer | What an approver makes with `begin_pairing`: one code that lets one device ask, for `PAIR_OFFER_TTL` (4.2). At most one lives on a host |
| Code | The secret of one offer: `PAIR_CODE_CHARS` characters of Crockford base32, upper case, made from 60 random bits (4.2). The Mac shows it as `K7QD-M2XR-9FTP`; the phone gets it from the link or from the owner's typing |
| Pair key | SHA-256 of a domain string and the code (3.3). The key of every HMAC of a pairing |
| Asker | The device whose request proof held for an offer. From then on the offer is that device's and no other's (4.3) |
| Proven | A peer is proven when a check of 3.2 or 4.6 passed: a host signature with the pinned key, or a pending proof with the pair key. Before that, nothing that it sent is shown or kept |
| Pair link | `bastion://pair?...`: where the host is, its name, and the code (5.1). The Mac app shows it as a QR code |
| Name rule | One rule for every name that a person sees and that a peer gave (a device name, a host name in a link, in `pair_pending` and in a record), the same list on both sides, written out because the engine has no Unicode tables and the two sides must never differ. Forbidden scalars: U+0000 to U+001F, U+007F to U+009F, U+00AD, U+061C, U+180E, U+200B, U+200E, U+200F, U+2028 to U+202E, U+2060 to U+2064, U+2066 to U+206F, U+FEFF, U+FFF9 to U+FFFB, U+E0001, U+E0020 to U+E007F. U+200C and U+200D are allowed (emoji and scripts need them). The checks run in this order: empty, then the first forbidden scalar, then too long. A host name that is empty after the forbidden scalars are taken out is written as `host` (in a link and in `pair_pending`). `tests/fixtures/keys/names.json` holds names with the answer of each, and both sides test against it (card S7b writes it) |
| Fingerprint | Lower-case hex of the SHA-256 of the 65 bytes of a public key: 64 characters. Only `bastion doctor` and the checks of 16.1 use it |
| Dialed address | The IP address that the phone's socket connected to. A name is resolved first, on the phone, and the address is dialed (5.2) |
| Connection version | The protocol version of one connection: `welcome.protocol` (section 2) |
| Presence | Whether the owner uses the app of a device at this moment, and which chat it shows (7.4) |
| Push | A notification that the engine sends through Apple's push service (APNs) to a phone whose app does not run (7.3) |
| Tailnet address | An address in `100.64.0.0/10` or `fd7a:115c:a1e0::/48` |
| Character | One Unicode scalar, on both sides: a Rust `char`, a Swift `Unicode.Scalar`. Every length "in characters" in this file counts scalars |

## 2. Protocol versions

### 2.1 The rule

1. `PROTOCOL_VERSION` becomes 2, `PROTOCOL_VERSION_MIN` is 1 (section 14). Each side speaks the current version and the one before it: a host of protocol N accepts clients of N and N-1, and a client of N talks to a host that chooses N-1. From protocol 3 on, both numbers move up by one together.
2. **The build is information, not a check.** The exact build match of CONTRACTS.md 4.2 ends, on the WebSocket and on the local socket. A host of protocol 2 accepts a `hello` of protocol 1 whose build differs: every change of the schema since the first day was additive, so a client of protocol 1 of any build understands what a host of protocol 2 sends on a connection of version 1 (2.4). A build that differs is one `info` line in the engine log, with both builds.
3. **What cannot be fixed after the fact.** A host of protocol 1 that is deployed today refuses every `hello` whose `protocol` is not 1 or whose build is not its own. No later change helps it. So the hosts are updated first (the deploy script), then the apps. A client of protocol 2 that meets such a host gets `reject` `UPDATE_REQUIRED` with no range (2.2), and shows "Update the host". A phone that sends `pair_request` to such a host gets `goodbye` `BAD_FRAME` ("the first frame must be hello"), and shows row 4 of 5.3.
4. **`minClientBuild` of ARCHITECTURE.md 5.2 is not built.** Builds are git hashes and have no order. The lowest protocol version that a host speaks takes its place: a client below it gets `UPDATE_REQUIRED` with the range, and knows which side is too old (decision D1).
5. **Schema changes after the freeze.** Card E701 freezes the schema of version 1 (6.1). Every change of `proto/` merged after E701 is a change of protocol 2: it gets a row in the table of 2.4 that says what each side does on a connection of version 1 (as a rule: not sent there), or it waits for the next freeze (E713). The leads of parts 4 and 5 are told before E701 merges. Test 4 of 6.3 fails for a field that a host sends on version 1 with no such row.

### 2.2 The handshake with versions

`hello` of protocol 2 carries `protocol` (the highest version that the client speaks) and `protocol_min` (the lowest). A `hello` of protocol 1 has no `protocol_min` (it reads 0), and 0 means "the same as `protocol`". The first frame `pair_request` carries the same two fields (4.3).

The host, before any check of a device (it replaces the first check of CONTRACTS.md 4.1 step 3):

1. Client range: `cmax = protocol`, `cmin = protocol_min` or `protocol` when 0. `cmin` above `cmax`, or `cmax` 0: `goodbye` `BAD_FRAME`, close.
2. The version of the connection is `v = min(cmax, PROTOCOL_VERSION)`.
3. `v` below `max(cmin, PROTOCOL_VERSION_MIN)`: no version in common. `reject` `UPDATE_REQUIRED` with `host_build`, and, only when `cmax` is 2 or more, `protocol_min = PROTOCOL_VERSION_MIN` and `protocol_max = PROTOCOL_VERSION`. `message`: "This client speaks protocol <cmin> to <cmax>, this host <min> to <max>." Close.
4. Else the checks of the device go on (CONTRACTS.md 4.1, or 3.2 for a keyed `hello`, or 4.3 for `pair_request`), and `welcome.protocol` is `v`.

The client:

1. A `welcome` whose `protocol` is outside its own range: a bad handshake (the connection closes and counts as a failure of the transport).
2. `reject` `UPDATE_REQUIRED`: `Connection.lastReject` (S1: `public private(set) var lastReject: BNReject?`, set before the state turns `rejected`) gives the range. With `protocol_max` set: when `protocol_max` is below the `protocol_min` that the client sent, the host is too old: "Update Bastion on <host name>." Else this app is too old: "Update Bastion on this phone." (on the Mac, card A713: "Update Bastion on this Mac."). With `protocol_max` 0 (a host of protocol 1, 2.1 rule 3): "Update Bastion on <host name>.". The state is `rejected(.updateRequired)`, as today: no retry until the owner presses "Try again".
3. The client keeps `welcome.protocol` for the life of the connection and follows 2.4 when it is 1.

The conformance cases change with this (CONTRACTS.md 4.2): `conf_reject_protocol` sends `protocol` 3 with `protocol_min` 3 and expects `UPDATE_REQUIRED` with the range 1 to 2; `conf_reject_build` becomes `conf_build_differs_is_accepted` (another build gets `welcome`); `conf_welcome` expects `protocol` 2. These are changes of tests that exist, made by the lead in the shared change S1 (15.2).

### 2.3 The version on each side

| Side | Speaks | Sends in `hello` / `pair_request` |
|---|---|---|
| Engine of part 7 | 1 and 2 | (host) |
| BastionKit of part 7 (Mac app and phone) | 1 and 2 | `protocol` 2, `protocol_min` 1; a keyed `hello` and `pair_request`: `protocol_min` 2 |
| The tool `bastion` and `bastion_net::client` | 1 and 2 | `protocol` 2, `protocol_min` 1 |
| Mac app and engine of today, deployed | 1 only | `protocol` 1 |

A keyed `hello` and a `pair_request` need version 2: a keyed device or a pairing does not exist on a connection of version 1.

**Not reachable in part 7.** A host of protocol 1 refuses a client of 2 outright (2.1 rule 3), and a host of 2 never chooses 1 for a client whose `cmax` is 2. So the version-1 path of a client of part 7 runs only in tests (A712) until protocol 3, and nobody tests it against a real host. The same holds for the Mac text of the row `begin_pairing` of 2.4.

### 2.4 A connection of version 1

On a connection of version 1, neither side sends a message, a `oneof` arm, a field or an enum value that the frozen schema of version 1 (`tests/fixtures/protocol/v1/bastion.proto`, 6.1) does not have, and neither side needs a field that version 1 does not send. Each thing that is new in 2:

| New in 2 | On a connection of version 1 |
|---|---|
| `Hello.protocol_min` | A client of 1 does not send it; the host reads 0 (2.2) |
| `Hello.client_nonce`, arms `key_proof`, `key_challenge` (with `KeyChallenge.addresses`) | Do not exist: only token devices connect. A keyed `hello` always says `cmin` 2 |
| Arms `pair_request`, `pair_cancel`, `pair_pending`, `pair_result`, and every field of their messages | Do not exist. `pair_request` says `protocol_min` 2; a host of 1 cannot pair (2.1 rule 3) |
| `Reject.protocol_min`, `protocol_max` | Set only for a `hello` with `protocol` 2 or more |
| `Reject.signature` | Set only for a reject that answers `key_proof`, which version 1 does not have |
| `RejectCode` `PAIR_REFUSED` | Only an answer to `pair_request` |
| `HostSnapshot.pair_offer` | Never set |
| `HostEvent` arms `pair_offer_upserted`, `pair_offer_ended` | Not sent. The `host` stream of that subscription numbers its own events: each event that it sends has the `seq` of the one before plus 1, from the `seq` of its snapshot. Reason: a gap stops the stream (CONTRACTS.md 6.1 rule 4), and the `host` stream has no position across subscriptions (6.4), so the numbers of one subscription need not be those of the engine |
| `Command` arms `begin_pairing`, `end_pairing`, `answer_pair`, `register_push`, `remove_push`, `set_presence`, `set_push_key`; `CommandResult.pairing_offer` | A client never sends them. A host that gets one on a connection of version 1 answers `INVALID_ARGUMENT` "This command needs protocol 2.". The Mac app shows "Add a phone" off on such a host, with "Update Bastion on <host name> to add a phone." (not reachable in part 7, 2.3) |
| Enums `DeviceKind`, `PairOutcome`, `PairDecision`, `PushEnvironment` | Only inside new messages |
| `Command` arm 98 `search_files`, `CommandResult` arm 65 `search_results` (CONTRACTS-9.md section 3) | A client never sends them. A host answers `INVALID_ARGUMENT` "This command needs protocol 2." |
| `Command` arms 121 to 127 (`list_data_connections` to `stop_data_run`), `CommandResult` arms 81 to 84 (`data_connections` to `data_result`), and every field and enum of their messages (CONTRACTS-13.md section 9) | A client never sends them. A host answers `INVALID_ARGUMENT` "This command needs protocol 2." |
| `GitState.uncommitted` (10), `PullRequest.conflicts` (9) (CONTRACTS-6.md 5.6) | Not sent: the host clears them in the `git:` stream and in the result `pull_request` |

So a client of version 1 gets nothing of part 7: no offer shows on an old Mac app, and no push follows a presence that it never sent (7.4).

### 2.5 What a receiver does with what it does not know

By 2.4 none of these is sent between the two versions that a connection can have. The rules are for a fault and for the future.

- **Unknown field:** ignored, on both sides (CONTRACTS.md 2.4). Rust drops it, Swift keeps it (CONTRACTS.md 13.3). No code needs it.
- **Unknown enum value:** kept as its number. Rust (prost) keeps the `i32`, and the getter of the field gives the value 0 (`_UNSPECIFIED`); code that matches reads `try_from` and takes a refusal as unknown. Swift keeps `.UNRECOGNIZED(n)`. A `reject` with an unknown code that is signed (3.2 device rule 4) shows row 15 of 5.3; the number that arrived goes to the log.
- **Text of a peer that is not proven.** The phone never shows the `message` of a `reject` or a `goodbye`, from any peer, proven or not, and nothing at all of a peer that is not proven (section 1). It logs the message (`Logger`, category `pairing` or `connection`) and shows only its own fixed texts of 5.3. Before a pairing peer is proven, `<name>` is the `name` of the link or the text that the owner typed; after it, the `host_name` of `pair_pending`, cut to `DEVICE_NAME_MAX` characters, with every scalar of the scalars that the name rule forbids (section 1) removed (the rule of 4.3 step 3). Reason: anyone in the path writes that text, and it could steer the owner (decision D41).
- **Unknown arm:** the message reads as having no body. The host: a `ClientMessage` with no body is a bad frame (CONTRACTS.md 2.4); a `Command` with no body answers `INVALID_ARGUMENT` (8.1). A client: a `HostMessage` with no body is dropped; a `HostEvent` with no body counts for its `seq` and changes nothing (as `HostStore` does today); an `AgentEvent` with no body counts for its `seq` and adds nothing.

### 2.6 A host newer than this app (card A725)

Every change of the schema goes into protocol 2 until the freeze E713 (2.1 rule 5). So an app of an older build and a host of a newer one both speak 2, connect with no word, and the app drops what it does not know (2.5). An approval whose new option gets no button then looks stuck. What arrives is the only sign, so the app reads it and says so, softly.

1. **The sign.** `NewerHosts.holdsUnknown` (`BastionKit/Connection/NewerHosts.swift`) walks a message and is true for a field that this build does not know (a new `oneof` arm is a field) or an enum value that it does not know (`.UNRECOGNIZED(n)`), at any depth. The apps run it on each `host` message (`ConnectionEvent.host`: the snapshot and every `HostEvent`) and on each reset and event of a `session:` stream (`ChatEvent.reset`, `ChatEvent.event`). The schema only adds (6.4) and the gate checks that `bastion.pb.swift` matches it, so a host of the same build never trips it: the Mac's own Local engine shows nothing.
2. **One banner for each host.** `NewerHosts` holds the hosts whose banner shows, by the ID of the record. Once a host shows its banner, nothing more is checked for it in this run. The close button takes it away; the closed hosts are kept in `UserDefaults` (`newerHosts.closed`) under the build of the app, so a closed banner comes back only with another build of the app. The build is `CFBundleVersion` on the phone (what it sends in `hello`) and the engine's build on the Mac (`LocalEngine.build`, the build of the app too).
3. **The words.** Fixed, with `<host>` the name of the record by the name rule of 2.5 (`NewerHosts.shownName`: the forbidden scalars out, cut to `DEVICE_NAME_MAX`, `host` when nothing is left). Nothing that the host sent is shown.
   - Phone: "Bastion on <host> is newer than this app. Update this phone to see everything."
   - Mac: "Bastion on <host> is newer than this app. Update Bastion on this Mac to see everything."
4. **Where.** Phone: a panel as a row of 5.3, with the sign of "update" and a close button, under the rows of the hosts on the workspaces screen, and at the top of a chat of that host. Mac: a strip as wide as the window under its title bar, while the window shows that host (`ShellModel.headerHostID`); the dock moves down by its height. Neither blocks anything.
5. **An approval with an option that the app cannot show** (`ApprovalChoices.needsNewerApp`: a value of `options` or a `kind` of a choice is `.UNRECOGNIZED`):
   - Phone: no button (9.1), and the line "This request needs a newer Bastion. Answer it on the Mac, or update this phone." in place of "Answer this on your Mac.".
   - Mac: the note "This request needs a newer Bastion. Update Bastion on this Mac to answer it." under the box of the card, in the Dashboard's cards too. The buttons that this build knows still answer.
6. **Not covered.** A `HostMessage` arm that this build does not know is dropped inside `Connection` (2.5) and never reaches the apps; neither does a new arm of a `CommandResult`. A newer host shows its banner at its first new `HostEvent`, snapshot field or `AgentEvent`.

Test: `a725_unknownValueShowsTheBannerOnce` (BastionKit) fails when an unknown arm or value no longer shows the banner; `a725_aRecordedEngineSessionShowsNoBanner` reads every host frame of the recorded session of protocol 2 (6.5) and fails if a host of this schema would show it; `a725_aNewerHostShowsItsBannerUntilClosed` and `a725_anApprovalWithAnUnknownOptionSaysSo` (Mac) check the window and the card. `--fixture --newer-host` makes the fixture of the phone such a host (a git login of an unknown state, an approval with an unknown option), to see it in the Simulator: `test_a725_simNewerHostBannerAndApprovalLine`.

## 3. Device keys and the keyed handshake

### 3.1 The keys

- **The host key.** `<root>/state/host_key.p8`: the PKCS#8 DER bytes of a P-256 key pair (with its public key, the form that `ring` writes), mode 0600, in `state/` (mode 0700). Made when the file is missing (`ring::signature::EcdsaKeyPair::generate_pkcs8` with `ECDSA_P256_SHA256_FIXED_SIGNING`, written to a new file of mode 0600 and renamed). `bastiond` loads or makes it at its start, from card E703 on; until E703 is merged, the keyed and pairing branches reach `not_built` (15.2). A file that does not parse stops the engine: "bastiond: the host key file does not parse: <cause>. Move it away to make a new key; every paired phone must then pair again." The engine never replaces it by itself. Each root has its own key, so the stable and the test engine differ. No Secure Enclave: the engine is a background service (CONTRACTS-4.md W17 gives the same reason for the Keychain).
- **Where the engine holds it.** Inside `DeviceStore` (it is `Clone`), in a private `Arc<OnceLock<HostKey>>`. S1 writes, in full, in `devices.rs`: `pub(crate) fn host_key_slot(&self) -> &OnceLock<HostKey>` and the type `HostKey` as an opaque struct of `keys.rs`. E703 fills the slot (`keys::load_at_start`, `keys::host_key(&DeviceStore) -> Result<&HostKey, EngineError>`, which loads on first use when the slot is empty); E704 never touches it. `DeviceStore::open(file)` keeps its signature, stays sync, starts no task and needs no runtime: the tool opens a `DeviceStore` with neither (`bin/bastion.rs`). So `conn::Host` gets no field and no test literal of `Host` changes.
- **The pairing book and the registry.** The offer and the kept outcomes live in `PairBook` (`pairing.rs`, 12.3), held in a second private `Arc` of `DeviceStore` (`#[doc(hidden)] pub fn pair_book(&self) -> &PairBook`, written by S1; public only so that the acceptance tests outside the crate reach the book of a running host). `PairBook` holds no `Registry`: each of its methods that publishes takes `&Registry`; `pair_wire.rs` and `pair_answer.rs` pass `&host.registry`. Expiry is lazy: each call of the book first ends the offer when its `expires_ms` passed, and drops kept outcomes older than `PAIR_OFFER_TTL`. Besides, `pair_answer.rs` starts one tokio task at the first `begin_pairing` of the life of the engine (with clones of `host.registry` and of the `DeviceStore`): it sleeps until the `expires_ms` of the offer, then calls `PairBook::expire(now, &registry)`; with no offer it waits on a `tokio::sync::Notify` of the book (decision D42).
- **The listen addresses.** `PairBook::set_addresses(Vec<SocketAddr>)`, called by `ws::serve` with the addresses that `bind` bound, and by each loopback listener of tests with its own address (S1, in `ws.rs`). The IPs, without duplicates, in that order, are the `addresses` of `pair_pending` and `key_challenge`; at most `PAIR_ADDRESSES_MAX` are sent (the first ones). An engine with no WebSocket listener has none: it cannot make an offer (4.2) and answers no keyed `hello` (it has no listener to get one on).
- **A device key.** One P-256 key pair for each host record of the phone, made before the first `pair_request` to that host, under the account of the record ID that the phone makes then (4.7). "Pair again" makes the new key under the account `<record id>.new` and moves it to `<record id>` only at `ALLOWED` (`DeviceKeys.promoteKey`, 3.5), so a deny or a cancel leaves the key that the host knows. With a Secure Enclave the private key lives there and never leaves it; with none (a test, or a device where making one fails) it is a software key in the Keychain, readable on this device only (3.5).
- **Forms.** A public key is SEC1 uncompressed: 65 bytes, `0x04 ‖ X ‖ Y` (`P256_PUBLIC_KEY_BYTES`): in CryptoKit `x963Representation` (not `rawRepresentation`, which is 64 bytes). A signature is ECDSA P-256 with SHA-256 over the bytes of 3.3, in the fixed form `r ‖ s`, 64 bytes (`P256_SIGNATURE_BYTES`): `ring::signature::ECDSA_P256_SHA256_FIXED` in Rust, `P256.Signing.ECDSASignature.rawRepresentation` in CryptoKit. An HMAC is HMAC-SHA256, 32 bytes (`PAIR_PROOF_BYTES`): `ring::hmac` with `HMAC_SHA256` (checked with `ring::hmac::verify`, in constant time), `HMAC<SHA256>` in CryptoKit (checked with `isValidAuthenticationCode`). A key, a signature or an HMAC of another length, or a key that is not a point of the curve, fails its check. A nonce is `AUTH_NONCE_BYTES` random bytes from the system's generator, made for one use. The only nonce that is sent twice is the `client_nonce` of one pairing request, in the identical `pair_request` of a redial (4.6).
- `bastion doctor` gets the check `host-key`: it passes when the file is missing (the next start makes it) or has mode 0600 and parses; the detail shows the fingerprint.

### 3.2 The frames

A keyed device proves itself at every connection. The host proves itself first, over a fresh nonce of the device, before the device says who it is.

```
C → H  hello          { protocol 2, protocol_min 2, build, session_id, client_nonce }   device_id, token, resume empty
H → C  key_challenge  { host_id, host_key, host_nonce, addresses, signature: host proof }
C → H  key_proof      { device_id, signature: device proof, resume }
H → C  welcome  or  reject
```

One extra round trip. `HANDSHAKE_TIMEOUT` covers the whole exchange on both sides: from the open of the carrier to `key_proof` at the host, from the send of `hello` to `welcome` at the client.

The host:

1. The version (2.2). A `hello` with `client_nonce` set and a version below 2 cannot happen on a host of 2 (it says `protocol_min` 2): `reject` `UPDATE_REQUIRED`.
2. `client_nonce` not `AUTH_NONCE_BYTES` long, or `device_id`, `token` or `resume` not empty: `goodbye` `BAD_FRAME`, close.
3. On the local socket: `reject` `UNKNOWN_DEVICE` ("A keyed device connects on the tailnet only."). The local socket is for the processes of the host, which use tokens.
4. It makes `host_nonce`, signs the host proof with the host key, and sends `key_challenge` with the listen addresses (3.1).
5. The next frame must be `key_proof`, at most `MAX_HELLO_BYTES` long. Any other frame: `goodbye` `BAD_FRAME`. No frame before the end of `HANDSHAKE_TIMEOUT`: close with no message (CONTRACTS.md 4.2 `silent`).
6. It reads the device of `key_proof.device_id` from `devices.json` (12.1), only when the ID passes `is_valid_id` (a lower-case UUID v4). It verifies the signature in every case, against a fixed dummy key when the ID is not valid, the device is unknown or it has no key, so the time does not show which ID exists. A revoked device: `reject` `REVOKED`, whatever the signature. An ID that is not valid, an unknown device, a token device, or a signature that does not verify: `reject` `UNKNOWN_DEVICE` (one answer for all). Each of these two rejects carries `signature`: the reject bytes of 3.3, signed with the host key.
7. It sends `welcome`, then handles `key_proof.resume` as `hello.resume` (CONTRACTS.md 4.1 step 5). `Caller.device_id` is the device ID.

The device (`KeyedHandshake`, card A704):

1. Before it dials, `KeyedHandshake.beforeDial(endpoint)`: when the endpoint is a tailnet address, it checks that one of its own interfaces holds a tailnet address (`TailnetCheck`, 5.2 step 0); none: row 2 of 5.3, and the connection waits for the owner's "Try again". A loopback endpoint (a build for the Simulator, the fixture, the host of E711) is dialed with no such check. It sends `hello` with a fresh `client_nonce`.
2. The first answer must be `key_challenge`, `reject` or `goodbye`. A `reject` `UPDATE_REQUIRED` is handled as in 2.2 (a stop until "Try again"). Any other `reject`, and a `goodbye`, are a failure of the transport, retried with the waits of CONTRACTS.md 4.4. For `key_challenge` it checks, in this order: `host_key` is byte for byte the pinned key of the host record; `host_id` is the `firstHostID` of the record; `host_nonce` is `AUTH_NONCE_BYTES`; `addresses` holds 1 to `PAIR_ADDRESSES_MAX` entries of 4 or 16 bytes, and the dialed address is one of them; the signature verifies with the pinned key. When a check fails, or the first answer is a `welcome`: the device closes the socket at once and sends nothing more. The state is `unverified` (9.2), shown as row 20 of 5.3. The connection keeps its record and its key, and dials again with the waits of CONTRACTS.md 4.4; it connects only when a later handshake passes every check. Any other first answer is handled as a `welcome` first answer.
3. It signs the device proof with its device key, over the host key that it checked (the pinned key; in `finishing` of 4.6, the `host_key` of the stored `pair_pending`), and sends `key_proof` (BastionKit sends an empty `resume` and subscribes after `welcome`, as today). When `sign` throws `DeviceKeysError.noKey`: state `keyMissing`, row 23, no retry. Any other throw: row 13, retried when the owner presses "Try again".
4. `welcome.host_id` must equal the `firstHostID`; else as rule 2. A `reject` after `key_proof` counts only when its `signature` verifies, with the pinned key, over the reject bytes of 3.3 for this `client_nonce` and `host_nonce`: then `rejected` with row 21 (`UNKNOWN_DEVICE`), 22 (`REVOKED`) or 15 (another code), and no retry until the owner acts. A reject with no signature, or one that does not verify, is a failure of the transport, retried. Any other frame after `key_proof`, a `goodbye`, or no `welcome` within `HANDSHAKE_TIMEOUT` is a failure of the transport, retried.

What this gives: a recorded `key_proof` does not verify for a new `host_nonce`, and a recorded `key_challenge` or signed reject does not verify for a new `client_nonce`, so no part of a handshake can be replayed. No frame that the pinned key did not sign stops a paired phone for longer than a retry, except a forged `reject` `UPDATE_REQUIRED` before `key_challenge`, which stops it until "Try again" (section 13). A machine that took the address of the host cannot sign the host proof. A machine elsewhere that relays to the host fails the address rule: the host signs its own addresses, and on a tailnet a packet to an address reaches only the node that owns it. A machine that got its own key pinned on the phone (it saw a code, section 13) cannot relay either: the device proof holds the host key that the phone checked, so the real host, which verifies over its own key, answers `UNKNOWN_DEVICE`. Such a machine can only pose as a host of its own. The handshake proves the two ends, not the frames after `welcome`: there is no TLS and no channel binding (section 13).

### 3.3 The exact bytes

Each input is a concatenation with no separator. A domain string is its ASCII bytes with no terminator; no domain string is a prefix of another. An ID is the 36 ASCII bytes of the lower-case UUID. A key is its 65 bytes (3.1). A number is big-endian. Two blocks have a variable length, and each says its own length first:

- `A`, the addresses: 1 byte, the count (1 to `PAIR_ADDRESSES_MAX`); then for each address, in the order of the frame, 1 byte with its length (4 or 16) and the address in network order.
- `N(s)`, a name: 1 byte, the length of the UTF-8 bytes of `s` (at most 4 × `DEVICE_NAME_MAX` = 160, so it fits; each side checks the length of a name in characters before it builds `N`, 4.3 step 3 and 4.6); then those bytes.

Every row has a fixed part, then at most two such blocks at its end, so no two inputs of one row read alike; the domain strings keep the rows apart.

**28 Nov 2026, the rename to Bastion:** the domain strings start with `bastion-v2-` (the old name before). A build of before that date and one of after cannot pair or prove a key to each other; the keys themselves did not change, so a paired device needs only the new build. `tests/fixtures/keys/vectors.json` was made again with the same two keys.

| Name | Bytes | Made by, checked by |
|---|---|---|
| Pair key | SHA-256 of `"bastion-v2-pair-key"` (19) ‖ code (`PAIR_CODE_CHARS` ASCII bytes: upper case, no dash, after the reading rule of 4.2) | The host at `begin_pairing`; the phone from the link or the typed code. 32 bytes: the key of the four HMAC rows. Never sent, never logged |
| Request proof | HMAC(pair key, `"bastion-v2-pair-request"` (23) ‖ device_id (36) ‖ kind (1: the number of the `DeviceKind` value) ‖ device key (65) ‖ client_nonce (32) ‖ `N(name)`) | The phone, into `PairRequest.proof`; the host, with the pair key of the offer |
| Pending proof | HMAC(pair key, `"bastion-v2-pair-pending"` (23) ‖ host_id (36) ‖ host key (65) ‖ device_id (36) ‖ device key (65) ‖ client_nonce (32) ‖ host_nonce (32) ‖ expires_ms (8) ‖ `A` ‖ `N(host_name)`) | The host, into `PairPending.proof`; the phone. `host_name` is the text as sent, after the host cut it (4.3) |
| Cancel proof | HMAC(pair key, `"bastion-v2-pair-cancel"` (22) ‖ host_id (36) ‖ device_id (36) ‖ client_nonce (32) ‖ host_nonce (32)) | The phone, into `PairCancel.proof`; the host |
| Pair result | `"bastion-v2-pair-result"` (22) ‖ host_id (36) ‖ device_id (36) ‖ device key (65) ‖ client_nonce (32) ‖ host_nonce (32) ‖ outcome (1: the number of the `PairOutcome` value) | Signed with the host key into `PairResult.signature`; checked by the phone with the `host_key` of the stored `pair_pending` |
| Host proof | `"bastion-v2-host-proof"` (21) ‖ host_id (36) ‖ client_nonce (32) ‖ host_nonce (32) ‖ `A` | Signed with the host key into `KeyChallenge.signature`; checked by the device with the pinned key |
| Device proof | `"bastion-v2-device-proof"` (23) ‖ host_id (36) ‖ host key (65) ‖ device_id (36) ‖ client_nonce (32) ‖ host_nonce (32) | Signed with the device key, over the host key that the device checked (3.2 device rule 3); checked by the host with the stored device key, over its own host key |
| Reject | `"bastion-v2-reject"` (17) ‖ host_id (36) ‖ client_nonce (32) ‖ host_nonce (32) ‖ code (1: the number of the `RejectCode` value) | Signed with the host key into `Reject.signature`, for a reject that answers `key_proof` (3.2 host step 6); checked by the device with the pinned key |

**The test vectors.** `tests/fixtures/keys/vectors.json`, and the script that made it, `tests/fixtures/keys/make_vectors.py` (Python 3, standard library only), both written by the lead in S1. Neither the Rust nor the Swift code makes the vectors that test it (decision D27). The device proof input holds the 65 bytes of the `host` public key (Round 5). The lead runs, with OpenSSL 3 or later (`/opt/homebrew/bin/openssl`; the LibreSSL of macOS gives the same bytes only with the option of step 1), for each of the two test key pairs `host` and `device`, made for this file only:

1. `openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -pkeyopt ec_param_enc:named_curve -out host.pem`. Without `named_curve` an old OpenSSL writes explicit curve parameters, which `ring` refuses.
2. `openssl pkcs8 -topk8 -nocrypt -in host.pem -outform DER -out host.p8`: the form that `ring` reads (it holds the public key `[1]`; `openssl asn1parse -inform DER -in host.p8 -strparse 27` shows it).
3. `openssl pkey -in host.pem -pubout -outform DER -out host.pub.der`: its last 65 bytes are the public key (the DER is 91 bytes; the script stops when it is not).
3b. `openssl pkey -in host.pem -pubout -out host.pub.pem`, for the check of step 6.
4. `openssl ec -in host.pem -outform DER -out host.ec.der`: it starts with `30 77 02 01 01 04 20`, and the 32 bytes after that prefix are the scalar, the form of CryptoKit `rawRepresentation`. The script checks the prefix and stops when it differs.
5. `python3 tests/fixtures/keys/make_vectors.py inputs`: reads `host.pub.der` and `device.pub.der`, takes the fixed values (code, IDs, nonces, `expires_ms`, addresses, names, numbers) from constants in the script, builds every input of the table above, computes the pair key and the three HMACs with `hashlib` and `hmac`, and writes each signed input to `<row>.bin`.
6. For each signed row, `openssl dgst -sha256 -sign host.pem -out <row>.der <row>.bin` (the device key for the device proof). `make_vectors.py sig <row>.der` turns the DER into `r ‖ s`: it reads `SEQUENCE { INTEGER r, INTEGER s }`, drops one leading `00` of each, and pads each to 32 bytes on the left. It writes the DER again from `r ‖ s` and the lead runs `openssl dgst -sha256 -verify host.pub.pem -signature <row>.re.der <row>.bin`, which must print "Verified OK".
7. The lead signs the host proof again until one signature has an `r` or an `s` below 2^248 (it starts with `00` after the padding: about one try in 128), and keeps it as `short_signature`, after the round trip and the `-verify` of step 6.
8. `make_vectors.py write` writes the file.

The form of the file, every byte value as lower-case hex:

```json
{"host":{"pkcs8":"<hex>","scalar":"<64 hex>","public":"<130 hex>"},
 "device":{"pkcs8":"<hex>","scalar":"<64 hex>","public":"<130 hex>"},
 "code":"K7QDM2XR9FTP","typed":"k7qd-m2xr-9ftp","host_id":"<id>","device_id":"<id>",
 "client_nonce":"<64 hex>","host_nonce":"<64 hex>","expires_ms":1794400600000,
 "addresses":["100.64.0.1","fd7a:115c:a1e0::1"],"name":"Marc\u2019s iPhone","host_name":"Marc\u2019s Mac mini",
 "kind":1,"outcome":1,"reject_code":1,
 "pair_key":{"input":"<hex>","sha256":"<64 hex>"},
 "request_proof":{"input":"<hex>","hmac":"<64 hex>"},
 "pending_proof":{"input":"<hex>","hmac":"<64 hex>"},
 "cancel_proof":{"input":"<hex>","hmac":"<64 hex>"},
 "pair_result":{"input":"<hex>","signature":"<128 hex>"},
 "host_proof":{"input":"<hex>","signature":"<128 hex>"},
 "device_proof":{"input":"<hex>","signature":"<128 hex>"},
 "reject":{"input":"<hex>","signature":"<128 hex>"},
 "short_signature":{"row":"host_proof","signature":"<128 hex>"},
 "host_fingerprint":"<64 hex>"}
```

Both names hold U+2019, so their length in characters (13 and 15) differs from their length in UTF-8 bytes (15 and 17): the vectors fail a length byte counted in characters.

Both sides test against it (`e703_vectors`, `a720_vectors`): each builds every input and checks it byte for byte, reads `typed` with the reading rule of 4.2 and gets `code`, checks every HMAC, verifies every signature and `short_signature` with the other side's key form, and checks that its own signatures of each input verify with the public key.

### 3.4 Lost phone

`bastion token revoke <device_id>` marks a keyed device as it marks a token device: its next handshake gets `REVOKED`. An open connection stays open until it ends, as CONTRACTS.md 11.2 says (section 13, "A stolen phone"). The engine sends no push to a revoked device and removes its push row at its next start (7.3). To find the ID: `bastion token list` (new, 8.2) prints each device of `devices.json`. No devices page in part 7.

After "Pair again", `devices.json` keeps the entry of the old key too (nothing can tell the host which entry it replaces). The entry of that name with the newest `paired_ms` is the phone; the owner revokes the older one. The same holds for an entry that no phone can use (a pairing that the phone forgot after the host stored it, 4.6, or a pairing through a host that posed, section 13): `token list` shows it, and `token revoke` removes its use.

### 3.5 The Swift type: `DeviceKeys`

`apple/BastionKit/Sources/BastionKit/Hosts/DeviceKeys.swift` (card A702). CryptoKit and Security only; no UIKit, no AppKit.

```swift
/// The device keys of this device, one for each host record. Hides whether a
/// key is in the Secure Enclave or a software key in the Keychain.
public protocol DeviceKeys: Sendable {
    /// Makes a new key under `account`, in place of any key it had, and
    /// returns its public key (65 bytes, x963).
    func makeKey(account: String) throws -> Data
    /// The public key (65 bytes), or nil when the account has none.
    func publicKey(account: String) throws -> Data?
    /// A signature (64 bytes, r ‖ s) of `message` with the key of the account.
    func sign(_ message: Data, account: String) throws -> Data
    /// Moves the key of `from` to `to`, in place of the key of `to`. When
    /// `from` has no key and the key of `to` has the public key `expecting`,
    /// it is a success: the move was done before a crash (4.7). Else, with
    /// no key under `from`, it throws `DeviceKeysError.noKey`.
    func promoteKey(from: String, to: String, expecting: Data) throws
    func removeKey(account: String) throws
}
/// `sign` and `promoteKey` for an account with no key. Any other failure of
/// the Keychain is a `KeychainError` with its status.
public enum DeviceKeysError: Error, Equatable { case noKey(account: String) }
/// The real one. `makeKey` first tries to make a `SecureEnclave.P256.Signing.PrivateKey`
/// with an access control of `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and
/// `.privateKeyUsage`, and keeps its `dataRepresentation` (which only this Secure Enclave
/// can use). When that throws, it makes a `P256.Signing.PrivateKey` and keeps its
/// `rawRepresentation`. It never decides by `SecureEnclave.isAvailable` alone: that flag
/// is true in the Simulator. Both are generic passwords of `service`, account = `account`,
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, with one byte before the data that
/// says which kind it is.
public struct KeychainDeviceKeys: DeviceKeys { public init(service: String) }
/// The fake for tests: software keys in memory.
public final class MemoryDeviceKeys: DeviceKeys, Sendable { public init() }  // its state behind a lock, so the check is real
```

The account is the host record ID, or `<record id>.new` during "Pair again" (3.1). The keys are usable after the first unlock of the phone, so that a reconnect in the background and "Deny" from the locked screen work (7.6); "Allow" needs the unlocked phone by the option of its action, not by the key (section 13). The phone uses `KeychainDeviceKeys(service: "com.marclamy.bastion.keys")`. A Keychain status that is not success or "not found" is thrown as `KeychainError` with its number (as `KeychainTokenStore` does), and logged with it. Errors are shown, never dropped.

The stored form (one kind byte, then the data) is written and read by two internal functions, `KeychainDeviceKeys.encode` and `decode`, which `a702_storedFormRoundTrip` tests on macOS. The Keychain itself is tested in the Simulator only: `a718_simShowsWorkspaces` connects with a Keychain key, and `a718_simKeyKeptAcrossLaunch` ends the app and starts it again, and it connects with no new pairing (16.1). No macOS test writes to the owner's login Keychain (decision D54).





**Decided after the check of A703 (the lead, 14 Nov).** One state that the table of 4.6 does not have: in a "Pair again" whose proven `pair_pending` comes from another host than the first host of the record, the session holds before it waits and the screen asks "Pair with <name> in its place?". Until the owner's yes, an `ALLOWED` stores nothing; a no ends the request as a cancel does; with no answer until `ends_at` the request ends as one that ran out. At a start of the app, a request whose key is gone is forgotten and the row of a code that no longer works shows. `makeRequest` while a request lives forgets that request first.

**Decided after the check of A723 (the lead, 14 Nov).** `pairing.json` and the records file are written with the file protection `completeUntilFirstUserAuthentication` (the same moment from which the key can be used), and are not in a backup; both are set again after every save. `forget` never takes a key that a record uses: when the records already hold the record of this request with its host key (step 1 of 4.7 ran before a crash), a forget finishes 4.7 instead (the key is promoted, the file is removed). `storePending` and `markCanceling` read the file first and write only for the request that the file holds: `ends_at` never changes after its first write, and a late call for a request that is gone writes nothing. A host name with nothing left after the name rule gives the record name `host`.

**Decided after the check of E703 (the lead, 14 Nov).** The host key file is written under a temp name in the same folder and then hard-linked to its name, never renamed over it: the link fails when the name exists, and the engine then loads what is there. So no engine ever replaces a key file, also not in a race of two engines on one root. A key is made only when the file is not there; any other read error stops the engine. A key file or a state folder that others can read or write is loaded with one warning. The builders of 3.3 refuse an ID that is not a lower-case UUID of 36 ASCII bytes: where 3.2 or 4.3 asks for a check "in every case" for an ID that is not valid, the check signs or verifies a fixed dummy input.

**Decided after the check of A702 (the lead, 14 Nov).** A stored key that is there but cannot be used (a stored form that the code does not know, a cut or damaged value, a Secure Enclave blob that the Secure Enclave refuses) answers as no key: `DeviceKeysError.noKey`, so the owner gets the row with "Pair again" and never a row that only says "Try again". A status of the Keychain itself (a locked phone, a missing entitlement) stays a `KeychainError` with that status: a lock is never "no key". `promoteKey(from:to:expecting:)` moves the key of `from` only when its public key equals `expecting`; else it changes nothing and throws `noKey(account: from)`. `promoteKey` with the same account twice changes nothing when the key is there. The fall back to a software key is logged at `notice`. Every Keychain query carries `kSecUseDataProtectionKeychain`. Known and accepted: CryptoKit traps on some damaged Secure Enclave blobs (not a throw); only damage to the stored item on the phone gets there, a peer cannot write it.

## 4. Pairing by approval

The owner chooses "Add a phone" on a Mac. The Mac shows a one-time code. The phone proves that it has the code; the host proves that it has it too; the owner clicks "Allow" on the Mac.

### 4.1 Before the first frame

The checks of CONTRACTS.md 11.1 stay first and unchanged: checks 1b to 5 (the path, the peer in the tailnet, no `Origin`, the `Host` header, the same Tailscale user with no tag) refuse before a frame, with HTTP 404 for 1b and HTTP 403 for 2 to 5. So only a device of the owner's own tailnet and user can ask.

### 4.2 The offer

`begin_pairing {}`, from an approver (4.5); else `FAILED_PRECONDITION` "Add a phone from a Mac." (on a connection of version 1, `INVALID_ARGUMENT` of 2.4 comes first). With no listen address (3.1): `FAILED_PRECONDITION` "<host name> does not listen on the tailnet, so a phone cannot reach it.". Else the host:

1. Makes the offer: `offer_id` (`new_id()`); the code; `expires_ms` = now + `PAIR_OFFER_TTL`; a count of failed tries, 0, and an empty table of failed tries for each peer address; `created_by` = `Caller.device_id` (for the tool on the local socket, `CLI_DEVICE_ID`); the pair key (3.3). The code: 8 bytes from the system's generator as a big-endian `u64`, its low 60 bits written as `PAIR_CODE_CHARS` digits of base 32, most significant first, with the Crockford alphabet `0123456789ABCDEFGHJKMNPQRSTVWXYZ`.
2. Ends the offer that lived before, if any, as `REPLACED` (4.4).
3. Publishes `pair_offer_upserted` with the new offer and no asker, and answers `pairing_offer { offer_id, code, link, expires_ms }`. The link (5.1): `host` the first IPv4 address of the listen addresses, else the first address; `port` the port of that listener; `name` the host name cut to `DEVICE_NAME_MAX` characters; `code` the code.
4. Logs one `info` line "pairing offer made" with the offer ID and `created_by`. The code, the pair key and the link are never logged, by the host or by any client.

`end_pairing { offer_id }`, from an approver: when that offer lives, it ends as `CANCELED` (4.4). The answer is `done` in every case.

**Shown as.** The Mac shows the code in three groups of four with a dash: `K7QD-M2XR-9FTP`. **The reading rule**, on the phone and in `make_vectors.py`: upper case; remove every `-` and space; `O` becomes `0`, `I` and `L` become `1`; the result must be `PAIR_CODE_CHARS` characters of the alphabet, else it is not a code (the field of 5.2 says so).

### 4.3 The request

```
C → H  pair_request  { protocol 2, protocol_min 2, build, device_id, name, kind, public_key, client_nonce, proof }
H → C  pair_pending  { host_id, host_name, host_key, host_nonce, addresses, host_time_ms, expires_ms, proof, protocol 2 }
C ⇄ H  ping / pong, every PING_INTERVAL, while the phone waits
H → C  pair_result   { outcome, signature }, then the host closes
C → H  pair_cancel   { proof }      in place of waiting
```

The phone makes `device_id` (a lower-case UUID v4: Swift `UUID().uuidString.lowercased()`), its record ID and its key for this host, and `client_nonce`, and writes them to `pairing.json` (9.2) before it sends `pair_request`. A key whose account no record and no `pairing.json` names is left behind by a crash at this step; it is never used (accepted). `name` is the name of 5.2 step 1, `kind` `PHONE`.

The host, for a first frame `pair_request`, in this order. "The claim" of a request is its `device_id`, `public_key`, `client_nonce` and `proof`, all four byte for byte.

1. The version (2.2). Below 2: `reject` `UPDATE_REQUIRED`.
2. On the local socket: `reject` `PAIR_REFUSED` ("Pair on the tailnet.").
3. The fields: `device_id` passes `is_valid_id`; `name` 1 to `DEVICE_NAME_MAX` characters with none of the scalars that the name rule forbids (section 1, "Name rule"); `kind` `PHONE` or `MAC`; `public_key` a valid key (3.1); `client_nonce` `AUTH_NONCE_BYTES`; `proof` `PAIR_PROOF_BYTES`. Else `reject` `PAIR_REFUSED` with a `message` that names the field, for the log of the phone (2.5): "The name can't hold U+200B." (the first scalar that breaks the rule, as `U+` and 4 to 6 upper-case hex digits), "The name is empty.", "The name is longer than <DEVICE_NAME_MAX> characters.", "The device ID is not a lower-case UUID v4.", "The kind is not known.", "The public key is not a P-256 key.", "The nonce is not <AUTH_NONCE_BYTES> bytes.", "The proof is not <PAIR_PROOF_BYTES> bytes.". Not a try.
4. A kept outcome (4.4) has this claim: the host sends its `pair_pending` again (every field as the first time, `host_time_ms` of now), then its `pair_result`, signed, and closes.
5. The live offer has an asker with this claim: the host sends its `pair_pending` again, as in step 4, and this connection takes the place of the older connection of the asker, which is closed with no message. Then the table of 4.4.
6. `devices.json` holds `device_id`, as any kind of device: `reject` `PAIR_REFUSED` ("This device ID is paired already."). Not a try.
7. No live offer: the host computes the request proof with a fixed dummy key, so that the time is that of step 8, and answers `reject` `PAIR_REFUSED` ("Pairing refused."). Not a try. The live offer has an asker (with another claim: step 5 took the same one): the host checks the proof with the pair key of the offer (the same cost). It does not verify: the same reject, not a try. It verifies, so a second device knows the code: the offer ends as `CONTESTED` (4.4), one `warn` line "pairing offer contested" names the offer and the address of this request, and this request gets the same reject.
8. The proof does not verify with the pair key of the live offer: the host answers the same `reject` `PAIR_REFUSED` ("Pairing refused."). When the address of the peer has fewer than `PAIR_TRIES_PER_PEER_MAX` failed tries on this offer, the try counts: the count of that address and the count of the offer grow by 1. Else it does not count, and the first such try of an address on an offer writes one `info` line "pairing tries of this address no longer count", which names the offer and the address; later ones write nothing. When the count of the offer reaches `PAIR_TRIES_MAX`, the offer ends as `TRIES_USED` (4.4), and one `warn` line "pairing offer ended after failed tries" names the offer and the address of this last try.
9. The proof verifies: the offer now has an asker, this claim, with `name`, `kind`, `machine` (the first label of `Node.Name` of `tailscale whois` for the address of the peer, from `PeerIdentity::machine_name`, which E715 keeps in the cache of `TailscaleIdentity` beside the answer of check 5; empty when not known), `asked_ms` now, and `connected` true. The host makes `host_nonce`, publishes `pair_offer_upserted` with the asker, and sends `pair_pending`: `host_name` cut to `DEVICE_NAME_MAX` characters; `addresses` as 3.1; `expires_ms` that of the offer; `proof` the pending proof. Then the table of 4.4.

Steps 7 and 8 give the same frame, so a device that does not know the code cannot tell "no offer" from "wrong code". A failed try never touches an offer that has an asker. One device alone cannot end an offer by wrong tries (a node has two tailnet addresses, and twice `PAIR_TRIES_PER_PEER_MAX` is below `PAIR_TRIES_MAX`), and a stale phone that redials with an old claim counts at most `PAIR_TRIES_PER_PEER_MAX` times. A device that knows the code and asks second ends the offer: the host cannot tell which of the two is the owner's phone, so neither is allowed.

### 4.4 The host while the asker waits

The connection of the asker is in the state "waiting". Every row, for the offer and for that connection:

| What comes | What the host does |
|---|---|
| `ping` | `pong` |
| `pair_cancel` whose cancel proof verifies | The offer ends as `CANCELED` |
| `pair_cancel` whose proof does not verify, or any other frame | `goodbye` `BAD_FRAME`, close. The offer and its asker stay as they were |
| No frame for `PING_TIMEOUT` | Close. The offer and its asker stay |
| The connection ends, by any cause but a redial that takes its place | `connected` becomes false, published with `pair_offer_upserted`. The offer stays |
| A redial with the claim of the asker (4.3 step 5) | The older connection is closed with no message; `connected` is true, published when it changes |
| A second request whose proof verifies (4.3 step 7) | The offer ends as `CONTESTED` |
| `answer_pair` `ALLOW` (4.5) | Under the lock of the pairing book, for the whole step: the device is stored, then the offer ends as `ALLOWED`. When the write of `devices.json` fails: `INTERNAL` with the cause, and the offer and its asker stay |
| `answer_pair` `ALLOW` while `connected` is false | Refused with `FAILED_PRECONDITION` (4.5). The offer and its asker stay |
| `answer_pair` `DENY` | The offer ends as `DENIED` |
| `end_pairing`, or a new `begin_pairing` | The offer ends as `CANCELED` (`end_pairing`) or `REPLACED` (a new offer) |
| `expires_ms` passes | The offer ends as `EXPIRED` |
| The engine stops | The connection closes. The offer is lost (12.3): the phone finishes as 4.6 says |

**When an offer ends**, with an outcome: (1) when it has an asker, the host sends `pair_result` to the connection of the asker, if one is open, with that outcome (`CANCELED` in place of `REPLACED` and `CONTESTED`, since the phone has no row for them), signed (3.3), and closes it; and it keeps the outcome: the claim, the frame `pair_pending` that it sent, and the outcome sent, for `PAIR_OFFER_TTL` after the end; (2) it publishes `pair_offer_ended { offer_id, outcome }`, with `REPLACED`, `TRIES_USED` and `CONTESTED` as they are; (3) it forgets the pair key. An offer with no asker ends the same way, with no `pair_result` and no kept outcome.

### 4.5 Who sees the offer, who answers

Every subscription of the `host` stream on a connection of version 2 gets the offer: `HostSnapshot.pair_offer` (unset when none lives), then `pair_offer_upserted` (a new offer, an asker, a change of `connected`) and `pair_offer_ended`. The pairing book publishes them through `Registry::publish` with the `&Registry` that it is given, so they get the `seq` of the `host` stream. They hold no code. In BastionKit, `HostState.pairOffer: BNPairOfferInfo?` and `HostState.lastPairEnd: BNPairOfferEnded?` hold them, folded by `HostStore` (S1). A keyed device ignores them.

Only an **approver** answers: a token device on a connection of version 2, or the local socket. A keyed device gets `FAILED_PRECONDITION` "Add a phone from a Mac." for `begin_pairing`, and "Answer pairing requests on your Mac." for `end_pairing` and `answer_pair`. Reason: a stolen or changed phone must not approve a second device that outlives `token revoke` of the phone.

`answer_pair { offer_id, device_id, decision }`: the live offer must have that `offer_id` and an asker with that `device_id`; else `NOT_FOUND` "No phone asks on this code now." (also for a second answer: the first one counts). A decision that is not `ALLOW` or `DENY`: `INVALID_ARGUMENT`. `ALLOW` while the asker's `connected` is false: `FAILED_PRECONDITION` "<name> is not connected now. Open Bastion on <name> to allow it." `DENY` works in every case. The tool prints that message with status 1. The result is `done`, not stored for a repeated `command_id`.

- `ALLOW`: under the lock of the pairing book, held for the whole step (the write runs in `spawn_blocking`, and the lock is a `std::sync::Mutex` that the blocking closure takes, so no other call of the book runs in between): the host checks again that the offer and its asker are the ones named and that the asker is connected, writes the device to `devices.json` (12.1: ID, name, kind, public key, `paired_ms`, `approved_by` = `Caller.device_id` (`CLI_DEVICE_ID` for the tool)), and ends the offer as `ALLOWED`. While the step runs, no other end of the offer can happen: expiry, `pair_cancel`, a contest, `end_pairing`, `begin_pairing` and `DENY` each take the same lock, and each finds the offer ended. A write that fails answers `INTERNAL` with its cause, logged, and the offer stays as it was. A crash between the write and the end leaves a stored device and no offer: the phone finishes with a keyed `hello` (4.6). Test `e716_allow_is_atomic`: an expiry and a `pair_cancel` sent while the write of `devices.json` is held up end with `ALLOWED` and a stored device, or with no stored device; never a stored device and another outcome. Test `e716_allow_needs_connected_asker`: `ALLOW` with `connected` false is refused and the offer stays; `DENY` then works.
- `DENY`: the offer ends as `DENIED`.
- The engine log gets one `info` line: "pairing allowed" or "pairing denied", the name, the device ID and the approver; "pairing canceled by the device" for a cancel. No key, no code.

**The Mac app** (cards A706 and A713). "Add a phone" (5.1) sends `begin_pairing` and opens one sheet over the window. The sheet follows the offer of its `offer_id`, and only the Mac whose device ID is the `created_by` of the offer shows it. When that Mac connects (a start of the app, a reconnect) and the snapshot holds a live offer whose `created_by` is its device ID, it opens the sheet for it. `<host>` is the host name, `<device>` is "iPhone" for the kind `PHONE` and "Mac" for `MAC`.

| The offer | The sheet shows | Buttons |
|---|---|---|
| `begin_pairing` is sent and its answer has not come | "Getting a code from <host>…" (never an old end, never a code of another offer) | "Cancel" |
| Lives, no asker | Title "Add a phone to <host>". The QR code of the link (CoreImage `CIQRCodeGenerator`, correction level `M`). Under it: "On the iPhone, open the Camera and point it at this code." and "Or type on the phone:", then two rows that name the two fields of the phone: "Host" with `<address>` (the `host` of the link, with `:<port>` when the port is not `PORT_STABLE`) and "Code" with the code in three groups (`K7QD-M2XR-9FTP`), both monospaced, each on one line that never breaks (the lead, after the first picture of A706: the code broke in its middle inside the sentence). Smaller: "This code works once, for <m> more minutes." ("for 1 more minute." when one is left), from `expires_ms` and the clock of the Mac (its offset from `welcome.host_time_ms`), updated each minute | "Cancel": `end_pairing`, the sheet closes |
| Has an asker | Title "<name> (<device>) asks to connect to <host>, from the Tailscale device <machine>." (with no machine: "<name> (<device>) asks to connect to <host>."). Smaller: "Allow only if this is your phone and you just typed or scanned the code." When `connected` is false, under it: "<name> is not connected now. Open Bastion on <name> to allow it." | "Deny" and "Allow". Neither is the default button, and Return does nothing. "Deny" is on at once; "Allow" turns on `DEVICE_CARD_ARM` after the asker first shows in this sheet (CONTRACTS-4.md 14.4 rule 8, for the same reason), and is off while `connected` is false |
| Ended `ALLOWED` | "<name> can now use <host>." | "Done" |
| Ended `DENIED` | The sheet closes | None |
| Ended `EXPIRED` | "This code ran out." | "Show a new code": `begin_pairing` again, in the same sheet |
| Ended `TRIES_USED` | "Someone tried wrong codes, so this code no longer works." | "Show a new code" |
| Ended `CONTESTED` | "Two devices used this code, so it no longer works. Show a new code where nobody else can see it." | "Show a new code" |
| Ended `CANCELED` | With an asker: "<name> canceled." Without: the sheet closes | "Show a new code" |
| Ended `REPLACED`, or the offer is missing from a new snapshot of the `host` stream (the engine restarted) | "This code no longer works." | "Show a new code" |

The sheet shows an asker, an end and "Allow" only for the offer whose `offer_id` its own `begin_pairing` answered. The wait before "Allow" turns on is for one asker of one offer, starts again when the asker goes from not connected to connected, and is measured on a clock that does not jump. No key presses a button of the sheet. The menu item "Add a phone…" is off for a host that is not connected, with the tooltip "Connect to <host> to add a phone." (decided after the review of A706.) `name`, `machine` and `<host>` are shown as text with the escapes of CONTRACTS-4.md 14.4 rule 7. The code and the link stay in the memory of the sheet only: never in a log, a file, the pasteboard or a notification.

**The tool** (card E706), on the local socket, for a host with no Mac app in front of it and for tests. Not needed in the normal path:

```
bastion pair new                 prints the link, then "Code: K7QD-M2XR-9FTP (works once, for <m> minutes)"
bastion pair list                "No pairing offer." | "Offer <offer id>: no phone asks yet, <m> min left" |
                                 "Offer <offer id>: <name> (<kind>, <machine>) asks, device <device id>, connected|not connected"
bastion pair allow <device id>   the device ID of the asker, or its first 8 characters
bastion pair deny <device id>
bastion pair end                 end_pairing of the live offer
```

`allow` and `deny` read the offer from the snapshot. No asker, or another device ID: "bastion: no phone with this device ID asks now", status 1, with no command sent.

### 4.6 The phone, state by state

`PairingSession` (card A703) runs one request. Its states: `dialing` (the first dial; nothing of the host is stored), `waiting` (a proven `pair_pending` is stored and a socket is open), `redialing` (stored, no socket), `finishing` (a keyed `hello`, 3.2, with the stored host key and `host_id` and the key of the request), `canceling`, and the ends: paired (4.7) or a row of 5.3.

**Two times**, on the clock of the phone, in `pairing.json`. `ends_at`: written once, at the receipt of the first `pair_pending` that passes its checks: the time of receipt plus `min(expires_ms − host_time_ms, PAIR_OFFER_TTL)`, and plus 0 when `expires_ms` is not above `host_time_ms`. It never changes after, also across an end of the app by iOS (decision D39). Before a `pair_pending` arrived, `ends_at` is the time when `pairing.json` was written plus `PAIR_OFFER_TTL`. **The last round**: when `ends_at` passes, the phone makes one more dial (and, when its answer leads there, one `finishing`); the host keeps outcomes `PAIR_OFFER_TTL` after the end of an offer, so this dial learns the outcome.

**The checks of a `pair_pending`**, in this order: `host_id` passes `is_valid_id`; `host_name` is 1 to `DEVICE_NAME_MAX` characters (so at most 160 UTF-8 bytes, and `N(host_name)` can be built); `host_key` is a valid key; `host_nonce` is `AUTH_NONCE_BYTES`; `addresses` holds 1 to `PAIR_ADDRESSES_MAX` entries of 4 or 16 bytes; the pending proof verifies with the pair key of the request; the dialed address is one of `addresses`. On a redial, also: `host_id`, `host_name`, `host_key`, `host_nonce`, `addresses`, `expires_ms` and `proof` equal the stored ones byte for byte (`host_time_ms` may differ).

| State | What comes | What the phone does |
|---|---|---|
| `dialing` | No tailnet address on the phone (5.2 step 0) | Row 2. "Try again" dials with the same request |
| `dialing` | HTTP 403 at the upgrade | Row 3. "Try again" dials with the same request |
| `dialing` | The dial fails, the socket closes, or no answer within `HANDSHAKE_TIMEOUT` of the start of the dial | Row 1. "Try again" dials with the same request |
| `dialing` | `pair_pending` that passes its checks | Stores it and `ends_at`, then `waiting` |
| `dialing` | `pair_pending` that fails a check | Closes, sends nothing more. Row 7 |
| `dialing` | `reject` `PAIR_REFUSED` | Row 6. (No `pair_pending` is stored in `dialing`, so the phone cannot finish with a keyed `hello`. When the host had stored the device, which needs a `pair_pending` that never arrived, the owner's "Allow", and more than `PAIR_OFFER_TTL` after it, `token list` shows a device that nobody uses, 3.4) |
| `dialing` | `reject` `UPDATE_REQUIRED` | Row 4 or row 5, as 2.2 says |
| `dialing` | `goodbye` `BAD_FRAME` | Row 4 (a host of protocol 1, 2.1 rule 3) |
| `dialing` | `goodbye` with another code | Closes. Row 1 (keeps) |
| `dialing` | Any other frame | Closes. Row 7 |
| `dialing` | The owner presses "Cancel" | `canceling` |
| `waiting` | `pong` | Nothing. A ping goes every `PING_INTERVAL`; no `pong` within `PING_TIMEOUT`: closes, `redialing` |
| `waiting` | `pair_result` whose signature verifies, `ALLOWED` | Paired (4.7) |
| `waiting` | The same, `DENIED` | Forgets the request (below). Row 8 |
| `waiting` | The same, `EXPIRED` | Forgets the request. Row 9 |
| `waiting` | The same, any other value (`CANCELED`, `UNSPECIFIED`, `TRIES_USED`, `REPLACED`, `CONTESTED`, or a value it does not know) | Forgets the request. Row 10 |
| `waiting` | `pair_result` whose signature does not verify; any other frame; the socket closes | Closes, `redialing`. Nothing stored changes |
| `waiting` | `ends_at` passes | Closes; the last round |
| `waiting` | The owner presses "Cancel" | Sends `pair_cancel`, `canceling` |
| `redialing` | — | Dials with the waits of CONTRACTS.md 4.4, and sends the identical `pair_request`. The screen of 5.2 step 6 stays, with "Reconnecting to <name>…" under it. In the last round: one dial only |
| `redialing` | `pair_pending` that passes every check of a redial | `waiting` |
| `redialing` | `pair_pending` that fails one; `goodbye`; any other frame; the dial fails, or no answer within `HANDSHAKE_TIMEOUT` of the start of the dial | Closes, and dials again after the next wait. In the last round: row 12 |
| `redialing` | `ends_at` passes | The next dial is the last round. A dial that is open at that moment counts as the last round |
| `redialing` | Any `reject` (it is not signed: no proof) | `finishing` |
| `redialing` | The owner presses "Cancel" | `canceling` |
| `finishing` | — | The screen of 5.2 step 6, with "Reconnecting to <name>…" under it |
| `finishing` | `welcome` after every check of 3.2 | Paired (4.7): the host stored the device before it lost the offer (4.5) |
| `finishing` | `reject` `UNKNOWN_DEVICE` or `REVOKED` whose signature verifies | Forgets the request. Row 11 |
| `finishing` | Any other end (a check of 3.2 fails, no answer, a reject that is not signed) | `redialing` after the next wait. In the last round: row 12 |
| `finishing` | The owner presses "Cancel" | Closes, forgets the request. The first screen. (The host may hold the device: `token list` shows it, 3.4) |
| `canceling` | Entered from `dialing` or `redialing` | Closes any socket, and makes one dial with the identical `pair_request` |
| `canceling` | `pair_pending` that passes the checks (of a redial, when one is stored) | Sends `pair_cancel` once, and keeps this `pair_pending` (and writes it, with `ends_at`, to `pairing.json` when none was stored) for the checks of the rows below and for 4.7 |
| `canceling` | `pair_result` whose signature verifies, `ALLOWED` | Paired (4.7): the owner allowed before the cancel arrived |
| `canceling` | `pong` | Nothing |
| `canceling` | A `reject`; the dial fails; the socket closes; `HANDSHAKE_TIMEOUT` passes since `canceling` began; and a `pair_pending` was proven for this request (stored, or in this dial) | One keyed `hello` as in `finishing`: `welcome` pairs (4.7); anything else forgets the request. The first screen |
| `canceling` | `pair_result` of another outcome or that does not verify; a `pair_pending` that fails a check; a `goodbye`; any other frame; or one of the ends of the row above with no proven `pair_pending` | Closes, forgets the request. The first screen |
| row 1, 2, 3, 12 or 13 shows | The owner presses "Cancel" | `canceling` |

Every wait has an end: `HANDSHAKE_TIMEOUT` in `dialing` and `canceling`, `PING_TIMEOUT` and `ends_at` in `waiting`, `HANDSHAKE_TIMEOUT` for each dial in `redialing` and `finishing`, and, after `ends_at`, one last round. Row 12 keeps `pairing.json`: its "Try again" runs one more last round. `PAIR_OFFER_TTL` after `ends_at`, the host keeps nothing of the request; a "Try again" then ends in `finishing`: paired when the host stored the device, else row 11.

**Forgets the request**: removes `pairing.json` and the key of the request (the account of the record ID for a first pairing, `<record id>.new` for "Pair again"). Nothing else that is stored changes. No row of a failure changes a host record or its key (decision D57).

**A start of the app** with a `pairing.json`: `PhoneModel` (A707) gives it to a `PairingSession` before it connects any record (10). With no stored `pair_pending`, the session starts in `dialing` with the same request; with one, in `redialing`, or in the last round when `ends_at` has passed; with the flag `canceling` of 9.2, in `canceling`. The screen is that of 5.2 step 6. The record of a "Pair again" is not connected while its `pairing.json` lives.

### 4.7 Paired

On `ALLOWED` (or a `welcome` in `finishing`), in this order:

1. The phone writes its host record (9.2): the record ID that it made for the request; the name `host_name`; the short name and color of ARCHITECTURE.md section 20 (the first word of the name, at most 8 characters; the color is `colorFor(records)`, a closure `@Sendable ([HostRecord]) -> String` that gives "#rrggbb" for the records that exist: `PairingSession.init` takes it (A703) and hands it to the record write of `PairingFile` (A723); `PhoneModel.init` takes it too (A707) and gives it to each `PairingSession`; `PhoneRoot` (A708) passes `PhoneTheme.nextFreeColor`, the first color of `PhoneTheme.machineColors` that no record has, else the first; tests on macOS pass their own closure. Reason: BastionKit cannot see `BastionPhoneUI`); the endpoint: the dialed address and port; its device ID; `firstHostID` = `host_id`; `hostKey` = the stored `host_key`. For "Pair again" it keeps the record ID, name, short name and color, and replaces the device ID, `hostKey`, `firstHostID` and endpoint. It saves the records.
2. For "Pair again": `promoteKey(from: "<id>.new", to: "<id>", expecting: <the public key of the request>)`.
3. It removes `pairing.json`.
4. `PairingSession` returns the record, and the screen of 5.2 (card A709) calls `PhoneModel.add(_ record: HostRecord)` (A707): it adds or replaces the record and its `Connection`, which connects with a keyed `hello` (3.2), and the workspaces show.

A crash between two steps ends in the same state at the next start: with `pairing.json` still there, the session redials, and the kept outcome `ALLOWED` (or `finishing`) comes again; `promoteKey` of a key that was moved already is a success (3.5) (decision D53).

## 5. The phone finds the host

### 5.1 The pair link

```
bastion://pair?v=1&host=100.64.0.1&port=7433&name=home-mac&code=K7QDM2XR9FTP
```

| Key | Value |
|---|---|
| `v` | `1`, the form of the link. Another number: a link of a newer Bastion (row 17). Anything else: a broken link |
| `host` | A tailnet address as a bare literal, never in brackets (brackets are not allowed in a query, and Foundation encodes them again): the IPv4 address of the host when it has one, else its IPv6 address. The phone reads either form. A loopback address only in a build for the Simulator (`#if targetEnvironment(simulator)`); in any other build it is a broken link |
| `port` | 1 to 65535, decimal |
| `name` | The host name for people, UTF-8, percent-encoded, 1 to `DEVICE_NAME_MAX` characters that pass the rule of 4.3 step 3 (none of the scalars that the name rule forbids (section 1, "Name rule")); else a broken link. Reason: the confirm screen shows it before anything is proven |
| `code` | The code: after the reading rule of 4.2, `PAIR_CODE_CHARS` characters of the alphabet |

Each key once; an unknown key is ignored; a missing or bad value, or a link over `PAIR_LINK_MAX_BYTES`, is a broken link (row 18). The link holds the code, so it is a secret for the life of the offer: the phone never logs it and never stores it (it stores the pair key in `pairing.json`, 9.2). `PairLink.parse(_ url: URL, allowLoopback: Bool = PairLink.loopbackAllowed) -> PairLinkResult` in `BastionKit/Hosts/PairLink.swift` (card A720), with `enum PairLinkResult { case link(PairLink), newer, broken }`; `PairLink.url` writes it; `PairLink.readCode(_ text: String) -> String?` is the reading rule of 4.2; `loopbackAllowed` is true only in a build for the Simulator, and tests on macOS pass `true`.

**"Add a phone"** in the Mac app (card A706, wired by A713): an item of the menu of a host whose connection is ready with version 2. It sends `begin_pairing` and opens the sheet of 4.5. On a connection of version 1 it is off, with the text of 2.4. In the menu of the Local engine it is on, and its sheet holds only "A phone connects to a host that stays on, like your home Mac. Use Add a phone in the menu of that host." and one button, "Close" (decision D43). A `FAILED_PRECONDITION` answer shows its `message` in the sheet with "Close" (the host is proven: a token connection).

### 5.2 The first screen

With no host record, the phone opens on "Add this phone to your Mac". Each path sends the same frames (4.3).

0. **Tailscale on this phone.** Before it dials a tailnet address (here and in 3.2), the phone checks with `getifaddrs` that an interface whose name starts with `utun` holds a tailnet address (`TailnetCheck.hasTailnetAddress()`, `BastionKit/Transport/TailnetCheck.swift`, card A720). An address of `100.64.0.0/10` on another interface does not count: many mobile carriers give the cellular interface such an address (RFC 6598). None: row 2 at once, with no dial. A loopback address is dialed only by a build for the Simulator, with no such check.
1. **The name.** A field "Name of this phone", filled with `UIDevice.current.name`. (Since iOS 16 that name is often only "iPhone"; the owner types "Marc's iPhone".) The phone checks it with the rule of 4.3 step 3 as the owner types, and shows the same text under the field ("The name can't hold U+200B."); "Pair" stays off until it passes.
2. **The scanner.** The button "Scan the code on your Mac" (the camera, `AVCaptureMetadataOutput` for QR codes). A link that the app's own scanner reads opens the screen of step 4, as a link from outside does: a QR code in front of the camera may be a message, a web page or a print that someone else made. Camera permission denied: row 14. No camera (the Simulator): row 16.
3. **Typed.** Under it: "Or type what your Mac shows", two fields, "Address" (placeholder `home-mac`) and "Code" (placeholder `XXXX-XXXX-XXXX`, upper case, no autocorrection), and "Pair". The address is `<name>` or `<name>:<port>`; no port is `PORT_STABLE`. An IP address that `isPlainAllowed` accepts is dialed as it is, written in its canonical form in the URL (RFC 5952 for IPv6: lower case, `::` for the longest run of zeros), because the host compares the `Host` header with its own text of the address (`ws.rs`). A name, short (`home-mac`) or full (`home-mac.tailnet-name.ts.net`, `localhost`), is resolved by the phone with the system resolver, off the main actor (MagicDNS answers on a phone with Tailscale on), and the first answer that is a tailnet address is dialed as an IP literal (a loopback address, in a build for the Simulator only). So the phone always dials an IP literal, and the dialed address is the IP of its URL. The phone trusts its resolver here (section 13, D73). The phone resolves the name before it makes the request. Resolution ends within `HANDSHAKE_TIMEOUT`. With no answer that is a tailnet address (or loopback in a build for the Simulator), the phone shows row 1 with no request made and nothing written: its "Try again" resolves again, and its "Cancel" goes back to the typed fields. With an address, step 5 makes the request, writes `pairing.json` with that address, and dials. Under the code field, while its text fails the reading rule: "Type the code exactly as your Mac shows it." and "Pair" stays off. Under the address field, while its text is not a name or an address that the phone can dial: "Type the address exactly as your Mac shows it.", and "Pair" stays off (card A709). A typed IPv6 address with no brackets has no port (`PORT_STABLE`); with a port it is written `[<address>]:<port>`.
4. **A link, from outside the app** (the iPhone Camera, a message, `xcrun simctl openurl booted '<link>'`; card A708 holds `onOpenURL`) **or from the app's own scanner**, never starts a request by itself. It opens the screen "Pair with <name> at <address>? Continue only if your Mac shows the code K7QD-M2XR-9FTP right now." (`<name>` and `<address>` from the link, the code in three groups), the name field of step 1, and "Pair", with "Cancel" under it.
5. **The request.** The phone makes the request (4.3), writes `pairing.json`, and dials: state `dialing` of 4.6. It shows "Connecting to <name>…" and "Cancel".
6. **Waiting for Allow**: "Click Allow on your Mac." and, smaller, "Your Mac shows <phone name> in the window where you chose Add a phone.", the time left until `ends_at` in whole minutes ("<m> minutes left.", "1 minute left.", "Less than a minute left."), and "Cancel". In "Pair again", when the proven `host_id` is not the `firstHostID` of the record, the screen first asks "This is not the <record name> that this phone was paired with. Pair with <name> in its place?", with "Pair" (goes on) and "Cancel" (as "Cancel" in 4.6). A host that was set up again has a new `host_id`.

"Cancel" on the screen of step 4 goes back to the first screen (no request exists yet). "Cancel" on the screens of steps 5 and 6 moves the request to `canceling` (4.6), which tells the host when it can, then forgets the request and shows the first screen. While the request is in `canceling`, the screen shows "Canceling…" and no button (card A709).

The texts of 5.2 are values of `PairingTexts` too, under the rules of 5.3.

**"Pair again"** (rows 11, 20 to 23) opens this same first screen with the title "Pair again with <record name>", the address field filled with the endpoint of the record, and the code field empty. It needs a new code from the Mac. The new key goes under `<record id>.new` (3.1). The record and its key stay as they are until `ALLOWED` (4.7). Because a record exists, this first screen has "Cancel", which goes back to the row that it came from: "Pair again" is never a dead end (card A709). While its request lives, the connection of that record is stopped; it starts again at once when the request ends without a pairing (card A707).

### 5.3 What the phone says, and the next step

`<name>` is as 2.5 says. `<address>` is the address that the owner typed or the `host` of the link. `<phone name>` is the name of 5.2 step 1. Each row shows one text and one button (row 20 has two, by the lead's decision). A row that keeps (1, 2, 3, 12 and 13, while pairing) also shows "Cancel" under its button. "Cancel" moves the request to `canceling` (4.6), which tells the host when it can, then forgets the request and shows the first screen with the address of the request filled in and the code empty. Rows that forget have no "Cancel": the request is gone already. (Row 1 of a name that did not resolve has no request yet: its "Cancel" goes back to the typed fields, 5.2 step 3.) These rules hold for the texts of 5.2 too. No text holds a command line, the name of a script, a number of section 14 written out (a text may show a limit through its constant, as the text of the name rule does), or the words "key", "proof" or "host" alone. The texts are values of `PairingTexts` (`BastionPhoneUI/Pairing/PairingTexts.swift`, card A709), one for each row; the rows are values of `PairingRow` and `HostRow` (in `PairingSession.swift`, A703, and `KeyedHandshake.swift`, A704), with no text. "Keeps" means that `pairing.json` stays, and the button dials with the same request; "forgets" that the request is forgotten (4.6) before the row shows.

| # | When | Text | Button |
|---|---|---|---|
| 1 | Pairing: the name does not resolve before the request (5.2 step 3), or, in `dialing`, the dial fails, no answer in time, or a `goodbye` other than `BAD_FRAME`. Keeps | "Can't reach <name>. Check that <name> is awake, and that Tailscale is on, on this phone and on <name>." | "Try again" |
| 2 | Pairing or a paired host: no interface of the phone holds a tailnet address (5.2 step 0). Keeps | "Bastion reaches your Mac through Tailscale. Install or open the Tailscale app, turn it on, then try again." | "Try again" |
| 3 | Pairing or a paired host: HTTP 403 at the upgrade (`TransportError.httpStatus(403)`). Keeps. For a paired host, the connection keeps dialing with the waits of CONTRACTS.md 4.4 while the row shows | "<name> did not let this phone in. Sign in to Tailscale on this phone with the same account as <name>, then try again." | "Try again" |
| 4 | Pairing: a first answer `goodbye` `BAD_FRAME`, or `UPDATE_REQUIRED` that says the host is too old. Forgets | "<name> runs an older Bastion that cannot add a phone. Check the address, or update Bastion on <name>." | "Try again": the first screen, with the fields as they were |
| 5 | Pairing or a paired host: `UPDATE_REQUIRED` that says this app is too old. Pairing forgets | "Update Bastion on this phone." | "Try again" |
| 6 | Pairing, `dialing`: `reject` `PAIR_REFUSED`. Forgets | "<name> did not take this code. A code works once, and only for a few minutes: choose Add a phone on your Mac again and use the new code." | "Enter the code again": the typed fields, the address kept, the code empty |
| 7 | Pairing, `dialing`: a `pair_pending` that fails a check, or another frame. Forgets | "The machine at <address> is not the Mac that shows this code. Bastion did not pair." | "Start over" |
| 8 | Pairing: `DENIED`. Forgets | "The request was denied on your Mac." | "Start over" |
| 9 | Pairing: `EXPIRED`. Forgets | "This request ran out before it was allowed on your Mac." | "Start over" |
| 10 | Pairing: `CANCELED`, or an outcome that the phone does not know. Forgets | "Pairing was stopped on your Mac." | "Start over" |
| 11 | Pairing, `finishing`: a signed `UNKNOWN_DEVICE` or `REVOKED`. Forgets | "This code no longer works. Choose Add a phone on your Mac again." | "Start over" |
| 12 | Pairing: the last round ended with no answer (4.6). Keeps | "Can't reach <name> to finish pairing. Check that <name> is awake and that Tailscale is on." | "Try again" |
| 13 | Pairing or a paired host: `DeviceKeys` throws, except `noKey`. Pairing keeps | "Bastion could not use the secure storage of this phone. Unlock the phone, then try again. If this keeps happening, restart the phone." The Keychain status goes to the log | "Try again" |
| 14 | Pairing: the camera permission is denied | "Bastion cannot use the camera. Turn on Camera for Bastion in Settings, or type what your Mac shows below." | "Open Settings" |
| 15 | A paired host: a signed reject with a code that the phone does not know | "<name> refused this phone for a reason that this Bastion does not know. Update Bastion on this phone." | "Try again" |
| 16 | Pairing: the device has no camera | "This device has no camera. Type what your Mac shows below." | "Type the code": the cursor in the address field |
| 17 | A link with another `v` (5.1) | "This link comes from a newer Bastion. Update Bastion on this phone." | "Type the code" |
| 18 | A broken link (5.1) | "This is not a Bastion pairing link." | "Type the code" |
| 19 | A paired host cannot be reached; the screens stay readable under the bar | "Can't reach <name>. Check that <name> is awake and on Tailscale." | "Try again" |
| 20 | A paired host fails a check of 3.2 device rule 2 or 4 (state `unverified`); the phone goes on trying | "Bastion can't verify <name>, so it did not connect. If you set up <name> again, pair again. If you did not, do not pair again: something else answers at this address." | "Try again" and "Pair again" |
| 21 | A paired host: a signed `UNKNOWN_DEVICE` | "<name> does not know this phone any more." | "Pair again" |
| 22 | A paired host: a signed `REVOKED` | "<name> removed this phone." | "Pair again" |
| 23 | A paired host: `sign` throws `DeviceKeysError.noKey` (state `keyMissing`) | "This phone lost what it needs to connect to <name>." | "Pair again" |
| 24 | A paired host: `UPDATE_REQUIRED` that says the host is too old | "Update Bastion on <name>." | "Try again" |
| 25 | The notification permission is denied | A bar under the head of the workspaces: "Notifications are off for Bastion. You will not hear when a chat needs you." | "Open Settings" |

"Try again" dials at once (for a paired host: `start()` of its connection). "Start over" opens the first screen with the address of the request filled in and the code empty. "Open Settings" opens the settings of the app (`UIApplication.openSettingsURLString`). "Pair again" is 5.2. Rows 1 to 14, 16 to 18 show on the pairing screens (`BastionPhoneUI/Pairing/`, A709); rows 2, 3, 5, 13, 15 and 19 to 24 on a paired host and row 25 on the workspaces (`PhoneRoot`, A708).

## 6. Recorded frames and the check of the schema

### 6.1 The files

`tests/fixtures/protocol/v1/`, made by card E701 from the code on `main` before S1 changes the handshake, and never changed again:

| File | What |
|---|---|
| `bastion.proto` | `proto/bastion/v1/bastion.proto` of that commit, byte for byte: the frozen schema of version 1 |
| `session.jsonl` | One JSON object per line, one line for each frame, in the order that the recorder saw them: a client frame when it was written, a host frame when it was read. `{"n":1,"conn":1,"dir":"client","at_ms":0,"frame":"<base64>"}`: `n` from 1; `conn` the connection, from 1; `dir` `client` (to the host) or `host`; `at_ms` since the start, for people only; `frame` the whole frame of CONTRACTS.md 2.1 or 2.2, kind byte included, standard base64 with padding |
| `expected-client.json` | What the stores of BastionKit must hold after the host frames (6.3 test 2). E701's recorder writes it from the recording alone, never by running BastionKit: the terminals of the `host` stream (ID, `cols`, `rows`, open or removed), the workspace and the chat with their names and states, the entries of the chat as `[kind, text]` pairs from the `item_completed` events of its `session:` stream in order (`kind` the arm of the item, `text` its text, or the tool name for a tool call), and, for each terminal, one SHA-256 over all its snapshot bytes in order and one over all its log bytes in order, each with its byte count. Volatile values in it are written normalized (6.3). The exact rules (how IDs are numbered, one entry for each `item_id`, the names of states and kinds, what "removed" means) are in `tests/fixtures/protocol/v1/README.md`, which A712 follows |
| `manifest.json` | `{"protocol":1,"commit":"<40 hex>","proto_sha256":"<hex>","session_sha256":"<hex>","expected_sha256":"<hex>","frames":<count>}` |

`e701_frozen` holds the SHA-256 of `bastion.proto`, of `session.jsonl` and of `expected-client.json` as constants in its source, and fails when a file differs. The three hashes, written here because only the lead changes this file: `bastion.proto` `1ac4d92d9d53254c45bc3235fe7381c4c9a7387a49a24641d2be0a1906050156`, `session.jsonl` `7a83cc3a4df85b87b49ff3e04718d661120d83d2f451329c50805d57aa70fa2b`, `expected-client.json` `1d0717fee8c785bdeba860ac8af90d7f9e1394361c29eb5c06a96411bd8c8629` (83 frames, recorded on 14 Nov 2026 from commit `5405ef0`). A card that changes one of them changes a frozen file: the review refuses it. No token is recorded: the `token` of each `hello` is written as 64 zeros, and a replay puts the token of its own device there. Every change of the schema after this freeze follows 2.1 rule 5.

### 6.2 What the session holds

The recorder (`engine/work/tests/e701_record.rs`, with `BASTION_RECORD=<folder>`; with no variable it records into a temp folder and checks only the form: each line parses as 6.1 says, with `n` from 1 in steps of 1, and each `frame` decodes as `ClientMessage`, `HostMessage` or a terminal frame by its `dir`) runs the real engine (`bastion_work::Engine`) with a temp root, on `listen_on_loopback_for_tests` with an owner that is always the owner, `SHELL=/bin/sh`, `HOME` in the temp root, a project of kind `FOLDER`, one workspace, and the stand-in `claude` of `engine/work/tests/support` (its script in `engine/work/tests/support/record_claude.rs`, included by `#[path]` from the test file, not through `support/mod.rs`) with a script for this run. The client is `bastion_net::client::Client` (`Client::over`, `Client::subscribe`, `Client::command`) over a carrier that writes each frame to the session. In this order:

1. Connection 1: `hello` (protocol 1, no resume), `welcome`; `subscribe` `host` and its snapshot.
2. `open_terminal`, its result and `terminal_upserted`; `subscribe` `term:<id>`, the reset and the snapshot frames; input `echo bastion-v1` and a line end; the output with `bastion-v1`; `resize_terminal` to 100 by 30 and its event.
3. `create_chat`; `subscribe` `session:<chat_id>` and its reset; `send_prompt` (`ACCEPTED`); the events of the turn: `turn_started`, transient `item_started` and `item_delta` (streamed text), `approval_requested`; `answer_approval` `ALLOW_ONCE`; `approval_resolved`, the tool call `item_completed`, the text `item_completed`, `turn_completed`, and the `chat_upserted` events of the `host` stream.
4. One `ping` and its `pong`. Then the recorder cuts the carrier.
5. Connection 2, as BastionKit does it: `hello` with no resume, `welcome`; then `subscribe` `host` (and its reset), `subscribe` the terminal with its last position, and `subscribe` the chat with its last `seq`, and the resume answer of each; one more input and its output; `close_terminal`, `done`, `terminal_removed`, and the `stream_error` `NOT_FOUND` that ends the terminal stream.

`e701_session_is_complete` checks that each part of this list is in the frozen `tests/fixtures/protocol/v1/session.jsonl`, never in a live recording (a live run after S1 sends `hello` of protocol 2).

### 6.3 Volatile fields and the four tests

**Volatile**, in the proto3 JSON form of `bastion frames --json`:

- every ID (`host_id`, `terminal_id`, `chat_id`, `workspace_id`, `project_id`, `organization_id`, `turn_id`, `item_id`, `request_id`, `command_id`, `session_id`, `prompt_id`, `device_id`, `native_session_id`), every `folder_token`, and every text that holds an ID (`term:<id>`, `session:<id>`);
- every field whose name ends in `_ms`; `Ping.nonce` and `Pong.nonce`; for the recording of version 2 (E713), every `signature`, `proof`, `host_key`, `public_key`, `host_nonce`, `client_nonce`, `addresses`, `code` and `link`; `build`, `host_name`, `os`, `arch`, `features`; every `epoch`; the `seq` of the `host` stream (the engine can publish another count of events, for example from `upper.refresh()`);
- `AgentEvent.raw_ref.offset` (the journal holds the process ID of the agent, whose length moves every later offset);
- `TerminalInfo.folder` and `title`; the terminal offsets: `Position.at` of a terminal, `ResumeReset` `offset` and `snapshot_bytes`, `ResumeDelta` `from` and `to`, the `offset` of a terminal frame header; the payload of a terminal frame;
- in every text field (tool inputs, approval texts, item texts), the temp root of the run, which is replaced by `<root>`.

The frames of `v2/` (6.5) are not normalized: they hold the values of the list above as they were recorded. Normalized, an ID becomes `<id:N>` (N in the order of its first use in the session, so one ID keeps one name), a time `<ms>`, a number of the list above `<n>`, a build or a name `<text>`.

**The mapping of a replay.** IDs that the client makes (`device_id`, `session_id`, `command_id`) are kept as recorded: E709 issues the token for the recorded `device_id` (`DeviceStore::issue(recorded_id, …)`). Each ID that the host makes is mapped from the recorded value to the live one when a host frame first carries it, and the live one is written into the client frames that follow. Terminal positions in client frames are written from the live offsets that the replay saw.

| Test | Card | What it does | Passes when |
|---|---|---|---|
| Old client to new host: `e709_old_client_to_new_host` | E709 | The engine of today in the setup of 6.2. For each connection it sends the recorded client frames in order, each after the host frames that came before it in the recording arrived, mapped as above, with the token of the device that it issued | `welcome.protocol` is 1; for each handle the list of message kinds (the arm path, for example `hostEvent.chatUpserted`, transient events and terminal frames left out, and a `terminal_upserted` with the state `EXITED` after `close_terminal` left out on both sides: the engine does not promise it, frame 80 of the recording) equals the recorded list; the stored session events equal the recorded ones after normalization; `host_event` numbers grow by 1 from the snapshot; terminal offsets are contiguous and the output holds `bastion-v1` |
| Old host to new client: `a712_old_host_to_new_client` | A712 | A `ReplayTransport` gives BastionKit of today the recorded host frames of each connection. It answers `hello` with the recorded `welcome`. Then it sends each recorded host frame after the client frame that came before it in the recording has its match: the same arm and the same stream after mapping (for connection 2: each resume answer after the `subscribe` of BastionKit for that stream), with the handles and command IDs that the client chose. The test drives BastionKit as the app does, and the transport cuts after connection 1 | The stores and the terminal bytes equal `expected-client.json` |
| New client to old host: `a712_new_client_to_old_host` | A712 | Every frame that BastionKit sends after `welcome` in the run above is written as records (CONTRACTS.md 2.3) to a temp file. `hello` is not: it is sent before the version is known (2.2) | `python3 scripts/proto-compat.py frames --schema tests/fixtures/protocol/v1/bastion.proto --from client <file>` ends with status 0 |
| New host to old client: `e709_new_host_to_old_client` | E709 | Every frame that the engine sends in the first test, to a temp file | The same check with `--from host` ends with status 0 |

At the end of part 7, card E713 makes the same recording for protocol 2 (with "Add a phone", a pairing and a keyed connection in it) and freezes it as `tests/fixtures/protocol/v2/`, for the part that makes protocol 3 (6.5).

### 6.4 The check of the schema in the gate

`buf` is not installed and no tool may be added. `scripts/proto-compat.py` (Python 3, no package, `protoc` as `scripts/gen-golden-frames.py` uses it; shared change S3):

- `breaking --old <proto> --new <proto>`: `protoc --descriptor_set_out` for each file, read with a small decoder of the protobuf wire form inside the script. It fails, and names each break, when the new schema lacks a message, an enum, a field or an enum value of the old one, or changes the number, name, type, type name or label of a field, or the `oneof` of a field (compared by the name of the `oneof`, never by its index: a new `oneof` declared earlier shifts the indexes), or the number or name of an enum value, or the package or an option of the file. Anything else that is new passes.
- `frames --schema <proto> --from client|host <file>`: reads records of CONTRACTS.md 2.3. A message frame is decoded as `ClientMessage` or `HostMessage` with that schema; the check fails, naming the frame and the field path, for an unknown field number (a `oneof` arm is a field), an enum number that the enum does not have, a wire type that does not fit, or bytes left over. A terminal frame: its header only (CONTRACTS.md 2.2).
- `selftest`: makes small schemas and frames in a temp folder and checks that each kind of break and of unknown is found, that a new `oneof` declared before an old one passes, and that an additive change passes. It prints `e710_selftest ok` at its end.

The gate runs `selftest` (the step is named `e710_selftest`) and `breaking --old tests/fixtures/protocol/v1/bastion.proto --new proto/bastion/v1/bastion.proto` in every form, beside the step of the golden frames. With `v2/`, the gate runs `breaking` against both: the lead adds that line to `scripts/gate.sh` (shared change S5, 15.2), as its own small pull request after E713 (6.5). No new dependency in Rust or Swift.

### 6.5 Protocol 2, frozen (card E713)

`tests/fixtures/protocol/v2/` holds one session of protocol 2 in the form of `v1/` (6.1): `bastion.proto`, `session.jsonl`, `expected-client.json`, `manifest.json` and `README.md`. It was recorded once with the real engine and never changes again. The frames are stored raw, as they were on the wire, made with the fixed keys of `tests/fixtures/keys/vectors.json`: no normalizing and no filler keys.

The tests that run in the gate (`e713_`, in `engine/work/tests/e713_record.rs`) read the frozen files only: the hashes and the manifest, every frame decoded strictly with the frozen schema, every proof and signature of the session verified with the keys that the session shows, the leak patterns, and completeness worked out from the two schemas (`v1/bastion.proto` and `v2/bastion.proto`). The recorder writes the files only when `BASTION_RECORD_V2` names a new folder; nothing in the gate records.

The session holds 188 frames over 17 connections: the terminal and the chat of 6.2 with the versions of protocol 2; "Add a phone" with each end of an offer (`CANCELED`, `ALLOWED`, `DENIED`, `CONTESTED`, `EXPIRED`, `TRIES_USED`, `REPLACED`); the keyed handshake (`key_challenge`, `key_proof`, and a `reject` `UNKNOWN_DEVICE`); `set_presence`, `register_push`, `remove_push` and `set_push_key` with no key; a `reject` `UPDATE_REQUIRED`; and the resume of connection 17. Not recorded: `SetPushKey.key_pem`, `key_id` and `team_id`, the three fields of the key of Apple, which is a secret that no recording holds; the README lists them and the test reads that list.

The gate gets one more line beside the line of protocol 1: `python3 scripts/proto-compat.py breaking --old tests/fixtures/protocol/v2/bastion.proto --new proto/bastion/v1/bastion.proto`, so the schema only adds to protocol 2. It goes to `main` as its own small pull request after E713.

Open: no replay of `v2/` through BastionKit yet. The README says what a replay needs: the connections run side by side, in the order of the lines; a replay that asks again on an offer makes new proofs, because a live host makes a new code; and the pairing clock of the recording was moved forward.

## 7. Notifications

### 7.1 One rule: what "needs you" means

The rule is `NotifyRule.notifications` of `BastionKit/Notify/NotifyRule.swift` (CONTRACTS-6.md 8): a notification for a chat that changed live to `needsYou`, from `working` to `unread` ("finished") or from `working` to `error` ("failed"), when the owner does not look at it, at most one for a chat in `NOTIFY_MIN_GAP`.

- **The phone** calls it as the Mac does, with `appActive` = the scene is active, and `onScreenChatID` = the chat that the phone shows. For a chat whose `session:` stream it did not watch in this run, the phone gives no `finished` notification: it cannot tell finished from failed (9.1), and the host pushes the right one when the app is gone (changed below: see 7.1, "Decided after the check of A710").
- **The host** (card E707a) applies the same rule to its own view of a chat. The host dot: `needsYou` when `pending_approvals` is above 0 or the state is `REQUIRES_ACTION` or `LIMIT_WAIT`; else `working` for `STARTING`, `RUNNING` or `COMPACTING`; else `error` when the last turn of the chat ended `FAILED` (or the process ended inside a turn); else `unread`. The host cannot know what the owner saw, so every end of work counts as unread. The engine keeps the dot of each chat in memory from the `chat_upserted` changes and the `turn_completed` events that it makes; a start of the engine has no "before", so it pushes nothing for the first state.
- `tests/fixtures/notify/rule.json` (S1) holds cases `{before, after, on_screen, active, gap_ok, expect}`; `a31_rule_vectors` (written in S1 with the prefix of card A31, which made `NotifyRule`, so that the gate never leaves it out with a card of part 7) runs `NotifyRule` over them, `e707a_rule_vectors` the rule of the host. So the two cannot drift apart.


**Decided after the check of E707a (the lead, 15 Nov).** Four rules that the table above did not have; `tests/fixtures/notify/rule.json` gets a row for each, and they hold for the host and for the phone:

1. The gap `NOTIFY_MIN_GAP` delays a "needs you", it never drops it: a change to "needs you" that falls inside the gap is sent when the gap ends, if the chat still needs the owner then. A "finished" or "failed" inside the gap is dropped, as before.
2. An agent that ends before its first turn completes (it did not start, or it crashed) is "failed", never "finished".
3. A notification that is not shown because a device of the owner shows that chat in front (7.3, 7.4) does not start the gap.
4. Nothing is sent for a chat of a workspace that is being archived or deleted, or is gone.

**Decided after the second round of E707a (the lead, 15 Nov).** (a) `rule.json` keeps its 240 rows: its rows cannot hold a time, so rules 1 and 3 are tested where they are built (the engine: `engine/work/src/push.rs`, with a clock that the test moves; the phone: card A710), from the words above. (b) Rule 3 on the host: "not shown" means that no push was sent for that notification, for any reason (presence, no row, the gap of a device). (c) Rule 4 holds for a workspace in the state `ARCHIVING` or `ARCHIVED`; a workspace is archived before it is deleted. A chat whose workspace the rule does not know is still notified, with no workspace name. (d) When the `host` stream is ahead of a `session:` stream, the engine keeps at most 64 upserts that wait for their events (`WAITING_UPSERTS_MAX` in `push.rs`); an end of a turn that the chat has already left behind (it runs again) gives no "finished".

**A host that goes back to an older build** (found by the check of S7d): the store of this part has one more migration, and an older engine refuses a store that is newer than it knows: it does not start. `devices.json` goes back as 12.1 says. For the store, the way back is to remove the table that `0007_part7.sql` added and set the version back by one, by hand, with the engine stopped; nothing else of the store changed.

**Decided after the check of A710 (the lead, 16 Nov).** On the phone, "finished" and "failed" are given only for a chat whose `session:` stream the phone reads now and has current: only then can it tell the two apart. A chat that it does not read gets only "needs you" (from `pending_approvals`). The sentence of the first bullet above about a stream "it did not watch in this run" is meant in this way. When the `host` stream is ahead of the `session:` stream of such a chat (its `last_seq` is above what the stream gave), the chat keeps its dot from before and gives nothing until the stream has caught up, as the host does in (d) above. The four rules above, and the two timed ones (1 and 3), are tested on the phone where the rule is built, with a clock that the test moves (`PhoneNotifyRule`, card A710).

### 7.2 Local notifications on the phone

While the app runs, and for `PHONE_BACKGROUND_KEEP` after it goes to the background (section 10), the phone posts what `NotifyRule` gives with `UNUserNotificationCenter`: the title and body of `ChatNotification`, the identifier `<chat_id>:<kind>`, the thread `<chat_id>`. A tap opens the app on that chat. A program with no bundle identifier (tests, `swift run`) makes no call to the notification center, as on the Mac. The app asks iOS for the permission once, when the workspaces show after the first pairing of a run that ended well, so that a push can show before any local notification; a phone that was paired in an earlier run and never asked is asked at its first post. It never asks again by itself (iOS shows the dialog once). On a real phone the dialog is the owner's; in the Simulator it is a dialog of the simulated phone, which the UI test taps itself (16.1). Denied: row 25 of 5.3.

**An approval** (card A710, `ApprovalWatch`). When `NotifyRule` gives `needsYou` for a chat, the phone subscribes to `session:<chat_id>`, unless it watches it already, until its oldest approval that waits is known, for at most `NOTIFY_APPROVAL_WAIT`, then unsubscribes (when the chat is not on screen). Known in time: the notification has the body "<tool_name>: <text>" of that `approval_requested`, where `<text>` is the string under the key `command` of the JSON object `input_json` when it has one, else `description` when not empty, else `title`. Every control character (general category Cc) is removed from the body, and it is cut at a character boundary to `NOTIFY_APPROVAL_TEXT_MAX` characters with "…" when cut. So "Allow" shows the command that it allows (decision D14). The identifier is `<chat_id>:needsYou`, and `userInfo` `{"h": host_id, "c": chat_id, "r": request_id}`. Its category:

| The request | Category | Buttons |
|---|---|---|
| Has the decision `ALLOW_ONCE` and `DENY` (in `options`, or a choice of each kind), `input_cut` is false, the body shows a `command`, and the body was not cut | `PW_APPROVAL` | "Allow" (`PW_ALLOW`, option `.authenticationRequired`) and "Deny" (`PW_DENY`, no option) |
| Has `DENY`, and fails one of the other conditions of the row above | `PW_DENY_ONLY` | "Deny" |
| Neither, or not known within `NOTIFY_APPROVAL_WAIT` | None | None: the body is that of `ChatNotification` |

Reason for the second row: when the phone cannot show the whole command (it has none, or it was cut by the engine or by the limit), "Allow" would allow what the owner did not read; he opens the app for it. Whether every agent of parts 4 and 5 puts the command under the key `command` is not checked here; a request without it gets "Deny" alone, which is safe.

**Decided after the check of A710 (the lead, 16 Nov).** (a) "Allow" (category `PW_APPROVAL`) only when all of these hold: the request answers with `options` and has no `choices` (a notification does not show the labels of choices); `input_cut` is false; the tool is `Bash` (for another tool a `description` may be an argument that matters); the text is the string under the key `command`, and the JSON object `input_json` holds `command` and, at most, a string `description`, and no other key (a `description` changes nothing that runs; another key would, unseen); nothing was removed from the body and nothing was cut (the body is at most `NOTIFY_APPROVAL_TEXT_MAX` Unicode scalars); and the whole body "<tool_name>: <text>" is printable ASCII (space to `~`), so that what the owner reads is what runs. Everything else that has "Deny" gets `PW_DENY_ONLY`. (b) Besides the control characters (Cc) of 7.2, the phone removes the line and paragraph separators and the characters that turn the direction of text (the bidi controls) from every title and body it posts; a body from which something was removed gets no "Allow". (c) The command shows in the body only for a notification that has a button. A notification with no button has the body of `ChatNotification`. (d) A "needs you" that is posted when the end of `PHONE_BACKGROUND_KEEP` comes during the look at the chat (the connections are stopped, so the host will not push it) is posted at once, plain: no command, no button.

### 7.3 Push through Apple

Built now against a fake of Apple's service, switched on later with one key file (7.5) and the steps of 16.2. Cards E707a (the rule), E707b (the rows, the commands, presence), E717 (the key of Apple, 7.5) and E708 (the client of Apple).

**Register.** The phone asks iOS for a push token only when its `Info.plist` key `BastionPush` is `YES` (`NO` in part 7: without the owner's account the build has no `aps-environment`). With a token, at each connection of version 2 to each paired host, it sends `register_push { token, environment, topic }`: `token` the device token as lower-case hex, `environment` `SANDBOX` for a development build and `PRODUCTION` for TestFlight and the App Store, `topic` the bundle ID `com.marclamy.bastion`. When the owner turned notifications off for Bastion in the settings of iOS, it sends `remove_push` at the next connection. The host:

- `register_push` and `remove_push` only from a keyed device on the WebSocket (the upper engine asks `DeviceStore::is_keyed(device_id)`, card E704); else `FAILED_PRECONDITION` "Push is for a paired phone.".
- `token`: an even count of 2 to `PUSH_TOKEN_MAX_CHARS` lower-case hex characters; `environment` set; `topic` 1 to `PUSH_TOPIC_MAX` characters of `A-Z a-z 0-9 . -`. Else `INVALID_ARGUMENT`.
- It writes the row of `Caller.device_id` (12.2), in place of the one before. `remove_push` removes it (`done` also with none). Both answer `done`, and are safe to repeat.

**When.** For each notification that the rule of 7.1 gives for a chat, the engine sends one push to each device with a push row, except:

1. a device that is revoked or no longer in `devices.json`: its row is removed;
2. any connection, of any device, has the presence `active` with that chat (7.4): nobody gets it;
3. this device has an open connection with the presence `active`: its app runs and posts its own notification (also during `PHONE_BACKGROUND_KEEP`, 10);
4. this device got a push for this chat less than `NOTIFY_MIN_GAP` ago.

**What.** HTTP/2 `POST https://api.push.apple.com/3/device/<token>` (`api.sandbox.push.apple.com` for `SANDBOX`), with the headers `authorization: bearer <token of Apple, below>`, `apns-topic: <topic>`, `apns-push-type: alert`, `apns-priority: 10`, `apns-expiration: <now in seconds + PUSH_EXPIRY>`, `apns-collapse-id: <chat_id>:<kind>` (the identifier of 7.2). The body:

```json
{"aps":{"alert":{"title":"<workspace>","body":"<line>"},"sound":"default","thread-id":"<chat_id>","category":"PW_DENY_ONLY"},
 "pw":{"v":1,"h":"<host_id>","c":"<chat_id>","k":"needsYou","r":"<request_id>"}}
```

- `title`: the workspace name ("New workspace" when empty), cut at a character boundary to `PUSH_TITLE_MAX` characters, with "…" when cut.
- `body`: for `needsYou` "Asks to use <tool_name>" ("Needs you" with no approval), for `finished` "Finished", for `failed` "Failed"; cut the same way to `PUSH_BODY_MAX`. No command, no chat title, no prompt, no chat text and no output leaves the host: Apple sees the workspace name and a tool name, and nothing more.
- `category` `PW_DENY_ONLY` and `r` only for `needsYou` with an approval that waits and offers `DENY` (in `options`, or a choice of kind `DENY`): `r` is the `request_id` of the oldest one. A push never has "Allow": what is allowed would not be shown. `k` is `needsYou`, `finished` or `failed`.
- The body is at most `APNS_PAYLOAD_MAX_BYTES`.

**The token of Apple** (ES256): header `{"alg":"ES256","kid":"<key_id>"}`, claims `{"iss":"<team_id>","iat":<seconds>}`, each as base64url with no padding, signed with the key of 7.5 (`ring::signature::EcdsaKeyPair::from_pkcs8` with `ECDSA_P256_SHA256_FIXED_SIGNING`, the 64-byte signature in base64url). Made again after `APNS_TOKEN_REFRESH`.

**The sender** (`engine/work/src/apns.rs`, card E708). `ApnsSender` runs `/usr/bin/curl` through `tokio::process::Command`, one process for each push, with the arguments `--silent --show-error --config - --max-time <APNS_TIMEOUT in seconds> --write-out "\n%{http_code}"` (changed below: see 7.3, "Decided after the check of E708"), and `--http2` only for an `https` URL (curl then asks for `h2` by ALPN). Everything else goes on its standard input, as a curl config, never on its command line:

```
url = "https://api.push.apple.com/3/device/<token>"
header = "authorization: bearer <token of Apple>"
header = "apns-topic: com.marclamy.bastion"
header = "apns-push-type: alert"
header = "apns-priority: 10"
header = "apns-expiration: <seconds>"
header = "apns-collapse-id: <chat_id>:<kind>"
data-raw = "<the body>"
```

Each value is written with curl's quoting rule: a backslash before each `"` and `\`, and no line end inside a value (the body is compact JSON). Standard output is Apple's body, a line end, and the status: the text after the last line end is the status, the text before it the body, from which `reason` is read. A status of exit that is not 0 is a failed connection, with standard error as its cause (changed below: see 7.3, "Decided after the check of E708"). The ceiling: one process for each push is fine for the few pushes of one person; when pushes are many, a crate that speaks HTTP/2 takes its place.

**Answers.** 200: done. 400 with the reason `BadDeviceToken`, and 410: the row is removed. 403 with `ExpiredProviderToken`: the token of Apple is made again and the push is sent once more. Any other 403, or that second try: one `warn` line "Apple refused the push key: <reason>", and the engine sends no push until the key changes. Any other answer, a failed connection, or no answer in `APNS_TIMEOUT`: one `warn` line with the cause; no retry (the next change pushes again). A log line names a device by its ID and a token by its first 8 characters only. With no key: no send, and one `info` line at the start: "Push is off: no key of Apple.".

**The code.** `engine/work/src/push.rs` (E707a): the host dot and the rule. `engine/work/src/push_rows.rs` (E707b): `trait PushSender { fn send(&self, push: Push) -> impl Future<Output = Result<PushAnswer, PushError>> + Send; }`, the choice of devices, the commands. `engine/work/src/push_key.rs` (E717): `set_push_key` and the two files of 7.5. `apns.rs` (E708): `ApnsSender::new(urls: ApnsUrls, key_dir: PathBuf, curl: PathBuf, timeout: Duration)`; `ApnsUrls::apple()` gives the two addresses above; a test gives `http://127.0.0.1:<port>` of the fake.

**The fake of Apple** (`engine/work/tests/support/fake_apns.rs`, E708, included by `#[path]` from the test file, not through `support/mod.rs`): a plain HTTP/1.1 server on `tokio::net::TcpListener` bound to `127.0.0.1:0`, written by hand in the form of `support/http.rs`: it reads a request line, headers up to an empty line, and a body of `content-length` bytes; it records each request (method, path, headers, body) and answers the status and JSON body that the test set for the token in the path, with `content-length` and `connection: close`. curl speaks HTTP/1.1 to an `http` URL (no `--http2` there, as above). No new crate (decision D45).

**What the engine needs, from `engine/Cargo.toml`.** ES256: `ring` (in the lock as a dependency of `rustls`, 0.17.14), which becomes a direct dependency of `bastion-net` and `bastion-work` (S1). JSON and base64: `serde_json` and `base64`, there. Processes: `tokio` `process`. The fake: `tokio` `net`, there. HTTP/2 to Apple: `/usr/bin/curl`, which is on every Mac. No new crate.

**Decided after the check of E707b (the lead, 16 Nov).** (a) The title and the body of a push hold no control character (Cc): each is removed before the cut to `PUSH_TITLE_MAX` or `PUSH_BODY_MAX`, so a name at its limit with controls in it is not cut. (b) A send that Apple did not take (`Gone`, no key, refused, a failed connection, a time limit) gives that device no gap (rule 4) and does not count as shown: the push of that notification does not start the gap of 7.1 rule 3 either. (c) The two gaps, of the chat (7.1) and of the device (rule 4), run on one clock: the time of the notification that the rule recorded. A row is removed by rule 1 only while it still holds the token that was read. (d) The presence of a device that is revoked or gone from `devices.json` holds no push back; the presence of a connection of the local socket always counts. (e) A row that cannot be read is logged with its device ID, set apart and removed, and the other rows go on. (f) A short token is never logged whole; a log line shows its first 8 characters, or its length alone when it is shorter.

**Decided after the check of E708 (the lead, 16 Nov).** (a) `curl` is run with `-q` as its first argument, so no config file of the owner (`~/.curlrc`) is read, and with an empty environment (`env_clear`), so no proxy variable, no other certificate store and no config folder reaches it: a push goes straight to Apple or not at all. The arguments are then `-q --silent --show-error --config - --max-time <seconds> --write-out "\n%{http_code}"`, and `--http2` last for an `https` URL. (b) Standard error is not kept. An exit status that is not 0 makes the error text hold only that status as `(<n>)` and the host of the URL. (c) A value with a control character (the URL, the token, the topic, the collapse ID or the body) is refused before any process starts, with the reason "a value holds a control character"; it is not escaped. (d) The sender sends only for the topic `com.marclamy.bastion`. A row with another topic is refused with no call to Apple and a `warn` line; its reason is "TopicDisallowed". A row with no environment is refused too. (e) A token of Apple whose time is in the future (the clock went back) is made again, as one that is `APNS_TOKEN_REFRESH` old. (f) A key that was read at the start never replaces a newer key. (g) The engine keeps the handle of the push task and says in its log when it dies. This card turns the push task on in every engine. (h) No proxy is possible for a push.

### 7.4 Presence

`set_presence { active, chat_id }`, from any device on a connection of version 2, answers `done`. The host keeps the last one for each connection and forgets it when the connection ends (`Upper::connection_closed`). So a push never comes while a device shows that chat to the owner.

- **The phone** sends `active` true with the chat on screen (or empty) when the app becomes active and when the chat on screen changes. It sends nothing when the app goes to the background: the presence stays until `stop()` closes the socket after `PHONE_BACKGROUND_KEEP` (10). In that time the phone posts its own notifications and the host pushes nothing to it (7.3 rule 3), so the owner never gets both.
- **The Mac** (card A713, `BastionMacUI/Presence/MacPresence.swift`) sends `active` true with the chat of its window when the app is the active app and the owner is there. It sends `active` false when the app resigns active, the screen locks (the distributed notification `com.apple.screenIsLocked`), the display sleeps (`NSWorkspace.screensDidSleepNotification`), the session resigns (`NSWorkspace.sessionDidResignActiveNotification`), or no input came for `PRESENCE_IDLE` (`CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: kCGAnyInputEventType)`, read every quarter of `PRESENCE_IDLE`). It sends `active` true again at the next input that the same reading sees, while the app is active. A Mac connection of version 1 sends nothing. Reason: a home Mac left awake with Bastion in front must not keep the pushes of the chat that the owner left on it.

**Decided after the check of A713 (the lead, 16 Nov).** (a) An input ends an absence only when the idle time is shorter than the time since the absence began by more than one second: the two clocks are read apart, and their jitter is no input (without this margin about half of the readings after "not active" looked like an input, and the phone lost its pushes). (b) A lock, a sleep of the display, a sleep of the Mac (`NSWorkspace.willSleepNotification`, ended by `didWakeNotification`) and a switch of the session each hold the absence until their own end (the unlock, the wake, the session active again); an input while one holds does not count. After the end, only a real input counts. (c) The app becoming active ends an absence when no hold is on. (d) A host of version 2 whose connection becomes ready is told the presence of that moment; a connection of version 1 is told nothing. A test of the wiring runs with stand-ins for the clocks and the notification centers: no test reads the real idle time.

**Decided after the check of A721 (the lead, 16 Nov).** After the stop that follows the keep, the model holds the presence "not active" as a stored value and sends nothing (the sockets are gone, and the host forgot the presence with them), so a connection that starts in the background says nothing. Each return to the foreground sends the presence again.

### 7.5 The key of Apple

Two files in `<root>/state/`, each of mode 0600, written to a new file and renamed: `apns_key.p8` (the PEM text that Apple gives) and `apns.json` (`{"key_id":"<10>","team_id":"<10>"}`). Never in the repository, a card, a log, a command line or a `Debug`. The engine reads them at its start and after each `set_push_key`; push is on when both parse. No use of the protected store of part 4.

`set_push_key { key_pem, key_id, team_id }` writes both, only on the local socket (else `FAILED_PRECONDITION` "Use the tool on the host."). The key must be a PKCS#8 P-256 key that `ring` reads (else `INVALID_ARGUMENT` "This is not a push key of Apple."), `key_id` and `team_id` 10 characters of `A-Z 0-9`. An empty `key_pem` removes both files: push is off. The tool (E706):

```
bastion push key <path of AuthKey_<KEY_ID>.p8> --team <TEAM_ID> [--key-id <KEY_ID>]   reads the file; the key ID comes from its name when --key-id is not given
bastion push off
```

### 7.6 The buttons of a notification on the phone

The phone registers the categories `PW_APPROVAL` ("Allow" with `.authenticationRequired`, "Deny" with no option) and `PW_DENY_ONLY` ("Deny" alone). `PW_APPROVAL` is only for a request of the tool `Bash`, by the rule of 7.2; any other request with a button gets `PW_DENY_ONLY`. Neither action has `.foreground`: each runs in the background. One file holds the only `UNUserNotificationCenterDelegate` of the app and the only call of `setNotificationCategories`: `BastionPhoneUI/Notify/LocalNotifier.swift` (card A710). It handles every action and every tap, of a local notification and of a push alike; card A719 adds no delegate.

- `PushPayload.parse(_ userInfo: [AnyHashable: Any]) -> PushPayload?` in `BastionKit/Notify/PushPayload.swift` (card A710) reads `pw` of a push; a payload with another `v` or a missing key is ignored. A local notification of 7.2 carries `h`, `c` and `r` in `userInfo` at its top level, read by the same function.
- For an action, the app finds the host record whose `firstHostID` is `h`, uses its open connection or connects with its key (usable after the first unlock, 3.5), and sends `answer_approval { chat_id: c, request_id: r }` (CONTRACTS-3.md 8): for "Deny", `decision` `DENY`; for "Allow", `decision` `ALLOW_ONCE`, or, when the request had `choices`, the `choice_id` of its first choice of kind `ALLOW_ONCE`. No `done` within `NOTIFY_ACTION_WAIT`, or an error: a local notification "Your answer did not reach <host name>. Open Bastion to answer it." whose tap opens the chat.
- A tap on the notification itself opens the app on that chat.

In the Simulator, without the account: `xcrun simctl push booted com.marclamy.bastion tests/fixtures/push/approval.apns` (the body above, with `"Simulator Target Bucket": "com.marclamy.bastion"`; card A719) shows the notification with its one button "Deny".

**Decided after the check of A710 (the lead, 16 Nov).** (a) The model and the one delegate exist before the launch of the app finishes, with no scene: `BastionPhoneApp.init` calls `PhoneRoot.launchAtStart` (`App/`, one call), so an action that iOS delivers to an app it starts in the background is handled. (b) The owner pressed a button, so every action that the phone refuses or loses ends with the local notification "Your answer did not reach <host name>. Open Bastion to answer it." (whose tap opens the chat): a host that the phone does not know (<host name> is then "your Mac"), an action with no request ID, a chat that the host does not list, no `done` within `NOTIFY_ACTION_WAIT`, and an error. Only an answer that is already on its way, one that was answered already, and a request that does not wait any more end with no word. (c) "Allow" is answered only for an approval that a notification of this run of the app showed with that button; a push never has it (7.3), and an "Allow" from anything else is a refusal as in (b). (d) When `NOTIFY_ACTION_WAIT` passes, the command is dropped, and the connection of that record is stopped and started again (BastionKit cannot cancel one command), so it is never sent after the owner was told that it did not reach. A connection that an action had to start stops again when the actions are done and the app is not active.

**Decided after the check of A719 (the lead, 16 Nov).** The `environment` of `register_push` comes from how the running app is signed, not from the kind of build: the Simulator and a build whose `embedded.mobileprovision` has `aps-environment` `development` send `SANDBOX`; any other (TestFlight, the App Store, no profile) `PRODUCTION`. The `topic` is the bundle identifier of the running app. When iOS fails to give a token, the app asks again when it becomes active. Each connection is told when it becomes ready, so a drop and a new dial never leave a host with no token. The token is never written to disk, and a log line shows its first 8 characters only. The app delegate hands the token to `PhoneRoot.pushTokenArrived` and `pushRegistrationFailed`.

## 8. Commands of part 7

### 8.1 The table

Each needs a connection of version 2 (else `INVALID_ARGUMENT` "This command needs protocol 2."), answers `done` (`begin_pairing`: `pairing_offer`), and is not stored for a repeated `command_id`: each is safe to repeat by what it does, except `begin_pairing`, whose repeat makes a new offer in place of the first (the Mac shows the code of the last answer).

| Command | Who may send it | Runs in | Errors |
|---|---|---|---|
| `begin_pairing`, `end_pairing`, `answer_pair` (4.2, 4.5) | An approver: a token device, or the local socket | The connection layer: `bastion-net` (`pair_answer.rs`), before the upper engine | `FAILED_PRECONDITION`, `NOT_FOUND` (`answer_pair`), `INVALID_ARGUMENT` (`answer_pair`) |
| `register_push`, `remove_push` (7.3) | A keyed device on the WebSocket | The upper engine (`Upper::takes` is true) | `FAILED_PRECONDITION`, `INVALID_ARGUMENT` |
| `set_presence` (7.4) | Any device | The upper engine | None |
| `set_push_key` (7.5) | The local socket | The upper engine | `FAILED_PRECONDITION`, `INVALID_ARGUMENT` |

### 8.2 The tool

Added to CONTRACTS.md 9.3:

```
bastion [--root <dir>] token list                 one line for each device of devices.json: "<device id>  <name>  token|key  <kind>  <paired date>  [revoked]"; no engine needed (DeviceStore::list, E704)
bastion [--root <dir>] pair new | list | allow <device id> | deny <device id> | end     4.5
bastion [--root <dir>] push key <file> --team <id> [--key-id <id>] | push off     7.5
```

`bastion doctor` gets the check `host-key` (3.1).

## 9. The phone app

### 9.1 The screens and what each uses

The phone builds on what exists. It adds nothing that the five things of the owner do not need.

| Screen | Streams | Commands and frames | Stores of BastionKit |
|---|---|---|---|
| First run and pairing (5.2) | None | The frames of 4.3 (`PairingSession`, A703) | `HostRecordFile`, `DeviceKeys`, `PairingFile` (9.2) |
| Workspaces, with the state of each agent | `host` | `set_presence` | `HostStore`, `WorkStore`, `AgentDot.of` as the Mac app computes it |
| A chat: read, send, stop | `session:<chat_id>`, and `host` for its title and state | `send_prompt` with one text block, `read_events` for older events, `interrupt_chat { chat_id }` (the stop button, shown while the state of the chat is `STARTING`, `RUNNING` or `COMPACTING`), `set_presence` | `ChatModel` and `ChatStore` |
| An approval (a card in the chat) | `session:<chat_id>` | `answer_approval` | `ChatStore` approvals |
| A terminal: look, type | `term:<id>`, and `host` for its size | Input frames; `resize_terminal` only for "Fit to this phone" (11.3) | `Connection` terminal events |

**The approval card** (card A716, `ApprovalButtons`) shows the buttons of the request as CONTRACTS-5.md 9.3 says: with `choices`, one button for each choice, in its order, with its `label`, answered with its `choice_id`; else one button for each value of `options`, in its order ("Allow once", "Allow for this chat", "Deny", "Deny and stop", "Always allow"), answered with that `decision`. A request that holds a value of `options` or a `kind` of a choice that the phone does not know (2.5), or more choices than `APPROVAL_CHOICES_MAX`, shows no button and the line "Answer this on your Mac." (for an unknown value, the line of 2.6 rule 5). The same holds for a request with an empty or a repeated `choice_id`, a repeated value of `options`, or an unknown value of `options` beside its choices (card A716). A request with exactly "Deny" and "Allow once" shows them in one row, "Deny" on the left and "Allow once" on the right, under the thumb, in either order of the request. One answer at a time for each approval: the answer on its way is state of `PhoneModel` (so it survives the screen), the card shows it as sending with its buttons off, and an answer that fails shows "Your answer did not reach your Mac. Try again." with the buttons on again. `PhoneModel.answer` sends only for the chat on screen, on the connection of that chat; whether the request still waits is the host's word (card A707).

**What the workspaces know.** The tool of an approval comes from the `session:` stream. The row shows "Needs you" from `pending_approvals` even without that stream. For display only, a verified `Chat.last_turn` (CONTRACTS-3.md §3.1) can show the last outcome, including a failure, even for an unwatched chat. A newer turn in the same session supersedes it. Without this field, only a watched session can establish a failure. Never treat a stopped turn as a failure. The notification rule in §7.1 is unchanged. The account line of a workspace shows the name of the account only: a host sends no percent of use (the approved picture, drawn from sample data, shows one).

Missing in the protocol for these: only what sections 3, 4 and 7 add. Not on the phone in part 7 (decision D9): a new chat, workspace or terminal, closing one, attachments, checkpoints, files, review, the tools panel, adding a phone, answering a pairing request.

**Decided after the check of A708 (the lead, 16 Nov).** (a) The live list of workspaces is one list, in the order given, with no group heads, no counts of changed lines, no "Work" tag, no percent after the account and, under each name, the words that the Mac app uses for the state: a host sends none of the others. (This differs from the approved picture, which was drawn from sample data.) (b) A route names its record: a chat or a terminal is `(record, workspace)`, because two records may hold a workspace with the same ID (one Mac paired twice), and every watch and every action goes to that record. (c) A folder of the phone that could not be prepared shows the first screen with "Try again" and is never only logged. A request that waits is pairing from the first frame, so no wrong screen flashes at a start. A workspace that goes while its chat is open takes the app back to the list. The chat stays under the terminal when the terminal covers it.

**Decided after the check of A716 (the lead, 16 Nov).** The labels of the host on the buttons are cleaned before they show. The failed line "Your answer did not reach your Mac. Try again." shows after an error of the host too, with the buttons on again.

**Decided after the check of A722 (the lead, 16 Nov).** The draft, the failed line and the send on its way belong to their chat: a text typed for one chat is never sent to another after a tab switch. While the row of the host shows, Send and the approval buttons are off. One tap sends one prompt or one interrupt. A file reference in a chat shows as code (the protocol has no file link). The approval button reads "Allow once".

### 9.2 Where the phone keeps its data

- **The folder** `<Application Support>/Bastion/` in the container of the app is marked `isExcludedFromBackup` at each start of the app (a file written with `.atomic` loses a mark of its own). The keys are "this device only", so a record restored to another phone could never connect.
- **Host records**: `HostRecordFile` at `Bastion/hosts.json`. `HostRecord` gets one optional field, `hostKey: String?`: the pinned host key as 130 lower-case hex characters; `nil` for a token device (S1; a records file of today still decodes). The phone fills `firstHostID` at pairing (4.7).
- **The request that waits**: `Bastion/pairing.json`, at most one, read and written by `PairingFile` (`BastionKit/Connection/PairingFile.swift`, card A723), with `.atomic`. It holds: the record ID, and for "Pair again" a flag; the device ID, `kind`, the phone name, the key account; the text of `<name>` before a proof (the link's `name` or the typed address); the endpoint to dial (address and port: the address that the resolution of 5.2 step 3 gave, before the request was made); `client_nonce` and `proof` of the request; the pair key, as 64 hex characters (never the code); the time when it was written; once proven, every field of the first `pair_pending` and `ends_at` (4.6); `canceling`: a flag, written when the owner presses Cancel; a start of the app with the flag goes to `canceling`. Removed when the request is forgotten or paired (4.6, 4.7).
- **Keys**: `KeychainDeviceKeys(service: "com.marclamy.bastion.keys")`, account = the host record ID, or `<record id>.new` during "Pair again" (3.5). No token on the phone.
- **A keyed connection**: `Connection(dialer:keyed:timing:)` with `KeyedCredentials { deviceID, build, hostRecordID, account, hostID, hostKey: Data, keys: any DeviceKeys }`, where `account` is the key account (the record ID, or `<record id>.new` for the keyed `hello` of `finishing` in "Pair again"). S1 adds the init, and a call of `KeyedHandshake.beforeDial(endpoint)` before each dial of a keyed connection; card A704 writes `KeyedHandshake`, whose `beforeDial` runs `TailnetCheck` and whose handshake `Connection` calls. `PairingSession` runs the keyed `hello` of `finishing` with `KeyedHandshake` over a transport of its own. `ConnectionState` gets two cases: `unverified` (3.2 device rule 2: shown as row 20, and the connection keeps dialing with the waits of CONTRACTS.md 4.4) and `keyMissing` (rule 3: like `rejected`, no retry until the owner acts).
- What the owner has seen of a chat (the `seenSeq` of `AgentDot`) is kept in memory.

### 9.3 How the screens get their data

`PhoneModel` (card A707, `BastionPhoneUI/Model/PhoneModel.swift`): a `@MainActor @Observable final class` that holds one `Connection` for each host record, reads its `events`, `chatEvents` and terminal events, folds the `host` stream through `HostStore.reduce` and `WorkStore.reduce`, holds a `ChatModel` for the chat on screen, and gives the views plain values. `PhoneModel.add(_ record: HostRecord)` adds a record or replaces the one of the same ID, with its `Connection`, and starts it (4.7 step 4). The life of the app (10), presence, and the folder of 9.2 are card A721 (`BastionPhoneUI/Model/AppLife.swift`, `BastionPhoneUI/Model/PhoneFolder.swift`), which drives `PhoneModel` through `start`, `stop`, `probe` and `setActive(_:chatID:)`. The views of A701 (`WorkspacesScreen.swift`, `ChatScreen.swift`, `TerminalScreen.swift` and their parts) take those values in place of the sample data (cards A708, A722, A716, A717). **The values and their inits** (Round 5): S1 writes in full, in `PhoneParts.swift`, the plain types `ChatValues` and `TerminalValues` (the fields that `ChatScreen` and `TerminalScreen` read from `SamplePhoneData` today, under the same names, plus `catchingUp: Bool`) and `ChatActions` and `TerminalActions` (closures: `send(String)`, `stop()`, `answer(chatID:requestID:decision:choiceID:)`; `input(Data)`, `fit(cols:rows:)`), and adds to `ChatScreen.swift` and `TerminalScreen.swift` an init `init(values:actions:)` with a `notBuilt` body, beside the init of A701, which `PhoneSnapshot` keeps calling. A708 builds those values in `PhoneRoot` from `PhoneModel`; A722 and A717 fill the two inits; nobody changes a call in a file of another card. The bar "Catching up…" (10) is `CatchingUpBar` in `PhoneParts.swift`, A708's; the chat and the terminal screens place it. Who routes: `PhoneRoot` (A708) shows the first screen of 5.2 (A709) when there is no record, holds `onOpenURL` and opens the link screen of A709 with it, and draws every row of 5.3 that comes on a paired host (2, 3, 5, 13, 15, 19 to 25), with the texts of `PairingTexts` (A709). `PhoneFlowText.swift` stays the text of the chat (inline code and links) and belongs to the chat screen (A722). The screen of a chat calls `watchChat` when it opens and `unwatchChat` when it closes; the screen of a terminal does the same with `watchTerminal`. The two bars ("Catching up…", and the bar of row 25) were built in full by the skeleton of the phone (S7e); A708 places them.**When a chat is behind** (cards A724 and A707). BastionKit gives `ChatEvent.catchingUp(Bool)` on the stream of a chat: `true` when the connection is lost or the stream starts again, `false` when its resume answer is applied (A724; no host sends `resume_delta` on a chat stream). The model shows a chat as behind after each `true` until three things hold: the connection said `false`; the `host` stream of that record has folded its reset of this connection; and the `seq` that the chat has applied has reached the `Chat.last_seq` that the `host` stream holds at the first moment the first two hold (a chat that the host does not list has no target). From then on the chat is current until the next `true`, so a chat that streams does not flicker. A chat stream that fails with another code than `NOT_FOUND` is watched again once, after the first wait of `Limits.reconnectDelays`; a second failure leaves the chat behind until the next connection or until the screen opens it again. What the model keeps of a chat (facts, answers) is forgotten only on the word of the `host` stream of its own record, once that stream is current.

**What builds on macOS.** `BastionPhoneUI` builds for macOS too (its tests draw the screens there). So `UIDevice`, `UIApplication`, `beginBackgroundTask`, the camera and `UNUserNotificationCenter` calls are inside `#if os(iOS)`. `PhoneModel.init(records:keys:life:names:colorFor:)` takes a `PhoneLife` (`BastionPhoneUI/Model/AppLife.swift`: the scene phase as a stream, and `beginBackground(_:) -> end`), a `DeviceName` source and the color closure of 4.7, so the tests on macOS give their own.

**Fixture mode**: `PhoneRoot(arguments:)` with `--fixture` gives `PhoneModel` a `FixtureDialer` (A715, `BastionPhoneUI/Model/FixtureHost.swift`): a `TransportDialer` whose transport answers as a host of version 2 from the sample data of A701 (`SamplePhoneData.swift`: a `key_challenge`, a `welcome`, a `host` reset, a `session:` reset with the sample chat and its approval, a terminal reset with the sample bytes, `done` for each command (changed below: see 9.3, "Decided after the check of A715"). The connection is keyed, as every connection of the phone: `PhoneModel` gets one record `fixture` (`hostKey` and `firstHostID` from the pair `host` of `tests/fixtures/keys/vectors.json`, copied into `FixtureHost.swift` as constants; endpoint `127.0.0.1:<PORT_STABLE>`), and `MemoryDeviceKeys` with a key under `fixture`; the fixture host signs its `key_challenge` with the scalar of that pair, lists `127.0.0.1` in `addresses`, and takes any `key_proof`. So the fixture runs the same path as a real host. `--screen <name>`, `PhoneSnapshot` and `PhoneShots` keep drawing the sample data with no connection: the views take plain values (above), and `PhoneSnapshot` gives them the values of `SamplePhoneData` directly, so that `A701LookTests.swift` passes unchanged. **The product starts live** (the lead's decision, Round 5): with no argument, the app reads its host records and opens the first screen of 5.2 when there is none; only `--fixture` shows the sample data. `project.yml` and `App/` pass no argument. `--fixture` and `--screen` are read only in a debug build or a build for the Simulator: a release build on a phone ignores them. The tests of A701 that start the app with no argument and expect the sample (`a701_rootOpensTheScreenThatScreenNames` in `A701ExtraTests.swift`, and the two launches in `apple/PhoneApp/UITests/NavigationUITests.swift`) are changed by the lead in S1 to pass `--fixture` (15.2).

**The app bundle** (card A718: `apple/PhoneApp/project.yml`, `Info.plist`, `App/`, `UITests/A718SimTests.swift`): `App/` only hosts `PhoneRoot`; the URL scheme `bastion` (`CFBundleURLTypes`), handled by the `onOpenURL` of `PhoneRoot`; `NSCameraUsageDescription` "Bastion uses the camera to read the pairing code that your Mac shows."; `NSAppTransportSecurity` `NSAllowsArbitraryLoads` as in the Mac app, because `WebSocketDialer.isPlainAllowed`, `TailnetCheck` and the address rule are the checks that hold; `BastionPush` `NO` (7.3). The Simulator build is signed ad hoc: `CODE_SIGN_IDENTITY: "-"` and `CODE_SIGNING_ALLOWED: "YES"` in `project.yml`, and the Simulator step of `scripts/gate.sh` no longer passes `CODE_SIGNING_ALLOWED=NO` (S1). Reason: with no signature, `SecItemAdd` answers -34018 in the Simulator; with an ad hoc signature it adds and reads (proved by the lead). `project.yml` has two test targets. `BastionPhoneUITests` (XCUITest, sources `apple/PhoneApp/UITests/`) holds `NavigationUITests` and the class `A718SimTests` of A718: its tests are in `A718SimTests.swift` and in extensions of it in the other `A718*Tests.swift` files, and each method is named `test_a718_sim…`. `BastionPhoneSimTests` (hosted by the app, sources `apple/PhoneApp/SimTests/`) holds the tests that need the real Keychain of the Simulator. `-only-testing:BastionPhoneUITests/A718SimTests/<method>` names one UI test. The tests tap the permission dialog of notifications with `addUIInterruptionMonitor` (a dialog of the simulated phone, not of the owner's Mac), and the "Open" of a confirmation that `simctl openurl` may show, through `XCUIApplication(bundleIdentifier: "com.apple.springboard")`.

**Decided after the check of A715 (the lead, 16 Nov).** The fixture host answers a command with its effect, as a host does, so that the screens can be tried by hand. `send_prompt` gives a `prompt` with `ACCEPTED`, then the stored events of the prompt, so it leaves the queue and shows in the chat; nothing answers it, the fixture has no agent. `answer_approval` gives `done`, then `approval_resolved`, a `session_state` `IDLE` in the chat and a `chat_upserted` with no approval that waits. `resize_terminal` gives `done`, then a `terminal_upserted` with the new size. Input of a terminal comes back as its output, as a shell echoes it. `read_events` gives the stored events before `before_seq`. Every chat that the host lists has a stream: the first tab is replayed as a host sends it (a reset at 0, the stored events, the approval last) and ends current, and a position gets `resume_current` or the missing events. The handshake refuses what 3.2 refuses. All connections of one dialer share one world, so a reconnect finds what the owner did. The fixture exists only in a debug build or a build for the Simulator (`#if DEBUG || targetEnvironment(simulator)`, also in `PhoneRoot.model(for: .fixture)`). Known: the sample IDs are not UUIDs, so the fixture cannot refuse them as the engine would.

**Decided after the check of A724 (the lead, 16 Nov).** `ChatEvent.catchingUp(chatID:, Bool)` is `true` at `watchChat`, at a lost connection and at each new subscribe, and `false` after a `resume_current`, and after a `reset` only when the replay up to `Chat.last_seq` was given. A `reset` that the host sends by itself to a chat that is current (the subscriber was too slow): with a replay after it, `true` comes before the `reset` and `false` at the end of the replay; with none, the `reset` comes alone and the chat stays current. After `unwatchChat`, or a `streamFailed` with `NOT_FOUND`, nothing more comes for the chat. A `resume_current` frame carries no number, so the model of the phone decides the second reason a chat is behind: the `seq` that the chat has applied is still below `Chat.last_seq` of the `host` stream (the three signs above). The chat path of `resume_delta` is gone (no host sends it).

### 9.4 Host data is untrusted

CONTRACTS.md 12 holds on the phone. A link in a chat (Markdown, or a bare URL) opens only when its scheme is `http`, `https` or `mailto`; any other link shows as text and does nothing. The same holds for a terminal link (OSC 8). A terminal's clipboard write (OSC 52) is ignored on the phone. A title, a name or a folder is shown as text and never passed to a program. The text of a notification is shown by iOS as plain text; the phone removes control characters from what it posts (7.2).

## 10. The life of the app on iOS

| The app | The connection | What the owner sees |
|---|---|---|
| Becomes active | First, a `pairing.json` is given to its `PairingSession` (4.6). For each record: `start()` when it was stopped, except a record whose state is `rejected` or `keyMissing` (it waits for the owner's button) and the record of a "Pair again" whose `pairing.json` waits; a record in `unverified` keeps dialing by itself; else `probe()` (CONTRACTS.md 4.3). Then `set_presence` with `active` true and the chat on screen | The last state, with "Catching up…" on each stream until its resume answer is applied (CONTRACTS.md 4.4) |
| Inactive (the app switcher, a call) | No change | No change |
| Goes to the background | No `set_presence`. A background task keeps the connection for `PHONE_BACKGROUND_KEEP`, and local notifications go on (7.2); then `stop()`, which closes the socket and so ends the presence, and the host pushes from then on (7.3 rule 3). When iOS ends the task sooner, its end handler calls `stop()`. A `PairingSession` closes its socket at the same moment and keeps `pairing.json`; it is taken up again at "becomes active" (4.6) | Nothing |
| Comes back | As "becomes active" | As "becomes active" |

"Catching up…" is a thin bar under the head of the workspaces, above the composer of a chat, and over the top of a terminal, in `mute` text, with no spinner that moves the layout. While the stream of a chat catches up, Send and the buttons of an approval are off: the owner sees the current state before he answers. Keys typed into a terminal while it catches up wait in the input queue of CONTRACTS.md 12. When the host cannot be reached, row 19 of 5.3 shows over the last state; when Tailscale is off on the phone, row 2.

**Decided after the check of A721 (the lead, 16 Nov).** (a) The clock of the keep is a seam: `AppLife` takes the wait as a function (the app sleeps; a test ends it by hand), so no test leans on a real 0.2 or 0.3 seconds. (b) When iOS gives no background time (it ends the task before or soon after it is begun), the connections stop at once, as at the end of the keep, and the task ends exactly once. (c) A return to the foreground while a stop still runs waits for that stop, then starts the app again, so it ends connected. (d) After the stop, the model holds "not active" as a stored value and sends nothing (7.4), so a connection that starts in the background says nothing. (e) The phone never sends `active` false.

## 11. A second viewer for a terminal

### 11.1 What the code does today

- Each viewer has its own subscription, with no queue (CONTRACTS.md 6.1, 13.5): the Mac and the phone each get every byte, and a slow one never slows the other.
- `resize_terminal` from any connection runs in `Registry::execute`, under one lock of the registry (`gate`). Two at the same moment run one after the other, and the last one wins. Each that changes the size changes the PTY (the program gets `SIGWINCH` and draws again) and publishes `terminal_upserted` with the new `cols` and `rows` on the `host` stream, to every subscriber. One that does not change the size publishes nothing.
- The Mac app sends `resize_terminal` when the frame of its view changes, and each time a terminal stream becomes current (CONTRACTS.md 12, "the size after a reconnect"). A live resize of the window sends a burst. It does not react to a `terminal_upserted` with another size: its view keeps the grid of its frame, and draws the output of the program at a size that is not the size of the PTY until it sends its own size again. SwiftTerm's `resize(cols:rows:)` calls `sizeChanged` of its delegate, and `SwiftTermSurface.sizeChanged` calls `onResize`, which sends `resize_terminal`. Nothing loops, but the last sender wins, and each reconnect of the Mac takes the size back.

### 11.2 The engine

Nothing new. `terminal_upserted` is what the other viewers get when the size changes, followed by what the program draws after `SIGWINCH`. The tests `e712_two_viewers_get_every_byte` and `e712_resize_reaches_the_other_viewer` (11.5) prove what exists, and pass at S1.

### 11.3 The phone never changes the size by itself

- It sends no `resize_terminal` at a reset, when a stream becomes current, when the owner types, when the keyboard shows or hides. The last step of the `resume_reset` row of CONTRACTS.md 6.3 ("fits the view to its frame again and sends that size") and the rule "the size after a reconnect" of CONTRACTS.md 12 do not hold for the phone.
- Its terminal view always has the size of the terminal: the `cols` and `rows` of the reset, then of each `terminal_upserted` with another size (the view changes its grid; no command).
- It draws that grid scaled to fit its width: the font size is the width of the view divided by `cols` times the advance of the monospaced font at 1 point. The owner pinches between 1 (fit) and `TERMINAL_ZOOM_MAX`, and pans when the view is wider than the screen; a double tap goes back to 1.
- One button in the head of the terminal, "Fit to this phone" (an icon with that accessibility label), sends one `resize_terminal`: `cols` = the width of the view over the cell width at `PHONE_TERMINAL_FIT_FONT` points, `rows` = the height above the keyboard over the line height, both rounded down and kept within `MIN_TERMINAL_SIZE` to `MAX_TERMINAL_SIZE`. That is the only `resize_terminal` that the phone ever sends.

**Decided after the check of A717 (the lead, 16 Nov).** (a) A zoom only scales the drawing: the font and the grid of the view change only with the size of the terminal itself, through the path of SwiftTerm that keeps the modes of the running program (a change of font would run a soft reset). A zoom, a rotation and the keyboard never touch the grid. (b) A notice of the host (for example, keys that were dropped) stays after a reset that comes with it, until the owner types or taps it. (c) A tab shows its own terminal: keys and "Fit to this phone" go to the terminal that is on screen. (d) A link of a terminal asks first, through `SafeLink`; a clipboard write and a title of the terminal are ignored. (e) The bars lie over the terminal and its lines do not move, and the cursor stays in view above the keyboard.

### 11.4 The Mac takes its size back when the owner uses it

`TerminalSizeRule` (card A711, `BastionKit/Terminal/TerminalSizeRule.swift`, pure, no clock) holds, for one terminal view of the Mac: `fitted` (the size that the frame of the view fits), `host` (the last size that the host told), `sent` (the sizes that this Mac sent whose `terminal_upserted` has not come back, oldest first), and `yielded`.

```swift
public struct TerminalSizeRule: Equatable, Sendable {
    public struct Size: Equatable, Sendable { public var cols: Int; public var rows: Int }
    public init(fitted: Size)
    public private(set) var yielded: Bool
    /// The owner changed the frame of the view. The size to send, or nil.
    public mutating func frameChanged(fitted: Size) -> Size?
    /// The owner typed a key into the view or clicked into it. The size to send, or nil.
    public mutating func ownerUsed() -> Size?
    /// The stream became current (CONTRACTS.md 12). The size to send, or nil.
    public mutating func becameCurrent() -> Size?
    /// A `terminal_upserted`, or the size of a reset. True: the view must take `size`.
    public mutating func hostSize(_ size: Size) -> Bool
}
```

| Step | Rule |
|---|---|
| `hostSize(s)`, `s` is in `sent` | `s` and every older entry leave `sent`; `host` = `s`. When `s` equals `fitted`, `yielded` becomes false: the Mac's own size is the one in effect again. False |
| `hostSize(s)`, `s` is `fitted` | `host` = `s`; `yielded` becomes false. False |
| `hostSize(s)`, else | `host` = `s`; `yielded` becomes true. True: the view takes `s` and shows at its bottom "Sized by another device. Click to fit." (changed below: see 11.4, "Decided after the check of A713") |
| `frameChanged(f)` | `fitted` = `f`. When `yielded`, or `f` is not `host`: send `f`, `yielded` becomes false |
| `ownerUsed()` | When `yielded`, or `fitted` is not `host`: send `fitted`, `yielded` becomes false |
| `becameCurrent()` | `sent` is emptied (a new connection). Send `fitted` only when not `yielded` and `fitted` is not `host` |

"Send" adds the size to `sent` and returns it; a size equal to `host` is never sent (the host would publish nothing, and the entry would never leave). A change of the grid that the app makes itself, when the view takes the size of the host or of a reset, is not `frameChanged`: `SwiftTermSurface` (card A714) does not call `onResize` for a `sizeChanged` that comes inside its own call of `resize(cols:rows:)`. The click into the view and the banner are A714's (`BastionMacUI/Terminal/`, `BastionMacUI/Tabs/TerminalTabs.swift`); `AppModel` asks the rule and sends (card A713).

So the phone keeps the size that it chose until the owner works on the Mac again, and typing on the phone changes nothing.


**Decided after the review of A711 (the lead, 15 Nov).** A reviewer played the table against a model of the whole system (a host, one or two Macs, a phone): about 5 runs in 100 ended with a view that showed a size that the terminal did not have, with no banner. Four changes close it (0 stuck runs in 120,000), and they win over the rows above where they differ:

1. Every place that compares with the size of the host ("a size that equals the host's size is never sent", and the conditions of `frameChanged`, `ownerUsed` and `becameCurrent`) compares with the size that the host will have once the sizes on their way are applied: the last entry of `sent`, or `host` when `sent` is empty.
2. In the row "`hostSize(s)`, `s` is in `sent`": when `yielded` stays true after the row, the answer is true, and the view takes `s`.
3. `fitted` is kept within `MIN_TERMINAL_SIZE` and `MAX_TERMINAL_SIZE` by the rule itself: a frame outside them counts as the nearest size inside.
4. When `yielded` goes from true to false, the view takes the grid of its own frame again (`fitted`): the cards of the Mac's terminal view (A714) and of its wiring (A713) do that step.

**Decided after the check of A713 (the lead, 16 Nov).** (a) The banner "Sized by another device. Click to fit." sits over the top of the terminal (a pill, centered, 8 points below the top edge), not at its bottom: when the grid of the phone is taller than the view, the Mac keeps the row of the cursor in view below the banner. (b) The sizes on their way (`sent`) survive a reset and a reconnect of the same connection; on a new connection they are gone, unless their commands still wait. (c) When the `host` stream shows another epoch (the engine was started again, and may come back at older sizes), the rule of each of its terminals starts again, its banner goes, and the next size counts as known, as at a first watch: with one viewer no banner ever shows. (d) At a first watch the Mac sends its own size, as it always did. (e) A test written before any change holds what the Mac does with one viewer (a first watch, a reconnect, a reset, a window resize, a tab switch).

### 11.5 Tests

| Test | Card | Checks |
|---|---|---|
| `e712_two_viewers_get_every_byte` | S1 | Two connections watch one terminal; both get every byte of the log, in order |
| `e712_resize_reaches_the_other_viewer` | S1 | A resize from one connection gives the other a `terminal_upserted` with the new size; two resizes at once end with one of the two sizes, and the PTY has that size |
| `a711_sizeRule` | A711 | The table of 11.4, case by case |
| `a711_burstDoesNotYield` | A711 | Three sizes sent, then their three upserts in order: never `yielded` |
| `a714_appResizeIsNotAFrameChange` | A714 | The surface takes a host size: `onResize` is not called; a frame change: it is |
| `a714_bannerClickFits` | A714 | The banner shows when told; a click calls the handler of "owner used" once |
| `a717_phoneNeverResizesByItself` | A717 | The terminal model of the phone on a recording transport: a reset, an upsert with another size, input, a reconnect: no `resize_terminal`; "Fit to this phone": exactly one, with the size of 11.3 |
| `a713_yieldedViewKeepsTheHostSize` | A713 | The Mac app with a fake host: an upsert from another device, then a reconnect: no `resize_terminal`; then a key: one |

## 12. The store and the paths

### 12.1 Keyed devices: `devices.json`

The file of today (CONTRACTS.md 9.1, `engine/net/src/devices.rs`), `version` still 1, under the same lock. A keyed device is one more entry, with four keys that a token device does not have:

```json
{"device_id":"<id>","name":"Marc's iPhone","token_sha256":"","revoked":false,
 "kind":"phone","public_key":"04<128 hex>","paired_ms":1794400000000,"approved_by":"<device id>"}
```

- `token_sha256` is empty: no token matches it (a digest has 64 characters), so a keyed device can never pass the token check.
- A token device of today is unchanged: nothing to do for the owner, no migration. An engine or a tool of an older build reads the new file (serde ignores unknown keys), and a keyed device cannot connect to it. **But an older build that writes the file** (a rollback, or an old `bastion token new` or `token revoke`) writes back its own four fields only, and so drops `kind`, `public_key`, `paired_ms` and `approved_by`: every phone then gets `UNKNOWN_DEVICE` and must pair again. Never run an older tool against a root of part 7.
- `bastion token new --device <id>` of a keyed device replaces it with a token device, as `issue` replaces any device today.
- New in `DeviceStore` (E704): `list() -> Result<Vec<DeviceEntry>, EngineError>` (for `token list`; a file that does not parse is an error, never an empty list), `is_keyed(device_id) -> bool`, `key_of(device_id) -> Option<…>` (for 3.2), `store_paired(…)` (for 4.5).
- Why this file: the handshake reads it at every connection already; `bastion token revoke` and `token list` work on it with no engine; and revoking a phone is the same act as revoking a Mac.

### 12.2 Push rows: the SQLite store, migration `0007_part7.sql`

```sql
CREATE TABLE push_target (
  device_id   TEXT PRIMARY KEY,
  token       TEXT NOT NULL,
  environment TEXT NOT NULL CHECK (environment IN ('sandbox', 'production')),
  topic       TEXT NOT NULL,
  updated_ms  INTEGER NOT NULL
);
```

Why SQLite: the upper engine sends the pushes and owns that store; iOS can change a token at any time, and such a write must not take the lock that the tool shares; the tool never needs it. S1 writes the file and adds it at the end of `MIGRATIONS`, in the order of the merges (CONTRACTS-4.md W1). At each start the engine removes the rows of devices that are revoked or not in `devices.json` (`forget_push_of_revoked`, card E707b).

### 12.3 In memory only

The offer, the kept outcomes and the listen addresses (`PairBook`, `engine/net/src/pairing.rs`, card E714, held in a private `Arc` of `DeviceStore`; it takes the `&Registry` at each call that publishes, and expires lazily and by one task, 3.1), the loaded host key (`host_key_slot`, 3.1), and the presence of each connection (E707b). Why not on disk: an offer lives minutes and holds a secret that must not outlive it. A restart of the engine forgets the offer and the presence: the phone's redial gets `PAIR_REFUSED`, and its keyed `hello` of `finishing` ends the pairing either way (4.6): `welcome` when the device was stored, a signed `UNKNOWN_DEVICE` (row 11) when not. The Mac sheet says "This code no longer works." (4.5). The next `set_presence` comes with the next connection.

### 12.4 Paths

```
<root>/state/host_key.p8               the host key, mode 0600 (3.1)
<root>/state/devices.json              token devices and keyed devices (12.1)
<root>/state/apns_key.p8               the key of Apple, mode 0600 (7.5)
<root>/state/apns.json                 its key ID and team ID, mode 0600 (7.5)
the SQLite store of CONTRACTS-2.md     also `push_target` (12.2)
phone: <container>/Library/Application Support/Bastion/hosts.json      the host records (9.2)
phone: <container>/Library/Application Support/Bastion/pairing.json    the request that waits (9.2)
phone: Keychain, service com.marclamy.bastion.keys, account <host record id> or <record id>.new    the device keys (3.5)
```

## 13. Security

| Who | Can | Cannot, and what stops it |
|---|---|---|
| Another device of the tailnet (another user, or a tagged device) | As a client: nothing. As a server: answer a phone that dials it (a typed name that resolves to it, or a link that someone gave the owner), and read its `pair_request` | Reach the host: HTTP 403 before a frame (4.1). Pass for the Mac that shows the code: it cannot make the pending proof without the code (4.6, row 7). Learn the code from the request: a search of 2^60 pair keys takes far longer than the phone waits (`HANDSHAKE_TIMEOUT`) and than the offer lives. Steer the owner with its own text: the phone shows nothing of a peer that is not proven (2.5) |
| Another device of the owner's own tailnet and user (a laptop of his, a machine he lent), that does not see the Mac's screen | Ask with a guessed code; send `pair_request` with no offer | Be the asker: it needs the code. Wrong proofs count at most `PAIR_TRIES_PER_PEER_MAX` for each address, and `PAIR_TRIES_MAX` end the offer (4.3 step 8), so its counted guesses are few; past them it may go on guessing, one socket per guess, which over the life of an offer gives a chance far below 2^-30; when several addresses count `PAIR_TRIES_MAX`, the Mac says "Someone tried wrong codes". From one device it cannot end an offer by wrong tries. Tell "no offer" from "wrong code": one answer and one time (4.3 steps 7 and 8). Take an offer from the phone: an offer with an asker takes no other claim (4.3 step 7). Be allowed without the owner's click on an approver |
| The same device, while it can read the Mac's screen during the minutes of the offer | **Left, when it asks and the owner never types or scans.** Ask first with the code that it read, and become the asker. **Left, with a link to its own address:** pose as a host of its own toward the phone (see the last list) | It is shown, before "Allow": the sheet names its device name and "from the Tailscale device <machine>", and says "Allow only if this is your phone and you just typed or scanned the code." Only "Deny" stops it. When the owner's phone then asks with the same code, the offer ends as `CONTESTED` (4.3 step 7) and the Mac says "Two devices used this code" |
| A machine that took the address of the host, or a node that a typed name resolves to | See the `pair_request` or a keyed `hello`; send any unsigned frame | Pair the phone: no pending proof without the code. Pass for the host to a paired phone: no host proof without the host key (3.2). Stop a phone for good: every frame that is not proven is a retry (4.6, 3.2), except a forged `reject` `UPDATE_REQUIRED` before `key_challenge`, which stops a paired connection until "Try again" (row 5 or 24) |
| A machine in the middle that relays to the real host (a link or a typed address that points to it) | Relay a pairing or a keyed handshake frame for frame | Pass the address rule: the host signs (`key_challenge`) or proves (`pair_pending`) its own tailnet addresses, the phone goes on only when it dialed one of them (4.6, 3.2), and on a tailnet a packet to an address reaches only the node that owns it. The record keeps the address that passed, so later connections go straight to the host. With the code (screen sight), it can pose as a host of its own, never relay: the device proof holds the host key that the phone pinned (3.3), so the real host refuses a proof made for another key. Use a relayed `pair_request` of its own: the request proof binds the device key, name and kind, and a claim belongs to one device key |
| A process on the host node at another port, or a machine in the WireGuard path of Tailscale | **Accepted in part 7.** Relay after the address rule, and send its own frames after `welcome`: the handshake proves the two ends, not the frames that follow | Nothing in part 7: there is no TLS on the tailnet carrier; the relay of part 8 brings TLS. A process on the host is the row "A process of the owner's user" |
| Someone who saw a `pair_request` (WireGuard hides it in transit, but any node that the phone dials gets it: a mistyped address, or a name that the phone's resolver answers wrongly) | Send it again to the host while the offer lives | Get anything: the `pair_pending` and `pair_result` that it gets back are bound to the phone's key and nonces, and the keyed `hello` needs the private key. Sent before the phone's own request reaches the host, it makes the phone's claim the asker with its own machine name; the phone shows row 7 ("Start over") and the code is spent; the owner makes a new one. Sent later, it takes the waiting socket from the phone, which redials and takes it back (4.3 step 5): a nuisance only. **The typed path trusts the phone's resolver** (5.2 step 3): a short name that a search domain sends to another node gives that node only this row |
| A stolen phone | While unlocked, everything the app can do, until revoked. Locked, after its first unlock: the device keys work (3.5), so the app connects while it runs and "Deny" works from the locked screen; it reads only what the app already holds. "Allow" needs the unlock (7.6). After `bastion token revoke`, an open connection stays open until it ends (3.4); a restart of the engine ends it | Copy its key to another device: the Secure Enclave, or "this device only" in the Keychain. Connect after `bastion token revoke`: `REVOKED` (3.4). Approve another device or make an offer: a keyed device is not an approver (4.5). Also remove it from the tailnet (ARCHITECTURE.md 11) |
| A hostile link or QR code (a message, a web page shown on the Mac, a print beside it) to a host of the attacker | **Left.** Pair the phone with the attacker's own host, which knows the code of its own link: the phone then shows that host's content as a host record, and what the owner types there goes to the attacker | Touch the real host: nothing reaches it. The guard is the screen of 5.2 step 4: a link never starts a pairing by itself, whether it comes from outside the app or from the app's own scanner, and the screen asks "Continue only if your Mac shows the code … right now." |
| A web page | Nothing | The `Origin` rule (CONTRACTS.md 11.1) |
| A process of the owner's user on the host (an agent after a prompt injection) | What CONTRACTS-4.md 15 says, and also: `bastion pair new` on the local socket (it is the device `cli`), then ask with that code by dialing the host's own tailnet address (whois names the owner), then `bastion pair allow`, and so pair a device of its own; read the host key file and pose as the host to a phone; set or remove the push key; see the push tokens in the store | Nothing stops it: ARCHITECTURE.md 11 accepts "full control" for such a process |
| A notification that lies (a push or a local notification that someone else made) | Show text | Allow an approval by itself: a push has no "Allow"; "Allow" on a local notification needs the unlock and a press; the answer goes only to the host record whose `firstHostID` is in the payload, over a keyed connection that proves that host (3.2). A payload with an unknown host or chat changes nothing. A lying "Deny" denies one request of a known chat: that harms nothing |
| Apple | See the workspace name, a tool name, the host and chat IDs, and when | See a command, a prompt, a chat title, chat text or an output (7.3) |

**What the code stops, and what is left** (decision D57):

- A machine that poses as the host, a machine in the middle, and a second device that asks at the same moment do not know the code. The first cannot make the pending proof, the second fails the address rule, the third cannot make the request proof, and an offer serves one device. A second device that does know the code ends the offer (`CONTESTED`).
- 60 bits cannot be searched in the minutes that a code lives, online (a few tries, then the offer ends) or offline (2^60 HMACs), and a code serves once: after the first good proof it lets nobody else in.
- **Left:** someone who reads the Mac's screen during those minutes and is a device of the owner's own tailnet and user. (1) When it asks and the owner's phone never does, the sheet shows a Tailscale device that is not his phone, and he must click "Deny". (2) With a link to its own address that the owner accepts on the confirm screen (the code on it is the one his Mac shows), it can relay the pairing, so the real host stores the phone's key (the sheet names the attacker's Tailscale device, the one sign before "Allow"), while the phone pins the key of the attacker's machine. From then on the phone talks only to that machine, which can pose as a host of its own but never relay to the real host (3.3). The real host is left with a device that nobody can use: `bastion token list` shows it, with the time of the pairing, and `bastion token revoke <device_id>` removes its use (3.4).
- **Left:** a hostile link or QR code that pairs the phone with a host of the attacker: the phone then shows that host's content; the real host is not touched; the confirm screen with the code is the guard.

**Accepted in part 7:** an agent on the host can pair a device of its own (row "A process"); a relay in the path of Tailscale or on the host node can act after `welcome` (no TLS); a forged `UPDATE_REQUIRED` before `key_challenge` stops a connection until "Try again"; `name`, `machine` and the host name are shown to the owner as text with the escapes of CONTRACTS-4.md 14.4 rule 7.

## 14. Limits

The Rust names go into `engine/core/src/limits.rs`, except the two versions, which stay beside today's `PROTOCOL_VERSION` in `engine/protocol/src/lib.rs`. The Swift names go into `Limits.swift` in lower camel case (`pairOfferTTL`, `phoneBackgroundKeep`). "Engine only" is a Rust name only, "client only" a Swift name only. All are the writer's, with the reason given, except the three that say "the lead's number".

| Name | Value | What | Why |
|---|---|---|---|
| `PROTOCOL_VERSION` | 2 | The highest version that this build speaks | Section 2 |
| `PROTOCOL_VERSION_MIN` | 1 | The lowest | The version before the current one (2.1) |
| `AUTH_NONCE_BYTES` | 32 | A nonce of 3.2 and 4.3 | 256 random bits never repeat |
| `P256_PUBLIC_KEY_BYTES` | 65 | A public key, SEC1 uncompressed | The form that `ring` and CryptoKit (`x963Representation`) both read |
| `P256_SIGNATURE_BYTES` | 64 | A signature, `r ‖ s` | The fixed form of both |
| `PAIR_PROOF_BYTES` | 32 | An HMAC-SHA256 of 3.3 | The full output of HMAC-SHA256; nothing is gained by cutting it |
| `PAIR_CODE_CHARS` | 12 | Characters of a code, 5 bits each: 60 random bits | The lead's number: 60 bits cannot be searched while an offer lives (section 13), and 12 characters in three groups are typed in a few seconds |
| `PAIR_OFFER_TTL` | 600 seconds | The life of an offer; also how long a kept outcome lives after the end of its offer (4.4), and the longest time that a phone waits (4.6) | The lead's number: time to walk to the phone, type, and walk back to the Mac |
| `PAIR_TRIES_MAX` | 5 | Proofs that do not hold before an offer ends (4.3 step 8) (engine only) | The lead's number: a person who mistypes gets tries; a search gets 5 in 2^60 |
| `PAIR_TRIES_PER_PEER_MAX` | 2 | Failed tries of one peer address that count on one offer (4.3 step 8) (engine only) | A tailnet node has two addresses (IPv4 and IPv6), so one device counts at most 4, below `PAIR_TRIES_MAX`; a stale phone spends at most 2; a try past the limit is still checked, so a person who mistyped twice still gets in with the right code |
| `PAIR_ADDRESSES_MAX` | 8 | Addresses in `pair_pending` and `key_challenge` | A tailnet node has one IPv4 and one IPv6 address; room for more, and the count fits the 1 byte of 3.3 |
| `PAIR_LINK_MAX_BYTES` | 1,024 | A pair link | Holds an IPv6 host and a name of `DEVICE_NAME_MAX` emoji, percent-encoded (about 600 bytes), and still fits a QR code of level M that a phone reads from across a desk |
| `DEVICE_NAME_MAX` | 40 characters | The name of a request, the host name in `pair_pending` and in a link | Exists (CONTRACTS-4.md 16): one name for people for a device |
| `PUSH_TOKEN_MAX_CHARS` | 200 | A push token in hex (engine only) | Apple's tokens are 32 bytes today and Apple says they can grow |
| `PUSH_TOPIC_MAX` | 100 characters | `RegisterPush.topic` (engine only) | A bundle ID |
| `PUSH_TITLE_MAX` | 60 characters | The title of a push (engine only) | One line on a locked screen |
| `PUSH_BODY_MAX` | 120 characters | The body of a push (engine only) | Two lines on a locked screen |
| `APNS_PAYLOAD_MAX_BYTES` | 4,096 | The body of one push (engine only) | Apple's limit for an alert |
| `APNS_TOKEN_REFRESH` | 3,000 seconds | The token of Apple is made again after this (engine only) | Apple refuses one older than an hour, and one made again sooner than 20 minutes |
| `APNS_TIMEOUT` | 10 seconds | One run of `curl` to Apple, as its `--max-time` (engine only) | Apple answers in well under a second |
| `PUSH_EXPIRY` | 3,600 seconds | `apns-expiration`: Apple drops a push it could not deliver by then (engine only) | Older news of a chat is of no use; the app shows the state |
| `PRESENCE_IDLE` | 120 seconds | No input on the Mac this long: its presence is not active (client only) | Long enough to read an answer; short enough that the phone gets the push of a chat he left on the Mac (7.4) |
| `PHONE_BACKGROUND_KEEP` | 20 seconds | The connection lives on after the app goes to the background (client only) | iOS gives a background task about 30 seconds |
| `NOTIFY_ACTION_WAIT` | 25 seconds | The wait for `done` after "Allow" or "Deny" on a notification (client only) | Below the time that iOS gives to an action |
| `NOTIFY_APPROVAL_WAIT` | 5 seconds | The phone watches a chat this long to learn its approval before it posts (client only) | A `session:` reset comes in well under a second; a notification must not wait long |
| `NOTIFY_APPROVAL_TEXT_MAX` | 160 characters | The body "<tool_name>: <text>" of a local notification of an approval (7.2) (client only) | About four lines of an expanded notification: enough to read a command before "Allow"; a longer one gets "Deny" alone |
| `TERMINAL_ZOOM_MAX` | 4 | The largest zoom of a terminal on the phone (client only) | An 80-column terminal at 4 shows 20 columns, as large as a phone needs |
| `PHONE_TERMINAL_FIT_FONT` | 11 points | The font size that "Fit to this phone" sizes for (client only) | The smallest monospaced size that reads well on a phone |
| `PORT_STABLE` | 7433 | The port of the stable engine, used by the phone when a typed name or a link has no port (5.2) | Exists as a Rust name (CONTRACTS.md); the Swift name `portStable` is new in part 7, with the same value |

Reused with no change: `HANDSHAKE_TIMEOUT`, `MAX_HELLO_BYTES`, `PING_INTERVAL`, `PING_TIMEOUT`, `NOTIFY_MIN_GAP` (an engine name too: it exists in `limits.rs`), `DEVICE_CARD_ARM`, `APPROVAL_CHOICES_MAX`, `MIN_TERMINAL_SIZE`, `MAX_TERMINAL_SIZE`.

**Test ports.** The tests of part 7 take a port that the system picks. The one fixed port is 49000: the loopback host of card E711 for the Simulator (16.1), and its fallback 49001 when 49000 is taken. Part 7 uses no other port from 49000 to 49099.

## 15. The cards and the shared changes

### 15.1 The cards

Writer: "lead" for the hard and security parts, "builder" for the rest, "screens" for a view. Each file has exactly one owner card; no card is planned above about 400 lines of diff. `BastionKit/` is `apple/BastionKit/Sources/BastionKit/`, `BastionMacUI/` is `apple/MacApp/Sources/BastionMacUI/`, `BastionPhoneUI/` is `apple/PhoneApp/Sources/BastionPhoneUI/`.

**Who writes the acceptance tests.** For most cards, S1 writes them, failing, in the test folder of the crate or package of the card, and the card makes them pass without changing them (AGENTS.md rule 3). Six cards write their acceptance tests themselves, under the names of this table, because the test is the work: **E701, E709, E711, E713, A712 and A718**. S1 writes none for them, and they are not in `tasks/xfail.txt`. Each card adds its own unit tests with its prefix.

**Files after S1.** A file that S1 makes as a skeleton belongs, after S1, to the card named here. A file that S1 writes in full belongs to the lead after S1: `engine/net/src/version.rs`, `conn.rs`, `client.rs`, `engine/net/src/lib.rs`, `engine/work/src/lib.rs`, `engine/cli/src/lib.rs`, `engine/work/src/engine.rs`, `engine/store/src/lib.rs`, `engine/cli/src/bin/bastion.rs`, `engine/cli/src/bin/bastiond.rs`, `BastionKit/Connection/Connection.swift`, `BastionKit/Stores/HostStore.swift`, `BastionKit/Transport/Transport.swift`, `BastionKit/Connection/DeviceCommands.swift`, `BastionKit/Hosts/HostRecord.swift`. A card that needs one of them changed stops and says so. A schema change of another part after E701 that needs `version.rs` (2.1 rule 5) is made there by the lead. **The files of A701** pass to the cards that the table names, by the list that the lead gave (A701 is not merged on the branch of this contract, so the writer could not read them): `ChatScreen.swift` and `PhoneFlowText.swift` (the text of the chat: inline code and links) to A722; `PhoneParts.swift`, `PhoneRoot.swift`, `PhoneTheme.swift`, `PhoneWorkspaceOrder.swift` and `WorkspacesScreen.swift` to A708; `PhoneTerminalView.swift` and `TerminalScreen.swift` to A717; `SamplePhoneData.swift`, `Resources/Fixtures/` and `apple/PhoneApp/Sources/PhoneShots/main.swift` to A715. A view file of A701 with another name goes to the card of its screen. `apple/PhoneApp/UITests/NavigationUITests.swift` goes to A718 (the card of the Simulator tests), after S1 changed it. Nobody changes `apple/PhoneApp/Package.swift` or `Tests/BastionPhoneUITests/A701LookTests.swift`: they pass unchanged. A701's own extra tests pass unchanged too, except `a701_rootOpensTheScreenThatScreenNames`, which the lead changes in S1 (9.3, 15.2).

**The engine**

| ID | Card | Writer | Needs | Owns | Acceptance tests |
|---|---|---|---|---|---|
| E701 | Record the session of protocol 1, write `expected-client.json`, freeze the schema (6.1, 6.2) | lead | nothing; merged before S1 | `engine/work/tests/e701_record.rs`, `engine/work/tests/support/record_claude.rs`, `tests/fixtures/protocol/v1/` | `e701_frozen`, `e701_session_is_complete` (written by the card) |
| E703 | The host key and its slot, the code and the pair key, every HMAC and signed input of 3.3 (3.1, 3.3) | lead | S1 | `engine/net/src/keys.rs` | `e703_vectors`, `e703_host_key_file`, `e703_bad_key_file_stops`, `e703_key_loads_on_first_use`, `e703_code_form` |
| E704 | Keyed devices in `devices.json`: entries, `list`, `is_keyed`, `key_of`, `store_paired` (12.1) | lead | S1 | `engine/net/src/devices.rs` (not the slot and book accessors of S1) | `e704_token_device_survives`, `e704_keyed_entry_round_trip`, `e704_list`, `e704_is_keyed` |
| E714 | The pairing book: the offer, the claim, the tries and the tries of each peer, a contested offer, the kept outcomes, expiry, the listen addresses, the publish with the given `&Registry` (4.2 to 4.4, 12.3) | lead | E703, E704 | `engine/net/src/pairing.rs` | `e714_offer_replaces`, `e714_claim_once`, `e714_wrong_proof_counts`, `e714_tries_end_offer`, `e714_tries_counted_per_peer`, `e714_claimed_offer_ignores_tries`, `e714_second_good_proof_contests`, `e714_redial_same_claim`, `e714_outcome_kept`, `e714_outcome_dropped_after_ttl`, `e714_lazy_expiry`, `e714_no_code_in_events` |
| E716 | `begin_pairing`, `end_pairing`, `answer_pair`, the link, the expiry task (4.2, 4.5) | lead | E714 | `engine/net/src/pair_answer.rs` | `e716_begin_needs_approver`, `e716_begin_without_listener_refused`, `e716_link_form`, `e716_allow_stores_then_answers`, `e716_allow_write_fails_is_internal`, `e716_deny`, `e716_end_pairing_cancels`, `e716_keyed_device_cannot_answer`, `e716_wrong_ids_not_found`, `e716_allow_is_atomic`, `e716_allow_needs_connected_asker` |
| E705 | The keyed handshake on the wire, with the addresses and signed rejects (3.2) | lead | E703, E704 | `engine/net/src/keyed.rs` | `e705_keyed_handshake`, `e705_challenge_holds_addresses`, `e705_replay_is_refused`, `e705_bad_signature_is_unknown`, `e705_proof_for_other_host_key_is_unknown`, `e705_bad_device_id_is_unknown`, `e705_revoked`, `e705_reject_is_signed`, `e705_keyed_on_local_refused` |
| E715 | Pairing on the wire (4.3, 4.4), `machine_name` of `TailscaleIdentity` (a cache of `(Instant, bool, String)`), and `TailscaleIdentity::with_program(program: String, user_id: i64)` for tests with a fake `tailscale` script | lead | E714, E716 | `engine/net/src/pair_wire.rs`, `engine/net/src/ws.rs` | `e715_pair_allow`, `e715_pair_deny`, `e715_redial_same_pending`, `e715_redial_after_allow_gets_result`, `e715_no_offer_and_wrong_proof_alike`, `e715_pending_proof_and_addresses`, `e715_pair_refused_on_local`, `e715_field_error_is_refused`, `e715_result_is_signed`, `e715_cancel_on_the_wire`, `e715_contested_cancels_asker`, `e715_machine_name_cached` |
| E706 | The tool: `token list` (`pair::token_list`), `pair`, `push key`, `push off`, the doctor check `host-key` (8.2) | builder | E704, E716, E717 | `engine/cli/src/pair.rs`, `engine/cli/src/doctor.rs` | `e706_pair_new_prints_link`, `e706_pair_allow_by_device_id`, `e706_allow_without_asker_fails`, `e706_token_list`, `e706_push_key_reads_file`, `e706_doctor_host_key` |
| E707a | The host dot and the push rule (7.1) | builder | S1 | `engine/work/src/push.rs` | `e707a_rule_vectors`, `e707a_first_state_pushes_nothing`, `e707a_failed_turn_is_error` |
| E707b | Push rows, `register_push`, `remove_push`, `set_presence`, the choice of devices (7.3, 7.4, 12.2) | builder | E707a, E704 | `engine/work/src/push_rows.rs`, `engine/store/src/push.rs` | `e707b_presence_blocks_push`, `e707b_active_device_gets_no_push`, `e707b_register_needs_keyed_device`, `e707b_revoked_rows_removed`, `e707b_payload_is_minimal` |
| E717 | `set_push_key` and the two key files of Apple (7.5) | builder | S1 | `engine/work/src/push_key.rs` | `e717_set_push_key_local_only`, `e717_key_files_mode`, `e717_bad_key_refused`, `e717_empty_key_removes` |
| E708 | The sender to Apple: ES256, `curl`, the answers, the fake (7.3) | lead | E707b, E717 | `engine/work/src/apns.rs`, `engine/work/tests/support/fake_apns.rs` | `e708_token_form`, `e708_config_quoting`, `e708_curl_sends_to_fake`, `e708_curl_gone_token_removes_row`, `e708_curl_expired_token_made_again`, `e708_curl_refused_key_stops` |
| E709 | The compatibility tests, engine side (6.3) | builder | E701, E710 | `engine/work/tests/e709_compat.rs` | `e709_old_client_to_new_host`, `e709_new_host_to_old_client` (written by the card) |
| E710 | `scripts/proto-compat.py` and its gate steps (6.4); merged alone as S3 | builder | E701 | `scripts/proto-compat.py`, the two steps of 6.4 in `scripts/gate.sh` | `e710_selftest` (a gate step) |
| E711 | A host on loopback for the Simulator, with its stand-in `claude` (16.1) | builder | E705, E715, E716 | `engine/cli/examples/p7_host.rs`, `engine/cli/examples/p7_claude.py`, `tests/fixtures/p7/`, `engine/cli/tests/e711_p7_host.rs` | `e711_loopback_host_pairs` (written by the card: `pair new`, then a pairing and a keyed connection from `bastion_net::client` with the keys of the vectors), `e711_stand_in_asks_for_bash` (a prompt to the example's chat gives one `approval_requested` for `Bash` with a `command`) |
| E713 | The session of protocol 2, frozen as `v2/` (6.3) | lead | every card | `engine/work/tests/e713_record.rs`, `tests/fixtures/protocol/v2/` | `e713_frozen`, `e713_session_is_complete` (written by the card) |

E702 (the version range) and E712 (the second viewer, engine side) are not cards: S1 writes them, and their tests `e702_choose_version`, `e702_reject_range_only_for_v2`, `e702_v1_host_stream_renumbers`, `e702_v1_gets_nothing_new`, `e712_two_viewers_get_every_byte` and `e712_resize_reaches_the_other_viewer` pass when S1 merges. Test support files of part 7 (`record_claude.rs`, `fake_apns.rs`) are included by `#[path]` from the test file that uses them; `engine/work/tests/support/mod.rs` does not change. The `e708_curl_` tests run `/usr/bin/curl`, which a builder's sandbox blocks, so inside the sandbox the gate leaves them out, as it leaves out the app bundle (S1); the lead's full gate runs them (decision D40).

**BastionKit and the Mac app**

| ID | Card | Writer | Needs | Owns | Acceptance tests |
|---|---|---|---|---|---|
| A702 | `DeviceKeys`: Keychain, Secure Enclave by trying, the memory fake, `promoteKey` after a crash (3.5) | lead | S1 | `BastionKit/Hosts/DeviceKeys.swift` | `a702_memoryKeysSign`, `a702_promoteKeyReplaces`, `a702_promoteKeyAfterCrash`, `a702_publicKeyIsX963`, `a702_storedFormRoundTrip` |
| A720 | `KeyProofs` (every input of 3.3, the pair key, the reading rule of 4.2), `PairLink`, `TailnetCheck` (3.3, 5.1, 5.2 step 0) | lead | S1 | `BastionKit/Hosts/KeyProofs.swift`, `BastionKit/Hosts/PairLink.swift`, `BastionKit/Transport/TailnetCheck.swift` | `a720_vectors`, `a720_readCode`, `a720_linkRoundTrip`, `a720_brokenLinks`, `a720_linkNameRule`, `a720_newerLink`, `a720_loopbackOnlyWhenAllowed`, `a720_localhostIsLoopback`, `a720_tailnetRanges`, `a720_tailnetOnlyOnUtun`, `a720_canonicalIPv6` |
| A723 | `PairingFile`: `pairing.json` (9.2), `ends_at` written once, the record (with the color from `colorFor`) and the key in the order of 4.7, the forgetting of a request (`forget` removes the file only when it still holds its own request, and the key of an account only when no newer request uses that account: card A707, round two) | lead | A702 | `BastionKit/Connection/PairingFile.swift` | `a723_fileRoundTrip`, `a723_endsAtWrittenOnce`, `a723_noCodeInFile`, `a723_recordSavedBeforePromote`, `a723_colorFromCaller`, `a723_crashAfterPromoteFinishes`, `a723_forgetRemovesKey` |
| A703 | `PairingSession`: the phone side of 4.3, the states of 4.6, the take-up at start, the rows of 5.3 as `PairingRow` values (no text) | lead | A702, A704, A720, A723 | `BastionKit/Connection/PairingSession.swift` | `a703_allow`, `a703_badPendingIsRow7`, `a703_longHostNameIsRow7`, `a703_addressNotListedIsRow7`, `a703_refusedIsRow6`, `a703_redialSamePending`, `a703_redialOtherPendingRetries`, `a703_badResultSignatureRedials`, `a703_rejectOnRedialFinishes`, `a703_finishingWelcomeIsPaired`, `a703_finishingUnknownIsRow11`, `a703_lastRoundIsRow12`, `a703_endsAtClampedAndKept`, `a703_cancelSendsCancel`, `a703_cancelWhileDialingCancelsOnHost`, `a703_cancelWhileRedialingCancelsOnHost`, `a703_allowedWhileCancelingIsPaired`, `a703_unknownOutcomeIsRow10`, `a703_rejectMessageNotShown`, `a703_oldHostIsTooOld`, `a703_forbidden`, `a703_failureKeepsRecord`, `a703_cancelFromRow12Forgets` |
| A704 | `KeyedHandshake` (3.2, device side), its `beforeDial`, `HostRow` | lead | A702, A720 | `BastionKit/Connection/KeyedHandshake.swift` | `a704_keyedHandshake`, `a704_proofHoldsHostKey`, `a704_otherHostKeyIsUnverified`, `a704_addressNotListedIsUnverified`, `a704_unverifiedKeepsDialing`, `a704_unsignedRejectRetries`, `a704_signedRejectCounts`, `a704_noKeyIsKeyMissing`, `a704_beforeDialNeedsTailnet`, `a704_loopbackSkipsTailnetCheck` |
| A711 | `TerminalSizeRule` (11.4) | builder | S1 | `BastionKit/Terminal/TerminalSizeRule.swift` | `a711_sizeRule`, `a711_burstDoesNotYield` |
| A712 | The compatibility tests, Swift side (6.3) | builder | E701, E710 | `apple/BastionKit/Tests/BastionKitTests/A712CompatTests.swift`, `apple/BastionKit/Tests/BastionKitTests/ReplayTransport.swift` | `a712_old_host_to_new_client`, `a712_new_client_to_old_host` (written by the card) |
| A706 | Mac: the sheet of 4.5 and "Add a phone" (views, QR code, the menu item, the Local engine text) (4.5, 5.1) | screens | S1 | `BastionMacUI/Pairing/`, `BastionMacUI/Hosts/HostChipMenu.swift` | `a706_codeShownInGroups`, `a706_askerSheet`, `a706_allowIsArmedLate`, `a706_notConnectedLine`, `a706_allowOffWhenNotConnected`, `a706_endedTexts`, `a706_localEngineExplains` |
| A714 | Mac: the terminal surface and tabs: no `onResize` for the app's own resize, the banner, the click (11.4) | screens | A711 | `BastionMacUI/Terminal/SwiftTermSurface.swift`, `BastionMacUI/Tabs/TerminalTabs.swift` | `a714_appResizeIsNotAFrameChange`, `a714_bannerClickFits` |
| A713 | Mac: `AppModel`: presence and idle (7.4), the size rule (11.4), "Add a phone" and its sheet wired (`begin_pairing`, `end_pairing`, `answer_pair`, only on the Mac of `created_by`, opened again at a connection that finds its own live offer), the texts of 2.2 | builder | A706, A714, A711, E707b, E716 | `BastionMacUI/AppModel.swift`, `BastionMacUI/Presence/` | `a713_presenceSent`, `a713_idleSendsInactive`, `a713_noPresenceOnV1`, `a713_yieldedViewKeepsTheHostSize`, `a713_updateTexts`, `a713_addPhoneBeginsPairing`, `a713_sheetCloseEndsPairing`, `a713_onlyCreatorShowsAsker`, `a713_reconnectOpensSheetOfOwnOffer` |

**The phone** (`apple/PhoneApp`)

| ID | Card | Writer | Needs | Owns | Acceptance tests |
|---|---|---|---|---|---|
| A707 | `PhoneModel`: one connection for each record, `add`, the folding of the streams, watch and unwatch, the take-up of `pairing.json` (9.3, 4.6) | builder | A701, A703, A704 | `BastionPhoneUI/Model/PhoneModel.swift` | `a707_foldsWorkspaces`, `a707_watchChatSubscribes`, `a707_unwatchUnsubscribes`, `a707_oneConnectionPerRecord`, `a707_addStartsConnection`, `a707_pairingTakenUpFirst`, `a707_colorForReachesPairing` |
| A721 | The life of the app, presence, the folder (9.2, 10) | builder | A707, A723 | `BastionPhoneUI/Model/AppLife.swift`, `BastionPhoneUI/Model/PhoneFolder.swift` | `a721_backgroundStopsAfterKeep`, `a721_presenceWhenActive`, `a721_presenceKeptUntilStop`, `a721_folderNotInBackup`, `a721_noRestartWhenRejected`, `a721_pairingClosesInBackground` |
| A715 | `FixtureHost`, the sample data, `PhoneShots` (9.3) | builder | A707 | `BastionPhoneUI/Model/FixtureHost.swift`, `BastionPhoneUI/SamplePhoneData.swift`, `BastionPhoneUI/Resources/Fixtures/`, `apple/PhoneApp/Sources/PhoneShots/main.swift` | `a715_fixtureRunsTheRealPath`, `a715_fixtureIsKeyed` |
| A716 | `ApprovalButtons` (9.1) | screens | A707 | `BastionPhoneUI/Chat/ApprovalButtons.swift` | `a716_choicesInOrder`, `a716_optionsInOrder`, `a716_unknownAnswersOnMac`, `a716_offWhileCatchingUp` |
| A709 | The pairing screens: the first screen, the typed fields, the link screen, waiting, "Pair again", the texts of 5.3 (5.2, 5.3) | screens | A703, A707 | `BastionPhoneUI/Pairing/` (with `PairingTexts.swift`) | `a709_textsOfEveryRow`, `a709_linkAsksFirst`, `a709_scannerAsksFirst`, `a709_codeFieldReadingRule`, `a709_nameRuleWhileTyping`, `a709_pairAgainFillsAddress`, `a709_pairAgainOtherHostAsks`, `a709_noForbiddenWords`, `a709_cancelAfterRequestCancels`, `a709_pairedCallsAdd`, `a709_keepRowsHaveCancel` |
| A708 | The workspaces and the routing: `PhoneRoot`, `onOpenURL`, the live start and `--fixture`, the rows on a paired host, the bars (`CatchingUpBar`), the values of the chat and terminal screens, the machine colors (`PhoneTheme.nextFreeColor`) (9.1, 9.3, 10) | screens | A709, A715, A721 | `BastionPhoneUI/PhoneRoot.swift`, `BastionPhoneUI/WorkspacesScreen.swift`, `BastionPhoneUI/PhoneWorkspaceOrder.swift`, `BastionPhoneUI/PhoneParts.swift`, `BastionPhoneUI/PhoneTheme.swift` | `a708_workspacesFromStores`, `a708_noRecordOpensPairing`, `a708_openURLOpensLinkScreen`, `a708_pairedHostRows`, `a708_catchingUpBar`, `a708_nextFreeColor`, `a708_fixtureArgumentShowsSample` |
| A722 | The chat screen: read, send, stop, the text of the chat, safe links (9.1, 9.4) | screens | A708, A715, A716 | `BastionPhoneUI/ChatScreen.swift`, `BastionPhoneUI/PhoneFlowText.swift`, `BastionPhoneUI/Chat/SafeLink.swift` | `a722_chatSendsPrompt`, `a722_stopSendsInterrupt`, `a722_onlySafeLinksOpen`, `a722_sendOffWhileCatchingUp` |
| A717 | The terminal of the phone: model, scale, zoom, "Fit to this phone" (11.3) | builder | A707, A708, A711 | `BastionPhoneUI/TerminalScreen.swift`, `BastionPhoneUI/PhoneTerminalView.swift`, `BastionPhoneUI/PhoneTerminalModel.swift` | `a717_phoneNeverResizesByItself`, `a717_fitSendsOne`, `a717_zoomBounds` |
| A710 | Local notifications, the approval watch, the one delegate and its actions, `PushPayload` (7.1, 7.2, 7.6) | builder | A707 | `BastionPhoneUI/Notify/LocalNotifier.swift`, `BastionPhoneUI/Notify/ApprovalWatch.swift`, `BastionKit/Notify/PushPayload.swift` | `a710_approvalAfterWatch`, `a710_bodyShowsCommand`, `a710_denyOnlyWhenCut`, `a710_noButtonsWhenNotKnown`, `a710_textCutAndClean`, `a710_noFinishedForUnwatched`, `a710_noCallWithoutBundle`, `a710_allowSendsAnswer`, `a710_denyActionSendsDeny`, `a710_payloadParse` |
| A719 | Push on the phone: register and remove the token, the fixture of a push (7.3) | builder | A710 | `BastionPhoneUI/Notify/PushHandler.swift`, `tests/fixtures/push/approval.apns` | `a719_registerOnlyWhenEnabled`, `a719_removeWhenOff`, `a719_apnsFixtureParses` |
| A725 | A host newer than this app: `NewerHosts`, the banner of each host on the phone and the Mac, the line of an approval with an unknown option (2.6) | lead | A707, A716, A713 | `BastionKit/Connection/NewerHosts.swift`, `BastionMacUI/Dock/DockNewerHost.swift` | `a725_unknownValueShowsTheBannerOnce`, `a725_aRecordedEngineSessionShowsNoBanner`, `a725_aNewerHostShowsItsBannerUntilClosed`, `a725_anApprovalWithAnUnknownOptionSaysSo` |
| A718 | The app bundle, the Simulator UI tests, and the scripts of 16.1 (9.3, 16.1) | builder | A708, A709, A710, A717, A719, A722, E711 | `apple/PhoneApp/App/`, `apple/PhoneApp/project.yml`, `apple/PhoneApp/Info.plist`, `apple/PhoneApp/SimTests/`, `apple/PhoneApp/UITests/A718*.swift`, `apple/PhoneApp/UITests/NavigationUITests.swift` (after S1), `tests/p7/` | `a718_simAsksWithLink`, `a718_simWaitsForAllow`, `a718_simTypesCode`, `a718_simShowsWorkspaces`, `a718_simKeyKeptAcrossLaunch`, `a718_simLocalApprovalNotification`, `a718_simPushDeny` (XCUITest methods `test_a718_sim…`, named here without `test_`, in the class `A718SimTests` of the target `BastionPhoneUITests`, written by the card, run by `tests/p7/done-*.sh`, 16.1) |

The new BastionKit files of A702 to A704, A710 (`PushPayload.swift`), A711, A720 and A723 are not used by the Mac app until A713 (A711) or never (the rest), so they are not shared changes. The order, with at most two agents at a time: E701; then S1 and S3; then the engine cards and the BastionKit cards (steps 3 and 4 of the owner); then, after the owner saw the look, the phone cards, the Mac cards, E711, A718 and E713 (step 5). A707 comes before A715, A716, A721 and A717; A709 before A708; A708 before A722 and A717. The order of the phone cards as built, checked test by test by the skeleton S7e: (A707, A709), then (A721, A715), then (A716, A708), then (A722, A717), then A710 and A719, then A718. The skeleton S7e wrote the acceptance tests of A707, A708, A709, A715, A716, A717, A721 and A722. Four cards write their own acceptance tests under the names of the tables, with an Opus check after, because no skeleton holds them: A710, A719, A714 and the rest of A713 (its part "Add a phone" is merged as card A713a). A718 adds its Simulator tests to the two targets that exist (`UITests/`, target `BastionPhoneUITests`, and `SimTests/`, target `BastionPhoneSimTests`), and finds the pairing screens by the identifiers `pairing.*` of A709; the `xcodebuild` lines of 16.1 name the target where each test is.

### 15.2 The shared changes

The owner's rule: a change of a shared file goes to `main` first, alone, as a small pull request, before the cards that need it. E701 goes first of all (it records the code of today, so nothing of part 7 may be in `main` before it). Then four shared changes:

| Change | By | Holds | Before |
|---|---|---|---|
| S1, the skeleton of part 7 | lead | See below | Every card but E701 |
| S3, the check of the schema | card E710, merged alone | `scripts/proto-compat.py`; in `scripts/gate.sh`, the steps `e710_selftest` and `breaking` beside the golden frames | E709, A712 |
| S4, the Mac app | cards A706, A714 and A713, merged together as one pull request after A713 | Their files of 15.1 | Done when 16.1 |
| S5, the second freeze | the lead, with E713 | In `scripts/gate.sh`, `breaking` against `tests/fixtures/protocol/v2/bastion.proto` too (6.4) | The end of part 7 |

**S1 keeps the token path working.** After S1 every test of today passes (with the changes listed below), `bastiond` starts, the Mac app and the tool connect. `not_built` sits only behind the keyed branch, the pairing branch and the seven new commands, which no client of today sends. A deployed S1 host that gets a `pair_request` or a keyed `hello` before E715 or E705 reaches `not_built`, which panics the task of that connection: the socket closes, and the phone shows row 1. A hook that is on the path of every connection or of every start has an S1 body that does nothing, never `not_built`: `keys::load_at_start` (`Ok(())`), `push::start` (returns), `push_rows::connection_closed` (returns), `push_rows::forget_push_of_revoked` (`Ok(())`), `PairBook::set_addresses` (keeps the list). The card that owns the file replaces each. **Deploy S1 to every host before a Mac app built after it is installed**: from S1 on, a Mac app or a `bastion` built from `main` sends `hello` of protocol 2, which a host of today refuses (2.1 rule 3); the Mac app then shows its update text of today until the host has S1 (the texts of 2.2 are A713's, and come with S4).

**S1 holds**, in one pull request:

- `proto/bastion/v1/bastion.proto` (card C7) and `bastion.pb.swift` made again by `scripts/gen-proto-swift.sh`. The golden frames do not change.
- This file, and the lines of 15.3 in `CONTRACTS.md`, in `CONTRACTS-6.md` 8, and the note in `ARCHITECTURE.md` 5.2.
- Section 14 in `engine/core/src/limits.rs`, `engine/protocol/src/lib.rs` and `Limits.swift` (with `portStable`).
- `ring` as a dependency of the workspace (0.17.14, the version that `rustls` already pulls into the lock), of `engine/net/Cargo.toml` and of `engine/work/Cargo.toml`. The workspace `tokio` already has `process` and `net`. The lock changes only in its lists of dependencies.
- **The engine, written in full**: `engine/net/src/version.rs` (the range of 2.2, the reject with its range, the `host` stream of a connection of version 1 without the offer and its events and numbered again, `INVALID_ARGUMENT` for a new command on version 1); in `conn.rs`, today's device check after the range in place of the build match, the `host` stream through `version.rs`, the new client arms after `welcome` as a bad frame; `client.rs` sends the range; `conn::serve_from(rx, tx, PeerInfo, via, host)` beside `conn::serve`, which stays (tests call it) and passes an empty machine name; `PeerIdentity::machine_name` with a default body that answers ""; in `ws.rs`, the call of `serve_from`, `PairBook::set_addresses` from `serve` and from each loopback listener, and `listen_on_loopback_port_for_tests(identity, host, port)` for E711; in `devices.rs`, the two private `Arc` fields and `host_key_slot` and `pair_book` (3.1); the second-viewer tests of 11.5.
- **The engine, as skeleton**: the module lines, written in full: in `engine/net/src/lib.rs` `mod version, keys, pairing, pair_answer, keyed, pair_wire`; in `engine/work/src/lib.rs` `mod push, push_rows, push_key, apns`; in `engine/cli/src/lib.rs` `mod pair`. Then `keys.rs` (with the type `HostKey`), `pairing.rs`, `pair_answer.rs`, `keyed.rs`, `pair_wire.rs`, `push.rs`, `push_rows.rs`, `push_key.rs`, `apns.rs`, `engine/store/src/push.rs`, `engine/cli/src/pair.rs`, each with its signatures and `not_built` bodies (but the hooks above), and the methods of 12.1 in `devices.rs`. The methods of `PairBook` that publish take `&Registry` (3.1). In `conn.rs`, a keyed `hello` goes to `keyed.rs`, a `pair_request` to `pair_wire.rs`, and `begin_pairing`, `end_pairing` and `answer_pair` to `pair_answer.rs` with `&host.devices` and `&host.registry`, before the upper engine. In `engine/work/src/engine.rs`, the new arms of `command::Body` in its two exhaustive `match`, `Upper::takes` true for the four commands of the upper engine, the calls of the hooks. In `engine/store/src/lib.rs`, `mod push` and `0007_part7.sql` (written by S1, 12.2) at the end of `MIGRATIONS`. `bastiond.rs` calls `keys::load_at_start`. In `engine/cli/src/bin/bastion.rs`, the `clap` entries of 8.2 and their arms, the arm `TokenCommand::List` included, each calling its function of `pair.rs` (`pair::token_list` for `token list`).
- The tests that exist and must change: in `engine/net/tests/e08_conformance.rs`, `conf_welcome`, `conf_reject_protocol`, `conf_reject_build` (renamed `conf_build_differs_is_accepted`), and `..Default::default()` in its three `pb::Hello` literals; in `engine/protocol/tests/e02_messages.rs`, the same in its `pb::Reject` literal; in `engine/protocol/src/message.rs`, the `pb::Hello` literal of `e02_a_client_message_over_the_limit_is_refused`; in `engine/store/tests/s5e_store.rs`, `assert_eq!(SCHEMA_VERSION, 5)` becomes the count with `0007`. A Rust literal that names every field of a message no longer builds when the message gets a field; any other that the compiler names is changed the same way, and listed in the pull request.
- **BastionKit**: in `Connection.swift`, the range in `hello`, `lastReject`, `init(dialer:keyed:timing:)` with `KeyedCredentials` (9.2), the call of `KeyedHandshake.beforeDial` before each keyed dial, the states `unverified` and `keyMissing`, the new arms in the `switch` of `received` (dropped on a token connection); in `HostStore.swift`, `HostState.pairOffer` and `HostState.lastPairEnd` and the two new arms in the `switch` of `apply`, written in full; `HostRecord.hostKey`; in `Transport.swift`, `TransportError.httpStatus(Int)`, thrown by the WebSocket transport for an HTTP answer to the upgrade; `BastionKit/Connection/DeviceCommands.swift`, written in full: `beginPairing`, `endPairing`, `answerPair`, `registerPush`, `removePush`, `setPresence` as command builders, as `ChatCommands.swift` does; each new Swift file of 15.1 with `notBuilt` bodies.
- **The Mac app**: the two new states in the `switch` of `TerminalTabs.reason` ("Can't verify <host>" for `unverified`, "Refused by <host>: this Mac lost what it needs to connect" for `keyMissing`, which a token connection never reaches). The texts of 2.2 wait for S4: until then the Mac shows its update text of today.
- **The phone, as skeleton**: in `PhoneParts.swift`, `ChatValues`, `TerminalValues`, `ChatActions` and `TerminalActions` in full and `CatchingUpBar` with a `notBuilt` body; in `ChatScreen.swift` and `TerminalScreen.swift`, `init(values:actions:)` with a `notBuilt` body (9.3); every new file of the phone cards with its signatures and `notBuilt` bodies. The tests of A701 that exist and must change, as the conformance tests above: `a701_rootOpensTheScreenThatScreenNames` in `A701ExtraTests.swift`, and the two launches in `apple/PhoneApp/UITests/NavigationUITests.swift`, which pass `--fixture` (9.3). No other line of a test of A701 changes.
- **Scripts and the bundle**: in `scripts/gate.sh`, the Simulator step without `CODE_SIGNING_ALLOWED=NO`, the report of `--xfail` looking in `apple/PhoneApp` too, and `--skip e708_curl_` inside the sandbox only; in `apple/PhoneApp/project.yml`, `CODE_SIGN_IDENTITY: "-"` and `CODE_SIGNING_ALLOWED: "YES"`.
- The acceptance tests of every card but the six of 15.1 that write their own, failing; `tests/fixtures/keys/vectors.json` and `make_vectors.py` (3.3); `tests/fixtures/notify/rule.json`; `a31_rule_vectors`, which passes (it tests the `NotifyRule` of today, 7.1).
- `tasks/xfail.txt`: one line for each card of 15.1 whose acceptance tests S1 writes failing (E703, E704, E705, E706, E707a, E707b, E708, E714, E715, E716, E717, A702, A703, A704, A706, A707, A708, A709, A710, A711, A713, A714, A715, A716, A717, A719, A720, A721, A722, A723; E710 adds its own gate step and is not listed), so that `main` passes its gate right after S1. The lead removes a line in the commit that merges the card, as today.

### 15.3 What changes in the older contracts

| Where | Change |
|---|---|
| `CONTRACTS.md` 3 | `PROTOCOL_VERSION` is 2, with `PROTOCOL_VERSION_MIN` 1. The build string is information (2.1) |
| `CONTRACTS.md` 4.1 | Step 2: the first frame is `hello` or `pair_request`. Step 3: the range of 2.2 in place of the build match; a keyed `hello` goes through 3.2 |
| `CONTRACTS.md` 4.2 | Rows `protocol` and `build` as in 2.2; the conformance cases of 2.2 |
| `CONTRACTS.md` 4.3, 4.4 | Two states of a keyed connection (3.2, 9.2): `unverified`, which keeps dialing with the waits of 4.4, and `keyMissing`, with no retry until the owner acts; becoming active does not restart a record that is `rejected` or `keyMissing` (10) |
| `CONTRACTS.md` 11.1 | The listen addresses are also sent to a phone, signed or proven (3.1, 3.2, 4.3) |
| `CONTRACTS.md` 6.3, 12 | The fit after a reset and "the size after a reconnect": not on the phone, and on the Mac not while yielded (11.3, 11.4) |
| `CONTRACTS.md` 11.2 | A device is a token device or a keyed device (section 3); `token revoke` works for both |
| `CONTRACTS.md` 13.3 | "With the exact build match of part 1, no unknown field can arrive" ends: 2.4 and 2.5 hold |
| `CONTRACTS-6.md` 8 | The rule also runs on the phone and, for push, on the host (7.1); the Mac sends its presence (7.4) |
| ARCHITECTURE.md 5.2 | Not a contract. `buf breaking` is `proto-compat.py` (6.4); `minClientBuild` is the lowest version (D1). The lead notes it there |

## 16. Done when

### 16.1 Checks in the Simulator

The host for these is `cargo run -p bastion-cli --example p7_host -- --root <temp folder>` (card E711): the real engine on `127.0.0.1:49000` with the loopback test listener and an owner that is always the owner; the local socket of its root, so `bastion --root <root> pair new`, `pair list`, `pair allow`, `chat read` and `token list` work against it; the host key of `<root>/state/host_key.p8`, made at the first start and kept across restarts; a project of kind `FOLDER`, a workspace, and a chat with the stand-in `claude`, which asks for one tool approval (a `Bash` call with a `command`) after each prompt, after the pause of `--approval-delay-ms` (3000 when not given; a test setting of the example, not a limit). It prints the chat ID, and one line for each connection that opens or closes, with its device ID. The scripts are in `tests/p7/` (card A718). The UI tests are `xcodebuild test -project apple/PhoneApp/BastionPhone.xcodeproj -scheme BastionPhone -destination 'platform=iOS Simulator,name=<the booted phone>' -only-testing:BastionPhoneUITests/A718SimTests/test_<name>`; a script hands a value to a UI test through an environment variable `TEST_RUNNER_<NAME>` (xcodebuild passes it to the test as `<NAME>`). They tap the dialogs of the simulated phone themselves (9.3), so nobody clicks a dialog. The `a718_sim` tests run in no gate (the gate builds the bundle only); the scripts of `tests/p7/` run them. So **the lead runs the Simulator tests before each merge of a phone card** (A707 to A723 of the phone table, and S1): `tests/p7/done-pair.sh`, `done-type.sh`, `done-chat.sh` and `done-push.sh`, and `NavigationUITests` with `xcodebuild test … -only-testing:<its target>/NavigationUITests`.

**The stand-in `claude` of `p7_host`** (E711). There is no recorded fixture with a `Bash` approval, so E711 makes `tests/fixtures/p7/bash-approval.frames.jsonl`, `.sent.jsonl` and `.result.json` from `tests/fixtures/claude-stream/allow.*`, with the `Write` call replaced by `Bash` and its input by `{"command":"echo bastion-p7","description":"Print a line"}` in every frame that names it. `engine/cli/examples/p7_claude.py` (Python 3, standard library only) runs `python3 tests/claude-stream/replay_agent.py --fixture <absolute path of tests/fixtures/p7/bash-approval> --loop` with the arguments it got, passes its standard input through, and copies each line of its output, sleeping `BASTION_P7_APPROVAL_DELAY_MS` milliseconds before a line whose JSON is a `control_request` with the subtype `can_use_tool`. (`replay_agent.py` joins the name to its folder with `os.path.join`, so an absolute path is read as it is.) `p7_host` writes, before it starts the engine, `<root>/claude`, a `/bin/sh` script of mode 0755 that runs `exec python3 '<absolute path of p7_claude.py>' "$@"` with that variable set from `--approval-delay-ms`, and `<root>/state/settings.json` with `claude_path` naming it, as the test support of part 4 does. The paths come from `env!("CARGO_MANIFEST_DIR")`.

| # | What | How | By |
|---|---|---|---|
| 1 | The full gate passes, with `proto-compat.py breaking`, `e710_selftest`, the `e708_curl_` tests and every acceptance test of 15.1 except the `a718_sim` tests | `scripts/gate.sh` | Script |
| 2 | Pairing with the link | `tests/p7/done-pair.sh`: builds and installs the app (`xcrun simctl install booted`); runs `bastion --root <root> pair new` and reads the link (with `host=127.0.0.1`, which a Simulator build accepts); `xcrun simctl openurl booted '<link>'`; the UI test `a718_simAsksWithLink` checks the screen of 5.2 step 4, presses "Pair", and waits for "Click Allow on your Mac."; `pair list` then shows the asker with `connected`; the script runs `bastion --root <root> pair allow <device id>` and `a718_simShowsWorkspaces`. Then `bastion --root <root> token list` shows the device as `key`, and the SHA-256 of the `hostKey` in `hosts.json` of the app container (`xcrun simctl get_app_container booted com.marclamy.bastion data`) equals the fingerprint that `bastion --root <root> doctor` shows | Script |
| 3 | Pairing by typing | `tests/p7/done-type.sh`, on a fresh install: `pair new`; the UI test `a718_simTypesCode` types `127.0.0.1:49000` and the code (`TEST_RUNNER_PAIR_CODE`, written in lower case with dashes, to test the reading rule), presses "Pair" and waits for "Click Allow on your Mac."; `pair deny`; the phone shows row 8 with "Start over" | Script |
| 4 | A wrong code | In the same script: `pair new`; `a718_simTypesCode` with a code whose last character differs: row 6; after `PAIR_TRIES_PER_PEER_MAX` + 1 such tries from the one address of the Simulator, `pair list` still shows the offer with no asker (one address cannot end it, 4.3 step 8); then `a718_simTypesCode` with the right code reaches "Click Allow on your Mac." | Script |
| 5 | The key stays across a start | `a718_simKeyKeptAcrossLaunch`: ends the app, starts it again; it shows the workspaces with no pairing screen, and `p7_host` prints a keyed connection of the same device ID | Script |
| 6 | The phone waits across an end of the app | By hand: pair with the link, end the app on "Click Allow on your Mac.", `pair allow`, start the app: it shows the workspaces with no new code. Again with a restart of `p7_host` before `pair allow`: the phone shows row 11 | Person |
| 7 | Read a chat, send a message, answer the approval | The phone opens the chat, sends "hello"; the approval card shows; "Allow once"; the turn ends. `tests/p7/done-chat.sh` then runs `bastion --root <root> chat read <chat_id>` and finds the `approval_resolved` event with the outcome `ALLOW_ONCE` by `USER` | Person, then script |
| 8 | The workspaces and their state | The workspace shows the "needs you" dot while the approval waits, "working" while the turn runs; the stop button stops a turn | Person |
| 9 | A terminal, and a second viewer | `bastion --root <root> term open` on the host; the phone shows it; `echo hi` typed on the phone shows `hi`; `bastion --root <root> term attach <id>` sees the same; `bastion --root <root> term list` shows no size change after typing on the phone, and the phone's size after "Fit to this phone" | Person |
| 10 | Another host key | Stop the host, move `host_key.p8` away, start it: the phone shows row 20 and keeps trying; `bastion --root <root> token list` is unchanged; "Pair again" opens the first screen with the address filled; with a new code it pairs again and keeps the color and name of the record | Person |
| 11 | Background and back | The phone to the background: after `PHONE_BACKGROUND_KEEP` the connection is gone (`p7_host` prints it); back: "Catching up…", then the current state | Person |
| 12 | A local notification of an approval | The UI test `a718_simLocalApprovalNotification` sends a prompt from the phone, goes to the home screen within `PHONE_BACKGROUND_KEEP`, taps the permission dialog, finds the notification whose body is "Bash: <the command of the stand-in>", and taps "Allow"; `tests/p7/done-chat.sh` finds `approval_resolved` `ALLOW_ONCE` by `USER` | Script |
| 13 | A push | `tests/p7/done-push.sh` makes a prompt wait for an approval with the app in the background past `PHONE_BACKGROUND_KEEP`, writes `approval.apns` with the live host, chat and request IDs, runs `xcrun simctl push booted com.marclamy.bastion <file>`; the UI test `a718_simPushDeny` taps its one button "Deny"; `chat read` shows `approval_resolved` `DENY` by `USER` | Script |
| 14 | The real screens | Screenshots of the four screens, of the first screen and of "Click Allow on your Mac.", in fixture mode and on the loopback host, and of the Mac sheet with the code and with an asker, in `~/bastion-build/p7/shots` | Person |

### 16.2 What needs the owner's hands

1. **A real iPhone**: to install the app on it, a signed build with his Apple developer account (a development certificate and a provisioning profile for `com.marclamy.bastion`).
2. **Tailscale on the iPhone**, logged in as the same Tailscale user as the hosts.
3. **Push**: in his developer account, the Push Notifications capability for `com.marclamy.bastion` and the `aps-environment` entitlement in the build; `BastionPush` set to `YES`; an APNs key (`AuthKey_<KEY_ID>.p8`), then on each host `bastion push key <file> --team <TEAM_ID>`. The file stays on his Mac, never in the repository. To try first: that `ring` reads that file (it refuses a PKCS#8 key with no public key; then `set_push_key` says "This is not a push key of Apple."), and that `/usr/bin/curl -V` lists `HTTP2` on each host.
4. **TestFlight**: a record in App Store Connect, an upload, himself as tester.
5. **What only a real phone shows**: the key in the Secure Enclave, the camera reading the QR code, a push to a phone whose app was killed, "Allow" with Face ID from the locked screen, "Deny" from the locked screen in the time that iOS gives an action, iOS ending the background task, what a short name resolves to through MagicDNS, and that `getifaddrs` shows the `utun` address of Tailscale to another app on iOS (5.2 step 0: only a `utun` interface counts; if iOS hides it, `TailnetCheck` must change before the first real pairing).
6. **The first pairing**: "Add a phone" on his Mac, the QR code read by the iPhone Camera, then "Allow" on his Mac: that click is the approval.

**Done in his developer account on 17 Nov 2026** (his choices, notes p7-14 and p7-15; the lead filled the forms in his browser, he clicked "Register" and "Download" for a key himself):

- The App ID `com.marclamy.bastion`, with Push Notifications. It does not follow the old `dev.` IDs of the repository: an App ID cannot be renamed, and he chose the form of his other apps. Since 28 Nov every ID of the repository has that form, `com.marclamy.bastion.*`.
- One APNs key for that App ID only, for the Sandbox (builds installed from Xcode): "Bastion push sandbox". The real engine accepted the file (`bastion push key`, on a test host that was then removed). A second key, "Bastion push production" (TestFlight and App Store), is prepared and waits for his click. Apple has no key for one app and both environments; the engine holds one key at a time.
- The files are on his Mac, outside every repository and outside the build folders.

**Done on 20 Nov 2026** (the owner asked for it): the bundle ID of the app (`apple/PhoneApp/project.yml`) and the one topic that the sender accepts (`PHONE_TOPIC`, `engine/work/src/apns.rs`) are `com.marclamy.bastion`, and the tests, the push fixture and the scripts of `tests/p7/` follow. Nothing else was renamed that day: the Keychain service of the device keys (a new name would lose the device keys of a paired phone; since 28 Nov it is `com.marclamy.bastion.keys`, and the app moves the keys of the old service at its start), the subsystem of the logs, the name of the URL type, and the bundle IDs of the two test targets stay. The frozen session of `tests/fixtures/protocol/v2/` keeps the old topic: it is a recording. The examples in the comments of the schema keep it too (a change there would make `bastion.pb.swift` again for no use).

**Done on 21 Nov 2026** (the owner asked for it, notes tf-1 and tf-2): point 4. The App Store Connect record "Bastion IDE" (the name "Bastion" alone is taken on the App Store; the home screen says "Bastion"), the internal TestFlight group "Marc" with automatic distribution and him as tester, and build 1 uploaded and processed. The app is signed with team `C92DPD8ME2` (`apple/PhoneApp/testflight.sh` archives and uploads), has the Bastion icon, the `aps-environment` entitlement and `BastionPush` `YES`. The URL type's name and the two test targets now use `com.marclamy.bastion` too; the Keychain service stays. Every text a person reads in the phone, the Mac app and the engine says Bastion; code, programs and paths keep Bastion. Still open for a real push: the key "Bastion push production" (his "Register" and "Download"), then `bastion push key <file> --team C92DPD8ME2` on each host, whose engine must be a build with this topic.

## 17. What the lead decided

The decisions A to G of the card C7 hold as written, with the lead's design of round 4 in place of B.2, B.3 and B.6 (D57). Where the card was silent, the writer chose, each with its reason. "(Round 2)" and "(Round 3)" mark what those versions changed or added; "(Round 4)" what the fourth version changed, after the third check and the lead's design; "(Round 5)" what the fifth version changed, after the fourth check; **"(Round 6)" marks what this version changed or added**, after the fifth check (each fix of `CHECK-5.md`, applied as the checker wrote it; not checked again). D41, D43, D45, D57, D61, D65, D66, D68 and D75 are the lead's own decisions.

1. **D1. The lowest protocol version takes the place of `minClientBuild`** (2.1). Builds have no order; versions do, and the range in `reject` says which side is too old.
2. **D2. A host of 2 accepts a client of 1 of any build** (2.1). Every change was additive since the first day; this is what lets a host be deployed before the Macs are updated.
3. **D3. On version 1 the `host` stream leaves out the offer events and numbers its own events** (2.4). The alternative, sending arms that version 1 does not know, breaks rule C4 of the card; a gap would stop the stream.
4. **D4. A keyed `hello` and a `pair_request` say `protocol_min` 2, and both work on the tailnet only** (3.2, 4.3). Neither exists on version 1; the local socket serves the processes of the host, which use tokens.
5. **D5. One device key and one device ID for each host record** (3.1). Two hosts cannot link the phone; "Pair again" replaces both and keeps the record.
6. **D6. (Round 4) Removed.** The commit, the per-address counters and the short code went with the redesign (D57).
7. **D7. (Round 4) The pair link holds the code, and lives as long as its offer** (5.1). It is a secret for those minutes: never logged, never stored by the phone, no "Copy" on the Mac.
8. **D8. (Round 4) The phone types an address and a code; every name is resolved on the phone and dialed as an IP literal** (5.2 step 3). The address rule needs the dialed IP, and `isPlainAllowed` refuses short names on purpose (security review of 12 Nov).
9. **D9. (Round 2) The phone does the five things of the owner, and stops a turn** (9.1): no new chat or terminal, no attachments, and it neither adds a phone nor answers a pairing request. The stop button is one existing command on a screen that exists.
10. **D10. (Round 4) The offer lives in memory** (12.3). It lives minutes and holds a secret. After a restart of the engine the phone's keyed `hello` of `finishing` tells "stored" from "not stored", so nothing is asked twice and nothing hangs.
11. **D11. Keyed devices live in `devices.json`, with an empty token hash, and the file stays version 1** (12.1). Token devices need no step, the handshake already reads the file, and the tool revokes with no engine.
12. **D12. Push rows live in the SQLite store, migration `0007_part7.sql`** (12.2). The upper engine sends pushes and owns that store; token changes must not take the lock of the tool.
13. **D13. (Round 2) A push holds the workspace name and a tool name only** (7.3). It goes through Apple; a chat title is the first line of a prompt, and a command can hold anything.
14. **D14. (Round 3) A local notification of an approval shows the tool and the `command` of `input_json` with "Allow" and "Deny", and "Deny" alone when there is no command or it was cut; a push has "Deny" alone; the device keys work after the first unlock** (3.5, 7.2, 7.6). "Allow" must show what it allows; "Deny" from the locked screen needs the key, and a denial cannot do harm.
15. **D15. (Round 2) A device with an open, active connection gets no push, and the phone keeps its presence until `stop()`** (7.3, 7.4, 10). So in the background time the phone posts and the host does not, and the owner never gets both.
16. **D16. (Round 2) The key of Apple is its own pair of files, `apns_key.p8` and `apns.json`, mode 0600, written only from the local socket** (7.5). The protected store of part 4 is not built yet.
17. **D17. (Round 2) HTTP/2 to Apple goes through `/usr/bin/curl --http2`, one process for each push, with its config on standard input** (7.3). No crate in the workspace speaks HTTP/2, and none may be added; curl is on every Mac.
18. **D18. `ring` becomes a direct dependency** (3.1, 7.3). It is in the lock already, through `rustls`, and does P-256, HMAC-SHA256 and SHA-256.
19. **D19. (Round 4) The Mac stays a token device in part 7, and `Welcome.host_key` is gone from the schema.** Nothing forces a paired Mac to pair again (card A3), and no link carries a fingerprint any more.
20. **D20. (Round 2) The phone never resizes a terminal except by "Fit to this phone"; the Mac yields until the owner uses it again, and its own sizes in flight never make it yield** (11.3, 11.4).
21. **D21. The phone bundle allows plain sockets as the Mac bundle does** (9.3). `isPlainAllowed`, `TailnetCheck` and the address rule are the checks that hold.
22. **D22. The session of version 1 is recorded with `bastion_net::client`, not with the Mac app** (6.2). The engine is the side that must accept old clients; BastionKit is tested by replaying the recorded host frames.
23. **D23. The check of a new client's frames leaves out `hello`** (6.3). It is sent before the version is known.
24. **D24. Pairing commands run in `bastion-net`, before the upper engine** (8.1). The pairing book lives beside the devices file that the handshake reads.
25. **D25. The host key is a PKCS#8 file, and a file that does not parse stops the engine** (3.1). A new key made by itself would turn every paired phone into row 20.
26. **D26. One answer, `UNKNOWN_DEVICE`, for a bad device ID, an unknown device, a token device and a bad signature, with a signature check in every case; both rejects are signed** (3.2). The time and the answer do not show which device IDs exist, except a revoked one (harmless: IDs are random UUIDs).
27. **D27. (Round 4) The test vectors of 3.3 are made by the lead with `openssl` and a script of the standard library, in a fixed form, with one short signature** (3.3). Neither the Rust nor the Swift code may make the vectors that test it.
28. **D28. (Round 4) `pair_result` is signed with the host key, and a redial is the identical `pair_request`, answered with the identical `pair_pending`** (4.3, 4.6). Else whoever answers could say `ALLOWED`; the identical frames let the phone check a redial byte for byte.
29. **D29. (Round 5, the lead) No link starts a pairing by itself, from outside the app or from its own scanner; "Pair again" needs a new code and replaces the device ID, key, `firstHostID` and endpoint of the record** (5.2, 4.7). A link can come from anywhere, and a QR code in front of the camera may be one that someone else made; the confirm screen with the code is the guard.
30. **D30. (Round 2) Only a token device on version 2, or the local socket, approves or makes an offer** (4.5). A stolen or changed phone must not approve a device that outlives its revocation.
31. **D31. (Round 4) The host key, the pairing book and the listen addresses are held inside `DeviceStore`, behind accessors that S1 writes; the token path is written in full by S1** (3.1, 15.2). `conn::Host` keeps its fields, and E703 and E704 can be built at the same time.
32. **D32. (Round 4) Every refusal of a `pair_request` is `PAIR_REFUSED`; its `message` (logged only) names a field error; a first `goodbye` `BAD_FRAME` means a host of protocol 1** (4.3). One code, so that a device without the code learns nothing.
33. **D33. (Round 5) The phone dials a tailnet address only when a `utun` interface holds one, and a loopback address only in a Simulator build, with no such check** (5.2, 3.2). It shows row 2 at once when Tailscale is off; a carrier's address of `100.64.0.0/10` on the cellular interface does not count; a loopback test needs no Tailscale on the test Mac.
34. **D34. (Round 2) The Mac's presence ends after `PRESENCE_IDLE` with no input, a lock or a sleep** (7.4). Else a Mac left awake keeps every push of the chat he left on it.
35. **D35. (Round 4) The request lives on the phone in `pairing.json` with the pair key (never the code), and a new key waits under `<record id>.new` until `ALLOWED`** (9.2, 3.1). An app that iOS ends must not ask twice, and a deny must not destroy the key that works.
36. **D36. (Round 2) The Simulator build is signed ad hoc, and the key kind is chosen by trying the Secure Enclave** (9.3, 3.5). With no signature the Keychain answers -34018; `SecureEnclave.isAvailable` is true in the Simulator.
37. **D37. (Round 2) A schema change after E701 is a change of protocol 2, with a row in 2.4** (2.1 rule 5). Else test 4 of 6.3 fails for a field that a part built at the same time adds.
38. **D38. (Round 2) `bastion token revoke` does not close an open connection** (3.4, 13). CONTRACTS.md 11.2 says so for every device; a restart of the engine closes it.
39. **D39. (Round 4) The phone writes `ends_at` once, on its own clock, from the first proven `pair_pending`, clamped to `PAIR_OFFER_TTL`** (4.6). The time left survives an end of the app, and a host that poses cannot make the phone wait without an end.
40. **D40. (Round 2, kept) The `e708_curl_` tests are left out inside a builder's sandbox, and run in the lead's gate** (15.1). `curl` is blocked in this sandbox.
41. **D41. (Round 3, the lead) The phone shows only its own fixed texts; nothing of a peer that is not proven** (2.5, 5.3). Anyone in the path writes the `message` of a reject.
42. **D42. (Round 3) `PairBook` holds no registry: each call that publishes takes `&Registry`; expiry is lazy, plus one task** (3.1). `DeviceStore::open` stays sync and needs no runtime, because the tool opens it with none.
43. **D43. (Round 4, the lead's text of round 3, made true) "Add a phone" on the Local engine says that a phone needs a host that stays on and where to find "Add a phone"** (5.1).
44. **D44. (Round 4) Removed.** The typed six digits and `pair_confirm` went with the redesign (D57).
45. **D45. (Round 3, the lead) The fake of Apple is a plain HTTP/1.1 server on `tokio::net::TcpListener`, written by hand in the test support** (7.3).
46. **D46. (Round 4) `pair_cancel` stays, proven by an HMAC with the pair key** (4.4). "Cancel" then takes the asker off the Mac at once; with no open socket the phone cannot send it, and the Mac's line "<name> is not connected now. Open Bastion on <name> to allow it." tells the owner (Round 6).
47. **D47. (Round 4) No frame that is not proven stops the phone for good: a keyed connection that fails a check is `unverified` and keeps dialing; a pairing that fails after its first proof redials until `ends_at`** (3.2, 4.6). The exception is a forged `UPDATE_REQUIRED` before `key_challenge` (section 13).
48. **D48. (Round 4) Removed.** `PAIR_TOO_OFTEN` and `PAIR_BUSY` went with the per-address limits; the offer's own tries take their place (and, from round 5, the tries of each peer, D67).
49. **D49. (Round 3) Six cards write their own acceptance tests (E701, E709, E711, E713, A712, A718), and the files that S1 writes in full belong to the lead after S1** (15.1).
50. **D50. (Round 3) `expected-client.json` is written by E701's recorder from the frames, and `e701_frozen` holds its hash** (6.1). A file made by BastionKit would test BastionKit against itself.
51. **D51. (Round 3) The phone gives no "finished" notification for a chat that it does not watch** (7.1). It cannot tell finished from failed there.
52. **D52. (Round 4) A redial with the claim of the asker takes the place of the older connection at once** (4.3 step 5). The claim is the proof of the code; whoever replays it gets nothing that it can use (section 13).
53. **D53. (Round 3) When paired, the phone saves its records first, then promotes the key, then removes `pairing.json`; `promoteKey` of a key that was moved already is a success** (4.7, 3.5).
54. **D54. (Round 3) The Keychain is tested in the Simulator only; on macOS only the stored form is tested** (3.5).
55. **D55. (Round 3) One file holds the notification delegate and the categories (`LocalNotifier.swift`, A710), which also reads `PushPayload`** (7.6).
56. **D56. (Round 3) The large cards are cut: A707 and A721, A708 and A722, A703 and A723, E714 and E716, E707b and E717** (15.1). Each stays near 400 lines of diff or less.
57. **D57. (Round 4, the lead) Pairing by a one-time code that the Mac shows: 60 random bits, one offer, one device; the phone proves the code with an HMAC; the host proves it back and names its own addresses; the phone goes on only at an address in that list; the owner allows on the Mac; no failure changes what the phone has stored** (4, 5, 13). Three versions of a compared or typed short code each had a hole.
58. **D58. (Round 4) One offer at most on a host; a new `begin_pairing` replaces it; only the Mac that made it shows its sheet; the events of an offer hold no code** (4.2, 4.5). One owner adds one phone at a time; the code stays on the screen where it was asked for.
59. **D59. (Round 5) The same reject and the same time for "no offer", "wrong code" and a request to an offer that has an asker; a failed try counts only while the offer has no asker, and at most `PAIR_TRIES_PER_PEER_MAX` times for one address** (4.3). (Round 6) `PAIR_TRIES_PER_PEER_MAX` is 2, since a node has two addresses. A guesser learns nothing, and nobody can end an offer that the phone holds by guessing.
60. **D60. (Round 4) The host keeps an ended offer's outcome `PAIR_OFFER_TTL`, and a phone whose redial is refused finishes with a keyed `hello`** (4.4, 4.6). The keyed `hello` answers the one question that a lost outcome leaves: was this device stored.
61. **D61. (Round 4, the lead) Row 20 has two buttons, "Try again" and "Pair again"** (5.3). Another key may be a host that was set up again; the phone never accepts it by itself.
62. **D62. (Round 4) The host's addresses are its listen addresses, given to the pairing book by `ws.rs`** (3.1). They are what CONTRACTS.md 11.1 takes from Tailscale, and the loopback listener of tests adds its own.
63. **D63. (Round 4) A718 owns `tests/p7/` and adds its own XCUITest target, `BastionPhoneSimTests`; A715 owns `PhoneShots`; A722 owns `PhoneFlowText.swift`; pairing texts are `PairingTexts.swift`** (15.1, 9.3). The checker's findings 12, 13, 17 and 27. As built: target `BastionPhoneUITests`, class `A718SimTests`.
64. **D64. (Round 5) The fixture is a keyed host with the keys of the vectors; `PhoneSnapshot` draws the sample values with no connection** (9.3). The fixture runs the real path, and `A701LookTests.swift` stays as it is.
65. **D65. (Round 5, the lead) A second request whose proof holds ends the offer as `CONTESTED`** (4.3 step 7, 4.4, 4.5). Two devices know the code, and the host cannot tell which one is the owner's phone; the asker gets `CANCELED`, the late phone row 6, and the Mac "Two devices used this code". The one schema change of this round: `PAIR_OUTCOME_CONTESTED = 7`.
66. **D66. (Round 5, the lead) The device proof holds the host key that the device checked** (3.3, 3.2). A machine that got its own key pinned through a code it saw can then pose as a host of its own, never relay to the real host; what that leaves on the real host is shown by `token list` and removed by `token revoke` (13, 3.4).
67. **D67. (Round 5) A peer address counts at most `PAIR_TRIES_PER_PEER_MAX` failed tries on one offer** (4.3 step 8). It answers B.8 of the card ("how often one peer may ask"): one device cannot end every offer, and a stale phone does not spend the owner's tries.
68. **D68. (Round 5, the lead) The product starts live; `--fixture` shows the sample data; the lead changes the A701 tests that started with no argument, in S1** (9.3, 15.2). The app that the owner installs must open on pairing, not on sample data.
69. **D69. (Round 5) "Cancel" after a request was sent always tries to tell the host (`canceling` from `dialing`, `redialing` and `waiting`), and a verified `ALLOWED` in `canceling` pairs; the Mac's "Allow" is off while the asker is not connected** (4.6, 4.5). (Round 6) A `canceling` that ends with no answer after a proven `pair_pending` asks with one keyed `hello` before it forgets, and the host itself refuses "Allow" for an asker that is not connected (D75). Else the host and the phone could end in different states, with the Mac saying "can now use".
70. **D70. (Round 5) The color of a new record comes from a closure that `PhoneRoot` gives (`PhoneTheme.nextFreeColor`)** (4.7). BastionKit cannot see `BastionPhoneUI`.
71. **D71. (Round 5) S1 writes the value types of the chat and terminal screens and their inits as skeleton; A708 comes before A722 and A717** (9.3, 15.1). No card then changes a call in a file of another card.
72. **D72. (Round 5) `p7_host` replays a fixture with a `Bash` approval that E711 makes from `allow.*`, through `p7_claude.py`** (16.1). There is no recorded `Bash` approval, and an example cannot use a test module.
73. **D73. (Round 5) The typed path trusts the phone's resolver** (5.2 step 3, 13). A wrong answer gives a node only what a seen `pair_request` gives; the phone cannot learn the MagicDNS suffix to avoid it.
74. **D74. (Round 6) The ALLOW step holds the lock of the pairing book across the write of `devices.json`** (4.5). Else an expiry, a cancel or a contest could end the offer between the write and the end, and the host would hold a device that the phone forgot.
75. **D75. (Round 6, the lead) The host refuses `answer_pair` `ALLOW` while the asker is not connected, `FAILED_PRECONDITION` "<name> is not connected now. Open Bastion on <name> to allow it.", for every client** (4.4, 4.5). The rule then holds for the tool and any later client, and no device is stored for an asker that no phone holds any more. `DENY` works in every case.
76. **D76. (Round 6) Every row of 5.3 that keeps a request has "Cancel"; `canceling` is a flag in `pairing.json`, so a start of the app does not revive a canceled request** (5.3, 4.6, 9.2). No dead end: a typo in the address or a host that moved could else hold the app on one request for ever.
77. **D77. (Round 6) The phone resolves a typed name before it makes the request; a name that does not resolve makes no request and writes nothing** (5.2 step 3, 4.6). `pairing.json` then always holds an IP literal.
78. **D78. (Round 6) The rest of the fifth check, as the checker wrote it:** the time limit of each dial and the row `ends_at` in `redialing`; `goodbye` other than `BAD_FRAME` in `dialing` is row 1; the device checks the length of `host_nonce` and `host_id`, and treats every other first answer and every other frame after `key_proof` as a failure of the transport; a 403 keeps a paired connection dialing; `created_by` and `approved_by` hold `CLI_DEVICE_ID` for the tool, not the name `cli`; one text for each refusal of `begin_pairing`; the names of the test vectors hold U+2019; the recipe of the vectors reads the public keys in step 5 and verifies the short signature; a key left by a crash before `pairing.json` is accepted (3.2, 3.3, 4.2, 4.3, 4.5, 4.6, 5.3, the proto).
