"use client";

// What the console shows besides the editor: the connection and its dialect, the run controls, the results grid with
// its time, EXPLAIN drawn as steps you can read, the history, "Ask in words", and BigQuery's cost line. The variants
// arrange these; the parts stay the same, so the five read as one product.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowUp, Clock, CornerDownLeft, Download, Play, RotateCcw, Sparkles, Square, TriangleAlert } from "lucide-react";
import { useEffect, useMemo, useRef, useState } from "react";
import { connectionById, dialects, type Row } from "../../data";
import { Button, CellValue, Grid, Kbd, MenuButton, MenuItem, MenuLabel, SendToAgent, Source, TagMark, Working, ease, fmt, g, hues, mono, say, stroke, useDataNav, useNow, type GridColumn } from "../../kit";
import { quoteExample, SqlText, type ConsoleState, type HistoryItem, type Shown } from "./console";
import { askExamples, askWriter, dryRun, type Plan, type PlanNode, type QueryResult } from "./engine";
import { getDialect } from "./logic";

// The connection, and the dialect switch -------------------------------------------------------------------------------

const local = connectionById.get("pg-local");
const warehouse = connectionById.get("bigquery");

/** Whose console it is: the connection with its tag and where it came from; a preview for a dialect with no connection. */
export function ConnectionTitle({ c, source = true, size = "md" }: { c: ConsoleState; source?: boolean; size?: "sm" | "md" }) {
    const connection = c.dialect === "postgres" ? local : c.dialect === "bigquery" ? warehouse : null;
    const title = size === "md" ? "text-[14px]" : "text-[13px]";
    if (!connection)
        return (
            <div className="flex min-w-0 items-baseline gap-2.5">
                <span className={`${title} shrink-0 font-semibold tracking-[-0.01em]`} style={{ color: g.text }}>
                    {getDialect(c.dialect).name}
                </span>
                <span className="truncate text-[12.5px]" style={{ color: g.mute }}>
                    A preview of the menu: no {getDialect(c.dialect).name} connection in this workspace
                </span>
            </div>
        );
    return (
        <div className="flex min-w-0 items-center gap-2.5">
            <span className={`${title} shrink-0 font-semibold tracking-[-0.01em]`} style={{ color: g.text }}>
                {connection.name}
            </span>
            <TagMark tag={connection.tag} size="sm" />
            {source ? <Source connection={connection} className="hidden truncate min-[1100px]:inline" /> : null}
        </div>
    );
}

/** The dialect of the console. The connection sets it; this switch previews the same menu in the seven others. */
export function DialectMenu({ c, className = "" }: { c: ConsoleState; className?: string }) {
    const current = getDialect(c.dialect);
    return (
        <MenuButton
            label={`Dialect: ${current.name}`}
            width={286}
            align="right"
            className={`h-7 px-2 text-[12.5px] ${className}`}
            menu={(close) => (
                <>
                    <MenuLabel>The menu speaks</MenuLabel>
                    {dialects.map((dialect) => (
                        <MenuItem
                            key={dialect.id}
                            selected={dialect.id === c.dialect}
                            hint={<span className={mono}>{quoteExample(dialect.id)}</span>}
                            onClick={() => {
                                c.setDialect(dialect.id);
                                close();
                            }}
                        >
                            {dialect.id === "postgres" && local ? local.server : dialect.name}
                        </MenuItem>
                    ))}
                    <p className="px-2.5 pb-1.5 pt-2 text-[12px] leading-[1.45]" style={{ color: g.mute }}>
                        The connection sets the dialect. The others show how the same menu answers there.
                    </p>
                </>
            )}
        >
            <span style={{ color: g.soft }}>{c.dialect === "postgres" && local ? local.server : current.name}</span>
            <svg width="10" height="10" viewBox="0 0 10 10" aria-hidden style={{ color: g.mute }}>
                <path d="M2.5 4 5 6.5 7.5 4" fill="none" stroke="currentColor" strokeWidth="1.4" strokeLinecap="round" strokeLinejoin="round" />
            </svg>
        </MenuButton>
    );
}

// Run, Explain, Stop, Ask ------------------------------------------------------------------------------------------

const why = (c: ConsoleState) => (c.dialect === "bigquery" ? "BigQuery runs on the warehouse page, with its cost cap" : `No ${getDialect(c.dialect).name} connection in this workspace`);

export function RunButton({ c, size = "sm", keys = true }: { c: ConsoleState; size?: "sm" | "md"; keys?: boolean }) {
    if (c.running)
        return (
            <Button tone="danger" size={size} icon={Square} onClick={c.stop} title="Stop (⌘.): sends Postgres's cancel request">
                Stop
            </Button>
        );
    return (
        <Button tone="primary" size={size} icon={Play} disabled={!c.runsHere || !c.statement} onClick={() => c.runNow(false)} title={c.runsHere ? "Run the statement under the caret (⌘↩)" : why(c)}>
            Run
            {keys ? <span className="ml-0.5 text-[11.5px] font-normal opacity-60">⌘↩</span> : null}
        </Button>
    );
}

