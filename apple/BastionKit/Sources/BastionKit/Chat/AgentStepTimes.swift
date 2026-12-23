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

        var share: String { (upper - lower).formatted(.percent.precision(.fractionLength(0))) }

        func detail(index: Int, of count: Int) -> String {
            let start = LoadedToolCall.formatted(offset) ?? ""
            let took = LoadedToolCall.formatted(duration) ?? ""
            return "\(index + 1)/\(count) · \(name) · \(status) · +\(start) · \(took) · \(share)"
        }
    }

    let steps: [Step]

    init(_ calls: [LoadedToolCall]) {
        var seen = Set<String>()
        var items: [(index: Int, start: UInt64, duration: UInt64)] = []
        var total: UInt64 = 0
        for index in calls.indices.reversed() {
            let call = calls[index]
            guard seen.insert(call.id).inserted else { steps = []; return }
            guard !call.pending, let start = call.measuredStartMs,
                  let duration = call.durationMs, duration > 0 else { continue }
            let (next, overflow) = total.addingReportingOverflow(duration)
            guard !overflow else { steps = []; return }
            total = next
            items.append((index, start, duration))
        }
        items.sort { $0.start < $1.start }
        guard let origin = items.first?.start else { steps = []; return }
        var elapsed: UInt64 = 0
        steps = items.map { item in
            let lower = Double(elapsed) / Double(total)
            elapsed += item.duration
            let call = calls[item.index]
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

extension LoadedToolCall {
    /// Position and timing in the strip's filtered list, independent of the live host clock.
    public static func measuredTiming(of id: String, in calls: [LoadedToolCall])
        -> (position: Int, count: Int, offset: String, duration: String, share: String)? {
        let steps = AgentStepTimes(calls).steps
        guard let index = steps.firstIndex(where: { $0.id.utf8.elementsEqual(id.utf8) }) else { return nil }
        let step = steps[index]
        guard let offset = formatted(step.offset), let duration = formatted(step.duration) else { return nil }
        return (index + 1, steps.count, offset, duration, step.share)
    }
}
