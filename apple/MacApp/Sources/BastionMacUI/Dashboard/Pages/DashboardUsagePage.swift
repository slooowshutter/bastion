import AppKit
import BastionKit
import SwiftUI

// Card A955 (the stub), card A968 (built). The Dashboard's Usage page (testing-ui/app/dashboard/pages/usage.tsx),
// from the app's own data only (`DashboardUsage`): the line that says how the week goes; one card for each Claude
// account (affectUI's Usage Meter) with its 5-hour window or its week in large, its other windows and their
// resets under it; reported usage by workspace and chat for today or the past week (A3116); and the
// limit history of the week, A928's ledger, with "Show in Settings".

extension DashboardPage {
    static let usage = DashboardPage(id: .usage, title: "Usage") { model in AnyView(DashboardUsagePage(model: model)) }
}

/// The ids that the tests and the pictures find the blocks by (the web's `data-demo`).
enum DashboardUsageID {
    static let page = "dashboard.page.usage"
    static let summary = "usage-summary"
    static func account(_ name: String) -> String { "usage-account-\(name)" }
    static let workspaces = "usage-workspaces"
    static let chats = "usage-chats"
    static func row(_ id: String) -> String { "usage-row-\(id)" }
    static let history = "usage-history"
    static let settings = "usage-settings"
    static let leftOut = "usage-left-out"
}

/// The page's lengths that `DashboardMetrics` does not have, each the web's (usage.css, usage-meter-clean.tsx).
enum DashboardUsageMetrics {
    /// The accounts: three cards from this width of the column, two from 720.
    static let threeFrom: CGFloat = 1040
    static let twoFrom: CGFloat = 720
    /// The line of the week: `text-[14.5px] leading-[1.55]`, 78 characters at most.
    static let lineFont: CGFloat = 14.5
    static let lineWidth: CGFloat = 720
    /// A meter: its padding, its large number, its bars.
    static let pad: CGFloat = 16
    static let bigFont: CGFloat = 26
    static let bar: CGFloat = 6
    static let thinBar: CGFloat = 4
    /// A row of the day: its mark and its height.
    static let rowMark: CGFloat = 22
    static let rowHeight: CGFloat = 46
    static let shareWidth: CGFloat = 44
}

struct DashboardUsagePage: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        DashboardUsageBody(model: model, usage: DashboardUsage.of(model))
            // Card A974: the app came after the page drew: it asks now.
            .onChange(of: model.appGeneration) { _, _ in DashboardUsage.of(model).show() }
    }
}

