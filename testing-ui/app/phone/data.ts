// The phone's fake world. The same workspaces, chat and terminal as the iPhone app's sample
// (apple/PhoneApp/Sources/PitwallPhoneUI/SamplePhoneData.swift), with what the app lacks today:
// more chats, tool steps, changed files, the Dashboard's numbers and archived workspaces.
// Every design of /phone shows exactly this. Nothing is random.

export type MachineId = "home" | "work";
export type Machine = { id: MachineId; name: string; short: string; color: string; online: boolean; cpu: number; memory: number; agents: number };

export const machines: Record<MachineId, Machine> = {
    home: { id: "home", name: "Home Mac", short: "Home", color: "#4ade80", online: true, cpu: 34, memory: 61, agents: 3 },
    work: { id: "work", name: "Work Mac", short: "Work", color: "#f59e0b", online: true, cpu: 12, memory: 44, agents: 2 },
};

/** What the agent of a chat or a workspace does. The order is the order of urgency. */
export type AgentState = "needs-you" | "failed" | "working" | "unread" | "idle";
export const stateOrder: AgentState[] = ["needs-you", "failed", "working", "unread", "idle"];
export const stateLabel: Record<AgentState, string> = { "needs-you": "Needs you", failed: "Failed", working: "Working", unread: "Unread", idle: "Idle" };
export const stateColor: Record<AgentState, string> = { "needs-you": "#f5894d", failed: "#f0766b", working: "#f0b545", unread: "#6ea8ff", idle: "#6c6c73" };

export type Group = "in-progress" | "in-review" | "done";
export const groups: { id: Group; label: string }[] = [
    { id: "in-progress", label: "In progress" },
    { id: "in-review", label: "In review" },
    { id: "done", label: "Done" },
];

export type Project = { id: string; name: string; repo: string; color: string; letter: string };
export const projects: Project[] = [
    { id: "fitfight", name: "FitFight", repo: "marclamy/fitfight", color: "#ef4444", letter: "F" },
    { id: "pitwall", name: "Pitwall", repo: "marclamy/ide", color: "#a78bfa", letter: "P" },
    { id: "blend", name: "Blend", repo: "tryblend/blend", color: "#38bdf8", letter: "B" },
    { id: "f1", name: "F1 Live", repo: "marclamy/f1-live", color: "#f97316", letter: "1" },
    { id: "glossary", name: "Glossary", repo: "marclamy/glossary", color: "#22c55e", letter: "G" },
];
export const projectById = Object.fromEntries(projects.map((p) => [p.id, p])) as Record<string, Project>;

/**
 * Where a workspace is on its way to main (PitwallKit `PWWorkspaceStage`). The phone shows it as a chip, and the
 * next step as one button: Create PR when the work is ready, Merge when the PR is ready.
 */
export type Stage = "building" | "ready-for-pr" | "in-review" | "ready-to-merge" | "merged";
export const stageLabel: Record<Stage, string> = { building: "Building", "ready-for-pr": "Ready for PR", "in-review": "In review", "ready-to-merge": "Ready to merge", merged: "Merged" };
export const stageOrder: Stage[] = ["building", "ready-for-pr", "in-review", "ready-to-merge", "merged"];

export type Chat = { id: string; title: string; state: AgentState; model: string; effort: string; preview: string; age: string };

export type Workspace = {
    id: string;
    name: string;
    branch: string;
    project: string;
    group: Group;
    /** The most urgent state of its chats. */
    state: AgentState;
    /** What happens, in one line. */
    detail: string;
    age: string;
    ageMinutes: number;
    added: number;
    removed: number;
    machine: MachineId;
    pinned?: boolean;
    archived?: boolean;
    pr?: number;
    checks?: "passing" | "failing" | "running";
    stage: Stage;
    /** In review: what the review says, when it has said something. */
    review?: string;
    chats: Chat[];
};

const chat = (id: string, title: string, state: AgentState, preview: string, age: string, model = "Opus 5.5", effort = "High"): Chat => ({ id, title, state, model, effort, preview, age });

