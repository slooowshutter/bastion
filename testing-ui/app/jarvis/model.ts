// Jarvis on the Mac (docs/TODO.md 107): the lists, their fields, the layouts, what a screen is, and the map of the app
// that a decision model walks one level at a time (107.6.1). Shared by the page and by api/jarvis: no React here.
// A view is data, never code (107): which list, which layout, which grouping and filters. The page draws it.

import { workspaces as baseWorkspaces, type AgentState } from "../shared/data";
import { projects } from "../shared/projects";

// ---------- fields and lists ----------

export type Tone = "default" | "gray" | "blue" | "green" | "orange" | "yellow" | "red" | "purple";
export type Choice = { id: string; label: string; tone: Tone };
export type Field =
    | { id: string; label: string; kind: "text" }
    | { id: string; label: string; kind: "number"; unit?: string }
    | { id: string; label: string; kind: "date" }
    | { id: string; label: string; kind: "select"; choices: Choice[] };
export type Value = string | number | null;
export type Row = { id: string; values: Record<string, Value>; /** The workspace this row opens, when it has one. */ opens?: { workspace: string; inside?: string } };

export type ListId = "workspaces" | "chats" | "prs" | "needs" | "ideas" | "todos" | "usage" | "talks" | "machines";
export type LayoutId = "table" | "board" | "list" | "calendar" | "timeline" | "gallery" | "chart" | "dashboard";

export type ListDef = {
    id: ListId;
    label: string;
    /** One line for the decision model and for Haiku. */
    about: string;
    fields: Field[];
    /** The field that names a row. */
    title: string;
    layout: LayoutId;
    group?: string;
    date?: string;
    end?: string;
    measure?: string;
    series?: string;
};

export const layouts: { id: LayoutId; label: string; about: string }[] = [
    { id: "table", label: "Table", about: "Rows and columns, every field" },
    { id: "board", label: "Board", about: "Kanban: cards in columns by a field such as stage or state" },
    { id: "list", label: "List", about: "One line each, quiet" },
    { id: "calendar", label: "Calendar", about: "Items on the days of a month, by a date" },
    { id: "timeline", label: "Timeline", about: "Bars from a start date to an end date, Gantt style" },
    { id: "gallery", label: "Gallery", about: "Big cards side by side" },
    { id: "chart", label: "Chart", about: "Bars of counts or numbers, by day or by a field" },
    { id: "dashboard", label: "Dashboard", about: "Several views and numbers on one page" },
];

const c = (id: string, label: string, tone: Tone): Choice => ({ id, label, tone });

const projectChoices: Choice[] = [c("fitfight", "FitFight", "orange"), c("bastion", "Bastion", "blue"), c("voice-agent", "Voice agent", "purple"), c("pitlane", "Pitlane", "red"), c("blend", "Blend", "green")];
const stageChoices: Choice[] = [c("in-progress", "In progress", "blue"), c("in-review", "In review", "yellow"), c("done", "Merged", "green")];
const agentChoices: Choice[] = [c("working", "Working", "blue"), c("needs-you", "Needs you", "orange"), c("idle", "Idle", "gray"), c("unread", "Unread", "purple"), c("error", "Error", "red")];
const waitsChoices: Choice[] = [c("owner", "You", "orange"), c("agent", "An agent", "blue"), c("nobody", "Nobody", "gray")];
const machineChoices: Choice[] = [c("home", "The 14", "green"), c("this", "The 16", "blue"), c("work", "Mac mini US", "yellow")];

