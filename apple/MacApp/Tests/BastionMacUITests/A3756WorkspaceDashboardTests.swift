import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3756_totalsUseUniqueWorkspacesAndOnlyTheirReportedStages() throws {
    let bench = try A2207Bench(A959States())
    func read(_ filter: HomeWorkspaceFilter = HomeWorkspaceFilter()) -> HomeWorkspaceDashboardData {
        HomeWorkspaceDashboardData(model: bench.model, work: bench.work, filter: filter)
    }
    let all = read()
    #expect(!all.partial)
    #expect(all.slices.first?.rows(in: all.layout) == all.layout.rows)
    let review = read(.init(stage: .inReview))
    #expect(Set(review.layout.rows.map(\.workspaceID)) == ["w-alpha", "w-beta"])
    let exact = try #require(review.slices.first { $0.stage == .inReview })
    #expect(exact.rows(in: review.layout).map(\.workspaceID) == ["w-alpha"])
    let ready = try #require(review.slices.first { $0.stage == .readyToMerge })
    #expect(ready.rows(in: review.layout).map(\.workspaceID) == ["w-beta"])
    bench.hosts.hosts[0].work.progress["w-alpha"]?.workspaceID = "w-beta"
    bench.hosts.hosts[0].work.progress["w-beta"]?.stage = .UNRECOGNIZED(93)
    let missing = read()
    #expect(missing.layout.rows.count == all.layout.rows.count)
    #expect(missing.slices.allSatisfy { $0.stage != .inReview && $0.stage != .readyToMerge })
    #expect(read(.init(stage: .inReview)).slices.isEmpty)
    #expect(!read(.init(stage: .inProgress)).layout.rows.contains { $0.workspaceID == "w-fail" })
    let host = bench.hosts.hosts[0]
    bench.hosts.hosts.append(host)
    let ambiguous = read(.init(machine: host.chip.id))
    #expect(ambiguous.partial && ambiguous.slices.isEmpty)
    bench.hosts.hosts = [host]
    bench.hosts.hosts[0].work.projects = []
    let orphaned = read()
    #expect(orphaned.partial && orphaned.slices.isEmpty)
    bench.hosts.hosts[0].work.workspaces = []
    let empty = read()
    #expect(!empty.partial && empty.slices.isEmpty)
    bench.hosts.hosts = []
    let unavailable = read()
    #expect(unavailable.partial && unavailable.slices.isEmpty)
}

@MainActor @Test func a3756_dashboardIsTransientAndASavedLayoutRestoresItsFilters() throws {
    let suite = "A3756-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = HomeSavedViews(defaults: defaults)
    let bench = try A2207Bench(A959States())
    let selection = HomeWorkspaceSelection()
    let projects = AgentsProject.ordered(bench.hosts.hosts)
    let filter = HomeWorkspaceFilter(group: .machine, stage: .inReview)
    let saved = try #require(HomeSavedView(.gallery, filter))
    store.keep(saved, displayed: [])
    var mode: HomeWorkspaceMode?
    let menu = HomeViewsMenu(model: bench.model, work: bench.work, saved: store, selection: selection,
                             presentation: Binding(get: { mode ?? .overview }, set: { mode = $0 }),
                             dashboard: { mode == nil })
    let action = menu.actions(projects: projects)
    action(.keep)
    #expect(store.views == [saved])
    mode = .overview
    action(.open(saved))
    #expect(mode == .overview)
    mode = nil
    menu.actions(projects: projects)(.open(saved))
    #expect(mode == .gallery && selection.filter == filter)
}

@MainActor private func a3756EnableAX() -> @MainActor () -> Void {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let previous = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    return { _ = app.perform(set, with: NSNumber(value: previous), with: key) }
}

