// The FitFight workspaces, and the Pitwall rebuild, as each branch is right now.
// Diff lines are read from the files below, so a diff and its file never disagree.

import { fitfightBase, fitfightFolders, type DiffLine, type Project } from "./data";

type Source = string[];

function lines(text: string): Source {
    return text.split("\n");
}

function hunk(text: string): DiffLine {
    return { kind: "hunk", text };
}

function ctx(file: Source, newLine: number, oldLine: number): DiffLine {
    return { kind: "context", text: file[newLine - 1], oldLine, newLine };
}

function add(file: Source, from: number, to = from): DiffLine[] {
    return Array.from({ length: to - from + 1 }, (_, index) => ({ kind: "add" as const, text: file[from + index - 1], newLine: from + index }));
}

function del(oldLine: number, text: string): DiffLine {
    return { kind: "del", text, oldLine };
}

// Conductor IDE rebuild (the Pitwall repo) ---------------------------------------------------------

const brief = `# Brief: twenty designs of Pitwall

Each design is one file in \`app/variants/\`. All twenty show the same content
and work the same way. Only the look changes.

## Why

The last design felt too techy: many colors, buttons everywhere,
nowhere for the eye to rest. Conductor feels calm and pretty. Aim for that.

## Every design has

- Workspaces, grouped by status, with the state of each agent.
- Chat tabs, the chat, and the approval card.
- The composer, with the model and effort pickers.
- The editor, with tabs and cmd-click to a definition.
- Changes, Files, Checks and Search.
- Terminals, one tab each, with the name of the machine.

## Rules

- The chat is the hero. Prose at 15 to 16.5 px, lines under 72 characters.
- Few visible controls. Secondary actions appear on hover.
- Hierarchy comes from type, space and tone, not from boxes and lines.
- Four to six named colors, each with one job.
- No labels in capitals, no emojis, no dashes in copy.
- Check your own work in screenshots, three rounds or more.
`;

const variantsIndex = `import type { ComponentType } from "react";
import DarkModern from "./v00-dark-modern";
import Graphite from "./v01-graphite";
import Nocturne from "./v02-nocturne";
import Velvet from "./v03-velvet";
import Glasshouse from "./v04-glasshouse";
import Lagoon from "./v05-lagoon";
import Ember from "./v06-ember";
import Porcelain from "./v07-porcelain";

export type Variant = { id: string; name: string; Component: ComponentType };

export const variants: Variant[] = [
    { id: "v00", name: "Dark Modern", Component: DarkModern },
    { id: "v01", name: "Graphite", Component: Graphite },
    { id: "v02", name: "Nocturne", Component: Nocturne },
    { id: "v03", name: "Velvet", Component: Velvet },
    { id: "v04", name: "Glasshouse", Component: Glasshouse },
    { id: "v05", name: "Lagoon", Component: Lagoon },
    { id: "v06", name: "Ember", Component: Ember },
    { id: "v07", name: "Porcelain", Component: Porcelain },
];
`;

const porcelain = `"use client";

import { useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowUp, Check, ChevronDown, GitBranch, X } from "lucide-react";
import { agentStateLabels, hosts, statusGroups, workspaces, type AgentState } from "../shared/data";
import type { Syntax } from "../shared/highlight";
import { useIde } from "../shared/ide-state";

// Porcelain: a light design on warm white. New York for the chat, SF Pro for the rest.
// One blue, kept for the thing that waits for you. Everything else is ink at different strengths.

const p = {
    paper: "#FBFAF7",
    sheet: "#FFFFFF",
    sunk: "#F3F1EC",
    line: "rgba(28,27,24,0.08)",
    ink: "#1C1B18",
    soft: "#55534D",
    mute: "#76736B",
    faint: "#A9A59B",
    blue: "#2F6FEB",
    green: "#2E7D4F",
    red: "#B5473A",
};

const syntax: Syntax = "github-light";
const serif = "font-new-york";
const mono = "font-sf-mono";
const stroke = 1.5;

/** The state of an agent as one small mark. Blue is kept for the agent that waits for you. */
function markColor(state: AgentState): string | null {
    if (state === "needs-you") return p.blue;
    if (state === "error") return p.red;
    if (state === "unread") return p.ink;
    return null;
}

/** The rows of the sidebar, grouped by status, with the selected one marked. */
export function useRows() {
    const { workspace } = useIde();
    return statusGroups.map((group) => ({
        label: group.label,
        rows: workspaces
            .filter((item) => item.status === group.id)
            .map((item) => ({
                ...item,
                selected: item.id === workspace.id,
                machine: item.host === "home" ? null : hosts[item.host].name,
                mark: markColor(item.agent),
                label: agentStateLabels[item.agent],
            })),
    }));
}
`;

const playgroundPackage = `{
    "name": "pitwall-testing-ui",
    "private": true,
    "version": "0.1.0",
    "scripts": {
        "dev": "next dev --port 4318",
        "build": "next build",
        "shot": "node shot.mjs"
    },
    "dependencies": {
        "dockview-react": "^4.4.0",
        "framer-motion": "^12.4.0",
        "lucide-react": "^0.511.0",
        "next": "16.0.1",
        "react": "19.2.0",
        "react-dom": "19.2.0",
        "shiki": "^3.6.0"
    }
}
`;

const briefLines = lines(brief);
const indexLines = lines(variantsIndex);
const porcelainLines = lines(porcelain);

