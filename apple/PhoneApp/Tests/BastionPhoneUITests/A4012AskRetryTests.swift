import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a4012_request(_ draft: AskRetryDraft) -> BuildRequest {
    BuildRequest(source: draft.source.command, projectID: draft.choices.project, agent: draft.choices.agent, note: draft.failed.note)
}

@MainActor @Test func a4012_rejectsReconnectedOrReplacedMachineAndStaleList() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let host = A1803Host()
    let model = setup.model
    var seam = host.seam
    seam.retryMachine = IdeasHost.firstRecord(of: model).retryMachine
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let x = XStore(host: seam, defaults: defaults, videos: setup.folder.url.appendingPathComponent("videos"))
    let record = setup.record.id
    x.selectHost(record)
    await x.refreshAsks()
    let failed = PhoneXSample.asks()[3]
    let draft = try #require(x.retryDraft(failed.askID))
    let request = a4012_request(draft)
    #expect(draft.machine?.source.recordID == record)
    model.modelListsConnection[record, default: 0] += 1
    await #expect(throws: IdeasError.self) { try await x.startRetry(draft, request: request, askID: BastionID.make()) }
    #expect(x.retryDraft(failed.askID) == nil)
    await x.refreshAsks()
    await #expect(throws: XStore.hostChanged) { try await x.startRetry(draft, request: request, askID: BastionID.make()) }
    let next = try #require(x.retryDraft(failed.askID))
    x.connected()
    await #expect(throws: XStore.hostChanged) { try await x.startRetry(next, request: request, askID: BastionID.make()) }
    #expect(host.names == ["list_asks", "list_asks"])
}

@MainActor @Test func a4012_revalidatesTheExactFailureAndEveryReviewedDestination() async throws {
    let host = A1803Host()
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let x = a1803_store(host, defaults: defaults)
    await x.refreshAsks()
    let failed = PhoneXSample.asks()[3]
    let draft = try #require(x.retryDraft(failed.askID))
    let request = a4012_request(draft)
    let project = try #require(host.work.projects.firstIndex { $0.projectID == request.projectID })
    let agent = try #require(host.work.agents.firstIndex { $0.agentID == request.agent })
    func refused(_ sheet: AskRetryDraft) async {
        await #expect(throws: IdeasError.self) { try await x.startRetry(sheet, request: request, askID: BastionID.make()) }
        host.work = PhoneXSample.work
    }
    host.work.projects.remove(at: project)
    let removed = try #require(x.retryDraft(failed.askID))
    await refused(draft)
    await refused(removed)
    host.work.projects[project].createdMs += 1
    await refused(draft)
    host.work.projects[project].name += " renamed"
    await refused(draft)
    host.work.projects[project].kind = .folder
    await refused(draft)
    host.work.projects[project].organizationID += "new"
    await refused(draft)
    var duplicate = host.work.projects[project]
    duplicate.chief = true
    host.work.projects.append(duplicate)
    await refused(draft)
    host.work.agents[agent].name += " renamed"
    await refused(draft)
    host.work.agents.append(host.work.agents[agent])
    let ambiguous = try #require(x.retryDraft(failed.askID))
    await refused(draft)
    await refused(ambiguous)
    var changed = failed
    changed.sourceID += "changed"
    host.answer = { _ in .asks(.with { $0.asks = [failed, changed] }) }
    await x.refreshAsks()
    await refused(draft)
    #expect(x.retryDraft(failed.askID) == nil)
    host.answer = { _ in .asks(.with { $0.asks = [changed] }) }
    await x.refreshAsks()
    await refused(draft)
    #expect(!host.names.contains("start_build"))
    #expect(defaults.string(forKey: XStore.lastProject) == nil && defaults.string(forKey: XStore.lastAgent) == nil)
}

@MainActor @Test func a4012_manualSelectionAndLostReceiptKeepOneExactRequest() async throws {
    let host = A1803Host()
    let x = a1803_store(host)
    await x.refreshAsks()
    let failed = PhoneXSample.asks()[3]
    let draft = try #require(x.retryDraft(failed.askID))
    #expect(draft.choices.version == nil && draft.choices.namedProject(for: draft.source) == nil)
    let request = BuildRequest(source: draft.source.command, projectID: "p-ide", agent: "codex", note: "Choose a new project")
    let id = BastionID.make()
    try await x.startRetry(draft, request: request, askID: id)
    guard case .unconfirmed(let start, _) = x.retries[failed.askID] else {
        Issue.record("A lost reply must preserve the exact request")
        return
    }
    #expect(start.askID == id && start.projectID == request.projectID && start.agent == request.agent && start.note == request.note)
    #expect(start.hasSource(failed))
    var receipt = failed
    receipt.askID = id
    receipt.projectID = request.projectID
    receipt.agent = request.agent
    receipt.note = request.note
    receipt.state = "starting"
    host.answer = { _ in .ask(receipt) }
    await x.resendRetry(failed.askID)
    #expect(x.retries[failed.askID] == .sent && x.asks.first == receipt)
    #expect(Array(host.commands.dropFirst()) == [.startBuild(start), .startBuild(start)])
}
