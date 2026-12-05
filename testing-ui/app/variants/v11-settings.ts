// Every setting of Bastion, for the Settings window and the command palette of Graphite Dock (v11).
// Fake values: nothing here reaches an engine. The rows that change the look of v11 say so in `live`.

import type { LucideIcon } from "lucide-react";
import { Bell, Bot, Code, FolderGit2, Gauge, Keyboard, Laptop, MessageSquare, Palette, PanelBottom, ShieldCheck, SquareTerminal, SwatchBook, User, Vault } from "lucide-react";
import { efforts, hosts, models, workspaces, type HostId } from "../shared/data";
import { codeColors } from "../shared/code-colors";
import { tokenRoles, type Syntax } from "../shared/highlight";
import { DEPTH, tabStyles, themes } from "./theme-explorer";
import { catalog, groups, itemKey, styles } from "./statusbar/catalog";
import { layouts } from "../notion-layout/store";

export type SectionId = "account" | "usage" | "appearance" | "theme" | "statusbar" | "chat" | "editor" | "terminal" | "notifications" | "approvals" | "projects" | "agents" | "machines" | "vault" | "shortcuts";

export type Section = { id: SectionId; label: string; icon: LucideIcon; /** The word before the colon in the palette, as in "Editor: Font size". */ category: string };

/** The settings window lists these in four groups, with a line between groups. */
export const sectionGroups: Section[][] = [
    [
        { id: "account", label: "Account", icon: User, category: "Account" },
        { id: "usage", label: "Usage", icon: Gauge, category: "Usage" },
    ],
    [
        { id: "appearance", label: "Appearance", icon: Palette, category: "Appearance" },
        { id: "theme", label: "Theme", icon: SwatchBook, category: "Theme" },
        { id: "statusbar", label: "Status bar", icon: PanelBottom, category: "Status bar" },
        { id: "chat", label: "Chat", icon: MessageSquare, category: "Chat" },
        { id: "editor", label: "Editor", icon: Code, category: "Editor" },
        { id: "terminal", label: "Terminal", icon: SquareTerminal, category: "Terminal" },
        { id: "notifications", label: "Notifications", icon: Bell, category: "Notifications" },
        { id: "approvals", label: "Approvals", icon: ShieldCheck, category: "Approvals" },
    ],
    [
        { id: "projects", label: "Projects", icon: FolderGit2, category: "Project" },
        { id: "agents", label: "Agents", icon: Bot, category: "Agents" },
        { id: "machines", label: "Machines", icon: Laptop, category: "Machines" },
        { id: "vault", label: "Vault", icon: Vault, category: "Vault" },
    ],
    [{ id: "shortcuts", label: "Keyboard shortcuts", icon: Keyboard, category: "Preferences" }],
];

export const sections: Section[] = sectionGroups.flat();
export const sectionOf = (id: SectionId): Section => sections.find((section) => section.id === id) ?? sections[0];

export type Choice = { value: string; label: string; note?: string };
export type Value = string | boolean;

type Base = {
    id: string;
    section: SectionId;
    /** A heading inside the section. Rows with the same group sit together under it. */
    group?: string;
    label: string;
    description?: string;
    /** More words that find it in a search. */
    keywords?: string;
    /** A setting of the project of the workspace: each repository keeps its own value. */
    project?: boolean;
    /** The palette shows each choice live while the owner moves through the list, as VS Code does with color themes. */
    preview?: boolean;
    /** The row shows only while another setting has this value, as the gap shows only while panels are apart. */
    showIf?: { id: string; is: string };
};

export type Setting = Base &
    (
        | { kind: "toggle"; initial: boolean; byRepo?: Record<string, boolean> }
        | { kind: "choice"; initial: string; options: Choice[]; look?: "menu" | "segmented" | "cards" | "slider" | "themes"; byRepo?: Record<string, string> }
        | { kind: "text"; initial: string; placeholder?: string; mono?: boolean; byRepo?: Record<string, string> }
        /** A color as #rrggbb. Its value comes from the theme until the owner picks one. */
        | { kind: "color"; initial: string; byRepo?: Record<string, string> }
    );

// Fake people, machines and numbers -----------------------------------------------------------------

export type ClaudeAccount = { id: string; name: string; org: string; plan: string; fiveHour: number; week: number; fable: number; fiveHourReset: string; weekReset: string };

