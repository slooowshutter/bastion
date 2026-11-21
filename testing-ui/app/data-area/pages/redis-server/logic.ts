// The Redis server page without React: the facts of each server, the console's commands and their help, and the
// small pieces of data this page derives from data.ts (named in the report so they can move there).

import { hues } from "../../kit";
import {
    NOW,
    connectionById,
    connectionSettings,
    hash,
    keyValue,
    monitorLine,
    notableKeys,
    pubsubChannels,
    pubsubMessage,
    redisCommands,
    redisServer,
    scanKeys,
    seeded,
    type Connection,
    type RedisKeyRow,
    type RedisType,
    type RedisValue,
} from "../../data";

export type ConnId = "redis-upstash" | "redis-local";
export const redisConnections: ConnId[] = ["redis-upstash", "redis-local"];
export const connectionOf = (id: ConnId): Connection => connectionById.get(id) as Connection;

// Words and colors of the page ---------------------------------------------------------------------------------------

export const typeWord: Record<RedisType, string> = { string: "string", hash: "hash", list: "list", set: "set", zset: "sorted set", stream: "stream", "ReJSON-RL": "JSON" };

/** One hue per prefix of the memory, in the order of the walk's result (biggest first). */
export function prefixHue(index: number): string {
    return hues[index % hues.length];
}

/** 48,211 microseconds -> "48.2 ms", as the slow log reads best. */
export const micros = (value: number) => `${(value / 1000).toFixed(1)} ms`;

/** A time of the content: "now" of data.ts plus what has passed since the page opened. HH:MM:SS in Paris. */
export function clock(ms: number, withMs = false): string {
    const text = new Date(ms).toLocaleTimeString("en-GB", { timeZone: "Europe/Paris", hour: "2-digit", minute: "2-digit", second: "2-digit" });
    return withMs ? `${text}.${String(Math.floor(ms % 1000)).padStart(3, "0")}` : text;
}

// The facts of a server ----------------------------------------------------------------------------------------------

export type ClientGroup = { name: string; addr: string; count: number; blocked: number; what: string };
export type SlowEntry = (typeof redisServer.slowlog)[number];
export type Prefix = { prefix: string; keys: number; bytes: number };

export type ServerFacts = {
    id: ConnId;
    connection: Connection;
    product: string;
    where: string;
    mode: string;
    uptime: string;
    memory: { used: number; peak: number; max: number; policy: string; note: string; fragmentation: number };
    hits: number;
    misses: number;
    opsPerSecond: number;
    clients: { connected: number; blocked: number; max: number; groups: ClientGroup[] };
    databases: { db: number; keys: number; withTtl: number; avgTtlSeconds: number }[];
    slowlog: SlowEntry[];
    slowerThan: number;
    /** What a full walk of db0 finds: the memory of each prefix, biggest first. */
    prefixes: Prefix[];
    /** The keys a walk reads (db0). */
    walkTotal: number;
    readOnly: boolean;
    /** Why it is read only, said once. */
    readOnlyBy: string | null;
};

/**
 * Who is connected to the Upstash Redis, as CLIENT LIST names them. Derived here: data.ts gives the count (38, 4 blocked)
 * and the names in the slow log; the split is this page's.
 */
const upstashClients: ClientGroup[] = [
    { name: "web", addr: "10.0.3.11", count: 14, blocked: 0, what: "The Next.js app: sessions and rate limits" },
    { name: "worker", addr: "10.0.4.7", count: 10, blocked: 4, what: "BullMQ workers of strava-sync. The blocked ones wait for a job" },
    { name: "standings-api", addr: "10.0.3.18", count: 8, blocked: 0, what: "Reads the leaderboards" },
    { name: "cron", addr: "10.0.3.25", count: 3, blocked: 0, what: "Nightly totals and the weekly email" },
    { name: "analytics-sink", addr: "10.0.5.2", count: 2, blocked: 0, what: "Reads events:activity for BigQuery" },
    { name: "pitwall", addr: "82.65.14.201", count: 1, blocked: 0, what: "This screen" },
];

const upstash: ServerFacts = {
    id: "redis-upstash",
    connection: connectionOf("redis-upstash"),
    product: redisServer.version,
    where: redisServer.host,
    mode: redisServer.mode,
    uptime: `${redisServer.uptimeDays} days`,
    memory: { ...redisServer.memory, note: redisServer.policyNote },
    hits: redisServer.hits,
    misses: redisServer.misses,
    opsPerSecond: redisServer.opsPerSecond,
    clients: { ...redisServer.clients, max: redisServer.clients.maxClients, groups: upstashClients },
    databases: redisServer.databases,
    slowlog: redisServer.slowlog,
    slowerThan: 10_000,
    prefixes: [...redisServer.prefixes].sort((a, b) => b.bytes - a.bytes),
    walkTotal: redisServer.databases[0].keys,
    readOnly: true,
    readOnlyBy: connectionSettings["redis-upstash"]?.readOnlyUser ?? null,
};

/**
 * The Local Valkey of compose.yaml, once started: the same app's keys, fewer of them (the first 2,418 keys of the walk),
 * no memory limit, and an empty slow log. Derived here: data.ts has no facts for it, since it is not running.
 */
const localKeyCount = 2_418;
let localKeysMade: RedisKeyRow[] | null = null;
export function localKeys(): RedisKeyRow[] {
    localKeysMade ??= scanKeys(0, localKeyCount, 0).keys;
    return localKeysMade;
}

function prefixOf(name: string): string {
    const at = name.indexOf(":");
    return at < 0 ? name : name.slice(0, at + 1);
}

