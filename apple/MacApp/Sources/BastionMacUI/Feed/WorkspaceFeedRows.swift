import SwiftUI

struct FeedAnswer: View {
    let event: WorkspaceFeed.Event
    let open: (WorkspaceFeed.Event) -> Void

    var body: some View {
        Button("Answer") { open(event) }
            .fixedSize()
            .accessibilityLabel("Answer in \(event.title)")
            .accessibilityHint("Open the request in its chat")
            .accessibilityIdentifier("feed.answer." + event.id)
    }
}

struct FeedWaits: View {
    let events: [WorkspaceFeed.Event]
    let look: DashboardLook
    let now: Date
    let show: (DashboardAgent) -> Void
    let openPending: (WorkspaceFeed.Event) -> Void
    var layout: WorkspaceFeed.Layout = .timeline

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 9) {
            if layout == .timeline {
                Text("Needs you · \(events.count)").font(look.ui(12, .semibold)).foregroundStyle(look.amber)
            }
            ForEach(events) { event in
                FeedWaitRow(event: event, look: look, now: now, show: show, openPending: openPending, layout: layout)
            }
        }
        .padding(layout == .timeline ? 11 : 0)
        .background {
            if layout == .timeline {
                RoundedRectangle(cornerRadius: look.innerRadius).fill(look.amber.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: look.innerRadius).strokeBorder(look.amber.opacity(0.3)))
            }
        }
    }
}

struct FeedWaitRow: View {
    let event: WorkspaceFeed.Event
    let look: DashboardLook
    let now: Date
    let show: (DashboardAgent) -> Void
    let openPending: (WorkspaceFeed.Event) -> Void
    let layout: WorkspaceFeed.Layout

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: event.symbol).foregroundStyle(look.amber)
                .frame(width: 16).accessibilityHidden(true)
            details.frame(maxWidth: .infinity, alignment: .leading)
            if event.request != nil {
                FeedAnswer(event: event, open: openPending).foregroundStyle(look.accent)
            } else if let agent = event.agent {
                Button("Open chat") { show(agent) }
                    .foregroundStyle(look.accent)
                    .accessibilityIdentifier("feed.open." + event.id)
            } else {
                Button("Needs you") { openPending(event) }
                    .foregroundStyle(look.accent)
                    .accessibilityIdentifier("feed.check." + event.id)
            }
        }
        .buttonStyle(.link)
        .padding(layout == .cards ? 11 : layout == .log ? 6 : 0)
        .background {
            if layout == .cards || layout == .log {
                RoundedRectangle(cornerRadius: look.innerRadius).fill(look.amber.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: look.innerRadius).strokeBorder(look.amber.opacity(0.3)))
            }
        }
    }

    @ViewBuilder private var details: some View {
        if let ask = event.request {
            let when = ask.age(now: now)
            switch layout {
            case .report:
                Text(verbatim: "\(event.title) · \(ask.word). \(when).")
                    .fixedSize(horizontal: false, vertical: true)
            case .log, .byChat:
                let line = layout == .log ? "\(event.title) · \(ask.word)" : ask.word
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(verbatim: line)
                        Text(verbatim: when).foregroundStyle(look.amber)
                    }.fixedSize()
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: line).lineLimit(2).help(line)
                        Text(verbatim: when).foregroundStyle(look.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(look.ui(12))
            case .timeline, .cards, .lanes:
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.title).lineLimit(2).help(event.title)
                    Text(ask.word).foregroundStyle(look.body).font(look.ui(12))
                    Text(when).foregroundStyle(look.amber).font(look.ui(11))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            let age = event.date.flatMap { $0 <= now ? NeedsYouWords.span(now.timeIntervalSince($0)) : nil }
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title).lineLimit(2).help(event.title)
                Text([event.detail, age].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(look.body).font(look.ui(11))
            }
        }
    }
}

