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
        let reset = Date(timeIntervalSince1970: Double(resetsAtMs) / 1000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let time: String
        if calendar.isDate(reset, inSameDayAs: now) {
            time = ChatRows.time(resetsAtMs, timeZone: timeZone, locale: locale)
        } else {
            let formatter = DateFormatter()
            formatter.dateFormat = "EEE h:mm a"
            formatter.timeZone = timeZone
            formatter.locale = locale
            time = formatter.string(from: reset)
        }
        return "Account \(account) is at its limit. It resets at \(time)."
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
