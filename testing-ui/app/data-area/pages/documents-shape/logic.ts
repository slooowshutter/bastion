// The Schema picture of strava_webhooks_raw (12.8.2), derived from data.ts: every field of the sample of 1,000
// documents with its types, how often it is there, and its values; and the filters a click on a part of a bar makes.
// `webhookShape()` gives the paths, the presence and the types. The value summaries are made here from the same
// sample, because a picture needs more than data.ts keeps: hours for a day of webhooks, months for two years of
// activities, places for coordinates, the rest of the values after the top five, and the distinct counts.

import { cities, connections, mongoCollections, webhookDocument, webhookShape, type AgentTag, type Connection } from "../../data";

type Doc = Record<string, unknown>;

export const collection = mongoCollections[0];
export const connection: Connection = connections.find((item) => item.id === "mongo") ?? connections[0];
export const sampleSize = 1000;

// The documents ---------------------------------------------------------------------------------------------------

let sampleDocs: Doc[] | null = null;
let allDocs: Doc[] | null = null;
/** The sample the picture is made of: the newest 1,000. */
export const sample = () => (sampleDocs ??= Array.from({ length: sampleSize }, (_, i) => webhookDocument(i)));
/** Every document of the collection, for the filters, which run on the whole collection as a query would. */
export const everyDocument = () => (allDocs ??= Array.from({ length: collection.documents }, (_, i) => webhookDocument(i)));

/** The value at a dotted path, or undefined when the document does not have it. */
export function valueAt(doc: Doc, path: string): unknown {
    let value: unknown = doc;
    for (const key of path.split(".")) {
        if (value === null || typeof value !== "object" || Array.isArray(value) || !(key in value)) return undefined;
        value = (value as Doc)[key];
    }
    return value;
}

// Types ----------------------------------------------------------------------------------------------------------

/** The BSON types, by the names `$type` takes, so a click writes the query the owner would write. */
export type BsonType = "objectId" | "string" | "int" | "double" | "bool" | "date" | "array" | "object" | "null";

export function bsonType(value: unknown): BsonType {
    if (value === null) return "null";
    if (Array.isArray(value)) return "array";
    if (typeof value === "object") return "$date" in value ? "date" : "$oid" in value ? "objectId" : "object";
    if (typeof value === "number") return Number.isInteger(value) ? "int" : "double";
    if (typeof value === "boolean") return "bool";
    return "string";
}

/** A number is a number, whole or not: int and double side by side is how JavaScript drivers write, not a drift. */
const family = (type: BsonType) => (type === "int" || type === "double" ? "number" : type);

/** Each type keeps one color everywhere. Orange is not among them: it only means a field that changes type. */
export const typeColor: Record<BsonType, string> = {
    int: "#8FB8E8",
    double: "#5B7FA8",
    string: "#8CC7A1",
    date: "#C9A6E8",
    objectId: "#B8B4AA",
    array: "#72C4C0",
    bool: "#D9C88C",
    object: "#7D7C77",
    null: "#4B4A47",
};
export const driftColor = "#F2A65A";
export const missingTone = "rgba(255,255,255,0.06)";
const typePlural: Record<BsonType, string> = { int: "ints", double: "doubles", string: "strings", date: "dates", objectId: "ObjectIds", array: "arrays", bool: "booleans", object: "objects", null: "nulls" };

// Formats ---------------------------------------------------------------------------------------------------------

/** A share as whole percents that never lie at the edges: "under 1", "over 99". */
export function pct(share: number): string {
    const value = share * 100;
    if (value > 0 && value < 1) return "under 1";
    if (value < 100 && value >= 99.5) return "over 99";
    return String(Math.round(value));
}
export const percent = (share: number) => `${pct(share)} percent`;
const int = (n: number) => Math.round(n).toLocaleString("en-US");
export const docs = (n: number) => `${int(n)} ${n === 1 ? "document" : "documents"}`;