struct FeedOutline: View {
    let group: WorkspaceFeed.Group
    let look: DashboardLook
    let now: Date
    let show: (DashboardAgent) -> Void
    let openPending: (WorkspaceFeed.Event) -> Void
    var commits: FeedCommits.Display?
    var inspection: FeedTurnInspection.Source?
    @State private var expanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 9) {
                if !group.waiting.isEmpty {
                    FeedWaits(events: group.waiting, look: look, now: now, show: show, openPending: openPending, layout: .byChat)
                }
                ForEach(group.days) { day in
                    FeedDayHeading(day: day, now: now, calendar: .current, look: look)
                    FeedDay(day: day, layout: .byChat, look: look, show: show, commits: commits,
                            inspection: expanded ? inspection : nil)
                }
            }
            .padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Image(systemName: group.id == nil ? "folder" : "bubble.left").foregroundStyle(look.soft)
                        .accessibilityHidden(true)
                    Text(group.title).font(look.ui(13, .semibold)).lineLimit(2).help(group.title)
                    Spacer(minLength: 0)
                    if let status = group.status {
                        Text(status.word).font(look.ui(11)).foregroundStyle(look.tone(status).text).fixedSize()
                    }
                }
                if let facts = FeedHeadingFacts.group(group) {
                    Text(verbatim: facts).font(look.ui(11)).foregroundStyle(look.soft).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .padding(11)
        .background(look.well, in: RoundedRectangle(cornerRadius: look.innerRadius))
        .overlay(RoundedRectangle(cornerRadius: look.innerRadius).strokeBorder(look.hairline))
    }
}

