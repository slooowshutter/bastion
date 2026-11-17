"use client";

// The parts the five variants of Queues share: the state of the page, the marks of a job's state, a job's error,
// stack, data and tries, a message body with "View as", the lag chart, and the notes that say the page only reads.

import { ChevronDown, Inbox, Layers, Radio } from "lucide-react";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { useIde } from "../../../shared/ide-state";
import { Facts, MenuButton, MenuItem, MenuLabel, SendToAgent, TagMark, Source, fmt, g, hues, mono, say, sendToAgent, stroke, useCountdown, useDataNav } from "../../kit";
import { NOW, type AgentTag, type BullJob, type Connection } from "../../data";
import {
    ago,
    backoff,
    clock,
    counts,
    dlq,
    errorParts,
    framesOf,
    heroJob,
    hourMarks,
    jobStates,
    jobTag,
    jobsOf,
    kafkaConnection,
    lagStory,
    lagging,
    letterTag,
    letters,
    messageKey,
    minuteAt,
    queue,
    queueMeta,
    queueRefs,
    redisConnection,
    refConnection,
    refName,
    sqsConnection,
    stateWord,
    topicByName,
    topics,
    triesOf,
    utc,
    type Consumer,
    type JobState,
    type KafkaMessage,
    type Letter,
    type QueueRef,
} from "./logic";

// The state of the page ------------------------------------------------------------------------------------------

export type QueueView = {
    ref: QueueRef;
    jobState: JobState;
    jobId: string | null;
    letterId: string | null;
    messageKey: string | null;
    consumer: string | null;
    /** A detail is open: a page of its own in the reading view, a sheet on the board. */
    open: boolean;
};

export const pageStates = ["failed", "waiting", "active", "delayed", "completed", "sent", "sqs", "sqs-send", "kafka", "message"];

function firstView(state: string | null): QueueView {
    const base: QueueView = { ref: { kind: "bull" }, jobState: "failed", jobId: heroJob.id, letterId: null, messageKey: null, consumer: null, open: true };
    if (state === "waiting" || state === "active" || state === "delayed" || state === "completed") return { ...base, jobState: state, jobId: jobsOf(state)[0]?.id ?? null, open: false };
    if (state === "sqs" || state === "sqs-send") return { ...base, ref: { kind: "sqs" }, letterId: letters[0].id };
    const topic = topics[0];
    if (state === "kafka") return { ...base, ref: { kind: "kafka", topic: topic.name }, consumer: lagging?.group ?? null, open: false };
    if (state === "message") return { ...base, ref: { kind: "kafka", topic: topic.name }, consumer: lagging?.group ?? null, messageKey: messageKey(topic.messages[0]) };
    return base;
}

/** What the page shows and what is selected, opened in the state a screenshot asks for. */
export function useQueues(state: string | null) {
    const [view, setView] = useState<QueueView>(() => firstView(state));
    const [pages, setPages] = useState<Record<JobState, number>>({ waiting: 1, active: 1, delayed: 1, completed: 1, failed: 1 });
    const sent = useRef(false);
    useEffect(() => {
        if (state === "sent" && !sent.current) {
            sent.current = true;
            sendToAgent(jobTag(heroJob));
        }
    }, [state]);
    const jobs = useMemo(() => jobsOf(view.jobState, pages[view.jobState]), [view.jobState, pages]);
    const job = useMemo(() => (view.jobId ? jobs.find((item) => item.id === view.jobId) ?? jobStates.flatMap((s) => jobsOf(s, pages[s])).find((item) => item.id === view.jobId) ?? null : null), [view.jobId, jobs, pages]);
    const topic = view.ref.kind === "kafka" ? topicByName(view.ref.topic) : topics[0];
    const letter = letters.find((item) => item.id === view.letterId) ?? null;
    const message = topic.messages.find((item) => messageKey(item) === view.messageKey) ?? null;
    const consumer = topic.consumers.find((item) => item.group === view.consumer) ?? null;

    const selectRef = useCallback((ref: QueueRef) => {
        setView((current) => {
            if (ref.kind === "bull") return { ...current, ref, jobId: jobsOf(current.jobState)[0]?.id ?? null, open: false };
            if (ref.kind === "sqs") return { ...current, ref, letterId: letters[0].id, open: false };
            const next = topicByName(ref.topic);
            const slow = next.consumers.find((item) => lagStory(item.lag).behind) ?? next.consumers[0];
            return { ...current, ref, consumer: slow?.group ?? null, messageKey: null, open: false };
        });
    }, []);
    const selectState = useCallback((jobState: JobState) => setView((current) => ({ ...current, ref: { kind: "bull" }, jobState, jobId: jobsOf(jobState)[0]?.id ?? null, open: false })), []);
    const openJob = useCallback((id: string, open = true) => setView((current) => ({ ...current, jobId: id, open })), []);
    const openLetter = useCallback((id: string, open = true) => setView((current) => ({ ...current, letterId: id, open })), []);
    const openMessage = useCallback((key: string, open = true) => setView((current) => ({ ...current, messageKey: key, open })), []);
    const openConsumer = useCallback((group: string) => setView((current) => ({ ...current, consumer: group, messageKey: null })), []);
    const close = useCallback(() => setView((current) => ({ ...current, open: false })), []);
    const loadMore = useCallback((jobState: JobState) => setPages((current) => ({ ...current, [jobState]: current[jobState] + 1 })), []);

    return { view, jobs, job, topic, letter, message, consumer, pages, production: view.ref.kind === "sqs", autoSend: state === "sqs-send", selectRef, selectState, openJob, openLetter, openMessage, openConsumer, close, loadMore };
}
export type Queues = ReturnType<typeof useQueues>;

