"use client";

// The grid of the rows page. It looks like the kit's Grid (the type under each name, rows of one height, only the rows
// in view drawn) and adds what editing needs: a cell cursor that the keys move, an editor in the cell, the arrow of a
// foreign key, thumbnails of the files a cell holds (16.4), a row that can unfold in place, and the refusal of a
// read-only table next to the cell that was tried.

import { ArrowUpRight, KeyRound, Lock } from "lucide-react";
import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import type { PgColumn } from "../../data";
import { CellValue, Empty, Null, Working, Button, fmt, floatShadow, g, mono, stroke } from "../../kit";
import { columnWidth, editText, enumOf, fileIn, isNumeric, readTyped, type FileInCell } from "./logic";
import { useRows, type GridEntry } from "./model";

export type Density = "dense" | "calm" | "roomy";
export const rowHeightOf: Record<Density, number> = { dense: 28, calm: 36, roomy: 42 };
const headHeightOf: Record<Density, number> = { dense: 40, calm: 46, roomy: 50 };
const fade = "linear-gradient(to right, #000 calc(100% - 18px), transparent)";
const statusEdge = { new: g.green, deleted: g.red, changed: g.changedText } as const;

/** Long text that a click opens in full: the wide text columns, or any text longer than a cell. */
export function opensInFull(column: PgColumn, value: unknown): boolean {
    if (column.type === "jsonb" || column.holds === "base64-image" || column.holds === "storage-key") return true;
    return typeof value === "string" && column.type === "text" && value.length > 48;
}

/** The short label of a file in a cell: its kind, its size in pixels, its weight. Parts are spaced, not dotted. */
export function FileLabel({ file, className = "" }: { file: FileInCell; className?: string }) {
    return (
        <span className={`inline-flex min-w-0 items-center gap-1.5 text-[11.5px] ${className}`} style={{ color: g.mute }}>
            <span style={{ color: g.soft }}>{file.format}</span>
            {file.width ? <span className="tabular-nums">{`${file.width}×${file.height}`}</span> : null}
            <span className="tabular-nums">{fmt.bytes(file.bytes)}</span>
            {file.base64 ? (
                <span className="rounded-[4px] px-1 text-[10.5px] leading-[15px]" style={{ background: "rgba(143,184,232,0.13)", color: "#A9C7EC" }}>
                    base64
                </span>
            ) : null}
        </span>
    );
}

/** A bigger picture of a thumbnail, on hover (16.4). */
function Peek({ file, anchor }: { file: FileInCell; anchor: DOMRect }) {
    const width = 220;
    const left = Math.min(anchor.left, window.innerWidth - width - 12);
    const below = anchor.bottom + 8;
    const top = below + 230 > window.innerHeight ? anchor.top - 238 : below;
    return createPortal(
        <div className="pointer-events-none fixed z-[160] overflow-hidden rounded-[12px] p-1.5" style={{ left, top, width, background: g.menu, boxShadow: floatShadow }}>
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={file.src} alt="" width={file.width ?? 208} height={file.height ?? 180} className="block h-auto max-h-[180px] w-full rounded-[8px] object-cover" style={{ imageRendering: file.base64 ? "pixelated" : undefined, aspectRatio: file.width && file.height ? `${file.width} / ${file.height}` : undefined }} />
            <div className="px-1.5 pb-0.5 pt-1.5">
                <FileLabel file={file} />
                {file.bucket ? (
                    <div className={`${mono} mt-0.5 truncate text-[11px]`} style={{ color: g.mute }}>
                        in {file.bucket}
                    </div>
                ) : null}
            </div>
        </div>,
        document.body,
    );
}

