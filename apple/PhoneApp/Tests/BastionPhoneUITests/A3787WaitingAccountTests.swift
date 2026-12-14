import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

#if DEBUG || targetEnvironment(simulator)
private actor A3787Commands {
    var history: [String] = []

    func observe(_ command: BNCommand) {
        switch command.body {
        case .limitHistory?: history.append("limits")
        case .updateChat(let update)?: history.append("move " + update.chatID)
        case .retryChat(let retry)?: history.append("retry " + retry.chatID)
        case .checkedChatAction?, .setAccountChange?, .preferClaudeAccount?: history.append("policy")
        default: break
        }
    }
}

private struct A3787Dialer: TransportDialer {
    let source = FixtureDialer(world: FixtureWorld(usageMove: true))
    let commands = A3787Commands()
    var endpoint: URL? { source.endpoint }
    func dial() async throws -> any Transport { Link(inner: try await source.dial(), commands: commands) }

    struct Link: Transport {
        let inner: any Transport
        let commands: A3787Commands
        func send(_ frame: Data) async throws {
            if case .message(let request) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = request.body { await commands.observe(command) }
            try await inner.send(frame)
        }
        func close() async { await inner.close() }
        func receive() async throws -> Data? { try await inner.receive() }
    }
}

@MainActor private final class A3787Route {
    var visible = true
}

@MainActor @Test(arguments: ["dismissed", "refresh", "connection", "confirmed"])
func a3787_explicitChoiceRechecksTheStoppedChatOnItsOriginalConnection(_ route: String) async throws {
    let folder = try PhoneTempFolder().make()
    try folder.records.save([FixtureHost.record])
    let dialer = A3787Dialer()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in dialer },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("paired Mac with a wait") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }
    let record = FixtureHost.record.id
    let source = try #require(PhoneUsageSource.live(recordID: record, model: model))
    let waiting = try #require(source.waiting)
    let rows = try #require(waiting())
    try #require(rows.count == 2)
    let scheduled = try #require(rows.first)
    let selected = try #require(rows.last)
    let id = selected.policy.id
    let original = try #require(model.hosts.first?.work)
    let panel = A3787Route()
    let attempt = PhoneUsageWaitChoice(selected, recordID: record, model: model, live: { panel.visible ? waiting() : nil })
    let visit = try #require(attempt)
    #expect(visit.current(in: model) == visit.target)
    #expect(visit.context.contains(selected.policy.title) && visit.context.contains(selected.machine))
    #expect(PhoneUsageWaitChoice(scheduled, recordID: record, model: model, live: waiting) == nil)
    #expect(PhoneUsageWaitChoice(selected, recordID: "different", model: model, live: waiting) == nil)
    let stale = UsageWaitAction.Target(hostID: selected.hostID, machine: selected.machine,
                                       connection: selected.connection, policy: selected.policy, revision: nil, epoch: nil)
    #expect(PhoneUsageWaitChoice(stale, recordID: record, model: model, live: waiting) == nil)
    #if os(macOS)
    let list = PhoneUsageWaitList(now: source.now, model: model, recordID: record, available: { true }, current: waiting)
    let (window, root) = PhoneSnapshot.laidOutView(of: list.frame(width: 350), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    #expect(a3012Nodes(root).filter { $0.id == "usage.wait.choose" }.count == 1)
    #endif
    #expect(await dialer.commands.history.isEmpty)
    let choices = try await model.limitOptions(visit.ask, target: visit.target)
    #expect(choices.map(\.id.account) == ["Claude account b"])
    let option = try #require(choices.first)
    let pick = NeedsYouLimitChoice(target: visit.target, account: option.id.account)
    var action = NeedsYouLimitAction.idle
    #expect(await dialer.commands.history == ["limits"])
    action.confirm(pick, current: visit.current(in: model))
    action.confirm(pick, current: nil)
    #expect(action == .update(pick))
    if route == "dismissed" {
        visit.close()
        #expect(visit.current(in: model) == nil)
        let result = try await model.changeLimitAccount(visit.ask, choice: pick, visit: visit)
        #expect(result == nil)
        #expect(await dialer.commands.history == ["limits"])
        return
    }

    let receipt = try await model.changeLimitAccount(visit.ask, choice: pick, visit: visit)
    let answer = try #require(receipt)
    let duplicate = try await model.changeLimitAccount(visit.ask, choice: pick, visit: visit)
    #expect(duplicate == nil)
    action = .wait(pick, answer)
    action.observe(visit.target)
    #expect(action == .wait(pick, answer))
    await phoneEventually("matching update from the Mac") { visit.current(in: model)?.chat == answer }
    let updated = try #require(visit.current(in: model))
    var wrong = answer
    wrong.lastSeq += 1
    var mismatch = NeedsYouLimitAction.wait(pick, wrong)
    mismatch.observe(updated)
    #expect(mismatch == .invalid)
    action.observe(updated)
    #expect(action == .retry(updated))
    let moved = ["limits", "limits", "move " + id]
    #expect(await dialer.commands.history == moved)
    if route == "refresh" { panel.visible = false }
    if route == "connection" { model.modelListsConnection[record, default: 0] += 1 }
    let retried = try await model.retryLimit(visit.ask, target: updated, visit: visit)
    #expect(retried == (route == "confirmed"))
    if retried {
        await phoneEventually("only the chosen wait retired") { waiting() == [scheduled] }
        let running = await dialer.source.world.record(chat: id)
        #expect(running?.state == .running && running?.account == pick.account)
        #expect(running?.continueAtReset == visit.target.chat.continueAtReset)
        let again = try await model.retryLimit(visit.ask, target: updated, visit: visit)
        #expect(!again)
    }
    #expect(await dialer.commands.history == (retried ? moved + ["retry " + id] : moved))
    let work = try #require(model.hosts.first?.work)
    #expect(work.organizations == original.organizations)
    #expect(work.chats.filter { $0.chatID != id } == original.chats.filter { $0.chatID != id })
}
#endif
