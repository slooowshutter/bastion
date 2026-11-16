"use client";

// B, Full width: no tree. A breadcrumb (connection, schema, table) switches tables from a panel under the name, the
// grid takes the whole width, and a row opens in a sheet that slides over the grid from the right.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ChevronDown, ChevronUp, ListFilter, Maximize2, X } from "lucide-react";
import { Button, IconButton, ProductionFrame, ease, floatShadow, g } from "../../kit";
import { CellViewer, FollowedRow, Pointers, RowActions, RowForm, RowHeading } from "./detail";
import { RowsGrid } from "./grid";
import { RowsProvider, useRows, useRowsModel } from "./model";
import { AddRowButton, ChangesSummary, ConnectionPicker, CreateView, ExportButton, FilterBar, MigrationLine, ProductionSwitch, ReviewSheet, RowCount, TableMarks, TableSwitcher, ViewTabs, useBoxWidth } from "./parts";

function RowSheet({ width }: { width: number }) {
    const m = useRows();
    const reduced = useReducedMotion();
    const entry = m.cursorEntry;
    const column = m.cursor ? m.table.columns.find((item) => item.name === m.cursor?.column) : undefined;
    const shown = m.view === "rows" && m.open && (!!entry || m.followed.length > 0);
    const index = entry ? m.entries.findIndex((item) => item.key === entry.key) : -1;
    return (
        <AnimatePresence>
            {shown ? (
                <>
                    <motion.div key="dim" initial={reduced ? false : { opacity: 0 }} animate={{ opacity: 1 }} exit={reduced ? undefined : { opacity: 0 }} transition={{ duration: 0.16 }} className="absolute inset-0 z-30" style={{ background: "rgba(14,14,13,0.5)" }} onClick={() => m.setOpen(false)} aria-hidden />
                    <motion.aside
                        key="sheet"
                        role="dialog"
                        aria-label="The selected row"
                        initial={reduced ? false : { x: 24, opacity: 0 }}
                        animate={{ x: 0, opacity: 1 }}
                        exit={reduced ? undefined : { x: 24, opacity: 0 }}
                        transition={{ duration: 0.18, ease }}
                        onKeyDown={(event) => {
                            if (event.key === "Escape") m.setOpen(false);
                        }}
                        className="absolute bottom-2 right-2 top-2 z-40 flex flex-col overflow-hidden rounded-[14px]"
                        style={{ width, background: "#232322", boxShadow: floatShadow }}
                    >
                        {m.followed.length ? (
                            <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-6 pt-4 [scrollbar-width:thin]">
                                <FollowedRow />
                            </div>
                        ) : entry ? (
                            <>
                                <header className="flex items-start gap-2 px-5 pb-3 pt-4">
                                    <div className="min-w-0 flex-1">
                                        <RowHeading table={m.table} entry={entry} size="lg" />
                                    </div>
                                    <IconButton label="Previous row" icon={ChevronUp} onClick={() => m.moveCursor(-1, 0)} />
                                    <IconButton label="Next row" icon={ChevronDown} onClick={() => m.moveCursor(1, 0)} />
                                    <IconButton label="Close the row" icon={X} onClick={() => m.setOpen(false)} />
                                </header>
                                <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-6 [scrollbar-width:thin]">
                                    {m.viewer && column ? (
                                        <div className="px-2">
                                            <CellViewer entry={entry} column={column} onClose={() => m.setViewer(false)} />
                                        </div>
                                    ) : (
                                        <div className="space-y-5">
                                            <div className="px-2">
                                                <RowActions entry={entry} />
                                            </div>
                                            <section>
                                                <h4 className="mb-1 px-2 text-[13px] font-semibold" style={{ color: g.text }}>
                                                    Rows that point here
                                                </h4>
                                                <Pointers table={m.table} entry={entry} />
                                            </section>
                                            <section>
                                                <h4 className="mb-1 px-2 text-[13px] font-semibold" style={{ color: g.text }}>
                                                    Values
                                                </h4>
                                                <RowForm entry={entry} table={m.table} editable={!m.readOnly} />
                                            </section>
                                        </div>
                                    )}
                                </div>
                                <footer className="flex h-10 shrink-0 items-center px-5 text-[12px] tabular-nums" style={{ color: g.mute, boxShadow: `inset 0 1px 0 ${g.line}` }}>
                                    Row {index + 1 - m.edits.added.length > 0 ? index + 1 - m.edits.added.length : "new"} of the {m.entries.length - m.edits.added.length} read
                                    <span className="ml-auto">Escape closes</span>
                                </footer>
                            </>
                        ) : null}
                    </motion.aside>
                </>
            ) : null}
        </AnimatePresence>
    );
}

