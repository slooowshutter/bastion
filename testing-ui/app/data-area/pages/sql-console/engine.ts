// What runs a statement on the fake Local Postgres: a small reader of SQL and an evaluator over the FitFight rows of
// data.ts, so a query typed in the console gives the rows it asks for, with Postgres's own errors. It also draws the
// plan of EXPLAIN from what it did, times the run the way the real tables would, and writes SQL from a sentence for
// "Ask in words". Writes change the rows in memory until the page reloads, as a transaction on Local would.

import { NOW, consoleHistory, costCapBytes, eventPartitions, explainPlan, modelVendor, pgRows, pricePerTiB, warehouseTables, type Cell, type Row } from "../../data";
import { schemaOf, tokenize, unquote, type STable, type Token } from "./logic";

export type ResultColumn = { name: string; type: string };
export type QueryResult = { columns: ResultColumn[]; rows: Row[] };
export type PlanNode = { id: number; parent: number | null; op: string; detail: string; rows: number; estimate: number; ms: number; loops: number };
export type Plan = { sql: string; totalMs: number; planningMs: number; nodes: PlanNode[] };
export type Outcome =
    | { kind: "rows"; sql: string; result: QueryResult; ms: number }
    | { kind: "write"; sql: string; message: string; ms: number; result: QueryResult | null }
    | { kind: "plan"; sql: string; plan: Plan; ms: number }
    | { kind: "error"; sql: string; message: string; hint?: string; position?: number; ms: number };

class SqlError extends Error {
    position?: number;
    hint?: string;
    constructor(message: string, position?: number, hint?: string) {
        super(message);
        this.position = position;
        this.hint = hint;
    }
}

// The rows of each table, read once and kept, so a write stays until the page reloads -------------------------------

const tableRows = new Map<string, Row[]>();
function rowsOf(table: STable): Row[] {
    const cached = tableRows.get(table.key);
    if (cached) return cached;
    const rows = table.hidden ? [] : pgRows(table.name, 0, table.estimate).rows.map((row) => ({ ...row }));
    tableRows.set(table.key, rows);
    return rows;
}

// Values ------------------------------------------------------------------------------------------------------------

type Interval = { interval: number; months: number };
type Value = Cell | Interval;
const isInterval = (value: Value): value is Interval => typeof value === "object" && value !== null && !Array.isArray(value) && "interval" in value && "months" in value;
const DAY = 86_400_000;
const isoTime = /^\d{4}-\d{2}-\d{2}(T|$)/;
const asTime = (value: Value): number | null => (typeof value === "string" && isoTime.test(value) ? Date.parse(value.length === 10 ? `${value}T00:00:00Z` : value) : null);
const iso = (ms: number) => new Date(ms).toISOString();

function parseInterval(text: string): Interval {
    let ms = 0;
    let months = 0;
    const units: Record<string, number> = { second: 1000, minute: 60_000, hour: 3_600_000, day: DAY, week: 7 * DAY };
    for (const [, amount, unit] of text.toLowerCase().matchAll(/(-?\d+(?:\.\d+)?)\s*(second|minute|hour|day|week|month|year|mon|s|min|h|d)s?/g)) {
        const n = Number(amount);
        const name = unit === "s" ? "second" : unit === "min" ? "minute" : unit === "h" ? "hour" : unit === "d" ? "day" : unit === "mon" ? "month" : unit;
        if (name === "month") months += n;
        else if (name === "year") months += n * 12;
        else ms += n * (units[name] ?? 0);
    }
    return { interval: ms, months };
}
function addInterval(time: number, interval: Interval, sign: 1 | -1): number {
    const date = new Date(time + sign * interval.interval);
    if (interval.months) date.setUTCMonth(date.getUTCMonth() + sign * interval.months);
    return date.getTime();
}

function compare(a: Value, b: Value): number {
    if (a === null || a === undefined) return b === null || b === undefined ? 0 : 1;
    if (b === null || b === undefined) return -1;
    if (typeof a === "number" && typeof b === "number") return a - b;
    const ta = asTime(a);
    const tb = asTime(b);
    if (ta !== null && tb !== null) return ta - tb;
    if (typeof a === "boolean" && typeof b === "boolean") return Number(a) - Number(b);
    if (typeof a === "number" && typeof b === "string" && b.trim() !== "" && !Number.isNaN(Number(b))) return a - Number(b);
    if (typeof b === "number" && typeof a === "string" && a.trim() !== "" && !Number.isNaN(Number(a))) return Number(a) - b;
    return String(a) < String(b) ? -1 : String(a) > String(b) ? 1 : 0;
}
const equal = (a: Value, b: Value) => (a === null || b === null ? null : compare(a, b) === 0);

// Expressions -----------------------------------------------------------------------------------------------------

type Expr =
    | { k: "lit"; v: Value }
    | { k: "col"; q: string | null; name: string; at: number }
    | { k: "star"; q: string | null }
    | { k: "fn"; name: string; args: Expr[]; distinct: boolean; star: boolean; filter: Expr | null; over: { partition: Expr[]; order: OrderItem[] } | null; at: number }
    | { k: "bin"; op: string; a: Expr; b: Expr }
    | { k: "not"; a: Expr }
    | { k: "neg"; a: Expr }
    | { k: "is"; a: Expr; not: boolean; what: "null" | "true" | "false" }
    | { k: "in"; a: Expr; list: Expr[] | null; sub: Select | null; not: boolean }
    | { k: "like"; a: Expr; b: Expr; not: boolean; ci: boolean }
    | { k: "between"; a: Expr; lo: Expr; hi: Expr; not: boolean }
    | { k: "cast"; a: Expr; type: string }
    | { k: "json"; a: Expr; key: Expr; text: boolean }
    | { k: "case"; subject: Expr | null; whens: [Expr, Expr][]; otherwise: Expr | null }
    | { k: "sub"; select: Select }
    | { k: "exists"; select: Select };
type OrderItem = { expr: Expr; desc: boolean; nulls: "first" | "last" | null };
type SelectItem = { expr: Expr; alias: string | null; text: string };
type FromItem = { table: STable | null; sub: Select | null; name: string; alias: string; at: number; join: "inner" | "left" | "cross" | null; on: Expr | null };
type Select = { kind: "select"; ctes: { name: string; select: Select }[]; distinct: boolean; items: SelectItem[]; from: FromItem[]; where: Expr | null; groupBy: Expr[]; having: Expr | null; orderBy: OrderItem[]; limit: number | null; offset: number };
type Write = { kind: "update" | "delete" | "insert"; target: FromItem; sets: { column: string; expr: Expr }[]; where: Expr | null; returning: SelectItem[]; columns: string[]; values: Expr[][] };
type Statement = { explain: boolean; analyze: boolean; body: Select | Write };

const aggregates = new Set(["count", "sum", "avg", "min", "max", "string_agg", "jsonb_agg", "array_agg", "bool_and", "bool_or", "json_agg"]);
const windowOnly = new Set(["rank", "row_number", "dense_rank"]);

class Parser {
    private i = 0;
    private ctes = new Map<string, Select>();
    private tokens: Token[];
    private text: string;
    constructor(tokens: Token[], text: string) {
        this.tokens = tokens;
        this.text = text;
    }
    private peek(offset = 0): Token | undefined {
        return this.tokens[this.i + offset];
    }
    private up(offset = 0): string {
        const token = this.peek(offset);
        return token?.kind === "word" ? token.text.toUpperCase() : "";
    }
    private eat(word: string): boolean {
        if (this.up() === word) {
            this.i++;
            return true;
        }
        return false;
    }
    private eatText(text: string): boolean {
        if (this.peek()?.text === text) {
            this.i++;
            return true;
        }
        return false;
    }
    private fail(): SqlError {
        const token = this.peek();
        return new SqlError(token ? `syntax error at or near "${token.text}"` : "syntax error at end of input", token?.from ?? this.text.length);
    }
    private expect(word: string) {
        if (!this.eat(word)) throw this.fail();
    }
    private expectText(text: string) {
        if (!this.eatText(text)) throw this.fail();
    }
    private name(): string {
        const token = this.peek();
        if (!token || (token.kind !== "word" && token.kind !== "quoted")) throw this.fail();
        this.i++;
        return token.kind === "quoted" ? unquote(token.text) : token.text.toLowerCase();
    }
    done(): boolean {
        while (this.peek()?.text === ";") this.i++;
        return this.i >= this.tokens.length;
    }

    statement(): Statement {
        const explain = this.eat("EXPLAIN");
        const analyze = explain && this.eat("ANALYZE");
        if (explain) while (this.eatText("(")) while (!this.eatText(")") && this.peek()) this.i++;
        const word = this.up();
        let body: Select | Write;
        if (word === "SELECT" || word === "WITH") body = this.select();
        else if (word === "UPDATE" || word === "DELETE" || word === "INSERT") body = this.write();
        else throw this.fail();
        if (!this.done()) throw this.fail();
        return { explain, analyze, body };
    }

