import Foundation
import Observation
import PitwallKit

// Card A1001 (CONTRACTS-10.md 5.1, 5.2). The ideas of the phone: those that
// wait in `ideas-pending.json` and those that the host keeps. Every idea goes
// to the first record of the phone, the Mac of the pill of the workspaces.
// Card A1101 (CONTRACTS-11.md 7.7): the talks of that host too.

/// The host that keeps the ideas, as the store needs it. The app gives
/// `IdeasHost.firstRecord(of:)`; tests give their own.
struct IdeasHost: Sendable {
    /// Sends one command on the connection of the host and waits for its
    /// result (`Connection.run`). Throws `IdeasError.noHost` when the phone
    /// has no record with a connection.
    var run: @MainActor @Sendable (PWCommand.OneOf_Body) async throws -> PWCommandResult
    /// The connection of the host is ready now.
    var isReady: @MainActor @Sendable () -> Bool
    /// The name of the host, for the texts ("Home Mac"); empty with none.
    var name: @MainActor @Sendable () -> String
    /// Starts the connection again when it was stopped: the app in the
    /// background stops its connections (CONTRACTS-7.md 10), and a talk with
    /// the screen off still saves. Nothing when it runs already.
    var wake: @MainActor @Sendable () -> Void
    /// Card A1101 (CONTRACTS-11.md 7.1): one part of a talk on the connection
    /// of the host (`Connection.talk`). With no connection: lost at once.
    var talk: @MainActor @Sendable (_ talkID: String) async -> TalkLink = { _ in .lost }
}

extension TalkLink {
    /// A talk that has no connection to run on.
    static var lost: TalkLink {
        let (events, emit) = AsyncStream<TalkStreamEvent>.makeStream()
        emit.yield(.lost)
        emit.finish()
        return TalkLink(events: events, send: { _ in }, stop: {})
    }
}

extension IdeasHost {
    /// The first record of `model`.
    @MainActor static func firstRecord(of model: PhoneModel) -> IdeasHost {
        IdeasHost(
            run: { body in
                guard let recordID = model.hosts.first?.id, let connection = model.connection(ofRecord: recordID) else {
                    throw IdeasError.noHost
                }
                return try await connection.run(body)
            },
            isReady: { model.hosts.first?.state == .ready },
            name: { model.hosts.first?.record.name ?? "" },
            wake: {
                guard let host = model.hosts.first, host.state == .disconnected else { return }
                model.start(recordID: host.id)
            },
            talk: { talkID in
                guard let recordID = model.hosts.first?.id, let connection = model.connection(ofRecord: recordID) else { return .lost }
                return await connection.talk(talkID)
            })
    }
}

/// Why the store has no answer.
enum IdeasError: Error, Equatable, CustomStringConvertible {
    /// The phone has no paired Mac with a connection.
    case noHost
    /// The host is not connected now.
    case notConnected(host: String)
    /// The host answered with an error.
    case refused(String)
    /// The host answered with another result.
    case unexpected

    var description: String {
        switch self {
        case .noHost: "No Mac is paired with this phone."
        case .notConnected(let host): "\(host.isEmpty ? "Your Mac" : host) is not connected."
        case .refused(let message): message
        case .unexpected: "Your Mac answered something else."
        }
    }
}

/// Where the list of the host stands.
enum IdeasListState: Equatable, Sendable {
    /// Not asked yet: the host was never ready.
    case notLoaded
    case loading
    case loaded
    /// The last `list_ideas` failed, with the reason.
    case failed(String)
}

@MainActor
@Observable
final class IdeasStore {
    /// The ideas that the host keeps, newest first: the last `list_ideas`,
    /// and each idea that it answered since.
    private(set) var saved: [PhoneIdea] = []
    /// The ideas of `ideas-pending.json`, oldest first.
    private(set) var pending: [PhoneIdea] = []
    private(set) var list: IdeasListState = .notLoaded
    /// The reason of the last refusal of an idea that waits, by ID: the
    /// idea stays in the file, and its screen says why.
    private(set) var refused: [String: String] = [:]
    /// Card A1101: the talks of the host, as the last `list_talks` gave them.
    private(set) var talks: [PhoneTalk] = []
    private(set) var talksList: IdeasListState = .notLoaded

