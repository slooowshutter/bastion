import BastionKit
import SwiftUI

// The Dashboard of the Drawer design (d1-claude.tsx `Dashboard`): the first screen when no chat was open. What the
// phone knows already: what it is, Talk, what waits for the owner, what is ready to ship, what works now, the Macs.

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

extension PhoneTheme {
    enum Home {
        static let titleSize: CGFloat = 28
        static let summarySize: CGFloat = 15.5
        static let sectionSize: CGFloat = 18
        static let sectionTop: CGFloat = 22
        static let cardRadius: CGFloat = 18
        static let continueCount = 6
        static let continueWidth: CGFloat = 214
        static let rowHeight: CGFloat = 56
        static let rowSize: CGFloat = 15.5
        static let detailSize: CGFloat = 13
        static let project: CGFloat = 30
        static let gap: CGFloat = 12
        static let needsSize: CGFloat = 40
        static let talkTop: CGFloat = 20
        static let talkHeight: CGFloat = 68
        static let talkCircle: CGFloat = 40
        static let talkIcon: CGFloat = 18
        static let talkSize: CGFloat = 17
        static let talkDot: CGFloat = 10
    }
}

struct PhoneHomeValues: Equatable, Sendable {
    /// The drawer badge counts only urgent items.
    var needsYou: Int
    var waiting: PhoneHomeNeeds?
    var attention: [PhoneHomeNeedsChat] = []
    /// The Dashboard also shows work in review, without counting it as ready.
    var shipping: [PhoneDrawerRow]
    var shippingTargets: [PhoneGitKey: NeedsYouShipping]?
    var ship: [PhoneDrawerRow] {
        shipping.filter { row in
            if canShip(row) { return true }
            // A standalone snapshot can report a ready stage without a machine list.
            // Only a matching live machine may enable the button.
            guard shippingTargets == nil, waiting == nil, syncedRecordIDs == nil, row.fromSyncedHost,
                  !machines.contains(where: { $0.recordID == row.recordID }) else { return false }
            return row.stage == .readyForPr || row.stage == .readyToMerge
        }
    }
    var working: [PhoneDrawerRow]
    var machines: [PhoneMachineRow]
    /// A talk with the voice agent runs.
    var talking = false
    var rows: [PhoneDrawerRow] = []
    var projects: [PhoneProject] = []
    var organizations = PhoneHomeOrganizations()
    /// The Needs you badge can be stale because of another Mac.
    var syncedRecordIDs: Set<String>?

    func canShip(_ row: PhoneDrawerRow) -> Bool {
        guard row.stage == .readyForPr || row.stage == .readyToMerge,
            machines.first(where: { $0.recordID == row.recordID })?.link == .connected else { return false }
        if let shippingTargets {
            guard let key = row.archive?.id, shippingTargets[key]?.row == row else { return false }
        }
        return syncedRecordIDs?.contains(row.recordID) ?? (waiting?.stale != true)
    }

    func shippingChanges(_ row: PhoneDrawerRow, review: PhoneHomeReview?) -> String? {
        guard let changes = row.menu?.changes, !changes.isEmpty else { return nil }
        if row.stage == .inReview {
            guard review?.row == row, let archive = row.archive, !archive.branch.isEmpty,
                  archive.branch.utf8.elementsEqual(row.workspace.branch.utf8),
                  archive.createdMs == UInt64(exactly: row.workspace.created) else { return nil }
        } else {
            guard shippingTargets != nil, canShip(row) else { return nil }
        }
        return changes
    }

    var workingCount: Int { rows.reduce(0) { $0 + $1.chats.count { $0.state == .working } } }

    var summary: String { summary(includingAgents: true) }

