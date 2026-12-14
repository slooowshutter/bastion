import AppKit
import Combine
import BastionKit
import SwiftUI

// Card A936. The Editor page of the Settings window, as the web draws the
// section `editor` (testing-ui/app/variants/v11-settings.ts; v11-palette.tsx,
// `Rows` and `SettingRow`): its rows in its order, with the web's words and
// controls, and the store of their values (`EditorSettings`), which every
// open editor reads at once (`EditorView`, `CodeView`).
//
// Left out, with why: the web's first row, "Code font" (SF Mono, JetBrains
// Mono, Geist Mono, IBM Plex Mono, "used in the editor, the diff and the
// terminal"): the Mac app bundles none of the web's faces (Style: the code is
// the system's monospaced face), and the diff and the terminal are not this
// card's files.

extension SettingsPage {
    static let editor = SettingsPage(
        id: .editor, label: "Editor", glyph: .code, category: "Editor",
        rows: { _ in EditorSetting.allCases.map(\.row) },
        view: { model in AnyView(EditorPageView(model: model, settings: model.editorSettings)) },
        results: { model, found in
            let ids = Set(found.map(\.id))
            return AnyView(EditorRowList(model: model, settings: model.editorSettings, rows: EditorSetting.allCases.filter { ids.contains($0.id) }))
        },
        store: { model in model.editorSettings })
}

/// One setting of the Editor page: the web's `Setting` of the section `editor`.
enum EditorSetting: String, CaseIterable, Sendable {
    case size, tabSize, wrap, guides, hint

    /// The web's id, as `editor.size`; the store keeps it under `settings.<id>`.
    var id: String { "editor.\(rawValue)" }

    var label: String {
        switch self {
        case .size: "Font size"
        case .tabSize: "Tab size"
        case .wrap: "Wrap long lines"
        case .guides: "Indent guides"
        case .hint: "Show the ⌘-click hint"
        }
    }

    var description: String? {
        self == .hint ? "The line above a file that says how to open a definition." : nil
    }

    var keywords: String {
        switch self {
        case .size: "zoom"
        case .tabSize: "indent spaces width"
        case .wrap: "soft wrap word"
        case .guides: "indentation lines"
        case .hint: "command click definition"
        }
    }

    /// The web's initial value, as it writes it.
    var initial: String {
        switch self {
        case .size: "12.5"
        case .tabSize: "4"
        case .wrap: "false"
        case .guides, .hint: "true"
        }
    }

    enum Control { case menu, segmented, toggle }

    /// "Font size" is a choice of the web's `Select`, "Tab size" its
    /// `Segmented`, the others its `Switch`.
    var control: Control {
        switch self {
        case .size: .menu
        case .tabSize: .segmented
        case .wrap, .guides, .hint: .toggle
        }
    }

    /// The web's choices: the sizes as `sizes([...], "12.5")` writes them, with "Default" by the initial one.
    var choices: [ThemeChoice] {
        switch self {
        case .size: Self.sizes.map { ThemeChoice(value: $0, label: "\($0) px", note: $0 == initial ? "Default" : nil) }
        case .tabSize: Self.tabSizes.map { ThemeChoice(value: $0, label: $0) }
        case .wrap, .guides, .hint: []
        }
    }

    /// The web's choices of "Font size" and of "Tab size".
    static let sizes = ["12", "12.5", "13", "14"]
    static let tabSizes = ["2", "4"]

    var row: SettingsPage.Row {
        SettingsPage.Row(id: id, label: label, description: description, keywords: keywords)
    }
}

/// The values of the Editor page, in `UserDefaults` under
/// `settings.editor.<id>`, the web's initial values while nothing is saved.
/// A change is told at once (`didChange`, and `objectWillChange` for the
/// page), and every open editor takes it.
@MainActor
final class EditorSettings: ObservableObject {
    let palettePreview = LocalSettingPreview()

    /// The app's own: in the app's defaults in the real app, in memory anywhere else (`SettingsDefaults`).
    static let shared = EditorSettings(defaults: SettingsDefaults.app())
    /// Posted after each change, with the store as its object.
    static let didChange = Notification.Name("bastion.editorSettings.didChange")
    let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    static func key(_ setting: EditorSetting) -> String { "settings.\(setting.id)" }

