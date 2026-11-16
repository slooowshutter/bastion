// Queues and streams (12.6 job queues, 12.8.5): everything the five variants read, derived from data.ts.
// What data.ts lacks is made here from fixed seeds, and named in the report so it can move there:
// unique job ids, jobs beyond the first page, the times of each try, the messages and consumers of the three
// smaller Kafka topics, and the lag of each partition scaled to the line's last point.

import { NOW, bullJobs, bullQueue, connectionById, fights, hash, kafka, keyValue, people, seeded, sqsQueue, type AgentTag, type BullJob, type Connection } from "../../data";

// Connections ---------------------------------------------------------------------------------------------------

function connection(id: string): Connection {
    const found = connectionById.get(id);
    if (!found) throw new Error(`The connection ${id} is missing from data.ts`);
    return found;
}
export const redisConnection = connection("redis-upstash");
export const sqsConnection = connection("sqs");
export const kafkaConnection = connection("kafka");

// Time ---------------------------------------------------------------------------------------------------------

const MINUTE = 60_000;
const paris = (ms: number, options: Intl.DateTimeFormatOptions) => new Date(ms).toLocaleString("en-GB", { timeZone: "Europe/Paris", ...options });
const dayOf = (ms: number) => paris(ms, { year: "numeric", month: "2-digit", day: "2-digit" });

/** A time in Paris: "18:41" today, "Thu 20:37" another day. `seconds` adds them: "18:41:39". */
export function clock(iso: string | number, seconds = false): string {
    const ms = typeof iso === "number" ? iso : Date.parse(iso);
    const time = paris(ms, { hour: "2-digit", minute: "2-digit", second: seconds ? "2-digit" : undefined });
    return dayOf(ms) === dayOf(NOW) ? time : `${paris(ms, { weekday: "short" })} ${time}`;
}
export const utc = (iso: string | number) => `${new Date(iso).toISOString().replace("T", " ").slice(0, 19)} UTC`;

/** How long before "now" of the content: "21 s ago", "4 min ago", "3 days ago". */
export function ago(iso: string | number): string {
    const seconds = Math.max(0, (NOW - (typeof iso === "number" ? iso : Date.parse(iso))) / 1000);
    if (seconds < 60) return `${Math.round(seconds)} s ago`;
    if (seconds < 3600) return `${Math.round(seconds / 60)} min ago`;
    if (seconds < 86_400 * 2) return `${Math.round(seconds / 3600)} h ago`;
    return `${Math.round(seconds / 86_400)} days ago`;
}

/** The time of a point of a line that has one point a minute, the last one now. */
export const minuteAt = (index: number, length = 60) => NOW - (length - 1 - index) * MINUTE;

/** Marks on the time axis of the last hour, at the quarters. */
export function hourMarks(length = 60): { index: number; label: string }[] {
    const marks: { index: number; label: string }[] = [];
    for (let i = 0; i < length; i++) {
        const minute = Number(paris(minuteAt(i, length), { minute: "2-digit" }));
        if (minute % 15 === 0 && i > 2 && i < length - 4) marks.push({ index: i, label: clock(minuteAt(i, length)) });
    }
    return [...marks, { index: length - 1, label: "Now" }];
}

// The BullMQ queue strava-sync ------------------------------------------------------------------------------------

export type JobState = BullJob["state"];
export const jobStates: JobState[] = ["waiting", "active", "delayed", "completed", "failed"];
export const stateWord: Record<JobState, string> = { waiting: "Waiting", active: "Active", delayed: "Delayed", completed: "Completed", failed: "Failed" };
export const queue = bullQueue;
export const counts = bullQueue.counts;
export const pageSize = 40;
/** What the queue's meta hash says (`bull:strava-sync:meta`): how many jobs run at once, and whether it is paused. */
export const queueMeta = (() => {
    const meta = keyValue(`${bullQueue.prefix}:meta`);
    const fields = new Map(meta.type === "hash" ? meta.fields : []);
    return { concurrency: Number(fields.get("concurrency") ?? 1), paused: fields.get("paused") === "1", version: fields.get("version") ?? "" };
})();

