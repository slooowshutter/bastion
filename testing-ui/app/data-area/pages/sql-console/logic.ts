// The language of the SQL console (12.7): the tokens of the editor, the schema of each dialect, the slot under the
// caret, the suggestions of that slot ranked by what the owner really uses, the signature of a function, the underline
// with "Did you mean", the formatter and the column list of `SELECT *`. No React here: the parts draw what this finds.

import { rankItems, type CompletionKind } from "../../kit";
import { consoleHistory, dialects, learnedUse, parquetSchema, pgCommonValues, pgEnums, pgFunctions, pgOtherSchemas, pgTables, warehouseJobs, warehouseTables, type Dialect, type PgColumn, type PgTable, type SqlFunction, type WarehouseField } from "../../data";

export type DialectId = Dialect["id"];
const dialectById = new Map<string, Dialect>(dialects.map((dialect) => [dialect.id, dialect]));
export const getDialect = (id: DialectId): Dialect => dialectById.get(id) ?? dialects[0];

// Tokens -----------------------------------------------------------------------------------------------------------

export type TokenKind = "space" | "comment" | "string" | "quoted" | "number" | "word" | "op" | "punct";
export type Token = { kind: TokenKind; text: string; from: number; to: number; closed: boolean };

const operators = ["->>", "::", "->", "<>", "!=", "<=", ">=", "||", "=>", "=", "<", ">", "+", "-", "*", "/", "%", ":"];

export function tokenize(text: string, dialect: DialectId): Token[] {
    const tokens: Token[] = [];
    const n = text.length;
    let i = 0;
    const push = (kind: TokenKind, from: number, to: number, closed = true) => tokens.push({ kind, text: text.slice(from, to), from, to, closed });
    while (i < n) {
        const c = text[i];
        if (/\s/.test(c)) {
            let j = i + 1;
            while (j < n && /\s/.test(text[j])) j++;
            push("space", i, j);
            i = j;
            continue;
        }
        if (c === "-" && text[i + 1] === "-") {
            let j = text.indexOf("\n", i);
            if (j < 0) j = n;
            push("comment", i, j);
            i = j;
            continue;
        }
        if (c === "/" && text[i + 1] === "*") {
            const end = text.indexOf("*/", i + 2);
            const j = end >= 0 ? end + 2 : n;
            push("comment", i, j, end >= 0);
            i = j;
            continue;
        }
        if (c === "'") {
            let j = i + 1;
            let closed = false;
            while (j < n && text[j] !== "\n") {
                if (text[j] === "'") {
                    if (text[j + 1] === "'") {
                        j += 2;
                        continue;
                    }
                    j++;
                    closed = true;
                    break;
                }
                j++;
            }
            push("string", i, j, closed);
            i = j;
            continue;
        }
        const close = c === '"' ? '"' : c === "`" ? "`" : c === "[" && dialect === "sqlserver" ? "]" : null;
        if (close) {
            let j = i + 1;
            let closed = false;
            while (j < n && text[j] !== "\n") {
                if (text[j] === close) {
                    j++;
                    closed = true;
                    break;
                }
                j++;
            }
            push("quoted", i, j, closed);
            i = j;
            continue;
        }
        if (/[0-9]/.test(c)) {
            let j = i + 1;
            while (j < n && /[0-9.]/.test(text[j]) && !(text[j] === "." && !/[0-9]/.test(text[j + 1] ?? ""))) j++;
            push("number", i, j);
            i = j;
            continue;
        }
        if (/[A-Za-z_À-ɏ]/.test(c)) {
            let j = i + 1;
            while (j < n && /[A-Za-z0-9_$À-ɏ]/.test(text[j])) j++;
            push("word", i, j);
            i = j;
            continue;
        }
        const op = operators.find((item) => text.startsWith(item, i));
        if (op) {
            push("op", i, i + op.length);
            i += op.length;
            continue;
        }
        push("punct", i, i + 1);
        i++;
    }
    return tokens;
}

const significant = (token: Token) => token.kind !== "space" && token.kind !== "comment";
const upper = (token: Token | undefined) => (token && token.kind === "word" ? token.text.toUpperCase() : "");
/** A name without its quotes: `fights`, [fights], "fights" all read fights. */
export function unquote(text: string): string {
    const first = text[0];
    if (first === '"' || first === "`" || first === "[") return text.slice(1, text.endsWith(first === "[" ? "]" : first) && text.length > 1 ? -1 : undefined);
    if (first === "'") return text.slice(1, text.length > 1 && text.endsWith("'") ? -1 : undefined);
    return text;
}

/** Words drawn as keywords. */
export const keywordWords = new Set(
    "SELECT FROM WHERE JOIN LEFT RIGHT INNER OUTER FULL CROSS NATURAL ON USING AND OR NOT IN IS NULL AS GROUP BY ORDER HAVING LIMIT OFFSET DISTINCT UNION ALL EXCEPT INTERSECT INSERT INTO VALUES UPDATE SET DELETE RETURNING WITH RECURSIVE CASE WHEN THEN ELSE END EXISTS BETWEEN LIKE ILIKE ASC DESC NULLS FIRST LAST TRUE FALSE INTERVAL CAST EXPLAIN ANALYZE CONFLICT DO NOTHING LATERAL FILTER OVER PARTITION WINDOW TOP OUTPUT MERGE FETCH NEXT ROWS ONLY QUALIFY PREWHERE FINAL SAMPLE SETTINGS ARRAY STRUCT UNNEST EXCLUDE REPLACE PRAGMA SHOW DESCRIBE SUMMARIZE PIVOT DECLARE CREATE TABLE TEMP VIEW DUPLICATE STRAIGHT_JOIN USE REGEXP GLOB WITHOUT ROWID APPLY NOLOCK BEFORE TOTALS ASOF ANY OPTIMIZE MATERIALIZED".split(" "),
);
/** Words that end a table name: after them no alias can come. */
const clauseStops = new Set("WHERE JOIN LEFT RIGHT INNER OUTER FULL CROSS NATURAL ON USING GROUP ORDER LIMIT OFFSET HAVING UNION EXCEPT INTERSECT SET VALUES RETURNING FINAL PREWHERE SAMPLE QUALIFY WINDOW AS FETCH OUTPUT ARRAY AT BEFORE WITH SETTINGS LATERAL EXCLUDE SELECT FROM ASOF".split(" "));
const isName = (token: Token | undefined) => !!token && (token.kind === "word" || token.kind === "quoted");

// The schema of each dialect ---------------------------------------------------------------------------------------

export type SField = { name: string; type: string; fields?: SField[] };
export type SColumn = {
    name: string;
    type: string;
    nullable: boolean;
    default?: string;
    comment?: string;
    references?: { table: string; column: string };
    pk?: boolean;
    /** The index whose first column it is: a filter on it is fast. */
    index?: string;
    enumName?: string;
    enumLabels?: string[];
    values?: { value: string; share: number }[];
    fields?: SField[];
};
export type STable = {
    key: string;
    name: string;
    written: string;
    schema: string;
    kind: "table" | "view" | "materialized view" | "file";
    comment?: string;
    columns: SColumn[];
    estimate: number;
    bytes: number;
    usedIn: string[];
    uses: number;
    last?: string;
    appReads?: number;
    jobs?: number;
    partitionedBy?: string;
    clusteredBy?: string[];
    pk: string[] | null;
    indexes: { name: string; columns: string[]; method: string }[];
    rls?: boolean;
    /** Tool and system tables: offered only when their schema is typed on purpose (12.7, point 1). */
    hidden?: boolean;
};
export type Schema = { dialect: DialectId; tables: STable[]; schemas: string[]; hiddenSchemas: string[] };

const shortType = (type: string) => type.replace("timestamp with time zone", "timestamptz");

/** A Postgres type, as this dialect would declare it. */
function typeIn(dialect: DialectId, type: string, isEnum: boolean): string {
    const t = shortType(type);
    if (dialect === "postgres") return t;
    const base = isEnum ? "enum" : t.startsWith("numeric") ? "numeric" : t.startsWith("vector") ? "vector" : t;
    const map: Record<string, Record<string, string>> = {
        mysql: { uuid: "CHAR(36)", text: "VARCHAR(255)", integer: "INT", bigint: "BIGINT", numeric: "DECIMAL(9,1)", boolean: "TINYINT(1)", date: "DATE", timestamptz: "DATETIME", jsonb: "JSON", enum: "ENUM", vector: "JSON" },
        sqlite: { uuid: "TEXT", text: "TEXT", integer: "INTEGER", bigint: "INTEGER", numeric: "REAL", boolean: "INTEGER", date: "TEXT", timestamptz: "TEXT", jsonb: "TEXT", enum: "TEXT", vector: "BLOB" },
        sqlserver: { uuid: "UNIQUEIDENTIFIER", text: "NVARCHAR(MAX)", integer: "INT", bigint: "BIGINT", numeric: "DECIMAL(9,1)", boolean: "BIT", date: "DATE", timestamptz: "DATETIMEOFFSET", jsonb: "NVARCHAR(MAX)", enum: "NVARCHAR(20)", vector: "VARBINARY(MAX)" },
        duckdb: { uuid: "UUID", text: "VARCHAR", integer: "INTEGER", bigint: "BIGINT", numeric: "DOUBLE", boolean: "BOOLEAN", date: "DATE", timestamptz: "TIMESTAMPTZ", jsonb: "JSON", enum: "ENUM", vector: "FLOAT[1536]" },
    };
    return map[dialect]?.[base] ?? t;
}

export function writeColumn(dialect: DialectId, name: string): string {
    if (dialect === "mysql") return `\`${name}\``;
    if (dialect === "sqlserver") return `[${name}]`;
    if (dialect === "snowflake") return name.toUpperCase();
    return name;
}
function writeTable(dialect: DialectId, name: string): string {
    if (dialect === "mysql") return `\`${name}\``;
    if (dialect === "sqlserver") return `dbo.[${name}]`;
    return getDialect(dialect).tableName(name);
}

