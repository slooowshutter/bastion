// The Dashboard's fake world: every agent, what it does, what it costs and what happened in the last hours.
// Derived from app/shared/data.ts (the 14 workspaces, their Macs, states and models) and app/variants/v11-settings.ts
// (the Claude accounts, the machines, the sub-agents, the allow list), so the Dashboard names the same workspaces,
// Macs and numbers as the rest of the app. Nothing here is random: `seeded` gives the same numbers on every load.
// This file is the world as it stands at "now". What the owner does in a session (approve, stop, retry) is in state.ts.

import { hosts, models, workspaces, type AgentState, type HostId, type Workspace } from "../shared/data";
import { allowList, claudeAccounts, installedAgents, machines, subAgents, usageByWorkspace } from "../variants/v11-settings";

export { allowList, claudeAccounts, hosts, installedAgents, machines, models, subAgents, usageByWorkspace, workspaces };
export type { AgentState, HostId, Workspace };

// Time ------------------------------------------------------------------------------------------------------------------

/** Now: Sunday 15 November 2026, 18:42 in Paris. */
export const NOW = Date.parse("2026-11-15T18:42:00+01:00");
export const MINUTE = 60_000;
/** The time `minutes` before now. */
export const ago = (minutes: number) => NOW - minutes * MINUTE;
/** When the owner last looked at the Dashboard: 16:05, 2 hours 37 minutes ago. */
export const lastSeen = ago(157);

const paris = (options: Intl.DateTimeFormatOptions) => new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/Paris", ...options });
export const fmt = {
    /** 6:42 PM, as the chats and the affectUI blocks write a time */
    clock: (time: number) => new Intl.DateTimeFormat("en-US", { timeZone: "Europe/Paris", hour: "numeric", minute: "2-digit" }).format(time),
    /** Sunday 15 November */
    day: (time: number) => paris({ weekday: "long", day: "numeric", month: "long" }).format(time),
    /** 4 min, 1 h 12 min, 2 days */
    span: (ms: number) => {
        const minutes = Math.max(0, Math.round(ms / MINUTE));
        return minutes < 1 ? "a moment" : minutes < 60 ? `${minutes} min` : minutes < 1440 ? `${Math.floor(minutes / 60)} h${minutes % 60 ? ` ${minutes % 60} min` : ""}` : `${Math.round(minutes / 1440)} days`;
    },
    /** $3.76 */
    cost: (dollars: number) => `$${dollars.toFixed(2)}`,
    /** 1,204 */
    int: (n: number) => Math.round(n).toLocaleString("en-US"),
    /** 48.2k, 1.3M */
    compact: (n: number) => (n >= 1e6 ? `${(n / 1e6).toFixed(1).replace(/\.0$/, "")}M` : n >= 1e3 ? `${(n / 1e3).toFixed(n >= 1e5 ? 0 : 1).replace(/\.0$/, "")}k` : String(Math.round(n))),
};

