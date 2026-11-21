// Warehouse, the results as pictures (12.8.1): the three runs of this session, their column profiles, the chart
// of any result, the plan of each run and the job history with its cost per day.
// Everything comes from data.ts. What data.ts lacks is derived here, deterministically, and named in the report:
// the sampled rows of today's events, the plans of the two small runs, the three runs of this session in the jobs,
// and an error for each failed job that has none.

import { activeFightersPerDay, costCapBytes, eventPartitions, fighters, fights, fightsBySport, NOW, pricePerTiB, queryStages, seeded, warehouseJobs, warehouseTables, type WarehouseJob } from "../../data";
import { hues } from "../../kit";

// Types --------------------------------------------------------------------------------------------------------------

export type ColType = "DATE" | "TIMESTAMP" | "STRING" | "INTEGER";
export type ResultColumn = { key: string; type: ColType; width: number };
export type ResultRow = Record<string, string | number | null>;
export type ResultId = "active" | "sports" | "events";
export type Stage = { id: string; name: string; detail: string; ms: number; rowsIn: number; rowsOut: number; bytes: number; spilled: boolean };
export type ChartType = "line" | "bars" | "scatter";
/** What the chart draws: its type, the column on each axis ("count" counts rows), and an optional grouping column. */
export type ChartSpec = { type: ChartType; x: string; y: string; agg: "sum" | "avg"; group: string | null };

export type Job = WarehouseJob & { result?: ResultId; note?: string; kind: Who };
export type Who = "owner" | "agent" | "scheduled";

export type Result = {
    id: ResultId;
    title: string;
    /** The heading of the chart the result gets in one click. */
    chartTitle: string;
    sql: string;
    columns: ResultColumn[];
    rows: ResultRow[];
    job: Job;
    /** Bytes the store read, and the bytes it billed (10 MB at least for each table). */
    processed: number;
    billed: number;
    elapsedMs: number;
    slotMs: number;
    stages: Stage[];
    chart: ChartSpec;
    /** What the plan teaches, in one sentence, when it has something to say. */
    planNote?: string;
};

// Small helpers ------------------------------------------------------------------------------------------------------

const MB = 1024 ** 2;
const GB = 1024 ** 3;
const TB = 1024 ** 4;
/** BigQuery bills 10 MB at least for each table a query reads. */
const minimumBilled = 10 * MB;

export const costOf = (bytes: number) => (bytes / TB) * pricePerTiB;
/** "$0.03" for the axes and totals, where "about 3 cents" would not line up. */
export const dollars = (value: number) => `$${value.toFixed(2)}`;
export const capBytes = costCapBytes;

const zone = "Europe/Paris";
/** The day of a time in Paris, as "2026-11-15". */
export const parisDay = (isoTime: string | number) => new Date(isoTime).toLocaleDateString("en-CA", { timeZone: zone });
export const clock = (isoTime: string) => new Date(isoTime).toLocaleTimeString("en-GB", { timeZone: zone, hour: "2-digit", minute: "2-digit" });
export const clockSeconds = (isoTime: string) => new Date(isoTime).toLocaleTimeString("en-GB", { timeZone: zone, hour: "2-digit", minute: "2-digit", second: "2-digit" });
/** A DATE value ("2026-08-18") with its weekday, so the weekend dips read: "Tue 18 Aug". */
const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
export const dateLabel = (day: string, withWeekday = true) => {
    const date = new Date(`${day}T12:00:00Z`);
    return `${withWeekday ? `${weekdays[date.getUTCDay()]} ` : ""}${date.getUTCDate()} ${months[date.getUTCMonth()]}`;
};
export const todayKey = parisDay(NOW);
const yesterdayKey = parisDay(NOW - 86_400_000);
/** "Today", "Yesterday", "Friday 13 Nov". */
export function dayHeading(day: string): string {
    if (day === todayKey) return "Today";
    if (day === yesterdayKey) return "Yesterday";
    const date = new Date(`${day}T12:00:00Z`);
    return `${date.toLocaleDateString("en-GB", { timeZone: "UTC", weekday: "long" })} ${date.getUTCDate()} ${months[date.getUTCMonth()]}`;
}

