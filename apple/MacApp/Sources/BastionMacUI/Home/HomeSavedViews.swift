import BastionKit
import SwiftUI

@MainActor final class HomeWorkspaceSelection: ObservableObject {
    @Published var filter = HomeWorkspaceFilter()
}

/// Only identities and choices belong in defaults. Resolve labels and date windows each time a view opens.
struct HomeSavedView: Hashable {
    let mode: HomeWorkspaceMode
    let filter: HomeWorkspaceFilter

    init?(_ mode: HomeWorkspaceMode, _ filter: HomeWorkspaceFilter) {
        guard mode != .overview, mode != .projects, filter.query.isEmpty, filter.stage != .archived else { return nil }
        if let project = filter.project, let machine = filter.machine, machine != project.hostID { return nil }
        for id in [filter.machine, filter.project?.hostID, filter.project?.projectID].compactMap({ $0 }) {
            guard !id.isEmpty, !id.unicodeScalars.contains(where: {
                $0.properties.generalCategory == .control || $0.properties.isBidiControl || $0.properties.isWhitespace
            }) else { return nil }
        }
        self.mode = mode
        self.filter = filter
    }

    var record: [String: String] {
        var entry = ["layout": mode.rawValue, "group": filter.group.rawValue]
        entry["stage"] = filter.stage?.rawValue
        entry["machine"] = filter.machine
        entry["host"] = filter.project?.hostID
        entry["project"] = filter.project?.projectID
        entry["when"] = filter.when?.rawValue
        return entry
    }

    init?(record: [String: String]) {
        guard let mode = record["layout"].flatMap(HomeWorkspaceMode.init(rawValue:)),
              let group = record["group"].flatMap(HomeWorkspaceFilter.Group.init(rawValue:)) else { return nil }
        var filter = HomeWorkspaceFilter(group: group)
        filter.stage = record["stage"].flatMap(SidebarGroup.init(rawValue:))
        filter.when = record["when"].flatMap(HomeWorkspaceFilter.When.init(rawValue:))
        filter.machine = record["machine"]
        if let host = record["host"], let project = record["project"] {
            filter.project = AgentsProject.ID(hostID: host, projectID: project)
        }
        self.init(mode, filter)
        // Unknown fields or invalid scopes must never silently become wider views.
        guard self.record == record else { return nil }
    }

    var symbol: String {
        switch mode {
        case .table: "tablecells"
        case .board: "rectangle.split.3x1"
        case .gallery: "square.grid.2x2"
        case .calendar: "calendar"
        case .timeline: "chart.bar.xaxis"
        case .list, .projects, .overview: "list.bullet"
        }
    }

    func title(in projects: [AgentsProject]) -> String? {
        var parts = ["\(mode.rawValue) by \(filter.group.rawValue.lowercased())"]
        if let id = filter.project {
            guard let project = projects.first(where: { $0.id == id }) else { return nil }
            parts.append(project.title)
        }
        if let host = filter.machine {
            guard let machine = projects.first(where: { $0.id.hostID == host }) else { return nil }
            parts.append("On \(machine.machine)")
        }
        if let stage = filter.stage { parts.append(stage.title) }
        if let when = filter.when { parts.append(when.rawValue) }
        return parts.joined(separator: " · ")
    }
}

/// A second window can update the same defaults while a menu is open.
@MainActor final class HomeSavedViews: ObservableObject {
    static let key = "bastion.dashboard.workspaceViews"
    @Published private(set) var views: [HomeSavedView]?
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        refresh()
    }

    private func read() -> [HomeSavedView]? {
        guard let stored = defaults.object(forKey: Self.key) else { return [] }
        guard let entries = stored as? [[String: String]] else { return nil }
        let items = entries.compactMap(HomeSavedView.init(record:))
        guard entries.count == items.count, Set(items).count == items.count else { return nil }
        return items
    }

    func refresh() {
        let current = read()
        if views != current { views = current }
    }

    func matches(_ displayed: [HomeSavedView]) -> Bool {
        refresh()
        return views == displayed
    }

    func keep(_ view: HomeSavedView, displayed: [HomeSavedView]) {
        guard matches(displayed), !displayed.contains(view) else { return }
        store(displayed + [view])
    }

    func remove(_ view: HomeSavedView, displayed: [HomeSavedView]) {
        guard matches(displayed), displayed.contains(view) else { return }
        store(displayed.filter { $0 != view })
    }

    private func store(_ items: [HomeSavedView]) {
        defaults.set(items.map(\.record), forKey: Self.key)
        refresh()
    }
}

