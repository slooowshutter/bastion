import BastionKit
import SwiftUI

extension DataResultProfile.Column {
    func number(_ cell: BNDataCell) -> Double? {
        // Postgres simple-query columns have no type. Apply the same strict
        // decimal grammar to their text without coercing declared text columns.
        guard DataCellPresentation.numeric(cell, type: type.isEmpty ? "numeric" : type),
              let value = Double(cell.text), value.isFinite else { return nil }
        if value == 0 {
            let mantissa = cell.text.prefix { $0 != "E" && $0 != "e" }
            if mantissa.contains(where: { $0.isNumber && $0 != "0" }) { return nil }
        }
        return value
    }
}

/// Everything retained after the worker returns is a position, a count or a display choice.
struct DataResultChart: Sendable {
    enum Mode: Equatable, Sendable {
        case line, bars, scatter(Int)
    }

    struct Point: Sendable {
        let row: Int
        let x: Double
        let y: Double

        func follows(_ earlier: Point) -> Bool { row == earlier.row + 1 }
    }

    let mode: Mode
    let points: [Point]
    let zero: Double?
    let across: [Int]
    let loaded: Int
    let partial: Bool
    let column: Int

    init(_ result: BNDataResult, column: Int, mode: Mode) throws {
        try DataResultProfile.check(result, column: column)
        let y = DataResultProfile.Column(result, at: column)
        var samples: [(row: Int, value: Double)] = []
        for (index, row) in result.rows.enumerated() {
            try Task.checkCancellation()
            if case .value(let cell) = y.reading(row), let value = y.number(cell) {
                samples.append((index, value))
            }
        }
        guard let low = samples.map({ $0.value }).min(), let high = samples.map({ $0.value }).max()
        else { throw DataResultProfile.Failure.invalid }

        // A scatter axis must be complete even where the plotted column has gaps.
        // The shortest row bounds this scan by the cells actually supplied.
        let width = min(result.columns.count, result.rows.map(\.cells.count).min() ?? 0)
        var choices: [Int] = []
        var x: [Double] = []
        for candidate in 0..<width where candidate != column {
            try Task.checkCancellation()
            let field = DataResultProfile.Column(result, at: candidate)
            guard !field.hidden else { continue }
            var values: [Double] = []
            for row in result.rows {
                try Task.checkCancellation()
                guard case .value(let cell) = field.reading(row), let value = field.number(cell) else { break }
                values.append(value)
            }
            guard values.count == result.rows.count else { continue }
            choices.append(candidate)
            if mode == .scatter(candidate) { x = values }
        }
        if case .scatter = mode, x.isEmpty { throw DataResultProfile.Failure.invalid }

        let xScale = Scale(low: x.min() ?? 0, high: x.max() ?? 0)
        let yScale = mode == .bars ? Scale(low: min(0, low), high: max(0, high)) : Scale(low: low, high: high)
        self.mode = mode
        self.column = column
        loaded = result.rows.count
        partial = result.more
        across = choices
        zero = yScale.low <= 0 && yScale.high >= 0 ? yScale.unit(0) : nil
        points = samples.map { sample in
            let position = (Double(sample.row) + 0.5) / Double(result.rows.count)
            return Point(row: sample.row, x: x.isEmpty ? position : xScale.unit(x[sample.row]), y: yScale.unit(sample.value))
        }
    }

    private struct Scale {
        let low: Double
        let high: Double

        func unit(_ value: Double) -> Double {
            guard high > low else { return 0.5 }
            if (high - low).isFinite { return (value - low) / (high - low) }
            // Opposite finite extremes can overflow only when subtracted.
            return (value / 2 - low / 2) / (high / 2 - low / 2)
        }
    }

    var summary: String {
        let axes: String
        switch mode {
        case .line: axes = "Line by row"
        case .bars: axes = "Bars by row"
        case .scatter(let index): axes = "Scatter · X column \(index + 1)"
        }
        let scope = partial ? " · Partial result, total unknown" : ""
        return "\(axes) · Y column \(column + 1) · \(loaded) loaded · \(points.count) plotted · \(loaded - points.count) omitted\(scope)"
    }

    func detail(_ index: Int) -> String {
        guard points.indices.contains(index) else { return "" }
        let point = points[index]
        let y = point.y.formatted(.percent.precision(.fractionLength(0)))
        var detail = "Row \(point.row + 1) · Y \(y) up the plot"
        if case .scatter = mode {
            detail += " · X \(point.x.formatted(.percent.precision(.fractionLength(0)))) across"
        }
        return detail
    }
}

struct DataResultChartView: View {
    let model: DataModel
    let request: DataResultProfile.Request
    let generation: Int
    let current: () -> Bool
    let close: () -> Void
    @State private var mode = DataResultChart.Mode.line
    @State private var chart: DataResultChart?
    @State private var failed = false
    @State private var selected = 0
    @FocusState private var focused: Bool

