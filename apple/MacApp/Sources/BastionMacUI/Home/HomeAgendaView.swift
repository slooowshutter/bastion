import AppKit
import BastionKit
import EventKit
import SwiftUI

private typealias M = HomeOverviewMetrics

struct HomeAgendaView: View {
    @ObservedObject var model: DashboardModel
    var only: HomeSource? = nil
    var revision: UUID? = nil
    @ObservedObject private var access = HomeAccess.shared
    @State private var refresh = UUID()

    var body: some View {
        let sources = HomeSource.allCases.filter { (only == nil || only == $0) && (model.isFixture || access.enabled.contains($0)) }
        VStack(alignment: .leading, spacing: Quiet.on ? QuietHomeMetrics.partGap : M.partGap) {
            if sources.isEmpty {
                VStack(alignment: .leading, spacing: M.subTop) {
                    HomeOverviewHead(title: "Your day", count: nil, button: ("Connect apps…", "home.agenda.connect", settings)) { EmptyView() }
                    Text("Add replies from Mail, Calendar events and Reminders to Home.")
                        .font(model.look.tokens.ui(M.subFont))
                        .foregroundStyle(Color(model.look.tokens.soft))
                        .padding(.horizontal, Quiet.on ? QuietHomeMetrics.inset : 0)
                }
            }
            ForEach(sources) { source in
                HomeAgendaSection(model: model, source: source, classifier: source == .mail ? access.classifier : .rules,
                                  revision: refresh, first: only == nil && source == sources.first, refresh: { refresh = UUID() }, settings: settings)
            }
        }
        .notionTokens(model.look.tokens)
        .onChange(of: revision) { refresh = UUID() }
        .onChange(of: model.forward) { refresh = UUID() }
        .onChange(of: Calendar.current.startOfDay(for: model.now)) { refresh = UUID() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh = UUID()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(only.map { "home.panel.\($0.id)" } ?? "home.agenda")
    }

    private func settings() {
        guard !model.isFixture, DashboardPageKeys(model).canPress else { return }
        SettingsWindowController.open(page: .appearance, row: HomeConnections.row.id)
    }
}

private struct HomeAgendaSection: View {
    @ObservedObject var model: DashboardModel
    let source: HomeSource
    let classifier: HomeMailClassifier
    let revision: UUID
    let first: Bool
    let refresh: () -> Void
    let settings: () -> Void
    @Environment(\.notionTokens) private var tokens
    @State private var items: [HomeAgendaItem] = []
    @State private var issue: String?
    @State private var expanded = false
    @State private var loading = true
    @State private var changed = UUID()

    private struct Request: Equatable {
        let revision: UUID
        let changed: UUID
        let classifier: HomeMailClassifier
    }

