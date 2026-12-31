import AppKit
import BastionKit
import SwiftUI

// Card A955. The colors and lengths of the Dashboard tab: the web's affectUI
// blocks as the app's theme dresses them (testing-ui/app/dashboard/aui-theme.css
// and aui-theme.generated.css, the Clean style of each block), as mixes of the
// tokens of the theme in front. A neutral is never a hex of its own; the three
// status colors are the dock's (CONVENTIONS.md: needs you, passed, failed).

/// The theme's colors as the Dashboard uses them.
struct DashboardLook: Equatable {
    let tokens: StyleTokens

    init(_ tokens: StyleTokens) {
        self.tokens = tokens
    }

    /// `color-mix(in srgb, a share%, b)`: `share` of `a` over `b`, two tokens mixed as the theme mixes its own
    /// (`RGB.mix`, the web's `color-mix`).
    static func mix(_ a: RGB, _ share: Double, _ b: RGB) -> Color {
        Color(RGB.mix(a, b, share))
    }

    // The text, from the strongest to the faintest: the text at a share of its alpha.
    var strong: Color { Color(tokens.text) }
    var ink: Color { Color(tokens.text, alpha: 0.97) }
    var body: Color { Color(tokens.text, alpha: 0.73) }
    var muted: Color { Color(tokens.text, alpha: 0.5) }
    var faint: Color { Color(tokens.text, alpha: 0.32) }
    /// The page list's other pages, and secondary words of the shell: the theme's soft.
    var soft: Color { Color(tokens.soft) }

    // Surfaces.
    /// A card of a block: the raised color at 80 percent over the sheet.
    var card: Color { Self.mix(tokens.raised, 0.8, tokens.sheet) }
    /// The well of "Needs you": raised at 37 percent over the sheet.
    var well: Color { Self.mix(tokens.raised, 0.37, tokens.sheet) }
    /// A small control on the sheet (the empty state's button): raised at 57 percent.
    var control: Color { Self.mix(tokens.raised, 0.57, tokens.sheet) }
    /// A tray or a wash: the text at 6 percent.
    var wash: Color { Color(tokens.text, alpha: 0.06) }
    var line: Color { Color(tokens.text, alpha: 0.09) }
    /// The hairline that outlines a card, and a stronger one for the card in front.
    var hairline: Color { Color(tokens.text, alpha: 0.11) }
    var hairlineStrong: Color { Color(tokens.text, alpha: 0.17) }
    /// A hover wash, as the theme's tint.
    var tint: Color { Color(tokens.text, alpha: tokens.tintAlpha) }
    /// The shade under a card: black at 62 percent over the window, at this alpha.
    func shade(_ alpha: Double) -> Color { Self.mix(RGB(red: 0, green: 0, blue: 0), 0.62, tokens.window).opacity(alpha) }

    // The one accent, and the status colors.
    var accent: Color { Color(tokens.accent) }
    var accentWash: Color { Color(tokens.accent, alpha: 0.16) }
    var mark: Color { Color(tokens.accent, alpha: 0.85) }
    /// #7BC58F, #F2A65A and #E5857B.
    static let green = RGB(red: 123, green: 197, blue: 143)
    static let amber = RGB(red: 242, green: 166, blue: 90)
    static let red = RGB(red: 229, green: 133, blue: 123)
    var green: Color { Color(Self.green) }
    var amber: Color { Color(Self.amber) }
    var red: Color { Color(Self.red) }
    /// A mark on a status color's fill (the failed icon's line): the window's color, as the status bar draws its
    /// words on its colored bar (`StatusBarLook.ink`, the web's `--at-on-status`).
    var onStatus: Color { Color(tokens.window) }

    /// The ring of the card in front. The quiet design keeps its blue for what runs.
    var ring: Color { Quiet.on ? faint : accent }

    /// The quiet design's dot of a state. Nil: the state has none.
    @MainActor func dot(_ status: DashboardAgent.Status) -> Color? {
        switch status {
        case .running: Color(nsColor: Quiet.run)
        case .needsYou: Color(nsColor: Quiet.ask)
        case .failed: Color(nsColor: Quiet.fail)
        case .done: Color(nsColor: Quiet.done)
        case .idle: nil
        }
    }

    /// The words and the washes of a state's badge.
    func tone(_ status: DashboardAgent.Status) -> (text: Color, wash: Color) {
        switch status {
        case .running: (accent, accentWash)
        case .needsYou: (amber, Color(Self.amber, alpha: 0.16))
        case .failed: (red, Color(Self.red, alpha: 0.15))
        case .done: (green, Color(Self.green, alpha: 0.14))
        case .idle: (body, wash)
        }
    }

