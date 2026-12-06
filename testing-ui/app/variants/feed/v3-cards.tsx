"use client";

// Cards: each turn of an agent is a card with the owner's words, what the agent did and what it cost. The commit a turn
// made, and the checks run on that commit, sit inside its card, so one card is one piece of work from ask to proof.
// Everything else (a chat started, a stage, a push, the checks on GitHub) is a thin line between the cards.

import { ArrowUpRight } from "lucide-react";
import { checkLine, clock, money, passes, plural, span, tokens, NOW, type FeedEvent, type FilterId } from "./data";
import { CheckMarks, Code, EventMark, FilterTabs, Inline, Sha, StageChip, g, headerFigures, mono, stroke, targetOf, toneOf, words, type FeedProps } from "./parts";

type Turn = Extract<FeedEvent, { kind: "turn" }>;
type Commit = Extract<FeedEvent, { kind: "commit" }>;
type Run = Extract<FeedEvent, { kind: "check" }>;

/** What the list shows: a card for a turn (with the commit and checks that came of it), a lone commit or run, or a line. */
type Item = { kind: "card"; turn: Turn; commit: Commit | null; run: Run | null } | { kind: "work"; event: Commit | Run } | { kind: "line"; event: FeedEvent };

const frame = "var(--theme-frame, #1A1A19)";
const cardStyle = { "--card": g.sheet, "--card-hover": g.raised, borderColor: g.line } as React.CSSProperties;

/** Puts a checkpoint commit into the card of the turn it saved, and the run on the Mac of that commit under it. */
function itemsOf(events: FeedEvent[]): Item[] {
    const items: Item[] = [];
    let card: Extract<Item, { kind: "card" }> | null = null;
    for (const event of events) {
        if (event.kind === "turn") {
            card = { kind: "card", turn: event, commit: null, run: null };
            items.push(card);
        } else if (event.kind === "commit" && event.checkpoint && card && !card.commit && card.turn.chat === event.by.via) {
            card.commit = event;
        } else if (event.kind === "check" && event.where === "mac" && card?.commit?.sha === event.on && !card.run) {
            card.run = event;
        } else if (event.kind === "commit" || (event.kind === "check" && event.where === "mac")) {
            items.push({ kind: "work", event });
        } else {
            items.push({ kind: "line", event });
        }
    }
    return items;
}