const ideRebuild: Project = {
    cwd: "conductor-ide-rebuild",
    folders: ["apple", "design", "docs", "engine", "notes"],
    files: {
        "testing-ui/BRIEF.md": brief,
        "testing-ui/package.json": playgroundPackage,
        "testing-ui/app/variants/index.ts": variantsIndex,
        "testing-ui/app/variants/v07-porcelain.tsx": porcelain,
    },
    changes: [
        {
            path: "testing-ui/app/variants/v07-porcelain.tsx",
            added: 1225,
            removed: 0,
            isNew: true,
            diff: [hunk("@@ -0,0 +1,1225 @@"), ...add(porcelainLines, 10, 25)],
        },
        {
            path: "testing-ui/app/variants/index.ts",
            added: 2,
            removed: 0,
            diff: [
                hunk("@@ -6,4 +6,5 @@"),
                ctx(indexLines, 7, 7),
                ctx(indexLines, 8, 8),
                ...add(indexLines, 9),
                ctx(indexLines, 10, 9),
                hunk("@@ -18,4 +19,5 @@ export const variants: Variant[] = ["),
                ctx(indexLines, 19, 18),
                ctx(indexLines, 20, 19),
                ...add(indexLines, 21),
                ctx(indexLines, 22, 20),
            ],
        },
        {
            path: "testing-ui/BRIEF.md",
            added: 14,
            removed: 10,
            diff: [
                hunk("@@ -18,8 +20,8 @@ ## Rules"),
                ctx(briefLines, 20, 18),
                ctx(briefLines, 21, 19),
                del(20, "- Dense is good: show as much as fits."),
                del(21, "- Every state gets its own color."),
                ...add(briefLines, 22, 24),
                ctx(briefLines, 25, 22),
                del(23, "- Section labels in capitals, monospaced."),
                ...add(briefLines, 26),
                ctx(briefLines, 27, 24),
            ],
        },
    ],
    checks: [],
    chats: [
        {
            id: "ide-rebuild-chat",
            title: "Twenty designs",
            model: "Opus 5.5",
            state: "working",
            messages: [
                {
                    id: "ide-rebuild-m1",
                    role: "user",
                    time: "1:20 PM",
                    blocks: [
                        {
                            type: "text",
                            text: "Write 20 designs of the IDE in testing-ui, one file each. Same data, same features, a different art direction each time. Pretty and calm first, not techy. Read BRIEF.md before you start.",
                        },
                    ],
                },
                {
                    id: "ide-rebuild-m2",
                    role: "agent",
                    time: "1:21 PM",
                    seconds: 34,
                    blocks: [
                        { type: "thinking", text: "Twenty files that share one data layer. The brief is the contract, so each file gets checked against it before the next one starts.", seconds: 5 },
                        {
                            type: "tools",
                            summary: "3 tool calls",
                            calls: [
                                { kind: "read", path: "testing-ui/BRIEF.md", lines: "1-27" },
                                { kind: "read", path: "testing-ui/app/variants/index.ts", lines: "1-22" },
                                { kind: "search", query: "useIde", hits: 11 },
                            ],
                        },
                        {
                            type: "text",
                            text: "Here is the plan. One file per design in `testing-ui/app/variants/`, all fed by the same state, so a click works the same in every design. Each one joins the list in [[testing-ui/app/variants/index.ts:13]] once it builds.",
                        },
                        {
                            type: "text",
                            text: "- Each design has its own palette at the top of its file.\n- After each file I take screenshots and fix what looks off before the next one.\n- The rules in [[testing-ui/BRIEF.md:20]] are the checklist.",
                        },
                    ],
                },
                {
                    id: "ide-rebuild-m3",
                    role: "agent",
                    time: "2:44 PM",
                    blocks: [
                        {
                            type: "tools",
                            summary: "3 tool calls",
                            calls: [
                                { kind: "edit", path: "testing-ui/app/variants/v07-porcelain.tsx", added: 1225, removed: 0 },
                                { kind: "edit", path: "testing-ui/app/variants/index.ts", added: 2, removed: 0 },
                                { kind: "bash", command: "npm run shot -- v07", result: "7 screenshots", ok: true, seconds: 18.4 },
                            ],
                        },
                        {
                            type: "text",
                            text: "7 of 20 written. Porcelain is the first light one: warm white, New York for the chat, and one blue kept for what waits for you. Its palette is at the top of [[testing-ui/app/variants/v07-porcelain.tsx:13]].",
                        },
                        {
                            type: "tools",
                            summary: "Ran the type check",
                            calls: [{ kind: "bash", command: "npx tsc --noEmit", result: "0 errors", ok: true, seconds: 6.2 }],
                        },
                        { type: "text", text: "Starting v08, Kinari: paper tones and an indigo ink." },
                    ],
                },
            ],
        },
        {
            id: "ide-rebuild-shots",
            title: "Screenshots",
            model: "Sonnet 5.5",
            state: "idle",
            messages: [
                {
                    id: "ide-rebuild-s1",
                    role: "user",
                    time: "1:34 PM",
                    blocks: [{ type: "text", text: "How do I get screenshots of one design?" }],
                },
                {
                    id: "ide-rebuild-s2",
                    role: "agent",
                    time: "1:34 PM",
                    seconds: 5,
                    blocks: [
                        {
                            type: "text",
                            text: "Run `npm run shot -- v07` while the dev server runs. It writes 7 images to `testing-ui/shots/`: chat, code, search, files, checks, model and wide. The script is in [[testing-ui/package.json:8]].",
                        },
                    ],
                },
            ],
        },
    ],
    terminals: [
        {
            id: "ide-rebuild-dev",
            title: "dev",
            host: "home",
            running: true,
            lines: [
                { kind: "prompt", text: "npm run dev" },
                { kind: "dim", text: "> pitwall-testing-ui@0.1.0 dev" },
                { kind: "dim", text: "> next dev --port 4318" },
                { kind: "out", text: "" },
                { kind: "out", text: "   Next.js 16.0.1 (Turbopack)" },
                { kind: "out", text: "   - Local:   http://localhost:4318" },
                { kind: "out", text: "" },
                { kind: "ok", text: " ✔ Ready in 812ms" },
                { kind: "dim", text: " GET / 200 in 1204ms" },
                { kind: "dim", text: " GET /preview/v06 200 in 88ms" },
                { kind: "dim", text: " GET /preview/v07 200 in 96ms" },
            ],
        },
        {
            id: "ide-rebuild-shots-term",
            title: "shots",
            host: "home",
            lines: [
                { kind: "prompt", text: "npm run shot -- v07" },
                { kind: "dim", text: "> pitwall-testing-ui@0.1.0 shot" },
                { kind: "dim", text: "> node shot.mjs v07" },
                { kind: "out", text: "" },
                { kind: "ok", text: "  ✔ shots/v07-chat.png" },
                { kind: "ok", text: "  ✔ shots/v07-code.png" },
                { kind: "ok", text: "  ✔ shots/v07-search.png" },
                { kind: "ok", text: "  ✔ shots/v07-files.png" },
                { kind: "ok", text: "  ✔ shots/v07-checks.png" },
                { kind: "ok", text: "  ✔ shots/v07-model.png" },
                { kind: "ok", text: "  ✔ shots/v07-wide.png" },
                { kind: "out", text: "" },
                { kind: "out", text: "ℹ 7 screenshots, no page errors" },
            ],
        },
    ],
};

// Strava TOS workaround ------------------------------------------------------------------------

