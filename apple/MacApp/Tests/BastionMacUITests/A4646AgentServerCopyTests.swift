import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

private struct CopyDialer4646: TransportDialer {
    let mac: A3997Fixture
    let snapshot: BNHostSnapshot

    func dial() async throws -> any Transport { Link(base: try await mac.dial(), snapshot: snapshot) }

    private struct Link: Transport {
        let base: any Transport
        let snapshot: BNHostSnapshot

        func send(_ frame: Data) async throws { try await base.send(frame) }
        func close() async { await base.close() }
        func receive() async throws -> Data? {
            guard let frame = try await base.receive() else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame), case .resumeReset = message.body else {
                return frame
            }
            message.resumeReset.epoch = 1
            message.resumeReset.host.snapshot = snapshot
            return try FrameCodec.encode(message)
        }
    }
}

@MainActor @Suite(.serialized)
struct A4646AgentServerCopyTests {
    private let mac = A3997Fixture(kind: "string")
    private let revision = BastionID.make()
    private let badReceipt = Shared(false)
    private let row = "server:Docs"
    private let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.createdMs = 1
        $0.accounts = [.with { $0.agent = "claude"; $0.accountID = BastionID.make(); $0.name = "Work" }]
    }

    private func actions() async -> [String] {
        await mac.wire.commands.compactMap {
            switch $0.command.body {
            case .checkAgentServerCopy(let request): request.expectedRevision.isEmpty ? "review" : "confirm"
            case .agentInventoryAction, .beginMcpLogin, .finishMcpLogin: "unexpected"
            default: nil
            }
        }
    }

    private func visit(
        supported: Bool = true, duplicate: Bool = false, status: String = "connected",
        _ test: @MainActor (AppModel, AgentLoadsState, AgentLoadsState.Keys) async throws -> Void
    ) async throws {
        let mac = mac, owner = owner, revision = revision, badReceipt = badReceipt
        let dialer = CopyDialer4646(mac: mac, snapshot: .with {
            $0.supportsCheckedServerCopy = supported
            $0.organizations = [owner]
            $0.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        })
        await mac.wire.set { command in
            switch command.body {
            case .listAgentInventory(let query):
                let row = BNAgentServer.with {
                    $0.name = "Docs"
                    $0.status = status
                    $0.transport = "http"
                    $0.urlHost = "docs.example.test"
                    $0.sources = ["user"]
                    $0.copyable = true
                }
                return .agentInventory(.with {
                    $0.agent = query.agent
                    $0.account = query.account
                    $0.readMs = query.refresh ? 2 : 1
                    $0.servers = duplicate ? [row, row] : [row]
                })
            case .checkAgentServerCopy(let request):
                guard request.agent == "claude", request.account == "Work", request.organizationID == owner.organizationID,
                      request.organizationCreatedMs == owner.createdMs, request.name == "Docs", request.status == status,
                      request.urlHost == "docs.example.test", request.expectedRevision.isEmpty || request.expectedRevision == revision
                else { return a35Error(.failedPrecondition, "Unrelated request") }
                if badReceipt.value && !request.expectedRevision.isEmpty { return a35Error(.internal, "Private diagnostic") }
                return .agentServerCopy(.with {
                    $0.target = request
                    $0.hubName = "docs"
                    $0.revision = revision
                    if !request.expectedRevision.isEmpty { $0.serverID = BastionID.make() }
                })
            default: return nil
            }
        }
        try await withFixApp { app, _ in
            app.dialer = { _ in dialer }
            var record = try #require(app.hosts["rec-box"]?.record)
            record.id = "studio"
            record.name = "Work Mac"
            record.firstHostID = mac.hostID
            try await app.addHost(record)
            try await a35Until("the pinned host snapshot") {
                LiveMachineTarget.resolve("studio", in: app)?.welcome == mac.hostID
                    && app.hosts["studio"]?.work.organizations == [owner]
            }
            app.work.selectHost("studio")
            let loads = AgentLoadsState(app: app)
            loads.copyVisible = { _ in true }
            loads.follow(hostID: "studio")
            loads.appeared()
            defer { loads.disappeared() }
            try await a35Until("the home inventory") { loads.inventory?.readMs == 1 }
            let keys = try #require(loads.keys)
            try await test(app, loads, keys)
        }
    }

    private func review(_ loads: AgentLoadsState, _ keys: AgentLoadsState.Keys) async throws -> AgentServerCopyReview {
        try #require(loads.canReviewCopy("Docs", shown: keys, visit: loads.copyVisit))
        loads.reviewCopy("Docs", shown: keys, visit: loads.copyVisit)
        try await a35Until("review reply") { loads.busy.isEmpty }
        return try #require(loads.copyReview)
    }

    @Test func a4646_explicitReviewAndOneConfirmationNeverCarryTheOldLogin() async throws {
        try await visit { _, loads, keys in
            #expect(await actions().isEmpty)
            let first = try await review(loads, keys)
            #expect(first.title.contains("Docs") && first.title.contains("docs"))
            #expect(["Work Mac", "Work", "Claude Code", "Studio", "docs.example.test", "original", "Sign in"]
                .allSatisfy { first.detail.contains($0) })
            #expect(!first.detail.contains(revision))
            loads.cancelCopy(first)
            loads.confirmCopy(first)
            loads.perform(.giveToEveryAgent("Docs"), shown: keys)
            let next = try await review(loads, keys)
            loads.confirmCopy(first)
            #expect(loads.copyReview?.id == next.id)
            #expect(await actions() == ["review", "review"])
            loads.confirmCopy(next)
            loads.confirmCopy(next)
            try await a35Until("one receipt") { loads.busy.isEmpty }
            #expect(await actions() == ["review", "review", "confirm"])
            let message = try #require(loads.copyReceipt?.message)
            #expect(message.contains("Added docs") && message.contains("sign in") && !message.contains("connected"))
            #expect(loads.inventory?.servers.first?.inBastion == false)
            #expect(!loads.canReviewCopy("Docs", shown: keys, visit: loads.copyVisit))
        }
    }

    @Test func a4646_lostReceiptDoesNotShareAgainOrDisplayPrivateText() async throws {
        try await visit { _, loads, keys in
            let checked = try await review(loads, keys)
            badReceipt.change { $0 = true }
            loads.confirmCopy(checked)
            try await a35Until("the missing receipt") { loads.busy.isEmpty }
            loads.confirmCopy(checked)
            loads.perform(.giveToEveryAgent("Docs"), shown: keys)
            let error = try #require(loads.rowErrors[row])
            #expect(!error.contains("Private") && error.contains("Check the hub"))
            #expect(loads.copyReview == nil && loads.copyReceipt == nil)
            #expect(!loads.canReviewCopy("Docs", shown: keys, visit: loads.copyVisit))
            #expect(await actions() == ["review", "confirm"])
        }
    }

    @Test func a4646_refreshBackgroundAndReplacementRetireTheExactReview() async throws {
        try await visit { app, loads, keys in
            let old = try await review(loads, keys)
            loads.refresh()
            try await a35Until("the refreshed list") { loads.inventory?.readMs == 2 }
            loads.confirmCopy(old)
            loads.reviewCopy("Docs", shown: keys, visit: old.id)
            let background = try await review(loads, keys)
            loads.copyVisible = { _ in false }
            loads.confirmCopy(background)
            loads.copyVisible = { _ in true }
            loads.confirmCopy(background)
            let replaced = try await review(loads, keys)
            app.hosts["studio"]?.work.organizations[0].accounts[0].accountID = BastionID.make()
            loads.follow(hostID: "studio")
            app.hosts["studio"]?.work.organizations = [owner]
            loads.follow(hostID: "studio")
            loads.confirmCopy(replaced)
            #expect(loads.copyReview == nil && loads.busy.isEmpty)
            #expect(await actions() == ["review", "review", "review"])
        }
    }

    @Test func a4646_aDelayedReviewCannotReachAnotherVisit() async throws {
        try await visit { _, loads, keys in
            await mac.wire.hold { if case .checkAgentServerCopy = $0.body { true } else { false } }
            loads.reviewCopy("Docs", shown: keys, visit: loads.copyVisit)
            try await a35Until("held review") { await actions() == ["review"] }
            loads.disappeared()
            loads.appeared()
            await mac.wire.release()
            loads.refresh()
            try await a35Until("a new inventory after the held review") { loads.inventory?.readMs == 2 }
            #expect(loads.copyReview == nil && loads.busy.isEmpty)
            #expect(await actions() == ["review"])
        }
    }

    @Test func a4646_noNewActionForAnOlderHost() async throws {
        try await visit(supported: false) { _, loads, keys in
            #expect(!loads.needsCheckedCopy("Docs", shown: keys))
            loads.reviewCopy("Docs", shown: keys, visit: loads.copyVisit)
            #expect(loads.busy.isEmpty && loads.copyReview == nil)
            #expect(await actions().isEmpty)
        }
    }

    @Test(arguments: [true, false])
    func a4646_duplicatesAndUnavailableRowsCannotFallBackToLegacyCopy(_ duplicate: Bool) async throws {
        try await visit(duplicate: duplicate, status: duplicate ? "connected" : "failed") { _, loads, keys in
            #expect(loads.needsCheckedCopy("Docs", shown: keys))
            loads.reviewCopy("Docs", shown: keys, visit: loads.copyVisit)
            loads.perform(.giveToEveryAgent("Docs"), shown: keys)
            #expect(loads.busy.isEmpty && loads.copyReview == nil)
            #expect(await actions().isEmpty)
        }
    }
}
