// The warehouse page's engine, faked from data.ts: BigQuery's free dry run (what a query reads, what it costs, which
// days it keeps), the rewrite of the WHERE when days are picked on the strip, and the result of a run.
// Everything is computed from the text of the query, so typing really moves the cost line and the strip.

import { NOW, activeFightersPerDay, costCapBytes, eventPartitions, eventsPreview, fights, fightsBySport, hash, people, pricePerTiB, seeded, warehouseTables, webhookDocument, type Row, type WarehouseField, type WarehouseTable } from "../../data";

export const projectId = "fitfight-analytics";
export const capBytes = costCapBytes;
export const GiB = 1024 ** 3;
const MiB = 1024 ** 2;
const TiB = 1024 ** 4;
/** BigQuery bills at least 10 MB for each table a query reads. */
const minimumBilled = 10 * MiB;
const DAY = 86_400_000;
export const today = new Date(NOW).toISOString().slice(0, 10);

// Tables -------------------------------------------------------------------------------------------------------------

export const keyOf = (table: WarehouseTable) => `${table.dataset}.${table.name}`;
export const tableByKey = new Map(warehouseTables.map((table) => [keyOf(table), table]));
export const datasets = [...new Set(warehouseTables.map((table) => table.dataset))].map((name) => ({ name, tables: warehouseTables.filter((table) => table.dataset === name) }));
export const eventsKey = "product.events";
export const viewKey = "product.daily_active_fighters";
export const eventsTable = tableByKey.get(eventsKey) as WarehouseTable;

export type Partition = { day: string; bytes: number; rows: number; note?: string };

const partitionCache = new Map<string, Partition[]>();
/**
 * The days of a partitioned table. `events` has its own in data.ts; `sessions` and `webhooks` follow the same days,
 * scaled to their size (derived here, deterministically).
 */
export function partitionsOf(table: WarehouseTable): Partition[] | null {
    if (!table.partitionedBy) return null;
    if (table.name === "events") return eventPartitions;
    const cached = partitionCache.get(table.name);
    if (cached) return cached;
    const total = eventPartitions.reduce((sum, partition) => sum + partition.bytes, 0);
    const made = eventPartitions.map((partition, index) => {
        const wobble = 0.94 + seeded(hash(table.name) + index)() * 0.12;
        const bytes = Math.round((partition.bytes / total) * table.bytes * wobble);
        return { day: partition.day, bytes, rows: Math.round((bytes / table.bytes) * table.rows) };
    });
    partitionCache.set(table.name, made);
    return made;
}

/** `DATE(event_timestamp)` gives `event_timestamp`. */
export const partitionColumn = (table: WarehouseTable) => table.partitionedBy?.match(/\((\w+)\)/)?.[1] ?? null;

/**
 * How a table's bytes split between its fields, leaf by leaf. A query pays for the columns it names, so these decide the
 * cost line. The repeated `params` holds most of `events`, as in any analytics export.
 */
const leafShares: Record<string, Record<string, number>> = {
    events: {
        event_timestamp: 1.9,
        event_name: 3.3,
        user_pseudo_id: 5.0,
        user_id: 6.7,
        fight_id: 2.4,
        session_id: 2.2,
        "device.os": 1.4,
        "device.os_version": 1.6,
        "device.model": 4.6,
        "device.app_version": 2.4,
        "device.locale": 3.6,
        "params.key": 9.8,
        "params.value.string_value": 21.0,
        "params.value.int_value": 18.4,
        "params.value.double_value": 8.2,
        "geo.country": 2.7,
        "geo.city": 4.8,
    },
    sessions: { session_id: 18, user_id: 30, started_at: 7, seconds: 7, screens: 38 },
    fights: { id: 28, name: 30, status: 10, sport: 8, starts_at: 12, members: 12 },
    webhooks: { received_at: 2, payload: 98 },
};

/** The share of a table's bytes under a path: `device` is the sum of its five fields. */
export function shareOf(table: WarehouseTable, path: string): number {
    const shares = leafShares[table.name];
    if (!shares) return 0;
    let sum = 0;
    for (const [leaf, share] of Object.entries(shares)) if (leaf === path || leaf.startsWith(`${path}.`)) sum += share;
    return sum / 100;
}

/** Every path of a schema, records first then their fields: `device`, `device.os`, ... */
export function allPaths(fields: WarehouseField[], prefix = ""): string[] {
    return fields.flatMap((field) => {
        const path = prefix ? `${prefix}.${field.name}` : field.name;
        return [path, ...(field.fields ? allPaths(field.fields, path) : [])];
    });
}

/** The type as standard SQL writes it: `STRUCT`, `ARRAY<STRUCT>`, `INT64`. */
export function typeWord(field: WarehouseField): string {
    const base = field.type === "RECORD" ? "STRUCT" : field.type === "INTEGER" ? "INT64" : field.type === "FLOAT" ? "FLOAT64" : field.type === "BOOLEAN" ? "BOOL" : field.type;
    return field.mode === "REPEATED" ? `ARRAY<${base}>` : base;
}

// Money ----------------------------------------------------------------------------------------------------------------

export const dollarsOf = (bytes: number) => (bytes / TiB) * pricePerTiB;

/** "about 3 cents", "about 1 cent", "less than a cent", "$2.38". */
export function costWords(dollars: number): string {
    if (dollars <= 0) return "free";
    if (dollars < 0.005) return "less than a cent";
    const cents = Math.round(dollars * 100);
    if (dollars < 1) return cents === 1 ? "about 1 cent" : `about ${cents} cents`;
    return `about $${dollars.toFixed(2)}`;
}

