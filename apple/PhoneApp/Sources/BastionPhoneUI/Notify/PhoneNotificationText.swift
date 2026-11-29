import Foundation
import BastionKit

// Card A710. What a local notification shows (CONTRACTS-7.md 7.2, 9.4) and
// which buttons it has (7.6). Text of the host: cleaned and cut here, never
// read as Markdown (iOS shows it as plain text).

/// A category of 7.6, with its buttons.
public enum PhoneNotificationCategory: String, Equatable, Sendable, CaseIterable {
    /// "Allow" (`PW_ALLOW`, needs the unlock) and "Deny" (`PW_DENY`).
    case approval = "PW_APPROVAL"
    /// "Deny" alone.
    case denyOnly = "PW_DENY_ONLY"

    /// Its buttons, in order: the values that `SystemPhoneNotificationCenter`
    /// registers (7.6).
    public var actions: [PhoneNotificationAction] {
        switch self {
        case .approval: [.allow, .deny]
        case .denyOnly: [.deny]
        }
    }
}

/// The two actions of 7.6, by their identifiers.
public enum PhoneNotificationAction: String, Equatable, Sendable {
    case allow = "PW_ALLOW"
    case deny = "PW_DENY"

    /// The title of its button.
    public var title: String {
        switch self {
        case .allow: "Allow"
        case .deny: "Deny"
        }
    }

    /// iOS asks for the unlock before it runs (`.authenticationRequired`):
    /// "Allow" only.
    public var needsUnlock: Bool { self == .allow }

    /// It opens the app in front (`.foreground`): never, each runs in the
    /// background (7.6).
    public var opensApp: Bool { false }
}

/// One local notification, as it is handed to the notification center.
public struct PhoneLocalNotification: Equatable, Sendable {
    /// `<chat_id>:<kind>` (7.2): a newer one of the same kind replaces it.
    public var identifier: String
    /// `<chat_id>`.
    public var threadID: String
    public var title: String
    /// Empty: none.
    public var body: String
    /// Nil: no button.
    public var category: PhoneNotificationCategory?
    /// `h`, `c`, and `r` when an approval is known (`PushPayload.localUserInfo`).
    public var userInfo: [String: String]

    public init(identifier: String, threadID: String, title: String, body: String, category: PhoneNotificationCategory?, userInfo: [String: String]) {
        self.identifier = identifier
        self.threadID = threadID
        self.title = title
        self.body = body
        self.category = category
        self.userInfo = userInfo
    }
}

public enum PhoneNotificationText {
    /// `text` with every character of the general category Cc removed
    /// (7.2), the line and paragraph separators (Zl, Zp: iOS draws them as
    /// line ends), and the marks that turn the direction of text (bidi
    /// controls: a command could be made to read in another order), and
    /// whether anything was removed.
    public static func clean(_ text: String) -> (text: String, removed: Bool) {
        var kept = String.UnicodeScalarView()
        var removed = false
        for scalar in text.unicodeScalars {
            let category = scalar.properties.generalCategory
            if category == .control || category == .lineSeparator || category == .paragraphSeparator || scalar.properties.isBidiControl {
                removed = true
            } else {
                kept.append(scalar)
            }
        }
        return (String(kept), removed)
    }

    /// `text` cut at a character boundary so that it has at most `max`
    /// Unicode scalars, "…" included, with "…" when cut; and whether it was
    /// cut. A character is never split.
    public static func cut(_ text: String, max: Int) -> (text: String, cut: Bool) {
        guard text.unicodeScalars.count > max else { return (text, false) }
        var out = ""
        var count = 0
        for character in text {
            let size = character.unicodeScalars.count
            guard count + size <= max - 1 else { break }
            out.append(character)
            count += size
        }
        return (out + "\u{2026}", true)
    }

    /// Cleaned, then cut to `Limits.notifyApprovalTextMax`.
    static func shown(_ text: String) -> String {
        cut(clean(text).text, max: Limits.notifyApprovalTextMax).text
    }

    /// `<text>` of 7.2: the string under the key `command` of the JSON object
    /// `input_json` when it has one, else `description` when not empty, else
    /// `title`; whether it is the command; and whether the input holds
    /// `command` alone, or `command` and a string `description` (the lead's
    /// rule of the second round of A718: a description changes nothing that
    /// runs, and a real agent sends one); any other key changes what runs unseen.
    public static func requestText(_ request: BNApprovalRequested) -> (text: String, isCommand: Bool, onlyKey: Bool) {
        if let data = request.inputJson.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let command = object["command"] as? String
        {
            let others = object.filter { $0.key != "command" }
            let onlyCommand = others.isEmpty || (others.count == 1 && others["description"] is String)
            return (command, true, onlyCommand)
        }
        return (request.description_p.isEmpty ? request.title : request.description_p, false, false)
    }

    /// True when every scalar of `text` is printable ASCII, space to `~`:
    /// what the owner reads is what runs, with no invisible, blank-looking
    /// or look-alike character.
    static func isPrintableASCII(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) }
    }

    /// The body "<tool_name>: <text>" of an approval (7.2), cleaned and cut
    /// to `Limits.notifyApprovalTextMax`, and whether the owner reads in it
    /// the whole of what runs: the tool is `Bash`, the text is the command, the input holds
    /// nothing else but a description (`requestText`), nothing was removed or cut, and the body is printable ASCII.
    public static func approvalBody(_ request: BNApprovalRequested) -> (body: String, showsCommand: Bool) {
        let (text, isCommand, onlyKey) = requestText(request)
        let raw = "\(request.toolName): \(text)"
        let cleaned = clean(raw)
        let shown = cut(cleaned.text, max: Limits.notifyApprovalTextMax)
        // "Allow" is for the tool `Bash` only: for another tool a
        // `description` may be an argument that matters (round three of A718).
        let bash = request.toolName == "Bash"
        return (shown.text, bash && isCommand && onlyKey && !cleaned.removed && !shown.cut && isPrintableASCII(raw))
    }

    /// The category of an approval (the table of 7.2), from the buttons that
    /// the approval card would show (`ApprovalButtons.buttons(for:)`): a
    /// request that the card cannot answer has none here either.
    /// `PW_APPROVAL` when there is a button that allows once and one that
    /// denies, the request answers with `options` (not `choices`, whose
    /// labels a notification does not show), `input_cut` is false, and the
    /// body shows the whole of what runs (`approvalBody`); else
    /// `PW_DENY_ONLY` when there is a button that denies; else nil.
    @MainActor public static func category(of request: BNApprovalRequested) -> PhoneNotificationCategory? {
        guard let buttons = ApprovalButtons.buttons(for: request), buttons.contains(where: { $0.decision == .deny }) else { return nil }
        let allows = buttons.contains { $0.decision == .allowOnce }
        return allows && request.choices.isEmpty && !request.inputCut && approvalBody(request).showsCommand ? .approval : .denyOnly
    }

    /// The answer of an action (7.6): "Deny" is `DENY`; "Allow" is
    /// `ALLOW_ONCE`. With `choices`, the `choice_id` of the first choice of
    /// that kind (as the card answers it); else empty. Nil when the request
    /// has no button of that kind.
    @MainActor public static func answer(for action: PhoneNotificationAction, of request: BNApprovalRequested) -> PhoneApprovalAnswer? {
        let decision: BNApprovalOption = action == .allow ? .allowOnce : .deny
        guard let button = ApprovalButtons.buttons(for: request)?.first(where: { $0.decision == decision }) else { return nil }
        return PhoneApprovalAnswer(decision: decision, choiceID: button.choiceID)
    }
}