// Colors and marks ---------------------------------------------------------------------------------------------------

/** One color per state of a job, always shown with its word, never alone. */
export const stateColor: Record<JobState, string> = { waiting: g.soft, active: hues[0], delayed: hues[3], completed: hues[1], failed: g.red };
/** The text of an error: the kit's red, made a little lighter so it reads on the sheet. */
export const errorText = "#F1A79F";
/** The lag chart: the consumer that falls behind in apricot, the ones that keep up in two quiet hues. */
export const lagColors = [g.apricot, hues[0], hues[7]] as const;
export function lagColorOf(list: Consumer[], group: string): string {
    const consumer = list.find((item) => item.group === group);
    if (consumer && lagStory(consumer.lag).behind) return lagColors[0];
    const calm = list.filter((item) => !lagStory(item.lag).behind);
    return lagColors[1 + Math.min(1, Math.max(0, calm.findIndex((item) => item.group === group)))];
}

export function StateDot({ state, size = 7 }: { state: JobState; size?: number }) {
    return <span aria-hidden className={`inline-block shrink-0 rounded-full ${state === "active" ? "ide-pulse" : ""}`} style={{ width: size, height: size, background: stateColor[state] }} />;
}

/** A state as a dot and its word: "Failed". With `count`, the count follows in grey. */
export function StateMark({ state, count, className = "" }: { state: JobState; count?: number; className?: string }) {
    return (
        <span className={`inline-flex items-center gap-1.5 ${className}`}>
            <StateDot state={state} />
            <span>{stateWord[state]}</span>
            {count !== undefined ? (
                <span className="tabular-nums" style={{ color: g.mute }}>
                    {fmt.int(count)}
                </span>
            ) : null}
        </span>
    );
}

export const refIcon = (ref: QueueRef) => (ref.kind === "bull" ? Layers : ref.kind === "sqs" ? Inbox : Radio);

/** A time in Paris, with UTC on hover (12.2). */
export function Clock({ iso, seconds = false, className = "" }: { iso: string | number; seconds?: boolean; className?: string }) {
    return (
        <time dateTime={new Date(iso).toISOString()} title={utc(iso)} className={`tabular-nums ${className}`}>
            {clock(iso, seconds)}
        </time>
    );
}

/** "in 4 min 8 s", counting down live from the moment the page opened. */
export function Countdown({ iso }: { iso: string }) {
    const left = useCountdown((Date.parse(iso) - NOW) / 1000) ?? 0;
    const minutes = Math.floor(left / 60);
    const seconds = Math.floor(left % 60);
    return <span className="tabular-nums">{left < 1 ? "now" : minutes ? `in ${minutes} min ${seconds} s` : `in ${seconds} s`}</span>;
}

/** The connection a queue lives in: its tag and where it came from. */
export function ConnectionLine({ connection, className = "" }: { connection: Connection; className?: string }) {
    return (
        <span className={`inline-flex min-w-0 items-center gap-3 ${className}`}>
            <TagMark tag={connection.tag} size="sm" />
            <Source connection={connection} className="truncate" />
        </span>
    );
}

/** What the page reads from, and why it never takes anything away (12.6, 12.8.5). */
export const readOnlyNote: Record<QueueRef["kind"], string> = {
    bull: "Read only. Retrying or removing a job runs through the app's own BullMQ code.",
    sqs: "Peeked without removing: the dead letters stay in the queue for the app.",
    kafka: "Read with Pitwall's own consumer group, so the app's offsets never move.",
};
export const foundNote = `Found by itself in ${redisConnection.name}: the keys under ${queue.prefix}, ${queue.library}.`;

export function queueSubtitle(ref: QueueRef): string {
    if (ref.kind === "bull") return `${queue.library} queue in ${redisConnection.name}`;
    if (ref.kind === "sqs") return `Dead letters of ${dlq.source}, ${sqsConnection.product} in ${sqsConnection.server}`;
    const topic = topicByName(ref.topic);
    return `Topic on ${kafkaConnection.server}, ${topic.partitions} ${topic.partitions === 1 ? "partition" : "partitions"}, kept ${topic.retention}`;
}

