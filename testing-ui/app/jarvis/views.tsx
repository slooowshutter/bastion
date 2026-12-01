"use client";

// The layouts of docs/TODO.md 107.4, drawn from a view's JSON: table, board, list, calendar, timeline, gallery, chart and
// the dashboard of tiles. Every view also has a bar to change it by hand (107.7): the same JSON as by voice.

import { motion, useReducedMotion } from "framer-motion";
import { Calendar, ChartColumn, ChevronDown, GanttChart, LayoutGrid, List, Rows3, SquareKanban, X, type LucideIcon } from "lucide-react";
import { useMemo, useState, type ReactNode } from "react";
import { ease, n, Status, Tag, tones } from "../notion-layout/notion";
import {
    fieldOf,
    layoutsFor,
    listById,
    rangeOf,
    rowsOfView,
    selectFields,
    whens,
    type Board,
    type Choice,
    type Field,
    type LayoutId,
    type ListDef,
    type Row,
    type Tile,
    type ViewSpec,
} from "./model";

export const layoutIcons: Record<LayoutId, LucideIcon> = { table: Rows3, board: SquareKanban, list: List, calendar: Calendar, timeline: GanttChart, gallery: LayoutGrid, chart: ChartColumn, dashboard: LayoutGrid };
const layoutLabel: Record<LayoutId, string> = { table: "Table", board: "Board", list: "List", calendar: "Calendar", timeline: "Timeline", gallery: "Gallery", chart: "Chart", dashboard: "Dashboard" };

// ---------- values ----------

const DAY = 86_400_000;
const startOfDay = (time: number) => {
    const date = new Date(time);
    return new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
};

export function dateText(iso: string, withTime = false): string {
    const time = Date.parse(iso);
    const days = Math.round((startOfDay(Date.now()) - startOfDay(time)) / DAY);
    const clock = new Date(time).toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
    const day = days === 0 ? "Today" : days === 1 ? "Yesterday" : days > 1 && days < 7 ? new Date(time).toLocaleDateString("en-US", { weekday: "long" }) : new Date(time).toLocaleDateString("en-US", { month: "short", day: "numeric" });
    return withTime ? `${day}, ${clock}` : day;
}

const choiceOf = (field: Field | undefined, value: unknown): Choice | undefined => (field?.kind === "select" ? field.choices.find((choice) => choice.id === value) : undefined);

export function Cell({ field, value }: { field: Field; value: unknown }) {
    if (value === null || value === undefined || value === "") return <span style={{ color: n.faint }}>—</span>;
    if (field.kind === "select") {
        const choice = choiceOf(field, value);
        if (!choice) return <span>{String(value)}</span>;
        return field.id === "stage" || field.id === "state" || field.id === "status" || field.id === "agent" || field.id === "checks" ? <Status tone={choice.tone}>{choice.label}</Status> : <Tag tone={choice.tone}>{choice.label}</Tag>;
    }
    if (field.kind === "date") return <span className="tabular-nums">{dateText(String(value))}</span>;
    if (field.kind === "number") {
        const number = Number(value);
        const text = field.unit === "$" ? `$${number.toFixed(number < 100 ? 2 : 0)}` : field.unit === "%" ? `${Math.round(number)}%` : field.id === "pr" || field.id === "number" ? `#${number}` : number.toLocaleString("en-US");
        return <span className="tabular-nums">{text}</span>;
    }
    return <span className="truncate">{String(value)}</span>;
}

const shownFields = (list: ListDef, max: number) => list.fields.filter((field) => field.id !== list.title && field.kind !== "text").slice(0, max);

// ---------- the frame of a view: its title, its layouts, its filters ----------

export function viewTitle(spec: ViewSpec): string {
    if (spec.title) return spec.title;
    const list = listById[spec.list];
    const group = spec.group ? fieldOf(list, spec.group)?.label.toLowerCase() : undefined;
    // "FitFight workspaces by stage, this week": the filters say which ones, before the name of the list.
    const only = (spec.filters ?? []).map((filter) => choiceOf(fieldOf(list, filter.field), filter.value)?.label).filter(Boolean);
    const name = only.length ? `${only.join(" ")} ${list.label.toLowerCase()}` : list.label;
    const when = spec.when ? `, ${whens.find((item) => item.id === spec.when)?.label.toLowerCase()}` : "";
    return `${name}${spec.layout !== list.layout && !group ? `, ${layoutLabel[spec.layout].toLowerCase()}` : ""}${group && spec.layout !== "chart" ? ` by ${group}` : ""}${when}`;
}

function Chip({ children, onRemove, active, onClick }: { children: ReactNode; onRemove?: () => void; active?: boolean; onClick?: () => void }) {
    return (
        <span className="inline-flex h-7 items-center gap-1 rounded-full pl-2.5 pr-1.5 text-[13px]" style={{ background: active ? "color-mix(in srgb, var(--theme-accent) 18%, transparent)" : n.tint, color: active ? n.text : n.soft }}>
            <button type="button" onClick={onClick} className="truncate">
                {children}
            </button>
            {onRemove ? (
                <button type="button" aria-label="Remove" onClick={onRemove} className="flex size-5 items-center justify-center rounded-full hover:bg-[var(--theme-press)]">
                    <X size={12} />
                </button>
            ) : (
                <span className="w-1" />
            )}
        </span>
    );
}

