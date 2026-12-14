import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3744Notion(_ test: @MainActor (A3725Scene) async throws -> Void) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    try await a3725Scene { scene in
        scene.model.layout = { .notion }
        scene.hosts[0].chip.name = "Field Studio Mac beside the library window"
        scene.model.refresh()
        scene.model.objectWillChange.send()
        try await test(scene)
    }
}

@MainActor private func a3744Text(_ scene: A3725Scene, _ id: String) -> String? {
    guard let node = scene.control(id) else { return nil }
    let value: (() -> Any?)? = node.accessibilityValue
    return value?() as? String ?? node.accessibilityLabel?()
}

@MainActor @Test func a3744_narrowCalloutIncludesTheWholeCommandAndWaitsForResolution() async throws {
    try await a3744Notion { scene in
        let question = a959Request("ask", input: #"{"command":"swift test\nswift build","description":"check both"}"#,
                                   options: [.allowOnce, .deny])
        try await scene.send(question, seq: 2)
        let request = try scene.current()
        let agent = try scene.agent
        let title = "\(request.title) on \(scene.hosts[0].chip.name)"
        try await a923Until("the live Notion callout and its buttons in view") {
            a3744Text(scene, "waitingHost") == title && scene.control("deny")?.isAccessibilityEnabled?() == true
        }
        let view = scene.dashboard.view
        #expect(view.bounds.width < DashboardAgentsMetrics.side)
        #expect(a3744Text(scene, "detail") == "check both")
        #expect(a3744Text(scene, "input") == "$ swift test\nswift build")
        #expect(scene.control("allowOnce")?.isAccessibilityEnabled?() == true)
        #expect(scene.control("log") != nil)
        #expect(scene.link.isArmed(request, of: agent))
        #expect(await scene.wire.requests().isEmpty)
        try #require(scene.control("deny")?.accessibilityPerformPress?() == true)
        try await a923Until("one answer on the existing watch") { await scene.wire.requests() == ["ask"] }
        try await a923Until("waiting for resolution") { scene.control("sending") != nil }
        #expect(scene.control("allowOnce") == nil && scene.control("deny") == nil)
        #expect(scene.link.isSending("ask", of: agent))
        #expect(await a959Answers(scene.wire) == ["c-ask ask deny"])
        #expect(await scene.wire.host.subscribed.filter { $0 == "session:c-ask" }.count == 1)
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3744-narrow.png")
        try await scene.send(nil, seq: 3)
        try await a923Until("the resolved callout leaves") { scene.control("sending") == nil && scene.control("waitingHost") == nil }
    }
}

@MainActor @Test func a3744_renamedMissingOrAmbiguousMachineDoesNotBorrowAName() async throws {
    try await a3744Notion { scene in
        let request = try scene.current()
        let agent = try scene.agent
        let original = scene.hosts[0].chip.name
        #expect(request.verifiedMachine(for: agent, in: scene.model, link: scene.link) == original)
        scene.hosts[0].chip.name = "Renamed"
        #expect(request.verifiedMachine(for: agent, in: scene.model, link: scene.link) == nil)
        scene.hosts[0].chip.name = ""
        scene.model.refresh()
        let nameless = try scene.agent
        #expect(request.verifiedMachine(for: nameless, in: scene.model, link: scene.link) == nil)
        // An unnamed chip has no eligible project. Keep the existing chat fallback.
        #expect(nameless.project == nil)
        try await a923Until("the unverified request has only a way to its chat") {
            scene.control("waitingHost") == nil && scene.control("input") == nil &&
                scene.control("allowOnce") == nil && scene.control("log") != nil
        }
        scene.hosts[0].chip.name = original
        scene.model.refresh()
        try await a923Until("the verified request returns") {
            a3744Text(scene, "waitingHost")?.hasSuffix(original) == true && a3744Text(scene, "input") == "$ swift test"
        }
        scene.hosts[1].work.chats = [scene.record]
        scene.model.refresh()
        #expect(request.verifiedMachine(for: agent, in: scene.model, link: scene.link) == nil)
        try await a923Until("the ambiguous follow is no longer actionable") {
            scene.control("waitingHost") == nil && scene.control("allowOnce") == nil
        }
        #expect(await scene.wire.requests().isEmpty)
    }
}

@MainActor @Test func a3744_paneUsesItsLiveConnectionAndClassicKeepsItsOwnPresentation() async throws {
    try await a3744Notion { scene in
        let agent = try scene.agent
        DashboardController.openChat(agent, in: scene.dock.dock.controller)
        scene.dock.refresh()
        try await a923Until("the pending request in the pane") { scene.chat.slots[agent.id]?.model?.state.approvals.count == 1 }
        // The dashboard and the pane must both stay visible. Bringing the
        // dashboard to the front of the same group returns the chat to a watch.
        let group = try #require(scene.dock.view.model.group(holding: DockChatHost.panelID(agent.id)))
        scene.dock.view.change { $0.move(DashboardController.panelID, to: group.id, edge: .bottom) }
        scene.dock.dock.controller.openDashboard(page: .agents)
        scene.link.pin(agent.id)
        let title = " on \(scene.hosts[0].chip.name)"
        try await a923Until("the exact machine for the pane") {
            a3744Text(scene, "waitingHost")?.hasSuffix(title) == true && scene.control("deny")?.isAccessibilityEnabled?() == true
                && scene.chat.slots[agent.id]?.model?.state.approvals.count == 1
        }
        let detail = scene.link.detail(of: agent, timeZone: .gmt, locale: .current)
        #expect(detail.known && detail.request?.follow == nil)
        let request = try #require(detail.request)
        let view = scene.dashboard.view
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3744-pane.png")
        scene.model.layout = { .classic }
        scene.model.objectWillChange.send()
        try await a923Until("Classic keeps a pane command without a second heading") {
            scene.control("waitingHost") == nil && a3744Text(scene, "input") == "$ swift test"
        }
        scene.chat.connection = { _ in nil }
        #expect(request.verifiedMachine(for: agent, in: scene.model, link: scene.link) == nil)
        #expect(await scene.wire.requests().isEmpty)
    }
}
