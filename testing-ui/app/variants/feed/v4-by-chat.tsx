"use client";

// By chat: the feed as an outline of who did the work. The workspace's own events (made, stage, push, PR, GitHub's
// checks) come first. Then each chat, in the order it started, with its turns numbered and, under each turn, the
// commit it left and the checks that ran on that commit, on a thin guide line like a tree.

import { ArrowUpRight, ChevronDown, GitBranch } from "lucide-react";
import { useMemo, useState } from "react";
import { checkLine, clock, filters, money, passes, plural, span, tokens, NOW, type Feed, type FeedEvent, type FilterId } from "./data";
import { CheckMarks, Code, EventMark, FilterTabs, Inline, Sha, Spinner, StageChip, g, headerFigures, mono, stroke, targetOf, toneOf, words, type FeedProps } from "./parts";

type Turn = Extract<FeedEvent, { kind: "turn" }>;
type Waiting = Extract<FeedEvent, { kind: "waiting" }>;
type Started = Extract<FeedEvent, { kind: "chat" }>;
/** A turn and what it left: its checkpoint commit, and the checks that ran on that commit. */
type Branch = { turn: Turn; children: FeedEvent[] };
type Group = { chat: Feed["chats"][number]; started: Started | null; waiting: Waiting[]; turns: Branch[] };

/** Sorts the feed into the workspace's own events and one group for each chat. The feed is already in time order. */
function outline(feed: Feed) {
    const groups = new Map<string, Group>(feed.chats.map((chat) => [chat.chatId, { chat, started: null, waiting: [], turns: [] }]));
    const chatByTitle = new Map(feed.chats.map((chat) => [chat.title, chat.chatId]));
    const branchOfCommit = new Map<string, Branch>();
    const workspace: FeedEvent[] = [];
    for (const event of feed.events) {
        const group = "chatId" in event ? groups.get(event.chatId) : undefined;
        if (event.kind === "chat" && group) {
            group.started = event;
            continue;
        }
        if (event.kind === "turn" && group) {
            group.turns.push({ turn: event, children: [] });
            continue;
        }
        if (event.kind === "waiting" && group) {
            group.waiting.push(event);
            continue;
        }
        // An agent's commit is the checkpoint of the last turn of its chat before it.
        if (event.kind === "commit" && event.by.who === "agent") {
            const owner = groups.get(chatByTitle.get(event.by.via) ?? "");
            const branch = owner?.turns.filter((item) => item.turn.t <= event.t).pop();
            if (branch) {
                branch.children.push(event);
                branchOfCommit.set(event.sha, branch);
                continue;
            }
        }
        // A run of the checks on the Mac sits under the turn whose commit it checked.
        if (event.kind === "check" && event.where === "mac") {
            const branch = branchOfCommit.get(event.on);
            if (branch) {
                branch.children.push(event);
                continue;
            }
        }
        workspace.push(event);
    }
    return { workspace, groups: [...groups.values()] };
}

