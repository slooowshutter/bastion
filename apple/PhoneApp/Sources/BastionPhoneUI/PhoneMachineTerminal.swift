import BastionKit
import SwiftUI
import os

/// This object survives SwiftUI rebuilding the sheet. Old controls keep their
/// original token and cannot open another terminal after a visit ends.
@MainActor @Observable
final class PhoneMachineTerminalOwner {
    private(set) var active = false
    private(set) var ticket = UUID()
    private(set) var session: PhoneMachineTerminal?

    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        ticket = UUID()
        if !active { session?.end() }
    }

    @discardableResult
    func open(_ mac: PhoneMachineRow, in model: PhoneModel, health: PhoneMachineHealth,
              target: PhoneMachineHealth.LoadTarget, ticket: UUID) -> PhoneMachineTerminal? {
        guard active, self.ticket == ticket, session == nil,
              let next = PhoneMachineTerminal(mac, in: model, health: health, target: target, owner: self) else { return nil }
        self.ticket = UUID()
        session = next
        return next
    }

    func back(from current: PhoneMachineTerminal) {
        guard session === current else { return }
        ticket = UUID()
        current.end()
        session = nil
    }
}

/// A visit to one Mac's home terminal. This is separate from the workspace
/// terminal watch, which follows its record across reconnects.
@MainActor @Observable
final class PhoneMachineTerminal {
    let mac: PhoneMachineRow
    let visit = UUID()
    private weak var owner: PhoneMachineTerminalOwner?
    private let model: PhoneModel
    private let health: PhoneMachineHealth
    private let target: PhoneMachineHealth.LoadTarget
    private let connection: Connection
    private let known: Set<String>
    private var removed = Set<String>()
    private var reply: BNTerminalInfo?
    private var task: Task<Void, Never>?
    private var keys: ConnectionQueue?
    private var sizes: ConnectionQueue?
    private var subscribed = false
    private var surface: PhoneTerminalModel?
    private(set) var problem: String?
    private(set) var status = "Opening a terminal…"

    static func target(_ mac: PhoneMachineRow, in model: PhoneModel, health: PhoneMachineHealth) -> PhoneMachineHealth.LoadTarget? {
        guard model.terminal == nil, model.machineTerminal == nil,
              let owner = health.loadTarget(mac), let link = model.connection(ofRecord: mac.recordID),
              ObjectIdentifier(link) == owner.link.source.connection,
              model.hosts.contains(where: { $0.id == mac.recordID && $0.machineTerminalAvailable }) else { return nil }
        return owner
    }

    fileprivate init?(_ mac: PhoneMachineRow, in model: PhoneModel, health: PhoneMachineHealth,
                      target: PhoneMachineHealth.LoadTarget, owner: PhoneMachineTerminalOwner) {
        guard Self.target(mac, in: model, health: health) == target,
              let connection = model.connection(ofRecord: mac.recordID) else { return nil }
        self.owner = owner
        self.model = model
        self.health = health
        self.mac = mac
        self.target = target
        self.connection = connection
        known = Set(model.hosts.flatMap(\.host.terminals).map(\.id))
        model.machineTerminal = self
        task = Task { [weak self] in
            guard let self else { return }
            await open()
        }
    }

    var current: Bool {
        problem == nil && owner?.active == true && owner?.session === self &&
            model.machineTerminal === self && model.terminal == nil &&
            model.connection(ofRecord: mac.recordID) === connection &&
            health.loadTarget(mac) == target &&
            model.hosts.contains { $0.id == mac.recordID && $0.machineTerminalAvailable }
    }

    private func open() async {
        guard current, !Task.isCancelled else { return end() }
        let source = target.link.source
        do {
            let info = try await connection.openMachineTerminal(
                generation: target.link.commandGeneration, expectedHostID: source.hostID)
            guard !Task.isCancelled, current, !known.contains(info.terminalID) else { return end() }
            guard !removed.contains(info.terminalID) else { return end("The new terminal closed.") }
            reply = info
            status = "Waiting for this Mac to list the terminal…"
            refresh()
        } catch let error as CommandError where error.code != .internal {
            failure(error, "The Mac refused to open a terminal.")
        } catch {
            failure(error)
        }
    }

    private func failure(_ error: Error, _ message: String? = nil) {
        guard current else { return end() }
        Logger(subsystem: "com.marclamy.bastion", category: "machine-terminal")
            .error("Terminal action failed: \(String(describing: error), privacy: .private)")
        if let message { end(message) } else { end() }
    }

    /// The host stream and the command reply can arrive in either order. The
    /// shell may set its title and another device may change its grid size.
    private func matches(_ info: BNTerminalInfo) -> Bool {
        let rows = model.hosts.flatMap(\.host.terminals).filter { $0.id == info.terminalID }
        guard rows.count == 1, let row = rows.first,
              model.hosts.first(where: { $0.id == mac.recordID })?.host.terminals.contains(row) == true else { return false }
        return row.createdMs == info.createdMs && row.epoch == info.epoch && row.state == .running &&
            row.workspaceID.isEmpty && row.folder.isEmpty && row.name.isEmpty && row.restarts == 0
    }