const parisHour = new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/Paris", hour: "2-digit", minute: "2-digit" });
const monthShort = new Intl.DateTimeFormat("en-GB", { timeZone: "UTC", month: "short", year: "numeric" });
const monthLong = new Intl.DateTimeFormat("en-GB", { timeZone: "UTC", month: "long", year: "numeric" });
export const hourOf = (ms: number) => parisHour.format(ms);

/** A value as it reads in a query or a document: strings quoted, dates and ids as Mongo shows them. */
export function literal(value: unknown): string {
    if (value === undefined) return "";
    if (typeof value === "string") return JSON.stringify(value);
    if (value !== null && typeof value === "object" && "$oid" in value) return `ObjectId("${String((value as { $oid: string }).$oid)}")`;
    if (value !== null && typeof value === "object" && "$date" in value) return `ISODate("${String((value as { $date: string }).$date)}")`;
    return JSON.stringify(value);
}

// The fields --------------------------------------------------------------------------------------------------------

export type Part = { id: string; kind: "type" | "missing"; type: BsonType | null; label: string; count: number; share: number; color: string; drift: boolean };
export type Bin = { from: number; to: number; count: number; label: string; readout: string };
export type Place = { name: string; lat: number; lon: number; count: number };
export type Values =
    | { kind: "numbers"; scale: "unix" | "ms" | "plain" | "each"; bins: Bin[]; axis: [string, string]; min: number; max: number; count: number; distinct: number; range: string }
    | { kind: "dates"; unit: "hour" | "month"; bins: Bin[]; axis: [string, string]; count: number; range: string }
    | { kind: "top"; values: { value: string; raw: string | number; count: number }[]; others: number; otherCount: number; distinct: number; count: number }
    | { kind: "unique"; count: number; examples: string[] }
    | { kind: "single"; value: string; raw: string | number; count: number }
    | { kind: "places"; places: Place[]; elsewhere: Place[]; count: number }
    | { kind: "object"; children: string[] };

export type Drift = { main: BsonType; odd: BsonType; mainCount: number; oddCount: number; examples: string[] };
export type Field = {
    path: string;
    name: string;
    parent: string | null;
    depth: number;
    present: number;
    /** Of the 1,000 documents of the sample: every percent of the page is of the sample. */
    presence: number;
    /** Present in every document that has its parent object; false gives the `?` of an optional key. */
    always: boolean;
    types: { type: BsonType; count: number; share: number }[];
    /** The types, then the documents without the field, as the parts of one bar that sums to the sample. */
    parts: Part[];
    drift: Drift | null;
    values: Values;
    children: string[];
    distinct: number;
};

function niceStep(raw: number): number {
    const power = 10 ** Math.floor(Math.log10(raw));
    const m = raw / power;
    return (m <= 1 ? 1 : m <= 2 ? 2 : m <= 2.5 ? 2.5 : m <= 5 ? 5 : 10) * power;
}