export const claudeAccounts: ClaudeAccount[] = [
    { id: "b", name: "Claude account b", org: "Personal", plan: "Max 20x", fiveHour: 21, week: 38, fable: 12, fiveHourReset: "Resets at 4:10 AM", weekReset: "Resets Friday 9:00 AM" },
    { id: "a", name: "Claude account a", org: "Work", plan: "Max 20x", fiveHour: 4, week: 17, fable: 3, fiveHourReset: "Resets at 5:40 AM", weekReset: "Resets Thursday 6:00 PM" },
    { id: "c", name: "Claude account c", org: "Spare", plan: "Pro", fiveHour: 0, week: 6, fable: 0, fiveHourReset: "Not started", weekReset: "Resets Monday 11:00 AM" },
];

export const usageByWorkspace: { title: string; share: number }[] = [
    { title: "Conductor IDE rebuild", share: 41 },
    { title: "Strava TOS workaround", share: 22 },
    { title: "Voice agent call architecture", share: 16 },
    { title: "F1 realtime dashboard", share: 12 },
    { title: "Standings tie-break", share: 9 },
];

export type Machine = { id: HostId; model: string; detail: string; status: "connected" | "this" | "asleep"; latency?: string; engine: string };

export const machines: Machine[] = [
    { id: "home", model: "Mac Studio", detail: "macOS 26.1, over Tailscale", status: "connected", latency: "18 ms", engine: "Engine 0.5.0" },
    { id: "work", model: "MacBook Pro", detail: "macOS 26.0, over Tailscale", status: "connected", latency: "41 ms", engine: "Engine 0.5.0" },
    { id: "this", model: "MacBook Air", detail: "This computer", status: "this", engine: "Engine 0.5.0" },
];

export const workspaceCount = (host: HostId) => workspaces.filter((workspace) => workspace.host === host).length;

export type Allowed = { id: string; command: string; host: HostId; folder: string; added: string };

/** Commands the owner allowed with "Always", one list per machine. The engine never sees it. */
export const allowList: Allowed[] = [
    { id: "al1", command: "npm test -- lib/scoring", host: "home", folder: "standings-tie-break", added: "3 Nov" },
    { id: "al2", command: "pnpm lint --fix", host: "home", folder: "admin-charts", added: "5 Nov" },
    { id: "al3", command: "supabase db reset --local", host: "home", folder: "strava-tos", added: "8 Nov" },
    { id: "al4", command: "git fetch origin develop", host: "home", folder: "f1-realtime", added: "11 Nov" },
];

export type Installed = { name: string; pathSetting?: string; version?: string; note: string };

export const installedAgents: Installed[] = [
    { name: "Claude Code", pathSetting: "agents.claudePath", version: "2.1.322", note: "Signed in with 3 accounts" },
    { name: "OpenCode", pathSetting: "agents.opencodePath", version: "1.4.2", note: "Providers from its own config" },
    { name: "Codex", note: "Not supported yet" },
];

export const subAgents: { name: string; family: string; model: string; description: string }[] = [
    { name: "reviewer", family: "Claude", model: "opus", description: "Reads a diff and lists what is wrong, most severe first." },
    { name: "test-writer", family: "Claude", model: "sonnet", description: "Writes the smallest test that fails when the logic breaks." },
    { name: "researcher", family: "OpenCode", model: "deepseek-v4.1", description: "Reads the docs and answers with its sources." },
];

export const repos = [...new Set(workspaces.map((workspace) => workspace.repo))];

// Choices ----------------------------------------------------------------------------------------------

const syntaxLabels: [Syntax, string][] = [
    ...codeColors.map((scheme): [Syntax, string] => [scheme.id, scheme.name]),
    ["vitesse-dark", "Vitesse Dark"],
    ["github-dark-default", "GitHub Dark"],
    ["dark-modern", "Dark Modern"],
    ["one-dark-pro", "One Dark Pro"],
    ["tokyo-night", "Tokyo Night"],
    ["catppuccin-mocha", "Catppuccin Mocha"],
    ["catppuccin-macchiato", "Catppuccin Macchiato"],
    ["rose-pine", "Rosé Pine"],
    ["rose-pine-moon", "Rosé Pine Moon"],
    ["kanagawa-wave", "Kanagawa Wave"],
    ["everforest-dark", "Everforest Dark"],
    ["gruvbox-dark-soft", "Gruvbox Dark Soft"],
    ["nord", "Nord"],
    ["night-owl", "Night Owl"],
    ["ayu-dark", "Ayu Dark"],
    ["poimandres", "Poimandres"],
    ["vesper", "Vesper"],
    ["houston", "Houston"],
    ["min-dark", "Min Dark"],
];