/** A repeatable stream of numbers from 0 to 1, made from a word. The same word gives the same stream. */
export function seeded(seed: string): () => number {
    let state = 2166136261;
    for (const char of seed) state = Math.imul(state ^ char.charCodeAt(0), 16777619);
    return () => {
        state = (state + 0x6d2b79f5) | 0;
        let t = Math.imul(state ^ (state >>> 15), 1 | state);
        t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
        return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
}

// Tools -----------------------------------------------------------------------------------------------------------------

export type ToolId = "read" | "search" | "edit" | "bash" | "web" | "sub-agent" | "github" | "supabase";
export type Tool = { id: ToolId; name: string; from: "Built in" | "MCP server"; does: string; /** It changes something, so it can ask first. */ asks: boolean };

export const tools: Tool[] = [
    { id: "read", name: "Read", from: "Built in", does: "Reads a file, or a part of it", asks: false },
    { id: "search", name: "Search", from: "Built in", does: "Finds text and files in the workspace", asks: false },
    { id: "edit", name: "Edit", from: "Built in", does: "Writes and changes files in the workspace", asks: false },
    { id: "bash", name: "Terminal", from: "Built in", does: "Runs a command on the workspace's Mac", asks: true },
    { id: "web", name: "Web", from: "Built in", does: "Reads a page or searches the web", asks: false },
    { id: "sub-agent", name: "Sub-agent", from: "Built in", does: "Hands a part of the work to a reviewer, a test writer or a researcher", asks: false },
    { id: "github", name: "GitHub", from: "MCP server", does: "Pull requests, checks and review comments", asks: true },
    { id: "supabase", name: "Supabase", from: "MCP server", does: "The local database: migrations, resets and queries", asks: true },
];
export const toolById = new Map(tools.map((tool) => [tool.id, tool]));

// Agents ----------------------------------------------------------------------------------------------------------------

/** paused and stopped: the owner did it, and a paused agent can go on. idle: it finished earlier and waits for the next message. */
export type AgentStatus = "running" | "waiting" | "failed" | "done" | "idle" | "paused" | "stopped";
export type StepState = "done" | "running" | "waiting" | "failed";
/** One thing an agent did: a file read, an edit, a command. `output` is what a person would want to see of it. */
export type AgentStep = { id: string; tool: ToolId; label: string; output?: string; state: StepState; at: number; /** Milliseconds it took, once over. */ took?: number };
/** What a waiting agent asks the owner. */
export type AgentAsk = { title: string; question: string; command?: string; host: HostId };

export type DashAgent = {
    /** The workspace's id, "chief", or "<workspace>.<sub-agent>". */
    id: string;
    kind: "chief" | "workspace" | "sub";
    /** A workspace's agent carries the workspace's title, a sub-agent its role. */
    name: string;
    /** As the model picker names it: "Opus 5.5". */
    model: string;
    harness: "Claude Code" | "OpenCode";
    /** Who started it: "chief" for a workspace's agent, the workspace's agent for a sub-agent. */
    parent: string | null;
    workspace: string | null;
    host: HostId;
    /** The Claude account it runs on (an id of `claudeAccounts`), or null through OpenRouter. */
    account: string | null;
    status: AgentStatus;
    /** What it works on. */
    task: string;
    /** The line of the workspace list: the last thing it said. */
    preview: string;
    ask?: AgentAsk;
    error?: string;
    started: number;
    ended?: number;
    /** Dollars today, at API prices, without its sub-agents. */
    cost: number;
    tokens: number;
    steps: AgentStep[];
};

const modelName = (id: string) => models.find((model) => model.id === id)?.name ?? id;
const harnessOf = (id: string): DashAgent["harness"] => (models.find((model) => model.id === id)?.agent === "OpenCode" ? "OpenCode" : "Claude Code");
const statusOf: Record<AgentState, AgentStatus> = { working: "running", "needs-you": "waiting", error: "failed", unread: "done", idle: "idle" };
/** The state of the workspace list, as the Dashboard says it. */
export const statusOfState = (state: AgentState): AgentStatus => statusOf[state];

/** What a step of the plan below holds: the tool, what it did, what came out, and the seconds it took. */
type StepSeed = [tool: ToolId, label: string, output?: string, seconds?: number];
type Plan = {
    model: string;
    task: string;
    /** Minutes ago. */
    started: number;
    ended?: number;
    cost: number;
    steps: StepSeed[];
    /** The step it is on (running), waits on (waiting) or broke on (failed). */
    last?: StepSeed;
    ask?: AgentAsk;
    error?: string;
    subs?: { role: string; task: string; started: number; ended?: number; cost: number; steps: StepSeed[]; last?: StepSeed }[];
};

/** What each workspace's agent did today. The words follow the workspace list and the chats of app/shared/data.ts. */
const plans: Record<string, Plan> = {
    "tie-break": {
        model: "opus-5.5",
        task: "Rank tied members 1, 1, 3",
        started: 28,
        cost: 2.94,
        steps: [
            ["read", "Read score-fight.ts", "web/lib/scoring/score-fight.ts, lines 1 to 46", 0.4],
            ["search", "Searched for competitionRank", "6 matches in 3 files", 0.3],
            ["edit", "Edited score-fight.ts", "web/lib/scoring/score-fight.ts\n+12 -3", 2.1],
            ["sub-agent", "Asked the test writer for 2 tests", "web/lib/scoring/score-fight.test.ts\n+18 -0", 164],
            ["bash", "Ran the scoring tests", "$ npm test -- lib/scoring\n14 passed", 3.1],
            ["sub-agent", "Asked the reviewer to read the diff", "1 note, no bug: older iPhone builds ignore the new field", 71],
        ],
        last: ["bash", "Start the dev server on Home Mac", "$ npm run dev -- --port 3000"],
        ask: { title: "Run a command", question: "Start the web app on Home Mac? You can then open the fight page at http://home-mac:3000 from your laptop or your phone.", command: "npm run dev -- --port 3000", host: "home" },
        subs: [
            { role: "test-writer", task: "Write the tests for a tie", started: 24, ended: 21, cost: 0.31, steps: [["read", "Read score-fight.ts", "web/lib/scoring/score-fight.ts", 0.4], ["edit", "Wrote 2 tests", "web/lib/scoring/score-fight.test.ts\n+18 -0", 6.2], ["bash", "Ran them", "$ npm test -- lib/scoring\n14 passed", 3.1]] },
            { role: "reviewer", task: "Review the diff before the pull request", started: 12, ended: 10, cost: 0.51, steps: [["bash", "Read the diff", "$ git diff origin/develop...\n3 files", 0.4], ["read", "Read database.ts", "web/lib/types/database.ts, lines 1 to 24", 0.3]] },
        ],
    },
    "ide-rebuild": {
        model: "fable-5.2",
        task: "Write the 20 design variants",
        started: 152,
        cost: 14.62,
        steps: [
            ["read", "Read the brief", "testing-ui/BRIEF.md, 87 lines", 0.5],
            ["read", "Read how v00 wires each feature", "app/variants/v00-dark-modern.tsx", 1.2],
            ["sub-agent", "Asked the researcher about Dockview", "Floating groups can be turned off with one option", 352],
            ["edit", "Wrote variant 9, Riviera", "app/variants/v09-riviera.tsx\n+1,318 -0", 244],
            ["bash", "Took the 7 screenshots of variant 9", "$ node shot.mjs v09\n7 files, no page error", 41],
            ["edit", "Wrote variant 10, Sorbet", "app/variants/v10-sorbet.tsx\n+1,274 -0", 231],
            ["bash", "Took the 7 screenshots of variant 10", "$ node shot.mjs v10\n7 files, no page error", 39],
        ],
        last: ["edit", "Writing variant 11 of 20, Graphite Dock", "app/variants/v11-graphite-dock.tsx"],
        subs: [
            { role: "researcher", task: "Read the Dockview docs on floating groups", started: 80, ended: 74, cost: 0.22, steps: [["web", "Read dockview.dev", "dockview.dev/docs/core/groups/floatingGroups", 5.1], ["web", "Read the 8.9 release notes", "disableFloatingGroups turns them off", 3.8]] },
            { role: "reviewer", task: "Review variant 10 against the brief", started: 6, cost: 2.3, steps: [["read", "Read the brief", "testing-ui/BRIEF.md", 0.5], ["read", "Read variant 10", "app/variants/v10-sorbet.tsx, 1,274 lines", 2.4]], last: ["read", "Looking at its 7 screenshots", "shots/v10-chat.png"] },
        ],
    },
    "voice-agent": {
        model: "sonnet-5.5",
        task: "Scan the headers of the GRIB2 files",
        started: 31,
        ended: 4,
        cost: 6.21,
        steps: [
            ["sub-agent", "Asked the researcher for the GRIB2 layout", "Section 4 holds the product definition", 297],
            ["read", "Read 3 sample files", "samples/gfs.t12z.pgrb2.0p25.f000", 1.8],
            ["edit", "Wrote scan_headers.py", "tools/scan_headers.py\n+142 -0", 9.4],
            ["bash", "Ran the scan", "$ uv run tools/scan_headers.py samples/\n1,204 messages, 0 unreadable", 71],
        ],
        subs: [{ role: "researcher", task: "Read the GRIB2 specification, section 4", started: 30, ended: 25, cost: 0.48, steps: [["web", "Read the WMO manual on codes", "Section 4, product definition templates", 6.3]] }],
    },
    strava: {
        model: "opus-5.5",
        task: "Keep Strava data inside its terms of service",
        started: 44,
        cost: 7.84,
        steps: [
            ["sub-agent", "Asked the researcher to read the API agreement", "Section 2.14: no data of one member shown to another", 241],
            ["search", "Searched for the webhook handlers", "9 matches in 4 files", 0.4],
            ["edit", "Edited the Strava webhook", "supabase/functions/strava-webhook/index.ts\n+64 -7", 5.8],
            ["supabase", "Reset the local database", "$ supabase db reset --local\n31 migrations applied", 21],
        ],
        last: ["bash", "Running the webhook replay tests", "$ npm test -- webhook-replay"],
        subs: [
            { role: "researcher", task: "Read Strava's API agreement", started: 43, ended: 39, cost: 0.26, steps: [["web", "Read strava.com/legal/api", "Sections 2 and 7", 7.9]] },
            { role: "test-writer", task: "Write the replay test for a deleted activity", started: 9, cost: 1.1, steps: [["read", "Read the webhook", "supabase/functions/strava-webhook/index.ts", 0.6], ["edit", "Wrote the fixture", "web/tests/fixtures/strava-delete.json\n+38 -0", 2.2]], last: ["edit", "Writing webhook-replay.test.ts", "web/tests/webhook-replay.test.ts"] },
        ],
    },
    f1: {
        model: "deepseek-v4.1",
        task: "Connect the live timing feed",
        started: 61,
        ended: 22,
        cost: 5.02,
        steps: [
            ["web", "Read the live timing protocol", "SignalR over a websocket, one topic per car", 8.2],
            ["edit", "Wrote the feed client", "src/feed/client.ts\n+5,630 -0, with the recorded fixtures", 96],
            ["bash", "Measured the connection", "$ pnpm bench feed\nfirst frame after 300 ms", 12],
        ],
    },
    scaleway: {
        model: "sonnet-5.5",
        task: "Set up auto scaling for the database",
        started: 47,
        ended: 38,
        cost: 0.74,
        steps: [
            ["read", "Read the Terraform plan", "infra/scaleway/database.tf", 0.7],
            ["edit", "Added the scaling rules", "infra/scaleway/database.tf\n+64 -2", 4.9],
        ],
        last: ["bash", "Listed the database instances", "$ scw rdb instance list\npermission denied on project voice-agent-prod"],
        error: "scw CLI: permission denied on project",
    },
    "admin-charts": {
        model: "sonnet-5.5",
        task: "Charts for the admin page",
        started: 118,
        ended: 60,
        cost: 2.05,
        steps: [
            ["edit", "Wrote the 3 charts", "web/app/admin/charts.tsx\n+86 -6", 38],
            ["bash", "Fixed the lint", "$ pnpm lint --fix\nno problem left", 6.4],
            ["github", "Opened pull request #449", "Admin charts, ready for review", 2.2],
        ],
    },
    "group-image": {
        model: "fable-5.2",
        task: "Resize group images on upload",
        started: 171,
        ended: 120,
        cost: 1.21,
        steps: [
            ["edit", "Resized on upload", "web/lib/images/resize.ts\n+43 -3", 22],
            ["github", "Opened pull request #448", "Group image sizes", 2.4],
            ["github", "Read the review of Bugbot", "1 comment: the 2x size is never used on the web", 1.1],
        ],
        subs: [{ role: "reviewer", task: "Review the resize before the pull request", started: 150, ended: 147, cost: 0.27, steps: [["bash", "Read the diff", "$ git diff origin/develop...\n2 files", 0.4]] }],
    },
    "part-5-cards": {
        model: "opus-5.5",
        task: "Build the cards A37 to E64",
        started: 130,
        cost: 11.3,
        steps: [
            ["read", "Read section 16 of the specification", "docs/spec/16-data.md", 0.9],
            ["edit", "Wrote card E61", "crates/bastion-work/src/cards/e61.rs\n+412 -9", 188],
            ["bash", "Ran the gate of E61", "$ ./gate.sh E61\npassed in 1 min 34 s", 94],
            ["edit", "Wrote card E62", "crates/bastion-work/src/cards/e62.rs\n+377 -4", 171],
            ["sub-agent", "Asked the reviewer to check E62", "E62 keeps its contract", 284],
            ["bash", "Ran the gate of E62", "$ ./gate.sh E62\npassed in 1 min 41 s", 101],
        ],
        last: ["edit", "Writing the checker of section 16", "tools/check_section_16.py"],
        subs: [
            { role: "reviewer", task: "Check card E62 against its contract", started: 31, ended: 26, cost: 0.62, steps: [["read", "Read the contract of E62", "contracts/E62.md", 0.5], ["read", "Read the card", "crates/bastion-work/src/cards/e62.rs", 1.9]] },
            { role: "test-writer", task: "Write the tests of the checker", started: 4, cost: 0.48, steps: [["read", "Read the checker", "tools/check_section_16.py", 0.6]], last: ["edit", "Writing test_check_section_16.py", "tools/test_check_section_16.py"] },
        ],
    },
    "proto-compat": {
        model: "deepseek-v4.1",
        task: "Check the schema against the frozen one",
        started: 26,
        ended: 9,
        cost: 1.86,
        steps: [
            ["read", "Read the frozen schema", "proto/frozen/bastion.v1.binpb", 0.8],
            ["edit", "Wrote the check", "tools/proto_compat.py\n+4,028 -71, with the recorded cases", 64],
            ["bash", "Ran the check", "$ python tools/proto_compat.py\n0 breaking changes", 4.1],
        ],
        last: ["bash", "Committed the check", "$ git commit -am \"Proto compat\"\n2 files of __pycache__ went in with it"],
        error: "Committed two __pycache__ files by mistake",
    },
    "part-4-build": { model: "fable-5.2", task: "Build the skeleton of part 4", started: 3020, ended: 2890, cost: 0, steps: [["github", "Opened pull request #12", "163 files, 1 test fails", 3.1]] },
    police: { model: "opus-5.5", task: "Glossary of the Police Nationale", started: 8800, ended: 8700, cost: 0, steps: [] },
    fifty: { model: "sonnet-5.5", task: "Remove the cap of 50 members", started: 10200, ended: 10100, cost: 0, steps: [] },
    blend: { model: "grok-4.7", task: "Replace Blend", started: 11700, ended: 11600, cost: 0, steps: [] },
};

/** Gives the seeded steps their times: finished ones spread from the start, the last one at the end. */
function stepsOf(id: string, plan: Pick<Plan, "started" | "ended" | "steps" | "last">, lastState: StepState): AgentStep[] {
    const next = seeded(id);
    const from = ago(plan.started);
    const until = plan.ended !== undefined ? ago(plan.ended) : NOW;
    const count = plan.steps.length + (plan.last ? 1 : 0);
    const steps: AgentStep[] = plan.steps.map(([tool, label, output, seconds], index) => ({ id: `${id}.${index + 1}`, tool, label, output, state: "done", at: Math.round(from + ((until - from) * (index + next() * 0.5)) / Math.max(count, 1)), took: Math.round((seconds ?? 1) * 1000) }));
    if (plan.last) {
        const [tool, label, output] = plan.last;
        const at = lastState === "waiting" ? ago(1) : lastState === "failed" ? until : Math.round(from + ((until - from) * (count - 0.6)) / count);
        steps.push({ id: `${id}.${count}`, tool, label, output, state: lastState, at });
    }
    return steps;
}

const subRole = new Map(subAgents.map((sub) => [sub.name, sub]));
const subModel: Record<string, string> = { opus: "opus-5.5", sonnet: "sonnet-5.5", "deepseek-v4.1": "deepseek-v4.1" };
const roleName: Record<string, string> = { reviewer: "Reviewer", "test-writer": "Test writer", researcher: "Researcher" };
const tokensOf = (id: string, cost: number) => Math.round(cost * (38_000 + seeded(`${id}.tokens`)() * 24_000));

function agentOf(workspace: Workspace): DashAgent[] {
    const plan = plans[workspace.id];
    const status = statusOf[workspace.agent];
    const lastState: StepState = status === "waiting" ? "waiting" : status === "failed" ? "failed" : "running";
    const account = harnessOf(plan.model) === "OpenCode" ? null : workspace.org === "work" ? "a" : "b";
    const lead: DashAgent = {
        id: workspace.id,
        kind: "workspace",
        name: workspace.title,
        model: modelName(plan.model),
        harness: harnessOf(plan.model),
        parent: "chief",
        workspace: workspace.id,
        host: workspace.host,
        account,
        status,
        task: plan.task,
        preview: workspace.preview,
        ask: status === "waiting" ? plan.ask : undefined,
        error: status === "failed" ? plan.error : undefined,
        started: ago(plan.started),
        ended: plan.ended !== undefined ? ago(plan.ended) : undefined,
        cost: plan.cost,
        tokens: tokensOf(workspace.id, plan.cost),
        steps: stepsOf(workspace.id, plan, lastState),
    };
    const subs = (plan.subs ?? []).map((sub): DashAgent => {
        const id = `${workspace.id}.${sub.role}`;
        const model = subModel[subRole.get(sub.role)?.model ?? "sonnet"];
        const running = sub.ended === undefined;
        return {
            id,
            kind: "sub",
            name: roleName[sub.role] ?? sub.role,
            model: modelName(model),
            harness: harnessOf(model),
            parent: workspace.id,
            workspace: workspace.id,
            host: workspace.host,
            account: harnessOf(model) === "OpenCode" ? null : account ?? "b",
            status: running ? "running" : "done",
            task: sub.task,
            preview: sub.last?.[1] ?? sub.steps.at(-1)?.[1] ?? sub.task,
            started: ago(sub.started),
            ended: running ? undefined : ago(sub.ended ?? 0),
            cost: sub.cost,
            tokens: tokensOf(id, sub.cost),
            steps: stepsOf(id, sub, "running"),
        };
    });
    return [lead, ...subs];
}

/** Chief: the main agent, over every workspace's agent. It reads what they report and sorts what needs the owner. */
export const chief: DashAgent = {
    id: "chief",
    kind: "chief",
    name: "Chief",
    model: modelName("fable-5.2"),
    harness: "Claude Code",
    parent: null,
    workspace: null,
    host: "home",
    account: "b",
    status: "running",
    task: "Watch every workspace and sort what needs you",
    preview: "Reading what the agents report",
    started: ago(612),
    cost: 1.92,
    tokens: tokensOf("chief", 1.92),
    steps: [
        { id: "chief.1", tool: "read", label: "Read the failure of the schema check", output: "Two __pycache__ files went into a commit", state: "done", at: ago(9), took: 700 },
        { id: "chief.2", tool: "read", label: "Read the report of Voice agent call architecture", output: "The scan is done: 1,204 messages, none unreadable", state: "done", at: ago(4), took: 900 },
        { id: "chief.3", tool: "read", label: "Passed on the question of Standings tie-break", output: "It wants to run npm run dev -- --port 3000 on Home Mac", state: "done", at: ago(1), took: 400 },
        { id: "chief.4", tool: "read", label: "Reading what the agents report", state: "running", at: ago(0.5) },
    ],
};

/** Every agent: Chief, the agent of each workspace, and the sub-agents they started today. */
export const agents: DashAgent[] = [chief, ...workspaces.flatMap(agentOf)];
export const agentById = new Map(agents.map((agent) => [agent.id, agent]));
export const workspaceById = new Map(workspaces.map((workspace) => [workspace.id, workspace]));
const urgency: AgentStatus[] = ["waiting", "failed", "running", "done", "idle", "paused", "stopped"];
/**
 * The workspaces' agents that worked today, the ones that need the owner first. The order is fixed at "now",
 * so a card keeps its place when its agent is answered.
 */
export const leadIds: string[] = agents
    .filter((agent) => agent.kind === "workspace" && agent.started > ago(12 * 60))
    .sort((a, b) => urgency.indexOf(a.status) - urgency.indexOf(b.status))
    .map((agent) => agent.id);
/** The sub-agents an agent started, oldest first. */
export const subsOf = (id: string, among: DashAgent[] = agents) => among.filter((agent) => agent.parent === id);
/** An agent's cost with its sub-agents. */
export const branchCost = (id: string, among: DashAgent[] = agents): number => among.filter((agent) => agent.id === id || agent.parent === id).reduce((sum, agent) => sum + agent.cost, 0);

const builtIn: ToolId[] = ["read", "search", "edit", "bash", "web", "sub-agent"];
const subTools: Record<string, ToolId[]> = { Reviewer: ["read", "search", "bash"], "Test writer": ["read", "search", "edit", "bash"], Researcher: ["read", "search", "web"] };
/** The tools an agent may use. A workspace's agent has the built-in ones, and the MCP servers its repository names. */
export function toolsOf(agent: DashAgent): ToolId[] {
    if (agent.kind === "chief") return ["read", "search", "sub-agent"];
    if (agent.kind === "sub") return subTools[agent.name] ?? ["read", "search"];
    const repo = workspaceById.get(agent.id)?.repo;
    return [...builtIn, ...(repo === "fitfight" ? (["github", "supabase"] as ToolId[]) : repo === "bastion" ? (["github"] as ToolId[]) : [])];
}

// What happened since the owner last looked ---------------------------------------------------------------------------------

export type DashEvent = { id: string; agent: string; at: number; kind: "done" | "needs" | "failed"; title: string; /** Several things at once. */ count?: number };

export const events: DashEvent[] = [
    { id: "e01", agent: "group-image", at: ago(148), kind: "done", title: "Group images resize on upload" },
    { id: "e02", agent: "part-5-cards", at: ago(141), kind: "done", title: "Card E61 passed its gate" },
    { id: "e03", agent: "group-image", at: ago(120), kind: "done", title: "Bugbot left 1 comment on pull request #448" },
    { id: "e04", agent: "ide-rebuild", at: ago(96), kind: "done", title: "Variant 9, Riviera, is written", count: 2 },
    { id: "e05", agent: "ide-rebuild.researcher", at: ago(74), kind: "done", title: "Dockview can turn floating groups off" },
    { id: "e06", agent: "admin-charts", at: ago(60), kind: "done", title: "Pull request #449 is ready for review" },
    { id: "e07", agent: "part-5-cards", at: ago(52), kind: "done", title: "Card E62 passed its gate", count: 2 },
    { id: "e08", agent: "scaleway", at: ago(38), kind: "failed", title: "scw CLI: permission denied on project" },
    { id: "e09", agent: "ide-rebuild", at: ago(34), kind: "done", title: "Variant 10, Sorbet, is written", count: 2 },
    { id: "e10", agent: "f1", at: ago(22), kind: "done", title: "Live timing feed connects in 300 ms" },
    { id: "e11", agent: "tie-break", at: ago(14), kind: "done", title: "Ties rank 1, 1, 3 and 14 tests pass", count: 3 },
    { id: "e12", agent: "proto-compat", at: ago(9), kind: "failed", title: "Committed two __pycache__ files by mistake" },
    { id: "e13", agent: "voice-agent", at: ago(4), kind: "done", title: "GRIB2 headers scan done, 1,204 messages" },
    { id: "e14", agent: "tie-break", at: ago(1), kind: "needs", title: "Start the dev server on Home Mac" },
];

// Runs: what each agent worked on over the last hours, for a timeline with a lane per agent --------------------------------

export type Run = { id: string; agent: string; title: string; status: "done" | "running" | "waiting" | "failed"; start: number; end?: number; /** The agent that got its result. */ handoffTo?: string; summary?: string; tools: ToolId[] };

export const runs: Run[] = [
    { id: "r01", agent: "ide-rebuild", title: "Variant 9, Riviera", status: "done", start: ago(152), end: ago(96), summary: "1,318 lines, 7 screenshots", tools: ["read", "edit", "bash"] },
    { id: "r02", agent: "ide-rebuild", title: "Variant 10, Sorbet", status: "done", start: ago(95), end: ago(34), summary: "1,274 lines, 7 screenshots", tools: ["edit", "bash"] },
    { id: "r03", agent: "ide-rebuild", title: "Variant 11, Graphite Dock", status: "running", start: ago(33), tools: ["edit"] },
    { id: "r04", agent: "part-5-cards", title: "Card E61", status: "done", start: ago(130), end: ago(96), summary: "Passed its gate", tools: ["read", "edit", "bash"] },
    { id: "r05", agent: "part-5-cards", title: "Card E62", status: "done", start: ago(95), end: ago(52), summary: "Passed its gate", tools: ["edit", "sub-agent", "bash"] },
    { id: "r06", agent: "part-5-cards", title: "Checker of section 16", status: "running", start: ago(51), tools: ["edit", "sub-agent"] },
    { id: "r07", agent: "strava", title: "Webhook inside the terms", status: "done", start: ago(44), end: ago(15), summary: "64 lines, the local database reset", tools: ["sub-agent", "search", "edit", "supabase"] },
    { id: "r08", agent: "strava", title: "Webhook replay tests", status: "running", start: ago(14), tools: ["bash", "sub-agent"] },
    { id: "r09", agent: "tie-break", title: "Tie-break rule", status: "done", start: ago(28), end: ago(14), summary: "Ties rank 1, 1, 3. 14 tests pass", tools: ["read", "search", "edit", "sub-agent", "bash"] },
    { id: "r10", agent: "tie-break", title: "Review before merge", status: "done", start: ago(12), end: ago(10), summary: "1 note, no bug", tools: ["sub-agent"] },
    { id: "r11", agent: "tie-break", title: "Start the dev server", status: "waiting", start: ago(1), tools: ["bash"] },
    { id: "r12", agent: "voice-agent", title: "GRIB2 headers scan", status: "done", start: ago(31), end: ago(4), summary: "1,204 messages, none unreadable", tools: ["sub-agent", "read", "edit", "bash"] },
    { id: "r13", agent: "f1", title: "Live timing feed", status: "done", start: ago(61), end: ago(22), summary: "First frame after 300 ms", tools: ["web", "edit", "bash"] },
    { id: "r14", agent: "scaleway", title: "Auto scaling rules", status: "failed", start: ago(47), end: ago(38), summary: "scw CLI: permission denied on project", tools: ["read", "edit", "bash"] },
    { id: "r15", agent: "proto-compat", title: "Schema check", status: "failed", start: ago(26), end: ago(9), summary: "Committed two __pycache__ files by mistake", tools: ["read", "edit", "bash"] },
    { id: "r16", agent: "admin-charts", title: "Admin charts", status: "done", start: ago(118), end: ago(60), summary: "Pull request #449", tools: ["edit", "bash", "github"] },
    { id: "r17", agent: "group-image", title: "Group image sizes", status: "done", start: ago(171), end: ago(120), summary: "Pull request #448, 1 comment", tools: ["edit", "github"] },
];

// Today in numbers --------------------------------------------------------------------------------------------------------

/** One quarter of an hour of work: tool calls, tokens and dollars across every agent. */
export type Slice = { at: number; calls: number; tokens: number; cost: number };

/** The last 12 hours in quarters of an hour, oldest first. The day starts slowly at 9:00 and is busiest now. */
export const activity: Slice[] = (() => {
    const next = seeded("activity");
    const total = agents.reduce((sum, agent) => sum + agent.cost, 0);
    const weights = Array.from({ length: 48 }, (_, index) => {
        const hour = 6.75 + index / 4;
        const busy = hour < 9 ? 0.04 : hour < 12.5 ? 0.7 : hour < 14 ? 0.25 : hour < 16 ? 0.8 : 1.15;
        return busy * (0.6 + next() * 0.8);
    });
    const sum = weights.reduce((a, b) => a + b, 0);
    return weights.map((weight, index) => {
        const cost = (total * weight) / sum;
        return { at: ago((47 - index) * 15), calls: Math.round(cost * (9 + next() * 5)), tokens: Math.round(cost * 49_000), cost: Math.round(cost * 100) / 100 };
    });
})();

/** A part of a total: a workspace's share of the dollars. */
export type Share = { id: string; label: string; value: number };
const weekTotal = 318.4;
/**
 * Dollars at API prices by workspace. Today comes from the agents above (each with its sub-agents). The week keeps
 * the shares of Settings, Usage (`usageByWorkspace`). `change` is the percent against the day or the week before.
 */
export const spend: Record<"today" | "week", { parts: Share[]; change: number }> = {
    today: { parts: [{ id: "chief", label: "Chief", value: chief.cost }, ...leadIds.map((id) => ({ id, label: agentById.get(id)?.name ?? id, value: Math.round(branchCost(id) * 100) / 100 }))].sort((a, b) => b.value - a.value), change: 8.2 },
    week: { parts: usageByWorkspace.map((item) => ({ id: workspaces.find((workspace) => workspace.title === item.title)?.id ?? item.title, label: item.title, value: Math.round(weekTotal * item.share) / 100 })), change: -3.4 },
};

/** The day so far. Lines come from the workspaces that moved today. */
export const today = (() => {
    const moved = workspaces.filter((workspace) => workspace.status !== "done" && !["Fri"].includes(workspace.updated));
    return {
        cost: Math.round(agents.reduce((sum, agent) => sum + agent.cost, 0) * 100) / 100,
        tokens: agents.reduce((sum, agent) => sum + agent.tokens, 0),
        calls: activity.reduce((sum, slice) => sum + slice.calls, 0),
        added: moved.reduce((sum, workspace) => sum + workspace.added, 0),
        removed: moved.reduce((sum, workspace) => sum + workspace.removed, 0),
        workspaces: moved.length,
    };
})();