const pick = <T,>(random: () => number, list: readonly T[]): T => list[Math.floor(random() * list.length) % list.length];
function weighted<T>(random: () => number, items: readonly (readonly [T, number])[]): T {
    const total = items.reduce((sum, [, weight]) => sum + weight, 0);
    let at = random() * total;
    for (const [item, weight] of items) {
        at -= weight;
        if (at <= 0) return item;
    }
    return items[items.length - 1][0];
}

// The three runs of this session -------------------------------------------------------------------------------------

const firstDay = activeFightersPerDay[0].day;

const activeSql = `SELECT DATE(event_timestamp, 'Europe/Paris') AS day,
       COUNT(DISTINCT user_id) AS active_fighters
FROM \`fitfight-analytics.product.events\`
WHERE DATE(event_timestamp) >= '${firstDay}'
  AND event_name IN ('fight_opened', 'sync_completed')
GROUP BY day
ORDER BY day`;

const sportsSql = `SELECT sport, COUNT(*) AS fights
FROM \`fitfight-analytics.product.fights\`
WHERE starts_at >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 90 DAY)
GROUP BY sport
ORDER BY fights DESC`;

const eventsSql = `SELECT event_timestamp, event_name, user_id, fight_id,
       device.os, device.app_version, geo.city,
       (SELECT value.int_value FROM UNNEST(params)
        WHERE key = 'engagement_ms') AS engagement_ms
FROM \`fitfight-analytics.product.events\` TABLESAMPLE SYSTEM (0.02 PERCENT)
WHERE DATE(event_timestamp) = CURRENT_DATE('Europe/Paris')
ORDER BY event_timestamp DESC`;

/** One line of a query, for a list of jobs. */
export const oneLine = (sql: string) => sql.replace(/\s+/g, " ").trim();

/** The plan of the 90-day run: data.ts's stages, read over the 90 partitions the query keeps, so 90 rows come out. */
const activeStages: Stage[] = queryStages.map((stage) => ({
    ...stage,
    detail: stage.detail.replace("15 partitions", "90 partitions"),
    rowsOut: stage.rowsOut === 15 ? activeFightersPerDay.length : stage.rowsOut,
    rowsIn: stage.rowsIn === 15 ? activeFightersPerDay.length : stage.rowsIn,
    bytes: stage.bytes === 412 ? activeFightersPerDay.length * 18 : stage.bytes,
}));

const sportsStages: Stage[] = [
    { id: "S00", name: "Input", detail: "Reads fights, columns sport and starts_at", ms: 64, rowsIn: 640, rowsOut: 640, bytes: 14_212, spilled: false },
    { id: "S01", name: "Aggregate", detail: "COUNT(*) by sport", ms: 22, rowsIn: 640, rowsOut: fightsBySport.length, bytes: 168, spilled: false },
    { id: "S02", name: "Output", detail: "Sort by fights", ms: 4, rowsIn: fightsBySport.length, rowsOut: fightsBySport.length, bytes: 168, spilled: false },
];

// Today's events, a 0.02 percent sample of today's partition: the result with the richest profiles.
const todayPartition = eventPartitions[eventPartitions.length - 1];
const sampleRows = Math.round(todayPartition.rows * 0.0002 * 0.99);

/** How busy each hour of this Sunday was in Paris, from midnight to 18:42: long runs sync late in the morning. */
const hourWeights = [0.7, 0.35, 0.2, 0.15, 0.2, 0.45, 1.1, 2.0, 2.6, 2.9, 3.1, 2.8, 2.3, 1.9, 1.6, 1.7, 2.0, 2.5, 2.1];
const eventNames = [
    ["screen_view", 50],
    ["sync_completed", 17],
    ["fight_opened", 14],
    ["notification_opened", 9],
    ["fight_started", 3],
    ["sync_failed", 2],
] as const;
const appVersions = [
    ["3.0.2", 58],
    ["3.0.1", 23],
    ["2.9.8", 14],
    ["2.9.5", 5],
] as const;