const sizes = (values: string[], initial: string): Choice[] => values.map((value) => ({ value, label: `${value} px`, note: value === initial ? "Default" : undefined }));
const onOff = (value: boolean) => (value ? "On" : "Off");
export { onOff };

const hostChoices: Choice[] = (["home", "this", "work"] as HostId[]).map((id) => ({ value: id, label: hosts[id].name }));

// The catalog ------------------------------------------------------------------------------------------

export const settings: Setting[] = [
    // Account
    { id: "account.name", section: "account", label: "Your name", description: "Agents call you this, and the commits they make on your behalf carry it.", kind: "text", initial: "Marc", placeholder: "Your name" },
    {
        id: "account.forNewChats",
        section: "account",
        group: "Claude accounts",
        label: "Account for new chats",
        description: "Automatic picks the account with the most room left in its 5-hour window.",
        keywords: "switch subscription claude-lb",
        kind: "choice",
        initial: "auto",
        options: [{ value: "auto", label: "Automatic", note: "Most room left" }, ...claudeAccounts.map((account) => ({ value: account.id, label: account.name, note: account.org }))],
    },

    // Usage
    { id: "usage.autoSwitch", section: "usage", group: "Limits", label: "Switch accounts at the limit", description: "When an account reaches its limit, its chats move on to the next account with room. Nothing is lost.", keywords: "rate limit", kind: "toggle", initial: true },
    {
        id: "usage.warnAt",
        section: "usage",
        group: "Limits",
        label: "Warn me at",
        description: "A quiet note in the workspace list when an account reaches this share of its window.",
        kind: "choice",
        initial: "90",
        options: [
            { value: "75", label: "75%" },
            { value: "90", label: "90%" },
            { value: "95", label: "95%" },
            { value: "never", label: "Never" },
        ],
    },

    // Appearance
    {
        id: "appearance.theme",
        section: "appearance",
        label: "Light or dark",
        kind: "choice",
        look: "cards",
        initial: "dark",
        keywords: "dark light mode color scheme",
        options: [
            { value: "light", label: "Light" },
            { value: "system", label: "Match the system" },
            { value: "dark", label: "Dark" },
        ],
    },
    {
        id: "appearance.layout",
        section: "appearance",
        label: "Layout",
        description: "How pages are built. Notion draws them in Notion's style: clean rows, tags, callouts and toggles, with few boxes.",
        keywords: "notion page design system cards table",
        kind: "choice",
        look: "segmented",
        initial: "classic",
        options: layouts.map((layout) => ({ value: layout.id, label: layout.label, note: layout.note })),
    },
    {
        id: "appearance.uiFont",
        section: "appearance",
        label: "Interface font",
        keywords: "typeface",
        kind: "choice",
        initial: "system",
        preview: true,
        options: [
            { value: "system", label: "SF Pro", note: "Default" },
            { value: "inter", label: "Inter" },
            { value: "geist", label: "Geist" },
        ],
    },
    {
        id: "appearance.chatSize",
        section: "appearance",
        label: "Chat text size",
        keywords: "font zoom bigger smaller",
        kind: "choice",
        look: "segmented",
        initial: "13.5",
        preview: true,
        options: [
            { value: "13", label: "Small" },
            { value: "13.5", label: "Default" },
            { value: "14.5", label: "Large" },
            { value: "15.5", label: "Larger" },
        ],
    },
    { id: "appearance.tabCounts", section: "appearance", label: "Counts on tabs", description: "The number of changed files and passed checks, beside the name of their tab.", kind: "toggle", initial: true },
    {
        id: "appearance.motion",
        section: "appearance",
        label: "Motion",
        description: "Menus and folding groups move for a moment when they open.",
        keywords: "animation reduce",
        kind: "choice",
        look: "segmented",
        initial: "system",
        options: [
            { value: "system", label: "System" },
            { value: "less", label: "Less" },
            { value: "full", label: "Full" },
        ],
    },

    // Theme. Its values live in the theme store (theme-explorer.tsx): each theme keeps what the owner changed of it.
    { id: "theme.preset", section: "theme", label: "Color theme", keywords: "color scheme palette look", kind: "choice", look: "themes", initial: themes[0].id, options: themes.map((theme) => ({ value: theme.id, label: theme.name, note: theme.note })) },
    {
        id: "theme.split",
        section: "theme",
        group: "Panels",
        label: "Between panels",
        description: "A gap shows the window between the panels. A line keeps them flush, as in VS Code and Cursor.",
        keywords: "gap line border divider separator spacing flush",
        kind: "choice",
        look: "segmented",
        initial: "gap",
        options: [
            { value: "gap", label: "Gap" },
            { value: "line", label: "Line" },
        ],
    },
    {
        id: "theme.depth",
        section: "theme",
        group: "Panels",
        label: "Depth",
        description: "How far tab bars and side panels step back from chats and files, and how much cards lift. Flat is one color.",
        keywords: "depth shadow layers contrast elevation flat 3d",
        kind: "choice",
        look: "slider",
        initial: String(DEPTH),
        options: ["0", "10", "20", "30", "40", "50", "60", "70", "80", "90", "100"].map((value) => ({ value, label: value === "0" ? "Flat" : `${value}%` })),
    },
    { id: "theme.gap", section: "theme", group: "Panels", label: "Gap", description: "The space between panels, and around them.", keywords: "spacing margin padding", kind: "choice", look: "slider", initial: "8", showIf: { id: "theme.split", is: "gap" }, options: ["0", "2", "4", "6", "8", "10", "12", "14", "16", "20", "24"].map((value) => ({ value, label: `${value} px` })) },
    { id: "theme.radius", section: "theme", group: "Panels", label: "Corners", description: "How round the corners of a panel are.", keywords: "radius rounded square", kind: "choice", look: "slider", initial: "14", showIf: { id: "theme.split", is: "gap" }, options: ["0", "2", "4", "6", "8", "10", "12", "14", "16", "18", "20", "24"].map((value) => ({ value, label: `${value} px` })) },
    { id: "theme.line", section: "theme", group: "Panels", label: "Lines", description: "Between flush panels, around panels apart, and under headers.", keywords: "border divider separator color", kind: "color", initial: "" },
    { id: "theme.tabs", section: "theme", group: "Panels", label: "Tabs", description: "How the tab in front stands out.", keywords: "tab shape style", kind: "choice", initial: "cursor", options: tabStyles.map((style) => ({ value: style.id, label: style.label, note: style.note })) },
    { id: "theme.tabBar", section: "theme", group: "Panels", label: "Tab bar height", description: "Tabs that fill their bar sit in a compact one; floating tabs keep room around them.", keywords: "tab size compact tall header", kind: "choice", look: "slider", initial: "44", options: ["28", "30", "32", "35", "38", "40", "44", "48"].map((value) => ({ value, label: `${value} px` })) },
    { id: "theme.tabLine", section: "theme", group: "Panels", label: "Line under tabs", description: "A full line between the tabs and what they show.", keywords: "border separator divider header tab bar", kind: "toggle", initial: true },
    { id: "theme.color.window", section: "theme", group: "Colors", label: "Window", description: "The title bar, and the gaps between panels.", keywords: "background", kind: "color", initial: "" },
    { id: "theme.color.sheet", section: "theme", group: "Colors", label: "Panels", description: "Chats and files. The frame around them is made from this and the window (Depth).", keywords: "background surface", kind: "color", initial: "" },
    { id: "theme.color.raised", section: "theme", group: "Colors", label: "Raised", description: "Menus, the tab in front and fields.", keywords: "background surface menu", kind: "color", initial: "" },
    { id: "theme.color.text", section: "theme", group: "Colors", label: "Text", description: "Names, messages and headings.", keywords: "foreground font", kind: "color", initial: "" },
    { id: "theme.color.soft", section: "theme", group: "Colors", label: "Quiet text", description: "Details, counts and the tabs behind.", keywords: "foreground secondary muted", kind: "color", initial: "" },
    { id: "theme.color.accent", section: "theme", group: "Colors", label: "Accent", description: "The edge of the tab in front, and the agent's face.", keywords: "highlight brand", kind: "color", initial: "" },
    { id: "appearance.syntax", section: "theme", group: "Code colors", label: "Code colors", description: "The colors of code in the editor and the diff. The colors below change it.", keywords: "color theme syntax highlighting scheme", kind: "choice", initial: codeColors[0].id, preview: true, options: syntaxLabels.map(([value, label]) => ({ value, label })) },
    ...tokenRoles.map((role): Setting => ({ id: `code.${role.role}`, section: "theme", group: "Code colors", label: role.label, description: role.example, keywords: "code syntax token color", kind: "color", initial: "" })),

    // Status bar. Its page draws a live bar on top of these rows (v11-palette.tsx, StatusBarSection).
    { id: "statusBar.show", section: "statusbar", label: "Show the status bar", description: "The bar along the bottom of the window. Right-click it to choose what it shows.", keywords: "footer bottom bar hide", kind: "toggle", initial: true },
    { id: "statusBar.style", section: "statusbar", label: "Style", keywords: "look footer bottom bar", kind: "choice", initial: styles[0].id, preview: true, options: styles.map((style) => ({ value: style.id, label: style.name, note: style.note })) },
    ...groups.flatMap((group) => catalog.filter((item) => item.group === group.id).map((item): Setting => ({ id: itemKey(item.id), section: "statusbar", group: group.label, label: item.name, description: item.description, keywords: "status bar footer", kind: "toggle", initial: item.on }))),

    // Chat
    { id: "chat.model", section: "chat", group: "New messages", label: "Model", keywords: "claude opus sonnet fable opencode", kind: "choice", initial: models[0].id, options: models.map((model) => ({ value: model.id, label: model.name, note: model.agent })) },
    { id: "chat.effort", section: "chat", group: "New messages", label: "Effort", description: "More effort thinks longer before it acts.", keywords: "thinking reasoning", kind: "choice", initial: "Extra high", options: efforts.map((effort) => ({ value: effort, label: effort })) },
    {
        id: "chat.send",
        section: "chat",
        group: "New messages",
        label: "Send with",
        keywords: "enter return keyboard",
        kind: "choice",
        look: "segmented",
        initial: "enter",
        options: [
            { value: "enter", label: "Return" },
            { value: "cmd", label: "⌘ Return" },
        ],
    },
    {
        id: "chat.whileWorking",
        section: "chat",
        group: "New messages",
        label: "While the agent works",
        description: "Steer: the agent reads your message at its next step. Queue: it waits until the agent is done.",
        keywords: "steer queue running working busy follow-up",
        kind: "choice",
        look: "segmented",
        initial: "steer",
        options: [
            { value: "steer", label: "Steer" },
            { value: "queue", label: "Queue" },
        ],
    },
    { id: "chat.thinking", section: "chat", group: "What a chat shows", label: "What the agent thought", description: "The short line that starts with “Thought for”.", keywords: "thinking", kind: "toggle", initial: true },
    { id: "chat.toolsOpen", section: "chat", group: "What a chat shows", label: "Open tool groups", description: "Show each file read, search and command without a click.", kind: "toggle", initial: false },
    { id: "chat.times", section: "chat", group: "What a chat shows", label: "Times and durations", kind: "toggle", initial: true },
    { id: "chat.coAuthor", section: "chat", group: "Commits", label: "Credit the agent in commits", description: "Adds a Co-Authored-By line to each commit an agent makes.", keywords: "attribution git", kind: "toggle", initial: true },

    // Editor
    {
        id: "editor.font",
        section: "editor",
        label: "Code font",
        description: "Used in the editor, the diff and the terminal.",
        keywords: "monospace typeface",
        kind: "choice",
        initial: "sf-mono",
        preview: true,
        options: [
            { value: "sf-mono", label: "SF Mono", note: "Default" },
            { value: "jetbrains", label: "JetBrains Mono" },
            { value: "geist-mono", label: "Geist Mono" },
            { value: "plex-mono", label: "IBM Plex Mono" },
        ],
    },
    { id: "editor.size", section: "editor", label: "Font size", keywords: "zoom", kind: "choice", initial: "12.5", preview: true, options: sizes(["12", "12.5", "13", "14"], "12.5") },
    {
        id: "editor.tabSize",
        section: "editor",
        label: "Tab size",
        kind: "choice",
        look: "segmented",
        initial: "4",
        options: [
            { value: "2", label: "2" },
            { value: "4", label: "4" },
        ],
    },
    { id: "editor.wrap", section: "editor", label: "Wrap long lines", kind: "toggle", initial: false },
    { id: "editor.guides", section: "editor", label: "Indent guides", kind: "toggle", initial: true },
    { id: "editor.hint", section: "editor", label: "Show the ⌘-click hint", description: "The line above a file that says how to open a definition.", kind: "toggle", initial: true },

    // Terminal
    { id: "terminal.size", section: "terminal", label: "Font size", kind: "choice", initial: "12.5", preview: true, options: sizes(["12", "12.5", "13", "14"], "12.5") },
    {
        id: "terminal.cursor",
        section: "terminal",
        label: "Cursor",
        kind: "choice",
        look: "segmented",
        initial: "block",
        preview: true,
        options: [
            { value: "block", label: "Block" },
            { value: "bar", label: "Bar" },
            { value: "underline", label: "Underline" },
        ],
    },
    { id: "terminal.blink", section: "terminal", label: "Blinking cursor", kind: "toggle", initial: true },
    {
        id: "terminal.shell",
        section: "terminal",
        label: "Shell",
        description: "For new terminals. A terminal that is open keeps its shell.",
        kind: "choice",
        initial: "zsh",
        options: [
            { value: "zsh", label: "zsh", note: "Login shell" },
            { value: "bash", label: "bash" },
            { value: "fish", label: "fish" },
        ],
    },
    {
        id: "terminal.scrollback",
        section: "terminal",
        label: "Lines kept",
        kind: "choice",
        initial: "10000",
        options: [
            { value: "1000", label: "1,000" },
            { value: "10000", label: "10,000" },
            { value: "100000", label: "100,000" },
        ],
    },
    { id: "terminal.copyOnSelect", section: "terminal", label: "Copy on select", kind: "toggle", initial: false },

    // Notifications
    { id: "notify.needsYou", section: "notifications", group: "Tell me", label: "When an agent needs me", description: "A command to allow, or a question.", kind: "toggle", initial: true },
    { id: "notify.done", section: "notifications", group: "Tell me", label: "When an agent finishes", kind: "toggle", initial: true },
    { id: "notify.failed", section: "notifications", group: "Tell me", label: "When a check fails", kind: "toggle", initial: true },
    { id: "notify.background", section: "notifications", group: "Tell me", label: "Only while Bastion is in the background", kind: "toggle", initial: false },
    {
        id: "notify.sound",
        section: "notifications",
        group: "How",
        label: "Sound",
        kind: "choice",
        initial: "glass",
        options: [
            { value: "none", label: "None" },
            { value: "glass", label: "Glass" },
            { value: "ping", label: "Ping" },
            { value: "pop", label: "Pop" },
            { value: "tink", label: "Tink" },
        ],
    },
    { id: "notify.badge", section: "notifications", group: "How", label: "Count on the Dock icon", description: "The number of agents that wait for you.", kind: "toggle", initial: true },

    // Approvals
    { id: "approvals.always.home", section: "approvals", group: "The “Always allow” button", label: `On ${hosts.home.name}`, description: "A command you always allow runs again in the same folder with no question. Each machine keeps its own list, and the engine never sees it.", keywords: "approval allow list", kind: "toggle", initial: true },
    { id: "approvals.always.work", section: "approvals", group: "The “Always allow” button", label: `On ${hosts.work.name}`, keywords: "approval allow list", kind: "toggle", initial: false },
    { id: "approvals.always.this", section: "approvals", group: "The “Always allow” button", label: `On ${hosts.this.name}`, keywords: "approval allow list", kind: "toggle", initial: false },
    { id: "privacy.crashes", section: "approvals", group: "Privacy", label: "Send crash reports", description: "The stack of a crash, with no code, no path and no chat.", kind: "toggle", initial: true },

    // Projects
    { id: "projects.folder", section: "projects", label: "Projects folder", description: "Where a clone or a new project goes, on each machine.", kind: "text", initial: "~/Code", mono: true },
    { id: "project.remote", section: "projects", project: true, group: "Branches", label: "Remote", description: "Where branches are pushed and pull requests open.", kind: "text", initial: "origin", mono: true },
    { id: "project.baseBranch", section: "projects", project: true, group: "Branches", label: "Base branch", description: "New workspaces start from it.", kind: "text", initial: "main", mono: true, byRepo: { fitfight: "develop" } },
    { id: "project.branchPrefix", section: "projects", project: true, group: "Branches", label: "Branch prefix", kind: "text", initial: "bern/", mono: true, byRepo: { "voice-agent": "amman-v2/" } },
    { id: "project.copy", section: "projects", project: true, group: "Files", label: "Files to copy", description: "Copied from the main folder into each new workspace.", kind: "text", initial: ".env*", mono: true },
    { id: "project.shared", section: "projects", project: true, group: "Files", label: "Shared folders", description: "Linked, not copied, so every workspace sees the same files.", kind: "text", initial: "", placeholder: "None", mono: true, byRepo: { fitfight: "FitFight/Pods" } },
    { id: "project.setup", section: "projects", project: true, group: "Setup", label: "Setup command", description: "Typed into a Setup terminal when a workspace is made.", kind: "text", initial: "pnpm install", mono: true, byRepo: { bastion: "cargo build", "voice-agent": "uv sync" } },
    { id: "project.setupAuto", section: "projects", project: true, group: "Setup", label: "Run it by itself", description: "Off: the command waits in the Setup tab for you to press Return.", kind: "toggle", initial: false, byRepo: { fitfight: true } },
    { id: "project.rebuildable", section: "projects", project: true, group: "Setup", label: "Rebuildable folders", description: "Left out of copies and backups, since the setup command makes them again.", kind: "text", initial: "node_modules, .next", mono: true, byRepo: { bastion: "target", "voice-agent": ".venv" } },
    { id: "project.run", section: "projects", project: true, group: "Run", label: "Run command", description: "The Run button of a workspace starts it, on the workspace's own port.", kind: "text", initial: "pnpm dev --port $BASTION_PORT", mono: true, byRepo: { bastion: "cargo run", "voice-agent": "uv run agent.py" } },
    { id: "project.archive", section: "projects", project: true, group: "Run", label: "Archive command", description: "Runs before a workspace is archived, to stop what it started.", kind: "text", initial: "", placeholder: "None", mono: true, byRepo: { blend: "docker compose down" } },
    { id: "project.check", section: "projects", project: true, group: "Run", label: "Check command", description: "Runs before a pull request opens. The branch is done when it passes.", kind: "text", initial: "pnpm test", mono: true, byRepo: { bastion: "cargo test", "voice-agent": "uv run pytest" } },
    { id: "project.preview", section: "projects", project: true, group: "Run", label: "Preview path", description: "Run opens the dev server at this path.", kind: "text", initial: "/", mono: true, byRepo: { fitfight: "/fights" } },
    { id: "project.model", section: "projects", project: true, group: "New chats", label: "Model", description: "New chats of this project start with it.", kind: "choice", initial: models[0].id, options: models.map((model) => ({ value: model.id, label: model.name, note: model.agent })) },
    { id: "project.effort", section: "projects", project: true, group: "New chats", label: "Effort", kind: "choice", initial: "Extra high", options: efforts.map((effort) => ({ value: effort, label: effort })), byRepo: { blend: "High" } },
    { id: "project.prompt", section: "projects", project: true, group: "New chats", label: "Project prompt", description: "Added to the start of every chat of this project.", kind: "text", initial: "", placeholder: "None", byRepo: { fitfight: "Use pnpm. Ask before a database migration." } },
    {
        id: "project.done",
        section: "projects",
        project: true,
        group: "Limits",
        label: "When a chat is done",
        description: "What the agent may do with its work. The engine holds it to this, not the prompt.",
        keywords: "merge push pull request review level",
        kind: "choice",
        initial: "you",
        options: [
            { value: "main", label: "Push to main" },
            { value: "ai", label: "PR, AI review" },
            { value: "you", label: "PR, you review" },
            { value: "locked", label: "Locked", note: "Asks before a push" },
        ],
        byRepo: { blend: "ai", pitlane: "main" },
    },
    { id: "project.ask", section: "projects", project: true, group: "Limits", label: "Ask before editing", description: "An agent stops and asks before it changes these paths, at any level.", kind: "text", initial: ".github/workflows, .env*", mono: true, byRepo: { fitfight: ".github/workflows, .env*, supabase/migrations" } },

    // Agents
    { id: "agents.claudePath", section: "agents", group: "Installed", label: "Claude Code program", kind: "text", initial: "/opt/homebrew/bin/claude", mono: true },
    { id: "agents.opencodePath", section: "agents", group: "Installed", label: "OpenCode program", kind: "text", initial: "~/.opencode/bin/opencode", mono: true },
    {
        id: "agents.idleStop",
        section: "agents",
        group: "Processes",
        label: "Stop an idle agent after",
        description: "Its chat resumes where it was at the next message.",
        kind: "choice",
        initial: "30",
        options: [
            { value: "10", label: "10 minutes" },
            { value: "30", label: "30 minutes" },
            { value: "60", label: "1 hour" },
            { value: "never", label: "Never" },
        ],
    },

    // Machines
    { id: "machines.newOn", section: "machines", group: "New workspaces", label: "Run new workspaces on", kind: "choice", initial: "home", options: hostChoices },
    { id: "machines.awake", section: "machines", group: "New workspaces", label: `Keep ${hosts.home.name} awake while agents work`, kind: "toggle", initial: true },
    // The load of each Mac: read often, kept as minutes, and in full around a spike (docs/TODO.md 3.9).
    {
        id: "machines.load.every",
        section: "machines",
        group: "Load history",
        label: "Read the load every",
        description: "The processor, the memory, the disk, the network and the battery of each Mac. A Mac that sleeps is not read.",
        keywords: "metrics sample interval poll ping cpu memory",
        kind: "choice",
        look: "segmented",
        initial: "5",
        options: ["1", "2", "5", "10", "30"].map((value) => ({ value, label: `${value} s` })),
    },
    {
        id: "machines.load.readingsFor",
        section: "machines",
        group: "Load history",
        label: "Keep every reading for",
        description: "The Hour chart and the spike finder read them. After that, each minute keeps its mean and its peak.",
        keywords: "metrics raw retention seconds",
        kind: "choice",
        look: "segmented",
        initial: "1",
        options: [
            { value: "1", label: "1 hour" },
            { value: "6", label: "6 hours" },
            { value: "24", label: "1 day" },
        ],
    },
    {
        id: "machines.load.minutesFor",
        section: "machines",
        group: "Load history",
        label: "Keep minutes for",
        description: "The mean and the peak of each minute. The charts of the Machines page go back this far.",
        keywords: "metrics retention history days",
        kind: "choice",
        look: "segmented",
        initial: "90",
        options: [
            { value: "30", label: "30 days" },
            { value: "90", label: "90 days" },
            { value: "365", label: "1 year" },
            { value: "always", label: "Always" },
        ],
    },
    { id: "machines.load.spikes", section: "machines", group: "Load history", label: "Keep spikes in full", description: "A minute that jumps or swings keeps every reading, with the minute before and the minute after it. A quiet minute keeps only its mean and its peak.", keywords: "outlier anomaly detail variability", kind: "toggle", initial: true },
    {
        id: "machines.load.sensitivity",
        section: "machines",
        group: "Load history",
        label: "What counts as a spike",
        description: "Normal: a reading far from the 10 minutes before it, a minute that swings much more than usual, or the processor above 90%.",
        keywords: "outlier anomaly threshold sensitivity",
        kind: "choice",
        look: "segmented",
        initial: "normal",
        showIf: { id: "machines.load.spikes", is: "true" },
        options: [
            { value: "low", label: "Big jumps" },
            { value: "normal", label: "Normal" },
            { value: "high", label: "Small ones too" },
        ],
    },
];

