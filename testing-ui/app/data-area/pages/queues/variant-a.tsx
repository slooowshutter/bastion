"use client";

// A: Three panes. Every queue of the workspace in a list on the left, grouped by its connection; the jobs of one state
// in the middle; the open job docked on the right. The look of a mail client: nothing floats, everything is in place.

import { Button, ProductionFrame, Section, Sparkline, TagMark, fmt, g, mono } from "../../kit";
import type { BullJob } from "../../data";
import { ConsumerBody, JobBody, JobHead, LetterBody, LetterHead, MessageBody, Note } from "./details";
import {
    Clock,
    ConnectionLine,
    Countdown,
    LagChart,
    QueueSwitch,
    SendJob,
    SendLetter,
    StateDot,
    QuietError,
    TryDots,
    connectionTitle,
    triesSpeak,
    foundNote,
    lagColorOf,
    lagSentence,
    messageSubject,
    queueSubtitle,
    readOnlyNote,
    refCount,
    refIcon,
    stateColor,
    toneColor,
    useQueues,
    consumerWords,
    type Queues,
} from "./parts";
import { counts, dlq, hasMore, lagStory, jobPerson, jobStates, jobSubject, kafkaConnection, letterPerson, letterSubject, letters, messageKey, oldestLeavesIn, queue, queueRefs, redisConnection, refConnection, refName, sqsConnection, stateWord, type QueueRef } from "./logic";

export function VariantA({ state }: { state: string | null }) {
    const q = useQueues(state);
    return (
        <ProductionFrame on={q.production} className="@container rounded-[14px]">
            <div className="flex h-full min-h-0">
                <Rail q={q} />
                <section aria-label="Queue" className="flex min-w-0 flex-1 flex-col">
                    <Head q={q} />
                    {q.view.ref.kind === "bull" ? <BullList q={q} /> : q.view.ref.kind === "sqs" ? <LetterList q={q} /> : <TopicView q={q} />}
                </section>
                <aside aria-label="Details" className="m-2 ml-0 flex w-[clamp(340px,34%,460px)] min-w-0 flex-col overflow-hidden rounded-[12px] @max-[900px]:w-[320px]" style={{ background: "rgba(255,255,255,0.028)" }}>
                    <Detail q={q} />
                </aside>
            </div>
        </ProductionFrame>
    );
}

// The list of queues ----------------------------------------------------------------------------------------------------

function Rail({ q }: { q: Queues }) {
    const groups = [redisConnection, sqsConnection, kafkaConnection].map((connection) => ({ connection, refs: queueRefs.filter((ref) => refConnection(ref).id === connection.id) }));
    return (
        <nav aria-label="Queues" className="flex w-[236px] shrink-0 flex-col overflow-y-auto px-2 pb-3 pt-3 @max-[1080px]:hidden">
            {groups.map(({ connection, refs }) => (
                <section key={connection.id} className="mb-4">
                    <div className="flex h-7 items-center gap-2 px-3 text-[12.5px]" style={{ color: g.mute }}>
                        <span className="truncate">{connectionTitle(connection)}</span>
                        <span className="ml-auto">
                            <TagMark tag={connection.tag} size="sm" />
                        </span>
                    </div>
                    {refs.map((ref) => (
                        <RailRow key={refName(ref)} ref_={ref} q={q} />
                    ))}
                </section>
            ))}
            <p className="mt-auto px-3 text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                Pitwall only reads. Nothing here takes a job or a message away from the app.
            </p>
        </nav>
    );
}