export const lists: ListDef[] = [
    {
        id: "workspaces",
        label: "Workspaces",
        about: "Every workspace: a branch where agents work, with its project, stage, who it waits on and its PR",
        title: "title",
        layout: "board",
        group: "stage",
        date: "created",
        end: "updated",
        fields: [
            { id: "title", label: "Name", kind: "text" },
            { id: "project", label: "Project", kind: "select", choices: projectChoices },
            { id: "stage", label: "Stage", kind: "select", choices: stageChoices },
            { id: "agent", label: "Agent", kind: "select", choices: agentChoices },
            { id: "waits", label: "Waits on", kind: "select", choices: waitsChoices },
            { id: "machine", label: "Machine", kind: "select", choices: machineChoices },
            { id: "branch", label: "Branch", kind: "text" },
            { id: "pr", label: "PR", kind: "number" },
            { id: "lines", label: "Lines changed", kind: "number" },
            { id: "created", label: "Created", kind: "date" },
            { id: "updated", label: "Last activity", kind: "date" },
        ],
    },
    {
        id: "chats",
        label: "Chats",
        about: "Every chat with an agent, in every workspace, with its model and state",
        title: "title",
        layout: "table",
        group: "state",
        date: "last",
        fields: [
            { id: "title", label: "Chat", kind: "text" },
            { id: "workspace", label: "Workspace", kind: "text" },
            { id: "project", label: "Project", kind: "select", choices: projectChoices },
            { id: "model", label: "Model", kind: "select", choices: [c("Opus 5.5", "Opus 5.5", "purple"), c("Sonnet 5.5", "Sonnet 5.5", "blue"), c("Haiku 5.5", "Haiku 5.5", "green"), c("Sol", "Sol", "yellow"), c("Other", "Other", "gray")] },
            { id: "state", label: "State", kind: "select", choices: agentChoices },
            { id: "messages", label: "Messages", kind: "number" },
            { id: "last", label: "Last message", kind: "date" },
        ],
    },
    {
        id: "prs",
        label: "Pull requests",
        about: "The PRs of every project on GitHub: open, merged or draft, their checks and review, when opened and merged",
        title: "title",
        layout: "table",
        group: "state",
        date: "merged",
        end: "merged",
        measure: "lines",
        fields: [
            { id: "title", label: "Title", kind: "text" },
            { id: "number", label: "Number", kind: "number" },
            { id: "project", label: "Project", kind: "select", choices: projectChoices },
            { id: "state", label: "State", kind: "select", choices: [c("open", "Open", "green"), c("merged", "Merged", "purple"), c("draft", "Draft", "gray")] },
            { id: "checks", label: "Checks", kind: "select", choices: [c("passing", "Passing", "green"), c("running", "Running", "blue"), c("failing", "Failing", "red")] },
            { id: "review", label: "Review", kind: "select", choices: [c("approved", "Approved", "green"), c("changes", "Changes asked", "orange"), c("waiting", "Waiting", "gray")] },
            { id: "lines", label: "Lines", kind: "number" },
            { id: "opened", label: "Opened", kind: "date" },
            { id: "merged", label: "Merged", kind: "date" },
        ],
    },
    {
        id: "needs",
        label: "Needs you",
        about: "What waits on the owner: pages to test, decisions, tasks only he can do, errors",
        title: "title",
        layout: "list",
        group: "kind",
        date: "since",
        fields: [
            { id: "title", label: "What", kind: "text" },
            { id: "kind", label: "Kind", kind: "select", choices: [c("test", "To test", "blue"), c("decision", "Decision", "purple"), c("task", "Task", "yellow"), c("error", "Error", "red")] },
            { id: "project", label: "Project", kind: "select", choices: projectChoices },
            { id: "workspace", label: "Workspace", kind: "text" },
            { id: "since", label: "Waiting since", kind: "date" },
        ],
    },
    {
        id: "ideas",
        label: "Ideas",
        about: "Ideas the owner saved by voice, typing or sharing, with their state",
        title: "title",
        layout: "list",
        group: "state",
        date: "created",
        fields: [
            { id: "title", label: "Idea", kind: "text" },
            { id: "state", label: "State", kind: "select", choices: [c("new", "New", "blue"), c("planned", "Planned", "yellow"), c("started", "Started", "green"), c("dropped", "Dropped", "gray")] },
            { id: "source", label: "From", kind: "select", choices: [c("voice", "Voice", "purple"), c("typed", "Typed", "gray"), c("shared", "Shared", "blue")] },
            { id: "project", label: "Project", kind: "select", choices: projectChoices },
            { id: "created", label: "Saved", kind: "date" },
        ],
    },
    {
        id: "todos",
        label: "To-dos",
        about: "The sections of the to-do file (docs/TODO.md): ideas not built yet, being built, or built",
        title: "title",
        layout: "table",
        group: "state",
        date: "added",
        fields: [
            { id: "title", label: "Section", kind: "text" },
            { id: "number", label: "Number", kind: "number" },
            { id: "state", label: "State", kind: "select", choices: [c("idea", "Idea only", "gray"), c("building", "Being built", "blue"), c("built", "Built", "green")] },
            { id: "added", label: "Added", kind: "date" },
        ],
    },
    {
        id: "usage",
        label: "Usage",
        about: "What each Claude account spent by day: dollars at API prices, tokens, and how much of its week is used",
        title: "label",
        layout: "chart",
        group: "day",
        date: "day",
        measure: "dollars",
        series: "account",
        fields: [
            { id: "label", label: "Day", kind: "text" },
            { id: "day", label: "Day", kind: "date" },
            { id: "account", label: "Account", kind: "select", choices: [c("a", "Account A", "blue"), c("b", "Account B", "purple"), c("c", "Account C", "green")] },
            { id: "dollars", label: "Dollars", kind: "number", unit: "$" },
            { id: "tokens", label: "Tokens (M)", kind: "number" },
            { id: "week", label: "Week used", kind: "number", unit: "%" },
        ],
    },
    {
        id: "talks",
        label: "Talks",
        about: "The owner's voice talks with the agent: when, how long, how many ideas saved",
        title: "title",
        layout: "calendar",
        group: "place",
        date: "started",
        measure: "minutes",
        fields: [
            { id: "title", label: "Talk", kind: "text" },
            { id: "place", label: "Where", kind: "select", choices: [c("walk", "Walk", "green"), c("desk", "Desk", "blue"), c("car", "Car", "yellow")] },
            { id: "minutes", label: "Minutes", kind: "number" },
            { id: "ideas", label: "Ideas saved", kind: "number" },
            { id: "started", label: "When", kind: "date" },
        ],
    },
    {
        id: "machines",
        label: "Machines",
        about: "The Macs: the 14 (the host), the 16, the Mac mini in the US; processor, memory, what runs",
        title: "title",
        layout: "gallery",
        group: "role",
        measure: "cpu",
        fields: [
            { id: "title", label: "Machine", kind: "text" },
            { id: "role", label: "Role", kind: "select", choices: [c("host", "Host", "green"), c("client", "Client", "blue"), c("spare", "Spare", "yellow")] },
            { id: "status", label: "Status", kind: "select", choices: [c("online", "Online", "green"), c("asleep", "Asleep", "gray")] },
            { id: "cpu", label: "Processor", kind: "number", unit: "%" },
            { id: "memory", label: "Memory", kind: "number", unit: "%" },
            { id: "running", label: "Running", kind: "number" },
        ],
    },
];

