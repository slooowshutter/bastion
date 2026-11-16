"use client";

// The parts of a table drawn for reading: columns, keys, indexes, checks, triggers, policies, size, the code that names
// it, a view's query. Variant A shows them all, one under the other; variant E folds each to a line and opens them here.

import { ArrowRight, FileCode, KeyRound } from "lucide-react";
import { useEffect, useRef } from "react";
import { useReducedMotion } from "framer-motion";
import { Badge, SplitBar, fmt, g, mono, stroke } from "../../kit";
import * as L from "./logic";
import { DefaultText, Dot, Ident, PhraseText, RlsState, Statement, TableLink, TypeText, UseMeter, attention, pending, revealIn, type Model, type StructurePage } from "./parts";

/** The part the page was asked to show first: lit softly, and scrolled into view once. */
export function usePointed<T extends HTMLElement>(id: string, pointer: string | null) {
    const ref = useRef<T>(null);
    const reduced = useReducedMotion();
    const on = pointer === id;
    useEffect(() => {
        if (on) revealIn(ref.current, "center", !reduced);
    }, [on, reduced]);
    return { ref, on, style: on ? { background: "rgba(255,255,255,0.06)", boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.08)" } : undefined };
}

type Body = { page: StructurePage; model: Model; dense?: boolean };

// Columns -------------------------------------------------------------------------------------------------------------

const columnGrid = "minmax(0,1.3fr) minmax(0,0.85fr) 88px minmax(0,1fr)";

export function ColumnsBody({ page, model, dense = false }: Body) {
    return (
        <div role="table" aria-label="Columns" className="-mx-3">
            <div role="row" className="grid items-center gap-x-3 px-3 text-[12px]" style={{ gridTemplateColumns: columnGrid, color: g.mute, height: dense ? 26 : 30 }}>
                <span role="columnheader">Name</span>
                <span role="columnheader">Type</span>
                <span role="columnheader">Can be NULL</span>
                <span role="columnheader">Default</span>
            </div>
            {model.columns.map(({ column, touches }) => (
                <ColumnRow key={column.name} page={page} column={column} touches={touches} dense={dense} />
            ))}
            {model.pending ? <PendingColumnRow page={page} dense={dense} /> : null}
        </div>
    );
}

function ColumnRow({ page, column, touches, dense }: { page: StructurePage; column: Model["columns"][number]["column"]; touches: L.Touches; dense: boolean }) {
    const pointed = usePointed<HTMLDivElement>(`col:${column.name}`, page.pointer);
    return (
        <div ref={pointed.ref} role="row" className={`grid items-start gap-x-3 rounded-[9px] px-3 transition-colors duration-150 hover:bg-[var(--tint)] ${dense ? "py-1.5" : "py-2.5"}`} style={{ gridTemplateColumns: columnGrid, ...pointed.style }}>
            <div role="cell" className="min-w-0">
                <p className="flex items-center gap-1.5">
                    <Ident className="truncate text-[13px]">{column.name}</Ident>
                    {touches.primary ? (
                        <span title="Primary key" aria-label="Primary key" className="shrink-0">
                            <KeyRound size={12} strokeWidth={stroke} style={{ color: g.soft }} aria-hidden />
                        </span>
                    ) : null}
                </p>
                {column.comment ? (
                    <p className="mt-0.5 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                        {column.comment}
                    </p>
                ) : null}
                {touches.out ? (
                    <p className="mt-0.5 flex items-center gap-1.5 text-[12.5px]" style={{ color: g.mute }}>
                        Points to <TableLink page={page} table={touches.out.table} column={touches.out.target} />
                    </p>
                ) : null}
            </div>
            <div role="cell" className="min-w-0 truncate pt-px text-[13px]">
                <TypeText page={page} type={column.type} />
            </div>
            <div role="cell" className="pt-px text-[13px]" style={{ color: column.nullable ? g.soft : g.faint }}>
                {column.nullable ? "Yes" : "No"}
            </div>
            <div role="cell" className="min-w-0 truncate pt-px text-[13px]" title={column.default}>
                {column.default ? <DefaultText value={column.default} /> : null}
            </div>
        </div>
    );
}

/** The column the migration adds: drawn where it will land, in the migration's blue, until it is applied. */
function PendingColumnRow({ page, dense }: { page: StructurePage; dense: boolean }) {
    const pointed = usePointed<HTMLDivElement>("col:source", page.pointer);
    const column = L.migration.column;
    return (
        <div ref={pointed.ref} role="row" className={`mt-1 grid items-start gap-x-3 rounded-[9px] px-3 ${dense ? "py-1.5" : "py-2.5"}`} style={{ gridTemplateColumns: columnGrid, background: pending.soft, boxShadow: `inset 0 0 0 1px ${pending.line}` }}>
            <div role="cell" className="min-w-0">
                <p className="flex items-center gap-2">
                    <Ident tone={pending.color} className="text-[13px]">
                        {column.name}
                    </Ident>
                    <Badge tone="blue">Not applied yet</Badge>
                </p>
                {column.comment ? (
                    <p className="mt-0.5 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                        {column.comment}
                    </p>
                ) : null}
            </div>
            <div role="cell" className="truncate pt-px text-[13px]">
                <TypeText page={page} type={column.type} />
            </div>
            <div role="cell" className="pt-px text-[13px]" style={{ color: column.nullable ? g.soft : g.faint }}>
                {column.nullable ? "Yes" : "No"}
            </div>
            <div role="cell" className="truncate pt-px text-[13px]">
                <DefaultText value={column.default} />
            </div>
        </div>
    );
}

// Keys ----------------------------------------------------------------------------------------------------------------

function KeyLabel({ children }: { children: React.ReactNode }) {
    return (
        <p className="pt-[7px] text-[12.5px]" style={{ color: g.mute }}>
            {children}
        </p>
    );
}

export function KeysBody({ page, model, dense = false }: Body) {
    const { table } = model;
    const pkIndex = table.indexes.find((index) => index.name === `${table.name}_pkey`);
    const pk = usePointed<HTMLDivElement>("pk", page.pointer);
    const pad = dense ? "py-1" : "py-1.5";
    return (
        <div className="grid gap-x-5 gap-y-3" style={{ gridTemplateColumns: "104px minmax(0,1fr)" }}>
            <KeyLabel>Primary key</KeyLabel>
            {table.primaryKey ? (
                <div ref={pk.ref} className={`-mx-2 flex flex-wrap items-baseline gap-x-3 gap-y-1 rounded-[9px] px-2 ${pad}`} style={pk.style}>
                    <span className="flex items-center gap-1.5">
                        {table.primaryKey.map((name) => (
                            <span key={name} className="rounded-[6px] px-1.5 py-0.5" style={{ background: "rgba(255,255,255,0.06)" }}>
                                <Ident className="text-[12.5px]">{name}</Ident>
                            </span>
                        ))}
                    </span>
                    {pkIndex ? (
                        <span className="text-[12.5px]" style={{ color: g.mute }}>
                            Its index <Ident tone={g.soft}>{pkIndex.name}</Ident> was used {L.usedWords(pkIndex.scans)}
                        </span>
                    ) : null}
                </div>
            ) : (
                <p className={`${pad} flex items-center gap-2 text-[13px]`} style={{ color: attention.color }}>
                    <Dot color={attention.color} />
                    None. The grid shows its rows read only.
                </p>
            )}
            <KeyLabel>Points to</KeyLabel>
            <div className="space-y-1">
                {model.out.length ? (
                    model.out.map((key) => <KeyOutRow key={key.column} page={page} item={key} pad={pad} />)
                ) : (
                    <p className={`${pad} text-[13px]`} style={{ color: g.mute }}>
                        No other table
                    </p>
                )}
            </div>
            <KeyLabel>Pointed at by</KeyLabel>
            <div className="space-y-1">
                {model.in.length ? (
                    model.in.map((key) => <KeyInRow key={`${key.table}.${key.column}`} page={page} item={key} pad={pad} />)
                ) : (
                    <p className={`${pad} text-[13px]`} style={{ color: g.mute }}>
                        No table points here
                    </p>
                )}
            </div>
        </div>
    );
}

function KeyOutRow({ page, item, pad }: { page: StructurePage; item: L.KeyOut; pad: string }) {
    const pointed = usePointed<HTMLDivElement>(`fk:${item.column}`, page.pointer);
    return (
        <div ref={pointed.ref} className={`-mx-2 rounded-[9px] px-2 ${pad}`} style={pointed.style}>
            <p className="flex flex-wrap items-center gap-x-2 text-[13px]">
                <Ident>{item.column}</Ident>
                <ArrowRight size={13} strokeWidth={stroke} style={{ color: g.faint }} aria-label="points to" />
                <TableLink page={page} table={item.table} column={item.target} />
            </p>
            <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                {L.outWords[item.onDelete]}
            </p>
        </div>
    );
}

function KeyInRow({ page, item, pad }: { page: StructurePage; item: L.KeyIn; pad: string }) {
    const pointed = usePointed<HTMLDivElement>(`in:${item.table}.${item.column}`, page.pointer);
    return (
        <div ref={pointed.ref} className={`-mx-2 rounded-[9px] px-2 ${pad}`} style={pointed.style}>
            <p className="flex flex-wrap items-center gap-x-2 text-[13px]">
                <TableLink page={page} table={item.table} column={item.column} pointer={`fk:${item.column}`} />
                <ArrowRight size={13} strokeWidth={stroke} style={{ color: g.faint }} aria-label="points to" />
                <Ident tone={g.soft}>{item.target}</Ident>
            </p>
            <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                {L.inWords[item.onDelete]}
            </p>
        </div>
    );
}

// Indexes -------------------------------------------------------------------------------------------------------------

export function IndexesBody({ page, model, dense = false }: Body) {
    if (!model.table.indexes.length)
        return (
            <p className="text-[13px]" style={{ color: g.mute }}>
                No index. Every filter reads the whole table.
            </p>
        );
    return (
        <div className="-mx-3 space-y-0.5">
            {model.sizes.indexes.map(({ index, bytes }) => (
                <IndexRow key={index.name} page={page} model={model} index={index} bytes={bytes} dense={dense} />
            ))}
        </div>
    );
}

function IndexRow({ page, model, index, bytes, dense }: { page: StructurePage; model: Model; index: Model["table"]["indexes"][number]; bytes: number; dense: boolean }) {
    const pointed = usePointed<HTMLDivElement>(`index:${index.name}`, page.pointer);
    const vector = model.vector?.index.name === index.name ? model.vector : null;
    return (
        <div ref={pointed.ref} className={`rounded-[9px] px-3 transition-colors duration-150 hover:bg-[var(--tint)] ${dense ? "py-1.5" : "py-2.5"}`} style={pointed.style}>
            <div className="flex items-center gap-2">
                <Ident className="min-w-0 truncate text-[13px]">{index.name}</Ident>
                <Badge>{L.methodName[index.method]}</Badge>
                {index.unique ? <Badge>Unique</Badge> : null}
                <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: g.soft }}>
                    {fmt.bytes(bytes)}
                </span>
            </div>
            <div className="mt-1 flex items-center gap-3">
                <Ident tone={g.soft} className="min-w-0 flex-1 truncate text-[12.5px]">
                    ({L.indexKey(index)})
                </Ident>
                <span className="flex shrink-0 items-center gap-2.5 text-[12.5px] tabular-nums" style={{ color: index.scans === 0 ? attention.color : g.mute }}>
                    <UseMeter table={model.table} scans={index.scans} />
                    <span className="w-[150px] whitespace-nowrap text-right">{index.scans === 0 ? "Never used" : `Used ${L.usedWords(index.scans)}`}</span>
                </span>
            </div>
            {index.scans === 0 ? (
                <p className="mt-1.5 text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                    Never used since the server started. It takes {fmt.bytes(bytes)} and every write still updates it.
                </p>
            ) : null}
            {vector ? (
                <p className="mt-1.5 text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                    {vector.distance} distance on {fmt.int(vector.dimensions)} numbers, with {vector.params.map((param) => `${param.name} ${param.value}`).join(" and ")}. {fmt.int(vector.withVector)} of {fmt.int(vector.rows)} rows have a vector. A query uses it when it orders by <Ident>{`${vector.column} ${vector.operator} $1`}</Ident>.
                </p>
            ) : null}
        </div>
    );
}

