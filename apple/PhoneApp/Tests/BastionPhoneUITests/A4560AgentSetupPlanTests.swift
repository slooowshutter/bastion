import Foundation
import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
private typealias Checks = PhoneToolsComparisonChecks

/// Only the second Mac is missing Claude and Codex. A mismatched account is an unavailable check.
private struct SetupDialer: TransportDialer {
    let fixture: FixtureDialer
    let incomplete: Bool
    var endpoint: URL? { fixture.endpoint }

    func dial() async throws -> any Transport {
        Link(inner: try await fixture.dial(), incomplete: incomplete)
    }

    struct Link: Transport {
        let inner: any Transport
        let incomplete: Bool

        func send(_ frame: Data) async throws { try await inner.send(frame) }
        func close() async { await inner.close() }

        func receive() async throws -> Data? {
            guard let frame = try await inner.receive() else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame),
                  case .agentStatus(let original) = message.commandResult.result else { return frame }
            var status = BNAgentStatus()
            status.agentID = original.agentID
            status.account = incomplete && original.agentID == "codex" ? "different" : original.account
            message.commandResult.agentStatus = status
            return try FrameCodec.encode(message)
        }
    }
}

@MainActor private final class SetupPair {
    let folder: PhoneTempFolder
    let model: PhoneModel
    let home = FixtureWorld()
    let work = FixtureWorld()
    let checks = Checks()
    var writes = [String]()

    init(incomplete: Bool = false) throws {
        folder = try PhoneTempFolder().make()
        try folder.records.save([FixtureHost.record, FixtureToolComparison.record])
        model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
            colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { [work, home] url in
                if url == FixtureHost.awayEndpoint {
                    return SetupDialer(fixture: FixtureDialer(world: work, comparison: .work), incomplete: incomplete)
                }
                return FixtureDialer(world: home, comparison: .home)
            }, hasTailnet: { true }, timing: phoneTestTiming)
        model.start()
        model.setActive(true, chatID: nil)
    }

    func stop() async {
        checks.clear()
        await model.stop()
        folder.remove()
    }

    var machines: [PhoneMachineRow] {
        PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    }

    var options: [Checks.Target] { Checks.options(machines, model: model) }

    var review: Checks.Review? {
        checks.review(for: checks.selection(options), machines: machines, model: model)
    }

    func act(_ action: Checks.Action, _ shown: Checks.Review, succeeds: Bool = true) {
        checks.apply(action, to: shown, machines: machines, model: model) { command in
            writes.append(command)
            return succeeds
        }
    }

    func check() async throws -> Checks.Review {
        await phoneEventually("Paired clocks and registries") {
            self.review != nil && self.options.allSatisfy { $0.mac.checks["codex"] == .unchecked }
        }
        let shown = try #require(review)
        act(.check, shown)
        act(.check, shown)
        await phoneEventually("Explicit comparison completed") { self.review?.plan != nil }
        return try #require(review)
    }
}

