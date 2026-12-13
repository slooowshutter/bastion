import Foundation

/// One reported window. An expired sample cannot establish a fresh allowance.
public enum UsageAllowance: Equatable, Sendable {
    case remaining(Double)
    case low(Double)
    case reached

    public init?(percent: Double?, reset: Date?, now: Date) {
        guard let reset, reset > now, reset < .distantFuture,
              let used = percent, used.isFinite, used >= 0 else { return nil }
        if used >= 100 { self = .reached }
        else if used >= Double(UsageMeterThresholds.redFrom) { self = .low(100 - used) }
        else { self = .remaining(100 - used) }
    }

    public var text: String {
        switch self {
        case .remaining(let left): "\(left.formatted())% left"
        case .low(let left): "Running low · \(left.formatted())% left"
        case .reached: "Limit reached · 0% left"
        }
    }

    /// Count each account once, even when several of its windows ran out.
    public static func summary(_ accounts: [[Self]], incomplete: Bool) -> String {
        guard !accounts.isEmpty else { return "No limit readings." }
        var low = 0, reached = 0
        for known in accounts {
            if known.contains(.reached) { reached += 1 }
            else if known.contains(where: { if case .low = $0 { true } else { false } }) { low += 1 }
        }
        var parts: [String] = []
        if reached > 0 { parts.append(reached == 1 ? "1 account at its limit." : "\(reached) accounts at their limit.") }
        if low > 0 { parts.append(low == 1 ? "1 account running low." : "\(low) accounts running low.") }
        if incomplete || accounts.contains(where: \.isEmpty) { parts.append("Some limits are unknown.") }
        return parts.isEmpty ? "No low or exhausted limits reported." : parts.joined(separator: " ")
    }
}
