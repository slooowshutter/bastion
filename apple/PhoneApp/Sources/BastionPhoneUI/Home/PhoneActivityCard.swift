import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

private extension PhoneActivity.Status {
    var color: Color {
        switch self {
        case .completed: C.add
        case .waiting: C.orange
        case .failed: C.del
        }
    }
}

private struct ActivityNote: View {
    let activity: PhoneActivity

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            if activity.stale {
                Text("Showing the last known activity. Some updates may be missing.")
                    .foregroundStyle(C.amber)
                    .accessibilityIdentifier("activity.stale")
            }
            Text("Each chat appears at its last update. Earlier events and time worked aren’t shown.")
            if activity.invalidTimes {
                Text("Chats with missing or future timestamps are left out.")
            }
        }
        .phoneFont(H.detailSize)
        .foregroundStyle(C.soft)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct PhoneActivityCard: View {
    let activity: PhoneActivity
    var toolHosts: [PhoneToolActivity.Host]?
    var activityID = "home.activity"
    let show: @MainActor () -> Void
    @State private var spokenHour = 0

    var body: some View {
        VStack(alignment: .leading, spacing: H.gap) {
            if let toolHosts {
                PhoneToolActivityChart(hosts: toolHosts)
                PhoneHairline()
            }
            if activity.count > 0 {
                Button(action: show) {
                    HStack(spacing: H.gap) {
                        Text(activity.count == 1 ? "1 chat in the last 24 hours" : "\(activity.count) chats in the last 24 hours")
                            .phoneFont(H.rowSize, .semibold)
                            .foregroundStyle(C.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").phoneFont(H.detailSize, .semibold).foregroundStyle(C.accent)
                    }
                    .frame(minHeight: M.tap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityHint("Shows these chats by hour")
                .accessibilityIdentifier(activityID + ".chats")
                if activity.completed > 0 || activity.waiting > 0 || activity.failed > 0 {
                    latestStates
                }
                if toolHosts == nil { chart }
            } else {
                Text("No recorded updates in the last 24 hours.")
                    .phoneFont(H.rowSize, .medium)
                    .foregroundStyle(C.text)
            }
            ActivityNote(activity: activity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(H.gap)
        .background(RoundedRectangle(cornerRadius: H.cardRadius).fill(C.surface))
        .overlay(RoundedRectangle(cornerRadius: H.cardRadius).stroke(C.line))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(activityID)
    }

    private var latestStates: some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            Text("Latest chat states from synced Macs").foregroundStyle(C.soft)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: H.gap) { counts }.fixedSize()
                VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) { counts }
            }
        }
        .phoneFont(H.detailSize, .medium)
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Latest states of chats updated in the last 24 hours on synced Macs, "
            + "\(activity.completed) completed, \(activity.waiting) waiting, \(activity.failed) failed"))
        .accessibilityIdentifier(activityID + ".states")
    }

    @ViewBuilder private var counts: some View {
        ForEach(PhoneActivity.Status.allCases, id: \.self) { status in
            Text(verbatim: "\(activity.total(status)) \(status.rawValue.lowercased())").foregroundStyle(status.color)
        }
    }

    private var chart: some View {
        let hours = activity.hours
        let maximum = max(1, hours.map { $0.updates.count }.max() ?? 0)
        return VStack(spacing: PhoneTheme.Workspaces.rowLineGap) {
            HStack(alignment: .bottom, spacing: PhoneTheme.Workspaces.rowLineGap) {
                ForEach(hours.reversed()) { hour in
                    RoundedRectangle(cornerRadius: PhoneTheme.Workspaces.rowLineGap)
                        .fill(hour.id == spokenHour ? C.accent : C.soft)
                        .frame(maxWidth: .infinity)
                        .frame(height: H.rowHeight * CGFloat(hour.updates.count) / CGFloat(maximum))
                }
            }
            .overlay(alignment: .bottom) { Rectangle().fill(C.lineStrong).frame(height: M.hairline) }
            HStack {
                Text("24h ago")
                Spacer()
                Text("Now")
            }
            .phoneFont(H.detailSize)
            .foregroundStyle(C.soft)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chats by hour")
        .accessibilityValue(hours[spokenHour].summary)
        .accessibilityHint("Swipe up for an earlier hour or down for a later one.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: spokenHour = min(hours.count - 1, spokenHour + 1)
            case .decrement: spokenHour = max(0, spokenHour - 1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier(activityID + ".hours")
    }
}

struct PhoneActivityFilter: View {
    let activity: PhoneActivity
    @Binding var selected: PhoneActivity.Status?

    var body: some View {
        if !activity.choices(including: selected).isEmpty {
            Menu {
                choices
            } label: {
                Label(title(selected), systemImage: "line.3.horizontal.decrease.circle")
                    .phoneFont(H.rowSize, .medium)
                    .foregroundStyle(C.accent)
                    .frame(minHeight: M.tap)
            }
            .accessibilityLabel("Filter by latest chat state")
            .accessibilityValue(Text(verbatim: title(selected)))
            .accessibilityIdentifier("activity.filter")
        }
    }

    @ViewBuilder var choices: some View {
        choice(nil)
        ForEach(activity.choices(including: selected), id: \.self) { status in choice(status) }
    }

    private func title(_ status: PhoneActivity.Status?) -> String {
        "\(status?.rawValue ?? "All") · \(activity.total(status))"
    }

    private func choice(_ status: PhoneActivity.Status?) -> some View {
        Button {
            selected = status
        } label: {
            if selected == status {
                Label(title(status), systemImage: "checkmark")
            } else {
                Text(verbatim: title(status))
            }
        }
        .accessibilityIdentifier("activity.filter." + (status?.rawValue.lowercased() ?? "all"))
    }
}

struct PhoneActivityList: View {
    let activity: PhoneActivity
    @State var selected: PhoneActivity.Status? = nil
    let open: @MainActor (PhoneDrawerRow, String?) -> Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.timeZone) private var timeZone
    @State private var unavailable = false

    var body: some View {
        VStack(spacing: H.gap) {
            HStack {
                Text("Last 24 hours")
                    .phoneFont(H.sectionSize, .semibold)
                    .foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("activity.title")
                Spacer(minLength: H.gap)
                Button("Done") { dismiss() }
                    .phoneFont(H.rowSize, .medium)
                    .foregroundStyle(C.accent)
                    .frame(minHeight: M.tap)
                    .accessibilityIdentifier("activity.done")
            }
            .padding(.top, M.side)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: H.gap) {
                    ActivityNote(activity: activity)
                    PhoneActivityFilter(activity: activity, selected: $selected)
                    if selected != nil && activity.total(selected) == 0 {
                        Text("No matching chats in the last 24 hours.").phoneFont(H.rowSize).foregroundStyle(C.text)
                            .accessibilityIdentifier("activity.noMatches")
                        Button("Show all chats") { selected = nil }
                            .foregroundStyle(C.accent)
                            .frame(minHeight: M.tap)
                            .accessibilityIdentifier("activity.showAll")
                    } else if activity.count == 0 {
                        Text("No recorded updates in the last 24 hours.").phoneFont(H.rowSize).foregroundStyle(C.text)
                    }
                    ForEach(activity.hours(matching: selected)) { hour in
                        if !hour.updates.isEmpty {
                            Text(hour.summary)
                                .phoneFont(H.rowSize, .semibold)
                                .foregroundStyle(C.text)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("activity.hour.\(hour.id)")
                            ForEach(hour.updates) { update in chat(update) }
                        }
                    }
                }
                .padding(.bottom, M.side)
            }
        }
        .padding(.horizontal, M.side)
        .background(C.bg.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationBackground(C.bg)
        .buttonStyle(PhonePlainStyle())
        .alert("This workspace or chat is no longer available.", isPresented: $unavailable) {
            Button("OK", role: .cancel) {}
        }
    }

    private func chat(_ update: PhoneActivity.Update) -> some View {
        let row = update.row
        let chat = update.chat
        let time = update.time(in: timeZone)
        let spoken = [chat.title, update.status?.rawValue, row.workspace.name, row.workspace.machine.name, time]
            .compactMap { $0 }.joined(separator: ", ")
        return Button {
            if open(row, chat.id) { dismiss() } else { unavailable = true }
        } label: {
            HStack(spacing: H.gap) {
                VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                    Text(verbatim: chat.title).phoneFont(H.rowSize, .medium).foregroundStyle(C.text)
                    if let status = update.status {
                        Text(verbatim: status.rawValue).foregroundStyle(status.color)
                    }
                    Text(verbatim: "\(row.workspace.name) · \(row.workspace.machine.name)")
                    Text(verbatim: time).monospacedDigit()
                }
                .phoneFont(H.detailSize)
                .foregroundStyle(C.soft)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").phoneFont(H.detailSize).foregroundStyle(C.soft)
            }
            .padding(H.gap)
            .background(RoundedRectangle(cornerRadius: H.cardRadius).fill(C.surface))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(verbatim: spoken))
        .accessibilityHint("Opens this chat")
        .accessibilityIdentifier("activity.chat.\(row.id).\(chat.id)")
    }
}