export default function ByChat({ feed, open, filter, setFilter }: FeedProps) {
    const { totals } = feed;
    const { workspace, groups } = useMemo(() => outline(feed), [feed]);
    const [closed, setClosed] = useState<Set<string>>(() => new Set());
    const toggle = (id: string) =>
        setClosed((before) => {
            const next = new Set(before);
            if (next.has(id)) next.delete(id);
            else next.add(id);
            return next;
        });
    // A chat's start is its section's header, not a row, so the counts leave it out.
    const counts = Object.fromEntries(filters.map((item) => [item.id, feed.events.filter((event) => event.kind !== "chat" && passes(event, item.id)).length])) as Record<FilterId, number>;
    const ownRows = workspace.filter((event) => passes(event, filter));
    const shownGroups = groups
        .map((group) => ({
            group,
            waiting: group.waiting.filter((event) => passes(event, filter)),
            turns: group.turns
                .map((branch) => ({ ...branch, full: passes(branch.turn, filter), children: branch.children.filter((event) => passes(event, filter)) }))
                .filter((branch) => branch.full || branch.children.length),
        }))
        .filter((item) => item.waiting.length || item.turns.length);
    const figures = headerFigures(feed);

    return (
        <div className="@container h-full overflow-y-auto">
            <div className="mx-auto max-w-[860px] pb-8">
                <header data-demo="feed-header" className="px-5 pb-4 pt-3">
                    <div className="flex flex-wrap items-center gap-x-2.5 gap-y-1.5">
                        <StageChip stage={totals.stage} />
                        <span className="text-[13px]" style={{ color: g.soft }}>
                            Next: <Inline text={totals.next} />
                        </span>
                    </div>
                    <p className="mt-2 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                        Started by <span style={{ color: g.text }}>{totals.startedBy.name}</span> {totals.startedBy.via} · {totals.startedAt} · {totals.age} ago
                    </p>
                    {/* One row of figures, split by thin lines: two by two when the tab is narrow. */}
                    <dl className="mt-3.5 grid grid-cols-2 gap-y-3 @[520px]:grid-cols-4">
                        {figures.map((figure, index) => (
                            <div
                                key={figure.id}
                                className={`min-w-0 ${index === 0 ? "" : index === 2 ? "@[520px]:border-l @[520px]:pl-3.5" : "border-l pl-3.5"} ${index === 3 || index === 1 ? "" : "pr-3.5"}`}
                                style={{ borderColor: g.line }}
                            >
                                <dt className="text-[11.5px]" style={{ color: g.mute }}>
                                    {figure.label}
                                </dt>
                                <dd className="mt-0.5 whitespace-nowrap text-[15px] font-medium tabular-nums" style={{ color: figure.id === "wait" && totals.waitSeconds ? g.apricot : g.text }}>
                                    {figure.value}
                                </dd>
                                <dd className="mt-0.5 truncate text-[11.5px] tabular-nums" style={{ color: g.faint }}>
                                    {figure.note}
                                </dd>
                            </div>
                        ))}
                    </dl>
                </header>

                <div className="px-5 pb-3">
                    <FilterTabs filter={filter} setFilter={setFilter} counts={counts} />
                </div>

                {ownRows.length ? (
                    <Section
                        id="workspace"
                        demo="feed-workspace"
                        tile={<GitBranch size={13} strokeWidth={stroke} style={{ color: g.soft }} aria-hidden />}
                        title="Workspace"
                        sub="Its stage, pushes, pull request and checks on GitHub"
                        right={plural(ownRows.length, "event")}
                        closed={closed.has("workspace")}
                        toggle={toggle}
                    >
                        <ul className="pb-2 pl-[46px] pr-3">
                            {ownRows.map((event) => (
                                <li key={event.id}>
                                    <OwnRow event={event} open={open} />
                                </li>
                            ))}
                        </ul>
                    </Section>
                ) : null}

                {shownGroups.map(({ group, waiting, turns }) => {
                    const { chat } = group;
                    const sums = group.turns.reduce((sum, branch) => ({ seconds: sum.seconds + branch.turn.seconds, cost: sum.cost + branch.turn.cost }), { seconds: 0, cost: 0 });
                    const started = group.started;
                    return (
                        <Section
                            key={chat.chatId}
                            id={chat.chatId}
                            demo={`feed-chat-${chat.chatId}`}
                            tile={
                                <span className="text-[12px] font-semibold" style={{ color: g.soft }}>
                                    {chat.model.charAt(0)}
                                </span>
                            }
                            title={chat.title}
                            mark={<ChatState state={chat.state} />}
                            sub={`${chat.agent} · ${chat.model}${started ? ` · ${started.effort}` : ""} · started by ${chat.by.name} ${chat.by.via} at ${clock(chat.t)}`}
                            right={
                                <>
                                    <span className="hidden @[440px]:inline">
                                        {plural(group.turns.length, "turn")} · {span(sums.seconds)} ·{" "}
                                    </span>
                                    <span style={{ color: g.soft }}>{money(sums.cost)}</span>
                                </>
                            }
                            closed={closed.has(chat.chatId)}
                            toggle={toggle}
                            onOpen={() => open({ chat: chat.chatId })}
                        >
                            {waiting.map((event) => (
                                <WaitRow key={event.id} event={event} open={open} />
                            ))}
                            <ol className="pb-2 pl-[38px] pr-3">
                                {turns.map((branch) => (
                                    <li key={branch.turn.id}>
                                        <TurnRow turn={branch.turn} full={branch.full} open={open} />
                                        {branch.children.length ? (
                                            <ul className="relative mb-1.5 ml-[44px]">
                                                {/* The guide: down from the turn, with a short arm to each child. */}
                                                <span aria-hidden className="absolute left-0 top-0 w-px" style={{ background: g.line, bottom: 15 }} />
                                                {branch.children.map((event) => (
                                                    <li key={event.id} className="relative pl-3.5">
                                                        <span aria-hidden className="absolute left-0 top-[15px] h-px w-2.5" style={{ background: g.line }} />
                                                        <ChildRow event={event} open={open} />
                                                    </li>
                                                ))}
                                            </ul>
                                        ) : null}
                                    </li>
                                ))}
                            </ol>
                        </Section>
                    );
                })}

                {!ownRows.length && !shownGroups.length ? (
                    <p className="px-5 pt-4 text-[13px]" style={{ color: g.mute }}>
                        Nothing here for this filter.
                    </p>
                ) : null}
            </div>
        </div>
    );
}

