import Foundation
import Testing

@testable import PitwallKit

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

/// The bodies of `payload` for each kind, byte for byte as the engine writes them.
private let a710_needsDeny =
    #"{"aps":{"alert":{"title":"caracas","body":"Asks to use Bash"},"sound":"default","thread-id":"chat-1","category":"PW_DENY_ONLY"},"pw":{"v":1,"h":"host-1","c":"chat-1","k":"needsYou","r":"req-1"}}"#
private let a710_needs =
    #"{"aps":{"alert":{"title":"New workspace","body":"Needs you"},"sound":"default","thread-id":"chat-1"},"pw":{"v":1,"h":"host-1","c":"chat-1","k":"needsYou"}}"#
private let a710_finished =
    #"{"aps":{"alert":{"title":"lima","body":"Finished"},"sound":"default","thread-id":"chat-2"},"pw":{"v":1,"h":"host-1","c":"chat-2","k":"finished"}}"#
private let a710_failed =
    #"{"aps":{"alert":{"title":"lima","body":"Failed"},"sound":"default","thread-id":"chat-2"},"pw":{"v":1,"h":"host-1","c":"chat-2","k":"failed"}}"#

@Test func a710_payloadParse() throws {
    #expect(
        PushPayload.parse(try a710_userInfo(a710_needsDeny))
            == PushPayload(hostID: "host-1", chatID: "chat-1", kind: .needsYou, requestID: "req-1", isPush: true))
    #expect(
        PushPayload.parse(try a710_userInfo(a710_needs))
            == PushPayload(hostID: "host-1", chatID: "chat-1", kind: .needsYou, requestID: nil, isPush: true))
    #expect(PushPayload.parse(try a710_userInfo(a710_finished))?.kind == .finished)
    #expect(PushPayload.parse(try a710_userInfo(a710_failed))?.kind == .failed)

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
