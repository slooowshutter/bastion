import BastionKit
import SwiftUI

struct FeedLanes: View {
    private struct Choice: Hashable {
        let date: Date?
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
    @State private var picked: Choice?

    var body: some View {
        if let day = days.first(where: { Choice(date: $0.id) == picked }) ?? days.first {
            HStack {
                Picker("Day", selection: Binding(get: { Choice(date: day.id) }, set: { picked = $0 })) {
                    ForEach(days) { item in
                        Text(item.label).tag(Choice(date: item.id))
                    }
                }
                .pickerStyle(.menu).controlSize(.small).labelsHidden().fixedSize()
                .accessibilityLabel("Day").accessibilityIdentifier("feed.day")
                Spacer(minLength: 0)
                Text(WorkspaceFeed.summary(day.events)).font(look.ui(11)).foregroundStyle(look.soft)
                    .monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            .onChange(of: day.id) { _, date in picked = Choice(date: date) }
            FeedCommitDay(day: day, display: commits, look: look)
            if let date = day.id, let report, let interval = calendar.dateInterval(of: .day, for: date),
               interval.start < Date(timeIntervalSince1970: Double(report.toMs) / 1_000),
               interval.end > Date(timeIntervalSince1970: Double(report.fromMs) / 1_000),
               let totals = report.figures(on: date, calendar: calendar) {
                FeedFigureLine(totals: totals, look: look)
                    .accessibilityIdentifier("feed.usage.day")
            }
            FeedStrip(day: day, lanes: day.lanes, visible: day.events.filter(filter.includes),
                      filter: $filter, look: look, now: now, reader: reader, show: show, openPending: openPending, commits: commits)
                .id(day.id)
        }
    }
}

private extension WorkspaceFeed.Event {
    var clock: String { date?.formatted(date: .omitted, time: .shortened) ?? "Time unknown" }
    var help: String { [title, detail, clock].filter { !$0.isEmpty }.joined(separator: " · ") }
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
    let visible: [Event]
    @Binding var filter: WorkspaceFeed.Filter
    let look: DashboardLook
    let now: Date
    let reader: ScrollViewProxy
    let show: (DashboardAgent) -> Void
    let openPending: (Event) -> Void
    let commits: FeedCommits.Display?
    @State private var hovered: String?
    @State private var selected: Event?
    @State private var reveal: Event?
    @FocusState private var focusedMark: String?
    @FocusState private var focusedRow: String?

    private var lit: String? { hovered ?? focusedMark ?? focusedRow ?? selected?.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            plot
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
            if let first = day.events.last, let last = day.events.first {
                HStack(spacing: 0) {
                    Text("Local time").lineLimit(1).laneHeading()
                    if first.date == nil || first.ms == last.ms {
                        Text(first.clock).frame(maxWidth: .infinity)
                    } else {
                        Text(first.clock)
                        Spacer(minLength: 0)
                        Text(last.clock)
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
                            let columns = max(1, Int(area.size.width / 26))
                            let marks = lane.marks(from: first.ms, to: last.ms, columns: columns)
                            Rectangle().fill(look.line).frame(height: 1).offset(y: area.size.height / 2)
                            ForEach(marks, id: \.column) { mark in
                                if let event = mark.events.first {
                                    button(event, group: mark.events)
                                        .position(x: (CGFloat(mark.column) + 0.5) * area.size.width / CGFloat(columns),
                                                  y: area.size.height / 2)
                                }
                            }
                        }
                    }
                    .frame(height: 42)
                    .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
                }
            }
        }
        .padding(9)
        .background(look.well, in: RoundedRectangle(cornerRadius: look.innerRadius))
        .overlay(RoundedRectangle(cornerRadius: look.innerRadius).strokeBorder(look.hairline))
    }

    private func pick(_ event: Event) {
        guard let next = day.revealing(event, under: filter) else { return }
        filter = next
        reveal = event
    }

    private func highlight(_ id: String, on: Bool) {
        if on { hovered = id }
        else if hovered == id { hovered = nil }
    }

    private func button(_ event: Event, group: [Event]) -> some View {
        let active = group.contains { $0.id == lit }
        let title = group.count == 1 ? event.help : "\(group.count) nearby events, choose one to reveal"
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
                        Button { pick(item) } label: { Text(verbatim: item.help) }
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
        .onHover { highlight(event.id, on: $0) }
        .help(title).accessibilityLabel(title).accessibilityHint("Reveal in activity list")
        .accessibilityIdentifier("feed.mark." + event.id)
    }

    private func row(_ event: Event) -> some View {
        HStack(spacing: 8) {
            Text(event.clock).font(look.mono(11)).foregroundStyle(look.soft).fixedSize()
            Image(systemName: event.symbol).foregroundStyle(event.pending ? look.amber : look.soft)
                .frame(width: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).lineLimit(2)
                if !event.detail.isEmpty { Text(event.detail).font(look.ui(11)).foregroundStyle(look.soft) }
                if let ask = event.request {
                    Text(ask.age(now: now)).font(look.ui(11)).foregroundStyle(look.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if event.request != nil {
                FeedAnswer(event: event, open: openPending)
            } else if event.commit, let open = commits?.changes {
                FeedCommitLink(event: event, open: open)
            } else if let agent = event.agent {
                Button { show(agent) } label: { Image(systemName: "arrow.up.right") }
                    .help("Open chat").accessibilityLabel("Open chat")
                    .accessibilityIdentifier("feed.open." + event.id)
            } else if event.pending && event.filter == .checks {
                Button("Needs you") { openPending(event) }.accessibilityIdentifier("feed.check." + event.id)
            }
        }
        .buttonStyle(.link)
        .padding(6)
        .background(lit == event.id ? look.accentWash : Color.clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .onHover { highlight(event.id, on: $0) }
        .focusable().focused($focusedRow, equals: event.id)
        .help(event.help)
    }
}