/** A cap raised for one run: the bytes rounded up to a whole gigabyte. */
export const raisedCap = (bytes: number) => Math.ceil(bytes / GiB) * GiB;

// Tokens: for the dry run and for the colors of the editor --------------------------------------------------------------

export type TokenKind = "keyword" | "function" | "word" | "quoted" | "string" | "number" | "op" | "comment" | "space";
export type Token = { kind: TokenKind; text: string; start: number; end: number; open?: boolean };

const keywordList =
    "SELECT FROM WHERE AND OR NOT IN IS NULL AS ON JOIN LEFT RIGHT INNER OUTER FULL CROSS GROUP BY ORDER ASC DESC LIMIT OFFSET HAVING QUALIFY WITH DISTINCT UNION ALL EXCEPT REPLACE INTERSECT CASE WHEN THEN ELSE END BETWEEN LIKE INTERVAL DAY WEEK MONTH QUARTER YEAR HOUR MINUTE SECOND MILLISECOND MICROSECOND ISOWEEK DAYOFWEEK DAYOFYEAR DATE TIMESTAMP DATETIME TIME TRUE FALSE UNNEST STRUCT ARRAY OVER PARTITION ROWS RANGE PRECEDING FOLLOWING CURRENT ROW UNBOUNDED WINDOW USING INSERT INTO VALUES UPDATE SET DELETE MERGE CREATE TABLE VIEW DROP ALTER TRUNCATE TEMP TEMPORARY IF EXISTS DECLARE NULLS FIRST LAST RESPECT IGNORE AT ZONE STRING INT64 FLOAT64 NUMERIC BIGNUMERIC BOOL BYTES JSON GEOGRAPHY TABLESAMPLE SYSTEM PERCENT _PARTITIONDATE _PARTITIONTIME OF ANY SOME";
export const keywords = new Set(keywordList.split(" "));
const writes = ["INSERT", "UPDATE", "DELETE", "MERGE", "CREATE", "DROP", "ALTER", "TRUNCATE"];

