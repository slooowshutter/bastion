import BastionKit
import SwiftUI
import Testing
@testable import BastionPhoneUI

@MainActor private final class CheckRead {
    var live = true
    var readCount = 0
    var pull: BNPullRequest? = PhoneShipSample.pullRequest(212)
    var failure: PhoneCreateError?
    var afterRead: () -> Void = {}

    func source(stage: BNWorkspaceStage = .inReview, number: UInt32? = 212) throws -> PhoneShipBar.CheckSource {
        var host = NeedsYouChiefSample.host
        host.work.projects = [.with { $0.projectID = "p"; $0.kind = .git }]
        let target = try #require(PhoneArchiveTarget(.with {
            $0.workspaceID = "workspace"
            $0.projectID = "p"
            $0.branch = "feature"
            $0.state = .ready
        }, on: host))
        return .init(id: .init(
            target: target, chat: "chat", epoch: 1, connection: ObjectIdentifier(self),
            base: "develop", stage: stage, number: number, detail: "Review"
        ), live: { self.live }, read: {
            self.readCount += 1
            if let error = self.failure { throw error }
            self.afterRead()
            var result = BNPullRequestDetails()
            if let pull = self.pull { result.pullRequest = pull }
            return result
        })
    }
}

@MainActor @Test func a3235_inspectionIsExplicitReadOnlyAndNeverInfersPassing() async throws {
    let request = CheckRead()
    let source = try request.source()
    #expect(request.readCount == 0)
    #expect(try await source.fetch() == .checks(PhoneShipSample.passed))
    #expect(request.readCount == 1)
    request.pull = PhoneShipSample.pullRequest(212, checks: [])
    #expect(try await source.fetch() == .note("No checks reported."))
    let ready = try request.source(stage: .readyForPr, number: nil)
    #expect(try await ready.fetch() == .note("Checks appear after a pull request opens."))
    let unnamed = try request.source(number: nil)
    #expect(try await unnamed.fetch() == .note("Open Ship to identify this branch’s pull request."))
    #expect(request.readCount == 2)
}

@MainActor @Test func a3235_lostConnectionOrChangedReviewNeverShowsOldChecks() async throws {
    let request = CheckRead()
    let source = try request.source()
    request.live = false
    await #expect(throws: PhoneCreateError.self) { try await source.fetch() }
    #expect(request.readCount == 0)
    request.live = true
    for changed in [nil, PhoneShipSample.pullRequest(100), PhoneShipSample.pullRequest(212, state: .merged)] {
        request.pull = changed
        await #expect(throws: PhoneCreateError.self) { try await source.fetch() }
    }
    request.pull = PhoneShipSample.pullRequest(212)
    request.failure = .notConnected
    await #expect(throws: PhoneCreateError.notConnected) { try await source.fetch() }
    request.failure = nil
    request.afterRead = { [weak request] in request?.live = false }
    await #expect(throws: PhoneCreateError.self) { try await source.fetch() }
}

@MainActor @Test func a3235_everyReportedStateUsesTheSameLabelsAsShip() async throws {
    let states: [BNCheckState] = [.passed, .failed, .pending, .skipped, .cancelled, .unspecified, .UNRECOGNIZED(123)]
    let labels = states.map { PhoneShipCheckRow.look(for: $0).word }
    #expect(labels == ["Passed", "Failed", "Running", "Skipped", "Cancelled", "Unknown", "Unknown"])
    let request = CheckRead()
    let checks = states.enumerated().map { PhoneShipSample.check("Suite \($0.offset)", $0.element) }
    request.pull = PhoneShipSample.pullRequest(212, checks: checks)
    let source = try request.source()
    #expect(try await source.fetch() == .checks(checks))
}

#if os(macOS)
import AppKit

@MainActor @Test func a3235_narrowBarKeepsTheOriginalActionsAndOffersTheDisclosure() throws {
    let request = CheckRead()
    let source = try request.source(stage: .merged)
    let info = PhoneShipBar.Info(
        target: source.id.target, stage: .merged, number: 212, title: "Merged", detail: "PR #212",
        spokenDetail: "PR #212", checks: source)
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        let bar = PhoneShipBar(info: info, availableHeight: 480) { _ in Issue.record("Unexpected route") }.frame(width: 320)
        let (window, view) = PhoneSnapshot.laidOutView(of: bar, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        let nodes = a3012Nodes(view).map(\.id)
        #expect(nodes.contains("chat.ship.open") && nodes.contains("chat.ship.archive") && nodes.contains("chat.ship.toggle"))
        #expect(!nodes.contains("chat.ship.checks"))
    }
    #expect(request.readCount == 0)
}
#endif