private struct DashboardUsageBody: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var usage: DashboardUsage
    @Environment(\.locale) private var locale
    @State private var measure: WorkspaceBreakdown.Measure?

    /// What the page leaves out, and why.
    static let leftOut =
        "Bastion can’t attribute an account limit to a workspace. Review waiting chats here or in Needs you. New Claude chats use the first eligible account unless you turn on Automatic."

    var body: some View {
        if usage.data.notConnected {
            // Card A974: no app yet, and not the fixture: nothing made up.
            DashboardNotConnected(look: look)
                .background(DashboardUsageWatcher(onWindow: { usage.hostWindow = $0 }, onKey: { usage.show() }))
                .onAppear { usage.show() }
                .accessibilityIdentifier(DashboardUsageID.page)
        } else {
            page
                .onChange(of: usage.hostChanged) { _, changed in if changed { usage.show() } }
                .onChange(of: usage.data.hostID) { measure = nil }
                .onChange(of: model.forward) { usage.clearPreference(); usage.closeSplit(); usage.refreshSwitching() }
                .onChange(of: model.needsYou.windowHidden) { usage.refreshSwitching() }
                .onDisappear { usage.clearPreference(); usage.closeSplit(); usage.leaveDaily() }
        }
    }

    private var page: some View {
        ScrollViewReader { reader in
            contents(reader, warnings: usage.warnings)
        }
    }

    private func contents(_ reader: ScrollViewProxy, warnings: DashboardUsageWarning?) -> some View {
        GeometryReader { proxy in
            let inner = max(0, min(proxy.size.width, DashboardMetrics.column) - 2 * DashboardMetrics.columnInset)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
                    summary(warnings)
                    let updates = usage.waitUpdates(local: Date())
                    if !updates.isEmpty {
                        TimelineView(.explicit(updates)) { _ in
                            TimelineView(.everyMinute) { _ in
                                if let waits = usage.waitingAccounts(locale: locale) {
                                    Text(verbatim: waits)
                                        .font(look.ui(DashboardMetrics.bodyFont))
                                        .foregroundStyle(look.body)
                                        .lineSpacing(4)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: DashboardUsageMetrics.lineWidth, alignment: .leading)
                                        .padding(.horizontal, 2)
                                        .accessibilityIdentifier("usage.wait.accounts")
                                }
                            }
                        }
                    }
                    cards(width: inner, warnings: warnings, reader: reader)
                    DashboardUsageHistory(model: model, usage: usage)
                    Text(Self.leftOut)
                        .font(look.ui(DashboardMetrics.smallFont))
                        .foregroundStyle(look.muted)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: DashboardUsageMetrics.lineWidth, alignment: .leading)
                        .padding(.horizontal, 2)
                        .accessibilityIdentifier(DashboardUsageID.leftOut)
                }
                .frame(width: inner, alignment: .leading)
                .padding(.top, DashboardMetrics.pageTop + 4)
                .padding(.bottom, DashboardMetrics.pageBottom)
                .frame(maxWidth: .infinity)
            }
        }
        .background(DashboardUsageWatcher(onWindow: { usage.hostWindow = $0 }, onKey: { usage.show() }))
        .onAppear { usage.show() }
        .accessibilityIdentifier(DashboardUsageID.page)
    }

    private var look: DashboardLook { model.look }

    /// The line of the week, as Settings says it: on track, ahead of its week, or at its limit.
    private func summary(_ warnings: DashboardUsageWarning?) -> some View {
        let week = usage.data.asked && !usage.data.loadingLimits
            ? warnings?.line ?? usage.data.weekLine : "Asking for the usage of each account…"
        let waiting = usage.waiting.map { " " + $0.summary } ?? ""
        return Text(verbatim: week + waiting)
            .font(look.ui(DashboardUsageMetrics.lineFont))
            .foregroundStyle(look.strong)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: DashboardUsageMetrics.lineWidth, alignment: .leading)
            .padding(.horizontal, 2)
            .padding(.top, 2)
            .accessibilityIdentifier(DashboardUsageID.summary)
    }

    @ViewBuilder private func cards(width: CGFloat, warnings: DashboardUsageWarning?, reader: ScrollViewProxy) -> some View {
        let sections = warnings?.sections ?? usage.data.sections
        let columns = width >= DashboardUsageMetrics.threeFrom ? 3 : width >= DashboardUsageMetrics.twoFrom ? 2 : 1
        let besideThird = columns == 2 && sections.count == 3
        let starts = Array(stride(from: 0, to: sections.count, by: columns))
        ForEach(starts, id: \.self) { start in
            HStack(alignment: .top, spacing: DashboardMetrics.gap) {
                ForEach(sections.dropFirst(start).prefix(columns), id: \.account.name) { section in
                    DashboardUsageAccountCard(usage: usage, section: section, readings: warnings?.readings[section.account.name] ?? [:],
                                              window: $usage.window, look: look)
                }
                if besideThird && start == columns { switching }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        if let waiting = usage.waiting {
            DashboardUsageWait(usage: usage, waiting: waiting, look: look)
                .id(usage.data.hostID)
                .id(model.forward)
        }
        ViewThatFits(in: .horizontal) {
            HStack { breakdownTitle; Spacer(); periods }
            VStack(alignment: .leading) { breakdownTitle; periods }
        }
        DashboardModelSpend(usage: usage, look: look)
            .id(usage.data.hostID)
        DashboardUsageDaily(usage: usage, look: look)
        if !besideThird { switching }
        let layout = columns > 1 ? AnyLayout(HStackLayout(alignment: .top, spacing: DashboardMetrics.gap))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: DashboardMetrics.gap))
        layout {
            workspaces(reader)
            DashboardUsageDayCard(
                title: "By chat", rows: usage.allChatRows, data: usage.data, marks: true,
                look: look, id: DashboardUsageID.chats
            ) { row in usage.open(row, isChat: true) }
        }
        .id(usage.data.period)
        .id(usage.data.hostID)
    }

    private func workspaces(_ reader: ScrollViewProxy) -> some View {
        let rows = usage.allWorkspaceRows
        let request = usage.workspaceRequest
        let explorer = DashboardWorkspaceBreakdown(usage: usage, rows: rows, look: look, measure: $measure, reader: reader)
        return DashboardUsageDayCard(
            title: "By workspace", rows: rows, data: usage.data,
            marks: false, look: look, id: DashboardUsageID.workspaces, explorer: explorer
        ) { row in
            guard (model.isFixture && usage.usage() == nil) || (request != nil && request == usage.workspaceRequest) else { return }
            usage.open(row, isChat: false)
        }
    }

    @ViewBuilder private var switching: some View {
        if !usage.switching.isEmpty || !usage.resetDefaults.isEmpty {
            VStack(spacing: DashboardMetrics.gap) {
                if !usage.switching.isEmpty { DashboardAccountSwitch(usage: usage, look: look) }
                if !usage.resetDefaults.isEmpty {
                    DashboardResetDefault(usage: usage, look: look)
                        .id(model.appGeneration)
                        .id(model.owner?.dashboard?.placement)
                }
            }
            .id(usage.data.hostID)
            .id(model.forward)
        }
    }

    private var breakdownTitle: some View {
        Text("Reported usage")
            .font(look.ui(DashboardMetrics.blockTitleFont, .medium))
            .foregroundStyle(look.strong)
            .fixedSize()
    }

    private var periods: some View {
        NotionSegmented(
            "Usage period", options: DashboardUsagePeriod.allCases.map { .init($0, $0.rawValue) },
            value: usage.data.period, onChange: usage.selectPeriod)
            .environment(\.notionTokens, look.tokens)
    }
}