/** A section of the outline: a chevron that folds it, a square tile, a title, a line under it, and its sums on the right. */
function Section({
    id,
    demo,
    tile,
    title,
    mark,
    sub,
    right,
    closed,
    toggle,
    onOpen,
    children,
}: {
    id: string;
    demo: string;
    tile: React.ReactNode;
    title: string;
    mark?: React.ReactNode;
    sub: string;
    right: React.ReactNode;
    closed: boolean;
    toggle: (id: string) => void;
    onOpen?: () => void;
    children: React.ReactNode;
}) {
    const head = (
        <>
            <span className="flex size-[26px] shrink-0 items-center justify-center rounded-[7px] border" style={{ borderColor: g.line, background: g.tint }}>
                {tile}
            </span>
            <span className="min-w-0 flex-1">
                <span className="flex items-center gap-2">
                    <span className="truncate text-[13.5px] font-medium" style={{ color: g.text }}>
                        {title}
                    </span>
                    {mark}
                </span>
                <span className="mt-0.5 block truncate text-[12px]" style={{ color: g.mute }}>
                    {sub}
                </span>
            </span>
            <span className="shrink-0 whitespace-nowrap text-[12px] tabular-nums" style={{ color: g.faint }}>
                {right}
            </span>
        </>
    );
    const headClass = "flex min-w-0 flex-1 items-center gap-3 rounded-lg px-2 py-1.5 text-left";
    return (
        <section data-demo={demo} className="border-t" style={{ borderColor: g.line }}>
            <div className="flex items-center gap-1 px-3 py-2">
                <button
                    type="button"
                    aria-expanded={!closed}
                    aria-label={closed ? `Show ${title}` : `Fold ${title}`}
                    onClick={() => toggle(id)}
                    className="flex size-6 shrink-0 items-center justify-center rounded-md text-[var(--mute)] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]"
                >
                    <ChevronDown
                        size={14}
                        strokeWidth={stroke}
                        className="transition-transform duration-150 motion-reduce:transition-none"
                        style={{ transform: closed ? "rotate(-90deg)" : undefined }}
                    />
                </button>
                {onOpen ? (
                    <button type="button" onClick={onOpen} title={`Open ${title}`} className={`${headClass} transition-colors duration-150 hover:bg-[var(--tint)]`}>
                        {head}
                    </button>
                ) : (
                    <div className={headClass}>{head}</div>
                )}
            </div>
            {closed ? null : children}
        </section>
    );
}