export const listById = Object.fromEntries(lists.map((list) => [list.id, list])) as Record<ListId, ListDef>;
export const fieldOf = (list: ListDef, id: string | undefined) => list.fields.find((field) => field.id === id);
export const selectFields = (list: ListDef) => list.fields.filter((field): field is Extract<Field, { kind: "select" }> => field.kind === "select");

/** Which layouts a list can take: a board needs a select, a calendar a date, a timeline two dates, a chart a select or a date. */
export function layoutsFor(list: ListDef): LayoutId[] {
    const hasSelect = selectFields(list).length > 0;
    const hasDate = list.fields.some((field) => field.kind === "date");
    return layouts
        .map((layout) => layout.id)
        .filter((id) => id !== "dashboard" && (id !== "board" || hasSelect) && (id !== "calendar" || hasDate) && (id !== "timeline" || Boolean(list.date && list.end)) && (id !== "chart" || hasSelect || hasDate));
}

// ---------- screens ----------

export type When = "today" | "week" | "last-week" | "month";
export const whens: { id: When; label: string }[] = [
    { id: "today", label: "Today" },
    { id: "week", label: "This week" },
    { id: "last-week", label: "Last week" },
    { id: "month", label: "This month" },
];
export type ViewSpec = { list: ListId; layout: LayoutId; group?: string; filters?: { field: string; value: string }[]; when?: When; search?: string; title?: string };
export type Tile = { kind: "stat"; label: string; list: ListId; filters?: { field: string; value: string }[]; when?: When; sum?: string } | { kind: "view"; spec: ViewSpec; wide?: boolean } | { kind: "text"; text: string };
export type Board = { title: string; tiles: Tile[] };

export type PageId = "home" | "needs" | "ideas" | "usage" | "talks" | "machines" | "settings";
export type Inside = "overview" | "changes" | "checks" | `chat:${string}` | `terminal:${string}`;
export type Screen = { kind: "page"; page: PageId } | { kind: "workspace"; id: string; inside?: Inside } | { kind: "view"; spec: ViewSpec } | { kind: "board"; board: Board; by?: string };
export type Saved = { id: string; name: string; screen: Screen };

export const pages: { id: PageId; label: string; about: string }[] = [
    { id: "home", label: "Home", about: "The start page, the overview of everything; for \"go home\" or \"the overview\"" },
    { id: "needs", label: "Needs you", about: "What waits on the owner: things to test, decisions, tasks, errors" },
    { id: "ideas", label: "Ideas", about: "The ideas he saved by voice or typing" },
    { id: "usage", label: "Usage", about: "Money and tokens spent by each Claude account, and how much of the week is left" },
    { id: "talks", label: "Talks", about: "His voice talks with the agent" },
    { id: "machines", label: "Machines", about: "The Macs, their processor and memory, what runs where" },
    { id: "settings", label: "Settings", about: "The settings of the app, including the voice and this demo's choices" },
];

/** A page that is a view: its list, drawn its usual way. */
export const pageViews: Partial<Record<PageId, ViewSpec>> = {
    needs: { list: "needs", layout: "list", group: "kind", title: "Needs you" },
    ideas: { list: "ideas", layout: "list", title: "Ideas" },
    usage: { list: "usage", layout: "chart", title: "Usage", when: "month" },
    talks: { list: "talks", layout: "calendar", title: "Talks" },
    machines: { list: "machines", layout: "gallery", title: "Machines" },
};

export const homeBoard: Board = {
    title: "Home",
    tiles: [
        { kind: "stat", label: "Wait on you", list: "needs" },
        { kind: "stat", label: "Agents working", list: "workspaces", filters: [{ field: "agent", value: "working" }] },
        { kind: "stat", label: "PRs merged this week", list: "prs", filters: [{ field: "state", value: "merged" }], when: "week" },
        { kind: "stat", label: "Spent this week", list: "usage", when: "week", sum: "dollars" },
        { kind: "view", spec: { list: "needs", layout: "list", title: "Needs you" } },
        { kind: "view", spec: { list: "usage", layout: "chart", when: "month", title: "Spent this month" } },
        { kind: "view", spec: { list: "workspaces", layout: "board", group: "stage", title: "Workspaces" }, wide: true },
    ],
};

