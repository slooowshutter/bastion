import Foundation
import OSLog
import BastionKit

private let styleLogger = Logger(subsystem: "bastion", category: "style")

/// The theme in front and the owner's changes of it. It saves each change
/// and tells the views, which draw again. No view reads it yet (card A905).
/// Part 22, card A2208: also the code colors, which go with every theme.
@MainActor
public final class StyleModel {
    /// Posted, with the model as object, after every change that the views must draw again.
    public static let didChange = Notification.Name("bastion.style.didChange")
    /// The key of the saved settings in `UserDefaults`: the JSON of `StyleSettings`.
    public static let defaultsKey = "bastion.style"

    private let defaults: UserDefaults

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
        settings = loaded
        tokens = StyleTokens(loaded.look, code: loaded.code)
    }

    public private(set) var settings: StyleSettings
    /// The values of the theme in front, with its changes. Computed again only when the settings change.
    public private(set) var tokens: StyleTokens

    /// Puts this theme in front. An id that no theme has changes nothing and posts nothing. Part 22, card A2202: the Notion
    /// theme is a preset of its colors, its tabs and the Notion layout, as the web's `setTheme`: picking it, also
    /// again, sets the app's layout to Notion; another theme keeps the layout.
    public func select(_ themeID: String) {
        guard Themes.named(themeID) != nil else { return }
        if themeID == "notion" { AppearanceSettings.current.layout = .notion }
        var next = settings
        next.themeID = themeID
        apply(next)
    }

    /// The next (+1) or the one before (-1) in the order of `Themes.all`, round the end.
    public func step(by offset: Int) {
        let all = Themes.all
        let current = all.firstIndex { $0.id == settings.themeID } ?? 0
        let index = ((current + offset) % all.count + all.count) % all.count
        select(all[index].id)
    }

    public func setCustom(_ custom: ThemeCustom, for themeID: String) {
        var next = settings
        next.setCustom(custom, for: themeID)
        apply(next)
    }

    /// Card A2208. Puts this preset of the code colors in front; the owner's colors of the roles stay over it, as
    /// on the web. An id that no preset has changes nothing and posts nothing.
    public func selectCode(_ presetID: String) {
        guard CodePresets.named(presetID) != nil else { return }
        var next = settings
        next.codePreset = presetID
        apply(next)
    }

    /// Card A2208. Sets the owner's color of one role of code. Nil, or the preset's own, gives the role back to
    /// the preset.
    public func setCodeColor(_ color: RGB?, for role: CodeRole) {
        var next = settings
        next.setCodeColor(color, for: role)
        apply(next)
    }

    /// Card A2208. The first preset, with no color of the owner: "Restore the defaults" and "Reset to defaults".
    public func resetCode() {
        var next = settings
        next.codePreset = CodePresets.all[0].id
        next.codeColors = [:]
        apply(next)
    }

    private func apply(_ next: StyleSettings) {
        guard next != settings else { return }
        settings = next
        tokens = StyleTokens(next.look, code: next.code)
        do {
            defaults.set(try JSONEncoder().encode(next), forKey: Self.defaultsKey)
        } catch {
            styleLogger.error("The style was not saved: \(error)")
        }
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
