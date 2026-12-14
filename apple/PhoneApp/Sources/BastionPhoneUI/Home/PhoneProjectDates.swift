import BastionKit
import SwiftUI

extension PhoneDrawerRow: WorkspaceDatedRow {
    var createdMs: UInt64? { UInt64(exactly: workspace.created) }
    var touchedMs: UInt64? { chats.map(\.activeMs).max() }
}

private typealias Dates = WorkspaceDates<PhoneDrawerRow>
private typealias H = PhoneTheme.Home

struct PhoneProjectMonth: View {
    @Binding var displayed: Date?
    let now: Date
    @Environment(\.timeZone) private var zone

    var body: some View {
        let calendar = Dates(timeZone: zone, nowMs: UInt64(max(0, now.timeIntervalSince1970 * 1000)), rows: []).calendar
        let month = calendar.dateInterval(of: .month, for: displayed ?? now)?.start ?? now
        VStack(alignment: .leading) {
            Text(month.formatted(Date.FormatStyle(timeZone: zone).month(.wide).year()))
                .font(.headline).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("projects.calendar.month")
            HStack {
                Button {
                    displayed = calendar.date(byAdding: .month, value: -1, to: month)
                } label: { arrow("chevron.left") }
                .accessibilityLabel("Previous month")
                .accessibilityIdentifier("projects.calendar.previous")
                Spacer()
                Button("Today") { displayed = nil }
                    .accessibilityIdentifier("projects.calendar.today")
                Spacer()
                Button {
                    displayed = calendar.date(byAdding: .month, value: 1, to: month)
                } label: { arrow("chevron.right") }
                .accessibilityLabel("Next month")
                .accessibilityIdentifier("projects.calendar.next")
            }
            .buttonStyle(.borderless)
        }
    }

    private func arrow(_ name: String) -> some View {
        Image(systemName: name).frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap).contentShape(Rectangle())
    }
}

struct PhoneProjectCalendar<Content: View>: View {
    let dates: WorkspaceDates<PhoneDrawerRow>
    let displayed: Date?
    let item: (PhoneDrawerRow) -> Content
    @State private var selected: Date?
    @ScaledMetric(relativeTo: .caption) private var cellWidth = PhoneTheme.Metric.tap

    var body: some View {
        if let month = dates.month(displayed) {
            let days = month.days.filter { month.workspaces[$0] != nil }
            let chosen = selected.flatMap { days.contains($0) ? $0 : nil }
            VStack(alignment: .leading, spacing: H.gap) {
                Text("Created by day").font(.subheadline.weight(.medium))
                // A lazy grid inside a self-sizing List row can oscillate
                // between estimated and measured heights. Size whole weeks.
                ScrollView(.horizontal) {
                    Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                        GridRow {
                            ForEach(month.weekdays.indices, id: \.self) { index in
                                Text(month.weekdays[index]).font(.caption).foregroundStyle(.secondary)
                                    .frame(width: cellWidth)
                            }
                        }
                        ForEach(Array(stride(from: 0, to: month.days.count, by: month.weekdays.count)), id: \.self) { start in
                            GridRow {
                                ForEach(month.days[start...].prefix(month.weekdays.count), id: \.self) { day in
                                    cell(day, month, chosen == day).frame(width: cellWidth)
                                }
                            }
                        }
                    }
                    .fixedSize()
                }
                .fixedSize(horizontal: false, vertical: true)
                if chosen != nil {
                    Button("Show all days") { selected = nil }.buttonStyle(.borderless)
                } else if days.isEmpty {
                    Text("No recorded creations on these dates.").foregroundStyle(.secondary)
                }
            }
            .onChange(of: displayed) { selected = nil }
            // Counts keep the grid legible. The list includes every item,
            // even when many workspaces share one day.
            ForEach(chosen.map { [$0] } ?? days, id: \.self) { day in
                Text(label(day)).font(.subheadline.weight(.medium)).accessibilityAddTraits(.isHeader)
                ForEach(month.workspaces[day] ?? []) { item($0) }
            }
            if !month.undated.isEmpty {
                Text("Creation date unavailable").font(.subheadline.weight(.medium)).accessibilityAddTraits(.isHeader)
                ForEach(month.undated) { item($0) }
            }
        } else {
            Text("Calendar unavailable").foregroundStyle(.secondary)
            ForEach(dates.rows) { item($0) }
        }
    }

    private func label(_ day: Date) -> String {
        day.formatted(Date.FormatStyle(timeZone: dates.calendar.timeZone).day().month(.wide).year())
    }

    private func cell(_ day: Date, _ month: Dates.Month, _ chosen: Bool) -> some View {
        let count = month.workspaces[day]?.count ?? 0
        let today = dates.calendar.isDate(day, inSameDayAs: dates.now)
        let current = dates.calendar.isDate(day, equalTo: month.start, toGranularity: .month)
        let total = count == 1 ? "1 workspace" : "\(count) workspaces"
        return Button {
            selected = chosen ? nil : day
        } label: {
            VStack(spacing: 0) {
                Text(String(dates.calendar.component(.day, from: day)))
                    .font(.subheadline.weight(today ? .bold : .regular)).monospacedDigit()
                    .foregroundStyle(today ? Color.red : (current ? .primary : .secondary))
                Text(count > 0 ? String(count) : " ")
                    .font(.caption.bold()).foregroundStyle(Color.accentColor)
            }
            .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap)
            .background(chosen ? PhoneTheme.Color.accentSoft : .clear, in: RoundedRectangle(cornerRadius: PhoneTheme.Drawer.rowRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(count == 0)
        .accessibilityLabel((today ? "Today, " : "") + label(day) + ", " + total)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

extension PhoneProjectRows {
    @ViewBuilder func timeline(_ dates: WorkspaceDates<PhoneDrawerRow>) -> some View {
        let spans = dates.spans
        let known = Set(spans.map(\.id))
        let unknown = rows.filter { !known.contains($0.id) }
        if let range = dates.range(for: spans) {
            let stamp = Date.FormatStyle(timeZone: dates.calendar.timeZone).day().month(.abbreviated).year()
            VStack(alignment: .leading) {
                Text("Created to last chat activity").font(.subheadline.weight(.medium))
                HStack {
                    Text(range.start.formatted(stamp))
                    Spacer()
                    Text("Now").foregroundStyle(.red)
                    Text(dates.now.formatted(stamp))
                }
                .font(.caption)
            }
            ForEach(spans) { span in
                workspace(span.row) {
                    VStack(alignment: .leading) {
                        summary(span.row)
                        let time = stamp.hour().minute()
                        Text("\(span.start.formatted(time)) – \(span.end.formatted(time))")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        GeometryReader { proxy in
                            let scale = proxy.size.width / range.duration
                            let start = span.start.timeIntervalSince(range.start) * scale
                            let width = span.end.timeIntervalSince(span.start) * scale
                            ZStack(alignment: .leading) {
                                Capsule().fill(.quaternary)
                                Capsule().fill(Color.accentColor).frame(width: max(PhoneTheme.Metric.hairline, width)).offset(x: start)
                                Rectangle().fill(.red).frame(width: PhoneTheme.Metric.hairline)
                                    .offset(x: dates.now.timeIntervalSince(range.start) * scale)
                            }
                        }
                        .frame(height: H.gap)
                        .accessibilityHidden(true)
                    }
                }
            }
        }
        if !unknown.isEmpty {
            Text("Creation or chat activity date unavailable").font(.subheadline.weight(.medium)).accessibilityAddTraits(.isHeader)
            ForEach(unknown) { row in workspace(row) { summary(row) } }
        }
    }
}
