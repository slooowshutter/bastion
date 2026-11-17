"use client";

// E. Briefing: what is worth knowing about the table comes first, in sentences. Then each part is folded to the one
// line that sums it up, and opens in place. The whole table fits on one screen until a part is opened.

import { ChevronDown, ChevronRight } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { useReducedMotion } from "framer-motion";
import { Badge, ProductionFrame, TagMark, g, stroke } from "../../kit";
import type { PgTable } from "../../data";
import * as L from "./logic";
import { BackButton, CopyStatement, Dot, MigrationNotice, ObjectMenu, OtherObject, PhraseText, RowCount, SchemaTree, SendStructure, Statement, ViewSwitch, attention, kindLine, pending, revealIn, sizeLine, useModel, type StructurePage } from "./parts";
import { SectionBody } from "./sections";

export function VariantE({ page }: { page: StructurePage }) {
    return (
        <ProductionFrame on={page.production} className="@container">
            <div className="flex h-full min-h-0">
                <SchemaTree page={page} className="w-[252px] shrink-0 @max-[900px]:hidden" />
                <div className="min-w-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                    {page.table ? (
                        <Briefing key={`${page.table.name}:${page.where}`} page={page} table={page.table} />
                    ) : (
                        <div className="mx-auto max-w-[780px] px-10 pt-6 @max-[900px]:px-6">
                            <div className="flex h-8 items-center gap-1">
                                <BackButton page={page} />
                                <span className="-ml-2 @min-[900px]:hidden">
                                    <ObjectMenu page={page} />
                                </span>
                            </div>
                            <OtherObject page={page} className="pb-10 pt-3" />
                        </div>
                    )}
                </div>
            </div>
        </ProductionFrame>
    );
}

const toneColor = { pending: pending.color, attention: attention.color, plain: "rgba(237,236,234,0.35)" } as const;

