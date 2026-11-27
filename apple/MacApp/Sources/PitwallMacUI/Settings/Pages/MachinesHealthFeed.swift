import AppKit
import Combine
import PitwallKit
import os

// Card A1903 (CONTRACTS-8.md 19.6). What the Machines page reads of each
// host's own machine and asks of it: `read_machine_health` when the page
// shows and when a host connects, `set_keep_awake`, `restart_machine` and
// `cancel_restart`. A restart is followed through the connection of its
// host: it goes away, then answers again, and its health then is the list
// of checks. The hosts are followed while the page shows, and while a
// restart is under way even when it does not.

private let healthLogger = Logger(subsystem: "pitwall", category: "settings.machines.health")

/// One machine's health as the page holds it.
struct MachineHealthState: Equatable {
    var health: PWMachineHealth?
    /// Why the last read failed; nil: it did not.
    var error: String?
    var reading = false
    /// Keep awake, a restart or its cancel was sent and has no answer yet.
    var busy = false
    /// Why the host refused the last action.
    var actionError: String?
    /// "Restart this Mac…" is open: the question shows.
    var asking = false
    var track = MachineRestartTrack()
}

@MainActor
final class MachinesHealthFeed: ObservableObject {
    typealias Send = FilesSource.Send

    @Published private(set) var states: [String: MachineHealthState] = [:]
    /// Opens a page of System Settings on this Mac. A test gives its own.
    var openSettings: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// The clock of the restarts. A test gives its own.
    var clock: @MainActor () -> Date = { Date() }

    private let send: Send
    /// Whether each host was ready at the last look.
    private var ready: [String: Bool] = [:]
    private var watchers = 0
    private weak var app: AppModel?
    private static var feeds: [ObjectIdentifier: MachinesHealthFeed] = [:]

    init(send: @escaping Send) {
        self.send = send
    }

    /// The feed of `app`, made at the first ask: its commands go through the app's connections.
    static func of(_ app: AppModel) -> MachinesHealthFeed {
        feeds = feeds.filter { $0.value.app != nil }
        if let feed = feeds[ObjectIdentifier(app)], feed.app === app { return feed }
        let feed = MachinesHealthFeed(send: { [weak app] hostID, command, done in
            DashboardCommands.send(command, on: app?.work.connection(hostID), done: done)
        })
        feed.app = app
        feeds[ObjectIdentifier(app)] = feed
        // After the app's other followers, as `MachinesFeed` chains its own.
        let previous = app.onChange
        app.onChange = { [weak feed, weak app] in
            previous?()
            guard let feed, let app, feed.isWatched || feed.followsRestart else { return }
            feed.follow(app.machineFacts)
        }
        return feed
    }

    /// The pictures' feed: these states, and nothing sent.
    static func sample(_ states: [String: MachineHealthState]) -> MachinesHealthFeed {
        let feed = MachinesHealthFeed(send: { _, _, _ in })
        feed.states = states
        return feed
    }

    var isWatched: Bool { watchers > 0 }

    /// A restart is under way, or its Mac went away: the hosts are followed with no page.
    var followsRestart: Bool { states.values.contains { $0.track.isUnderway || $0.track.leftAt != nil } }

    func state(_ hostID: String) -> MachineHealthState {
        states[hostID] ?? MachineHealthState()
    }

    /// A page that shows the machines comes (`true`: each ready host is read now) or goes.
    func watch(_ shows: Bool) {
        watchers = max(0, watchers + (shows ? 1 : -1))
        guard shows, let app else { return }
        follow(app.machineFacts)
        for (hostID, isReady) in ready where isReady { read(hostID) }
    }

    /// The hosts as they are now: a host that went away while it restarts, and one that answers again (read now).
    func follow(_ facts: [AppModel.MachineFacts]) {
        let now = clock()
        let ids = Set(facts.map(\.id))
        for hostID in states.keys where !ids.contains(hostID) { states[hostID] = nil }
        for host in facts {
            let isReady = host.connection == .ready
            let was = ready[host.id]
            ready[host.id] = isReady
            guard was != isReady else { continue }
            var state = self.state(host.id)
            state.track.connection(ready: isReady, at: now)
            states[host.id] = state
            if isReady, was != nil || isWatched { read(host.id) }
        }
    }

