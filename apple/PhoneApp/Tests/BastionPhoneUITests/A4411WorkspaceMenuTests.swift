import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a4411Host() -> PhoneHost {
    var host = NeedsYouChiefSample.host
    host.record.firstHostID = "paired"
    host.host.epoch = 1
    var sample = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 2)
    sample.projects[0].kind = .git
    sample.projects[0].organizationID = "org"
    sample.projects[0].originURL = PhoneShipSample.repository
    sample.workspaces[0].createdMs = 1
    sample.chats[0].createdMs = 2
    sample.chats[0].activeMs = 200
    sample.chats[0].lastTurn = .with {
        $0.status = .failed
        $0.seq = 2
        $0.completedMs = 200
        $0.durationMs = 0
    }
    sample.chats[0].failureSetAside = false
    host.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    host.work.projects = sample.projects
    host.work.workspaces = sample.workspaces
    host.work.chats = sample.chats
    return host
}

@MainActor private func a4411Row(_ host: PhoneHost) throws -> PhoneDrawerRow {
    try #require(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first)
}

@MainActor @Test func a4411_menuFollowsTheCurrentTurnWithoutChangingReadState() throws {
    var host = a4411Host()
    func preview() throws -> PhoneWorkspacePreview {
        PhoneWorkspacePreview(row: try a4411Row(host), machine: "Office")
    }
    let failed = try preview()
    #expect(failed.spoken.contains("Failed · 0s"))
    #expect(!failed.spoken.contains("Unread"))
    #expect(failed.row.chats.first?.unread != nil)
    host.work.chats[0].failureSetAside = true
    #expect(try preview().spoken.contains("Failure set aside"))
    host.work.chats[0].state = .running
    #expect(try preview().spoken.contains("Working"))
    #expect(try !preview().spoken.contains("Failure set aside"))
    host.work.chats[0].state = .limitWait
    #expect(try preview().spoken.contains("Needs you"))
    host.work.chats[0].state = .idle
    host.work.chats[0].clearFailureSetAside()
    host.work.chats[0].lastTurn.status = .completed
    #expect(try preview().spoken.contains("Finished in 0s"))
    host.catchingUp = true
    #expect(try !preview().spoken.contains("Finished"))
    host.work.workspaces[0].branch = ""
    host.work.chats = []
    #expect(try preview().spoken == "Standings tie-break, Idle, Office, 0 chats")
}

@MainActor @Test func a4411_failedTurnStaysFirstAlongsideVerifiedChecksAndPartialCounts() throws {
    var host = a4411Host()
    let id = host.work.workspaces[0].workspaceID
    let url = PhoneShipSample.repository + "/pull/42"
    var progress = BNWorkspaceProgress()
    progress.workspaceID = id
    progress.stage = .inReview
    progress.linesAdded = 0
    progress.left = [
        .with { $0.id = "pr_open"; $0.state = .done; $0.url = url },
        .with { $0.id = "ci"; $0.state = .notDone; $0.who = .github; $0.url = url },
        .with { $0.id = "merge"; $0.state = .notDone; $0.url = url },
    ]
    host.work.progress[id] = progress
    let row = try a4411Row(host)
    let review = try #require(row.review)
    let preview = PhoneWorkspacePreview(row: row, machine: "Office", review: review, displayed: row.displayWorkspace)
    #expect(preview.spoken.hasPrefix("Standings tie-break, Failed · 0s, Office, bern/standings-tie-break"))
    #expect(preview.spoken.contains("1 chat · +0 · In review, #42 · Checks pending"))
    let ambiguous = PhoneWorkspacePreview(row: row, machine: "Office", review: row.currentReview(in: []))
    #expect(!ambiguous.spoken.contains("#42") && !ambiguous.spoken.contains("Checks pending"))
    #if os(macOS)
    let view = VStack {
        preview
        preview.heading
    }
    let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(root)
    for id in ["drawer.workspace.preview", "drawer.workspace.heading"] {
        let node = try #require(nodes.first { $0.id == id })
        let value: (() -> Any?)? = node.object.accessibilityValue
        let label = node.object.accessibilityLabel?() ?? ""
        let text = value?() as? String ?? ""
        #expect(label.contains(preview.spoken) || text.contains(preview.spoken))
    }
    #endif
}
