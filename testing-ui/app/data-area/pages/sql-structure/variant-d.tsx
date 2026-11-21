"use client";

// D. By column: every column is a row, and everything that touches it (its keys, the keys that point at it, its
// indexes, checks and policies) opens under it. What belongs to the whole table sits in a rail at the right, and the
// CREATE statement opens in a sheet over the page.

import { ArrowRight, ChevronRight, KeyRound } from "lucide-react";
import { useState } from "react";
import { useReducedMotion } from "framer-motion";
import { Badge, Button, ProductionFrame, Sheet, SplitBar, fmt, g, mono, stroke } from "../../kit";
import type { PgColumn, PgTable } from "../../data";
import * as L from "./logic";
import { Breadcrumb, CopyStatement, DefaultText, Dot, Ident, MigrationNotice, NoKeyNotice, OtherObject, PhraseText, RlsState, RowCount, SendStructure, Statement, TableLink, TypeText, ViewSwitch, attention, kindLine, pending, revealIn, sizeLine, useModel, type Model, type StructurePage } from "./parts";
import { CodeBody, QueryBody } from "./sections";

export function VariantD({ page }: { page: StructurePage }) {
    const [sheet, setSheet] = useState(page.view === "sql");
    const [asked, setAsked] = useState(page.view);
    if (asked !== page.view) {
        setAsked(page.view);
        if (page.view === "sql") setSheet(true);
    }
    const close = () => {
        setSheet(false);
        page.setView("structure");
    };
    return (
        <ProductionFrame on={page.production} className="@container">
            <div className="flex h-full min-h-0 flex-col">
                <header className="flex h-12 shrink-0 items-center gap-3 pl-2 pr-3" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                    <Breadcrumb page={page} />
                    <span className="flex-1" />
                    {page.table ? (
                        <>
                            <ViewSwitch page={page} size="sm" onSql={() => setSheet(true)} />
                            <SendStructure page={page} table={page.table} />
                        </>
                    ) : null}
                </header>
                {page.table ? (
                    <ByColumn key={`${page.table.name}:${page.where}`} page={page} table={page.table} openSheet={() => setSheet(true)} />
                ) : (
                    <div className="min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                        <OtherObject page={page} />
                    </div>
                )}
            </div>
            {sheet && page.table ? <StatementSheet page={page} table={page.table} onClose={close} /> : null}
        </ProductionFrame>
    );
}

function StatementSheet({ page, table, onClose }: { page: StructurePage; table: PgTable; onClose: () => void }) {
    const model = useModel(table, page.where);
    return (
        <Sheet
            title={`The CREATE statement of ${table.name}`}
            detail="As pg_dump writes it, with its indexes, comments, triggers and policies."
            width={820}
            onClose={onClose}
            actions={
                <>
                    <Button tone="ghost" onClick={onClose}>
                        Close
                    </Button>
                    <CopyStatement table={table} statement={model.statement} size="md" tone="quiet" label="Copy the statement" />
                </>
            }
        >
            <div className="rounded-[10px] py-3" style={{ background: "rgba(10,10,9,0.28)" }}>
                <Statement code={model.statement} owners={model.owners} wrap />
            </div>
        </Sheet>
    );
}

/** The columns a part touches: open them when the page asks for that part. */
function columnsOf(model: Model, pointer: string | null): string[] {
    if (!pointer) return model.table.primaryKey ? [model.table.primaryKey[0]] : [];
    const [head, ...rest] = pointer.split(":");
    const name = rest.join(":");
    if (head === "col") return [name];
    if (head === "fk") return [name];
    if (head === "pk") return model.table.primaryKey ?? [];
    if (head === "index") return model.table.indexes.find((index) => index.name === name)?.columns ?? [];
    if (head === "check") return model.columns.filter((entry) => entry.touches.checks.some((check) => check.name === name)).map((entry) => entry.column.name);
    if (head === "policy") return model.columns.filter((entry) => entry.touches.policies.some((policy) => policy.name === name)).map((entry) => entry.column.name);
    if (head === "in") return model.in.filter((key) => `${key.table}.${key.column}` === name).map((key) => key.target);
    return [];
}

