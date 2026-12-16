import AppKit
import BastionKit
import SwiftUI

@MainActor
final class WorkspaceFeedPanel: NSObject, ObservableObject {
    nonisolated static let id = "workspace.feed"
    nonisolated static let layoutKey = "workspace-feed.variant"
    private weak var owner: DockWindowController?
    private weak var app: AppModel?
    private weak var installedView: NSView?
    private var active = false
    let figures = FeedFigures()
    let commits = FeedCommits()
    let recent = FeedRecentActivity()
    private var windowVisible: @MainActor (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) }
    private var visit = UUID()
    @Published private var linkRing: ShowLinkRing?
    private(set) var linkedDay: FeedDayLink.Heading?
    var headerRing: ShowLinkRing? { linkedDay == nil ? linkRing : nil }
    var dayRing: ShowLinkRing? { linkedDay == nil ? nil : linkRing }
    private var headerTarget: MenuTarget?
    @Published private var dayVisit = UUID()
    @Published private(set) var activity = WorkspaceFeed.Filter.all
    private let defaults: UserDefaults
    private(set) var turnVisit = UUID()
    @Published private(set) var feed: WorkspaceFeed? {
        didSet {
            turnVisit = UUID()
            if activity != .all, oldValue?.key != feed?.key || oldValue?.createdMs != feed?.createdMs { activity = .all }
            if linkedDay != nil { endHeaderLink() }
        }
    }
    @Published private(set) var review: FeedReview?
    private var reviewVisit = UUID()
    @Published private(set) var visible = false
    @Published var layout: WorkspaceFeed.Layout {
        didSet {
            defaults.set(layout.preferenceID, forKey: Self.layoutKey)
            if oldValue != layout {
                endHeaderLink()
                dayVisit = UUID()
                reviewVisit = UUID()
                refreshReview()
            }
            figures.follow()
        }
    }

    init(owner: DockWindowController, defaults: UserDefaults? = nil) {
        self.owner = owner
        let store = defaults ?? (owner.chat?.defaults == nil ? MemoryDefaults() : SettingsDefaults.app())
        self.defaults = store
        let saved = store.object(forKey: Self.layoutKey) as? String
        layout = WorkspaceFeed.Layout.allCases.first { $0.preferenceID == saved } ?? .timeline
        super.init()
        for name in [NSWindow.didChangeOcclusionStateNotification, HomeEvents.didChange, ChiefEvents.didChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged(_:)), name: name, object: owner.window)
        }
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, NSLocale.currentLocaleDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(calendarChanged(_:)), name: name, object: nil)
        }
        owner.dock.onPlace.append { [weak self] in
            guard let self, let dock = self.owner?.dock, self.installedView != nil else { return }
            if dock.model.group(holding: Self.id) == nil {
                // Reset installs the standard layout directly, so Notion keeps a detached registration.
                if AppearanceSettings.current.layout == .notion {
                    self.clear()
                } else {
                    self.leave()
                }
            } else {
                self.visibilityChanged()
            }
        }
    }

    func register() {
        guard let dock = owner?.dock, dock.panel(Self.id) == nil else { return }
        let view = NSHostingView(rootView: WorkspaceFeedView(panel: self, figures: figures, commits: commits, recent: recent))
        installedView = view
        view.sizingOptions = []
        view.identifier = NSUserInterfaceItemIdentifier(Self.id)
        var panel = DockPanel(id: Self.id, title: "Feed", isWork: true, view: view)
        panel.glyph = .history
        dock.register(panel)
    }

    func leave() {
        if let installedView, let dock = owner?.dock, dock.panel(Self.id)?.view === installedView {
            dock.forget(Self.id)
        }
        installedView = nil
        clear()
    }

    private func clear() {
        guard active || feed != nil else { return }
        active = false
        if visible { visible = false }
        if feed != nil { feed = nil }
        refreshReview()
        figures.follow()
    }

    func attach(_ app: AppModel, visibility: (@MainActor (NSWindow) -> Bool)? = nil) {
        guard let owner, owner.root.feed === self, (app.host as? DockAppHost)?.controller === owner else { return }
        if let visibility { windowVisible = visibility }
        if self.app !== app {
            app.review.feedApp = app
            // A Git update can arrive without a change to the window title or the dock.
            app.followChanges { [weak self, weak app] in
                guard let self, self.app === app, active else { return }
                refreshReview()
            }
        }
        self.app = app
        figures.attach(app, owner: owner)
        visibilityChanged()
    }

    var windowIsVisible: Bool {
        guard let window = owner?.window, !window.isMiniaturized else { return false }
        return windowVisible(window)
    }

    @objc private func visibilityChanged(_ note: Notification? = nil) {
        refresh(placementOnly: true)
    }

    @objc private func calendarChanged(_ note: Notification) {
        dayVisit = UUID()
        if linkedDay != nil { endHeaderLink() }
    }

    func selectActivity(_ choice: WorkspaceFeed.Filter, in key: ReviewController.Key) {
        guard feed?.key == key, choice != activity else { return }
        dayVisit = UUID()
        if linkedDay != nil { endHeaderLink() }
        activity = choice
    }

    private func snapshot(preview: Bool = false) -> WorkspaceFeed? {
        guard let work = owner?.work, let selection = work.selected else { return nil }
        let hosts = work.hosts()
        let agents = DashboardState.make(hosts: hosts, dots: owner?.chat?.railDots() ?? []).all
        var next = WorkspaceFeed(selection: selection, hosts: hosts, agents: agents)
        if preview { return next }
        if next?.key != feed?.key { visit = UUID() }
        if let chat = owner?.chat {
            if app != nil, let key = next?.key {
                next?.chatTargets = DashboardAgentTarget.targets(hosts, chat: chat, fixture: false).filter { _, target in
                    target.shown.hostID == key.hostID && target.shown.workspaceID == key.workspaceID
                }
            }
            next?.readWaits(hosts: hosts, chat: chat, visit: visit, now: .now)
        }
        return next
    }

    func follow() {
        refresh(placementOnly: false)
    }

    private func refresh(placementOnly: Bool) {
        guard let owner, let installedView, let window = owner.window else { return }
        let mounted = installedView.window === window && !installedView.isHiddenOrHasHiddenAncestor &&
            !owner.root.isHome && owner.root.chiefHost == nil &&
            owner.dock.panel(Self.id)?.view === installedView && owner.dock.model.group(holding: Self.id)?.active == Self.id
        guard mounted || active else { return }
        let shown = mounted && windowIsVisible
        if visible != shown { visible = shown }
        // Standalone fixtures render their mounted tabs in an offscreen window.
        let wasActive = active
        active = shown || (mounted && app == nil)
        if active && (!placementOnly || !wasActive) {
            let next = snapshot()
            if feed != next { feed = next }
        }
        refreshReview()
        figures.follow()
    }

    private func currentTarget() -> MenuTarget? {
        guard active, visible, windowIsVisible, let feed, let owner, let app,
              !owner.root.isHome, !owner.chief.isOn,
              let location = owner.dock.model.group(holding: Self.id), location.active == Self.id,
              owner.dock.model.maximized == nil || owner.dock.model.maximized == location.id,
              let group = owner.dock.groupView(location.id), let view = installedView,
              view.window === owner.window, view.superview === group, !view.isHiddenOrHasHiddenAncestor,
              let target = menuTarget(in: group), app.review.key == feed.key,
              target.selection.workspace.createdMs == feed.createdMs else { return nil }
        return target
    }

    private func commitSource(_ target: MenuTarget) -> FeedCommits.Target? {
        let selected = target.selection
        guard let app, let view = target.existing, let project = selected.project,
              let request = BranchHistory.Request(workspace: selected.workspace, project: project),
              request == feed?.branch,
              let source = FeedReview.Source(selected, in: app),
              let page = app.review.chatPageReview(for: selected),
              page.connection == ObjectIdentifier(target.host.connection) else { return nil }
        return .init(view: view, machine: target.host, source: source, reviewVisit: page.visit, request: request)
    }

    func commitTarget() -> FeedCommits.Target? { currentTarget().flatMap { commitSource($0) } }

    var canCheckCommits: Bool { owner?.palette.isOpen == false }

    private func recentSource(_ target: MenuTarget?, branch: FeedCommits.Target?) -> FeedRecentActivity.Target? {
        guard canCheckCommits, let target, let branch, let project = target.selection.project,
              let host = app?.hosts[target.selection.hostID], host.toolSnapshotGeneration == branch.source.generation,
              let request = RecentWorkspaceActivity.Request(workspace: target.selection.workspace, project: project),
              request == feed?.recentRequest else { return nil }
        let owners = host.work.organizations.filter { $0.organizationID == project.organizationID }
        guard owners.count == 1, let owner = owners.first else { return nil }
        return .init(branch: branch, request: request, organizationCreated: owner.createdMs)
    }

    func recentTarget() -> FeedRecentActivity.Target? {
        let target = currentTarget()
        return recentSource(target, branch: target.flatMap { commitSource($0) })
    }

    func openCommitChanges(for target: FeedCommits.Target) {
        guard canCheckCommits, commitTarget() == target else { return }
        owner?.review?.openDrawer(.changes)
    }

    private func refreshReview() {
        let target = currentTarget()
        if let headerTarget, target != headerTarget { endHeaderLink() }
        let branch = target.flatMap { commitSource($0) }
        commits.follow(self, target: branch)
        recent.follow(self, target: recentSource(target, branch: branch))
        let next = target.flatMap { app?.review.feedReview(for: $0.selection, visit: reviewVisit) }
        guard review != next else { return }
        if next == nil { reviewVisit = UUID() }
        review = next
    }

    private func currentReview(_ displayed: FeedReview) -> ReviewController? {
        guard let owner, !owner.palette.isOpen, let app, review == displayed, let target = currentTarget(),
              app.review.feedReview(for: target.selection, visit: reviewVisit) == displayed else { return nil }
        return app.review
    }

    func currentChecks(for displayed: FeedReview) -> [FeedReview.Check]? {
        guard displayed.hasCheckDetails, let source = currentReview(displayed), let git = source.git else { return nil }
        return FeedReview.checkRows(git, now: source.now())
    }

    func openReview(_ drawer: DrawerKind, for displayed: FeedReview) {
        guard let source = currentReview(displayed) else { return }
        switch drawer {
        case .changes where displayed.changes != nil, .checks where displayed.checks != nil:
            source.openDrawer(drawer)
        default: break
        }
    }

    private struct MenuTarget: Equatable {
        let host: LiveMachineTarget
        let epoch: UInt32
        let selection: WorkSelection
        let destination: DockGroup
        let existing: ObjectIdentifier?
        let home: Bool
    }

    /// A menu can outlive its group, the active workspace, or the host that supplied it.
    private func menuTarget(in group: DockGroupView) -> MenuTarget? {
        guard let owner, owner.root.feed === self,
              let app, (app.host as? DockAppHost)?.controller === owner,
              owner.work === app.work, owner.chat === app.chat, owner.review === app.review,
              let window = owner.window, window.windowController === owner, window.contentView === owner.root,
              group.window === window, group.dock === owner.dock, group.superview === owner.dock,
              owner.dock.groupView(group.group.id) === group, owner.dock.model.group(group.group.id) == group.group,
              !group.isHiddenOrHasHiddenAncestor, owner.dock.draggedPanel == nil, owner.dock.renaming == nil,
              !owner.root.hasSheet, window.attachedSheet == nil, !app.anySheetOpen(), NSApp.modalWindow == nil,
              owner.root.chiefHost == nil, app.work.chiefWorkspace == nil,
              !owner.root.isHome || HomeStage.sidebarGroup(in: owner.dock) == group.group.id,
              let selected = app.work.selected, selected.hostID == app.work.currentHostID,
              app.work.isConnected(selected.hostID), app.review.isReady(selected.hostID), app.chat.isReady(selected.hostID),
              selected.workspace.state == .ready, BastionID.isValid(selected.workspace.workspaceID),
              let project = selected.project, !project.chief, BastionID.isValid(project.projectID),
              project.projectID == selected.workspace.projectID, app.chat.selection() == selected,
              let machine = LiveMachineTarget.resolve(selected.hostID, in: app),
              let host = app.hosts[selected.hostID], let epoch = host.state.epoch,
              !machine.welcome.isEmpty, !machine.welcome.contains(where: \.isWhitespace),
              host.connection === app.review.connection(selected.hostID),
              !host.work.isChiefWorkspace(selected.workspace.workspaceID),
              host.work.workspaces.filter({ $0.workspaceID == selected.workspace.workspaceID }) == [selected.workspace],
              host.work.projects.filter({ $0.projectID == project.projectID }) == [project] else { return nil }

        let key = ReviewController.Key(hostID: selected.hostID, workspaceID: selected.workspace.workspaceID)
        guard app.review.key == key, app.review.movedReason(key) == nil,
              owner.dock.panel(Self.id)?.view === installedView else { return nil }
        let location = owner.dock.model.group(holding: Self.id)
        if let location {
            guard let installedView, installedView.window == nil || installedView.window === window,
                  installedView.superview == nil || installedView.superview === owner.dock.groupView(location.id) else { return nil }
        } else if installedView?.superview != nil || installedView?.window != nil { return nil }
        return MenuTarget(host: machine, epoch: epoch, selection: selected, destination: group.group,
                          existing: location == nil ? nil : installedView.map(ObjectIdentifier.init), home: owner.root.isHome)
    }

    func menuAction(in group: DockGroupView) -> (@MainActor () -> Void)? {
        menuAction(in: group, highlightHeader: false)
    }

    private func dayHeading(_ day: FeedDayLink) -> FeedDayLink.Heading? {
        guard let next = snapshot(preview: true) else { return nil }
        let filter = next.key == feed?.key && next.createdMs == feed?.createdMs ? activity : .all
        let shown = figures.includingRecords(in: next).including(commits.current?.report).withRecent(recent.current?.report)
        return day.heading(in: shown, layout: layout, filter: filter)
    }

    func menuAction(in group: DockGroupView, highlightHeader: Bool, day: FeedDayLink? = nil) -> (@MainActor () -> Void)? {
        guard let window = group.window, let target = menuTarget(in: group) else { return nil }
        let preview = visit
        let heading = day.flatMap { dayHeading($0) }
        guard day == nil || heading != nil else { return nil }
        return { [weak self, weak group, weak window, dayVisit, turnVisit] in
            guard let self, let group, let window, group.window === window, self.menuTarget(in: group) == target,
                  !highlightHeader || self.visit == preview,
                  let owner = self.owner, !owner.palette.isOpen, !owner.chief.isOn else { return }
            if let heading {
                guard self.dayVisit == dayVisit, self.turnVisit == turnVisit,
                      self.dayHeading(heading.day) == heading else { return }
            }
            self.open(in: target.destination.id)
            // Opening can select a different group when the tab already exists.
            guard highlightHeader || heading != nil, let shown = self.currentTarget(), shown.host == target.host,
                  shown.epoch == target.epoch, shown.selection == target.selection else { return }
            if let heading, self.dayHeading(heading.day) != heading { return }
            self.lightHeader(in: shown, day: heading)
        }
    }

    private func lightHeader(in target: MenuTarget, day: FeedDayLink.Heading?) {
        let ring = ShowLinkRing(moves: Motion.moves)
        headerTarget = target
        linkedDay = day
        linkRing = ring
        Task { [weak self] in
            do { try await Task.sleep(until: ring.start + ring.duration, clock: .continuous) }
            catch { return }
            guard self?.linkRing?.start == ring.start else { return }
            self?.endHeaderLink()
        }
    }

    private func endHeaderLink() {
        guard linkRing != nil else { return }
        headerTarget = nil
        linkedDay = nil
        linkRing = nil
    }

    fileprivate func dayIsCurrent(_ heading: FeedDayLink.Heading, start: ContinuousClock.Instant) -> Bool {
        guard linkedDay == heading, dayRing?.start == start, let headerTarget else { return false }
        return currentTarget() == headerTarget && dayHeading(heading.day) == heading
    }

    fileprivate func retireDay(_ start: ContinuousClock.Instant) {
        if dayRing?.start == start { endHeaderLink() }
    }

    func open() {
        open(in: nil)
    }

    private func open(in requested: String?) {
        guard let owner, !owner.root.hasSheet else { return }
        endHeaderLink()
        owner.home.leave()
        owner.chief.leave()
        let dock = owner.dock
        let wasActive = active
        if let group = dock.model.group(holding: Self.id) {
            guard let installedView, dock.panel(Self.id)?.view === installedView else { return }
            dock.setGroup(holding: Self.id, visible: true)
            dock.change {
                if let maximized = $0.maximized, maximized != group.id { $0.restore() }
                $0.activate(Self.id)
            }
        } else {
            if let requested, let maximized = dock.model.maximized, maximized != requested {
                dock.change { $0.restore() }
            }
            register()
            guard let installedView, dock.panel(Self.id)?.view === installedView else { return }
            let tools = dock.model.group(holding: SearchController.panelID)?.id
            let chats = dock.model.groups.first { $0.tabs.contains { $0.hasPrefix("chat:") } }?.id
            let target = requested ?? dock.model.maximized ?? tools ?? chats
            dock.change { $0.add(Self.id, to: target) }
        }
        // A tab brought forward during placement already took a fresh snapshot.
        if wasActive || !active { follow() }
    }

    func chatAction() -> (DashboardAgent) -> Void {
        guard app != nil else { return show }
        return figures.chatAction { [weak self, turnVisit, dayVisit] in
            self?.turnVisit == turnVisit && self?.dayVisit == dayVisit && self?.currentTarget() != nil
        }
    }

    // Standalone fixtures have no paired host or window visibility.
    func show(_ agent: DashboardAgent) {
        guard app == nil else { return }
        follow()
        guard active, feed?.contains(agent) == true else { return }
        DashboardController.openChat(agent, in: owner)
    }

    func needsYou(_ event: WorkspaceFeed.Event, in key: ReviewController.Key) {
        follow()
        guard active, feed?.key == key, feed?.waiting.contains(event) == true else { return }
        if event.filter == .checks {
            owner?.showNeedsYou(nil)
            return
        }
        guard let owner, owner.root.feed === self, let agent = event.agent, event.request != nil,
              let window = owner.window, window.attachedSheet == nil, !owner.root.hasSheet, !owner.palette.isOpen,
              !owner.root.isHome, owner.root.chiefHost == nil,
              owner.dock.model.group(holding: Self.id)?.active == Self.id,
              let view = owner.dock.panel(Self.id)?.view, view.window === window, !view.isHiddenOrHasHiddenAncestor else { return }
        DashboardController.openChat(agent, in: owner)
    }
}

