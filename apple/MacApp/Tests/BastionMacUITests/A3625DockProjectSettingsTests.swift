import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private final class A3625Scene {
    let style = StyleModel(defaults: MemoryDefaults())
    let work = WorkController(shell: DockWorkShell())
    let chat: ChatController
    let panel = DockProjectSettings()
    let wire: A923Host
    var hosts = A927Rig.web().hosts
    var opened: [ProjectSettingsRef] = []
    var agentPages: [String] = []
    var ready = true
    let window: NSWindow

    init(_ connection: Connection, wire: A923Host) {
        self.wire = wire
        chat = ChatController(shell: DockChatHost(chats: [], style: style), defaults: MemoryDefaults())
        window = host(panel.view, size: NSSize(width: 310, height: 610))
        work.hosts = { [weak self] in self?.hosts ?? [] }
        work.connection = { _ in connection }
        work.isConnected = { [weak self] _ in self?.ready == true }
        work.openSettings = { [weak self] page in
            guard let self, page == .projects, let ref = self.work.settingsProject else {
                Issue.record("Unexpected Settings destination")
                return
            }
            self.opened.append(ref)
        }
        chat.selection = { [weak work] in work?.selected }
        chat.hosts = work.hosts
        chat.connection = work.connection
        chat.isReady = work.isConnected
        chat.part5.openAgentsPage = { [weak self] host in self?.agentPages.append(host) }
        work.show(workspaceID: "w-tie", onHost: "home")
        hosts[0].work.projects[0].settings.setupCommand = "private setup text"
        hosts[0].work.projects[0].settings.copyList = ["private-pattern"]
        hosts[0].work.projects[1].settings.setupCommand = ""
        work.send(ProjectSettingsAction.choose(hostID: "air", projectID: "p-pitlane"))
        refresh()
    }

    func refresh() {
        panel.refresh(work: work, chat: chat, style: style)
        panel.view.layoutSubtreeIfNeeded()
    }

    var nodes: [String: AnyObject] {
        panel.view.layoutSubtreeIfNeeded()
        var pending = [panel.view as AnyObject]
        var result: [String: AnyObject] = [:]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            let value: (() -> Any?)? = node.accessibilityValue
            if let label = node.accessibilityLabel?() { result[label] = node }
            if let text = value?() as? String { result[text] = node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return result
    }

    func wait(_ label: String) async throws {
        try await a923Until("a visible project setting") { self.nodes[label] != nil }
    }

    func press(_ label: String) throws {
        let control = try #require(nodes[label])
        try #require(control.isAccessibilityEnabled?() == true)
        try #require(control.accessibilityPerformPress?() == true)
    }

    func snapshot(_ name: String) throws {
        let view = panel.view
        view.layoutSubtreeIfNeeded()
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3625-\(name).png")
    }
}

@MainActor private func a3625WithScene(_ body: @MainActor (A3625Scene) async throws -> Void) async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    let wire = A923Host()
    let connection = try await a923Connect(wire)
    let scene = A3625Scene(connection, wire: wire)
    defer { scene.window.close() }
    do {
        try await scene.wait("All settings")
        try await body(scene)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

@MainActor @Test func a3625_activeProjectIgnoresTheSettingsPickerUntilTheExplicitClick() async throws {
    try await a3625WithScene { scene in
        let actual = ProjectSettingsRef(hostID: "home", projectID: "p-fitfight")
        #expect(scene.work.settingsProject == ProjectSettingsRef(hostID: "air", projectID: "p-pitlane"))
        let nodes = scene.nodes
        #expect(nodes["Base branch, develop"] != nil && nodes["fitfight"] != nil)
        #expect(!nodes.keys.contains { $0.contains("private-pattern") || $0.contains("pitlane") })
        #expect(DockProjectSection.allCases.allSatisfy { nodes[$0.rawValue] != nil })
        try scene.snapshot("narrow")
        try scene.press("All settings")
        #expect(scene.opened == [actual] && scene.work.settingsProject == actual)
        try scene.press("Icon")
        try await scene.wait("Edit project icon")
        try scene.press("Edit project icon")
        #expect(scene.opened == [actual, actual])
        #expect(await scene.wire.commands.isEmpty)
    }
}

@MainActor @Test func a3625_sectionSurvivesButNoPreviousProjectValueOrCommandDoes() async throws {
    try await a3625WithScene { scene in
        try scene.press("Scripts")
        try await scene.wait("Setup command, Configured")
        #expect(!scene.nodes.keys.contains { $0.contains("private setup text") })
        scene.work.show(workspaceID: "w-f1", onHost: "home")
        try scene.press("All settings")
        #expect(scene.opened.isEmpty)
        scene.style.select("clay")
        scene.window.setContentSize(NSSize(width: 710, height: 460))
        scene.refresh()
        try await scene.wait("Setup command, None")
        #expect(scene.panel.section == .scripts)
        #expect(scene.nodes["fitfight"] == nil && scene.nodes["bastion"] != nil)
        try scene.snapshot("wide")
        try scene.press("All settings")
        #expect(scene.opened == [ProjectSettingsRef(hostID: "home", projectID: "p-bastion")])
        try scene.press("Environment")
        try await scene.wait("Files are unavailable for this workspace.")
        #expect(await scene.wire.commands.isEmpty)
        try scene.press("Agent")
        try await scene.wait("Agents settings")
        #expect(scene.agentPages.isEmpty)
        try scene.press("Agents settings")
        #expect(scene.agentPages == ["home"])
    }
}

@MainActor @Test func a3625_invalidTargetsDoNotReachSettingsEvenBeforeRefresh() async throws {
    try await a3625WithScene { scene in
        let original = scene.hosts
        for change in 0...6 {
            switch change {
            case 0: scene.ready = false
            case 1: scene.hosts[0].work.workspaces[0].state = .moved
            case 2: scene.hosts[0].work.projects[0].chief = true
            case 3: scene.hosts.append(original[0])
            case 4: scene.hosts[0].work.projects.append(original[0].work.projects[0])
            case 5: scene.hosts[0].work.projects[0].createdMs += 1
            default: scene.hosts[1].work.workspaces.append(original[0].work.workspaces[0])
            }
            try scene.press("All settings")
            #expect(scene.opened.isEmpty)
            scene.refresh()
            if change != 5 {
                try await scene.wait("Select a ready workspace on a connected Mac to see its project settings.")
                #expect(scene.nodes["All settings"] == nil && scene.nodes["fitfight"] == nil)
            }
            scene.ready = true
            scene.hosts = original
            scene.refresh()
            try await scene.wait("All settings")
        }
        scene.panel.refresh(work: nil, chat: nil, style: scene.style)
        try await scene.wait("Select a ready workspace on a connected Mac to see its project settings.")
        #expect(await scene.wire.commands.isEmpty)
    }
}

@Test func a3625_sectionKeysWrapAndLeaveShortcutsAlone() {
    let general = DockProjectSection.general
    #expect(general.neighbor(.leftArrow, modifiers: [], rtl: false) == .icon)
    #expect(general.neighbor(.leftArrow, modifiers: [], rtl: true) == .scripts)
    #expect(general.neighbor(.end, modifiers: [], rtl: true) == .icon)
    #expect(DockProjectSection.icon.neighbor(.home, modifiers: [], rtl: false) == .general)
    #expect(general.neighbor(.rightArrow, modifiers: [.command], rtl: false) == nil)
}
