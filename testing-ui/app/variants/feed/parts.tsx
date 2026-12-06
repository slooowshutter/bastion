"use client";

// What every design of the Feed tab shares: the palette (Graphite's, through the theme's variables), the mark of each
// kind of event, the words of each event, and the small parts (a sha, a stage, the marks of a check run).
// A design draws these its own way; it never writes its own words for an event.

import { ArrowUpFromLine, Check as CheckIcon, CircleMinus, Flag, FolderPlus, GitCommitHorizontal, GitPullRequest, Hand, MessageSquarePlus, Sparkles, X, type LucideIcon } from "lucide-react";
import type { Check } from "../../shared/data";
import { g } from "../../data-area/kit";
import { checkLine, clock, money, plural, span, tally, tokens, type Actor, type Feed, type FeedEvent, type FilterId, type Stage } from "./data";

export { g };
export const mono = "font-[family-name:var(--code-font)]";
export const stroke = 1.6;
/** The blue of a link and of a stage that moves, the same as the search's matched letters. */
export const blue = "#9DBDFF";

/** Where a click in the feed goes: a chat comes forward, or a tool tab (Checks, Changes). */
export type OpenTarget = { chat: string } | { tool: "checks" | "changes" };

/** What every variant receives. The filter lives above the variants, so it survives a change of design. */
export type FeedProps = { feed: Feed; title: string; open: (target: OpenTarget) => void; filter: FilterId; setFilter: (filter: FilterId) => void };

// ---------- the mark of each event ----------

export const kindIcon: Record<FeedEvent["kind"], LucideIcon> = {
    created: FolderPlus,
    chat: MessageSquarePlus,
    turn: Sparkles,
    commit: GitCommitHorizontal,
    check: CheckIcon,
    stage: Flag,
    push: ArrowUpFromLine,
    pr: GitPullRequest,
    waiting: Hand,
};

/** The color an event speaks in: green for passed checks, red for failed, apricot for what waits on the owner, else none. */
export function toneOf(event: FeedEvent): string | null {
    if (event.kind === "waiting") return g.apricot;
    if (event.kind === "check") {
        const { failed, running } = tally(event.items);
        return failed ? g.red : running ? g.soft : g.green;
    }
    return null;
}

/** The mark of an event, in its tone. A check run shows its result: a tick, a cross, or the turning arc while it runs. */
export function EventMark({ event, size = 14 }: { event: FeedEvent; size?: number }) {
    if (event.kind === "check") {
        const { failed, running } = tally(event.items);
        if (running && !failed) return <Spinner size={size - 3} />;
        const Icon = failed ? X : CheckIcon;
        return <Icon size={size} strokeWidth={2} style={{ color: failed ? g.red : g.green }} aria-hidden />;
    }
    const Icon = kindIcon[event.kind];
    return <Icon size={size} strokeWidth={stroke} style={{ color: toneOf(event) ?? g.mute }} aria-hidden />;
}

/** Something that runs: a small arc that turns slowly, still when the owner asked for less motion. */
export function Spinner({ size = 10, label = "Running" }: { size?: number; label?: string }) {
    return (
        <span
            role="img"
            aria-label={label}
            title={label}
            className="inline-block shrink-0 animate-spin rounded-full border-[1.5px] [animation-duration:1.6s] motion-reduce:animate-none"
            style={{ width: size, height: size, borderColor: "rgba(169,168,164,0.28)", borderTopColor: g.soft }}
        />
    );
}

/** One mark for each check of a run, in order: what passed, failed, runs, or was skipped. */
export function CheckMarks({ items }: { items: Check[] }) {
    return (
        <span className="inline-flex items-center gap-[3px]" aria-label={checkLine(items)}>
            {items.map((item) => (
                <span key={item.name} title={`${item.name}: ${item.state}${item.duration ? `, ${item.duration}` : ""}`} className="flex size-[13px] items-center justify-center">
                    {item.state === "passed" ? <CheckIcon size={12} strokeWidth={2.2} style={{ color: g.green }} /> : null}
                    {item.state === "failed" ? <X size={12} strokeWidth={2.2} style={{ color: g.red }} /> : null}
                    {item.state === "running" ? <Spinner size={9} /> : null}
                    {item.state === "skipped" ? <CircleMinus size={11} strokeWidth={stroke} style={{ color: g.faint }} /> : null}
                </span>
            ))}
        </span>
    );
}

// ---------- the words ----------

export const actorLine = (actor: Actor) => `${actor.name} ${actor.via}`.trim();

