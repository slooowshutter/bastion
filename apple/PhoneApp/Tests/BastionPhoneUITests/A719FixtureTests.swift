import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Card A719: the shared files of `tests/fixtures/push/` (CONTRACTS-7.md 7.3,
// 7.6). `approval.apns` is what `xcrun simctl push` delivers; `bodies.json`
// holds each kind of push as the host builds it. The engine's own test
// (`a719_push_bodies.rs`) checks the same bytes against `payload`.

private func a719_read(_ name: String) throws -> (text: String, object: [String: Any]) {
    let data = try Data(contentsOf: a719_root().appendingPathComponent("tests/fixtures/push/\(name)"))
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw PhoneTestFailure("\(name) is not an object") }
    return (String(decoding: data, as: UTF8.self), object)
}

@Test func a719_apnsFixtureParses() throws {
    let (text, file) = try a719_read("approval.apns")
    // The bundle of the app, and the rest is the body of a push of an approval (7.3).
    #expect(file["Simulator Target Bucket"] as? String == "com.marclamy.bastion")
    let aps = try #require(file["aps"] as? [String: Any])
    #expect(aps["category"] as? String == "PW_DENY_ONLY")
    #expect(aps["thread-id"] as? String == "chat-1")
    #expect(aps["sound"] as? String == "default")
    let alert = try #require(aps["alert"] as? [String: Any])
    #expect(alert["title"] as? String == "caracas" && alert["body"] as? String == "Asks to use Bash")
    // `PushPayload` reads it as a push of an approval of that chat.
    var userInfo = file
    userInfo["Simulator Target Bucket"] = nil
    #expect(
        PushPayload.parse(userInfo)
            == PushPayload(hostID: "11111111-2222-4333-8444-555555555555", chatID: "chat-1", kind: .needsYou, requestID: "req-1", isPush: true))
    // The one delegate turns its one button into "Deny", and never into "Allow".
    let deny = LocalNotifier.response(actionIdentifier: "PW_DENY", isTap: false, userInfo: userInfo, isPush: true)
    #expect(deny?.action == .deny && deny?.payload.isPush == true && deny?.payload.requestID == "req-1")
    #expect(PhoneNotificationCategory.denyOnly.actions == [.deny])
    #expect(PhoneNotificationCategory(rawValue: aps["category"] as? String ?? "") == .denyOnly)
    // It holds no token, no personal name and nothing of a real host.
    #expect(text.range(of: "[0-9a-fA-F]{64}", options: .regularExpression) == nil, "no push token")
    // The IDs are the placeholders of the shared file, and no address or name is in it.
    let (_, bodies) = try a719_read("bodies.json")
    let pw = try #require(userInfo["pw"] as? [String: Any])
    #expect(pw["h"] as? String == bodies["host_id"] as? String && pw["h"] as? String == "11111111-2222-4333-8444-555555555555")
    #expect(pw["c"] as? String == "chat-1" && pw["r"] as? String == "req-1")
    #expect(!text.contains("@"), "no address")
}

@Test func a719_sharedBodiesAreWhatPhoneReads() throws {
    let (_, file) = try a719_read("bodies.json")
    let cases = try #require(file["cases"] as? [[String: Any]])
    #expect(cases.count >= 7)
    for item in cases {
        let name = try #require(item["name"] as? String)
        let body = try #require(item["body"] as? String)
        let reads = try #require(item["reads"] as? [String: Any])
        let userInfo = try #require(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        let kind = (reads["k"] as? String).flatMap(ChatNotification.Kind.init(rawValue:))
        #expect(
            PushPayload.parse(userInfo)
                == PushPayload(hostID: reads["h"] as? String ?? "", chatID: reads["c"] as? String ?? "", kind: kind, requestID: reads["r"] as? String, isPush: true),
            "\(name)")
        // The body keeps to the limits of Apple that 7.3 names, and holds no chat text.
        #expect(Data(body.utf8).count <= 4096, "\(name)")
        let aps = try #require(userInfo["aps"] as? [String: Any])
        #expect((aps["category"] != nil) == (reads["r"] is String), "\(name): a category only with a request")
    }
}
