"use client";

// The Usage page's own world: the windows of each Claude account at "now", the chats that stopped at a usage limit
// and wait for its reset (TODO.md section 23), the order in which accounts take over at a limit (ARCHITECTURE.md
// section 8), and where the dollars went. The accounts and their numbers come from ../data (`claudeAccounts`).
//
// One number differs from Settings on purpose, and the page's story stands on it: at "now" account a, the account
// of Work, has used all of its weekly Fable limit (Settings shows 3%). The next account of Work's order, account c,
// is a Pro plan with no Fable, so the two Work chats on Fable can move nowhere: they wait for Thursday.
// The 5-hour windows reset at times that fit "now" (6:42 PM); the weekly resets are the ones of Settings.

import { MINUTE, NOW, agents, ago, claudeAccounts, fmt, seeded, spend, workspaces, type HostId } from "../data";
import { savedSetting } from "./machines.data";
import { createStore } from "./tools.data";

const at = (iso: string) => Date.parse(`${iso}+01:00`);
const HOUR = 60 * MINUTE;

// Accounts -----------------------------------------------------------------------------------------------------------

/** A part of a window: what a workspace took of it, in percent of the window. */
export type Part = { label: string; value: number };
export type AccountWindows = {
    id: string;
    name: string;
    org: string;
    plan: string;
    /** The 5-hour window: percent used, when it resets (null: it starts with the next message), and what took it. */
    five: { used: number; resetsAt: number | null; parts: Part[] };
    week: { used: number; resetsAt: number; parts: Part[] };
    /** The weekly limit of Fable alone, in percent. null: the plan has no Fable. */
    fable: number | null;
};

const own: Record<string, { fiveReset: number | null; weekReset: number; five: Part[]; week: Part[]; fable?: number | null }> = {
    b: {
        fiveReset: NOW + 220 * MINUTE,
        weekReset: at("2026-11-20T09:00:00"),
        five: [
            { label: "Conductor IDE rebuild", value: 9 },
            { label: "Strava TOS workaround", value: 6 },
            { label: "Standings tie-break and 3 others", value: 6 },
        ],
        week: [
            { label: "Conductor IDE rebuild", value: 17 },
            { label: "Strava TOS workaround", value: 9 },
            { label: "F1 realtime dashboard", value: 5 },
            { label: "6 others", value: 7 },
        ],
    },
    a: {
        fiveReset: NOW + 170 * MINUTE,
        weekReset: at("2026-11-19T18:00:00"),
        five: [
            { label: "Part 5 cards A37 to E64", value: 3 },
            { label: "Voice agent call architecture", value: 1 },
        ],
        week: [
            { label: "Part 5 cards A37 to E64", value: 7 },
            { label: "Voice agent call architecture", value: 6 },
            { label: "Part 4 skeleton", value: 3 },
            { label: "2 others", value: 1 },
        ],
        fable: 100,
    },
    c: {
        fiveReset: null,
        weekReset: at("2026-11-16T11:00:00"),
        five: [],
        week: [
            { label: "Group image sizes", value: 4 },
            { label: "50+ people challenge", value: 2 },
        ],
        fable: null,
    },
};

export const accounts: AccountWindows[] = claudeAccounts.map((account) => {
    const mine = own[account.id];
    return {
        id: account.id,
        name: account.name,
        org: account.org,
        plan: account.plan,
        five: { used: account.fiveHour, resetsAt: mine.fiveReset, parts: mine.five },
        week: { used: account.week, resetsAt: mine.weekReset, parts: mine.week },
        fable: mine.fable === undefined ? account.fable : mine.fable,
    };
});
export const accountById = new Map(accounts.map((account) => [account.id, account]));
/** "account b" */
export const shortName = (id: string) => `account ${id}`;

/** Each organization has an ordered list of accounts. At a limit a chat moves to the next one that has usage. */
export const orders: { org: string; accounts: string[] }[] = [
    { org: "Personal", accounts: ["b", "c"] },
    { org: "Work", accounts: ["a", "c"] },
];

/** "at 10:22 PM" today, "tomorrow at 11:00 AM", "Thursday at 6:00 PM". */
export function when(time: number, now: number): string {
    const day = (value: number) => new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/Paris", weekday: "long" }).format(value);
    const days = Math.round((Date.parse(new Date(time).toLocaleDateString("en-CA", { timeZone: "Europe/Paris" })) - Date.parse(new Date(now).toLocaleDateString("en-CA", { timeZone: "Europe/Paris" }))) / (24 * HOUR));
    return days <= 0 ? `at ${fmt.clock(time)}` : days === 1 ? `tomorrow at ${fmt.clock(time)}` : `${day(time)} at ${fmt.clock(time)}`;
}
/** "3 h 40 min", "3 days 23 h": how long until a time. */
export function until(time: number, now: number): string {
    const minutes = Math.max(0, Math.round((time - now) / MINUTE));
    if (minutes < 60) return `${minutes} min`;
    if (minutes < 24 * 60) return `${Math.floor(minutes / 60)} h ${String(minutes % 60).padStart(2, "0")} min`;
    const days = Math.floor(minutes / (24 * 60));
    return `${days} ${days === 1 ? "day" : "days"} ${Math.floor((minutes % (24 * 60)) / 60)} h`;
}