function Thumb({ file, size }: { file: FileInCell; size: number }) {
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
    useEffect(() => () => void (timer.current && clearTimeout(timer.current)), []);
    const wide = file.width && file.height ? file.width / file.height : 1;
    return (
        <span
            className="relative shrink-0 overflow-hidden rounded-[5px]"
            style={{ width: Math.round(size * Math.min(1.6, Math.max(1, wide))), height: size, background: g.raised, boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.06)" }}
            onMouseEnter={(event) => {
                const rect = event.currentTarget.getBoundingClientRect();
                timer.current = setTimeout(() => setAnchor(rect), 220);
            }}
            onMouseLeave={() => {
                if (timer.current) clearTimeout(timer.current);
                setAnchor(null);
            }}
        >
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={file.src} alt="" width={size} height={size} loading="lazy" className="size-full object-cover" style={{ imageRendering: file.base64 ? "pixelated" : undefined }} />
            {anchor ? <Peek file={file} anchor={anchor} /> : null}
        </span>
    );
}

/** One cell, drawn by what it holds. */
export function GridCell({ entry, column, density }: { entry: GridEntry; column: PgColumn; density: Density }) {
    const m = useRows();
    const value = entry.row[column.name];
    if (entry.status === "new" && value === undefined) {
        if (column.default)
            return (
                <span className={`${mono} text-[11.5px] italic`} style={{ color: g.faint }}>
                    {column.default.replace(/::[\w ]+$/, "")}
                </span>
            );
        return column.nullable ? (
            <Null />
        ) : (
            <span className="text-[12px] italic" style={{ color: g.mute }}>
                required
            </span>
        );
    }
    if (value === null || value === undefined) return <Null />;
    const file = fileIn(value, column);
    if (file) {
        return (
            <span className="flex min-w-0 items-center gap-2">
                <Thumb file={file} size={density === "dense" ? 18 : 22} />
                {file.base64 ? <FileLabel file={file} /> : <span className={`${mono} min-w-0 overflow-hidden whitespace-nowrap text-[12px]`} style={{ color: g.soft }}>{String(value)}</span>}
            </span>
        );
    }
    if (column.holds === "vector")
        return (
            <span className={`${mono} text-[12px]`} style={{ color: g.mute }}>
                {String(value)}
            </span>
        );
    if (column.references) {
        return (
            <span className="flex min-w-0 items-center gap-1">
                <span className="min-w-0 flex-1 overflow-hidden whitespace-nowrap" style={{ maskImage: fade, WebkitMaskImage: fade }}>
                    <CellValue value={value} type={column.type} />
                </span>
                <button
                    type="button"
                    aria-label={`Open the ${column.references.table} row`}
                    title={`Open the ${column.references.table} row on the right`}
                    onMouseDown={(event) => event.stopPropagation()}
                    onClick={(event) => {
                        event.stopPropagation();
                        m.select(entry.key, column.name);
                        m.follow(column.name, value, true, entry.key);
                    }}
                    className="ml-auto inline-flex size-5 shrink-0 items-center justify-center rounded-[5px] text-[var(--mute)] transition-colors duration-150 hover:bg-white/[0.1] hover:text-[var(--text)]"
                >
                    <ArrowUpRight size={13} strokeWidth={stroke} aria-hidden />
                </button>
            </span>
        );
    }
    return <CellValue value={value} type={column.type} />;
}

/** The editor in a cell: Return keeps, Tab keeps and moves on, Escape leaves. An enum picks from its labels. */
function CellEditor({ entry, column, onDone }: { entry: GridEntry; column: PgColumn; onDone: (move: 0 | 1 | -1) => void }) {
    const m = useRows();
    const named = enumOf(column, m.enums);
    const [text, setText] = useState(() => editText(entry.row[column.name], column));
    const [error, setError] = useState<string | null>(null);
    const [pick, setPick] = useState(() => Math.max(0, named?.labels.indexOf(String(entry.row[column.name])) ?? 0));
    const input = useRef<HTMLInputElement>(null);
    // Return or Tab ends the edit; the blur that follows must not keep it a second time.
    const done = useRef(false);
    useEffect(() => {
        input.current?.focus();
        input.current?.select();
    }, []);
    const finish = (move: 0 | 1 | -1) => {
        done.current = true;
        onDone(move);
    };
    const keep = (typed: string, move: 0 | 1 | -1) => {
        if (done.current) return;
        const read = readTyped(typed, column, m.enums);
        if ("error" in read) {
            setError(read.error);
            return;
        }
        m.setCell(entry.key, column.name, read.value);
        finish(move);
    };
    if (named) {
        return (
            <div
                role="listbox"
                aria-label={`${column.name}: pick a value`}
                tabIndex={-1}
                ref={(element) => element?.focus()}
                onKeyDown={(event) => {
                    event.stopPropagation();
                    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
                        event.preventDefault();
                        setPick((index) => (index + (event.key === "ArrowDown" ? 1 : -1) + named.labels.length) % named.labels.length);
                    } else if (event.key === "Enter" || event.key === "Tab") {
                        event.preventDefault();
                        keep(named.labels[pick], event.key === "Tab" ? (event.shiftKey ? -1 : 1) : 0);
                    } else if (event.key === "Escape") finish(0);
                }}
                className="absolute left-0 top-[calc(100%+2px)] z-30 w-[180px] rounded-[10px] p-1 outline-none"
                style={{ background: g.menu, boxShadow: floatShadow }}
            >
                {named.labels.map((label, index) => (
                    <button
                        key={label}
                        type="button"
                        role="option"
                        aria-selected={index === pick}
                        onMouseDown={(event) => event.preventDefault()}
                        onClick={() => keep(label, 0)}
                        className="flex h-7 w-full items-center rounded-[7px] px-2 text-left text-[12.5px]"
                        style={{ background: index === pick ? "rgba(255,255,255,0.09)" : undefined, color: g.text }}
                    >
                        {label}
                    </button>
                ))}
            </div>
        );
    }
    const typed = isNumeric(column) || column.type === "uuid" || column.type.startsWith("timestamp") || column.type === "date";
    return (
        <>
            <input
                ref={input}
                aria-label={`Edit ${column.name}`}
                name={column.name}
                autoComplete="off"
                value={text}
                spellCheck={false}
                onChange={(event) => {
                    setText(event.target.value);
                    setError(null);
                }}
                onKeyDown={(event) => {
                    event.stopPropagation();
                    if (event.key === "Enter") {
                        event.preventDefault();
                        keep(text, 0);
                    } else if (event.key === "Tab") {
                        event.preventDefault();
                        keep(text, event.shiftKey ? -1 : 1);
                    } else if (event.key === "Escape") {
                        event.preventDefault();
                        finish(0);
                    } else if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "s") {
                        event.preventDefault();
                        keep(text, 0);
                        setTimeout(() => m.requestSend(), 0);
                    }
                }}
                onBlur={() => {
                    if (done.current) return;
                    const read = readTyped(text, column, m.enums);
                    if ("error" in read) finish(0);
                    else keep(text, 0);
                }}
                className={`absolute inset-0 z-20 rounded-[6px] px-2.5 outline-none ${typed ? `${mono} text-[12px]` : "text-[13px]"} ${isNumeric(column) ? "text-right" : ""}`}
                style={{ background: "#2E2E2C", color: g.text, boxShadow: `inset 0 0 0 1.5px ${error ? g.red : "rgba(237,236,234,0.55)"}` }}
            />
            {error ? (
                <span role="alert" className="absolute left-0 top-[calc(100%+3px)] z-30 whitespace-nowrap rounded-[7px] px-2 py-1 text-[12px]" style={{ background: g.menu, color: g.red, boxShadow: floatShadow }}>
                    {error}
                </span>
            ) : null}
        </>
    );
}

