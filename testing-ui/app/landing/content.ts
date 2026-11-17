// The landing page's copy and the script of its tour. Every variant shows exactly this: the same words,
// the same beats, the same app. A variant only changes how it looks.
//
// Selectors point into the app (see `find` in tour.tsx). The app carries hooks for them:
//   [data-demo='panel-<id>']   the content of a dock tab        [data-demo='tab-<id>']   the tab itself
//   [data-demo='ws-<id>']      a row of the workspace list      [data-demo='allow']      the Allow button
//   "... ^ .dv-groupview"      the whole group of tabs a panel sits in

import type { Chapter } from "./tour";

export const brand = {
    name: "Pitwall",
    tagline: "Every agent. One window.",
    /** The seed of the pixel mark that stands for the product, drawn like an agent's face. */
    mark: "pitwall",
    primary: "Download for Mac",
    secondary: "Take the tour",
    requirement: "macOS 26 on Apple Silicon",
    nav: [
        { label: "Agents", chapter: "workspaces" },
        { label: "Review", chapter: "review" },
        { label: "Data", chapter: "data" },
        { label: "Dashboard", chapter: "dashboard" },
        { label: "Themes", chapter: "themes" },
    ],
    takeControls: "Try it yourself",
    giveBack: "Back to the tour",
    freeHint: "The app is yours. Click anything. Esc returns to the tour.",
    footer: "Pitwall is built by one person, for people who run more agents than they have screens.",
};

const group = (panel: string) => `[data-demo='panel-${panel}'] ^ .dv-groupview`;
const scoreFight = "web/lib/scoring/score-fight.ts";
const scoreFightTest = "web/lib/scoring/score-fight.test.ts";
const usual = ["chat:tie-rule", "changes", "term:tests"];

