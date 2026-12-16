import CryptoKit
import Foundation
import BastionKit
import os

// Card A715. Fixture mode (CONTRACTS-7.md 9.3): `--fixture` gives `PhoneModel`
// one record, `fixture`, and a dialer whose transport answers as a host of
// protocol 2 from the sample data of card A701 (`SamplePhoneData.swift`). The
// connection is keyed, as every connection of the phone, so the fixture runs
// the same path as a real host.

#if DEBUG || targetEnvironment(simulator)
// Compiled only where `--fixture` is read (`PhoneRoot.readsArguments`): a
// release build for a phone holds no fixture and no fixture key.

/// The fixture host: its record, its keys and its folder.
enum FixtureHost {
    /// Card A725. The defaults of a fixture run, cleared at its start.
    static let defaultsSuite = "bastion.fixture"

    /// The ID of the one record of fixture mode.
    static let recordID = "fixture"

    // Keep the sample's readable navigation IDs. Only the checked Git commands
    // use their UUID counterparts, shared by this in-memory client and host.
    private static let shipIDs = (space: BastionID.make(), project: BastionID.make(),
                                  organization: BastionID.make(), login: BastionID.make())

    static func checkedShipIDs(_ target: inout BNPullMergeTarget, ownerCreated: inout UInt64) {
        guard target.workspaceID == PhoneShipSample.readyID, target.projectID == "proj-fixture",
              target.organizationID == "org-fixture", target.gitLoginID == "login-fixture" else { return }
        target.workspaceID = shipIDs.space
        target.projectID = shipIDs.project
        target.organizationID = shipIDs.organization
        target.gitLoginID = shipIDs.login
        if target.projectCreatedMs == 0 { target.projectCreatedMs = FixtureContent.firstTurnMs }
        if ownerCreated == 0 { ownerCreated = FixtureContent.firstTurnMs }
    }
    /// The `host_id` of the pair `host` of `tests/fixtures/keys/vectors.json`.
    static let hostID = "3f2b8c1e-5d4a-4e6f-9b7c-2a1d0e9f8c7b"
    /// The public key of that pair (65 bytes, SEC1 uncompressed), as hex: the
    /// `hostKey` of the record.
    static let hostKeyHex =
        "045f43d109913a1ba33c4d88ec0aa87aa86757fb23ae7463a70ee15770c1c407a4"
        + "8347636f4913b029366536b5e886c7b4142492f4776eb5e1da68cb8b3f4b2c5e"
    /// The private scalar of that pair, as hex: the fixture signs its
    /// `key_challenge` with it. This key and the public key above are the test
    /// vectors of the repository, not a secret; they stand here and nowhere else.
    static let hostScalarHex = "d7f41ea14de2689ecbdbe2e9fa9d83ae8cc3999bf67aad87109736ed584b8a2a"
    /// Where the record points: `127.0.0.1:<PORT_STABLE>`. Nothing listens
    /// there; `FixtureDialer` never opens a socket.
    static let endpoint = URL(string: "ws://127.0.0.1:\(Limits.portStable)\(Limits.socketPath)")

    /// The record `fixture`: name "Home Mac", short name "Home", color
    /// "#4ade80" (`PhoneMachine.home`), the endpoint above, the device ID
    /// "00000000-0000-4000-8000-000000000001", `firstHostID` = `hostID` and
    /// `hostKey` = `hostKeyHex`.
    static var record: HostRecord {
        // `endpoint` is a constant that parses; the fallback is never taken.
        let target = endpoint.map { HostRecord.Endpoint.webSocket(url: $0) } ?? .local(socketPath: "")
        var record = HostRecord(
            id: recordID, name: PhoneMachine.home.name, shortName: PhoneMachine.home.shortName, colorHex: "#4ade80", endpoint: target,
            deviceID: deviceID)
        record.firstHostID = hostID
        record.hostKey = hostKeyHex
        return record
    }

    /// The model and the effort of every chat, as a host sends them: IDs.
    /// `ChatRows` shows them as "Opus 5.5" and "Extra high".
    static let chatModelID = "opus"
    static let chatEffortID = "xhigh"
    /// The model of the agent's text, as the agent reports it.
    static let itemModel = "claude-opus-5-5"

    /// The device ID of the one record.
    static let deviceID = "00000000-0000-4000-8000-000000000001"

    /// Card A1803: what X's address of a sample author's photo, or of a
    /// photo of a quoted post, gives, as the fixture has no network to X.
    @Sendable static func xPicture(_ url: URL) async throws -> Data {
        let image = PhoneXSample.image(of: XPictureID.avatar(url))
            ?? PhoneXSample.image(of: XPictureID.media(url.deletingPathExtension().lastPathComponent))
        guard let data = IdeaSampleImages.jpeg(image) else { throw XMediaError.status(404) }
        return data
    }

    /// `MemoryDeviceKeys` with a key under `recordID`. The fixture host takes
    /// any `key_proof`.
    static func keys() throws -> MemoryDeviceKeys {
        let keys = MemoryDeviceKeys()
        _ = try keys.makeKey(account: recordID)
        _ = try keys.makeKey(account: awayRecord.id)
        return keys
    }

    /// Card A3101, `--away-mac`: a second record, "Work Mac", on a tailnet
    /// address that never answers (`FixtureAwayDialer`), so the app shows
    /// "Can't reach Work Mac" and the machines sheet has a Mac of each kind.
    static var awayRecord: HostRecord {
        var record = HostRecord(
            id: "fixture-away", name: PhoneMachine.work.name, shortName: PhoneMachine.work.shortName, colorHex: "#f59e0b",
            endpoint: awayEndpoint.map { .webSocket(url: $0) } ?? .local(socketPath: ""), deviceID: deviceID)
        record.firstHostID = hostID
        record.hostKey = hostKeyHex
        return record
    }

    static let awayEndpoint = URL(string: "ws://100.101.102.103:\(Limits.portStable)\(Limits.socketPath)")

    /// The dialer of an endpoint in fixture mode: the away Mac never
    /// answers, every other endpoint is the fixture host. `chief` (card
    /// A3000, `--fixture --chief`): the host knows Chief.
    static func dialer(_ url: URL, newer: Bool = false, chief: Bool = false) -> any TransportDialer {
        if FixtureToolComparison.enabled {
            return FixtureDialer(world: FixtureWorld(newer: newer, chief: chief), comparison: url == awayEndpoint ? .work : .home)
        }
        if url == awayEndpoint { return FixtureAwayDialer() }
        return FixtureDialer(world: FixtureWorld(newer: newer, chief: chief))
    }

    /// Where the app keeps the folder of fixture mode: a temporary folder,
    /// never Application Support.
    static let parent = FileManager.default.temporaryDirectory.appendingPathComponent("bastion-fixture")

    /// The folder `<parent>/fixture`: what an older start left there is
    /// removed first, then the folder is made with a `hosts.json` that holds
    /// `record` alone, and no `pairing.json`. The folder of a `PhoneModel` of
    /// fixture mode. The app passes `parent`; tests a temp folder.
    static func folder(in parent: URL, away: Bool = false) throws -> PhoneFolder {
        let url = parent.appendingPathComponent(recordID)
        let files = FileManager.default
        if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        let folder = PhoneFolder(url: url)
        let records = FixtureToolComparison.enabled ? [record, FixtureToolComparison.record] : (away ? [record, awayRecord] : [record])
        try folder.records.save(records)
        return folder
    }
}


/// A `TransportDialer` whose transport answers as a host of protocol 2 from
/// the sample data of card A701 (9.3). It is a host without an agent: it
/// keeps the chats, the terminals and what the owner does to them in one
/// `FixtureWorld`, which all its connections share, so a reconnect finds what
/// the owner did before.
///
/// - Handshake, as 3.2 says. `hello`: a range of versions that does not hold 2
///   gets `reject` `UPDATE_REQUIRED` with the range; a bad range, a
///   `client_nonce` of another length, a `device_id`, a `token` or a `resume`
///   gets `goodbye` `BAD_FRAME`. Else a `key_challenge` signed with
///   `hostScalarHex` that lists `127.0.0.1` in `addresses`. After it any frame
///   but `key_proof` gets `goodbye` `BAD_FRAME`. Any `key_proof`: a `welcome`
///   of protocol 2, host name "Home Mac", `features` `["terminals"]`. After
///   `welcome`: `hello`, `key_proof`, `pair_request`
///   and `pair_cancel` get `goodbye` `BAD_FRAME`.
/// - `ping`: `pong`. Commands: `send_prompt` a `prompt { prompt_id, ACCEPTED }`
///   and then the stored events of the prompt (accepted, delivered, the
///   message of the owner), so that it leaves the queue and shows in the chat;
///   nothing answers it, the fixture has no agent. `answer_approval` `done`, then
///   `approval_resolved` and a `session_state` `IDLE` in the chat and a
///   `chat_upserted` with no pending approval. `resize_terminal` `done`, then
///   `terminal_upserted` with the new size. `read_events` the stored events
///   before `before_seq` (none when there are none). Every other command of the
///   phone (`interrupt_chat`, `set_presence`) `done`. Input of a terminal comes
///   back as its output, as a shell echoes it.
/// - Card A3000, part 30. A world made with `chief` (`--fixture --chief`) is a
///   host that knows Chief: its snapshot holds the sample of `ChiefSamples`
///   (the held action and the draft, the three items, the three plans; no home
///   yet), the failed action follows it as one event the first time, and the
///   nine commands of CONTRACTS-30.md 2.3 are answered at once by
///   `ChiefSampleHost`, each with its `host` events. `open_chief` makes
///   Chief's project, its workspace and its two threads, which then take a
///   `create_chat` and a `session:` stream as any chat. Without `chief` the
///   host is older than part 30: its snapshot says nothing of Chief and each
///   of the nine is refused with `INVALID_ARGUMENT`.
/// - `host`: a reset whose snapshot holds the organization
///   `PhoneSample.organization`, one project, and one ready workspace for
///   each of `PhoneSample.workspaces` with its `id`, `name` and `branch`,
///   all on this one host (one record holds one machine, so the Work Mac
///   rows of the sample show Home Mac). Each workspace has one chat, ID
///   "chat-<workspace id>", whose record gives the state of the sample:
///   `needsYou`: `pending_approvals` 1; `working`: state `RUNNING`;
///   `unread`: `last_seq` 1 (one stored text); `idle` and `failed`: `last_seq` 0,
///   idle (the phone shows "failed" only for a chat that it watched, 9.1, so
///   the Scaleway row shows idle). The workspace `PhoneSample.chatWorkspace`
///   has in its place the three chats of `PhoneChatSample.tabs` (IDs and
///   titles of the tabs; the first waits for an approval, the second runs). The
///   terminals of `PhoneTerminalSample.tabs` (IDs and titles), on that
///   workspace, 80 by 24. The ages count back from the time when the dialer
///   was made.
/// - `session:<chat>`, for each chat that the snapshot lists: a reset with the
///   record of the chat and `seq` 0, then the stored events of the chat, `last_seq`
///   of them. For the first tab these are the conversation of
///   `PhoneChatSample.blocks`, the last of them the `approval_requested`
///   (`Bash`, the command of the sample, options `ALLOW_ONCE` and `DENY`) that
///   is also in `pending_approvals`. With a position: `resume_current` at the
///   end, the missing events after `resume_delta` behind it, a new reset
///   (`AHEAD`, `NEW_EPOCH`) else. A chat that the snapshot does not list:
///   `stream_error` `NOT_FOUND`.
/// - `term:<id>`: a reset of 80 by 24 with the snapshot of the terminal (for
///   the first tab the bytes of `PhoneTerminalSample.bytes`, split into frames
///   of at most `Limits.maxTerminalPayload`), `resume_current` for a position at
///   its end. Another ID: `stream_error` `NOT_FOUND`. When the sample bytes
///   cannot be loaded: `stream_error` `INTERNAL`.
///
/// Its `endpoint` is `FixtureHost.endpoint`.
struct FixtureDialer: TransportDialer {
    let world: FixtureWorld
    let comparison: FixtureToolComparison?

    init() {
        self.init(world: FixtureWorld())
    }

    init(world: FixtureWorld, comparison: FixtureToolComparison? = nil) {
        self.world = world
        self.comparison = comparison
    }

    var endpoint: URL? { comparison == .work ? FixtureHost.awayEndpoint : FixtureHost.endpoint }

    func dial() async throws -> any Transport {
        if let failure = world.failure { throw failure }
        return try FixtureTransport(world: world, comparison: comparison)
    }
}

/// Card A3101. The dialer of `FixtureHost.awayRecord`: a Mac that is asleep.
struct FixtureAwayDialer: TransportDialer {
    var endpoint: URL? { FixtureHost.awayEndpoint }

    func dial() async throws -> any Transport {
        throw FixtureError(description: "Work Mac does not answer: the fixture keeps it asleep")
    }
}

/// What the fixture host cannot answer from the sample data.
struct FixtureError: Error, CustomStringConvertible {
    var description: String
}

/// What one command changed, for the connection that sent it.
struct FixtureChange: Sendable {
    /// The chat that got `events`.
    var chatID: String?
    var events: [BNAgentEvent] = []
    /// The new record of that chat.
    var chat: BNChat?
    /// The new record of a terminal.
    var terminal: BNTerminalInfo?
    /// The new record of a workspace.
    var workspace: BNWorkspace?
    /// The number of the `host` event that tells it, 0 for none.
    var hostSeq: UInt64 = 0
}

/// Card A1501: a refusal of the fixture host, with the code of a host.
struct FixtureRefusal: Error, Equatable {
    var code: BNErrorCode
    var message: String
}

/// Card A1501: one photo that the fixture host keeps. A sample photo has
/// no bytes here: they are drawn when read.
struct FixturePhoto: Sendable {
    var ideaID: String
    var listed: BNIdeaPhoto
    var data: Data?
}

/// Card A1805: the owner's two marks of a post on the fixture host.
struct FixtureXMarks: Sendable {
    /// 0: not read.
    var readMs: Int64 = 0
    /// Empty: none.
    var category = ""
}

