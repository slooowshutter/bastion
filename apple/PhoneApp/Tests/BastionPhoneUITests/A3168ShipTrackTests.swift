import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a3168Values(_ pull: BNPullRequest? = nil, ahead: UInt32 = 1) -> PhoneShipValues {
    var values = PhoneShipSample.values(of: PhoneShipSample.readyID)
    var git = PhoneShipSample.git(ahead: ahead, pullRequest: pull)
    git.branch = values.workspace.branch
    git.linesAdded = 4_103
    git.linesRemoved = 0
    values.git = git
    return values
}

@Test func a3168_usesOnlyCompleteCountsFromTheWatchedBranch() throws {
    var values = a3168Values(ahead: 0)
    let build = try #require(PhoneShipTrack(values))
    #expect(build.marks == [.current, .later, .later, .later])
    #expect(build.changes?.spoken == "Changes, 4103 added, 0 removed")
    #expect(build.next?.contains("No commits") == true)
    values.git?.linesAdded = 0
    #expect(PhoneShipTrack(values)?.changes == .init(added: 0, removed: 0))
    values.git?.clearLinesRemoved()
    #expect(PhoneShipTrack(values)?.changes == nil)
    values.git?.clearLinesAdded()
    #expect(PhoneShipTrack(values)?.changes == nil)
    values.git?.ahead = 1
    let create = try #require(PhoneShipTrack(values))
    #expect(create.marks == [.done, .current, .later, .later])
    #expect(create.next?.contains("committed changes") == true)
}

@Test func a3168_reviewNeedsApprovalPassingChecksAndKnownMergeState() throws {
    let approved = PhoneShipSample.pullRequest(205, review: "APPROVED")
    let values = a3168Values(approved)
    for method in PhoneShip.methods {
        let track = try #require(PhoneShipTrack(values, method: method))
        #expect(track.marks == [.done, .done, .done, .current])
        #expect(track.next == PhoneShip.methodDetail(method, base: values.base))
    }
    for review in ["", "REVIEW_REQUIRED", "CHANGES_REQUESTED", "UNKNOWN"] {
        let pull = PhoneShipSample.pullRequest(205, review: review)
        #expect(PhoneShipTrack(a3168Values(pull))?.marks == [.done, .done, .current, .later])
    }
    for state: BNCheckState in [.pending, .failed, .skipped, .cancelled, .unspecified] {
        let checks = [PhoneShipSample.check("Build", state)]
        let pull = PhoneShipSample.pullRequest(205, checks: checks, review: "APPROVED")
        #expect(PhoneShipTrack(a3168Values(pull))?.marks == [.done, .done, .current, .later])
    }
    for status in ["", "BLOCKED", "DIRTY", "BEHIND", "UNKNOWN"] {
        let pull = PhoneShipSample.pullRequest(205, review: "APPROVED", mergeState: status)
        #expect(PhoneShipTrack(a3168Values(pull))?.marks == [.done, .done, .current, .later])
    }
    var pull = approved
    pull.state = .draft
    #expect(PhoneShipTrack(a3168Values(pull))?.marks == [.done, .current, .later, .later])
    pull.state = .closed
    #expect(PhoneShipTrack(a3168Values(pull))?.marks == [.done, .current, .later, .later])
    pull.state = .merged
    #expect(PhoneShipTrack(a3168Values(pull))?.marks == [.done, .done, .done, .done])
    pull.reviewDecision = ""
    #expect(PhoneShipTrack(a3168Values(pull))?.marks == [.done, .done, .unknown, .done])
    pull.state = .unspecified
    #expect(PhoneShipTrack(a3168Values(pull)) == nil)
}

@Test func a3168_staleMissingAndUnsupportedBranchesStayUnmarked() {
    let original = a3168Values(PhoneShipSample.pullRequest(205, review: "APPROVED"))
    let changes: [(inout PhoneShipValues) -> Void] = [
        { $0.connected = false }, { $0.gitHub = false }, { $0.watchingBranch = false },
        { $0.git = nil }, { $0.gitEnded = "Gone" }, { $0.git?.branch = "wrong" },
        { $0.git?.branch = "" }, { $0.git?.noOrigin = true }, { $0.git?.fetchError = "Failed" },
        { $0.git?.prError = "Unavailable" }, { $0.git?.pullRequest.number = 0 },
    ]
    for change in changes {
        var values = original
        change(&values)
        #expect(PhoneShipTrack(values) == nil)
    }
    let other = PhoneShipSample.details(of: "ws-admin", now: PhoneShipSample.now)
    #expect(PhoneShipTrack(original, details: other) == nil)
    #expect(PhoneShipTrack(a3168Values(), details: other) == nil)
}

@MainActor @Test func a3168_readingTheSheetNeverStartsOrReusesAnotherWatch() async throws {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer() }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let ready = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: PhoneShipSample.readyID)
    await phoneEventually("workspace is ready") { PhoneChangesEntry.available(ready, on: model.hosts) }
    let other = PhoneGitKey(recordID: "different", workspaceID: ready.workspaceID)
    let different = PhoneGitKey(recordID: ready.recordID, workspaceID: "ws-admin")
    model.watchGit(ready)
    await phoneEventually("Ship sees the branch") { model.gits[ready]?.state?.pullRequest.number == 205 }
    let watched = try #require(PhoneRoot.shipValues(of: model, ready))
    #expect(PhoneShipTrack(watched)?.marks == [.done, .done, .done, .current])
    #expect(PhoneRoot.shipValues(of: model, other) == nil)
    #expect(PhoneRoot.shipValues(of: model, different)?.watchingBranch == false)
    #expect(model.gitWatchers == [ready: 1])
    model.unwatchGit(ready)
    let cached = try #require(PhoneRoot.shipValues(of: model, ready))
    #expect(cached.git != nil && PhoneShipTrack(cached) == nil)
    await model.stop()
}

#if os(macOS)
import AppKit

@MainActor @Test func a3168_narrowSheetSpeaksFullCountsAndKeepsExistingControls() {
    let details = PhoneShipSample.details(of: PhoneShipSample.readyID, now: PhoneShipSample.now)
    let sheet = PhoneShipSheet(values: a3168Values(details.pullRequest), details: details, now: PhoneShipSample.now)
        .frame(width: PhoneTheme.Drawer.width)
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        let nodes = a3012Nodes(view)
        func label(_ id: String) -> String? {
            nodes.first(where: { $0.id == id })?.object.accessibilityLabel?() ?? nil
        }
        #expect(label("ship.track") == "Build complete, PR complete, Review complete, Merge current")
        #expect(label("ship.changes") == "Changes, 4103 added, 0 removed")
        #expect(label("ship.merge") != nil && label("ship.method.options") != nil)
    }
}
#endif
