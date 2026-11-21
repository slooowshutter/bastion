"use client";

// The pieces the five variants of "Warehouse results" are made of: the query and its facts, the grid with a profile
// above each column, the chart and its controls, the plan as stages, and the jobs with the cost per day.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Ban, Check, ChevronDown, HardDriveDownload, Info, X } from "lucide-react";
import { Fragment, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { connectionById } from "../../data";
import { Badge, Button, BarList, Menu, MenuItem, MenuLabel, Null, SendToAgent, Source, TagMark, dataVars, ease, fmt, floatShadow, g, hues, mono, stroke, useDataNav } from "../../kit";
import {
    autoType,
    byLabel,
    capBytes,
    chartOf,
    clock,
    clockSeconds,
    columnOf,
    costOf,
    costPerDay,
    dateLabel,
    dayHeading,
    dayNotes,
    dollars,
    groupColumns,
    numberColumns,
    parisDay,
    profileOf,
    resultById,
    typeBlocked,
    whoColor,
    whoName,
    xKindOf,
    type ChartData,
    type ChartSpec,
    type ChartType,
    type Job,
    type Profile,
    type Result,
    type ResultColumn,
    type ResultRow,
    type Who,
} from "./logic";

export const connection = connectionById.get("bigquery") ?? [...connectionById.values()][0];

// Hooks --------------------------------------------------------------------------------------------------------------

/** The size of an element, kept up to date. */
export function useBox<T extends HTMLElement>() {
    const ref = useRef<T>(null);
    const [box, setBox] = useState({ width: 0, height: 0 });
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const update = () => setBox({ width: element.clientWidth, height: element.clientHeight });
        update();
        const observer = new ResizeObserver(update);
        observer.observe(element);
        return () => observer.disconnect();
    }, []);
    return [ref, box] as const;
}

// Numbers ------------------------------------------------------------------------------------------------------------

const compactRows = (n: number) => (n >= 1e6 ? fmt.compact(n) : fmt.int(n));
/** Axis ticks: in full under 10,000, compact above (10K, 20K). */
const tickLabel = (n: number, top: number) => (top >= 10_000 ? (n >= 1e6 ? `${+(n / 1e6).toFixed(1)}M` : `${+(n / 1e3).toFixed(1)}K`) : n.toLocaleString("en-US", { maximumFractionDigits: 1 }));
const valueLabel = (n: number) => n.toLocaleString("en-US", { maximumFractionDigits: n >= 100 ? 0 : 1 });
const share = (part: number, whole: number) => (whole ? `${((part / whole) * 100).toFixed(part / whole < 0.1 && part ? 1 : 0)}%` : "0%");

/** Clean ticks from 0, with the least room above the highest value: 0, 1,000 ... 5,000 for a top of 4,197. */
function niceTicks(max: number, count = 4): number[] {
    if (max <= 0) return [0, 1];
    let best: number[] = [];
    for (const wanted of [count - 1, count, count + 1]) {
        const raw = max / Math.max(1, wanted);
        const magnitude = 10 ** Math.floor(Math.log10(raw));
        const norm = raw / magnitude;
        const step = (norm <= 1 ? 1 : norm <= 2 ? 2 : norm <= 2.5 ? 2.5 : norm <= 5 ? 5 : 10) * magnitude;
        const ticks = [0];
        while (ticks[ticks.length - 1] < max - 1e-9) ticks.push(+(ticks[ticks.length - 1] + step).toFixed(10));
        if (!best.length || ticks[ticks.length - 1] < best[best.length - 1] || (ticks[ticks.length - 1] === best[best.length - 1] && ticks.length <= count + 2 && ticks.length > best.length)) best = ticks;
    }
    return best;
}

/** A cell's value for the eye: times in Paris (UTC on hover), dates with their weekday, ids in the code face. */
export function ResultCell({ value, column }: { value: string | number | null; column: ResultColumn }) {
    if (value === null) return <Null />;
    if (column.type === "TIMESTAMP")
        return (
            <span className="tabular-nums" title={fmt.utc(String(value))}>
                {clockSeconds(String(value))}
            </span>
        );
    if (column.type === "DATE") return <span className="tabular-nums">{dateLabel(String(value))}</span>;
    if (column.type === "INTEGER") return <span className="tabular-nums">{Number(value).toLocaleString("en-US")}</span>;
    if (/^[0-9a-f]{8}-[0-9a-f]{4}-/.test(String(value)))
        return (
            <span className={`${mono} text-[12px]`} style={{ color: g.soft }}>
                {String(value)}
            </span>
        );
    return <span>{String(value)}</span>;
}

// The query --------------------------------------------------------------------------------------------------------

const sqlToken = /(`[^`]*`)|('[^']*')|(\b\d+(?:\.\d+)?\b)|(\b[A-Z][A-Z_]+\b)|(\s+)|([^\s`']+?)(?=\s|`|'|$|\b)/g;
/** The SQL with quiet colors: keywords lilac, tables blue, strings and numbers warm. */
export function SqlText({ sql, className = "" }: { sql: string; className?: string }) {
    const parts = useMemo(() => {
        const out: { text: string; color?: string }[] = [];
        for (const match of sql.matchAll(sqlToken)) {
            const [text, table, string, number, keyword] = match;
            out.push({ text, color: table ? hues[0] : string ? hues[2] : number ? hues[6] : keyword ? hues[3] : undefined });
        }
        return out;
    }, [sql]);
    return (
        <pre className={`${mono} whitespace-pre-wrap break-words text-[length:var(--code-size,12.5px)] leading-[var(--code-leading,20px)] ${className}`} style={{ color: g.text }}>
            {parts.map((part, i) =>
                part.color ? (
                    <span key={i} style={{ color: part.color }}>
                        {part.text}
                    </span>
                ) : (
                    <Fragment key={i}>{part.text}</Fragment>
                ),
            )}
        </pre>
    );
}

/** The query on a soft surface, with Copy on hover. */
export function SqlBlock({ sql, className = "" }: { sql: string; className?: string }) {
    const [copied, setCopied] = useState(false);
    return (
        <div className={`group relative rounded-[10px] px-3.5 py-3 ${className}`} style={{ background: "rgba(255,255,255,0.035)" }}>
            <SqlText sql={sql} />
            <button
                type="button"
                onClick={() => {
                    void navigator.clipboard?.writeText(sql);
                    setCopied(true);
                    setTimeout(() => setCopied(false), 1200);
                }}
                className="absolute right-2 top-2 rounded-md px-2 py-1 text-[11.5px] opacity-0 transition-opacity duration-150 hover:bg-white/[0.08] focus-visible:opacity-100 group-hover:opacity-100"
                style={{ color: g.soft, background: g.raised }}
            >
                {copied ? "Copied" : "Copy"}
            </button>
        </div>
    );
}

/** The line under every result (12.8.1, after ClickHouse): rows, bytes billed, time and cost. */
export function RunFacts({ result, className = "" }: { result: Result; className?: string }) {
    const minimum = result.billed > result.processed;
    return (
        <p className={`flex flex-wrap items-baseline gap-x-4 gap-y-1 text-[12.5px] ${className}`} style={{ color: g.mute }}>
            <span>
                <span className="tabular-nums" style={{ color: g.text }}>
                    {fmt.int(result.rows.length)}
                </span>{" "}
                rows
            </span>
            <span title={minimum ? `Read ${fmt.bytes(result.processed)}. BigQuery bills 10 MB at least for each table.` : `Read ${fmt.bytes(result.processed)}`}>
                <span className="tabular-nums" style={{ color: g.text }}>
                    {fmt.bytes(result.billed)}
                </span>{" "}
                billed
            </span>
            <span>
                <span className="tabular-nums" style={{ color: g.text }}>
                    {fmt.ms(result.elapsedMs)}
                </span>
            </span>
            <span style={{ color: g.soft }}>{fmt.cost(costOf(result.billed))}</span>
            <span title={fmt.utc(result.job.at)}>Ran at {clock(result.job.at)}</span>
        </p>
    );
}

/** The connection this page reads, its tag and where it came from (12.2). */
export function ConnectionLine({ withSource = true, className = "" }: { withSource?: boolean; className?: string }) {
    return (
        <div className={`flex min-w-0 items-center gap-2.5 ${className}`}>
            <span className="truncate text-[13px] font-medium" style={{ color: g.text }}>
                {connection.name}
            </span>
            <TagMark tag={connection.tag} size="sm" />
            {withSource ? <Source connection={connection} className="hidden truncate xl:inline" /> : null}
        </div>
    );
}

/** The three results of this session as tabs, in Graphite's tab style. */
export function ResultTabs({ results, value, onChange, className = "" }: { results: Result[]; value: string; onChange: (id: Result["id"]) => void; className?: string }) {
    return (
        <div role="tablist" aria-label="Results of this session" className={`flex min-w-0 items-center gap-1 ${className}`}>
            {results.map((result) => {
                const on = result.id === value;
                return (
                    <button
                        key={result.id}
                        type="button"
                        role="tab"
                        aria-selected={on}
                        onClick={() => onChange(result.id)}
                        className={`h-8 shrink-0 truncate rounded-[8px] px-3 text-[13px] transition-colors duration-150 ${on ? "" : "hover:bg-[var(--tint)] hover:text-[var(--text)]"}`}
                        style={{ background: on ? g.raised : undefined, color: on ? g.text : g.soft }}
                    >
                        {result.title}
                    </button>
                );
            })}
        </div>
    );
}

/** The same choice as a menu, for narrow places. */
export function ResultMenu({ results, value, onChange, size = "md" }: { results: Result[]; value: string; onChange: (id: Result["id"]) => void; size?: "md" | "lg" }) {
    const current = results.find((result) => result.id === value) ?? results[0];
    return (
        <Picker
            label="Result"
            width={300}
            button={
                <span className={`flex min-w-0 items-center gap-1.5 ${size === "lg" ? "text-[15px] font-semibold tracking-[-0.01em]" : "text-[13px] font-medium"}`} style={{ color: g.text }}>
                    <span className="truncate">{current.title}</span>
                    <ChevronDown size={size === "lg" ? 15 : 13} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
                </span>
            }
            className={size === "lg" ? "-ml-2 h-9 px-2" : "-ml-1.5 h-8 px-1.5"}
        >
            {(close) => (
                <>
                    <MenuLabel>Results of this session</MenuLabel>
                    {results.map((result) => (
                        <MenuItem
                            key={result.id}
                            selected={result.id === value}
                            hint={`${fmt.int(result.rows.length)} rows`}
                            onClick={() => {
                                onChange(result.id);
                                close();
                            }}
                        >
                            {result.title}
                        </MenuItem>
                    ))}
                </>
            )}
        </Picker>
    );
}

