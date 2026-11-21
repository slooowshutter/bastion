"use client";

// E: Triage. What is wrong comes first, across every queue of the workspace: the failed jobs grouped by their cause,
// the consumer that falls behind, the dead letters by their error, ranked. What works waits quietly below. The right
// side explains the problem picked and gives it to the agent in one click.

import { ChevronRight } from "lucide-react";
import { BarList, Bars, ProductionFrame, Section, Sparkline, TagMark, fmt, g, mono, stroke } from "../../kit";
import type { BullJob } from "../../data";
import { JobBody, MessageBody, Note, Well } from "./details";
import {
    Clock,
    Countdown,
    ErrorMessage,
    JsonView,
    LagChart,
    LetterFacts,
    BodyView,
    Pairs,
    QuietError,
    SendJob,
    SendTag,
    StackView,
    StateMark,
    TryList,
    consumerWords,
    errorText,
    foundNote,
    lagColorOf,
    lagSentence,
    messageSubject,
    queueSubtitle,
    readOnlyNote,
    stateColor,
    triesWords,
    useQueues,
    type Queues,
} from "./parts";
import {
    ago,
    causeOf,
    causeTag,
    causeTimeline,
    causes,
    consumerTag,
    counts,
    dlq,
    hasMore,
    jobPerson,
    jobStates,
    jobSubject,
    kafkaConnection,
    lagStory,
    lagging,
    letterGroupTag,
    letterGroups,
    letterPerson,
    letterSubject,
    messageKey,
    minuteAt,
    oldestLeavesIn,
    partitionsOf,
    queue,
    redisConnection,
    sqsConnection,
    topicByName,
    topics,
    type Cause,
    type JobState,
    type LetterGroup,
    type Topic,
} from "./logic";

type Problem = { id: string; kind: "cause"; cause: Cause } | { id: string; kind: "lag"; topic: Topic } | { id: string; kind: "letters"; group: LetterGroup };

/** The order of the triage: the bug the agent can fix, the lag that grows now, the dead letters of Production, then the rest. */
const problems: Problem[] = [
    { id: causes[0].id, kind: "cause", cause: causes[0] },
    ...(lagging ? [{ id: "lag", kind: "lag" as const, topic: topicByName(lagging.topic) }] : []),
    { id: letterGroups[0].id, kind: "letters", group: letterGroups[0] },
    ...causes.slice(1).map((cause): Problem => ({ id: cause.id, kind: "cause", cause })),
    ...letterGroups.slice(1).map((group): Problem => ({ id: group.id, kind: "letters", group })),
];

/** Which problem the view shows, if it shows one. */
function problemOf(q: Queues): Problem | null {
    const ref = q.view.ref;
    const job = q.job;
    const letter = q.letter;
    if (ref.kind === "bull" && q.view.jobState === "failed" && job && q.view.open) return problems.find((item) => item.kind === "cause" && item.cause === causeOf(job)) ?? null;
    if (ref.kind === "sqs" && letter) return problems.find((item) => item.kind === "letters" && item.group.letters.some((other) => other.id === letter.id)) ?? null;
    if (ref.kind === "kafka" && lagging && ref.topic === lagging.topic) return problems.find((item) => item.kind === "lag") ?? null;
    return null;
}

