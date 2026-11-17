// Redis keys (12.6): what the page computes, with no React in it. The walk's batches, the tree split on ":", the
// patterns, the pages of a big key, the edits and the commands they become.

import { hues } from "../../kit";
import { NOW, agentTags, connectionSettings, connections, fights, hash, keyValue, people, personById, redisServer, scanKeys, seeded, type AgentTag, type RedisKeyRow, type RedisType, type RedisValue } from "../../data";

// The connection ---------------------------------------------------------------------------------------------------

export const upstash = connections.find((item) => item.id === "redis-upstash") ?? connections[0];
export const localRedis = connections.find((item) => item.id === "redis-local") ?? upstash;
/** The character that splits key names into folders, per connection (12.6). */
export const splitter = connectionSettings[upstash.id]?.splitter ?? ":";
export const readOnlyToken = connectionSettings[upstash.id]?.readOnlySource ?? "";
/** One batch of the walk: SCAN reads 1,000 keys at a time. */
export const BATCH = 1000;
/** The walk reads this many keys, then waits for "Read more". */
export const STRETCH = 40_000;
/** The pages of a big key: HSCAN, LRANGE, SSCAN, ZRANGE read 200 at a time. */
export const PAGE = 200;

export const databases = redisServer.databases;
export const dbTotal = (db: number) => databases.find((item) => item.db === db)?.keys ?? 0;

// Types --------------------------------------------------------------------------------------------------------------

export const typeOrder: RedisType[] = ["string", "hash", "list", "set", "zset", "stream", "ReJSON-RL"];
export const typeWord: Record<RedisType, string> = { string: "String", hash: "Hash", list: "List", set: "Set", zset: "Sorted set", stream: "Stream", "ReJSON-RL": "JSON" };
/** One hue per type, in the order of the kit's hues, so a type has the same color on every page. */
export const typeColor: Record<RedisType, string> = { string: hues[0], hash: hues[1], list: hues[2], set: hues[3], zset: hues[4], stream: hues[5], "ReJSON-RL": hues[6] };
/** How the engine reads each type (12.6), for the quiet line under a key. */
export const readWith: Record<RedisType, string> = {
    string: "GET",
    hash: "HSCAN, 200 at a time",
    list: "LRANGE, 200 at a time",
    set: "SSCAN, 200 at a time",
    zset: "ZRANGE WITHSCORES, 200 at a time",
    stream: "XREVRANGE and XINFO GROUPS",
    "ReJSON-RL": "JSON.GET",
};

const plural = (n: number, one: string, many: string) => `${n.toLocaleString("en-US")} ${n === 1 ? one : many}`;

/** "14 fields", "482,118 entries": how much a key holds. */
export function sizeWords(value: RedisValue): string {
    switch (value.type) {
        case "string":
            return plural(value.bytes, "byte", "bytes");
        case "hash":
            return plural(value.total, "field", "fields");
        case "list":
            return plural(value.total, "item", "items");
        case "set":
        case "zset":
            return plural(value.total, "member", "members");
        case "stream":
            return plural(value.total, "entry", "entries");
        case "ReJSON-RL":
            return Array.isArray(value.json) ? plural(value.json.length, "item", "items") : value.json && typeof value.json === "object" ? plural(Object.keys(value.json).length, "field", "fields") : "1 value";
    }
}

// Lifetimes ---------------------------------------------------------------------------------------------------------

const two = (n: number) => String(Math.floor(n)).padStart(2, "0");

/** A lifetime for a row: "41 s", "4 min", "6 h", "14 days". */
export function lifetimeShort(seconds: number): string {
    if (seconds < 60) return `${Math.ceil(seconds)} s`;
    if (seconds < 3600) return `${Math.floor(seconds / 60)} min`;
    if (seconds < 172_800) return `${Math.floor(seconds / 3600)} h`;
    return `${Math.floor(seconds / 86_400)} days`;
}

/** A lifetime that ticks, for the open key: "4 min 01 s", "6 h 21 min", "13 days 23 h". */
export function lifetimeLong(seconds: number): string {
    if (seconds < 60) return `${Math.ceil(seconds)} s`;
    if (seconds < 3600) return `${Math.floor(seconds / 60)} min ${two(seconds % 60)} s`;
    if (seconds < 172_800) return `${Math.floor(seconds / 3600)} h ${two((seconds % 3600) / 60)} min`;
    return `${Math.floor(seconds / 86_400)} days ${Math.floor((seconds % 86_400) / 3600)} h`;
}

