// The feed of a workspace (notes/2026-12-05-owner-notes-workspace-feed.md): who started it, each chat and what its
// agent did, each commit, each run of the checks, the stage, the usage and the time, in the order it happened.
// One source of truth for every design of the Feed tab: the variants only change how this looks.
//
// The engine already keeps most of it (chat, chat_turn, checkpoint, usage_turn, the PR query). Two facts are new:
// who started the workspace, and each run of the project's check command on the Mac.

import { models, type AgentState, type Chat, type Check, type ChatBlock, type Workspace } from "../../shared/data";

// ---------- what a feed holds ----------

/** The stages of docs/TODO.md 35.2, set by plain code from facts. */
export type Stage = "Idea" | "Building" | "Ready for PR" | "In review" | "Ready to merge" | "Merged";
export const stages: Stage[] = ["Idea", "Building", "Ready for PR", "In review", "Ready to merge", "Merged"];

/** Who did something: the owner (and from where), Chief, or the agent of a chat. */
export type Actor = { who: "you" | "chief" | "agent"; name: string; via: string };

/** Minutes from midnight of the day before yesterday: day 0, 1, 2. `day` and `at` are read from it. */
type At = { id: string; t: number };

export type TurnOutcome = "done" | "asked" | "made";

export type FeedEvent = At &
    (
        | { kind: "created"; by: Actor; project: string; branch: string; base: string; host: string; note?: string }
        | { kind: "chat"; chatId: string; title: string; agent: string; model: string; effort: string; account: string; by: Actor }
        | {
              kind: "turn";
              chatId: string;
              chat: string;
              model: string;
              n: number;
              prompt: string;
              did: string;
              tools: number;
              files: { count: number; added: number; removed: number } | null;
              tests: string | null;
              seconds: number;
              tokens: number;
              cost: number;
              outcome: TurnOutcome;
              /** What the agent asked, or what it made (an artifact). */
              aside?: string;
          }
        | { kind: "commit"; sha: string; message: string; files: number; added: number; removed: number; by: Actor; checkpoint: boolean }
        | { kind: "check"; where: "mac" | "github"; title: string; command?: string; items: Check[]; seconds?: number; on: string }
        | { kind: "stage"; from: Stage; to: Stage; why: string }
        | { kind: "push"; branch: string; commits: number; by: Actor }
        | { kind: "pr"; number: number; title: string; draft: boolean; by: Actor }
        | { kind: "waiting"; chatId: string; chat: string; what: string; command?: string; host: string }
    );

export type FeedKind = FeedEvent["kind"];

/** What a filter of the feed groups. Every variant offers the same four. */
export const filters = [
    { id: "all", label: "All", kinds: null },
    { id: "agents", label: "Agents", kinds: ["chat", "turn", "waiting"] },
    { id: "code", label: "Code", kinds: ["commit", "push", "pr"] },
    { id: "checks", label: "Checks", kinds: ["check", "stage"] },
] as const satisfies readonly { id: string; label: string; kinds: readonly FeedKind[] | null }[];
export type FilterId = (typeof filters)[number]["id"];

export function passes(event: FeedEvent, filter: FilterId) {
    const kinds = filters.find((item) => item.id === filter)?.kinds;
    return !kinds || (kinds as readonly FeedKind[]).includes(event.kind);
}

// ---------- time ----------

const DAY = 1440;
/** The day that is today in the made-up data: day 2. */
const TODAY = 2;

export function dayOf(t: number) {
    const day = Math.floor(t / DAY);
    return day === TODAY ? "Today" : day === TODAY - 1 ? "Yesterday" : `${TODAY - day} days ago`;
}

/** "2:14 PM". */
export function clock(t: number) {
    const minutes = ((t % DAY) + DAY) % DAY;
    const hour = Math.floor(minutes / 60);
    return `${hour % 12 || 12}:${String(minutes % 60).padStart(2, "0")} ${hour < 12 ? "AM" : "PM"}`;
}