    func summary(includingAgents: Bool, reviewSources: [PhoneDrawerGroups] = []) -> String {
        if waiting?.stale == true { return "Showing the last known activity. Some updates may be missing." }
        let pending = waiting?.total ?? needsYou
        var parts: [String] = []
        if includingAgents {
            let working = workingCount
            parts.append(working == 0 ? "No agent is working" : working == 1 ? "1 agent is working" : "\(working) agents are working")
        }
        if pending > 0 { parts.append(pending == 1 ? "1 item needs you" : "\(pending) items need you") }
        // Shipping already has one row per workspace and Mac. A verified review
        // can still be in progress while the agent is busy and View is unavailable.
        let reviewing = shipping.count { row in
            guard let review = PhoneHomeReview(row, in: reviewSources), row.menu?.pull == review.number,
                  let archive = row.archive, !archive.branch.isEmpty,
                  archive.branch.utf8.elementsEqual(row.workspace.branch.utf8),
                  archive.createdMs == UInt64(exactly: row.workspace.created),
                  syncedRecordIDs?.contains(row.recordID) != false else { return false }
            let matches = machines.filter { $0.recordID == row.recordID }
            return matches.count == 1 && matches.first?.link == .connected
        }
        if reviewing > 0 { parts.append(reviewing == 1 ? "1 workspace is in review" : "\(reviewing) workspaces are in review") }
        let ready = ship.count
        if ready > 0 { parts.append(ready == 1 ? "1 is ready to ship" : "\(ready) are ready to ship") }
        if parts.isEmpty { return "" }
        return parts.count == 1 ? parts[0] + "." : parts.dropLast().joined(separator: ", ") + ", and " + (parts.last ?? "") + "."
    }

    static func of(rows: [PhoneDrawerRow], needsYou: Int, machines: [PhoneMachineRow], talking: Bool = false) -> PhoneHomeValues {
        var seen = Set<String>()
        let shipping = rows.filter {
            !$0.recordID.isEmpty && !$0.workspace.id.isEmpty && seen.insert($0.id).inserted
                && ($0.stage == .readyForPr || $0.stage == .inReview || $0.stage == .readyToMerge)
        }
        return PhoneHomeValues(
            needsYou: needsYou,
            shipping: shipping,
            working: rows.filter { $0.workspace.state == .working }, machines: machines, talking: talking, rows: rows)
    }

    static func of(rows: [PhoneDrawerRow], needsYou: NeedsYouValues, machines: [PhoneMachineRow], talking: Bool = false,
                   projects: [PhoneProject] = [], hosts: [PhoneHost]? = nil, attention: [PhoneHomeNeedsChat] = [],
                   shippingTargets: [PhoneGitKey: NeedsYouShipping]? = nil) -> PhoneHomeValues {
        var values = of(rows: rows, needsYou: needsYou.count, machines: machines, talking: talking)
        values.shippingTargets = shippingTargets
        values.projects = projects
        if let hosts { values.organizations = PhoneHomeOrganizations(hosts, rows: rows) }
        values.attention = attention
        values.waiting = PhoneHomeNeeds(needsYou, machines: machines, attention: attention)
        values.syncedRecordIDs = hosts.map { hosts in
            Set(hosts.filter { PhoneMachineRow.link(of: $0) == .connected && !$0.catchingUp }.map(\.id))
        }
        return values
    }
}

struct PhoneHomeActions {
    /// Talk: a talk with the voice agent starts, on the Ideas place that shows it; while one runs, it opens there.
    var talk: @MainActor () -> Void = {}
    var openNeedsYou: (@MainActor () -> Void)?
    /// Standalone workspaces. Live Home uses the same checked route as its chat buttons.
    var open: (@MainActor (PhoneDrawerRow) -> Void)?
    var openAgent: @MainActor (PhoneDrawerRow, String?) -> Bool = { _, _ in false }
    var openChief: (@MainActor (PhoneChiefAgents.Target) -> Bool)?
    var current: @MainActor (PhoneHomeNeedsChat) -> Bool = { _ in false }
    var openMachines: (@MainActor () -> Void)?
    /// The button of a row of Ready to ship: its Ship sheet.
    var ship: @MainActor (PhoneDrawerRow) -> Void = { _ in }
    var reviewSources: [PhoneDrawerGroups] = []
    var viewReview: (@MainActor (PhoneHomeReview) -> Void)?
    var usageSource: (@MainActor (String) -> PhoneUsageSource?)?
    var measured: @MainActor ([String: PhoneToday.Spend]) -> Void = { _ in }
    var openSettings: @MainActor () -> Void = {}
    var interacted: @MainActor () -> Void = {}
}

struct PhoneHomeScreen: View {
    private struct Browser: Identifiable, Hashable {
        let page: PhoneAgentsPage
        var workingOnly = false
        var id: Self { self }
    }

