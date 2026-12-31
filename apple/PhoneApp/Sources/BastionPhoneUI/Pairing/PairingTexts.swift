import BastionKit

// Card A709. Every text of pairing on the phone, word for word from
// CONTRACTS-7.md 5.2 and 5.3, as data, in this one file. The rows are values
// of `PairingRow` (A703) and `HostRow` (A704), with no text; this file gives
// their texts. Placeholders are written as the contract writes them:
// `<name>` (2.5), `<address>`, `<phone name>`, `<record name>`, `<code>`.
// No text holds a command line, the name of a script, or the words "key",
// "proof" or "host" alone.

enum PairingTexts {
    /// One row of 5.3: its text and its buttons, in order.
    struct Row: Equatable, Sendable {
        var text: String
        var buttons: [String]
    }

    /// Every row of 5.3 by its number.
    static let rows: [Int: Row] = [
        1: Row(text: "Can't reach <name>. Check that <name> is awake, and that Tailscale is on, on this phone and on <name>.", buttons: [tryAgain]),
        2: Row(text: "Bastion reaches your Mac through Tailscale. Install or open the Tailscale app, turn it on, then try again.", buttons: [tryAgain]),
        3: Row(
            text: "<name> did not let this phone in. Sign in to Tailscale on this phone with the same account as <name>, then try again.",
            buttons: [tryAgain]),
        4: Row(
            text: "<name> runs an older Bastion that cannot add a phone. Check the address, or update Bastion on <name>.", buttons: [tryAgain]),
        5: Row(text: "Update Bastion on this phone.", buttons: [tryAgain]),
        6: Row(
            text: "<name> did not take this code. A code works once, and only for a few minutes: choose Add a phone on your Mac again and use the new code.",
            buttons: ["Enter the code again"]),
        7: Row(text: "The machine at <address> is not the Mac that shows this code. Bastion did not pair.", buttons: [startOver]),
        8: Row(text: "The request was denied on your Mac.", buttons: [startOver]),
        9: Row(text: "This request ran out before it was allowed on your Mac.", buttons: [startOver]),
        10: Row(text: "Pairing was stopped on your Mac.", buttons: [startOver]),
        11: Row(text: "This code no longer works. Choose Add a phone on your Mac again.", buttons: [startOver]),
        12: Row(text: "Can't reach <name> to finish pairing. Check that <name> is awake and that Tailscale is on.", buttons: [tryAgain]),
        13: Row(
            text: "Bastion could not use the secure storage of this phone. Unlock the phone, then try again. If this keeps happening, restart the phone.",
            buttons: [tryAgain]),
        14: Row(
            text: "Bastion cannot use the camera. Turn on Camera for Bastion in Settings, or type what your Mac shows below.",
            buttons: [openSettings]),
        15: Row(
            text: "<name> refused this phone for a reason that this Bastion does not know. Update Bastion on this phone.", buttons: [tryAgain]),
        16: Row(text: "This device has no camera. Type what your Mac shows below.", buttons: [typeTheCode]),
        17: Row(text: "This link comes from a newer Bastion. Update Bastion on this phone.", buttons: [typeTheCode]),
        18: Row(text: "This is not a Bastion pairing link.", buttons: [typeTheCode]),
        19: Row(text: "Can't reach <name>. Check that <name> is awake and on Tailscale.", buttons: [tryAgain]),
        20: Row(
            text: "Bastion can't verify <name>, so it did not connect. If you set up <name> again, pair again. If you did not, do not pair again: something else answers at this address.",
            buttons: [tryAgain, pairAgain]),
        21: Row(text: "<name> does not know this phone any more.", buttons: [pairAgain]),
        22: Row(text: "<name> removed this phone.", buttons: [pairAgain]),
        23: Row(text: "This phone lost what it needs to connect to <name>.", buttons: [pairAgain]),
        24: Row(text: "Update Bastion on <name>.", buttons: [tryAgain]),
        25: Row(
            text: "Notifications are off for Bastion. You will not hear when a chat needs you.", buttons: [openSettings]),
    ]

    // The buttons.
    static let tryAgain = "Try again"
    static let startOver = "Start over"
    static let pairAgain = "Pair again"
    static let openSettings = "Open Settings"
    static let typeTheCode = "Type the code"
    static let cancel = "Cancel"
    static let pair = "Pair"