export function tokenize(sql: string): Token[] {
    const tokens: Token[] = [];
    let at = 0;
    while (at < sql.length) {
        const rest = sql.slice(at);
        const char = sql[at];
        let match: RegExpMatchArray | null;
        if ((match = rest.match(/^\s+/))) tokens.push({ kind: "space", text: match[0], start: at, end: at + match[0].length });
        else if ((match = rest.match(/^(--|#)[^\n]*/)) || (match = rest.match(/^\/\*[\s\S]*?(\*\/|$)/))) tokens.push({ kind: "comment", text: match[0], start: at, end: at + match[0].length });
        else if (char === "'" || char === '"') {
            let end = at + 1;
            while (end < sql.length && sql[end] !== char && sql[end] !== "\n") end += sql[end] === "\\" ? 2 : 1;
            const closed = sql[end] === char;
            const stop = closed ? end + 1 : end;
            tokens.push({ kind: "string", text: sql.slice(at, stop), start: at, end: stop, open: !closed });
        } else if (char === "`") {
            const end = sql.indexOf("`", at + 1);
            const stop = end < 0 ? sql.length : end + 1;
            tokens.push({ kind: "quoted", text: sql.slice(at, stop), start: at, end: stop, open: end < 0 });
        } else if ((match = rest.match(/^[A-Za-z_][A-Za-z0-9_]*(?:\.(?:[A-Za-z_][A-Za-z0-9_]*|\*))*/))) {
            const text = match[0];
            const after = sql.slice(at + text.length).match(/^\s*\(/);
            const upper = text.toUpperCase();
            const kind: TokenKind = after && !["IN", "AS", "AND", "OR", "NOT", "FROM", "JOIN", "OVER", "USING", "VALUES", "EXISTS", "ON", "WITH", "EXCEPT", "REPLACE", "SELECT", "WHERE", "BY"].includes(upper) ? "function" : keywords.has(upper) ? "keyword" : "word";
            tokens.push({ kind, text, start: at, end: at + text.length });
        } else if ((match = rest.match(/^\d+(\.\d+)?/))) tokens.push({ kind: "number", text: match[0], start: at, end: at + match[0].length });
        else if ((match = rest.match(/^(>=|<=|<>|!=|\|\|)/))) tokens.push({ kind: "op", text: match[0], start: at, end: at + 2 });
        else tokens.push({ kind: "op", text: char, start: at, end: at + 1 });
        at = tokens[tokens.length - 1].end;
    }
    return tokens;
}

/** Line and column of an offset, 1-based, as BigQuery writes them: `[3:8]`. */
export function lineCol(sql: string, offset: number): { line: number; col: number } {
    const before = sql.slice(0, offset).split("\n");
    return { line: before.length, col: before[before.length - 1].length + 1 };
}

function distance(a: string, b: string): number {
    const row = Array.from({ length: b.length + 1 }, (_, i) => i);
    for (let i = 1; i <= a.length; i++) {
        let previous = row[0];
        row[0] = i;
        for (let j = 1; j <= b.length; j++) {
            const kept = row[j];
            row[j] = Math.min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] === b[j - 1] ? 0 : 1));
            previous = kept;
        }
    }
    return row[b.length];
}

// The partition filter: which days the WHERE keeps ----------------------------------------------------------------------

const dateExpr = String.raw`(?:(?:DATE|TIMESTAMP|DATETIME)\s*\(\s*(?:'[^'\n]*'|"[^"\n]*")\s*\)|(?:(?:DATE|TIMESTAMP|DATETIME)\s+)?(?:'[^'\n]*'|"[^"\n]*")|CURRENT_(?:DATE|TIMESTAMP)\s*\(\s*\)|(?:DATE|TIMESTAMP)_(?:SUB|ADD)\s*\(\s*CURRENT_(?:DATE|TIMESTAMP)\s*\(\s*\)\s*,\s*INTERVAL\s+\d+\s+DAY\s*\))`;
const subjectOf = (column: string) => String.raw`(DATE\s*\(\s*${column}\s*\)|TIMESTAMP_TRUNC\s*\(\s*${column}\s*,\s*DAY\s*\)|_PARTITIONDATE|_PARTITIONTIME|\b${column}\b)`;
const predicateOf = (column: string) => new RegExp(String.raw`${subjectOf(column)}\s*(?:BETWEEN\s+(${dateExpr})\s+AND\s+(${dateExpr})|(>=|<=|=|>|<)\s*(${dateExpr})|IN\s*\(([^)]*)\))`, "gi");

const shiftDay = (day: string, days: number) => new Date(Date.parse(`${day}T00:00:00Z`) + days * DAY).toISOString().slice(0, 10);

/** The day a date expression names, or an error for a date that does not exist. */
function dayOf(expr: string): { day: string } | { bad: string } {
    const relative = expr.match(/CURRENT_(?:DATE|TIMESTAMP)\s*\(\s*\)(?:\s*,\s*INTERVAL\s+(\d+)\s+DAY)?/i);
    if (relative) {
        const shift = Number(relative[1] ?? 0) * (/_ADD/i.test(expr) ? 1 : -1);
        return { day: shiftDay(today, shift) };
    }
    const literal = expr.match(/['"]([^'"]*)['"]/)?.[1] ?? "";
    const day = literal.slice(0, 10);
    const valid = /^\d{4}-\d{2}-\d{2}$/.test(day) && new Date(`${day}T00:00:00Z`).toISOString().slice(0, 10) === day;
    return valid ? { day } : { bad: literal };
}

type DayFilter = { from: string | null; to: string | null; only: Set<string> | null; found: boolean; bad?: { literal: string; offset: number } };

/** Reads every condition on the partition column in the query, and keeps their intersection. */
function dayFilter(sql: string, column: string): DayFilter {
    const filter: DayFilter = { from: null, to: null, only: null, found: false };
    const narrow = (from: string | null, to: string | null) => {
        if (from && (!filter.from || from > filter.from)) filter.from = from;
        if (to && (!filter.to || to < filter.to)) filter.to = to;
    };
    for (const match of sql.matchAll(predicateOf(column))) {
        filter.found = true;
        const subject = match[1].toUpperCase();
        const dateLike = subject.startsWith("DATE") || subject === "_PARTITIONDATE";
        const read = (expr: string) => {
            const value = dayOf(expr);
            if ("bad" in value) {
                filter.bad ??= { literal: value.bad, offset: (match.index ?? 0) + match[0].indexOf(expr) };
                return null;
            }
            return value.day;
        };
        if (match[2] && match[3]) narrow(read(match[2]), read(match[3]));
        else if (match[4] && match[5]) {
            const day = read(match[5]);
            if (!day) continue;
            const op = match[4];
            if (op === "=") narrow(day, day);
            else if (op === ">=") narrow(day, null);
            else if (op === ">") narrow(dateLike ? shiftDay(day, 1) : day, null);
            else if (op === "<=") narrow(null, day);
            else if (op === "<") narrow(null, shiftDay(day, -1));
        } else if (match[6] !== undefined) {
            const days = [...match[6].matchAll(new RegExp(dateExpr, "gi"))].map((item) => read(item[0])).filter((day): day is string => day !== null);
            filter.only = new Set(filter.only ? days.filter((day) => filter.only?.has(day)) : days);
        }
    }
    return filter;
}

// The dry run ----------------------------------------------------------------------------------------------------------

export type TableRead = {
    table: WarehouseTable;
    /** The view the query named, when it read `table` through one. */
    via: WarehouseTable | null;
    columns: string[];
    kept: boolean[] | null;
    filtered: boolean;
    bytes: number;
};

export type DryRun =
    | { kind: "empty" }
    | { kind: "error"; message: string; offset: number; length: number; fix?: { from: string; to: string } }
    | { kind: "write"; statement: string }
    | {
          kind: "read";
          reads: TableRead[];
          /** The table the strip shows: the first partitioned one the query reads. */
          main: TableRead | null;
          bytes: number;
          billed: number;
          dollars: number;
          overCap: boolean;
          star: boolean;
          limit: number | null;
          /** The WHERE filters on a clustered column: the bill can be lower than the estimate. */
          clusterFilter: string | null;
          /** An OR in the WHERE: the days cannot be skipped for sure. */
          orBlocks: boolean;
      };
export type ReadRun = Extract<DryRun, { kind: "read" }>;

const viewColumns = ["event_timestamp", "event_name", "user_id"];

function resolveTable(ref: string, ctes: Set<string>): WarehouseTable | "cte" | null {
    const clean = ref.replace(/`/g, "");
    const parts = clean.split(".");
    if (parts.length === 1 && ctes.has(parts[0].toLowerCase())) return "cte";
    const name = parts[parts.length - 1];
    const dataset = parts.length >= 2 ? parts[parts.length - 2] : null;
    if (parts.length === 3 && parts[0] !== projectId) return null;
    return warehouseTables.find((table) => table.name === name && (!dataset || table.dataset === dataset)) ?? null;
}

/** BigQuery's free dry run, faked: the kind of statement, the tables and columns it reads, the days it keeps, the bytes. */
export function dryRun(sql: string): DryRun {
    const tokens = tokenize(sql);
    const code = tokens.filter((token) => token.kind !== "space" && token.kind !== "comment");
    if (!code.length) return { kind: "empty" };
    const open = code.find((token) => token.open);
    if (open) return { kind: "error", message: open.kind === "string" ? `Unclosed string literal at [${fmtAt(sql, open.start)}]` : `Unclosed identifier literal at [${fmtAt(sql, open.start)}]`, offset: open.start, length: open.end - open.start };
    const first = code[0].text.toUpperCase();
    if (writes.includes(first)) return { kind: "write", statement: first };
    if (first !== "SELECT" && first !== "WITH") return { kind: "error", message: `Syntax error: Unexpected identifier "${code[0].text}" at [${fmtAt(sql, code[0].start)}]`, offset: code[0].start, length: code[0].text.length };

    // Names the query defines itself: CTEs, aliases of tables and of columns, UNNEST aliases.
    const ctes = new Set<string>();
    const aliases = new Set<string>();
    const tableAliases = new Map<string, WarehouseTable>();
    const unnestAliases = new Set<string>();
    const refs: { token: Token; table: WarehouseTable | null }[] = [];
    const upper = (index: number) => code[index]?.text.toUpperCase() ?? "";
    for (let i = 0; i < code.length; i++) {
        const token = code[i];
        if (upper(i) === "WITH" || (upper(i - 1) === ")" && token.text === ",")) {
            const name = code[i + 1];
            if (name?.kind === "word" && upper(i + 2) === "AS") ctes.add(name.text.toLowerCase());
        }
        if (upper(i) === "AS" && code[i + 1] && (code[i + 1].kind === "word" || code[i + 1].kind === "keyword")) aliases.add(code[i + 1].text.toLowerCase());
        if ((upper(i) === "FROM" || upper(i) === "JOIN") && code[i + 1] && (code[i + 1].kind === "quoted" || code[i + 1].kind === "word")) {
            const refToken = code[i + 1];
            const resolved = resolveTable(refToken.text, ctes);
            if (resolved === null) {
                const clean = refToken.text.replace(/`/g, "");
                const parts = clean.split(".");
                const name = parts[parts.length - 1];
                const close = warehouseTables.find((table) => distance(table.name, name) <= 2);
                return {
                    kind: "error",
                    message: `Not found: Table ${projectId}:${parts.length >= 2 ? parts[parts.length - 2] : "product"}.${name} was not found in location EU`,
                    offset: refToken.start,
                    length: refToken.text.length,
                    fix: close ? { from: refToken.text, to: `\`${projectId}.${close.dataset}.${close.name}\`` } : undefined,
                };
            }
            if (resolved !== "cte") {
                refs.push({ token: refToken, table: resolved });
                let aliasAt = i + 2;
                if (upper(aliasAt) === "AS") aliasAt++;
                const alias = code[aliasAt];
                if (alias?.kind === "word") tableAliases.set(alias.text.toLowerCase(), resolved);
            }
        }
        if (token.kind === "function" && token.text.toUpperCase() === "UNNEST") {
            const close = code.findIndex((item, at) => at > i && item.text === ")");
            if (close > 0 && upper(close + 1) === "AS" && code[close + 2]) unnestAliases.add(code[close + 2].text.toLowerCase());
        }
    }
    const tables = [...new Set(refs.map((ref) => ref.table).filter((table): table is WarehouseTable => table !== null))];

    // Columns: every name that is not a keyword, a function, an alias or a table.
    const used = new Map<WarehouseTable, Set<string>>(tables.map((table) => [table, new Set<string>()]));
    const known = (table: WarehouseTable) => new Set(table.kind === "view" ? table.schema.map((field) => field.name) : allPaths(table.schema));
    const refTokens = new Set(refs.map((ref) => ref.token));
    let star = false;
    let except: string[] = [];
    for (let i = 0; i < code.length; i++) {
        const token = code[i];
        if (token.kind === "op" && token.text === "*" && ["SELECT", "DISTINCT", ","].includes(upper(i - 1))) {
            star = true;
            if (upper(i + 1) === "EXCEPT" && code[i + 2]?.text === "(") {
                const close = code.findIndex((item, at) => at > i + 2 && item.text === ")");
                except = code.slice(i + 3, close).filter((item) => item.kind === "word").map((item) => item.text);
            }
            continue;
        }
        if (token.kind !== "word" || refTokens.has(token)) continue;
        if (upper(i - 1) === "AS") continue;
        if (code[i - 1] && refTokens.has(code[i - 1])) continue;
        if (upper(i - 1) === "AS" || (upper(i - 2) === "AS" && code[i - 1]?.text === ")")) continue;
        let parts = token.text.split(".");
        const head = parts[0].toLowerCase();
        if (parts[parts.length - 1] === "*") {
            star = true;
            continue;
        }
        if (tableAliases.has(head) || tables.some((table) => table.name === head)) parts = parts.slice(1);
        if (!parts.length) continue;
        const name = parts[0].toLowerCase();
        if (unnestAliases.has(name) || ctes.has(name)) continue;
        const owner = tables.find((table) => known(table).has(parts[0]));
        if (owner) {
            const paths = known(owner);
            let path = parts[0];
            for (const part of parts.slice(1)) {
                if (!paths.has(`${path}.${part}`)) break;
                path = `${path}.${part}`;
            }
            used.get(owner)?.add(path);
            continue;
        }
        if (aliases.has(name)) continue;
        const candidates = [...tables.flatMap((table) => [...known(table)].filter((path) => !path.includes("."))), ...aliases];
        const close = candidates.map((candidate) => ({ candidate, d: distance(candidate.toLowerCase(), name) })).sort((a, b) => a.d - b.d)[0];
        const suggest = close && close.d <= 2 && name.length >= 3 ? close.candidate : null;
        return {
            kind: "error",
            message: `Unrecognized name: ${parts[0]}${suggest ? `; Did you mean ${suggest}?` : ""} at [${fmtAt(sql, token.start)}]`,
            offset: token.start,
            length: parts[0].length + (token.text.length - parts.join(".").length),
            fix: suggest ? { from: token.text, to: token.text.replace(parts[0], suggest) } : undefined,
        };
    }

    // The bytes: the columns read, in the days kept.
    const orBlocks = /\bOR\b/i.test(sql);
    let bad: { literal: string; offset: number } | undefined;
    const reads: TableRead[] = tables.map((table) => {
        if (table.kind === "view") {
            // The view groups by the day in Paris time: a filter on `day` cannot skip any day of events.
            const base = eventsTable;
            const parts = partitionsOf(base) ?? [];
            return { table: base, via: table, columns: viewColumns, kept: parts.map(() => true), filtered: false, bytes: parts.reduce((sum, partition) => sum + partition.bytes, 0) * viewColumns.reduce((sum, column) => sum + shareOf(base, column), 0) };
        }
        const topLevel = table.schema.map((field) => field.name);
        const columns = star ? topLevel.filter((name) => !except.includes(name)) : [...(used.get(table) ?? [])].filter((path, _, all) => !all.some((other) => other !== path && path.startsWith(`${other}.`)));
        const share = columns.reduce((sum, path) => sum + shareOf(table, path), 0);
        const parts = partitionsOf(table);
        const column = partitionColumn(table);
        if (!parts || !column) return { table, via: null, columns, kept: null, filtered: false, bytes: table.bytes * share };
        const filter = dayFilter(sql, column);
        bad ??= filter.bad;
        const prune = filter.found && !orBlocks;
        const kept = parts.map((partition) => !prune || ((!filter.from || partition.day >= filter.from) && (!filter.to || partition.day <= filter.to) && (!filter.only || filter.only.has(partition.day))));
        const bytes = parts.reduce((sum, partition, index) => sum + (kept[index] ? partition.bytes : 0), 0) * share;
        return { table, via: null, columns, kept, filtered: prune, bytes };
    });
    if (bad) return { kind: "error", message: `Could not cast literal "${bad.literal}" to type DATE at [${fmtAt(sql, bad.offset)}]`, offset: bad.offset, length: bad.literal.length + 2 };

    const bytes = reads.reduce((sum, read) => sum + read.bytes, 0);
    const billed = reads.reduce((sum, read) => sum + (read.bytes > 0 ? Math.max(read.bytes, minimumBilled) : 0), 0);
    const limit = Number(sql.match(/\bLIMIT\s+(\d+)/i)?.[1] ?? NaN);
    const clustered = reads.flatMap((read) => read.table.clusteredBy ?? []).find((column) => new RegExp(String.raw`\b${column}\b\s*(=|IN\b)`, "i").test(sql.slice(sql.search(/\bWHERE\b/i))) && /\bWHERE\b/i.test(sql));
    return {
        kind: "read",
        reads,
        main: reads.find((read) => read.kept !== null) ?? reads[0] ?? null,
        bytes,
        billed,
        dollars: dollarsOf(billed),
        overCap: billed > capBytes,
        star,
        limit: Number.isFinite(limit) ? limit : null,
        clusterFilter: clustered ?? null,
        orBlocks: orBlocks && reads.some((read) => read.kept !== null),
    };
}

