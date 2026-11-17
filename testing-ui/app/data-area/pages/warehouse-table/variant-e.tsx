"use client";

// E, Days column: names only in the tree, the facts of a table wait for the hover. The days stand in their own
// column beside the editor, newest on top, every Monday named: a calendar you read down, and drag along to pick.

import { CodeBlock, MenuButton, ProductionFrame, Segmented, SendToAgent, fmt, g } from "../../kit";
import { ChevronDown, PanelLeft } from "lucide-react";
import { AfterRun, AskSheet, ConnectionLine, CostLine, PartitionStrip, Preview, PreviewNote, Results, RunButton, SchemaTree, SqlEditor, TableTree, VerticalDayLabels, connection, keptWords, queryTag, stripOf, useWarehouse, useWidth, type Tab } from "./parts";

const tabs: { id: Tab; label: string }[] = [
    { id: "preview", label: "Preview" },
    { id: "schema", label: "Schema" },
    { id: "query", label: "Query" },
];

export function DaysColumn({ state }: { state: string | null }) {
    const w = useWarehouse(state);
    const [ref, width] = useWidth<HTMLDivElement>();
    const narrow = width < 1100;
    const { table } = w;
    const strip = stripOf(w);
    const words = strip ? keptWords(strip.kept, strip.parts, strip.reason) : null;
    return (
        <ProductionFrame on={connection?.tag === "production"}>
            <div ref={ref} className="flex h-full min-h-0">
                {narrow ? null : (
                    <aside aria-label="Tables" className="flex w-[216px] shrink-0 flex-col" style={{ background: "rgba(0,0,0,0.13)" }}>
                        <div className="px-4 pb-3 pt-4">
                            <ConnectionLine />
                        </div>
                        <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-4 [scrollbar-width:thin]">
                            <TableTree w={w} mode="quiet" />
                        </div>
                        <p className="px-4 pb-4 text-[12px] leading-[17px]" style={{ color: g.mute }}>
                            Hover a table for its size, rows and last change.
                        </p>
                    </aside>
                )}

                <main className="flex min-w-0 flex-1 flex-col">
                    <header className={`flex shrink-0 items-center gap-3 pt-4 ${narrow ? "px-5" : "px-6"}`}>
                        {narrow ? (
                            <MenuButton label="Tables" width={340} className="h-8 gap-1.5 px-2" menu={(close) => <TableTree w={w} mode="full" onPicked={close} />}>
                                <PanelLeft size={15} strokeWidth={1.6} style={{ color: g.mute }} aria-hidden />
                                <span className="text-[14px] font-semibold">{table.name}</span>
                                <ChevronDown size={14} strokeWidth={1.6} style={{ color: g.mute }} aria-hidden />
                            </MenuButton>
                        ) : (
                            <h2 className="truncate text-[15px] font-semibold tracking-[-0.01em]">{table.name}</h2>
                        )}
                        <Segmented options={tabs} value={w.tab} onChange={w.setTab} label="View of the table" />
                        <div className="ml-auto">
                            <SendToAgent tagOf={() => queryTag(w)} tone="ghost" />
                        </div>
                    </header>

                    {w.tab === "query" ? (
                        <div className={`flex min-h-0 flex-1 flex-col pb-5 pt-4 ${narrow ? "px-5" : "px-6"}`}>
                            <div className="shrink-0 overflow-hidden rounded-[12px]" style={{ background: "rgba(255,255,255,0.03)" }}>
                                <SqlEditor w={w} minLines={8} className="max-h-[300px]" />
                            </div>
                            <div className="mt-3 flex shrink-0 items-start gap-4 px-1">
                                <CostLine w={w} className="flex-1 pt-1" />
                                <RunButton w={w} />
                            </div>
                            <AfterRun w={w} className="mt-4 shrink-0" />
                            <Results w={w} className={`min-h-0 flex-1 rounded-[12px] ${w.run.phase === "idle" ? "mt-4" : "mt-1"}`} />
                        </div>
                    ) : w.tab === "preview" ? (
                        <div className={`flex min-h-0 flex-1 flex-col pb-5 pt-3 ${narrow ? "px-5" : "px-6"}`}>
                            <PreviewNote table={table} className="mb-2.5 shrink-0" />
                            <Preview table={table} className="min-h-0 flex-1" onQuery={() => w.setTab("query")} />
                        </div>
                    ) : (
                        <div className={`min-h-0 flex-1 overflow-y-auto pb-6 pt-3 [scrollbar-width:thin] ${narrow ? "px-5" : "px-6"}`}>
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

                <aside aria-label="Days" className={`flex shrink-0 flex-col pb-4 pt-4 ${narrow ? "w-[196px] pl-2 pr-4" : "w-[236px] pl-3 pr-5"}`} style={{ background: "rgba(0,0,0,0.13)" }}>
                    {strip ? (
                        <>
                            <div className="shrink-0 pl-[60px]">
                                <p className="text-[13px] font-medium tabular-nums">{words?.count}</p>
                                <p className="mt-0.5 truncate text-[12.5px]" style={{ color: g.mute }}>
                                    {words?.range === "every day" ? `Every day of ${strip.table.name}` : words?.range}
                                </p>
                            </div>
                            <div className="mt-4 flex min-h-0 flex-1 gap-2">
                                <VerticalDayLabels parts={strip.parts} />
                                <div className="min-w-0 flex-1">
                                    <PartitionStrip w={w} vertical axis={false} gap={1.5} className="h-full" />
                                </div>
                            </div>
                            <p className="mt-3 shrink-0 pl-[60px] text-[12px] leading-[17px]" style={{ color: g.mute }}>
                                Drag along the days to pick them.
                            </p>
                        </>
                    ) : (
                        <div className="pl-2 pt-1">
                            <p className="text-[13px] font-medium">No days</p>
                            <p className="mt-1 text-[12.5px] leading-[18px]" style={{ color: g.mute }}>
                                {table.name} is not partitioned: every query reads all of it, {fmt.bytes(table.bytes)}.
                            </p>
                        </div>
                    )}
                </aside>
            </div>
            <AskSheet w={w} />
        </ProductionFrame>
    );
}