function numberValues(path: string, numbers: number[]): Values {
    const min = Math.min(...numbers);
    const max = Math.max(...numbers);
    const distinct = new Set(numbers).size;
    const unix = numbers.every((n) => Number.isInteger(n) && n > 1e9 && n < 2.2e9);
    const ms = path.endsWith("_ms");
    const unit = (n: number) => (ms ? `${int(n)} ms` : int(n));
    let bins: Bin[];
    let scale: "unix" | "ms" | "plain" | "each";
    if (unix) {
        // Unix seconds, read as times of the day in Paris: an hour a bar.
        scale = "unix";
        const start = Math.floor(min / 3600) * 3600;
        const count = Math.floor((max - start) / 3600) + 1;
        bins = Array.from({ length: count }, (_, i) => {
            const from = start + i * 3600;
            return { from, to: from + 3600, count: 0, label: hourOf(from * 1000), readout: `${hourOf(from * 1000)} to ${hourOf((from + 3600) * 1000)}` };
        });
    } else if (numbers.every(Number.isInteger) && max - min <= 12) {
        scale = "each";
        bins = Array.from({ length: max - min + 1 }, (_, i) => ({ from: min + i, to: min + i + 1, count: 0, label: String(min + i), readout: `${min + i}` }));
    } else {
        scale = ms ? "ms" : "plain";
        const step = niceStep((max - min) / 12);
        const start = Math.floor(min / step) * step;
        const count = Math.floor((max - start) / step) + 1;
        bins = Array.from({ length: count }, (_, i) => {
            const from = start + i * step;
            return { from, to: from + step, count: 0, label: unit(from), readout: `${int(from)} to ${unit(from + step)}` };
        });
    }
    for (const n of numbers) bins[Math.min(bins.length - 1, Math.floor((n - bins[0].from) / (bins[0].to - bins[0].from)))].count++;
    const range = unix ? `From ${hourOf(min * 1000)} to ${hourOf(max * 1000)}, Paris time` : `From ${unit(min)} to ${unit(max)}`;
    // The axis reads at the outer edges of the columns: the start of the first, the end of the last.
    const end = bins[bins.length - 1].to;
    const axis: [string, string] = scale === "unix" ? [bins[0].label, hourOf(end * 1000)] : scale === "each" ? [bins[0].label, bins[bins.length - 1].label] : [bins[0].label, unit(end)];
    return { kind: "numbers", scale, bins, axis, min, max, count: numbers.length, distinct, range };
}

function dateValues(times: number[]): Values {
    const min = Math.min(...times);
    const max = Math.max(...times);
    if (max - min <= 3 * 86_400_000) {
        const start = Math.floor(min / 3_600_000) * 3_600_000;
        const count = Math.floor((max - start) / 3_600_000) + 1;
        const bins = Array.from({ length: count }, (_, i) => {
            const from = start + i * 3_600_000;
            return { from, to: from + 3_600_000, count: 0, label: hourOf(from), readout: `${hourOf(from)} to ${hourOf(from + 3_600_000)}` };
        });
        for (const t of times) bins[Math.floor((t - start) / 3_600_000)].count++;
        return { kind: "dates", unit: "hour", bins, axis: [bins[0].label, hourOf(bins[bins.length - 1].to)], count: times.length, range: `From ${hourOf(min)} to ${hourOf(max)} today, Paris time` };
    }
    const first = new Date(min);
    const months = (new Date(max).getUTCFullYear() - first.getUTCFullYear()) * 12 + new Date(max).getUTCMonth() - first.getUTCMonth() + 1;
    const bins = Array.from({ length: months }, (_, i) => {
        const from = Date.UTC(first.getUTCFullYear(), first.getUTCMonth() + i, 1);
        const to = Date.UTC(first.getUTCFullYear(), first.getUTCMonth() + i + 1, 1);
        return { from, to, count: 0, label: monthShort.format(from), readout: monthLong.format(from) };
    });
    for (const t of times) {
        const d = new Date(t);
        bins[(d.getUTCFullYear() - first.getUTCFullYear()) * 12 + d.getUTCMonth() - first.getUTCMonth()].count++;
    }
    return { kind: "dates", unit: "month", bins, axis: [bins[0].label, bins[bins.length - 1].label], count: times.length, range: `From ${monthLong.format(min)} to ${monthLong.format(max)}` };
}

function placeValues(points: [number, number][]): Values {
    const counts = new Map<string, Place>();
    for (const [lat, lon] of points) {
        let best = cities[0];
        let bestDistance = Infinity;
        for (const city of cities) {
            const distance = (city.lat - lat) ** 2 + (city.lon - lon) ** 2;
            if (distance < bestDistance) {
                bestDistance = distance;
                best = city;
            }
        }
        const place = counts.get(best.name) ?? { name: best.name, lat: best.lat, lon: best.lon, count: 0 };
        place.count++;
        counts.set(best.name, place);
    }
    const all = [...counts.values()].sort((a, b) => b.count - a.count);
    const inEurope = (place: Place) => place.lon > -12 && place.lon < 20 && place.lat > 35 && place.lat < 60;
    return { kind: "places", places: all.filter(inEurope), elsewhere: all.filter((place) => !inEurope(place)), count: points.length };
}

