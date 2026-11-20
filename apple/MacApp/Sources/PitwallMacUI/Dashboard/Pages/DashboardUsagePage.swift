import AppKit
import PitwallKit
import SwiftUI

// Card A955 (the stub), card A968 (built). The Dashboard's Usage page (testing-ui/app/dashboard/pages/usage.tsx),
// from the app's own data only (`DashboardUsage`): the line that says how the week goes; one card for each Claude
// account (affectUI's Usage Meter) with its 5-hour window or its week in large, its other windows and their
// resets under it; the day's tokens by workspace and by chat, each row opening its workspace or its chat; and the
// limit history of the week, A928's ledger, with "Show in Settings". What the app does not keep is left out, and
// the page says so: which workspace took each window, what the day cost, the chats that go on by themselves at a
// reset, and which account new chats use.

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

/// A card of the page's rows.
private enum DashboardUsageCell: Identifiable {
    case account(UsageAccountSection)
    case workspaces, chats

    var id: String {
        switch self {
        case .account(let section): "account-\(section.account.name)"
        case .workspaces: "workspaces"
        case .chats: "chats"
        }
    }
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

    /// What the page leaves out, and why.
    static let leftOut =
        "Left out, because Pitwall does not keep them: which workspace took each window of an account, and what the day cost. The chats that wait for a reset are on Needs you, and which account new chats use is set in Settings, on the Account page."

    var body: some View {
        if usage.data.notConnected {
            // Card A974: no app yet, and not the fixture: nothing made up.
            DashboardNotConnected(look: look)
                .background(DashboardUsageWatcher(onWindow: { usage.hostWindow = $0 }, onKey: { usage.show() }))
                .onAppear { usage.show() }
                .accessibilityIdentifier(DashboardUsageID.page)
        } else {
            page
        }
    }

    private var page: some View {
        GeometryReader { proxy in
            let inner = max(0, min(proxy.size.width, DashboardMetrics.column) - 2 * DashboardMetrics.columnInset)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
                    summary
                    cards(width: inner)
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
    private var summary: some View {
        Text(usage.data.asked && !usage.data.isLoading || !usage.data.summary.points.isEmpty ? usage.data.weekLine : "Asking for the usage of each account…")
            .font(look.ui(DashboardUsageMetrics.lineFont))
            .foregroundStyle(look.strong)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: DashboardUsageMetrics.lineWidth, alignment: .leading)
            .padding(.horizontal, 2)
            .padding(.top, 2)
            .accessibilityIdentifier(DashboardUsageID.summary)
    }

    /// The accounts, then the day by workspace and by chat, in rows of three cards from 1040 points, of two from
    /// 720, of one under: a row's cards are as tall as its tallest, and the last row's cards share its width, so a
    /// third account sits beside the day by workspace and no cell stays empty. Two accounts keep a row of two.
    @ViewBuilder private func cards(width: CGFloat) -> some View {
        let sections = usage.data.sections
        let wide = width >= DashboardUsageMetrics.threeFrom ? 3 : width >= DashboardUsageMetrics.twoFrom ? 2 : 1
        let columns = sections.count == 2 ? min(wide, 2) : wide
        let cells = sections.map(DashboardUsageCell.account) + [.workspaces, .chats]
        let rows = stride(from: 0, to: cells.count, by: columns).map { Array(cells[$0 ..< min($0 + columns, cells.count)]) }
        ForEach(rows.indices, id: \.self) { index in
            HStack(alignment: .top, spacing: DashboardMetrics.gap) {
                ForEach(rows[index]) { cell in
                    switch cell {
                    case .account(let section): DashboardUsageAccountCard(section: section, window: $usage.window, look: look)
                    case .workspaces: workspaces
                    case .chats: chats
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var workspaces: some View {
        DashboardUsageDayCard(
            title: "Today by workspace", note: "Where the day’s tokens went, since midnight.", rows: usage.workspaceRows, data: usage.data,
            marks: false, look: look, id: DashboardUsageID.workspaces
        ) { row in usage.open(row, isChat: false) }
    }

    private var chats: some View {
        DashboardUsageDayCard(
            title: "Today by agent", note: "Each chat’s tokens of the day, with its workspace.", rows: usage.chatRows, data: usage.data, marks: true,
            look: look, id: DashboardUsageID.chats
        ) { row in usage.open(row, isChat: true) }
    }
}

// MARK: - An account

/// One Claude account (the web's Usage Meter): its name and organization, its plan where the app knows it, the
/// window in front in large with its reset, and each other window under it with its bar and its reset.
private struct DashboardUsageAccountCard: View {
    let section: UsageAccountSection
    @Binding var window: DashboardUsage.Window
    let look: DashboardLook

    private var main: UsageMeter? {
        section.meters.first { $0.label == UsageSummary.label(of: window.key) }
    }

    private var others: [UsageMeter] {
        section.meters.filter { $0.label != main?.label }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(look.ui(DashboardMetrics.nameFont, .medium)).foregroundStyle(look.strong).lineLimit(1)
                    Text(subtitle).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                windows
            }
            big.padding(.top, 14)
            DashboardUsageBar(percent: main?.percent, look: look, height: DashboardUsageMetrics.bar).padding(.top, 10)
            if !others.isEmpty {
                Rectangle().fill(look.line).frame(height: 0.5).padding(.top, 16).padding(.bottom, 4)
                ForEach(others, id: \.label) { meter in
                    DashboardUsageOther(meter: meter, look: look).padding(.top, 10)
                }
            }
            Spacer(minLength: 0)
            if let percent = main?.percent {
                Rectangle().fill(look.line).frame(height: 0.5).padding(.top, 16)
                Text("\(max(0, 100 - percent)) % left")
                    .font(look.ui(DashboardMetrics.smallFont))
                    .monospacedDigit()
                    .foregroundStyle(look.muted)
                    .padding(.top, 12)
            }
        }
        .padding(DashboardUsageMetrics.pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardUsageID.account(section.account.name))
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
        if let percent = main?.percent {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(percent)").font(look.ui(DashboardUsageMetrics.bigFont, .medium)).monospacedDigit().foregroundStyle(look.strong)
                Text("of 100 %").font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.muted)
                Spacer(minLength: 0)
                Text("\(percent)%")
                    .font(look.ui(DashboardMetrics.badgeFont, .medium))
                    .monospacedDigit()
                    .foregroundStyle(percent >= 100 ? look.amber : look.body)
                    .padding(.horizontal, 7)
                    .frame(height: DashboardMetrics.badgeHeight)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(percent >= 100 ? Color(DashboardLook.amber, alpha: 0.16) : look.wash))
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
    let look: DashboardLook

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.body).lineLimit(1).truncationMode(.tail)
                if (meter.percent ?? 0) >= 100 {
                    Circle().fill(look.amber).frame(width: 5, height: 5).accessibilityLabel("At its limit")
                }
                Spacer(minLength: 8)
                value
            }
            DashboardUsageBar(percent: meter.percent, look: look, height: DashboardUsageMetrics.thinBar)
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
        if let percent = meter.percent {
            (Text("\(percent)").foregroundStyle(percent >= 100 ? look.amber : look.strong) + Text(" of 100 %").foregroundStyle(look.muted))
                .font(look.ui(DashboardMetrics.smallFont))
                .monospacedDigit()
        } else {
            Text("Not known").font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.muted)
        }
    }
}