/** What a screen is, as a short key: used by the test of 107.11 and in the trace. */
export function screenKey(screen: Screen): string {
    switch (screen.kind) {
        case "page":
            return `page:${screen.page}`;
        case "workspace":
            return `workspace:${screen.id}${screen.inside && screen.inside !== "overview" ? `/${screen.inside}` : ""}`;
        case "view":
            return `view:${screen.spec.list}/${screen.spec.layout}${screen.spec.group ? `/by ${screen.spec.group}` : ""}${(screen.spec.filters ?? []).map((filter) => ` ${filter.field}=${filter.value}`).join("")}${screen.spec.when ? ` ${screen.spec.when}` : ""}`;
        case "board":
            return `board:${screen.board.title}`;
    }
}

/** The list a screen shows, when it shows one list: a page that is a view counts as that view. */
export function listOfScreen(screen: Screen): ViewSpec | undefined {
    if (screen.kind === "view") return screen.spec;
    if (screen.kind === "page") return pageViews[screen.page];
    return undefined;
}

// ---------- the data (made up, dated from today) ----------

const DAY = 86_400_000;
function startOfToday(): number {
    const now = new Date();
    return new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
}
const at = (daysAgo: number, hour = 10, minute = 0) => new Date(startOfToday() - daysAgo * DAY + hour * 3_600_000 + minute * 60_000).toISOString();

const waitsOf = (agent: AgentState) => (agent === "needs-you" || agent === "error" ? "owner" : agent === "working" ? "agent" : "nobody");
const modelOf = (model: string) => (/opus/i.test(model) ? "Opus 5.5" : /sonnet/i.test(model) ? "Sonnet 5.5" : /haiku/i.test(model) ? "Haiku 5.5" : /sol|gpt|codex/i.test(model) ? "Sol" : "Other");

// Days since each workspace started and since its last activity, by its place in the list: fixed, so a test is stable.
const ages: Record<string, [number, number]> = {
    "tie-break": [3, 0],
    "ide-rebuild": [9, 0],
    "voice-agent": [6, 1],
    strava: [4, 0],
    f1: [12, 5],
    scaleway: [5, 1],
    "admin-charts": [8, 2],
    "group-image": [7, 3],
    police: [16, 9],
    fifty: [11, 4],
    blend: [20, 13],
    "part-4-build": [10, 3],
    "part-5-cards": [6, 0],
    "proto-compat": [2, 0],
};

export function workspaceRows(): Row[] {
    return baseWorkspaces.map((space) => {
        const [made, last] = ages[space.id] ?? [5, 1];
        return {
            id: space.id,
            opens: { workspace: space.id },
            values: {
                title: space.title,
                project: space.repo,
                stage: space.status,
                agent: space.agent,
                waits: waitsOf(space.agent),
                machine: space.host,
                branch: space.branch,
                pr: space.pr ?? null,
                lines: space.added + space.removed,
                created: at(made, 9),
                updated: at(last, 16, 20),
            },
        };
    });
}

export function chatRows(): Row[] {
    return baseWorkspaces.flatMap((space, spaceIndex) =>
        (projects[space.id]?.chats ?? []).map((chat, index) => ({
            id: `${space.id}/${chat.id}`,
            opens: { workspace: space.id, inside: `chat:${chat.id}` },
            values: {
                title: chat.title,
                workspace: space.title,
                project: space.repo,
                model: modelOf(chat.model),
                state: chat.state,
                messages: chat.messages.length,
                last: at((ages[space.id]?.[1] ?? 1) + index, 11 + ((spaceIndex + index) % 7), 5),
            },
        })),
    );
}

export function prRows(): Row[] {
    const rows: Row[] = [];
    baseWorkspaces.forEach((space, index) => {
        if (!space.pr) return;
        const [made, last] = ages[space.id] ?? [5, 1];
        const merged = space.status === "done";
        const checks = projects[space.id]?.checks ?? [];
        rows.push({
            id: `pr-${space.pr}`,
            opens: { workspace: space.id, inside: "checks" },
            values: {
                title: space.title,
                number: space.pr,
                project: space.repo,
                state: merged ? "merged" : space.status === "in-review" ? "open" : "draft",
                checks: checks.some((check) => check.state === "failed") ? "failing" : checks.some((check) => check.state === "running") ? "running" : "passing",
                review: merged ? "approved" : index % 3 === 0 ? "changes" : "waiting",
                lines: space.added + space.removed,
                opened: at(Math.max(made - 1, last), 14),
                merged: merged ? at(last, 18, 40) : null,
            },
        });
    });
    // PRs merged earlier this week and last week, from workspaces already archived.
    const archived: [string, string, number, number][] = [
        ["Sidebar, Home and the Notion layout", "bastion", 158, 2],
        ["Rename the whole project to Bastion", "bastion", 159, 2],
        ["move-to-bastion.sh reads the old settings", "bastion", 160, 1],
        ["A push to main releases the engine", "bastion", 161, 0],
        ["Leaderboard ties share a rank", "fitfight", 412, 3],
        ["Admin export as CSV", "fitfight", 409, 6],
        ["Glossary of the Police Nationale", "voice-agent", 77, 8],
        ["Night shift summary in the morning", "bastion", 151, 9],
        ["Usage chart by account", "bastion", 147, 12],
    ];
    for (const [title, project, number, days] of archived)
        rows.push({ id: `pr-${number}`, values: { title, number, project, state: "merged", checks: "passing", review: "approved", lines: 40 + ((number * 37) % 900), opened: at(days + 1, 15), merged: at(days, 17, 10) } });
    return rows;
}

