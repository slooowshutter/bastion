"use client";

// C: Working grid. A dense grid of every job of a state, with the states as chips, a filter and the queue in a menu.
// Scrolling loads more. The open job splits the screen below in three columns, so error, data and tries read side by side.

import { X } from "lucide-react";
import { useMemo, useState } from "react";
import { Field, Grid, IconButton, ProductionFrame, Section, Segmented, fmt, g, mono, type GridColumn } from "../../kit";
import type { BullJob } from "../../data";
import { Note, Well } from "./details";
import {
    BodyView,
    Clock,
    ConnectionLine,
    Countdown,
    ErrorMessage,
    JobFacts,
    JsonView,
    LagChart,
    LetterFacts,
    MessageFacts,
    Pairs,
    QueueSwitch,
    QuietError,
    SendJob,
    SendLetter,
    StackView,
    StateDot,
    StateMark,
    TryDots,
    TryList,
    consumerWords,
    foundNote,
    lagColorOf,
    messageSubject,
    readOnlyNote,
    stateColor,
    triesWords,
    useQueues,
    type Queues,
} from "./parts";
import { counts, dlq, hasMore, jobPerson, jobStates, jobSubject, lagStory, letterPerson, letters, messageKey, oldestLeavesIn, refConnection, stateWord, type JobState, type KafkaMessage, type Letter } from "./logic";

export function VariantC({ state }: { state: string | null }) {
    const q = useQueues(state);
    const [filter, setFilter] = useState("");
    const ref = q.view.ref;
    return (
        <ProductionFrame on={q.production} className="@container rounded-[14px]">
            <div className="flex h-full min-h-0 flex-col">
                <div className="flex h-[52px] shrink-0 items-center gap-3 px-3">
                    <QueueSwitch q={q} />
                    {ref.kind === "bull" ? (
                        <Segmented<JobState>
                            label="State"
                            size="sm"
                            value={q.view.jobState}
                            onChange={(next) => q.selectState(next)}
                            options={jobStates.map((item) => ({
                                id: item,
                                label: (
                                    <span className="inline-flex items-center gap-1.5">
                                        <StateDot state={item} size={6} />
                                        {stateWord[item]}
                                        <span className="tabular-nums opacity-70 @max-[1000px]:hidden">{fmt.compact(counts[item])}</span>
                                    </span>
                                ),
                            }))}
                        />
                    ) : (
                        <span className="truncate text-[12.5px]" style={{ color: g.mute }}>
                            {ref.kind === "sqs" ? `${dlq.visible} dead letters, ${dlq.inFlight} in flight, the oldest ${dlq.oldestAge} old and leaving in ${oldestLeavesIn}` : `${q.topic.partitions} partitions, ${fmt.int(q.topic.messagesPerMinute)} messages a minute, ${fmt.bytes(q.topic.bytes)}, kept ${q.topic.retention}`}
                        </span>
                    )}
                    <Field placeholder={ref.kind === "bull" ? "Filter by id, activity, athlete or error" : ref.kind === "sqs" ? "Filter by activity, athlete or error" : "Filter by key or kind"} value={filter} onChange={(event) => setFilter(event.target.value)} className="ml-auto w-[280px] @max-[1100px]:w-[200px]" aria-label="Filter" />
                    <ConnectionLine connection={refConnection(ref)} className="shrink-0 @max-[1250px]:hidden" />
                </div>
                {ref.kind === "bull" ? (
                    <p className="-mt-1 mb-1.5 shrink-0 truncate px-4 text-[12px]" style={{ color: g.mute }}>
                        {foundNote} {readOnlyNote.bull}
                    </p>
                ) : null}
                {ref.kind === "kafka" ? <ConsumerStrip q={q} /> : null}
                <div className="flex min-h-0 flex-1 flex-col px-1.5">
                    {ref.kind === "bull" ? <JobGrid q={q} filter={filter} /> : ref.kind === "sqs" ? <LetterGrid q={q} filter={filter} /> : <MessageGrid q={q} filter={filter} />}
                </div>
                <Pane q={q} />
            </div>
        </ProductionFrame>
    );
}

const matches = (filter: string, ...values: (string | null | undefined)[]) => !filter || values.some((value) => value?.toLowerCase().includes(filter.toLowerCase()));

// The grids --------------------------------------------------------------------------------------------------------------

