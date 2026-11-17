// The memory of the Dashboard's fake world (TODO.md, section 32): one fact each, in the owner's plain words.
// The rules come from BRIEF.md and CONVENTIONS.md, the facts and briefs from the world of ../data.ts (its workspaces,
// Macs and accounts), the decisions and ideas from the owner's notes in docs/TODO.md.
// Times are minutes before "now" of ../data.ts. The page turns them into real times for the block that shows them.

import type { AgentMemory, MemorySource, MemoryUse } from "@/components/ui/agent-memory";
import { ago } from "../data";

/** The kinds of the owner's section 32.1, after the rules, which come first and apply everywhere. */
export const kinds = ["Facts", "Decisions", "Briefs", "Ideas"] as const;
export type Kind = (typeof kinds)[number];

/** A memory, and the workspace its source can be opened in. */
export type Memory = AgentMemory & { workspace?: string };

const HOUR = 60;
const DAY = 24 * HOUR;

type Seed = {
    id: string;
    /** Without a kind it is a rule. */
    kind?: Kind;
    text: string;
    /** Where it came from: the owner's words to Chief, a chat, an answer in Needs you, or a file. */
    from: "told" | "thread" | "decision" | { file: string };
    /** Minutes ago. */
    at: number;
    quote?: string;
    question?: string;
    uses?: number;
    /** Where it was used, newest first: who, what it did because of it, minutes ago. */
    used?: [who: string, how: string, at: number][];
    /** An agent guessed it: it waits for the owner. */
    guessed?: boolean;
    workspace?: string;
};