/// The state of the fixture host, the same for all its connections.
actor FixtureWorld {
    let machineLoad: FixtureMachineLoad?
    let usageMove: Bool
    let phoneAlerts: FixturePhoneAlerts?
    private(set) var agentChecks: [BNCheckAgent] = []

    func checkAgent(_ request: BNCheckAgent, on machine: FixtureToolComparison) -> BNAgentStatus? {
        agentChecks.append(request)
        guard var status = AgentSamples.statuses[request.agentID], status.account == request.account else { return nil }
        if machine == .work, request.agentID == "codex" { status.login = .loggedIn }
        return status
    }

    /// The epoch of every stream.
    static let epoch: UInt32 = 1

    private var base: BNHostSnapshot
    private var checkedMerges = false
    private(set) var savedArtifacts = BNSavedArtifacts()
    private var artifactArchive: BNWorkspace?
    private var chats: [BNChat]
    private var terminals: [BNTerminalInfo]
    private var stored: [String: [BNAgentEvent]]
    private var hostSeq: UInt64 = 1
    private var sleepMode = BNKeepAwake.off
    private var newChatMode = "ordered"
    private var newChatRevision = ""
    private var resetWindow = "any"
    private var resetRevision = ""

    func sleepHealth(_ value: BNKeepAwake? = nil) -> BNMachineHealth {
        if let value { sleepMode = value }
        var health = MachineHealthSample.health(.healthy)
        health.keepAwake = sleepMode
        if sleepMode == .off, let index = health.comeBack.firstIndex(where: { $0.id == "sleep" }) {
            health.awakeHeld = false
            health.comeBack[index].state = .off
            health.comeBack[index].good = false
            health.comeBack[index].value = "Sleeps when macOS decides"
        }
        return health
    }
    private var echoed: [String: Data] = [:]
    /// Card A1001: the ideas of the host, by ID.
    private var ideas: [String: BNIdea] = [:]
    /// Card A1501: the photos of the ideas, by photo ID, with their bytes.
    /// The sample ones read their bytes from the drawn pictures.
    private var photos: [String: FixturePhoto] = [:]
    /// Card A1101: the talks of the host, newest first by their last part,
    /// and its voice settings (none stored at first, as a new host).
    private var talks: [BNTalk] = []
    private var voiceSettings: BNVoiceSettings = FixtureContent.defaultVoiceSettings
    /// Card A2803: the dictation slot of the voice agent; empty is the first choice.
    private var dictation = ""
    /// Card A1803: the posts of X are dated from this moment, as the ideas;
    /// the account, the syncs so far, and the asks, newest first.
    private let xNow: Date
    private var xAccount: BNXAccount
    private var syncs = 0
    private var asks: [BNAsk]
    /// Card A1805: the owner's marks of the sample posts, by post
    /// (CONTRACTS-18.md 11.1). A post with none is not read and has no category.
    private var xMarks: [String: FixtureXMarks]
    private var chatsMade = 0
    private var workspacesMade = 0
    /// The Ship sheet: the branch of each workspace and the words of its pull request, as the host and GitHub keep
    /// them (`PhoneShipSample`), and the pull requests made here.
    private var gits: [String: BNGitState] = [:]
    private var archiveCheckpoints: [String: FixtureArchive] = [:]
    private var lastArchiveMs: [String: UInt64] = [:]
    private var pullWords: [String: BNPullRequestDetails] = [:]
    private var pullsMade: UInt32 = 0
    private var gitSeq: UInt64 = 0
    /// Card A3000: the host of Chief's sample. `nil`: a host older than part 30.
    private var chief: ChiefSampleHost?
    /// The failed action of the sample was told, after the first snapshot.
    private var chiefFailedTold = false
    private var memory: BNOwnerMemories?
    private(set) var memoryReads = 0
    private var habitBook: BNHabitBook?
    private(set) var habitReads = 0
    private let terminalSample: Result<Data, any Error>
    let usage: FixtureUsage?
    /// Set when the sample cannot be built: the dial fails with it.
    let failure: FixtureError?

    /// `newer` (card A725, `--fixture --newer-host`): a host of a newer
    /// schema. Its snapshot holds a state, and its approval an option, that
    /// this build does not know (CONTRACTS-7.md 2.6). `chief` (card A3000,
    /// `--fixture --chief`): a host that knows Chief, with the sample of
    /// `ChiefSamples` dated from `now`.
    init(now: Date = Date(), terminalSample: Result<Data, any Error> = PhoneTerminalSample.bytes, newer: Bool = false, chief: Bool = false,
         ownerMemory: Bool = ProcessInfo.processInfo.arguments.contains("--fixture-owner-memory"),
         habits: Bool = ProcessInfo.processInfo.arguments.contains("--fixture-habits"),
         machineLoad: FixtureMachineLoad? = FixtureMachineLoad.enabled,
         phoneAlerts: FixturePhoneAlerts? = FixturePhoneAlerts.enabled,
         usageMove: Bool = ProcessInfo.processInfo.arguments.contains("--fixture-usage-move"),
         railWait: Bool = ProcessInfo.processInfo.arguments.contains("--fixture-rail-wait"),
         workspacePins: Bool = ProcessInfo.processInfo.arguments.contains("--fixture-workspace-pins")) {
        self.machineLoad = machineLoad
        self.usageMove = usageMove
        self.phoneAlerts = phoneAlerts
        self.terminalSample = terminalSample
        if ownerMemory { memory = BNOwnerMemories() }
        if habits { habitBook = BNHabitBook() }
        xNow = now
        xAccount = PhoneXSample.account(now: now)
        asks = FixtureContent.asks(now: now)
        xMarks = FixtureContent.xMarks(now: now)
        do {
            let content = try FixtureContent.make(now: now, usageMove: usageMove, railWait: railWait,
                                                  workspacePins: workspacePins, habits: habits)
            usage = FixtureUsage(content)
            base = content.snapshot
            if FixtureTransport.artifactFixture, let project = content.snapshot.projects.first,
               let page = FixtureTransport.artifactPages.last {
                var archive = BNWorkspace()
                archive.workspaceID = BastionID.make()
                archive.projectID = project.projectID
                archive.name = "Trail notes"
                archive.createdMs = FixtureContent.firstTurnMs
                archive.state = .archived
                archive.archivedMs = Self.ms(now)
                base.workspaces.append(archive)
                artifactArchive = archive
                savedArtifacts.revision = BastionID.make()
                savedArtifacts.entries = [Self.saved(page, from: archive, at: FixtureContent.secondTurnMs)]
            }
            if ProcessInfo.processInfo.arguments.contains("--fixture"),
               ProcessInfo.processInfo.arguments.contains("--fixture-idea-delete") {
                base.supportsIdeaDeletion = true
            }
            if ProcessInfo.processInfo.arguments.contains("--fixture-ask-chat"),
               let chat = content.snapshot.chats.first(where: { $0.chatID == "tab-badge" }),
               let space = content.snapshot.workspaces.first(where: { $0.workspaceID == chat.workspaceID }),
               let index = asks.firstIndex(where: { $0.workspaceID == space.workspaceID }) {
                asks[index].projectID = space.projectID
                asks[index].agent = chat.agent
                asks[index].chatID = chat.chatID
            }
            if ProcessInfo.processInfo.arguments.contains("--fixture-hub-retry") {
                var server = BNMcpServer()
                server.serverID = BastionID.make()
                server.name = "docs"
                server.enabled = true
                server.transport = .http
                server.state = .failed
                server.error = "The server could not be reached."
                base.mcpServers = [server]
            }
            chats = content.snapshot.chats
            terminals = content.snapshot.terminals
            stored = content.stored
            if newer {
                // A state of a git login that no build of this schema has. The phone shows no git login.
                var login = BNGitLogin()
                login.gitLoginID = "login-newer"
                login.state = .UNRECOGNIZED(9)
                base.gitLogins.append(login)
                stored = stored.mapValues { events in
                    events.map { event in
                        guard case .approvalRequested(var request)? = event.body else { return event }
                        request.options.append(.UNRECOGNIZED(9))
                        var newer = event
                        newer.approvalRequested = request
                        return newer
                    }
                }
            }
            for space in base.workspaces {
                var git = PhoneShipSample.git(of: space.workspaceID)
                git.branch = space.branch
                if space.workspaceID == FixtureChanges.id {
                    if FixtureChanges.historyEnabled { git.ahead = 2 }
                    git.linesAdded = UInt32(FixtureChanges.summary.added)
                    git.linesRemoved = UInt32(FixtureChanges.summary.removed)
                }
                gits[space.workspaceID] = git
                pullWords[space.workspaceID] = PhoneShipSample.details(of: space.workspaceID, now: now)
            }
            ideas = FixtureContent.ideas(now: now)
            if ProcessInfo.processInfo.arguments.contains("--fixture-ask-source"),
               let source = ideas[PhoneIdeasSample.leaguesID],
               let index = asks.firstIndex(where: { $0.sourceID == source.ideaID }) {
                base.supportsIdeaDeletion = true
                // The independent picture samples otherwise date the build before the idea.
                asks[index].createdMs = source.createdMs
            }
            photos = FixtureContent.photos()
            talks = FixtureContent.talks(now: now)
            if chief {
                self.chief = ChiefSampleHost(
                    nowMs: Self.ms(now), organizationID: base.organizations.first?.organizationID ?? "", workspaces: base.workspaces)
            }
            failure = nil
        } catch {
            usage = nil
            base = BNHostSnapshot()
            chats = []
            terminals = []
            stored = [:]
            failure = FixtureError(description: "the fixture sample cannot be built: \(error)")
        }
    }

    /// The snapshot of the `host` stream and the number of its last event.
    func hostState() -> (snapshot: BNHostSnapshot, seq: UInt64) {
        var snapshot = base
        snapshot.chats = chats
        snapshot.terminals = terminals
        // Card A3000: the four fields of part 30. The level of a workspace is in its own record (`told`).
        chief?.fill(&snapshot)
        return (snapshot, hostSeq)
    }

    private static func saved(_ page: BNFileContent, from space: BNWorkspace, at time: UInt64) -> BNSavedArtifact {
        var saved = BNSavedArtifact()
        saved.savedID = BastionID.make()
        saved.source.workspaceID = space.workspaceID
        saved.source.workspaceCreatedMs = space.createdMs
        saved.source.path = page.path
        saved.savedMs = time
        saved.revision = page.revision
        saved.bytes = page.bytes
        return saved
    }

    func archivedSource(_ id: String, created: UInt64, archived: UInt64) -> BNWorkspace? {
        guard let space = artifactArchive, space.workspaceID == id, space.createdMs == created,
              space.archivedMs == archived, base.workspaces.contains(space) else { return nil }
        return space
    }

    func changeSavedArtifact(_ request: BNChangeSavedArtifact, archivedMs: UInt64? = nil) -> BNSavedArtifacts? {
        guard request.expectedRevision == savedArtifacts.revision else { return nil }
        switch request.action {
        case .save(let add):
            let space: BNWorkspace?
            if let archivedMs {
                space = archivedSource(add.source.workspaceID, created: add.source.workspaceCreatedMs, archived: archivedMs)
            } else {
                space = base.workspaces.first {
                    $0.workspaceID == add.source.workspaceID && $0.createdMs == add.source.workspaceCreatedMs && $0.state == .ready
                }
            }
            let pages = archivedMs == nil ? FixtureTransport.artifactPages : FixtureTransport.archivePages
            guard let space, let page = pages.first(where: { $0.path.utf8.elementsEqual(add.source.path.utf8) }),
                  page.revision == add.revision, !savedArtifacts.entries.contains(where: { $0.source == add.source }) else { return nil }
            savedArtifacts.entries.append(Self.saved(page, from: space, at: Self.ms(.now)))
            savedArtifacts.entries.sort { $0.savedMs == $1.savedMs ? $0.savedID < $1.savedID : $0.savedMs > $1.savedMs }
        case .remove(let item):
            guard let index = savedArtifacts.entries.firstIndex(of: item) else { return nil }
            savedArtifacts.entries.remove(at: index)
        case nil: return nil
        }
        savedArtifacts.revision = BastionID.make()
        return savedArtifacts
    }

    // MARK: Chief (card A3000)

    private static func ms(_ date: Date) -> UInt64 {
        UInt64(max(0, date.timeIntervalSince1970) * 1000)
    }

    /// A `host` event of Chief with its number.
    typealias ChiefEvent = (seq: UInt64, event: BNHostEvent.OneOf_Event)

    func listHabits() -> BNHabitBook? {
        habitReads += 1
        guard var result = habitBook else { return nil }
        result.checkedMs = Self.ms(Date())
        return result
    }

    func readHabitActivity(_ request: BNReadHabitActivity) -> BNHabitActivity? {
        guard let book = habitBook, request.unknownFields.data.isEmpty,
              request.expectedRevision.utf8.elementsEqual(book.revision.utf8) else { return nil }
        var result = BNHabitActivity()
        result.revision = book.revision
        result.checkedMs = Self.ms(Date())
        // The isolated fixture produces manual reports without completing any tool calls.
        result.calls = Array(repeating: 0, count: Int(Limits.habitPastMs / Limits.habitBucketMs))
        return result
    }

    func changeHabit(_ request: BNChangeHabit) -> Bool {
        guard var book = habitBook, book.applyFixtureChange(request, to: base, now: Self.ms(Date())) else { return false }
        habitBook = book
        return true
    }

    func listMemory() -> BNOwnerMemories? {
        memoryReads += 1
        return memory
    }

    func changeMemory(_ request: BNChangeOwnerMemory) -> Bool {
        guard var list = memory, list.revision == request.expectedRevision else { return false }
        switch request.action {
        case .remember(var entry):
            guard !list.entries.contains(where: { $0.memoryID == entry.memoryID }) else { return false }
            let after = list.entries.firstIndex { $0.memoryID == request.afterID }
            guard request.afterID.isEmpty || after != nil else { return false }
            entry.learnedMs = Self.ms(Date())
            list.entries.insert(entry, at: after.map { $0 + 1 } ?? 0)
        case .revise(var entry):
            guard let index = list.entries.firstIndex(where: { $0.memoryID == entry.memoryID }) else { return false }
            entry.learnedMs = list.entries[index].learnedMs
            list.entries[index] = entry
        case .forgetID(let id):
            guard let index = list.entries.firstIndex(where: { $0.memoryID == id }) else { return false }
            list.entries.remove(at: index)
        case nil: return false
        }
        list.revision = BastionID.make()
        memory = list
        return true
    }

    /// One of the nine commands of part 30: its result, and the `host` events
    /// that tell what it changed. `nil` for a command of another part. A
    /// world with no Chief refuses each of the nine, as a host older than
    /// part 30 does not know them.
    func chiefCommand(_ command: BNCommand.OneOf_Body, now: Date) -> (result: BNCommandResult.OneOf_Result, events: [ChiefEvent])? {
        guard ChiefSampleHost.isCommand(command) else { return nil }
        guard let answer = chief?.answer(command, nowMs: Self.ms(now)) else {
            var error = BNError()
            error.code = .invalidArgument
            error.message = "This fixture host knows no Chief. Start the app with --fixture --chief."
            return (.error(error), [])
        }
        return (answer.result, answer.events.map(told))
    }

    /// The events that follow the first snapshot of a host with Chief: the
    /// action that failed, which no snapshot holds. Empty after that, and
    /// for a host with no Chief.
    func chiefAfterSnapshot() -> [ChiefEvent] {
        guard let chief, !chiefFailedTold else { return [] }
        chiefFailedTold = true
        return chief.afterSnapshot.map(told)
    }

    /// Gives an event its number, and keeps what it made: Chief's project,
    /// its workspace and its threads are then in the lists of the host, so
    /// that a thread takes a `session:` stream and its workspace a chat.
    private func told(_ event: BNHostEvent.OneOf_Event) -> ChiefEvent {
        switch event {
        case .projectUpserted(let project):
            base.projects.removeAll { $0.projectID == project.projectID }
            base.projects.append(project)
        case .workspaceUpserted(let workspace):
            if let index = base.workspaces.firstIndex(where: { $0.workspaceID == workspace.workspaceID }) {
                base.workspaces[index] = workspace
            } else {
                base.workspaces.append(workspace)
            }
        case .chatUpserted(let chat):
            chats.removeAll { $0.chatID == chat.chatID }
            chats.append(chat)
            if stored[chat.chatID] == nil { stored[chat.chatID] = [] }
        default:
            break
        }
        hostSeq += 1
        return (hostSeq, event)
    }

    func events(chat id: String) -> [BNAgentEvent]? { stored[id] }

    func prefer(_ request: BNPreferClaudeAccount) -> (BNOrganization, ChiefEvent)? {
        guard let index = base.organizations.firstIndex(where: { $0.organizationID == request.organizationID }),
              let changed = PhoneAccountOrder.preferred(request, in: base.organizations[index]) else { return nil }
        base.organizations[index] = changed
        if newChatMode != "ordered" {
            newChatMode = "ordered"
            newChatRevision = BastionID.make()
        }
        return (changed, told(.organizationUpserted(changed)))
    }

    func readMode(_ target: BNReadClaudeNewChatMode) -> BNClaudeNewChatMode? {
        guard let owner = base.organizations.first, owner.organizationID == target.organizationID,
              owner.name == target.organizationName, owner.createdMs == target.createdMs,
              owner.accounts == target.expectedAccounts else { return nil }
        var result = BNClaudeNewChatMode()
        result.target = target
        result.mode = newChatMode
        result.revision = newChatRevision
        return result
    }

    func setMode(_ request: BNSetClaudeNewChatMode) -> Bool {
        guard request.hasTarget, readMode(request.target) != nil, request.expectedRevision == newChatRevision,
              request.mode == "ordered" || request.mode == "most-room" else { return false }
        newChatMode = request.mode
        newChatRevision = BastionID.make()
        return true
    }

    func reconnectHub(_ serverID: String) -> (BNMcpServer, ChiefEvent)? {
        guard let index = base.mcpServers.firstIndex(where: { $0.serverID == serverID && $0.state == .failed }) else {
            return nil
        }
        var connected = base.mcpServers[index]
        connected.state = .ready
        connected.error = ""
        connected.toolCount = 8
        base.mcpServers[index] = connected
        return (connected, told(.mcpServerUpserted(connected)))
    }

    func setAccountChange(_ request: BNSetAccountChange) -> (BNOrganization, ChiefEvent)? {
        guard let index = base.organizations.firstIndex(where: { $0.organizationID == request.organizationID }),
              let policy = AccountSwitch(base.organizations[index], in: base.organizations),
              request == policy.request else { return nil }
        var changed = policy.owner
        changed.accountChange = request.accountChange
        base.organizations[index] = changed
        return (changed, told(.organizationUpserted(changed)))
    }

    func readWindow(_ target: BNReadResetWindow) -> BNResetWindow? {
        guard let owner = base.organizations.first, owner.organizationID == target.organizationID,
              owner.name.utf8.elementsEqual(target.organizationName.utf8), owner.createdMs == target.createdMs,
              owner.continueAtReset == target.expectedContinueAtReset else { return nil }
        var result = BNResetWindow()
        result.target = target
        result.window = resetWindow
        result.revision = resetRevision
        return result
    }

    func setWindow(_ request: BNSetResetWindow) -> Bool {
        guard request.hasTarget, request.target.expectedContinueAtReset != "off", readWindow(request.target) != nil,
              request.expectedRevision == resetRevision,
              ResetWindowEditor.Window(rawValue: request.window) != nil else { return false }
        resetWindow = request.window
        resetRevision = BastionID.make()
        return true
    }

    func setResetDefault(_ request: BNSetResetDefault) -> (BNOrganization, ChiefEvent)? {
        guard let index = base.organizations.firstIndex(where: { $0.organizationID == request.organizationID }),
              let policy = ResetDefault(base.organizations[index], in: base.organizations),
              request == policy.request else { return nil }
        var changed = policy.owner
        changed.continueAtReset = request.continueAtReset
        base.organizations[index] = changed
        return (changed, told(.organizationUpserted(changed)))
    }

    func setRestart(_ request: BNCheckedChatAction) -> ChiefEvent? {
        guard case .continueAtReset(let enabled)? = request.action, request.hasExpected,
              var chat = record(chat: request.expected.chatID), chat == request.expected, chat.state == .limitWait,
              let initial = base.chats.first(where: { $0.chatID == chat.chatID }) else { return nil }
        chat.continueAtReset = enabled ? "on" : "off"
        chat.continuesAtMs = enabled ? initial.continuesAtMs : 0
        return told(.chatUpserted(chat))
    }

    func record(chat id: String) -> BNChat? { chats.first { $0.chatID == id } }

    /// The approvals that wait: the `approval_requested` events that no
    /// `approval_resolved` follows.
    func pendingApprovals(chat id: String) -> [BNAgentEvent] { FixtureContent.pending(stored[id] ?? []) }

    /// The size of a terminal and its snapshot bytes: sample and echo. The
    /// bytes are a failure when the sample cannot be read.
    func terminal(_ id: String) -> (info: BNTerminalInfo, bytes: Result<Data, any Error>)? {
        guard let index = terminals.firstIndex(where: { $0.terminalID == id }) else { return nil }
        let extra = echoed[id] ?? Data()
        if id == PhoneTerminalSample.tabs.first?.id {
            return (terminals[index], terminalSample.map { $0 + extra })
        }
        return (terminals[index], .success(extra))
    }

    func answerApproval(_ answer: BNAnswerApproval, now: Date) throws(FixtureRefusal) -> FixtureChange {
        let pending = pendingApprovals(chat: answer.chatID)
        let missing = FixtureRefusal(code: .notFound, message: "The fixture host holds no such request.")
        guard let approval = pending.first(where: { $0.approvalRequested.requestID == answer.requestID }) else { throw missing }
        var resolved = BNApprovalResolved()
        resolved.requestID = answer.requestID
        resolved.outcome = try Self.outcome(answer, for: approval.approvalRequested)
        resolved.by = .user
        var state = BNSessionStateChanged()
        state.state = pending.count == 1 ? .idle : .requiresAction
        guard let change = append(
            chat: answer.chatID, [(.approvalResolved(resolved), approval.itemID), (.sessionState(state), "")],
            turn: approval.turnID, now: now, state: state.state)
        else { throw missing }
        return change
    }

    static func outcome(_ answer: BNAnswerApproval, for request: BNApprovalRequested) throws(FixtureRefusal) -> BNApprovalOutcome {
        let invalid = FixtureRefusal(code: .invalidArgument, message: "That answer was not offered for this request.")
        let decision: BNApprovalOption
        if !answer.choiceID.isEmpty {
            let selected = request.choices.filter { $0.id == answer.choiceID }
            guard selected.count == 1, let choice = selected.first else { throw invalid }
            decision = choice.kind
        } else {
            decision = answer.decision
            guard request.choices.isEmpty ? request.options.contains(decision) : request.choices.contains(where: { $0.kind == decision })
            else { throw invalid }
        }
        switch decision {
        case .allowOnce: return .allowOnce
        case .allowSession: return .allowSession
        case .allowAlways where !request.server.isEmpty: return .allowAlways
        case .deny: return .deny
        case .denyAndStop: return .denyAndStop
        default: throw invalid
        }
    }

    func prompt(chat id: String, promptID: String, blocks: [BNPromptBlock], now: Date) -> FixtureChange? {
        var accepted = BNPromptEvent()
        accepted.promptID = promptID
        accepted.state = .accepted
        accepted.blocks = blocks
        var delivered = BNPromptEvent()
        delivered.promptID = promptID
        delivered.state = .delivered
        var message = BNItem()
        message.itemID = "prompt-\(promptID)"
        message.kind = .userMessage
        message.blocks = blocks
        var completed = BNItemCompleted()
        completed.item = message
        return append(
            chat: id, [(.prompt(accepted), ""), (.prompt(delivered), ""), (.itemCompleted(completed), message.itemID)], turn: "turn-\(promptID)",
            now: now, state: nil)
    }

    /// `create_chat`: a chat with no event yet, in a workspace that is ready.
    /// Nil when the workspace is not there or not ready, as a host refuses it.
    func createChat(in workspaceID: String, agent: String, model: String = "", effort: String = "", now: Date,
                    forBuild: Bool = false) -> FixtureChange? {
        guard base.workspaces.contains(where: { $0.workspaceID == workspaceID && $0.state == .ready }) else { return nil }
        chatsMade += 1
        let nowMs = UInt64(max(0, now.timeIntervalSince1970) * 1000)
        var chat = FixtureContent.chat(id: "chat-made-\(chatsMade)", workspace: workspaceID, title: "", state: .idle, activeMs: nowMs, events: [])
        if forBuild {
            chat.chatID = BastionID.make()
            chat.title = "Recorded build"
        }
        chat.agent = agent.isEmpty ? "claude" : agent
        chat.model = model
        chat.effort = effort
        if chat.agent == "codex" {
            chat.capabilities = AgentSamples.codexChat.capabilities
            chat.account = "a"
        }
        chat.createdMs = nowMs
        chats.append(chat)
        stored[chat.chatID] = []
        hostSeq += 1
        return FixtureChange(chat: chat, hostSeq: hostSeq)
    }

    /// `create_workspace`: a workspace that is `CREATING`, named at once
    /// (a host names it in its first step). Nil for a project that is not
    /// there or not a git project.
    func createWorkspace(in projectID: String, now: Date, forBuild: Bool = false) -> FixtureChange? {
        guard base.projects.contains(where: { $0.projectID == projectID && $0.kind == .git }) else { return nil }
        workspacesMade += 1
        let name = FixtureContent.madeNames[(workspacesMade - 1) % FixtureContent.madeNames.count]
        var space = BNWorkspace()
        space.workspaceID = "made-\(workspacesMade)"
        space.projectID = projectID
        space.name = name
        space.branch = "marc/\(name)"
        space.state = .creating
        space.step = .worktree
        if forBuild {
            space.workspaceID = BastionID.make()
            space.state = .ready
            space.step = .unspecified
        }
        space.createdMs = UInt64(max(0, now.timeIntervalSince1970) * 1000)
        base.workspaces.append(space)
        // Card A3000: its level can change, as that of a sample workspace.
        chief?.track(space)
        hostSeq += 1
        return FixtureChange(workspace: space, hostSeq: hostSeq)
    }

    /// The next step of a workspace that is set up, `READY` after the last:
    /// the change, and whether it is ready now. Nil when it is not `CREATING`.
    func advance(workspace id: String) -> (change: FixtureChange, ready: Bool)? {
        guard let index = base.workspaces.firstIndex(where: { $0.workspaceID == id && $0.state == .creating }) else { return nil }
        let steps: [BNWorkspaceStep] = [.worktree, .copy, .setup]
        if let at = steps.firstIndex(of: base.workspaces[index].step), at + 1 < steps.count {
            base.workspaces[index].step = steps[at + 1]
        } else {
            base.workspaces[index].state = .ready
            base.workspaces[index].step = .unspecified
        }
        chief?.track(base.workspaces[index])
        hostSeq += 1
        return (FixtureChange(workspace: base.workspaces[index], hostSeq: hostSeq), base.workspaces[index].state == .ready)
    }

    /// The optional waiting-chat sample can also move to the account with reported limits.
    func updateChat(_ update: BNUpdateChat) -> FixtureChange? {
        guard let index = chats.firstIndex(where: { $0.chatID == update.chatID }) else { return nil }
        if usageMove, update.hasAccount {
            guard chats[index].state == .limitWait, chats[index].continuesAtMs == 0,
                  update.account != chats[index].account, update.account == base.organizations.first?.accounts.first?.name
            else { return nil }
            chats[index].account = update.account
            chats[index].lastSeq += 1
            chats[index].resetsAtMs = 0
        }
        if update.hasModel { chats[index].model = update.model }
        if update.hasEffort { chats[index].effort = update.effort }
        hostSeq += 1
        return FixtureChange(chat: chats[index], hostSeq: hostSeq)
    }

    func retryMovedChat(_ id: String) -> ChiefEvent? {
        guard usageMove, var chat = record(chat: id), chat.state == .limitWait,
              chat.account == base.organizations.first?.accounts.first?.name,
              chat.continuesAtMs == 0, chat.resetsAtMs == 0 else { return nil }
        chat.state = .running
        chat.lastSeq += 1
        return told(.chatUpserted(chat))
    }

    func resize(terminal id: String, cols: UInt32, rows: UInt32) -> FixtureChange? {
        guard let index = terminals.firstIndex(where: { $0.terminalID == id }) else { return nil }
        terminals[index].cols = cols
        terminals[index].rows = rows
        hostSeq += 1
        return FixtureChange(terminal: terminals[index], hostSeq: hostSeq)
    }

    /// Keeps bytes that the owner typed in a terminal. Returns the offset
    /// where they stand in its output.
    func echo(_ bytes: Data, terminal id: String) -> UInt64? {
        guard let held = terminal(id), let before = try? held.bytes.get() else { return nil }
        echoed[id, default: Data()].append(bytes)
        return UInt64(before.count)
    }

    /// `save_idea` (CONTRACTS-10.md 2.2, CONTRACTS-15.md 3): a stored ID
    /// answers the stored idea, unless `edited_ms` is above the stored one,
    /// which saves the edit (title, body, link, photos); else the idea is
    /// kept. Every photo must be on the host with this idea first.
    func save(_ save: BNSaveIdea, now: Date) -> Result<BNIdea, FixtureRefusal> {
        let title = save.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard BastionID.isValid(save.ideaID), !title.isEmpty, save.createdMs > 0, save.editedMs >= 0,
            [PhoneIdea.Source.voice, PhoneIdea.Source.typed, PhoneIdea.Source.shared].contains(save.source),
            save.photoIds.count <= Limits.ideaPhotosMax, Set(save.photoIds).count == save.photoIds.count,
            save.url.utf8.count <= Limits.ideaURLMaxBytes
        else {
            return .failure(FixtureRefusal(code: .invalidArgument, message: "The fixture host keeps an idea with a UUID, a title and a source."))
        }
        // A retry or an older edit changes nothing, whatever photos it lists (CONTRACTS-15.md 3).
        if let stored = ideas[save.ideaID], save.editedMs <= stored.editedMs {
            return .success(stored)
        }
        if let missing = save.photoIds.first(where: { photos[$0]?.ideaID != save.ideaID }) {
            return .failure(FixtureRefusal(code: .failedPrecondition, message: "Photo \(missing) is not on this host. Send it first."))
        }
        if var stored = ideas[save.ideaID] {
            stored.title = title
            stored.body = save.body
            stored.url = save.url
            stored.editedMs = save.editedMs
            place(save.photoIds, of: &stored)
            ideas[stored.ideaID] = stored
            return .success(stored)
        }
        var idea = BNIdea()
        idea.ideaID = save.ideaID
        idea.title = title
        idea.body = save.body
        idea.summary = save.summary
        idea.transcript = save.transcript
        idea.source = save.source
        idea.createdMs = save.createdMs
        idea.deviceID = FixtureHost.deviceID
        idea.editedMs = save.editedMs
        idea.url = save.url
        place(save.photoIds, of: &idea)
        ideas[idea.ideaID] = idea
        return .success(idea)
    }

    /// The photos of `idea` become `photoIDs`, in that order; the others of
    /// the idea go.
    private func place(_ photoIDs: [String], of idea: inout BNIdea) {
        let kept = Set(photoIDs)
        for (photoID, photo) in photos where photo.ideaID == idea.ideaID && !kept.contains(photoID) { photos[photoID] = nil }
        idea.photos = photoIDs.compactMap { photos[$0]?.listed }
    }

    /// `put_idea_photo` (CONTRACTS-15.md 3): the checks of the contract; a
    /// retry answers the stored photo.
    func putPhoto(_ put: BNPutIdeaPhoto) -> Result<BNIdeaPhoto, FixtureRefusal> {
        let edge = UInt32(Limits.ideaPhotoMaxEdge)
        guard BastionID.isValid(put.photoID), BastionID.isValid(put.ideaID), put.mediaType == "image/jpeg", !put.data.isEmpty,
            put.data.count <= Limits.ideaPhotoMaxBytes, put.data.prefix(3) == Data([0xFF, 0xD8, 0xFF]), (1...edge).contains(put.width),
            (1...edge).contains(put.height)
        else {
            return .failure(FixtureRefusal(code: .invalidArgument, message: "The fixture host keeps a JPEG photo of an idea."))
        }
        if let stored = photos[put.photoID] {
            guard stored.ideaID == put.ideaID else {
                return .failure(FixtureRefusal(code: .invalidArgument, message: "This photo belongs to another idea."))
            }
            return .success(stored.listed)
        }
        guard photos.values.filter({ $0.ideaID == put.ideaID }).count < 2 * Limits.ideaPhotosMax else {
            return .failure(FixtureRefusal(code: .limitExceeded, message: "This idea has too many photos waiting."))
        }
        var listed = BNIdeaPhoto()
        listed.photoID = put.photoID
        listed.mediaType = put.mediaType
        listed.width = put.width
        listed.height = put.height
        listed.bytes = UInt32(put.data.count)
        photos[put.photoID] = FixturePhoto(ideaID: put.ideaID, listed: listed, data: put.data)
        return .success(listed)
    }

    /// `read_idea_photo`: the bytes of a stored photo.
    func readPhoto(_ photoID: String) -> BNIdeaPhotoData? {
        guard let photo = photos[photoID], let data = photo.data ?? PhoneIdeaPhotosSample.jpeg(of: photoID) else { return nil }
        var read = BNIdeaPhotoData()
        read.photoID = photoID
        read.mediaType = photo.listed.mediaType
        read.data = data
        return read
    }

    func deleteIdea(_ request: BNDeleteIdea) throws(FixtureRefusal) {
        guard base.supportsIdeaDeletion, let idea = ideas[request.ideaID] else {
            throw FixtureRefusal(code: .notFound, message: "No saved idea in this fixture.")
        }
        guard idea.createdMs == request.createdMs, idea.editedMs == request.editedMs,
              !asks.contains(where: { $0.door == "idea" && $0.sourceID == request.ideaID && $0.state == "starting" }) else {
            throw FixtureRefusal(code: .failedPrecondition, message: "The idea changed or is building.")
        }
        ideas[request.ideaID] = nil
        photos = photos.filter { $0.value.ideaID != request.ideaID }
    }

    /// `list_ideas`: newest first, each without its transcript.
    func listIdeas() -> [BNIdea] {
        ideas.values.sorted { $0.createdMs != $1.createdMs ? $0.createdMs > $1.createdMs : $0.ideaID > $1.ideaID }.map { idea in
            var listed = idea
            listed.transcript = ""
            return listed
        }
    }

    /// `read_idea`: an idea said in a talk gets the lines of its talk as its
    /// transcript, one `Owner: …` or `Agent: …` line each (CONTRACTS-11.md 2.2).
    func idea(_ id: String) -> BNIdea? {
        guard var idea = ideas[id] else { return nil }
        if !idea.talkID.isEmpty, let talk = talks.first(where: { $0.talkID == idea.talkID }) {
            idea.transcript = talk.lines.map { "\($0.who == "owner" ? "Owner" : "Agent"): \($0.text)" }.joined(separator: "\n")
        }
        return idea
    }

    // MARK: Card A1803: posts of X, Build it and Asks

    /// `list_x_posts`: the sample posts below `beforeSeq` (0: all), of
    /// `folderID` when it is set, with the folders and the account. Card
    /// A1805: with the owner's marks, of `category` (its case ignored) and
    /// not read when asked, with the categories and the count of unread posts.
    func xPosts(beforeSeq: Int64, folderID: String, category: String = "", unread: Bool = false) -> BNXPosts {
        var page = PhoneXSample.page(now: xNow)
        let all = page.posts.map(marked)
        page.posts = all.filter {
            (beforeSeq == 0 || $0.seq < beforeSeq) && (folderID.isEmpty || $0.folderIds.contains(folderID))
                && (category.isEmpty || XCategoryName.same($0.category, category)) && (!unread || $0.readMs == 0)
        }
        page.account = xAccount
        Self.count(all, into: &page)
        return page
    }

    /// Card A1805: `mark_x_post` as a host answers it (CONTRACTS-18.md 11.3):
    /// the post as it is now, the folders, the categories and the count of
    /// unread posts.
    func markXPost(_ mark: BNMarkXPost, now: Date) -> Result<BNXPosts, FixtureRefusal> {
        guard let kind = mark.mark else { return .failure(FixtureRefusal(code: .invalidArgument, message: "Say what to mark.")) }
        var page = PhoneXSample.page(now: xNow)
        guard let post = page.posts.first(where: { $0.postID == mark.postID }) else {
            return .failure(FixtureRefusal(code: .notFound, message: "This post is not on this Mac."))
        }
        var marks = xMarks[mark.postID] ?? FixtureXMarks()
        switch kind {
        case .read(let read):
            marks.readMs = read ? (marks.readMs > 0 ? marks.readMs : PhoneIdea.milliseconds(now)) : 0
        case .category(let name):
            let name = XCategoryName.trimmed(name)
            if let problem = XCategoryName.problem(name) { return .failure(FixtureRefusal(code: .invalidArgument, message: problem)) }
            marks.category = xMarks.values.map(\.category).first { !$0.isEmpty && XCategoryName.same($0, name) } ?? name
        }
        xMarks[mark.postID] = marks
        let all = page.posts.map(marked)
        page.posts = [marked(post)]
        page.account = xAccount
        Self.count(all, into: &page)
        return .success(page)
    }

    /// A sample post with its marks.
    private func marked(_ post: BNXPost) -> BNXPost {
        var post = post
        let marks = xMarks[post.postID] ?? FixtureXMarks()
        post.readMs = marks.readMs
        post.category = marks.category
        return post
    }

    /// Every category of `posts` by name, its case ignored, with its counts;
    /// and the posts not read.
    private static func count(_ posts: [BNXPost], into page: inout BNXPosts) {
        var categories: [String: BNXCategory] = [:]
        for post in posts where !post.category.isEmpty {
            let key = post.category.lowercased()
            var category = categories[key] ?? BNXCategory()
            if category.name.isEmpty { category.name = post.category }
            category.count += 1
            if post.readMs == 0 { category.unread += 1 }
            categories[key] = category
        }
        page.categories = categories.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        page.unread = UInt32(posts.filter { $0.readMs == 0 }.count)
    }

    func readXAccount() -> BNXAccount { xAccount }

    /// `sync_x`: the first one reads the three newest posts, the next ones
    /// find nothing new.
    func syncX(now: Date) -> BNXSync {
        syncs += 1
        var sync = BNXSync()
        sync.newPosts = syncs == 1 ? 3 : 0
        sync.reads = sync.newPosts + 1
        xAccount.lastSyncMs = PhoneIdea.milliseconds(now)
        xAccount.lastSyncNew = sync.newPosts
        xAccount.lastSyncReads = sync.reads
        sync.account = xAccount
        return sync
    }

    func listAsks() -> [BNAsk] { asks }

    /// `start_build` (CONTRACTS-18.md 5.1): the stored ask for a known ID;
    /// else a new one, `starting`, from a sample post or an idea of the host.
    func startBuild(_ start: BNStartBuild, now: Date) -> Result<BNAsk, FixtureRefusal> {
        if let stored = asks.first(where: { $0.askID == start.askID }) { return .success(stored) }
        var ask = BNAsk()
        if !start.xPostID.isEmpty {
            guard let post = PhoneXSample.posts.first(where: { $0.id == start.xPostID })?.content else {
                return .failure(FixtureRefusal(code: .notFound, message: "This post is not on the host."))
            }
            ask.door = "x_post"
            ask.sourceID = post.id
            ask.sourceTitle = "@\(post.username): " + FixtureContent.cut(post.shown.split(whereSeparator: \.isNewline).first.map(String.init) ?? "", 60)
        } else {
            guard let idea = ideas[start.ideaID] else { return .failure(FixtureRefusal(code: .notFound, message: "This idea is not on the host.")) }
            ask.door = "idea"
            ask.sourceID = idea.ideaID
            ask.sourceTitle = idea.title
        }
        guard base.projects.contains(where: { $0.projectID == start.projectID && $0.kind == .git }) else {
            return .failure(FixtureRefusal(code: .notFound, message: "no project with that ID"))
        }
        guard start.note.utf8.count <= Limits.buildNoteMaxBytes else {
            return .failure(FixtureRefusal(code: .invalidArgument, message: "The note is too long."))
        }
        ask.askID = start.askID
        ask.projectID = start.projectID
        ask.agent = start.agent
        ask.model = start.model
        ask.note = start.note
        ask.deviceID = FixtureHost.deviceID
        ask.deviceName = "iPhone"
        // Match workspace and chat creation even when all three share one millisecond.
        ask.createdMs = Int64(max(0, now.timeIntervalSince1970) * 1000)
        ask.state = "starting"
        asks.insert(ask, at: 0)
        return .success(ask)
    }

    func changes(_ id: String) throws(FixtureRefusal) -> BNWorkspaceDiff {
        guard id == FixtureChanges.id else {
            throw FixtureRefusal(code: .notFound, message: "Only Admin charts has a sample diff.")
        }
        // The archive preview validates the workspace and branch without mutating either.
        _ = try archiveReview(id)
        return FixtureChanges.summary
    }

    func archiveReview(_ id: String, restoring: Bool = false) throws(FixtureRefusal) -> FixtureArchive {
        try FixtureArchive(id, snapshot: hostState().snapshot, git: gits[id], generation: lastArchiveMs[id] ?? 0, restoring: restoring)
    }

    typealias ArchiveChange = (workspace: BNWorkspace, events: [ChiefEvent])

    func setWorkspacePin(_ request: BNSetWorkspacePin) -> (workspace: BNWorkspace, event: ChiefEvent)? {
        guard base.supportsWorkspacePins,
              var space = base.workspaces.first(where: { $0.workspaceID == request.workspaceID }),
              space.createdMs == request.createdMs, space.state == .ready,
              space.pin.changedMs == request.expectedChangedMs, request.expectedChangedMs < UInt64.max else { return nil }
        space.pin.pinned = request.pinned
        space.pin.changedMs = max(Self.ms(Date()), request.expectedChangedMs + 1)
        return (space, told(.workspaceUpserted(space)))
    }

    func archive(_ request: BNArchiveWorkspace, reviewed: FixtureArchive?, now: Date) throws(FixtureRefusal) -> ArchiveChange {
        let id = request.workspaceID
        var current = try archiveReview(id)
        try current.validate(request.choices, reviewed: reviewed)
        var started = current.workspace
        started.state = .archiving
        started.step = .archive
        // A second archive in the same millisecond must invalidate the first Undo.
        current.generation = max(Self.ms(now), current.generation + 1)
        current.workspace.archivedMs = current.generation
        current.workspace.state = .archived
        lastArchiveMs[id] = current.generation
        archiveCheckpoints[id] = current
        return (current.workspace, [started, current.workspace].map { told(.workspaceUpserted($0)) })
    }

    func restore(_ id: String) throws(FixtureRefusal) -> ArchiveChange {
        let current = try archiveReview(id, restoring: true)
        guard current == archiveCheckpoints[id] else {
            throw FixtureRefusal(code: .failedPrecondition, message: "The workspace changed since its fixture archive.")
        }
        var started = current.workspace
        started.state = .restoring
        started.step = .restore
        var ready = current.workspace
        ready.state = .ready
        ready.archivedMs = 0
        archiveCheckpoints[id] = nil
        return (ready, [started, ready].map { told(.workspaceUpserted($0)) })
    }

    // MARK: Pull requests (CONTRACTS-6.md 5.2, 5.3, 5.7), with the host's refusals

    /// The state of the `git:` stream of a workspace, with the number of its event; nil for a workspace the host does
    /// not hold.
    func git(_ workspaceID: String) -> (state: BNGitState, seq: UInt64)? {
        gits[workspaceID].map { ($0, gitSeq) }
    }

    /// `read_pull_request` (5.7.2): the open PR of the branch, else the newest; empty for none.
    func readPull(_ workspaceID: String) -> BNPullRequestDetails? {
        guard let git = gits[workspaceID] else { return nil }
        guard git.hasPullRequest else { return BNPullRequestDetails() }
        var details = pullWords[workspaceID] ?? BNPullRequestDetails()
        details.pullRequest = git.pullRequest
        return details
    }

    func projectMerges(_ target: BNReadProjectMerges) -> BNProjectMerges? {
        guard let project = base.projects.first(where: { $0.projectID == target.projectID }),
              project.createdMs == target.projectCreatedMs, ProjectMergeReport.repository(project.originURL) == target.repo,
              let owner = base.organizations.first(where: { $0.organizationID == project.organizationID }),
              owner.organizationID == target.organizationID, owner.createdMs == target.organizationCreatedMs,
              owner.gitLoginID == target.gitLoginID else { return nil }
        var report = BNProjectMerges()
        report.target = target
        if target.repo == "bastion-sample/bastion" {
            var row = BNProjectMerge()
            row.number = 1
            row.mergedAt = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: Double(target.fromMs) / 1000))
            report.merges = [row]
            if checkedMerges {
                row.number = 2
                report.merges.append(row)
            }
            checkedMerges = true
        }
        return report
    }

    func mergeTarget() -> BNPullMergeTarget? {
        let id = PhoneShipSample.readyID
        guard let space = base.workspaces.first(where: { $0.workspaceID == id }), space.state == .ready,
              let project = base.projects.first(where: { $0.projectID == space.projectID }),
              let owner = base.organizations.first(where: { $0.organizationID == project.organizationID }),
              let repo = GitHubOrigin.repository(project.originURL),
              let git = gits[id], git.branch == space.branch, git.pullRequest.state == .open,
              PhoneShip.mergeOff(git.pullRequest, git: git, base: "main") == nil else { return nil }
        var target = BNPullMergeTarget()
        target.workspaceID = id
        target.workspaceCreatedMs = space.createdMs
        target.projectID = project.projectID
        target.projectCreatedMs = project.createdMs
        target.organizationID = owner.organizationID
        target.gitLoginID = owner.gitLoginID
        var created = owner.createdMs
        FixtureHost.checkedShipIDs(&target, ownerCreated: &created)
        target.repo = repo
        target.branch = git.branch
        target.number = git.pullRequest.number
        target.base = "main"
        target.head = "1234567890abcdef1234567890abcdef12345678"
        return target
    }

    func confirmMerge(_ request: BNConfirmPullMerge) -> Result<BNPullRequest, FixtureRefusal> {
        guard mergeTarget() == request.target else {
            return .failure(FixtureRefusal(code: .failedPrecondition, message: "Review this request again."))
        }
        return merge(PhoneShipSample.readyID, method: request.method)
    }

    /// `merge_pull_request` with the checks of 5.7.1 rules 1 to 5, in their order and words.
    func merge(_ workspaceID: String, method: BNMergeMethod) -> Result<BNPullRequest, FixtureRefusal> {
        guard [.merge, .squash, .rebase].contains(method) else { return .failure(FixtureRefusal(code: .invalidArgument, message: "the merge method is not known")) }
        guard var git = gits[workspaceID], git.hasPullRequest, git.pullRequest.state == .open || git.pullRequest.state == .draft else {
            return .failure(FixtureRefusal(code: .failedPrecondition, message: "this branch has no open pull request"))
        }
        let pullRequest = git.pullRequest
        let refusal: String? =
            if pullRequest.state == .draft { "a draft pull request cannot be merged" }
            else if pullRequest.conflicts || pullRequest.mergeState == "DIRTY" { "the pull request has conflicts with its base branch" }
            else if pullRequest.checksFailed > 0 || pullRequest.checksPending > 0 { "a check of the pull request failed or still runs" }
            else if !["CLEAN", "HAS_HOOKS", "UNSTABLE"].contains(pullRequest.mergeState) { "GitHub does not allow this merge yet" }
            else if git.unpushed > 0 { "the pull request does not end at the last commit of this branch" }
            else { nil }
        if let refusal { return .failure(FixtureRefusal(code: .failedPrecondition, message: refusal)) }
        git.pullRequest.state = .merged
        git.pullRequest.mergeState = ""
        git.ahead = 0
        gits[workspaceID] = git
        gitSeq += 1
        return .success(git.pullRequest)
    }

    /// `push_branch` (5.2): origin gets every commit. The open PR of the branch, or nil.
    func push(_ workspaceID: String) -> Result<BNPullRequest?, FixtureRefusal> {
        guard var git = gits[workspaceID] else { return .failure(FixtureRefusal(code: .notFound, message: "The fixture host holds no such workspace.")) }
        git.unpushed = 0
        gits[workspaceID] = git
        gitSeq += 1
        let open = git.hasPullRequest && (git.pullRequest.state == .open || git.pullRequest.state == .draft)
        return .success(open ? git.pullRequest : nil)
    }

    /// `create_pull_request` (5.3): pushed, then made with its checks passed at once (the fixture runs no CI).
    func createPull(_ create: BNCreatePullRequest) -> Result<BNPullRequest, FixtureRefusal> {
        guard var git = gits[create.workspaceID] else { return .failure(FixtureRefusal(code: .notFound, message: "The fixture host holds no such workspace.")) }
        if let off = PhoneShip.createOff(title: create.title, body: create.body) { return .failure(FixtureRefusal(code: .invalidArgument, message: off)) }
        if git.hasPullRequest, git.pullRequest.state == .open || git.pullRequest.state == .draft {
            var existed = git.pullRequest
            existed.existed = true
            return .success(existed)
        }
        guard git.ahead > 0 else { return .failure(FixtureRefusal(code: .failedPrecondition, message: "the branch has no commit to propose")) }
        pullsMade += 1
        git.unpushed = 0
        git.pullRequest = PhoneShipSample.pullRequest(220 + pullsMade, state: create.draft ? .draft : .open, mergeState: create.draft ? "DRAFT" : "CLEAN")
        gits[create.workspaceID] = git
        var words = BNPullRequestDetails()
        words.title = create.title
        words.body = create.body
        pullWords[create.workspaceID] = words
        gitSeq += 1
        return .success(git.pullRequest)
    }

    /// The workspace of an ask is made: it started there.
    func asked(_ askID: String, startedIn workspaceID: String, chatID: String = "") {
        guard let index = asks.firstIndex(where: { $0.askID == askID }) else { return }
        asks[index].state = "started"
        asks[index].workspaceID = workspaceID
        asks[index].chatID = chatID
    }

    /// `list_talks`: each with its last part only, and no lines or ideas.
    func listTalks() -> [BNTalk] {
        talks.map { talk in
            var listed = talk
            listed.parts = Array(talk.parts.suffix(1))
            listed.lines = []
            listed.ideas = []
            return listed
        }
    }

    /// `read_talk`: the whole talk, its ideas oldest first with no transcript.
    func talk(_ id: String) -> BNTalk? { talks.first { $0.talkID == id } }

    func readVoiceSettings() -> BNVoiceSettings { voiceSettings }

    /// Card A2803: `read_voice_agent`, with only its dictation slot.
    func readVoiceAgent() -> BNVoiceAgent { PhoneDictationSample.agent(dictation: dictation) }

    /// `set_voice_agent`: a dictation of the menu is kept; nil for another.
    func setVoiceAgent(_ set: BNSetVoiceAgent) -> BNVoiceAgent? {
        if set.hasDictation {
            guard set.dictation.isEmpty || PhoneDictationSample.choices.contains(where: { $0.id == set.dictation }) else { return nil }
            dictation = set.dictation
        }
        return readVoiceAgent()
    }

    /// `set_voice_settings` with the checks of CONTRACTS-11.md 5; nil when one fails.
    func setVoiceSettings(_ set: BNSetVoiceSettings) -> BNVoiceSettings? {
        let name = set.voiceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let printable = !set.voiceID.isEmpty && set.voiceID.unicodeScalars.allSatisfy { $0.isASCII && $0.value > 0x20 && $0.value < 0x7f }
        guard MusicDuck(rawValue: set.music) != nil, printable, !name.isEmpty, name.utf8.count <= Limits.voiceNameMaxBytes else { return nil }
        voiceSettings.music = set.music
        voiceSettings.voiceID = set.voiceID
        voiceSettings.voiceName = name
        voiceSettings.stored = true
        return voiceSettings
    }

    private func append(
        chat id: String, _ bodies: [(BNAgentEvent.OneOf_Body, String)], turn: String, now: Date, state: BNSessionState?
    ) -> FixtureChange? {
        guard let index = chats.firstIndex(where: { $0.chatID == id }) else { return nil }
        let nowMs = UInt64(max(0, now.timeIntervalSince1970) * 1000)
        var events = stored[id] ?? []
        var added: [BNAgentEvent] = []
        for (body, item) in bodies {
            var event = BNAgentEvent()
            event.seq = UInt64(events.count) + 1
            event.tsMs = nowMs
            event.turnID = turn
            event.itemID = item
            event.body = body
            events.append(event)
            added.append(event)
        }
        stored[id] = events
        chats[index].lastSeq = UInt64(events.count)
        chats[index].activeMs = nowMs
        chats[index].pendingApprovals = UInt32(FixtureContent.pending(events).count)
        if let state { chats[index].state = state }
        hostSeq += 1
        return FixtureChange(chatID: id, events: added, chat: chats[index], hostSeq: hostSeq)
    }
}

