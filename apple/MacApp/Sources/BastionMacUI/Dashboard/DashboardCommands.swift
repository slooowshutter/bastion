import AppKit
import BastionKit

// Card A1002. How the Dashboard's pages Ideas and Feedback reach the hosts
// (CONTRACTS-10.md 7): every host the app knows, whether it is connected now,
// and one command sent to one of them. Each engine keeps its own ideas and
// feedback, so a page asks every connected host and shows their lists as
// one, each row keyed by its host and its ID. A host that is not connected
// is not asked: the page names it. The app's commands go through its
// connections (`Connection.run`); the fixture's (`BastionApp --fixture`) are
// answered at once by a host in memory (`DashboardSampleHost`, with its talks
// since card A1102: `DashboardTalksSampleHost`; its posts from X and its asks
// since card A1802: `DashboardXSampleHost`), so a picture drawn before any
// task runs shows its sample.

/// A row of a list read from several hosts: its host and its ID there.
struct DashboardRowKey: Hashable, Sendable {
    let hostID: String
    let id: String
}

/// Why a host gave no answer: its own words, or the connection's.
struct DashboardCommandFailure: Error, Equatable, Sendable {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    /// The host answered, with something that is not what the command asks for.
    static let unexpected = DashboardCommandFailure("an answer of another kind")
}

/// The hosts of a Dashboard's window and the way to send them a command.
@MainActor
struct DashboardCommands {
    typealias Answer = Result<BNCommandResult.OneOf_Result, DashboardCommandFailure>

    /// Every host the app knows, in the chip menu's order, with what the app holds of it (its names).
    let hosts: @MainActor () -> [WorkHost]
    /// True while the app's connection to the host is ready.
    let isReady: @MainActor (String) -> Bool
    /// Sends one command to one host; `done` gets its answer on the main actor (at once for the fixture's host).
    let send: @MainActor (_ hostID: String, _ command: BNCommand.OneOf_Body, _ done: @escaping @MainActor (Answer) -> Void) -> Void
    /// The last model lists of each host, which name a model ("Opus 5.5" for `opus`).
    var modelLists: @MainActor () -> ModelLists = { ModelLists() }
    /// An editor can stay open while a paired Mac is removed or replaced.
    var connectionID: @MainActor (String) -> ObjectIdentifier? = { _ in nil }
    /// Only the app's own list and detail replies can identify a saved revision for deletion.
    private(set) var liveWork: ObjectIdentifier? = nil

    /// The app's: its work's hosts and connections, ready as the chat counts them.
    static func controllers(work: WorkController, chat: ChatController) -> DashboardCommands {
        DashboardCommands(
            hosts: { [weak work] in work?.hosts() ?? [] },
            isReady: { [weak chat] hostID in chat?.isReady(hostID) ?? false },
            send: { [weak work, weak chat] hostID, command, done in
                let connection = work?.connection(hostID)
                send(command, on: connection, current: { [weak work, weak chat] in
                    chat?.isReady(hostID) == true && work?.connection(hostID) === connection
                }, done: done)
            },
            modelLists: { [weak chat] in chat?.part5.agentLists ?? ModelLists() },
            connectionID: { [weak work] id in work?.connection(id).map { ObjectIdentifier($0) } },
            liveWork: ObjectIdentifier(work))
    }

    /// One command on a connection: the host's result, or its error's words.
    static func send(_ command: BNCommand.OneOf_Body, on connection: Connection?, done: @escaping @MainActor (Answer) -> Void) {
        send(command, on: connection, current: { true }, done: done)
    }

    private static func send(
        _ command: BNCommand.OneOf_Body, on connection: Connection?,
        current: @escaping @MainActor () -> Bool,
        done: @escaping @MainActor (Answer) -> Void
    ) {
        guard let connection else { return done(.failure(DashboardCommandFailure("no connection to this host"))) }
        Task { @MainActor in
            // A Mac can be unpaired while this task waits to run. Do not enqueue text on a retired connection.
            if case .saveIdea = command {
                guard await connection.chatActionGeneration != nil, current() else {
                    return done(.failure(DashboardCommandFailure("The Mac changed or went offline.")))
                }
            }
            do {
                let result = try await connection.run(command)
                switch result.result {
                case .error(let error)?: done(.failure(DashboardCommandFailure(error.message)))
                case let result?: done(.success(result))
                case nil: done(.failure(DashboardCommandFailure("an answer with no result")))
                }
            } catch {
                done(.failure(DashboardCommandFailure(AppModel.text(of: error))))
            }
        }
    }

    /// The fixture's: its window's hosts, each connected, answered by `host` at once; the commands of part 18 by
    /// `x` (card A1802); the nine of part 30 by `chief`, once its sample is on (card A3000).
    static func sample(
        _ host: DashboardTalksSampleHost, x: DashboardXSampleHost = .fixture(), chief: ChiefFixture? = nil,
        hosts: @escaping @MainActor () -> [WorkHost]
    ) -> DashboardCommands {
        DashboardCommands(
            hosts: hosts, isReady: { _ in true },
            send: { [weak chief] hostID, command, done in
                done(chief?.answer(command, onHost: hostID) ?? x.answer(command, onHost: hostID) ?? host.answer(command, onHost: hostID))
            })
    }

