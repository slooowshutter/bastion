// The rows page without React: which tables open, how a filter reads rows, the SQL of a filter and of the edits,
// the checks Postgres runs when the edits are sent, the rows that point to a row, and what a cell holds (16.4).
// Everything comes from data.ts; what data.ts lacks (the rows of auth.users) is derived here, deterministically.

import { fightById, fighters, foreignKeysIn, hash, people, personById, pgRows, pgTables, previewAssets, type Cell, type PgColumn, type PgTable, type Row } from "../../data";

export type Side = "local" | "production";
export const sideOf = (connection: string): Side => (connection === "pg-prod" ? "production" : "local");

// Tables ------------------------------------------------------------------------------------------------------------

/** Supabase Auth's own table, which `profiles.id` points to. data.ts has no rows for it, so they come from the people. */
export const authUsers: PgTable = {
    schema: "auth",
    name: "users",
    kind: "table",
    comment: "Supabase Auth keeps one row per account. Profiles point here.",
    columns: [
        { name: "id", type: "uuid", nullable: false },
        { name: "email", type: "character varying(255)", nullable: true },
        { name: "email_confirmed_at", type: "timestamp with time zone", nullable: true },
        { name: "last_sign_in_at", type: "timestamp with time zone", nullable: true },
        { name: "raw_user_meta_data", type: "jsonb", nullable: true },
        { name: "created_at", type: "timestamp with time zone", nullable: true },
    ],
    primaryKey: ["id"],
    indexes: [],
    checks: [],
    triggers: [],
    policies: [],
    rls: true,
    estimate: { local: 240, production: 2_410 },
    bytes: { local: 147_456, production: 1_490_944 },
    usedIn: [],
};

const domains = ["gmail.com", "icloud.com", "proton.me", "outlook.fr", "hey.com", "orange.fr"];

function authUserRow(index: number, side: Side): Row {
    const person = side === "production" ? fighters()[index % fighters().length] : people[index % people.length];
    const created = Date.parse(person.createdAt);
    const seed = hash(person.id);
    return {
        id: person.id,
        email: `${person.username}@${domains[seed % domains.length]}`,
        email_confirmed_at: new Date(created + ((seed >> 4) % 600) * 1000).toISOString(),
        last_sign_in_at: new Date(Math.max(created, Date.parse("2026-11-15T17:42:00Z") - ((seed >> 8) % 400) * 3_600_000)).toISOString(),
        raw_user_meta_data: { full_name: person.displayName, provider: (seed >> 3) % 3 === 0 ? "apple" : "email" },
        created_at: person.createdAt,
    };
}

/** Every table and view the rows page can open, by `schema.name`. */
export const openable: PgTable[] = [...pgTables, authUsers];
export const tableId = (table: PgTable) => `${table.schema}.${table.name}`;
export const tableById = new Map(openable.map((table) => [tableId(table), table]));
/** A foreign key's target (`profiles`, `auth.users`) as a table. */
export const targetOf = (name: string) => tableById.get(name.includes(".") ? name : `public.${name}`);

/** Why a table refuses edits, or null when it takes them (12.3). Production's own switch is the model's. */
export function readOnlyReason(table: PgTable): string | null {
    if (table.kind === "view") return `${table.name} is a view. Edit the tables it reads.`;
    if (table.kind === "materialized view") return `${table.name} is a materialized view. It changes when it is refreshed.`;
    if (table.schema === "auth") return `Supabase Auth manages ${tableId(table)}. It is read only here.`;
    if (!table.primaryKey) return `${table.name} has no primary key, so an edit cannot point at one row for sure. It is read only.`;
    return null;
}

/** The width a column starts at, from what it holds. */
const wide: Record<string, number> = { "profiles.bio": 300, "strava_activities.note": 320, "strava_activities.name": 180, "fights.name": 196, "fights.loser_action": 216, "auth.users.email": 230 };
export function columnWidth(table: PgTable, column: PgColumn): number {
    const named = wide[`${table.schema === "public" ? "" : `${table.schema}.`}${table.name}.${column.name}`];
    const type = column.type;
    const base =
        named ??
        (column.holds === "storage-key"
            ? 264
            : column.holds === "base64-image"
              ? 224
              : column.holds === "vector"
                ? 176
                : type === "uuid"
                  ? 156
                  : type.startsWith("timestamp")
                    ? 150
                    : type === "jsonb"
                      ? 244
                      : type === "boolean"
                        ? 112
                        : type === "date"
                          ? 112
                          : type.startsWith("numeric") || type === "integer" || type === "bigint"
                            ? 116
                            : 150);
    return Math.max(base, Math.round(column.name.length * 7.2 + 44));
}