/** The moment, in Paris, with seconds. */
export const clock = (ms: number) => new Date(ms).toLocaleTimeString("en-GB", { timeZone: "Europe/Paris", hour: "2-digit", minute: "2-digit", second: "2-digit" });
export const clockUtc = (ms: number) => `${new Date(ms).toISOString().slice(11, 19)} UTC`;

// Patterns --------------------------------------------------------------------------------------------------------

const escape = (char: string) => char.replace(/[.*+?^${}()|[\]\\/]/g, "\\$&");

/** A Redis glob (`*`, `?`, `[abc]`, `[^a]`, `[a-z]`, `\x`) as a regular expression, the way MATCH reads it. */
export function globToRegExp(glob: string): RegExp {
    let out = "^";
    for (let i = 0; i < glob.length; i++) {
        const char = glob[i];
        if (char === "\\" && i + 1 < glob.length) {
            out += escape(glob[++i]);
        } else if (char === "*") {
            out += ".*";
        } else if (char === "?") {
            out += ".";
        } else if (char === "[") {
            const end = glob.indexOf("]", i + 2);
            if (end < 0) {
                out += "\\[";
                continue;
            }
            const body = glob.slice(i + 1, end);
            out += body.startsWith("^") ? `[^${body.slice(1).replace(/[\\\]]/g, "\\$&")}]` : `[${body.replace(/[\\\]^]/g, "\\$&")}]`;
            i = end;
        } else {
            out += escape(char);
        }
    }
    return new RegExp(`${out}$`);
}

/** What the filter field sends as MATCH: a word with no glob character is looked for anywhere in the name. */
export function patternOf(text: string): string {
    const trimmed = text.trim();
    if (!trimmed) return "*";
    return /[*?[]/.test(trimmed) ? trimmed : `*${trimmed}*`;
}

// The walk ----------------------------------------------------------------------------------------------------------

/** A key the walk read: its row, where it sits in the walk, and when it was read (its lifetime counts from there). */
export type KeyEntry = RedisKeyRow & { at: number; readAt: number };

const batches = new Map<string, RedisKeyRow[]>();
/** One batch of SCAN, the same on every read: 1,000 keys from the cursor. */
export function readBatch(db: number, cursor: number): RedisKeyRow[] {
    const id = `${db}:${cursor}`;
    let rows = batches.get(id);
    if (!rows) {
        rows = scanKeys(cursor, BATCH, db).keys;
        batches.set(id, rows);
    }
    return rows;
}

/** Keys deleted by "Delete all matching", an emptied database, or one UNLINK sent with cmd-S. */
export type DeleteRule = { match: RegExp; type: RedisType | null; below: number };
export function isDeleted(row: { name: string; type: RedisType; at: number }, rules: DeleteRule[], names: Set<string>): boolean {
    if (names.has(row.name)) return true;
    return rules.some((rule) => row.at < rule.below && (!rule.type || rule.type === row.type) && rule.match.test(row.name));
}

// The tree, split on ":" ----------------------------------------------------------------------------------------------

export type Folder = {
    /** `cache:fight:` */
    path: string;
    /** `fight` */
    name: string;
    depth: number;
    /** Keys under it that the walk read and that the filter keeps. */
    count: number;
    types: Record<RedisType, number>;
    folders: Map<string, Folder>;
    keys: Map<string, KeyEntry>;
    sorted: { folders: Folder[]; keys: KeyEntry[] } | null;
};

const noTypes = (): Record<RedisType, number> => ({ string: 0, hash: 0, list: 0, set: 0, zset: 0, stream: 0, "ReJSON-RL": 0 });
export function newFolder(path = "", name = "", depth = -1): Folder {
    return { path, name, depth, count: 0, types: noTypes(), folders: new Map(), keys: new Map(), sorted: null };
}

/** Puts a key in its folder, making the folders on the way, and counts it in each. */
export function addKey(root: Folder, entry: KeyEntry) {
    const parts = entry.name.split(splitter);
    let folder = root;
    folder.count++;
    folder.types[entry.type]++;
    folder.sorted = null;
    for (let i = 0; i < parts.length - 1; i++) {
        const path = parts.slice(0, i + 1).join(splitter) + splitter;
        let next = folder.folders.get(parts[i]);
        if (!next) {
            next = newFolder(path, parts[i], i);
            folder.folders.set(parts[i], next);
        }
        folder = next;
        folder.count++;
        folder.types[entry.type]++;
        folder.sorted = null;
    }
    folder.keys.set(entry.name, entry);
}

/** Takes a key out of its folder, and an emptied folder out of its parent. */
export function removeKey(root: Folder, entry: { name: string; type: RedisType }) {
    const parts = entry.name.split(splitter);
    const trail: Folder[] = [root];
    let folder = root;
    for (let i = 0; i < parts.length - 1; i++) {
        const next = folder.folders.get(parts[i]);
        if (!next) return;
        trail.push(next);
        folder = next;
    }
    if (!folder.keys.delete(entry.name)) return;
    for (let i = trail.length - 1; i >= 0; i--) {
        const item = trail[i];
        item.count--;
        item.types[entry.type]--;
        item.sorted = null;
        if (i > 0 && item.count <= 0) trail[i - 1].folders.delete(item.name);
    }
}

/** The folders and keys of one folder, by name, folders first, sorted once until it changes. */
export function childrenOf(folder: Folder): { folders: Folder[]; keys: KeyEntry[] } {
    if (!folder.sorted) {
        const byName = (a: { name: string }, b: { name: string }) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0);
        folder.sorted = { folders: [...folder.folders.values()].sort(byName), keys: [...folder.keys.values()].sort(byName) };
    }
    return folder.sorted;
}