let localFactsMade: Omit<ServerFacts, "hits" | "misses" | "uptime"> | null = null;
function localBase(): Omit<ServerFacts, "hits" | "misses" | "uptime"> {
    if (localFactsMade) return localFactsMade;
    const keys = localKeys();
    const sizes = new Map<string, Prefix>();
    for (const key of keys) {
        const prefix = prefixOf(key.name);
        const entry = sizes.get(prefix) ?? { prefix, keys: 0, bytes: 0 };
        entry.keys += 1;
        entry.bytes += key.bytes;
        sizes.set(prefix, entry);
    }
    const prefixes = [...sizes.values()].sort((a, b) => b.bytes - a.bytes);
    const used = prefixes.reduce((sum, item) => sum + item.bytes, 0) + 1_021_184;
    const withTtl = keys.filter((key) => key.ttl !== null);
    localFactsMade = {
        id: "redis-local",
        connection: connectionOf("redis-local"),
        product: "Valkey 8.1.1",
        where: "Docker, the compose service redis",
        mode: "standalone",
        memory: { used, peak: Math.round(used * 1.03), max: 0, policy: "noeviction", fragmentation: 1.12, note: "No limit is set, so Valkey grows until Docker runs out of memory. Then, with noeviction, it refuses every write and keeps every key." },
        opsPerSecond: 38,
        clients: {
            connected: 3,
            blocked: 1,
            max: 10_000,
            groups: [
                { name: "web", addr: "172.18.0.1", count: 1, blocked: 0, what: "next dev, on this machine" },
                { name: "worker", addr: "172.18.0.4", count: 1, blocked: 1, what: "The strava-sync worker, waiting for a job" },
                { name: "pitwall", addr: "172.18.0.1", count: 1, blocked: 0, what: "This screen" },
            ],
        },
        databases: [{ db: 0, keys: keys.length, withTtl: withTtl.length, avgTtlSeconds: Math.round(withTtl.reduce((sum, key) => sum + (key.ttl ?? 0), 0) / Math.max(1, withTtl.length)) }],
        slowlog: [],
        slowerThan: 10_000,
        prefixes,
        walkTotal: keys.length,
        readOnly: false,
        readOnlyBy: null,
    };
    return localFactsMade;
}

/** The facts as INFO gives them, `seconds` after the page opened (or after the Local server started). */
export function serverFacts(id: ConnId, seconds: number, flushed = false): ServerFacts {
    if (id === "redis-upstash") {
        // Every two seconds INFO is read again: the counters move a little, as on a real server.
        const tick = Math.floor(seconds / 2);
        const random = seeded(tick * 131 + 5);
        return {
            ...upstash,
            hits: upstash.hits + tick * 760 + Math.floor(random() * 40),
            misses: upstash.misses + tick * 47,
            opsPerSecond: tick === 0 ? upstash.opsPerSecond : Math.round(upstash.opsPerSecond + (random() - 0.5) * 70),
            memory: { ...upstash.memory, used: tick === 0 ? upstash.memory.used : upstash.memory.used + Math.round((random() - 0.4) * 180_000) },
        };
    }
    const base = localBase();
    const reads = Math.floor(seconds * 36);
    if (flushed) return { ...base, hits: Math.floor(reads * 0.2), misses: reads - Math.floor(reads * 0.2), uptime: lifetimeWords(seconds), memory: { ...base.memory, used: 1_021_184, peak: base.memory.peak }, databases: [{ db: 0, keys: 0, withTtl: 0, avgTtlSeconds: 0 }], prefixes: [], walkTotal: 0 };
    return { ...base, hits: Math.floor(reads * 0.89), misses: reads - Math.floor(reads * 0.89), uptime: lifetimeWords(seconds) };
}

function lifetimeWords(seconds: number): string {
    return seconds < 60 ? `${Math.max(1, Math.floor(seconds))} s` : seconds < 3600 ? `${Math.floor(seconds / 60)} min` : `${Math.floor(seconds / 3600)} h`;
}

/** What the policy does when memory is full, in a few words, for the dense views. */
export function policyShort(policy: string): string {
    const words: Record<string, string> = {
        "allkeys-lru": "drops the keys used least recently when full",
        "allkeys-lfu": "drops the keys used least often when full",
        "volatile-lru": "drops keys with a lifetime, least recently used first",
        "volatile-ttl": "drops the keys closest to their end",
        noeviction: "refuses writes when full",
    };
    return words[policy] ?? "decides what goes when full";
}

export const hitRate = (facts: ServerFacts) => (facts.hits + facts.misses ? facts.hits / (facts.hits + facts.misses) : null);

// Find big keys: the walk -------------------------------------------------------------------------------------------

/** How long a whole walk takes on screen: long enough to see it work and stop it. */
export const walkSeconds: Record<ConnId, number> = { "redis-upstash": 9, "redis-local": 1.4 };

/** One step of the walk: reads keys from `cursor` up to `until`, a SCAN batch of 1,000 at a time, and keeps the 50 biggest. */
export function walkStep(id: ConnId, cursor: number, until: number, top: RedisKeyRow[]): { cursor: number; top: RedisKeyRow[] } {
    const next = [...top];
    let at = cursor;
    while (at < until) {
        const count = Math.min(1000, until - at);
        const keys = id === "redis-local" ? localKeys().slice(at, at + count) : scanKeys(at, count, 0).keys;
        for (const key of keys) {
            // SCAN can give a key twice: the list keeps it once.
            if ((next.length < 50 || key.bytes > next[next.length - 1].bytes) && !next.some((item) => item.name === key.name)) {
                let place = next.length;
                while (place > 0 && next[place - 1].bytes < key.bytes) place--;
                next.splice(place, 0, key);
                if (next.length > 50) next.pop();
            }
        }
        at += count;
    }
    return { cursor: at, top: next };
}

// Keys: what a name holds ------------------------------------------------------------------------------------------

const families: { pattern: RegExp; type: RedisType; ttl: [number, number] | null; bytes: [number, number] }[] = [
    { pattern: /^session:[0-9a-f]{16}$/, type: "hash", ttl: [600, 2_592_000], bytes: [180, 420] },
    { pattern: /^cache:profile:[0-9a-f-]{16,36}$/, type: "string", ttl: [60, 3_600], bytes: [400, 1_800] },
    { pattern: /^cache:fight:[0-9a-f]{8}:(standings|members|summary)$/, type: "ReJSON-RL", ttl: [30, 900], bytes: [600, 8_000] },
    { pattern: /^ratelimit:api:[\d.]+$/, type: "string", ttl: [1, 60], bytes: [48, 64] },
    { pattern: /^ratelimit:strava:athlete:\d+$/, type: "string", ttl: [10, 900], bytes: [48, 64] },
    { pattern: /^bull:strava-sync:\d+$/, type: "hash", ttl: null, bytes: [600, 2_600] },
    { pattern: /^presence:fight:[0-9a-f]{8}$/, type: "set", ttl: [30, 300], bytes: [90, 400] },
];