function textValues(path: string, values: (string | number)[]): Values {
    const counts = new Map<string, { raw: string | number; count: number }>();
    for (const value of values) {
        const key = typeof value === "string" ? JSON.stringify(value) : String(value);
        const entry = counts.get(key) ?? { raw: value, count: 0 };
        entry.count++;
        counts.set(key, entry);
    }
    const sorted = [...counts.entries()].sort((a, b) => b[1].count - a[1].count);
    if (sorted.length === 1) return { kind: "single", value: sorted[0][0], raw: sorted[0][1].raw, count: values.length };
    if (sorted.length === values.length) return { kind: "unique", count: values.length, examples: sorted.slice(0, 2).map(([key]) => key) };
    const top = sorted.slice(0, 5);
    const rest = sorted.slice(5);
    return {
        kind: "top",
        values: top.map(([value, entry]) => ({ value, raw: entry.raw, count: entry.count })),
        others: rest.length,
        otherCount: rest.reduce((sum, [, entry]) => sum + entry.count, 0),
        distinct: sorted.length,
        count: values.length,
    };
}

let fieldsCache: Field[] | null = null;

/** Every field of the sample, nested ones after their parent, in the order the documents have them. */
export function shapeFields(): Field[] {
    if (fieldsCache) return fieldsCache;
    const shape = webhookShape();
    const docsOfSample = sample();
    const byPath = new Map(shape.map((field) => [field.path, field]));
    const parentOf = (path: string) => (path.includes(".") ? path.slice(0, path.lastIndexOf(".")) : null);
    const ordered: string[] = [];
    const visit = (parent: string | null) => {
        for (const field of shape) if (parentOf(field.path) === parent) {
            ordered.push(field.path);
            visit(field.path);
        }
    };
    visit(null);
    fieldsCache = ordered.map((path) => {
        const source = byPath.get(path);
        const values = docsOfSample.map((doc) => valueAt(doc, path)).filter((value) => value !== undefined);
        const present = values.length;
        const parent = parentOf(path);
        const parentPresent = parent ? docsOfSample.filter((doc) => valueAt(doc, parent) !== undefined).length : sampleSize;
        const typeCounts = new Map<BsonType, number>();
        for (const value of values) typeCounts.set(bsonType(value), (typeCounts.get(bsonType(value)) ?? 0) + 1);
        const types = [...typeCounts.entries()].map(([type, count]) => ({ type, count, share: count / present })).sort((a, b) => b.count - a.count);
        const families = new Set(types.filter((item) => item.type !== "null").map((item) => family(item.type)));
        let drift: Drift | null = null;
        if (families.size > 1) {
            const main = types[0];
            const odd = types.find((item) => item.type !== "null" && family(item.type) !== family(main.type)) ?? types[1];
            const examples = [...new Set(values.filter((value) => bsonType(value) === odd.type).map(literal))].slice(0, 3);
            drift = { main: main.type, odd: odd.type, mainCount: main.count, oddCount: odd.count, examples };
        }
        const parts: Part[] = types.map((item) => {
            const odd = drift !== null && family(item.type) !== family(drift.main) && item.type !== "null";
            return { id: `${path}:${item.type}`, kind: "type", type: item.type, label: item.type, count: item.count, share: item.count / sampleSize, color: odd ? driftColor : typeColor[item.type], drift: odd };
        });
        if (present < sampleSize) parts.push({ id: `${path}:missing`, kind: "missing", type: null, label: "missing", count: sampleSize - present, share: (sampleSize - present) / sampleSize, color: missingTone, drift: false });
        const main = types[0].type;
        const children = shape.filter((field) => parentOf(field.path) === path).map((field) => field.path);
        let summary: Values;
        if (main === "object") summary = { kind: "object", children };
        else if (main === "objectId") summary = { kind: "unique", count: present, examples: values.slice(0, 2).map(literal) };
        else if (main === "date") summary = dateValues(values.map((value) => Date.parse((value as { $date: string }).$date)));
        else if (main === "array") summary = placeValues(values.filter(Array.isArray) as [number, number][]);
        else if ((main === "int" || main === "double") && !path.endsWith("_id")) summary = numberValues(path, values.filter((value): value is number => typeof value === "number"));
        else summary = textValues(path, values.filter((value): value is string | number => typeof value === "string" || typeof value === "number"));
        return {
            path,
            name: path.slice(path.lastIndexOf(".") + 1),
            parent,
            depth: path.split(".").length - 1,
            present,
            presence: source?.presence ?? present / sampleSize,
            always: present === parentPresent,
            types,
            parts,
            drift,
            values: summary,
            children,
            distinct: new Set(values.map(literal)).size,
        };
    });
    return fieldsCache;
}