function JobGrid({ q, filter }: { q: Queues; filter: string }) {
    const state = q.view.jobState;
    const rows = useMemo(() => q.jobs.filter((job) => matches(filter, job.id, job.name, jobSubject(job), jobPerson(job), job.error)), [q.jobs, filter]);
    const columns: GridColumn<BullJob>[] = [
        { key: "id", label: "Job", width: 92, render: (job) => <span className={`${mono} text-[12px]`} style={{ color: g.soft }}>{job.id}</span> },
        { key: "state", label: "State", width: 110, render: (job) => <StateMark state={job.state} /> },
        { key: "name", label: "Name", width: 128, render: (job) => <span className={`${mono} text-[12px]`}>{job.name}</span> },
        { key: "subject", label: "What", width: 236, render: (job) => <span style={{ color: g.soft }}>{jobSubject(job)}</span> },
        { key: "athlete", label: "Athlete", width: 150, render: (job) => <span style={{ color: jobPerson(job) ? g.text : g.mute }}>{jobPerson(job) ?? String(job.data.athleteId)}</span> },
        { key: "added", label: "Added", width: 86, render: (job) => <Clock iso={job.addedAt} seconds /> },
    ];
    // Every failed job failed all its tries and no waiting one has run: the column only speaks for the other states.
    if (state === "delayed" || state === "completed" || state === "active") columns.push({ key: "tries", label: "Tries", width: 78, render: (job) => <TryDots job={job} size={6} /> });
    if (state === "active") columns.push({ key: "progress", label: "Progress", width: 130, render: (job) => <span className="flex w-full items-center gap-2"><span className="block h-1 flex-1 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.07)" }}><span className="block h-full rounded-full" style={{ width: `${job.progress ?? 0}%`, background: stateColor.active }} /></span><span className="w-8 text-right tabular-nums" style={{ color: g.mute }}>{job.progress ?? 0}%</span></span> });
    if (state === "delayed") columns.push({ key: "runs", label: "Runs", width: 120, render: (job) => (job.runAt ? <Countdown iso={job.runAt} /> : null) });
    if (state === "completed") columns.push({ key: "took", label: "Took", width: 90, align: "right", render: (job) => <span className="tabular-nums">{fmt.ms(job.tookMs ?? 0)}</span> });
    if (state === "failed") columns.push({ key: "error", label: "Error", width: 520, render: (job) => <QuietError error={job.error} /> });
    return (
        <Grid
            columns={columns}
            rows={rows}
            rowKey={(job) => job.id}
            selected={q.view.open ? q.view.jobId : null}
            onSelect={(id) => q.openJob(id)}
            density="dense"
            className="flex-1"
            onEndReached={!filter && hasMore(state, q.jobs.length) ? () => q.loadMore(state) : undefined}
            footer={<GridFoot shown={rows.length} total={filter ? rows.length : counts[state]} filtered={!!filter} more={!filter && hasMore(state, q.jobs.length)} />}
        />
    );
}

function GridFoot({ shown, total, filtered, more }: { shown: number; total: number; filtered: boolean; more: boolean }) {
    return (
        <div className="px-2.5 py-2.5 text-[12px] tabular-nums" style={{ color: g.mute }}>
            {filtered ? `${fmt.int(shown)} match in the jobs loaded` : more ? `${fmt.int(shown)} of ${fmt.int(total)} loaded, more on scroll` : `All ${fmt.int(total)}`}
        </div>
    );
}

function LetterGrid({ q, filter }: { q: Queues; filter: string }) {
    const rows = useMemo(() => letters.filter((letter) => matches(filter, letter.id, String(letter.body.object_id), letterPerson(letter), letter.error)), [filter]);
    const columns: GridColumn<Letter>[] = [
        { key: "sent", label: "Sent", width: 96, render: (letter) => <Clock iso={letter.sentAt} /> },
        { key: "id", label: "Message", width: 112, render: (letter) => <span className={`${mono} text-[12px]`} style={{ color: g.soft }} title={letter.id}>{letter.id.slice(0, 8)}</span> },
        { key: "aspect", label: "Aspect", width: 80, render: (letter) => <span className={`${mono} text-[12px]`}>{letter.body.aspect_type}</span> },
        { key: "object", label: "Activity", width: 128, render: (letter) => <span className="tabular-nums">{letter.body.object_id}</span> },
        { key: "owner", label: "Athlete", width: 160, render: (letter) => <span style={{ color: letterPerson(letter) ? g.text : g.mute }}>{letterPerson(letter) ?? String(letter.body.owner_id)}</span> },
        { key: "receives", label: "Receives", width: 84, align: "right", render: (letter) => <span className="tabular-nums">{letter.receiveCount}</span> },
        { key: "error", label: "Last error", width: 420, render: (letter) => <QuietError error={letter.error} /> },
    ];
    return <Grid columns={columns} rows={rows} rowKey={(letter) => letter.id} selected={q.view.open ? q.view.letterId : null} onSelect={(id) => q.openLetter(id)} density="dense" className="flex-1" footer={<GridFoot shown={rows.length} total={rows.length} filtered={!!filter} more={false} />} />;
}