const webhook = `import { ApiError } from "@/lib/http";
import { supabase } from "@/lib/supabase/server";
import { fetchActivity } from "./client";
import { removeFromDailyTotal, toDailyTotal, type DailyTotal } from "./daily-total";

export type StravaEvent = {
    object_type: "activity" | "athlete";
    object_id: number;
    aspect_type: "create" | "update" | "delete";
    owner_id: number;
    event_time: number;
};

// Strava's terms: an athlete's activities are shown to that athlete only.
// A fight needs one number per person per day, so that is all we keep.
export async function handleEvent(event: StravaEvent): Promise<void> {
    if (event.object_type !== "activity") return;

    const athlete = await readAthlete(event.owner_id);
    if (!athlete) throw new ApiError(404, "Unknown athlete");
    if (!athlete.sharesTotals) return;

    if (event.aspect_type === "delete") {
        await removeFromDailyTotal(athlete.userId, event.object_id);
        return;
    }

    const activity = await fetchActivity(athlete.stravaId, event.object_id);
    await saveDailyTotal(toDailyTotal(athlete.userId, activity, athlete.timeZone), event.object_id);
}

async function readAthlete(stravaId: number) {
    const { data, error } = await supabase
        .from("strava_athletes")
        .select("user_id, shares_totals, time_zone")
        .eq("strava_id", stravaId)
        .maybeSingle();
    if (error) throw error;
    if (!data) return null;
    return { userId: data.user_id, stravaId, sharesTotals: data.shares_totals, timeZone: data.time_zone };
}

async function saveDailyTotal(total: DailyTotal, activityId: number): Promise<void> {
    const { error } = await supabase.rpc("upsert_daily_total", {
        user_id: total.userId,
        day: total.day,
        activity_id: activityId,
        steps: total.steps,
        meters: total.meters,
        moving_seconds: total.movingSeconds,
    });
    if (error) throw error;
}
`;

const dailyTotal = `import { civilDayKey } from "@/lib/scoring/civil-day";
import { supabase } from "@/lib/supabase/server";
import type { StravaActivity } from "./client";

export type DailyTotal = {
    userId: string;
    day: string;
    steps: number;
    meters: number;
    movingSeconds: number;
};

// One activity becomes its share of a day. Nothing else of it is kept:
// no route, no map, no heart rate, no title.
export function toDailyTotal(userId: string, activity: StravaActivity, timeZone: string): DailyTotal {
    return {
        userId,
        day: civilDayKey(new Date(activity.start_date), timeZone),
        steps: estimateSteps(activity),
        meters: Math.round(activity.distance),
        movingSeconds: activity.moving_time,
    };
}

// Strava has no step count. On foot, a person takes about 1.3 steps per meter.
function estimateSteps(activity: StravaActivity): number {
    if (activity.type !== "Walk" && activity.type !== "Run" && activity.type !== "Hike") return 0;
    return Math.round(activity.distance * 1.3);
}

export async function removeFromDailyTotal(userId: string, activityId: number): Promise<void> {
    const { error } = await supabase.rpc("remove_activity_from_total", { user_id: userId, activity_id: activityId });
    if (error) throw error;
}
`;

const replayTest = `import { test } from "node:test";
import assert from "node:assert/strict";
import replay from "../../test/fixtures/strava/webhook-replay.json";
import { readDailyTotals, useReplayDatabase } from "../../test/replay-database";
import { handleEvent, type StravaEvent } from "./webhook";

// Last week's real webhooks, in the order Strava sent them. After each day, our totals
// must equal the totals production computed that day from the full activities.
const days = ["2026-11-07", "2026-11-08", "2026-11-09", "2026-11-10", "2026-11-11", "2026-11-12", "2026-11-13"];

test("webhook replay", async (t) => {
    const database = await useReplayDatabase();
    const events = replay.events as StravaEvent[];

    for (const day of days) {
        await t.test(\`totals match production for \${day}\`, async () => {
            for (const event of events.filter((item) => dayOf(item) === day)) await handleEvent(event);
            assert.deepEqual(await readDailyTotals(database, day), await database.expectedTotals(day));
        });
    }
});

function dayOf(event: StravaEvent): string {
    return new Date(event.event_time * 1000).toISOString().slice(0, 10);
}
`;

const replayFixture = `{
    "recordedAt": "2026-11-14T13:40:00Z",
    "source": "Strava webhook, 7 to 13 November 2026",
    "note": "Names, titles, routes and heart rate are stripped. Ids are real, so a replay can be compared with production.",
    "count": 1186,
    "events": [
        {
            "object_type": "activity",
            "object_id": 12840417761,
            "aspect_type": "create",
            "owner_id": 88412093,
            "event_time": 1794038531,
            "activity": { "type": "Walk", "start_date": "2026-11-07T07:12:44Z", "distance": 4210.6, "moving_time": 2954 }
        },
        {
            "object_type": "activity",
            "object_id": 12840533018,
            "aspect_type": "create",
            "owner_id": 31907755,
            "event_time": 1794041620,
            "activity": { "type": "Run", "start_date": "2026-11-07T07:58:02Z", "distance": 10184.2, "moving_time": 3311 }
        },
        {
            "object_type": "activity",
            "object_id": 12840417761,
            "aspect_type": "update",
            "owner_id": 88412093,
            "event_time": 1794042105,
            "updates": { "type": "Hike" }
        },
        {
            "object_type": "activity",
            "object_id": 12841920447,
            "aspect_type": "delete",
            "owner_id": 50211388,
            "event_time": 1794074877
        },
        {
            "object_type": "athlete",
            "object_id": 50211388,
            "aspect_type": "update",
            "owner_id": 50211388,
            "event_time": 1794075001,
            "updates": { "authorized": "false" }
        }
    ]
}
`;

const webhookLines = lines(webhook);
const dailyTotalLines = lines(dailyTotal);
const fixtureLines = lines(replayFixture);

