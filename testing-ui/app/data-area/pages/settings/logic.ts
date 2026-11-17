// What the settings of a connection are made of, derived from the shared data: the groups of the sidebar, why the
// engine gave a tag, how read only holds for each kind of store, what completion learned, the tree of Redis keys for a
// split character, and the recent BigQuery runs against a cost cap. No React here: the five variants read it the same.
//
// Derived here, and worth moving into data.ts: the read-only facts of the connections that `connectionSettings` does
// not list (the kinds with no read-only user), the names completion learned on BigQuery, and the Kafka peek group.

import { hosts } from "../../../shared/data";
import {
    connectionSettings,
    connections,
    learnedUse,
    noteGroups,
    pgTables,
    pricePerTiB,
    qdrantCollection,
    scanKeys,
    vectorSearch,
    warehouseJobs,
    warehouseTables,
    type Connection,
    type StoreKind,
    type Tag,
} from "../../data";

/** The project and the machine whose engine keeps the settings (12.1: "kept for the project, on the host"). */
export const project = "FitFight";
export const hostName = hosts.home.name;

// The connections, grouped by kind of store, in the order of the spec --------------------------------------------------

export const kindGroups: { name: string; kinds: StoreKind[] }[] = [
    { name: "Postgres", kinds: ["postgres"] },
    { name: "Redis", kinds: ["redis"] },
    { name: "Buckets", kinds: ["s3"] },
    { name: "Warehouse", kinds: ["bigquery"] },
    { name: "Documents", kinds: ["mongodb", "dynamodb", "firestore"] },
    { name: "Search", kinds: ["meilisearch", "elasticsearch"] },
    { name: "Vectors", kinds: ["qdrant"] },
    { name: "Queues", kinds: ["sqs", "kafka"] },
];
export const grouped = kindGroups.map((group) => ({ name: group.name, items: connections.filter((connection) => group.kinds.includes(connection.kind)) }));
export const ordered: Connection[] = grouped.flatMap((group) => group.items);
export const groupOf = (kind: StoreKind) => kindGroups.find((group) => group.kinds.includes(kind))?.name ?? "";

/** Two connections share the name `fitfight`: the product tells them apart wherever a name stands alone. */
export const longName = (connection: Connection) => (connection.kind === "postgres" ? `${connection.name}, ${connection.product}` : connection.name);

// Tags (12.1) ---------------------------------------------------------------------------------------------------------

export const tags: Tag[] = ["local", "remote", "production"];

/** What each tag means for edits, in one line, as the table of 12.1 says it. */
export const tagRule: Record<Tag, string> = {
    local: "Edits on, and they wait for cmd-S.",
    remote: "Edits off until you turn them on.",
    production: "Edits off, asked again each time. A red border.",
};

function hostOf(connection: Connection): string {
    if (connection.kind === "bigquery" || connection.kind === "firestore") return "Google Cloud";
    if (connection.kind === "dynamodb") return "AWS in eu-west-3";
    const match = connection.address.match(/^[a-z+]+:\/\/(?:[^@/]*@)?([^:/,\s]+)/i);
    return match ? match[1] : connection.address.split(":")[0];
}

/** Why the engine gave the tag it found (12.1). */
export function foundReason(connection: Connection): string {
    if (connection.tag === "production") return `It comes from ${connection.source.file}, a file with prod in its name.`;
    if (connection.tag === "local") return connection.source.file === "compose.yaml" ? `It is the ${connection.source.key} service of compose.yaml.` : `Its host is ${hostOf(connection)}, this machine.`;
    const host = hostOf(connection);
    const labels = host.split(".");
    // A long cloud host reads better by its domain: "on neon.tech".
    const where = /^\d/.test(host) ? `at ${host}` : labels.length <= 2 ? `on ${host}` : `on ${labels.slice(-2).join(".")}`;
    return `It lives ${where}, not on this machine.`;
}

/** The defaults that follow a tag: edits (12.1), agents (12.11, question 4), naming the groups of a map (question 15). */
export const tagDefaults = (tag: Tag) => ({ edits: tag === "local", agents: tag !== "production", nameGroups: tag !== "production" });

// Edits and read only, for each kind of store (12.3, 12.6, 12.8) ------------------------------------------------------