/** A folder that holds only one folder shares its row with it, so `bull / strava-sync` reads as one line (as v11's tree). */
export function chainOf(folder: Folder): Folder[] {
    const chain = [folder];
    let last = folder;
    while (last.keys.size === 0 && last.folders.size === 1) {
        last = last.folders.values().next().value as Folder;
        chain.push(last);
    }
    return chain;
}

export function folderAt(root: Folder, path: string): Folder | null {
    if (!path) return root;
    const parts = path.split(splitter).slice(0, -1);
    let folder: Folder | undefined = root;
    for (const part of parts) {
        folder = folder?.folders.get(part);
        if (!folder) return null;
    }
    return folder ?? null;
}

/** The last part of a key's name: `9a03f1c2` for `leaderboard:fight:9a03f1c2`. */
export const leafOf = (name: string) => name.slice(name.lastIndexOf(splitter) + 1) || name;
/** Everything before it: `leaderboard:fight:`. */
export const stemOf = (name: string) => name.slice(0, name.lastIndexOf(splitter) + 1);
/** The folder paths that hold a key, outermost first. */
export function foldersOf(name: string): string[] {
    const parts = name.split(splitter);
    return parts.slice(0, -1).map((_, i) => parts.slice(0, i + 1).join(splitter) + splitter);
}

export type TreeRow = { kind: "folder"; folder: Folder; chain: Folder[]; depth: number; open: boolean } | { kind: "key"; entry: KeyEntry; depth: number };

/** The rows of an outline: the open folders' children under them. Only the rows in view are drawn. */
export function flatten(root: Folder, expanded: Set<string>): TreeRow[] {
    const rows: TreeRow[] = [];
    const walk = (folder: Folder, depth: number) => {
        const { folders, keys } = childrenOf(folder);
        for (const child of folders) {
            const chain = chainOf(child);
            const last = chain[chain.length - 1];
            const open = expanded.has(last.path);
            rows.push({ kind: "folder", folder: last, chain, depth, open });
            if (open) walk(last, depth + 1);
        }
        for (const entry of keys) rows.push({ kind: "key", entry, depth });
    };
    walk(root, 0);
    return rows;
}

/** One level, for the views that show a folder at a time (a breadcrumb, columns). */
export function levelOf(folder: Folder): TreeRow[] {
    const { folders, keys } = childrenOf(folder);
    return [
        ...folders.map((child): TreeRow => {
            const chain = chainOf(child);
            return { kind: "folder", folder: chain[chain.length - 1], chain, depth: 0, open: false };
        }),
        ...keys.map((entry): TreeRow => ({ kind: "key", entry, depth: 0 })),
    ];
}

/** The name a folder row shows: `bull / strava-sync` for a chain. */
export const chainName = (chain: Folder[]) => chain.map((item) => item.name || "(empty)").join(" / ");

// The value of a key, page by page ---------------------------------------------------------------------------------

