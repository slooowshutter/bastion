"use client";

// B, Timeline: no tree, a breadcrumb whose last part opens the tables. The table's 90 days span the top of the page
// as a tall strip, the one picture of what a query costs: drag across it and the WHERE follows. The cost line is set
// larger, the Run button says the price, and a run above the cap asks in place, without covering the page.

import { CodeBlock, ProductionFrame, Segmented, SendToAgent, fmt, g } from "../../kit";
import { AfterRun, CostLine, InlineAsk, PartitionStrip, Preview, PreviewNote, Results, RunButton, SchemaTree, SqlEditor, TableBadges, TablePicker, changedOf, connection, keptWords, partitionWords, queryTag, rowsOf, stripOf, useWarehouse, useWidth, type Tab } from "./parts";

const tabs: { id: Tab; label: string }[] = [
    { id: "query", label: "Query" },
    { id: "preview", label: "Preview" },
    { id: "schema", label: "Schema" },
];

export function Timeline({ state }: { state: string | null }) {
    const w = useWarehouse(state);
    const [ref, width] = useWidth<HTMLDivElement>();
    const narrow = width < 1000;
    const { table } = w;
    const strip = stripOf(w);
    const words = strip ? keptWords(strip.kept, strip.parts, strip.reason) : null;
    const pad = narrow ? "px-5" : "px-8";
    return (
        <ProductionFrame on={connection?.tag === "production"}>
            <div ref={ref} className="flex h-full min-h-0 flex-col">
                <header className={`flex h-14 shrink-0 items-center gap-4 ${narrow ? "pl-4 pr-4" : "pl-6 pr-6"}`}>
                    <TablePicker w={w} />
                    <div className="ml-auto flex items-center gap-2">
                        <Segmented options={tabs} value={w.tab} onChange={w.setTab} label="View of the table" />
                        <SendToAgent tagOf={() => queryTag(w)} tone="ghost" />
                    </div>
                </header>

                {strip ? (
                    <section aria-label={`Days of ${strip.table.name}`} className={`shrink-0 pb-6 pt-2 ${pad}`}>
                        <div className="mb-3 flex items-baseline gap-3">
                            <span className="text-[15px] font-semibold tabular-nums tracking-[-0.01em]" style={{ color: g.text }}>
                                {words?.count}
                            </span>
                            <span className="text-[13px]" style={{ color: g.soft }}>
                                {words?.range === "every day" ? `every day of ${strip.table.name}` : words?.range}
                            </span>
                            <span className="ml-auto truncate text-[12.5px]" style={{ color: g.mute }}>
                                {narrow ? null : `${partitionWords(strip.table)}. `}Drag across the days to pick them.
                            </span>
                        </div>
                        <PartitionStrip w={w} height={narrow ? 96 : 128} annotate band gap={narrow ? 1 : 3} />
                    </section>
                ) : (
                    <section className={`shrink-0 pb-5 pt-1 ${pad}`}>
                        <div className="flex items-center gap-3 rounded-[12px] px-4 py-3 text-[13px]" style={{ background: "rgba(255,255,255,0.03)", color: g.mute }}>
                            <TableBadges table={table} />
                            {table.kind === "view"
                                ? "A view has no days of its own: it reads the days of events."
                                : `${table.name} is not partitioned: every query reads all of it, ${fmt.bytes(table.bytes)}.`}
                        </div>
                    </section>
                )}

                {w.tab === "query" ? (
                    <div className={`flex min-h-0 flex-1 flex-col pb-6 ${pad}`}>
                        <div className="shrink-0 overflow-hidden rounded-[12px]" style={{ background: "rgba(255,255,255,0.03)" }}>
                            <SqlEditor w={w} minLines={7} className="max-h-[230px]" />
                        </div>
                        <div className="mt-3.5 flex shrink-0 items-start gap-5">
                            <CostLine w={w} size="lg" className="flex-1 pt-1" />
                            <RunButton w={w} priced />
                        </div>
                        <InlineAsk w={w} className="mt-3 shrink-0" />
                        <AfterRun w={w} className="mt-4 shrink-0" />
                        <Results w={w} className={`min-h-0 flex-1 rounded-[12px] ${w.run.phase === "idle" ? "mt-3" : "mt-1"}`} />
                    </div>
                ) : w.tab === "preview" ? (
                    <div className={`flex min-h-0 flex-1 flex-col pb-6 ${pad}`}>
                        <PreviewNote table={table} className="mb-2.5 shrink-0" />
                        <Preview table={table} className="min-h-0 flex-1" onQuery={() => w.setTab("query")} />
                    </div>
                ) : (
                    <div className={`min-h-0 flex-1 overflow-y-auto pb-6 [scrollbar-width:thin] ${pad}`}>
                        <p className="mb-3 text-[13px]" style={{ color: g.mute }}>
                            {table.description} {table.kind === "view" ? null : `${fmt.bytes(table.bytes)} in ${rowsOf(table)}. ${changedOf(table)}.`}
                        </p>
                        <SchemaTree w={w} table={table} describe={!narrow} />
                        {table.query ? (
                            <div className="mt-6">
                                <h3 className="mb-2 text-[13px] font-medium">The query of the view</h3>
                                <CodeBlock code={table.query} />
                            </div>
                        ) : null}
                    </div>
                )}
            </div>
        </ProductionFrame>
    );
}
