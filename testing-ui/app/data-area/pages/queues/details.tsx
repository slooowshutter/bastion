"use client";

// What opens when a job, a dead letter, a message or a consumer is picked: the same blocks in every variant, placed
// differently (a docked panel, a page, a split, a sheet, the right side of the triage).

import { BarList, Facts, Section, SendToAgent, fmt, g, hues, mono } from "../../kit";
import type { BullJob } from "../../data";
import { ErrorMessage, LagChart, JobFacts, JsonView, LetterFacts, MessageFacts, BodyView, Pairs, StackView, StateMark, TryList, consumerWords, errorText, lagColorOf, readOnlyNote, triesWords } from "./parts";
import { consumerTag, jobPerson, jobSubject, lagStory, letterPerson, letterSubject, partitionsOf, type Consumer, type KafkaMessage, type Letter, type Topic } from "./logic";

/** A soft block for code and values. */
export function Well({ children, className = "", tone = "plain" }: { children: React.ReactNode; className?: string; tone?: "plain" | "error" }) {
    return (
        <div className={`rounded-[10px] px-3.5 py-3 ${className}`} style={{ background: tone === "error" ? "rgba(229,133,123,0.075)" : "rgba(255,255,255,0.035)", boxShadow: tone === "error" ? "inset 0 0 0 1px rgba(229,133,123,0.14)" : undefined }}>
            {children}
        </div>
    );
}

/** A quiet sentence at the end of a detail: why nothing here changes the queue. */
export function Note({ children, className = "" }: { children: React.ReactNode; className?: string }) {
    return (
        <p className={`text-[12.5px] leading-[1.55] ${className}`} style={{ color: g.mute }}>
            {children}
        </p>
    );
}

export function JobHead({ job, action, className = "" }: { job: BullJob; action?: React.ReactNode; className?: string }) {
    const person = jobPerson(job);
    return (
        <header className={`flex items-start gap-3 ${className}`}>
            <div className="min-w-0 flex-1">
                <div className="flex flex-wrap items-baseline gap-x-2.5 gap-y-1">
                    <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                        {job.name}
                    </h2>
                    <span className={`${mono} text-[12.5px]`} style={{ color: g.mute }}>
                        {job.id}
                    </span>
                    <StateMark state={job.state} className="text-[12.5px]" />
                </div>
                <p className="mt-1 truncate text-[12.5px]" style={{ color: g.soft }}>
                    {jobSubject(job)}
                    {person ? <span style={{ color: g.mute }}>, {person}</span> : null}
                </p>
            </div>
            {action}
        </header>
    );
}

/** A job: its error and stack when it failed, its data, its tries and its facts (12.6). */
export function JobBody({ job, dense = false, note = true }: { job: BullJob; dense?: boolean; note?: boolean }) {
    const gap = dense ? "space-y-5" : "space-y-6";
    return (
        <div className={gap}>
            {job.state === "failed" || job.error ? (
                <Section title="Error">
                    <Well tone="error">
                        <ErrorMessage error={job.error} />
                    </Well>
                    <StackView stack={job.stack} dense={dense} className="mt-3" />
                </Section>
            ) : null}
            <Section title="Data">
                <Well>
                    <JsonView value={job.data} dense={dense} />
                </Well>
            </Section>
            <Section title="Tries" aside={triesWords(job)}>
                <TryList job={job} dense={dense} />
            </Section>
            <Section title="Details">
                <JobFacts job={job} />
            </Section>
            {note ? <Note>{readOnlyNote.bull}</Note> : null}
        </div>
    );
}

export function LetterHead({ letter, action, className = "" }: { letter: Letter; action?: React.ReactNode; className?: string }) {
    const person = letterPerson(letter);
    return (
        <header className={`flex items-start gap-3 ${className}`}>
            <div className="min-w-0 flex-1">
                <div className="flex flex-wrap items-baseline gap-x-2.5 gap-y-1">
                    <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                        {letterSubject(letter)}
                    </h2>
                </div>
                <p className="mt-1 flex items-center gap-1.5 truncate text-[12.5px]" style={{ color: g.soft }}>
                    <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: g.red }} />
                    Dead letter{person ? <span style={{ color: g.mute }}>, {person}</span> : null}
                </p>
            </div>
            {action}
        </header>
    );
}

/** A dead letter: the error of its last receive, its body, its attributes (12.8.5). */
export function LetterBody({ letter, dense = false, note = true }: { letter: Letter; dense?: boolean; note?: boolean }) {
    return (
        <div className={dense ? "space-y-5" : "space-y-6"}>
            <Section title="Last error">
                <Well tone="error">
                    <p className={`${mono} text-[13px] leading-[1.55]`} style={{ color: errorText }}>
                        {letter.error}
                    </p>
                </Well>
            </Section>
            <BodyView value={letter.body} dense={dense} />
            <Section title="Attributes">
                <Pairs pairs={letter.attributes} />
            </Section>
            <Section title="Details">
                <LetterFacts letter={letter} />
            </Section>
            {note ? <Note>{readOnlyNote.sqs}</Note> : null}
        </div>
    );
}

export function MessageBody({ message, dense = false, note = true }: { message: KafkaMessage; dense?: boolean; note?: boolean }) {
    return (
        <div className={dense ? "space-y-5" : "space-y-6"}>
            <Section title="Details">
                <MessageFacts message={message} />
            </Section>
            <Section title="Headers">
                <Pairs pairs={message.headers} />
            </Section>
            <BodyView value={message.value} title="Value" dense={dense} />
            {note ? <Note>{readOnlyNote.kafka}</Note> : null}
        </div>
    );
}

/** A consumer group: its lag over the hour, its lag on each partition, and "Send to agent" for the one that lags. */
export function ConsumerBody({ consumer, topic, send = true }: { consumer: Consumer; topic: Topic; send?: boolean }) {
    const story = lagStory(consumer.lag);
    const color = lagColorOf(topic.consumers, consumer.group);
    const partitions = partitionsOf(consumer, topic);
    return (
        <div className="space-y-6">
            <header className="flex items-start gap-3">
                <div className="min-w-0 flex-1">
                    <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                        {consumer.group}
                    </h2>
                    <p className="mt-1 text-[12.5px]" style={{ color: story.behind ? g.apricot : g.soft }}>
                        {consumerWords(consumer)}
                    </p>
                </div>
                {send ? <SendToAgent tag={consumerTag(consumer)} /> : null}
            </header>
            <Section title="Lag, last hour" aside={`highest ${fmt.int(story.peak)}`}>
                <LagChart consumers={[consumer]} color={color} height={120} labels={false} onset={story.behind} />
            </Section>
            <Section title="Lag on each partition">
                <BarList items={partitions.map((item) => ({ label: `Partition ${item.partition}`, value: item.lag, tone: color }))} />
            </Section>
            <Section title="Details">
                <Facts
                    labelWidth={96}
                    rows={[
                        ["State", consumer.state],
                        ["Members", String(consumer.members)],
                        ["Reads", <span key="t" className={mono}>{topic.name}</span>],
                    ]}
                />
            </Section>
            <Note>{readOnlyNote.kafka}</Note>
        </div>
    );
}

/** The share of a value against the biggest of its kind, as a thin line under a card. */
export function Share({ value, max, color = hues[0] }: { value: number; max: number; color?: string }) {
    return (
        <span className="block h-[3px] overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.06)" }}>
            <span className="block h-full rounded-full" style={{ width: `${Math.max(2, (value / Math.max(1, max)) * 100)}%`, background: color }} />
        </span>
    );
}
