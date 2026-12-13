import BastionKit
import SwiftUI
import Testing
@testable import BastionPhoneUI

private let sampleNow = Date(timeIntervalSince1970: 1_790_000_000)

private func dashboard(_ rows: [PhoneDrawerRow]) -> PhoneHomeValues {
    let machines = ["home", "work"].map { id in
        var mac = PhoneSample.charlot
        mac.recordID = id
        mac.link = .connected
        return mac
    }
    return .of(rows: rows, needsYou: 0, machines: machines)
}

private func nextRow(_ id: String, _ ms: UInt64, _ state: PhoneAgentState = .idle, host: String = "home") -> PhoneDrawerRow {
    var space = PhoneSample.chatWorkspace
    space.id = id
    space.state = state
    space.name = id
    return PhoneDrawerRow(
        recordID: host, workspace: space, projectID: "repo", chats: [
            PhoneDrawerChat(id: "chat", title: "Check changes", state: state, age: "now", activeMs: ms)
        ])
}

@Test func a3231_newestWorkspacesIncludeOlderIdleAndUnreadChatsAndExcludePendingOrStale() {
    var merged = nextRow("merged", 110)
    merged.stage = .merged
    var rows = [
        nextRow("waiting", 155, .needsYou), nextRow("stopped", 144, .failed), merged, nextRow("zero", 0),
        nextRow("invalid", .max), nextRow("", 120), nextRow("missing", 101, host: "unknown"),
        nextRow("same", 90, .unread, host: "work"), nextRow("same", 89), nextRow("same", 90)
    ]
    rows += (1...7).map { nextRow(String($0), UInt64($0)) }
    var home = dashboard(rows)
    #expect(home.continuations(at: sampleNow).map(\.id) == ["home/same", "work/same", "home/7", "home/6", "home/5", "home/4"])
    home.syncedRecordIDs = ["work"]
    #expect(home.continuations(at: sampleNow).map(\.id) == ["work/same"])
    home.machines[1].link = .problem(.unreachable)
    #expect(home.continuations(at: sampleNow).isEmpty)
}

@Test func a3231_continueTargetsTheMostRecentChatWithTheWorkspaceState() {
    var row = nextRow("parallel", 250, .working)
    row.chats.append(PhoneDrawerChat(id: "idle", title: "Idle", state: .idle, age: "", activeMs: 550))
    row.chats.append(PhoneDrawerChat(id: "active", title: "Running", state: .working, age: "", activeMs: 300))
    let cards = dashboard([nextRow("other", 400), row]).continuations(at: sampleNow)
    #expect(cards.first?.chat.id == "active")
    #expect(cards.first?.touched == 550)
    row.workspace.state = .unread
    #expect(dashboard([row]).continuations(at: sampleNow).first?.chat.id == "idle")
    row.chats = []
    #expect(dashboard([row]).continuations(at: sampleNow).isEmpty)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3231_continueCardOpensExactlyOneChatAtBothTextSizes() throws {
    let cards = dashboard([nextRow("workspace", 400, .working)]).continuations(at: sampleNow)
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var opened = [String]()
        let screen = PhoneHomeContinue(cards: cards, now: sampleNow, shown: false) { row, id in
            guard let id else { return false }
            opened.append(row.id + "." + id)
            return true
        }.frame(width: 320)
        let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        let button = try #require(a3012Nodes(view).first { $0.id == "home.continue.home/workspace.chat" })
        try #require(button.press())
        #expect(opened == ["home/workspace.chat"])
    }
}
#endif