    var body: some View {
        let rows = model.isFixture ? sample : items
        let busy = !model.isFixture && loading
        let shown = expanded ? rows[...] : rows.prefix(M.needRows)
        VStack(alignment: .leading, spacing: M.listTop) {
            HStack(spacing: M.headGap) {
                let count = busy && rows.isEmpty ? nil : rows.count
                if Quiet.on {
                    Image(systemName: source.symbol).foregroundStyle(source.tone.quietDot)
                    HomeBoardHeading(title: source.heading, count: count)
                } else {
                    NotionHeading(source.heading, count: count)
                }
                Spacer(minLength: 0)
                if first {
                    Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain)
                        .font(tokens.ui(M.quietFont))
                        .foregroundStyle(Color(tokens.soft))
                        .help("Refresh Home")
                        .accessibilityLabel("Refresh Home")
                    HomeOverviewQuietButton(title: "Customize…", id: "home.agenda.settings", action: settings)
                }
            }
            .padding(.horizontal, Quiet.on ? QuietHomeMetrics.inset : 0)
            if Quiet.on, source == .calendar {
                HomeWeekStrip(now: model.now, zone: model.timeZone, dates: rows.compactMap(\.eventDate))
            }
            if let issue {
                note(issue)
            } else if rows.isEmpty {
                note(busy ? "Checking \(source.name)…" : source.empty)
            }
            if !rows.isEmpty {
                HomeOverviewList {
                    ForEach(shown) { item in
                        HomeAgendaRow(source: source, item: item) { open(item) }
                            .homeOverviewDivider(tokens, first: item == shown.first)
                    }
                    if rows.count > M.needRows {
                        HomeOverviewQuietButton(title: expanded ? "Show fewer" : "\(rows.count - shown.count) more",
                                                id: "home.agenda.more.\(source.id)", action: { expanded.toggle() })
                            .padding(.leading, M.rowInsetX)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.agenda.\(source.id)")
        .task(id: Request(revision: revision, changed: changed, classifier: classifier)) { await load() }
        .onChange(of: model.now) { _, now in
            if items.contains(where: { ($0.nextChange ?? .distantFuture) <= now }) { changed = UUID() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            if source != .mail { changed = UUID() }
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text)
            .font(tokens.ui(M.subFont))
            .foregroundStyle(Color(tokens.soft))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Quiet.on ? QuietHomeMetrics.inset : 0)
    }

    private func open(_ item: HomeAgendaItem) {
        guard !model.isFixture, DashboardPageKeys(model).canPress, HomeAccess.shared.enabled.contains(source),
              items.contains(item) else { return }
        guard let url = item.url, NSWorkspace.shared.open(url) else {
            issue = "Couldn’t open this item in \(source.name). Refresh Home and try again."
            return
        }
    }

    private func load() async {
        guard !model.isFixture, HomeAccess.shared.live, HomeAccess.shared.enabled.contains(source),
              let dashboard = model.owner?.dashboard, dashboard.isInHome || dashboard.isInFront else { return }
        let agenda = HomeAgenda(now: Date(), calendar: .current)
        loading = true
        var rows: [HomeAgendaItem] = []
        var warning: String?
        do {
            switch source {
            case .calendar: rows = try await HomeEventReader.shared.events(agenda)
            case .reminders: rows = try await HomeEventReader.shared.reminders(agenda)
            case .mail:
                let messages = try await HomeMail.shared.read(agenda)
                try Task.checkCancellation()
                var matches = Set<Int>()
                if classifier == .intelligence {
                    if #available(macOS 26, *), HomeMailClassifier.available {
                        do { matches = try await HomeMailMessage.classify(messages) }
                        catch { warning = "Apple Intelligence couldn’t check these subjects. Showing local matches." }
                    } else {
                        warning = "Apple Intelligence is unavailable. Showing local matches."
                    }
                }
                rows = HomeMailMessage.replies(messages, additional: matches)
            }
        } catch {
            warning = error.localizedDescription
        }
        guard !Task.isCancelled, HomeAccess.shared.enabled.contains(source) else { return }
        items = rows
        issue = warning
        loading = false
    }

    /// The fixture window uses only these examples, including for its first paint.
    private var sample: [HomeAgendaItem] {
        var calendar = Calendar.current
        calendar.timeZone = model.timeZone
        return switch source {
        case .mail:
            [
                HomeAgendaItem(id: "approval", title: "Can you sign off on the launch plan?", detail: "Maya Chen", when: "Flagged", emphasized: true),
                HomeAgendaItem(id: "schedule", title: "Which time works for the walkthrough?", detail: "Alex Martin", when: "This morning"),
            ]
        case .calendar:
            [
                HomeAgendaItem(id: "review", title: "Product review", detail: "Studio", when: "3:00 PM", eventDate: model.now),
                HomeAgendaItem(id: "demo", title: "Customer demo", detail: "Prepare", when: "Fri · 10:00 AM", eventDate: calendar.nextDate(after: model.now, matching: DateComponents(weekday: 6), matchingPolicy: .nextTime)),
            ]
        case .reminders:
            [
                HomeAgendaItem(id: "notes", title: "Share the release notes", detail: "Work", when: "Today · 4:00 PM"),
                HomeAgendaItem(id: "tickets", title: "Book train tickets", detail: "Personal", when: "Tomorrow"),
            ]
        }
    }
}

private struct HomeAgendaRow: View {
    let source: HomeSource
    let item: HomeAgendaItem
    let action: () -> Void
    @Environment(\.notionTokens) private var tokens
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            if Quiet.on {
                dashboardRow
            } else {
                classicRow
            }
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help([item.title, item.detail, item.when].filter { !$0.isEmpty }.joined(separator: " · "))
        .accessibilityHint("Open in \(source.name)")
    }

    private var dashboardRow: some View {
        HStack(spacing: M.rowGap) {
            switch source {
            case .calendar:
                Capsule().fill(source.tone.quietDot).frame(width: M.subTop, height: Quiet.row)
            case .mail:
                Text(item.detail.prefix(1).uppercased())
                    .font(tokens.ui(M.subFont, .semibold)).foregroundStyle(source.tone.quietDot)
                    .frame(width: Quiet.button, height: Quiet.button)
                    .background(source.tone.quietDot.opacity(0.13), in: Circle())
            case .reminders:
                Image(systemName: "circle").foregroundStyle(source.tone.quietDot).font(tokens.ui(M.sinceFont))
            }
            VStack(alignment: .leading, spacing: M.sinceWords) {
                Text(verbatim: item.title).font(tokens.ui(Quiet.text, .medium))
                    .foregroundStyle(Color(tokens.text)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: M.tagGap) { detail; time }.fixedSize()
                    VStack(alignment: .leading, spacing: M.sinceWords) { detail; time }
                }
            }
            Spacer(minLength: 0)
            if item.emphasized && source == .mail {
                Image(systemName: "flag.fill").foregroundStyle(source.tone.quietDot)
            }
        }
        .padding(QuietHomeMetrics.inset)
        .background(RoundedRectangle(cornerRadius: Quiet.radius).fill(hover ? tokens.tintShade : .clear))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var time: some View {
        if !item.when.isEmpty {
            Text(verbatim: item.when).font(tokens.ui(SidebarMetrics.headingSize, .medium))
                .foregroundStyle(item.emphasized ? NotionTone.orange.quietDot : source.tone.quietDot).lineLimit(1)
        }
    }

    private var classicRow: some View {
        HStack(spacing: M.rowGap) {
            Image(systemName: source.symbol)
                .font(tokens.ui(M.glyph))
                .foregroundStyle(source == .calendar ? NotionTone.blue.quietDot : source == .mail ? NotionTone.orange.quietDot : NotionTone.purple.quietDot)
                .frame(width: M.workspaceIcon)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: M.rowGap) { title; detail }.fixedSize()
                VStack(alignment: .leading, spacing: M.sublineWrap) { title; detail }
            }
            Spacer(minLength: 0)
            Text(verbatim: item.when)
                .font(tokens.ui(M.sideFont))
                .foregroundStyle(item.emphasized ? NotionTone.orange.quietDot : Color(tokens.soft))
                .monospacedDigit()
                .lineLimit(1)
                .layoutPriority(1)
        }
        .padding(.horizontal, Quiet.on ? QuietHomeMetrics.inset : M.rowInsetX)
        .padding(.vertical, Quiet.on ? M.tagGap : M.rowInsetY)
        .background(RoundedRectangle(cornerRadius: Quiet.radius).fill(hover ? tokens.tintShade : .clear))
        .contentShape(Rectangle())
    }

