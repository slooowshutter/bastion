// The S3 browser's own logic (12.5), with no React: the effective key list of a bucket after the owner's edits, one
// listing request over it, the headers a person reads, the versions of a key, and what an archived file needs.
// Everything derives from data.ts deterministically. Where data.ts gives a value that would not be believed on screen
// (a daily export "modified" eight months before its day), the value is derived here and named in the report.

import { NOW, buckets, connectionById, hash, objectVersions, objectsUnder, people, previewFiles, seeded, type Bucket, type Connection, type S3Object, type StorageClass } from "../../data";

export const DAY = 86_400_000;
/** One request lists at most 1,000 keys (12.5). */
export const PAGE = 1000;
/** "Load all" and a search inside names stop here (12.5). */
export const WALK_CAP = 100_000;
/** Above this, an upload goes in parts (12.5). Parts of 64 MiB. */
export const PART_BYTES = 64 * 1024 * 1024;

export type Place = { bucket: string; prefix: string };

export const bucketByName = new Map(buckets.map((bucket) => [bucket.name, bucket]));

export function bucketOf(name: string): Bucket {
    return bucketByName.get(name) ?? buckets[0];
}

export function connectionOf(bucket: Bucket): Connection {
    const connection = connectionById.get(bucket.connection);
    if (!connection) throw new Error(`No connection ${bucket.connection} for bucket ${bucket.name}`);
    return connection;
}

/** The buckets, under the connection each one came from: R2 (Remote) first, then AWS (Production). */
export const bucketGroups: { connection: Connection; buckets: Bucket[] }[] = [...new Set(buckets.map((bucket) => bucket.connection))].map((id) => {
    const list = buckets.filter((bucket) => bucket.connection === id);
    return { connection: connectionOf(list[0]), buckets: list };
});

// Names ---------------------------------------------------------------------------------------------------------

/** The last part of a key, with the slash of a folder kept: `avatars/` -> `avatars/`, `a/b.png` -> `b.png`. */
export function leaf(key: string): string {
    const trimmed = key.endsWith("/") ? key.slice(0, -1) : key;
    const at = trimmed.lastIndexOf("/");
    return trimmed.slice(at + 1) + (key.endsWith("/") ? "/" : "");
}

/** A folder's name without its slash, for titles. */
export function folderName(prefix: string): string {
    return leaf(prefix).replace(/\/$/, "");
}

export function parentOf(prefix: string): string {
    const trimmed = prefix.replace(/\/$/, "");
    const at = trimmed.lastIndexOf("/");
    return at < 0 ? "" : trimmed.slice(0, at + 1);
}

/** Every folder from the top to the prefix: `a/b/` -> ["", "a/", "a/b/"]. */
export function ancestors(prefix: string): string[] {
    const parts = prefix.split("/").filter(Boolean);
    return ["", ...parts.map((_, index) => `${parts.slice(0, index + 1).join("/")}/`)];
}

const uuidPattern = /([0-9a-f]{8})-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g;
/** The short form of a key, as the agent tags write it: `avatars/a3f9e1c2.png`. */
export function shortKey(key: string): string {
    return key.replace(uuidPattern, "$1");
}

// Types, kinds and storage ----------------------------------------------------------------------------------------

const typeByExtension: Record<string, string> = {
    png: "image/png",
    jpg: "image/jpeg",
    jpeg: "image/jpeg",
    webp: "image/webp",
    heic: "image/heic",
    gif: "image/gif",
    svg: "image/svg+xml",
    mp4: "video/mp4",
    mov: "video/quicktime",
    webm: "video/webm",
    pdf: "application/pdf",
    json: "application/json",
    csv: "text/csv",
    txt: "text/plain",
    md: "text/markdown",
    parquet: "application/vnd.apache.parquet",
    zip: "application/zip",
    ndjson: "application/x-ndjson",
};

export function extensionOf(key: string): string {
    const name = leaf(key);
    const dot = name.lastIndexOf(".");
    return dot > 0 ? name.slice(dot + 1).toLowerCase() : "";
}

/** The type an upload sets from the extension (12.5), or null when the extension says nothing. */
export function typeFromExtension(key: string): string | null {
    return typeByExtension[extensionOf(key)] ?? null;
}

export type FileKind = "image" | "video" | "pdf" | "table" | "json" | "text" | "archive" | "backup" | "other";

