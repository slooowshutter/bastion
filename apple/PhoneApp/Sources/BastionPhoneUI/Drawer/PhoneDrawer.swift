import BastionKit
import ImageIO
import SwiftUI

// The drawer of the Drawer design (1 Dec 2026, `testing-ui/app/phone/variants/d1-claude.tsx`): the app's places
// (Dashboard, Chief, Needs you, Talk, Ideas, X Bookmarks, New workspace) and every workspace, on the left, under the screen that
// slides aside.
// It replaces the tab bar of card A1001.

private typealias C = PhoneTheme.Color
private typealias D = PhoneTheme.Drawer
private typealias B = PhoneTheme.ProjectBadge

extension PhoneTheme {
    /// The drawer and the shell that slides the screen aside (d1-claude.tsx `Drawer`, `DRAWER`).
    enum Drawer {
        /// The width of the drawer, and how far the screen slides.
        static let width: CGFloat = 322
        /// The drawer starts this far left of its place and slides in with the screen.
        static let lag: CGFloat = 60
        /// The corner of the screen while it stands aside, at the end of the slide.
        static let screenRadius: CGFloat = 28
        /// The scrim over the screen at the end of the slide, in light and in dark.
        static let dimLight: Double = 0.32
        static let dimDark: Double = 0.5
        /// A drag shorter than this moves nothing: a tap stays a tap.
        static let dragStart: CGFloat = 12
        /// How much of the speed of a flick counts when the drag ends.
        static let flick: CGFloat = 0.15
        static let side: CGFloat = 16
        static let searchHeight: CGFloat = 40
        static let searchRadius: CGFloat = 12
        static let searchSize: CGFloat = 16
        static let searchIcon: CGFloat = 16
        static let placeHeight: CGFloat = 44
        static let placeIcon: CGFloat = 18
        static let placeSize: CGFloat = 16
        static let placeGap: CGFloat = 12
        static let rowRadius: CGFloat = 12
        static let rowInset: CGFloat = 8
        static let badgeHeight: CGFloat = 20
        static let badgeSize: CGFloat = 12
        static let noteSize: CGFloat = 12.5
        static let sectionSize: CGFloat = 13
        static let sectionTop: CGFloat = 16
        static let sectionBottom: CGFloat = 4
        static let sectionSide: CGFloat = 20
        static let workspaceVertical: CGFloat = 9
        static let nameSize: CGFloat = 15.5
        static let detailSize: CGFloat = 13
        static let ageSize: CGFloat = 12.5
        static let project: CGFloat = 30
        static let chevronWidth: CGFloat = 30
        static let chevron: CGFloat = 13
        static let chatsIndent: CGFloat = 26
        static let chatHeight: CGFloat = 38
        static let chatSize: CGFloat = 15
        static let chatDot: CGFloat = 7
        static let footTop: CGFloat = 8
        static let avatar: CGFloat = 34
        static let avatarSize: CGFloat = 14
        static let accountSize: CGFloat = 15
        static let planSize: CGFloat = 12.5
        static let ring: CGFloat = 30
        static let ringLine: CGFloat = 3
        static let ringSize: CGFloat = 9
        static let machinesIcon: CGFloat = 19
        static let machineDot: CGFloat = 5
    }
}

// MARK: Values

/// One chat of a workspace, under its row once the row is open.
struct PhoneDrawerChat: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var state: PhoneAgentState
    var age: String
    var agent: String = ""
    var parentID: String = ""
    var activeMs: UInt64 = 0
    var unread: PhoneWorkspaceRead?
    var createdMs: UInt64 = 0
    var agentID = ""
    var replySequence: UInt64 = 0
    var outcome: BNChatTurnOutcome?
    var failureSetAside: Bool?
}

/// One workspace of the drawer, with its project and its chats.
struct PhoneDrawerRow: Identifiable, Equatable, Sendable {
    var recordID: String
    var workspace: PhoneWorkspace
    /// Empty when the host has not said which project holds it.
    var projectID: String
    var stage: BNWorkspaceStage?
    var chats: [PhoneDrawerChat]
    var archive: PhoneArchiveTarget?
    var groupID = ""
    var menu: PhoneWorkspaceMenu?
    /// Card A3204 (CONTRACTS-32.md section 8): the face of its project (`ProjectFace.of`). nil: the host has not said
    /// which project holds it.
    var face: ProjectFace? = nil
    var fromSyncedHost = false
    var review: PhoneDrawerReview?
    var hasNextStep = false

    var id: String { PhoneStageChip.key(recordID: recordID, workspaceID: workspace.id) }

    /// The group of the drawer, as the Sidebar of the Mac groups by stage (`SidebarGroup.of`): no stage yet, Idea,
    /// Building and Ready for PR are In progress; In review and Ready to merge are In review; Merged and Closed are
    /// Done.
    var group: PhoneGroup {
        switch stage {
        case .inReview?, .readyToMerge?: .inReview
        case .merged?, .closed?: .done
        default: .inProgress
        }
    }
}

/// Where the screen under the drawer is.
enum PhoneDrawerPlace: Equatable, Sendable {
    case dashboard
    /// Card A3000 (CONTRACTS-30.md 11.1): Chief's threads, under the Dashboard.
    case chief
    case needsYou
    case ideas
    /// The Ideas place showing the posts of X alone.
    case bookmarks
    /// A chat of a workspace, by its record and its ID, and the chat on screen.
    case workspace(recordID: String, workspaceID: String, chatID: String?)
}

struct PhoneDrawerValues: Equatable, Sendable {
    var rows: [PhoneDrawerRow] = []
    var place: PhoneDrawerPlace = .dashboard
    /// The items of Needs you that stop an agent.
    var needsYou = 0
    var needsDetail: String?
    var shippingNote: String?
    var failedChats = 0
    var failureNote: String? { failedChats > 0 ? "\(failedChats) failed" : nil }
    /// Card A3011: a thread of Chief works on a Mac: the mark of its row twinkles.
    var chiefWorking = false
    /// Ideas this phone keeps until a Mac takes them.
    var ideasNotSent = 0
    /// A talk runs: the Talk row says so.
    var talking = false
    /// The posts of X not read yet.
    var bookmarksUnread = 0
    /// The pinned rows, by `PhoneDrawerRow.id`.
    var pinned: Set<String> = []
    var pinTargets: [String: PhoneDrawerPin] = [:]
    var accountName = ""
    var accountDetail = ""
    /// The 5-hour window used, 0 to 1, when the phone knows it.
    var usage: Double?
    var machines: [PhoneMachineRow] = []
    var archivedCount: Int?
    var groupHosts: [PhoneDrawerGroups] = []
    var ideasHostVersion = 0
    var shippingTargets: [PhoneGitKey: NeedsYouShipping] = [:]
}

struct PhoneDrawerActions {
    var openDashboard: @MainActor () -> Void = {}
    var openChief: @MainActor () -> Void = {}
    var openNeedsYou: @MainActor () -> Void = {}
    var openIdeas: @MainActor () -> Void = {}
    /// Talk: a talk with the voice agent starts, on the Ideas place that shows it.
    var talk: @MainActor () -> Void = {}
    /// The Ideas place with the posts of X alone.
    var openBookmarks: @MainActor () -> Void = {}
    var newWorkspace: @MainActor () -> Void = {}
    /// A row: its newest chat, or the chat given.
    var openWorkspace: @MainActor (PhoneDrawerRow, String?) -> Void = { _, _ in }
    var workspaceAction: @MainActor (PhoneWorkspaceMenu.Action, PhoneDrawerRow, PhoneDrawerGroups) -> Void = { _, _, _ in }
    var openSettings: @MainActor () -> Void = {}
    var openMachines: @MainActor () -> Void = {}
    var openArchived: @MainActor () -> Void = {}
    var moveGroup: (@MainActor (PhoneDrawerGroupMove) async throws -> Void)?
    var searchIdeas: @MainActor (String) -> PhoneDrawerSearch = { _ in PhoneDrawerSearch() }
    var openResult: @MainActor (PhoneDrawerResult) -> Void = { _ in }
    var canOpenPlaces: @MainActor () -> Bool = { false }
    var searchIdea: PhoneDrawerSearchIdea?
    var searchActions: PhoneDrawerActionSearch?
    var replies: (@MainActor ([PhoneDrawerRow]) -> [String: PhoneDrawerReply])?
}