function Briefing({ page, table }: { page: StructurePage; table: PgTable }) {
    const model = useModel(table, page.where);
    const reduced = useReducedMotion();
    const pointed = L.sectionOfPointer(page.pointer);
    const [open, setOpen] = useState<L.SectionId[]>(() => [pointed ?? page.focus?.section].filter((id): id is L.SectionId => Boolean(id)));
    const list = useRef<HTMLDivElement>(null);
    const sql = page.view === "sql";

    const reveal = (id: L.SectionId) => {
        if (!open.includes(id)) setOpen([...open, id]);
        requestAnimationFrame(() => revealIn(list.current?.querySelector<HTMLElement>(`[data-section="${id}"]`) ?? null, "start", !reduced));
    };
    const focus = page.focus;
    useEffect(() => {
        if (!focus || page.pointer) return;
        setOpen((current) => (current.includes(focus.section) ? current : [...current, focus.section]));
        requestAnimationFrame(() => revealIn(list.current?.querySelector<HTMLElement>(`[data-section="${focus.section}"]`) ?? null, "start", false));
    }, [focus, page.pointer]);

    const notes = model.notes.filter((note) => note.id !== "migration");
    const flagged = (id: L.SectionId) => model.notes.find((note) => note.section === id && note.tone !== "plain")?.tone ?? null;

    return (
        <div className="mx-auto max-w-[800px] px-10 pb-20 pt-6 @max-[900px]:px-6">
            <div className="flex h-8 items-center gap-2">
                <BackButton page={page} />
                <span className="text-[12.5px] @max-[900px]:hidden" style={{ color: g.mute }}>
                    {kindLine(table)}
                </span>
                <span className="-ml-2 @min-[900px]:hidden">
                    <ObjectMenu page={page} />
                </span>
                <span className="@min-[900px]:hidden">
                    <TagMark tag={page.connection.tag} size="sm" />
                </span>
                <span className="ml-auto flex items-center gap-2">
                    <ViewSwitch page={page} size="sm" />
                    <SendStructure page={page} table={table} />
                </span>
            </div>
            <h2 className="mt-4 text-[22px] font-semibold tracking-[-0.02em] @max-[900px]:hidden" style={{ color: g.text }}>
                {table.name}
            </h2>
            {table.comment ? (
                <p className="mt-1.5 text-[14.5px] leading-[1.6]" style={{ color: g.soft }}>
                    {table.comment}
                </p>
            ) : null}
            <div className="mt-3 flex flex-wrap items-center gap-x-6 gap-y-1.5">
                <RowCount page={page} table={table} />
                <span className="text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                    {sizeLine(model)}
                </span>
                <span className="text-[12.5px]" style={{ color: g.mute }}>
                    {table.usedIn.length ? `Named in ${L.plural(table.usedIn.length, "file", "files")}` : "No file names it"}
                </span>
            </div>

            {model.pending ? <MigrationNotice look="banner" className="mt-6" /> : null}

            {sql ? (
                <section className="mt-8">
                    <div className="mb-3 flex items-center gap-3">
                        <h3 className="text-[14px] font-semibold" style={{ color: g.text }}>
                            {table.kind === "table" ? "CREATE statement" : "Statement"}
                        </h3>
                        <CopyStatement table={table} statement={model.statement} className="ml-auto" />
                    </div>
                    <div className="rounded-[12px] py-3.5 pr-2" style={{ background: "rgba(10,10,9,0.22)" }}>
                        <Statement code={model.statement} owners={model.owners} wrap />
                    </div>
                </section>
            ) : (
                <>
                    {notes.length ? (
                        <section aria-label="Worth knowing" className="mt-6 rounded-[14px] px-5 py-4" style={{ background: "#232322" }}>
                            <h3 className="mb-2 text-[13.5px] font-semibold" style={{ color: g.text }}>
                                Worth knowing
                            </h3>
                            <ul className="space-y-0.5">
                                {notes.map((note) => (
                                    <li key={note.id} className="group flex items-start gap-3 py-1.5">
                                        <Dot color={toneColor[note.tone]} className="mt-[7px]" />
                                        <p className="min-w-0 flex-1 text-[13.5px] leading-[1.6]" style={{ color: note.tone === "plain" ? g.soft : g.text }}>
                                            <PhraseText phrase={note.text} page={page} />
                                        </p>
                                        <button type="button" onClick={() => reveal(note.section)} className="mt-0.5 flex h-6 shrink-0 items-center gap-0.5 rounded-md pl-2 pr-1 text-[12px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]" style={{ color: g.mute }}>
                                            {L.sectionTitle[note.section]}
                                            <ChevronRight size={12} strokeWidth={stroke} aria-hidden />
                                        </button>
                                    </li>
                                ))}
                            </ul>
                        </section>
                    ) : null}

                    <div ref={list} className="mt-6">
                        {model.sections.map((id) => {
                            const on = open.includes(id);
                            const flag = id === "columns" && model.pending ? "pending" : flagged(id);
                            return (
                                <section key={id} data-section={id} style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                                    <button
                                        type="button"
                                        aria-expanded={on}
                                        onClick={() => setOpen(on ? open.filter((item) => item !== id) : [...open, id])}
                                        className="group -mx-3 flex min-h-12 w-[calc(100%+24px)] items-center gap-4 rounded-[10px] px-3 text-left transition-colors duration-150 hover:bg-[var(--tint)]"
                                    >
                                        <span className="w-[120px] shrink-0 text-[13.5px] font-medium" style={{ color: g.text }}>
                                            {L.sectionTitle[id]}
                                        </span>
                                        <span className="flex min-w-0 flex-1 items-center gap-2.5 text-[13px]" style={{ color: g.soft }}>
                                            {flag ? <Dot color={flag === "pending" ? pending.color : attention.color} /> : null}
                                            <span className="truncate">{L.summaryOf(table, page.where, id)}</span>
                                            {id === "columns" && model.pending ? <Badge tone="blue">One more, not applied yet</Badge> : null}
                                        </span>
                                        <ChevronDown size={15} strokeWidth={stroke} className="shrink-0 transition-transform duration-150 motion-reduce:transition-none" style={{ color: g.mute, transform: on ? "rotate(180deg)" : undefined }} aria-hidden />
                                    </button>
                                    {on ? (
                                        <div className="pb-6 pt-1">
                                            <SectionBody id={id} page={page} model={model} dense />
                                        </div>
                                    ) : null}
                                </section>
                            );
                        })}
                    </div>
                </>
            )}
        </div>
    );
}
