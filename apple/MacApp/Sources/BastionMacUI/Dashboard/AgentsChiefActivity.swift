import AppKit
import BastionKit
import Combine
import SwiftUI

/// One Mac has one Chief workspace. Its summary can outlive a thread's cursor,
/// but a recorded tool inspection belongs to exactly one thread at one cursor.
struct AgentsChiefActivity: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let machine: AgentsChief.Machine
    let updates: ObservableObjectPublisher

    private struct Source: Equatable {
        let visit: AgentsChief.Visit
        let mac: LiveMachineTarget
        let generation: Int
        let epoch: UInt32
        let projectID: String
        let projectCreated: UInt64
        let workspaceID: String
        let created: UInt64
        let day: Date
        let zone: TimeZone
        let revision: UUID
    }

    private struct Read {
        let id = UUID()
        let source: Source
        let generation: Int
        let thread: AgentsChief.Thread?
    }

    @State private var revision = UUID()
    @State private var ready: (source: Source, generation: Int)?
    @State private var request: Read?
    @State private var totals: ChiefActivity?
    @State private var calls: RecentToolHistory?
    @State private var failure: String?
    @State private var visible = false
    @State private var background = false

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.timeZone = model.timeZone
        return calendar
    }

    private func source(_ machine: AgentsChief.Machine) -> Source? {
        guard !background, let visit = AgentsChief.Visit(model, link: link),
              let first = machine.threads.first?.target, let app = model.registeredApp(),
              app.dashboardGeneration(machine.id) == machine.generation, app.hosts[machine.id]?.state.epoch == machine.epoch,
              let mac = LiveMachineTarget.resolve(machine.id, in: app),
              mac.record == machine.record, machine.welcome.elementsEqual(mac.welcome.utf8),
              ObjectIdentifier(mac.connection) == first.connection, let chat = link.chat,
              ObjectIdentifier(chat) == first.controller else { return nil }
        return Source(visit: visit, mac: mac, generation: machine.generation, epoch: machine.epoch,
                      projectID: first.project.projectID, projectCreated: first.projectCreated,
                      workspaceID: first.shown.workspaceID, created: first.workspaceCreated,
                      day: calendar.startOfDay(for: model.clock()), zone: model.timeZone, revision: revision)
    }

    private func current(_ key: Source, thread: AgentsChief.Thread?, hitTest: Bool) -> Bool {
        guard visible, !background, let board = model.owner?.dashboard,
              !hitTest || !PageCover.isCovered(board.view) else { return false }
        for state in [model.chief, AgentsChief.read(model.state, in: model)] {
            guard let machine = state.machines.first(where: { $0.id == key.mac.record.id }),
                  source(machine) == key else { return false }
            if let thread, !machine.threads.contains(thread) || thread.through == nil { return false }
        }
        return true
    }

    var body: some View {
        let key = source(machine)
        let visit = AgentsChief.Visit(model, link: link)
        VStack(alignment: .leading, spacing: DashboardAgentsMetrics.cardGap) {
            controls(nil, key: key)
            ForEach(machine.threads) { thread in
                AgentsChiefThread(model: model, machine: machine, thread: thread, visit: visit)
                if thread.through != nil { controls(thread, key: key) }
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false; retire() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            background = true
            retire()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in background = false }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMoveNotification)) { note in
            if (note.object as? NSWindow) === model.owner?.dashboard?.presentationWindow { retire() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { note in
            if (note.object as? NSWindow) === model.owner?.dashboard?.presentationWindow { retire() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in retire() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in retire() }
        .onReceive(updates) {
            if let ready, !current(ready.source, thread: request?.thread, hitTest: false) { retire() }
        }
        .onChange(of: machine) {
            if let thread = request?.thread, !machine.threads.contains(thread) { clearRead() }
        }
        .task(id: key) {
            clear()
            // Only local connection readiness. A query requires a button press.
            guard let key, let generation = await key.mac.connection.chatActionGeneration,
                  !Task.isCancelled, source(machine) == key else { return }
            ready = (key, generation)
        }
        .task(id: request?.id) { [request] in
            if let request { await load(request) }
        }
    }

    @ViewBuilder private func controls(_ thread: AgentsChief.Thread?, key: Source?) -> some View {
        if let key, let ready, ready.source == key {
            let selected = request != nil && request?.thread == thread
            let displayed = request?.id
            let busy = request != nil && calls == nil && failure == nil
            let subject = thread == nil ? "today’s activity" : "recent calls"
            let id = thread.map { "calls.\($0.id)" } ?? "today.\(machine.id)"
            if selected, let calls {
                if calls.hasEarlierEvents { Text("Earlier events aren’t included.") }
                if calls.calls.isEmpty {
                    Text("No finished calls in the latest recorded events.")
                        .accessibilityIdentifier("dashboard.agents.chief.empty")
                    DashboardSmallButton(title: "Dismiss", look: model.look) {
                        if request?.id == displayed { clearRead() }
                    }
                } else {
                    AgentsToolCalls(model: model, kind: .other("Recent calls"), calls: calls.calls, recorded: true) {
                        if request?.id == displayed { clearRead() }
                    }
                    .id(displayed)
                }
            } else {
                let title = selected && busy ? "Checking \(subject)…" : selected ? "Retry \(subject)" : "Check \(subject)"
                DashboardSmallButton(title: title, look: model.look) {
                    guard request?.id == displayed, self.ready?.source == key, self.ready?.generation == ready.generation,
                          request == nil || self.calls != nil || failure != nil,
                          current(key, thread: thread, hitTest: true) else { return }
                    clearRead()
                    if thread == nil { totals = nil }
                    request = Read(source: key, generation: ready.generation, thread: thread)
                }
                .disabled(busy)
                .accessibilityLabel("\(title) · \(thread?.title ?? machine.name)")
                .accessibilityIdentifier("dashboard.agents.chief.\(id)")
                if selected, let failure {
                    Text(verbatim: failure).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("dashboard.agents.chief.failure")
                }
            }
            if thread == nil, let totals, totals.isCurrent(now: model.clock(), calendar: calendar) {
                Text(verbatim: totals.summary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dashboard.agents.chief.summary.\(machine.id)")
            }
        }
    }

    private func clearRead() {
        request = nil
        calls = nil
        failure = nil
    }

    private func clear() {
        ready = nil
        totals = nil
        clearRead()
    }

    private func retire() {
        clear()
        revision = UUID()
    }

    private func load(_ read: Read) async {
        let key = read.source
        let mac = key.mac
        func verified() async -> Bool {
            let generation = await mac.connection.chatActionGeneration
            guard !Task.isCancelled, request?.id == read.id else { return false }
            guard generation == read.generation, ready?.source == key, current(key, thread: read.thread, hitTest: true)
            else { retire(); return false }
            return true
        }
        guard await verified() else { return }
        do {
            if let thread = read.thread {
                guard let chat = link.chat?.record(of: thread.target.shown), thread.target.matches(chat),
                      chat.nativeSessionID.utf8.elementsEqual(thread.session), chat.lastSeq == thread.through else { return retire() }
                let history = try await mac.connection.recentToolHistory(chat, generation: read.generation, expectedHostID: mac.welcome)
                guard await verified() else { return }
                calls = history
            } else {
                let report = try await ChiefActivity.read(on: mac.connection, workspaceID: key.workspaceID, createdMs: key.created,
                                                          generation: read.generation, expectedHostID: mac.welcome,
                                                          now: model.clock(), calendar: calendar)
                guard await verified() else { return }
                clearRead()
                if report.isCurrent(now: model.clock(), calendar: calendar) { totals = report }
            }
        } catch {
            guard await verified() else { return }
            let subject = read.thread == nil ? "activity" : "recent calls"
            failure = (error as? CommandError)?.code == .invalidArgument
                ? "This Mac does not support \(subject)." : "This Mac could not verify \(subject)."
        }
    }
}
