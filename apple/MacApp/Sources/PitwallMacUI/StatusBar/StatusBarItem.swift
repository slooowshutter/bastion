import AppKit

// Card A932. One item of the status bar, as the web's `StatusItem`
// (testing-ui/app/variants/statusbar/items.tsx): the value a source gives,
// which the bar draws in its look. The ids are those of the preset "Calm"
// (`catalog.ts`), in the order the bar draws them.

/// One item of the status bar: its words, its tooltip, its tone and what a
/// click does.
struct StatusBarItem {
    /// The items of "Calm", in the web catalog's order: the left side from
    /// the left edge, then the right side up to the right edge.
    enum ID: String, CaseIterable, Sendable {
        case host, branch, checks, servers, needsYou, cursor, model, usage, update, notifications
    }

    /// The tone of the value, as the web's `Tone`. "Classic" puts a warning
    /// and an error on their own darker plate, in bolder words.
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
    /// What a click does, given the item's view (a menu opens above it).
    /// `nil`: the item only shows its value, with no hover.
    var click: (@MainActor (NSView) -> Void)?

    init(_ id: ID, text: String, tooltip: String, tone: Tone = .plain, click: (@MainActor (NSView) -> Void)? = nil) {
        self.id = id
        self.text = text
        self.tooltip = tooltip
        self.tone = tone
        self.click = click
    }

    /// A warning or an error: on its plate, in bolder words.
    var isLoud: Bool { tone == .warn || tone == .error }
}

extension StatusBarItem.ID {
    /// The web's `side` in `catalog.ts`.
    var side: StatusBarItem.Side {
        switch self {
        case .host, .branch, .checks, .servers: .left
        case .needsYou, .cursor, .model, .usage, .update, .notifications: .right
        }
    }

    /// The SF Symbol closest to the web's Lucide icon (`items.tsx`).
    var symbol: String {
        switch self {
        // MonitorSmartphone: a computer and a phone.
        case .host: "macbook.and.iphone"
        // GitBranch.
        case .branch: "arrow.triangle.branch"
        // ListChecks.
        case .checks: "checklist"
        // Server.
        case .servers: "server.rack"
        // CircleAlert.
        case .needsYou: "exclamationmark.circle"
        // TextCursor.
        case .cursor: "character.cursor.ibeam"
        // Sparkles.
        case .model: "sparkles"
        // Gauge: an open dial and its needle.
        case .usage: "gauge.open.with.lines.needle.33percent"
        // ArrowDownToLine.
        case .update: "arrow.down.to.line"
        // Bell.
        case .notifications: "bell"
        }
    }
}