/** A short count for a queue in a list: failed jobs, dead letters, or the lag of a topic. */
export function refCount(ref: QueueRef): { text: string; tone: "red" | "orange" | "quiet" } {
    if (ref.kind === "bull") return { text: `${counts.failed} failed`, tone: "red" };
    if (ref.kind === "sqs") return { text: `${dlq.visible} dead`, tone: "red" };
    const topic = topicByName(ref.topic);
    const slow = topic.consumers.find((item) => lagStory(item.lag).behind);
    return slow ? { text: `${fmt.compact(lagStory(slow.lag).now)} behind`, tone: "orange" } : { text: topic.messagesPerMinute ? `${topic.messagesPerMinute}/min` : "quiet", tone: "quiet" };
}
export const toneColor = { red: errorText, orange: g.apricot, quiet: g.mute } as const;

/** The queues of the workspace, grouped by their connection, for a menu. */
export function QueueMenu({ current, onPick }: { current: QueueRef; onPick: (ref: QueueRef) => void }) {
    const groups = [redisConnection, sqsConnection, kafkaConnection].map((connection) => ({ connection, refs: queueRefs.filter((ref) => refConnection(ref).id === connection.id) }));
    return (
        <>
            {groups.map(({ connection, refs }) => (
                <div key={connection.id}>
                    <MenuLabel>
                        <span className="flex items-center gap-2">
                            {connectionTitle(connection)}
                            <TagMark tag={connection.tag} size="sm" />
                        </span>
                    </MenuLabel>
                    {refs.map((ref) => {
                        const count = refCount(ref);
                        return (
                            <MenuItem key={refName(ref)} onClick={() => onPick(ref)} selected={refName(ref) === refName(current)} hint={<span style={{ color: toneColor[count.tone] }}>{count.text}</span>}>
                                <span className={mono}>{refName(ref)}</span>
                            </MenuItem>
                        );
                    })}
                </div>
            ))}
        </>
    );
}

/** A button with the queue's name that opens the menu of every queue. */
export function QueueSwitch({ q, className = "" }: { q: Queues; className?: string }) {
    const Icon = refIcon(q.view.ref);
    return (
        <MenuButton label="Switch queue" width={300} className={`h-8 px-2 ${className}`} menu={(close) => <QueueMenu current={q.view.ref} onPick={(ref) => (q.selectRef(ref), close())} />}>
            <Icon size={15} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            <span className={`${mono} text-[13px] font-medium`} style={{ color: g.text }}>
                {refName(q.view.ref)}
            </span>
            <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
        </MenuButton>
    );
}

// A job -----------------------------------------------------------------------------------------------------------

/** The error of a failed job: its class in grey, its message in red. */
export function ErrorMessage({ error, size = "md", className = "" }: { error: string; size?: "md" | "lg" | "sm"; className?: string }) {
    const { kind, message } = errorParts(error);
    return (
        <p className={`${mono} ${size === "lg" ? "text-[14.5px] leading-[1.55]" : size === "sm" ? "text-[12px] leading-[1.5]" : "text-[13px] leading-[1.55]"} break-words ${className}`}>
            <span style={{ color: g.mute }}>{kind}: </span>
            <span style={{ color: errorText }}>{message}</span>
        </p>
    );
}

/** The frames of a stack: the app's own code bright and opening in the editor, the libraries' in grey. */
export function StackView({ stack, dense = false, className = "" }: { stack: string[]; dense?: boolean; className?: string }) {
    const { openFile } = useIde();
    const nav = useDataNav();
    const frames = framesOf(stack);
    return (
        <ol className={`${mono} ${dense ? "text-[12px] leading-[20px]" : "text-[12.5px] leading-[22px]"} ${className}`} aria-label="Stack">
            {frames.map((frame, index) => {
                const body = (
                    <>
                        <span className="shrink-0" style={{ color: frame.ours ? g.text : g.mute }}>
                            {frame.fn}
                        </span>
                        <span className="min-w-0 truncate" style={{ color: frame.ours ? g.soft : g.faint }}>
                            {frame.path}:{frame.line}
                        </span>
                    </>
                );
                return (
                    <li key={frame.raw}>
                        {frame.ours ? (
                            <button
                                type="button"
                                title={`Open ${frame.path} at line ${frame.line}`}
                                onClick={() => {
                                    openFile(frame.path, frame.line);
                                    if (nav.standalone) say(`${frame.path} opens at line ${frame.line} in the workspace's editor`);
                                }}
                                className={`-mx-2 flex w-[calc(100%+16px)] items-baseline gap-2.5 rounded-md px-2 text-left transition-colors duration-150 hover:bg-[var(--tint)] ${index === 0 ? "" : ""}`}
                            >
                                {body}
                            </button>
                        ) : (
                            <div className="flex items-baseline gap-2.5">{body}</div>
                        )}
                    </li>
                );
            })}
        </ol>
    );
}