    select(): Select {
        const ctes: { name: string; select: Select }[] = [];
        if (this.eat("WITH")) {
            this.eat("RECURSIVE");
            do {
                const name = this.name();
                this.expect("AS");
                this.expectText("(");
                const select = this.select();
                this.expectText(")");
                ctes.push({ name, select });
                this.ctes.set(name, select);
            } while (this.eatText(","));
        }
        this.expect("SELECT");
        const distinct = this.eat("DISTINCT");
        const items: SelectItem[] = [];
        do items.push(this.selectItem());
        while (this.eatText(","));
        const from: FromItem[] = [];
        if (this.eat("FROM")) {
            from.push(this.fromItem(null));
            for (;;) {
                if (this.eatText(",")) {
                    from.push({ ...this.fromItem("cross") });
                    continue;
                }
                let join: FromItem["join"] = null;
                if (this.eat("JOIN") || (this.eat("INNER") && (this.expect("JOIN"), true))) join = "inner";
                else if (this.eat("LEFT")) {
                    this.eat("OUTER");
                    this.expect("JOIN");
                    join = "left";
                } else if (this.eat("CROSS")) {
                    this.expect("JOIN");
                    join = "cross";
                }
                if (!join) break;
                const item = this.fromItem(join);
                if (join !== "cross") {
                    this.expect("ON");
                    item.on = this.expr();
                }
                from.push(item);
            }
        }
        const where = this.eat("WHERE") ? this.expr() : null;
        const groupBy: Expr[] = [];
        if (this.eat("GROUP")) {
            this.expect("BY");
            do groupBy.push(this.expr());
            while (this.eatText(","));
        }
        const having = this.eat("HAVING") ? this.expr() : null;
        const orderBy = this.eat("ORDER") ? (this.expect("BY"), this.orderItems()) : [];
        let limit: number | null = null;
        let offset = 0;
        for (;;) {
            if (this.eat("LIMIT")) {
                if (this.eat("ALL")) limit = null;
                else limit = this.integer();
            } else if (this.eat("OFFSET")) offset = this.integer();
            else break;
        }
        return { kind: "select", ctes, distinct, items, from, where, groupBy, having, orderBy, limit, offset };
    }
    private integer(): number {
        const token = this.peek();
        if (token?.kind !== "number") throw this.fail();
        this.i++;
        return Math.floor(Number(token.text));
    }
    private orderItems(): OrderItem[] {
        const items: OrderItem[] = [];
        do {
            const expr = this.expr();
            const desc = this.eat("DESC") ? true : (this.eat("ASC"), false);
            let nulls: OrderItem["nulls"] = null;
            if (this.eat("NULLS")) nulls = this.eat("FIRST") ? "first" : (this.expect("LAST"), "last");
            items.push({ expr, desc, nulls });
        } while (this.eatText(","));
        return items;
    }
    private selectItem(): SelectItem {
        const start = this.peek()?.from ?? 0;
        if (this.peek()?.text === "*") {
            this.i++;
            return { expr: { k: "star", q: null }, alias: null, text: "*" };
        }
        if ((this.peek()?.kind === "word" || this.peek()?.kind === "quoted") && this.peek(1)?.text === "." && this.peek(2)?.text === "*") {
            const q = this.name();
            this.i += 2;
            return { expr: { k: "star", q }, alias: null, text: `${q}.*` };
        }
        const expr = this.expr();
        const end = this.tokens[this.i - 1]?.to ?? start;
        let alias: string | null = null;
        if (this.eat("AS")) alias = this.name();
        else if (this.peek()?.kind === "word" && !["FROM", "WHERE", "GROUP", "ORDER", "LIMIT", "HAVING", "OFFSET", "UNION", "INTO"].includes(this.up())) alias = this.name();
        else if (this.peek()?.kind === "quoted") alias = this.name();
        return { expr, alias, text: this.text.slice(start, end) };
    }
    private fromItem(join: FromItem["join"]): FromItem {
        const at = this.peek()?.from ?? 0;
        if (this.eatText("(")) {
            const sub = this.select();
            this.expectText(")");
            this.eat("AS");
            const alias = this.name();
            return { table: null, sub, name: alias, alias, at, join, on: null };
        }
        const parts = [this.name()];
        while (this.peek()?.text === "." && (this.peek(1)?.kind === "word" || this.peek(1)?.kind === "quoted")) {
            this.i++;
            parts.push(this.name());
        }
        const written = parts.join(".");
        const cte = parts.length === 1 ? this.ctes.get(parts[0]) : undefined;
        const schema = schemaOf("postgres");
        const table = cte ? null : schema.tables.find((item) => item.key === written || (parts.length === 1 && !item.hidden && item.name === written) || (parts[0] === "public" && item.name === parts[1])) ?? null;
        if (!cte && !table) throw new SqlError(`relation "${written}" does not exist`, at);
        this.eat("AS");
        let alias = parts[parts.length - 1];
        if (this.peek()?.kind === "word" && !["WHERE", "JOIN", "LEFT", "INNER", "CROSS", "ON", "GROUP", "ORDER", "LIMIT", "OFFSET", "HAVING", "SET", "RETURNING", "UNION"].includes(this.up())) alias = this.name();
        return { table, sub: cte ?? null, name: written, alias, at, join, on: null };
    }
    private write(): Write {
        if (this.eat("UPDATE")) {
            const target = this.fromItem(null);
            this.expect("SET");
            const sets: Write["sets"] = [];
            do {
                const column = this.name();
                this.expectText("=");
                sets.push({ column, expr: this.expr() });
            } while (this.eatText(","));
            const where = this.eat("WHERE") ? this.expr() : null;
            const returning = this.returning();
            return { kind: "update", target, sets, where, returning, columns: [], values: [] };
        }
        if (this.eat("DELETE")) {
            this.expect("FROM");
            const target = this.fromItem(null);
            const where = this.eat("WHERE") ? this.expr() : null;
            return { kind: "delete", target, sets: [], where, returning: this.returning(), columns: [], values: [] };
        }
        this.expect("INSERT");
        this.expect("INTO");
        const target = this.fromItem(null);
        const columns: string[] = [];
        if (this.eatText("(")) {
            do columns.push(this.name());
            while (this.eatText(","));
            this.expectText(")");
        }
        this.expect("VALUES");
        const values: Expr[][] = [];
        do {
            this.expectText("(");
            const row: Expr[] = [];
            do row.push(this.expr());
            while (this.eatText(","));
            this.expectText(")");
            values.push(row);
        } while (this.eatText(","));
        if (this.eat("ON")) {
            this.expect("CONFLICT");
            while (this.peek() && this.up() !== "RETURNING" && this.peek()?.text !== ";") this.i++;
        }
        return { kind: "insert", target, sets: [], where: null, returning: this.returning(), columns, values };
    }
    private returning(): SelectItem[] {
        const items: SelectItem[] = [];
        if (this.eat("RETURNING")) do items.push(this.selectItem());
        while (this.eatText(","));
        return items;
    }