    var values: PhoneHomeValues
    var connection: PhoneHomeConnection?
    var actions = PhoneHomeActions()
    var shown = true
    var approvalSource: LocalNotifier?
    var workspaceStart: PhoneHomeStart?
    var memoryModel: PhoneModel?
    var machineHealth: PhoneMachineHealth?
    var testAnswers: NeedsYouAnswers?
    var showTests: @MainActor () -> Bool = { false }
    @Environment(\.scenePhase) private var phase
    @State private var testVisit = UUID()
    @State private var response: String?
    @State private var browser: Browser?
    @State private var selectedAgent: PhoneAgentDetails.Target?
    @Environment(PhoneAgentControls.self) private var controls: PhoneAgentControls?
    @State private var showingActivity = false
    private enum Library: String, CaseIterable, Identifiable {
        case memory = "Memory", habits = "Habits", artifacts = "Artifacts"
        var id: Self { self }
    }
    @State private var library: Library?
    @Environment(\.phoneUsageMachine) private var usageMachine
    @State private var spending: [String: PhoneToday.Spend] = [:]

    @Environment(\.phoneDrawerMenu) private var menu
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let details = controls?.details(in: values) ?? PhoneAgentDetails()
        let clocks = PhoneModel.HostClock.activityClocks(in: actions.reviewSources) { memoryModel?.turnClock(on: $0) }
        let overview = PhoneHomeOverview(values, details: details, available: controls != nil && approvalSource != nil)
        let failures = PhoneHomeFailedStart.visible(in: values, details: details, controls: controls, available: available)
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                if workspaceStart != nil && connection == nil { header(includingTalk: true) }
                header(includingTalk: false)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: PhoneTheme.ChatsSheet.headHeight)
            if response == nil, let visit = tests, let id = visit.answers.confirmedTest(in: visit.model, homeVisit: visit.id) {
                NeedsYouResponse.testAnswer(visit.answers, id: id)
            } else if response == nil, let visit = tests, let id = visit.answers.confirmedChief(in: visit.model, homeVisit: visit.id) {
                NeedsYouResponse.chiefAnswer(visit.answers, id: id)
            } else {
                NeedsYouResponse(response: $response)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // The name of the place, as the drawer names it: a greeting said nothing of what the screen is.
                    dashboard
                    if let connection {
                        if values.machines.isEmpty {
                            TimelineView(.everyMinute) { context in
                                PhoneHomeOverviewHeader(date: context.date, active: nil)
                            }
                        }
                        connection
                    }
                    if connection == nil || !values.machines.isEmpty {
                        TimelineView(.everyMinute) { context in
                            // The timeline's minute boundary predates chats updated during this minute.
                            let now = Date()
                            let cards = values.continuations(at: now, clocks: clocks)
                            let summary = values.summary(includingAgents: values.waiting == nil || overview.active == 0,
                                                         reviewSources: actions.reviewSources)
                            VStack(alignment: .leading, spacing: 0) {
                                PhoneHomeOverviewHeader(date: context.date, active: overview.active) {
                                    guard available else { return }
                                    actions.interacted()
                                    guard approvalSource != nil, let controls,
                                          overview.canShowWorking(in: values, details: controls.details(in: values)) else {
                                        response = "Working agents have changed. Check the latest count."
                                        return
                                    }
                                    browser = Browser(page: .agents, workingOnly: true)
                                }
                                if !summary.isEmpty {
                                    Text(summary)
                                        .phoneFont(H.summarySize, lineHeight: 22)
                                        .foregroundStyle(C.soft)
                                        .padding(.top, 6)
                                }
                                waitingChats(clear: overview.clear && failures.isEmpty)
                                additionalFailures(details)
                                if let controls, !failures.isEmpty {
                                    heading("Couldn’t start")
                                    PhoneHomeFailedStarts(starts: failures, controls: controls) { agent in
                                        guard available else { return }
                                        inspect(agent, workingOnly: false)
                                    }
                                }
                                let listed = Set(values.shipping.map(\.id))
                                let working = values.working.filter { !listed.contains($0.id) }
                                if !working.isEmpty { section("Agents at work", rows: working, details: details) }
                                PhoneHomeWorkspaces(
                                    cards: cards, details: details, now: now, shown: shown, replies: continueReplies,
                                    clocks: clocks, open: actions.openAgent,
                                    openWorkspace: { workspace in
                                        guard available, let live = controls?.details(in: values).current(workspace),
                                              actions.openAgent(live.row, nil) else {
                                            response = "This workspace is no longer available."
                                            return
                                        }
                                    }, interacted: actions.interacted, inspect: { inspect($0, workingOnly: false) })
                                PhoneCommandCard()
                                talk
                                if let source = actions.usageSource {
                                    PhoneHomeUsage(
                                        machines: values.machines, shown: available,
                                        source: source, settings: {
                                            guard available else { return }
                                            actions.openSettings()
                                        }, spending: spending)
                                    .padding(.top, H.sectionTop)
                                }
                            }
                        }
                        if available, let machineHealth {
                            PhoneHomeRunning(machines: values.machines, link: machineHealth.detailsLink)
                        }
                        PhoneHomePipelineCard(pipeline: PhoneHomePipeline(values))
                        if !values.shipping.isEmpty { section("Ready to ship", rows: values.shipping, shipping: true) }
                        if !values.machines.isEmpty { machines(details) }
                        let hosts = actions.usageSource.flatMap {
                            PhoneToolActivity.hosts(values, shown: available, source: $0)
                        }
                        TimelineView(.everyMinute) { _ in
                            let now = Date()
                            VStack(alignment: .leading, spacing: 0) {
                                if let hosts {
                                    PhoneTodaySection(hosts: hosts, now: now, publish: {
                                        spending = $0
                                        actions.measured($0)
                                    })
                                        .padding(.top, H.sectionTop)
                                    if phase == .active, let memoryModel {
                                        if available {
                                            PhoneBranchLinesMenu(home: values, model: memoryModel, now: now)
                                        }
                                        PhoneProjectMergesMenu(home: values, model: memoryModel, now: now)
                                    }
                                }
                                heading(actions.usageSource == nil ? "Recent activity" : "Last 24 hours")
                                let activity = PhoneActivity(home: values, now: now, clocks: clocks)
                                PhoneActivityCard(activity: activity, toolHosts: hosts) {
                                    actions.interacted()
                                    showingActivity = true
                                }
                                if activity.count > 0 {
                                    heading("Recent")
                                    PhoneRecent(updates: activity.recent, now: now, open: actions.openAgent)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.bottom, H.sectionTop)
            }
            .scrollIndicators(.hidden)
            if let workspaceStart, connection == nil || !values.machines.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: H.gap) {
                        workspaceStart
                        talkShortcut("home.talk.footer")
                    }
                    workspaceStart
                }
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.vertical, PhoneTheme.NewWorkspace.footGap)
                .disabled(!available)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.bg.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.home")
        .tint(C.accent)
        .onChange(of: shown) { if !shown { library = nil } }
        .onChange(of: phase) { if phase != .active && library == .artifacts { library = nil } }
        .onChange(of: tests != nil) { if tests == nil { leaveTests() } }
        .onChange(of: tests.flatMap { $0.answers.staleChiefReceipt(in: $0.model) }) { _, id in
            if let id { testAnswers?.dismissChiefReceipt(id) }
        }
        .onDisappear { leaveTests() }
        .sheet(item: $library) { page in
            if let memoryModel, shown && library == page {
                switch page {
                case .memory:
                    PhoneMemorySheet(model: memoryModel, machines: values.machines, selectedID: usageMachine?.wrappedValue)
                case .habits:
                    PhoneHabitSheet(model: memoryModel, machines: values.machines, selectedID: usageMachine?.wrappedValue) {
                        shown && library == .habits
                    }
                case .artifacts:
                    PhoneHomeArtifacts(model: memoryModel, machines: values.machines, store: machineHealth) {
                        shown && library == .artifacts && browser == nil && !showingActivity
                    }
                }
            }
        }
        .onChange(of: selectedAgent.map { details.current($0) == nil }) {
            if let selectedAgent, details.current(selectedAgent) == nil { self.selectedAgent = nil }
        }
        .sheet(item: $browser) { visit in
            // The count opens the list without replacing the inspector remembered by Agents.
            PhoneAgentsScreen(home: values, page: visit.page, selection: visit.workingOnly ? nil : $selectedAgent,
                              open: actions.openAgent, openChief: shown ? actions.openChief : nil,
                              toolsModel: shown ? memoryModel : nil, reviewSources: shown ? actions.reviewSources : [],
                              clocks: shown ? clocks : [:],
                              filter: PhoneAgentsFilter(state: visit.workingOnly ? .working : nil))
        }
        .sheet(isPresented: $showingActivity) {
            TimelineView(.everyMinute) { _ in
                PhoneActivityList(activity: PhoneActivity(home: values, now: Date(), clocks: clocks), open: actions.openAgent)
            }
        }
    }

    private var available: Bool { shown && browser == nil && !showingActivity && library == nil }

    private var continueReplies: PhoneHomeReply? {
        guard let controls, let approvalSource, available, phase == .active else { return nil }
        let visit = testVisit
        let selection = selectedAgent
        return PhoneHomeReply(home: values, owners: actions.reviewSources, model: approvalSource.model,
                              controls: controls, interacted: actions.interacted) {
            available && phase == .active && testVisit == visit && selectedAgent == selection
                && (testAnswers == nil || showTests())
        }
    }

    private var tests: PhoneHomeTestVisit? {
        guard available, phase == .active, showTests(), let testAnswers, let approvalSource else { return nil }
        let id = testVisit
        let visible: @MainActor () -> Bool = {
            testVisit == id && available && phase == .active && showTests()
        }
        return PhoneHomeTestVisit(id: id, model: approvalSource.model, answers: testAnswers, visible: visible) { message in
            if visible() { response = message }
        }
    }

    private func leaveTests() {
        testAnswers?.dismissHomeTestReceipt(testVisit)
        if testAnswers?.chiefSubmission?.homeVisit == testVisit { testAnswers?.dismissChiefReceipt() }
        testVisit = UUID()
    }

    private func header(includingTalk: Bool) -> some View {
        HStack {
            if let menu {
                Button { menu() } label: {
                    ViewThatFits(in: .horizontal) {
                        Label("Workspaces", systemImage: "sidebar.left")
                            .font(.subheadline.weight(.medium))
                            .padding(.leading, H.gap)
                            .fixedSize()
                        Image(systemName: "sidebar.left")
                            .phoneFont(PhoneTheme.ChatsSheet.icon)
                    }
                    .foregroundStyle(C.text)
                    .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("Show workspaces")
                .accessibilityIdentifier("home.menu")
            }
            Spacer()
            ForEach(PhoneAgentsPage.allCases) { page in
                Button {
                    actions.interacted()
                    browser = Browser(page: page)
                } label: {
                    Text(page.rawValue)
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("home." + page.rawValue.lowercased())
            }
            if includingTalk { talkShortcut("home.talk.header") }
            PhoneCommandButton(id: "home.commands")
        }
    }

    var pageEntries: [PhoneHomePages.Entry] {
        var entries: [PhoneHomePages.Entry] = []
        if let open = actions.openNeedsYou {
            entries.append(.init(id: "needsYou", title: "Needs you", open: open))
        }
        for page in PhoneAgentsPage.allCases {
            entries.append(.init(id: page.rawValue.lowercased(), title: page.rawValue) { browser = Browser(page: page) })
        }
        if let open = actions.openMachines {
            entries.append(.init(id: "machines", title: "Machines", open: open))
        }
        entries.append(.init(id: "activity", title: "Activity") { showingActivity = true })
        if memoryModel != nil {
            for page in Library.allCases {
                entries.append(.init(id: page.rawValue.lowercased(), title: page.rawValue) { library = page })
            }
        }
        return entries
    }

    @ViewBuilder private var dashboard: some View {
        let title = Text("Today")
            .phoneFont(H.titleSize, .bold)
            .foregroundStyle(C.text)
            .accessibilityAddTraits(.isHeader)
        let pages = PhoneHomePages(entries: pageEntries, owner: memoryModel.map(ObjectIdentifier.init), available: {
            available && phase == .active && (testAnswers == nil || showTests())
        }, interacted: actions.interacted)
        let heading = ViewThatFits(in: .horizontal) {
            HStack(spacing: H.gap) { title.fixedSize(); pages.fixedSize() }
            VStack(alignment: .leading, spacing: 0) { title; pages }
        }
        if memoryModel != nil {
            let memory = libraryButton(.memory, "book.closed", "home.memory")
            let habits = libraryButton(.habits, "calendar", "home.habits")
            let artifacts = libraryButton(.artifacts, "square.stack.3d.up", "home.artifacts")
            let links = HStack(spacing: H.gap) { memory.fixedSize(); habits.fixedSize(); artifacts.fixedSize() }
            ViewThatFits(in: .horizontal) {
                HStack { title.fixedSize(); pages.fixedSize(); Spacer(); links }
                VStack(alignment: .leading, spacing: 0) {
                    heading
                    ViewThatFits(in: .horizontal) {
                        links
                        links.labelStyle(.titleOnly)
                        VStack(alignment: .leading, spacing: 0) { memory; habits; artifacts }
                    }
                }
            }
        } else {
            heading
        }
    }

    private func libraryButton(_ page: Library, _ symbol: String, _ id: String) -> some View {
        Button {
            guard available else { return }
            actions.interacted()
            library = page
        } label: {
            Label(page.rawValue, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(C.soft)
                .frame(minHeight: PhoneTheme.Metric.tap)
        }
        .disabled(!available)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private func waitingChats(clear: Bool) -> some View {
        let visible = available
        if let waiting = values.waiting, waiting.total > 0 {
            PhoneHomeNeedsHeader(count: waiting.total, counts: waiting.counts, open: actions.openNeedsYou ?? {})
        } else if clear {
            Text("Nothing waits on you.")
                .phoneFont(H.summarySize)
                .foregroundStyle(C.soft)
                .padding(.top, H.talkTop)
                .accessibilityIdentifier("home.needsYou.empty")
        } else if values.waiting == nil && values.needsYou > 0 {
            needs
        }
        if !values.attention.isEmpty {
            PhoneHomeNeedsChats(
                cards: values.attention, asks: values.waiting?.asks ?? [:],
                source: visible ? approvalSource : nil, report: { response = $0 }
            ) { card in
                visible && actions.current(card) && actions.openAgent(card.row, card.chatID)
            }
        }
        if let waiting = values.waiting, !waiting.items.isEmpty || waiting.more > 0 {
            PhoneHomeNeedsList(needs: waiting, expandInPlace: true, interacted: actions.interacted, tests: tests,
                               open: actions.openNeedsYou ?? {})
        }
    }

    @ViewBuilder private func additionalFailures(_ details: PhoneAgentDetails) -> some View {
        if let controls, let approvalSource, available, phase == .active, testAnswers == nil || showTests() {
            let items = PhoneHomeFailedTurns.hidden(in: values, details: details, model: approvalSource.model)
            if !items.isEmpty {
                let selection = selectedAgent
                let route = PhoneAgentApproval.Route(notifier: approvalSource) {
                    available && phase == .active && selectedAgent == selection && (testAnswers == nil || showTests())
                }
                PhoneHomeFailedTurns(items: items, home: values, controls: controls, route: route,
                                     interacted: actions.interacted) { inspect($0, workingOnly: false) }
            }
        }
    }

    private func openTalk() {
        guard available else { return }
        actions.talk()
    }

    private func talkShortcut(_ id: String) -> some View {
        Button(action: openTalk) {
            Image(systemName: "waveform")
                .phoneFont(H.talkIcon, .semibold)
                .foregroundStyle(values.talking ? C.add : C.accent)
                .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                .background(Circle().fill((values.talking ? C.add : C.accent).opacity(0.14)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(values.talking ? "Talking" : "Talk")
        .accessibilityHint(values.talking ? "Opens the talk" : "Starts a talk with your voice agent")
        .accessibilityIdentifier(id)
        .disabled(!available)
    }

    /// The voice agent, one tap from the first screen: as the Talk button of Ideas, or the talk that runs.
    private var talk: some View {
        let talking = values.talking
        return Button(action: openTalk) {
            HStack(spacing: H.gap) {
                Group {
                    if talking {
                        PhoneDot(color: C.add, size: H.talkDot, pulses: true)
                    } else {
                        Image(systemName: "waveform").phoneFont(H.talkIcon, .semibold)
                    }
                }
                .frame(width: H.talkCircle, height: H.talkCircle)
                .background(Circle().fill(talking ? C.add.opacity(0.14) : C.bg.opacity(0.2)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(talking ? "Talking" : "Talk").phoneFont(H.talkSize, .semibold)
                    Text(talking ? "Open the talk" : "Ask about your agents, or say an idea")
                        .phoneFont(H.detailSize)
                        .opacity(talking ? 1 : 0.85)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").phoneFont(13, .semibold).opacity(0.7)
            }
            .foregroundStyle(talking ? C.text : C.bg)
            .padding(.horizontal, H.gap + 2)
            .padding(.vertical, H.gap)
            .frame(minHeight: H.talkHeight)
            .background(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).fill(talking ? C.surface : C.accent))
            .overlay {
                if talking { RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).stroke(C.lineStrong) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .padding(.top, H.talkTop)
        .accessibilityLabel(talking ? "Talking" : "Talk")
        .accessibilityHint(talking ? "Opens the talk" : "Starts a talk with your voice agent")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("home.talk")
        .disabled(!available)
    }

    private var needs: some View {
        Button(action: actions.openNeedsYou ?? {}) {
            HStack(spacing: H.gap) {
                Image(systemName: "hand.raised.fill")
                    .phoneFont(18)
                    .foregroundStyle(C.orange)
                    .frame(width: H.needsSize, height: H.needsSize)
                    .background(Circle().fill(C.orange.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(values.needsYou == 1 ? "1 thing needs you" : "\(values.needsYou) things need you")
                        .phoneFont(H.rowSize, .semibold)
                        .foregroundStyle(C.text)
                    Text("Approve, answer or go on").phoneFont(H.detailSize).foregroundStyle(C.soft)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").phoneFont(13, .semibold).foregroundStyle(C.faint)
            }
            .padding(H.gap + 2)
            .background(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).stroke(C.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .padding(.top, H.sectionTop)
        .accessibilityIdentifier("home.needsYou")
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .phoneFont(H.sectionSize, .semibold)
            .foregroundStyle(C.text)
            .padding(.top, H.sectionTop)
            .padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }

    private func inspect(_ agent: PhoneAgentDetails.Agent, workingOnly: Bool = true) {
        guard shown, browser == nil, !showingActivity else { return }
        actions.interacted()
        guard let current = controls?.details(in: values).current(agent.target), !workingOnly || current.isWorking else {
            response = "This agent is no longer available."
            return
        }
        selectedAgent = current.target
        browser = Browser(page: .agents)
    }

    private func section(_ title: String, rows: [PhoneDrawerRow], shipping: Bool = false, details: PhoneAgentDetails? = nil) -> some View {
        let stack = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        return VStack(alignment: .leading, spacing: 0) {
            heading(title)
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    let review = shipping ? PhoneHomeReview(row, in: actions.reviewSources) : nil
                    stack {
                        Button {
                            guard available else { return }
                            if let open = actions.open {
                                open(row)
                            } else if !actions.openAgent(row, nil) {
                                response = "This workspace is no longer available."
                            }
                        } label: {
                            HStack(spacing: H.gap) {
                                PhoneProjectBadge(face: row.face, size: H.project, state: row.workspace.state)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: row.workspace.name).phoneFont(H.rowSize, .medium).foregroundStyle(C.text)
                                        .lineLimit(shipping ? 2 : 1)
                                    let stage = row.stage.flatMap(PhoneStageChip.word) ?? row.workspace.detail
                                    let number = row.stage == .inReview ? review?.number
                                        : (values.shippingTargets == nil || values.canShip(row) ? row.menu?.pull : nil)
                                    let pull = shipping ? number.map { "PR #\($0)" } : nil
                                    let changes = shipping ? values.shippingChanges(row, review: review) : nil
                                    Text(verbatim: [stage, pull, changes].compactMap { $0 }.joined(separator: " · "))
                                        .phoneFont(H.detailSize)
                                        .foregroundStyle(row.stage == .readyToMerge ? C.accent : C.soft)
                                        .lineLimit(shipping ? nil : 1)
                                    if review?.checksPending == true {
                                        HStack(spacing: PhoneTheme.Drawer.sectionBottom) {
                                            ProgressView().controlSize(.mini).tint(C.soft).accessibilityHidden(true)
                                            Text("Checks pending").phoneFont(H.detailSize).foregroundStyle(C.soft)
                                        }
                                    }
                                    if shipping && values.machines.count > 1 {
                                        Text(verbatim: row.workspace.machine.name)
                                            .phoneFont(H.detailSize).foregroundStyle(C.soft)
                                    }
                                }
                                .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                if !shipping {
                                    Text(row.workspace.age).phoneFont(12.5).monospacedDigit().foregroundStyle(C.faint)
                                }
                            }
                            .padding(.leading, H.gap + 2)
                            .padding(.trailing, shipping ? 8 : H.gap + 2)
                            .padding(.vertical, shipping ? H.gap : 0)
                            .frame(minHeight: H.rowHeight)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PhonePlainStyle())
                        .accessibilityIdentifier("home.row.\(row.id)")
                        // Beside the row's button, not in it: a tap on it opens the Ship sheet, not the chat.
                        if shipping && values.canShip(row), let word = Self.shipWord(row.stage) {
                            shipButton(row, word: word) {
                                guard available else { return }
                                actions.ship(row)
                            }
                        } else if let review, review.available, let view = actions.viewReview {
                            shipButton(row, word: "View", review: review.number) {
                                guard available else { return }
                                view(review)
                            }
                        }
                        if let details {
                            PhoneAgentDetailButton(agents: details.agents(row).filter(\.isWorking),
                                                   id: "working." + row.id, context: row.workspace.name, choose: { inspect($0) })
                                .padding(.horizontal, H.gap)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if row.id != rows.last?.id { Rectangle().fill(C.line).frame(height: 1).padding(.leading, H.gap * 2 + H.project) }
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).stroke(C.line))
        }
    }

    /// The design's `ShipList`: the next step of a workspace that is ready, beside its row. Create PR and Merge both
    /// open its Ship sheet, where the PR is made or the merge confirmed.
    static func shipWord(_ stage: BNWorkspaceStage?) -> String? {
        switch stage {
        case .readyForPr?: "Create PR"
        case .readyToMerge?: "Merge"
        default: nil
        }
    }

    private func shipButton(_ row: PhoneDrawerRow, word: String, review: UInt32? = nil,
                            open: @escaping @MainActor () -> Void) -> some View {
        let merge = row.stage == .readyToMerge
        let machine = values.machines.count > 1 || review != nil ? ", " + row.workspace.machine.name : ""
        let title = review.map { "View review, pull request \($0)" } ?? word
        return Button { open() } label: {
            Text(word)
                .phoneFont(13.5, .semibold)
                .foregroundStyle(merge ? Color.white : C.text)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(Capsule().fill(merge ? C.accent : C.hover))
                .tapTarget(height: 32)
        }
        .buttonStyle(PhonePlainStyle())
        .fixedSize()
        .frame(minHeight: textSize.isAccessibilitySize ? PhoneTheme.Metric.tap : nil)
        .padding(.bottom, textSize.isAccessibilitySize ? H.gap : 0)
        .padding(.trailing, H.gap)
        .accessibilityLabel("\(title), \(row.workspace.name)\(machine)")
        .accessibilityIdentifier(review == nil ? "home.ship.\(row.id)" : "home.review.\(row.id)")
    }

    private func machines(_ details: PhoneAgentDetails) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Machines")
            Button(action: actions.openMachines ?? {}) {
                VStack(spacing: 0) {
                    ForEach(values.machines) { row in
                        HStack(spacing: H.gap) {
                            Circle().fill(row.link == .connected ? row.machine.color : C.faint).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                                Text(verbatim: row.machine.name).phoneFont(H.rowSize, .medium).foregroundStyle(C.text)
                                Text(verbatim: values.machineSummary(row))
                                    .phoneFont(H.detailSize)
                                    .foregroundStyle(C.soft)
                                if shown, let machineHealth {
                                    PhoneMachineMeters(mac: row, store: machineHealth)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, H.gap)
                        }
                        .padding(.horizontal, H.gap + 2)
                        .frame(minHeight: 48)
                    }
                }
                .background(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).fill(C.surface))
                .overlay(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).stroke(C.line))
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityIdentifier("home.machines")
            ForEach(values.machines) { row in
                if let agents = details.working[row.recordID], let first = agents.first {
                    PhoneAgentDetailButton(agents: agents, id: "machine." + row.recordID, context: first.machine,
                                           title: "\(first.machine) · Open in Agents", choose: { inspect($0) })
                }
            }
        }
    }
}
