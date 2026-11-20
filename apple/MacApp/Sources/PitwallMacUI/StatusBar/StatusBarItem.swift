import AppKit

// Card A932. One item of the status bar, as the web's `StatusItem`
// (testing-ui/app/variants/statusbar/items.tsx): the value a source gives,
// which the bar draws in its look. Card A933: every item of the web's
// catalog (`StatusBarCatalog`), and the menu a click opens above an item.

/// One item of the status bar: its words, its tooltip, its tone and what a
/// click does: a menu above the item, or an action.
struct StatusBarItem {
    /// Every item of the web's catalog, in its order: the left side from
    /// the left edge, then the right side up to the right edge.
    enum ID: String, CaseIterable, Sendable {
        case host, branch, changes, checks, stage, servers, terminals
        case needsYou, working, retry, cursor, indent, encoding, language, model, context, usage, fable, reset, cost, update, notifications
    }

    /// The tone of the value, as the web's `Tone`. "Classic" puts a warning
    /// and an error on their own darker plate, in bolder words; a menu's row
    /// shows it as a dot.
    enum Tone: Sendable {
        case plain, ok, warn, error, busy, accent
    }

    enum Side: Sendable {
        case left, right
    }

    let id: ID
    /// The value, short enough to stand alone: "3 of 4", "21%", "Home Mac".
    /// Empty: the item has nothing to say now and is not drawn.
    var text: String
    /// The full sentence, for the tooltip and for VoiceOver.
    var tooltip: String
    var tone: Tone
    /// What a click does, given the item's view. `nil` with no menu either:
    /// the item only shows its value, with no hover.
    var click: (@MainActor (NSView) -> Void)?
    /// Card A933. The rows a click opens above the item, in place of `click`.
    var menu: StatusBarMenu?

    init(
        _ id: ID, text: String, tooltip: String, tone: Tone = .plain, click: (@MainActor (NSView) -> Void)? = nil, menu: StatusBarMenu? = nil
    ) {
        self.id = id
        self.text = text
        self.tooltip = tooltip
        self.tone = tone
        self.click = click
        self.menu = menu
    }

    /// A warning or an error: on its plate, in bolder words.
    var isLoud: Bool { tone == .warn || tone == .error }

    /// A click does something: it opens the menu or runs the action.
    var isClickable: Bool { click != nil || menu != nil }
}

/// Card A933. The menu of an item, as the web's `ItemMenu`: a title, rows
/// (each with the dot of its tone, its words, a quiet second line and a
/// check), and a last row under a line.
struct StatusBarMenu {
    struct Row {
        let id: String
        var text: String
        var detail: String?
        var tone: StatusBarItem.Tone?
        var selected = false
        /// `nil`: the row only tells, and is off.
        var run: (@MainActor () -> Void)?
    }

    struct Footer {
        var text: String
        var run: @MainActor () -> Void
    }

    var title: String
    var rows: [Row]
    var footer: Footer?
}

extension StatusBarItem.ID {
    /// The web's `side` in `catalog.ts`.
    var side: StatusBarItem.Side { StatusBarCatalog.entry(self).side }

    /// The SF Symbol closest to the web's Lucide icon (`items.tsx`).
    var symbol: String {
        switch self {
        // MonitorSmartphone: a computer and a phone.
        case .host: "macbook.and.iphone"
        // GitBranch.
        case .branch: "arrow.triangle.branch"
        // FileDiff.
        case .changes: "plus.forwardslash.minus"
        // ListChecks.
        case .checks: "checklist"
        // Milestone.
        case .stage: "signpost.right"
        // Server.
        case .servers: "server.rack"
        // SquareTerminal.
        case .terminals: "terminal"
        // CircleAlert.
        case .needsYou: "exclamationmark.circle"
        // Loader.
        case .working: "progress.indicator"
        // RefreshCw.
        case .retry: "arrow.clockwise"
        // TextCursor.
        case .cursor: "character.cursor.ibeam"
        // Indent.
        case .indent: "increase.indent"
        // CornerDownLeft.
        case .encoding: "arrow.turn.down.left"
        // Braces.
        case .language: "curlybraces"
        // Sparkles.
        case .model: "sparkles"
        // BrainCircuit.
        case .context: "brain"
        // Gauge: an open dial and its needle.
        case .usage: "gauge.open.with.lines.needle.33percent"
        // Feather.
        case .fable: "leaf"
        // Clock.
        case .reset: "clock"
        // Coins.
        case .cost: "dollarsign.circle"
        // ArrowDownToLine.
        case .update: "arrow.down.to.line"
        // Bell.
        case .notifications: "bell"
        }
    }
}
