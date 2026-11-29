import Foundation
import BastionKit

// Card A706. What the "Add a phone" sheet shows, as a pure value: one row of
// the table of CONTRACTS-7.md 4.5 ("The Mac app"), with its exact texts, its
// buttons and when each is on. No AppKit, no clock (the caller gives `now`),
// no connection. The code and the link live in this value and in the view
// only: no description, mirror or dump of it shows them (5.1).

public struct PairSheetModel: Equatable, Sendable {
    /// The row of the table of 4.5 that shows now.
    public enum Row: Equatable, Sendable {
        /// The answer of `begin_pairing` did not come yet: "Getting a code
        /// from <host>…" and "Cancel". Nothing of an offer shows.
        case waiting
        /// The offer lives and no phone asks: the QR code and the code.
        case code
        /// A phone asks: "Deny" and "Allow".
        case asker
        /// Ended `ALLOWED`.
        case allowed
        /// Ended `DENIED`, or `CANCELED` with no asker: the sheet closes.
        case closes
        /// Ended `EXPIRED`, or the end time passed with no end event.
        case ranOut
        /// Ended `TRIES_USED`.
        case triesUsed
        /// Ended `CONTESTED`.
        case contested
        /// Ended `CANCELED` with an asker.
        case canceled
        /// Ended `REPLACED`, an end that this app does not know, the offer
        /// missing from a new snapshot, or a live offer whose code this Mac
        /// no longer has (the app started again).
        case noLongerWorks
        /// A Mac that has only its Local engine (5.1).
        case localEngine
        /// The host refused `begin_pairing`: its `message` (5.1).
        case refused
    }

    public enum ButtonID: Equatable, Sendable {
        case cancel, deny, allow, done, showNewCode, close
    }

    public struct Button: Equatable, Sendable {
        public var id: ButtonID
        public var title: String
        public var isOn: Bool
    }

    public enum LineStyle: Equatable, Sendable {
        /// Body text.
        case body
        /// Smaller, `mute`.
        case small
        /// The line "<name> is not connected now. ...": a notice, in `amber`.
        case warning
    }

    public struct Line: Equatable, Sendable {
        public var text: String
        public var style: LineStyle
    }

    /// A row under "Or type on the phone:": the name of a field of the phone
    /// and what to type in it (4.5).
    public struct Field: Equatable, Sendable {
        public var word: String
        public var value: String
    }

    public var row: Row
    /// The title. For an ended row, the Local engine and a refusal it is the
    /// one text that the row shows, and `lines` is empty.
    public var title: String
    public var lines: [Line]
    /// The rows "Host" and "Code" of the row `.code`, drawn after the first
    /// `fieldsAfter` lines. Empty for every other row.
    public var fields: [Field]
    public var fieldsAfter: Int
    /// The link that the QR code holds. Only for `.code`.
    public var qrLink: String?
    /// The code in three groups of four with a dash: `K7QD-M2XR-9FTP`. Only
    /// for `.code`.
    public var code: String?
    /// Whole minutes left, rounded up, for "This code works once, for <m> more
    /// minutes.". 0 when less than a minute is left (or none): the line then
    /// says "for less than a minute". Only for `.code`.
    public var minutesLeft: Int?
    /// In the order of the row, left to right.
    public var buttons: [Button]
    /// Seconds from `now` to the next time that this model changes by itself
    /// (the minute of `minutesLeft`, the arm of "Allow"), or `nil`.
    public var refreshAfter: TimeInterval?

