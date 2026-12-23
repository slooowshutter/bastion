import SwiftUI

@MainActor extension WorkspaceFeed.Event {
    func laneClock(_ calendar: Calendar) -> String {
        let style = Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone)
        return date?.formatted(style) ?? "Time unknown"
    }

    func laneDetail(_ calendar: Calendar) -> String {
        guard let turn, date != nil else { return detail }
        return (["Recorded turn"] + FeedTurnDetail.details(turn, calendar: calendar)).joined(separator: " · ")
    }

    func laneHelp(_ calendar: Calendar) -> String {
        if turn != nil, date != nil { return title + " · " + laneDetail(calendar) }
        return [title, detail, laneClock(calendar)].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Keep the pointer over the same mark while its details appear.
struct FeedLaneTurnTip: View {
    let words: String
    let look: DashboardLook

    var body: some View {
        Text(verbatim: words)
            .font(look.ui(11)).monospacedDigit().foregroundStyle(look.strong)
            .fixedSize(horizontal: false, vertical: true)
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(look.card)
            .overlay(Rectangle().strokeBorder(look.hairlineStrong))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Marks use bucket centers, while durations keep their exact endpoints on the same scale.
struct FeedLaneAxis {
    let start: UInt64
    let end: UInt64
    let current: UInt64?
    let calendar: Calendar

    @MainActor init(day: WorkspaceFeed.Day, waits: [String: Range<UInt64>], turns: [String: Range<UInt64>],
                    now: Date, calendar: Calendar) {
        self.calendar = calendar
        let current = day.id == calendar.startOfDay(for: now) ? WorkspaceStages.ms(now) : nil
        self.current = current
        let earliest = min(waits.values.map(\.lowerBound).min() ?? .max, turns.values.map(\.lowerBound).min() ?? .max)
        start = min(day.events.last?.ms ?? 0, earliest, current ?? .max)
        end = max(day.events.first?.ms ?? 0, waits.values.map(\.upperBound).max() ?? 0, current ?? 0)
    }

    func columns(_ width: CGFloat) -> Int { max(1, Int(width / 26)) }

    func x(_ instant: UInt64, width: CGFloat) -> CGFloat {
        guard end > start else { return width / 2 }
        let count = columns(width)
        let inset = count > 1 ? width / CGFloat(count) / 2 : 0
        let elapsed = min(end, max(start, instant)) - start
        return inset + CGFloat(elapsed) / CGFloat(end - start) * (width - 2 * inset)
    }

    private func date(_ ms: UInt64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1_000) }

    func label(_ ms: UInt64) -> String {
        let time = date(ms)
        let style = Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone)
        let clock = time.formatted(style)
        let zone = calendar.timeZone
        guard zone.secondsFromGMT(for: date(start)) != zone.secondsFromGMT(for: date(end)),
              let suffix = zone.abbreviation(for: time) else { return clock }
        return clock + " " + suffix
    }

    /// Round in local time. Walking elapsed instants preserves both occurrences
    /// of a repeated hour and skips the one missing in spring.
    func ticks(slots: Int) -> [UInt64] {
        guard slots > 0, start < end else { return [] }
        let step = date(end).timeIntervalSince(date(start)) / Double(slots)
        let unit: Calendar.Component = step >= (calendar.dateInterval(of: .hour, for: date(start))?.duration ?? .infinity)
            ? .hour : .minute
        var result = [UInt64]()
        for index in 0...slots {
            let at = date(start).addingTimeInterval(Double(index) * step)
            guard let tick = calendar.dateInterval(of: unit, for: at)?.start,
                  let ms = UInt64(exactly: (tick.timeIntervalSince1970 * 1_000).rounded()),
                  ms >= start, ms <= end, result.last != ms else { continue }
            result.append(ms)
        }
        return result
    }
}

struct FeedLaneClock: View {
    let axis: FeedLaneAxis

    var body: some View {
        let first = axis.label(axis.start)
        let last = axis.current == axis.end ? "Now" : axis.label(axis.end)
        Text(verbatim: first).lineLimit(1).opacity(0).frame(maxWidth: .infinity)
            .overlay {
                Canvas { context, size in
                    let bounds = CGSize(width: CGFloat.greatestFiniteMagnitude, height: size.height)
                    let sample = context.resolve(Text(verbatim: first + "  ")).measure(in: bounds)
                    guard sample.width > 0 else { return }
                    let slots = Int(size.width / sample.width)
                    var right = size.width
                    func draw(_ label: String, at instant: UInt64) {
                        let text = context.resolve(Text(verbatim: label))
                        let width = text.measure(in: bounds).width
                        let center = axis.x(instant, width: size.width)
                        let x = max(0, min(size.width - width, center - width / 2))
                        guard x + width <= right else { return }
                        context.draw(text, at: CGPoint(x: x, y: size.height / 2), anchor: .leading)
                        right = x - 8
                    }
                    if let current = axis.current { draw("Now", at: current) }
                    for tick in axis.ticks(slots: slots).reversed() { draw(axis.label(tick), at: tick) }
                    if right == size.width { draw(first, at: axis.start) }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(first) – \(last)"))
            .accessibilityIdentifier("feed.lane.clock")
    }
}
