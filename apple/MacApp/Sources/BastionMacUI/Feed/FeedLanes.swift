import BastionKit
import SwiftUI

struct FeedLanes: View {
    private struct Choice: Hashable {
        let date: Date?
    }

    private struct StripID: Hashable {
        let day: Date?
        let report: UUID?
    }

    let days: [WorkspaceFeed.Day]
    @Binding var filter: WorkspaceFeed.Filter
    let look: DashboardLook
    let now: Date
    let reader: ScrollViewProxy
    let show: (DashboardAgent) -> Void
    let openPending: (WorkspaceFeed.Event) -> Void
    let calendar: Calendar
    let report: WorkspaceTurnReport?
    var commits: FeedCommits.Display?
    var inspection: FeedTurnInspection.Source?
    var revision: UUID?
    @State private var picked: Choice?
    @State private var dayVisit = UUID()

    private func select(_ choice: Choice) {
        guard choice != picked else { return }
        dayVisit = UUID()
        picked = choice
    }

    private func source(on day: WorkspaceFeed.Day) -> FeedTurnInspection.Source? {
        guard let inspection, let date = day.id else { return nil }
        var id = inspection.id
        id.laneDay = date
        return .init(id: id, figures: inspection.figures, display: inspection.display,
                     current: { [visit = dayVisit, current = $dayVisit] in
                         current.wrappedValue == visit && inspection.current()
                     })
    }

    var body: some View {
        // Keep a stable child in the outer lazy stack. Otherwise it can
        // retain the old strip when the usage summary appears above it.
        VStack(alignment: .leading, spacing: 12) { content }
    }

    @ViewBuilder private var content: some View {
        if let day = days.first(where: { Choice(date: $0.id) == picked }) ?? days.first {
            dayHeader(day)
                .onChange(of: day.id) { _, date in select(Choice(date: date)) }
            FeedCommitDay(day: day, display: commits, look: look)
            if let date = day.id, let report, let interval = calendar.dateInterval(of: .day, for: date),
               interval.start < Date(timeIntervalSince1970: Double(report.toMs) / 1_000),
               interval.end > Date(timeIntervalSince1970: Double(report.fromMs) / 1_000),
               let totals = report.figures(on: date, calendar: calendar) {
                FeedFigureLine(totals: totals, look: look)
                    .accessibilityIdentifier("feed.usage.day")
            }
            let lanes = day.lanes
            let waits = FeedLaneDay.Waits(on: day.id, in: days, now: now, calendar: calendar, filter: filter)
            if let wait = waits.duration {
                Text("\(ChatRows.duration(wait)) with current approvals pending")
                    .font(look.ui(12, .medium)).monospacedDigit().foregroundStyle(look.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .help("Only current approvals with a verified time are included. Overlaps count once.")
                    .accessibilityIdentifier("feed.wait.day")
            }
            let turns = FeedLaneDay.turnSpans(on: day, in: days, now: now, calendar: calendar)
            FeedStrip(day: day, lanes: lanes, bars: waits.visible(in: lanes), turns: turns, visible: day.events.filter(filter.includes),
                      filter: $filter, look: look, now: now, reader: reader, show: show, openPending: openPending, commits: commits,
                      calendar: calendar, inspection: source(on: day))
                .id(StripID(day: day.id, report: revision))
        }
    }

    private func dayHeader(_ day: WorkspaceFeed.Day) -> some View {
        let choices = FeedLaneDay.choices(days, now: now, calendar: calendar)
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted, calendar: calendar, timeZone: calendar.timeZone)
        let menu = Picker("Day", selection: Binding(get: { Choice(date: day.id) }, set: { select($0) })) {
            ForEach(days) { item in
                Text(item.id?.formatted(style) ?? item.label).tag(Choice(date: item.id))
            }
        }
        .pickerStyle(.menu).controlSize(.small).labelsHidden().fixedSize()
        .accessibilityLabel("Day").accessibilityIdentifier("feed.day")
        let summary = Text(WorkspaceFeed.summary(day.events)).font(look.ui(11)).foregroundStyle(look.soft)
            .monospacedDigit().fixedSize(horizontal: false, vertical: true)
        return ViewThatFits(in: .horizontal) {
            if !choices.isEmpty {
                HStack {
                    HStack(spacing: 0) {
                        ForEach(choices, id: \.date) { choice in
                            let selected = day.id == choice.date
                            Button {
                                if !selected { select(Choice(date: choice.date)) }
                            } label: {
                                Text(choice.title).font(look.ui(12, .medium))
                                    .foregroundStyle(selected ? look.strong : look.soft)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(selected ? look.accentWash : Color.clear, in: RoundedRectangle(cornerRadius: look.innerRadius))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(choice.date.formatted(style))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityIdentifier("feed.day." + choice.title.lowercased())
                        }
                    }
                    if choices.count < days.count { menu }
                    Spacer(minLength: 0)
                    summary
                }
            }
            HStack {
                menu
                Spacer(minLength: 0)
                summary
            }
        }
    }
}

private extension View {
    func laneHeading() -> some View {
        padding(.trailing, 8)
            .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in min(240, width * 0.30) }
    }
}

