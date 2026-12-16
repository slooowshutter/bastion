import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4368Owner(_ store: ChatSettings) throws -> DockWindowController {
    _ = NSApplication.shared
    let style = StyleModel(defaults: MemoryDefaults())
    let owner = try Fixture.dockWindow(style: style)
    owner.palette = PaletteController(owner: owner, style: style, defaults: MemoryDefaults())
    owner.palette.announceConfirmation = { _, _ in }
    owner.palette.settingsGroups = [[.chatPage(settings: store)]]
    owner.root.layoutSubtreeIfNeeded()
    return owner
}

@MainActor @Test func a4368_onlyFieldsWithAnAlternativeGetACommand() throws {
    let store = ChatSettings(defaults: MemoryDefaults())
    var requests = 0
    store.wantsModels = { requests += 1 }
    let owner = try a4368Owner(store)
    let palette = owner.palette
    defer { palette.close(); owner.close() }
    var opened = [String]()
    palette.openSettingsPage = { _, row in opened.append(row) }
    let models = NewChatModel.choices(agents: AgentSamples.agents, lists: ["claude": AgentSamples.claudeModels])
    let efforts = AgentSamples.claudeModels.efforts

    func check(model: Bool, effort: Bool) throws {
        palette.open(">", animated: false)
        for (field, offered) in [(ChatSetting.model, model), (ChatSetting.effort, effort)] {
            let link = try #require(palette.items.first { $0.key == "set:" + field.id })
            #expect(link.gear != nil && link.aside == nil)
            #expect(palette.items.contains { $0.key == "change:" + field.id } == offered)
        }
    }

    store.setModelCatalog([])
    try check(model: false, effort: false)
    let link = try #require(palette.items.first { $0.key == "set:chat.effort" })
    link.gear?()
    #expect(opened == [ChatSetting.effort.id] && !palette.isOpen)
    store.setModelCatalog(models)
    try check(model: true, effort: false)
    let old = try #require(palette.items.first { $0.key == "change:chat.model" })
    store.setModelCatalog([], efforts: efforts)
    old.run()
    #expect(palette.step.isRoot)
    try check(model: false, effort: true)
    let choice = try #require(efforts.first)
    try #require(store.set(.effort, to: choice))
    store.setModelCatalog([])
    try check(model: false, effort: true)
    let action = try #require(palette.items.first { $0.key == "change:chat.effort" })
    action.run()
    #expect(palette.items.filter(\.checked).map(\.key) == [choice])
    let reset = try #require(palette.items.first { $0.key == ChatSetting.effort.initial })
    reset.run()
    #expect(!store.isChanged)
    try check(model: false, effort: false)
    #expect(requests == 0 && owner.window?.isVisible == false)
}

// Supply the visibility transition without ever ordering the window on screen.
@MainActor private final class A4368Window: NSWindow {
    var presented = false
    override var isVisible: Bool { presented }
}

@MainActor @Test func a4368_orderedOutOwnerRetiresGearAndChoice() throws {
    let store = ChatSettings(defaults: MemoryDefaults())
    store.setModelCatalog([], efforts: AgentSamples.claudeModels.efforts)
    let owner = try a4368Owner(store)
    let palette = owner.palette
    let original = try #require(owner.window)
    let window = A4368Window(contentRect: owner.root.bounds, styleMask: [.titled], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    original.contentView = nil
    owner.window = window
    window.contentView = owner.root
    owner.root.layoutSubtreeIfNeeded()
    defer { window.presented = false; palette.close(); owner.close(); original.close() }
    var opened = false
    palette.openSettingsPage = { _, _ in opened = true }
    window.presented = true
    palette.open(">change new chat effort", animated: false)
    let command = try #require(palette.items.first { $0.key == "change:chat.effort" })
    let gear = try #require(command.gear)
    window.presented = false
    gear()
    #expect(!opened && palette.isOpen)
    window.presented = true
    palette.open(">change new chat effort", animated: false)
    palette.runSelected()
    try #require(!palette.step.isRoot)
    let choice = try #require(palette.items.first { !$0.key.isEmpty })
    try #require(choice.contentAvailable?() == true)
    window.presented = false
    choice.run()
    #expect(!store.isChanged && palette.isOpen && palette.recentCommands.isEmpty)
}