export const isNumeric = (column: PgColumn) => column.type === "integer" || column.type === "bigint" || column.type.startsWith("numeric");
export const isTime = (column: PgColumn) => column.type.startsWith("timestamp");
export const enumOf = (column: PgColumn, enums: { name: string; labels: string[] }[]) => enums.find((item) => item.name === column.type) ?? null;

// Reading rows --------------------------------------------------------------------------------------------------------

/** One row as the grid holds it: its place in the table's order (the key) and its values. */
export type Entry = { key: string; row: Row };

const pageCache = new Map<string, Row[]>();
function page(table: PgTable, side: Side, offset: number): Row[] {
    const id = `${tableId(table)}:${side}:${offset}`;
    let rows = pageCache.get(id);
    if (!rows) {
        if (table.schema === "auth") {
            const total = table.estimate[side];
            rows = Array.from({ length: Math.max(0, Math.min(200, total - offset)) }, (_, i) => authUserRow(offset + i, side));
        } else rows = pgRows(table.name, offset, 200, side).rows;
        pageCache.set(id, rows);
    }
    return rows;
}

/** The rows the filter and the sort read. Production's biggest tables are read up to a cap, as a sample. */
const sourceCap: Record<Side, number> = { local: 60_000, production: 20_000 };
export function readRows(table: PgTable, side: Side, upTo: number): Entry[] {
    const total = Math.min(table.estimate[side], upTo, sourceCap[side]);
    const entries: Entry[] = [];
    for (let offset = 0; offset < total; offset += 200) {
        const rows = page(table, side, offset);
        for (let i = 0; i < rows.length && offset + i < total; i++) entries.push({ key: `r${offset + i}`, row: rows[i] });
    }
    return entries;
}
export const allRows = (table: PgTable, side: Side) => readRows(table, side, Number.POSITIVE_INFINITY);
/** How many rows the grid can read before it has read them all. */
export const readableRows = (table: PgTable, side: Side) => Math.min(table.estimate[side], sourceCap[side]);
/** How many real rows one row of the sample stands for, so a count on Production says the right size. */
export const sampleScale = (table: PgTable, side: Side) => Math.max(1, table.estimate[side] / Math.min(table.estimate[side], sourceCap[side]));

// The filter bar (12.2) -------------------------------------------------------------------------------------------------

export const operators = ["=", "≠", "<", ">", "contains", "starts with", "is null", "is not null", "in"] as const;
export type Operator = (typeof operators)[number] | "<=" | ">=";
export type Condition = { id: string; column: string; op: Operator; value: string };
/** A filter: rows of conditions joined by AND, or a WHERE written by hand (any of its OR groups). */
export type Where = Condition[][];

export const needsValue = (op: Operator) => op !== "is null" && op !== "is not null";

/** A value as Postgres would write it in SQL. */
export function literal(value: Cell, column: PgColumn | undefined): string {
    if (value === null || value === undefined) return "NULL";
    if (typeof value === "boolean") return value ? "true" : "false";
    if (typeof value === "number") return String(value);
    if (typeof value === "object") return `'${JSON.stringify(value).replace(/'/g, "''")}'::jsonb`;
    if (column && isTime(column)) return `'${pgTime(value)}'`;
    if (column && isNumeric(column) && /^-?\d+(\.\d+)?$/.test(value)) return value;
    return `'${value.replace(/'/g, "''")}'`;
}

function filterLiteral(text: string, column: PgColumn | undefined): string {
    if (column && (isNumeric(column) || column.type === "boolean") && /^(-?\d+(\.\d+)?|true|false)$/i.test(text.trim())) return text.trim().toLowerCase();
    return `'${text.replace(/'/g, "''")}'`;
}

const sqlOp: Record<string, string> = { "=": "=", "≠": "<>", "<": "<", ">": ">", "<=": "<=", ">=": ">=" };