    expr(): Expr {
        let a = this.and();
        while (this.eat("OR")) a = { k: "bin", op: "OR", a, b: this.and() };
        return a;
    }
    private and(): Expr {
        let a = this.not();
        while (this.eat("AND")) a = { k: "bin", op: "AND", a, b: this.not() };
        return a;
    }
    private not(): Expr {
        if (this.eat("NOT")) return { k: "not", a: this.not() };
        return this.comparison();
    }
    private comparison(): Expr {
        const a = this.additive();
        const op = this.peek()?.text ?? "";
        if (["=", "<>", "!=", "<", ">", "<=", ">="].includes(op)) {
            this.i++;
            return { k: "bin", op: op === "!=" ? "<>" : op, a, b: this.additive() };
        }
        if (this.eat("IS")) {
            const not = this.eat("NOT");
            if (this.eat("NULL")) return { k: "is", a, not, what: "null" };
            if (this.eat("TRUE")) return { k: "is", a, not, what: "true" };
            if (this.eat("FALSE")) return { k: "is", a, not, what: "false" };
            throw this.fail();
        }
        const not = this.up() === "NOT" && ["IN", "LIKE", "ILIKE", "BETWEEN"].includes(this.up(1)) ? (this.i++, true) : false;
        if (this.eat("IN")) {
            this.expectText("(");
            if (this.up() === "SELECT") {
                const sub = this.select();
                this.expectText(")");
                return { k: "in", a, list: null, sub, not };
            }
            const list: Expr[] = [];
            do list.push(this.expr());
            while (this.eatText(","));
            this.expectText(")");
            return { k: "in", a, list, sub: null, not };
        }
        if (this.eat("LIKE")) return { k: "like", a, b: this.additive(), not, ci: false };
        if (this.eat("ILIKE")) return { k: "like", a, b: this.additive(), not, ci: true };
        if (this.eat("BETWEEN")) {
            const lo = this.additive();
            this.expect("AND");
            return { k: "between", a, lo, hi: this.additive(), not };
        }
        return a;
    }
    private additive(): Expr {
        let a = this.multiplicative();
        for (;;) {
            const op = this.peek()?.text;
            if (op === "+" || op === "-" || op === "||") {
                this.i++;
                a = { k: "bin", op, a, b: this.multiplicative() };
            } else return a;
        }
    }
    private multiplicative(): Expr {
        let a = this.unary();
        for (;;) {
            const op = this.peek()?.text;
            if (op === "*" || op === "/" || op === "%") {
                this.i++;
                a = { k: "bin", op, a, b: this.unary() };
            } else return a;
        }
    }
    private unary(): Expr {
        if (this.eatText("-")) return { k: "neg", a: this.unary() };
        return this.postfix();
    }
    private postfix(): Expr {
        let a = this.primary();
        for (;;) {
            if (this.eatText("::")) a = { k: "cast", a, type: this.typeName() };
            else if (this.peek()?.text === "->" || this.peek()?.text === "->>") {
                const text = this.peek()?.text === "->>";
                this.i++;
                a = { k: "json", a, key: this.primary(), text };
            } else return a;
        }
    }
    private typeName(): string {
        let type = this.name();
        if (this.eatText("(")) {
            while (!this.eatText(")") && this.peek()) this.i++;
        }
        if (this.up() === "WITH" && this.up(1) === "TIME") {
            this.i += 3;
            type += " with time zone";
        }
        return type;
    }
    private primary(): Expr {
        const token = this.peek();
        if (!token) throw this.fail();
        if (token.kind === "number") {
            this.i++;
            return { k: "lit", v: Number(token.text) };
        }
        if (token.kind === "string") {
            if (!token.closed) throw new SqlError(`unterminated quoted string at or near "${token.text}"`, token.from);
            this.i++;
            return { k: "lit", v: unquote(token.text).replace(/''/g, "'") };
        }
        if (token.text === "(") {
            this.i++;
            if (this.up() === "SELECT" || this.up() === "WITH") {
                const select = this.select();
                this.expectText(")");
                return { k: "sub", select };
            }
            const inner = this.expr();
            this.expectText(")");
            return inner;
        }
        if (token.text === "*") {
            this.i++;
            return { k: "star", q: null };
        }
        if (token.kind !== "word" && token.kind !== "quoted") throw this.fail();
        const word = this.up();
        if (word === "NULL") return (this.i++, { k: "lit", v: null });
        if (word === "TRUE" || word === "FALSE") return (this.i++, { k: "lit", v: word === "TRUE" });
        if (word === "INTERVAL") {
            this.i++;
            const text = this.peek();
            if (text?.kind !== "string") throw this.fail();
            this.i++;
            return { k: "lit", v: parseInterval(unquote(text.text)) };
        }
        if (word === "CURRENT_DATE") return (this.i++, { k: "lit", v: iso(NOW).slice(0, 10) });
        if (word === "CURRENT_TIMESTAMP") return (this.i++, { k: "lit", v: iso(NOW) });
        if (word === "EXISTS") {
            this.i++;
            this.expectText("(");
            const select = this.select();
            this.expectText(")");
            return { k: "exists", select };
        }
        if (word === "CASE") {
            this.i++;
            const subject = this.up() === "WHEN" ? null : this.expr();
            const whens: [Expr, Expr][] = [];
            while (this.eat("WHEN")) {
                const when = this.expr();
                this.expect("THEN");
                whens.push([when, this.expr()]);
            }
            const otherwise = this.eat("ELSE") ? this.expr() : null;
            this.expect("END");
            return { k: "case", subject, whens, otherwise };
        }
        if (word === "CAST") {
            this.i++;
            this.expectText("(");
            const a = this.expr();
            this.expect("AS");
            const type = this.typeName();
            this.expectText(")");
            return { k: "cast", a, type };
        }
        const at = token.from;
        const first = this.name();
        if (this.peek()?.text === "(" && token.kind === "word") {
            this.i++;
            const distinct = this.eat("DISTINCT");
            let star = false;
            const args: Expr[] = [];
            if (this.eatText("*")) star = true;
            else if (!this.eatText(")"))
                do args.push(this.expr());
                while (this.eatText(","));
            if (star || args.length || this.tokens[this.i - 1]?.text !== ")") this.expectText(")");
            let filter: Expr | null = null;
            if (this.eat("FILTER")) {
                this.expectText("(");
                this.expect("WHERE");
                filter = this.expr();
                this.expectText(")");
            }
            let over: { partition: Expr[]; order: OrderItem[] } | null = null;
            if (this.eat("OVER")) {
                this.expectText("(");
                const partition: Expr[] = [];
                if (this.eat("PARTITION")) {
                    this.expect("BY");
                    do partition.push(this.expr());
                    while (this.eatText(","));
                }
                const order = this.eat("ORDER") ? (this.expect("BY"), this.orderItems()) : [];
                this.expectText(")");
                over = { partition, order };
            }
            return { k: "fn", name: first, args, distinct, star, filter, over, at };
        }
        if (this.peek()?.text === "." && (this.peek(1)?.kind === "word" || this.peek(1)?.kind === "quoted")) {
            this.i++;
            return { k: "col", q: first, name: this.name(), at };
        }
        return { k: "col", q: null, name: first, at };
    }
}

// Evaluation ------------------------------------------------------------------------------------------------------

type Scope = { alias: string; columns: string[]; types: Map<string, string>; table: STable | null };
type Env = { rows: Map<string, Row | null>; scopes: Scope[]; group: Env[] | null; outer: Env | null; windows: Map<Expr, Value> | null; aliases: Map<string, Value> | null };
type Stats = { scanned: { table: STable; rows: number; filtered: number; index: string | null; filter: string }[]; joins: { rows: number; cond: string }[]; whereRows: number; groups: number | null; sorted: number | null; output: number; textOps: number };

function resolveColumn(env: Env, q: string | null, name: string, at: number): Value {
    for (let scope: Env | null = env; scope; scope = scope.outer) {
        if (!q && scope.aliases?.has(name)) return scope.aliases.get(name) ?? null;
        const matches = scope.scopes.filter((item) => (!q || item.alias === q) && item.columns.includes(name));
        if (q && !scope.scopes.some((item) => item.alias === q)) {
            if (scope.outer) continue;
            throw new SqlError(`missing FROM-clause entry for table "${q}"`, at);
        }
        if (matches.length > 1) throw new SqlError(`column reference "${name}" is ambiguous`, at, `It is a column of ${matches.map((item) => item.alias).join(" and ")}: write ${matches[0].alias}.${name}.`);
        if (matches.length === 1) return scope.rows.get(matches[0].alias)?.[name] ?? null;
    }
    const near = env.scopes.flatMap((scope) => scope.columns.map((column) => `${scope.alias}.${column}`)).find((full) => full.split(".")[1].startsWith(name.slice(0, 3)));
    throw new SqlError(q ? `column ${q}.${name} does not exist` : `column "${name}" does not exist`, at, near ? `Perhaps you meant to reference the column "${near}".` : undefined);
}

function truthy(value: Value): boolean {
    return value === true;
}

function evaluate(expr: Expr, env: Env, stats: Stats): Value {
    switch (expr.k) {
        case "lit":
            return expr.v;
        case "col":
            return resolveColumn(env, expr.q, expr.name, expr.at);
        case "star":
            return null;
        case "not": {
            const value = evaluate(expr.a, env, stats);
            return value === null ? null : !truthy(value);
        }
        case "neg": {
            const value = evaluate(expr.a, env, stats);
            return typeof value === "number" ? -value : null;
        }
        case "is": {
            const value = evaluate(expr.a, env, stats);
            const hit = expr.what === "null" ? value === null || value === undefined : expr.what === "true" ? value === true : value === false;
            return expr.not ? !hit : hit;
        }
        case "in": {
            const value = evaluate(expr.a, env, stats);
            if (value === null) return null;
            const list = expr.list ? expr.list.map((item) => evaluate(item, env, stats)) : runSelect(expr.sub as Select, stats, env).rows.map((row) => Object.values(row)[0] as Value);
            const hit = list.some((item) => equal(value, item));
            return expr.not ? !hit : hit;
        }
        case "like": {
            stats.textOps++;
            const value = evaluate(expr.a, env, stats);
            const pattern = evaluate(expr.b, env, stats);
            if (value === null || pattern === null) return null;
            const regex = new RegExp(`^${String(pattern).replace(/[.+?^${}()|[\]\\]/g, "\\$&").replace(/%/g, "[\\s\\S]*").replace(/_/g, ".")}$`, expr.ci ? "i" : "");
            const hit = regex.test(String(value));
            return expr.not ? !hit : hit;
        }
        case "between": {
            const value = evaluate(expr.a, env, stats);
            const hit = compare(value, evaluate(expr.lo, env, stats)) >= 0 && compare(value, evaluate(expr.hi, env, stats)) <= 0;
            return value === null ? null : expr.not ? !hit : hit;
        }
        case "cast":
            return cast(evaluate(expr.a, env, stats), expr.type);
        case "json": {
            stats.textOps++;
            const value = evaluate(expr.a, env, stats);
            const key = evaluate(expr.key, env, stats);
            if (value === null || typeof value !== "object" || key === null) return null;
            const inner = Array.isArray(value) ? value[Number(key)] : (value as Record<string, unknown>)[String(key)];
            if (inner === undefined || inner === null) return null;
            return expr.text ? (typeof inner === "object" ? JSON.stringify(inner) : String(inner)) : (inner as Cell);
        }
        case "case": {
            const subject = expr.subject ? evaluate(expr.subject, env, stats) : null;
            for (const [when, then] of expr.whens) {
                const hit = expr.subject ? equal(subject, evaluate(when, env, stats)) : truthy(evaluate(when, env, stats));
                if (hit) return evaluate(then, env, stats);
            }
            return expr.otherwise ? evaluate(expr.otherwise, env, stats) : null;
        }
        case "sub": {
            const result = runSelect(expr.select, stats, env);
            if (result.rows.length > 1) throw new SqlError("more than one row returned by a subquery used as an expression");
            return result.rows.length ? (Object.values(result.rows[0])[0] as Value) : null;
        }
        case "exists":
            return runSelect(expr.select, stats, env).rows.length > 0;
        case "bin":
            return binary(expr, env, stats);
        case "fn":
            return call(expr, env, stats);
    }
}

