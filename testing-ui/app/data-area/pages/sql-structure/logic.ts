// What the structure page derives from the shared data: sizes per connection, keys in and out with what a delete does,
// index use, the vector index, the policies in words, the pending migration, the notes worth knowing, and the CREATE
// statement with a map from each line to the part of the table it makes. All of it is deterministic.

import { agentTags, createStatement, foreignKeysIn, hash, pendingMigration, pgCommonValues, pgEnums, pgFunctions, pgSequences, pgTables, pgvector, seeded, type AgentTag, type PgColumn, type PgIndex, type PgPolicy, type PgTable } from "../../data";
import { fmt } from "../../kit";

export type ConnId = "pg-local" | "pg-prod";
export type Where = "local" | "production";
export const whereOf = (id: ConnId): Where => (id === "pg-prod" ? "production" : "local");

/** What the sidebar can open: a table or a view, an enum, a function, a sequence. */
export type Selection = { kind: "table"; name: string } | { kind: "enum"; name: string } | { kind: "function"; name: string } | { kind: "sequence"; name: string };

export const tableByName = new Map(pgTables.map((table) => [table.name, table]));
export const enumByName = new Map(pgEnums.map((item) => [item.name, item]));
export const functionByName = new Map(pgFunctions.map((item) => [item.name, item]));
export const sequenceByName = new Map(pgSequences.map((item) => [item.name, item]));

export const plural = (n: number, one: string, many: string) => `${fmt.int(n)} ${n === 1 ? one : many}`;
export const kindWord = (table: PgTable) => (table.kind === "table" ? "Table" : table.kind === "view" ? "View" : "Materialized view");

/** A sentence as parts: words, and names drawn in the code font. */
export type Phrase = (string | { code: string; table?: string })[];

// Sizes ---------------------------------------------------------------------------------------------------------------

export type Sizes = { total: number; table: number; indexBytes: number; indexes: { index: PgIndex; bytes: number }[] };

/**
 * Size on disk on a connection: the whole, the indexes one by one, and the table (the rest). The shared data keeps one
 * size per index, measured on Production; when they add up to more than the Local table, they are scaled by its rows.
 */
export function sizesOf(table: PgTable, where: Where): Sizes {
    const total = table.bytes[where];
    const raw = table.indexes.reduce((sum, index) => sum + index.bytes, 0);
    const scale = raw > total * 0.9 && table.estimate.production > 0 ? table.estimate[where] / table.estimate.production : 1;
    const indexes = table.indexes.map((index) => ({ index, bytes: scale === 1 ? index.bytes : Math.max(8192, Math.round((index.bytes * scale) / 8192) * 8192) }));
    const indexBytes = indexes.reduce((sum, item) => sum + item.bytes, 0);
    return { total, table: Math.max(0, total - indexBytes), indexBytes, indexes };
}

/** The exact count, as "Count" would return it: the estimate is exact on a small table, close on a big one. */
export function exactCount(table: PgTable, where: Where): { rows: number; ms: number } {
    const estimate = table.estimate[where];
    if (estimate < 1000) return { rows: estimate, ms: 3 + (hash(table.name) % 9) };
    const random = seeded(hash(`${table.name}:${where}`));
    return { rows: Math.round(estimate * (1 + (random() - 0.4) * 0.01)), ms: Math.round(40 + estimate / 520) };
}

// Indexes -----------------------------------------------------------------------------------------------------------

export const methodName: Record<PgIndex["method"], string> = { btree: "B-tree", gin: "GIN", hnsw: "HNSW", brin: "BRIN" };

/** What is indexed, as the definition writes it: `(user_id, start_date DESC)`. */
export function indexKey(index: PgIndex): string {
    const match = /USING \w+ \((.+?)\)(?: WITH|$)/.exec(index.definition);
    return match ? match[1] : index.columns.join(", ");
}