function conditionSql(condition: Condition, column: PgColumn | undefined): string {
    const name = column?.type === "jsonb" && (condition.op === "contains" || condition.op === "starts with") ? `${condition.column}::text` : condition.column;
    switch (condition.op) {
        case "is null":
            return `${name} IS NULL`;
        case "is not null":
            return `${name} IS NOT NULL`;
        case "contains":
            return `${name} ILIKE '%${condition.value.replace(/'/g, "''")}%'`;
        case "starts with":
            return `${name} ILIKE '${condition.value.replace(/'/g, "''")}%'`;
        case "in":
            return `${name} IN (${condition.value
                .split(",")
                .map((part) => part.trim())
                .filter(Boolean)
                .map((part) => filterLiteral(part, column))
                .join(", ")})`;
        default:
            return `${name} ${sqlOp[condition.op]} ${filterLiteral(condition.value, column)}`;
    }
}

/** The WHERE of a filter, as the SQL switch shows it. */
export function whereSql(table: PgTable, where: Where): string {
    const usable = where.map((group) => group.filter((condition) => !needsValue(condition.op) || condition.value.trim() !== "")).filter((group) => group.length);
    if (!usable.length) return "";
    const column = (name: string) => table.columns.find((item) => item.name === name);
    const groups = usable.map((group) => group.map((condition) => conditionSql(condition, column(condition.column))));
    if (groups.length === 1) return `WHERE ${groups[0].join("\n  AND ")}`;
    return `WHERE ${groups.map((group) => (group.length > 1 ? `(${group.join(" AND ")})` : group[0])).join("\n   OR ")}`;
}

/** Splits on a word outside quotes and parentheses. */
function splitOn(text: string, word: RegExp): string[] {
    const parts: string[] = [];
    let depth = 0;
    let quoted = false;
    let start = 0;
    for (let i = 0; i < text.length; i++) {
        const char = text[i];
        if (char === "'") quoted = !quoted;
        else if (!quoted && char === "(") depth++;
        else if (!quoted && char === ")") depth--;
        else if (!quoted && depth === 0) {
            const rest = text.slice(i);
            const match = rest.match(word);
            if (match && match.index === 0 && /\s/.test(text[i - 1] ?? " ")) {
                parts.push(text.slice(start, i));
                i += match[0].length - 1;
                start = i + 1;
            }
        }
    }
    parts.push(text.slice(start));
    return parts.map((part) => part.trim());
}

function unquote(text: string): string | null {
    const value = text.trim();
    if (/^'.*'$/s.test(value)) return value.slice(1, -1).replace(/''/g, "'");
    if (/^-?\d+(\.\d+)?$/.test(value) || /^(true|false)$/i.test(value)) return value.toLowerCase();
    return null;
}