function binary(expr: Extract<Expr, { k: "bin" }>, env: Env, stats: Stats): Value {
    if (expr.op === "AND") {
        const a = evaluate(expr.a, env, stats);
        if (a === false) return false;
        const b = evaluate(expr.b, env, stats);
        return a === null || b === null ? (b === false ? false : null) : truthy(a) && truthy(b);
    }
    if (expr.op === "OR") {
        const a = evaluate(expr.a, env, stats);
        if (a === true) return true;
        const b = evaluate(expr.b, env, stats);
        return a === null || b === null ? (b === true ? true : null) : truthy(a) || truthy(b);
    }
    const a = evaluate(expr.a, env, stats);
    const b = evaluate(expr.b, env, stats);
    if (a === null || b === null) return null;
    switch (expr.op) {
        case "=":
            return compare(a, b) === 0;
        case "<>":
            return compare(a, b) !== 0;
        case "<":
            return compare(a, b) < 0;
        case ">":
            return compare(a, b) > 0;
        case "<=":
            return compare(a, b) <= 0;
        case ">=":
            return compare(a, b) >= 0;
        case "||":
            return `${a}${b}`;
    }
    const ta = asTime(a);
    if (ta !== null && isInterval(b)) {
        const time = addInterval(ta, b, expr.op === "-" ? -1 : 1);
        return typeof a === "string" && a.length === 10 ? iso(time) : iso(time);
    }
    if (ta !== null && typeof b === "number" && (expr.op === "+" || expr.op === "-")) return iso(ta + (expr.op === "-" ? -b : b) * DAY).slice(0, 10);
    const tb = asTime(b);
    if (ta !== null && tb !== null && expr.op === "-") {
        const days = (ta - tb) / DAY;
        return typeof a === "string" && a.length === 10 ? Math.round(days) : { interval: ta - tb, months: 0 };
    }
    const x = Number(a);
    const y = Number(b);
    if (Number.isNaN(x) || Number.isNaN(y)) throw new SqlError(`operator does not exist: ${typeof a} ${expr.op} ${typeof b}`);
    switch (expr.op) {
        case "+":
            return x + y;
        case "-":
            return x - y;
        case "*":
            return x * y;
        case "/":
            if (y === 0) throw new SqlError("division by zero");
            return Number.isInteger(x) && Number.isInteger(y) ? Math.trunc(x / y) : x / y;
        case "%":
            return x % y;
    }
    return null;
}

function cast(value: Value, type: string): Value {
    if (value === null) return null;
    const t = type.toLowerCase();
    if (t === "date") {
        const time = asTime(value);
        return time === null ? value : iso(time).slice(0, 10);
    }
    if (t.startsWith("timestamp")) {
        const time = asTime(value);
        return time === null ? value : iso(time);
    }
    if (["int", "integer", "bigint", "smallint", "int4", "int8"].includes(t)) return Math.trunc(Number(value));
    if (["numeric", "float", "float8", "real", "double", "decimal"].includes(t)) return Number(value);
    if (t === "text" || t === "varchar") return typeof value === "object" ? JSON.stringify(value) : String(value);
    if (t === "interval") return parseInterval(String(value));
    if (t === "boolean" || t === "bool") return value === true || value === "true" || value === "t";
    if (t === "jsonb" || t === "json") return typeof value === "string" ? (JSON.parse(value) as Cell) : (value as Cell);
    return value;
}

function truncate(field: string, time: number): string {
    const date = new Date(time);
    const f = field.toLowerCase();
    if (f === "year") return iso(Date.UTC(date.getUTCFullYear(), 0, 1));
    if (f === "month") return iso(Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), 1));
    if (f === "week") {
        const day = (date.getUTCDay() + 6) % 7;
        return iso(Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate() - day));
    }
    if (f === "day") return iso(Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate()));
    if (f === "hour") return iso(Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate(), date.getUTCHours()));
    if (f === "minute") return iso(Math.floor(time / 60_000) * 60_000);
    throw new SqlError(`unit "${field}" not recognized for type timestamp with time zone`);
}

function aggregate(expr: Extract<Expr, { k: "fn" }>, env: Env, stats: Stats): Value {
    const rows = env.group ?? [env];
    const kept = expr.filter ? rows.filter((row) => truthy(evaluate(expr.filter as Expr, row, stats))) : rows;
    const name = expr.name.toLowerCase();
    if (name === "count" && expr.star) return kept.length;
    let values = kept.map((row) => (expr.args[0] ? evaluate(expr.args[0], row, stats) : null));
    if (expr.distinct) values = values.filter((value, index) => values.findIndex((other) => compare(other, value) === 0) === index);
    const present = values.filter((value) => value !== null && value !== undefined);
    switch (name) {
        case "count":
            return present.length;
        case "sum":
            return present.length ? present.reduce<number>((sum, value) => sum + Number(value), 0) : null;
        case "avg":
            return present.length ? Math.round((present.reduce<number>((sum, value) => sum + Number(value), 0) / present.length) * 10_000) / 10_000 : null;
        case "min":
            return present.length ? present.reduce((low, value) => (compare(value, low) < 0 ? value : low)) : null;
        case "max":
            return present.length ? present.reduce((high, value) => (compare(value, high) > 0 ? value : high)) : null;
        case "bool_and":
            return present.length ? present.every((value) => value === true) : null;
        case "bool_or":
            return present.length ? present.some((value) => value === true) : null;
        case "string_agg": {
            const separator = expr.args[1] ? String(evaluate(expr.args[1], rows[0] ?? env, stats)) : ",";
            return present.length ? present.map(String).join(separator) : null;
        }
        default:
            return present.length ? (present as Cell[]) : null;
    }
}

function call(expr: Extract<Expr, { k: "fn" }>, env: Env, stats: Stats): Value {
    const name = expr.name.toLowerCase();
    if (expr.over) {
        if (!env.windows?.has(expr)) throw new SqlError(`window functions are not allowed here`, expr.at);
        return env.windows.get(expr) ?? null;
    }
    if (windowOnly.has(name)) throw new SqlError(`window function ${name} requires an OVER clause`, expr.at);
    if (aggregates.has(name)) {
        if (!env.group) throw new SqlError(`aggregate functions are not allowed here`, expr.at);
        return aggregate(expr, env, stats);
    }
    const args = expr.args.map((arg) => evaluate(arg, env, stats));
    switch (name) {
        case "now":
        case "statement_timestamp":
        case "transaction_timestamp":
            return iso(NOW);
        case "coalesce":
            return args.find((value) => value !== null && value !== undefined) ?? null;
        case "nullif":
            return equal(args[0], args[1]) ? null : args[0];
        case "lower":
            return args[0] === null ? null : String(args[0]).toLowerCase();
        case "upper":
            return args[0] === null ? null : String(args[0]).toUpperCase();
        case "length":
        case "char_length":
            return args[0] === null ? null : String(args[0]).length;
        case "round":
            return args[0] === null ? null : Number(Number(args[0]).toFixed(Number(args[1] ?? 0)));
        case "abs":
            return args[0] === null ? null : Math.abs(Number(args[0]));
        case "greatest":
            return args.filter((value) => value !== null).reduce<Value>((high, value) => (high === null || compare(value, high) > 0 ? value : high), null);
        case "least":
            return args.filter((value) => value !== null).reduce<Value>((low, value) => (low === null || compare(value, low) < 0 ? value : low), null);
        case "concat":
            return args.map((value) => (value === null ? "" : String(value))).join("");
        case "left":
            return args[0] === null ? null : String(args[0]).slice(0, Number(args[1]));
        case "date_trunc": {
            const time = asTime(args[1] as Value);
            return time === null ? null : truncate(String(args[0]), time);
        }
        case "date_part":
        case "extract": {
            const time = asTime(args[1] as Value);
            if (time === null) return null;
            const date = new Date(time);
            const field = String(args[0]).toLowerCase();
            return field === "year" ? date.getUTCFullYear() : field === "month" ? date.getUTCMonth() + 1 : field === "day" ? date.getUTCDate() : field === "dow" ? date.getUTCDay() : field === "hour" ? date.getUTCHours() : field === "epoch" ? time / 1000 : null;
        }
        case "to_char": {
            const time = asTime(args[0] as Value);
            if (time === null) return args[0] === null ? null : String(args[0]);
            const date = new Date(time);
            const pad = (n: number) => String(n).padStart(2, "0");
            return String(args[1] ?? "YYYY-MM-DD")
                .replace("YYYY", String(date.getUTCFullYear()))
                .replace("MM", pad(date.getUTCMonth() + 1))
                .replace("DD", pad(date.getUTCDate()))
                .replace("HH24", pad(date.getUTCHours()))
                .replace("MI", pad(date.getUTCMinutes()))
                .replace("Dy", date.toLocaleDateString("en-GB", { weekday: "short", timeZone: "UTC" }))
                .replace("Mon", date.toLocaleDateString("en-GB", { month: "short", timeZone: "UTC" }));
        }
        case "age": {
            const a = asTime(args.length > 1 ? (args[0] as Value) : iso(NOW));
            const b = asTime(args.length > 1 ? (args[1] as Value) : (args[0] as Value));
            return a === null || b === null ? null : { interval: a - b, months: 0 };
        }
        case "gen_random_uuid":
            return "9b2f4c1e-3a7d-4e10-8c55-1f6d0e2a7b44";
        case "jsonb_build_object":
        case "json_build_object": {
            const object: Record<string, unknown> = {};
            for (let i = 0; i + 1 < args.length; i += 2) object[String(args[i])] = args[i + 1];
            return object;
        }
        case "jsonb_array_length":
            return Array.isArray(args[0]) ? args[0].length : null;
        case "is_fight_member":
        case "shares_a_fight":
            return false;
        case "people_synced_per_day":
        case "fights_started_per_day":
        case "upsert_daily_total":
        case "remove_activity_from_total":
            return null;
    }
    throw new SqlError(`function ${expr.name}(${args.map((value) => (value === null ? "unknown" : typeof value === "number" ? "integer" : asTime(value) !== null ? "timestamp with time zone" : "text")).join(", ")}) does not exist`, expr.at, "No function matches the given name and argument types. You might need to add explicit type casts.");
}