/** What turning edits on allows, for each kind. */
export const editsAllow: Record<StoreKind, string> = {
    postgres: "Changes wait for cmd-S, then go in one transaction.",
    redis: "Set values and lifetimes, rename and delete keys.",
    s3: "Upload, rename, move and delete files.",
    bigquery: "Statements that write, like INSERT or CREATE TABLE, can run.",
    mongodb: "Change documents. Changes wait for cmd-S.",
    dynamodb: "Change items. Changes wait for cmd-S.",
    firestore: "Change documents. Changes wait for cmd-S.",
    meilisearch: "Change the settings of an index.",
    elasticsearch: "Change the settings and mappings of an index.",
    qdrant: "Delete points chosen with a lasso on the map.",
    sqs: "",
    kafka: "",
};
/** Short, for a grid cell or a list: what an edit is on this kind. */
export const editsNoun: Record<StoreKind, string> = {
    postgres: "rows",
    redis: "keys",
    s3: "files",
    bigquery: "tables",
    mongodb: "documents",
    dynamodb: "items",
    firestore: "documents",
    meilisearch: "index settings",
    elasticsearch: "index settings",
    qdrant: "points",
    sqs: "messages",
    kafka: "messages",
};

export type ReadOnly = {
    /** What the credential is called on this kind: "Read-only user", "Search key". */
    noun: string;
    /** Found in the project's files. */
    found?: { who: string; role?: string; source?: string };
    /** How read only holds, with it or without it. */
    how: string;
    /** What to paste to add one. Absent when the kind cannot have one. */
    paste?: string;
    /** Said in orange: a credential that reaches further than it should. */
    warning?: string;
    /** Queues: no edits at all, the engine only peeks (12.8.5). */
    always?: boolean;
};

export function readOnlyOf(connection: Connection): ReadOnly {
    const given = connectionSettings[connection.id];
    const found = given?.readOnlyUser ? { who: given.readOnlyUser, source: given.readOnlySource } : undefined;
    switch (connection.kind) {
        case "postgres":
            return {
                noun: "Read-only user",
                found,
                how: found ? "Used while edits are off, and each session starts read only, so Postgres itself refuses a write." : "While edits are off, every session starts read only, so Postgres itself refuses a write.",
                paste: "postgresql://reader:password@host:5432/database",
            };
        case "redis":
            return found
                ? { noun: "Read-only token", found, how: "Used while edits are off: Upstash itself refuses a write made with it.", paste: "A read-only token or a redis:// address" }
                : { noun: "Read-only user", how: "The engine refuses each command marked write, in the console too.", paste: "redis://reader:password@localhost:6379" };
        case "s3":
            return { noun: "Read-only key", how: "Without one, the engine sends only reads: list, download and signed links.", paste: "Access key ID:secret, with read permissions only" };
        case "bigquery":
            return { noun: "Read-only account", found: { who: "analytics-reader", role: "BigQuery Data Viewer", source: `${connection.source.file} · ${connection.source.key}` }, how: "Its role can only read. The free dry run also names each statement, and anything but a read is refused." };
        case "mongodb":
            return { noun: "Read-only user", found, how: "Used while edits are off: MongoDB refuses its writes, and the engine sends only find, aggregate and count.", paste: "mongodb+srv://reader:password@host/database" };
        case "dynamodb":
            return { noun: "Read-only key", how: "Without one, the engine sends only get, query and scan.", paste: "Access key ID:secret, with read permissions only" };
        case "firestore":
            return {
                noun: "Read-only account",
                how: "The engine sends only reads.",
                warning: "It reads with the service account of firebase.json, an admin key that skips the project's security rules.",
                paste: "The JSON of a service account with the Datastore Viewer role",
            };
        case "meilisearch":
            return { noun: "Search key", found, how: "Meilisearch refuses every write made with it. Edits use the master key.", paste: "A search key" };
        case "elasticsearch":
            return { noun: "Read-only API key", how: "Without one, the engine sends only read and search requests.", paste: "An API key with the read privilege" };
        case "qdrant":
            return { noun: "Read-only key", found, how: "Used while edits are off: Qdrant refuses every write made with it.", paste: "A read-only API key" };
        case "sqs":
            return { noun: "Read only", how: "The engine only peeks: every message stays in the queue for the app.", always: true };
        case "kafka":
            return { noun: "Read only", how: "The engine reads with its own consumer group, pitwall-browser, so the app's groups never move.", always: true };
    }
}

