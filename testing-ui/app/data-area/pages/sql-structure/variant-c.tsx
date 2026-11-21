"use client";

// C. Side by side: the structure on the left, its CREATE statement always open on the right. Point at a column, a key,
// an index, a check, a trigger or a policy and its lines light up; click a line and the part it makes is picked.

import { ArrowRight, KeyRound } from "lucide-react";
import { useRef, useState } from "react";
import { useReducedMotion } from "framer-motion";
import { Badge, ProductionFrame, TagMark, fmt, g, mono, stroke } from "../../kit";
import type { PgTable } from "../../data";
import * as L from "./logic";
import { BackButton, CopyStatement, DefaultText, Dot, Ident, MigrationNotice, NoKeyNotice, ObjectMenu, OtherObject, RlsState, RowCount, SchemaTree, SendStructure, Statement, TableLink, TypeText, ViewSwitch, attention, kindLine, pending, revealIn, sizeLine, useModel, type Model, type StructurePage } from "./parts";
import { CodeBody } from "./sections";

export function VariantC({ page }: { page: StructurePage }) {
    return (
        <ProductionFrame on={page.production} className="@container">
            <div className="flex h-full min-h-0">
                <SchemaTree page={page} className="w-[252px] shrink-0 @max-[1100px]:hidden" />
                <div className="flex min-w-0 flex-1 flex-col">{page.table ? <SideBySide key={`${page.table.name}:${page.where}`} page={page} table={page.table} /> : <Other page={page} />}</div>
            </div>
        </ProductionFrame>
    );
}

function Other({ page }: { page: StructurePage }) {
    return (
        <div className="min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
            <div className="flex h-12 items-center gap-1 px-4">
                <BackButton page={page} />
                <span className="@min-[1100px]:hidden">
                    <ObjectMenu page={page} />
                </span>
            </div>
            <OtherObject page={page} className="px-8 pb-8" />
        </div>
    );
}