    private var title: some View {
        Text(verbatim: item.title).font(tokens.ui(Quiet.on ? Quiet.text : M.nameFont)).foregroundStyle(Color(tokens.text)).lineLimit(1)
    }

    @ViewBuilder private var detail: some View {
        if !item.detail.isEmpty {
            Text(verbatim: item.detail).font(tokens.ui(M.subFont)).foregroundStyle(Color(tokens.soft)).lineLimit(1)
        }
    }
}

private struct HomeWeekStrip: View {
    let now: Date
    let zone: TimeZone
    let dates: [Date]
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        let calendar = calendarInZone
        if let week = calendar.dateInterval(of: .weekOfYear, for: now) {
            let days = calendar.weekdaySymbols.indices.compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
            HStack(spacing: M.subTop) {
                ForEach(days, id: \.self) { date in
                    let current = calendar.isDate(now, inSameDayAs: date)
                    let hasEvent = dates.contains { calendar.isDate($0, inSameDayAs: date) }
                    VStack(spacing: M.subTop) {
                        Text(date.formatted(Date.FormatStyle(timeZone: zone).weekday(.narrow)))
                            .font(tokens.ui(SidebarMetrics.pillSize, .medium))
                            .foregroundStyle(current ? NotionTone.blue.quietDot : Color(tokens.soft))
                        Text(date.formatted(Date.FormatStyle(timeZone: zone).day()))
                            .font(tokens.ui(M.sinceFont, current ? .bold : .medium))
                            .foregroundStyle(current ? NotionTone.blue.quietDot : Color(tokens.text))
                        Circle().fill(hasEvent ? NotionTone.blue.quietDot : Color.clear)
                            .frame(width: M.subTop, height: M.subTop)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, M.tagGap)
                    .background(current ? NotionTone.blue.quietDot.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: Quiet.radius))
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, QuietHomeMetrics.inset)
        }
    }

    private var calendarInZone: Calendar {
        var calendar = Calendar.current
        calendar.timeZone = zone
        return calendar
    }
}
