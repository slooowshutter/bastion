import AppKit
import Combine
import BastionKit
import SwiftUI

// Card A931. The Status bar page, the web's `StatusBarSection` (v11-palette.tsx).
// Card A933: built. Its settings are the web's `statusBar.*` (v11-settings.ts):
// whether the bar shows, its look, and each item of `StatusBarCatalog`. They
// live in `StatusBarSettings`, which the bar and its right-click menu read and
// write too, so a change anywhere shows everywhere at once.
// Part 22, card A2203 (CONTRACTS-22.md section 2.3): Style lists every look
// built (`StatusBarLooks`), each with its note, and the bar of the page shows
// the look picked, at its own height.

/// The settings of the status bar, in the defaults with the web's keys:
/// `statusBar.show`, `statusBar.style` and `statusBar.item.<id>`. A value
/// equal to its default is not kept. Each change posts `didChange`.
@MainActor
final class StatusBarSettings: ObservableObject {
    /// The app's: in the app's defaults in the real app, in memory anywhere else (card A944: `SettingsDefaults`).
    static let shared = StatusBarSettings(defaults: SettingsDefaults.app())
    nonisolated static let didChange = Notification.Name("bastion.statusBar.settingsChanged")
    nonisolated static let didPreviewStyle = Notification.Name("bastion.statusBar.stylePreview")
    nonisolated static let showKey = "statusBar.show"
    nonisolated static let styleKey = "statusBar.style"

    nonisolated static func itemKey(_ id: StatusBarItem.ID) -> String { "statusBar.item.\(id.rawValue)" }

    let defaults: UserDefaults

    /// A test gives defaults of its own.
    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// "Show the status bar": on by default.
    var show: Bool {
        get { defaults.object(forKey: Self.showKey) as? Bool ?? true }
        set { write(Self.showKey, newValue, default: true) }
    }

    /// The look of the bar: Classic by default, and for a saved look this
    /// app does not know.
    var style: String {
        get { StatusBarLooks.look(defaults.string(forKey: Self.styleKey) ?? StatusBarCatalog.styles[0].id).style.id }
        set { write(Self.styleKey, newValue, default: StatusBarCatalog.styles[0].id) }
    }

    /// Only the latest picker owns the highlight. Preview notifications go
    /// straight to the bars, never through the presenter that shows them.
    private(set) var stylePreview: (id: UUID, style: String?)?

    func beginStylePreview() -> UUID {
        let id = UUID()
        changePreview((id, nil))
        return id
    }

    func previewStyle(_ style: String?, id: UUID) {
        guard stylePreview?.id == id else { return }
        changePreview((id, style))
    }

    func endStylePreview(_ id: UUID) {
        guard stylePreview?.id == id else { return }
        changePreview(nil)
    }

    private func changePreview(_ next: (id: UUID, style: String?)?) {
        let before = stylePreview?.style
        stylePreview = next
        if before != next?.style {
            NotificationCenter.default.post(name: Self.didPreviewStyle, object: self)
        }
    }

    /// True when the bar shows `id`: the owner's choice, else "Calm"'s.
    func isOn(_ id: StatusBarItem.ID) -> Bool {
        defaults.object(forKey: Self.itemKey(id)) as? Bool ?? StatusBarCatalog.entry(id).on
    }

    func set(_ id: StatusBarItem.ID, on: Bool) {
        write(Self.itemKey(id), on, default: StatusBarCatalog.entry(id).on)
    }

    /// The items turned on, in the catalog's order.
    var shown: [StatusBarItem.ID] {
        StatusBarCatalog.entries.map(\.id).filter(isOn)
    }

    /// The preset whose items are exactly those on. `nil`: the owner's own set.
    var preset: StatusBarPreset? {
        let on = Set(shown)
        return StatusBarCatalog.presets.first { Set($0.items) == on }
    }