function Menu({ label, value, options, onPick }: { label: string; value?: string; options: { id: string; label: string }[]; onPick: (id: string | undefined) => void }) {
    return (
        <label className="relative inline-flex h-7 items-center gap-1 rounded-full pl-2.5 pr-2 text-[13px] hover:bg-[var(--theme-press)]" style={{ background: n.tint, color: n.soft }}>
            <span>{label}</span>
            {value ? <span style={{ color: n.text }}>{options.find((option) => option.id === value)?.label}</span> : null}
            <ChevronDown size={13} />
            <select aria-label={label} className="absolute inset-0 cursor-pointer opacity-0" value={value ?? ""} onChange={(event) => onPick(event.target.value || undefined)}>
                <option value="">None</option>
                {options.map((option) => (
                    <option key={option.id} value={option.id}>
                        {option.label}
                    </option>
                ))}
            </select>
        </label>
    );
}

export function ViewFrame({ spec, onChange, onOpen, highlight, compact = false }: { spec: ViewSpec; onChange?: (spec: ViewSpec) => void; onOpen?: (row: Row) => void; highlight?: string; compact?: boolean }) {
    const list = listById[spec.list];
    const rows = useMemo(() => rowsOfView(spec), [spec]);
    const selects = selectFields(list);
    const edit = (patch: Partial<ViewSpec>) => onChange?.({ ...spec, ...patch, title: undefined });
    return (
        <div className="flex min-h-0 flex-col">
            {compact ? null : (
                <>
                    <div className="flex items-center gap-1 border-b pb-px" style={{ borderColor: n.line }}>
                        {layoutsFor(list).map((id) => {
                            const Icon = layoutIcons[id];
                            const active = id === spec.layout;
                            return (
                                <button
                                    key={id}
                                    type="button"
                                    data-demo={`layout-${id}`}
                                    onClick={() => edit({ layout: id, group: id === "board" && !spec.group ? list.group : spec.group })}
                                    className="relative flex h-8 items-center gap-1.5 rounded-[6px] px-2 text-[13.5px] hover:bg-[var(--theme-tint)]"
                                    style={{ color: active ? n.text : n.soft }}
                                >
                                    <Icon size={15} strokeWidth={1.75} />
                                    {layoutLabel[id]}
                                    {active ? <motion.span layoutId={`under-${spec.list}`} className="absolute inset-x-1 -bottom-px h-[2px] rounded-full" style={{ background: n.text }} /> : null}
                                </button>
                            );
                        })}
                        <span className="ml-auto pr-1 text-[13px] tabular-nums" style={{ color: n.faint }}>
                            {rows.length} {rows.length === 1 ? "item" : "items"}
                        </span>
                    </div>
                    <div className="flex flex-wrap items-center gap-1.5 py-3">
                        {(spec.filters ?? []).map((filter) => {
                            const field = fieldOf(list, filter.field);
                            return (
                                <Chip key={filter.field} active onRemove={() => edit({ filters: (spec.filters ?? []).filter((item) => item.field !== filter.field) })}>
                                    {field?.label}: {choiceOf(field, filter.value)?.label ?? filter.value}
                                </Chip>
                            );
                        })}
                        {spec.when ? (
                            <Chip active onRemove={() => edit({ when: undefined })}>
                                {whens.find((when) => when.id === spec.when)?.label}
                            </Chip>
                        ) : null}
                        {spec.search ? (
                            <Chip active onRemove={() => edit({ search: undefined })}>
                                “{spec.search}”
                            </Chip>
                        ) : null}
                        {selects.length ? <Menu label="Group" value={spec.group} options={selects.map((field) => ({ id: field.id, label: field.label }))} onPick={(group) => edit({ group })} /> : null}
                        {selects
                            .filter((field) => !(spec.filters ?? []).some((filter) => filter.field === field.id))
                            .slice(0, 3)
                            .map((field) => (
                                <Menu key={field.id} label={field.label} options={field.choices} onPick={(value) => value && edit({ filters: [...(spec.filters ?? []), { field: field.id, value }] })} />
                            ))}
                        {list.date && !spec.when ? <Menu label="When" options={whens} onPick={(when) => when && edit({ when: when as ViewSpec["when"] })} /> : null}
                    </div>
                </>
            )}
            <LayoutBody spec={spec} list={list} rows={rows} onOpen={onOpen} highlight={highlight} compact={compact} />
        </div>
    );
}

function Empty() {
    return (
        <div className="rounded-[8px] px-4 py-10 text-center text-[14px]" style={{ color: n.faint, boxShadow: `inset 0 0 0 1px ${n.line}` }}>
            Nothing matches this view.
        </div>
    );
}

