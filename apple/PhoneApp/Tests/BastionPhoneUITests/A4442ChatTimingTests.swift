import BastionKit
import SwiftUI
import Testing
@testable import BastionPhoneUI

@MainActor private func a4442Reply(
    _ duration: UInt64?, timestamp: UInt64, status: BNTurnStatus = .completed, model: String = "claude-opus-5-5"
) throws -> PhoneChatEntry {
    let text = BNItem.with {
        $0.itemID = "answer"
        $0.kind = .assistantText
        $0.text = "Ready"
        $0.model = model
    }
    var turn = ChatTurn()
    turn.completed = .with {
        $0.status = status
        if let duration { $0.durationMs = duration }
    }
    var state = ChatState()
    state.chat.chatID = "chat"
    state.entries = [
        ChatEntry(id: text.itemID, turnID: "one", tsMs: 1, body: .item(text)),
        ChatEntry(id: "turn-one", turnID: "one", tsMs: timestamp, body: .turn(turn))
    ]
    let blocks = PhoneRoot.chatBlocks(of: .init(
        chatID: "chat", state: state, machine: .home, answers: [:], failed: [],
        timeZone: .gmt, locale: Locale(identifier: "en_US_POSIX")))
    return try #require(blocks.first { $0.id == "turn-one" })
}

@MainActor @Test func a4442_onlyReportedTurnFactsAreShown() throws {
    let reply = try a4442Reply(3_900_000, timestamp: 51_300_000)
    let end = try #require(reply.turnEnd)
    let time = ChatRows.time(51_300_000, timeZone: .gmt, locale: Locale(identifier: "en_US_POSIX"))
    #expect(reply.reply == "Ready")
    #expect(end.phoneCaption(showTimes: true) == "Opus 5.5 at \(time), worked for 1h 5m")
    #expect(end.phoneCaption(showTimes: false) == "Opus 5.5")
    let zero = try a4442Reply(0, timestamp: 0, model: "")
    #expect(zero.turnEnd?.phoneCaption(showTimes: true) == "Worked for 0s")
    let absent = try a4442Reply(nil, timestamp: 0, model: "")
    #expect(absent.turnEnd?.phoneCaption(showTimes: true) == "")
    #expect(absent.reply == "Ready")
    let missing = try a4442Reply(nil, timestamp: 51_300_000, model: "")
    #expect(missing.turnEnd?.phoneCaption(showTimes: true) == time)
    let failed = try a4442Reply(48_000, timestamp: 0, status: .failed)
    #expect(failed.reply == nil)
    #expect(failed.turnEnd?.phoneCaption(showTimes: true) == "Opus 5.5, worked for 48s. Failed")
    #expect(failed.turnEnd?.phoneCaption(showTimes: false) == "Opus 5.5. Failed")
    let interrupted = try a4442Reply(nil, timestamp: 0, status: .interrupted, model: "")
    #expect(interrupted.turnEnd?.phoneCaption(showTimes: false) == "Stopped")
}

#if os(macOS)
import AppKit

@MainActor @Test func a4442_openChatUpdatesAtLargeTextAndNewChatReadsStoredChoice() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var values = ChatValues.sample
    values.chatID = "chat"
    values.blocks = [try a4442Reply(48_000, timestamp: 51_300_000)]
    let screen = ChatScreen(values: values, actions: .none).defaultAppStorage(defaults)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func label(_ root: NSView, _ id: String = "reply.meta.turn-one") -> String? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }?.object.accessibilityLabel?() ?? nil
    }
    await phoneEventually("full spoken turn caption") { label(root)?.contains("worked for 48s") == true }
    #expect(defaults.object(forKey: PhoneChatEntry.timesKey) == nil)
    defaults.set(false, forKey: PhoneChatEntry.timesKey)
    await phoneEventually("the open chat hides timing but retains Copy") {
        label(root) == "Opus 5.5" && label(root, "reply.copy.turn-one") == "Copy reply"
    }
    let reopened = try #require(UserDefaults(suiteName: suite))
    let restored = ChatScreen(values: values, actions: .none).defaultAppStorage(reopened)
    let (other, view) = PhoneSnapshot.laidOutView(of: restored, dynamicTypeSize: .large)
    defer { other.orderOut(nil) }
    await phoneEventually("a fresh view uses the saved preference") { label(view) == "Opus 5.5" }
    defaults.removeObject(forKey: PhoneChatEntry.timesKey)
    await phoneEventually("return to the default immediately") { label(root)?.contains("worked for 48s") == true }
}

@MainActor @Test func a4442_hidingTimesKeepsOwnerAttachmentsAndOtherAuthorNames() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let other = PhoneAuthored.of(.agent, time: "2:15 PM", text: "Review", thread: false)
    var values = ChatValues.sample
    values.blocks = [
        PhoneChatEntry(id: "owner", block: .owner(time: "2:14 PM", text: "Read")),
        PhoneChatEntry(id: "other", block: .authored(other))
    ]
    values.attachmentNames = ["owner": ["sample.pdf"]]
    let screen = ChatScreen(values: values, actions: .none).defaultAppStorage(defaults)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func labels() -> [String] {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).compactMap { $0.object.accessibilityLabel?() ?? nil }
    }
    await phoneEventually("both prompt timestamps are spoken") {
        let spoken = labels()
        return spoken.contains("You, 2:14 PM, Read, Attachment, sample.pdf") && spoken.contains("An agent, 2:15 PM, Review")
    }
    defaults.set(false, forKey: PhoneChatEntry.timesKey)
    await phoneEventually("only the timestamps disappear") {
        let spoken = labels()
        return spoken.contains("You, Read, Attachment, sample.pdf") && spoken.contains("An agent, Review")
            && !spoken.contains { $0.contains("2:14 PM") || $0.contains("2:15 PM") }
    }
}
#endif
