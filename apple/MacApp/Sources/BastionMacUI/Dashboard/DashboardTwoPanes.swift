import BastionKit
import SwiftUI

// Card A1002. What the pages Ideas and Feedback share, in the look of "Needs
// you" (card A959): a bar over the page (its filters, Refresh), then the list
// on the left and the item in front on the right, side by side from 820 wide,
// each pane scrolling; narrower, the item goes under the list and the page
// scrolls. A list can hold hundreds of rows (an engine sends up to a thousand
// ideas): narrower, the list scrolls in a box of its own, at most 40 percent
// of the tab high, so the item under it stays in reach. With nothing to list,
// one pane says why in their place.

/// The bar, the list and the item in front, laid out as "Needs you" lays out its two panes.
struct DashboardTwoPanes<Top: View, List: View, Front: View, Empty: View>: View {
    let look: DashboardLook
    /// Nothing to list: `empty` fills the place of the two panes.
    let isEmpty: Bool
    @ViewBuilder var top: () -> Top
    @ViewBuilder var list: () -> List
    @ViewBuilder var front: () -> Front
    @ViewBuilder var empty: () -> Empty

    var body: some View {
        GeometryReader { proxy in
            let inner = max(0, min(proxy.size.width, DashboardMetrics.column) - 2 * DashboardMetrics.columnInset)
            if proxy.size.width >= NeedsYouMetrics.splitFrom {
                let listWidth = min(NeedsYouMetrics.listMax, max(NeedsYouMetrics.listMin, inner * NeedsYouMetrics.listShare))
                VStack(alignment: .leading, spacing: NeedsYouMetrics.gap) {
                    top()
                    if isEmpty {
                        empty()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .needsYouSurface(look)
                    } else {
                        HStack(alignment: .top, spacing: NeedsYouMetrics.gap) {
                            ScrollView(.vertical) { list() }
                                .frame(width: listWidth)
                                .frame(maxHeight: .infinity, alignment: .top)
                                .needsYouSurface(look)
                                .quietPaneLine(look)
                            ScrollView(.vertical) { front() }
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                .needsYouSurface(look)
                        }
                    }
                }
                .frame(width: inner)
                .padding(.top, NeedsYouMetrics.top)
                .padding(.bottom, NeedsYouMetrics.bottom)
                .dashboardColumn()
            } else {
                // A narrow tab: the item under the list, the page scrolling.
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: NeedsYouMetrics.gap) {
                        top()
                        if isEmpty {
                            empty().frame(maxWidth: .infinity).frame(minHeight: 320).needsYouSurface(look)
                        } else {
                            DashboardCappedList(look: look, cap: max(DashboardTwoPanesMetrics.listCapMin, proxy.size.height * DashboardTwoPanesMetrics.listCapShare)) {
                                list()
                            }
                            .needsYouSurface(look)
                            front().needsYouSurface(look)
                        }
                    }
                    .frame(width: inner)
                    .padding(.top, NeedsYouMetrics.top)
                    .padding(.bottom, NeedsYouMetrics.bottom)
                    .dashboardColumn()
                }
            }
        }
    }
}

enum DashboardTwoPanesMetrics {
    /// A narrow tab: the list's box is at most this share of the tab's height, and never less than the minimum.
    static let listCapShare: CGFloat = 0.4
    static let listCapMin: CGFloat = 240
}

/// A list as high as its rows, up to `cap`; past it, it scrolls in its box, its foot fading into the pane so the
/// rows under it show they are there.
private struct DashboardCappedList<Content: View>: View {
    let look: DashboardLook
    let cap: CGFloat
    @ViewBuilder var content: () -> Content
    /// The rows' height, as last laid out; nil before.
    @State private var height: CGFloat?

    var body: some View {
        ScrollView(.vertical) {
            content()
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { height = proxy.size.height }
                            .onChange(of: proxy.size.height) { _, value in height = value }
                    })
        }
        .frame(height: min(height ?? cap, cap))
        .overlay(alignment: .bottom) {
            if (height ?? cap) > cap + 1 {
                // The pane's own fill (`needsYouSurface`), from clear.
                let fill = DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet)
                LinearGradient(colors: [fill.opacity(0), fill], startPoint: .top, endPoint: .bottom)
                    .frame(height: 28)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The item in front at its reading width: 640 at most, in the middle of its pane, as "Needs you" shows its item.
struct DashboardFrontColumn<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NeedsYouMetrics.frontInset)
            .padding(.top, 22)
            .padding(.bottom, 32)
            .frame(maxWidth: NeedsYouMetrics.front + 2 * NeedsYouMetrics.frontInset)
            .frame(maxWidth: .infinity)
    }
}

/// "Refresh": the lists of every connected Mac read again. While a read is on its way it turns, and a click starts
/// it again.
struct DashboardRefreshButton: View {
    let look: DashboardLook
    let isLoading: Bool
    let id: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                ZStack {
                    if isLoading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold)).foregroundStyle(look.body)
                    }
                }
                .frame(width: 14, height: 14)
                Text("Refresh").font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.strong)
            }
            .padding(.leading, 9)
            .padding(.trailing, 11)
            .frame(height: DashboardMetrics.filterHeight + 4)
            .background(RoundedRectangle(cornerRadius: DashboardMetrics.filterRadius, style: .continuous).fill(hovering ? look.card : look.wash))
            .overlay(RoundedRectangle(cornerRadius: DashboardMetrics.filterRadius, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Read the list of every connected Mac again")
        .accessibilityLabel(isLoading ? "Refreshing" : "Refresh")
        .accessibilityIdentifier(id)
    }
}

