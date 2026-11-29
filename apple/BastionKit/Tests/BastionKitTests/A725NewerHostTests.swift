import Foundation
import Testing

@testable import BastionKit

// Tests of card A725: the banner of a host that is newer than this app
// (CONTRACTS-7.md 2.6). The unknown arms are made as a newer host sends
// them: bytes of a field number that this schema does not have.

/// An empty field `number` of wire type 2, as a new `oneof` arm of a message.
private func a725_field(_ number: Int) -> Data {
    var bytes = Data()
    var value = number << 3 | 2
    while value >= 0x80 {
        bytes.append(UInt8(value & 0x7f | 0x80))
        value >>= 7
    }
    return bytes + [UInt8(value), 0]
}

private func a725_hostEvent(arm: Int?) throws -> BNHostMessage {
    var event = BNHostEvent()
    event.handle = 1
    event.seq = 2
    if let arm { event = try BNHostEvent(serializedBytes: try event.serializedData() + a725_field(arm)) }
    return BNHostMessage.with { $0.hostEvent = event }
}

private func a725_defaults() throws -> UserDefaults {
    let name = "a725.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@Test func a725_unknownValueShowsTheBannerOnce() throws {
    let defaults = try a725_defaults()
    var banners = NewerHosts(build: "build-1", defaults: defaults)

    // What this build knows shows nothing.
    var known = BNApprovalRequested()
    known.options = [.allowOnce, .deny]
    let r1 = banners.received(try a725_hostEvent(arm: nil), from: "home")
    #expect(!r1)
    let r2 = banners.received(BNAgentEvent.with { $0.approvalRequested = known }, from: "home")
    #expect(!r2)
    #expect(!ApprovalChoices.needsNewerApp(known))
    #expect(banners.shown.isEmpty)

    // A new arm of `HostEvent`, of `AgentEvent`, or a new approval option: one banner per host.
    let r3 = banners.received(try a725_hostEvent(arm: 40), from: "home")
    #expect(r3, "a HostEvent arm")
    let r4 = banners.received(try a725_hostEvent(arm: 41), from: "home")
    #expect(!r4, "one banner per host")
    let r5 = banners.received(try BNAgentEvent(serializedBytes: a725_field(900)), from: "studio")
    #expect(r5, "an AgentEvent arm")
    var newer = known
    newer.options.append(.UNRECOGNIZED(9))
    let r6 = banners.received(BNAgentEvent.with { $0.approvalRequested = newer }, from: "office")
    #expect(r6, "an approval option")
    #expect(ApprovalChoices.needsNewerApp(newer))
    #expect(banners.shown == ["home", "studio", "office"])

    // Closed: gone for this build and host, also after a start of the app.
    banners.close("home")
    #expect(banners.shown == ["studio", "office"])
    var again = NewerHosts(build: "build-1", defaults: defaults)
    let r7 = again.received(try a725_hostEvent(arm: 40), from: "home")
    #expect(!r7)
    let r8 = again.received(try a725_hostEvent(arm: 40), from: "studio")
    #expect(r8, "closed for one host only")

    // A new build of the app shows it again.
    var next = NewerHosts(build: "build-2", defaults: defaults)
    let r9 = next.received(try a725_hostEvent(arm: 40), from: "home")
    #expect(r9)
}

/// The session that the real engine recorded on protocol 2 (E713): a host of
/// this schema or an older one never shows the banner, so the Mac's own Local
/// engine never does.
@Test func a725_aRecordedEngineSessionShowsNoBanner() throws {
    let url = repoRoot.appendingPathComponent("tests/fixtures/protocol/v2/session.jsonl")
    let frames = try ReplaySession.lines(url: url).filter { $0.direction == .host }
    var messages = 0
    for line in frames {
        guard case .message(let message) = try FrameCodec.decodeFromHost(line.frame) else { continue }
        messages += 1
        #expect(!NewerHosts.holdsUnknown(message), "frame \(line.n)")
    }
    #expect(messages > 50, "the session holds the host's messages")
}