/// A share of 100 on a track of the text at 6 percent: the accent, the amber at the limit, nothing when not known.
private struct DashboardUsageBar: View {
    let percent: Int?
    let look: DashboardLook
    let height: CGFloat

    var body: some View {
        GeometryReader { room in
            let share = CGFloat(min(100, max(0, percent ?? 0))) / 100
            ZStack(alignment: .leading) {
                Capsule().fill(look.wash)
                if share > 0 {
                    Capsule().fill((percent ?? 0) >= 100 ? look.amber : look.accent).frame(width: max(height, room.size.width * share))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - The day

/// The day's tokens by workspace or by chat: the most first, each with its count, its share and its bar. A row
/// the app knows opens its workspace or its chat.
private struct DashboardUsageDayCard: View {
    let title: String
    let note: String
    let rows: [DashboardUsageShare]
    let data: DashboardUsageData
    /// Each row has its agent's face: the chats.
    let marks: Bool
    let look: DashboardLook
    let id: String
    let open: (DashboardUsageShare) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).font(look.ui(DashboardMetrics.blockTitleFont, .medium)).foregroundStyle(look.strong)
                Spacer(minLength: 0)
                if let total = data.dayTokens, !rows.isEmpty {
                    Text("\(UsageBoard.tokensText(total)) tokens").font(look.ui(DashboardMetrics.smallFont)).monospacedDigit().foregroundStyle(look.muted)
                }
            }
            Text(note).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.muted).padding(.top, 2)
            if rows.isEmpty {
                Text(empty)
                    .font(look.ui(DashboardMetrics.bodyFont))
                    .foregroundStyle(look.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            } else {
                VStack(spacing: 2) {
                    ForEach(rows) { row in
                        DashboardUsageDayRow(row: row, marks: marks, look: look) { open(row) }
                    }
                }
                .padding(.top, 10)
                .padding(.horizontal, -8)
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
        if data.isLoading { return "Asking for the day’s tokens…" }
        if !data.dayError.isEmpty { return data.dayError }
        return data.asked ? "No tokens yet today." : "Not asked yet."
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
                    Text("\(row.share)%")
                        .font(look.ui(DashboardMetrics.smallFont))
                        .monospacedDigit()
                        .foregroundStyle(look.muted)
                        .frame(width: DashboardUsageMetrics.shareWidth, alignment: .trailing)
                }
                GeometryReader { room in
                    ZStack(alignment: .leading) {
                        Capsule().fill(look.wash)
                        Capsule().fill(look.accent.opacity(0.8)).frame(width: max(3, room.size.width * CGFloat(row.share) / 100))
                    }
                }
                .frame(height: 3)
                .padding(.leading, marks ? DashboardUsageMetrics.rowMark + 10 : 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering && row.opens ? look.tint : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!row.opens)
        .onHover { hovering = $0 }
        .help(row.opens ? (marks ? "Open this chat" : "Open this workspace") : "Pitwall no longer knows it")
        .accessibilityIdentifier(DashboardUsageID.row(row.id))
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
            DashboardUsageLedger(model: usage.ledger, tokens: look.tokens) { usage.send($0) }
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

/// A928's ledger in the Dashboard's theme: its tabs and pickers send what the owner did to `onAction`.
private struct DashboardUsageLedger: NSViewRepresentable {
    let model: UsageSheetModel
    let tokens: StyleTokens
    let onAction: @MainActor (UsageSheetAction) -> Void

    func makeNSView(context: Context) -> UsageLedger {
        let ledger = UsageLedger(model: model, tokens: tokens)
        ledger.onAction = onAction
        return ledger
    }

    func updateNSView(_ ledger: UsageLedger, context: Context) {
        ledger.onAction = onAction
        ledger.tokens = tokens
        if ledger.model != model { ledger.model = model }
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