export function needRows(): Row[] {
    const rows: Row[] = [];
    for (const space of baseWorkspaces) {
        if (space.agent === "needs-you") rows.push({ id: `need-${space.id}`, opens: { workspace: space.id }, values: { title: `${space.title}: the agent asks for your answer`, kind: "decision", project: space.repo, workspace: space.title, since: at(ages[space.id]?.[1] ?? 0, 9, 40) } });
        if (space.agent === "error") rows.push({ id: `error-${space.id}`, opens: { workspace: space.id, inside: "checks" }, values: { title: `${space.title}: a run failed`, kind: "error", project: space.repo, workspace: space.title, since: at(ages[space.id]?.[1] ?? 0, 13, 15) } });
        if (space.status === "in-review" && space.agent === "unread") rows.push({ id: `test-${space.id}`, opens: { workspace: space.id }, values: { title: `Try ${space.title} in the app`, kind: "test", project: space.repo, workspace: space.title, since: at(ages[space.id]?.[1] ?? 1, 17) } });
    }
    rows.push({ id: "task-apns", values: { title: "Register the App Group of the share extension by hand", kind: "task", project: "bastion", workspace: "Part 5 cards A37 to E64", since: at(2, 10) } });
    rows.push({ id: "task-key", values: { title: "Put the OpenRouter key in charlot's Vault", kind: "task", project: "bastion", workspace: "Jarvis on the Mac", since: at(0, 8, 30) } });
    return rows;
}

export function ideaRows(): Row[] {
    const ideas: [string, string, string, string, number][] = [
        ["Jarvis on the Mac: show me anything by voice", "started", "voice", "bastion", 0],
        ["Jev picks the screen in steps", "planned", "typed", "bastion", 0],
        ["Music on walks that ducks for the voice agent", "new", "voice", "bastion", 1],
        ["A morning page made by Chief", "new", "voice", "bastion", 1],
        ["Leaderboard animation when a rank changes", "planned", "voice", "fitfight", 2],
        ["Strava sync every hour, not every day", "new", "shared", "fitfight", 3],
        ["Voice glossary per client", "started", "typed", "voice-agent", 4],
        ["F1 lap chart, live", "dropped", "voice", "pitlane", 6],
        ["Share a screenshot straight into a workspace", "planned", "shared", "bastion", 7],
        ["Ask about a part of an answer", "started", "voice", "bastion", 5],
        ["Weekly security watch for new CVEs", "new", "typed", "bastion", 13],
        ["Group challenges of more than 50 people", "started", "voice", "fitfight", 15],
    ];
    return ideas.map(([title, state, source, project, days], index) => ({ id: `idea-${index}`, values: { title, state, source, project, created: at(days, 8 + (index % 9), 15) } }));
}

export function todoRows(): Row[] {
    const todos: [number, string, string, number][] = [
        [107, "Jarvis on the Mac: show me, views like Notion, a screen made on demand", "idea", 0],
        [105, "Ask about a part of an answer, in a side chat", "idea", 5],
        [103, "Profiles: a saved setup that a chat starts with", "idea", 6],
        [101, "Every point of a voice note done", "idea", 7],
        [100, "See how the app works, at your own level", "idea", 9],
        [99, "Three levels of agent", "idea", 7],
        [96, "The order of the Claude accounts", "built", 7],
        [94, "Make your own screen", "idea", 7],
        [93, "Ten things at once", "idea", 7],
        [82, "Needs you as a workbench", "idea", 7],
        [81, "A Claude start that is fast and logged", "built", 8],
        [74, "Voice agent, later", "building", 9],
        [73, "Voice agent, version 1", "built", 9],
        [35, "When is a workspace ready for a PR", "built", 19],
    ];
    return todos.map(([number, title, state, days]) => ({ id: `todo-${number}`, values: { title: `${number}. ${title}`, number, state, added: at(days, 12) } }));
}

export function usageRows(): Row[] {
    const rows: Row[] = [];
    for (let days = 27; days >= 0; days--) {
        const date = new Date(at(days, 12));
        const weekday = date.getDay();
        const busy = weekday === 0 ? 0.35 : weekday === 6 ? 0.55 : 1;
        // Account A carries the builders, B the chats, C only the night shift. Numbers repeat by day so a test is stable.
        const wave = 0.75 + 0.5 * Math.abs(Math.sin(days * 1.7));
        const spend: [string, number][] = [
            ["a", 96 * busy * wave],
            ["b", 41 * busy * (1.3 - wave / 2)],
            ["c", days % 2 === 0 ? 18 * wave : 6],
        ];
        for (const [account, dollars] of spend) {
            rows.push({
                id: `usage-${days}-${account}`,
                values: {
                    label: date.toLocaleDateString("en-US", { weekday: "short", month: "short", day: "numeric" }),
                    day: at(days, 12),
                    account,
                    dollars: Math.round(dollars * 100) / 100,
                    tokens: Math.round(dollars * 2.6 * 10) / 10,
                    week: account === "a" ? Math.min(99, 14 + ((6 - weekday + 7) % 7 === 0 ? 0 : (7 - ((weekday + 5) % 7)) * 11)) : account === "b" ? 41 : 12,
                },
            });
        }
    }
    return rows;
}