function appTable(dialect: DialectId, table: PgTable): STable {
    const learned = learnedUse.tables[table.name];
    const firstOfIndex = new Map<string, string>();
    for (const index of table.indexes) if (!firstOfIndex.has(index.columns[0])) firstOfIndex.set(index.columns[0], index.name);
    return {
        key: table.name,
        name: table.name,
        written: writeTable(dialect, table.name),
        schema: dialect === "sqlserver" ? "dbo" : dialect === "sqlite" || dialect === "duckdb" ? "main" : dialect === "mysql" ? "fitfight" : "public",
        kind: table.kind,
        comment: table.comment,
        columns: table.columns.map((column: PgColumn) => {
            const enumType = pgEnums.find((item) => item.name === column.type);
            return {
                name: column.name,
                type: typeIn(dialect, column.type, !!enumType),
                nullable: column.nullable,
                default: dialect === "postgres" ? column.default : undefined,
                comment: column.comment,
                references: column.references,
                pk: table.primaryKey?.includes(column.name),
                index: firstOfIndex.get(column.name),
                enumName: enumType?.name,
                enumLabels: enumType?.labels,
                values: pgCommonValues[`${table.name}.${column.name}`],
            };
        }),
        estimate: table.estimate.local,
        bytes: table.bytes.local,
        usedIn: table.usedIn,
        uses: learned?.uses ?? 0,
        last: learned?.last,
        appReads: learnedUse.appReads[table.name],
        pk: table.primaryKey,
        indexes: table.indexes.map((index) => ({ name: index.name, columns: index.columns, method: index.method })),
        rls: table.rls,
    };
}

/** The names of event_name, from the apps' logs, for the value slot of the warehouses. */
export const eventNames = [
    { value: "screen_view", share: 0.46 },
    { value: "sync_completed", share: 0.21 },
    { value: "fight_opened", share: 0.14 },
    { value: "notification_opened", share: 0.08 },
    { value: "app_open", share: 0.07 },
    { value: "fight_started", share: 0.028 },
    { value: "sync_failed", share: 0.012 },
];

function warehouseType(dialect: DialectId, field: WarehouseField): string {
    const repeated = field.mode === "REPEATED";
    if (dialect === "bigquery") {
        const base = field.type === "RECORD" ? "STRUCT" : field.type === "INTEGER" ? "INT64" : field.type === "FLOAT" ? "FLOAT64" : field.type;
        return repeated ? `ARRAY<${base}>` : base;
    }
    if (dialect === "snowflake") {
        if (repeated) return "ARRAY";
        return field.type === "RECORD" ? "OBJECT" : field.type === "STRING" ? "VARCHAR" : field.type === "INTEGER" ? "NUMBER(38,0)" : field.type === "TIMESTAMP" ? "TIMESTAMP_TZ" : field.type === "JSON" ? "VARIANT" : field.type;
    }
    const base = field.type === "STRING" ? "String" : field.type === "INTEGER" ? "Int64" : field.type === "FLOAT" ? "Float64" : field.type === "TIMESTAMP" ? "DateTime64(3)" : field.type === "DATE" ? "Date" : field.type === "JSON" ? "String" : "Tuple";
    return repeated ? `Array(${base})` : field.mode === "NULLABLE" && base === "String" ? "Nullable(String)" : base;
}

const toFields = (fields: WarehouseField[] | undefined): SField[] | undefined => fields?.map((field) => ({ name: field.name, type: field.type === "RECORD" ? "STRUCT" : field.type, fields: toFields(field.fields) }));

/** The events table of Snowflake and ClickHouse: the same events, loaded the way each warehouse is used. */
function eventsColumns(dialect: "snowflake" | "clickhouse"): SColumn[] {
    const events = warehouseTables.find((table) => table.name === "events");
    const device = events?.schema.find((field) => field.name === "device");
    const geo = events?.schema.find((field) => field.name === "geo");
    const params = events?.schema.find((field) => field.name === "params");
    if (dialect === "snowflake")
        return [
            { name: "EVENT_TIMESTAMP", type: "TIMESTAMP_TZ", nullable: false, comment: "When the app logged it, UTC" },
            { name: "EVENT_DATE", type: "DATE", nullable: false, comment: "The day, the clustering key", index: "cluster key" },
            { name: "EVENT_NAME", type: "VARCHAR", nullable: false, values: eventNames },
            { name: "USER_PSEUDO_ID", type: "VARCHAR", nullable: false },
            { name: "USER_ID", type: "VARCHAR", nullable: true, comment: "The profile id, once signed in" },
            { name: "FIGHT_ID", type: "VARCHAR", nullable: true },
            { name: "PAYLOAD", type: "VARIANT", nullable: true, comment: "The device, the place and the params, as the app sent them", fields: toFields([device, geo, params].filter((field): field is WarehouseField => !!field)) },
        ];
    return [
        { name: "event_date", type: "Date", nullable: false, comment: "The partition key", index: "partition key" },
        { name: "event_time", type: "DateTime64(3)", nullable: false, comment: "When the app logged it, UTC", index: "sorting key" },
        { name: "event_name", type: "LowCardinality(String)", nullable: false, values: eventNames, index: "sorting key" },
        { name: "user_pseudo_id", type: "String", nullable: false },
        { name: "user_id", type: "Nullable(String)", nullable: true, comment: "The profile id, once signed in" },
        { name: "fight_id", type: "Nullable(String)", nullable: true },
        { name: "device_os", type: "LowCardinality(String)", nullable: false, values: [{ value: "iOS", share: 0.7 }, { value: "Android", share: 0.3 }] },
        { name: "app_version", type: "LowCardinality(String)", nullable: false },
        { name: "params", type: "Map(String, String)", nullable: false },
    ];
}

function warehouseSchema(dialect: "bigquery" | "snowflake" | "clickhouse"): STable[] {
    return warehouseTables.map((table) => {
        const jobs = warehouseJobs.filter((job) => job.sql.includes(`.${table.name}\``)).length;
        const name = dialect === "snowflake" ? table.name.toUpperCase() : table.name;
        const written =
            dialect === "bigquery" ? `\`fitfight-analytics.${table.dataset}.${table.name}\`` : dialect === "snowflake" ? `FITFIGHT.${table.dataset.toUpperCase()}.${name}` : `${table.dataset}.${table.name}`;
        const columns: SColumn[] =
            table.name === "events" && dialect !== "bigquery"
                ? eventsColumns(dialect)
                : table.schema.map((field) => ({
                      name: dialect === "snowflake" ? field.name.toUpperCase() : field.name,
                      type: warehouseType(dialect, field),
                      nullable: field.mode !== "REQUIRED",
                      comment: field.description,
                      fields: toFields(field.fields),
                      index: table.clusteredBy?.includes(field.name) ? "cluster key" : table.partitionedBy?.includes(`(${field.name})`) ? "partition key" : undefined,
                      values: field.name === "event_name" ? eventNames : undefined,
                  }));
        return {
            key: `${table.dataset}.${table.name}`,
            name,
            written,
            schema: dialect === "snowflake" ? table.dataset.toUpperCase() : table.dataset,
            kind: table.kind,
            comment: table.description,
            columns,
            estimate: table.rows,
            bytes: table.bytes,
            usedIn: [],
            uses: dialect === "bigquery" ? jobs * 1.2 : 0,
            jobs: dialect === "bigquery" ? jobs : undefined,
            partitionedBy: table.partitionedBy,
            clusteredBy: table.clusteredBy,
            pk: null,
            indexes: [],
        };
    });
}

/** DuckDB reads files as tables: the nightly exports, by their path (12.7, point 2). */
function exportFiles(): STable[] {
    const columns: SColumn[] = parquetSchema.map((column) => ({ name: column.name, type: column.type.includes("DATE") ? "DATE" : column.type.includes("TIMESTAMP") ? "TIMESTAMP" : column.type.includes("UTF8") ? "VARCHAR" : column.type === "DOUBLE" ? "DOUBLE" : "INTEGER", nullable: false }));
    return [
        { key: "'exports/2026/11/daily-totals-*.parquet'", name: "'exports/2026/11/daily-totals-*.parquet'", written: "'exports/2026/11/daily-totals-*.parquet'", schema: "fitfight-exports", kind: "file", comment: "The nightly exports of November, one Parquet file a day.", columns, estimate: 14 * 21_900, bytes: 14 * 441_207, usedIn: [], uses: 3, pk: null, indexes: [] },
        { key: "'exports/2026/11/daily-totals-2026-11-14.csv'", name: "'exports/2026/11/daily-totals-2026-11-14.csv'", written: "'exports/2026/11/daily-totals-2026-11-14.csv'", schema: "fitfight-exports", kind: "file", comment: "Yesterday's export, as CSV, with a header row.", columns, estimate: 21_904, bytes: 2_118_402, usedIn: [], uses: 1, pk: null, indexes: [] },
        { key: "'exports/2025/*/activities-*.parquet'", name: "'exports/2025/*/activities-*.parquet'", written: "'exports/2025/*/activities-*.parquet'", schema: "fitfight-exports", kind: "file", comment: "Last year's activities, archived in Glacier: restore them before reading.", columns: [], estimate: 0, bytes: 12 * 650_000_000, usedIn: [], uses: 0, pk: null, indexes: [] },
    ];
}

const schemaCache = new Map<DialectId, Schema>();
export function schemaOf(dialect: DialectId): Schema {
    const cached = schemaCache.get(dialect);
    if (cached) return cached;
    let schema: Schema;
    if (dialect === "bigquery" || dialect === "snowflake" || dialect === "clickhouse") {
        const tables = warehouseSchema(dialect);
        schema = { dialect, tables, schemas: [...new Set(tables.map((table) => table.schema))], hiddenSchemas: dialect === "bigquery" ? ["INFORMATION_SCHEMA"] : dialect === "snowflake" ? ["INFORMATION_SCHEMA"] : ["system", "information_schema"] };
    } else {
        const tables = pgTables.map((table) => appTable(dialect, table));
        if (dialect === "postgres")
            for (const other of pgOtherSchemas)
                for (const [name, rows] of other.tables)
                    tables.push({ key: `${other.name}.${name}`, name, written: `${other.name}.${name}`, schema: other.name, kind: "table", columns: [], estimate: rows, bytes: 0, usedIn: [], uses: 0, pk: null, indexes: [], hidden: true });
        if (dialect === "duckdb") tables.push(...exportFiles());
        const hiddenSchemas = dialect === "postgres" ? ["pg_catalog", "information_schema", "supabase_migrations"] : dialect === "mysql" ? ["mysql", "information_schema", "sys"] : dialect === "sqlserver" ? ["sys", "INFORMATION_SCHEMA"] : [];
        schema = { dialect, tables, schemas: dialect === "postgres" ? ["public", ...pgOtherSchemas.map((item) => item.name).filter((name) => name !== "supabase_migrations")] : [], hiddenSchemas };
    }
    schemaCache.set(dialect, schema);
    return schema;
}