/// The sample as a host would hold it: the snapshot and the stored events of
/// each chat.
enum FixtureContent {
    struct Made {
        var snapshot: BNHostSnapshot
        var stored: [String: [BNAgentEvent]]
    }

    static let terminalCols: UInt32 = 80
    static let terminalRows: UInt32 = 24
    static let recordedReadMs: UInt64 = 375
    /// 12 Nov 2026, 2:14:12 PM in UTC: the first prompt of the sample.
    static let firstTurnMs: UInt64 = 1_794_492_852_000
    /// 12 Nov 2026, 2:21:05 PM in UTC: the second prompt of the sample.
    static let secondTurnMs: UInt64 = 1_794_493_265_000

    /// Card A1001: the sample ideas that a host keeps (all but the one that
    /// waits on the phone), moved so that they are as old at `now` as in the
    /// pictures.
    static func ideas(now: Date) -> [String: BNIdea] {
        let shift = now.timeIntervalSince(PhoneIdeasSample.now)
        var kept: [String: BNIdea] = [:]
        // Card A1501: with the ideas of photos and links.
        for sample in PhoneIdeaPhotosSample.ideas where sample.ideaID != PhoneIdeasSample.pendingID {
            var idea = BNIdea()
            idea.ideaID = sample.ideaID
            idea.title = sample.title
            idea.body = sample.body
            idea.summary = sample.summary
            idea.transcript = sample.transcript
            idea.source = sample.source
            idea.createdMs = sample.createdMs + Int64(shift * 1000)
            idea.deviceID = FixtureHost.deviceID
            idea.talkID = sample.talkID
            idea.url = sample.url
            idea.editedMs = sample.editedMs == 0 ? 0 : sample.editedMs + Int64(shift * 1000)
            idea.photos = sample.photos.map(listed)
            kept[idea.ideaID] = idea
        }
        return kept
    }