function LayoutBody({ spec, list, rows, onOpen, highlight, compact }: { spec: ViewSpec; list: ListDef; rows: Row[]; onOpen?: (row: Row) => void; highlight?: string; compact: boolean }) {
    if (!rows.length && spec.layout !== "calendar") return <Empty />;
    switch (spec.layout) {
        case "table":
            return <TableView list={list} rows={rows} onOpen={onOpen} highlight={highlight} compact={compact} />;
        case "board":
            return <BoardView list={list} rows={rows} group={spec.group ?? list.group} onOpen={onOpen} highlight={highlight} compact={compact} />;
        case "list":
            return <ListView list={list} rows={rows} group={spec.group} onOpen={onOpen} highlight={highlight} compact={compact} />;
        case "calendar":
            return <CalendarView list={list} rows={rows} onOpen={onOpen} highlight={highlight} compact={compact} />;
        case "timeline":
            return <TimelineView list={list} rows={rows} onOpen={onOpen} highlight={highlight} />;
        case "gallery":
            return <GalleryView list={list} rows={rows} onOpen={onOpen} highlight={highlight} />;
        case "chart":
            return <ChartView list={list} rows={rows} spec={spec} compact={compact} />;
        default:
            return <TableView list={list} rows={rows} onOpen={onOpen} highlight={highlight} compact={compact} />;
    }
}

const lit = (on: boolean) => (on ? { boxShadow: `0 0 0 2px var(--theme-accent)`, borderRadius: 6 } : undefined);

// ---------- table ----------

function TableView({ list, rows, onOpen, highlight, compact }: { list: ListDef; rows: Row[]; onOpen?: (row: Row) => void; highlight?: string; compact: boolean }) {
    const title = fieldOf(list, list.title) as Field;
    const fields = [title, ...shownFields(list, compact ? 3 : 7)];
    return (
        <div className="overflow-x-auto [scrollbar-width:thin]">
            <table className="w-full border-collapse text-[14px]">
                <thead>
                    <tr>
                        {fields.map((field) => (
                            <th key={field.id} className="h-9 whitespace-nowrap border-b px-2 text-left text-[13px] font-normal" style={{ color: n.soft, borderColor: n.line }}>
                                {field.label}
                            </th>
                        ))}
                    </tr>
                </thead>
                <tbody>
                    {rows.slice(0, compact ? 6 : 200).map((row) => (
                        <tr key={row.id} data-row={row.id} onClick={() => onOpen?.(row)} className={`${onOpen && row.opens ? "cursor-pointer" : ""} hover:bg-[var(--theme-tint)]`} style={lit(row.id === highlight)}>
                            {fields.map((field, index) => (
                                <td key={field.id} className={`h-10 max-w-[340px] truncate border-b px-2 ${index === 0 ? "font-medium" : ""}`} style={{ borderColor: n.line, color: n.text }}>
                                    <Cell field={field} value={row.values[field.id]} />
                                </td>
                            ))}
                        </tr>
                    ))}
                </tbody>
            </table>
        </div>
    );
}

// ---------- board ----------

function Card({ list, row, onOpen, highlight, fields = 3, hide }: { list: ListDef; row: Row; onOpen?: (row: Row) => void; highlight?: string; fields?: number; hide?: string }) {
    const reduce = useReducedMotion();
    return (
        <motion.button
            layout={!reduce}
            type="button"
            data-row={row.id}
            onClick={() => onOpen?.(row)}
            transition={{ duration: 0.25, ease }}
            className="flex w-full flex-col gap-2 rounded-[8px] p-3 text-left hover:brightness-110"
            style={{ background: n.raised, boxShadow: row.id === highlight ? "0 0 0 2px var(--theme-accent)" : `inset 0 0 0 1px ${n.line}, 0 1px 2px rgba(0,0,0,0.25)` }}
        >
            <span className="line-clamp-2 text-[14px] font-medium leading-[1.35]" style={{ color: n.text }}>
                {String(row.values[list.title] ?? "")}
            </span>
            <span className="flex flex-wrap items-center gap-1.5 text-[12.5px]" style={{ color: n.soft }}>
                {shownFields(list, fields + 1)
                    .filter((field) => field.id !== hide)
                    .slice(0, fields)
                    .map((field) => (
                    <Cell key={field.id} field={field} value={row.values[field.id]} />
                ))}
            </span>
        </motion.button>
    );
}