const strava: Project = {
    cwd: "strava-tos",
    folders: fitfightFolders,
    files: {
        ...fitfightBase,
        "web/lib/strava/webhook.ts": webhook,
        "web/lib/strava/daily-total.ts": dailyTotal,
        "web/lib/strava/webhook.replay.test.ts": replayTest,
        "web/test/fixtures/strava/webhook-replay.json": replayFixture,
    },
    changes: [
        {
            path: "web/lib/strava/webhook.ts",
            added: 48,
            removed: 31,
            diff: [
                hunk("@@ -13,10 +13,18 @@ export type StravaEvent = {"),
                ...add(webhookLines, 14, 15),
                ctx(webhookLines, 16, 14),
                ctx(webhookLines, 17, 15),
                del(16, "    const activity = await fetchActivity(event.owner_id, event.object_id);"),
                del(17, "    await saveActivity(activity);"),
                ...add(webhookLines, 18, 21),
                hunk("@@ -38,16 +43,11 @@ async function saveActivity(activity: StravaActivity) {"),
                del(38, "async function saveActivity(activity: StravaActivity): Promise<void> {"),
                del(39, '    const { error } = await supabase.from("strava_activities").upsert({'),
                del(40, "        name: activity.name,"),
                del(41, "        map_polyline: activity.map.summary_polyline,"),
                del(42, "        average_heartrate: activity.average_heartrate,"),
                ...add(webhookLines, 43, 45),
            ],
        },
        {
            path: "web/lib/strava/daily-total.ts",
            added: 34,
            removed: 0,
            isNew: true,
            diff: [hunk("@@ -0,0 +1,34 @@"), ...add(dailyTotalLines, 13, 23)],
        },
        {
            path: "web/test/fixtures/strava/webhook-replay.json",
            added: 21412,
            removed: 0,
            isNew: true,
            diff: [hunk("@@ -0,0 +1,21412 @@"), ...add(fixtureLines, 1, 13)],
        },
    ],
    checks: [],
    chats: [
        {
            id: "strava-chat",
            title: "Strava terms",
            model: "Opus 5.5",
            state: "working",
            messages: [
                {
                    id: "strava-m1",
                    role: "user",
                    time: "1:58 PM",
                    blocks: [
                        {
                            type: "text",
                            text: "Strava's terms say we can't show one athlete's activities to other people. A fight only needs the daily total. Keep the totals, drop everything else, and keep the webhook working.",
                        },
                    ],
                },
                {
                    id: "strava-m2",
                    role: "agent",
                    time: "2:01 PM",
                    seconds: 164,
                    blocks: [
                        { type: "thinking", text: "A fight compares one number per person per day. The route, the map and the heart rate never need to leave the webhook.", seconds: 9 },
                        {
                            type: "tools",
                            summary: "5 tool calls",
                            calls: [
                                { kind: "read", path: "web/lib/strava/webhook.ts", lines: "1-74" },
                                { kind: "search", query: "strava_activities", hits: 23 },
                                { kind: "edit", path: "web/lib/strava/daily-total.ts", added: 34, removed: 0 },
                                { kind: "edit", path: "web/lib/strava/webhook.ts", added: 48, removed: 31 },
                                { kind: "bash", command: "npm test -- lib/strava", result: "31 passed", ok: true, seconds: 4.2 },
                            ],
                        },
                        {
                            type: "text",
                            text: "The webhook now keeps one row per person per day: steps, meters and moving time. The activity itself is never stored. See `toDailyTotal` in [[web/lib/strava/daily-total.ts:15]].",
                        },
                        {
                            type: "text",
                            text: "- A person who turned sharing off is skipped before anything is fetched, in [[web/lib/strava/webhook.ts:21]].\n- A deleted activity takes its share out of the day, so totals stay right.\n- I removed every read of the old `strava_activities` table. That is most of the 940 removed lines.",
                        },
                    ],
                },
                {
                    id: "strava-m3",
                    role: "user",
                    time: "2:36 PM",
                    blocks: [{ type: "text", text: "Good. Replay last week's real webhooks against it before I merge." }],
                },
                {
                    id: "strava-m4",
                    role: "agent",
                    time: "2:39 PM",
                    blocks: [
                        {
                            type: "tools",
                            summary: "2 tool calls",
                            calls: [
                                { kind: "read", path: "web/test/fixtures/strava/webhook-replay.json", lines: "1-21412" },
                                { kind: "edit", path: "web/lib/strava/webhook.replay.test.ts", added: 25, removed: 0 },
                            ],
                        },
                        {
                            type: "text",
                            text: "Last week's 1,186 webhook events are in [[web/test/fixtures/strava/webhook-replay.json:6]], with names, titles and routes stripped. The test in [[web/lib/strava/webhook.replay.test.ts:11]] plays them day by day and compares our totals with the ones production computed.",
                        },
                        { type: "text", text: "The first two days match. Running the third." },
                    ],
                },
            ],
        },
        {
            id: "strava-copy",
            title: "Settings copy",
            model: "Sonnet 5.5",
            state: "idle",
            messages: [
                {
                    id: "strava-c1",
                    role: "user",
                    time: "2:05 PM",
                    blocks: [{ type: "text", text: "One sentence for the Strava screen in settings that says what we keep." }],
                },
                {
                    id: "strava-c2",
                    role: "agent",
                    time: "2:05 PM",
                    seconds: 6,
                    blocks: [
                        {
                            type: "text",
                            text: "Two options:\n- **From Strava we keep your daily steps, distance and time. Never your routes or maps.**\n- **FitFight adds your Strava activities to a daily total, then forgets them.**",
                        },
                        { type: "text", text: "The second one fits on one line on a small phone." },
                    ],
                },
            ],
        },
    ],
    terminals: [
        {
            id: "strava-replay",
            title: "replay",
            host: "home",
            running: true,
            lines: [
                { kind: "prompt", text: "npm test -- lib/strava/webhook.replay" },
                { kind: "dim", text: "> fitfight-web@0.1.0 test" },
                { kind: "dim", text: "> tsx --test lib/strava/webhook.replay.test.ts" },
                { kind: "out", text: "" },
                { kind: "head", text: "▶ webhook replay" },
                { kind: "ok", text: "  ✔ totals match production for 2026-11-07 (1.84s)" },
                { kind: "ok", text: "  ✔ totals match production for 2026-11-08 (1.71s)" },
                { kind: "head", text: "  ▶ totals match production for 2026-11-09" },
                { kind: "dim", text: "    event 418 of 1,186" },
            ],
        },
        {
            id: "strava-zsh",
            title: "zsh",
            host: "home",
            lines: [
                { kind: "prompt", text: "git diff --stat develop | tail -4" },
                { kind: "out", text: " web/lib/strava/webhook.replay.test.ts          |    25 +" },
                { kind: "out", text: " web/lib/strava/webhook.ts                      |    79 +-" },
                { kind: "out", text: " web/test/fixtures/strava/webhook-replay.json   | 21412 ++++++++++" },
                { kind: "out", text: " 14 files changed, 22014 insertions(+), 940 deletions(-)" },
            ],
        },
    ],
};

// Admin charts ---------------------------------------------------------------------------------

const dailyStats = `import { supabase } from "@/lib/supabase/server";

export type DayCount = { day: string; count: number };

export type AdminStats = {
    fightsStarted: DayCount[];
    peopleSynced: DayCount[];
};

const DAYS = 30;
const DAY_MS = 24 * 60 * 60 * 1000;
const TIME_ZONE = "Europe/Paris";

export async function readAdminStats(now: Date): Promise<AdminStats> {
    const since = new Date(now.getTime() - DAYS * DAY_MS).toISOString();
    const [fights, syncs] = await Promise.all([
        supabase.rpc("fights_started_per_day", { since, time_zone: TIME_ZONE }),
        supabase.rpc("people_synced_per_day", { since, time_zone: TIME_ZONE }),
    ]);
    if (fights.error) throw fights.error;
    if (syncs.error) throw syncs.error;
    return {
        fightsStarted: fillDays(fights.data as DayCount[], now),
        peopleSynced: fillDays(syncs.data as DayCount[], now),
    };
}

// A day with nothing is still a day on the chart: it shows as 0, so the line never skips.
export function fillDays(rows: DayCount[], now: Date): DayCount[] {
    const byDay = new Map(rows.map((row) => [row.day, row.count]));
    const days: DayCount[] = [];
    for (let back = DAYS - 1; back >= 0; back -= 1) {
        const day = dayKey(new Date(now.getTime() - back * DAY_MS));
        days.push({ day, count: byDay.get(day) ?? 0 });
    }
    return days;
}

// The admin page reads in Paris time, so a fight started at 00:30 belongs to the new day.
function dayKey(date: Date): string {
    return new Intl.DateTimeFormat("en-CA", { timeZone: TIME_ZONE, year: "numeric", month: "2-digit", day: "2-digit" }).format(date);
}
`;