export function ExplainButton({ c, size = "sm" }: { c: ConsoleState; size?: "sm" | "md" }) {
    return (
        <Button tone="ghost" size={size} disabled={!c.runsHere || !c.statement || !!c.running} onClick={() => c.runNow(true)} title={c.runsHere ? "Explain the statement under the caret (⌘E)" : why(c)}>
            Explain
        </Button>
    );
}

export function AskButton({ c, size = "sm", label = "Ask in words" }: { c: ConsoleState; size?: "sm" | "md"; label?: string }) {
    return (
        <Button tone="ghost" size={size} icon={Sparkles} disabled={!c.runsHere} onClick={c.openAsk} title={c.runsHere ? "A sentence becomes SQL on the real schema (⌘K)" : why(c)}>
            {label}
        </Button>
    );
}

/** The time a run takes, live, while it runs. */
export function RunningLine({ c, className = "" }: { c: ConsoleState; className?: string }) {
    const now = useNow(100);
    if (!c.running) return null;
    const elapsed = Math.max(0, now - c.running.started);
    return (
        <span className={`inline-flex items-center gap-2 text-[12.5px] tabular-nums ${className}`} style={{ color: g.soft }}>
            <Working label="Running" />
            Running, {fmt.ms(elapsed)}
            <span style={{ color: g.mute }}>Stops by itself at 30 s</span>
        </span>
    );
}

/** BigQuery says before a run how much it will read, from a dry run, which is free (12.7, point 2). */
export function CostLine({ c, className = "" }: { c: ConsoleState; className?: string }) {
    const nav = useDataNav();
    const range = c.statement;
    const estimate = useMemo(() => (c.dialect === "bigquery" && range ? dryRun(c.text.slice(range.from, range.to)) : null), [c.dialect, c.text, range]);
    if (c.dialect !== "bigquery") return null;
    return (
        <div className={`flex items-center gap-3 text-[12.5px] ${className}`}>
            {estimate ? (
                <span style={{ color: estimate.overCap ? g.apricot : g.soft }}>
                    This query reads {fmt.bytes(estimate.bytes)}, {fmt.cost(estimate.cost)}
                    <span style={{ color: g.mute }}>
                        {estimate.partitions ? `, ${estimate.partitions} of ${estimate.total} days` : ""}
                        {estimate.overCap ? ". Above the cap of 10 GB: a run asks first" : ", from a dry run, which is free"}
                    </span>
                </span>
            ) : (
                <span style={{ color: g.mute }}>The dry run waits for a table</span>
            )}
            <Button tone="ghost" size="sm" className="ml-auto" onClick={() => nav.open("warehouse-table")}>
                Open in the warehouse
            </Button>
        </div>
    );
}

// The results ------------------------------------------------------------------------------------------------------

const numeric = (type: string) => /int|numeric|decimal|double|float|real|bigint/i.test(type);

function widthOf(name: string, type: string, rows: Row[]): number {
    let chars = Math.max(name.length + 2, type.length);
    for (const row of rows.slice(0, 60)) {
        const value = row[name];
        const length = value === null || value === undefined ? 4 : typeof value === "object" ? Math.min(46, JSON.stringify(value).length) : /^\d{4}-\d{2}-\d{2}T/.test(String(value)) ? 14 : String(value).length;
        chars = Math.max(chars, length);
    }
    return Math.max(76, Math.min(380, Math.round(chars * 7.3 + 28)));
}

export function ResultTable({ result, density = "calm", className = "" }: { result: QueryResult; density?: "calm" | "dense"; className?: string }) {
    const [selected, setSelected] = useState<string | null>(null);
    const columns: GridColumn<Row>[] = useMemo(
        () => result.columns.map((column) => ({ key: column.name, label: column.name, type: column.type, width: widthOf(column.name, column.type, result.rows), align: numeric(column.type) ? "right" : "left", render: (row: Row) => <CellValue value={row[column.name]} type={column.type} /> })),
        [result],
    );
    return <Grid columns={columns} rows={result.rows} rowKey={(_, index) => String(index)} selected={selected} onSelect={(key) => setSelected(key)} density={density} numbered={density === "dense"} className={className} />;
}

