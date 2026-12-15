import Foundation

/// A duration breakdown of the measured calls in one loaded, filtered list.
/// Parallel steps contribute independently, so this is not wall-clock time.
struct AgentStepTimes {
    struct Step {
        let id: String
        let name: String
        let status: String
        let failed: Bool
        let offset: UInt64
        let duration: UInt64
        let lower: Double
        let upper: Double

        func detail(index: Int, of count: Int) -> String {
            let percent = (upper - lower).formatted(.percent.precision(.fractionLength(0)))
            let start = LoadedToolCall.formatted(offset) ?? ""
            let took = LoadedToolCall.formatted(duration) ?? ""
            return "\(index + 1)/\(count) · \(name) · \(status) · +\(start) · \(took) · \(percent)"
        }
    }

    let steps: [Step]

    init(_ calls: [LoadedToolCall]) {
        var seen = Set<String>()
        var items: [(call: LoadedToolCall, start: UInt64, duration: UInt64)] = []
        var total: UInt64 = 0
        for call in calls.reversed() {
            guard seen.insert(call.id).inserted else { steps = []; return }
            guard !call.pending, let start = call.measuredStartMs,
                  let duration = call.durationMs, duration > 0 else { continue }
            let (next, overflow) = total.addingReportingOverflow(duration)
            guard !overflow else { steps = []; return }
            total = next
            items.append((call, start, duration))
        }
        items.sort { $0.start < $1.start }
        guard let origin = items.first?.start else { steps = []; return }
        var elapsed: UInt64 = 0
        steps = items.map { item in
            let lower = Double(elapsed) / Double(total)
            elapsed += item.duration
            let call = item.call
            return Step(id: call.id, name: call.shortName ?? "Tool", status: call.status,
                        failed: call.failed, offset: item.start - origin, duration: item.duration,
                        lower: lower, upper: Double(elapsed) / Double(total))
        }
    }

    func index(at fraction: Double) -> Int? {
        guard fraction >= 0, fraction <= 1 else { return nil }
        if fraction == 1 { return steps.indices.last }
        return steps.firstIndex { $0.upper > fraction }
    }
}