/** "48s", "3m 12s", "1h 18m", "16h". */
export function span(seconds: number) {
    if (seconds < 60) return `${Math.round(seconds)}s`;
    const minutes = Math.floor(seconds / 60);
    if (minutes < 60) return seconds % 60 && minutes < 10 ? `${minutes}m ${Math.round(seconds % 60)}s` : `${minutes}m`;
    const hours = Math.floor(minutes / 60);
    return minutes % 60 && hours < 10 ? `${hours}h ${minutes % 60}m` : `${hours}h`;
}

export const money = (value: number) => (value < 0.01 ? "<$0.01" : `$${value.toFixed(2)}`);
export const tokens = (value: number) => (value >= 1e6 ? `${(value / 1e6).toFixed(1)}M` : value >= 1000 ? `${Math.round(value / 1000)}k` : String(value));
export const plural = (count: number, word: string) => `${count} ${word}${count === 1 ? "" : "s"}`;

// ---------- the Standings tie-break workspace, written by hand ----------

const t = (day: number, hour: number, minute: number) => day * DAY + hour * 60 + minute;
/** The moment the made-up data stands at: 2:47 PM today. */
export const NOW = t(TODAY, 14, 47);

const you = (via: string): Actor => ({ who: "you", name: "You", via });
const chief: Actor = { who: "chief", name: "Chief", via: "from your voice note on iPhone" };