const csv = (result: QueryResult) => [result.columns.map((column) => column.name).join(","), ...result.rows.map((row) => result.columns.map((column) => cellText(row[column.name], true)).join(","))].join("\n");
function cellText(value: unknown, quoteCsv = false): string {
    if (value === null || value === undefined) return quoteCsv ? "" : "NULL";
    const text = typeof value === "object" ? JSON.stringify(value) : String(value);
    return quoteCsv && /[",\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
}
function download(name: string, body: string, type: string) {
    const url = URL.createObjectURL(new Blob([body], { type }));
    const link = document.createElement("a");
    link.href = url;
    link.download = name;
    link.click();
    URL.revokeObjectURL(url);
}

/** Export (12.2): the rows as CSV or JSON, or copied as a Markdown table. */
export function ExportMenu({ result }: { result: QueryResult }) {
    return (
        <MenuButton label="Export the rows" align="right" width={240} className="h-7 px-2 text-[12.5px]" menu={(close) => (
            <>
                <MenuItem
                    onClick={() => {
                        const head = `| ${result.columns.map((column) => column.name).join(" | ")} |`;
                        const rule = `| ${result.columns.map(() => "---").join(" | ")} |`;
                        const body = result.rows.map((row) => `| ${result.columns.map((column) => cellText(row[column.name]).replace(/\|/g, "\\|")).join(" | ")} |`);
                        void navigator.clipboard?.writeText([head, rule, ...body].join("\n"));
                        say(`Copied ${fmt.int(result.rows.length)} rows as a Markdown table`);
                        close();
                    }}
                >
                    Copy as a Markdown table
                </MenuItem>
                <MenuItem
                    onClick={() => {
                        download("result.csv", csv(result), "text/csv");
                        close();
                    }}
                    hint="CSV"
                >
                    Export as CSV
                </MenuItem>
                <MenuItem
                    onClick={() => {
                        download("result.json", JSON.stringify(result.rows, null, 2), "application/json");
                        close();
                    }}
                    hint="JSON"
                >
                    Export as JSON
                </MenuItem>
            </>
        )}>
            <Download size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            <span style={{ color: g.soft }}>Export</span>
        </MenuButton>
    );
}

/** "7 rows in 14 ms". */
export function Facts({ shown }: { shown: Shown | null }) {
    if (!shown) return null;
    const outcome = shown.outcome;
    if (outcome.kind === "rows") return <span className="tabular-nums">{`${fmt.int(outcome.result.rows.length)} ${outcome.result.rows.length === 1 ? "row" : "rows"} in ${fmt.ms(outcome.ms)}`}</span>;
    if (outcome.kind === "write") return <span className="tabular-nums">{`${writeWords(outcome.message)} in ${fmt.ms(outcome.ms)}`}</span>;
    if (outcome.kind === "error") return <span style={{ color: g.red }}>{outcome.message.startsWith("canceling statement due to user") ? "Stopped" : "Failed"}</span>;
    return null;
}
function writeWords(message: string): string {
    const n = Number(message.split(" ").pop());
    const rows = `${fmt.int(n)} ${n === 1 ? "row" : "rows"}`;
    return message.startsWith("UPDATE") ? `${rows} updated` : message.startsWith("DELETE") ? `${rows} deleted` : `${rows} inserted`;
}

export const resultTag = (result: QueryResult) => ({ kind: "query" as const, label: `Query result: ${fmt.int(result.rows.length)} rows`, detail: "The SQL and the rows as a Markdown table, from Local" });

/** The answer of the last run: its rows, the rows a write changed, or Postgres's error. */
export function ResultBody({ c, density = "calm", empty }: { c: ConsoleState; density?: "calm" | "dense"; empty?: React.ReactNode }) {
    if (!c.runsHere) return <PreviewNote c={c} />;
    if (c.running && !c.running.explain)
        return (
            <div className="flex h-full flex-col items-center justify-center gap-3 px-8 text-center">
                <RunningLine c={c} />
                <p className="max-w-[46ch] text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                    Postgres reads every note of strava_activities for this one. Stop sends its cancel request.
                </p>
                <Button tone="danger" size="sm" icon={Square} onClick={c.stop}>
                    Stop
                </Button>
            </div>
        );
    const shown = c.shown;
    if (!shown) return <>{empty ?? <Quiet title="Nothing has run yet" detail="⌘↩ runs the statement under the caret. Its rows come here, with the time it took." />}</>;
    const outcome = shown.outcome;
    if (outcome.kind === "rows") return outcome.result.rows.length ? <ResultTable result={outcome.result} density={density} className="h-full" /> : <Quiet title="No rows" detail={`The query ran in ${fmt.ms(outcome.ms)} and nothing matched its conditions.`} />;
    if (outcome.kind === "write")
        return outcome.result?.rows.length ? (
            <ResultTable result={outcome.result} density={density} className="h-full" />
        ) : (
            <Quiet title={writeWords(outcome.message).replace(/^./, (first) => first.toUpperCase())} detail={`In one transaction on Local, in ${fmt.ms(outcome.ms)}.`} />
        );
    if (outcome.kind === "error") return <ErrorView c={c} shown={shown} />;
    return null;
}

function Quiet({ title, detail }: { title: string; detail: string }) {
    return (
        <div className="flex h-full flex-col items-center justify-center px-8 pb-6 text-center">
            <p className="text-[13.5px] font-medium" style={{ color: g.text }}>
                {title}
            </p>
            <p className="mt-1.5 max-w-[48ch] text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                {detail}
            </p>
        </div>
    );
}

/** Postgres's error, as psql shows it: the message, the line with the place marked, the hint, and the fix when there is one. */
function ErrorView({ c, shown }: { c: ConsoleState; shown: Shown }) {
    const outcome = shown.outcome;
    if (outcome.kind !== "error") return null;
    const stopped = outcome.message.startsWith("canceling statement due to user");
    const sql = outcome.sql;
    const at = outcome.position ?? null;
    const lineStart = at === null ? 0 : sql.lastIndexOf("\n", at - 1) + 1;
    const lineEnd = at === null ? 0 : (sql.indexOf("\n", at) + 1 || sql.length + 1) - 1;
    const lineNumber = at === null ? 0 : sql.slice(0, at).split("\n").length;
    const word = at === null ? "" : /^[\w"`.]+/.exec(sql.slice(at))?.[0] ?? "";
    const problem = at === null || shown.from < 0 ? null : c.problems.find((item) => item.from === shown.from + at && item.suggestion);
    return (
        <div className="h-full overflow-auto px-6 py-5">
            <div className="flex items-start gap-2.5">
                {stopped ? <Square size={14} strokeWidth={stroke} className="mt-[3px] shrink-0" style={{ color: g.soft }} aria-hidden /> : <TriangleAlert size={15} strokeWidth={stroke} className="mt-[2px] shrink-0" style={{ color: g.red }} aria-hidden />}
                <div className="min-w-0 space-y-2.5">
                    <p className="text-[13.5px] leading-[1.5]" style={{ color: stopped ? g.text : "#F1A79F" }}>
                        {stopped ? "Stopped" : outcome.message.charAt(0).toUpperCase() + outcome.message.slice(1)}
                    </p>
                    {at !== null ? (
                        <div className={`${mono} rounded-[8px] px-3 py-2 text-[12.5px] leading-[20px]`} style={{ background: "rgba(255,255,255,0.035)" }}>
                            <span className="mr-3 select-none" style={{ color: g.faint }}>
                                {lineNumber}
                            </span>
                            <SqlText text={sql.slice(lineStart, at)} dialect="postgres" />
                            <span className="underline decoration-wavy decoration-[1px] underline-offset-[4px]" style={{ color: code(word), textDecorationColor: "rgba(229,133,123,0.85)" }}>
                                {word}
                            </span>
                            <SqlText text={sql.slice(at + word.length, lineEnd)} dialect="postgres" />
                        </div>
                    ) : null}
                    {outcome.hint ? (
                        <p className="max-w-[72ch] text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                            {outcome.hint}
                        </p>
                    ) : null}
                    <div className="flex items-center gap-2 pt-0.5">
                        {problem?.suggestion ? (
                            <Button tone="quiet" size="sm" onClick={() => c.fix(problem)}>
                                Use {problem.suggestion}
                            </Button>
                        ) : null}
                        {at !== null && shown.from >= 0 ? (
                            <Button tone="ghost" size="sm" onClick={() => c.showAt(shown.from + at)}>
                                Show in the editor
                            </Button>
                        ) : null}
                        {stopped ? (
                            <Button tone="ghost" size="sm" icon={RotateCcw} onClick={() => c.runNow(false, outcome.sql)}>
                                Run again
                            </Button>
                        ) : null}
                    </div>
                </div>
            </div>
        </div>
    );
}
const code = (word: string) => (/^[`"]/.test(word) ? "#6AA8C4" : "#DBD7CA");

/** For a dialect with no connection here: what the switch shows, and why nothing runs. */
export function PreviewNote({ c }: { c: ConsoleState }) {
    const dialect = getDialect(c.dialect);
    return (
        <div className="h-full overflow-auto px-6 py-5">
            <p className="text-[13.5px] font-medium" style={{ color: g.text }}>
                {c.dialect === "bigquery" ? "BigQuery runs on the warehouse page" : `What ${dialect.name} adds`}
            </p>
            <p className="mt-1 max-w-[62ch] text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                {c.dialect === "bigquery" ? "There the cost cap asks before a big run. Here the menu completes the project, the datasets and the tables, and the line under the editor says what a run would read." : `The menu here uses ${dialect.name}'s own words, its types and its quoting. Nothing runs: the workspace has no ${dialect.name} connection.`}
            </p>
            <ul className="mt-4 space-y-2">
                {dialect.extras.map((extra) => (
                    <li key={extra.text} className="flex items-baseline gap-4">
                        <code className={`${mono} w-[46%] min-w-0 shrink-0 truncate text-[12.5px]`}>
                            <SqlText text={extra.text} dialect={c.dialect} />
                        </code>
                        <span className="min-w-0 text-[12.5px]" style={{ color: g.soft }}>
                            {extra.doc}
                        </span>
                    </li>
                ))}
                <li className="flex items-baseline gap-4">
                    <code className={`${mono} w-[46%] shrink-0 text-[12.5px]`} style={{ color: g.soft }}>
                        {dialect.types.slice(0, 5).join(", ")}
                    </code>
                    <span className="text-[12.5px]" style={{ color: g.soft }}>
                        Its types
                    </span>
                </li>
            </ul>
        </div>
    );
}

// EXPLAIN, drawn as steps you can read --------------------------------------------------------------------------------

type Step = { node: PlanNode; number: number; depth: number; self: number; inputs: number[]; sentence: string; aside: string };

function sentenceOf(node: PlanNode): string {
    const detail = node.detail;
    const table = /on (\w+)/.exec(detail)?.[1] ?? "";
    const cond = /(?:Index cond|Filter|Recheck cond|Hash cond): (.+)$/.exec(detail)?.[1]?.replace(/^\(|\)$/g, "").replace(/::\w+/g, "").replace(/~~\*/g, "ILIKE").replace(/~~/g, "LIKE") ?? "";
    switch (node.op) {
        case "Seq Scan":
            return cond ? `Reads every row of ${table} and keeps those where ${cond}` : `Reads every row of ${table}`;
        case "Index Scan":
            return `Finds the rows of ${table} where ${cond}, with the index ${/using (\w+)/.exec(detail)?.[1] ?? ""}`;
        case "Bitmap Index Scan":
            return `Finds the pages to read with ${/on (\w+)/.exec(detail)?.[1] ?? "the index"}`;
        case "Bitmap Heap Scan":
            return `Reads those pages of ${table} and keeps the rows where ${cond}`;
        case "Subquery Scan":
            return `Runs the view ${table}${cond ? ` and keeps the rows where ${cond}` : ""}`;
        case "Hash":
            return `Keeps the ${fmt.int(node.rows)} rows before in a hash table`;
        case "Hash Join":
            return `Joins the rows where ${cond}`;
        case "HashAggregate":
            return `Groups by ${detail.replace("Group key: ", "")}`;
        case "Aggregate":
            return "Adds up all the rows into one";
        case "Sort": {
            const key = detail.replace("Sort key: ", "");
            return key.endsWith(" DESC") ? `Sorts by ${key.replace(/ DESC$/, "")}, largest first` : `Sorts by ${key}`;
        }
        case "Limit":
            return `Keeps the first ${detail.replace(" rows", "")} rows`;
        default:
            return `${node.op} ${detail}`;
    }
}

function stepsOf(plan: Plan): Step[] {
    const childrenOf = (id: number) => plan.nodes.filter((node) => node.parent === id);
    const steps: Step[] = [];
    const numberOf = new Map<number, number>();
    const visit = (node: PlanNode, depth: number) => {
        const children = childrenOf(node.id);
        for (const child of children) visit(child, depth + 1);
        const self = Math.max(0, node.ms - children.reduce((sum, child) => sum + child.ms, 0));
        numberOf.set(node.id, steps.length + 1);
        steps.push({ node, number: steps.length + 1, depth, self, inputs: children.map((child) => numberOf.get(child.id) ?? 0), sentence: sentenceOf(node), aside: node.op });
    };
    const root = plan.nodes.find((node) => node.parent === null);
    if (root) visit(root, 0);
    return steps.map((step) => (step.node.op === "Hash" ? { ...step, sentence: `Keeps the ${fmt.int(step.node.rows)} rows of step ${step.inputs[0]} in a hash table` } : step.node.op === "Hash Join" ? { ...step, sentence: `${step.sentence}, from steps ${step.inputs.join(" and ")}` } : step));
}

/** EXPLAIN as a plan you can read: each step in the order it runs, in words, with its rows and its own time. */
export function PlanView({ c, density = "calm", form = "steps" }: { c: ConsoleState; density?: "calm" | "dense"; form?: "steps" | "tree" }) {
    if (!c.runsHere) return <PreviewNote c={c} />;
    if (c.running?.explain)
        return (
            <div className="flex h-full items-center justify-center">
                <RunningLine c={c} />
            </div>
        );
    const outcome = c.plan?.outcome;
    if (!outcome || outcome.kind !== "plan")
        return (
            <div className="flex h-full flex-col items-center justify-center px-8 pb-6 text-center">
                <p className="text-[13.5px] font-medium" style={{ color: g.text }}>
                    No plan yet
                </p>
                <p className="mt-1.5 max-w-[46ch] text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                    Explain runs the statement under the caret with EXPLAIN ANALYZE and draws what Postgres did, step by step.
                </p>
                <div className="mt-4">
                    <Button tone="quiet" size="sm" disabled={!c.statement} onClick={() => c.runNow(true)}>
                        Explain this statement
                    </Button>
                </div>
            </div>
        );
    const plan = outcome.plan;
    const steps = stepsOf(plan);
    const slowest = steps.reduce((best, step) => (step.self > best.self ? step : best), steps[0]);
    const maxSelf = Math.max(...steps.map((step) => step.self), 0.001);
    const tight = density === "dense";
    const off = steps.filter((step) => step.node.estimate > step.node.rows * 4 || step.node.rows > step.node.estimate * 4);
    const fullScan = slowest.node.op === "Seq Scan" && /Filter/.test(slowest.node.detail) ? slowest : null;
    return (
        <div className={`h-full overflow-auto ${tight ? "px-4 py-3" : "px-6 py-5"}`}>
            <div className="mb-4 flex flex-wrap items-baseline gap-x-5 gap-y-1">
                <p className="text-[13.5px]" style={{ color: g.text }}>
                    <span className="font-semibold tabular-nums">{fmt.ms(plan.totalMs)}</span> to run, <span className="tabular-nums">{fmt.ms(plan.planningMs)}</span> to plan
                </p>
                <p className="text-[12.5px]" style={{ color: g.mute }}>
                    In the order Postgres did it. Times are each step&apos;s own.
                </p>
            </div>
            {form === "tree" ? (
                <PlanTree plan={plan} slowest={slowest.node.id} />
            ) : (
                <ol className={tight ? "space-y-1" : "space-y-1.5"}>
                    {steps.map((step) => {
                        const isSlowest = step === slowest;
                        const wrong = off.includes(step);
                        return (
                            <li key={step.node.id} className={`grid items-center gap-x-3 rounded-[9px] ${tight ? "px-2 py-1.5" : "px-3 py-2"}`} style={{ gridTemplateColumns: "22px minmax(0,1fr) 120px 92px", background: isSlowest ? "rgba(242,166,90,0.07)" : undefined }}>
                                <span className="flex size-[22px] items-center justify-center rounded-full text-[11.5px] font-medium tabular-nums" style={{ background: isSlowest ? "rgba(242,166,90,0.18)" : "rgba(255,255,255,0.06)", color: isSlowest ? g.apricot : g.soft }}>
                                    {step.number}
                                </span>
                                <span className="min-w-0" style={{ paddingLeft: Math.max(0, step.depth - 1) * 0 }}>
                                    <span className="block text-[13px] leading-[1.45]" style={{ color: g.text }}>
                                        {step.sentence}
                                    </span>
                                    <span className="mt-0.5 flex flex-wrap items-baseline gap-x-2.5 text-[12px]" style={{ color: g.mute }}>
                                        <span className={mono}>{step.node.op}</span>
                                        {isSlowest ? <span style={{ color: g.apricot }}>The slowest step</span> : null}
                                        {wrong ? <span style={{ color: g.apricot }}>Postgres expected {fmt.int(step.node.estimate)} rows</span> : null}
                                    </span>
                                </span>
                                <span className="text-right text-[12.5px] tabular-nums" style={{ color: g.soft }}>
                                    {fmt.int(step.node.rows)} {step.node.rows === 1 ? "row" : "rows"}
                                </span>
                                <span className="flex items-center gap-2">
                                    <span className="h-[5px] min-w-0 flex-1 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.05)" }}>
                                        <span className="block h-full rounded-full" style={{ width: `${Math.max(3, (step.self / maxSelf) * 100)}%`, background: isSlowest ? g.apricot : hues[0] }} />
                                    </span>
                                    <span className="w-[46px] text-right text-[12px] tabular-nums" style={{ color: g.mute }}>
                                        {fmt.ms(step.self).replace(" ms", "")}
                                        <span className="text-[11px]"> ms</span>
                                    </span>
                                </span>
                            </li>
                        );
                    })}
                </ol>
            )}
            {fullScan || off.length ? (
                <div className="mt-4 space-y-1.5 text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                    {fullScan ? <p>No index helps the filter of step {fullScan.number}: Postgres reads every row of {/on (\w+)/.exec(fullScan.node.detail)?.[1]} to keep {fmt.int(fullScan.node.rows)}.</p> : null}
                    {off.length ? <p>The estimate of step {off[0].number} is far from what came: ANALYZE on its table may give Postgres a better plan.</p> : null}
                </div>
            ) : null}
        </div>
    );
}