function BoardView({ list, rows, group, onOpen, highlight, compact }: { list: ListDef; rows: Row[]; group?: string; onOpen?: (row: Row) => void; highlight?: string; compact: boolean }) {
    const field = fieldOf(list, group);
    const columns: (Choice & { rows: Row[] })[] = field?.kind === "select" ? field.choices.map((choice) => ({ ...choice, rows: rows.filter((row) => row.values[field.id] === choice.id) })) : [{ id: "all", label: "All", tone: "default", rows }];
    const shown = compact ? columns.filter((column) => column.rows.length) : columns;
    return (
        <div className="flex gap-3 overflow-x-auto pb-2 [scrollbar-width:thin]">
            {shown.map((column) => (
                <div key={column.id} className="flex w-[264px] shrink-0 flex-col gap-2 rounded-[10px] p-2" style={{ background: tones[column.tone].wash }}>
                    <div className="flex h-7 items-center gap-2 px-1">
                        <Status tone={column.tone}>{column.label}</Status>
                        <span className="text-[13px] tabular-nums" style={{ color: n.faint }}>
                            {column.rows.length}
                        </span>
                    </div>
                    {column.rows.slice(0, compact ? 4 : 50).map((row) => (
                        <Card key={row.id} list={list} row={row} onOpen={onOpen} highlight={highlight} fields={compact ? 2 : 3} hide={field?.id} />
                    ))}
                    {compact && column.rows.length > 4 ? (
                        <span className="px-1 text-[12.5px]" style={{ color: n.faint }}>
                            {column.rows.length - 4} more
                        </span>
                    ) : null}
                </div>
            ))}
        </div>
    );
}

// ---------- list ----------

function ListView({ list, rows, group, onOpen, highlight, compact }: { list: ListDef; rows: Row[]; group?: string; onOpen?: (row: Row) => void; highlight?: string; compact: boolean }) {
    const field = fieldOf(list, group);
    const sections: { key: string; label?: ReactNode; rows: Row[] }[] =
        field?.kind === "select" && !compact
            ? field.choices.map((choice) => ({ key: choice.id, label: <Status tone={choice.tone}>{choice.label}</Status>, rows: rows.filter((row) => row.values[field.id] === choice.id) })).filter((section) => section.rows.length)
            : [{ key: "all", rows }];
    const date = list.date ? fieldOf(list, list.date) : undefined;
    const tags = shownFields(list, 3).filter((item) => item.kind === "select" && item.id !== group);
    return (
        <div className="flex flex-col gap-4">
            {sections.map((section) => (
                <div key={section.key}>
                    {section.label ? <div className="mb-1 flex h-8 items-center">{section.label}</div> : null}
                    {section.rows.slice(0, compact ? 5 : 100).map((row) => (
                        <button
                            key={row.id}
                            type="button"
                            data-row={row.id}
                            onClick={() => onOpen?.(row)}
                            className="flex h-10 w-full items-center gap-3 rounded-[6px] px-2 text-left hover:bg-[var(--theme-tint)]"
                            style={lit(row.id === highlight)}
                        >
                            <span className="min-w-0 flex-1 truncate text-[14.5px]" style={{ color: n.text }}>
                                {String(row.values[list.title] ?? "")}
                            </span>
                            {tags.map((tag) => (
                                <span key={tag.id} className="hidden shrink-0 @[560px]:inline-flex">
                                    <Cell field={tag} value={row.values[tag.id]} />
                                </span>
                            ))}
                            {date ? (
                                <span className="w-[92px] shrink-0 text-right text-[13px] tabular-nums" style={{ color: n.faint }}>
                                    <Cell field={date} value={row.values[date.id]} />
                                </span>
                            ) : null}
                        </button>
                    ))}
                </div>
            ))}
        </div>
    );
}

// ---------- calendar ----------

