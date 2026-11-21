"use client";

// E, Inspector: the side follows the selected cell. First the value in full (a picture with its source, JSON
// formatted, a long text, a time in both zones, where a key points), then its row as a list you can step through,
// then the rows that point here; at the bottom, the edits as SQL, written while you make them.

import { ArrowUpRight, KeyRound, ListFilter } from "lucide-react";
import { Button, CellValue, IconButton, Null, ProductionFrame, g, mono } from "../../kit";
import { FieldRow, FollowedRow, Pointers, RowActions, RowHeading, ValueInFull } from "./detail";
import { FileLabel, RowsGrid } from "./grid";
import { fileIn, rowLabel, targetOf } from "./logic";
import { RowsProvider, useRows, useRowsModel } from "./model";
import { AddRowButton, ChangesSummary, ConnectionPicker, CreateView, ExportButton, FilterBar, MigrationLine, ProductionSwitch, ReviewSheet, RowCount, SchemaTree, SqlText, TableMarks, TableSwitcher, ViewTabs, useBoxWidth } from "./parts";

const fade = "linear-gradient(to right, #000 calc(100% - 20px), transparent)";
const typeName = (type: string) => type.replace("timestamp with time zone", "timestamptz").replace("character varying", "varchar");

/** The selected cell, in full. */
function CellSection() {
    const m = useRows();
    const entry = m.cursorEntry;
    const column = m.cursor ? m.table.columns.find((item) => item.name === m.cursor?.column) : undefined;
    if (!entry || !column) return null;
    const value = entry.row[column.name];
    const changed = entry.status === "new" ? value !== undefined : entry.changed.has(column.name);
    const file = value === null || value === undefined ? null : fileIn(value, column);
    const editable = !m.readOnly && entry.status !== "deleted";
    const target = column.references ? targetOf(column.references.table) : undefined;
    return (
        <section className="px-4 pb-4 pt-4">
            <div className="flex items-center gap-2">
                {m.table.primaryKey?.includes(column.name) ? <KeyRound size={13} strokeWidth={1.8} style={{ color: g.apricot }} aria-label="Primary key" /> : null}
                <h3 className="min-w-0 truncate text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                    {column.name}
                </h3>
                <span className={`${mono} shrink-0 text-[11.5px]`} style={{ color: g.mute }}>
                    {typeName(column.type)}
                </span>
                {changed ? <span aria-label="Changed" className="size-[6px] shrink-0 rounded-full" style={{ background: entry.status === "new" ? g.green : g.changedText }} /> : null}
                <span className="ml-auto flex shrink-0 items-center gap-0.5">
                    {editable && changed && entry.status !== "new" ? (
                        <Button size="sm" tone="ghost" onClick={() => m.setCell(entry.key, column.name, entry.base?.[column.name] ?? null)}>
                            Revert
                        </Button>
                    ) : null}
                    {editable && column.nullable && value !== null && value !== undefined && column.type !== "boolean" ? (
                        <Button size="sm" tone="ghost" onClick={() => m.setCell(entry.key, column.name, null)}>
                            Set to NULL
                        </Button>
                    ) : null}
                </span>
            </div>
            {column.comment ? (
                <p className="mt-1 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                    {column.comment}
                </p>
            ) : null}
            <div className="mt-3">
                {file || !editable || column.holds === "vector" ? (
                    <ValueInFull value={value} column={column} entry={entry} table={m.table} />
                ) : (
                    <div className="-mx-2">
                        <FieldRow entry={entry} column={column} table={m.table} editable focusAt={m.focusField?.column === column.name ? m.focusField.at : null} bare />
                    </div>
                )}
            </div>
            {column.references && target && value !== null && value !== undefined ? (
                <button
                    type="button"
                    onClick={() => m.follow(column.name, value)}
                    className="mt-2 flex w-full items-center gap-2 rounded-[9px] px-3 py-2 text-left text-[12.5px] transition-colors duration-150 hover:bg-white/[0.07]"
                    style={{ background: "rgba(255,255,255,0.035)", color: g.soft }}
                >
                    <ArrowUpRight size={14} strokeWidth={1.6} style={{ color: g.mute }} aria-hidden />
                    Points to a {target.name} row
                    <span className="ml-auto" style={{ color: g.text }}>
                        Open
                    </span>
                </button>
            ) : null}
        </section>
    );
}