export function talkRows(): Row[] {
    const talks: [string, string, number, number, number, number][] = [
        ["Jarvis, views, a screen on demand", "desk", 12, 3, 0, 15],
        ["Morning walk: the Chief and the voice", "walk", 34, 5, 1, 8],
        ["Car: ElevenLabs costs", "car", 9, 1, 2, 18],
        ["Walk: ideas for FitFight groups", "walk", 41, 6, 4, 9],
        ["Desk: the order of the accounts", "desk", 7, 1, 7, 14],
        ["Walk: X bookmarks as work", "walk", 28, 4, 8, 19],
        ["Desk: testing the own voice agent", "desk", 15, 2, 0, 11],
        ["Car: what to build this week", "car", 18, 3, 6, 8],
        ["Walk: the spare Mac in the US", "walk", 25, 2, 13, 9],
    ];
    return talks.map(([title, place, minutes, ideas, days, hour], index) => ({ id: `talk-${index}`, values: { title, place, minutes, ideas, started: at(days, hour, 30) } }));
}

export function machineRows(): Row[] {
    return [
        { id: "m-14", values: { title: "The 14 (charlot)", role: "host", status: "online", cpu: 38, memory: 71, running: 9 } },
        { id: "m-16", values: { title: "The 16", role: "client", status: "online", cpu: 22, memory: 54, running: 2 } },
        { id: "m-mini", values: { title: "Mac mini, US", role: "spare", status: "asleep", cpu: 3, memory: 18, running: 0 } },
    ];
}

export function rowsOf(list: ListId): Row[] {
    switch (list) {
        case "workspaces":
            return workspaceRows();
        case "chats":
            return chatRows();
        case "prs":
            return prRows();
        case "needs":
            return needRows();
        case "ideas":
            return ideaRows();
        case "todos":
            return todoRows();
        case "usage":
            return usageRows();
        case "talks":
            return talkRows();
        case "machines":
            return machineRows();
    }
}

/** The days a "when" covers: [start, end) in ms. Weeks start on Monday. */
export function rangeOf(when: When): [number, number] {
    const today = startOfToday();
    const weekday = (new Date(today).getDay() + 6) % 7;
    const monday = today - weekday * DAY;
    switch (when) {
        case "today":
            return [today, today + DAY];
        case "week":
            return [monday, monday + 7 * DAY];
        case "last-week":
            return [monday - 7 * DAY, monday];
        case "month": {
            const date = new Date(today);
            return [new Date(date.getFullYear(), date.getMonth(), 1).getTime(), new Date(date.getFullYear(), date.getMonth() + 1, 1).getTime()];
        }
    }
}

/** The rows a view shows: its filters, its "when" on the list's date, its search. */
export function rowsOfView(spec: Pick<ViewSpec, "list" | "filters" | "when" | "search">): Row[] {
    const list = listById[spec.list];
    let rows = rowsOf(spec.list);
    for (const filter of spec.filters ?? []) rows = rows.filter((row) => String(row.values[filter.field] ?? "") === filter.value);
    if (spec.when && list.date) {
        const [start, end] = rangeOf(spec.when);
        const field = list.date;
        rows = rows.filter((row) => {
            const value = row.values[field];
            const time = typeof value === "string" ? Date.parse(value) : NaN;
            return time >= start && time < end;
        });
    }
    if (spec.search) {
        const words = spec.search.toLowerCase().split(/\s+/).filter(Boolean);
        rows = rows.filter((row) => words.every((word) => Object.values(row.values).some((value) => String(value ?? "").toLowerCase().includes(word))));
    }
    return rows;
}

// ---------- checking a view, a board, a screen ----------

/** A view as the model sent it, made safe: unknown fields and values are dropped, a layout the list cannot take falls back. */
export function cleanSpec(raw: unknown): ViewSpec | null {
    if (!raw || typeof raw !== "object") return null;
    const r = raw as Record<string, unknown>;
    const list = typeof r.list === "string" && r.list in listById ? listById[r.list as ListId] : null;
    if (!list) return null;
    const allowed = layoutsFor(list);
    const layout = typeof r.layout === "string" && (allowed as string[]).includes(r.layout) ? (r.layout as LayoutId) : list.layout;
    const group = typeof r.group === "string" && fieldOf(list, r.group) ? r.group : undefined;
    const filters = Array.isArray(r.filters)
        ? (r.filters as unknown[]).flatMap((f) => {
              const filter = f as Record<string, unknown>;
              const field = typeof filter?.field === "string" ? fieldOf(list, filter.field) : undefined;
              if (!field || typeof filter.value !== "string") return [];
              if (field.kind === "select" && !field.choices.some((choice) => choice.id === filter.value)) return [];
              return [{ field: field.id, value: filter.value }];
          })
        : undefined;
    const when = typeof r.when === "string" && whens.some((w) => w.id === r.when) ? (r.when as When) : undefined;
    const search = typeof r.search === "string" && r.search.trim() ? r.search.trim().slice(0, 60) : undefined;
    const title = typeof r.title === "string" && r.title.trim() ? r.title.trim().slice(0, 80) : undefined;
    return { list: list.id, layout, group, filters: filters?.length ? filters : undefined, when, search, title };
}