/** BullMQ's own event stream: data.ts reads it as a string, so the page makes its entries here (to move into data.ts). */
function bullEvents(): Extract<RedisValue, { type: "stream" }> {
    const random = seeded(4_413);
    const entries = Array.from({ length: 40 }, (_, i) => {
        const jobId = String(184_420 - Math.floor(i / 2));
        const id = `${NOW - i * 1_380}-0`;
        const fields: [string, string][] =
            i === 7
                ? [["event", "failed"], ["jobId", "184213"], ["failedReason", "Cannot read properties of undefined (reading 'summary_polyline')"], ["attemptsMade", "5"], ["prev", "active"]]
                : i % 2 === 0
                  ? [["event", "completed"], ["jobId", jobId], ["returnvalue", `{"saved":true,"steps":${Math.floor(900 + random() * 21_000)}}`], ["prev", "active"]]
                  : [["event", "active"], ["jobId", jobId], ["prev", "waiting"]];
        return { id, fields };
    });
    return { type: "stream", total: 10_000, entries, groups: [] };
}

const valueCache = new Map<string, RedisValue>();
/** The value as the engine reads it the first time: the first page of a big key. */
export function baseValue(name: string, type: RedisType): RedisValue {
    const cached = valueCache.get(name);
    if (cached) return cached;
    let value = name === "bull:strava-sync:events" ? bullEvents() : keyValue(name);
    // A key the walk saw with another type than the reader knows: read it as the walk said (only fallbacks hit this).
    if (value.type !== type) value = type === "stream" ? bullEvents() : type === "string" ? { type: "string", encoding: "text", bytes: 1, text: "1" } : value;
    valueCache.set(name, value);
    return value;
}

/** The next items of a big key, made the same way as the first page (data.ts gives the first page only). */
export function moreOf(name: string, value: RedisValue, from: number, count: number): RedisValue {
    const random = seeded(hash(name) + from);
    const fight = fights[1];
    const until = (total: number) => Math.min(total, from + count);
    if (value.type === "list") {
        const items = [...value.items];
        for (let i = items.length; i < until(value.total); i++) {
            if (name === "notify:outbox") {
                const person = people[Math.floor(random() * people.length)];
                const kind = ["overtaken", "fight-ends-soon", "daily-summary"][Math.floor(random() * 3)];
                items.push(JSON.stringify({ to: person.id, kind, fightId: fight.id, queuedAt: new Date(NOW - i * 41_000).toISOString() }));
            } else items.push(String(184_400 + i));
        }
        return { ...value, items };
    }
    if (value.type === "set") {
        const members = [...value.members];
        for (let i = members.length; i < until(value.total); i++) members.push(name.startsWith("strava:dedupe:") ? String(12_403_318_842 - i * 31) : `${personById.get(fight.memberIds[i % fight.memberIds.length])?.username ?? "member"}${i}`);
        return { ...value, members };
    }
    if (value.type === "zset") {
        const members = [...value.members];
        for (let i = members.length; i < until(value.total); i++) members.push([String(184_213 - i * 13), NOW - i * 60_000]);
        return { ...value, members };
    }
    if (value.type === "stream") {
        const entries = [...value.entries];
        for (let i = entries.length; i < until(value.total); i++) {
            const person = people[Math.floor(random() * people.length)];
            const kinds = ["activity.created", "activity.created", "activity.updated", "activity.deleted"];
            entries.push({
                id: `${NOW - i * 7_211}-${i % 3}`,
                fields: [
                    ["kind", kinds[Math.floor(random() * kinds.length)]],
                    ["activity_id", String(12_403_318_842 - i * 17)],
                    ["user_id", person.id],
                    ["steps", String(Math.floor(900 + random() * 21_100))],
                ],
            });
        }
        return { ...value, entries };
    }
    return value;
}

/** How many items a value holds on the page now (the first page or more). */
export function loadedOf(value: RedisValue): number {
    switch (value.type) {
        case "hash":
            return value.fields.length;
        case "list":
            return value.items.length;
        case "set":
            return value.members.length;
        case "zset":
            return value.members.length;
        case "stream":
            return value.entries.length;
        default:
            return 0;
    }
}
export const totalOf = (value: RedisValue) => (value.type === "string" || value.type === "ReJSON-RL" ? 0 : value.total);

// Bytes, for strings that hold bytes --------------------------------------------------------------------------------