// MARK: The drawer

struct PhoneDrawer: View {
    var values: PhoneDrawerValues
    var actions: PhoneDrawerActions
    var usage: PhoneDrawerUsage?
    var cancelCommand: (@MainActor () -> Void)?
    var rail: PhoneRail?
    var project: PhoneRailProject?
    var archive: (@MainActor (Binding<String>) -> PhoneDrawerArchive)?

    @State private var query = ""
    @State private var selection: PhoneDrawerSelection?
    @State private var reviewVisit = UUID()
    @State private var keepIdeaSearch = false
    @FocusState private var searching: Bool
    /// The rows whose chats show, by `PhoneDrawerRow.id`. The row of the chat on screen opens by itself.
    @State private var open: Set<String> = []
    @State private var closed: Set<String> = []
    @State private var grouping = PhoneDrawerGrouping.status
    @State private var mergedExpanded = false
    @State private var expandedDone = Set<String>()
    @State private var searchMergedExpanded = true
    @State private var expandedSearch: Set<PhoneDrawerSearchGroup> = []
    @State private var mover = PhoneDrawerGroupMover()
    @State private var swiped: PhoneDrawerSwipeTarget?
    @State private var reply: PhoneDrawerReply.Visit?
    @Environment(\.scenePhase) private var phase
    @Environment(\.phoneDrawerVisible) private var visible
    @Environment(\.phoneRailCovered) private var railCovered
    @Environment(\.dynamicTypeSize) private var textSize

    private var panelIdentifier: String {
        if visible, rail?.home != nil { return "rail.home.panel" }
        if visible, rail?.attention != nil { return "rail.needs.panel" }
        if visible, rail?.ideas != nil { return "rail.ideas.panel" }
        return cancelCommand == nil ? "drawer" : "commands"
    }

    private var matches: PhoneDrawerSearchResults {
        guard project != nil else {
            return PhoneDrawerSearchResults(query: query, values: values, actions: actions, grouping: grouping)
        }
        var matches = PhoneDrawerSearchResults(query: query, values: values, actions: PhoneDrawerActions(), grouping: .stages)
        matches.places = []
        return matches
    }

    var body: some View {
        let results = matches
        let current = results.first(mergedExpanded: searchMergedExpanded)
        let previews = replySources(for: values.rows)
        let valid = reply.map { previews[$0.target.row]?.targets[$0.target.chat.chatID] == $0.target } ?? true
        panel(results, current: current, previews: previews)
            .onDisappear { reply = nil; reviewVisit = UUID() }
            .onChange(of: values.place) { reviewVisit = UUID() }
            .onChange(of: reviewVisible) { reviewVisit = UUID() }
            .onChange(of: selection?.mark) { reviewVisit = UUID() }
            .onChange(of: valid) { _, valid in if !valid { reply = nil } }
            .task(id: reply?.id) { await checkReply() }
    }

