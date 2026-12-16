import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private final class A4659Data {
    var hosts: [WorkHost]
    var machines: [NeedsYouMachine] = []
    var leads: [DashboardAgent] = []
    var opened: [String] = []

    init() throws {
        hosts = a1712Hosts(try Fixture.shellModel().hosts, A959States())
        let alpha = try #require(hosts[0].work.workspaces.first { $0.workspaceID == "w-alpha" })
        for index in hosts.indices { hosts[index].work.workspaces = [alpha] }
        let first = hosts[0].chip.id
        leads = ["first", "second"].map {
            DashboardAgent(id: $0, hostID: first, workspaceID: alpha.workspaceID, name: $0, model: "", task: "", status: .needsYou)
        }
    }

    func dashboard(_ defaults: UserDefaults) -> DashboardModel {
        let model = DashboardModel(style: StyleModel(defaults: MemoryDefaults()), defaults: defaults)
        model.layout = { .notion }
        model.isFixture = true
        model.registeredApp = { nil }
        model.read = { [self] in DashboardState(leads: leads) }
        var source = NeedsYouWorkSource.none
        source.hosts = { [self] in hosts }
        source.machines = { [self] in machines }
        source.openWorkspace = { [self] host, _ in opened.append(host) }
        NeedsYouWork.register(NeedsYouWork(model: model, source: source), for: model)
        model.refresh()
        return model
    }
}

@MainActor private func a4659AX() -> @MainActor () -> Void {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    return { _ = app.perform(set, with: NSNumber(value: before), with: key) }
}

@MainActor private func a4659Node(_ root: NSView, _ key: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var queue: [AnyObject] = [root]
    var seen = [ObjectIdentifier: AnyObject]()
    while let node = queue.popLast() {
        guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
        if node.accessibilityIdentifier?() == key || node.accessibilityLabel?() == key || node.accessibilityTitle?() == key {
            return node
        }
        queue += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor private func a4659Choose(_ name: String, in root: NSView) throws {
    var pending = [root]
    while let view = pending.popLast() {
        if let picker = view as? NSSegmentedControl,
           let index = (0..<picker.segmentCount).first(where: { picker.label(forSegment: $0) == name }) {
            try #require(picker.isEnabled && picker.isEnabled(forSegment: index))
            picker.selectedSegment = index
            let sent = picker.sendAction(picker.action, to: picker.target)
            try #require(sent)
            return
        }
        pending += view.subviews
    }
    try #require(a4659Node(root, name)?.accessibilityPerformPress?() == true)
}

@MainActor @Test func a4659_onlyADirectBoardOrTablePickChangesTheShortcutAcrossWindows() async throws {
    let restore = a4659AX()
    defer { restore() }
    let data = try A4659Data()
    let defaults = MemoryDefaults()
    let key = DashboardModel.workspaceModeKey
    let suffix = "." + NeedsYouStageRow.key(data.hosts[0].chip.id, "w-alpha")
    let root = NSHostingView(rootView: HomeOverview(model: data.dashboard(defaults)))
    let window = host(root, size: NSSize(width: 1400, height: 950))
    defer { window.close() }
    func node(_ id: String) -> AnyObject? { a4659Node(root, id) }
    func open() async throws {
        try await a923Until("Workspaces from Overview") { node("home.workspaces.open") != nil && node(HomeOverviewID.workspaces) != nil }
        try #require(node("home.workspaces.open")?.accessibilityPerformPress?() == true)
    }

    try await open()
    try await a923Until("the initial Board") { node("home.board" + suffix) != nil }
    #expect(defaults.object(forKey: key) == nil)
    try a4659Choose("Table", in: root)
    try await a923Until("Table picked explicitly") { node("home.table" + suffix) != nil }
    #expect(defaults.string(forKey: key) == "Table")
    try a4659Choose("List", in: root)
    try await a923Until("a different layout") { node("home.list" + suffix) != nil }
    #expect(defaults.string(forKey: key) == "Table")
    #expect(defaults.object(forKey: HomeSavedViews.key) == nil)

    root.rootView = HomeOverview(model: data.dashboard(defaults))
    try await open()
    try await a923Until("reopened Table") { node("home.table" + suffix) != nil }
    try a4659Choose("Board", in: root)
    try await a923Until("explicit Board") { node("home.board" + suffix) != nil }
    #expect(defaults.string(forKey: key) == "Board")
    let other = MemoryDefaults()
    other.set(["Table"], forKey: key)
    root.rootView = HomeOverview(model: data.dashboard(other))
    try await open()
    try await a923Until("invalid preference falls back to Board") { node("home.board" + suffix) != nil }
    #expect(other.object(forKey: key) as? [String] == ["Table"])
    #expect(!window.isVisible)
}

@MainActor @Test func a4659_narrowTableCountsEachWorkspaceAndKeepsMissingFactsDistinctFromZero() async throws {
    let restore = a4659AX()
    defer { restore() }
    let data = try A4659Data()
    let defaults = MemoryDefaults()
    defaults.set("Table", forKey: DashboardModel.workspaceModeKey)
    let model = data.dashboard(defaults)
    let root = NSHostingView(rootView: HomeOverview(model: model))
    let window = host(root, size: NSSize(width: 420, height: 980))
    defer { window.close() }
    func node(_ id: String) -> AnyObject? { a4659Node(root, id) }
    func line(_ id: String) -> String? {
        guard let item = node("home.workspaces." + id) else { return nil }
        if let label = item.accessibilityLabel?(), !label.isEmpty { return label }
        let value: (() -> Any?)? = item.accessibilityValue
        return value?() as? String
    }
    let first = data.hosts[0].chip.id
    let second = data.hosts[1].chip.id
    let id = "home.table." + NeedsYouStageRow.key(second, "w-alpha")
    try await a923Until("the narrow shortcut") { node("home.workspaces.open") != nil }
    try #require(node("home.workspaces.open")?.accessibilityPerformPress?() == true)
    try await a923Until("same ID across Macs, two waiting chats in one workspace") {
        line("count") == "2 workspaces, 1 needs you" && node(id) != nil
    }
    data.leads = []
    model.refresh()
    try await a923Until("the updated mark") { line("count") == "2 workspaces, 0 need you" }
    let old = try #require(node(id))
    data.machines = [NeedsYouMachine(id: second, name: "Work Mac", needsUpdate: false, reason: "Offline")]
    _ = old.accessibilityPerformPress?()
    model.objectWillChange.send()
    try await a923Until("only the verified machine") {
        node(id) == nil && line("count") == "1 verified workspace, 0 need you" && line("partial")?.contains("Mac") == true
    }
    #expect(data.opened.isEmpty)
    data.machines = []
    data.hosts.removeLast()
    let duplicate = try #require(data.hosts.first)
    try #require(duplicate.chip.id == first)
    data.hosts.append(duplicate)
    model.objectWillChange.send()
    try await a923Until("ambiguous report") { line("count") == nil && line("partial")?.contains("ambiguous") == true }
    data.hosts = [duplicate]
    data.hosts[0].work.workspaces = []
    model.objectWillChange.send()
    try await a923Until("a confirmed empty report") { line("count") == "0 workspaces, 0 need you" && line("partial") == nil }
    #expect(!window.isVisible)
}