/** The same plan as Postgres nests it: the tree, for the dense workbench. */
function PlanTree({ plan, slowest }: { plan: Plan; slowest: number }) {
    const rows: { node: PlanNode; depth: number }[] = [];
    const walk = (id: number | null, depth: number) => {
        for (const node of plan.nodes.filter((item) => item.parent === id)) {
            rows.push({ node, depth });
            walk(node.id, depth + 1);
        }
    };
    walk(null, 0);
    const max = Math.max(...plan.nodes.map((node) => node.ms), 0.001);
    return (
        <ul className="space-y-0.5">
            {rows.map(({ node, depth }) => (
                <li key={node.id} className="flex items-center gap-3 rounded-[7px] px-2 py-1" style={{ background: node.id === slowest ? "rgba(242,166,90,0.07)" : undefined }}>
                    <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ paddingLeft: depth * 16 }}>
                        <span className="mr-1.5 select-none" style={{ color: g.faint }}>
                            {depth ? "└" : ""}
                        </span>
                        <span className={`${mono} text-[12px]`} style={{ color: node.id === slowest ? g.apricot : g.text }}>
                            {node.op}
                        </span>
                        <span className="ml-2" style={{ color: g.mute }}>
                            {node.detail}
                        </span>
                    </span>
                    <span className="w-[86px] shrink-0 text-right text-[12px] tabular-nums" style={{ color: g.soft }}>
                        {fmt.int(node.rows)} rows
                    </span>
                    <span className="h-[4px] w-[64px] shrink-0 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.05)" }}>
                        <span className="block h-full rounded-full" style={{ width: `${(node.ms / max) * 100}%`, background: node.id === slowest ? g.apricot : hues[0] }} />
                    </span>
                    <span className="w-[56px] shrink-0 text-right text-[12px] tabular-nums" style={{ color: g.mute }}>
                        {fmt.ms(node.ms)}
                    </span>
                </li>
            ))}
        </ul>
    );
}

