import AppKit
import BastionKit

// Card A932. The look "Classic" of the status bar
// (testing-ui/app/variants/statusbar/v01-classic.tsx), each value with the
// web's, the colors from the theme in front (`Theme.style`).

@MainActor
enum StatusBarLook {
    /// `h-[24px]`.
    static let height: CGFloat = 24

    /// The theme's accent, end to end.
    static var background: NSColor { Theme.style.accent.color() }
    /// The words and the icons: the web's `--theme-ink`, the window's color.
    static var ink: NSColor { Theme.style.window.color() }

    /// `text-[12px]`, weight 500; a warning or an error at 600. Numbers are
    /// `tabular-nums`, so a count that changes does not move its neighbours.
    static let textSize: CGFloat = 12
    static let textWeight: NSFont.Weight = .medium
    static let loudWeight: NSFont.Weight = .semibold

    static func font(loud: Bool) -> NSFont {
        let font = Theme.style.font(textSize, loud ? loudWeight : textWeight)
        let tabular = font.fontDescriptor.addingAttributes([
            .featureSettings: [
                [NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]
            ]
        ])
        return NSFont(descriptor: tabular, size: textSize) ?? font
    }

    /// Lucide's icons stand in a box of 13 (`size={13}`) and draw about 11
    /// of it, with a line of 1 point (`strokeWidth={1.9}` on a grid of 24).
    /// An SF Symbol draws that at 10.5 points and medium weight: a circle
    /// fills the box of 13. A wider symbol (a computer and a phone) keeps
    /// its width, so it is not drawn smaller than the others.
    static let icon: CGFloat = 13
    static let symbolSize: CGFloat = 10.5
    static let symbolWeight: NSFont.Weight = .medium

    /// `px-2` round an item, `px-3` round the Mac at the left edge, and
    /// `gap-1.5` between the icon and the words.
    static let paddingX: CGFloat = 8
    static let edgePaddingX: CGFloat = 12
    static let gap: CGFloat = 6

    /// Black over the accent: the Mac's block at the left edge
    /// (`rgba(0,0,0,0.2)`), the plate of a warning or an error (0.16), the
    /// wash under the pointer (`hover:bg-black/[0.12]`) and while pressed or
    /// open (`data-[active]:bg-black/[0.16]`).
    static let shade = RGB(red: 0, green: 0, blue: 0)
    static let edgeAlpha = 0.2
    static let plateAlpha = 0.16
    static let hoverAlpha = 0.12
    static let pressedAlpha = 0.16

    /// Where a side gives way it fades over this much, and each side keeps
    /// this much room for it (the web's `Spread`: `pr-6`, `pl-6` and a mask
    /// of 24 px).
    static let fade: CGFloat = 24
}

// Card A933. The menus of the bar, the web's `Sheet`, `ItemMenu` and
// `ContextMenu` (statusbar/index.tsx).

