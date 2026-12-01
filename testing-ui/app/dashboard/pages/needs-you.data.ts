// What waits on the owner beyond the agents that are stopped (TODO.md, section 30): work to test, tasks only the owner
// can do, and decisions whose default stands if nobody answers. The agents that ask or failed come live from state.ts.
// One world: every item names a workspace, a Mac and a pull request of ../data.ts.

import type { DashAgent } from "../data";

export type Kind = "decide" | "test" | "do";
/** A drawing of what the agent's screenshot shows. */
export type Picture = "charts" | "sizes" | "standings" | "riviera" | "sorbet";

/** A page of the workspace's own running app. `start`: the app is not running yet, the engine starts it first. */
export type Link = { label: string; address: string; start?: boolean };
export type Option = { id: string; title: string; summary?: string; /** The proposal: the default that stands. */ proposed?: boolean; picture?: Picture };

type Base = {
    id: string;
    /** The workspace it comes from (an id of ../data.ts), or null when it is about the owner's own Macs and files. */
    workspace: string | null;
    project: string;
    /** In plain words, for the owner. */
    title: string;
    /** Minutes it has waited at "now". */
    waited: number;
    /** What the wait costs. */
    cost: string;
};
export type Decide = Base & {
    kind: "decide";
    /** Where the question was found. */
    from: string;
    question: string;
    options: Option[];
    /** Versions to choose between: the options show as pictures. */
    pick?: boolean;
    links?: Link[];
};
export type Test = Base & {
    kind: "test";
    what: string;
    links: Link[];
    /** One to five steps, written by the agent that built it. */
    steps: string[];
    /** The account and the data to have. Never a password. */
    account?: string;
    picture?: Picture;
    /** Not a page: the call the agent wrote, and what it answers. */
    tryIt?: { command: string; output: string };
    checks: string[];
};
export type Do = Base & {
    kind: "do";
    why: string;
    steps: { text: string; command?: string }[];
    /** What the engine looks at when the owner says Done. */
    check: { doing: string; ok: string };
    /** The agent that can go on once it is done. */
    frees?: string;
};
export type Item = Decide | Test | Do;

export const projectOf: Record<string, string> = { fitfight: "FitFight", bastion: "Bastion", "voice-agent": "Voice agent", pitlane: "Pitlane", blend: "Blend" };

// The agents that are stopped ---------------------------------------------------------------------------------------

/** What will happen once a command is allowed, after the command itself, by agent. */
export const happens: Record<string, string[]> = {
    "tie-break": ["The web app answers at http://home-mac:3000", "It runs until you stop it, in the workspace's terminal"],
};

/** What a failed agent can do next, in plain words. `retry` and `aside` are the two answers of state.ts. */
const failures: Record<string, { title: string; question: string; retry: string; aside: string; proposed?: "retry" }> = {
    scaleway: {
        title: "Scaleway auto scaling stopped: scw has no access to the project",
        question: "The scw CLI was refused on the project voice-agent-prod, so the scaling rules are written but not tested. What should the agent do?",
        retry: "After you log in to scw on Work Mac",
        aside: "Keep the rules as they are, not tested",
    },
    "proto-compat": {
        title: "Two __pycache__ files went into a commit by mistake",
        question: "The schema check passed: 0 breaking changes. But its commit took two files of __pycache__ with it. What should the agent do?",
        retry: "Take the two files out, ignore __pycache__, commit again",
        aside: "Leave the commit as it is",
        proposed: "retry",
    },
};

/** A failed agent as a decision with two answers and room for the owner's own words. */
export function failureOf(agent: DashAgent): { title: string; question: string; options: Option[] } {
    const known = failures[agent.id];
    return {
        title: known?.title ?? `${agent.name} stopped: ${agent.error ?? "an error"}`,
        question: known?.question ?? `${agent.name} stopped on an error: ${agent.error ?? "it did not say which"}. What should the agent do?`,
        options: [
            { id: "retry", title: "Try again", summary: known?.retry ?? "From the step that failed", proposed: known?.proposed === "retry" },
            { id: "aside", title: "Set it aside", summary: known?.aside ?? "The agent stops here" },
        ],
    };
}

// To test -----------------------------------------------------------------------------------------------------------

