"use client";

// The selected row in full: the form of its columns (12.2), the rows that point to it, a file or a value opened in
// the viewer (16.4), and the row a foreign key points to. Each variant places these where its idea wants them.

import { ArrowLeft, ArrowUpRight, ChevronRight, Copy, Download, KeyRound, X } from "lucide-react";
import { useEffect, useMemo, useRef, useState } from "react";
import type { Cell, PgColumn, PgTable } from "../../data";
import { Button, CodeBlock, IconButton, Null, Segmented, SendToAgent, Switch, fmt, g, mono, say, stroke } from "../../kit";
import { FileLabel } from "./grid";
import { editText, enumOf, fileIn, hexDump, isNumeric, isTime, pgTime, pointersTo, readTyped, rowLabel, tableId, type FileInCell } from "./logic";
import { useRows, type GridEntry } from "./model";

const typeName = (type: string) => type.replace("timestamp with time zone", "timestamptz").replace("character varying", "varchar");

/** A picture in a frame that shows its transparency, at the width of its panel. */
export function Picture({ file, maxHeight = 240 }: { file: FileInCell; maxHeight?: number }) {
    return (
        <div
            className="flex items-center justify-center overflow-hidden rounded-[10px] p-2"
            style={{ background: "repeating-conic-gradient(rgba(255,255,255,0.035) 0% 25%, transparent 0% 50%) 50% / 14px 14px", boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.05)" }}
        >
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img
                src={file.src}
                alt={`${file.format} image`}
                width={file.width ?? undefined}
                height={file.height ?? undefined}
                className="block h-auto max-w-full rounded-[6px] object-contain"
                style={{ maxHeight, width: file.base64 ? "100%" : undefined, imageRendering: file.base64 ? "pixelated" : undefined, aspectRatio: file.width && file.height ? `${file.width} / ${file.height}` : undefined }}
            />
        </div>
    );
}

function copy(text: string, said: string) {
    void navigator.clipboard?.writeText(text).catch((error: unknown) => console.warn("Copy failed", error));
    say(said);
}

/** The actions of a file in a cell (16.4): copy it in each form, or save it. */
function FileActions({ file, value, column }: { file: FileInCell; value: string; column: PgColumn }) {
    const { nav } = useRows();
    if (!file.base64)
        return (
            <div className="flex flex-wrap gap-1.5">
                <Button size="sm" icon={Copy} onClick={() => copy(value, "Copied the storage key")}>
                    Copy key
                </Button>
                <Button size="sm" icon={ArrowUpRight} onClick={() => nav.open("bucket")}>
                    Open in {file.bucket}
                </Button>
            </div>
        );
    const base64 = value.replace(/^data:[\w/+.-]+;base64,/, "");
    return (
        <div className="flex flex-wrap gap-1.5">
            <Button
                size="sm"
                icon={Copy}
                onClick={() => {
                    const item = typeof ClipboardItem === "undefined" ? null : fetch(file.src).then((response) => response.blob());
                    if (item) void navigator.clipboard?.write([new ClipboardItem({ [file.mime]: item })]).catch((error: unknown) => console.warn("Copy failed", error));
                    say("Copied the image");
                }}
            >
                Copy image
            </Button>
            <Button
                size="sm"
                icon={Download}
                onClick={() => {
                    const link = document.createElement("a");
                    link.href = file.src;
                    link.download = `${column.name}.${file.format.toLowerCase()}`;
                    link.click();
                }}
            >
                Save as…
            </Button>
            <Button size="sm" tone="ghost" onClick={() => copy(base64, "Copied as base64")}>
                Copy as base64
            </Button>
            <Button size="sm" tone="ghost" onClick={() => copy(file.src, "Copied as a data URL")}>
                Copy as data URL
            </Button>
        </div>
    );
}

/** A value in full: a picture, formatted JSON, the whole text, a time in both zones. */
export function ValueInFull({ value, column, entry, table }: { value: Cell | undefined; column: PgColumn; entry: GridEntry; table: PgTable }) {
    const m = useRows();
    const [tab, setTab] = useState<"preview" | "source">("preview");
    if (value === null || value === undefined)
        return (
            <p className="text-[13px]" style={{ color: g.mute }}>
                <Null /> <span className="ml-1">This cell is empty.</span>
            </p>
        );
    const file = fileIn(value, column);
    if (file && typeof value === "string") {
        return (
            <div className="space-y-3">
                <div className="flex items-center gap-3">
                    <FileLabel file={file} />
                    <span className="ml-auto">
                        <Segmented
                            size="sm"
                            label="Show"
                            value={tab}
                            onChange={setTab}
                            options={[
                                { id: "preview", label: "Preview" },
                                { id: "source", label: "Source" },
                            ]}
                        />
                    </span>
                </div>
                {tab === "preview" ? (
                    <Picture file={file} />
                ) : (
                    <div className="space-y-2">
                        <CodeBlock code={value.length > 1_400 ? `${value.slice(0, 1_400)}…` : value} wrap className="max-h-[200px] overflow-auto" />
                        {file.base64 ? (
                            <>
                                <p className="text-[12px]" style={{ color: g.mute }}>
                                    The first bytes, decoded: the {file.format} signature, then its header.
                                </p>
                                <CodeBlock code={hexDump(value, 6)} />
                            </>
                        ) : (
                            <p className="text-[12px]" style={{ color: g.mute }}>
                                The cell holds the key of an object in the {file.bucket} bucket. The picture is that object.
                            </p>
                        )}
                    </div>
                )}
                <FileActions file={file} value={value} column={column} />
            </div>
        );
    }
    if (typeof value === "object") return <CodeBlock code={JSON.stringify(value, null, 2)} className="max-h-[320px] overflow-auto" />;
    if (isTime(column) && typeof value === "string")
        return (
            <div className="space-y-1">
                <p className="text-[15px] tabular-nums" style={{ color: g.text }}>
                    {fmt.date(value)}, {new Date(value).toLocaleTimeString("en-GB", { timeZone: "Europe/Paris", hour: "2-digit", minute: "2-digit", second: "2-digit" })}
                    <span className="ml-2 text-[12.5px]" style={{ color: g.mute }}>
                        Paris
                    </span>
                </p>
                <p className={`${mono} text-[12px]`} style={{ color: g.mute }}>
                    {fmt.utc(value)}
                </p>
            </div>
        );
    if (column.references) {
        return (
            <div className="flex items-center gap-2">
                <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`} style={{ color: g.soft }}>
                    {String(value)}
                </span>
                <Button size="sm" icon={ArrowUpRight} onClick={() => m.follow(column.name, value)}>
                    Open the {column.references.table} row
                </Button>
            </div>
        );
    }
    if (typeof value === "number") return <p className="text-[15px] tabular-nums">{column.type.startsWith("numeric") ? value.toLocaleString("en-US", { minimumFractionDigits: 1 }) : value.toLocaleString("en-US")}</p>;
    return (
        <p className={`whitespace-pre-wrap break-words text-[13.5px] leading-[1.6] ${column.type === "uuid" || column.holds === "vector" ? `${mono} text-[12.5px]` : ""}`} style={{ color: g.text }}>
            {String(value)}
            {entry.status === "new" ? null : table.name === "profiles" && column.name === "bio" ? (
                <span className="mt-1 block text-[12px]" style={{ color: g.mute }}>
                    {fmt.int(String(value).length)} characters
                </span>
            ) : null}
        </p>
    );
}

/** One column of the selected row, as a field of the form. */
export function FieldRow({ entry, column, table, editable, focusAt, bare = false, compact = false }: { entry: GridEntry; column: PgColumn; table: PgTable; editable: boolean; focusAt: number | null; /** Without its label: the inspector draws its own. */ bare?: boolean; /** A small picture, for a form of several columns. */ compact?: boolean }) {
    const m = useRows();
    const value = entry.row[column.name];
    const original = entry.base?.[column.name];
    const changed = entry.status === "new" ? value !== undefined : entry.changed.has(column.name);
    const file = value === undefined || value === null ? null : fileIn(value, column);
    const named = enumOf(column, m.enums);
    const [draft, setDraft] = useState(() => editText(value, column));
    const [error, setError] = useState<string | null>(null);
    const [flash, setFlash] = useState(false);
    const shown = editText(value, column);
    useEffect(() => {
        setDraft(shown);
        setError(null);
    }, [shown]);
    const box = useRef<HTMLDivElement>(null);
    useEffect(() => {
        if (!focusAt || !box.current) return;
        box.current.scrollIntoView({ block: "nearest", behavior: "smooth" });
        const field = box.current.querySelector<HTMLElement>("input, textarea");
        // A click only shows the value; Return asks to edit it, so the caret goes there.
        if (field && editable && m.focusField?.edit) field.focus({ preventScroll: true });
        setFlash(true);
        const id = setTimeout(() => setFlash(false), 900);
        return () => clearTimeout(id);
    }, [focusAt, editable]);

    const keep = (typed: string) => {
        if (typed === shown) return;
        if (typed === "" && value === null) return;
        const read = readTyped(typed, column, m.enums);
        if ("error" in read) return setError(read.error);
        setError(null);
        m.setCell(entry.key, column.name, read.value);
    };

    const long = column.type === "text" && (column.name === "bio" || column.name === "note" || column.name === "loser_action" || shown.length > 60);
    const json = column.type === "jsonb";
    const codeLike = json || column.type === "uuid" || isNumeric(column) || isTime(column) || column.type === "date" || column.holds === "storage-key";
    const inputClass = `w-full rounded-[8px] px-2.5 outline-none transition-shadow duration-150 placeholder:italic placeholder:text-[var(--faint)] focus:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)] ${codeLike ? `${mono} text-[12.5px]` : "text-[13px]"}`;
    const inputStyle = { background: changed ? g.changed : "rgba(255,255,255,0.045)", color: g.text, boxShadow: error ? `inset 0 0 0 1px ${g.red}` : undefined };

    let control: React.ReactNode;
    if (!editable) {
        control = <ValueInFull value={value} column={column} entry={entry} table={table} />;
    } else if (column.holds === "vector") {
        control = <ValueInFull value={value} column={column} entry={entry} table={table} />;
    } else if (column.type === "boolean") {
        control = (
            <span className="flex h-8 items-center gap-2.5">
                <Switch on={value === true} onChange={(on) => m.setCell(entry.key, column.name, on)} label={column.name} />
                <span className={`${mono} text-[12.5px]`} style={{ color: g.soft }}>
                    {value === undefined ? "default" : String(value)}
                </span>
            </span>
        );
    } else if (named) {
        control = (
            <div role="radiogroup" aria-label={column.name} className="flex flex-wrap gap-1">
                {named.labels.map((label) => {
                    const on = value === label;
                    return (
                        <button
                            key={label}
                            type="button"
                            role="radio"
                            aria-checked={on}
                            onClick={() => m.setCell(entry.key, column.name, label)}
                            className={`h-7 rounded-[7px] px-2.5 text-[12.5px] transition-colors duration-150 ${on ? "" : "hover:bg-white/[0.08]"}`}
                            style={{ background: on ? (changed ? g.changed : "rgba(255,255,255,0.12)") : "rgba(255,255,255,0.04)", color: on ? g.text : g.soft }}
                        >
                            {label}
                        </button>
                    );
                })}
            </div>
        );
    } else if (json || long) {
        const lines = Math.min(json ? 14 : 8, Math.max(json ? 3 : 2, draft.split("\n").length + (long ? Math.floor(draft.length / 54) : 0)));
        control = (
            <textarea
                aria-label={column.name}
                name={column.name}
                autoComplete="off"
                value={draft}
                rows={lines}
                spellCheck={!json}
                placeholder={value === null ? "NULL" : undefined}
                onChange={(event) => setDraft(event.target.value)}
                onBlur={() => keep(draft)}
                onKeyDown={(event) => {
                    if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
                        event.preventDefault();
                        keep(draft);
                    }
                }}
                className={`${inputClass} resize-none py-2 leading-[1.55]`}
                style={inputStyle}
            />
        );
    } else {
        control = (
            <input
                aria-label={column.name}
                name={column.name}
                autoComplete="off"
                value={draft}
                spellCheck={false}
                placeholder={value === null ? "NULL" : value === undefined && column.default ? column.default.replace(/::[\w ]+$/, "") : undefined}
                onChange={(event) => setDraft(event.target.value)}
                onBlur={() => keep(draft)}
                onKeyDown={(event) => {
                    if (event.key === "Enter") {
                        event.preventDefault();
                        keep(draft);
                    } else if (event.key === "Escape") setDraft(shown);
                }}
                className={`${inputClass} h-8`}
                style={inputStyle}
            />
        );
    }

    return (
        <div ref={box} className="group/field rounded-[10px] px-2 py-2 transition-colors duration-300" style={{ background: flash ? "rgba(255,255,255,0.05)" : undefined }}>
            <div className={`mb-1.5 flex min-h-5 items-center gap-1.5 ${bare ? "hidden" : ""}`}>
                {table.primaryKey?.includes(column.name) ? <KeyRound size={11} strokeWidth={1.8} style={{ color: g.apricot }} aria-label="Primary key" /> : null}
                <span className="text-[12.5px] font-medium" style={{ color: g.soft }}>
                    {column.name}
                </span>
                <span className={`${mono} text-[11px]`} style={{ color: g.mute }}>
                    {typeName(column.type)}
                </span>
                {changed ? <span aria-label="Changed" className="size-[6px] rounded-full" style={{ background: entry.status === "new" ? g.green : g.changedText }} /> : null}
                <span className="ml-auto flex items-center gap-0.5 opacity-0 transition-opacity duration-150 focus-within:opacity-100 group-hover/field:opacity-100">
                    {editable && changed && entry.status !== "new" ? (
                        <button type="button" onClick={() => m.setCell(entry.key, column.name, original ?? null)} className="rounded-md px-1.5 py-0.5 text-[11.5px] text-[var(--mute)] hover:bg-[var(--tint)] hover:text-[var(--text)]">
                            Revert
                        </button>
                    ) : null}
                    {editable && column.nullable && value !== null && column.type !== "boolean" ? (
                        <button type="button" onClick={() => m.setCell(entry.key, column.name, null)} className="rounded-md px-1.5 py-0.5 text-[11.5px] text-[var(--mute)] hover:bg-[var(--tint)] hover:text-[var(--text)]">
                            Set to NULL
                        </button>
                    ) : null}
                </span>
                {column.references && value !== null && value !== undefined && editable ? (
                    <IconButton label={`Open the ${column.references.table} row`} icon={ArrowUpRight} size={22} onClick={() => m.follow(column.name, value)} />
                ) : null}
            </div>
            {file && editable && column.holds !== "vector" ? (
                <div className="mb-2 space-y-2">
                    <Picture file={file} maxHeight={compact ? 104 : file.base64 ? 120 : 172} />
                    <div className="flex items-center gap-2">
                        <FileLabel file={file} />
                        <button type="button" onClick={() => m.reveal(entry.key, column.name)} className="ml-auto rounded-md px-1.5 py-0.5 text-[12px] text-[var(--soft)] hover:bg-[var(--tint)] hover:text-[var(--text)]">
                            Open
                        </button>
                    </div>
                </div>
            ) : null}
            {file?.base64 && editable ? null : control}
            {isTime(column) && editable && typeof value === "string" ? (
                <p className={`${mono} mt-1 text-[11.5px]`} style={{ color: g.mute }}>
                    {fmt.utc(value)}
                </p>
            ) : null}
            {error ? (
                <p role="alert" className="mt-1 text-[12px]" style={{ color: g.red }}>
                    {error}
                </p>
            ) : null}
        </div>
    );
}

/** All the columns of a row as a form. `columns` sets a grid of fields for a wide, low panel. */
export function RowForm({ entry, table, editable, columns = 1 }: { entry: GridEntry; table: PgTable; editable: boolean; columns?: number }) {
    const m = useRows();
    return (
        <div className="grid gap-x-3 gap-y-0.5" style={{ gridTemplateColumns: `repeat(${columns}, minmax(0, 1fr))` }}>
            {table.columns.map((column) => (
                <div key={column.name} style={{ gridColumn: columns > 1 && (column.type === "jsonb" || column.name === "bio" || column.name === "note" || column.holds) ? "span 2" : undefined }}>
                    <FieldRow entry={entry} column={column} table={table} editable={editable && entry.status !== "deleted"} focusAt={m.focusField?.column === column.name && m.cursor?.key === entry.key ? m.focusField.at : null} compact={columns > 1} />
                </div>
            ))}
        </div>
    );
}

/** The rows that point to this row: "7 fights", each a link to that table, filtered (12.2). */
export function Pointers({ table, entry, layout = "list" }: { table: PgTable; entry: GridEntry; layout?: "list" | "grid" }) {
    const m = useRows();
    const row = entry.base ?? entry.row;
    const list = useMemo(() => (entry.status === "new" ? [] : pointersTo(table, row, m.side)), [table, row, entry.status, m.side]);
    if (entry.status === "new")
        return (
            <p className="px-2 text-[12.5px]" style={{ color: g.mute }}>
                A new row has nothing pointing to it yet.
            </p>
        );
    if (!list.length)
        return (
            <p className="px-2 text-[12.5px]" style={{ color: g.mute }}>
                No foreign key points to {table.name}.
            </p>
        );
    const same = (name: string) => list.filter((item) => item.table.name === name).length > 1;
    if (layout === "grid")
        return (
            <ul className="grid grid-cols-2 gap-1">
                {list.map((item) => (
                    <li key={`${item.table.name}.${item.column}`} className="min-w-0">
                        <button
                            type="button"
                            disabled={item.count === 0}
                            onClick={() => m.openPointer(item.table, item.column, item.value)}
                            title={`${tableId(item.table)} where ${item.column} = this row`}
                            className="flex w-full min-w-0 flex-col rounded-[9px] px-2.5 py-1.5 text-left transition-colors duration-150 enabled:hover:bg-white/[0.07] disabled:cursor-default"
                            style={{ background: "rgba(255,255,255,0.035)" }}
                        >
                            <span className="flex min-w-0 items-baseline gap-1.5 text-[13px]" style={{ color: item.count ? g.text : g.mute }}>
                                <span className="tabular-nums font-medium">{fmt.int(item.count)}</span>
                                <span className="truncate">{item.table.name.replace(/_/g, " ")}</span>
                            </span>
                            <span className={`${mono} truncate text-[11px]`} style={{ color: g.mute }}>
                                by {item.column}
                            </span>
                        </button>
                    </li>
                ))}
            </ul>
        );
    return (
        <ul className="space-y-px">
            {list.map((item) => (
                <li key={`${item.table.name}.${item.column}`}>
                    <button
                        type="button"
                        disabled={item.count === 0}
                        onClick={() => m.openPointer(item.table, item.column, item.value)}
                        title={`${tableId(item.table)} where ${item.column} = this row`}
                        className="group flex min-h-8 w-full items-center gap-2.5 rounded-[8px] px-2 py-1 text-left text-[13px] transition-colors duration-150 enabled:hover:bg-[var(--tint)] disabled:cursor-default"
                    >
                        <span className="w-[44px] shrink-0 self-start pt-px text-right tabular-nums" style={{ color: item.count ? g.text : g.mute }}>
                            {fmt.int(item.count)}
                        </span>
                        <span className="flex min-w-0 flex-col">
                            <span className="min-w-0 truncate" style={{ color: item.count ? g.text : g.mute }}>
                                {item.table.name.replace(/_/g, " ")}
                            </span>
                            {same(item.table.name) || item.column !== "user_id" ? (
                                <span className={`${mono} min-w-0 truncate text-[11px] leading-[15px]`} style={{ color: g.mute }}>
                                    by {item.column}
                                </span>
                            ) : null}
                        </span>
                        {item.count ? <ChevronRight size={14} strokeWidth={stroke} className="ml-auto shrink-0 opacity-0 transition-opacity duration-150 group-hover:opacity-100" style={{ color: g.mute }} aria-hidden /> : null}
                    </button>
                </li>
            ))}
        </ul>
    );
}

/** The heading of a row: what it is called, its table, and its state. */
export function RowHeading({ table, entry, size = "md" }: { table: PgTable; entry: GridEntry; size?: "md" | "lg" }) {
    const status = entry.status === "new" ? "New row, waiting for cmd-S" : entry.status === "deleted" ? "Deleted, waiting for cmd-S" : entry.status === "changed" ? `${entry.changed.size} ${entry.changed.size === 1 ? "cell" : "cells"} changed, waiting for cmd-S` : null;
    return (
        <div className="min-w-0">
            <h3 className={`truncate font-semibold tracking-[-0.01em] ${size === "lg" ? "text-[15px]" : "text-[14px]"} ${entry.status === "deleted" ? "line-through decoration-[rgba(229,133,123,0.7)]" : ""}`} style={{ color: g.text }}>
                {rowLabel(table, entry.row)}
            </h3>
            <p className="mt-0.5 truncate text-[12.5px]" style={{ color: status ? (entry.status === "new" ? g.green : entry.status === "deleted" ? g.red : g.changedText) : g.mute }}>
                {status ?? `${table.name} row`}
            </p>
        </div>
    );
}

/** The actions of the selected rows: send them to the agent, delete them. */
export function RowActions({ entry }: { entry: GridEntry }) {
    const m = useRows();
    return (
        <div className="flex flex-wrap items-center gap-1.5">
            <SendToAgent tagOf={m.agentTag} production={m.production} />
            {m.readOnly ? null : (
                <Button size="sm" tone="ghost" onClick={() => m.deleteRows(m.selected.includes(entry.key) ? m.selected : [entry.key])}>
                    {entry.status === "deleted" ? "Keep the row" : m.selected.length > 1 ? `Delete ${m.selected.length} rows` : "Delete row"}
                </Button>
            )}
        </div>
    );
}

/** The row a foreign key opened, read only, with the way back and the way to its table. */
export function FollowedRow() {
    const m = useRows();
    const top = m.followed[m.followed.length - 1];
    if (!top) return null;
    const entry: GridEntry = { key: top.entry.key, row: top.entry.row, base: top.entry.row, status: null, changed: new Set() };
    const target = top.table;
    const keyColumn = target.primaryKey?.[0] ?? target.columns[0].name;
    return (
        <div className="space-y-4">
            <div className="flex items-start gap-2">
                <IconButton label={m.followed.length > 1 ? "Back" : "Back to the row"} icon={ArrowLeft} onClick={m.back} />
                <div className="min-w-0 flex-1 pt-0.5">
                    <RowHeading table={target} entry={entry} />
                </div>
            </div>
            <p className="px-2 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                The {tableId(target)} row that <span className={mono}>{top.via}</span> points to. Open it in its table to edit it.
            </p>
            <div className="px-2">
                <Button size="sm" icon={ArrowUpRight} onClick={() => m.openTable(tableId(target), [[{ id: "follow", column: keyColumn, op: "=", value: String(top.entry.row[keyColumn]) }]])}>
                    Open in {target.name}
                </Button>
            </div>
            <FollowedFields entry={entry} table={target} />
            <section>
                <h4 className="mb-1 px-2 text-[13px] font-semibold" style={{ color: g.text }}>
                    Rows that point here
                </h4>
                <Pointers table={target} entry={entry} />
            </section>
        </div>
    );
}

function FollowedFields({ entry, table }: { entry: GridEntry; table: PgTable }) {
    const m = useRows();
    return (
        <div className="space-y-0.5">
            {table.columns.map((column) => (
                <div key={column.name} className="rounded-[10px] px-2 py-1.5">
                    <div className="mb-1 flex items-center gap-1.5">
                        <span className="text-[12.5px] font-medium" style={{ color: g.soft }}>
                            {column.name}
                        </span>
                        <span className={`${mono} text-[11px]`} style={{ color: g.mute }}>
                            {typeName(column.type)}
                        </span>
                        {column.references && entry.row[column.name] ? (
                            <span className="ml-auto">
                                <IconButton label={`Open the ${column.references.table} row`} icon={ArrowUpRight} size={22} onClick={() => m.follow(column.name, entry.row[column.name], false)} />
                            </span>
                        ) : null}
                    </div>
                    <ValueInFull value={entry.row[column.name]} column={column} entry={entry} table={table} />
                </div>
            ))}
        </div>
    );
}

/** The viewer of one cell (16.1 in the side panel): its name, the value in full, the way back to the row. */
export function CellViewer({ entry, column, onClose }: { entry: GridEntry; column: PgColumn; onClose: () => void }) {
    const m = useRows();
    return (
        <div className="space-y-3">
            <div className="flex items-center gap-2">
                <IconButton label="Back to the row" icon={ArrowLeft} onClick={onClose} />
                <div className="min-w-0 flex-1">
                    <p className="truncate text-[14px] font-semibold" style={{ color: g.text }}>
                        {column.name}
                    </p>
                    <p className="truncate text-[12.5px]" style={{ color: g.mute }}>
                        {rowLabel(m.table, entry.row)}
                    </p>
                </div>
                <IconButton label="Close the viewer" icon={X} onClick={onClose} />
            </div>
            <ValueInFull value={entry.row[column.name]} column={column} entry={entry} table={m.table} />
        </div>
    );
}

/** The value of the cursor's cell as a heading, for the inspector. */
export function cellTitle(column: PgColumn, value: Cell | undefined): string {
    if (value === null || value === undefined) return "NULL";
    if (typeof value === "object") return `${Object.keys(value).length} ${Array.isArray(value) ? "items" : "keys"}`;
    if (isTime(column) && typeof value === "string") return pgTime(value);
    return String(value);
}
