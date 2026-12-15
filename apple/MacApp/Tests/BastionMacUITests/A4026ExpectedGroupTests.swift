import AppKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4026_onlyTheFirstRequestedKindClaimsTheDestination() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let group = try scene.groupID(holding: DockChatHost.panelID("chat-tie-rule"))
    let chat = DockPanel(id: DockChatHost.panelID("first"), title: "Chat", view: NSView())
    let other = DockPanel(id: DockChatHost.panelID("second"), title: "Chat", view: NSView())
    let terminal = DockPanel(id: DockAppHost.terminalPanelID("first"), title: "Terminal", view: NSView())
    let file = DockPanel(id: "file:readme", title: "File", view: NSView())
    let dock = scene.dock
    dock.expectTab(in: group, matching: DockChatHost.panelID(""))
    #expect(dock.takeExpectedTab(in: [file, terminal]) == nil)
    let target = try #require(dock.takeExpectedTab(in: [terminal, chat, other]))
    #expect(target.panel == chat.id && target.group == group)
    #expect(dock.takeExpectedTab(in: [other]) == nil)
    dock.expectTab(in: group, matching: DockAppHost.terminalPanelID(""))
    let next = try #require(dock.takeExpectedTab(in: [file, chat, terminal]))
    #expect(next.panel == terminal.id && next.group == group)
    #expect(dock.takeExpectedGroup() == nil)
    dock.expectTab(in: group)
    #expect(dock.takeExpectedTab(in: [file, terminal, other])?.panel == terminal.id)
}

@MainActor @Test func a4026_expiryAndReusedWorkspaceGroupIDsDoNotCarryAPlusClick() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = scene.dock
    let group = try scene.groupID(holding: DockChatHost.panelID("chat-tie-rule"))
    let terminal = DockPanel(id: DockAppHost.terminalPanelID("new"), title: "Terminal", view: NSView())
    var clock = Date()
    dock.now = { clock }
    dock.expectTab(in: group, matching: DockAppHost.terminalPanelID(""))
    clock += DockView.expectedTabWait + 1
    #expect(dock.takeExpectedTab(in: [terminal]) == nil)
    dock.expectTab(in: group, matching: DockAppHost.terminalPanelID(""))
    dock.use(dock.model)
    #expect(dock.model.group(group) != nil)
    #expect(dock.takeExpectedTab(in: [terminal]) == nil)
    dock.expectTab(in: group, matching: DockAppHost.terminalPanelID(""))
    dock.reset()
    #expect(dock.takeExpectedTab(in: [terminal]) == nil)
}