// MARK: - An account

/// Use the same raw observation for the number, color and remaining share.
private struct DashboardUsageLevel {
    let percent: Double
    let tint: Color?
    let detail: String
    var label: String { percent.formatted() }

    init?(_ meter: UsageMeter?, readings: [String: DashboardUsageWarning.Reading], look: DashboardLook) {
        guard let meter, let rounded = meter.percent else { return nil }
        guard let reading = readings[meter.label] else {
            // A968's fixture has only whole percentages.
            percent = Double(rounded)
            tint = rounded >= 100 ? look.amber : nil
            detail = "\(max(0, 100 - rounded)) % left"
            return
        }
        percent = min(100, reading.percent)
        detail = reading.allowance.text
        switch reading.allowance {
        case .remaining: tint = nil
        case .low: tint = look.amber
        case .reached: tint = look.red
        }
    }
}

/// One Claude account (the web's Usage Meter): its name and organization, its plan where the app knows it, the
/// window in front in large with its reset, and each other window under it with its bar and its reset.
private struct DashboardUsageAccountCard: View {
    @ObservedObject var usage: DashboardUsage
    let section: UsageAccountSection
    let readings: [String: DashboardUsageWarning.Reading]
    @Binding var window: DashboardUsage.Window
    let look: DashboardLook

    private var main: UsageMeter? {
        section.meters.first { $0.label == UsageSummary.label(of: window.key) }
    }

    private var others: [UsageMeter] {
        section.meters.filter { $0.label != main?.label }
    }

