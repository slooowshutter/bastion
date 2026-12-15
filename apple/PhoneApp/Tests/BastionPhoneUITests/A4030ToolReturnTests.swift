import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4030_onlyAnEnabledToolOnTheOriginalCheckAndWatchCanReceiveFocus() async throws {
    var session = phoneSession()
    session.chat.state = .running
    let setup = try await A710Setup.make(session: session, bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("Current watch") { model.chat?.state.chat.chatID == "chat-1" && !model.chatCatchingUp }
    let values = try #require(PhoneRoot.chatValues(of: model, recordID: setup.record.id, workspaceID: "ws-1"))
    let watch = try #require(PhoneAgentCalls(model, values: values))
    let generation = try #require(await watch.connection.chatActionGeneration)
    let subscriptions = await setup.host.subscribes
    func source(visible: Bool) -> PhoneToolAccess.Source {
        PhoneToolAccess.Source(id: watch.id, connection: watch.connection,
                               history: { PhoneAgentCalls(model, values: values) }, current: { visible })
    }
    let current = source(visible: true)
    var tools = BNChatTools()
    tools.chatID = "chat-1"
    tools.builtinKnown = true
    tools.tools = ["Read", "Edit"].map { name in
        .with {
            $0.key = "builtin:claude:\(name)"
            $0.name = name
            $0.origin = .builtIn
            $0.scope = .workspace
            $0.state = name == "Read" ? .on : .off
            $0.offered = true
        }
    }
    let access = try #require(ChatToolAccess(tools, chatID: "chat-1"))
    let profile = PhoneToolAccess.Profile(report: access, generation: generation)
    func selection(_ tool: Int, in check: PhoneToolAccess.Profile) -> PhoneToolAccess.Selection {
        PhoneToolAccess.Selection(owner: current.id, profile: check.id, watch: watch.id, tool: tool)
    }
    let read = selection(0, in: profile)
    #expect(read != selection(0, in: profile))
    #expect(await read.canReturn(to: 0, on: current, check: profile))
    #expect(await !read.canReturn(to: 1, on: current, check: profile))
    #expect(await !read.canReturn(to: 0, on: source(visible: false), check: profile))
    #expect(await !selection(1, in: profile).canReturn(to: 1, on: current, check: profile))
    let refresh = PhoneToolAccess.Profile(report: access, generation: generation)
    #expect(await !read.canReturn(to: 0, on: current, check: refresh))
    let stale = PhoneToolAccess.Profile(report: access, generation: generation - 1)
    #expect(await !selection(0, in: stale).canReturn(to: 0, on: current, check: stale))
    model.modelListsConnection[setup.record.id, default: 0] += 1
    #expect(await !read.canReturn(to: 0, on: current, check: profile))
    #expect(await setup.host.subscribes == subscriptions)
    #expect(await setup.host.commands.allSatisfy { if case .setPresence = $0 { true } else { false } })
}
