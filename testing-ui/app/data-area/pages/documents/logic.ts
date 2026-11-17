// The engine of the Documents page, in fake: the documents of each collection, a MongoDB filter that really runs on
// them (find, sort, fields, limit), the plan of a query, the three stages of the aggregation with their previews,
// the completion of the query bar (dotted field names, operators, values), the Firestore columns and DynamoDB reads.
// Everything comes from data.ts; what data.ts lacks is derived here with fixed seeds (named in the report).

import { NOW, aggregation, dynamoItems, dynamoTable, fighters, firestore, hash, mongoCollections, mongoIndexes, mongoExplain, people, seeded, webhookDocument, webhookShape, type Person } from "../../data";

export type Doc = Record<string, unknown>;
export type CollectionName = (typeof mongoCollections)[number]["name"];

const DAY = 86_400_000;
const iso = (ms: number) => new Date(ms).toISOString();
const pick = <T>(random: () => number, list: readonly T[]): T => list[Math.floor(random() * list.length) % list.length];
const oidAt = (time: number, random: () => number) => `${Math.floor(time / 1000).toString(16)}${Array.from({ length: 16 }, () => "0123456789abcdef"[Math.floor(random() * 16)]).join("")}`;

// The documents of each collection ------------------------------------------------------------------------------------

const docCache = new Map<string, Doc[]>();

/** Every document of a collection, made once. strava_webhooks_raw is data.ts's own; the two others are derived. */
export function docsOf(name: string): Doc[] {
    const cached = docCache.get(name);
    if (cached) return cached;
    const count = mongoCollections.find((item) => item.name === name)?.documents ?? 0;
    const docs = name === "strava_webhooks_raw" ? Array.from({ length: count }, (_, i) => webhookDocument(i)) : name === "dead_letters" ? deadLetters(count) : Array.from({ length: count }, (_, i) => athleteSnapshot(i));
    docCache.set(name, docs);
    return docs;
}

/** dead_letters: the webhooks that failed five times, parked by the worker with their error and payload. */
function deadLetters(count: number): Doc[] {
    const failed = docsOf("strava_webhooks_raw").filter((doc) => (doc.processing as Doc).status === "failed");
    return failed.slice(0, count).map((doc, i) => {
        const random = seeded(i * 3_301 + 17);
        const received = Date.parse((doc.received_at as { $date: string }).$date);
        const dead = received + 31 * 60_000 + Math.floor(random() * 90_000);
        return {
            _id: { $oid: oidAt(dead, random) },
            webhook_id: doc._id,
            queue: "strava-sync",
            owner_id: doc.owner_id,
            object_id: doc.object_id,
            error: (doc.processing as Doc).error,
            attempts: 5,
            first_failed_at: { $date: iso(received + 1_200 + Math.floor(random() * 800)) },
            dead_at: { $date: iso(dead) },
            payload: { aspect_type: doc.aspect_type, event_time: doc.event_time, object_id: doc.object_id, object_type: doc.object_type, owner_id: doc.owner_id, subscription_id: doc.subscription_id },
        };
    });
}

/** athlete_snapshots: what Strava said about each athlete the last time the app asked. */
function athleteSnapshot(index: number): Doc {
    const person = fighters()[index % fighters().length];
    const random = seeded(index * 7_919 + 3);
    const [first, ...rest] = person.displayName.split(" ");
    const at = NOW - index * 287_000 - Math.floor(random() * 60_000);
    return {
        _id: { $oid: oidAt(at, random) },
        athlete_id: person.stravaAthleteId ?? 4_100_000 + Math.floor(random() * 120_000_000),
        firstname: first,
        lastname: rest.join(" "),
        city: person.city.name,
        country: person.city.country,
        premium: random() < 0.34,
        follower_count: Math.floor(random() ** 2 * 900),
        friend_count: Math.floor(random() ** 2 * 400),
        measurement_preference: random() < 0.86 ? "meters" : "feet",
        clubs: person.club ? [{ id: 100_000 + (hash(person.club) % 900_000), name: person.club }] : [],
        snapshot_at: { $date: iso(at) },
    };
}

// Fields: the shape of a sample, for the grid, the drift marks and the completion ---------------------------------------

export type FieldInfo = { path: string; presence: number; types: { type: string; share: number }[]; indexed: boolean; top: { value: unknown; count: number }[]; sample: number; depth: number };

export function typeOf(value: unknown): string {
    if (value === null) return "null";
    if (Array.isArray(value)) return "array";
    if (typeof value === "object") return "$date" in value ? "date" : "$oid" in value ? "objectId" : "object";
    if (typeof value === "number") return Number.isInteger(value) ? "int" : "double";
    if (typeof value === "boolean") return "bool";
    return typeof value;
}

const fieldCache = new Map<string, FieldInfo[]>();

/** Every field of a sample of 1,000 documents (or all of them), as dotted paths, in the order they come. */
export function fieldsOf(name: string): FieldInfo[] {
    const cached = fieldCache.get(name);
    if (cached) return cached;
    const sample = docsOf(name).slice(0, 1000);
    const indexed = new Set(indexesOf(name).map((index) => Object.keys(JSON.parse(index.keys) as Doc)[0]));
    const paths = new Map<string, { count: number; types: Map<string, number>; values: Map<string, number> }>();
    const walk = (doc: Doc, prefix: string) => {
        for (const [key, value] of Object.entries(doc)) {
            const path = prefix + key;
            const entry = paths.get(path) ?? { count: 0, types: new Map<string, number>(), values: new Map<string, number>() };
            entry.count++;
            const type = typeOf(value);
            entry.types.set(type, (entry.types.get(type) ?? 0) + 1);
            if (type !== "object" && type !== "array" && type !== "objectId") {
                const literal = JSON.stringify(value);
                entry.values.set(literal, (entry.values.get(literal) ?? 0) + 1);
            }
            paths.set(path, entry);
            if (type === "object") walk(value as Doc, `${path}.`);
        }
    };
    sample.forEach((doc) => walk(doc, ""));
    // strava_webhooks_raw: the types and presence of the Schema picture itself, so both pages say the same numbers.
    const shape = name === "strava_webhooks_raw" ? new Map(webhookShape().map((field) => [field.path, field])) : null;
    const fields = [...paths.entries()].map(([path, entry]): FieldInfo => {
        const own = shape?.get(path);
        const types = own ? own.types.map((type) => ({ type: type.type, share: type.share })) : [...entry.types.entries()].map(([type, count]) => ({ type, share: count / entry.count })).sort((a, b) => b.share - a.share);
        const top = [...entry.values.entries()]
            .map(([literal, count]) => ({ value: JSON.parse(literal) as unknown, count }))
            .filter((item) => item.count > 1 && typeOf(item.value) !== "date")
            .sort((a, b) => b.count - a.count)
            .slice(0, 6);
        return { path, presence: own?.presence ?? entry.count / sample.length, types, indexed: indexed.has(path), top, sample: sample.length, depth: path.split(".").length - 1 };
    });
    fieldCache.set(name, fields);
    return fields;
}