// data.ts gives jobs of different states the same ids (184213 is active, delayed, completed and failed at once).
// The failed ones keep theirs, the rest are numbered as BullMQ would: the newest waiting on top, the oldest ones running.
const failedIds = new Set(bullJobs.failed.map((job) => job.id));
const delayedId = (i: number) => String(184_209 - i * 7);
const delayedIds = new Set(Array.from({ length: counts.delayed }, (_, i) => delayedId(i)));
const completedIds: string[] = [];
function completedId(i: number): string {
    let next = completedIds.length ? Number(completedIds[completedIds.length - 1]) - 1 : 184_212;
    while (completedIds.length <= i) {
        const id = String(next--);
        if (!failedIds.has(id) && !delayedIds.has(id)) completedIds.push(id);
    }
    return completedIds[i];
}
function idOf(state: JobState, i: number, given: string): string {
    if (state === "failed") return given;
    if (state === "waiting") return String(184_220 + counts.waiting - 1 - i);
    if (state === "active") return String(184_214 + i);
    if (state === "delayed") return delayedId(i);
    return completedId(i);
}

const names = ["sync-activity", "sync-athlete", "replay-webhook"] as const;
const athletes = people.filter((person) => person.stravaAthleteId !== null);

/** A job past the first page, made the way data.ts makes them, from a seed of its state and place. */
function laterJob(state: JobState, i: number): BullJob {
    const random = seeded(hash(`${state}:${i}`));
    const person = athletes[Math.floor(random() * athletes.length)];
    const roll = random();
    const name = roll < 0.85 ? names[0] : roll < 0.95 ? names[1] : names[2];
    const between = (low: number, high: number) => Math.floor(low + random() * (high - low + 1));
    return {
        id: "",
        name,
        data: name === "sync-athlete" ? { athleteId: person.stravaAthleteId, userId: person.id, reason: "deauthorize" } : { activityId: 12_403_318_842 - i * 13, athleteId: person.stravaAthleteId, aspect: random() < 0.66 ? "create" : "update", eventTime: Math.floor((NOW - i * 60_000) / 1000) },
        addedAt: new Date(NOW - i * 47_000 - between(0, 30_000)).toISOString(),
        attempts: state === "delayed" ? between(1, 4) : between(1, 2),
        maxAttempts: 5,
        state,
        runAt: state === "delayed" ? new Date(NOW + (900 + (i - 30) * 41 + between(0, 30)) * 1000).toISOString() : undefined,
        tookMs: state === "completed" ? between(180, 2_400) : undefined,
        error: "",
        stack: [],
    };
}

/** The jobs of a state, page by page: the first page is data.ts's, the next ones are made on demand. */
export function jobsOf(state: JobState, pages = 1): BullJob[] {
    const given = bullJobs[state];
    const total = Math.min(counts[state], Math.max(given.length, pages * pageSize));
    return Array.from({ length: total }, (_, i) => {
        const job = i < given.length ? given[i] : laterJob(state, i);
        return { ...job, id: idOf(state, i, job.id) };
    });
}
export const hasMore = (state: JobState, shown: number) => shown < counts[state];

const allFirstJobs = jobStates.flatMap((state) => jobsOf(state));
export const jobById = (id: string | null) => (id ? allFirstJobs.find((job) => job.id === id) ?? null : null);
export const heroJob = bullJobs.failed[0];

const personByAthlete = new Map(athletes.map((person) => [person.stravaAthleteId, person]));
const personById = new Map(people.map((person) => [person.id, person]));
export const athleteName = (id: unknown) => (typeof id === "number" ? personByAthlete.get(id)?.displayName ?? null : null);
export const personName = (id: unknown) => (typeof id === "string" ? personById.get(id)?.displayName ?? null : null);

/** What a job is about, in a few words: "create activity 12403318842". */
export function jobSubject(job: BullJob): string {
    const data = job.data;
    if (job.name === "sync-athlete") return typeof data.athleteId === "number" ? `${String(data.reason)} athlete ${data.athleteId}` : `${String(data.reason)} user ${String(data.userId).slice(0, 8)}`;
    if (job.name === "replay-webhook") return `replay of activity ${String(data.activityId)}`;
    return `${String(data.aspect)} activity ${String(data.activityId)}`;
}
export const jobPerson = (job: BullJob) => athleteName(job.data.athleteId) ?? personName(job.data.userId);

/** The error without the class name in front: "429 Too Many Requests: Rate Limit Exceeded (15-minute limit 600)". */
export function errorParts(error: string): { kind: string; message: string } {
    const at = error.indexOf(": ");
    if (at > 0 && /^[A-Z][A-Za-z]+Error$/.test(error.slice(0, at))) return { kind: error.slice(0, at), message: error.slice(at + 2) };
    return { kind: "TypeError", message: error };
}