    /// Turns the preset's items on and every other one off, with one change.
    func apply(_ preset: StatusBarPreset) {
        stylePreview = nil
        objectWillChange.send()
        for entry in StatusBarCatalog.entries {
            store(Self.itemKey(entry.id), preset.items.contains(entry.id), default: entry.on)
        }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private func write<Value: Equatable>(_ key: String, _ value: Value, default fallback: Value) {
        stylePreview = nil
        objectWillChange.send()
        store(key, value, default: fallback)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private func store<Value: Equatable>(_ key: String, _ value: Value, default fallback: Value) {
        if value == fallback {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(value, forKey: key)
        }
    }
}

/// Card A944. "Restore the defaults" puts the web's values back; the bar and its menu follow at once (`didChange`).
extension StatusBarSettings: SettingsStore {
    var isChanged: Bool {
        !show || style != StatusBarCatalog.styles[0].id || StatusBarCatalog.entries.contains { isOn($0.id) != $0.on }
    }

    func restore() {
        if !show { show = true }
        if style != StatusBarCatalog.styles[0].id { style = StatusBarCatalog.styles[0].id }
        for entry in StatusBarCatalog.entries where isOn(entry.id) != entry.on { set(entry.id, on: entry.on) }
        changePreview(nil)
    }
}

extension SettingsPage {
    static let statusBar = statusBarPage(settings: nil)

    /// Card A944. The Status bar page on `settings`; nil: the app's (`StatusBarSettings.shared`). A test gives its own.
    static func statusBarPage(settings: StatusBarSettings?) -> SettingsPage {
        SettingsPage(
            id: .statusBar, label: "Status bar", glyph: .panelBottom, category: "Status bar",
            rows: { _ in StatusBarPageRows.all.map(\.row) },
            view: { model in AnyView(StatusBarPageView(model: model, settings: settings ?? .shared)) },
            results: { model, found in
                let ids = Set(found.map(\.id))
                return AnyView(StatusBarRowList(model: model, settings: settings ?? .shared, rows: StatusBarPageRows.all.filter { ids.contains($0.row.id) }))
            },
            store: { _ in settings ?? .shared })
    }
}

/// One row of the page: the web's `Setting` of the section `statusbar`.
struct StatusBarPageRows {
    enum Field: Equatable {
        case show, style
        case item(StatusBarItem.ID)
    }

    let field: Field
    let row: SettingsPage.Row
    /// The heading it sits under: the group of an item.
    let group: String?

    /// Every row, in the web's order: show, the look, then each item under its group.
    static let all: [StatusBarPageRows] = [
        StatusBarPageRows(
            field: .show,
            row: SettingsPage.Row(
                id: StatusBarSettings.showKey, label: "Show the status bar",
                description: "The bar along the bottom of the window. Right-click it to choose what it shows.", keywords: "footer bottom bar hide"),
            group: nil),
        StatusBarPageRows(
            field: .style, row: SettingsPage.Row(id: StatusBarSettings.styleKey, label: "Style", keywords: "look footer bottom bar"), group: nil),
    ]
        + StatusBarGroup.allCases.flatMap { group in
            StatusBarCatalog.entries.filter { $0.group == group }.map { entry in
                StatusBarPageRows(
                    field: .item(entry.id),
                    row: SettingsPage.Row(
                        id: StatusBarSettings.itemKey(entry.id), label: entry.name, description: entry.description, keywords: "status bar footer"),
                    group: group.label)
            }
        }
}

/// The page: the bottom of a window with the bar as it is now, the two rows
/// of the bar, the presets, then every item with its switch.
struct StatusBarPageView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: StatusBarSettings

    var body: some View {
        let tokens = model.tokens
        SettingsPane(model: model, title: "Status bar") {
            StatusBarPagePreview(settings: settings, tokens: tokens)
            Text("Right-click the bar to turn items on and off from the window.")
                .foregroundStyle(Color(tokens.soft))
                .text(tokens, StatusBarPageMetrics.noteFont)
                .padding(.top, StatusBarPageMetrics.noteTop)
                .padding(.bottom, StatusBarPageMetrics.noteBottom)
            StatusBarRowList(model: model, settings: settings, rows: StatusBarPageRows.all.filter { $0.group == nil })
            SettingsHeading(title: "What it shows", tokens: tokens) { EmptyView() }
            StatusBarPresetRow(settings: settings, tokens: tokens)
            StatusBarRowList(model: model, settings: settings, rows: StatusBarPageRows.all.filter { $0.group != nil })
        }
    }
}

/// Rows under the headings of their groups, each with its control.
struct StatusBarRowList: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: StatusBarSettings
    let rows: [StatusBarPageRows]

    private var groups: [(name: String?, rows: [StatusBarPageRows])] {
        var groups: [(name: String?, rows: [StatusBarPageRows])] = []
        for row in rows {
            if let last = groups.indices.last, groups[last].name == row.group {
                groups[last].rows.append(row)
            } else {
                groups.append((row.group, [row]))
            }
        }
        return groups
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                if let name = group.name {
                    SettingsHeading(title: name, tokens: model.tokens) { EmptyView() }
                }
                ForEach(group.rows, id: \.row.id) { row in
                    StatusBarRowView(settings: settings, row: row, tokens: model.tokens).settingsRow(row.row.id, model: model)
                }
            }
        }
    }
}