function RailRow({ ref_, q }: { ref_: QueueRef; q: Queues }) {
    const on = refName(ref_) === refName(q.view.ref);
    const Icon = refIcon(ref_);
    const count = refCount(ref_);
    return (
        <button
            type="button"
            onClick={() => q.selectRef(ref_)}
            aria-current={on ? "true" : undefined}
            className={`mt-0.5 flex w-full items-start gap-2.5 rounded-[10px] px-3 py-[7px] text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
        >
            <Icon size={14} strokeWidth={1.6} className="mt-[3px] shrink-0" style={{ color: on ? g.soft : g.mute }} aria-hidden />
            <span className="min-w-0 flex-1">
                <span className={`block truncate ${mono} text-[12.5px] leading-5`} style={{ color: on ? g.text : g.soft, fontWeight: on ? 500 : 400 }}>
                    {refName(ref_)}
                </span>
                <span className="block text-[12px] leading-[18px] tabular-nums" style={{ color: count.tone === "quiet" ? g.mute : toneColor[count.tone] }}>
                    {count.text}
                </span>
            </span>
        </button>
    );
}

// The head of the middle pane -----------------------------------------------------------------------------------------

function Head({ q }: { q: Queues }) {
    const ref = q.view.ref;
    const connection = refConnection(ref);
    return (
        <header className="flex shrink-0 items-start gap-4 px-5 pb-3 pt-4">
            <div className="min-w-0 flex-1">
                <div className="flex items-center gap-2">
                    <div className="hidden @max-[1080px]:block">
                        <QueueSwitch q={q} className="-ml-2" />
                    </div>
                    <h2 className={`${mono} text-[15px] font-semibold tracking-[-0.01em] @max-[1080px]:hidden`} style={{ color: g.text }}>
                        {refName(ref)}
                    </h2>
                </div>
                <p className="mt-1 truncate text-[12.5px]" style={{ color: g.soft }}>
                    {ref.kind === "bull" ? foundNote : queueSubtitle(ref)}
                </p>
                <ConnectionLine connection={connection} className="mt-1.5" />
            </div>
            {ref.kind === "bull" ? (
                <div className="flex shrink-0 flex-col items-end gap-1 pt-1">
                    <Sparkline values={queue.throughput} color={stateColor.completed} width={120} height={26} label="Jobs finished per minute, last hour" />
                    <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                        {queue.throughput[queue.throughput.length - 1]} finished a minute
                    </span>
                </div>
            ) : ref.kind === "sqs" ? (
                <div className="flex shrink-0 flex-col items-end gap-1 pt-1">
                    <Sparkline values={dlq.sourceDepth} color={g.soft} width={120} height={26} label={`Depth of ${dlq.source}, last hour`} />
                    <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                        {dlq.source} holds {dlq.sourceDepth[dlq.sourceDepth.length - 1]}
                    </span>
                </div>
            ) : null}
        </header>
    );
}

// BullMQ: the states and their jobs ------------------------------------------------------------------------------------

function BullList({ q }: { q: Queues }) {
    const state = q.view.jobState;
    return (
        <>
            <div role="tablist" aria-label="States" className="flex shrink-0 gap-1 overflow-x-auto px-4 pb-2 [scrollbar-width:none]">
                {jobStates.map((item) => {
                    const on = item === state;
                    return (
                        <button key={item} type="button" role="tab" aria-selected={on} onClick={() => q.selectState(item)} className={`flex h-8 shrink-0 items-center gap-2 rounded-lg px-3 text-[13px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`} style={{ color: on ? g.text : g.soft }}>
                            <StateDot state={item} />
                            {stateWord[item]}
                            <span className="tabular-nums" style={{ color: on ? g.soft : g.mute }}>
                                {fmt.int(counts[item])}
                            </span>
                        </button>
                    );
                })}
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3 [scrollbar-width:thin]">
                <ul>
                    {q.jobs.map((job) => (
                        <li key={job.id}>
                            <JobRow job={job} on={job.id === q.view.jobId} onClick={() => q.openJob(job.id)} />
                        </li>
                    ))}
                </ul>
                <More shown={q.jobs.length} total={counts[state]} more={hasMore(state, q.jobs.length)} onMore={() => q.loadMore(state)} />
            </div>
        </>
    );
}

function JobRow({ job, on, onClick }: { job: BullJob; on: boolean; onClick: () => void }) {
    const person = jobPerson(job);
    return (
        <button type="button" onClick={onClick} aria-current={on ? "true" : undefined} className={`flex w-full flex-col gap-0.5 rounded-[10px] px-3 py-2 text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
            <span className="flex w-full items-center gap-2.5 text-[13px]">
                <span className="shrink-0 font-medium" style={{ color: g.text }}>
                    {job.name}
                </span>
                <span className="min-w-0 truncate" style={{ color: g.soft }}>
                    {jobSubject(job)}
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-2 text-[12px] tabular-nums" style={{ color: g.mute }}>
                    <RowFact job={job} />
                </span>
            </span>
            <span className="flex w-full items-center gap-2.5 text-[12px]">
                <span className={`${mono} shrink-0`} style={{ color: g.mute }}>
                    {job.id}
                </span>
                {job.error ? (
                    <QuietError error={job.error} />
                ) : (
                    <span className="min-w-0 truncate" style={{ color: g.mute }}>
                        {person ?? `athlete ${String(job.data.athleteId)}`}
                    </span>
                )}
            </span>
        </button>
    );
}

function RowFact({ job }: { job: BullJob }) {
    if (job.state === "active")
        return (
            <>
                <span className="block h-1 w-14 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.07)" }}>
                    <span className="block h-full rounded-full" style={{ width: `${job.progress ?? 0}%`, background: stateColor.active }} />
                </span>
                {job.progress ?? 0}%
            </>
        );
    if (job.state === "delayed" && job.runAt)
        return (
            <>
                <TryDots job={job} size={6} />
                <Countdown iso={job.runAt} />
            </>
        );
    if (job.state === "completed")
        return (
            <>
                {triesSpeak(job) ? <TryDots job={job} size={6} /> : null}
                <span>{fmt.ms(job.tookMs ?? 0)}</span>
            </>
        );
    return <Clock iso={job.addedAt} />;
}