/** The refusal of a read-only table, next to the cell that was tried (12.3). */
export function Refusal({ text, onClose }: { text: string; onClose: () => void }) {
    return (
        <div role="alert" className="flex w-[360px] items-start gap-2.5 rounded-[11px] px-3 py-2.5 text-[12.5px] leading-[1.5]" style={{ background: g.menu, boxShadow: floatShadow, color: g.text }}>
            <Lock size={14} strokeWidth={stroke} className="mt-[2px] shrink-0" style={{ color: g.apricot }} aria-hidden />
            <span className="min-w-0 flex-1">{text}</span>
            <button type="button" onClick={onClose} className="shrink-0 rounded-md px-1.5 text-[12px] text-[var(--mute)] hover:text-[var(--text)]">
                OK
            </button>
        </div>
    );
}

export function RowsGrid({
    density = "calm",
    numbered = false,
    stickyFirst = false,
    expanded = null,
    rowActions,
    className = "",
}: {
    density?: Density;
    numbered?: boolean;
    stickyFirst?: boolean;
    /** A row unfolded in place, with what to draw under it. */
    expanded?: { key: string; content: React.ReactNode } | null;
    /** What waits for the hover of a row, at its right end. */
    rowActions?: (entry: GridEntry) => React.ReactNode;
    className?: string;
}) {
    const m = useRows();
    const { table, entries, cursor, editing, notice } = m;
    const rowHeight = rowHeightOf[density];
    const headHeight = headHeightOf[density];
    const columns = table.columns;
    const widths = useMemo(() => columns.map((column) => columnWidth(table, column)), [table, columns]);
    const lefts = useMemo(() => widths.map((_, index) => widths.slice(0, index).reduce((sum, value) => sum + value, 0)), [widths]);
    const gutter = numbered ? 52 : 14;
    const width = gutter + widths.reduce((sum, value) => sum + value, 0) + 16;
    const selected = useMemo(() => new Set(m.selected), [m.selected]);
    const primary = new Set(table.primaryKey ?? []);

    const scroller = useRef<HTMLDivElement>(null);
    const [view, setView] = useState({ top: 0, left: 0, height: 800, width: 900 });
    useLayoutEffect(() => {
        const element = scroller.current;
        if (!element) return;
        const update = () => setView({ top: element.scrollTop, left: element.scrollLeft, height: element.clientHeight, width: element.clientWidth });
        update();
        element.addEventListener("scroll", update, { passive: true });
        const observer = new ResizeObserver(update);
        observer.observe(element);
        return () => {
            element.removeEventListener("scroll", update);
            observer.disconnect();
        };
    }, []);

    // A row unfolded in place pushes the rows under it down by its measured height.
    const unfolded = expanded ? entries.findIndex((entry) => entry.key === expanded.key) : -1;
    const fold = useRef<HTMLDivElement>(null);
    const [extra, setExtra] = useState(0);
    useLayoutEffect(() => {
        const element = fold.current;
        if (!element) {
            setExtra(0);
            return;
        }
        const measure = () => setExtra(element.offsetHeight);
        measure();
        const observer = new ResizeObserver(measure);
        observer.observe(element);
        return () => observer.disconnect();
    }, [unfolded, expanded?.key]);
    const shift = unfolded >= 0 ? extra : 0;
    const topOf = (index: number) => index * rowHeight + (unfolded >= 0 && index > unfolded ? shift : 0);
    const indexAt = (y: number) => {
        if (unfolded >= 0 && y > (unfolded + 1) * rowHeight) return y < (unfolded + 1) * rowHeight + shift ? unfolded : Math.floor((y - shift) / rowHeight);
        return Math.floor(y / rowHeight);
    };
    const bodyHeight = entries.length * rowHeight + shift;
    const first = Math.max(0, indexAt(view.top - headHeight) - 12);
    const last = Math.min(entries.length, indexAt(view.top + view.height) + 12);

    useEffect(() => {
        if (entries.length && last >= entries.length - 30 && m.more) m.loadMore();
    }, [last, entries.length, m]);

    // Keyboard moves keep the cursor in view.
    const cursorIndex = cursor ? entries.findIndex((entry) => entry.key === cursor.key) : -1;
    const cursorColumn = cursor ? columns.findIndex((column) => column.name === cursor.column) : -1;
    useEffect(() => {
        const element = scroller.current;
        if (!element || cursorIndex < 0) return;
        const top = headHeight + topOf(cursorIndex);
        if (top - headHeight < element.scrollTop) element.scrollTop = top - headHeight;
        else if (top + rowHeight > element.scrollTop + element.clientHeight) element.scrollTop = top + rowHeight - element.clientHeight;
        if (cursorColumn >= 0) {
            const left = gutter + lefts[cursorColumn];
            const pinned = stickyFirst ? gutter + widths[0] : gutter;
            if (left < element.scrollLeft + pinned && !(stickyFirst && cursorColumn === 0)) element.scrollLeft = left - pinned;
            else if (left + widths[cursorColumn] > element.scrollLeft + element.clientWidth) element.scrollLeft = left + widths[cursorColumn] - element.clientWidth + 16;
        }
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [cursorIndex, cursorColumn]);

    const onKeyDown = (event: React.KeyboardEvent<HTMLDivElement>) => {
        if (event.target !== event.currentTarget) return;
        const move = (rows: number, cols: number) => {
            event.preventDefault();
            m.moveCursor(rows, cols);
        };
        switch (event.key) {
            case "ArrowDown":
                return move(1, 0);
            case "ArrowUp":
                return move(-1, 0);
            case "ArrowRight":
                return move(0, 1);
            case "ArrowLeft":
                return move(0, -1);
            case "Tab":
                return move(0, event.shiftKey ? -1 : 1);
            case "Enter":
                event.preventDefault();
                if (cursor) m.startEdit(cursor);
                return;
            case " ":
                event.preventDefault();
                if (cursor) {
                    m.setOpen(true);
                    const column = columns[cursorColumn];
                    const value = cursorIndex >= 0 ? entries[cursorIndex].row[cursor.column] : undefined;
                    if (column && value !== undefined && value !== null && fileIn(value, column)) m.setViewer(!m.viewer);
                    else m.setFocusField({ column: cursor.column, at: Date.now() });
                }
                return;
            case "Backspace":
            case "Delete":
                event.preventDefault();
                m.deleteRows(m.selected);
                return;
            case "Escape":
                if (m.notice) m.setNotice(null);
                else if (m.viewer) m.setViewer(false);
                else if (m.open) m.setOpen(false);
                return;
        }
    };

    const noticeAt = notice?.key ? entries.findIndex((entry) => entry.key === notice.key) : -1;
    const noticeColumn = notice?.column ? columns.findIndex((column) => column.name === notice.column) : -1;
    const pinnedBackground = (on: boolean, status: GridEntry["status"]) => (status === "new" ? "#232A25" : status === "deleted" ? "#2B2322" : on ? "#262625" : g.sheet);

    return (
        <div ref={scroller} tabIndex={0} role="grid" aria-label={`Rows of ${table.name}`} aria-rowcount={entries.length} onKeyDown={onKeyDown} className={`relative min-h-0 overflow-auto overscroll-contain outline-none [scrollbar-width:thin] ${className}`}>
            <div style={{ width, minWidth: "100%" }}>
                <div className="sticky top-0 z-20 flex" style={{ height: headHeight, background: g.sheet, boxShadow: `inset 0 -1px 0 ${g.line}` }} role="row">
                    <div className="sticky left-0 z-10 shrink-0" style={{ width: gutter, background: g.sheet }} />
                    {columns.map((column, index) => {
                        const sorted = m.sort?.key === column.name ? m.sort.dir : null;
                        const pin = stickyFirst && index === 0;
                        return (
                            <button
                                key={column.name}
                                type="button"
                                role="columnheader"
                                aria-sort={sorted === "asc" ? "ascending" : sorted === "desc" ? "descending" : "none"}
                                onClick={() => m.toggleSort(column.name)}
                                title={column.comment ?? (column.references ? `Points to ${column.references.table}.${column.references.column}` : undefined)}
                                className={`flex shrink-0 flex-col justify-center text-left transition-colors duration-150 hover:bg-[var(--tint)] ${density === "dense" ? "px-2.5" : "px-3"} ${isNumeric(column) ? "items-end" : ""} ${pin ? "sticky z-10" : ""}`}
                                style={{ width: widths[index], left: pin ? gutter : undefined, background: pin ? g.sheet : undefined, boxShadow: pin ? `inset -1px 0 0 ${g.line}` : undefined }}
                            >
                                <span className="flex max-w-full items-center gap-1 text-[12.5px] font-medium" style={{ color: g.text }}>
                                    {primary.has(column.name) ? <KeyRound size={11} strokeWidth={1.8} className="shrink-0" style={{ color: g.apricot }} aria-label="Primary key" /> : null}
                                    {column.references ? <ArrowUpRight size={12} strokeWidth={1.8} className="shrink-0" style={{ color: g.mute }} aria-label="Foreign key" /> : null}
                                    <span className="truncate">{column.name}</span>
                                    {sorted ? <span style={{ color: g.soft }}>{sorted === "asc" ? "↑" : "↓"}</span> : null}
                                </span>
                                <span className={`${mono} max-w-full truncate ${density === "dense" ? "text-[10.5px] leading-[13px]" : "text-[11px]"}`} style={{ color: g.mute }}>
                                    {column.type.replace("timestamp with time zone", "timestamptz").replace("character varying", "varchar")}
                                </span>
                            </button>
                        );
                    })}
                </div>
                {entries.length === 0 ? (
                    <div className="sticky left-0" style={{ width: Math.min(width, view.width) }}>
                        <Empty title="No rows match this filter" detail="Change a condition, or clear the filter to see every row." action={<Button onClick={m.clearFilter}>Clear the filter</Button>} />
                    </div>
                ) : null}
                <div className="relative" style={{ height: bodyHeight }}>
                    {entries.slice(first, last).map((entry, offset) => {
                        const index = first + offset;
                        const on = selected.has(entry.key);
                        const background = entry.status === "new" ? g.added : entry.status === "deleted" ? g.deleted : on ? "rgba(255,255,255,0.06)" : undefined;
                        return (
                            <div
                                key={entry.key}
                                role="row"
                                aria-selected={on || undefined}
                                data-key={entry.key}
                                data-status={entry.status ?? undefined}
                                className={`group absolute left-0 flex ${entry.status === "deleted" ? "line-through decoration-[rgba(229,133,123,0.75)]" : ""} ${on ? "" : "hover:bg-[var(--tint)]"}`}
                                style={{ top: topOf(index), height: rowHeight, width: "100%", minWidth: width, background, boxShadow: "inset 0 -1px 0 rgba(255,255,255,0.035)" }}
                            >
                                <div className="sticky left-0 z-10 flex shrink-0 items-center justify-end pr-3 text-[11.5px] tabular-nums" style={{ width: gutter, color: g.faint, background: numbered || stickyFirst ? pinnedBackground(on, entry.status) : undefined }}>
                                    {entry.status ? <span aria-hidden className="absolute bottom-[5px] left-[3px] top-[5px] w-[3px] rounded-full" style={{ background: statusEdge[entry.status] }} /> : null}
                                    {numbered ? (entry.status === "new" ? "new" : index + 1 - m.edits.added.length) : null}
                                </div>
                                {columns.map((column, columnIndex) => {
                                    const isCursor = cursor?.key === entry.key && cursor.column === column.name;
                                    const isEditing = editing?.key === entry.key && editing.column === column.name;
                                    const changed = entry.status !== "new" && entry.changed.has(column.name);
                                    const pin = stickyFirst && columnIndex === 0;
                                    const right = isNumeric(column);
                                    return (
                                        <div
                                            key={column.name}
                                            role="gridcell"
                                            aria-selected={isCursor || undefined}
                                            data-column={column.name}
                                            onMouseDown={(event) => {
                                                if (isEditing) return;
                                                event.preventDefault();
                                                scroller.current?.focus({ preventScroll: true });
                                                const how = event.shiftKey ? "range" : event.metaKey || event.ctrlKey ? "toggle" : "single";
                                                if (how === "single" && opensInFull(column, entry.row[column.name])) m.reveal(entry.key, column.name);
                                                else m.select(entry.key, column.name, how);
                                            }}
                                            onDoubleClick={() => m.startEdit({ key: entry.key, column: column.name })}
                                            className={`relative flex shrink-0 items-center ${density === "dense" ? "px-2.5 text-[12.5px]" : density === "roomy" ? "px-3 text-[13.5px]" : "px-3 text-[13px]"} ${right ? "justify-end" : ""} ${pin ? "sticky z-[5]" : ""}`}
                                            style={{
                                                width: widths[columnIndex],
                                                color: g.text,
                                                left: pin ? gutter : undefined,
                                                background: changed ? g.changed : pin ? pinnedBackground(on, entry.status) : undefined,
                                                boxShadow: pin ? `inset -1px 0 0 ${g.line}` : undefined,
                                            }}
                                        >
                                            <div className={`min-w-0 overflow-hidden whitespace-nowrap ${right ? "" : "flex-1"}`} style={{ maskImage: right || column.references ? undefined : fade, WebkitMaskImage: right || column.references ? undefined : fade }}>
                                                <GridCell entry={entry} column={column} density={density} />
                                            </div>
                                            {isCursor && !isEditing ? <span aria-hidden className="pointer-events-none absolute inset-[2px] rounded-[6px]" style={{ boxShadow: "inset 0 0 0 1.5px rgba(237,236,234,0.5)" }} /> : null}
                                            {isEditing ? (
                                                <CellEditor
                                                    entry={entry}
                                                    column={column}
                                                    onDone={(step) => {
                                                        m.setEditing(null);
                                                        scroller.current?.focus({ preventScroll: true });
                                                        if (step) m.moveCursor(0, step);
                                                    }}
                                                />
                                            ) : null}
                                        </div>
                                    );
                                })}
                                {rowActions ? (
                                    <div className="sticky right-0 z-10 w-0 shrink-0">
                                        <div className="absolute right-0 top-0 flex h-full items-center gap-0.5 pl-8 pr-2 opacity-0 transition-opacity duration-150 group-hover:opacity-100 group-focus-within:opacity-100" style={{ background: `linear-gradient(to right, transparent, ${g.sheet} 28px)` }}>
                                            {rowActions(entry)}
                                        </div>
                                    </div>
                                ) : null}
                            </div>
                        );
                    })}
                    {expanded && unfolded >= 0 ? (
                        <div ref={fold} className="absolute left-0" style={{ top: (unfolded + 1) * rowHeight, width: "100%", minWidth: width }}>
                            <div className="sticky left-0" style={{ width: view.width }}>
                                {expanded.content}
                            </div>
                        </div>
                    ) : null}
                    {notice && noticeAt >= 0 ? (
                        <div className="absolute z-30" style={{ top: topOf(noticeAt) + rowHeight + 4, left: Math.max(8, Math.min(gutter + (noticeColumn >= 0 ? lefts[noticeColumn] : 0), view.left + view.width - 372)) }}>
                            <Refusal text={notice.text} onClose={() => m.setNotice(null)} />
                        </div>
                    ) : null}
                </div>
                <div className="sticky left-0 flex h-11 items-center gap-2 px-4 text-[12px]" style={{ width: Math.min(width, view.width), color: g.mute }}>
                    {m.loadingMore ? (
                        <>
                            <Working label="Reading" /> Reading the next 200 rows…
                        </>
                    ) : entries.length ? (
                        m.more ? (
                            `${fmt.int(entries.length - m.edits.added.length)} rows read. Scroll for 200 more.`
                        ) : (
                            `All ${fmt.int(entries.length - m.edits.added.length)} rows${m.filtered ? " that match" : ""}.`
                        )
                    ) : null}
                </div>
            </div>
            {notice && noticeAt < 0 ? (
                <div className="sticky bottom-4 left-0 z-30 flex justify-center" style={{ width: view.width }}>
                    <Refusal text={notice.text} onClose={() => m.setNotice(null)} />
                </div>
            ) : null}
        </div>
    );
}
