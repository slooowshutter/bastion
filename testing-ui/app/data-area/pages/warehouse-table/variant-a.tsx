"use client";

// A, Studio: BigQuery Studio's shape. The tree on the left with each table's size, rows and badges; the table in
// three tabs (the free preview first, because opening a table never costs money); the cost line and the days right
// under the editor, where the eye already is when it types.

import { CodeBlock, ProductionFrame, Segmented, SendToAgent, fmt, g } from "../../kit";
import { AfterRun, AskSheet, ConnectionLine, CostLine, PartitionStrip, Preview, PreviewNote, Results, RunButton, SchemaTree, SqlEditor, TableBadges, TableTree, changedOf, connection, keptWords, queryTag, rowsOf, stripOf, useWarehouse, useWidth, type Tab } from "./parts";

const tabs: { id: Tab; label: string }[] = [
    { id: "preview", label: "Preview" },
    { id: "schema", label: "Schema" },
    { id: "query", label: "Query" },
];

export function Studio({ state }: { state: string | null }) {
    const w = useWarehouse(state);
    const [ref, width] = useWidth<HTMLDivElement>();
    const narrow = width < 1100;
    const { table } = w;
    const strip = stripOf(w);
    return (
        <ProductionFrame on={connection?.tag === "production"}>
            <div ref={ref} className="flex h-full min-h-0">
                <aside className="flex shrink-0 flex-col" style={{ width: narrow ? 236 : 288, background: "rgba(0,0,0,0.13)" }} aria-label="Tables">
                    <div className="px-4 pb-4 pt-4">
                        <ConnectionLine stacked />
                    </div>
                    <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-4 [scrollbar-width:thin]">
                        <TableTree w={w} mode="full" />
                    </div>
                </aside>

                <main className="flex min-w-0 flex-1 flex-col">
                    <header className={`shrink-0 pt-5 ${narrow ? "px-5" : "px-7"}`}>
                        <div className="flex items-start gap-4">
                            <div className="min-w-0 flex-1">
                                <div className="flex items-center gap-2.5">
                                    <h2 className="truncate text-[15px] font-semibold tracking-[-0.01em]">{table.name}</h2>
                                    <TableBadges table={table} />
                                </div>
                                <p className="mt-1 truncate text-[13px]" style={{ color: g.mute }}>
                                    {table.description}
                                </p>
                            </div>
                            <SendToAgent tagOf={() => queryTag(w)} />
                        </div>
                        <div className="mt-4 flex items-center gap-5">
                            <Segmented options={tabs} value={w.tab} onChange={w.setTab} label="View of the table" />
                            <span className="truncate text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                {table.kind === "view" ? "A saved query on events" : `${fmt.bytes(table.bytes)} in ${rowsOf(table)}`}
                                {narrow ? null : <span>. {changedOf(table)}.</span>}
                            </span>
                        </div>
                    </header>

                    {w.tab === "query" ? (
                        <div className={`flex min-h-0 flex-1 flex-col pb-5 pt-4 ${narrow ? "px-5" : "px-7"}`}>
                            <div className="shrink-0 overflow-hidden rounded-[12px]" style={{ background: "rgba(255,255,255,0.03)" }}>
                                <SqlEditor w={w} minLines={7} className="max-h-[260px]" />
                                <div className="flex items-center gap-4 px-4 py-3" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                                    <CostLine w={w} className="flex-1" />
                                    <RunButton w={w} />
                                </div>
                            </div>
                            {strip ? (
                                <div className="mt-5 shrink-0">
                                    <div className="mb-2.5 flex items-baseline gap-3 text-[13px]">
                                        <span className="font-medium">Days of {strip.table.name}</span>
                                        <span className="tabular-nums" style={{ color: g.mute }}>
                                            {keptWords(strip.kept, strip.parts, strip.reason).phrase}
                                        </span>
                                        {narrow ? null : (
                                            <span className="ml-auto text-[12px]" style={{ color: g.mute }}>
                                                Drag across the days to pick them
                                            </span>
                                        )}
                                    </div>
                                    <PartitionStrip w={w} height={52} />
                                </div>
                            ) : null}
                            <AfterRun w={w} className="mt-4 shrink-0" />
                            <Results w={w} className={`min-h-0 flex-1 rounded-[12px] ${w.run.phase === "idle" ? "mt-4" : "mt-2"}`} />
                        </div>
                    ) : w.tab === "preview" ? (
                        <div className={`flex min-h-0 flex-1 flex-col pb-5 pt-3 ${narrow ? "px-5" : "px-7"}`}>
                            <PreviewNote table={table} className="mb-2.5 shrink-0" />
                            <Preview table={table} className="min-h-0 flex-1" onQuery={() => w.setTab("query")} />
                        </div>
                    ) : (
                        <div className={`min-h-0 flex-1 overflow-y-auto pb-6 pt-3 [scrollbar-width:thin] ${narrow ? "px-5" : "px-7"}`}>
                            <SchemaTree w={w} table={table} describe={!narrow} />
                            {table.query ? (
                                <div className="mt-6">
                                    <h3 className="mb-2 text-[13px] font-medium">The query of the view</h3>
                                    <CodeBlock code={table.query} />
                                </div>
                            ) : null}
                        </div>
                    )}
                </main>
            </div>
            <AskSheet w={w} />
        </ProductionFrame>
    );
}