/** A JSON value, formatted and quietly colored: keys, strings, numbers, and true, false or null. */
export function JsonView({ value, className = "", dense = false }: { value: unknown; className?: string; dense?: boolean }) {
    const text = typeof value === "string" ? value : JSON.stringify(value, null, 2) ?? "";
    const parts = useMemo(() => {
        const out: { text: string; color: string }[] = [];
        const pattern = /("(?:\\.|[^"\\])*")(\s*:)?|\b(true|false|null)\b|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?|[{}[\],]/g;
        let last = 0;
        for (const match of text.matchAll(pattern)) {
            const at = match.index ?? 0;
            if (at > last) out.push({ text: text.slice(last, at), color: g.soft });
            if (match[1] && match[2]) {
                out.push({ text: match[1], color: g.soft });
                out.push({ text: match[2], color: g.faint });
            } else if (match[1]) out.push({ text: match[1], color: hues[1] });
            else if (match[3]) out.push({ text: match[0], color: hues[3] });
            else if (/[{}[\],]/.test(match[0])) out.push({ text: match[0], color: g.faint });
            else out.push({ text: match[0], color: hues[0] });
            last = at + match[0].length;
        }
        if (last < text.length) out.push({ text: text.slice(last), color: g.soft });
        return out;
    }, [text]);
    return (
        <pre className={`${mono} overflow-auto whitespace-pre-wrap break-words ${dense ? "text-[12px] leading-[19px]" : "text-[12.5px] leading-[21px]"} ${className}`}>
            {parts.map((part, index) => (
                <span key={index} style={{ color: part.color }}>
                    {part.text}
                </span>
            ))}
        </pre>
    );
}

type ViewAs = "json" | "text" | "hex";
const viewAsWord: Record<ViewAs, string> = { json: "JSON", text: "Text", hex: "Hex" };

function hexDump(text: string): string {
    const bytes = new TextEncoder().encode(text);
    const lines: string[] = [];
    for (let at = 0; at < Math.min(bytes.length, 256); at += 16) {
        const row = Array.from(bytes.slice(at, at + 16));
        const hex = row.map((byte) => byte.toString(16).padStart(2, "0")).join(" ");
        const ascii = row.map((byte) => (byte >= 32 && byte < 127 ? String.fromCharCode(byte) : ".")).join("");
        lines.push(`${at.toString(16).padStart(8, "0")}  ${hex.padEnd(47, " ")}  ${ascii}`);
    }
    return lines.join("\n");
}

/** A message body, decoded like a Redis value (12.6, "View as"): JSON formatted, the raw text, or its bytes in hex. */
export function BodyView({ value, title = "Body", dense = false, className = "" }: { value: unknown; title?: React.ReactNode; dense?: boolean; className?: string }) {
    const [as, setAs] = useState<ViewAs>("json");
    const raw = typeof value === "string" ? value : JSON.stringify(value);
    const bytes = new TextEncoder().encode(raw).length;
    return (
        <div className={className}>
            <div className="mb-1.5 flex items-center gap-2">
                <span className="text-[12.5px] font-medium" style={{ color: g.text }}>
                    {title}
                </span>
                <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {fmt.bytes(bytes)}
                </span>
                <MenuButton
                    label={`View as ${viewAsWord[as]}`}
                    align="right"
                    width={200}
                    className="ml-auto h-6 px-2 text-[12px]"
                    menu={(close) => (
                        <>
                            {(Object.keys(viewAsWord) as ViewAs[]).map((option) => (
                                <MenuItem key={option} selected={option === as} hint={option === "json" ? "Detected" : undefined} onClick={() => (setAs(option), close())}>
                                    {viewAsWord[option]}
                                </MenuItem>
                            ))}
                        </>
                    )}
                >
                    <span style={{ color: g.mute }}>View as</span>
                    <span style={{ color: g.text }}>{viewAsWord[as]}</span>
                    <ChevronDown size={12} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                </MenuButton>
            </div>
            <div className="rounded-[10px] px-3 py-2.5" style={{ background: "rgba(255,255,255,0.035)" }}>
                {as === "json" ? (
                    <JsonView value={value} dense={dense} />
                ) : (
                    <pre className={`${mono} overflow-auto ${as === "text" ? "whitespace-pre-wrap break-all" : "whitespace-pre"} ${dense ? "text-[12px] leading-[19px]" : "text-[12.5px] leading-[21px]"}`} style={{ color: g.soft }}>
                        {as === "text" ? raw : hexDump(raw)}
                        {as === "hex" && bytes > 256 ? `\n\nThe first 256 of ${fmt.int(bytes)} bytes.` : ""}
                    </pre>
                )}
            </div>
        </div>
    );
}

/** Key and value pairs: the headers of a Kafka message, the attributes of an SQS message. */
export function Pairs({ pairs, className = "" }: { pairs: Record<string, string>; className?: string }) {
    const entries = Object.entries(pairs);
    if (!entries.length)
        return (
            <p className={`text-[12.5px] ${className}`} style={{ color: g.mute }}>
                None
            </p>
        );
    // Long names (SQS's ApproximateFirstReceiveTimestamp) sit above their value, so neither is cut.
    const stacked = entries.some(([key]) => key.length > 18);
    return (
        <dl className={`${stacked ? "space-y-2" : "grid grid-cols-[minmax(0,auto)_minmax(0,1fr)] gap-x-4 gap-y-1"} ${mono} text-[12px] leading-[20px] ${className}`}>
            {entries.map(([key, value]) => (
                <div key={key} className={stacked ? "" : "contents"}>
                    <dt className="truncate" style={{ color: g.mute }}>
                        {key}
                    </dt>
                    <dd className="min-w-0 break-all" style={{ color: g.soft }}>
                        {value}
                    </dd>
                </div>
            ))}
        </dl>
    );
}

