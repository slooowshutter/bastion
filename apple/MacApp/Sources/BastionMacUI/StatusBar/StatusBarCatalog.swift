import Foundation

// Card A933. What the status bar can show, with the web's words
// (testing-ui/app/variants/statusbar/catalog.ts): the items in the order the
// bar draws them, their groups, the presets and the looks. The right-click
// menu of the bar and the Settings page "Status bar" read it.

/// The groups of the items, as Settings and the right-click menu list them.
enum StatusBarGroup: String, CaseIterable, Sendable {
    case workspace, agents, editor, usage, app

    var label: String {
        switch self {
        case .workspace: "This workspace"
        case .agents: "Agents"
        case .editor: "The file in front"
        case .usage: "Usage"
        case .app: "Bastion"
        }
    }
}

/// One item of the catalog: where it sits, its name, what it says, and
/// whether "Calm" (the default) shows it.
struct StatusBarEntry: Sendable {
    let id: StatusBarItem.ID
    /// One word, for looks that name each value.
    let short: String
    let group: StatusBarGroup
    let side: StatusBarItem.Side
    let name: String
    let description: String
    /// On in "Calm", the default.
    let on: Bool
}

/// A set of items that one click turns on, every other one off.
struct StatusBarPreset: Sendable {
    let id: String
    let label: String
    let note: String
    let items: [StatusBarItem.ID]
}

/// A look of the bar: the web's id, name and note. Card A2203: each look
/// that the app draws (`StatusBarLooks`) has its own.
struct StatusBarStyle: Sendable {
    let id: String
    let name: String
    let note: String
}

enum StatusBarCatalog {
    /// In the order the bar draws them: the left side from the left edge,
    /// the right side up to the right edge.
    static let entries: [StatusBarEntry] = [
        StatusBarEntry(
            id: .host, short: "Mac", group: .workspace, side: .left, name: "Machine",
            description: "The Mac the workspace runs on, and how fast it answers. A click lists every Mac.", on: true),
        StatusBarEntry(
            id: .branch, short: "Branch", group: .workspace, side: .left, name: "Branch",
            description: "The branch of the workspace, and the commits not pushed yet.", on: true),
        StatusBarEntry(
            id: .changes, short: "Changes", group: .workspace, side: .left, name: "Changes",
            description: "Lines added and removed, and the files they are in.", on: false),
        StatusBarEntry(
            id: .checks, short: "Checks", group: .workspace, side: .left, name: "Checks",
            description: "How many checks passed, and the one that runs now.", on: true),
        StatusBarEntry(
            id: .stage, short: "Stage", group: .workspace, side: .left, name: "Stage",
            description: "Where the workspace is on its way to merge, and the next step.", on: false),
        StatusBarEntry(
            id: .servers, short: "Running", group: .workspace, side: .left, name: "Servers and browsers",
            description: "Every dev server and browser that runs in the workspace, whoever started it.", on: true),
        StatusBarEntry(
            id: .terminals, short: "Terminals", group: .workspace, side: .left, name: "Terminals",
            description: "The terminals of the workspace, and the one with a command running.", on: false),
        StatusBarEntry(
            id: .needsYou, short: "Waiting", group: .agents, side: .right, name: "Needs you",
            description: "Agents in every workspace that wait for an answer. A click goes to them.", on: true),
        StatusBarEntry(
            id: .working, short: "Working", group: .agents, side: .right, name: "Working", description: "Agents at work in every workspace.",
            on: false),
        StatusBarEntry(
            id: .retry, short: "Retry", group: .agents, side: .right, name: "Retries",
            description: "A chat that retries after an error of the provider, with the try it is on.", on: false),
        StatusBarEntry(
            id: .cursor, short: "Cursor", group: .editor, side: .right, name: "Line and column",
            description: "Where the cursor is in the file in front.", on: true),
        StatusBarEntry(
            id: .indent, short: "Indent", group: .editor, side: .right, name: "Indentation",
            description: "Spaces or tabs, and how many. Follows Editor: Tab size.", on: false),
        StatusBarEntry(
            id: .encoding, short: "Encoding", group: .editor, side: .right, name: "Encoding",
            description: "The encoding of the file, and its line endings.", on: false),
        StatusBarEntry(
            id: .language, short: "Language", group: .editor, side: .right, name: "Language", description: "The language of the file in front.",
            on: false),
        StatusBarEntry(
            id: .model, short: "Model", group: .agents, side: .right, name: "Model",
            description: "The model and the effort of the chat in front. A click changes them.", on: true),
        StatusBarEntry(
            id: .context, short: "Context", group: .agents, side: .right, name: "Context",
            description: "How full the context of the chat in front is.", on: false),
        StatusBarEntry(
            id: .usage, short: "5 hours", group: .usage, side: .right, name: "5-hour window",
            description: "The share used of the 5-hour window of the account of this workspace.", on: true),
        StatusBarEntry(
            id: .fable, short: "Fable", group: .usage, side: .right, name: "Fable this week",
            description: "The share used of the weekly Fable limit, which counts apart.", on: false),
        StatusBarEntry(
            id: .reset, short: "Reset", group: .usage, side: .right, name: "Next reset", description: "When the 5-hour window starts again.",
            on: false),
        StatusBarEntry(
            id: .cost, short: "Cost", group: .usage, side: .right, name: "Cost over the last 7 days",
            description: "Only reported costs for this workspace are included. A click opens Usage.", on: false),
        StatusBarEntry(
            id: .update, short: "Update", group: .app, side: .right, name: "Update", description: "A new version of Bastion, ready after a restart.",
            on: true),
        StatusBarEntry(
            id: .notifications, short: "Inbox", group: .app, side: .right, name: "Notifications",
            description: "What happened while you looked elsewhere.", on: true),
    ]

    static func entry(_ id: StatusBarItem.ID) -> StatusBarEntry {
        // Every id has its entry: `a933_theCatalogHasEveryItemOnce` holds it.
        entries.first { $0.id == id } ?? entries[0]
    }

    /// One click in Settings turns a set of items on and every other one off.
    static let presets: [StatusBarPreset] = [
        StatusBarPreset(
            id: "calm", label: "Calm", note: "The default: the Mac, the branch, what runs, and what needs you",
            items: entries.filter(\.on).map(\.id)),
        StatusBarPreset(
            id: "agents", label: "Agents", note: "What the agents do, and what they cost",
            items: [.host, .stage, .servers, .needsYou, .working, .retry, .model, .context, .usage, .notifications]),
        StatusBarPreset(
            id: "code", label: "Code", note: "As in VS Code",
            items: [.host, .branch, .changes, .checks, .terminals, .cursor, .indent, .encoding, .language, .notifications]),
        StatusBarPreset(
            id: "usage", label: "Usage", note: "Every limit and every dollar", items: [.host, .model, .context, .usage, .fable, .reset, .cost]),
        StatusBarPreset(id: "all", label: "Everything", note: "All \(entries.count) items", items: entries.map(\.id)),
    ]

    /// The look of the bar until the owner picks another, and for a saved
    /// look this app does not know. Card A2203: every look the app draws,
    /// with its name and note, is in `StatusBarLooks.all`, first this one.
    static let styles: [StatusBarStyle] = [
        StatusBarStyle(id: "classic", name: "Classic", note: "A bar in the accent color, as in VS Code")
    ]
}