function CalendarView({ list, rows, onOpen, highlight, compact }: { list: ListDef; rows: Row[]; onOpen?: (row: Row) => void; highlight?: string; compact: boolean }) {
    const dateField = list.date ?? list.fields.find((field) => field.kind === "date")?.id;
    const tone = selectFields(list)[0];
    const [month, setMonth] = useState(() => {
        const now = new Date();
        return new Date(now.getFullYear(), now.getMonth(), 1).getTime();
    });
    const first = new Date(month);
    const lead = (first.getDay() + 6) % 7;
    const start = month - lead * DAY;
    const weeks = Math.ceil((lead + new Date(first.getFullYear(), first.getMonth() + 1, 0).getDate()) / 7);
    const today = startOfDay(Date.now());
    const byDay = new Map<number, Row[]>();
    for (const row of rows) {
        const value = dateField ? row.values[dateField] : null;
        if (typeof value !== "string") continue;
        const day = startOfDay(Date.parse(value));
        byDay.set(day, [...(byDay.get(day) ?? []), row]);
    }
    const max = compact ? 2 : 3;
    return (
        <div>
            <div className="mb-2 flex items-center gap-2">
                <span className="text-[15px] font-semibold" style={{ color: n.text }}>
                    {first.toLocaleDateString("en-US", { month: "long", year: "numeric" })}
                </span>
                <span className="ml-auto flex gap-1">
                    {[
                        ["‹", -1],
                        ["Today", 0],
                        ["›", 1],
                    ].map(([label, step]) => (
                        <button
                            key={label}
                            type="button"
                            onClick={() => {
                                const date = step === 0 ? new Date() : new Date(first.getFullYear(), first.getMonth() + Number(step), 1);
                                setMonth(new Date(date.getFullYear(), date.getMonth(), 1).getTime());
                            }}
                            className="h-7 rounded-[6px] px-2 text-[13px] hover:bg-[var(--theme-tint)]"
                            style={{ color: n.soft }}
                        >
                            {label}
                        </button>
                    ))}
                </span>
            </div>
            <div className="grid grid-cols-7 overflow-hidden rounded-[8px]" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                {["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].map((day) => (
                    <div key={day} className="h-8 border-b px-2 text-[12.5px] leading-8" style={{ color: n.faint, borderColor: n.line }}>
                        {day}
                    </div>
                ))}
                {Array.from({ length: weeks * 7 }, (_, index) => {
                    const day = startOfDay(start + index * DAY + 3_600_000 * 3);
                    const inMonth = new Date(day).getMonth() === first.getMonth();
                    const items = byDay.get(day) ?? [];
                    return (
                        <div key={day} className={`${compact ? "min-h-[64px]" : "min-h-[104px]"} border-b border-r p-1.5`} style={{ borderColor: n.line, background: inMonth ? undefined : "rgba(0,0,0,0.12)" }}>
                            <div className="mb-1 flex justify-end">
                                <span className="flex h-6 min-w-6 items-center justify-center rounded-full px-1 text-[12.5px] tabular-nums" style={day === today ? { background: "#EB5757", color: "#fff" } : { color: inMonth ? n.soft : n.faint }}>
                                    {new Date(day).getDate()}
                                </span>
                            </div>
                            <div className="flex flex-col gap-1">
                                {items.slice(0, max).map((row) => {
                                    const choice = tone ? choiceOf(tone, row.values[tone.id]) : undefined;
                                    return (
                                        <button
                                            key={row.id}
                                            type="button"
                                            data-row={row.id}
                                            onClick={() => onOpen?.(row)}
                                            className="truncate rounded-[4px] px-1.5 py-0.5 text-left text-[12px] hover:brightness-125"
                                            style={{ background: tones[choice?.tone ?? "default"].fill, color: "rgba(255,255,255,0.9)", ...(row.id === highlight ? { boxShadow: "0 0 0 2px var(--theme-accent)" } : {}) }}
                                        >
                                            {String(row.values[list.title] ?? "")}
                                        </button>
                                    );
                                })}
                                {items.length > max ? (
                                    <span className="px-1 text-[11.5px]" style={{ color: n.faint }}>
                                        {items.length - max} more
                                    </span>
                                ) : null}
                            </div>
                        </div>
                    );
                })}
            </div>
        </div>
    );
}

// ---------- timeline ----------

function TimelineView({ list, rows, onOpen, highlight }: { list: ListDef; rows: Row[]; onOpen?: (row: Row) => void; highlight?: string }) {
    const startField = list.fields.find((field) => field.kind === "date" && field.id !== list.end)?.id ?? list.date;
    const endField = list.end;
    const spans = rows
        .map((row) => {
            const from = Date.parse(String(row.values[startField ?? ""] ?? ""));
            const to = Date.parse(String(row.values[endField ?? ""] ?? "")) || Date.now();
            return { row, from, to: Math.max(to, from + DAY / 2) };
        })
        .filter((span) => !Number.isNaN(span.from))
        .sort((a, b) => a.from - b.from);
    if (!spans.length) return <Empty />;
    const first = startOfDay(Math.min(...spans.map((span) => span.from))) - DAY;
    const last = startOfDay(Math.max(Date.now(), ...spans.map((span) => span.to))) + 2 * DAY;
    const days = Math.round((last - first) / DAY);
    const pct = (time: number) => ((time - first) / (last - first)) * 100;
    const tone = selectFields(list)[0];
    return (
        <div className="overflow-x-auto [scrollbar-width:thin]">
            <div className="min-w-[720px]">
                <div className="relative ml-[220px] h-8 border-b" style={{ borderColor: n.line }}>
                    {Array.from({ length: days }, (_, index) => {
                        const day = first + index * DAY;
                        const show = index % Math.ceil(days / 12) === 0;
                        return show ? (
                            <span key={index} className="absolute top-2 -translate-x-1/2 text-[11.5px] tabular-nums" style={{ left: `${pct(day)}%`, color: n.faint }}>
                                {new Date(day).toLocaleDateString("en-US", { month: "short", day: "numeric" })}
                            </span>
                        ) : null;
                    })}
                </div>
                <div className="relative">
                    <div className="pointer-events-none absolute inset-y-0 left-[220px] right-0">
                        <div className="absolute inset-y-0 w-px" style={{ left: `${pct(Date.now())}%`, background: "#EB5757" }} />
                    </div>
                    {spans.map(({ row, from, to }) => {
                        const choice = tone ? choiceOf(tone, row.values[tone.id]) : undefined;
                        return (
                            <button key={row.id} type="button" data-row={row.id} onClick={() => onOpen?.(row)} className="flex h-9 w-full items-center hover:bg-[var(--theme-tint)]" style={lit(row.id === highlight)}>
                                <span className="w-[220px] shrink-0 truncate px-2 text-left text-[13.5px]" style={{ color: n.text }}>
                                    {String(row.values[list.title] ?? "")}
                                </span>
                                <span className="relative h-full flex-1">
                                    <span className="absolute top-2 h-5 rounded-[5px]" style={{ left: `${pct(from)}%`, width: `${Math.max(pct(to) - pct(from), 0.8)}%`, background: tones[choice?.tone ?? "blue"].fill, boxShadow: `inset 0 0 0 1px ${tones[choice?.tone ?? "blue"].dot}55` }} />
                                </span>
                            </button>
                        );
                    })}
                </div>
            </div>
        </div>
    );
}