/** The type most documents have for a field, so a value of another type shows as drift (the event_time bug). */
export function driftOf(fields: FieldInfo[], path: string, value: unknown): string | null {
    const field = fields.find((item) => item.path === path);
    if (!field || value === undefined) return null;
    const type = typeOf(value);
    const main = field.types[0];
    if (type === main.type || type === "null" || main.share < 0.9) return null;
    const numeric = (t: string) => t === "int" || t === "double";
    if (numeric(type) && numeric(main.type)) return null;
    return `${typeWord(type)} here: ${Math.round(main.share * 100)} percent of documents have ${article(typeWord(main.type))}`;
}

export const typeWord = (type: string) => ({ int: "int", double: "double", string: "string", bool: "boolean", date: "date", objectId: "ObjectId", object: "object", array: "array", null: "null" })[type] ?? type;
const article = (word: string) => (/^[aeiouAEIOU]/.test(word) ? `an ${word}` : `a ${word}`);

/** The fields most documents share, top level only: the columns of the grid. */
export function gridFields(name: string): FieldInfo[] {
    return fieldsOf(name).filter((field) => field.depth === 0 && field.presence >= 0.5);
}

// Indexes -------------------------------------------------------------------------------------------------------------

export type MongoIndex = { name: string; keys: string; ops: number; since: string; bytes: number };

export function indexesOf(name: string): MongoIndex[] {
    if (name === "strava_webhooks_raw") return mongoIndexes;
    if (name === "dead_letters") return [{ name: "_id_", keys: '{ "_id": 1 }', ops: 412, since: "28 Oct", bytes: 20_480 }];
    return [
        { name: "_id_", keys: '{ "_id": 1 }', ops: 2_961, since: "28 Oct", bytes: 69_632 },
        { name: "athlete_id_1_snapshot_at_-1", keys: '{ "athlete_id": 1, "snapshot_at": -1 }', ops: 8_114, since: "28 Oct", bytes: 98_304 },
    ];
}

// The filter, as MongoDB runs it ----------------------------------------------------------------------------------------