function containsAggregate(expr: Expr): boolean {
    switch (expr.k) {
        case "fn":
            return (!expr.over && aggregates.has(expr.name.toLowerCase())) || expr.args.some(containsAggregate);
        case "bin":
            return containsAggregate(expr.a) || containsAggregate(expr.b);
        case "not":
        case "neg":
        case "is":
        case "cast":
            return containsAggregate(expr.a);
        case "json":
            return containsAggregate(expr.a);
        case "case":
            return expr.whens.some(([a, b]) => containsAggregate(a) || containsAggregate(b)) || (expr.otherwise ? containsAggregate(expr.otherwise) : false);
        case "like":
            return containsAggregate(expr.a) || containsAggregate(expr.b);
        case "between":
            return containsAggregate(expr.a);
        case "in":
            return containsAggregate(expr.a);
        default:
            return false;
    }
}
function windowsIn(expr: Expr, out: Extract<Expr, { k: "fn" }>[] = []): Extract<Expr, { k: "fn" }>[] {
    if (expr.k === "fn") {
        if (expr.over) out.push(expr);
        expr.args.forEach((arg) => windowsIn(arg, out));
    } else if (expr.k === "bin") {
        windowsIn(expr.a, out);
        windowsIn(expr.b, out);
    } else if (expr.k === "cast" || expr.k === "not" || expr.k === "neg") windowsIn(expr.a, out);
    return out;
}

/** The single-table conditions of a WHERE, for the plan: `f.status = 'active'` belongs to fights. */
function conjuncts(expr: Expr | null): Expr[] {
    if (!expr) return [];
    if (expr.k === "bin" && expr.op === "AND") return [...conjuncts(expr.a), ...conjuncts(expr.b)];
    return [expr];
}
function qualifiersOf(expr: Expr, scopes: Scope[], out = new Set<string>()): Set<string> {
    const walk = (node: Expr) => {
        if (node.k === "col") {
            if (node.q) out.add(node.q);
            else for (const scope of scopes) if (scope.columns.includes(node.name)) out.add(scope.alias);
        } else if (node.k === "bin" || node.k === "like") {
            walk(node.a);
            walk(node.b);
        } else if (node.k === "fn") node.args.forEach(walk);
        else if (node.k === "between") {
            walk(node.a);
            walk(node.lo);
            walk(node.hi);
        } else if (node.k === "in") {
            walk(node.a);
            node.list?.forEach(walk);
        } else if (node.k === "not" || node.k === "neg" || node.k === "is" || node.k === "cast" || node.k === "json") walk(node.a);
    };
    walk(expr);
    return out;
}

function columnType(env: Env, expr: Expr): string {
    if (expr.k === "col") {
        const scope = env.scopes.find((item) => (expr.q ? item.alias === expr.q : item.columns.includes(expr.name)));
        return scope?.types.get(expr.name) ?? "text";
    }
    if (expr.k === "fn") {
        const name = expr.name.toLowerCase();
        if (name === "count" || windowOnly.has(name)) return "bigint";
        if (name === "sum") return expr.args[0] && columnType(env, expr.args[0]).startsWith("numeric") ? "numeric" : "bigint";
        if (name === "avg") return "numeric";
        if (name === "date_trunc" || name === "now") return "timestamptz";
        if (name === "min" || name === "max" || name === "coalesce") return expr.args[0] ? columnType(env, expr.args[0]) : "text";
        if (name.startsWith("json")) return "jsonb";
        if (name === "string_agg" || name === "to_char" || name === "lower" || name === "upper") return "text";
        return "text";
    }
    if (expr.k === "cast") return expr.type;
    if (expr.k === "json") return expr.text ? "text" : "jsonb";
    if (expr.k === "lit") return typeof expr.v === "number" ? "integer" : typeof expr.v === "boolean" ? "boolean" : "text";
    if (expr.k === "bin") return ["=", "<>", "<", ">", "<=", ">=", "AND", "OR"].includes(expr.op) ? "boolean" : columnType(env, expr.a);
    if (expr.k === "is" || expr.k === "in" || expr.k === "like" || expr.k === "between" || expr.k === "not" || expr.k === "exists") return "boolean";
    return "text";
}

const exprName = (expr: Expr): string => (expr.k === "col" ? expr.name : expr.k === "fn" ? expr.name.toLowerCase() : expr.k === "cast" ? exprName(expr.a) : expr.k === "json" && expr.key.k === "lit" ? String(expr.key.v) : expr.k === "case" ? "case" : "?column?");

function sourceRows(item: FromItem, stats: Stats, outer: Env | null): { rows: Row[]; scope: Scope } {
    if (item.sub) {
        const result = runSelect(item.sub, stats, outer);
        return { rows: result.rows, scope: { alias: item.alias, columns: result.columns.map((column) => column.name), types: new Map(result.columns.map((column) => [column.name, column.type])), table: null } };
    }
    const table = item.table as STable;
    const rows = rowsOf(table);
    return { rows, scope: { alias: item.alias, columns: table.columns.map((column) => column.name), types: new Map(table.columns.map((column) => [column.name, column.type])), table } };
}