export default function Cards({ feed, open, filter, setFilter }: FeedProps) {
    const { totals } = feed;
    const waiting = feed.events.find((event) => event.kind === "waiting");
    const listed = feed.events.filter((event) => event.kind !== "waiting");
    const counts = Object.fromEntries((["all", "agents", "code", "checks"] as FilterId[]).map((id) => [id, listed.filter((event) => passes(event, id)).length]));
    const days = feed.days.map((day) => ({ ...day, items: itemsOf(day.events.filter((event) => event.kind !== "waiting" && passes(event, filter))) })).filter((day) => day.items.length);
    const figures = headerFigures(feed);
    return (
        <div className="@container h-full overflow-y-auto">
            <div className="mx-auto max-w-[760px] px-5 pb-10 pt-4">
                <header data-demo="feed-header" className="grid grid-cols-2 gap-2 @[520px]:grid-cols-3">
                    <Tile label="Stage">
                        <span className="mt-1 block">
                            <StageChip stage={totals.stage} />
                        </span>
                        <span className="mt-1.5 block text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                            Next: <Inline text={totals.next} />
                        </span>
                    </Tile>
                    <Tile label="Started">
                        <span className="mt-1 block text-[13px] leading-[1.45]" style={{ color: g.text }}>
                            {totals.startedBy.name} <span style={{ color: g.soft }}>{totals.startedBy.via}</span>
                        </span>
                        <span className="mt-1 block text-[12px] tabular-nums" style={{ color: g.faint }}>
                            {totals.startedAt} · {totals.age} ago
                        </span>
                    </Tile>
                    {figures.map((figure) => (
                        <Tile key={figure.id} label={figure.label}>
                            <span className="mt-0.5 block text-[18px] font-medium tabular-nums leading-tight" style={{ color: figure.id === "wait" && totals.waitSeconds ? g.apricot : g.text }}>
                                {figure.value}
                            </span>
                            <span className="mt-0.5 block text-[12px] tabular-nums" style={{ color: g.faint }}>
                                {figure.note}
                            </span>
                        </Tile>
                    ))}
                </header>

                {waiting && waiting.kind === "waiting" ? (
                    <section data-demo="feed-now" className="mt-4 rounded-[12px] border px-4 py-3.5" style={{ borderColor: "rgba(242,166,90,0.5)", background: frame }}>
                        <div className="flex items-baseline gap-3">
                            <span className="flex items-center gap-2 text-[13px] font-medium" style={{ color: g.apricot }}>
                                <EventMark event={waiting} size={14} />
                                Waits on you
                            </span>
                            <span className="ml-auto text-[12px] tabular-nums" style={{ color: g.faint }}>
                                since {clock(waiting.t)} · {span((NOW - waiting.t) * 60)}
                            </span>
                        </div>
                        <p className="mt-2 text-[13.5px] leading-[1.6]" style={{ color: g.text }}>
                            {waiting.what} {waiting.command ? <Code>{waiting.command}</Code> : null}
                        </p>
                        <div className="mt-2.5 flex items-center gap-3">
                            <span className="min-w-0 truncate text-[12px]" style={{ color: g.mute }}>
                                {waiting.chat} · {waiting.host}
                            </span>
                            <button
                                type="button"
                                onClick={() => open({ chat: waiting.chatId })}
                                className="ml-auto flex h-7 shrink-0 items-center gap-1.5 rounded-md border px-3 text-[12.5px] font-medium transition-colors duration-150 hover:bg-[rgba(242,166,90,0.1)]"
                                style={{ borderColor: "rgba(242,166,90,0.5)", color: g.apricot }}
                            >
                                Answer
                                <ArrowUpRight size={13} strokeWidth={stroke} />
                            </button>
                        </div>
                    </section>
                ) : null}

                <div className="mt-4">
                    <FilterTabs filter={filter} setFilter={setFilter} counts={counts} />
                </div>

                {days.length ? null : (
                    <p className="mt-6 text-[13px]" style={{ color: g.mute }}>
                        Nothing of this kind happened yet.
                    </p>
                )}

                {days.map((day) => (
                    <section key={day.label} data-demo={`feed-day-${day.label.toLowerCase()}`} className="mt-5">
                        <div className="flex items-baseline justify-between gap-3 pb-1">
                            <h3 className="text-[13px] font-semibold" style={{ color: g.text }}>
                                {day.label}
                            </h3>
                            <span className="truncate text-[12px] tabular-nums" style={{ color: g.faint }}>
                                {[
                                    day.sums.turns ? plural(day.sums.turns, "turn") : null,
                                    day.sums.commits ? plural(day.sums.commits, "commit") : null,
                                    day.sums.agentSeconds ? span(day.sums.agentSeconds) : null,
                                    day.sums.cost ? money(day.sums.cost) : null,
                                ]
                                    .filter(Boolean)
                                    .join(" · ") || "Nothing ran"}
                            </span>
                        </div>
                        <ol className="flex flex-col">
                            {day.items.map((item) => (
                                <li key={item.kind === "card" ? item.turn.id : item.event.id}>
                                    {item.kind === "card" ? <Card item={item} open={open} /> : item.kind === "work" ? <Work event={item.event} open={open} /> : <Line event={item.event} open={open} />}
                                </li>
                            ))}
                        </ol>
                    </section>
                ))}
            </div>
        </div>
    );
}

/** One small flat tile of the header. */
function Tile({ label, children }: { label: string; children: React.ReactNode }) {
    return (
        <div className="min-w-0 rounded-[10px] border px-3 py-2.5" style={{ borderColor: g.line, background: g.sheet }}>
            <span className="block text-[11.5px]" style={{ color: g.mute }}>
                {label}
            </span>
            {children}
        </div>
    );
}

