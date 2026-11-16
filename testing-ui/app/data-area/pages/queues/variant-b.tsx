"use client";

// B: Reading. One calm column under a breadcrumb, no side panels. The queue is drawn as the flow of its states, the
// jobs of one state follow in roomy rows, and an opened job reads like a page: what broke, where, with what, how often.

import { ArrowLeft, ChevronDown, ChevronLeft, ChevronRight } from "lucide-react";
import { Button, IconButton, MenuButton, MenuItem, ProductionFrame, Section, fmt, g, mono, stroke } from "../../kit";
import type { BullJob } from "../../data";
import { BodyView, Clock, ConnectionLine, Countdown, ErrorMessage, JsonView, LagChart, Pairs, QueueMenu, QuietError, SendJob, SendLetter, StackView, StateDot, TryDots, TryList, triesSpeak, consumerWords, errorText, foundNote, lagColorOf, lagSentence, messageSubject, queueSubtitle, readOnlyNote, stateColor, triesWords, useQueues, type Queues } from "./parts";
import { Note, Well } from "./details";
import { ago, counts, dlq, hasMore, jobPerson, jobStates, jobSubject, lagStory, letterPerson, letterSubject, letters, messageKey, oldestLeavesIn, queue, queueMeta, refConnection, refName, stateWord, triesOf, type JobState } from "./logic";

export function VariantB({ state }: { state: string | null }) {
    const q = useQueues(state);
    return (
        <ProductionFrame on={q.production} className="rounded-[14px]">
            <div className="flex h-full min-h-0 flex-col">
                <Crumbs q={q} />
                <div className="min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                    <article className="mx-auto w-full max-w-[800px] px-8 pb-16 pt-6">
                        <Body q={q} />
                    </article>
                </div>
            </div>
        </ProductionFrame>
    );
}

// The breadcrumb ----------------------------------------------------------------------------------------------------------

function Crumbs({ q }: { q: Queues }) {
    const ref = q.view.ref;
    const crumb = "h-7 rounded-lg px-2 text-[13px] transition-colors duration-150 hover:bg-[var(--tint)]";
    const last: React.ReactNode[] = [];
    if (ref.kind === "bull") {
        last.push(
            <MenuButton
                key="state"
                label="Pick a state"
                className={`${crumb} ${q.view.open ? "" : "font-medium"}`}
                menu={(close) =>
                    jobStates.map((item) => (
                        <MenuItem key={item} selected={item === q.view.jobState} hint={fmt.int(counts[item])} onClick={() => (q.selectState(item), close())}>
                            <span className="inline-flex items-center gap-2">
                                <StateDot state={item} />
                                {stateWord[item]}
                            </span>
                        </MenuItem>
                    ))
                }
            >
                <span style={{ color: q.view.open ? g.soft : g.text }}>{stateWord[q.view.jobState]}</span>
                <ChevronDown size={12} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            </MenuButton>,
        );
        if (q.view.open && q.job) last.push(<span key="job" className={`${crumb} ${mono} flex items-center font-medium hover:bg-transparent`} style={{ color: g.text }} aria-current="page">{`Job ${q.job.id}`}</span>);
    }
    if (ref.kind === "sqs" && q.view.open && q.letter) last.push(<span key="letter" className={`${crumb} ${mono} flex items-center font-medium hover:bg-transparent`} style={{ color: g.text }} aria-current="page">{q.letter.id.slice(0, 8)}</span>);
    if (ref.kind === "kafka" && q.view.open && q.message) last.push(<span key="message" className={`${crumb} flex items-center font-medium hover:bg-transparent`} style={{ color: g.text }} aria-current="page">{`Partition ${q.message.partition}, offset ${fmt.int(q.message.offset)}`}</span>);
    const separator = <ChevronRight size={13} strokeWidth={stroke} className="shrink-0" style={{ color: g.faint }} aria-hidden />;
    return (
        <nav aria-label="Breadcrumb" className="flex h-12 shrink-0 items-center gap-1 px-4">
            <MenuButton label="Every queue" width={300} className={crumb} menu={(close) => <QueueMenu current={ref} onPick={(next) => (q.selectRef(next), close())} />}>
                <span style={{ color: g.soft }}>Queues</span>
                <ChevronDown size={12} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            </MenuButton>
            {separator}
            <button type="button" onClick={q.close} className={`${crumb} ${mono} text-[12.5px]`} style={{ color: q.view.open || ref.kind === "bull" ? g.soft : g.text }}>
                {refName(ref)}
            </button>
            {last.map((item, index) => (
                <span key={index} className="flex items-center gap-1">
                    {separator}
                    {item}
                </span>
            ))}
            <ConnectionLine connection={refConnection(ref)} className="ml-auto pl-4" />
        </nav>
    );
}