/** One line that names an event, and one that says the rest. Every design shows these words, in its own way. */
export function words(event: FeedEvent): { title: string; detail: string } {
    switch (event.kind) {
        case "created":
            return { title: `${event.by.name} made this workspace ${event.by.via}`, detail: `${event.project} · ${event.branch} from ${event.base} · ${event.host}` };
        case "chat":
            return { title: `${event.by.name} started “${event.title}” ${event.by.via}`, detail: `${event.agent} · ${event.model} · ${event.effort} · ${event.account}` };
        case "turn":
            return {
                title: event.did,
                detail: [
                    `${event.chat}, turn ${event.n}`,
                    event.files ? `${plural(event.files.count, "file")} +${event.files.added} −${event.files.removed}` : null,
                    event.tests,
                    span(event.seconds),
                    money(event.cost),
                ]
                    .filter(Boolean)
                    .join(" · "),
            };
        case "commit":
            return {
                title: event.message,
                detail: `${event.sha} · ${plural(event.files, "file")} +${event.added} −${event.removed} · ${event.checkpoint ? `checkpoint of ${event.by.via}` : actorLine(event.by)}`,
            };
        case "check":
            return {
                title: `${event.title}: ${checkLine(event.items).toLowerCase()}`,
                detail: [event.command, event.seconds ? span(event.seconds) : null, `on ${event.on}`].filter(Boolean).join(" · "),
            };
        case "stage":
            return { title: `${event.from} → ${event.to}`, detail: event.why };
        case "push":
            return { title: `${event.by.name} pushed ${plural(event.commits, "commit")}`, detail: `${event.branch} · ${event.by.via}` };
        case "pr":
            return { title: `${event.by.name} opened ${event.draft ? "draft " : ""}PR #${event.number}`, detail: event.title };
        case "waiting":
            return { title: `Waits on you: ${event.what[0].toLowerCase()}${event.what.slice(1)}`, detail: [event.command, event.chat].filter(Boolean).join(" · ") };
    }
}

/** When it happened, and for a wait, since when. */
export const timeOf = (event: FeedEvent) => clock(event.t);

/** The numbers a design puts in its header, in one order and with one wording. */
export function headerFigures(feed: Feed) {
    const { totals } = feed;
    return [
        { id: "agents", label: "Agents worked", value: span(totals.agentSeconds), note: `${plural(totals.turns, "turn")} in ${plural(totals.chats, "chat")}` },
        { id: "wait", label: "Waits on you", value: totals.waitSeconds ? span(totals.waitSeconds) : "—", note: totals.waitSeconds ? "since the last ask" : "nothing open" },
        { id: "code", label: "Commits", value: String(totals.commits), note: totals.commits ? `+${totals.added} −${totals.removed}` : "no change yet" },
        { id: "usage", label: "Usage", value: money(totals.cost), note: `${tokens(totals.tokens)} tokens` },
    ];
}

// ---------- small parts ----------

const stageTone: Record<Stage, string> = { Idea: g.mute, Building: g.soft, "Ready for PR": blue, "In review": blue, "Ready to merge": g.green, Merged: "#C9A6E8" };

/** The stage of docs/TODO.md 35.2, as a flat chip with a one-pixel border in its color. */
export function StageChip({ stage }: { stage: Stage }) {
    const tone = stageTone[stage];
    return (
        <span
            className="inline-flex h-[22px] shrink-0 items-center gap-1.5 rounded-md border px-2 text-[12px] font-medium"
            style={{ borderColor: `color-mix(in srgb, ${tone} 45%, transparent)`, color: tone }}
        >
            <span className="size-[6px] rounded-full" style={{ background: tone }} />
            {stage}
        </span>
    );
}

/** A commit's short sha, in the code font. */
export function Sha({ sha }: { sha: string }) {
    return (
        <span className={`${mono} text-[12px]`} style={{ color: g.soft }}>
            {sha}
        </span>
    );
}

/** Code in a line of text: a command, a file. */
export function Code({ children }: { children: string }) {
    return (
        <code className={`${mono} rounded-[5px] px-[5px] py-px text-[12px]`} style={{ background: g.tint, color: g.text }}>
            {children}
        </code>
    );
}

/** Text with `code` marks, as the "next" line has. */
export function Inline({ text }: { text: string }) {
    return <>{text.split(/(`[^`]+`)/).map((part, index) => (part.startsWith("`") ? <Code key={index}>{part.slice(1, -1)}</Code> : <span key={index}>{part}</span>))}</>;
}

/** The filter of the feed, as quiet tabs. A design may draw its own; this is the plain one. */
export function FilterTabs({ filter, setFilter, counts }: { filter: FilterId; setFilter: (filter: FilterId) => void; counts?: Partial<Record<FilterId, number>> }) {
    const items: { id: FilterId; label: string }[] = [
        { id: "all", label: "All" },
        { id: "agents", label: "Agents" },
        { id: "code", label: "Code" },
        { id: "checks", label: "Checks" },
    ];
    return (
        <div role="tablist" aria-label="Show" className="flex items-center gap-1">
            {items.map((item) => {
                const on = item.id === filter;
                return (
                    <button
                        key={item.id}
                        type="button"
                        role="tab"
                        aria-selected={on}
                        onClick={() => setFilter(item.id)}
                        className="flex h-7 items-center gap-1.5 rounded-md px-2.5 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)]"
                        style={{ background: on ? g.press : undefined, color: on ? g.text : g.mute }}
                    >
                        {item.label}
                        {counts?.[item.id] !== undefined ? (
                            <span className="tabular-nums" style={{ color: g.faint }}>
                                {counts[item.id]}
                            </span>
                        ) : null}
                    </button>
                );
            })}
        </div>
    );
}

/** What a click on an event opens: its chat, the Checks tab, or the Changes tab. Null when it opens nothing. */
export function targetOf(event: FeedEvent): OpenTarget | null {
    if (event.kind === "turn" || event.kind === "chat" || event.kind === "waiting") return { chat: event.chatId };
    if (event.kind === "check" && event.where === "github") return { tool: "checks" };
    if (event.kind === "commit" || event.kind === "push") return { tool: "changes" };
    return null;
}
