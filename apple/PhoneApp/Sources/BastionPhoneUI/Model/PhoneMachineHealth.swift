import Foundation
import Observation
import BastionKit
import os

// Card A1903 (CONTRACTS-8.md 19.6). The health of each paired Mac, as the
// Machines sheet shows it: read with `read_machine_health` when the sheet
// opens and when a Mac connects; "Restart this Mac" with `restart_machine`
// and `cancel_restart`. The phone is how the owner restarts charlot from far
// away: a restart is followed through the connection of its record, which
// goes away and comes back, and the health then is the list of checks. The
// root follows the records all the time (`follow`), so a restart is seen
// with the sheet closed.

private let healthLogger = Logger(subsystem: "com.marclamy.bastion", category: "machines.health")

@MainActor
@Observable
final class PhoneMachineHealth {
    /// One Mac's health and restart.
    struct Entry: Equatable {
        var health: BNMachineHealth?
        // A menu belongs to one answer from one connection. Two successive
        // answers can be identical even after the Mac has reconnected.
        var healthID: UUID?
        var connectionID: ObjectIdentifier?
        var error: String?
        var reading = false
        var settingAwake = false
        var busy = false
        var actionError: String?
        var track = MachineRestartTrack()

        var keepAwake: BNKeepAwake? {
            guard !reading, error == nil, let health, health.os == "macos" else { return nil }
            let value = MachineHealthWords.keepAwake(health)
            return MachineHealthWords.keepAwakeChoices.contains { $0.value == value } ? value : nil
        }
    }

    private(set) var entries: [String: Entry] = [:]

    /// One command on the connection of a record, and its result (`Connection.run`).
    @ObservationIgnored let run: @MainActor (_ recordID: String, _ body: BNCommand.OneOf_Body) async throws -> BNCommandResult
    @ObservationIgnored var clock: @MainActor () -> Date = { Date() }
    /// Whether each record was connected at the last look.
    @ObservationIgnored private var connected: [String: Bool] = [:]
    @ObservationIgnored private var currentConnection: (@MainActor (String) -> ObjectIdentifier?)?
    @ObservationIgnored private(set) var latency: (@MainActor (PhoneMachineRow) -> PhoneMachineLatency?)?
    // Connection.run resends pending commands on reconnect. A stale
    // Keep awake choice must leave that queue when the Mac goes away.
    @ObservationIgnored private var healthRequests: [String: Task<Void, Never>] = [:]

    init(run: @escaping @MainActor (_ recordID: String, _ body: BNCommand.OneOf_Body) async throws -> BNCommandResult) {
        self.run = run
    }

    /// The phone's: its model's connections.
    static func live(_ model: PhoneModel) -> PhoneMachineHealth {
        let store = PhoneMachineHealth(run: { [weak model] recordID, body in
            guard let connection = model?.connection(ofRecord: recordID) else { throw IdeasError.noHost }
            return try await connection.run(body)
        })
        store.currentConnection = { [weak model] recordID in
            guard let host = model?.hosts.first(where: { $0.id == recordID }), PhoneMachineRow.link(of: host) == .connected,
                let connection = model?.connection(ofRecord: recordID)
            else { return nil }
            return ObjectIdentifier(connection)
        }
        store.latency = { [weak model] row in
            guard let model, let connection = model.connection(ofRecord: row.recordID) else { return nil }
            return PhoneMachineLatency(row, hosts: model.hosts, connection: connection,
                                       generation: model.modelListsConnection[row.recordID, default: 0])
        }
        return store
    }

    /// The pictures': these entries, nothing sent.
    static func sample(_ entries: [String: Entry], now: Date) -> PhoneMachineHealth {
        let store = PhoneMachineHealth(run: { _, _ in throw IdeasError.noHost })
        store.entries = entries
        store.clock = { now }
        return store
    }

    func entry(_ recordID: String) -> Entry {
        entries[recordID] ?? Entry()
    }

    /// The records as they are now: one that goes away while it restarts; one that connects is read.
    func follow(_ machines: [PhoneMachineRow]) {
        let now = clock()
        let ids = Set(machines.map(\.recordID))
        for recordID in entries.keys where !ids.contains(recordID) {
            healthRequests.removeValue(forKey: recordID)?.cancel()
            entries[recordID] = nil
        }
        connected = connected.filter { ids.contains($0.key) }
        for mac in machines {
            let isConnected = mac.link == .connected
            let was = connected[mac.recordID]
            connected[mac.recordID] = isConnected
            guard was != isConnected else { continue }
            if !isConnected { healthRequests.removeValue(forKey: mac.recordID)?.cancel() }
            change(mac.recordID) {
                $0.track.connection(ready: isConnected, at: now)
                if !isConnected {
                    $0.healthID = nil
                    $0.health = nil
                    $0.reading = false
                    if $0.settingAwake {
                        $0.settingAwake = false
                        $0.busy = false
                        $0.actionError = "The Mac disconnected before it confirmed Keep awake."
                    }
                }
            }
            if isConnected, was != nil { read(mac.recordID) }
        }
    }

    /// Each connected Mac, read now: the sheet opened.
    func readAll(_ machines: [PhoneMachineRow]) {
        follow(machines)
        for mac in machines where mac.link == .connected { read(mac.recordID) }
    }

