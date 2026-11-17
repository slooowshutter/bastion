// The status bar of Graphite Dock (v11): what it can show, the presets, and its twenty looks.
// No React here: the settings catalog (v11-settings.ts) reads this file to make its rows.
// Each item comes from a section of docs/TODO.md on main, named in `from`.

export type ItemId =
    | "host"
    | "branch"
    | "changes"
    | "checks"
    | "stage"
    | "servers"
    | "terminals"
    | "needsYou"
    | "working"
    | "retry"
    | "cursor"
    | "indent"
    | "encoding"
    | "language"
    | "model"
    | "context"
    | "usage"
    | "fable"
    | "reset"
    | "cost"
    | "update"
    | "notifications";

export type GroupId = "workspace" | "agents" | "editor" | "usage" | "app";

export const groups: { id: GroupId; label: string }[] = [
    { id: "workspace", label: "This workspace" },
    { id: "agents", label: "Agents" },
    { id: "editor", label: "The file in front" },
    { id: "usage", label: "Usage" },
    { id: "app", label: "Pitwall" },
];

export type CatalogItem = { id: ItemId; /** One word, for looks that name each value. */ short: string; group: GroupId; side: "left" | "right"; name: string; description: string; on: boolean };

/** In the order the bar draws them: the left side from the left edge, the right side up to the right edge. */
export const catalog: CatalogItem[] = [
    { id: "host", short: "Mac", group: "workspace", side: "left", name: "Machine", description: "The Mac the workspace runs on, and how fast it answers. A click lists every Mac.", on: true },
    { id: "branch", short: "Branch", group: "workspace", side: "left", name: "Branch", description: "The branch of the workspace, and the commits not pushed yet.", on: true },
    { id: "changes", short: "Changes", group: "workspace", side: "left", name: "Changes", description: "Lines added and removed, and the files they are in.", on: false },
    { id: "checks", short: "Checks", group: "workspace", side: "left", name: "Checks", description: "How many checks passed, and the one that runs now.", on: true },
    { id: "stage", short: "Stage", group: "workspace", side: "left", name: "Stage", description: "Where the workspace is on its way to merge, and the next step.", on: false },
    { id: "servers", short: "Running", group: "workspace", side: "left", name: "Servers and browsers", description: "Every dev server and browser that runs in the workspace, whoever started it.", on: true },
    { id: "terminals", short: "Terminals", group: "workspace", side: "left", name: "Terminals", description: "The terminals of the workspace, and the one with a command running.", on: false },
    { id: "needsYou", short: "Waiting", group: "agents", side: "right", name: "Needs you", description: "Agents in every workspace that wait for an answer. A click goes to them.", on: true },
    { id: "working", short: "Working", group: "agents", side: "right", name: "Working", description: "Agents at work in every workspace.", on: false },
    { id: "retry", short: "Retry", group: "agents", side: "right", name: "Retries", description: "A chat that retries after an error of the provider, with the try it is on.", on: false },
    { id: "cursor", short: "Cursor", group: "editor", side: "right", name: "Line and column", description: "Where the cursor is in the file in front.", on: true },
    { id: "indent", short: "Indent", group: "editor", side: "right", name: "Indentation", description: "Spaces or tabs, and how many. Follows Editor: Tab size.", on: false },
    { id: "encoding", short: "Encoding", group: "editor", side: "right", name: "Encoding", description: "The encoding of the file, and its line endings.", on: false },
    { id: "language", short: "Language", group: "editor", side: "right", name: "Language", description: "The language of the file in front.", on: false },
    { id: "model", short: "Model", group: "agents", side: "right", name: "Model", description: "The model and the effort of the chat in front. A click changes them.", on: true },
    { id: "context", short: "Context", group: "agents", side: "right", name: "Context", description: "How full the context of the chat in front is.", on: false },
    { id: "usage", short: "5 hours", group: "usage", side: "right", name: "5-hour window", description: "The share used of the 5-hour window of the account of this workspace.", on: true },
    { id: "fable", short: "Fable", group: "usage", side: "right", name: "Fable this week", description: "The share used of the weekly Fable limit, which counts apart.", on: false },
    { id: "reset", short: "Reset", group: "usage", side: "right", name: "Next reset", description: "When the 5-hour window starts again.", on: false },
    { id: "cost", short: "Week", group: "usage", side: "right", name: "Worth this week", description: "What this workspace used this week, at API prices.", on: false },
    { id: "update", short: "Update", group: "app", side: "right", name: "Update", description: "A new version of Pitwall, ready after a restart.", on: true },
    { id: "notifications", short: "Inbox", group: "app", side: "right", name: "Notifications", description: "What happened while you looked elsewhere.", on: true },
];

export const itemKey = (id: ItemId) => `statusBar.item.${id}`;

/** One click in Settings turns a set of items on and every other one off. */
export const presets: { id: string; label: string; note: string; items: ItemId[] }[] = [
    { id: "calm", label: "Calm", note: "The default: the Mac, the branch, what runs, and what needs you", items: catalog.filter((item) => item.on).map((item) => item.id) },
    { id: "agents", label: "Agents", note: "What the agents do, and what they cost", items: ["host", "stage", "servers", "needsYou", "working", "retry", "model", "context", "usage", "notifications"] },
    { id: "code", label: "Code", note: "As in VS Code", items: ["host", "branch", "changes", "checks", "terminals", "cursor", "indent", "encoding", "language", "notifications"] },
    { id: "usage", label: "Usage", note: "Every limit and every dollar", items: ["host", "model", "context", "usage", "fable", "reset", "cost"] },
    { id: "all", label: "Everything", note: "All 22 items", items: catalog.map((item) => item.id) },
];

export const styles: { id: string; name: string; note: string }[] = [
    { id: "classic", name: "Classic", note: "A bar in the accent color, as in VS Code" },
    { id: "quiet", name: "Quiet", note: "The color of the window, details on hover" },
    { id: "hairline", name: "Hairline", note: "One line above, thin lines between items, as in Zed" },
    { id: "islands", name: "Islands", note: "Each kind of item in its own raised capsule" },
    { id: "powerline", name: "Powerline", note: "Colored segments that point into each other" },
    { id: "meters", name: "Meters", note: "Every share drawn as a bar" },
    { id: "rings", name: "Rings", note: "Every share drawn as a small ring" },
    { id: "tmux", name: "tmux", note: "Monospaced, in brackets, as a terminal" },
    { id: "chips", name: "Chips", note: "Each item a chip tinted by its state" },
    { id: "instrument", name: "Instrument", note: "Two lines: a name above each value" },
    { id: "timing", name: "Timing", note: "The timing screen of a pit wall" },
    { id: "glass", name: "Glass", note: "A floating sheet of frosted glass" },
    { id: "pulse", name: "Pulse", note: "A line on top that runs while agents work" },
    { id: "breadcrumb", name: "Breadcrumb", note: "The left side reads as one path" },
    { id: "sentence", name: "Sentence", note: "The state of things, written in words" },
    { id: "icons", name: "Icons", note: "Only icons and numbers, words on hover" },
    { id: "mood", name: "Mood", note: "The bar takes the color of what matters most" },
    { id: "menubar", name: "Menu bar", note: "As the menu bar of the Mac" },
    { id: "unfold", name: "Unfold", note: "Thin until the pointer comes, then it opens" },
    { id: "well", name: "Well", note: "Sunk into the window, with the corners of the panels" },
];