/** The CI of the tie-break branch is the Checks tab's own list, so the feed and the tab never disagree. */
function tieBreak(ci: Check[]): FeedEvent[] {
    return [
        {
            id: "tb-created",
            t: t(1, 22, 47),
            kind: "created",
            by: chief,
            project: "FitFight",
            branch: "bern/standings-tie-break",
            base: "develop",
            host: "Home Mac",
            note: "the standings say 1, 2 when two people tie, it should be 1, 1, 3",
        },
        {
            id: "tb-chat-1",
            t: t(2, 14, 14),
            kind: "chat",
            chatId: "tie-rule",
            title: "Tie-break rule",
            agent: "Claude Code",
            model: "Opus 5.5",
            effort: "High",
            account: "Claude account b",
            by: you("on MacBook"),
        },
        {
            id: "tb-turn-1",
            t: t(2, 14, 14),
            kind: "turn",
            chatId: "tie-rule",
            chat: "Tie-break rule",
            model: "Opus 5.5",
            n: 1,
            prompt: "Two people with 9,000 steps both show #1 but the next person shows #2. It should be 1, 1, 3.",
            did: "Fixed the rank: ties now read 1, 1, 3, and tied people sort by user id",
            tools: 6,
            files: { count: 3, added: 32, removed: 4 },
            tests: "14 passed",
            seconds: 48,
            tokens: 214_000,
            cost: 0.41,
            outcome: "done",
        },
        { id: "tb-stage-1", t: t(2, 14, 15), kind: "stage", from: "Idea", to: "Building", why: "The first change on the branch" },
        {
            id: "tb-commit-1",
            t: t(2, 14, 15),
            kind: "commit",
            sha: "a1c3e9f",
            message: "Rank ties 1, 1, 3 and sort them by user id",
            files: 3,
            added: 32,
            removed: 4,
            by: { who: "agent", name: "Opus 5.5", via: "Tie-break rule" },
            checkpoint: true,
        },
        {
            id: "tb-check-mac",
            t: t(2, 14, 17),
            kind: "check",
            where: "mac",
            title: "Checks on Home Mac",
            command: "npm run check",
            items: [
                { name: "Typecheck", state: "passed", duration: "38s" },
                { name: "Lint", state: "passed", duration: "21s" },
                { name: "46 tests", state: "passed", duration: "53s" },
            ],
            seconds: 112,
            on: "a1c3e9f",
        },
        {
            id: "tb-turn-2",
            t: t(2, 14, 21),
            kind: "turn",
            chatId: "tie-rule",
            chat: "Tie-break rule",
            model: "Opus 5.5",
            n: 2,
            prompt: "Nice. Start the dev server so I can check the fight page on my laptop.",
            did: "Asked to start the web app on Home Mac",
            tools: 0,
            files: null,
            tests: null,
            seconds: 6,
            tokens: 31_000,
            cost: 0.06,
            outcome: "asked",
            aside: "npm run dev -- --port 3000",
        },
        {
            id: "tb-chat-2",
            t: t(2, 14, 30),
            kind: "chat",
            chatId: "review",
            title: "Review before merge",
            agent: "Claude Code",
            model: "Fable 5.2",
            effort: "Max",
            account: "Claude account a",
            by: you("on MacBook"),
        },
        {
            id: "tb-turn-3",
            t: t(2, 14, 30),
            kind: "turn",
            chatId: "review",
            chat: "Review before merge",
            model: "Fable 5.2",
            n: 1,
            prompt: "Review the diff before I open the PR. Only real bugs.",
            did: "Found 1 issue and 1 note. Nothing to change",
            tools: 3,
            files: null,
            tests: null,
            seconds: 71,
            tokens: 268_000,
            cost: 0.58,
            outcome: "done",
        },
        {
            id: "tb-turn-4",
            t: t(2, 14, 38),
            kind: "turn",
            chatId: "tie-rule",
            chat: "Tie-break rule",
            model: "Opus 5.5",
            n: 3,
            prompt: "Also make me a small page that races three fast models on one prompt, through OpenRouter.",
            did: "Made the page Model race. It calls OpenRouter through Bastion, so the key stays out of it",
            tools: 4,
            files: null,
            tests: null,
            seconds: 48,
            tokens: 139_000,
            cost: 0.27,
            outcome: "made",
            aside: "Model race",
        },
        {
            id: "tb-chat-3",
            t: t(2, 14, 40),
            kind: "chat",
            chatId: "copy",
            title: "Tie badge copy",
            agent: "Claude Code",
            model: "Sonnet 5.5",
            effort: "Medium",
            account: "Claude account b",
            by: you("on iPhone, by voice"),
        },
        {
            id: "tb-turn-5",
            t: t(2, 14, 40),
            kind: "turn",
            chatId: "copy",
            chat: "Tie badge copy",
            model: "Sonnet 5.5",
            n: 1,
            prompt: "What should the badge say when two people tie?",
            did: "Gave three badges: Tied, =1, and Tied with Ana",
            tools: 0,
            files: null,
            tests: null,
            seconds: 9,
            tokens: 12_000,
            cost: 0.02,
            outcome: "done",
        },
        { id: "tb-push", t: t(2, 14, 42), kind: "push", branch: "bern/standings-tie-break", commits: 1, by: you("with Push, on MacBook") },
        { id: "tb-check-ci", t: t(2, 14, 42), kind: "check", where: "github", title: "Checks on GitHub", items: ci, on: "a1c3e9f" },
        {
            id: "tb-waiting",
            t: t(2, 14, 21),
            kind: "waiting",
            chatId: "tie-rule",
            chat: "Tie-break rule",
            what: "Allow a command on Home Mac",
            command: "npm run dev -- --port 3000",
            host: "Home Mac",
        },
    ];
}

// ---------- every other workspace, read from its chats ----------

const weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
/** The made-up today is a Saturday (5 Dec 2026). */
const TODAY_WEEKDAY = 6;

/** "2:14 PM" is today; "Sun 6:32 PM" is the last Sunday. Older than two days lands on day 0, which is enough for a list. */
function parseTime(label: string): number {
    const match = /^(?:(\w{3}) )?(\d{1,2}):(\d{2}) (AM|PM)$/.exec(label);
    if (!match) return NOW;
    const [, weekday, hour, minute, half] = match;
    const back = weekday ? (TODAY_WEEKDAY - weekdays.indexOf(weekday) + 7) % 7 || 7 : 0;
    return Math.max(0, TODAY - back) * DAY + ((Number(hour) % 12) + (half === "PM" ? 12 : 0)) * 60 + Number(minute);
}