function makeEvents(): ResultRow[] {
    const random = seeded(31_337);
    const people = fighters();
    const midnight = Date.parse(`${todayKey}T00:00:00+01:00`);
    const hours = hourWeights.map((weight, hour) => [hour, weight] as const);
    const rows: ResultRow[] = Array.from({ length: sampleRows }, () => {
        const hour = weighted(random, hours);
        const minutes = hour === 18 ? random() * 42 : random() * 60;
        const time = midnight + hour * 3_600_000 + minutes * 60_000;
        const name = weighted(random, eventNames);
        // A few people use the app a lot: the most active fighters show up often in any sample.
        const person = people[Math.floor(people.length * random() ** 2.4)];
        const signedIn = random() > 0.094;
        const ios = random() < 0.7;
        const aboutFight = name.startsWith("fight") || (name === "notification_opened" && random() < 0.6);
        const engagement = name === "screen_view" ? Math.round(Math.min(118_000, Math.max(420, Math.exp(8.66 + 0.78 * gauss(random))))) : null;
        return {
            event_timestamp: new Date(time).toISOString(),
            event_name: name,
            user_id: signedIn ? person.id : null,
            fight_id: aboutFight ? pick(random, fights).id : null,
            os: ios ? "iOS" : "Android",
            app_version: weighted(random, appVersions),
            city: random() < 0.04 ? null : person.city.name,
            engagement_ms: engagement,
        };
    });
    return rows.sort((a, b) => String(b.event_timestamp).localeCompare(String(a.event_timestamp)));
}

function gauss(random: () => number): number {
    const u = Math.max(random(), 1e-9);
    return Math.sqrt(-2 * Math.log(u)) * Math.cos(2 * Math.PI * random());
}

const eventsStages: Stage[] = [
    { id: "S00", name: "Input", detail: "Reads a 0.02 percent sample of today's partition, 8 columns", ms: 912, rowsIn: sampleRows, rowsOut: sampleRows, bytes: 1_196_412, spilled: false },
    { id: "S01", name: "Compute", detail: "Takes engagement_ms out of params", ms: 148, rowsIn: sampleRows, rowsOut: sampleRows, bytes: 1_204_118, spilled: false },
    { id: "S02", name: "Sort", detail: "Sort by event_timestamp, newest first", ms: 61, rowsIn: sampleRows, rowsOut: sampleRows, bytes: 1_204_118, spilled: false },
    { id: "S03", name: "Output", detail: "Writes the result", ms: 12, rowsIn: sampleRows, rowsOut: sampleRows, bytes: 1_204_118, spilled: false },
];

const sessionJob = (id: string, sql: string, minutesAgo: number, ms: number, bytesBilled: number, result: ResultId): Job => ({ id, by: "Marc", sql: oneLine(sql), status: "done", at: new Date(NOW - minutesAgo * 60_000).toISOString(), ms, bytesBilled, cached: false, result, kind: "owner" });

const activeBytes = queryStages[0].bytes;

export const results: Result[] = [
    {
        id: "active",
        title: "Active fighters per day",
        chartTitle: "Active fighters per day",
        sql: activeSql,
        columns: [
            { key: "day", type: "DATE", width: 168 },
            { key: "active_fighters", type: "INTEGER", width: 200 },
        ],
        rows: activeFightersPerDay.map((row) => ({ day: row.day, active_fighters: row.active_fighters })),
        job: sessionJob("bquxjob_6c1f02d9e4a7", activeSql, 2, 6_100, activeBytes, "active"),
        processed: activeBytes,
        billed: activeBytes,
        elapsedMs: 6_100,
        slotMs: 41_200,
        stages: activeStages,
        chart: { type: "line", x: "day", y: "active_fighters", agg: "sum", group: null },
        planNote: "Aggregate spilled to disk: the partial counts of 90 days did not fit in memory. APPROX_COUNT_DISTINCT, or fewer days, keeps it in memory.",
    },
    {
        id: "sports",
        title: "Fights by sport",
        chartTitle: "Fights started by sport, last 90 days",
        sql: sportsSql,
        columns: [
            { key: "sport", type: "STRING", width: 200 },
            { key: "fights", type: "INTEGER", width: 168 },
        ],
        rows: fightsBySport.map((row) => ({ sport: row.sport, fights: row.fights })),
        job: sessionJob("bquxjob_93ab5e70c218", sportsSql, 6, 900, minimumBilled, "sports"),
        processed: 14_212,
        billed: minimumBilled,
        elapsedMs: 900,
        slotMs: 410,
        stages: sportsStages,
        chart: { type: "bars", x: "sport", y: "fights", agg: "sum", group: null },
        planNote: "It read 14 KB, and BigQuery bills 10 MB at least for each table.",
    },
    {
        id: "events",
        title: "Today's events, a sample",
        chartTitle: "Events per hour today, in the sample",
        sql: eventsSql,
        columns: [
            { key: "event_timestamp", type: "TIMESTAMP", width: 176 },
            { key: "event_name", type: "STRING", width: 184 },
            { key: "user_id", type: "STRING", width: 176 },
            { key: "fight_id", type: "STRING", width: 156 },
            { key: "os", type: "STRING", width: 132 },
            { key: "app_version", type: "STRING", width: 140 },
            { key: "city", type: "STRING", width: 150 },
            { key: "engagement_ms", type: "INTEGER", width: 168 },
        ],
        rows: makeEvents(),
        job: sessionJob("bquxjob_2fe8d41b7a05", eventsSql, 11, 1_400, minimumBilled, "events"),
        processed: 1_196_412,
        billed: minimumBilled,
        elapsedMs: 1_400,
        slotMs: 2_200,
        stages: eventsStages,
        chart: { type: "line", x: "event_timestamp", y: "count", agg: "sum", group: null },
        planNote: "The sample read 1.1 MB of a 3.6 GB partition, so it bills the 10 MB minimum.",
    },
];
export const resultById = new Map(results.map((result) => [result.id, result]));

