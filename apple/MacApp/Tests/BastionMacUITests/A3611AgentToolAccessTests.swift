import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3611Reply(_ id: String, empty: Bool = false) -> BNCommandResult.OneOf_Result {
    var reply = BNChatTools()
    reply.chatID = id
    reply.builtinKnown = true
    if !empty {
        reply.cut = true
        reply.tools = ["Read", "Edit"].map { title in
            BNToolEntry.with {
                $0.key = "builtin:claude:\(title)"
                $0.origin = .builtIn
                $0.scope = .workspace
                $0.name = title
                $0.state = title == "Read" ? .on : .off
                $0.offered = true
                $0.description_p = "unverified description"
                $0.why = "arbitrary host message"
            }
        }
    }
    return .chatTools(reply)
}

@MainActor private final class A3611Scene {
    let box = A959States()
    let window: FixtureDock
    let dashboard: DashboardController
    let wire: A923Host
    let connection: Connection
    var model: DashboardModel { dashboard.model }
    var link: AgentsLink { AgentsLink.of(model) }

    init(_ host: A923Host, connection: Connection) throws {
        self.wire = host
        self.connection = connection
        (window, dashboard) = try a959Window(box)
        window.chat.connection = { _ in connection }
        model.page = .agents
        model.refresh()
        link.pin("c-ask")
        link.clock = { [box] in box.uptime }
        model.needsYou.send = { _, _, done in Issue.record("Unexpected answer"); done(nil) }
        model.openChat = { _ in Issue.record("Unexpected chat activation") }
        window.root.layoutSubtreeIfNeeded()
    }

    var nodes: [String: AnyObject] {
        let view = dashboard.view
        view.layoutSubtreeIfNeeded()
        var pending = [view as AnyObject]
        var seen = Set<ObjectIdentifier>()
        var result: [String: AnyObject] = [:]
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            let value: (() -> Any?)? = node.accessibilityValue
            if let label = node.accessibilityLabel?() { result[label] = node }
            if let text = value?() as? String { result[text] = node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return result
    }

    func waitFor(_ text: String) async throws {
        try await a923Until("the expected access state") { self.nodes[text] != nil }
    }

    func ready() async throws {
        try await a923Until("a verified selection") {
            self.nodes["Check tool access"]?.isAccessibilityEnabled?() == true
        }
    }

    func press(_ label: String = "Check tool access") throws {
        let node = try #require(nodes[label])
        try #require(node.isAccessibilityEnabled?() == true)
        try #require(node.accessibilityPerformPress?() == true)
    }

    var requests: [String] {
        get async {
            await wire.commands.map {
                if case .listChatTools(let request)? = $0.command.body { return request.chatID }
                return "unexpected command"
            }
        }
    }
}

@MainActor private func a3611WithScene(_ body: @MainActor (A3611Scene) async throws -> Void) async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    let wire = A923Host()
    await wire.set { _ in a3611Reply("c-ask") }
    let connection = try await a923Connect(wire)
    do {
        let scene = try A3611Scene(wire, connection: connection)
        try await scene.ready()
        try await body(scene)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

private let a3611Count = "1 of 2 listed tools available. The list is incomplete."

@MainActor @Test func a3611_explicitReadAndRefreshUseOnlyTheSelectedChatAndShowCoverage() async throws {
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            try await a3611WithScene { scene in
                let link = scene.link
                let selection = scene.window.work.selected
                #expect(await scene.requests.isEmpty)
                let place = CGRect(x: 0, y: 0, width: 100, height: 100)
                link.saw(place, in: place)
                scene.box.advance(link.armDelay + 1)
                try #require(link.arming.isArmed)
                try scene.press()
                #expect(!link.arming.isArmed)
                try await scene.waitFor(a3611Count)
                try await scene.waitFor("Read, Built-in, Available")
                #expect(scene.nodes["Edit, Built-in, Off"] != nil)
                #expect(!scene.nodes.keys.contains { $0.contains("unverified description") || $0.contains("arbitrary host message") })
                #expect(await scene.requests == ["c-ask"])
                let view = scene.dashboard.view
                Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3611-\(layout.rawValue).png")
                await scene.wire.set { _ in a3611Reply("c-ask", empty: true) }
                try scene.press("Refresh tool access")
                try await scene.waitFor("No tools reported.")
                #expect(scene.nodes[a3611Count] == nil)
                try scene.press("Hide tool access")
                try await scene.ready()
                #expect(link.pinned == "c-ask" && scene.window.work.selected == selection)
                #expect(await scene.requests == ["c-ask", "c-ask"])
            }
        }
    }
}