    @ObservationIgnored let host: IdeasHost
    @ObservationIgnored private let file: PendingIdeasFile
    /// The saves on their way: one at a time for each idea.
    @ObservationIgnored private var sending: Set<String> = []
    @ObservationIgnored private var listing = false
    @ObservationIgnored private var listingTalks = false
    /// The ideas that the host answered in this run: a list that was asked
    /// before an answer may lack it.
    @ObservationIgnored private var answered: [String: PhoneIdea] = [:]

    /// Reads the pending file. A file that cannot be read is logged with its
    /// cause and set aside by `PendingIdeasFile.load`; the store starts empty.
    init(file: PendingIdeasFile, host: IdeasHost) {
        self.file = file
        self.host = host
        do {
            // A file of an older build may hold an idea over the limits.
            pending = try file.load().map(\.cutToLimits)
        } catch {
            ideasLog.error("ideas-pending.json cannot be read: \(String(describing: error), privacy: .public)")
        }
    }

    /// Every idea, newest first by `createdMs`, then by ID: those that wait
    /// and those of the host, each once.
    var all: [PhoneIdea] {
        let waiting = Set(pending.map(\.ideaID))
        return (pending + saved.filter { !waiting.contains($0.ideaID) }).sorted(by: Self.newestFirst)
    }

    func isPending(_ ideaID: String) -> Bool {
        pending.contains { $0.ideaID == ideaID }
    }

    var hostReady: Bool { host.isReady() }
    var hostName: String { host.name() }

    /// Saves an idea (5.2), cut to the limits of a host
    /// (`PhoneIdea.cutToLimits`): into the file first, then the whole file
    /// is sent.
    /// An idea is never lost: when the file cannot be written, the idea
    /// still waits in memory and is sent, and the cause is logged.
    func save(_ new: PhoneIdea) {
        // Cut before the file: a host never refuses it for its size.
        let idea = new.cutToLimits
        pending.removeAll { $0.ideaID == idea.ideaID }
        pending.append(idea)
        writeFile()
        host.wake()
        send()
    }

    /// Sends each idea of the file that is not on its way already. Called at
    /// each save and each time the connection of the host becomes ready.
    func send() {
        for idea in pending where !sending.contains(idea.ideaID) {
            sending.insert(idea.ideaID)
            Task { await self.send(idea) }
        }
    }

    /// The connection of the host became ready: the file goes out, and the
    /// lists are asked again.
    func connected() {
        send()
        Task { await refreshAll() }
    }

    /// Both lists of the tab (CONTRACTS-11.md 7.7): when it comes forward,
    /// and after each talk.
    func refreshAll() async {
        await refresh()
        await refreshTalks()
    }

    /// An idea that the agent saved in a talk (`idea_saved`): at the top of
    /// the list at once, as an answered save is.
    func keep(talkIdea idea: PWIdea) {
        keep(PhoneIdea(idea))
    }

    /// Asks the host for its talks, when its connection is ready. While it is
    /// not, the last list stays.
    func refreshTalks() async {
        guard !listingTalks else { return }
        guard host.isReady() else {
            if talksList == .loading { talksList = .notLoaded }
            return
        }
        listingTalks = true
        defer { listingTalks = false }
        if talksList != .loaded { talksList = .loading }
        do {
            let result = try await host.run(.listTalks(PWListTalks()))
            switch result.result {
            case .talks(let list)?:
                talks = list.talks.map(PhoneTalk.init)
                talksList = .loaded
            case .error(let error)?:
                ideasLog.error("list_talks failed: \(error.message, privacy: .public)")
                talksList = .failed(error.message)
            default:
                ideasLog.error("list_talks got another result")
                talksList = .failed(IdeasError.unexpected.description)
            }
        } catch {
            ideasLog.error("list_talks failed: \(String(describing: error), privacy: .public)")
            talksList = .failed(Self.reason(error, host: host.name()))
        }
    }

    /// One whole talk (`read_talk`). Throws `notConnected` at once when the
    /// host is not ready.
    func readTalk(_ talkID: String) async throws -> PhoneTalk {
        guard host.isReady() else { throw IdeasError.notConnected(host: host.name()) }
        var read = PWReadTalk()
        read.talkID = talkID
        let result = try await host.run(.readTalk(read))
        switch result.result {
        case .talk(let talk)?: return PhoneTalk(talk)
        case .error(let error)?: throw IdeasError.refused(error.message)
        default: throw IdeasError.unexpected
        }
    }