function Body({ q }: { q: Queues }) {
    const ref = q.view.ref;
    if (ref.kind === "bull") return q.view.open && q.job ? <JobPage q={q} job={q.job} /> : <QueuePage q={q} />;
    if (ref.kind === "sqs") return q.view.open && q.letter ? <LetterPage q={q} /> : <DeadLetters q={q} />;
    return q.view.open && q.message ? <MessagePage q={q} /> : <TopicPage q={q} />;
}

function Title({ children, sub }: { children: React.ReactNode; sub?: React.ReactNode }) {
    return (
        <header className="mb-7">
            <h2 className="text-[21px] font-semibold leading-[1.3] tracking-[-0.015em]" style={{ color: g.text }}>
                {children}
            </h2>
            {sub ? (
                <p className="mt-2 max-w-[66ch] text-[14px] leading-[1.6] [text-wrap:pretty]" style={{ color: g.soft }}>
                    {sub}
                </p>
            ) : null}
        </header>
    );
}

// The queue: its flow, then the jobs of one state ---------------------------------------------------------------------------

function QueuePage({ q }: { q: Queues }) {
    const state = q.view.jobState;
    const minute = queue.throughput[queue.throughput.length - 1];
    return (
        <>
            <Title sub={`${fmt.int(counts.waiting)} jobs wait, ${counts.active} run on the ${queueMeta.concurrency} workers, ${counts.delayed} wait to try again, and ${counts.failed} failed for good. ${foundNote}`}>
                <span className={mono}>{queue.name}</span>
            </Title>
            <Flow state={state} onPick={q.selectState} />
            <section className="mt-8">
                <div className="mb-1 flex items-baseline gap-3">
                    <h3 className="text-[13.5px] font-semibold" style={{ color: g.text }}>
                        Finished per minute
                    </h3>
                    <span className="ml-auto text-[12px] tabular-nums" style={{ color: g.mute }}>
                        {minute} in the last minute, {Math.round(queue.throughput.reduce((sum, value) => sum + value, 0) / 60)} on average this hour
                    </span>
                </div>
                <LagChart consumers={[{ group: "Finished", topic: queue.name, members: 0, lag: queue.throughput, state: "" }]} color={stateColor.completed} labels={false} onset={false} height={110} title="Jobs finished per minute" unit="finished" />
            </section>
            <section className="mt-9">
                <h3 className="mb-2 flex items-center gap-2 text-[13.5px] font-semibold" style={{ color: g.text }}>
                    <StateDot state={state} />
                    {stateWord[state]} jobs
                    <span className="font-normal tabular-nums" style={{ color: g.mute }}>
                        {fmt.int(counts[state])}
                    </span>
                </h3>
                <ul className="-mx-3">
                    {q.jobs.map((job) => (
                        <li key={job.id}>
                            <button type="button" onClick={() => q.openJob(job.id)} className="flex w-full items-start gap-4 rounded-[12px] px-3 py-3 text-left transition-colors duration-150 hover:bg-[var(--tint)]">
                                <span className="min-w-0 flex-1">
                                    <span className="flex items-baseline gap-2.5 text-[14px]">
                                        <span className="font-medium" style={{ color: g.text }}>
                                            {jobSubject(job)}
                                        </span>
                                        <span className="truncate text-[13px]" style={{ color: g.mute }}>
                                            {jobPerson(job) ?? `athlete ${String(job.data.athleteId)}`}
                                        </span>
                                    </span>
                                    {job.error ? <QuietError error={job.error} className="mt-1 block" /> : <span className="mt-1 block text-[12.5px]" style={{ color: g.mute }}>{`${job.name}, job ${job.id}`}</span>}
                                </span>
                                <span className="flex shrink-0 flex-col items-end gap-1.5 pt-0.5 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                    <JobWhen job={job} />
                                    {triesSpeak(job) ? <TryDots job={job} size={6} /> : null}
                                </span>
                            </button>
                        </li>
                    ))}
                </ul>
                {hasMore(state, q.jobs.length) ? (
                    <div className="mt-3 flex items-center gap-3 text-[12.5px]" style={{ color: g.mute }}>
                        <Button size="sm" onClick={() => q.loadMore(state)}>
                            Load more
                        </Button>
                        <span className="tabular-nums">
                            {fmt.int(q.jobs.length)} of {fmt.int(counts[state])}
                        </span>
                    </div>
                ) : null}
            </section>
        </>
    );
}