// The job history (12.8.1, Jobs) -------------------------------------------------------------------------------------

/** What BigQuery said when a run failed. data.ts names one error; the others failed for these reasons. */
const failures = [
    "Resources exceeded during query execution: Your project or organization exceeded the maximum disk and memory limit available for shuffle operations.",
    "Exceeded rate limits: too many concurrent queries for this project and region.",
    "Not found: Table fitfight-analytics:product.fights was not found in location EU.",
    "Exceeded rate limits: too many concurrent queries for this project and region.",
];
const whoOf = (by: string): Who => (by.startsWith("Claude") ? "agent" : by.startsWith("Scheduled") ? "scheduled" : "owner");

export const jobs: Job[] = (() => {
    let failure = 0;
    const history = warehouseJobs.map((job): Job => {
        const kind = whoOf(job.by);
        if (job.status === "failed") {
            // A query that fails is not billed, and nothing of it comes from the cache.
            return { ...job, kind, bytesBilled: 0, cached: false, error: job.error ?? failures[failure++ % failures.length] };
        }
        if (job.status === "cancelled") {
            return { ...job, kind, bytesBilled: 0, cached: false, note: `Cancelled before it ran: it would read ${Math.round(warehouseTables[0].bytes / GB)} GB, above the 10 GB cap.` };
        }
        return { ...job, kind };
    });
    return [results[0].job, results[1].job, results[2].job, ...history];
})();
export const jobById = new Map(jobs.map((job) => [job.id, job]));
/** The failed job of data.ts, the one with the misspelled column. */
export const failedJob = jobs.find((job) => job.error?.startsWith("Unrecognized name")) ?? jobs[0];

export const whoName: Record<Who, string> = { owner: "Marc", agent: "Agents", scheduled: "Scheduled" };
/** The three spenders keep one color each, in the cost bars and in the list. */
export const whoColor: Record<Who, string> = { owner: hues[0], agent: hues[3], scheduled: hues[6] };
/** "Claude (Admin charts)" reads better as its chat: "Claude, Admin charts". */
export function byLabel(by: string): { name: string; detail?: string } {
    const agent = /^Claude \((.+)\)$/.exec(by);
    if (agent) return { name: "Claude", detail: agent[1] };
    const scheduled = /^Scheduled: (.+)$/.exec(by);
    if (scheduled) return { name: "Scheduled", detail: scheduled[1] };
    return { name: by };
}

export type CostDay = { day: string; total: number; bytes: number; runs: number; parts: Record<Who, number> };
/** The cost of each of the last 14 days in Paris, split by who ran it: the same counting as the usage charts (36). */
export function costPerDay(list: Job[], days = 14): CostDay[] {
    const keys = Array.from({ length: days }, (_, i) => parisDay(NOW - (days - 1 - i) * 86_400_000));
    const byDay = new Map(keys.map((day) => [day, { day, total: 0, bytes: 0, runs: 0, parts: { owner: 0, agent: 0, scheduled: 0 } } as CostDay]));
    for (const job of list) {
        const entry = byDay.get(parisDay(job.at));
        if (!entry) continue;
        const cost = costOf(job.bytesBilled);
        entry.total += cost;
        entry.bytes += job.bytesBilled;
        entry.runs += 1;
        entry.parts[job.kind] += cost;
    }
    return keys.map((day) => byDay.get(day) as CostDay);
}