export function VariantE({ state }: { state: string | null }) {
    const q = useQueues(state);
    const current = problemOf(q);
    return (
        <ProductionFrame on={q.production} className="@container rounded-[14px]">
            <div className="flex h-full min-h-0">
                <nav aria-label="Problems and queues" className="w-[42%] min-w-[320px] max-w-[520px] shrink-0 overflow-y-auto px-3 pb-6 pt-5 [scrollbar-width:thin] @max-[900px]:min-w-[290px]">
                    <header className="mb-3 px-2">
                        <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                            Needs you
                        </h2>
                        <p className="mt-1 text-[12.5px]" style={{ color: g.mute }}>
                            {problems.length} problems in 3 queues, the most urgent first
                        </p>
                    </header>
                    <ul className="space-y-1">
                        {problems.map((problem) => (
                            <li key={problem.id}>
                                <ProblemRow problem={problem} on={current?.id === problem.id} q={q} />
                            </li>
                        ))}
                    </ul>
                    <Rest q={q} />
                </nav>
                <section aria-label="Details" className="m-2 ml-0 min-w-0 flex-1 overflow-y-auto rounded-[12px] px-6 pb-8 pt-5 [scrollbar-width:thin] @max-[900px]:px-4" style={{ background: "rgba(255,255,255,0.028)" }}>
                    {current?.kind === "cause" && q.job ? <CausePanel cause={current.cause} q={q} /> : current?.kind === "letters" ? <LettersPanel group={current.group} q={q} /> : q.view.ref.kind === "kafka" ? <TopicPanel q={q} /> : <StatePanel q={q} />}
                </section>
            </div>
        </ProductionFrame>
    );
}

// The left side ----------------------------------------------------------------------------------------------------------