function ByColumn({ page, table, openSheet }: { page: StructurePage; table: PgTable; openSheet: () => void }) {
    const model = useModel(table, page.where);
    const reduced = useReducedMotion();
    const [open, setOpen] = useState<string[]>(() => columnsOf(model, page.pointer));
    const toggle = (name: string) => setOpen(open.includes(name) ? open.filter((item) => item !== name) : [...open, name]);
    const show = (names: string[]) => {
        setOpen([...new Set([...open, ...names])]);
        requestAnimationFrame(() => revealIn(document.querySelector<HTMLElement>(`[data-column="${CSS.escape(names[0] ?? "")}"]`), "start", !reduced));
    };
    const rail = <Rail page={page} model={model} openSheet={openSheet} show={show} />;
    return (
        <div className="flex min-h-0 flex-1">
            <div className="min-h-0 min-w-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                <div className="max-w-[980px] px-8 pb-16 pt-6 @max-[1040px]:px-5">
                    <p className="text-[12.5px]" style={{ color: g.mute }}>
                        {kindLine(table)}
                    </p>
                    <h2 className="mt-1 text-[18px] font-semibold tracking-[-0.015em]" style={{ color: g.text }}>
                        {table.name}
                    </h2>
                    {table.comment ? (
                        <p className="mt-1 max-w-[70ch] text-[13.5px] leading-[1.6]" style={{ color: g.soft }}>
                            {table.comment}
                        </p>
                    ) : null}
                    {model.pending ? <MigrationNotice look="banner" className="mt-5" /> : null}
                    {table.kind === "table" && !table.primaryKey ? <NoKeyNotice look="banner" className="mt-5" /> : null}

                    <div className="mt-6 flex items-baseline justify-between px-3 pb-1.5 text-[12px]" style={{ color: g.mute }}>
                        <span>{L.plural(table.columns.length, "column", "columns")}</span>
                        <span className="flex gap-3">
                            <button type="button" onClick={() => setOpen(table.columns.map((column) => column.name).concat(model.pending ? ["source"] : []))} className="rounded-md px-1.5 py-0.5 transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]">
                                Open all
                            </button>
                            <button type="button" onClick={() => setOpen([])} className="rounded-md px-1.5 py-0.5 transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]">
                                Fold all
                            </button>
                        </span>
                    </div>
                    <div className="space-y-0.5">
                        {model.columns.map(({ column, touches }) => (
                            <ColumnRow key={column.name} page={page} model={model} column={column} touches={touches} open={open.includes(column.name)} onToggle={() => toggle(column.name)} />
                        ))}
                        {model.pending ? <ColumnRow page={page} model={model} column={model.pending.column} touches={null} open={open.includes("source")} onToggle={() => toggle("source")} /> : null}
                    </div>

                    {table.kind !== "table" ? (
                        <section className="mt-8">
                            <h3 className="mb-3 text-[14px] font-semibold" style={{ color: g.text }}>
                                Its query
                            </h3>
                            <QueryBody page={page} model={model} />
                        </section>
                    ) : null}
                    <div className="mt-10 @min-[1040px]:hidden">{rail}</div>
                </div>
            </div>
            <aside aria-label="The whole table" className="m-1.5 ml-0 w-[328px] shrink-0 overflow-y-auto rounded-[12px] px-5 py-5 [scrollbar-width:thin] @max-[1040px]:hidden" style={{ background: "#222221" }}>
                {rail}
            </aside>
        </div>
    );
}

// A column and what touches it ----------------------------------------------------------------------------------------

function Chip({ children, tone = "neutral" }: { children: React.ReactNode; tone?: "neutral" | "orange" | "blue" }) {
    return <Badge tone={tone}>{children}</Badge>;
}