export const workspaces: Workspace[] = [
    {
        id: "ws-tie", stage: "building", name: "Standings tie-break", branch: "bern/standings-tie-break", project: "fitfight", group: "in-progress", state: "needs-you",
        detail: "Wants to run a command", age: "now", ageMinutes: 0, added: 32, removed: 4, machine: "home", pinned: true, checks: "passing",
        chats: [
            chat("c-rule", "Tie-break rule", "needs-you", "Wants to run npm run dev -- --port 3000", "now", "Opus 5.5", "Extra high"),
            chat("c-review", "Review before merge", "working", "Reading route.ts", "1m"),
            chat("c-badge", "Tie badge copy", "idle", "“Tied” fits on the smallest phone.", "40m", "Sonnet 5.5", "Medium"),
        ],
    },
    {
        id: "ws-scaleway", stage: "building", name: "Scaleway auto scaling database", branch: "bern/scaleway-autoscale", project: "blend", group: "in-progress", state: "failed",
        detail: "Stopped: the usage limit is reached", age: "22m", ageMinutes: 22, added: 4130, removed: 218, machine: "home", checks: "failing",
        chats: [chat("c-scale", "Autoscale policy", "failed", "Stopped: the usage limit is reached", "22m")],
    },
    {
        id: "ws-ide", stage: "building", name: "IDE rebuild", branch: "bern/ide-rebuild", project: "pitwall", group: "in-progress", state: "working",
        detail: "Running the scoring tests", age: "2m", ageMinutes: 2, added: 418, removed: 96, machine: "home", pinned: true, checks: "running",
        chats: [
            chat("c-ide-tests", "Scoring tests", "working", "Running the scoring tests", "2m"),
            chat("c-ide-dock", "Dock layout", "unread", "The panels keep their size after a reload.", "18m"),
        ],
    },
    {
        id: "ws-strava", stage: "building", name: "Strava TOS workaround", branch: "bern/strava-tos", project: "fitfight", group: "in-progress", state: "working",
        detail: "Reading the terms for the sync", age: "3m", ageMinutes: 3, added: 12, removed: 0, machine: "work",
        chats: [chat("c-strava", "Terms of service", "working", "Reading the terms for the sync", "3m", "Fable 5.2", "High")],
    },
    {
        id: "ws-voice", stage: "building", name: "Voice agent call architecture", branch: "bern/voice-agent-call-architecture", project: "blend", group: "in-progress", state: "unread",
        detail: "I compared three ways to route the call audio.", age: "14m", ageMinutes: 14, added: 0, removed: 0, machine: "work",
        chats: [chat("c-voice", "Call routing", "unread", "I compared three ways to route the call audio.", "14m")],
    },
    {
        id: "ws-images", stage: "ready-for-pr", name: "Group image sizes", branch: "bern/group-image-sizes", project: "fitfight", group: "in-progress", state: "idle",
        detail: "Resized the group images to three widths.", age: "4h", ageMinutes: 240, added: 57, removed: 9, machine: "home",
        chats: [chat("c-images", "Image widths", "idle", "Resized the group images to three widths.", "4h", "Sonnet 5.5", "Medium")],
    },
    {
        id: "ws-admin", stage: "ready-to-merge", name: "Admin charts", branch: "bern/admin-charts", project: "fitfight", group: "in-review", state: "unread",
        detail: "The three charts are done. I kept the colors of the app.", age: "1h", ageMinutes: 60, added: 412, removed: 18, machine: "work", pr: 214, checks: "passing",
        chats: [chat("c-admin", "Charts", "unread", "The three charts are done. I kept the colors of the app.", "1h")],
    },
    {
        id: "ws-f1", stage: "in-review", review: "Second agent: one note on the polling interval.", name: "F1 realtime dashboard", branch: "bern/f1-realtime", project: "f1", group: "in-review", state: "idle",
        detail: "The lap times refresh every second now.", age: "5h", ageMinutes: 300, added: 305, removed: 41, machine: "home", pr: 31, checks: "running",
        chats: [chat("c-f1", "Live laps", "idle", "The lap times refresh every second now.", "5h")],
    },
    {
        id: "ws-glossary", stage: "merged", name: "Police Nationale glossary", branch: "amman-v2/glossary", project: "glossary", group: "done", state: "idle",
        detail: "Added 212 terms with their French and English forms.", age: "1d", ageMinutes: 1440, added: 1840, removed: 12, machine: "home", pr: 12,
        chats: [chat("c-glossary", "Terms", "idle", "Added 212 terms with their French and English forms.", "1d")],
    },
    {
        id: "ws-cap", stage: "merged", name: "50+ people challenge", branch: "bern/remove-member-cap", project: "fitfight", group: "done", state: "idle",
        detail: "The member cap is gone and the tests agree.", age: "2d", ageMinutes: 2880, added: 24, removed: 61, machine: "home", pr: 208,
        chats: [chat("c-cap", "Member cap", "idle", "The member cap is gone and the tests agree.", "2d")],
    },
    {
        id: "ws-blend", stage: "merged", name: "Blend replacement", branch: "bern/blend-replacement", project: "blend", group: "done", state: "idle",
        detail: "Swapped the blend for the plain average and removed the old helper.", age: "3d", ageMinutes: 4320, added: 86, removed: 140, machine: "home", pr: 77,
        chats: [chat("c-blend", "Plain average", "idle", "Swapped the blend for the plain average.", "3d")],
    },
    {
        id: "ws-onboard", stage: "merged", name: "Onboarding copy", branch: "bern/onboarding-copy", project: "fitfight", group: "done", state: "idle", archived: true,
        detail: "Shorter first screen, one button.", age: "6d", ageMinutes: 8640, added: 40, removed: 72, machine: "work", pr: 199,
        chats: [chat("c-onboard", "First screen", "idle", "Shorter first screen, one button.", "6d")],
    },
    {
        id: "ws-push", stage: "merged", name: "Push sound", branch: "bern/push-sound", project: "pitwall", group: "done", state: "idle", archived: true,
        detail: "A softer sound for an approval.", age: "9d", ageMinutes: 12960, added: 8, removed: 3, machine: "home",
        chats: [chat("c-push", "Sound", "idle", "A softer sound for an approval.", "9d")],
    },
];

