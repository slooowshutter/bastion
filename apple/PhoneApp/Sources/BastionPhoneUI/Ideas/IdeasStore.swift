import Foundation
import Observation
import BastionKit

// Card A1001 (CONTRACTS-10.md 5.1, 5.2). The ideas of the phone: those that
// wait in `ideas-pending.json` and those that the host keeps. Every idea goes
// to the first record of the phone, the Mac of the pill of the workspaces.
// Card A1101 (CONTRACTS-11.md 7.7): the talks of that host too. Card A1501
// (CONTRACTS-15.md 4.2, 4.3, 4.7): the photos of an idea go first, then the
// idea; an edit waits in the file as a whole idea, and only the answer of
// the version that waits takes it out; what the share extension left comes in.
// Card A1803 (CONTRACTS-18.md 7): the posts bookmarked on X and the asks of
// that host, synced with the lists each time the tab comes forward.

/// The host that keeps the ideas, as the store needs it. The app gives
/// `IdeasHost.firstRecord(of:)`; tests give their own.
struct IdeasHost: Sendable {
    /// Sends one command on the connection of the host and waits for its
    /// result (`Connection.run`). Throws `IdeasError.noHost` when the phone
    /// has no record with a connection.
    var run: @MainActor @Sendable (BNCommand.OneOf_Body) async throws -> BNCommandResult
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
    /// Card A1803: the projects, agents and workspaces of the host, for
    /// Build it and Asks; empty with no record.
    var work: @MainActor @Sendable () -> WorkState = { WorkState() }
    var deletionMachine: @MainActor @Sendable () -> PhoneMachineLink.ID? = { nil }
    var retryMachine: (@MainActor @Sendable () -> PhoneMachineLink.ID?)?
    var runReviewedBuild: (@MainActor @Sendable (PhoneMachineLink.ID, BNStartBuild) async throws -> BNCommandResult)?
    var runVoiceSettings: (@MainActor @Sendable (PhoneMachineLink.ID, BNCommand.OneOf_Body) async throws -> BNCommandResult)?
    var newChatModel: @MainActor @Sendable () -> NewChatModel? = { nil }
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
    @MainActor static func firstLink(_ model: PhoneModel) -> PhoneMachineLink? {
        guard let host = model.hosts.first, let paired = host.record.firstHostID, BastionID.isValid(paired),
              let connection = model.connection(ofRecord: host.id),
              let link = PhoneMachineLink(host.id, hosts: model.hosts, connection: connection,
                                          generation: model.modelListsConnection[host.id, default: 0]),
              link.id.source.generation > 0, link.id.commandGeneration > 0 else { return nil }
        return link
    }