    // The commands.

    func read(_ hostID: String) {
        guard !state(hostID).reading else { return }
        change(hostID) { $0.reading = true }
        send(hostID, .readMachineHealth(PWReadMachineHealth())) { [weak self] answer in
            guard let self else { return }
            switch answer {
            case .success(.machineHealth(let health)): self.took(health, hostID: hostID)
            case .success: self.change(hostID) { $0.error = DashboardCommandFailure.unexpected.text }
            case .failure(let failure):
                healthLogger.error("the health of a host was not read: \(failure.text, privacy: .public)")
                self.change(hostID) { $0.error = failure.text }
            }
            self.change(hostID) { $0.reading = false }
            self.lookAgainWhileUnderway(hostID)
        }
    }

    func setKeepAwake(_ value: PWKeepAwake, hostID: String) {
        var set = PWSetKeepAwake()
        set.keepAwake = value
        act(hostID, .setKeepAwake(set))
    }

    /// "Restart this Mac…": the question, or its cancel.
    func ask(_ hostID: String, _ asking: Bool) {
        change(hostID) {
            $0.asking = asking
            $0.actionError = nil
        }
    }

    func restart(_ hostID: String, now: Bool) {
        var ask = PWRestartMachine()
        ask.now = now
        change(hostID) { $0.asking = false }
        act(hostID, .restartMachine(ask))
    }

    func cancelRestart(_ hostID: String) {
        act(hostID, .cancelRestart(PWCancelRestart()))
    }

    /// The report of a restart, or a restart that failed, is closed: the health shows again.
    func dismiss(_ hostID: String) {
        change(hostID) {
            $0.track.dismiss()
            $0.actionError = nil
        }
        read(hostID)
    }

    /// Opens the page of System Settings of a setting of this Mac.
    func open(_ setting: PWComeBackSetting) {
        guard let url = URL(string: setting.settingsURL), !setting.settingsURL.isEmpty else { return }
        openSettings(url)
    }

    private func act(_ hostID: String, _ command: PWCommand.OneOf_Body) {
        change(hostID) {
            $0.busy = true
            $0.actionError = nil
        }
        send(hostID, command) { [weak self] answer in
            guard let self else { return }
            switch answer {
            case .success(.machineHealth(let health)): self.took(health, hostID: hostID)
            case .success(.machineRestart(let restart)):
                self.change(hostID) { $0.track.took(restart) }
            case .success: self.change(hostID) { $0.actionError = DashboardCommandFailure.unexpected.text }
            case .failure(let failure):
                healthLogger.error("a host refused a machine action: \(failure.text, privacy: .public)")
                self.change(hostID) { $0.actionError = failure.text }
            }
            self.change(hostID) { $0.busy = false }
            self.lookAgainWhileUnderway(hostID)
        }
    }

    private func took(_ health: PWMachineHealth, hostID: String) {
        let now = clock()
        change(hostID) {
            $0.health = health
            $0.error = nil
            $0.track.took(health: health, at: now)
        }
    }

    /// A restart under way is looked at again each `MACHINE_TURN_STEP`, while the page shows: one that waits for
    /// turns, and one asked of macOS, which an app can stop (the engine then says it failed).
    private func lookAgainWhileUnderway(_ hostID: String) {
        guard isWatched, state(hostID).track.isUnderway, state(hostID).track.leftAt == nil else { return }
        Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(Limits.machineTurnStep))
            } catch {
                return  // Cancelled: the page went away.
            }
            guard let self, self.isWatched, self.state(hostID).track.isUnderway, self.state(hostID).track.leftAt == nil else { return }
            self.read(hostID)
        }
    }

    private func change(_ hostID: String, _ edit: (inout MachineHealthState) -> Void) {
        var state = self.state(hostID)
        edit(&state)
        if states[hostID] != state { states[hostID] = state }
    }
}
