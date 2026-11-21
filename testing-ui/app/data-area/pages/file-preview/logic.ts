// The files of the viewer (section 16) and everything the five variants read about them: where each one came from,
// its headers, how it is read (whole, or the first 4 MB), its lines, its rows, its folds and what a search finds.
// All of it comes from data.ts. What data.ts does not hold yet is derived here, from fixed seeds:
// the headers of the objects the bucket list does not have, and the first 4 MB of the big NDJSON file.

import { buckets, connectionById, eventsPreview, hash, NOW, objectsUnder, objectVersions, parquetRows, parquetSchema, pgRows, pgTables, previewFiles, seeded, signedLink, type AgentTag, type Bucket, type Connection, type PreviewFile, type Row, type S3Object, type Tag } from "../../data";
import { fmt } from "../../kit";

// Where a file came from ------------------------------------------------------------------------------------------

export type Origin =
    | { kind: "bucket"; connection: Connection; bucket: Bucket }
    | { kind: "cell"; connection: Connection; table: string; column: string; columnType: string; rowKey: string; rowLabel: string };

export type FileEntry = PreviewFile & {
    origin: Origin;
    tag: Tag;
    /** The extension, without the dot: "pdf". The cell has none. */
    ext: string;
    /** The object's headers, as a HEAD request gives them. Null for a database cell. */
    headers: S3Object | null;
    /** Older copies kept by a bucket with versions on, the current one included. */
    versions: number;
};

const DAY = 86_400_000;
const hex = (random: () => number, length: number) => Array.from({ length }, () => Math.floor(random() * 16).toString(16)).join("");

/** The night the export job wrote a file, from the date in its name: 03:00 Paris, a few minutes after. */
function exportTime(path: string, random: () => number): number {
    const day = path.match(/(\d{4}-\d{2}-\d{2})/)?.[1];
    const month = path.match(/(\d{4})-(\d{2})\./);
    // The night after the day (or the month) it covers, at 02:00 UTC, then the minutes the job took.
    const night = day ? Date.parse(`${day}T02:00:00Z`) + DAY : month ? Date.UTC(Number(month[1]), Number(month[2]), 1, 2) : NOW - 40 * DAY;
    return Math.min(NOW - 3_600_000, night + 10 * 60_000 + Math.floor(random() * 6 * 60_000));
}

/** The headers of an object: the bucket list's own when it has the key, else made from the key with a fixed seed. */
function headersOf(file: PreviewFile, bucket: Bucket): S3Object {
    const listed = objectsUnder(bucket.name, file.path).find((object) => object.key === file.path);
    if (listed) return { ...listed, size: file.size, type: file.type };
    const random = seeded(hash(bucket.name + file.path));
    const media = bucket.name === "fitfight-media";
    return {
        key: file.path,
        size: file.size,
        modified: new Date(media ? NOW - (3 + Math.floor(random() * 90)) * DAY - Math.floor(random() * DAY) : exportTime(file.path, random)).toISOString(),
        etag: hex(random, 32),
        type: file.type,
        storageClass: "STANDARD",
        cacheControl: media ? "public, max-age=31536000, immutable" : undefined,
        meta: media ? { "uploaded-by": "app" } : { "made-by": "nightly-export" },
    };
}

/** The row of `group_images` whose `thumbnail` holds the base64 image (16.4). */
const thumbnailRow = pgRows("group_images", 0, 1).rows[0] as Row;
const thumbnailColumn = pgTables.find((table) => table.name === "group_images")?.columns.find((column) => column.name === "thumbnail");

function originOf(file: PreviewFile): Origin {
    const bucket = buckets.find((item) => item.name === file.from);
    if (bucket) {
        const connection = connectionById.get(bucket.connection);
        if (connection) return { kind: "bucket", connection, bucket };
    }
    const local = connectionById.get("pg-local");
    if (!local) throw new Error("data.ts has no pg-local connection");
    return { kind: "cell", connection: local, table: "group_images", column: "thumbnail", columnType: thumbnailColumn?.type ?? "text", rowKey: String(thumbnailRow.group_id), rowLabel: "row 1" };
}