/** Shows once the owner allowed the dev server of Standings tie-break: the page it was started for. */
export const tiedFight: Test = {
    id: "test-tie",
    kind: "test",
    workspace: "tie-break",
    project: "FitFight",
    title: "Look at a tied fight: the ranks read 1, 1, 3",
    waited: 0,
    cost: "The pull request waits for your eyes",
    what: "Two members with the same score now share a rank, and the next one skips a place.",
    links: [{ label: "/fights/42", address: "http://home-mac:3000/fights/42" }],
    steps: ["Two members share the first place, with the same score.", "The next member is third, not second.", "On your phone the same address opens the same page."],
    account: "The seed made the fight 42 with a tie. No login needed.",
    picture: "standings",
    checks: ["14 tests pass", "1 note from the reviewer, no bug"],
};

export const tests: Test[] = [
    {
        id: "test-charts",
        kind: "test",
        workspace: "admin-charts",
        project: "FitFight",
        title: "Test the three charts of the admin page",
        waited: 60,
        cost: "Pull request #449 waits for your eyes",
        what: "The admin page got three charts: sign-ups, fights a day and active members.",
        links: [{ label: "/admin", address: "http://localhost:4312/admin" }],
        steps: ["The three charts show, each with its title and its last value.", "Choose Last 30 days. The charts redraw without a jump.", "Point at a bar. A small card gives the day and the count."],
        account: "Log in with the admin account of .env.local. The seed made 3 groups and 40 fights.",
        picture: "charts",
        checks: ["Lint clean", "86 lines added"],
    },
    {
        id: "test-sizes",
        kind: "test",
        workspace: "group-image",
        project: "FitFight",
        title: "Upload a group picture and see its three sizes",
        waited: 120,
        cost: "Pull request #448 waits for your eyes",
        what: "A group picture is now resized when it is uploaded: 160, 640 and 1,280 pixels wide.",
        links: [{ label: "/groups/new", address: "http://localhost:4313/groups/new", start: true }],
        steps: ["Make a group and give it a picture heavier than 2 MB.", "The group page shows it sharp, without a wait.", "Open the picture alone. Its address ends with 640.webp."],
        account: "Log in with the test account of .env.local.",
        picture: "sizes",
        checks: ["43 lines added", "1 comment from Bugbot"],
    },
    {
        id: "test-scan",
        kind: "test",
        workspace: "voice-agent",
        project: "Voice agent",
        title: "Try the scan of the GRIB2 headers",
        waited: 4,
        cost: "The agent is done and waits for your yes",
        what: "Not a page: a tool that reads the header of every message of a GRIB2 file.",
        links: [],
        steps: ["Every message of the 3 sample files is read.", "A file cut in half is said unreadable, not skipped."],
        tryIt: { command: "uv run tools/scan_headers.py samples/", output: "3 files, 1,204 messages\n0 unreadable" },
        checks: ["142 lines added", "the agent ran it on Work Mac"],
    },
];

/** Cleared earlier today, and still there to reopen. */
export const riviera: Test = {
    id: "test-riviera",
    kind: "test",
    workspace: "ide-rebuild",
    project: "Bastion",
    title: "Look at Riviera, the ninth design",
    waited: 96,
    cost: "The agent goes on with the next designs",
    what: "A light design: the chat in the middle, the workspaces on a sand sidebar, one blue.",
    links: [{ label: "/preview/v09", address: "http://localhost:4318/preview/v09" }],
    steps: ["The chat is the hero: nothing covers it.", "Few controls show. The rest comes on hover.", "Allow the command of the chat Tie-break rule: the card turns into one line."],
    picture: "riviera",
    checks: ["7 screenshots", "no page error"],
};

// To do -------------------------------------------------------------------------------------------------------------