const dailyStatsTest = `import { test } from "node:test";
import assert from "node:assert/strict";
import { fillDays } from "./daily-stats";

const now = new Date("2026-11-14T10:00:00Z");

test("a day with nothing shows as 0", () => {
    const days = fillDays([{ day: "2026-11-13", count: 4 }], now);
    assert.equal(days.length, 30);
    assert.deepEqual(days.at(-2), { day: "2026-11-13", count: 4 });
    assert.deepEqual(days.at(-3), { day: "2026-11-12", count: 0 });
});

test("days run oldest first and end today", () => {
    const days = fillDays([], now);
    assert.equal(days[0].day, "2026-10-16");
    assert.equal(days.at(-1)?.day, "2026-11-14");
});

test("a fight started after midnight in Paris counts for the new day", () => {
    const late = new Date("2026-11-13T23:30:00Z");
    assert.equal(fillDays([], late).at(-1)?.day, "2026-11-14");
});

test("counts from the database are kept as they are", () => {
    const rows = [
        { day: "2026-11-10", count: 12 },
        { day: "2026-11-11", count: 9 },
        { day: "2026-11-14", count: 3 },
    ];
    const days = fillDays(rows, now);
    assert.deepEqual(
        days.slice(-5).map((row) => row.count),
        [12, 9, 0, 0, 3],
    );
});
`;

const statsRoute = `import { ApiError, apiRoute } from "@/lib/http";
import { readAdminStats } from "@/lib/admin/daily-stats";
import { readSession } from "@/lib/auth/session";

// The two charts of the admin page: fights started and people who synced, per day, last 30 days.
export const GET = apiRoute(async (request) => {
    const session = await readSession(request);
    if (!session?.isAdmin) throw new ApiError(403, "Admins only");

    const stats = await readAdminStats(new Date());

    return Response.json({
        days: stats.fightsStarted.map((row) => row.day),
        charts: [
            { id: "fights-started", label: "Fights started", values: stats.fightsStarted.map((row) => row.count) },
            { id: "people-synced", label: "People who synced", values: stats.peopleSynced.map((row) => row.count) },
        ],
    });
});
`;

const dailyStatsLines = lines(dailyStats);
const dailyStatsTestLines = lines(dailyStatsTest);
const statsRouteLines = lines(statsRoute);

const passedChecks = (durations: [string, string, string, string, string]): Project["checks"] => [
    { name: "Typecheck", state: "passed", duration: durations[0] },
    { name: "Web tests", state: "passed", duration: durations[1] },
    { name: "Database tests", state: "passed", duration: durations[2] },
    { name: "iOS simulator build", state: "passed", duration: durations[3] },
    { name: "Bugbot review", state: "passed", duration: durations[4] },
];

const adminCharts: Project = {
    cwd: "admin-charts",
    folders: fitfightFolders,
    files: {
        ...fitfightBase,
        "web/lib/admin/daily-stats.ts": dailyStats,
        "web/lib/admin/daily-stats.test.ts": dailyStatsTest,
        "web/app/api/v1/admin/stats/route.ts": statsRoute,
    },
    changes: [
        {
            path: "web/lib/admin/daily-stats.ts",
            added: 42,
            removed: 0,
            isNew: true,
            diff: [hunk("@@ -0,0 +1,42 @@"), ...add(dailyStatsLines, 28, 37)],
        },
        {
            path: "web/app/api/v1/admin/stats/route.ts",
            added: 10,
            removed: 12,
            diff: [
                hunk("@@ -1,13 +1,19 @@"),
                ctx(statsRouteLines, 1, 1),
                del(2, 'import { supabase } from "@/lib/supabase/server";'),
                ...add(statsRouteLines, 2),
                ctx(statsRouteLines, 3, 3),
                ctx(statsRouteLines, 4, 4),
                del(5, "// Totals for the admin page."),
                ...add(statsRouteLines, 5),
                hunk("@@ -9,6 +9,12 @@ export const GET = apiRoute(async (request) => {"),
                del(9, '    const { count: fights } = await supabase.from("fights").select("id", { count: "exact", head: true });'),
                del(10, '    const { count: people } = await supabase.from("profiles").select("id", { count: "exact", head: true });'),
                ...add(statsRouteLines, 10),
                ctx(statsRouteLines, 11, 11),
                ctx(statsRouteLines, 12, 12),
                del(13, "        fights,"),
                del(14, "        people,"),
                ...add(statsRouteLines, 13, 17),
                ctx(statsRouteLines, 18, 15),
            ],
        },
        {
            path: "web/lib/admin/daily-stats.test.ts",
            added: 36,
            removed: 0,
            isNew: true,
            diff: [hunk("@@ -0,0 +1,36 @@"), ...add(dailyStatsTestLines, 7, 12)],
        },
    ],
    checks: passedChecks(["39s", "1m 08s", "1m 58s", "6m 12s", "2m 31s"]),
    chats: [
        {
            id: "admin-charts-chat",
            title: "Admin charts",
            model: "Opus 5.5",
            state: "idle",
            messages: [
                {
                    id: "admin-charts-m1",
                    role: "user",
                    time: "1:12 PM",
                    blocks: [{ type: "text", text: "Add two charts to the admin page: fights started per day, and people who synced per day. Last 30 days." }],
                },
                {
                    id: "admin-charts-m2",
                    role: "agent",
                    time: "1:16 PM",
                    seconds: 212,
                    blocks: [
                        { type: "thinking", text: "The old route only returns two totals. The charts need one value per day, and a day with no rows still has to show.", seconds: 7 },
                        {
                            type: "tools",
                            summary: "6 tool calls",
                            calls: [
                                { kind: "read", path: "web/app/api/v1/admin/stats/route.ts", lines: "1-13" },
                                { kind: "read", path: "web/lib/supabase/queries/fights-supabase-query.ts", lines: "1-24" },
                                { kind: "edit", path: "web/lib/admin/daily-stats.ts", added: 42, removed: 0 },
                                { kind: "edit", path: "web/app/api/v1/admin/stats/route.ts", added: 10, removed: 12 },
                                { kind: "edit", path: "web/lib/admin/daily-stats.test.ts", added: 36, removed: 0 },
                                { kind: "bash", command: "npm test -- lib/admin", result: "4 passed", ok: true, seconds: 1.9 },
                            ],
                        },
                        {
                            type: "text",
                            text: "Done. The stats route now returns 30 days for each chart, oldest first, in [[web/app/api/v1/admin/stats/route.ts:12]].",
                        },
                        {
                            type: "text",
                            text: "- A day with nothing still shows, as 0, so the line never skips a day. See `fillDays` in [[web/lib/admin/daily-stats.ts:29]].\n- Days follow Paris time, like the rest of the admin page.\n- Only admins can call it. Anyone else gets a 403.",
                        },
                    ],
                },
                {
                    id: "admin-charts-m3",
                    role: "user",
                    time: "1:43 PM",
                    blocks: [{ type: "text", text: "Open the PR." }],
                },
                {
                    id: "admin-charts-m4",
                    role: "agent",
                    time: "1:44 PM",
                    seconds: 14,
                    blocks: [
                        {
                            type: "tools",
                            summary: "Opened the pull request",
                            calls: [{ kind: "bash", command: "gh pr create --base develop --fill", result: "PR #449", ok: true, seconds: 2.8 }],
                        },
                        { type: "text", text: "PR #449 is open, and all 5 checks passed. It is ready for review." },
                    ],
                },
            ],
        },
    ],
    terminals: [
        {
            id: "admin-charts-zsh",
            title: "zsh",
            host: "home",
            lines: [
                { kind: "prompt", text: "gh pr checks 449" },
                { kind: "ok", text: "✔ Typecheck            39s" },
                { kind: "ok", text: "✔ Web tests            1m 08s" },
                { kind: "ok", text: "✔ Database tests       1m 58s" },
                { kind: "ok", text: "✔ iOS simulator build  6m 12s" },
                { kind: "ok", text: "✔ Bugbot review        2m 31s" },
                { kind: "out", text: "" },
                { kind: "out", text: "All checks were successful" },
            ],
        },
    ],
};