export function usedWords(scans: number, dense = false): string {
    if (scans === 0) return "Never used";
    return dense ? fmt.compact(scans) : `${fmt.int(scans)} ${scans === 1 ? "time" : "times"}`;
}

/** The share of the most used index of the table, on a log scale, for a small meter. */
export function useShare(table: PgTable, scans: number): number {
    const max = Math.max(...table.indexes.map((index) => index.scans), 1);
    return scans === 0 ? 0 : Math.max(0.06, Math.log10(scans + 1) / Math.log10(max + 1));
}

const operatorClasses: Record<string, { distance: string; operator: string }> = {
    vector_cosine_ops: { distance: "Cosine", operator: "<=>" },
    vector_l2_ops: { distance: "Euclidean (L2)", operator: "<->" },
    vector_ip_ops: { distance: "Inner product", operator: "<#>" },
};

export type VectorIndex = { index: PgIndex; column: string; dimensions: number; method: string; ops: string; distance: string; operator: string; params: { name: string; value: string }[]; withVector: number; rows: number };

/** The pgvector index of a table (12.8.4): its method, its distance, its settings, and how many rows have a vector. */
export function vectorIndexOf(table: PgTable, where: Where): VectorIndex | null {
    const index = table.indexes.find((item) => item.method === "hnsw" || /USING ivfflat/i.test(item.definition));
    if (!index) return null;
    const column = index.columns[0];
    const ops = /\(\w+ (\w+)\)/.exec(index.definition)?.[1] ?? "vector_l2_ops";
    const known = operatorClasses[ops] ?? operatorClasses.vector_l2_ops;
    const params = [...(/WITH \((.+)\)/.exec(index.definition)?.[1] ?? "").matchAll(/(\w+) = (\w+)/g)].map((match) => ({ name: match[1], value: match[2] }));
    const dimensions = Number(/vector\((\d+)\)/.exec(table.columns.find((item) => item.name === column)?.type ?? "")?.[1] ?? pgvector.dimensions);
    const rows = table.estimate[where];
    const withVector = where === "production" ? pgvector.withVector : Math.round((pgvector.withVector / pgvector.rows) * rows);
    return { index, column, dimensions, method: index.method === "hnsw" ? "HNSW" : "IVFFlat", ops, distance: known.distance, operator: known.operator, params, withVector, rows };
}

// Keys ----------------------------------------------------------------------------------------------------------------

type OnDelete = "cascade" | "set null" | "restrict" | "no action";
export type KeyOut = { column: string; table: string; target: string; onDelete: OnDelete; opens: boolean };
/** A key of another table that points here: its table and column, the column here it points to, what a delete does. */
export type KeyIn = { table: string; column: string; target: string; onDelete: OnDelete };

export function keysOut(table: PgTable): KeyOut[] {
    return table.columns
        .filter((column): column is PgColumn & { references: NonNullable<PgColumn["references"]> } => Boolean(column.references))
        .map((column) => ({ column: column.name, table: column.references.table, target: column.references.column, onDelete: column.references.onDelete ?? "no action", opens: tableByName.has(column.references.table) }));
}

export function keysIn(table: PgTable): KeyIn[] {
    return foreignKeysIn(table.name).map((key) => {
        const reference = tableByName.get(key.table)?.columns.find((column) => column.name === key.column)?.references;
        return { ...key, target: reference?.column ?? "id", onDelete: reference?.onDelete ?? "no action" };
    });
}