export const fieldByPath = (path: string) => shapeFields().find((field) => field.path === path);
export const driftField = () => shapeFields().find((field) => field.drift !== null) ?? shapeFields()[0];

/** The types of a field in words: "int 97 percent, string 3 percent". */
export const typesInWords = (field: Field) => field.parts.filter((part) => part.kind === "type").map((part) => `${part.label} ${percent(part.share)}`).join(", ");
export const presenceInWords = (field: Field) => (field.present === sampleSize ? "In every document" : `Missing in ${percent(1 - field.presence)}`);
/** The type a key reads as in the skeleton: `int | string`, `double | int | null`. */
export const unionOf = (field: Field) => field.types.map((item) => item.type).join(" | ");

// Filters: a click on a part of a bar, a value, a bar of a chart ---------------------------------------------------

export type DocFilter = {
    key: string;
    path: string;
    /** The filter as the query bar writes it. */
    query: string;
    /** What it keeps, in a sentence: "event_time is a string". */
    title: string;
    /** The words of the agent tag: "3% strings". */
    tagWords: string;
    drift: boolean;
    /** The part of the bar it came from, to light it. */
    partId: string | null;
    binFrom: number | null;
    value: string | null;
    test: (doc: Doc) => boolean;
};

const q = (path: string, body: string) => `{ "${path}": ${body} }`;

export function partFilter(field: Field, part: Part): DocFilter {
    if (part.kind === "missing")
        return { key: part.id, path: field.path, query: q(field.path, '{ "$exists": false }'), title: `${field.path} is missing`, tagWords: `${pct(part.share)}% missing`, drift: false, partId: part.id, binFrom: null, value: null, test: (doc) => valueAt(doc, field.path) === undefined };
    const type = part.type ?? "null";
    const article = type === "int" || type === "array" || type === "object" || type === "objectId" ? "an" : "a";
    return {
        key: part.id,
        path: field.path,
        query: q(field.path, `{ "$type": "${type}" }`),
        title: type === "null" ? `${field.path} is null` : `${field.path} is ${article} ${type}`,
        tagWords: `${pct(part.share)}% ${typePlural[type]}`,
        drift: part.drift,
        partId: part.id,
        binFrom: null,
        value: null,
        test: (doc) => {
            const value = valueAt(doc, field.path);
            return value !== undefined && bsonType(value) === type;
        },
    };
}

export function valueFilter(field: Field, value: string, raw: string | number, count: number): DocFilter {
    return {
        key: `${field.path}=${value}`,
        path: field.path,
        query: q(field.path, value),
        title: `${field.path} is ${value}`,
        tagWords: `${value}, ${pct(count / sampleSize)}%`,
        drift: false,
        partId: null,
        binFrom: null,
        value,
        test: (doc) => valueAt(doc, field.path) === raw,
    };
}