// ---------- gallery ----------

function Meter({ label, value }: { label: string; value: number }) {
    const tone = value > 85 ? "#EE6F66" : value > 60 ? "#E2B455" : "#64B886";
    return (
        <div>
            <div className="mb-1 flex justify-between text-[12.5px]" style={{ color: n.soft }}>
                <span>{label}</span>
                <span className="tabular-nums">{Math.round(value)}%</span>
            </div>
            <div className="h-1.5 overflow-hidden rounded-full" style={{ background: n.tint }}>
                <motion.div initial={{ width: 0 }} animate={{ width: `${value}%` }} transition={{ duration: 0.6, ease }} className="h-full rounded-full" style={{ background: tone }} />
            </div>
        </div>
    );
}

function GalleryView({ list, rows, onOpen, highlight }: { list: ListDef; rows: Row[]; onOpen?: (row: Row) => void; highlight?: string }) {
    const meters = list.fields.filter((field) => field.kind === "number" && field.unit === "%");
    return (
        <div className="grid grid-cols-[repeat(auto-fill,minmax(240px,1fr))] gap-3">
            {rows.slice(0, 60).map((row) => (
                <button
                    key={row.id}
                    type="button"
                    data-row={row.id}
                    onClick={() => onOpen?.(row)}
                    className="flex flex-col gap-3 rounded-[10px] p-4 text-left hover:brightness-110"
                    style={{ background: n.raised, boxShadow: row.id === highlight ? "0 0 0 2px var(--theme-accent)" : `inset 0 0 0 1px ${n.line}` }}
                >
                    <span className="text-[15px] font-semibold" style={{ color: n.text }}>
                        {String(row.values[list.title] ?? "")}
                    </span>
                    <span className="flex flex-wrap gap-1.5">
                        {selectFields(list)
                            .slice(0, 3)
                            .map((field) => (
                                <Cell key={field.id} field={field} value={row.values[field.id]} />
                            ))}
                    </span>
                    {meters.length ? (
                        <span className="flex flex-col gap-2.5">
                            {meters.map((field) => (
                                <Meter key={field.id} label={field.label} value={Number(row.values[field.id] ?? 0)} />
                            ))}
                        </span>
                    ) : (
                        <span className="text-[12.5px]" style={{ color: n.faint }}>
                            {list.fields
                                .filter((field) => field.kind === "date" || field.kind === "number")
                                .slice(0, 2)
                                .map((field) => (
                                    <span key={field.id} className="mr-3">
                                        {field.label} <Cell field={field} value={row.values[field.id]} />
                                    </span>
                                ))}
                        </span>
                    )}
                </button>
            ))}
        </div>
    );
}

// ---------- chart ----------

type Bucket = { key: string; label: string; parts: { series: string; value: number }[] };

export function bucketsOf(list: ListDef, rows: Row[], spec: ViewSpec): { buckets: Bucket[]; series: Choice[]; unit?: string; measure: string } {
    const measureField = list.measure ? fieldOf(list, list.measure) : undefined;
    const measure = measureField?.kind === "number" ? measureField : undefined;
    const value = (row: Row) => (measure ? Number(row.values[measure.id] ?? 0) : 1);
    const seriesField = list.series ? fieldOf(list, list.series) : undefined;
    const series: Choice[] = seriesField?.kind === "select" && seriesField.id !== spec.group ? seriesField.choices : [{ id: "all", label: measure?.label ?? "Count", tone: "blue" }];
    const seriesOf = (row: Row) => (series.length > 1 && seriesField ? String(row.values[seriesField.id]) : "all");
    const groupField = fieldOf(list, spec.group);
    let buckets: Bucket[];
    if (groupField?.kind === "select") {
        buckets = groupField.choices.map((choice) => ({ key: choice.id, label: choice.label, parts: [] }));
        const at = new Map(buckets.map((bucket) => [bucket.key, bucket]));
        for (const row of rows) at.get(String(row.values[groupField.id]))?.parts.push({ series: seriesOf(row), value: value(row) });
    } else {
        const dateField = list.date;
        const times = rows.map((row) => Date.parse(String(row.values[dateField ?? ""] ?? ""))).filter((time) => !Number.isNaN(time));
        const [from, to] = spec.when ? rangeOf(spec.when) : [startOfDay(Math.min(...times, Date.now() - 13 * DAY)), startOfDay(Date.now()) + DAY];
        const lastDay = Math.min(to, startOfDay(Date.now()) + DAY);
        buckets = [];
        for (let day = startOfDay(from + 3_600_000 * 3); day < lastDay; day = startOfDay(day + DAY + 3_600_000 * 3)) buckets.push({ key: String(day), label: new Date(day).toLocaleDateString("en-US", { month: "short", day: "numeric" }), parts: [] });
        const at = new Map(buckets.map((bucket) => [bucket.key, bucket]));
        for (const row of rows) {
            const time = Date.parse(String(row.values[dateField ?? ""] ?? ""));
            if (!Number.isNaN(time)) at.get(String(startOfDay(time)))?.parts.push({ series: seriesOf(row), value: value(row) });
        }
    }
    return { buckets, series, unit: measure?.unit, measure: measure?.label ?? "Count" };
}