/** A button that opens a kit Menu, and can start open (for a screenshot of the menu). */
export function Picker({ label, button, children, width = 240, startOpen = false, className = "", align = "left" }: { label: string; button: React.ReactNode; children: (close: () => void) => React.ReactNode; width?: number; startOpen?: boolean; className?: string; align?: "left" | "right" }) {
    const ref = useRef<HTMLButtonElement>(null);
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const close = useCallback(() => setAnchor(null), []);
    useEffect(() => {
        if (!startOpen) return;
        const id = setTimeout(() => ref.current && setAnchor(ref.current.getBoundingClientRect()), 120);
        return () => clearTimeout(id);
    }, [startOpen]);
    return (
        <>
            <button
                ref={ref}
                type="button"
                aria-label={label}
                aria-haspopup="menu"
                aria-expanded={anchor !== null}
                onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())}
                className={`inline-flex min-w-0 shrink-0 items-center rounded-lg transition-colors duration-150 hover:bg-[var(--tint)] aria-expanded:bg-[var(--tint)] ${className}`}
            >
                {button}
            </button>
            {anchor ? (
                <Menu anchor={anchor} onClose={close} width={width} align={align}>
                    {children(close)}
                </Menu>
            ) : null}
        </>
    );
}

// Column profiles ----------------------------------------------------------------------------------------------------

const profileInk = "rgba(237,236,234,0.30)";
const profileInkOn = "rgba(237,236,234,0.62)";

function rangeLabels(profile: Profile, column: ResultColumn): [string, string] {
    if (profile.min === null || profile.max === null) return ["", ""];
    if (column.type === "TIMESTAMP") return [clock(new Date(profile.min).toISOString()), clock(new Date(profile.max).toISOString())];
    if (column.type === "DATE") return [dateLabel(new Date(profile.min).toISOString().slice(0, 10), false), dateLabel(new Date(profile.max).toISOString().slice(0, 10), false)];
    return [fmt.int(profile.min), fmt.int(profile.max)];
}

/** The small picture of one column: a histogram, a strip of dots, or its top values. */
function ProfileGraphic({ profile, height, lines }: { profile: Profile; height: number; lines: number }) {
    if (profile.kind === "text") {
        const top = profile.top.slice(0, lines);
        const present = profile.rows - profile.nulls;
        return (
            <div className="flex flex-col justify-start gap-[5px]" style={{ height }}>
                {top.map((item) => (
                    <div key={item.value} className="min-w-0">
                        <div className="flex items-baseline gap-2 text-[11.5px] leading-[13px]">
                            <span className={`min-w-0 flex-1 truncate ${/^[0-9a-f]{8}-/.test(item.value) ? `${mono} text-[11px]` : ""}`} style={{ color: g.soft }}>
                                {item.value}
                            </span>
                            <span className="shrink-0 tabular-nums" style={{ color: g.mute }}>
                                {share(item.count, present)}
                            </span>
                        </div>
                        <span className="mt-[2px] block h-[3px] overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.05)" }}>
                            <span className="block h-full rounded-full" style={{ width: `${Math.max(2, (item.count / present) * 100)}%`, background: profileInk }} />
                        </span>
                    </div>
                ))}
            </div>
        );
    }
    if (profile.values.length && profile.min !== null && profile.max !== null) {
        // Few rows: each value is a dot on its line, which says more than a histogram of six.
        const low = profile.min;
        const span = profile.max - low || 1;
        return (
            <div className="relative" style={{ height }}>
                <span className="absolute inset-x-0 h-px" style={{ top: height / 2, background: "rgba(255,255,255,0.1)" }} />
                {profile.values.map((value, i) => (
                    <span key={i} className="absolute size-2 -translate-x-1/2 -translate-y-1/2 rounded-full" style={{ left: `${4 + ((value - low) / span) * 92}%`, top: height / 2, background: profileInkOn, boxShadow: `0 0 0 2px ${g.sheet}` }} />
                ))}
            </div>
        );
    }
    const max = Math.max(...profile.bins.map((bin) => bin.count), 1);
    return (
        <div className="flex items-end gap-px" style={{ height }} aria-hidden>
            {profile.bins.map((bin, i) => (
                <span key={i} className="min-w-0 flex-1 rounded-t-[2px]" style={{ height: `${Math.max(bin.count ? 6 : 0, (bin.count / max) * 100)}%`, background: profileInk }} />
            ))}
        </div>
    );
}

/** One line under the picture: the share of NULLs and the distinct count. */
function ProfileFooter({ profile, dense }: { profile: Profile; dense: boolean }) {
    return (
        <div className={`flex min-w-0 items-baseline gap-2.5 overflow-hidden whitespace-nowrap tabular-nums ${dense ? "text-[11px]" : "text-[11.5px]"}`} style={{ color: g.mute }}>
            <span className="shrink-0" style={{ color: profile.nulls ? g.soft : g.mute }}>{profile.nulls ? `${share(profile.nulls, profile.rows)} NULL` : "No NULL"}</span>
            <span className="truncate">{profile.everyDay ? "Every day" : `${fmt.int(profile.distinct)} distinct`}</span>
        </div>
    );
}

/** The profile above a result column (12.8.1): its picture, NULLs and distinct count. A hover or focus gives the exact numbers. */
export function ColumnProfile({ result, column, dense = false, startOpen = false }: { result: Result; column: ResultColumn; dense?: boolean; startOpen?: boolean }) {
    const profile = profileOf(result, column);
    const ref = useRef<HTMLButtonElement>(null);
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
    const show = () => ref.current && setAnchor(ref.current.getBoundingClientRect());
    useEffect(() => {
        if (!startOpen) return;
        const id = setTimeout(show, 200);
        return () => clearTimeout(id);
    }, [startOpen]);
    const [low, high] = rangeLabels(profile, column);
    const graphicHeight = dense ? 26 : 36;
    return (
        <>
            <button
                ref={ref}
                type="button"
                aria-label={`Profile of ${column.key}`}
                aria-expanded={anchor !== null}
                onPointerEnter={() => {
                    timer.current = setTimeout(show, 220);
                }}
                onPointerLeave={() => {
                    if (timer.current) clearTimeout(timer.current);
                    setAnchor(null);
                }}
                onFocus={show}
                onBlur={() => setAnchor(null)}
                onKeyDown={(event) => event.key === "Escape" && setAnchor(null)}
                className="block w-full rounded-[6px] text-left outline-offset-2"
            >
                <ProfileGraphic profile={profile} height={graphicHeight} lines={dense ? 2 : 3} />
                {profile.kind !== "text" ? (
                    <div className={`mt-1 flex justify-between gap-2 tabular-nums ${dense ? "text-[10.5px]" : "text-[11px]"}`} style={{ color: g.mute }}>
                        <span className="truncate">{low}</span>
                        <span className="truncate">{high}</span>
                    </div>
                ) : (
                    <div className={dense ? "mt-1 h-[13px]" : "mt-1 h-[14px]"} />
                )}
                <div className={dense ? "mt-0.5" : "mt-1"}>
                    <ProfileFooter profile={profile} dense={dense} />
                </div>
            </button>
            <AnimatePresence>{anchor ? <ProfilePopover key="pop" anchor={anchor} result={result} column={column} profile={profile} /> : null}</AnimatePresence>
        </>
    );
}

