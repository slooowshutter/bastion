"use client";

// D, Reading: the table reads like a page, top to bottom: what it is, its 90 days, its fields, a free look at its
// rows. Nothing about cost shows until you query; then the editor rises as a sheet from the bottom, and the days on
// the page above light up as the WHERE changes. Dragging across the days opens the sheet on them.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Play, X } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { Button, CodeBlock, IconButton, ProductionFrame, Section, SendToAgent, ease, fmt, g, mono } from "../../kit";
import { AfterRun, CostLine, InlineAsk, PartitionStrip, Preview, Results, RunButton, SchemaTree, SqlEditor, TableBadges, TablePicker, changedOf, connection, keptWords, queryTag, stripOf, useWarehouse, useWidth } from "./parts";
import { partitionColumn, previewRows, projectId } from "./logic";

export function Reading({ state }: { state: string | null }) {
    const w = useWarehouse(state);
    const [ref, width] = useWidth<HTMLDivElement>();
    const narrow = width < 1000;
    const [open, setOpen] = useState(state !== "preview" && state !== "schema");
    const reduced = useReducedMotion();
    const scroller = useRef<HTMLDivElement>(null);
    const { table } = w;
    const strip = stripOf(w);
    const words = strip ? keptWords(strip.kept, strip.parts, strip.reason) : null;
    const drawerShare = 0.54;

    // A screenshot of the fields or of the preview scrolls the page to them.
    useEffect(() => {
        if (state !== "preview" && state !== "schema") return;
        const target = scroller.current?.querySelector<HTMLElement>(`[data-section="${state}"]`);
        if (target && scroller.current) scroller.current.scrollTop = target.offsetTop - 64;
    }, [state]);

    const cut = [table.partitionedBy ? `partitioned on ${partitionColumn(table)}` : null, table.clusteredBy ? `clustered by ${table.clusteredBy.join(", ")}` : null].filter(Boolean).join(", ");
    const facts = table.kind === "view" ? "A saved query on events: it has no rows of its own, and reading it runs the query below." : `${fmt.bytes(table.bytes)} in ${fmt.int(table.rows)} rows, ${changedOf(table).replace(/^Changed/, "changed")}.${cut ? ` ${cut[0].toUpperCase()}${cut.slice(1)}.` : ""}`;

    return (
        <ProductionFrame on={connection?.tag === "production"}>
            <div ref={ref} className="relative h-full min-h-0 overflow-hidden">
                <div ref={scroller} className="h-full overflow-y-auto overscroll-contain [scrollbar-width:thin]">
                    <div className={`sticky top-0 z-10 flex h-14 items-center gap-4 ${narrow ? "px-4" : "px-6"}`} style={{ background: g.sheet }}>
                        <TablePicker w={w} />
                        <div className="ml-auto flex items-center gap-2">
                            {open ? null : (
                                <Button tone="primary" icon={Play} onClick={() => setOpen(true)}>
                                    Query this {table.kind === "view" ? "view" : "table"}
                                </Button>
                            )}
                        </div>
                    </div>
                    <article className={`mx-auto max-w-[880px] pt-5 ${narrow ? "px-6" : "px-10"}`} style={{ paddingBottom: open ? `calc(${drawerShare * 100}vh + 24px)` : 64 }}>
                        <div className="flex items-center gap-3">
                            <h2 className="text-[22px] font-semibold tracking-[-0.02em]">{table.name}</h2>
                            <TableBadges table={table} />
                        </div>
                        <p className="mt-2 max-w-[64ch] text-[14.5px] leading-[1.6]" style={{ color: g.soft }}>
                            {table.description}
                        </p>
                        <p className="mt-1 max-w-[70ch] text-[13px] leading-[1.6]" style={{ color: g.mute }}>
                            {facts}
                        </p>

                        {strip ? (
                            <Section title={strip.table === table ? "Days" : `Days of ${strip.table.name}`} aside={open && words ? <span className="tabular-nums">{words.phrase}</span> : "Drag across the days to query them"} className="mt-9">
                                <PartitionStrip w={w} height={100} annotate band neutral={!open} onPicked={() => setOpen(true)} gap={narrow ? 1 : 2} />
                            </Section>
                        ) : null}

                        <div data-section="schema">
                            <Section title="Fields" aside={`${table.schema.length} at the top level`} className="mt-9">
                                <SchemaTree w={w} table={table} describe={!narrow} />
                            </Section>
                        </div>

                        {table.query ? (
                            <Section title="Its query" className="mt-9">
                                <CodeBlock code={table.query} />
                            </Section>
                        ) : null}

                        <div data-section="preview">
                            <Section title="Free preview" aside={table.kind === "view" ? undefined : `${previewRows(table).length} of ${fmt.int(table.rows)} rows, nothing billed`} className="mt-9">
                                <div className="overflow-hidden rounded-[12px]" style={{ background: "rgba(255,255,255,0.025)", height: table.kind === "view" ? 200 : 12 * 36 + 46 + 2 }}>
                                    <Preview table={table} className="h-full" onQuery={() => setOpen(true)} />
                                </div>
                            </Section>
                        </div>
                    </article>
                </div>

                <AnimatePresence>
                    {open ? (
                        <motion.section
                            key="drawer"
                            aria-label="Query"
                            initial={reduced ? false : { y: 32, opacity: 0 }}
                            animate={{ y: 0, opacity: 1 }}
                            exit={reduced ? { opacity: 0 } : { y: 32, opacity: 0 }}
                            transition={{ duration: 0.18, ease }}
                            className="absolute inset-x-0 bottom-0 z-20 flex flex-col overflow-hidden rounded-t-[14px]"
                            style={{ height: `${drawerShare * 100}%`, background: "#242423", boxShadow: "inset 0 1px 0 rgba(255,255,255,0.07), 0 -24px 48px -20px rgba(8,8,6,0.85)" }}
                        >
                            <div className="flex h-12 shrink-0 items-center gap-3 pl-5 pr-2.5">
                                <h3 className="text-[13.5px] font-semibold">Query</h3>
                                <span className={`${mono} truncate text-[12px]`} style={{ color: g.mute }}>
                                    {projectId}.{table.dataset}.{table.name}
                                </span>
                                <div className="ml-auto flex items-center gap-1">
                                    <SendToAgent tagOf={() => queryTag(w)} tone="ghost" />
                                    <IconButton label="Close the query" icon={X} onClick={() => setOpen(false)} />
                                </div>
                            </div>
                            <div className="flex min-h-0 flex-1 flex-col px-5 pb-4">
                                <div className="shrink-0 overflow-hidden rounded-[10px]" style={{ background: "rgba(0,0,0,0.16)" }}>
                                    <SqlEditor w={w} minLines={6} className="max-h-[180px]" />
                                </div>
                                <div className="mt-3 flex shrink-0 items-start gap-4">
                                    <CostLine w={w} className="flex-1 pt-1" />
                                    <RunButton w={w} />
                                </div>
                                <InlineAsk w={w} className="mt-3 shrink-0" />
                                <AfterRun w={w} className="mt-3 shrink-0" />
                                {w.run.phase === "idle" ? null : <Results w={w} density="dense" className="mt-1 min-h-0 flex-1 rounded-[10px]" />}
                            </div>
                        </motion.section>
                    ) : null}
                </AnimatePresence>
            </div>
        </ProductionFrame>
    );
}
