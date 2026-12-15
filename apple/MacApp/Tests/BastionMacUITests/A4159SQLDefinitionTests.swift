import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4159Open(_ spy: DataRequests, on source: BNDataConnection) async throws {
    let model = spy.model
    model.connections = [source]
    model.open(source.connectionID)
    try await spy.settled()
    model.showTable(namespace: model.namespace, name: source.kind == .sqlite ? "activities" : "fight_standings")
    try await spy.settled()
    model.show(.sql)
    try await spy.settled()
    try #require(model.page == .sql && model.currentStructure != nil)
    spy.bodies.removeAll()
}

@MainActor private func a4159ShowsPreviewButton(_ model: DataModel) -> Bool {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }

    let root = NSHostingView(rootView: DataSQLPage(model: model) { _ in
        Issue.record("Unexpected copy")
        return false
    })
    let window = host(root, size: NSSize(width: 440, height: 480))
    defer { window.close() }
    var pending: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let node = pending.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == "data.agent.preview" { return true }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return false
}

@MainActor @Test func a4159_onlySQLiteWithADefinitionOffersPreviewAndProductionIsBlocked() async throws {
    let spy = DataRequests()
    let model = spy.model
    try await a4159Open(spy, on: DataSample.local)
    #expect(!a4159ShowsPreviewButton(model))
    #expect(spy.bodies.isEmpty)
    var source = DataSample.sqlite
    source.tag = .production
    try await a4159Open(spy, on: source)
    await #expect(throws: DataAgentError.production) { _ = try await DataAgentProposal.prepare(model) }
    #expect(spy.bodies.isEmpty)
    try await a4159Open(spy, on: DataSample.sqlite)
    #expect(a4159ShowsPreviewButton(model))
    model.structure?.definition = " \n"
    #expect(!a4159ShowsPreviewButton(model))
    #expect(spy.bodies.isEmpty)
}

@MainActor @Test func a4159_previewUsesExactBytesAndRejectsLateConfirmationWithoutSideEffects() async throws {
    let dock = try FixtureDock.chat(defaults: MemoryDefaults())
    let chat = dock.chat
    let shown = try #require(chat.shown)
    var hosts = chat.hosts()
    let index = try #require(hosts.firstIndex { $0.chip.id == shown.hostID })
    hosts[index].work.agents = [.with { $0.agentID = "fixture"; $0.kind = .codex; $0.name = "Review" }]
    hosts[index].work.chats = [.with {
        $0.workspaceID = shown.workspaceID
        $0.chatID = shown.chatID
        $0.title = "Scores"
        $0.agent = "fixture"
        $0.model = "current"
        $0.state = .idle
    }]
    let active = hosts
    chat.hosts = { active }
    chat.sampleState = { _ in nil }
    let spy = DataRequests()
    let model = spy.model
    model.hostID = shown.hostID
    model.workspaceID = shown.workspaceID
    model.attachmentChat = { [weak chat] in chat }
    try await a4159Open(spy, on: DataSample.sqlite)
    let server = A923Host()
    let link = try await a923Connect(server)
    do {
        dock.connect(link)
        chat.setDraft("Keep my draft", of: shown.chatID)
        let ddl = try #require(model.currentStructure?.definition)
        let preview = try await DataAgentProposal.prepare(model)
        #expect(preview.file.name == "definition.sql" && preview.file.text.utf8.elementsEqual(ddl.utf8))
        model.show(.structure)
        model.show(.sql)
        await #expect(throws: DataAgentError.changed) { try await preview.confirm(from: model) }

        let replaced = try await DataAgentProposal.prepare(model)
        model.structure?.definition = ddl + " -- comment"
        await #expect(throws: DataAgentError.changed) { try await replaced.confirm(from: model) }
        await #expect(throws: DataAgentError.definition) { _ = try await DataAgentProposal.prepare(model) }
        model.structure?.definition = ddl

        let destination = try await DataAgentProposal.prepare(model)
        model.attachmentChat = { nil }
        await #expect(throws: DataAgentError.changed) { try await destination.confirm(from: model) }
        model.attachmentChat = { [weak chat] in chat }

        let connection = try await DataAgentProposal.prepare(model)
        model.connections = [DataSample.local]
        await #expect(throws: DataAgentError.changed) { try await connection.confirm(from: model) }
        #expect(spy.bodies.isEmpty)
        #expect(chat.draft(of: shown.chatID) == "Keep my draft")
        #expect(chat.pane.composer.model.attachments.isEmpty)
        for received in await server.commands {
            switch received.command.body {
            case .runDataQuery, .uploadAttachment, .sendPrompt, .createChat: Issue.record("Unexpected command during preview")
            default: break
            }
        }
    } catch {
        await link.stop()
        throw error
    }
    await link.stop()
}