@MainActor private func a3756Node(_ root: NSView, _ key: String) -> AnyObject? {
    var nodes: [AnyObject] = [root]
    var seen = Set<ObjectIdentifier>()
    while let element = nodes.popLast() {
        if !seen.insert(ObjectIdentifier(element)).inserted { continue }
        if element.accessibilityIdentifier?() == key || element.accessibilityLabel?() == key ||
            element.accessibilityTitle?() == key { return element }
        nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3756_homeStartsOnOverviewAndOffersDashboardInTheSamePicker() async throws {
    let restore = a3756EnableAX()
    defer { restore() }
    let bench = try A2207Bench(A959States())
    let tokens = bench.model.look.tokens
    let size = NSSize(width: 1240, height: 980)
    let view = HomeOverview(model: bench.model).frame(width: size.width, height: size.height)
        .background(Color(tokens.work.color()))
    let root = NSHostingView(rootView: view)
    let window = host(root, size: size)
    defer { window.close() }
    @MainActor func node(_ word: String) -> AnyObject? { a3756Node(root, word) }
    try await a923Until("Overview with the Dashboard choice") { node("Dashboard") != nil && node(HomeOverviewID.workspaces) != nil }
    #expect(node("home.dashboard.number.all") == nil)
    // AppKit exposes a label for each segment. The control owns the action.
    let choice = try #require(node("Dashboard"))
    var pending: [NSView] = [root]
    var picker: (NSSegmentedControl, Int)?
    while let view = pending.popLast() {
        if let control = view as? NSSegmentedControl,
           let index = (0..<control.segmentCount).first(where: { control.label(forSegment: $0) == "Dashboard" }) {
            picker = (control, index)
            break
        }
        pending += view.subviews
    }
    if let (control, index) = picker {
        try #require(control.isEnabled && control.isEnabled(forSegment: index))
        try #require(control.selectedSegment >= 0)
        #expect(control.label(forSegment: control.selectedSegment) == "Overview")
        control.selectedSegment = index
        let sent = control.sendAction(control.action, to: control.target)
        try #require(sent)
    } else {
        let pressed = choice.accessibilityPerformPress?()
        try #require(pressed == true, "Picker choice \(type(of: choice)), role \(String(describing: choice.accessibilityRole?()))")
    }
    try await a923Until("composed dashboard") { node("home.dashboard.number.all") != nil && node("home.dashboard.open.list") != nil }
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3756-picker.png")
    try #require(node("home.dashboard.open.list")?.accessibilityPerformPress?() == true)
    try await a923Until("full workspace list") { node("home.filter.search") != nil && node("home.dashboard.number.all") == nil }
}

@MainActor @Test func a3756_drillAndBackPreserveFilterAndOpenOnlyTheCurrentWorkspace() async throws {
    let restore = a3756EnableAX()
    defer { restore() }

    let bench = try A2207Bench(A959States())
    let selection = HomeWorkspaceSelection()
    let filter = HomeWorkspaceFilter(group: .project, stage: .inReview)
    selection.filter = filter
    let snapshot = HomeWorkspaceDashboardData(model: bench.model, work: bench.work, filter: filter)
    let alpha = try #require(snapshot.layout.rows.first { $0.workspaceID == "w-alpha" })
    let beta = try #require(snapshot.layout.rows.first { $0.workspaceID == "w-beta" })
    var mode: HomeWorkspaceMode?
    let view = HomeWorkspaceDashboard(model: bench.model, work: bench.work, selection: selection,
                                     presentation: Binding(get: { mode }, set: { mode = $0 }), width: 1080)
        .notionTokens(bench.model.look.tokens)
    let root = NSHostingView(rootView: view)
    let window = host(root, size: NSSize(width: 1080, height: 900))
    defer { window.close() }

    @MainActor func node(_ id: String) -> AnyObject? { a3756Node(root, id) }
    let review = "home.dashboard.number." + String(BNWorkspaceStage.inReview.rawValue)
    let first = "home.list." + alpha.id
    let second = "home.list." + beta.id
    try await a923Until("dashboard previews") { node(review) != nil && node(second) != nil && !bench.model.needsYou.cover.covered }
    let oldButton = try #require(node(review))
    bench.hosts.hosts[0].work.progress["w-alpha"]?.stage = .idea
    _ = oldButton.accessibilityPerformPress?()
    bench.model.objectWillChange.send()
    try await a923Until("changed stage leaves the filter") { node(review) == nil && node(first) == nil }
    #expect(node("home.dashboard.back") == nil)
    bench.hosts.hosts[0].work.progress["w-alpha"]?.stage = .inReview
    bench.model.objectWillChange.send()
    try await a923Until("unchanged dashboard") { node(review) != nil && node("home.dashboard.back") == nil }
    try #require(node(review)?.accessibilityPerformPress?() == true)
    try await a923Until("only in review") { node("home.dashboard.back") != nil && node(first) != nil && node(second) == nil }
    try #require(node("home.dashboard.back")?.accessibilityPerformPress?() == true)
    try await a923Until("all selected rows") { node(second) != nil && node("home.dashboard.open.gallery") != nil }
    try #require(node("home.dashboard.open.gallery")?.accessibilityPerformPress?() == true)
    try await a923Until("full gallery with the same filters") { mode == .gallery && selection.filter == filter }
    mode = nil
    let spy = bench.spy
    bench.model.openChat = { lead in
        #expect(lead.hostID == alpha.hostID)
        spy.workspaces.append(lead.workspaceID)
    }
    let old = try #require(node(first))
    let source = bench.hosts.hosts
    bench.hosts.hosts[0].work.projects[0].createdMs += 1
    _ = old.accessibilityPerformPress?()
    #expect(spy.workspaces.isEmpty)
    bench.hosts.hosts.removeFirst()
    _ = old.accessibilityPerformPress?()
    #expect(spy.workspaces.isEmpty)
    bench.hosts.hosts = source
    selection.filter.query = "does not match any workspace"
    try await a923Until("empty results") { node(first) == nil && node("home.filter.all") != nil }
    selection.filter = filter
    try await a923Until("workspace returned") { node(first) != nil }
    try #require(node(first)?.accessibilityPerformPress?() == true)
    try await a923Until("verified workspace opened") { !spy.workspaces.isEmpty }
    #expect(spy.workspaces == [alpha.workspaceID])
}

@MainActor @Test func a3756_dashboardFitsNarrowAndWideNotionHome() throws {
    let bench = try A2207Bench(A959States())
    let now = bench.model.nowMs
    bench.change { hosts in
        for index in hosts[0].work.workspaces.indices {
            hosts[0].work.workspaces[index].createdMs = now - 86_400_000
        }
    }
    let tokens = bench.model.look.tokens
    for width: CGFloat in [360, 1080] {
        let size = NSSize(width: width, height: 1750)
        let view = HomeWorkspaceDashboard(model: bench.model, work: bench.work, selection: HomeWorkspaceSelection(),
                                          presentation: .constant(nil), width: width)
            .notionTokens(tokens)
            .frame(width: width, height: size.height, alignment: .topLeading)
            .background(Color(tokens.work.color()))
        let png = try Snapshotter.png(of: NSHostingView(rootView: view), size: size, scale: 1)
        #expect(inkShare(of: png, background: tokens.work.color()) > 0.005)
        Attachment.record(png, named: "a3756-dashboard-\(Int(width)).png")
    }
}
