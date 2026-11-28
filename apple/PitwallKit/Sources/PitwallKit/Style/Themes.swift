import Foundation

// The 22 themes of the web, copied from `themes` in theme-explorer.tsx.

extension RGB {
    /// A color from `0xrrggbb`. It cannot fail, so the catalog needs no hex that reads.
    static func literal(_ value: UInt32) -> RGB {
        RGB(red: UInt8((value >> 16) & 0xff), green: UInt8((value >> 8) & 0xff), blue: UInt8(value & 0xff))
    }
}

extension Themes {
    static let catalog: [ThemeDef] = [
        ThemeDef(
            id: "cursor", name: "Cursor", note: "Flush square tabs with a blue edge and quiet panels.", shape: .cursor,
            colors: ThemeColors(
                window: RGB.literal(0x151515),
                sheet: RGB.literal(0x1f1f1f),
                raised: RGB.literal(0x2b2b2b),
                text: RGB.literal(0xe9e9e9),
                soft: RGB.literal(0xa5a5a5),
                accent: RGB.literal(0x3ba3f5)
            ),
            display: .geist, ui: nil
        ),
        ThemeDef(
            id: "graphite", name: "Graphite", note: "Soft inset panels and familiar rounded tabs.", shape: .soft,
            colors: ThemeColors(
                window: RGB.literal(0x161615),
                sheet: RGB.literal(0x1e1e1d),
                raised: RGB.literal(0x30302e),
                text: RGB.literal(0xedecea),
                soft: RGB.literal(0xa9a8a4),
                accent: RGB.literal(0xd9c7a5)
            ),
            display: .system, ui: nil
        ),
        ThemeDef(
            id: "slate", name: "Slate", note: "Cool slate panels, crisp borders and compact tabs.", shape: .framed,
            colors: ThemeColors(
                window: RGB.literal(0x15191e),
                sheet: RGB.literal(0x20262d),
                raised: RGB.literal(0x303945),
                text: RGB.literal(0xe2e9f0),
                soft: RGB.literal(0xa2afbd),
                accent: RGB.literal(0x8cbcf4)
            ),
            display: .manrope, ui: nil
        ),
        ThemeDef(
            id: "midnight", name: "Midnight", note: "Deep navy surfaces with a fine electric-blue underline.", shape: .underline,
            colors: ThemeColors(
                window: RGB.literal(0x101827),
                sheet: RGB.literal(0x172338),
                raised: RGB.literal(0x253851),
                text: RGB.literal(0xe4edf9),
                soft: RGB.literal(0xa3b3c9),
                accent: RGB.literal(0x76b8ff)
            ),
            display: .jakarta, ui: nil
        ),
        ThemeDef(
            id: "obsidian", name: "Obsidian", note: "Near-black chrome and high-contrast floating tabs.", shape: .capsule,
            colors: ThemeColors(
                window: RGB.literal(0x0d0d0e),
                sheet: RGB.literal(0x181819),
                raised: RGB.literal(0x303034),
                text: RGB.literal(0xf2f2f2),
                soft: RGB.literal(0xb0b0b4),
                accent: RGB.literal(0xd5d4de)
            ),
            display: .bricolage, ui: nil
        ),
        ThemeDef(
            id: "forest", name: "Forest", note: "Moss-toned surfaces with a grounded, square frame.", shape: .cursor,
            colors: ThemeColors(
                window: RGB.literal(0x131b17),
                sheet: RGB.literal(0x1b2922),
                raised: RGB.literal(0x2d4035),
                text: RGB.literal(0xe4efe6),
                soft: RGB.literal(0xa5b8aa),
                accent: RGB.literal(0x8bd49c)
            ),
            display: .fraunces, ui: nil
        ),
        ThemeDef(
            id: "clay", name: "Clay", note: "Warm charcoal, terracotta highlights and softened corners.", shape: .soft,
            colors: ThemeColors(
                window: RGB.literal(0x1d1715),
                sheet: RGB.literal(0x29201d),
                raised: RGB.literal(0x40312c),
                text: RGB.literal(0xf2e8df),
                soft: RGB.literal(0xbaa99e),
                accent: RGB.literal(0xe2a77e)
            ),
            display: .newsreader, ui: nil
        ),
        ThemeDef(
            id: "plum", name: "Plum", note: "Deep plum panels and a violet tab underline.", shape: .underline,
            colors: ThemeColors(
                window: RGB.literal(0x1a1520),
                sheet: RGB.literal(0x261e2d),
                raised: RGB.literal(0x3c3046),
                text: RGB.literal(0xf0e8f2),
                soft: RGB.literal(0xb8a8bb),
                accent: RGB.literal(0xd3a3e9)
            ),
            display: .instrumentSerif, ui: nil
        ),
        ThemeDef(
            id: "ocean", name: "Ocean", note: "Petrol blues, rounded controls and a cool aqua accent.", shape: .capsule,
            colors: ThemeColors(
                window: RGB.literal(0x101b20),
                sheet: RGB.literal(0x182a31),
                raised: RGB.literal(0x29414a),
                text: RGB.literal(0xe0eff0),
                soft: RGB.literal(0x9db9bc),
                accent: RGB.literal(0x83d1cf)
            ),
            display: .figtree, ui: nil
        ),
        ThemeDef(
            id: "industrial", name: "Industrial", note: "Square graphite with a strong amber edge.", shape: .framed,
            colors: ThemeColors(
                window: RGB.literal(0x181817),
                sheet: RGB.literal(0x252522),
                raised: RGB.literal(0x383834),
                text: RGB.literal(0xf0eee5),
                soft: RGB.literal(0xb8b6a9),
                accent: RGB.literal(0xe4bb68)
            ),
            display: .bricolage, ui: nil
        ),
        ThemeDef(
            id: "ember", name: "Ember", note: "Burnished brown surfaces and a copper active tab.", shape: .cursor,
            colors: ThemeColors(
                window: RGB.literal(0x201716),
                sheet: RGB.literal(0x2b201e),
                raised: RGB.literal(0x41312d),
                text: RGB.literal(0xf4e8e2),
                soft: RGB.literal(0xbba8a0),
                accent: RGB.literal(0xec9d79)
            ),
            display: .sourceSerif, ui: nil
        ),
        ThemeDef(
            id: "moon", name: "Moon", note: "Neutral grey with airy controls and a silver accent.", shape: .capsule,
            colors: ThemeColors(
                window: RGB.literal(0x1a1b1f),
                sheet: RGB.literal(0x25262c),
                raised: RGB.literal(0x3b3d46),
                text: RGB.literal(0xedeef3),
                soft: RGB.literal(0xb3b5c0),
                accent: RGB.literal(0xc4cbdd)
            ),
            display: .rounded, ui: nil
        ),
        ThemeDef(
            id: "evergreen", name: "Evergreen", note: "Dark spruce with framed panels and mint details.", shape: .framed,
            colors: ThemeColors(
                window: RGB.literal(0x101c1a),
                sheet: RGB.literal(0x1b2a27),
                raised: RGB.literal(0x2d413c),
                text: RGB.literal(0xe3f0e9),
                soft: RGB.literal(0xa2bcb0),
                accent: RGB.literal(0x98dcb8)
            ),
            display: .dmSans, ui: nil
        ),
        ThemeDef(
            id: "wine", name: "Wine", note: "Burgundy-tinted surfaces with softly raised tabs.", shape: .soft,
            colors: ThemeColors(
                window: RGB.literal(0x20171b),
                sheet: RGB.literal(0x2d2026),
                raised: RGB.literal(0x433139),
                text: RGB.literal(0xf2e8eb),
                soft: RGB.literal(0xbea9af),
                accent: RGB.literal(0xdf9cad)
            ),
            display: .newYork, ui: nil
        ),
        ThemeDef(
            id: "ultraviolet", name: "Ultraviolet", note: "Ink-purple panels with a sharp lavender edge.", shape: .cursor,
            colors: ThemeColors(
                window: RGB.literal(0x171524),
                sheet: RGB.literal(0x211e32),
                raised: RGB.literal(0x332e4b),
                text: RGB.literal(0xece9f9),
                soft: RGB.literal(0xaca6c2),
                accent: RGB.literal(0xb6a2ff)
            ),
            display: .instrumentSans, ui: nil
        ),
        ThemeDef(
            id: "sandstone", name: "Sandstone", note: "Warm stone greys and gentle, pill-shaped controls.", shape: .capsule,
            colors: ThemeColors(
                window: RGB.literal(0x1c1a17),
                sheet: RGB.literal(0x292620),
                raised: RGB.literal(0x403b32),
                text: RGB.literal(0xf0ece1),
                soft: RGB.literal(0xb9b1a0),
                accent: RGB.literal(0xe2c48b)
            ),
            display: .fraunces, ui: nil
        ),
        ThemeDef(
            id: "fjord", name: "Fjord", note: "Muted blue-grey with a clean underline and flat panels.", shape: .underline,
            colors: ThemeColors(
                window: RGB.literal(0x182027),
                sheet: RGB.literal(0x222e38),
                raised: RGB.literal(0x344554),
                text: RGB.literal(0xe5edf1),
                soft: RGB.literal(0xa6b6c1),
                accent: RGB.literal(0x98c8df)
            ),
            display: .inter, ui: nil
        ),
        ThemeDef(
            id: "olive", name: "Olive", note: "Earthy olive chrome with a precise framed tab bar.", shape: .framed,
            colors: ThemeColors(
                window: RGB.literal(0x191b16),
                sheet: RGB.literal(0x272a21),
                raised: RGB.literal(0x3b4032),
                text: RGB.literal(0xedefe4),
                soft: RGB.literal(0xb5b9a6),
                accent: RGB.literal(0xc6d68f)
            ),
            display: .manrope, ui: nil
        ),
        ThemeDef(
            id: "rosewood", name: "Rosewood", note: "Dusty rose accents on warm, rounded charcoal.", shape: .soft,
            colors: ThemeColors(
                window: RGB.literal(0x21191a),
                sheet: RGB.literal(0x302326),
                raised: RGB.literal(0x463438),
                text: RGB.literal(0xf3e9e9),
                soft: RGB.literal(0xbea9ac),
                accent: RGB.literal(0xe5a9ae)
            ),
            display: .newsreader, ui: nil
        ),
        ThemeDef(
            id: "terminal", name: "Terminal", note: "Flat black panels, square tabs and a green edge.", shape: .cursor,
            colors: ThemeColors(
                window: RGB.literal(0x101512),
                sheet: RGB.literal(0x19211b),
                raised: RGB.literal(0x2b3a2d),
                text: RGB.literal(0xe0eee1),
                soft: RGB.literal(0xa1b5a3),
                accent: RGB.literal(0x88dc98)
            ),
            display: .jetbrains, ui: nil
        ),
        // Notion's own dark theme: its warm greys (the page darker than the frame around it), flush panels, quiet tabs, one blue.
        ThemeDef(
            id: "notion", name: "Notion", note: "Notion's warm greys, flush panels and quiet tabs with a line under the one in front.", shape: .notion,
            colors: ThemeColors(
                window: RGB.literal(0x252525),
                sheet: RGB.literal(0x191919),
                raised: RGB.literal(0x262626),
                text: RGB.literal(0xd4d4d4),
                soft: RGB.literal(0x9b9b9b),
                accent: RGB.literal(0x2383e2)
            ),
            display: .system, ui: nil
        ),
        ThemeDef(
            id: "affect", name: "Affect", note: "affectUI's near-black, soft 16 px cards, Inter and one blue.", shape: .affect,
            colors: ThemeColors(
                window: RGB.literal(0x0c0c0d),
                sheet: RGB.literal(0x141415),
                raised: RGB.literal(0x222225),
                text: RGB.literal(0xededed),
                soft: RGB.literal(0xa1a1a6),
                accent: RGB.literal(0x4d8dff)
            ),
            display: .inter, ui: .inter
        ),
    ]
}