/** The table a written name points to: `fights`, dbo.[fights], `fitfight-analytics.product.events`, FITFIGHT.PRODUCT.EVENTS. */
export function resolveTable(schema: Schema, written: string[]): STable | null {
    if (written.length === 1 && written[0].startsWith("'")) return schema.tables.find((table) => table.key === written[0] || (table.kind === "file" && globMatch(table.key, written[0]))) ?? null;
    const parts = written.flatMap((part) => unquote(part).split(".")).map((part) => part.toLowerCase());
    while (parts.length > 1 && ["fitfight-analytics", "fitfight", "public", "dbo", "main"].includes(parts[0])) parts.shift();
    const key = parts.join(".");
    return schema.tables.find((table) => table.key.toLowerCase() === key) ?? (parts.length === 1 ? schema.tables.find((table) => !table.hidden && table.name.toLowerCase() === key) ?? null : null);
}
function globMatch(pattern: string, path: string): boolean {
    const strip = (text: string) => text.replace(/^'|'$/g, "");
    const expression = new RegExp(`^${strip(pattern).replace(/[.+?^${}()|[\]\\]/g, "\\$&").replace(/\*/g, "[^/]*")}$`);
    return expression.test(strip(path)) || strip(path) === strip(pattern);
}

// Statements and the tables of a query ----------------------------------------------------------------------------

export type Range = { from: number; to: number };

/** Statements end with `;`. The range of a statement includes its `;`. */
export function statementRanges(tokens: Token[], length: number): Range[] {
    const out: Range[] = [];
    let start = 0;
    for (const token of tokens)
        if (token.kind === "punct" && token.text === ";") {
            out.push({ from: start, to: token.to });
            start = token.to;
        }
    out.push({ from: start, to: length });
    return out;
}

/** The statement the caret is writing in: after a `;`, the next one. */
export function editingStatement(tokens: Token[], length: number, caret: number): Range {
    const list = statementRanges(tokens, length);
    return list.find((range) => caret >= range.from && caret < range.to) ?? list[list.length - 1];
}

/** The statement cmd-Return runs: the one under the caret, or the one just before it when the caret sits after its `;`. */
export function runnableStatement(text: string, tokens: Token[], caret: number): Range | null {
    const list = statementRanges(tokens, text.length).filter((range) => tokens.some((token) => token.from >= range.from && token.to <= range.to && significant(token) && token.text !== ";"));
    if (!list.length) return null;
    const inside = list.find((range) => caret >= range.from && caret <= range.to);
    if (inside) return trimRange(text, inside);
    const before = [...list].reverse().find((range) => range.to <= caret);
    return trimRange(text, before ?? list[0]);
}
function trimRange(text: string, range: Range): Range {
    let { from, to } = range;
    while (from < to && /\s/.test(text[from])) from++;
    while (to > from && /[\s;]/.test(text[to - 1])) to--;
    return { from, to };
}

export type Ref = { table: STable | null; written: string; parts: string[]; alias: string | null; qualifier: string; from: number; to: number; join: boolean; hasOn: boolean };

/** The tables of a statement, with their aliases: `FROM fights f JOIN fight_members fm`. */
export function refsOf(sig: Token[], schema: Schema): Ref[] {
    const refs: Ref[] = [];
    let depth = 0;
    let inFrom = false;
    for (let i = 0; i < sig.length; i++) {
        const token = sig[i];
        if (token.text === "(") depth++;
        else if (token.text === ")") depth = Math.max(0, depth - 1);
        if (depth > 0) continue;
        const word = upper(token);
        if (word === "FROM") inFrom = true;
        else if (word && clauseStops.has(word) && word !== "AS" && word !== "JOIN") inFrom = false;
        const expects = word === "FROM" || word === "JOIN" || word === "UPDATE" || word === "INTO" || word === "TABLE" || (token.text === "," && inFrom);
        if (!expects) continue;
        const first = sig[i + 1];
        const fileName = first?.kind === "string" && schema.dialect === "duckdb";
        if (!first || !(isName(first) || fileName) || (first.kind === "word" && (clauseStops.has(upper(first)) || keywordWords.has(upper(first))))) continue;
        const parts = [first];
        let j = i + 2;
        while (sig[j]?.text === "." && isName(sig[j + 1])) {
            parts.push(sig[j + 1]);
            j += 2;
        }
        if (upper(sig[j]) === "AS") j++;
        let alias: string | null = null;
        if (sig[j]?.kind === "word" && !clauseStops.has(upper(sig[j])) && !keywordWords.has(upper(sig[j]))) {
            alias = sig[j].text;
            j++;
        }
        const last = parts[parts.length - 1];
        const table = resolveTable(schema, parts.map((part) => part.text));
        refs.push({
            table,
            written: parts.map((part) => part.text).join("."),
            parts: parts.map((part) => part.text),
            alias,
            qualifier: alias ?? (table ? table.name : unquote(last.text).split(".").pop() ?? last.text),
            from: first.from,
            to: last.to,
            join: word === "JOIN",
            hasOn: upper(sig[j]) === "ON" || upper(sig[j]) === "USING",
        });
        i = j - 1;
    }
    return refs;
}

// Suggestions ----------------------------------------------------------------------------------------------------

export type Info =
    | { kind: "table"; table: STable }
    | { kind: "column"; table: STable; column: SColumn }
    | { kind: "function"; fn: SqlFunction; project: boolean }
    | { kind: "value"; table: STable | null; column: SColumn | null; value: string; share?: number }
    | { kind: "join"; table: STable; child: string; parent: string; condition: string }
    | { kind: "keyword"; text: string; doc: string }
    | { kind: "field"; path: string; type: string; column: string }
    | { kind: "star"; columns: string[]; table: string };

export type Suggestion = {
    id: string;
    kind: CompletionKind;
    label: string;
    insert: string;
    /** How far the caret goes back after the insert: inside `count()`. */
    back?: number;
    fact?: string;
    indexed?: boolean;
    why?: string;
    info?: Info;
    weight: number;
};

export type SlotKind = "start" | "table" | "join" | "member" | "columns" | "args" | "value" | "next" | "path" | "star" | "none";
export type Slot = { kind: SlotKind; title: string };

/** What the owner picked last for the same letters, and the picks of this session (12.7, point 4). */
export type Learned = { lastPick: Record<string, string>; picks: Record<string, number> };
export const initialLearned = (): Learned => ({ lastPick: { ...learnedUse.lastPick }, picks: {} });

const plural = (n: number, one: string, many = `${one}s`) => `${n.toLocaleString("en-US")} ${n === 1 ? one : many}`;
/** A file of the project by its name, with its folder when the name alone says little: standings/route.ts. */
const baseName = (path: string) => {
    const parts = path.split("/");
    const name = parts.pop() ?? path;
    return /^(route|page|index|layout)\./.test(name) ? `${parts.pop()}/${name}` : name;
};
const clamp = (value: number, low: number, high: number) => Math.max(low, Math.min(high, value));
const compactRows = (n: number) => (n >= 1e9 ? `${(n / 1e9).toFixed(1).replace(/\.0$/, "")} B rows` : n >= 1e6 ? `${(n / 1e6).toFixed(1).replace(/\.0$/, "")} M rows` : plural(n, "row"));

function tableWhy(table: STable): string {
    if (table.jobs !== undefined) return table.jobs ? `In ${table.jobs} of your last ${warehouseJobs.length} jobs` : "Not in your recent jobs";
    if (table.kind === "file") return table.uses ? "You read these files last week" : "Archived: a read restores them first";
    if (table.uses >= 10) return `In your queries often, last used ${table.last}`;
    if (table.uses >= 1) return `In your queries now and then, last used ${table.last}`;
    if (table.usedIn.length) return table.usedIn.length === 1 ? `Named in the code, in ${baseName(table.usedIn[0])}` : `Named in ${table.usedIn.length} files, like ${baseName(table.usedIn[0])}`;
    if (table.hidden) return `Shown because you typed ${table.schema}.`;
    return "No code of the project names it";
}
function tableWeight(table: STable): number {
    if (table.kind === "file") return table.estimate ? 6 + table.uses / 3 : 2;
    const code = table.usedIn.length ? Math.min(table.usedIn.length * 0.4, 1.2) : table.jobs !== undefined ? 0 : -1.5;
    const reads = table.appReads ? Math.log10(table.appReads) / 6 : 0;
    // Nine at most: a name that only contains the letters never passes one that starts with them.
    return clamp(0.5 + table.uses / 8 + code + reads - (table.kind === "view" || table.kind === "materialized view" ? 0.3 : 0), 0, 9);
}
const tableFact = (table: STable) => (table.kind === "file" ? (table.key.endsWith(".csv'") ? "CSV" : table.estimate ? "Parquet" : "Parquet, archived") : table.kind === "view" ? "view" : table.kind === "materialized view" ? `${compactRows(table.estimate)}, cached` : compactRows(table.estimate));
const tableKind = (table: STable): CompletionKind => (table.kind === "view" || table.kind === "materialized view" ? "view" : "table");

function columnUses(table: STable, column: SColumn): number {
    return learnedUse.columns[`${table.key}.${column.name}`] ?? 0;
}

const keywordDocs: Record<string, string> = {
    SELECT: "Reads rows.",
    WITH: "Names a query to use below it.",
    UPDATE: "Changes rows. Without a WHERE, every row.",
    "INSERT INTO": "Adds rows.",
    "DELETE FROM": "Removes rows. Without a WHERE, every row.",
    "EXPLAIN ANALYZE": "Runs the query and shows the plan Postgres chose, with the real times.",
    FROM: "The table the rows come from.",
    WHERE: "Keeps the rows where the condition is true.",
    JOIN: "Adds the rows of another table that match.",
    "LEFT JOIN": "Adds the rows of another table, and keeps the rows with no match.",
    ON: "The condition that matches the rows of a join.",
    "GROUP BY": "One row for each value, for counts and sums.",
    "ORDER BY": "Sorts the rows.",
    LIMIT: "Keeps the first rows only.",
    OFFSET: "Skips the first rows.",
    HAVING: "Keeps the groups where the condition is true.",
    AND: "Both conditions must be true.",
    OR: "One of the conditions is enough.",
    AS: "Names a column or a table.",
    ASC: "Smallest first.",
    DESC: "Largest first.",
    "NULLS LAST": "Puts the empty values at the end.",
    RETURNING: "Gives back the rows a write changed.",
    ILIKE: "Like LIKE, without caring about capitals.",
    "ON CONFLICT": "What to do when the row is already there.",
    "DISTINCT ON": "The first row of each value.",
    FILTER: "Counts or sums only the rows of a condition.",
    TOP: "The first rows, instead of LIMIT.",
    "FETCH NEXT": "The next rows, after OFFSET.",
    QUALIFY: "Filters on a window function.",
    FINAL: "Merges the rows of a ReplacingMergeTree before reading.",
    PREWHERE: "Reads that column first, then the rest of the rows that pass.",
    "ARRAY JOIN": "One row for each element of an array.",
    "LIMIT BY": "The first rows of each group.",
    SAMPLE: "Reads a share of the table.",
    "GROUP BY ALL": "Groups by every column that is not an aggregate.",
    "ORDER BY ALL": "Sorts by every column, left to right.",
    EXCLUDE: "Every column but these.",
    "WITH TOTALS": "Adds a row with the totals.",
    PRAGMA: "Reads or sets a setting of the database.",
    SHOW: "Lists tables, columns or settings.",
    MERGE: "Inserts, updates or deletes in one statement.",
    "MERGE INTO": "Inserts, updates or deletes in one statement.",
    DECLARE: "Names a variable of the script.",
    "CREATE TEMP TABLE": "A table that lives for this session.",
    SUMMARIZE: "The statistics of every column of a table.",
    DESCRIBE: "The columns of a table and their types.",
    PIVOT: "Turns values into columns.",
    "OPTIMIZE TABLE": "Merges the parts of a table now.",
    "LATERAL FLATTEN": "A VARIANT array as rows.",
    "IS NULL": "The value is empty.",
    "IS NOT NULL": "The value is there.",
    "IN (": "One of a list of values.",
    "=": "Equal to a value.",
    BETWEEN: "From one value to another, both included.",
    LIKE: "Matches a pattern: % for any letters.",
    "->>": "A field of the JSON, as text.",
    "->": "A field of the JSON, as JSON.",
    "::date": "The day of a time.",
    "*": "Every row, or every column.",
    DISTINCT: "Each row once.",
    "USE INDEX": "Asks MySQL to use this index.",
    "STRAIGHT_JOIN": "Joins in the written order.",
    REGEXP: "Matches a regular expression.",
    GLOB: "Matches a pattern with * and ?, with capitals.",
    "CROSS APPLY": "Runs a table function for each row.",
    OUTPUT: "Gives back the rows a write changed.",
    "WITH (NOLOCK)": "Reads without waiting for locks, and may read rows not saved yet.",
    "USING SAMPLE": "Reads a share of the rows.",
    "ASOF JOIN": "Joins each row to the closest earlier row.",
    SETTINGS: "Settings for this query only.",
    UNNEST: "An array as rows.",
    WINDOW: "Names a window for window functions.",
    _PARTITIONDATE: "The day of the partition: a filter on it is free.",
};