    /// Card A1501: the photos of the sample ideas; their bytes are drawn
    /// when they are first read.
    static func photos() -> [String: FixturePhoto] {
        var kept: [String: FixturePhoto] = [:]
        for idea in PhoneIdeaPhotosSample.ideas {
            for photo in idea.photos { kept[photo.photoID] = FixturePhoto(ideaID: idea.ideaID, listed: listed(photo), data: nil) }
        }
        return kept
    }

    private static func listed(_ photo: PhoneIdeaPhoto) -> BNIdeaPhoto {
        var listed = BNIdeaPhoto()
        listed.photoID = photo.photoID
        listed.mediaType = "image/jpeg"
        listed.width = UInt32(photo.width)
        listed.height = UInt32(photo.height)
        listed.bytes = UInt32(photo.bytes)
        return listed
    }
    /// Card A1101: the voice settings of a host that has none stored
    /// (CONTRACTS-11.md 1).
    /// Card A1805: the owner's marks of the sample posts at `now`, so that
    /// the list shows both states: four read, four not; three categories.
    static func xMarks(now: Date) -> [String: FixtureXMarks] {
        func read(hoursAgo: Double) -> Int64 { PhoneIdea.milliseconds(now.addingTimeInterval(-hoursAgo * 3_600)) }
        return [
            "2124171199002345472": FixtureXMarks(category: "To try"),
            "2124118306529101824": FixtureXMarks(category: "To try"),
            "2124160442118455296": FixtureXMarks(readMs: read(hoursAgo: 2), category: "Design system"),
            "2123790123488317440": FixtureXMarks(category: "Design system"),
            "2123877010265882624": FixtureXMarks(readMs: read(hoursAgo: 20), category: "Reference"),
            "2123020566781374464": FixtureXMarks(readMs: read(hoursAgo: 40)),
            "2123500000000000016": FixtureXMarks(readMs: read(hoursAgo: 70)),
            "2123300000000000007": FixtureXMarks(category: "Reference"),
        ]
    }

    /// Card A1803: the sample asks, on the projects and workspaces of the fixture.
    static func asks(now: Date) -> [BNAsk] {
        let spaces = ["w-review": "ws-ide", "w-leagues": "ws-tie", "w-pair": "ws-voice"]
        return PhoneXSample.asks(now: now).map { sample in
            var ask = sample
            ask.projectID = sample.projectID == "p-fitfight" ? "proj-fitfight" : "proj-fixture"
            ask.workspaceID = spaces[sample.workspaceID] ?? ""
            ask.chatID = ask.workspaceID.isEmpty ? "" : chatID(ofWorkspace: ask.workspaceID)
            return ask
        }
    }

    /// The first `limit` characters of `text`, cut at a word (CONTRACTS-18.md 5.3).
    static func cut(_ text: String, _ limit: Int) -> String {
        guard text.count > limit else { return text }
        let head = text.prefix(limit)
        return String(head[..<(head.lastIndex(of: " ") ?? head.endIndex)])
    }

    static var defaultVoiceSettings: BNVoiceSettings {
        var settings = BNVoiceSettings()
        settings.music = Limits.voiceDefaultMusic
        settings.voiceID = Limits.voiceDefaultID
        settings.voiceName = Limits.voiceDefaultName
        settings.stored = false
        return settings
    }

    /// Card A1101: the sample talks, moved as the ideas are.
    static func talks(now: Date) -> [BNTalk] {
        let shift = Int64(now.timeIntervalSince(PhoneIdeasSample.now) * 1000)
        return PhoneTalksSample.whole.map { sample in
            var talk = BNTalk()
            talk.talkID = sample.talkID
            talk.deviceID = FixtureHost.deviceID
            talk.startedMs = sample.startedMs + shift
            talk.title = sample.title
            talk.firstLine = sample.firstLine
            talk.ideaCount = UInt32(sample.ideaCount)
            talk.lengthMs = sample.lengthMs
            talk.parts = sample.parts.map { part in
                var made = BNTalkPart()
                made.part = part.part
                made.deviceID = FixtureHost.deviceID
                made.startedMs = part.startedMs + shift
                made.endedMs = part.endedMs == 0 ? 0 : part.endedMs + shift
                made.endReason = part.endReason
                made.summary = part.summary
                return made
            }
            talk.lines = sample.lines.map { line in
                var made = BNTalkLine()
                made.seq = line.seq
                made.who = line.who
                made.text = line.text
                made.atMs = line.atMs + shift
                made.part = line.part
                return made
            }
            talk.ideas = sample.ideas.map { idea in
                var made = BNIdea()
                made.ideaID = idea.ideaID
                made.title = idea.title
                made.body = idea.body
                made.summary = idea.summary
                made.source = idea.source
                made.createdMs = idea.createdMs + shift
                made.deviceID = FixtureHost.deviceID
                made.talkID = idea.talkID
                return made
            }
            return talk
        }
    }

    /// Card A1101: the voices of `list_voices`.
    static var voices: [BNVoice] {
        PhoneVoicesSample.voices.map { sample in
            var voice = BNVoice()
            voice.voiceID = sample.voiceID
            voice.name = sample.name
            voice.description_p = sample.description
            voice.previewURL = sample.preview
            return voice
        }
    }

    /// What a host with no voice key says to a talk.
    static let voiceOff = "Voice is off on this host. Run: bastion voice key"
    /// Card A2803: the line of a `dictate:` stream on the fixture host.
    static let dictationOff = "The fixture host has no speech to text. Dictate on a Mac with Azure or OpenRouter in its Vault."

    /// The names of the workspaces that the fixture makes, in turn.
    static let madeNames = ["lisbon", "porto", "oslo", "kyoto"]
    /// The time of each step of the setup of a workspace that the fixture makes.
    static let stepTime: Duration = .milliseconds(900)

    /// The ID of the one chat of a workspace that is not the chat workspace.
    static func chatID(ofWorkspace workspaceID: String) -> String { "chat-\(workspaceID)" }

