import BastionKit
import SwiftUI

/// Counts refer to this sample of the walk, even when Redis reports a database size.
struct RedisMeasurementView: View {
    let count: Int
    let measured: Int
    let loaded: Int
    let oversized: Int
    let measure: @MainActor () -> Void

    var coverage: String {
        let remaining = loaded - oversized - measured
        var text = "Measured \(measured.formatted()) of \(loaded.formatted()) loaded"
        if remaining > 0 { text += " · \(remaining.formatted()) left to measure" }
        if oversized > 0 { text += " · \(oversized.formatted()) too long to measure" }
        return text
    }

    var body: some View {
        HStack(spacing: 8) {
            if count > 0 {
                Button(count == 1 ? "Measure 1 key" : "Measure \(count.formatted()) keys", action: measure)
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help("Read type, memory and lifetime for the next loaded keys in scan order, without their values.")
                    .accessibilityIdentifier("data.redis.measure")
            }
            Text(verbatim: coverage)
                .foregroundStyle(DataLook.soft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("data.redis.measured")
        }
    }

    static func typeTitle(_ kind: String, counts: [String: Int]) -> String {
        let title = RedisBrowserView.typeTitle(kind)
        guard !counts.isEmpty, !kind.isEmpty else { return title }
        return "\(title) · \(counts[kind, default: 0].formatted()) measured"
    }

    static func title(_ kind: String) -> String {
        RedisBrowserModel.kinds.contains(kind) ? RedisBrowserView.typeTitle(kind) : "Other"
    }

    static func note(_ row: BNRedisMeasurement) -> String {
        guard row.kind != "none" else { return "Missing at last read" }
        let size = row.hasMemoryBytes ? "\(row.memoryBytes.formatted()) B" : "Size unknown"
        let expiry = row.ttlMs == -1 ? "Persistent" : "\(row.ttlMs.formatted()) ms TTL"
        return "\(title(row.kind)) · \(size) · \(expiry) at read"
    }
}
