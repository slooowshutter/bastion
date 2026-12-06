"use client";

// Log: one dense row for each event, time first, as a CI log or `git log --oneline` reads. The columns line up so the
// eye runs down the times and the figures; a turn opens in place to show what the owner asked and what it cost.
// What waits on the owner is pinned under the header, so it never scrolls away.

import { ArrowUpRight, ChevronRight } from "lucide-react";
import { useState } from "react";
import { clock, filters, money, passes, plural, span, tokens, NOW, type FeedEvent, type FilterId, type Sums } from "./data";
import { CheckMarks, Code, EventMark, Inline, Sha, StageChip, g, headerFigures, mono, stroke, targetOf, words, type FeedProps } from "./parts";

/** The panel's own background (the dock sets `--surface`), so a sticky day heading hides the rows under it in any theme. */
const frame = "var(--surface, var(--theme-frame, #1A1A19))";
/** Time, mark, words, figure, and the open or expand mark: the same columns for every row and every day. */
const columns = "grid grid-cols-[62px_14px_minmax(0,1fr)_auto_14px] items-center gap-x-2.5";

export default function Log({ feed, open, filter, setFilter }: FeedProps) {
    const { totals } = feed;
    const [expanded, setExpanded] = useState<Set<string>>(() => new Set());
    const toggle = (id: string) =>
        setExpanded((before) => {
            const next = new Set(before);
            if (!next.delete(id)) next.add(id);
            return next;
        });
    const waiting = feed.events.find((event) => event.kind === "waiting");
    const listed = feed.events.filter((event) => event.kind !== "waiting");
    const counts = Object.fromEntries(filters.map((item) => [item.id, listed.filter((event) => passes(event, item.id)).length])) as Record<FilterId, number>;
    const days = feed.days.map((day) => ({ ...day, shown: day.events.filter((event) => event.kind !== "waiting" && passes(event, filter)) })).filter((day) => day.shown.length);

    return (
        <div className="@container h-full overflow-y-auto">
            <div className="mx-auto max-w-[920px] pb-8">
                <header data-demo="feed-header" className="px-4 pb-3 pt-3" style={{ borderBottom: `1px solid ${g.line}` }}>
                    <div className="flex flex-wrap items-center gap-x-4 gap-y-2">
                        <StageChip stage={totals.stage} />
                        {headerFigures(feed).map((figure) => (
                            <span key={figure.id} title={figure.note} className="flex items-baseline gap-1.5 whitespace-nowrap">
                                <span className="text-[11.5px]" style={{ color: g.mute }}>
                                    {figure.label}
                                </span>
                                <span className="text-[13px] font-medium tabular-nums" style={{ color: figure.id === "wait" && totals.waitSeconds ? g.apricot : g.text }}>
                                    {figure.value}
                                </span>
                                <span className="hidden text-[11.5px] tabular-nums @[760px]:inline" style={{ color: g.faint }}>
                                    {figure.note}
                                </span>
                            </span>
                        ))}
                    </div>
                    <p className="mt-2 truncate text-[12px]" style={{ color: g.mute }}>
                        Started by <span style={{ color: g.soft }}>{totals.startedBy.name}</span> {totals.startedBy.via} · {totals.startedAt} · {totals.age} ago
                    </p>
                    {waiting ? null : (
                        <p className="mt-1 truncate text-[12px]" style={{ color: g.mute }}>
                            Next: <Inline text={totals.next} />
                        </p>
                    )}
                    <div className="mt-3 flex items-center justify-between gap-3">
                        <Segments filter={filter} setFilter={setFilter} counts={counts} />
                        <span className={`${mono} hidden text-[11.5px] tabular-nums @[420px]:inline`} style={{ color: g.faint }}>
                            now {clock(NOW)}
                        </span>
                    </div>
                </header>

                {waiting && waiting.kind === "waiting" ? (
                    <button
                        type="button"
                        data-demo="feed-now"
                        onClick={() => open({ chat: waiting.chatId })}
                        className={`${columns} min-h-[34px] w-full border-l-2 py-1.5 pl-[14px] pr-4 text-left transition-colors duration-150 hover:bg-[var(--tint)]`}
                        style={{ borderColor: g.apricot, borderBottom: `1px solid ${g.line}`, background: "rgba(242,166,90,0.06)" }}
                    >
                        <time className={`${mono} text-[11.5px] tabular-nums`} style={{ color: g.apricot }}>
                            {clock(waiting.t)}
                        </time>
                        <EventMark event={waiting} size={13} />
                        <span className="min-w-0 truncate text-[13px]" style={{ color: g.text }}>
                            <span style={{ color: g.apricot }}>Waits on you</span> · {waiting.what} {waiting.command ? <Code>{waiting.command}</Code> : null}
                        </span>
                        <span className="text-[12px] tabular-nums" style={{ color: g.apricot }}>
                            {span((NOW - waiting.t) * 60)}
                        </span>
                        <ArrowUpRight size={13} strokeWidth={stroke} style={{ color: g.soft }} aria-hidden />
                    </button>
                ) : null}

                {days.map((day) => (
                    <section key={day.label} data-demo={`feed-day-${day.label.toLowerCase()}`}>
                        <h3 className="sticky top-0 z-10 flex h-8 items-center justify-between gap-3 px-4 text-[12px]" style={{ background: frame, borderBottom: `1px solid ${g.line}` }}>
                            <span className="font-semibold" style={{ color: g.text }}>
                                {day.label}
                            </span>
                            <span className="truncate font-normal tabular-nums" style={{ color: g.faint }}>
                                {daySums(day.sums)}
                            </span>
                        </h3>
                        <ol>
                            {day.shown.map((event) => (
                                <Row key={event.id} event={event} open={open} expanded={expanded.has(event.id)} toggle={() => toggle(event.id)} />
                            ))}
                        </ol>
                    </section>
                ))}
                {days.length ? null : (
                    <p className="px-4 pt-4 text-[12.5px]" style={{ color: g.mute }}>
                        Nothing of this kind yet.
                    </p>
                )}
            </div>
        </div>
    );
}

