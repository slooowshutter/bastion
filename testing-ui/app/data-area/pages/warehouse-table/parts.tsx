"use client";

// The parts the five variants of the warehouse page share: the page's state, the SQL editor, the cost line, the
// partition strip, the tree of tables, the schema as a tree, the free preview, the result and the ask before a big run.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ChartColumn, ChevronDown, ChevronRight, CircleAlert, Database, Lock, Play, ScanSearch, Square, Table2 } from "lucide-react";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { connectionById, type AgentTag, type Row, type WarehouseField, type WarehouseTable } from "../../data";
import { Badge, Button, CellValue, Grid, Kbd, MenuButton, Null, Sheet, Source, TagMark, Working, ease, floatShadow, fmt, g, hues, mono, stroke, useDataNav, useNow, type GridColumn } from "../../kit";
import {
    cacheKey,
    capBytes,
    costWords,
    datasets,
    daysUnderCap,
    dryRun,
    eventsKey,
    keyOf,
    partitionColumn,
    partitionDateRanges,
    partitionsOf,
    previewRows,
    projectId,
    raisedCap,
    runQuery,
    sampleQueries,
    shareOf,
    starterQuery,
    tableByKey,
    tokenize,
    typeWord,
    viewKey,
    withDays,
    type DryRun,
    type Partition,
    type ReadRun,
    type RunResult,
    type TokenKind,
} from "./logic";

export const connection = connectionById.get("bigquery") ?? null;
/** Lit days: the blue of the first category hue. Over the cap they turn apricot, the color of a warning. */
export const lit = hues[0];
export const litTint = "rgba(143,184,232,0.14)";
export const overTint = "rgba(242,166,90,0.14)";

// The page's state -----------------------------------------------------------------------------------------------------

export type Tab = "preview" | "schema" | "query";
export type RunState =
    | { phase: "idle" }
    | { phase: "running"; startedAt: number; dry: ReadRun; cached: boolean }
    | { phase: "done"; result: RunResult; dry: ReadRun; sql: string }
    | { phase: "stopped"; ms: number };

/** Everything the page knows: the table, the view, the query of each table, its dry run, the run and the ask. */
export function useWarehouse(state: string | null) {
    const [selected, setSelected] = useState(state === "view" ? viewKey : eventsKey);
    const [tab, setTab] = useState<Tab>(state === "preview" ? "preview" : state === "schema" ? "schema" : "query");
    const [drafts, setDrafts] = useState<Record<string, string>>(() => {
        const events = state === "over-cap" || state === "ask" ? sampleQueries.overCap : state === "error" ? sampleQueries.typo : state === "read-only" ? sampleQueries.write : null;
        const drafts: Record<string, string> = {};
        if (events) drafts[eventsKey] = events;
        return drafts;
    });
    const table = tableByKey.get(selected) ?? (tableByKey.get(eventsKey) as WarehouseTable);
    const sql = drafts[selected] ?? starterQuery(table);
    const setSql = useCallback((text: string) => setDrafts((current) => ({ ...current, [selected]: text })), [selected]);

    // The dry run follows the typing after a short pause, as BigQuery's validator does.
    const [dry, setDry] = useState<DryRun>(() => dryRun(sql));
    const [checking, setChecking] = useState(false);
    const checked = useRef(sql);
    useEffect(() => {
        if (checked.current === sql) return;
        setChecking(true);
        const id = setTimeout(() => {
            checked.current = sql;
            setDry(dryRun(sql));
            setChecking(false);
        }, 240);
        return () => clearTimeout(id);
    }, [sql]);

    const [run, setRun] = useState<RunState>({ phase: "idle" });
    const [asking, setAsking] = useState(state === "ask");
    const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
    const cache = useRef(new Set<string>());
    const start = useCallback(
        (now: ReadRun, text: string, instant = false) => {
            setAsking(false);
            const key = cacheKey(text);
            const cached = cache.current.has(key);
            const result = runQuery(text, now, cached);
            if (timer.current) clearTimeout(timer.current);
            if (instant) {
                cache.current.add(key);
                setRun({ phase: "done", result, dry: now, sql: text });
                return;
            }
            setRun({ phase: "running", startedAt: Date.now(), dry: now, cached });
            timer.current = setTimeout(() => {
                cache.current.add(key);
                setRun({ phase: "done", result, dry: now, sql: text });
            }, state === "running" ? 600_000 : Math.min(result.ms, 2_600));
        },
        [state],
    );
    const runNow = useCallback(() => {
        const now = dryRun(sql);
        if (now.kind !== "read" || run.phase === "running") return;
        if (now.overCap) {
            setAsking(true);
            return;
        }
        start(now, sql);
    }, [sql, start, run.phase]);
    const confirm = useCallback(() => {
        const now = dryRun(sql);
        if (now.kind === "read") start(now, sql);
    }, [sql, start]);
    const stop = useCallback(() => {
        if (timer.current) clearTimeout(timer.current);
        setRun((current) => (current.phase === "running" ? { phase: "stopped", ms: Date.now() - current.startedAt } : current));
    }, []);
    useEffect(() => () => void (timer.current && clearTimeout(timer.current)), []);

    // Screenshots can open on a run that is done or going on.
    const opened = useRef(false);
    useEffect(() => {
        if (opened.current) return;
        opened.current = true;
        const now = dryRun(sql);
        // The page opens as the owner left it: the last run's rows under the query.
        if ((state === null || state === "result" || state === "running") && now.kind === "read") start(now, sql, state !== "running");
    }, [state, sql, start]);

    const select = useCallback(
        (key: string) => {
            if (key === selected) return;
            if (timer.current) clearTimeout(timer.current);
            setSelected(key);
            setRun({ phase: "idle" });
            setAsking(false);
            // Opening a table never costs money: it opens on the free preview, a view on its fields.
            const next = tableByKey.get(key);
            setTab(next?.kind === "view" ? "schema" : "preview");
            const text = drafts[key] ?? (next ? starterQuery(next) : "");
            checked.current = text;
            setDry(dryRun(text));
            setChecking(false);
        },
        [selected, drafts],
    );

    /** Days picked on the strip become the WHERE of the query. */
    const pickDays = useCallback(
        (from: string, to: string) => {
            const target = dry.kind === "read" && dry.main && !dry.main.via ? dry.main.table : table;
            const next = withDays(sql, target, from, to);
            setSql(next);
            checked.current = next;
            setDry(dryRun(next));
            setChecking(false);
        },
        [dry, sql, table, setSql],
    );

    const fix = useCallback(() => {
        if (dry.kind !== "error" || !dry.fix) return;
        const next = sql.slice(0, dry.offset) + sql.slice(dry.offset).replace(dry.fix.from, dry.fix.to);
        setSql(next);
    }, [dry, sql, setSql]);

    return { table, selected, select, tab, setTab, sql, setSql, dry, checking, run, runNow, stop, asking, setAsking, confirm, pickDays, fix };
}
export type Warehouse = ReturnType<typeof useWarehouse>;

/**
 * The tag "Send to agent" puts in the composer (12.4), for what is in view: the fields on Schema, the free rows on
 * Preview, the query with its dry run, or the rows of its last run.
 */
export function queryTag(w: Warehouse): AgentTag {
    const { table } = w;
    if (w.tab === "schema") return { kind: "structure", label: `${table.name}: structure`, detail: `Its ${table.schema.length} fields with the nested ones${table.partitionedBy ? `, ${partitionWords(table)?.toLowerCase()}` : ""}` };
    if (w.tab === "preview" && table.kind !== "view") return { kind: "rows", label: `${table.name}: ${previewRows(table).length} rows`, detail: "The free preview as a Markdown table, from BigQuery" };
    if (w.run.phase === "done") return { kind: "rows", label: `${table.name} query: ${fmt.int(w.run.result.rows.length)} rows`, detail: "The query and its rows as a Markdown table, from BigQuery" };
    if (w.dry.kind === "read") {
        const days = w.dry.main?.kept ? `${w.dry.main.kept.filter(Boolean).length} days, ` : "";
        return { kind: "query", label: `${table.name}: query, ${fmt.bytes(w.dry.billed)}`, detail: `The query and its dry run: ${days}${costWords(w.dry.dollars)}` };
    }
    return { kind: "query", label: `${table.name}: query`, detail: "The query as typed" };
}