/** The type, lifetime and size of a key, or null when there is no such key. */
export function keyInfo(name: string): RedisKeyRow | null {
    const notable = notableKeys.find((key) => key.name === name);
    if (notable) return notable;
    const family = families.find((item) => item.pattern.test(name));
    if (!family) return null;
    const random = seeded(hash(name));
    const between = (range: [number, number]) => Math.floor(range[0] + random() * (range[1] - range[0]));
    return { name, type: family.type, ttl: family.ttl ? between(family.ttl) : null, bytes: between(family.bytes) };
}

/** A glob of Redis (`session:*`, `standings:?`) as a test. */
export function globTest(pattern: string): (text: string) => boolean {
    const source = pattern.replace(/[.+^${}()|\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\?/g, ".");
    try {
        const regex = new RegExp(`^${source}$`);
        return (text) => regex.test(text);
    } catch {
        return (text) => text === pattern;
    }
}
export const isPattern = (text: string) => /[*?[]/.test(text);

// Pub/Sub and MONITOR -------------------------------------------------------------------------------------------------

export type PubMessage = { seq: number; channel: string; via: string; at: number; message: string };

/** The stream of everything the app publishes: one message every 600 to 900 ms. Local publishes the same kinds, slower. */
export function published(id: ConnId, index: number): { channel: string; message: string; gap: number } {
    const message = pubsubMessage(index + (id === "redis-local" ? 50_000 : 0));
    const gap = 600 + Math.floor(seeded(index * 13 + 1)() * 300) + (id === "redis-local" ? 900 : 0);
    return { channel: message.channel, message: message.message, gap };
}

export type MonitorLine = { seq: number; at: number; db: string; addr: string; command: string; args: string[] };

/** A line of MONITOR, read into its parts: the command first, then its arguments without the quotes. */
export function monitorEntry(index: number, at: number): MonitorLine {
    const line = monitorLine(index);
    const match = /^[\d.]+ \[(\d+) ([^\]]+)\] (.*)$/.exec(line);
    const words = [...(match?.[3] ?? line).matchAll(/"((?:[^"\\]|\\.)*)"/g)].map((item) => item[1]);
    return { seq: index, at, db: match?.[1] ?? "0", addr: match?.[2] ?? "", command: words[0] ?? "", args: words.slice(1) };
}

// The console: commands and their help (COMMAND DOCS) ----------------------------------------------------------------

export type CommandDoc = { name: string; args: string; summary: string; group: string; write: boolean; since: string; complexity: string; asks?: boolean };

/**
 * The commands of the console. data.ts gives most of them; these few are this page's, with the summaries Redis itself
 * gives, so the console can show its server, clients and slow log, and ask before the dangerous ones.
 */
const extraCommands: CommandDoc[] = [
    { name: "PING", args: "[message]", summary: "Returns the server's liveliness response.", group: "connection", write: false, since: "1.0.0", complexity: "O(1)" },
    { name: "DBSIZE", args: "", summary: "Returns the number of keys in the database.", group: "server", write: false, since: "1.0.0", complexity: "O(1)" },
    { name: "EXISTS", args: "key [key ...]", summary: "Determines whether one or more keys exist.", group: "generic", write: false, since: "1.0.0", complexity: "O(N) where N is the number of keys to check." },
    { name: "HLEN", args: "key", summary: "Returns the number of fields in a hash.", group: "hash", write: false, since: "2.0.0", complexity: "O(1)" },
    { name: "SCARD", args: "key", summary: "Returns the number of members in a set.", group: "set", write: false, since: "1.0.0", complexity: "O(1)" },
    { name: "ZCARD", args: "key", summary: "Returns the number of members in a sorted set.", group: "sorted-set", write: false, since: "1.2.0", complexity: "O(1)" },
    { name: "XLEN", args: "key", summary: "Return the number of messages in a stream.", group: "stream", write: false, since: "5.0.0", complexity: "O(1)" },
    { name: "SLOWLOG GET", args: "[count]", summary: "Returns the slow log's entries.", group: "server", write: false, since: "2.2.12", complexity: "O(N) where N is the number of entries returned" },
    { name: "CLIENT LIST", args: "[TYPE <NORMAL | MASTER | REPLICA | PUBSUB>]", summary: "Lists open connections.", group: "connection", write: false, since: "2.4.0", complexity: "O(N) where N is the number of client connections" },
    { name: "CONFIG GET", args: "parameter [parameter ...]", summary: "Returns the effective values of configuration parameters.", group: "server", write: false, since: "2.0.0", complexity: "O(N) when N is the number of configuration parameters provided" },
    { name: "CONFIG SET", args: "parameter value [parameter value ...]", summary: "Sets configuration parameters in-flight.", group: "server", write: true, since: "2.0.0", complexity: "O(N) when N is the number of configuration parameters provided", asks: true },
    { name: "FLUSHALL", args: "[ASYNC | SYNC]", summary: "Removes all keys from all databases.", group: "server", write: true, since: "1.0.0", complexity: "O(N) where N is the total number of keys in all databases", asks: true },
    { name: "EVAL", args: "script numkeys [key [key ...]] [arg [arg ...]]", summary: "Executes a server-side Lua script.", group: "scripting", write: true, since: "2.6.0", complexity: "Depends on the script that is executed." },
    { name: "EVAL_RO", args: "script numkeys [key [key ...]] [arg [arg ...]]", summary: "Executes a read-only server-side Lua script.", group: "scripting", write: false, since: "7.0.0", complexity: "Depends on the script that is executed." },
    { name: "SUBSCRIBE", args: "channel [channel ...]", summary: "Listens for messages published to channels.", group: "pubsub", write: false, since: "2.0.0", complexity: "O(N) where N is the number of channels to subscribe to." },
    { name: "PSUBSCRIBE", args: "pattern [pattern ...]", summary: "Listens for messages published to channels that match one or more patterns.", group: "pubsub", write: false, since: "2.0.0", complexity: "O(N) where N is the number of patterns to subscribe to." },
    { name: "MONITOR", args: "", summary: "Listens for all requests received by the server in real-time.", group: "server", write: false, since: "1.0.0", complexity: "" },
];