    /// The first record of `model`.
    @MainActor static func firstRecord(of model: PhoneModel) -> IdeasHost {
        let build: @MainActor @Sendable (PhoneMachineLink.ID, BNStartBuild) async throws -> BNCommandResult = { target, start in
            guard let link = firstLink(model), target.epoch != nil, link.id == target else { throw ConnectionError.stopped }
            let result = try await link.connection.runReviewedBuild(
                start, generation: target.commandGeneration, expectedHostID: target.source.hostID)
            guard firstLink(model)?.id == target else { throw ConnectionError.stopped }
            return result
        }

        return IdeasHost(
            run: { body in
                // Direct callers have no sheet, but their start must also end with this connection.
                if case .startBuild(let start) = body {
                    guard let target = firstLink(model)?.id else { throw ConnectionError.stopped }
                    return try await build(target, start)
                }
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
            },
            work: { model.hosts.first?.work ?? WorkState() },
            deletionMachine: { PhoneIdeaDelete.machine(model)?.id },
            retryMachine: {
                guard let link = firstLink(model), link.id.epoch != nil else { return nil }
                return link.id
            },
            runReviewedBuild: build,
            runVoiceSettings: { target, command in
                guard let link = firstLink(model), target.epoch != nil, link.id == target else { throw ConnectionError.stopped }
                let result = try await link.connection.runVoiceSettings(
                    command, generation: target.commandGeneration, expectedHostID: target.source.hostID)
                guard firstLink(model)?.id == target else { throw ConnectionError.stopped }
                return result
            },
            newChatModel: { model.defaultNewChatModel })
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
    /// The phone has no file of a photo and the host does not have it either.
    case photoGone

    var description: String {
        switch self {
        case .noHost: "No Mac is paired with this phone."
        case .notConnected(let host): "\(host.isEmpty ? "Your Mac" : host) is not connected."
        case .refused(let message): message
        case .unexpected: "Your Mac answered something else."
        case .photoGone: "This photo is not on this iPhone or on your Mac."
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
    var saved: [PhoneIdea] { owner == x.hostVersion ? listedIdeas : [] }
    private var listedIdeas: [PhoneIdea] = []
    private var owner = 0
    /// Only transcripts already received on this Mac, never fetched for a search.
    private var transcripts: [String: String] = [:]
    /// The ideas of `ideas-pending.json`, oldest first.
    private(set) var pending: [PhoneIdea] = []
    private(set) var pendingWriteIssue: String?
    var list: IdeasListState { owner == x.hostVersion ? listState : .notLoaded }
    private var listState: IdeasListState = .notLoaded
    /// The reason of the last refusal of an idea that waits, by ID: the
    /// idea stays in the file, and its screen says why.
    private(set) var refused: [String: String] = [:]
    /// Card A1101: the talks of the host, as the last `list_talks` gave them.
    var talks: [PhoneTalk] { owner == x.hostVersion ? listedTalks : [] }
    var talksList: IdeasListState { owner == x.hostVersion ? talksState : .notLoaded }
    private var listedTalks: [PhoneTalk] = []
    private var talksState: IdeasListState = .notLoaded

    @ObservationIgnored let notices = PhoneIdeaNotices()
    @ObservationIgnored let host: IdeasHost
    @ObservationIgnored private let file: PendingIdeasFile
    /// Card A1501: `idea-photos/`, next to the pending file.
    @ObservationIgnored let photos: IdeaPhotoFiles
    @ObservationIgnored lazy var pictures = IdeaPhotoCache(store: self)
    /// A refresh can learn about a deletion while a local edit or photo is open.
    @ObservationIgnored weak var presenting: IdeaFlow?
    /// What the share extension left (4.7); nil where there is no App Group.
    @ObservationIgnored private let inbox: SharedInbox?
    /// Card A1803: the posts of X and the asks of the same host.
    @ObservationIgnored let x: XStore
    /// The photos that this run sent with `put_idea_photo`.
    @ObservationIgnored private var sentPhotos: Set<String> = []
    /// The photos that an edit took out of an idea: their files go once the
    /// host answered the edit.
    @ObservationIgnored private var dropped: [String: Set<String>] = [:]
    /// The reads of photos on their way: one for each photo.
    @ObservationIgnored private var reads: [String: Task<Data, any Error>] = [:]
    /// The saves on their way: one at a time for each idea.
    @ObservationIgnored private var sending: Set<String> = []
    @ObservationIgnored private var listing: UUID?
    private(set) var listMachine: PhoneMachineLink.ID?
    private var removed: Set<String> = []
    @ObservationIgnored private var removedPhotos: Set<String> = []
    @ObservationIgnored private var listingTalks = false
    /// The ideas that the host answered in this run: a list that was asked
    /// before an answer may lack it.
    @ObservationIgnored private var answered: [String: PhoneIdea] = [:]

    /// Reads the pending file. A file that cannot be read is logged with its
    /// cause and set aside by `PendingIdeasFile.load`; the store starts empty.
    /// `photos` is `idea-photos/` next to the file unless a test gives
    /// another; `inbox` is the shared inbox of the app (4.7). `x`, the posts
    /// of X on the same host, unless a test gives its own (card A1803).
    init(file: PendingIdeasFile, host: IdeasHost, photos: IdeaPhotoFiles? = nil, inbox: SharedInbox? = nil, x: XStore? = nil) {
        self.file = file
        self.host = host
        self.x = x ?? XStore(host: host)
        self.photos = photos ?? IdeaPhotoFiles(url: file.url.deletingLastPathComponent().appendingPathComponent("idea-photos", isDirectory: true))
        self.inbox = inbox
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
        let current = saved.compactMap { idea -> PhoneIdea? in
            guard !waiting.contains(idea.ideaID) else { return nil }
            guard idea.transcript.isEmpty, let transcript = transcripts[idea.ideaID] else { return idea }
            var full = idea
            full.transcript = transcript
            return full
        }
        return (pending + current).sorted(by: Self.newestFirst)
    }

    /// The first paired Mac owns the searchable list. Pending ideas stay on the phone.
    private func prepareList() {
        if owner == x.hostVersion {
            guard let before = listMachine, let current = host.deletionMachine(),
                  before.source.recordID != current.source.recordID || before.source.hostID != current.source.hostID ||
                  before.device != current.device else { return }
        }
        owner = x.hostVersion
        listedIdeas = []
        transcripts = [:]
        answered = [:]
        listing = nil
        listMachine = nil
        removed = []
        removedPhotos = []
        listState = .notLoaded
        listedTalks = []
        listingTalks = false
        talksState = .notLoaded
    }

    func isPending(_ ideaID: String) -> Bool {
        pending.contains { $0.ideaID == ideaID }
    }

    /// The idea as the phone has it now: the version that waits, else the
    /// one of the host.
    func version(_ ideaID: String) -> PhoneIdea? {
        pending.first { $0.ideaID == ideaID } ?? saved.first { $0.ideaID == ideaID }
    }

    var hostReady: Bool { host.isReady() }

    func canBuildIdea(_ target: IdeaBuildTarget, request: BuildRequest? = nil) -> Bool {
        guard hostReady, !x.olderHost, !x.filter.isOn, x.buildVersion == target.version,
            list == .loaded, !isPending(target.idea.id), all.contains(target.idea) else { return false }
        let choices = x.buildChoices
        if let request {
            return request.source == target.source.command
                && BuildItSheet.canStart(choices, project: request.projectID, agent: request.agent)
        }
        return BuildItSheet.canStart(choices, project: choices.project, agent: choices.agent)
    }

    var hostName: String { host.name() }

    func saveFromScreen(_ idea: PhoneIdea) {
        save(idea)
        if let sent = pending.last, sent.ideaID == idea.ideaID {
            notices.expectSave(sent, owner: x.hostVersion)
        }
    }

    /// Saves an idea (5.2), cut to the limits of a host
    /// (`PhoneIdea.cutToLimits`): into the file first, then the whole file
    /// is sent.
    /// An idea is never lost: when the file cannot be written, the idea
    /// still waits in memory and is sent, and the cause is logged.
    func save(_ new: PhoneIdea) {
        // Cut before the file: a host never refuses it for its size.
        let idea = new.cutToLimits
        // An edit (CONTRACTS-15.md 4.3) takes the place of the version that
        // waits; the photos it leaves out go once the host has it.
        if let before = version(idea.ideaID) {
            let kept = Set(idea.photos.map(\.photoID))
            dropped[idea.ideaID, default: []].formUnion(before.photos.map(\.photoID).filter { !kept.contains($0) })
        }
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
    /// lists are asked again (card A1803: X's too, even of a host that was older).
    func connected() {
        listing = nil
        x.connected()
        send()
        Task { await refreshAll() }
    }

    /// Every list of the tab (CONTRACTS-11.md 7.7): when it comes forward,
    /// and after each talk. Card A1803: the posts of X with a sync, and the
    /// asks, at the same time as the ideas (CONTRACTS-18.md 7).
    func refreshAll() async {
        let requested = x.hostVersion
        async let posts: Void = refreshPosts(for: requested)
        await refresh()
        if requested == x.hostVersion { await refreshTalks() }
        await posts
    }

    private func refreshPosts(for requested: Int) async {
        guard requested == x.hostVersion else { return }
        await x.refresh()
    }

    /// An idea that the agent saved in a talk (`idea_saved`): at the top of
    /// the list at once, as an answered save is.
    func keep(talkIdea idea: BNIdea) {
        keep(PhoneIdea(idea))
    }

    /// Asks the host for its talks, when its connection is ready. While it is
    /// not, the last list stays.
    func refreshTalks() async {
        prepareList()
        let requested = owner
        guard !listingTalks else { return }
        guard host.isReady() else {
            if talksState == .loading { talksState = .notLoaded }
            return
        }
        listingTalks = true
        defer { if requested == owner { listingTalks = false } }
        if talksState != .loaded { talksState = .loading }
        do {
            let result = try await host.run(.listTalks(BNListTalks()))
            guard requested == x.hostVersion else { return }
            switch result.result {
            case .talks(let list)?:
                listedTalks = list.talks.map(PhoneTalk.init)
                talksState = .loaded
            case .error(let error)?:
                ideasLog.error("list_talks failed: \(error.message, privacy: .public)")
                talksState = .failed(error.message)
            default:
                ideasLog.error("list_talks got another result")
                talksState = .failed(IdeasError.unexpected.description)
            }
        } catch {
            guard requested == x.hostVersion else { return }
            // The view that asked went: the command was dropped, as when the host is not ready.
            if Task.isCancelled {
                if talksState == .loading { talksState = .notLoaded }
                return
            }
            ideasLog.error("list_talks failed: \(String(describing: error), privacy: .public)")
            talksState = .failed(Self.reason(error, host: host.name()))
        }
    }

    /// One whole talk (`read_talk`). Throws `notConnected` at once when the
    /// host is not ready.
    func readTalk(_ talkID: String) async throws -> PhoneTalk {
        guard host.isReady() else { throw IdeasError.notConnected(host: host.name()) }
        var read = BNReadTalk()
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
        prepareList()
        let requested = owner
        guard listing == nil else { return }
        guard host.isReady() else {
            if list == .loading { listState = .notLoaded }
            return
        }
        let visit = UUID()
        let machine = host.deletionMachine()
        let previous = answered
        listing = visit
        defer { if listing == visit { listing = nil } }
        if list != .loaded { listState = .loading }
        do {
            let result = try await host.run(.listIdeas(BNListIdeas()))
            guard requested == x.hostVersion, listing == visit else { return }
            guard machine == host.deletionMachine() else {
                if list == .loading { listState = .notLoaded }
                return
            }
            switch result.result {
            case .ideas(let ideas)?:
                var fresh = ideas.ideas.filter { !removed.contains($0.ideaID) }.map(PhoneIdea.init)
                let listed = Set(fresh.map(\.ideaID))
                for item in fresh where answered[item.id] != nil && previous[item.id] == answered[item.id] {
                    answered[item.id] = item
                }
                fresh += answered.values.filter { !listed.contains($0.ideaID) }
                listedIdeas = fresh.sorted(by: Self.newestFirst)
                transcripts = transcripts.filter { listed.contains($0.key) || answered[$0.key] != nil }
                listMachine = machine
                listState = .loaded
                if let machine {
                    for idea in previous.values where !listed.contains(idea.id) && answered[idea.id] == idea {
                        guard listing == visit, requested == x.hostVersion, machine == host.deletionMachine(),
                              !Task.isCancelled else { return }
                        await reconcile(idea, on: machine, visit: visit)
                    }
                }
            case .error(let error)?:
                ideasLog.error("list_ideas failed: \(error.message, privacy: .public)")
                listState = .failed(error.message)
            default:
                ideasLog.error("list_ideas got another result")
                listState = .failed(IdeasError.unexpected.description)
            }
        } catch {
            guard requested == x.hostVersion, listing == visit else { return }
            // The view that asked went: the command was dropped, as when the host is not ready.
            if Task.isCancelled {
                if list == .loading { listState = .notLoaded }
                return
            }
            ideasLog.error("list_ideas failed: \(String(describing: error), privacy: .public)")
            listState = .failed(Self.reason(error, host: host.name()))
        }
    }

    /// The whole idea, with its transcript: from the file when it waits,
    /// else `read_idea`. Throws `notConnected` at once when the host is not
    /// ready, so that a screen does not wait for a connection.
    func read(_ ideaID: String) async throws -> PhoneIdea {
        if let waiting = pending.first(where: { $0.ideaID == ideaID }) { return waiting }
        guard !wasDeleted(ideaID) else { throw IdeasError.refused(PhoneRoot.ideaGone) }
        guard host.isReady() else { throw IdeasError.notConnected(host: host.name()) }
        var read = BNReadIdea()
        read.ideaID = ideaID
        let requested = x.hostVersion
        let machine = host.deletionMachine()
        let result = try await host.run(.readIdea(read))
        guard requested == x.hostVersion, machine == host.deletionMachine(), !wasDeleted(ideaID) else { throw XStore.hostChanged }
        switch result.result {
        case .idea(let idea)?:
            guard idea.ideaID.utf8.elementsEqual(ideaID.utf8) else { throw IdeasError.unexpected }
            prepareList()
            let full = PhoneIdea(idea)
            if let machine, machine == listMachine, !isPending(ideaID),
               let listed = saved.first(where: { $0.id == ideaID }) {
                guard listed.createdMs == full.createdMs, listed.editedMs <= full.editedMs else { throw IdeasError.unexpected }
                // Recheck the open detail if this answer disappears from a later, possibly capped list.
                list(full)
            } else {
                transcripts[idea.ideaID] = idea.transcript.isEmpty ? nil : idea.transcript
            }
            return full
        case .error(let error)?: throw IdeasError.refused(error.message)
        default: throw IdeasError.unexpected
        }
    }

    /// One save on its way (CONTRACTS-15.md 4.2): the photos that this run
    /// did not send yet, one at a time and in order, then `save_idea`. A
    /// photo that the host does not have (`FAILED_PRECONDITION`): every
    /// photo of the idea is sent again once, then the save. Only an answer `idea` for the version that
    /// waits takes it out of the file (4.3); a version that came while this
    /// one was on its way goes next.
    private func send(_ idea: PhoneIdea) async {
        let requested = x.hostVersion
        defer {
            sending.remove(idea.ideaID)
            if let waiting = pending.first(where: { $0.ideaID == idea.ideaID }), waiting != idea { send() }
        }
        do {
            guard try await sendPhotos(of: idea, onHost: Set(saved.first { $0.ideaID == idea.ideaID }?.photos.map(\.photoID) ?? [])) else {
                return
            }
            var result = try await host.run(.saveIdea(idea.command))
            if case .error(let error)? = result.result, error.code == .failedPrecondition, !idea.photos.isEmpty {
                // The host lacks a photo (its unplaced photos go after 7 days): every photo of
                // the idea goes again, once, so that one save fixes them all.
                ideasLog.notice("save_idea \(idea.ideaID, privacy: .public) lacks a photo: \(error.message, privacy: .public)")
                sentPhotos.subtract(idea.photos.map(\.photoID))
                guard try await sendPhotos(of: idea, again: idea.photos) else { return }
                result = try await host.run(.saveIdea(idea.command))
            }
            switch result.result {
            case .idea(let stored)?:
                took(PhoneIdea(stored), for: idea, owner: requested)
            case .error(let error)?:
                ideasLog.error("save_idea \(idea.ideaID, privacy: .public) refused: \(error.message, privacy: .private)")
                refused[idea.ideaID] = error.message
            default:
                ideasLog.error("save_idea \(idea.ideaID, privacy: .public) got another result")
            }
        } catch {
            // Stopped or never connected: it stays in the file for the next connection.
            ideasLog.notice("save_idea \(idea.ideaID, privacy: .public) waits: \(String(describing: error), privacy: .public)")
        }
    }

    /// The line of an idea that a host of part 11 cannot save: it knows no
    /// photo and no edit (4.2, "An older host").
    nonisolated static let olderHost = "Your Mac runs an older Bastion. Update it to save this change."

    /// Sends the photos of `idea` with `put_idea_photo`: those this run has
    /// not sent and the host did not list (`onHost`), or every one of
    /// `again`. A photo with no file here is left to the host, which has it
    /// when it listed it; sent again, it fails the save. False when the
    /// host refused one: its reason is kept on the idea.
    private func sendPhotos(of idea: PhoneIdea, onHost: Set<String> = [], again: [PhoneIdeaPhoto]? = nil) async throws -> Bool {
        let wanted = again ?? idea.photos.filter { !sentPhotos.contains($0.photoID) && !onHost.contains($0.photoID) }
        for photo in wanted {
            guard let data = try photos.read(photo.photoID) else {
                guard again != nil else { continue }
                ideasLog.error("photo \(photo.photoID, privacy: .public) of idea \(idea.ideaID, privacy: .public) has no file")
                refused[idea.ideaID] = IdeasError.photoGone.description
                return false
            }
            var put = BNPutIdeaPhoto()
            put.photoID = photo.photoID
            put.ideaID = idea.ideaID
            put.mediaType = "image/jpeg"
            put.width = UInt32(clamping: photo.width)
            put.height = UInt32(clamping: photo.height)
            put.data = data
            let result = try await host.run(.putIdeaPhoto(put))
            switch result.result {
            case .ideaPhoto?:
                sentPhotos.insert(photo.photoID)
            case .error(let error)?:
                ideasLog.error("put_idea_photo \(photo.photoID, privacy: .public) refused: \(error.message, privacy: .public)")
                refused[idea.ideaID] = Self.isOlderHost(error) ? Self.olderHost : error.message
                return false
            default:
                ideasLog.error("put_idea_photo \(photo.photoID, privacy: .public) got another result")
                refused[idea.ideaID] = IdeasError.unexpected.description
                return false
            }
        }
        return true
    }

    /// An older host answers a command it does not know with
    /// `INVALID_ARGUMENT` and one of these, word for word: "the command has
    /// no body" on protocol 2 (`term/src/registry.rs`), "This command needs
    /// protocol 2." on protocol 1 (`net/src/conn.rs`). No other answer is.
    nonisolated static let olderHostAnswers: Set<String> = ["the command has no body", "This command needs protocol 2."]

    nonisolated static func isOlderHost(_ error: BNError) -> Bool {
        error.code == .invalidArgument && olderHostAnswers.contains(error.message)
    }

    /// The host answered `stored` for the version `sent`. A host that kept
    /// no edit time or no link is an older one: the idea stays, with its
    /// reason. Else the list gets the stored idea, and the file loses the
    /// version that waits only when it is the one answered (4.3), or older
    /// than what the host holds.
    private func took(_ stored: PhoneIdea, for sent: PhoneIdea, owner: Int) {
        // The link tells only when the host answers this very edit: a newer
        // edit on the host may have removed it.
        if stored.editedMs < sent.editedMs || (stored.editedMs == sent.editedMs && !sent.url.isEmpty && stored.url.isEmpty) {
            ideasLog.error("idea \(sent.ideaID, privacy: .public) went to an older host: kept on the phone")
            refused[sent.ideaID] = Self.olderHost
            return
        }
        let waiting = pending.first { $0.ideaID == sent.ideaID }
        if let waiting, waiting.editedMs <= stored.editedMs {
            pending.removeAll { $0.ideaID == sent.ideaID }
            writeFile()
        }
        refused[sent.ideaID] = nil
        if owner == x.hostVersion {
            list(stored)
            if waiting == sent { notices.answered(stored, sent: sent, owner: owner) }
        }
        // The files of the photos that an edit took out, unless a version
        // that still waits has them again.
        let inUse = Set(stored.photos.map(\.photoID) + (pending.first { $0.ideaID == sent.ideaID }?.photos.map(\.photoID) ?? []))
        if let gone = dropped[sent.ideaID] {
            for photoID in gone where !inUse.contains(photoID) { photos.remove(photoID) }
            dropped[sent.ideaID] = gone.intersection(inUse).isEmpty ? nil : gone.intersection(inUse)
        }
    }

    /// The host answered `idea`: out of the file, into the list.
    private func keep(_ idea: PhoneIdea) {
        pending.removeAll { $0.ideaID == idea.ideaID }
        refused[idea.ideaID] = nil
        writeFile()
        list(idea)
    }

    /// Into the list as the host keeps it, newest first.
    private func list(_ idea: PhoneIdea) {
        prepareList()
        guard !removed.contains(idea.id) else { return }
        // The list does not hold transcripts: `read_idea` gives it.
        var listed = idea
        if !idea.transcript.isEmpty { transcripts[idea.ideaID] = idea.transcript }
        listed.transcript = ""
        answered[idea.ideaID] = listed
        listedIdeas.removeAll { $0.ideaID == idea.ideaID }
        listedIdeas.append(listed)
        listedIdeas.sort(by: Self.newestFirst)
    }

    func wasDeleted(_ id: String) -> Bool { owner == x.hostVersion && removed.contains(id) }

    func deletable(_ idea: PhoneIdea, on machine: PhoneMachineLink.ID) -> Bool {
        guard presenting?.sheet == nil, presenting?.viewing == nil,
              list == .loaded, listMachine == machine, machine == host.deletionMachine(),
              !wasDeleted(idea.id), pendingWriteIssue == nil, !isPending(idea.id),
              refused[idea.id] == nil, !sending.contains(idea.id), !x.startingBuild(of: idea.id),
              saved.count(where: { $0.id == idea.id }) == 1,
              var exact = saved.first(where: { $0.id == idea.id }) else { return false }
        exact.transcript = idea.transcript
        guard exact == idea, exact.title.utf8.elementsEqual(idea.title.utf8) else { return false }
        let ids = Set(idea.photos.map(\.photoID))
        guard ids.count == idea.photos.count, ids.allSatisfy(BastionID.isValid) else { return false }
        if ids.isEmpty { return true }
        return !(pending + saved).contains { other in
            other.id != idea.id && other.photos.contains { ids.contains($0.photoID) }
        } && !dropped.values.contains { !$0.isDisjoint(with: ids) }
    }

    /// Called only after a bound done or a confirmed NOT_FOUND for a missing
    /// answer. Do not write the pending file or touch another idea's photos.
    func forgetDeleted(_ idea: PhoneIdea, on machine: PhoneMachineLink.ID, refreshing: Bool = false) -> Bool {
        guard deletable(idea, on: machine) else { return false }
        if !refreshing { listing = nil }
        removed.insert(idea.id)
        listedIdeas.removeAll { $0.id == idea.id }
        answered[idea.id] = nil
        transcripts[idea.id] = nil
        for id in idea.photos.map(\.photoID) {
            removedPhotos.insert(id)
            reads[id]?.cancel()
            pictures.forget(id)
            sentPhotos.remove(id)
            photos.remove(id)
        }
        return true
    }

    /// list_ideas has a byte cap and no truncation flag. An omitted answer
    /// remains visible until this same Mac says the idea is absent.
    private func reconcile(_ idea: PhoneIdea, on machine: PhoneMachineLink.ID, visit: UUID) async {
        guard deletable(idea, on: machine) else { return }
        var read = BNReadIdea()
        read.ideaID = idea.id
        do {
            let result = try await host.run(.readIdea(read))
            guard !Task.isCancelled, listing == visit, answered[idea.id] == idea,
                  deletable(idea, on: machine) else { return }
            switch result.result {
            case .error(let error)? where error.code == .notFound:
                _ = forgetDeleted(idea, on: machine, refreshing: true)
            case .idea(let latest)? where latest.ideaID == idea.id && latest.createdMs == idea.createdMs && latest.editedMs >= idea.editedMs:
                list(PhoneIdea(latest))
            default:
                ideasLog.error("The Mac did not verify an idea missing from its list.")
            }
        } catch {
            ideasLog.error("Cannot verify a missing idea: \(String(describing: error), privacy: .private)")
        }
    }

    // MARK: Photos (CONTRACTS-15.md 4.2)

    /// The bytes of one photo: from `idea-photos/` when the phone has it,
    /// else read from the host once (`read_idea_photo`) and kept there, so
    /// that it is never read again. Throws `notConnected` at once when the
    /// host is not ready.
    func photoData(_ photoID: String) async throws -> Data {
        if owner == x.hostVersion, removedPhotos.contains(photoID) { throw IdeasError.photoGone }
        if let data = try photos.read(photoID) { return data }
        if let reading = reads[photoID] { return try await reading.value }
        let reading = Task { [host, photos, x, requested = x.hostVersion] () async throws -> Data in
            guard host.isReady() else { throw IdeasError.notConnected(host: host.name()) }
            var read = BNReadIdeaPhoto()
            read.photoID = photoID
            let result = try await host.run(.readIdeaPhoto(read))
            try Task.checkCancellation()
            guard requested == x.hostVersion else { throw XStore.hostChanged }
            switch result.result {
            case .ideaPhotoData(let photo)?:
                do {
                    try photos.write(photo.data, photoID: photoID)
                } catch {
                    ideasLog.error("photo \(photoID, privacy: .public) cannot be kept: \(String(describing: error), privacy: .public)")
                }
                return photo.data
            case .error(let error)?:
                throw IdeasError.refused(error.message)
            default:
                throw IdeasError.unexpected
            }
        }
        reads[photoID] = reading
        defer { reads[photoID] = nil }
        return try await reading.value
    }

    // MARK: The shared inbox (CONTRACTS-15.md 4.7)

    /// Takes what the share extension left, in the order it came: the
    /// photos move into `idea-photos/`, each idea into the pending file (or,
    /// when the extension sent it already, into the list alone), and only
    /// then are the items removed from the inbox, so that a crash loses
    /// nothing. An item whose photos did not all move stays in the inbox
    /// and is tried again next time; one whose idea waits in the file
    /// already (taken before, maybe edited since) only leaves the inbox.
    /// Then the file goes out. At each start and each time the app comes to
    /// the front, before anything else of the Ideas tab.
    func takeShared() {
        guard let inbox else { return }
        let items: [SharedItem]
        do {
            items = try inbox.items()
        } catch {
            ideasLog.error("the shared inbox cannot be read: \(String(describing: error), privacy: .public)")
            return
        }
        guard !items.isEmpty else { return }
        var taken: Set<String> = []
        for item in items {
            let idea = PhoneIdea(shared: item)
            // Never in place of a version that waits: the owner may have edited it.
            if isPending(idea.ideaID) {
                taken.insert(idea.ideaID)
                continue
            }
            // Only the photos whose ID is valid: no path is made from another.
            for photo in idea.photos {
                do {
                    try photos.take(inbox.photoURL(photo.photoID), photoID: photo.photoID)
                } catch {
                    ideasLog.error("shared photo \(photo.photoID, privacy: .public) cannot be moved: \(String(describing: error), privacy: .public)")
                }
            }
            guard idea.photos.allSatisfy({ photos.has($0.photoID) }) else {
                ideasLog.error("shared idea \(idea.ideaID, privacy: .public) stays in the inbox: a photo did not move")
                continue
            }
            if item.sent {
                list(idea)
            } else {
                pending.append(idea.cutToLimits)
            }
            taken.insert(idea.ideaID)
        }
        guard !taken.isEmpty else { return }
        do {
            try file.write(pending)
            pendingWriteIssue = nil
            try inbox.remove(taken)
        } catch {
            // The items stay in the inbox and come in again, in place, at the next start.
            ideasLog.error("the shared inbox cannot be taken in: \(String(describing: error), privacy: .public)")
        }
        send()
    }

    private func writeFile() {
        do {
            try file.write(pending)
            pendingWriteIssue = nil
        } catch {
            pendingWriteIssue = error.localizedDescription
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