/** The files the viewer moves between, in the order of the task: an image, a video, a PDF, JSON, a CSV, Parquet, text, a cell, a big file. */
export const files: FileEntry[] = previewFiles.map((file) => {
    const origin = originOf(file);
    const headers = origin.kind === "bucket" ? headersOf(file, origin.bucket) : null;
    return {
        ...file,
        origin,
        tag: origin.connection.tag,
        ext: file.kind === "base64-image" ? "" : (file.name.split(".").pop() ?? ""),
        headers,
        versions: origin.kind === "bucket" && origin.bucket.versions ? objectVersions(file.path).filter((version) => !version.deleteMarker).length : 1,
    };
});
export const fileById = new Map(files.map((file) => [file.id, file]));

/** The files by where they came from, Production first: for the variants with a list. */
export function filesByOrigin(): { key: string; label: string; detail: string; tag: Tag; files: FileEntry[] }[] {
    const groups = new Map<string, { key: string; label: string; detail: string; tag: Tag; files: FileEntry[] }>();
    for (const file of files) {
        const key = file.origin.kind === "bucket" ? file.origin.bucket.name : `${file.origin.connection.id}:${file.origin.table}`;
        const label = file.origin.kind === "bucket" ? file.origin.bucket.name : `${file.origin.table}.${file.origin.column}`;
        const detail = file.origin.kind === "bucket" ? file.origin.connection.product : `${file.origin.connection.product}, ${file.origin.connection.name}`;
        const group = groups.get(key) ?? { key, label, detail, tag: file.tag, files: [] };
        group.files.push(file);
        groups.set(key, group);
    }
    const rank: Record<Tag, number> = { production: 0, remote: 1, local: 2 };
    return [...groups.values()].sort((a, b) => rank[a.tag] - rank[b.tag]);
}

/** The order of the list variants: the groups above, flattened. */
export const groupedOrder = filesByOrigin().flatMap((group) => group.files);

// Words for a file ------------------------------------------------------------------------------------------------

export const kindName: Record<PreviewFile["kind"], string> = {
    image: "PNG image",
    video: "MP4 video",
    pdf: "PDF document",
    json: "JSON",
    csv: "CSV",
    parquet: "Parquet",
    text: "Plain text",
    "base64-image": "PNG in a text cell",
    big: "NDJSON",
};

/** The one fact that says the most about a file, for lists and strips: "640 × 640", "3 pages", "120 rows". */
export function headline(file: FileEntry): string {
    switch (file.kind) {
        case "image":
        case "base64-image":
            return `${file.width} × ${file.height}`;
        case "video":
            return `${file.width} × ${file.height}, ${file.seconds} s`;
        case "pdf":
            return `${file.pages} pages`;
        case "csv":
            return `${fmt.int(csvTable().rows.length)} rows`;
        case "parquet":
            return `${fmt.int(parquetRows.length)} rows`;
        case "json":
        case "text":
            return `${fmt.int((file.text ?? "").split("\n").length)} lines`;
        case "big":
            return `first ${fmt.bytes(RANGE_BYTES)} of ${fmt.bytes(file.size)}`;
    }
}

/** A long name cut in its middle, so the end that tells files apart stays: `standings-rep…2026-10.json`. */
export function middle(name: string, max: number): string {
    if (name.length <= max) return name;
    const tail = Math.ceil((max - 1) * 0.55);
    return `${name.slice(0, max - 1 - tail)}…${name.slice(-tail)}`;
}

/** The short key of an object, as a tag in the chat: `avatars/a3f9e1c2.png`. */
export function shortKey(file: FileEntry): string {
    if (file.origin.kind === "cell") return `${file.origin.table}.${file.origin.column}`;
    const dir = file.path.slice(0, file.path.lastIndexOf("/") + 1);
    return `${dir}${file.name}`;
}

