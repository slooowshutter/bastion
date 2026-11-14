# S7c The shared change S1, third part: PitwallKit and the Mac app speak protocol 2, and the skeleton of the PitwallKit cards
Status: merged
Part: 7   Wave: 1   Writer: lead (Opus)   Needs: S7a

Goal: PitwallKit sends the version range, reads the new schema, and still works exactly as today for the Mac app; every file of the PitwallKit cards A702, A720, A723, A703, A704 and A711 exists with its final signatures and failing tests.

Contract: `CONTRACTS-7.md` sections 2 (versions: the client side), 3.2 and 3.5 (the device side of the keyed handshake, `DeviceKeys`), 3.3 (the bytes), 4.6 and 4.7 (the phone side of pairing), 5.1 and 5.2 (the link, the tailnet check), 9.2 (records and files), 11.4 (the size rule), 14 (limits), 15.1 and 15.2 (this card takes the lines of "PitwallKit" and "The Mac app" of "S1 holds", and the files of the six cards above). `CONTRACTS.md` section 12 is the client of today.

What you do:
1. `apple/PitwallKit/Sources/PitwallKit/Proto/pitwall.pb.swift` made again from the schema by `scripts/gen-proto-swift.sh` (it builds its plugin from the checkout in `apple/PitwallKit/.build`; if it needs the network, stop and report). `scripts/gen-proto-swift.sh --check` passes after it.
2. `Limits.swift`: the limits of section 14 that a client needs, with `portStable`.
3. `Connection.swift`: the range in `hello` (`protocol` 2, `protocol_min` 1), `lastReject`, the version of the connection kept from `welcome` and a `welcome` outside the range refused (2.2), `init(dialer:keyed:timing:)` with `KeyedCredentials` (9.2), the call of `KeyedHandshake.beforeDial` before each keyed dial, the states `unverified` and `keyMissing`, the new arms in the `switch` of `received` (dropped on a token connection). A token connection behaves exactly as today in every other way.
4. `HostStore.swift`: `HostState.pairOffer`, `HostState.lastPairEnd` and the two new arms in `apply`, written in full with tests. `HostRecord.hostKey` (optional, so the records that exist still decode: test it with a record file of today). `Transport.swift`: `TransportError.httpStatus(Int)`, thrown by the WebSocket transport for an HTTP answer to the upgrade. `Connection/DeviceCommands.swift`, written in full: `beginPairing`, `endPairing`, `answerPair`, `registerPush`, `removePush`, `setPresence` as command builders, as `ChatCommands.swift` does.
5. The Mac app: only the two new states in the `switch` of `TerminalTabs.reason`, with the texts of 15.2. Nothing else in `apple/MacApp`.
6. The new files with their signatures, doc comments and `notBuilt("<card ID>")` bodies: `Hosts/DeviceKeys.swift` (A702; the protocol, the Keychain type, the memory fake as a real working fake since tests of other cards need it), `Hosts/KeyProofs.swift`, `Hosts/PairLink.swift`, `Transport/TailnetCheck.swift` (A720), `Connection/PairingFile.swift` (A723), `Connection/PairingSession.swift` (A703), `Connection/KeyedHandshake.swift` (A704), `Terminal/TerminalSizeRule.swift` (A711).
7. The acceptance tests of A702, A720, A723, A703, A704 and A711 in `apple/PitwallKit/Tests/PitwallKitTests/`, one file for each card (`A702DeviceKeysTests.swift` and so on), names with the card's prefix (`a702_`), with the names of 15.1 and any more that a rule needs: each state and frame of the phone's table (4.6), each check of a `pair_pending` and of a `key_challenge`, the bytes against `tests/fixtures/keys/vectors.json` (card S7b writes that file at the same time as you work: read it through one helper that fails with a clear text when the file is not there, and say so in your report), the link forms of 5.1 with every broken one, the size rule of 11.4 as a table. Each fails now at `notBuilt` of its card and for no other reason. A Swift test that reaches `notBuilt` stops the whole run: so say for each file how you checked that it compiles and where its first test stops (`swift test --filter a702_`).
8. Tests that pass now, for what you write in full: the range and `lastReject` against a scripted host (the reject of a host of protocol 1 with no range, of a host of protocol 3 to 4, a `welcome` of version 1 and of version 3), the store arms, the commands, the old record file.

You may change:
- apple/PitwallKit/Sources/PitwallKit/
- apple/PitwallKit/Tests/PitwallKitTests/
- apple/MacApp/Sources/PitwallMacUI/Tabs/TerminalTabs.swift

Inside PitwallKit: the files that this list names. A test of today may change only where the compiler forces it (a `switch` with no default over a type that grew): name each.

You must not change: everything else. No Rust, no `proto/`, no `scripts/`, no `tasks/`, no `apple/PhoneApp/`, no other file of the Mac app. If the Mac app no longer builds for another reason, stop and report. The lead adds the lines of `tasks/xfail.txt`.

Done when:
- `swift build --package-path apple/PitwallKit` and `swift build --package-path apple/MacApp` pass with no new warning.
- `swift test --package-path apple/PitwallKit --skip a702_ --skip a720_ --skip a723_ --skip a703_ --skip a704_ --skip a711_` passes, and `swift test --package-path apple/MacApp` passes as before this card.
- `swift build --package-path apple/PhoneApp` still passes (it uses PitwallKit).
- Do NOT run `scripts/gate.sh`.

Not in this card: any body of a card; the phone app; the Mac's "Add a phone", presence and size rule (cards A706, A713, A714); the compatibility tests (A712); notifications.

Traps:
- Swift 6 language mode. No `@unchecked Sendable`, no `nonisolated(unsafe)`. `Connection` is an actor: keep what it promises today (CONTRACTS.md 4.4 and 12).
- The Mac app must not change its behavior: it is a token device, it does not pin a host key, and it never reaches `unverified` or `keyMissing`.
- `DeviceKeys` hides the Secure Enclave and the Keychain behind one protocol (3.5); the tests use the memory fake. No test may touch the real Keychain: in `swift test` on a Mac it would ask the owner for his password.
- No real key, token or address in a test: `100.64.0.1`, `home-mac`, keys from the vectors file or made in the test.
- A signature that a later card must change is a failed skeleton: write the test that uses it first.

Your report: Done, Not done, Not sure; each test file with its card and where it stops; every signature that you are not sure of, with the question.

Review: merged in round 2. Builder time of the first round: 5944 seconds. Two rounds (Opus 5.5). PitwallKit sends the version range and keeps the version of the connection, reads the new schema (pitwall.pb.swift made again), has the arms of the pairing offer in the host store, the six new command builders, HostRecord.hostKey and the HTTP status of a refused upgrade; the Mac app gains only two state texts. The skeletons and failing acceptance tests of A702, A720, A723, A703, A704 and A711. An Opus check read it together with the engine skeleton: 1 blocker (the IPv6 link), 7 major (rules of 3.2 and rows of 4.6 with no test, a second record after a crash, two sources for the dialed address, a hole in the size rule). Round 2 handled all with the lead's decisions. Left by decision: TransportDialer.endpoint keeps its default until four test dialers of the Mac app name it. The lead adds the new arms to two switches in tests of the Mac app that the new schema broke.