// Chats that wait for a reset ---------------------------------------------------------------------------------------------------

export type Waiting = {
    id: string;
    /** The chat's title, and the workspace it belongs to. */
    chat: string;
    workspace: string;
    host: HostId;
    model: string;
    account: string;
    /** "Fable weekly limit" */
    limit: string;
    stoppedAt: number;
    resetsAt: number;
    /** Where it stood when the limit came. */
    doing: string;
};

const title = (id: string) => workspaces.find((workspace) => workspace.id === id)?.title ?? id;
const fableReset = own.a.weekReset;

/** The oldest wait first: at the reset it goes first, then one chat every 30 seconds. */
export const waiting: Waiting[] = [
    { id: "part-4-build.fix", chat: "Fix the failing test", workspace: title("part-4-build"), host: "this", model: "Fable 5.2", account: "a", limit: "Fable weekly limit", stoppedAt: ago(196), resetsAt: fableReset, doing: "It had found why e06_session fails" },
    { id: "voice-agent.review", chat: "Second opinion on the call design", workspace: title("voice-agent"), host: "work", model: "Fable 5.2", account: "a", limit: "Fable weekly limit", stoppedAt: ago(90), resetsAt: fableReset, doing: "It was reading the latency budget" },
];

/** One minute after the reset the engine reads the limits again, then continues one chat every 30 seconds. */
export const continuesAt = (wait: Waiting, place: number) => wait.resetsAt + MINUTE + place * 30_000;

export type LongestWait = "5h" | "24h" | "any";
export const longestWaits: { value: LongestWait; label: string; ms: number }[] = [
    { value: "5h", label: "5 hours", ms: 5 * HOUR },
    { value: "24h", label: "24 hours", ms: 24 * HOUR },
    { value: "any", label: "Any", ms: Infinity },
];

type UsageState = {
    /** Which window the account cards show. */
    window: "five" | "week";
    /** The period of the spend. */
    period: "today" | "week";
    /** "Continue at the reset": wait for the reset, then continue the chat. */
    continueAtReset: boolean;
    longestWait: LongestWait;
    /** Settings, "Switch accounts at the limit". */
    autoSwitch: boolean;
    /** Settings, "Account for new chats": "auto" or an account. */
    newChats: string;
    /** A chat the owner armed or disarmed by hand: it no longer follows the setting. */
    armed: Record<string, boolean>;
    /** A chat the owner moved to another account: it went on there. */
    moved: Record<string, string>;
};

const savedSwitch = savedSetting("usage.autoSwitch");
const savedNew = savedSetting("account.forNewChats");
export const usageStore = createStore<UsageState>({
    window: "five",
    period: "today",
    continueAtReset: true,
    longestWait: "any",
    autoSwitch: typeof savedSwitch === "boolean" ? savedSwitch : true,
    newChats: typeof savedNew === "string" && (savedNew === "auto" || accountById.has(savedNew)) ? savedNew : "auto",
    armed: {},
    moved: {},
});

/** What a waiting chat does at the reset, from the setting, the longest wait and the owner's own choice for it. */
export function fateOf(wait: Waiting, state: Pick<UsageState, "continueAtReset" | "longestWait" | "armed">, now: number): { armed: boolean; tooFar: boolean } {
    const limit = longestWaits.find((item) => item.value === state.longestWait)?.ms ?? Infinity;
    const tooFar = wait.resetsAt - now > limit;
    return { armed: (state.armed[wait.id] ?? state.continueAtReset) && !tooFar, tooFar };
}

// Spend ------------------------------------------------------------------------------------------------------------------

/** The week by model, in dollars at API prices: shares of the week's total, the same total as the Overview shows. */
const weekTotal = spend.week.parts.reduce((sum, part) => sum + part.value, 0);
const cents = (value: number) => Math.round(value * 100) / 100;
export const weekByModel: Part[] = (() => {
    const shares: [string, number][] = [
        ["Fable 5.2", 0.385],
        ["Opus 5.5", 0.365],
        ["Sonnet 5.5", 0.165],
        ["DeepSeek V4.1 Flash", 0.065],
    ];
    const parts = shares.map(([label, share]) => ({ label, value: cents(weekTotal * share) }));
    // The last model takes what is left, so the parts add up to the total to the cent.
    return [...parts, { label: "Grok 4.7 High Fast", value: cents(weekTotal - parts.reduce((sum, part) => sum + part.value, 0)) }];
})();

/** The week by workspace, with the model that did most of it, the tokens and the hours of work. */
export const weekByWorkspace = spend.week.parts.map((part) => {
    const lead = agents.find((agent) => agent.id === part.id);
    const next = seeded(`${part.id}.week`);
    return { id: part.id, label: part.label, cost: part.value, model: lead?.model ?? "Opus 5.5", tokens: Math.round(part.value * (40_000 + next() * 18_000)), hours: Math.round((part.value / 9 + next() * 2) * 10) / 10, task: lead?.task ?? part.label };
});

/** Of a number of tokens, the share that went in. The rest came out. */
export const tokensIn = (id: string, tokens: number) => Math.round(tokens * (0.8 + seeded(`${id}.in`)() * 0.12));