/**
 * About how much disk the load history takes on each Mac, in megabytes, with these settings. Eight numbers a reading:
 * about 30 bytes a reading and 45 bytes a minute in SQLite. A spike keeps its readings on about 2, 5 or 12% of minutes.
 * With "always", the size of one year.
 */
export function loadHistorySize(get: (id: string) => Value): number {
    const perMinute = 60 / Number(get("machines.load.every"));
    const days = get("machines.load.minutesFor") === "always" ? 365 : Number(get("machines.load.minutesFor"));
    const spiky = get("machines.load.spikes") === true ? { low: 0.02, normal: 0.05, high: 0.12 }[String(get("machines.load.sensitivity"))] ?? 0.05 : 0;
    const bytes = Number(get("machines.load.readingsFor")) * 60 * perMinute * 30 + days * 1440 * (45 + spiky * perMinute * 30);
    return bytes / 1e6;
}

export const settingById = new Map(settings.map((setting) => [setting.id, setting]));

export function initialOf(setting: Setting, repo: string): Value {
    const byRepo = setting.byRepo as Record<string, Value> | undefined;
    return byRepo?.[repo] ?? setting.initial;
}

export function labelOf(setting: Setting, value: Value): string {
    if (setting.kind === "toggle") return onOff(value === true);
    if (setting.kind === "choice") return setting.options.find((option) => option.value === value)?.label ?? String(value);
    if (setting.kind === "color") return String(value).toUpperCase();
    return String(value) || (setting.placeholder ?? "Empty");
}