/** The error of a job in a list: quiet, so a list of failures is not a wall of red. */
export function QuietError({ error, className = "" }: { error: string; className?: string }) {
    const { kind, message } = errorParts(error);
    return (
        <span className={`${mono} min-w-0 truncate text-[12px] ${className}`} style={{ color: g.soft }}>
            <span style={{ color: g.mute }}>{kind}: </span>
            {message}
        </span>
    );
}

/** Tries are worth a mark in a list only when they say something: a retry waiting, a job done on a later try. */
export const triesSpeak = (job: BullJob) => job.state === "delayed" || (job.state === "completed" && job.attempts > 1);

/** A connection's name as a heading of its queues: "Upstash Redis", "Amazon SQS", "Redpanda". */
export const connectionTitle = (connection: Connection) => (connection.kind === "redis" ? connection.name : connection.product);

// Tries ------------------------------------------------------------------------------------------------------------

const tryColor = { failed: g.red, done: hues[1], running: hues[0], next: hues[3], left: "transparent" } as const;

/** How the tries of a job went, in words. */
export function triesWords(job: BullJob): string {
    const made = job.state === "waiting" ? 0 : job.attempts;
    if (job.state === "failed") return `Failed all ${job.maxAttempts} tries`;
    if (job.state === "delayed") return `Failed ${made} of ${job.maxAttempts} tries, waits to try again`;
    if (job.state === "active") return `Try ${made} of ${job.maxAttempts}, running`;
    if (job.state === "completed") return made === 1 ? "Done on the first try" : `Done on try ${made} of ${job.maxAttempts}`;
    return "Not tried yet";
}

/** The tries as a row of dots: red failed, green done, blue running, an open ring for the next one. */
export function TryDots({ job, size = 8 }: { job: BullJob; size?: number }) {
    return (
        <span role="img" aria-label={triesWords(job)} title={triesWords(job)} className="inline-flex items-center gap-[3px]">
            {triesOf(job).map((item) => (
                <span
                    key={item.n}
                    className={`rounded-full ${item.outcome === "running" ? "ide-pulse" : ""}`}
                    style={{ width: size, height: size, background: tryColor[item.outcome], boxShadow: item.outcome === "left" ? `inset 0 0 0 1.2px ${g.faint}` : item.outcome === "next" ? `inset 0 0 0 1.5px ${hues[3]}` : undefined, opacity: item.outcome === "next" ? 1 : undefined }}
                />
            ))}
        </span>
    );
}

/** The tries as rows: when each ran, how long, and how it ended, with the backoff between them. */
export function TryList({ job, dense = false }: { job: BullJob; dense?: boolean }) {
    const tries = triesOf(job).filter((item) => item.outcome !== "left");
    if (!tries.length)
        return (
            <p className="text-[12.5px]" style={{ color: g.mute }}>
                Not tried yet: it runs when one of the {queueMeta.concurrency} workers is free.
            </p>
        );
    return (
        <ol className={dense ? "space-y-0.5" : "space-y-1"}>
            {tries.map((item, index) => (
                <li key={item.n} className={`grid grid-cols-[14px_52px_86px_minmax(0,1fr)] items-center gap-x-2 ${dense ? "text-[12px] leading-[20px]" : "text-[12.5px] leading-[22px]"}`}>
                    <span className={`size-[7px] justify-self-center rounded-full ${item.outcome === "running" ? "ide-pulse" : ""}`} style={{ background: tryColor[item.outcome], boxShadow: item.outcome === "next" ? `inset 0 0 0 1.5px ${hues[3]}` : undefined }} />
                    <span style={{ color: g.text }}>Try {item.n}</span>
                    <Clock iso={item.at} seconds className="text-[12px]" />
                    <span className="truncate" style={{ color: g.mute }}>
                        {item.outcome === "failed" ? `failed after ${fmt.ms(item.ms)}` : item.outcome === "done" ? `done in ${fmt.ms(item.ms)}` : item.outcome === "running" ? `running, ${job.progress ?? 0} percent` : (
                            <>
                                runs <Countdown iso={new Date(item.at).toISOString()} />
                            </>
                        )}
                        {index < tries.length - 1 && item.outcome === "failed" ? `, then waited ${fmt.ms(backoff.delayMs * 2 ** (item.n - 1))}` : ""}
                    </span>
                </li>
            ))}
        </ol>
    );
}