    // The texts of 5.2.
    static let firstTitle = "Add this phone to your Mac"
    static let pairAgainTitle = "Pair again with <record name>"
    static let nameField = "Name of this phone"
    static let connectionHelp = "Turn on Tailscale on both devices. To connect without scanning, choose Add a phone on your Mac and enter the address and code below."
    static let scan = "Scan the code on your Mac"
    static let typeHeading = "Or type what your Mac shows"
    static let addressField = "Address"
    static let addressPlaceholder = "home-mac"
    static let codeField = "Code"
    static let codePlaceholder = "XXXX-XXXX-XXXX"
    /// Under the code field while its text fails the reading rule of 4.2.
    static let codeHint = "Type the code exactly as your Mac shows it."
    /// Under the address field while its text cannot be read (the lead's
    /// words, second round of A709).
    static let addressHint = "Type the address exactly as your Mac shows it."
    /// Step 4, a link from outside or from the scanner. `<code>` in three groups.
    static let linkAsk = "Pair with <name> at <address>? Continue only if your Mac shows the code <code> right now."
    static let connecting = "Connecting to <name>…"
    static let waitTitle = "Click Allow on your Mac."
    static let waitDetail = "Your Mac shows <phone name> in the window where you chose Add a phone."
    static let reconnecting = "Reconnecting to <name>…"
    /// The request is in `canceling` (4.6): it tells the host when it can,
    /// then the first screen shows, within `Limits.handshakeTimeout` and one
    /// keyed `hello`. It has no button: it ends by itself. The lead's words,
    /// second round of A709.
    static let canceling = "Canceling…"
    static let otherHost = "This is not the <record name> that this phone was paired with. Pair with <name> in its place?"
    /// The time left until `ends_at` (5.2 step 6). The contract names it and
    /// gives no words; these are the lead's (S7e, second round).
    static let minutesLeft = "<m> minutes left."
    static let oneMinuteLeft = "1 minute left."
    static let lessThanAMinuteLeft = "Less than a minute left."

    // The texts of the name rule under the name field (4.3 step 3, 5.2 step 1).
    static let nameEmpty = "The name is empty."
    static let nameForbidden = "The name can't hold <scalar>."
    static let nameTooLong = "The name is longer than <max> characters."
}

// MARK: The texts filled in

extension PairingTexts {
    /// `template` with each `<placeholder>` of `values` (keys without the
    /// angle brackets) replaced by its value. A placeholder with no value
    /// stays as it is.
    static func fill(_ template: String, _ values: [String: String]) -> String {
        // One pass over the template: a value that holds `<…>` itself (a
        // name of a host) is never read as a placeholder.
        var result = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
            result += rest[..<open]
            let key = String(rest[rest.index(after: open)..<close])
            result += values[key] ?? String(rest[open...close])
            rest = rest[rest.index(after: close)...]
        }
        return result + rest
    }

    /// The text of a row of a pairing, with `<name>` and `<address>`.
    static func text(_ row: PairingRow, name: String, address: String) -> String {
        fill(rows[row.rawValue]?.text ?? "", ["name": name, "address": address])
    }

    /// The buttons of a row of a pairing: its own, then `cancel` for a row
    /// that keeps (`row.keeps`: 1, 2, 3, 12 and 13).
    static func buttons(_ row: PairingRow) -> [String] {
        (rows[row.rawValue]?.buttons ?? []) + (row.keeps ? [cancel] : [])
    }

    /// The text of a row of a paired host, with `<name>` the record's name.
    static func hostText(_ row: HostRow, name: String) -> String {
        fill(rows[row.rawValue]?.text ?? "", ["name": name])
    }

    /// The buttons of a row of a paired host (row 20 has two).
    static func hostButtons(_ row: HostRow) -> [String] {
        rows[row.rawValue]?.buttons ?? []
    }

    /// Row 25, for `NotificationsOffBar` (card A708).
    static var notificationsOff: String {
        rows[25]?.text ?? ""
    }

    /// The text under the name field for a name that breaks the rule:
    /// "The name can't hold U+200B." (the scalar as `U+` and 4 to 6
    /// upper-case hex digits), "The name is empty.", "The name is longer
    /// than <max> characters." with `<max>` filled from
    /// `Limits.deviceNameMax`, never written in this file.
    static func nameProblem(_ problem: DeviceNameProblem) -> String {
        switch problem {
        case .empty:
            return nameEmpty
        case .tooLong:
            return fill(nameTooLong, ["max": String(Limits.deviceNameMax)])
        case .forbidden(let scalar):
            let hex = String(scalar.value, radix: 16, uppercase: true)
            let padded = String(repeating: "0", count: max(0, 4 - hex.count)) + hex
            return fill(nameForbidden, ["scalar": "U+" + padded])
        }
    }

    /// A code after the reading rule, in three groups of four with a dash:
    /// `K7QD-M2XR-9FTP`.
    static func groups(_ code: String) -> String {
        var parts: [String] = []
        var rest = Substring(code)
        while !rest.isEmpty {
            parts.append(String(rest.prefix(4)))
            rest = rest.dropFirst(4)
        }
        return parts.joined(separator: "-")
    }

    /// The time left in whole minutes: `lessThanAMinuteLeft` for 0 (or
    /// less), `oneMinuteLeft` for 1, else `minutesLeft` with `<m>`.
    static func minutes(_ count: Int) -> String {
        switch count {
        case ...0: return lessThanAMinuteLeft
        case 1: return oneMinuteLeft
        default: return fill(minutesLeft, ["m": String(count)])
        }
    }
}