/** Reads a WHERE written by hand back into conditions, as Postgres would refuse it when it cannot. */
export function parseWhere(table: PgTable, text: string): { where: Where } | { error: string } {
    const body = text.trim().replace(/^where\b/i, "").trim().replace(/;$/, "");
    if (!body) return { where: [] };
    if (/[()]/.test(body.replace(/'[^']*'/g, "").replace(/\bIN\s*\([^)]*\)/gi, ""))) return { error: "This filter reads AND and OR without parentheses. Use the console for more." };
    const names = new Set(table.columns.map((column) => column.name));
    const where: Where = [];
    for (const groupText of splitOn(body, /^or\s/i)) {
        const group: Condition[] = [];
        for (const clause of splitOn(groupText, /^and\s/i)) {
            const id = `c${hash(clause)}`;
            let match = clause.match(/^(\w+)(?:::text)?\s+is\s+(not\s+)?null$/i);
            if (match) {
                if (!names.has(match[1])) return { error: `column "${match[1]}" does not exist` };
                group.push({ id, column: match[1], op: match[2] ? "is not null" : "is null", value: "" });
                continue;
            }
            match = clause.match(/^(\w+)(?:::text)?\s+i?like\s+'(.*)'$/is);
            if (match) {
                if (!names.has(match[1])) return { error: `column "${match[1]}" does not exist` };
                const pattern = match[2].replace(/''/g, "'");
                const contains = pattern.startsWith("%") && pattern.endsWith("%") && pattern.length > 1;
                group.push({ id, column: match[1], op: contains ? "contains" : "starts with", value: pattern.replace(/^%|%$/g, "") });
                continue;
            }
            match = clause.match(/^(\w+)\s+in\s*\((.*)\)$/is);
            if (match) {
                if (!names.has(match[1])) return { error: `column "${match[1]}" does not exist` };
                const values = match[2].split(",").map(unquote);
                if (values.some((value) => value === null)) return { error: `syntax error at or near "${match[2].trim()}"` };
                group.push({ id, column: match[1], op: "in", value: values.join(", ") });
                continue;
            }
            match = clause.match(/^(\w+)\s*(<>|!=|<=|>=|=|<|>)\s*(.+)$/s);
            if (match) {
                if (!names.has(match[1])) return { error: `column "${match[1]}" does not exist` };
                const value = unquote(match[3]);
                if (value === null) return { error: `syntax error at or near "${match[3].trim()}"` };
                const op = ({ "<>": "≠", "!=": "≠" } as Record<string, Operator>)[match[2]] ?? (match[2] as Operator);
                group.push({ id, column: match[1], op, value });
                continue;
            }
            const near = clause.split(/\s+/)[0] || clause;
            return { error: `syntax error at or near "${near}"` };
        }
        where.push(group);
    }
    return { where };
}

const text = (value: Cell) => (value === null || value === undefined ? null : typeof value === "object" ? JSON.stringify(value) : String(value));

function compare(value: Cell, wanted: string, column: PgColumn): number {
    if (isNumeric(column)) return Number(value) - Number(wanted);
    if (isTime(column)) {
        const parsed = parsePgTime(wanted) ?? wanted;
        return Date.parse(String(value)) - Date.parse(parsed);
    }
    return String(value).localeCompare(wanted);
}

function matches(row: Row, condition: Condition, column: PgColumn | undefined): boolean {
    const value = row[condition.column];
    if (condition.op === "is null") return value === null || value === undefined;
    if (condition.op === "is not null") return value !== null && value !== undefined;
    if (value === null || value === undefined || !column) return false;
    const wanted = condition.value;
    switch (condition.op) {
        case "contains":
            return (text(value) ?? "").toLowerCase().includes(wanted.toLowerCase());
        case "starts with":
            return (text(value) ?? "").toLowerCase().startsWith(wanted.toLowerCase());
        case "in":
            return wanted
                .split(",")
                .map((part) => part.trim())
                .some((part) => (isNumeric(column) ? Number(value) === Number(part) : text(value) === part));
        case "=":
            return column.type === "boolean" ? String(value) === wanted.toLowerCase() : compare(value, wanted, column) === 0;
        case "≠":
            return column.type === "boolean" ? String(value) !== wanted.toLowerCase() : compare(value, wanted, column) !== 0;
        case "<":
            return compare(value, wanted, column) < 0;
        case ">":
            return compare(value, wanted, column) > 0;
        case "<=":
            return compare(value, wanted, column) <= 0;
        case ">=":
            return compare(value, wanted, column) >= 0;
    }
}

export function rowMatches(table: PgTable, row: Row, where: Where): boolean {
    const usable = where.map((group) => group.filter((condition) => !needsValue(condition.op) || condition.value.trim() !== "")).filter((group) => group.length);
    if (!usable.length) return true;
    return usable.some((group) => group.every((condition) => matches(row, condition, table.columns.find((column) => column.name === condition.column))));
}

export type Sort = { key: string; dir: "asc" | "desc" } | null;

/** Postgres's order: NULLs last going up, first going down. */
export function sortEntries(table: PgTable, entries: Entry[], sort: Sort): Entry[] {
    if (!sort) return entries;
    const column = table.columns.find((item) => item.name === sort.key);
    if (!column) return entries;
    const sign = sort.dir === "asc" ? 1 : -1;
    return [...entries].sort((a, b) => {
        const x = a.row[sort.key];
        const y = b.row[sort.key];
        const xNull = x === null || x === undefined;
        const yNull = y === null || y === undefined;
        if (xNull || yNull) return xNull && yNull ? 0 : (xNull ? 1 : -1) * sign;
        if (isNumeric(column)) return (Number(x) - Number(y)) * sign;
        if (isTime(column)) return (Date.parse(String(x)) - Date.parse(String(y))) * sign;
        return (text(x) ?? "").localeCompare(text(y) ?? "") * sign;
    });
}

// Times in the owner's zone, the way Postgres prints them ------------------------------------------------------------

function parisOffset(ms: number): number {
    const parts = new Intl.DateTimeFormat("en-US", { timeZone: "Europe/Paris", hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit" }).formatToParts(new Date(ms));
    const get = (type: string) => Number(parts.find((part) => part.type === type)?.value ?? 0);
    const asUtc = Date.UTC(get("year"), get("month") - 1, get("day"), get("hour"), get("minute"), get("second"));
    return Math.round((asUtc - Math.floor(ms / 1000) * 1000) / 3_600_000);
}

/** `2026-04-12 06:28:54+02`: a time as psql shows it in the owner's zone. */
export function pgTime(isoTime: string): string {
    const ms = Date.parse(isoTime);
    if (Number.isNaN(ms)) return isoTime;
    const offset = parisOffset(ms);
    const local = new Date(ms + offset * 3_600_000).toISOString().replace("T", " ").slice(0, 19);
    return `${local}${offset >= 0 ? "+" : "-"}${String(Math.abs(offset)).padStart(2, "0")}`;
}

/** Reads a time typed by the owner (`2026-04-12 06:28:54+02`, or ISO) back to ISO; null when it is not a time. */
export function parsePgTime(typed: string): string | null {
    const value = typed.trim();
    const match = value.match(/^(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?)\s*(Z|[+-]\d{2}(?::?\d{2})?)?$/);
    if (!match) {
        const plainDay = value.match(/^\d{4}-\d{2}-\d{2}$/);
        return plainDay ? parsePgTime(`${value} 00:00:00`) : null;
    }
    const zone = match[3];
    const time = match[2].length === 5 ? `${match[2]}:00` : match[2];
    if (zone) {
        const normalized = zone === "Z" ? "Z" : zone.length === 3 ? `${zone}:00` : zone.includes(":") ? zone : `${zone.slice(0, 3)}:${zone.slice(3)}`;
        const ms = Date.parse(`${match[1]}T${time}${normalized}`);
        return Number.isNaN(ms) ? null : new Date(ms).toISOString();
    }
    // No zone: the owner's zone, Paris.
    const guess = Date.parse(`${match[1]}T${time}Z`);
    if (Number.isNaN(guess)) return null;
    return new Date(guess - parisOffset(guess) * 3_600_000).toISOString();
}

// Edits waiting for cmd-S (12.3) -----------------------------------------------------------------------------------------

export type NewRow = { key: string; values: Row };
export type Edits = { changed: Record<string, Row>; added: NewRow[]; deleted: string[] };
export const noEdits: Edits = { changed: {}, added: [], deleted: [] };
export const editCount = (edits: Edits) => Object.keys(edits.changed).filter((key) => !edits.deleted.includes(key)).length + edits.added.length + edits.deleted.length;
export const hasEdits = (edits: Edits) => editCount(edits) > 0;

const qualified = (table: PgTable) => `${table.schema}.${table.name}`;

function keyClause(table: PgTable, row: Row): string {
    const key = table.primaryKey ?? [];
    return key.map((name) => `${name} = ${literal(row[name], table.columns.find((column) => column.name === name))}`).join(" AND ");
}

export type Statement = { kind: "update" | "insert" | "delete"; key: string; sql: string };

/** The exact SQL of the edits, one statement per row, in the order Postgres runs them. */
export function editStatements(table: PgTable, edits: Edits, original: (key: string) => Row | undefined): Statement[] {
    const column = (name: string) => table.columns.find((item) => item.name === name);
    const statements: Statement[] = [];
    for (const [key, values] of Object.entries(edits.changed)) {
        if (edits.deleted.includes(key)) continue;
        const row = original(key);
        if (!row) continue;
        const sets = Object.entries(values).map(([name, value]) => `${name} = ${literal(value, column(name))}`);
        if (!sets.length) continue;
        statements.push({ kind: "update", key, sql: `UPDATE ${qualified(table)}\n   SET ${sets.join(",\n       ")}\n WHERE ${keyClause(table, row)};` });
    }
    for (const added of edits.added) {
        const names = Object.keys(added.values).filter((name) => added.values[name] !== undefined);
        statements.push({
            kind: "insert",
            key: added.key,
            sql: names.length ? `INSERT INTO ${qualified(table)}\n       (${names.join(", ")})\nVALUES (${names.map((name) => literal(added.values[name], column(name))).join(", ")});` : `INSERT INTO ${qualified(table)} DEFAULT VALUES;`,
        });
    }
    for (const key of edits.deleted) {
        const row = original(key);
        if (row) statements.push({ kind: "delete", key, sql: `DELETE FROM ${qualified(table)}\n WHERE ${keyClause(table, row)};` });
    }
    return statements;
}

export const transactionSql = (statements: Statement[]) => ["BEGIN;", ...statements.map((statement) => statement.sql), "COMMIT;"].join("\n\n");

/** What Postgres says when the transaction is refused: the not-null columns and the checks it can read. Null when all of it passes. */
export function refusal(table: PgTable, edits: Edits, original: (key: string) => Row | undefined): { key: string; message: string; detail: string } | null {
    const check = (key: string, row: Row): { key: string; message: string; detail: string } | null => {
        for (const column of table.columns) {
            const value = row[column.name];
            if (!column.nullable && (value === null || (value === undefined && !column.default)))
                return { key, message: `null value in column "${column.name}" of relation "${table.name}" violates not-null constraint`, detail: `Give ${column.name} a value, or remove the row.` };
        }
        const username = row.username;
        if (table.name === "profiles" && typeof username === "string" && !/^[a-z0-9_]{3,24}$/.test(username))
            return { key, message: `new row for relation "profiles" violates check constraint "profiles_username_format"`, detail: "A username has 3 to 24 lowercase letters, digits or underscores." };
        if (table.name === "fights" && typeof row.goal === "number" && row.goal <= 0)
            return { key, message: `new row for relation "fights" violates check constraint "fights_goal_positive"`, detail: "A goal is empty or above zero." };
        if (table.name === "fights" && typeof row.starts_at === "string" && typeof row.ends_at === "string" && Date.parse(row.ends_at) <= Date.parse(row.starts_at))
            return { key, message: `new row for relation "fights" violates check constraint "fights_dates_in_order"`, detail: "A fight ends after it starts." };
        if (table.name === "daily_totals" && typeof row.steps === "number" && row.steps < 0)
            return { key, message: `new row for relation "daily_totals" violates check constraint "daily_totals_steps_not_negative"`, detail: "Steps are zero or more." };
        return null;
    };
    for (const [key, values] of Object.entries(edits.changed)) {
        if (edits.deleted.includes(key)) continue;
        const row = original(key);
        if (!row) continue;
        const found = check(key, { ...row, ...values });
        if (found) return found;
    }
    for (const added of edits.added) {
        const found = check(added.key, added.values);
        if (found) return found;
    }
    return null;
}

/** A value typed in a cell, read as the column's type; an error says why it is not one. */
export function readTyped(typed: string, column: PgColumn, enums: { name: string; labels: string[] }[]): { value: Cell } | { error: string } {
    const value = typed;
    if (value === "" && column.nullable && column.type !== "text") return { value: null };
    if (column.type === "boolean") return /^(true|false)$/i.test(value.trim()) ? { value: value.trim().toLowerCase() === "true" } : { error: "true or false" };
    if (isNumeric(column)) {
        const number = Number(value.replace(/,/g, ""));
        if (value.trim() === "" || Number.isNaN(number)) return { error: "A number" };
        if ((column.type === "integer" || column.type === "bigint") && !Number.isInteger(number)) return { error: "A whole number" };
        return { value: number };
    }
    if (column.type === "uuid") return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value.trim()) ? { value: value.trim().toLowerCase() } : { error: "A uuid, like 2c835484-f3e3-4224-ac1e-89af9ed02560" };
    if (isTime(column)) {
        const parsed = parsePgTime(value);
        return parsed ? { value: parsed } : { error: "A time, like 2026-11-15 18:42:00+01" };
    }
    if (column.type === "date") return /^\d{4}-\d{2}-\d{2}$/.test(value.trim()) && !Number.isNaN(Date.parse(value.trim())) ? { value: value.trim() } : { error: "A day, like 2026-11-15" };
    if (column.type === "jsonb") {
        try {
            return { value: JSON.parse(value) as Cell };
        } catch (error) {
            return { error: `Not JSON: ${error instanceof Error ? error.message.replace(/^JSON\.parse: /, "") : "it does not parse"}` };
        }
    }
    const named = enumOf(column, enums);
    if (named && !named.labels.includes(value)) return { error: `One of ${named.labels.join(", ")}` };
    return { value };
}

/** A value as the cell editor shows it to edit. */
export function editText(value: Cell | undefined, column: PgColumn): string {
    if (value === null || value === undefined) return "";
    if (typeof value === "object") return JSON.stringify(value, null, 2);
    if (isTime(column) && typeof value === "string") return pgTime(value);
    return String(value);
}

// Rows that point to a row (12.2, the row panel) ----------------------------------------------------------------------------

const indexCache = new Map<string, Map<string, number>>();
function countBy(table: PgTable, column: string, side: Side): Map<string, number> {
    const id = `${tableId(table)}.${column}:${side}`;
    let counts = indexCache.get(id);
    if (!counts) {
        counts = new Map();
        for (const entry of allRows(table, side)) {
            const value = entry.row[column];
            if (value === null || value === undefined) continue;
            const key = String(value);
            counts.set(key, (counts.get(key) ?? 0) + 1);
        }
        indexCache.set(id, counts);
    }
    return counts;
}

export type Pointer = { table: PgTable; column: string; value: Cell; count: number };

/** The rows of other tables whose foreign key points at this row: "7 fights", by the column that points. */
export function pointersTo(table: PgTable, row: Row, side: Side): Pointer[] {
    const name = table.schema === "public" ? table.name : tableId(table);
    return foreignKeysIn(name).flatMap(({ table: from, column }) => {
        const source = targetOf(from);
        const target = source?.columns.find((item) => item.name === column)?.references?.column;
        if (!source || !target) return [];
        const value = row[target];
        if (value === null || value === undefined) return [];
        const count = Math.round((countBy(source, column, side).get(String(value)) ?? 0) * sampleScale(source, side));
        return [{ table: source, column, value, count }];
    });
}

/** The row a foreign key points to, found in its table. */
export function findRow(table: PgTable, column: string, value: Cell, side: Side): Entry | null {
    if (value === null || value === undefined) return null;
    const wanted = String(value);
    return allRows(table, side).find((entry) => String(entry.row[column]) === wanted) ?? null;
}

/** A row named the way a person reads it: a profile by its name, a fight by its title. */
export function rowLabel(table: PgTable, row: Row): string {
    const person = (id: Cell) => (typeof id === "string" ? personById.get(id) : undefined);
    switch (table.name) {
        case "profiles":
            return String(row.display_name ?? row.username ?? "New profile");
        case "fights":
            return String(row.name ?? "New fight");
        case "fight_members": {
            const who = person(row.user_id);
            const fight = typeof row.fight_id === "string" ? fightById.get(row.fight_id) : undefined;
            return who && fight ? `${who.displayName} in ${fight.name}` : "New member";
        }
        case "strava_athletes":
            return `Strava athlete ${row.athlete_id ?? ""}`.trim();
        case "strava_activities":
            return String(row.name ?? "New activity");
        case "daily_totals": {
            const who = person(row.user_id);
            return who && row.day ? `${who.displayName}, ${row.day}` : "New daily total";
        }
        case "group_images": {
            const fight = typeof row.group_id === "string" ? fightById.get(row.group_id) : undefined;
            return fight ? `Cover of ${fight.name}` : "New group image";
        }
        case "webhook_events_log":
            return `${row.aspect_type ?? ""} ${row.object_type ?? ""} ${row.object_id ?? ""}`.trim();
        case "users":
            return String(row.email ?? row.id ?? "");
        default: {
            const who = person(row.user_id);
            return who ? who.displayName : String(Object.values(row)[0] ?? "");
        }
    }
}

// Files in cells (16.4) -------------------------------------------------------------------------------------------------

export type FileInCell = {
    format: string;
    mime: string;
    width: number | null;
    height: number | null;
    bytes: number;
    /** Stored as base64 in the cell (a data URL), as opposed to a key in a bucket. */
    base64: boolean;
    /** What the preview shows. */
    src: string;
    /** For a storage key: the bucket and the key. */
    bucket?: string;
    key?: string;
};

function decodeBase64(data: string): Uint8Array | null {
    try {
        const binary = atob(data);
        const bytes = new Uint8Array(binary.length);
        for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
        return bytes;
    } catch {
        return null;
    }
}

/** Reads a stored value's first bytes, as the engine does (16.4): a known signature, or nothing. */
export function fileIn(value: Cell, column: PgColumn): FileInCell | null {
    if (typeof value !== "string") return null;
    if (column.holds === "storage-key" || /^(avatars|group-images)\/.+\.(png|jpe?g|webp)$/.test(value)) {
        const [bucket, ...rest] = value.split("/");
        const extension = value.split(".").pop() ?? "";
        const seed = hash(value);
        const avatar = bucket === "avatars";
        const format = extension === "jpg" || extension === "jpeg" ? "JPEG" : extension === "webp" ? "WebP" : "PNG";
        return {
            format,
            mime: format === "JPEG" ? "image/jpeg" : format === "WebP" ? "image/webp" : "image/png",
            width: avatar ? 512 : 1600,
            height: avatar ? 512 : 1067,
            bytes: avatar ? 38_000 + (seed % 140_000) : 280_000 + (seed % 900_000),
            base64: false,
            src: avatar ? previewAssets.avatars[seed % previewAssets.avatars.length] : previewAssets.cover,
            bucket,
            key: rest.join("/"),
        };
    }
    const dataUrl = value.match(/^data:([\w/+.-]+);base64,(.+)$/s);
    const raw = dataUrl ? dataUrl[2] : /^[A-Za-z0-9+/]{32,}={0,2}$/.test(value) ? value : null;
    if (!raw) return null;
    const bytes = decodeBase64(raw);
    if (!bytes || bytes.length < 24) return null;
    const isPng = bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47;
    const isJpeg = bytes[0] === 0xff && bytes[1] === 0xd8;
    const isGif = bytes[0] === 0x47 && bytes[1] === 0x49 && bytes[2] === 0x46;
    const isPdf = bytes[0] === 0x25 && bytes[1] === 0x50 && bytes[2] === 0x44 && bytes[3] === 0x46;
    if (!isPng && !isJpeg && !isGif && !isPdf) return null;
    const read32 = (at: number) => ((bytes[at] << 24) | (bytes[at + 1] << 16) | (bytes[at + 2] << 8) | bytes[at + 3]) >>> 0;
    const format = isPng ? "PNG" : isJpeg ? "JPEG" : isGif ? "GIF" : "PDF";
    const mime = isPng ? "image/png" : isJpeg ? "image/jpeg" : isGif ? "image/gif" : "application/pdf";
    return {
        format,
        mime,
        width: isPng ? read32(16) : isGif ? bytes[6] | (bytes[7] << 8) : null,
        height: isPng ? read32(20) : isGif ? bytes[8] | (bytes[9] << 8) : null,
        bytes: bytes.length,
        base64: true,
        src: dataUrl ? value : `data:${mime};base64,${value}`,
    };
}

/** The bytes of a value in hex, sixteen to a line, for the Source view of a file. */
export function hexDump(value: string, lines = 12): string {
    const raw = value.replace(/^data:[\w/+.-]+;base64,/, "");
    const bytes = decodeBase64(raw);
    if (!bytes) return "";
    const out: string[] = [];
    for (let at = 0; at < Math.min(bytes.length, lines * 16); at += 16) {
        const chunk = Array.from(bytes.slice(at, at + 16));
        out.push(`${at.toString(16).padStart(8, "0")}  ${chunk.map((byte) => byte.toString(16).padStart(2, "0")).join(" ").padEnd(47)}  ${chunk.map((byte) => (byte >= 32 && byte < 127 ? String.fromCharCode(byte) : ".")).join("")}`);
    }
    return out.join("\n");
}

// Export (12.2) ---------------------------------------------------------------------------------------------------------

const exportText = (value: Cell | undefined) => (value === null || value === undefined ? "" : typeof value === "object" ? JSON.stringify(value) : String(value));

export function toCsv(columns: PgColumn[], rows: Row[]): string {
    const quote = (value: string) => (/[",\n]/.test(value) ? `"${value.replace(/"/g, '""')}"` : value);
    return [columns.map((column) => column.name).join(","), ...rows.map((row) => columns.map((column) => quote(exportText(row[column.name]))).join(","))].join("\n");
}

export const toJson = (rows: Row[]) => JSON.stringify(rows, null, 2);

/** A Markdown table, as the agent receives it (12.4): a file in a cell is named, never pasted. */
export function toMarkdown(columns: PgColumn[], rows: Row[]): string {
    const cell = (column: PgColumn, value: Cell | undefined) => {
        const file = value === undefined ? null : fileIn(value, column);
        if (file?.base64) return `[${file.format}${file.width ? ` ${file.width}×${file.height}` : ""}, ${file.bytes < 1024 ? `${file.bytes} bytes` : `${Math.round(file.bytes / 1024)} KB`}]`;
        return exportText(value).replace(/\|/g, "\\|").replace(/\n/g, " ");
    };
    return [`| ${columns.map((column) => column.name).join(" | ")} |`, `| ${columns.map(() => "---").join(" | ")} |`, ...rows.map((row) => `| ${columns.map((column) => cell(column, row[column.name])).join(" | ")} |`)].join("\n");
}