    /// The value as the web writes it: a saved value that the row does not take reads as its initial one.
    func value(of setting: EditorSetting) -> String {
        guard let saved = defaults.string(forKey: Self.key(setting)) else { return setting.initial }
        switch setting.control {
        case .toggle: return saved == "true" || saved == "false" ? saved : setting.initial
        case .menu, .segmented: return setting.choices.contains { $0.value == saved } ? saved : setting.initial
        }
    }

    /// Saves a value; `nil` goes back to the web's initial one. Only a value
    /// that the row takes is saved, and only a change is told.
    func set(_ setting: EditorSetting, to value: String?) {
        let before = self.value(of: setting)
        let after = value ?? setting.initial
        let takes = setting.control == .toggle ? after == "true" || after == "false" : setting.choices.contains { $0.value == after }
        guard takes else { return }
        palettePreview.end()
        objectWillChange.send()
        if let value {
            defaults.set(value, forKey: Self.key(setting))
        } else {
            defaults.removeObject(forKey: Self.key(setting))
        }
        guard after != before else { return }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    /// The size of the code, in points.
    var size: CGFloat { Double(palettePreview.value ?? value(of: .size)).map { CGFloat($0) } ?? 12.5 }
    /// The columns of a tab, and of a step of the indent guides.
    var tabSize: Int { Int(value(of: .tabSize)) ?? 4 }
    var wrap: Bool { value(of: .wrap) == "true" }
    var guides: Bool { value(of: .guides) == "true" }
    var hint: Bool { value(of: .hint) == "true" }
}

/// Card A944. "Restore the defaults" puts the web's values back; every open editor follows at once (`didChange`).
extension EditorSettings: SettingsStore {
    var isChanged: Bool { EditorSetting.allCases.contains { value(of: $0) != $0.initial } }

    func restore() {
        palettePreview.end()
        for setting in EditorSetting.allCases where value(of: setting) != setting.initial { set(setting, to: nil) }
    }
}

/// What a code view takes from the store, as plain values.
struct EditorLook: Equatable, Sendable {
    var size: CGFloat
    var tabSize: Int
    var wrap: Bool
    var guides: Bool
    var hint: Bool

    /// The web's initial values.
    static let initial = EditorLook(size: 12.5, tabSize: 4, wrap: false, guides: true, hint: true)
}

extension EditorSettings {
    var look: EditorLook { EditorLook(size: size, tabSize: tabSize, wrap: wrap, guides: guides, hint: hint) }
}

/// The key of the store that a Settings window shows (`editorSettings`).
@MainActor private let editorSettingsKey = NSObject()

extension SettingsModel {
    /// The store that the Editor page shows: the app's own (`EditorSettings.shared`), or one that a test or
    /// a picture gives this window, on defaults of its own.
    var editorSettings: EditorSettings {
        get {
            objc_getAssociatedObject(self, Unmanaged.passUnretained(editorSettingsKey).toOpaque()) as? EditorSettings ?? .shared
        }
        set {
            objc_setAssociatedObject(self, Unmanaged.passUnretained(editorSettingsKey).toOpaque(), newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            objectWillChange.send()
            watchStores()
        }
    }
}

/// The Editor page: its title and its rows, as the web's `Rows` with `top` (no heading over the first group).
private struct EditorPageView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: EditorSettings

    var body: some View {
        SettingsPane(model: model, title: "Editor") {
            EditorRowList(model: model, settings: settings, rows: EditorSetting.allCases)
        }
    }
}

/// Rows of the Editor page, in the given order.
private struct EditorRowList: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: EditorSettings
    let rows: [EditorSetting]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows, id: \.self) { row in
                EditorRowView(model: model, settings: settings, row: row).settingsRow(row.id, model: model)
            }
        }
    }
}

/// One row (the web's `SettingRow`): its name and what it does on the left, its control on the right.
private struct EditorRowView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: EditorSettings
    let row: EditorSetting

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
            control
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }

    @ViewBuilder private var control: some View {
        let tokens = model.tokens
        let value = settings.value(of: row)
        switch row.control {
        case .menu:
            MenuField(choices: row.choices, value: value, label: row.label, tokens: tokens) { settings.set(row, to: $0) }
        case .segmented:
            SegmentedControl(choices: row.choices, value: value, label: row.label, tokens: tokens) { settings.set(row, to: $0) }
        case .toggle:
            SettingsSwitch(on: value == "true", label: row.label) { settings.set(row, to: $0 ? "true" : "false") }
        }
    }
}
