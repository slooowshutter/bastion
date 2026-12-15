import Foundation
import SwiftUI

struct AgentTurnChartState {
    struct Mark {
        let turn: AgentTurnReport.Turn
        let start: CGFloat
        let end: CGFloat

        func distance(to position: CGFloat) -> CGFloat {
            max(0, start - position, position - end)
        }
    }

    let report: AgentTurnReport
    let marks: [Mark]
    private(set) var index: Int

    init(_ report: AgentTurnReport) {
        self.report = report
        let from = report.request.fromMs
        let span = CGFloat(report.request.toMs - from)
        // The report is newest first. The timeline reads left to right.
        marks = report.turns.reversed().map { turn in
            let end = turn.endMs - from
            let width = min(end, turn.durationMs ?? 0)
            return Mark(turn: turn, start: CGFloat(end - width) / span, end: CGFloat(end) / span)
        }
        index = marks.indices.last ?? 0
    }

    var selected: AgentTurnReport.Turn? {
        marks.indices.contains(index) ? marks[index].turn : nil
    }

    mutating func move(_ step: Int) {
        let (next, overflow) = index.addingReportingOverflow(step)
        if !overflow, marks.indices.contains(next) { index = next }
    }

    mutating func inspect(_ x: CGFloat, width: CGFloat) {
        guard x.isFinite, width.isFinite, width > 0 else { return }
        let position = min(1, max(0, x / width))
        // A short turn can lie entirely inside a longer one. Prefer the
        // nearest end when both spans contain the pointer.
        if let nearest = marks.indices.reversed().min(by: { a, b in
            let left = marks[a], right = marks[b]
            let lhs = left.distance(to: position), rhs = right.distance(to: position)
            if lhs != rhs { return lhs < rhs }
            return abs(left.end - position) < abs(right.end - position)
        }) { index = nearest }
    }

    static func outcome(_ outcome: AgentTurnReport.Outcome) -> String {
        switch outcome {
        case .completed: "Completed"
        case .interrupted: "Interrupted"
        case .failed: "Failed"
        case .maxTurns: "Turn limit reached"
        case .unknown: "Outcome unknown"
        }
    }

    static func cost(_ value: Double?) -> String {
        guard let value else { return "Cost unavailable" }
        let exact = String(value)
        // Keep sub-cent precision and avoid expanding very large exponents.
        if exact.contains("e") { return "$\(exact) USD" }
        let cents = UsageBoard.costText(value)
        return Double(cents.dropFirst()) == value ? "\(cents) USD" : "$\(exact) USD"
    }

    static func duration(_ ms: UInt64?) -> String {
        guard let ms else { return "Duration unavailable" }
        let exact = "\(ms) ms"
        return ms < 1_000 ? exact : "\(ChatRows.duration(ms)) (\(exact))"
    }

    static func stamp(_ ms: UInt64, zone: TimeZone, dateOnly: Bool = false) -> String {
        let date = Date(timeIntervalSince1970: Double(ms / 1_000))
        if dateOnly {
            return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: zone))
        }
        let parts = Calendar.current.dateComponents(in: zone, from: date)
        let clock = String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        return ms.isMultiple(of: 1_000) ? clock : clock + String(format: ".%03d", Int(ms % 1_000))
    }
}

/// Historical usage for one chat, with no inference about the running agent.
public struct AgentTurnChart: View {
    private typealias Display = AgentTurnChartState
    private let report: AgentTurnReport
    private let readCalls: (@MainActor (AgentTurnCalls.Request) async throws -> AgentTurnCalls)?
    private let readPreview: (@MainActor (AgentTurnCalls.Request) async throws -> AgentTurnPreview)?
    @State private var display: AgentTurnChartState
    @Environment(\.timeZone) private var zone

    public init(report: AgentTurnReport) {
        self.report = report
        readCalls = nil
        readPreview = nil
        _display = State(initialValue: Display(report))
    }

    public init(report: AgentTurnReport, readCalls: @escaping @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnCalls) {
        self.report = report
        self.readCalls = readCalls
        readPreview = nil
        _display = State(initialValue: Display(report))
    }