function JobWhen({ job }: { job: BullJob }) {
    if (job.state === "delayed" && job.runAt)
        return (
            <span>
                runs <Countdown iso={job.runAt} />
            </span>
        );
    if (job.state === "active") return <span>{job.progress ?? 0} percent done</span>;
    if (job.state === "completed") return <span>took {fmt.ms(job.tookMs ?? 0)}</span>;
    return <span title={new Date(job.addedAt).toISOString()}>{ago(job.addedAt)}</span>;
}

/** The states as a flow: jobs wait, run, then finish; a failed try waits as delayed and runs again, the fifth fails for good. */
function Flow({ state, onPick }: { state: JobState; onPick: (state: JobState) => void }) {
    const node = (item: JobState, className: string) => {
        const on = item === state;
        return (
            <button
                type="button"
                onClick={() => onPick(item)}
                aria-pressed={on}
                className={`flex flex-col items-start rounded-[12px] px-4 py-3 text-left transition-colors duration-150 ${on ? "" : "hover:bg-[var(--tint)]"} ${className}`}
                style={{ background: on ? "rgba(255,255,255,0.075)" : "rgba(255,255,255,0.03)", boxShadow: on ? `inset 0 0 0 1px ${stateColor[item]}55` : undefined }}
            >
                <span className="text-[22px] font-semibold leading-[1.15] tabular-nums tracking-[-0.02em]" style={{ color: g.text }}>
                    {fmt.int(counts[item])}
                </span>
                <span className="mt-1 flex items-center gap-1.5 text-[12.5px]" style={{ color: g.soft }}>
                    <StateDot state={item} />
                    {stateWord[item]}
                </span>
            </button>
        );
    };
    const line = "rgba(255,255,255,0.16)";
    const label = (text: string) => (
        <span className="mt-1.5 block text-[11.5px]" style={{ color: g.mute }}>
            {text}
        </span>
    );
    return (
        <div role="group" aria-label="States of the queue">
            <div className="grid grid-cols-[1fr_40px_1fr_40px_1fr] items-stretch">
                {node("waiting", "")}
                <Arrow />
                {node("active", "")}
                <Arrow />
                {node("completed", "")}
            </div>
            <div aria-hidden className="grid grid-cols-[1fr_40px_1fr_40px_1fr]">
                <span />
                <span />
                <span className="mx-auto h-3 w-px" style={{ background: line }} />
                <span />
                <span />
                <span className="ml-[50%] h-7 rounded-tl-[8px] border-l border-t" style={{ borderColor: line }}>
                    <span className="block pl-2.5 pt-1">{label("A try fails")}</span>
                </span>
                <span className="h-7 border-t" style={{ borderColor: line }} />
                <span className="h-7 border-t" style={{ borderColor: line }} />
                <span className="h-7 border-t" style={{ borderColor: line }} />
                <span className="mr-[50%] h-7 rounded-tr-[8px] border-r border-t text-right" style={{ borderColor: line }}>
                    <span className="block pr-2.5 pt-1">{label("The fifth fails")}</span>
                </span>
            </div>
            <div className="grid grid-cols-[1fr_40px_1fr_40px_1fr]">
                <div>
                    {node("delayed", "w-full")}
                    {label(`Waits ${fmt.ms(1000)}, then ${fmt.ms(2000)}, ${fmt.ms(4000)}, ${fmt.ms(8000)}, and joins the line again.`)}
                </div>
                <span />
                <span />
                <span />
                <div>
                    {node("failed", "w-full")}
                    {label("Stays until the app retries or removes it.")}
                </div>
            </div>
        </div>
    );
}

function Arrow() {
    return (
        <span aria-hidden className="flex items-center justify-center" style={{ color: g.faint }}>
            <ChevronRight size={16} strokeWidth={stroke} />
        </span>
    );
}

// A job, as a page ------------------------------------------------------------------------------------------------------------

