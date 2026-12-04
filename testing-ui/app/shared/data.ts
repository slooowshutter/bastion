// One source of truth for every design. Variants only change how this looks.

import { fitfightEnv } from "./env-samples";

export type WorkspaceStatus = "in-progress" | "in-review" | "done";
export type AgentState = "working" | "needs-you" | "idle" | "unread" | "error";
export type HostId = "home" | "this" | "work";

export type Host = { id: HostId; name: string; short: string; color: string };

export const hosts: Record<HostId, Host> = {
    home: { id: "home", name: "Home Mac", short: "Home", color: "#89D185" },
    this: { id: "this", name: "This Mac", short: "This", color: "#3794FF" },
    work: { id: "work", name: "Work Mac", short: "Work", color: "#CCA700" },
};

export type Organization = { id: string; name: string; initial: string; account: string; usage: number };

export const organizations: Organization[] = [
    { id: "personal", name: "Personal", initial: "P", account: "Claude account b", usage: 21 },
    { id: "work", name: "Work", initial: "W", account: "Claude account a", usage: 4 },
];

export type Workspace = {
    id: string;
    title: string;
    repo: string;
    branch: string;
    status: WorkspaceStatus;
    agent: AgentState;
    added: number;
    removed: number;
    host: HostId;
    org: string;
    updated: string;
    preview: string;
    pr?: number;
};

export const statusGroups: { id: WorkspaceStatus; label: string }[] = [
    { id: "in-progress", label: "In progress" },
    { id: "in-review", label: "In review" },
    { id: "done", label: "Done" },
];

export const agentStateLabels: Record<AgentState, string> = {
    working: "Working",
    "needs-you": "Needs you",
    idle: "Idle",
    unread: "Unread",
    error: "Error",
};

export const workspaces: Workspace[] = [
    {
        id: "tie-break",
        title: "Standings tie-break",
        repo: "fitfight",
        branch: "bern/standings-tie-break",
        status: "in-progress",
        agent: "needs-you",
        added: 26,
        removed: 2,
        host: "home",
        org: "personal",
        updated: "now",
        preview: "Can I start the dev server on Home Mac?",
    },
    {
        id: "ide-rebuild",
        title: "Conductor IDE rebuild",
        repo: "bastion",
        branch: "bern/conductor-ide-rebuild",
        status: "in-progress",
        agent: "working",
        added: 61,
        removed: 3,
        host: "home",
        org: "personal",
        updated: "1m",
        preview: "Writing the 20 design variants",
    },
    {
        id: "voice-agent",
        title: "Voice agent call architecture",
        repo: "voice-agent",
        branch: "amman-v2/voice-agent-call-architecture",
        status: "in-progress",
        agent: "unread",
        added: 595,
        removed: 5,
        host: "work",
        org: "work",
        updated: "4m",
        preview: "GRIB2 headers scan done, 1,204 messages",
    },
    {
        id: "strava",
        title: "Strava TOS workaround",
        repo: "fitfight",
        branch: "bern/strava-tos",
        status: "in-progress",
        agent: "working",
        added: 90,
        removed: 7,
        host: "home",
        org: "personal",
        updated: "6m",
        preview: "Running the webhook replay tests",
    },
    {
        id: "f1",
        title: "F1 realtime dashboard",
        repo: "pitlane",
        branch: "bern/f1-realtime",
        status: "in-progress",
        agent: "idle",
        added: 5630,
        removed: 0,
        host: "home",
        org: "personal",
        updated: "22m",
        preview: "Live timing feed connects in 300 ms",
    },
    {
        id: "scaleway",
        title: "Scaleway auto scaling database",
        repo: "voice-agent",
        branch: "amman-v2/scaleway-autoscale",
        status: "in-progress",
        agent: "error",
        added: 64,
        removed: 2,
        host: "work",
        org: "work",
        updated: "38m",
        preview: "scw CLI: permission denied on project",
    },
    {
        id: "admin-charts",
        title: "Admin charts",
        repo: "fitfight",
        branch: "bern/admin-charts",
        status: "in-review",
        agent: "idle",
        added: 86,
        removed: 6,
        host: "home",
        org: "personal",
        updated: "1h",
        preview: "PR #449 is ready for review",
        pr: 449,
    },
    {
        id: "group-image",
        title: "Group image sizes",
        repo: "fitfight",
        branch: "bern/group-image-sizes",
        status: "in-review",
        agent: "unread",
        added: 43,
        removed: 3,
        host: "home",
        org: "personal",
        updated: "2h",
        preview: "Bugbot left 1 comment",
        pr: 448,
    },
    {
        id: "police",
        title: "Police Nationale glossary",
        repo: "voice-agent",
        branch: "amman-v2/glossary",
        status: "done",
        agent: "idle",
        added: 4087,
        removed: 10,
        host: "work",
        org: "work",
        updated: "Mon",
        preview: "Merged",
    },
    {
        id: "fifty",
        title: "50+ people challenge",
        repo: "fitfight",
        branch: "bern/remove-member-cap",
        status: "done",
        agent: "idle",
        added: 65,
        removed: 9,
        host: "home",
        org: "personal",
        updated: "Sun",
        preview: "Merged into develop",
        pr: 446,
    },
    {
        id: "blend",
        title: "Blend replacement",
        repo: "blend",
        branch: "bern/blend-replacement",
        status: "done",
        agent: "idle",
        added: 2793,
        removed: 6,
        host: "this",
        org: "personal",
        updated: "Sat",
        preview: "Merged",
    },
    // Real branches of this repo, from git history (projects-history.ts): the stress cases.
    {
        id: "part-4-build",
        title: "Part 4 skeleton",
        repo: "bastion",
        branch: "roseau/part-4-bastion-build",
        status: "in-review",
        agent: "unread",
        added: 32938,
        removed: 4209,
        host: "this",
        org: "work",
        updated: "Fri",
        preview: "PR #12 is open, 163 files, 1 test fails",
        pr: 12,
    },
    {
        id: "part-5-cards",
        title: "Part 5 cards A37 to E64",
        repo: "bastion",
        branch: "athens-v1/part-5-bastion-build",
        status: "in-progress",
        agent: "working",
        added: 8268,
        removed: 57,
        host: "home",
        org: "work",
        updated: "2m",
        preview: "Writing the checker of section 16",
    },
    {
        id: "proto-compat",
        title: "Schema check against a frozen schema",
        repo: "bastion",
        branch: "card/E710",
        status: "in-progress",
        agent: "error",
        added: 4028,
        removed: 71,
        host: "this",
        org: "work",
        updated: "9m",
        preview: "Committed two __pycache__ files by mistake",
    },
];