/** A turn: the owner's words, what the agent did, its figures, then the commit and the checks that came of it. */
function Card({ item, open }: { item: Extract<Item, { kind: "card" }>; open: FeedProps["open"] }) {
    const { turn, commit, run } = item;
    return (
        <button
            type="button"
            onClick={() => open({ chat: turn.chatId })}
            className="my-1.5 block w-full overflow-hidden rounded-[12px] border bg-[var(--card)] text-left transition-colors duration-150 hover:bg-[var(--card-hover)]"
            style={cardStyle}
        >
            <span className="flex items-baseline gap-3 px-4 pt-3">
                <span className="min-w-0 truncate text-[12px]" style={{ color: g.soft }}>
                    {turn.chat} <span style={{ color: g.faint }}>·</span> {turn.model} <span style={{ color: g.faint }}>· turn {turn.n}</span>
                </span>
                <time className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: g.faint }}>
                    {clock(turn.t)}
                </time>
            </span>
            {turn.prompt ? (
                <span className="mx-4 mt-2.5 block border-l-2 pl-3" style={{ borderColor: g.line }}>
                    <span className="block text-[11.5px] font-medium" style={{ color: g.mute }}>
                        You
                    </span>
                    <span className="mt-0.5 block text-[13px] leading-[1.5]" style={{ color: g.soft }}>
                        {turn.prompt}
                    </span>
                </span>
            ) : null}
            <span className="mt-2.5 block px-4 text-[14px] leading-[1.5]" style={{ color: g.text }}>
                {words(turn).title}
            </span>
            {turn.outcome === "asked" && turn.aside ? (
                <span className="mt-1.5 flex flex-wrap items-center gap-1.5 px-4 text-[12.5px]" style={{ color: g.apricot }}>
                    Wants to run <Code>{turn.aside}</Code>
                </span>
            ) : null}
            {turn.outcome === "made" && turn.aside ? (
                <span className="mt-1.5 block px-4 text-[12.5px]" style={{ color: g.soft }}>
                    Made the page <span style={{ color: g.text }}>{turn.aside}</span>
                </span>
            ) : null}
            <span className="mt-3 flex flex-wrap items-center gap-x-3.5 gap-y-1 border-t px-4 py-2 text-[12px] tabular-nums" style={{ borderColor: g.line, color: g.mute }}>
                {turn.files ? (
                    <span>
                        {plural(turn.files.count, "file")} <span style={{ color: g.green }}>+{turn.files.added}</span> <span style={{ color: g.red }}>−{turn.files.removed}</span>
                    </span>
                ) : (
                    <span style={{ color: g.faint }}>No file changed</span>
                )}
                {turn.tests ? <span style={{ color: g.green }}>{turn.tests}</span> : null}
                {turn.tools ? <span>{plural(turn.tools, "tool call")}</span> : null}
                <span>{span(turn.seconds)}</span>
                <span>{tokens(turn.tokens)} tokens</span>
                <span className="ml-auto font-medium" style={{ color: g.text }}>
                    {money(turn.cost)}
                </span>
            </span>
            {commit ? <CommitRow commit={commit} /> : null}
            {run ? <RunRow run={run} /> : null}
        </button>
    );
}

/** The checkpoint commit of a turn, as the last strip of its card. */
function CommitRow({ commit }: { commit: Commit }) {
    return (
        <span className="flex items-center gap-2.5 border-t px-4 py-2 text-[12.5px]" style={{ borderColor: g.line, background: frame }}>
            <EventMark event={commit} size={14} />
            <Sha sha={commit.sha} />
            <span className="min-w-0 flex-1 truncate" style={{ color: g.text }}>
                {commit.message}
            </span>
            <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                <span style={{ color: g.green }}>+{commit.added}</span> <span style={{ color: g.red }}>−{commit.removed}</span>
            </span>
            <time className="shrink-0 text-[12px] tabular-nums" style={{ color: g.faint }}>
                {clock(commit.t)}
            </time>
        </span>
    );
}