/// A mark only reveals a row. The explicit links in the list use the panel's live destination checks.
private struct FeedStrip: View {
    typealias Event = WorkspaceFeed.Event
    let day: WorkspaceFeed.Day
    let lanes: [WorkspaceFeed.Lane]
    let bars: [String: Range<UInt64>]
    let turns: [String: Range<UInt64>]
    let visible: [Event]
    @Binding var filter: WorkspaceFeed.Filter
    let look: DashboardLook
    let now: Date
    let reader: ScrollViewProxy
    let show: (DashboardAgent) -> Void
    let openPending: (Event) -> Void
    let commits: FeedCommits.Display?
    let calendar: Calendar
    let inspection: FeedTurnInspection.Source?
    @State private var hovered: (id: String, mark: Bool)?
    @State private var selected: Event?
    @State private var reveal: Event?
    @FocusState private var focusedMark: String?
    @FocusState private var focusedRow: String?

    private var lit: String? { hovered?.id ?? focusedMark ?? focusedRow ?? selected?.id }
    private var tip: String? {
        if let hovered { return hovered.mark ? hovered.id : nil }
        return focusedMark
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            plot.zIndex(1)
            LazyVStack(alignment: .leading, spacing: 2) {
                if visible.isEmpty {
                    Text("Nothing of this kind on this day.").foregroundStyle(look.soft)
                }
                ForEach(visible) { event in row(event).id(event.id) }
            }
        }
        .onChange(of: reveal) { _, event in
            guard let event else { return }
            reveal = nil
            guard visible.contains(event) else { return }
            focusedMark = nil
            focusedRow = nil
            hovered = nil
            selected = event
            reader.scrollTo(event.id, anchor: .center)
        }
        .onChange(of: day.events) { _, events in
            if let selected, !events.contains(selected) { self.selected = nil }
        }
    }

    private var plot: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if let first = day.events.last {
                let axis = FeedLaneAxis(day: day, waits: bars, turns: turns, now: now, calendar: calendar)
                HStack(spacing: 0) {
                    Text("Local time").lineLimit(1).laneHeading()
                    if first.date == nil {
                        Text(first.laneClock(calendar)).frame(maxWidth: .infinity)
                    } else {
                        FeedLaneClock(axis: axis)
                    }
                }
                .font(look.ui(11)).monospacedDigit().foregroundStyle(look.soft)
                ForEach(lanes) { lane in
                    HStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lane.title).font(look.ui(12)).lineLimit(1)
                            if let status = lane.status {
                                HStack(spacing: 4) {
                                    Circle().frame(width: 5, height: 5)
                                    Text(status.word).font(look.ui(11, .medium)).lineLimit(1)
                                }
                                .foregroundStyle(look.tone(status).text)
                            }
                        }
                        .laneHeading().help(lane.caption)
                        .accessibilityElement(children: .ignore).accessibilityLabel(lane.caption)
                        .accessibilityIdentifier(lane.id.map { "feed.lane.chat." + $0 } ?? "feed.lane.workspace")
                        GeometryReader { area in
                            let columns = axis.columns(area.size.width)
                            let marks = lane.marks(from: axis.start, to: axis.end, columns: columns)
                            Rectangle().fill(look.line).frame(height: 1).offset(y: area.size.height / 2)
                            if let id = lane.id, let span = bars[id] {
                                waitBar(span, axis: axis, size: area.size)
                            }
                            durations(lane, axis: axis)
                            ForEach(marks, id: \.column) { mark in
                                if let event = mark.events.first {
                                    button(event, group: mark.events)
                                        .position(x: (CGFloat(mark.column) + 0.5) * area.size.width / CGFloat(columns),
                                                  y: area.size.height / 2)
                                }
                            }
                            if let hot = tip,
                               let item = marks.first(where: { $0.events.count == 1 && $0.events.first?.id == hot }),
                               let event = item.events.first, event.turn != nil {
                                FeedLaneTurnTip(words: event.laneHelp(calendar), look: look)
                                    .offset(y: area.size.height)
                            }
                        }
                    }
                    .frame(height: 42)
                    .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
                    .zIndex(lane.events.contains { $0.id == lit } ? 1 : 0)
                }
            }
        }
        .padding(9)
        .background(look.well, in: RoundedRectangle(cornerRadius: look.innerRadius))
        .overlay(RoundedRectangle(cornerRadius: look.innerRadius).strokeBorder(look.hairline))
    }

    private func durations(_ lane: WorkspaceFeed.Lane, axis: FeedLaneAxis) -> some View {
        let active = lit
        let scope = filter
        let ink = look.soft
        let spans = turns
        return Canvas { context, size in
            if let now = axis.current {
                let x = axis.x(now, width: size.width)
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(ink.opacity(0.45)))
            }
            for event in lane.events {
                guard let span = spans[event.id] else { continue }
                let left = axis.x(span.lowerBound, width: size.width)
                let right = axis.x(span.upperBound, width: size.width)
                let frame = CGRect(x: left, y: size.height / 2 - 7, width: right - left, height: 14)
                let opacity = event.id == active ? 1.0 : scope.includes(event) ? 0.55 : 0.25
                context.fill(Path(roundedRect: frame, cornerRadius: 4), with: .color(ink.opacity(opacity)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func waitBar(_ span: Range<UInt64>, axis: FeedLaneAxis, size: CGSize) -> some View {
        let left = axis.x(span.lowerBound, width: size.width)
        let width = axis.x(span.upperBound, width: size.width) - left
        return RoundedRectangle(cornerRadius: 4)
            .fill(look.amber.opacity(0.14))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(look.amber.opacity(0.6)))
            .frame(width: width, height: 14)
            .position(x: left + width / 2, y: size.height / 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func pick(_ event: Event) {
        guard let next = day.revealing(event, under: filter) else { return }
        filter = next
        reveal = event
    }

    private func highlight(_ id: String, mark: Bool, on: Bool) {
        if on { hovered = (id, mark) }
        else if hovered?.id == id && hovered?.mark == mark { hovered = nil }
    }

    private func button(_ event: Event, group: [Event]) -> some View {
        let active = group.contains { $0.id == lit }
        let title = group.count == 1 ? event.laneHelp(calendar) : "\(group.count) nearby events, choose one to reveal"
        let tone = event.pending ? look.amber : event.filter == .agents ? look.accent : look.body
        return Group {
            if group.count == 1 {
                Button { pick(event) } label: {
                    Image(systemName: event.symbol).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Circle())
                }
            } else {
                Menu {
                    ForEach(group) { item in
                        Button { pick(item) } label: { Text(verbatim: item.laneHelp(calendar)) }
                    }
                } label: {
                    Text("\(group.count)").monospacedDigit().minimumScaleFactor(0.6)
                }
                .menuStyle(.button).menuIndicator(.hidden)
            }
        }
        .buttonStyle(.plain)
        .font(look.ui(11, .medium)).foregroundStyle(tone)
        .frame(width: 23, height: 23)
        .background(look.control, in: Circle())
        .overlay(Circle().strokeBorder(active ? look.strong : look.hairline))
        .opacity(active || group.contains(where: filter.includes) ? 1 : 0.45)
        .focused($focusedMark, equals: event.id)
        .onHover { highlight(event.id, mark: true, on: $0) }
        .help(event.turn != nil && group.count == 1 ? "" : title)
        .accessibilityLabel(title).accessibilityHint("Reveal in activity list")
        .accessibilityIdentifier("feed.mark." + event.id)
    }

    private func row(_ event: Event) -> some View {
        Group {
            if let open = event.commitChanges(in: commits) {
                FeedCommitLink(event: event, calendar: calendar, open: open) { contents(event) }
            } else if event.observed {
                contents(event).modifier(FeedActivityLabel(event: event, calendar: calendar)).focusable()
            } else {
                contents(event).focusable()
            }
        }
        .onHover { highlight(event.id, mark: false, on: $0) }
        .focused($focusedRow, equals: event.id)
    }

    private func contents(_ event: Event) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            entry(event)
            if event.turn != nil, let inspection {
                FeedTurnInspection.row(event, in: inspection, look: look)
            }
        }
        .padding(6)
        .background(lit == event.id ? look.accentWash : Color.clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
    }

    private func chatAction(_ event: Event) -> (@MainActor () -> Void)? {
        if event.turn != nil {
            guard let inspection, inspection.id.allows(event, in: .lanes) else { return nil }
            return inspection.display.chatAction(for: event, current: inspection.current)
        }
        guard let agent = event.agent else { return nil }
        return { show(agent) }
    }

    private func entry(_ event: Event) -> some View {
        HStack(spacing: 8) {
            Text(event.laneClock(calendar)).font(look.mono(11)).foregroundStyle(look.soft).fixedSize()
            Image(systemName: event.symbol).foregroundStyle(event.pending ? look.amber : look.soft)
                .frame(width: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).lineLimit(2)
                if let turn = event.turn {
                    Text(verbatim: event.laneDetail(calendar)).font(look.ui(11)).foregroundStyle(look.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("feed.turn.lane.\(turn.id)")
                } else if !event.detail.isEmpty {
                    Text(event.detail).font(look.ui(11)).foregroundStyle(look.soft)
                }
                if let ask = event.request {
                    Text(ask.age(now: now)).font(look.ui(11)).foregroundStyle(look.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if event.request != nil {
                FeedAnswer(event: event, open: openPending)
            } else if event.commitChanges(in: commits) != nil {
                Image(systemName: "arrow.up.right").foregroundStyle(look.accent).accessibilityHidden(true)
            } else if let open = chatAction(event) {
                Button(action: open) { Image(systemName: "arrow.up.right") }
                    .help("Open chat").accessibilityLabel("Open chat")
                    .accessibilityIdentifier("feed.open." + event.id)
            } else if event.pending && event.filter == .checks {
                Button("Needs you") { openPending(event) }.accessibilityIdentifier("feed.check." + event.id)
            }
        }
        .buttonStyle(.link)
        .help(event.laneHelp(calendar))
    }
}