/** The width of an element, for the narrow dock. */
export function useWidth<T extends HTMLElement>(): [React.RefObject<T | null>, number] {
    const ref = useRef<T>(null);
    const [width, setWidth] = useState(1400);
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const observer = new ResizeObserver(() => setWidth(element.clientWidth));
        observer.observe(element);
        setWidth(element.clientWidth);
        return () => observer.disconnect();
    }, []);
    return [ref, width];
}

// Words about a table ------------------------------------------------------------------------------------------------

export const sizeOf = (table: WarehouseTable) => (table.kind === "view" ? "View" : fmt.bytes(table.bytes));
export const rowsOf = (table: WarehouseTable) => (table.kind === "view" ? "No rows of its own" : `${fmt.compact(table.rows)} rows`);
export const changedOf = (table: WarehouseTable) => (table.modified.startsWith("Today") ? `Changed today at ${table.modified.slice(6)}` : `Changed ${table.modified}`);
export const partitionWords = (table: WarehouseTable) => (table.partitionedBy ? `Partitioned by day on ${partitionColumn(table)}` : null);
export const clusterWords = (table: WarehouseTable) => (table.clusteredBy?.length ? `Clustered by ${table.clusteredBy.join(", ")}` : null);

export function TableBadges({ table, compact = false }: { table: WarehouseTable; compact?: boolean }) {
    return (
        <>
            {table.partitionedBy ? (
                <Badge tone="blue" className={compact ? "!h-[18px] !px-1 !text-[11px]" : ""}>
                    <span title={`${partitionWords(table)}${table.name === "events" ? ", kept 90 days" : ""}`}>Partitioned</span>
                </Badge>
            ) : null}
            {table.clusteredBy?.length ? (
                <Badge className={compact ? "!h-[18px] !px-1 !text-[11px]" : ""}>
                    <span title={clusterWords(table) ?? ""}>Clustered</span>
                </Badge>
            ) : null}
            {table.kind === "view" ? (
                <Badge className={compact ? "!h-[18px] !px-1 !text-[11px]" : ""}>
                    <span title="A saved query: reading it runs the query">View</span>
                </Badge>
            ) : null}
        </>
    );
}

/** The connection, as every Data page shows it: its name, its tag, where it came from, and that it reads only. */
export function ConnectionLine({ stacked = false }: { stacked?: boolean }) {
    if (!connection) return null;
    return stacked ? (
        <div className="min-w-0">
            <div className="flex items-center gap-2.5">
                <span className="truncate text-[14px] font-semibold tracking-[-0.01em]">{connection.product}</span>
                <TagMark tag={connection.tag} size="sm" />
            </div>
            <Source connection={connection} className="mt-1 block break-words leading-[17px]" />
            <div className="mt-1.5 flex items-center gap-1.5 text-[12px]" style={{ color: g.mute }}>
                <Lock size={12} strokeWidth={stroke} aria-hidden />
                <span className="truncate">Read only, {connection.server}</span>
            </div>
        </div>
    ) : (
        <div className="flex min-w-0 items-center gap-3" title={`${connection.source.file} · ${connection.source.key}. Read only, ${connection.server}.`}>
            <span className="truncate text-[13px] font-semibold">{connection.product}</span>
            <TagMark tag={connection.tag} size="sm" />
            <Lock size={12} strokeWidth={stroke} className="ml-auto shrink-0" style={{ color: g.mute }} aria-label="Read only" />
        </div>
    );
}

/** The breadcrumb of project, dataset and table, whose last part opens the tree in a menu. */
export function TablePicker({ w, size = "md" }: { w: Warehouse; size?: "md" | "lg" }) {
    return (
        <nav aria-label="Table" className={`flex min-w-0 items-center gap-1.5 ${size === "lg" ? "text-[14px]" : "text-[13px]"}`}>
            <span className="truncate" style={{ color: g.soft }}>
                {projectId}
            </span>
            {connection ? (
                <span className="mx-1">
                    <TagMark tag={connection.tag} size="sm" />
                </span>
            ) : null}
            <span aria-hidden style={{ color: g.faint }}>
                /
            </span>
            <span style={{ color: g.soft }}>{w.table.dataset}</span>
            <span aria-hidden style={{ color: g.faint }}>
                /
            </span>
            <MenuButton label={`Table ${w.table.name}, pick another`} width={340} className="-ml-1 h-8 px-2" menu={(close) => <TableTree w={w} mode="full" root={false} onPicked={close} />}>
                <TableIcon table={w.table} size={14} />
                <span className="font-medium" style={{ color: g.text }}>
                    {w.table.name}
                </span>
                <ChevronDown size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            </MenuButton>
        </nav>
    );
}

// The SQL editor -------------------------------------------------------------------------------------------------------

const tokenColor: Record<TokenKind, string> = { keyword: "#4D9375", function: "#80A665", word: "#6AA8C4", quoted: "#C99076", string: "#C98A7D", number: "#4C9A91", op: "#8A8880", comment: "#758575", space: g.text };

/**
 * A SQL editor: a textarea over its own colored copy, so the caret and the selection are the browser's own.
 * The dates of the partition filter take the strip's color, and the dry run's error is underlined in red.
 * cmd-Return runs.
 */
export function SqlEditor({ w, gutter = true, minLines = 7, className = "", label = "Query", autoFocus = false }: { w: Warehouse; gutter?: boolean; minLines?: number; className?: string; label?: string; autoFocus?: boolean }) {
    const { sql, setSql, dry } = w;
    const over = dry.kind === "read" && dry.overCap;
    const dates = useMemo(() => partitionDateRanges(sql), [sql]);
    const error = dry.kind === "error" ? [dry.offset, dry.offset + dry.length] : null;
    const colored = useMemo(() => {
        const out: React.ReactNode[] = [];
        for (const token of tokenize(sql)) {
            if (token.kind === "space") {
                out.push(token.text);
                continue;
            }
            const date = dates.some(([from, to]) => token.start >= from && token.end <= to);
            const wrong = error && token.start < error[1] && token.end > error[0];
            out.push(
                <span
                    key={token.start}
                    style={{
                        color: date ? (over ? g.apricot : lit) : tokenColor[token.kind],
                        background: date ? (over ? overTint : litTint) : undefined,
                        borderRadius: date ? 4 : undefined,
                        fontStyle: token.kind === "comment" ? "italic" : undefined,
                        textDecoration: wrong ? `underline wavy ${g.red}` : undefined,
                        textUnderlineOffset: wrong ? 4 : undefined,
                    }}
                >
                    {token.text}
                </span>,
            );
        }
        return out;
    }, [sql, dates, error, over]);
    const lines = Math.max(sql.split("\n").length, minLines);
    const text = "text-[length:var(--code-size,13px)] leading-[var(--code-leading,21px)]";
    return (
        <div translate="no" className={`flex min-h-0 overflow-auto overscroll-contain rounded-[inherit] transition-shadow duration-150 [scrollbar-width:thin] focus-within:shadow-[inset_0_0_0_1px_rgba(237,236,234,0.16)] ${className}`}>
            {gutter ? (
                <div aria-hidden className={`${mono} ${text} shrink-0 select-none py-3 pl-4 pr-3 text-right tabular-nums`} style={{ color: g.faint }}>
                    {sql.split("\n").map((_, i) => (
                        <div key={i}>{i + 1}</div>
                    ))}
                </div>
            ) : null}
            <div className="relative w-max min-w-0 flex-1">
                <pre aria-hidden className={`${mono} ${text} m-0 min-w-full whitespace-pre py-3 ${gutter ? "pl-1 pr-6" : "px-4"}`} style={{ color: g.text, minHeight: `calc(${lines} * var(--code-leading, 21px) + 24px)` }}>
                    {colored}
                    {"\n"}
                </pre>
                <textarea
                    value={sql}
                    aria-label={label}
                    autoFocus={autoFocus}
                    spellCheck={false}
                    autoCapitalize="off"
                    autoCorrect="off"
                    wrap="off"
                    onChange={(event) => setSql(event.target.value)}
                    onKeyDown={(event) => {
                        if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
                            event.preventDefault();
                            w.runNow();
                        } else if (event.key === "Tab" && !event.shiftKey) {
                            event.preventDefault();
                            const area = event.currentTarget;
                            const at = area.selectionStart;
                            setSql(`${sql.slice(0, at)}  ${sql.slice(area.selectionEnd)}`);
                            requestAnimationFrame(() => area.setSelectionRange(at + 2, at + 2));
                        }
                    }}
                    className={`${mono} ${text} absolute inset-0 resize-none overflow-hidden whitespace-pre bg-transparent py-3 outline-none ${gutter ? "pl-1 pr-6" : "px-4"}`}
                    style={{ color: "transparent", caretColor: g.text, WebkitTextFillColor: "transparent" }}
                />
            </div>
        </div>
    );
}

