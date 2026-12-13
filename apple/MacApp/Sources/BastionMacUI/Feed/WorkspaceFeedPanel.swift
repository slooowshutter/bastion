import AppKit
import BastionKit
import SwiftUI

@MainActor
final class WorkspaceFeedPanel: ObservableObject {
    nonisolated static let id = "workspace.feed"
    private weak var owner: DockWindowController?
    @Published private(set) var feed: WorkspaceFeed?

    init(owner: DockWindowController) {
        self.owner = owner
        owner.dock.onPlace.append { [weak self] in
            guard let self, let dock = self.owner?.dock, dock.model.group(holding: Self.id) == nil else { return }
            dock.forget(Self.id)
            self.feed = nil
        }
    }

    private func snapshot() -> WorkspaceFeed? {
        guard let work = owner?.work, let selection = work.selected else { return nil }
        let hosts = work.hosts()
        let agents = DashboardState.make(hosts: hosts, dots: owner?.chat?.railDots() ?? []).all
        return WorkspaceFeed(selection: selection, hosts: hosts, agents: agents)
    }

    func follow() {
        guard owner?.dock.model.group(holding: Self.id) != nil else { return }
        let next = snapshot()
        if feed != next { feed = next }
    }

    func open() {
        guard let owner, !owner.root.hasSheet else { return }
        owner.home.leave()
        owner.chief.leave()
        let dock = owner.dock
        if let group = dock.model.group(holding: Self.id) {
            dock.change {
                if let maximized = $0.maximized, maximized != group.id { $0.restore() }
                $0.activate(Self.id)
            }
        } else {
            let view = NSHostingView(rootView: WorkspaceFeedView(panel: self))
            view.sizingOptions = []
            view.identifier = NSUserInterfaceItemIdentifier(Self.id)
            let panel = DockPanel(id: Self.id, title: "Feed", isWork: true, view: view)
            let tools = dock.model.group(holding: SearchController.panelID)?.id
            let chats = dock.model.groups.first { $0.tabs.contains { $0.hasPrefix("chat:") } }?.id
            dock.open(panel, in: dock.model.maximized ?? tools ?? chats)
        }
        follow()
    }

    func show(_ agent: DashboardAgent) {
        follow()
        guard feed?.contains(agent) == true else { return }
        DashboardController.openChat(agent, in: owner)
    }

    func needsYou() { owner?.showNeedsYou(nil) }
}

private struct WorkspaceFeedView: View {
    @ObservedObject var panel: WorkspaceFeedPanel

    var body: some View {
        Group {
            if let feed = panel.feed {
                WorkspaceTimeline(feed: feed, show: panel.show, needsYou: panel.needsYou)
                    .id(feed.key)
            } else {
                Text("Choose a ready workspace to see its feed.")
                    .foregroundStyle(Color(Theme.style.soft))
                    .padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(Theme.style.sheet))
    }
}

struct WorkspaceTimeline: View {
    let feed: WorkspaceFeed
    let show: (DashboardAgent) -> Void
    let needsYou: () -> Void
    @State private var filter = WorkspaceFeed.Filter.all

    var body: some View {
        let days = feed.days(filter)
        let waiting = feed.waiting.filter { filter == .all || filter == $0.filter }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Text(feed.context).font(.caption).foregroundStyle(Color(Theme.style.soft))
                Text(feed.name).font(Theme.style.ui(19, .semibold))
                if !feed.stage.isEmpty { Text(feed.stage).fixedSize(horizontal: false, vertical: true) }
                Picker("Activity", selection: $filter) {
                    ForEach(WorkspaceFeed.Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .accessibilityIdentifier("feed.filter")
                if !waiting.isEmpty {
                    Text("Needs you").font(.headline)
                    ForEach(waiting) { event in row(event, waiting: true) }
                }
                if days.isEmpty && waiting.isEmpty {
                    Text("No matching activity").foregroundStyle(Color(Theme.style.soft))
                }
                ForEach(days) { day in
                    Divider()
                    Text(day.id?.formatted(date: .complete, time: .omitted) ?? "Time unknown")
                        .font(.headline)
                    ForEach(day.events) { event in row(event, waiting: false) }
                }
                Text("Shows chat starts and the latest reported activity for each chat, workspace and test.")
                    .foregroundStyle(Color(Theme.style.soft)).font(.caption)
            }
            .padding()
        }
        .font(Theme.style.ui(13))
        .foregroundStyle(Color(Theme.style.text))
        .background(Color(Theme.style.sheet))
    }

    private func row(_ event: WorkspaceFeed.Event, waiting: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: event.symbol)
                .frame(width: 20)
                .foregroundStyle(waiting ? Color(DashboardLook.amber) : Color(Theme.style.soft))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title).lineLimit(2)
                if !event.detail.isEmpty {
                    Text(event.detail).font(.caption).foregroundStyle(Color(Theme.style.soft))
                }
            }
            Spacer(minLength: 0)
            if let agent = event.agent {
                Button("Open chat") { show(agent) }
                    .accessibilityIdentifier("feed.open." + event.id)
            } else if waiting {
                Button("Needs you", action: needsYou)
            }
            if !waiting, let date = event.date {
                Text(date, style: .time)
                    .monospacedDigit().font(.caption).foregroundStyle(Color(Theme.style.soft))
            }
        }
        .buttonStyle(.link)
    }
}
