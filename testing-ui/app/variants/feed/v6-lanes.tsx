"use client";

// Lanes: a strip of time for one day, with a lane for each chat and one for the workspace itself, then that day's
// events as a list. It answers "when did each agent work, and how long did it wait on me": a turn is a bar as long
// as it ran, a wait is a bar from the ask to now. A mark in the strip and its row in the list point at each other.

import { useLayoutEffect, useRef, useState } from "react";
import { NOW, checkLine, clock, money, passes, plural, span, type Feed, type FeedEvent } from "./data";
import { EventMark, FilterTabs, Inline, StageChip, g, headerFigures, mono, targetOf, toneOf, words, type FeedProps } from "./parts";

const frame = "var(--theme-frame, #1A1A19)";
const WORKSPACE = "workspace";
/** Room left and right inside the plot, so a mark at either end is not cut by the edge. */
const INSET = 10;
/** Two point marks closer than this, in pixels, are moved apart so both can be hovered. */
const GAP = 11;

type Lane = { id: string; title: string; note: string; short: string };
type Placed = { event: FeedEvent; lane: string; x: number; width?: number };

/** The lane an event belongs to: its chat, or the workspace. A run of the checks on the Mac goes with the commit before it. */
function lanesOf(events: FeedEvent[], feed: Feed) {
    const chatByTitle = new Map(feed.chats.map((chat) => [chat.title, chat.chatId]));
    const lanes = new Map<string, string>();
    let lastCommitLane = WORKSPACE;
    for (const event of events) {
        let lane = WORKSPACE;
        if (event.kind === "turn" || event.kind === "chat" || event.kind === "waiting") lane = event.chatId;
        else if (event.kind === "commit") lane = lastCommitLane = event.by.who === "agent" ? (chatByTitle.get(event.by.via) ?? WORKSPACE) : WORKSPACE;
        else if (event.kind === "check" && event.where === "mac") lane = lastCommitLane;
        lanes.set(event.id, lane);
    }
    return lanes;
}

/** The minutes the strip shows for a day: its first event to its last (to now, today), at least 20 minutes, plus 5% each side. */
function rangeOf(events: FeedEvent[], today: boolean) {
    const ends = events.map((event) => (event.kind === "turn" ? event.t + event.seconds / 60 : event.kind === "waiting" ? (today ? NOW : event.t) : event.t));
    let low = Math.min(...events.map((event) => event.t));
    let high = Math.max(...ends, today ? NOW : -Infinity);
    // A day with one event, or a few in one minute, still gets a readable axis around it.
    if (high - low < 20) {
        const middle = (low + high) / 2;
        low = middle - 10;
        high = middle + 10;
    }
    const pad = (high - low) * 0.05;
    return { low: low - pad, high: high + pad };
}

/** Round times for the axis: the smallest step that gives no more than `most` ticks. */
function ticksOf(low: number, high: number, most: number) {
    const step = [1, 2, 5, 10, 15, 20, 30, 60, 120, 180, 240, 360].find((minutes) => (high - low) / minutes <= most) ?? 720;
    const ticks: number[] = [];
    for (let tick = Math.ceil(low / step) * step; tick <= high; tick += step) ticks.push(tick);
    return ticks;
}

/** The width of an element, kept fresh as its panel is resized. */
function useWidth() {
    const ref = useRef<HTMLDivElement>(null);
    const [width, setWidth] = useState(0);
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const observer = new ResizeObserver(([entry]) => setWidth(entry.contentRect.width));
        observer.observe(element);
        setWidth(element.getBoundingClientRect().width);
        return () => observer.disconnect();
    }, []);
    return [ref, width] as const;
}

/** The figure at the end of a row of the list: what the event cost, took, or named. */
function figureOf(event: FeedEvent) {
    switch (event.kind) {
        case "turn":
            return `${span(event.seconds)} · ${money(event.cost)}`;
        case "commit":
            return event.sha;
        case "check":
            return checkLine(event.items);
        case "waiting":
            return span((NOW - event.t) * 60);
        case "stage":
            return event.to;
        case "push":
            return plural(event.commits, "commit");
        case "pr":
            return `#${event.number}`;
        case "chat":
            return event.model;
        case "created":
            return event.host;
    }
}

const reducedMotion = () => typeof window !== "undefined" && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