    public init(
        report: AgentTurnReport,
        readCalls: @escaping @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnCalls,
        readPreview: @escaping @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnPreview
    ) {
        self.report = report
        self.readCalls = readCalls
        self.readPreview = readPreview
        _display = State(initialValue: Display(report))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if display.report == report {
                let count = display.marks.count
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: count == 1 ? "1 recorded turn" : "\(count) recorded turns").font(.headline)
                    Text(verbatim: "\(Display.cost(report.costUSD)) · \(Display.duration(report.durationMs))\(report.tokens.suffix)")
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("agent.turns.total")

                if let turn = display.selected {
                    timeline(turn)
                    range
                    navigation
                    Text(verbatim: detail(turn))
                        .monospacedDigit()
                        .accessibilityIdentifier("agent.turns.detail")
                    if let readCalls, let request = AgentTurnCalls.Request(turn: turn, in: report) {
                        AgentTurnCallsView(request: request, read: readCalls)
                        if let readPreview, AgentTurnPreview.target(request) != nil {
                            AgentTurnPreviewView(request: request, read: readPreview)
                        }
                    }
                    if report.costUSD == nil || report.durationMs == nil {
                        Text("Totals require a report for every recorded turn.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    range
                    Text("No turns with recorded usage in this period.")
                        .accessibilityIdentifier("agent.turns.empty")
                }
                Text("Only reported usage is shown. Actual charges may differ.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        .onChange(of: report) { _, value in display = Display(value) }
    }

    private func detail(_ turn: AgentTurnReport.Turn) -> String {
        let date = Display.stamp(turn.endMs, zone: zone, dateOnly: true)
        let clock = Display.stamp(turn.endMs, zone: zone)
        return "\(Display.outcome(turn.outcome)) · Ended \(date) at \(clock) local time\n"
            + "\(Display.cost(turn.costUSD)) · \(Display.duration(turn.durationMs))\(turn.tokens.suffix)"
    }

    private var range: some View {
        HStack(alignment: .top, spacing: 8) {
            endpoint(report.request.fromMs)
            Spacer(minLength: 0)
            endpoint(report.request.toMs).multilineTextAlignment(.trailing)
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("agent.turns.range")
    }

    private func endpoint(_ ms: UInt64) -> some View {
        Text(verbatim: Display.stamp(ms, zone: zone, dateOnly: true) + "\n" + Display.stamp(ms, zone: zone))
            .monospacedDigit()
    }

    private func move(_ step: Int) {
        if display.report == report { display.move(step) }
    }

    private var navigation: some View {
        HStack {
            Button { move(-1) } label: { Image(systemName: "chevron.left").padding(8) }
                .accessibilityLabel("Previous recorded turn")
                .accessibilityIdentifier("agent.turns.previous")
                .disabled(display.index == 0)
            Spacer(minLength: 0)
            Text(verbatim: "Turn \(display.index + 1) of \(display.marks.count)")
                .monospacedDigit().fontWeight(.medium)
            Spacer(minLength: 0)
            Button { move(1) } label: { Image(systemName: "chevron.right").padding(8) }
                .accessibilityLabel("Next recorded turn")
                .accessibilityIdentifier("agent.turns.next")
                .disabled(display.index + 1 == display.marks.count)
        }
        .buttonStyle(.bordered)
    }

    private func timeline(_ turn: AgentTurnReport.Turn) -> some View {
        GeometryReader { proxy in
            track
                .contentShape(Rectangle())
                .onTapGesture { point in
                    guard display.report == report else { return }
                    display.inspect(point.x, width: proxy.size.width)
                }
        }
        .frame(height: 52).padding(.horizontal, 6)
        .focusable()
        .onKeyPress(.leftArrow) { move(-1); return .handled }
        .onKeyPress(.rightArrow) { move(1); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Recorded turns by local end time")
        .accessibilityValue(Text(verbatim: detail(turn)))
        .accessibilityHint("Adjust to select a turn.")
        .accessibilityIdentifier("agent.turns.chart")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(1)
            case .decrement: move(-1)
            @unknown default: break
            }
        }
    }

    private var track: some View {
        let state = display
        return Canvas { context, size in
            let middle = size.height / 2
            let axis = CGRect(x: 0, y: middle, width: size.width, height: 1)
            context.fill(Path(axis), with: .color(.secondary.opacity(0.55)))
            for x in [CGFloat.zero, size.width] {
                context.fill(Path(CGRect(x: x, y: middle - 15, width: 1, height: 30)), with: .color(.secondary))
            }
            func draw(_ mark: Display.Mark, selected: Bool) {
                let x = mark.start * size.width, end = mark.end * size.width
                let color = selected ? Color.accentColor : Color.secondary
                let height: CGFloat = selected ? 28 : 18
                let frame = CGRect(x: x, y: middle - height / 2, width: end - x, height: height)
                if frame.width > 0 {
                    context.fill(Path(frame), with: .color(color.opacity(selected ? 0.8 : 0.55)))
                }
                if selected {
                    let cursor = CGRect(x: end - 1, y: middle - 20, width: 2, height: 40)
                    context.fill(Path(cursor), with: .color(.primary))
                }
                let radius: CGFloat = selected ? 5 : 3
                let dot = CGRect(x: end - radius, y: middle - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: dot), with: .color(selected ? .primary : color))
            }
            for i in state.marks.indices where i != state.index { draw(state.marks[i], selected: false) }
            if state.marks.indices.contains(state.index) { draw(state.marks[state.index], selected: true) }
        }
    }
}
