import Foundation

// Card A36b. A chat that waits at a limit of its account (`LIMIT_WAIT`),
// and the setting of the organization that makes the change of account
// automatic or manual. Pure. CONTRACTS-6.md 9.2.

extension ChatAccounts {
    /// The accounts that a chat in `LIMIT_WAIT` can go on with: `names`
    /// without `current`, in order.
    public static func others(_ names: [String], current: String) -> [String] {
        names.filter { $0 != current }
    }

    /// The line of a chat that waits at a limit.
    ///
    /// - With `resetsAtMs` above 0: "Account <account> is at its limit.
    ///   It resets at <time>." The time is `ChatRows.time` of the reset
    ///   ("3:40 PM": the format `h:mm a`). When the reset is not on the
    ///   calendar day of `now` (both in `timeZone`), the format is
    ///   `EEE h:mm a` ("Tue 3:40 PM"), of a `DateFormatter` with this
    ///   time zone and this locale.
    /// - With `resetsAtMs` 0: "Account <account> is at its limit. The
    ///   time of its reset is not known."
    public static func limitText(account: String, resetsAtMs: UInt64, now: Date, timeZone: TimeZone, locale: Locale) -> String {
        guard resetsAtMs > 0 else {
            return "Account \(account) is at its limit. The time of its reset is not known."
        }
        return "Account \(account) is at its limit. It resets at \(at(resetsAtMs, now: now, timeZone: timeZone, locale: locale))."
    }

    /// To-do 23: the words beside the switch of the limit line, "Go on by
    /// itself at 3:41 PM" (the format of `limitText`). The time is
    /// `continuesAtMs` when the engine armed the wait, else a minute after
    /// `resetsAtMs` (`LIMIT_RESET_GRACE`, what a switch turned on arms).
    /// With neither: "Automatically restart".
    public static func goOnText(continuesAtMs: UInt64, resetsAtMs: UInt64, now: Date, timeZone: TimeZone, locale: Locale) -> String {
        let time = continuesAtMs > 0 ? continuesAtMs : resetsAtMs > 0 ? resetsAtMs + 60_000 : 0
        guard time > 0 else { return "Automatically restart" }
        return "Automatically restart at \(at(time, now: now, timeZone: timeZone, locale: locale))"
    }

    /// "3:40 PM" on the day of `now`, else "Tue 3:40 PM".
    private static func at(_ ms: UInt64, now: Date, timeZone: TimeZone, locale: Locale) -> String {
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if calendar.isDate(date, inSameDayAs: now) {
            return ChatRows.time(ms, timeZone: timeZone, locale: locale)
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE h:mm a"
        formatter.timeZone = timeZone
        formatter.locale = locale
        return formatter.string(from: date)
    }

    /// To-do 23 (CONTRACTS-6.md 9.4): whether a chat that waits at a limit
    /// goes on by itself after the reset. Its own choice (`Chat.continue_at_reset`,
    /// "on" or "off") wins; empty follows `Organization.continue_at_reset`,
    /// which is on unless it says "off".
    public static func goesOn(chat: String, organization: String) -> Bool {
        switch chat {
        case "on": true
        case "off": false
        default: organization != "off"
        }
    }

    /// The two values of `Organization.account_change` (CONTRACTS-6.md
    /// 9.2) and their words in the setting "Change account at a limit".
    public enum Change: String, Equatable, Sendable, CaseIterable {
        case automatic, manual

        /// "Automatic" and "Manual".
        public var title: String {
            switch self {
            case .automatic: "Automatic"
            case .manual: "Manual"
            }
        }

        /// The value of a field of the schema: "manual" is `.manual`;
        /// "automatic", an empty text and any other text are `.automatic`
        /// (the default of the host).
        public init(field: String) {
            self = field == "manual" ? .manual : .automatic
        }
    }
}