function runSelect(select: Select, stats: Stats, outer: Env | null): QueryResult {
    // FROM and the joins, left to right.
    let envs: Env[] = [{ rows: new Map(), scopes: [], group: null, outer, windows: null, aliases: null }];
    const scopes: Scope[] = [];
    const whereParts = conjuncts(select.where);
    for (const item of select.from) {
        const { rows, scope } = sourceRows(item, stats, outer);
        if (scopes.some((other) => other.alias === scope.alias)) throw new SqlError(`table name "${scope.alias}" specified more than once`, item.at);
        scopes.push(scope);
        // A condition on this table alone filters while reading, as an index or a filter of the scan would.
        const local = whereParts.filter((part) => {
            const used = qualifiersOf(part, scopes);
            return used.size === 1 && used.has(scope.alias);
        });
        const probe: Env = { rows: new Map(), scopes: [scope], group: null, outer, windows: null, aliases: null };
        const kept = local.length
            ? rows.filter((row) => {
                  probe.rows.set(scope.alias, row);
                  return local.every((part) => truthy(evaluate(part, probe, stats)));
              })
            : rows;
        if (item.table) {
            const index = item.table.indexes.find((candidate) => local.some((part) => part.k === "bin" && ["=", "<", ">", "<=", ">="].includes(part.op) && part.a.k === "col" && part.a.name === candidate.columns[0] && part.b.k !== "col"));
            stats.scanned.push({ table: item.table, rows: index ? kept.length : rows.length, filtered: kept.length, index: index?.name ?? null, filter: local.length ? describe(local) : "" });
        }
        const next: Env[] = [];
        if (!item.join) for (const row of kept) next.push(...envs.map((env) => withRow(env, scope, row)));
        else if (item.join === "cross") for (const env of envs) for (const row of kept) next.push(withRow(env, scope, row));
        else {
            const on = item.on as Expr;
            // An equality between the new table and the ones before is a hash join.
            const eq = on.k === "bin" && on.op === "=" && on.a.k === "col" && on.b.k === "col" ? on : null;
            const newSide = eq && (qualifiersOf(eq.a, [scope]).has(scope.alias) && (eq.a as { q: string | null }).q === scope.alias ? eq.a : (eq.b as { q: string | null }).q === scope.alias ? eq.b : null);
            const oldSide = eq && newSide ? (newSide === eq.a ? eq.b : eq.a) : null;
            if (eq && newSide && oldSide && newSide.k === "col") {
                const table = new Map<string, Row[]>();
                for (const row of kept) {
                    const key = row[newSide.name];
                    if (key === null || key === undefined) continue;
                    const list = table.get(String(key)) ?? [];
                    list.push(row);
                    table.set(String(key), list);
                }
                for (const env of envs) {
                    const key = evaluate(oldSide, { ...env, scopes }, stats);
                    const matches = key === null ? [] : table.get(String(key)) ?? [];
                    if (matches.length) for (const row of matches) next.push(withRow(env, scope, row));
                    else if (item.join === "left") next.push(withRow(env, scope, null));
                }
            } else {
                for (const env of envs) {
                    let matched = false;
                    for (const row of kept) {
                        const candidate = withRow(env, scope, row);
                        if (truthy(evaluate(on, { ...candidate, scopes }, stats))) {
                            next.push(candidate);
                            matched = true;
                        }
                    }
                    if (!matched && item.join === "left") next.push(withRow(env, scope, null));
                }
            }
            stats.joins.push({ rows: next.length, cond: describe([on]) });
            if (next.length > 400_000) throw new SqlError("canceling statement due to statement timeout", item.at, "The join makes too many rows: add a condition to its ON.");
        }
        envs = next;
    }
    envs = envs.map((env) => ({ ...env, scopes }));
    if (!select.from.length) envs = [{ rows: new Map(), scopes, group: null, outer, windows: null, aliases: null }];

    // WHERE
    if (select.where) {
        const where = select.where;
        envs = envs.filter((env) => truthy(evaluate(where, env, stats)));
    }
    stats.whereRows = envs.length;

    // GROUP BY, or one group for aggregates without it.
    const grouped = select.groupBy.length > 0 || select.items.some((item) => containsAggregate(item.expr)) || (select.having ? containsAggregate(select.having) : false);
    let contexts: Env[] = envs;
    if (grouped) {
        const byPosition = (expr: Expr) => (expr.k === "lit" && typeof expr.v === "number" ? select.items[expr.v - 1]?.expr ?? expr : expr.k === "col" && !expr.q ? select.items.find((item) => item.alias === expr.name)?.expr ?? expr : expr);
        const keys = select.groupBy.map(byPosition);
        const groups = new Map<string, Env[]>();
        for (const env of envs) {
            const key = JSON.stringify(keys.map((expr) => evaluate(expr, env, stats)));
            const list = groups.get(key) ?? [];
            list.push(env);
            groups.set(key, list);
        }
        if (!groups.size && !select.groupBy.length) groups.set("[]", []);
        contexts = [...groups.values()].map((list) => ({ ...(list[0] ?? { rows: new Map(), scopes, outer, windows: null, aliases: null }), group: list }));
        stats.groups = contexts.length;
        if (select.having) {
            const having = select.having;
            contexts = contexts.filter((env) => truthy(evaluate(having, env, stats)));
        }
    }

    // Window functions, over the rows of the query.
    const windows = select.items.flatMap((item) => windowsIn(item.expr));
    if (windows.length) {
        for (const env of contexts) env.windows = new Map();
        for (const fn of windows) {
            const over = fn.over as { partition: Expr[]; order: OrderItem[] };
            const parts = new Map<string, Env[]>();
            for (const env of contexts) {
                const key = JSON.stringify(over.partition.map((expr) => evaluate(expr, env, stats)));
                parts.set(key, [...(parts.get(key) ?? []), env]);
            }
            for (const list of parts.values()) {
                const sorted = [...list].sort((a, b) => orderCompare(over.order, a, b, stats));
                let rank = 0;
                let dense = 0;
                let running = 0;
                sorted.forEach((env, index) => {
                    const tie = index > 0 && orderCompare(over.order, sorted[index - 1], env, stats) === 0;
                    if (!tie) {
                        rank = index + 1;
                        dense++;
                    }
                    const name = fn.name.toLowerCase();
                    let value: Value = null;
                    if (name === "row_number") value = index + 1;
                    else if (name === "rank") value = rank;
                    else if (name === "dense_rank") value = dense;
                    else if (aggregates.has(name)) {
                        const scope = over.order.length ? sorted.slice(0, index + 1) : sorted;
                        const plain = { ...fn, over: null };
                        if (name === "sum") {
                            running = scope.reduce((sum, item) => sum + Number(aggregate(plain, { ...item, group: item.group ?? [item] }, stats) ?? 0), 0);
                            value = running;
                        } else value = aggregate(plain, { ...env, group: scope.flatMap((item) => item.group ?? [item]) }, stats);
                    }
                    env.windows?.set(fn, value);
                });
            }
        }
    }

    // The select list.
    const columns: ResultColumn[] = [];
    const sample = contexts[0] ?? { rows: new Map(), scopes, group: [], outer, windows: null, aliases: null };
    for (const item of select.items) {
        if (item.expr.k === "star") {
            const q = item.expr.q;
            const targets = q ? scopes.filter((scope) => scope.alias === q) : scopes;
            if (q && !targets.length) throw new SqlError(`missing FROM-clause entry for table "${q}"`);
            for (const scope of targets) for (const column of scope.columns) columns.push({ name: column, type: scope.types.get(column) ?? "text" });
        } else columns.push({ name: item.alias ?? exprName(item.expr), type: columnType(sample, item.expr) });
    }
    const projected = contexts.map((env) => {
        const row: Row = {};
        const aliases = new Map<string, Value>();
        let index = 0;
        for (const item of select.items) {
            if (item.expr.k === "star") {
                const q = item.expr.q;
                for (const scope of q ? scopes.filter((s) => s.alias === q) : scopes)
                    for (const column of scope.columns) {
                        const value = env.rows.get(scope.alias)?.[column] ?? null;
                        row[uniqueKey(row, columns[index].name)] = value;
                        index++;
                    }
            } else {
                const value = evaluate(item.expr, env, stats);
                const shown: Cell = isInterval(value) ? formatInterval(value) : value;
                row[uniqueKey(row, columns[index].name)] = shown;
                if (item.alias) aliases.set(item.alias, value);
                index++;
            }
        }
        return { row, env: { ...env, aliases } };
    });

    // DISTINCT, ORDER BY, OFFSET and LIMIT.
    let out = projected;
    if (select.distinct) {
        const seen = new Set<string>();
        out = out.filter((item) => {
            const key = JSON.stringify(item.row);
            if (seen.has(key)) return false;
            seen.add(key);
            return true;
        });
    }
    if (select.orderBy.length) {
        const order = select.orderBy.map((item) => (item.expr.k === "lit" && typeof item.expr.v === "number" ? { ...item, expr: select.items[item.expr.v - 1]?.expr ?? item.expr } : item));
        out = [...out].sort((a, b) => orderCompare(order, a.env, b.env, stats));
        stats.sorted = out.length;
    }
    out = out.slice(select.offset, select.limit === null ? undefined : select.offset + select.limit);
    const keys = new Set<string>();
    const named = columns.map((column) => {
        let name = column.name;
        for (let n = 1; keys.has(name); n++) name = `${column.name}_${n}`;
        keys.add(name);
        return { ...column, name };
    });
    stats.output = out.length;
    return { columns: named, rows: out.map((item) => item.row) };
}

function uniqueKey(row: Row, name: string): string {
    let key = name;
    for (let n = 1; key in row; n++) key = `${name}_${n}`;
    return key;
}
function formatInterval(value: Interval): string {
    const days = Math.floor(value.interval / DAY);
    const rest = new Date(value.interval % DAY).toISOString().slice(11, 19);
    return `${value.months ? `${value.months} mons ` : ""}${days ? `${days} days ` : ""}${rest}`;
}
function withRow(env: Env, scope: Scope, row: Row | null): Env {
    const rows = new Map(env.rows);
    rows.set(scope.alias, row);
    return { ...env, rows };
}
function orderCompare(order: OrderItem[], a: Env, b: Env, stats: Stats): number {
    for (const item of order) {
        const x = evaluate(item.expr, a, stats);
        const y = evaluate(item.expr, b, stats);
        const nullsFirst = item.nulls ? item.nulls === "first" : item.desc;
        if (x === null && y !== null) return nullsFirst ? -1 : 1;
        if (y === null && x !== null) return nullsFirst ? 1 : -1;
        const c = compare(x, y);
        if (c) return item.desc ? -c : c;
    }
    return 0;
}

/** A condition as Postgres prints it in a plan: `(status = 'active'::fight_status)`. */
function describe(parts: Expr[]): string {
    const show = (expr: Expr): string => {
        switch (expr.k) {
            case "lit":
                return expr.v === null ? "NULL" : typeof expr.v === "string" ? `'${expr.v}'` : isInterval(expr.v) ? `'${formatInterval(expr.v)}'::interval` : String(expr.v);
            case "col":
                return expr.q ? `${expr.q}.${expr.name}` : expr.name;
            case "bin":
                return `(${show(expr.a)} ${expr.op} ${show(expr.b)})`;
            case "fn":
                return `${expr.name}(${expr.star ? "*" : expr.args.map(show).join(", ")})`;
            case "is":
                return `(${show(expr.a)} IS ${expr.not ? "NOT " : ""}${expr.what.toUpperCase()})`;
            case "like":
                return `(${show(expr.a)} ${expr.not ? "!" : ""}~~${expr.ci ? "*" : ""} ${show(expr.b)})`;
            case "in":
                return `(${show(expr.a)} = ANY (...))`;
            case "json":
                return `(${show(expr.a)} ${expr.text ? "->>" : "->"} ${show(expr.key)})`;
            case "cast":
                return `(${show(expr.a)})::${expr.type}`;
            case "between":
                return `((${show(expr.a)} >= ${show(expr.lo)}) AND (${show(expr.a)} <= ${show(expr.hi)}))`;
            case "not":
                return `(NOT ${show(expr.a)})`;
            default:
                return "...";
        }
    };
    return parts.map(show).join(" AND ");
}

// Time: what the real tables would take ------------------------------------------------------------------------------

const normal = (sql: string) => sql.replace(/\s+/g, " ").replace(/;\s*$/, "").trim().toLowerCase();

function timeOf(stats: Stats): number {
    let ms = 0.35;
    for (const scan of stats.scanned) {
        const perRow = 0.0012 + (scan.table.bytes / Math.max(1, scan.table.estimate)) * 2.5e-7;
        ms += scan.rows * (scan.index ? perRow * 0.6 : perRow);
    }
    for (const join of stats.joins) ms += join.rows * 0.0016;
    if (stats.sorted) ms += stats.sorted * Math.log2(stats.sorted + 2) * 0.00015;
    // Text and JSON read every value: an ILIKE on the notes of 48,210 activities takes seconds.
    ms += stats.textOps * 0.045;
    return Math.round(ms * 100) / 100;
}