export const commands: CommandDoc[] = [...redisCommands.map((command) => ({ ...command, asks: command.name === "FLUSHDB" || command.name === "KEYS" })), ...extraCommands].sort((a, b) => a.name.localeCompare(b.name));
const containers = new Set(commands.filter((command) => command.name.includes(" ")).map((command) => command.name.split(" ")[0]));

export const groupWord: Record<string, string> = { string: "String", hash: "Hash", list: "List", set: "Set", "sorted-set": "Sorted set", stream: "Stream", json: "JSON", generic: "Keys", server: "Server", connection: "Connection", scripting: "Scripting", pubsub: "Pub/Sub" };

/** The words of a command line, quotes kept together. `open` is true when the line ends inside a word. */
export function words(line: string): { list: string[]; open: boolean } {
    const list: string[] = [];
    let current = "";
    let quote: string | null = null;
    let started = false;
    for (const char of line) {
        if (quote) {
            if (char === quote) quote = null;
            else current += char;
        } else if (char === '"' || char === "'") {
            quote = char;
            started = true;
        } else if (/\s/.test(char)) {
            if (started) list.push(current);
            current = "";
            started = false;
        } else {
            current += char;
            started = true;
        }
    }
    if (started) list.push(current);
    return { list, open: started };
}

/** The command a line starts with, and how many of its words make the name (two for XINFO GROUPS). */
export function commandOf(list: string[]): { doc: CommandDoc | null; nameWords: number } {
    const first = (list[0] ?? "").toUpperCase();
    const two = `${first} ${(list[1] ?? "").toUpperCase()}`;
    const double = commands.find((command) => command.name === two);
    if (double) return { doc: double, nameWords: 2 };
    return { doc: commands.find((command) => command.name === first) ?? null, nameWords: 1 };
}

/** The arguments of a signature at the top level: `key start stop [REV] [LIMIT offset count]`. */
export function argParts(args: string): string[] {
    const parts: string[] = [];
    let depth = 0;
    let current = "";
    for (const char of args) {
        if (char === "[" || char === "<") depth++;
        if (char === "]" || char === ">") depth--;
        if (char === " " && depth === 0) {
            if (current) parts.push(current);
            current = "";
        } else current += char;
    }
    if (current) parts.push(current);
    return parts;
}

/** Which part of the signature the caret is in, for the help: the index into `argParts`, or -1 past the end. */
export function argAt(doc: CommandDoc, typed: string[], open: boolean, nameWords: number): number {
    const parts = argParts(doc.args);
    const index = typed.length - nameWords - (open ? 1 : 0);
    if (index < 0) return -2;
    const required = parts.filter((part) => !part.startsWith("[")).length;
    if (index < required) return parts.findIndex((_, at) => parts.slice(0, at + 1).filter((part) => !part.startsWith("[")).length === index + 1);
    const word = open ? (typed[typed.length - 1] ?? "").toUpperCase() : "";
    const optional = word ? parts.findIndex((part) => part.startsWith("[") && (part.match(/[A-Z_]{2,}/g) ?? []).some((keyword) => keyword.startsWith(word))) : -1;
    if (optional >= 0) return optional;
    const repeat = parts.findIndex((part) => part.includes("..."));
    return repeat >= 0 ? repeat : -1;
}

/** What redis-cli shows after the caret: the arguments not typed yet. */
export function ghostOf(doc: CommandDoc, typed: string[], open: boolean, nameWords: number): string {
    if (open) return "";
    const parts = argParts(doc.args);
    const given = typed.length - nameWords;
    const required = parts.filter((part) => !part.startsWith("["));
    if (given < required.length) return [...required.slice(given), ...parts.filter((part) => part.startsWith("["))].join(" ");
    return given === required.length ? parts.filter((part) => part.startsWith("[")).join(" ") : "";
}

/** The keywords of the optional parts: `[BYSCORE | BYLEX] [REV] [WITHSCORES]` gives BYSCORE, BYLEX, REV, WITHSCORES. */
function keywordsOf(doc: CommandDoc): string[] {
    const found = argParts(doc.args)
        .filter((part) => part.startsWith("["))
        .flatMap((part) => part.match(/\b[A-Z][A-Z_]{1,}\b/g) ?? []);
    return [...new Set(found)];
}

/** What can come at the caret, for the completion menu. */
export type Suggestion =
    | { kind: "command"; doc: CommandDoc }
    | { kind: "key"; key: RedisKeyRow; used: boolean }
    | { kind: "keyword"; word: string; doc: CommandDoc }
    | { kind: "field"; field: string; value: string }
    | { kind: "value"; value: string; note: string };