export function binFilter(field: Field, bin: Bin): DocFilter {
    const dates = field.values.kind === "dates";
    const bound = (n: number) => (dates ? `ISODate("${new Date(n).toISOString().replace(".000Z", "Z")}")` : String(n));
    const words = field.values.kind === "dates" && field.values.unit === "month" ? `in ${bin.readout}` : `from ${bin.readout}`;
    return {
        key: `${field.path}@${bin.from}`,
        path: field.path,
        query: q(field.path, `{ "$gte": ${bound(bin.from)}, "$lt": ${bound(bin.to)} }`),
        title: `${field.path} ${words}`,
        tagWords: `${words}, ${pct(bin.count / sampleSize)}%`,
        drift: false,
        partId: null,
        binFrom: bin.from,
        value: null,
        test: (doc) => {
            const value = valueAt(doc, field.path);
            const n = typeof value === "number" ? value : value !== null && typeof value === "object" && "$date" in value ? Date.parse(String((value as { $date: string }).$date)) : NaN;
            return n >= bin.from && n < bin.to;
        },
    };
}

/** The orange part of the field that changes type: the filter the whole page is about. */
export function driftFilter(): DocFilter {
    const field = driftField();
    const part = field.parts.find((item) => item.drift) ?? field.parts[0];
    return partFilter(field, part);
}

export type Matches = { docs: Doc[]; total: number; inSample: number };
const matchCache = new Map<string, Matches>();
/** The documents a filter keeps, from the whole collection, as the query would return them. */
export function matching(filter: DocFilter): Matches {
    const cached = matchCache.get(filter.key);
    if (cached) return cached;
    const all = everyDocument().filter(filter.test);
    const result = { docs: all, total: all.length, inSample: sample().filter(filter.test).length };
    matchCache.set(filter.key, result);
    return result;
}

/** The tag "Send to agent" puts in the composer (12.4): the shape, with the documents of the filter when there is one. */
export function shapeTag(filter: DocFilter | null): AgentTag {
    if (!filter) return { kind: "shape", label: `${collection.name}: shape`, detail: `${shapeFields().length} fields from a sample of ${int(sampleSize)} documents, with their types and values` };
    const { total } = matching(filter);
    const sent = Math.min(total, 200);
    return { kind: "shape", label: `${collection.name}: ${filter.path}, ${filter.tagWords}`, detail: `The shape of ${filter.path} and ${sent === total ? `the ${docs(total)}` : `the first ${sent} of ${docs(total)}`} where ${filter.title}` };
}

/** What the sample says at a glance, for the variant that leads with it. */
export function findings() {
    const fields = shapeFields();
    const scalar = (field: Field) => field.values.kind !== "object";
    const listedMissing: string[] = [];
    const missing = fields.filter((field) => {
        if (field.presence > 0.9 || listedMissing.some((path) => field.path.startsWith(`${path}.`))) return false;
        listedMissing.push(field.path);
        return true;
    });
    return {
        drift: fields.filter((field) => field.drift !== null),
        missing,
        nulls: fields.filter((field) => (field.types.find((item) => item.type === "null")?.count ?? 0) / sampleSize >= 0.1),
        same: fields.filter((field) => scalar(field) && field.values.kind === "single"),
        unique: fields.filter((field) => field.values.kind === "unique"),
    };
}

/** The bins of a field's chart, whatever its kind, or null. */
export const binsOf = (field: Field) => (field.values.kind === "numbers" || field.values.kind === "dates" ? field.values.bins : null);

/** The page's states, for screenshots: the drift's documents, after "Send to agent", the map, the timeline. */
export const pageStates = ["filtered", "sent", "map", "dates"] as const;
export const focusOfState = (state: string | null) => (state === "map" ? "activity.start_latlng" : state === "dates" ? "activity.start_date" : null);