/** The bytes of a string read as bytes: the head data.ts gives, then the rest made from the key's seed. */
export function bytesOf(name: string, head: string, total: number, limit: number): number[] {
    const bytes = (head.replace(/\s+/g, "").match(/../g) ?? []).map((pair) => parseInt(pair, 16));
    const random = seeded(hash(name) + 17);
    while (bytes.length < Math.min(total, limit)) bytes.push(Math.floor(random() * 256));
    return bytes.slice(0, Math.min(total, limit));
}
export const hex2 = (byte: number) => byte.toString(16).padStart(2, "0");
export const printable = (byte: number) => (byte >= 32 && byte < 127 ? String.fromCharCode(byte) : ".");

/** What "View as" can read a string as (12.6). */
export type ViewAs = "auto" | "text" | "json" | "hex" | "msgpack" | "gzip" | "brotli" | "php" | "java" | "pickle" | "image";
export const viewAsWord: Record<ViewAs, string> = { auto: "Detected", text: "Text", json: "JSON", hex: "Hex", msgpack: "MessagePack", gzip: "gzip", brotli: "Brotli", php: "PHP serialized", java: "Java serialized", pickle: "Python pickle", image: "Image" };
/** The first bytes each format starts with, to say why a decoder refused. */
const magic: Partial<Record<ViewAs, string>> = { gzip: "1f 8b", brotli: "a Brotli window byte", php: "a type letter like a: or s:", java: "ac ed", pickle: "80 04 or 80 05", msgpack: "a MessagePack type byte", image: "89 50 4e 47 or ff d8 ff" };
export function cannotRead(as: ViewAs, first: string): string {
    return `These bytes are not ${viewAsWord[as]}. ${viewAsWord[as]} starts with ${magic[as] ?? "another mark"}, and these start with ${first}.`;
}

// Edits (12.6): the same tags as 12.1, waiting for cmd-S --------------------------------------------------------------

export type Edit =
    | { id: number; key: string; op: "hset"; field: string; value: string; was: string | null }
    | { id: number; key: string; op: "hdel"; field: string; was: string }
    | { id: number; key: string; op: "set"; value: string; was: string }
    | { id: number; key: string; op: "lset"; index: number; value: string; was: string }
    | { id: number; key: string; op: "sadd"; member: string }
    | { id: number; key: string; op: "srem"; member: string }
    | { id: number; key: string; op: "zadd"; member: string; score: number; was: number | null }
    | { id: number; key: string; op: "zrem"; member: string; was: number }
    | { id: number; key: string; op: "expire"; seconds: number | null; was: number | null }
    | { id: number; key: string; op: "rename"; to: string }
    | { id: number; key: string; op: "unlink" };

/** Two edits of the same thing: the second replaces the first, so the review shows one command per change. */
export function sameTarget(a: Edit, b: Edit): boolean {
    if (a.key !== b.key) return false;
    if ((a.op === "hset" || a.op === "hdel") && (b.op === "hset" || b.op === "hdel")) return a.field === b.field;
    if ((a.op === "sadd" || a.op === "srem") && (b.op === "sadd" || b.op === "srem")) return a.member === b.member;
    if ((a.op === "zadd" || a.op === "zrem") && (b.op === "zadd" || b.op === "zrem")) return a.member === b.member;
    if (a.op === "lset" && b.op === "lset") return a.index === b.index;
    return a.op === b.op && (a.op === "set" || a.op === "expire" || a.op === "rename" || a.op === "unlink");
}

/** An argument as redis-cli prints it: bare when it can be, in double quotes otherwise. */
export const quote = (arg: string) => (/^[A-Za-z0-9:._\-/@+,]+$/.test(arg) ? arg : JSON.stringify(arg));

/** The exact command an edit sends. */
export function commandOf(edit: Edit): string {
    const key = quote(edit.key);
    switch (edit.op) {
        case "hset":
            return `HSET ${key} ${quote(edit.field)} ${quote(edit.value)}`;
        case "hdel":
            return `HDEL ${key} ${quote(edit.field)}`;
        case "set":
            return `SET ${key} ${quote(edit.value)} KEEPTTL`;
        case "lset":
            return `LSET ${key} ${edit.index} ${quote(edit.value)}`;
        case "sadd":
            return `SADD ${key} ${quote(edit.member)}`;
        case "srem":
            return `SREM ${key} ${quote(edit.member)}`;
        case "zadd":
            return `ZADD ${key} ${edit.score} ${quote(edit.member)}`;
        case "zrem":
            return `ZREM ${key} ${quote(edit.member)}`;
        case "expire":
            return edit.seconds === null ? `PERSIST ${key}` : `EXPIRE ${key} ${Math.round(edit.seconds)}`;
        case "rename":
            return `RENAMENX ${key} ${quote(edit.to)}`;
        case "unlink":
            return `UNLINK ${key}`;
    }
}

