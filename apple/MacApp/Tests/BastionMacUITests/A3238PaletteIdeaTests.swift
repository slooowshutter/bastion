import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func a3238Press(_ key: String, code: UInt16, in window: NSWindow) throws {
    let event = try #require(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
    let responder = try #require(window.firstResponder)
    responder.keyDown(with: event)
}

@MainActor @Test func a3238_trailingActionKeepsFileRankingAndReturn() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let owner = scene.controller
    let palette = owner.palette
    palette.open("scft", animated: false)
    let card = try #require(palette.card)
    #expect(card.ideaButton.isHidden)
    owner.attachDashboardSample()
    let dashboard = try #require(owner.dashboard)
    let ideas = DashboardIdeas.of(dashboard.model)
    palette.setText("scft")
    #expect(!card.ideaButton.isHidden)
    let labels = palette.items.map(\.label)
    #expect(labels == ["score-fight.ts", "score-fight.test.ts"])
    #expect(palette.selected == 0)
    #expect(card.ideaButton.accessibilityLabel() == "Use search as a new idea")
    #expect(card.ideaButton.identifier?.rawValue == "palette.newIdea")
    for (name, width) in [("wide", scene.root.bounds.width), ("compact", Theme.Bar.width)] {
        card.place(in: NSRect(x: 0, y: 0, width: width, height: scene.root.bounds.height))
        card.layoutSubtreeIfNeeded()
        #expect(card.field.frame.maxX < card.ideaButton.frame.minX)
        #expect(card.cardRect.contains(card.ideaButton.frame))
        #expect(card.ideaButton.frame.width >= card.ideaButton.fittingSize.width)
        Attachment.record(try Snapshotter.png(of: card, size: card.frame.size), named: "a3238-\(name).png")
    }
    try a3238Press("\r", code: 36, in: scene.window)
    #expect(!palette.isOpen)
    #expect(owner.review?.fileInFront?.path.hasSuffix("/score-fight.ts") == true)
    #expect(ideas.newIdea == nil)
}

@MainActor @Test func a3238_onlyFreeSearchTextAboveTheCutoffOffersADraft() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    scene.controller.attachDashboardSample()
    let palette = scene.controller.palette
    palette.open(animated: false)
    let card = try #require(palette.card)
    for text in ["", "    ", "  a🍏c \n", ">search", "  >search", ":12345", "@symbol", "?help"] {
        palette.setText(text)
        #expect(card.ideaButton.isHidden)
    }
    palette.setText("  a🍏cd  ")
    #expect(!card.ideaButton.isHidden)
    #expect(palette.items.isEmpty && palette.note == "No file matches. Type > to run a command.")
    scene.controller.review?.forget()
    palette.update()
    #expect(palette.items.isEmpty && palette.note == "No workspace is open. Type > to run a command.")
    let row = try #require(ThemeRow.all.first)
    palette.enter(.input(row), text: "A private setting")
    #expect(card.ideaButton.isHidden)
    palette.enter(.pick(PalettePick(title: "Choice", placeholder: "", items: { _ in [] })), text: "A choice")
    #expect(card.ideaButton.isHidden)
    palette.close()
}

@MainActor @Test func a3238_searchOpensAnUnsavedHomeDraftWithoutLeakingTheText() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let owner = scene.controller
    owner.attachDashboardSample()
    owner.home.show(page: .overview)
    let dashboard = try #require(owner.dashboard)
    let ideas = DashboardIdeas.of(dashboard.model)
    let defaults = try #require(UserDefaults(suiteName: scene.suite))
    owner.palette = PaletteController(owner: owner, style: scene.style, defaults: defaults)
    let palette = owner.palette
    let query = "Review the editor design"
    palette.open("  \(query)  ", animated: false)
    let card = try #require(palette.card)
    #expect(ideas.newIdea == nil && dashboard.model.page == .overview)
    try a3238Press("\t", code: 48, in: scene.window)
    #expect(scene.window.firstResponder === card.ideaButton)
    try a3238Press("\t", code: 48, in: scene.window)
    #expect(card.field.currentEditor() === scene.window.firstResponder)
    try a3238Press("\t", code: 48, in: scene.window)
    try a3238Press("\r", code: 36, in: scene.window)
    #expect(!palette.isOpen)
    #expect(owner.home.isOn && dashboard.isInHome && dashboard.model.page == .ideas)
    let draft = try #require(ideas.newIdea)
    #expect(draft.text == query && draft.host == nil && !draft.sending)
    #expect(palette.recentCommands.isEmpty && palette.recentFiles.isEmpty)
    let domain = defaults.persistentDomain(forName: scene.suite) ?? [:]
    let leaked = String(describing: domain).contains(query)
    #expect(!leaked)
    let offeredAgain = palette.commands().contains { $0.id == "idea.new" }
    #expect(!offeredAgain)
    card.ideaButton.performClick(nil)
    #expect(ideas.newIdea?.text == query)
}

@MainActor @Test func a3238_commandNavigatesToTheIdeasTabOnlyOnReturn() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let owner = scene.controller
    owner.attachDashboardSample()
    let dashboard = try #require(owner.dashboard)
    let ideas = DashboardIdeas.of(dashboard.model)
    let palette = owner.palette
    palette.open(">new idea", animated: false)
    #expect(palette.items.first?.key == "idea.new")
    #expect(ideas.newIdea == nil && !dashboard.isInFront)
    try a3238Press("\r", code: 36, in: scene.window)
    #expect(dashboard.isInFront && !owner.home.isOn && dashboard.model.page == .ideas)
    #expect(ideas.newIdea?.text == "")
    #expect(palette.recentCommands.first == "idea.new")
}

@MainActor @Test func a3238_sheetOrHostChangeBlocksTheOldAction() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let owner = scene.controller
    owner.attachDashboardSample()
    let dashboard = try #require(owner.dashboard)
    let ideas = DashboardIdeas.of(dashboard.model)
    let palette = owner.palette
    palette.open("A draft", animated: false)
    let button = try #require(palette.card?.ideaButton)
    let sheet = NSView(frame: owner.root.bounds)
    owner.root.addSubview(sheet)
    button.performClick(nil)
    #expect(palette.isOpen && ideas.newIdea == nil && !dashboard.isInFront)
    sheet.removeFromSuperview()
    DashboardCommands.register(DashboardCommands(hosts: { [] }, isReady: { _ in false }, send: { _, _, _ in
        Issue.record("A stale action must not send a command")
    }), for: dashboard.model)
    button.performClick(nil)
    #expect(palette.isOpen && ideas.newIdea == nil && !dashboard.isInFront)
    #expect(palette.text == "A draft" && palette.recentCommands.isEmpty)
    palette.update()
    #expect(button.isHidden)
    palette.close()
}