// Running a statement -----------------------------------------------------------------------------------------------

export function run(sql: string): Outcome {
    const started = performance.now();
    const tokens = tokenize(sql, "postgres").filter((token) => token.kind !== "space" && token.kind !== "comment");
    const known = consoleHistory.find((entry) => normal(entry.sql) === normal(sql));
    try {
        const statement = new Parser(tokens, sql).statement();
        const stats: Stats = { scanned: [], joins: [], whereRows: 0, groups: null, sorted: null, output: 0, textOps: 0 };
        if (statement.body.kind === "select") {
            const result = runSelect(statement.body, stats, null);
            const ms = known?.ms ?? timeOf(stats);
            if (ms > 30_000) throw new SqlError("canceling statement due to statement timeout", undefined, "Each session stops a statement after 30 seconds.");
            if (statement.explain) return { kind: "plan", sql, plan: planOf(sql, statement.body, stats, ms), ms: Math.max(1, ms) };
            return { kind: "rows", sql, result, ms };
        }
        const write = statement.body;
        const outcome = runWrite(write, stats);
        return { kind: "write", sql, message: outcome.message, result: outcome.result, ms: Math.max(0.6, timeOf(stats) + outcome.count * 0.02) };
    } catch (error) {
        if (error instanceof SqlError) return { kind: "error", sql, message: error.message, hint: error.hint, position: error.position, ms: Math.max(0.4, Math.round((performance.now() - started) * 10) / 100 + 0.4) };
        return { kind: "error", sql, message: error instanceof Error ? error.message : String(error), ms: 0.4 };
    }
}

function runWrite(write: Write, stats: Stats): { message: string; count: number; result: QueryResult | null } {
    const table = write.target.table;
    if (!table) throw new SqlError(`relation "${write.target.name}" does not exist`, write.target.at);
    if (table.kind !== "table") throw new SqlError(`cannot change view "${table.name}"`, write.target.at, "Views of this database are read only.");
    const rows = rowsOf(table);
    const scope: Scope = { alias: write.target.alias, columns: table.columns.map((column) => column.name), types: new Map(table.columns.map((column) => [column.name, column.type])), table };
    const envOf = (row: Row): Env => ({ rows: new Map([[scope.alias, row]]), scopes: [scope], group: null, outer: null, windows: null, aliases: null });
    const returning = (changed: Row[]): QueryResult | null => {
        if (!write.returning.length) return null;
        const select: Select = { kind: "select", ctes: [], distinct: false, items: write.returning, from: [], where: null, groupBy: [], having: null, orderBy: [], limit: null, offset: 0 };
        const results = changed.map((row) => {
            const env = envOf(row);
            const out: Row = {};
            for (const item of select.items) {
                if (item.expr.k === "star") for (const column of scope.columns) out[column] = row[column] ?? null;
                else out[item.alias ?? exprName(item.expr)] = evaluate(item.expr, env, stats) as Cell;
            }
            return out;
        });
        return { columns: Object.keys(results[0] ?? {}).map((name) => ({ name, type: scope.types.get(name) ?? "text" })), rows: results };
    };
    if (table.pk === null && write.kind !== "insert") throw new SqlError(`cannot ${write.kind} table "${table.name}" because it does not have a replica identity and publishes ${write.kind}s`, write.target.at, "A table with no primary key is read only here: an edit cannot point at one row for sure.");
    stats.scanned.push({ table, rows: rows.length, filtered: rows.length, index: null, filter: write.where ? describe([write.where]) : "" });
    if (write.kind === "update") {
        for (const set of write.sets) if (!scope.columns.includes(set.column)) throw new SqlError(`column "${set.column}" of relation "${table.name}" does not exist`);
        const changed: Row[] = [];
        for (const row of rows) {
            if (write.where && !truthy(evaluate(write.where, envOf(row), stats))) continue;
            const values = write.sets.map((set) => [set.column, evaluate(set.expr, envOf(row), stats)] as const);
            for (const [column, value] of values) row[column] = isInterval(value) ? formatInterval(value) : value;
            changed.push(row);
        }
        return { message: `UPDATE ${changed.length}`, count: changed.length, result: returning(changed) };
    }
    if (write.kind === "delete") {
        const removed = rows.filter((row) => !write.where || truthy(evaluate(write.where, envOf(row), stats)));
        const keep = rows.filter((row) => !removed.includes(row));
        rows.length = 0;
        rows.push(...keep);
        return { message: `DELETE ${removed.length}`, count: removed.length, result: returning(removed) };
    }
    const columns = write.columns.length ? write.columns : scope.columns;
    const added: Row[] = [];
    for (const values of write.values) {
        if (values.length !== columns.length) throw new SqlError(values.length > columns.length ? "INSERT has more expressions than target columns" : "INSERT has more target columns than expressions");
        const row: Row = {};
        for (const column of table.columns) row[column.name] = column.default?.includes("now()") ? iso(NOW) : column.default?.includes("gen_random_uuid") ? "9b2f4c1e-3a7d-4e10-8c55-1f6d0e2a7b44" : null;
        columns.forEach((column, index) => {
            const value = evaluate(values[index], envOf(row), stats);
            row[column] = isInterval(value) ? formatInterval(value) : value;
        });
        for (const column of table.columns) if (!column.nullable && (row[column.name] === null || row[column.name] === undefined)) throw new SqlError(`null value in column "${column.name}" of relation "${table.name}" violates not-null constraint`);
        added.push(row);
    }
    rows.push(...added);
    return { message: `INSERT 0 ${added.length}`, count: added.length, result: returning(added) };
}

// EXPLAIN: the plan, from what the run did -----------------------------------------------------------------------------

function planOf(sql: string, select: Select, stats: Stats, totalMs: number): Plan {
    // The plan Postgres gave for the standings query keeps its own times; its rows follow the data as it is now.
    const known = normal(sql).replace(/^explain( analyze)? /, "") === normal(explainPlan.sql);
    const nodes: PlanNode[] = [];
    let id = 0;
    const add = (op: string, detail: string, rows: number, ms: number, parent: number | null, estimateShift = 1): number => {
        id++;
        nodes.push({ id, parent, op, detail, rows, estimate: Math.max(1, Math.round(rows * estimateShift)), ms: Math.round(ms * 100) / 100, loops: 1 });
        return id;
    };
    const strip = (text: string) => text.replace(/^\(|\)$/g, "");
    // Top down: Limit, Sort, Aggregate, the joins, the scans. Times include their children, as Postgres prints them.
    let parent: number | null = null;
    if (select.limit !== null) parent = add("Limit", `${select.limit} rows`, stats.output, totalMs, parent);
    if (select.orderBy.length) parent = add("Sort", `Sort key: ${select.orderBy.map((item) => strip(describe([item.expr])) + (item.desc ? " DESC" : "")).join(", ")}`, stats.output, totalMs * 0.98, parent);
    if (stats.groups !== null) parent = add(select.groupBy.length ? "HashAggregate" : "Aggregate", select.groupBy.length ? `Group key: ${select.groupBy.map((expr) => strip(describe([expr]))).join(", ")}` : "One row for the whole query", stats.groups, totalMs * 0.95, parent);
    const scanMs = (scan: Stats["scanned"][number]) => {
        const perRow = 0.0012 + (scan.table.bytes / Math.max(1, scan.table.estimate)) * 2.5e-7;
        return scan.rows * (scan.index ? perRow * 0.6 : perRow) + (scan.filter.includes("~~") || scan.filter.includes("->>") ? scan.rows * 0.045 : 0);
    };
    const aliases = select.from.map((item) => item.alias);
    const scanNode = (j: number, into: number | null) => {
        const scan = stats.scanned[j];
        if (!scan) return;
        const alias = aliases[j] && aliases[j] !== scan.table.name ? ` ${aliases[j]}` : "";
        // An ILIKE leaves Postgres guessing: its estimate is far off.
        const shift = scan.filter.includes("~~") ? 0.02 : 0.9 + (scan.filtered % 7) * 0.04;
        const method = scan.index ? scan.table.indexes.find((index) => index.name === scan.index)?.method : null;
        if (scan.index && (method === "brin" || method === "gin")) {
            const heap = add("Bitmap Heap Scan", `on ${scan.table.name}${alias}, Recheck cond: ${scan.filter}`, scan.filtered, scanMs(scan), into, shift);
            add("Bitmap Index Scan", `on ${scan.index}`, scan.filtered, scanMs(scan) * 0.3, heap, shift * 1.4);
            return;
        }
        if (scan.table.kind !== "table") {
            add("Subquery Scan", `on ${scan.table.name}${alias}${scan.filter ? `, Filter: ${scan.filter}` : ""}`, scan.filtered, scanMs(scan), into, shift);
            return;
        }
        add(scan.index ? "Index Scan" : "Seq Scan", scan.index ? `using ${scan.index} on ${scan.table.name}${alias}${scan.filter ? `, Index cond: ${scan.filter}` : ""}` : `on ${scan.table.name}${alias}${scan.filter ? `, Filter: ${scan.filter}` : ""}`, scan.filtered, scanMs(scan), into, shift);
    };
    // Each join hashes its smaller side and reads the other one through it.
    const build = (j: number, into: number | null) => {
        if (j < 0) return scanNode(0, into);
        const join = stats.joins[j];
        const node = add("Hash Join", `Hash cond: ${join.cond}`, join.rows, totalMs * (0.62 + 0.25 * (j / Math.max(1, stats.joins.length))), into);
        const right = stats.scanned[j + 1];
        const leftRows = j === 0 ? stats.scanned[0]?.filtered ?? 0 : stats.joins[j - 1].rows;
        if (!right || right.filtered <= leftRows) {
            build(j - 1, node);
            const hash = add("Hash", `Buckets: ${2 ** Math.ceil(Math.log2(Math.max(1024, right?.filtered ?? 1)))}`, right?.filtered ?? 0, right ? scanMs(right) * 1.05 : 0, node);
            scanNode(j + 1, hash);
        } else {
            scanNode(j + 1, node);
            const hash = add("Hash", `Buckets: ${2 ** Math.ceil(Math.log2(Math.max(1024, leftRows)))}`, leftRows, totalMs * 0.2, node);
            build(j - 1, hash);
        }
    };
    build(stats.joins.length - 1, parent);
    // A node's time includes its children's, as Postgres prints it.
    for (const node of [...nodes].reverse()) {
        const children = nodes.filter((child) => child.parent === node.id).reduce((sum, child) => sum + child.ms, 0);
        node.ms = Math.round(Math.max(node.ms, children * 1.04 + 0.01) * 100) / 100;
    }
    const planningMs = Math.round((0.08 + select.from.length * 0.07 + conjuncts(select.where).length * 0.02) * 100) / 100;
    if (known) {
        const scale = explainPlan.totalMs / Math.max(0.01, nodes[0]?.ms ?? 1);
        return { sql, totalMs: explainPlan.totalMs, planningMs: explainPlan.planningMs, nodes: nodes.map((node) => ({ ...node, ms: Math.round(node.ms * scale * 100) / 100 })) };
    }
    return { sql, totalMs: nodes[0]?.ms ?? Math.round(totalMs * 100) / 100, planningMs, nodes };
}