/** "Send to agent" (12.4): an object goes as its key, type, size and a signed link; a cell as its kind and size (16.4). */
export function agentTagOf(file: FileEntry): AgentTag {
    if (file.origin.kind === "cell") return { kind: "object", label: `${shortKey(file)}: PNG ${file.width}×${file.height}`, detail: `From ${file.origin.connection.name} on Local, ${fmt.bytes(file.size)}, as an image` };
    return { kind: "object", label: shortKey(file), detail: `${file.type}, ${fmt.bytes(file.size)}, a link signed for 1 hour` };
}

export const linkOf = (file: FileEntry) => (file.origin.kind === "bucket" ? signedLink(file.origin.bucket.name, file.path, 3600) : "");
export const publicLinkOf = (file: FileEntry) => (file.origin.kind === "bucket" && file.origin.bucket.publicUrl ? `${file.origin.bucket.publicUrl}/${file.path}` : null);

/** What the path label shows: the key of an object, or table, column and row of a cell. */
export function pathParts(file: FileEntry): string[] {
    if (file.origin.kind === "cell") return [file.origin.connection.name, file.origin.table, file.origin.column, file.origin.rowLabel];
    return [file.origin.bucket.name, ...file.path.split("/")];
}

// The range read (12.5): a big file is read 4 MB at a time ------------------------------------------------------------

/** The size of one range read of a big file. The task's own number: "showing the first 4 MB". */
export const RANGE_BYTES = 4 * 1024 * 1024;
const encoder = new TextEncoder();

const big = { lines: [] as string[], ends: [] as number[], at: Date.parse("2026-10-01T00:00:00Z") };
const october = Date.parse("2026-10-01T00:00:00Z");
/**
 * The complete lines in the first `reads` x 4 MB of `backup-events-2026-10.ndjson`: the events of 1 October 2026 from
 * midnight, one JSON object a line, made from the warehouse preview's events with a fixed seed. A line cut by the end
 * of a read waits for the next read, as a real range read would.
 */
export function bigLines(reads: number): { lines: string[]; bytes: number } {
    const limit = reads * RANGE_BYTES;
    while ((big.ends[big.ends.length - 1] ?? 0) <= limit) {
        const i = big.lines.length;
        const random = seeded(i * 7 + 11);
        const template = eventsPreview[Math.floor(random() * eventsPreview.length)];
        big.at += 120 + Math.floor(random() * 520);
        const line = JSON.stringify({ ...template, event_timestamp: new Date(big.at).toISOString(), user_pseudo_id: hex(random, 20), session_id: String(1_759_276_800 + Math.floor((big.at - october) / 1_800_000) * 7 + Math.floor(random() * 7)) });
        big.lines.push(line);
        big.ends.push((big.ends[i - 1] ?? 0) + encoder.encode(line).length + 1);
    }
    let count = big.ends.length;
    while (count > 0 && big.ends[count - 1] > limit) count--;
    return { lines: big.lines.slice(0, count), bytes: big.ends[count - 1] ?? 0 };
}

// Rows: the CSV and the Parquet export ---------------------------------------------------------------------------------

export type TableData = { columns: { name: string; type: string }[]; rows: Record<string, string | number | null>[] };

/** Splits one CSV line, with quotes. */
export function splitCsv(line: string): string[] {
    const cells: string[] = [];
    let cell = "";
    let quoted = false;
    for (let i = 0; i < line.length; i++) {
        const char = line[i];
        if (quoted) {
            if (char === '"' && line[i + 1] === '"') {
                cell += '"';
                i++;
            } else if (char === '"') quoted = false;
            else cell += char;
        } else if (char === '"') quoted = true;
        else if (char === ",") {
            cells.push(cell);
            cell = "";
        } else cell += char;
    }
    cells.push(cell);
    return cells;
}

