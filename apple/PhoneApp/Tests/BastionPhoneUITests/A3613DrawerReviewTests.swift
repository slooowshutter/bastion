import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3613Host(_ setup: A710Setup) throws -> PhoneHost {
    var host = try #require(setup.model.hosts.first)
    host.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    host.work.projects[0].kind = .git
    host.work.projects[0].organizationID = "org"
    host.work.projects[0].originURL = "git@github.com:team/board.git"
    var progress = BNWorkspaceProgress()
    progress.workspaceID = "ws-1"
    progress.stage = .inReview
    progress.left = [
        .with { $0.id = "pr_open"; $0.state = .done; $0.url = "https://github.com/team/board/pull/449" },
        .with { $0.id = "merge"; $0.state = .notDone },
    ]
    host.work.progress[progress.workspaceID] = progress
    return host
}

@MainActor @Test func a3613_onlyConsistentCurrentProgressHasAMarkEvenWhenBusy() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let connection = try #require(setup.model.connection(ofRecord: setup.record.id))
    var host = try a3613Host(setup)
    func source() -> PhoneDrawerGroups { PhoneDrawerGroups(host, machine: "Home", connection: connection) }
    func row() -> PhoneDrawerRow? { PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first }
    func mark() -> PhoneDrawerReview? { row()?.currentReview(in: [source()]) }

    let original = try #require(row())
    #expect(original.workspace.state == .working && original.stageAction == nil)
    #expect(mark()?.spoken == "In review, pull request 449")
    #expect(original.currentReview(in: [source(), source()]) == nil)
    #expect(original.currentReview(in: [PhoneDrawerGroups(host, machine: "Home", connection: nil)]) == nil)
    host.work.chats[0].state = .requiresAction
    host.work.chats[0].pendingApprovals = 1
    #expect(row()?.workspace.state == .needsYou && mark()?.number == 449)
    host.catchingUp = true
    #expect(mark() == nil && original.currentReview(in: [source()]) == nil)
    host.catchingUp = false
    host.state = .disconnected
    #expect(mark() == nil)
    host.state = .ready
    host.host.epoch = (host.host.epoch ?? 0) &+ 1
    #expect(original.currentReview(in: [source()]) == nil && mark()?.number == 449)
    host.work.progress["ws-1"]?.stage = .readyToMerge
    #expect(mark()?.title == "In review, #449")
    for stage: BNWorkspaceStage in [.merged, .closed, .readyForPr, .UNRECOGNIZED(123)] {
        host.work.progress["ws-1"]?.stage = stage
        #expect(mark() == nil)
    }
    host.work.progress["ws-1"]?.stage = .inReview
    host.work.progress["ws-1"]?.left[1].state = .done
    #expect(mark() == nil)
    host.work.progress["ws-1"]?.left[1].state = .unknown
    #expect(mark() == nil)
    host.work.progress["ws-1"]?.left.removeLast()
    #expect(mark() == nil)
    host = try a3613Host(setup)
    host.work.workspaces[0].state = .restoring
    #expect(mark() == nil)
    host.work.workspaces[0].state = .ready
    #expect(mark()?.number == 449)
    host.work.projects[0].chief = true
    #expect(mark() == nil)
    host.work.projects[0].chief = false
    host.work.projects.append(host.work.projects[0])
    #expect(mark() == nil)
}

@MainActor @Test func a3613_onlyTheMatchingProjectAndConsistentPullLinksGetANumber() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let hosts = PhoneDrawerGroups.live(setup.model)
    var host = try a3613Host(setup)
    func row() throws -> PhoneDrawerRow {
        try #require(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first)
    }
    let numbered = try #require(try row().currentReview(in: hosts))
    #expect(numbered.number == 449)
    host.work.projects[0].originURL = "https://github.com/team/another"
    #expect(try row().currentReview(in: hosts)?.title == "In review")
    host.work.projects[0].originURL = "https://github.com/team/board"
    for link in ["https://github.com/team/other/pull/449", "https://github.com/team/board/pull/4", "https://example.org"] {
        host.work.progress["ws-1"]?.left[1].url = link
        #expect(try row().currentReview(in: hosts)?.spoken == "In review")
    }
    host.work.progress["ws-1"]?.left[1].url = ""
    host.work.progress["ws-1"]?.left[0].url = ""
    let unnumbered = try #require(try row().currentReview(in: hosts))
    #expect(unnumbered.title == "In review" && unnumbered.number == nil)
    #if os(macOS)
    let space = try row()
    let view = VStack {
        HStack {
            Text(space.workspace.name).lineLimit(1)
            PhoneDrawerReviewMark(review: numbered)
            Text(space.workspace.age)
        }
        PhoneWorkspacePreview(row: space, machine: "Home", review: unnumbered)
    }
    .frame(width: 284)
    .environment(\.dynamicTypeSize, PhoneTheme.largestTextSize)
    let image = try phonePicture(view)
    #expect(image.pixelsWide > 0 && image.pixelsHigh > 0)
    #endif
}
