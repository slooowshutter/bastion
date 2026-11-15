import Foundation
import Observation
import PitwallKit

// Card A709. What the pairing screens do (CONTRACTS-7.md 5.2, 5.3), apart from
// their drawing: the fields, the link that asks first, the scanner, the typed
// address, and the states of the request that `PhoneModel` (card A707) runs.
// The views (`PairingScreen`) read this model; the tests drive it directly.

/// What the camera of the phone allows (5.2 step 2): a seam, filled on iOS
/// from `AVCaptureDevice`, by the tests with a value.
enum CameraAccess: Equatable, Sendable {
    case allowed
    /// The owner denied the permission: row 14.
    case denied
    /// The device has no camera (the Simulator): row 16.
    case none
}

/// One request to make, after the typed name was resolved (5.2 step 3) or a
/// link was confirmed (step 4): the arguments of `PhoneModel.pair`.
struct PairingAsk: Equatable, Sendable {
    /// A code after `PairLink.readCode`. A secret: never logged.
    var code: String
    var phoneName: String
    /// `<name>` before a proof: the `name` of the link, or the typed address.
    var shownName: String
    /// An IP literal in its canonical form.
    var host: String
    var port: Int
    var pairAgainRecordID: String?
}

/// What the pairing screens call. `PhoneRoot` (card A708) wires each one.
struct PairingActions: Sendable {
    /// Makes the request and dials: `PhoneModel.pair` (card A707). A throw
    /// of the keys shows row 13.
    var pair: @MainActor @Sendable (PairingAsk) throws -> Void
    /// "Cancel" once a request exists: `PhoneModel.cancelPairing`.
    var cancel: @MainActor @Sendable () -> Void
    /// "Try again" of a row that keeps: `PhoneModel.tryAgainPairing`.
    var tryAgain: @MainActor @Sendable () -> Void
    /// The answer of "Pair with <name> in its place?": `PhoneModel.confirmOtherHost`.
    var confirmOtherHost: @MainActor @Sendable (Bool) -> Void
    /// Paired (4.7 step 4): `PhoneModel.add(record)`. Called once for each
    /// `.paired` state; the workspaces show.
    var paired: @MainActor @Sendable (HostRecord) -> Void
    /// The screens are done with an ended session: `PhoneModel.endPairing`.
    var done: @MainActor @Sendable () -> Void
    /// "Open Settings" of row 14: the settings of the app.
    var openSettings: @MainActor @Sendable () -> Void
    /// What the camera allows now.
    var camera: @MainActor @Sendable () -> CameraAccess
    /// The system resolver (5.2 step 3), off the main actor, within
    /// `Limits.handshakeTimeout`: the first answer for `name` that is a
    /// tailnet address (or loopback in a build for the Simulator), as an IP
    /// literal, or nil.
    var resolve: @Sendable (String) async -> String?
}

/// Where the pairing screens are.
enum PairingStage: Equatable, Sendable {
    /// 5.2 steps 1 to 3: the name, the scanner, the typed fields.
    case fields
    /// The camera looks for a QR code (step 2).
    case scanning
    /// Step 4: "Pair with <name> at <address>? …" for a link, from outside or
    /// from the scanner. No request exists yet.
    case confirmLink(PairLink)
    /// Rows 14, 16, 17 and 18: about the camera or a link. No request.
    case row(Int)
    /// Row 1 for a typed name that did not resolve: no request; "Try again"
    /// resolves again, "Cancel" goes back to the fields.
    case unresolved
    /// Row 13 after a "Pair" whose `actions.pair` threw (a locked Keychain):
    /// no request exists. "Try again" makes the same "Pair" again with the
    /// same fields; "Cancel" goes back to the fields, which keep the
    /// address and the name.
    case pairFailed
    /// A request runs or ended: the state that `PhoneModel` gives (steps 5
    /// and 6, the rows of 4.6).
    case session(PairingState)
}

/// The model of the pairing screens.
/// What the pairing screens need of the request that `PhoneModel` runs
/// (`PhoneRoot`, card A708, builds it from `pairingState`, `pairingName`,
/// `pairingRequest` and the records at each change). Plain values: the
/// flow and its tests need no model.
struct PairingProgress: Equatable, Sendable {
    var state: PairingState
    /// `<name>` of 2.5 (`PhoneModel.pairingName`).
    var name: String
    /// The address and port of the request (`PairingRequest.host`, `port`):
    /// the address field of "Cancel", "Start over" and "Enter the code again".
    var host: String
    var port: Int
    /// `ends_at` (4.6): the time left of 5.2 step 6.
    var endsAt: Date
    /// `<phone name>` of 5.2 step 6.
    var phoneName: String
    /// For "Pair again": the record ID and `<record name>`.
    var pairAgainRecordID: String?
    var recordName: String?
}