// The chat -----------------------------------------------------------------------------------------------------------

export type ToolKind = "read" | "edit" | "bash" | "search" | "web" | "agent";
export type ToolStep = { id: string; kind: ToolKind; title: string; target?: string; added?: number; removed?: number; output?: string[]; status: "done" | "running" | "failed" };
export type ChangedFile = { path: string; added: number; removed: number; status: "modified" | "added" | "deleted" };
export type Approval = { id: string; title: string; detail: string; command: string; machine: MachineId; status: "waiting" | "allowed" | "denied" };

/**
 * One block of a chat. Text holds three marks, which `parseRich` reads:
 * `code`, **bold** and [[file.ts:15]] for a link to a file at a line.
 */
export type Block =
    | { kind: "user"; id: string; text: string; time: string }
    | { kind: "agent"; id: string; text: string }
    | { kind: "list"; id: string; items: string[] }
    | { kind: "tools"; id: string; summary: string; took: string; steps: ToolStep[] }
    | { kind: "changes"; id: string; files: ChangedFile[] }
    | { kind: "turn"; id: string; model: string; time: string; took: string }
    | { kind: "approval"; id: string; approval: Approval }
    | { kind: "thinking"; id: string; text: string };

export const tieBreakChat: Block[] = [
    { kind: "user", id: "u1", time: "2:12 PM", text: "Two people with the same score show as #1 and #2. They should both be #1." },
    {
        kind: "tools", id: "t1", summary: "Read 3 files, edited 2, ran the tests", took: "41s",
        steps: [
            { id: "s1", kind: "search", title: "Searched", target: "competitionRank", output: ["web/lib/scoring/score-fight.ts:15", "web/app/api/standings/route.ts:19"], status: "done" },
            { id: "s2", kind: "read", title: "Read", target: "score-fight.ts", status: "done" },
            { id: "s3", kind: "read", title: "Read", target: "route.ts", status: "done" },
            { id: "s4", kind: "edit", title: "Edited", target: "score-fight.ts", added: 18, removed: 4, status: "done" },
            { id: "s5", kind: "edit", title: "Edited", target: "route.ts", added: 3, removed: 0, status: "done" },
            { id: "s6", kind: "bash", title: "Ran", target: "npm test -- scoring", output: ["✓ ranks ties together (4 ms)", "✓ next rank skips the tie (2 ms)", "Tests: 42 passed, 42 total"], status: "done" },
        ],
    },
    { kind: "agent", id: "a1", text: "Fixed. `competitionRank` in [[score-fight.ts:15]] now counts only the people above you, then adds one. Two people at 9,000 are both **#1**, and the next person is **#3**." },
    {
        kind: "list", id: "l1",
        items: [
            "Ties now sort by user id, so the order never jumps between refreshes.",
            "Each row has a new `tiedWith` count. The standings route sends it as `tied` in [[route.ts:19]].",
            "2 new tests in [[score-fight.test.ts:5]].",
        ],
    },
    {
        kind: "changes", id: "d1",
        files: [
            { path: "web/lib/scoring/score-fight.ts", added: 18, removed: 4, status: "modified" },
            { path: "web/app/api/standings/route.ts", added: 3, removed: 0, status: "modified" },
            { path: "web/lib/scoring/score-fight.test.ts", added: 11, removed: 0, status: "added" },
        ],
    },
    { kind: "turn", id: "e1", model: "Opus 5.5", time: "2:15 PM", took: "48s" },
    { kind: "user", id: "u2", time: "2:21 PM", text: "Nice. Start the dev server so I can check the fight page on my phone." },
    { kind: "agent", id: "a2", text: "I want to start the web app on Home Mac. You can open it at `http://home-mac:3000` from your phone." },
    {
        kind: "approval", id: "p1",
        approval: { id: "ap-1", title: "Run a command", detail: "Starts the web app on port 3000.", command: "npm run dev -- --port 3000", machine: "home", status: "waiting" },
    },
];