export default function Lanes({ feed, open, filter, setFilter }: FeedProps) {
    const { totals } = feed;
    const [picked, setPicked] = useState<string | null>(null);
    const day = feed.days.find((item) => item.label === picked) ?? feed.days[feed.days.length - 1];
    const [hover, setHover] = useState<string | null>(null);
    const [selected, setSelected] = useState<string | null>(null);
    const rows = useRef(new Map<string, HTMLElement>());
    const [plotRef, plotWidth] = useWidth();

    if (!day) return null;
    const today = day.label === "Today";
    const { low, high } = rangeOf(day.events, today);
    const inner = Math.max(0, plotWidth - INSET * 2);
    const xOf = (t: number) => INSET + ((Math.min(Math.max(t, low), high) - low) / (high - low)) * inner;
    const ticks = ticksOf(low, high, plotWidth >= 700 ? 8 : plotWidth >= 360 ? 5 : 3);
    const nowX = today ? xOf(NOW) : null;

    const laneOf = lanesOf(feed.events, feed);
    const onDay = new Set(day.events.map((event) => laneOf.get(event.id)));
    const lanes: Lane[] = [
        { id: WORKSPACE, title: "Workspace", note: "Stage, code and CI", short: "WS" },
        ...feed.chats.filter((chat) => onDay.has(chat.chatId)).map((chat) => ({ id: chat.chatId, title: chat.title, note: chat.model, short: chat.model.slice(0, 2) })),
    ];

    // Where each mark sits. Point marks of one lane that would touch are pushed right, so each can be hovered.
    const placed: Placed[] = [];
    for (const lane of lanes) {
        let last = -Infinity;
        for (const event of day.events) {
            // A chat's start is the start of its track, so it needs no mark of its own.
            if (laneOf.get(event.id) !== lane.id || event.kind === "chat") continue;
            if (event.kind === "turn") {
                const width = Math.max(4, xOf(event.t + event.seconds / 60) - xOf(event.t));
                placed.push({ event, lane: lane.id, x: xOf(event.t), width });
                // The next point mark starts clear of the bar's end, so a commit never sits on its turn.
                last = Math.max(last, xOf(event.t) + width + 6 - GAP);
                continue;
            }
            if (event.kind === "waiting") {
                placed.push({ event, lane: lane.id, x: xOf(event.t), width: Math.max(4, xOf(today ? NOW : high) - xOf(event.t)) });
                continue;
            }
            const x = Math.max(xOf(event.t), last + (lane.id === WORKSPACE ? GAP + 9 : GAP));
            last = x;
            placed.push({ event, lane: lane.id, x });
        }
    }

    const pick = (event: FeedEvent) => {
        setSelected(event.id);
        if (!passes(event, filter)) setFilter("all");
        const target = targetOf(event);
        if (target) open(target);
        // The row may only exist after the filter changed, so wait a frame.
        requestAnimationFrame(() => rows.current.get(event.id)?.scrollIntoView({ block: "nearest", behavior: reducedMotion() ? "auto" : "smooth" }));
    };
    const shown = day.events.filter((event) => passes(event, filter));
    const lit = hover ?? selected;

    return (
        <div className="@container h-full overflow-y-auto">
            <div className="mx-auto max-w-[1100px] px-5 pb-8">
                <header data-demo="feed-header" className="pb-4 pt-3">
                    <div className="flex flex-wrap items-center gap-x-2.5 gap-y-1.5">
                        <StageChip stage={totals.stage} />
                        <span className="text-[13px]" style={{ color: g.soft }}>
                            Next: <Inline text={totals.next} />
                        </span>
                    </div>
                    <p className="mt-2 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                        Started by <span style={{ color: g.text }}>{totals.startedBy.name}</span> {totals.startedBy.via} · {totals.startedAt} · {totals.age} ago
                    </p>
                    <dl className="mt-3 flex flex-wrap items-baseline gap-y-1.5">
                        {headerFigures(feed).map((figure, index) => (
                            <div
                                key={figure.id}
                                title={figure.note}
                                className="flex items-baseline gap-1.5 pr-3.5"
                                style={{ borderLeft: index ? `1px solid ${g.line}` : undefined, paddingLeft: index ? 14 : 0 }}
                            >
                                <dt className="text-[12px]" style={{ color: g.mute }}>
                                    {figure.label}
                                </dt>
                                <dd className="text-[13.5px] font-medium tabular-nums" style={{ color: figure.id === "wait" && totals.waitSeconds ? g.apricot : g.text }}>
                                    {figure.value}
                                </dd>
                            </div>
                        ))}
                    </dl>
                </header>

                <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2 pb-3">
                    <div role="tablist" aria-label="Day" className="inline-flex rounded-lg border p-[2px]" style={{ borderColor: g.line }}>
                        {feed.days.map((item) => {
                            const on = item === day;
                            return (
                                <button
                                    key={item.label}
                                    type="button"
                                    role="tab"
                                    aria-selected={on}
                                    onClick={() => {
                                        setPicked(item.label);
                                        setSelected(null);
                                    }}
                                    className="h-[26px] rounded-md px-3 text-[12.5px] transition-colors duration-150 hover:text-[var(--text)] motion-reduce:transition-none"
                                    style={{ background: on ? g.press : undefined, color: on ? g.text : g.mute }}
                                >
                                    {item.label}
                                </button>
                            );
                        })}
                    </div>
                    <span className="text-[12px] tabular-nums" style={{ color: g.faint }}>
                        {[
                            day.sums.turns ? plural(day.sums.turns, "turn") : null,
                            day.sums.agentSeconds ? `${span(day.sums.agentSeconds)} of work` : null,
                            day.sums.waitSeconds ? `${span(day.sums.waitSeconds)} waiting on you` : null,
                            day.sums.cost ? money(day.sums.cost) : null,
                        ]
                            .filter(Boolean)
                            .join(" · ") || "Nothing ran"}
                    </span>
                </div>

                <div data-demo="feed-lanes" className="rounded-[10px] border" style={{ borderColor: g.line }}>
                    {/* The axis: round times, and today's "now". */}
                    <div className="flex h-7">
                        <div className="w-[150px] shrink-0 @max-[480px]:w-[40px]" style={{ borderRight: `1px solid ${g.line}` }} />
                        <div ref={plotRef} className="relative min-w-0 flex-1">
                            {plotWidth
                                ? ticks.map((tick) => (
                                      <span
                                          key={tick}
                                          className={`${mono} absolute top-[7px] -translate-x-1/2 whitespace-nowrap text-[10.5px] tabular-nums`}
                                          style={{ left: xOf(tick), color: g.faint }}
                                      >
                                          {clock(tick)}
                                      </span>
                                  ))
                                : null}
                            {/* "Now" where no round time already sits. */}
                            {plotWidth && nowX !== null && ticks.every((tick) => Math.abs(xOf(tick) - nowX) > 48) ? (
                                <span className="absolute top-[7px] -translate-x-1/2 text-[10.5px] font-medium" style={{ left: nowX, color: g.soft }}>
                                    Now
                                </span>
                            ) : null}
                        </div>
                    </div>
                    {lanes.map((lane) => (
                        <div key={lane.id} className="flex h-[42px]" style={{ borderTop: `1px solid ${g.line}` }}>
                            <div
                                className="flex w-[150px] shrink-0 flex-col justify-center px-3 @max-[480px]:w-[40px] @max-[480px]:items-center @max-[480px]:px-0"
                                title={`${lane.title}, ${lane.note}`}
                                style={{ borderRight: `1px solid ${g.line}` }}
                            >
                                <span className="truncate text-[12.5px] leading-tight @max-[480px]:hidden" style={{ color: lane.id === WORKSPACE ? g.soft : g.text }}>
                                    {lane.title}
                                </span>
                                <span className="truncate text-[11.5px] leading-tight @max-[480px]:hidden" style={{ color: g.faint }}>
                                    {lane.note}
                                </span>
                                <span className={`${mono} hidden text-[11px] @max-[480px]:inline`} style={{ color: g.mute }}>
                                    {lane.short}
                                </span>
                            </div>
                            <div className="relative min-w-0 flex-1">
                                {plotWidth ? (
                                    <LanePlot
                                        lane={lane}
                                        placed={placed.filter((item) => item.lane === lane.id)}
                                        ticks={ticks.map(xOf)}
                                        now={nowX}
                                        feed={feed}
                                        day={day.events}
                                        xOf={xOf}
                                        width={plotWidth}
                                        filter={filter}
                                        lit={lit}
                                        setHover={setHover}
                                        pick={pick}
                                    />
                                ) : null}
                            </div>
                        </div>
                    ))}
                </div>

                <div className="mt-5">
                    <FilterTabs filter={filter} setFilter={setFilter} />
                    <ol className="mt-2" aria-label={`${day.label}, every event`}>
                        {shown.map((event) => {
                            const target = targetOf(event);
                            const on = lit === event.id;
                            const tone = toneOf(event);
                            return (
                                <li
                                    key={event.id}
                                    ref={(element) => {
                                        if (element) rows.current.set(event.id, element);
                                        else rows.current.delete(event.id);
                                    }}
                                >
                                    <button
                                        type="button"
                                        disabled={!target}
                                        onClick={() => {
                                            setSelected(event.id);
                                            if (target) open(target);
                                        }}
                                        onMouseEnter={() => setHover(event.id)}
                                        onMouseLeave={() => setHover(null)}
                                        className="flex h-8 w-full items-center gap-3 rounded-md px-2 text-left text-[13px] transition-colors duration-150 enabled:hover:bg-[var(--tint)] motion-reduce:transition-none"
                                        style={{ background: on ? g.tint : undefined }}
                                    >
                                        <time className={`${mono} w-[62px] shrink-0 text-[11.5px] tabular-nums`} style={{ color: g.faint }}>
                                            {clock(event.t)}
                                        </time>
                                        <span className="flex w-4 shrink-0 justify-center">
                                            <EventMark event={event} size={13} />
                                        </span>
                                        <span className="min-w-0 flex-1 truncate" style={{ color: event.kind === "waiting" ? g.apricot : g.text }}>
                                            {words(event).title}
                                        </span>
                                        <span className={`shrink-0 text-[12px] tabular-nums ${event.kind === "commit" ? mono : ""}`} style={{ color: tone ?? g.mute }}>
                                            {figureOf(event)}
                                        </span>
                                    </button>
                                </li>
                            );
                        })}
                    </ol>
                    {shown.length ? null : (
                        <p className="px-2 pt-2 text-[12.5px]" style={{ color: g.mute }}>
                            Nothing of this kind on this day.
                        </p>
                    )}
                </div>
            </div>
        </div>
    );
}