function MessageGrid({ q, filter }: { q: Queues; filter: string }) {
    const rows = useMemo(() => q.topic.messages.filter((message) => matches(filter, message.key, messageSubject(message))), [q.topic, filter]);
    const columns: GridColumn<KafkaMessage>[] = [
        { key: "partition", label: "Partition", width: 84, align: "right", render: (message) => <span className="tabular-nums">{message.partition}</span> },
        { key: "offset", label: "Offset", width: 110, align: "right", render: (message) => <span className="tabular-nums" style={{ color: g.soft }}>{fmt.int(message.offset)}</span> },
        { key: "at", label: "Time", width: 92, render: (message) => <Clock iso={message.at} seconds /> },
        { key: "key", label: "Key", width: 290, render: (message) => <span className={`${mono} text-[12px]`} style={{ color: g.soft }}>{message.key}</span> },
        { key: "value", label: "Value", width: 320, render: (message) => <span>{messageSubject(message)}</span> },
        { key: "headers", label: "Headers", width: 90, align: "right", render: (message) => <span className="tabular-nums" style={{ color: g.mute }}>{Object.keys(message.headers).length}</span> },
    ];
    return <Grid columns={columns} rows={rows} rowKey={messageKey} selected={q.view.open ? q.view.messageKey : null} onSelect={(key) => q.openMessage(key)} density="dense" className="flex-1" footer={<GridFoot shown={rows.length} total={rows.length} filtered={!!filter} more={false} />} />;
}