/** Reads a query part leniently: JSON, or keys without quotes as the shell allows. Empty means `{}`. */
export function parseJson(text: string): { ok: true; value: unknown } | { ok: false; error: string } {
    const trimmed = text.trim();
    if (!trimmed) return { ok: true, value: {} };
    const quoted = trimmed.replace(/([{,]\s*)([A-Za-z_$][\w.$]*)\s*:/g, '$1"$2":');
    try {
        return { ok: true, value: JSON.parse(quoted) as unknown };
    } catch (error) {
        const message = error instanceof Error ? error.message : String(error);
        const at = /position (\d+)/.exec(message);
        return { ok: false, error: at ? `Not valid JSON at character ${Number(at[1]) + 1}` : trimmed.split("{").length !== trimmed.split("}").length ? "A brace is not closed" : "Not valid JSON yet" };
    }
}

const isPlain = (value: unknown): value is Doc => typeof value === "object" && value !== null && !Array.isArray(value);

export function getPath(doc: unknown, path: string): unknown {
    let current = doc;
    for (const part of path.split(".")) {
        if (current === null || typeof current !== "object") return undefined;
        current = Array.isArray(current) ? current[Number(part)] : (current as Doc)[part];
    }
    return current;
}

/** Extended JSON to a comparable value: a date to its milliseconds, an ObjectId to its hex. */
function plain(value: unknown): unknown {
    if (isPlain(value) && typeof value.$date === "string") return Date.parse(value.$date);
    if (isPlain(value) && typeof value.$oid === "string") return value.$oid;
    return value;
}

// BSON's order of types, for sort: null, numbers, strings, objects, arrays, booleans, dates.
function rank(value: unknown): number {
    if (value === null || value === undefined) return 0;
    if (typeof value === "number") return 1;
    if (typeof value === "string") return 2;
    if (isPlain(value) && "$date" in value) return 6;
    if (Array.isArray(value)) return 4;
    if (typeof value === "boolean") return 5;
    return 3;
}

function compare(a: unknown, b: unknown): number {
    const ra = rank(a);
    const rb = rank(b);
    if (ra !== rb) return ra - rb;
    const pa = plain(a);
    const pb = plain(b);
    if (typeof pa === "number" && typeof pb === "number") return pa - pb;
    if (typeof pa === "string" && typeof pb === "string") return pa < pb ? -1 : pa > pb ? 1 : 0;
    if (typeof pa === "boolean" && typeof pb === "boolean") return Number(pa) - Number(pb);
    return 0;
}

/** Comparison only between values of one kind, as MongoDB does: `{ $gt: 3 }` never matches the string "4". */
function sameKind(a: unknown, b: unknown) {
    return rank(a) === rank(b) && rank(a) !== 0;
}

function equal(a: unknown, b: unknown): boolean {
    const pa = plain(a);
    const pb = plain(b);
    if (pa === pb) return true;
    if (pa === undefined && pb === null) return true;
    if (typeof pa !== "object" || typeof pb !== "object" || pa === null || pb === null) return false;
    return JSON.stringify(pa) === JSON.stringify(pb);
}

const bsonTypes: Record<string, (value: unknown) => boolean> = {
    string: (v) => typeof v === "string",
    int: (v) => typeof v === "number" && Number.isInteger(v),
    long: (v) => typeof v === "number" && Number.isInteger(v),
    double: (v) => typeof v === "number" && !Number.isInteger(v),
    number: (v) => typeof v === "number",
    bool: (v) => typeof v === "boolean",
    object: (v) => isPlain(v) && !("$date" in v) && !("$oid" in v),
    array: (v) => Array.isArray(v),
    null: (v) => v === null,
    date: (v) => isPlain(v) && "$date" in v,
    objectId: (v) => isPlain(v) && "$oid" in v,
};

class QueryError extends Error {}

function fieldMatches(value: unknown, condition: unknown): boolean {
    const operators = isPlain(condition) && Object.keys(condition).length > 0 && Object.keys(condition).every((key) => key.startsWith("$")) && !("$date" in condition) && !("$oid" in condition);
    if (!operators) return equal(value, condition) || (Array.isArray(value) && value.some((item) => equal(item, condition)));
    return Object.entries(condition).every(([op, arg]) => {
        switch (op) {
            case "$eq":
                return equal(value, arg);
            case "$ne":
                return !equal(value, arg);
            case "$gt":
                return sameKind(value, arg) && compare(value, arg) > 0;
            case "$gte":
                return sameKind(value, arg) && compare(value, arg) >= 0;
            case "$lt":
                return sameKind(value, arg) && compare(value, arg) < 0;
            case "$lte":
                return sameKind(value, arg) && compare(value, arg) <= 0;
            case "$in":
                if (!Array.isArray(arg)) throw new QueryError("$in needs a list: [ ... ]");
                return arg.some((item) => equal(value, item));
            case "$nin":
                if (!Array.isArray(arg)) throw new QueryError("$nin needs a list: [ ... ]");
                return !arg.some((item) => equal(value, item));
            case "$exists":
                return arg ? value !== undefined : value === undefined;
            case "$type": {
                const test = bsonTypes[String(arg)];
                if (!test) throw new QueryError(`Unknown type "${String(arg)}" for $type`);
                return test(value);
            }
            case "$regex":
                try {
                    return typeof value === "string" && new RegExp(String(arg), String((condition as Doc).$options ?? "")).test(value);
                } catch {
                    throw new QueryError("The pattern of $regex is not valid");
                }
            case "$options":
                return true;
            case "$size":
                return Array.isArray(value) && value.length === arg;
            case "$not":
                return !fieldMatches(value, arg);
            case "$elemMatch":
                return Array.isArray(value) && value.some((item) => (isPlain(item) ? matches(item, arg as Doc) : fieldMatches(item, arg)));
            default:
                throw new QueryError(`Unknown operator ${op}`);
        }
    });
}

export function matches(doc: Doc, filter: Doc): boolean {
    return Object.entries(filter).every(([key, condition]) => {
        if (key === "$and" || key === "$or" || key === "$nor") {
            if (!Array.isArray(condition)) throw new QueryError(`${key} needs a list of conditions`);
            const each = condition.map((item) => matches(doc, item as Doc));
            return key === "$and" ? each.every(Boolean) : key === "$or" ? each.some(Boolean) : !each.some(Boolean);
        }
        if (key.startsWith("$")) throw new QueryError(`Unknown operator ${key} at the top of the filter`);
        return fieldMatches(getPath(doc, key), condition);
    });
}

function sortDocs(docs: Doc[], sort: Doc): Doc[] {
    const keys = Object.entries(sort);
    if (!keys.length) return docs;
    return [...docs].sort((a, b) => {
        for (const [path, dir] of keys) {
            const order = compare(getPath(a, path), getPath(b, path)) * (Number(dir) < 0 ? -1 : 1);
            if (order) return order;
        }
        return 0;
    });
}

function setPath(target: Doc, path: string, value: unknown) {
    const parts = path.split(".");
    let current = target;
    parts.slice(0, -1).forEach((part) => {
        if (!isPlain(current[part])) current[part] = {};
        current = current[part] as Doc;
    });
    current[parts[parts.length - 1]] = value;
}

function project(doc: Doc, fields: Doc): Doc {
    const entries = Object.entries(fields);
    if (!entries.length) return doc;
    const including = entries.some(([key, on]) => key !== "_id" && Boolean(on));
    if (including) {
        const out: Doc = {};
        if (fields._id !== 0 && fields._id !== false) out._id = doc._id;
        for (const [path, on] of entries) {
            const value = getPath(doc, path);
            if (on && path !== "_id" && value !== undefined) setPath(out, path, value);
        }
        return out;
    }
    const out = JSON.parse(JSON.stringify(doc)) as Doc;
    for (const [path] of entries) {
        const parts = path.split(".");
        const parent = parts.length > 1 ? getPath(out, parts.slice(0, -1).join(".")) : out;
        if (isPlain(parent)) delete parent[parts[parts.length - 1]];
    }
    return out;
}

// The plan of a query -------------------------------------------------------------------------------------------------

export type Plan = { stage: "COLLSCAN" | "IXSCAN"; index: string | null; field: string | null; examined: number; returned: number; ms: number; hint: string; warn: boolean };

function planOf(name: string, filter: Doc, sort: Doc, matched: number, returned: number): Plan {
    const total = docsOf(name).length;
    const firsts = new Map(indexesOf(name).map((index) => [Object.keys(JSON.parse(index.keys) as Doc)[0], index.name]));
    const keys = Object.keys(filter).filter((key) => !key.startsWith("$"));
    const usable = keys.find((key) => firsts.has(key));
    const fullScanMs = Math.round(4 + (total / 4_812) * 14);
    if (usable) {
        const index = firsts.get(usable) ?? null;
        const examined = docsOf(name).filter((doc) => fieldMatches(getPath(doc, usable), filter[usable])).length;
        return { stage: "IXSCAN", index, field: usable, examined, returned, ms: Math.max(1, Math.round(examined / 140)), hint: `Uses the index ${index}: it reads ${examined === 1 ? "1 document" : `${examined.toLocaleString("en-US")} documents`}, not all ${total.toLocaleString("en-US")}.`, warn: false };
    }
    const sortKey = Object.keys(sort)[0];
    if (!keys.length && sortKey && firsts.has(sortKey)) {
        const index = firsts.get(sortKey) ?? null;
        return { stage: "IXSCAN", index, field: sortKey, examined: returned, returned, ms: Math.max(1, Math.round(returned / 140)), hint: `No filter. The sort walks the index ${index}, so it reads only the documents it returns.`, warn: false };
    }
    if (!keys.length) return { stage: "COLLSCAN", index: null, field: null, examined: returned, returned, ms: Math.max(1, Math.round(returned / 140)), hint: "No filter: the documents in the order they are stored.", warn: false };
    const field = keys[0];
    // The one plan data.ts gives, for the sport query, keeps its own numbers.
    const given = JSON.stringify(filter) === JSON.stringify(JSON.parse(mongoExplain.query));
    return { stage: "COLLSCAN", index: null, field, examined: given ? mongoExplain.docsExamined : total, returned: matched, ms: given ? mongoExplain.ms : fullScanMs, hint: given ? mongoExplain.hint : `No index on ${field}: the query reads every document.`, warn: true };
}

// Find ----------------------------------------------------------------------------------------------------------------

export type QueryText = { filter: string; sort: string; project: string; limit: string };
export type QueryPart = keyof QueryText;
export type FindResult = { ok: true; docs: Doc[]; matched: number; plan: Plan; ms: number } | { ok: false; part: QueryPart; error: string };

export function find(name: string, query: QueryText): FindResult {
    const parts: Record<Exclude<QueryPart, "limit">, Doc> = { filter: {}, sort: {}, project: {} };
    for (const part of ["filter", "sort", "project"] as const) {
        const parsed = parseJson(query[part]);
        if (!parsed.ok) return { ok: false, part, error: parsed.error };
        if (!isPlain(parsed.value)) return { ok: false, part, error: "Write an object: { ... }" };
        parts[part] = parsed.value;
    }
    const limit = query.limit.trim() ? Number(query.limit) : 0;
    if (!Number.isInteger(limit) || limit < 0) return { ok: false, part: "limit", error: "A whole number, or empty for no limit" };
    let matched: Doc[];
    try {
        matched = docsOf(name).filter((doc) => matches(doc, parts.filter));
    } catch (error) {
        return { ok: false, part: "filter", error: error instanceof Error ? error.message : String(error) };
    }
    const sorted = sortDocs(matched, parts.sort);
    const limited = limit ? sorted.slice(0, limit) : sorted;
    const plan = planOf(name, parts.filter, parts.sort, matched.length, limited.length);
    return { ok: true, docs: limited.map((doc) => project(doc, parts.project)), matched: matched.length, plan, ms: plan.ms };
}

/** The filter in words, for the variant that shows the query as a sentence. */
export function queryInWords(query: QueryText): string {
    const filter = parseJson(query.filter);
    const sort = parseJson(query.sort);
    const words: string[] = [];
    const value = (v: unknown) => (isPlain(v) && typeof v.$date === "string" ? new Date(v.$date).toLocaleDateString("en-GB", { day: "numeric", month: "short" }) : JSON.stringify(v));
    const opWords: Record<string, string> = { $eq: "is", $ne: "is not", $gt: "is above", $gte: "is at least", $lt: "is below", $lte: "is at most", $in: "is one of", $nin: "is none of", $type: "is of type", $regex: "matches", $size: "has the size" };
    const describe = (doc: Doc): string[] =>
        Object.entries(doc).flatMap(([key, condition]) => {
            if (key === "$or" && Array.isArray(condition)) return [`either ${condition.map((item) => describe(item as Doc).join(" and ")).join(", or ")}`];
            if (key === "$and" && Array.isArray(condition)) return condition.flatMap((item) => describe(item as Doc));
            const ops = isPlain(condition) && Object.keys(condition).every((op) => op.startsWith("$")) && !("$date" in condition) ? Object.entries(condition) : null;
            if (!ops) return [`${key} is ${value(condition)}`];
            return ops.filter(([op]) => op !== "$options").map(([op, arg]) => (op === "$exists" ? `${key} ${arg ? "is there" : "is missing"}` : `${key} ${opWords[op] ?? op} ${Array.isArray(arg) ? arg.map(value).join(", ") : value(arg)}`));
        });
    if (filter.ok && isPlain(filter.value)) words.push(...describe(filter.value));
    const head = words.length ? `Where ${words.join(", and ")}` : "Every document";
    let order = "";
    if (sort.ok && isPlain(sort.value)) {
        const [key, dir] = Object.entries(sort.value)[0] ?? [];
        if (key) order = Number(dir) < 0 ? `, ${key} newest or highest first` : `, ${key} oldest or lowest first`;
    }
    const limit = query.limit.trim() ? `, ${Number(query.limit).toLocaleString("en-US")} at most` : "";
    return `${head}${order}${limit}.`;
}

// The aggregation -----------------------------------------------------------------------------------------------------

export type Stage = { id: string; stage: string; body: string; on: boolean };
export type StageResult = { ok: true; count: number; preview: Doc[]; ms: number; off: boolean } | { ok: false; error: string };

/** The pipeline of a collection: strava_webhooks_raw has data.ts's three stages, the others start empty. */
export function pipelineOf(name: string): Stage[] {
    return name === "strava_webhooks_raw" ? aggregation.map((item, i) => ({ id: `s${i}`, stage: item.stage, body: item.body, on: true })) : [];
}

const fieldRef = (value: unknown, doc: Doc): unknown => (typeof value === "string" && value.startsWith("$") ? getPath(doc, value.slice(1)) : isPlain(value) ? Object.fromEntries(Object.entries(value).map(([key, inner]) => [key, fieldRef(inner, doc)])) : value);

function group(docs: Doc[], spec: Doc): Doc[] {
    if (!("_id" in spec)) throw new QueryError("$group needs an _id");
    const groups = new Map<string, { id: unknown; docs: Doc[] }>();
    for (const doc of docs) {
        const id = fieldRef(spec._id, doc) ?? null;
        const key = JSON.stringify(id);
        const entry = groups.get(key) ?? { id, docs: [] };
        entry.docs.push(doc);
        groups.set(key, entry);
    }
    return [...groups.values()].map(({ id, docs: members }) => {
        const out: Doc = { _id: id };
        for (const [field, accumulator] of Object.entries(spec)) {
            if (field === "_id") continue;
            if (!isPlain(accumulator)) throw new QueryError(`${field} needs an accumulator, like { "$sum": 1 }`);
            const [op, arg] = Object.entries(accumulator)[0] ?? [];
            const values = members.map((doc) => fieldRef(arg, doc)).filter((value) => value !== undefined && value !== null);
            if (op === "$sum") out[field] = members.reduce((sum, doc) => sum + (typeof arg === "number" ? arg : Number(fieldRef(arg, doc)) || 0), 0);
            else if (op === "$avg") out[field] = values.length ? Math.round((values.reduce((sum: number, value) => sum + Number(value), 0) / values.length) * 10) / 10 : null;
            else if (op === "$max") out[field] = values.reduce((best, value) => (best === undefined || compare(value, best) > 0 ? value : best), undefined as unknown) ?? null;
            else if (op === "$min") out[field] = values.reduce((best, value) => (best === undefined || compare(value, best) < 0 ? value : best), undefined as unknown) ?? null;
            else if (op === "$first") out[field] = values[0] ?? null;
            else if (op === "$last") out[field] = values[values.length - 1] ?? null;
            else if (op === "$push") out[field] = values;
            else if (op === "$addToSet") out[field] = [...new Map(values.map((value) => [JSON.stringify(value), value])).values()];
            else throw new QueryError(`Unknown accumulator ${String(op)}`);
        }
        return out;
    });
}

function runStage(docs: Doc[], stage: string, body: Doc | number | string): Doc[] {
    switch (stage) {
        case "$match":
            return docs.filter((doc) => matches(doc, body as Doc));
        case "$group":
            return group(docs, body as Doc);
        case "$sort":
            return sortDocs(docs, body as Doc);
        case "$limit":
            return docs.slice(0, Number(body));
        case "$skip":
            return docs.slice(Number(body));
        case "$project":
            return docs.map((doc) => project(doc, body as Doc));
        case "$count":
            return [{ [String(body)]: docs.length }];
        case "$unwind": {
            const path = String(body).replace(/^\$/, "");
            return docs.flatMap((doc) => {
                const value = getPath(doc, path);
                return Array.isArray(value) ? value.map((item) => ({ ...doc, [path]: item })) : [];
            });
        }
        default:
            throw new QueryError(`Unknown stage ${stage}`);
    }
}

/** Each stage with what it outputs: the count and the first three documents (12.8.2, the stage previews). */
export function runPipeline(name: string, stages: Stage[]): StageResult[] {
    let docs = docsOf(name);
    let broken = false;
    return stages.map((stage, i) => {
        if (broken) return { ok: false, error: "Waiting for the stage above" };
        if (!stage.on) return { ok: true, count: docs.length, preview: docs.slice(0, 20), ms: 0, off: true };
        const parsed = parseJson(stage.body);
        if (!parsed.ok) {
            broken = true;
            return { ok: false, error: parsed.error };
        }
        try {
            docs = runStage(docs, stage.stage, parsed.value as Doc);
        } catch (error) {
            broken = true;
            return { ok: false, error: error instanceof Error ? error.message : String(error) };
        }
        return { ok: true, count: docs.length, preview: docs.slice(0, 20), ms: Math.max(1, Math.round(docsOf(name).length / (i === 0 ? 300 : 2_400))), off: false };
    });
}

export const stageKinds = [
    { stage: "$match", doc: "Keeps the documents that match a filter", body: "{ }" },
    { stage: "$group", doc: "One document per value of _id, with sums and counts", body: '{ "_id": "$owner_id", "count": { "$sum": 1 } }' },
    { stage: "$sort", doc: "Puts the documents in order", body: '{ "received_at": -1 }' },
    { stage: "$project", doc: "Keeps or leaves out fields", body: '{ "aspect_type": 1 }' },
    { stage: "$limit", doc: "Keeps the first documents", body: "20" },
    { stage: "$count", doc: "One document with the count", body: '"documents"' },
];

// Completion of the query bar (12.7, point 7: field names from a sample, then the operators) -------------------------------

export type Suggestion = { id: string; kind: "field" | "operator" | "value"; label: string; insert: string; after?: string; fact?: string; indexed?: boolean; why?: string; field?: FieldInfo; doc?: string; share?: number };
export type SuggestMode = "filter" | "sort" | "project";
export type SuggestAnswer = { items: Suggestion[]; from: number; to: number; typed: string; slot: "key" | "operator" | "value" };

export const operators = [
    { op: "$eq", fact: "equal", doc: "Matches the value exactly. The same as writing the value alone." },
    { op: "$ne", fact: "not equal", doc: "Every document where the field is not this value, or is missing." },
    { op: "$gt", fact: "more than", doc: "Greater than the value. Numbers compare with numbers only: a string never matches." },
    { op: "$gte", fact: "at least", doc: "Greater than or equal to the value. Numbers compare with numbers only." },
    { op: "$lt", fact: "less than", doc: "Less than the value. Dates compare with dates: write { \"$date\": \"...\" }." },
    { op: "$lte", fact: "at most", doc: "Less than or equal to the value." },
    { op: "$in", fact: "one of", doc: "The field equals one of the values of the list.", insert: '"$in": [', after: "]" },
    { op: "$nin", fact: "none of", doc: "The field equals none of the values of the list.", insert: '"$nin": [', after: "]" },
    { op: "$exists", fact: "is there", doc: "true: the field is there. false: the field is missing from the document." },
    { op: "$type", fact: "type is", doc: "The value has this type: \"string\", \"int\", \"double\", \"date\", \"object\", \"array\", \"null\"." },
    { op: "$regex", fact: "pattern", doc: "Text that matches a regular expression. Add \"$options\": \"i\" to ignore case." },
    { op: "$size", fact: "array length", doc: "An array with exactly this many items." },
    { op: "$elemMatch", fact: "item matches", doc: "An array with at least one item that matches every condition." },
    { op: "$not", fact: "opposite", doc: "Every document the inner condition does not match." },
] as const;
const logical = [
    { op: "$and", fact: "all of", doc: "Every condition of the list must match.", insert: '"$and": [{ ', after: " }]" },
    { op: "$or", fact: "any of", doc: "At least one condition of the list matches.", insert: '"$or": [{ ', after: " }]" },
    { op: "$nor", fact: "none of", doc: "No condition of the list matches.", insert: '"$nor": [{ ', after: " }]" },
] as const;

type Frame = { kind: "obj" | "arr"; key: string | null; expect: "key" | "value" };

/** What fits where the cursor is: a field name, an operator or a value, and the letters typed so far. */
export function suggest(text: string, cursor: number, fields: FieldInfo[], mode: SuggestMode): SuggestAnswer | null {
    const stack: Frame[] = [];
    let quote = -1;
    let quoteIsKey = false;
    let bare = "";
    for (let i = 0; i < cursor; i++) {
        const ch = text[i];
        const top = stack[stack.length - 1];
        if (quote >= 0) {
            if (ch === "\\") i++;
            else if (ch === '"') {
                if (quoteIsKey && top) top.key = text.slice(quote + 1, i);
                quote = -1;
            }
            continue;
        }
        if (ch === '"') {
            quote = i;
            quoteIsKey = top?.kind === "obj" && top.expect === "key";
            continue;
        }
        if (top?.kind === "obj" && top.expect === "key" && /[\w$.]/.test(ch)) {
            bare += ch;
            continue;
        }
        if (ch === "{") stack.push({ kind: "obj", key: null, expect: "key" });
        else if (ch === "[") stack.push({ kind: "arr", key: null, expect: "value" });
        else if (ch === "}" || ch === "]") stack.pop();
        else if (ch === ":" && top?.kind === "obj") {
            if (bare) top.key = bare;
            top.expect = "value";
        } else if (ch === "," && top?.kind === "obj") {
            top.expect = "key";
            top.key = null;
        }
        if (!/[\w$.]/.test(ch)) bare = "";
    }
    const top = stack[stack.length - 1];
    const parent = stack[stack.length - 2];
    const grand = stack[stack.length - 3];
    const inQuote = quote >= 0;
    const closing = text[cursor] === '"' ? 1 : 0;
    const trailing = /[\w$.\-]*$/.exec(text.slice(0, cursor))?.[0] ?? "";

    // An empty bar: the fields, wrapped in braces.
    if (!top) {
        if (text.trim() && text.slice(0, cursor).trim()) return null;
        const items = keyItems(fields, mode, trailing.startsWith("$") ? "ops" : "fields", true);
        return { items: rankSuggestions(items, trailing), from: cursor - trailing.length, to: cursor, typed: trailing, slot: "key" };
    }

    // A key: a field, or an operator inside a field's object.
    if ((top.kind === "obj" && top.expect === "key") || (inQuote && quoteIsKey)) {
        const typed = inQuote ? text.slice(quote + 1, cursor) : trailing;
        const from = inQuote ? quote : cursor - trailing.length;
        // Only right after an opening brace or a comma: not in the middle of a key already written.
        if (!/[{,]$/.test(text.slice(0, from).trimEnd())) return null;
        const parentKey = parent?.kind === "obj" ? parent.key : parent?.kind === "arr" ? null : null;
        const insideField = mode === "filter" && parentKey !== null && !parentKey.startsWith("$");
        const insideNot = mode === "filter" && parentKey === "$not";
        const listOfConditions = parent?.kind === "arr" && grand?.kind === "obj" && (grand.key === "$and" || grand.key === "$or" || grand.key === "$nor");
        const kind = insideField || insideNot || (mode === "filter" && typed.startsWith("$") && !listOfConditions && stack.length > 1) ? "ops" : mode === "filter" && typed.startsWith("$") ? "logical" : "fields";
        const items = keyItems(fields, mode, kind, false);
        return { items: rankSuggestions(items, typed), from, to: cursor + (inQuote ? closing : 0), typed, slot: kind === "fields" ? "key" : "operator" };
    }

    // A value: of the field, or of the field the operator belongs to.
    const owner = top.kind === "obj" ? top.key : parent?.kind === "obj" ? parent.key : null;
    const fieldKey = owner && !owner.startsWith("$") ? owner : top.kind === "obj" && parent?.kind === "obj" ? parent.key : top.kind === "arr" && grand?.kind === "obj" ? grand.key : null;
    const typed = inQuote ? text.slice(quote + 1, cursor) : trailing;
    const from = inQuote ? quote : cursor - trailing.length;
    // Only where a value starts: after the colon, or in a list. Not after a value already written.
    if (!/[:[,]$/.test(text.slice(0, from).trimEnd())) return null;
    const items = valueItems(fields, mode, owner, fieldKey, typed);
    if (!items.length) return null;
    return { items: rankSuggestions(items, typed), from, to: cursor + (inQuote ? closing : 0), typed, slot: "value" };
}

function rankSuggestions(items: Suggestion[], typed: string): Suggestion[] {
    const query = typed.toLowerCase().replace(/^"/, "");
    if (!query) return items;
    return items
        .map((item) => {
            const label = item.label.toLowerCase().replace(/^"/, "");
            const last = label.split(".").pop() ?? label;
            const score = label.startsWith(query) ? 3 : last.startsWith(query) ? 2.5 : label.includes(query) ? 2 : looseIn(query, label) ? 1 : 0;
            return { item, score };
        })
        .filter((entry, _, all) => entry.score > (all.some((other) => other.score >= 2) ? 1 : 0))
        .sort((a, b) => b.score - a.score)
        .map((entry) => entry.item);
}

function looseIn(query: string, label: string) {
    let from = 0;
    for (const ch of query) {
        const at = label.indexOf(ch, from);
        if (at < 0) return false;
        from = at + 1;
    }
    return true;
}

function keyItems(fields: FieldInfo[], mode: SuggestMode, kind: "fields" | "ops" | "logical", wrap: boolean): Suggestion[] {
    if (kind === "ops") return operators.map((item) => ({ id: item.op, kind: "operator", label: item.op, insert: "insert" in item ? item.insert : `"${item.op}": `, after: "after" in item ? item.after : undefined, fact: item.fact, doc: item.doc }));
    if (kind === "logical") return logical.map((item) => ({ id: item.op, kind: "operator", label: item.op, insert: item.insert, after: item.after, fact: item.fact, doc: item.doc }));
    // Fields that hold an object are offered too (for $exists), after their leaves: most present first, indexed first.
    const ordered = [...fields].sort((a, b) => Number(b.indexed) - Number(a.indexed) || b.presence - a.presence || a.depth - b.depth);
    const items: Suggestion[] = ordered.map((field) => ({
        id: field.path,
        kind: "field",
        label: field.path,
        insert: `${wrap ? "{ " : ""}"${field.path}": `,
        after: wrap ? " }" : undefined,
        fact: field.types.map((type) => typeWord(type.type)).slice(0, 2).join(" or "),
        indexed: mode === "filter" && field.indexed,
        why: field.indexed && mode !== "project" ? (mode === "sort" ? "Indexed: a sort on it reads no extra document" : "Indexed, so a filter on it is fast") : field.presence < 0.995 ? `Missing in ${Math.round((1 - field.presence) * 100)} percent of the sample` : "In every document of the sample",
        field,
    }));
    if (mode === "filter") items.push(...logical.map((item): Suggestion => ({ id: item.op, kind: "operator", label: item.op, insert: wrap ? `{ ${item.insert}` : item.insert, after: wrap ? `${item.after} }` : item.after, fact: item.fact, doc: item.doc })));
    return items;
}

function valueItems(fields: FieldInfo[], mode: SuggestMode, owner: string | null, fieldKey: string | null, typed: string): Suggestion[] {
    if (mode === "sort")
        return [
            { id: "-1", kind: "value", label: "-1", insert: "-1", fact: "newest or highest first", doc: "Descending" },
            { id: "1", kind: "value", label: "1", insert: "1", fact: "oldest or lowest first", doc: "Ascending" },
        ];
    if (mode === "project")
        return [
            { id: "1", kind: "value", label: "1", insert: "1", fact: "keep this field", doc: "Only the fields set to 1 come back, with _id" },
            { id: "0", kind: "value", label: "0", insert: "0", fact: "leave it out", doc: "Every field comes back but the ones set to 0" },
        ];
    if (owner === "$exists")
        return [
            { id: "true", kind: "value", label: "true", insert: "true", fact: "the field is there" },
            { id: "false", kind: "value", label: "false", insert: "false", fact: "the field is missing" },
        ];
    if (owner === "$type") return ["string", "int", "double", "date", "object", "array", "null", "bool"].map((type) => ({ id: type, kind: "value", label: `"${type}"`, insert: `"${type}"`, fact: "type" }));
    if (typed.startsWith("$") || typed.startsWith('"$')) return [];
    const field = fields.find((item) => item.path === fieldKey);
    if (!field) return [];
    if (field.types[0].type === "date") {
        const midnight = Date.parse("2026-11-14T23:00:00Z");
        return [
            { id: "today", kind: "value", label: `{ "$date": "${iso(midnight)}" }`, insert: `{ "$date": "${iso(midnight)}" }`, fact: "today, from midnight in Paris" },
            { id: "week", kind: "value", label: `{ "$date": "${iso(midnight - 6 * DAY)}" }`, insert: `{ "$date": "${iso(midnight - 6 * DAY)}" }`, fact: "the last 7 days" },
        ];
    }
    return field.top.map((item) => {
        const literal = JSON.stringify(item.value);
        return { id: literal, kind: "value", label: literal, insert: literal, fact: `${Math.max(1, Math.round((item.count / field.sample) * 100))} percent`, share: item.count / field.sample, field, why: `In ${item.count.toLocaleString("en-US")} of the ${field.sample.toLocaleString("en-US")} documents of the sample` };
    });
}

// JSON, colored like Graphite's editor (Vitesse Dark) ------------------------------------------------------------------

export const code = { key: "#B8A965", op: "#CB7676", str: "#C98A7D", num: "#4C9A91", lit: "#4D9375", punct: "#7C7B76", plain: "#DBD7CA" };
export type Token = { text: string; kind: keyof typeof code | "space" };

export function tokens(text: string): Token[] {
    const out: Token[] = [];
    const pattern = /"(?:[^"\\]|\\.)*"?|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?|true|false|null|[{}[\]:,]|\s+|[^\s{}[\]:,"]+/g;
    for (const match of text.matchAll(pattern)) {
        const part = match[0];
        const after = text.slice((match.index ?? 0) + part.length);
        const isKey = /^\s*:/.test(after);
        if (/^\s+$/.test(part)) out.push({ text: part, kind: "space" });
        else if (part.startsWith('"')) out.push({ text: part, kind: isKey ? (part.startsWith('"$') ? "op" : "key") : "str" });
        else if (/^-?\d/.test(part)) out.push({ text: part, kind: "num" });
        else if (part === "true" || part === "false" || part === "null") out.push({ text: part, kind: "lit" });
        else if (/^[{}[\]:,]$/.test(part)) out.push({ text: part, kind: "punct" });
        else out.push({ text: part, kind: isKey ? (part.startsWith("$") ? "op" : "key") : "plain" });
    }
    return out;
}

/** A document as Extended JSON, the way MongoDB's shell and Compass print it. */
export const ejson = (doc: unknown) => JSON.stringify(doc, null, 2);

/** An ObjectId, short: the time part and the end, as people read them. */
export const shortId = (oid: string) => `${oid.slice(0, 8)}…${oid.slice(-6)}`;

// Firestore: the columns ----------------------------------------------------------------------------------------------

export type FsDoc = { id: string; fields: Record<string, unknown>; subcollections: string[] };
export type FsCollection = { path: string; name: string; docs: FsDoc[]; total: number };

let usersLegacy: FsDoc[] | null = null;
let invites: FsDoc[] | null = null;
const events = new Map<string, FsDoc[]>();

const eventTitles: Record<string, string[]> = {
    Run: ["Long run", "Track session", "Tempo along the canal", "Easy shakeout"],
    Ride: ["Group ride", "Hill repeats", "Coffee ride", "Gravel loop"],
    Swim: ["Lake swim at dawn", "Open water technique", "Pool intervals"],
    TrailRun: ["Hill trail session", "Ridge run", "Night trail with headlamps"],
};

function clubEvents(clubId: string, name: string): FsDoc[] {
    const cached = events.get(clubId);
    if (cached) return cached;
    const random = seeded(hash(clubId));
    const sport = /cycl|velo|bike|ride/i.test(name) ? "Ride" : /swim|triath/i.test(name) ? "Swim" : /trail|hills/i.test(name) ? "TrailRun" : "Run";
    const titles = eventTitles[sport];
    const docs = Array.from({ length: 2 + Math.floor(random() * 3) }, (_, i) => {
        const starts = NOW + (i * 3 + 1 + Math.floor(random() * 3)) * DAY - ((NOW / 3_600_000) % 24) * 3_600_000 + (7 + Math.floor(random() * 3)) * 3_600_000;
        const title = titles[i % titles.length];
        return { id: `${new Date(starts).toISOString().slice(0, 10)}-${title.toLowerCase().replace(/[^a-z]+/g, "-")}`, fields: { title, sport, startsAt: { __timestamp: iso(starts) }, distanceKm: sport === "Swim" ? 2 + Math.floor(random() * 3) : 8 + Math.floor(random() * 22), goingCount: 3 + Math.floor(random() * 18) }, subcollections: [] };
    });
    events.set(clubId, docs);
    return docs;
}

function legacyUsers(): FsDoc[] {
    usersLegacy ??= fighters()
        .slice(0, 1_804)
        .map((person: Person, i) => {
            const random = seeded(i * 131 + 5);
            return {
                id: person.id,
                fields: { displayName: person.displayName, username: person.username, city: person.city.name, sports: [...person.sports], createdAt: { __timestamp: person.createdAt }, stravaLinked: person.stravaAthleteId !== null, migratedToSupabase: random() < 0.93 },
                subcollections: random() < 0.6 ? ["devices"] : [],
            };
        });
    return usersLegacy;
}

function legacyInvites(): FsDoc[] {
    invites ??= Array.from({ length: 412 }, (_, i) => {
        const random = seeded(i * 89 + 41);
        const club = pick(random, firestore.clubs);
        const by = club.members[0] ?? { id: people[i % people.length].id };
        const code = Array.from({ length: 6 }, () => "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"[Math.floor(random() * 32)]).join("");
        const created = NOW - Math.floor(random() * 700) * DAY;
        return { id: code, fields: { club: { __ref: `clubs/${club.id}` }, createdBy: { __ref: `users_legacy/${by.id}` }, uses: Math.floor(random() ** 2 * 30), maxUses: 50, createdAt: { __timestamp: iso(created) }, expiresAt: { __timestamp: iso(created + 30 * DAY) } }, subcollections: [] };
    });
    return invites;
}

const appConfig: FsDoc[] = [
    { id: "android", fields: { latestVersion: "3.0.2", minimumVersion: "2.9.0", forceUpdate: false, storeUrl: "https://play.google.com/store/apps/details?id=app.fitfight" }, subcollections: [] },
    { id: "features", fields: { clubs: true, fightsV2: true, stravaWebhooks: true, leaderboardCacheSeconds: 30, maintenance: null }, subcollections: [] },
    { id: "ios", fields: { latestVersion: "3.0.2", minimumVersion: "2.9.8", forceUpdate: true, storeUrl: "https://apps.apple.com/app/fitfight/id6471820433" }, subcollections: [] },
];

/** The documents of a collection path: `clubs`, `clubs/paris-running-club/members`. */
export function fsCollection(path: string): FsCollection {
    const parts = path.split("/");
    const name = parts[parts.length - 1];
    let docs: FsDoc[] = [];
    if (parts.length === 1) {
        if (name === "clubs") docs = firestore.clubs.map((club) => ({ id: club.id, fields: club.fields, subcollections: club.subcollections }));
        else if (name === "users_legacy") docs = legacyUsers();
        else if (name === "invites") docs = legacyInvites();
        else if (name === "app_config") docs = appConfig;
    } else if (parts[0] === "clubs") {
        const club = firestore.clubs.find((item) => item.id === parts[1]);
        if (club && name === "members") docs = club.members.map((member) => ({ id: member.id, fields: member.fields, subcollections: [] }));
        if (club && name === "events") docs = clubEvents(club.id, club.fields.name);
    } else if (parts[0] === "users_legacy" && name === "devices") {
        const random = seeded(hash(parts[1]));
        docs = Array.from({ length: 1 + Math.floor(random() * 2) }, (_, i) => ({ id: i === 0 ? "primary" : "secondary", fields: { platform: random() < 0.7 ? "ios" : "android", appVersion: pick(random, ["2.4.1", "2.6.0", "2.8.3"]), lastSeen: { __timestamp: iso(NOW - Math.floor(250 + random() * 400) * DAY) } }, subcollections: [] }));
    }
    const total = parts.length === 1 ? (firestore.collections.find((item) => item.name === name)?.documents ?? docs.length) : docs.length;
    return { path, name, docs, total };
}

export const fsTypeOf = (value: unknown) => (value === null ? "null" : Array.isArray(value) ? "array" : typeof value === "object" ? ("__timestamp" in value ? "timestamp" : "__ref" in value ? "reference" : "map") : typeof value === "number" ? "number" : typeof value === "boolean" ? "boolean" : "string");

export type FsWhere = { id: string; field: string; op: "==" | "!=" | "<" | "<=" | ">" | ">=" | "array-contains" | "in"; value: string };
export type FsQuery = { where: FsWhere[]; orderBy: { field: string; dir: "asc" | "desc" } | null; limit: string };
export const fsOps: FsWhere["op"][] = ["==", "!=", "<", "<=", ">", ">=", "array-contains", "in"];

const fsValue = (text: string): unknown => {
    const trimmed = text.trim().replace(/^"(.*)"$/, "$1");
    if (trimmed === "true" || trimmed === "false") return trimmed === "true";
    if (trimmed === "null") return null;
    if (trimmed !== "" && !Number.isNaN(Number(trimmed))) return Number(trimmed);
    return trimmed;
};
const fsPlain = (value: unknown) => (value && typeof value === "object" && "__timestamp" in value ? Date.parse(String((value as { __timestamp: string }).__timestamp)) : value && typeof value === "object" && "__ref" in value ? String((value as { __ref: string }).__ref) : value);

/** Firestore's where, orderBy and limit on the documents of a column. */
export function fsRun(docs: FsDoc[], query: FsQuery): FsDoc[] {
    let out = docs.filter((doc) =>
        query.where.every((rule) => {
            if (!rule.field) return true;
            const value = fsPlain(doc.fields[rule.field]);
            const target = fsValue(rule.value);
            if (rule.op === "array-contains") return Array.isArray(value) && value.includes(target);
            if (rule.op === "in") return rule.value.split(",").map(fsValue).includes(value);
            if (rule.op === "==") return value === target;
            if (rule.op === "!=") return value !== undefined && value !== target;
            if (typeof value !== typeof target || value === undefined) return false;
            const a = value as number | string;
            const b = target as number | string;
            return rule.op === "<" ? a < b : rule.op === "<=" ? a <= b : rule.op === ">" ? a > b : a >= b;
        }),
    );
    if (query.orderBy?.field) {
        const { field, dir } = query.orderBy;
        out = out.filter((doc) => doc.fields[field] !== undefined).sort((x, y) => {
            const a = fsPlain(x.fields[field]) as number | string;
            const b = fsPlain(y.fields[field]) as number | string;
            return (a < b ? -1 : a > b ? 1 : 0) * (dir === "desc" ? -1 : 1);
        });
    }
    const limit = Number(query.limit);
    return Number.isInteger(limit) && limit > 0 ? out.slice(0, limit) : out;
}

// DynamoDB: read by key, by index, or scan -------------------------------------------------------------------------------

export type DynamoItem = Record<string, string>;
let dynamoAll: DynamoItem[] | null = null;

/** The items of one user, from data.ts; past the 240 profiles, the user of the same rank in fighters(). */
export function dynamoUserItems(userIndex: number): DynamoItem[] {
    const id = fighters()[userIndex]?.id;
    return dynamoItems(userIndex).map((item) => ({ ...(item as DynamoItem), user_id: id ?? String(item.user_id) }));
}

/** Every item of the table, 2,914 of them, in the order a scan returns them. */
export function dynamoScanAll(): DynamoItem[] {
    if (dynamoAll) return dynamoAll;
    const items: DynamoItem[] = [];
    for (let user = 0; items.length < dynamoTable.items && user < fighters().length; user++) items.push(...dynamoUserItems(user));
    dynamoAll = items.slice(0, dynamoTable.items);
    return dynamoAll;
}

export type SortOp = "any" | "=" | "begins_with" | "<" | ">";
export type DynamoRead = { index: "table" | "by-token"; key: string; sortOp: SortOp; sortValue: string };
export type DynamoResult = { items: DynamoItem[]; readUnits: number; scanned: number; ms: number; kind: "query" | "scan" };

const itemBytes = (item: DynamoItem) => Object.entries(item).reduce((sum, [key, value]) => sum + key.length + value.length, 0);

export function dynamoQuery(read: DynamoRead): DynamoResult {
    const key = read.key.trim();
    let items: DynamoItem[];
    if (read.index === "by-token") {
        // KEYS_ONLY: the index gives back its own key and the table's keys, nothing else.
        items = dynamoScanAll()
            .filter((item) => item.token === key)
            .map((item) => ({ token: item.token, user_id: item.user_id, device_id: item.device_id }));
    } else {
        const user = fighters().findIndex((person) => person.id === key);
        items = user >= 0 ? dynamoScanAll().filter((item) => item.user_id === key) : [];
        const value = read.sortValue.trim();
        if (value && read.sortOp !== "any")
            items = items.filter((item) => (read.sortOp === "=" ? item.device_id === value : read.sortOp === "begins_with" ? item.device_id.startsWith(value) : read.sortOp === "<" ? item.device_id < value : item.device_id > value));
    }
    const bytes = items.reduce((sum, item) => sum + itemBytes(item), 0);
    return { items, readUnits: Math.max(0.5, Math.ceil(bytes / 4096) * 0.5), scanned: items.length, ms: 9 + items.length * 2, kind: "query" };
}

export function dynamoScan(): DynamoResult {
    const items = dynamoScanAll();
    return { items, readUnits: dynamoTable.scanReadUnits, scanned: items.length, ms: 1_140, kind: "scan" };
}

/** A user with three devices, for the page to open on: a real query with a grouped answer. */
export function dynamoSampleUser(): string {
    for (let i = 0; i < 240; i++) if (dynamoUserItems(i).length === 3) return fighters()[i].id;
    return fighters()[0].id;
}

export const dynamoName = (userId: string) => fighters().find((person) => person.id === userId)?.displayName ?? null;
