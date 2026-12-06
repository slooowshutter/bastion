"use client";

// Timeline: one line down the side and a round mark on it for each event, as the Conversation tab of a GitHub pull
// request reads. The header says where the workspace stands and what it cost; what waits on the owner sits above the line.

import { ArrowUpRight } from "lucide-react";
import { checkLine, clock, money, passes, plural, span, tokens, NOW, type FeedEvent } from "./data";
import { CheckMarks, Code, EventMark, FilterTabs, Inline, Sha, StageChip, g, headerFigures, mono, stroke, targetOf, toneOf, words, type FeedProps } from "./parts";

const frame = "var(--theme-frame, #1A1A19)";

export default function Timeline({ feed, open, filter, setFilter }: FeedProps) {
    const { totals } = feed;
    const waiting = feed.events.find((event) => event.kind === "waiting");
    const days = feed.days.map((day) => ({ ...day, shown: day.events.filter((event) => event.kind !== "waiting" && passes(event, filter)) })).filter((day) => day.shown.length);
    return (
        <div className="@container h-full overflow-y-auto">
            <div className="mx-auto max-w-[880px]">
                <header data-demo="feed-header" className="px-5 pb-4 pt-3" style={{ borderBottom: `1px solid ${g.line}` }}>
                    <div className="flex flex-wrap items-center gap-x-2.5 gap-y-1.5">
                        <StageChip stage={totals.stage} />
                        <span className="text-[13px]" style={{ color: g.soft }}>
                            Next: <Inline text={totals.next} />
                        </span>
                    </div>
                    <p className="mt-2.5 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                        Started by <span style={{ color: g.text }}>{totals.startedBy.name}</span> {totals.startedBy.via} · {totals.startedAt} · {totals.age} ago
                    </p>
                    <dl className="mt-3.5 grid grid-cols-2 gap-px overflow-hidden rounded-[10px] @[480px]:grid-cols-4" style={{ background: g.line, border: `1px solid ${g.line}` }}>
                        {headerFigures(feed).map((figure) => (
                            <div key={figure.id} className="px-3 py-2.5" style={{ background: frame }}>
                                <dt className="text-[11.5px]" style={{ color: g.mute }}>
                                    {figure.label}
                                </dt>
                                <dd className="mt-0.5 text-[17px] font-medium tabular-nums leading-tight" style={{ color: figure.id === "wait" && totals.waitSeconds ? g.apricot : g.text }}>
                                    {figure.value}
                                </dd>
                                <dd className="mt-0.5 text-[11.5px] tabular-nums" style={{ color: g.faint }}>
                                    {figure.note}
                                </dd>
                            </div>
                        ))}
                    </dl>
                </header>

                {waiting && waiting.kind === "waiting" ? (
                    <button
                        type="button"
                        data-demo="feed-now"
                        onClick={() => open({ chat: waiting.chatId })}
                        className="mx-5 mt-4 flex w-[calc(100%-2.5rem)] items-start gap-3 rounded-[10px] border px-3.5 py-3 text-left transition-colors duration-150 hover:bg-[var(--tint)]"
                        style={{ borderColor: "rgba(242,166,90,0.45)" }}
                    >
                        <span className="mt-0.5">
                            <EventMark event={waiting} size={15} />
                        </span>
                        <span className="min-w-0 flex-1">
                            <span className="block text-[13px] font-medium" style={{ color: g.apricot }}>
                                Waits on you since {clock(waiting.t)}, {span((NOW - waiting.t) * 60)}
                            </span>
                            <span className="mt-1 block text-[13px]" style={{ color: g.text }}>
                                {waiting.what} {waiting.command ? <Code>{waiting.command}</Code> : null}
                            </span>
                            <span className="mt-1 block text-[12px]" style={{ color: g.mute }}>
                                {waiting.chat}
                            </span>
                        </span>
                        <span className="mt-0.5 flex shrink-0 items-center gap-1 text-[12px]" style={{ color: g.soft }}>
                            Answer
                            <ArrowUpRight size={13} strokeWidth={stroke} />
                        </span>
                    </button>
                ) : null}

                <div className="px-5 pt-4">
                    <FilterTabs filter={filter} setFilter={setFilter} />
                </div>

                <div className="px-5 pb-8 pt-2">
                    {days.map((day) => (
                        <section key={day.label} data-demo={`feed-day-${day.label.toLowerCase()}`} className="mt-3">
                            <div className="flex items-baseline justify-between gap-3 pb-2 pt-1">
                                <h3 className="text-[12.5px] font-semibold" style={{ color: g.text }}>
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
                            <ol className="relative">
                                {/* The line runs through the middle of the marks, from the first to the last. */}
                                <span aria-hidden className="absolute bottom-3 left-[11px] top-3 w-px" style={{ background: g.line }} />
                                {day.shown.map((event) => (
                                    <Row key={event.id} event={event} open={open} />
                                ))}
                            </ol>
                        </section>
                    ))}
                </div>
            </div>
        </div>
    );
}