export function suggestionsAt(line: string, history: string[], prefixes: Prefix[]): { typed: string; items: Suggestion[] } {
    const { list, open } = words(line);
    const typed = open ? (list[list.length - 1] ?? "") : "";
    const before = open ? list.slice(0, -1) : list;
    if (before.length === 0) return { typed, items: commands.map((doc) => ({ kind: "command", doc })) };
    const head = before[0].toUpperCase();
    if (before.length === 1 && containers.has(head) && !commands.some((command) => command.name === head))
        return { typed, items: commands.filter((command) => command.name.startsWith(`${head} `)).map((doc) => ({ kind: "keyword", word: doc.name.split(" ")[1], doc })) };
    const { doc, nameWords } = commandOf(before);
    if (!doc) return { typed, items: [] };
    const parts = argParts(doc.args);
    const index = before.length - nameWords;
    const required = parts.filter((part) => !part.startsWith("["));
    const slot = index < required.length ? required[index] : doc.args.startsWith("key [key") ? "key" : doc.name === "INFO" ? "section" : null;
    const subject = before[nameWords];
    if (slot === "key") {
        const usedNames = new Set(history.flatMap((entry) => words(entry).list.slice(1)));
        return { typed, items: notableKeys.map((key) => ({ kind: "key" as const, key, used: usedNames.has(key.name) })).sort((a, b) => Number(b.used) - Number(a.used)) };
    }
    if (slot === "field" && subject) {
        const value = keyValue(subject);
        if (value.type === "hash") return { typed, items: value.fields.map(([field, content]) => ({ kind: "field", field, value: content })) };
    }
    if (slot === "group" && subject) {
        const value = keyValue(subject);
        if (value.type === "stream") return { typed, items: value.groups.map((group) => ({ kind: "value", value: group.name, note: `${group.consumers} consumers` })) };
    }
    if (slot === "cursor") return { typed, items: [{ kind: "value", value: "0", note: "The start of the walk" }] };
    if (slot === "section") return { typed, items: ["memory", "clients", "stats", "keyspace", "server"].map((value) => ({ kind: "value", value, note: "Section" })) };
    if (slot === "parameter") return { typed, items: ["maxmemory", "maxmemory-policy", "slowlog-log-slower-than", "maxclients"].map((value) => ({ kind: "value", value, note: "Parameter" })) };
    if (slot === "channel" || (slot === "pattern" && doc.group === "pubsub")) return { typed, items: pubsubChannels.map((value) => ({ kind: "value", value, note: isPattern(value) ? "Pattern the app uses" : "Channel the app uses" })) };
    if (slot === "pattern") return { typed, items: prefixes.map((item) => ({ kind: "value", value: `${item.prefix}*`, note: `${item.keys.toLocaleString("en-US")} keys` })) };
    if (index >= required.length) {
        const usedWords = new Set(before.slice(nameWords).map((word) => word.toUpperCase()));
        return { typed, items: keywordsOf(doc).filter((word) => !usedWords.has(word)).map((word) => ({ kind: "keyword", word, doc })) };
    }
    return { typed, items: [] };
}

// The console: running a command ---------------------------------------------------------------------------------------

/** An answer, drawn as a tree. */
export type Node =
    | { kind: "nil" }
    | { kind: "int"; value: number; note?: string }
    | { kind: "text"; text: string; note?: string }
    | { kind: "status"; text: string }
    | { kind: "json"; value: unknown }
    | { kind: "pairs"; pairs: [string, Node][]; note?: string }
    | { kind: "list"; items: Node[]; note?: string }
    | { kind: "error"; text: string; hint?: string };

export type Outcome =
    | { kind: "answer"; node: Node; ms: number }
    | { kind: "refused"; reason: string }
    | { kind: "ask"; command: string; title: string; detail: string; confirm: string; typeName?: string; alternative?: string }
    | { kind: "open"; view: "pubsub" | "monitor"; channel?: string; note: string };

export type ConsoleWorld = {
    id: ConnId;
    facts: ServerFacts;
    /** Seconds since the page opened: lifetimes count down. */
    seconds: number;
    /** Strings the owner set on Local in this console, and keys he removed. */
    written: Map<string, string | null>;
    flushed: boolean;
};

const text = (value: string): Node => ({ kind: "text", text: value });
const wrongType: Node = { kind: "error", text: "WRONGTYPE Operation against a key holding the wrong kind of value" };
const argError = (name: string): Node => ({ kind: "error", text: `ERR wrong number of arguments for '${name.toLowerCase()}' command` });

function closestCommand(word: string): string | null {
    const upper = word.toUpperCase();
    let best: { name: string; distance: number } | null = null;
    for (const command of commands) {
        const name = command.name.split(" ")[0];
        const distance = editDistance(upper, name);
        if (!best || distance < best.distance) best = { name, distance };
    }
    return best && best.distance <= Math.max(1, Math.floor(upper.length / 3)) ? best.name : null;
}

function editDistance(a: string, b: string): number {
    const row = Array.from({ length: b.length + 1 }, (_, i) => i);
    for (let i = 1; i <= a.length; i++) {
        let previous = row[0];
        row[0] = i;
        for (let j = 1; j <= b.length; j++) {
            const keep = row[j];
            row[j] = Math.min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] === b[j - 1] ? 0 : 1));
            previous = keep;
        }
    }
    return row[b.length];
}

function valueNode(value: string): Node {
    const trimmed = value.trim();
    if ((trimmed.startsWith("{") && trimmed.endsWith("}")) || (trimmed.startsWith("[") && trimmed.endsWith("]"))) {
        try {
            return { kind: "json", value: JSON.parse(trimmed) };
        } catch {
            return text(value);
        }
    }
    return text(value);
}

function liveKey(world: ConsoleWorld, name: string): RedisKeyRow | null {
    if (world.written.has(name)) {
        const value = world.written.get(name);
        return value === null || value === undefined ? null : { name, type: "string", ttl: null, bytes: 56 + value.length };
    }
    if (world.flushed) return null;
    if (world.id === "redis-local") return localKeys().find((key) => key.name === name) ?? keyInfo(name);
    return keyInfo(name);
}

function readValue(world: ConsoleWorld, name: string): RedisValue | null {
    const info = liveKey(world, name);
    if (!info) return null;
    if (world.written.has(name)) return { type: "string", encoding: "text", text: world.written.get(name) ?? "", bytes: info.bytes };
    return keyValue(name);
}