/** A short chat for every other chat, so each one opens on something real. */
export function chatBlocks(chatId: string): Block[] {
    if (chatId === "c-rule") return tieBreakChat;
    const found = workspaces.flatMap((w) => w.chats.map((c) => ({ w, c }))).find(({ c }) => c.id === chatId);
    if (!found) return [];
    const { w, c } = found;
    const blocks: Block[] = [
        { kind: "user", id: `${chatId}-u`, time: "1:02 PM", text: `Take a look at ${w.name.toLowerCase()} and tell me what you find.` },
        {
            kind: "tools", id: `${chatId}-t`, summary: "Read 4 files, searched the code", took: "18s",
            steps: [
                { id: "a", kind: "search", title: "Searched", target: w.branch.split("/")[1] ?? w.branch, status: "done" },
                { id: "b", kind: "read", title: "Read", target: "README.md", status: "done" },
                { id: "c", kind: "read", title: "Read", target: "package.json", status: "done" },
            ],
        },
    ];
    if (c.state === "failed") {
        blocks.push({ kind: "agent", id: `${chatId}-a`, text: "I set the pool to grow from 2 to 8 nodes when the CPU stays over 70% for 5 minutes." });
        blocks.push({ kind: "agent", id: `${chatId}-f`, text: "**Stopped:** the usage limit of Claude account b is reached. It resets at 4:10 AM, or switch this chat to account a." });
    } else if (c.state === "working") {
        blocks.push({ kind: "agent", id: `${chatId}-a`, text: c.preview + "…" });
        blocks.push({ kind: "thinking", id: `${chatId}-w`, text: c.preview });
    } else {
        blocks.push({ kind: "agent", id: `${chatId}-a`, text: c.preview });
        blocks.push({ kind: "turn", id: `${chatId}-e`, model: c.model, time: "1:04 PM", took: "1m 12s" });
    }
    return blocks;
}

// The composer -------------------------------------------------------------------------------------------------------

export const models = [
    { id: "opus-5.5", name: "Opus 5.5", note: "The best for hard work" },
    { id: "sonnet-5.5", name: "Sonnet 5.5", note: "Fast and good" },
    { id: "haiku-5.5", name: "Haiku 5.5", note: "The fastest" },
    { id: "fable-5.2", name: "Fable 5.2", note: "Long tasks" },
];
export const efforts = ["Low", "Medium", "High", "Extra high", "Max"];

/** What the owner can ask for in one tap, in a chat that waits. */
export const quickReplies = ["Looks good, merge it", "Run the tests", "Open a PR", "Explain the change"];

// The terminal -------------------------------------------------------------------------------------------------------