// The tries of a job: BullMQ's exponential backoff from 1 second, as the app sets it (jobs/strava-sync.ts).
export const backoff = { type: "exponential", delayMs: 1000 };
export type Try = { n: number; at: number; ms: number; outcome: "failed" | "done" | "running" | "next" | "left" };
export function triesOf(job: BullJob): Try[] {
    const random = seeded(hash(job.id));
    const added = Date.parse(job.addedAt);
    const made = job.state === "waiting" ? 0 : job.attempts;
    const tries: Try[] = [];
    let at = added + 180 + Math.floor(random() * 300);
    for (let n = 1; n <= job.maxAttempts; n++) {
        const ms = job.state === "completed" && n === made ? job.tookMs ?? 600 : 220 + Math.floor(random() * 680);
        let outcome: Try["outcome"] = "left";
        if (n < made) outcome = "failed";
        else if (n === made) outcome = job.state === "failed" || job.state === "delayed" ? "failed" : job.state === "active" ? "running" : "done";
        else if (n === made + 1 && job.state === "delayed") outcome = "next";
        tries.push({ n, at: outcome === "next" && job.runAt ? Date.parse(job.runAt) : at, ms, outcome });
        at += ms + backoff.delayMs * 2 ** (n - 1);
    }
    return tries;
}
export const lastTry = (job: BullJob) => [...triesOf(job)].reverse().find((item) => item.outcome === "failed" || item.outcome === "done" || item.outcome === "running") ?? null;