/** Everything of the table that touches one column: its keys, the keys that point at it, its indexes, checks and policies. */
export type Touches = { primary: boolean; out: KeyOut | null; in: KeyIn[]; indexes: PgIndex[]; unique: boolean; checks: PgTable["checks"]; policies: PgPolicy[]; common: { value: string; share: number }[] };
export function touchesOf(table: PgTable, column: PgColumn): Touches {
    const indexes = table.indexes.filter((index) => index.columns.includes(column.name));
    return {
        primary: Boolean(table.primaryKey?.includes(column.name)),
        out: keysOut(table).find((key) => key.column === column.name) ?? null,
        in: keysIn(table).filter((key) => key.target === column.name),
        indexes,
        unique: indexes.some((index) => index.unique && index.columns.length === 1),
        checks: table.checks.filter((check) => names(check.expression, column.name)),
        policies: table.policies.filter((policy) => names(policy.using, column.name) || names(policy.check, column.name)),
        common: pgCommonValues[`${table.name}.${column.name}`] ?? [],
    };
}

/** What a delete does, said from this table's side. */
export const outWords: Record<OnDelete, string> = {
    cascade: "Deleted along with the row it points to",
    restrict: "Stops that row from being deleted",
    "no action": "Stops that row from being deleted",
    "set null": "Set to NULL when that row is deleted",
};
export const inWords: Record<OnDelete, string> = {
    cascade: "Deleted along with the row here",
    restrict: "Stops the row here from being deleted",
    "no action": "Stops the row here from being deleted",
    "set null": "Set to NULL when the row here is deleted",
};

export function columnKeyMark(table: PgTable, column: PgColumn): "primary" | "foreign" | null {
    if (table.primaryKey?.includes(column.name)) return "primary";
    return column.references ? "foreign" : null;
}

/** A default as Postgres keeps it, split so the cast reads quieter: `'draft'` and `::fight_status`. */
export function splitDefault(value: string): [string, string] {
    const at = value.lastIndexOf("::");
    return at > 0 && !value.endsWith(")") ? [value.slice(0, at), value.slice(at)] : [value, ""];
}

// Policies (Supabase Studio's way: who, which command, USING and WITH CHECK, readable) ----------------------------------

export const commandWords: Record<PgPolicy["command"], string> = { SELECT: "Read", INSERT: "Add rows", UPDATE: "Change rows", DELETE: "Delete rows", ALL: "Every command" };
export const roleWords: Record<string, string> = { authenticated: "Signed-in people", anon: "Visitors who are not signed in", public: "Everyone", service_role: "The service key" };

function stripParens(text: string): string {
    let value = text.trim();
    while (value.startsWith("(") && value.endsWith(")")) {
        let depth = 0;
        let wraps = true;
        for (let i = 0; i < value.length; i++) {
            if (value[i] === "(") depth++;
            if (value[i] === ")") depth--;
            if (depth === 0 && i < value.length - 1) {
                wraps = false;
                break;
            }
        }
        if (!wraps) break;
        value = value.slice(1, -1).trim();
    }
    return value;
}

function splitTop(text: string, word: "OR" | "AND"): string[] {
    const parts: string[] = [];
    let depth = 0;
    let from = 0;
    for (let i = 0; i < text.length; i++) {
        if (text[i] === "(") depth++;
        if (text[i] === ")") depth--;
        if (depth === 0 && text.startsWith(` ${word} `, i)) {
            parts.push(text.slice(from, i));
            from = i + word.length + 2;
        }
    }
    parts.push(text.slice(from));
    return parts.map((part) => stripParens(part));
}

function atom(text: string): Phrase | null {
    if (text === "true") return ["every row"];
    let match = /^auth\.uid\(\) = (\w+)$/.exec(text) ?? /^(\w+) = auth\.uid\(\)$/.exec(text);
    if (match) return [{ code: match[1] }, " is the signed-in person"];
    match = /^is_fight_member\((\w+)\)$/.exec(text);
    if (match) return ["the signed-in person is a member of the fight in ", { code: match[1] }];
    match = /^shares_a_fight\((\w+)\)$/.exec(text);
    if (match) return ["the signed-in person shares a fight with ", { code: match[1] }];
    return null;
}