/** The state of a chat's agent after its title: turning while it works, apricot while it waits on the owner. */
function ChatState({ state }: { state: Feed["chats"][number]["state"] }) {
    if (state === "working") return <Spinner size={10} label="Working" />;
    if (state === "needs-you") return <span role="img" aria-label="Needs you" title="Needs you" className="size-[7px] shrink-0 rounded-full" style={{ background: g.apricot }} />;
    if (state === "error") return <span role="img" aria-label="Error" title="Error" className="size-[7px] shrink-0 rounded-full" style={{ background: g.red }} />;
    return null;
}

/** A row that opens its place when it has one (a chat, Checks, Changes), and is plain text when it has none. */
function Clickable({ event, open, className, children }: { event: FeedEvent; open: FeedProps["open"]; className: string; children: React.ReactNode }) {
    const target = targetOf(event);
    if (!target) return <div className={className}>{children}</div>;
    return (
        <button type="button" onClick={() => open(target)} className={`${className} w-full text-left transition-colors duration-150 hover:bg-[var(--tint)]`}>
            {children}
        </button>
    );
}

/** What waits on the owner, at the top of its chat: an apricot line on the left, and Answer. */
function WaitRow({ event, open }: { event: Waiting; open: FeedProps["open"] }) {
    return (
        <div data-demo="feed-now" className="mb-2 ml-[52px] mr-5 flex items-start gap-3 border-l-2 py-1.5 pl-3" style={{ borderColor: g.apricot }}>
            <span className="mt-0.5">
                <EventMark event={event} size={14} />
            </span>
            <span className="min-w-0 flex-1">
                <span className="block text-[13px] font-medium" style={{ color: g.apricot }}>
                    Waits on you since {clock(event.t)}, {span((NOW - event.t) * 60)}
                </span>
                <span className="mt-1 block text-[13px] leading-[1.6]" style={{ color: g.text }}>
                    {event.what} {event.command ? <Code>{event.command}</Code> : null}
                </span>
            </span>
            <button
                type="button"
                onClick={() => open({ chat: event.chatId })}
                className="mt-px flex h-6 shrink-0 items-center gap-1 rounded-md px-2 text-[12px] transition-colors duration-150 hover:bg-[var(--tint)]"
                style={{ color: g.soft }}
            >
                Answer
                <ArrowUpRight size={13} strokeWidth={stroke} />
            </button>
        </div>
    );
}

/** A turn: its number in a column of its own, what the agent did, the owner's words, and its figures. */
function TurnRow({ turn, full, open }: { turn: Turn; full: boolean; open: FeedProps["open"] }) {
    const { title } = words(turn);
    return (
        <Clickable event={turn} open={open} className="grid grid-cols-[28px_minmax(0,1fr)] gap-x-2 rounded-lg px-2 py-2">
            <span className={`${mono} pt-px text-center text-[12px] tabular-nums`} style={{ color: g.faint }}>
                {turn.n}
            </span>
            <span className="min-w-0">
                <span className="flex items-baseline gap-3">
                    <span className="min-w-0 flex-1 text-[13px] leading-[1.45]" style={{ color: full ? g.text : g.mute }}>
                        {title}
                    </span>
                    <time className="shrink-0 text-[12px] tabular-nums" style={{ color: g.faint }}>
                        {clock(turn.t)}
                    </time>
                </span>
                {/* Under another filter the turn stays as one quiet line, so its commit and checks keep their place. */}
                {full && turn.prompt ? (
                    <span className="mt-1.5 block border-l-2 pl-2.5 text-[12.5px] leading-[1.5]" style={{ borderColor: g.line, color: g.soft }}>
                        {turn.prompt}
                    </span>
                ) : null}
                {full ? (
                    <span className="mt-1.5 flex flex-wrap items-center gap-x-2.5 gap-y-1 text-[12px] tabular-nums" style={{ color: g.mute }}>
                        {turn.files ? (
                            <span>
                                {plural(turn.files.count, "file")} <span style={{ color: g.green }}>+{turn.files.added}</span> <span style={{ color: g.red }}>−{turn.files.removed}</span>
                            </span>
                        ) : null}
                        {turn.tests ? <span style={{ color: g.green }}>{turn.tests}</span> : null}
                        {turn.outcome === "asked" && turn.aside ? (
                            <span style={{ color: g.apricot }}>
                                asked to run <span className={`${mono} text-[11.5px]`}>{turn.aside}</span>
                            </span>
                        ) : null}
                        {turn.outcome === "made" && turn.aside ? <span>made {turn.aside}</span> : null}
                        <span>{span(turn.seconds)}</span>
                        <span>{tokens(turn.tokens)} tokens</span>
                        <span style={{ color: g.soft }}>{money(turn.cost)}</span>
                    </span>
                ) : null}
            </span>
        </Clickable>
    );
}

