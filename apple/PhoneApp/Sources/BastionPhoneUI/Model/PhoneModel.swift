import Foundation
import Observation
import os
import BastionKit

#if os(iOS)
import UIKit
#endif

// Card A707. The model of the phone (CONTRACTS-7.md 9.3): one keyed
// `Connection` for each host record, the folding of their streams, the chat
// and the terminal on screen, and the pairing request that waits (4.6). The
// views never see a `Connection`: `PhoneRoot` (card A708) builds the plain
// values of the screens from this model, and wires their actions to it.

/// The name of this phone that a pairing request carries (5.2 step 1). On the
/// phone `SystemDeviceName`; tests give their own.
@MainActor
public protocol DeviceName: AnyObject {
    /// The name to fill the field "Name of this phone" with.
    var name: String { get }
}

/// `UIDevice.current.name` on iOS (often only "iPhone" since iOS 16; the
/// owner types his own). On macOS, the name of the Mac, for `swift run`.
@MainActor
public final class SystemDeviceName: DeviceName {
    public init() {}

    public var name: String {
        #if os(iOS)
        UIDevice.current.name
        #else
        Foundation.Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        #endif
    }
}

/// The log of the model. Never a key, a code, a proof, a link or the text of a chat.
private let modelLog = Logger(subsystem: "com.marclamy.bastion", category: "model")
private let presenceLog = Logger(subsystem: "com.marclamy.bastion", category: "presence")

/// One host record and what its connection told, as the model holds it.
public struct PhoneHost: Equatable, Sendable, Identifiable {
    public var record: HostRecord
    /// The state of its connection.
    public var state: ConnectionState
    /// The row of 5.3 that the connection shows now (`Connection.hostRow`),
    /// or nil. `PhoneRoot` (card A708) draws it with its text.
    public var row: HostRow?
    /// The `host` stream, folded by `HostStore.reduce`.
    public var host: HostState
    /// The `host` stream, folded by `WorkStore.reduce`.
    public var work: WorkState
    var toolServers: [String: PhoneToolServer]?
    var runningServers: PhoneRunningServers?
    var machineTerminalAvailable = false
    // Command generations belong to one Connection. The UI revision spans replacements.
    var commandGeneration = 0
    /// True from a (re)connection until the `resume_reset` of its `host`
    /// stream is applied (section 10, "Catching up…").
    public var catchingUp: Bool
    // Two machines can list identical chat IDs. A manual read belongs only to this record.
    var drawerReads: [String: PhoneWorkspaceRead] = [:]
    var sessionTurns: [String: PhoneLastTurn] = [:]
    // Standalone screens can supply explicit facts without a session.
    fileprivate var watched: [String: WatchedFacts]?

    fileprivate init(paired record: HostRecord) {
        self.init(record: record, state: .disconnected, row: nil, host: HostState(), work: WorkState(), catchingUp: false)
        watched = [:]
    }

    func facts(for chat: BNChat, fallback: [String: PhoneChatFacts]) -> PhoneChatFacts? {
        guard let watched else { return fallback[chat.chatID] }
        guard let saved = watched[chat.chatID] else {
            guard let supplied = fallback[chat.chatID], work.chats.contains(chat) else { return nil }
            return supplied
        }
        guard saved.matches(chat),
              saved.recordID == id, saved.hostID == record.firstHostID,
              let created = saved.workspaceCreated,
              work.workspaces.contains(where: { $0.workspaceID == saved.workspaceID && $0.createdMs == created })
        else { return nil }
        return saved.facts
    }

    fileprivate mutating func reconcileWatches(_ message: BNHostMessage) {
        guard watched?.isEmpty == false else { return }
        switch message.body {
        case .resumeReset(let reset)?:
            guard case .host? = reset.state else { return }
            let chats = Dictionary(grouping: work.chats, by: \.chatID)
            let spaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
            watched = watched?.compactMapValues { value in
                var saved = value
                guard let records = chats[value.chatID], let owners = spaces[value.workspaceID],
                      saved.bind(chats: records, spaces: owners) else { return nil }
                return saved
            }
        case .hostEvent(let event)?:
            switch event.event {
            case .chatRemoved(let removed)?:
                watched?[removed.id] = nil
            case .chatUpserted(let chat)?:
                if watched?[chat.chatID]?.matches(chat) == false { watched?[chat.chatID] = nil }
            case .workspaceRemoved(let removed)?:
                watched = watched?.filter { $0.value.workspaceID != removed.id }
            case .workspaceUpserted(let space)?:
                watched = watched?.filter { $0.value.workspaceID != space.workspaceID || $0.value.workspaceCreated == space.createdMs }
            default: break
            }
        default: break
        }
    }

    public var id: String { record.id }

    public init(record: HostRecord, state: ConnectionState, row: HostRow?, host: HostState, work: WorkState, catchingUp: Bool) {
        self.record = record
        self.state = state
        self.row = row
        self.host = host
        self.work = work
        self.catchingUp = catchingUp
    }
}

/// A session can be ahead of its host row. A later sequence alone never
/// changes the identity of the chat or the workspace it belongs to.
private struct WatchedFacts: Equatable, Sendable {
    let recordID: String
    let hostID: String?
    let chatID: String
    let workspaceID: String
    let created: UInt64
    let nativeSessionID: String
    let parentChatID: String
    let agent: String
    var workspaceCreated: UInt64?
    var facts = PhoneChatFacts(seenSeq: 0, lastTurnFailed: false, approvalTool: "")

    init(_ chat: BNChat, on record: HostRecord) {
        recordID = record.id
        hostID = record.firstHostID
        chatID = chat.chatID
        workspaceID = chat.workspaceID
        created = chat.createdMs
        nativeSessionID = chat.nativeSessionID
        parentChatID = chat.parentChatID
        agent = chat.agent
    }

    func matches(_ chat: BNChat) -> Bool {
        chatID.utf8.elementsEqual(chat.chatID.utf8) && workspaceID.utf8.elementsEqual(chat.workspaceID.utf8)
            && created == chat.createdMs
            && nativeSessionID.utf8.elementsEqual(chat.nativeSessionID.utf8)
            && parentChatID.utf8.elementsEqual(chat.parentChatID.utf8)
            && agent.utf8.elementsEqual(chat.agent.utf8)
    }

    mutating func bind(chats: [BNChat], spaces: [BNWorkspace]) -> Bool {
        // Creating a chat can deliver the session reset before its first
        // host upsert. That upsert must still match this exact session.
        guard chats.count <= 1, chats.allSatisfy(matches),
              spaces.count == 1, let space = spaces.first, space.workspaceID.utf8.elementsEqual(workspaceID.utf8),
              workspaceCreated == nil || workspaceCreated == space.createdMs else { return false }
        workspaceCreated = space.createdMs
        return true
    }
}

/// What the phone learned of one chat from its `session:` stream in this
/// run, for the dots of the workspaces (9.1, 9.2). Kept in memory only.
public struct PhoneChatFacts: Equatable, Sendable {
    /// `last_seq` of the chat when the owner last had it on screen (the
    /// `seenSeq` of `AgentDot.of`). 0: not seen in this run.
    public var seenSeq: UInt64
    /// The newest turn of the chat ended with the status `failed`.
    public var lastTurnFailed: Bool
    /// The `tool_name` of the oldest approval that waits, or empty.
    public var approvalTool: String

    public init(seenSeq: UInt64, lastTurnFailed: Bool, approvalTool: String) {
        self.seenSeq = seenSeq
        self.lastTurnFailed = lastTurnFailed
        self.approvalTool = approvalTool
    }
}

/// The owner's answer to one approval, on its way to the host (card A716).
public struct PhoneApprovalAnswer: Equatable, Sendable {
    /// The `decision` of `answer_approval`.
    public var decision: BNApprovalOption
    /// The `choice_id`, or empty for a request with no `choices`.
    public var choiceID: String

    public init(decision: BNApprovalOption, choiceID: String) {
        self.decision = decision
        self.choiceID = choiceID
    }
}

/// One approval of one chat: a request ID is unique only within its chat.
/// The key of `PhoneModel.answersOnTheirWay` and `failedAnswers`.
public struct PhoneApprovalKey: Hashable, Sendable {
    public var chatID: String
    public var requestID: String

    public init(chatID: String, requestID: String) {
        self.chatID = chatID
        self.requestID = requestID
    }
}

/// One call of a view on a connection that is not `async` (9.3).
enum ConnectionCall: Equatable, Sendable {
    case input(Data, terminalID: String)
    case watchChat(String)
    case unwatchChat(String)
    case watchTerminal(String)
    case unwatchTerminal(String)
    /// The `git:` stream of a workspace, for the Ship sheet.
    case watchGit(String)
    case unwatchGit(String)
    /// "Fit to this phone": one `resize_terminal` (11.3), run as a command.
    case resize(terminalID: String, cols: Int, rows: Int)
}

/// The one ordered queue of the calls on one connection (card A707). The
/// views and the models call `send`, which never waits; one task takes the
/// calls in the order they were sent and makes each before it takes the
/// next (Swift does not order separate tasks, so typed keys or a `watch` and
/// its `unwatch` could cross otherwise). A call that is a command
/// (`.resize`) does not hold the queue: it is handed, in its turn, to the
/// `ResizeLanes` of the connection, which send the resizes of one terminal
/// one after the other, beside the queue. Later calls go on while the host
/// is slow or the connection is down.
@MainActor
final class ConnectionQueue {
    /// Makes the calls on the connection, by the rules above. A test can
    /// give its own, to see the order.
    private let perform: @Sendable (ConnectionCall) async -> Void

    /// Starts the task that takes the calls; it ends with `finish`. With no
    /// `perform`, the calls are made on `connection`.
    init(connection: Connection, perform: (@Sendable (ConnectionCall) async -> Void)? = nil) {
        let lanes = ResizeLanes(connection: connection)
        self.perform = perform ?? { call in await ConnectionQueue.make(call, on: connection, lanes: lanes) }
        let (calls, input) = AsyncStream.makeStream(of: ConnectionCall.self)
        self.input = input
        let perform = self.perform
        // One task takes the calls, each after the one before is made.
        Task {
            for await call in calls { await perform(call) }
        }
    }

    private let input: AsyncStream<ConnectionCall>.Continuation
    private var finished = false

    /// Adds `call` at the end of the queue. After `finish`, nothing.
    func send(_ call: ConnectionCall) {
        guard !finished else { return }
        input.yield(call)
    }

    /// Ends the queue: calls that wait still run, nothing more is taken.
    func finish() {
        finished = true
        input.finish()
    }

    /// True after `finish`.
    var isFinished: Bool {
        finished
    }

