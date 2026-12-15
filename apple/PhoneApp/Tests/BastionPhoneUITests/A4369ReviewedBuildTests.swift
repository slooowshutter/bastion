import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private func reply4369(_ body: BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? {
    guard case .startBuild(let start) = body else { return A1803Host.samples(body) }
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

@MainActor @Test func a4369_sheetRejectsReplacementsBeforeAndAfterTappingStart() async throws {
    let host = A1803Host()
    let suite = "a4369.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = a1803_store(host, defaults: defaults)
    let project = try #require(host.work.projects.firstIndex { $0.projectID == "p-ide" })
    let agent = try #require(host.work.agents.firstIndex { $0.agentID == "codex" })
    host.work.agents[agent].command = ["codex", "caf\u{e9}"]
    let original = host.work
    let opened = store.buildChoices
    func request(_ offered: BuildItChoices, reviewed: BuildItChoices) -> BuildRequest? {
        BuildItSheet.request(.idea(id: "idea", title: "First pass"), choices: offered, review: reviewed.review,
                             project: "p-ide", agent: "codex", note: "  Test the change  ")
    }
    let start = try #require(request(opened, reviewed: opened))
    #expect(start.destination != nil && start.note == "Test the change")
    host.answer = reply4369
    func refuse(_ change: (inout WorkState) -> Void) async {
        host.work = original
        change(&host.work)
        #expect(request(store.buildChoices, reviewed: opened) == nil)
        await #expect(throws: IdeasError.self) { try await store.startBuild(start, askID: BastionID.make()) }
    }
    await refuse { $0.projects[project].createdMs += 1 }
    await refuse { $0.projects[project].organizationID = "other" }
    await refuse { $0.projects[project].originURL = "other" }
    await refuse { $0.projects[project].kind = .folder }
    await refuse { $0.projects[project].chief = true }
    await refuse { work in
        var duplicate = work.projects[project]
        duplicate.kind = .folder
        work.projects.append(duplicate)
    }
    let ambiguous = store.buildChoices
    #expect(request(ambiguous, reviewed: ambiguous) == nil)
    await refuse { $0.agents.append(original.agents[agent]) }
    await refuse { $0.agents[agent].modelProvider.provider = "different" }
    await refuse { $0.agents[agent].command[1] = "cafe\u{301}" }
    #expect(host.names.isEmpty)
    #expect(defaults.string(forKey: XStore.lastAgent) == nil && defaults.string(forKey: XStore.lastProject) == nil)

    let fresh = store.buildChoices
    let deliberate = try #require(request(fresh, reviewed: fresh))
    host.work.projects.removeAll { $0.projectID == "p-fitfight" }
    try await store.startBuild(deliberate, askID: BastionID.make())
    #expect(host.names == ["start_build"])
    #expect(defaults.string(forKey: XStore.lastAgent) == "codex" && defaults.string(forKey: XStore.lastProject) == "p-ide")
}

@MainActor @Test func a4369_defaultRequiresEmptyRegistryAndLateReplacementCannotSaveAPick() async throws {
    let host = A1803Host()
    let suite = "a4369.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = a1803_store(host, defaults: defaults)
    host.work.agents = []
    let choices = store.buildChoices
    let post = BuildItSource.post(id: "post", name: "Post", username: "author", verified: false, line: "New", avatar: nil)
    let request = try #require(BuildItSheet.request(post, choices: choices, review: choices.review,
                                                   project: "p-ide", agent: "", note: ""))
    host.work.agents = PhoneXSample.work.agents
    await #expect(throws: IdeasError.self) { try await store.startBuild(request, askID: BastionID.make()) }
    #expect(host.names.isEmpty)
    host.work.agents = []
    host.answer = { [weak host] body in
        host?.work.agents = PhoneXSample.work.agents
        return reply4369(body)
    }
    try await store.startBuild(request, askID: BastionID.make())
    #expect(host.names == ["start_build"])
    #expect(defaults.string(forKey: XStore.lastAgent) == nil && defaults.string(forKey: XStore.lastProject) == nil)
}