/** A policy expression in words, or null when it is not one the page knows how to say. */
export function phraseOf(expression: string): Phrase | null {
    const whole = stripParens(expression);
    for (const word of ["OR", "AND"] as const) {
        const parts = splitTop(whole, word);
        if (parts.length > 1) {
            const said = parts.map(atom);
            if (said.some((part) => part === null)) return null;
            return said.flatMap((part, i) => (i === 0 ? (part as Phrase) : [word === "OR" ? ", or " : ", and ", ...(part as Phrase)]));
        }
    }
    return atom(whole);
}

/** "Rows where id is the signed-in person." */
export function usingSentence(expression: string): Phrase | null {
    const phrase = phraseOf(expression);
    if (!phrase) return null;
    if (phrase.length === 1 && phrase[0] === "every row") return ["Every row."];
    return ["Rows where ", ...phrase, "."];
}
export function checkSentence(expression: string): Phrase | null {
    const phrase = phraseOf(expression);
    if (!phrase) return null;
    if (phrase.length === 1 && phrase[0] === "every row") return ["Any row."];
    return ["Only rows where ", ...phrase, "."];
}

/**
 * A policy in one sentence, who and what: "Signed-in people can change the rows where id is the signed-in person, and
 * they must stay that way." Null when an expression is not one the page knows how to say.
 */
export function policySentence(policy: PgPolicy): Phrase | null {
    const using = policy.using ? phraseOf(policy.using) : null;
    const check = policy.check ? phraseOf(policy.check) : null;
    if ((policy.using && !using) || (policy.check && !check)) return null;
    const who = policy.roles.map((role) => roleWords[role] ?? role).join(" and ");
    const verb = { SELECT: "read", INSERT: "add", UPDATE: "change", DELETE: "delete", ALL: "read and change" }[policy.command];
    const rows = (phrase: Phrase): Phrase => (phrase.length === 1 && phrase[0] === "every row" ? ["every row"] : ["the rows where ", ...phrase]);
    const start = `${who} can ${verb} `;
    if (using && check && policy.using === policy.check) return [start, ...rows(using), ", and they must stay that way."];
    if (using && check) return [start, ...rows(using), ". A changed row must keep ", ...check, "."];
    if (using) return [start, ...rows(using), "."];
    if (check) return [`${start}only rows where `, ...check, "."];
    return null;
}

/** Whether an expression names a column, for the inspector of a column. */
export const names = (expression: string | undefined, column: string) => Boolean(expression && new RegExp(`\\b${column}\\b`).test(expression));

// The migration of the workspace (12.4) -----------------------------------------------------------------------------

/** What the pending migration changes, read from its SQL: the column it adds and the comment it puts on it. */
export const migration = (() => {
    const add = /ADD COLUMN (\w+) (\w+(?:\([^)]*\))?)( NOT NULL)?(?: DEFAULT ([^;\n]+))?/.exec(pendingMigration.sql);
    const comment = /COMMENT ON COLUMN [\w.]+ IS '(.+)'/.exec(pendingMigration.sql)?.[1];
    const column: PgColumn = { name: add?.[1] ?? "source", type: add?.[2] ?? "text", nullable: !add?.[3], default: add?.[4], comment };
    const slash = pendingMigration.file.lastIndexOf("/");
    return { ...pendingMigration, column, fileName: pendingMigration.file.slice(slash + 1), folder: pendingMigration.file.slice(0, slash + 1), command: "supabase migration up" };
})();

export const pendingFor = (table: PgTable, where: Where) => where === "local" && table.name === migration.table;

// Views ---------------------------------------------------------------------------------------------------------------

/** The tables a view reads, in the order its query names them. */
export function readsFrom(table: PgTable): string[] {
    const found = [...(table.definition ?? "").matchAll(/\b(?:FROM|JOIN)\s+(\w+)/g)].map((match) => match[1]);
    return [...new Set(found)].filter((name) => tableByName.has(name));
}

// Enums and functions ---------------------------------------------------------------------------------------------