    private func refresh() {
        guard current else { return end() }
        guard let info = reply else { return }
        guard !removed.contains(info.terminalID) else { return end("The terminal closed.") }
        guard matches(info) else {
            if surface != nil || model.hosts.contains(where: { $0.host.terminals.contains { $0.id == info.terminalID } }) {
                end()
            }
            return
        }
        guard surface == nil else { return }
        status = "Waiting for the terminal screen…"
        surface = PhoneTerminalModel(terminalID: info.terminalID, surface: model.makeTerminalSurface()) { [weak self] call in
            if case .resize = call { self?.sizes?.send(call) }
            else { self?.keys?.send(call) }
        }
        let source = target.link.source
        task = Task { [weak self, connection, visit] in
            guard let self else { return }
            guard current, !Task.isCancelled, matches(info) else { return end() }
            do {
                try await connection.watchMachineTerminal(
                    info, generation: target.link.commandGeneration, expectedHostID: source.hostID, visit: visit)
                guard !Task.isCancelled, current, matches(info) else {
                    await connection.unwatchMachineTerminal(info.terminalID, visit: visit)
                    end()
                    return
                }
                // A slow fit response must not delay typed keys. Both lanes
                // preserve order and re-check the owner as each call leaves.
                keys = ConnectionQueue(connection: connection) { [weak self] call in await self?.send(call) }
                sizes = ConnectionQueue(connection: connection) { [weak self] call in await self?.send(call) }
                subscribed = true
            } catch {
                failure(error, "Couldn’t attach to the new terminal. It may still be open on the Mac.")
            }
        }
    }

    func receive(_ event: ConnectionEvent, recordID: String, on link: Connection) {
        guard current else { return end() }
        guard connection === link, recordID == mac.recordID else {
            if case .host = event { refresh() }
            return
        }
        if case .host(let message) = event {
            if case .hostEvent(let change)? = message.body, case .terminalRemoved(let gone)? = change.event,
               reply == nil || reply?.terminalID == gone.terminalID {
                removed.insert(gone.terminalID)
            }
            refresh()
            surface?.receive(message)
            return
        }
        guard let info = reply, let surface, matches(info) else { return }
        switch event {
        case .terminalStreamFailed(let id, _, _) where id == info.terminalID:
            end("The terminal connection ended. The terminal may still be open on the Mac.")
        case .terminalClosed(let id) where id == info.terminalID:
            end("The terminal closed.")
        case .notice(let id, _) where id != info.terminalID: break
        default: surface.receive(event)
        }
    }

    var terminal: PhoneTerminalModel? {
        guard subscribed, current, let info = reply, matches(info), let surface, surface.size != nil else { return nil }
        return surface
    }

    private func send(_ call: ConnectionCall) async {
        guard let terminal, !terminal.closed else { return }
        do {
            switch call {
            case .input(let bytes, let id) where id == terminal.terminalID:
                try await connection.sendMachineTerminalInput(bytes, to: id, visit: visit)
            case .resize(let id, let cols, let rows) where id == terminal.terminalID:
                var resize = BNResizeTerminal()
                resize.terminalID = id
                resize.cols = UInt32(clamping: cols)
                resize.rows = UInt32(clamping: rows)
                try await connection.resizeMachineTerminal(resize, visit: visit)
            default: break
            }
        } catch {
            failure(error, "Couldn’t confirm the terminal action. Check the Mac before trying again.")
        }
    }

    func end(_ reason: String = "The Mac may have opened a terminal. Check the Mac before trying again.") {
        guard model.machineTerminal === self else { return }
        model.machineTerminal = nil
        problem = reason
        task?.cancel()
        task = nil
        keys?.finish()
        sizes?.finish()
        keys = nil
        sizes = nil
        surface = nil
        if let info = reply {
            Task { [connection, visit] in await connection.unwatchMachineTerminal(info.terminalID, visit: visit) }
        }
    }

    func screen(back: @escaping @MainActor @Sendable () -> Void) -> TerminalLive? {
        guard let terminal else { return nil }
        let tab = PhoneTerminalTab(id: terminal.terminalID, title: "Terminal", machine: mac.machine, selected: true)
        let values = TerminalValues(workspace: nil, tabs: [tab], content: .live(terminal), catchingUp: terminal.catchingUp,
                                    terminalID: terminal.terminalID, size: terminal.size, notice: terminal.notice, closed: terminal.closed)
        let actions = TerminalActions(back: back, selectTerminal: { _ in }, input: { [weak self, weak terminal] bytes in
            guard let self, let terminal, self.terminal === terminal else { return }
            terminal.input(bytes)
        }, fit: { [weak self, weak terminal] cols, rows in
            guard let self, let terminal, self.terminal === terminal else { return }
            terminal.fit(cols: cols, rows: rows)
        })
        return TerminalLive(values: values, actions: actions)
    }
}