    static func make(now: Date, usageMove: Bool = false, railWait: Bool = false,
                     workspacePins: Bool = false, habits: Bool = false) throws -> Made {
        let nowMs = UInt64(max(0, now.timeIntervalSince1970) * 1000)
        var snapshot = BNHostSnapshot()
        snapshot.agents = AgentSamples.agents.filter { ["claude", "codex"].contains($0.agentID) }
        var stored: [String: [BNAgentEvent]] = [:]
        var organization = BNOrganization()
        organization.organizationID = "org-fixture"
        organization.name = PhoneSample.organization
        var account = BNAgentAccount()
        account.accountID = "account-b"
        account.agent = "claude"
        account.name = "Claude account b"
        organization.accounts = [account]
        let waits = usageMove || ProcessInfo.processInfo.arguments.contains("--fixture-usage-wait")
        let priority = usageMove || ProcessInfo.processInfo.arguments.contains("--fixture-account-priority")
        let split = ProcessInfo.processInfo.arguments.contains("--fixture-usage-split")
        let daily = ProcessInfo.processInfo.arguments.contains("--fixture-usage-daily")
        let turns = ProcessInfo.processInfo.arguments.contains("--fixture-agent-turns")
        let merges = ProcessInfo.processInfo.arguments.contains("--fixture-project-merges")
        let resetDefault = ProcessInfo.processInfo.arguments.contains("--fixture-reset-default")
        if daily || turns || resetDefault || ProcessInfo.processInfo.arguments.contains("--fixture-account-priority") {
            organization.createdMs = firstTurnMs
        }
        if waits || priority || split || daily || turns || resetDefault {
            organization.organizationID = BastionID.make()
            organization.accounts[0].accountID = BastionID.make()
        }
        if priority || daily {
            var reserve = BNAgentAccount()
            reserve.accountID = BastionID.make()
            reserve.agent = AgentKinds.claude.id
            reserve.name = "Claude account c"
            organization.accounts.append(reserve)
        }
        // The Ship sheet: a GitHub login, and a GitHub origin for the project (CONTRACTS-6.md 5.1).
        organization.gitLoginID = "login-fixture"
        if merges {
            var login = BNGitLogin()
            login.gitLoginID = BastionID.make()
            login.name = "Sample"
            login.state = .loggedIn
            snapshot.gitLogins = [login]
            organization.organizationID = BastionID.make()
            organization.createdMs = firstTurnMs
            organization.gitLoginID = login.gitLoginID
        }
        snapshot.organizations = [organization]
        var project = BNProject()
        project.projectID = habits || turns || FixtureChanges.historyEnabled ? BastionID.make() : "proj-fixture"
        if habits || turns || FixtureChanges.historyEnabled { project.createdMs = firstTurnMs }
        if FixtureChanges.historyEnabled { project.settings.baseBranch = "main" }
        project.name = "bastion"
        project.organizationID = organization.organizationID
        project.kind = .git
        project.originURL = PhoneShipSample.repository + ".git"
        // A second project, so "New workspace" offers a choice.
        var other = BNProject()
        other.projectID = waits || split ? BastionID.make() : "proj-fitfight"
        other.name = "fitfight"
        other.organizationID = organization.organizationID
        if ProcessInfo.processInfo.arguments.contains("--fixture-agent-scope") {
            var empty = BNOrganization()
            empty.organizationID = "org-studio"
            empty.name = "Studio"
            snapshot.organizations.append(empty)
            other.organizationID = empty.organizationID
        }
        other.kind = .git
        if merges {
            other.name = project.name
            other.originURL = "https://github.com/studio/bastion.git"
        }
        if FixtureTransport.receiptFixture || merges {
            project.projectID = BastionID.make()
            other.projectID = BastionID.make()
            project.createdMs = firstTurnMs
            other.createdMs = firstTurnMs
        }
        snapshot.projects = [project, other]
        if ProcessInfo.processInfo.arguments.contains("--fixture-running-servers") {
            var sample = BNProject()
            sample.projectID = BastionID.make()
            sample.organizationID = organization.organizationID
            sample.name = "Charts"
            sample.kind = .git
            sample.createdMs = firstTurnMs
            snapshot.projects.append(sample)
            var space = BNWorkspace()
            space.workspaceID = "7e877044-fe03-46b4-a71f-13504c593835"
            space.name = "Preview"
            space.state = .ready
            space.projectID = sample.projectID
            space.createdMs = secondTurnMs
            snapshot.workspaces.append(space)
            var report = BNWorkspacePorts()
            report.workspaceID = space.workspaceID
            for (port, command) in [(3000, "node"), (5173, "vite"), (8080, "private arguments")] {
                var server = BNListeningPort()
                server.port = UInt32(port)
                server.address = "127.0.0.1"
                server.pid = UInt32(port + 1)
                server.command = command
                report.ports.append(server)
                if port != 8080 {
                    var source = BNListenerSource()
                    source.port = server.port
                    source.pid = server.pid
                    source.tree = port == 3000 ? .terminal : .agent
                    report.sources.append(source)
                }
            }
            snapshot.ports.append(report)
        }
        if turns {
            var space = BNWorkspace()
            space.workspaceID = BastionID.make()
            space.projectID = project.projectID
            space.name = "Review activity"
            space.createdMs = min(nowMs, firstTurnMs)
            space.state = .ready
            snapshot.workspaces.append(space)
            let lead = BastionID.make()
            for (id, title) in [(lead, "Recorded run"), (BastionID.make(), "Recorded helper")] {
                let reply = id != lead && ProcessInfo.processInfo.arguments.contains("--fixture-chat-previews")
                    ? "The activity chart is ready to review." : title
                var events = try events(id: id, state: .unread, detail: reply, nowMs: nowMs, ageMs: recordedReadMs)
                if id == lead, nowMs > recordedReadMs {
                    var item = BNItem()
                    item.itemID = "one"
                    item.kind = .toolCall
                    item.toolKind = .read
                    item.inputJson = #"{"section":"Activity"}"#
                    item.status = .running
                    var event = BNAgentEvent()
                    event.turnID = "t1"
                    event.itemID = item.itemID
                    event.seq = 2
                    event.tsMs = nowMs - recordedReadMs
                    event.itemCompleted.item = item
                    events.append(event)
                    item.inputJson = ""
                    item.status = .completed
                    item.output = "Activity labels verified."
                    event.seq += 1
                    event.tsMs = nowMs
                    event.itemCompleted.item = item
                    events.append(event)
                }
                var state = PhoneAgentState.unread
                if id == lead, ProcessInfo.processInfo.arguments.contains("--fixture-review-approval"),
                   var ask = Self.pending(try conversation()).first, let last = events.last {
                    ask.seq = last.seq + 1
                    ask.tsMs = last.tsMs
                    ask.approvalRequested.requestID = "review-activity"
                    events.append(ask)
                    state = .needsYou
                }
                stored[id] = events
                var record = chat(id: id, workspace: space.workspaceID, title: title, state: state, activeMs: nowMs, events: events)
                record.createdMs = space.createdMs
                if id != lead { record.parentChatID = lead }
                snapshot.chats.append(record)
            }
        }
        if split {
            for name in ["Profile updates", "Team calendar"] {
                var space = BNWorkspace()
                space.workspaceID = BastionID.make()
                space.projectID = other.projectID
                space.name = name
                space.state = .ready
                snapshot.workspaces.append(space)
            }
        }
        // The workspaces of the sample are `created` 1 to 11: the time that
        // the host gives them, `created` days after a fixed day.
        snapshot.supportsWorkspacePins = workspacePins
        var terminalWorkspace = PhoneSample.chatWorkspace.id
        for sample in PhoneSample.workspaces {
            var space = BNWorkspace()
            space.workspaceID = sample.id == FixtureChanges.sampleID ? FixtureChanges.id : sample.id
            space.projectID = project.projectID
            space.name = sample.name
            space.branch = sample.branch
            space.state = .ready
            space.createdMs = firstTurnMs - UInt64(max(0, 100 - sample.created)) * 86_400_000
            if snapshot.supportsWorkspacePins {
                space.workspaceID = BastionID.make()
                if sample.id == PhoneSample.chatWorkspace.id {
                    terminalWorkspace = space.workspaceID
                    var group = BNWorkspaceGroup()
                    group.groupID = BastionID.make()
                    group.name = "League rules"
                    snapshot.workspaceGroups = [group]
                    space.groupID = group.groupID
                    space.pin.pinned = true
                    space.pin.changedMs = nowMs
                }
            }
            snapshot.workspaces.append(space)
            let tabs: [(id: String, title: String, state: PhoneAgentState)]
            if sample.id == PhoneSample.chatWorkspace.id {
                tabs = PhoneChatSample.tabs.map { ($0.id, $0.title, $0.state) }
            } else {
                tabs = [(chatID(ofWorkspace: sample.id), sample.name, sample.state)]
            }
            for (index, tab) in tabs.enumerated() {
                let age = UInt64(max(0, sample.ageSeconds)) * 1000 + UInt64(index)
                var events = try events(id: tab.id, state: tab.state, detail: sample.detail, nowMs: nowMs, ageMs: age)
                if sample.id == FixtureChanges.sampleID, FixtureChanges.historyEnabled,
                   ProcessInfo.processInfo.arguments.contains("--fixture"),
                   ProcessInfo.processInfo.arguments.contains("--fixture-step-file"),
                   let first = events.first, let path = FixtureChanges.summary.files.first?.path {
                    var read = BNAgentEvent()
                    read.seq = first.seq + 1
                    read.tsMs = first.tsMs
                    read.turnID = first.turnID
                    read.itemID = "fixture-overview"
                    read.itemCompleted.item.itemID = read.itemID
                    read.itemCompleted.item.kind = .toolCall
                    read.itemCompleted.item.name = "Read"
                    read.itemCompleted.item.title = path
                    read.itemCompleted.item.toolKind = .read
                    read.itemCompleted.item.status = .completed
                    read.itemCompleted.item.output = "Overview series"
                    events.append(read)
                }
                stored[tab.id] = events
                var record = chat(
                    id: tab.id, workspace: space.workspaceID, title: tab.title, state: tab.state, activeMs: nowMs > age ? nowMs - age : 0, events: events)
                record.account = account.name
                if tab.id == "tab-review", ProcessInfo.processInfo.arguments.contains("--fixture-running-review"),
                   ProcessInfo.processInfo.arguments.contains("--fixture-turn-clock"),
                   let event = events.first, case .turnStarted? = event.body {
                    record.turnStartedMs = event.tsMs
                }
                if tab.id == "tab-review" && ProcessInfo.processInfo.arguments.contains("--fixture-agent-family") {
                    record.parentChatID = "tab-rule"
                }
                snapshot.chats.append(record)
            }
        }
        if FixtureChanges.historyEnabled,
           var progress = NeedsYouFixture.progress(nowMs: nowMs).first(where: { $0.workspaceID == FixtureChanges.sampleID }) {
            // This branch uses a real workspace ID. Keep its progress bound to that same ID.
            progress.workspaceID = FixtureChanges.id
            progress.linesAdded = UInt32(FixtureChanges.summary.added)
            progress.linesRemoved = UInt32(FixtureChanges.summary.removed)
            snapshot.workspaceProgress.append(progress)
        }
        if ProcessInfo.processInfo.arguments.contains("--fixture-checks-pending"),
           var progress = NeedsYouFixture.progress(nowMs: nowMs).first(where: { $0.workspaceID == "ws-f1" }) {
            // The unmodified progress sample and Ship sample name different pulls.
            let pull = PhoneShipSample.git(of: progress.workspaceID).pullRequest
            for step in progress.left.indices where !progress.left[step].url.isEmpty {
                progress.left[step].url = pull.url
                if progress.left[step].id == "ci" { progress.left[step].text = "Checks pending" }
            }
            snapshot.workspaceProgress.append(progress)
        }
        if ProcessInfo.processInfo.arguments.contains("--fixture-review-mark"),
           let index = snapshot.workspaces.firstIndex(where: { $0.workspaceID == "ws-admin" }),
           var progress = NeedsYouFixture.progress(nowMs: nowMs).first(where: { $0.workspaceID == "ws-admin" }),
           let number = PhoneShip.reference(in: progress) {
            var group = BNWorkspaceGroup()
            group.groupID = "fixture-review"
            group.name = "Dashboard"
            snapshot.workspaceGroups = [group]
            snapshot.workspaces[index].groupID = group.groupID
            // This group's pull belongs to the project. The ungrouped sample's belongs to another repository.
            for step in progress.left.indices where ["pr_open", "merge"].contains(progress.left[step].id) {
                progress.left[step].url = "\(PhoneShipSample.repository)/pull/\(number)"
            }
            let pull = PhoneShipSample.git(of: "ws-admin").pullRequest
            if pull.number == number, pull.reviewDecision == "REVIEW_REQUIRED",
               let position = progress.left.firstIndex(where: { $0.id == "up_to_date" }) {
                var review = BNLeftRow()
                review.id = "reviews"
                review.state = .notDone
                review.who = .github
                review.text = "Waits for a review"
                review.url = pull.url
                progress.left.insert(review, at: position)
            }
            snapshot.workspaceProgress.append(progress)
        }
        if waits {
            var space = BNWorkspace()
            space.workspaceID = BastionID.make()
            space.projectID = other.projectID
            space.name = "Standings review"
            space.state = .ready
            snapshot.workspaces.append(space)
            for scheduled in [true, false] {
                let id = BastionID.make()
                let age: UInt64 = scheduled ? 1_800_000 : 900_000
                let events = try events(id: id, state: .unread, detail: "Paused at the usage limit.", nowMs: nowMs, ageMs: age)
                stored[id] = events
                var record = chat(id: id, workspace: space.workspaceID, title: scheduled ? "Check standings" : "Review the export",
                                  state: .idle, activeMs: events.first?.tsMs ?? 0, events: events)
                record.account = account.name
                if usageMove, !scheduled, let reserve = organization.accounts.last { record.account = reserve.name }
                record.state = .limitWait
                record.continueAtReset = scheduled ? "on" : "off"
                if scheduled {
                    record.resetsAtMs = nowMs + 3_600_000
                    record.continuesAtMs = nowMs + 3_660_000
                    // Put the manual wait after the two cards allowed to inspect approvals.
                    if usageMove && railWait {
                        for question in ["Check imports", "Check filters"] {
                            let questionID = BastionID.make()
                            let history = try conversation()
                            stored[questionID] = history
                            snapshot.chats.append(chat(id: questionID, workspace: space.workspaceID, title: question,
                                                       state: .needsYou, activeMs: record.activeMs, events: history))
                        }
                    }
                }
                snapshot.chats.append(record)
            }
        }
        for tab in PhoneTerminalSample.tabs {
            var terminal = BNTerminalInfo()
            terminal.terminalID = tab.id
            terminal.title = tab.title
            terminal.folder = PhoneSample.chatWorkspace.folder
            terminal.workspaceID = terminalWorkspace
            terminal.state = .running
            terminal.epoch = FixtureWorld.epoch
            terminal.cols = terminalCols
            terminal.rows = terminalRows
            snapshot.terminals.append(terminal)
        }
        return Made(snapshot: snapshot, stored: stored)
    }

    /// The record of a chat that shows `state` in the phone. The phone shows
    /// "failed" only for a chat that it watched (9.1), so `failed` is idle.
    /// `last_seq` and the approvals that wait are those of its stored events.
    static func chat(id: String, workspace: String, title: String, state: PhoneAgentState, activeMs: UInt64, events: [BNAgentEvent]) -> BNChat {
        var chat = BNChat()
        chat.chatID = id
        chat.workspaceID = workspace
        chat.agent = "claude"
        chat.title = title
        chat.model = FixtureHost.chatModelID
        chat.effort = FixtureHost.chatEffortID
        // What a host gives a Claude chat (CONTRACTS-5.md 3.6): its model and effort menus show.
        chat.capabilities = ["images", "model_list", "effort", "deny_message", "account", "limits"]
        chat.state = .idle
        chat.activeMs = activeMs
        chat.createdMs = activeMs
        chat.lastSeq = events.last?.seq ?? 0
        chat.pendingApprovals = UInt32(pending(events).count)
        switch state {
        case .needsYou: chat.state = .requiresAction
        case .working: chat.state = .running
        case .unread, .idle, .failed: break
        }
        return chat
    }

    /// The approvals that wait: requested, and not resolved after.
    static func pending(_ events: [BNAgentEvent]) -> [BNAgentEvent] {
        var waiting: [BNAgentEvent] = []
        for event in events {
            switch event.body {
            case .approvalRequested?: waiting.append(event)
            case .approvalResolved(let resolved)?: waiting.removeAll { $0.approvalRequested.requestID == resolved.requestID }
            default: break
            }
        }
        return waiting
    }

    /// The stored events of a chat. `needsYou`: the conversation of the
    /// sample. `unread`: one text, the detail of the workspace. Else none.
    static func events(id: String, state: PhoneAgentState, detail: String, nowMs: UInt64, ageMs: UInt64) throws -> [BNAgentEvent] {
        switch state {
        case .needsYou:
            return try conversation()
        case .unread:
            var item = BNItem()
            item.itemID = "text-1"
            item.kind = .assistantText
            item.model = FixtureHost.itemModel
            item.text = detail
            var completed = BNItemCompleted()
            completed.item = item
            var event = BNAgentEvent()
            event.seq = 1
            event.tsMs = nowMs > ageMs ? nowMs - ageMs : 0
            event.turnID = "t1"
            event.itemID = item.itemID
            event.body = .itemCompleted(completed)
            return [event]
        case .working where id == "tab-review" && ProcessInfo.processInfo.arguments.contains("--fixture-running-review"):
            var event = BNAgentEvent()
            event.seq = 1
            event.tsMs = nowMs > ageMs ? nowMs - ageMs : 0
            event.turnID = "review-1"
            event.turnStarted.promptID = "review-prompt"
            if ProcessInfo.processInfo.arguments.contains("--fixture-tool-clock") {
                var call = BNAgentEvent()
                call.seq = 2
                call.tsMs = nowMs
                call.turnID = event.turnID
                call.itemID = "review-read"
                call.itemCompleted.item.itemID = call.itemID
                call.itemCompleted.item.kind = .toolCall
                call.itemCompleted.item.name = "Read"
                call.itemCompleted.item.toolKind = .read
                call.itemCompleted.item.status = .running
                return [event, call]
            }
            return [event]
        case .working, .idle, .failed:
            return []
        }
    }

    /// The text of runs as Markdown: bold, inline code, and a file link as
    /// code "name:line".
    static func markdown(_ runs: [PhoneRun]) -> String {
        runs.map { run -> String in
            switch run {
            case .plain(let text): text
            case .bold(let text): "**\(text)**"
            case .code(let text): "`\(text)`"
            case .file(let name, let line): "`\(name):\(line)`"
            case .link(let text, _): text
            }
        }.joined()
    }

