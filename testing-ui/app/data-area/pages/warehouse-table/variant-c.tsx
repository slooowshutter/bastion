"use client";

// C, Workbench: dense, and everything at once. The tree, the editor and the fields stand side by side; the rows
// below switch between the free preview and the result. Each field says what it adds to the bill over the days kept,
// with a dot on the ones the query reads, so cutting a column is as plain as cutting a day.

import { Columns3 } from "lucide-react";
import { useEffect, useState } from "react";
import { IconButton, ProductionFrame, Segmented, SendToAgent, fmt, g } from "../../kit";
import { AfterRun, AskSheet, ConnectionLine, CostLine, PartitionStrip, Preview, Results, RunButton, SchemaTree, SqlEditor, TableBadges, TableTree, addField, changedOf, connection, keptWords, queryTag, rowsOf, stripOf, useWarehouse, useWidth } from "./parts";
import { previewRows } from "./logic";

export function Workbench({ state }: { state: string | null }) {
    const w = useWarehouse(state);
    const [ref, width] = useWidth<HTMLDivElement>();
    const narrow = width < 1180;
    const [fieldsOpen, setFieldsOpen] = useState(false);
    // The rows below follow the page's view: a table opens on its free preview, and a run brings its result.
    const shownBottom = w.tab === "preview" ? "preview" : "rows";
    const setBottom = (id: "rows" | "preview") => w.setTab(id === "preview" ? "preview" : "query");
    const phase = w.run.phase;
    const { setTab } = w;
    useEffect(() => {
        if (phase === "running") setTab("query");
    }, [phase, setTab]);
    const { table } = w;
    const strip = stripOf(w);
    const words = strip ? keptWords(strip.kept, strip.parts, strip.reason) : null;
    const keptCount = strip ? strip.kept.filter(Boolean).length : null;
    const read = w.dry.kind === "read" ? w.dry.reads.find((item) => item.table === table || item.via === table) : null;
    const fields = (
        <aside aria-label={`Fields of ${table.name}`} className="flex h-full w-[300px] shrink-0 flex-col" style={{ background: "rgba(0,0,0,0.13)" }}>
            <div className="flex h-10 shrink-0 items-center gap-2 px-3.5">
                <span className="text-[12.5px] font-medium">Fields</span>
                <span className="text-[12px]" style={{ color: g.mute }}>
                    {read ? `${read.columns.length} read` : null}
                </span>
                <span className="ml-auto text-[12px]" style={{ color: g.mute }}>
                    {table.kind === "view" ? "Reads events" : keptCount !== null ? `Over ${keptCount} ${keptCount === 1 ? "day" : "days"}` : "Whole table"}
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-3 [scrollbar-width:thin]">
                <SchemaTree w={w} table={table} dense cost onPick={(path) => addField(w, path)} />
            </div>
            <p className="shrink-0 px-3.5 pb-3 pt-2 text-[12px] leading-[17px]" style={{ color: g.mute, boxShadow: `inset 0 1px 0 ${g.line}` }}>
                {table.kind === "view" ? "A view has no bytes of its own: a query of it reads event_timestamp, event_name and user_id over every day of events." : "A query pays for the fields it names, in the days it keeps. Click a field to add it."}
            </p>
        </aside>
    );
    return (
        <ProductionFrame on={connection?.tag === "production"}>
            <div ref={ref} className="relative flex h-full min-h-0">
                <aside aria-label="Tables" className="flex w-[268px] shrink-0 flex-col" style={{ background: "rgba(0,0,0,0.13)" }}>
                    <div className="px-3.5 pb-2.5 pt-3">
                        <ConnectionLine />
                    </div>
                    <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-3 [scrollbar-width:thin]">
                        <TableTree w={w} mode="dense" />
                    </div>
                </aside>

                <main className="flex min-w-0 flex-1 flex-col">
                    <header className="flex h-10 shrink-0 items-center gap-2.5 pl-4 pr-2.5">
                        <h2 className="truncate text-[13.5px] font-semibold">{table.name}</h2>
                        <TableBadges table={table} compact />
                        <span className="truncate text-[12px] tabular-nums" style={{ color: g.mute }}>
                            {table.kind === "view" ? "Saved query on events" : `${fmt.bytes(table.bytes)}, ${rowsOf(table)}`}
                            {narrow ? null : `. ${changedOf(table)}`}
                        </span>
                        <div className="ml-auto flex items-center gap-1">
                            <SendToAgent tagOf={() => queryTag(w)} tone="ghost" />
                            {narrow ? <IconButton label="Fields" icon={Columns3} active={fieldsOpen} onClick={() => setFieldsOpen(!fieldsOpen)} /> : null}
                        </div>
                    </header>
                    <div className="flex min-h-0 basis-[33%] flex-col" style={{ background: "rgba(255,255,255,0.025)", boxShadow: `inset 0 1px 0 ${g.line}, inset 0 -1px 0 ${g.line}` }}>
                        <SqlEditor w={w} minLines={6} className="min-h-0 flex-1 text-[12.5px]" />
                    </div>
                    <div className="flex shrink-0 items-center gap-4 py-2 pl-4 pr-2.5">
                        <CostLine w={w} notes={!narrow} className="min-w-0 flex-1" />
                        {strip && !narrow ? (
                            <div className="flex shrink-0 items-center gap-3">
                                <span className="text-right text-[12px] leading-[16px] tabular-nums" style={{ color: g.mute }}>
                                    {words?.count}
                                    <br />
                                    {words?.range}
                                </span>
                                <div className="w-[200px]">
                                    <PartitionStrip w={w} height={32} axis={false} gap={1} />
                                </div>
                            </div>
                        ) : null}
                        <RunButton w={w} size="sm" />
                    </div>
                    <div className="flex h-9 shrink-0 items-center gap-3 pl-4 pr-2.5" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                        <Segmented
                            size="sm"
                            label="Rows below"
                            value={shownBottom}
                            onChange={setBottom}
                            options={[
                                { id: "rows", label: "Result" },
                                { id: "preview", label: table.kind === "view" ? "Preview" : `Preview, ${previewRows(table).length} rows free` },
                            ]}
                        />
                        {shownBottom === "rows" ? <AfterRun w={w} className="min-w-0 flex-1 [&_p]:text-[12.5px]" /> : null}
                    </div>
                    {shownBottom === "rows" ? <Results w={w} density="dense" className="min-h-0 flex-1" /> : <Preview table={table} density="dense" className="min-h-0 flex-1" onQuery={() => setBottom("rows")} />}
                </main>

                {narrow ? (fieldsOpen ? <div className="absolute inset-y-0 right-0 z-20 shadow-[-24px_0_48px_-24px_rgba(8,8,6,0.9)]">{fields}</div> : null) : fields}
            </div>
            <AskSheet w={w} />
        </ProductionFrame>
    );
}