/// The model of the pairing screens.
///
/// The code and the link are secrets for the life of the offer: they live in
/// `code` and in the stage `confirmLink` only, never in a log or a file, and
/// `close()` clears them; the flow closes itself when the phone is paired.
@MainActor
@Observable
final class PairingFlow {
    /// The field "Name of this phone".
    var phoneName: String
    /// The field "Address": `<name>` or `<name>:<port>`.
    var address = ""
    /// The field "Code": upper case, no autocorrection.
    var code = ""
    private(set) var stage: PairingStage = .fields
    /// The record of a "Pair again", or nil for a first pairing.
    private(set) var pairAgainRecord: HostRecord?
    /// The last progress that `follow` gave, or nil.
    private(set) var progress: PairingProgress?
    /// True while the flow was opened over the workspaces (a link, the
    /// scanner, "Pair again") or a request runs, until `close()`.
    /// `PhoneRoot.screen` shows the pairing screens while it is true, and
    /// always when there is no record.
    private(set) var isOpen = false
    /// Whether the phone has a host record (`PhoneRoot` sets it from
    /// `PhoneModel.hosts` at each change). With a record, the first screen
    /// has "Cancel", which closes the flow and shows the workspaces; with
    /// none it has no "Cancel": there is nothing to go back to.
    var hasRecords = false

    @ObservationIgnored let actions: PairingActions

    /// The first screen, with `phoneName` from `PhoneModel.phoneName`.
    init(phoneName: String, actions: PairingActions) {
        self.phoneName = phoneName
        self.actions = actions
    }
}

// MARK: What the fields say

extension PairingFlow {
    /// The title of the first screen: `PairingTexts.firstTitle`, or
    /// `pairAgainTitle` with the name of the record.
    var title: String {
        notBuilt("A709")
    }

    /// The text under the name field while the name breaks the rule of 4.3
    /// step 3 (`PairLink.nameProblem`, `PairingTexts.nameProblem`), else nil.
    var nameHint: String? {
        notBuilt("A709")
    }

    /// `PairingTexts.codeHint` while the code field fails the reading rule
    /// (`PairLink.readCode`), else nil. Nil for an empty field too.
    var codeHint: String? {
        notBuilt("A709")
    }

    /// "Pair" of the typed fields: on when the name passes the rule, the
    /// address is not empty, and the code passes the reading rule. "Pair" of
    /// the link screen: on when the name passes the rule.
    var pairEnabled: Bool {
        notBuilt("A709")
    }

    /// The `<name>` of the texts of the stage now (2.5): the name of the
    /// link on the link screen, the typed name on `unresolved`, and
    /// `progress.name` while a request runs. `<address>` and `<phone name>`
    /// are `addressText` and `progress.phoneName`.
    var shownName: String {
        notBuilt("A709")
    }

    /// `<address>` of the texts: the `host` of the link on the link screen,
    /// else the address of the request (`progress.host`, with `:<port>` when
    /// the port is not `Limits.portStable`), else the address field.
    var addressText: String {
        notBuilt("A709")
    }

    /// True when the first screen (the fields) shows "Cancel": `hasRecords`
    /// (5.2, the lead's addition: the way back to the workspaces).
    var fieldsHaveCancel: Bool {
        notBuilt("A709")
    }

    /// The time left until `progress.endsAt` at `now`, for 5.2 step 6:
    /// `PairingTexts.minutes` of the whole minutes left, rounded down (10 for
    /// a fresh request, 0 under one minute and after `ends_at`). Nil with no
    /// progress.
    func timeLeft(now: Date) -> String? {
        notBuilt("A709")
    }
}

// MARK: What the owner does

extension PairingFlow {
    /// "Pair again" (rows 11, 20 to 23): `isOpen`, the first screen with the
    /// title "Pair again with <record name>", the address field filled with
    /// the endpoint of `record` (`<host>`, or `<host>:<port>` when the port
    /// is not `Limits.portStable`), and the code field empty. Its "Pair"
    /// passes `record.id` as `pairAgainRecordID`.
    func pairAgain(_ record: HostRecord) {
        notBuilt("A709")
    }

