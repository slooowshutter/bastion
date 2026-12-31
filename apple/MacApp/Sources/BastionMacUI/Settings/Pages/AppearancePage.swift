import AppKit
import BastionKit
import Combine
import SwiftUI

// Card A941. The Appearance page, the web's `Rows` of the section `appearance` (v11-palette.tsx, with
// `SettingRow`; the rows in v11-settings.ts), with the rows the Mac can do: "Counts on tabs", which the dock's tab
// art reads (`DockTabArt`), and "Motion", which every place that moves reads (`Motion`). The web's other rows are
// left out: the default palette follows macOS, and only SF Pro ships ("Interface font").
// Card A951: "Chat text size", which the chat's list and composer read (`chatSize`), in the web's place.
// Part 22, card A2202: "Layout" (CONTRACTS-22.md 2.1), the first row, which writes `layout`.

extension SettingsPage {
    static let appearance = appearance(settings: nil)

    /// The page on these values; nil: the app's (`AppearanceSettings.current`). A test gives its own.
    static func appearance(settings: AppearanceSettings?) -> SettingsPage {
        SettingsPage(
            id: .appearance, label: "Appearance", glyph: .palette, category: "Appearance",
            rows: { model in AppearanceRow.all.map(\.row) + (model.app == nil ? [] : [HomeConnections.row]) },
            view: { model in AnyView(AppearancePageView(model: model, settings: settings ?? .current)) },
            results: { model, found in
                let ids = Set(found.map(\.id))
                return AnyView(VStack(alignment: .leading, spacing: 0) {
                    AppearanceRowList(model: model, settings: settings ?? .current, rows: AppearanceRow.all.filter { ids.contains($0.id) })
                    if ids.contains(HomeConnections.row.id) { HomeConnections(tokens: model.tokens, access: (settings ?? .current).home) }
                })
            },
            store: { _ in settings ?? .current })
    }
}

/// The values of the Appearance page, in `UserDefaults` under `settings.appearance.<id>`, the web's initial values
/// while none is saved. Each read goes to the defaults, so what reads a value sees a change at once.
@MainActor
final class AppearanceSettings: ObservableObject {
    let palettePreview = LocalSettingPreview()

    /// The values the app reads: in the app's defaults in the real app, in memory anywhere else (`SettingsDefaults`).
    /// A test puts its own in front, and these back, with no wait in between.
    static var current = AppearanceSettings(defaults: SettingsDefaults.app())

    /// A value of the page, by the web's id after "appearance.".
    enum Key: String, CaseIterable, Sendable {
        case chatSize, tabCounts, motion, layout

        var defaultsKey: String { "settings.appearance.\(rawValue)" }
    }

    private let defaults: UserDefaults
    let home: HomeAccess
    private var homeChanges: AnyCancellable?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        home = HomeAccess(defaults: defaults)
        homeChanges = home.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// "Counts on tabs": the changed files on the tab of Changes, the passed checks on the tab of Checks. A change
    /// lays the docks out again, so their tabs take it at once.
    var tabCounts: Bool {
        get { defaults.object(forKey: Key.tabCounts.defaultsKey) as? Bool ?? true }
        set {
            write(newValue, .tabCounts)
            for window in NSApp?.windows ?? [] { window.contentView.map(Self.layOutDocks) }
        }
    }

    /// Card A951. Posted by a change of `chatSize`, with the values as its object: each open chat's list and
    /// composer take the new size at once.
    static let chatSizeDidChange = Notification.Name("bastion.appearance.chatSizeDidChange")

    /// Card A951. "Chat text size": the size of the chat's text in points, one of `AppearanceRow.chatSizes` (the
    /// web's `--chat-size`, 13.5 at first). A saved value the page does not know reads as the web's.
    var savedChatSize: CGFloat {
        guard let saved = defaults.string(forKey: Key.chatSize.defaultsKey),
              AppearanceRow.chatSizes.contains(where: { $0.value == saved }),
              let size = Double(saved) else { return Self.defaultChatSize }
        return CGFloat(size)
    }