/** The row as a list, one line per column: a click moves the cursor there. */
function RowSection() {
    const m = useRows();
    const entry = m.cursorEntry;
    if (!entry) return null;
    return (
        <section className="px-2 pb-4">
            <div className="flex items-start gap-2 px-2 pb-2 pt-1">
                <div className="min-w-0 flex-1">
                    <RowHeading table={m.table} entry={entry} />
                </div>
            </div>
            <div className="px-2 pb-3">
                <RowActions entry={entry} />
            </div>
            <ul>
                {m.table.columns.map((column) => {
                    const on = m.cursor?.column === column.name;
                    const value = entry.row[column.name];
                    const file = value === null || value === undefined ? null : fileIn(value, column);
                    const changed = entry.status === "new" ? value !== undefined : entry.changed.has(column.name);
                    return (
                        <li key={column.name}>
                            <button
                                type="button"
                                aria-current={on ? "true" : undefined}
                                onClick={() => m.select(entry.key, column.name)}
                                className={`flex h-[30px] w-full items-center gap-3 rounded-[8px] px-2 text-left text-[12.5px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                                style={{ background: changed && !on ? g.changed : undefined }}
                            >
                                <span className="w-[124px] shrink-0 truncate" style={{ color: on ? g.text : g.mute }}>
                                    {column.name}
                                </span>
                                <span className="min-w-0 flex-1 overflow-hidden whitespace-nowrap" style={{ color: g.text, maskImage: fade, WebkitMaskImage: fade }}>
                                    {file ? <FileLabel file={file} /> : value === undefined ? <span style={{ color: g.faint }}>default</span> : value === null ? <Null /> : <CellValue value={value} type={column.type} />}
                                </span>
                            </button>
                        </li>
                    );
                })}
            </ul>
        </section>
    );
}

/** The edits, as the SQL they will send, written while they are made. */
function Ledger() {
    const m = useRows();
    if (!m.changes) return null;
    const kind = { update: g.changedText, insert: g.green, delete: g.red } as const;
    return (
        <div className="flex max-h-[46%] shrink-0 flex-col" style={{ boxShadow: `inset 0 1px 0 ${g.line}`, background: "#1B1B1A" }}>
            <div className="flex items-center gap-3 px-4 pb-1 pt-3">
                <h3 className="text-[13px] font-semibold" style={{ color: g.text }}>
                    Waiting for cmd-S
                </h3>
                <ChangesSummary className="ml-auto" />
            </div>
            <div className="min-h-0 flex-1 space-y-1.5 overflow-y-auto px-3 py-2 [scrollbar-width:thin]">
                {m.statements.map((statement) => (
                    <button
                        key={`${statement.kind}-${statement.key}`}
                        type="button"
                        onClick={() => {
                            const column = statement.kind === "update" ? Object.keys(m.edits.changed[statement.key] ?? {})[0] : m.table.columns[0].name;
                            if (m.entryByKey.has(statement.key)) m.select(statement.key, column ?? m.table.columns[0].name);
                        }}
                        title={`Go to ${rowLabel(m.table, m.entryByKey.get(statement.key)?.row ?? {})}`}
                        className="relative block w-full rounded-[8px] py-1.5 pl-3.5 pr-2 text-left transition-colors duration-150 hover:bg-white/[0.06]"
                        style={{ background: "rgba(255,255,255,0.03)" }}
                    >
                        <span aria-hidden className="absolute bottom-1.5 left-1 top-1.5 w-[3px] rounded-full" style={{ background: kind[statement.kind] }} />
                        <SqlText code={statement.sql} className="text-[11.5px] leading-[18px]" />
                    </button>
                ))}
            </div>
            <div className="flex items-center gap-1 px-3 pb-3 pt-1">
                <Button size="sm" tone="ghost" onClick={m.undo} disabled={!m.canUndo}>
                    Undo
                </Button>
                <Button size="sm" tone="ghost" onClick={m.discard}>
                    Discard
                </Button>
                <Button size="sm" tone="primary" onClick={() => m.setReview(true)} className="ml-auto">
                    Review {m.changes} {m.changes === 1 ? "change" : "changes"}
                </Button>
            </div>
        </div>
    );
}

function Inspector({ width }: { width: number }) {
    const m = useRows();
    return (
        <aside aria-label="Inspector" className="flex shrink-0 flex-col" style={{ width, boxShadow: `inset 1px 0 0 ${g.line}` }}>
            <div className="min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                {m.followed.length ? (
                    <div className="px-2 py-3">
                        <FollowedRow />
                    </div>
                ) : m.cursorEntry ? (
                    <>
                        <CellSection />
                        <div className="mx-4 mb-3 h-px" style={{ background: g.line }} />
                        <RowSection />
                        <section className="px-2 pb-6">
                            <h4 className="mb-1 px-2 text-[13px] font-semibold" style={{ color: g.text }}>
                                Rows that point here
                            </h4>
                            <Pointers table={m.table} entry={m.cursorEntry} />
                        </section>
                    </>
                ) : (
                    <div className="px-6 pt-10 text-center">
                        <p className="text-[13.5px] font-medium" style={{ color: g.text }}>
                            Select a cell
                        </p>
                        <p className="mx-auto mt-1.5 max-w-[30ch] text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                            Its value shows here in full, then its row and the rows that point to it.
                        </p>
                    </div>
                )}
            </div>
            <Ledger />
        </aside>
    );
}

function Layout() {
    const m = useRows();
    const [box, width] = useBoxWidth<HTMLDivElement>();
    const treeShown = width >= 1200;
    const conditions = m.applied.flat().length;
    const inspector = width >= 1400 ? 392 : width >= 1000 ? 352 : 300;
    return (
        <div ref={box} className="flex h-full min-h-0" style={{ background: g.sheet }}>
            {treeShown ? (
                <aside className="flex w-[236px] shrink-0 flex-col pt-2" style={{ boxShadow: `inset -1px 0 0 ${g.line}` }}>
                    <div className="px-2 pb-2">
                        <ConnectionPicker />
                    </div>
                    <SchemaTree opened={m.state === "tables" ? ["public.enums", "enum.fight_status", "public.functions", "auth"] : []} />
                </aside>
            ) : null}
            <main className="flex min-w-0 flex-1 flex-col">
                <header className="flex h-12 shrink-0 items-center gap-2.5 pl-4 pr-3">
                    {treeShown ? (
                        <h2 className="truncate text-[14.5px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                            {m.table.name}
                        </h2>
                    ) : (
                        <TableSwitcher initialOpen={m.state === "tables"} />
                    )}
                    <TableMarks />
                    <RowCount />
                    <div className="ml-auto flex shrink-0 items-center gap-1">
                        <ProductionSwitch className="mr-2" />
                        {m.view === "rows" ? (
                            <>
                                <IconButton label={conditions ? `Filter, ${conditions} conditions` : "Filter"} icon={ListFilter} active={m.filterOpen} onClick={() => (m.filterOpen ? m.setFilterOpen(false) : m.openFilter())} />
                                <ExportButton iconOnly initialOpen={m.state === "export"} />
                                {m.readOnly ? null : <AddRowButton iconOnly />}
                            </>
                        ) : null}
                        <span className="ml-1.5">
                            <ViewTabs />
                        </span>
                    </div>
                </header>
                {m.view === "rows" ? <MigrationLine className="mx-4 mb-2.5" /> : null}
                {m.filterOpen && m.view === "rows" ? <FilterBar /> : null}
                {m.view === "sql" ? <CreateView /> : <RowsGrid density="dense" className="min-h-0 flex-1" />}
            </main>
            {m.view === "rows" ? <Inspector width={inspector} /> : null}
        </div>
    );
}

export function VariantE({ state }: { state: string | null }) {
    const model = useRowsModel({ state, autoOpen: true, start: { key: "r0", column: "avatar_url" } });
    return (
        <RowsProvider value={model}>
            <ProductionFrame on={model.production} className="rounded-[14px]">
                <div ref={model.root} className="h-full" style={{ colorScheme: "dark" }}>
                    <Layout />
                </div>
            </ProductionFrame>
            <ReviewSheet />
        </RowsProvider>
    );
}

