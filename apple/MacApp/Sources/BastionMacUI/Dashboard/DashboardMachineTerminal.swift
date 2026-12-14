import AppKit
import BastionKit
import SwiftUI

/// The host can list a shell before or after answering open_terminal. Neither
/// alone is permission to move the keyboard or leave the selected workspace.
@MainActor
final class DashboardMachineTerminal: ObservableObject {
    private struct Target: Equatable {
        let record: HostRecord
        let welcome: String
        let connection: ObjectIdentifier
        let snapshot: UInt32
        let forward: Int
    }

    private struct Place: Equatable {
        let workspace: String?
        let host: String?
        let selectedHost: String?
        let chat: ShownChat?
        let terminal: String?
        let home: Bool
    }

    private final class Opening {
        let target: Target
        let place: Place
        let known: Set<String>
        var removed = Set<String>()
        let generation: Int
        var reply: BNTerminalInfo?
        var left = false
        var resolving = false

        init(_ target: Target, place: Place, known: Set<String>, generation: Int) {
            self.target = target
            self.place = place
            self.known = known
            self.generation = generation
        }
    }

    private weak var app: AppModel?
    private weak var source: DashboardMachinesSource?
    private var selected: String?
    private var target: Target?
    private(set) var visit = UUID()
    private var opening: Opening?
    private var keyboardWatch: NSKeyValueObservation?
    // A shell that arrived late remains selectable. It must not be the
    // automatic first tab while the user is doing something else.
    private var background: [String: ObjectIdentifier] = [:]
    @Published private var generation: Int?
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    var waiting: Bool { opening?.reply != nil && opening?.resolving == false }

    func canOpen(_ id: String) -> Bool {
        !busy && selected == id && target?.record.id == id && generation != nil
    }

    func show(_ id: String, from source: DashboardMachinesSource) {
        guard let app = source.app, app.work.machineTerminal === self else { return }
        if self.app == nil {
            self.app = app
            app.followChanges { [weak self] in self?.refresh() }
        }
        if self.source !== source || selected != id {
            leave()
            message = nil
        }
        self.source = source
        selected = id
        refresh()
    }

    func leave() {
        interruptFocus()
        selected = nil
        target = nil
        generation = nil
    }

    func interruptFocus() {
        guard let action = opening else { return }
        action.left = true
        if action.reply != nil { leaveInBackground(action) }
    }

    func stopWaiting(visit: UUID) {
        guard self.visit == visit, waiting, let action = opening else { return }
        leaveInBackground(action)
    }

    private func leaveInBackground(_ action: Opening) {
        guard let reply = action.reply else { return }
        background[reply.terminalID] = action.target.connection
        finish(action, "The host reported a new terminal. Look for it outside your workspaces.")
    }

    func removed(_ terminalID: String, hostID: String, connection: Connection) {
        let link = ObjectIdentifier(connection)
        if background[terminalID] == link { background[terminalID] = nil }
        guard let action = opening, action.target.record.id == hostID, action.target.connection == link else { return }
        if action.reply?.terminalID == terminalID {
            finish(action, "The terminal closed before it could be shown.")
        } else if action.reply == nil {
            // A removal can overtake the answer to open_terminal.
            action.removed.insert(terminalID)
        }
    }

    private func live() -> Target? {
        guard let app, !app.stopping, let selected, let source, let model = source.owner,
              !model.isFixture, model.page == .machines, model.registeredApp() === app,
              let host = source.verifiedHost(selected), host.features.contains("terminals"),
              let snapshot = host.state.epoch else { return nil }
        return Target(record: host.record, welcome: host.welcomeHostID, connection: ObjectIdentifier(host.connection),
                      snapshot: snapshot, forward: model.forward)
    }

    private func place(_ app: AppModel) -> Place? {
        guard let controller = (app.host as? DockAppHost)?.controller,
              let dashboard = controller.dashboard, dashboard.model === source?.owner,
              dashboard.isInHome || dashboard.isInFront, !app.anySheetOpen(), !controller.root.hasSheet,
              !controller.palette.isOpen, controller.window?.attachedSheet == nil, NSApp.modalWindow == nil,
              controller.dock.draggedPanel == nil, controller.dock.renaming == nil else { return nil }
        return Place(workspace: app.work.selectedWorkspaceID, host: app.work.currentHostID,
                     selectedHost: app.work.selected?.hostID, chat: app.chat.shown,
                     terminal: app.selectedTerminalID, home: dashboard.isInHome)
    }

    private func refresh() {
        guard let app else { return }
        if !background.isEmpty {
            background = background.filter { id, link in
                app.selectedTerminalID != id && app.hosts.values.contains { ObjectIdentifier($0.connection) == link }
            }
        }
        let current = live()
        if target != current {
            target = current
            visit = UUID()
            generation = nil
            if let current, let connection = app.hosts[current.record.id]?.connection {
                Task { [weak self] in
                    let ready = await connection.chatActionGeneration
                    guard let self, target == current, live() == current else { return }
                    generation = ready
                }
            }
        }
        guard let action = opening else { return }
        if current != action.target || place(app) != action.place { action.left = true }
        guard let reply = action.reply, !action.resolving else { return }
        let id = action.target.record.id
        guard let host = app.hosts[id], ObjectIdentifier(host.connection) == action.target.connection,
              host.connectionState == .ready, host.state.epoch == action.target.snapshot else {
            return finish(action, Self.unknown)
        }
        if action.left { return leaveInBackground(action) }
        guard matches(reply, on: host, in: app) else {
            if app.hosts.values.contains(where: { $0.state.terminals.contains { $0.id == reply.terminalID } }) {
                finish(action, Self.unknown)
            }
            return
        }
        action.resolving = true
        let connection = host.connection
        Task { [weak self] in
            let ready = await connection.chatActionGeneration
            guard let self, opening === action else { return }
            guard ready == action.generation, let current = app.hosts[id], current.connection === connection,
                  matches(reply, on: current, in: app) else { return finish(action, Self.unknown) }
            guard !action.left, live() == action.target, place(app) == action.place else {
                return leaveInBackground(action)
            }
            finish(action, nil)
            (app.host as? DockAppHost)?.controller.home.leave(restoringKeyboard: false)
            app.work.showMachineTerminal(reply.terminalID, onHost: id)
        }
    }