function JobPage({ q, job }: { q: Queues; job: BullJob }) {
    const at = q.jobs.findIndex((item) => item.id === job.id);
    const tries = triesOf(job);
    const end = [...tries].reverse().find((item) => item.outcome === "failed" || item.outcome === "done");
    const person = jobPerson(job);
    const sentence =
        job.state === "failed" && end
            ? `Job ${job.id}${person ? ` for ${person}` : ""}, ${jobSubject(job)}. Added at ${new Date(job.addedAt).toLocaleTimeString("en-GB", { timeZone: "Europe/Paris" })}, failed for good at ${new Date(end.at + end.ms).toLocaleTimeString("en-GB", { timeZone: "Europe/Paris" })}.`
            : `Job ${job.id}${person ? ` for ${person}` : ""}, ${jobSubject(job)}. ${triesWords(job)}.`;
    return (
        <>
            <div className="mb-5 flex items-center gap-2">
                <Button tone="ghost" size="sm" icon={ArrowLeft} onClick={q.close} className="-ml-2.5">
                    {stateWord[job.state]} jobs
                </Button>
                <span className="ml-auto flex items-center gap-1">
                    <span className="mr-1 text-[12px] tabular-nums" style={{ color: g.mute }}>
                        {at + 1} of {fmt.int(counts[job.state])}
                    </span>
                    <IconButton label="Previous job" icon={ChevronLeft} onClick={() => at > 0 && q.openJob(q.jobs[at - 1].id)} />
                    <IconButton label="Next job" icon={ChevronRight} onClick={() => at < q.jobs.length - 1 && q.openJob(q.jobs[at + 1].id)} />
                </span>
            </div>
            <Title sub={sentence}>
                {job.name} {job.state === "failed" ? `failed after ${job.maxAttempts} tries` : job.state === "delayed" ? "waits to try again" : job.state === "active" ? "is running" : job.state === "completed" ? "is done" : "waits in line"}
            </Title>
            {job.state === "failed" ? (
                <div className="-mt-2 mb-9 flex items-center gap-3">
                    <SendJob job={job} tone="primary" size="md" />
                    <span className="text-[12.5px]" style={{ color: g.mute }}>
                        The agent gets the error, the stack and the data, and looks for the bug.
                    </span>
                </div>
            ) : null}
            <div className="space-y-9">
                {job.error ? (
                    <Section title="What went wrong">
                        <Well tone="error">
                            <ErrorMessage error={job.error} size="lg" />
                        </Well>
                        <StackView stack={job.stack} className="mt-4" />
                    </Section>
                ) : null}
                <Section title="The data it was given">
                    <Well>
                        <JsonView value={job.data} />
                    </Well>
                </Section>
                <Section title="Tries" aside={triesWords(job)}>
                    <TryList job={job} />
                </Section>
                <Note>
                    {readOnlyNote.bull} Its key is <span className={mono}>{`${queue.prefix}:${job.id}`}</span>.
                </Note>
            </div>
        </>
    );
}

// The dead letters ---------------------------------------------------------------------------------------------------------------

function DeadLetters({ q }: { q: Queues }) {
    return (
        <>
            <Title sub={`${dlq.visible} messages of ${dlq.source} failed ${dlq.maxReceiveCount} times each and landed here. The oldest came ${dlq.oldestAge} ago and leaves the queue in ${oldestLeavesIn}, when its ${dlq.retention} end. ${readOnlyNote.sqs}`}>
                <span className={mono}>{dlq.name}</span>
            </Title>
            <div className="mb-9 flex items-center gap-3 text-[13px]">
                <span className="rounded-[10px] px-3 py-2" style={{ background: "rgba(255,255,255,0.035)" }}>
                    <span className={mono}>{dlq.source}</span>
                    <span className="ml-2 tabular-nums" style={{ color: g.mute }}>
                        {dlq.sourceDepth[dlq.sourceDepth.length - 1]} waiting
                    </span>
                </span>
                <span className="text-[12.5px]" style={{ color: g.mute }}>
                    after {dlq.maxReceiveCount} receives
                </span>
                <ChevronRight size={15} strokeWidth={stroke} style={{ color: g.faint }} aria-hidden />
                <span className="rounded-[10px] px-3 py-2" style={{ background: "rgba(229,133,123,0.08)" }}>
                    <span className={mono}>{dlq.name}</span>
                    <span className="ml-2 tabular-nums" style={{ color: errorText }}>
                        {dlq.visible}
                    </span>
                </span>
            </div>
            <ul className="-mx-3">
                {letters.map((letter) => (
                    <li key={letter.id}>
                        <button type="button" onClick={() => q.openLetter(letter.id)} className="flex w-full items-start gap-4 rounded-[12px] px-3 py-3 text-left transition-colors duration-150 hover:bg-[var(--tint)]">
                            <span className="min-w-0 flex-1">
                                <span className="flex items-baseline gap-2.5 text-[14px]">
                                    <span className="font-medium" style={{ color: g.text }}>
                                        {letterSubject(letter)}
                                    </span>
                                    <span className="truncate text-[13px]" style={{ color: g.mute }}>
                                        {letterPerson(letter) ?? `athlete ${letter.body.owner_id}`}
                                    </span>
                                </span>
                                <QuietError error={letter.error} className="mt-1 block" />
                            </span>
                            <Clock iso={letter.sentAt} className="shrink-0 pt-0.5 text-[12.5px]" />
                        </button>
                    </li>
                ))}
            </ul>
        </>
    );
}