function infoSections(facts: ServerFacts): [string, [string, string][]][] {
    const human = (n: number) => `${(n / 1024 / 1024).toFixed(2)}M`;
    return [
        ["Server", [["redis_version", facts.product.replace(/^\D+/, "")], ["redis_mode", facts.mode], ["uptime", facts.uptime], ["tcp_port", "6379"]]],
        ["Clients", [["connected_clients", String(facts.clients.connected)], ["blocked_clients", String(facts.clients.blocked)], ["maxclients", String(facts.clients.max)]]],
        [
            "Memory",
            [
                ["used_memory", String(facts.memory.used)],
                ["used_memory_human", human(facts.memory.used)],
                ["used_memory_peak_human", human(facts.memory.peak)],
                ["maxmemory", String(facts.memory.max)],
                ["maxmemory_human", facts.memory.max ? human(facts.memory.max) : "0B"],
                ["maxmemory_policy", facts.memory.policy],
                ["mem_fragmentation_ratio", facts.memory.fragmentation.toFixed(2)],
            ],
        ],
        ["Stats", [["instantaneous_ops_per_sec", String(facts.opsPerSecond)], ["keyspace_hits", String(facts.hits)], ["keyspace_misses", String(facts.misses)]]],
        ["Keyspace", facts.databases.map((db) => [`db${db.db}`, `keys=${db.keys},expires=${db.withTtl},avg_ttl=${db.avgTtlSeconds * 1000}`] as [string, string])],
    ];
}

const timeOf = (list: string[]) => 1 + Math.floor(seeded(hash(list.join(" ")))() * 9);