/** The facts of a job, for a side panel. */
export function JobFacts({ job, labelWidth = 96 }: { job: BullJob; labelWidth?: number }) {
    const tries = triesOf(job);
    const last = [...tries].reverse().find((item) => item.outcome === "failed" || item.outcome === "done");
    const rows: [React.ReactNode, React.ReactNode][] = [
        ["Added", <span key="added">
            <Clock iso={job.addedAt} seconds /> <span style={{ color: g.mute }}>{ago(job.addedAt)}</span>
        </span>],
    ];
    if (job.state === "failed" && last) rows.push(["Failed at", <Clock key="failed" iso={last.at + last.ms} seconds />]);
    if (job.state === "completed" && last) rows.push(["Took", fmt.ms(job.tookMs ?? last.ms)]);
    if (job.state === "active") rows.push(["Progress", `${job.progress ?? 0} percent`]);
    if (job.state === "delayed" && job.runAt) rows.push(["Runs", <Countdown key="runs" iso={job.runAt} />]);
    rows.push(["Tries", `${job.state === "waiting" ? 0 : job.attempts} of ${job.maxAttempts}, backoff from ${fmt.ms(backoff.delayMs)}`]);
    rows.push(["Key", <span key="key" className={`${mono} text-[12px]`} style={{ color: g.soft }}>{`${queue.prefix}:${job.id}`}</span>]);
    return <Facts rows={rows} labelWidth={labelWidth} />;
}

/** Clicks the button inside on the first paint: the state that opens the Production warning for a screenshot. */
function AutoClick({ on, children }: { on: boolean; children: React.ReactNode }) {
    const ref = useRef<HTMLSpanElement>(null);
    useLayoutEffect(() => {
        if (on) ref.current?.querySelector("button")?.click();
    }, [on]);
    return (
        <span ref={ref} className="contents">
            {children}
        </span>
    );
}

/** "Send to agent" with any tag, and the Production warning when it applies. */
export function SendTag({ tag, production = false, auto = false, tone = "quiet", size = "sm" }: { tag: AgentTag; production?: boolean; auto?: boolean; tone?: "primary" | "quiet"; size?: "sm" | "md" }) {
    return (
        <AutoClick on={auto}>
            <SendToAgent tag={tag} production={production} tone={tone} size={size} />
        </AutoClick>
    );
}

/** "Send to agent" on a failed job: its error, its stack and its data go to the chat (12.6). */
export function SendJob({ job, tone = "quiet", size = "sm", children }: { job: BullJob; tone?: "primary" | "quiet"; size?: "sm" | "md"; children?: React.ReactNode }) {
    return (
        <SendToAgent tag={jobTag(job)} tone={tone} size={size}>
            {children}
        </SendToAgent>
    );
}

/** "Send to agent" on a dead letter. The queue is Production, so the warning comes first (12.4). */
export function SendLetter({ letter, auto = false, tone = "quiet", size = "sm", children }: { letter: Letter; auto?: boolean; tone?: "primary" | "quiet"; size?: "sm" | "md"; children?: React.ReactNode }) {
    return (
        <AutoClick on={auto}>
            <SendToAgent tag={letterTag(letter)} production tone={tone} size={size}>
                {children}
            </SendToAgent>
        </AutoClick>
    );
}

// Dead letters and messages ---------------------------------------------------------------------------------------------

export function LetterFacts({ letter, labelWidth = 96 }: { letter: Letter; labelWidth?: number }) {
    return (
        <Facts
            labelWidth={labelWidth}
            rows={[
                ["Message", <span key="id" className={`${mono} text-[12px] break-all`} style={{ color: g.soft }}>{letter.id}</span>],
                ["Sent", <span key="sent"><Clock iso={letter.sentAt} /> <span style={{ color: g.mute }}>{ago(letter.sentAt)}</span></span>],
                ["Received", `${letter.receiveCount} times of ${dlq.maxReceiveCount}, then moved here`],
            ]}
        />
    );
}

export function MessageFacts({ message, labelWidth = 96 }: { message: KafkaMessage; labelWidth?: number }) {
    return (
        <Facts
            labelWidth={labelWidth}
            rows={[
                ["Partition", <span key="p" className="tabular-nums">{message.partition}</span>],
                ["Offset", <span key="o" className="tabular-nums">{fmt.int(message.offset)}</span>],
                ["Time", <span key="t"><Clock iso={message.at} seconds /> <span style={{ color: g.mute }}>{ago(message.at)}</span></span>],
                ["Key", <span key="k" className={`${mono} text-[12px] break-all`} style={{ color: g.soft }}>{message.key}</span>],
            ]}
        />
    );
}

/** What a Kafka message is about, in a few words. */
export function messageSubject(message: KafkaMessage): string {
    const value = message.value;
    if (typeof value.kind === "string" && "activityId" in value) return `${value.kind}, activity ${String(value.activityId)}`;
    if ("rank" in value) return `rank ${String(value.rank)} in fight ${String(value.fightId).slice(0, 8)}`;
    if (typeof value.kind === "string") return `${value.kind} for ${String(value.to).slice(0, 8)}`;
    if ("subject" in value) return `${String(value.subject)}, version ${String(value.version)}`;
    return message.key;
}

