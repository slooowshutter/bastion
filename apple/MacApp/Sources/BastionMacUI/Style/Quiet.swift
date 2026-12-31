import AppKit
import BastionKit

/// The design of December 2026: two flat grounds, hairlines, a fill only under the pointer or on the
/// selected row, and color only as a small dot or a number. It changes how the views are drawn and laid
/// out, never what they can do.
public enum Quiet {
    /// The key of the owner's choice in `UserDefaults`: `classic` gives the look of before back.
    public static let defaultsKey = "bastion.design"

    /// Set once by the app, before its first view, and only read after: so a length that is computed off
    /// the main actor can read it too. A test never sets it, so every test keeps the look it was written for.
    nonisolated(unsafe) public static var on = false

    // The style engine mixes the window and sheet for the sidebar, and the raised color and sheet for work.
    static let look = palette(light: false)
    static let paper = palette(light: true)

    private static func palette(light: Bool) -> ThemeLook {
        let colors = light ? ThemeColors(
            window: RGB(red: 0xea, green: 0xeb, blue: 0xe6), sheet: RGB(red: 0xff, green: 0xfe, blue: 0xf9),
            raised: RGB(red: 0xff, green: 0xff, blue: 0xff), text: RGB(red: 0x21, green: 0x2b, blue: 0x28),
            soft: RGB(red: 0x56, green: 0x62, blue: 0x5c), accent: RGB(red: 0x28, green: 0x71, blue: 0x5c)
        ) : ThemeColors(
            window: RGB(red: 0x23, green: 0x21, blue: 0x1f), sheet: RGB(red: 0x14, green: 0x13, blue: 0x12),
            raised: RGB(red: 0x25, green: 0x22, blue: 0x20), text: RGB(red: 0xf0, green: 0xee, blue: 0xec),
            soft: RGB(red: 0xbb, green: 0xb5, blue: 0xaf), accent: RGB(red: 0xe6, green: 0xb4, blue: 0x90))
        let theme = ThemeDef(id: light ? "paper" : "studio", name: light ? "Paper" : "Studio",
                             note: "Follows the Mac appearance.", shape: .soft, colors: colors, display: .system, ui: nil)
        return ThemeLook(theme, custom: ThemeCustom(split: .line, radius: 0, tabBar: Double(bar), depth: 100))
    }

    static func look(of settings: StyleSettings, light: Bool = false) -> ThemeLook {
        let theme = Themes.named(settings.themeID) ?? Themes.all[0]
        return look(for: theme, custom: settings.customs[theme.id] ?? ThemeCustom(), light: light)
    }

    /// Keep panels flush when switching colors or tab shapes unless the owner chose a gap.
    static func look(for theme: ThemeDef, custom: ThemeCustom, enabled: Bool = Quiet.on, light: Bool = false) -> ThemeLook {
        guard enabled else { return ThemeLook(theme, custom: custom) }
        if theme.id == Themes.all[0].id, custom.isEmpty { return light ? paper : look }
        var custom = custom
        if custom.split == nil { custom.split = .line }
        return ThemeLook(theme, custom: custom)
    }

    static func tokens(for settings: StyleSettings, light: Bool) -> StyleTokens {
        let palette = look(of: settings, light: light)
        guard palette == paper else { return StyleTokens(palette, code: settings.code) }
        var colors = settings.codeColors
        for role in CodeRole.allCases where colors[role] == nil {
            colors[role] = RGB.mix(settings.code[role], palette.colors.text, 0.35)
        }
        return StyleTokens(palette, code: CodeColors(preset: settings.code.preset, custom: colors))
    }

    /// A row of a list, and the bar at the top of a column.
    static let row: CGFloat = 28
    static let bar: CGFloat = 40
    static let radius: CGFloat = 7
    /// The size of the words of a row, a tab and a button.
    static let text: CGFloat = 13

    /// The space above and below a tab in the bar, and the side of a button of the bar.
    static let tabBlock: CGFloat = 6
    static let button: CGFloat = 28
    /// The room of the window's three lights at the left of the top row.
    static let lights: CGFloat = 78
    /// The dot of a state.
    static let dot: CGFloat = 6

    /// The four states, as dots and numbers.
    @MainActor static let ask = NSColor(srgbHex: 0xf0a23b)
    @MainActor static let run = NSColor(srgbHex: 0x5b9cf6)
    @MainActor static let done = NSColor(srgbHex: 0x3fbf7f)
    @MainActor static let fail = NSColor(srgbHex: 0xe5534b)

    /// The color of a state's dot. Nil: the state has none.
    @MainActor static func color(of mark: AgentDot?) -> NSColor? {
        switch mark {
        case nil, .idle?: nil
        case .working?: run
        case .needsYou?: ask
        case .error?: fail
        case .unread?: done
        }
    }
}
