import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private func a4176Observation() -> (PhoneShipValues, BNPullRequestDetails) {
    let now = PhoneShipSample.now
    var values = PhoneShipSample.values(of: "ws-f1")
    var details = PhoneShipSample.details(of: values.workspace.id, now: now)
    let pull = PhoneShipSample.pullRequest(209, checks: [
        PhoneShipSample.check("Build", .passed),
        PhoneShipSample.check("Lint", .failed),
        PhoneShipSample.check("Simulator", .pending),
        PhoneShipSample.check("Unit tests", .passed),
    ])
    var git = PhoneShipSample.git(ahead: 1, pullRequest: pull)
    git.branch = values.workspace.branch
    git.checkTimings = [
        .with {
            $0.startedAt = PhoneShipSample.time(ago: 100, now: now)
            $0.completedAt = PhoneShipSample.time(ago: 59, now: now)
        },
        .with {
            $0.startedAt = PhoneShipSample.time(ago: 120, now: now)
            $0.completedAt = PhoneShipSample.time(ago: 48, now: now)
        },
        .with { $0.startedAt = PhoneShipSample.time(ago: 123, now: now) },
        BNCheckTiming(),
    ]
    values.git = git
    details.pullRequest = pull
    return (values, details)
}

#if os(macOS)
import AppKit

@MainActor private func a4176Labels(_ values: PhoneShipValues, _ details: BNPullRequestDetails) -> Set<String> {
    let sheet = PhoneShipSheet(values: values, details: details, now: PhoneShipSample.now)
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let checks = a3012Nodes(view).filter { $0.id == "ship.check" }
    #expect(checks.count == 4)
    #expect(checks.allSatisfy { $0.object.isAccessibilityEnabled?() == true })
    return Set(checks.compactMap { $0.object.accessibilityLabel?() ?? nil })
}

@MainActor @Test func a4176_shipSpeaksOnlyReportedDurationsAndKeepsCheckLinks() {
    let (values, details) = a4176Observation()
    let measured = a4176Labels(values, details)
    #expect(measured == ["Build, Passed, 41s", "Lint, Failed, 1m 12s", "Simulator, Running, 2m 3s", "Unit tests, Passed"])

    let untimed: Set<String> = ["Build, Passed", "Lint, Failed", "Simulator, Running", "Unit tests, Passed"]
    let stale: [(inout PhoneShipValues) -> Void] = [
        { $0.git?.checkTimings = [] },
        { $0.git?.checkTimings.removeLast() },
        { $0.git?.prError = "Unavailable" },
        { $0.git?.branch = "another" },
        { $0.watchingBranch = false },
        { $0.connected = false },
        { $0.gitEnded = "Disconnected" },
        { $0.git?.clearPullRequest() },
    ]
    for edit in stale {
        var changed = values
        edit(&changed)
        #expect(a4176Labels(changed, details) == untimed)
    }
    var other = details
    other.pullRequest.number += 1
    #expect(a4176Labels(values, other) == untimed)
    other = details
    other.pullRequest.url += "/another"
    #expect(a4176Labels(values, other) == untimed)
}
#endif

@MainActor @Test func a4176_newCheckTimesDoNotInvalidateWorkspaceChanges() async throws {
    let temp = try PhoneTempFolder().make()
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer() },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); temp.remove() } }
    let key = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: FixtureChanges.id)
    await phoneEventually("Current workspace") { PhoneChangesEntry.available(key, on: model.hosts) }
    model.watchGit(key)
    defer { model.unwatchGit(key) }
    await phoneEventually("Watched totals") { model.gits[key]?.state?.hasLinesAdded == true }
    let entry = try #require(PhoneShipChanges.entry(model, key))
    let source = try #require(entry.source())
    let git = try #require(a4176Observation().0.git)
    model.gits[key]?.state?.pullRequest = git.pullRequest
    model.gits[key]?.state?.checkTimings = git.checkTimings
    #expect(entry.source() != nil)
    #expect(try await source.list() == FixtureChanges.summary)
    model.gits[key]?.state?.linesAdded += 1
    #expect(entry.source() == nil)
}
