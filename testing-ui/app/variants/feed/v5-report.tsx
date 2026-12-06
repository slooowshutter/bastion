"use client";

// Report: each day of the workspace as a short report, newest first, as the owner would read it at the end of the day.
// A few plain sentences written from the day's facts, the day's figures in a table, then the list of what happened.
// The header says what the workspace is, where it stands and what it cost in all.

import { checkLine, clock, money, passes, plural, span, tally, tokens, NOW, type Feed, type FeedEvent, type FilterId } from "./data";
import { CheckMarks, EventMark, FilterTabs, Inline, StageChip, g, mono, targetOf, words, type FeedProps } from "./parts";

type Day = Feed["days"][number];
type CheckEvent = Extract<FeedEvent, { kind: "check" }>;

const weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
const months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

/** The date under a day's name. The made-up today is Saturday 5 December 2026; the labels of the feed count back from it. */
function dateOf(label: string) {
    const back = label === "Today" ? 0 : label === "Yesterday" ? 1 : Number(/^(\d+) days ago$/.exec(label)?.[1] ?? 0);
    const date = new Date(Date.UTC(2026, 11, 5 - back));
    return `${weekdays[date.getUTCDay()]} ${date.getUTCDate()} ${months[date.getUTCMonth()]} ${date.getUTCFullYear()}`;
}

/** "a", "a and b", "a, b and c". */
const list = (parts: string[]) => (parts.length < 2 ? (parts[0] ?? "") : `${parts.slice(0, -1).join(", ")} and ${parts[parts.length - 1]}`);
const capital = (text: string) => text.charAt(0).toUpperCase() + text.slice(1);
const lastOf = (events: FeedEvent[], where: "mac" | "github") => [...events].reverse().find((event): event is CheckEvent => event.kind === "check" && event.where === where) ?? null;
const hostOf = (check: CheckEvent) => check.title.replace(/^Checks on /, "");
/** "You" stays "you" inside a sentence; a name (Chief, a model) keeps its capital. */
const subject = (name: string) => (name === "You" ? "you" : name);

/** How the checks of a run ended, as part of a sentence. */
function checksPhrase(check: CheckEvent) {
    const { passed, failed, running, ran } = tally(check.items);
    const where = check.where === "mac" ? `on ${hostOf(check)}` : "on GitHub";
    if (failed) return `${failed} of ${ran} checks failed ${where}`;
    if (running) return check.where === "github" ? `GitHub has ${passed} of ${ran} passed and ${running} running` : `${running} of ${ran} checks still run ${where}`;
    return `the checks passed ${where}`;
}

/** The day in two to four plain sentences, from its events only. Pure. */
function story(day: Day): string[] {
    const { events, sums } = day;
    const sentences: string[] = [];
    const created = events.find((event) => event.kind === "created");
    if (created) sentences.push(`${created.by.name} made this workspace ${created.by.via} at ${clock(created.t)}.`);
    const turns = events.filter((event) => event.kind === "turn");
    const chats = new Set(turns.map((event) => event.chatId)).size;
    if (turns.length) {
        const code = sums.commits ? `made ${plural(sums.commits, "commit")}, +${sums.added} −${sums.removed}` : "changed no code";
        sentences.push(`${capital(plural(chats, "chat"))} ran for ${span(sums.agentSeconds)} in ${plural(turns.length, "turn")} and ${code}.`);
    } else {
        sentences.push("Nothing ran.");
    }
    // Who did what, in order. One actor's acts in a row share one subject: "Opus 5.5 pushed 1 commit and opened PR #449".
    const acts: { who: string; did: string }[] = [];
    const stagesOfDay = events.filter((event) => event.kind === "stage");
    if (stagesOfDay.length) acts.push({ who: "it", did: `moved from ${stagesOfDay[0].from} to ${stagesOfDay[stagesOfDay.length - 1].to}` });
    for (const event of events) {
        if (event.kind === "push") acts.push({ who: subject(event.by.name), did: `pushed ${plural(event.commits, "commit")}` });
        if (event.kind === "pr") acts.push({ who: subject(event.by.name), did: `opened ${event.draft ? "draft " : ""}PR #${event.number}` });
    }
    const moves = acts.reduce<{ who: string; did: string[] }[]>((groups, act) => {
        const last = groups[groups.length - 1];
        if (last?.who === act.who) last.did.push(act.did);
        else groups.push({ who: act.who, did: [act.did] });
        return groups;
    }, []);
    // Groups part with a semicolon, so a group's own "and" stays the only one.
    if (moves.length) sentences.push(`${capital(moves.map((group) => `${group.who} ${list(group.did)}`).join("; "))}.`);
    const checks = [lastOf(events, "mac"), lastOf(events, "github")].flatMap((check) => (check ? [checksPhrase(check)] : []));
    if (checks.length) sentences.push(`${capital(checks.join("; "))}.`);
    const waiting = events.find((event) => event.kind === "waiting");
    if (waiting)
        sentences.push(
            waiting.command
                ? `It waits on you since ${clock(waiting.t)} to allow \`${waiting.command}\` on ${waiting.host}.`
                : `It waits on you since ${clock(waiting.t)}: ${waiting.what.toLowerCase()}.`,
        );
    return sentences;
}