// The cost line ----------------------------------------------------------------------------------------------------

/** The one note under the cost line that matters most for this query. */
function noteOf(dry: ReadRun): string | null {
    const main = dry.main;
    if (main?.via) return `${main.via.name} is a view on events. It groups by the day in Paris time, so a filter on day cannot skip any day: it reads all 90.`;
    if (dry.orBlocks) return "An OR in the WHERE keeps BigQuery from skipping days: it reads all of them.";
    if (main?.kept && !main.filtered && main.bytes > 0) return `No filter on DATE(${partitionColumn(main.table)}): it reads all ${main.kept.length} days. Pick days on the strip to read fewer.`;
    if (dry.limit !== null && dry.billed > 1024 ** 3) return `LIMIT does not lower the bytes: BigQuery reads the columns of every kept day, then keeps ${fmt.int(dry.limit)} rows.`;
    if (dry.clusterFilter) return `Clustered by ${dry.clusterFilter}: the bill can be lower than this, never higher.`;
    return null;
}

/** "This query reads 4.2 GB, about 3 cents", under the editor, following the typing (12.8.1). */
export function CostLine({ w, size = "md", notes = true, className = "" }: { w: Warehouse; size?: "md" | "lg"; notes?: boolean; className?: string }) {
    const { dry, checking } = w;
    const big = size === "lg";
    const line = big ? "text-[15px] leading-[22px]" : "text-[13px] leading-[20px]";
    const strong = "font-medium tabular-nums";
    let body: React.ReactNode;
    let note: React.ReactNode = null;
    let tone: string = g.soft;
    if (dry.kind === "empty") body = "Type a query. What it reads and what it costs shows here before it runs.";
    else if (dry.kind === "write") {
        tone = g.soft;
        body = (
            <>
                <Lock size={big ? 15 : 13} strokeWidth={stroke} className="mr-1.5 inline -translate-y-px" style={{ color: g.red }} aria-hidden />
                This connection reads only. The dry run says this statement is a <span className={`${mono} text-[0.94em]`} style={{ color: g.text }}>{dry.statement}</span>, so it is not sent.
            </>
        );
        note = "Edits stay off for a warehouse: the key in .env.local is analytics-reader, a BigQuery Data Viewer.";
    } else if (dry.kind === "error") {
        const [what, rest] = dry.message.split(/;\s*/);
        body = (
            <>
                <CircleAlert size={big ? 15 : 13} strokeWidth={stroke} className="mr-1.5 inline -translate-y-px" style={{ color: g.red }} aria-hidden />
                <span style={{ color: g.text }}>{what.replace(/ at \[\d+:\d+\]$/, "")}</span>
                {rest ? <span style={{ color: g.soft }}>. {rest.replace(/ at \[\d+:\d+\]$/, "")}</span> : null}
                {dry.fix ? (
                    <button type="button" onClick={w.fix} className="ml-2 inline-flex h-6 items-center rounded-md px-2 align-middle text-[12.5px] font-medium transition-colors duration-150 hover:bg-white/[0.1]" style={{ background: "rgba(255,255,255,0.06)", color: g.text }}>
                        Use {dry.fix.to.replace(/`/g, "").split(".").pop()}
                    </button>
                ) : null}
            </>
        );
        note = `BigQuery's dry run, at line ${dry.message.match(/\[(\d+):(\d+)\]/)?.[1] ?? "1"}. Nothing is billed for a check.`;
    } else {
        const over = dry.overCap;
        const zero = dry.billed === 0;
        const minimum = !zero && dry.bytes < dry.billed && dry.billed <= 10 * 1024 ** 2 * dry.reads.length;
        body = zero ? (
            <>
                This query reads <span className={strong} style={{ color: g.text }}>0 bytes</span>
                {dry.main?.kept ? ": no day of the table matches the WHERE." : ", free."}
            </>
        ) : (
            <>
                This query reads{" "}
                <span className={strong} style={{ color: over ? g.apricot : g.text }}>
                    {fmt.bytes(minimum ? dry.bytes : dry.billed)}
                </span>
                {minimum ? `, billed as the minimum of ${fmt.bytes(dry.billed)}` : ""}, {costWords(dry.dollars)}.
                {over ? (
                    <span style={{ color: g.apricot }}>
                        {" "}
                        Above your cap of {fmt.bytes(capBytes)}, so the run asks first.
                    </span>
                ) : null}
            </>
        );
        note = noteOf(dry);
    }
    return (
        <div className={`min-w-0 ${className}`} aria-live="polite" data-shot="cost-line">
            <p className={`${line} transition-opacity duration-150`} style={{ color: tone, opacity: checking ? 0.55 : 1 }}>
                {body}
                {checking ? (
                    <span className="ml-2 inline-flex align-middle">
                        <Working label="Checking what the query reads…" />
                    </span>
                ) : null}
            </p>
            {notes && note ? (
                <p className={`mt-0.5 ${big ? "text-[13px]" : "text-[12.5px]"} leading-[18px]`} style={{ color: g.mute }}>
                    {note}
                </p>
            ) : null}
        </div>
    );
}

/** The run button: Run, or Run with its price. cmd-Return does the same. */
export function RunButton({ w, priced = false, size = "md" }: { w: Warehouse; priced?: boolean; size?: "sm" | "md" }) {
    const { dry, run } = w;
    if (run.phase === "running")
        return (
            <Button tone="quiet" size={size} icon={Square} onClick={w.stop}>
                Stop
            </Button>
        );
    const blocked = dry.kind !== "read";
    const label = !priced || dry.kind !== "read" ? "Run" : dry.overCap ? "Run, above the cap" : dry.billed === 0 ? "Run, free" : `Run, ${costWords(dry.dollars)}`;
    return (
        <Button tone="primary" size={size} icon={Play} disabled={blocked} title={blocked ? (dry.kind === "write" ? "This connection reads only" : "Fix the query first") : "Run (cmd-Return)"} onClick={w.runNow}>
            {label}
            {!priced ? (
                <span className="ml-1 text-[11.5px] font-normal" style={{ color: "rgba(26,26,25,0.55)" }}>
                    ⌘↩
                </span>
            ) : null}
        </Button>
    );
}

// The partition strip ----------------------------------------------------------------------------------------------

const dayWords = (day: string) => new Date(`${day}T12:00:00Z`).toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short", timeZone: "UTC" });
const shortDay = (day: string) => new Date(`${day}T12:00:00Z`).toLocaleDateString("en-GB", { day: "numeric", month: "short", timeZone: "UTC" });

/** What the strip shows: the partitions of the table the query reads, and which ones it keeps. */
export function stripOf(w: Warehouse): { parts: Partition[]; kept: boolean[]; over: boolean; table: WarehouseTable; reason?: string } | null {
    const read = w.dry.kind === "read" ? w.dry.main : null;
    if (read?.kept) return { parts: partitionsOf(read.table) ?? [], kept: read.kept, over: w.dry.kind === "read" && w.dry.overCap, table: read.table };
    // A query that cannot run keeps no day: the selected table's days, all dim.
    const parts = partitionsOf(w.table);
    if (!parts || w.dry.kind === "read") return null;
    const reason = w.dry.kind === "error" ? "fix the query to see the days it reads" : w.dry.kind === "write" ? "this statement does not run" : "type a query to see the days it reads";
    return { parts, kept: parts.map(() => false), over: false, table: w.table, reason };
}

/** "9 to 15 Nov", "18 Aug to 15 Nov". */
function spanWords(first: string, last: string): string {
    const a = new Date(`${first}T12:00:00Z`);
    const b = new Date(`${last}T12:00:00Z`);
    return a.getUTCMonth() === b.getUTCMonth() ? `${a.getUTCDate()} to ${shortDay(last)}` : `${shortDay(first)} to ${shortDay(last)}`;
}

/** "7 of 90 days" and "9 to 15 Nov": what the WHERE keeps, in words. */
export function keptWords(kept: boolean[], parts: Partition[], reason?: string): { count: string; range: string; phrase: string } {
    const indices = kept.map((on, index) => (on ? index : -1)).filter((index) => index >= 0);
    const count = `${indices.length} of ${kept.length} days`;
    if (reason) return { count, range: reason, phrase: `${reason[0].toUpperCase()}${reason.slice(1)}` };
    if (!indices.length) return { count, range: "no day kept", phrase: `${count}, no day kept` };
    if (indices.length === kept.length) return { count, range: "every day", phrase: `All ${kept.length} days` };
    const first = parts[indices[0]].day;
    const last = parts[indices[indices.length - 1]].day;
    const contiguous = indices[indices.length - 1] - indices[0] + 1 === indices.length;
    const range = indices.length === 1 ? dayWords(first) : contiguous ? spanWords(first, last) : `between ${spanWords(first, last).replace(" to ", " and ")}`;
    return { count, range, phrase: `${count}, ${range}` };
}

/**
 * One bar per day, its height the bytes of that day (12.8.1). The days the WHERE keeps light up. Drag across days to
 * pick them: the WHERE changes to match. Arrow keys move the kept days, shift and an arrow grows them.
 */
export function PartitionStrip({
    w,
    height = 56,
    vertical = false,
    axis = true,
    annotate = false,
    gap = 2,
    neutral = false,
    band = false,
    onPicked,
    className = "",
}: {
    w: Warehouse;
    height?: number;
    vertical?: boolean;
    axis?: boolean;
    annotate?: boolean;
    gap?: number;
    /** No query in view: every day in one quiet tone, the table's history. */
    neutral?: boolean;
    /** A soft band behind the kept days, for the tall strips. */
    band?: boolean;
    onPicked?: () => void;
    className?: string;
}) {
    const strip = stripOf(w);
    const box = useRef<HTMLDivElement>(null);
    const [hover, setHover] = useState<number | null>(null);
    const [drag, setDrag] = useState<{ from: number; to: number } | null>(null);
    const reduced = useReducedMotion();
    if (!strip) return null;
    const { parts, kept, over } = strip;
    const max = Math.max(...parts.map((part) => part.bytes));
    const color = over ? g.apricot : lit;
    const indexAt = (event: React.PointerEvent) => {
        const rect = box.current?.getBoundingClientRect();
        if (!rect) return 0;
        const share = vertical ? (event.clientY - rect.top) / rect.height : (event.clientX - rect.left) / rect.width;
        const index = Math.floor(Math.max(0, Math.min(0.9999, share)) * parts.length);
        // The vertical strip lists the newest day first.
        return vertical ? parts.length - 1 - index : index;
    };
    const isLit = (index: number) => (drag ? index >= Math.min(drag.from, drag.to) && index <= Math.max(drag.from, drag.to) : !neutral && kept[index]);
    const finish = () => {
        if (!drag) return;
        const from = Math.min(drag.from, drag.to);
        const to = Math.max(drag.from, drag.to);
        setDrag(null);
        w.pickDays(parts[from].day, parts[to].day);
        onPicked?.();
    };
    const onKey = (event: React.KeyboardEvent) => {
        const forward = vertical ? "ArrowUp" : "ArrowRight";
        const back = vertical ? "ArrowDown" : "ArrowLeft";
        if (event.key !== forward && event.key !== back) return;
        event.preventDefault();
        const indices = kept.map((on, index) => (on ? index : -1)).filter((index) => index >= 0);
        let from = indices[0] ?? parts.length - 1;
        let to = indices[indices.length - 1] ?? parts.length - 1;
        const step = event.key === forward ? 1 : -1;
        if (event.shiftKey) to = Math.max(from, Math.min(parts.length - 1, to + step));
        else if (from + step >= 0 && to + step < parts.length) {
            from += step;
            to += step;
        }
        w.pickDays(parts[from].day, parts[to].day);
    };
    const { count, range } = keptWords(kept, parts, strip.reason);
    const launch = parts.findIndex((part) => part.note);
    const months = parts.map((part, index) => ({ index, day: part.day })).filter(({ day, index }) => day.endsWith("-01") && index > 2);
    const tip = hover !== null ? parts[hover] : null;

    const bars = parts.map((part, index) => {
        const on = isLit(index);
        const share = Math.max(0.04, part.bytes / max);
        return (
            <span
                key={part.day}
                className="relative min-h-0 min-w-0 flex-1 transition-colors duration-150"
                style={{
                    [vertical ? "width" : "height"]: `${share * 100}%`,
                    background: on ? color : hover === index ? "rgba(255,255,255,0.3)" : neutral ? "rgba(255,255,255,0.19)" : "rgba(255,255,255,0.11)",
                    opacity: drag && on ? 0.85 : 1,
                    borderRadius: vertical ? "0 2px 2px 0" : "2px 2px 0 0",
                }}
            />
        );
    });

    return (
        <div className={`relative select-none ${vertical ? "flex h-full min-h-0 flex-col" : ""} ${className}`}>
            <div
                ref={box}
                role="slider"
                tabIndex={0}
                aria-label={`Days of ${strip.table.name}`}
                aria-valuetext={`${count}, ${range}`}
                aria-valuemin={0}
                aria-valuemax={parts.length}
                aria-valuenow={kept.filter(Boolean).length}
                data-shot="partition-strip"
                data-kept={kept.filter(Boolean).length}
                onKeyDown={onKey}
                onPointerDown={(event) => {
                    event.currentTarget.setPointerCapture(event.pointerId);
                    const index = indexAt(event);
                    setDrag({ from: index, to: index });
                }}
                onPointerMove={(event) => {
                    const index = indexAt(event);
                    setHover(index);
                    if (drag) setDrag({ ...drag, to: index });
                }}
                onPointerUp={finish}
                onPointerCancel={() => setDrag(null)}
                onPointerLeave={() => !drag && setHover(null)}
                className={`relative flex cursor-crosshair rounded-[6px] outline-none focus-visible:shadow-[0_0_0_2px_rgba(237,236,234,0.35)] ${vertical ? "min-h-0 flex-1 flex-col-reverse items-start" : "items-end"}`}
                style={{ height: vertical ? undefined : height, gap, paddingTop: !vertical && annotate ? 16 : 0 }}
            >
                {band && !vertical && !neutral && !drag ? <Band kept={kept} gap={gap} over={over} top={annotate ? 16 : 0} /> : null}
                {bars}
                {annotate && launch >= 0 && !vertical ? (
                    <span className="pointer-events-none absolute top-0 -translate-x-1/2 whitespace-nowrap text-[11px]" style={{ left: `${((launch + 0.5) / parts.length) * 100}%`, color: g.mute }}>
                        3.0 launch
                    </span>
                ) : null}
                <AnimatePresence>
                    {tip && hover !== null && !drag ? (
                        <motion.div
                            key="tip"
                            initial={reduced ? false : { opacity: 0 }}
                            animate={{ opacity: 1 }}
                            exit={{ opacity: 0 }}
                            transition={{ duration: 0.12, ease }}
                            className="pointer-events-none absolute z-30 whitespace-nowrap rounded-[9px] px-2.5 py-1.5 text-[12px] leading-[17px]"
                            style={
                                vertical
                                    ? { right: "calc(100% + 10px)", top: `${((parts.length - 1 - hover + 0.5) / parts.length) * 100}%`, transform: "translateY(-50%)", background: g.menu, boxShadow: floatShadow }
                                    : { bottom: "calc(100% + 8px)", left: `${((hover + 0.5) / parts.length) * 100}%`, transform: `translateX(${hover < 8 ? "-12%" : hover > parts.length - 9 ? "-88%" : "-50%"})`, background: g.menu, boxShadow: floatShadow }
                            }
                        >
                            <div style={{ color: g.text }}>
                                {dayWords(tip.day)}
                                {tip.note ? <span style={{ color: g.mute }}>, {tip.note}</span> : null}
                            </div>
                            <div className="tabular-nums" style={{ color: g.mute }}>
                                {fmt.bytes(tip.bytes)} in {fmt.compact(tip.rows)} rows
                            </div>
                        </motion.div>
                    ) : null}
                </AnimatePresence>
            </div>
            {axis && !vertical ? (
                <div className="relative mt-1.5 h-4 text-[11.5px]" style={{ color: g.mute }}>
                    <span className="absolute left-0">{shortDay(parts[0].day)}</span>
                    {months.map(({ index, day }) => (
                        <span key={day} className="absolute -translate-x-1/2" style={{ left: `${((index + 0.5) / parts.length) * 100}%` }}>
                            {shortDay(day)}
                        </span>
                    ))}
                    <span className="absolute right-0">Today</span>
                </div>
            ) : null}
        </div>
    );
}

/** The band behind a run of kept days: where the query reads, as one shape. */
function Band({ kept, gap, over, top }: { kept: boolean[]; gap: number; over: boolean; top: number }) {
    const first = kept.indexOf(true);
    const last = kept.lastIndexOf(true);
    const n = kept.length;
    if (first < 0 || last - first + 1 === n) return null;
    const start = `calc(${(first / n) * 100}% + ${(first * gap) / n}px - 4px)`;
    const end = `calc(${((last + 1) / n) * 100}% + ${(last * gap) / n - ((n - 1) * gap) / n}px + 4px)`;
    return <span aria-hidden className="pointer-events-none absolute bottom-[-6px] rounded-[8px]" style={{ left: start, width: `calc(${end} - ${start})`, top: top - 6, background: over ? "rgba(242,166,90,0.08)" : "rgba(143,184,232,0.08)" }} />;
}

/** The labels beside a vertical strip: Mondays, the launch, today. Newest at the top, like the strip. */
export function VerticalDayLabels({ parts }: { parts: Partition[] }) {
    return (
        <div aria-hidden className="relative h-full w-[52px] shrink-0 text-[11px]" style={{ color: g.mute }}>
            {parts.map((part, index) => {
                const monday = new Date(`${part.day}T12:00:00Z`).getUTCDay() === 1;
                const last = index === parts.length - 1;
                const crowded = parts.some((other, at) => other.note && Math.abs(at - index) <= 2 && at !== index) || (!last && index >= parts.length - 3);
                if ((!monday || crowded) && !last && !part.note) return null;
                const top = ((parts.length - 1 - index + 0.5) / parts.length) * 100;
                return (
                    <span key={part.day} className="absolute right-0 -translate-y-1/2 whitespace-nowrap tabular-nums" style={{ top: `${top}%`, color: part.note ? g.soft : undefined }}>
                        {last ? "Today" : part.note ? "Launch" : shortDay(part.day)}
                    </span>
                );
            })}
        </div>
    );
}

// The tree of project, datasets and tables -----------------------------------------------------------------------------

const TableIcon = ({ table, size = 15 }: { table: WarehouseTable; size?: number }) => {
    const Icon = table.kind === "view" ? ScanSearch : Table2;
    return <Icon size={size} strokeWidth={stroke} className="shrink-0" style={{ color: table.kind === "view" ? hues[3] : g.soft }} aria-hidden />;
};

/**
 * Project, dataset, table (12.8.1). `full`: two lines a table, its size, rows and badges. `dense`: one line, rows and
 * size in columns. `quiet`: names only, the facts on hover.
 */
export function TableTree({ w, mode = "full", root = true, onPicked }: { w: Warehouse; mode?: "full" | "dense" | "quiet"; root?: boolean; onPicked?: () => void }) {
    const [closed, setClosed] = useState<Set<string>>(new Set());
    const [card, setCard] = useState<{ table: WarehouseTable; rect: DOMRect } | null>(null);
    const dense = mode === "dense";
    const rowHeight = dense ? "h-[26px]" : "h-8";
    const toggle = (name: string) =>
        setClosed((current) => {
            const next = new Set(current);
            if (next.has(name)) next.delete(name);
            else next.add(name);
            return next;
        });
    return (
        <div role="tree" aria-label={`Tables of ${projectId}`} className={dense ? "text-[12.5px]" : "text-[13px]"}>
            {root ? (
            <div className={`flex ${rowHeight} items-center gap-2 px-2`} style={{ color: g.soft }}>
                <Database size={dense ? 13 : 14} strokeWidth={stroke} aria-hidden style={{ color: g.mute }} />
                <span className="truncate font-medium" style={{ color: g.text }}>
                    {projectId}
                </span>
                {dense ? (
                    <span className="ml-auto text-[11.5px]" style={{ color: g.mute }}>
                        412 GB
                    </span>
                ) : null}
            </div>
            ) : null}
            {datasets.map((dataset) => {
                const open = !closed.has(dataset.name);
                return (
                    <div key={dataset.name} role="treeitem" aria-expanded={open} aria-selected={false}>
                        <button type="button" onClick={() => toggle(dataset.name)} className={`group flex ${rowHeight} w-full items-center gap-1.5 rounded-lg pl-2 pr-2 text-left transition-colors duration-150 hover:bg-[var(--tint)]`} style={{ color: g.soft }}>
                            <ChevronRight size={14} strokeWidth={stroke} className={`shrink-0 transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ color: g.mute }} aria-hidden />
                            <span className="truncate">{dataset.name}</span>
                            <span className="ml-auto tabular-nums text-[11.5px]" style={{ color: g.faint }}>
                                {dataset.tables.length}
                            </span>
                        </button>
                        {open ? (
                            <div role="group">
                                {dataset.tables.map((table) => {
                                    const key = keyOf(table);
                                    const on = key === w.selected;
                                    const pick = () => {
                                        w.select(key);
                                        onPicked?.();
                                    };
                                    if (mode === "full")
                                        return (
                                            <button
                                                key={key}
                                                type="button"
                                                role="treeitem"
                                                aria-selected={on}
                                                data-table={table.name}
                                                onClick={pick}
                                                title={`${table.description} ${changedOf(table)}.`}
                                                className={`mt-0.5 flex w-full flex-col gap-1 rounded-[10px] py-1.5 pl-[30px] pr-2.5 text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                                            >
                                                <span className="flex w-full items-center gap-2">
                                                    <TableIcon table={table} />
                                                    <span className="min-w-0 truncate" style={{ color: on ? g.text : g.soft }}>
                                                        {table.name}
                                                    </span>
                                                    <span className="ml-auto flex shrink-0 items-center gap-1">
                                                        <TableBadges table={table} compact />
                                                    </span>
                                                </span>
                                                <span className="block w-full truncate pl-[23px] text-[12px] tabular-nums" style={{ color: g.mute }}>
                                                    {table.kind === "view" ? "A saved query on events" : `${fmt.bytes(table.bytes)}, ${rowsOf(table)}`}
                                                </span>
                                            </button>
                                        );
                                    return (
                                        <button
                                            key={key}
                                            type="button"
                                            role="treeitem"
                                            aria-selected={on}
                                            data-table={table.name}
                                            onClick={pick}
                                            onMouseEnter={(event) => mode === "quiet" && setCard({ table, rect: event.currentTarget.getBoundingClientRect() })}
                                            onMouseLeave={() => setCard(null)}
                                            onFocus={(event) => mode === "quiet" && setCard({ table, rect: event.currentTarget.getBoundingClientRect() })}
                                            onBlur={() => setCard(null)}
                                            title={dense ? `${table.description} ${changedOf(table)}.` : undefined}
                                            className={`flex ${rowHeight} w-full items-center gap-2 rounded-lg ${dense ? "pl-[28px]" : "pl-[30px]"} pr-2 text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                                        >
                                            {dense ? null : <TableIcon table={table} size={15} />}
                                            <span className="min-w-0 flex-1 overflow-hidden whitespace-nowrap" style={{ color: on ? g.text : table.kind === "view" ? hues[3] : g.soft, maskImage: dense ? "linear-gradient(to right, #000 calc(100% - 14px), transparent)" : undefined }}>
                                                {table.name}
                                            </span>
                                            {dense ? (
                                                <>
                                                    {table.partitionedBy ? <span role="img" aria-label="Partitioned by day" title={partitionWords(table) ?? ""} className="size-[6px] shrink-0 rounded-[2px]" style={{ background: lit }} /> : null}
                                                    {table.clusteredBy ? <span role="img" aria-label="Clustered" title={clusterWords(table) ?? ""} className="size-[6px] shrink-0 rounded-full" style={{ background: g.soft }} /> : null}
                                                    <span className="w-[44px] shrink-0 text-right text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                                                        {table.kind === "view" ? "" : fmt.compact(table.rows)}
                                                    </span>
                                                    <span className="w-[48px] shrink-0 text-right text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                                                        {table.kind === "view" ? "view" : fmt.bytes(table.bytes)}
                                                    </span>
                                                </>
                                            ) : null}
                                        </button>
                                    );
                                })}
                            </div>
                        ) : null}
                    </div>
                );
            })}
            {card ? <HoverCard table={card.table} rect={card.rect} /> : null}
        </div>
    );
}

/** The facts of a table, floating beside its name in the quiet tree. */
function HoverCard({ table, rect }: { table: WarehouseTable; rect: DOMRect }) {
    const reduced = useReducedMotion();
    return createPortal(
        <motion.div
            role="tooltip"
            data-shot="table-card"
            initial={reduced ? false : { opacity: 0, x: -4 }}
            animate={{ opacity: 1, x: 0 }}
            transition={{ duration: 0.14, ease }}
            className="pointer-events-none fixed z-[200] w-[280px] rounded-[12px] p-3.5 text-[12.5px] leading-[18px]"
            style={{ left: rect.right + 10, top: Math.min(rect.top - 8, window.innerHeight - 200), background: g.menu, boxShadow: floatShadow, color: g.soft }}
        >
            <div className="flex items-center gap-2">
                <TableIcon table={table} size={14} />
                <span className="text-[13.5px] font-semibold" style={{ color: g.text }}>
                    {table.name}
                </span>
            </div>
            <p className="mt-1.5" style={{ color: g.mute }}>
                {table.description}
            </p>
            <div className="mt-3 grid grid-cols-2 gap-x-3 gap-y-1">
                <span style={{ color: g.mute }}>Size</span>
                <span className="tabular-nums" style={{ color: g.text }}>
                    {table.kind === "view" ? "Reads events" : fmt.bytes(table.bytes)}
                </span>
                <span style={{ color: g.mute }}>Rows</span>
                <span className="tabular-nums" style={{ color: g.text }}>
                    {table.kind === "view" ? "Computed" : fmt.int(table.rows)}
                </span>
                <span style={{ color: g.mute }}>Last change</span>
                <span style={{ color: g.text }}>{table.modified}</span>
            </div>
            <div className="mt-3 flex flex-wrap gap-1.5">
                <TableBadges table={table} />
            </div>
        </motion.div>,
        document.body,
    );
}

// The fields, as a tree ----------------------------------------------------------------------------------------------------

const modeWord = (field: WarehouseField) => (field.mode === "REQUIRED" ? "Required" : field.mode === "REPEATED" ? "Repeated" : "");

/**
 * The fields of a table, a STRUCT opening as a tree (12.8.1). `cost`: each field's bytes over the days the query keeps,
 * and a dot on the fields the query reads. A click on a field writes its path at the end of the query (`onPick`).
 */
export function SchemaTree({ w, table, dense = false, cost: costAsked = false, describe = true, onPick, initiallyOpen = ["device", "params", "params.value"] }: { w: Warehouse; table: WarehouseTable; dense?: boolean; cost?: boolean; describe?: boolean; onPick?: (path: string) => void; initiallyOpen?: string[] }) {
    // A view has no bytes of its own: its fields cost what its query reads.
    const cost = costAsked && table.kind !== "view";
    const [open, setOpen] = useState(() => new Set(initiallyOpen));
    const read = w.dry.kind === "read" ? w.dry.reads.find((item) => item.table === table || item.via === table) : null;
    const used = new Set(read?.columns ?? []);
    const keptBytes = (() => {
        const parts = partitionsOf(table);
        if (!parts) return table.bytes;
        const kept = read?.kept;
        return parts.reduce((sum, part, index) => sum + (kept ? (kept[index] ? part.bytes : 0) : part.bytes), 0);
    })();
    const isUsed = (path: string) => used.has(path) || [...used].some((item) => path.startsWith(`${item}.`) || item.startsWith(`${path}.`));
    const rows: React.ReactNode[] = [];
    const walk = (fields: WarehouseField[], depth: number, prefix: string) => {
        for (const field of fields) {
            const path = prefix ? `${prefix}.${field.name}` : field.name;
            const nested = !!field.fields?.length;
            const on = open.has(path);
            const reads = isUsed(path);
            const share = shareOf(table, path);
            rows.push(
                <div key={path} role="treeitem" aria-expanded={nested ? on : undefined} aria-level={depth + 1} aria-selected={false} data-field={path} className={`group grid items-center rounded-lg transition-colors duration-150 hover:bg-[var(--tint)] ${dense ? "min-h-[26px] text-[12.5px]" : "min-h-[34px] text-[13px]"}`} style={{ gridTemplateColumns: cost ? "minmax(0,1fr) auto" : describe ? "minmax(170px,1.1fr) 132px 76px minmax(0,1.6fr)" : "minmax(0,1fr) auto" }}>
                    <span className="flex min-w-0 items-center" style={{ paddingLeft: 6 + depth * (dense ? 14 : 18) }}>
                        {Array.from({ length: depth }, (_, i) => (
                            <span key={i} aria-hidden className="absolute h-full" style={{ left: 13 + i * (dense ? 14 : 18), width: 1, background: g.line }} />
                        ))}
                        {nested ? (
                            <button
                                type="button"
                                aria-label={on ? `Fold ${path}` : `Open ${path}`}
                                onClick={() =>
                                    setOpen((current) => {
                                        const next = new Set(current);
                                        if (next.has(path)) next.delete(path);
                                        else next.add(path);
                                        return next;
                                    })
                                }
                                className="mr-1 flex size-5 shrink-0 items-center justify-center rounded-md hover:bg-white/[0.08]"
                            >
                                <ChevronRight size={13} strokeWidth={stroke} className={`transition-transform duration-150 ${on ? "rotate-90" : ""}`} style={{ color: g.mute }} />
                            </button>
                        ) : (
                            <span className="mr-1 w-5 shrink-0" />
                        )}
                        {cost ? <span role={reads ? "img" : undefined} aria-label={reads ? "Read by the query" : undefined} aria-hidden={reads ? undefined : true} className="mr-2 size-[6px] shrink-0 rounded-full" style={{ background: reads ? lit : "transparent", boxShadow: reads ? undefined : `inset 0 0 0 1px ${g.faint}` }} /> : null}
                        {onPick ? (
                            <button type="button" onClick={() => onPick(path)} title={`Add ${path} to the query`} className={`${mono} shrink-0 rounded px-0.5 text-left hover:underline`} style={{ color: reads || !cost ? g.text : g.soft }}>
                                {field.name}
                            </button>
                        ) : (
                            <span className={`${mono} min-w-0 truncate`} style={{ color: g.text }}>
                                {field.name}
                            </span>
                        )}
                        {cost || !describe ? (
                            <span className={`${mono} ml-2 min-w-0 truncate text-[11.5px]`} style={{ color: g.mute }}>
                                {typeWord(field)}
                            </span>
                        ) : null}
                    </span>
                    {cost ? (
                        <span className="pl-3 pr-1.5 text-right text-[11.5px] tabular-nums" style={{ color: reads ? g.text : g.mute }}>
                            {fmt.bytes(keptBytes * share)}
                        </span>
                    ) : describe ? (
                        <>
                            <span className={`${mono} truncate text-[12px]`} style={{ color: g.soft }}>
                                {typeWord(field)}
                            </span>
                            <span className="text-[12px]" style={{ color: g.mute }}>
                                {modeWord(field)}
                            </span>
                            <span className="truncate pr-2 text-[12.5px]" style={{ color: g.mute }} title={field.description}>
                                {field.description ?? ""}
                            </span>
                        </>
                    ) : (
                        <span className="pr-1.5 text-[12px]" style={{ color: g.mute }}>
                            {modeWord(field)}
                        </span>
                    )}
                </div>,
            );
            if (nested && on && field.fields) walk(field.fields, depth + 1, path);
        }
    };
    walk(table.schema, 0, "");
    return (
        <div role="tree" aria-label={`Fields of ${table.name}`} translate="no" className="relative [&_[role=treeitem]]:relative">
            {describe && !cost ? (
                <div className="grid h-8 items-center text-[12px]" style={{ gridTemplateColumns: "minmax(170px,1.1fr) 132px 76px minmax(0,1.6fr)", color: g.mute }}>
                    <span className="pl-[32px]">Field</span>
                    <span>Type</span>
                    <span>Mode</span>
                    <span>About</span>
                </div>
            ) : null}
            {rows}
        </div>
    );
}

// The free preview -------------------------------------------------------------------------------------------------

type Flat = { key: string; label: string; type: string; width: number; get: (row: Row) => unknown; kind: "plain" | "chips" | "json" };

function flatColumns(table: WarehouseTable): Flat[] {
    const widths: Record<string, number> = { event_timestamp: 150, event_name: 158, user_pseudo_id: 200, user_id: 300, fight_id: 300, session_id: 116, "device.os": 92, "device.os_version": 120, "device.model": 120, "device.app_version": 140, "device.locale": 116, params: 330, "geo.country": 138, "geo.city": 112, id: 300, name: 220, status: 100, sport: 90, starts_at: 150, members: 96, started_at: 150, seconds: 90, screens: 260, received_at: 150, payload: 520 };
    return table.schema.flatMap((field): Flat[] => {
        if (field.type === "RECORD" && field.mode !== "REPEATED" && field.fields)
            return field.fields.map((sub) => ({ key: `${field.name}.${sub.name}`, label: `${field.name}.${sub.name}`, type: typeWord(sub), width: widths[`${field.name}.${sub.name}`] ?? 120, get: (row) => (row[field.name] as Record<string, unknown> | null)?.[sub.name] ?? null, kind: "plain" }));
        return [{ key: field.name, label: field.name, type: typeWord(field), width: widths[field.name] ?? 140, get: (row) => row[field.name], kind: field.mode === "REPEATED" ? "chips" : field.type === "JSON" ? "json" : "plain" }];
    });
}

/** A repeated field in a cell: `screen` standings, `engagement_ms` 14,212. */
function Chips({ value }: { value: unknown }) {
    if (!Array.isArray(value)) return <Null />;
    return (
        <span className="flex min-w-0 items-center gap-1.5">
            {value.map((item, index) => {
                if (typeof item === "string")
                    return (
                        <span key={index} className={`${mono} rounded-[5px] px-1.5 text-[11.5px] leading-[18px]`} style={{ background: "rgba(255,255,255,0.06)", color: g.soft }}>
                            {item}
                        </span>
                    );
                const entry = item as { key?: string; value?: Record<string, unknown> };
                const found = entry.value ? Object.values(entry.value).find((part) => part !== null && part !== undefined) : null;
                return (
                    <span key={index} className={`${mono} inline-flex shrink-0 items-center gap-1 rounded-[5px] px-1.5 text-[11.5px] leading-[18px]`} style={{ background: "rgba(255,255,255,0.06)" }}>
                        <span style={{ color: g.mute }}>{entry.key}</span>
                        <span style={{ color: g.text }}>{typeof found === "number" ? fmt.int(found) : String(found ?? "")}</span>
                    </span>
                );
            })}
        </span>
    );
}

function flatCell(column: Flat, row: Row) {
    const value = column.get(row);
    if (column.kind === "chips") return <Chips value={value} />;
    const type = column.type === "TIMESTAMP" ? "timestamp" : column.key.endsWith("_id") || column.key === "id" ? (typeof value === "string" && value.length === 36 ? "uuid" : "") : "";
    return <CellValue value={value as Row[string]} type={type} />;
}

export function previewGridColumns(table: WarehouseTable): GridColumn<Row>[] {
    return flatColumns(table).map((column) => ({ key: column.key, label: column.label, type: column.type, width: column.width, align: column.type.startsWith("INT") && column.kind === "plain" ? "right" : undefined, render: (row) => flatCell(column, row) }));
}

/** The free preview (12.8.1): stored rows, read without a query. A view has none. */
export function Preview({ table, density = "calm", className = "", onQuery }: { table: WarehouseTable; density?: "calm" | "dense"; className?: string; onQuery?: () => void }) {
    const rows = useMemo(() => previewRows(table), [table]);
    const columns = useMemo(() => previewGridColumns(table), [table]);
    if (table.kind === "view")
        return (
            <Empty title="A view has no preview" detail="It is a saved query on events: showing its rows means running it, and that reads all 90 days of events." action={onQuery ? <Button onClick={onQuery}>Query this view</Button> : null} />
        );
    return <Grid columns={columns} rows={rows} rowKey={(_, index) => String(index)} density={density} className={className} numbered />;
}

/** "Free preview: 12 of 971,546,314 rows" */
export function PreviewNote({ table, className = "" }: { table: WarehouseTable; className?: string }) {
    if (table.kind === "view") return null;
    return (
        <p className={`text-[12.5px] ${className}`} style={{ color: g.mute }}>
            <span style={{ color: g.soft }}>Free preview.</span> The first {previewRows(table).length} of {fmt.int(table.rows)} rows, read from storage: no query runs, nothing is billed.
        </p>
    );
}

function Empty({ title, detail, action }: { title: string; detail: string; action?: React.ReactNode }) {
    return (
        <div className="flex h-full flex-col items-center justify-center px-8 py-10 text-center">
            <p className="text-[14px] font-medium" style={{ color: g.text }}>
                {title}
            </p>
            <p className="mt-1.5 max-w-[44ch] text-[13px] leading-[1.55]" style={{ color: g.mute }}>
                {detail}
            </p>
            {action ? <div className="mt-4">{action}</div> : null}
        </div>
    );
}

// The result of a run ----------------------------------------------------------------------------------------------------

function resultColumns(result: RunResult): GridColumn<Row>[] {
    return result.columns.map((column) => ({
        key: column.key,
        label: column.label,
        type: column.type,
        width: column.type === "DATE" ? 150 : column.type.includes("STRUCT") ? 320 : column.type === "STRING" ? 220 : column.type.startsWith("INT") || column.type.startsWith("FLOAT") ? 150 : 190,
        align: column.align,
        render: (row) => {
            const value = row[column.key];
            if (Array.isArray(value)) return <Chips value={value} />;
            if (column.type === "DATE" && typeof value === "string") return <span className="tabular-nums">{value}</span>;
            return <CellValue value={value} type={column.type === "TIMESTAMP" ? "timestamp" : ""} />;
        },
    }));
}

/** The line after a run: "Read 4.2 GB in 3.1 s, about 3 cents. 7 rows." */
export function RunLine({ w, className = "" }: { w: Warehouse; className?: string }) {
    const now = useNow(100);
    const { run } = w;
    if (run.phase === "running")
        return (
            <p className={`flex items-center gap-2 text-[13px] ${className}`} style={{ color: g.soft }}>
                <Working label="Running…" />
                Running for {fmt.ms(Math.max(0, now - run.startedAt))}
                <span style={{ color: g.mute }}>, with a cap of {fmt.bytes(run.dry.overCap ? raisedCap(run.dry.billed) : capBytes)} sent as maximumBytesBilled</span>
            </p>
        );
    if (run.phase === "stopped")
        return (
            <p className={`text-[13px] ${className}`} style={{ color: g.soft }}>
                Stopped after {fmt.ms(run.ms)}. <span style={{ color: g.mute }}>BigQuery can still bill what it read before the stop.</span>
            </p>
        );
    if (run.phase !== "done") return null;
    const { result } = run;
    const rows = `${fmt.int(result.rows.length)} ${result.rows.length === 1 ? "row" : "rows"}`;
    return (
        <p className={`text-[13px] ${className}`} style={{ color: g.soft }} data-shot="run-line" title={result.cached ? undefined : `Slot time ${fmt.ms(result.slotMs)}`}>
            {result.cached ? (
                <>
                    <span style={{ color: g.text }}>From cache, free.</span> {rows} in {fmt.ms(result.ms)}.
                </>
            ) : (
                <>
                    Read <span className="font-medium tabular-nums" style={{ color: g.text }}>{fmt.bytes(result.billed)}</span> in {fmt.ms(result.ms)}, {costWords(run.dry.dollars)}. {rows}.
                </>
            )}
        </p>
    );
}

/** The rows of the last run, or what to do before the first one. */
export function Results({ w, density = "calm", className = "", idle }: { w: Warehouse; density?: "calm" | "dense"; className?: string; idle?: React.ReactNode }) {
    const { run } = w;
    const columns = useMemo(() => (run.phase === "done" ? resultColumns(run.result) : []), [run]);
    if (run.phase === "done") return <Grid columns={columns} rows={run.result.rows} rowKey={(_, index) => String(index)} density={density} className={className} numbered />;
    if (run.phase === "running")
        return (
            <div className={`flex items-center justify-center ${className}`}>
                <Working label="Running…" />
            </div>
        );
    return (
        <div className={`flex items-center justify-center px-8 text-center ${className}`}>
            {idle ?? (
                <p className="max-w-[46ch] text-[13px] leading-[1.6]" style={{ color: g.mute }}>
                    Nothing runs until you ask: press <Kbd>⌘</Kbd> <Kbd>↩</Kbd> or Run. A query above {fmt.bytes(capBytes)} asks first.
                </p>
            )}
        </div>
    );
}

/** The line after a run, and the way to see its rows as a chart (the next page). */
export function AfterRun({ w, className = "" }: { w: Warehouse; className?: string }) {
    const nav = useDataNav();
    if (w.run.phase === "idle") return null;
    return (
        <div className={`flex min-h-8 items-center gap-2 ${className}`}>
            <RunLine w={w} className="min-w-0 flex-1 truncate" />
            {w.run.phase === "done" ? (
                <Button tone="ghost" size="sm" icon={ChartColumn} onClick={() => nav.open("warehouse-pictures")}>
                    Open as a chart
                </Button>
            ) : null}
        </div>
    );
}

// The ask before a run above the cap ------------------------------------------------------------------------------------

function askWords(dry: ReadRun) {
    const instead = daysUnderCap(dry);
    const main = dry.main;
    return { instead: main?.kept && !main.via && instead > 0 && instead < main.kept.filter(Boolean).length ? instead : 0, cap: fmt.bytes(raisedCap(dry.billed)) };
}

function readRecent(w: Warehouse, days: number) {
    const main = w.dry.kind === "read" ? w.dry.main : null;
    const parts = main ? partitionsOf(main.table) : null;
    if (!parts) return;
    w.pickDays(parts[parts.length - days].day, parts[parts.length - 1].day);
    w.setAsking(false);
}

/** The ask, as a sheet over the page (12.8.1: "above it, the run asks first"). */
export function AskSheet({ w }: { w: Warehouse }) {
    if (!w.asking || w.dry.kind !== "read") return null;
    const dry = w.dry;
    const { instead, cap } = askWords(dry);
    return (
        <Sheet
            title={`Run a query that reads ${fmt.bytes(dry.billed)}?`}
            detail={
                <>
                    That is above your cap of {fmt.bytes(capBytes)} a query, and costs {costWords(dry.dollars)}. The cap goes with every query as <span className={mono}>maximumBytesBilled</span>, so BigQuery itself refuses a bigger read. Running it raises the cap to {cap}, for this query only.
                </>
            }
            onClose={() => w.setAsking(false)}
            width={500}
            actions={
                <>
                    <Button tone="ghost" onClick={() => w.setAsking(false)}>
                        Cancel
                    </Button>
                    {instead ? <Button onClick={() => readRecent(w, instead)}>Read the last {instead === 1 ? "day" : `${instead} days`} instead</Button> : null}
                    <Button tone="primary" onClick={w.confirm}>
                        Run once, up to {cap}
                    </Button>
                </>
            }
        />
    );
}

/** The ask, in place of the cost line: the same choice without covering the page. */
export function InlineAsk({ w, className = "" }: { w: Warehouse; className?: string }) {
    const reduced = useReducedMotion();
    if (!w.asking || w.dry.kind !== "read") return null;
    const dry = w.dry;
    const { instead, cap } = askWords(dry);
    return (
        <motion.div role="alertdialog" aria-label={`Run a query that reads ${fmt.bytes(dry.billed)}?`} initial={reduced ? false : { opacity: 0, y: -4 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.16, ease }} className={`rounded-[12px] px-4 py-3 ${className}`} style={{ background: overTint, boxShadow: "inset 0 0 0 1px rgba(242,166,90,0.28)" }}>
            <p className="text-[13px] leading-[20px]" style={{ color: g.text }}>
                Run a query that reads <span className="font-medium tabular-nums">{fmt.bytes(dry.billed)}</span>, {costWords(dry.dollars)}?
            </p>
            <p className="mt-0.5 text-[12.5px] leading-[18px]" style={{ color: g.soft }}>
                Your cap is {fmt.bytes(capBytes)} a query, sent as <span className={mono}>maximumBytesBilled</span> so BigQuery refuses by itself. This run raises it to {cap}, once.
            </p>
            <div className="mt-2.5 flex flex-wrap items-center gap-2">
                <Button tone="primary" size="sm" onClick={w.confirm}>
                    Run once, up to {cap}
                </Button>
                {instead ? (
                    <Button size="sm" onClick={() => readRecent(w, instead)}>
                        Read the last {instead === 1 ? "day" : `${instead} days`} instead
                    </Button>
                ) : null}
                <Button tone="ghost" size="sm" onClick={() => w.setAsking(false)}>
                    Cancel
                </Button>
            </div>
        </motion.div>
    );
}

// Small things -----------------------------------------------------------------------------------------------------------

/** Adds a field to the query: after the last name of the SELECT list. */
export function addField(w: Warehouse, path: string) {
    const sql = w.sql;
    const from = sql.search(/\n?\s*\bFROM\b/i);
    if (from < 0) {
        w.setSql(`${sql.replace(/\s*$/, "")}${sql.trim() ? ", " : "SELECT "}${path}`);
        return;
    }
    const head = sql.slice(0, from);
    if (/\bSELECT\s+\*\s*$/i.test(head)) {
        w.setSql(sql.replace(/\bSELECT\s+\*/i, `SELECT ${path}`));
        return;
    }
    w.setSql(`${head},\n       ${path}${sql.slice(from)}`);
}

export const tableTitle = (table: WarehouseTable) => `${table.dataset}.${table.name}`;