// Checks, triggers ----------------------------------------------------------------------------------------------------

export function ChecksBody({ page, model, dense = false }: Body) {
    if (!model.table.checks.length)
        return (
            <p className="text-[13px]" style={{ color: g.mute }}>
                No check beyond the types and NOT NULL.
            </p>
        );
    return (
        <div className="-mx-3 space-y-0.5">
            {model.table.checks.map((check) => (
                <CheckRow key={check.name} page={page} table={model.table} check={check} dense={dense} />
            ))}
        </div>
    );
}

function CheckRow({ page, table, check, dense }: { page: StructurePage; table: Model["table"]; check: Model["table"]["checks"][number]; dense: boolean }) {
    const pointed = usePointed<HTMLDivElement>(`check:${check.name}`, page.pointer);
    const words = L.checkWords(table, check.name);
    return (
        <div ref={pointed.ref} className={`grid items-baseline gap-x-4 rounded-[9px] px-3 ${dense ? "py-1.5" : "py-2"}`} style={{ gridTemplateColumns: "minmax(0,0.8fr) minmax(0,1.2fr)", ...pointed.style }}>
            <p className="text-[13px]" style={{ color: g.text }} title={check.name}>
                {words.charAt(0).toUpperCase() + words.slice(1)}
            </p>
            <Ident tone={g.soft} className="text-[12.5px]">
                {check.expression}
            </Ident>
        </div>
    );
}