extension StatusBarLook {
    /// An item's menu is 300 wide, the right-click menu 252, at least 8 from
    /// the window's sides; an item's sits 6 above it, the right-click one 4
    /// above the pointer. At most 560 high, or 70 percent of the window.
    static let menuWidth: CGFloat = 300
    static let contextWidth: CGFloat = 252
    static let menuMargin: CGFloat = 8
    static let menuGap: CGFloat = 6
    static let contextGap: CGFloat = 4
    static let menuMaxHeight: CGFloat = 560
    static let menuMaxShare: CGFloat = 0.7
    /// `rounded-[12px] p-1.5`, on the theme's menu color (`raised`).
    static let menuRadius: CGFloat = 12
    static let menuPadding: CGFloat = 6
    /// `0 0 0 1px rgba(255,255,255,0.08), 0 28px 56px -16px rgba(8,8,6,0.9), 0 6px 14px -6px rgba(8,8,6,0.6)`.
    static let menuRing = RGB(red: 0xff, green: 0xff, blue: 0xff)
    static let menuRingAlpha = 0.08
    static let menuShadow: [Shadow] = [
        Shadow(inset: false, x: 0, y: 28, blur: 56, spread: -16, color: RGB(red: 8, green: 8, blue: 6), alpha: 0.9),
        Shadow(inset: false, x: 0, y: 6, blur: 14, spread: -6, color: RGB(red: 8, green: 8, blue: 6), alpha: 0.6),
    ]
    /// It comes in over 140 ms (`ease [0.2, 0, 0, 1]`) from 4 lower, and goes in 100 ms.
    static let menuIn: TimeInterval = 0.14
    static let menuOut: TimeInterval = 0.1
    static let menuRise: CGFloat = 4
    static var menuEase: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.2, 0, 0, 1) }
    /// Escape closes it.
    static let escapeKey: UInt16 = 53
    /// A menu that scrolls fades over 24 at an edge with more lines past it.
    static let menuFade: CGFloat = 24

    /// The words of a menu: `text-[13px]`; the title and a row's second line 12.
    static let menuFont: CGFloat = 13
    static let menuDetailFont: CGFloat = 12
    static let menuTitleFont: CGFloat = 12
    /// The title: `px-2.5 pb-1 pt-1.5`, its line 18 high.
    static let menuTitleLeading: CGFloat = 1.5
    static let titleTop: CGFloat = 6
    static let titleHeight: CGFloat = 6 + 18 + 4
    /// A row of an item's menu: `gap-2.5 px-2.5 py-[7px] rounded-lg`, its words on a line of 19, the second line 17.
    static let rowPaddingX: CGFloat = 10
    static let rowPaddingY: CGFloat = 7
    static let rowGap: CGFloat = 10
    static let rowRadius: CGFloat = 8
    static let rowTextLeading: CGFloat = 19
    static let rowDetailLeading: CGFloat = 17
    /// A row of the right-click menu (`h-[30px]`), and the last row of an item's menu (`h-8`).
    static let compactRowHeight: CGFloat = 30
    static let footerHeight: CGFloat = 32
    /// The line between two parts: `mx-2.5 my-1 h-px`.
    static let separatorMargin: CGFloat = 4
    static let separatorHeight: CGFloat = 9
    /// White at 0.06 under the pointer (`hover:bg-white/[0.06]`).
    static let menuWash = RGB(red: 0xff, green: 0xff, blue: 0xff)
    static let menuHoverAlpha = 0.06
    /// The slot of a dot (`w-2`, a dot of 6), and of a check or an icon (`w-3.5`, 14).
    static let dotSlot: CGFloat = 8
    static let dot: CGFloat = 6
    static let checkSlot: CGFloat = 14

    /// The web's `toneColor`: a state's dot in a menu.
    static func toneColor(_ tone: StatusBarItem.Tone) -> NSColor {
        switch tone {
        case .plain: Theme.style.soft.color()
        case .ok: RGB(red: 0x7b, green: 0xc5, blue: 0x8f).color()
        case .warn: RGB(red: 0xf2, green: 0xa6, blue: 0x5a).color()
        case .error: RGB(red: 0xe5, green: 0x85, blue: 0x7b).color()
        case .busy: RGB(red: 0x8f, green: 0xb8, blue: 0xe8).color()
        case .accent: Theme.style.accent.color()
        }
    }

    static func menuText(_ text: String, size: CGFloat, color: NSColor) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: text, attributes: [.font: Theme.style.font(size), .foregroundColor: color, .paragraphStyle: paragraph])
    }

    /// An SF Symbol of a menu (the check, the icons of the right-click
    /// menu), in one color, centred in `box`.
    static func drawSymbol(_ name: String, in box: CGRect, color: NSColor) {
        let configuration = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: symbolWeight).applying(.preferringMonochrome())
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration),
            let context = NSGraphicsContext.current?.cgContext
        else { return }
        let size = image.size
        let rect = CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height)
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        color.setFill()
        rect.fill(using: .sourceAtop)
        context.endTransparencyLayer()
    }
}
