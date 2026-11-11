import AppKit

/// The look of design 15, "Focus", as numbers. The source is
/// `design/explorer/app/test/ide/variants/v15-focus-peek.tsx`, and
/// `design/reference/SHEET.md` shows the same values with the line of the
/// source for each. A view never writes a color, a size or a font of its
/// own: it takes it from here.
public enum Theme {
    public enum Color {
        /// The window. Pure black.
        public static let bg = NSColor(srgbHex: 0x000000)
        /// Drawers, cards, the peek window.
        public static let surface = NSColor(srgbHex: 0x0b0b0c)
        /// Menus, the selected pill, small buttons.
        public static let raised = NSColor(srgbHex: 0x131314)
        /// A selected or pressed row.
        public static let hover = NSColor(srgbHex: 0x19191b)
        /// Thin lines: white at 8 percent.
        public static let line = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08)
        /// Borders of floating panels: white at 14 percent.
        public static let lineStrong = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14)
        /// The pointer is over a row or a button: white at 6 percent.
        public static let hoverWash = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.06)
        public static let text = NSColor(srgbHex: 0xf4f4f5)
        public static let body = NSColor(srgbHex: 0xd0d0d4)
        public static let soft = NSColor(srgbHex: 0xa0a0a6)
        public static let mute = NSColor(srgbHex: 0x6c6c73)
        public static let faint = NSColor(srgbHex: 0x3f3f45)
        public static let add = NSColor(srgbHex: 0x74d39a)
        public static let del = NSColor(srgbHex: 0xf0766b)
        public static let amber = NSColor(srgbHex: 0xf0b545)
        public static let orange = NSColor(srgbHex: 0xf5894d)
        public static let blue = NSColor(srgbHex: 0x6ea8ff)
    }

    /// Lengths in points.
    public enum Metric {
        /// The window is never narrower or lower than this.
        public static let windowMinWidth: CGFloat = 1180
        public static let windowMinHeight: CGFloat = 640
        /// The size of the reference screenshots.
        public static let referenceSize = NSSize(width: 1512, height: 945)

        public static let headerHeight: CGFloat = 48
        public static let headerPadding: CGFloat = 16
        /// The left edge of the title: after the three window buttons.
        public static let headerTitleLeft: CGFloat = 84
        public static let headerTitleSize: CGFloat = 13
        public static let headerMetaSize: CGFloat = 12

        public static let railWidth: CGFloat = 44
        public static let railRowHeight: CGFloat = 28
        public static let railTopPadding: CGFloat = 8
        public static let railBottomPadding: CGFloat = 12
        /// Space above and below the line between two groups of the rail.
        public static let railGroupGap: CGFloat = 8
        public static let railDot: CGFloat = 8
        /// The white mark at the left of the selected row.
        public static let railMarkWidth: CGFloat = 2
        public static let railMarkHeight: CGFloat = 16
        public static let railButton: CGFloat = 28
        public static let railButtonRadius: CGFloat = 8

        public static let iconBarWidth: CGFloat = 44
        public static let toolButton: CGFloat = 32
        public static let toolButtonRadius: CGFloat = 8
        public static let toolIcon: CGFloat = 17
        public static let toolGap: CGFloat = 4
        public static let iconBarTopPadding: CGFloat = 8
        public static let toolDividerWidth: CGFloat = 20

        public static let drawerWidth: CGFloat = 440
        public static let drawerRadius: CGFloat = 12
        /// The drawer ends this far above the bottom of the window.
        public static let drawerBottomInset: CGFloat = 8
        public static let drawerHeaderHeight: CGFloat = 48
        public static let drawerTitleSize: CGFloat = 15
        public static let drawerTitleLeft: CGFloat = 20
        public static let drawerMetaSize: CGFloat = 12

        /// The row of terminal tabs at the top of the middle pane.
        public static let tabBarHeight: CGFloat = 40
        public static let tabBarPadding: CGFloat = 10
        public static let tabHeight: CGFloat = 28
        public static let tabPaddingX: CGFloat = 10
        public static let tabRadius: CGFloat = 8
        public static let tabGap: CGFloat = 4
        public static let tabDot: CGFloat = 6
        public static let tabInnerGap: CGFloat = 8
        public static let tabTitleSize: CGFloat = 12.5
        public static let tabHostSize: CGFloat = 11.5
        public static let tabAddIcon: CGFloat = 16

        /// The terminal: text size, and the space around the text.
        public static let terminalFontSize: CGFloat = 12
        public static let terminalPaddingX: CGFloat = 16
        public static let terminalPaddingTop: CGFloat = 8
        public static let terminalPaddingBottom: CGFloat = 16
    }

    public enum Font {
        /// Text of the interface. Design 15 uses Inter. The app uses the
        /// system font (CONTRACTS.md section 13, item 13).
        public static func ui(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
            NSFont.systemFont(ofSize: size, weight: weight)
        }

        /// Code, paths and terminals. Design 15 uses JetBrains Mono. The app
        /// uses the system monospaced font.
        public static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
            NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        }
    }
}

extension NSColor {
    /// An opaque sRGB color from 0xRRGGBB.
    public convenience init(srgbHex hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: 1
        )
    }

    /// An opaque sRGB color from "#rrggbb". `nil` for any other text.
    public convenience init?(hexString: String) {
        guard hexString.count == 7, hexString.hasPrefix("#"), let value = UInt32(hexString.dropFirst(), radix: 16) else {
            return nil
        }
        self.init(srgbHex: value)
    }
}
