import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4398_reconnectedMacRejectsOldReviewAndMissingTargetCannotUseOrdinaryRun() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let host = IdeasHost.firstRecord(of: setup.model)
    let first = try #require(host.retryMachine?())
    let send = try #require(host.runReviewedBuild)
    let start = BNStartBuild.with {
        $0.askID = BastionID.make()
        $0.ideaID = BastionID.make()
        $0.projectID = BastionID.make()
    }
    _ = try await send(first, start)
    await setup.host.dropAll()
    await phoneEventually("Reconnected with a fresh host snapshot") {
        guard let next = host.retryMachine?() else { return false }
        return first.commandGeneration != next.commandGeneration
    }
    await #expect(throws: ConnectionError.stopped) { try await send(first, start) }
    setup.model.modelListsConnection[setup.record.id] = 0
    #expect(host.retryMachine?() == nil)
    await #expect(throws: ConnectionError.stopped) { try await host.run(.startBuild(start)) }
    let calls = await setup.host.commands.filter { if case .startBuild = $0 { true } else { false } }
    #expect(calls == [.startBuild(start)])
}

@MainActor @Test func a4398_ideaAndExplicitFailedPostResendUseOnlyTheReviewedLink() async throws {
    let ordinary = A1803Host()
    let builds = A1803Host()
    let target = PhoneMachineLink.ID(
        source: .init(recordID: BastionID.make(), hostID: BastionID.make(), connection: ObjectIdentifier(builds), generation: 1),
        commandGeneration: 2, device: "phone", epoch: 1)
    var host = ordinary.seam
    host.retryMachine = { target }
    host.runReviewedBuild = { link, start in
        #expect(link == target)
        return try await builds.seam.run(.startBuild(start))
    }
    let suite = "a4398.\(BastionID.make())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let videos = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    let store = XStore(host: host, defaults: defaults, videos: videos)
    store.selectHost(target.source.recordID)
    let choices = store.buildChoices
    let request = try #require(BuildItSheet.request(
        .idea(id: "idea", title: "New workspace"), choices: choices, review: choices.review,
        project: "p-ide", agent: "codex", note: "Review"))
    let answer: (BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? = { body in
        guard case .startBuild(let start) = body else { return nil }
        return .ask(.with {
            $0.askID = start.askID
            $0.state = "starting"
            $0.door = start.ideaID.isEmpty ? "x_post" : "idea"
            $0.sourceID = start.ideaID.isEmpty ? start.xPostID : start.ideaID
            $0.projectID = start.projectID
            $0.agent = start.agent
            $0.note = start.note
        })
    }
    builds.answer = answer
    let id = BastionID.make()
    let ask = try await store.startBuild(request, askID: id)
    #expect(ask.askID == id && builds.names == ["start_build"])

    await store.refreshAsks()
    let failure = try #require(store.asks.first { $0.state == "failed" })
    let draft = try #require(store.retryDraft(failure.askID))
    let retry = BuildRequest(source: draft.source.command, projectID: "p-ide", agent: "codex", note: "Reviewed retry")
    builds.answer = A1803Host.samples
    let retryID = BastionID.make()
    try await store.startRetry(draft, request: retry, askID: retryID)
    guard case .unconfirmed(let sent, _) = store.retries[failure.askID] else {
        Issue.record("Expected the lost reply to require an explicit resend")
        return
    }
    #expect(sent.askID == retryID && sent.xPostID == failure.sourceID)
    #expect(builds.commands.count == 2)
    builds.answer = answer
    await store.resendRetry(failure.askID)
    #expect(store.retries[failure.askID] == .sent)
    #expect(Array(builds.commands.dropFirst()) == [.startBuild(sent), .startBuild(sent)])
    #expect(ordinary.names == ["list_asks"])
}