    // Shapes: a card takes the theme's panel corner (a square theme keeps a small one); a control a button's.
    var cardRadius: CGFloat { max(DashboardMetrics.minCardRadius, CGFloat(tokens.panelRadius)) }
    var innerRadius: CGFloat { min(cardRadius, DashboardMetrics.innerRadius) }

    // Faces.
    func ui(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> Font { tokens.ui(size, weight) }
    func mono(_ size: CGFloat) -> Font { tokens.mono(size) }
}

/// The Dashboard's lengths, each the web's (kit.tsx, shell.tsx, the Clean blocks).
enum DashboardMetrics {
    // The column every page shares (kit.tsx `column`): centered, 1,180 at most, 20 at each side.
    static let column: CGFloat = 1180
    static let columnInset: CGFloat = 20
    static let pageTop: CGFloat = 2
    static let pageBottom: CGFloat = 48

    // The shell's header (shell.tsx): a row of 48, the page list's words 32 high.
    static let header: CGFloat = 48
    static let pageItemHeight: CGFloat = 32
    static let pageItemPadding: CGFloat = 10
    static let pageItemFont: CGFloat = 13
    static let pageMarkHeight: CGFloat = 1.5
    static let pageMarkBottom: CGFloat = 4
    static let pageCount: CGFloat = 18
    static let pageCountFont: CGFloat = 11.5
    /// The pill "At work" shows from this width of the tab.
    static let atWorkFrom: CGFloat = 820
    static let atWorkHeight: CGFloat = 32

    // Mission Control (mission-control-clean.tsx).
    static let gap: CGFloat = 16
    static let titleFont: CGFloat = 16
    static let blockTitleFont: CGFloat = 15
    static let bodyFont: CGFloat = 13
    static let nameFont: CGFloat = 14
    static let smallFont: CGFloat = 12.5
    static let badgeFont: CGFloat = 12
    static let filterHeight: CGFloat = 28
    static let filterRadius: CGFloat = 10
    static let filterItemRadius: CGFloat = 8
    static let sincePlot: CGFloat = 94
    static let blockHead: CGFloat = 49
    static let inboxWidth: CGFloat = 420
    /// Below this width of the page, "Needs you" goes under the agents.
    static let rowFrom: CGFloat = 860
    /// Below this width of the agents' block, sub-agents go under their lead.
    static let treeFrom: CGFloat = 640
    static let treeGap: CGFloat = 48
    static let tile: CGFloat = 26
    static let tileRadius: CGFloat = 7
    static let badgeHeight: CGFloat = 20
    static let footHeight: CGFloat = 36
    static let minCardRadius: CGFloat = 8
    static let innerRadius: CGFloat = 10

    // The lanes (agent-lanes-clean.tsx): names 248 wide, a row of 50, the last three hours.
    static let lanesFrom: CGFloat = 1040
    static let laneNames: CGFloat = 248
    static let laneRow: CGFloat = 50
    static let laneMark: CGFloat = 26
    static let laneSpan: TimeInterval = 3 * 3600
    static let spendWidth: CGFloat = 360

    // The empty state (empty-state-clean.tsx).
    static let emptyIcon: CGFloat = 42
    static let emptyIconRadius: CGFloat = 11
    static let emptyGlyph: CGFloat = 18
    static let emptyText: CGFloat = 430
    static let smallButtonHeight: CGFloat = 24
}

extension View {
    /// A card of a block: its fill, the theme's corner, a hairline ring and a soft shadow (the web's `--ui-mscc-shadow`).
    func dashboardCard(_ look: DashboardLook, fill: Color? = nil, radius: CGFloat? = nil, lifted: Bool = false) -> some View {
        let corner = radius ?? look.cardRadius
        // The quiet design: a hairline around the content, on the page's ground, and a wash only under the pointer.
        let quiet = Quiet.on
        let ground = quiet ? Color(look.tokens.text, alpha: lifted ? QuietWash.hover : 0) : fill ?? look.card
        return background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(ground))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(lifted && !quiet ? look.hairlineStrong : look.hairline, lineWidth: 0.5))
            .shadow(color: quiet ? .clear : look.shade(lifted ? 0.5 : 0.4), radius: lifted ? 2 : 1, y: lifted ? 2 : 1)
    }
}
