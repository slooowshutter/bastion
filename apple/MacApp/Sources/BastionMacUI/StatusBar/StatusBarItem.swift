import AppKit

// Card A932. One item of the status bar, as the web's `StatusItem`
// (testing-ui/app/variants/statusbar/items.tsx): the value a source gives,
// which the bar draws in its look. Card A933: every item of the web's
// catalog (`StatusBarCatalog`), and the menu a click opens above an item.
// Part 22, card A2203 (CONTRACTS-22.md section 2.3): what the looks other
// than Classic read too, the web's `detail`, `meter`, `diff`, `short` and
// `figure`.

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
    /// Card A2203. What the value is about, for looks with room for it:
    /// "2 to push", "5-hour window". `nil`: nothing more to say.
    var detail: String?
    /// The full sentence, for the tooltip and for VoiceOver.
    var tooltip: String
    var tone: Tone
    /// What a click does, given the item's view. `nil` with no menu either:
    /// the item only shows its value, with no hover.
    var click: (@MainActor (NSView) -> Void)?
    /// Card A933. The rows a click opens above the item, in place of `click`.
    var menu: StatusBarMenu?

    init(
        _ id: ID, text: String, detail: String? = nil, tooltip: String, tone: Tone = .plain, click: (@MainActor (NSView) -> Void)? = nil,
        menu: StatusBarMenu? = nil
    ) {
        self.id = id
        self.text = text
        self.detail = detail
        self.tooltip = tooltip
        self.tone = tone
        self.click = click
        self.menu = menu
    }

    /// A warning or an error: on its plate, in bolder words.
    var isLoud: Bool { tone == .warn || tone == .error }

    /// A click does something: it opens the menu or runs the action.
    var isClickable: Bool { click != nil || menu != nil }

    /// Card A2203. The tone says something (a state); `plain` is only
    /// information. The web's `speaks`.
    var speaks: Bool { tone != .plain }

    /// Card A2203. One word for the item, for looks that name each value:
    /// "Checks", "5 hours".
    var short: String { StatusBarCatalog.entry(id).short }

    /// Card A2203. The kind of the item, for looks that group them.
    var group: StatusBarGroup { StatusBarCatalog.entry(id).group }

    /// Card A2203. A share from 0 to 100, for looks that draw it as a bar
    /// or a ring: the checks that passed, the context, the 5-hour window,
    /// Fable. It is read from the words, which say the same share, so the
    /// two never differ whatever the source.
    var meter: Int? {
        switch id {
        case .checks:
            let parts = text.components(separatedBy: " of ")
            guard parts.count == 2, let passed = Double(parts[0]), let counted = Double(parts[1]) else { return nil }
            return counted > 0 ? Int((passed / counted * 100).rounded()) : 100
        case .context, .usage, .fable:
            guard text.hasSuffix("%") else { return nil }
            return Int(text.dropLast())
        default:
            return nil
        }
    }

    /// Card A2203. The lines added and removed of "+26 −2", for looks that
    /// color them.
    var diff: (added: Int, removed: Int)? {
        guard id == .changes else { return nil }
        let parts = text.split(separator: " ")
        guard parts.count == 2, let added = Int(parts[0].dropFirst()), let removed = Int(parts[1].dropFirst()) else { return nil }
        return (added, removed)
    }

    /// Card A2203. The number the item carries, for looks with no room for
    /// words (the web's `figure`): a count, a share, a time. `nil` when it
    /// has none.
    var figure: String? {
        if diff != nil { return nil }
        switch id {
        case .checks: return text.replacingOccurrences(of: " of ", with: "/")
        case .reset, .cost, .notifications: return text
        case .cursor: return text.replacingOccurrences(of: "Ln ", with: "").replacingOccurrences(of: ", Col ", with: ":")
        case .update: return detail
        default: break
        }
        if meter != nil { return text }
        let count = text.prefix { $0.isASCII && $0.isNumber }
        return count.isEmpty ? nil : String(count)
    }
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