function More({ shown, total, more, onMore }: { shown: number; total: number; more: boolean; onMore: () => void }) {
    return (
        <div className="flex items-center gap-3 px-3 pb-1 pt-3 text-[12.5px]" style={{ color: g.mute }}>
            <span className="tabular-nums">
                {fmt.int(shown)} of {fmt.int(total)}
            </span>
            {more ? (
                <Button size="sm" tone="ghost" onClick={onMore}>
                    Load more
                </Button>
            ) : null}
        </div>
    );
}

// SQS: the dead letters ---------------------------------------------------------------------------------------------------

function LetterList({ q }: { q: Queues }) {
    return (
        <>
            <dl className="mx-5 mb-3 grid shrink-0 grid-cols-4 gap-4 rounded-[12px] px-4 py-3 @max-[1000px]:grid-cols-2" style={{ background: "rgba(255,255,255,0.028)" }}>
                {[
                    ["Dead letters", fmt.int(dlq.visible)],
                    ["In flight", fmt.int(dlq.inFlight)],
                    ["Oldest", `${dlq.oldestAge} ago`],
                    ["Leaves", `in ${oldestLeavesIn}`],
                ].map(([label, value]) => (
                    <div key={label}>
                        <dt className="text-[12px]" style={{ color: g.mute }}>
                            {label}
                        </dt>
                        <dd className="mt-0.5 text-[14px] font-medium tabular-nums" style={{ color: g.text }}>
                            {value}
                        </dd>
                    </div>
                ))}
            </dl>
            <p className="mx-5 mb-2 text-[12.5px]" style={{ color: g.mute }}>
                Each one was received {dlq.maxReceiveCount} times from {dlq.source} without success. {readOnlyNote.sqs}
            </p>
            <ul className="min-h-0 flex-1 overflow-y-auto px-2 pb-3 [scrollbar-width:thin]">
                {letters.map((letter) => {
                    const on = letter.id === q.view.letterId;
                    const person = letterPerson(letter);
                    return (
                        <li key={letter.id}>
                            <button type="button" onClick={() => q.openLetter(letter.id)} aria-current={on ? "true" : undefined} className={`flex w-full flex-col gap-0.5 rounded-[10px] px-3 py-2 text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                <span className="flex w-full items-center gap-2.5 text-[13px]">
                                    <span className="shrink-0 font-medium" style={{ color: g.text }}>
                                        {letterSubject(letter)}
                                    </span>
                                    <span className="min-w-0 truncate" style={{ color: g.mute }}>
                                        {person ?? `athlete ${letter.body.owner_id}`}
                                    </span>
                                    <Clock iso={letter.sentAt} className="ml-auto shrink-0 text-[12px]" />
                                </span>
                                <QuietError error={letter.error} />
                            </button>
                        </li>
                    );
                })}
            </ul>
        </>
    );
}

// Kafka: the lag of each consumer, then the messages ------------------------------------------------------------------------

function TopicView({ q }: { q: Queues }) {
    const topic = q.topic;
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-4 [scrollbar-width:thin]">
            <Section title="Lag of each consumer, last hour" aside={`${fmt.int(topic.messagesPerMinute)} messages a minute, ${fmt.bytes(topic.bytes)}`}>
                {topic.consumers.length ? (
                    <>
                        <p className="mb-3 text-[13px] leading-[1.55]" style={{ color: g.soft }}>
                            {lagSentence(topic.consumers)}
                        </p>
                        <LagChart consumers={topic.consumers} height={200} selected={q.view.consumer} onSelect={q.openConsumer} />
                        <ul className="mt-3">
                            {topic.consumers.map((consumer) => {
                                const on = consumer.group === q.view.consumer && !q.view.messageKey;
                                return (
                                    <li key={consumer.group}>
                                        <button type="button" onClick={() => q.openConsumer(consumer.group)} aria-current={on ? "true" : undefined} className={`flex h-9 w-full items-center gap-3 rounded-[10px] px-3 text-left text-[13px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                            <span aria-hidden className="h-[2px] w-3 shrink-0 rounded-full" style={{ background: lagColorOf(topic.consumers, consumer.group) }} />
                                            <span className={`${mono} text-[12.5px]`} style={{ color: g.text }}>
                                                {consumer.group}
                                            </span>
                                            <span className="text-[12px]" style={{ color: g.mute }}>
                                                {consumer.members} {consumer.members === 1 ? "member" : "members"}
                                            </span>
                                            <span className="ml-auto text-[12px] tabular-nums" style={{ color: g.soft }}>
                                                {consumerWords(consumer)}
                                            </span>
                                        </button>
                                    </li>
                                );
                            })}
                        </ul>
                    </>
                ) : (
                    <p className="text-[13px]" style={{ color: g.mute }}>
                        No consumer group reads this topic. {topic.reader}.
                    </p>
                )}
            </Section>
            <Section title="Latest messages" aside={readOnlyNote.kafka} className="mt-6">
                <ul>
                    {topic.messages.map((message) => {
                        const key = messageKey(message);
                        const on = key === q.view.messageKey;
                        return (
                            <li key={key}>
                                <button type="button" onClick={() => q.openMessage(key)} aria-current={on ? "true" : undefined} className={`-mx-3 flex h-9 w-[calc(100%+24px)] items-center gap-3 rounded-[10px] px-3 text-left text-[13px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                    <span className={`${mono} w-[108px] shrink-0 text-[12px] tabular-nums`} style={{ color: g.mute }}>
                                        {message.partition}:{fmt.int(message.offset)}
                                    </span>
                                    <span className="min-w-0 flex-1 truncate" style={{ color: g.text }}>
                                        {messageSubject(message)}
                                    </span>
                                    <Clock iso={message.at} seconds className="shrink-0 text-[12px]" />
                                </button>
                            </li>
                        );
                    })}
                </ul>
            </Section>
        </div>
    );
}

// The right pane -------------------------------------------------------------------------------------------------------------

function Detail({ q }: { q: Queues }) {
    const body = "min-h-0 flex-1 overflow-y-auto px-5 pb-5 pt-1 [scrollbar-width:thin]";
    if (q.view.ref.kind === "bull" && q.job)
        return (
            <>
                <JobHead job={q.job} className="shrink-0 px-5 pb-4 pt-4" action={q.job.state === "failed" ? <SendJob job={q.job} /> : null} />
                <div className={body}>
                    <JobBody job={q.job} dense />
                </div>
            </>
        );
    if (q.view.ref.kind === "sqs" && q.letter)
        return (
            <>
                <LetterHead letter={q.letter} className="shrink-0 px-5 pb-4 pt-4" action={<SendLetter letter={q.letter} auto={q.autoSend} />} />
                <div className={body}>
                    <LetterBody letter={q.letter} dense note={false} />
                </div>
            </>
        );
    if (q.view.ref.kind === "kafka" && q.message)
        return (
            <>
                <header className="shrink-0 px-5 pb-4 pt-4">
                    <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                        {messageSubject(q.message)}
                    </h2>
                    <p className={`mt-1 ${mono} text-[12px]`} style={{ color: g.mute }}>
                        {q.topic.name}, partition {q.message.partition}
                    </p>
                </header>
                <div className={body}>
                    <MessageBody message={q.message} dense note={false} />
                </div>
            </>
        );
    if (q.view.ref.kind === "kafka" && q.consumer)
        return (
            <div className={`${body} pt-4`}>
                <ConsumerBody consumer={q.consumer} topic={q.topic} send={lagStory(q.consumer.lag).behind} />
            </div>
        );
    return (
        <div className="flex flex-1 flex-col items-center justify-center px-8 text-center">
            <p className="text-[14px] font-medium" style={{ color: g.text }}>
                {q.view.ref.kind === "kafka" ? "Pick a message" : "Pick a job"}
            </p>
            <Note className="mt-1.5 max-w-[30ch]">{q.view.ref.kind === "kafka" ? "Its headers and its value open here." : "Its data and its tries open here."}</Note>
        </div>
    );
}

