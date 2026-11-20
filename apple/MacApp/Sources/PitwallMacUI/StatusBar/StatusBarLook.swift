import AppKit
import PitwallKit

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