/** The lag of each consumer of the topic, in a strip above its messages. */
function ConsumerStrip({ q }: { q: Queues }) {
    const topic = q.topic;
    if (!topic.consumers.length)
        return (
            <p className="mx-4 mb-2 text-[12.5px]" style={{ color: g.mute }}>
                No consumer group reads {topic.name}. {topic.reader}.
            </p>
        );
    return (
        <div className="mx-3 mb-2 flex shrink-0 gap-4 rounded-[12px] px-3 pb-2 pt-3" style={{ background: "rgba(255,255,255,0.025)" }}>
            <div className="min-w-0 flex-1">
                <LagChart consumers={topic.consumers} height={150} labels={false} selected={q.view.consumer} />
            </div>
            <div className="w-[300px] shrink-0 @max-[1000px]:w-[220px]">
                <p className="mb-1.5 px-2 text-[12.5px] font-medium" style={{ color: g.text }}>
                    Lag, last hour
                </p>
                {topic.consumers.map((consumer) => {
                    const on = consumer.group === q.view.consumer;
                    return (
                        <button key={consumer.group} type="button" onClick={() => q.openConsumer(consumer.group)} aria-pressed={on} className={`flex w-full flex-col rounded-lg px-2 py-1 text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                            <span className="flex items-center gap-2 text-[12.5px]">
                                <span aria-hidden className="h-[2px] w-2.5 rounded-full" style={{ background: lagColorOf(topic.consumers, consumer.group) }} />
                                <span className={mono} style={{ color: g.text }}>
                                    {consumer.group}
                                </span>
                            </span>
                            <span className="pl-[18px] text-[12px] tabular-nums" style={{ color: lagStory(consumer.lag).behind ? g.apricot : g.mute }}>
                                {consumerWords(consumer)}
                            </span>
                        </button>
                    );
                })}
            </div>
        </div>
    );
}

// The split below ---------------------------------------------------------------------------------------------------------

function Pane({ q }: { q: Queues }) {
    if (!q.view.open) return null;
    const head = (title: React.ReactNode, aside: React.ReactNode, action: React.ReactNode) => (
        <div className="flex h-11 shrink-0 items-center gap-3 px-4">
            <h2 className="min-w-0 truncate text-[13.5px] font-semibold" style={{ color: g.text }}>
                {title}
            </h2>
            <span className="min-w-0 truncate text-[12.5px]" style={{ color: g.mute }}>
                {aside}
            </span>
            <span className="ml-auto flex items-center gap-1.5">
                {action}
                <IconButton label="Close" icon={X} onClick={q.close} />
            </span>
        </div>
    );
    const columns = "grid min-h-0 flex-1 grid-cols-3 gap-5 overflow-hidden px-4 pb-4 @max-[1000px]:!grid-cols-1 @max-[1000px]:overflow-y-auto";
    const column = "min-h-0 overflow-y-auto pr-1 [scrollbar-width:thin] @max-[1000px]:overflow-visible";
    let content: React.ReactNode = null;
    if (q.view.ref.kind === "bull" && q.job) {
        const job = q.job;
        content = (
            <>
                {head(
                    <span className="flex items-center gap-2.5">
                        <span className={mono}>{job.name}</span>
                        <span className={`${mono} font-normal`} style={{ color: g.mute }}>
                            {job.id}
                        </span>
                        <StateMark state={job.state} className="text-[12.5px] font-normal" />
                    </span>,
                    jobSubject(job),
                    job.state === "failed" ? <SendJob job={job} /> : null,
                )}
                <div className={`${columns} ${job.error ? "" : "!grid-cols-2"}`}>
                    {job.error ? (
                        <div className={column}>
                            <Section title="Error">
                                <Well tone="error" className="py-2.5">
                                    <ErrorMessage error={job.error} size="sm" />
                                </Well>
                                <StackView stack={job.stack} dense className="mt-2.5" />
                            </Section>
                        </div>
                    ) : null}
                    <div className={column}>
                        <Section title="Data">
                            <Well className="py-2.5">
                                <JsonView value={job.data} dense />
                            </Well>
                        </Section>
                    </div>
                    <div className={`${column} space-y-5`}>
                        <Section title="Tries" aside={triesWords(job)}>
                            <TryList job={job} dense />
                        </Section>
                        <Section title="Details">
                            <JobFacts job={job} labelWidth={80} />
                        </Section>
                        {!job.error ? <Note>{readOnlyNote.bull}</Note> : null}
                    </div>
                </div>
            </>
        );
    } else if (q.view.ref.kind === "sqs" && q.letter) {
        const letter = q.letter;
        content = (
            <>
                {head(`Dead letter ${letter.id.slice(0, 8)}`, letterPerson(letter) ?? `athlete ${letter.body.owner_id}`, <SendLetter letter={letter} auto={q.autoSend} />)}
                <div className={columns}>
                    <div className={`${column} space-y-5`}>
                        <Section title="Last error">
                            <Well tone="error" className="py-2.5">
                                <ErrorMessage error={letter.error} size="sm" />
                            </Well>
                        </Section>
                        <Section title="Details">
                            <LetterFacts letter={letter} labelWidth={80} />
                        </Section>
                    </div>
                    <div className={column}>
                        <BodyView value={letter.body} dense />
                    </div>
                    <div className={`${column} space-y-4`}>
                        <Section title="Attributes">
                            <Pairs pairs={letter.attributes} />
                        </Section>
                        <Note>{readOnlyNote.sqs}</Note>
                    </div>
                </div>
            </>
        );
    } else if (q.view.ref.kind === "kafka" && q.message) {
        const message = q.message;
        content = (
            <>
                {head(messageSubject(message), `${q.topic.name}, partition ${message.partition}`, null)}
                <div className={columns}>
                    <div className={column}>
                        <Section title="Details">
                            <MessageFacts message={message} labelWidth={80} />
                        </Section>
                    </div>
                    <div className={column}>
                        <BodyView value={message.value} title="Value" dense />
                    </div>
                    <div className={`${column} space-y-4`}>
                        <Section title="Headers">
                            <Pairs pairs={message.headers} />
                        </Section>
                        <Note>{readOnlyNote.kafka}</Note>
                    </div>
                </div>
            </>
        );
    }
    if (!content) return null;
    return (
        <section aria-label="Details" className="mx-2 mb-2 flex h-[46%] min-h-[300px] shrink-0 flex-col overflow-hidden rounded-[12px]" style={{ background: "rgba(255,255,255,0.03)", boxShadow: "inset 0 1px 0 rgba(255,255,255,0.04)" }}>
            {content}
        </section>
    );
}
