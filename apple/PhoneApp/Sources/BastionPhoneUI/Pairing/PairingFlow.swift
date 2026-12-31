import Foundation
import Observation
import BastionKit
import os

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
    var canReturnHome = false

    func openManualSetup() {
        guard !isOpen, progress == nil else { return }
        isOpen = true
    }
    /// True while "Pair" of the typed fields waits for the resolver (5.2
    /// step 3, at most `Limits.handshakeTimeout`): no request exists yet,
    /// and "Pair" shows that it works.
    private(set) var isResolving = false

    @ObservationIgnored let actions: PairingActions
    /// The ask of a "Pair" whose `actions.pair` threw (row 13), for its
    /// "Try again". Holds the code: cleared by `close()` and by any way out.
    @ObservationIgnored private var keptAsk: PairingAsk?
    /// `<name>` of the last ask, for `shownName` until the first progress
    /// comes. Only the name: the ask holds the code.
    @ObservationIgnored private var lastShownName: String?
    /// The record of the last `.paired` passed to `actions.paired`: the same
    /// state again calls nothing (4.7 step 4).
    @ObservationIgnored private var pairedRecordID: String?
    /// Grows at each way out, so that an answer of the resolver that comes
    /// after the owner left is dropped.
    @ObservationIgnored private var generation = 0
    private let log = Logger(subsystem: "com.marclamy.bastion", category: "pairing")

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
        guard let name = pairAgainRecord?.name ?? progress?.recordName else { return PairingTexts.firstTitle }
        return PairingTexts.fill(PairingTexts.pairAgainTitle, ["record name": name])
    }

    /// The text under the name field while the name breaks the rule of 4.3
    /// step 3 (`PairLink.nameProblem`, `PairingTexts.nameProblem`), else nil.
    var nameHint: String? {
        PairLink.nameProblem(phoneName).map(PairingTexts.nameProblem)
    }

    /// `PairingTexts.codeHint` while the code field fails the reading rule
    /// (`PairLink.readCode`), else nil. Nil for an empty field too.
    var codeHint: String? {
        guard !code.isEmpty, PairLink.readCode(code) == nil else { return nil }
        return PairingTexts.codeHint
    }

    /// `PairingTexts.addressHint` while the address field holds a text that
    /// `PairingAddress.split` cannot read (a port outside 1 to 65535, a
    /// bracket that does not close), else nil. Nil for an empty field too.
    var addressHint: String? {
        guard !Self.trimmed(address).isEmpty, PairingAddress.split(address) == nil else { return nil }
        return PairingTexts.addressHint
    }

    /// "Pair" of the typed fields: on when the name passes the rule, the
    /// address is not empty, and the code passes the reading rule. "Pair" of
    /// the link screen: on when the name passes the rule.
    var pairEnabled: Bool {
        guard nameHint == nil else { return false }
        switch stage {
        case .confirmLink:
            return true
        case .fields, .row:
            // The rows of the camera and the link show over the typed
            // fields ("type what your Mac shows below"). Off while a typed
            // name resolves: one "Pair" makes one request.
            // An address that cannot be read keeps it off too (its hint shows).
            return !isResolving && PairingAddress.split(address) != nil && PairLink.readCode(code) != nil
        default:
            return false
        }
    }

    /// The `<name>` of the texts of the stage now (2.5): the name of the
    /// link on the link screen, the typed name on `unresolved`, and
    /// `progress.name` while a request runs. `<address>` and `<phone name>`
    /// are `addressText` and `progress.phoneName`.
    var shownName: String {
        switch stage {
        case .confirmLink(let link): return link.name
        case .unresolved: return typedName
        default: return progress?.name ?? lastShownName ?? typedName
        }
    }

    /// `<address>` of the texts: the `host` of the link on the link screen,
    /// else the address of the request (`progress.host`, with `:<port>` when
    /// the port is not `Limits.portStable`), else the address field.
    var addressText: String {
        if case .confirmLink(let link) = stage { return link.host }
        if let progress { return PairingAddress.text(host: progress.host, port: progress.port) }
        return Self.trimmed(address)
    }

    /// True when the first screen (the fields) shows "Cancel": `hasRecords`
    /// (5.2, the lead's addition: the way back to the workspaces).
    var fieldsHaveCancel: Bool {
        hasRecords || canReturnHome
    }

    /// The time left until `progress.endsAt` at `now`, for 5.2 step 6:
    /// `PairingTexts.minutes` of the whole minutes left, rounded down (10 for
    /// a fresh request, 0 under one minute and after `ends_at`). Nil with no
    /// progress.
    func timeLeft(now: Date) -> String? {
        guard let progress else { return nil }
        let seconds = progress.endsAt.timeIntervalSince(now)
        return PairingTexts.minutes(seconds > 0 ? Int((seconds / 60).rounded(.down)) : 0)
    }

    /// The name part of the address field, as typed.
    private var typedName: String {
        PairingAddress.split(address)?.host ?? Self.trimmed(address)
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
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
        leave()
        isOpen = true
        pairAgainRecord = record
        progress = nil
        stage = .fields
        code = ""
        address = PairingAddress.text(of: record.endpoint)
    }

    /// A link from outside the app (`onOpenURL` of `PhoneRoot`, card A708):
    /// `isOpen`; `PairLink.parse`; a link opens step 4 and never starts a
    /// request by itself; `.newer` shows row 17, `.broken` row 18. While the
    /// link screen shows, or a request runs, another link is ignored: the
    /// first stays until the owner answers it. The link is never logged.
    func openLink(_ url: URL) {
        guard !linkShowsOrRequestRuns else { return }
        leave()
        if case .session = stage {
            // A session that ended (a row that forgets) ends in `PhoneModel`
            // first, so that the screens can close after this link.
            progress = nil
            actions.done()
        }
        isOpen = true
        switch PairLink.parse(url) {
        case .link(let link): stage = .confirmLink(link)
        case .newer: stage = .row(17)
        case .broken: stage = .row(18)
        }
    }

    /// "Scan the code on your Mac": `actions.camera()`; allowed: `scanning`;
    /// denied: row 14; none: row 16. A name that resolves is dropped: the
    /// scanner is another way, and only one "Pair" makes a request.
    func scanTapped() {
        leave()
        switch actions.camera() {
        case .allowed: stage = .scanning
        case .denied: stage = .row(14)
        case .none: stage = .row(16)
        }
    }

    /// The scanner read a QR code: as `openLink` (5.2 step 2: a QR code may
    /// be a message, a page or a print that someone else made).
    func scanned(_ url: URL) {
        openLink(url)
    }

    /// The owner said no in the system prompt of the camera, which the
    /// scanner shows at its first use (`CameraAccess.allowed` covers "not
    /// asked yet"): row 14, as a denied permission.
    func cameraRefused() {
        guard stage == .scanning else { return }
        stage = .row(14)
    }

    /// True while the link screen shows or a request exists (steps 5 and 6,
    /// a row that keeps, the question of "Pair again").
    private var linkShowsOrRequestRuns: Bool {
        switch stage {
        case .confirmLink: return true
        case .session(let state): return Self.requestExists(state)
        default: return false
        }
    }

    private static func requestExists(_ state: PairingState) -> Bool {
        switch state {
        case .dialing, .waiting, .redialing, .finishing, .canceling, .otherHost: return true
        case .row(let row): return row.keeps
        case .paired, .canceled: return false
        }
    }

    /// Forgets what a way out leaves behind: the kept ask (it holds the
    /// code) and an answer of the resolver still on its way.
    private func leave() {
        keptAsk = nil
        generation += 1
        isResolving = false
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
        guard pairEnabled else { return }
        if case .confirmLink(let link) = stage {
            make(PairingAsk(
                code: link.code, phoneName: phoneName, shownName: link.name, host: link.host, port: link.port,
                pairAgainRecordID: pairAgainRecord?.id))
        } else {
            await pairTyped()
        }
    }

    /// "Pair" of the typed fields, also the "Try again" of `unresolved`: an
    /// IP literal is dialed as it is; a name is resolved first.
    private func pairTyped() async {
        // The fields as they are now: the owner may edit them during the wait.
        let phoneName = phoneName
        guard let code = PairLink.readCode(code), let typed = PairingAddress.split(address) else {
            stage = .unresolved
            return
        }
        let host: String
        if let literal = PairingAddress.dialable(typed.host) {
            host = literal
        } else if TailnetCheck.address(typed.host) != nil {
            // An IP literal that is not a tailnet address: nothing to resolve.
            stage = .unresolved
            return
        } else {
            leave()
            let mine = generation
            isResolving = true
            let answer = await actions.resolve(typed.host)
            // The owner left while the resolver ran: the answer is dropped.
            guard mine == generation else { return }
            isResolving = false
            guard let answer else {
                stage = .unresolved
                return
            }
            host = answer
        }
        make(PairingAsk(
            code: code, phoneName: phoneName, shownName: typed.host, host: host, port: typed.port,
            pairAgainRecordID: pairAgainRecord?.id))
    }

    /// `actions.pair` with `ask`: the request is made; a throw shows row 13
    /// with no request, and the ask is kept for its "Try again".
    private func make(_ ask: PairingAsk) {
        lastShownName = ask.shownName
        pairedRecordID = nil
        do {
            try actions.pair(ask)
            keptAsk = nil
            progress = nil
            isOpen = true
            stage = .session(.dialing)
        } catch {
            // The cause, never the ask: it holds the code.
            log.error("pairing could not make the request: \(String(describing: error), privacy: .public)")
            keptAsk = ask
            stage = .pairFailed
        }
    }

    /// "Cancel": on the link screen, the camera and link rows, `unresolved`
    /// and `pairFailed`, back to the fields with no request (the address and
    /// the name kept); on the fields, when `fieldsHaveCancel`, `close()` (the
    /// workspaces show); once a request exists (steps 5 and 6, a row that
    /// keeps), `actions.cancel`.
    func cancelTapped() {
        switch stage {
        case .fields:
            if fieldsHaveCancel { close() }
        case .scanning, .confirmLink, .row, .unresolved, .pairFailed:
            leave()
            stage = .fields
        case .session(.otherHost):
            actions.confirmOtherHost(false)
        case .session(let state):
            // `canceling` runs already; the ends have no request.
            if state != .canceling, Self.requestExists(state) { actions.cancel() }
        }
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
        // Only "Try again" of `unresolved` waits (the resolver); every other
        // button acts at once.
        if stage == .unresolved {
            Task { await self.rowButtonAction() }
        } else {
            rowButtonActs()
        }
    }

    /// `rowButtonTapped`, which a caller can wait for: the view and the
    /// tests. "Try again" of `unresolved` takes no second tap while it
    /// resolves (`isResolving`).
    func rowButtonAction() async {
        if stage == .unresolved {
            guard !isResolving else { return }
            await pairTyped()
        } else {
            rowButtonActs()
        }
    }

    private func rowButtonActs() {
        switch stage {
        case .row(14):
            actions.openSettings()
        case .row:
            stage = .fields
        case .unresolved:
            break
        case .pairFailed:
            if let keptAsk { make(keptAsk) } else { stage = .fields }
        case .session(.row(let row)) where row.keeps:
            actions.tryAgain()
        case .session(.row(.hostTooOld)), .session(.row(.appTooOld)):
            // The fields as they were: the address and the code stay.
            stage = .fields
            actions.done()
        case .session(.row):
            if let progress { address = PairingAddress.text(host: progress.host, port: progress.port) }
            code = ""
            stage = .fields
            actions.done()
        default:
            break
        }
    }

    /// "Pair" (yes) or "Cancel" (no) of "Pair with <name> in its place?":
    /// `actions.confirmOtherHost`.
    func answerOtherHost(_ yes: Bool) {
        actions.confirmOtherHost(yes)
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
        guard let progress else { return }
        switch progress.state {
        case .paired(let record):
            if pairedRecordID != record.id {
                pairedRecordID = record.id
                actions.paired(record)
            }
            close()
        case .canceled:
            // The same end again changes nothing: `done` was called.
            guard self.progress?.state != .canceled else { return }
            pairedRecordID = nil
            self.progress = progress
            isOpen = true
            leave()
            address = PairingAddress.text(host: progress.host, port: progress.port)
            code = ""
            stage = .fields
            actions.done()
        default:
            pairedRecordID = nil
            self.progress = progress
            isOpen = true
            stage = .session(progress.state)
            if Self.codeIsSpent(progress.state) { code = "" }
        }
    }

    /// True once the code field has no more use: the host proved itself
    /// (the request waits for Allow), or the request ended in a way after
    /// which the code cannot work again. Rows 4 and 5 come before a proof
    /// and keep the fields as they were (5.3); rows that keep dial with the
    /// stored request, and their "Cancel" empties the code anyway.
    private static func codeIsSpent(_ state: PairingState) -> Bool {
        switch state {
        case .waiting, .redialing, .finishing, .otherHost: return true
        case .row(let row): return !row.keeps && row != .hostTooOld && row != .appTooOld
        case .dialing, .canceling, .paired, .canceled: return false
        }
    }

    /// The pairing screens close (paired, or the owner left them over the
    /// workspaces): the code, the link, the address, the progress and the
    /// "Pair again" record are cleared, `stage` is `fields`, `isOpen` false.
    func close() {
        leave()
        code = ""
        address = ""
        progress = nil
        lastShownName = nil
        pairAgainRecord = nil
        stage = .fields
        isOpen = false
    }
}

