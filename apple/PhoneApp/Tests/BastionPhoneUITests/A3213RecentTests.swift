import Foundation
import SwiftUI
import Testing
@testable import BastionPhoneUI

private let a3213Time: UInt64 = 1_790_000_000_000
private let a3213Now = Date(timeIntervalSince1970: Double(a3213Time) / 1000)

private func a3213Row(_ record: String, _ id: String, _ chat: String, _ ms: UInt64) -> PhoneDrawerRow {
    var workspace = PhoneSample.chatWorkspace
    workspace.id = id
    workspace.machine = record == "home" ? .home : .work
    return PhoneDrawerRow(recordID: record, workspace: workspace, projectID: "repo", chats: [
        PhoneDrawerChat(id: chat, title: "Check changes", state: .working, age: "now", activeMs: ms)
    ])
}

@Test func a3213_recentKeepsMostRecentChatPerWorkspaceAndRoutesByHost() {
    var one = a3213Row("home", "same", "latest", a3213Time)
    one.chats.append(PhoneDrawerChat(id: "old", title: "Earlier", state: .failed, age: "1m", activeMs: a3213Time - 60000))
    let two = a3213Row("work", "same", "latest", a3213Time - PhoneActivity.hourMs)
    let other = a3213Row("home", "other", "new", a3213Time - 1)
    let rows = [two, other, one, two, a3213Row("home", "invalid", "unknown", 0), a3213Row("work", "future", "future", .max)]
    let activity = PhoneActivity(home: .of(rows: rows, needsYou: 0, machines: []), now: a3213Now)
    #expect(activity.count == 4 && activity.invalidTimes)
    #expect(activity.recent.map(\.row.id) == ["home/same", "home/other", "work/same"])
    #expect(activity.recent.map(\.chat.id) == ["latest", "new", "latest"])
}

@Test func a3213_activeChatCountIncludesParallelTurnsButNeverAnotherMachineOrStaleRows() {
    var machine = PhoneSample.charlot
    machine.recordID = "home"
    machine.link = .connected
    machine.workspaces = 1
    var row = a3213Row("home", "ws", "one", a3213Time)
    row.chats.append(PhoneDrawerChat(id: "two", title: "", state: .working, age: ""))
    row.chats.append(PhoneDrawerChat(id: "stopped", title: "", state: .needsYou, age: ""))
    let other = a3213Row("work", "ws", "three", a3213Time)
    var home = PhoneHomeValues.of(rows: [other, row, row], needsYou: 0, machines: [machine])
    #expect(home.machineSummary(machine) == "Connected · 1 workspace · 2 agents working")
    home.syncedRecordIDs = ["work"]
    #expect(home.machineSummary(machine) == "Catching up…")
    machine.link = .problem(.unreachable)
    #expect(home.machineSummary(machine) == machine.stateWord)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3213_recentButtonOpensTheExactChatAtBothTextSizes() throws {
    let rows = [a3213Row("work", "ws", "one", a3213Time), a3213Row("home", "ws", "one", a3213Time)]
    let activity = PhoneActivity(home: .of(rows: rows, needsYou: 0, machines: []), now: a3213Now)
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var opened = [PhoneChatRef]()
        let screen = PhoneRecent(updates: activity.recent, now: a3213Now) { row, id in
            guard let id else { return false }
            opened.append(PhoneChatRef(recordID: row.recordID, chatID: id))
            return true
        }.frame(width: 320)
        let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        let button = try #require(a3012Nodes(view).first { $0.id == "home.recent.work/ws.one" })
        try #require(button.press())
        #expect(opened == [PhoneChatRef(recordID: "work", chatID: "one")])
    }
}
#endif