/** One lane of the strip: its grid lines, its track, and its marks, with the tooltip of the mark under the pointer. */
function LanePlot({
    lane,
    placed,
    ticks,
    now,
    feed,
    day,
    xOf,
    width,
    filter,
    lit,
    setHover,
    pick,
}: {
    lane: Lane;
    placed: Placed[];
    ticks: number[];
    now: number | null;
    feed: Feed;
    day: FeedEvent[];
    xOf: (t: number) => number;
    width: number;
    filter: FeedProps["filter"];
    lit: string | null;
    setHover: (id: string | null) => void;
    pick: (event: FeedEvent) => void;
}) {
    const [tip, setTip] = useState<Placed | null>(null);
    // A chat's track runs from when it started (or the start of the day) to the end of the strip: the chat was open then.
    const started = feed.chats.find((chat) => chat.chatId === lane.id)?.t;
    const trackFrom = started === undefined ? null : xOf(Math.max(started, day[0]?.t ?? started));
    const show = (item: Placed | null) => {
        setTip(item);
        setHover(item?.event.id ?? null);
    };
    return (
        <>
            {ticks.map((x) => (
                <span key={x} aria-hidden className="absolute inset-y-0 w-px" style={{ left: x, background: g.line }} />
            ))}
            {now !== null ? <span aria-hidden className="absolute inset-y-0 w-px" style={{ left: now, background: "color-mix(in srgb, var(--theme-soft, #A9A8A4) 45%, transparent)" }} /> : null}
            {trackFrom !== null ? (
                <>
                    <span aria-hidden className="absolute top-1/2 h-px" style={{ left: trackFrom, width: Math.max(0, (now ?? width - INSET) - trackFrom), background: g.line }} />
                    <span aria-hidden className="absolute top-1/2 h-[10px] w-px -translate-y-1/2" style={{ left: trackFrom, background: g.mute }} />
                </>
            ) : null}
            {placed.map((item) => (
                <Mark key={item.event.id} item={item} dim={!passes(item.event, filter)} lit={lit === item.event.id} show={show} pick={pick} />
            ))}
            {tip ? <Tip item={tip} width={width} /> : null}
        </>
    );
}