// Column profiles (12.8.1, after DuckDB and Snowflake) -----------------------------------------------------------------

export type Profile = {
    kind: "number" | "time" | "text";
    rows: number;
    nulls: number;
    distinct: number;
    /** Histogram for numbers and times. Times by hour within a day, by day beyond. */
    bins: { from: number; to: number; count: number }[];
    min: number | null;
    max: number | null;
    mean: number | null;
    median: number | null;
    /** Text: the values that come most, with their exact counts. */
    top: { value: string; count: number }[];
    /** A DATE column with one row for each day and none missing. */
    everyDay: boolean;
    /** The values themselves, for a result small enough to draw each one as a dot. */
    values: number[];
};

const timeOf = (value: string | number, type: ColType) => (type === "DATE" ? Date.parse(`${value}T00:00:00Z`) : Date.parse(String(value)));

const profileCache = new Map<string, Profile>();
export function profileOf(result: Result, column: ResultColumn): Profile {
    const key = `${result.id}.${column.key}`;
    const known = profileCache.get(key);
    if (known) return known;
    const values = result.rows.map((row) => row[column.key]);
    const present = values.filter((value): value is string | number => value !== null);
    const distinct = new Set(present).size;
    const kind: Profile["kind"] = column.type === "INTEGER" ? "number" : column.type === "STRING" ? "text" : "time";
    const profile: Profile = { kind, rows: values.length, nulls: values.length - present.length, distinct, bins: [], min: null, max: null, mean: null, median: null, top: [], everyDay: false, values: [] };
    if (kind === "text") {
        const counts = new Map<string, number>();
        for (const value of present) counts.set(String(value), (counts.get(String(value)) ?? 0) + 1);
        profile.top = [...counts.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0])).map(([value, count]) => ({ value, count }));
    } else {
        const numbers = present.map((value) => (kind === "number" ? Number(value) : timeOf(value, column.type))).sort((a, b) => a - b);
        profile.min = numbers[0] ?? null;
        profile.max = numbers[numbers.length - 1] ?? null;
        profile.mean = numbers.length ? numbers.reduce((sum, n) => sum + n, 0) / numbers.length : null;
        profile.median = numbers.length ? numbers[Math.floor(numbers.length / 2)] : null;
        if (numbers.length <= 12) profile.values = numbers;
        profile.bins = binsOf(numbers, kind === "time" && column.type === "TIMESTAMP" ? "hour" : kind === "time" ? "days" : "linear");
        if (column.type === "DATE" && profile.min !== null && profile.max !== null) profile.everyDay = distinct === present.length && (profile.max - profile.min) / 86_400_000 + 1 === distinct;
    }
    profileCache.set(key, profile);
    return profile;
}

function binsOf(sorted: number[], mode: "hour" | "days" | "linear"): { from: number; to: number; count: number }[] {
    if (!sorted.length) return [];
    const min = sorted[0];
    const max = sorted[sorted.length - 1];
    let edges: number[];
    if (mode === "hour") {
        const start = Math.floor(min / 3_600_000) * 3_600_000;
        const count = Math.max(1, Math.ceil((max + 1 - start) / 3_600_000));
        edges = Array.from({ length: count + 1 }, (_, i) => start + i * 3_600_000);
    } else if (mode === "days") {
        const days = Math.round((max - min) / 86_400_000) + 1;
        const per = Math.max(1, Math.ceil(days / 30));
        const count = Math.ceil(days / per);
        edges = Array.from({ length: count + 1 }, (_, i) => min + i * per * 86_400_000);
    } else {
        const count = Math.min(24, Math.max(1, new Set(sorted).size));
        const width = (max - min) / count || 1;
        edges = Array.from({ length: count + 1 }, (_, i) => min + i * width);
    }
    const bins = edges.slice(0, -1).map((from, i) => ({ from, to: edges[i + 1], count: 0 }));
    let at = 0;
    for (const value of sorted) {
        while (at < bins.length - 1 && value >= bins[at].to) at++;
        bins[at].count++;
    }
    return bins;
}