/** What an edit does, in words, for the list under the commands. */
export function wordsOf(edit: Edit): string {
    switch (edit.op) {
        case "hset":
            return edit.was === null ? `Add the field ${edit.field}` : `Change ${edit.field}`;
        case "hdel":
            return `Remove the field ${edit.field}`;
        case "set":
            return "Set the value";
        case "lset":
            return `Change item ${edit.index}`;
        case "sadd":
            return `Add ${edit.member}`;
        case "srem":
            return `Remove ${edit.member}`;
        case "zadd":
            return edit.was === null ? `Add ${edit.member}` : `Change the score of ${edit.member}`;
        case "zrem":
            return `Remove ${edit.member}`;
        case "expire":
            return edit.seconds === null ? "Remove the lifetime" : `Expire in ${lifetimeShort(edit.seconds)}`;
        case "rename":
            return `Rename to ${edit.to}`;
        case "unlink":
            return "Delete the key";
    }
}

/** A value with the edits already sent laid over it. */
export function applyEdits(value: RedisValue, edits: Edit[]): RedisValue {
    if (!edits.length) return value;
    let next = value;
    for (const edit of edits) {
        if (next.type === "hash" && edit.op === "hset") {
            const at = next.fields.findIndex(([field]) => field === edit.field);
            const fields = [...next.fields];
            if (at >= 0) fields[at] = [edit.field, edit.value];
            else fields.push([edit.field, edit.value]);
            next = { ...next, fields, total: next.total + (at >= 0 ? 0 : 1) };
        } else if (next.type === "hash" && edit.op === "hdel") {
            next = { ...next, fields: next.fields.filter(([field]) => field !== edit.field), total: next.total - 1 };
        } else if (next.type === "string" && edit.op === "set") {
            next = { ...next, text: edit.value, encoding: next.encoding === "number" && /^-?\d+$/.test(edit.value) ? "number" : "text", bytes: new TextEncoder().encode(edit.value).length };
        } else if (next.type === "list" && edit.op === "lset") {
            const items = [...next.items];
            items[edit.index] = edit.value;
            next = { ...next, items };
        } else if (next.type === "set" && edit.op === "sadd") {
            next = { ...next, members: [edit.member, ...next.members], total: next.total + 1 };
        } else if (next.type === "set" && edit.op === "srem") {
            next = { ...next, members: next.members.filter((member) => member !== edit.member), total: next.total - 1 };
        } else if (next.type === "zset" && edit.op === "zadd") {
            const exists = next.members.some(([member]) => member === edit.member);
            const members: [string, number][] = exists ? next.members.map(([member, score]) => [member, member === edit.member ? edit.score : score]) : [...next.members, [edit.member, edit.score]];
            next = { ...next, members, total: next.total + (exists ? 0 : 1) };
        } else if (next.type === "zset" && edit.op === "zrem") {
            next = { ...next, members: next.members.filter(([member]) => member !== edit.member), total: next.total - 1 };
        }
    }
    return next;
}

// Send to agent (12.4) ------------------------------------------------------------------------------------------------

/** A key as a tag in the chat: `session:8f2c1a7e: hash, 14 fields`. */
export function keyTag(name: string, value: RedisValue): AgentTag {
    const words = `${typeWord[value.type].toLowerCase()}, ${sizeWords(value)}`;
    const known = agentTags.find((tag) => tag.kind === "redis-key" && name.startsWith(tag.label.split(":").slice(0, 2).join(":")) && tag.label.endsWith(words));
    return known ?? { kind: "redis-key", label: `${name}: ${words}`, detail: `From ${upstash.name}` };
}

// JSON as rows ----------------------------------------------------------------------------------------------------------

/** A value that reads as JSON, or null. */
export function parseJson(text: string): unknown {
    const trimmed = text.trim();
    if (!(trimmed.startsWith("{") || trimmed.startsWith("["))) return null;
    try {
        return JSON.parse(trimmed) as unknown;
    } catch {
        return null;
    }
}

/** A score that is a time in milliseconds (BullMQ keeps times as scores). */
export const scoreIsTime = (score: number) => score > 1.5e12 && score < 2.1e12;
/** A stream entry's id starts with its time in milliseconds. */
export const entryTime = (id: string) => Number(id.split("-")[0]);
