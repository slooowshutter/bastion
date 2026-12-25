import BastionKit
import SwiftUI

// Part 22, card A2201 (CONTRACTS-22.md section 4). The numbers of the Notion parts, each the web's
// (`testing-ui/app/notion-layout/notion.tsx`, the tables of `design/notion-layout.md`), and the
// tones, whose colors are Notion's own and the only ones that do not come from the theme.

/// The lengths, type sizes and times of the Notion parts.
enum NotionMetrics {
    // The page (design/notion-layout.md, "Space"): a centered column, up to 1,120 wide, with 4% of
    // the tab at each side, never under 20 nor over 56.
    static let pageColumn: CGFloat = 1120
    static let pageInsetShare: CGFloat = 0.04
    static let pageInsetMin: CGFloat = 20
    static let pageInsetMax: CGFloat = 56
    /// Above the first line; Home's Overview takes `pageTopTight`.
    static let pageTop: CGFloat = 28
    static let pageTopTight: CGFloat = 16
    static let pageBottom: CGFloat = 96
    /// Between the parts of a page (`mt-9`), and from a heading to its content (`mt-3`).
    static let partGap: CGFloat = 36
    static let headingGap: CGFloat = 12

    // Type. The quiet design (`Quiet.on`) takes its own smaller sizes: 13 for a row, a heading as quiet as a label.
    /// The line at the top of a page.
    static var lineFont: CGFloat { Quiet.on ? 15 : 18 }
    static var headingFont: CGFloat { Quiet.on ? Quiet.text : 18 }
    static var headingCountFont: CGFloat { Quiet.on ? Quiet.text : 15 }
    static var headingLeading: CGFloat { Quiet.on ? 20 : 27 }
    /// `tracking-[-0.01em]` of a heading.
    static let headingTracking: CGFloat = -0.01
    static let headingCountGap: CGFloat = 8
    /// Body and callouts: 14.5, lines 1.55 apart.
    static var bodyFont: CGFloat { Quiet.on ? Quiet.text : 14.5 }
    static let bodyLeading: CGFloat = 1.55
    /// Rows, facts, buttons.
    static var rowFont: CGFloat { Quiet.on ? Quiet.text : 14 }
    /// Tags, statuses, small buttons, the segmented choices.
    static var smallFont: CGFloat { Quiet.on ? 12 : 13 }
    /// Code, addresses, files.
    static var codeFont: CGFloat { Quiet.on ? 12 : 12.5 }

    // A tag: a select option, 21 high, 4 round, 6 at each side.
    static let tagHeight: CGFloat = 21
    static let tagRadius: CGFloat = 4
    static let tagInset: CGFloat = 6

    // A status: a round pill, a dot of 7 (a spinner of 9 while it works), 8 before it, 10 after the words.
    static let statusHeight: CGFloat = 21
    static let statusLead: CGFloat = 8
    static let statusTrail: CGFloat = 10
    static let statusGap: CGFloat = 6
    static let statusDot: CGFloat = 7
    static let statusSpinner: CGFloat = 9

    // A button: 32 high and 12 at each side, or small, 28 and 10; its icon 15, 6 from the words. The
    // corner is the theme's button corner, as the web's `--theme-button-radius` puts on every button.
    static var buttonHeight: CGFloat { Quiet.on ? Quiet.button : 32 }
    static let buttonInset: CGFloat = 12
    static var smallButtonHeight: CGFloat { Quiet.on ? 24 : 28 }
    static let smallButtonInset: CGFloat = 10
    static let buttonIcon: CGFloat = 15
    static let buttonGap: CGFloat = 6
    /// A button that cannot be clicked (`disabled:opacity-45`).
    static let disabledAlpha: Double = 0.45
    /// The primary button under the pointer (`hover:brightness-110`).
    static let hoverBrightness: Double = 1.1
    /// Above this relative luminance the accent is light, and the words on it take the window's color.
    static let lightAccent: Double = 0.32

    // The box at the foot of the chat in notion-layout/chat.tsx.
    static let composerRadius: CGFloat = 12
    static let composerFocusAlpha: Double = 0.24

    // A callout: 8 round, 14 inside (16 at the right), its icon in a square of 24, 12 from the words;
    // the actions 12 under them, 8 apart.
    static let calloutRadius: CGFloat = 8
    static let calloutInset: CGFloat = 14
    static let calloutTrail: CGFloat = 16
    static let calloutIcon: CGFloat = 24
    static let calloutGap: CGFloat = 12
    static let calloutActionsTop: CGFloat = 12
    static let calloutActionsGap: CGFloat = 8

    // The fold triangle: 9 wide (8 in a row) in a square of 20.
    static let caretBox: CGFloat = 20
    static let caret: CGFloat = 9
    static let caretRowSize: CGFloat = 8

    // The segmented choices: a well of 28, 2 inside, 7 round; each choice 24 high, 10 at each side.
    static let segmentedHeight: CGFloat = 28
    static let segmentedInset: CGFloat = 2
    static let segmentedRadius: CGFloat = 7
    static let segmentHeight: CGFloat = 24
    static let segmentInset: CGFloat = 10

    // Facts: the label 112 wide, 16 from the value, rows 8 apart, lines 21 high.
    static let factsLabel: CGFloat = 112
    static let factsGap: CGFloat = 16
    static let factsRowGap: CGFloat = 8
    static let factsLeading: CGFloat = 21

