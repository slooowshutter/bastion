import BastionKit
import Foundation
import SwiftUI
import Testing

@testable import BastionPhoneUI

@MainActor
private final class A3151Chat {
    let key = PhoneGitKey(recordID: "one", workspaceID: PhoneShipSample.readyID)
    var host = NeedsYouChiefSample.host
    var values = ChatValues.sample
    var routes: [PhoneRootSheet] = []

    init(_ stage: BNWorkspaceStage = .merged) {
        let merged = PhoneShipSample.merged
        values.workspace = merged.values.workspace
        values.projectID = merged.values.projectID
        values.tabs = [.init(id: values.chatID, title: "Changes", state: .idle, selected: true)]
        values.blocks = [.init(id: "message", block: .agentText([.plain("The changes are ready to review.")]))]
        host.record.id = key.recordID
        host.work.chief = ChiefState()
        host.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
        host.work.projects = [.with {
            $0.organizationID = "org"
            $0.projectID = values.projectID
            $0.kind = .git
            $0.originURL = PhoneShipSample.repository
        }]
        host.work.workspaces = [.with {
            $0.workspaceID = key.workspaceID
            $0.projectID = values.projectID
            $0.branch = values.workspace.branch
            $0.name = values.workspace.name
            $0.state = .ready
        }]
        host.work.chats = [.with { $0.chatID = values.chatID; $0.workspaceID = key.workspaceID; $0.state = .idle }]
        host.work.progress[key.workspaceID] = .with {
            $0.workspaceID = key.workspaceID
            $0.stage = stage
            $0.left = [.with { $0.id = "pr_open"; $0.url = merged.details.pullRequest.url; $0.state = .done }]
        }
    }

    func info(_ git: BNGitState? = nil) -> PhoneShipBar.Info? {
        PhoneShipBar.Info.current(on: [host], key, values: values, git: git)
    }

    func route(_ sheet: PhoneRootSheet) { routes.append(sheet) }
}

@MainActor @Test func a3151_onlyReportedStagesOnThisMacAndWorkspace() throws {
    let chat = A3151Chat()
    let other = A3151Chat(.readyToMerge)
    other.host.record.id = "other"
    chat.values.workspace.name = "Ready to merge"
    chat.values.workspace.detail = "Merged"
    let id = chat.key.workspaceID
    func current() -> PhoneShipBar.Info? {
        PhoneShipBar.Info.current(on: [other.host, chat.host], chat.key, values: chat.values, git: nil)
    }
    let merged = try #require(current())
    #expect(merged.target.id == chat.key && merged.stage == .merged && merged.title == "Merged" && merged.detail == "PR #205")
    chat.host.work.progress[id]?.left = []
    for stage: BNWorkspaceStage in [.readyForPr, .inReview, .readyToMerge, .merged] {
        chat.host.work.progress[id]?.stage = stage
        #expect(current()?.stage == stage)
        #expect(current()?.number == nil)
    }
    for stage: BNWorkspaceStage in [.idea, .building, .closed, .unspecified, .UNRECOGNIZED(123)] {
        chat.host.work.progress[id]?.stage = stage
        #expect(current() == nil)
    }
    chat.host.work.progress[id]?.stage = .inReview
    chat.host.work.progress[id]?.workspaceID = "elsewhere"
    #expect(current() == nil)
    chat.host.work.progress[id] = nil
    #expect(current() == nil)
}

@MainActor @Test func a3151_hiddenWhenChatHostOrProjectIsUnavailable() {
    let chat = A3151Chat()
    let host = chat.host
    let values = chat.values
    #expect(chat.info() != nil)
    for state: BNSessionState in [.starting, .running, .requiresAction, .compacting, .limitWait] {
        chat.host.work.chats[0].state = state
        #expect(chat.info() == nil)
    }
    let conditions: [(inout PhoneHost) -> Void] = [
        { $0.state = .disconnected }, { $0.catchingUp = true }, { $0.row = .unreachable },
        { $0.work.projects[0].chief = true }, { $0.work.projects[0].originURL = "" },
        { $0.work.organizations[0].gitLoginID = "" }, { $0.work.workspaces[0].state = .archived },
        { $0.work.chats[0].pendingApprovals = 1 }, { $0.work.chats[0].workspaceID = "another" },
    ]
    for change in conditions {
        chat.host = host
        change(&chat.host)
        #expect(chat.info() == nil)
    }
    chat.host = host
    let changing: [(inout ChatValues) -> Void] = [
        { $0.blocks = [] }, { $0.running = true }, { $0.thread = true }, { $0.connected = false },
        { $0.catchingUp = true }, { $0.tabs[0].selected = false }, { $0.tabs[0].state = .needsYou },
        { $0.projectID = "elsewhere" }, { $0.workspace.branch = "elsewhere" }, { $0.chatID = "elsewhere" },
    ]
    for change in changing {
        chat.values = values
        change(&chat.values)
        #expect(chat.info() == nil)
    }
}

