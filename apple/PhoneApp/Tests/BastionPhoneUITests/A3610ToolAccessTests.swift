import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private extension PhoneTestHost {
    // The test app announces its foreground presence when it connects.
    var a3610Commands: [BNCommand.OneOf_Body] {
        commands.filter { if case .setPresence = $0 { false } else { true } }
    }
}

@MainActor private func a3610Watch() async throws -> (A710Setup, ChatValues, PhoneAgentCalls) {
    var session = phoneSession()
    session.chat.state = .running
    let setup = try await A710Setup.make(session: session, bundle: nil, inFront: true)
    let model = setup.model
    model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("synchronized empty transcript") {
        model.chat?.state.chat.chatID == "chat-1" && !model.chatCatchingUp
    }
    let values = try #require(PhoneRoot.chatValues(of: model, recordID: setup.record.id, workspaceID: "ws-1"))
    let target = try #require(PhoneAgentCalls(model, values: values))
    return (setup, values, target)
}

@MainActor @Test func a3610_noHistoryIsRequiredAndOnlyTheCurrentWatchMayRead() async throws {
    let (setup, values, target) = try await a3610Watch()
    defer { Task { await setup.end() } }
    let model = setup.model
    #expect(target.calls.isEmpty)
    let watches = await setup.host.subscribes
    let hidden = PhoneToolAccess.Source(id: target.id, connection: target.connection) { false }
    #expect(await hidden.read() == nil)
    var changed = values
    changed.tabs += values.tabs
    #expect(PhoneAgentCalls(model, values: changed) == nil)
    changed = values
    changed.modelID = "elsewhere"
    #expect(PhoneAgentCalls(model, values: changed) == nil)
    changed = values
    changed.connected = false
    #expect(PhoneAgentCalls(model, values: changed) == nil)
    #expect(await setup.host.a3610Commands.isEmpty)
    let source = PhoneToolAccess.Source(id: target.id, connection: target.connection) {
        PhoneAgentCalls(model, values: values)?.id == target.id
    }
    // The test Mac returns Done instead of the tool list. It must not be
    // interpreted as an empty list or a successful permissions check.
    let refused = await source.read()
    guard case .failure(let issue) = refused else {
        Issue.record("Expected an unavailable tool list")
        return
    }
    #expect(issue.message.hasPrefix("Couldn’t check tool access."))
    let request = BNListChatTools.with { $0.chatID = "chat-1" }
    #expect(await setup.host.a3610Commands == [.listChatTools(request)])
    model.modelListsConnection[setup.record.id, default: 0] += 1
    #expect(await source.read() == nil)
    #expect(await setup.host.subscribes == watches)
    model.unwatchChat()
    #expect(PhoneAgentCalls(model, values: values) == nil)
    #expect(await setup.host.a3610Commands == [.listChatTools(request)])
}

#if os(macOS)
import AppKit

@MainActor @Test func a3610_narrowSheetChecksAndRefreshesOnlyOnPress() async throws {
    let (setup, values, target) = try await a3610Watch()
    defer { Task { await setup.end() } }
    let source = PhoneToolAccess.Source(id: target.id, connection: target.connection) {
        PhoneAgentCalls(setup.model, values: values)?.id == target.id
    }
    let sheet = PhoneAgentCallsSheet(calls: target.calls, access: source)
        .environment(\.scenePhase, .active)
        .frame(width: 284)
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    func press(_ id: String) throws {
        let button = try #require(node(id))
        #expect(button.press())
    }
    #expect(node("calls.empty") != nil && node("access.summary") == nil)
    #expect(await setup.host.a3610Commands.isEmpty)
    try press("calls.access")
    await phoneEventually("the refusal is visible") { node("access.failure") != nil }
    #expect(await setup.host.a3610Commands.count == 1)
    try press("access.refresh")
    await phoneEventually("only an explicit refresh repeats the check") {
        let count = await setup.host.a3610Commands.count
        return count == 2 && node("access.failure") != nil
    }
    try press("access.back")
    await phoneEventually("back restores the empty history") { node("calls.empty") != nil && node("access.failure") == nil }
    #expect(await setup.host.a3610Commands.count == 2)
}
#endif