    /// The conversation of `PhoneChatSample.blocks` as the stored events of a
    /// host: the end of the first turn, then the second turn up to its
    /// approval, the last event.
    static func conversation() throws -> [BNAgentEvent] {
        func entry(_ id: String) throws -> PhoneBlock {
            guard let found = PhoneChatSample.blocks.first(where: { $0.id == id }) else { throw FixtureError(description: "the sample chat holds no block \(id)") }
            return found.block
        }
        guard case .agentText(let answer) = try entry("answer"), case .agentList(let list) = try entry("changes"),
            case .tool(let toolTitle, _, _) = try entry("tests"), case .owner(_, let ownerText) = try entry("owner"),
            case .agentText(let ask) = try entry("ask"), case .approval(let approval) = try entry("approval")
        else { throw FixtureError(description: "a block of the sample chat has another kind") }

        var log = EventLog()
        func item(_ id: String, _ kind: BNItemKind) -> BNItem {
            var item = BNItem()
            item.itemID = id
            item.kind = kind
            return item
        }
        func completed(_ item: BNItem) -> BNAgentEvent.OneOf_Body {
            var body = BNItemCompleted()
            body.item = item
            return .itemCompleted(body)
        }
        func state(_ state: BNSessionState) -> BNAgentEvent.OneOf_Body {
            var body = BNSessionStateChanged()
            body.state = state
            return .sessionState(body)
        }

        // The end of the first turn.
        log.turn = "t1"
        log.tsMs = firstTurnMs + 26_000
        var text = item("text-1", .assistantText)
        text.model = FixtureHost.itemModel
        text.text = markdown(answer) + "\n\n" + list.map { "- " + markdown($0) }.joined(separator: "\n")
        log.add(completed(text), item: text.itemID)
        var tool = item("tool-1", .toolCall)
        tool.name = "Bash"
        tool.toolKind = .execute
        tool.title = toolTitle
        tool.inputJson = #"{"command":"npm test -- lib/scoring","description":"\#(tool.title)"}"#
        tool.status = .running
        log.add(completed(tool), item: tool.itemID)
        log.tsMs += 3_100
        tool.inputJson = ""
        tool.status = .completed
        tool.output = "> web@0.1.0 test\n> vitest run lib/scoring\n\n Test Files  2 passed (2)\n      Tests  14 passed (14)\n   Duration  3.1s"
        log.add(completed(tool), item: tool.itemID)
        log.tsMs = firstTurnMs + 48_000
        var usage = BNUsageUpdated()
        var amounts = BNModelUsage()
        amounts.model = FixtureHost.itemModel
        amounts.inputNew = 1_840
        amounts.output = 912
        amounts.contextWindow = 200_000
        usage.turn = [amounts]
        log.add(.usageUpdated(usage))
        var ended = BNTurnCompleted()
        ended.status = .completed
        ended.durationMs = 48_000
        ended.numTurns = 7
        log.add(.turnCompleted(ended))
        log.add(state(.idle))

        // The second turn: the owner, the agent, a tool call that waits.
        log.turn = "t2"
        log.tsMs = secondTurnMs
        var started = BNTurnStarted()
        started.promptID = "p2"
        log.add(.turnStarted(started))
        var delivered = BNPromptEvent()
        delivered.promptID = "p2"
        delivered.state = .delivered
        log.add(.prompt(delivered))
        var owner = item("prompt-p2", .userMessage)
        var block = BNPromptBlock()
        block.text = ownerText
        owner.blocks = [block]
        log.add(completed(owner), item: owner.itemID)
        log.add(state(.running))
        log.tsMs += 4_000
        if ProcessInfo.processInfo.arguments.contains("--fixture-before-request") {
            var read = item("fixture-read", .toolCall)
            read.name = "Read"
            read.toolKind = .read
            read.status = .completed
            read.output = "First fixture line\nSecond fixture line"
            log.add(completed(read), item: read.itemID)
        }
        var plan = item("text-2", .assistantText)
        plan.model = FixtureHost.itemModel
        plan.text = markdown(ask)
        log.add(completed(plan), item: plan.itemID)
        let input = try JSONSerialization.data(
            withJSONObject: ["command": approval.command, "description": approval.detail], options: [.sortedKeys, .withoutEscapingSlashes])
        var server = item("tool-2", .toolCall)
        server.name = "Bash"
        server.toolKind = .execute
        server.title = approval.detail
        server.inputJson = String(decoding: input, as: UTF8.self)
        server.status = .awaitingApproval
        log.add(completed(server), item: server.itemID)
        log.add(state(.requiresAction))
        var request = BNApprovalRequested()
        request.requestID = "req-1"
        request.toolName = "Bash"
        request.title = "Bash"
        request.description_p = approval.detail
        request.inputJson = server.inputJson
        request.options = [.allowOnce, .deny]
        log.add(.approvalRequested(request), item: server.itemID)
        return log.events
    }

    /// Numbers the stored events of a list and gives each its time.
    struct EventLog {
        var turn = ""
        var tsMs: UInt64 = 0
        var events: [BNAgentEvent] = []

        mutating func add(_ body: BNAgentEvent.OneOf_Body, item: String = "") {
            var event = BNAgentEvent()
            event.seq = UInt64(events.count) + 1
            event.tsMs = tsMs
            event.turnID = turn
            event.itemID = item
            event.body = body
            events.append(event)
        }
    }
}

private let fixtureLog = Logger(subsystem: "com.marclamy.bastion", category: "fixture")