function LetterPage({ q }: { q: Queues }) {
    const letter = q.letter;
    if (!letter) return null;
    const person = letterPerson(letter);
    return (
        <>
            <Button tone="ghost" size="sm" icon={ArrowLeft} onClick={q.close} className="-ml-2.5 mb-5">
                Dead letters
            </Button>
            <Title sub={`A Strava webhook${person ? ` for ${person}` : ""}, sent ${ago(letter.sentAt)} and received ${letter.receiveCount} times without success. Its last error: ${letter.error}.`}>
                {letterSubject(letter)}
            </Title>
            <div className="-mt-2 mb-9 flex items-center gap-3">
                <SendLetter letter={letter} auto={q.autoSend} tone="primary" size="md" />
                <span className="text-[12.5px]" style={{ color: g.mute }}>
                    This queue is Production: you are asked first.
                </span>
            </div>
            <div className="space-y-9">
                <BodyView value={letter.body} />
                <Section title="Attributes">
                    <Pairs pairs={letter.attributes} />
                </Section>
                <Note>
                    <span className={mono}>{letter.id}</span>. {readOnlyNote.sqs}
                </Note>
            </div>
        </>
    );
}

// A topic -----------------------------------------------------------------------------------------------------------------------

function TopicPage({ q }: { q: Queues }) {
    const topic = q.topic;
    return (
        <>
            <Title sub={`${queueSubtitle(q.view.ref)}. ${lagSentence(topic.consumers)}`}>
                <span className={mono}>{topic.name}</span>
            </Title>
            {topic.consumers.length ? (
                <Section title="Lag of each consumer, last hour">
                    <LagChart consumers={topic.consumers} height={240} selected={q.view.consumer} onSelect={q.openConsumer} />
                    <ul className="mt-4 space-y-1">
                        {topic.consumers.map((consumer) => (
                            <li key={consumer.group} className="flex items-center gap-3 text-[13px]">
                                <span aria-hidden className="h-[2px] w-3 rounded-full" style={{ background: lagColorOf(topic.consumers, consumer.group) }} />
                                <span className={mono} style={{ color: g.text }}>
                                    {consumer.group}
                                </span>
                                <span style={{ color: g.mute }}>
                                    {consumer.members} {consumer.members === 1 ? "member" : "members"}
                                </span>
                                <span className="ml-auto tabular-nums" style={{ color: lagStory(consumer.lag).behind ? g.apricot : g.soft }}>
                                    {consumerWords(consumer)}
                                </span>
                            </li>
                        ))}
                    </ul>
                </Section>
            ) : (
                <Note>{topic.reader}.</Note>
            )}
            <Section title="Latest messages" aside={readOnlyNote.kafka} className="mt-10">
                <ul className="-mx-3">
                    {topic.messages.map((message) => (
                        <li key={messageKey(message)}>
                            <button type="button" onClick={() => q.openMessage(messageKey(message))} className="flex h-10 w-full items-center gap-4 rounded-[10px] px-3 text-left text-[13.5px] transition-colors duration-150 hover:bg-[var(--tint)]">
                                <span className="min-w-0 flex-1 truncate" style={{ color: g.text }}>
                                    {messageSubject(message)}
                                </span>
                                <span className={`${mono} text-[12px] tabular-nums`} style={{ color: g.mute }}>
                                    {message.partition}:{fmt.int(message.offset)}
                                </span>
                                <Clock iso={message.at} seconds className="w-[62px] text-right text-[12.5px]" />
                            </button>
                        </li>
                    ))}
                </ul>
            </Section>
        </>
    );
}

function MessagePage({ q }: { q: Queues }) {
    const message = q.message;
    if (!message) return null;
    return (
        <>
            <Button tone="ghost" size="sm" icon={ArrowLeft} onClick={q.close} className="-ml-2.5 mb-5">
                {q.topic.name}
            </Button>
            <Title sub={`Partition ${message.partition}, offset ${fmt.int(message.offset)}, written ${ago(message.at)}. The key is ${message.key}.`}>{messageSubject(message)}</Title>
            <div className="space-y-9">
                <Section title="Headers">
                    <Pairs pairs={message.headers} />
                </Section>
                <BodyView value={message.value} title="Value" />
                <Note>{readOnlyNote.kafka}</Note>
            </div>
        </>
    );
}