private struct WorkspaceFeedView: View {
    @ObservedObject var panel: WorkspaceFeedPanel
    @ObservedObject var figures: FeedFigures
    @ObservedObject var commits: FeedCommits
    @ObservedObject var recent: FeedRecentActivity

    var body: some View {
        Group {
            if let feed = panel.feed {
                let review = panel.review.map { shown in
                    FeedReviewLinks(review: shown, currentChecks: { panel.currentChecks(for: shown) }) {
                        panel.openReview($0, for: shown)
                    }
                }
                let branch = commits.current
                let activity = recent.current
                WorkspaceTimeline(feed: figures.includingRecords(in: feed).including(branch?.report).withRecent(activity?.report),
                                  show: panel.chatAction(), openTest: { panel.needsYou($0, in: feed.key) },
                                  live: panel.visible, selection: $panel.layout, figures: figures.display, review: review,
                                  commits: branch, recent: activity, panel: panel)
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
    let openPending: (WorkspaceFeed.Event) -> Void
    let live: Bool
    @State private var localFilter: WorkspaceFeed.Filter
    private var filter: WorkspaceFeed.Filter { panel?.activity ?? localFilter }
    @State private var filterVisit = UUID()
    @State private var localLayout: WorkspaceFeed.Layout
    private let panel: WorkspaceFeedPanel?
    private let headerRing: ShowLinkRing?
    private let selection: Binding<WorkspaceFeed.Layout>?
    private let figures: FeedFigures.Display?
    private let commits: FeedCommits.Display?
    private let recent: FeedRecentActivity.Display?
    private let review: FeedReviewLinks?
    private var layout: WorkspaceFeed.Layout { selection?.wrappedValue ?? localLayout }

    init(feed: WorkspaceFeed, show: @escaping (DashboardAgent) -> Void, openTest: @escaping (WorkspaceFeed.Event) -> Void,
         live: Bool, layout: WorkspaceFeed.Layout = .timeline, filter: WorkspaceFeed.Filter = .all,
         selection: Binding<WorkspaceFeed.Layout>? = nil, figures: FeedFigures.Display? = nil, review: FeedReviewLinks? = nil,
         commits: FeedCommits.Display? = nil, recent: FeedRecentActivity.Display? = nil, panel: WorkspaceFeedPanel? = nil) {
        self.panel = panel
        headerRing = panel?.headerRing
        self.feed = feed
        self.show = show
        self.openPending = openTest
        self.live = live
        self.selection = selection
        self.figures = figures
        self.commits = commits
        self.recent = recent
        self.review = review
        _localLayout = State(initialValue: layout)
        _localFilter = State(initialValue: filter)
    }

    init(feed: WorkspaceFeed, show: @escaping (DashboardAgent) -> Void, needsYou: @escaping () -> Void) {
        self.init(feed: feed, show: show, openTest: { _ in needsYou() }, live: false)
    }

    private var look: DashboardLook { DashboardLook(Theme.style) }

    var body: some View {
        ScrollViewReader { reader in
            if live {
                TimelineView(.everyMinute) { tick in timeline(now: tick.date, reader: reader) }
            } else {
                timeline(now: .now, reader: reader)
            }
        }
        .font(look.ui(13))
        .foregroundStyle(look.strong)
        .background(Color(Theme.style.sheet))
    }

    private func timeline(now: Date, reader: ScrollViewProxy) -> some View {
        var waits = feed.waiting.filter(filter.includes)
        let pinned = layout == .log ? waits.firstIndex { $0.request != nil } : nil
        let first = pinned.map { waits.remove(at: $0) }
        let link = panel?.linkedDay
        let ring = panel?.dayRing
        let valid = link.map { $0.day.heading(in: feed, layout: layout, filter: filter, now: now) == $0 } ?? false
        return VStack(spacing: 0) {
            if let first {
                FeedWaitRow(event: first, look: look, now: now, show: show, openPending: openPending, layout: .log)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            ScrollView {
                content(now: now, reader: reader, waits: waits, heading: valid ? link : nil)
            }
        }
        .onChange(of: headerRing?.start, initial: true) { _, visit in
            guard let visit, panel?.headerRing?.start == visit else { return }
            reader.scrollTo("feed.top", anchor: .top)
        }
        .onChange(of: valid ? ring?.start : nil, initial: true) { _, visit in
            guard let visit, let link, panel?.dayIsCurrent(link, start: visit) == true else { return }
            reader.scrollTo(FeedDayLink.Anchor(date: link.date), anchor: .center)
        }
        .onChange(of: valid ? nil : ring?.start, initial: true) { _, expired in
            if let expired { panel?.retireDay(expired) }
        }
    }

    private func content(now: Date, reader: ScrollViewProxy, waits: [WorkspaceFeed.Event], heading: FeedDayLink.Heading?) -> some View {
        let calendar = Calendar.current
        let daily = figures?.daily(in: feed, layout: layout, filter: filter)
        let inspection = turnSource(calendar: calendar, now: now)
        let code = filter == .all || filter == .code ? commits : nil
        return LazyVStack(alignment: .leading, spacing: 12, pinnedViews: layout == .log ? .sectionHeaders : []) {
            header(now: now)
                .background {
                    if let headerRing {
                        headerRing.background(accent: look.tokens.accent, around: true)
                    }
                }
            ViewThatFits(in: .horizontal) {
                filters.pickerStyle(.segmented).fixedSize()
                filters.pickerStyle(.menu)
            }
            if layout == .lanes, feed.count(.all) > 0 {
                FeedLanes(days: feed.laneDays(calendar: calendar), filter: activityFilter, look: look, now: now, reader: reader,
                          show: show, openPending: openPending, calendar: calendar, report: daily?.report, commits: code,
                          inspection: inspection, revision: figures?.revision)
            } else if feed.count(filter) == 0 {
                Text("No matching activity").foregroundStyle(look.soft).padding(.vertical, 16)
            } else if layout == .byChat {
                ForEach(feed.groups(filter)) { group in
                    FeedOutline(group: group, look: look, now: now, show: show, openPending: openPending,
                                commits: group.id == nil ? code : nil, inspection: inspection)
                }
            } else {
                if !waits.isEmpty {
                    FeedWaits(events: waits, look: look, now: now, show: show, openPending: openPending, layout: layout)
                }
                ForEach(feed.readingDays(filter, layout: layout, calendar: calendar)) { day in
                    Section {
                        FeedDay(day: day, layout: layout, look: look, show: show, calendar: calendar, usage: daily,
                                commits: code, inspection: inspection)
                    } header: {
                        FeedDayHeading(day: day, now: now, calendar: calendar, look: look)
                            .background {
                                if let heading, heading.date == day.id, let ring = panel?.dayRing {
                                    ring.background(accent: look.tokens.accent, around: true)
                                }
                            }
                            .background(Color(Theme.style.sheet))
                            .id(FeedDayLink.Anchor(date: day.id))
                    }
                }
            }
            Text(figures?.report == nil
                 ? "Shows chat starts and the latest reported activity for each chat, workspace and test."
                 : "Recorded turns are shown at their end time for chats still in this workspace. Totals include all reported turns."
                    + (recent?.report == nil ? " Other activity shows the latest update." : ""))
                .foregroundStyle(look.soft).font(look.ui(11))
                .fixedSize(horizontal: false, vertical: true)
        }
        // A lazy stack can retain the old rows and controls while a
        // different presentation revalidates the report for the same days.
        .id(layout)
        .padding(16)
        .id("feed.top")
    }

    private func turnSource(calendar: Calendar, now: Date) -> FeedTurnInspection.Source? {
        guard live, let panel, let figures, figures.report != nil,
              layout == .log || layout == .cards || layout == .byChat || layout == .lanes,
              filter == .all || filter == .agents
        else { return nil }
        let id = FeedTurnInspection.Source.ID(report: figures.revision, feed: panel.turnVisit, filter: filterVisit,
                                              day: calendar.startOfDay(for: now), zone: calendar.timeZone)
        return .init(id: id, figures: panel.figures, display: figures, current: { [weak panel, filter = $filterVisit] in
            panel?.figures.display?.revision == id.report && panel?.turnVisit == id.feed && filter.wrappedValue == id.filter &&
                Calendar.current.timeZone == id.zone && Calendar.current.isDateInToday(id.day)
        })
    }

    private var activityFilter: Binding<WorkspaceFeed.Filter> {
        Binding(get: { filter }, set: {
            guard filter != $0 else { return }
            filterVisit = UUID()
            if let panel { panel.selectActivity($0, in: feed.key) } else { localFilter = $0 }
        })
    }

    private var filters: some View {
        Picker("Activity", selection: activityFilter) {
            ForEach(WorkspaceFeed.Filter.allCases, id: \.self) { kind in
                Text("\(kind.rawValue)  \(feed.count(kind))").tag(kind)
            }
        }
        .controlSize(.small).labelsHidden()
        .accessibilityLabel("Activity filter")
        .accessibilityIdentifier("feed.filter")
    }

    private func header(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(feed.context)
                    .font(look.ui(12)).foregroundStyle(look.soft)
                    .lineLimit(2).truncationMode(.middle).help(feed.context)
                Spacer(minLength: 0)
                Picker("Feed view", selection: selection ?? $localLayout) {
                    ForEach(WorkspaceFeed.Layout.allCases, id: \.self) { view in
                        Text(view.rawValue).tag(view)
                    }
                }
                .pickerStyle(.menu).controlSize(.small).labelsHidden().fixedSize()
                .accessibilityLabel("Feed view")
                .accessibilityIdentifier("feed.view")
            }
            Text(feed.name).font(look.ui(20, .semibold)).lineLimit(2).help(feed.name)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(feed.ageLine(now: now)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("\(now.formatted(date: .omitted, time: .shortened)) local")
                    .monospacedDigit().fixedSize()
            }
            .font(look.ui(11)).foregroundStyle(look.soft)
            if let progress = feed.progress, !feed.stage.isEmpty {
                let stage = NeedsYouStageWords.name(progress.stage)
                let left = NeedsYouStageWords.left(progress)
                let waits = NeedsYouStageWords.waits(progress, nowMs: WorkspaceStages.ms(now))
                let tone = progress.stage == .readyToMerge ? look.green : look.accent
                let badge = HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Circle().fill(tone).frame(width: 6, height: 6)
                        Text(stage).font(look.ui(12, .medium))
                    }
                    .foregroundStyle(tone)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(tone.opacity(0.45)))
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("feed.stage")
                    if left > 0 { Text("\(left) left") }
                }
                let waiting = Text(waits).font(look.ui(12, .medium))
                    .foregroundStyle(progress.waitsOn == .you || NeedsYouStageWords.isLate(progress, nowMs: WorkspaceStages.ms(now)) ? look.amber : look.body)
                    .accessibilityIdentifier("feed.waits")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        badge
                        if !waits.isEmpty { waiting }
                    }.fixedSize()
                    VStack(alignment: .leading, spacing: 5) {
                        badge
                        if !waits.isEmpty { waiting }
                    }
                }
                .font(look.ui(12)).foregroundStyle(look.soft)
                if let next = Self.guidance(progress.next, look: look) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Next").font(look.ui(12, .semibold)).foregroundStyle(look.soft)
                        Text(next).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("feed.next")
                }
            }
            if layout == .report || layout == .lanes {
                let totals = WorkspaceFeed.summary(feed.history + feed.waiting)
                let changes = feed.lineChanges
                let facts = [totals, "\(feed.waiting.count) open", changes]
                Text(facts.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(look.ui(12, .medium)).monospacedDigit().foregroundStyle(look.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("feed.summary")
            }
            if let review { review }
            if figures != nil || commits != nil {
                FeedHeaderFigures(feed: feed, layout: layout, look: look, usage: figures?.report,
                                  history: commits?.report, now: now)
            }
            if let figures { FeedFigureHeader(figures: figures, look: look) }
            if let commits { FeedCommitHeader(display: commits, look: look) }
            if let recent { FeedActivityHeader(display: recent, look: look) }
        }
    }

    /// Ask the chat parser which spans are code, but never import Markdown links
    /// or discard the literal text around a command supplied by a host.
    static func guidance(_ raw: String, look: DashboardLook) -> AttributedString? {
        let text = raw.hasPrefix("next: ") ? String(raw.dropFirst("next: ".count)) : raw
        guard !text.allSatisfy(\.isWhitespace) else { return nil }
        guard text.contains("`"), case .paragraph(let runs)? = ChatMarkdown.blocks(text).first else {
            return AttributedString(text)
        }
        var rest = text[...]
        var result = AttributedString()
        for run in runs where run.style.contains(.code) {
            guard let span = rest.range(of: "`\(run.text)`", options: .literal) else { continue }
            result += AttributedString(rest[..<span.lowerBound])
            var code = AttributedString(run.text)
            code.font = look.mono(12)
            code.backgroundColor = look.control
            result += code
            rest = rest[span.upperBound...]
        }
        result += AttributedString(rest)
        return result
    }
}