export const terminalTabs = [
    { id: "tests", title: "tests", machine: "home" as MachineId },
    { id: "zsh", title: "zsh", machine: "work" as MachineId },
];
export const terminalLines: { text: string; tone?: "mute" | "add" | "del" | "amber" | "blue" }[] = [
    { text: "~/fitfight standings-tie-break $ npm test -- scoring", tone: "mute" },
    { text: "" },
    { text: "> fitfight@2.4.0 test", tone: "mute" },
    { text: "> vitest run scoring", tone: "mute" },
    { text: "" },
    { text: " ✓ web/lib/scoring/score-fight.test.ts (12 tests) 31ms", tone: "add" },
    { text: " ✓ web/lib/scoring/streak.test.ts (9 tests) 12ms", tone: "add" },
    { text: " ✓ web/app/api/standings/route.test.ts (21 tests) 88ms", tone: "add" },
    { text: "" },
    { text: " Test Files  3 passed (3)", tone: "add" },
    { text: "      Tests  42 passed (42)", tone: "add" },
    { text: "   Duration  1.24s", tone: "mute" },
    { text: "" },
    { text: "~/fitfight standings-tie-break $ ", tone: "mute" },
];
export const terminalKeys = ["esc", "tab", "ctrl", "↑", "↓", "←", "→"];

// The Dashboard ------------------------------------------------------------------------------------------------------

export const account = { name: "Claude account b", org: "Personal", plan: "Max 20x", fiveHour: 21, week: 38, fable: 12, fiveHourReset: "4:10 AM", weekReset: "Friday" };
export const accounts = [
    account,
    { name: "Claude account a", org: "Work", plan: "Max 20x", fiveHour: 4, week: 17, fable: 3, fiveHourReset: "5:40 AM", weekReset: "Thursday" },
];
export const today = { cost: 14.82, costChange: -12, tokens: "3.1M", merged: 2, linesAdded: 1204, linesRemoved: 391, agentMinutes: 214 };
/** Agent calls per hour, the last 24 hours, oldest first. */
export const activity = [2, 1, 0, 0, 0, 0, 1, 3, 8, 14, 18, 11, 9, 16, 22, 19, 24, 17, 12, 15, 21, 26, 18, 9];
export type FeedEvent = { id: string; workspace: string; kind: "needs" | "failed" | "done" | "merged" | "started"; title: string; at: string };
export const feed: FeedEvent[] = [
    { id: "f1", workspace: "ws-tie", kind: "needs", title: "Wants to run npm run dev", at: "now" },
    { id: "f2", workspace: "ws-ide", kind: "started", title: "Started the scoring tests", at: "2m" },
    { id: "f3", workspace: "ws-voice", kind: "done", title: "Compared three ways to route the call audio", at: "14m" },
    { id: "f4", workspace: "ws-scaleway", kind: "failed", title: "Stopped at the usage limit", at: "22m" },
    { id: "f5", workspace: "ws-admin", kind: "done", title: "Finished the three charts", at: "1h" },
    { id: "f6", workspace: "ws-glossary", kind: "merged", title: "PR #12 merged", at: "1d" },
];

// Text ---------------------------------------------------------------------------------------------------------------

export type Span = { type: "text" | "code" | "bold" | "file"; value: string };