/// A filter of the page: its choices, each with its count, the one on raised (Mission Control's filter).
struct DashboardSegments<Value: Hashable>: View {
    let look: DashboardLook
    let values: [Value]
    let selection: Value
    let label: (Value) -> String
    let count: (Value) -> Int
    let id: (Value) -> String
    let pick: (Value) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(values, id: \.self) { value in
                let on = value == selection
                Button {
                    pick(value)
                } label: {
                    HStack(spacing: 6) {
                        Text(label(value)).foregroundStyle(on ? look.strong : look.body)
                        Text("\(count(value))").monospacedDigit().foregroundStyle(look.muted)
                    }
                    .font(look.ui(DashboardMetrics.bodyFont))
                    .padding(.horizontal, 10)
                    .frame(height: DashboardMetrics.filterHeight)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: DashboardMetrics.filterItemRadius, style: .continuous).fill(look.card)
                                .overlay(
                                    RoundedRectangle(cornerRadius: DashboardMetrics.filterItemRadius, style: .continuous).strokeBorder(look.hairlineStrong, lineWidth: 0.5))
                                .shadow(color: look.shade(0.5), radius: 2, y: 2)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier(id(value))
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: DashboardMetrics.filterRadius, style: .continuous).fill(look.wash))
        .fixedSize()
    }
}

/// The head of a group of rows: its title and its count, quiet.
struct DashboardListHead: View {
    let title: String
    let count: Int?
    let look: DashboardLook

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            if let count { Text("\(count)").monospacedDigit().opacity(0.7) }
        }
        .font(look.ui(12))
        .foregroundStyle(look.soft)
        .padding(.leading, 10)
        .frame(height: NeedsYouMetrics.groupHead)
    }
}

/// The Macs whose list could not be read: the ones not connected, quiet; the ones that refused, in red.
struct DashboardHostNotes: View {
    let notes: [DashboardHostNote]
    let look: DashboardLook

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(notes) { note in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: note.isError ? "exclamationmark.circle" : "wifi.slash")
                        .font(.system(size: 11, weight: .medium))
                    Text(note.text).fixedSize(horizontal: false, vertical: true)
                }
                .font(look.ui(12))
                .foregroundStyle(note.isError ? look.red : look.soft)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("dashboard.hostNotes")
    }
}

/// A pane with nothing in it: its mark, its title and why (affectUI's EmptyState, bare, as "Needs you" has it).
struct DashboardPaneEmpty<Extra: View>: View {
    let look: DashboardLook
    let glyph: String
    let title: String
    let text: String
    /// While a read is on its way: a turning mark in place of `glyph`.
    var isLoading = false
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: glyph)
                        .font(.system(size: DashboardMetrics.emptyGlyph - 2, weight: .regular))
                        .foregroundStyle(Color(look.tokens.text, alpha: 0.49))
                }
            }
            .frame(width: DashboardMetrics.emptyIcon, height: DashboardMetrics.emptyIcon)
            .background(RoundedRectangle(cornerRadius: DashboardMetrics.emptyIconRadius, style: .continuous).fill(look.wash))
            Text(title).font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong).padding(.top, 16)
            Text(text)
                .font(look.ui(DashboardMetrics.bodyFont))
                .foregroundStyle(Color(look.tokens.text, alpha: 0.49))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: DashboardMetrics.emptyText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            extra()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// A row of a list: the press wash when it is in front, the theme's tint under the pointer (the rows of "Needs you").
    func dashboardRow(_ look: DashboardLook, isOn: Bool, hovering: Bool) -> some View {
        background(
            RoundedRectangle(cornerRadius: NeedsYouMetrics.rowRadius, style: .continuous)
                .fill(isOn ? Color(look.tokens.text, alpha: look.tokens.pressAlpha) : hovering ? look.tint : Color.clear))
    }
}

/// A quiet button of a pane: its word (and a mark), a wash under the pointer (the web's ghost button).
struct DashboardGhostButton: View {
    let title: String
    var glyph: String?
    let look: DashboardLook
    let id: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                if let glyph { Image(systemName: glyph).font(.system(size: 10, weight: .semibold)).foregroundStyle(look.soft) }
            }
            .font(look.ui(12.5, .medium)).foregroundStyle(look.strong)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? look.tint : look.wash))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(id)
    }
}

/// The words of a moment, at the Dashboard's clock and time zone.
@MainActor
enum DashboardDates {
    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }

    private static func calendar(_ model: DashboardModel) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = model.timeZone
        return calendar
    }

    /// A row's date: its time today and yesterday, its weekday within the week, else "3 Nov" ("3 Nov 2025" in
    /// another year).
    static func short(_ ms: Int64, in model: DashboardModel) -> String {
        let date = date(ms)
        let calendar = calendar(model)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: model.now)).day ?? 0
        let style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: model.timeZone)
        if days <= 1 { return model.clock(of: date) }
        if days < 7 { return date.formatted(style.weekday(.wide)) }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: model.now)
        return date.formatted(sameYear ? style.day().month(.abbreviated) : style.day().month(.abbreviated).year())
    }

    /// "Thursday 12 November, 2:14 PM", with its year when not this year.
    static func long(_ ms: Int64, in model: DashboardModel) -> String {
        let date = date(ms)
        let calendar = calendar(model)
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: model.now)
        let style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: model.timeZone).weekday(.wide).day().month(.wide)
        return "\(date.formatted(sameYear ? style : style.year())), \(model.clock(of: date))"
    }

    /// How long ago: "18m ago", "Yesterday", "3 days ago" (the Dashboard's `ago`).
    static func ago(_ ms: Int64, in model: DashboardModel) -> String {
        model.ago(UInt64(max(0, ms)))
    }
}
