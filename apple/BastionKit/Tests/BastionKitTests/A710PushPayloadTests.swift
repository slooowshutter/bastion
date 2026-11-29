import Foundation
import Testing

@testable import BastionKit

// Card A710: `PushPayload` (CONTRACTS-7.md 7.6) reads the `pw` object of a
// push, as `payload` of `engine/work/src/push_rows.rs` builds it, and the
// top-level `h`, `c`, `r` of a local notification of 7.2. Anything else is
// no payload.

/// The body that the host builds (`push_rows.rs`, `payload`), as iOS gives
/// it to the app: the JSON read into a dictionary.
private func a710_userInfo(_ json: String) throws -> [AnyHashable: Any] {
    let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
    guard let dictionary = object as? [String: Any] else { throw A710Failure("not an object: \(json)") }
    return dictionary
}

private struct A710Failure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

/// The host ID of the shared file.
private let a710_host = "11111111-2222-4333-8444-555555555555"

/// The bodies of `payload` for each kind, byte for byte as the engine writes
/// them: read from the file that the engine's own test (`a719_push_bodies`)
/// checks against `payload`, so the two sides share one set of bytes.
private func a710_body(_ name: String) throws -> String {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: root.appendingPathComponent("tests/fixtures/push/bodies.json"))
    guard let file = try JSONSerialization.jsonObject(with: data) as? [String: Any], let cases = file["cases"] as? [[String: Any]],
        let found = cases.first(where: { $0["name"] as? String == name }), let body = found["body"] as? String
    else { throw A710Failure("no body named \(name) in the shared file") }
    return body
}

@Test func a710_payloadParse() throws {
    #expect(
        PushPayload.parse(try a710_userInfo(a710_body("needsYouWithDeny")))
            == PushPayload(hostID: a710_host, chatID: "chat-1", kind: .needsYou, requestID: "req-1", isPush: true))
    #expect(
        PushPayload.parse(try a710_userInfo(a710_body("needsYouNoRequest")))
            == PushPayload(hostID: a710_host, chatID: "chat-1", kind: .needsYou, requestID: nil, isPush: true))
    #expect(PushPayload.parse(try a710_userInfo(a710_body("finished")))?.kind == .finished)
    #expect(PushPayload.parse(try a710_userInfo(a710_body("failed")))?.kind == .failed)

    // A local notification of 7.2: `h`, `c` and `r` at the top level.
    let local: [AnyHashable: Any] = ["h": "host-1", "c": "chat-1", "r": "req-1"]
    #expect(PushPayload.parse(local) == PushPayload(hostID: "host-1", chatID: "chat-1", kind: nil, requestID: "req-1", isPush: false))
    let tap: [AnyHashable: Any] = ["h": "host-1", "c": "chat-1"]
    #expect(PushPayload.parse(tap) == PushPayload(hostID: "host-1", chatID: "chat-1", kind: nil, requestID: nil, isPush: false))
}

@Test func a710_payloadRefusesWhatIsNotOne() throws {
    let refused = [
        // Another version, or none.
        #"{"pw":{"v":2,"h":"host-1","c":"chat-1","k":"needsYou"}}"#,
        #"{"pw":{"h":"host-1","c":"chat-1","k":"needsYou"}}"#,
        #"{"pw":{"v":"1","h":"host-1","c":"chat-1","k":"needsYou"}}"#,
        #"{"pw":{"v":true,"h":"host-1","c":"chat-1","k":"needsYou"}}"#,
        // A key missing, empty, or of another type.
        #"{"pw":{"v":1,"c":"chat-1","k":"needsYou"}}"#,
        #"{"pw":{"v":1,"h":"host-1","k":"needsYou"}}"#,
        #"{"pw":{"v":1,"h":"host-1","c":"chat-1"}}"#,
        #"{"pw":{"v":1,"h":"","c":"chat-1","k":"needsYou"}}"#,
        #"{"pw":{"v":1,"h":"host-1","c":"","k":"needsYou"}}"#,
        #"{"pw":{"v":1,"h":7,"c":"chat-1","k":"needsYou"}}"#,
        #"{"pw":{"v":1,"h":"host-1","c":"chat-1","k":"done"}}"#,
        #"{"pw":{"v":1,"h":"host-1","c":"chat-1","k":"needsYou","r":5}}"#,
        // `r` belongs to a "needs you" only (7.3).
        #"{"pw":{"v":1,"h":"host-1","c":"chat-1","k":"finished","r":"req-1"}}"#,
        // `pw` that is not an object.
        #"{"pw":"v1"}"#,
        #"{"pw":[1]}"#,
        // Nothing of ours.
        #"{"aps":{"alert":"hello"}}"#,
        #"{}"#,
        // The top level of a local notification needs both IDs.
        #"{"h":"host-1"}"#,
        #"{"c":"chat-1","r":"req-1"}"#,
        #"{"h":"host-1","c":"chat-1","r":7}"#,
    ]
    for json in refused {
        #expect(PushPayload.parse(try a710_userInfo(json)) == nil, "\(json)")
    }
    // An empty `r` is no request.
    #expect(PushPayload.parse(["h": "host-1", "c": "chat-1", "r": ""])?.requestID == nil)
    // A push with `pw` that does not parse is not read again from the top level.
    #expect(PushPayload.parse(["h": "host-1", "c": "chat-1", "pw": ["v": 2]]) == nil)
}

@Test func a710_payloadKeysOfALocalNotification() {
    let payload = PushPayload(hostID: "host-1", chatID: "chat-1", kind: nil, requestID: "req-1", isPush: false)
    #expect(payload.localUserInfo == ["h": "host-1", "c": "chat-1", "r": "req-1"])
    #expect(PushPayload.parse(payload.localUserInfo) == payload)
    let tap = PushPayload(hostID: "host-1", chatID: "chat-1", kind: nil, requestID: nil, isPush: false)
    #expect(tap.localUserInfo == ["h": "host-1", "c": "chat-1"])
}