export function kindOf(key: string, type: string): FileKind {
    const ext = extensionOf(key);
    const expected = typeFromExtension(key) ?? type;
    if (expected.startsWith("image/")) return "image";
    if (expected.startsWith("video/")) return "video";
    if (ext === "pdf") return "pdf";
    if (ext === "csv" || ext === "parquet") return "table";
    if (ext === "json" || ext === "ndjson" || leaf(key) === "apple-app-site-association") return "json";
    if (ext === "txt" || ext === "md") return "text";
    if (ext === "zip") return "archive";
    if (ext === "dump") return "backup";
    return "other";
}

export const storageName: Record<StorageClass, string> = { STANDARD: "Standard", STANDARD_IA: "Infrequent access", GLACIER: "Glacier", DEEP_ARCHIVE: "Deep Archive" };

export function isArchived(storage: StorageClass): boolean {
    return storage === "GLACIER" || storage === "DEEP_ARCHIVE";
}

export type RestoreTier = { id: "Expedited" | "Standard" | "Bulk"; time: string; hours: number };
/** How long a restore takes, by class and tier, as AWS gives it. The copy stays readable 7 days. */
export const restoreTiers: Record<"GLACIER" | "DEEP_ARCHIVE", RestoreTier[]> = {
    GLACIER: [
        { id: "Expedited", time: "1 to 5 minutes", hours: 0.05 },
        { id: "Standard", time: "3 to 5 hours", hours: 4 },
        { id: "Bulk", time: "5 to 12 hours", hours: 9 },
    ],
    DEEP_ARCHIVE: [
        { id: "Standard", time: "within 12 hours", hours: 12 },
        { id: "Bulk", time: "within 48 hours", hours: 48 },
    ],
};

// Times ---------------------------------------------------------------------------------------------------------

/** A wall-clock time in Paris, as an ISO time in UTC. Paris is UTC+1 in winter and UTC+2 in summer. */
function paris(day: string, hours: number, minutes: number, seconds: number): number {
    const [y, m, d] = day.split("-").map(Number);
    for (const offset of [1, 2]) {
        const at = Date.UTC(y, m - 1, d, hours - offset, minutes, seconds);
        const shown = Number(new Date(at).toLocaleString("en-GB", { timeZone: "Europe/Paris", hour: "2-digit", hourCycle: "h23" }));
        if (shown === hours) return at;
    }
    return Date.UTC(y, m - 1, d, hours - 1, minutes, seconds);
}

/**
 * When a key was really written, from what its name says. The nightly export writes at 03:04 Paris time, the weekly
 * backup at 02:30, the monthly activities at 04:10 on the first. Keys that say nothing keep data.ts's time.
 */