    /// The row of the offer of this sheet.
    ///
    /// - `begun`: the answer of `begin_pairing` (`pairing_offer`: the link,
    ///   the code, the offer ID and `expires_ms`), kept in memory only. It
    ///   names the one offer of this sheet. `nil`: the answer did not come
    ///   yet, and the row is `.waiting` whatever the other arguments hold.
    ///   A sheet that opens at a reconnect (the code is lost) passes a value
    ///   with the offer ID, `expires_ms`, and an empty link and code: a live
    ///   offer then shows "This code no longer works." until an asker shows.
    /// - `offer`: `HostState.pairOffer`, with its asker. After the end it is
    ///   the one that the caller kept: the name of an asker who canceled is
    ///   in it. An offer with another ID than `begun` is not of this sheet:
    ///   it is as if nothing came, and it never gives an asker or "Allow".
    /// - `offerSeen`: true once the stream showed the offer of `begun`. Then
    ///   an `offer` that is `nil` and no `end` mean that the offer is missing
    ///   from a new snapshot (the engine restarted): "This code no longer
    ///   works." The default is false.
    /// - `end`: `HostState.lastPairEnd`. It counts only when its `offer_id`
    ///   is that of `begun`; any other end is ignored.
    /// - `now`, `hostOffset`: the clock of this Mac, and the clock of the
    ///   host minus the clock of this Mac (from `welcome.host_time_ms`).
    /// - `uptime`, `askerShownAt`: a clock that does not jump (the uptime of
    ///   the Mac), and its value when this asker of this offer first showed
    ///   (`PairArm`). `nil`: just now, so "Allow" is off.
    public init(
        hostName: String, begun: BNPairingOffer?, offer: BNPairOfferInfo?, offerSeen: Bool = false, end: BNPairOfferEnded?, now: Date,
        hostOffset: TimeInterval, uptime: TimeInterval, askerShownAt: TimeInterval?
    ) {
        self.init(row: .noLongerWorks, title: "This code no longer works.")
        let host = Self.shown(hostName)
        guard let begun else {
            row = .waiting
            title = "Getting a code from \(host)…"
            buttons = [Button(id: .cancel, title: "Cancel", isOn: true)]
            return
        }
        let own = Self.own(offer, of: begun)

        if let end, end.offerID == begun.offerID {
            self.ended(end.outcome, offer: own, host: host)
            return
        }
        // Before the first event of the stream, the offer is what `begin_pairing` said.
        let expiresMs: UInt64
        if let own {
            if own.hasAsker {
                asker(own.asker, host: host, uptime: uptime, shownAt: askerShownAt)
                return
            }
            expiresMs = own.expiresMs
        } else if !offerSeen {
            expiresMs = begun.expiresMs
        } else {
            showNewCodeOnly()
            return
        }
        guard let code = PairLink.readCode(begun.code), let url = URL(string: begun.link),
            case .link(let parsed) = PairLink.parse(url, allowLoopback: true)
        else {
            showNewCodeOnly()
            return
        }
        // Past its end time with no end event (the connection is down): a code that ran out.
        let left = min(Self.secondsLeft(expiresMs: expiresMs, now: now, hostOffset: hostOffset), Limits.pairOfferTTL)
        guard left > 0 else {
            self.ended(.expired, offer: nil, host: host)
            return
        }
        let grouped = Self.groups(code)
        let address = parsed.port == Limits.portStable ? parsed.host : "\(parsed.host):\(parsed.port)"
        let minutes = Self.minutes(left: left)
        self.row = .code
        self.title = "Add a phone to \(host)"
        self.lines = [
            Line(text: "On the iPhone, open the Camera and point it at this code.", style: .body),
            Line(text: "Or type on the phone:", style: .body),
            // "1 more minute", as CONTRACTS-7.md 4.5 says for the last minute.
            Line(text: "This code works once, for \(minutes) more \(minutes == 1 ? "minute" : "minutes").", style: .small),
        ]
        self.fields = [Field(word: "Host", value: address), Field(word: "Code", value: grouped)]
        self.fieldsAfter = 2
        self.qrLink = begun.link
        self.code = grouped
        self.minutesLeft = minutes
        self.buttons = [Button(id: .cancel, title: "Cancel", isOn: true)]
        // The text changes when the whole minutes drop by one (at a multiple
        // of 60 seconds) and, in the last minute, at the end time.
        let step = left - 60 * Double(minutes - 1)
        self.refreshAfter = (step > 0 ? step : 60) + 0.05
    }