/// One row: its name and what it does on the left, its control on the right.
private struct StatusBarRowView: View {
    @ObservedObject var settings: StatusBarSettings
    let row: StatusBarPageRows
    let tokens: StyleTokens

    var body: some View {
        HStack(spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(row.row.label)
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                if let description = row.row.description {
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
            control
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }

    @ViewBuilder private var control: some View {
        switch row.field {
        case .show:
            SettingsSwitch(on: settings.show, label: row.row.label) { settings.show = $0 }
        case .style:
            StatusBarStyleField(settings: settings, label: row.row.label, tokens: tokens)
        case .item(let id):
            SettingsSwitch(on: settings.isOn(id), label: row.row.label) { settings.set(id, on: $0) }
        }
    }
}

/// One click for a set of items (the web's radio group), and what the set is.
private struct StatusBarPresetRow: View {
    @ObservedObject var settings: StatusBarSettings
    let tokens: StyleTokens

    var body: some View {
        let current = settings.preset
        let count = settings.shown.count
        let note = Text(current?.note ?? "\(count) of \(StatusBarCatalog.entries.count) items, your own set")
            .foregroundStyle(Color(tokens.soft))
            .font(tokens.ui(StatusBarPageMetrics.noteFont))
            .lineLimit(1)
        let buttons = ForEach(StatusBarCatalog.presets, id: \.id) { preset in
            StatusBarPresetButton(preset: preset, chosen: current?.id == preset.id, tokens: tokens) { settings.apply(preset) }
        }
        // The note after the sets, or under them when the line has no room for it (the web's `flex-wrap`).
        ViewThatFits(in: .horizontal) {
            HStack(spacing: StatusBarPageMetrics.presetSpacing) {
                buttons
                note.padding(.leading, StatusBarPageMetrics.presetNoteLead).fixedSize()
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: StatusBarPageMetrics.presetSpacing) {
                HStack(spacing: StatusBarPageMetrics.presetSpacing) {
                    buttons
                    Spacer(minLength: 0)
                }
                note.padding(.leading, StatusBarPageMetrics.presetNoteLead).frame(height: StatusBarPageMetrics.presetHeight)
            }
        }
        .padding(.top, StatusBarPageMetrics.presetTop)
        .padding(.bottom, StatusBarPageMetrics.presetBottom)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sets of items")
    }
}

private struct StatusBarPresetButton: View {
    let preset: StatusBarPreset
    let chosen: Bool
    let tokens: StyleTokens
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: StatusBarPageMetrics.presetCheckGap) {
                if chosen {
                    Image(systemName: "checkmark")
                        .font(.system(size: StatusBarPageMetrics.presetCheck, weight: .semibold))
                }
                Text(preset.label).font(tokens.ui(StatusBarPageMetrics.presetFont))
            }
            .foregroundStyle(chosen ? Color(SettingsMetrics.white) : Color(tokens.text))
            .padding(.horizontal, StatusBarPageMetrics.presetPadding)
            .frame(height: StatusBarPageMetrics.presetHeight)
            .background(
                RoundedRectangle(cornerRadius: StatusBarPageMetrics.presetRadius)
                    .fill(
                        chosen
                            ? Color(SettingsMetrics.blue)
                            : Color(SettingsMetrics.white, alpha: hovered ? StatusBarPageMetrics.presetHoverAlpha : StatusBarPageMetrics.presetAlpha))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(preset.note)
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }
}

/// The bottom of a window with its bar as it is now (the web's preview):
/// three panels' tops, then the bar drawn at `previewScale`. A hidden bar
/// shows faded, with "Hidden" over it.
private struct StatusBarPagePreview: View {
    @ObservedObject var settings: StatusBarSettings
    let tokens: StyleTokens

