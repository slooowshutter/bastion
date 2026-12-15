import AppKit
import Combine
import BastionKit

// Card A906. What the Settings window shows and does: the rows of the Theme
// page, read from and written to the theme in front through `StyleModel`, as
// the web's `themeSetting` and `setThemeSetting` (theme-explorer.tsx).
// Card A931: the pages of the sidebar, the page in front, and the search over
// the rows of every built page. Part 22, card A2208: the rows of the code
// colors, which go with every theme (`StyleModel.selectCode`, `setCodeColor`).

@MainActor
final class SettingsModel: NSObject, ObservableObject {
    let style: StyleModel
    /// Every page, in the web's groups and order; the window shows the built ones.
    let groups: [[SettingsPage]]
    /// The page asked for. One not built yet shows the Theme page.
    @Published var page = SettingsModel.firstPage {
        didSet {
            revealedThemeRow = nil
            endLink()
        }
    }
    /// Keep a conditional row available for this visit, even after its highlight fades.
    private var revealedThemeRow: String?
    /// The words of the search. Empty: the page in front.
    @Published var query = "" {
        didSet { if !query.isEmpty { endLink() } }
    }
    /// True while the window asks before "Restore the defaults".
    @Published var confirmingRestore = false
    /// Card A960. The row that the page brings into view and washes, by its id (the web's `flash`), for
    /// `flashTime`; nil: none.
    @Published private(set) var flash: String?
    /// How long a row stays washed: the web's 1.4 s. A test gives a shorter one.
    var flashTime: Duration = .milliseconds(1400)
    /// Grows with each flash: the end of an older one changes nothing.
    private(set) var flashes = 0
    private(set) var linkRing: ShowLinkRing?
    /// The lead: the app whose projects, agents, machines, account and usage the pages show (`app.work`,
    /// `app.chat`, `app.usage`); nil in a picture. A test gives its own.
    weak var app: AppModel?
    /// The menus of the app, which the Shortcuts page reads. A test gives its own.
    var appMenu: @MainActor () -> NSMenu? = { NSApp?.mainMenu }
    /// The row that the color panel sets while it is open for one.
    private(set) var picking: ThemeField?
    /// Card A944. The changes of the built pages' stores, which this model tells as its own.
    private var storeWatches: [AnyCancellable] = []

    /// The page the window opens at, as the web's `openSettings()`.
    static let firstPage = SettingsPageID.appearance

