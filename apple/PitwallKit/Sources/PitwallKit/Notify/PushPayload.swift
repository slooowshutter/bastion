import Foundation

// Card A710. What the app reads of a notification that iOS hands it: the
// `pw` object of a push (CONTRACTS-7.md 7.3, built by `payload` of
// `engine/work/src/push_rows.rs`), or the top-level keys of a local
// notification of 7.2. The phone uses it; the Mac app does not.

/// The host, the chat and the request of one notification (7.6). Read from
/// what Apple or the app put in `userInfo`: untrusted text, so it only names
/// things that the app then looks up (a host record by its `firstHostID`, a
/// chat of that host, a request that the phone has seen).
public struct PushPayload: Equatable, Sendable {
    /// `h`: the `host_id` of the host (the `firstHostID` of its record).
    public var hostID: String
    /// `c`: the chat.
    public var chatID: String
    /// `k` of a push. Nil for a local notification, which carries none.
    public var kind: ChatNotification.Kind?
    /// `r`: the request of an approval that waits, or nil.
    public var requestID: String?
    /// True when it came from Apple (`pw`), false for a local notification.
    /// A push never offers "Allow" (7.3): the app refuses that action for it.
    public var isPush: Bool

    public init(hostID: String, chatID: String, kind: ChatNotification.Kind?, requestID: String?, isPush: Bool) {
        self.hostID = hostID
        self.chatID = chatID
        self.kind = kind
        self.requestID = requestID
        self.isPush = isPush
    }

    /// The payload of `userInfo`, or nil when it holds none.
    ///
    /// - With the key `pw` (a push): `pw` must be an object with `v` the
    ///   integer 1, `h` and `c` strings that are not empty, and `k` one of
    ///   `needsYou`, `finished`, `failed`; `r`, when there, a string, and
    ///   only for `needsYou`. Any other `v`, a key missing, empty or of
    ///   another type: nil. The top level is then not read.
    /// - Else (a local notification of 7.2): `h` and `c` at the top level,
    ///   strings that are not empty, and `r` a string when there.
    ///
    /// An empty `r` is no request.
    public static func parse(_ userInfo: [AnyHashable: Any]) -> PushPayload? {
        if let pw = userInfo["pw"] {
            guard let object = pw as? [AnyHashable: Any], isOne(object["v"]),
                let kindName = object["k"] as? String, let kind = ChatNotification.Kind(rawValue: kindName),
                var payload = ids(object, isPush: true)
            else { return nil }
            guard payload.requestID == nil || kind == .needsYou else { return nil }
            payload.kind = kind
            return payload
        }
        return ids(userInfo, isPush: false)
    }

    /// `h`, `c` and `r` of `object`, by the rules of `parse`.
    private static func ids(_ object: [AnyHashable: Any], isPush: Bool) -> PushPayload? {
        guard let host = object["h"] as? String, !host.isEmpty, let chat = object["c"] as? String, !chat.isEmpty else { return nil }
        var request: String?
        if let value = object["r"] {
            guard let text = value as? String else { return nil }
            request = text.isEmpty ? nil : text
        }
        return PushPayload(hostID: host, chatID: chat, kind: nil, requestID: request, isPush: isPush)
    }

    /// True for the number 1 and nothing else: not a string, not `true`.
    private static func isOne(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return false }
        return number.doubleValue == 1
    }

    /// The `userInfo` of a local notification of 7.2: `h`, `c`, and `r` when
    /// there is a request.
    public var localUserInfo: [String: String] {
        var info = ["h": hostID, "c": chatID]
        if let requestID { info["r"] = requestID }
        return info
    }
}