/** What a CSV column holds, guessed from its values, as the grid shows under the name. */
function guessType(values: string[]): string {
    if (values.every((value) => /^-?\d+$/.test(value))) return "integer";
    if (values.every((value) => /^-?\d+(\.\d+)?$/.test(value))) return "decimal";
    if (values.every((value) => /^\d{4}-\d{2}-\d{2}$/.test(value))) return "date";
    if (values.every((value) => /^\d{4}-\d{2}-\d{2}T/.test(value))) return "timestamp";
    if (values.every((value) => /^[0-9a-f-]{36}$/.test(value))) return "uuid";
    return "text";
}

let csvCache: TableData | null = null;
export function csvTable(): TableData {
    if (csvCache) return csvCache;
    const file = fileById.get("csv");
    const [head, ...body] = (file?.text ?? "").split("\n").filter(Boolean);
    const names = splitCsv(head ?? "");
    const cells = body.map(splitCsv);
    const types = names.map((_, index) => guessType(cells.map((row) => row[index] ?? "")));
    const rows = cells.map((row) => Object.fromEntries(names.map((name, index) => [name, types[index] === "integer" || types[index] === "decimal" ? Number(row[index]) : (row[index] ?? null)])));
    csvCache = { columns: names.map((name, index) => ({ name, type: types[index] })), rows };
    return csvCache;
}

export function parquetTable(): TableData {
    return { columns: parquetSchema.map((column) => ({ name: column.name, type: column.type })), rows: parquetRows.map((row) => Object.fromEntries(parquetSchema.map((column) => [column.name, row[column.name] as string | number | null]))) };
}

/** The footer of a Parquet file: what a reader learns before it reads a row. */
export function parquetFooter(): { label: string; value: string }[] {
    const file = fileById.get("parquet");
    return [
        { label: "Rows", value: fmt.int(parquetRows.length) },
        { label: "Row groups", value: "1" },
        { label: "Columns", value: String(parquetSchema.length) },
        { label: "Compression", value: "Snappy" },
        { label: "Written by", value: "nightly-export" },
        { label: "Size", value: file ? fmt.bytes(file.size) : "" },
    ];
}

/** Per column of the Parquet file: its types and what its values span, read from the rows (the statistics of the footer). */
export function parquetStats(): { name: string; physical: string; logical: string; nulls: number; min: string; max: string; distinct: number }[] {
    return parquetSchema.map((column) => {
        const values = parquetRows.map((row) => row[column.name]);
        const present = values.filter((value) => value !== null && value !== undefined);
        const numbers = present.every((value) => typeof value === "number");
        const sorted = [...present].sort((a, b) => (numbers ? Number(a) - Number(b) : String(a) < String(b) ? -1 : 1));
        const [physical, logical] = column.type.includes("(") ? [column.type.slice(0, column.type.indexOf(" (")), column.type.slice(column.type.indexOf("(") + 1, -1)] : [column.type, ""];
        const show = (value: unknown) => (value === undefined ? "" : typeof value === "number" ? value.toLocaleString("en-US") : String(value));
        return { name: column.name, physical, logical, nulls: values.length - present.length, min: show(sorted[0]), max: show(sorted[sorted.length - 1]), distinct: new Set(present.map(String)).size };
    });
}

// The filter bar of the grid (12.2) ----------------------------------------------------------------------------------------

export const operators = ["=", "≠", "<", ">", "contains", "starts with", "is null", "is not null"] as const;
export type Operator = (typeof operators)[number];
export type Filter = { column: string; op: Operator; value: string };

export function passes(row: Record<string, string | number | null>, filter: Filter | null): boolean {
    if (!filter) return true;
    const cell = row[filter.column];
    if (filter.op === "is null") return cell === null || cell === "";
    if (filter.op === "is not null") return cell !== null && cell !== "";
    if (filter.value === "") return true;
    const text = String(cell ?? "");
    const number = Number(filter.value);
    const numeric = typeof cell === "number" && !Number.isNaN(number);
    switch (filter.op) {
        case "=":
            return numeric ? cell === number : text === filter.value;
        case "≠":
            return numeric ? cell !== number : text !== filter.value;
        case "<":
            return numeric ? (cell as number) < number : text < filter.value;
        case ">":
            return numeric ? (cell as number) > number : text > filter.value;
        case "contains":
            return text.toLowerCase().includes(filter.value.toLowerCase());
        case "starts with":
            return text.toLowerCase().startsWith(filter.value.toLowerCase());
    }
}