/** What a pasted credential shows once kept: the user of an address, or the last four characters of a key (12.9). */
export function maskPasted(text: string): string {
    const user = text.match(/^[a-z+]+:\/\/([^:@/]+)[:@]/i);
    if (user) return user[1];
    const key = text.replace(/\s/g, "").split(":")[0];
    return `••••${key.slice(-4)}`;
}

// Completion: what it learned (12.7, point 4) ---------------------------------------------------------------------------

export type Learned = { tables: number; columns: number; values: number; since: string; first: string[]; example: { typed: string; slot: string; pick: string; why: string } };

const topBy = (record: Record<string, number>, count: number) =>
    Object.entries(record)
        .sort((a, b) => b[1] - a[1])
        .slice(0, count)
        .map(([name]) => name);

/** What completion learned on a connection, and the names it now puts first. Null: it never connected, so nothing yet. */
export function learnedOf(connection: Connection): Learned | null {
    const given = connectionSettings[connection.id]?.learned;
    if (!given) return null;
    if (connection.kind === "bigquery")
        return {
            ...given,
            first: ["events", "daily_active_fighters", "event_timestamp", "event_name", "device.app_version", "'sync_failed'"],
            example: { typed: "ev", slot: "FROM", pick: "events", why: "You read it most, 31 times this month" },
        };
    const tables = topBy(Object.fromEntries(Object.entries(learnedUse.tables).map(([name, use]) => [name, use.uses])), connection.tag === "production" ? 4 : 3);
    const columns = topBy(learnedUse.columns, 2).map((name) => name.split(".")[1]);
    const values = connection.tag === "production" || given.values === 0 ? [] : Object.keys(learnedUse.values["fights.status"]).map((value) => `'${value}'`);
    return {
        ...given,
        first: [...tables, ...columns, ...topBy(learnedUse.functions, 1), ...values],
        example: { typed: "f", slot: "FROM", pick: "fights", why: `You used it ${learnedUse.tables.fights.last}` },
    };
}

/** The tables the completion menu offers after FROM, ranked by what was learned, or by the schema once forgotten. */
export function fromMenu(learned: boolean, production: boolean): { name: string; estimate: number; why?: string }[] {
    const tables = pgTables.filter((table) => table.kind === "table" && table.name.startsWith("f"));
    const rest = pgTables.filter((table) => table.kind === "table" && !table.name.startsWith("f"));
    const all = [...tables, ...rest].slice(0, 6);
    const estimate = (name: string) => pgTables.find((table) => table.name === name)?.estimate[production ? "production" : "local"] ?? 0;
    if (!learned) return [...all].sort((a, b) => a.name.localeCompare(b.name)).map((table) => ({ name: table.name, estimate: estimate(table.name) }));
    return [...all]
        .sort((a, b) => (learnedUse.tables[b.name]?.uses ?? 0) - (learnedUse.tables[a.name]?.uses ?? 0))
        .map((table) => ({ name: table.name, estimate: estimate(table.name), why: learnedUse.tables[table.name] ? `You used it ${learnedUse.tables[table.name].last}` : undefined }));
}

// Statement timeout and signed links ----------------------------------------------------------------------------------

export const timeouts = [
    { id: "10", label: "10 s" },
    { id: "30", label: "30 s" },
    { id: "120", label: "2 min" },
    { id: "600", label: "10 min" },
];
export const linkLives = [
    { id: "900", label: "15 min" },
    { id: "3600", label: "1 hour" },
    { id: "86400", label: "1 day" },
    { id: "604800", label: "7 days" },
];
export const lifeWord = (seconds: number) => linkLives.find((life) => Number(life.id) === seconds)?.label ?? `${seconds} s`;
export const timeoutWord = (seconds: number) => timeouts.find((time) => Number(time.id) === seconds)?.label ?? `${seconds} s`;

// The cost cap of a warehouse (12.8.1) ------------------------------------------------------------------------------------

const GB = 1024 ** 3;
export const caps = [1, 5, 10, 50, 200].map((gb) => ({ id: String(gb * GB), label: `${gb} GB` }));
export const capWord = (bytes: number) => `${Math.round(bytes / GB)} GB`;
export const costOf = (bytes: number) => (bytes / 1024 ** 4) * pricePerTiB;