function Row({ event, open }: { event: FeedEvent; open: FeedProps["open"] }) {
    const target = targetOf(event);
    const { title, detail } = words(event);
    const tone = toneOf(event);
    const body = (
        <>
            <span
                className="relative z-[1] mt-[1px] flex size-[23px] shrink-0 items-center justify-center rounded-full border"
                style={{ background: frame, borderColor: tone ? `color-mix(in srgb, ${tone} 40%, transparent)` : g.line }}
            >
                <EventMark event={event} size={12} />
            </span>
            <span className="min-w-0 flex-1 pb-4">
                <span className="flex items-baseline gap-3">
                    <span className="min-w-0 flex-1 text-[13px] leading-[1.45]" style={{ color: g.text }}>
                        {event.kind === "stage" ? (
                            <span className="inline-flex flex-wrap items-center gap-1.5">
                                <StageChip stage={event.from} />
                                <span style={{ color: g.faint }}>→</span>
                                <StageChip stage={event.to} />
                            </span>
                        ) : event.kind === "commit" ? (
                            <>
                                <Sha sha={event.sha} /> <span className="ml-1">{event.message}</span>
                            </>
                        ) : event.kind === "check" ? (
                            <>
                                {event.title} <span style={{ color: tone ?? g.text }}>{checkLine(event.items).toLowerCase()}</span>
                            </>
                        ) : (
                            title
                        )}
                    </span>
                    <time className="shrink-0 text-[12px] tabular-nums" style={{ color: g.faint }}>
                        {clock(event.t)}
                    </time>
                </span>
                <Detail event={event} detail={detail} />
            </span>
        </>
    );
    const className = "group relative -mx-2 flex w-[calc(100%+1rem)] gap-3 rounded-lg px-2 pt-1.5 text-left";
    return (
        <li>
            {target ? (
                <button type="button" onClick={() => open(target)} className={`${className} transition-colors duration-150 hover:bg-[var(--tint)]`}>
                    {body}
                </button>
            ) : (
                <div className={className}>{body}</div>
            )}
        </li>
    );
}

/** Under the title: the facts of the event. A turn shows the owner's words and its numbers; a check run, each check. */
function Detail({ event, detail }: { event: FeedEvent; detail: string }) {
    const quiet = { color: g.mute };
    if (event.kind === "turn") {
        return (
            <span className="block">
                {event.prompt ? (
                    <span className="mt-1.5 block border-l-2 pl-2.5 text-[12.5px] leading-[1.5]" style={{ borderColor: g.line, color: g.soft }}>
                        {event.prompt}
                    </span>
                ) : null}
                <span className="mt-1.5 flex flex-wrap items-center gap-x-2.5 gap-y-1 text-[12px] tabular-nums" style={quiet}>
                    <span style={{ color: g.soft }}>
                        {event.chat} · {event.model}
                    </span>
                    {event.files ? (
                        <span>
                            {plural(event.files.count, "file")} <span style={{ color: g.green }}>+{event.files.added}</span> <span style={{ color: g.red }}>−{event.files.removed}</span>
                        </span>
                    ) : null}
                    {event.tests ? <span style={{ color: g.green }}>{event.tests}</span> : null}
                    {event.outcome === "asked" && event.aside ? <span style={{ color: g.apricot }}>asked to run {event.aside}</span> : null}
                    {event.outcome === "made" && event.aside ? <span>made {event.aside}</span> : null}
                    <span>{span(event.seconds)}</span>
                    <span>{tokens(event.tokens)} tokens</span>
                    <span style={{ color: g.soft }}>{money(event.cost)}</span>
                </span>
            </span>
        );
    }
    if (event.kind === "check") {
        return (
            <span className="mt-1.5 block">
                <span className="flex flex-wrap items-center gap-x-2.5 gap-y-1 text-[12px]" style={quiet}>
                    <CheckMarks items={event.items} />
                    {event.command ? <span className={`${mono} text-[11.5px]`}>{event.command}</span> : null}
                    {event.seconds ? <span className="tabular-nums">{span(event.seconds)}</span> : null}
                    <span>
                        on <span className={mono}>{event.on}</span>
                    </span>
                </span>
                <span className="mt-1 block text-[12px] leading-[1.6]" style={{ color: g.faint }}>
                    {event.items
                        .map(
                            (item) =>
                                `${item.name}${item.duration ? ` ${item.duration}` : ""}${item.state === "running" ? ", running" : item.state === "skipped" ? ", skipped" : item.state === "failed" ? ", failed" : ""}`,
                        )
                        .join(" · ")}
                </span>
            </span>
        );
    }
    if (event.kind === "created" && event.note) {
        return (
            <span className="block">
                <span className="mt-1 block text-[12px]" style={quiet}>
                    {detail}
                </span>
                <span className="mt-1.5 block border-l-2 pl-2.5 text-[12.5px] leading-[1.5]" style={{ borderColor: g.line, color: g.soft }}>
                    “{event.note}”
                </span>
            </span>
        );
    }
    if (event.kind === "commit") {
        return (
            <span className="mt-1 block text-[12px] tabular-nums" style={quiet}>
                {plural(event.files, "file")} <span style={{ color: g.green }}>+{event.added}</span> <span style={{ color: g.red }}>−{event.removed}</span> ·{" "}
                {event.checkpoint ? `checkpoint of ${event.by.via}, by ${event.by.name}` : `${event.by.name} ${event.by.via}`}
            </span>
        );
    }
    return (
        <span className="mt-1 block text-[12px]" style={quiet}>
            {detail}
        </span>
    );
}