function SideBySide({ page, table }: { page: StructurePage; table: PgTable }) {
    const model = useModel(table, page.where);
    const reduced = useReducedMotion();
    const [hover, setHover] = useState<string | null>(null);
    const [pinned, setPinned] = useState<string | null>(page.pointer);
    const structure = useRef<HTMLDivElement>(null);
    const active = hover ?? pinned;
    const lit = active ? L.litIds(table, active) : [];
    const sql = page.view === "sql";

    const point = { hover, pinned, setHover, pin: (id: string) => setPinned(pinned === id ? null : id) };
    const pick = (owner: string) => {
        const id = owner === "table" ? null : owner;
        setPinned(id);
        if (id) revealIn(structure.current?.querySelector<HTMLElement>(`[data-owner="${CSS.escape(id)}"]`) ?? null, "nearest", !reduced);
    };

    return (
        <>
            <header className="shrink-0 px-6 pb-4 pt-4">
                <div className="flex items-center gap-2">
                    <BackButton page={page} />
                    <span className="-ml-2 @min-[1100px]:hidden">
                        <ObjectMenu page={page} />
                    </span>
                    <h2 className="text-[16px] font-semibold tracking-[-0.01em] @max-[1100px]:hidden" style={{ color: g.text }}>
                        {table.name}
                    </h2>
                    <span className="text-[12.5px] @max-[1100px]:hidden" style={{ color: g.mute }}>
                        {kindLine(table)}
                    </span>
                    <span className="@min-[1100px]:hidden">
                        <TagMark tag={page.connection.tag} size="sm" />
                    </span>
                    <span className="ml-auto flex items-center gap-2">
                        <ViewSwitch page={page} size="sm" />
                        <SendStructure page={page} table={table} />
                    </span>
                </div>
                <div className="mt-1.5 flex flex-wrap items-center gap-x-5 gap-y-1">
                    {table.comment ? (
                        <p className="min-w-0 text-[13px]" style={{ color: g.soft }}>
                            {table.comment}
                        </p>
                    ) : null}
                    <RowCount page={page} table={table} />
                    <span className="text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                        {sizeLine(model)}
                    </span>
                </div>
            </header>
            <div className="flex min-h-0 flex-1 gap-1.5 px-1.5 pb-1.5">
                {sql ? null : (
                    <div ref={structure} className="min-h-0 min-w-[340px] flex-1 overflow-y-auto px-4 pb-10 [scrollbar-width:thin]">
                        {model.pending ? <MigrationNotice className="mb-5" /> : null}
                        {table.kind === "table" && !table.primaryKey ? <NoKeyNotice className="mb-5" /> : null}
                        <Parts page={page} model={model} point={point} />
                    </div>
                )}
                <section aria-label="CREATE statement" className={`flex min-h-0 flex-col overflow-hidden rounded-[12px] ${sql ? "flex-1" : "w-[50%] max-w-[700px] shrink-0"}`} style={{ background: "rgba(10,10,9,0.26)" }}>
                    <div className="flex h-11 shrink-0 items-center gap-3 pl-4 pr-2">
                        <h3 className="text-[13px] font-medium" style={{ color: g.text }}>
                            {table.kind === "table" ? "CREATE statement" : "Its query"}
                        </h3>
                        <span className="min-w-0 truncate text-[12px]" style={{ color: g.mute }}>
                            {active ? lineWords(model, lit) : "Point at a part to see its lines"}
                        </span>
                        <CopyStatement table={table} statement={model.statement} tone="ghost" className="ml-auto" />
                    </div>
                    <div className="min-h-0 flex-1 overflow-y-auto pb-4 pr-1 [scrollbar-width:thin]">
                        <Statement code={model.statement} owners={model.owners} lit={lit} onPick={pick} wrap />
                        {model.pending ? (
                            <div className="mx-3 mt-4 rounded-[10px] py-2.5" style={{ background: pending.soft, boxShadow: active === "col:source" ? `inset 0 0 0 1px ${pending.line}` : undefined }}>
                                <p className="mb-1.5 flex items-center gap-2 px-3 text-[12px]" style={{ color: pending.color }}>
                                    <Dot color={pending.color} />
                                    Not applied yet: {model.pending.fileName}
                                </p>
                                <div className="px-3">
                                    <Statement code={model.pending.sql} wrap numbers={false} />
                                </div>
                            </div>
                        ) : null}
                    </div>
                </section>
            </div>
        </>
    );
}

/** "Lines 15 and 16": which lines the part makes. */
function lineWords(model: Model, lit: string[]): string {
    const lines = model.owners.flatMap((owner, index) => (owner && lit.includes(owner) ? [index + 1] : []));
    if (!lines.length) return "In the statement of the other table";
    if (lines.length === 1) return `Line ${lines[0]}`;
    const runs: string[] = [];
    let from = lines[0];
    for (let i = 1; i <= lines.length; i++) {
        if (lines[i] === lines[i - 1] + 1) continue;
        runs.push(from === lines[i - 1] ? `${from}` : `${from} to ${lines[i - 1]}`);
        from = lines[i];
    }
    return `Lines ${runs.length > 1 ? `${runs.slice(0, -1).join(", ")} and ${runs[runs.length - 1]}` : runs[0]}`;
}

// The parts, each row tied to its lines ----------------------------------------------------------------------------------

type Point = { hover: string | null; pinned: string | null; setHover: (id: string | null) => void; pin: (id: string) => void };

/** A row that lights its lines on hover and keeps them lit on click. */
function Row({ id, point, children, label, className = "" }: { id: string; point: Point; children: React.ReactNode; label: string; className?: string }) {
    const on = point.pinned === id;
    return (
        <div
            data-owner={id}
            onMouseEnter={() => point.setHover(id)}
            onMouseLeave={() => point.setHover(null)}
            className={`group relative flex min-h-8 items-center gap-3 rounded-[8px] px-2.5 py-1 text-[13px] transition-colors duration-150 ${on ? "bg-white/[0.07]" : "hover:bg-[var(--tint)]"} ${className}`}
        >
            <button type="button" aria-pressed={on} aria-label={`Show the lines of ${label}`} onFocus={() => point.setHover(id)} onBlur={() => point.setHover(null)} onClick={() => point.pin(id)} className="absolute inset-0 rounded-[8px]" />
            {children}
        </div>
    );
}