export const chapters: Chapter[] = [
    {
        id: "hero",
        nav: "Pitwall",
        title: "Every agent.\nOne window.",
        body: "Pitwall is a Mac app that runs many AI coding agents in parallel, on your own Macs, with a real editor, real terminals and your data one tab away.",
        points: ["Claude Code, Codex and OpenCode, on your own subscriptions", "One git worktree for each workspace", "It runs on a Mac you own and follows you to any screen"],
        screens: 2,
        beats: [
            { at: 0, shot: { workspace: "tie-break", layout: "default", front: usual }, hold: 0.25 },
            // The second beat changes nothing in the app: it is a second place for the camera, so the window can rise and fill the screen.
            { at: 0.7, hold: 0.5 },
        ],
    },
    {
        id: "workspaces",
        nav: "Workspaces",
        title: "Fourteen branches.\nOne glance.",
        body: "Each workspace is a git worktree on its own branch, with its own agent. The list tells you which one works, which one is done, and which one waits for you.",
        points: ["Grouped by status, as on a board", "Lines added and removed, live", "The Mac each one runs on"],
        screens: 3.2,
        beats: [
            { at: 0, focus: group("workspaces"), pad: 28, shot: { workspace: "tie-break", front: usual }, note: "Every workspace, grouped by status" },
            { at: 0.4, cursor: "[data-demo='ws-f1']", shot: { workspace: "f1", front: [] }, note: "A click swaps the whole window" },
            { at: 0.78, cursor: "[data-demo='ws-tie-break']", shot: { workspace: "tie-break", front: usual }, note: "Each one comes back as you left it" },
        ],
    },
    {
        id: "approve",
        nav: "Approvals",
        title: "Nothing runs\nuntil you say {word}",
        word: "Allow",
        body: "When an agent wants to run a command, it asks. Allow it once, always allow it in this folder on this Mac, or deny it. Each Mac keeps its own list.",
        points: ["The exact command, and the Mac it would run on", "Always allow, for one folder on one Mac", "A list you can read and empty in Settings"],
        screens: 3.6,
        beats: [
            { at: 0, focus: "[data-demo='allow']", word: true, hold: 0.42, shot: { workspace: "tie-break", fresh: true, front: usual } },
            { at: 0.42, focus: "[data-demo='approval']", pad: 90, note: "The agent asks before it runs a command" },
            { at: 0.72, focus: "[data-demo='approval']", pad: 190, spot: false, cursor: "[data-demo='allow']", press: true, note: "One click, and it runs on Home Mac" },
        ],
    },
    {
        id: "chat",
        nav: "Chat",
        title: "See what {word} did,\nnot only what it says.",
        word: "the agent",
        wordMark: "tie-rule",
        body: "Every file it read, every search, every edit and every command sits one click under the answer. A file name in the text is a link: it opens the file at the line.",
        points: ["Tool calls folded into one quiet line", "What the agent thought, in a sentence", "File links that open the editor at the line"],
        screens: 3.6,
        beats: [
            // The headline's word is the agent's own face, taken from under its answer in the chat.
            { at: 0, focus: "[data-demo='agent-face']", word: true, hold: 0.42, shot: { workspace: "tie-break", fresh: true, front: usual, tools: [] } },
            { at: 0.26, focus: group("chat:tie-rule"), pad: 0, note: "Each agent has a face, and signs its work" },
            { at: 0.52, focus: "[data-demo='panel-chat:tie-rule']", cursor: "[data-tools='m2-1']", shot: { tools: ["m2-1"] }, note: "Four tool calls, opened" },
            { at: 0.8, cursor: "text=score-fight.ts:15", shot: { file: { path: scoreFight, line: 15 } }, note: "A link in the answer opens the file" },
        ],
    },
    {
        id: "editor",
        nav: "Editor",
        title: "A real editor,\none click from the chat.",
        body: "Syntax colors, tabs, a way back, and cmd-click on a name to go where it is defined. Read the code the agent wrote without leaving the conversation.",
        points: ["Cmd-click opens a definition", "Every open file is a tab beside the chats", "Code colors and fonts are yours to choose"],
        screens: 2.6,
        beats: [
            { at: 0, focus: group(`file:${scoreFight}`), pad: 0, shot: { workspace: "tie-break", front: usual, file: { path: scoreFight, line: 15 } } },
            { at: 0.55, focus: `[data-demo='panel-file:${scoreFight}']`, pad: 0, note: "The line the agent named, lit" },
        ],
    },
    {
        id: "review",
        nav: "Review",
        title: "Read all {word}\nbefore you merge.",
        word: "Changes 3",
        body: "The diff of the branch, the checks of the pull request and a search through every file sit beside the chat. Click a line of the diff and the editor opens there.",
        points: ["The diff, colored like the editor", "Checks, as they pass or fail", "Search in all files, with cmd-shift-F"],
        screens: 4,
        beats: [
            { at: 0, focus: "[data-demo='tab-changes'] ^ .dv-tab", word: true, hold: 0.4, shot: { workspace: "tie-break", front: ["chat:tie-rule", "term:tests", "changes"], change: scoreFight } },
            { at: 0.28, focus: group("changes"), pad: 20, note: "The diff of the branch" },
            { at: 0.48, cursor: "text^=score-fight.test.ts", shot: { change: scoreFightTest }, note: "Each file, with its lines added and removed" },
            { at: 0.68, cursor: "[data-demo='tab-checks']", shot: { front: ["chat:tie-rule", "term:tests", "checks"] }, note: "The checks of the pull request" },
            { at: 0.86, cursor: "[data-demo='tab-search']", shot: { front: ["chat:tie-rule", "term:tests", "search"], search: "tiedWith" }, note: "Search in every file of the branch" },
        ],
    },
    {
        id: "machines",
        nav: "Machines",
        title: "Your Macs\nare the cloud.",
        body: "Agents, builds and tests run on a Mac you own, the one that stays awake at home. This laptop is only a screen: close it and nothing stops. Every terminal says which Mac it is on.",
        points: ["A terminal on any of your Macs, side by side", "Close the laptop: the agents keep working", "Each Mac keeps its own allow list"],
        screens: 4,
        beats: [
            { at: 0, focus: group("term:tests"), pad: 24, shot: { workspace: "tie-break", layout: "default", front: usual }, note: "The tests run on Home Mac" },
            { at: 0.27, cursor: "[data-demo='tab-term:zsh']", shot: { front: ["chat:tie-rule", "changes", "term:zsh"] }, note: "A shell on This Mac, in the next tab" },
            { at: 0.52, focus: "[aria-label='Settings']", pad: 36, spot: false, cursor: "[aria-label^='Settings (']", shot: { settings: "machines" }, note: "Every Mac, its link and its engine" },
            { at: 0.78, focus: "[data-demo='machines-list']", pad: 28, spot: false, cursor: "[aria-label='Dashboard']", shot: { settings: undefined, dashboard: "machines", maximize: "dashboard" }, note: "The Mac list: what runs on each, and its load" },
        ],
    },
    {
        id: "dock",
        nav: "Layout",
        title: "Every panel is a tab.\nPut it anywhere.",
        body: "Chats, files, the diff, checks, search and each terminal are tabs, as in VS Code. Drag one onto another to join it, onto an edge to split, or double-click it to give it the whole window.",
        points: ["Drag any tab anywhere", "Double-click a tab: it takes the whole window", "Each workspace keeps its own arrangement"],
        screens: 3,
        beats: [
            { at: 0, shot: { workspace: "tie-break", layout: "default", front: usual } },
            { at: 0.36, cursor: "[data-demo='tab-chat:tie-rule']", shot: { maximize: "chat:tie-rule" }, note: "A double click: the chat takes the window" },
            { at: 0.78, cursor: "[data-demo='tab-chat:tie-rule']", shot: { maximize: undefined }, note: "Again, and everything is back" },
        ],
    },
    {
        id: "palette",
        nav: "Command bar",
        title: "Everything is\none {word} away.",
        word: "⌘P",
        body: "One bar finds a file, runs a command, changes any setting, jumps to a line or to a symbol. The same bar, and the same keys, as VS Code.",
        points: ["Type a name: a file", "Type > for a command or a setting", "Type @ for a symbol, : for a line"],
        screens: 3.6,
        beats: [
            { at: 0, focus: "[data-demo='command-center'] kbd", word: true, hold: 0.42, shot: { workspace: "tie-break", front: usual } },
            { at: 0.34, cursor: "[data-demo='command-center']", shot: { palette: "" }, type: { into: "[role='dialog'] input", text: "standings" }, note: "A few letters find a file" },
            { at: 0.7, shot: { palette: "" }, type: { into: "[role='dialog'] input", text: ">font" }, note: "Then > changes any setting" },
        ],
    },
    {
        id: "data",
        nav: "Data",
        title: "Your data,\none tab away.",
        body: "Pitwall reads the .env files, the compose file and the ORM config of a workspace and finds what it talks to. Each connection is tagged Local, Remote or Production, and only Local lets you edit.",
        points: ["Postgres, Redis, buckets, queues, documents, vectors, a warehouse", "Found in your project, no setup", "Production is read-only, and framed in red"],
        screens: 3.2,
        beats: [
            { at: 0, cursor: "[aria-label^='Data,']", shot: { workspace: "tie-break", layout: "default", data: "home", maximize: "data:home" }, note: "Every connection the workspace uses" },
            { at: 0.55, shot: { data: "sql-rows", maximize: "data:sql-rows" }, note: "Rows, with filters and edits that wait for cmd-S" },
        ],
    },
    {
        id: "structure",
        nav: "Structure",
        title: "Every index.\nEvery check.\nEvery key.",
        body: "Open a table and see what it is made of: columns with their types and defaults, keys, indexes with their size and how often they are used, check constraints, triggers, row level security, and where the code touches it.",
        points: ["Indexes, with their size and their use", "Checks, triggers and policies in plain words", "The places in your code that read the table"],
        screens: 3.6,
        beats: [
            { at: 0, shot: { workspace: "tie-break", data: "sql-structure", maximize: "data:sql-structure" }, note: "The columns of fights" },
            { at: 0.3, cursor: "text^=Indexes", press: true, note: "Its indexes" },
            { at: 0.55, cursor: "text^=Checks", press: true, note: "Its checks" },
            { at: 0.8, cursor: "text^=Policies", press: true, note: "Who may read a row" },
        ],
    },
    {
        id: "stores",
        nav: "Stores",
        title: "Redis, queues, buckets,\nvectors. Same window.",
        body: "Keys with their type and time to live, queues with their jobs, buckets as folders with previews, documents and their shape, a map of twenty thousand vectors. And one button on everything: Send to agent.",
        points: ["A SQL console that completes your tables", "Files previewed in place", "Send any row, key or file to the agent"],
        screens: 4,
        beats: [
            { at: 0, shot: { workspace: "tie-break", data: "redis-keys", maximize: "data:redis-keys" }, note: "Redis keys, with their time to live" },
            { at: 0.27, shot: { data: "queues", maximize: "data:queues" }, note: "Queues and their jobs" },
            { at: 0.52, shot: { data: "bucket", maximize: "data:bucket" }, note: "A bucket, as folders" },
            { at: 0.77, shot: { data: "vectors-map", maximize: "data:vectors-map" }, note: "Twenty thousand vectors on a map" },
        ],
    },
    {
        id: "dashboard",
        nav: "Dashboard",
        title: "One wall\nfor all of it.",
        body: "The Dashboard is every workspace, agent and Mac on one page: what runs now, what it costs, what waits for you. Chief, the main agent, keeps it fresh.",
        points: ["Every agent, live, with its steps and its tools", "Needs you: each decision from every workspace", "What the day costs, as it is spent"],
        screens: 4,
        block: "fleet",
        beats: [
            { at: 0, cursor: "[aria-label='Dashboard']", shot: { workspace: "tie-break", layout: "default", dashboard: "overview", maximize: "dashboard" }, note: "Everything that happens, now" },
            { at: 0.3, cursor: "[data-demo='dash-nav-agents']", shot: { dashboard: "agents" }, note: "Each agent, its steps and its tools" },
            { at: 0.55, cursor: "[data-demo='dash-nav-needs-you']", shot: { dashboard: "needs-you" }, note: "Every decision that waits for you" },
            { at: 0.8, focus: "[data-demo='needs-you-ask']", pad: 120, spot: false, cursor: "text^=Allow once", press: true, note: "Answer here: the agent goes on" },
        ],
    },
    {
        id: "fleet",
        nav: "Tools and habits",
        title: "Tools on every Mac.\nHabits every week.\nA memory of you.",
        body: "See which Mac has which tool and make one match another. Give agents habits that run by themselves. Watch what each account has left. And keep one memory of your rules that every agent can search.",
        points: ["Tools and MCP servers, for each Mac and each agent", "Habits: agents that run every week", "Usage across accounts, and a switch at the limit"],
        screens: 4,
        block: "usage",
        beats: [
            { at: 0, cursor: "[data-demo='dash-nav-tools']", shot: { workspace: "tie-break", dashboard: "tools", maximize: "dashboard" }, note: "Which Mac has which tool" },
            { at: 0.27, cursor: "[data-demo='dash-nav-habits']", shot: { dashboard: "habits" }, note: "Agents that run by themselves" },
            { at: 0.52, cursor: "[data-demo='dash-nav-usage']", shot: { dashboard: "usage" }, note: "What each account has left" },
            { at: 0.77, cursor: "[data-demo='dash-nav-memory']", shot: { dashboard: "memory" }, note: "What the agents know about you" },
        ],
    },
    {
        id: "themes",
        nav: "Themes",
        title: "Make it yours.",
        body: "Twenty-one themes change the colors, the corners and the type of the whole app, live. Code colors, fonts and sizes are settings too. This page wears the theme you pick: try one.",
        points: ["Twenty-one themes", "Seven sets of code colors", "Every size and font is a setting"],
        screens: 3,
        beats: [
            { at: 0, shot: { workspace: "tie-break", layout: "default", front: usual } },
            { at: 0.5, focus: "[aria-label='Settings']", pad: 36, spot: false, cursor: "[aria-label^='Settings (']", shot: { settings: "appearance" }, note: "Appearance, in Settings" },
        ],
    },
    {
        id: "finale",
        nav: "Download",
        title: "Start your first agent\ntonight.",
        body: "Pitwall is a native Mac app for Apple Silicon. Your agents, your Macs, your subscriptions.",
        screens: 2,
        beats: [{ at: 0, shot: { workspace: "tie-break", front: usual } }],
    },
];
