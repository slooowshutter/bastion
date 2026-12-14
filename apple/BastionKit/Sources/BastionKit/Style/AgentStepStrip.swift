import SwiftUI

/// The rows remain available for zero-length or very short steps.
public struct AgentStepStrip: View {
    private let times: AgentStepTimes
    private let selected: String?
    private let accent: Color
    private let failure: Color
    private let height: CGFloat
    private let select: (String) -> Void
    @Environment(\.layoutDirection) private var direction

    public init(calls: [LoadedToolCall], selected: String?, accent: Color, failure: Color,
                height: CGFloat, select: @escaping (String) -> Void) {
        times = AgentStepTimes(calls)
        self.selected = selected
        self.accent = accent
        self.failure = failure
        self.height = height
        self.select = select
    }

    public var body: some View {
        let steps = times.steps
        if !steps.isEmpty {
            let active = steps.firstIndex { $0.id == selected }
            let detail = active.map { steps[$0].detail(index: $0, of: steps.count) }
            VStack(alignment: .leading, spacing: 0) {
                GeometryReader { proxy in
                    Canvas { context, size in
                        for (index, step) in steps.enumerated() {
                            let leading = direction == .rightToLeft ? 1 - step.upper : step.lower
                            let width = (step.upper - step.lower) * size.width
                            let full = index == active
                            let bar = full ? size.height / 2 : size.height / 3
                            let rect = CGRect(x: leading * size.width, y: (size.height - bar) / 2,
                                              width: width, height: bar)
                            let color = step.failed ? failure : accent
                            context.fill(Path(rect), with: .color(color.opacity(full ? 1 : (index.isMultiple(of: 2) ? 0.75 : 0.5))))
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { point in
                        guard proxy.size.width > 0 else { return }
                        let x = point.x / proxy.size.width
                        if let index = times.index(at: direction == .rightToLeft ? 1 - x : x) {
                            select(steps[index].id)
                        }
                    }
                }
                .frame(height: height)
                Text(verbatim: detail ?? "Measured tool time · \(steps.count) steps")
                    .lineLimit(1).truncationMode(.middle)
                    .monospacedDigit()
            }
            .help("Share of measured tool time. Offsets start at the first timed tool in this list.")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Measured tool time")
            .accessibilityValue(Text(verbatim: detail ?? "\(steps.count) measured steps"))
            .accessibilityHint("Start offsets are from the first measured step. Percentages use the sum of measured durations.")
            .accessibilityIdentifier("agent.steps.timeline")
            .accessibilityAdjustableAction { adjustment in
                let index: Int
                switch adjustment {
                case .increment: index = (active ?? -1) + 1
                case .decrement: index = (active ?? steps.count) - 1
                @unknown default: return
                }
                guard steps.indices.contains(index) else { return }
                select(steps[index].id)
            }
        }
    }
}