    init(style: StyleModel, groups: [[SettingsPage]] = SettingsPage.groups) {
        self.style = style
        self.groups = groups
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(styleChanged(_:)), name: StyleModel.didChange, object: style)
        watchStores()
    }

    @objc private func styleChanged(_ note: Notification) {
        objectWillChange.send()
    }

    var tokens: StyleTokens { style.tokens }
    /// The theme in front, as it was made.
    var theme: ThemeDef { style.settings.look.theme }
    /// The owner's changes of the theme in front.
    var custom: ThemeCustom { style.settings.customs[theme.id] ?? ThemeCustom() }

    // The pages.

    /// Card A960. Shows `page` with no search, and brings `row` into view and washes it (nil: the page alone). A new
    /// call replaces the flash before.
    func show(page: SettingsPageID, row: String?) {
        show(page: page, row: row, ring: nil)
    }

    func show(page: SettingsPageID, row: String?, ring: ShowLinkRing?) {
        query = ""
        self.page = page
        if page == .theme, let row, let split = ThemeRow.theme.first(where: { $0.id == row })?.onlyWhen,
           split != style.settings.look.split {
            revealedThemeRow = row
        }
        flashes += 1
        linkRing = row == nil ? nil : ring
        flash = row
        guard row != nil else { return }
        let mine = flashes
        let time = linkRing?.duration ?? flashTime
        Task { [weak self] in
            do { try await Task.sleep(for: time) } catch { return }
            guard let self, self.flashes == mine else { return }
            self.linkRing = nil
            self.flash = nil
        }
    }

    func endLink() {
        guard linkRing != nil else { return }
        flashes += 1
        linkRing = nil
        flash = nil
    }

    /// The built pages, in their groups and order, with no empty group: what the sidebar lists.
    var sidebar: [[SettingsPage]] {
        groups.map { $0.filter(\.isBuilt) }.filter { !$0.isEmpty }
    }

    /// The page in front: the one asked for once it is built, else the Theme page.
    var current: SettingsPage {
        let built = sidebar.joined()
        return built.first { $0.id == page } ?? built.first { $0.id == .theme } ?? .theme
    }

    /// The rows of the built pages, in the sidebar's order, each with its page: what the window's search reads,
    /// and what the command bar lists as "Category: Label".
    var pageRows: [(page: SettingsPage, row: SettingsPage.Row)] {
        sidebar.joined().flatMap { page in page.rows(self).map { (page, $0) } }
    }

    // The Theme page.

    /// The rows of the theme in front on the Theme page, in the web's order, but for Gap and Corners while the
    /// panels are flush.
    var rows: [ThemeRow] {
        let split = style.settings.look.split
        return ThemeRow.theme.filter { $0.onlyWhen == nil || $0.onlyWhen == split || $0.id == revealedThemeRow }
    }

    /// Card A2208. The rows of the group "Code colors", after `rows`.
    var codeRows: [ThemeRow] { ThemeRow.code }

    /// True when the owner changed the theme in front, or the code colors.
    var isChanged: Bool { style.settings.customs[theme.id] != nil || style.settings.codeIsChanged }

    /// What the header says after "Theme": the theme's name, and "as made" or "changed".
    var headerNote: String { "\(theme.name), \(isChanged ? "changed" : "as made")" }

    /// Count all the rows, including Gap and Corners while the panels are flush.
    var themeChangeCount: Int {
        let changes = ThemeRow.all.count { isChanged($0.field) }
        return changes + (style.settings.code.preset.id == CodePresets.all[0].id ? 0 : 1)
    }

    var themeSummary: String {
        let count = themeChangeCount
        guard count > 0 else { return headerNote }
        return "\(theme.name), \(count) \(count == 1 ? "change" : "changes")"
    }

    func resetAppearance(of id: String) {
        guard style.previewID == nil, theme.id == id else { return }
        style.setCustom(ThemeCustom(), for: id)
    }

    /// True when the owner changed any theme, or a value of a built page differs from its default: "Restore the
    /// defaults" has something to do.
    var hasChanges: Bool { !style.settings.customs.isEmpty || style.settings.codeIsChanged || stores.contains { $0.isChanged } }

    /// Card A944. The stores of the built pages, each once.
    private var stores: [any SettingsStore] {
        var seen = Set<ObjectIdentifier>()
        return sidebar.joined().compactMap { $0.store(self) }.filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    /// Card A944. A change in a built page's store is a change of this model: the side draws "Restore the
    /// defaults" again. Called again when a page's store is another (`editorSettings`).
    func watchStores() {
        storeWatches = stores.map { store in store.objectWillChange.sink { [weak self] in self?.objectWillChange.send() } }
    }

    /// True when the owner changed this theme.
    func isChanged(theme id: String) -> Bool { style.settings.customs[id] != nil }

    // The search.

    /// The words of the search, in lower case.
    private var words: [Substring] {
        query.lowercased().split(whereSeparator: \.isWhitespace)
    }

    /// The rows of the built pages that hold every word of the search in their label, description, keywords
    /// or page's name, under their page in the sidebar's order; nil when the search is empty.
    var results: [(page: SettingsPage, rows: [SettingsPage.Row])]? {
        let words = self.words
        guard !words.isEmpty else { return nil }
        var results: [(page: SettingsPage, rows: [SettingsPage.Row])] = []
        for (page, row) in pageRows {
            let text = "\(row.label) \(row.description ?? "") \(row.keywords) \(page.label)".lowercased()
            guard words.allSatisfy({ text.contains($0) }) else { continue }
            if results.last?.page.id == page.id {
                results[results.count - 1].rows.append(row)
            } else {
                results.append((page, [row]))
            }
        }
        return results
    }

    /// The rows of the Theme page that hold every word of the search, or nil when the search is empty. A row
    /// that its split hides is found too, as on the web.
    var found: [ThemeRow]? {
        let words = self.words
        guard !words.isEmpty else { return nil }
        return ThemeRow.all.filter { row in
            let text = row.searchText
            return words.allSatisfy { text.contains($0) }
        }
    }

    /// What the header of the results says: how many rows hold the words, or that none does.
    var resultsNote: String {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let count = results?.reduce(0) { $0 + $1.rows.count } ?? 0
        return count == 0 ? "nothing for “\(words)”" : "\(count) for “\(words)”"
    }

    /// Under the results when none was found. The web names words of sections that come later; these find rows.
    static let emptyHint = "Try another word, like gap, accent, file or terminal."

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
        case .codePreset: return style.settings.code.preset.id
        case .code(let role): return style.settings.code[role].hex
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
        // As the web's: the choice of preset has no way back of its own; "Reset to defaults" is the way.
        case .codePreset: return false
        case .code(let role): return style.settings.codeColors[role] != nil
        }
    }

    /// Sets one row of the theme in front from its text, live, through `StyleModel.setCustom`. Nil, or the value
    /// the theme has without this change, removes the change, as the web's `setThemeSetting`, so "as made"
    /// comes back when nothing is changed. A color takes `#rgb` or `#rrggbb` (the `#` may be left out), and
    /// empty is the theme's own. `.preset` puts the theme with that id in front. Card A2208: `.codePreset` puts the
    /// preset with that id in front; `.code` sets the owner's color of a role, and empty, or the preset's own color,
    /// gives the role back to the preset (the web's `setCodeColor`). False, and nothing changes, for a text that the
    /// row does not take.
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
        case .codePreset:
            guard let text, CodePresets.named(text) != nil else { return false }
            style.selectCode(text)
            return true
        case .code(let role):
            guard let text, !text.isEmpty else {
                style.setCodeColor(nil, for: role)
                return true
            }
            guard let color = Self.color(text) else { return false }
            style.setCodeColor(color, for: role)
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

    /// "Reset to defaults": the theme in front as it was made, and (card A2208) the code colors as their first preset
    /// has them, as the web's `resetPage`. The other themes keep their changes.
    func resetTheme() {
        style.setCustom(ThemeCustom(), for: theme.id)
        style.resetCode()
    }

    /// "Restore the defaults", once confirmed: every theme as it was made, the first preset of the code colors with
    /// no color of the owner (card A2208), and every value of every built page back to its default, as the web's.
    /// The theme in front stays in front.
    func restoreDefaults() {
        for id in style.settings.customs.keys.sorted() {
            style.setCustom(ThemeCustom(), for: id)
        }
        style.resetCode()
        for store in stores { store.restore() }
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