    private var level: DashboardUsageLevel? { DashboardUsageLevel(main, readings: readings, look: look) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) { heading.fixedSize(); Spacer(minLength: 0); windows }
                VStack(alignment: .leading, spacing: 8) { heading; windows }
            }
            big.padding(.top, 14)
            DashboardUsageBar(level: level, look: look, height: DashboardUsageMetrics.bar).padding(.top, 10)
            if level != nil, let request = usage.splitRequest(for: section.account.name) {
                DashboardUsageSplit(usage: usage, request: request, look: look)
                    .padding(.top, 10)
            }
            if !others.isEmpty {
                Rectangle().fill(look.line).frame(height: 0.5).padding(.top, 16).padding(.bottom, 4)
                ForEach(others, id: \.label) { meter in
                    DashboardUsageOther(meter: meter, level: DashboardUsageLevel(meter, readings: readings, look: look),
                                        look: look).padding(.top, 10)
                }
            }
            Spacer(minLength: 0)
            if let level, let main {
                Rectangle().fill(look.line).frame(height: 0.5).padding(.top, 16)
                Text(verbatim: "\(main.label) · \(level.detail)")
                    .font(look.ui(DashboardMetrics.smallFont))
                    .monospacedDigit()
                    .foregroundStyle(level.tint ?? look.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
            if let target = usage.preference(for: section.account.name) {
                DashboardClaudePreference(usage: usage, target: target, look: look,
                                          allowance: main.flatMap { readings[$0.label]?.allowance })
                    .padding(.top, 12)
            }
        }
        .padding(DashboardUsageMetrics.pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardUsageID.account(section.account.name))
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).font(look.ui(DashboardMetrics.nameFont, .medium)).foregroundStyle(look.strong)
            Text(verbatim: subtitle).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// "Claude account b, Personal".
    private var title: String {
        section.account.organization.isEmpty ? section.title : "\(section.title), \(section.account.organization)"
    }

    /// The plan where the app knows it, and when the window in front starts again ("Max 20x, resets at 4:10 AM").
    private var subtitle: String {
        let detail = main.map { Self.lowered($0.detail) } ?? "no reading yet"
        return section.account.plan.isEmpty ? Self.raised(detail) : "\(section.account.plan), \(detail)"
    }

    /// The window in front in large: "21 of 100 %", with its share in a pill. No reading: it says so.
    @ViewBuilder private var big: some View {
        if let level {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: level.label).font(look.ui(DashboardUsageMetrics.bigFont, .medium)).monospacedDigit().foregroundStyle(look.strong)
                Text("of 100 %").font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.muted)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    if let tint = level.tint { Circle().fill(tint).frame(width: 5, height: 5) }
                    Text(verbatim: "\(level.label)%")
                }
                .font(look.ui(DashboardMetrics.badgeFont, .medium))
                .monospacedDigit()
                .foregroundStyle(level.tint ?? look.body)
                .padding(.horizontal, 7)
                .frame(height: DashboardMetrics.badgeHeight)
                .background(level.tint?.opacity(0.16) ?? look.wash, in: RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
            }
        } else {
            Text("No reading yet").font(look.ui(DashboardMetrics.nameFont)).foregroundStyle(look.muted).frame(height: 31, alignment: .bottom)
        }
    }

    /// "5 hours" and "Week": which window the cards show in large, for every account at once, as the web's.
    private var windows: some View {
        HStack(spacing: 2) {
            ForEach(DashboardUsage.Window.allCases, id: \.self) { item in
                let on = item == window
                Button {
                    window = item
                } label: {
                    Text(item.title)
                        .font(look.ui(DashboardMetrics.smallFont))
                        .foregroundStyle(on ? look.strong : look.body)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.card)
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(look.hairlineStrong, lineWidth: 0.5))
                                    .shadow(color: look.shade(0.5), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("\(DashboardUsageID.account(section.account.name)).window.\(item.rawValue)")
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(look.wash))
        .fixedSize()
    }

    /// "Resets at 4:10 AM" → "resets at 4:10 AM", to follow a plan after a comma.
    static func lowered(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }

    static func raised(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

/// Another window of an account: its name and when it starts again at the left, how much is used at the right,
/// and its thin bar.
private struct DashboardUsageOther: View {
    let meter: UsageMeter
    let level: DashboardUsageLevel?
    let look: DashboardLook

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack { Text(verbatim: label).fixedSize(); Spacer(); value.fixedSize() }
                VStack(alignment: .leading, spacing: 4) { Text(verbatim: label); value }
            }
            .font(look.ui(DashboardMetrics.smallFont))
            .foregroundStyle(look.body)
            DashboardUsageBar(level: level, look: look, height: DashboardUsageMetrics.thinBar)
            if let level, let tint = level.tint {
                Text(verbatim: level.detail)
                    .font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(tint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "This week, resets Friday 9:00 AM"; a window whose detail says no time ("Counts toward the week too") keeps its name.
    private var label: String {
        let detail = meter.detail
        guard detail.hasPrefix("Resets") || detail == "Not started" || detail == "Reset not known" else { return meter.label }
        return "\(meter.label), \(DashboardUsageAccountCard.lowered(detail))"
    }

    @ViewBuilder private var value: some View {
        if let level {
            (Text(verbatim: level.label).foregroundStyle(level.tint ?? look.strong) + Text(" of 100 %").foregroundStyle(look.muted))
                .font(look.ui(DashboardMetrics.smallFont))
                .monospacedDigit()
        } else {
            Text("Not known").font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.muted)
        }
    }
}

/// A share of 100, empty when unknown.
private struct DashboardUsageBar: View {
    let level: DashboardUsageLevel?
    let look: DashboardLook
    let height: CGFloat

    var body: some View {
        GeometryReader { room in
            let share = CGFloat(level?.percent ?? 0) / 100
            ZStack(alignment: .leading) {
                Capsule().fill(look.wash)
                if share > 0 {
                    Capsule().fill(level?.tint ?? look.accent).frame(width: max(height, room.size.width * share))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - The selected period

/// Reported tokens by workspace or by chat: the most first, each with its count, its share and its bar. A row
/// the app knows opens its workspace or its chat.
private struct DashboardUsageDayCard: View {
    let title: String
    let rows: [DashboardUsageShare]
    let data: DashboardUsageData
    /// Each row has its agent's face: the chats.
    let marks: Bool
    let look: DashboardLook
    let id: String
    var explorer: DashboardWorkspaceBreakdown? = nil
    let open: (DashboardUsageShare) -> Void

    @State private var showAll = false
    @State private var expanded: String?

    var body: some View {
        let report = marks ? data.chats : data.workspaces
        let invalid = !marks && data.reportInterval != nil && explorer == nil
        let preview = DashboardUsageData.preview(rows)
        let visible = showAll || preview.isEmpty ? rows : preview
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).font(look.ui(DashboardMetrics.blockTitleFont, .medium)).foregroundStyle(look.strong)
                Spacer(minLength: 0)
                if !invalid, explorer?.isOpen != true, let total = report.total {
                    Text("\(UsageBoard.tokensText(total)) tokens")
                        .font(look.ui(DashboardMetrics.smallFont)).monospacedDigit().foregroundStyle(look.muted)
                        .help(total.formatted())
                }
            }
            if !invalid, explorer?.isOpen != true, !report.note.isEmpty {
                Text(report.note)
                    .font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }
            if let explorer, !rows.isEmpty {
                explorer.id(explorer.revision).padding(.top, 10)
            }
            if invalid {
                Text("This workspace report couldn’t be verified. Refresh usage on this Mac.")
                    .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.soft)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 14)
            } else if rows.isEmpty {
                Text(empty)
                    .font(look.ui(DashboardMetrics.bodyFont))
                    .foregroundStyle(look.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            } else if explorer?.isOpen != true {
                LazyVStack(spacing: 2) {
                    ForEach(visible) { row in
                        HStack(spacing: 0) {
                            DashboardUsageDayRow(row: row, marks: marks, look: look) { open(row) }
                            Button {
                                expanded = expanded == row.id ? nil : row.id
                            } label: {
                                Image(systemName: expanded == row.id ? "chevron.down" : "chevron.right")
                                    .font(look.ui(DashboardMetrics.smallFont))
                                    .foregroundStyle(look.soft)
                                    .frame(width: DashboardUsageMetrics.rowMark, height: DashboardUsageMetrics.rowMark)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Usage details for \(row.title)")
                            .help("Show usage details")
                        }
                        if expanded == row.id {
                            DashboardUsageDetails(row: row.value, look: look)
                        }
                    }
                }
                .padding(.top, 10)
                .padding(.horizontal, -8)
                if !preview.isEmpty && rows.count > preview.count {
                    Button(showAll ? "Show fewer" : "Show all \(rows.count)") {
                        showAll.toggle()
                        expanded = nil
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(look.accent)
                    .padding(.top, 10)
                }
            }
        }
        .padding(DashboardUsageMetrics.pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }

    /// While asked, after a refusal, or a day with no tokens yet.
    private var empty: String {
        if data.loadingRows { return "Reading usage…" }
        if !data.dayError.isEmpty { return data.dayError }
        return data.asked ? "No usage for this period." : "Not asked yet."
    }
}

private struct DashboardUsageDayRow: View {
    let row: DashboardUsageShare
    let marks: Bool
    let look: DashboardLook
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    if marks { DashboardAgentMark(id: row.id, look: look, size: DashboardUsageMetrics.rowMark) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title).font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(row.opens ? look.strong : look.body).lineLimit(1)
                        if !row.detail.isEmpty {
                            Text(row.detail).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.muted).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(UsageBoard.tokensText(row.tokens)).font(look.ui(DashboardMetrics.bodyFont)).monospacedDigit().foregroundStyle(look.strong)
                    if let share = row.share {
                        Text("\(share)%")
                            .font(look.ui(DashboardMetrics.smallFont))
                            .monospacedDigit()
                            .foregroundStyle(look.muted)
                            .frame(width: DashboardUsageMetrics.shareWidth, alignment: .trailing)
                    }
                }
                if let share = row.share {
                    GeometryReader { room in
                        ZStack(alignment: .leading) {
                            Capsule().fill(look.wash)
                            Capsule().fill(look.accent.opacity(0.8)).frame(width: room.size.width * CGFloat(share) / 100)
                        }
                    }
                    .frame(height: 3)
                    .padding(.leading, marks ? DashboardUsageMetrics.rowMark + 10 : 0)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering && row.opens ? look.tint : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!row.opens)
        .onHover { hovering = $0 }
        .help(row.opens ? (marks ? "Open this chat" : "Open this workspace") : "Bastion no longer knows it")
        .accessibilityIdentifier(DashboardUsageID.row(row.id))
    }
}

struct DashboardUsageDetails: View {
    let row: UsageRowValue
    let look: DashboardLook

    var body: some View {
        Grid(alignment: .leading) {
            ForEach(UsageBoard.bucketNames.indices, id: \.self) { index in
                line(UsageBoard.bucketNames[index], row.buckets[index]?.formatted() ?? "Not reported")
            }
            Divider()
            line("Turns", row.turns.formatted())
            line("Shared turns", row.sharedTurns.formatted())
            line("Duration", WorkspaceBreakdown.groupedDuration(row.durationMs, exact: false) ?? "Not reported")
            line("Reported cost", row.reportedCost.map(WorkspaceSpend.reportedDollars) ?? "Not available")
        }
        .font(look.ui(DashboardMetrics.smallFont))
        .padding(DashboardUsageMetrics.pad)
        .background(RoundedRectangle(cornerRadius: 8).fill(look.wash))
    }

    private func line(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(look.soft)
            Text(value).monospacedDigit().foregroundStyle(look.strong).frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

// MARK: - The history

/// The limit history of the week: A928's ledger, which starts on its view "Limits" and asks for another view
/// when the owner picks it; "Show in Settings" opens the Usage page of Settings.
private struct DashboardUsageHistory: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var usage: DashboardUsage

    var body: some View {
        let look = model.look
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Limit history").font(look.ui(DashboardMetrics.blockTitleFont, .medium)).foregroundStyle(look.strong)
                    Text("Each limit of each account over the last 7 days, with its resets.")
                        .font(look.ui(DashboardMetrics.smallFont))
                        .foregroundStyle(look.muted)
                }
                Spacer(minLength: 0)
                DashboardSmallButton(title: "Show in Settings", look: look) { usage.openSettings() }
                    .accessibilityIdentifier(DashboardUsageID.settings)
            }
            UsageLedgerView(model: usage.ledger, tokens: look.tokens) { usage.send($0) }
                .frame(height: UsageLedger.height)
                .padding(.top, 14)
        }
        .padding(DashboardUsageMetrics.pad)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardUsageID.history)
    }
}

// MARK: - The window

/// Tells the page its window, and calls `onKey` each time that window becomes key again: A928's key watcher
/// (`UsageKeyWatcherView`) inside a view that knows its window.
private struct DashboardUsageWatcher: NSViewRepresentable {
    let onWindow: @MainActor (NSWindow?) -> Void
    let onKey: @MainActor () -> Void

    func makeNSView(context: Context) -> DashboardUsageWindowView {
        DashboardUsageWindowView(onWindow: onWindow, onKey: onKey)
    }

    func updateNSView(_ view: DashboardUsageWindowView, context: Context) {
        view.onWindow = onWindow
        view.watcher.onKey = onKey
    }
}

final class DashboardUsageWindowView: NSView {
    let watcher: UsageKeyWatcherView
    var onWindow: @MainActor (NSWindow?) -> Void

    init(onWindow: @escaping @MainActor (NSWindow?) -> Void, onKey: @escaping @MainActor () -> Void) {
        self.onWindow = onWindow
        watcher = UsageKeyWatcherView(onKey: onKey)
        super.init(frame: .zero)
        addSubview(watcher)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindow(window)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