export function enumUses(name: string): { table: string; column: string }[] {
    return pgTables.flatMap((table) => table.columns.filter((column) => column.type === name).map((column) => ({ table: table.name, column: column.name })));
}

export type FunctionUse = { table: string; what: "policy" | "trigger"; name: string };
export function functionUses(name: string): FunctionUse[] {
    const call = `${name}(`;
    return pgTables.flatMap((table) => [
        ...table.policies.filter((policy) => policy.using?.includes(call) || policy.check?.includes(call)).map((policy): FunctionUse => ({ table: table.name, what: "policy", name: policy.name })),
        ...table.triggers.filter((trigger) => trigger.function.startsWith(call)).map((trigger): FunctionUse => ({ table: table.name, what: "trigger", name: trigger.name })),
    ]);
}

/** The statement that makes an enum, as pg_dump writes it. */
export const enumStatement = (item: (typeof pgEnums)[number]) => `CREATE TYPE ${item.schema}.${item.name} AS ENUM (\n${item.labels.map((label) => `    '${label}'`).join(",\n")}\n);`;
/** A function's signature as Postgres shows it: the body stays in the migration that made it. */
export const functionSignature = (item: (typeof pgFunctions)[number]) => `${item.schema}.${item.name}(${item.args})\n  RETURNS ${item.returns}\n  LANGUAGE ${item.language}`;
export const sequenceStatement = (item: (typeof pgSequences)[number]) => `CREATE SEQUENCE ${item.schema}.${item.name}\n    INCREMENT BY ${item.increment}\n    START WITH 1;`;