function ProfilePopover({ anchor, result, column, profile }: { anchor: DOMRect; result: Result; column: ResultColumn; profile: Profile }) {
    const reduced = useReducedMotion();
    const width = 288;
    const left = Math.max(8, Math.min(anchor.left - 12, window.innerWidth - width - 8));
    const top = Math.min(anchor.bottom + 8, window.innerHeight - 340);
    const present = profile.rows - profile.nulls;
    const asValue = (n: number | null) => {
        if (n === null) return "";
        if (column.type === "TIMESTAMP") return clockSeconds(new Date(n).toISOString());
        if (column.type === "DATE") return dateLabel(new Date(n).toISOString().slice(0, 10));
        return valueLabel(n);
    };
    const rows: [string, string][] = [
        ["Rows", fmt.int(profile.rows)],
        ["NULL", profile.nulls ? `${fmt.int(profile.nulls)}, ${share(profile.nulls, profile.rows)}` : "None"],
        ["Distinct", fmt.int(profile.distinct)],
        ...(profile.kind !== "text"
            ? ([
                  ["Min", asValue(profile.min)],
                  ["Median", asValue(profile.median)],
                  ...(profile.kind === "number" ? ([["Mean", asValue(profile.mean)]] as [string, string][]) : []),
                  ["Max", asValue(profile.max)],
              ] as [string, string][])
            : []),
    ];
    return createPortal(
        <motion.div
            role="tooltip"
            initial={reduced ? false : { opacity: 0, y: -4 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0 }}
            transition={{ duration: 0.12, ease }}
            className="pointer-events-none fixed z-[180] rounded-[12px] p-3.5"
            style={{ left, top, width, background: g.menu, boxShadow: floatShadow, color: g.text, ...dataVars }}
        >
            <div className="flex items-baseline gap-2">
                <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`}>{column.key}</span>
                <span className={`${mono} text-[11px]`} style={{ color: g.mute }}>
                    {column.type}
                </span>
            </div>
            <div className="mt-3">
                {profile.kind === "text" ? (
                    <BarList items={profile.top.slice(0, 6).map((item) => ({ label: item.value, value: item.count }))} max={present} color={profileInkOn} />
                ) : (
                    <ProfileGraphic profile={profile} height={56} lines={0} />
                )}
            </div>
            {profile.kind === "text" && profile.top.length > 6 ? (
                <p className="mt-1.5 text-[12px]" style={{ color: g.mute }}>
                    And {fmt.int(profile.top.length - 6)} more values
                </p>
            ) : null}
            <dl className="mt-3 grid grid-cols-[72px_minmax(0,1fr)] gap-x-3 gap-y-1 text-[12.5px]">
                {rows.map(([label, value]) => (
                    <Fragment key={label}>
                        <dt style={{ color: g.mute }}>{label}</dt>
                        <dd className="tabular-nums">{value}</dd>
                    </Fragment>
                ))}
            </dl>
            <p className="mt-2.5 text-[11.5px]" style={{ color: g.mute }}>
                Of the {fmt.int(result.rows.length)} rows of this result
            </p>
        </motion.div>,
        document.body,
    );
}

// The result grid, with a profile above each column ------------------------------------------------------------------

/**
 * The rows of a result, with the profile of each column in the header (the kit's Grid has no room for it there).
 * Only the rows in view are drawn. A click on a column name sorts by it.
 */
export function ResultGrid({ result, dense = false, profileOpen, className = "", style }: { result: Result; dense?: boolean; profileOpen?: string; className?: string; style?: React.CSSProperties }) {
    const rowHeight = dense ? 27 : 34;
    const scroller = useRef<HTMLDivElement>(null);
    const [view, setView] = useState({ top: 0, height: 600 });
    const [sort, setSort] = useState<{ key: string; dir: "asc" | "desc" } | null>(null);
    useLayoutEffect(() => {
        const element = scroller.current;
        if (!element) return;
        const update = () => setView({ top: element.scrollTop, height: element.clientHeight });
        update();
        element.addEventListener("scroll", update, { passive: true });
        const observer = new ResizeObserver(update);
        observer.observe(element);
        return () => {
            element.removeEventListener("scroll", update);
            observer.disconnect();
        };
    }, []);
    const rows = useMemo(() => {
        if (!sort) return result.rows;
        const sign = sort.dir === "asc" ? 1 : -1;
        return [...result.rows].sort((a, b) => {
            const x = a[sort.key];
            const y = b[sort.key];
            if (x === y) return 0;
            if (x === null) return 1;
            if (y === null) return -1;
            return (typeof x === "number" && typeof y === "number" ? x - y : String(x).localeCompare(String(y))) * sign;
        });
    }, [result.rows, sort]);
    const header = dense ? 104 : 134;
    const gutter = dense ? 44 : 52;
    const first = Math.max(0, Math.floor((view.top - header) / rowHeight) - 12);
    const last = Math.min(rows.length, Math.ceil((view.top + view.height) / rowHeight) + 12);
    const width = gutter + result.columns.reduce((sum, column) => sum + column.width, 0);
    const pad = dense ? "px-2.5" : "px-3";
    return (
        <div ref={scroller} style={style} className={`relative min-h-0 overflow-auto [scrollbar-width:thin] ${className}`} role="grid" aria-label={`${result.title}: ${fmt.int(rows.length)} rows`} aria-rowcount={rows.length + 1}>
            <div style={{ width, minWidth: "100%" }}>
                <div className="sticky top-0 z-10 flex" style={{ height: header, background: g.sheet, boxShadow: `inset 0 -1px 0 ${g.line}` }} role="row">
                    <div className="sticky left-0 z-[1] shrink-0" style={{ width: gutter, background: g.sheet }} />
                    {result.columns.map((column) => {
                        const sorted = sort?.key === column.key ? sort.dir : null;
                        const right = column.type === "INTEGER";
                        return (
                            <div key={column.key} role="columnheader" aria-sort={sorted === "asc" ? "ascending" : sorted === "desc" ? "descending" : "none"} className={`flex shrink-0 flex-col ${pad} ${dense ? "pt-2" : "pt-3"}`} style={{ width: column.width }}>
                                <button
                                    type="button"
                                    onClick={() => setSort(sorted === "asc" ? { key: column.key, dir: "desc" } : sorted === "desc" ? null : { key: column.key, dir: "asc" })}
                                    className={`-mx-1 flex min-w-0 items-baseline gap-1.5 rounded-[6px] px-1 text-left transition-colors duration-150 hover:bg-[var(--tint)] ${right ? "justify-end" : ""}`}
                                    title={`Sort by ${column.key}`}
                                >
                                    <span className={`truncate ${dense ? "text-[12px]" : "text-[12.5px]"} font-medium`} style={{ color: g.text }}>
                                        {column.key}
                                    </span>
                                    <span className={`${mono} shrink-0 text-[10.5px]`} style={{ color: g.faint }}>
                                        {column.type}
                                    </span>
                                    {sorted ? (
                                        <span className="shrink-0 text-[12px]" style={{ color: g.soft }} aria-hidden>
                                            {sorted === "asc" ? "↑" : "↓"}
                                        </span>
                                    ) : null}
                                </button>
                                <div className={dense ? "mt-2" : "mt-3"}>
                                    <ColumnProfile result={result} column={column} dense={dense} startOpen={profileOpen === column.key} />
                                </div>
                            </div>
                        );
                    })}
                </div>
                <div style={{ height: first * rowHeight }} />
                {rows.slice(first, last).map((row: ResultRow, offset) => {
                    const index = first + offset;
                    return (
                        <div key={index} role="row" aria-rowindex={index + 2} className="group flex hover:bg-[var(--tint)]" style={{ height: rowHeight, boxShadow: "inset 0 -1px 0 rgba(255,255,255,0.03)" }}>
                            <div className="sticky left-0 flex shrink-0 items-center justify-end pr-3 text-[11px] tabular-nums" style={{ width: gutter, color: g.faint, background: g.sheet }}>
                                {index + 1}
                            </div>
                            {result.columns.map((column) => (
                                <div
                                    key={column.key}
                                    role="gridcell"
                                    className={`flex shrink-0 items-center overflow-hidden whitespace-nowrap ${pad} ${dense ? "text-[12.5px]" : "text-[13px]"} ${column.type === "INTEGER" ? "justify-end" : ""}`}
                                    style={{ width: column.width, color: g.text, maskImage: column.type === "INTEGER" ? undefined : "linear-gradient(to right, #000 calc(100% - 16px), transparent)" }}
                                >
                                    <ResultCell value={row[column.key]} column={column} />
                                </div>
                            ))}
                        </div>
                    );
                })}
                <div style={{ height: Math.max(0, rows.length - last) * rowHeight }} />
            </div>
        </div>
    );
}

// Chart: the controls ------------------------------------------------------------------------------------------------

export type AxisMenu = "x" | "y" | "group" | null;

const typeNames: Record<ChartType, string> = { line: "Line", bars: "Bars", scatter: "Scatter" };

/** The chart's type, as a quiet switch whose blocked choices say why. */
export function ChartTypeSwitch({ result, spec, onSpec, size = "md" }: { result: Result; spec: ChartSpec; onSpec: (spec: ChartSpec) => void; size?: "sm" | "md" }) {
    return (
        <div role="radiogroup" aria-label="Chart type" className={`inline-flex shrink-0 items-center rounded-[9px] p-0.5 ${size === "sm" ? "h-7" : "h-8"}`} style={{ background: "rgba(255,255,255,0.045)" }}>
            {(Object.keys(typeNames) as ChartType[]).map((type) => {
                const blocked = typeBlocked(result, spec, type);
                const on = spec.type === type;
                return (
                    <button
                        key={type}
                        type="button"
                        role="radio"
                        aria-checked={on}
                        disabled={blocked !== null}
                        title={blocked ?? undefined}
                        onClick={() => onSpec({ ...spec, type })}
                        className={`h-full rounded-[7px] px-2.5 transition-colors duration-150 disabled:cursor-not-allowed disabled:opacity-35 ${size === "sm" ? "text-[12px]" : "text-[12.5px]"} ${on ? "bg-white/[0.1] text-[var(--text)] shadow-[0_1px_2px_rgba(0,0,0,0.3)]" : "text-[var(--mute)] enabled:hover:text-[var(--text)]"}`}
                    >
                        {typeNames[type]}
                    </button>
                );
            })}
        </div>
    );
}

/** The column on each axis and the grouping, each a small menu. Changing the column across picks the type again (12.8.1). */
export function AxisPickers({ result, spec, onSpec, openMenu = null, size = "md", stacked = false }: { result: Result; spec: ChartSpec; onSpec: (spec: ChartSpec) => void; openMenu?: AxisMenu; size?: "sm" | "md"; stacked?: boolean }) {
    const groups = groupColumns(result, spec.x);
    const numbers = numberColumns(result);
    const yText = spec.y === "count" ? "Count of rows" : spec.y;
    const chip = (caption: string, value: string, monoValue: boolean) => (
        <span className={`flex min-w-0 items-baseline gap-1.5 ${size === "sm" ? "text-[12px]" : "text-[12.5px]"}`}>
            <span style={{ color: g.mute }}>{caption}</span>
            <span className={`truncate ${monoValue ? `${mono} text-[0.95em]` : ""}`} style={{ color: g.text }}>
                {value}
            </span>
            <ChevronDown size={12} strokeWidth={stroke} className="shrink-0 self-center" style={{ color: g.mute }} aria-hidden />
        </span>
    );
    const pad = size === "sm" ? "h-7 px-2" : "h-8 px-2.5";
    return (
        <div className={`flex min-w-0 ${stacked ? "flex-col items-start gap-0.5" : "flex-wrap items-center gap-1"}`}>
            <Picker label="Across" button={chip("Across", spec.x, true)} className={pad} startOpen={openMenu === "x"} width={260}>
                {(close) => (
                    <>
                        <MenuLabel>Across, the X axis</MenuLabel>
                        {result.columns.map((column) => (
                            <MenuItem
                                key={column.key}
                                selected={column.key === spec.x}
                                hint={column.type}
                                onClick={() => {
                                    const y = spec.y === column.key ? "count" : spec.y;
                                    const group = spec.group === column.key ? null : spec.group;
                                    onSpec({ ...spec, x: column.key, y, group, type: autoType(result, column.key, y) });
                                    close();
                                }}
                            >
                                <span className={mono}>{column.key}</span>
                            </MenuItem>
                        ))}
                    </>
                )}
            </Picker>
            <Picker label="Up" button={chip("Up", spec.y === "count" || spec.agg === "sum" || spec.type === "scatter" ? yText : `Average ${spec.y}`, spec.y !== "count")} className={pad} startOpen={openMenu === "y"} width={280}>
                {(close) => (
                    <>
                        <MenuLabel>Up, the Y axis</MenuLabel>
                        <MenuItem
                            selected={spec.y === "count"}
                            onClick={() => {
                                onSpec({ ...spec, y: "count", type: spec.type === "scatter" ? autoType(result, spec.x, "count") : spec.type });
                                close();
                            }}
                        >
                            Count of rows
                        </MenuItem>
                        {numbers
                            .filter((column) => column.key !== spec.x)
                            .flatMap((column) =>
                                (["sum", "avg"] as const).map((agg) => (
                                    <MenuItem
                                        key={`${column.key}.${agg}`}
                                        selected={spec.y === column.key && spec.agg === agg}
                                        hint={agg === "sum" ? "Sum" : "Average"}
                                        onClick={() => {
                                            onSpec({ ...spec, y: column.key, agg });
                                            close();
                                        }}
                                    >
                                        <span className={mono}>{column.key}</span>
                                    </MenuItem>
                                )),
                            )}
                    </>
                )}
            </Picker>
            <Picker label="Group by" button={chip("Group", spec.group ?? "None", spec.group !== null)} className={pad} startOpen={openMenu === "group"} width={260}>
                {(close) => (
                    <>
                        <MenuLabel>{groups.length ? "One series for each value" : "No text column to group by"}</MenuLabel>
                        <MenuItem
                            selected={spec.group === null}
                            onClick={() => {
                                onSpec({ ...spec, group: null });
                                close();
                            }}
                        >
                            None
                        </MenuItem>
                        {groups.map((column) => (
                            <MenuItem
                                key={column.key}
                                selected={spec.group === column.key}
                                hint={`${profileOf(result, column).distinct} values`}
                                onClick={() => {
                                    onSpec({ ...spec, group: column.key });
                                    close();
                                }}
                            >
                                <span className={mono}>{column.key}</span>
                            </MenuItem>
                        ))}
                    </>
                )}
            </Picker>
        </div>
    );
}

/** The legend: always there for two series or more, never for one (the title names it). */
export function ChartLegend({ data, type }: { data: ChartData; type: ChartType }) {
    if (data.series.length < 2) return null;
    return (
        <ul className="flex flex-wrap items-center gap-x-4 gap-y-1 text-[12.5px]" aria-label="Legend">
            {data.series.map((series) => (
                <li key={series.id} className="flex items-center gap-1.5" style={{ color: g.soft }}>
                    <span aria-hidden className={type === "line" ? "h-[2px] w-3 rounded-full" : type === "scatter" ? "size-2 rounded-full" : "size-2.5 rounded-[3px]"} style={{ background: series.color }} />
                    {series.label}
                </li>
            ))}
        </ul>
    );
}

/** The tag "Send to agent" puts in the composer for a chart (12.4): the query and the chart's data. */
export function chartTag(result: Result, spec: ChartSpec) {
    const data = chartOf(result, spec);
    const standard = spec.x === result.chart.x && spec.y === result.chart.y && spec.group === result.chart.group;
    return { kind: "chart" as const, label: `Chart: ${standard ? result.chartTitle.toLowerCase() : data.title}`, detail: `The query and ${fmt.int(result.rows.length)} rows` };
}

// Chart: the drawing -------------------------------------------------------------------------------------------------

type Hover = { index: number; px: number; py: number } | null;

/**
 * The chart itself, drawn to its box in SVG (text is never stretched). A line has a crosshair that snaps to the
 * nearest point, bars and dots answer one by one, and the arrow keys walk the points.
 */
export function ChartCanvas({ result, spec, dense = false, className = "" }: { result: Result; spec: ChartSpec; dense?: boolean; className?: string }) {
    const data = chartOf(result, spec);
    const [ref, box] = useBox<HTMLDivElement>();
    const [hover, setHover] = useState<Hover>(null);
    const label = `${data.title}. ${data.series.length > 1 ? `${data.series.length} series. ` : ""}The rows of the result are in the grid.`;
    return (
        <div
            ref={ref}
            tabIndex={0}
            role="img"
            aria-label={label}
            onKeyDown={(event) => {
                if (event.key === "Escape") setHover(null);
            }}
            onPointerLeave={() => setHover(null)}
            className={`relative min-h-0 select-none rounded-[8px] outline-offset-4 ${className}`}
            data-chart={spec.type}
        >
            {box.width > 40 && box.height > 40 ? (
                data.xKind === "category" ? (
                    <CategoryBars data={data} width={box.width} height={box.height} dense={dense} hover={hover} setHover={setHover} />
                ) : (
                    <XYChart data={data} type={spec.type} width={box.width} height={box.height} dense={dense} hover={hover} setHover={setHover} keysTarget={ref} />
                )
            ) : null}
        </div>
    );
}

function Tooltip({ x, y, width, bound, children }: { x: number; y: number; width: number; bound: { width: number; height: number }; children: React.ReactNode }) {
    const left = x + 16 + width > bound.width ? x - 16 - width : x + 16;
    const top = Math.max(0, Math.min(y - 24, bound.height - 96));
    return (
        <div data-tip className="pointer-events-none absolute z-20 rounded-[10px] px-3 py-2.5 text-[12.5px]" style={{ left, top, width, background: g.menu, boxShadow: floatShadow, color: g.text }}>
            {children}
        </div>
    );
}

function TipRows({ data, values }: { data: ChartData; values: { label: string; color: string; value: number }[] }) {
    if (values.length === 1)
        return (
            <p>
                <span className="text-[14px] font-semibold tabular-nums">{valueLabel(values[0].value)}</span>{" "}
                <span style={{ color: g.mute }}>{data.yName}</span>
            </p>
        );
    return (
        <ul className="space-y-1">
            {values.map((item) => (
                <li key={item.label} className="flex items-center gap-2">
                    <span aria-hidden className="h-[2px] w-2.5 shrink-0 rounded-full" style={{ background: item.color }} />
                    <span className="font-semibold tabular-nums">{valueLabel(item.value)}</span>
                    <span className="min-w-0 truncate" style={{ color: g.mute }}>
                        {item.label}
                    </span>
                </li>
            ))}
        </ul>
    );
}

function CategoryBars({ data, width, height, dense, hover, setHover }: { data: ChartData; width: number; height: number; dense: boolean; hover: Hover; setHover: (hover: Hover) => void }) {
    const totals = data.categories.map((_, i) => data.series.reduce((sum, series) => sum + (series.points[i]?.y ?? 0), 0));
    const max = Math.max(...totals, 1);
    const ticks = niceTicks(max, dense ? 3 : 4);
    const top = ticks[ticks.length - 1];
    const labelWidth = Math.min(dense ? 120 : 168, Math.max(...data.categories.map((name) => name.length * 7)) + 14);
    const left = labelWidth;
    const right = 56;
    const plotWidth = Math.max(40, width - left - right);
    const n = data.categories.length;
    const slot = Math.min(dense ? 32 : 44, (height - 30) / Math.max(1, n));
    const thick = Math.min(24, slot * 0.62);
    const blockHeight = slot * n;
    const offset = Math.max(4, (height - 30 - blockHeight) / 2);
    const x = (value: number) => left + (value / top) * plotWidth;
    return (
        <>
            <svg width={width} height={height} className="block overflow-visible" aria-hidden>
                {ticks.map((tick) => (
                    <g key={tick}>
                        <line x1={x(tick)} x2={x(tick)} y1={offset - 6} y2={offset + blockHeight + 2} stroke={g.line} />
                        <text x={x(tick)} y={offset + blockHeight + 18} fontSize={11} fill={g.mute} textAnchor="middle" className="tabular-nums">
                            {tickLabel(tick, top)}
                        </text>
                    </g>
                ))}
                {data.categories.map((name, i) => {
                    const cy = offset + slot * i + slot / 2;
                    let at = 0;
                    const on = hover?.index === i;
                    return (
                        <g key={name} onPointerEnter={() => setHover({ index: i, px: x(totals[i]), py: cy })} opacity={hover && !on ? 0.72 : 1} style={{ transition: "opacity 120ms" }}>
                            <rect x={0} y={cy - slot / 2} width={width} height={slot} fill={on ? "rgba(255,255,255,0.03)" : "transparent"} />
                            <text x={left - 12} y={cy + 4} fontSize={12.5} fill={g.soft} textAnchor="end">
                                {name}
                            </text>
                            {data.series.map((series, s) => {
                                const value = series.points[i]?.y ?? 0;
                                if (!value) return null;
                                const x0 = x(at) + (at ? 2 : 0);
                                at += value;
                                const x1 = x(at);
                                const last = s === data.series.length - 1 || data.series.slice(s + 1).every((next) => !(next.points[i]?.y ?? 0));
                                return <path key={series.id} d={barPath(x0, cy - thick / 2, Math.max(1, x1 - x0), thick, last ? 4 : 0, "right")} fill={series.color} />;
                            })}
                            <text x={x(totals[i]) + 8} y={cy + 4} fontSize={12} fill={g.text} className="tabular-nums">
                                {valueLabel(totals[i])}
                            </text>
                        </g>
                    );
                })}
            </svg>
            {hover ? (
                <Tooltip x={hover.px} y={hover.py} width={208} bound={{ width, height }}>
                    <p className="mb-1" style={{ color: g.soft }}>
                        {data.categories[hover.index]}
                    </p>
                    <TipRows data={data} values={data.series.filter((series) => series.points[hover.index]?.y).map((series) => ({ label: series.label, color: series.color, value: series.points[hover.index]?.y ?? 0 }))} />
                    <p className="mt-1 tabular-nums" style={{ color: g.mute }}>
                        {share(totals[hover.index], totals.reduce((sum, value) => sum + value, 0))} of all
                    </p>
                </Tooltip>
            ) : null}
        </>
    );
}

/** A bar with its data end rounded and its baseline square. */
function barPath(x: number, y: number, w: number, h: number, r: number, end: "right" | "top"): string {
    const radius = Math.min(r, end === "right" ? w / 2 : h / 2, end === "right" ? h / 2 : w / 2);
    if (end === "right") return `M${x},${y} H${x + w - radius} Q${x + w},${y} ${x + w},${y + radius} V${y + h - radius} Q${x + w},${y + h} ${x + w - radius},${y + h} H${x} Z`;
    return `M${x},${y + h} V${y + radius} Q${x},${y} ${x + radius},${y} H${x + w - radius} Q${x + w},${y} ${x + w},${y + radius} V${y + h} Z`;
}

function xTickText(value: number, step: ChartData["step"], xKind: ChartData["xKind"]): string {
    if (xKind === "number") return tickLabel(value, Math.abs(value) >= 10_000 ? 10_000 : 0);
    if (step === "hour") return new Date(value).toLocaleTimeString("en-GB", { timeZone: "Europe/Paris", hour: "2-digit", minute: "2-digit" });
    return dateLabel(new Date(value).toISOString().slice(0, 10), false);
}

function hoverTitle(value: number, data: ChartData, binWidth: number): string {
    if (data.xKind === "number") return data.step === "bin" ? `${valueLabel(value)} to ${valueLabel(value + binWidth)}` : valueLabel(value);
    if (data.step === "hour") return `${xTickText(value, "hour", "time")} to ${xTickText(value + 3_600_000, "hour", "time")}`;
    if (data.step === "day") return dateLabel(new Date(value).toISOString().slice(0, 10));
    return `${dateLabel(new Date(value).toISOString().slice(0, 10))}`;
}

function XYChart({ data, type, width, height, dense, hover, setHover, keysTarget }: { data: ChartData; type: ChartType; width: number; height: number; dense: boolean; hover: Hover; setHover: (hover: Hover) => void; keysTarget: React.RefObject<HTMLDivElement | null> }) {
    const scatter = type === "scatter";
    const columns = type === "bars";
    // Every x where some series has a point, in order: the positions of the crosshair.
    const xs = useMemo(() => [...new Set(data.series.flatMap((series) => series.points.map((point) => point.x)))].sort((a, b) => a - b), [data]);
    const stackTotals = xs.map((x) => data.series.reduce((sum, series) => sum + (series.points.find((point) => point.x === x)?.y ?? 0), 0));
    const max = columns ? Math.max(...stackTotals, 1) : Math.max(...data.series.flatMap((series) => series.points.map((point) => point.y)), 1);
    const ticks = niceTicks(max, dense ? 3 : 4);
    const yTop = ticks[ticks.length - 1];
    const left = Math.max(...ticks.map((tick) => tickLabel(tick, yTop).length)) * 7 + 14;
    const single = data.series.length === 1;
    const right = single && !scatter && !columns ? 54 : 16;
    const topPad = 14;
    const bottom = 26;
    const plotWidth = Math.max(40, width - left - right);
    const plotHeight = Math.max(40, height - topPad - bottom);
    const minX = xs[0] ?? 0;
    const maxX = xs[xs.length - 1] ?? 1;
    const slot = plotWidth / Math.max(1, xs.length);
    const binWidth = xs.length > 1 ? xs[1] - xs[0] : 1;
    // Lines and bars sit at the middle of their slot; dots on a straight scale.
    const xAt = (value: number, index: number) => (scatter ? left + 6 + ((value - minX) / (maxX - minX || 1)) * (plotWidth - 12) : left + slot * (index + 0.5));
    const y = (value: number) => topPad + plotHeight - (value / yTop) * plotHeight;
    const indexOf = new Map(xs.map((value, i) => [value, i]));

    // Ticks across: month starts for days, every three hours for hours, even steps for numbers; never two that touch.
    const xTicks = useMemo(() => {
        let candidates: number[];
        if (data.xKind === "number") candidates = xs.filter((_, i) => i % 5 === 0);
        else if (data.step === "hour") candidates = xs.filter((value) => new Date(value).getUTCHours() % 3 === 2);
        else {
            const span = (maxX - minX) / 86_400_000;
            candidates = span > 40 ? xs.filter((value) => [1, 15].includes(new Date(value).getUTCDate())) : xs.filter((_, i) => i % Math.max(1, Math.round(xs.length / 8)) === 0);
        }
        const kept: number[] = [];
        let lastAt = -Infinity;
        for (const value of candidates) {
            const at = xAt(value, indexOf.get(value) ?? 0);
            const text = xTickText(value, data.step, data.xKind);
            if (at - lastAt < text.length * 7 + 14 || at < left + 8 || at > width - 12) continue;
            kept.push(value);
            lastAt = at;
        }
        return kept;
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [xs, width, scatter]);

    const pointAt = (index: number) => {
        const x = xs[index];
        const values = data.series.map((series) => ({ label: series.label, color: series.color, value: series.points.find((point) => point.x === x)?.y ?? 0, has: series.points.some((point) => point.x === x) }));
        return { x, values };
    };
    const hoverAtIndex = (index: number) => {
        const { x, values } = pointAt(index);
        const peak = columns ? stackTotals[index] : Math.max(...values.map((item) => item.value));
        setHover({ index, px: xAt(x, index), py: y(peak) });
    };

    // Arrow keys walk the points, for those who do not point.
    useEffect(() => {
        const element = keysTarget.current;
        if (!element || scatter) return;
        const onKey = (event: KeyboardEvent) => {
            if (event.key !== "ArrowLeft" && event.key !== "ArrowRight") return;
            event.preventDefault();
            const from = hover?.index ?? (event.key === "ArrowLeft" ? xs.length : -1);
            hoverAtIndex(Math.max(0, Math.min(xs.length - 1, from + (event.key === "ArrowRight" ? 1 : -1))));
        };
        element.addEventListener("keydown", onKey);
        return () => element.removeEventListener("keydown", onKey);
    });

    const onMove = (event: React.PointerEvent<SVGRectElement>) => {
        const bounds = event.currentTarget.ownerSVGElement?.getBoundingClientRect();
        if (!bounds) return;
        const px = event.clientX - bounds.left;
        const py = event.clientY - bounds.top;
        if (scatter) {
            let best: { d: number; index: number; px: number; py: number } | null = null;
            let flat = 0;
            for (const series of data.series)
                for (const point of series.points) {
                    const dx = xAt(point.x, 0) - px;
                    const dy = y(point.y) - py;
                    const d = dx * dx + dy * dy;
                    if (d < 24 * 24 && (!best || d < best.d)) best = { d, index: flat, px: xAt(point.x, 0), py: y(point.y) };
                    flat++;
                }
            setHover(best ? { index: best.index, px: best.px, py: best.py } : null);
            return;
        }
        const index = Math.max(0, Math.min(xs.length - 1, Math.floor((px - left) / slot)));
        hoverAtIndex(index);
    };

    const flatPoints = scatter ? data.series.flatMap((series) => series.points.map((point) => ({ point, series }))) : [];
    const hovered = hover && !scatter ? pointAt(hover.index) : null;
    const note = single && data.step === "day" ? xs.find((value) => dayNotes.has(value)) : undefined;

    return (
        <>
            <svg width={width} height={height} className="block overflow-visible" aria-hidden>
                {ticks.map((tick) => (
                    <g key={tick}>
                        <line x1={left} x2={width - right + (single && !scatter && !columns ? 30 : 0)} y1={y(tick)} y2={y(tick)} stroke={tick === 0 ? "rgba(255,255,255,0.12)" : g.line} />
                        <text x={left - 10} y={y(tick) + 4} fontSize={11} fill={g.mute} textAnchor="end" className="tabular-nums">
                            {tickLabel(tick, yTop)}
                        </text>
                    </g>
                ))}
                {xTicks.map((value) => (
                    <text key={value} x={xAt(value, indexOf.get(value) ?? 0)} y={height - 6} fontSize={11} fill={g.mute} textAnchor="middle" className="tabular-nums">
                        {xTickText(value, data.step, data.xKind)}
                    </text>
                ))}

                {columns
                    ? xs.map((value, i) => {
                          const w = Math.max(1, Math.min(24, slot - 2));
                          const cx = xAt(value, i);
                          let at = 0;
                          const on = hover?.index === i;
                          return (
                              <g key={value} opacity={hover && !on ? 0.7 : 1}>
                                  {data.series.map((series, s) => {
                                      const point = series.points.find((p) => p.x === value);
                                      if (!point || !point.y) return null;
                                      const y0 = y(at) - (at ? 2 : 0);
                                      at += point.y;
                                      const y1 = y(at);
                                      const last = data.series.slice(s + 1).every((next) => !(next.points.find((p) => p.x === value)?.y ?? 0));
                                      return <path key={series.id} d={barPath(cx - w / 2, y1, w, Math.max(1, y0 - y1), last ? Math.min(4, w / 2) : 0, "top")} fill={series.color} />;
                                  })}
                              </g>
                          );
                      })
                    : null}

                {type === "line"
                    ? data.series.map((series) => {
                          const path = series.points.map((point, i) => `${i ? "L" : "M"}${xAt(point.x, indexOf.get(point.x) ?? 0).toFixed(1)},${y(point.y).toFixed(1)}`).join(" ");
                          const first = series.points[0];
                          const last = series.points[series.points.length - 1];
                          if (!first || !last) return null;
                          return (
                              <g key={series.id}>
                                  {single ? <path d={`${path} L${xAt(last.x, indexOf.get(last.x) ?? 0)},${y(0)} L${xAt(first.x, indexOf.get(first.x) ?? 0)},${y(0)} Z`} fill={series.color} opacity={0.1} /> : null}
                                  <path d={path} fill="none" stroke={series.color} strokeWidth={2} strokeLinejoin="round" strokeLinecap="round" />
                                  <circle cx={xAt(last.x, indexOf.get(last.x) ?? 0)} cy={y(last.y)} r={4} fill={series.color} stroke={g.sheet} strokeWidth={2} />
                                  {single ? (
                                      <text x={xAt(last.x, indexOf.get(last.x) ?? 0) + 10} y={y(last.y) + 4} fontSize={12} fill={g.text} className="tabular-nums">
                                          {valueLabel(last.y)}
                                      </text>
                                  ) : null}
                              </g>
                          );
                      })
                    : null}

                {scatter
                    ? flatPoints.map(({ point, series }, i) => (
                          <circle key={i} cx={xAt(point.x, 0)} cy={y(point.y)} r={hover?.index === i ? 5 : 3.5} fill={series.color} fillOpacity={hover && hover.index !== i ? 0.55 : 0.85} stroke={g.sheet} strokeWidth={1.5} />
                      ))
                    : null}

                {note !== undefined && type !== "scatter"
                    ? (() => {
                          const index = indexOf.get(note) ?? 0;
                          const point = data.series[0].points.find((p) => p.x === note);
                          if (!point) return null;
                          const nx = xAt(note, index);
                          const ny = columns ? y(point.y) : y(point.y);
                          const toLeft = nx > width - 220;
                          return (
                              <g>
                                  {!columns ? <circle cx={nx} cy={ny} r={4} fill={g.sheet} stroke={g.text} strokeWidth={1.5} /> : null}
                                  <text x={toLeft ? nx - 12 : nx + 12} y={ny + 4} fontSize={12} fill={g.soft} textAnchor={toLeft ? "end" : "start"}>
                                      {dayNotes.get(note)}, {valueLabel(point.y)}
                                  </text>
                              </g>
                          );
                      })()
                    : null}

                {hovered && hover ? (
                    <g>
                        <line x1={hover.px} x2={hover.px} y1={topPad} y2={topPad + plotHeight} stroke="rgba(237,236,234,0.28)" />
                        {type === "line"
                            ? hovered.values.map((item) =>
                                  item.has ? <circle key={item.label} cx={hover.px} cy={y(item.value)} r={4.5} fill={item.color} stroke={g.sheet} strokeWidth={2} /> : null,
                              )
                            : null}
                    </g>
                ) : null}

                <rect x={left} y={topPad} width={plotWidth} height={plotHeight} fill="transparent" onPointerMove={onMove} onPointerDown={onMove} />
            </svg>
            {hover && hovered ? (
                <Tooltip x={hover.px} y={hover.py} width={data.series.length > 1 ? 210 : 180} bound={{ width, height }}>
                    <p className="mb-1" style={{ color: g.soft }}>
                        {hoverTitle(hovered.x, data, binWidth)}
                    </p>
                    <TipRows data={data} values={hovered.values.filter((item) => item.has)} />
                    {columns && data.series.length > 1 ? (
                        <p className="mt-1.5 tabular-nums" style={{ color: g.mute }}>
                            {valueLabel(stackTotals[hover.index])} in all
                        </p>
                    ) : null}
                </Tooltip>
            ) : null}
            {hover && scatter && flatPoints[hover.index] ? (
                <Tooltip x={hover.px} y={hover.py} width={200} bound={{ width, height }}>
                    <p className="mb-1" style={{ color: g.soft }}>
                        {data.xKind === "time" ? (data.step === "hour" || flatPoints[hover.index].point.label.includes("T") ? `${dateLabel(flatPoints[hover.index].point.label.slice(0, 10))}, ${clockSeconds(flatPoints[hover.index].point.label)}` : dateLabel(flatPoints[hover.index].point.label)) : `${data.xName} ${valueLabel(flatPoints[hover.index].point.x)}`}
                    </p>
                    <TipRows data={data} values={[{ label: flatPoints[hover.index].series.label, color: flatPoints[hover.index].series.color, value: flatPoints[hover.index].point.y }]} />
                </Tooltip>
            ) : null}
        </>
    );
}

// The plan (12.8.1): stages left to right, the slowest marked ------------------------------------------------------

const spilledText = "Spilled to disk";

export function PlanFacts({ result, className = "" }: { result: Result; className?: string }) {
    const shuffled = result.stages.slice(1).reduce((sum, stage) => Math.max(sum, stage.bytes), 0);
    return (
        <p className={`flex flex-wrap items-baseline gap-x-5 gap-y-1 text-[12.5px] ${className}`} style={{ color: g.mute }}>
            <span>
                Elapsed{" "}
                <span className="tabular-nums" style={{ color: g.text }}>
                    {fmt.ms(result.elapsedMs)}
                </span>
            </span>
            <span title="The work of all the slots added up">
                Slot time{" "}
                <span className="tabular-nums" style={{ color: g.text }}>
                    {fmt.ms(result.slotMs)}
                </span>
            </span>
            <span>
                Read{" "}
                <span className="tabular-nums" style={{ color: g.text }}>
                    {fmt.bytes(result.processed)}
                </span>
            </span>
            <span>
                Shuffled{" "}
                <span className="tabular-nums" style={{ color: g.text }}>
                    {fmt.bytes(shuffled)}
                </span>
            </span>
        </p>
    );
}

/** The band between two stages: as thick as the rows that pass, on a log scale. */
function Flow({ rows, max, compact }: { rows: number; max: number; compact: boolean }) {
    const thick = 2 + (compact ? 6 : 10) * (Math.log10(rows + 1) / Math.log10(max + 1));
    const width = compact ? 14 : 40;
    return (
        <div className="flex shrink-0 items-center" style={{ width }} title={`${fmt.int(rows)} rows`} aria-hidden>
            <span className="block w-full rounded-full" style={{ height: thick, background: "rgba(237,236,234,0.13)" }} />
        </div>
    );
}

export function PlanGraph({ result, compact = false, className = "" }: { result: Result; compact?: boolean; className?: string }) {
    const stages = result.stages;
    const total = stages.reduce((sum, stage) => sum + stage.ms, 0);
    const slowest = stages.reduce((best, stage) => (stage.ms > best.ms ? stage : best), stages[0]);
    const maxRows = Math.max(...stages.map((stage) => stage.rowsIn));
    const [selected, setSelected] = useState(slowest.id);
    const current = stages.find((stage) => stage.id === selected) ?? slowest;
    return (
        <div className={className}>
            <div className={`flex items-stretch ${compact ? "" : "overflow-x-auto pb-1 [scrollbar-width:thin]"}`} role="list" aria-label="Stages of the plan, left to right">
                {stages.map((stage, i) => {
                    const slow = stage.id === slowest.id;
                    const part = stage.ms / total;
                    return (
                        <Fragment key={stage.id}>
                            {i ? <Flow rows={stages[i - 1].rowsOut} max={maxRows} compact={compact} /> : null}
                            {compact ? (
                                <button
                                    type="button"
                                    role="listitem"
                                    aria-pressed={stage.id === current.id}
                                    aria-label={`${stage.id} ${stage.name}, ${fmt.ms(stage.ms)}${slow ? ", the slowest" : ""}`}
                                    onClick={() => setSelected(stage.id)}
                                    className="flex min-w-0 flex-1 flex-col rounded-[9px] px-2 py-1.5 text-left transition-colors duration-150 hover:bg-white/[0.06]"
                                    style={{ background: stage.id === current.id ? "rgba(255,255,255,0.075)" : "rgba(255,255,255,0.03)", boxShadow: slow ? "inset 0 0 0 1px rgba(242,166,90,0.5)" : undefined }}
                                >
                                    <span className="truncate text-[12px] font-medium" style={{ color: g.text }}>
                                        {stage.name}
                                    </span>
                                    <span className="text-[11.5px] tabular-nums" style={{ color: slow ? g.apricot : g.mute }}>
                                        {fmt.ms(stage.ms)}
                                    </span>
                                </button>
                            ) : (
                                <div
                                    role="listitem"
                                    className="flex min-w-[164px] flex-1 flex-col rounded-[12px] p-3.5"
                                    style={{ background: slow ? "rgba(242,166,90,0.06)" : "rgba(255,255,255,0.035)", boxShadow: slow ? "inset 0 0 0 1px rgba(242,166,90,0.42)" : undefined }}
                                >
                                    <div className="flex items-center gap-2">
                                        <span className={`${mono} text-[11px]`} style={{ color: g.mute }}>
                                            {stage.id}
                                        </span>
                                        <span className="min-w-0 flex-1 truncate text-[13.5px] font-semibold tracking-[-0.005em]" style={{ color: g.text }}>
                                            {stage.name}
                                        </span>
                                        {slow ? <Badge tone="orange">Slowest</Badge> : null}
                                    </div>
                                    <p className="mt-1.5 line-clamp-2 min-h-[36px] text-[12.5px] leading-[18px]" style={{ color: g.soft }}>
                                        {stage.detail}
                                    </p>
                                    <div className="mt-3 flex items-baseline justify-between gap-2">
                                        <span className="text-[15px] font-semibold tabular-nums" style={{ color: g.text }}>
                                            {fmt.ms(stage.ms)}
                                        </span>
                                        <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                                            {Math.round(part * 100)}% of the time
                                        </span>
                                    </div>
                                    <span className="mt-1.5 block h-1 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.07)" }}>
                                        <span className="block h-full rounded-full" style={{ width: `${Math.max(2, part * 100)}%`, background: slow ? g.apricot : "rgba(237,236,234,0.5)" }} />
                                    </span>
                                    <dl className="mt-3 grid grid-cols-[auto_minmax(0,1fr)] gap-x-3 gap-y-1 text-[12px] tabular-nums">
                                        <dt style={{ color: g.mute }}>Rows in</dt>
                                        <dd className="text-right" style={{ color: g.text }}>
                                            {compactRows(stage.rowsIn)}
                                        </dd>
                                        <dt style={{ color: g.mute }}>Rows out</dt>
                                        <dd className="text-right" style={{ color: g.text }}>
                                            {compactRows(stage.rowsOut)}
                                        </dd>
                                        <dt style={{ color: g.mute }}>Bytes</dt>
                                        <dd className="text-right" style={{ color: g.text }}>
                                            {fmt.bytes(stage.bytes)}
                                        </dd>
                                    </dl>
                                    <div className="mt-auto pt-3">
                                        {stage.spilled ? (
                                            <span className="flex items-center gap-1.5 text-[12px]" style={{ color: g.apricot }}>
                                                <HardDriveDownload size={13} strokeWidth={stroke} aria-hidden />
                                                {spilledText}
                                            </span>
                                        ) : (
                                            <span className="block h-[18px]" />
                                        )}
                                    </div>
                                </div>
                            )}
                        </Fragment>
                    );
                })}
            </div>
            {compact ? (
                <div className="mt-3 rounded-[10px] px-3 py-2.5" style={{ background: "rgba(255,255,255,0.03)" }}>
                    <div className="flex items-center gap-2">
                        <span className={`${mono} text-[11px]`} style={{ color: g.mute }}>
                            {current.id}
                        </span>
                        <span className="text-[12.5px] font-medium" style={{ color: g.text }}>
                            {current.name}
                        </span>
                        {current.id === slowest.id ? <Badge tone="orange">Slowest</Badge> : null}
                        <span className="ml-auto text-[12px] tabular-nums" style={{ color: g.mute }}>
                            {Math.round((current.ms / total) * 100)}% of the time
                        </span>
                    </div>
                    <p className="mt-1 text-[12px] leading-[17px]" style={{ color: g.soft }}>
                        {current.detail}
                    </p>
                    <p className="mt-1.5 flex flex-wrap gap-x-3.5 text-[12px] tabular-nums" style={{ color: g.mute }}>
                        <span>
                            In <span style={{ color: g.text }}>{compactRows(current.rowsIn)}</span>
                        </span>
                        <span>
                            Out <span style={{ color: g.text }}>{compactRows(current.rowsOut)}</span>
                        </span>
                        <span>
                            <span style={{ color: g.text }}>{fmt.bytes(current.bytes)}</span>
                        </span>
                        {current.spilled ? <span style={{ color: g.apricot }}>{spilledText}</span> : null}
                    </p>
                </div>
            ) : null}
        </div>
    );
}

/** What the plan teaches, when it says something: a spill, the minimum billed. */
export function PlanNote({ result, className = "" }: { result: Result; className?: string }) {
    if (!result.planNote) return null;
    const spilled = result.stages.some((stage) => stage.spilled);
    return (
        <p className={`flex items-start gap-2 text-[12.5px] leading-[19px] ${className}`} style={{ color: g.soft }}>
            <Info size={14} strokeWidth={stroke} className="mt-[2px] shrink-0" style={{ color: spilled ? g.apricot : g.mute }} aria-hidden />
            <span>{result.planNote}</span>
        </p>
    );
}

// Jobs (12.8.1): every run, and the cost per day on top ------------------------------------------------------------

export type WhoFilter = Who | "all";

export function filterJobs(list: Job[], who: WhoFilter, day: string | null) {
    return list.filter((job) => (who === "all" || job.kind === who) && (!day || parisDay(job.at) === day));
}

/** The cost of each day as stacked bars, split by who ran it. A click on a day lists its runs. */
export function CostBars({ list, height, compact = false, selected, onPick }: { list: Job[]; height: number; compact?: boolean; selected: string | null; onPick: (day: string | null) => void }) {
    const days = costPerDay(list);
    const max = Math.max(...days.map((day) => day.total), 0.01);
    const ticks = niceTicks(max, compact ? 2 : 3);
    const top = ticks[ticks.length - 1];
    const [hover, setHover] = useState<number | null>(null);
    const order: Who[] = ["owner", "agent", "scheduled"];
    const axis = compact ? 0 : 44;
    return (
        <div className="relative" style={{ paddingLeft: axis }}>
            <div className="relative" style={{ height }}>
                {compact
                    ? null
                    : ticks.map((tick) => (
                          <div key={tick} className="absolute inset-x-0 flex items-center" style={{ bottom: (tick / top) * height - 0.5, height: 1 }} aria-hidden>
                              <span className="absolute text-right text-[11px] leading-none tabular-nums" style={{ left: -axis, width: axis - 8, color: g.mute }}>
                                  {dollars(tick)}
                              </span>
                              <span className="h-px w-full" style={{ background: tick ? g.line : "rgba(255,255,255,0.12)" }} />
                          </div>
                      ))}
                <div className="absolute inset-0 flex items-end" style={{ gap: compact ? 3 : 6 }}>
                    {days.map((day, i) => {
                        const on = selected === day.day;
                        const dim = (selected && !on) || (hover !== null && hover !== i);
                        const visible = order.filter((who) => day.parts[who] > 0);
                        return (
                            <button
                                key={day.day}
                                type="button"
                                aria-pressed={on}
                                aria-label={`${dayHeading(day.day)}: ${day.runs ? `${dollars(day.total)}, ${day.runs} runs` : "no runs"}`}
                                onClick={() => onPick(on ? null : day.day)}
                                onPointerEnter={() => setHover(i)}
                                onPointerLeave={() => setHover(null)}
                                onFocus={() => setHover(i)}
                                onBlur={() => setHover(null)}
                                className="relative flex h-full min-w-0 flex-1 flex-col-reverse items-center rounded-[4px] transition-opacity duration-150"
                                style={{ opacity: dim ? 0.55 : 1 }}
                            >
                                {day.runs === 0 ? <span className="mb-0 h-[2px] w-full max-w-[24px] rounded-full" style={{ background: "rgba(255,255,255,0.1)" }} /> : null}
                                {visible.map((who, s) => (
                                    <span
                                        key={who}
                                        className="block w-full shrink-0"
                                        style={{
                                            maxWidth: compact ? 14 : 24,
                                            height: Math.max(2, (day.parts[who] / top) * height - (s ? 2 : 0)),
                                            marginTop: s < visible.length - 1 ? 2 : 0,
                                            background: whoColor[who],
                                            borderRadius: s === visible.length - 1 ? "4px 4px 0 0" : 0,
                                        }}
                                    />
                                ))}
                            </button>
                        );
                    })}
                </div>
                {hover !== null ? (
                    <div
                        data-tip
                        className="pointer-events-none absolute z-20 w-[196px] rounded-[10px] px-3 py-2.5 text-[12.5px]"
                        style={{ left: `${((hover + (hover >= days.length / 2 ? 0 : 1)) / days.length) * 100}%`, top: 0, transform: `translateX(${hover >= days.length / 2 ? "calc(-100% - 10px)" : "10px"})`, background: g.menu, boxShadow: floatShadow, color: g.text }}
                    >
                        <p style={{ color: g.soft }}>{dayHeading(days[hover].day)}</p>
                        {days[hover].runs ? (
                            <>
                                <p className="mt-0.5">
                                    <span className="text-[14px] font-semibold tabular-nums">{dollars(days[hover].total)}</span>{" "}
                                    <span style={{ color: g.mute }}>
                                        {days[hover].runs} runs, {fmt.bytes(days[hover].bytes)}
                                    </span>
                                </p>
                                <ul className="mt-1.5 space-y-0.5">
                                    {order
                                        .filter((who) => days[hover].parts[who] > 0)
                                        .map((who) => (
                                            <li key={who} className="flex items-center gap-2">
                                                <span aria-hidden className="size-2 rounded-[2px]" style={{ background: whoColor[who] }} />
                                                <span className="tabular-nums">{dollars(days[hover].parts[who])}</span>
                                                <span style={{ color: g.mute }}>{whoName[who]}</span>
                                            </li>
                                        ))}
                                </ul>
                            </>
                        ) : (
                            <p className="mt-0.5" style={{ color: g.mute }}>
                                No runs
                            </p>
                        )}
                    </div>
                ) : null}
            </div>
            {compact ? (
                <div className="mt-1.5 flex justify-between text-[11px] tabular-nums" style={{ color: g.mute }} aria-hidden>
                    <span>{dateLabel(days[0].day, false)}</span>
                    <span>Today</span>
                </div>
            ) : (
                <div className="mt-1.5 flex text-[11px] tabular-nums" style={{ gap: 6, color: g.mute }} aria-hidden>
                    {days.map((day, i) => (
                        <span key={day.day} className="min-w-0 flex-1 whitespace-nowrap text-center">
                            {i === days.length - 1 ? "Today" : i % 2 === 1 ? dateLabel(day.day, false) : ""}
                        </span>
                    ))}
                </div>
            )}
        </div>
    );
}

export function CostLegend({ className = "" }: { className?: string }) {
    return (
        <ul className={`flex flex-wrap items-center gap-x-3.5 gap-y-1 text-[12px] ${className}`} style={{ color: g.soft }} aria-label="Legend">
            {(["owner", "agent", "scheduled"] as Who[]).map((who) => (
                <li key={who} className="flex items-center gap-1.5">
                    <span aria-hidden className="size-2.5 rounded-[3px]" style={{ background: whoColor[who] }} />
                    {whoName[who]}
                </li>
            ))}
        </ul>
    );
}

/** The total of the last 14 days, the stat the cost bars stand under. */
export function CostTotal({ list, size = "md" }: { list: Job[]; size?: "sm" | "md" | "lg" }) {
    const total = costPerDay(list).reduce((sum, day) => sum + day.total, 0);
    return (
        <p className="flex items-baseline gap-2" style={{ color: g.mute }}>
            <span className={`font-semibold tracking-[-0.01em] ${size === "lg" ? "text-[22px]" : size === "md" ? "text-[17px]" : "text-[14px]"}`} style={{ color: g.text }}>
                {dollars(total)}
            </span>
            <span className={size === "sm" ? "text-[12px]" : "text-[12.5px]"}>in 14 days, at $6.25 per TiB</span>
        </p>
    );
}

export function WhoSwitch({ value, onChange, size = "md" }: { value: WhoFilter; onChange: (who: WhoFilter) => void; size?: "sm" | "md" }) {
    const options: { id: WhoFilter; label: string }[] = [
        { id: "all", label: "Everyone" },
        { id: "owner", label: "Marc" },
        { id: "agent", label: "Agents" },
        { id: "scheduled", label: "Scheduled" },
    ];
    return (
        <div role="radiogroup" aria-label="Who ran it" className={`inline-flex shrink-0 items-center rounded-[9px] p-0.5 ${size === "sm" ? "h-7" : "h-8"}`} style={{ background: "rgba(255,255,255,0.045)" }}>
            {options.map((option) => {
                const on = option.id === value;
                return (
                    <button
                        key={option.id}
                        type="button"
                        role="radio"
                        aria-checked={on}
                        onClick={() => onChange(option.id)}
                        className={`h-full rounded-[7px] px-2.5 transition-colors duration-150 ${size === "sm" ? "text-[12px]" : "text-[12.5px]"} ${on ? "bg-white/[0.1] text-[var(--text)] shadow-[0_1px_2px_rgba(0,0,0,0.3)]" : "text-[var(--mute)] hover:text-[var(--text)]"}`}
                    >
                        {option.label}
                    </button>
                );
            })}
        </div>
    );
}

function StatusMark({ job }: { job: Job }) {
    if (job.status === "failed")
        return (
            <span className="flex size-[18px] items-center justify-center rounded-full" style={{ background: "rgba(229,133,123,0.16)" }} title="Failed">
                <X size={11} strokeWidth={2.2} style={{ color: g.red }} aria-label="Failed" />
            </span>
        );
    if (job.status === "cancelled")
        return (
            <span className="flex size-[18px] items-center justify-center" title="Cancelled">
                <Ban size={14} strokeWidth={stroke} style={{ color: g.apricot }} aria-label="Cancelled" />
            </span>
        );
    return (
        <span className="flex size-[18px] items-center justify-center" title="Done">
            <Check size={14} strokeWidth={1.8} style={{ color: g.mute }} aria-label="Done" />
        </span>
    );
}

function CostCell({ job }: { job: Job }) {
    if (job.status === "failed" || job.status === "cancelled")
        return (
            <span className="text-[12.5px]" style={{ color: g.mute }}>
                Not billed
            </span>
        );
    if (job.cached) return <Badge>From cache, free</Badge>;
    return (
        <span className="text-[12.5px]" style={{ color: g.soft }}>
            {fmt.cost(costOf(job.bytesBilled))}
        </span>
    );
}

function WhoName({ job, dense }: { job: Job; dense: boolean }) {
    const who = byLabel(job.by);
    return (
        <span className="flex min-w-0 items-center gap-2" title={job.by}>
            <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: whoColor[job.kind] }} />
            <span className="truncate" style={{ color: g.text }}>
                {who.name}
                {who.detail && !dense ? <span style={{ color: g.mute }}> {who.detail}</span> : null}
            </span>
        </span>
    );
}

/** The runs, newest first, grouped by day with each day's cost. A failed run shows its error under its query. */
export function JobList({ list, dense = false, selectedId, onSelect, detail, className = "" }: { list: Job[]; dense?: boolean; selectedId: string | null; onSelect: (job: Job) => void; detail?: (job: Job) => React.ReactNode; className?: string }) {
    const groups = useMemo(() => {
        const map = new Map<string, Job[]>();
        for (const job of list) {
            const day = parisDay(job.at);
            const items = map.get(day);
            if (items) items.push(job);
            else map.set(day, [job]);
        }
        return [...map.entries()];
    }, [list]);
    if (!list.length)
        return (
            <p className="px-3 py-8 text-center text-[13px]" style={{ color: g.mute }}>
                No run matches. Choose Everyone, or another day.
            </p>
        );
    return (
        <div className={className}>
            {groups.map(([day, items]) => (
                <section key={day} aria-label={dayHeading(day)} className={dense ? "mb-2" : "mb-4"}>
                    <h4 className={`flex items-baseline gap-2 px-2.5 ${dense ? "pb-1 pt-2 text-[12px]" : "pb-1.5 pt-2 text-[12.5px]"} font-medium`} style={{ color: g.soft }}>
                        {dayHeading(day)}
                        <span className="ml-auto font-normal tabular-nums" style={{ color: g.mute }}>
                            {dollars(items.reduce((sum, job) => sum + costOf(job.bytesBilled), 0))}
                        </span>
                    </h4>
                    <ul>
                        {items.map((job) => {
                            const on = job.id === selectedId;
                            return (
                                <li key={job.id}>
                                    <button
                                        type="button"
                                        aria-pressed={on}
                                        onClick={() => onSelect(job)}
                                        className={`w-full rounded-[9px] px-2.5 text-left transition-colors duration-150 ${on ? "" : "hover:bg-[var(--tint)]"} ${dense ? "py-1.5" : "py-2"}`}
                                        style={{ background: on ? "rgba(255,255,255,0.07)" : undefined }}
                                    >
                                        {dense ? (
                                            <>
                                                <span className="flex items-center gap-2">
                                                    <StatusMark job={job} />
                                                    <span className={`${mono} min-w-0 flex-1 truncate text-[12px]`} style={{ color: g.text }}>
                                                        {job.sql}
                                                    </span>
                                                </span>
                                                <span className="mt-0.5 flex items-center gap-3 pl-[26px] text-[12px]" style={{ color: g.mute }}>
                                                    <span className="min-w-0 flex-1">
                                                        <WhoName job={job} dense />
                                                    </span>
                                                    <span className="tabular-nums" title={fmt.utc(job.at)}>
                                                        {clock(job.at)}
                                                    </span>
                                                    <span className="flex shrink-0 justify-end whitespace-nowrap">
                                                        <CostCell job={job} />
                                                    </span>
                                                </span>
                                            </>
                                        ) : (
                                            <span className="grid items-center gap-x-4 text-[13px]" style={{ gridTemplateColumns: "18px minmax(0,1fr) 172px 48px 56px 64px 112px" }}>
                                                <StatusMark job={job} />
                                                <span className="min-w-0">
                                                    <span className={`${mono} block truncate text-[12.5px]`} style={{ color: g.text, maskImage: "linear-gradient(to right, #000 calc(100% - 28px), transparent)" }}>
                                                        {job.sql}
                                                    </span>
                                                    {job.error || job.note ? (
                                                        <span className="mt-0.5 block truncate text-[12px]" style={{ color: job.error ? "#EBA39A" : g.apricot }}>
                                                            {job.error ?? job.note}
                                                        </span>
                                                    ) : null}
                                                </span>
                                                <WhoName job={job} dense={false} />
                                                <span className="text-[12.5px] tabular-nums" style={{ color: g.soft }} title={fmt.utc(job.at)}>
                                                    {clock(job.at)}
                                                </span>
                                                <span className="text-right text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                                    {fmt.ms(job.ms)}
                                                </span>
                                                <span className="text-right text-[12.5px] tabular-nums" style={{ color: job.bytesBilled ? g.soft : g.faint }}>
                                                    {job.bytesBilled ? fmt.bytes(job.bytesBilled) : "0 bytes"}
                                                </span>
                                                <span className="flex justify-end">
                                                    <CostCell job={job} />
                                                </span>
                                            </span>
                                        )}
                                    </button>
                                    {on && detail ? detail(job) : null}
                                </li>
                            );
                        })}
                    </ul>
                </section>
            ))}
        </div>
    );
}

/** One run in full: its query, its error, its numbers, and what can be done with it. */
export function JobDetail({ job, onOpenResult, className = "", production = false }: { job: Job; onOpenResult?: (id: Result["id"]) => void; className?: string; production?: boolean }) {
    const nav = useDataNav();
    const who = byLabel(job.by);
    const facts: [string, React.ReactNode][] = [
        ["Ran", <span key="ran" title={fmt.utc(job.at)}>{`${fmt.local(job.at)}, by ${who.name}${who.detail ? ` in ${who.detail}` : ""}`}</span>],
        ["Took", fmt.ms(job.ms)],
        ["Billed", job.cached ? "Nothing: the answer came from the cache" : job.bytesBilled ? `${fmt.bytes(job.bytesBilled)}, ${fmt.cost(costOf(job.bytesBilled))}` : "Nothing"],
        ["Job", <span key="id" className={`${mono} text-[12px]`}>{job.id}</span>],
    ];
    return (
        <div className={`space-y-3 ${className}`}>
            {job.error ? (
                <p className="rounded-[10px] px-3.5 py-2.5 text-[12.5px] leading-[19px]" style={{ background: "rgba(229,133,123,0.1)", color: "#F0B1A9" }}>
                    {job.error}
                </p>
            ) : null}
            {job.note ? (
                <p className="rounded-[10px] px-3.5 py-2.5 text-[12.5px] leading-[19px]" style={{ background: "rgba(242,166,90,0.1)", color: "#F4C08E" }}>
                    {job.note} The cap of {fmt.bytes(capBytes)} was sent with the query, so BigQuery refused it, not only the app.
                </p>
            ) : null}
            <SqlBlock sql={job.result ? (resultById.get(job.result)?.sql ?? job.sql) : job.sql} />
            <dl className="grid grid-cols-[64px_minmax(0,1fr)] gap-x-3 gap-y-1.5 text-[12.5px]">
                {facts.map(([label, value]) => (
                    <Fragment key={label}>
                        <dt style={{ color: g.mute }}>{label}</dt>
                        <dd className="min-w-0 truncate tabular-nums" style={{ color: g.text }}>
                            {value}
                        </dd>
                    </Fragment>
                ))}
            </dl>
            <div className="flex flex-wrap items-center gap-2">
                {job.result && onOpenResult ? (
                    <Button size="sm" tone="primary" onClick={() => onOpenResult(job.result as Result["id"])}>
                        Open result
                    </Button>
                ) : null}
                <Button size="sm" onClick={() => nav.open("warehouse-table")}>
                    Open in the editor
                </Button>
                {job.status === "failed" ? <SendToAgent production={production} tag={{ kind: "job", label: `BigQuery job ${job.id.slice(8, 14)}: failed`, detail: "Its query and its error" }} /> : null}
            </div>
        </div>
    );
}

/** Who ran it and which day: the two filters of the jobs, scoping the bars and the list together. */
export function useJobFilters(initialDay: string | null = null) {
    const [who, setWho] = useState<WhoFilter>("all");
    const [day, setDay] = useState<string | null>(initialDay);
    return { who, setWho, day, setDay };
}

export function DayChip({ day, onClear }: { day: string; onClear: () => void }) {
    return (
        <span className="inline-flex h-7 items-center gap-1 rounded-[8px] pl-2.5 pr-1 text-[12.5px]" style={{ background: "rgba(255,255,255,0.07)", color: g.text }}>
            {dayHeading(day)}
            <button type="button" aria-label="Show every day" onClick={onClear} className="flex size-5 items-center justify-center rounded-md text-[var(--mute)] hover:bg-white/[0.08] hover:text-[var(--text)]">
                <X size={12} strokeWidth={2} aria-hidden />
            </button>
        </span>
    );
}

/** Opens a sheet-like panel with motion only as an answer to an action. */
export function Reveal({ children, from = "right", className = "", style }: { children: React.ReactNode; from?: "right" | "bottom"; className?: string; style?: React.CSSProperties }) {
    const reduced = useReducedMotion();
    return (
        <motion.div initial={reduced ? false : from === "right" ? { opacity: 0, x: 16 } : { opacity: 0, y: 16 }} animate={{ opacity: 1, x: 0, y: 0 }} exit={reduced ? undefined : { opacity: 0 }} transition={{ duration: 0.18, ease }} className={className} style={style}>
            {children}
        </motion.div>
    );
}

export { xKindOf, columnOf };