function Layout() {
    const m = useRows();
    const [box, width] = useBoxWidth<HTMLDivElement>();
    const conditions = m.applied.flat().length;
    const narrow = width < 1000;
    return (
        <div ref={box} className="relative flex h-full min-h-0 flex-col" style={{ background: g.sheet }}>
            <header className="flex h-[52px] shrink-0 items-center gap-1 pl-2.5 pr-3">
                <nav aria-label="Where" className="flex min-w-0 items-center gap-0.5">
                    <ConnectionPicker compact />
                    <span aria-hidden className="px-0.5 text-[13px]" style={{ color: g.faint }}>
                        /
                    </span>
                    {narrow ? null : (
                        <>
                            <span className="px-1 text-[13.5px]" style={{ color: g.mute }}>
                                {m.table.schema}
                            </span>
                            <span aria-hidden className="px-0.5 text-[13px]" style={{ color: g.faint }}>
                                /
                            </span>
                        </>
                    )}
                    <TableSwitcher size="lg" initialOpen={m.state === "tables"} />
                </nav>
                <span className="ml-1.5 flex min-w-0 items-center gap-2.5">
                    <TableMarks />
                    <RowCount />
                </span>
                <div className="ml-auto flex shrink-0 items-center gap-1">
                    <ProductionSwitch className="mr-2" />
                    {m.view === "rows" ? (
                        <>
                            <IconButton label={conditions ? `Filter, ${conditions} conditions` : "Filter"} icon={ListFilter} active={m.filterOpen} onClick={() => (m.filterOpen ? m.setFilterOpen(false) : m.openFilter())} />
                            <ExportButton iconOnly initialOpen={m.state === "export"} />
                            {m.readOnly ? null : <AddRowButton iconOnly />}
                            {m.changes ? (
                                <Button size="sm" tone="primary" onClick={() => m.setReview(true)} className="ml-1.5">
                                    Review {m.changes} {m.changes === 1 ? "change" : "changes"}
                                </Button>
                            ) : null}
                        </>
                    ) : null}
                    <span className="ml-2">
                        <ViewTabs />
                    </span>
                </div>
            </header>
            {m.view === "rows" ? <MigrationLine className="mx-4 mb-2.5" /> : null}
            {m.filterOpen && m.view === "rows" ? <FilterBar /> : null}
            {m.changes && m.view === "rows" ? (
                <div className="flex h-9 shrink-0 items-center gap-3 px-5 text-[12.5px]" style={{ background: "rgba(232,196,104,0.06)", boxShadow: `inset 0 1px 0 ${g.line}`, color: g.soft }}>
                    <ChangesSummary />
                    <span style={{ color: g.mute }}>Waiting for cmd-S. cmd-Z undoes the last one.</span>
                    <button type="button" onClick={m.discard} className="ml-auto rounded-md px-1.5 py-0.5 text-[12.5px] text-[var(--soft)] hover:bg-[var(--tint)] hover:text-[var(--text)]">
                        Discard all
                    </button>
                </div>
            ) : null}
            {m.view === "sql" ? (
                <CreateView />
            ) : (
                <div className="relative min-h-0 flex-1" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                    <RowsGrid density="calm" className="h-full" />
                    {m.cursorEntry && !m.open ? (
                        <button
                            type="button"
                            onClick={() => m.setOpen(true)}
                            className="absolute bottom-4 right-4 z-20 inline-flex h-8 items-center gap-2 rounded-[10px] px-3 text-[12.5px] transition-colors duration-150 hover:bg-white/[0.1]"
                            style={{ background: g.menu, boxShadow: floatShadow, color: g.text }}
                        >
                            <Maximize2 size={13} strokeWidth={1.6} aria-hidden />
                            Open the row
                            <span className="text-[11.5px]" style={{ color: g.mute }}>
                                Space
                            </span>
                        </button>
                    ) : null}
                </div>
            )}
            <RowSheet width={Math.min(500, Math.max(360, width - 64))} />
        </div>
    );
}

export function VariantB({ state }: { state: string | null }) {
    const model = useRowsModel({ state, autoOpen: false, openAtStart: false });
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