    var body: some View {
        let choice = mode
        VStack(alignment: .leading, spacing: 4) {
            if let chart, chart.mode == choice {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        Button("Line") { choose(.line) }.disabled(choice == .line)
                            .accessibilityIdentifier("data.chart.line")
                        Button("Bars") { choose(.bars) }.disabled(choice == .bars)
                            .accessibilityIdentifier("data.chart.bars")
                        Menu("Scatter") {
                            ForEach(chart.across, id: \.self) { column in
                                Button("X column \(column + 1)") { choose(.scatter(column)) }
                            }
                        }
                        .fixedSize()
                        .disabled(chart.across.isEmpty)
                        .accessibilityIdentifier("data.chart.scatter")
                        if chart.across.isEmpty {
                            Text("Scatter needs a second complete numeric column.").foregroundStyle(DataLook.soft)
                        }
                        Text(verbatim: chart.summary)
                    }
                    .controlSize(.small)
                }
                plot(chart)
                Text(verbatim: chart.detail(selected)).foregroundStyle(DataLook.soft)
            } else if failed {
                Text("The loaded column has no complete numbers to chart.").foregroundStyle(DataLook.amber)
            } else {
                Text("Checking numeric columns…")
            }
        }
        .task(id: choice) {
            do {
                let reading = try await request.chart(model, generation: generation, mode: choice) {
                    current() && mode == choice
                }
                guard !Task.isCancelled, current(), mode == choice else { return }
                selected = 0
                chart = reading
            } catch is CancellationError {
                return
            } catch DataResultProfile.Failure.changed {
                if !Task.isCancelled, mode == choice { close() }
            } catch {
                if !Task.isCancelled, mode == choice { failed = true }
            }
        }
    }

    private func choose(_ choice: DataResultChart.Mode) {
        guard current(), chart?.mode == mode, choice != mode else { return }
        failed = false
        chart = nil
        mode = choice
    }

    private func plot(_ chart: DataResultChart) -> some View {
        let accent = Color(Theme.style.accent)
        let rule = DataLook.mute
        return GeometryReader { proxy in
            let radius: CGFloat = 4
            let width = max(0, proxy.size.width - radius * 2)
            let height = max(0, proxy.size.height - radius * 2)
            let positions = chart.points.map {
                CGPoint(x: radius + CGFloat($0.x) * width, y: radius + CGFloat(1 - $0.y) * height)
            }
            let baseline = chart.zero.map { radius + CGFloat(1 - $0) * height }
            Canvas { context, size in
                if let baseline {
                    var rulePath = Path()
                    rulePath.move(to: CGPoint(x: 0, y: baseline))
                    rulePath.addLine(to: CGPoint(x: size.width, y: baseline))
                    context.stroke(rulePath, with: .color(rule))
                }
                var marks = Path()
                let bar = width / CGFloat(chart.loaded) * 0.75
                for (index, point) in positions.enumerated() {
                    if chart.mode == .bars, let baseline, point.y != baseline {
                        marks.addRect(CGRect(x: point.x - bar / 2, y: min(baseline, point.y),
                                             width: bar, height: abs(baseline - point.y)))
                    } else {
                        marks.addEllipse(in: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4))
                    }
                    if chart.mode == .line, index > 0, chart.points[index].follows(chart.points[index - 1]) {
                        var segment = Path()
                        segment.move(to: positions[index - 1])
                        segment.addLine(to: point)
                        context.stroke(segment, with: .color(accent))
                    }
                }
                context.fill(marks, with: .color(accent))
                if positions.indices.contains(selected) {
                    let point = positions[selected]
                    let ring = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
                    context.stroke(Path(ellipseIn: ring), with: .color(rule), lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard case .active(let location) = phase, current(), chart.mode == mode else { return }
                func distance(_ position: CGPoint) -> CGFloat {
                    if case .scatter = chart.mode { return hypot(position.x - location.x, position.y - location.y) }
                    return abs(position.x - location.x)
                }
                if let index = positions.indices.min(by: { distance(positions[$0]) < distance(positions[$1]) }) {
                    selected = index
                }
            }
        }
        .frame(height: DataLook.row * 2)
        .background(DataLook.work)
        .contentShape(Rectangle())
        .focusable()
        .focused($focused)
        .onTapGesture { if current() { focused = true } }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            guard key.modifiers.isEmpty, focused, current(), chart.mode == mode else { return .ignored }
            move(key.key == .rightArrow ? 1 : -1, in: chart)
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: chart.summary))
        .accessibilityValue(Text(verbatim: chart.detail(selected)))
        .accessibilityHint("Use the left and right arrows to move through plotted rows.")
        .accessibilityIdentifier("data.chart.plot")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(1, in: chart)
            case .decrement: move(-1, in: chart)
            @unknown default: break
            }
        }
    }

    private func move(_ step: Int, in chart: DataResultChart) {
        guard current(), chart.mode == mode, chart.points.indices.contains(selected + step) else { return }
        selected += step
    }
}