function writtenAt(object: S3Object): number {
    const key = object.key;
    const salt = hash(key);
    let match = key.match(/daily-totals-(\d{4}-\d{2}-\d{2})\.(csv|parquet)$/);
    if (match) return paris(match[1], 3, match[2] === "csv" ? 4 : 5, 10 + (salt % 40));
    match = key.match(/standings-report-(\d{4})-(\d{2})\.(pdf|json)$/);
    if (match) return Date.parse("2026-11-01T03:12:44Z") + (match[3] === "json" ? 2_000 : 0);
    match = key.match(/activities-(\d{4})-(\d{2})\.parquet$/);
    if (match) {
        const month = Number(match[2]);
        const next = month === 12 ? `${Number(match[1]) + 1}-01-01` : `${match[1]}-${String(month + 1).padStart(2, "0")}-01`;
        return paris(next, 4, 10, salt % 50);
    }
    match = key.match(/fitfight-(\d{4}-\d{2}-\d{2})\.dump$/);
    if (match) return paris(match[1], 2, 30 + (salt % 9), salt % 60);
    match = key.match(/^incoming\/(\d{4}-\d{2}-\d{2})\//);
    if (match) {
        const minutes = 7 * 60 + (salt % (11 * 60));
        return Math.min(NOW - 600_000, paris(match[1], Math.floor(minutes / 60), minutes % 60, salt % 60));
    }
    if (key.startsWith("tmp/resize-cache/")) return NOW - (salt % (21 * DAY));
    return Date.parse(object.modified);
}

// Versions ----------------------------------------------------------------------------------------------------------

export type Version = { id: string; modified: string; size: number; latest: boolean; marker: boolean };

/**
 * The versions of a key in a bucket with versions on, newest first. The ids and the delete markers come from data.ts;
 * the times follow the key's own day (an export re-run the next night, a report fixed a few days later), and the sizes
 * stay near the file's own. Only the November daily exports carry a delete marker.
 */
export function versionsOf(object: S3Object): Version[] {
    const raw = objectVersions(object.key);
    const marker = raw[0].deleteMarker && object.key.includes("daily-totals-2026-11-0");
    const real = marker ? raw.slice(1) : raw.filter((version) => !version.deleteMarker);
    const base = writtenAt(object);
    const limit = marker ? Date.parse(raw[0].modified) : NOW - 20 * 60_000;
    const preferred = object.key.endsWith(".pdf") || object.key.endsWith(".json") ? 3 * DAY : DAY + 7 * 60_000;
    const gap = real.length > 1 ? Math.min(preferred, ((limit - base) * 0.8) / (real.length - 1)) : 0;
    const random = seeded(hash(`${object.key}#sizes`));
    const versions = real
        .map((version, index) => ({ id: version.versionId, modified: new Date(base + index * gap).toISOString(), size: Math.round(object.size * (0.93 + random() * 0.06)), latest: false, marker: false }))
        .reverse();
    if (versions.length) versions[0].size = object.size;
    if (marker) versions.unshift({ id: raw[0].versionId, modified: raw[0].modified, size: 0, latest: true, marker: true });
    else if (versions.length) versions[0].latest = true;
    return versions;
}

// The effective bucket: data.ts's keys, with the owner's edits on top ------------------------------------------------

/** What the owner changed in this session: new keys, deleted keys and folders, moves and deletes going on, new types. */
export type Changes = {
    added: S3Object[];
    removedKeys: Set<string>;
    removedPrefixes: string[];
    /** Moves and deletes of a folder, key by key in name order: `done` keys already went. */
    moves: { from: string; to: string; done: number }[];
    deletes: { prefix: string; done: number }[];
    types: Map<string, string>;
};

const baseCache = new Map<string, S3Object[]>();
/** The keys of a bucket as S3 keeps them: sorted by name, once each (data.ts lists one avatar twice). */
export function baseKeys(bucket: string): S3Object[] {
    const cached = baseCache.get(bucket);
    if (cached) return cached;
    const all = objectsUnder(bucket, "");
    const unique = all.filter((object, index) => index === 0 || object.key !== all[index - 1].key);
    baseCache.set(bucket, unique);
    return unique;
}

function underPrefix(all: S3Object[], prefix: string): S3Object[] {
    const start = lowerBound(all, prefix);
    let end = start;
    while (end < all.length && all[end].key.startsWith(prefix)) end++;
    return all.slice(start, end);
}

/** The keys of a bucket after the session's changes, sorted by name. */
export function effectiveKeys(bucket: string, changes: Changes | undefined): S3Object[] {
    const base = baseKeys(bucket);
    if (!changes) return base;
    const gone = new Set(changes.removedKeys);
    for (const move of changes.moves) for (const object of underPrefix(base, move.from).slice(0, move.done)) gone.add(object.key);
    for (const del of changes.deletes) for (const object of underPrefix(base, del.prefix).slice(0, del.done)) gone.add(object.key);
    const kept = base.filter((object) => !gone.has(object.key) && !changes.removedPrefixes.some((prefix) => object.key.startsWith(prefix)));
    const moved = changes.moves.flatMap((move) => underPrefix(base, move.from).slice(0, move.done).map((object) => ({ ...object, key: move.to + object.key.slice(move.from.length) })));
    const added = changes.added.filter((object) => !changes.removedKeys.has(object.key) && !changes.removedPrefixes.some((prefix) => object.key.startsWith(prefix)));
    const all = kept.concat(moved, added);
    if (moved.length || added.length) all.sort((a, b) => (a.key < b.key ? -1 : a.key > b.key ? 1 : 0));
    if (!changes.types.size) return all;
    return all.map((object) => {
        const type = changes.types.get(object.key);
        return type ? { ...object, type, wrongType: false } : object;
    });
}

function lowerBound(all: S3Object[], text: string): number {
    let low = 0;
    let high = all.length;
    while (low < high) {
        const mid = (low + high) >> 1;
        if (all[mid].key < text) low = mid + 1;
        else high = mid;
    }
    return low;
}

export type Listing = { folders: string[]; objects: S3Object[]; next: number | null };

/**
 * One listing request with the delimiter `/` (12.5): the files of one level under the prefix and the "folders" under
 * it, 1,000 at most together, and a token for the next page. An empty object whose key ends in `/` is a folder.
 */
export function listPage(all: S3Object[], prefix: string, token: number | null = null): Listing {
    const folders: string[] = [];
    const objects: S3Object[] = [];
    let index = token ?? lowerBound(all, prefix);
    while (index < all.length && folders.length + objects.length < PAGE && all[index].key.startsWith(prefix)) {
        const rest = all[index].key.slice(prefix.length);
        const slash = rest.indexOf("/");
        if (rest === "") index++;
        else if (slash >= 0) {
            const folder = prefix + rest.slice(0, slash + 1);
            folders.push(folder);
            index = lowerBound(all, `${folder}￿`);
        } else {
            objects.push(all[index]);
            index++;
        }
    }
    return { folders, objects, next: index < all.length && all[index].key.startsWith(prefix) ? index : null };
}

/** `pages` requests in a row, as Load more makes them. */
export function listPages(all: S3Object[], prefix: string, pages: number): Listing & { pages: number } {
    const folders: string[] = [];
    const objects: S3Object[] = [];
    let token: number | null = null;
    let made = 0;
    do {
        const page = listPage(all, prefix, token);
        folders.push(...page.folders);
        objects.push(...page.objects);
        token = page.next;
        made++;
    } while (token !== null && made < pages);
    return { folders, objects, next: token, pages: made };
}

/** Everything under a prefix, at every level: what "Get info" walks (12.5). */
export function keysUnder(all: S3Object[], prefix: string): S3Object[] {
    return prefix ? underPrefix(all, prefix) : all;
}

// What a file shows ----------------------------------------------------------------------------------------------------

export type FileInfo = {
    bucket: string;
    object: S3Object;
    name: string;
    modified: string;
    expectedType: string | null;
    /** The type does not match the extension: orange (12.5). */
    wrongType: boolean;
    archived: boolean;
    kind: FileKind;
    versions: Version[] | null;
    /** The newest version is a delete marker: the key is gone, its old versions stay. */
    deleted: boolean;
};

export function fileInfo(bucket: Bucket, object: S3Object): FileInfo {
    const versions = bucket.versions ? versionsOf(object) : null;
    const newestReal = versions?.find((version) => !version.marker);
    const expectedType = typeFromExtension(object.key);
    return {
        bucket: bucket.name,
        object,
        name: leaf(object.key),
        // A deleted key reads as of its delete marker; any other, as of its newest copy.
        modified: versions?.[0]?.marker ? versions[0].modified : newestReal?.modified ?? new Date(writtenAt(object)).toISOString(),
        expectedType,
        wrongType: Boolean(object.wrongType) || (expectedType !== null && expectedType !== object.type && !object.key.endsWith("/")),
        archived: isArchived(object.storageClass),
        kind: kindOf(object.key, object.type),
        versions,
        deleted: Boolean(versions?.[0]?.marker),
    };
}

/** The page of the file viewer (section 16) that shows a file of this kind: its own file when it has one. */
export function previewStateFor(info: FileInfo): string {
    const own = previewFiles.find((file) => file.path === info.object.key);
    if (own) return own.id;
    if (info.kind === "image") return "image";
    if (info.kind === "video") return "video";
    if (info.kind === "pdf") return "pdf";
    if (info.kind === "json") return info.object.size > 64 * 1024 * 1024 ? "big" : "json";
    if (info.kind === "table") return extensionOf(info.object.key) === "csv" ? "csv" : "parquet";
    if (info.kind === "text") return "text";
    return "big";
}

/** The owner's own avatar and the one with the wrong type: the keys the states of the page open on. */
export const wrongTypeKey = baseKeys("fitfight-media").find((object) => object.wrongType)?.key ?? "avatars/";
export const linkKey = people[4]?.avatarKey ?? baseKeys("fitfight-media").find((object) => object.key.startsWith("avatars/") && !object.wrongType)?.key ?? "avatars/";
