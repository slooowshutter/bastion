import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4235_liveReviewCanVetoTheReadyStage() {
    let ready = PhoneShipSample.git(of: PhoneShipSample.readyID)
    var progress = BNWorkspaceProgress()
    progress.stage = .readyToMerge
    func stage(_ git: BNGitState?) -> String? {
        PhoneRoot.checkedStage(progress, branch: "topic", running: false, git: git)
    }
    #expect(stage(nil) == "Ready to merge")
    #expect(stage(ready) == "Ready to merge")
    #expect(PhoneShip.summary(git: ready, stage: .readyToMerge).tone == .ready)
    #expect(PhoneShip.summary(git: ready, stage: .inReview).tone != .ready)
    let blockers: [(inout BNGitState) -> Void] = [
        { $0.unpushed = 1 }, { $0.uncommitted = 1 }, { $0.noOrigin = true }, { $0.clearPullRequest() },
        { $0.fetchError = "Unavailable" }, { $0.prError = "Unavailable" }, { $0.pullRequest.conflicts = true },
        { $0.pullRequest.reviewDecision = "REVIEW_REQUIRED" }, { $0.pullRequest.reviewDecision = "CHANGES_REQUESTED" },
        { $0.pullRequest.mergeState = "BEHIND" }, { $0.pullRequest.mergeState = "BLOCKED" },
        { $0.pullRequest.mergeState = "" }, { $0.pullRequest.mergeState = "UNKNOWN" },
        { $0.pullRequest.state = .unspecified }, { $0.pullRequest.checksPassed += 1 }
    ]
    for edit in blockers {
        var git = ready
        edit(&git)
        #expect(stage(git) == nil)
        let summary = PhoneShip.summary(git: git, stage: .readyToMerge)
        #expect(summary.tone != .ready && !summary.detail.localizedCaseInsensitiveContains("ready to merge"))
    }
}

@Test func a4235_mixedAndCancelledChecksAreNotPassedOrSkipped() {
    let pass = PhoneShipSample.check("Build", .passed)
    let cancel = PhoneShipSample.check("Test", .cancelled)
    let skip = PhoneShipSample.check("Optional", .skipped)
    let unknown = PhoneShipSample.check("Preview", .UNRECOGNIZED(123))
    for (rows, expected) in [
        ([cancel], "1 cancelled"), ([unknown], "Status unknown"),
        ([pass, cancel], "1 passed · 1 cancelled"), ([skip, cancel], "1 skipped · 1 cancelled"),
        ([pass, skip, unknown], "1 passed · 1 skipped · Status unknown")
    ] {
        let pull = PhoneShipSample.pullRequest(7, checks: rows)
        #expect(PhoneShip.checksSummary(pull) == expected)
        let git = PhoneShipSample.git(ahead: 1, pullRequest: pull)
        let summary = PhoneShip.summary(git: git, stage: .readyToMerge)
        #expect(summary.detail == expected && summary.tone != .ready)
    }
}

#if os(macOS)
import AppKit

@MainActor @Test func a4235_blockedFixtureDisplaysReviewRequiredAndDropsAnEndedWatch() async throws {
    let temp = try PhoneTempFolder().make()
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer() },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); temp.remove() } }
    let key = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: "ws-admin")
    func entry() -> PhoneShipEntry? { PhoneRoot.shipEntry(of: model, key) }
    await phoneEventually("Current workspace") { PhoneShip.target(on: model.hosts, key) != nil }
    let initial = try #require(entry())
    initial.watch(true)
    await phoneEventually("Blocked review") { model.gits[key]?.state?.pullRequest.mergeState == "BLOCKED" }
    let values = try #require(PhoneRoot.shipValues(of: model, key))
    let blocked = try #require(entry())
    #expect(values.git?.pullRequest.checksPassed == 3)
    #expect(blocked.summary.detail == "Review required")
    let screen = ChatsSheet(workspace: values.workspace, tabs: ChatValues.sample.tabs, select: { _ in },
                            openTerminal: {}, ship: blocked).frame(width: 320)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let chip = try #require(a3012Nodes(root).first { $0.id == "chats.ship" })
    #expect(chip.object.accessibilityLabel?() == "Pull request #212, Review required")
    model.received(.ended(workspaceID: key.workspaceID, code: .notFound, message: "Ended"), recordID: key.recordID)
    #expect(model.gits[key]?.state != nil)
    #expect(entry()?.summary == initial.summary)
}
#endif