    var chatSize: CGFloat {
        get { palettePreview.value.flatMap { Double($0) }.map { CGFloat($0) } ?? savedChatSize }
        set {
            let value = Self.text(of: newValue)
            guard AppearanceRow.chatSizes.contains(where: { $0.value == value }) else { return }
            palettePreview.end()
            guard newValue != savedChatSize else { return }
            write(value, .chatSize)
            NotificationCenter.default.post(name: Self.chatSizeDidChange, object: self)
        }
    }

    static var defaultChatSize: CGFloat { Quiet.on ? 14.5 : Theme.Chat.textSize }

    /// A size as the page saves it: "13", "13.5".
    static func text(of size: CGFloat) -> String {
        size == size.rounded() ? String(Int(size)) : String(Double(size))
    }

    /// "Motion". A saved value the page does not know reads as the web's.
    var motion: Motion.Choice {
        get { defaults.string(forKey: Key.motion.defaultsKey).flatMap(Motion.Choice.init(rawValue:)) ?? .system }
        set { write(newValue.rawValue, .motion) }
    }

    /// Part 22 (CONTRACTS-22.md 2.1). Posted by a change of `layout`, with the values as its object: the Sidebar and
    /// the pages that have a Notion drawing draw again at once.
    static let layoutDidChange = Notification.Name("bastion.appearance.layoutDidChange")

    /// Part 22. "Layout": how the pages are built, the web's `appearance.layout` (`notion-layout/store.ts`). Classic
    /// at first. A saved value the app does not know reads as Classic.
    private var savedLayout: PageLayout {
        defaults.string(forKey: Key.layout.defaultsKey).flatMap(PageLayout.init(rawValue:)) ?? .classic
    }

    var layout: PageLayout {
        get {
            // The quiet design is drawn over the Sidebar and the pages of this layout only.
            if Quiet.on, self === Self.current { return .notion }
            return savedLayout
        }
        set {
            guard newValue != savedLayout else { return }
            write(newValue.rawValue, .layout)
            NotificationCenter.default.post(name: Self.layoutDidChange, object: self)
        }
    }

    private func write(_ value: Any, _ key: Key) {
        palettePreview.end()
        objectWillChange.send()
        defaults.set(value, forKey: key.defaultsKey)
    }

    /// A dock lays out its groups again, which measure their tabs again (`DockGroupView.update`).
    private static func layOutDocks(_ view: NSView) {
        if let dock = view as? DockView {
            dock.needsLayout = true
            return
        }
        view.subviews.forEach(layOutDocks)
    }
}

/// Card A944. "Restore the defaults" puts the web's values back; the docks lay their tabs out again.
extension AppearanceSettings: SettingsStore {
    var isChanged: Bool {
        savedChatSize != Self.defaultChatSize || !tabCounts || motion != .system || savedLayout != .classic
            || !home.enabled.isEmpty || home.classifier != .rules
    }

    func restore() {
        palettePreview.end()
        home.restore()
        if savedLayout != .classic { layout = .classic }
        if savedChatSize != Self.defaultChatSize { chatSize = Self.defaultChatSize }
        if !tabCounts { tabCounts = true }
        if motion != .system { motion = .system }
    }
}

extension AppearanceSettings {
    /// Part 22, card A2202. What the Layout row does with the choice clicked, by the web's value; a value it does not
    /// offer changes nothing.
    func pickLayout(_ value: String) {
        if let layout = PageLayout(rawValue: value) { self.layout = layout }
    }
}

/// Part 22 (CONTRACTS-22.md 2.1). How a page is built: Classic (cards) or Notion (Notion's style, our pages:
/// `design/notion-layout.md`). The raw value is the web's.
enum PageLayout: String, CaseIterable, Sendable {
    case classic, notion
}

/// One row of the page: the web's `Setting`, in its words and order.
struct AppearanceRow: Identifiable, Sendable {
    enum Control: Sendable {
        case toggle, motion, chatSize, layout
    }

    let key: AppearanceSettings.Key
    let label: String
    var description: String?
    /// More words that find it.
    var keywords = ""
    let control: Control

    /// The web's id, as `appearance.motion`.
    var id: String { "appearance.\(key.rawValue)" }

    var row: SettingsPage.Row {
        SettingsPage.Row(id: id, label: label, description: description, keywords: keywords)
    }