// The history ---------------------------------------------------------------------------------------------------------

export function HistoryList({ c, density = "calm", onPick, limit }: { c: ConsoleState; density?: "calm" | "dense"; onPick?: () => void; limit?: number }) {
    const items = limit ? c.history.slice(0, limit) : c.history;
    const tight = density === "dense";
    return (
        <ul className={tight ? "space-y-0.5" : "space-y-1"}>
            {items.map((item) => (
                <HistoryRow key={item.id} item={item} c={c} tight={tight} onPick={onPick} />
            ))}
        </ul>
    );
}

function HistoryRow({ item, c, tight, onPick }: { item: HistoryItem; c: ConsoleState; tight: boolean; onPick?: () => void }) {
    const firstLines = item.sql.split("\n").slice(0, tight ? 1 : 2).join("\n");
    return (
        <li className="group relative">
            <button
                type="button"
                onClick={() => {
                    c.place(item.sql);
                    onPick?.();
                }}
                className={`block w-full rounded-[9px] text-left transition-colors duration-150 hover:bg-[var(--tint)] ${tight ? "px-2.5 py-1.5" : "px-3 py-2"}`}
                title="Put it in the editor"
            >
                <code className={`${mono} block overflow-hidden whitespace-pre text-[12px] leading-[19px]`} style={{ maskImage: "linear-gradient(to right, #000 calc(100% - 40px), transparent)" }}>
                    <SqlText text={firstLines} dialect="postgres" />
                </code>
                <span className="mt-1 flex items-center gap-2.5 whitespace-nowrap text-[12px] tabular-nums" style={{ color: g.mute }}>
                    <span className="shrink-0">{item.ranAt}</span>
                    {item.error ? (
                        <span className="min-w-0 truncate" style={{ color: g.red }}>
                            {item.error}
                        </span>
                    ) : (
                        <span className="min-w-0 truncate">
                            {item.rows === null ? "" : `${fmt.int(item.rows)} ${item.rows === 1 ? "row" : "rows"}, `}
                            {fmt.ms(item.ms)}
                        </span>
                    )}
                    {item.by === "agent" ? (
                        tight ? (
                            <span className="ml-auto shrink-0" style={{ color: hues[3] }}>
                                Agent
                            </span>
                        ) : (
                            <span className="ml-auto shrink-0 rounded-[5px] px-1.5 py-[1px] text-[11.5px]" style={{ background: "rgba(201,166,232,0.12)", color: hues[3] }}>
                                Agent
                            </span>
                        )
                    ) : null}
                </span>
            </button>
            {c.runsHere && !item.error ? (
                <button
                    type="button"
                    aria-label="Run it again"
                    title="Run it again"
                    onClick={() => c.runNow(false, item.sql)}
                    className="absolute right-2 top-2 hidden size-7 items-center justify-center rounded-[7px] text-[var(--mute)] transition-colors duration-150 hover:bg-white/[0.08] hover:text-[var(--text)] focus-visible:flex group-hover:flex"
                    style={{ background: g.raised }}
                >
                    <RotateCcw size={13} strokeWidth={stroke} aria-hidden />
                </button>
            ) : null}
        </li>
    );
}