export const activeWorkspaceId = "tie-break";

// Chats ----------------------------------------------------------------------

export type ToolCall =
    | { kind: "read"; path: string; lines: string }
    | { kind: "search"; query: string; hits: number }
    | { kind: "edit"; path: string; added: number; removed: number }
    | { kind: "bash"; command: string; result: string; ok: boolean; seconds: number }
    /** A call through a tool of the workspace's project (Dashboard → Projects): Jira, Notion, Supabase. `tool` is its id there. */
    | { kind: "app"; tool: string; verb: string; target: string; result?: string };

export type ChatBlock =
    | { type: "text"; text: string }
    | { type: "thinking"; text: string; seconds: number }
    | { type: "tools"; summary: string; calls: ToolCall[] }
    | { type: "approval"; title: string; command: string; host: HostId };

export type ChatMessage = {
    id: string;
    role: "user" | "agent";
    time: string;
    blocks: ChatBlock[];
    seconds?: number;
    /** Pages the agent made in this message (app/shared/artifacts.tsx), shown as cards under its words. */
    artifacts?: string[];
};

export type Chat = {
    id: string;
    title: string;
    model: string;
    state: AgentState;
    messages: ChatMessage[];
};

// In text, `code` is inline code and [[path:line]] is a file link that opens the editor.
export const chats: Chat[] = [
    {
        id: "tie-rule",
        title: "Tie-break rule",
        model: "Opus 5.5",
        state: "needs-you",
        messages: [
            {
                id: "m1",
                role: "user",
                time: "2:14 PM",
                blocks: [
                    {
                        type: "text",
                        text: "Two people with 9,000 steps both show #1 but the next person shows #2. It should be 1, 1, 3. And when two people tie, sort them the same way every time.",
                    },
                ],
            },
            {
                id: "m2",
                role: "agent",
                time: "2:15 PM",
                seconds: 48,
                blocks: [
                    { type: "thinking", text: "The rank counts members with a total greater or equal. That puts a tie at the wrong place.", seconds: 6 },
                    {
                        type: "tools",
                        summary: "5 tool calls",
                        calls: [
                            { kind: "app", tool: "supabase", verb: "Queried", target: "standings of fight 2184", result: "3 tied at 9,000" },
                            { kind: "read", path: "web/lib/scoring/score-fight.ts", lines: "1-46" },
                            { kind: "search", query: "competitionRank", hits: 6 },
                            { kind: "edit", path: "web/lib/scoring/score-fight.ts", added: 12, removed: 3 },
                            { kind: "edit", path: "web/lib/scoring/score-fight.test.ts", added: 18, removed: 0 },
                        ],
                    },
                    {
                        type: "text",
                        text: "Fixed. `competitionRank` in [[web/lib/scoring/score-fight.ts:15]] now counts only the people above you, then adds one. Two people at 9,000 are both #1, and the next person is #3.",
                    },
                    {
                        type: "text",
                        text: "- Ties now sort by user id, so the order never jumps between refreshes.\n- Each row has a new `tiedWith` count. The standings route sends it as `tied` in [[web/app/api/v1/fights/[id]/standings/route.ts:19]].\n- 2 new tests in [[web/lib/scoring/score-fight.test.ts:5]].",
                    },
                    {
                        type: "tools",
                        summary: "Ran the scoring tests",
                        calls: [{ kind: "bash", command: "npm test -- lib/scoring", result: "14 passed", ok: true, seconds: 3.1 }],
                    },
                ],
                artifacts: ["tie-break"],
            },
            {
                id: "m3",
                role: "user",
                time: "2:21 PM",
                blocks: [{ type: "text", text: "Nice. Start the dev server so I can check the fight page on my laptop." }],
            },
            {
                id: "m4",
                role: "agent",
                time: "2:21 PM",
                blocks: [
                    { type: "text", text: "I want to start the web app on Home Mac. You can open it at `http://home-mac:3000` from this laptop or your phone." },
                    { type: "approval", title: "Run a command", command: "npm run dev -- --port 3000", host: "home" },
                ],
            },
            {
                id: "m5",
                role: "user",
                time: "2:38 PM",
                blocks: [{ type: "text", text: "Also make me a small page that races three fast models on one prompt, through OpenRouter. I want to show it in a demo." }],
            },
            {
                id: "m6",
                role: "agent",
                time: "2:40 PM",
                seconds: 48,
                blocks: [
                    {
                        type: "text",
                        text: "Here it is. The page names your OpenRouter key and asks Bastion to make each call with it, so the key never goes into the page. The first time it calls, Bastion asks you, with a cap in dollars for each day.",
                    },
                ],
                artifacts: ["model-race"],
            },
        ],
    },
    {
        id: "review",
        title: "Review before merge",
        model: "Fable 5.2",
        state: "idle",
        messages: [
            {
                id: "r1",
                role: "user",
                time: "2:30 PM",
                blocks: [{ type: "text", text: "Review the diff before I open the PR. Only real bugs." }],
            },
            {
                id: "r2",
                role: "agent",
                time: "2:31 PM",
                seconds: 71,
                blocks: [
                    {
                        type: "tools",
                        summary: "3 tool calls",
                        calls: [
                            { kind: "bash", command: "git diff origin/develop...", result: "3 files", ok: true, seconds: 0.4 },
                            { kind: "read", path: "web/lib/scoring/score-fight.ts", lines: "1-46" },
                            { kind: "read", path: "web/lib/types/database.ts", lines: "1-24" },
                        ],
                    },
                    { type: "text", text: "1 real issue, 1 note." },
                    {
                        type: "text",
                        text: "- **Bug:** older iPhone builds decode `rank` only. The new `tied` field is safe, because the app ignores unknown keys. No change needed.\n- **Note:** `civilDayKey` in [[web/lib/scoring/civil-day.ts:4]] builds a formatter per time zone and keeps it. That is fine for 400 zones.",
                    },
                ],
            },
        ],
    },
    {
        id: "copy",
        title: "Tie badge copy",
        model: "Sonnet 5.5",
        state: "idle",
        messages: [
            {
                id: "c1",
                role: "user",
                time: "2:40 PM",
                blocks: [{ type: "text", text: "What should the badge say when two people tie?" }],
            },
            {
                id: "c2",
                role: "agent",
                time: "2:40 PM",
                seconds: 9,
                blocks: [
                    {
                        type: "text",
                        text: "Three options, shortest first:\n- **Tied** next to the rank.\n- **=1** like a race result.\n- **Tied with Ana** when only two people share the place.",
                    },
                ],
            },
        ],
    },
];

