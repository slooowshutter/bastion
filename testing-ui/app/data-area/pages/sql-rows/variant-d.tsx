"use client";

// D, In place: tabs of the tables you opened instead of a tree, a calm grid with roomy rows, and a row that unfolds
// under itself with its values and the rows that point to it, so the rows around it stay where they were. The actions
// of a row wait for its hover.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ChevronDown, ChevronUp, ListFilter, Plus, Trash2, Undo2, X } from "lucide-react";
import { useCallback, useEffect, useRef, useState } from "react";
import { Button, IconButton, ProductionFrame, ease, g } from "../../kit";
import { CellViewer, FollowedRow, Pointers, RowActions, RowForm, RowHeading } from "./detail";
import { RowsGrid } from "./grid";
import { tableById } from "./logic";
import { RowsProvider, useRows, useRowsModel, type GridEntry } from "./model";
import { AddRowButton, ChangesSummary, ConnectionPicker, CreateView, ExportButton, FilterBar, MigrationLine, Popover, ProductionSwitch, ReviewSheet, RowCount, SchemaTree, TableMarks, ViewTabs, useBoxWidth } from "./parts";

/** The tables opened, as tabs; "+" opens the tree in a panel. */
function TableTabs() {
    const m = useRows();
    const [tabs, setTabs] = useState<string[]>(() => [...new Set(["public.profiles", "public.fights", "public.daily_totals", m.tableKey])]);
    const plus = useRef<HTMLButtonElement>(null);
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const close = useCallback(() => setAnchor(null), []);
    useEffect(() => {
        setTabs((list) => (list.includes(m.tableKey) ? list : [...list, m.tableKey]));
    }, [m.tableKey]);
    useEffect(() => {
        if (m.state === "tables" && plus.current) setAnchor(plus.current.getBoundingClientRect());
    }, [m.state]);
    return (
        <div className="flex min-w-0 items-center gap-0.5 overflow-x-auto [scrollbar-width:none]" role="tablist" aria-label="Open tables">
            {tabs.map((key) => {
                const on = key === m.tableKey;
                const table = tableById.get(key);
                if (!table) return null;
                return (
                    <div key={key} className={`group flex h-8 shrink-0 items-center rounded-[9px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                        <button type="button" role="tab" aria-selected={on} onClick={() => m.openTable(key)} className="h-full pl-3 pr-1 text-[13px]" style={{ color: on ? g.text : g.soft, fontWeight: on ? 500 : 400 }}>
                            {table.schema === "public" ? table.name : key}
                        </button>
                        <button
                            type="button"
                            aria-label={`Close ${table.name}`}
                            onClick={() => {
                                const next = tabs.filter((item) => item !== key);
                                setTabs(next);
                                if (on && next.length) m.openTable(next[Math.max(0, tabs.indexOf(key) - 1)]);
                            }}
                            disabled={tabs.length === 1}
                            className={`mr-1 flex size-5 items-center justify-center rounded-[5px] text-[var(--mute)] transition-opacity duration-150 hover:bg-white/[0.08] hover:text-[var(--text)] disabled:hidden ${on ? "opacity-100" : "opacity-0 group-hover:opacity-100 focus-visible:opacity-100"}`}
                        >
                            <X size={12} strokeWidth={2} aria-hidden />
                        </button>
                    </div>
                );
            })}
            <button ref={plus} type="button" aria-label="Open a table" aria-expanded={anchor !== null} onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())} className="ml-1 flex size-8 shrink-0 items-center justify-center rounded-[9px] text-[var(--mute)] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)] aria-expanded:bg-[var(--tint)]">
                <Plus size={15} strokeWidth={1.6} aria-hidden />
            </button>
            {anchor ? (
                <Popover anchor={anchor} onClose={close} width={320}>
                    <div className="px-1 pb-1 pt-2.5">
                        <ConnectionPicker />
                    </div>
                    <SchemaTree onPicked={close} autoFocus opened={m.state === "tables" ? ["public.enums", "enum.fight_status"] : []} />
                </Popover>
            ) : null}
        </div>
    );
}

/** The row, unfolded under itself. */
function Unfolded({ width }: { width: number }) {
    const m = useRows();
    const entry = m.openKey ? m.entryByKey.get(m.openKey) ?? null : null;
    const column = m.cursor && m.cursor.key === m.openKey ? m.table.columns.find((item) => item.name === m.cursor?.column) : undefined;
    const wide = width >= 1000;
    return (
        <div className="px-3 pb-3 pt-1">
            <div className="flex max-h-[400px] flex-col overflow-hidden rounded-[12px]" style={{ background: "#232322", boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.05), 0 18px 32px -24px rgba(8,8,6,0.9)" }}>
                {m.followed.length ? (
                    <div className="min-h-0 overflow-y-auto overscroll-contain p-3 [scrollbar-width:thin]">
                        <div className="max-w-[640px]">
                            <FollowedRow />
                        </div>
                    </div>
                ) : entry ? (
                    <div className={wide ? "flex min-h-0 gap-5 p-3" : "min-h-0 space-y-4 overflow-y-auto overscroll-contain p-3 [scrollbar-width:thin]"}>
                        <div className={`${wide ? "w-[268px] shrink-0 overflow-y-auto overscroll-contain [scrollbar-width:thin]" : ""} space-y-4`}>
                            <div className="flex items-start gap-1 px-2 pt-1">
                                <div className="min-w-0 flex-1">
                                    <RowHeading table={m.table} entry={entry} size="lg" />
                                </div>
                                <IconButton label="Fold the row" icon={ChevronUp} onClick={() => m.setOpen(false)} />
                            </div>
                            <div className="px-2">
                                <RowActions entry={entry} />
                            </div>
                            <section>
                                <h4 className="mb-1 px-2 text-[13px] font-semibold" style={{ color: g.text }}>
                                    Rows that point here
                                </h4>
                                <Pointers table={m.table} entry={entry} />
                            </section>
                        </div>
                        <div className={`min-w-0 flex-1 ${wide ? "overflow-y-auto overscroll-contain [scrollbar-width:thin]" : ""}`}>
                            {m.viewer && column ? (
                                <div className="max-w-[560px] px-2 pt-1">
                                    <CellViewer entry={entry} column={column} onClose={() => m.setViewer(false)} />
                                </div>
                            ) : (
                                <RowForm entry={entry} table={m.table} editable={!m.readOnly} columns={width >= 1240 ? 3 : 2} />
                            )}
                        </div>
                    </div>
                ) : null}
            </div>
        </div>
    );
}

function HoverActions({ entry }: { entry: GridEntry }) {
    const m = useRows();
    const first = m.table.columns[0].name;
    const unfolded = m.openKey === entry.key;
    return (
        <>
            <button
                type="button"
                onClick={() => {
                    if (unfolded) return m.setOpen(false);
                    m.select(entry.key, m.cursor?.key === entry.key ? m.cursor.column : first);
                    m.openRow(entry.key);
                }}
                className="inline-flex h-7 items-center gap-1 rounded-[7px] px-2 text-[12.5px] no-underline transition-colors duration-150 hover:bg-white/[0.08]"
                style={{ color: g.text, textDecoration: "none" }}
            >
                {unfolded ? <ChevronUp size={13} strokeWidth={1.6} aria-hidden /> : <ChevronDown size={13} strokeWidth={1.6} aria-hidden />}
                {unfolded ? "Fold" : "Open"}
            </button>
            {m.readOnly ? null : <IconButton label={entry.status === "deleted" ? "Keep the row" : "Delete the row"} icon={entry.status === "deleted" ? Undo2 : Trash2} onClick={() => m.deleteRows([entry.key])} />}
        </>
    );
}

function Tray() {
    const m = useRows();
    const reduced = useReducedMotion();
    return (
        <AnimatePresence initial={false}>
            {m.changes && m.view === "rows" ? (
                <motion.div initial={reduced ? false : { height: 0 }} animate={{ height: 48 }} exit={reduced ? undefined : { height: 0 }} transition={{ duration: 0.16, ease }} className="shrink-0 overflow-hidden" style={{ boxShadow: `inset 0 1px 0 ${g.line}`, background: "#1B1B1A" }}>
                    <div className="flex h-12 items-center gap-4 px-5">
                        <ChangesSummary />
                        <span className="text-[12.5px]" style={{ color: g.mute }}>
                            Waiting for cmd-S
                        </span>
                        <span className="ml-auto flex items-center gap-1">
                            <Button size="sm" tone="ghost" onClick={m.undo} disabled={!m.canUndo}>
                                Undo
                            </Button>
                            <Button size="sm" tone="ghost" onClick={m.discard}>
                                Discard
                            </Button>
                            <Button size="sm" tone="primary" onClick={() => m.setReview(true)}>
                                Review {m.changes} {m.changes === 1 ? "change" : "changes"}
                            </Button>
                        </span>
                    </div>
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

function Layout() {
    const m = useRows();
    const [box, width] = useBoxWidth<HTMLDivElement>();
    const conditions = m.applied.flat().length;
    const unfolded = m.view === "rows" && m.openKey ? { key: m.openKey, content: <Unfolded width={width} /> } : null;
    return (
        <div ref={box} className="flex h-full min-h-0 flex-col" style={{ background: g.sheet }}>
            <div className="flex h-12 shrink-0 items-center gap-3 px-2.5" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                <TableTabs />
                <div className="ml-auto flex shrink-0 items-center gap-2">
                    <ProductionSwitch />
                    <ConnectionPicker compact />
                </div>
            </div>
            <header className="flex shrink-0 items-end gap-3 px-5 pb-3 pt-4">
                <div className="min-w-0">
                    <div className="flex items-center gap-2.5">
                        <h2 className="truncate text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                            {m.table.name}
                        </h2>
                        <TableMarks />
                    </div>
                    <RowCount className="mt-0.5" />
                </div>
                <div className="ml-auto flex shrink-0 items-center gap-1">
                    {m.view === "rows" ? (
                        <>
                            <Button size="sm" tone={m.filterOpen ? "quiet" : "ghost"} icon={ListFilter} onClick={() => (m.filterOpen ? m.setFilterOpen(false) : m.openFilter())} aria-expanded={m.filterOpen}>
                                {conditions ? `Filter, ${conditions}` : "Filter"}
                            </Button>
                            <ExportButton iconOnly initialOpen={m.state === "export"} />
                            {m.readOnly ? null : <AddRowButton iconOnly />}
                        </>
                    ) : null}
                    <span className="ml-2">
                        <ViewTabs />
                    </span>
                </div>
            </header>
            {m.view === "rows" ? <MigrationLine className="mx-5 mb-3" /> : null}
            {m.filterOpen && m.view === "rows" ? <FilterBar /> : null}
            {m.view === "sql" ? (
                <CreateView />
            ) : (
                <div className="relative min-h-0 flex-1" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                    <RowsGrid density="roomy" className="h-full" expanded={unfolded} rowActions={(entry) => <HoverActions entry={entry} />} />
                </div>
            )}
            <Tray />
        </div>
    );
}

export function VariantD({ state }: { state: string | null }) {
    const model = useRowsModel({ state, autoOpen: false });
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