function ColumnRow({ page, model, column, touches, open, onToggle }: { page: StructurePage; model: Model; column: PgColumn; touches: L.Touches | null; open: boolean; onToggle: () => void }) {
    const fresh = touches === null;
    const unused = touches?.indexes.some((index) => index.scans === 0);
    return (
        <div data-column={column.name} className="rounded-[11px] transition-colors duration-150" style={{ background: open ? "rgba(255,255,255,0.035)" : undefined, boxShadow: fresh ? `inset 0 0 0 1px ${pending.line}` : undefined }}>
            <button type="button" aria-expanded={open} onClick={onToggle} className={`flex min-h-11 w-full items-center gap-3 rounded-[11px] px-3 py-2 text-left transition-colors duration-150 ${open ? "" : "hover:bg-[var(--tint)]"}`}>
                <ChevronRight size={14} strokeWidth={stroke} className="shrink-0 transition-transform duration-150 motion-reduce:transition-none" style={{ color: g.mute, transform: open ? "rotate(90deg)" : undefined }} aria-hidden />
                <span className="flex w-[30%] min-w-0 items-center gap-1.5">
                    <Ident tone={fresh ? pending.color : g.text} className="truncate text-[13.5px]">
                        {column.name}
                    </Ident>
                    {touches?.primary ? <KeyRound size={12} strokeWidth={stroke} className="shrink-0" style={{ color: g.soft }} aria-label="Primary key" /> : null}
                </span>
                <span className="w-[22%] min-w-0 truncate">
                    <Ident tone={g.soft} className="text-[12.5px]">
                        {column.type === "timestamp with time zone" ? "timestamptz" : column.type}
                    </Ident>
                </span>
                <span className="flex min-w-0 flex-1 flex-wrap items-center gap-1.5 overflow-hidden" style={{ maxHeight: 22 }}>
                    {fresh ? <Chip tone="blue">Not applied yet</Chip> : null}
                    {touches?.primary ? <Chip>Primary key</Chip> : null}
                    {touches?.out ? (
                        <Chip>
                            <ArrowRight size={11} strokeWidth={stroke} className="mr-1" aria-hidden />
                            {touches.out.table}
                        </Chip>
                    ) : null}
                    {touches?.in.length ? <Chip>Pointed at by {touches.in.length}</Chip> : null}
                    {touches && touches.indexes.length && !touches.primary ? <Chip tone={unused ? "orange" : "neutral"}>{touches.unique ? "Unique" : unused ? "Index never used" : "Indexed"}</Chip> : null}
                    {touches?.checks.length ? <Chip>Checked</Chip> : null}
                    {touches?.policies.length ? <Chip>{touches.policies.length === 1 ? "In a policy" : `In ${touches.policies.length} policies`}</Chip> : null}
                </span>
                <span className="w-[86px] shrink-0 text-right text-[12px]" style={{ color: column.nullable ? g.soft : g.faint }}>
                    {column.nullable ? "Can be NULL" : "Never NULL"}
                </span>
            </button>
            {open ? <ColumnDetail page={page} model={model} column={column} touches={touches} /> : null}
        </div>
    );
}

