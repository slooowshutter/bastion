"use client";

// A. Reading view: the schema tree on the left, and the table as one calm page read from top to bottom, with an outline
// at the right that follows the scroll and jumps to a part.

import { useEffect, useRef, useState } from "react";
import { useReducedMotion } from "framer-motion";
import { ProductionFrame, TagMark, g } from "../../kit";
import type { PgTable } from "../../data";
import * as L from "./logic";
import { BackButton, CopyStatement, MigrationNotice, NoKeyNotice, ObjectMenu, OtherObject, RlsState, RowCount, SchemaTree, SendStructure, Statement, ViewSwitch, kindLine, sizeLine, useModel, type StructurePage } from "./parts";
import { SectionBody, sectionCount } from "./sections";

export function VariantA({ page }: { page: StructurePage }) {
    return (
        <ProductionFrame on={page.production} className="@container">
            <div className="flex h-full min-h-0">
                <SchemaTree page={page} className="w-[252px] shrink-0 @max-[880px]:hidden" />
                <div className="min-w-0 flex-1 p-1.5 pl-0 @max-[880px]:pl-1.5">
                    <div className="h-full overflow-hidden rounded-[12px]" style={{ background: "#222221" }}>
                        {page.table ? <TableDocument page={page} table={page.table} /> : <OtherFrame page={page} />}
                    </div>
                </div>
            </div>
        </ProductionFrame>
    );
}

function OtherFrame({ page }: { page: StructurePage }) {
    return (
        <div className="h-full overflow-y-auto [scrollbar-width:thin]">
            <div className="mx-auto flex max-w-[1120px] gap-12 px-10 pb-20 pt-6 @max-[880px]:px-6">
                <div className="min-w-0 max-w-[820px] flex-1">
                    <div className="flex h-8 items-center gap-1">
                        <BackButton page={page} />
                        <span className="-ml-2 @min-[880px]:hidden">
                            <ObjectMenu page={page} />
                        </span>
                    </div>
                    <OtherObject page={page} wide className="pt-3" />
                </div>
                <div className="w-[148px] shrink-0 @max-[1180px]:hidden" />
            </div>
        </div>
    );
}

