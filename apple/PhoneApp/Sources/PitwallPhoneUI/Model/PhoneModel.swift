import Foundation
import Observation
import PitwallKit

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
        notBuilt("A707")
    }
}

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
    /// True from a (re)connection until the `resume_reset` of its `host`
    /// stream is applied (section 10, "Catching up…").
    public var catchingUp: Bool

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
    public var decision: PWApprovalOption
    /// The `choice_id`, or empty for a request with no `choices`.
    public var choiceID: String

    public init(decision: PWApprovalOption, choiceID: String) {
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
    /// "Fit to this phone": one `resize_terminal` (11.3), run as a command.
    case resize(terminalID: String, cols: Int, rows: Int)
}

/// The one ordered queue of the calls on one connection (card A707). The
/// views and the models call `send`, which never waits; one task takes the
/// calls in the order they were sent and makes each before it takes the
/// next (Swift does not order separate tasks, so typed keys or a `watch` and
/// its `unwatch` could cross otherwise). A call that is a command
/// (`.resize`) does not hold the queue: its frame is sent in its turn by
/// `Connection.run`, started in a task of its own once the calls before it
/// were made, and the wait for its answer runs beside the queue, so later
/// calls go on while the host is slow or the connection is down. An error
/// of a command is logged with its cause.
@MainActor
final class ConnectionQueue {
    /// Makes the calls on the connection, by the rules above. A test can
    /// give its own, to see the order.
    private let perform: @Sendable (ConnectionCall) async -> Void

    /// Starts the task that takes the calls; it ends with `finish`. With no
    /// `perform`, the calls are made on `connection`.
    init(connection: Connection, perform: (@Sendable (ConnectionCall) async -> Void)? = nil) {
        notBuilt("A707")
    }

    /// Adds `call` at the end of the queue. After `finish`, nothing.
    func send(_ call: ConnectionCall) {
        notBuilt("A707")
    }

    /// Ends the queue: calls that wait still run, nothing more is taken.
    func finish() {
        notBuilt("A707")
    }

    /// True after `finish`.
    var isFinished: Bool {
        notBuilt("A707")
    }
}

/// The whole state of the phone. `@MainActor @Observable`: the views redraw
/// when a value that they read changes.
@MainActor
@Observable
public final class PhoneModel {
    /// One for each record of `records`, in the order of the file, after
    /// `start()`. Empty before.
    public private(set) var hosts: [PhoneHost] = []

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

    /// True while the `session:` stream of the chat on screen catches up
    /// (section 10): from `watchChat`, and again at each loss of its
    /// connection, until the resume answer is applied. It follows
    /// `ChatEvent.catchingUp(chatID:_:)` of `Connection`, which card A724
    /// adds to PitwallKit before this card is built (true at `watchChat`,
    /// at a lost connection and at a resubscribe; false when the resume
    /// answer is applied: a reset, `resume_current`, or the events up to
    /// `to` of `resume_delta`). Send and the buttons of an approval are off
    /// while it is true (`ChatValues.catchingUp`, card A708).
    public private(set) var chatCatchingUp = false

    /// What the `session:` streams of the chats watched in this run told, by
    /// chat ID (9.1, 9.2): updated from each event of a watched chat;
    /// `seenSeq` is the `last_seq` of the chat while it is on screen. Kept
    /// after `unwatchChat`, for the run.
    public private(set) var chatFacts: [String: PhoneChatFacts] = [:]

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

    /// The presence that `setActive` set last (7.4, card A721). When a
    /// connection becomes `ready` while it is active, the event reader of
    /// this card calls `sendPresence(on:)` for that connection: a presence
    /// ends with its socket, so each new socket is told again.
    @ObservationIgnored var presence = PhonePresence(active: false, chatID: nil)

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
    init(
        records: HostRecordFile, pairing: PairingFile, keys: any DeviceKeys, life: any PhoneLife, names: any DeviceName,
        colorFor: @escaping @Sendable ([HostRecord]) -> String, build: String,
        makeDialer: @escaping @Sendable (URL) -> any TransportDialer = { WebSocketDialer(url: $0) },
        hasTailnet: @escaping @Sendable () -> Bool = TailnetCheck.hasTailnetAddress, timing: ConnectionTiming = .standard,
        pairingTiming: PairingTiming = .standard,
        makeTerminalSurface: @escaping @MainActor () -> any PhoneTerminalSink = PhoneTerminalModel.makeSurface
    ) {
        self.records = records
        self.pairingFile = pairing
        self.keys = keys
        self.life = life
        self.names = names
        self.colorFor = colorFor
        self.build = build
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
        notBuilt("A707")
    }

    /// The app goes to the background, after the keep (section 10): `stop()`
    /// of every connection, and `stop()` of the pairing session, which closes
    /// its socket and keeps `pairing.json` (a new session takes it up at
    /// `takeUpPairing`). `hosts` keep their last values, with the state
    /// `disconnected`, except a host that is `rejected` or `keyMissing`: it
    /// keeps that state and its row, so that `AppLife` does not start it
    /// again (10).
    public func stop() async {
        notBuilt("A707")
    }

    /// "Try again" of a row of a paired host (5.3: "dials at once") and
    /// `AppLife` for a host that was stopped: `stop()` then `start()` of the
    /// connection of that record (a bare `start()` does nothing while its
    /// loop waits), so it dials at once. A record with no connection
    /// (`keyMissing`) stays as it is.
    public func start(recordID: String) {
        notBuilt("A707")
    }