/** Under a turn: its checkpoint commit, or a run of the checks on that commit. One line each. */
function ChildRow({ event, open }: { event: FeedEvent; open: FeedProps["open"] }) {
    const tone = toneOf(event);
    return (
        <Clickable event={event} open={open} className="flex min-w-0 items-start gap-2.5 rounded-md px-2 py-[5px]">
            <span className="flex w-[14px] shrink-0 justify-center pt-[3px]">
                <EventMark event={event} size={12} />
            </span>
            <span className="flex min-w-0 flex-1 flex-wrap items-baseline gap-x-2.5 gap-y-0.5 text-[12.5px]">
                {event.kind === "commit" ? (
                    <>
                        <span className="min-w-0" style={{ color: g.text }}>
                            <Sha sha={event.sha} /> <span className="ml-1">{event.message}</span>
                        </span>
                        <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                            {plural(event.files, "file")} <span style={{ color: g.green }}>+{event.added}</span> <span style={{ color: g.red }}>−{event.removed}</span>
                        </span>
                    </>
                ) : event.kind === "check" ? (
                    <>
                        <span style={{ color: g.text }}>
                            {event.title} <span style={{ color: tone ?? g.text }}>{checkLine(event.items).toLowerCase()}</span>
                        </span>
                        <span className="flex items-center gap-2 text-[12px] tabular-nums" style={{ color: g.mute }}>
                            <CheckMarks items={event.items} />
                            {event.command ? <span className={`${mono} text-[11.5px]`}>{event.command}</span> : null}
                            {event.seconds ? <span>{span(event.seconds)}</span> : null}
                        </span>
                    </>
                ) : (
                    <span style={{ color: g.text }}>{words(event).title}</span>
                )}
            </span>
            <time className="shrink-0 self-start pt-px text-[11.5px] tabular-nums" style={{ color: g.faint }}>
                {clock(event.t)}
            </time>
        </Clickable>
    );
}

/** An event of the workspace itself: a mark, its title and time, and its detail on one quiet line. */
function OwnRow({ event, open }: { event: FeedEvent; open: FeedProps["open"] }) {
    const { title, detail } = words(event);
    const tone = toneOf(event);
    return (
        <Clickable event={event} open={open} className="grid grid-cols-[16px_minmax(0,1fr)] gap-x-3 rounded-lg px-2 py-2">
            <span className="flex justify-center pt-[2px]">
                <EventMark event={event} size={13} />
            </span>
            <span className="min-w-0">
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
                {event.kind === "check" ? (
                    <span className="mt-1 flex flex-wrap items-center gap-x-2.5 gap-y-1 text-[12px]" style={{ color: g.mute }}>
                        <CheckMarks items={event.items} />
                        <span className="truncate">{detail}</span>
                    </span>
                ) : (
                    <span className="mt-0.5 block truncate text-[12px]" style={{ color: g.mute }}>
                        {detail}
                    </span>
                )}
                {event.kind === "created" && event.note ? (
                    <span className="mt-1.5 block border-l-2 pl-2.5 text-[12.5px] leading-[1.5]" style={{ borderColor: g.line, color: g.soft }}>
                        “{event.note}”
                    </span>
                ) : null}
            </span>
        </Clickable>
    );
}