export default function Report({ feed, title, open, filter, setFilter }: FeedProps) {
    const { totals } = feed;
    const days = [...feed.days].reverse();
    const line = [
        `${plural(totals.turns, "turn")} in ${plural(totals.chats, "chat")}`,
        `${span(totals.agentSeconds)} of agent work`,
        totals.commits ? `${plural(totals.commits, "commit")}, +${totals.added} −${totals.removed}` : "no commit",
        `${tokens(totals.tokens)} tokens`,
        money(totals.cost),
    ];
    return (
        <div className="h-full overflow-y-auto">
            <div className="mx-auto max-w-[720px] px-6 pb-14 pt-6">
                <header data-demo="feed-header">
                    <h2 className="text-[20px] font-medium leading-tight" style={{ color: g.text }}>
                        {title}
                    </h2>
                    <div className="mt-3 flex flex-wrap items-center gap-x-2.5 gap-y-1.5">
                        <StageChip stage={totals.stage} />
                        <span className="text-[13px]" style={{ color: g.soft }}>
                            Next: <Inline text={totals.next} />
                        </span>
                    </div>
                    <p className="mt-3 text-[12.5px] leading-[1.6]" style={{ color: g.mute }}>
                        Started by <span style={{ color: g.text }}>{totals.startedBy.name}</span> {totals.startedBy.via} · {totals.startedAt} · {totals.age} ago
                    </p>
                    <p className="mt-0.5 text-[12.5px] tabular-nums leading-[1.6]" style={{ color: g.mute }}>
                        In all: {line.join(" · ")}
                    </p>
                </header>

                <div className="mt-5 flex flex-wrap items-center justify-between gap-2 border-y py-2" style={{ borderColor: g.line }}>
                    <span className="text-[12px]" style={{ color: g.faint }}>
                        Show in “What happened”
                    </span>
                    <FilterTabs filter={filter} setFilter={setFilter} />
                </div>

                {days.map((day) => (
                    <DayReport key={day.label} day={day} filter={filter} open={open} />
                ))}
            </div>
        </div>
    );
}