// Group image sizes -----------------------------------------------------------------------------

const groupImage = `import { supabase } from "@/lib/supabase/server";

// Every group image is stored in three sizes. A list shows the small one,
// the group page the medium one, and only the full screen view loads the large one.
export const GROUP_IMAGE_SIZES = { small: 96, medium: 320, large: 1080 } as const;
export type GroupImageSize = keyof typeof GROUP_IMAGE_SIZES;

export type GroupImage = {
    groupId: string;
    original: string;
    sizes: Partial<Record<GroupImageSize, string>>;
};

export async function readGroupImage(groupId: string): Promise<GroupImage | null> {
    const { data, error } = await supabase.from("group_images").select("group_id, original_path, sizes").eq("group_id", groupId).maybeSingle();
    if (error) throw error;
    if (!data) return null;
    return { groupId: data.group_id, original: data.original_path, sizes: data.sizes ?? {} };
}

export function groupImageUrl(image: GroupImage, size: GroupImageSize): string {
    const path = image.sizes[size];
    if (path) return publicUrl(path);
    return publicUrl(image.original);
}

function publicUrl(path: string): string {
    return supabase.storage.from("group-images").getPublicUrl(path).data.publicUrl;
}
`;

const resize = `import sharp from "sharp";
import { supabase } from "@/lib/supabase/server";
import { GROUP_IMAGE_SIZES, type GroupImageSize } from "./group-image";

// Runs once per upload. Each size is a square cut from the middle, never bigger than the photo.
export async function makeGroupImageSizes(groupId: string, original: Buffer): Promise<Record<GroupImageSize, string>> {
    const entries = await Promise.all(
        (Object.keys(GROUP_IMAGE_SIZES) as GroupImageSize[]).map(async (size) => {
            const width = GROUP_IMAGE_SIZES[size];
            const image = await sharp(original).rotate().resize({ width, height: width, fit: "cover", withoutEnlargement: true }).webp({ quality: 82 }).toBuffer();
            const path = \`\${groupId}/\${size}.webp\`;
            const { error } = await supabase.storage.from("group-images").upload(path, image, { contentType: "image/webp", upsert: true });
            if (error) throw error;
            return [size, path] as const;
        }),
    );
    const sizes = Object.fromEntries(entries) as Record<GroupImageSize, string>;
    const { error } = await supabase.from("group_images").update({ sizes }).eq("group_id", groupId);
    if (error) throw error;
    return sizes;
}
`;

const groupImageTest = `import { test } from "node:test";
import assert from "node:assert/strict";
import { groupImageUrl } from "./group-image";

test("a list asks for the small size", () => {
    const image = { groupId: "g1", original: "g1/original.jpg", sizes: { small: "g1/small.webp" } };
    assert.match(groupImageUrl(image, "small"), /g1\\/small\\.webp$/);
});

test("the full screen view asks for the large size", () => {
    const image = { groupId: "g1", original: "g1/original.jpg", sizes: { large: "g1/large.webp" } };
    assert.match(groupImageUrl(image, "large"), /g1\\/large\\.webp$/);
});
`;

const groupImageLines = lines(groupImage);
const resizeLines = lines(resize);
const groupImageTestLines = lines(groupImageTest);