// Models ---------------------------------------------------------------------

export type Model = { id: string; name: string; agent: "Claude Code" | "OpenCode" | "Codex"; note: string };

export const models: Model[] = [
    { id: "opus-5.5", name: "Opus 5.5", agent: "Claude Code", note: "Best for hard work" },
    { id: "fable-5.2", name: "Fable 5.2", agent: "Claude Code", note: "Most capable" },
    { id: "sonnet-5.5", name: "Sonnet 5.5", agent: "Claude Code", note: "Fast and good" },
    { id: "deepseek-v4.1", name: "DeepSeek V4.1 Flash", agent: "OpenCode", note: "1,000 tokens per second" },
    { id: "grok-4.7", name: "Grok 4.7 High Fast", agent: "OpenCode", note: "Through OpenRouter" },
];

export const efforts = ["Low", "Medium", "High", "Extra high", "Max"] as const;
export type Effort = (typeof efforts)[number];

// Files ----------------------------------------------------------------------

export type GitMark = "M" | "A" | "U";

export type TreeNode = { name: string; path: string; kind: "dir" | "file"; mark?: GitMark; children?: TreeNode[] };

export const fileContents: Record<string, string> = {
    "web/lib/scoring/score-fight.ts": `import type { FightMember, OutcomeRule } from "@/lib/types/database";
import { civilDayKey } from "./civil-day";

export type ScoreMemberResult = {
    userId: string;
    currentValue: number;
    rank: number;
    tiedWith: number;
    hitGoal: boolean;
    syncedToday: boolean;
};

// Members with the same total share a rank. The next rank skips
// the tied places, so 1, 1, 3 (standard competition ranking).
export function competitionRank(value: number, values: number[]): number {
    return values.filter((other) => other > value).length + 1;
}

export function scoreFight(
    members: FightMember[],
    rule: OutcomeRule,
    now: Date,
): ScoreMemberResult[] {
    const today = civilDayKey(now, rule.timeZone);
    const values = members.map((member) => member.steps);

    return members
        .map((member) => {
            const rank = competitionRank(member.steps, values);
            const tiedWith = values.filter((other) => other === member.steps).length - 1;
            return {
                userId: member.userId,
                currentValue: member.steps,
                rank,
                tiedWith,
                hitGoal: rule.goal !== null && member.steps >= rule.goal,
                syncedToday: member.lastSyncDay === today,
            };
        })
        .sort((a, b) => a.rank - b.rank || a.userId.localeCompare(b.userId));
}

export function leaders(results: ScoreMemberResult[]): ScoreMemberResult[] {
    return results.filter((row) => row.rank === 1);
}
`,
    "web/lib/types/database.ts": `export type OutcomeRule = {
    metric: "steps";
    goal: number | null;
    timeZone: string;
    endsAt: string;
};

export type FightMember = {
    userId: string;
    username: string;
    steps: number;
    lastSyncDay: string | null;
};

export type FightRow = {
    id: string;
    name: string | null;
    loserAction: string | null;
    createdAt: string;
    rule: OutcomeRule;
};
`,
    "web/lib/scoring/civil-day.ts": `const formatters = new Map<string, Intl.DateTimeFormat>();

// The day a person sees on their own phone, not the UTC day.
export function civilDayKey(date: Date, timeZone: string): string {
    let formatter = formatters.get(timeZone);
    if (!formatter) {
        formatter = new Intl.DateTimeFormat("en-CA", {
            timeZone,
            year: "numeric",
            month: "2-digit",
            day: "2-digit",
        });
        formatters.set(timeZone, formatter);
    }
    return formatter.format(date);
}
`,
    "web/lib/scoring/score-fight.test.ts": `import { test } from "node:test";
import assert from "node:assert/strict";
import { competitionRank, scoreFight } from "./score-fight";

test("tied members share a rank", () => {
    assert.equal(competitionRank(9000, [9000, 9000, 4000]), 1);
    assert.equal(competitionRank(4000, [9000, 9000, 4000]), 3);
});

test("ties sort by user id", () => {
    const rule = { metric: "steps", goal: null, timeZone: "Europe/Paris", endsAt: "2026-11-14" } as const;
    const rows = scoreFight(
        [
            { userId: "rad", username: "rad", steps: 9000, lastSyncDay: null },
            { userId: "ana", username: "ana", steps: 9000, lastSyncDay: null },
        ],
        rule,
        new Date("2026-11-11T12:00:00Z"),
    );
    assert.deepEqual(rows.map((row) => row.userId), ["ana", "rad"]);
    assert.equal(rows[0].tiedWith, 1);
});
`,
    "web/app/api/v1/fights/[id]/standings/route.ts": `import { apiRoute } from "@/lib/http";
import { scoreFight } from "@/lib/scoring/score-fight";
import { readFight, readMembers } from "@/lib/supabase/queries/fights-supabase-query";

export const GET = apiRoute(async (request, context: { params: Promise<{ id: string }> }) => {
    const { id } = await context.params;
    const fight = await readFight(id);
    const members = await readMembers(id);
    const standings = scoreFight(members, fight.rule, new Date());

    return Response.json({
        fightId: fight.id,
        name: fight.name,
        standings: standings.map((row) => ({
            userId: row.userId,
            steps: row.currentValue,
            rank: row.rank,
            tied: row.tiedWith > 0,
        })),
    });
});
`,
    "web/lib/http.ts": `export class ApiError extends Error {
    constructor(
        readonly status: number,
        message: string,
    ) {
        super(message);
    }
}

export function apiRoute<C>(handler: (request: Request, context: C) => Promise<Response>) {
    return async (request: Request, context: C) => {
        try {
            return await handler(request, context);
        } catch (error) {
            if (error instanceof ApiError) {
                return Response.json({ error: error.message }, { status: error.status });
            }
            throw error;
        }
    };
}
`,
    "web/lib/supabase/queries/fights-supabase-query.ts": `import type { FightMember, FightRow } from "@/lib/types/database";
import { supabase } from "../server";

export async function readFight(id: string): Promise<FightRow> {
    const { data, error } = await supabase.from("fights").select("*").eq("id", id).single();
    if (error) throw error;
    return data;
}

export async function readMembers(id: string): Promise<FightMember[]> {
    const { data, error } = await supabase
        .from("fight_members")
        .select("user_id, username, steps, last_sync_day")
        .eq("fight_id", id);
    if (error) throw error;
    return data.map((row) => ({
        userId: row.user_id,
        username: row.username,
        steps: row.steps,
        lastSyncDay: row.last_sync_day,
    }));
}
`,
    "web/package.json": `{
    "name": "fitfight-web",
    "private": true,
    "scripts": {
        "dev": "next dev --hostname 0.0.0.0",
        "test": "tsx --test lib/**/*.test.ts",
        "typecheck": "tsc --noEmit"
    }
}
`,
    "AGENTS.md": `# FitFight for agents

Read this first, then docs/.

## Hard rules

- Never open a pull request unless Marc asks for one.
- Never delete data.
- Design tokens live in docs/design/source/tokens.json.
`,
    ...fitfightEnv,
};

