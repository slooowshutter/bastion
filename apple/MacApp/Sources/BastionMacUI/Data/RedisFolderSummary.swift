import BastionKit
import SwiftUI

struct RedisFolderSummary: View {
    let breakdown: String
    let canMeasure: Bool
    let measure: @MainActor () -> Void

    init(
        rows: [RedisKeyTree.Row], measurements: [Data: BNRedisMeasurement], missing: Set<Data>,
        canMeasure: Bool, measure: @escaping @MainActor () -> Void
    ) {
        // Grid rows already contain each loaded key in this byte prefix once.
        var types: [String: Int] = [:]
        var absent = 0, skipped = 0, unknown = 0
        var pending = false
        for case .key(let key) in rows {
            if key.count > Limits.dataCellMaxBytes {
                skipped += 1
                continue
            }
            let reading = measurements[key]
            if reading == nil { pending = true }
            if missing.contains(key) || reading?.kind == "none" {
                absent += 1
            } else if let reading {
                types[RedisMeasurementView.title(reading.kind), default: 0] += 1
            } else {
                unknown += 1
            }
        }
        var parts = types.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.formatted())" }
        if absent > 0 { parts.append("\(absent.formatted()) missing at read") }
        if skipped > 0 { parts.append("\(skipped.formatted()) too long to measure") }
        if unknown > 0 { parts.append("\(unknown.formatted()) unmeasured") }
        breakdown = parts.joined(separator: " · ")
        self.canMeasure = canMeasure && pending
        self.measure = measure
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "Loaded in this folder · " + breakdown)
                .monospacedDigit().fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("data.redis.grid.summary")
            if canMeasure {
                Button("Measure this folder", action: measure)
                    .buttonStyle(.bordered)
                    .help("Read type, size and lifetime for the next batch of loaded keys in this folder.")
                    .accessibilityIdentifier("data.redis.grid.measure")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DataLook.wash)
    }
}