export function TriggersBody({ page, model, dense = false }: Body) {
    if (!model.table.triggers.length)
        return (
            <p className="text-[13px]" style={{ color: g.mute }}>
                No trigger runs on this table.
            </p>
        );
    return (
        <div className="-mx-3 space-y-0.5">
            {model.table.triggers.map((trigger) => (
                <TriggerRow key={trigger.name} page={page} trigger={trigger} dense={dense} />
            ))}
        </div>
    );
}

function TriggerRow({ page, trigger, dense }: { page: StructurePage; trigger: Model["table"]["triggers"][number]; dense: boolean }) {
    const pointed = usePointed<HTMLDivElement>(`trigger:${trigger.name}`, page.pointer);
    const name = trigger.function.replace(/\(.*$/, "");
    return (
        <div ref={pointed.ref} className={`rounded-[9px] px-3 ${dense ? "py-1.5" : "py-2"}`} style={pointed.style}>
            <p className="flex flex-wrap items-baseline gap-x-1.5 text-[13px]" style={{ color: g.text }}>
                {L.triggerWhen(trigger)}, Postgres runs
                <button type="button" onClick={() => page.open({ kind: "function", name })} className={`${mono} text-[0.94em] underline decoration-white/20 underline-offset-[3px] hover:decoration-white/60`} style={{ color: g.text }}>
                    {trigger.function}
                </button>
            </p>
            <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                {L.functionDoc(trigger.function)} <Ident tone={g.faint}>{trigger.name}</Ident>
            </p>
        </div>
    );
}

// Policies (Supabase Studio puts them next to the table; here they come in words, with the SQL under) -----------------------

export function PoliciesBody({ page, model, dense = false }: Body) {
    const { table } = model;
    return (
        <div>
            {table.rls ? (
                <RlsState table={table} />
            ) : (
                <div className="flex items-start gap-3 rounded-[10px] px-3.5 py-3" style={{ background: attention.soft }}>
                    <Dot color={attention.color} className="mt-[6px]" />
                    <p className="text-[13px] leading-[1.6]" style={{ color: g.soft }}>
                        <span style={{ color: g.text }}>Row level security is off.</span> Anyone with the project&apos;s anon key can read and change every row through the API.
                    </p>
                </div>
            )}
            {table.rls && !table.policies.length ? (
                <p className="mt-2 text-[13px]" style={{ color: g.mute }}>
                    No policy, so only the service key reads it.
                </p>
            ) : null}
            <div className={`${dense ? "mt-2 space-y-1.5" : "mt-3 space-y-2"}`}>
                {table.policies.map((policy) => (
                    <PolicyBlock key={policy.name} page={page} policy={policy} dense={dense} />
                ))}
            </div>
        </div>
    );
}

function PolicyBlock({ page, policy, dense }: { page: StructurePage; policy: Model["table"]["policies"][number]; dense: boolean }) {
    const pointed = usePointed<HTMLDivElement>(`policy:${policy.name}`, page.pointer);
    const sentence = L.policySentence(policy);
    return (
        <div ref={pointed.ref} className={`rounded-[10px] ${dense ? "px-3 py-2.5" : "px-3.5 py-3"}`} style={{ background: "rgba(255,255,255,0.028)", ...pointed.style }}>
            <p className="text-[13.5px] font-medium" style={{ color: g.text }}>
                {policy.name}
            </p>
            {sentence ? (
                <p className="mt-1 text-[13px] leading-[1.6]" style={{ color: g.soft }}>
                    <PhraseText phrase={sentence} page={page} />
                </p>
            ) : null}
            <PolicySql policy={policy} className="mt-2" />
        </div>
    );
}

/** The policy as SQL, quiet: `FOR SELECT TO authenticated USING (...)`. */
export function PolicySql({ policy, className = "" }: { policy: Model["table"]["policies"][number]; className?: string }) {
    return (
        <div className={`${mono} space-y-0.5 text-[12px] leading-[1.6] ${className}`} style={{ color: g.mute }}>
            <p>
                <span style={{ color: g.faint }}>FOR </span>
                {policy.command}
                <span style={{ color: g.faint }}> TO </span>
                {policy.roles.join(", ")}
            </p>
            {policy.using ? (
                <p>
                    <span style={{ color: g.faint }}>USING </span>
                    {policy.using}
                </p>
            ) : null}
            {policy.check ? (
                <p>
                    <span style={{ color: g.faint }}>WITH CHECK </span>
                    {policy.check}
                </p>
            ) : null}
        </div>
    );
}

// Size, code, a view's query ---------------------------------------------------------------------------------------------

export function SizeBody({ model }: Body) {
    const { sizes } = model;
    const biggest = [...sizes.indexes].sort((a, b) => b.bytes - a.bytes)[0];
    const share = (bytes: number) => (sizes.total ? bytes / sizes.total : 0);
    return (
        <div>
            <p className="text-[15px] font-medium tabular-nums" style={{ color: g.text }}>
                {fmt.bytes(sizes.total)}
                <span className="ml-2 text-[12.5px] font-normal" style={{ color: g.mute }}>
                    on disk, on {model.where === "production" ? "Production" : "Local"}
                </span>
            </p>
            <div className="mt-3">
                <SplitBar
                    label="Size on disk: the table and its indexes"
                    height={8}
                    parts={[
                        { label: "Table", share: share(sizes.table), color: "rgba(237,236,234,0.55)" },
                        { label: "Indexes", share: share(sizes.indexBytes), color: "rgba(237,236,234,0.24)" },
                    ]}
                />
            </div>
            <div className="mt-2.5 flex flex-wrap gap-x-6 gap-y-1 text-[12.5px] tabular-nums" style={{ color: g.soft }}>
                <span className="flex items-center gap-2">
                    <Dot color="rgba(237,236,234,0.55)" />
                    Table {fmt.bytes(sizes.table)}
                </span>
                <span className="flex items-center gap-2">
                    <Dot color="rgba(237,236,234,0.24)" />
                    {L.plural(model.table.indexes.length, "index", "indexes")} {fmt.bytes(sizes.indexBytes)}
                </span>
            </div>
            {biggest && model.table.indexes.length > 1 && biggest.bytes > sizes.indexBytes * 0.6 ? (
                <p className="mt-2 text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                    The largest index is <Ident tone={g.soft}>{biggest.index.name}</Ident>, {fmt.bytes(biggest.bytes)}.
                </p>
            ) : null}
        </div>
    );
}

export function CodeBody({ model, stacked = false }: Body & { stacked?: boolean }) {
    if (!model.table.usedIn.length)
        return (
            <p className="text-[13px]" style={{ color: g.mute }}>
                No file of the repository names this table.
            </p>
        );
    return (
        <ul className="space-y-0.5">
            {model.table.usedIn.map((path) => {
                const slash = path.lastIndexOf("/");
                if (stacked)
                    return (
                        <li key={path} className="flex items-start gap-2 py-1 text-[12.5px]">
                            <FileCode size={14} strokeWidth={stroke} className="mt-px shrink-0" style={{ color: g.faint }} aria-hidden />
                            <span className="min-w-0">
                                <span className="block truncate" style={{ color: g.text }}>
                                    {path.slice(slash + 1)}
                                </span>
                                <span className="block truncate text-[12px]" style={{ color: g.mute }}>
                                    {path.slice(0, slash)}
                                </span>
                            </span>
                        </li>
                    );
                return (
                    <li key={path} className="flex h-7 items-center gap-2 text-[13px]">
                        <FileCode size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.faint }} aria-hidden />
                        <span className="truncate" style={{ color: g.text }}>
                            {path.slice(slash + 1)}
                        </span>
                        <span className="truncate text-[12.5px]" style={{ color: g.mute }}>
                            {path.slice(0, slash)}
                        </span>
                    </li>
                );
            })}
        </ul>
    );
}