function ProblemRow({ problem, on, q }: { problem: Problem; on: boolean; q: Queues }) {
    const pick = () => {
        if (problem.kind === "cause") {
            q.selectState("failed");
            q.openJob(problem.cause.jobs[0].id);
        } else if (problem.kind === "lag") q.selectRef({ kind: "kafka", topic: problem.topic.name });
        else {
            q.selectRef({ kind: "sqs" });
            q.openLetter(problem.group.letters[0].id);
        }
    };
    const where = problem.kind === "cause" ? { name: queue.name, tag: redisConnection.tag } : problem.kind === "lag" ? { name: problem.topic.name, tag: kafkaConnection.tag } : { name: dlq.name, tag: sqsConnection.tag };
    const title = problem.kind === "cause" ? problem.cause.title : problem.kind === "lag" ? `${lagging?.group} falls behind` : problem.group.title;
    const count = problem.kind === "cause" ? `${problem.cause.jobs.length} jobs` : problem.kind === "lag" && lagging ? `${fmt.int(lagStory(lagging.lag).now)} behind` : problem.kind === "letters" ? `${problem.group.letters.length} dead letters` : "";
    const when = problem.kind === "cause" ? `last ${ago(problem.cause.last)}` : problem.kind === "lag" && lagging ? `since ${new Date(minuteAt(lagStory(lagging.lag).since ?? 0)).toLocaleTimeString("en-GB", { timeZone: "Europe/Paris", hour: "2-digit", minute: "2-digit" })}` : problem.kind === "letters" ? `last ${ago(problem.group.letters[0].sentAt)}` : "";
    const mark = problem.kind === "lag" ? g.apricot : g.red;
    return (
        <button type="button" onClick={pick} aria-current={on ? "true" : undefined} className={`flex w-full items-start gap-3 rounded-[12px] px-3 py-2.5 text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
            <span aria-hidden className="mt-[7px] size-[7px] shrink-0 rounded-full" style={{ background: mark }} />
            <span className="min-w-0 flex-1">
                <span className="block truncate text-[13.5px] font-medium" style={{ color: g.text }}>
                    {title}
                </span>
                <span className="mt-0.5 flex items-center gap-2 text-[12px]" style={{ color: g.mute }}>
                    <span className={`${mono} truncate`} style={{ color: g.soft }}>
                        {where.name}
                    </span>
                    <TagMark tag={where.tag} size="sm" />
                </span>
            </span>
            <span className="flex shrink-0 flex-col items-end gap-1 pt-0.5">
                <span className="text-[12.5px] tabular-nums" style={{ color: g.text }}>
                    {count}
                </span>
                <span className="text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                    {when}
                </span>
            </span>
        </button>
    );
}

/** What works, quietly: the states of the queue, the dead letters, the topics. */
function Rest({ q }: { q: Queues }) {
    const row = (on: boolean) => `flex w-full items-center gap-2.5 rounded-[10px] px-2 py-1.5 text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`;
    return (
        <div className="mt-8 px-1">
            <h3 className="mb-2 px-2 text-[13px] font-semibold" style={{ color: g.text }}>
                Every queue
            </h3>
            <div className="mb-4">
                <p className="flex items-center gap-2 px-2 pb-1 text-[12.5px]" style={{ color: g.mute }}>
                    <span className={mono} style={{ color: g.soft }}>
                        {queue.name}
                    </span>
                    <span className="truncate">{queue.library}, found in {redisConnection.name}</span>
                    <span className="ml-auto">
                        <TagMark tag={redisConnection.tag} size="sm" />
                    </span>
                </p>
                <div className="grid grid-cols-2 gap-x-1">
                    {jobStates.map((state) => {
                        const on = q.view.ref.kind === "bull" && q.view.jobState === state && (state !== "failed" || !q.view.open);
                        return (
                            <button key={state} type="button" onClick={() => q.selectState(state)} aria-current={on ? "true" : undefined} className={`${row(on)} text-[12.5px]`} style={{ color: g.soft }}>
                                <StateMark state={state} />
                                <span className="ml-auto tabular-nums" style={{ color: g.mute }}>
                                    {fmt.int(counts[state])}
                                </span>
                            </button>
                        );
                    })}
                </div>
            </div>
            <div className="mb-4">
                <p className="flex items-center gap-2 px-2 pb-1 text-[12.5px]" style={{ color: g.mute }}>
                    {sqsConnection.product}
                    <span className="ml-auto">
                        <TagMark tag={sqsConnection.tag} size="sm" />
                    </span>
                </p>
                <button type="button" onClick={() => q.selectRef({ kind: "sqs" })} className={`${row(false)} text-[12.5px]`}>
                    <span className={mono} style={{ color: g.soft }}>
                        {dlq.name}
                    </span>
                    <span className="ml-auto tabular-nums" style={{ color: g.mute }}>
                        {dlq.visible} waiting, the oldest leaves in {oldestLeavesIn}
                    </span>
                </button>
            </div>
            <div>
                <p className="flex items-center gap-2 px-2 pb-1 text-[12.5px]" style={{ color: g.mute }}>
                    {kafkaConnection.product}
                    <span className="ml-auto">
                        <TagMark tag={kafkaConnection.tag} size="sm" />
                    </span>
                </p>
                {topics.map((topic) => {
                    const on = q.view.ref.kind === "kafka" && q.view.ref.topic === topic.name && topic.name !== lagging?.topic;
                    return (
                        <button key={topic.name} type="button" onClick={() => q.selectRef({ kind: "kafka", topic: topic.name })} aria-current={on ? "true" : undefined} className={`${row(on)} text-[12.5px]`}>
                            <span className={mono} style={{ color: g.soft }}>
                                {topic.name}
                            </span>
                            {topic.consumers.some((consumer) => lagStory(consumer.lag).behind) ? <Sparkline values={topic.consumers.reduce<number[]>((sum, consumer) => consumer.lag.map((value, i) => value + (sum[i] ?? 0)), [])} color={g.apricot} width={56} height={16} label={`Lag of ${topic.name}, last hour`} /> : null}
                            <span className="ml-auto tabular-nums" style={{ color: g.mute }}>
                                {topic.messagesPerMinute ? `${fmt.int(topic.messagesPerMinute)} a minute` : "no traffic"}
                            </span>
                        </button>
                    );
                })}
            </div>
        </div>
    );
}

// The right side ---------------------------------------------------------------------------------------------------------

function PanelHead({ title, sub, action }: { title: React.ReactNode; sub: React.ReactNode; action?: React.ReactNode }) {
    return (
        <header className="mb-6">
            <div className="flex items-start gap-4">
                <h2 className="min-w-0 flex-1 text-[17px] font-semibold leading-[1.35] tracking-[-0.012em]" style={{ color: g.text }}>
                    {title}
                </h2>
                {action}
            </div>
            <p className="mt-1.5 max-w-[68ch] text-[13px] leading-[1.6]" style={{ color: g.soft }}>
                {sub}
            </p>
        </header>
    );
}

function CausePanel({ cause, q }: { cause: Cause; q: Queues }) {
    const job = q.job;
    if (!job) return null;
    const timeline = causeTimeline(cause);
    return (
        <>
            <PanelHead
                title={cause.title}
                sub={`${cause.jobs.length} jobs of ${queue.name} failed all 5 tries with this error in the last hour, the last ${ago(cause.last)}. The agent gets the error, one stack and the data of each job.`}
                action={<SendTag tag={causeTag(cause)} tone="primary" />}
            />
            <div className="space-y-7">
                <Section title="When" aside="Failures every 5 minutes, last hour">
                    <Bars values={timeline} height={32} color="rgba(229,133,123,0.6)" dim="rgba(255,255,255,0.06)" lit={(i) => timeline[i] > 0} label={`Failures of this cause every 5 minutes: ${timeline.join(", ")}`} gap={3} />
                    <div className="mt-1.5 flex justify-between text-[11.5px]" style={{ color: g.mute }}>
                        <span>An hour ago</span>
                        <span>Now</span>
                    </div>
                </Section>
                <Section title="Error">
                    <Well tone="error">
                        <ErrorMessage error={cause.error} />
                    </Well>
                    <StackView stack={job.stack} className="mt-3" />
                </Section>
                <Section title="The jobs" aside={`${cause.jobs.length} of ${counts.failed} failed`}>
                    <ul className="-mx-2">
                        {cause.jobs.map((item) => {
                            const on = item.id === job.id;
                            return (
                                <li key={item.id}>
                                    <button type="button" onClick={() => q.openJob(item.id)} aria-current={on ? "true" : undefined} className={`flex h-8 w-full items-center gap-3 rounded-lg px-2 text-left text-[12.5px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                        <span className={`${mono} w-[56px] shrink-0 text-[12px]`} style={{ color: g.mute }}>
                                            {item.id}
                                        </span>
                                        <span className="min-w-0 truncate" style={{ color: g.text }}>
                                            {jobSubject(item)}
                                        </span>
                                        <span className="min-w-0 truncate" style={{ color: g.mute }}>
                                            {jobPerson(item)}
                                        </span>
                                        <Clock iso={item.addedAt} className="ml-auto shrink-0" />
                                    </button>
                                </li>
                            );
                        })}
                    </ul>
                </Section>
                <div className="grid grid-cols-2 gap-6 @max-[1100px]:grid-cols-1">
                    <Section title={`Data of job ${job.id}`}>
                        <Well>
                            <JsonView value={job.data} dense />
                        </Well>
                    </Section>
                    <Section title="Tries" aside={triesWords(job)}>
                        <TryList job={job} dense />
                    </Section>
                </div>
                <div className="flex items-center gap-3">
                    <SendJob job={job}>Send only job {job.id}</SendJob>
                    <Note>{readOnlyNote.bull}</Note>
                </div>
            </div>
        </>
    );
}