    /// The choices of "Motion", as the web names them.
    static let motions = [
        ThemeChoice(value: Motion.Choice.system.rawValue, label: "System"), ThemeChoice(value: Motion.Choice.less.rawValue, label: "Less"),
        ThemeChoice(value: Motion.Choice.full.rawValue, label: "Full"),
    ]

    /// Part 22, card A2202. The choices of "Layout", the web's `layouts` (notion-layout/store.ts), in the order of `PageLayout`.
    static let layouts = [
        ThemeChoice(value: PageLayout.classic.rawValue, label: "Classic", note: "Cards and panels, as the pages were first drawn."),
        ThemeChoice(value: PageLayout.notion.rawValue, label: "Notion", note: "Notion's style on our own pages: clean rows, tags, callouts and toggles."),
    ]

    /// Card A951. The choices of "Chat text size", as the web names them, in points.
    static var chatSizes: [ThemeChoice] {
        [
            ThemeChoice(value: "13", label: "Small"),
            ThemeChoice(value: "13.5", label: Quiet.on ? "Medium" : "Default"),
            ThemeChoice(value: "14.5", label: Quiet.on ? "Default" : "Large"),
            ThemeChoice(value: "15.5", label: "Larger"),
        ]
    }

    /// In the web's order: "Layout" after "Light or dark", "Chat text size" after "Interface font", the two rows
    /// the Mac leaves out.
    static let all: [AppearanceRow] = [
        // The web's keywords, and "classic", its other choice, so that the search finds it by either name.
        AppearanceRow(
            key: .layout, label: "Layout",
            description: "How pages are built. Notion draws them in Notion's style: clean rows, tags, callouts and toggles, with few boxes.",
            keywords: "notion page design system cards table classic", control: .layout),
        AppearanceRow(key: .chatSize, label: "Chat text size", description: nil, keywords: "font zoom bigger smaller", control: .chatSize),
        AppearanceRow(
            key: .tabCounts, label: "Counts on tabs", description: "The number of changed files and passed checks, beside the name of their tab.",
            control: .toggle),
        AppearanceRow(
            key: .motion, label: "Motion", description: "Menus and folding groups move for a moment when they open.", keywords: "animation reduce",
            control: .motion),
    ]
}

/// The page: its title, then its rows. They have no group, so no heading.
private struct AppearancePageView: View {
    @ObservedObject var model: SettingsModel
    let settings: AppearanceSettings

    var body: some View {
        SettingsPane(model: model, title: SettingsPage.appearance.label) {
            AppearanceRowList(model: model, settings: settings, rows: AppearanceRow.all)
            HomeConnections(tokens: model.tokens, access: settings.home).settingsRow(HomeConnections.row.id, model: model)
        }
    }
}

private struct AppearanceRowList: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: AppearanceSettings
    let rows: [AppearanceRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                AppearanceRowView(model: model, settings: settings, row: row).settingsRow(row.id, model: model)
            }
        }
    }
}

/// One row (the web's `SettingRow`): its name and what it does on the left, its control on the right.
private struct AppearanceRowView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: AppearanceSettings
    let row: AppearanceRow

    var body: some View {
        let tokens = model.tokens
        HStack(spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(row.label)
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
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
            .accessibilityElement(children: .combine)
            switch row.control {
            case .chatSize:
                SegmentedControl(choices: AppearanceRow.chatSizes, value: AppearanceSettings.text(of: settings.savedChatSize), label: row.label, tokens: tokens) {
                    value in
                    if let size = Double(value) { settings.chatSize = CGFloat(size) }
                }
            case .toggle:
                SettingsSwitch(on: settings.tabCounts, label: row.label) { settings.tabCounts = $0 }
            case .motion:
                SegmentedControl(choices: AppearanceRow.motions, value: settings.motion.rawValue, label: row.label, tokens: tokens) { value in
                    if let choice = Motion.Choice(rawValue: value) { settings.motion = choice }
                }
            case .layout:
                SegmentedControl(choices: AppearanceRow.layouts, value: settings.layout.rawValue, label: row.label, tokens: tokens) {
                    settings.pickLayout($0)
                }
            }
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}