// The lag chart --------------------------------------------------------------------------------------------------------

function useWidth<T extends HTMLElement>(): [React.RefObject<T | null>, number] {
    const ref = useRef<T>(null);
    const [width, setWidth] = useState(0);
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const observer = new ResizeObserver(() => setWidth(element.clientWidth));
        observer.observe(element);
        setWidth(element.clientWidth);
        return () => observer.disconnect();
    }, []);
    return [ref, width];
}

const niceStep = (max: number) => {
    const raw = max / 3;
    const power = 10 ** Math.floor(Math.log10(Math.max(1, raw)));
    return [1, 2, 2.5, 5, 10].map((m) => m * power).find((step) => step >= raw) ?? power * 10;
};

/**
 * The lag of each consumer of a topic, one line each over the last hour (12.8.5). The one that falls behind is apricot
 * and its onset is marked. Each line is named at its end; hover reads every line at that minute.
 */
export function LagChart({ consumers, height = 180, labels = true, axis = true, onset = true, selected, onSelect, title = "Lag", unit = "behind", color }: { consumers: Consumer[]; height?: number; labels?: boolean; axis?: boolean; onset?: boolean; selected?: string | null; onSelect?: (group: string) => void; title?: string; unit?: string; color?: string }) {
    const [ref, width] = useWidth<HTMLDivElement>();
    const [hover, setHover] = useState<number | null>(null);
    const length = consumers[0]?.lag.length ?? 60;
    const max = Math.max(1, ...consumers.flatMap((consumer) => consumer.lag));
    const step = niceStep(max);
    const top = Math.ceil(max / step) * step;
    const gutter = labels ? 150 : 8;
    const left = axis ? 44 : 4;
    const plot = Math.max(10, width - left - gutter);
    const bottom = axis ? 22 : 4;
    const inner = height - bottom - 8;
    const x = (i: number) => left + (i / (length - 1)) * plot;
    const y = (value: number) => 8 + inner - (value / top) * inner;
    const ordered = [...consumers].sort((a, b) => Number(lagStory(a.lag).behind) - Number(lagStory(b.lag).behind));
    const ends = consumers
        .map((consumer) => ({ consumer, y: y(consumer.lag[length - 1]) }))
        .sort((a, b) => a.y - b.y)
        .reduce<{ consumer: Consumer; y: number }[]>((placed, item) => [...placed, { ...item, y: placed.length ? Math.max(item.y, placed[placed.length - 1].y + 36) : Math.max(item.y, 16) }], []);
    const overflow = ends.length ? Math.max(0, ends[ends.length - 1].y - (height - bottom - 4)) : 0;
    const marks = hourMarks(length);
    const slow = consumers.find((consumer) => lagStory(consumer.lag).behind);
    const story = slow ? lagStory(slow.lag) : null;
    return (
        <div ref={ref} className="relative w-full select-none" style={{ height }}>
            {width > 0 ? (
                <svg
                    width={width}
                    height={height}
                    role="img"
                    aria-label={`${title} of ${consumers.map((consumer) => `${consumer.group}: ${fmt.int(consumer.lag[length - 1])}`).join(", ")}, over the last hour`}
                    onPointerMove={(event) => {
                        const box = event.currentTarget.getBoundingClientRect();
                        const at = Math.round(((event.clientX - box.left - left) / plot) * (length - 1));
                        setHover(at >= 0 && at < length ? at : null);
                    }}
                    onPointerLeave={() => setHover(null)}
                >
                    {axis
                        ? Array.from({ length: Math.round(top / step) + 1 }, (_, i) => i * step).map((tick) => (
                              <g key={tick}>
                                  <line x1={left} x2={left + plot} y1={y(tick)} y2={y(tick)} stroke="rgba(255,255,255,0.06)" strokeDasharray={tick ? "2 4" : undefined} />
                                  <text x={left - 8} y={y(tick) + 4} fontSize={11} textAnchor="end" fill={g.mute} className="tabular-nums">
                                      {tick >= 1000 ? `${tick / 1000}k` : tick}
                                  </text>
                              </g>
                          ))
                        : null}
                    {axis
                        ? marks.map((mark) => (
                              <text key={mark.index} x={x(mark.index)} y={height - 6} fontSize={11} fill={g.mute} textAnchor={mark.index === length - 1 ? "end" : "middle"}>
                                  {mark.label}
                              </text>
                          ))
                        : null}
                    {onset && story?.since !== null && story ? (
                        <g>
                            <line x1={x(story.since)} x2={x(story.since)} y1={8} y2={8 + inner} stroke={g.apricot} strokeOpacity={0.45} strokeDasharray="2 3" />
                            <text x={x(story.since) + 6} y={18} fontSize={11.5} fill={g.soft}>
                                Falls behind from {clock(minuteAt(story.since, length))}
                            </text>
                        </g>
                    ) : null}
                    {ordered.map((consumer) => {
                        const tint = color ?? lagColorOf(consumers, consumer.group);
                        const behind = lagStory(consumer.lag).behind || (color !== undefined && consumers.length === 1);
                        const dim = selected && selected !== consumer.group;
                        const path = consumer.lag.map((value, i) => `${i ? "L" : "M"}${x(i).toFixed(1)},${y(value).toFixed(1)}`).join(" ");
                        return (
                            <g key={consumer.group} opacity={dim ? 0.45 : 1} style={{ transition: "opacity 150ms" }}>
                                {behind ? <path d={`${path} L${x(length - 1)},${y(0)} L${x(0)},${y(0)} Z`} fill={tint} opacity={0.1} /> : null}
                                <path d={path} fill="none" stroke={tint} strokeWidth={behind ? 2 : 1.6} strokeLinejoin="round" strokeLinecap="round" />
                                <circle cx={x(length - 1)} cy={y(consumer.lag[length - 1])} r={3} fill={tint} stroke={g.sheet} strokeWidth={2} />
                            </g>
                        );
                    })}
                    {hover !== null ? (
                        <g>
                            <line x1={x(hover)} x2={x(hover)} y1={8} y2={8 + inner} stroke="rgba(255,255,255,0.22)" />
                            {consumers.map((consumer) => (
                                <circle key={consumer.group} cx={x(hover)} cy={y(consumer.lag[hover])} r={4} fill={color ?? lagColorOf(consumers, consumer.group)} stroke={g.sheet} strokeWidth={2} />
                            ))}
                        </g>
                    ) : null}
                </svg>
            ) : null}
            {labels && width > 0
                ? ends.map((end) => {
                      const tint = color ?? lagColorOf(consumers, end.consumer.group);
                      const on = selected === end.consumer.group;
                      return (
                          <button
                              key={end.consumer.group}
                              type="button"
                              disabled={!onSelect}
                              onClick={() => onSelect?.(end.consumer.group)}
                              aria-pressed={onSelect ? on : undefined}
                              className="absolute flex w-[138px] -translate-y-1/2 flex-col rounded-md px-1.5 py-0.5 text-left transition-colors duration-150 enabled:hover:bg-[var(--tint)]"
                              style={{ left: left + plot + 8, top: end.y - overflow, background: on ? "var(--press)" : undefined }}
                          >
                              <span className="flex items-center gap-1.5 text-[12px]" style={{ color: g.text }}>
                                  <span aria-hidden className="h-[2px] w-2.5 shrink-0 rounded-full" style={{ background: tint }} />
                                  <span className="truncate">{end.consumer.group}</span>
                              </span>
                              <span className="pl-4 text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                                  {fmt.int(end.consumer.lag[length - 1])} {unit}
                              </span>
                          </button>
                      );
                  })
                : null}
            {hover !== null ? (
                <div className="pointer-events-none absolute top-2 z-10 min-w-[176px] rounded-[10px] px-3 py-2 text-[12px]" style={{ left: Math.min(x(hover) + 12, width - 190), background: g.menu, boxShadow: "0 0 0 1px rgba(255,255,255,0.08), 0 12px 28px -12px rgba(8,8,6,0.9)" }}>
                    <div className="mb-1 tabular-nums" style={{ color: g.mute }}>
                        {clock(minuteAt(hover, length))}
                    </div>
                    {[...consumers]
                        .sort((a, b) => b.lag[hover] - a.lag[hover])
                        .map((consumer) => (
                            <div key={consumer.group} className="flex items-center gap-2 leading-[20px]">
                                <span aria-hidden className="size-[7px] rounded-full" style={{ background: color ?? lagColorOf(consumers, consumer.group) }} />
                                <span style={{ color: g.soft }}>{consumer.group}</span>
                                <span className="ml-auto pl-3 tabular-nums" style={{ color: g.text }}>
                                    {fmt.int(consumer.lag[hover])}
                                </span>
                            </div>
                        ))}
                </div>
            ) : null}
        </div>
    );
}

/** The story of a topic's consumers in one sentence. */
export function lagSentence(consumers: Consumer[]): string {
    const slow = consumers.find((consumer) => lagStory(consumer.lag).behind);
    if (!consumers.length) return "No consumer group reads this topic.";
    const others = consumers.length - (slow ? 1 : 0);
    if (!slow) return consumers.length === 1 ? `${consumers[0].group} keeps up.` : `All ${consumers.length} consumer groups keep up.`;
    const story = lagStory(slow.lag);
    return `${slow.group} is ${fmt.int(story.now)} messages behind and loses about ${fmt.int(story.perMinute)} more a minute since ${clock(minuteAt(story.since ?? 0, slow.lag.length))}.${others ? ` The ${others === 1 ? "other one keeps" : `other ${others} keep`} up.` : ""}`;
}

/** The facts of a consumer group. */
export function consumerWords(consumer: Consumer): string {
    const story = lagStory(consumer.lag);
    return story.behind ? `${fmt.int(story.now)} behind, growing` : `${fmt.int(story.now)} behind, keeps up`;
}