    /// Asks the host for its list, when its connection is ready (a command
    /// made while it is not would wait for the next connection).
    func refresh() async {
        guard !listing else { return }
        guard host.isReady() else {
            if list == .loading { list = .notLoaded }
            return
        }
        listing = true
        defer { listing = false }
        if list != .loaded { list = .loading }
        do {
            let result = try await host.run(.listIdeas(PWListIdeas()))
            switch result.result {
            case .ideas(let ideas)?:
                var fresh = ideas.ideas.map(PhoneIdea.init)
                let listed = Set(fresh.map(\.ideaID))
                fresh += answered.values.filter { !listed.contains($0.ideaID) }
                saved = fresh.sorted(by: Self.newestFirst)
                list = .loaded
            case .error(let error)?:
                ideasLog.error("list_ideas failed: \(error.message, privacy: .public)")
                list = .failed(error.message)
            default:
                ideasLog.error("list_ideas got another result")
                list = .failed(IdeasError.unexpected.description)
            }
        } catch {
            ideasLog.error("list_ideas failed: \(String(describing: error), privacy: .public)")
            list = .failed(Self.reason(error, host: host.name()))
        }
    }

    /// The whole idea, with its transcript: from the file when it waits,
    /// else `read_idea`. Throws `notConnected` at once when the host is not
    /// ready, so that a screen does not wait for a connection.
    func read(_ ideaID: String) async throws -> PhoneIdea {
        if let waiting = pending.first(where: { $0.ideaID == ideaID }) { return waiting }
        guard host.isReady() else { throw IdeasError.notConnected(host: host.name()) }
        var read = PWReadIdea()
        read.ideaID = ideaID
        let result = try await host.run(.readIdea(read))
        switch result.result {
        case .idea(let idea)?: return PhoneIdea(idea)
        case .error(let error)?: throw IdeasError.refused(error.message)
        default: throw IdeasError.unexpected
        }
    }

    /// One save on its way. Only an answer `idea` takes it out of the file.
    private func send(_ idea: PhoneIdea) async {
        defer { sending.remove(idea.ideaID) }
        do {
            let result = try await host.run(.saveIdea(idea.command))
            switch result.result {
            case .idea(let stored)?:
                keep(PhoneIdea(stored))
            case .error(let error)?:
                ideasLog.error("save_idea \(idea.ideaID, privacy: .public) refused: \(error.message, privacy: .public)")
                refused[idea.ideaID] = error.message
            default:
                ideasLog.error("save_idea \(idea.ideaID, privacy: .public) got another result")
            }
        } catch {
            // Stopped or never connected: it stays in the file for the next connection.
            ideasLog.notice("save_idea \(idea.ideaID, privacy: .public) waits: \(String(describing: error), privacy: .public)")
        }
    }

    /// The host answered `idea`: out of the file, into the list.
    private func keep(_ idea: PhoneIdea) {
        pending.removeAll { $0.ideaID == idea.ideaID }
        refused[idea.ideaID] = nil
        writeFile()
        // The list does not hold transcripts: `read_idea` gives it.
        var listed = idea
        listed.transcript = ""
        answered[idea.ideaID] = listed
        saved.removeAll { $0.ideaID == idea.ideaID }
        saved.append(listed)
        saved.sort(by: Self.newestFirst)
    }

    private func writeFile() {
        do {
            try file.write(pending)
        } catch {
            ideasLog.error("ideas-pending.json cannot be written: \(String(describing: error), privacy: .public)")
        }
    }

    nonisolated static func newestFirst(_ a: PhoneIdea, _ b: PhoneIdea) -> Bool {
        a.createdMs != b.createdMs ? a.createdMs > b.createdMs : a.ideaID > b.ideaID
    }

    /// One line for an error of a command.
    nonisolated static func reason(_ error: any Error, host: String) -> String {
        switch error {
        case let error as IdeasError: error.description
        case ConnectionError.stopped: IdeasError.notConnected(host: host).description
        default: String(describing: error)
        }
    }
}