    private func controls(_ results: PhoneDrawerSearchResults, current: PhoneDrawerSelection?,
                          previews: [String: PhoneDrawerReply]) -> some View {
        let mark = visible && selection?.matches(current) == true && actions.canOpenPlaces() ? current?.mark : nil
        return VStack(spacing: 0) {
            if let project, let rail {
                HStack(spacing: D.rowInset) {
                    Button { rail.pick(.all) } label: {
                        Label("All workspaces", systemImage: "chevron.left")
                            .phoneFont(D.nameSize, .medium)
                            .foregroundStyle(C.accent)
                            .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("rail.all")
                    railButton(rail)
                }
                .buttonStyle(PhonePlainStyle())
                .padding(.horizontal, D.side)
                Text(verbatim: "\(project.id.name) · \(project.source.machine)")
                    .phoneFont(D.nameSize, .semibold)
                    .foregroundStyle(C.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, D.side)
                    .padding(.bottom, D.rowInset)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("rail.title")
                if let repository = project.id.repository {
                    Text(verbatim: repository)
                        .phoneFont(D.detailSize)
                        .foregroundStyle(C.soft)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, D.side)
                        .padding(.bottom, D.rowInset)
                        .accessibilityIdentifier("rail.repository")
                }
            }
            HStack(spacing: D.rowInset) {
                search(current: current, term: results.term)
                if let rail, project == nil, results.term.isEmpty {
                    railButton(rail)
                }
                if let cancelCommand {
                    Button("Cancel", action: cancelCommand)
                        .buttonStyle(PhonePlainStyle())
                        .phoneFont(D.searchSize, .medium)
                        .foregroundStyle(C.accent)
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .fixedSize(horizontal: true, vertical: false)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("commands.cancel")
                }
            }
            .padding(.horizontal, D.side)
            .padding(.top, cancelCommand == nil ? 0 : D.rowInset)
            .padding(.bottom, D.rowInset)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if cancelCommand != nil && results.term.isEmpty {
                        commandSuggestions
                    } else {
                        if visible, results.term.isEmpty, let project, let rail, let model = actions.searchActions?.model,
                           let target = rail.panelTarget(project, in: model) {
                            newWorkspace(in: project, rail: rail, target: target, model: model)
                        }
                        if results.term.isEmpty && project == nil { places }
                        if project == nil, !values.groupHosts.isEmpty {
                            PhoneDrawerGroupingPicker(grouping: $grouping, hasGroups: values.hasGroups)
                        }
                        searchResults(results, mark: mark, previews: previews)
                            .environment(\.phoneDrawerTerms, results.terms)
                    }
                    if visible, let project, results.term.isEmpty {
                        if values.rows.isEmpty {
                            Text(verbatim: "No active workspaces in \(project.id.name).")
                                .phoneFont(D.detailSize)
                                .foregroundStyle(C.soft)
                                .padding(D.side)
                                .accessibilityIdentifier("rail.project.empty")
                        }
                        if let archive = rail?.archive {
                            archive.id(project.id).simultaneousGesture(TapGesture().onEnded { reply = nil })
                        }
                    } else if visible, cancelCommand == nil, project == nil, results.term.isEmpty, let archive {
                        archive($query).simultaneousGesture(TapGesture().onEnded { reply = nil })
                    } else if cancelCommand == nil, project == nil, let count = values.archivedCount {
                        place("Archived", symbol: "archivebox", on: false, id: "archived", note: String(count), action: actions.openArchived)
                            .padding(.horizontal, D.rowInset)
                            .padding(.top, D.sectionTop)
                    }
                }
                .padding(.bottom, D.sectionTop)
            }
            // Return opens the first safe match. A previous search may have
            // been scrolled down to its overflow button.
            .id(results.term)
            .scrollIndicators(.hidden)
            if cancelCommand == nil && project == nil { foot }
        }
    }

    private func panel(_ results: PhoneDrawerSearchResults, current: PhoneDrawerSelection?,
                       previews: [String: PhoneDrawerReply]) -> some View {
        // Keep grouping and search state alive while the rail covers the drawer.
        VStack(spacing: 0) {
            if visible, let home = rail?.home {
                home.transition(.identity)
            } else if visible, let attention = rail?.attention {
                attention.transition(.identity)
            } else if visible, let ideas = rail?.ideas {
                ideas.transition(.identity)
            } else if !railCovered {
                PhoneDeferredView { controls(results, current: current, previews: previews) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.drawer.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(panelIdentifier)
        .onAppear { if cancelCommand != nil { searching = true } }
        .onChange(of: visible) {
            if !visible {
                swiped = nil
                expandedSearch.removeAll()
                expandedDone.removeAll()
                if keepIdeaSearch {
                    selection = nil
                    searching = false
                    keepIdeaSearch = false
                } else { clearSearch() }
            }
        }
        .onChange(of: query) {
            reviewVisit = UUID()
            expandedSearch.removeAll()
            selection = results.first(mergedExpanded: true)
            keepIdeaSearch = false
            swiped = nil
            searchMergedExpanded = true
        }
        .onChange(of: project?.id) {
            clearSearch()
            swiped = nil
        }
        .onChange(of: grouping) {
            reply = nil
            selection = current
            swiped = nil
        }
        .onChange(of: values.hasGroups) {
            if !values.hasGroups && grouping == .groups { grouping = .status }
        }
        .onChange(of: mergedExpanded) { swiped = nil; reply = nil }
        .onChange(of: searchMergedExpanded) {
            selection = current
            swiped = nil
        }
        .onChange(of: values.ideasHostVersion) { clearSearch() }
        .onChange(of: values.groupHosts) { old, hosts in
            mover.follow(hosts)
            if !old.elementsEqual(hosts, by: {
                $0.recordID == $1.recordID && $0.hostID == $1.hostID && $0.epoch == $1.epoch && $0.connectionID == $1.connectionID
            }) { clearSearch() }
        }
        .alert("Couldn’t move workspace", isPresented: showingMoveFailure) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: mover.failure ?? "")
        }
    }

    private var showingMoveFailure: Binding<Bool> {
        Binding(get: { mover.failure != nil }, set: { if !$0 { mover.failure = nil } })
    }

    @ViewBuilder private func searchResults(_ matches: PhoneDrawerSearchResults, mark: PhoneDrawerSelection.Mark?,
                                            previews: [String: PhoneDrawerReply]) -> some View {
        let results = matches.displaying(expanded: expandedSearch, mergedExpanded: searchMergedExpanded)
        let term = results.term
        if !results.places.isEmpty {
            section("Places")
            ForEach(results.places) { place in
                PhoneDrawerSearchRow(place: place, marked: mark == .place(place.id)) {
                    guard visible else { return }
                    actions.openPlace(place.id, query: query, term: term, source: place, dismissSearch: clearSearch)
                }
                .disabled(!visible || !actions.canOpenPlaces())
            }
            showAll(.places, in: results)
        }
        if !results.chats.isEmpty {
            section("Chats")
            ForEach(results.chats) { result in
                PhoneDrawerSearchRow(chat: result, marked: mark == .chat(result.id)) {
                    guard visible, query.trimmingCharacters(in: .whitespacesAndNewlines) == term else { return }
                    result.open(actions: actions) {
                        searching = false
                        swiped = nil
                    }
                }
            }
            showAll(.chats, in: results)
        }
        let expanded = term.isEmpty ? $mergedExpanded : $searchMergedExpanded
        ForEach(results.stages) { stage in
            let total = matches.stages.first { $0.id == stage.id } ?? stage
            PhoneDrawerStageHeader(section: total, expanded: expanded)
            if stage.id != .stage(.merged) || expanded.wrappedValue {
                ForEach(stage.rows) { row($0, marked: mark == .workspace($0.id), replies: previews[$0.id]) }
            }
        }
        if !results.pinned.isEmpty {
            section("Pinned")
            ForEach(results.pinned) { row($0, marked: mark == .workspace($0.id), replies: previews[$0.id]) }
        }
        ForEach(results.groups) { group in
            let expanded = group.showsRows(expandedDone: expandedDone, searching: !term.isEmpty)
            switch group.id {
            case .group(let record, let id):
                section(group.title, look: PhoneDrawerGroupLook(recordID: record, groupID: id, in: values.groupHosts))
            case .done(let record) where term.isEmpty:
                doneHeading(group.title, record: record, expanded: expanded)
            case .done:
                section(group.title)
            }
            if expanded { ForEach(group.rows) { row($0, marked: mark == .workspace($0.id), replies: previews[$0.id]) } }
        }
        ForEach(results.statuses, id: \.group) { status in
            section(status.group.title)
            ForEach(status.rows) { row($0, marked: mark == .workspace($0.id), replies: previews[$0.id]) }
        }
        showAll(.workspaces, in: results)
        if !results.commands.isEmpty {
            section("Actions")
            commandRows(results.commands, term: term, mark: mark)
            showAll(.actions, in: results)
        }
        if !term.isEmpty { searchContent(results, mark: mark) }
    }

    @ViewBuilder private func showAll(_ group: PhoneDrawerSearchGroup, in results: PhoneDrawerSearchResults) -> some View {
        if results.overflow.contains(group) {
            Button {
                guard visible, query.trimmingCharacters(in: .whitespacesAndNewlines) == results.term else { return }
                expandedSearch.insert(group)
            } label: {
                Text("Show all \(group.label)")
                    .phoneFont(D.detailSize, .medium)
                    .foregroundStyle(C.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                    .padding(.horizontal, D.sectionSide)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityIdentifier("drawer.search.all.\(group.rawValue)")
        }
    }

    @ViewBuilder private var commandSuggestions: some View {
        let suggested = actions.searchActions?.suggestions(in: values) ?? []
        if !suggested.isEmpty {
            section("Suggested")
            commandRows(suggested, term: "", mark: nil)
        }
        let clocks = PhoneModel.HostClock.activityClocks(in: values.groupHosts) { actions.searchActions?.model.turnClock(on: $0) }
        let recent = PhoneCommandRecent.list(in: values, at: Date(), clocks: clocks)
        if !recent.isEmpty {
            section("Recent")
            ForEach(recent) { item in
                PhoneDrawerSearchRow(recent: item) {
                    guard visible, query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          actions.canOpenPlaces() else { return }
                    item.open(at: values.place, actions: actions, dismiss: clearSearch)
                }
                .disabled(!visible || !actions.canOpenPlaces())
            }
        }
        Label("Try “merge”, “talk”, “terminal” or a workspace’s name", systemImage: "sparkles")
            .phoneFont(D.detailSize)
            .foregroundStyle(C.soft)
            .padding(.horizontal, D.sectionSide)
            .padding(.vertical, D.workspaceVertical)
            .accessibilityIdentifier("commands.tip")
    }

    private func commandRows(
        _ commands: [PhoneDrawerSearchAction], term: String, mark: PhoneDrawerSelection.Mark?
    ) -> some View {
        ForEach(commands) { result in
            PhoneDrawerSearchRow(action: result, marked: mark == .command(result.id)) {
                guard visible else { return }
                actions.searchActions?.open(
                    result, query: query, term: term, actions: actions, suggestedAt: term.isEmpty ? values.place : nil,
                    dismissSearch: clearSearch)
            }
            .disabled(!visible || !actions.canOpenPlaces())
        }
    }

    @ViewBuilder private func searchContent(_ results: PhoneDrawerSearchResults, mark: PhoneDrawerSelection.Mark?) -> some View {
        let term = results.term
        if let note = results.content.note {
            Text(verbatim: note)
                .phoneFont(D.detailSize)
                .foregroundStyle(C.soft)
                .padding(.horizontal, D.sectionSide)
                .padding(.vertical, D.rowInset)
                .accessibilityIdentifier("drawer.searchNote")
        }
        if !results.content.rows.isEmpty {
            section("Ideas and bookmarks")
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(results.content.rows) { result in
                    PhoneDrawerSearchRow(result: result, marked: mark == .item(result.id)) {
                        guard visible, query.trimmingCharacters(in: .whitespacesAndNewlines) == term else { return }
                        // A3156 keeps the search available on return from a tapped idea.
                        if case .idea = result.item { keepIdeaSearch = true }
                        searching = false
                        actions.openResult(result)
                    }
                }
            }
            showAll(.ideas, in: results)
        } else if results.empty {
            Text(verbatim: "Nothing matches “\(query)”.")
                .phoneFont(D.detailSize)
                .foregroundStyle(C.soft)
                .frame(maxWidth: .infinity)
                .padding(.vertical, D.sectionTop * 2)
        }
        if project == nil, let source = actions.searchIdea, PhoneDrawerSearchIdea.offered(term) {
            PhoneDrawerSearchIdeaRow(source: source, term: term, query: $query, searching: $searching) {
                visible && actions.canOpenPlaces()
            }
            .id(term)
        }
    }

    private func railButton(_ rail: PhoneRail) -> some View {
        Button { rail.pick(.reveal) } label: {
            Image(systemName: "sidebar.left")
                .phoneFont(D.placeIcon, .medium)
                .foregroundStyle(C.soft)
                .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(project == nil ? "Show project rail" : "Back to project rail")
        .accessibilityIdentifier(project == nil ? "drawer.rail" : "rail.back")
    }

    private func newWorkspace(
        in project: PhoneRailProject, rail: PhoneRail, target: PhoneWorkspaceProject, model: PhoneModel
    ) -> some View {
        let title = "New workspace in \(target.choice.name)"
        return Button {
            guard visible, query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  rail.panelTarget(project, in: model) == target else { return }
            rail.pick(.start(target))
        } label: {
            Label { Text(verbatim: title) } icon: { Image(systemName: "plus") }
                .phoneFont(D.nameSize, .medium)
                .foregroundStyle(C.accent)
                .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                .padding(.horizontal, D.side)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: "\(title), \(project.source.machine)"))
        .accessibilityIdentifier("rail.project.new")
    }

    private func clearSearch() {
        searching = false
        selection = nil
        keepIdeaSearch = false
        query = ""
    }

    private func search(current: PhoneDrawerSelection?, term: String) -> some View {
        let prompt = project.map { "Search \($0.id.name)" } ?? "Search or run a command"
        return HStack(spacing: D.rowInset) {
            Image(systemName: "magnifyingglass")
                .phoneFont(D.searchIcon, .medium)
                .foregroundStyle(C.soft)
                .accessibilityHidden(true)
            if visible {
                TextField("", text: $query, prompt: Text(verbatim: prompt).foregroundStyle(C.placeholder))
                    .focused($searching)
                    .phoneFont(D.searchSize)
                    .foregroundStyle(C.text)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onKeyPress(.escape) {
                        guard visible, let cancelCommand else { return .ignored }
                        cancelCommand()
                        return .handled
                    }
                    .onSubmit {
                        guard visible else { return }
                        selection?.submit(current: current, query: query, term: term, actions: actions, dismiss: clearSearch)
                    }
                    .accessibilityLabel(project == nil ? "Search workspaces, chats, ideas, bookmarks and places or run a command" : "Search this project's workspaces and chats")
                    .accessibilityIdentifier(cancelCommand == nil ? "drawer.search" : "commands.search")
            } else {
                // A native text field stays in the accessibility tree even behind the closed drawer.
                Text(verbatim: query.isEmpty ? prompt : query)
                    .phoneFont(D.searchSize)
                    .foregroundStyle(query.isEmpty ? C.placeholder : C.text)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
            }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(C.faint)
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("Clear")
                .accessibilityIdentifier(cancelCommand == nil ? "drawer.clear" : "commands.clear")
            } else {
                Button { if visible { searching = true } } label: {
                    Text("/").phoneFont(D.searchSize, .medium).foregroundStyle(C.soft)
                        .frame(minWidth: D.placeIcon, minHeight: D.searchHeight)
                        .contentShape(Rectangle())
                }
                .keyboardShortcut(visible && !searching && actions.canOpenPlaces() ? KeyboardShortcut("/", modifiers: []) : nil)
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("Focus search")
                .accessibilityIdentifier(cancelCommand == nil ? "drawer.search.focus" : "commands.search.focus")
            }
        }
        .padding(.horizontal, D.searchRadius)
        .frame(minHeight: D.searchHeight)
        .background(RoundedRectangle(cornerRadius: D.searchRadius, style: .continuous).fill(C.line))
    }

    // MARK: The places

    static func placeLabel(_ title: String, badge: Int, note: String?, failureNote: String? = nil) -> String {
        var parts = [title]
        if badge > 0 { parts.append(note == nil && failureNote == nil ? "\(badge)" : "\(badge) to answer") }
        if let note { parts.append(note) }
        if let failureNote { parts.append(failureNote) }
        return parts.joined(separator: ", ")
    }

    private var places: some View {
        VStack(spacing: 0) {
            place("Dashboard", symbol: "square.grid.2x2", on: values.place == .dashboard, id: "dashboard", action: actions.openDashboard)
            // Card A3000 (CONTRACTS-30.md 11.1): Chief, with its mark, which twinkles while a thread works.
            place(
                "Chief", icon: PhoneChiefMark(size: D.placeIcon, color: C.text, working: values.chiefWorking), on: values.place == .chief,
                id: "chief", note: values.chiefWorking ? "Working" : nil, action: actions.openChief)
            place(
                "Needs you", symbol: "hand.raised", on: values.place == .needsYou, id: "needsYou",
                badge: values.needsYou, note: values.shippingNote, failureNote: values.failureNote, action: actions.openNeedsYou)
            place(
                "Talk", symbol: "waveform", on: false, id: "talk", note: values.talking ? "Talking" : nil, hint: "Starts a talk with your voice agent",
                action: actions.talk)
            place(
                "Ideas", symbol: "lightbulb", on: values.place == .ideas, id: "ideas",
                note: values.ideasNotSent > 0 ? "\(values.ideasNotSent) not sent" : nil, action: actions.openIdeas)
            place(
                "X Bookmarks", symbol: "bookmark", on: values.place == .bookmarks, id: "bookmarks",
                note: values.bookmarksUnread > 0 ? "\(values.bookmarksUnread) unread" : nil, action: actions.openBookmarks)
            place("New workspace", symbol: "square.and.pencil", on: false, id: "newWorkspace", action: actions.newWorkspace)
        }
        .padding(.horizontal, D.rowInset)
    }

    private func place(
        _ title: String, symbol: String, on: Bool, id: String, badge: Int = 0, note: String? = nil,
        failureNote: String? = nil, hint: String = "",
        action: @escaping @MainActor () -> Void
    ) -> some View {
        place(
            title, icon: Image(systemName: symbol).phoneFont(D.placeIcon).foregroundStyle(C.text), on: on, id: id, badge: badge, note: note,
            failureNote: failureNote, hint: hint, action: action)
    }

    /// A place with an icon of its own: Chief's mark.
    private func place<Icon: View>(
        _ title: String, icon: Icon, on: Bool, id: String, badge: Int = 0, note: String? = nil,
        failureNote: String? = nil, hint: String = "",
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: D.placeGap) {
                icon
                    .frame(width: D.placeIcon + D.rowInset)
                    .accessibilityHidden(true)
                Text(title)
                    .phoneFont(D.placeSize, .medium)
                    .foregroundStyle(C.text)
                Spacer(minLength: 0)
                if let failureNote {
                    VStack(alignment: .trailing, spacing: 0) {
                        if let note { Text(note).foregroundStyle(C.accent) }
                        Text(failureNote).foregroundStyle(C.del)
                    }
                    .phoneFont(D.noteSize)
                    .fixedSize(horizontal: false, vertical: true)
                } else if let note {
                    Text(note).phoneFont(D.noteSize).foregroundStyle(C.accent)
                }
                if badge > 0 {
                    Text(badge > 99 ? "99+" : "\(badge)")
                        .phoneFont(D.badgeSize, .semibold)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, D.rowInset - 2)
                        .frame(minWidth: D.badgeHeight, minHeight: D.badgeHeight)
                        .background(Capsule().fill(C.orange))
                }
            }
            .padding(.horizontal, D.searchRadius)
            .frame(minHeight: D.placeHeight)
            .background(RoundedRectangle(cornerRadius: D.rowRadius, style: .continuous).fill(on ? C.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Self.placeLabel(title, badge: badge, note: note, failureNote: failureNote))
        .accessibilityHint(hint)
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .accessibilityIdentifier("drawer.\(id)")
    }

    private func doneHeading(_ title: String, record: String, expanded: Bool) -> some View {
        Button {
            swiped = nil
            reply = nil
            if expanded { expandedDone.remove(record) }
            else { expandedDone.insert(record) }
        } label: {
            section(title, expanded: expanded)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("drawer.done.\(record)")
    }

    private func section(_ title: String, look: PhoneDrawerGroupLook? = nil, expanded: Bool? = nil) -> some View {
        Group {
            if let look { look.heading(title) }
            else if let expanded {
                HStack(spacing: D.rowInset) {
                    Text(verbatim: title)
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                }
            }
            else { Text(title) }
        }
            .phoneFont(D.sectionSize, .medium)
            .foregroundStyle(C.soft)
            .padding(.horizontal, D.sectionSide)
            .padding(.top, D.sectionTop)
            .padding(.bottom, D.sectionBottom)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: A workspace

    private func onScreen(_ row: PhoneDrawerRow) -> Bool {
        if case .workspace(let recordID, let workspaceID, _) = values.place {
            return recordID == row.recordID && workspaceID == row.workspace.id
        }
        return false
    }

    private func isOpen(_ row: PhoneDrawerRow) -> Bool {
        row.chats.count > 1 && (open.contains(row.id) || (onScreen(row) && !closed.contains(row.id)))
    }

    private func select(_ row: PhoneDrawerRow, chat: PhoneDrawerChat?, shown: String) {
        guard query == shown else { return }
        guard !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, actions.searchActions != nil else {
            actions.openWorkspace(row, chat?.id)
            return
        }
        guard visible, let source = values.selectionSource(row) else { return }
        row.openSelection(chat, source: source, actions: actions, dismiss: clearSearch)
    }

    private var reviewVisible: Bool { visible && !railCovered && phase == .active && project == nil && grouping == .status }

    private func row(_ row: PhoneDrawerRow, marked: Bool, replies: PhoneDrawerReply?) -> some View {
        let here = onScreen(row)
        let expanded = isOpen(row)
        let preview = row.chats.count == 1 ? replies?.targets.values.first : nil
        let pinned = values.pinned.contains(row.id)
        let source = values.groupHosts.first { $0.recordID == row.recordID }
        let stage = row.projectStage(in: project, source: source)
        let review = row.currentReview(in: values.groupHosts)
        let badge = grouping == .groups && project == nil && values.hasGroups ? review : nil
        let pending = row.pendingChecks(review)
        var spoken = row.displayWorkspace
        let status = project == nil && grouping == .status
        let ready = status ? values.statusShipping(row, on: source) : nil
        let failed: PhoneHomeReview? = if reviewVisible, review?.checksFailed == true,
            values.rows.count(where: { $0.id == row.id }) == 1, let model = actions.searchActions?.model,
            let target = PhoneHomeReview(row, in: values.groupHosts),
            target.failedChecksSheet(in: model) != nil { target } else { nil }
        let showAction = status ? spoken.state != .failed && (ready != nil || pending || failed != nil)
            : (project == nil ? grouping == .stages : stage != nil)
        let next = showAction && source?.connectionID != nil ? row.stageAction : nil
        let subtitle = next?.subtitle(pending: pending) ?? ""
        if !status && !subtitle.isEmpty && spoken.state != .failed { spoken.detail = subtitle }
        let menuPreview = PhoneWorkspacePreview(
            row: row, machine: source?.machine ?? spoken.machine.name, review: review, displayed: spoken)
        let chip = stage.flatMap(PhoneStageChip.word).map { PhoneStageChip(word: $0, tone: .plain) }
        let below = next != nil && (status || project != nil || textSize >= .xLarge || row.chats.count > 1 || preview != nil)
        let layout = below ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: D.rowInset))
        return VStack(spacing: 0) {
            layout {
                HStack(spacing: D.placeGap) {
                    Button { [shown = query] in select(row, chat: nil, shown: shown) } label: {
                        HStack(spacing: D.placeGap) {
                            PhoneProjectBadge(face: row.face, size: D.project, state: spoken.state)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(alignment: .firstTextBaseline, spacing: D.rowInset) {
                                    PhoneDrawerMatch(text: row.workspace.name)
                                        .phoneFont(D.nameSize, row.workspace.state == .needsYou || row.workspace.state == .unread ? .semibold : .medium)
                                        .foregroundStyle(C.text)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    if let badge { PhoneDrawerReviewMark(review: badge) }
                                    if project != nil || (status && next != nil) || (!marked && next == nil) {
                                        Text(row.workspace.age)
                                            .phoneFont(D.ageSize)
                                            .monospacedDigit()
                                            .foregroundStyle(C.faint)
                                            .fixedSize(horizontal: project != nil, vertical: false)
                                    }
                                    if marked { PhoneDrawerReturnMark() }
                                }
                                HStack(spacing: D.sectionBottom) {
                                    // Pending checks replace the button's stage symbol with a spinner.
                                    if let stage, next == nil || pending {
                                        Image(systemName: PhoneStageChip.symbol(stage))
                                            .foregroundStyle(PhoneStageChip.color(stage))
                                            .accessibilityHidden(true)
                                    }
                                    PhoneDrawerMatch(text: spoken.detail)
                                        .foregroundStyle(PhoneDrawer.detailColor(spoken.state))
                                        .lineLimit(1)
                                }
                                .phoneFont(D.detailSize)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel(Text(verbatim: spoken.spoken(host: spoken.machine, stage: chip) + (badge.map { ", " + $0.spoken } ?? "")))
                    .accessibilityHint(marked ? "Press Return to open" : "")
                    .accessibilityIdentifier("drawer.workspace.\(row.recordID).\(row.workspace.id)")
                    if row.chats.count > 1 {
                        Button {
                            withAnimation(.spring(duration: 0.3)) {
                                if expanded {
                                    if reply?.target.row == row.id { reply = nil }
                                    open.remove(row.id)
                                    closed.insert(row.id)
                                } else {
                                    open.insert(row.id)
                                    closed.remove(row.id)
                                }
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .phoneFont(D.chevron, .semibold)
                                .foregroundStyle(C.faint)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                                .frame(width: D.chevronWidth, height: PhoneTheme.Metric.tap)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PhonePlainStyle())
                        .accessibilityLabel(expanded ? "Hide chats" : "Show chats")
                    } else if let preview {
                        replyButton(preview, in: row, title: row.workspace.name)
                    } else if next == nil {
                        Color.clear.frame(width: D.chevronWidth, height: 1)
                    }
                }
                if let next, let source {
                    let button = PhoneDrawerStageButton(action: next, row: row, machine: source.machine, review: review) { [visit = reviewVisit] in
                        guard visible else { return }
                        if status {
                            guard grouping == .status, actions.canOpenPlaces(), let model = actions.searchActions?.model,
                                  let host = row.currentHost(source, in: model) else { return }
                            if let failed {
                                guard visit == reviewVisit, failed.source == source,
                                      failed.failedChecksSheet(in: model) != nil else { return }
                            } else if let ready {
                                guard ready.sheet(in: model) != nil else { return }
                            } else {
                                guard let current = PhoneHomeReview(row, in: PhoneDrawerGroups.live(model)),
                                      current.source == source, current.checksPending, current.sheet(on: host) != nil else { return }
                            }
                        }
                        searching = false
                        swiped = nil
                        actions.workspaceAction(.ship, row, source)
                    }
                    if status {
                        HStack(spacing: D.placeGap) {
                            button.fixedSize(horizontal: false, vertical: true)
                            if !subtitle.isEmpty && subtitle != spoken.detail {
                                Text(verbatim: subtitle)
                                    .phoneFont(D.detailSize)
                                    .foregroundStyle(C.soft)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.leading, D.project + D.placeGap)
                    } else {
                        button.fixedSize(horizontal: project == nil, vertical: project != nil)
                            .padding(.leading, below ? D.project + D.placeGap : 0)
                    }
                }
            }
            .padding(.leading, D.searchRadius)
            .padding(.trailing, 2)
            .padding(.vertical, D.workspaceVertical)
            .background(RoundedRectangle(cornerRadius: D.rowRadius, style: .continuous).fill(here || marked ? C.hover : .clear))
            .contextMenu {
                workspaceMenu(row, pinned: pinned, source: source)
            } preview: {
                menuPreview.onAppear { reply = nil }
            }
            .workspaceSwipes(row, source: source, pinned: pinned, pin: values.pinTargets[row.id],
                             open: $swiped, perform: actions.workspaceAction) {
                Section {
                    workspaceMenu(row, pinned: pinned, source: source)
                } header: {
                    menuPreview.heading
                }
            }
            if expanded {
                chats(of: row, source: replies)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else if let reply, reply.target == preview {
                PhoneDrawerReplyLine(visit: reply)
                    .padding(.leading, D.searchRadius + D.project + D.placeGap)
                    .padding(.trailing, D.rowInset)
                    .padding(.bottom, D.rowInset)
            }
        }
        .onDisappear { if reply?.target.row == row.id { reply = nil } }
        .padding(.horizontal, D.rowInset)
    }

    @ViewBuilder
    private func workspaceMenu(_ row: PhoneDrawerRow, pinned: Bool, source: PhoneDrawerGroups?) -> some View {
        if let source, let menu = row.menu {
            menu.buttons(for: row, pinned: pinned) {
                swiped = nil
                actions.workspaceAction($0, row, source)
            }
            .disabled(source.connectionID == nil)
        }
        if let source, !source.groups.isEmpty, let send = actions.moveGroup {
            Menu("Move to group", systemImage: "folder") {
                let selection = Binding(get: { source.selection(row) }, set: { id in
                    swiped = nil
                    if let move = PhoneDrawerGroupMove(row, on: source, to: id) {
                        mover.start(move, using: send)
                    }
                })
                Picker("Group", selection: selection) {
                    ForEach(source.groups, id: \.groupID) { group in
                        PhoneDrawerGroupLook(recordID: row.recordID, groupID: group.groupID, in: values.groupHosts)
                            .menuLabel(group.name)
                            .tag(group.groupID)
                            .disabled(source.duplicateGroups.contains(group.groupID))
                    }
                    PhoneDrawerGroupLook(recordID: row.recordID, groupID: "", in: values.groupHosts)
                        .menuLabel("No group")
                        .tag("")
                }
                .pickerStyle(.inline)
            }
            .disabled(mover.pending != nil)
        }
        if let source, row.archive != nil {
            Button(role: .destructive) {
                swiped = nil
                actions.workspaceAction(.archive, row, source)
            } label: {
                Label("Archive…", systemImage: "archivebox")
            }
            .accessibilityIdentifier("drawer.workspace.archive")
            .disabled(source.connectionID == nil)
        }
    }

    private func replySources(for rows: [PhoneDrawerRow]) -> [String: PhoneDrawerReply] {
        guard visible, phase == .active, !railCovered, cancelCommand == nil, query.isEmpty, !searching,
              mover.failure == nil, mover.pending == nil, swiped == nil, let sources = actions.replies else { return [:] }
        return sources(rows.filter { $0.chats.count == 1 || isOpen($0) })
    }

    private var currentReply: PhoneDrawerReply? {
        guard let target = reply?.target, let row = values.rows.first(where: { $0.id == target.row }),
              let source = replySources(for: [row])[row.id], source.targets[target.chat.chatID] == target else { return nil }
        return source
    }

    private func checkReply() async {
        guard let visit = reply, visit.response == nil, let source = currentReply else { return }
        let response = await source.read(visit.target) { reply?.id == visit.id && currentReply != nil }
        guard !Task.isCancelled, reply?.id == visit.id else { return }
        guard let response, currentReply != nil else { reply = nil; return }
        reply?.response = response
    }

    private func replyButton(_ target: PhoneDrawerReply.Target, in row: PhoneDrawerRow, title: String) -> some View {
        let shown = reply?.target == target
        let id = target.chat.chatID
        return Button { [visit = reply?.id] in
            guard reply?.id == visit, replySources(for: [row])[row.id]?.targets[id] == target else { return }
            reply = shown ? nil : PhoneDrawerReply.Visit(target: target)
        } label: {
            Image(systemName: shown ? "xmark" : "text.bubble")
                .phoneFont(D.chatSize, .medium)
                .foregroundStyle(shown ? C.accent : C.soft)
                .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: (shown ? "Hide preview, " : "Preview recorded reply, ") + title))
        .accessibilityIdentifier("drawer.reply.\(id)")
    }

    private func chats(of row: PhoneDrawerRow, source: PhoneDrawerReply?) -> some View {
        let current: String? = {
            if case .workspace(let recordID, let workspaceID, let chatID) = values.place,
                recordID == row.recordID, workspaceID == row.workspace.id
            {
                return chatID
            }
            return nil
        }()
        return VStack(spacing: 0) {
            ForEach(row.chats) { chat in
                let target = source?.targets[chat.id]
                HStack(spacing: 0) {
                    Button { [shown = query] in select(row, chat: chat, shown: shown) } label: {
                        HStack(spacing: D.placeGap - 2) {
                            Circle().fill(chat.displayState.color).frame(width: D.chatDot, height: D.chatDot)
                            PhoneDrawerMatch(text: chat.title)
                                .phoneFont(D.chatSize)
                                .foregroundStyle(C.text)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text(chat.age).phoneFont(D.ageSize).monospacedDigit().foregroundStyle(C.faint)
                        }
                        .padding(.horizontal, D.searchRadius - 2)
                        .frame(minHeight: D.chatHeight)
                        .background(RoundedRectangle(cornerRadius: D.rowRadius - 2, style: .continuous).fill(chat.id == current ? C.hover : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityLabel("\(chat.displayState.spoken), \(chat.title)")
                    .accessibilityIdentifier("drawer.chat.\(chat.id)")
                    if let target {
                        replyButton(target, in: row, title: chat.title)
                    }
                }
                if let reply, reply.target == target {
                    PhoneDrawerReplyLine(visit: reply)
                        .padding(.leading, D.searchRadius - 2 + D.chatDot + D.placeGap - 2)
                        .padding(.trailing, D.rowInset)
                        .padding(.bottom, D.rowInset)
                }
            }
        }
        .padding(.vertical, 4)
        .padding(.leading, D.rowInset)
        .overlay(alignment: .leading) { Rectangle().fill(C.lineStrong).frame(width: 1) }
        .padding(.leading, D.chatsIndent)
    }

    /// The line under a name takes the color of a state that asks for the owner.
    static func detailColor(_ state: PhoneAgentState) -> Color {
        switch state {
        case .needsYou: C.orange
        case .failed: C.del
        default: C.soft
        }
    }

    // MARK: The foot

    private var foot: some View {
        HStack(spacing: 4) {
            PhoneDrawerAccount(values: values, usage: usage, open: actions.openSettings)
                .id(usage?.id)
            Button(action: actions.openMachines) {
                Image(systemName: "desktopcomputer")
                    .phoneFont(D.machinesIcon)
                    .foregroundStyle(C.soft)
                    .overlay(alignment: .bottomTrailing) {
                        HStack(spacing: 2) {
                            ForEach(values.machines) { machine in
                                Circle()
                                    .fill(machine.link == .connected ? machine.machine.color : C.faint)
                                    .frame(width: D.machineDot, height: D.machineDot)
                            }
                        }
                        .padding(2)
                        .background(Capsule().fill(C.drawer))
                        .offset(x: 4, y: 4)
                    }
                    .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel("Machines")
            .accessibilityIdentifier("drawer.machines")
        }
        .padding(.top, D.footTop)
        .overlay(alignment: .top) { Rectangle().fill(C.line).frame(height: PhoneTheme.Metric.hairline) }
        .padding(.horizontal, D.rowInset + 4)
    }
}

/// The request lives only as long as this visible drawer account. A new
/// identity gets a new loader, even if an old connection is slow to cancel.
struct PhoneDrawerAccount: View {
    let values: PhoneDrawerValues
    let usage: PhoneDrawerUsage?
    let open: @MainActor () -> Void
    var rail = false
    var meter: Binding<PhoneUsageLoader?>?
    @State private var loader = PhoneUsageLoader()

    var body: some View {
        let now = Date()
        let reading = usage?.reading(loader.report, now: now)
        let week = rail ? usage?.reading(loader.report, now: now, window: .week) : nil
        let resets = [now, reading?.reset, week?.reset].compactMap { $0 }.sorted()
        // Expire the two windows independently without another host request.
        TimelineView(.explicit(resets)) { time in
            let five = reading.flatMap { time.date < $0.reset ? $0.used : nil }
            let weekly = week.flatMap { time.date < $0.reset ? $0.used : nil }
            button(five ?? (!rail && usage == nil ? values.usage : nil), week: weekly)
        }
        .task {
            guard !Task.isCancelled, let usage, usage.source.currentLimits(on: usage.id.recordID) else { return }
            // Home borrows this account's existing read only while the rail is visible.
            meter?.wrappedValue = loader
            await loader.load(usage.request, source: usage.source)
        }
        .onDisappear {
            if meter?.wrappedValue === loader { meter?.wrappedValue = nil }
        }
    }

    private func button(_ used: Double?, week: Double?) -> some View {
        let weekly = week.map { ($0 * 100).formatted() }
        let label = ["Settings", values.accountName, values.accountDetail, used.map(PhoneUsageRing.spoken) ?? "",
                     weekly.map { "\($0) percent of this week used" } ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
        return Button(action: open) {
            if rail {
                VStack(spacing: PhoneTheme.Rail.dotGap) {
                    ZStack {
                        if let used { PhoneUsageRing(used: used, aroundAvatar: true) }
                        avatar
                    }
                    .frame(width: PhoneTheme.Rail.account, height: PhoneTheme.Rail.account)
                    if let weekly {
                        Text(verbatim: "Week \(weekly)%").phoneFont(D.badgeSize, .medium)
                            .monospacedDigit().foregroundStyle(C.soft)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .contentShape(Rectangle())
            } else {
                HStack(spacing: D.placeGap) {
                    avatar
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: values.accountName.isEmpty ? "Bastion" : values.accountName)
                            .phoneFont(D.accountSize, .medium)
                            .foregroundStyle(C.text)
                            .lineLimit(1)
                        if !values.accountDetail.isEmpty {
                            Text(verbatim: values.accountDetail).phoneFont(D.planSize).foregroundStyle(C.soft).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if let used { PhoneUsageRing(used: used) }
                }
                .padding(.horizontal, D.rowInset)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityIdentifier(rail ? "rail.settings" : "drawer.settings")
    }

    @ViewBuilder private var avatar: some View {
        if values.accountName.isEmpty, let mark = bastionMark {
            mark.resizable()
                .frame(width: D.avatar, height: D.avatar)
        } else {
            Group {
                if rail && values.accountName.isEmpty {
                    Image(systemName: "person.fill")
                } else {
                    Text(String(values.accountName.first.map(String.init) ?? "B").uppercased())
                        .lineLimit(1)
                }
            }
            .phoneFont(D.avatarSize, .semibold)
            .foregroundStyle(.white)
            .frame(width: D.avatar, height: D.avatar)
            .background(Circle().fill(C.accent))
        }
    }
}

/// The share of the 5-hour window used, as a ring with its number.
struct PhoneUsageRing: View {
    var used: Double
    var aroundAvatar = false

    nonisolated static func spoken(_ used: Double) -> String {
        "\((used * 100).formatted()) percent of the 5-hour window used"
    }

    var body: some View {
        let size = aroundAvatar ? PhoneTheme.Rail.ring : D.ring
        return ZStack {
            Circle().stroke(C.line, lineWidth: D.ringLine)
            Circle()
                .trim(from: 0, to: max(0, min(1, used)))
                .stroke(PhoneHomeUsageMeter.tint(used * 100), style: StrokeStyle(lineWidth: D.ringLine, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if !aroundAvatar {
                Text("\((used * 100).rounded().formatted())%")
                    .phoneFont(D.ringSize, .semibold)
                    .monospacedDigit()
                    .foregroundStyle(C.soft)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(Self.spoken(used))
    }
}

// MARK: The project's face

extension PhoneTheme {
    /// A project's face on a row (CONTRACTS-32.md section 6). Its shape, tint and letter are `ProjectFace`'s, so the
    /// phone draws the tile the Mac draws.
    enum ProjectBadge {
        /// The page glyph of a project the host has not named, as a share of the side: as tall as the letter of a tile.
        static let glyph: CGFloat = 0.44
        /// The state of the agent: a dot of this share of the side, in a ring of the drawer's color, standing past
        /// the lower right corner.
        static let dot: CGFloat = 0.3
        static let dotRing: CGFloat = 2
        static let dotOut: CGFloat = 4
    }
}

/// A project's face, as the Mac's Sidebar shows the same project, with the state of its agent on the corner.
struct PhoneProjectBadge: View {
    var face: ProjectFace?
    var size: CGFloat
    var state: PhoneAgentState = .idle

    /// Card A3204 (CONTRACTS-32.md section 6): the project's face, `size` points square: its image fitted in a
    /// rounded square, or its letter tile, with the state of its agent on the corner. nil: the page glyph in the
    /// soft text, for a workspace whose project the host has not named.
    init(face: ProjectFace?, size: CGFloat, state: PhoneAgentState = .idle) {
        self.face = face
        self.size = size
        self.state = state
    }

    var body: some View {
        let square = RoundedRectangle(cornerRadius: size * ProjectFace.cornerRatio, style: .continuous)
        Group {
            switch face {
            case .image(let data):
                if let picture = Self.picture(data) {
                    // Fitted, never cut; the square only rounds its corners. No fill: the image keeps its own clear.
                    Image(decorative: picture, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: size, height: size)
                        .clipShape(square)
                } else {
                    // The bytes did not decode: the face of a project the phone cannot show.
                    tile(square, color: C.soft) { page }
                }
            case .letter(let letter, let hex):
                let color = Color(hex: hex)
                tile(square, color: color) {
                    Text(letter)
                        .font(.system(size: size * ProjectFace.letterRatio, weight: .semibold))
                        .foregroundStyle(color)
                }
            case nil:
                tile(square, color: C.soft) { page }
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .bottomTrailing) {
            if state != .idle {
                PhoneDot(color: state.color, size: size * B.dot, pulses: state == .working)
                    .padding(B.dotRing)
                    .background(Circle().fill(C.drawer))
                    .offset(x: B.dotOut, y: B.dotOut)
            }
        }
        .accessibilityHidden(true)
    }

    /// The rounded square in `color` at the face's tint, flat, with `mark` in its middle.
    private func tile(_ square: RoundedRectangle, color: Color, @ViewBuilder mark: () -> some View) -> some View {
        square.fill(color.opacity(ProjectFace.tintAlpha)).overlay(content: mark)
    }

    private var page: some View {
        Image(systemName: "doc.text")
            .font(.system(size: size * B.glyph, weight: .medium))
            .foregroundStyle(C.soft)
    }

    /// The PNG a Mac drew for the project (`Project.icon.image`), decoded; nil when it is no image.
    private static func picture(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

// MARK: The shell

/// Opens the drawer from a screen: the ☰ of a head. Set only on the first screen of a place, so a pushed screen
/// keeps its back button.
private struct PhoneDrawerMenuKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable () -> Void)? = nil
}

/// Tells the shell that a screen was pushed where the stack of the place does not see it (a block of a step over
/// the chat): while held, a drag to the right goes back and does not open the drawer.
private struct PhoneDrawerHoldKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable (Bool) -> Void)? = nil
}

extension EnvironmentValues {
    var phoneDrawerMenu: (@MainActor @Sendable () -> Void)? {
        get { self[PhoneDrawerMenuKey.self] }
        set { self[PhoneDrawerMenuKey.self] = newValue }
    }

    var phoneDrawerHold: (@MainActor @Sendable (Bool) -> Void)? {
        get { self[PhoneDrawerHoldKey.self] }
        set { self[PhoneDrawerHoldKey.self] = newValue }
    }
}

/// ☰ at the left of the head of a place's first screen (Ideas, Needs you): opens the drawer. Nothing on a pushed
/// screen, and in the pictures, where no drawer is set.
struct PhoneDrawerMenuButton: View {
    var id: String

    @Environment(\.phoneDrawerMenu) private var menu

    var body: some View {
        if let menu {
            Button { menu() } label: {
                Image(systemName: "line.3.horizontal")
                    .phoneFont(PhoneTheme.ChatsSheet.icon)
                    .foregroundStyle(C.text)
                    .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            // The glyph sits where the ☰ of the Dashboard and the chat sits.
            .padding(.leading, 4 - PhoneTheme.Metric.side)
            .accessibilityLabel("Show the drawer")
            .accessibilityIdentifier(id)
        }
    }
}

/// The screen over the drawer. ☰ or a drag to the right slides it aside, rounded and dimmed, and shows the drawer; a
/// tap on it, or a drag back, closes it.
struct PhoneDrawerShell<Screen: View, Drawer: View>: View {
    @Binding var open: Bool
    /// A drag opens the drawer only from the first screen of a place: on a pushed screen it goes back.
    var dragOpens = true
    var commands: PhoneCommandOverlay?
    var rail: PhoneRail?
    var presentingSheet = false
    @ViewBuilder var screen: Screen
    @ViewBuilder var drawer: Drawer

    @Environment(\.colorScheme) private var scheme
    private typealias R = PhoneTheme.Rail
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragging: CGFloat?
    @State private var screenWidth: CGFloat = R.full
    @State private var composerFrames: [CGRect] = []
    @State private var swipeFrames: [CGRect] = []
    /// A screen the place's stack does not count is pushed (`phoneDrawerHold`).
    @State private var held = false

    private func drags(from start: CGPoint) -> Bool {
        guard commands == nil else { return false }
        if open { return !swipeFrames.contains(where: { $0.contains(start) }) }
        if rail != nil, !peek, composerFrames.contains(where: { $0.contains(start) }) { return false }
        return dragOpens && !held
    }

    private var peek: Bool { rail?.shown == true }
    private var width: CGFloat { rail == nil ? D.width : max(R.width, min(R.full, screenWidth - PhoneTheme.Metric.tap)) }
    private var rest: CGFloat { open ? width : peek ? R.width : 0 }

    private var shift: CGFloat {
        max(0, min(width, rest + (dragging ?? 0)))
    }

    var body: some View {
        // A swipe may still be cancelled. Hand off input only at a committed stop.
        let covered = open || peek || commands != nil
        let progress = shift / width
        let reveal = min(1, shift / R.width)
        let panel = rail == nil ? 1 : min(1, max(0, (shift - R.width) / R.fade))
        let split = rail?.hasPanel == true
        let leading = split ? R.width : 0
        let dim = (scheme == .dark ? D.dimDark : D.dimLight) * progress
        let amount = R.dim * reveal * (1 - panel) + dim * panel
        ZStack(alignment: .leading) {
            drawer
                .frame(width: width - leading)
                .environment(\.phoneDrawerVisible, open)
                .environment(\.phoneRailCovered, peek && panel == 0)
                .offset(x: leading - D.lag * (1 - progress))
                .opacity(panel)
                .allowsHitTesting(open)
                .accessibilityHidden(!open)
            if let rail {
                rail
                    .offset(x: -R.lag * (1 - reveal))
                    .opacity(split ? 1 : 1 - panel)
                    .allowsHitTesting(peek || split)
                    .accessibilityHidden(!peek && !split)
            }
            screen
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { screenWidth = $0 }
                .environment(\.phoneDrawerMenu, { open = true })
                .environment(\.phoneDrawerHold, { held = $0 })
                .environment(\.phoneDrawerVisible, covered || presentingSheet)
                .allowsHitTesting(!covered)
                .overlay {
                    Color.black
                        .opacity(amount)
                        .ignoresSafeArea()
                        .allowsHitTesting(open || peek)
                        .onTapGesture { open = false }
                        .accessibilityHidden(true)
                }
                .clipShape(RoundedRectangle(cornerRadius: R.radius * reveal * (1 - panel) + D.screenRadius * progress * panel, style: .continuous))
                .shadow(color: .black.opacity(0.18 * progress), radius: 20, x: -6)
                .offset(x: shift)
                .ignoresSafeArea()
                .accessibilityAction(named: "Show the drawer") { open = true }
            if let commands { commands }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(C.drawer.ignoresSafeArea())
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: rest)
        .coordinateSpace(name: PhoneDrawerSwipeFrames.space)
        .onPreferenceChange(PhoneDrawerSwipeFrames.self) { swipeFrames = $0 }
        .onPreferenceChange(PhoneRailComposerFrames.self) { composerFrames = $0 }
        .simultaneousGesture(drag)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: D.dragStart, coordinateSpace: .named(PhoneDrawerSwipeFrames.space))
            .updating($dragging) { value, state, _ in
                guard drags(from: value.startLocation) else { return }
                // A drag that goes more up and down than across is the list's scroll.
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                state = value.translation.width
            }
            .onEnded { value in
                guard drags(from: value.startLocation), abs(value.translation.width) > abs(value.translation.height) else { return }
                if let rail {
                    switch PhoneRailPosition.landing(from: rest, delta: value.translation, velocity: value.velocity.width, full: width) {
                    case .closed: open = false
                    case .rail: rail.pick(.reveal)
                    case .drawer: if !open { open = true }
                    case nil: break
                    }
                    return
                }
                let landing = (open ? D.width : 0) + value.translation.width + (value.predictedEndTranslation.width - value.translation.width) * D.flick
                open = landing > D.width / 2
            }
    }
}