function TableDocument({ page, table }: { page: StructurePage; table: PgTable }) {
    const model = useModel(table, page.where);
    const scroller = useRef<HTMLDivElement>(null);
    const reduced = useReducedMotion();
    const [current, setCurrent] = useState<L.SectionId>(model.sections[0]);
    const sql = page.view === "sql";

    const jump = (id: L.SectionId) => {
        const element = scroller.current?.querySelector<HTMLElement>(`[data-section="${id}"]`);
        if (!element || !scroller.current) return;
        scroller.current.scrollTo({ top: element.offsetTop - 20, behavior: reduced ? "auto" : "smooth" });
        setCurrent(id);
    };

    // The outline follows the part at the top of the view.
    useEffect(() => {
        const element = scroller.current;
        if (!element || sql) return;
        const update = () => {
            const sections = [...element.querySelectorAll<HTMLElement>("[data-section]")];
            const atEnd = element.scrollTop + element.clientHeight >= element.scrollHeight - 4;
            const passed = sections.filter((section) => section.offsetTop - element.scrollTop < 140);
            const id = (atEnd ? sections[sections.length - 1] : passed[passed.length - 1] ?? sections[0])?.dataset.section as L.SectionId | undefined;
            if (id) setCurrent(id);
        };
        update();
        element.addEventListener("scroll", update, { passive: true });
        return () => element.removeEventListener("scroll", update);
    }, [sql, table]);

    // A part asked by the page (a state, or a note elsewhere) scrolls into view.
    const focus = page.focus;
    useEffect(() => {
        if (!focus || page.pointer) return;
        const element = scroller.current?.querySelector<HTMLElement>(`[data-section="${focus.section}"]`);
        if (element && scroller.current) scroller.current.scrollTo({ top: element.offsetTop - 20 });
        setCurrent(focus.section);
    }, [focus, page.pointer]);

    // Another table or view starts at the top; the first render keeps the part a state asked for.
    const shown = useRef({ table, sql });
    useEffect(() => {
        if (shown.current.table === table && shown.current.sql === sql) return;
        shown.current = { table, sql };
        scroller.current?.scrollTo({ top: 0 });
    }, [table, sql]);

    return (
        <div ref={scroller} className="relative h-full overflow-y-auto [scrollbar-width:thin]">
            <div className="mx-auto flex max-w-[1120px] gap-12 px-10 pb-20 pt-6 @max-[880px]:px-6">
                <article className="min-w-0 max-w-[820px] flex-1">
                    <header>
                        <div className="flex h-8 items-center gap-2">
                            <BackButton page={page} />
                            <span className="text-[12.5px] @max-[880px]:hidden" style={{ color: g.mute }}>
                                {kindLine(table)}
                            </span>
                            <span className="@min-[880px]:hidden">
                                <TagMark tag={page.connection.tag} size="sm" />
                            </span>
                            <span className="ml-auto flex items-center gap-2">
                                <ViewSwitch page={page} size="sm" />
                                <SendStructure page={page} table={table} />
                            </span>
                        </div>
                        <h2 className="mt-3 text-[19px] font-semibold tracking-[-0.015em] @max-[880px]:hidden" style={{ color: g.text }}>
                            {table.name}
                        </h2>
                        <div className="-ml-2 mt-2 @min-[880px]:hidden">
                            <ObjectMenu page={page} />
                        </div>
                        {table.comment ? (
                            <p className="mt-1.5 max-w-[64ch] text-[14px] leading-[1.6]" style={{ color: g.soft }}>
                                {table.comment}
                            </p>
                        ) : null}
                        <div className="mt-3 flex flex-wrap items-center gap-x-6 gap-y-1.5">
                            <RowCount page={page} table={table} />
                            <span className="text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                {sizeLine(model)}
                            </span>
                            {table.kind === "table" ? <RlsState table={table} /> : null}
                        </div>
                    </header>

                    {model.pending ? <MigrationNotice className="mt-6" /> : null}
                    {table.kind === "table" && !table.primaryKey ? <NoKeyNotice className="mt-6" /> : null}

                    {sql ? (
                        <section className="mt-8">
                            <div className="mb-3 flex items-center gap-3">
                                <h3 className="text-[14px] font-semibold" style={{ color: g.text }}>
                                    {table.kind === "table" ? "CREATE statement" : table.kind === "view" ? "CREATE VIEW statement" : "CREATE MATERIALIZED VIEW statement"}
                                </h3>
                                <span className="text-[12.5px]" style={{ color: g.mute }}>
                                    As pg_dump writes it
                                </span>
                                <CopyStatement table={table} statement={model.statement} className="ml-auto" />
                            </div>
                            <div className="rounded-[12px] py-3.5 pr-2" style={{ background: "rgba(10,10,9,0.22)" }}>
                                <Statement code={model.statement} owners={model.owners} wrap />
                            </div>
                        </section>
                    ) : (
                        model.sections.map((id) => (
                            <section key={id} data-section={id} className="mt-10 scroll-mt-5">
                                <div className="mb-3 flex items-baseline gap-2.5">
                                    <h3 className="text-[14px] font-semibold tracking-[-0.005em]" style={{ color: g.text }}>
                                        {L.sectionTitle[id]}
                                    </h3>
                                    {id !== "size" && sectionCount(model, id) ? (
                                        <span className="text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                            {sectionCount(model, id)}
                                        </span>
                                    ) : null}
                                </div>
                                <SectionBody id={id} page={page} model={model} />
                            </section>
                        ))
                    )}
                </article>

                {sql ? null : (
                    <nav aria-label="Parts of the table" className="sticky top-6 w-[148px] shrink-0 self-start pt-[92px] @max-[1180px]:hidden">
                        <ul className="space-y-0.5">
                            {model.sections.map((id) => {
                                const on = id === current;
                                const count = id === "size" ? null : sectionCount(model, id);
                                return (
                                    <li key={id}>
                                        <button
                                            type="button"
                                            aria-current={on ? "true" : undefined}
                                            onClick={() => jump(id)}
                                            className="flex h-7 w-full items-center gap-2 rounded-lg px-2.5 text-left text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)]"
                                            style={{ color: on ? g.text : g.mute, background: on ? "rgba(255,255,255,0.05)" : undefined }}
                                        >
                                            <span className="min-w-0 flex-1 truncate">{L.sectionTitle[id]}</span>
                                            {count ? <span className="shrink-0 tabular-nums" style={{ color: on ? g.soft : g.faint }}>{count}</span> : null}
                                        </button>
                                    </li>
                                );
                            })}
                        </ul>
                    </nav>
                )}
            </div>
        </div>
    );
}