function fmtAt(sql: string, offset: number) {
    const { line, col } = lineCol(sql, offset);
    return `${line}:${col}`;
}

/** The offsets of the dates of the partition filter, so the editor can draw them in the strip's color. */
export function partitionDateRanges(sql: string): [number, number][] {
    const ranges: [number, number][] = [];
    const columns = [...new Set(warehouseTables.map(partitionColumn).filter((column): column is string => column !== null))];
    for (const column of columns)
        for (const match of sql.matchAll(predicateOf(column))) {
            const start = match.index ?? 0;
            for (const item of match[0].matchAll(/'[^'\n]*'|"[^"\n]*"|CURRENT_DATE\s*\(\s*\)/gi)) ranges.push([start + (item.index ?? 0), start + (item.index ?? 0) + item[0].length]);
        }
    return ranges;
}

// Picking days on the strip writes the WHERE ---------------------------------------------------------------------------

/**
 * Puts `DATE(<column>) BETWEEN 'from' AND 'to'` (or `= 'day'`) in the query, in place of every condition it had on the
 * partition column, or as the first condition of the WHERE when it had none.
 */
export function withDays(sql: string, table: WarehouseTable, from: string, to: string): string {
    const column = partitionColumn(table);
    if (!column) return sql;
    const condition = from === to ? `DATE(${column}) = '${from}'` : `DATE(${column}) BETWEEN '${from}' AND '${to}'`;
    const pattern = predicateOf(column);
    const found = [...sql.matchAll(pattern)];
    if (found.length) {
        let done = false;
        let next = sql.replace(pattern, () => {
            if (done) return "\u0000";
            done = true;
            return condition;
        });
        // The other conditions on the column go, with the AND that joined them.
        next = next.replace(/\s*\bAND\s+\u0000/gi, "").replace(/\u0000\s*\bAND\s+/gi, "").replace(/\u0000/g, "TRUE");
        return next;
    }
    const where = sql.match(/\bWHERE\b\s*/i);
    if (where && where.index !== undefined) {
        const at = where.index + where[0].length;
        return `${sql.slice(0, at)}${condition}\n  AND ${sql.slice(at)}`;
    }
    const tail = sql.search(/\b(GROUP\s+BY|ORDER\s+BY|LIMIT|QUALIFY|HAVING|WINDOW)\b|;\s*$/i);
    if (tail >= 0) return `${sql.slice(0, tail).replace(/\s*$/, "")}\nWHERE ${condition}\n${sql.slice(tail)}`;
    return `${sql.replace(/\s*$/, "")}\nWHERE ${condition}`;
}

/** The longest run of recent days a query can read under the cap, for "Read the last 2 days instead". */
export function daysUnderCap(dry: ReadRun): number {
    const main = dry.main;
    if (!main?.kept || main.via) return 0;
    const parts = partitionsOf(main.table) ?? [];
    const share = main.bytes / Math.max(1, parts.reduce((sum, partition, index) => sum + (main.kept?.[index] ? partition.bytes : 0), 0));
    const other = dry.billed - Math.max(main.bytes, minimumBilled);
    let total = other;
    let days = 0;
    for (let index = parts.length - 1; index >= 0; index--) {
        total += parts[index].bytes * share;
        if (total > capBytes) break;
        days++;
    }
    return days;
}

// Statement starters ---------------------------------------------------------------------------------------------------

const ref = (table: WarehouseTable) => `\`${projectId}.${table.dataset}.${table.name}\``;

/** The query the editor holds for a table until the owner changes it. */
export function starterQuery(table: WarehouseTable): string {
    switch (table.name) {
        case "events":
            return `SELECT DATE(event_timestamp, 'Europe/Paris') AS day,\n       COUNT(DISTINCT user_id) AS active_fighters\nFROM ${ref(table)}\nWHERE DATE(event_timestamp) BETWEEN '2026-11-09' AND '2026-11-15'\n  AND event_name IN ('fight_opened', 'sync_completed')\nGROUP BY day\nORDER BY day`;
        case "sessions":
            return `SELECT DATE(started_at) AS day,\n       ROUND(AVG(seconds)) AS average_seconds\nFROM ${ref(table)}\nWHERE DATE(started_at) >= '2026-11-01'\nGROUP BY day\nORDER BY day`;
        case "fights":
            return `SELECT sport, COUNT(*) AS fights\nFROM ${ref(table)}\nWHERE starts_at >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 90 DAY)\nGROUP BY sport\nORDER BY fights DESC`;
        case "webhooks":
            return `SELECT received_at,\n       JSON_VALUE(payload, '$.aspect_type') AS aspect_type\nFROM ${ref(table)}\nWHERE DATE(received_at) = CURRENT_DATE()\nORDER BY received_at DESC\nLIMIT 50`;
        default:
            return `SELECT day, active_fighters\nFROM ${ref(table)}\nWHERE day >= '2026-11-01'\nORDER BY day`;
    }
}

/** The queries the screenshots open on. */
export const sampleQueries = {
    overCap: `SELECT *\nFROM ${ref(eventsTable)}\nWHERE DATE(event_timestamp) >= '2026-11-09'\nLIMIT 100`,
    typo: starterQuery(eventsTable).replace("AND event_name IN", "AND event_nam IN"),
    write: `DELETE FROM ${ref(eventsTable)}\nWHERE DATE(event_timestamp) < '2026-09-01'`,
};

// The result of a run --------------------------------------------------------------------------------------------------

export type ResultColumn = { key: string; label: string; type: string; align?: "right" };
export type RunResult = { columns: ResultColumn[]; rows: Row[]; ms: number; slotMs: number; billed: number; cached: boolean };

const eventShares: [string, number][] = [
    ["screen_view", 0.43],
    ["sync_completed", 0.16],
    ["fight_opened", 0.12],
    ["app_open", 0.09],
    ["notification_opened", 0.07],
    ["profile_updated", 0.045],
    ["fight_joined", 0.04],
    ["fight_started", 0.022],
    ["sync_failed", 0.013],
];

function selectItems(sql: string): { expr: string; name: string }[] {
    const start = sql.search(/\bSELECT\b/i);
    if (start < 0) return [];
    let depth = 0;
    let end = sql.length;
    const body = sql.slice(start + 6);
    for (let i = 0; i < body.length; i++) {
        const char = body[i];
        if (char === "(") depth++;
        else if (char === ")") depth--;
        else if (depth === 0 && /^\s*FROM\b/i.test(body.slice(i)) && /\s/.test(char)) {
            end = i;
            break;
        }
    }
    const list = body.slice(0, end);
    const items: string[] = [];
    let current = "";
    depth = 0;
    for (const char of list) {
        if (char === "(") depth++;
        if (char === ")") depth--;
        if (char === "," && depth === 0) {
            items.push(current);
            current = "";
        } else current += char;
    }
    items.push(current);
    return items
        .map((item) => item.trim())
        .filter(Boolean)
        .map((item, index) => {
            const alias = item.match(/\bAS\s+(\w+)\s*$/i)?.[1];
            const expr = alias ? item.slice(0, item.search(/\bAS\s+\w+\s*$/i)).trim() : item;
            const plain = expr.match(/^[\w.]+$/) ? expr.split(".").pop() : null;
            return { expr, name: alias ?? plain ?? `f${index}_` };
        });
}

/** One generated row of `events`, on a given day, in the shape of the free preview. */
function eventRow(index: number, day: string): Row {
    if (day === today && index < eventsPreview.length) return eventsPreview[index];
    const base = eventsPreview[index % eventsPreview.length];
    const random = seeded(hash(day) + index * 31);
    const person = people[Math.floor(random() * people.length)];
    const time = Date.parse(`${day}T21:59:00Z`) - Math.floor(random() * 80_000_000);
    return { ...base, event_timestamp: new Date(time).toISOString(), user_pseudo_id: (hash(`${day}${index}`) * 7919).toString(16).padStart(20, "0").slice(0, 20), user_id: random() < 0.9 ? person.id : null, session_id: String(1_731_000_000 + Math.floor(random() * 900_000)), geo: { country: person.city.country, city: person.city.name } };
}

/** The free preview of a table: stored rows, no query. A view has none. */
export function previewRows(table: WarehouseTable): Row[] {
    switch (table.name) {
        case "events":
            return eventsPreview;
        case "sessions":
            return Array.from({ length: 12 }, (_, i) => {
                const random = seeded(i * 13 + 70);
                const person = people[(i * 17) % people.length];
                return { session_id: String(1_731_692_000 + Math.floor(random() * 9_999)), user_id: random() < 0.88 ? person.id : null, started_at: new Date(NOW - (i + 1) * 2_480_000).toISOString(), seconds: Math.round(40 + random() * 900), screens: ["home", "standings", "fight", "profile"].slice(0, 1 + Math.floor(random() * 4)) };
            });
        case "fights":
            return fights.slice(0, 12).map((fight) => ({ id: fight.id, name: fight.name, status: fight.status, sport: fight.sport, starts_at: fight.startsAt, members: fight.memberIds.length }));
        case "webhooks":
            return Array.from({ length: 12 }, (_, i) => {
                const doc = webhookDocument(i);
                const { _id: _drop, received_at: receivedAt, ...payload } = doc;
                void _drop;
                return { received_at: (receivedAt as { $date: string }).$date, payload: payload as { [key: string]: unknown } };
            });
        default:
            return [];
    }
}

function value(expr: string, context: { rows: number; day?: number; event?: string; salt: string }): number {
    const random = seeded(hash(`${context.salt}${expr}`))();
    if (/COUNT\s*\(\s*DISTINCT\s+user_id/i.test(expr)) return context.day !== undefined ? activeFightersPerDay[context.day].active_fighters : Math.max(1, Math.round(context.rows / (38 + random * 8)));
    if (/COUNT\s*\(/i.test(expr)) return context.rows;
    if (/AVG\s*\(\s*seconds/i.test(expr)) return Math.round(330 + random * 140);
    if (/SUM\s*\(/i.test(expr)) return Math.round(context.rows * (2 + random * 3));
    return Math.round(random * 1000);
}

const eventsFilter = (sql: string): Set<string> | null => {
    const where = sql.slice(Math.max(0, sql.search(/\bWHERE\b/i)));
    const list = where.match(/\bevent_name\s+IN\s*\(([^)]*)\)/i)?.[1] ?? where.match(/\bevent_name\s*=\s*('[^']*')/i)?.[1];
    return list ? new Set([...list.matchAll(/'([^']*)'/g)].map((item) => item[1])) : null;
};

/** Runs the query on the fake warehouse: the rows it would return, its time and its bill. */
export function runQuery(sql: string, dry: ReadRun, cached: boolean): RunResult {
    const items = selectItems(sql);
    const main = dry.main;
    const table = main?.via ?? main?.table ?? null;
    const grouped = /\bGROUP\s+BY\b/i.test(sql);
    const limit = dry.limit ?? Infinity;
    const descending = /\bORDER\s+BY\s+[\w.]+\s+DESC\b/i.test(sql);
    const orderKey = sql.match(/\bORDER\s+BY\s+([\w.]+)/i)?.[1]?.split(".").pop() ?? null;
    const columns: ResultColumn[] = [];
    let rows: Row[] = [];
    const parts = main ? partitionsOf(main.table) : null;
    const keptDays = parts ? parts.map((partition, index) => ({ partition, index })).filter(({ index }) => main?.kept?.[index] ?? true) : [];
    const names = eventsFilter(sql);
    const nameShare = names ? eventShares.filter(([name]) => names.has(name)).reduce((sum, [, share]) => sum + share, 0) : 1;
    const isDay = (expr: string, name: string) => /\b(DATE|DATE_TRUNC|TIMESTAMP_TRUNC)\s*\(/i.test(expr) || name === "day" || expr === "day";

    if (table?.kind === "view") {
        const filter = dayFilter(sql, "day");
        const days = activeFightersPerDay.filter((row) => (!filter.from || row.day >= filter.from) && (!filter.to || row.day <= filter.to));
        const wanted = items.length && !dry.star ? items : [{ expr: "day", name: "day" }, { expr: "active_fighters", name: "active_fighters" }];
        for (const item of wanted) columns.push({ key: item.name, label: item.name, type: item.expr === "day" ? "DATE" : "INT64", align: item.expr === "day" ? undefined : "right" });
        rows = days.map((row) => Object.fromEntries(wanted.map((item) => [item.name, item.expr === "day" ? row.day : row.active_fighters])));
    } else if (grouped && items.length) {
        const key = items.find((item) => !/\b(COUNT|SUM|AVG|MIN|MAX|ROUND|APPROX_COUNT_DISTINCT)\s*\(/i.test(item.expr)) ?? items[0];
        for (const item of items) columns.push({ key: item.name, label: item.name, type: item === key ? (isDay(item.expr, item.name) ? "DATE" : "STRING") : /AVG|ROUND/i.test(item.expr) ? "FLOAT64" : "INT64", align: item === key ? undefined : "right" });
        const others = items.filter((item) => item !== key);
        if (isDay(key.expr, key.name) && parts) {
            rows = keptDays.map(({ partition, index }) => ({ [key.name]: partition.day, ...Object.fromEntries(others.map((item) => [item.name, value(item.expr, { rows: Math.round(partition.rows * nameShare), day: main?.table.name === "events" ? index : undefined, salt: partition.day })])) }));
        } else if (/event_name/.test(key.expr)) {
            const keptRows = keptDays.reduce((sum, { partition }) => sum + partition.rows, 0) || (main?.table.rows ?? 0);
            rows = eventShares.filter(([name]) => !names || names.has(name)).map(([name, share]) => ({ [key.name]: name, ...Object.fromEntries(others.map((item) => [item.name, value(item.expr, { rows: Math.round(keptRows * share), event: name, salt: name })])) }));
        } else if (/sport/.test(key.expr) && table?.name === "fights") {
            rows = fightsBySport.map((row) => ({ [key.name]: row.sport, ...Object.fromEntries(others.map((item) => [item.name, /COUNT/i.test(item.expr) ? row.fights : value(item.expr, { rows: row.fights, salt: row.sport })])) }));
        } else {
            const path = key.expr.replace(/^\w+\./, "");
            const seen = new Map<string, number>();
            for (const row of table ? previewRows(table) : []) {
                const found = path.split(".").reduce<unknown>((at, part) => (at && typeof at === "object" ? (at as Record<string, unknown>)[part] : undefined), row);
                const label = found === null || found === undefined ? "NULL" : String(found);
                seen.set(label, (seen.get(label) ?? 0) + 1);
            }
            const keptRows = keptDays.reduce((sum, { partition }) => sum + partition.rows, 0) || (table?.rows ?? 0);
            const total = [...seen.values()].reduce((sum, count) => sum + count, 0) || 1;
            rows = [...seen.entries()].map(([label, count]) => ({ [key.name]: label === "NULL" ? null : label, ...Object.fromEntries(others.map((item) => [item.name, value(item.expr, { rows: Math.round((keptRows * count) / total), salt: label })])) }));
        }
    } else if (items.length && items.every((item) => /\b(COUNT|SUM|AVG|MIN|MAX|APPROX_COUNT_DISTINCT)\s*\(/i.test(item.expr))) {
        const keptRows = keptDays.reduce((sum, { partition }) => sum + partition.rows, 0) || (table?.rows ?? 0);
        for (const item of items) columns.push({ key: item.name, label: item.name, type: "INT64", align: "right" });
        rows = [Object.fromEntries(items.map((item) => [item.name, value(item.expr, { rows: Math.round(keptRows * nameShare), salt: "all" })]))];
    } else if (table) {
        const wanted = dry.star ? table.schema.map((field) => ({ expr: field.name, name: field.name })) : items;
        for (const item of wanted) {
            const field = table.schema.find((candidate) => candidate.name === item.expr.split(".")[0]);
            columns.push({ key: item.name, label: item.name, type: field ? typeWord(field) : "STRING" });
        }
        const count = Math.min(limit, table.name === "events" ? 100 : 12);
        const source = table.name === "events" ? Array.from({ length: count }, (_, i) => eventRow(i, keptDays.length ? keptDays[keptDays.length - 1 - Math.floor(i / Math.max(1, Math.ceil(count / keptDays.length)))]?.partition.day ?? today : today)) : previewRows(table).slice(0, count);
        rows = source.map((row) =>
            Object.fromEntries(
                wanted.map((item) => {
                    if (/JSON_VALUE\s*\(\s*payload\s*,\s*'\$\.(\w+)'/i.test(item.expr)) {
                        const field = item.expr.match(/'\$\.(\w+)'/)?.[1] ?? "";
                        const payload = row.payload as Record<string, unknown> | null;
                        return [item.name, payload ? String(payload[field] ?? "") : null];
                    }
                    const path = item.expr.split(".");
                    const found = path.reduce<unknown>((at, part) => (at && typeof at === "object" ? (at as Record<string, unknown>)[part] : undefined), row);
                    return [item.name, (found ?? null) as Row[string]];
                }),
            ),
        );
    }
    if (orderKey && rows.length && orderKey in rows[0]) {
        rows = [...rows].sort((a, b) => {
            const x = a[orderKey];
            const y = b[orderKey];
            const order = typeof x === "number" && typeof y === "number" ? x - y : String(x ?? "").localeCompare(String(y ?? ""));
            return descending ? -order : order;
        });
    }
    if (Number.isFinite(limit)) rows = rows.slice(0, limit);
    const gb = dry.billed / GiB;
    return { columns, rows, ms: cached ? 96 : Math.round(820 + gb * 540), slotMs: cached ? 0 : Math.round(gb * 9_400 + 300), billed: cached ? 0 : dry.billed, cached };
}

/** A query's text with its spaces folded, to know a run that BigQuery would answer from its cache. */
export const cacheKey = (sql: string) => sql.replace(/\s+/g, " ").trim().toLowerCase();
