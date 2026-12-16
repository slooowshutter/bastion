import BastionKit
import SwiftUI

// Card A931 (the stub), card A928 (built). The Usage page, the web's `UsageSection` (v11-palette.tsx 1387) under
// its title "Your usage": the line that says how the week goes, each Claude account under its `Heading` with its
// three `UsageRow`s and their `Bar`s, the week by workspace, then the ledger and the limit history of what was the
// usage sheet (`UsageLedger`), in the page's look. It reads the app's usage (`model.app?.usage`,
// `UsageController`), which it asks when it shows; with no app, the usage of `UsageFixture`.
//
// Card A949: the web's "Limits" (`section: "usage"`): "Switch accounts at the limit", for the organization of the
// selected workspace, which writes what the Account page's "Change account at a limit" writes (`AccountLimitRows`,
// in `AccountPage.swift`). A4537's warning is a local choice, independent of the organization's policy.

extension SettingsPage {
    static let usage = SettingsPage(
        id: .usage, label: "Usage", glyph: .gauge, category: "Usage",
        rows: { model in
            UsagePageRows.all + (model.app == nil ? [] : [AccountLimitRows.searchRow])
                + (model.app?.chat.defaults == nil ? [] : [UsageWarning.row])
        },
        view: { model in AnyView(UsagePageView(model: model)) },
        results: { model, found in AnyView(UsagePageView(model: model, found: Set(found.map(\.id)))) },
        store: { UsageWarning.of($0.app) })
}

/// The rows of the page that the window's search and the command bar find ("Usage: This week").
enum UsagePageRows {
    static let fiveHour = "usage.fiveHour"
    static let week = "usage.week"
    static let fable = "usage.fable"
    static let workspaces = "usage.workspaces"
    /// The ledger's views, by `UsageView`.
    static func view(_ view: UsageView) -> String { "usage.view.\(view.rawValue)" }

    static let all: [SettingsPage.Row] = [
        SettingsPage.Row(
            id: fiveHour, label: "5-hour window", description: "How much of each Claude account’s 5-hour window is used, and when it starts again.",
            keywords: "limit session rate account claude reset"),
        SettingsPage.Row(
            id: week, label: "This week", description: "How much of each account’s weekly limit is used, and when it resets.",
            keywords: "limit weekly rate account claude reset"),
        SettingsPage.Row(id: fable, label: "Fable this week", description: "Counts toward the week too.", keywords: "limit weekly model account claude"),
        SettingsPage.Row(id: workspaces, label: "This week by workspace", description: "The week’s tokens, by workspace.", keywords: "tokens share"),
        SettingsPage.Row(
            id: view(.tokens), label: "Tokens", description: "The tokens of each day or hour, by bucket, agent, account, model, organization or workspace.",
            keywords: "ledger history chart"),
        SettingsPage.Row(
            id: view(.limits), label: "Limit history", description: "Each limit of each account over time, with its resets.",
            keywords: "limits chart session week ledger"),
        SettingsPage.Row(
            id: view(.hours), label: "Hours of the week", description: "When the tokens go, or a limit rises, by weekday and hour.",
            keywords: "grid ledger history"),
        SettingsPage.Row(
            id: view(.turns), label: "Turns", description: "Each turn with its tokens, cost and time, and what it took of the limits.",
            keywords: "ledger history cost chat"),
        SettingsPage.Row(id: view(.tools), label: "Tools", description: "Each tool with its calls, failures, time and output.", keywords: "ledger history calls"),
    ]
}

/// The values of the page that `SettingsMetrics` does not have, each with the web's (`UsageSection`, `UsageRow`,
/// `Bar`, `Heading`, `Divider`).
enum UsagePageMetrics {
    /// The line of the week: `pb-4 text-[14.5px] leading-[1.5]`.
    static let lineFont: CGFloat = 14.5
    static let lineBottom: CGFloat = 16
    /// `Divider`: `my-1 h-px`.
    static let dividerSpacing: CGFloat = 4
    /// The organization after an account's name: `ml-2`; its plan at the right, 12.5.
    static let organizationGap: CGFloat = 8
    static let asideFont: CGFloat = 12.5
    /// `UsageRow`: `gap-6 py-2.5`, its words `w-[200px]` (13.5 on 20, then 12.5 on 18), the value `w-[76px]` 12.5.
    static let meterSpacing: CGFloat = 24
    static let meterPadding: CGFloat = 10
    static let labelWidth: CGFloat = 200
    static let detailLeading: CGFloat = 18
    static let valueWidth: CGFloat = 76
    /// A workspace's row: `py-2`.
    static let sharePadding: CGFloat = 8
    /// `Bar`: `h-[5px] rounded-full`, white at 0.08 behind, the blue at least 1.5 percent when above 0.
    static let barHeight: CGFloat = 5
    static let barLeast = 1.5
    /// Over the ledger, under its heading.
    static let ledgerTop: CGFloat = 8
}