function keyword(text: string, weight: number, kind: CompletionKind = "keyword", insert?: string): Suggestion {
    return { id: `kw:${text}`, kind, label: text, insert: insert ?? `${text} `, weight, info: keywordDocs[text] ? { kind: "keyword", text, doc: keywordDocs[text] } : undefined };
}

/** The dialect's own additions, each in the slot where it can come (12.7, point 2). */
function extrasFor(dialect: Dialect, place: "start" | "after-select" | "after-star" | "after-table" | "after-column" | "after-where" | "value-date" | "table"): Suggestion[] {
    const fits: Record<typeof place, RegExp> = {
        start: /^(PRAGMA|FROM ')/,
        "after-select": /^SELECT TOP/,
        "after-star": /^SELECT \* EXCLUDE/,
        "after-table": /^(FINAL|PREWHERE|AT\(|WHERE DATE|UNNEST)/,
        "after-column": /^(::|->>)/,
        "after-where": /^(LIMIT \d|QUALIFY|GROUP BY ALL|SETTINGS|RETURNING|ON CONFLICT|ON DUPLICATE|OUTPUT)/,
        "value-date": /^date\(/,
        table: /^(FROM '|UNNEST)/,
    };
    return dialect.extras
        .filter((extra) => fits[place].test(extra.text))
        .map((extra, index) => {
            let text = extra.text;
            if (place === "after-select") text = text.replace(/^SELECT /, "");
            if (place === "after-star") text = text.replace(/^SELECT \* /, "");
            if (place === "table") text = text.replace(/^FROM /, "");
            return { id: `extra:${extra.text}`, kind: "snippet" as CompletionKind, label: text, insert: `${text}${place === "after-column" ? "" : " "}`, weight: 6 - index * 0.1, fact: undefined, why: `A habit of ${dialect.name}`, info: { kind: "keyword" as const, text, doc: extra.doc } };
        });
}

/** The functions this connection has: the dialect's own and, in Postgres, the project's from pg_proc. */
export function functionsOf(dialect: DialectId): { fn: SqlFunction; project: boolean }[] {
    const own = getDialect(dialect).functions.map((fn) => ({ fn, project: fn.doc.startsWith("This project's") }));
    if (dialect !== "postgres") return own;
    const names = new Set(own.map((item) => item.fn.name));
    return [...own, ...pgFunctions.filter((fn) => fn.returns !== "trigger" && !names.has(fn.name)).map((fn) => ({ fn: { name: fn.name, args: fn.args, returns: fn.returns, doc: fn.doc }, project: true }))];
}
function functionSuggestion(item: { fn: SqlFunction; project: boolean }, group: number): Suggestion {
    const uses = learnedUse.functions[item.fn.name] ?? 0;
    const args = splitArgs(item.fn.args);
    return {
        id: `fn:${item.fn.name}`,
        kind: "function",
        label: item.fn.name,
        insert: `${item.fn.name}()`,
        back: args.length ? 1 : 0,
        fact: args.length > 2 ? `${args[0]}, ...` : `(${args.join(", ")})`,
        weight: group + clamp(Math.min(uses / 5, 6) + (item.project ? 0.5 : 0), 0, 7.5),
        why: uses >= 10 ? "In your queries often" : uses >= 1 ? "In your queries now and then" : item.project ? "A function of this project, read from pg_proc" : undefined,
        info: { kind: "function", fn: item.fn, project: item.project },
    };
}

function tableSuggestion(table: STable): Suggestion {
    return { id: `t:${table.key}`, kind: tableKind(table), label: table.name, insert: `${table.written} `, weight: tableWeight(table), fact: table.partitionedBy ? `${compactRows(table.estimate)}, by day` : tableFact(table), why: tableWhy(table), info: { kind: "table", table } };
}

function aliasFor(table: STable, taken: Set<string>): string {
    const words = table.name.toLowerCase().split("_").filter(Boolean);
    let alias = words.length > 1 ? words.map((word) => word[0]).join("") : words[0]?.[0] ?? "t";
    if (table.name.toLowerCase() === "strava_athletes") alias = "sat";
    let candidate = alias;
    for (let n = 2; taken.has(candidate.toLowerCase()); n++) candidate = `${alias}${n}`;
    return candidate;
}

// The slot under the caret ----------------------------------------------------------------------------------------

export type Analysis = {
    slot: Slot;
    /** The letters typed before the caret, for the match. */
    typed: string;
    /** What a pick replaces. */
    from: number;
    to: number;
    items: Suggestion[];
    refs: Ref[];
    /** The menu opens by itself after a space in this slot. */
    eager: boolean;
};

type Clause = "select" | "from" | "where" | "on" | "group" | "order" | "having" | "limit" | "set" | "values" | "returning" | "";
function clauseOf(word: string, previous: string): Clause | null {
    if (word === "SELECT" || word === "DISTINCT" || word === "TOP") return "select";
    if (word === "FROM" || word === "JOIN" || word === "UPDATE" || word === "INTO") return "from";
    if (word === "WHERE" || word === "PREWHERE" || word === "QUALIFY") return "where";
    if (word === "ON") return "on";
    if (word === "HAVING") return "having";
    if (word === "BY") return previous === "GROUP" ? "group" : previous === "ORDER" ? "order" : null;
    if (word === "LIMIT" || word === "OFFSET") return "limit";
    if (word === "SET") return "set";
    if (word === "VALUES") return "values";
    if (word === "RETURNING" || word === "OUTPUT") return "returning";
    return null;
}

const comparison = new Set(["=", "<>", "!=", "<", ">", "<=", ">="]);

/** The column a token chain before `index` names: `f.status`, `status`. */
function columnBefore(sig: Token[], index: number, refs: Ref[]): { table: STable; column: SColumn } | null {
    const last = sig[index];
    if (!last || !isName(last)) return null;
    const name = unquote(last.text).toLowerCase();
    const qualifier = sig[index - 1]?.text === "." && isName(sig[index - 2]) ? unquote(sig[index - 2].text).toLowerCase() : null;
    const scope = qualifier ? refs.filter((ref) => ref.qualifier.toLowerCase() === qualifier || ref.table?.name.toLowerCase() === qualifier) : refs;
    for (const ref of scope) {
        const column = ref.table?.columns.find((item) => item.name.toLowerCase() === name);
        if (ref.table && column) return { table: ref.table, column };
    }
    return null;
}

export function analyze(text: string, caret: number, dialect: DialectId, learned: Learned): Analysis {
    const tokens = tokenize(text, dialect);
    const schema = schemaOf(dialect);
    const d = getDialect(dialect);
    const range = editingStatement(tokens, text.length, caret);
    const inStatement = tokens.filter((token) => token.from >= range.from && token.to <= range.to);
    const sig = inStatement.filter(significant);
    const refs = refsOf(sig, schema);
    const none = (from = caret): Analysis => ({ slot: { kind: "none", title: "" }, typed: "", from, to: caret, items: [], refs, eager: false });

    // The token the caret is in or right after.
    const at = inStatement.find((token) => token.from < caret && caret <= token.to);
    if (at?.kind === "comment") return none();
    if (at?.kind === "string" && at.closed && caret === at.to) return none();
    if (at?.kind === "number") return none();
    let typed = "";
    let from = caret;
    let atToken: Token | null = null;
    if (at && (at.kind === "word" || at.kind === "quoted" || at.kind === "string")) {
        atToken = at;
        typed = text.slice(at.from, caret);
        from = at.from;
    }
    const before = sig.filter((token) => token.to <= from && token !== atToken);
    const prev = before[before.length - 1];
    const prevIndex = before.length - 1;
    const prevWord = upper(prev);
    const bare = typed.replace(/^[`"[]/, "");
    const result = (kind: SlotKind, title: string, items: Suggestion[], eager = false, match = bare): Analysis => ({ slot: { kind, title }, typed: match, from, to: caret, items, refs, eager });

    // The clause at the top level, and the innermost open parenthesis.
    let clause: Clause = "";
    let lastWord = "";
    const stack: { index: number; clause: Clause }[] = [];
    for (let i = 0; i < before.length; i++) {
        const token = before[i];
        if (token.text === "(") stack.push({ index: i, clause });
        else if (token.text === ")") {
            const open = stack.pop();
            if (open) clause = open.clause;
        } else if (token.kind === "word") {
            const next = clauseOf(upper(token), lastWord);
            if (next && stack.length === 0) clause = next;
            lastWord = upper(token);
        }
    }
    const open = stack[stack.length - 1];

    // Inside a string: only a value, or a file in DuckDB.
    if (atToken?.kind === "string") {
        const valuePlace = prev && (comparison.has(prev.text) || ["LIKE", "ILIKE"].includes(prevWord) || ((prev.text === "(" || prev.text === ",") && open && upper(before[open.index - 1]) === "IN"));
        const filePlace = dialect === "duckdb" && ["FROM", "JOIN"].includes(prevWord);
        if (!valuePlace && !filePlace) return none();
    }

    // BigQuery: a path inside backticks, one part at a time.
    if (atToken?.kind === "quoted" && atToken.text.startsWith("`") && dialect === "bigquery") {
        const inside = text.slice(atToken.from + 1, caret);
        const parts = inside.split(".");
        const last = parts.pop() ?? "";
        from = atToken.from + 1 + inside.length - last.length;
        // A closed path is replaced up to its closing backtick, so the caret lands after it.
        const to = atToken.closed ? atToken.to : caret;
        let items: Suggestion[];
        if (parts.length === 0) items = [{ id: "project", kind: "keyword", label: "fitfight-analytics", insert: "fitfight-analytics.", weight: 5, fact: "project", info: { kind: "keyword", text: "fitfight-analytics", doc: "The project of this connection, from GOOGLE_APPLICATION_CREDENTIALS." } }];
        else if (parts.length === 1)
            items = schema.schemas.map((name) => ({ id: `ds:${name}`, kind: "keyword" as CompletionKind, label: name, insert: `${name}.`, weight: name === "product" ? 6 : 3, fact: "dataset", info: { kind: "keyword" as const, text: name, doc: `${plural(schema.tables.filter((table) => table.schema === name).length, "table")} in the dataset ${name}.` } }));
        else items = schema.tables.filter((table) => table.schema === parts[1]).map((table) => ({ ...tableSuggestion(table), insert: `${table.name}\` ` }));
        return { slot: { kind: "table", title: parts.length < 2 ? "A dataset of the project" : `A table of ${parts[1]}` }, typed: last, from, to: parts.length < 2 ? caret : to, items, refs, eager: true };
    }

    // Snowflake: a path inside a VARIANT, after `:`.
    if (prev?.text === ":" && dialect === "snowflake") {
        const chain: string[] = [];
        let k = prevIndex;
        while (k > 0 && before[k].text === ":" && isName(before[k - 1])) {
            chain.unshift(unquote(before[k - 1].text));
            k -= 2;
        }
        const root = chain.shift() ?? "";
        const owner = refs.flatMap((ref) => (ref.table ? ref.table.columns.map((column) => ({ table: ref.table as STable, column })) : [])).find((item) => item.column.name.toLowerCase() === root.toLowerCase());
        let fields = owner?.column.fields ?? [];
        for (const part of chain) fields = fields.find((field) => field.name.toLowerCase() === part.toLowerCase())?.fields ?? [];
        const items = fields.map((field, index) => ({
            id: `path:${field.name}`,
            kind: "field" as CompletionKind,
            label: field.name,
            insert: field.fields ? `${field.name}:` : `${field.name}::string `,
            weight: 5 - index * 0.2,
            fact: field.fields ? "object" : field.type === "REPEATED" ? "array" : field.type.toLowerCase(),
            why: index === 0 && !chain.length ? "Read from a sample of 1,000 rows of the VARIANT" : undefined,
            info: { kind: "field" as const, path: [root, ...chain, field.name].join(":"), type: field.type, column: owner ? `${owner.table.name}.${owner.column.name}` : root },
        }));
        return result("path", `A path inside ${root}`, items, true);
    }

    // After a dot: the columns of that table, a schema's tables, the fields of a STRUCT.
    if (prev?.text === "." && isName(before[prevIndex - 1])) {
        const chain: string[] = [];
        let k = prevIndex;
        while (k > 0 && before[k].text === "." && isName(before[k - 1])) {
            chain.unshift(unquote(before[k - 1].text));
            k -= 2;
        }
        const qualifier = chain[0].toLowerCase();
        const ref = refs.find((item) => item.qualifier.toLowerCase() === qualifier) ?? refs.find((item) => item.table?.name.toLowerCase() === qualifier);
        const where = clause === "where" || clause === "on" || clause === "having";
        if (ref?.table && chain.length === 1) {
            const table = ref.table;
            return result("member", `A column of ${table.name}`, table.columns.map((column) => columnSuggestion(dialect, table, column, null, false, where)), true);
        }
        if (ref?.table && chain.length > 1) {
            const table = ref.table;
            let fields = table.columns.find((column) => column.name.toLowerCase() === chain[1].toLowerCase())?.fields ?? [];
            for (const part of chain.slice(2)) fields = fields.find((field) => field.name.toLowerCase() === part.toLowerCase())?.fields ?? [];
            const items = fields.map((field, index) => ({ id: `field:${field.name}`, kind: "field" as CompletionKind, label: field.name, insert: field.name, weight: 5 - index * 0.2, fact: field.type.toLowerCase(), info: { kind: "field" as const, path: [...chain.slice(1), field.name].join("."), type: field.type, column: `${table.name}.${chain[1]}` } }));
            return result("member", `A field of ${chain.slice(1).join(".")}`, items, true);
        }
        const schemaName = [...schema.schemas, ...schema.hiddenSchemas].find((name) => name.toLowerCase() === qualifier);
        if (schemaName && chain.length === 1) return result("member", `A table of ${schemaName}`, schema.tables.filter((table) => table.schema.toLowerCase() === qualifier).map(tableSuggestion), true);
        return none(from);
    }

    // At the start of a statement: the few starts the owner uses.
    if (!prev) {
        if (typed && !/^[A-Za-z]/.test(typed)) return none();
        const counts = new Map<string, number>();
        if (dialect === "postgres") for (const entry of consoleHistory) for (const start of d.starts) if (entry.sql.toUpperCase().startsWith(start)) counts.set(start, (counts.get(start) ?? 0) + 1);
        const items = d.starts.map((start, index) => {
            const used = counts.get(start) ?? 0;
            return { ...keyword(start, clamp(used / 2, 0, 5) + (d.starts.length - index) / d.starts.length), why: used >= 3 ? "You start most of your queries with it" : used ? "In your history" : undefined };
        });
        return result("start", "The start of a statement", [...items, ...extrasFor(d, "start")]);
    }

    const columnItems = (clauseName: Clause): Suggestion[] => {
        const where = clauseName === "where" || clauseName === "on" || clauseName === "having";
        const counts = new Map<string, number>();
        for (const ref of refs) for (const column of ref.table?.columns ?? []) counts.set(column.name, (counts.get(column.name) ?? 0) + 1);
        const items: Suggestion[] = [];
        for (const ref of refs) {
            if (!ref.table) continue;
            for (const column of ref.table.columns) items.push(columnSuggestion(dialect, ref.table, column, refs.length > 1 ? ref.qualifier : null, (counts.get(column.name) ?? 0) > 1, where));
        }
        const functions = clauseName === "group" || clauseName === "order" ? [] : functionsOf(dialect).map((item) => functionSuggestion(item, -8));
        return [...items, ...functions];
    };

    // Inside the parentheses of IN, EXCLUDE or a function.
    if (open && (prev.text === "(" || prev.text === ",")) {
        const opener = before[open.index - 1];
        const openerWord = upper(opener);
        if (openerWord === "IN") {
            const target = columnBefore(before, open.index - 2, refs);
            return result("value", target ? `A value of ${target.table.name}.${target.column.name}` : "A value", valueItems(dialect, target?.table ?? null, target?.column ?? null, learned, before), true, typed);
        }
        if (openerWord === "EXCLUDE") return result("columns", "Columns to leave out", columnItems("select").filter((item) => item.kind === "column"), true);
        if (opener && opener.kind === "word" && !keywordWords.has(openerWord)) {
            const fn = functionsOf(dialect).find((item) => item.fn.name.toLowerCase() === opener.text.toLowerCase());
            if (fn) {
                const inside = before.slice(open.index + 1);
                const argIndex = inside.filter((token, i) => token.text === "," && depthAt(inside, i) === 0).length;
                return result("args", `The ${ordinal(argIndex)} argument of ${fn.fn.name}`, argItems(fn.fn, argIndex, columnItems(open.clause || "select")), prev.text === "(");
            }
        }
    }

    // A comparison: values.
    if (comparison.has(prev.text) || prevWord === "LIKE" || prevWord === "ILIKE") {
        const target = columnBefore(before, prevIndex - 1, refs);
        if (!target) return none(from);
        return result("value", `A value of ${target.table.name}.${target.column.name}`, valueItems(dialect, target.table, target.column, learned, before), true, typed);
    }

    // After a keyword.
    const valueWords = new Set(["NULL", "TRUE", "FALSE", "END", "ASC", "DESC", "FINAL", "ALL", "LAST", "FIRST", "TOTALS"]);
    if (prev.kind === "word" && keywordWords.has(prevWord) && !valueWords.has(prevWord)) {
        if (prevWord === "FROM" || prevWord === "UPDATE" || prevWord === "INTO" || prevWord === "TABLE") return result("table", `A table, after ${prevWord}`, tableItems(dialect, schema, refs), true);
        if (prevWord === "JOIN") return result("join", "A table to join", joinItems(dialect, schema, refs), true);
        if (prevWord === "SELECT" && dialect === "sqlserver") return result("columns", "Columns, after SELECT", [...extrasFor(d, "after-select"), ...columnItems("select")]);
        if (["SELECT", "DISTINCT", "WHERE", "AND", "OR", "ON", "BY", "HAVING", "NOT", "WHEN", "THEN", "ELSE", "PREWHERE", "QUALIFY", "SET", "RETURNING", "CASE"].includes(prevWord)) {
            const name: Clause = prevWord === "ON" ? "on" : clause;
            const title = name === "where" ? "A condition, in WHERE" : name === "on" ? "The condition of the join" : name === "group" ? "Columns to group by" : name === "order" ? "Columns to sort by" : name === "having" ? "A condition on the groups" : name === "set" ? "A column to change" : "Columns, after SELECT";
            let items = columnItems(name);
            if (name === "on") {
                // The two columns of the foreign key of the last join come first.
                const last = refs.filter((ref) => ref.join).pop();
                items = items.map((item) => (item.info?.kind === "column" && last?.table && (item.info.table === last.table || item.info.column.references?.table === last.table.name) ? { ...item, weight: item.weight + 2 } : item));
            }
            if (refs.length === 0 && name === "select") items = [keyword("*", 6, "keyword", "* "), ...items];
            return result("columns", title, items, name === "where" || name === "on");
        }
        if (prevWord === "IS") return result("next", "After IS", [keyword("NULL", 5), keyword("NOT NULL", 4)]);
        if (prevWord === "GROUP" || prevWord === "ORDER") return result("next", `After ${prevWord}`, [keyword("BY", 5)]);
        if (["LEFT", "RIGHT", "INNER", "FULL", "CROSS"].includes(prevWord)) return result("next", `After ${prevWord}`, [keyword("JOIN", 5)]);
        return none(from);
    }

    // Right after `*` in a select list: write the columns (12.7, point 6).
    const starPlace = ["SELECT", "DISTINCT"].includes(upper(before[prevIndex - 1])) || before[prevIndex - 1]?.text === "," || before[prevIndex - 1]?.text === ".";
    if (prev.text === "*" && prev.to === caret && !typed && clause === "select" && stack.length === 0 && starPlace) {
        const qualifier = before[prevIndex - 1]?.text === "." ? unquote(before[prevIndex - 2]?.text ?? "").toLowerCase() : null;
        const targets = refs.filter((ref) => ref.table && ref.table.columns.length && (!qualifier || ref.qualifier.toLowerCase() === qualifier));
        if (!targets.length) return none(from);
        const many = refs.length > 1;
        const columns = targets.flatMap((ref) => (ref.table?.columns ?? []).map((column) => `${many || qualifier ? `${ref.qualifier}.` : ""}${writeColumn(dialect, column.name)}`));
        const starFrom = qualifier ? before[prevIndex - 2].from : prev.from;
        const label = targets.length === 1 ? `The ${columns.length} columns of ${targets[0].table?.name}` : `The ${columns.length} columns of ${targets.map((ref) => ref.qualifier).join(" and ")}`;
        const items: Suggestion[] = [{ id: "star", kind: "snippet", label, insert: columns.join(", "), weight: 8, why: "Writes the column list in place of the star", info: { kind: "star", columns, table: targets.map((ref) => ref.table?.name).join(", ") } }];
        if (dialect === "duckdb") items.push(...extrasFor(d, "after-star").map((item) => ({ ...item, insert: `* ${item.insert}`, label: `* ${item.label}` })));
        return { slot: { kind: "star", title: "The star of SELECT" }, typed: "", from: starFrom, to: caret, items, refs, eager: true };
    }

    // After a name, a value or a closing parenthesis: the words that can come next.
    if (isName(prev) || prev.kind === "number" || prev.kind === "string" || prev.text === ")" || prev.text === "*") {
        const has = (word: string) => d.keywords.includes(word) || d.starts.includes(word);
        const lastRef = refs.filter((ref) => ref.to <= prev.to).pop();
        const refStart = lastRef ? before.findIndex((token) => token.from === lastRef.from) : -1;
        const afterTable = !!lastRef && refStart >= 0 && before.slice(refStart).every((token) => isName(token) || token.kind === "string" || token.text === "." || upper(token) === "AS") && clause === "from";
        let items: Suggestion[] = [];
        let title = "What can come next";
        if (afterTable && lastRef) {
            title = "After the table";
            if (lastRef.join && !lastRef.hasOn) items.push(keyword("ON", 9));
            const words = ["FINAL", "PREWHERE", "JOIN", "LEFT JOIN", "ARRAY JOIN", "WHERE", "GROUP BY", "ORDER BY", "LIMIT", "SAMPLE", "WITH (NOLOCK)", "USING SAMPLE", "ASOF JOIN", "LATERAL FLATTEN"].filter((word) => has(word) || word === "JOIN" || word === "WHERE" || (word === "GROUP BY" && dialect !== "duckdb") || (word === "ORDER BY" && dialect !== "duckdb"));
            items.push(...words.map((word, index) => keyword(word, 7 - index * 0.25)));
            if (dialect === "duckdb") items.push(keyword("GROUP BY ALL", 3.5), keyword("ORDER BY ALL", 3.4));
            items.push(...extrasFor(d, "after-table"));
        } else if (clause === "where" || clause === "on" || clause === "having") {
            const target = columnBefore(before, prevIndex, refs);
            const refHead = target ? (before[prevIndex - 1]?.text === "." ? prevIndex - 2 : prevIndex) : prevIndex;
            const leading = before[refHead - 1];
            const isLeft = target && !(leading && (comparison.has(leading.text) || ["LIKE", "ILIKE", "IN", "BETWEEN", "AND"].includes(upper(leading)) && upper(leading) !== "AND"));
            if (isLeft && target) {
                title = `After ${target.column.name}`;
                const words = ["=", "IN (", "IS NULL", "IS NOT NULL", "LIKE", "ILIKE", "BETWEEN", "REGEXP", "GLOB"].filter((word) => !["ILIKE", "REGEXP", "GLOB"].includes(word) || has(word));
                items = words.map((word, index) => keyword(word, 6 - index * 0.3, "operator", word === "IN (" ? "IN (" : `${word} `));
                if (dialect === "postgres" && target.column.type === "jsonb") items.unshift(keyword("->>", 7, "operator", "->>'"), keyword("->", 6.5, "operator", "->'"));
                if (dialect === "postgres" && target.column.type.startsWith("timestamp")) items.push(keyword("::date", 5.5, "operator", "::date "));
            } else {
                const words = clause === "on" ? ["AND", "JOIN", "LEFT JOIN", "WHERE", "GROUP BY", "ORDER BY"] : ["AND", "OR", "GROUP BY", "ORDER BY", "LIMIT", "QUALIFY", "RETURNING"];
                items = words.filter((word) => ["AND", "OR", "JOIN", "WHERE", "GROUP BY", "ORDER BY"].includes(word) || has(word)).map((word, index) => keyword(word, 6 - index * 0.3));
                if (clause !== "on") items.push(...extrasFor(d, "after-where"));
            }
        } else if (clause === "select") {
            title = "After a column";
            items = [keyword("FROM", 6), keyword("AS", 5)];
            if (dialect === "postgres" && prev.text === ")") items.push(keyword("FILTER", 4, "keyword", "FILTER (WHERE "));
            if (dialect === "duckdb" && prev.text === "*") items.push(keyword("EXCLUDE", 5.5, "keyword", "EXCLUDE ("), keyword("REPLACE", 4.5, "keyword", "REPLACE ("));
        } else if (clause === "group") items = ["HAVING", "ORDER BY", "LIMIT", "WITH TOTALS"].filter((word) => word === "HAVING" || word === "ORDER BY" || has(word)).map((word, index) => keyword(word, 6 - index * 0.3));
        else if (clause === "order") items = ["DESC", "ASC", "NULLS LAST", "LIMIT", "OFFSET", "FETCH NEXT"].filter((word) => ["DESC", "ASC"].includes(word) || has(word) || (word === "NULLS LAST" && dialect === "postgres")).map((word, index) => keyword(word, 6 - index * 0.3));
        else if (clause === "limit") items = ["OFFSET", "LIMIT BY"].filter(has).map((word, index) => keyword(word, 6 - index));
        else if (clause === "set") items = [keyword("WHERE", 6), ...(has("RETURNING") ? [keyword("RETURNING", 5)] : []), ...(has("OUTPUT") ? [keyword("OUTPUT", 5)] : [])];
        return result("next", title, items);
    }

    // After a comma: the same clause goes on.
    if (prev.text === ",") {
        if (clause === "from") return result("table", "Another table", tableItems(dialect, schema, refs), true);
        if (clause === "select" || clause === "group" || clause === "order" || clause === "returning") return result("columns", clause === "group" ? "Columns to group by" : clause === "order" ? "Columns to sort by" : "Columns, after SELECT", columnItems(clause));
    }
    if (prev.text === "(") return result("columns", "Columns", columnItems(clause || "select"));
    return none(from);
}

/** The suggestions in their order: the kit's loose match, weighted by what the owner picked and uses (12.7, point 4). */
export function rank(analysis: Analysis, learned: Learned): Suggestion[] {
    const typed = analysis.typed;
    const key = typed.toLowerCase();
    const picked = key ? learned.lastPick[key] : undefined;
    let items = analysis.items.map((item) => {
        const extra = Math.min(learned.picks[item.id] ?? 0, 3);
        if (picked && item.label === picked) return { ...item, weight: item.weight + 30 + extra, why: `You picked it the last time you typed ${typed}` };
        return extra ? { ...item, weight: item.weight + extra, why: item.why ?? "You picked it a moment ago" } : item;
    });
    if ((analysis.slot.kind === "next" || analysis.slot.kind === "start") && key) items = items.filter((item) => item.label.toLowerCase().startsWith(key));
    // One row per label: a dialect's own word, with its line of help, takes the place of the plain keyword.
    const byLabel = new Map<string, Suggestion>();
    for (const item of items) {
        const other = byLabel.get(item.label);
        if (!other) byLabel.set(item.label, item);
        else {
            const own = item.id.startsWith("extra:") ? item : other;
            byLabel.set(item.label, { ...own, weight: Math.max(item.weight, other.weight) });
        }
    }
    const unique = [...byLabel.values()].sort((a, b) => a.label.localeCompare(b.label));
    return rankItems(unique, typed, (item) => item.weight);
}

function depthAt(list: Token[], index: number): number {
    let depth = 0;
    for (let i = 0; i < index; i++) {
        if (list[i].text === "(") depth++;
        else if (list[i].text === ")") depth--;
    }
    return depth;
}
const ordinal = (n: number) => ["first", "second", "third", "fourth", "fifth"][n] ?? `${n + 1}th`;

function columnSuggestion(dialect: DialectId, table: STable, column: SColumn, qualifier: string | null, ambiguous: boolean, markIndex = false): Suggestion {
    const uses = columnUses(table, column);
    const indexed = !!(column.index || column.pk);
    const label = ambiguous && qualifier ? `${qualifier}.${column.name}` : column.name;
    const insert = `${qualifier ? `${qualifier}.` : ""}${writeColumn(dialect, column.name)}`;
    let why: string | undefined;
    if (uses >= 12) why = "In your queries often";
    else if (uses >= 4) why = "In your queries lately";
    if (markIndex && indexed) why = why ? `${why}, and indexed: fast to filter` : `${column.pk && !column.index ? "The primary key" : "Indexed"}: a filter on it is fast`;
    else if (!why && column.references) why = `Points to ${column.references.table}.${column.references.column}`;
    return {
        id: `c:${table.key}.${column.name}`,
        kind: "column",
        label,
        insert,
        fact: column.type,
        indexed: markIndex && indexed,
        weight: clamp(Math.min(uses / 3.5, 5) + (markIndex && indexed ? 1 : 0) + (column.pk ? 0.3 : 0), 0, 7.5),
        why,
        info: { kind: "column", table, column },
    };
}

function tableItems(dialect: DialectId, schema: Schema, refs: Ref[]): Suggestion[] {
    const inQuery = new Set(refs.map((ref) => ref.table?.key));
    const tables = schema.tables.filter((table) => !table.hidden).map((table) => {
        const item = tableSuggestion(table);
        return inQuery.has(table.key) ? { ...item, weight: item.weight - 2 } : item;
    });
    const schemas =
        dialect === "postgres"
            ? schema.schemas.filter((name) => name !== "public").map((name) => ({ id: `s:${name}`, kind: "keyword" as CompletionKind, label: name, insert: `${name}.`, weight: -1, fact: "schema", info: { kind: "keyword" as const, text: name, doc: `A schema of Supabase. Type ${name}. to see its tables.` } }))
            : [];
    const extras = extrasFor(getDialect(dialect), "table").filter((item) => !item.label.startsWith("'"));
    return [...tables, ...extras, ...schemas];
}

function joinItems(dialect: DialectId, schema: Schema, refs: Ref[]): Suggestion[] {
    const taken = new Set(refs.map((ref) => ref.qualifier.toLowerCase()));
    const items: Suggestion[] = [];
    const seen = new Set<string>();
    // The tables with a foreign key to a table already in the query, with the whole condition (12.7, point 1).
    [...refs].reverse().forEach((ref, order) => {
        const here = ref.table;
        if (!here) return;
        for (const other of schema.tables) {
            if (other.hidden || other.kind === "file") continue;
            const links: { child: STable; childColumn: string; parent: STable; parentColumn: string }[] = [];
            for (const column of here.columns) if (column.references?.table === other.name) links.push({ child: here, childColumn: column.name, parent: other, parentColumn: column.references.column });
            for (const column of other.columns) if (column.references?.table === here.name) links.push({ child: other, childColumn: column.name, parent: here, parentColumn: column.references.column });
            for (const link of links) {
                if (refs.some((item) => item.table === other) && link.child !== here) continue;
                const alias = aliasFor(other, taken);
                const near = ref.qualifier;
                const otherSide = (column: string) => `${alias}.${writeColumn(dialect, column)}`;
                const nearSide = (column: string) => `${near}.${writeColumn(dialect, column)}`;
                const condition = link.child === other ? `${otherSide(link.childColumn)} = ${nearSide(link.parentColumn)}` : `${otherSide(link.parentColumn)} = ${nearSide(link.childColumn)}`;
                const asWord = dialect === "sqlserver" ? " AS" : "";
                const insert = `${other.written}${asWord} ${alias} ON ${condition}`;
                if (seen.has(insert)) continue;
                seen.add(insert);
                const fk = `${link.child.name}.${link.childColumn}`;
                items.push({
                    id: `j:${insert}`,
                    kind: "join",
                    label: insert,
                    insert: `${insert}\n`,
                    weight: clamp(5 + Math.min(other.uses / 10, 2.5) - order * 0.6, 0, 7.5),
                    fact: compactRows(other.estimate),
                    why: other.uses >= 10 ? "A join you write often, on its foreign key" : `On the foreign key ${fk}`,
                    info: { kind: "join", table: other, child: fk, parent: `${link.parent.name}.${link.parentColumn}`, condition },
                });
            }
        }
    });
    const plain = schema.tables
        .filter((table) => !table.hidden && !refs.some((ref) => ref.table === table))
        .map((table) => ({ ...tableSuggestion(table), weight: clamp(tableWeight(table) - 3, 0, 4) }));
    const extras = extrasFor(getDialect(dialect), "table").filter((item) => item.label.startsWith("UNNEST"));
    return [...items, ...plain, ...extras];
}

function valueItems(dialect: DialectId, table: STable | null, column: SColumn | null, learned: Learned, before: Token[]): Suggestion[] {
    if (!column) return [];
    const already = new Set(before.filter((token) => token.kind === "string").map((token) => token.text));
    const key = table ? `${table.key}.${column.name}` : "";
    const used = learnedUse.values[key] ?? {};
    const stats = column.values ?? [];
    const labels = column.enumLabels ?? stats.map((item) => item.value);
    const items: Suggestion[] = labels
        .filter((label) => !already.has(`'${label}'`))
        .map((label) => {
            const share = stats.find((item) => item.value === label)?.share;
            const uses = (used[label] ?? 0) + (learned.picks[`v:${key}:${label}`] ?? 0);
            return {
                id: `v:${label}`,
                kind: "value" as CompletionKind,
                label: `'${label}'`,
                insert: `'${label}'`,
                fact: share !== undefined ? `${Math.round(share * 100)} percent` : undefined,
                weight: clamp((share ?? 0.1) * 5 + Math.min(uses * 0.5, 5), 0, 7.5),
                why: uses ? `You filtered on it ${plural(uses, "time")} lately` : share !== undefined ? `In ${Math.round(share * 100)} percent of the rows, from ${dialect === "postgres" ? "pg_stats" : "a read of 1,000 rows"}` : column.enumName ? `A label of ${column.enumName}` : undefined,
                info: { kind: "value" as const, table, column, value: label, share },
            };
        });
    if (column.type === "boolean" || column.type === "BOOLEAN" || column.type === "BOOL") items.push(...["true", "false"].map((value, index) => ({ id: `v:${value}`, kind: "value" as CompletionKind, label: value, insert: value, weight: 3 - index, info: { kind: "value" as const, table, column, value } })));
    if (/timestamp|date|time/i.test(column.type)) {
        const forms: Record<string, string[]> = {
            postgres: ["now()", "now() - interval '7 days'", "current_date"],
            mysql: ["NOW()", "NOW() - INTERVAL 7 DAY", "CURDATE()"],
            sqlite: ["datetime('now')", "date('now', '-14 days')"],
            sqlserver: ["SYSDATETIMEOFFSET()", "DATEADD(day, -7, SYSDATETIMEOFFSET())"],
            bigquery: ["CURRENT_TIMESTAMP()", "TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 7 DAY)", "CURRENT_DATE()"],
            snowflake: ["CURRENT_TIMESTAMP()", "DATEADD(day, -7, CURRENT_DATE)"],
            clickhouse: ["now()", "today() - 14"],
            duckdb: ["now()", "current_date - INTERVAL 7 DAY"],
        };
        items.push(...(forms[dialect] ?? []).map((form, index) => ({ id: `v:${form}`, kind: "value" as CompletionKind, label: form, insert: form, weight: 4 - index * 0.5, info: { kind: "keyword" as const, text: form, doc: index === 0 ? "The time now." : "A time relative to now." } })));
    }
    return items;
}

const argValues: Record<string, Record<number, string[]>> = {
    date_trunc: { 0: ["'day'", "'week'", "'month'", "'year'", "'hour'"] },
    DATE_TRUNC: { 1: ["DAY", "WEEK", "MONTH", "YEAR"] },
    to_char: { 1: ["'YYYY-MM-DD'", "'Dy DD Mon'", "'HH24:MI'"] },
    generate_series: { 2: ["interval '1 day'", "interval '1 week'"] },
    DATEADD: { 0: ["day", "hour", "month"] },
    DATEDIFF: { 0: ["day", "hour", "minute"] },
    toStartOfDay: { 1: ["'Europe/Paris'"] },
    read_parquet: { 0: ["'exports/2026/11/daily-totals-*.parquet'"] },
    read_csv: { 0: ["'exports/2026/11/daily-totals-2026-11-14.csv'"] },
    strftime: { 0: ["'%Y-%m-%d'"] },
};

export function splitArgs(args: string): string[] {
    if (!args.trim()) return [];
    const out: string[] = [];
    let depth = 0;
    let current = "";
    for (const char of args) {
        if (char === "(") depth++;
        if (char === ")") depth--;
        if (char === "," && depth === 0) {
            out.push(current.trim());
            current = "";
        } else current += char;
    }
    if (current.trim()) out.push(current.trim());
    return out;
}

function argItems(fn: SqlFunction, argIndex: number, columns: Suggestion[]): Suggestion[] {
    const arg = splitArgs(fn.args)[argIndex] ?? "";
    const type = arg.split(" ").slice(1).join(" ").toLowerCase();
    const values = argValues[fn.name]?.[argIndex] ?? [];
    const items: Suggestion[] = values.map((value, index) => ({ id: `arg:${value}`, kind: "value", label: value, insert: value, weight: 9 - index * 0.3, why: index === 0 ? `What ${fn.name} takes here` : undefined, info: { kind: "keyword", text: value, doc: `A value for ${arg || "this argument"}.` } }));
    if (/^count$/i.test(fn.name) && argIndex === 0) items.push({ id: "arg:*", kind: "keyword", label: "*", insert: "*", weight: 8, why: "count(*) counts the rows", info: { kind: "keyword", text: "*", doc: "Every row, NULLs too." } });
    // The columns whose type fits the argument come first, the others last.
    const fits = (columnType: string) => {
        const t = columnType.toLowerCase();
        if (!type) return 0;
        if (type.includes("timestamp") || type === "date") return /timestamp|date|time/.test(t) ? 3 : -3;
        if (type === "text" || type.includes("varchar")) return /text|char|string/.test(t) ? 2 : -3;
        if (type === "uuid") return t === "uuid" ? 3 : -3;
        if (/int|numeric|double/.test(type)) return /int|numeric|decimal|double|float/.test(t) ? 2 : -3;
        return 0;
    };
    const ranked = columns.map((item) => (item.info?.kind === "column" ? { ...item, weight: item.weight + fits(item.info.column.type) } : item.info?.kind === "function" ? { ...item, weight: item.weight + Math.min(0, fits(item.info.fn.returns)) } : item));
    return [...items, ...ranked];
}

// The signature of the function the caret is in (12.7, point 1) ------------------------------------------------------

export type Signature = { name: string; args: string[]; active: number; returns: string; doc: string; at: number };
export function signatureAt(text: string, caret: number, dialect: DialectId): Signature | null {
    const tokens = tokenize(text, dialect);
    const range = editingStatement(tokens, text.length, caret);
    const sig = tokens.filter((token) => significant(token) && token.from >= range.from && token.to <= caret);
    const at = tokens.find((token) => token.from < caret && caret < token.to);
    if (at && (at.kind === "string" || at.kind === "comment")) {
        // Inside a string argument: still inside the function.
    }
    const stack: number[] = [];
    sig.forEach((token, index) => {
        if (token.text === "(") stack.push(index);
        else if (token.text === ")") stack.pop();
    });
    for (let s = stack.length - 1; s >= 0; s--) {
        const open = stack[s];
        const name = sig[open - 1];
        if (!name || name.kind !== "word") continue;
        const fn = functionsOf(dialect).find((item) => item.fn.name.toLowerCase() === name.text.toLowerCase());
        if (!fn) continue;
        const inside = sig.slice(open + 1);
        const active = inside.filter((token, i) => token.text === "," && depthAt(inside, i) === 0).length;
        return { name: fn.fn.name, args: splitArgs(fn.fn.args), active, returns: fn.fn.returns, doc: fn.fn.doc, at: name.from };
    }
    return null;
}

// The underline: a name the schema does not know, and the nearest one it does (12.7, point 6) --------------------------

export type Problem = { from: number; to: number; word: string; suggestion: string | null; message: string };

function distance(a: string, b: string): number {
    const row = Array.from({ length: b.length + 1 }, (_, i) => i);
    for (let i = 1; i <= a.length; i++) {
        let previous = row[0];
        row[0] = i;
        for (let j = 1; j <= b.length; j++) {
            const current = row[j];
            row[j] = Math.min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] === b[j - 1] ? 0 : 1));
            previous = current;
        }
    }
    return row[b.length];
}
function nearest(word: string, candidates: string[], limit = 3): string | null {
    let best: string | null = null;
    let score = Infinity;
    for (const candidate of candidates) {
        const d = distance(word.toLowerCase(), candidate.toLowerCase());
        const prefix = candidate.toLowerCase().startsWith(word.toLowerCase()) ? -0.5 : 0;
        if (d + prefix < score) {
            score = d + prefix;
            best = candidate;
        }
    }
    return score <= limit ? best : null;
}

export function problemsOf(text: string, dialect: DialectId, caret: number): Problem[] {
    const tokens = tokenize(text, dialect);
    const schema = schemaOf(dialect);
    const problems: Problem[] = [];
    const typing = (token: Token) => caret >= token.from && caret <= token.to;
    for (const range of statementRanges(tokens, text.length)) {
        const editingHere = caret >= range.from && caret <= range.to;
        const sig = tokens.filter((token) => significant(token) && token.from >= range.from && token.to <= range.to);
        const refs = refsOf(sig, schema);
        const names = schema.tables.filter((table) => !table.hidden).map((table) => table.name);
        for (const ref of refs) {
            if (ref.table || ref.parts.length > 1 || ref.written.startsWith("'")) continue;
            const token = sig.find((item) => item.from === ref.from);
            if (!token || typing(token)) continue;
            const word = unquote(ref.written);
            const suggestion = nearest(word, names);
            problems.push({ from: ref.from, to: ref.to, word, suggestion, message: `${word} is not a table of ${schema.dialect === "postgres" ? "fitfight" : "this database"}` });
        }
        const aliases = new Set<string>();
        sig.forEach((token, index) => {
            if (upper(sig[index - 1]) === "AS" && token.kind === "word") aliases.add(token.text.toLowerCase());
        });
        for (const ref of refs) aliases.add(ref.qualifier.toLowerCase());
        sig.forEach((token, index) => {
            if (typing(token) || !isName(token)) return;
            // alias.column
            if (sig[index - 1]?.text === "." && isName(sig[index - 2]) && sig[index - 3]?.text !== ".") {
                const qualifier = unquote(sig[index - 2].text).toLowerCase();
                const ref = refs.find((item) => item.qualifier.toLowerCase() === qualifier);
                if (!ref?.table || ref.from <= token.from && token.to <= ref.to) return;
                const name = unquote(token.text);
                if (ref.table.columns.some((column) => column.name.toLowerCase() === name.toLowerCase())) return;
                if (!ref.table.columns.length) return;
                problems.push({ from: token.from, to: token.to, word: name, suggestion: nearest(name, ref.table.columns.map((column) => column.name)), message: `${name} is not a column of ${ref.table.name}` });
                return;
            }
            // qualifier. that is not a table or an alias
            // An alias the statement being written may still define (its JOIN comes next) is not flagged yet.
            if (sig[index + 1]?.text === "." && sig[index - 1]?.text !== "." && token.kind === "word" && !editingHere && !refs.some((ref) => ref.from <= token.from && token.to <= ref.to)) {
                const name = token.text;
                if (aliases.has(name.toLowerCase()) || schema.schemas.concat(schema.hiddenSchemas).some((item) => item.toLowerCase() === name.toLowerCase())) return;
                const suggestion = nearest(name, [...refs.map((ref) => ref.qualifier)], 2);
                if (refs.length) problems.push({ from: token.from, to: token.to, word: name, suggestion, message: `${name} is not a table or an alias of this query` });
            }
        });
        // A bare word that is close to a column of the query, but is none: a typo.
        const columns = refs.flatMap((ref) => ref.table?.columns.map((column) => column.name) ?? []);
        if (!columns.length) continue;
        const known = new Set(columns.map((name) => name.toLowerCase()));
        sig.forEach((token, index) => {
            if (token.kind !== "word" || typing(token)) return;
            const word = token.text;
            const up = word.toUpperCase();
            if (keywordWords.has(up) || aliases.has(word.toLowerCase()) || known.has(word.toLowerCase())) return;
            if (sig[index - 1]?.text === "." || sig[index + 1]?.text === "." || sig[index + 1]?.text === "(" || sig[index - 1]?.text === "::" || upper(sig[index - 1]) === "AS") return;
            if (refs.some((ref) => ref.from <= token.from && token.to <= ref.to)) return;
            if (functionsOf(dialect).some((item) => item.fn.name.toLowerCase() === word.toLowerCase())) return;
            const suggestion = nearest(word, columns, 2);
            if (suggestion && suggestion.toLowerCase() !== word.toLowerCase()) problems.push({ from: token.from, to: token.to, word, suggestion, message: `${word} is not a column of this query` });
        });
    }
    return problems;
}

// Format (shift-option-F) ------------------------------------------------------------------------------------------

const breakBefore = ["FROM", "WHERE", "GROUP BY", "ORDER BY", "HAVING", "LIMIT", "OFFSET", "JOIN", "LEFT JOIN", "RIGHT JOIN", "INNER JOIN", "FULL JOIN", "CROSS JOIN", "UNION", "RETURNING", "PREWHERE", "QUALIFY", "WINDOW", "SET", "VALUES", "ON CONFLICT"];

/** Puts each clause on its own line, AND and OR under WHERE, keywords in capitals. Strings and comments stay as written. */
export function formatSql(text: string, dialect: DialectId): string {
    const tokens = tokenize(text, dialect);
    const out: string[] = [];
    let depth = 0;
    let line = "";
    const flush = () => {
        if (line.trim()) out.push(line.replace(/\s+$/, ""));
        line = "";
    };
    for (let i = 0; i < tokens.length; i++) {
        const token = tokens[i];
        if (token.kind === "space") {
            if (line && !line.endsWith(" ") && !line.endsWith("(")) line += " ";
            continue;
        }
        if (token.kind === "comment") {
            line += token.text;
            if (token.text.startsWith("--")) flush();
            continue;
        }
        let piece = token.kind === "word" && keywordWords.has(token.text.toUpperCase()) ? token.text.toUpperCase() : token.text;
        if (token.text === "(") depth++;
        if (token.text === ")") depth = Math.max(0, depth - 1);
        const next = tokens.slice(i + 1).find(significant);
        const pair = `${piece} ${next?.kind === "word" ? next.text.toUpperCase() : ""}`.trim();
        if (depth === 0 && token.kind === "word" && (breakBefore.includes(piece) || breakBefore.includes(pair)) && line.trim() && !/(LEFT|RIGHT|INNER|FULL|CROSS)\s*$/i.test(line.trim()) && !(piece === "BY" || (piece === "JOIN" && /(LEFT|RIGHT|INNER|FULL|CROSS)$/i.test(line.trim())))) flush();
        if (depth === 0 && (piece === "AND" || piece === "OR") && line.trim() && !/BETWEEN\s+\S+\s*$/i.test(line)) {
            flush();
            line = "  ";
        }
        if (piece === "," || piece === ")" || piece === "." || piece === "::" || piece === ";") line = line.replace(/ $/, "");
        if (line.endsWith(".") || line.endsWith("::")) piece = piece.trimStart();
        line += piece;
        if (piece === ";") {
            flush();
            out.push("");
        }
    }
    flush();
    while (out.length && out[out.length - 1] === "") out.pop();
    return out.join("\n");
}

// Where the menu opens by itself ----------------------------------------------------------------------------------

/** After a letter or a dot it opens by itself; after a space only in the slots where the next word is sure (12.7, point 5). */
export function opensAfter(inserted: string, analysis: Analysis): boolean {
    if (!analysis.items.length) return false;
    if (/^[A-Za-z_'`"[]$/.test(inserted)) {
        if (analysis.slot.kind === "next") return analysis.items.some((item) => item.label.toLowerCase().startsWith(analysis.typed.toLowerCase()));
        return true;
    }
    if (inserted === "." || inserted === ":" || inserted === "*") return analysis.slot.kind === "member" || analysis.slot.kind === "path" || analysis.slot.kind === "star" || analysis.slot.kind === "table";
    if (inserted === " " || inserted === "(" || inserted === "\n") return analysis.eager && ["table", "join", "value", "args"].includes(analysis.slot.kind);
    return false;
}

/** The suggestions for the menu: the slot's items, ranked by the kit with the owner's habits as the weight. */
export function prefixOnly(analysis: Analysis): boolean {
    return analysis.slot.kind === "next" || analysis.slot.kind === "start";
}

// What the caret is on, for the inspector -----------------------------------------------------------------------------

/** The table, column, function or keyword under the caret, explained the same way as a row of the menu. */
export function infoAt(text: string, caret: number, dialect: DialectId): Info | null {
    const tokens = tokenize(text, dialect);
    const schema = schemaOf(dialect);
    const range = editingStatement(tokens, text.length, caret);
    const sig = tokens.filter((token) => significant(token) && token.from >= range.from && token.to <= range.to);
    const index = sig.findIndex((token) => token.from <= caret && caret <= token.to && isName(token));
    if (index < 0) return null;
    const token = sig[index];
    const refs = refsOf(sig, schema);
    const ref = refs.find((item) => item.from <= token.from && token.to <= item.to);
    if (ref?.table) return { kind: "table", table: ref.table };
    const name = unquote(token.text).toLowerCase();
    const aliasRef = refs.find((item) => item.alias?.toLowerCase() === name);
    if (aliasRef?.table) return { kind: "table", table: aliasRef.table };
    if (sig[index + 1]?.text === "(") {
        const fn = functionsOf(dialect).find((item) => item.fn.name.toLowerCase() === name);
        if (fn) return { kind: "function", fn: fn.fn, project: fn.project };
    }
    const qualifier = sig[index - 1]?.text === "." && isName(sig[index - 2]) ? unquote(sig[index - 2].text).toLowerCase() : null;
    for (const item of qualifier ? refs.filter((candidate) => candidate.qualifier.toLowerCase() === qualifier) : refs) {
        const column = item.table?.columns.find((candidate) => candidate.name.toLowerCase() === name);
        if (item.table && column) return { kind: "column", table: item.table, column };
    }
    const upperName = token.text.toUpperCase();
    const two = `${upperName} ${upper(sig[index + 1])}`;
    if (keywordDocs[two]) return { kind: "keyword", text: two, doc: keywordDocs[two] };
    if (keywordDocs[upperName]) return { kind: "keyword", text: upperName, doc: keywordDocs[upperName] };
    return null;
}