// MARK: The typed address (5.2 step 3)

/// The field "Address", read.
enum PairingAddress {
    /// `<name>` or `<name>:<port>` (an IPv6 literal may be in brackets with a
    /// port); no port is `Limits.portStable`. Nil for an empty name or a port
    /// outside 1 to 65535. More than one colon and no brackets is an IPv6
    /// address with no port (the lead, second round of A709).
    static func split(_ typed: String) -> (host: String, port: Int)? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        var host = Substring(text)
        var port: Substring?
        if text.hasPrefix("["), let close = text.firstIndex(of: "]") {
            host = text[text.index(after: text.startIndex)..<close]
            let rest = text[text.index(after: close)...]
            if !rest.isEmpty {
                guard rest.hasPrefix(":") else { return nil }
                port = rest.dropFirst()
            }
        } else if text.contains("[") || text.contains("]") {
            // A bracket that does not open and close one IPv6 address.
            return nil
        } else if let colon = text.firstIndex(of: ":"), text.lastIndex(of: ":") == colon {
            // One colon: `<name>:<port>`. More than one: an IPv6 literal.
            host = text[..<colon]
            port = text[text.index(after: colon)...]
        }
        guard !host.isEmpty else { return nil }
        guard let port else { return (String(host), Limits.portStable) }
        guard !port.isEmpty, port.count <= 5, port.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(port),
            (1...65_535).contains(number)
        else { return nil }
        return (String(host), number)
    }

    /// The system resolver, off the main actor, within
    /// `Limits.handshakeTimeout`: the first answer for `name` that is a
    /// tailnet address (`TailnetCheck.isTailnet`), or a loopback address when
    /// `allowLoopback` (a build for the Simulator, `PairLink.loopbackAllowed`),
    /// as a canonical IP literal; else nil. The default of
    /// `PairingActions.resolve` in the app.
    static func resolve(_ name: String, allowLoopback: Bool = PairLink.loopbackAllowed, ipv4Only: Bool = false) async -> String? {
        await withCheckedContinuation { continuation in
            let once = ResolveOnce(continuation)
            // `getaddrinfo` blocks: it runs on a queue of its own, never on
            // a thread of the concurrency pool.
            DispatchQueue.global(qos: .userInitiated).async {
                let answer = lookup(name, allowLoopback: allowLoopback, ipv4Only: ipv4Only)
                Task { await once.finish(answer) }
            }
            Task {
                try? await Task.sleep(for: .seconds(Limits.handshakeTimeout))
                await once.finish(nil)
            }
        }
    }

    /// The typed host as it is dialed when it is an IP literal that may be
    /// dialed (5.2 step 3): a tailnet address, or a loopback address in a
    /// build for the Simulator, that `WebSocketDialer.isPlainAllowed` takes,
    /// in canonical form. Nil for a name or any other literal.
    static func dialable(_ host: String, allowLoopback: Bool = PairLink.loopbackAllowed) -> String? {
        guard let bytes = TailnetCheck.address(host), let canonical = TailnetCheck.canonical(bytes) else { return nil }
        guard TailnetCheck.isTailnet(bytes) || (allowLoopback && TailnetCheck.isLoopback(host: canonical)) else { return nil }
        return WebSocketDialer.isPlainAllowed(host: canonical) ? canonical : nil
    }

    /// `<host>`, or `<host>:<port>` when the port is not `Limits.portStable`
    /// (an IPv6 literal in brackets then): the text of the address field.
    static func text(host: String, port: Int) -> String {
        guard port != Limits.portStable else { return host }
        return host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    /// The address field of "Pair again": the endpoint of the record.
    static func text(of endpoint: HostRecord.Endpoint) -> String {
        guard case .webSocket(let url) = endpoint, let host = url.host(percentEncoded: false) else { return "" }
        let bare = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return text(host: bare, port: url.port ?? Limits.portStable)
    }

    /// Every answer of the system resolver for `name`, in its order: the
    /// first that may be dialed, as a canonical literal.
    private static func lookup(_ name: String, allowLoopback: Bool, ipv4Only: Bool) -> String? {
        var hints = addrinfo()
        hints.ai_family = ipv4Only ? AF_INET : AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &list) == 0, let first = list else { return nil }
        defer { freeaddrinfo(first) }
        var entry: UnsafeMutablePointer<addrinfo>? = first
        while let current = entry {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if let address = current.pointee.ai_addr,
                getnameinfo(address, current.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0
            {
                let text = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if let dialed = dialable(text, allowLoopback: allowLoopback) { return dialed }
            }
            entry = current.pointee.ai_next
        }
        return nil
    }
}

/// Resumes the resolver's continuation once: with the first of its answer
/// and its timeout.
private actor ResolveOnce {
    private var continuation: CheckedContinuation<String?, Never>?

    init(_ continuation: CheckedContinuation<String?, Never>) {
        self.continuation = continuation
    }

    func finish(_ answer: String?) {
        continuation?.resume(returning: answer)
        continuation = nil
    }
}
