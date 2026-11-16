"use client";

// D: Board. One column per state, so where a job stands is where it sits: a glance says the line is long, the workers
// are busy, the failures pile up. Dead letters sit by the day they landed, Kafka messages by partition. A card opens
// in a sheet that slides over the board, so the board keeps its full width.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ChevronRight, X } from "lucide-react";
import { useCallback, useEffect, useRef, useState } from "react";
import { Button, IconButton, ProductionFrame, ease, floatShadow, fmt, g, mono, tagColor } from "../../kit";
import type { BullJob } from "../../data";
import { ConsumerBody, JobBody, JobHead, LetterBody, LetterHead, MessageBody, Share } from "./details";
import { Clock, ConnectionLine, Countdown, LagChart, QuietError, SendJob, SendLetter, StateMark, TryDots, foundNote, lagColorOf, lagSentence, messageSubject, queueSubtitle, readOnlyNote, refCount, stateColor, toneColor, triesSpeak, useQueues, type Queues } from "./parts";
import { ago, causes, counts, dlq, hasMore, jobPerson, jobStates, jobSubject, jobsOf, lagStory, lagging, letterDays, letterPerson, letterSubject, messageKey, oldestLeavesIn, partitionsOf, queue, queueMeta, queueRefs, refConnection, refName, type JobState } from "./logic";

const sheetWidth = 500;

export function VariantD({ state }: { state: string | null }) {
    const q = useQueues(state);
    const [consumerOpen, setConsumerOpen] = useState(false);
    const ref = q.view.ref;
    const open = q.view.open || consumerOpen;
    const board = useRef<HTMLDivElement>(null);
    // The board makes room for the sheet, and brings the open card beside it.
    useEffect(() => {
        if (open) board.current?.querySelector('[aria-current="true"]')?.scrollIntoView({ block: "nearest", inline: "nearest" });
    }, [open, q.view.jobId, q.view.letterId, q.view.messageKey]);
    return (
        <ProductionFrame on={q.production} className="@container rounded-[14px]">
            <div className="relative flex h-full min-h-0 flex-col overflow-hidden">
                <Tabs q={q} onPick={() => setConsumerOpen(false)} />
                <header className="flex shrink-0 items-baseline gap-4 px-5 pb-3 pt-1">
                    <p className="min-w-0 truncate text-[12.5px]" style={{ color: g.soft }}>
                        {ref.kind === "bull" ? foundNote : queueSubtitle(ref)}
                    </p>
                    <ConnectionLine connection={refConnection(ref)} className="ml-auto shrink-0" />
                </header>
                <div ref={board} className="flex min-h-0 flex-1 flex-col" style={{ "--room": open ? `${sheetWidth + 16}px` : "12px" } as React.CSSProperties}>
                    {ref.kind === "bull" ? <JobBoard q={q} /> : ref.kind === "sqs" ? <LetterBoard q={q} /> : <TopicBoard q={q} onConsumer={(group) => (q.openConsumer(group), setConsumerOpen(true))} />}
                </div>
                <Drawer q={q} consumerOpen={consumerOpen} onCloseConsumer={() => setConsumerOpen(false)} />
            </div>
        </ProductionFrame>
    );
}

// The queues, as tabs ---------------------------------------------------------------------------------------------------