    var body: some View {
        let metrics = StatusBarPageMetrics.self
        VStack(spacing: 0) {
            // The side is 22 percent, the tools 28, of the room inside the paddings; the chats take the rest.
            GeometryReader { room in
                let inner = max(0, room.size.width - 2 * metrics.previewGap)
                HStack(spacing: metrics.previewGap) {
                    UnevenRoundedRectangle(topLeadingRadius: metrics.previewPanelRadius, topTrailingRadius: metrics.previewPanelRadius)
                        .fill(Color(tokens.frame))
                        .frame(width: metrics.previewSideShare * inner)
                    UnevenRoundedRectangle(topLeadingRadius: metrics.previewPanelRadius, topTrailingRadius: metrics.previewPanelRadius)
                        .fill(Color(tokens.work))
                    UnevenRoundedRectangle(topLeadingRadius: metrics.previewPanelRadius, topTrailingRadius: metrics.previewPanelRadius)
                        .fill(Color(tokens.frame))
                        .frame(width: metrics.previewToolsShare * inner)
                }
                .padding(.horizontal, metrics.previewGap)
                .padding(.top, metrics.previewGap)
            }
            .frame(height: metrics.previewPanels)
            .accessibilityHidden(true)
            StatusBarPreviewBar(settings: settings, tokens: tokens)
                .frame(height: StatusBarLooks.look(settings.style).height(StatusBarContext(tokens: tokens)) * metrics.previewScale)
                .opacity(settings.show ? 1 : SettingsMetrics.offAlpha)
        }
        .background(Color(tokens.window))
        .clipShape(RoundedRectangle(cornerRadius: metrics.previewRadius))
        .innerRing(tokens.lineShade, radius: metrics.previewRadius)
        .overlay(alignment: .topTrailing) {
            if !settings.show {
                Text("Hidden")
                    .font(tokens.ui(metrics.hiddenFont))
                    .foregroundStyle(Color(tokens.soft))
                    .padding(.horizontal, metrics.hiddenPaddingX)
                    .padding(.vertical, metrics.hiddenPaddingY)
                    .background(Capsule().fill(Color(tokens.raised)))
                    .padding(metrics.hiddenInset)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(settings.show ? "The status bar as it is now" : "The status bar, hidden")
    }
}

/// The live bar of the preview: the items of the bar on the screen (the
/// web's sample when none is), with the settings of the page, and no click.
private struct StatusBarPreviewBar: NSViewRepresentable {
    @ObservedObject var settings: StatusBarSettings
    let tokens: StyleTokens

    func makeNSView(context: Context) -> StatusBarPreviewView {
        StatusBarPreviewView(settings: settings)
    }

    func updateNSView(_ view: StatusBarPreviewView, context: Context) {
        view.refresh()
    }
}

/// The bar of the preview, scaled down to `previewScale`, with no pointer.
final class StatusBarPreviewView: NSView {
    let source: StatusBarMirror
    let bar: StatusBarView

    init(settings: StatusBarSettings) {
        source = StatusBarMirror(settings: settings)
        bar = StatusBarView(source: source)
        super.init(frame: .zero)
        addSubview(bar)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    /// The preview only shows: the pointer goes to no item.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func refresh() {
        source.refresh()
        bar.applyColors()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let scale = StatusBarPageMetrics.previewScale
        // The bar at its own size, drawn smaller by the bounds of this view.
        setBoundsSize(NSSize(width: frame.width / scale, height: frame.height / scale))
        bar.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bar.height)
    }
}

/// Card A2203. Style: the field as `MenuField` draws it, and a menu of the
/// looks, each with its note at the right and a check at the one picked, as
/// the web's `Select` lists them.
private struct StatusBarStyleField: View {
    @ObservedObject var settings: StatusBarSettings
    let label: String
    let tokens: StyleTokens

    var body: some View {
        let chosen = StatusBarLooks.look(settings.style).style.name
        Button {
            let menu = StatusBarStyleMenu(chosen: settings.style, tokens: tokens) { settings.style = $0 }
            menu.popUp()
        } label: {
            HStack(spacing: SettingsMetrics.menuSpacing) {
                Text(chosen)
                    .font(tokens.ui(SettingsMetrics.menuFont))
                    .foregroundStyle(Color(tokens.text))
                    .lineLimit(1)
                Spacer(minLength: 0)
                SettingsGlyph.chevronsUpDown.view(size: SettingsMetrics.menuGlyph, color: Color(tokens.soft))
            }
            .padding(.leading, SettingsMetrics.menuLeading)
            .padding(.trailing, SettingsMetrics.menuTrailing)
            .frame(minWidth: SettingsMetrics.menuWidth, minHeight: SettingsMetrics.menuHeight, maxHeight: SettingsMetrics.menuHeight)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.menuRadius).fill(Color(tokens.text, alpha: SettingsMetrics.menuAlpha)))
            .contentShape(RoundedRectangle(cornerRadius: SettingsMetrics.menuRadius))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("\(label): \(chosen)")
    }
}

/// Card A2203. The menu of the looks: each name, its note in the quiet color
/// at the right, a check at the one picked. A pick calls `pick` with its id.
@MainActor
final class StatusBarStyleMenu: NSObject {
    let menu = NSMenu()
    private let pick: (String) -> Void