// Ask in words: the agent of the workspace writes SQL on the real schema (12.7, point 6) ------------------------------

export const askExamples = ["Members of each active fight", "Who walked the most this week", "Activities without a note, by sport"];
export const askWriter = modelVendor.model;

/** The SQL the agent writes for a sentence. It lands in the editor and never runs by itself. */
export function askToSql(sentence: string): { sql: string; note: string } | { error: string } {
    const s = sentence.toLowerCase();
    const has = (...words: string[]) => words.some((word) => s.includes(word));
    if (has("member", "people in", "how many in") && has("active", "fight")) return { sql: "SELECT f.name, count(*) AS members\nFROM fights f\nJOIN fight_members fm ON fm.fight_id = f.id\nWHERE f.status = 'active'\nGROUP BY f.name\nORDER BY members DESC;", note: "Counts fight_members for each fight with status 'active'." };
    if (has("walk", "step") && has("week", "most", "top", "leader")) return { sql: "SELECT p.username, sum(dt.steps) AS steps\nFROM daily_totals dt\nJOIN profiles p ON p.id = dt.user_id\nWHERE dt.day >= date_trunc('week', now())\nGROUP BY p.username\nORDER BY steps DESC\nLIMIT 10;", note: "Sums daily_totals.steps since Monday, one row per person, the ten highest." };
    if (has("note") && has("without", "no note", "missing", "empty")) return { sql: "SELECT sport_type, count(*) AS activities\nFROM strava_activities\nWHERE note IS NULL\nGROUP BY sport_type\nORDER BY activities DESC;", note: "Counts strava_activities with no note, by sport_type." };
    if (has("ending", "end soon", "ends this week", "finish soon")) return { sql: "SELECT name, ends_at, time_zone\nFROM fights\nWHERE status = 'active'\n  AND ends_at < now() + interval '7 days'\nORDER BY ends_at;", note: "Active fights whose ends_at falls in the next seven days." };
    if (has("disconnect", "deauthor", "revoked", "left strava")) return { sql: "SELECT p.username, sa.deauthorized_at\nFROM strava_athletes sa\nJOIN profiles p ON p.id = sa.user_id\nWHERE sa.deauthorized_at IS NOT NULL\nORDER BY sa.deauthorized_at DESC;", note: "People whose Strava link has a deauthorized_at." };
    if (has("webhook") && has("not processed", "unprocessed", "pending", "stuck")) return { sql: "SELECT received_at, aspect_type, object_id, owner_id\nFROM webhook_events_log\nWHERE processed = false\nORDER BY received_at DESC\nLIMIT 50;", note: "The webhooks not processed yet, newest first." };
    if (has("sign up", "signed up", "new people", "new users", "joined")) return { sql: "SELECT date_trunc('week', created_at) AS week, count(*) AS people\nFROM profiles\nGROUP BY 1\nORDER BY 1 DESC\nLIMIT 12;", note: "New profiles per week, the last twelve weeks." };
    if (has("biggest", "largest", "most members")) return { sql: "SELECT f.name, f.status, count(*) AS members\nFROM fights f\nJOIN fight_members fm ON fm.fight_id = f.id\nGROUP BY f.name, f.status\nORDER BY members DESC\nLIMIT 10;", note: "The ten fights with the most members, any status." };
    // Otherwise: the table the sentence names, and the labels it mentions.
    const tables: [string[], string][] = [
        [["fight", "challenge"], "fights"],
        [["person", "people", "user", "profile", "athlete"], "profiles"],
        [["step", "daily", "total"], "daily_totals"],
        [["activit", "run", "ride", "swim", "walk"], "strava_activities"],
        [["webhook"], "webhook_events_log"],
        [["image", "cover", "photo"], "group_images"],
    ];
    const table = tables.find(([words]) => has(...words))?.[1];
    if (!table) return { error: "Which table is it about? Name one, like fights, profiles or daily_totals." };
    const conditions: string[] = [];
    if (table === "fights") for (const label of ["active", "finished", "cancelled", "draft"]) if (s.includes(label)) conditions.push(`status = '${label}'`);
    if (table === "strava_activities") for (const sport of ["run", "ride", "swim", "walk", "hike"]) if (new RegExp(`\\b${sport}s?\\b`).test(s)) conditions.push(`sport_type = '${sport[0].toUpperCase()}${sport.slice(1)}'`);
    if (has("today")) conditions.push(table === "daily_totals" ? "day = current_date" : "created_at >= current_date");
    const where = conditions.length ? `\nWHERE ${conditions.join("\n  AND ")}` : "";
    const order = table === "daily_totals" ? "\nORDER BY day DESC" : table === "strava_activities" ? "\nORDER BY start_date DESC" : table === "webhook_events_log" ? "\nORDER BY received_at DESC" : "\nORDER BY created_at DESC";
    return { sql: `SELECT *\nFROM ${table}${where}${order}\nLIMIT 50;`, note: `The latest rows of ${table}${conditions.length ? `, where ${conditions.join(" and ")}` : ""}.` };
}

// BigQuery's dry run: what a query would read, before it runs, for free (12.7, point 2) ------------------------------------

/** The share of the bytes of events that each field holds: a query pays only for the columns it names. */
const fieldShare: Record<string, number> = { event_timestamp: 0.012, event_name: 0.022, user_pseudo_id: 0.035, user_id: 0.029, fight_id: 0.02, session_id: 0.018, device: 0.14, params: 0.66, geo: 0.064 };

export type DryRun = { bytes: number; cost: number; partitions: number; total: number; overCap: boolean; table: string };
export function dryRun(sql: string): DryRun | null {
    const path = /`fitfight-analytics\.(\w+)\.(\w+)`/.exec(sql);
    if (!path) return null;
    const table = warehouseTables.find((item) => item.dataset === path[1] && item.name === path[2]);
    if (!table) return null;
    const star = /select\s+\*/i.test(sql);
    if (table.name !== "events") {
        const bytes = table.kind === "view" ? eventPartitions.reduce((sum, partition) => sum + partition.bytes, 0) * (fieldShare.event_timestamp + fieldShare.user_id + fieldShare.event_name) : table.bytes * (star ? 1 : 0.4);
        return { bytes, cost: (bytes / 1024 ** 4) * pricePerTiB, partitions: 0, total: 0, overCap: bytes > costCapBytes, table: table.name };
    }
    const days = eventPartitions.map((partition) => partition.day);
    let first = days[0];
    let last = days[days.length - 1];
    const between = /DATE\(event_timestamp\)\s+BETWEEN\s+'(\d{4}-\d{2}-\d{2})'\s+AND\s+'(\d{4}-\d{2}-\d{2})'/i.exec(sql);
    const since = /DATE\(event_timestamp\)\s*>=?\s*'(\d{4}-\d{2}-\d{2})'/i.exec(sql);
    const on = /DATE\(event_timestamp\)\s*=\s*'(\d{4}-\d{2}-\d{2})'/i.exec(sql);
    if (between) [first, last] = [between[1], between[2]];
    else if (on) first = last = on[1];
    else if (since) first = since[1];
    const kept = eventPartitions.filter((partition) => partition.day >= first && partition.day <= last);
    const share = star ? 1 : Math.max(0.012, Object.entries(fieldShare).reduce((sum, [field, part]) => sum + (new RegExp(`\\b${field}\\b`).test(sql) ? part : 0), 0));
    const bytes = kept.reduce((sum, partition) => sum + partition.bytes, 0) * share;
    return { bytes, cost: (bytes / 1024 ** 4) * pricePerTiB, partitions: kept.length, total: eventPartitions.length, overCap: bytes > costCapBytes, table: table.name };
}