    /// The offer of this sheet in what the stream gave: `offer` when it is the
    /// offer of `begun`, else `nil` (an offer of another ID is not seen).
    static func own(_ offer: BNPairOfferInfo?, of begun: BNPairingOffer?) -> BNPairOfferInfo? {
        guard let offer, let begun, offer.offerID == begun.offerID else { return nil }
        return offer
    }

    /// The sheet of a Mac that has only its Local engine (5.1, D43).
    public static func localEngine() -> PairSheetModel {
        PairSheetModel(
            row: .localEngine,
            title: "A phone connects to a host that stays on, like your home Mac. Use Add a phone in the menu of that host.",
            buttons: [Button(id: .close, title: "Close", isOn: true)])
    }

    /// The sheet for a `FAILED_PRECONDITION` of `begin_pairing`: the `message`
    /// of the host, as it is (a token connection: the host is proven), and
    /// "Close" (5.1).
    public static func refused(message: String) -> PairSheetModel {
        PairSheetModel(row: .refused, title: message, buttons: [Button(id: .close, title: "Close", isOn: true)])
    }

    private init(row: Row, title: String, buttons: [Button] = []) {
        self.row = row
        self.title = title
        self.lines = []
        self.fields = []
        self.fieldsAfter = 0
        self.qrLink = nil
        self.code = nil
        self.minutesLeft = nil
        self.buttons = buttons
        self.refreshAfter = nil
    }

    // MARK: Rows

    private mutating func showNewCodeOnly() {
        row = .noLongerWorks
        title = "This code no longer works."
        buttons = [Button(id: .showNewCode, title: "Show a new code", isOn: true)]
    }

    private mutating func asker(_ asker: BNPairAsker, host: String, uptime: TimeInterval, shownAt: TimeInterval?) {
        let name = Self.shown(asker.name)
        let device = Self.deviceWord(asker.kind)
        let machine = Self.shown(asker.machine)
        row = .asker
        title =
            asker.machine.isEmpty
            ? "\(name) (\(device)) asks to connect to \(host)."
            : "\(name) (\(device)) asks to connect to \(host), from the Tailscale device \(machine)."
        lines = [Line(text: "Allow only if this is your phone and you just typed or scanned the code.", style: .small)]
        if !asker.connected {
            lines.append(Line(text: "\(name) is not connected now. Open Bastion on \(name) to allow it.", style: .warning))
        }
        // "Allow" turns on late, so a click meant for something else does not
        // allow a phone (CONTRACTS-4.md 14.4 rule 8).
        let waited = shownAt.map { max(0, uptime - $0) }
        let armed = (waited ?? 0) >= Limits.deviceCardArm && waited != nil
        buttons = [
            Button(id: .deny, title: "Deny", isOn: true),
            Button(id: .allow, title: "Allow", isOn: armed && asker.connected),
        ]
        if let waited, !armed, asker.connected { refreshAfter = max(Limits.deviceCardArm - waited, 0) + 0.02 }
    }

    private mutating func ended(_ outcome: BNPairOutcome, offer: BNPairOfferInfo?, host: String) {
        let showNew = [Button(id: .showNewCode, title: "Show a new code", isOn: true)]
        switch outcome {
        case .allowed:
            row = .allowed
            title = "\(Self.shown(offer?.asker.name ?? "")) can now use \(host)."
            buttons = [Button(id: .done, title: "Done", isOn: true)]
        case .denied:
            row = .closes
            title = ""
        case .expired:
            row = .ranOut
            title = "This code ran out."
            buttons = showNew
        case .triesUsed:
            row = .triesUsed
            title = "Someone tried wrong codes, so this code no longer works."
            buttons = showNew
        case .contested:
            row = .contested
            title = "Two devices used this code, so it no longer works. Show a new code where nobody else can see it."
            buttons = showNew
        case .canceled:
            if let offer, offer.hasAsker {
                row = .canceled
                title = "\(Self.shown(offer.asker.name)) canceled."
                buttons = showNew
            } else {
                row = .closes
                title = ""
            }
        default:
            showNewCodeOnly()
        }
    }

