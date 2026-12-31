import AppKit
import OSLog
import BastionKit

private let styleLogger = Logger(subsystem: "bastion", category: "style")

/// The theme in front and the owner's changes of it. A palette highlight
/// redraws the same views as a saved change, without saving anything.
/// Part 22, card A2208: also the code colors, which go with every theme.
@MainActor
public final class StyleModel {
    /// Posted, with the model as object, after every change that the views must draw again.
    public static let didChange = Notification.Name("bastion.style.didChange")
    /// The key of the saved settings in `UserDefaults`: the JSON of `StyleSettings`.
    public static let defaultsKey = "bastion.style"

    private var appearanceObservation: NSKeyValueObservation?
    private let defaults: UserDefaults
    private var saved: StyleSettings
    private(set) var previewID: UUID?

    /// The saved settings, or `StyleSettings()` when nothing is saved. A value that does not decode is
    /// logged with its cause and the defaults are used; it is replaced only at the next change.
    public init(defaults: UserDefaults) {
        self.defaults = defaults
        var loaded = StyleSettings()
        if let data = defaults.object(forKey: Self.defaultsKey) {
            do {
                guard let data = data as? Data else {
                    throw CocoaError(.coderReadCorrupt, userInfo: [NSLocalizedDescriptionKey: "the saved style is not data"])
                }
                loaded = try JSONDecoder().decode(StyleSettings.self, from: data)
            } catch {
                styleLogger.error("The saved style was not read, the defaults are used: \(error)")
            }
        }
        saved = loaded
        settings = loaded
        let app = Quiet.on ? NSApplication.shared : nil
        tokens = Quiet.tokens(for: loaded, light: app?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
        appearanceObservation = app?.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in self?.refreshAppearance() }
        }
    }

    public private(set) var settings: StyleSettings
    /// The values of the theme in front, with its changes. Computed again only when the settings change.
    public private(set) var tokens: StyleTokens

    /// Only the latest picker can change or dismiss the preview. A second
    /// window starts at the saved choice, never the first window's highlight.
    func beginPreview() -> UUID {
        let id = UUID()
        previewID = id
        display(saved)
        return id
    }

    func preview(_ field: ThemeField, value: String, id: UUID) {
        guard id == previewID else { return }
        var next = saved
        switch field {
        case .preset where Themes.named(value) != nil: next.themeID = value
        case .codePreset where CodePresets.named(value) != nil: next.codePreset = value
        default: return
        }
        display(next)
    }

    func endPreview(_ id: UUID) {
        guard id == previewID else { return }
        previewID = nil
        display(saved)
    }

    /// Puts this theme in front. An id that no theme has changes nothing and posts nothing. Part 22, card A2202: the Notion
    /// theme is a preset of its colors, its tabs and the Notion layout, as the web's `setTheme`: picking it, also
    /// again, sets the app's layout to Notion; another theme keeps the layout.
    public func select(_ themeID: String) {
        guard Themes.named(themeID) != nil else { return }
        if themeID == "notion" { AppearanceSettings.current.layout = .notion }
        var next = saved
        next.themeID = themeID
        apply(next)
    }

    /// The next (+1) or the one before (-1) in the order of `Themes.all`, round the end.
    public func step(by offset: Int) {
        let all = Themes.all
        let current = all.firstIndex { $0.id == saved.themeID } ?? 0
        let index = ((current + offset) % all.count + all.count) % all.count
        select(all[index].id)
    }

    public func setCustom(_ custom: ThemeCustom, for themeID: String) {
        var next = saved
        next.setCustom(custom, for: themeID)
        apply(next)
    }

    /// Card A2208. Puts this preset of the code colors in front; the owner's colors of the roles stay over it, as
    /// on the web. An id that no preset has changes nothing and posts nothing.
    public func selectCode(_ presetID: String) {
        guard CodePresets.named(presetID) != nil else { return }
        var next = saved
        next.codePreset = presetID
        apply(next)
    }

    /// Card A2208. Sets the owner's color of one role of code. Nil, or the preset's own, gives the role back to
    /// the preset.
    public func setCodeColor(_ color: RGB?, for role: CodeRole) {
        var next = saved
        next.setCodeColor(color, for: role)
        apply(next)
    }

    /// Card A2208. The first preset, with no color of the owner: "Restore the defaults" and "Reset to defaults".
    public func resetCode() {
        var next = saved
        next.codePreset = CodePresets.all[0].id
        next.codeColors = [:]
        apply(next)
    }

    /// Keep the selected preset and publish one change for all of its roles.
    func resetCodeOverrides() {
        guard previewID == nil, !saved.codeColors.isEmpty else { return }
        var next = saved
        next.codeColors = [:]
        apply(next)
    }

    private func apply(_ next: StyleSettings) {
        // Even a deliberate re-selection of the saved choice supersedes a
        // preview. The displayed value may already be the choice we save.
        previewID = nil
        if next != saved {
            saved = next
            do {
                defaults.set(try JSONEncoder().encode(next), forKey: Self.defaultsKey)
            } catch {
                styleLogger.error("The style was not saved: \(error)")
            }
        }
        display(next)
    }

    private func display(_ next: StyleSettings) {
        guard next != settings else { return }
        settings = next
        refreshAppearance(force: true)
    }

    private func refreshAppearance(force: Bool = false) {
        let light = Quiet.on && NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        let updated = Quiet.tokens(for: settings, light: light)
        guard force || tokens != updated else { return }
        tokens = updated
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
