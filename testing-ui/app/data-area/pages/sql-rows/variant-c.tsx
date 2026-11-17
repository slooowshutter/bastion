"use client";

// C, Workbench: a dense grid made for the keyboard. Row numbers and a pinned first column, the filter always shown as
// a line of chips, the selected row in a wide panel under the grid, and a quiet status line that says what the keys do.

import { X } from "lucide-react";
import { IconButton, ProductionFrame, g, mono } from "../../kit";
import { CellViewer, FollowedRow, Pointers, RowActions, RowForm, RowHeading } from "./detail";
import { RowsGrid } from "./grid";
import { RowsProvider, useRows, useRowsModel } from "./model";
import { AddRowButton, ChangesSummary, ConnectionPicker, CreateView, ExportButton, FilterBar, MigrationLine, NoRow, KeyHint, ProductionSwitch, ReviewSheet, RowCount, SchemaTree, TableMarks, TableSwitcher, ViewTabs, useBoxWidth } from "./parts";

function Below({ width }: { width: number }) {
    const m = useRows();
    const entry = m.cursorEntry;
    const column = m.cursor ? m.table.columns.find((item) => item.name === m.cursor?.column) : undefined;
    if (m.followed.length)
        return (
            <div className="h-full overflow-y-auto px-3 py-3 [scrollbar-width:thin]">
                <div className="max-w-[640px]">
                    <FollowedRow />
                </div>
            </div>
        );
    if (!entry) return <NoRow className="pt-14" />;
    const wide = width >= 900;
    return (
        <div className="flex h-full min-h-0">
            <div className="flex min-w-0 flex-1 flex-col">
                <div className="flex shrink-0 items-center gap-3 px-4 pb-1 pt-2.5">
                    <div className="min-w-0 flex-1">
                        <RowHeading table={m.table} entry={entry} />
                    </div>
                    <RowActions entry={entry} />
                    <IconButton label="Close the row" icon={X} onClick={() => m.setOpen(false)} />
                </div>
                <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-4 [scrollbar-width:thin]">
                    {m.viewer && column ? (
                        <div className="max-w-[560px] px-2 pt-1">
                            <CellViewer entry={entry} column={column} onClose={() => m.setViewer(false)} />
                        </div>
                    ) : (
                        <>
                            <RowForm entry={entry} table={m.table} editable={!m.readOnly} columns={wide ? 3 : 2} />
                            {wide ? null : (
                                <section className="pt-3">
                                    <h4 className="mb-1 px-2 text-[13px] font-semibold" style={{ color: g.text }}>
                                        Rows that point here
                                    </h4>
                                    <Pointers table={m.table} entry={entry} />
                                </section>
                            )}
                        </>
                    )}
                </div>
            </div>
            {wide ? (
                <section className="w-[260px] shrink-0 overflow-y-auto px-2 pb-4 pt-3 [scrollbar-width:thin]" style={{ boxShadow: `inset 1px 0 0 ${g.line}` }}>
                    <h4 className="mb-1 px-2 text-[13px] font-semibold" style={{ color: g.text }}>
                        Rows that point here
                    </h4>
                    <Pointers table={m.table} entry={entry} />
                </section>
            ) : null}
        </div>
    );
}

function StatusLine() {
    const m = useRows();
    const column = m.cursor ? m.table.columns.find((item) => item.name === m.cursor?.column) : undefined;
    const index = m.cursorEntry ? m.entries.findIndex((entry) => entry.key === m.cursorEntry?.key) - m.edits.added.length : -1;
    return (
        <footer className="flex h-8 shrink-0 items-center gap-4 px-4 text-[12px]" style={{ color: g.mute, boxShadow: `inset 0 1px 0 ${g.line}` }}>
            {m.cursorEntry && column ? (
                <span className="min-w-0 truncate tabular-nums">
                    {index >= 0 ? `Row ${index + 1}` : "New row"}, <span style={{ color: g.soft }}>{column.name}</span> <span className={mono}>{column.type.replace("timestamp with time zone", "timestamptz")}</span>
                </span>
            ) : (
                <span>No cell selected</span>
            )}
            <span className="ml-auto flex shrink-0 items-center gap-4">
                {m.changes ? (
                    <>
                        <ChangesSummary />
                        <button type="button" onClick={() => m.setReview(true)} className="rounded-md px-1.5 py-0.5 font-medium text-[var(--text)] hover:bg-[var(--tint)]">
                            Review {m.changes} {m.changes === 1 ? "change" : "changes"}
                        </button>
                        <KeyHint keys="⌘S">send</KeyHint>
                        <KeyHint keys="⌘Z">undo</KeyHint>
                    </>
                ) : m.readOnly ? (
                    <span>{m.tableReason ? "Read only" : "Edits are off"}</span>
                ) : (
                    <>
                        <KeyHint keys="↩">edit</KeyHint>
                        <KeyHint keys="Space">open</KeyHint>
                        <KeyHint keys="⌫">delete</KeyHint>
                        <KeyHint keys="⌘F">filter</KeyHint>
                    </>
                )}
            </span>
        </footer>
    );
}

function Layout() {
    const m = useRows();
    const [box, width] = useBoxWidth<HTMLDivElement>();
    const treeShown = width >= 1100;
    // The row's panel stays under the grid, so choosing a row never moves the rows.
    const below = m.view === "rows" && (m.open || !m.cursorEntry);
    const mainWidth = width - (treeShown ? 232 : 0);
    return (
        <div ref={box} className="flex h-full min-h-0" style={{ background: g.sheet }}>
            {treeShown ? (
                <aside className="flex w-[232px] shrink-0 flex-col pt-1.5" style={{ boxShadow: `inset -1px 0 0 ${g.line}` }}>
                    <div className="px-1.5 pb-1.5">
                        <ConnectionPicker />
                    </div>
                    <SchemaTree dense opened={m.state === "tables" ? ["public.enums", "enum.fight_status", "public.functions", "auth"] : []} />
                </aside>
            ) : null}
            <main className="flex min-w-0 flex-1 flex-col">
                <header className="flex h-11 shrink-0 items-center gap-2.5 pl-3 pr-2">
                    {treeShown ? (
                        <h2 className="truncate pl-1 text-[14px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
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
                                <ExportButton iconOnly={width < 1000} initialOpen={m.state === "export"} />
                                {m.readOnly ? null : <AddRowButton iconOnly={width < 1000} />}
                            </>
                        ) : null}
                        <span className="ml-1.5">
                            <ViewTabs />
                        </span>
                    </div>
                </header>
                {m.view === "rows" ? <MigrationLine className="mx-3 mb-2" /> : null}
                {m.view === "sql" ? (
                    <CreateView />
                ) : (
                    <>
                        <div style={{ boxShadow: `inset 0 1px 0 ${g.line}, inset 0 -1px 0 ${g.line}` }}>
                            <FilterBar mode="chips" />
                        </div>
                        <RowsGrid density="dense" numbered stickyFirst className="min-h-0 flex-1" />
                        {below ? (
                            <div className="h-[36%] max-h-[340px] min-h-[220px] shrink-0" style={{ boxShadow: `inset 0 1px 0 ${g.line}`, background: "#1B1B1A" }}>
                                <Below width={mainWidth} />
                            </div>
                        ) : null}
                        <StatusLine />
                    </>
                )}
            </main>
        </div>
    );
}

export function VariantC({ state }: { state: string | null }) {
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