    // MARK: Helpers

    /// A name of a peer, escaped as CONTRACTS-4.md 14.4 rule 7 says: what
    /// `DeviceRequests.escaped` gives. That one is main-actor only, and this
    /// model is not; a test holds the two together.
    static func shown(_ name: String) -> String {
        var out = ""
        for scalar in name.unicodeScalars {
            switch scalar {
            // No real line break: a name must not push the buttons away.
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            default:
                switch scalar.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator:
                    let hex = String(scalar.value, radix: 16, uppercase: true)
                    out += "\\u{" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex + "}"
                default:
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }

    /// "iPhone" for a phone, "Mac" for a Mac (4.5). A kind that the host
    /// should never send is "device".
    static func deviceWord(_ kind: BNDeviceKind) -> String {
        switch kind {
        case .phone: return "iPhone"
        case .mac: return "Mac"
        default: return "device"
        }
    }

    /// `K7QD-M2XR-9FTP` from the twelve characters of a code (4.2). The
    /// dash is the plain character U+002D.
    static func groups(_ code: String) -> String {
        let chars = Array(code)
        return stride(from: 0, to: chars.count, by: 4).map { String(chars[$0..<min($0 + 4, chars.count)]) }.joined(separator: "\u{2D}")
    }

    /// Seconds from now to `expires_ms`, on the clock of the host: the clock
    /// of this Mac plus its offset from the host. 0 when that is not a number.
    static func secondsLeft(expiresMs: UInt64, now: Date, hostOffset: TimeInterval) -> TimeInterval {
        let left = Double(expiresMs) / 1000 - (now.timeIntervalSince1970 + hostOffset)
        return left.isFinite ? left : 0
    }

    /// Whole minutes left, rounded up, for a time that is above 0 and at most
    /// `PAIR_OFFER_TTL`: from 1 to 10.
    static func minutes(left seconds: TimeInterval) -> Int {
        max(1, Int((seconds / 60).rounded(.up)))
    }
}

/// When the asker of one offer first showed, on a clock that does not jump
/// (CONTRACTS-4.md 14.4 rule 8, 4.5). The wait of "Allow" is for one asker of
/// one offer: the pair of the offer ID and the device ID. A new offer or
/// another device starts it again, and so does each change of the asker from
/// not connected to connected.
struct PairArm: Equatable, Sendable {
    private var offerID = ""
    private var deviceID = ""
    private var connected = false
    /// The uptime of the start of the wait; `nil` with no asker.
    private(set) var since: TimeInterval?

    mutating func note(offerID: String, deviceID: String, connected: Bool, uptime: TimeInterval) {
        if since == nil || self.offerID != offerID || self.deviceID != deviceID || (connected && !self.connected) { since = uptime }
        self.offerID = offerID
        self.deviceID = deviceID
        self.connected = connected
    }

    /// No asker shows.
    mutating func clear() {
        since = nil
        connected = false
    }
}

// The code and the link are secrets for the life of the offer (5.1): the
// text of a value, its debug text and `dump` show the row, the title and the
// buttons, never the lines, the code or the link.
extension PairSheetModel: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "PairSheetModel(row: \(row), title: \(title.debugDescription), buttons: \(buttons.map { "\($0.title)=\($0.isOn)" }))"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["row": row, "title": title, "buttons": buttons.map(\.title), "secrets": "<hidden>"], displayStyle: .struct)
    }
}

// A field can hold the code: its text and its dump hide the value.
extension PairSheetModel.Field: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "Field(word: \(word.debugDescription), value: <hidden>)" }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["word": word, "value": "<hidden>"], displayStyle: .struct)
    }
}