const groupImageProject: Project = {
    cwd: "group-image-sizes",
    folders: fitfightFolders,
    files: {
        ...fitfightBase,
        "web/lib/groups/group-image.ts": groupImage,
        "web/lib/groups/resize.ts": resize,
        "web/lib/groups/group-image.test.ts": groupImageTest,
    },
    changes: [
        {
            path: "web/lib/groups/group-image.ts",
            added: 27,
            removed: 40,
            diff: [
                hunk("@@ -1,42 +1,29 @@"),
                ctx(groupImageLines, 1, 1),
                ctx(groupImageLines, 2, 2),
                del(3, "export function groupImageUrl(groupId: string): string {"),
                del(4, '    return supabase.storage.from("group-images").getPublicUrl(`${groupId}.jpg`).data.publicUrl;'),
                del(5, "}"),
                ...add(groupImageLines, 3, 6),
                hunk("@@ -30,12 +20,10 @@ export async function readGroupImage(groupId: string) {"),
                ...add(groupImageLines, 21, 25),
            ],
        },
        {
            path: "web/lib/groups/resize.ts",
            added: 21,
            removed: 0,
            isNew: true,
            diff: [hunk("@@ -0,0 +1,21 @@"), ...add(resizeLines, 5, 14)],
        },
        {
            path: "web/lib/groups/group-image.test.ts",
            added: 13,
            removed: 0,
            isNew: true,
            diff: [hunk("@@ -0,0 +1,13 @@"), ...add(groupImageTestLines, 1, 8)],
        },
    ],
    checks: [
        { name: "Typecheck", state: "passed", duration: "40s" },
        { name: "Web tests", state: "passed", duration: "1m 10s" },
        { name: "Database tests", state: "passed", duration: "2m 01s" },
        { name: "iOS simulator build", state: "passed", duration: "6m 30s" },
        { name: "Bugbot review", state: "failed", duration: "2m 48s" },
    ],
    chats: [
        {
            id: "group-image-chat",
            title: "Group image sizes",
            model: "Opus 5.5",
            state: "unread",
            messages: [
                {
                    id: "group-image-m1",
                    role: "user",
                    time: "11:02 AM",
                    blocks: [{ type: "text", text: "Group images load at full size in the list. Make three sizes on upload, and use the small one in lists." }],
                },
                {
                    id: "group-image-m2",
                    role: "agent",
                    time: "11:06 AM",
                    seconds: 158,
                    blocks: [
                        {
                            type: "tools",
                            summary: "5 tool calls",
                            calls: [
                                { kind: "search", query: "group-images", hits: 7 },
                                { kind: "read", path: "web/lib/groups/group-image.ts", lines: "1-42" },
                                { kind: "edit", path: "web/lib/groups/group-image.ts", added: 27, removed: 40 },
                                { kind: "edit", path: "web/lib/groups/resize.ts", added: 21, removed: 0 },
                                { kind: "edit", path: "web/lib/groups/group-image.test.ts", added: 13, removed: 0 },
                            ],
                        },
                        {
                            type: "text",
                            text: "Done. Each upload now makes three square sizes in WebP: 96, 320 and 1080 px. A list asks for the small one, about 6 KB instead of 4 MB.",
                        },
                        {
                            type: "text",
                            text: "- The sizes are made once, at upload, in [[web/lib/groups/resize.ts:6]].\n- `groupImageUrl` takes the size you need, in [[web/lib/groups/group-image.ts:21]].",
                        },
                        {
                            type: "tools",
                            summary: "Opened the pull request",
                            calls: [{ kind: "bash", command: "gh pr create --base develop --fill", result: "PR #448", ok: true, seconds: 2.6 }],
                        },
                    ],
                },
                {
                    id: "group-image-m3",
                    role: "user",
                    time: "12:41 PM",
                    blocks: [{ type: "text", text: "Bugbot commented on the PR. Is it right?" }],
                },
                {
                    id: "group-image-m4",
                    role: "agent",
                    time: "12:43 PM",
                    seconds: 22,
                    blocks: [
                        {
                            type: "tools",
                            summary: "2 tool calls",
                            calls: [
                                { kind: "bash", command: "gh pr view 448 --comments", result: "1 comment", ok: true, seconds: 1.4 },
                                { kind: "read", path: "web/lib/groups/group-image.ts", lines: "1-29" },
                            ],
                        },
                        {
                            type: "text",
                            text: "Yes, it is right. Groups made before this change have no sizes yet. For them, `groupImageUrl` falls back to the original in [[web/lib/groups/group-image.ts:24]], so the list still loads a 4 MB photo for every old group.",
                        },
                        {
                            type: "text",
                            text: "Two fixes:\n- Make the sizes for the old groups once, with a small script. About 2,300 groups, a few minutes.\n- Until that has run, ask Supabase for a resized copy on the fly instead of the original.",
                        },
                        { type: "text", text: "Should I do both?" },
                    ],
                },
            ],
        },
    ],
    terminals: [
        {
            id: "group-image-zsh",
            title: "zsh",
            host: "home",
            lines: [
                { kind: "prompt", text: "gh pr checks 448" },
                { kind: "ok", text: "✔ Typecheck            40s" },
                { kind: "ok", text: "✔ Web tests            1m 10s" },
                { kind: "ok", text: "✔ Database tests       2m 01s" },
                { kind: "ok", text: "✔ iOS simulator build  6m 30s" },
                { kind: "err", text: "✖ Bugbot review        1 comment" },
                { kind: "prompt", text: "gh pr view 448 --comments | tail -3" },
                { kind: "dim", text: "bugbot  web/lib/groups/group-image.ts:24" },
                { kind: "out", text: "Groups created before this PR have no sizes, so groupImageUrl falls back" },
                { kind: "out", text: "to the original and lists load the full image." },
            ],
        },
    ],
};

// 50+ people challenge --------------------------------------------------------------------------

const limits = `// Limits on fights. A fight has no member cap: a company fight can have hundreds of people.
// What stays limited is how many invites one person sends in an hour.

export const INVITES_PER_HOUR = 40;
export const MAX_FIGHTS_PER_PERSON = 20;

export function canInvite(sentLastHour: number): boolean {
    return sentLastHour < INVITES_PER_HOUR;
}
`;

const joinFight = `import { ApiError } from "@/lib/http";
import { supabase } from "@/lib/supabase/server";
import { MAX_FIGHTS_PER_PERSON } from "./limits";

export async function joinFight(fightId: string, userId: string): Promise<void> {
    const { data: fight, error: fightError } = await supabase.from("fights").select("ends_at").eq("id", fightId).single();
    if (fightError) throw fightError;
    if (new Date(fight.ends_at) < new Date()) throw new ApiError(409, "This fight is over");

    const { count, error: countError } = await supabase
        .from("fight_members")
        .select("fight_id", { count: "exact", head: true })
        .eq("user_id", userId);
    if (countError) throw countError;
    if ((count ?? 0) >= MAX_FIGHTS_PER_PERSON) throw new ApiError(409, "You are in too many fights");

    // No member cap: anyone with the link can join, however big the fight is.
    const { error } = await supabase.from("fight_members").insert({ fight_id: fightId, user_id: userId, steps: 0 });
    // Joining twice is not an error: the second tap does nothing.
    if (error?.code === "23505") return;
    if (error) throw error;
}
`;

const notifyMembers = `import { sendPush, type Push, type PushResult } from "@/lib/push/apns";
import { supabase } from "@/lib/supabase/server";

// A big fight means a lot of pushes at once. They go out 100 at a time, one batch after another,
// so the push service never sees thousands of requests in the same second.
const BATCH = 100;

/**
 * sent: delivered to Apple. failed: Apple said no for now, the next push tries again.
 * removed: tokens of deleted apps, cleared so they are never tried again.
 */
export type NotifyReport = { sent: number; failed: number; removed: number };

/** Sends one push to every member of a fight who allowed notifications. */
export async function notifyMembers(fightId: string, push: Push): Promise<NotifyReport> {
    const tokens = await readTokens(fightId);
    const report: NotifyReport = { sent: 0, failed: 0, removed: 0 };
    const dead: string[] = [];

    for (let start = 0; start < tokens.length; start += BATCH) {
        const batch = tokens.slice(start, start + BATCH);
        const results = await Promise.all(batch.map((token) => sendPush(token, push)));
        results.forEach((result, index) => {
            if (result.ok) report.sent += 1;
            else if (isGone(result)) dead.push(batch[index]);
            else report.failed += 1;
        });
    }

    report.removed = await removeTokens(dead);
    if (report.failed > 0) console.warn(\`notifyMembers: \${report.failed} of \${tokens.length} pushes failed for fight \${fightId}\`);
    return report;
}

// Apple says a token is gone when the app was deleted. Sending to it again only slows the next batch.
function isGone(result: PushResult): boolean {
    return !result.ok && (result.status === 410 || result.reason === "BadDeviceToken");
}

async function readTokens(fightId: string): Promise<string[]> {
    const { data, error } = await supabase
        .from("fight_members")
        .select("profiles(push_token)")
        .eq("fight_id", fightId)
        .not("profiles.push_token", "is", null);
    if (error) throw error;
    return data.flatMap((row) => (row.profiles?.push_token ? [row.profiles.push_token] : []));
}

// A dead token is cleared on the profile, so no fight sends to it again.
async function removeTokens(tokens: string[]): Promise<number> {
    if (tokens.length === 0) return 0;
    const { error } = await supabase.from("profiles").update({ push_token: null }).in("push_token", tokens);
    if (error) throw error;
    return tokens.length;
}
`;