function Title({ children, count }: { children: React.ReactNode; count?: string | null }) {
    return (
        <h3 className="mb-1 mt-6 flex items-baseline gap-2 px-2.5 text-[13px] font-semibold first:mt-0" style={{ color: g.text }}>
            {children}
            {count ? <span className="text-[12px] font-normal tabular-nums" style={{ color: g.mute }}>{count}</span> : null}
        </h3>
    );
}

const deleteWord: Record<L.KeyOut["onDelete"], string> = { cascade: "On delete cascade", restrict: "On delete restrict", "no action": "On delete no action", "set null": "On delete set NULL" };

/** Links inside a row sit above its click area. */
const above = "relative z-10";

function Parts({ page, model, point }: { page: StructurePage; model: Model; point: Point }) {
    const { table } = model;
    const sections = model.sections;
    return (
        <div>
            <Title count={fmt.int(table.columns.length)}>Columns</Title>
            {model.columns.map(({ column, touches }) => (
                <Row key={column.name} id={`col:${column.name}`} point={point} label={column.name} className={column.comment ? "items-start py-1.5" : ""}>
                    <span className="w-[40%] min-w-0">
                        <span className="flex min-w-0 items-center gap-1.5">
                            <Ident className="truncate">{column.name}</Ident>
                            {touches.primary ? <KeyRound size={11} strokeWidth={stroke} className="shrink-0" style={{ color: g.soft }} aria-label="Primary key" /> : null}
                        </span>
                        {column.comment ? (
                            <span className="mt-0.5 block text-[12px] leading-[1.45]" style={{ color: g.mute }}>
                                {column.comment}
                            </span>
                        ) : null}
                    </span>
                    <span className={`w-[30%] min-w-0 truncate ${above}`}>
                        <TypeText page={page} type={column.type} />
                    </span>
                    <span className="min-w-0 flex-1 truncate text-right">{column.default ? <DefaultText value={column.default} /> : column.nullable ? <span className="text-[12px]" style={{ color: g.faint }}>nullable</span> : null}</span>
                </Row>
            ))}
            {model.pending ? (
                <Row id="col:source" point={point} label="source, not applied yet" className="mt-0.5">
                    <span className="flex w-[40%] min-w-0 items-center gap-2">
                        <Ident tone={pending.color}>{model.pending.column.name}</Ident>
                        <Badge tone="blue">Not applied yet</Badge>
                    </span>
                    <span className="w-[30%] min-w-0 truncate">
                        <TypeText page={page} type={model.pending.column.type} />
                    </span>
                    <span className="min-w-0 flex-1 truncate text-right">
                        <DefaultText value={model.pending.column.default} />
                    </span>
                </Row>
            ) : null}

            {sections.includes("keys") ? (
                <>
                    <Title count={fmt.int((table.primaryKey ? 1 : 0) + model.out.length + model.in.length)}>Keys</Title>
                    {table.primaryKey ? (
                        <Row id="pk" point={point} label="the primary key">
                            <span className="w-[104px] shrink-0 text-[12.5px]" style={{ color: g.mute }}>
                                Primary key
                            </span>
                            <Ident className="min-w-0 flex-1 truncate">{table.primaryKey.join(", ")}</Ident>
                        </Row>
                    ) : (
                        <p className="flex min-h-8 items-center gap-2 px-2.5 text-[13px]" style={{ color: attention.color }}>
                            <Dot color={attention.color} />
                            No primary key
                        </p>
                    )}
                    {model.out.map((key) => (
                        <Row key={key.column} id={`fk:${key.column}`} point={point} label={`the key ${key.column}`}>
                            <span className="w-[104px] shrink-0 text-[12.5px]" style={{ color: g.mute }}>
                                Points to
                            </span>
                            <span className="flex min-w-0 flex-1 items-center gap-2 overflow-hidden">
                                <Ident>{key.column}</Ident>
                                <ArrowRight size={12} strokeWidth={stroke} className="shrink-0" style={{ color: g.faint }} aria-hidden />
                                <TableLink page={page} table={key.table} column={key.target} className={above} />
                            </span>
                            <span className="w-[132px] shrink-0 text-right text-[12px]" style={{ color: g.mute }} title={L.outWords[key.onDelete]}>
                                {deleteWord[key.onDelete]}
                            </span>
                        </Row>
                    ))}
                    {model.in.map((key) => (
                        <Row key={`${key.table}.${key.column}`} id={`in:${key.table}.${key.column}`} point={point} label={`the key of ${key.table}`}>
                            <span className="w-[104px] shrink-0 text-[12.5px]" style={{ color: g.mute }}>
                                Pointed at by
                            </span>
                            <span className="flex min-w-0 flex-1 items-center gap-2 overflow-hidden">
                                <TableLink page={page} table={key.table} column={key.column} pointer={`fk:${key.column}`} className={above} />
                                <ArrowRight size={12} strokeWidth={stroke} className="shrink-0" style={{ color: g.faint }} aria-hidden />
                                <Ident tone={g.soft}>{key.target}</Ident>
                            </span>
                            <span className="w-[132px] shrink-0 text-right text-[12px]" style={{ color: g.mute }} title={L.inWords[key.onDelete]}>
                                {deleteWord[key.onDelete]}
                            </span>
                        </Row>
                    ))}
                </>
            ) : null}

            {sections.includes("indexes") ? (
                <>
                    <Title count={table.indexes.length ? fmt.int(table.indexes.length) : null}>Indexes</Title>
                    {model.sizes.indexes.map(({ index, bytes }) => (
                        <Row key={index.name} id={`index:${index.name}`} point={point} label={index.name}>
                            <span className="min-w-0 flex-1">
                                <Ident className="block truncate">{index.name}</Ident>
                                <Ident tone={g.mute} className="block truncate text-[12px]">
                                    {L.methodName[index.method]} ({L.indexKey(index)}){index.unique ? ", unique" : ""}
                                </Ident>
                            </span>
                            <span className="shrink-0 text-right text-[12px] tabular-nums">
                                <span className="block" style={{ color: g.soft }}>
                                    {fmt.bytes(bytes)}
                                </span>
                                <span className="block" style={{ color: index.scans === 0 ? attention.color : g.mute }}>
                                    {index.scans === 0 ? "Never used" : `Used ${fmt.compact(index.scans)}`}
                                </span>
                            </span>
                        </Row>
                    ))}
                    {model.vector ? (
                        <p className="px-2.5 pt-1 text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                            {model.vector.distance} distance on {fmt.int(model.vector.dimensions)} numbers. {fmt.int(model.vector.withVector)} of {fmt.int(model.vector.rows)} rows have a vector.
                        </p>
                    ) : null}
                </>
            ) : null}

            {sections.includes("checks") ? (
                <>
                    <Title count={table.checks.length ? fmt.int(table.checks.length) : null}>Checks</Title>
                    {table.checks.length ? (
                        table.checks.map((check) => (
                            <Row key={check.name} id={`check:${check.name}`} point={point} label={check.name}>
                                <span className="w-[40%] min-w-0 truncate" style={{ color: g.text }}>
                                    {L.checkWords(table, check.name).replace(/^./, (char) => char.toUpperCase())}
                                </span>
                                <Ident tone={g.soft} className="min-w-0 flex-1 truncate">
                                    {check.expression}
                                </Ident>
                            </Row>
                        ))
                    ) : (
                        <Empty>No check beyond the types and NOT NULL.</Empty>
                    )}
                </>
            ) : null}

            {sections.includes("triggers") ? (
                <>
                    <Title count={table.triggers.length ? fmt.int(table.triggers.length) : null}>Triggers</Title>
                    {table.triggers.length ? (
                        table.triggers.map((trigger) => (
                            <Row key={trigger.name} id={`trigger:${trigger.name}`} point={point} label={trigger.name}>
                                <span className="w-[40%] min-w-0 truncate" style={{ color: g.text }}>
                                    {L.triggerWhen(trigger)}
                                </span>
                                <button type="button" onClick={() => page.open({ kind: "function", name: trigger.function.replace(/\(.*$/, "") })} className={`${above} ${mono} min-w-0 truncate text-[0.94em] underline decoration-white/20 underline-offset-[3px] hover:decoration-white/60`} style={{ color: g.soft }}>
                                    {trigger.function}
                                </button>
                            </Row>
                        ))
                    ) : (
                        <Empty>No trigger runs on this table.</Empty>
                    )}
                </>
            ) : null}

            {sections.includes("policies") ? (
                <>
                    <Title count={table.policies.length ? fmt.int(table.policies.length) : null}>Policies</Title>
                    {table.rls ? (
                        <Row id="rls" point={point} label="row level security">
                            <RlsState table={table} />
                        </Row>
                    ) : (
                        <div className="mx-0.5 my-1 flex items-start gap-2.5 rounded-[9px] px-2.5 py-2 text-[12.5px] leading-[1.55]" style={{ background: attention.soft, color: g.soft }}>
                            <Dot color={attention.color} className="mt-[5px]" />
                            <span>
                                <span style={{ color: g.text }}>Row level security is off.</span> Anyone with the project&apos;s anon key can read and change every row through the API.
                            </span>
                        </div>
                    )}
                    {table.policies.map((policy) => {
                        const sentence = L.policySentence(policy);
                        return (
                            <Row key={policy.name} id={`policy:${policy.name}`} point={point} label={policy.name} className="items-start py-1.5">
                                <span className="min-w-0 flex-1">
                                    <span className="block" style={{ color: g.text }}>
                                        {policy.name}
                                    </span>
                                    {sentence ? (
                                        <span className="mt-0.5 block text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                                            {sentence.map((part, index) => (typeof part === "string" ? part : <Ident key={index} tone={g.soft}>{part.code}</Ident>))}
                                        </span>
                                    ) : null}
                                </span>
                            </Row>
                        );
                    })}
                </>
            ) : null}

            {sections.includes("query") ? (
                <>
                    <Title>Reads from</Title>
                    <p className="flex flex-wrap gap-x-3 gap-y-1 px-2.5 text-[13px]">
                        {L.readsFrom(table).map((name) => (
                            <TableLink key={name} page={page} table={name} />
                        ))}
                    </p>
                    <p className="mt-1.5 px-2.5 text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                        {table.kind === "view" ? "A view stores nothing: it runs its query each time it is read." : `It keeps the result on disk until REFRESH MATERIALIZED VIEW ${table.name} runs again.`}
                    </p>
                </>
            ) : null}

            {table.kind !== "view" ? (
                <>
                    <Title>Size on disk</Title>
                    <p className="px-2.5 text-[13px] tabular-nums" style={{ color: g.soft }}>
                        {fmt.bytes(model.sizes.total)}, of which {fmt.bytes(model.sizes.indexBytes)} {table.indexes.length === 1 ? "is its index" : "are its indexes"}
                    </p>
                </>
            ) : null}
            <Title>In the code</Title>
            <div className="px-2.5">
                <CodeBody page={page} model={model} />
            </div>
        </div>
    );
}

function Empty({ children }: { children: React.ReactNode }) {
    return (
        <p className="flex min-h-8 items-center px-2.5 text-[13px]" style={{ color: g.mute }}>
            {children}
        </p>
    );
}