/** The day's sums, on its sticky heading. */
function daySums(sums: Sums) {
    return (
        [sums.turns ? plural(sums.turns, "turn") : null, sums.commits ? plural(sums.commits, "commit") : null, sums.agentSeconds ? span(sums.agentSeconds) : null, sums.cost ? money(sums.cost) : null]
            .filter(Boolean)
            .join(" · ") || "Nothing ran"
    );
}

/** The filter as one segmented control, each part with its count, so an empty kind is seen before it is clicked. */
function Segments({ filter, setFilter, counts }: { filter: FilterId; setFilter: (filter: FilterId) => void; counts: Record<FilterId, number> }) {
    return (
        <div role="tablist" aria-label="Show" className="inline-flex rounded-[7px] border p-[2px]" style={{ borderColor: g.line }}>
            {filters.map((item) => {
                const on = item.id === filter;
                return (
                    <button
                        key={item.id}
                        type="button"
                        role="tab"
                        aria-selected={on}
                        onClick={() => setFilter(item.id)}
                        className="flex h-6 items-center gap-1.5 rounded-[5px] px-2.5 text-[12px] transition-colors duration-150 hover:text-[var(--text)]"
                        style={{ background: on ? g.press : undefined, color: on ? g.text : g.mute }}
                    >
                        {item.label}
                        <span className="tabular-nums" style={{ color: on ? g.soft : g.faint }}>
                            {counts[item.id]}
                        </span>
                    </button>
                );
            })}
        </div>
    );
}

/** The faint words after the title, shown when the tab is wide enough. */
function aside(event: FeedEvent, detail: string) {
    if (event.kind === "turn") return `${event.chat} · ${event.model}`;
    if (event.kind === "commit") return `${plural(event.files, "file")} +${event.added} −${event.removed}`;
    if (event.kind === "check") return event.command ?? "";
    if (event.kind === "push") return event.branch;
    return detail;
}

/** The figure at the end of a row: what a reader scans the column for. */
function Figure({ event }: { event: FeedEvent }) {
    const quiet = "text-[12px] tabular-nums";
    switch (event.kind) {
        case "turn":
            return (
                <span className={quiet} style={{ color: g.mute }}>
                    <span style={{ color: g.soft }}>{money(event.cost)}</span> · {span(event.seconds)}
                </span>
            );
        case "commit":
            return <Sha sha={event.sha} />;
        case "check":
            return <CheckMarks items={event.items} />;
        case "stage":
            return <StageChip stage={event.to} />;
        case "push":
            return (
                <span className={quiet} style={{ color: g.mute }}>
                    {plural(event.commits, "commit")}
                </span>
            );
        case "pr":
            return (
                <span className={quiet} style={{ color: g.soft }}>
                    #{event.number}
                </span>
            );
        case "chat":
            return (
                <span className={quiet} style={{ color: g.mute }}>
                    {event.model}
                </span>
            );
        case "created":
            return (
                <span className={quiet} style={{ color: g.mute }}>
                    {event.host}
                </span>
            );
        default:
            return null;
    }
}