    /// `probe()` of the connection of one record (CONTRACTS.md 4.3).
    public func probe(recordID: String) {
        notBuilt("A707")
    }

    /// A `pairing.json` that waits is given to a new `PairingSession`
    /// (`makeDialer`, `pairingFile`, `records`, `keys`, `build`, `colorFor`,
    /// `pairingTiming`, `hasTailnet`), which is started; `pairingRequest` is
    /// set at once, its states go to `pairingState` and its name to
    /// `pairingName`. Nothing when no file waits, or when a session already
    /// runs. A file that does not parse is logged (`PairingFile.load` moved
    /// it aside).
    public func takeUpPairing() {
        notBuilt("A707")
    }

    /// Adds `record`, or replaces the record of the same ID with its
    /// connection (the old connection is stopped and its `ConnectionQueue`
    /// finished), and starts its connection with a new queue (4.7 step 4). The records file is already written by `PairingFile` (4.7
    /// step 1): this does not write it. Called by the pairing screen (card
    /// A709) on `.paired(record)`, through the action that `PhoneRoot` (card
    /// A708) wires; the pairing state, name and request are cleared then.
    public func add(_ record: HostRecord) {
        notBuilt("A707")
    }

    /// The connection of a record, or nil for an unknown record or one with
    /// no connection.
    func connection(ofRecord recordID: String) -> Connection? {
        notBuilt("A707")
    }

    /// The ordered queue of the connection of a record (`ConnectionQueue`),
    /// or nil like `connection(ofRecord:)`.
    func queue(ofRecord recordID: String) -> ConnectionQueue? {
        notBuilt("A707")
    }

    /// Sends `presence` to `connection`, which just became `ready`, when it
    /// is active and the connection's version is 2: `set_presence { active,
    /// chat_id }` with the chat ID, empty for none. An error of the command
    /// is logged with its cause (category `presence`). Card A721's
    /// `setActive` uses it too.
    func sendPresence(on connection: Connection) async {
        notBuilt("A707")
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
    /// lives, `makeRequest` forgets it first.
    public func pair(code: String, phoneName: String, shownName: String, host: String, port: Int, pairAgainRecordID: String?) throws {
        notBuilt("A707")
    }

    /// "Cancel" on the screens of 5.2 steps 5 and 6 and on a row that keeps:
    /// `PairingSession.cancel()`.
    public func cancelPairing() {
        notBuilt("A707")
    }

    /// "Try again" of a row that keeps: `PairingSession.tryAgain()`.
    public func tryAgainPairing() {
        notBuilt("A707")
    }

    /// The owner's answer in `otherHost` (5.2 step 6): `confirmOtherHost`.
    public func confirmOtherHost(_ yes: Bool) {
        notBuilt("A707")
    }

    /// The pairing screens are done with a session that ended (a row that
    /// forgets, `canceled`): clears `pairingState`, `pairingName` and
    /// `pairingRequest`. A session that still runs is left alone.
    public func endPairing() {
        notBuilt("A707")
    }
}

// MARK: The chat and the terminal on screen (9.1, 9.3)

extension PhoneModel {
    /// The chat screen opened, or another tab of the workspace was chosen: a
    /// `ChatModel` for `chatID` on the connection of `recordID`,
    /// `chatCatchingUp` true, `.watchChat` through the queue of that
    /// connection, and the record of the chat in the last `host` snapshot
    /// given to it. Another chat that was watched is unwatched first.
    public func watchChat(_ chatID: String, on recordID: String) {
        notBuilt("A707")
    }

    /// The chat screen closed: `.unwatchChat` through the queue, `chat` and
    /// `chatRecordID` are nil.
    public func unwatchChat() {
        notBuilt("A707")
    }

    /// Send of the composer: `ChatModel.send` with one text block. Throws
    /// what it throws: the composer keeps the text.
    public func send(_ text: String) async throws {
        notBuilt("A707")
    }

    /// Older events of the chat on screen (9.1): `ChatModel.loadOlder`
    /// (`read_events`). An error is logged with its cause.
    public func loadOlder() {
        notBuilt("A707")
    }

    /// The stop button: `interrupt_chat { chat_id }` of the chat on screen.
    /// An error is logged with its cause.
    public func interruptChat() {
        notBuilt("A707")
    }

    /// A button of an approval card (card A716): `answer_approval` with
    /// `decision`, and `choice_id` when `choiceID` is not empty. It builds
    /// the `PWAnswerApproval` itself and sends it with `Connection.run`,
    /// because `Connection.answerApproval` of PitwallKit takes no choice. An
    /// error is logged with its cause.
    ///
    /// One answer at a time for each approval: while `answersOnTheirWay`
    /// holds the key `(chatID, requestID)`, a call does nothing (a second
    /// tap, of the same button or of another). Else, before it returns, it
    /// sets `answersOnTheirWay[key]` to this answer and removes the key from
    /// `failedAnswers`, then sends the command in a task. The answer ends by
    /// the rules of `answersOnTheirWay`.
    public func answer(chatID: String, requestID: String, decision: PWApprovalOption, choiceID: String) {
        notBuilt("A707")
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
        notBuilt("A707")
    }

    /// The terminal screen closed: `.unwatchTerminal` through the queue, and
    /// `terminal` is nil.
    func unwatchTerminal() {
        notBuilt("A707")
    }
}
