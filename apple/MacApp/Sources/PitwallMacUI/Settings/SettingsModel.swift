import AppKit
import Combine
import PitwallKit

// Card A906. What the Settings window shows and does: the rows of the Theme
// page, read from and written to the theme in front through `StyleModel`, as
// the web's `themeSetting` and `setThemeSetting` (theme-explorer.tsx).

@MainActor
final class SettingsModel: NSObject, ObservableObject {
    let style: StyleModel
    /// The words of the search. Empty: the Theme page.
    @Published var query = ""
    /// True while the window asks before "Restore the defaults".
    @Published var confirmingRestore = false
    /// The row that the color panel sets while it is open for one.
    private(set) var picking: ThemeField?

    init(style: StyleModel) {
        self.style = style
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
    }

    @objc private func styleChanged(_ note: Notification) {
        objectWillChange.send()
    }

    var tokens: StyleTokens { style.tokens }
    /// The theme in front, as it was made.
    var theme: ThemeDef { style.settings.look.theme }
    /// The owner's changes of the theme in front.
    var custom: ThemeCustom { style.settings.customs[theme.id] ?? ThemeCustom() }

    // The page.

    /// The rows of the Theme page, in the web's order, but for Gap and Corners while the panels are flush.
    var rows: [ThemeRow] {
        let split = style.settings.look.split
        return ThemeRow.all.filter { row in row.onlyWhen.map { $0 == split } ?? true }
    }

    /// True when the owner changed the theme in front.
    var isChanged: Bool { style.settings.customs[theme.id] != nil }

    /// What the header says after "Theme": the theme's name, and "as made" or "changed".
    var headerNote: String { "\(theme.name), \(isChanged ? "changed" : "as made")" }

    /// True when the owner changed any theme: "Restore the defaults" has something to do.
    var hasChanges: Bool { !style.settings.customs.isEmpty }

    /// True when the owner changed this theme.
    func isChanged(theme id: String) -> Bool { style.settings.customs[id] != nil }

    // The search.

    /// The rows that hold every word of the search in their label, description, keywords or section, or nil
    /// when the search is empty. A row that its split hides is found too, as on the web.
    var found: [ThemeRow]? {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        return ThemeRow.all.filter { row in
            let text = row.searchText
            return words.allSatisfy { text.contains($0) }
        }
    }

    /// What the header of the results says: how many rows hold the words, or that none does.
    var resultsNote: String {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = found?.count ?? 0
        return count == 0 ? "nothing for “\(words)”" : "\(count) for “\(words)”"
    }

    /// Under the results when none was found. The web names words of sections that come later; these find rows.
    static let emptyHint = "Try another word, like gap, corners, tabs or accent."

    // The values.

    /// The value of a row as the web writes it: an id, a number, `gap` or `line`, `true` or `false`, or `#rrggbb`.
    /// Lines with no color of their own show the line as it looks on the panels.
    func value(of field: ThemeField) -> String {
        let look = style.settings.look
        switch field {
        case .preset: return look.theme.id
        case .split: return look.split.rawValue
        case .depth: return Self.number(look.depth)
        case .gap: return Self.number(look.gap)
        case .radius: return Self.number(look.radius)
        case .tabs: return look.shape.rawValue
        case .tabBar: return Self.number(look.tabBar)
        case .tabLine: return look.tabLine ? "true" : "false"
        case .line: return RGB.mix(tokens.line, tokens.sheet, tokens.lineAlpha).hex
        case .color(let key): return look.colors[key].hex
        }
    }

    /// True when the owner changed this value of the theme in front.
    func isChanged(_ field: ThemeField) -> Bool {
        let custom = self.custom
        switch field {
        case .preset: return false
        case .split: return custom.split != nil
        case .depth: return custom.depth != nil
        case .gap: return custom.gap != nil
        case .radius: return custom.radius != nil
        case .tabs: return custom.shape != nil
        case .tabBar: return custom.tabBar != nil
        case .tabLine: return custom.tabLine != nil
        case .line: return custom.line != nil
        case .color(let key): return custom.colors[key] != nil
        }
    }