/** The frames of a stack, with the app's own code told apart from the libraries'. */
export type Frame = { fn: string; path: string; line: number; column: number; ours: boolean; raw: string };
export function framesOf(stack: string[]): Frame[] {
    return stack.flatMap((raw) => {
        const match = raw.trim().match(/^at (?:async )?([^\s(]+) \((.+):(\d+):(\d+)\)$/);
        if (!match) return [];
        const path = match[2].replace(/^\/app\//, "");
        return [{ fn: match[1], path, line: Number(match[3]), column: Number(match[4]), ours: !path.includes("node_modules"), raw: raw.trim() }];
    });
}

/** The failed jobs, grouped by their error: four causes, the most frequent first. */
export type Cause = { id: string; title: string; error: string; jobs: BullJob[]; last: string };
const causeTitle = (error: string) =>
    error.includes("summary_polyline") ? "summary_polyline is undefined" : error.includes("429") ? "Strava rate limit reached" : error.includes("404") ? "Activity deleted before the sync" : error.includes("401") ? "Access token no longer valid" : errorParts(error).message;
export const causes: Cause[] = (() => {
    const groups = new Map<string, BullJob[]>();
    for (const job of jobsOf("failed")) groups.set(job.error, [...(groups.get(job.error) ?? []), job]);
    return [...groups.entries()]
        .map(([error, jobs]) => ({ id: String(hash(error)), title: causeTitle(error), error, jobs, last: jobs[0].addedAt }))
        .sort((a, b) => b.jobs.length - a.jobs.length || Date.parse(b.last) - Date.parse(a.last));
})();
export const causeOf = (job: BullJob) => causes.find((cause) => cause.error === job.error) ?? null;

/** When a cause struck over the last hour: failures per 5 minutes. */
export function causeTimeline(cause: Cause): number[] {
    const buckets = Array.from({ length: 12 }, () => 0);
    for (const job of cause.jobs) {
        const age = (NOW - Date.parse(job.addedAt)) / MINUTE;
        buckets[Math.max(0, 11 - Math.floor(age / 5))] += 1;
    }
    return buckets;
}

export const jobTag = (job: BullJob): AgentTag => ({ kind: "job", label: `strava-sync job ${job.id}: ${job.state}`, detail: "Its error, its stack and its data" });
export const causeTag = (cause: Cause): AgentTag => ({ kind: "job", label: `strava-sync: ${cause.jobs.length} jobs failed, ${cause.title}`, detail: "The error, one stack and the data of each job" });

// The SQS dead-letter queue ---------------------------------------------------------------------------------------

export const dlq = sqsQueue;
export type Letter = (typeof sqsQueue.messages)[number];
export const letters: Letter[] = [...sqsQueue.messages].reverse();
export const letterById = (id: string | null) => letters.find((letter) => letter.id === id) ?? null;
export const letterSubject = (letter: Letter) => `${letter.body.aspect_type} activity ${letter.body.object_id}`;
export const letterPerson = (letter: Letter) => athleteName(letter.body.owner_id);
export const letterTag = (letter: Letter): AgentTag => ({ kind: "job", label: `strava-webhooks-dlq message ${letter.id.slice(0, 8)}: dead letter`, detail: "Its body, its attributes and its last error" });
/** The oldest leaves the queue when its retention ends. */
export const oldestLeavesIn = `${Number.parseInt(sqsQueue.retention, 10) - Number.parseInt(sqsQueue.oldestAge, 10)} days`;
export type LetterGroup = { id: string; title: string; error: string; letters: Letter[] };
export const letterGroups: LetterGroup[] = (() => {
    const groups = new Map<string, Letter[]>();
    for (const letter of letters) groups.set(letter.error, [...(groups.get(letter.error) ?? []), letter]);
    return [...groups.entries()].map(([error, items]) => ({ id: String(hash(error)), title: error.includes("429") ? "Strava rate limit reached" : "Lambda timed out after 30 s", error, letters: items })).sort((a, b) => b.letters.length - a.letters.length);
})();
export const letterGroupTag = (group: LetterGroup): AgentTag => ({ kind: "job", label: `strava-webhooks-dlq: ${group.letters.length} dead letters, ${group.title}`, detail: "The error, and the body and attributes of each message" });
/** The dead letters by the day they landed, newest day first. */
export const letterDays: { label: string; letters: Letter[] }[] = (() => {
    const days = new Map<string, Letter[]>();
    for (const letter of letters) {
        const label = new Date(letter.sentAt).toLocaleDateString("en-GB", { timeZone: "Europe/Paris", weekday: "long", day: "numeric", month: "short" });
        days.set(label, [...(days.get(label) ?? []), letter]);
    }
    return [...days.entries()].map(([label, items]) => ({ label, letters: items }));
})();

// Kafka on the local Redpanda --------------------------------------------------------------------------------------

export type Consumer = { group: string; topic: string; members: number; lag: number[]; state: string };
export type KafkaMessage = { partition: number; offset: number; at: string; key: string; headers: Record<string, string>; value: Record<string, unknown> };
export type Topic = (typeof kafka.topics)[number] & { consumers: Consumer[]; messages: KafkaMessage[]; reader: string };

const smallLag = (seed: number, high: number) => Array.from({ length: 60 }, (_, i) => Math.round(seeded(seed + i)() * high));
const traceId = (random: () => number) => Array.from({ length: 16 }, (_, i) => (i === 8 ? "-" : Math.floor(random() * 16).toString(16))).join("");
const activeFights = fights.filter((fight) => fight.status === "active");

function madeMessages(topic: string): KafkaMessage[] {
    if (topic === "standings-updates")
        return Array.from({ length: 18 }, (_, i) => {
            const random = seeded(hash(`standings:${i}`));
            const fight = activeFights[Math.floor(random() * activeFights.length)];
            const userId = fight.memberIds[Math.floor(random() * fight.memberIds.length)];
            const rank = 1 + Math.floor(random() * Math.min(8, fight.memberIds.length));
            return { partition: i % 3, offset: 1_204_118 - i * 2, at: new Date(NOW - 1_400 - i * 5_100).toISOString(), key: fight.id, headers: { "content-type": "application/json", source: "standings-updater", "trace-id": traceId(random) }, value: { fightId: fight.id, userId, rank, previousRank: rank + (random() < 0.5 ? 1 : 0), metric: fight.metric, total: 4_000 + Math.floor(random() * 60_000), day: new Date(NOW).toISOString().slice(0, 10) } };
        });
    if (topic === "notifications")
        return Array.from({ length: 12 }, (_, i) => {
            const random = seeded(hash(`notify:${i}`));
            const fight = activeFights[Math.floor(random() * activeFights.length)];
            return { partition: 0, offset: 88_412 - i, at: new Date(NOW - 9_000 - i * 61_000).toISOString(), key: fight.memberIds[0], headers: { "content-type": "application/json", source: "notifier", "trace-id": traceId(random) }, value: { to: fight.memberIds[Math.floor(random() * fight.memberIds.length)], kind: ["overtaken", "fight-ends-soon", "daily-summary"][Math.floor(random() * 3)], fightId: fight.id, queuedAt: new Date(NOW - 9_000 - i * 61_000 - 400).toISOString() } };
        });
    if (topic === "_schemas")
        return ["activity-events-value", "standings-updates-value", "notifications-value"].map((subject, i) => ({
            partition: 0,
            offset: 11 - i,
            at: new Date(NOW - (3 + i * 9) * 86_400_000).toISOString(),
            key: JSON.stringify({ keytype: "SCHEMA", subject, version: 3 - (i > 0 ? 1 : 0), magic: 1 }),
            headers: {},
            value: { subject, version: 3 - (i > 0 ? 1 : 0), id: 7 - i, schemaType: "JSON", schema: `{"$id":"https://fitfight.app/schemas/${subject}.json","type":"object"}` },
        }));
    return kafka.messages;
}

export const topics: Topic[] = kafka.topics.map((topic) => ({
    ...topic,
    consumers:
        topic.name === "activity-events"
            ? kafka.consumers
            : topic.name === "standings-updates"
              ? [{ group: "notifier", topic: topic.name, members: 1, lag: smallLag(900, 24), state: "Stable" }]
              : topic.name === "notifications"
                ? [{ group: "push-sender", topic: topic.name, members: 2, lag: smallLag(960, 6), state: "Stable" }]
                : [],
    messages: madeMessages(topic.name),
    reader: topic.name === "_schemas" ? "Read by Redpanda's schema registry only" : "",
}));
export const topicByName = (name: string) => topics.find((topic) => topic.name === name) ?? topics[0];
export const messageKey = (message: KafkaMessage) => `${message.partition}:${message.offset}`;

/** How a consumer is doing: its lag now, and since when it falls behind, if it does. */
export type LagStory = { now: number; peak: number; behind: boolean; since: number | null; perMinute: number };
export function lagStory(lag: number[]): LagStory {
    const now = lag[lag.length - 1];
    const calm = [...lag.slice(0, 20)].sort((a, b) => a - b)[10] ?? 0;
    const since = lag.findIndex((value, i) => value > Math.max(200, calm * 1.4) && lag.slice(i).every((later) => later >= value * 0.9));
    const behind = since >= 0 && now > calm * 4;
    return { now, peak: Math.max(...lag), behind, since: behind ? since : null, perMinute: behind ? Math.round((now - lag[since]) / (lag.length - 1 - since)) : 0 };
}
export const lagging = kafka.consumers.find((consumer) => lagStory(consumer.lag).behind) ?? null;

/** The lag of the lagging group on each partition. data.ts's numbers add up to more than the line's last point, so they are scaled to it. */
export const partitionLag = (() => {
    const total = kafka.partitionLag.reduce((sum, item) => sum + item.lag, 0);
    const now = lagging ? lagging.lag[lagging.lag.length - 1] : total;
    return kafka.partitionLag.map((item) => ({ partition: item.partition, lag: Math.round((item.lag / total) * now) }));
})();
export const consumerTag = (consumer: Consumer): AgentTag => ({ kind: "chart", label: `${consumer.group}: lag, last hour`, detail: "60 points a minute apart, and the lag of each partition" });

/** The order of the queues everywhere: the BullMQ queue, the dead letters, then the topics. */
export type QueueRef = { kind: "bull" } | { kind: "sqs" } | { kind: "kafka"; topic: string };
export const queueRefs: QueueRef[] = [{ kind: "bull" }, { kind: "sqs" }, ...topics.map((topic): QueueRef => ({ kind: "kafka", topic: topic.name }))];
export const refName = (ref: QueueRef) => (ref.kind === "bull" ? queue.name : ref.kind === "sqs" ? dlq.name : ref.topic);
export const refConnection = (ref: QueueRef) => (ref.kind === "bull" ? redisConnection : ref.kind === "sqs" ? sqsConnection : kafkaConnection);

/** The lag of a group on each partition of its topic: data.ts's for the group that lags, a seeded split of its last point for the others. */
export function partitionsOf(consumer: Consumer, topic: Topic): { partition: number; lag: number }[] {
    if (lagging && consumer.group === lagging.group) return partitionLag;
    const now = consumer.lag[consumer.lag.length - 1];
    const random = seeded(hash(consumer.group));
    const weights = Array.from({ length: topic.partitions }, () => 0.5 + random());
    const sum = weights.reduce((total, weight) => total + weight, 0);
    return weights.map((weight, partition) => ({ partition, lag: Math.round((weight / sum) * now) }));
}