function Tabs({ q, onPick }: { q: Queues; onPick: () => void }) {
    return (
        <nav aria-label="Queues" className="flex h-12 shrink-0 items-center gap-1 overflow-x-auto px-3 [scrollbar-width:none]">
            {queueRefs.map((ref) => {
                const on = refName(ref) === refName(q.view.ref);
                const count = refCount(ref);
                return (
                    <button
                        key={refName(ref)}
                        type="button"
                        aria-current={on ? "true" : undefined}
                        onClick={() => (q.selectRef(ref), onPick())}
                        title={`${refConnection(ref).name}, ${refConnection(ref).tag}`}
                        className={`flex h-8 shrink-0 items-center gap-2 rounded-lg px-3 text-[13px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                    >
                        <span aria-hidden className="size-[6px] rounded-full" style={{ background: tagColor[refConnection(ref).tag] }} />
                        <span className={`${mono} text-[12.5px]`} style={{ color: on ? g.text : g.soft }}>
                            {refName(ref)}
                        </span>
                        {count.tone !== "quiet" ? (
                            <span className="text-[12px] tabular-nums" style={{ color: toneColor[count.tone] }}>
                                {count.text}
                            </span>
                        ) : null}
                    </button>
                );
            })}
        </nav>
    );
}

// A column of the board ----------------------------------------------------------------------------------------------------

function Column({ title, fact, children, footer, label }: { title: React.ReactNode; fact: React.ReactNode; children: React.ReactNode; footer?: React.ReactNode; label: string }) {
    return (
        <section aria-label={label} className="flex min-h-0 min-w-[236px] flex-1 flex-col rounded-[12px]" style={{ background: "rgba(255,255,255,0.022)" }}>
            <header className="shrink-0 px-3.5 pb-2 pt-3">
                <h3 className="text-[13px] font-medium" style={{ color: g.text }}>
                    {title}
                </h3>
                <p className="mt-0.5 truncate text-[12px]" style={{ color: g.mute }}>
                    {fact}
                </p>
            </header>
            <div className="min-h-0 flex-1 space-y-1.5 overflow-y-auto px-2 pb-2 [scrollbar-width:thin]">
                {children}
                {footer}
            </div>
        </section>
    );
}

function Card({ on, onClick, children, label }: { on: boolean; onClick: () => void; children: React.ReactNode; label: string }) {
    return (
        <button
            type="button"
            aria-label={label}
            aria-current={on ? "true" : undefined}
            onClick={onClick}
            className="flex w-full flex-col gap-1 rounded-[10px] px-3 py-2.5 text-left transition-[background-color,box-shadow] duration-150 hover:bg-white/[0.065]"
            style={{ background: on ? "rgba(255,255,255,0.08)" : "rgba(255,255,255,0.04)", boxShadow: on ? "inset 0 0 0 1px rgba(255,255,255,0.18)" : undefined }}
        >
            {children}
        </button>
    );
}

function JobBoard({ q }: { q: Queues }) {
    const minute = queue.throughput[queue.throughput.length - 1];
    const fact: Record<JobState, React.ReactNode> = {
        waiting: `About ${Math.round(counts.waiting / minute)} min of work at ${minute} a minute`,
        active: `${counts.active} of ${queueMeta.concurrency} workers busy`,
        delayed: <NextRetry />,
        completed: `${minute} in the last minute`,
        failed: `${causes.length} causes, the last ${ago(jobsOf("failed")[0].addedAt)}`,
    };
    return (
        <div className="flex min-h-0 flex-1 gap-2 overflow-x-auto pb-3 pl-3 pr-[var(--room)] transition-[padding] duration-200 motion-reduce:transition-none [scroll-padding-right:var(--room)] [scrollbar-width:thin]">
            {jobStates.map((state) => (
                <JobColumn key={state} q={q} state={state} fact={fact[state]} />
            ))}
        </div>
    );
}

function NextRetry() {
    const soonest = [...jobsOf("delayed")].sort((a, b) => Date.parse(a.runAt ?? "") - Date.parse(b.runAt ?? ""))[0];
    return soonest?.runAt ? (
        <>
            The next runs <Countdown iso={soonest.runAt} />
        </>
    ) : null;
}

/** A column of jobs: every state shows at once, each with its own "Load more". */
function JobColumn({ q, state, fact }: { q: Queues; state: JobState; fact: React.ReactNode }) {
    const jobs = jobsOf(state, q.pages[state]);
    return (
        <Column
            label={`${state} jobs`}
            title={<StateMark state={state} count={counts[state]} />}
            fact={fact}
            footer={
                hasMore(state, jobs.length) ? (
                    <div className="flex items-center gap-2 px-1.5 pt-1.5 text-[12px]" style={{ color: g.mute }}>
                        <Button size="sm" tone="ghost" onClick={() => q.loadMore(state)}>
                            Load more
                        </Button>
                        <span className="tabular-nums">
                            {fmt.int(jobs.length)} of {fmt.int(counts[state])}
                        </span>
                    </div>
                ) : null
            }
        >
            {jobs.map((job) => (
                <JobCard key={job.id} job={job} on={q.view.open && q.view.jobId === job.id} onClick={() => (q.selectState(state), q.openJob(job.id))} />
            ))}
        </Column>
    );
}

function JobCard({ job, on, onClick }: { job: BullJob; on: boolean; onClick: () => void }) {
    const person = jobPerson(job);
    return (
        <Card on={on} onClick={onClick} label={`Job ${job.id}, ${jobSubject(job)}`}>
            <span className="flex w-full items-baseline gap-2">
                <span className="min-w-0 truncate text-[13px] font-medium" style={{ color: g.text }}>
                    {jobSubject(job)}
                </span>
                <span className={`${mono} ml-auto shrink-0 text-[11.5px]`} style={{ color: g.mute }}>
                    {job.id}
                </span>
            </span>
            <span className="truncate text-[12px]" style={{ color: g.mute }}>
                {person ?? `athlete ${String(job.data.athleteId)}`}
            </span>
            {job.state === "failed" ? (
                <span className="mt-0.5 line-clamp-2 text-[12px] leading-[17px]">
                    <QuietError error={job.error} className="whitespace-normal" />
                </span>
            ) : job.state === "active" ? (
                <span className="mt-1 flex items-center gap-2 text-[12px] tabular-nums" style={{ color: g.mute }}>
                    <span className="block h-1 flex-1 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.07)" }}>
                        <span className="block h-full rounded-full" style={{ width: `${job.progress ?? 0}%`, background: stateColor.active }} />
                    </span>
                    {job.progress ?? 0}%
                </span>
            ) : (
                <span className="mt-0.5 flex items-center gap-2 text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {triesSpeak(job) ? <TryDots job={job} size={6} /> : null}
                    {job.state === "delayed" && job.runAt ? (
                        <span>
                            runs <Countdown iso={job.runAt} />
                        </span>
                    ) : job.state === "completed" ? (
                        <span>took {fmt.ms(job.tookMs ?? 0)}</span>
                    ) : (
                        <span>
                            added <Clock iso={job.addedAt} />
                        </span>
                    )}
                </span>
            )}
        </Card>
    );
}

// The dead letters, by the day they landed ------------------------------------------------------------------------------------

function LetterBoard({ q }: { q: Queues }) {
    return (
        <>
            <div className="mx-5 mb-3 flex shrink-0 flex-wrap items-center gap-x-3 gap-y-1 text-[12.5px]" style={{ color: g.mute }}>
                <span>
                    <span className={mono} style={{ color: g.soft }}>
                        {dlq.source}
                    </span>{" "}
                    holds {dlq.sourceDepth[dlq.sourceDepth.length - 1]}
                </span>
                <span className="flex items-center gap-1">
                    after {dlq.maxReceiveCount} receives <ChevronRight size={13} aria-hidden style={{ color: g.faint }} />
                </span>
                <span style={{ color: g.text }}>{dlq.visible} dead letters</span>
                <span>
                    the oldest leaves in {oldestLeavesIn}. {readOnlyNote.sqs}
                </span>
            </div>
            <div className="flex min-h-0 flex-1 gap-2 overflow-x-auto pb-3 pl-3 pr-[var(--room)] transition-[padding] duration-200 motion-reduce:transition-none [scroll-padding-right:var(--room)] [scrollbar-width:thin]">
                {letterDays.map((day) => (
                    <Column key={day.label} label={day.label} title={day.label} fact={`${day.letters.length} dead ${day.letters.length === 1 ? "letter" : "letters"}`}>
                        {day.letters.map((letter) => (
                            <Card key={letter.id} on={q.view.open && q.view.letterId === letter.id} onClick={() => q.openLetter(letter.id)} label={`Dead letter ${letterSubject(letter)}`}>
                                <span className="flex w-full items-baseline gap-2">
                                    <span className="min-w-0 truncate text-[13px] font-medium" style={{ color: g.text }}>
                                        {letterSubject(letter)}
                                    </span>
                                    <Clock iso={letter.sentAt} className="ml-auto shrink-0 text-[11.5px]" />
                                </span>
                                <span className="truncate text-[12px]" style={{ color: g.mute }}>
                                    {letterPerson(letter) ?? `athlete ${letter.body.owner_id}`}
                                </span>
                                <span className="mt-0.5 text-[12px]">
                                    <QuietError error={letter.error} className="block" />
                                </span>
                            </Card>
                        ))}
                    </Column>
                ))}
            </div>
        </>
    );
}

// A topic: the lag on top, its partitions as columns -----------------------------------------------------------------------------

function TopicBoard({ q, onConsumer }: { q: Queues; onConsumer: (group: string) => void }) {
    const topic = q.topic;
    const slow = topic.consumers.find((consumer) => lagStory(consumer.lag).behind);
    const lags = slow ? partitionsOf(slow, topic) : [];
    const most = Math.max(1, ...lags.map((item) => item.lag));
    return (
        <>
            <div className="mx-3 mb-2 shrink-0 rounded-[12px] px-4 pb-2 pt-3" style={{ background: "rgba(255,255,255,0.022)" }}>
                <p className="mb-2 text-[12.5px]" style={{ color: g.soft }}>
                    {lagSentence(topic.consumers)} {topic.reader}
                </p>
                {topic.consumers.length ? <LagChart consumers={topic.consumers} height={170} onSelect={onConsumer} /> : null}
            </div>
            <div className="flex min-h-0 flex-1 gap-2 overflow-x-auto pb-3 pl-3 pr-[var(--room)] transition-[padding] duration-200 motion-reduce:transition-none [scroll-padding-right:var(--room)] [scrollbar-width:thin]">
                {Array.from({ length: topic.partitions }, (_, partition) => {
                    const messages = topic.messages.filter((message) => message.partition === partition);
                    const lag = lags.find((item) => item.partition === partition);
                    return (
                        <Column
                            key={partition}
                            label={`Partition ${partition}`}
                            title={`Partition ${partition}`}
                            fact={
                                slow && lag ? (
                                    <span className="block">
                                        <span className="mb-1 block">
                                            {fmt.int(lag.lag)} behind for {slow.group}
                                        </span>
                                        <Share value={lag.lag} max={most} color={lagColorOf(topic.consumers, slow.group)} />
                                    </span>
                                ) : messages.length ? (
                                    `Head at offset ${fmt.int(messages[0].offset + 1)}`
                                ) : (
                                    "No message in the last hour"
                                )
                            }
                        >
                            {messages.map((message) => (
                                <Card key={messageKey(message)} on={q.view.open && q.view.messageKey === messageKey(message)} onClick={() => q.openMessage(messageKey(message))} label={`Message at offset ${message.offset}`}>
                                    <span className="truncate text-[13px] font-medium" style={{ color: g.text }}>
                                        {messageSubject(message)}
                                    </span>
                                    <span className="flex items-baseline gap-2 text-[12px]" style={{ color: g.mute }}>
                                        <span className="tabular-nums">offset {fmt.int(message.offset)}</span>
                                        <Clock iso={message.at} seconds className="ml-auto" />
                                    </span>
                                </Card>
                            ))}
                        </Column>
                    );
                })}
            </div>
        </>
    );
}

// The sheet over the board --------------------------------------------------------------------------------------------------

function Drawer({ q, consumerOpen, onCloseConsumer }: { q: Queues; consumerOpen: boolean; onCloseConsumer: () => void }) {
    const reduced = useReducedMotion();
    const close = useCallback(() => {
        q.close();
        onCloseConsumer();
    }, [q, onCloseConsumer]);
    const open = q.view.open || consumerOpen;
    const ref = useRef<HTMLElement>(null);
    // A click outside closes the sheet, but not one in what it opened itself: the "View as" menu, the Production warning.
    useEffect(() => {
        if (!open) return;
        const inside = (target: EventTarget | null) => target instanceof Node && (ref.current?.contains(target) || (target instanceof Element && target.closest('[role="dialog"], [role="menu"]')));
        const onPointer = (event: PointerEvent) => {
            if (!inside(event.target)) close();
        };
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape" && !document.querySelector('[role="dialog"], [role="menu"]')) close();
        };
        window.addEventListener("pointerdown", onPointer, true);
        window.addEventListener("keydown", onKey);
        return () => {
            window.removeEventListener("pointerdown", onPointer, true);
            window.removeEventListener("keydown", onKey);
        };
    }, [open, close]);
    let head: React.ReactNode = null;
    let body: React.ReactNode = null;
    let key = "";
    if (q.view.ref.kind === "bull" && q.job && q.view.open) {
        key = q.job.id;
        head = <JobHead job={q.job} action={q.job.state === "failed" ? <SendJob job={q.job} tone="primary" /> : null} />;
        body = <JobBody job={q.job} />;
    } else if (q.view.ref.kind === "sqs" && q.letter && q.view.open) {
        key = q.letter.id;
        head = <LetterHead letter={q.letter} action={<SendLetter letter={q.letter} auto={q.autoSend} tone="primary" />} />;
        body = <LetterBody letter={q.letter} />;
    } else if (q.view.ref.kind === "kafka" && q.message && q.view.open) {
        key = messageKey(q.message);
        head = (
            <header>
                <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                    {messageSubject(q.message)}
                </h2>
                <p className={`mt-1 ${mono} text-[12px]`} style={{ color: g.mute }}>
                    {q.topic.name}, partition {q.message.partition}
                </p>
            </header>
        );
        body = <MessageBody message={q.message} />;
    } else if (q.view.ref.kind === "kafka" && q.consumer && consumerOpen) {
        key = q.consumer.group;
        body = <ConsumerBody consumer={q.consumer} topic={q.topic} send={lagging?.group === q.consumer.group} />;
    }
    return (
        <AnimatePresence>
            {body ? (
                <motion.aside
                    ref={ref}
                    key="drawer"
                    aria-label="Details"
                    initial={reduced ? false : { opacity: 0, x: 28 }}
                    animate={{ opacity: 1, x: 0 }}
                    exit={reduced ? { opacity: 0 } : { opacity: 0, x: 28 }}
                    transition={{ duration: 0.18, ease }}
                    className="absolute bottom-2 right-2 top-2 z-30 flex w-[min(var(--sheet),calc(100%-48px))] flex-col overflow-hidden rounded-[14px]"
                    style={{ background: g.raised, boxShadow: floatShadow, "--sheet": `${sheetWidth}px` } as React.CSSProperties}
                >
                    <div className="flex shrink-0 items-start gap-2 px-5 pb-4 pt-4">
                        <div key={key} className="min-w-0 flex-1">
                            {head}
                        </div>
                        <IconButton label="Close" icon={X} onClick={close} />
                    </div>
                    <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-6 [scrollbar-width:thin]">{body}</div>
                </motion.aside>
            ) : null}
        </AnimatePresence>
    );
}