const money = (value: number, unit?: string) => (unit === "$" ? `$${value >= 1000 ? `${(value / 1000).toFixed(1)}k` : Math.round(value)}` : unit === "%" ? `${Math.round(value)}%` : Math.round(value).toLocaleString("en-US"));

function ChartView({ list, rows, spec, compact }: { list: ListDef; rows: Row[]; spec: ViewSpec; compact: boolean }) {
    const { buckets, series, unit, measure } = useMemo(() => bucketsOf(list, rows, spec), [list, rows, spec]);
    const [hover, setHover] = useState<number | null>(null);
    const totals = buckets.map((bucket) => bucket.parts.reduce((sum, part) => sum + part.value, 0));
    const max = Math.max(1, ...totals);
    const step = max > 400 ? 100 : max > 150 ? 50 : max > 40 ? 10 : max > 8 ? 2 : 1;
    const top = Math.ceil(max / step) * step;
    const ticks = [0, 0.25, 0.5, 0.75, 1].map((part) => part * top);
    const height = compact ? 150 : 260;
    const sum = totals.reduce((a, b) => a + b, 0);
    return (
        <div>
            <div className="mb-3 flex flex-wrap items-baseline gap-x-5 gap-y-1">
                <span className="text-[26px] font-semibold tabular-nums tracking-[-0.02em]" style={{ color: n.text }}>
                    {money(sum, unit)}
                </span>
                <span className="text-[13px]" style={{ color: n.soft }}>
                    {measure === "Count" ? "in all" : `${measure.toLowerCase()} in all`}
                </span>
                {series.length > 1 ? (
                    <span className="ml-auto flex gap-3 text-[12.5px]" style={{ color: n.soft }}>
                        {series.map((item) => (
                            <span key={item.id} className="flex items-center gap-1.5">
                                <span className="size-2 rounded-[2px]" style={{ background: tones[item.tone].dot }} />
                                {item.label}
                            </span>
                        ))}
                    </span>
                ) : null}
            </div>
            <div className="relative flex gap-2" style={{ height }}>
                <div className="relative w-10 shrink-0">
                    {ticks.map((tick) => (
                        <span key={tick} className="absolute right-0 -translate-y-1/2 text-[11px] tabular-nums" style={{ bottom: `${(tick / top) * 100}%`, color: n.faint, transform: "translateY(50%)" }}>
                            {money(tick, unit)}
                        </span>
                    ))}
                </div>
                <div className="relative flex-1">
                    {ticks.map((tick) => (
                        <div key={tick} className="absolute inset-x-0 h-px" style={{ bottom: `${(tick / top) * 100}%`, background: n.line }} />
                    ))}
                    <div className="absolute inset-0 flex items-end gap-[3px]">
                        {buckets.map((bucket, index) => (
                            <div key={bucket.key} className="relative flex h-full flex-1 flex-col justify-end" onMouseEnter={() => setHover(index)} onMouseLeave={() => setHover(null)}>
                                {series.map((item, seriesIndex) => {
                                    const value = bucket.parts.filter((part) => item.id === "all" || part.series === item.id).reduce((sum, part) => sum + part.value, 0);
                                    return value ? (
                                        <motion.div
                                            key={item.id}
                                            initial={{ height: 0 }}
                                            animate={{ height: `${(value / top) * 100}%` }}
                                            transition={{ duration: 0.5, ease, delay: index * 0.012 }}
                                            className={seriesIndex === series.length - 1 || item.id === "all" ? "rounded-t-[3px]" : ""}
                                            style={{ background: tones[item.tone].dot, opacity: hover === null || hover === index ? 0.92 : 0.45 }}
                                        />
                                    ) : null;
                                })}
                                {hover === index ? (
                                    <div className="pointer-events-none absolute bottom-full left-1/2 z-10 mb-2 -translate-x-1/2 whitespace-nowrap rounded-[6px] px-2.5 py-1.5 text-[12px]" style={{ background: n.raised, color: n.text, boxShadow: `inset 0 0 0 1px ${n.line}, 0 8px 24px rgba(0,0,0,0.4)` }}>
                                        <div className="font-medium">{bucket.label}</div>
                                        {series.map((item) => {
                                            const value = bucket.parts.filter((part) => item.id === "all" || part.series === item.id).reduce((sum, part) => sum + part.value, 0);
                                            return (
                                                <div key={item.id} className="tabular-nums" style={{ color: n.soft }}>
                                                    {item.label}: {money(value, unit)}
                                                </div>
                                            );
                                        })}
                                    </div>
                                ) : null}
                            </div>
                        ))}
                    </div>
                </div>
            </div>
            <div className="ml-12 mt-1.5 flex gap-[3px]">
                {buckets.map((bucket, index) => (
                    <span key={bucket.key} className="flex flex-1 justify-center overflow-visible whitespace-nowrap text-[11px]" style={{ color: n.faint }}>
                        {buckets.length <= 10 || index % Math.ceil(buckets.length / (compact ? 4 : 8)) === 0 ? bucket.label : ""}
                    </span>
                ))}
            </div>
        </div>
    );
}