/** The `WHERE` the filter bar stands for, as the SQL switch shows it. */
export function whereOf(filter: Filter): string {
    const quote = (value: string) => (/^-?\d+(\.\d+)?$/.test(value) ? value : `'${value.replace(/'/g, "''")}'`);
    switch (filter.op) {
        case "is null":
            return `WHERE ${filter.column} IS NULL`;
        case "is not null":
            return `WHERE ${filter.column} IS NOT NULL`;
        case "contains":
            return `WHERE ${filter.column} ILIKE '%${filter.value}%'`;
        case "starts with":
            return `WHERE ${filter.column} ILIKE '${filter.value}%'`;
        case "≠":
            return `WHERE ${filter.column} <> ${quote(filter.value)}`;
        default:
            return `WHERE ${filter.column} ${filter.op} ${quote(filter.value)}`;
    }
}

// Folding JSON (16.5: "the code view folds it") -----------------------------------------------------------------------

/** For each line that opens an object or a list, the line that closes it. */
export function foldRanges(lines: string[]): Map<number, number> {
    const ranges = new Map<number, number>();
    const open: number[] = [];
    lines.forEach((line, index) => {
        const trimmed = line.trim();
        if (/^[}\]]/.test(trimmed)) {
            const start = open.pop();
            if (start !== undefined && index - start > 1) ranges.set(start, index);
        }
        if (/[{[]$/.test(trimmed)) open.push(index);
    });
    return ranges;
}

/** The lines to draw once some are folded: each entry is the index of a source line. */
export function visibleLines(count: number, folded: Set<number>, ranges: Map<number, number>): number[] {
    const out: number[] = [];
    for (let index = 0; index < count; index++) {
        out.push(index);
        if (folded.has(index)) {
            const end = ranges.get(index);
            if (end !== undefined) index = end - 1;
        }
    }
    return out;
}

// Find (cmd-F finds in every kind, 16.2) ---------------------------------------------------------------------------------

export type Hit = { line: number; from: number; to: number };

/** Every place `query` is found in the lines, case aside. Stops at 10,000, and says so. */
export function findAll(lines: string[], query: string): Hit[] {
    const hits: Hit[] = [];
    if (!query) return hits;
    const needle = query.toLowerCase();
    for (let line = 0; line < lines.length && hits.length < 10_000; line++) {
        const hay = lines[line].toLowerCase();
        let at = hay.indexOf(needle);
        while (at >= 0 && hits.length < 10_000) {
            hits.push({ line, from: at, to: at + needle.length });
            at = hay.indexOf(needle, at + needle.length);
        }
    }
    return hits;
}

// The states a screenshot can ask for ----------------------------------------------------------------------------------------

export type Sub = "actual" | "find" | "source" | "filter" | "schema" | "end" | "menu" | "info" | "list" | null;
export const states = ["image", "image-actual", "video", "pdf", "pdf-find", "json", "csv", "csv-source", "csv-filter", "parquet", "parquet-schema", "text", "text-find", "base64", "base64-source", "big", "big-end", "menu", "info", "list"];

/**
 * `?state=csv-filter` -> the CSV, with its filter bar open. `menu` and `info` open the `⋯` menu and the facts of the PDF;
 * `list` shows the list with nothing open (Quick Look). Without a state: the PDF report, the page's most telling file.
 */
export function readState(state: string | null): { file: string; sub: Sub } {
    if (!state) return { file: "pdf", sub: null };
    if (state === "menu" || state === "info" || state === "list") return { file: "pdf", sub: state };
    const [name, sub] = state.split("-") as [string, string | undefined];
    const file = name === "base64" ? "base64" : name;
    return { file: fileById.has(file) ? file : "pdf", sub: (sub as Sub) ?? null };
}