function file(path: string, mark?: GitMark): TreeNode {
    return { name: path.split("/").pop() ?? path, path, kind: "file", mark };
}

function dir(path: string, children: TreeNode[] = []): TreeNode {
    return { name: path.split("/").pop() ?? path, path, kind: "dir", children };
}

export const fileTree: TreeNode[] = [
    dir(".github"),
    dir("FitFight"),
    dir("docs"),
    dir("supabase"),
    dir("web", [
        dir("web/app", [
            dir("web/app/api", [
                dir("web/app/api/v1", [
                    dir("web/app/api/v1/fights", [
                        dir("web/app/api/v1/fights/[id]", [
                            dir("web/app/api/v1/fights/[id]/standings", [file("web/app/api/v1/fights/[id]/standings/route.ts", "M")]),
                        ]),
                    ]),
                ]),
            ]),
        ]),
        dir("web/lib", [
            dir("web/lib/scoring", [
                file("web/lib/scoring/civil-day.ts"),
                file("web/lib/scoring/score-fight.test.ts", "M"),
                file("web/lib/scoring/score-fight.ts", "M"),
            ]),
            dir("web/lib/supabase", [dir("web/lib/supabase/queries", [file("web/lib/supabase/queries/fights-supabase-query.ts")])]),
            dir("web/lib/types", [file("web/lib/types/database.ts")]),
            file("web/lib/http.ts"),
        ]),
        file("web/package.json"),
    ]),
    file("AGENTS.md"),
];