/** Runs one line on the fake server: the engine's checks first (read only, the dangerous commands), then the answer. */
export function runLine(line: string, world: ConsoleWorld, confirmed = false): Outcome {
    const { list } = words(line);
    if (!list.length) return { kind: "answer", node: { kind: "nil" }, ms: 0 };
    const { doc, nameWords } = commandOf(list);
    const name = (doc?.name ?? list[0]).toUpperCase();
    const args = list.slice(doc ? nameWords : 1);
    const ms = timeOf(list);
    const answer = (node: Node): Outcome => ({ kind: "answer", node, ms });
    if (!doc) {
        const near = closestCommand(list[0]);
        return answer({ kind: "error", text: `ERR unknown command '${list[0]}', with args beginning with: ${args.map((arg) => `'${arg}'`).join(" ")}`.trim(), hint: near ? `Did you mean ${near}?` : undefined });
    }
    const label = world.facts.connection.name;
    if (doc.write && world.facts.readOnly)
        return {
            kind: "refused",
            reason:
                name === "EVAL"
                    ? `EVAL can write, and ${label} is read only. EVAL_RO runs a script that only reads.`
                    : `${name} writes, and ${label} is read only: Pitwall uses ${world.facts.readOnlyBy ?? "a read-only key"} until you turn edits on for it.`,
        };
    if (doc.asks && !confirmed) {
        if (name === "KEYS")
            return {
                kind: "ask",
                command: line,
                title: `Run KEYS ${args[0] ?? ""}?`.replace(" ?", "?"),
                detail: `KEYS reads every key in one go. On ${world.facts.walkTotal.toLocaleString("en-US")} keys, ${label} answers no other client until it ends. SCAN reads the same keys 1,000 at a time and lets the others through.`,
                confirm: "Run KEYS anyway",
                alternative: `SCAN 0 MATCH ${args[0] ?? "*"} COUNT 1000`,
            };
        const db = name === "FLUSHALL" ? "all" : "db0";
        const keys = name === "FLUSHALL" ? world.facts.databases.reduce((sum, item) => sum + item.keys, 0) : (world.facts.databases[0]?.keys ?? 0);
        return {
            kind: "ask",
            command: line,
            title: name === "CONFIG SET" ? `Change ${args[0] ?? "a setting"} of ${label}?` : `Empty ${db === "all" ? "every database" : db} of ${label}?`,
            detail: name === "CONFIG SET" ? "The server takes the new value at once, for every client, until it restarts." : `${keys.toLocaleString("en-US")} keys go, and cannot come back. Type ${db} to confirm.`,
            confirm: name === "CONFIG SET" ? "Change it" : `Empty ${db}`,
            typeName: name === "CONFIG SET" ? undefined : db,
        };
    }
    const needs = argParts(doc.args).filter((part) => !part.startsWith("[")).length;
    if (args.length < needs) return answer(argError(doc.name));
    const key = args[0] ?? "";
    switch (name) {
        case "PING":
            return answer({ kind: "status", text: args[0] ?? "PONG" });
        case "DBSIZE":
            return answer({ kind: "int", value: world.facts.databases[0]?.keys ?? 0 });
        case "EXISTS":
            return answer({ kind: "int", value: args.filter((arg) => liveKey(world, arg)).length });
        case "TYPE": {
            const info = liveKey(world, key);
            return answer({ kind: "status", text: info ? info.type : "none" });
        }
        case "TTL": {
            const info = liveKey(world, key);
            if (!info) return answer({ kind: "int", value: -2, note: "No such key" });
            if (info.ttl === null) return answer({ kind: "int", value: -1, note: "No lifetime: it stays until it is deleted" });
            const left = Math.max(0, Math.round(info.ttl - world.seconds));
            return answer({ kind: "int", value: left, note: `Expires in ${left < 60 ? `${left} s` : left < 3600 ? `${Math.round(left / 60)} min` : left < 172_800 ? `${Math.round(left / 3600)} h` : `${Math.round(left / 86_400)} days`}` });
        }
        case "MEMORY USAGE": {
            const info = liveKey(world, key);
            return answer(info ? { kind: "int", value: info.bytes, note: info.bytes >= 1024 ? `${(info.bytes / 1024 >= 100 ? Math.round(info.bytes / 1024) : (info.bytes / 1024).toFixed(1))} KB`.replace(".0 ", " ") : "bytes" } : { kind: "nil" });
        }
        case "GET":
        case "GETRANGE": {
            const value = readValue(world, key);
            if (!value) return answer({ kind: "nil" });
            if (value.type !== "string") return answer(wrongType);
            if (value.encoding === "png") return answer({ kind: "text", text: value.text, note: `${value.bytes.toLocaleString("en-US")} bytes of PNG, the first ones shown in hex` });
            if (value.encoding === "gzip") return answer({ kind: "text", text: value.text, note: "gzip: the keys browser opens it with View as" });
            if (name === "GETRANGE") {
                const start = Number(args[1]);
                const end = Number(args[2]);
                return answer(text(value.text.slice(start, end < 0 ? value.text.length + end + 1 : end + 1)));
            }
            return answer(valueNode(value.text));
        }
        case "HGET":
        case "HGETALL":
        case "HSCAN":
        case "HLEN": {
            const value = readValue(world, key);
            if (!value) return answer(name === "HLEN" ? { kind: "int", value: 0 } : name === "HGET" ? { kind: "nil" } : { kind: "list", items: [], note: "Empty: no such key" });
            if (value.type !== "hash") return answer(wrongType);
            if (name === "HLEN") return answer({ kind: "int", value: value.total });
            if (name === "HGET") {
                const field = value.fields.find(([item]) => item === args[1]);
                return answer(field ? valueNode(field[1]) : { kind: "nil" });
            }
            const pairs: [string, Node][] = value.fields.map(([field, content]) => [field, valueNode(content)]);
            return answer(name === "HSCAN" ? { kind: "list", items: [{ kind: "text", text: "0", note: "Cursor: the walk is over" }, { kind: "pairs", pairs }] } : { kind: "pairs", pairs, note: `${value.total} fields` });
        }
        case "LRANGE":
        case "LLEN": {
            const value = readValue(world, key);
            if (!value) return answer(name === "LLEN" ? { kind: "int", value: 0 } : { kind: "list", items: [] });
            if (value.type !== "list") return answer(wrongType);
            if (name === "LLEN") return answer({ kind: "int", value: value.total });
            const start = Number(args[1]) || 0;
            const stop = Number(args[2]);
            const items = value.items.slice(start, stop < 0 ? value.items.length + stop + 1 : stop + 1);
            return answer({ kind: "list", items: items.map(valueNode), note: items.length < value.total ? `${items.length} of ${value.total.toLocaleString("en-US")}` : undefined });
        }
        case "SMEMBERS":
        case "SSCAN":
        case "SCARD": {
            const value = readValue(world, key);
            if (!value) return answer(name === "SCARD" ? { kind: "int", value: 0 } : { kind: "list", items: [] });
            if (value.type !== "set") return answer(wrongType);
            if (name === "SCARD") return answer({ kind: "int", value: value.total });
            const members = value.members.slice(0, name === "SSCAN" ? 10 : 200).map(text);
            return answer(name === "SSCAN" ? { kind: "list", items: [{ kind: "text", text: "10", note: "Cursor: SSCAN again from here" }, { kind: "list", items: members }] } : { kind: "list", items: members, note: value.total > members.length ? `${members.length} of ${value.total.toLocaleString("en-US")} members` : undefined });
        }
        case "ZRANGE":
        case "ZCARD": {
            const value = readValue(world, key);
            if (!value) return answer(name === "ZCARD" ? { kind: "int", value: 0 } : { kind: "list", items: [] });
            if (value.type !== "zset") return answer(wrongType);
            if (name === "ZCARD") return answer({ kind: "int", value: value.total });
            const upper = args.map((arg) => arg.toUpperCase());
            const sorted = [...value.members].sort((a, b) => (upper.includes("REV") ? b[1] - a[1] : a[1] - b[1]));
            const start = Number(args[1]) || 0;
            const stop = Number(args[2]);
            const slice = sorted.slice(start, stop < 0 ? sorted.length + stop + 1 : stop + 1);
            return answer(upper.includes("WITHSCORES") ? { kind: "pairs", pairs: slice.map(([member, score]) => [member, { kind: "text", text: String(score) }]) } : { kind: "list", items: slice.map(([member]) => text(member)) });
        }
        case "ZINCRBY":
            return answer(text(String((Number(args[1]) || 0) + 148_211)));
        case "XLEN":
        case "XREVRANGE":
        case "XINFO GROUPS":
        case "XPENDING": {
            const value = readValue(world, key);
            if (!value) return answer(name === "XLEN" ? { kind: "int", value: 0 } : { kind: "error", text: "ERR no such key" });
            if (value.type !== "stream") return answer(wrongType);
            if (name === "XLEN") return answer({ kind: "int", value: value.total });
            if (name === "XINFO GROUPS")
                return answer({
                    kind: "list",
                    items: value.groups.map((group) => ({ kind: "pairs", pairs: [["name", text(group.name)], ["consumers", { kind: "int", value: group.consumers }], ["pending", { kind: "int", value: group.pending }], ["last-delivered-id", text(group.lastDelivered)], ["lag", { kind: "int", value: group.lag }]] })),
                });
            if (name === "XPENDING") {
                const group = value.groups.find((item) => item.name === args[1]);
                if (!group) return answer({ kind: "error", text: `NOGROUP No such key '${key}' or consumer group '${args[1]}'` });
                return answer({ kind: "list", items: [{ kind: "int", value: group.pending }, group.pending ? text(value.entries[value.entries.length - 1].id) : { kind: "nil" }, group.pending ? text(group.lastDelivered) : { kind: "nil" }, { kind: "list", items: group.pending ? [{ kind: "pairs", pairs: [[`${group.name}-1`, text(String(Math.ceil(group.pending * 0.62)))], [`${group.name}-2`, text(String(Math.floor(group.pending * 0.38)))]] }] : [] }] });
            }
            const countAt = args.findIndex((arg) => arg.toUpperCase() === "COUNT");
            const count = countAt >= 0 ? Number(args[countAt + 1]) || 10 : value.entries.length;
            return answer({ kind: "list", items: value.entries.slice(0, count).map((entry) => ({ kind: "pairs", pairs: [[entry.id, { kind: "pairs", pairs: entry.fields.map(([field, content]) => [field, text(content)] as [string, Node]) }]] })), note: `${Math.min(count, value.entries.length)} of ${value.total.toLocaleString("en-US")} entries` });
        }
        case "JSON.GET": {
            const value = readValue(world, key);
            if (!value) return answer({ kind: "nil" });
            if (value.type !== "ReJSON-RL") return answer(wrongType);
            return answer({ kind: "json", value: args.slice(1).includes("$") ? [value.json] : value.json });
        }
        case "SCAN": {
            const cursor = Number(args[0]) || 0;
            const upper = args.map((arg) => arg.toUpperCase());
            const matchAt = upper.indexOf("MATCH");
            const countAt = upper.indexOf("COUNT");
            const typeAt = upper.indexOf("TYPE");
            const test = globTest(matchAt >= 0 ? (args[matchAt + 1] ?? "*") : "*");
            const count = Math.min(10_000, countAt >= 0 ? Number(args[countAt + 1]) || 10 : 10);
            const type = typeAt >= 0 ? args[typeAt + 1]?.toLowerCase() : null;
            const pool = world.flushed ? [] : world.id === "redis-local" ? localKeys().slice(cursor, cursor + count) : scanKeys(cursor, count, 0).keys;
            const next = world.flushed ? 0 : cursor + count >= world.facts.walkTotal ? 0 : cursor + count;
            const found = pool.filter((row) => test(row.name) && (!type || row.type.toLowerCase() === type)).slice(0, 200);
            return answer({ kind: "list", items: [{ kind: "text", text: String(next), note: next ? "Cursor: SCAN again from here" : "Cursor 0: the walk is over" }, { kind: "list", items: found.map((row) => text(row.name)), note: `${found.length} of the ${pool.length.toLocaleString("en-US")} keys read in this batch` }] });
        }
        case "KEYS": {
            const test = globTest(key);
            const pool = world.flushed ? [] : world.id === "redis-local" ? localKeys() : scanKeys(0, 5_000, 0).keys;
            const found = pool.filter((row) => test(row.name));
            return answer({ kind: "list", items: found.slice(0, 200).map((row) => text(row.name)), note: found.length > 200 ? `The first 200 of ${found.length.toLocaleString("en-US")} keys` : undefined });
        }
        case "INFO": {
            const asked = args.map((arg) => arg.toLowerCase());
            const sections = infoSections(world.facts).filter(([title]) => !asked.length || asked.includes(title.toLowerCase()) || asked.includes("all"));
            if (!sections.length) return answer(text(""));
            return answer({ kind: "pairs", pairs: sections.map(([title, rows]) => [title, { kind: "pairs", pairs: rows.map(([field, content]) => [field, text(content)] as [string, Node]) }]) });
        }
        case "SLOWLOG GET": {
            const count = Number(args[0]) || 10;
            const rows = world.facts.slowlog.slice(0, count);
            if (!rows.length) return answer({ kind: "list", items: [], note: `Empty: nothing took longer than ${micros(world.facts.slowerThan)}` });
            return answer({
                kind: "list",
                items: rows.map((entry) => ({ kind: "pairs", pairs: [["id", { kind: "int", value: entry.id }], ["time", text(entry.at)], ["duration", text(micros(entry.micros))], ["command", text(entry.command)], ["client", text(entry.client)]] })),
            });
        }
        case "CLIENT LIST":
            return answer({
                kind: "list",
                items: world.facts.clients.groups.flatMap((group, groupIndex) =>
                    Array.from({ length: group.count }, (_, i) => {
                        const random = seeded(groupIndex * 97 + i);
                        return text(`id=${4_812 + groupIndex * 40 + i} addr=${group.addr}:${40_000 + Math.floor(random() * 20_000)} name=${group.name} db=0 cmd=${i < group.blocked ? "bzpopmin" : group.name === "pitwall" ? "client|list" : "hgetall"} idle=${Math.floor(random() * 9)}`);
                    }),
                ),
                note: `${world.facts.clients.connected} clients`,
            });
        case "CONFIG GET": {
            const values: [string, string][] = [
                ["maxmemory", String(world.facts.memory.max)],
                ["maxmemory-policy", world.facts.memory.policy],
                ["maxmemory-samples", "5"],
                ["slowlog-log-slower-than", String(world.facts.slowerThan)],
                ["maxclients", String(world.facts.clients.max)],
            ];
            const tests = args.map(globTest);
            return answer({ kind: "pairs", pairs: values.filter(([field]) => tests.some((test) => test(field))).map(([field, content]) => [field, text(content)]) });
        }
        case "CONFIG SET":
            return answer({ kind: "status", text: "OK" });
        case "SET":
            world.written.set(key, args[1] ?? "");
            return answer({ kind: "status", text: "OK" });
        case "INCR": {
            const current = readValue(world, key);
            const number = current && current.type === "string" ? Number(current.text) : 0;
            if (Number.isNaN(number)) return answer({ kind: "error", text: "ERR value is not an integer or out of range" });
            world.written.set(key, String(number + 1));
            return answer({ kind: "int", value: number + 1 });
        }
        case "HSET":
            return answer({ kind: "int", value: Math.floor((args.length - 1) / 2) });
        case "EXPIRE":
            return answer({ kind: "int", value: liveKey(world, key) ? 1 : 0 });
        case "UNLINK": {
            const gone = args.filter((arg) => liveKey(world, arg));
            gone.forEach((arg) => world.written.set(arg, null));
            return answer({ kind: "int", value: gone.length });
        }
        case "FLUSHDB":
        case "FLUSHALL":
            return answer({ kind: "status", text: "OK" });
        case "EVAL_RO":
            return answer({ kind: "nil" });
        case "SUBSCRIBE":
        case "PSUBSCRIBE":
            return { kind: "open", view: "pubsub", channel: key, note: `Listening to ${key} in Pub/Sub` };
        case "MONITOR":
            return { kind: "open", view: "monitor", note: world.id === "redis-local" ? "MONITOR opens in its own view, where it can be stopped" : "MONITOR runs on Local only" };
        default:
            return answer({ kind: "error", text: `ERR unknown command '${list[0]}'` });
    }
}

/** The sample answers of the console states: the last two commands of the history, run when the page opens. */
export const sampleLines = ["HGETALL session:8f2c1a7e09b44d1c", "ZRANGE leaderboard:fight:9a03f1c2 0 9 REV WITHSCORES"];
export const NOW_MS = NOW;