// Chart (12.8.1, after Hex and Mode) ---------------------------------------------------------------------------------

export type XKind = "time" | "number" | "category";
export type ChartPoint = { x: number; label: string; y: number; rows: number };
export type ChartSeries = { id: string; label: string; color: string; points: ChartPoint[] };
export type ChartData = { xKind: XKind; step: "hour" | "day" | "bin" | null; series: ChartSeries[]; categories: string[]; title: string; yName: string; xName: string; rows: number };

export const xKindOf = (type: ColType): XKind => (type === "STRING" ? "category" : type === "INTEGER" ? "number" : "time");
export const numberColumns = (result: Result) => result.columns.filter((column) => column.type === "INTEGER");
/** Columns that can split a chart into a few series: text with a handful of values. */
export const groupColumns = (result: Result, x: string) => result.columns.filter((column) => column.type === "STRING" && column.key !== x && profileOf(result, column).distinct <= 40 && profileOf(result, column).distinct >= 2);

/** The chart a result gets in one click (12.8.1): a time and a number give a line, a category and a number give bars, two numbers give a scatter. */
export function autoType(result: Result, x: string, y: string): ChartType {
    const kind = xKindOf(columnOf(result, x).type);
    if (kind === "category") return "bars";
    if (kind === "number" && y !== "count") return "scatter";
    return "line";
}

/** Why a type cannot draw these axes, or null when it can. */
export function typeBlocked(result: Result, spec: ChartSpec, type: ChartType): string | null {
    const kind = xKindOf(columnOf(result, spec.x).type);
    if (type === "line" && kind === "category") return "A line needs a time or a number across";
    if (type === "scatter" && kind === "category") return "A scatter needs a time or a number across";
    if (type === "scatter" && spec.y === "count") return "A scatter needs a number column up the side";
    return null;
}

export const columnOf = (result: Result, key: string) => result.columns.find((column) => column.key === key) ?? result.columns[0];

/** "Rows", "fights", "Average engagement_ms". */
export function yName(result: Result, spec: ChartSpec): string {
    if (spec.y === "count") return "Rows";
    const repeats = new Set(result.rows.map((row) => row[spec.x])).size < result.rows.length;
    if (!repeats || spec.type === "scatter") return spec.y;
    return spec.agg === "avg" ? `Average ${spec.y}` : `Sum of ${spec.y}`;
}