const limitsLines = lines(limits);
const joinFightLines = lines(joinFight);
const notifyLines = lines(notifyMembers);

const fifty: Project = {
    cwd: "remove-member-cap",
    folders: fitfightFolders,
    files: {
        ...fitfightBase,
        "web/lib/fights/limits.ts": limits,
        "web/lib/fights/join-fight.ts": joinFight,
        "web/lib/notifications/notify-members.ts": notifyMembers,
    },
    changes: [
        {
            path: "web/lib/fights/join-fight.ts",
            added: 17,
            removed: 13,
            diff: [
                hunk("@@ -1,18 +1,22 @@"),
                ctx(joinFightLines, 1, 1),
                ctx(joinFightLines, 2, 2),
                del(3, 'import { MAX_FIGHTS_PER_PERSON, MAX_MEMBERS } from "./limits";'),
                ...add(joinFightLines, 3),
                ctx(joinFightLines, 4, 4),
                ctx(joinFightLines, 5, 5),
                ...add(joinFightLines, 6, 9),
                del(6, '    const { count: members } = await supabase.from("fight_members").select("user_id", { count: "exact", head: true }).eq("fight_id", fightId);'),
                del(7, '    if ((members ?? 0) >= MAX_MEMBERS) throw new ApiError(409, "This fight is full");'),
                ...add(joinFightLines, 17, 18),
            ],
        },
        {
            path: "web/lib/fights/limits.ts",
            added: 2,
            removed: 6,
            diff: [
                hunk("@@ -1,13 +1,9 @@"),
                del(1, "// Limits on fights."),
                ...add(limitsLines, 1, 2),
                ctx(limitsLines, 3, 2),
                del(3, "export const MAX_MEMBERS = 50;"),
                ctx(limitsLines, 4, 4),
                ctx(limitsLines, 5, 5),
                ctx(limitsLines, 6, 6),
                del(7, "export function isFull(memberCount: number): boolean {"),
                del(8, "    return memberCount >= MAX_MEMBERS;"),
                del(9, "}"),
                del(10, ""),
                ctx(limitsLines, 7, 11),
                ctx(limitsLines, 8, 12),
                ctx(limitsLines, 9, 13),
            ],
        },
        {
            path: "web/lib/notifications/notify-members.ts",
            added: 56,
            removed: 0,
            isNew: true,
            diff: [hunk("@@ -0,0 +1,56 @@"), ...add(notifyLines, 4, 6), ...add(notifyLines, 20, 28)],
        },
    ],
    checks: passedChecks(["38s", "1m 15s", "2m 07s", "6m 04s", "2m 22s"]),
    chats: [
        {
            id: "fifty-chat",
            title: "Remove the 50 cap",
            model: "Opus 5.5",
            state: "idle",
            messages: [
                {
                    id: "fifty-m1",
                    role: "user",
                    time: "Sun 5:58 PM",
                    blocks: [{ type: "text", text: "A company wants a fight with 120 people. Remove the 50 member cap, and make sure nothing breaks with a big group." }],
                },
                {
                    id: "fifty-m2",
                    role: "agent",
                    time: "Sun 6:05 PM",
                    seconds: 274,
                    blocks: [
                        { type: "thinking", text: "The cap is checked in one place, but notifications assumed it too: they send every push at the same time.", seconds: 11 },
                        {
                            type: "tools",
                            summary: "6 tool calls",
                            calls: [
                                { kind: "search", query: "MAX_MEMBERS", hits: 4 },
                                { kind: "read", path: "web/lib/fights/join-fight.ts", lines: "1-18" },
                                { kind: "edit", path: "web/lib/fights/limits.ts", added: 2, removed: 6 },
                                { kind: "edit", path: "web/lib/fights/join-fight.ts", added: 17, removed: 13 },
                                { kind: "edit", path: "web/lib/notifications/notify-members.ts", added: 56, removed: 0 },
                                { kind: "bash", command: "npm test", result: "212 passed", ok: true, seconds: 38.4 },
                            ],
                        },
                        { type: "text", text: "Done. A fight has no member cap now." },
                        {
                            type: "text",
                            text: "- Joining no longer counts the members, in [[web/lib/fights/join-fight.ts:17]].\n- Pushes go out 100 at a time, see [[web/lib/notifications/notify-members.ts:20]]. A dead token is removed, so the next push is faster.\n- I tried a fight with 500 fake members: the standings come back in 120 ms.",
                        },
                    ],
                },
                {
                    id: "fifty-m3",
                    role: "user",
                    time: "Sun 6:31 PM",
                    blocks: [{ type: "text", text: "Merge it into develop." }],
                },
                {
                    id: "fifty-m4",
                    role: "agent",
                    time: "Sun 6:32 PM",
                    seconds: 9,
                    blocks: [
                        {
                            type: "tools",
                            summary: "Merged the pull request",
                            calls: [{ kind: "bash", command: "gh pr merge 446 --squash --delete-branch", result: "Merged", ok: true, seconds: 3.4 }],
                        },
                        { type: "text", text: "Merged into develop as PR #446." },
                    ],
                },
            ],
        },
    ],
    terminals: [
        {
            id: "fifty-zsh",
            title: "zsh",
            host: "home",
            lines: [
                { kind: "prompt", text: "gh pr merge 446 --squash --delete-branch" },
                { kind: "ok", text: "✔ Squashed and merged pull request #446 (Remove the 50 member cap)" },
                { kind: "ok", text: "✔ Deleted branch bern/remove-member-cap" },
                { kind: "prompt", text: "git log --oneline -3 origin/develop" },
                { kind: "out", text: "a41c9e2 Remove the 50 member cap (#446)" },
                { kind: "out", text: "7d02b18 Group invites expire after 7 days (#445)" },
                { kind: "out", text: "e5b7310 Standings: show who synced today (#444)" },
            ],
        },
    ],
};

export const fitfightProjects: Record<string, Project> = {
    "ide-rebuild": ideRebuild,
    strava,
    "admin-charts": adminCharts,
    "group-image": groupImageProject,
    fifty,
};
