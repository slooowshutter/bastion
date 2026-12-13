import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a3127Answer(_ start: BNStartBuild) -> BNCommandResult.OneOf_Result {
    .ask(.with {
        $0.askID = start.askID
        $0.state = "starting"
        $0.door = start.ideaID.isEmpty ? "x_post" : "idea"
        $0.sourceID = start.ideaID.isEmpty ? start.xPostID : start.ideaID
        $0.projectID = start.projectID
        $0.agent = start.agent
        $0.note = start.note
    })
}

private func a3127Request(_ draft: AskRetryDraft) -> BuildRequest {
    BuildRequest(source: draft.source.command, projectID: draft.choices.project, agent: draft.choices.agent, note: draft.failed.note)
}

@MainActor @Test func a3127_onlyConfirmedFailuresOpenBuildItAndStartOnce() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1803Host()
    var idea = PhoneXSample.asks()[2]
    idea.state = "failed"
    idea.note = "Try the smaller scope."
    let post = PhoneXSample.asks()[3]
    let starting = PhoneXSample.asks()[0]
    let started = PhoneXSample.asks()[1]
    host.answer = { body in
        if case .startBuild(let start) = body { return a3127Answer(start) }
        return .asks(.with { $0.asks = [idea, post, starting, started] })
    }
    let x = a1803_store(host)
    let ideas = IdeasStore(file: PendingIdeasFile(folder: temp.folder), host: host.seam, x: x)
    let talk = VoiceTalk(store: ideas)
    let actions = PhoneRoot.ideasActions(ideas: ideas, talk: talk, open: { _ in })
    await actions.refreshAsks()
    #expect(actions.retryDraft(started.askID) == nil)
    #expect(actions.retryDraft(starting.askID) == nil)
    for failed in [post, idea] {
        let count = host.commands.count
        let draft = try #require(actions.retryDraft(failed.askID))
        #expect(draft.choices.host == "Home Mac")
        #expect(draft.choices.project == failed.projectID && draft.choices.agent == failed.agent)
        #expect(draft.failed.note == failed.note)
        let request = a3127Request(draft)
        let id = BastionID.make()
        #expect(host.commands.count == count)
        try await actions.startRetry(draft, request, id)
        guard case .startBuild(let sent)? = host.commands.last else {
            Issue.record("Missing start_build")
            return
        }
        #expect(sent.askID == id && sent.askID != failed.askID)
        #expect(sent.projectID == failed.projectID && sent.agent == failed.agent && sent.note == failed.note)
        if failed.door == "idea" {
            #expect(sent.ideaID == failed.sourceID && sent.xPostID.isEmpty)
        } else {
            #expect(sent.xPostID == failed.sourceID && sent.ideaID.isEmpty)
        }
        let values = PhoneRoot.ideasValues(ideas: ideas, talk: talk, hosts: [], now: PhoneIdeasSample.now)
        #expect(values.askRetries[failed.askID] == .sent)
        #expect(x.asks.first?.askID == id && x.asks.contains(failed))
        #expect(actions.retryDraft(failed.askID) == nil)
        await #expect(throws: IdeasError.self) { try await actions.startRetry(draft, request, BastionID.make()) }
        #expect(host.commands.count == count + 1)
    }
}

@MainActor @Test func a3127_resendAfterALostReplyKeepsTheRequestAndTracksTheHost() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let host = A1803Host()
    var seam = host.seam
    seam.newChatModel = {
        NewChatModel(agent: "codex", model: host.names.contains("start_build") ? "different" : "saved", name: "", agentName: "")
    }
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let x = XStore(host: seam, defaults: defaults, videos: temp.url.appendingPathComponent("videos"))
    await x.refreshAsks()
    let failed = PhoneXSample.asks()[3]
    let draft = try #require(x.retryDraft(failed.askID))
    let request = BuildRequest(source: draft.source.command, projectID: "p-ide", agent: "codex", note: "A new note")
    let id = BastionID.make()
    try await x.startRetry(draft, request: request, askID: id)
    guard case .unconfirmed(let pending, _) = x.retries[failed.askID] else {
        Issue.record("A missing reply must leave a pending start")
        return
    }
    #expect(pending.askID == id && pending.model == "saved" && pending.effort.isEmpty)
    #expect(pending.projectID == "p-ide" && pending.agent == "codex" && pending.note == "A new note")
    #expect(x.retryDraft(failed.askID) == nil)
    let before = host.commands.count
    host.ready = false
    await x.resendRetry(failed.askID)
    host.ready = true
    host.work.projects = []
    await x.resendRetry(failed.askID)
    #expect(host.commands.count == before)
    host.work = PhoneXSample.work
    host.answer = { body in
        if case .startBuild(let start) = body { return a3127Answer(start) }
        return nil
    }
    await x.resendRetry(failed.askID)
    #expect(host.commands.last == .startBuild(pending))
    #expect(x.retries[failed.askID] == .sent)
    await x.resendRetry(failed.askID)
    #expect(host.commands.count == before + 1)
}