export const triggerWhen = (trigger: PgTable["triggers"][number]) => `${trigger.timing === "BEFORE" ? "Before" : "After"} each ${trigger.events.map((event) => event.toLowerCase()).join(" or ")}`;
export const functionDoc = (call: string) => functionByName.get(call.replace(/\(.*$/, ""))?.doc ?? null;

/** A check's name, said: `fights_goal_positive` is "goal positive". */
export const checkWords = (table: PgTable, name: string) => name.replace(`${table.name}_`, "").replace(/_/g, " ");

// Send to agent (12.4) --------------------------------------------------------------------------------------------------

export function structureTag(table: PgTable): AgentTag {
    const known = agentTags.find((tag) => tag.label === `${table.name}: structure`);
    if (known) return known;
    if (table.kind !== "table") return { kind: "structure", label: `${table.name}: structure`, detail: `The CREATE ${table.kind === "view" ? "VIEW" : "MATERIALIZED VIEW"} statement and its ${plural(table.columns.length, "column", "columns")}` };
    return { kind: "structure", label: `${table.name}: structure`, detail: `The CREATE statement, ${plural(table.columns.length, "column", "columns")}, ${plural(table.indexes.length, "index", "indexes")}, ${plural(table.policies.length, "policy", "policies")}` };
}

// The CREATE statement, and which part of the table each line makes -------------------------------------------------------

/**
 * `createStatement` from the shared data, with the UNIQUE constraints it leaves out (an index named `_key` is a
 * constraint, and pg_dump writes it in the table, not as an index).
 */
export function statementOf(table: PgTable): string {
    const sql = createStatement(table);
    if (table.kind !== "table") return sql;
    const uniques = table.indexes.filter((index) => index.unique && index.name.endsWith("_key"));
    if (!uniques.length) return sql;
    const lines = sql.split("\n");
    const close = lines.indexOf(");");
    const after = table.primaryKey ? lines.findIndex((line) => line.includes(`CONSTRAINT ${table.name}_pkey `)) : close - 1;
    const added = uniques.map((index) => `    CONSTRAINT ${index.name} UNIQUE (${index.columns.join(", ")})`);
    const last = after + 1 === close;
    if (last) lines[after] = `${lines[after]},`;
    const block = added.map((line, i) => (i < added.length - 1 || !last ? `${line},` : line));
    lines.splice(after + 1, 0, ...block);
    return lines.join("\n");
}

/** The part of the table a line of the statement makes: `col:name`, `pk`, `fk:column`, `check:name`, `index:name`, `trigger:name`, `policy:name`, `rls`, `table`. */
export function lineOwners(table: PgTable, sql: string): (string | null)[] {
    const full = `${table.schema}.${table.name}`;
    let current: string | null = null;
    return sql.split("\n").map((line) => {
        if (!line.trim()) return (current = null);
        if (line.startsWith("CREATE TABLE") || line === ");" || line.startsWith(`COMMENT ON TABLE`)) return (current = "table");
        if (line.startsWith("CREATE VIEW") || line.startsWith("CREATE MATERIALIZED VIEW")) return (current = "table");
        const constraint = /^\s+CONSTRAINT (\w+) (PRIMARY KEY|FOREIGN KEY|CHECK|UNIQUE)/.exec(line);
        if (constraint) {
            const [, name, what] = constraint;
            if (what === "PRIMARY KEY") return "pk";
            if (what === "UNIQUE") return `index:${name}`;
            if (what === "CHECK") return `check:${name}`;
            return `fk:${name.replace(`${table.name}_`, "").replace(/_fkey$/, "")}`;
        }
        const column = table.columns.find((item) => line.startsWith(`    ${item.name} `));
        if (column && current === "table") return `col:${column.name}`;
        const index = /^CREATE (?:UNIQUE )?INDEX (\w+)/.exec(line);
        if (index) return (current = `index:${index[1]}`);
        const comment = new RegExp(`^COMMENT ON COLUMN ${full.replace(".", "\\.")}\\.(\\w+)`).exec(line);
        if (comment) return (current = `col:${comment[1]}`);
        const trigger = /^CREATE TRIGGER (\w+)/.exec(line);
        if (trigger) return (current = `trigger:${trigger[1]}`);
        if (/ENABLE ROW LEVEL SECURITY/.test(line)) return (current = "rls");
        const policy = /^CREATE POLICY "(.+?)"/.exec(line);
        if (policy) return (current = `policy:${policy[1]}`);
        return current;
    });
}

/** The ids a pointed part lights: a column lights its line, its comment and its foreign key; the primary key index lights `pk`. */
export function litIds(table: PgTable, id: string): string[] {
    if (id.startsWith("col:")) {
        const name = id.slice(4);
        return [id, `fk:${name}`, ...(table.primaryKey?.includes(name) ? ["pk"] : [])];
    }
    if (id === `index:${table.name}_pkey`) return ["pk", id];
    if (id === "keys") return ["pk", ...keysOut(table).map((key) => `fk:${key.column}`)];
    return [id];
}

// What is worth knowing about a table, in sentences (variant E leads with these, the others place them where they belong) ---

export type Note = { id: string; tone: "pending" | "attention" | "plain"; section: SectionId; text: Phrase };
export type SectionId = "columns" | "keys" | "indexes" | "checks" | "triggers" | "policies" | "size" | "code" | "query" | "reads";

export function notesOf(table: PgTable, where: Where): Note[] {
    const notes: Note[] = [];
    const sizes = sizesOf(table, where);
    if (pendingFor(table, where)) notes.push({ id: "migration", tone: "pending", section: "columns", text: ["A migration of this workspace adds the column ", { code: migration.column.name }, ". It is not applied to this database yet."] });
    if (table.kind === "table" && !table.primaryKey) notes.push({ id: "nokey", tone: "attention", section: "keys", text: ["No primary key, so nothing tells two rows apart for sure. Its rows show read only in the grid."] });
    if (table.kind === "table" && !table.rls) notes.push({ id: "rls", tone: "attention", section: "policies", text: ["Row level security is off: anyone with the project's anon key can read and change every row through the API."] });
    for (const item of sizes.indexes.filter((entry) => entry.index.scans === 0)) notes.push({ id: `unused:${item.index.name}`, tone: "attention", section: "indexes", text: [{ code: item.index.name }, ` was never used. It takes ${fmt.bytes(item.bytes)} and every write still updates it.`] });
    const vector = vectorIndexOf(table, where);
    if (vector) notes.push({ id: "vector", tone: "plain", section: "indexes", text: ["Vector search on ", { code: vector.column }, ` uses an ${vector.method} index with ${vector.distance.toLowerCase()} distance: a query must order by `, { code: `${vector.column} ${vector.operator} $1` }, " to use it."] });
    const inbound = keysIn(table);
    const cascades = inbound.filter((key) => key.onDelete === "cascade");
    if (cascades.length) notes.push({ id: "cascade", tone: "plain", section: "keys", text: ["Deleting a row here also deletes its rows in ", ...joinCodes(cascades.map((key) => key.table)), "."] });
    const blocks = keysOut(table).filter((key) => key.onDelete === "restrict" || key.onDelete === "no action");
    if (blocks.length) notes.push({ id: "restrict", tone: "plain", section: "keys", text: ["A row of ", ...joinCodes(blocks.map((key) => key.table)), " cannot be deleted while a row here points to it."] });
    for (const trigger of table.triggers) notes.push({ id: `trigger:${trigger.name}`, tone: "plain", section: "triggers", text: [`${triggerWhen(trigger)}, Postgres runs `, { code: trigger.function }, "."] });
    if (table.kind === "view") notes.push({ id: "view", tone: "plain", section: "query", text: ["A view stores nothing: it runs its query each time it is read, on ", ...joinCodes(readsFrom(table)), "."] });
    if (table.kind === "materialized view") notes.push({ id: "matview", tone: "plain", section: "query", text: ["It keeps the result of its query on disk until ", { code: `REFRESH MATERIALIZED VIEW ${table.name}` }, " runs again."] });
    if (!table.usedIn.length) notes.push({ id: "nocode", tone: "plain", section: "code", text: ["No file of the repository names this table."] });
    const order = { pending: 0, attention: 1, plain: 2 };
    return notes.sort((a, b) => order[a.tone] - order[b.tone]);
}

function joinCodes(items: string[]): Phrase {
    return items.flatMap((item, i): Phrase => [i === 0 ? "" : i === items.length - 1 ? " and " : ", ", { code: item, table: item }]).filter((part) => part !== "");
}

/** The one line each section folds to (variant E). */
export function summaryOf(table: PgTable, where: Where, section: SectionId): string {
    const sizes = sizesOf(table, where);
    switch (section) {
        case "columns": {
            const nullable = table.columns.filter((column) => column.nullable).length;
            return `${plural(table.columns.length, "column", "columns")}, ${nullable === 0 ? "none" : fmt.int(nullable)} can be NULL`;
        }
        case "keys": {
            const out = keysOut(table);
            const inbound = keysIn(table);
            const key = table.primaryKey ? `Primary key ${table.primaryKey.join(", ")}` : "No primary key";
            const points = out.length ? `points to ${[...new Set(out.map((item) => item.table))].join(", ")}` : "points nowhere";
            const pointed = inbound.length ? `${plural(new Set(inbound.map((item) => item.table)).size, "table points", "tables point")} here` : "nothing points here";
            return `${key}, ${points}, ${pointed}`;
        }
        case "indexes": {
            if (!table.indexes.length) return "None";
            const unused = table.indexes.filter((index) => index.scans === 0).length;
            return `${plural(table.indexes.length, "index", "indexes")}, ${fmt.bytes(sizes.indexBytes)}, ${unused ? `${unused === 1 ? "one" : fmt.int(unused)} never used` : table.indexes.length === 1 ? "used" : "all used"}`;
        }
        case "checks":
            return table.checks.length ? `${plural(table.checks.length, "check", "checks")}: ${table.checks.map((check) => checkWords(table, check.name)).join(", ")}` : "None";
        case "triggers":
            return table.triggers.length ? table.triggers.map((trigger) => `${triggerWhen(trigger).toLowerCase()}, ${trigger.function}`).join("; ").replace(/^./, (char) => char.toUpperCase()) : "None";
        case "policies":
            return table.rls ? `Row level security on, ${plural(table.policies.length, "policy", "policies")}${table.policies.length ? `: ${table.policies.map((policy) => commandWords[policy.command].toLowerCase()).join(", ")}` : ""}` : "Row level security off";
        case "size":
            return table.kind === "view" ? "Nothing on disk" : `${fmt.bytes(sizes.total)}: table ${fmt.bytes(sizes.table)}, indexes ${fmt.bytes(sizes.indexBytes)}`;
        case "code":
            return table.usedIn.length ? plural(table.usedIn.length, "file", "files") : "No file names it";
        case "query":
            return `Reads ${readsFrom(table).join(", ")}`;
        case "reads":
            return readsFrom(table).join(", ");
    }
}

/** The part of the table a pointer names: `col:status` is in the columns, `fk:created_by` in the keys. */
export function sectionOfPointer(pointer: string | null): SectionId | null {
    const head = pointer?.split(":")[0];
    return head === "col" ? "columns" : head === "pk" || head === "fk" || head === "in" ? "keys" : head === "index" ? "indexes" : head === "check" ? "checks" : head === "trigger" ? "triggers" : head === "policy" ? "policies" : null;
}

export const sectionTitle: Record<SectionId, string> = { columns: "Columns", keys: "Keys", indexes: "Indexes", checks: "Checks", triggers: "Triggers", policies: "Policies", size: "Size on disk", code: "In the code", query: "Its query", reads: "Reads from" };

/** The sections a table shows, in order. A view has no keys, checks, triggers or policies of its own. */
export function sectionsOf(table: PgTable): SectionId[] {
    if (table.kind === "view") return ["columns", "query", "code"];
    if (table.kind === "materialized view") return ["columns", "query", "indexes", "size", "code"];
    return ["columns", "keys", "indexes", "checks", "triggers", "policies", "size", "code"];
}

/** The page opens on what each `?state=` asks. `pointer` is the part shown first: a column, a key, an index. */
export type Initial = { selection: Selection; connection: ConnId; view: "structure" | "sql"; focus: SectionId | null; pointer: string | null };
export function initialOf(state: string | null): Initial {
    const table = (name: string): Selection => ({ kind: "table", name });
    const base: Initial = { selection: table("fights"), connection: "pg-local", view: "structure", focus: null, pointer: null };
    switch (state) {
        case "migration":
            return { ...base, selection: table("daily_totals") };
        case "sql":
            return { ...base, view: "sql" };
        case "keys":
            return { ...base, focus: "keys", pointer: "fk:created_by" };
        case "column":
            return { ...base, focus: "columns", pointer: "col:status" };
        case "indexes":
            return { ...base, focus: "indexes", pointer: "index:fights_status_ends_at_idx" };
        case "policies":
            return { ...base, focus: "policies", pointer: "policy:Members read their fights" };
        case "vector":
            return { ...base, selection: table("strava_activities"), focus: "indexes", pointer: "index:strava_activities_embedding_idx" };
        case "nokey":
            return { ...base, selection: table("webhook_events_log") };
        case "view":
            return { ...base, selection: table("fight_standings") };
        case "matview":
            return { ...base, selection: table("weekly_leaderboard") };
        case "production":
            return { ...base, connection: "pg-prod" };
        case "enum":
            return { ...base, selection: { kind: "enum", name: "fight_status" } };
        case "function":
            return { ...base, selection: { kind: "function", name: "is_fight_member" } };
        default:
            return base;
    }
}

export const pageStates = ["migration", "sql", "keys", "column", "indexes", "policies", "vector", "nokey", "view", "matview", "production", "enum", "function"];
