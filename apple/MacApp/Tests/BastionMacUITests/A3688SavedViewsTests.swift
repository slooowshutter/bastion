import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func suite88() throws -> (UserDefaults, String) {
    let name = "a3688." + UUID().uuidString
    return (try #require(UserDefaults(suiteName: name)), name)
}

@MainActor @Test func a3688_defaultsContainIdentitiesAndRelativeDatesButNeverLiveText() throws {
    let (defaults, suite) = try suite88()
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = HomeSavedViews(defaults: defaults)
    #expect(defaults.object(forKey: HomeSavedViews.key) == nil)
    var filter = HomeWorkspaceFilter(group: .machine, stage: .inProgress, machine: "first",
                                     project: .init(hostID: "first", projectID: "one"), when: .week)
    for mode in HomeWorkspaceMode.allCases {
        let view = HomeSavedView(mode, filter)
        if mode == .overview || mode == .projects {
            #expect(view == nil)
        } else {
            let item = try #require(view)
            let before = try #require(store.views)
            store.keep(item, displayed: before)
            store.keep(item, displayed: before + [item])
            let reopened = HomeSavedViews(defaults: defaults)
            #expect(reopened.views == before + [item])
        }
    }
    filter.query = "transient words"
    #expect(HomeSavedView(.board, filter) == nil)
    filter.query = ""
    filter.machine = "second"
    #expect(HomeSavedView(.board, filter) == nil)
    let records = try #require(defaults.array(forKey: HomeSavedViews.key) as? [[String: String]])
    #expect(records.count == 6)
    #expect(records.allSatisfy {
        $0["when"] == "This week" && $0["host"] == "first" && $0["project"] == "one" &&
            Set($0.keys) == ["layout", "group", "stage", "machine", "host", "project", "when"]
    })
}

@MainActor @Test func a3688_aChangedListOrMalformedEntryIsNeverSilentlyReplaced() throws {
    let (defaults, suite) = try suite88()
    defer { defaults.removePersistentDomain(forName: suite) }
    let first = HomeSavedViews(defaults: defaults)
    let other = HomeSavedViews(defaults: defaults)
    let item = try #require(HomeSavedView(.table, HomeWorkspaceFilter()))
    let board = try #require(HomeSavedView(.board, HomeWorkspaceFilter()))
    first.keep(item, displayed: [])
    other.keep(board, displayed: [])
    #expect(other.views == [item])
    other.keep(board, displayed: [item])
    first.remove(item, displayed: [item])
    #expect(first.views == [item, board])
    for change in [["when": "never"], ["host": "only"], ["layout": "broken"], ["other": "scope"], ["machine": " "]] {
        let bad = item.record.merging(change) { _, rhs in rhs }
        defaults.set([bad], forKey: HomeSavedViews.key)
        first.keep(board, displayed: [])
        #expect(first.views == nil)
        #expect(defaults.array(forKey: HomeSavedViews.key) as? [[String: String]] == [bad])
    }
}

@MainActor @Test func a3688_theHomeMenuRestoresTheExactViewAndRejectsChangedSources() throws {
    let (defaults, suite) = try suite88()
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = HomeSavedViews(defaults: defaults)
    let bench = try A2207Bench(A959States())
    let selection = HomeWorkspaceSelection()
    let projects = AgentsProject.ordered(bench.hosts.hosts)
    let chosen = try #require(projects.first)
    let filter = HomeWorkspaceFilter(group: .project, project: chosen.id, when: .lastWeek)
    selection.filter = filter
    var mode = HomeWorkspaceMode.gallery
    let menu = HomeViewsMenu(model: bench.model, work: bench.work, saved: store, selection: selection,
                             presentation: Binding(get: { mode }, set: { mode = $0 }))
    let keep = menu.actions(projects: projects)
    selection.filter.query = "private"
    keep(.keep)
    #expect(store.views == [])
    selection.filter = filter
    menu.actions(projects: projects)(.keep)
    let saved = try #require(store.views?.first)
    #expect(saved.title(in: projects)?.contains(chosen.name) == true)
    #expect(saved.title(in: []) == nil)
    menu.actions(projects: projects)(.new)
    #expect(mode == .table && selection.filter == HomeWorkspaceFilter())
    let hosts = bench.hosts.hosts
    let open = menu.actions(projects: projects)
    bench.hosts.hosts = hosts + hosts
    open(.open(saved))
    #expect(mode == .table)
    bench.hosts.hosts = hosts
    menu.actions(projects: projects)(.open(saved))
    #expect(mode == .gallery && selection.filter == filter)
    menu.actions(projects: projects)(.remove(saved))
    #expect(store.views == [])
    #expect(bench.spy.workspaces.isEmpty)
    let tokens = bench.model.look.tokens
    for width: CGFloat in [360, 1160] {
        let home = HomeOverview(model: bench.model).notionTokens(tokens)
            .frame(width: width, height: 640).background(Color(tokens.work.color()))
        let png = try Snapshotter.png(of: NSHostingView(rootView: home), size: NSSize(width: width, height: 640), scale: 1)
        #expect(inkShare(of: png, background: tokens.work.color()) > 0.005)
        Attachment.record(png, named: "a3688-views-\(Int(width)).png")
    }
}