struct HomeViewsMenu: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    @ObservedObject var saved: HomeSavedViews
    @ObservedObject var selection: HomeWorkspaceSelection
    @Binding var presentation: HomeWorkspaceMode
    var dashboard: @MainActor () -> Bool = { false }

    enum Action {
        case new, keep, open(HomeSavedView), remove(HomeSavedView)
    }

    /// Menu actions can be delivered after a refresh, including from the keyboard.
    func actions(projects: [AgentsProject]) -> (Action) -> Void {
        let mode = presentation
        let composed = dashboard()
        let filter = selection.filter
        let project = model.titleProject
        let displayed = saved.views
        return { action in
            guard model.layout() == .notion, model.page == .overview, presentation == mode,
                  dashboard() == composed, selection.filter == filter, model.titleProject == project else { return }
            let live = AgentsProject.ordered(work.source.hosts())
            switch action {
            case .new:
                selection.filter = HomeWorkspaceFilter()
                presentation = .table
            case .keep:
                guard !composed, let items = displayed, let current = HomeSavedView(mode, filter), let name = current.title(in: projects),
                      current.title(in: live) == name else { return }
                saved.keep(current, displayed: items)
            case .open(let item):
                guard let items = displayed, saved.matches(items), items.contains(item), let name = item.title(in: projects), item.title(in: live) == name else { return }
                selection.filter = item.filter
                presentation = item.mode
            case .remove(let item):
                guard let items = displayed, item.title(in: projects) == item.title(in: live) else { return }
                saved.remove(item, displayed: items)
            }
        }
    }

    var body: some View {
        let mode = presentation
        let filter = selection.filter
        let current = dashboard() ? nil : HomeSavedView(mode, filter)
        let projects = AgentsProject.ordered(work.source.hosts())
        let act = actions(projects: projects)
        Menu {
            Button("New view", systemImage: "plus") { act(.new) }
                .accessibilityIdentifier("home.views.new")
            if let items = saved.views {
                if let current {
                    let name = current.title(in: projects)
                    if items.contains(current) {
                        Label("View kept", systemImage: "checkmark")
                    } else {
                        Button("Keep this view", systemImage: "bookmark") {
                            act(.keep)
                        }
                        .disabled(name == nil)
                        .accessibilityIdentifier("home.views.keep")
                    }
                } else if mode != .projects && mode != .overview {
                    Text(filter.query.isEmpty ? "Select matching filters to keep this view" : "Clear the search to keep this view")
                }
                if !items.isEmpty {
                    Divider()
                    ForEach(Array(items.enumerated()), id: \.element) { index, item in
                        let name = item.title(in: projects)
                        Button(name ?? unavailable(item, index), systemImage: item.symbol) {
                            act(.open(item))
                        }
                        .disabled(name == nil)
                        .accessibilityIdentifier("home.views.open.\(index)")
                    }
                    Menu("Remove a view") {
                        ForEach(Array(items.enumerated()), id: \.element) { index, item in
                            let name = item.title(in: projects)
                            Button(name ?? unavailable(item, index), role: .destructive) {
                                act(.remove(item))
                            }
                            .accessibilityIdentifier("home.views.remove.\(index)")
                        }
                    }
                }
            } else {
                Text("Saved views could not be read")
            }
        } label: {
            Label("Views", systemImage: "bookmark")
        }
        .fixedSize()
        .accessibilityIdentifier("home.views")
        .onAppear { saved.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in saved.refresh() }
    }

    private func unavailable(_ item: HomeSavedView, _ index: Int) -> String {
        "\(item.mode.rawValue) \(index + 1) · Unavailable"
    }
}
