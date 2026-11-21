"use client";

// A, Three panes: the tree on the left, the grid in the middle, the selected row docked on the right. The familiar
// browser, calm rows, the filter under the title on cmd-F, and the edits gathered in one floating bar.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ListFilter, X } from "lucide-react";
import { Button, IconButton, ProductionFrame, ease, floatShadow, g } from "../../kit";
import { CellViewer, FollowedRow, Pointers, RowActions, RowForm, RowHeading } from "./detail";
import { RowsGrid } from "./grid";
import { RowsProvider, useRows, useRowsModel } from "./model";
import { AddRowButton, ChangesSummary, ConnectionPicker, CreateView, ExportButton, FilterBar, MigrationLine, NoRow, ProductionSwitch, ReviewSheet, RowCount, SchemaTree, TableMarks, TableSwitcher, ViewTabs, useBoxWidth } from "./parts";

function Panel() {
    const m = useRows();
    const entry = m.cursorEntry;
    const column = m.cursor ? m.table.columns.find((item) => item.name === m.cursor?.column) : undefined;
    if (m.followed.length) return <FollowedRow />;
    if (!entry) return <NoRow className="pt-24" />;
    if (m.viewer && column) return <CellViewer entry={entry} column={column} onClose={() => m.setViewer(false)} />;
    return (
        <div className="space-y-5">
            <div className="flex items-start gap-2">
                <div className="min-w-0 flex-1 px-2 pt-0.5">
                    <RowHeading table={m.table} entry={entry} />
                </div>
                <IconButton label="Close the row" icon={X} onClick={() => m.setOpen(false)} />
            </div>
            <div className="px-2">
                <RowActions entry={entry} />
            </div>
            <section className="px-2">
                <h4 className="mb-2 text-[13px] font-semibold" style={{ color: g.text }}>
                    Rows that point here
                </h4>
                <Pointers table={m.table} entry={entry} layout="grid" />
            </section>
            <section>
                <h4 className="mb-1 px-2 text-[13px] font-semibold" style={{ color: g.text }}>
                    Values
                </h4>
                <RowForm entry={entry} table={m.table} editable={!m.readOnly} />
            </section>
        </div>
    );
}

/** The edits waiting for cmd-S, in one bar floating over the bottom of the grid. */
function ChangesBar() {
    const m = useRows();
    const reduced = useReducedMotion();
    return (
        <AnimatePresence>
            {m.changes ? (
                <motion.div
                    initial={reduced ? false : { opacity: 0, y: 8 }}
                    animate={{ opacity: 1, y: 0 }}
                    exit={reduced ? undefined : { opacity: 0, y: 8 }}
                    transition={{ duration: 0.16, ease }}
                    className="absolute bottom-4 left-1/2 z-30 flex -translate-x-1/2 items-center gap-4 rounded-[14px] py-1.5 pl-4 pr-1.5"
                    style={{ background: g.menu, boxShadow: floatShadow }}
                >
                    <ChangesSummary />
                    <span className="flex items-center gap-1">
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
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

function Layout() {
    const m = useRows();
    const [box, width] = useBoxWidth<HTMLDivElement>();
    const treeShown = width >= 1080;
    const overlay = width < 1100;
    const panelWidth = width >= 1400 ? 376 : 344;
    // The panel stays docked; only its close button folds it, until the next row is chosen.
    const showPanel = m.view === "rows" && (m.open || !m.cursorEntry);
    const conditions = m.applied.flat().length;
    // In the dock the tab is narrow: the actions keep their icons and lose their words.
    const tight = width < 1000;
    return (
        <div ref={box} className="relative flex h-full min-h-0" style={{ background: g.sheet }}>
            {treeShown ? (
                <aside className="flex w-[248px] shrink-0 flex-col pt-2" style={{ boxShadow: `inset -1px 0 0 ${g.line}` }}>
                    <div className="px-2 pb-2">
                        <ConnectionPicker />
                    </div>
                    <SchemaTree opened={m.state === "tables" ? ["public.enums", "enum.fight_status", "public.functions", "auth"] : []} />
                </aside>
            ) : null}
            <main className="flex min-w-0 flex-1 flex-col">
                <header className="flex h-[54px] shrink-0 items-center gap-3 pl-4 pr-3">
                    <div className="flex min-w-0 items-center gap-2.5">
                        {treeShown ? (
                            <h2 className="truncate text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                                {m.table.name}
                            </h2>
                        ) : (
                            <TableSwitcher size="lg" initialOpen={m.state === "tables"} />
                        )}
                        <TableMarks />
                        <RowCount />
                    </div>
                    <div className="ml-auto flex shrink-0 items-center gap-1">
                        <ProductionSwitch className="mr-2" />
                        {m.view === "rows" ? (
                            <>
                                {tight ? (
                                    <IconButton label={conditions ? `Filter, ${conditions} conditions` : "Filter"} icon={ListFilter} active={m.filterOpen} onClick={() => (m.filterOpen ? m.setFilterOpen(false) : m.openFilter())} />
                                ) : (
                                    <Button size="sm" tone={m.filterOpen ? "quiet" : "ghost"} icon={ListFilter} onClick={() => (m.filterOpen ? m.setFilterOpen(false) : m.openFilter())} aria-expanded={m.filterOpen}>
                                        {conditions ? `Filter, ${conditions}` : "Filter"}
                                    </Button>
                                )}
                                <ExportButton iconOnly={tight} initialOpen={m.state === "export"} />
                                {m.readOnly ? null : <AddRowButton iconOnly={tight} />}
                            </>
                        ) : null}
                        <span className="ml-2">
                            <ViewTabs />
                        </span>
                    </div>
                </header>
                {m.view === "rows" ? <MigrationLine className="mx-4 mb-2.5" /> : null}
                {m.filterOpen && m.view === "rows" ? <FilterBar /> : null}
                {m.view === "sql" ? (
                    <CreateView />
                ) : (
                    <div className="relative min-h-0 flex-1" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                        <RowsGrid density="calm" className="h-full" />
                        <ChangesBar />
                    </div>
                )}
            </main>
            {showPanel ? (
                <aside
                    aria-label="The selected row"
                    className={`flex shrink-0 flex-col overflow-y-auto px-2 pb-6 pt-3 [scrollbar-width:thin] ${overlay ? "absolute bottom-2 right-2 top-2 z-40 rounded-[14px]" : ""}`}
                    style={{ width: panelWidth, background: overlay ? "#232322" : g.sheet, boxShadow: overlay ? floatShadow : `inset 1px 0 0 ${g.line}` }}
                >
                    <Panel />
                </aside>
            ) : null}
        </div>
    );
}

export function VariantA({ state }: { state: string | null }) {
    const model = useRowsModel({ state, autoOpen: true });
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