function DayReport({ day, filter, open }: { day: Day; filter: FilterId; open: FeedProps["open"] }) {
    const { sums, events } = day;
    const mac = lastOf(events, "mac");
    const github = lastOf(events, "github");
    const ran = sums.turns > 0 || sums.commits > 0 || mac !== null || github !== null;
    const models = [...new Set(events.flatMap((event) => (event.kind === "turn" ? [event.model] : [])))];
    const chats = new Set(events.flatMap((event) => (event.kind === "turn" ? [event.chatId] : []))).size;
    // A wait that is still open counts up to now, so the figure grows while the owner reads.
    const waited = events.reduce((total, event) => (event.kind === "waiting" ? total + (NOW - event.t) * 60 : total), 0);
    const shown = events.filter((event) => event.kind !== "waiting" && passes(event, filter));
    return (
        <article data-demo={`feed-day-${day.label.toLowerCase()}`} className="border-b pb-8 pt-7 last:border-b-0" style={{ borderColor: g.line }}>
            <h3 className="text-[15px] font-semibold" style={{ color: g.text }}>
                {day.label}
            </h3>
            <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                {dateOf(day.label)}
            </p>

            <p className="mt-4 text-[14px] leading-[1.7]" style={{ color: g.text }}>
                {story(day).map((sentence, index) => (
                    <span key={index}>
                        {index ? " " : null}
                        <Sentence text={sentence} />
                    </span>
                ))}
            </p>

            {ran ? (
                <dl className="mt-5 border-t text-[13px]" style={{ borderColor: g.line }}>
                    <Figure label="Agents worked" value={sums.agentSeconds ? span(sums.agentSeconds) : "—"} />
                    <Figure label="Turns" value={sums.turns ? `${sums.turns} in ${plural(chats, "chat")}` : "—"} />
                    <Figure label="Waited on you" value={waited ? span(waited) : "—"} tone={waited ? g.apricot : undefined} />
                    <Figure
                        label="Commits"
                        value={
                            sums.commits ? (
                                <>
                                    {sums.commits} <span style={{ color: g.green }}>+{sums.added}</span> <span style={{ color: g.red }}>−{sums.removed}</span>
                                </>
                            ) : (
                                "—"
                            )
                        }
                    />
                    <Figure label="Checks on the Mac" value={mac ? <CheckValue check={mac} /> : "None run"} />
                    <Figure label="Checks on GitHub" value={github ? <CheckValue check={github} /> : "None run"} />
                    <Figure label="Tokens" value={sums.tokens ? tokens(sums.tokens) : "—"} />
                    <Figure label="Cost" value={sums.cost ? money(sums.cost) : "—"} />
                    <Figure label="Models used" value={models.length ? models.join(", ") : "—"} />
                </dl>
            ) : null}

            <h4 className="mt-6 flex items-baseline gap-2 text-[13px] font-medium" style={{ color: g.text }}>
                What happened
                <span className="text-[12px] font-normal tabular-nums" style={{ color: g.faint }}>
                    {shown.length}
                </span>
            </h4>
            {shown.length ? (
                <ol className="mt-1.5">
                    {shown.map((event) => (
                        <EventRow key={event.id} event={event} open={open} />
                    ))}
                </ol>
            ) : (
                <p className="mt-1.5 text-[13px]" style={{ color: g.mute }}>
                    Nothing of this kind that day.
                </p>
            )}
        </article>
    );
}

/** A sentence of the report. A command in it never breaks across two lines, so it still reads as one thing to run. */
function Sentence({ text }: { text: string }) {
    return (
        <>
            {text.split(/(`[^`]+`)/).map((part, index) =>
                part.startsWith("`") ? (
                    <code key={index} className={`${mono} whitespace-nowrap rounded-[5px] px-[5px] py-px text-[12.5px]`} style={{ background: g.tint, color: g.text }}>
                        {part.slice(1, -1)}
                    </code>
                ) : (
                    <span key={index}>{part}</span>
                ),
            )}
        </>
    );
}

function Figure({ label, value, tone }: { label: string; value: React.ReactNode; tone?: string }) {
    return (
        <div className="flex min-h-9 items-center justify-between gap-4 border-b py-1.5" style={{ borderColor: g.line }}>
            <dt className="shrink-0" style={{ color: g.mute }}>
                {label}
            </dt>
            <dd className="min-w-0 text-right tabular-nums" style={{ color: tone ?? g.text }}>
                {value}
            </dd>
        </div>
    );
}

/** A check run in the table: its marks, how it ended, and the commit it ran on. */
function CheckValue({ check }: { check: CheckEvent }) {
    const { failed, running } = tally(check.items);
    return (
        <span className="inline-flex flex-wrap items-center justify-end gap-x-2 gap-y-0.5">
            <CheckMarks items={check.items} />
            <span style={{ color: failed ? g.red : running ? g.soft : g.green }}>{checkLine(check.items)}</span>
            <span style={{ color: g.faint }}>at {clock(check.t)}</span>
        </span>
    );
}

/** One line of the day's list: when, the mark, and the event's own words. A click opens its chat or tab. */
function EventRow({ event, open }: { event: FeedEvent; open: FeedProps["open"] }) {
    const target = targetOf(event);
    const { title, detail } = words(event);
    const body = (
        <>
            <time className="w-[62px] shrink-0 text-[12px] tabular-nums" style={{ color: g.faint }}>
                {clock(event.t)}
            </time>
            <span className="flex w-4 shrink-0 justify-center">
                <EventMark event={event} size={13} />
            </span>
            <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: g.text }}>
                {title}
            </span>
        </>
    );
    const className = "-mx-2 flex h-8 w-[calc(100%+1rem)] items-center gap-2.5 rounded-md px-2 text-left";
    return (
        <li>
            {target ? (
                <button type="button" title={detail} onClick={() => open(target)} className={`${className} transition-colors duration-150 hover:bg-[var(--tint)]`}>
                    {body}
                </button>
            ) : (
                <div title={detail} className={className}>
                    {body}
                </div>
            )}
        </li>
    );
}