private struct PhoneToolActivityChart: View {
    typealias Tools = PhoneToolActivity

    let hosts: [Tools.Host]
    @Environment(\.timeZone) private var zone
    @State private var window: Tools.Window?
    @State private var readings: [String: Reading] = [:]
    @State private var spokenHour = 0

    private struct Request: Equatable {
        let identity: Tools.Identity
        let end: UInt64
    }

    private struct Reading {
        let request: Request
        let result: Result<Tools.Counts, PhoneCreateError>
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H.gap) {
            HStack(spacing: H.gap) {
                Text("Agent tool calls").phoneFont(H.rowSize, .semibold)
                    .foregroundStyle(C.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: refresh) {
                    Image(systemName: "arrow.clockwise").foregroundStyle(C.accent)
                        .frame(width: M.tap, height: M.tap)
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel("Refresh tool calls")
                .accessibilityIdentifier("home.tools.refresh")
            }
            if hosts.isEmpty {
                note("Connect a Mac to see its tool calls.")
            } else if let window {
                ForEach(hosts) { host in
                    if let source = host.source {
                        let request = Request(identity: source.identity, end: window.toMs)
                        status(host, result: result(request))
                            .task(id: request) { await read(source, request, window) }
                    } else {
                        note(host.name + " · " + host.unavailable)
                            .accessibilityIdentifier("home.tools.mac." + host.id)
                    }
                }
                let complete = hosts.compactMap { host -> (String, Tools.Counts)? in
                    guard let source = host.source,
                        case .success(let counts) = result(Request(identity: source.identity, end: window.toMs))
                    else { return nil }
                    return (host.name, counts)
                }
                if let total = Tools.Counts.sum(complete.map(\.1)) {
                    let names = complete.map(\.0).joined(separator: ", ")
                    if complete.count < hosts.count { note("Chart includes only " + names + ".") }
                    chart(total, window: window, names: names)
                } else if !complete.isEmpty {
                    note("The combined count is too large to show.")
                }
            } else {
                note("Check the date and time, then refresh.")
            }
        }
        .onAppear { if window == nil { refresh() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.tools")
    }

    private func refresh() {
        readings = [:]
        spokenHour = 0
        window = Tools.Window(now: Date(), zone: zone)
    }

    private func result(_ request: Request) -> Result<Tools.Counts, PhoneCreateError>? {
        guard let reading = readings[request.identity.recordID], reading.request == request else { return nil }
        return reading.result
    }

    private func read(_ source: Tools.Source, _ request: Request, _ window: Tools.Window) async {
        guard !Task.isCancelled else { return }
        let id = request.identity.recordID
        readings[id] = nil
        let result: Result<Tools.Counts, PhoneCreateError>
        do {
            let report = try await source.query(window)
            if let counts = Tools.Counts(report, window: window) {
                result = .success(counts)
            } else {
                result = .failure(PhoneCreateError(message: report.cut ? "Incomplete report" : "Invalid tool counts"))
            }
        } catch {
            result = .failure(PhoneCreateError.of(error))
        }
        guard !Task.isCancelled, self.window?.toMs == request.end else { return }
        readings[id] = Reading(request: request, result: result)
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).phoneFont(H.detailSize).foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func status(_ host: Tools.Host, result: Result<Tools.Counts, PhoneCreateError>?) -> some View {
        let text: String = switch result {
        case .success(let counts): Tools.Counts.text(counts.total)
        case .failure(let failure): failure.message
        case nil: "Loading…"
        }
        return note(host.name + " · " + text)
            .accessibilityLabel(Text(verbatim: host.name + " · " + text))
            .accessibilityIdentifier("home.tools.mac." + host.id)
    }

    private func chart(_ counts: Tools.Counts, window: Tools.Window, names: String) -> some View {
        let maximum = max(1, counts.hours.max() ?? 0)
        let newest = counts.hours.count - 1
        let selected = newest - spokenHour
        let date = window.starts[selected]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let midnight = calendar.startOfDay(for: window.now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: midnight)
        let first = window.starts[0]
        let day = yesterday.map { calendar.isDate(first, inSameDayAs: $0) } == true ? "Yesterday" :
            calendar.isDate(first, inSameDayAs: window.now) ? "Today" : first.formatted(.dateTime.weekday())
        var timeStyle = Date.FormatStyle.dateTime.hour().minute()
        timeStyle.timeZone = zone
        let label = date.formatted(timeStyle.weekday().timeZone(.specificName(.short)))
        let marker = window.starts.firstIndex { $0 >= midnight }
        return VStack(spacing: PhoneTheme.Workspaces.rowLineGap) {
            HStack(alignment: .bottom, spacing: PhoneTheme.Workspaces.rowLineGap) {
                ForEach(counts.hours.indices, id: \.self) { index in
                    let fraction = CGFloat(counts.hours[index]) / CGFloat(maximum)
                    RoundedRectangle(cornerRadius: PhoneTheme.Workspaces.rowLineGap)
                        .fill(index == newest ? C.accent : C.soft)
                        .frame(maxWidth: .infinity)
                        .frame(height: max(PhoneTheme.Workspaces.rowLineGap, H.rowHeight * fraction))
                        .overlay(alignment: .bottom) {
                            if index == marker {
                                Rectangle().fill(C.text).frame(width: M.hairline, height: H.rowHeight)
                            }
                        }
                }
            }
            .frame(height: H.rowHeight, alignment: .bottom)
            let start = day + " " + first.formatted(timeStyle)
            PhoneToolAxis(marker: marker) {
                Text(start)
                Text("Now")
                if marker != nil { Text("Midnight") }
            }
            .phoneFont(H.detailSize).foregroundStyle(C.soft)
            note("Through " + window.now.formatted(timeStyle.month(.abbreviated).day()) + " · Refresh for newer calls.")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hourly tool calls on " + names)
        .accessibilityValue(label + ", " + Tools.Counts.text(counts.hours[selected]))
        .accessibilityHint("Swipe up for an earlier hour or down for a later one.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: spokenHour = min(newest, spokenHour + 1)
            case .decrement: spokenHour = max(0, spokenHour - 1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("home.tools.hours")
    }
}

/// The chart uses equal-width bars. The midnight marker moves every hour,
/// so a label at an endpoint may need to sit on the next line.
struct PhoneToolAxis: Layout {
    let marker: Int?
    private let gap = PhoneTheme.Workspaces.rowLineGap

    func frames(width: CGFloat, sizes: [CGSize]) -> [CGRect] {
        var frames = sizes.map { CGRect(origin: .zero, size: $0) }
        guard frames.count >= 2 else { return frames }
        frames[1].origin.x = max(0, width - frames[1].width)
        if let marker, frames.count == 3 {
            let stride = (width + gap) / CGFloat(PhoneActivity.hourCount)
            let center = (CGFloat(marker) + 0.5) * stride - gap / 2
            frames[2].origin.x = max(0, min(width - frames[2].width, center - frames[2].width / 2))
            if frames[0].maxX + gap > frames[2].minX { frames[0].origin.y = frames[2].maxY + gap }
            if frames[2].maxX + gap > frames[1].minX { frames[1].origin.y = frames[2].maxY + gap }
        }
        if frames[0].maxX + gap > frames[1].minX {
            frames[1].origin.y = max(frames[1].minY, frames[0].maxY + gap)
        }
        return frames
    }

    private func labels(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let proposal = ProposedViewSize(width: width, height: nil)
        return frames(width: width, sizes: subviews.map { $0.sizeThatFits(proposal) })
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width + gap }
        let frames = labels(width: width, subviews: subviews)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, labels(width: bounds.width, subviews: subviews)) {
            let location = frame.offsetBy(dx: bounds.minX, dy: bounds.minY)
            view.place(at: location.origin, anchor: .topLeading, proposal: ProposedViewSize(location.size))
        }
    }
}