const chartCache = new Map<string, ChartData>();
export function chartOf(result: Result, spec: ChartSpec): ChartData {
    const key = `${result.id}|${spec.type}|${spec.x}|${spec.y}|${spec.agg}|${spec.group}`;
    const known = chartCache.get(key);
    if (known) return known;
    const xColumn = columnOf(result, spec.x);
    const xKind = xKindOf(xColumn.type);
    const groupKey = spec.group;
    // Groups: the three values that come most, the rest folded into "Other". Colors follow the value, not its rank on screen.
    let groups: { id: string; label: string; color: string; match: (value: string | number | null) => boolean }[] = [{ id: "all", label: yName(result, spec), color: hues[0], match: () => true }];
    if (groupKey) {
        const top = profileOf(result, columnOf(result, groupKey)).top;
        const kept = top.slice(0, top.length > 4 ? 3 : 4).map((item) => item.value);
        groups = kept.map((value, i) => ({ id: value, label: value, color: hues[i], match: (cell: string | number | null) => cell === value }));
        if (top.length > kept.length || profileOf(result, columnOf(result, groupKey)).nulls) groups.push({ id: "other", label: "Other", color: hues[7], match: (cell) => cell === null || !kept.includes(String(cell)) });
    }
    const rowsWithY = result.rows.filter((row) => row[spec.x] !== null && (spec.y === "count" || row[spec.y] !== null));
    const yOf = (row: ResultRow) => (spec.y === "count" ? 1 : Number(row[spec.y]));
    const groupOf = (row: ResultRow) => groups.find((group) => group.match(groupKey ? row[groupKey] : null)) ?? groups[groups.length - 1];

    let series: ChartSeries[];
    let categories: string[] = [];
    let step: ChartData["step"] = null;

    if (spec.type === "scatter") {
        series = groups.map((group) => ({
            id: group.id,
            label: group.label,
            color: group.color,
            points: rowsWithY.filter((row) => groupOf(row) === group).map((row) => {
                const x = xKind === "time" ? timeOf(row[spec.x] as string, xColumn.type) : Number(row[spec.x]);
                return { x, label: String(row[spec.x]), y: yOf(row), rows: 1 };
            }),
        }));
    } else if (xKind === "category") {
        const totals = new Map<string, number>();
        for (const row of rowsWithY) totals.set(String(row[spec.x]), (totals.get(String(row[spec.x])) ?? 0) + yOf(row));
        const ranked = [...totals.entries()].sort((a, b) => b[1] - a[1]).map(([label]) => label);
        categories = ranked.length > 12 ? [...ranked.slice(0, 11), "Other"] : ranked;
        const categoryOf = (row: ResultRow) => (categories.includes(String(row[spec.x])) ? String(row[spec.x]) : "Other");
        series = groups.map((group) => ({
            id: group.id,
            label: group.label,
            color: group.color,
            points: categories.map((category, index) => {
                const inside = rowsWithY.filter((row) => groupOf(row) === group && categoryOf(row) === category);
                return { x: index, label: category, y: aggregate(inside, yOf, spec), rows: inside.length };
            }),
        }));
    } else {
        // Time or number across: buckets, by hour or day for times, 20 even bins for numbers.
        const raw = rowsWithY.map((row) => (xKind === "time" ? timeOf(row[spec.x] as string, xColumn.type) : Number(row[spec.x])));
        const min = Math.min(...raw);
        const max = Math.max(...raw);
        let bucket: (value: number) => number;
        let edges: number[];
        if (xKind === "time" && xColumn.type === "TIMESTAMP" && max - min <= 2 * 86_400_000) {
            step = "hour";
            bucket = (value) => Math.floor(value / 3_600_000) * 3_600_000;
            edges = rangeOf(bucket(min), bucket(max), 3_600_000);
        } else if (xKind === "time") {
            step = "day";
            bucket = (value) => Math.floor(value / 86_400_000) * 86_400_000;
            edges = rangeOf(bucket(min), bucket(max), 86_400_000);
        } else {
            step = "bin";
            const width = (max - min) / 20 || 1;
            bucket = (value) => min + Math.min(19, Math.floor((value - min) / width)) * width;
            edges = Array.from({ length: 20 }, (_, i) => min + i * width);
        }
        series = groups.map((group) => {
            const inBucket = new Map<number, ResultRow[]>();
            rowsWithY.forEach((row, i) => {
                if (groupOf(row) !== group) return;
                const at = bucket(raw[i]);
                const list = inBucket.get(at);
                if (list) list.push(row);
                else inBucket.set(at, [row]);
            });
            return {
                id: group.id,
                label: group.label,
                color: group.color,
                // A count is 0 where nothing came. A sum or an average stays empty there: no row, no number.
                points: edges.flatMap((edge) => {
                    const inside = inBucket.get(edge) ?? [];
                    if (!inside.length && spec.y !== "count") return [];
                    return [{ x: edge, label: String(edge), y: aggregate(inside, yOf, spec), rows: inside.length }];
                }),
            };
        });
    }
    const data: ChartData = { xKind, step, series, categories, title: `${yName(result, spec)} by ${spec.x}${step === "hour" ? ", per hour" : ""}`, yName: yName(result, spec), xName: spec.x, rows: rowsWithY.length };
    chartCache.set(key, data);
    return data;
}

function aggregate(rows: ResultRow[], yOf: (row: ResultRow) => number, spec: ChartSpec): number {
    if (!rows.length) return 0;
    const sum = rows.reduce((total, row) => total + yOf(row), 0);
    return spec.agg === "avg" && spec.y !== "count" ? sum / rows.length : sum;
}

const rangeOf = (from: number, to: number, step: number) => Array.from({ length: Math.round((to - from) / step) + 1 }, (_, i) => from + i * step);

/** Notes the data carries for a day: the launch of FitFight 3.0. */
export const dayNotes = new Map(eventPartitions.filter((partition) => partition.note).map((partition) => [Date.parse(`${partition.day}T00:00:00Z`), partition.note as string]));