    /// Sets one row of the theme in front from its text, live, through `StyleModel.setCustom`. Nil, or the value
    /// the theme has without this change, removes the change, as the web's `setThemeSetting`, so "as made"
    /// comes back when nothing is changed. A color takes `#rgb` or `#rrggbb` (the `#` may be left out), and
    /// empty is the theme's own. `.preset` puts the theme with that id in front. False, and nothing changes,
    /// for a text that the row does not take.
    @discardableResult
    func set(_ field: ThemeField, to text: String?) -> Bool {
        let theme = self.theme
        var custom = self.custom
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        /// Sets a number, unless it is the one the theme has without it.
        func number(_ key: WritableKeyPath<ThemeCustom, Double?>, _ own: KeyPath<ThemeLook, Double>) -> Bool {
            custom[keyPath: key] = nil
            guard let text else { return true }
            guard let value = Double(text), value.isFinite else { return false }
            if value != ThemeLook(theme, custom: custom)[keyPath: own] { custom[keyPath: key] = value }
            return true
        }
        let taken: Bool
        switch field {
        case .preset:
            guard let text, Themes.named(text) != nil else { return false }
            style.select(text)
            return true
        case .split:
            custom.split = nil
            if let text {
                guard let split = PanelSplit(rawValue: text) else { return false }
                if split != ThemeLook(theme, custom: custom).split { custom.split = split }
            }
            taken = true
        case .depth: taken = number(\.depth, \.depth)
        case .gap: taken = number(\.gap, \.gap)
        case .radius: taken = number(\.radius, \.radius)
        case .tabBar: taken = number(\.tabBar, \.tabBar)
        case .tabs:
            custom.shape = nil
            if let text {
                guard let shape = TabShape(rawValue: text) else { return false }
                if shape != theme.shape { custom.shape = shape }
            }
            taken = true
        case .tabLine:
            // The line is there unless the owner takes it away.
            guard text == nil || text == "true" || text == "false" else { return false }
            custom.tabLine = text == "false" ? false : nil
            taken = true
        case .line:
            // The theme's own line is the text at 9 percent: a color typed here, even the same, is the owner's.
            if let text, !text.isEmpty {
                guard let color = Self.color(text) else { return false }
                custom.line = color
            } else {
                custom.line = nil
            }
            taken = true
        case .color(let key):
            if let text, !text.isEmpty {
                guard let color = Self.color(text) else { return false }
                custom.colors[key] = color == theme.colors[key] ? nil : color
            } else {
                custom.colors[key] = nil
            }
            taken = true
        }
        if taken { style.setCustom(custom, for: theme.id) }
        return taken
    }

    /// "Reset to defaults": the theme in front as it was made. The other themes keep their changes.
    func resetTheme() {
        style.setCustom(ThemeCustom(), for: theme.id)
    }

    /// "Restore the defaults", once confirmed: every theme as it was made. The theme in front stays in front.
    func restoreDefaults() {
        for id in style.settings.customs.keys.sorted() {
            style.setCustom(ThemeCustom(), for: id)
        }
        confirmingRestore = false
    }

    // The color panel.

    /// Opens the system's color panel on the color of this row. Each color it shows sets the row, live.
    func pickColor(for field: ThemeField) {
        let panel = NSColorPanel.shared
        // No action while its color is set to the row's, so that setting it changes nothing.
        panel.setTarget(nil)
        panel.setAction(nil)
        picking = field
        panel.showsAlpha = false
        panel.isContinuous = true
        if let color = RGB(hex: value(of: field)) { panel.color = color.color() }
        panel.setTarget(self)
        panel.setAction(#selector(colorPicked(_:)))
        panel.orderFront(nil)
    }

    @objc private func colorPicked(_ panel: NSColorPanel) {
        guard let field = picking, let color = panel.color.usingColorSpace(.sRGB) else { return }
        func channel(_ value: CGFloat) -> UInt8 { UInt8((min(1, max(0, value)) * 255).rounded()) }
        set(field, to: RGB(red: channel(color.redComponent), green: channel(color.greenComponent), blue: channel(color.blueComponent)).hex)
    }

    /// The window closes: the color panel stops setting a row, and closes if it was open for one.
    func stopPicking() {
        guard picking != nil else { return }
        picking = nil
        guard NSColorPanel.sharedColorPanelExists else { return }
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.orderOut(nil)
    }

    // Text.

    /// A number as the web writes it: no decimals when it has none.
    static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }

    /// `#rgb` or `#rrggbb`, with or without the `#`, in any case. Nil for anything else.
    static func color(_ text: String) -> RGB? {
        let digits = text.hasPrefix("#") ? text.dropFirst() : Substring(text)
        guard digits.count == 3 || digits.count == 6 else { return nil }
        return RGB(hex: String(digits))
    }
}