    /// One call on `connection`. A `.resize` only goes to its lane and
    /// returns: the lane sends it, and waits for its answer, beside.
    nonisolated private static func make(_ call: ConnectionCall, on connection: Connection, lanes: ResizeLanes) async {
        switch call {
        case .input(let bytes, let terminalID): await connection.sendInput(bytes, to: terminalID)
        case .watchChat(let chatID): await connection.watchChat(chatID)
        case .unwatchChat(let chatID): await connection.unwatchChat(chatID)
        case .watchTerminal(let terminalID): await connection.watchTerminal(terminalID)
        case .unwatchTerminal(let terminalID): await connection.unwatchTerminal(terminalID)
        case .watchGit(let workspaceID): await connection.watchGit(workspaceID)
        case .unwatchGit(let workspaceID): await connection.unwatchGit(workspaceID)
        case .resize(let terminalID, let cols, let rows):
            var resize = BNResizeTerminal()
            resize.terminalID = terminalID
            resize.cols = UInt32(clamping: cols)
            resize.rows = UInt32(clamping: rows)
            await lanes.submit(resize)
        }
    }
}

/// The resizes of the terminals of one connection (card A707, "Fit to this
/// phone"): one lane for each terminal. A lane sends one `resize_terminal`
/// and waits for its answer before it sends the next, so the host gets the
/// sizes of one terminal in the order of the taps, whatever order Swift runs
/// tasks in. A size that waits is replaced by a newer one: only the last
/// tap counts. A lane with nothing to send is dropped, so nothing grows.
actor ResizeLanes {
    /// Sends one resize and waits for its end; it logs its own error.
    private let send: @Sendable (BNResizeTerminal) async -> Void
    /// The terminals whose lane sends now.
    private var sending: Set<String> = []
    /// The newest size of each lane that waits for the one before it.
    private var waiting: [String: BNResizeTerminal] = [:]

    /// A test gives its own `send`.
    init(send: @escaping @Sendable (BNResizeTerminal) async -> Void) {
        self.send = send
    }

    /// Sends with `Connection.run`; an error of the command is logged with its cause.
    init(connection: Connection) {
        self.init { resize in
            do {
                let result = try await connection.run(.resizeTerminal(resize))
                if case .error(let error)? = result.result {
                    modelLog.error("resize_terminal failed: \(error.message, privacy: .public)")
                }
            } catch {
                modelLog.error("resize_terminal failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Puts `resize` in the lane of its terminal and returns at once.
    func submit(_ resize: BNResizeTerminal) {
        let terminalID = resize.terminalID
        guard !sending.contains(terminalID) else {
            waiting[terminalID] = resize
            return
        }
        sending.insert(terminalID)
        Task { await self.drain(terminalID, first: resize) }
    }

    /// Sends `first`, then the size that waits, until none does.
    private func drain(_ terminalID: String, first: BNResizeTerminal) async {
        var next: BNResizeTerminal? = first
        while let resize = next {
            await send(resize)
            next = waiting.removeValue(forKey: terminalID)
        }
        sending.remove(terminalID)
    }
}

/// The whole state of the phone. `@MainActor @Observable`: the views redraw
/// when a value that they read changes.
@MainActor
@Observable
public final class PhoneModel {
    /// Only the live app supplies persistent preferences; fixtures stay in memory.
    var modelPreferences: UserDefaults?
    var defaultNewChatModel: NewChatModel?
    private var savedDefaultEffort: [String: String] = [:]
    var defaultNewChatEffort: String {
        guard !savedDefaultEffort.isEmpty, let choice = defaultNewChatModel, let source = newChatEfforts?.source,
              let list = supportedEfforts(for: choice, from: source),
              let saved = savedDefaultEffort[list.scope(for: choice, on: source.machine)],
              list.options.contains(where: { $0.id.utf8.elementsEqual(saved.utf8) })
        else { return "" }
        return saved
    }
    /// Only the last picker can establish support. Its answers never go into preferences.
    var newChatEfforts: (source: PhoneChoices.Source, lists: [PhoneChoices.EffortList])?
    /// A chat list can replace an entry list in the shared cache of names.
    @ObservationIgnored var chatModelLists: Set<String> = []
    /// The last model list of each agent on each host, by record: a chat
    /// names its model ("Opus 5.5" for `opus`) without a request.
    var modelLists = ModelLists()
    /// The entries whose own list came on the connection of now, as
    /// "<record>/<agent>": asked once each, until the record connects again.
    @ObservationIgnored var modelListsAsked: Set<String> = []
    /// The entries' own lists on their way, by the same key: a second ask waits for the first.
    @ObservationIgnored var modelListsAsking: [String: Task<BNModelList, any Error>] = [:]
    /// How many times each record became ready: an answer asked on an
    /// earlier connection leaves the state of this one alone.
    @ObservationIgnored var modelListsConnection: [String: Int] = [:]

    func saveDefaultModel(_ choice: NewChatModel) {
        if !choice.sameModel(as: defaultNewChatModel) {
            savedDefaultEffort = [:]
            modelPreferences?.removeObject(forKey: "chat.defaultEffort")
        }
        defaultNewChatModel = choice
        modelPreferences?.set(choice.id, forKey: "chat.defaultModel")
        modelPreferences?.set(choice.name, forKey: "chat.defaultModelName")
        modelPreferences?.set(choice.agentName, forKey: "chat.defaultAgentName")
    }

    func saveDefaultEffort(_ effort: String, for choice: NewChatModel, from source: PhoneChoices.Source) {
        guard choice.sameModel(as: defaultNewChatModel), newChatEfforts?.source == source else { return }
        if effort.isEmpty {
            savedDefaultEffort = [:]
            modelPreferences?.removeObject(forKey: "chat.defaultEffort")
        } else if let list = supportedEfforts(for: choice, from: source),
                  list.options.contains(where: { $0.id.utf8.elementsEqual(effort.utf8) }) {
            savedDefaultEffort = [list.scope(for: choice, on: source.machine): effort]
            modelPreferences?.set(savedDefaultEffort, forKey: "chat.defaultEffort")
        }
    }

    func loadModelPreferences(_ preferences: UserDefaults) {
        modelPreferences = preferences
        savedDefaultEffort = [:]
        guard let value = preferences.string(forKey: "chat.defaultModel") else { return }
        let selection = NewChatModel.selection(value)
        defaultNewChatModel = NewChatModel(
            agent: selection.agent, model: selection.model,
            name: preferences.string(forKey: "chat.defaultModelName") ?? selection.model,
            agentName: preferences.string(forKey: "chat.defaultAgentName") ?? selection.agent)
        savedDefaultEffort = preferences.dictionary(forKey: "chat.defaultEffort") as? [String: String] ?? [:]
    }

    /// One for each record of `records`, in the order of the file, after
    /// `start()`. Empty before.
    public private(set) var hosts: [PhoneHost] = []

    /// The Ship sheet: the last state of each watched `git:` stream
    /// (`PhoneShipModel.swift`), and how many screens watch each.
    var gits: [PhoneGitKey: PhoneGit] = [:]
    @ObservationIgnored var gitWatchers: [PhoneGitKey: Int] = [:]

    /// The state of the pairing request that runs, or nil when none does
    /// (4.6). Card A709 shows its screen; on `.paired(record)` the pairing
    /// screen calls `add(record)` (4.7 step 4, cards A709 and A707).
    public private(set) var pairingState: PairingState?

    /// `<name>` of 2.5 for the pairing screens: `PairingSession.name` (the
    /// name of the link or the typed address before a proof; after it the
    /// `host_name` of `pair_pending`, cleaned by the name rule).
    public private(set) var pairingName = ""

    /// The request that runs, set at once when it is made or taken up (before
    /// any record connects), for the address, the port, `ends_at` and the
    /// phone name of the pairing screens. Its pair key is a secret: no view
    /// shows it and nothing logs it.
    public private(set) var pairingRequest: PairingRequest?

    /// The chat on screen and the record that it is on, from `watchChat`
    /// until `unwatchChat`.
    public private(set) var chat: ChatModel?
    public private(set) var chatRecordID: String?

    /// True while the chat on screen catches up (section 10). Send and the
    /// buttons of an approval are off while it is true
    /// (`ChatValues.catchingUp`, card A708). False with no chat on screen.
    ///
    /// After each `ChatEvent.catchingUp(chatID:true)` of `Connection` (card
    /// A724: at `watchChat`, at a lost connection, at a resubscribe, before a
    /// failed stream), the chat is behind until all three hold:
    ///
    /// 1. the connection said `catchingUp(false)` (its resume answer, a
    ///    reset or `resume_current`, is applied);
    /// 2. the `host` stream of that record gave its answer for this
    ///    connection: its reset is folded (`PhoneHost.catchingUp` false);
    /// 3. the `seq` that the chat applied reached `Chat.last_seq` of the
    ///    chat in the `host` stream, read once, at the first moment 1 and 2
    ///    hold (after `resume_current` the stored events may still follow).
    ///    A chat that the `host` stream does not list has no such number.
    ///
    /// From then on it is current until the next `true`, or until the `host`
    /// stream of the record catches up again (a lost connection, seen first
    /// on the events of the connection): a chat that streams does not
    /// flicker with each `chat_upserted`.
    public private(set) var chatCatchingUp = false

    /// What the `session:` streams of the chats watched in this run told, by
    /// chat ID (9.1, 9.2): updated at a reset and at the events that can
    /// change it (the end of a turn, an approval asked or resolved, the end
    /// of the session); `seenSeq` is the `last_seq` of the chat while it is
    /// on screen. Kept after `unwatchChat`, for the run, until the `host`
    /// stream of its record, current, no longer lists the chat.
    /// The chat-ID-only view cannot describe two owners of the same ID,
    /// even if only one has been watched.
    /// Live projections read the owning record directly.
    public var chatFacts: [String: PhoneChatFacts] {
        var result: [String: PhoneChatFacts] = [:]
        var seen: Set<String> = []
        for host in hosts {
            guard let watched = host.watched else { continue }
            for (id, saved) in watched {
                result[id] = seen.insert(id).inserted ? saved.facts : nil
            }
        }
        if hosts.count > 1, !result.isEmpty {
            for host in hosts {
                for chat in host.work.chats where host.watched?[chat.chatID] == nil {
                    result[chat.chatID] = nil
                }
            }
        }
        return result
    }
    // A verified failed start can still be offered after leaving that chat for Agents.
    private(set) var previousStarts: [PhoneChatRef: PhoneAgentRetry] = [:]
    /// Failures observed on a session stream for hosts without recorded outcomes.
    private(set) var dashboardFailures: [PhoneChatRef: PhoneWorkspaceRead] = [:]

    /// The answers of approvals that are on their way (card A716,
    /// CONTRACTS-7.md 9.1 and 10), by chat and request. `answer` sets one at
    /// the tap. It ends, and is removed, at the first of:
    ///
    /// - the request is gone: after an event or a reset of its chat, the
    ///   request is not in `ChatState.approvals` of that chat any more
    ///   (`approval_resolved`, `session_exited`, a reset whose
    ///   `pending_approvals` do not hold it);
    /// - the command fails (`Connection.run` throws, or its result is an
    ///   `error`): the key goes to `failedAnswers`, and the buttons are on
    ///   again;
    /// - a reset of its chat whose `pending_approvals` still hold the request
    ///   is applied after the model got the host's result of the command
    ///   (`done`): the host has the request as not answered, so the owner may
    ///   answer again.
    ///
    /// A connection that drops does not end it: `Connection.run` keeps the
    /// command and sends it again after the reconnect, and the buttons stay
    /// off until one of the three happens. `watchChat`, `unwatchChat` and a
    /// new view keep it: the views only read it (through `PhoneApproval`),
    /// and hold no state of their own about sending. In memory only.
    public private(set) var answersOnTheirWay: [PhoneApprovalKey: PhoneApprovalAnswer] = [:]

    /// The approvals whose last answer failed (card A716): a key is added
    /// when the command of `answer` fails, and removed at the next `answer`
    /// of that approval and when the request is gone (as for
    /// `answersOnTheirWay`). The card then shows "Your answer did not reach
    /// your Mac. Try again." under its buttons, which are on.
    public private(set) var failedAnswers: Set<PhoneApprovalKey> = []

    /// The terminal on screen, from `watchTerminal` until `unwatchTerminal`.
    private(set) var terminal: PhoneTerminalModel?
    // The Machines sheet owns this visit. It never follows a replacement record.
    @ObservationIgnored weak var machineTerminal: PhoneMachineTerminal?

    /// Card A725. The hosts that sent something this build does not know
    /// (CONTRACTS-7.md 2.6): each shows the banner "Bastion on <host> is newer
    /// than this app." until the owner closes it (`closeNewerBanner`).
    public private(set) var newerHosts: NewerHosts

    /// The presence that `setActive` set last (7.4, card A721). When a
    /// connection becomes `ready` while it is active, the event reader of
    /// this card calls `sendPresence(on:)` for that connection: a presence
    /// ends with its socket, so each new socket is told again.
    @ObservationIgnored var presence = PhonePresence(active: false, chatID: nil)
    /// Host clock minus phone clock in seconds from each host's `.welcome`, for Chief hold rings and failed expiry.
    private var clockOffsets: [String: (clock: HostClock, host: String, connection: ObjectIdentifier, generation: Int?)] = [:]

    /// The strip reads time on every frame. Send just the selected Mac's
    /// offset to its timer, and observe a new offset on reconnect.
    struct HostClock: Hashable, Sendable {
        let recordID: String
        let offset: TimeInterval

        func now(at date: Date = Date()) -> Date { date.addingTimeInterval(offset) }

        static func verified(_ record: String, hostTimeMs: UInt64, now: Date) -> Self? {
            Connection.verifiedHostClockOffset(hostTimeMs: hostTimeMs, now: now).map { Self(recordID: record, offset: $0) }
        }
    }

    func hostClock(of recordID: String) -> HostClock {
        clockOffsets[recordID]?.clock ?? HostClock(recordID: recordID, offset: 0)
    }

    /// Host clock minus local clock in seconds; ignores missing timestamps or skew > 1 day so ring math never traps.
    nonisolated static func hostClockOffset(hostTimeMs: UInt64, now: Date) -> TimeInterval {
        Connection.verifiedHostClockOffset(hostTimeMs: hostTimeMs, now: now) ?? 0
    }

    /// `date` shifted onto `recordID`'s clock using the offset from its last welcome.
    func hostNow(of recordID: String, at date: Date = Date()) -> Date {
        hostClock(of: recordID).now(at: date)
    }

    /// Only a live, verified welcome may time a turn. A newer event in the open
    /// chat can contradict its published row before the host stream catches up.
    struct TurnClock {
        let host: HostClock
        let watched: String?
        var current: (record: BNChat, sequence: UInt64)?

        func allows(_ chat: BNChat) -> Bool {
            guard !chat.hasRetry else { return false }
            guard watched == chat.chatID else { return true }
            guard let current, current.sequence >= chat.lastSeq,
                  current.record.chatID.utf8.elementsEqual(chat.chatID.utf8),
                  current.record.workspaceID.utf8.elementsEqual(chat.workspaceID.utf8),
                  current.record.agent.utf8.elementsEqual(chat.agent.utf8),
                  current.record.nativeSessionID.utf8.elementsEqual(chat.nativeSessionID.utf8),
                  current.record.parentChatID.utf8.elementsEqual(chat.parentChatID.utf8) else { return false }
            var seen = current.record
            seen.activeMs = chat.activeMs
            seen.lastSeq = chat.lastSeq
            return seen == chat
        }

        func start(_ chat: BNChat, at date: Date = Date()) -> Date? {
            guard allows(chat), let instant = chat.runningTurnStart(hostNow: host.now(at: date)) else { return nil }
            return instant.addingTimeInterval(-host.offset)
        }
    }

    func turnClock(on source: PhoneToolActivity.Identity) -> TurnClock? {
        let id = source.recordID
        guard presence.active, let sample = clockOffsets[id], sample.host.utf8.elementsEqual(source.hostID.utf8),
              sample.generation == source.generation, sample.connection == source.connection,
              modelListsConnection[id] == source.generation, let connection = connection(ofRecord: id),
              let live = PhoneMachineLink(id, hosts: hosts, connection: connection, generation: source.generation),
              let epoch = source.epoch, live.id.epoch == epoch, live.id.source.connection == source.connection,
              live.id.source.hostID.utf8.elementsEqual(source.hostID.utf8) else { return nil }
        let watch = chatRecordID == id ? chat : nil
        var clock = TurnClock(host: sample.clock, watched: watch?.chatID)
        if let watch, !chatCatchingUp, watch.holdsCurrentTranscript(on: connection),
           watch.state.sessionState == .running, watch.state.approvals.isEmpty,
           watch.state.startSteps == nil, watch.state.retry == nil {
            clock.current = (watch.state.chat, watch.state.lastSeq)
        }
        return clock
    }

    @ObservationIgnored let records: HostRecordFile
    @ObservationIgnored let pairingFile: PairingFile
    @ObservationIgnored let keys: any DeviceKeys
    /// The life of the app, for `AppLife` (card A721).
    @ObservationIgnored let life: any PhoneLife
    @ObservationIgnored let names: any DeviceName
    @ObservationIgnored let colorFor: @Sendable ([HostRecord]) -> String
    @ObservationIgnored let build: String
    @ObservationIgnored let makeDialer: @Sendable (URL) -> any TransportDialer
    @ObservationIgnored let hasTailnet: @Sendable () -> Bool
    @ObservationIgnored let timing: ConnectionTiming
    @ObservationIgnored let pairingTiming: PairingTiming
    @ObservationIgnored let makeTerminalSurface: @MainActor () -> any PhoneTerminalSink

    // What the model keeps for its own work (card A707).
    @ObservationIgnored private var started = false
    // A user who removed every Mac must not regain access on a path change.
    @ObservationIgnored var firstLaunchFolder: PhoneFolder?
    var homeRetry = 0
    /// The connection of each record that has one, by record ID.
    @ObservationIgnored private var links: [String: PhoneLink] = [:]
    /// Part 26 (CONTRACTS-26.md): Phone Bridge manager attached to this model.
    @ObservationIgnored public private(set) var phoneBridge: PhoneBridgeManager?
    @ObservationIgnored private var pairingSession: PairingSession?
    /// The record of a "Pair again" whose request lives: its connection is
    /// stopped, and nothing starts it, until the request ends (4.6).
    @ObservationIgnored private var heldRecordID: String?
    /// The queue that the chat on screen was watched through.
    @ObservationIgnored private var chatQueue: ConnectionQueue?
    /// The `true` of `ChatEvent.catchingUp` that starts the watch on screen
    /// came: events before it belong to an older watch and are dropped.
    @ObservationIgnored private var chatWatchBegun = false
    /// A newly created chat can be watched before its first host row arrives.
    @ObservationIgnored private var chatAwaitingListing = false
    /// What the connection said last of the chat on screen.
    @ObservationIgnored private var chatBehindOnConnection = true
    /// Rule 3 of `chatCatchingUp`: the `Chat.last_seq` read when rules 1
    /// and 2 first held, or nil while they do not.
    @ObservationIgnored private var chatTarget: UInt64?
    /// The number of the `watchChat` of the chat on screen.
    @ObservationIgnored private var chatWatchNumber = 0
    /// The one new watch of this `watchChat` after a failed stream was made.
    @ObservationIgnored private var chatWatchedAgain = false
    /// The record of each chat that the model keeps answers of:
    /// only the `host` stream of that record says that the chat is gone.
    @ObservationIgnored private var chatRecords: [String: String] = [:]
    @ObservationIgnored private(set) var terminalRecordID: String?
    @ObservationIgnored private var terminalQueue: ConnectionQueue?
    /// The number of the `answer` call that each answer on its way is.
    @ObservationIgnored private var answerNumbers: [PhoneApprovalKey: Int] = [:]
    @ObservationIgnored private var answersMade = 0
    /// The answers on their way whose command got `done` from the host.
    @ObservationIgnored private var answersDone: Set<PhoneApprovalKey> = []

    // Card A710 (CONTRACTS-7.md 7.1, 7.2): the notifications need each change
    // of the `host` streams as it is folded (an observer of `hosts` would see
    // two changes made in a row as one, and lose the passage through
    // "working"), and the events of `session:` streams of chats that are not
    // on screen, which this model reads and would drop.

    /// Called after each message of a `host` stream is folded, after each new
    /// state of a connection, and after `stop()`. Card A710's notifier.
    @ObservationIgnored var notifyChanged: (@MainActor () -> Void)?
    /// A snapshot can replace the baseline without changing the epoch.
    @ObservationIgnored var notifyReviewReset: (@MainActor (_ recordID: String, _ progress: [BNWorkspaceProgress]?) -> Void)?
    /// Called with every event of a `session:` stream of a current
    /// connection, of the chat on screen or not, before the model reads it.
    @ObservationIgnored var notifyChatEvent: (@MainActor (_ recordID: String, _ event: ChatEvent) -> Void)?
    /// Card A719 (7.3): called with the record each time its connection
    /// becomes `ready`, as `sendPresence` is, so push tells each new connection
    /// by its own event and not by a state that a pass may miss.
    @ObservationIgnored var connectionReady: (@MainActor (_ recordID: String) -> Void)?
    /// Card A1001 (CONTRACTS-10.md 5.2): called with the record each time
    /// its connection becomes `ready`, after `connectionReady`. The ideas of
    /// the pending file go out at each connection.
    @ObservationIgnored var ideasReady: (@MainActor (_ recordID: String) -> Void)?
    /// Card A1501 (CONTRACTS-15.md 4.7): called with every record each time
    /// the records are read or one is added, so the share extension dials
    /// the same host (`SharedHosts`).
    @ObservationIgnored var recordsChanged: (@MainActor (_ records: [HostRecord]) -> Void)?
    /// The chats that the notifications subscribed (`watchForNotification`),
    /// by record: the chat on screen does not unwatch them, and a watch of
    /// the screen subscribes them again so that it gets its own reset.
    @ObservationIgnored private var notifyWatched: Set<PhoneNotifyWatch> = []

    /// Keeps what it is given and does nothing more: `start()` reads the
    /// files and connects.
    ///
    /// - `records` and `pairing`: the files of 9.2 (`PhoneFolder`).
    /// - `keys`: `KeychainDeviceKeys(service: PhoneFolder.keychainService)` on
    ///   the phone; `MemoryDeviceKeys` for the fixture and the tests.
    /// - `colorFor`: the color of a new record (4.7), handed to each
    ///   `PairingSession`. `PhoneRoot` passes `PhoneTheme.nextFreeColor`.
    /// - `build`: the build of this app, sent in `hello` (information, 2.1).
    /// - `makeDialer`: the dialer of an endpoint, for each record and each
    ///   pairing. The app keeps `WebSocketDialer`; `--fixture` gives the
    ///   `FixtureDialer` of card A715; tests a scripted dialer.
    /// - `hasTailnet`: the check of 5.2 step 0, for each keyed connection and
    ///   each pairing.
    /// - `makeTerminalSurface`: the terminal object of each watched terminal
    ///   (the SwiftTerm surface of card A717; tests give a recorder).
    /// - `defaults`: where the closed banners of newer hosts are kept (A725).
    init(
        records: HostRecordFile, pairing: PairingFile, keys: any DeviceKeys, life: any PhoneLife, names: any DeviceName,
        colorFor: @escaping @Sendable ([HostRecord]) -> String, build: String,
        makeDialer: @escaping @Sendable (URL) -> any TransportDialer = { WebSocketDialer(url: $0) },
        hasTailnet: @escaping @Sendable () -> Bool = TailnetCheck.hasTailnetAddress, timing: ConnectionTiming = .standard,
        pairingTiming: PairingTiming = .standard,
        makeTerminalSurface: @escaping @MainActor () -> any PhoneTerminalSink = PhoneTerminalModel.makeSurface,
        defaults: UserDefaults = .standard
    ) {
        self.records = records
        self.pairingFile = pairing
        self.keys = keys
        self.life = life
        self.names = names
        self.colorFor = colorFor
        self.build = build
        self.newerHosts = NewerHosts(build: build, defaults: defaults)
        self.makeDialer = makeDialer
        self.hasTailnet = hasTailnet
        self.timing = timing
        self.pairingTiming = pairingTiming
        self.makeTerminalSurface = makeTerminalSurface
    }

    /// The name that the field "Name of this phone" starts with (5.2 step 1).
    public var phoneName: String { names.name }
}

// MARK: Records and connections

extension PhoneModel {
    /// The first start of the app (section 10, 4.6 "a start of the app"),
    /// once; a second call does nothing. In this order, within this call:
    ///
    /// 1. Reads `records` (a file that cannot be read is logged with its
    ///    cause and counts as no record) and lists each in `hosts`.
    /// 2. `takeUpPairing()`: `pairingRequest` is set before step 3.
    /// 3. For each record: a keyed `Connection(dialer: makeDialer(url),
    ///    keyed:)` with the `KeyedCredentials` of the record (its device ID,
    ///    account = the record ID, `firstHostID`, `hostKey` from hex,
    ///    `hasTailnet`, `timing`) and its `ConnectionQueue`, and `start()`,
    ///    except the record of a "Pair again" whose `pairing.json` waits (it
    ///    is listed and not connected, 4.6). A record with no `hostKey` or no
    ///    `firstHostID` gets no connection: its state is `keyMissing` and its
    ///    row `keyMissing` (row 23).
    ///
    /// The events of each connection go to `hosts` (state, `Connection.hostRow`,
    /// `HostStore.reduce`, `WorkStore.reduce`, `catchingUp` true from each
    /// connect until the reset of its `host` stream), its chat events to
    /// `chat`, `chatCatchingUp` and `chatFacts`, its terminal events and the
    /// size of the terminal in each `host` message to `terminal`. When a
    /// connection becomes `ready`, `sendPresence(on:)`.
    public func start() {
        guard !started else { return }
        started = true
        let list: [HostRecord]
        do {
            list = try records.load()
        } catch {
            modelLog.error("the host records cannot be read: \(String(describing: error), privacy: .private)")
            started = false
            return
        }
        hosts = list.map(PhoneHost.init(paired:))
        recordsChanged?(list)
        takeUpPairing()
        for record in list {
            // A connection that an action of a notification made before the
            // start is replaced (card A710).
            drop(record.id)
            // The record of a "Pair again" whose request waits is not connected (4.6).
            connect(record, start: heldRecordID != record.id)
        }
    }

    /// Card A710 (7.6): iOS started the app for an action of a notification,
    /// with no scene, so `start()` has not run. Reads `records` into `hosts`,
    /// each `disconnected`, with no connection and nothing dialed. Nothing
    /// once the model started or lists hosts. A file that cannot be read is
    /// logged with its cause.
    public func loadRecords() {
        guard !started, hosts.isEmpty else { return }
        do {
            hosts = try records.load().map(PhoneHost.init(paired:))
        } catch {
            modelLog.error("the host records cannot be read: \(String(describing: error), privacy: .public)")
        }
    }

    /// Card A710 (7.6): an action of a notification needs the connection of
    /// `recordID`, which is `disconnected`. After `start()`: `start(recordID:)`.
    /// Before it (the app was started for the action): this record alone gets
    /// its connection, started; `start()` later makes every one again. True
    /// when a connection was started.
    func connectForAction(_ recordID: String) -> Bool {
        guard heldRecordID != recordID, let host = hosts.first(where: { $0.id == recordID }), host.state == .disconnected else { return false }
        if started {
            guard links[recordID] != nil else { return false }
            start(recordID: recordID)
            return true
        }
        drop(recordID)
        connect(host.record, start: true)
        return links[recordID] != nil
    }

    /// Makes the connection and the queue of `record`, and its two readers;
    /// starts it when `start`. A record with no host key or no first host ID
    /// gets none: `keyMissing`, row 23. Its host is in `hosts` already.
    private func connect(_ record: HostRecord, start: Bool) {
        guard let index = hosts.firstIndex(where: { $0.id == record.id }) else { return }
        hosts[index].runningServers = nil
        guard let hostID = record.firstHostID, let hex = record.hostKey, let hostKey = KeyProofs.bytes(hex: hex),
            case .webSocket(let url) = record.endpoint
        else {
            hosts[index].state = .keyMissing
            hosts[index].row = .keyMissing
            hosts[index].catchingUp = false
            return
        }
        let credentials = KeyedCredentials(
            deviceID: record.deviceID, build: build, hostRecordID: record.id, account: record.id, hostID: hostID, hostKey: hostKey,
            keys: keys, hasTailnet: hasTailnet)
        let connection = Connection(dialer: makeDialer(url), keyed: credentials, timing: timing)
        let link = PhoneLink(connection: connection, queue: ConnectionQueue(connection: connection))
        let recordID = record.id
        let hostShortName = record.shortName
        link.readers = [
            Task { [weak self] in
                for await event in connection.events {
                    if case .state(let state) = event {
                        let row = await connection.hostRow
                        self?.received(state: state, row: row, recordID: recordID, connection: connection)
                    } else {
                        self?.received(event, recordID: recordID, connection: connection)
                    }
                }
            },
            Task { [weak self] in
                for await event in connection.chatEvents {
                    self?.received(event, recordID: recordID, connection: connection)
                }
            },
            Task { [weak self] in
                for await event in connection.phoneEvents {
                    self?.phoneBridge?.receive(event, recordID: recordID, hostName: hostShortName, connection: connection)
                }
            },
            Task { [weak self] in
                for await event in connection.gitEvents {
                    guard let self, self.current(connection, recordID) else { return }
                    self.received(event, recordID: recordID)
                }
            },
        ]
        links[recordID] = link
        hosts[index].commandGeneration = 0
        // A Ship sheet open over a connection that was replaced follows its workspace on the new one.
        for workspaceID in watchedGits(of: recordID) { link.queue.send(.watchGit(workspaceID)) }
        phoneBridge?.apply(to: connection)
        hosts[index].catchingUp = start
        if start { link.then { await connection.start() } }
    }

    /// Part 26 (CONTRACTS-26.md): Attaches a `PhoneBridgeManager` so all active
    /// and future Mac connections mirror its enabled state and capabilities.
    public func attachPhoneBridge(_ bridge: PhoneBridgeManager) {
        phoneBridge = bridge
        bridge.onConfigChanged = { [weak self] config, name in
            guard let self else { return }
            for link in self.links.values {
                let conn = link.connection
                Task { await conn.setPhoneBridge(enabled: config.enabled, name: name, capabilities: config.capabilities) }
            }
        }
        for link in links.values {
            bridge.apply(to: link.connection)
        }
    }

    /// Ends the link of a record: its queue is finished at once, its readers
    /// end, and its connection stops.
    private func drop(_ recordID: String) {
        invalidateWatchedGit(of: recordID)
        if machineTerminal?.mac.recordID == recordID { machineTerminal?.end() }
        dashboardFailures = dashboardFailures.filter { $0.key.recordID != recordID }
        guard let link = links.removeValue(forKey: recordID) else { return }
        link.queue.finish()
        for reader in link.readers { reader.cancel() }
        let connection = link.connection
        link.then { await connection.stop() }
    }

    /// The app goes to the background, after the keep (section 10): `stop()`
    /// of every connection, and `stop()` of the pairing session, which closes
    /// its socket and keeps `pairing.json` (a new session takes it up at
    /// `takeUpPairing`). `hosts` keep their last values, with the state
    /// `disconnected`, except a host that is `rejected` or `keyMissing`: it
    /// keeps that state and its row, so that `AppLife` does not start it
    /// again (10).
    public func stop() async {
        machineTerminal?.end()
        if let session = pairingSession {
            pairingSession = nil
            await session.stop()
        }
        var stops: [Task<Void, Never>] = []
        for link in links.values {
            let connection = link.connection
            stops.append(link.then { await connection.stop() })
        }
        for stop in stops { await stop.value }
        for index in hosts.indices {
            invalidateWatchedGit(of: hosts[index].id)
            hosts[index].runningServers = nil
            switch hosts[index].state {
            case .rejected, .keyMissing: break
            default: hosts[index].state = .disconnected
            }
        }
        notifyChanged?()
    }

    /// "Try again" of a row of a paired host (5.3: "dials at once") and
    /// `AppLife` for a host that was stopped: `stop()` then `start()` of the
    /// connection of that record (a bare `start()` does nothing while its
    /// loop waits), so it dials at once. A record with no connection
    /// (`keyMissing`), and the record of a "Pair again" whose request lives
    /// (4.6), stay as they are.
    public func start(recordID: String) {
        guard heldRecordID != recordID, let link = links[recordID] else { return }
        let connection = link.connection
        link.then {
            await connection.stop()
            await connection.start()
        }
    }

    /// `probe()` of the connection of one record (CONTRACTS.md 4.3); nothing
    /// for a record that is held for its "Pair again".
    public func probe(recordID: String) {
        guard heldRecordID != recordID, let connection = links[recordID]?.connection else { return }
        Task { await connection.probe() }
    }

    /// The request of a "Pair again" of `recordID` lives: the connection of
    /// that record stops, and stays stopped until `releaseHeld` (4.6). A
    /// record held before for another request is let go first.
    private func hold(_ recordID: String) {
        guard heldRecordID != recordID else { return }
        releaseHeld()
        heldRecordID = recordID
        if let index = hosts.firstIndex(where: { $0.id == recordID }) {
            hosts[index].catchingUp = false
            hosts[index].runningServers = nil
        }
        guard let link = links[recordID] else { return }
        let connection = link.connection
        link.then { await connection.stop() }
    }

    /// The request of the held record ended without a pairing: its
    /// connection starts again, at once.
    private func releaseHeld() {
        guard let recordID = heldRecordID else { return }
        heldRecordID = nil
        guard let link = links[recordID] else { return }
        if let index = hosts.firstIndex(where: { $0.id == recordID }) { hosts[index].catchingUp = true }
        let connection = link.connection
        link.then {
            await connection.stop()
            await connection.start()
        }
    }

    /// Holds the record of `request` when it is a "Pair again", and lets any
    /// other go.
    private func holdRecord(of request: PairingRequest?) {
        if let request, request.pairAgain { hold(request.recordID) } else { releaseHeld() }
    }

    /// A `pairing.json` that waits is given to a new `PairingSession`
    /// (`makeDialer`, `pairingFile`, `records`, `keys`, `build`, `colorFor`,
    /// `pairingTiming`, `hasTailnet`), which is started; `pairingRequest` is
    /// set at once, its states go to `pairingState` and its name to
    /// `pairingName`. Nothing when no file waits, or when a session already
    /// runs. A file that does not parse is logged (`PairingFile.load` moved
    /// it aside).
    public func takeUpPairing() {
        guard pairingSession == nil else { return }
        let request: PairingRequest?
        do {
            request = try pairingFile.load()
        } catch {
            modelLog.error("pairing.json cannot be read: \(String(describing: error), privacy: .public)")
            return
        }
        guard let request else { return }
        run(request)
    }

    /// A session for `request`, started; its states and name go to the model.
    /// The record of a "Pair again" is held while the request lives, and let
    /// go when it ends without a pairing (a row that forgets, `canceled`).
    private func run(_ request: PairingRequest) {
        pairingRequest = request
        holdRecord(of: request)
        let session = PairingSession(
            request: request, makeDialer: makeDialer, file: pairingFile, records: records, keys: keys, build: build, colorFor: colorFor,
            timing: pairingTiming, hasTailnet: hasTailnet)
        pairingSession = session
        Task { [weak self] in
            for await state in session.states {
                let (name, request) = (await session.name, await session.request)
                guard let self, self.pairingSession === session else { return }
                self.pairingState = state
                self.pairingName = name
                self.pairingRequest = request
                if Self.forgotten(state) { self.releaseHeld() }
            }
        }
        Task { await session.start() }
    }

    /// The request ended without a pairing, and `pairing.json` is gone.
    private static func forgotten(_ state: PairingState) -> Bool {
        switch state {
        case .canceled: return true
        case .row(let row): return !row.keeps
        default: return false
        }
    }

    /// True when the pairing screens may close: no request, or one that ended.
    private var pairingEnded: Bool {
        switch pairingState {
        case nil, .paired?, .canceled?: return true
        case .row(let row)?: return !row.keeps
        default: return false
        }
    }

    /// Adds `record`, or replaces the record of the same ID with its
    /// connection (the old connection is stopped and its `ConnectionQueue`
    /// finished), and starts its connection with a new queue (4.7 step 4). The records file is already written by `PairingFile` (4.7
    /// step 1): this does not write it. Called by the pairing screen (card
    /// A709) on `.paired(record)`, through the action that `PhoneRoot` (card
    /// A708) wires; the pairing state, name and request are cleared then.
    /// What the model keeps of the chats of the record (facts, answers)
    /// stays: only the reset of the new connection's `host` stream says
    /// which are gone.
    public func add(_ record: HostRecord) {
        // Its new connection replaces the held one: nothing to let go.
        if heldRecordID == record.id { heldRecordID = nil }
        clearPairing()
        drop(record.id)
        var fresh = PhoneHost(paired: record)
        if let index = hosts.firstIndex(where: { $0.id == record.id }) {
            let previous = hosts[index]
            if previous.record.firstHostID == record.firstHostID, previous.record.hostKey == record.hostKey {
                fresh.watched = previous.watched
            }
            hosts[index] = fresh
        } else {
            hosts.append(fresh)
        }
        recordsChanged?(hosts.map(\.record))
        connect(record, start: true)
        // The chat and the terminal on screen follow the new connection.
        if chatRecordID == record.id, let chatID = chat?.chatID { watchChat(chatID, on: record.id) }
        if terminalRecordID == record.id, let terminalID = terminal?.terminalID { watchTerminal(terminalID, on: record.id) }
    }

    /// Clears the pairing state, name and request, and lets the session go.
    /// The session ended already (`endPairing`, `add`): a held record was let
    /// go at that end, or `add` connects it.
    private func clearPairing() {
        pairingState = nil
        pairingName = ""
        pairingRequest = nil
        if let session = pairingSession {
            pairingSession = nil
            Task { await session.stop() }
        }
    }

    /// The connection of a record, or nil for an unknown record or one with
    /// no connection.
    func connection(ofRecord recordID: String) -> Connection? {
        links[recordID]?.connection
    }

    /// The ordered queue of the connection of a record (`ConnectionQueue`),
    /// or nil like `connection(ofRecord:)`.
    func queue(ofRecord recordID: String) -> ConnectionQueue? {
        links[recordID]?.queue
    }

    /// Sends `presence` to `connection`, which just became `ready`, when it
    /// is active and the connection's version is 2: `set_presence { active,
    /// chat_id }` with the chat ID, empty for none. An error of the command
    /// is logged with its cause (category `presence`). Card A721's
    /// `setActive` uses it too.
    func sendPresence(on connection: Connection) async {
        let presence = presence
        guard presence.active, await connection.connectionVersion == 2 else { return }
        var set = BNSetPresence()
        set.active = true
        set.chatID = presence.chatID ?? ""
        do {
            let result = try await connection.run(.setPresence(set))
            if case .error(let error)? = result.result {
                presenceLog.error("set_presence failed: \(error.message, privacy: .public)")
            }
        } catch {
            presenceLog.error("set_presence failed: \(String(describing: error), privacy: .public)")
        }
    }
}

/// The connection of one record, its queue and its two readers. Calls that
/// start or stop it run one after the other (`then`), so a `stop` never
/// passes a `start` that was asked before it.
@MainActor
private final class PhoneLink {
    let connection: Connection
    let queue: ConnectionQueue
    var readers: [Task<Void, Never>] = []
    private var last: Task<Void, Never>?

    init(connection: Connection, queue: ConnectionQueue) {
        self.connection = connection
        self.queue = queue
    }

    /// Runs `step` after the steps asked before it.
    @discardableResult
    func then(_ step: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        let before = last
        let next = Task {
            await before?.value
            await step()
        }
        last = next
        return next
    }
}

// MARK: What the connections tell

extension PhoneModel {
    /// True when `connection` is still the one of `recordID`: an event of a
    /// connection that `add` replaced changes nothing.
    private func current(_ connection: Connection, _ recordID: String) -> Bool {
        links[recordID]?.connection === connection
    }

    /// A new state, with the row that the connection shows.
    private func received(state: ConnectionState, row: HostRow?, recordID: String, connection: Connection) {
        guard current(connection, recordID), let index = hosts.firstIndex(where: { $0.id == recordID }) else { return }
        switch (hosts[index].state, state) {
        // Only a stop moves a refused host to disconnected: it keeps its state
        // and row, and waits for the owner (10).
        case (.rejected, .disconnected), (.keyMissing, .disconnected): return
        default: break
        }
        // Git and connection events arrive on separate streams. Do not clear a fresh reset at ready.
        if hosts[index].state == .ready, state != .ready { invalidateWatchedGit(of: recordID) }
        hosts[index].state = state
        if state != .ready { hosts[index].host.clearTerminalActivity() }
        hosts[index].row = row
        hosts[index].runningServers = nil
        hosts[index].machineTerminalAvailable = false
        if machineTerminal?.mac.recordID == recordID { machineTerminal?.end() }
        switch state {
        case .rejected, .keyMissing: hosts[index].catchingUp = false
        // A held record is stopped on purpose: it does not catch up.
        default: hosts[index].catchingUp = heldRecordID != recordID
        }
        if chatRecordID == recordID { refreshChatCatchingUp() }
        if state == .ready, presence.active {
            Task { await self.sendPresence(on: connection) }
        }
        if state == .ready {
            // Its engine may list other models now: they are asked again, and
            // the old names stay until the answers replace them.
            modelLists.markStale(host: recordID)
            chatModelLists = chatModelLists.filter { !$0.hasPrefix("\(recordID)/") }
            modelListsAsked = modelListsAsked.filter { !$0.hasPrefix("\(recordID)/") }
            modelListsAsking = modelListsAsking.filter { !$0.key.hasPrefix("\(recordID)/") }
            previousStarts = previousStarts.filter { $0.key.recordID != recordID }
            modelListsConnection[recordID, default: 0] += 1
            hosts[index].commandGeneration += 1
            connectionReady?(recordID)
            ideasReady?(recordID)
        }
        notifyChanged?()
    }

    /// Every event of a connection but a state.
    private func received(_ event: ConnectionEvent, recordID: String, connection: Connection) {
        guard current(connection, recordID) else { return }
        let onTerminal = terminalRecordID == recordID
        switch event {
        case .state:
            break
        case .welcome(let welcome):
            if let index = hosts.firstIndex(where: { $0.id == recordID }) {
                hosts[index].host.clearTerminalActivity()
                let pinned = hosts[index].record.firstHostID
                hosts[index].machineTerminalAvailable = welcome.protocol == Limits.protocolVersion &&
                    welcome.features.contains("terminals") && pinned?.utf8.elementsEqual(welcome.hostID.utf8) == true
            }
            clockOffsets[recordID] = HostClock.verified(recordID, hostTimeMs: welcome.hostTimeMs, now: Date()).map {
                ($0, welcome.hostID, ObjectIdentifier(connection), modelListsConnection[recordID])
            }
        case .host(let message):
            noticeNewer(message, recordID: recordID)
            folded(message, recordID: recordID, connection: connection)
            if onTerminal { terminal?.receive(message) }
        case .terminalStreamFailed(let terminalID, let code, let message):
            modelLog.error("the stream of terminal \(terminalID, privacy: .public) failed: \(String(describing: code), privacy: .public) \(message, privacy: .public)")
            if onTerminal { terminal?.receive(event) }
        case .terminalReset, .terminalOutput, .terminalCatchingUp, .terminalClosed, .notice:
            if onTerminal { terminal?.receive(event) }
        }
        machineTerminal?.receive(event, recordID: recordID, on: connection)
    }

    /// Card A725. Shows the banner of a newer host when `message` holds
    /// what this build does not know. The model changes only then, so the
    /// screens do not draw again for each event.
    private func noticeNewer(_ message: BNHostMessage, recordID: String) {
        var banners = newerHosts
        if banners.received(message, from: recordID) { newerHosts = banners }
    }

    private func noticeNewer(_ event: ChatEvent, recordID: String) {
        var banners = newerHosts
        if banners.received(event, from: recordID) { newerHosts = banners }
    }

    /// Card A725. The owner closed the banner of `recordID`: not shown again
    /// for this build of the app.
    func closeNewerBanner(_ recordID: String) {
        newerHosts.close(recordID)
    }

    /// One message of the `host` stream of a record.
    private func folded(_ message: BNHostMessage, recordID: String, connection: Connection) {
        guard let index = hosts.firstIndex(where: { $0.id == recordID }) else { return }
        var host = hosts[index]
        let previousSequence = host.host.seq
        let effect = HostStore.reduce(&host.host, message)
        host.receiveTools(message, previousSequence: previousSequence, effect: effect)
        if effect == .subscribeAgain {
            host.host.clearTerminalActivity()
            // The connection subscribes again by itself after a gap.
            notifyReviewReset?(recordID, nil)
            modelLog.notice("an event of the host stream of \(recordID, privacy: .public) is missing")
        }
        WorkStore.reduce(&host.work, message)
        host.reconcileWatches(message)
        if let before = hosts[index].watched, let current = host.watched, before.count > current.count {
            for id in before.keys where current[id] == nil {
                dashboardFailures[PhoneChatRef(recordID: recordID, chatID: id)] = nil
                host.sessionTurns[id] = nil
            }
        }
        // An entry added, edited or removed: its list is asked again.
        if let agent = modelLists.apply(message, host: recordID) {
            modelListsAsked.remove("\(recordID)/\(agent)")
            if newChatEfforts?.source.route.recordID == recordID { newChatEfforts = nil }
        }
        var gone = false
        if case .resumeReset(let reset)? = message.body, case .host(let initial)? = reset.state {
            notifyReviewReset?(recordID, initial.snapshot.workspaceProgress)
            host.catchingUp = false
            gone = true
        }
        if heldRecordID != recordID {
            host.receiveServers(message, previousSequence: previousSequence, effect: effect, connection: connection,
                                generation: modelListsConnection[recordID, default: 0])
        }
        if case .hostEvent(let event)? = message.body, case .chatRemoved? = event.event { gone = true }
        if gone, !host.drawerReads.isEmpty || !host.sessionTurns.isEmpty {
            let known = Set(host.work.chats.map(\.chatID))
            host.drawerReads = host.drawerReads.filter { known.contains($0.key) }
            host.sessionTurns = host.sessionTurns.filter { known.contains($0.key) }
        }
        hosts[index] = host
        if chatRecordID == recordID, let chat {
            if case .resumeReset? = message.body, gone { chatAwaitingListing = false }
            if chatAwaitingListing, case .hostEvent(let event)? = message.body {
                switch event.event {
                case .chatRemoved(let removed)? where removed.id == chat.chatID: chatAwaitingListing = false
                case .chatUpserted(let listed)? where listed.chatID == chat.chatID: chatAwaitingListing = false
                default: break
                }
            }
            chat.receive(message)
            refreshChatCatchingUp()
        }
        // A reset, or an event after it: the stream of this record is current.
        if gone {
            previousStarts = previousStarts.filter { $0.key.recordID != recordID }
            forgetGone(of: recordID, listed: host.work.chats)
        } else if case .hostEvent(let event)? = message.body, case .chatUpserted(let record)? = event.event {
            let ref = PhoneChatRef(recordID: recordID, chatID: record.chatID)
            if let previous = previousStarts[ref], previous.published != record { previousStarts[ref] = nil }
        }
        notifyChanged?()
    }

    func markRead(_ row: PhoneDrawerRow, on source: PhoneDrawerGroups) {
        guard row.menu?.ready == true, let host = row.currentHost(source, in: self),
            let index = hosts.firstIndex(where: { $0.id == row.recordID }),
            host.work.workspaces.contains(where: { $0.workspaceID == row.workspace.id && $0.state == .ready }),
            host.work.projects.contains(where: { $0.projectID == row.projectID && !$0.chief && ($0.kind == .git || $0.kind == .folder) })
        else { return }
        let current = Dictionary(grouping: host.work.chats, by: \.chatID)
        var reads = host.drawerReads
        for item in row.chats where item.state == .unread && !item.id.isEmpty {
            guard let read = item.unread, let matches = current[item.id], matches.count == 1, let chat = matches.first,
                chat.workspaceID == row.workspace.id, read.matches(chat),
                PhoneRoot.dot(of: chat, facts: chatFacts, on: host) == .unread
            else { continue }
            if let previous = reads[item.id], previous.matches(chat), previous.lastSeq >= read.lastSeq { continue }
            reads[item.id] = read
        }
        if reads != host.drawerReads { hosts[index].drawerReads = reads }
    }

    /// What the model keeps of a chat of `recordID` that its `host` stream
    /// no longer lists is forgotten: its facts, and its answers. The chats
    /// of other records stay: their own streams say when they are gone.
    private func forgetGone(of recordID: String, listed: [BNChat]) {
        let known = Set(listed.map(\.chatID))
        if !dashboardFailures.isEmpty {
            dashboardFailures = dashboardFailures.filter { key, failure in
                key.recordID != recordID || listed.contains {
                    $0.chatID == key.chatID && $0.workspaceID == failure.workspaceID &&
                        $0.createdMs == failure.createdMs && $0.lastSeq <= failure.lastSeq
                }
            }
        }
        let gone = chatRecords.filter { $0.value == recordID && !known.contains($0.key) }.map(\.key)
        for chatID in gone {
            chatRecords[chatID] = nil
            for key in answersOnTheirWay.keys where key.chatID == chatID { endAnswer(key) }
            failedAnswers = failedAnswers.filter { $0.chatID != chatID }
        }
    }

    /// Rules 1 to 3 of `chatCatchingUp`.
    private func refreshChatCatchingUp() {
        guard let chat, let host = hosts.first(where: { $0.id == chatRecordID }) else {
            chatTarget = nil
            if chatCatchingUp { chatCatchingUp = false }
            return
        }
        if chatBehindOnConnection || host.catchingUp {
            chatTarget = nil
        } else if chatTarget == nil {
            chatTarget = host.work.chats.first { $0.chatID == chat.chatID }?.lastSeq ?? 0
        }
        let behind = chatTarget.map { chat.state.lastSeq < $0 } ?? true
        if chatCatchingUp != behind { chatCatchingUp = behind }
    }

    /// An event of the `session:` streams of a connection: only the chat on
    /// screen is watched, and only events of its own watch count.
    private func received(_ event: ChatEvent, recordID: String, connection: Connection) {
        guard current(connection, recordID) else { return }
        noticeNewer(event, recordID: recordID)
        notifyChatEvent?(recordID, event)
        guard chatRecordID == recordID, let chat else { return }
        let chatID = chat.chatID
        switch event {
        case .catchingUp(let id, let behind) where id == chatID:
            // Each watch starts with its own `true` (A724).
            if behind { chatWatchBegun = true }
            guard chatWatchBegun else { return }
            chatBehindOnConnection = behind
            refreshChatCatchingUp()
        case .reset(let id, _) where id == chatID:
            guard chatWatchBegun else { return }
            chat.receive(event)
            chatWasReset(chat)
        case .event(let id, let agentEvent) where id == chatID:
            guard chatWatchBegun else { return }
            let before = chat.state.lastSeq
            chat.receive(event)
            chatApplied(chat, agentEvent, stored: chat.state.lastSeq > before)
        case .streamFailed(let id, let code, let message) where id == chatID:
            guard chatWatchBegun else { return }
            modelLog.error("the stream of chat \(id, privacy: .public) failed: \(String(describing: code), privacy: .public) \(message, privacy: .public)")
            guard code != .notFound else { return }
            streamOfChatFailed(id)
        default:
            break
        }
    }

    /// BastionKit does not subscribe a chat again after a failed stream
    /// (`ChatEvent.catchingUp`): the model unwatches and watches it once for
    /// each `watchChat`, after `reconnectDelays.first` of its timing
    /// (`Limits.reconnectDelays` in the app), as BastionKit does for a
    /// terminal. A host that fails every subscribe is not asked in a loop: a
    /// second failure leaves the chat behind until the next connection, or
    /// until the screen opens it again.
    private func streamOfChatFailed(_ chatID: String) {
        guard !chatWatchedAgain else {
            modelLog.notice("the stream of a chat failed again: it stays behind until the next connection")
            return
        }
        chatWatchedAgain = true
        let watch = chatWatchNumber
        let wait = timing.reconnectDelays.first ?? 0
        guard wait > 0 else { return watchChatAgain(chatID, watch: watch) }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            self?.watchChatAgain(chatID, watch: watch)
        }
    }

    /// The new watch of a failed stream, while the same `watchChat` holds.
    private func watchChatAgain(_ chatID: String, watch: Int) {
        guard chatWatchNumber == watch, chat?.chatID == chatID, let queue = chatQueue else { return }
        chatWatchBegun = false
        chatBehindOnConnection = true
        refreshChatCatchingUp()
        queue.send(.unwatchChat(chatID))
        queue.send(.watchChat(chatID))
    }

    /// After a reset of the chat on screen: all its facts, the answers of
    /// its approvals, and whether it caught up.
    private func chatWasReset(_ chat: ChatModel) {
        updateFacts(of: chat, reset: true) { facts, state in
            // A reset holds no turn: what an older event told stays.
            facts.approvalTool = state.approvals.first?.request.toolName ?? ""
        }
        settleAnswers(of: chat, reset: true)
        refreshChatCatchingUp()
    }

    /// After one event of the chat on screen (`stored`: it moved
    /// `lastSeq`). Only the events that can change a fact or an answer read
    /// more than the event itself: a text delta costs nothing that grows
    /// with the chat.
    private func chatApplied(_ chat: ChatModel, _ event: BNAgentEvent, stored: Bool) {
        if stored, let recordID = chatRecordID, let index = hosts.firstIndex(where: { $0.id == recordID }),
           let link = connection(ofRecord: recordID), chat.holdsCurrentTranscript(on: link),
           hosts[index].watched?[chat.chatID]?.matches(chat.state.chat) == true {
            let key = PhoneChatRef(recordID: recordID, chatID: chat.chatID)
            if let boundary = PhoneLastTurn(event, chat: chat.state.chat, on: hosts[index]) {
                hosts[index].sessionTurns[chat.chatID] = boundary
            }
            switch event.body {
            case .turnCompleted(let turn) where turn.status == .failed:
                var latest = chat.state.chat
                latest.lastSeq = chat.state.lastSeq
                dashboardFailures[key] = PhoneWorkspaceRead(latest)
            case .turnCompleted, .turnStarted:
                dashboardFailures[key] = nil
            case .sessionExited where event.seq > 0 && dashboardFailures[key]?.lastSeq == event.seq - 1:
                var latest = chat.state.chat
                latest.lastSeq = chat.state.lastSeq
                dashboardFailures[key] = PhoneWorkspaceRead(latest)
            default: break
            }
        }
        switch event.body {
        case .turnCompleted(let completed)? where stored:
            updateFacts(of: chat) { facts, _ in facts.lastTurnFailed = completed.status == .failed }
        case .approvalRequested?, .approvalResolved?, .sessionExited?:
            updateFacts(of: chat) { facts, state in facts.approvalTool = state.approvals.first?.request.toolName ?? "" }
            settleAnswers(of: chat, reset: false)
        default:
            if stored { updateFacts(of: chat) { _, _ in } }
        }
        refreshChatCatchingUp()
    }

    /// The facts of `chat` with `seenSeq` at its `lastSeq` and `change`
    /// made; written only when they changed, so a view redraws only then.
    private func updateFacts(of chat: ChatModel, reset: Bool = false, _ change: (inout PhoneChatFacts, ChatState) -> Void) {
        let state = chat.state
        guard let recordID = chatRecordID, let index = hosts.firstIndex(where: { $0.id == recordID }),
              let link = connection(ofRecord: recordID), chat.holdsCurrentTranscript(on: link),
              !chat.chatID.isEmpty, !state.chat.workspaceID.isEmpty else { return }
        let previous = hosts[index].watched?[chat.chatID]
        var saved = previous ?? WatchedFacts(state.chat, on: hosts[index].record)
        // Only a reset can start tracking a chat. A late event after its removal
        // or replacement must not resurrect that session's cursor.
        if reset {
            if !saved.matches(state.chat) { saved = WatchedFacts(state.chat, on: hosts[index].record) }
            if hosts[index].host.epoch != nil {
                let work = hosts[index].work
                let chats = work.chats.filter { $0.chatID == state.chat.chatID }
                let spaces = work.workspaces.filter { $0.workspaceID == state.chat.workspaceID }
                guard chatAwaitingListing || !chats.isEmpty, saved.bind(chats: chats, spaces: spaces) else { return }
            }
        } else if previous == nil || !saved.matches(state.chat) { return }
        saved.facts.seenSeq = state.lastSeq
        change(&saved.facts, state)
        if previous != saved { hosts[index].watched?[chat.chatID] = saved }
    }

    /// The answers of the approvals of `chat` that end with its new state.
    private func settleAnswers(of chat: ChatModel, reset: Bool) {
        let mine = answersOnTheirWay.keys.filter { $0.chatID == chat.chatID } + failedAnswers.filter { $0.chatID == chat.chatID }
        guard !mine.isEmpty else { return }
        let waiting = Set(chat.state.approvals.map(\.id))
        for key in answersOnTheirWay.keys where key.chatID == chat.chatID {
            // Gone, or a reset after `done` that still holds it: the host has
            // it as not answered (A716).
            if !waiting.contains(key.requestID) || (reset && answersDone.contains(key)) { endAnswer(key) }
        }
        for key in failedAnswers where key.chatID == chat.chatID && !waiting.contains(key.requestID) { failedAnswers.remove(key) }
    }

    /// The answer of `key` is not on its way any more.
    private func endAnswer(_ key: PhoneApprovalKey) {
        answersOnTheirWay[key] = nil
        answerNumbers[key] = nil
        answersDone.remove(key)
    }
}

// MARK: Pairing (4.6, 5.2)

extension PhoneModel {
    /// Makes a request (`PairingSession.makeRequest` with `keys`,
    /// `pairingFile` and now), sets `pairingRequest`, then a `PairingSession`
    /// for it as `takeUpPairing` does, and starts it: state `dialing`. `host`
    /// is an IP literal (the typed name is resolved first by the pairing
    /// screen, card A709); `shownName` the `<name>` before a proof. A throw
    /// of `keys` is passed on: the screen shows row 13. While a request
    /// lives, `makeRequest` forgets it first. The old session is stopped in
    /// a task: a forget that it started already leaves the new request alone
    /// (`PairingFile.forget`). For a "Pair again", the connection of that
    /// record stops while the request lives (4.6); a record held for the old
    /// request starts again.
    public func pair(code: String, phoneName: String, shownName: String, host: String, port: Int, pairAgainRecordID: String?) throws {
        if let old = pairingSession {
            pairingSession = nil
            Task { await old.stop() }
        }
        let request: PairingRequest
        do {
            request = try PairingSession.makeRequest(
                code: code, phoneName: phoneName, shownName: shownName, host: host, port: port, pairAgainRecordID: pairAgainRecordID,
                keys: keys, file: pairingFile, now: Date())
        } catch {
            // The old request may be forgotten already: hold what the file still holds.
            do {
                holdRecord(of: try pairingFile.load())
            } catch let fileError {
                modelLog.error("pairing.json cannot be read: \(String(describing: fileError), privacy: .public)")
            }
            throw error
        }
        pairingState = .dialing
        pairingName = shownName
        run(request)
    }

    /// "Cancel" on the screens of 5.2 steps 5 and 6 and on a row that keeps:
    /// `PairingSession.cancel()`.
    public func cancelPairing() {
        guard let session = pairingSession else { return }
        Task { await session.cancel() }
    }

    /// "Try again" of a row that keeps: `PairingSession.tryAgain()`.
    public func tryAgainPairing() {
        guard let session = pairingSession else { return }
        Task { await session.tryAgain() }
    }

    /// The owner's answer in `otherHost` (5.2 step 6): `confirmOtherHost`.
    public func confirmOtherHost(_ yes: Bool) {
        guard let session = pairingSession else { return }
        Task { await session.confirmOtherHost(yes) }
    }

    /// The pairing screens are done with a session that ended (a row that
    /// forgets, `canceled`): clears `pairingState`, `pairingName` and
    /// `pairingRequest`. A session that still runs is left alone.
    public func endPairing() {
        guard pairingEnded else { return }
        // Let go at the end of the request already; this only makes sure.
        if let state = pairingState, Self.forgotten(state) { releaseHeld() }
        clearPairing()
    }
}

// MARK: The chat and the terminal on screen (9.1, 9.3)

extension PhoneModel {
    /// The chat screen opened, or another tab of the workspace was chosen: a
    /// `ChatModel` for `chatID` on the connection of `recordID`,
    /// `chatCatchingUp` true, and `.watchChat` through the queue of that
    /// connection. Another chat that was watched is unwatched first.
    ///
    /// The `ChatModel` starts empty: the record of the chat (its title, its
    /// state) comes with the reset of its stream, then each `chat_upserted`
    /// and `host` reset of that record updates it (`ChatModel.receive`).
    /// Until the reset, a screen that needs the title reads it from
    /// `PhoneHost.work.chats`.
    public func watchChat(_ chatID: String, on recordID: String) {
        if chat != nil { unwatchChat() }
        guard let link = links[recordID] else {
            modelLog.error("a chat of a record with no connection is not watched: \(recordID, privacy: .public)")
            return
        }
        previousStarts[PhoneChatRef(recordID: recordID, chatID: chatID)] = nil
        chat = ChatModel(chatID: chatID, connection: link.connection)
        chatRecordID = recordID
        chatAwaitingListing = hosts.first { $0.id == recordID }?.work.chats.contains { $0.chatID == chatID } == false
        chatQueue = link.queue
        chatWatchNumber += 1
        chatWatchedAgain = false
        chatWatchBegun = false
        chatBehindOnConnection = true
        chatTarget = nil
        chatCatchingUp = true
        // A chat that the notifications watch already is subscribed: a new
        // watch gives this screen its own `true` and reset (card A710).
        if notifyWatched.contains(PhoneNotifyWatch(recordID: recordID, chatID: chatID)) { link.queue.send(.unwatchChat(chatID)) }
        link.queue.send(.watchChat(chatID))
        askModelListEarly(ofChat: chatID, on: recordID)
    }

    /// The chat screen closed: `.unwatchChat` through the queue, `chat` and
    /// `chatRecordID` are nil. A chat that the notifications still watch
    /// stays subscribed (card A710).
    public func unwatchChat() {
        newChatEfforts = nil
        if let retry = watchedRetry() {
            previousStarts[PhoneChatRef(recordID: retry.source.recordID, chatID: retry.published.chatID)] = retry
        }
        if let chatID = chat?.chatID, let recordID = chatRecordID,
            !notifyWatched.contains(PhoneNotifyWatch(recordID: recordID, chatID: chatID))
        {
            chatQueue?.send(.unwatchChat(chatID))
        }
        chat = nil
        chatRecordID = nil
        chatQueue = nil
        chatWatchNumber += 1
        chatWatchBegun = false
        chatBehindOnConnection = true
        chatTarget = nil
        chatCatchingUp = false
    }

    /// Send of the composer: `ChatModel.send` with one text block. Throws
    /// what it throws: the composer keeps the text. Card A318: it steers
    /// while a turn runs and the chat has `steer` (CONTRACTS-3.md 18.8 rule 4).
    public func send(_ text: String) async throws {
        guard let chat else { throw NoChatOnScreen() }
        try await send(text, attachments: [], in: chat)
    }

    private func send(_ text: String, attachments: [BNAttachment], in chat: ChatModel) async throws {
        var blocks: [BNPromptBlock] = []
        if attachments.isEmpty || !text.allSatisfy(\.isWhitespace) {
            var block = BNPromptBlock()
            block.text = text
            blocks.append(block)
        }
        for attachment in attachments {
            var block = BNPromptBlock()
            block.attachment = attachment
            blocks.append(block)
        }
        try await chat.send(blocks, steer: Self.steers(chat.state))
    }

    /// Two records may have identical workspace and chat IDs.
    private var attachmentRoute: PhoneAttachmentTarget.Route? {
        guard let chat, let record = chatRecordID else { return nil }
        let listed = hosts.first { $0.id == record }?.work.chats.first { $0.chatID == chat.chatID }
        let workspace = listed?.workspaceID ?? chat.state.chat.workspaceID
        guard !workspace.isEmpty else { return nil }
        return .init(recordID: record, workspaceID: workspace, chatID: chat.chatID)
    }

    /// An upload may resume on a new watch of the same conversation. A tap
    /// on Send belongs to the exact watch that was visible at the time.
    func attachmentTarget(recordID: String?, workspaceID: String?) -> PhoneAttachmentTarget? {
        guard let chat, let route = attachmentRoute,
              recordID == nil || route.recordID == recordID, workspaceID == nil || route.workspaceID == workspaceID,
              let connection = connection(ofRecord: route.recordID) else { return nil }
        return PhoneAttachmentTarget(
            route: route,
            upload: { [weak self, weak connection] part in
                guard let self, let connection, self.attachmentRoute == route, part.workspaceID == route.workspaceID,
                      self.connection(ofRecord: route.recordID) === connection else { throw NoChatOnScreen() }
                return try await connection.uploadAttachment(part)
            },
            send: { [weak self, weak chat, weak connection] text, files in
                guard let self, let connection, let chat, self.chat === chat, self.attachmentRoute == route, !self.chatCatchingUp,
                      self.connection(ofRecord: route.recordID) === connection else { throw NoChatOnScreen() }
                try await self.send(text, attachments: files, in: chat)
            })
    }

    /// Card A318. A turn of the chat runs (as the stop button reads it) and
    /// the chat has `steer`.
    static func steers(_ state: ChatState) -> Bool {
        let running: Set<BNSessionState> = [.starting, .running, .compacting]
        return running.contains(state.sessionState) && ChatCapabilities(state.chat.capabilities).canSteer
    }

    /// Older events of the chat on screen (9.1): `ChatModel.loadOlder`
    /// (`read_events`). An error is logged with its cause.
    public func loadOlder() {
        guard let chat else { return }
        Task {
            do {
                try await chat.loadOlder()
            } catch {
                modelLog.error("read_events failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// The stop button: `interrupt_chat { chat_id }` of the chat on screen.
    /// An error is logged with its cause. While the host of the chat is not
    /// connected nothing is sent (the screen says so): `Connection.run` would
    /// keep the command and send it at the reconnect, maybe much later, and
    /// it would stop whatever turn runs then.
    public func interruptChat() {
        guard let chatID = chat?.chatID, let recordID = chatRecordID, let connection = links[recordID]?.connection else { return }
        guard hosts.first(where: { $0.id == recordID })?.state == .ready else {
            modelLog.notice("interrupt_chat not sent: the host of the chat is not connected")
            return
        }
        Task {
            do {
                try await connection.interruptChat(chatID)
            } catch {
                modelLog.error("interrupt_chat failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// A button of an approval card (card A716): `answer_approval` with
    /// `decision`, and `choice_id` when `choiceID` is not empty. It builds
    /// the `BNAnswerApproval` itself and sends it with `Connection.run`,
    /// because `Connection.answerApproval` of BastionKit takes no choice. An
    /// error is logged with its cause.
    ///
    /// One answer at a time for each approval: while `answersOnTheirWay`
    /// holds the key `(chatID, requestID)`, a call does nothing (a second
    /// tap, of the same button or of another). Else, before it returns, it
    /// sets `answersOnTheirWay[key]` to this answer and removes the key from
    /// `failedAnswers`, then sends the command in a task. The answer ends by
    /// the rules of `answersOnTheirWay`.
    ///
    /// Only for the chat on screen, on its connection: a `chatID` of another
    /// chat (a view that is gone) does nothing, and is logged without its IDs.
    public func answer(chatID: String, requestID: String, decision: BNApprovalOption, choiceID: String) {
        guard let chat, chat.chatID == chatID, let recordID = chatRecordID, let connection = links[recordID]?.connection else {
            modelLog.notice("an answer for a chat that is not on screen is not sent")
            return
        }
        sendAnswer(PhoneApprovalAnswer(decision: decision, choiceID: choiceID), chatID: chatID, requestID: requestID, recordID: recordID, connection: connection)
    }

    /// The answer of an approval, by the rules of `answer`, on the connection
    /// of `recordID`: nil when one is on its way already (nothing is sent);
    /// else the task of the command, whose value is the failure, or nil for
    /// `done`.
    @discardableResult
    private func sendAnswer(
        _ answer: PhoneApprovalAnswer, chatID: String, requestID: String, recordID: String, connection: Connection,
        verifiedGeneration: (@MainActor @Sendable () -> Int?)? = nil
    ) -> Task<String?, Never>? {
        let key = PhoneApprovalKey(chatID: chatID, requestID: requestID)
        guard answersOnTheirWay[key] == nil else { return nil }
        answersOnTheirWay[key] = answer
        failedAnswers.remove(key)
        chatRecords[chatID] = recordID
        answersMade += 1
        let number = answersMade
        answerNumbers[key] = number
        var command = BNAnswerApproval()
        command.chatID = chatID
        command.requestID = requestID
        command.decision = answer.decision
        if !answer.choiceID.isEmpty { command.choiceID = answer.choiceID }
        return Task {
            var failure: String?
            do {
                if let verifiedGeneration {
                    guard !Task.isCancelled, self.answerNumbers[key] == number,
                          self.links[recordID]?.connection === connection, let generation = verifiedGeneration() else {
                        if self.answerNumbers[key] == number { self.endAnswer(key) }
                        return "The selected command changed."
                    }
                    try await connection.answerApproval(requestID, in: chatID, decision: answer.decision,
                                                        choiceID: answer.choiceID, generation: generation)
                } else {
                    let result = try await connection.run(.answerApproval(command))
                    switch result.result {
                    case .done?: break
                    case .error(let error)?: failure = error.message
                    default: failure = "the host answered with a result of another kind"
                    }
                }
            } catch {
                failure = verifiedGeneration == nil ? String(describing: error) : "The Mac did not confirm the command review."
            }
            self.answerEnded(key, number: number, failure: failure)
            return failure
        }
    }

    /// A button of a notification (card A710, CONTRACTS-7.md 7.6): the
    /// answer of `answer`, for a chat that need not be on screen, on the
    /// connection of `recordID`, with the same one answer at a time for each
    /// approval (`answersOnTheirWay`, `failedAnswers`). The caller checked
    /// the request: this sends what it is given. Returns when the host
    /// answered, or at once when nothing is sent. When it ends, an answer of
    /// a chat that is not on screen leaves `answersOnTheirWay` and
    /// `failedAnswers`: the notification tells the owner, no card does.
    func answer(_ answer: PhoneApprovalAnswer, chatID: String, requestID: String, onRecord recordID: String,
                verifiedGeneration: (@MainActor @Sendable () -> Int?)? = nil) async -> PhoneNotifyAnswerEnd {
        guard heldRecordID != recordID, let connection = links[recordID]?.connection else { return .noConnection }
        guard let sent = sendAnswer(answer, chatID: chatID, requestID: requestID, recordID: recordID, connection: connection,
                                    verifiedGeneration: verifiedGeneration) else {
            return .onItsWay
        }
        let key = PhoneApprovalKey(chatID: chatID, requestID: requestID)
        let number = answerNumbers[key]
        let failure = await withTaskCancellationHandler {
            await sent.value
        } onCancel: {
            if verifiedGeneration != nil { sent.cancel() }
        }
        if (chatRecordID != recordID || chat?.chatID != chatID),
           verifiedGeneration == nil || answerNumbers[key] == nil || answerNumbers[key] == number {
            endAnswer(key)
            failedAnswers.remove(key)
        }
        return failure == nil ? .done : .failed
    }

    /// The notifications watch the `session:` stream of `chatID` on `recordID`
    /// (card A710, 7.2) until `unwatchForNotification`: through the queue of
    /// that connection, unless the chat on screen is that chat (it is
    /// subscribed already). Nothing for a record with no connection.
    func watchForNotification(_ chatID: String, on recordID: String) {
        let watch = PhoneNotifyWatch(recordID: recordID, chatID: chatID)
        guard let queue = links[recordID]?.queue, notifyWatched.insert(watch).inserted else { return }
        if chatRecordID == recordID, chat?.chatID == chatID { return }
        queue.send(.watchChat(chatID))
    }

    /// The end of `watchForNotification`: the chat is unsubscribed, unless
    /// it is the chat on screen.
    func unwatchForNotification(_ chatID: String, on recordID: String) {
        guard notifyWatched.remove(PhoneNotifyWatch(recordID: recordID, chatID: chatID)) != nil else { return }
        if chatRecordID == recordID, chat?.chatID == chatID { return }
        links[recordID]?.queue.send(.unwatchChat(chatID))
    }

    /// The command of an answer came back: `done`, or a failure.
    private func answerEnded(_ key: PhoneApprovalKey, number: Int, failure: String?) {
        if let failure { modelLog.error("answer_approval failed: \(failure, privacy: .public)") }
        // An answer that ended already, or a newer one, is not this one.
        guard answerNumbers[key] == number else { return }
        if failure == nil {
            answersDone.insert(key)
        } else {
            endAnswer(key)
            failedAnswers.insert(key)
        }
    }

    /// The terminal screen opened, or another terminal tab was chosen: a
    /// `PhoneTerminalModel` (card A717) for `terminalID` with a surface of
    /// `makeTerminalSurface()` and the `send` of the queue of the connection
    /// of `recordID`, and `.watchTerminal` through that queue. The model and
    /// its surface live until `unwatchTerminal`: a view made again shows them.
    /// The terminal events of that connection and the size of the terminal
    /// in its `host` messages go to it. Another terminal that was watched is
    /// unwatched first.
    func watchTerminal(_ terminalID: String, on recordID: String) {
        machineTerminal?.end()
        if terminal != nil { unwatchTerminal() }
        guard let queue = links[recordID]?.queue else {
            modelLog.error("a terminal of a record with no connection is not watched: \(recordID, privacy: .public)")
            return
        }
        terminal = PhoneTerminalModel(terminalID: terminalID, surface: makeTerminalSurface()) { queue.send($0) }
        terminalRecordID = recordID
        terminalQueue = queue
        queue.send(.watchTerminal(terminalID))
    }

    /// The terminal screen closed: `.unwatchTerminal` through the queue, and
    /// `terminal` is nil.
    func unwatchTerminal() {
        if let terminalID = terminal?.terminalID { terminalQueue?.send(.unwatchTerminal(terminalID)) }
        terminal = nil
        terminalRecordID = nil
        terminalQueue = nil
    }
}

/// How the answer of a button of a notification ended (card A710).
enum PhoneNotifyAnswerEnd: Equatable, Sendable {
    /// The host answered `done`.
    case done
    /// The command failed, or the host answered an error.
    case failed
    /// An answer of that approval is on its way already: nothing was sent.
    case onItsWay
    /// The record has no connection: nothing was sent.
    case noConnection
}

/// One chat that the notifications watch on one record (card A710).
struct PhoneNotifyWatch: Hashable, Sendable {
    var recordID: String
    var chatID: String
}

/// `send` with no chat on screen: a composer that shows has a chat.
private struct NoChatOnScreen: Error, CustomStringConvertible {
    var description: String { "no chat is on screen" }
}