function Row({ event, open, expanded, toggle }: { event: FeedEvent; open: FeedProps["open"]; expanded: boolean; toggle: () => void }) {
    const { title, detail } = words(event);
    const target = targetOf(event);
    const turn = event.kind === "turn";
    const more = aside(event, detail);
    const act = turn ? toggle : target ? () => open(target) : null;
    const cells = (
        <>
            <time className={`${mono} text-[11.5px] tabular-nums`} style={{ color: g.faint }}>
                {clock(event.t)}
            </time>
            <EventMark event={event} size={13} />
            <span className="min-w-0 truncate text-[13px]" style={{ color: g.text }}>
                {title}
                {more ? (
                    <span className="hidden @[560px]:inline" style={{ color: g.faint }}>
                        {"  ·  "}
                        {more}
                    </span>
                ) : null}
            </span>
            <span className="flex justify-end">
                <Figure event={event} />
            </span>
            <span className="flex justify-center" style={{ color: g.faint }}>
                {turn ? (
                    <ChevronRight
                        size={13}
                        strokeWidth={stroke}
                        className="transition-transform duration-150 motion-reduce:transition-none"
                        style={{ transform: expanded ? "rotate(90deg)" : undefined }}
                        aria-hidden
                    />
                ) : target ? (
                    <ArrowUpRight size={13} strokeWidth={stroke} className="opacity-0 transition-opacity duration-150 group-hover:opacity-100" aria-hidden />
                ) : null}
            </span>
        </>
    );
    const rowClass = `${columns} group min-h-[30px] w-full px-4 py-1 text-left`;
    return (
        <li style={{ borderBottom: `1px solid ${g.line}`, background: expanded ? g.tint : undefined }}>
            {act ? (
                <button type="button" onClick={act} aria-expanded={turn ? expanded : undefined} className={`${rowClass} transition-colors duration-150 hover:bg-[var(--tint)]`}>
                    {cells}
                </button>
            ) : (
                <div className={rowClass}>{cells}</div>
            )}
            {turn && expanded ? <TurnDetail event={event} open={open} /> : null}
        </li>
    );
}

/** A turn, opened in place: the owner's words, then every number of the turn, then the way to its chat. */
function TurnDetail({ event, open }: { event: Extract<FeedEvent, { kind: "turn" }>; open: FeedProps["open"] }) {
    return (
        <div className="pb-3 pl-[112px] pr-4 pt-0.5 @max-[480px]:pl-4">
            {event.prompt ? (
                <p className="border-l-2 pl-2.5 text-[12.5px] leading-[1.5]" style={{ borderColor: g.line, color: g.soft }}>
                    {event.prompt}
                </p>
            ) : null}
            <p className="mt-2 flex flex-wrap items-center gap-x-2.5 gap-y-1 text-[12px] tabular-nums" style={{ color: g.mute }}>
                <span style={{ color: g.soft }}>
                    {event.chat}, turn {event.n} · {event.model}
                </span>
                {event.files ? (
                    <span>
                        {plural(event.files.count, "file")} <span style={{ color: g.green }}>+{event.files.added}</span> <span style={{ color: g.red }}>−{event.files.removed}</span>
                    </span>
                ) : null}
                {event.tests ? <span style={{ color: g.green }}>{event.tests}</span> : null}
                {event.outcome === "asked" && event.aside ? <span style={{ color: g.apricot }}>asked to run {event.aside}</span> : null}
                {event.outcome === "made" && event.aside ? <span>made {event.aside}</span> : null}
                <span>{plural(event.tools, "tool call")}</span>
                <span>{tokens(event.tokens)} tokens</span>
                <span>{span(event.seconds)}</span>
                <span style={{ color: g.soft }}>{money(event.cost)}</span>
            </p>
            <button
                type="button"
                onClick={() => open({ chat: event.chatId })}
                className="mt-2.5 inline-flex h-7 items-center gap-1.5 rounded-md border px-2.5 text-[12px] transition-colors duration-150 hover:bg-[var(--tint)]"
                style={{ borderColor: g.line, color: g.text }}
            >
                Open chat
                <ArrowUpRight size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            </button>
        </div>
    );
}