function ColumnDetail({ page, model, column, touches }: { page: StructurePage; model: Model; column: PgColumn; touches: L.Touches | null }) {
    const lines: React.ReactNode[] = [];
    if (touches) {
        const table = model.table;
        if (touches.primary)
            lines.push(
                <Line key="pk" title="Primary key">
                    {table.primaryKey && table.primaryKey.length > 1 ? (
                        <>
                            With <Ident>{table.primaryKey.filter((name) => name !== column.name).join(", ")}</Ident>, it tells the rows apart.
                        </>
                    ) : (
                        "It tells the rows apart."
                    )}
                </Line>,
            );
        if (touches.out)
            lines.push(
                <Line key="out" title="Points to">
                    <TableLink page={page} table={touches.out.table} column={touches.out.target} />
                    <span className="block" style={{ color: g.mute }}>
                        {L.outWords[touches.out.onDelete]}
                    </span>
                </Line>,
            );
        if (touches.in.length)
            lines.push(
                <Line key="in" title="Pointed at by">
                    {touches.in.map((key) => (
                        <span key={`${key.table}.${key.column}`} className="block">
                            <TableLink page={page} table={key.table} column={key.column} pointer={`fk:${key.column}`} />
                            <span className="ml-2" style={{ color: g.mute }}>
                                {L.inWords[key.onDelete]}
                            </span>
                        </span>
                    ))}
                </Line>,
            );
        for (const index of touches.indexes) {
            const bytes = model.sizes.indexes.find((item) => item.index.name === index.name)?.bytes ?? index.bytes;
            const vector = model.vector?.index.name === index.name ? model.vector : null;
            lines.push(
                <Line key={index.name} title={index.unique ? "Unique index" : "Index"}>
                    <Ident>{index.name}</Ident>
                    <span className="block" style={{ color: index.scans === 0 ? attention.color : g.mute }}>
                        {L.methodName[index.method]} on ({L.indexKey(index)}), {fmt.bytes(bytes)}, {index.scans === 0 ? "never used: every write still updates it" : `used ${L.usedWords(index.scans)}`}
                    </span>
                    {vector ? (
                        <span className="block" style={{ color: g.mute }}>
                            {vector.distance} distance, {vector.params.map((param) => `${param.name} ${param.value}`).join(", ")}. {fmt.int(vector.withVector)} of {fmt.int(vector.rows)} rows have a vector; a query orders by <Ident tone={g.soft}>{`${vector.column} ${vector.operator} $1`}</Ident> to use it.
                        </span>
                    ) : null}
                </Line>,
            );
        }
        for (const check of touches.checks)
            lines.push(
                <Line key={check.name} title="Check">
                    <Ident>{check.expression}</Ident>
                    <span className="block" style={{ color: g.mute }}>
                        {check.name}
                    </span>
                </Line>,
            );
        for (const policy of touches.policies) {
            const sentence = L.policySentence(policy);
            lines.push(
                <Line key={policy.name} title="Policy">
                    <span style={{ color: g.text }}>{policy.name}</span>
                    {sentence ? (
                        <span className="block" style={{ color: g.mute }}>
                            <PhraseText phrase={sentence} page={page} />
                        </span>
                    ) : null}
                </Line>,
            );
        }
    }
    return (
        <div className="grid gap-x-8 gap-y-4 px-3 pb-4 pl-[38px] pt-1 @min-[760px]:grid-cols-[minmax(0,0.8fr)_minmax(0,1.2fr)]">
            <dl className="grid content-start gap-x-4 gap-y-1.5 text-[12.5px]" style={{ gridTemplateColumns: "84px minmax(0,1fr)" }}>
                <dt style={{ color: g.mute }}>Type</dt>
                <dd className="min-w-0">
                    <TypeText page={page} type={column.type} />
                </dd>
                <dt style={{ color: g.mute }}>Default</dt>
                <dd className="min-w-0">{column.default ? <DefaultText value={column.default} /> : <span style={{ color: g.mute }}>None</span>}</dd>
                <dt style={{ color: g.mute }}>Comment</dt>
                <dd className="min-w-0 leading-[1.55]" style={{ color: column.comment ? g.text : g.mute }}>
                    {column.comment ?? "None"}
                </dd>
                {touches?.common.length ? (
                    <>
                        <dt style={{ color: g.mute }}>Most common</dt>
                        <dd className="min-w-0 space-y-1 pt-0.5">
                            {touches.common.map((item) => (
                                <span key={item.value} className="flex items-center gap-2">
                                    <Ident className="w-[44%] truncate">{item.value}</Ident>
                                    <span className="block h-[5px] flex-1 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.07)" }}>
                                        <span className="block h-full rounded-full" style={{ width: `${item.share * 100}%`, background: g.soft, opacity: 0.75 }} />
                                    </span>
                                    <span className="w-8 text-right tabular-nums" style={{ color: g.mute }}>
                                        {Math.round(item.share * 100)}%
                                    </span>
                                </span>
                            ))}
                        </dd>
                    </>
                ) : null}
            </dl>
            <div className="space-y-2.5 text-[12.5px] leading-[1.55]">
                {touches === null ? (
                    <p style={{ color: g.soft }}>
                        <Ident tone={g.soft}>{L.migration.fileName}</Ident> adds it. It lands here when <Ident>{L.migration.command}</Ident> runs in a terminal of the workspace.
                    </p>
                ) : lines.length ? (
                    lines
                ) : (
                    <p style={{ color: g.mute }}>No key, index, check or policy names it.</p>
                )}
            </div>
        </div>
    );
}

function Line({ title, children }: { title: string; children: React.ReactNode }) {
    return (
        <div className="grid gap-x-3" style={{ gridTemplateColumns: "96px minmax(0,1fr)" }}>
            <span style={{ color: g.mute }}>{title}</span>
            <span className="min-w-0" style={{ color: g.soft }}>
                {children}
            </span>
        </div>
    );
}

// The rail: what belongs to the whole table --------------------------------------------------------------------------------

function RailSection({ title, aside, children }: { title: string; aside?: React.ReactNode; children: React.ReactNode }) {
    return (
        <section className="mb-7 last:mb-0">
            <div className="mb-2 flex items-baseline gap-2">
                <h3 className="text-[13px] font-semibold" style={{ color: g.text }}>
                    {title}
                </h3>
                {aside ? (
                    <span className="ml-auto text-[12px]" style={{ color: g.mute }}>
                        {aside}
                    </span>
                ) : null}
            </div>
            {children}
        </section>
    );
}