function Mark({ item, dim, lit, show, pick }: { item: Placed; dim: boolean; lit: boolean; show: (item: Placed | null) => void; pick: (event: FeedEvent) => void }) {
    const { event, x, width } = item;
    const label = `${words(event).title}, ${clock(event.t)}`;
    const ring = lit ? `1px solid ${g.text}` : undefined;
    const common = {
        type: "button" as const,
        "aria-label": label,
        onMouseEnter: () => show(item),
        onMouseLeave: () => show(null),
        onFocus: () => show(item),
        onBlur: () => show(null),
        onClick: () => pick(event),
    };
    const fade = { opacity: dim ? 0.25 : 1 };
    if (event.kind === "turn")
        return (
            <button
                {...common}
                className="absolute top-1/2 z-[2] h-[14px] -translate-y-1/2 rounded-[4px]"
                style={{ ...fade, left: x, width, background: "color-mix(in srgb, var(--theme-soft, #A9A8A4) 55%, transparent)", outline: ring, outlineOffset: 2 }}
            />
        );
    if (event.kind === "waiting")
        return (
            <button
                {...common}
                className="absolute top-1/2 z-[1] h-[14px] -translate-y-1/2 rounded-[4px] border"
                style={{ ...fade, left: x, width, background: "rgba(242,166,90,0.14)", borderColor: "rgba(242,166,90,0.6)", outline: ring, outlineOffset: 2 }}
            />
        );
    if (event.kind === "commit")
        return (
            <button {...common} className="absolute top-1/2 z-[3] flex size-[15px] -translate-x-1/2 -translate-y-1/2 items-center justify-center" style={{ ...fade, left: x }}>
                <span className="size-[9px] rotate-45 rounded-[1.5px]" style={{ background: g.text, outline: ring, outlineOffset: 2 }} />
            </button>
        );
    if (event.kind === "check" && item.lane !== WORKSPACE)
        return (
            <button {...common} className="absolute top-1/2 z-[3] flex size-[15px] -translate-x-1/2 -translate-y-1/2 items-center justify-center" style={{ ...fade, left: x }}>
                <span className="size-[8px] rounded-full" style={{ background: toneOf(event) ?? g.soft, outline: ring, outlineOffset: 2 }} />
            </button>
        );
    // The workspace's own events: a small round mark with the event's sign, as the Timeline draws them.
    const tone = toneOf(event);
    return (
        <button
            {...common}
            className="absolute top-1/2 z-[3] flex size-[20px] -translate-x-1/2 -translate-y-1/2 items-center justify-center rounded-full border"
            style={{ ...fade, left: x, background: frame, borderColor: lit ? g.text : tone ? `color-mix(in srgb, ${tone} 45%, transparent)` : g.line }}
        >
            <EventMark event={event} size={11} />
        </button>
    );
}

/** What a mark is, under it: its words and its time. Flat: a border and the menu's color, no shadow. */
function Tip({ item, width }: { item: Placed; width: number }) {
    const { event } = item;
    const middle = item.width ? item.x + Math.min(item.width, 40) / 2 : item.x;
    // Near an edge the tip leans inward, so it never leaves the strip.
    const shift = middle < 130 ? "-12px" : middle > width - 130 ? "calc(-100% + 12px)" : "-50%";
    const { title } = words(event);
    return (
        <div
            role="tooltip"
            className="pointer-events-none absolute top-[calc(100%-4px)] z-20 w-max max-w-[260px] rounded-lg border px-2.5 py-1.5"
            style={{ left: middle, transform: `translateX(${shift})`, background: g.menu, borderColor: g.line }}
        >
            <p className="text-[12.5px] leading-[1.4]" style={{ color: event.kind === "waiting" ? g.apricot : g.text }}>
                {title}
            </p>
            <p className="mt-0.5 text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                {clock(event.t)}
                {event.kind === "turn" ? ` · ${span(event.seconds)} · ${money(event.cost)}` : event.kind === "waiting" ? ` · ${span((NOW - event.t) * 60)} so far` : ""}
            </p>
        </div>
    );
}
