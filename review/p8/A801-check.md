# Check of card A801 (commit 99e64d71)

Counts: 0 blocker, 1 major, 2 minor.

Scope respected: only `apple/BastionKit/Sources/BastionKit/Hosts/MachineLines.swift` and the new `apple/BastionKit/Tests/BastionKitTests/A801ExtraTests.swift` changed. The acceptance tests are unchanged. No `notBuilt("A801")` is left. No force unwrap, `try!`, `as!`, `@unchecked Sendable`, `nonisolated(unsafe)`, AppKit, `Process` or logging in the diff.

## Findings

1. **major**: `MachineLines.swift:107-131`. A `Mirror` and `dump` show the whole token.
   - Evidence: `MachineCredential` has no `CustomReflectable`. I compiled a copy of the file with stubs in `/tmp/a801check`. `Mirror(reflecting: credential).children` gives `["name", "url", "deviceID", "token"]`. `dump(credential)` and `dump(MachineLine.credential(credential))` both print the token (`dump has token: true`).
   - This breaks the card's trap ("a `Mirror` ... none shows it or a part of it"). It also breaks the doc comment ("a failed `#expect` that shows this value shows no token"), because Swift Testing builds the expanded child values of an expectation with `Mirror`.
   - The same folder already has the pattern for a secret: `PairLink.swift:229-238` adds `customMirror` with `"code": "<hidden>"`.
   - No test covers it: `a801_credentialNeverPrinted` checks only `description`, `debugDescription`, `String(describing:)` and `String(reflecting:)`. Those are fine, and so is `String(describing: MachineLine.credential(...))`.
   - Fix: add `CustomReflectable` to `MachineCredential` with `public var customMirror: Mirror { Mirror(self, children: ["name": name, "url": url, "deviceID": deviceID, "token": "<hidden>"], displayStyle: .struct) }`. Say in the report that this is a public conformance the card needs. Add an `a801_` test: `dump(credential, to: &out)` and `dump(MachineLine.credential(credential), to: &out)` contain neither the token nor its first 16 characters.

2. **minor**: `MachineLines.swift:179-184`. Some URLs that are not of the form "ws://<host>:<port>/v1/socket" still pass.
   - Cause: the rule reads `url.path`, which is percent-decoded and drops a trailing slash, and `url.host`, which is percent-decoded. It does not check the port range.
   - Accepted (checked in the scratch build): `ws://100.64.0.7:7433/v1/socket/`, `ws://100.64.0.7:7433/v1/%73ocket`, `ws://100.64.0.7%2Fx:7433/v1/socket` (host `100.64.0.7/x`), `ws://100.64.0.7:70000/v1/socket`, `:0` and `:07433`.
   - `Pairing.addHost` also accepts each of these, so no credential gets past this parser and is then refused by `addHost`. The URL is built by the tool, not by the machine, hence minor.
   - Fix: compare `url.path(percentEncoded: true) == Limits.socketPath` (macOS 14 / iOS 17 have it), refuse a `%` in `url.host(percentEncoded: true)`, and require `(1...65535).contains(port)`. Add the trailing-slash and `%73` cases to `a801_credentialUrlRules`.

3. **minor**: `A801ExtraTests.swift:18-32` (`a801_wrongJSONTypes`). The test has no `credential` line, though the card asks for "a field of each kind with the wrong JSON type".
   - A credential whose `name` is a number, with a valid url, device_id and token, is the one case where a decoder that turns numbers into text would pass every other check. So it is the case that tests the type rule for credentials.
   - Also, line 26 (`"state":3`) cannot fail because of its type alone: a coerced `"3"` fails the state enum anyway.
   - Fix: add `{"kind":"credential","name":5,"url":"ws://100.64.0.7:7433/v1/socket","device_id":"<valid>","token":"<64 hex>"}` and expect `nil`. Optionally change line 26 to `"name":3` with `"state":"ok"`.

## Hostile lines tried (no crash, no hang)

- 200,000 nested `[` in an unknown field: `nil`, no crash.
- A lone surrogate `\ud800`: `nil`.
- Two objects on one line, trailing junk, `/* */`, `NaN`, a raw control character, or `{"kind":null}`: each gives `nil`.
- A 20 MB `text`: parsed in 0.02 s. 200,000 unknown keys: parsed in 0.05 s.
- Duplicate keys: the first one wins in both decodes, so the result is the same each time (`{"kind":"credential","kind":"end"}` gives `nil`).
- Escaped control characters (`\u0000`, `\u001b`) are kept as written. That follows the card: cleaning is the tool's job (E801b).

## The builder's notes

1. A field that is present with the wrong JSON type, `null` included, makes the whole line `nil`. **Agreed.**
   - It matches the doc comment: "a field of the wrong type" gives `nil`, and "a field that the line does not name" means only a key that is absent.
   - It fails closed on a hostile line instead of defaulting `ok` or `ready`.
   - Checked by `"text":null` in the test and by `contains` followed by `decode` in the code.
   - Unknown fields of any type, `null` included, are still ignored, as the doc says (the acceptance test with `"later":7` passes).

2. A credential URL with a user, password, query or fragment is refused. **Agreed.**
   - This is stricter than `Pairing.addHost`, which accepts all four. The card's own test list ("a user, a query or another path") expects these to be refused, and the doc's form "ws://<host>:<port>/v1/socket" leaves no room for them.
   - It also keeps a password out of `description`, which prints `url.absoluteString`.
   - Empty `?`, `#` and `@` are refused too. Every accepted URL in 23 hostile cases also passed the `addHost` rule.
   - The remaining gaps are finding 2.

## Commands

- `swift test --package-path apple/BastionKit --filter a801_` (with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`) ended with: `✔ Test run with 14 tests in 0 suites passed after 0.001 seconds.`
- Scratch probe, outside the repo: `/tmp/a801check`, built with `xcrun swiftc -swift-version 6` from a copy of `MachineLines.swift` plus stubs for `notBuilt`, `Limits` and `BastionID` (copied from `IDs.swift`).
