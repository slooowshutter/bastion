import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3669_initialOfferPreservesTheLastPickAgentAndManualChanges() throws {
    let host = A1803Host()
    let defaults = try #require(UserDefaults(suiteName: "a3669.\(UUID().uuidString)"))
    let store = a1803_store(host, defaults: defaults)
    let idea = BuildItSource.idea(id: "idea", title: "Teams in FitFight")
    let initial = store.buildChoices
    let named = try #require(initial.namedProject(for: idea))
    #expect(initial.initialProject(named: named) == "p-fitfight")
    #expect(initial.namedProject(for: .idea(id: "other", title: "Team leagues")) == nil)
    #expect(initial.namedProject(for: .idea(id: "other", title: "Blend and fitfight")) == nil)
    defaults.set("p-ide", forKey: XStore.lastProject)
    defaults.set("codex", forKey: XStore.lastAgent)
    let prior = store.buildChoices
    #expect(prior.initialProject(named: prior.namedProject(for: idea)) == "p-ide")
    #expect(prior.agent == "codex")
    #expect(BuildItSheet.kept("p-blend", in: prior.projects, else: prior.project) == "p-blend")
    host.work.projects.removeAll { $0.projectID == "p-fitfight" }
    #expect(store.buildChoices.namedProject(for: idea) == nil)
    #expect(host.commands.isEmpty)
    var failed = BNAsk()
    failed.state = "failed"
    failed.askID = "retry"
    failed.door = "idea"
    failed.sourceID = "idea"
    failed.sourceTitle = "Teams in FitFight"
    failed.projectID = "p-removed"
    let retry = try #require(AskRetryDraft(
        failed, owner: 0, choices: .of(PhoneXSample.work, host: "Home", ready: true, lastProject: nil, lastAgent: nil)))
    #expect(retry.choices.namedProject(for: retry.source) == nil)
    #expect(retry.choices.initialProject(named: nil) == "p-removed")
}

@MainActor @Test func a3669_postMatchRequiresTheExactCurrentFirstLine() async throws {
    let host = A1803Host()
    let store = a1803_store(host)
    var page = PhoneXSample.page()
    page.posts[0].json = #"{"data":{"id":"234","text":"FitFight for teams\nBlend can wait"}}"#
    host.answer = { _ in .xPosts(page) }
    await store.refreshPosts()
    let choices = store.buildChoices
    let post = try #require(store.post("234"))
    let row = XPostRow.of(post, folders: [], now: PhoneIdeasSample.now)
    let source = IdeasScreen.source(row)
    #expect(choices.namedProject(for: source)?.id == "p-fitfight")
    let stale = BuildItSource.post(id: "234", name: "IDE", username: "Blend", verified: false, line: "Blend", avatar: nil)
    #expect(choices.namedProject(for: stale) == nil)
    host.ready = false
    #expect(store.buildChoices.namedProject(for: source) == nil)
    #expect(host.names == ["list_x_posts"])
}

@MainActor @Test func a3669_startRechecksTheSelectedProjectAndHostBeforeSending() async throws {
    let host = A1803Host()
    let store = a1803_store(host)
    let choices = store.buildChoices
    let idea = BuildItSource.idea(id: "idea", title: "Teams in FitFight")
    let named = try #require(choices.namedProject(for: idea))
    let request = BuildRequest(
        source: idea.command, projectID: named.id, agent: choices.agent, note: "Keep it local",
        version: choices.version, projectName: named.name)
    host.answer = { body in
        guard case .startBuild(let start) = body else { return nil }
        var ask = BNAsk()
        ask.askID = start.askID
        ask.projectID = start.projectID
        return .ask(ask)
    }
    #expect(host.commands.isEmpty)
    let sent = try await store.startBuild(request, askID: BastionID.make())
    #expect(sent.projectID == named.id)
    host.work.projects.removeAll { $0.projectID == named.id }
    await #expect(throws: IdeasError.self) { try await store.startBuild(request, askID: BastionID.make()) }
    host.work = PhoneXSample.work
    store.selectHost("another")
    await #expect(throws: XStore.hostChanged) { try await store.startBuild(request, askID: BastionID.make()) }
    #expect(host.names == ["start_build"])
}
