import AppKit
import BastionKit

// Card A905. The lengths, alphas and colors of the dock that `StyleTokens`
// does not have, in one place, each with the web's value
// (testing-ui/app/variants/v11-graphite-dock.tsx). They come from the spike's
// list (tasks/A902-report.md), so a later card can move them into the tokens.

enum DockMetrics {
    /// The title bar above the dock (the web's header, `h-11`).
    static let titleBar: CGFloat = 44
    /// The one line between flush groups, and of the outline of a group.
    static let line: CGFloat = 1

    // The header: the window's buttons, then the title and the branch.

    /// The three window buttons: where the first starts (`pl-5`), their
    /// size (`size-3`) and the step from one to the next (12 and `gap-2`).
    static let lightsLead: CGFloat = 20
    static let lightsSize: CGFloat = 12
    static let lightsSpacing: CGFloat = 20
    /// The colors of the web's `Lights`, drawn when the window is a picture
    /// and has no buttons of its own: close, minimize, zoom.
    static let lights = [RGB(red: 0xff, green: 0x5f, blue: 0x57), RGB(red: 0xfe, green: 0xbc, blue: 0x2e), RGB(red: 0x28, green: 0xc8, blue: 0x40)]
    /// The title starts after the buttons, `gap-3` and `ml-3`.
    static let titleLead: CGFloat = 96
    static let windowTitle: CGFloat = 14
    /// `tracking-[-0.01em]` of the title.
    static let titleTracking: CGFloat = -0.01
    static let titleSpacing: CGFloat = 12
    static let branchFont: CGFloat = 12.5
    static let branchGlyph: CGFloat = 13
    static let branchSpacing: CGFloat = 6
    /// Card A908. The space after the state of the workspace at the right
    /// of the title bar (`pr-3`).
    static let titleTrail: CGFloat = 12
    /// Card A911. The dot of the host chip in the title bar (design 15's
    /// `tabDot`), and the space between the chip and the review's state.
    /// Card A916: both are buttons of the web's header, `gap-1.5` apart.
    static let hostDot: CGFloat = 6
    static let hostGap: CGFloat = 6
    /// Card A916. A button of the web's header (`h-7 rounded-lg`, 1667): the
    /// review's state stands in a row this high; the host chip is a quiet
    /// one (`px-2`, `tint` under the pointer).
    static let headerButton: CGFloat = 28
    static let headerButtonRadius: CGFloat = 8
    static let hostPaddingX: CGFloat = 8

    // Tabs.

    static let tabFont: CGFloat = 13
    static let asideFont: CGFloat = 12
    static let monoTabFont: CGFloat = 12.5
    /// Inside a tab: the space on each side (`px-2.5`), and between its parts (`gap-2`).
    static let tabPadding: CGFloat = 10
    static let tabSpacing: CGFloat = 8
    /// A tab keeps at least this height in a short bar: its margin gives way first.
    static let tabMinimum: CGFloat = 24
    /// The count after a title sits this much closer to it (`-ml-0.5`).
    static let asideTuck: CGFloat = 2
    /// Card A908. The glyph of a file's tab (`FileGlyph`, `size={14}`), and
    /// its stroke (`strokeWidth={1.5}`). It sits `tabSpacing` before the title.
    static let fileGlyph: CGFloat = 14
    static let fileGlyphStroke: CGFloat = 1.5
    /// The close button of a tab (`size-5`), its glyph, and how far it
    /// reaches into the tab's padding (`-mr-1.5`).
    static let closeButton: CGFloat = 20
    static let closeGlyph: CGFloat = 13
    static let closeOverlap: CGFloat = 6
    /// The accent on top of a tab in front (`inset 0 2px`).
    static let accentEdge: CGFloat = 2
    /// The "+" after the tabs (`size-7`), its glyph, and the space before it (`pl-1`).
    static let plusButton: CGFloat = 28
    static let plusGlyph: CGFloat = 15
    static let plusLead: CGFloat = 4
    /// Line icons are Lucide's: a 24-point grid and this stroke on it.
    static let iconStroke: CGFloat = 1.6
    /// How far cut text dissolves at its end.
    static let fade: CGFloat = 28
    /// Card A919. The field that renames a chat over its tab: at least as
    /// wide as design 15's, for a longer title than the tab has. A text
    /// field draws its text this far in, so it starts 2 before the title.
    static let renameMinWidth: CGFloat = 180
    static let renameTextInset: CGFloat = 2

    // Card A979. The strip of tabs, which scrolls sideways when its tabs do not fit before the "+".

    /// A line of a mouse's wheel moves the strip this far: a quarter of a short tab (AppKit's line is 10, for text).
    static let wheelLine: CGFloat = 24
    /// How long the strip glides to bring the tab in front into view, with the dock's ease (`DockEase`).
    static let revealDuration: TimeInterval = 0.28
    /// A trackpad that pulls the strip past an end stretches it: the strip moves `(1 - 1 / (pull * rubber / width + 1)) * width`,
    /// less and less as the pull goes on, as a scroll view's elastic edge does.
    static let rubber: CGFloat = 0.55
    /// How fast the strip springs back to an end it went past: a spring with no bounce at this rate, per second.
    static let springRate: Double = 13
    /// The farthest the strip bounces past an end that its momentum reaches, however hard the flick.
    static let bounce: CGFloat = 32
    /// A dragged tab held this near either end of the strip scrolls it, faster deeper in, up to this speed (points a second)
    /// at the end itself and over the "+".
    static let dragScrollZone: CGFloat = 32
    static let dragScrollSpeed: CGFloat = 520

    // Dragging.

    /// The drop target: `text` at these alphas, and its corner when groups
    /// are apart (flush groups have square ones).
    static let dropFillAlpha = 0.07
    static let dropBorderAlpha = 0.22
    static let dropRadius: CGFloat = 12
    /// The tab that follows the pointer, and the one it left, until it lands.
    static let ghostAlpha = 0.92
    static let draggedTabAlpha = 0.5
    /// How far the pointer goes before a press on a tab becomes a drag.
    static let dragThreshold: CGFloat = 4
    /// The edge zones of a group: this share of it on each side (Dockview's 20 percent).
    static let edgeZone: CGFloat = 0.2
    /// The band along each edge of the whole dock where a drop makes a group
    /// as long as that edge.
    static let dockEdgeBand: CGFloat = 24
    /// A sash is at least this wide to grab, also on a 1-point line.
    static let sashGrab: CGFloat = 6

    // The placeholder of a panel, until the real panels move in (step 4).

    static let contentInset: CGFloat = 20
    static let contentTitle: CGFloat = 15
    static let contentTitleGap: CGFloat = 8
    static let contentText: CGFloat = 13
    static let contentLeading: CGFloat = 22
}

extension StyleTokens {
    /// Groups meet with one line between them, with square corners.
    var flush: Bool { split == .line }

    /// The space between groups: the gap, or the line between flush groups.
    var groupGap: CGFloat { flush ? DockMetrics.line : gap }

    /// The space above and below a tab in its bar: the shape's, unless the
    /// bar is too low to keep `tabMinimum` (the web's `min(…, (bar - 25px) / 2)`).
    var tabBlock: CGFloat {
        if Quiet.on { return Quiet.tabBlock }
        return max(0, min(spec.tabMarginBlock, (tabBar - DockMetrics.line - DockMetrics.tabMinimum) / 2))
    }
}