export const tasks: Do[] = [
    {
        id: "do-scw",
        kind: "do",
        workspace: "scaleway",
        project: "Voice agent",
        title: "Log in to the scw CLI on Work Mac",
        waited: 37,
        cost: "Scaleway auto scaling database is stopped on it",
        why: "Only you have the Scaleway password. The agent wrote the scaling rules and cannot test them without it.",
        steps: [{ text: "Open a terminal on Work Mac", command: "ssh work-mac" }, { text: "Log in, and choose the project voice-agent-prod", command: "scw init" }],
        check: { doing: "Looking if scw answers on the project", ok: "scw answers on voice-agent-prod" },
        frees: "scaleway",
    },
    {
        id: "do-record",
        kind: "do",
        workspace: null,
        project: "Bastion",
        title: "Let the engine record the screen of Home Mac",
        waited: 190,
        cost: "No agent can film its proof on Home Mac until then",
        why: "An agent films 15 seconds of each page it changed, so you know what to expect before you open it. macOS asks you once.",
        steps: [{ text: "On Home Mac, open System Settings, then Privacy and Security, then Screen Recording" }, { text: "Turn on Bastion Engine" }],
        check: { doing: "Asking macOS if the engine may record", ok: "The engine may record the screen of Home Mac" },
    },
];

// Decisions whose default stands --------------------------------------------------------------------------------------

export const defaults: Decide[] = [
    {
        id: "decide-2x",
        kind: "decide",
        workspace: "group-image",
        project: "FitFight",
        title: "Keep the 2x size of group pictures?",
        waited: 118,
        cost: "Tomorrow at 9:00 the agent keeps it",
        from: "A question at the end of its answer",
        question: "Bugbot says the 2x size is never used on the web. Keep it for the iPhone app, or drop it?",
        options: [
            { id: "keep", title: "Keep it", summary: "The iPhone app shows it on large screens", proposed: true },
            { id: "drop", title: "Drop it", summary: "One file less for each picture" },
        ],
    },
    {
        id: "decide-design",
        kind: "decide",
        workspace: "ide-rebuild",
        project: "Bastion",
        title: "Which design do the next ones start from?",
        waited: 34,
        cost: "With no answer it writes all 20 first",
        from: "A choice between versions",
        question: "Riviera and Sorbet are written, with 7 screenshots each. Which one do the next designs start from?",
        pick: true,
        options: [
            { id: "riviera", title: "Riviera", picture: "riviera" },
            { id: "sorbet", title: "Sorbet", picture: "sorbet" },
            { id: "all", title: "Write all 20 first", proposed: true },
        ],
        links: [
            { label: "Riviera", address: "http://localhost:4318/preview/v09" },
            { label: "Sorbet", address: "http://localhost:4318/preview/v10" },
        ],
    },
    {
        id: "decide-merge",
        kind: "decide",
        workspace: null,
        project: "Bastion",
        title: "Does Works on a test also merge?",
        waited: 2 * 24 * 60,
        cost: "Silence means the default stands",
        from: "A decision list in docs/TODO.md",
        question: "When you say Works on a test, does Bastion also merge its pull request, where the ship level allows it?",
        options: [
            { id: "no", title: "No, it only marks the card", summary: "Merging stays with the ship level", proposed: true },
            { id: "yes", title: "Yes, it merges too", summary: "One click less for each pull request" },
        ],
    },
    {
        id: "decide-again",
        kind: "decide",
        workspace: null,
        project: "Bastion",
        title: "After Does not work, does the agent start again at once?",
        waited: 2 * 24 * 60,
        cost: "Silence means the default stands",
        from: "A decision list in docs/TODO.md",
        question: "You said Does not work and wrote a note. Does the chat that built it start again at once, or wait for more notes?",
        options: [
            { id: "once", title: "At once", summary: "More notes can follow as messages", proposed: true },
            { id: "wait", title: "It waits", summary: "Until you say go" },
        ],
    },
];

// Done today ----------------------------------------------------------------------------------------------------------

/** What was cleared, and by whom: the owner, the engine (its cause is gone) or Chief (two items that were one). */
export type Cleared = { id: string; title: string; by: "you" | "engine" | "chief"; how: string; /** Minutes ago. */ at: number; /** An item of this file can come back. */ item?: Item };

export const clearedToday: Cleared[] = [
    { id: "cleared-e62", title: "Card E62: its check failed, and the agent asks to fix it", by: "chief", how: "Two items that were one", at: 54 },
    { id: "cleared-lint", title: "The lint of Admin charts failed", by: "engine", how: "The agent fixed it", at: 62 },
    { id: "test-riviera", title: riviera.title, by: "you", how: "Works", at: 88, item: riviera },
];