function LettersPanel({ group, q }: { group: LetterGroup; q: Queues }) {
    const letter = q.letter;
    return (
        <>
            <PanelHead
                title={group.title}
                sub={`${group.letters.length} of the ${dlq.visible} dead letters of ${dlq.name}, each received ${dlq.maxReceiveCount} times without success. This queue is Production: before anything goes to the agent, you are asked.`}
                action={<SendTag tag={letterGroupTag(group)} production auto={q.autoSend} tone="primary" />}
            />
            <div className="space-y-7">
                <Section title="Last error">
                    <Well tone="error">
                        <p className={`${mono} text-[13px]`} style={{ color: errorText }}>
                            {group.error}
                        </p>
                    </Well>
                </Section>
                <Section title="The messages" aside={readOnlyNote.sqs}>
                    <ul className="-mx-2">
                        {group.letters.map((item) => {
                            const on = item.id === letter?.id;
                            return (
                                <li key={item.id}>
                                    <button type="button" onClick={() => q.openLetter(item.id)} aria-current={on ? "true" : undefined} className={`flex h-8 w-full items-center gap-3 rounded-lg px-2 text-left text-[12.5px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                        <span className={`${mono} w-[72px] shrink-0 text-[12px]`} style={{ color: g.mute }}>
                                            {item.id.slice(0, 8)}
                                        </span>
                                        <span className="min-w-0 truncate" style={{ color: g.text }}>
                                            {letterSubject(item)}
                                        </span>
                                        <span className="min-w-0 truncate" style={{ color: g.mute }}>
                                            {letterPerson(item)}
                                        </span>
                                        <Clock iso={item.sentAt} className="ml-auto shrink-0" />
                                    </button>
                                </li>
                            );
                        })}
                    </ul>
                </Section>
                {letter ? (
                    <div className="grid grid-cols-2 gap-6 @max-[1100px]:grid-cols-1">
                        <BodyView value={letter.body} title={`Body of ${letter.id.slice(0, 8)}`} dense />
                        <div className="space-y-6">
                            <Section title="Attributes">
                                <Pairs pairs={letter.attributes} />
                            </Section>
                            <Section title="Details">
                                <LetterFacts letter={letter} labelWidth={80} />
                            </Section>
                        </div>
                    </div>
                ) : null}
            </div>
        </>
    );
}

function TopicPanel({ q }: { q: Queues }) {
    const topic = q.topic;
    const slow = topic.consumers.find((consumer) => lagStory(consumer.lag).behind);
    return (
        <>
            <PanelHead title={slow ? `${slow.group} falls behind` : <span className={mono}>{topic.name}</span>} sub={`${queueSubtitle({ kind: "kafka", topic: topic.name })}. ${lagSentence(topic.consumers)}${topic.reader ? ` ${topic.reader}.` : ""}`} action={slow ? <SendTag tag={consumerTag(slow)} tone="primary" /> : null} />
            <div className="space-y-7">
                {topic.consumers.length ? (
                    <Section title="Lag of each consumer, last hour">
                        <LagChart consumers={topic.consumers} height={220} selected={q.view.consumer} onSelect={q.openConsumer} />
                    </Section>
                ) : null}
                {slow ? (
                    <Section title={`Lag of ${slow.group} on each partition`}>
                        <BarList items={partitionsOf(slow, topic).map((item) => ({ label: `Partition ${item.partition}`, value: item.lag, tone: lagColorOf(topic.consumers, slow.group) }))} />
                    </Section>
                ) : null}
                {topic.consumers.length ? (
                    <Section title="Consumer groups">
                        <ul className="space-y-1.5">
                            {topic.consumers.map((consumer) => (
                                <li key={consumer.group} className="flex items-center gap-3 text-[12.5px]">
                                    <span aria-hidden className="h-[2px] w-3 rounded-full" style={{ background: lagColorOf(topic.consumers, consumer.group) }} />
                                    <span className={mono} style={{ color: g.text }}>
                                        {consumer.group}
                                    </span>
                                    <span style={{ color: g.mute }}>
                                        {consumer.members} {consumer.members === 1 ? "member" : "members"}, {consumer.state.toLowerCase()}
                                    </span>
                                    <span className="ml-auto tabular-nums" style={{ color: lagStory(consumer.lag).behind ? g.apricot : g.soft }}>
                                        {consumerWords(consumer)}
                                    </span>
                                </li>
                            ))}
                        </ul>
                    </Section>
                ) : null}
                <Section title="Latest messages" aside={readOnlyNote.kafka}>
                    <ul className="-mx-2">
                        {topic.messages.map((message) => {
                            const key = messageKey(message);
                            const on = q.view.open && key === q.view.messageKey;
                            return (
                                <li key={key}>
                                    <button type="button" onClick={() => (on ? q.close() : q.openMessage(key))} aria-expanded={on} className={`flex h-8 w-full items-center gap-3 rounded-lg px-2 text-left text-[12.5px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                        <ChevronRight size={13} strokeWidth={stroke} className={`shrink-0 transition-transform duration-150 ${on ? "rotate-90" : ""}`} style={{ color: g.mute }} aria-hidden />
                                        <span className={`${mono} w-[104px] shrink-0 text-[12px] tabular-nums`} style={{ color: g.mute }}>
                                            {message.partition}:{fmt.int(message.offset)}
                                        </span>
                                        <span className="min-w-0 truncate" style={{ color: g.text }}>
                                            {messageSubject(message)}
                                        </span>
                                        <Clock iso={message.at} seconds className="ml-auto shrink-0" />
                                    </button>
                                    {on ? (
                                        <div className="px-2 pb-4 pt-3">
                                            <MessageBody message={message} dense note={false} />
                                        </div>
                                    ) : null}
                                </li>
                            );
                        })}
                    </ul>
                </Section>
            </div>
        </>
    );
}

function StatePanel({ q }: { q: Queues }) {
    const state = q.view.jobState;
    return (
        <>
            <PanelHead title={<StateMark state={state} count={counts[state]} className="gap-2" />} sub={`${stateIdea[state]} ${foundNote}`} />
            <ul className="-mx-2">
                {q.jobs.map((job) => {
                    const on = q.view.open && job.id === q.view.jobId;
                    return (
                        <li key={job.id}>
                            <button type="button" onClick={() => (on ? q.close() : q.openJob(job.id))} aria-expanded={on} className={`flex h-9 w-full items-center gap-3 rounded-lg px-2 text-left text-[12.5px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                <ChevronRight size={13} strokeWidth={stroke} className={`shrink-0 transition-transform duration-150 ${on ? "rotate-90" : ""}`} style={{ color: g.mute }} aria-hidden />
                                <span className={`${mono} w-[56px] shrink-0 text-[12px]`} style={{ color: g.mute }}>
                                    {job.id}
                                </span>
                                <span className="min-w-0 truncate" style={{ color: g.text }}>
                                    {jobSubject(job)}
                                </span>
                                <span className="min-w-0 truncate" style={{ color: g.mute }}>
                                    {jobPerson(job)}
                                </span>
                                <span className="ml-auto shrink-0 tabular-nums" style={{ color: g.mute }}>
                                    <StateFact job={job} />
                                </span>
                            </button>
                            {on ? (
                                <div className="px-2 pb-5 pt-3">
                                    <JobBody job={job} dense note={false} />
                                </div>
                            ) : null}
                        </li>
                    );
                })}
            </ul>
            {hasMore(state, q.jobs.length) ? (
                <button type="button" onClick={() => q.loadMore(state)} className="mt-2 h-8 rounded-lg px-3 text-[12.5px] font-medium transition-colors duration-150 hover:bg-white/[0.1]" style={{ background: "rgba(255,255,255,0.06)", color: g.text }}>
                    Load more
                </button>
            ) : null}
            <Note className="mt-6">{readOnlyNote.bull}</Note>
        </>
    );
}

const stateIdea: Record<JobState, string> = {
    waiting: "In line for a worker, the newest on top.",
    active: "Running now on the workers.",
    delayed: "A try failed: each waits its backoff, then joins the line again.",
    completed: "Done, the newest on top.",
    failed: "Failed all 5 tries. They stay until the app retries or removes them.",
};

function StateFact({ job }: { job: BullJob }) {
    if (job.state === "active") return <span style={{ color: stateColor.active }}>{job.progress ?? 0}%</span>;
    if (job.state === "delayed" && job.runAt) return <Countdown iso={job.runAt} />;
    if (job.state === "completed") return <span>{fmt.ms(job.tookMs ?? 0)}</span>;
    if (job.state === "failed") return <QuietError error={job.error} className="max-w-[200px]" />;
    return <Clock iso={job.addedAt} seconds />;
}