@MainActor @Test func a4560_copyOnlyTheReviewedStepOfAnExplicitPair() async throws {
    let scene = try SetupPair()
    defer { Task { await scene.stop() } }
    let first = try await scene.check()
    #expect(first.plan?.steps.map(\.id) == ["claude", "codex"])
    #expect(first.plan?.second.name == "Work Mac")
    scene.act(.move("codex", up: true), first)
    let moved = try #require(scene.review)
    #expect(moved.plan?.steps.map(\.id) == ["codex", "claude"])
    scene.act(.copy("claude"), first)
    scene.act(.skip("codex"), moved)
    let skipped = try #require(scene.review)
    scene.act(.copy("codex"), skipped)
    #expect(skipped.plan?.skipped.map(\.id) == ["codex"])
    #expect(scene.writes.isEmpty)
    scene.act(.restore("codex"), skipped)
    let restored = try #require(scene.review)
    #expect(restored.plan == first.plan)
    scene.act(.copy("claude"), first)
    scene.act(.copy("custom"), restored)
    scene.act(.copy("codex"), restored)
    let command = try #require(AgentInstall.commands["codex"])
    #expect(scene.writes == [command])
    #expect(scene.review?.feedback?.contains("Copied") == true)
    scene.act(.copy("codex"), try #require(scene.review), succeeds: false)
    #expect(scene.review?.feedback?.contains("Couldn’t") == true)
    #expect(await scene.home.agentChecks.count == 2)
    #expect(await scene.work.agentChecks.count == 2)
    let previous = try #require(scene.review)
    let refreshed = try await scene.check()
    #expect(refreshed.plan == first.plan)
    #expect(refreshed.feedback == nil)
    scene.act(.copy("codex"), previous)
    scene.act(.check, previous)
    #expect(scene.writes == [command, command])
    #expect(!scene.checks.busy)
    #expect(await scene.work.agentChecks.count == 4)
}

@MainActor @Test func a4560_swappingAndClosingRetireOldCommandsAndRetainSignInScope() async throws {
    let scene = try SetupPair()
    defer { Task { await scene.stop() } }
    let first = try await scene.check()
    scene.checks.select(FixtureToolComparison.record.id, first: true, from: scene.options)
    #expect(scene.review?.plan == nil)
    scene.act(.copy("claude"), first)
    let swapped = try await scene.check()
    #expect(swapped.plan?.steps.isEmpty == true)
    #expect(swapped.plan?.loggedOut == ["Codex"])
    #expect(swapped.plan?.second.name == "Home Mac")
    scene.checks.clear()
    #expect(scene.review?.plan == nil)
    scene.act(.check, swapped)
    #expect(!scene.checks.busy)
    #expect(scene.writes.isEmpty)
}

@MainActor @Test func a4560_staleClockGenerationOrRegistryBlocksThePresentedPlan() async throws {
    let scene = try SetupPair(incomplete: true)
    defer { Task { await scene.stop() } }
    let shown = try await scene.check()
    #expect(shown.plan?.steps.map(\.id) == ["claude"])
    #expect(shown.plan?.second.checks["codex"] == .unchecked)
    #expect(shown.plan?.loggedOut.isEmpty == true)
    scene.model.setActive(false, chatID: nil)
    scene.act(.copy("claude"), shown)
    scene.act(.check, shown)
    #expect(scene.review == nil)
    scene.model.setActive(true, chatID: nil)
    let right = try #require(shown.pair.last)
    var replaced = shown.pair
    replaced[replaced.index(before: replaced.endIndex)] = Checks.Target(
        link: right.link, registry: ~right.registry, mac: right.mac)
    #expect(scene.checks.review(for: replaced, machines: scene.machines, model: scene.model) == nil)
    scene.model.modelListsConnection[right.mac.id, default: 0] += 1
    scene.act(.copy("claude"), shown)
    scene.act(.skip("claude"), shown)
    scene.act(.check, shown)
    #expect(!scene.checks.busy)
    #expect(scene.writes.isEmpty)
    #expect(await scene.home.agentChecks.count == 2)
    #expect(await scene.work.agentChecks.count == 2)
}

#if os(macOS)
@MainActor @Test func a4560_compactSetupHasNamedAccessibleStepsAndNoPassiveChecks() async throws {
    let scene = try SetupPair()
    defer { Task { await scene.stop() } }
    await phoneEventually("Both paired Macs ready") { scene.review != nil }
    let screen = PhoneToolsComparison(model: scene.model, machines: scene.machines)
    let (window, view) = PhoneSnapshot.laidOutView(of: VStack { screen }.frame(width: 284),
                                                   dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    @MainActor func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "tools." + id }
    }
    #expect(node("compare")?.press() == true)
    await phoneEventually("Expanded") { node("compare.check") != nil }
    #expect(node("plan.title") == nil)
    #expect(await scene.home.agentChecks.isEmpty)
    #expect(await scene.work.agentChecks.isEmpty)
    #expect(node("compare.check")?.press() == true)
    await phoneEventually("Two steps") { node("plan.copy.codex") != nil }
    let button = try #require(node("plan.copy.codex"))
    let label = button.object.accessibilityLabel?() ?? ""
    #expect(label.contains("Codex") && label.contains("Work Mac"))
    #expect(node("plan.up.codex")?.press() == true)
    await phoneEventually("Codex is first") {
        guard let step = node("plan.step.codex") else { return false }
        let label = step.object.accessibilityLabel?() ?? ""
        let value: (() -> Any?)? = step.object.accessibilityValue
        return label.contains("1. Install Codex") || (value?() as? String)?.contains("1. Install Codex") == true
    }
    #expect(node("plan.skip.codex")?.press() == true)
    await phoneEventually("Restore") { node("plan.restore.codex") != nil }
    #expect(node("plan.copy.codex") == nil)
    #expect(node("plan.restore.codex")?.press() == true)
    await phoneEventually("Restored") { node("plan.copy.codex") != nil }
    #expect(node("compare")?.press() == true)
    await phoneEventually("Plan hidden") { node("plan.title") == nil }
    #expect(await scene.home.agentChecks.count == 2)
    #expect(await scene.work.agentChecks.count == 2)
}
#endif
#endif