    // Which commands a Dashboard sends.

    private struct Kept {
        weak var model: DashboardModel?
        let commands: DashboardCommands
    }

    private static var kept: [ObjectIdentifier: Kept] = [:]

    /// The fixture's or a test's commands for `model`'s pages.
    static func register(_ commands: DashboardCommands, for model: DashboardModel) {
        kept = kept.filter { $0.value.model != nil }
        kept[ObjectIdentifier(model)] = Kept(model: model, commands: commands)
    }

    /// The commands of `model`'s pages: the ones registered for it (the fixture's, `attachDashboardSample`, or a
    /// test's); else, for the window whose Dashboard it is, the app's once the app is registered and that window is
    /// its (card A974). Nil until then: the page says "Not connected yet", and that nil is never kept.
    static func of(_ model: DashboardModel) -> DashboardCommands? {
        if let kept = kept[ObjectIdentifier(model)], kept.model === model { return kept.commands }
        let owner = NSApplication.shared.windows.lazy.compactMap { $0.windowController as? DockWindowController }.first { $0.dashboard?.model === model }
        guard let work = owner?.work, let app = model.registeredApp(), app.work === work else { return nil }
        let commands = controllers(work: app.work, chat: app.chat)
        register(commands, for: model)
        return commands
    }
}

/// The lists of one command read from every connected host: each host's last answer, why a host gave none, the
/// hosts not connected. A read replaces the one before it: an answer of an older read is dropped.
struct DashboardHostLists<Item: Equatable>: Equatable {
    /// Each host's list, as its answer to the last read gave it.
    private(set) var lists: [String: [Item]] = [:]
    /// Why a host's list could not be read, by host.
    private(set) var errors: [String: String] = [:]
    /// The hosts whose answer to the last read has not come yet.
    private(set) var waiting: Set<String> = []
    /// The hosts that were not connected at the last read, in their order.
    private(set) var offline: [HostChip] = []
    /// The name of each host of the last read.
    private(set) var names: [String: String] = [:]
    /// The hosts of the last read, in their order.
    private(set) var order: [String] = []
    /// True once a read started: before it, the page says nothing of an empty list.
    private(set) var asked = false
    /// The number of the last read.
    private(set) var read = 0

    var isLoading: Bool { !waiting.isEmpty }

    /// A new read of the hosts that are ready: its number, and the hosts to ask. The lists of the hosts that are gone
    /// or not connected go at once; the others stay until their host answers.
    mutating func start(hosts: [HostChip], ready readyIDs: Set<String>) -> (read: Int, ask: [String]) {
        read += 1
        asked = true
        let ready = hosts.filter { readyIDs.contains($0.id) }
        offline = hosts.filter { !readyIDs.contains($0.id) }
        names = Dictionary(hosts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        order = hosts.map(\.id)
        let asked = Set(ready.map(\.id))
        lists = lists.filter { asked.contains($0.key) }
        errors = errors.filter { asked.contains($0.key) }
        waiting = asked
        return (read, ready.map(\.id))
    }

    /// The answer of `hostID` to the read `number`. False when it belongs to an older read: it is dropped.
    mutating func take(_ hostID: String, read number: Int, _ answer: Result<[Item], DashboardCommandFailure>) -> Bool {
        guard number == read, waiting.contains(hostID) else { return false }
        waiting.remove(hostID)
        switch answer {
        case .success(let items):
            lists[hostID] = items
            errors[hostID] = nil
        case .failure(let failure):
            lists[hostID] = nil
            errors[hostID] = failure.text
        }
        return true
    }

    /// Puts `item` in place of the item of `hostID`'s list that `matches` (the host's answer to a change of it).
    mutating func replace(onHost hostID: String, matching matches: (Item) -> Bool, with item: Item) {
        guard let index = lists[hostID]?.firstIndex(where: matches) else { return }
        lists[hostID]?[index] = item
    }

    mutating func remove(onHost hostID: String, matching matches: (Item) -> Bool) {
        lists[hostID]?.removeAll(where: matches)
    }

    /// Each host's list with its host, in the hosts' order.
    var all: [(hostID: String, item: Item)] {
        order.flatMap { hostID in (lists[hostID] ?? []).map { (hostID, $0) } }
    }

    /// What the page says of the hosts it could not read: the ones not connected, then the ones that refused, each
    /// named. `what` is the list's name: "ideas", "feedback".
    func notes(_ what: String) -> [DashboardHostNote] {
        let away = offline.map { DashboardHostNote(id: "offline.\($0.id)", text: "\($0.name) is not connected. Its \(what) will show once it is.", isError: false) }
        let failed = order.compactMap { hostID -> DashboardHostNote? in
            guard let error = errors[hostID] else { return nil }
            let name = names[hostID] ?? "A Mac"
            return DashboardHostNote(id: "error.\(hostID)", text: "\(name) could not list its \(what): \(PairSheetModel.shown(error))", isError: true)
        }
        return away + failed
    }
}

/// A line over a list on a host it could not read.
struct DashboardHostNote: Equatable, Identifiable {
    let id: String
    let text: String
    let isError: Bool
}