export const defaultExpanded = [
    "web",
    "web/app",
    "web/app/api",
    "web/app/api/v1",
    "web/app/api/v1/fights",
    "web/app/api/v1/fights/[id]",
    "web/app/api/v1/fights/[id]/standings",
    "web/lib",
    "web/lib/scoring",
    "web/lib/types",
];

// Changes and checks ---------------------------------------------------------

export type DiffLine = { kind: "context" | "add" | "del" | "hunk"; text: string; oldLine?: number; newLine?: number };
/**
 * `isNew`: the file is new in this branch (an "A" in the tree). `isDeleted`: the branch removes it, so it is in no tree.
 * `oldPath`: the branch moved it from there. `bytes`: a binary file, which has no lines to show.
 */
export type Change = { path: string; added: number; removed: number; diff: DiffLine[]; isNew?: boolean; isDeleted?: boolean; oldPath?: string; bytes?: number };

export const changes: Change[] = [
    {
        path: "web/lib/scoring/score-fight.ts",
        added: 12,
        removed: 3,
        diff: [
            { kind: "hunk", text: "@@ -6,10 +6,14 @@ export type ScoreMemberResult = {" },
            { kind: "context", text: "    currentValue: number;", oldLine: 6, newLine: 6 },
            { kind: "context", text: "    rank: number;", oldLine: 7, newLine: 7 },
            { kind: "add", text: "    tiedWith: number;", newLine: 8 },
            { kind: "context", text: "    hitGoal: boolean;", oldLine: 8, newLine: 9 },
            { kind: "context", text: "};", oldLine: 10, newLine: 12 },
            { kind: "add", text: "// Members with the same total share a rank. The next rank skips", newLine: 13 },
            { kind: "add", text: "// the tied places, so 1, 1, 3 (standard competition ranking).", newLine: 14 },
            { kind: "context", text: "export function competitionRank(value: number, values: number[]): number {", oldLine: 12, newLine: 15 },
            { kind: "del", text: "    return values.filter((other) => other >= value).length;", oldLine: 13 },
            { kind: "add", text: "    return values.filter((other) => other > value).length + 1;", newLine: 16 },
            { kind: "context", text: "}", oldLine: 14, newLine: 17 },
            { kind: "hunk", text: "@@ -28,9 +31,11 @@ export function scoreFight(" },
            { kind: "context", text: "            const rank = competitionRank(member.steps, values);", oldLine: 28, newLine: 29 },
            { kind: "add", text: "            const tiedWith = values.filter((other) => other === member.steps).length - 1;", newLine: 30 },
            { kind: "add", text: "                tiedWith,", newLine: 35 },
            { kind: "del", text: "        .sort((a, b) => a.rank - b.rank);", oldLine: 37 },
            { kind: "add", text: "        .sort((a, b) => a.rank - b.rank || a.userId.localeCompare(b.userId));", newLine: 40 },
        ],
    },
    {
        path: "web/lib/scoring/score-fight.test.ts",
        added: 18,
        removed: 0,
        diff: [
            { kind: "hunk", text: "@@ -0,0 +5,18 @@" },
            { kind: "add", text: 'test("tied members share a rank", () => {', newLine: 5 },
            { kind: "add", text: "    assert.equal(competitionRank(9000, [9000, 9000, 4000]), 1);", newLine: 6 },
            { kind: "add", text: "    assert.equal(competitionRank(4000, [9000, 9000, 4000]), 3);", newLine: 7 },
            { kind: "add", text: "});", newLine: 8 },
        ],
    },
    {
        path: "web/app/api/v1/fights/[id]/standings/route.ts",
        added: 2,
        removed: 1,
        diff: [
            { kind: "hunk", text: "@@ -17,6 +17,7 @@ export const GET = apiRoute(" },
            { kind: "context", text: "            steps: row.currentValue,", oldLine: 17, newLine: 17 },
            { kind: "context", text: "            rank: row.rank,", oldLine: 18, newLine: 18 },
            { kind: "add", text: "            tied: row.tiedWith > 0,", newLine: 19 },
            { kind: "context", text: "        })),", oldLine: 19, newLine: 20 },
        ],
    },
];