export function cleanBoard(raw: unknown): Board | null {
    if (!raw || typeof raw !== "object") return null;
    const r = raw as Record<string, unknown>;
    const tiles = Array.isArray(r.tiles)
        ? (r.tiles as unknown[]).slice(0, 8).flatMap((t): Tile[] => {
              const tile = t as Record<string, unknown>;
              if (tile?.kind === "text" && typeof tile.text === "string") return [{ kind: "text", text: tile.text.slice(0, 400) }];
              if (tile?.kind === "view") {
                  const spec = cleanSpec(tile.spec);
                  return spec ? [{ kind: "view", spec, wide: tile.wide === true }] : [];
              }
              if (tile?.kind === "stat" && typeof tile.label === "string") {
                  const spec = cleanSpec({ list: tile.list, filters: tile.filters, when: tile.when });
                  if (!spec) return [];
                  const list = listById[spec.list];
                  const sum = typeof tile.sum === "string" && fieldOf(list, tile.sum)?.kind === "number" ? tile.sum : undefined;
                  return [{ kind: "stat", label: tile.label.slice(0, 60), list: spec.list, filters: spec.filters, when: spec.when, sum }];
              }
              return [];
          })
        : [];
    if (!tiles.length) return null;
    return { title: typeof r.title === "string" && r.title.trim() ? r.title.trim().slice(0, 80) : "Made for you", tiles };
}

// ---------- the map that the decision model walks (107.6.1) ----------

export type Option = { key: string; about: string };
export type Seen = { kind: "row"; id: string; label: string; opens?: Row["opens"] };

export const intents: Record<string, string> = {
    show: "The owner wants the window to change: show, open, go to, switch to, pull up, put on a board, group, filter, go back.",
    question: "The owner asks for a fact or a status, to be answered out loud: what, how many, which, is it done.",
    request: "The owner asks Bastion to do something that changes things: merge, start, stop, send, deploy, rename, delete, save an idea.",
    chat: "Talk that is not a command or a question: thinking out loud, thanks, a greeting, filler.",
};

const workspaceLine = (row: Row) => {
    const v = row.values;
    const stage = stageChoices.find((choice) => choice.id === v.stage)?.label;
    const project = projectChoices.find((choice) => choice.id === v.project)?.label;
    return `Workspace "${v.title}" of ${project}, branch ${v.branch}, ${stage}${v.pr ? `, PR ${v.pr}` : ""}, agent ${agentChoices.find((choice) => choice.id === v.agent)?.label.toLowerCase()}`;
};

/** Step 1: where in the app. Pages, one workspace, a list shown a new way, a change of the view on screen, a page made for the question, back, keep. */
export function whereOptions(screen: Screen | null, saved: Saved[], seen: Seen[]): Option[] {
    const names = baseWorkspaces.map((space) => space.title).join(", ");
    const options: Option[] = [
        { key: "back", about: "Go back to the screen before, the other one, where I was." },
        ...pages.map((page) => ({ key: `page:${page.id}`, about: `The ${page.label} page. ${page.about}.` })),
        { key: "workspace", about: `One workspace named by the owner, or one thing inside it: one of its chats, a terminal, its diff, its checks or its PR. The workspaces: ${names}.` },
        { key: "view", about: `A whole list across all workspaces, shown a new way or only some of it: ${lists.map((list) => list.label.toLowerCase()).join(", ")} (what was shipped or merged is the pull requests); as a table, board, list, calendar, timeline, gallery or chart; grouped by something, filtered by project, state or week.` },
        { key: "compose", about: "A new page made for the question, with several things at once: a dashboard, a morning page, a summary, a comparison." },
        ...saved.map((view) => ({ key: `saved:${view.id}`, about: `The saved view "${view.name}".` })),
    ];
    if (screen && listOfScreen(screen)) options.push({ key: "refine", about: `Change the list on screen now (${listById[(listOfScreen(screen) as ViewSpec).list].label.toLowerCase()}), with no other list named: "group it by…", "only the … ones", "just this week", "as a board", "show it as a table", "all of them again".` });
    if (screen && listOfScreen(screen)) options.push({ key: "keep", about: "Keep or save the view on screen now in the sidebar." });
    if (seen.length) options.push({ key: "item", about: `One of the items on screen now, by its place or its name: the first one, the second one, that one. On screen: ${seen.slice(0, 12).map((item, index) => `${index + 1}. ${item.label}`).join("; ")}.` });
    return options;
}

export function workspaceOptions(): Option[] {
    return workspaceRows().map((row) => ({ key: row.id, about: workspaceLine(row) }));
}

export function insideOptions(workspace: string): Option[] {
    const project = projects[workspace];
    return [
        { key: "overview", about: "The workspace itself: its page with its chats, its state, its PR." },
        ...(project?.chats ?? []).map((chat) => ({ key: `chat:${chat.id}`, about: `The chat "${chat.title}" with the agent (${chat.model}).` })),
        ...(project?.terminals ?? []).map((terminal) => ({ key: `terminal:${terminal.id}`, about: `The terminal "${terminal.title}".` })),
        { key: "changes", about: "The changed files, the diff of the branch." },
        { key: "checks", about: "The checks of the PR: tests, build, CI, the PR itself." },
    ];
}