    func read(_ recordID: String) {
        guard connected[recordID] != false, !entry(recordID).reading, !entry(recordID).settingAwake else { return }
        requestHealth(recordID, setting: nil)
    }

    func setKeepAwake(_ value: BNKeepAwake, recordID: String, from shown: Entry) {
        guard connected[recordID] == true, shown.healthID != nil, entry(recordID) == shown,
            let previous = shown.keepAwake, previous != value, !shown.busy,
            !shown.track.phase(name: "", at: clock()).isActive,
            MachineHealthWords.keepAwakeChoices.contains(where: { $0.value == value })
        else { return }
        requestHealth(recordID, setting: value)
    }

    private func requestHealth(_ recordID: String, setting: BNKeepAwake?) {
        let id = UUID()
        let source = setting == nil ? currentConnection?(recordID) : entry(recordID).connectionID
        let command: BNCommand.OneOf_Body
        if let setting {
            var request = BNSetKeepAwake()
            request.keepAwake = setting
            command = .setKeepAwake(request)
        } else {
            command = .readMachineHealth(BNReadMachineHealth())
        }
        change(recordID) {
            $0.healthID = id
            $0.connectionID = source
            if setting != nil {
                $0.settingAwake = true
                $0.busy = true
                $0.actionError = nil
            } else {
                $0.reading = true
            }
        }
        healthRequests[recordID] = Task { @MainActor in
            guard !Task.isCancelled, entries[recordID]?.healthID == id else { return }
            do {
                try checkConnection(recordID, source)
                let result = try await run(recordID, command)
                guard entries[recordID]?.healthID == id else { return }
                try checkConnection(recordID, source)
                switch result.result {
                case .machineHealth(let health)? where setting == nil || health.os == "macos":
                    took(health, recordID: recordID)
                case .error(let error)?: failed(recordID, read: setting == nil, error.message)
                default: failed(recordID, read: true, IdeasError.unexpected.description)
                }
            } catch {
                guard entries[recordID]?.healthID == id else { return }
                failed(recordID, read: true, String(describing: error))
            }
            healthRequests[recordID] = nil
            change(recordID) {
                $0.reading = false
                if setting != nil {
                    $0.settingAwake = false
                    $0.busy = false
                }
            }
            lookAgainWhileUnderway(recordID)
        }
    }

    private func checkConnection(_ recordID: String, _ source: ObjectIdentifier?) throws {
        guard let currentConnection else { return }
        guard let source, currentConnection(recordID) == source else {
            throw IdeasError.refused("The connection changed. Check this Mac again.")
        }
    }

    func restart(_ recordID: String, now: Bool) {
        var ask = BNRestartMachine()
        ask.now = now
        act(recordID, .restartMachine(ask))
    }

    func cancelRestart(_ recordID: String) {
        act(recordID, .cancelRestart(BNCancelRestart()))
    }

    /// The report of a restart, or a failed one, is closed: the health shows again.
    func dismiss(_ recordID: String) {
        change(recordID) {
            $0.track.dismiss()
            $0.actionError = nil
        }
        read(recordID)
    }

    private func act(_ recordID: String, _ body: BNCommand.OneOf_Body) {
        guard !entry(recordID).busy else { return }
        change(recordID) {
            $0.busy = true
            $0.actionError = nil
        }
        Task { @MainActor in
            do {
                let result = try await run(recordID, body)
                switch result.result {
                case .machineRestart(let restart)?: change(recordID) { $0.track.took(restart) }
                case .machineHealth(let health)?: took(health, recordID: recordID)
                case .error(let error)?: failed(recordID, read: false, error.message)
                default: failed(recordID, read: false, IdeasError.unexpected.description)
                }
            } catch {
                failed(recordID, read: false, String(describing: error))
            }
            change(recordID) { $0.busy = false }
            lookAgainWhileUnderway(recordID)
        }
    }

    /// A read or an action that failed: kept for the sheet, and logged with its cause.
    private func failed(_ recordID: String, read: Bool, _ text: String) {
        healthLogger.error("\(read ? "the health of a Mac was not read" : "a Mac refused a machine action", privacy: .public): \(text, privacy: .private)")
        change(recordID) {
            if read { $0.error = text } else { $0.actionError = text }
        }
    }

    private func took(_ health: BNMachineHealth, recordID: String) {
        let now = clock()
        change(recordID) {
            $0.health = health
            $0.error = nil
            $0.track.took(health: health, at: now)
        }
    }

    /// A restart under way is looked at again each `MACHINE_TURN_STEP`: one that waits for turns, and one asked of
    /// macOS, which an app can stop (the engine then says it failed).
    private func lookAgainWhileUnderway(_ recordID: String) {
        guard entry(recordID).track.isUnderway, entry(recordID).track.leftAt == nil else { return }
        Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(Limits.machineTurnStep))
            } catch {
                return  // Cancelled.
            }
            guard let self, self.entry(recordID).track.isUnderway, self.entry(recordID).track.leftAt == nil else { return }
            self.read(recordID)
        }
    }

    private func change(_ recordID: String, _ edit: (inout Entry) -> Void) {
        var entry = self.entry(recordID)
        edit(&entry)
        if entries[recordID] != entry { entries[recordID] = entry }
    }
}