const seeds: Seed[] = [
    // Rules --------------------------------------------------------------------------------------------------------
    {
        id: "quality",
        text: "Everything shown is finished to production quality, never a sketch",
        from: "told",
        at: 28 * DAY,
        quote: "No quick sketches or half-done passes. A rough version makes me reject ideas that could help the business.",
        uses: 41,
        used: [
            ["Reviewer of Conductor IDE rebuild", "Reads variant 10 against the brief before you see it", 6],
            ["Conductor IDE rebuild", "Took the 7 screenshots of variant 10 again before it said done", 34],
            ["Admin charts", "Fixed the lint before it opened pull request #449", 62],
        ],
    },
    {
        id: "pretty",
        text: "Pretty comes first: calm and clean, never techy",
        from: "thread",
        at: 9 * DAY,
        quote: "They feel way too techy. They lack taste. They lack prettiness.",
        uses: 23,
        used: [
            ["Conductor IDE rebuild", "Kept variant 10 to five colors, each with one job", 71],
            ["Conductor IDE rebuild", "Took the status bar out of variant 9", 128],
        ],
        workspace: "ide-rebuild",
    },
    {
        id: "controls",
        text: "Few visible controls: the rest shows on hover or lives in a menu",
        from: "thread",
        at: 9 * DAY,
        quote: "So many colors, buttons everywhere. You don't know what to look at.",
        uses: 17,
        used: [["Conductor IDE rebuild", "Moved four toolbar icons of variant 11 into one menu", 19]],
        workspace: "ide-rebuild",
    },
    {
        id: "strings",
        text: "No ALL CAPS labels, no emojis, no em dash or en dash in a string",
        from: { file: "BRIEF.md" },
        at: 9 * DAY,
        quote: "Use a comma, a period or a colon.",
        uses: 36,
        used: [
            ["Chief", "Wrote the title of a Needs you item with a colon", 9],
            ["Admin charts", "Named the three charts in sentence case", 96],
        ],
    },
    {
        id: "dots",
        text: "No meta strings joined with middle dots, no label above every block",
        from: { file: "BRIEF.md" },
        at: 9 * DAY,
        uses: 12,
        used: [["Conductor IDE rebuild", "Wrote the time and the branch of a chat as one sentence", 44]],
    },
    {
        id: "neutral",
        text: "Never a hex for a neutral: every grey comes from the theme",
        from: { file: "CONVENTIONS.md" },
        at: 2 * DAY,
        uses: 9,
        used: [["Conductor IDE rebuild", "Variant 11 takes its surfaces from the theme", 27]],
    },
    {
        id: "status",
        text: "Amber means needs you, green passed and red failed, everywhere",
        from: { file: "CONVENTIONS.md" },
        at: 2 * DAY,
        uses: 14,
        used: [["Admin charts", "Kept red for failed sign-ups only", 104]],
    },
    {
        id: "brief",
        text: "Keep replies brief: a few lines, no sections unless asked",
        from: "told",
        at: 12 * DAY,
        quote: "Keep replies brief.",
        uses: 58,
        used: [
            ["Standings tie-break", "Asked for the dev server in two sentences", 1],
            ["Chief", "Summed up three reports in two lines", 4],
            ["Voice agent call architecture", "Said the scan is done in one line", 4],
        ],
    },
    {
        id: "commit",
        text: "Never git commit -a in a shared folder: commit explicit paths",
        from: "told",
        at: 11 * DAY,
        quote: "Never git commit -a. Other sessions edit the same folder.",
        uses: 11,
        used: [
            ["Part 5 cards A37 to E64", "Committed card E62 file by file", 52],
            ["Standings tie-break", "Committed score-fight.ts and its test, nothing else", 14],
        ],
    },
    {
        id: "silence",
        text: "A decision list is numbered, and silence means the default stands",
        from: "told",
        at: 5 * DAY,
        quote: "Silence means the default stands.",
        uses: 7,
        used: [["Chief", "Folded the defaults of Needs you into one group", 31]],
    },
    {
        id: "types",
        text: "TypeScript strict, no any, four spaces",
        from: { file: "BRIEF.md" },
        at: 9 * DAY,
        uses: 44,
        used: [
            ["Test writer of Standings tie-break", "Typed the two tests of a tie without any", 23],
            ["Admin charts", "Typed the points of the three charts", 98],
        ],
    },

    // Facts --------------------------------------------------------------------------------------------------------
    {
        id: "paris",
        kind: "Facts",
        text: "Works from Paris: every time is a Paris time",
        from: "told",
        at: 26 * DAY,
        uses: 9,
        used: [["Chief", "Wrote 6:42 PM, not the time of the server", 12]],
    },
    {
        id: "home-mac",
        kind: "Facts",
        text: "Home Mac is a Mac Studio that never sleeps, reached over Tailscale",
        from: "thread",
        at: 19 * DAY,
        quote: "The home Mac never sleeps.",
        uses: 19,
        used: [
            ["Standings tie-break", "Asked to start the web app there, so your phone can open it", 1],
            ["Chief", "Planned the habits of the week on it", 3 * HOUR],
        ],
        workspace: "tie-break",
    },
    {
        id: "accounts",
        kind: "Facts",
        text: "Three Claude accounts: b is Personal, a is Work and c is the spare one",
        from: "told",
        at: 24 * DAY,
        uses: 28,
        used: [
            ["Chief", "Started Part 5 cards on account a", 130],
            ["Chief", "Left account c alone: it has no window open", 5 * HOUR],
        ],
    },
    {
        id: "fitfight",
        kind: "Facts",
        text: "FitFight is the main project: most workspaces are on it",
        from: "thread",
        at: 2 * DAY,
        quote: "I have 15 workspaces, but most of them are one project, FitFight.",
        uses: 8,
        used: [["Chief", "Listed the items of FitFight first in Needs you", 31]],
    },
    {
        id: "develop",
        kind: "Facts",
        text: "In FitFight, branches start from develop and pull requests go back to it",
        from: "thread",
        at: 16 * DAY,
        uses: 31,
        used: [
            ["Reviewer of Standings tie-break", "Read the diff against origin/develop", 12],
            ["Admin charts", "Opened pull request #449 against develop", 60],
        ],
        workspace: "admin-charts",
    },
    {
        id: "conductor",
        kind: "Facts",
        text: "Loves Conductor: clean, beautiful, calm, pretty",
        from: "thread",
        at: 9 * DAY,
        quote: "Make something aesthetically pleasing, like a very, very good designer.",
        uses: 6,
        used: [["Conductor IDE rebuild", "Looked at Conductor's sidebar before it drew variant 9", 150]],
        workspace: "ide-rebuild",
    },
    {
        id: "strava-terms",
        kind: "Facts",
        text: "Strava's API terms, 2.14: no data of one member shown to another",
        from: { file: "strava.com/legal" },
        at: 39,
        uses: 5,
        used: [
            ["Strava TOS workaround", "Kept each member's activities out of the group feed", 21],
            ["Test writer of Strava TOS workaround", "Writes a replay test for a deleted activity", 8],
        ],
        workspace: "strava",
    },
    {
        id: "iphone",
        kind: "Facts",
        text: "Older iPhone builds of FitFight ignore a field they do not know",
        from: "thread",
        at: 10,
        uses: 2,
        used: [["Reviewer of Standings tie-break", "Found no bug in the new rank field", 10]],
        workspace: "tie-break",
    },

    // Decisions ----------------------------------------------------------------------------------------------------
    {
        id: "ties",
        kind: "Decisions",
        text: "In FitFight, tied members rank 1, 1, 3",
        from: "decision",
        at: 30,
        question: "Two members tie for first. What rank does the next one get?",
        quote: "Third. 1, 1, 3.",
        uses: 4,
        used: [
            ["Test writer of Standings tie-break", "Wrote 2 tests for a tie", 23],
            ["Standings tie-break", "Changed score-fight.ts to rank 1, 1, 3", 26],
        ],
    },
    {
        id: "floating",
        kind: "Decisions",
        text: "Nothing covers the chat: Dockview's floating groups are turned off",
        from: "decision",
        at: 73,
        question: "Dockview can let a panel float over the others. Keep that?",
        quote: "No. Panels sit side by side.",
        uses: 3,
        used: [["Conductor IDE rebuild", "Turned them off with one option in variant 11", 30]],
    },
    {
        id: "name",
        kind: "Decisions",
        text: "The page of everything that waits is called Needs you",
        from: "decision",
        at: 2 * DAY,
        question: "The name of the page: Needs you, To do, Desk or Inbox?",
        quote: "Needs you. Inbox stays free.",
        uses: 6,
        used: [["Chief", "Said three things need you, not three notifications", 9]],
    },
    {
        id: "first-design",
        kind: "Decisions",
        text: "The dark modern design is out: too techy, too many colors and buttons",
        from: "decision",
        at: 9 * DAY,
        question: "Does the first design of Pitwall go on?",
        quote: "No. Make ten new ones.",
        uses: 12,
        used: [["Conductor IDE rebuild", "Compared variant 10 with it: clearly calmer", 36]],
    },
    {
        id: "cap",
        kind: "Decisions",
        text: "A FitFight group has no cap of 50 members anymore",
        from: "decision",
        at: 7 * DAY,
        question: "Keep a cap on the members of a group?",
        quote: "No cap.",
        uses: 3,
        used: [["Admin charts", "Let the chart of members grow past 50", 101]],
    },

    // Briefs -------------------------------------------------------------------------------------------------------
    {
        id: "brief-tie-break",
        kind: "Briefs",
        text: "Standings tie-break: 14 tests pass. Open: the dev server",
        from: "thread",
        at: 1,
        uses: 2,
        used: [["Chief", "Passed its question on to Needs you", 1]],
        workspace: "tie-break",
    },
    {
        id: "brief-voice",
        kind: "Briefs",
        text: "Voice agent call architecture: the GRIB2 scan is done. Nothing open",
        from: "thread",
        at: 4,
        uses: 1,
        used: [["Chief", "Read it instead of the whole chat", 4]],
        workspace: "voice-agent",
    },
    {
        id: "brief-scaleway",
        kind: "Briefs",
        text: "Scaleway auto scaling: rules written. Open: scw has no access",
        from: "thread",
        at: 38,
        uses: 2,
        used: [["Chief", "Wrote you a task: log in to scw on Work Mac", 37]],
        workspace: "scaleway",
    },
    {
        id: "brief-group-image",
        kind: "Briefs",
        text: "Group image sizes: PR #448 is open. Open: keep the 2x size?",
        from: "thread",
        at: 2 * HOUR,
        uses: 1,
        used: [["Chief", "Made its open question a decision with a default", 118]],
        workspace: "group-image",
    },

    // Ideas --------------------------------------------------------------------------------------------------------
    {
        id: "idea-habits",
        kind: "Ideas",
        text: "Habits: agents that run every week by themselves",
        from: "told",
        at: 3 * DAY,
        quote: "Once a week there is an agent that does a security check of the app.",
        uses: 3,
        used: [["Chief", "Made the three habits of FitFight from it", 2 * DAY]],
    },
    {
        id: "idea-link",
        kind: "Ideas",
        text: "A link that opens the exact new page, in its branch's running app",
        from: "told",
        at: 2 * DAY,
        quote: "We should have directly the page with the link.",
        uses: 5,
        used: [
            ["Chief", "Put the address of the admin page on its test", 58],
            ["Admin charts", "Wrote the pages it changed in .context/review.json", 61],
        ],
    },
    {
        id: "idea-memory",
        kind: "Ideas",
        text: "One memory about the owner that Chief and every agent can search",
        from: "told",
        at: 2 * DAY,
        uses: 1,
        used: [["Chief", "Merged the memory folders of the three accounts into this one", 2 * DAY]],
    },

    // Guessed: an agent picked these up on its own -------------------------------------------------------------------
    { id: "guess-models", kind: "Facts", text: "Picks Fable 5.2 for design work and Opus 5.5 for scoring logic", from: "thread", at: 26, guessed: true, workspace: "tie-break" },
    { id: "guess-phone", kind: "Facts", text: "Tries a new page on the phone first, over Tailscale", from: "thread", at: 3 * HOUR, guessed: true, workspace: "admin-charts" },
    { id: "guess-cards", text: "One pull request for each card, never two cards in one", from: "thread", at: 5 * HOUR, guessed: true, workspace: "part-5-cards" },
];