// ---------- a dashboard of tiles ----------

export function statOf(tile: Extract<Tile, { kind: "stat" }>): { value: number; unit?: string } {
    const rows = rowsOfView({ list: tile.list, filters: tile.filters, when: tile.when });
    if (!tile.sum) return { value: rows.length };
    const field = fieldOf(listById[tile.list], tile.sum);
    return { value: rows.reduce((total, row) => total + Number(row.values[tile.sum ?? ""] ?? 0), 0), unit: field?.kind === "number" ? field.unit : undefined };
}

export function BoardScreen({ board, onOpen, onOpenView }: { board: Board; onOpen?: (row: Row) => void; onOpenView?: (spec: ViewSpec) => void }) {
    const stats = board.tiles.filter((tile): tile is Extract<Tile, { kind: "stat" }> => tile.kind === "stat");
    const others = board.tiles.filter((tile) => tile.kind !== "stat");
    return (
        <div className="flex flex-col gap-4">
            {stats.length ? (
                <div className="grid grid-cols-[repeat(auto-fit,minmax(170px,1fr))] gap-3">
                    {stats.map((tile, index) => {
                        const { value, unit } = statOf(tile);
                        return (
                            <motion.button
                                key={`${tile.label}-${index}`}
                                type="button"
                                initial={{ opacity: 0, y: 6 }}
                                animate={{ opacity: 1, y: 0 }}
                                transition={{ duration: 0.3, ease, delay: index * 0.05 }}
                                onClick={() => onOpenView?.({ list: tile.list, layout: listById[tile.list].layout, filters: tile.filters, when: tile.when, group: listById[tile.list].group })}
                                className="flex flex-col gap-1 rounded-[10px] p-4 text-left hover:brightness-110"
                                style={{ background: n.raised, boxShadow: `inset 0 0 0 1px ${n.line}` }}
                            >
                                <span className="text-[13px]" style={{ color: n.soft }}>
                                    {tile.label}
                                </span>
                                <span className="text-[30px] font-semibold tabular-nums leading-tight tracking-[-0.02em]" style={{ color: n.text }}>
                                    {money(value, unit)}
                                </span>
                            </motion.button>
                        );
                    })}
                </div>
            ) : null}
            <div className="grid grid-cols-1 gap-4 @[900px]:grid-cols-2">
                {others.map((tile, index) =>
                    tile.kind === "text" ? (
                        <p key={index} className="text-[15px] leading-[1.55] @[900px]:col-span-2" style={{ color: n.soft }}>
                            {tile.text}
                        </p>
                    ) : tile.kind === "view" ? (
                        <motion.section
                            key={index}
                            initial={{ opacity: 0, y: 8 }}
                            animate={{ opacity: 1, y: 0 }}
                            transition={{ duration: 0.35, ease, delay: 0.1 + index * 0.06 }}
                            className={`min-w-0 rounded-[10px] p-4 ${tile.wide || tile.spec.layout === "board" || tile.spec.layout === "calendar" || tile.spec.layout === "timeline" ? "@[900px]:col-span-2" : ""}`}
                            style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}
                        >
                            <button type="button" onClick={() => onOpenView?.(tile.spec)} className="mb-3 flex items-center gap-2 text-[15px] font-semibold hover:underline" style={{ color: n.text }}>
                                {(() => {
                                    const Icon = layoutIcons[tile.spec.layout];
                                    return <Icon size={15} strokeWidth={1.75} style={{ color: n.soft }} />;
                                })()}
                                {viewTitle(tile.spec)}
                            </button>
                            <ViewFrame spec={tile.spec} onOpen={onOpen} compact />
                        </motion.section>
                    ) : null,
                )}
            </div>
        </div>
    );
}
