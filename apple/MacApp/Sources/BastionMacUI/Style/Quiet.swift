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

    /// The colors of the design, in place of the first theme while the owner has not changed that one.
    /// `frame` (the sidebar) comes out as #15141a and `work` (a chat) as #191919.
    static let look = ThemeLook(
        ThemeDef(
            id: "quiet", name: "Quiet", note: "Two flat grounds, hairlines and small dots of color.", shape: .soft,
            colors: ThemeColors(
                window: RGB(red: 0x15, green: 0x14, blue: 0x1b), sheet: RGB(red: 0x15, green: 0x15, blue: 0x15),
                raised: RGB(red: 0x26, green: 0x26, blue: 0x26), text: RGB(red: 0xeb, green: 0xeb, blue: 0xec),
                soft: RGB(red: 0xa2, green: 0xa2, blue: 0xa6), accent: RGB(red: 0x5b, green: 0x9c, blue: 0xf6)),
            display: .system, ui: nil),
        custom: ThemeCustom(split: .line, radius: 0, tabBar: Double(bar), depth: 100))

    static func look(of settings: StyleSettings) -> ThemeLook {
        let theme = Themes.named(settings.themeID) ?? Themes.all[0]
        return look(for: theme, custom: settings.customs[theme.id] ?? ThemeCustom())
    }

    /// Keep panels flush when switching colors or tab shapes unless the owner chose a gap.
    static func look(for theme: ThemeDef, custom: ThemeCustom, enabled: Bool = Quiet.on) -> ThemeLook {
        guard enabled else { return ThemeLook(theme, custom: custom) }
        if theme.id == Themes.all[0].id, custom.isEmpty { return look }
        var custom = custom
        if custom.split == nil { custom.split = .line }
        return ThemeLook(theme, custom: custom)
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