/// Everything the page draws, from the app's usage or the fixture.
struct UsagePageData {
    var ledger: UsageSheetModel
    var summary: UsageSummary
    var accounts: [UsageAccount]
    var now: Date
    var timeZone: TimeZone

    var sections: [UsageAccountSection] { summary.sections(accounts: accounts, now: now, timeZone: timeZone) }
    var weekLine: String { summary.weekLine(accounts: accounts, now: now, timeZone: timeZone) }

    /// The title's note, as the web's: "3 accounts".
    static func note(_ count: Int) -> String? {
        count == 0 ? nil : count == 1 ? "1 account" : "\(count) accounts"
    }

    /// The Claude accounts of the organizations of the host whose work the window shows, in their order.
    @MainActor
    static func accounts(of app: AppModel?) -> [UsageAccount] {
        guard let app, let id = app.work.currentHostID, let host = app.work.workHost(id) else { return [] }
        return host.work.organizations.flatMap { organization in
            organization.accounts.filter { $0.agent == "claude" }.map { UsageAccount(name: $0.name, organization: organization.name) }
        }
    }
}

/// The page, or the rows a search found (`found`): from the app's usage, or the fixture with no app. A test may
/// give its own controller.
struct UsagePageView: View {
    @ObservedObject var model: SettingsModel
    var found: Set<String>?
    var usage: UsageController?

    var body: some View {
        if let usage = usage ?? model.app?.usage {
            UsageLivePage(model: model, usage: usage, found: found)
        } else {
            UsageFixturePage(model: model, found: found)
        }
    }
}

/// The app's usage: asked when the page shows and each time its window becomes key again (card A928b), drawn
/// again when it comes. The rows of a search ask nothing.
private struct UsageLivePage: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var usage: UsageController
    let found: Set<String>?

    var body: some View {
        let data = UsagePageData(
            ledger: usage.model ?? UsageSheetModel(), summary: usage.summary, accounts: UsagePageData.accounts(of: model.app), now: usage.now(),
            timeZone: usage.timeZone)
        if found == nil {
            UsagePageBody(model: model, data: data, found: nil) { usage.send($0) }
                .background(UsageKeyWatcher { usage.show() })
                .onAppear { usage.show() }
        } else {
            UsagePageBody(model: model, data: data, found: found) { usage.send($0) }
        }
    }
}

/// Calls `onKey` each time the window it is in becomes key: the Settings window brought back in front, at the
/// page (by the status bar, ⇧⌘U, or a click). Its own window only.
private struct UsageKeyWatcher: NSViewRepresentable {
    let onKey: @MainActor () -> Void

    func makeNSView(context: Context) -> UsageKeyWatcherView {
        UsageKeyWatcherView(onKey: onKey)
    }

    func updateNSView(_ view: UsageKeyWatcherView, context: Context) {
        view.onKey = onKey
    }
}

final class UsageKeyWatcherView: NSView {
    var onKey: @MainActor () -> Void