export type Check = { name: string; state: "passed" | "failed" | "running" | "skipped"; duration: string };

export const checks: Check[] = [
    { name: "Typecheck", state: "passed", duration: "41s" },
    { name: "Web tests", state: "passed", duration: "1m 12s" },
    { name: "Database tests", state: "passed", duration: "2m 03s" },
    { name: "iOS simulator build", state: "running", duration: "4m" },
    { name: "Bugbot review", state: "skipped", duration: "" },
];

// Terminals ------------------------------------------------------------------

export type TermLine = { kind: "prompt" | "out" | "ok" | "err" | "dim" | "head"; text: string };
/** `running`: a command is still going, so the terminal shows no prompt after the last line. */
export type Terminal = { id: string; title: string; host: HostId; lines: TermLine[]; running?: boolean };

export const terminals: Terminal[] = [
    {
        id: "tests",
        title: "tests",
        host: "home",
        lines: [
            { kind: "prompt", text: "npm test -- lib/scoring" },
            { kind: "dim", text: "> fitfight-web@0.1.0 test" },
            { kind: "dim", text: "> tsx --test lib/scoring/*.test.ts" },
            { kind: "out", text: "" },
            { kind: "head", text: "▶ competitionRank" },
            { kind: "ok", text: "  ✔ tied members share a rank (0.41ms)" },
            { kind: "ok", text: "  ✔ next rank skips tied places (0.12ms)" },
            { kind: "head", text: "▶ scoreFight" },
            { kind: "ok", text: "  ✔ ties sort by user id (0.88ms)" },
            { kind: "ok", text: "  ✔ goal is hit at exactly the goal (0.10ms)" },
            { kind: "ok", text: "  ✔ synced today uses the member time zone (1.92ms)" },
            { kind: "out", text: "" },
            { kind: "out", text: "ℹ tests 14" },
            { kind: "ok", text: "ℹ pass 14" },
            { kind: "out", text: "ℹ fail 0" },
            { kind: "dim", text: "ℹ duration_ms 412" },
        ],
    },
    {
        id: "zsh",
        title: "zsh",
        host: "this",
        lines: [
            { kind: "prompt", text: "git status --short" },
            { kind: "out", text: " M web/app/api/v1/fights/[id]/standings/route.ts" },
            { kind: "out", text: " M web/lib/scoring/score-fight.test.ts" },
            { kind: "out", text: " M web/lib/scoring/score-fight.ts" },
            { kind: "prompt", text: "curl -s home-mac:3000/api/v1/fights/duel/standings | jq '.standings[0]'" },
            { kind: "err", text: "curl: (7) Failed to connect to home-mac port 3000: Connection refused" },
        ],
    },
];

export const terminalCwd = "standings-tie-break";

// Projects ---------------------------------------------------------------------
// Everything that belongs to one workspace: its chats, its branch's files, its diff, its checks, its terminals.
// The exports above are the "Standings tie-break" workspace; projects.ts holds every workspace.

export type Project = {
    chats: Chat[];
    changes: Change[];
    checks: Check[];
    terminals: Terminal[];
    /** The folder name the terminal prompt shows. */
    cwd: string;
    /** The files of the branch, by path from the repo root. The tree is built from these paths. */
    files: Record<string, string>;
    /** Folders shown in the tree with nothing open inside, like `.github` or `docs`. */
    folders?: string[];
};

/** The files every FitFight branch has, as they are on the tie-break branch. */
export const fitfightBase: Record<string, string> = Object.fromEntries(
    ["web/lib/types/database.ts", "web/lib/http.ts", "web/lib/supabase/queries/fights-supabase-query.ts", "web/package.json", "AGENTS.md", ...Object.keys(fitfightEnv)].map((path) => [path, fileContents[path]]),
);

export const fitfightFolders = [".github", "FitFight", "docs", "supabase"];
