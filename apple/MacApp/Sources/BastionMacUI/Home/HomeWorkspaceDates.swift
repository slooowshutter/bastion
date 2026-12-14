import BastionKit
import SwiftUI

extension HomeWorkspace: WorkspaceDatedRow {}
typealias HomeWorkspaceDates = WorkspaceDates<HomeWorkspace>

private typealias M = HomeOverviewMetrics

// The full-size CalendarView day and TimelineView minimum in jarvis/views.tsx.
private enum WorkspaceDateMetrics {
    static let entriesPerDay = 3
    static let dayHeight: CGFloat = 104
    static let timelineWidth: CGFloat = 720
}

struct HomeWorkspaceDateView: View {
    let dates: HomeWorkspaceDates
    let width: CGFloat
    let mode: HomeWorkspaceMode
    let look: DashboardLook
    var verifiedStages = false
    let open: @MainActor (HomeWorkspace) -> Void
    @State private var displayed: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: M.lineGap) {
            if mode == .calendar {
                if let month = dates.month(displayed) {
                    monthView(month)
                } else {
                    Text("This month couldn’t be displayed.")
                }
            } else {
                timeline
            }
        }
        .font(look.ui(M.quietFont))
        .foregroundStyle(look.strong)
    }

    private var calendar: Calendar { dates.calendar }

    private func tone(_ row: HomeWorkspace) -> Color {
        if verifiedStages && row.reportedStage == nil { return look.soft }
        return switch row.statusGroup {
        case .done: look.green
        case .inReview: look.amber
        case .inProgress: look.accent
        case .archived: look.soft
        }
    }

    private func detail(_ row: HomeWorkspace) -> String {
        [row.name, row.project, row.hostName, verifiedStages ? row.reportedStageTitle : row.statusGroup.title]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func monthView(_ month: HomeWorkspaceDates.Month) -> some View {
        let calendar = self.calendar
        let date = Date.FormatStyle(timeZone: calendar.timeZone).month(.wide).year()
        return VStack(alignment: .leading, spacing: M.lineGap) {
            HStack(spacing: M.lineGap) {
                Text(month.start.formatted(date))
                    .font(look.ui(M.nameFont, .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { displayed = calendar.date(byAdding: .month, value: -1, to: month.start) } label: {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("Previous month").accessibilityIdentifier("home.month.previous")
                Button("Today") { displayed = nil }.accessibilityIdentifier("home.month.today")
                Button { displayed = calendar.date(byAdding: .month, value: 1, to: month.start) } label: {
                    Image(systemName: "chevron.right")
                }
                .accessibilityLabel("Next month").accessibilityIdentifier("home.month.next")
            }
            Text("Workspaces by creation date").foregroundStyle(look.soft)
            ScrollView(.horizontal) {
                let count = month.weekdays.count
                let side = max(M.wordsMin / 2, width / CGFloat(count))
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: 0, alignment: .top), count: count), spacing: 0) {
                    ForEach(month.weekdays.indices, id: \.self) { index in
                        Text(month.weekdays[index]).font(look.ui(M.sideFont)).foregroundStyle(look.soft)
                            .padding(.vertical, M.lineGap)
                    }
                    ForEach(month.days, id: \.self) { day in
                        dayCell(day, month: month)
                    }
                }
                .frame(width: side * CGFloat(count))
            }
            missing(month.missing)
        }
    }

    private func dayCell(_ day: Date, month: HomeWorkspaceDates.Month) -> some View {
        let rows = month.workspaces[day] ?? []
        let today = calendar.isDate(day, inSameDayAs: dates.now)
        let current = calendar.isDate(day, equalTo: month.start, toGranularity: .month)
        let date = day.formatted(Date.FormatStyle(timeZone: calendar.timeZone).day().month(.wide).year())
        // Match CalendarView's full-size day. The rest remain available from the menu.
        let first = rows.prefix(WorkspaceDateMetrics.entriesPerDay)
        return VStack(alignment: .leading, spacing: M.sideGap) {
            HStack {
                Spacer()
                Text(String(calendar.component(.day, from: day))).monospacedDigit()
                    .frame(width: M.icon, height: M.icon)
                    .background { if today { Circle().strokeBorder(look.red) } }
                    .accessibilityLabel(today ? "Today, \(date)" : date)
            }
            ForEach(first) { row in
                Button { open(row) } label: {
                    HStack(spacing: M.sideGap) {
                        Circle().fill(tone(row)).frame(width: M.sideGap, height: M.sideGap)
                        Text(row.name).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(detail(row))
                .accessibilityLabel("\(detail(row)), created \(date)")
                .accessibilityIdentifier("home.calendar." + row.id)
            }
            if rows.count > first.count {
                Menu("\(rows.count - first.count) more") {
                    ForEach(rows.dropFirst(first.count)) { row in
                        Button(detail(row)) { open(row) }
                    }
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel("More workspaces created on \(date)")
            }
        }
        .font(look.ui(M.sideFont))
        .padding(M.quietInsetX)
        .frame(minHeight: WorkspaceDateMetrics.dayHeight, maxHeight: .infinity, alignment: .topLeading)
        .background(current ? .clear : look.wash)
        .overlay(Rectangle().strokeBorder(look.line))
    }

    @ViewBuilder private func missing(_ count: Int) -> some View {
        if count > 0 {
            Text("No reliable dates for \(count) \(count == 1 ? "workspace" : "workspaces").")
                .font(look.ui(M.sideFont)).foregroundStyle(look.soft)
        }
    }

    private var timeline: some View {
        let spans = dates.spans
        return VStack(alignment: .leading, spacing: M.lineGap) {
            Text("From creation to last activity").foregroundStyle(look.soft)
            if let range = dates.range(for: spans) {
                ScrollView(.horizontal) {
                    let chart = max(WorkspaceDateMetrics.timelineWidth, width) - M.wordsMin
                    let now = chart * dates.now.timeIntervalSince(range.start) / range.duration
                    VStack(alignment: .leading, spacing: 0) {
                        axis(range, width: chart)
                            .padding(.leading, M.wordsMin)
                        ForEach(spans) { span in
                            interval(span, range: range, width: chart)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        Rectangle().fill(look.red).frame(width: 1).padding(.top, M.icon)
                            .offset(x: M.wordsMin + now).allowsHitTesting(false)
                            .accessibilityLabel("Now")
                    }
                }
            }
            missing(dates.rows.count - spans.count)
        }
    }

    private func axis(_ range: DateInterval, width: CGFloat) -> some View {
        let format = Date.FormatStyle(timeZone: calendar.timeZone).day().month(.abbreviated)
        let days = calendar.dateComponents([.day], from: range.start, to: range.end).day ?? 0
        // Keep labels legible at the current text size without walking every day of a long project.
        let longest = calendar.shortMonthSymbols.map {
            ("\($0) 00" as NSString).size(withAttributes: [.font: look.tokens.font(M.sideFont)]).width
        }.max() ?? M.wordsMin
        let capacity = max(1, Int(width / (longest + M.rowGap)))
        let step = max(1, Int(ceil(Double(days) / Double(capacity))))
        let dates = stride(from: 0, to: days, by: step).compactMap {
            calendar.date(byAdding: .day, value: $0, to: range.start)
        }
        return ZStack(alignment: .leading) {
            ForEach(dates, id: \.self) { date in
                Text(date.formatted(format)).font(look.ui(M.sideFont)).foregroundStyle(look.soft)
                    .offset(x: width * date.timeIntervalSince(range.start) / range.duration)
            }
        }
        .frame(width: width, height: M.icon, alignment: .leading)
        .clipped()
    }

    private func interval(_ span: HomeWorkspaceDates.Span, range: DateInterval, width: CGFloat) -> some View {
        let style = Date.FormatStyle(timeZone: calendar.timeZone).year().month().day().hour().minute()
        let label = "\(detail(span.row)), \(span.start.formatted(style)) to \(span.end.formatted(style))"
        let start = span.start.timeIntervalSince(range.start) / range.duration
        let length = span.end.timeIntervalSince(span.start) / range.duration
        return Button { open(span.row) } label: {
            HStack(spacing: 0) {
                Text(span.row.name).lineLimit(1).truncationMode(.middle)
                    .padding(.trailing, M.rowGap)
                    .frame(width: M.wordsMin, alignment: .leading)
                Capsule().fill(tone(span.row))
                    .frame(width: max(M.sideGap, length * width), height: M.lineGap)
                    .offset(x: start * width)
                    .frame(width: width, alignment: .leading)
            }
            .padding(.vertical, M.lineGap)
            .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier("home.timeline." + span.row.id)
    }
}