    private func matches(_ reply: BNTerminalInfo, on host: AppModel.Host, in app: AppModel) -> Bool {
        let rows = app.hosts.values.flatMap(\.state.terminals).filter { $0.id == reply.terminalID }
        guard rows.count == 1, let row = rows.first, host.state.terminals.contains(row) else { return false }
        // Title and grid dimensions can change during the handshake.
        return row.state == .running && row.createdMs == reply.createdMs && row.epoch == reply.epoch &&
            row.workspaceID.isEmpty && row.name.isEmpty && row.folder.isEmpty && row.restarts == 0
    }

    /// The app normally focuses the first tab automatically. Hold only new,
    /// unnamed shells from this host until the two signals have met.
    func awaiting(_ tab: TerminalTab, on host: AppModel.Host?) -> Bool {
        guard let host else { return false }
        if background[tab.id] == ObjectIdentifier(host.connection) { return true }
        guard let action = opening, tab.hostID == action.target.record.id,
              ObjectIdentifier(host.connection) == action.target.connection, !action.known.contains(tab.id),
              action.reply == nil || action.reply?.terminalID == tab.id,
              let row = host.state.terminals.first(where: { $0.id == tab.id }) else { return false }
        return row.workspaceID.isEmpty && row.name.isEmpty && row.folder.isEmpty
    }

    func open(_ id: String, visit: UUID) {
        guard self.visit == visit, canOpen(id), let generation, let app, let target, live() == target,
              let place = place(app), let connection = app.hosts[id]?.connection else { return }
        let known = Set(app.hosts.values.flatMap(\.state.terminals).map(\.id))
        let action = Opening(target, place: place, known: known, generation: generation)
        opening = action
        self.visit = UUID()
        busy = true
        message = nil
        Task { [weak self] in
            guard let self, opening === action else { return }
            guard !action.left, live() == target, self.place(app) == place else {
                return finish(action, "The selection changed before the terminal could open.")
            }
            keyboardWatch = app.host.window?.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.interruptFocus() }
            }
            do {
                let info = try await connection.openMachineTerminal(generation: generation)
                if action.removed.contains(info.terminalID) {
                    return finish(action, "The terminal closed before it could be shown.")
                }
                guard !known.contains(info.terminalID) else { return finish(action, Self.unknown) }
                action.reply = info
                message = "Waiting for the terminal list."
                refresh()
            } catch let error as CommandError where error.code != .internal {
                finish(action, "The host refused to open a terminal (\(error.code)).")
            } catch {
                finish(action, Self.unknown)
            }
        }
    }

    private static let unknown = "Opening could not be confirmed. Check the machine’s terminals before trying again."

    private func finish(_ action: Opening, _ text: String?) {
        guard opening === action else { return }
        keyboardWatch = nil
        opening = nil
        busy = false
        message = selected == action.target.record.id ? text : nil
    }
}

struct DashboardMachineTerminalButton: View {
    let machine: DashboardMachine
    let look: DashboardLook
    let source: DashboardMachinesSource
    @ObservedObject var action: DashboardMachineTerminal

    var body: some View {
        let active = action.canOpen(machine.id)
        let visit = action.visit
        VStack(alignment: .leading, spacing: 4) {
            DashboardSmallButton(title: action.busy ? "Opening…" : "Open a terminal", look: look) {
                action.open(machine.id, visit: visit)
            }
            .disabled(!active)
            .opacity(active ? 1 : 0.6)
            .accessibilityLabel("Open a terminal on \(machine.name)")
            .accessibilityIdentifier("dashboard.machines.terminal")
            .help("Open a shell in the home folder on \(machine.name)")
            if let message = action.message ?? reason {
                Text(message)
                    .font(look.ui(DashboardMetrics.smallFont))
                    .foregroundStyle(look.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dashboard.machines.terminal.status")
            }
            if action.waiting {
                Button("Stop waiting") { action.stopWaiting(visit: visit) }
                    .buttonStyle(.plain)
                    .foregroundStyle(look.accent)
                    .accessibilityHint("Leave the terminal running without changing tabs")
            }
        }
        .task(id: machine.id) {
            // The page starts watching its feed when its parent appears.
            await Task.yield()
            guard !Task.isCancelled else { return }
            action.show(machine.id, from: source)
        }
        .onDisappear { action.leave() }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in action.interruptFocus() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willBeginSheetNotification)) { _ in action.interruptFocus() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in action.interruptFocus() }
    }

    private var reason: String? {
        if action.busy || action.canOpen(machine.id) { return nil }
        if machine.state.tone != .ok { return "Connect to open a terminal." }
        return "Terminal access is unavailable."
    }
}