// ponytail: a made-up price for each second of work, by model, for the workspaces with no usage written by hand.
const perSecond: Record<string, number> = { "Opus 5.5": 0.0086, "Fable 5.2": 0.0082, "Sonnet 5.5": 0.0022 };
const agentOf = (model: string) => models.find((item) => item.name === model)?.agent ?? "Claude Code";
const textOf = (blocks: ChatBlock[]) => blocks.flatMap((block) => (block.type === "text" ? [block.text] : []));
/** The first sentence of a text that says something, plain: no Markdown, no file links. "Done." alone says nothing. */
function firstLine(text: string, max = 110) {
    const sentences = text
        .replace(/\[\[([^\]:]+)(?::\d+)?\]\]/g, (_, path: string) => path.split("/").pop() ?? path)
        .replace(/[*`#>]/g, "")
        .replace(/^- /gm, "")
        .split("\n")
        .flatMap((line) => line.trim().split(/(?<=[.!?])\s/))
        .filter(Boolean);
    const sentence = sentences.find((item) => item.length >= 20) ?? sentences[0] ?? "";
    return sentence.length > max ? `${sentence.slice(0, max - 1).trimEnd()}…` : sentence;
}
/** A short id that stays the same for the same text, as a made-up commit sha. */
function sha(seed: string) {
    let hash = 2166136261;
    for (const char of seed) hash = Math.imul(hash ^ char.charCodeAt(0), 16777619);
    return (hash >>> 0).toString(16).padStart(8, "0").slice(0, 7);
}

function fromChats(workspace: Workspace, chats: Chat[], ci: Check[], repo: string): FeedEvent[] {
    const events: FeedEvent[] = [];
    const starts = chats.map((chat) => parseTime(chat.messages[0]?.time ?? "")).filter((value) => value < NOW);
    const first = starts.length ? Math.min(...starts) : NOW;
    events.push({
        id: `${workspace.id}-created`,
        t: Math.max(0, first - 3),
        kind: "created",
        by: you("on MacBook"),
        project: repo,
        branch: workspace.branch,
        base: "develop",
        host: workspace.host === "work" ? "Work Mac" : workspace.host === "this" ? "This Mac" : "Home Mac",
    });
    let changed = false;
    for (const chat of chats) {
        const opened = parseTime(chat.messages[0]?.time ?? "");
        events.push({
            id: `${chat.id}-chat`,
            t: opened,
            kind: "chat",
            chatId: chat.id,
            title: chat.title,
            agent: agentOf(chat.model),
            model: chat.model,
            effort: "High",
            account: "Claude account b",
            by: you("on MacBook"),
        });
        let n = 0;
        chat.messages.forEach((message, index) => {
            if (message.role !== "agent") return;
            n += 1;
            const asked = chat.messages[index - 1];
            const calls = message.blocks.flatMap((block) => (block.type === "tools" ? block.calls : []));
            const edits = calls.flatMap((call) => (call.kind === "edit" ? [call] : []));
            const tests = calls.flatMap((call) => (call.kind === "bash" && /test|check/.test(call.command) ? [call.result] : []));
            const approval = message.blocks.find((block) => block.type === "approval");
            const seconds = message.seconds ?? 12;
            const at = parseTime(message.time);
            const files = edits.length
                ? { count: new Set(edits.map((edit) => edit.path)).size, added: edits.reduce((sum, edit) => sum + edit.added, 0), removed: edits.reduce((sum, edit) => sum + edit.removed, 0) }
                : null;
            events.push({
                id: message.id,
                t: at,
                kind: "turn",
                chatId: chat.id,
                chat: chat.title,
                model: chat.model,
                n,
                prompt: asked?.role === "user" ? firstLine(textOf(asked.blocks).join("\n"), 160) : "",
                did: firstLine(textOf(message.blocks).join("\n")) || (approval?.type === "approval" ? approval.title : "Worked"),
                tools: calls.length,
                files,
                tests: tests[0] ?? null,
                seconds,
                tokens: Math.round(seconds * 4100),
                cost: seconds * (perSecond[chat.model] ?? 0.004),
                outcome: approval ? "asked" : message.artifacts?.length ? "made" : "done",
                aside: approval?.type === "approval" ? approval.command : undefined,
            });
            if (files) {
                if (!changed) events.push({ id: `${message.id}-stage`, t: at, kind: "stage", from: "Idea", to: "Building", why: "The first change on the branch" });
                changed = true;
                events.push({
                    id: `${message.id}-commit`,
                    t: at + 1,
                    kind: "commit",
                    sha: sha(message.id),
                    // A checkpoint is named after what the owner asked, as a person would name the commit.
                    message: (firstLine(textOf(asked?.role === "user" ? asked.blocks : message.blocks).join("\n"), 72).split(/[:.]/)[0] || "Checkpoint").trim(),
                    files: files.count,
                    added: files.added,
                    removed: files.removed,
                    by: { who: "agent", name: chat.model, via: chat.title },
                    checkpoint: true,
                });
            }
            if (approval?.type === "approval" && chat.state === "needs-you")
                events.push({ id: `${message.id}-waiting`, t: at, kind: "waiting", chatId: chat.id, chat: chat.title, what: approval.title, command: approval.command, host: "Home Mac" });
        });
    }
    const last = Math.max(...events.map((event) => event.t));
    // The PR opens with the turn that speaks of it; with none, after the last event.
    const opener = events.find((event) => event.kind === "turn" && /\bPR\b|pull request/i.test(`${event.prompt} ${event.did}`));
    const at = opener ? opener.t : last + 2;
    const head = [...events].reverse().find((event) => event.kind === "commit");
    if (workspace.pr) {
        const by: Actor = opener?.kind === "turn" ? { who: "agent", name: opener.model, via: opener.chat } : you("with Push, on MacBook");
        events.push({ id: `${workspace.id}-push`, t: at, kind: "push", branch: workspace.branch, commits: events.filter((event) => event.kind === "commit").length, by });
        events.push({ id: `${workspace.id}-pr`, t: at, kind: "pr", number: workspace.pr, title: workspace.title, draft: false, by });
        events.push({
            id: `${workspace.id}-stage-pr`,
            t: at + 1,
            kind: "stage",
            from: "Building",
            to: workspace.status === "done" ? "Merged" : "In review",
            why: workspace.status === "done" ? "The PR was merged" : "The PR is open",
        });
    }
    if (ci.length)
        events.push({
            id: `${workspace.id}-ci`,
            t: at + 1,
            kind: "check",
            where: "github",
            title: "Checks on GitHub",
            items: ci,
            on: head?.kind === "commit" ? head.sha : sha(`${workspace.id}-head`),
        });
    return events;
}

// ---------- the feed, and what it adds up to ----------

export type Feed = {
    events: FeedEvent[];
    /** The days, oldest first, each with its events and its sums. */
    days: { label: string; events: FeedEvent[]; sums: Sums }[];
    totals: Sums & {
        startedBy: Actor;
        startedAt: string;
        age: string;
        stage: Stage;
        next: string;
        waitingOn: "you" | "agent" | "github" | "nobody";
        lastMac: Extract<FeedEvent, { kind: "check" }> | null;
        lastGithub: Extract<FeedEvent, { kind: "check" }> | null;
        models: string[];
        accounts: string[];
    };
    /** The chats, in the order they started, for designs that group by chat. */
    chats: { chatId: string; title: string; model: string; agent: string; by: Actor; t: number; state: AgentState }[];
};

export type Sums = { chats: number; turns: number; agentSeconds: number; waitSeconds: number; commits: number; added: number; removed: number; tokens: number; cost: number };

function sum(events: FeedEvent[]): Sums {
    const sums: Sums = { chats: 0, turns: 0, agentSeconds: 0, waitSeconds: 0, commits: 0, added: 0, removed: 0, tokens: 0, cost: 0 };
    for (const event of events) {
        if (event.kind === "chat") sums.chats += 1;
        if (event.kind === "turn") {
            sums.turns += 1;
            sums.agentSeconds += event.seconds;
            sums.tokens += event.tokens;
            sums.cost += event.cost;
        }
        if (event.kind === "commit") {
            sums.commits += 1;
            sums.added += event.added;
            sums.removed += event.removed;
        }
        if (event.kind === "waiting") sums.waitSeconds += (NOW - event.t) * 60;
    }
    return sums;
}

/** The counts of a check run: passed, failed, running, skipped. */
export function tally(items: Check[]) {
    const count = (state: Check["state"]) => items.filter((item) => item.state === state).length;
    return { passed: count("passed"), failed: count("failed"), running: count("running"), skipped: count("skipped"), ran: items.length - count("skipped") };
}

/** One short line for a check run: "3 of 4 passed, 1 running", "All 3 passed", "1 of 5 failed". */
export function checkLine(items: Check[]) {
    const { passed, failed, running, ran } = tally(items);
    if (failed) return `${failed} of ${ran} failed`;
    if (running) return `${passed} of ${ran} passed, ${running} running`;
    return ran === 1 ? "Passed" : `All ${ran} passed`;
}

export function buildFeed(workspace: Workspace, chats: Chat[], ci: Check[], repo: string): Feed {
    const events = (workspace.id === "tie-break" ? tieBreak(ci) : fromChats(workspace, chats, ci, repo)).sort((a, b) => a.t - b.t || order(a) - order(b));
    const created = events.find((event) => event.kind === "created");
    const stageEvents = events.filter((event) => event.kind === "stage");
    const stage = stageEvents.length ? stageEvents[stageEvents.length - 1].to : "Idea";
    const checks = events.filter((event) => event.kind === "check");
    const lastOf = (where: "mac" | "github") => [...checks].reverse().find((event) => event.where === where) ?? null;
    const waiting = events.find((event) => event.kind === "waiting");
    const github = lastOf("github");
    const running = github ? tally(github.items).running : 0;
    const working = chats.some((chat) => chat.state === "working");
    const waitingOn = waiting ? "you" : working ? "agent" : running ? "github" : "nobody";
    const next = waiting
        ? `you allow ${waiting.command ? `\`${waiting.command}\`` : "the agent"} on ${waiting.host}`
        : working
          ? "the agent is working"
          : running
            ? `GitHub runs ${plural(running, "check")}`
            : stage === "Building"
              ? "open the PR"
              : stage === "In review"
                ? "a review"
                : "nothing";
    const dayLabels = [...new Set(events.map((event) => dayOf(event.t)))];
    const days = dayLabels.map((label) => {
        const dayEvents = events.filter((event) => dayOf(event.t) === label);
        return { label, events: dayEvents, sums: sum(dayEvents) };
    });
    const chatEvents = events.filter((event) => event.kind === "chat");
    return {
        events,
        days,
        totals: {
            ...sum(events),
            startedBy: created?.kind === "created" ? created.by : you("on MacBook"),
            startedAt: created ? `${dayOf(created.t)}, ${clock(created.t)}` : "",
            age: span((NOW - (created?.t ?? NOW)) * 60),
            stage,
            next,
            waitingOn,
            lastMac: lastOf("mac"),
            lastGithub: github,
            models: [...new Set(chatEvents.map((event) => event.model))],
            accounts: [...new Set(chatEvents.map((event) => event.account))],
        },
        chats: chatEvents.map((event) => ({
            chatId: event.chatId,
            title: event.title,
            model: event.model,
            agent: event.agent,
            by: event.by,
            t: event.t,
            state: chats.find((chat) => chat.id === event.chatId)?.state ?? "idle",
        })),
    };
}

/** At the same minute: the chat before its turn, the turn before its commit, the commit before its checks. */
const kindOrder: FeedKind[] = ["created", "chat", "turn", "waiting", "stage", "commit", "push", "pr", "check"];
const order = (event: FeedEvent) => kindOrder.indexOf(event.kind);