@MainActor @Test func a3151_countsChecksAndReferencesComeFromCurrentFacts() {
    let chat = A3151Chat(.inReview)
    let id = chat.key.workspaceID
    let valid = PhoneShipSample.repository + "/pull/205"
    for invalid in [
        "http://github.com/o/r/pull/205", "https://name@github.com/o/r/pull/205",
        "https://example.com/o/r/pull/205", valid + "/checks", valid + "extra",
        PhoneShipSample.repository + "/pull/0", PhoneShipSample.repository + "/pull/4294967296",
    ] {
        chat.host.work.progress[id]?.left[0].url = invalid
        #expect(chat.info()?.title == "In review" && chat.info()?.number == nil)
    }
    chat.host.work.progress[id]?.left = [.with { $0.id = "ci"; $0.state = .notDone; $0.text = "3 checks run"; $0.url = valid }]
    #expect(chat.info()?.title == "In review" && chat.info()?.detail == "3 checks run")
    chat.host.work.progress[id]?.left.append(.with { $0.id = "merge"; $0.url = valid; $0.state = .notDone })
    var git = PhoneShipSample.git(of: id)
    #expect(chat.info(git)?.detail == "PR #205 · All 3 passed")
    git.pullRequest.number += 1
    #expect(chat.info(git) == nil)
    git = PhoneShipSample.git(of: id)
    git.prError = "Unavailable"
    #expect(chat.info(git) == nil)
    chat.host.work.progress[id]?.stage = .readyForPr
    chat.host.work.progress[id]?.left = []
    #expect(chat.info(PhoneShipSample.git(ahead: 2))?.detail == "2 commits")
    chat.host.work.progress[id]?.linesAdded = 5_643
    #expect(chat.info()?.detail == "")
    chat.host.work.progress[id]?.linesRemoved = 91
    #expect(chat.info()?.detail == "+5.6k −91" && chat.info()?.spokenDetail == "5643 added, 91 removed")
}

@MainActor @Test func a3151_mergedSheetRejectsWrongOrStaleTarget() {
    let chat = A3151Chat()
    let merged = PhoneShipSample.merged
    var git = PhoneGit(state: merged.values.git)
    func target() -> PhoneArchiveTarget? {
        PhoneShip.mergedTarget(on: [chat.host], chat.key, git: git, pull: merged.details.pullRequest)
    }
    #expect(target()?.id == chat.key)
    git.ended = "Ended"
    #expect(target() == nil)
    git.ended = nil
    git.state?.pullRequest.state = .open
    #expect(target() == nil)
    git.state?.pullRequest.state = .merged
    git.state?.pullRequest.number += 1
    #expect(target() == nil)
    git.state = merged.values.git
    git.state?.branch = "elsewhere"
    #expect(target() == nil)
    git.state = merged.values.git
    chat.host.catchingUp = true
    #expect(target() == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3151_barButtonsOnlyOpenExistingSheetsAndNeverWatchGit() throws {
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        let chat = A3151Chat()
        var entry = PhoneShipSample.entry
        entry.watch = { _ in Issue.record("The bar started a Git watch") }
        entry.bar = { _ in chat.info() }
        let screen = ChatScreen(values: chat.values, actions: .none, ship: entry)
            .environment(\.phoneShipRoute, { chat.route($0) })
            .frame(width: 320)
        let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        let nodes = a3012Nodes(view)
        let open = try #require(nodes.first { $0.id == "chat.ship.open" })
        let archive = try #require(nodes.first { $0.id == "chat.ship.archive" })
        let info = try #require(chat.info())
        #expect(chat.routes.isEmpty)
        #expect(open.press() && archive.press())
        #expect(chat.routes == [.ship(chat.key), .archive(info.target)])
        if let folder = ProcessInfo.processInfo.environment["A3151_SHOTS"], !folder.isEmpty {
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            let path = URL(fileURLWithPath: folder, isDirectory: true)
            try png.write(to: path.appendingPathComponent(size == .large ? "bar.png" : "bar-large.png"))
        }
        chat.host.state = .disconnected
        _ = archive.press()
        _ = open.press()
        #expect(chat.routes.count == 2)
    }
}

@MainActor @Test func a3151_mergedSheetOffersOnlyTheMatchingArchivePreview() throws {
    let chat = A3151Chat()
    let merged = PhoneShipSample.merged
    let screen = PhoneShipSheet(
        values: merged.values, details: merged.details, now: PhoneShipSample.now,
        archive: { PhoneShip.mergedTarget(on: [chat.host], chat.key, git: PhoneGit(state: merged.values.git), pull: $0) }
    ).environment(\.phoneShipRoute, { chat.route($0) })
    let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .large)
    defer { withExtendedLifetime(window) {} }
    let nodes = a3012Nodes(view)
    let info = try #require(chat.info())
    let archive = try #require(nodes.first { $0.id == "ship.archive" })
    #expect(chat.routes.isEmpty && archive.press())
    #expect(chat.routes == [.archive(info.target)])
    chat.host.work.workspaces[0].branch = "different"
    _ = archive.press()
    #expect(chat.routes.count == 1)
}
#endif