/** The runs of the last days, oldest first: bytes billed, and whether it came from the cache. */
export const recentRuns = [...warehouseJobs].reverse().map((job) => ({ id: job.id, bytes: job.bytesBilled, cached: job.cached, by: job.by, sql: job.sql, status: job.status }));
/** The one run that asked first: a `SELECT *` on the whole events table, cancelled at the ask. */
const eventsTable = warehouseTables.find((table) => table.name === "events");
export const askedRun = { sql: "SELECT * FROM `fitfight-analytics.product.events`", bytes: eventsTable?.bytes ?? 0 };
export const runsAbove = (cap: number) => recentRuns.filter((run) => run.bytes > cap).length;

// Redis keys split on a character (12.6, 12.11 question 9) ---------------------------------------------------------------

let firstBatch: string[] | null = null;
/** The first batch of the walk, 1,000 keys: what the engine guesses the split character from. */
export function firstKeys(): string[] {
    if (!firstBatch) firstBatch = scanKeys(0, 1000).keys.map((key) => key.name);
    return firstBatch;
}

export type KeyFolder = { name: string; count: number; children: { name: string; count: number; leaf: boolean }[] };
export type KeyTree = { folders: KeyFolder[]; leaves: string[]; split: number; total: number };

/** The tree the walk builds from the first batch, split on `splitter`. Folders sort by how many keys they hold. */
export function keyTree(splitter: string): KeyTree {
    const keys = firstKeys();
    const folders = new Map<string, { count: number; children: Map<string, { count: number; leaf: boolean }> }>();
    const leaves: string[] = [];
    let split = 0;
    for (const key of keys) {
        const parts = splitter ? key.split(splitter) : [key];
        if (parts.length < 2) {
            leaves.push(key);
            continue;
        }
        split++;
        const folder = folders.get(parts[0]) ?? { count: 0, children: new Map() };
        folder.count++;
        const child = folder.children.get(parts[1]) ?? { count: 0, leaf: parts.length === 2 };
        child.count++;
        child.leaf = child.leaf && parts.length === 2;
        folder.children.set(parts[1], child);
        folders.set(parts[0], folder);
    }
    return {
        folders: [...folders.entries()]
            .map(([name, folder]) => ({
                name,
                count: folder.count,
                children: [...folder.children.entries()].map(([child, value]) => ({ name: child, count: value.count, leaf: value.leaf })).sort((a, b) => b.count - a.count),
            }))
            .sort((a, b) => b.count - a.count),
        leaves,
        split,
        total: keys.length,
    };
}

// Vectors: the groups of the map (12.8.4) -------------------------------------------------------------------------------

export const groupNames = noteGroups.map((group) => group.name);
/** Ten payloads of each group go to the vendor to name it. */
export const namingSample = noteGroups.length * 10;
export const embedding = { model: vectorSearch.model, key: vectorSearch.key, foundIn: qdrantCollection.vectors[0].foundIn, size: qdrantCollection.vectors[0].size };

// States a screenshot can ask for -----------------------------------------------------------------------------------------

export type Ask = { kind: "edits" | "leave" | "forget"; id: string; tag?: Tag };
export type ShotState = { id: string; retag?: Tag; ask?: Ask["kind"]; adding?: boolean; splitter?: string; cap?: number; forgotten?: boolean };

export const shotStates: Record<string, ShotState> = {
    production: { id: "pg-prod" },
    retagged: { id: "pg-local", retag: "production" },
    "edits-ask": { id: "pg-prod", ask: "edits" },
    "leave-production": { id: "pg-prod", ask: "leave" },
    forget: { id: "pg-local", ask: "forget" },
    forgotten: { id: "pg-local", forgotten: true },
    warehouse: { id: "bigquery" },
    "cap-low": { id: "bigquery", cap: 5 * GB },
    redis: { id: "redis-upstash" },
    "redis-slash": { id: "redis-upstash", splitter: "/" },
    vectors: { id: "qdrant" },
    bucket: { id: "s3-exports" },
    r2: { id: "r2-media" },
    documents: { id: "mongo" },
    dynamodb: { id: "dynamo" },
    firestore: { id: "firestore" },
    search: { id: "meili" },
    elastic: { id: "elastic", adding: true },
    queues: { id: "sqs" },
    kafka: { id: "kafka" },
    "not-running": { id: "pg-test" },
    password: { id: "pg-preview" },
    failed: { id: "pg-staging" },
};