    init(onKey: @escaping @MainActor () -> Void) {
        self.onKey = onKey
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // An observer by selector goes with this view; one window at a time.
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(becameKey(_:)), name: NSWindow.didBecomeKeyNotification, object: window)
    }

    @objc private func becameKey(_ note: Notification) {
        onKey()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The fixture's usage. Its tabs and pickers change what the ledger shows, with nothing to ask.
private struct UsageFixturePage: View {
    @ObservedObject var model: SettingsModel
    let found: Set<String>?
    @State private var ledger = UsageFixture.ledger

    var body: some View {
        let data = UsagePageData(
            ledger: ledger, summary: UsageFixture.summary, accounts: UsageFixture.accounts, now: UsageFixture.now, timeZone: UsageFixture.timeZone)
        UsagePageBody(model: model, data: data, found: found) { action in
            var next = ledger
            switch action {
            case .selectView(let view): next.view = view
            case .selectSplit(let split): next.split = split
            case .selectGrain(let grain): next.grain = grain
            case .selectRange(let range): next.range = range
            case .selectGridSource(let source): next.gridSource = source
            case .openChat: return
            }
            // What a host would answer for those picks.
            var answer = UsageFixture.ledger(next.view, split: next.split, grain: next.grain)
            answer.range = next.range
            answer.gridSource = next.gridSource
            ledger = answer
        }
    }
}

/// The page itself, or the rows a search found.
private struct UsagePageBody: View {
    @ObservedObject var model: SettingsModel
    let data: UsagePageData
    let found: Set<String>?
    let onAction: @MainActor (UsageSheetAction) -> Void

    var body: some View {
        let tokens = model.tokens
        let sections = data.sections
        if let found {
            results(found, sections: sections, tokens: tokens)
        } else {
            SettingsPane(model: model, title: "Your usage", note: UsagePageData.note(sections.count)) {
                Text(data.weekLine)
                    .foregroundStyle(Color(tokens.text))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, UsagePageMetrics.lineFont)
                    .padding(.bottom, UsagePageMetrics.lineBottom)
                    .accessibilityIdentifier("usage.weekLine")
                UsageDivider(tokens: tokens)
                ForEach(Array(sections.enumerated()), id: \.element.account.name) { index, section in
                    UsageAccountHeading(section: section, first: index == 0, tokens: tokens)
                    ForEach(section.meters, id: \.label) { meter in
                        let meterRow = UsagePageRows.all.first { $0.label == meter.label }?.id
                        // Card A960: the row of a meter washes each account's; the first account's carries its id.
                        UsageMeterRow(label: meter.label, detail: meter.detail, percent: meter.percent, tokens: tokens)
                            .settingsRow(meterRow ?? "", model: model, identifies: index == 0 && meterRow != nil)
                    }
                }
                AccountLimitRows(model: model)
                if let warning = UsageWarning.of(model.app) {
                    UsageWarningRow(model: model, warning: warning)
                }
                shares(tokens)
                VStack(alignment: .leading, spacing: 0) {
                    SettingsHeading(title: "History", tokens: tokens) { EmptyView() }
                    UsageLedgerView(model: data.ledger, tokens: tokens, onAction: onAction)
                        .frame(height: UsageLedger.height)
                        .padding(.top, UsagePageMetrics.ledgerTop)
                }
                // Card A960: each view of the ledger is a row of the page: the history is brought into view, washed,
                // and shows that view.
                .settingsRow(flashedView.map(UsagePageRows.view) ?? UsagePageRows.view(.tokens), model: model, identifies: false)
                .background(alignment: .top) {
                    VStack(spacing: 0) {
                        ForEach(UsageView.allCases, id: \.self) { view in
                            Color.clear.frame(height: 0).id(UsagePageRows.view(view))
                        }
                    }
                }
                .onAppear { showFlashedView() }
                .onChange(of: model.flash) { showFlashedView() }
            }
        }
    }

    /// The view of the ledger whose row the window flashes; nil when none is.
    private var flashedView: UsageView? {
        UsageView.allCases.first { UsagePageRows.view($0) == model.flash }
    }

    /// The ledger shows the view that the window flashes.
    private func showFlashedView() {
        if let view = flashedView, view != data.ledger.view { onAction(.selectView(view)) }
    }

    @ViewBuilder private func shares(_ tokens: StyleTokens) -> some View {
        let shares = data.summary.workspaceShares
        if !shares.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SettingsHeading(title: "This week by workspace", tokens: tokens) { EmptyView() }
                ForEach(shares, id: \.workspaceID) { share in
                    UsageShareRow(title: share.title, share: share.share, tokens: tokens)
                }
            }
            .settingsRow(UsagePageRows.workspaces, model: model)
        }
    }

    /// The rows a search found: an account row shows that meter of each account; the week by workspace its
    /// list; a view of the ledger its words.
    @ViewBuilder private func results(_ found: Set<String>, sections: [UsageAccountSection], tokens: StyleTokens) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if found.contains(AccountLimitRows.searchRow.id) {
                AccountLimitRows(model: model, heading: false)
            }
            if found.contains(UsageWarning.row.id), let warning = UsageWarning.of(model.app) {
                UsageWarningRow(model: model, warning: warning)
            }
            ForEach(UsagePageRows.all.filter { found.contains($0.id) }, id: \.id) { row in
                switch row.id {
                case UsagePageRows.fiveHour, UsagePageRows.week, UsagePageRows.fable:
                    UsageResultLabel(text: row.label, tokens: tokens)
                    ForEach(sections, id: \.account.name) { section in
                        if let meter = section.meters.first(where: { $0.label == row.label }) {
                            UsageMeterRow(label: section.title, detail: meter.detail, percent: meter.percent, tokens: tokens)
                        }
                    }
                case UsagePageRows.workspaces:
                    UsageResultLabel(text: row.label, tokens: tokens)
                    ForEach(data.summary.workspaceShares, id: \.workspaceID) { share in
                        UsageShareRow(title: share.title, share: share.share, tokens: tokens)
                    }
                default:
                    UsageWordsRow(row: row, tokens: tokens)
                }
            }
        }
    }
}

