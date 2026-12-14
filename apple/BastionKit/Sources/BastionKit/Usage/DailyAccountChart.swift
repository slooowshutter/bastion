import Foundation
import SwiftUI

struct DailyAccountChartState {
    typealias Day = DailyAccountSpend.Day
    let report: DailyAccountSpend
    let days: [Day]
    let accounts: [String]
    let totals: [String: Double]
    let peak: Double
    private(set) var index: Int
    private(set) var account: String?

    init(_ report: DailyAccountSpend) {
        self.report = report
        var sums: [String: Double] = [:]
        days = report.days.compactMap { day in
            guard day.totalUSD.isFinite, day.totalUSD > 0 else { return nil }
            let parts = day.parts.filter { $0.usd.isFinite && $0.usd > 0 }
            guard !parts.isEmpty else { return nil }
            for part in parts { sums[part.account, default: 0] += part.usd }
            return Day(key: day.key, totalUSD: day.totalUSD, parts: parts)
        }
        totals = sums
        accounts = report.accounts.filter { sums[$0] != nil }
        peak = days.map(\.totalUSD).max() ?? 0
        index = days.indices.last ?? 0
    }

    var day: Day? { days.indices.contains(index) ? days[index] : nil }

    var offset: String {
        let minutes = report.offsetMinutes
        let sign = minutes < 0 ? "-" : "+"
        return "UTC\(sign)" + String(format: "%02ld:%02ld", minutes.magnitude / 60, minutes.magnitude % 60)
    }

    mutating func move(_ step: Int) {
        let next = index + step
        if days.indices.contains(next) { index = next }
    }

    mutating func inspect(_ x: CGFloat, width: CGFloat) {
        guard width.isFinite, width > 0, x.isFinite, !days.isEmpty else { return }
        let fraction = min(1, max(0, x / width))
        index = min(days.count - 1, Int(fraction * CGFloat(days.count)))
    }

    mutating func toggle(_ name: String) {
        guard totals[name] != nil else { return }
        account = account == name ? nil : name
    }

    /// Keep a label's color across changes of day or range. The selection
    /// outline and named breakdown also work when colors coincide.
    static func color(_ name: String) -> Color {
        let palette: [Color] = [.blue, .orange, .teal, .purple, .pink, .indigo, .green]
        return palette[name.utf8.reduce(0) { ($0 + Int($1)) % palette.count }]
    }

    struct Slice {
        let account: String
        let lower: Double
        let upper: Double
    }

    func slices(_ day: Day) -> [Slice] {
        guard peak > 0 else { return [] }
        var sum = 0.0
        return day.parts.map { part in
            let lower = sum / peak
            sum += part.usd
            return Slice(account: part.account, lower: lower, upper: min(1, sum / peak))
        }
    }

    static func detail(_ day: Day) -> String {
        let head = "\(day.key), \(WorkspaceSpend.dollars(day.totalUSD)) reported"
        return ([head] + day.parts.map { "\($0.account), \(WorkspaceSpend.dollars($0.usd))" }).joined(separator: ". ")
    }
}

/// Reported amounts only. A missing day is never drawn as a day of free work.
public struct DailyAccountChart: View {
    private typealias Display = DailyAccountChartState
    private let report: DailyAccountSpend
    @State private var display: DailyAccountChartState
    @ScaledMetric(relativeTo: .caption2) private var labelHeight: CGFloat = 16