/// One connection to the fixture host: it answers each client message at once,
/// as the host of 3.2 and 6 would, and never opens a socket.
actor FixtureTransport: Transport {
    private enum Phase {
        case start, challenged, proven
    }

    private let key: P256.Signing.PrivateKey
    private let comparison: FixtureToolComparison?
    private var hostID: String { comparison == .work ? FixtureToolComparison.workID : FixtureHost.hostID }
    private let world: FixtureWorld
    private let maxPayload: Int
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private var open = true
    private var phase = Phase.start
    private var closeAfterAnswer = false
    private var streams: [UInt32: String] = [:]
    private var archiveReviews: [String: FixtureArchive] = [:]
    private var recordedTurn: BNReadTurnPreview?
    private var modelPeriod: Range<UInt64>?
    private var listedArtifacts = false
    fileprivate static let artifactFixture = ["--fixture", "--fixture-agent-turns", "--fixture-workspace-artifacts"]
        .allSatisfy(ProcessInfo.processInfo.arguments.contains)
    fileprivate static let receiptFixture = ["--fixture", "--fixture-build-receipt"]
        .allSatisfy(ProcessInfo.processInfo.arguments.contains)
    fileprivate static let artifactPages = [page("current", "Current walk"), page("prior", "Previous walk")]
    // The saved prior.html snapshot differs from the later contents in the archive.
    fileprivate static let archivePages = [page("overlook", "Archived overlook"), page("prior", "Revised walk")]

    private static func page(_ name: String, _ label: String) -> BNFileContent {
        let html = """
            <title>Walk report</title>
            <style>
            body{font:36px system-ui;margin:8%;color:CanvasText;background:Canvas}
            article{border-top:12px solid #ca6742;padding-top:1em}
            h1{font-size:2em;margin:.4em 0}
            </style>
            <article>TRAIL JOURNAL<h1>\(label)</h1><p>Lake overlook · Meadow loop · Ridge trail</p></article>
            """
        var file = BNFileContent()
        file.path = ".context/artifacts/\(name).html"
        file.data = Data(html.utf8)
        file.bytes = UInt64(file.data.count)
        file.revision = KeyProofs.fingerprint(file.data)
        file.text = true
        return file
    }

    /// `maxPayload` is the largest payload of one frame of terminal output:
    /// a test gives a small one to split a small snapshot.
    init(world: FixtureWorld = FixtureWorld(), maxPayload: Int = Limits.maxTerminalPayload,
         comparison: FixtureToolComparison? = nil) throws {
        guard let scalar = KeyProofs.bytes(hex: FixtureHost.hostScalarHex) else { throw FixtureError(description: "the fixture key does not read") }
        guard maxPayload > 0 else { throw FixtureError(description: "a frame holds no byte") }
        self.comparison = comparison
        key = comparison == .work ? FixtureToolComparison.key : try P256.Signing.PrivateKey(rawRepresentation: scalar)
        self.world = world
        self.maxPayload = maxPayload
    }

    func send(_ frame: Data) async throws {
        guard open else { throw TransportError.notConnected("closed") }
        let decoded: ClientFrame
        do {
            decoded = try FrameCodec.decodeFromClient(frame)
        } catch {
            try deliver(refuse(.badFrame, "The fixture host cannot read this frame."))
            return
        }
        switch decoded {
        case .message(let message):
            try deliver(await answer(message))
        case .input(let header, let payload):
            guard phase == .proven else {
                try deliver(refuse(.badFrame, "The fixture host takes no input yet."))
                return
            }
            try await input(header, payload)
        }
    }

    func receive() async throws -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        guard open else { return nil }
        return await withCheckedContinuation { waiter = $0 }
    }

    func close() async {
        push(nil)
    }

    private func deliver(_ frames: [HostFrame]) throws {
        for frame in frames {
            switch frame {
            case .message(let reply): push(try FrameCodec.encode(reply))
            case .output(let header, let payload): push(try FrameCodec.encodeTerminal(header, payload: payload))
            }
        }
        if closeAfterAnswer { push(nil) }
    }

    private func push(_ frame: Data?) {
        guard open else { return }
        if frame == nil { open = false }
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    private func refuse(_ code: BNErrorCode, _ text: String = "The fixture host refuses this frame.") -> [HostFrame] {
        var reply = BNHostMessage()
        reply.goodbye.error.code = code
        reply.goodbye.error.message = text
        closeAfterAnswer = true
        return [.message(reply)]
    }

    private func answer(_ message: BNClientMessage) async -> [HostFrame] {
        switch phase {
        case .start:
            guard case .hello(let hello) = message.body else { return refuse(.badFrame, "The first frame must be hello.") }
            return keyedHello(hello)
        case .challenged:
            guard case .keyProof = message.body else { return refuse(.badFrame, "The next frame must be key_proof.") }
            phase = .proven
            var reply = BNHostMessage()
            reply.welcome.protocol = Limits.protocolVersion
            reply.welcome.hostID = hostID
            reply.welcome.hostName = comparison == .work ? PhoneMachine.work.name : PhoneMachine.home.name
            reply.welcome.hostTimeMs = UInt64(Date().timeIntervalSince1970 * 1000)
            reply.welcome.os = "macos"
            reply.welcome.arch = "arm64"
            reply.welcome.features = ["terminals"]
            if world.machineLoad?.factsEnabled == true { reply.welcome.build = "1.2.3" }
            return [.message(reply)]
        case .proven:
            return await proven(message)
        }
    }

    /// 3.2 host rules 1 to 4 and 2.2: the range of versions, the fields, the challenge.
    private func keyedHello(_ hello: BNHello) -> [HostFrame] {
        let cmax = hello.protocol
        let cmin = hello.protocolMin == 0 ? cmax : hello.protocolMin
        guard cmax != 0, cmin <= cmax else { return refuse(.badFrame, "The range of versions is not valid.") }
        if min(cmax, Limits.protocolVersion) < max(cmin, Limits.protocolVersion) {
            var reply = BNHostMessage()
            reply.reject.code = .updateRequired
            reply.reject.hostBuild = "fixture"
            if cmax >= 2 {
                reply.reject.protocolMin = Limits.protocolVersionMin
                reply.reject.protocolMax = Limits.protocolVersion
            }
            reply.reject.message =
                "This client speaks protocol \(cmin) to \(cmax), this host \(Limits.protocolVersionMin) to \(Limits.protocolVersion)."
            closeAfterAnswer = true
            return [.message(reply)]
        }
        guard hello.clientNonce.count == Limits.authNonceBytes, hello.deviceID.isEmpty, hello.token.isEmpty, hello.resume.isEmpty else {
            return refuse(.badFrame, "The hello of a keyed device holds a field that it must leave empty.")
        }
        let hostNonce = Data((0..<Limits.authNonceBytes).map { _ in UInt8.random(in: 0...255) })
        let endpoint = comparison == .work ? FixtureHost.awayEndpoint : FixtureHost.endpoint
        guard let address = TailnetCheck.address(endpoint?.host ?? "") else { return refuse(.internal, "Invalid fixture address.") }
        let addresses = [address]
        var reply = BNHostMessage()
        do {
            let input = try KeyProofs.hostProofInput(
                hostID: hostID, clientNonce: hello.clientNonce, hostNonce: hostNonce, addresses: addresses)
            reply.keyChallenge.signature = try key.signature(for: input).rawRepresentation
        } catch {
            return refuse(.internal, "The fixture host cannot sign.")
        }
        phase = .challenged
        reply.keyChallenge.hostID = hostID
        reply.keyChallenge.hostKey = key.publicKey.x963Representation
        reply.keyChallenge.hostNonce = hostNonce
        reply.keyChallenge.addresses = addresses
        return [.message(reply)]
    }

    /// A frame after `welcome`.
    private func proven(_ message: BNClientMessage) async -> [HostFrame] {
        var reply = BNHostMessage()
        switch message.body {
        case .subscribe(let subscribe):
            return await subscribed(subscribe)
        case .unsubscribe(let unsubscribe):
            streams[unsubscribe.handle] = nil
            return []
        case .command(let command):
            return await run(command)
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
            return [.message(reply)]
        case .hello, .keyProof, .pairRequest, .pairCancel:
            return refuse(.badFrame, "A frame of a handshake after welcome.")
        default:
            return []
        }
    }

    private func result(_ command: BNCommand) -> BNHostMessage {
        var reply = BNHostMessage()
        reply.commandResult.commandID = command.commandID
        return reply
    }

    private func failed(_ command: BNCommand, _ code: BNErrorCode, _ text: String) -> [HostFrame] {
        var reply = result(command)
        reply.commandResult.error.code = code
        reply.commandResult.error.message = text
        return [.message(reply)]
    }

    private func run(_ command: BNCommand) async -> [HostFrame] {
        var reply = result(command)
        // Card A3000: the nine commands of part 30, with the `host` events of each.
        if let body = command.body, let answer = await world.chiefCommand(body, now: Date()) {
            reply.commandResult.result = answer.result
            return [.message(reply)] + hostEvents(answer.events)
        }
        switch command.body {
        case .checkAgent(let check) where comparison != nil:
            guard let comparison, let status = await world.checkAgent(check, on: comparison) else {
                return failed(command, .invalidArgument, "Unknown fixture agent or account.")
            }
            reply.commandResult.agentStatus = status
            return [.message(reply)]
        case .listHabits:
            guard let list = await world.listHabits() else {
                return failed(command, .invalidArgument, "Habits are unavailable on this fixture.")
            }
            reply.commandResult.habitBook = list
            return [.message(reply)]
        case .readHabitActivity(let request):
            guard let activity = await world.readHabitActivity(request) else {
                return failed(command, .failedPrecondition, "The fixture habits changed.")
            }
            reply.commandResult.habitActivity = activity
            return [.message(reply)]
        case .changeHabit(let request):
            guard await world.changeHabit(request) else {
                return failed(command, .failedPrecondition, "The fixture habits changed.")
            }
            reply.commandResult.done = BNDone()
            return [.message(reply)]
        case .listOwnerMemories:
            guard let list = await world.listMemory() else {
                return failed(command, .invalidArgument, "Memory is unavailable on this fixture.")
            }
            reply.commandResult.ownerMemories = list
            return [.message(reply)]
        case .changeOwnerMemory(let request):
            guard await world.changeMemory(request) else {
                return failed(command, .failedPrecondition, "The fixture memory changed.")
            }
            reply.commandResult.done = BNDone()
            return [.message(reply)]
        case .listChatTools(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-tool-map"):
            guard await world.record(chat: request.chatID)?.agent == "claude" else {
                return failed(command, .notFound, "No such fixture agent.")
            }
            reply.commandResult.chatTools.chatID = request.chatID
            reply.commandResult.chatTools.builtinKnown = true
            reply.commandResult.chatTools.tools = ["Read", "Edit"].map { name in
                var tool = BNToolEntry()
                tool.key = "builtin:claude:\(name)"
                tool.name = name
                tool.origin = .builtIn
                tool.scope = .workspace
                tool.state = .on
                tool.offered = true
                return tool
            }
            return [.message(reply)]
        case .listChatTools(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-tool-access"):
            guard await world.record(chat: request.chatID) != nil else {
                return failed(command, .notFound, "No such fixture chat.")
            }
            var edit = BNToolEntry()
            edit.key = "builtin:claude:Edit"
            edit.name = "Edit"
            edit.origin = .builtIn
            edit.scope = .workspace
            edit.state = .off
            edit.offered = true
            edit.nextPrompt = true
            var nested = BNToolEntry()
            nested.key = "hub:run_agent"
            nested.name = "mcp__bastion__run_agent"
            nested.origin = .engine
            nested.scope = .default
            nested.state = .on
            nested.offered = true
            nested.asks = true
            nested.nextPrompt = true
            reply.commandResult.chatTools.chatID = request.chatID
            reply.commandResult.chatTools.builtinKnown = false
            reply.commandResult.chatTools.cut = true
            reply.commandResult.chatTools.tools = [edit, nested]
            return [.message(reply)]
        case .checkedChatAction(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-usage-wait"):
            guard let event = await world.setRestart(request) else {
                return failed(command, .failedPrecondition, "The waiting chat changed.")
            }
            reply.commandResult.done = BNDone()
            return hostEvents([event]) + [.message(reply)]
        case .reconnectMcpServer(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-hub-retry"):
            guard let (server, event) = await world.reconnectHub(request.serverID) else {
                return failed(command, .failedPrecondition, "The server changed.")
            }
            reply.commandResult.mcpServer = server
            if ProcessInfo.processInfo.arguments.contains("--fixture-hub-event-first") {
                return hostEvents([event]) + [.message(reply)]
            }
            return [.message(reply)] + hostEvents([event])
        case .readResetWindow(let target) where ProcessInfo.processInfo.arguments.contains("--fixture-reset-default"):
            guard let result = await world.readWindow(target) else {
                return failed(command, .failedPrecondition, "The restart default changed.")
            }
            reply.commandResult.resetWindow = result
            return [.message(reply)]
        case .setResetWindow(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-reset-default"):
            guard await world.setWindow(request) else {
                return failed(command, .failedPrecondition, "The longest wait changed.")
            }
            reply.commandResult.done = BNDone()
            return [.message(reply)]
        case .setResetDefault(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-reset-default"):
            guard let (organization, event) = await world.setResetDefault(request) else {
                return failed(command, .failedPrecondition, "The restart default changed.")
            }
            reply.commandResult.organization = organization
            return [.message(reply)] + hostEvents([event])
        case .setAccountChange(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-account-priority"):
            guard let (organization, event) = await world.setAccountChange(request) else {
                return failed(command, .failedPrecondition, "The account settings changed.")
            }
            reply.commandResult.organization = organization
            return [.message(reply)] + hostEvents([event])
        case .readClaudeNewChatMode(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-account-priority"):
            guard let result = await world.readMode(request) else {
                return failed(command, .failedPrecondition, "The accounts changed.")
            }
            reply.commandResult.claudeNewChatMode = result
            return [.message(reply)]
        case .setClaudeNewChatMode(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-account-priority"):
            guard await world.setMode(request) else {
                return failed(command, .failedPrecondition, "The setting changed.")
            }
            reply.commandResult.done = BNDone()
            return [.message(reply)]
        case .preferClaudeAccount(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-account-priority"):
            guard let (organization, event) = await world.prefer(request) else {
                return failed(command, .failedPrecondition, "The account order changed.")
            }
            reply.commandResult.organization = organization
            return [.message(reply)] + hostEvents([event])
        case .readBranchCommits(let request) where FixtureChanges.historyEnabled:
            guard request.workspaceID == FixtureChanges.id,
                  let history = FixtureChanges.history(request, in: await world.hostState().snapshot) else {
                return failed(command, .failedPrecondition, "The fixture branch changed.")
            }
            reply.commandResult.branchCommits = history
            return [.message(reply)]
        case .diffWorkspace(let request):
            do {
                reply.commandResult.diff = try await world.changes(request.workspaceID)
                return [.message(reply)]
            } catch {
                return failed(command, error.code, error.message)
            }
        case .diffFile(let request):
            do {
                _ = try await world.changes(request.workspaceID)
                reply.commandResult.fileDiff = try FixtureChanges.file(request)
                return [.message(reply)]
            } catch {
                return failed(command, error.code, error.message)
            }
        case .previewArchive(let request):
            do {
                let review = try await world.archiveReview(request.workspaceID)
                archiveReviews[request.workspaceID] = review
                reply.commandResult.archivePreview = review.preview
                return [.message(reply)]
            } catch {
                archiveReviews[request.workspaceID] = nil
                return failed(command, error.code, error.message)
            }
        case .archiveWorkspace(let request):
            do {
                let review = archiveReviews.removeValue(forKey: request.workspaceID)
                let change = try await world.archive(request, reviewed: review, now: Date())
                reply.commandResult.workspace = change.workspace
                return [.message(reply)] + hostEvents(change.events)
            } catch {
                return failed(command, error.code, error.message)
            }
        case .restoreWorkspace(let request):
            do {
                let change = try await world.restore(request.workspaceID)
                reply.commandResult.workspace = change.workspace
                return [.message(reply)] + hostEvents(change.events)
            } catch {
                return failed(command, error.code, error.message)
            }
        case .readReviewAlerts where world.phoneAlerts != nil:
            guard let settings = await world.phoneAlerts?.readReview() else {
                return failed(command, .invalidArgument, "Update the fixture Mac to read pull request alerts.")
            }
            reply.commandResult.reviewAlerts = settings
            return [.message(reply)]
        case .changeReviewAlerts(let request) where world.phoneAlerts != nil:
            guard let alerts = world.phoneAlerts, await alerts.changeReview(request) else {
                return failed(command, .failedPrecondition, "Fixture pull request alerts changed.")
            }
            if await alerts.reviewMode == .loseReceipt {
                closeAfterAnswer = true
                return []
            }
            reply.commandResult.done = BNDone()
            return [.message(reply)]
        case .readPhoneAlerts where world.phoneAlerts != nil:
            guard let alerts = world.phoneAlerts, let settings = await alerts.read() else {
                return failed(command, .invalidArgument, "Update the fixture Mac to read agent alerts.")
            }
            reply.commandResult.phoneAlerts = settings
            return [.message(reply)]
        case .changePhoneAlerts(let request) where world.phoneAlerts != nil:
            guard await world.phoneAlerts?.change(request) == true else {
                return failed(command, .failedPrecondition, "Fixture alert preferences changed.")
            }
            reply.commandResult.done = BNDone()
            return [.message(reply)]
        case .readMachineFacts where world.machineLoad?.factsEnabled == true:
            guard let report = await world.machineLoad?.readFacts() else {
                return failed(command, .failedPrecondition, "Fixture Mac details unavailable.")
            }
            reply.commandResult.machineFacts = report
            return [.message(reply)]
        case .readMachineLoad where world.machineLoad != nil:
            guard let report = await world.machineLoad?.read() else {
                return failed(command, .failedPrecondition, "Fixture load command unavailable.")
            }
            reply.commandResult.machineLoad = report
            return [.message(reply)]
        case .readMachineHealth where world.machineLoad != nil || ProcessInfo.processInfo.arguments.contains("--fixture-machine-sleep"):
            reply.commandResult.machineHealth = await world.sleepHealth()
            return [.message(reply)]
        case .setKeepAwake(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-machine-sleep"):
            reply.commandResult.machineHealth = await world.sleepHealth(request.keepAwake)
            return [.message(reply)]
        case .limitHistory(let query):
            guard let usage = world.usage else { return failed(command, .internal, "The fixture has no account usage.") }
            reply.commandResult.limitSamples = usage.limits(query)
            return [.message(reply)]
        case .listFiles(let request) where Self.artifactFixture:
            guard request.after.isEmpty, await world.hostState().snapshot.workspaces.contains(where: {
                $0.workspaceID == request.workspaceID && $0.state == .ready
            }) else { return failed(command, .failedPrecondition, "The fixture workspace changed.") }
            reply.commandResult.files.entries = Self.artifactPages.map { page in
                var entry = BNFileEntry()
                entry.path = page.path
                entry.kind = .file
                entry.git = .ignored
                entry.bytes = UInt64(page.data.count)
                return entry
            }
            if !listedArtifacts { reply.commandResult.files.skippedNames = 1 }
            listedArtifacts = true
            return [.message(reply)]
        case .readWorkspaceArtifact(let request) where Self.artifactFixture:
            guard let page = Self.artifactPages.first(where: { $0.path.utf8.elementsEqual(request.path.utf8) }),
                  await world.hostState().snapshot.workspaces.contains(where: {
                      $0.workspaceID == request.workspaceID && $0.createdMs == request.workspaceCreatedMs && $0.state == .ready
                  }) else { return failed(command, .failedPrecondition, "The fixture page changed.") }
            reply.commandResult.file = page
            return [.message(reply)]
        case .listSavedArtifacts where Self.artifactFixture:
            reply.commandResult.savedArtifacts = await world.savedArtifacts
            return [.message(reply)]
        case .listArchivedArtifacts(let request) where Self.artifactFixture:
            guard await world.archivedSource(request.workspaceID, created: request.workspaceCreatedMs, archived: request.archivedMs) != nil
            else { return failed(command, .failedPrecondition, "The fixture archive changed.") }
            reply.commandResult.archivedArtifacts.archive = request
            reply.commandResult.archivedArtifacts.paths = Self.archivePages.map(\.path)
            return [.message(reply)]
        case .readArchivedArtifact(let request) where Self.artifactFixture:
            let source = request.source
            guard await world.archivedSource(source.workspaceID, created: source.workspaceCreatedMs, archived: request.archivedMs) != nil,
                  let page = Self.archivePages.first(where: { $0.path.utf8.elementsEqual(source.path.utf8) }) else {
                return failed(command, .failedPrecondition, "The fixture archive changed.")
            }
            reply.commandResult.file = page
            return [.message(reply)]
        case .saveArchivedArtifact(let request) where Self.artifactFixture:
            var change = BNChangeSavedArtifact()
            change.expectedRevision = request.expectedRevision
            change.save = request.page
            guard let list = await world.changeSavedArtifact(change, archivedMs: request.archivedMs) else {
                return failed(command, .failedPrecondition, "The archived pages changed.")
            }
            reply.commandResult.savedArtifacts = list
            return [.message(reply)]
        case .readSavedArtifact(let request) where Self.artifactFixture:
            guard await world.savedArtifacts.entries.contains(request.saved),
                  let page = (Self.artifactPages + Self.archivePages).first(where: {
                      $0.path.utf8.elementsEqual(request.saved.source.path.utf8) && $0.revision == request.saved.revision
                  }) else {
                return failed(command, .failedPrecondition, "The fixture copy changed.")
            }
            reply.commandResult.file = page
            return [.message(reply)]
        case .changeSavedArtifact(let request) where Self.artifactFixture:
            guard let list = await world.changeSavedArtifact(request) else {
                return failed(command, .failedPrecondition, "The saved pages changed.")
            }
            reply.commandResult.savedArtifacts = list
            return [.message(reply)]
        case .readChatPreview(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-chat-previews"):
            guard let chat = await world.record(chat: request.chatID), chat.workspaceID == request.workspaceID,
                  chat.createdMs == request.chatCreatedMs, chat.lastSeq == request.throughSeq,
                  let events = await world.events(chat: request.chatID) else {
                return failed(command, .failedPrecondition, "The fixture history changed.")
            }
            var preview = BNChatPreview()
            preview.target = request
            if let text = events.last(where: { $0.itemCompleted.item.kind == .assistantText }) {
                preview.replySeq = text.seq
                preview.line = text.itemCompleted.item.text
            }
            reply.commandResult.chatPreview = preview
            return [.message(reply)]
        case .readRecentTools(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-agent-turns"):
            guard let chat = await world.record(chat: request.chatID), chat.workspaceID == request.workspaceID,
                  chat.createdMs == request.chatCreatedMs, chat.lastSeq == request.throughSeq,
                  let events = await world.events(chat: request.chatID) else {
                return failed(command, .failedPrecondition, "The fixture history changed.")
            }
            var report = BNRecentTools()
            report.target = request
            report.events = events.filter { $0.itemCompleted.item.kind == .toolCall && $0.itemID == "one" }
            report.firstSeq = report.events.first?.seq ?? request.throughSeq
            reply.commandResult.recentTools = report
            return [.message(reply)]
        case .readTurnPreview(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-agent-turns"):
            guard let recordedTurn, request == recordedTurn else {
                return failed(command, .failedPrecondition, "The fixture turn changed.")
            }
            var preview = BNTurnPreview()
            preview.target = recordedTurn
            if recordedTurn.outcome == .completed {
                preview.prompt = "Check the activity chart labels."
                preview.response = "The chart labels match the recorded dates."
            } else {
                preview.prompt = "Compare the dates."
            }
            reply.commandResult.turnPreview = preview
            return [.message(reply)]
        case .usageQuery(let query) where ProcessInfo.processInfo.arguments.contains("--fixture-agent-turns")
            && (query.groupBy == [.workspace, .turn, .turnStatus, .costReported, .durationReported] ||
                query.groupBy == [.workspace, .chat, .toolTurn, .toolItem, .tool, .toolStatus, .toolApproval, .toolDurationReported]):
            let snapshot = await world.hostState().snapshot
            let calls = query.groupBy.contains(.toolItem)
            let keys: [BNUsageKey] = calls ? [.workspace, .chat, .toolTurn] : [.workspace, .chat]
            guard query.filter.map(\.key) == keys, query.fromMs < query.toMs,
                  let rootID = query.filter[1].values.first,
                  let chat = snapshot.chats.first(where: { rootID == $0.chatID }),
                  query.filter[0].values == [chat.workspaceID], query.fromMs >= chat.createdMs,
                  BastionID.isValid(chat.chatID), BastionID.isValid(chat.workspaceID) else {
                return failed(command, .invalidArgument, "Missing agent turn scope.")
            }
            let family = query.filter[1].values
            if family.count > 1 {
                let children = snapshot.chats.filter { $0.parentChatID == rootID && $0.workspaceID == chat.workspaceID }
                guard !calls, chat.parentChatID.isEmpty, family == [rootID] + children.map(\.chatID).sorted() else {
                    return failed(command, .invalidArgument, "Unknown agent branch.")
                }
            }
            if calls {
                guard query.filter[2].values == ["t1"] else { return failed(command, .invalidArgument, "Unknown turn.") }
                var report = BNUsageReport()
                if chat.parentChatID.isEmpty {
                    var call = BNUsageRow()
                    call.chatID = chat.chatID
                    call.turnID = "t1"
                    call.tsMs = query.toMs - 1
                    call.calls = 1
                    call.durationMs = FixtureContent.recordedReadMs
                    let scope = [chat.workspaceID, chat.chatID, call.turnID]
                    call.keys = scope + ["one", "Read", "completed", "allow_once", "reported"]
                    report.rows.append(call)
                    call.durationMs = 0
                    call.keys = scope + ["two", "Edit", "declined", "deny", "missing"]
                    report.rows.append(call)
                }
                reply.commandResult.usageReport = report
                return [.message(reply)]
            }
            var turn = BNUsageRow()
            turn.chatID = chat.chatID
            turn.turnID = "t1"
            turn.tsMs = query.toMs - 1
            turn.turns = 1
            let lead = chat.parentChatID.isEmpty
            turn.keys = [chat.workspaceID, chat.chatID + "/" + turn.turnID,
                         lead ? "completed" : "interrupted", lead ? "reported" : "missing", "reported"]
            if lead { turn.costReportedUsd = 1.25 }
            turn.durationMs = lead ? 12_500 : 0
            var target = BNReadTurnPreview()
            target.workspaceID = chat.workspaceID
            target.chatID = chat.chatID
            target.chatCreatedMs = chat.createdMs
            target.turnID = turn.turnID
            target.usageMs = turn.tsMs
            target.outcome = lead ? .completed : .interrupted
            if family.count == 1 { recordedTurn = target }
            reply.commandResult.usageReport.rows = [turn]
            for id in family.dropFirst() {
                var helper = turn
                helper.chatID = id
                helper.keys = [chat.workspaceID, id + "/" + turn.turnID, "interrupted", "missing", "reported"]
                helper.costReportedUsd = 0
                helper.durationMs = 0
                reply.commandResult.usageReport.rows.append(helper)
            }
            return [.message(reply)]
        case .usageQuery(let query) where query.groupBy == [.day, .organization, .agent, .account]
            && query.filter.isEmpty && ProcessInfo.processInfo.arguments.contains("--fixture-usage-daily"):
            let snapshot = await world.hostState().snapshot
            guard let usage = world.usage, case .success(let report) = usage.report(query),
                  let accounts = snapshot.organizations.first?.accounts else {
                return failed(command, .internal, "No fixture account report.")
            }
            reply.commandResult.usageReport.rows = report.rows.flatMap { row in
                zip(accounts, [3.0, 1.0]).map { account, amount in
                    var item = row
                    item.keys = Array(row.keys.dropLast()) + [account.name]
                    item.costReportedUsd = amount
                    return item
                }
            }
            return [.message(reply)]
        case .usageQuery(let query) where query.groupBy == [.organization, .agent, .account, .model, .workspace]
            && query.filter.isEmpty && ProcessInfo.processInfo.arguments.contains("--fixture-usage-split"):
            let snapshot = await world.hostState().snapshot
            guard let usage = world.usage, case .success(let report) = usage.report(query),
                  let row = report.rows.first else { return failed(command, .internal, "No fixture costs for that interval.") }
            reply.commandResult.usageReport.rows = zip(snapshot.workspaces, [3.0, 1.0]).map { space, amount in
                var part = row
                part.keys = Array(row.keys.dropLast()) + [space.workspaceID]
                part.costReportedUsd = amount
                return part
            }
            return [.message(reply)]
        case .usageQuery(let query) where ProcessInfo.processInfo.arguments.contains("--fixture-model-change")
            && (query.groupBy == [.model] || query.groupBy == [.model, .costReported]) && query.filter.isEmpty:
            guard query.fromMs < query.toMs else { return failed(command, .invalidArgument, "Missing model range.") }
            let range = query.fromMs..<query.toMs
            let checking = query.groupBy.contains(.costReported)
            if !checking { modelPeriod = range }
            guard let shown = modelPeriod else { return failed(command, .failedPrecondition, "Choose a period first.") }
            let prices: [Double]
            if range == shown {
                prices = [6, 2]
            } else if range == WorkspaceSpend.previous(shown, relativeTo: .previousDay, in: .current) {
                prices = [7, 3]
            } else if range == WorkspaceSpend.previous(shown, relativeTo: .previousWeek, in: .current) {
                prices = [3, 1]
            } else {
                return failed(command, .invalidArgument, "The fixture period changed.")
            }
            for (model, cost) in zip(["Large", "Small"], prices) {
                var price = BNUsageRow()
                price.keys = checking ? [model, "reported"] : [model]
                price.turns = 1
                price.costReportedUsd = cost
                reply.commandResult.usageReport.rows.append(price)
            }
            return [.message(reply)]
        case .usageQuery(let query) where query.groupBy == [.workspace] && query.filter.isEmpty
            && ProcessInfo.processInfo.arguments.contains("--fixture-workspace-breakdown"):
            func row(_ id: String, cost: Double, input: UInt64, output: UInt64, time: UInt64) -> BNUsageRow {
                var row = BNUsageRow()
                row.keys = [id]
                row.turns = 1
                row.inputNew.reported = 1
                row.inputNew.value = input
                row.cacheRead.reported = 1
                row.cacheWrite.reported = 1
                row.output.reported = 1
                row.output.value = output
                row.reasoning.reported = 1
                row.costReportedUsd = cost
                row.durationMs = time
                return row
            }
            reply.commandResult.usageReport.rows = [
                row("ws-admin", cost: 4.25, input: 600, output: 250, time: 23_000),
                row(PhoneSample.chatWorkspace.id, cost: 1.25, input: 1_840, output: 912, time: 48_000),
            ]
            if ProcessInfo.processInfo.arguments.contains("--fixture-agent-turns"),
               let task = await world.hostState().snapshot.chats.first(where: {
                   $0.parentChatID.isEmpty && BastionID.isValid($0.workspaceID) && BastionID.isValid($0.chatID)
               }) {
                reply.commandResult.usageReport.rows.append(
                    row(task.workspaceID, cost: 6.50, input: 3_000, output: 1_000, time: 52_000))
            }
            return [.message(reply)]
        case .usageQuery(let query):
            guard let usage = world.usage else { return failed(command, .internal, "The fixture has no account usage.") }
            switch usage.report(query) {
            case .success(let report): reply.commandResult.usageReport = report
            case .failure(let refusal): return failed(command, refusal.code, refusal.message)
            }
            return [.message(reply)]
        case .sendPrompt(let send):
            guard let change = await world.prompt(chat: send.chatID, promptID: send.promptID, blocks: send.blocks, now: Date()) else {
                return failed(command, .notFound, "The fixture host holds no such chat.")
            }
            reply.commandResult.prompt.promptID = send.promptID
            reply.commandResult.prompt.state = .accepted
            return [.message(reply)] + told(change)
        case .answerApproval(let answer):
            do {
                let change = try await world.answerApproval(answer, now: Date())
                reply.commandResult.done = BNDone()
                return [.message(reply)] + told(change)
            } catch {
                return failed(command, error.code, error.message)
            }
        case .resizeTerminal(let resize):
            guard let change = await world.resize(terminal: resize.terminalID, cols: resize.cols, rows: resize.rows) else {
                return failed(command, .notFound, "The fixture host holds no such terminal.")
            }
            reply.commandResult.done = BNDone()
            return [.message(reply)] + told(change)
        case .deleteIdea(let request):
            do {
                try await world.deleteIdea(request)
                reply.commandResult.done = BNDone()
                return [.message(reply)]
            } catch {
                return failed(command, error.code, error.message)
            }
        case .saveIdea(let save):
            switch await world.save(save, now: Date()) {
            case .success(let idea): reply.commandResult.idea = idea
            case .failure(let refusal): return failed(command, refusal.code, refusal.message)
            }
            return [.message(reply)]
        case .putIdeaPhoto(let put):
            switch await world.putPhoto(put) {
            case .success(let photo): reply.commandResult.ideaPhoto = photo
            case .failure(let refusal): return failed(command, refusal.code, refusal.message)
            }
            return [.message(reply)]
        case .readIdeaPhoto(let read):
            guard let photo = await world.readPhoto(read.photoID) else { return failed(command, .notFound, "The fixture host holds no such photo.") }
            reply.commandResult.ideaPhotoData = photo
            return [.message(reply)]
        case .listIdeas:
            reply.commandResult.ideas.ideas = await world.listIdeas()
            return [.message(reply)]
        case .readIdea(let read):
            guard let idea = await world.idea(read.ideaID) else { return failed(command, .notFound, "The fixture host holds no such idea.") }
            reply.commandResult.idea = idea
            return [.message(reply)]
        case .startVoice:
            // As a host with no voice key (CONTRACTS-10.md 4): the fixture never calls ElevenLabs.
            return failed(command, .notFound, FixtureContent.voiceOff)
        case .listTalks:
            reply.commandResult.talks.talks = await world.listTalks()
            return [.message(reply)]
        case .readTalk(let read):
            guard let talk = await world.talk(read.talkID) else { return failed(command, .notFound, "The fixture host holds no such talk.") }
            reply.commandResult.talk = talk
            return [.message(reply)]
        case .readVoiceSettings:
            reply.commandResult.voiceSettings = await world.readVoiceSettings()
            return [.message(reply)]
        case .setVoiceSettings(let set):
            guard let stored = await world.setVoiceSettings(set) else {
                return failed(command, .invalidArgument, "The fixture host keeps a known music step, a voice ID and a voice name.")
            }
            reply.commandResult.voiceSettings = stored
            return [.message(reply)]
        case .listVoices:
            reply.commandResult.voices.voices = FixtureContent.voices
            return [.message(reply)]
        case .readVoiceAgent:
            reply.commandResult.voiceAgent = await world.readVoiceAgent()
            return [.message(reply)]
        case .setVoiceAgent(let set):
            guard let agent = await world.setVoiceAgent(set) else {
                return failed(command, .invalidArgument, "The fixture host offers only the choices of its menu.")
            }
            reply.commandResult.voiceAgent = agent
            return [.message(reply)]
        case .retryChat(let retry) where world.usageMove:
            guard let event = await world.retryMovedChat(retry.chatID) else {
                return failed(command, .failedPrecondition, "No matching account change.")
            }
            reply.commandResult.done = BNDone()
            return [.message(reply)] + hostEvents([event])
        case .setWorkspacePin(let request):
            guard let change = await world.setWorkspacePin(request) else {
                return failed(command, .failedPrecondition, "The fixture workspace changed.")
            }
            reply.commandResult.workspace = change.workspace
            return [.message(reply)] + hostEvents([change.event])
        case .updateChat(let update):
            guard let change = await world.updateChat(update), let chat = change.chat else {
                return failed(command, .notFound, "The fixture host holds no such chat.")
            }
            reply.commandResult.chat = chat
            return [.message(reply)] + told(change)
        case .createChat(let create):
            guard let change = await world.createChat(in: create.workspaceID, agent: create.agent, model: create.model, effort: create.effort, now: Date()), let chat = change.chat else {
                return failed(command, .failedPrecondition, "this workspace is not ready")
            }
            reply.commandResult.chat = chat
            return [.message(reply)] + told(change)
        case .listModels(let list):
            // As the engine: a chat's list is its agent's; an entry's own, Claude Code's or Codex's, before any chat.
            let agents = await world.hostState().snapshot.agents
            var agentID = list.agentID
            if !list.chatID.isEmpty {
                guard let chat = await world.record(chat: list.chatID) else { return failed(command, .notFound, "The fixture host holds no such chat.") }
                agentID = chat.agent
            } else if agentID.isEmpty {
                return failed(command, .invalidArgument, "Name a chat or an agent.")
            } else if let entry = agents.first(where: { $0.agentID == agentID }), entry.kind == .acp {
                return failed(command, .failedPrecondition, "An ACP agent lists its models only inside a chat.")
            } else if !agents.contains(where: { $0.agentID == agentID }) {
                return failed(command, .notFound, "The fixture host has no such agent.")
            }
            reply.commandResult.models = AgentSamples.models(ofAgent: agentID, in: agents)
            return [.message(reply)]
        case .createWorkspace(let create):
            guard let change = await world.createWorkspace(in: create.projectID, now: Date()), let workspace = change.workspace else {
                return failed(command, .notFound, "no project with that ID")
            }
            reply.commandResult.workspace = workspace
            setUpLater(workspace.workspaceID)
            return [.message(reply)] + told(change)
        // Card A1803 (CONTRACTS-18.md 4, 5).
        case .listXPosts(let list):
            reply.commandResult.xPosts = await world.xPosts(
                beforeSeq: list.beforeSeq, folderID: list.folderID, category: list.category, unread: list.unread)
            return [.message(reply)]
        // Card A1805 (CONTRACTS-18.md 11.3).
        case .markXPost(let mark):
            switch await world.markXPost(mark, now: Date()) {
            case .success(let posts): reply.commandResult.xPosts = posts
            case .failure(let refusal): return failed(command, refusal.code, refusal.message)
            }
            return [.message(reply)]
        case .readXAccount:
            reply.commandResult.xAccount = await world.readXAccount()
            return [.message(reply)]
        case .syncX:
            reply.commandResult.xSync = await world.syncX(now: Date())
            return [.message(reply)]
        case .readXMedia(let read):
            // The fixture keeps the pictures of the sample posts; no video file.
            let video = !read.preview && (read.mediaKey.hasPrefix("13_") || read.mediaKey.hasPrefix("16_"))
            guard !video, let data = PhoneXSample.jpeg(of: read.mediaKey, preview: read.preview) else {
                return failed(command, .notFound, "This media is not on the host.")
            }
            guard read.offset <= UInt64(data.count) else { return failed(command, .invalidArgument, "The offset is past the end of this media.") }
            let start = Int(read.offset)
            reply.commandResult.xMediaChunk.mediaKey = read.mediaKey
            reply.commandResult.xMediaChunk.offset = read.offset
            reply.commandResult.xMediaChunk.totalBytes = UInt64(data.count)
            reply.commandResult.xMediaChunk.mediaType = "image/jpeg"
            reply.commandResult.xMediaChunk.data = data.subdata(in: start..<min(data.count, start + Limits.xMediaChunk))
            return [.message(reply)]
        case .listAsks:
            reply.commandResult.asks.asks = await world.listAsks()
            return [.message(reply)]
        case .startBuild(let start):
            switch await world.startBuild(start, now: Date()) {
            case .success(let ask):
                reply.commandResult.ask = ask
                // The rest runs after the answer, as on a host: the workspace, then the ask started there.
                guard ask.state == "starting", let change = await world.createWorkspace(in: ask.projectID, now: Date(), forBuild: Self.receiptFixture),
                    let workspace = change.workspace
                else { return [.message(reply)] }
                if Self.receiptFixture,
                   let built = await world.createChat(in: workspace.workspaceID, agent: ask.agent, now: Date(), forBuild: true),
                   let chat = built.chat {
                    await world.asked(ask.askID, startedIn: workspace.workspaceID, chatID: chat.chatID)
                    return [.message(reply)] + told(change) + told(built)
                }
                await world.asked(ask.askID, startedIn: workspace.workspaceID)
                setUpLater(workspace.workspaceID)
                return [.message(reply)] + told(change)
            case .failure(let refusal):
                return failed(command, refusal.code, refusal.message)
            }
        case .readPullRequest(let read):
            guard let details = await world.readPull(read.workspaceID) else { return failed(command, .notFound, "The fixture host holds no such workspace.") }
            reply.commandResult.pullRequestDetails = details
            return [.message(reply)]
        case .refreshPullRequest(let refresh):
            guard let git = await world.git(refresh.workspaceID) else { return failed(command, .notFound, "The fixture host holds no such workspace.") }
            if git.state.hasPullRequest { reply.commandResult.pullRequest = git.state.pullRequest } else { reply.commandResult.done = BNDone() }
            return [.message(reply)] + (await gitTold(refresh.workspaceID))
        case .readProjectMerges(let request) where ProcessInfo.processInfo.arguments.contains("--fixture-project-merges"):
            guard let report = await world.projectMerges(request) else {
                return failed(command, .failedPrecondition, "The project changed.")
            }
            reply.commandResult.projectMerges = report
            return [.message(reply)]
        case .preparePullMerge(let request):
            guard let target = await world.mergeTarget(), request.workspaceID == target.workspaceID,
                  request.workspaceCreatedMs == target.workspaceCreatedMs, request.number == target.number else {
                return failed(command, .failedPrecondition, "Review this request again.")
            }
            reply.commandResult.pullMergeTarget = target
            return [.message(reply)]
        case .confirmPullMerge(let request):
            switch await world.confirmMerge(request) {
            case .success(let pull): reply.commandResult.pullRequest = pull
            case .failure(let refusal): return failed(command, refusal.code, refusal.message)
            }
            return [.message(reply)] + (await gitTold(PhoneShipSample.readyID))
        case .mergePullRequest(let merge):
            switch await world.merge(merge.workspaceID, method: merge.method) {
            case .success(let pullRequest): reply.commandResult.pullRequest = pullRequest
            case .failure(let refusal): return failed(command, refusal.code, refusal.message)
            }
            return [.message(reply)] + (await gitTold(merge.workspaceID))
        case .pushBranch(let push):
            switch await world.push(push.workspaceID) {
            case .success(let pullRequest?): reply.commandResult.pullRequest = pullRequest
            case .success(nil): reply.commandResult.done = BNDone()
            case .failure(let refusal): return failed(command, refusal.code, refusal.message)
            }
            return [.message(reply)] + (await gitTold(push.workspaceID))
        case .createPullRequest(let create):
            switch await world.createPull(create) {
            case .success(let pullRequest): reply.commandResult.pullRequest = pullRequest
            case .failure(let refusal): return failed(command, refusal.code, refusal.message)
            }
            return [.message(reply)] + (await gitTold(create.workspaceID))
        case .readEvents(let read):
            guard let events = await world.events(chat: read.chatID) else { return failed(command, .notFound, "The fixture host holds no such chat.") }
            let page = events.filter { $0.seq < read.beforeSeq }
            reply.commandResult.events.events = page
            reply.commandResult.events.firstSeq = page.first?.seq ?? 0
            return [.message(reply)]
        default:
            reply.commandResult.done = BNDone()
            return [.message(reply)]
        }
    }

    /// The steps of a new workspace, one each `stepTime`, as a host runs them.
    private func setUpLater(_ workspaceID: String) {
        Task {
            while true {
                try? await Task.sleep(for: FixtureContent.stepTime)
                guard open, let (change, ready) = await world.advance(workspace: workspaceID) else { return }
                do {
                    try deliver(told(change))
                } catch {
                    fixtureLog.error("a step of a new workspace was not told: \(String(describing: error), privacy: .public)")
                    return
                }
                if ready { return }
            }
        }
    }

    /// What a change tells this connection: the events of a chat that it
    /// watches, and the `host` event of the change.
    private func told(_ change: FixtureChange) -> [HostFrame] {
        var frames: [HostFrame] = []
        if let chatID = change.chatID, let handle = handle(of: "session:\(chatID)") {
            for event in change.events {
                var message = BNHostMessage()
                message.sessionEvent.handle = handle
                message.sessionEvent.event = event
                frames.append(.message(message))
            }
        }
        if change.hostSeq > 0, let handle = handle(of: "host") {
            var message = BNHostMessage()
            message.hostEvent.handle = handle
            message.hostEvent.seq = change.hostSeq
            if let chat = change.chat { message.hostEvent.chatUpserted = chat }
            if let terminal = change.terminal { message.hostEvent.terminalUpserted = terminal }
            if let workspace = change.workspace { message.hostEvent.workspaceUpserted = workspace }
            frames.append(.message(message))
        }
        return frames
    }

    /// The new state of a workspace's branch, to the `git:` stream that watches it, as a host tells it at once.
    private func gitTold(_ workspaceID: String) async -> [HostFrame] {
        guard let handle = handle(of: "git:\(workspaceID)"), let git = await world.git(workspaceID) else { return [] }
        var message = BNHostMessage()
        message.gitEvent.handle = handle
        message.gitEvent.seq = git.seq
        message.gitEvent.state = git.state
        return [.message(message)]
    }

    private func handle(of stream: String) -> UInt32? {
        streams.first { $0.value == stream }?.key
    }

    /// Card A3000. The events of Chief as frames of the `host` stream that this connection follows.
    private func hostEvents(_ events: [FixtureWorld.ChiefEvent]) -> [HostFrame] {
        guard let handle = handle(of: "host") else { return [] }
        return events.map { told in
            var message = BNHostMessage()
            message.hostEvent.handle = handle
            message.hostEvent.seq = told.seq
            message.hostEvent.event = told.event
            return .message(message)
        }
    }

    /// Typed bytes come back as the output of the terminal, as a shell echoes them.
    private func input(_ header: TerminalHeader, _ payload: Data) async throws {
        guard let stream = streams[UInt32(header.stream)], stream.hasPrefix("term:") else { return }
        let id = String(stream.dropFirst("term:".count))
        // A terminal echoes Return as a line end: the cursor goes to the next line.
        let echoed = Self.echoed(payload)
        guard let start = await world.echo(echoed, terminal: id) else { return }
        try deliver(output(echoed, stream: header.stream, from: start, snapshot: false))
    }

    /// `bytes` as a shell echoes them: each Return (`\r`) not followed by a line feed becomes a line end (`\r\n`).
    static func echoed(_ bytes: Data) -> Data {
        var out = Data()
        let all = Array(bytes)
        for (index, byte) in all.enumerated() {
            out.append(byte)
            if byte == 0x0d, !(index + 1 < all.count && all[index + 1] == 0x0a) { out.append(0x0a) }
        }
        return out
    }

    private func output(_ bytes: Data, stream: UInt16, from offset: UInt64, snapshot: Bool) -> [HostFrame] {
        var frames: [HostFrame] = []
        var start = bytes.startIndex
        while start < bytes.endIndex {
            let end = bytes.index(start, offsetBy: maxPayload, limitedBy: bytes.endIndex) ?? bytes.endIndex
            let header = TerminalHeader(
                flags: snapshot ? FrameCodec.flagSnapshot : 0, stream: stream, epoch: FixtureWorld.epoch, offset: offset + UInt64(start - bytes.startIndex))
            frames.append(.output(header, payload: bytes[start..<end]))
            start = end
        }
        return frames
    }

    private func stop(_ subscribe: BNSubscribe, _ code: BNErrorCode, _ text: String) -> [HostFrame] {
        var error = BNHostMessage()
        error.streamError.handle = subscribe.handle
        error.streamError.error.code = code
        error.streamError.error.message = text
        error.streamError.ended = true
        return [.message(error)]
    }

    /// The answer to one subscribe: a reset, `resume_current`, `resume_delta`
    /// or `stream_error`.
    private func subscribed(_ subscribe: BNSubscribe) async -> [HostFrame] {
        var reply = BNHostMessage()
        reply.resumeReset.handle = subscribe.handle
        reply.resumeReset.epoch = FixtureWorld.epoch
        reply.resumeReset.reason = .first
        let stream = subscribe.stream
        if stream == "host" {
            let held = await world.hostState()
            streams[subscribe.handle] = stream
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = held.seq
            reply.resumeReset.host.snapshot = held.snapshot
            // Card A3000: the failed action of Chief's sample is in no snapshot; its event follows the first one.
            return [.message(reply)] + hostEvents(await world.chiefAfterSnapshot())
        }
        if stream.hasPrefix("session:") {
            let id = String(stream.dropFirst("session:".count))
            guard let events = await world.events(chat: id), let record = await world.record(chat: id) else {
                return stop(subscribe, .notFound, "The fixture host holds no such chat.")
            }
            streams[subscribe.handle] = stream
            let last = UInt64(events.count)
            if subscribe.hasPosition {
                let position = subscribe.position
                if position.epoch != FixtureWorld.epoch {
                    reply.resumeReset.reason = .newEpoch
                } else if position.at > last {
                    reply.resumeReset.reason = .ahead
                } else if position.at == last {
                    var current = BNHostMessage()
                    current.resumeCurrent.handle = subscribe.handle
                    return [.message(current)]
                } else {
                    var delta = BNHostMessage()
                    delta.resumeDelta.handle = subscribe.handle
                    delta.resumeDelta.epoch = FixtureWorld.epoch
                    delta.resumeDelta.from = position.at
                    delta.resumeDelta.to = last
                    return [.message(delta)] + events.filter { $0.seq > position.at }.map(sessionEvent(subscribe.handle))
                }
            }
            reply.resumeReset.session.seq = 0
            reply.resumeReset.session.chat = record
            reply.resumeReset.session.pendingApprovals = await world.pendingApprovals(chat: id)
            return [.message(reply)] + events.map(sessionEvent(subscribe.handle))
        }
        if stream.hasPrefix("term:") {
            let id = String(stream.dropFirst("term:".count))
            guard let held = await world.terminal(id), let handle = UInt16(exactly: subscribe.handle) else {
                return stop(subscribe, .notFound, "The fixture host holds no such terminal.")
            }
            let bytes: Data
            do {
                bytes = try held.bytes.get()
            } catch {
                return stop(subscribe, .internal, "The fixture host cannot read its sample terminal.")
            }
            streams[subscribe.handle] = stream
            let total = UInt64(bytes.count)
            if subscribe.hasPosition {
                let position = subscribe.position
                if position.epoch != FixtureWorld.epoch {
                    reply.resumeReset.reason = .newEpoch
                } else if position.at > total {
                    reply.resumeReset.reason = .ahead
                } else if position.at == total {
                    var current = BNHostMessage()
                    current.resumeCurrent.handle = subscribe.handle
                    return [.message(current)]
                } else {
                    reply.resumeReset.reason = .tooFarBehind
                }
            }
            reply.resumeReset.terminal.offset = total
            reply.resumeReset.terminal.cols = held.info.cols
            reply.resumeReset.terminal.rows = held.info.rows
            reply.resumeReset.terminal.snapshotBytes = total
            return [.message(reply)] + output(bytes, stream: handle, from: 0, snapshot: true)
        }
        if stream.hasPrefix("git:") {
            let id = String(stream.dropFirst("git:".count))
            guard let git = await world.git(id) else { return stop(subscribe, .notFound, "The fixture host holds no such workspace.") }
            streams[subscribe.handle] = stream
            reply.resumeReset.git.seq = git.seq
            reply.resumeReset.git.state = git.state
            return [.message(reply)]
        }
        if stream.hasPrefix("talk:") {
            // As a host with no voice key (CONTRACTS-11.md 3.2): the fixture never calls ElevenLabs.
            return stop(subscribe, .notFound, FixtureContent.voiceOff)
        }
        if stream.hasPrefix("dictate:") {
            // Card A2803: the fixture calls no speech to text either.
            return stop(subscribe, .failedPrecondition, FixtureContent.dictationOff)
        }
        return stop(subscribe, .notFound, "The fixture host holds no such stream.")
    }

    private func sessionEvent(_ handle: UInt32) -> (BNAgentEvent) -> HostFrame {
        { event in
            var message = BNHostMessage()
            message.sessionEvent.handle = handle
            message.sessionEvent.event = event
            return .message(message)
        }
    }
}
#endif


/// A simulated call for UI automation. Never touches a microphone, audio
/// session, paired Mac or provider, even if the simulator has permission.
#if targetEnvironment(simulator)
@MainActor
final class FixtureTalkControls: VoiceSound {
    static var enabled: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("--fixture") && arguments.contains("--fixture-talk-controls")
    }

    static func link() -> TalkLink {
        let (events, output) = AsyncStream<TalkStreamEvent>.makeStream()
        var reset = BNTalkReset()
        reset.part = 1
        output.yield(.reset(reset))
        for (index, text) in ["I need a list for my train ride.", "What would you like to read?",
                              "Short essays I can save for later.", "Should the list work offline?"].enumerated() {
            var line = BNTalkLine()
            line.seq = UInt32(index + 1)
            line.part = reset.part
            line.who = index.isMultiple(of: 2) ? "owner" : "agent"
            line.text = text
            output.yield(.event(.line(line)))
        }
        return TalkLink(events: events, send: { _ in }, stop: { output.finish() })
    }

    func start(input: VoiceAudioFormat, output: VoiceAudioFormat, chunk: @escaping @Sendable (Data) -> Void,
               ended: @escaping @MainActor (VoiceTalkEnd) -> Void) throws {}
    func play(_ data: Data) {}
    func flush() {}
    func stop() {}
}
#endif