/// `Divider`: the line color, one point, with `my-1`.
private struct UsageDivider: View {
    let tokens: StyleTokens

    var body: some View {
        Rectangle()
            .fill(tokens.lineShade)
            .frame(height: SettingsMetrics.line)
            .padding(.vertical, UsagePageMetrics.dividerSpacing)
    }
}

/// An account's `Heading`: its name, its organization in the quiet text, and its plan at the right.
private struct UsageAccountHeading: View {
    let section: UsageAccountSection
    let first: Bool
    let tokens: StyleTokens

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SettingsMetrics.titleSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: UsagePageMetrics.organizationGap) {
                Text(section.title).foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.headingFont, .medium)
                if !section.account.organization.isEmpty {
                    Text(section.account.organization).foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.headingFont)
                }
            }
            Spacer(minLength: 0)
            if !section.account.plan.isEmpty {
                Text(section.account.plan).foregroundStyle(Color(tokens.soft)).text(tokens, UsagePageMetrics.asideFont)
            }
        }
        .padding(.top, first ? 0 : SettingsMetrics.headingTop)
        .padding(.bottom, SettingsMetrics.headingBottom)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// `UsageRow`: what it is and when it resets, the bar, and how much is used.
private struct UsageMeterRow: View {
    let label: String
    let detail: String
    let percent: Int?
    let tokens: StyleTokens

    var body: some View {
        HStack(spacing: UsagePageMetrics.meterSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label).foregroundStyle(Color(tokens.text)).lineLimit(1).text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                Text(detail).foregroundStyle(Color(tokens.soft)).lineLimit(1).text(tokens, SettingsMetrics.descriptionFont, leading: UsagePageMetrics.detailLeading)
            }
            .frame(width: UsagePageMetrics.labelWidth, alignment: .leading)
            UsageBar(percent: Double(percent ?? 0))
            Text(percent.map { "\($0)% used" } ?? "Not known")
                .foregroundStyle(Color(tokens.soft))
                .font(tokens.ui(UsagePageMetrics.asideFont).monospacedDigit())
                .lineLimit(1)
                .frame(width: UsagePageMetrics.valueWidth, alignment: .trailing)
        }
        .padding(.vertical, UsagePageMetrics.meterPadding)
        .accessibilityElement(children: .combine)
    }
}

/// A workspace and its share of the week's tokens.
private struct UsageShareRow: View {
    let title: String
    let share: Int
    let tokens: StyleTokens

    var body: some View {
        HStack(spacing: UsagePageMetrics.meterSpacing) {
            Text(title)
                .foregroundStyle(Color(tokens.text))
                .font(tokens.ui(SettingsMetrics.labelFont))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: UsagePageMetrics.labelWidth, alignment: .leading)
            UsageBar(percent: Double(share))
            Text("\(share)%")
                .foregroundStyle(Color(tokens.soft))
                .font(tokens.ui(UsagePageMetrics.asideFont).monospacedDigit())
                .frame(width: UsagePageMetrics.valueWidth, alignment: .trailing)
        }
        .padding(.vertical, UsagePageMetrics.sharePadding)
        .accessibilityElement(children: .combine)
    }
}

/// Among the results, the row a list of meters is of ("This week"), over them.
private struct UsageResultLabel: View {
    let text: String
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .foregroundStyle(Color(tokens.soft))
            .text(tokens, SettingsMetrics.descriptionFont, .medium)
            .padding(.top, SettingsMetrics.rowPadding)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A view of the ledger among the results: its name and what it shows.
private struct UsageWordsRow: View {
    let row: SettingsPage.Row
    let tokens: StyleTokens

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(row.label).foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
            if let description = row.description {
                Text(description)
                    .foregroundStyle(Color(tokens.soft))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                    .padding(.top, SettingsMetrics.descriptionGap)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

/// `Bar`: a track of white at 0.08, the settings' blue over it, at least 1.5 percent when above 0.
struct UsageBar: View {
    let percent: Double

    var body: some View {
        GeometryReader { room in
            let share = min(100, percent > 0 ? max(percent, UsagePageMetrics.barLeast) : 0) / 100
            ZStack(alignment: .leading) {
                Capsule().fill(Color(SettingsMetrics.white, alpha: UsageLedgerMetrics.trackAlpha))
                Capsule().fill(Color(SettingsMetrics.blue)).frame(width: room.size.width * share)
            }
        }
        .frame(height: UsagePageMetrics.barHeight)
        .accessibilityHidden(true)
    }
}

/// A928's ledger in a theme (the Usage page's, the Dashboard's): its tabs and pickers send what the owner did to
/// `onAction`.
struct UsageLedgerView: NSViewRepresentable {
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