/** A run of the checks on the Mac: its result, a mark for each check, the command and how long it took. */
function RunRow({ run }: { run: Run }) {
    const tone = toneOf(run) ?? g.text;
    return (
        <span className="flex flex-wrap items-center gap-x-2.5 gap-y-1 border-t px-4 py-2 text-[12.5px]" style={{ borderColor: g.line, background: frame }}>
            <span className="flex w-[14px] justify-center">
                <EventMark event={run} size={14} />
            </span>
            <span style={{ color: g.text }}>
                {run.title} <span style={{ color: tone }}>{checkLine(run.items).toLowerCase()}</span>
            </span>
            <CheckMarks items={run.items} />
            <span className="ml-auto flex shrink-0 items-center gap-2.5 text-[12px] tabular-nums" style={{ color: g.mute }}>
                {run.command ? <span className={`${mono} text-[11.5px]`}>{run.command}</span> : null}
                {run.seconds ? <span>{span(run.seconds)}</span> : null}
                <time style={{ color: g.faint }}>{clock(run.t)}</time>
            </span>
        </span>
    );
}

/** A commit or a run on the Mac with no turn above it (a filter hid the turn, or the owner made it): a small card of its own. */
function Work({ event, open }: { event: Commit | Run; open: FeedProps["open"] }) {
    const target = targetOf(event);
    const body = event.kind === "commit" ? <CommitRow commit={event} /> : <RunRow run={event} />;
    const className = "my-1.5 block w-full overflow-hidden rounded-[12px] border text-left [&>span:first-child]:border-t-0";
    return target ? (
        <button type="button" onClick={() => open(target)} className={`${className} transition-opacity duration-150 hover:opacity-90`} style={{ borderColor: g.line }}>
            {body}
        </button>
    ) : (
        <span className={className} style={{ borderColor: g.line }}>
            {body}
        </span>
    );
}

/** Any other event: a thin line across, with a small pill of words in the middle and the detail under it. */
function Line({ event, open }: { event: FeedEvent; open: FeedProps["open"] }) {
    const target = targetOf(event);
    const { title, detail } = words(event);
    const tone = toneOf(event);
    const pill = (
        <span className="relative flex items-center justify-center">
            <span aria-hidden className="absolute inset-x-0 top-1/2 h-px" style={{ background: g.line }} />
            <span
                className="relative flex min-w-0 max-w-[92%] items-center gap-2 rounded-full border px-3 py-[5px] text-[12.5px] transition-colors duration-150 group-hover:bg-[var(--card-hover)]"
                style={{ ...cardStyle, background: frame, borderColor: tone ? `color-mix(in srgb, ${tone} 40%, transparent)` : g.line }}
            >
                <span className="flex shrink-0 items-center">
                    <EventMark event={event} size={13} />
                </span>
                {event.kind === "stage" ? (
                    <span className="flex items-center gap-1.5">
                        <StageChip stage={event.from} />
                        <span style={{ color: g.faint }}>→</span>
                        <StageChip stage={event.to} />
                    </span>
                ) : (
                    <span className="min-w-0 truncate" style={{ color: g.text }}>
                        {title}
                    </span>
                )}
                {event.kind === "check" ? <CheckMarks items={event.items} /> : null}
                <time className="shrink-0 tabular-nums" style={{ color: g.faint }}>
                    {clock(event.t)}
                </time>
            </span>
        </span>
    );
    const under = (
        <span className="mt-1 block text-center text-[12px] leading-[1.5]" style={{ color: g.faint }}>
            {detail}
            {event.kind === "created" && event.note ? (
                <span className="mt-1 block" style={{ color: g.soft }}>
                    “{event.note}”
                </span>
            ) : null}
        </span>
    );
    const className = "group my-2.5 block w-full py-0.5 text-left";
    return target ? (
        <button type="button" onClick={() => open(target)} className={className}>
            {pill}
            {under}
        </button>
    ) : (
        <span className={className}>
            {pill}
            {under}
        </span>
    );
}
