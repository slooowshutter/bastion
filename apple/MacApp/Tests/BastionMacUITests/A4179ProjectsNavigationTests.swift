import AppKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4179Node(_ word: String, in root: NSView) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let node = stack.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        let value: (() -> Any?)? = node.accessibilityValue
        if node.accessibilityIdentifier?() == word || node.accessibilityLabel?() == word
            || value?() as? String == word { return node }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4179_projectsWordOpensTheEmptyListInBothLayoutsAndReturnsToOverview() async throws {
    let words = DashboardPageFocus.words
    let index = try #require(words.firstIndex(of: .page(.agents)))
    #expect(Array(words.dropFirst(index).prefix(3)) == [.page(.agents), .projects, .page(.machines)])
    let app: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: field) }

    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            let defaults = MemoryDefaults()
            let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
            model.registeredApp = { nil }
            let root = NSHostingView(rootView: DashboardView(model: model))
            root.sizingOptions = []
            let window = host(root, size: NSSize(width: 384, height: 640))
            defer { window.close() }
            @MainActor func node(_ word: String) -> AnyObject? { a4179Node(word, in: root) }
            try await a923Until("Projects word") { node("dash-nav-projects")?.accessibilityLabel?() == "Projects" }
            try #require(node("dash-nav-projects")?.accessibilityPerformPress?() == true)
            try await a923Until("Empty Projects selected and revealed") {
                guard let word = node("dash-nav-projects"), word.isAccessibilitySelected?() == true,
                      let frame = word.accessibilityFrame?() else { return false }
                return frame.width > 0 && frame.minX >= window.frame.minX && frame.maxX <= window.frame.maxX
                    && node("No projects yet") != nil
            }
            #expect(model.page == .overview && model.titleProject == nil && model.showingProjects)
            #expect(node("dash-nav-overview")?.isAccessibilitySelected?() != true)
            #expect(node(DashboardOverviewID.mission) == nil && node(HomeOverviewID.needs) == nil)
            let back = layout == .classic ? "home.projects.back" : "dash-nav-overview"
            try #require(node(back)?.accessibilityPerformPress?() == true)
            try await a923Until("Overview restored") {
                node("dash-nav-overview")?.isAccessibilitySelected?() == true && node("No projects yet") == nil
            }
            #expect(!model.showingProjects && !window.isVisible)
            #expect(defaults.string(forKey: DashboardModel.pageKey) == nil)
        }
    }
}

@MainActor @Test func a4179_keysRejectCoveredAndRetiredVisitsAndKeepAnExplicitProject() throws {
    let (dock, board) = try a959Window(A959States())
    defer { dock.dock.window?.close() }
    let model = board.model
    board.view.window?.makeFirstResponder(nil)
    let keys = DashboardPageKeys(model)
    let word = DashboardPageFocus.projects
    let wrongFocus: Bool = keys.handle(word, focused: .page(.overview), key: .return, modifiers: [])
    #expect(!wrongFocus)
    #expect(!keys.handle(word, focused: word, key: .space, modifiers: .command))
    let cover = NSView(frame: dock.root.bounds)
    dock.root.addSubview(cover)
    keys.press(word)
    #expect(keys.handle(word, focused: word, key: .space, modifiers: []))
    #expect(model.page == .needsYou && !model.showingProjects)
    cover.removeFromSuperview()
    try #require(keys.handle(word, focused: word, key: .return, modifiers: []))
    try #require(model.page == .overview && model.showingProjects)
    let old = DashboardPageKeys(model)
    model.page = .overview
    #expect(!model.showingProjects)
    let overview = DashboardPageKeys(model)
    try #require(overview.handle(word, focused: word, key: .space, modifiers: []))
    old.press(.page(.machines))
    let consumed: Bool = old.handle(.page(.agents), focused: .page(.agents), key: .space, modifiers: [])
    #expect(consumed)
    #expect(model.page == .overview && model.showingProjects)
    DashboardPageKeys(model).press(.page(.needsYou))
    #expect(model.page == .needsYou && !model.showingProjects)

    let project = try #require(AgentsProject.ordered(dock.work.hosts()).first?.id)
    dock.dock.controller.showProjectInHome(project)
    #expect(model.titleProject == project && DashboardPageFocus.selected(in: model) == word)
    DashboardPageKeys(model).press(word)
    #expect(model.titleProject == project && model.showingProjects)
    model.page = .overview
    #expect(model.titleProject == nil && DashboardPageFocus.selected(in: model) == .page(.overview))
}

@MainActor @Test func a4179_projectsRetireMountedWorkCardsUntilTheFreshOverviewArms() async throws {
    let box = A959States()
    let bench = try A2207Bench(box, hosts: a2207Own)
    let model = bench.model
    let test = try #require(bench.work.tests.first)
    try await bench.armed(test.id, box)
    let shown = try #require(model.needsYou.shown[test.id])
    let visit = model.overviewVisit
    DashboardPageKeys(model).press(.projects)
    try #require(model.showingProjects)
    model.noteNeedsYouShown(test.id, card: shown.card, token: shown.token, on: .overview)
    #expect(model.needsYou.shown[test.id] == nil && !model.needsYouArmed(test.id))
    #expect(!model.currentWorkCard(test.id, token: shown.token))
    #expect(!bench.work.answer(test, .works) && bench.work.sending.isEmpty)
    try await bench.until("Projects replaced the work cards") { model.needsYou.shown.isEmpty }
    DashboardPageKeys(model).press(.page(.overview))
    try await bench.drawn(test.id)
    #expect(!model.acceptsOverviewAction(visit))
    #expect(!model.currentWorkCard(test.id, token: shown.token))
    #expect(!model.needsYouArmed(test.id))
    try await bench.armed(test.id, box)
}
