import AppKit
import BastionKit
import SwiftUI

// Card A937. The Terminal page, the web's section `terminal`
// (v11-settings.ts, drawn by `Rows` and `SettingRow` in v11-palette.tsx):
// Font size, Cursor, Blinking cursor and Copy on select, with the web's
// words, controls and first values. They live in `TerminalSettings`, and
// every terminal of the dock follows a change at once (`DockTerminal.swift`).
// The web's Shell and Lines kept are left out: the host starts its user's
// login shell (no command of the protocol names another one), and the
// lines that a terminal keeps are `Limits.clientScrollbackLines`, a limit of
// CONTRACTS.md, with the host's own ring behind them.

extension SettingsPage {
    static let terminal = terminalPage(settings: nil)

    /// Card A944. The Terminal page on `settings`; nil: the app's (`TerminalSettings.shared`). A test gives its own.
    static func terminalPage(settings: TerminalSettings?) -> SettingsPage {
        SettingsPage(
            id: .terminal, label: "Terminal", glyph: .squareTerminal, category: "Terminal",
            rows: { _ in TerminalSettings.rows.map(\.page) },
            view: { model in AnyView(TerminalPageView(model: model, settings: settings ?? .shared)) },
            results: { model, found in
                let ids = Set(found.map(\.id))
                return AnyView(TerminalRowList(model: model, settings: settings ?? .shared, rows: TerminalSettings.rows.filter { ids.contains($0.page.id) }))
            },
            store: { _ in settings ?? .shared })
    }
}

/// Card A944. "Restore the defaults" puts the web's values back; every terminal follows at once (`didChange`).
extension TerminalSettings: SettingsStore {
    var isChanged: Bool { Self.rows.contains { value($0) != $0.initial } }

    func restore() {
        palettePreview.end()
        for row in Self.rows { set(row, to: row.initial) }
    }
}

/// The settings of the Terminal page, kept in `UserDefaults` under
/// `settings.terminal.<id>`, each the web's first value until it is changed.
/// A change posts `didChange` at once, for the terminals that follow them.
@MainActor
final class TerminalSettings: ObservableObject {
    let palettePreview = LocalSettingPreview()

    /// The settings of the app: in the app's defaults in the real app, in memory anywhere else (`SettingsDefaults`).
    static let shared = TerminalSettings(defaults: SettingsDefaults.app())
    /// Posted, with the settings as object, after each change.
    static let didChange = Notification.Name("bastion.settings.terminal.didChange")

    /// One row of the page: the web's `Setting`.
    struct Row: Sendable {
        enum Control: Sendable {
            /// The web's `Select`.
            case menu
            /// The web's `Segmented`.
            case segmented
            /// The web's `Switch`: `true` or `false`.
            case toggle
        }

        /// The web's id after `terminal.`.
        let id: String
        let label: String
        let control: Control
        /// The web's `initial`.
        let initial: String
        var choices: [ThemeChoice] = []

        /// Its key in `UserDefaults`.
        var key: String { "settings.terminal.\(id)" }
        /// The row as the window's search finds it.
        var page: SettingsPage.Row { SettingsPage.Row(id: "terminal.\(id)", label: label) }
    }

    /// The font size: the web's choices, in points, the dock's own first (`Theme.Code.terminalSize`).
    static let size: Row = {
        let initial = SettingsModel.number(Theme.Code.terminalSize)
        let choices = ["12", initial, "13", "14"].map { ThemeChoice(value: $0, label: "\($0) px", note: $0 == initial ? "Default" : nil) }
        return Row(id: "size", label: "Font size", control: .menu, initial: initial, choices: choices)
    }()
    static let cursor = Row(
        id: "cursor", label: "Cursor", control: .segmented, initial: TerminalCursorShape.block.rawValue,
        choices: [
            ThemeChoice(value: TerminalCursorShape.block.rawValue, label: "Block"), ThemeChoice(value: TerminalCursorShape.bar.rawValue, label: "Bar"),
            ThemeChoice(value: TerminalCursorShape.underline.rawValue, label: "Underline"),
        ])
    static let blink = Row(id: "blink", label: "Blinking cursor", control: .toggle, initial: "true")
    static let copyOnSelect = Row(id: "copyOnSelect", label: "Copy on select", control: .toggle, initial: "false")
    /// The rows of the page, in the web's order.
    static let rows = [size, cursor, blink, copyOnSelect]

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The value of a row as the web writes it: a choice's value, or `true` or `false`. The first value
    /// while none is saved, and in place of a saved one that the row does not take.
    func value(_ row: Row) -> String {
        switch row.control {
        case .toggle:
            guard let on = defaults.object(forKey: row.key) as? Bool else { return row.initial }
            return on ? "true" : "false"
        case .menu, .segmented:
            guard let text = defaults.string(forKey: row.key), row.choices.contains(where: { $0.value == text }) else { return row.initial }
            return text
        }
    }

    /// Saves a row's value and tells its followers. False, and nothing changes, for a value that the row
    /// does not take.
    @discardableResult
    func set(_ row: Row, to value: String) -> Bool {
        switch row.control {
        case .toggle:
            guard value == "true" || value == "false" else { return false }
        case .menu, .segmented:
            guard row.choices.contains(where: { $0.value == value }) else { return false }
        }
        palettePreview.end()
        guard value != self.value(row) else { return true }
        objectWillChange.send()
        if row.control == .toggle {
            defaults.set(value == "true", forKey: row.key)
        } else {
            defaults.set(value, forKey: row.key)
        }
        NotificationCenter.default.post(name: Self.didChange, object: self)
        return true
    }

    /// The size of the text of a terminal, in points.
    var fontSize: CGFloat {
        Double(value(Self.size)).map { CGFloat($0) } ?? Theme.Code.terminalSize
    }

    /// The height of a row at that size: the web's `leading`, its line height in the same share as the
    /// dock's own (20 points at 12.5), rounded to a whole point.
    var lineHeight: CGFloat {
        (fontSize * Theme.Code.terminalLineHeight / Theme.Code.terminalSize).rounded()
    }

    var cursor: TerminalCursorShape { TerminalCursorShape(rawValue: palettePreview.value ?? value(Self.cursor)) ?? .block }
    var blinks: Bool { value(Self.blink) == "true" }
    var copiesOnSelect: Bool { value(Self.copyOnSelect) == "true" }
}

/// The page: its title, then its rows.
struct TerminalPageView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: TerminalSettings

    var body: some View {
        SettingsPane(model: model, title: SettingsPage.terminal.label) {
            TerminalRowList(model: model, settings: settings, rows: TerminalSettings.rows)
        }
    }
}

/// Rows of the page, as the web's `SettingRow`: the label on the left, the control on the right.
private struct TerminalRowList: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: TerminalSettings
    let rows: [TerminalSettings.Row]

    var body: some View {
        let tokens = model.tokens
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows, id: \.id) { row in
                HStack(spacing: SettingsMetrics.rowSpacing) {
                    Text(row.label)
                        .foregroundStyle(Color(tokens.text))
                        .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    control(row, tokens: tokens)
                }
                .padding(.vertical, SettingsMetrics.rowPadding)
                .settingsRow(row.page.id, model: model)
            }
        }
    }

    @ViewBuilder private func control(_ row: TerminalSettings.Row, tokens: StyleTokens) -> some View {
        let value = settings.value(row)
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