    public init(report: DailyAccountSpend) {
        self.report = report
        _display = State(initialValue: Display(report))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if display.report == report {
                if let day = display.day {
                    VStack(alignment: .leading, spacing: 2) {
                        amount(report.totalUSD).font(.title2.weight(.semibold))
                        Text("Reported by agents in USD").font(.subheadline)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("usage.daily.total")
                    legend
                    graph
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Reported cost by day")
                        .accessibilityValue(Text(verbatim: Display.detail(day)))
                        .accessibilityHint("Adjust to select a reported day.")
                        .accessibilityIdentifier("usage.daily.chart")
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: move(1)
                            case .decrement: move(-1)
                            @unknown default: break
                            }
                        }
                    detail(day)
                } else {
                    Text("No positive costs reported").accessibilityIdentifier("usage.daily.empty")
                }
                Text(verbatim: "Fixed offset \(display.offset). Only days and accounts with positive reported costs are shown. Actual charges may differ.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        .onChange(of: report) { _, value in display = Display(value) }
    }

    private func move(_ step: Int) {
        guard display.report == report else { return }
        display.move(step)
    }

    private func amount(_ usd: Double) -> some View {
        let value = WorkspaceSpend.dollars(usd)
        return ViewThatFits(in: .horizontal) {
            Text(verbatim: value).fixedSize()
            Text(verbatim: String(format: "$%.3g", usd))
        }
        .monospacedDigit().accessibilityLabel(Text(verbatim: value))
    }

    private func part(_ name: String, _ cost: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(Display.color(name))
                .frame(width: 10, height: 10).accessibilityHidden(true)
            Text(verbatim: name).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            amount(cost).layoutPriority(1)
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(display.accounts.indices, id: \.self) { i in
                let name = display.accounts[i]
                let selected = display.account == name
                if let cost = display.totals[name] {
                    Button {
                        guard display.report == report else { return }
                        display.toggle(name)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? Color.accentColor : .secondary)
                                .accessibilityHidden(true)
                            part(name, cost)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "\(name), \(WorkspaceSpend.dollars(cost)) reported"))
                    .accessibilityHint(selected ? "Show all accounts." : "Highlight this account in every bar.")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("usage.daily.legend.\(i)")
                }
            }
        }
        .font(.subheadline)
    }

    private func detail(_ day: DailyAccountSpend.Day) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button { move(-1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Previous reported day").accessibilityIdentifier("usage.daily.previous")
                    .disabled(display.index == 0)
                Spacer(minLength: 0)
                VStack(spacing: 2) {
                    Text(verbatim: day.key).monospacedDigit()
                    amount(day.totalUSD).fontWeight(.semibold)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("usage.daily.detail")
                Spacer(minLength: 0)
                Button { move(1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Next reported day").accessibilityIdentifier("usage.daily.next")
                    .disabled(display.index == display.days.count - 1)
            }
            .buttonStyle(.bordered)
            Divider()
            ForEach(day.parts, id: \.account) { item in
                part(item.account, item.usd)
                    .fontWeight(display.account == item.account ? .semibold : .regular)
                    .accessibilityElement(children: .combine)
            }
        }
        .font(.footnote).padding(10)
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.35), lineWidth: 1))
    }

    private var graph: some View {
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .trailing, spacing: 0) {
                tick(display.peak)
                Spacer(minLength: 0)
                if display.peak / 2 > 0 {
                    tick(display.peak / 2)
                    Spacer(minLength: 0)
                }
                Text("$0").frame(height: labelHeight)
            }
            .frame(height: 150 + labelHeight)
            VStack(spacing: 4) {
                GeometryReader { proxy in
                    bars
                        .contentShape(Rectangle())
                        .onTapGesture { point in inspect(point.x, width: proxy.size.width) }
                        #if os(macOS)
                        .onContinuousHover { phase in
                            if case .active(let point) = phase { inspect(point.x, width: proxy.size.width) }
                        }
                        #endif
                }
                .frame(height: 150).padding(.top, labelHeight / 2)
                dates
            }
        }
        .font(.caption2).foregroundStyle(.secondary)
        .focusable()
        .onKeyPress(.leftArrow) { move(-1); return .handled }
        .onKeyPress(.rightArrow) { move(1); return .handled }
    }

    private func tick(_ value: Double) -> some View {
        Text(verbatim: String(format: "$%.3g", value))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            .frame(height: labelHeight)
    }

    private func inspect(_ x: CGFloat, width: CGFloat) {
        guard display.report == report else { return }
        display.inspect(x, width: width)
    }

    private var dates: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(display.days, id: \.key) { day in
                    Text(verbatim: String(day.key.suffix(5)))
                        .fixedSize().padding(.horizontal, 2).frame(maxWidth: .infinity)
                }
            }
            if let first = display.days.first, let last = display.days.last {
                HStack {
                    Text(verbatim: String(first.key.suffix(5)))
                    Spacer(minLength: 0)
                    Text(verbatim: String(last.key.suffix(5)))
                }
            }
        }
        .monospacedDigit()
    }

    private var bars: some View {
        let state = display
        return Canvas { context, size in
            let step = size.width / CGFloat(state.days.count)
            let width = min(56, step * 0.7)
            for y in [0, size.height / 2, size.height] {
                var rule = Path()
                rule.move(to: CGPoint(x: 0, y: y))
                rule.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(rule, with: .color(.secondary.opacity(0.35)), lineWidth: 1)
            }
            for (i, day) in state.days.enumerated() {
                let x = step * (CGFloat(i) + 0.5) - width / 2
                for piece in state.slices(day) {
                    let rect = CGRect(x: x, y: (1 - piece.upper) * size.height,
                                      width: width, height: (piece.upper - piece.lower) * size.height)
                    let highlighted = state.account == piece.account
                    let opacity = state.account == nil || highlighted ? 1.0 : 0.25
                    context.fill(Path(rect), with: .color(Display.color(piece.account).opacity(opacity)))
                    if highlighted { context.stroke(Path(rect), with: .color(.primary), lineWidth: 1) }
                }
                if i == state.index {
                    let frame = CGRect(x: x - 2, y: 1, width: width + 4, height: size.height - 2)
                    context.stroke(Path(roundedRect: frame, cornerRadius: 4), with: .color(.primary), lineWidth: 1.5)
                }
            }
        }
    }
}