    init(chosen: String, tokens: StyleTokens, pick: @escaping (String) -> Void) {
        self.pick = pick
        super.init()
        let styles = StatusBarLooks.all.map(\.style)
        let nameFont = tokens.font(StatusBarPageMetrics.styleNameFont)
        let noteFont = tokens.font(StatusBarPageMetrics.styleNoteFont)
        func width(_ text: String, _ font: NSFont) -> CGFloat { ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width) }
        // The notes end on one line at the right, `pl-4` past the longest name.
        let names = styles.map { width($0.name, nameFont) }.max() ?? 0
        let notes = styles.map { width($0.note, noteFont) }.max() ?? 0
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: names + StatusBarPageMetrics.styleNoteGap + notes)]
        for style in styles {
            let item = NSMenuItem(title: style.name, action: #selector(choose(_:)), keyEquivalent: "")
            let title = NSMutableAttributedString(string: style.name, attributes: [.font: nameFont, .paragraphStyle: paragraph])
            title.append(NSAttributedString(string: "\t\(style.note)", attributes: [.font: noteFont, .foregroundColor: tokens.soft.color(), .paragraphStyle: paragraph]))
            item.attributedTitle = title
            item.toolTip = style.note
            item.representedObject = style.id
            item.state = style.id == chosen ? .on : .off
            item.target = self
            menu.addItem(item)
        }
    }

    /// Opens the menu at the pointer, the look picked under it, as a pop-up button does.
    func popUp() {
        menu.popUp(positioning: menu.items.first { $0.state == .on }, at: NSEvent.mouseLocation, in: nil)
    }

    @objc func choose(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { pick(id) }
    }
}

/// The values of the page that `SettingsMetrics` does not have, each with
/// the web's (`StatusBarSection`).
enum StatusBarPageMetrics {
    /// The preview: `rounded-[12px]`, three panels `h-[54px] gap-[6px] px-[6px] pt-[6px]` with `rounded-t-[8px]`,
    /// the side `w-[22%]` and the tools `w-[28%]`, the bar at `zoom: 0.72`.
    static let previewRadius: CGFloat = 12
    static let previewPanels: CGFloat = 54
    static let previewGap: CGFloat = 6
    static let previewPanelRadius: CGFloat = 8
    static let previewSideShare: CGFloat = 0.22
    static let previewToolsShare: CGFloat = 0.28
    static let previewScale: CGFloat = 0.72
    /// "Hidden": `right-3 top-3 rounded-full px-2.5 py-1 text-[12px]`.
    static let hiddenInset: CGFloat = 12
    static let hiddenPaddingX: CGFloat = 10
    static let hiddenPaddingY: CGFloat = 4
    static let hiddenFont: CGFloat = 12
    /// The note under the preview: `pb-1 pt-2.5 text-[12.5px]`.
    static let noteFont: CGFloat = 12.5
    static let noteTop: CGFloat = 10
    static let noteBottom: CGFloat = 4
    /// The presets: `gap-1.5 pb-2 pt-1.5`, each `h-[30px] rounded-[8px] px-3 text-[13px] gap-1.5`, white at 0.06
    /// (0.1 under the pointer), the chosen one in the settings' blue with its check of 13; the note `pl-1.5`.
    static let presetSpacing: CGFloat = 6
    static let presetTop: CGFloat = 6
    static let presetBottom: CGFloat = 8
    static let presetHeight: CGFloat = 30
    static let presetRadius: CGFloat = 8
    static let presetPadding: CGFloat = 12
    static let presetFont: CGFloat = 13
    static let presetCheck: CGFloat = 11
    static let presetCheckGap: CGFloat = 6
    static let presetAlpha = 0.06
    static let presetHoverAlpha = 0.1
    static let presetNoteLead: CGFloat = 6
    /// Card A2203. The menu of Style (`Select`): a name at 13, its note at 12, `pl-4` apart.
    static let styleNameFont: CGFloat = 13
    static let styleNoteFont: CGFloat = 12
    static let styleNoteGap: CGFloat = 16
}