export function listOptions(): Option[] {
    return lists.map((list) => ({ key: list.id, about: `${list.label}: ${list.about}.` }));
}

export function layoutOptions(withKeep: boolean): Option[] {
    return [
        { key: withKeep ? "keep" : "usual", about: withKeep ? "Keep the layout on screen; no layout named." : "No layout named: the list's usual one." },
        ...layouts.filter((layout) => layout.id !== "dashboard").map((layout) => ({ key: layout.id, about: `${layout.label}: ${layout.about}.` })),
    ];
}

/** Step 3 of a view: the grouping and a filter on each select, and the week, as questions asked together. */
export function refineQuestions(list: ListDef, current?: ViewSpec): Record<string, Option[]> {
    const questions: Record<string, Option[]> = {};
    const selects = selectFields(list);
    questions.group = [
        { key: "keep", about: current?.group ? `No grouping named: keep it by ${fieldOf(list, current.group)?.label.toLowerCase()}.` : "No grouping named." },
        ...selects.map((field) => ({ key: field.id, about: `Grouped by ${field.label.toLowerCase()}: ${field.choices.map((choice) => choice.label).join(", ")}.` })),
    ];
    for (const field of selects) {
        const now = current?.filters?.find((filter) => filter.field === field.id)?.value;
        questions[`only.${field.id}`] = [
            { key: "keep", about: now ? `Nothing said about ${field.label.toLowerCase()}: keep only ${field.choices.find((choice) => choice.id === now)?.label}.` : `Nothing said about ${field.label.toLowerCase()}: all of them.` },
            ...(now ? [{ key: "all", about: `All ${field.label.toLowerCase()}s again, no filter.` }] : []),
            ...field.choices.map((choice) => ({ key: choice.id, about: `Only ${field.label.toLowerCase()} ${choice.label}.` })),
        ];
    }
    if (list.date)
        questions.when = [
            { key: "keep", about: current?.when ? "Nothing said about a time: keep the time on screen." : "Nothing said about a time: any day." },
            ...(current?.when ? [{ key: "all", about: "Any day again, no time limit." }] : []),
            ...whens.map((when) => ({ key: when.id, about: `Only ${when.label.toLowerCase()}.` })),
        ];
    return questions;
}

/** Flat: every place in one list, for the comparison of 107.6 research item 2. No filters. */
export function flatOptions(screen: Screen | null, saved: Saved[], seen: Seen[]): Option[] {
    const options: Option[] = [
        { key: "back", about: "Go back to the screen before, the other one." },
        ...pages.map((page) => ({ key: `page:${page.id}`, about: `The ${page.label} page. ${page.about}.` })),
        { key: "compose", about: "A new page made for the question, with several things at once: a dashboard, a morning page, a summary." },
        ...saved.map((view) => ({ key: `saved:${view.id}`, about: `The saved view "${view.name}".` })),
    ];
    for (const row of workspaceRows()) {
        options.push({ key: `workspace:${row.id}`, about: workspaceLine(row) });
        for (const option of insideOptions(row.id).slice(1)) options.push({ key: `workspace:${row.id}/${option.key}`, about: `In workspace "${row.values.title}": ${option.about}` });
    }
    for (const list of lists) for (const layout of layoutsFor(list)) options.push({ key: `view:${list.id}/${layout}`, about: `${list.label} as a ${layout}. ${list.about}.` });
    if (screen && listOfScreen(screen)) options.push({ key: "keep", about: "Keep or save the view on screen now." });
    seen.slice(0, 12).forEach((item, index) => options.push({ key: `item:${item.id}`, about: `Item ${index + 1} on screen: ${item.label}.` }));
    return options;
}

/** A short text of the whole map, for Haiku when the decision model is unsure. */
export function catalogText(saved: Saved[]): string {
    const lines = [
        `Pages: ${pages.map((page) => `${page.id} (${page.about})`).join("; ")}.`,
        `Workspaces (id: name): ${baseWorkspaces.map((space) => `${space.id}: ${space.title}`).join("; ")}.`,
        `Inside a workspace: overview, changes, checks, chat:<id>, terminal:<id>. Chats by workspace: ${baseWorkspaces.map((space) => `${space.id} [${(projects[space.id]?.chats ?? []).map((chat) => `${chat.id} "${chat.title}"`).join(", ")}]`).join("; ")}.`,
        `Lists and their fields (select fields list their values):`,
        ...lists.map((list) => `- ${list.id}: ${list.about}. Fields: ${list.fields.map((field) => (field.kind === "select" ? `${field.id} (${field.choices.map((choice) => choice.id).join("|")})` : `${field.id} (${field.kind})`)).join(", ")}. Layouts: ${layoutsFor(list).join(", ")}.`),
        `when: ${whens.map((when) => when.id).join("|")} (on the list's date).`,
        saved.length ? `Saved views: ${saved.map((view) => `${view.id} "${view.name}"`).join("; ")}.` : "",
    ];
    return lines.filter(Boolean).join("\n");
}