function Rail({ page, model, openSheet, show }: { page: StructurePage; model: Model; openSheet: () => void; show: (names: string[]) => void }) {
    const { table, sizes } = model;
    const unused = sizes.indexes.filter((item) => item.index.scans === 0);
    return (
        <>
            <RailSection title="Rows and size">
                <div className="space-y-2">
                    <RowCount page={page} table={table} />
                    {table.kind !== "view" ? (
                        <>
                            <p className="text-[12.5px] tabular-nums" style={{ color: g.soft }}>
                                {sizeLine(model)}: table {fmt.bytes(sizes.table)}, {table.indexes.length === 1 ? "its index" : L.plural(table.indexes.length, "index", "indexes")} {fmt.bytes(sizes.indexBytes)}
                            </p>
                            <SplitBar
                                label="Size on disk: the table and its indexes"
                                height={6}
                                parts={[
                                    { label: "Table", share: sizes.total ? sizes.table / sizes.total : 0, color: "rgba(237,236,234,0.55)" },
                                    { label: "Indexes", share: sizes.total ? sizes.indexBytes / sizes.total : 0, color: "rgba(237,236,234,0.24)" },
                                ]}
                            />
                            {unused.map((item) => (
                                <p key={item.index.name} className="flex items-start gap-2 text-[12.5px] leading-[1.5]" style={{ color: g.soft }}>
                                    <Dot color={attention.color} className="mt-[5px]" />
                                    <span>
                                        <Ident tone={g.text}>{item.index.name}</Ident> was never used and takes {fmt.bytes(item.bytes)}.
                                    </span>
                                </p>
                            ))}
                        </>
                    ) : (
                        <p className="text-[12.5px]" style={{ color: g.mute }}>
                            Nothing on disk: it runs its query each time it is read.
                        </p>
                    )}
                </div>
            </RailSection>

            {table.kind === "table" ? (
                <RailSection title="Policies" aside={table.policies.length ? fmt.int(table.policies.length) : undefined}>
                    {table.rls ? (
                        <RlsState table={table} />
                    ) : (
                        <p className="flex items-start gap-2 text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                            <Dot color={attention.color} className="mt-[5px]" />
                            <span>
                                <span style={{ color: attention.color }}>Row level security is off.</span> Anyone with the project&apos;s anon key can read and change every row through the API.
                            </span>
                        </p>
                    )}
                    <ul className="mt-2 space-y-1">
                        {table.policies.map((policy) => {
                            const named = model.columns.filter((entry) => entry.touches.policies.includes(policy)).map((entry) => entry.column.name);
                            const sentence = L.policySentence(policy);
                            return (
                                <li key={policy.name} className="rounded-[9px] px-2.5 py-2" style={{ background: "rgba(255,255,255,0.03)" }}>
                                    <p className="text-[13px]" style={{ color: g.text }}>
                                        {policy.name}
                                    </p>
                                    {sentence ? (
                                        <p className="mt-0.5 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                                            <PhraseText phrase={sentence} page={page} />
                                        </p>
                                    ) : null}
                                    {named.length ? (
                                        <button type="button" onClick={() => show(named)} className="-ml-1.5 mt-1 rounded-md px-1.5 py-0.5 text-[12px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]" style={{ color: g.soft }}>
                                            Show {named.length === 1 ? `the column ${named[0]}` : `its ${named.length} columns`}
                                        </button>
                                    ) : null}
                                </li>
                            );
                        })}
                    </ul>
                </RailSection>
            ) : null}

            {table.kind === "table" ? (
                <RailSection title="Triggers">
                    {table.triggers.length ? (
                        table.triggers.map((trigger) => (
                            <p key={trigger.name} className="text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                                {L.triggerWhen(trigger)}, Postgres runs{" "}
                                <button type="button" onClick={() => page.open({ kind: "function", name: trigger.function.replace(/\(.*$/, "") })} className={`${mono} text-[0.94em] underline decoration-white/20 underline-offset-[3px] hover:decoration-white/60`} style={{ color: g.text }}>
                                    {trigger.function}
                                </button>
                                .<span className="block" style={{ color: g.mute }}>{L.functionDoc(trigger.function)}</span>
                            </p>
                        ))
                    ) : (
                        <p className="text-[12.5px]" style={{ color: g.mute }}>
                            No trigger runs on this table.
                        </p>
                    )}
                </RailSection>
            ) : null}

            <RailSection title="In the code" aside={table.usedIn.length ? fmt.int(table.usedIn.length) : undefined}>
                <CodeBody page={page} model={model} stacked />
            </RailSection>

            <RailSection title={table.kind === "table" ? "CREATE statement" : "Statement"}>
                <p className="mb-2.5 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                    {L.plural(model.statement.split("\n").length, "line", "lines")}, as pg_dump writes it.
                </p>
                <div className="flex gap-2">
                    <Button size="sm" onClick={openSheet}>
                        Show the statement
                    </Button>
                    <CopyStatement table={table} statement={model.statement} tone="ghost" />
                </div>
            </RailSection>
        </>
    );
}