// Ask in words ------------------------------------------------------------------------------------------------------------

/** cmd-K: a sentence becomes SQL on the real schema, written by the agent of the workspace. It lands in the editor and never runs by itself. */
export function AskPanel({ c, form = "bar", className = "" }: { c: ConsoleState; form?: "bar" | "palette"; className?: string }) {
    const input = useRef<HTMLInputElement>(null);
    const reduced = useReducedMotion();
    useEffect(() => {
        if (c.ask.open) input.current?.focus();
    }, [c.ask.open]);
    const ask = c.ask;
    return (
        <AnimatePresence>
            {ask.open ? (
                <motion.div
                    initial={reduced ? false : { opacity: 0, y: -4 }}
                    animate={{ opacity: 1, y: 0 }}
                    exit={{ opacity: 0, y: -4 }}
                    transition={{ duration: 0.14, ease }}
                    role="dialog"
                    aria-label="Ask in words"
                    className={`overflow-hidden rounded-[12px] ${className}`}
                    style={{ background: form === "palette" ? g.menu : g.raised, boxShadow: form === "palette" ? "0 0 0 1px rgba(255,255,255,0.08), 0 28px 56px -16px rgba(8,8,6,0.9)" : "0 0 0 1px rgba(255,255,255,0.06), 0 18px 36px -24px rgba(8,8,6,0.9)" }}
                    onKeyDown={(event) => {
                        if (event.key === "Escape") {
                            event.stopPropagation();
                            c.closeAsk();
                        }
                    }}
                >
                    <div className="flex items-center gap-2.5 px-3.5">
                        <Sparkles size={15} strokeWidth={stroke} className="shrink-0" style={{ color: hues[3] }} aria-hidden />
                        <input
                            ref={input}
                            value={ask.text}
                            onChange={(event) => c.setAskText(event.target.value)}
                            onKeyDown={(event) => {
                                if (event.key === "Enter") {
                                    event.preventDefault();
                                    if (ask.phase === "ready") c.acceptAsk();
                                    else c.submitAsk();
                                }
                            }}
                            aria-label="Ask in words"
                            placeholder="Ask in words: who walked the most this week"
                            className="h-11 min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[var(--mute)]"
                            style={{ color: g.text }}
                        />
                        {ask.phase === "writing" ? (
                            <span className="flex shrink-0 items-center gap-2 text-[12.5px]" style={{ color: g.mute }}>
                                <Working label="Writing" />
                                {askWriter} is writing
                            </span>
                        ) : ask.phase === "ready" ? null : (
                            <button type="button" aria-label="Write the SQL" disabled={!ask.text.trim()} onClick={() => c.submitAsk()} className="flex size-7 shrink-0 items-center justify-center rounded-full transition-colors duration-150 disabled:opacity-40" style={{ background: ask.text.trim() ? g.text : "rgba(255,255,255,0.07)", color: ask.text.trim() ? g.ink : g.mute }}>
                                <ArrowUp size={14} strokeWidth={2} />
                            </button>
                        )}
                    </div>
                    {ask.phase === "idle" && !ask.text ? (
                        <div className="flex flex-wrap items-center gap-1.5 px-3.5 pb-3">
                            {askExamples.map((example) => (
                                <button key={example} type="button" onClick={() => c.submitAsk(example)} className="h-7 rounded-[7px] bg-white/[0.05] px-2.5 text-[12.5px] transition-colors duration-150 hover:bg-white/[0.09]" style={{ color: g.soft }}>
                                    {example}
                                </button>
                            ))}
                        </div>
                    ) : null}
                    {ask.phase === "ready" ? (
                        <div className="px-3.5 pb-3">
                            <pre className={`${mono} max-h-[220px] overflow-auto rounded-[9px] px-3 py-2.5 text-[12.5px] leading-[20px]`} style={{ background: "rgba(18,17,15,0.5)" }}>
                                <SqlText text={ask.sql} dialect="postgres" />
                            </pre>
                            <div className="mt-2.5 flex items-center gap-2">
                                <p className="min-w-0 flex-1 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                                    {ask.note} Written by {askWriter} from the schema of fitfight. It goes in the editor and does not run.
                                </p>
                                <Button tone="ghost" size="sm" onClick={c.closeAsk}>
                                    Discard
                                </Button>
                                <Button tone="primary" size="sm" onClick={c.acceptAsk}>
                                    Put in the editor
                                    <CornerDownLeft size={12} strokeWidth={2} className="opacity-60" aria-hidden />
                                </Button>
                            </div>
                        </div>
                    ) : null}
                    {ask.phase === "error" ? (
                        <p className="px-3.5 pb-3 text-[12.5px]" style={{ color: g.apricot }}>
                            {ask.error}
                        </p>
                    ) : null}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

// Small pieces -----------------------------------------------------------------------------------------------------------

export function Keys({ items }: { items: [string, string][] }) {
    return (
        <span className="flex flex-wrap items-center gap-x-4 gap-y-1 text-[12px]" style={{ color: g.mute }}>
            {items.map(([key, words]) => (
                <span key={words} className="inline-flex items-center gap-1.5">
                    <Kbd>{key}</Kbd>
                    {words}
                </span>
            ))}
        </span>
    );
}

export function SendResult({ c }: { c: ConsoleState }) {
    const outcome = c.shown?.outcome;
    if (!outcome || outcome.kind !== "rows" || !outcome.result.rows.length) return null;
    return <SendToAgent tag={resultTag(outcome.result)} tone="ghost" />;
}

export function ResultActions({ c }: { c: ConsoleState }) {
    const outcome = c.shown?.outcome;
    if (!c.runsHere || !outcome || outcome.kind !== "rows" || !outcome.result.rows.length) return null;
    return (
        <span className="flex items-center gap-1">
            <ExportMenu result={outcome.result} />
            <SendResult c={c} />
        </span>
    );
}

export function HistoryButton({ c, align = "right" }: { c: ConsoleState; align?: "left" | "right" }) {
    return (
        <MenuButton label="History" align={align} width={420} className="h-7 px-2 text-[12.5px]" menu={(close) => (
            <div className="max-h-[300px]">
                <MenuLabel>History of fitfight, Local</MenuLabel>
                <HistoryList c={c} density="dense" onPick={close} />
            </div>
        )}>
            <Clock size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            <span style={{ color: g.soft }}>History</span>
        </MenuButton>
    );
}