@MainActor private final class Link4369 {
    let record = BastionID.make()
    let mac = BastionID.make()
    var connection = NSObject()

    var current: PhoneMachineLink.ID {
        .init(source: .init(recordID: record, hostID: mac, connection: ObjectIdentifier(connection), generation: 1),
              commandGeneration: 1, device: "phone", epoch: 1)
    }
}

@MainActor @Test func a4369_uncertainRetryKeepsItsReviewedMacAgentAndProject() async throws {
    let host = A1803Host()
    let link = Link4369()
    let original = link.connection
    var seam = host.seam
    seam.retryMachine = { link.current }
    let suite = "a4369.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let videos = FileManager.default.temporaryDirectory.appendingPathComponent(BastionID.make())
    let store = XStore(host: seam, defaults: defaults, videos: videos)
    store.selectHost(link.record)
    await store.refreshAsks()
    let failure = PhoneXSample.asks()[3].askID
    let draft = try #require(store.retryDraft(failure))
    let request = BuildRequest(source: draft.source.command, projectID: "p-ide", agent: "codex", note: "Manual destination")
    let id = BastionID.make()
    try await store.startRetry(draft, request: request, askID: id)
    guard case .unconfirmed(let sent, _) = store.retries[failure] else {
        Issue.record("Expected an uncertain retry")
        return
    }
    host.answer = reply4369
    let project = try #require(host.work.projects.firstIndex { $0.projectID == sent.projectID })
    let agent = try #require(host.work.agents.firstIndex { $0.agentID == sent.agent })
    host.work.projects[project].createdMs += 1
    await store.resendRetry(failure)
    host.work = PhoneXSample.work
    host.work.agents[agent].modelProvider.provider = "replacement"
    await store.resendRetry(failure)
    host.work = PhoneXSample.work
    let sheet = store.buildChoices
    let ready = try #require(BuildItSheet.request(draft.source, choices: sheet, review: sheet.review,
                                                 project: "p-ide", agent: "codex", note: ""))
    link.connection = NSObject()
    await store.refreshAsks()
    await store.resendRetry(failure)
    await #expect(throws: IdeasError.self) { try await store.startBuild(ready, askID: BastionID.make()) }
    #expect(host.names == ["list_asks", "start_build", "list_asks"])
    #expect(!store.buildChoices.rememberedProject && store.buildChoices.agent == "claude")
    link.connection = original
    await store.refreshAsks()
    #expect(host.names.last == "list_asks")
    await store.resendRetry(failure)
    #expect(host.commands.last == .startBuild(sent) && sent.askID == id)
    #expect(store.retries[failure] == .sent && store.buildChoices.project == "p-ide")
}

#if os(macOS)
import AppKit

@MainActor @Test func a4369_lostReplyInANewSheetRequiresAnExplicitIdenticalResend() async throws {
    let host = A1803Host()
    let suite = "a4369.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = a1803_store(host, defaults: defaults)
    let sheet = BuildItSheet(source: .idea(id: "idea", title: "First pass"), choices: store.buildChoices, start: { request, id in
        try await store.startBuild(request, askID: id)
    }, draft: "Reviewed note")
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func start() -> A3012Node? { a3012Nodes(view).first { $0.id == "build.start" } }
    try #require(start()?.press() == true)
    await phoneEventually("The user can resend the same request") {
        a3012Nodes(view).contains { $0.id == "build.error" }
    }
    #expect(host.names == ["start_build"] && !store.buildChoices.rememberedProject)
    let first = try #require(host.commands.first)
    host.answer = reply4369
    try #require(start()?.press() == true)
    await phoneEventually("The explicit resend received its answer") { store.asks.count == 1 }
    #expect(host.commands == [first, first] && store.buildChoices.rememberedProject)
}
#endif