struct FeedDay: View {
    let day: WorkspaceFeed.Day
    let layout: WorkspaceFeed.Layout
    let look: DashboardLook
    let show: (DashboardAgent) -> Void
    var calendar = Calendar.current
    var usage: FeedFigures.Display?
    var commits: FeedCommits.Display?
    var inspection: FeedTurnInspection.Source?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: layout == .cards ? 8 : 0) {
            let report = layout == .report ? FeedDayReport(day: day, calendar: calendar, history: commits?.report) : nil
            if let report {
                if let date = report.date {
                    Text(verbatim: date).font(look.ui(12)).foregroundStyle(look.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("feed.report.date")
                }
                if let story = report.story {
                    Text(verbatim: story).font(look.ui(13)).foregroundStyle(look.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("feed.report.story")
                        .padding(.vertical, 6)
                }
            } else {
                FeedCommitDay(day: day, display: commits, look: look)
            }
            if let totals = usage?.figures(on: day.id, calendar: calendar) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Workspace usage · Includes unmatched and deleted chats")
                        .font(look.ui(11)).foregroundStyle(look.soft)
                        .fixedSize(horizontal: false, vertical: true)
                    FeedFigureLine(totals: totals, look: look)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("feed.usage.workspaceDay")
                .padding(.bottom, 6)
            }
            if let report {
                Text(verbatim: report.heading).font(look.ui(12, .medium)).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("feed.report.events")
                    .padding(.vertical, 6)
                ForEach(day.lanes) { lane in
                    if lane.id != nil, let first = lane.events.first {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                title(first)
                                Spacer(minLength: 0)
                                action(first)
                            }
                            ForEach(lane.events) { event in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    time(event)
                                    mark(event)
                                    detail(event)
                                }
                            }
                        }
                        .padding(.vertical, 9)
                        .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 1) }
                    } else {
                        ForEach(lane.events) { event in row(event) }
                    }
                }
            } else {
                ForEach(day.events) { event in row(event) }
            }
        }
    }

    private func time(_ event: WorkspaceFeed.Event) -> some View {
        Text(event.date?.formatted(date: .omitted, time: .shortened) ?? "—")
            .font(look.mono(11)).monospacedDigit().foregroundStyle(look.soft)
            .fixedSize()
    }

    private func mark(_ event: WorkspaceFeed.Event) -> some View {
        Image(systemName: event.symbol).font(look.ui(12))
            .foregroundStyle(event.filter == .agents ? look.accent : look.soft)
            .frame(width: 18).accessibilityHidden(true)
    }

    @ViewBuilder private func action(_ event: WorkspaceFeed.Event) -> some View {
        if event.commitChanges(in: commits) != nil {
            Image(systemName: "arrow.up.right").foregroundStyle(look.accent).accessibilityHidden(true)
        } else if event.turn != nil, let inspection {
            if let open = inspection.display.chatAction(for: event, current: inspection.current) {
                Button("Open chat", action: open)
                    .font(look.ui(12)).buttonStyle(.link).foregroundStyle(look.accent).fixedSize()
                    .accessibilityLabel(Text(verbatim: "Open chat, \(event.title)"))
                    .accessibilityIdentifier("feed.open." + event.id)
            }
        } else if let agent = event.agent {
            Button { show(agent) } label: {
                if layout == .log {
                    Image(systemName: "arrow.up.right").frame(width: 18, height: 20)
                } else {
                    Text("Open chat").font(look.ui(12))
                }
            }
            .buttonStyle(.link).foregroundStyle(look.accent).fixedSize()
            .help("Open chat").accessibilityLabel("Open chat")
            .accessibilityIdentifier("feed.open." + event.id)
        }
    }

    @ViewBuilder private func row(_ event: WorkspaceFeed.Event) -> some View {
        if let open = event.commitChanges(in: commits) {
            FeedCommitLink(event: event, calendar: calendar, open: open) { contents(event) }
        } else if event.observed {
            contents(event).modifier(FeedActivityLabel(event: event, calendar: calendar))
        } else {
            contents(event)
        }
    }

    @ViewBuilder private func contents(_ event: WorkspaceFeed.Event) -> some View {
        switch layout {
        case .timeline:
            HStack(alignment: .top, spacing: 10) {
                mark(event).frame(width: 26, height: 26)
                    .background(look.control, in: Circle())
                    .overlay(Circle().strokeBorder(look.hairline))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        title(event)
                        Spacer(minLength: 0)
                        time(event)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        detail(event)
                        Spacer(minLength: 0)
                        action(event)
                    }
                }
                .padding(.top, 4).padding(.bottom, 14)
            }
            .background(alignment: .leading) {
                if event.id != day.events.last?.id {
                    Rectangle().fill(look.hairlineStrong).frame(width: 1).padding(.leading, 13).padding(.top, 26)
                }
            }
        case .cards:
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    mark(event)
                    Text(event.filter.rawValue).font(look.ui(11, .medium)).foregroundStyle(look.soft)
                    Spacer()
                    time(event)
                }
                title(event)
                HStack(alignment: .firstTextBaseline) {
                    detail(event)
                    Spacer(minLength: 0)
                    action(event)
                }
                if let inspection { FeedTurnInspection.row(event, in: inspection, look: look) }
            }
            .padding(11)
            .background(look.card, in: RoundedRectangle(cornerRadius: look.innerRadius))
            .overlay(RoundedRectangle(cornerRadius: look.innerRadius).strokeBorder(look.hairline))
        case .log where event.turn != nil && usage != nil:
            if let record = event.turn, let usage {
                FeedTurnDetail(event: event, record: record, calendar: calendar, look: look,
                               open: usage.chatAction(for: event, current: { inspection?.current() ?? true }), inspection: inspection)
                    .id(FeedTurnDetail.ID(report: usage.revision, row: record.id))
            }
        case .log:
            FeedLogRow(event: event, calendar: calendar, look: look, commits: commits?.report) { action(event) }
                .padding(.vertical, 5)
                .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 1) }
        case .byChat, .report, .lanes:
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                time(event).frame(minWidth: 59, alignment: .leading)
                mark(event)
                if layout == .byChat && event.chatID != nil {
                    Text(event.detail).font(look.ui(12))
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { title(event); detail(event) }.fixedSize()
                        VStack(alignment: .leading, spacing: 2) { title(event); detail(event) }
                    }
                }
                Spacer(minLength: 0)
                action(event)
            }
            .padding(.vertical, 5)
            .overlay(alignment: .bottom) { Rectangle().fill(look.line).frame(height: 1) }
            if layout == .byChat, let inspection {
                FeedTurnInspection.row(event, in: inspection, look: look)
            }
        }
    }

    private func title(_ event: WorkspaceFeed.Event) -> some View {
        Text(event.title).font(look.ui(13, .medium)).lineLimit(2).help(event.title)
    }

    @ViewBuilder private func detail(_ event: WorkspaceFeed.Event) -> some View {
        if !event.detail.isEmpty {
            Text(event.detail).font(look.ui(11)).foregroundStyle(look.soft)
        }
    }
}