    /// A link from outside the app (`onOpenURL` of `PhoneRoot`, card A708):
    /// `isOpen`; `PairLink.parse`; a link opens step 4 and never starts a
    /// request by itself; `.newer` shows row 17, `.broken` row 18. While the
    /// link screen shows, or a request runs, another link is ignored: the
    /// first stays until the owner answers it. The link is never logged.
    func openLink(_ url: URL) {
        notBuilt("A709")
    }

    /// "Scan the code on your Mac": `actions.camera()`; allowed: `scanning`;
    /// denied: row 14; none: row 16.
    func scanTapped() {
        notBuilt("A709")
    }

    /// The scanner read a QR code: as `openLink` (5.2 step 2: a QR code may
    /// be a message, a page or a print that someone else made).
    func scanned(_ url: URL) {
        notBuilt("A709")
    }

    /// "Pair". On the link screen: `actions.pair` with the link's host, port,
    /// name and code. On the typed fields: an IP literal that
    /// `WebSocketDialer.isPlainAllowed` accepts is dialed as it is, in its
    /// canonical form (`TailnetCheck.canonical`); a name is resolved first
    /// (`actions.resolve`): no answer shows `unresolved` (row 1) with no
    /// request; an answer makes the request with `shownName` = the typed
    /// name. "Pair again" passes its record ID. A throw of `actions.pair`
    /// shows row 13 with no request (`stage` `.pairFailed`), and the ask is
    /// kept in memory for its "Try again". Nothing when `pairEnabled` is
    /// false.
    func pairTapped() async {
        notBuilt("A709")
    }

    /// "Cancel": on the link screen, the camera and link rows, `unresolved`
    /// and `pairFailed`, back to the fields with no request (the address and
    /// the name kept); on the fields, when `fieldsHaveCancel`, `close()` (the
    /// workspaces show); once a request exists (steps 5 and 6, a row that
    /// keeps), `actions.cancel`.
    func cancelTapped() {
        notBuilt("A709")
    }

    /// The main button of the row that shows (5.3): "Try again" of a row that
    /// keeps calls `actions.tryAgain`, of `unresolved` resolves again, of
    /// `pairFailed` makes the same "Pair" again (`actions.pair` with the kept
    /// ask); "Start
    /// over" and "Enter the code again" go to the fields with the address of
    /// the request filled in and the code empty, and call `actions.done`;
    /// "Try again" of row 4 goes to the fields as they were and calls
    /// `actions.done`; "Type the code" the fields; "Open Settings"
    /// `actions.openSettings`.
    func rowButtonTapped() {
        notBuilt("A709")
    }

    /// "Pair" (yes) or "Cancel" (no) of "Pair with <name> in its place?":
    /// `actions.confirmOtherHost`.
    func answerOtherHost(_ yes: Bool) {
        notBuilt("A709")
    }

    /// The request in `PhoneModel` changed (`PhoneRoot` passes the progress
    /// at each change, also at a start of the app with a `pairing.json`):
    /// keeps `progress`, `isOpen`, and `stage` becomes `session(state)`;
    /// `.paired(record)` calls `actions.paired(record)` once, also when the
    /// same state comes again (4.7 step 4: cards A709 and A707), then
    /// `close()`; `.canceled` goes to the fields with the address of the
    /// request and the code empty, and calls `actions.done` (with a record,
    /// that first screen has "Cancel", as `fieldsHaveCancel` says). Nil (no
    /// request) changes nothing.
    func follow(_ progress: PairingProgress?) {
        notBuilt("A709")
    }

    /// The pairing screens close (paired, or the owner left them over the
    /// workspaces): the code, the link, the address, the progress and the
    /// "Pair again" record are cleared, `stage` is `fields`, `isOpen` false.
    func close() {
        notBuilt("A709")
    }
}

// MARK: The typed address (5.2 step 3)

/// The field "Address", read.
enum PairingAddress {
    /// `<name>` or `<name>:<port>` (an IPv6 literal may be in brackets with a
    /// port); no port is `Limits.portStable`. Nil for an empty name or a port
    /// outside 1 to 65535.
    static func split(_ typed: String) -> (host: String, port: Int)? {
        notBuilt("A709")
    }

    /// The system resolver, off the main actor, within
    /// `Limits.handshakeTimeout`: the first answer for `name` that is a
    /// tailnet address (`TailnetCheck.isTailnet`), or a loopback address when
    /// `allowLoopback` (a build for the Simulator, `PairLink.loopbackAllowed`),
    /// as a canonical IP literal; else nil. The default of
    /// `PairingActions.resolve` in the app.
    static func resolve(_ name: String, allowLoopback: Bool = PairLink.loopbackAllowed) async -> String? {
        notBuilt("A709")
    }
}