    // The spinner: 12, a line of 1.5, its ring the quiet text at 30%, a turn in 1.1 s.
    static let spinner: CGFloat = 12
    static let spinnerLine: CGFloat = 1.5
    static let spinnerRingAlpha: Double = 0.3
    static let spinnerTurn: Double = 1.1
    /// The arc of the spinner: the top border of a round box, a quarter of the ring.
    static let spinnerArc: CGFloat = 0.25

    // Motion: the fold opens in 0.18 s on the web's curve, the triangle turns in 0.15 s (CSS `ease`),
    // a hover wash comes in 0.1 s (Tailwind's `transition-colors`).
    static let foldTime: Double = 0.18
    static let foldCurve: (Double, Double, Double, Double) = (0.2, 0, 0, 1)
    static let caretTime: Double = 0.15
    static let caretCurve: (Double, Double, Double, Double) = (0.25, 0.1, 0.25, 1)
    static let hoverTime: Double = 0.1
    static let hoverCurve: (Double, Double, Double, Double) = (0.4, 0, 0.2, 1)

    /// White: the words on a tag or a status (at 88%), and on a deep accent.
    static let white = RGB(red: 0xff, green: 0xff, blue: 0xff)
    static let tagTextAlpha: Double = 0.88
}

/// A color of Notion's own, with its alpha: a tone's fill, dot or wash.
struct NotionPaint: Hashable, Sendable {
    let rgb: RGB
    let alpha: Double

    init(_ rgb: RGB, _ alpha: Double = 1) {
        self.rgb = rgb
        self.alpha = alpha
    }

    var color: Color { Color(rgb, alpha: alpha) }
}

/// Notion's dark colors of a select option, with a fixed meaning on every page: green answers or is
/// done, blue works, orange waits for you, red failed or is Production, yellow is paused, purple is a
/// task to do. The words of a tag or a status say the state; the tone carries it.
enum NotionTone: String, CaseIterable, Sendable {
    /// No state: a plain option.
    case `default`
    case gray
    /// Works: Building, Connecting, agents at work.
    case blue
    /// Answers, or is done: Connected, Merged, done.
    case green
    /// Waits for you: Waits on you, Needs a password, Decide.
    case orange
    /// Paused.
    case yellow
    /// Failed, or Production: Stuck, Could not connect.
    case red
    /// A task to do: Do, In review.
    case purple

    /// The fill of a tag or a status.
    var fill: NotionPaint {
        switch self {
        case .default: NotionPaint(NotionMetrics.white, 0.094)
        case .gray: NotionPaint(RGB(red: 0x4a, green: 0x4a, blue: 0x4a))
        case .blue: NotionPaint(RGB(red: 0x28, green: 0x45, blue: 0x6c))
        case .green: NotionPaint(RGB(red: 0x2b, green: 0x59, blue: 0x3f))
        case .orange: NotionPaint(RGB(red: 0x85, green: 0x4c, blue: 0x1d))
        case .yellow: NotionPaint(RGB(red: 0x89, green: 0x63, blue: 0x2a))
        case .red: NotionPaint(RGB(red: 0x6e, green: 0x36, blue: 0x30))
        case .purple: NotionPaint(RGB(red: 0x49, green: 0x2f, blue: 0x64))
        }
    }

    /// The dot of a status, and the icon of a callout.
    var dot: NotionPaint {
        switch self {
        case .default, .gray: NotionPaint(RGB(red: 0x9b, green: 0x9b, blue: 0x9b))
        case .blue: NotionPaint(RGB(red: 0x5b, green: 0x9b, blue: 0xe6))
        case .green: NotionPaint(RGB(red: 0x64, green: 0xb8, blue: 0x86))
        case .orange: NotionPaint(RGB(red: 0xe9, green: 0x9a, blue: 0x5c))
        case .yellow: NotionPaint(RGB(red: 0xe2, green: 0xb4, blue: 0x55))
        case .red: NotionPaint(RGB(red: 0xee, green: 0x6f, blue: 0x66))
        case .purple: NotionPaint(RGB(red: 0xae, green: 0x85, blue: 0xe0))
        }
    }

    /// The wash of a callout: the dot, faint.
    var wash: NotionPaint {
        switch self {
        case .default: NotionPaint(NotionMetrics.white, 0.035)
        case .gray: NotionPaint(dot.rgb, 0.1)
        case .blue: NotionPaint(dot.rgb, 0.11)
        case .green: NotionPaint(dot.rgb, 0.1)
        case .orange: NotionPaint(dot.rgb, 0.11)
        case .yellow: NotionPaint(dot.rgb, 0.1)
        case .red: NotionPaint(dot.rgb, 0.1)
        case .purple: NotionPaint(dot.rgb, 0.11)
        }
    }

    /// The words on a tag or a status of any tone: white at 88%.
    static let text = NotionPaint(NotionMetrics.white, NotionMetrics.tagTextAlpha)

    /// The quiet design's dot: its four states where the tone is one of them, else Notion's dot.
    @MainActor var quietDot: Color {
        switch self {
        case .blue: Color(nsColor: Quiet.run)
        case .green: Color(nsColor: Quiet.done)
        case .orange: Color(nsColor: Quiet.ask)
        case .red: Color(nsColor: Quiet.fail)
        default: dot.color
        }
    }
}