/** Every memory at "now". `real` turns a time of the fake world into the clock the block counts from. */
export function startMemories(real: (time: number) => number): Memory[] {
    return seeds.map((seed): Memory => {
        const source: MemorySource =
            typeof seed.from === "string"
                ? { kind: seed.from, at: real(ago(seed.at)), quote: seed.quote, question: seed.question }
                : { kind: "file", at: real(ago(seed.at)), quote: seed.quote, file: seed.from.file };
        const usedIn: MemoryUse[] | undefined = seed.used?.map(([task, how, at]) => ({ task, how, at: real(ago(at)) }));
        return { id: seed.id, text: seed.text, project: seed.kind, source, uses: seed.uses, usedAt: usedIn?.[0]?.at, usedIn, review: seed.guessed, workspace: seed.workspace };
    });
}

/** What the agents at work recall while the page is open: the memory, the agent (an id of ../data.ts), and what it does with it. */
export const recalls: { memory: string; agent: string; who: string; how: string }[] = [
    { memory: "quality", agent: "ide-rebuild.reviewer", who: "Reviewer of Conductor IDE rebuild", how: "Looks at all 7 screenshots of variant 10" },
    { memory: "strava-terms", agent: "strava", who: "Strava TOS workaround", how: "Checks the replay tests against section 2.14" },
    { memory: "neutral", agent: "ide-rebuild", who: "Conductor IDE rebuild", how: "Takes the greys of variant 11 from the theme" },
    { memory: "commit", agent: "part-5-cards", who: "Part 5 cards A37 to E64", how: "Commits the checker of section 16 file by file" },
    { memory: "brief", agent: "chief", who: "Chief", how: "Sums up what the agents report in two lines" },
    { memory: "controls", agent: "ide-rebuild", who: "Conductor IDE rebuild", how: "Hides the panel buttons of variant 11 until you point at them" },
    { memory: "types", agent: "part-5-cards.test-writer", who: "Test writer of Part 5 cards A37 to E64", how: "Types the tests of the checker" },
    { memory: "strings", agent: "chief", who: "Chief", how: "Writes a title in plain words, without a dash" },
];