export function QueryBody({ page, model }: Body) {
    const reads = L.readsFrom(model.table);
    return (
        <div>
            <div className="rounded-[10px] px-2 py-3" style={{ background: "rgba(255,255,255,0.03)" }}>
                <Statement code={model.table.definition ?? ""} numbers={false} wrap />
            </div>
            <p className="mt-3 flex flex-wrap items-center gap-x-2 gap-y-1 text-[13px]" style={{ color: g.soft }}>
                Reads
                {reads.map((name, index) => (
                    <span key={name} className="inline-flex items-center gap-x-2">
                        <TableLink page={page} table={name} />
                        {index < reads.length - 2 ? "," : index === reads.length - 2 ? " and" : null}
                    </span>
                ))}
            </p>
            {model.table.kind === "materialized view" ? (
                <p className="mt-2 text-[12.5px] leading-[1.6]" style={{ color: g.mute }}>
                    It keeps the result on disk until <Ident tone={g.soft}>REFRESH MATERIALIZED VIEW {model.table.name}</Ident> runs again.
                </p>
            ) : (
                <p className="mt-2 text-[12.5px] leading-[1.6]" style={{ color: g.mute }}>
                    A view stores nothing: it runs this query each time it is read.
                </p>
            )}
        </div>
    );
}

/** The body of a section, by its id. */
export function SectionBody({ id, page, model, dense = false }: { id: L.SectionId } & Body) {
    const props = { page, model, dense };
    switch (id) {
        case "columns":
            return <ColumnsBody {...props} />;
        case "keys":
            return <KeysBody {...props} />;
        case "indexes":
            return <IndexesBody {...props} />;
        case "checks":
            return <ChecksBody {...props} />;
        case "triggers":
            return <TriggersBody {...props} />;
        case "policies":
            return <PoliciesBody {...props} />;
        case "size":
            return <SizeBody {...props} />;
        case "code":
            return <CodeBody {...props} />;
        case "query":
        case "reads":
            return <QueryBody {...props} />;
    }
}

/** The quiet count beside a section's title. */
export function sectionCount(model: Model, id: L.SectionId): string | null {
    const { table } = model;
    switch (id) {
        case "columns":
            return fmt.int(table.columns.length);
        case "keys":
            return fmt.int((table.primaryKey ? 1 : 0) + model.out.length + model.in.length);
        case "indexes":
            return table.indexes.length ? fmt.int(table.indexes.length) : null;
        case "checks":
            return table.checks.length ? fmt.int(table.checks.length) : null;
        case "triggers":
            return table.triggers.length ? fmt.int(table.triggers.length) : null;
        case "policies":
            return table.policies.length ? fmt.int(table.policies.length) : null;
        case "size":
            return fmt.bytes(model.sizes.total);
        case "code":
            return table.usedIn.length ? fmt.int(table.usedIn.length) : null;
        default:
            return null;
    }
}