@MainActor @Test func a3127_staleHostProjectSourceAgentAndRequestAreRefusedBeforeSending() async throws {
    let host = A1803Host()
    let x = a1803_store(host)
    let failed = PhoneXSample.asks()[3]
    x.selectHost("home")
    await x.refreshAsks()
    let draft = try #require(x.retryDraft(failed.askID))
    let request = a3127Request(draft)
    await #expect(throws: IdeasError.self) { try await x.startRetry(draft, request: request, askID: failed.askID) }
    var changed = request
    changed.source = .idea(failed.sourceID)
    await #expect(throws: IdeasError.self) { try await x.startRetry(draft, request: changed, askID: BastionID.make()) }
    host.work.projects.removeAll { $0.projectID == failed.projectID }
    await #expect(throws: IdeasError.self) { try await x.startRetry(draft, request: request, askID: BastionID.make()) }
    let missing = try #require(x.retryDraft(failed.askID))
    #expect(!BuildItSheet.canStart(missing.choices, project: missing.choices.project, agent: missing.choices.agent))
    host.work = PhoneXSample.work
    let index = try #require(host.work.projects.firstIndex { $0.projectID == failed.projectID })
    host.work.projects[index].chief = true
    let hidden = try #require(x.retryDraft(failed.askID))
    #expect(!hidden.choices.projects.contains { $0.id == failed.projectID })
    await #expect(throws: IdeasError.self) { try await x.startRetry(draft, request: request, askID: BastionID.make()) }
    host.work = PhoneXSample.work
    host.work.agents.removeAll { $0.agentID == failed.agent }
    await #expect(throws: IdeasError.self) { try await x.startRetry(draft, request: request, askID: BastionID.make()) }
    host.work = PhoneXSample.work
    var stale = failed
    stale.state = "started"
    host.answer = { _ in .asks(.with { $0.asks = [stale] }) }
    await x.refreshAsks()
    await #expect(throws: IdeasError.self) { try await x.startRetry(draft, request: request, askID: BastionID.make()) }
    x.selectHost("work")
    host.answer = A1803Host.samples
    await x.refreshAsks()
    await #expect(throws: XStore.hostChanged) { try await x.startRetry(draft, request: request, askID: BastionID.make()) }
    #expect(!host.names.contains("start_build"))
}

@MainActor @Test func a3127_aRefreshCanConfirmALostReplyWithoutResending() async throws {
    let host = A1803Host()
    let x = a1803_store(host)
    await x.refreshAsks()
    let failed = PhoneXSample.asks()[3]
    let draft = try #require(x.retryDraft(failed.askID))
    let id = BastionID.make()
    try await x.startRetry(draft, request: a3127Request(draft), askID: id)
    var accepted = failed
    accepted.askID = id
    accepted.state = "started"
    host.answer = { _ in .asks(.with { $0.asks = [accepted, failed] }) }
    await x.refreshAsks()
    #expect(x.retries[failed.askID] == .sent)
    await x.resendRetry(failed.askID)
    #expect(host.names == ["list_asks", "start_build", "list_asks"])
}

@MainActor @Test func a3127_refusalsAndLateRepliesStayOnTheOriginalHost() async throws {
    let host = A1803Host()
    let x = a1803_store(host)
    x.selectHost("first")
    await x.refreshAsks()
    let failed = PhoneXSample.asks()[3]
    let draft = try #require(x.retryDraft(failed.askID))
    host.answer = { _ in a1803_error(.notFound, "The post is gone.") }
    try await x.startRetry(draft, request: a3127Request(draft), askID: BastionID.make())
    #expect(x.retries[draft.id] == .problem("The post is gone."))
    host.answer = { [weak x] body in
        guard case .startBuild(let start) = body else { return nil }
        #expect(x?.retries[draft.id] == .sending)
        #expect(x?.retryDraft(draft.id) == nil)
        x?.selectHost("second")
        return a3127Answer(start)
    }
    try await x.startRetry(draft, request: a3127Request(draft), askID: BastionID.make())
    #expect(x.asks.isEmpty && x.retries.isEmpty)
}

@MainActor @Test func a3127_anUnrelatedReplyDoesNotAuthorizeAnotherBuild() async throws {
    let host = A1803Host()
    let x = a1803_store(host)
    await x.refreshAsks()
    let draft = try #require(x.retryDraft(PhoneXSample.asks()[3].askID))
    host.answer = { body in
        guard case .startBuild(var start) = body else { return nil }
        start.xPostID = "different"
        return a3127Answer(start)
    }
    let id = BastionID.make()
    try await x.startRetry(draft, request: a3127Request(draft), askID: id)
    #expect(!x.asks.contains { $0.askID == id })
    #expect(x.retryDraft(draft.id) == nil)
    host.answer = { _ in a1803_error(.failedPrecondition, "The project is busy.") }
    await x.resendRetry(draft.id)
    guard case .unconfirmed(let start, _) = x.retries[draft.id] else {
        Issue.record("A refusal after a lost reply must preserve the original request")
        return
    }
    #expect(start.askID == id && start.xPostID == draft.failed.sourceID)
}