/** Splits a text into plain, `code`, **bold** and [[file:line]] pieces. */
export function parseRich(text: string): Span[] {
    const spans: Span[] = [];
    const re = /`([^`]+)`|\*\*([^*]+)\*\*|\[\[([^\]]+)\]\]/g;
    let last = 0;
    for (let m = re.exec(text); m; m = re.exec(text)) {
        if (m.index > last) spans.push({ type: "text", value: text.slice(last, m.index) });
        if (m[1]) spans.push({ type: "code", value: m[1] });
        else if (m[2]) spans.push({ type: "bold", value: m[2] });
        else if (m[3]) spans.push({ type: "file", value: m[3] });
        last = re.lastIndex;
    }
    if (last < text.length) spans.push({ type: "text", value: text.slice(last) });
    return spans;
}

export const count = (n: number) => (n > 999 ? `${(n / 1000).toFixed(n >= 10000 ? 0 : 1).replace(/\.0$/, "")}k` : String(n));

// Ideas, talks, X posts and asks (the Ideas part of the app on develop: SamplePhoneData.swift, PhoneIdeasSample) ----

export type IdeaSource = "voice" | "typed" | "shared";
export type Idea = { id: string; title: string; body: string; summary: string; source: IdeaSource; age: string; day: "Today" | "Yesterday" | "Earlier"; pending?: boolean; talk?: string; photos?: number; link?: string };
export const ideas: Idea[] = [
    { id: "i-brief", title: "Morning brief read out at 8", body: "What finished overnight.\nWhat needs me first.\nWhat failed, and why.", summary: "Bastion reads a two-minute brief at 8: what the agents finished overnight, what needs you, what failed.", source: "voice", age: "4m", day: "Today", pending: true },
    { id: "i-leagues", title: "Weekly leagues in FitFight", body: "Leagues of eight, matched by level.\nThey reset every Monday: the top two go up, the bottom two go down.\nA new member can win in the first week.\nLeagues fill across gyms when a gym is small.", summary: "Small weekly leagues, matched by level, so a new member wins early and comes back. Promotion and relegation every Monday.", source: "voice", age: "38m", day: "Today", talk: "t-leagues" },
    { id: "i-seat", title: "Price per seat, not per agent", body: "Teams think in seats.\nAgents are our cost, up to a fair use line.", summary: "One price per seat. Agent usage is included up to a fair use line, so nobody counts agents before starting one.", source: "voice", age: "2h", day: "Today", talk: "t-pricing" },
    { id: "i-pair", title: "Pair the phone in the first minute", body: "Show the pairing code on the first launch of the Mac app, before any setup.", summary: "", source: "typed", age: "5h", day: "Today" },
    { id: "i-tv", title: "League table on the gym TV", body: "Show this week's league on the screen by the front desk.\nMembers see their name move up during the class.\nA QR code under the table joins the league.", summary: "", source: "typed", age: "6h", day: "Today", photos: 3, link: "x.com/fitfight/status/1859302214567890123" },
    { id: "i-pit", title: "Pit stop window on the F1 dashboard", body: "", summary: "Predict the next stop from tyre age and the gaps, and draw the window as a band on the lap chart.", source: "voice", age: "20h", day: "Yesterday", talk: "t-pit" },
    { id: "i-share", title: "Share sheet straight into Ideas", body: "A post or a link from any app, one line of comment, saved.", summary: "", source: "typed", age: "1d", day: "Yesterday" },
    { id: "i-lock", title: "Approve from the lock screen", body: "", summary: "A long press on the notification shows the command with Allow and Deny. No need to open the app.", source: "voice", age: "1d", day: "Yesterday", talk: "t-lock" },
    { id: "i-podcast", title: "Night shift report as a podcast", body: "", summary: "Five minutes of audio at 7, made from the night's pull requests, for the drive to work.", source: "voice", age: "3d", day: "Earlier" },
    { id: "i-cards", title: "Glossary terms as flash cards", body: "", summary: "Reuse the 212 terms of the Police Nationale glossary for a review mode with spaced repetition.", source: "voice", age: "4d", day: "Earlier" },
];

export type Talk = { id: string; title: string; when: string; length: string; ideas: number; summary: string; lines: { who: "you" | "bastion"; text: string }[] };
export const talks: Talk[] = [
    {
        id: "t-leagues", title: "Weekly leagues in FitFight", when: "Saturday 21 November at 15:50", length: "13 min", ideas: 1,
        summary: "New FitFight members leave after their first week. Small weekly leagues by level, with promotion and relegation every Monday, give them a race they can win.",
        lines: [
            { who: "you", text: "Okay, FitFight. People join, see they're ranked three hundred and fortieth, and never come back." },
            { who: "bastion", text: "So the problem is the first week. What would make a new member feel they can win?" },
            { who: "you", text: "Small groups. Like eight people at the same level." },
            { who: "bastion", text: "Leagues, then. Do they reset every week or every month?" },
            { who: "you", text: "Every week. Monday morning. Top two go up, bottom two go down." },
            { who: "bastion", text: "That loop works for Duolingo. The risk is empty leagues in small gyms. How many active members does a gym have?" },
            { who: "you", text: "Thirty, forty. Fine, we fill leagues across gyms then." },
            { who: "bastion", text: "Saved." },
        ],
    },
    {
        id: "t-pricing", title: "Pricing per seat", when: "Friday 20 November at 21:05", length: "30 min", ideas: 1,
        summary: "Settled on one price per seat, with agent usage included up to a fair use line written in the terms.",
        lines: [
            { who: "you", text: "I keep going back and forth on pricing. Per agent feels fair but it scares people." },
            { who: "bastion", text: "What does a team count when it buys? Agents, or the people who use them?" },
            { who: "you", text: "People. Nobody knows how many agents they'll run in a month." },
            { who: "bastion", text: "Then a price per agent makes them count before they start one. That's the opposite of what you want." },
        ],
    },
    { id: "t-pit", title: "Pit stop window", when: "Friday 20 November at 20:40", length: "14 min", ideas: 1, summary: "A band on the lap chart that shows when each driver is likely to stop, from tyre age and the gaps around him.", lines: [{ who: "you", text: "What if the dashboard guessed the next pit stop?" }] },
];

export type XPost = { id: string; name: string; handle: string; verified: boolean; text: string; age: string; folder?: string; media?: "video" | "photos"; avatar: string };
export const xPosts: XPost[] = [
    { id: "x-sam", name: "Sam Rivera", handle: "samrivera", verified: true, text: "Claude Code hooks can stop a git push before it happens.\n12 lines in settings.json, and no agent of ours has force-pushed since.", age: "3h", folder: "Agents", avatar: "#6d8cff" },
    { id: "x-lena", name: "Lena Ortiz", handle: "lenaortiz_dev", verified: true, text: "We stopped merging what one agent wrote alone.\nA second agent, with no memory of the first, reads the diff and says what it would reject. It caught 9 of our last 30 bad merges.", age: "5h", folder: "Agents", media: "video", avatar: "#e07a5f" },
    { id: "x-jonas", name: "Jonas Weber", handle: "jonasweber", verified: false, text: "Any OpenAPI file into an MCP server, in one command.\nEvery route becomes a tool, with its schema and its errors.", age: "23h", folder: "Tools", avatar: "#43aa8b" },
];

/** A Build it: an idea or a post sent to an agent, and what it became. */
export type Ask = { id: string; title: string; from: "x" | "idea"; project: string; agent: string; device: string; note?: string; age: string; state: "starting" | "started" | "failed"; workspace?: string; problem?: string };
export const asks: Ask[] = [
    { id: "a1", title: "@samrivera: Claude Code hooks can stop a git push before it happens.", from: "x", project: "pitwall", agent: "Claude Code", device: "iPhone", note: "The same hook for our agents: no force-push, ever.", age: "1m", state: "starting" },
    { id: "a2", title: "@lenaortiz_dev: We stopped merging what one agent wrote alone.", from: "x", project: "pitwall", agent: "Claude Code", device: "iPhone", note: "A second agent reviews each diff before the merge, as in this post.", age: "35m", state: "started", workspace: "second-review" },
    { id: "a3", title: "Weekly leagues in FitFight", from: "idea", project: "fitfight", agent: "Codex", device: "Home Mac", age: "2h", state: "started", workspace: "weekly-leagues" },
    { id: "a4", title: "@jonasweber: Any OpenAPI file into an MCP server, in one command.", from: "x", project: "blend", agent: "Claude Code", device: "Home Mac", note: "Turn the 42 routes of Blend into tools.", age: "23h", state: "failed", problem: "The workspace was not ready after 10 minutes." },
];

export const agentsToPick = ["Claude Code", "Codex"];
export const voices = [
    { id: "emma", name: "Emma", note: "Warm, clear and calm. American English." },
    { id: "george", name: "George", note: "A warm, mature voice. British English." },
    { id: "charlotte", name: "Charlotte", note: "Soft and confident. Swedish accent." },
    { id: "daniel", name: "Daniel", note: "Steady, like a news anchor. British English." },
];
export const musicSteps = ["Keep its volume", "Lower it a little", "Lower it more", "Lower it a lot"];

/** The devices on the tailnet, as the Network sheet shows them (from charlot). */
export const network = [
    { name: "iphone181", kind: "phone" as const, state: "Open · Relay · par · 21 ms", down: "48.3", up: "12.1" },
    { name: "marcs-macbook-pro-1", kind: "mac" as const, state: "Open · Direct · 8 ms", down: "413", up: "96.3" },
    { name: "squires-mac-mini-1", kind: "mac" as const, state: "Closed · Relay · nyc · 96 ms" },
    { name: "marcs-macbook-pro", kind: "mac" as const, state: "Offline", offline: true },
];