@MainActor @Test func a3611_wrongChatAndRefusalsShowOnlyAnInertExplanation() async throws {
    try await a3611WithScene { scene in
        let issue = "The Mac couldn’t verify tool access for this chat."
        await scene.wire.set { _ in a3611Reply("c-wait") }
        try scene.press()
        try await scene.waitFor(issue)
        #expect(scene.nodes[a3611Count] == nil)
        await scene.wire.set { _ in a923Error(.failedPrecondition, "untrusted response") }
        try scene.press()
        try await a923Until("a second access read") { await scene.requests.count == 2 }
        try await scene.waitFor(issue)
        #expect(!scene.nodes.keys.contains { $0.contains("untrusted response") })
        #expect(await scene.requests == ["c-ask", "c-ask"])
    }
}

@MainActor @Test func a3611_changedWorkspacesAmbiguityAndOfflineHostsInvalidateAccess() async throws {
    try await a3611WithScene { scene in
        let model = scene.model
        let agent = try #require(AgentsData.agent("c-ask", in: model.state))
        let target = try #require(AgentsAccessTarget(agent, in: model, link: scene.link))
        let original = scene.window.work.hosts()
        try #require(target.current(in: model, link: scene.link) === scene.connection)
        try scene.press()
        try await scene.waitFor(a3611Count)
        scene.window.chat.isReady = { _ in false }
        model.refresh()
        try await scene.waitFor("A connected Mac and a verified chat are required.")
        #expect(scene.nodes[a3611Count] == nil)
        scene.window.chat.isReady = { _ in true }
        model.refresh()
        try await scene.ready()
        #expect(scene.nodes[a3611Count] == nil)
        for change in 0...2 {
            var changed = original
            switch change {
            case 0: changed[0].work.chats[0].createdMs += 1
            case 1: changed[0].work.workspaces[0].state = .moved
            default: changed[1].work.chats.append(original[0].work.chats[0])
            }
            scene.window.work.hosts = { [changed] in changed }
            #expect(target.current(in: model, link: scene.link) == nil)
        }
        scene.window.work.hosts = { original }
        model.needsYou.windowHidden = true
        #expect(target.current(in: model, link: scene.link) == nil)
        #expect(await scene.requests == ["c-ask"])
    }
}

@MainActor @Test func a3611_switchingAwayAndBackBeforeTheReplyCannotRestoreAReport() async throws {
    try await a3611WithScene { scene in
        await scene.wire.hold { _ in true }
        try scene.press()
        try await a923Until("the first access read") { await scene.requests.count == 1 }
        scene.link.pin("c-wait")
        scene.link.pin("c-ask")
        try await scene.ready()
        await scene.wire.release()
        await scene.wire.set { _ in a3611Reply("c-ask", empty: true) }
        try scene.press()
        try await scene.waitFor("No tools reported.")
        #expect(scene.nodes[a3611Count] == nil && scene.link.pinned == "c-ask")
        #expect(await scene.requests == ["c-ask", "c-ask"])
    }
}

@MainActor @Test func a3611_aFreshConnectionRequiresAnotherButtonPress() async throws {
    try await a3611WithScene { scene in
        let generation = try #require(await scene.connection.chatActionGeneration)
        await scene.wire.cut(1)
        try await a923Until("a new connection generation") {
            guard let next = await scene.connection.chatActionGeneration else { return false }
            return next != generation
        }
        try scene.press()
        try await scene.waitFor("The Mac reconnected. Check tool access again.")
        #expect(await scene.requests.isEmpty)
        try scene.press()
        try await scene.waitFor(a3611Count)
        let otherWire = A923Host()
        let other = try await a923Connect(otherWire)
        scene.window.chat.connection = { _ in other }
        scene.model.refresh()
        do {
            try await scene.ready()
            #expect(scene.nodes[a3611Count] == nil)
            #expect(await otherWire.commands.isEmpty)
        } catch {
            await other.stop()
            throw error
        }
        await other.stop()
    }
}
