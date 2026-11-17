"use client";

// B. Working grid: a breadcrumb instead of the tree, each part of the table in its own dense grid behind a tab, and an
// inspector at the right that says everything about the selected row. Up and down move, Return follows a key.

import { ArrowRight, KeyRound } from "lucide-react";
import { useState } from "react";
import { Badge, Button, Grid, ProductionFrame, fmt, g, mono, stroke, type GridColumn } from "../../kit";
import type { PgTable } from "../../data";
import * as L from "./logic";
import { Breadcrumb, CopyStatement, DefaultText, Dot, Ident, MigrationNotice, OtherObject, PhraseText, RowCount, SendStructure, Statement, TableLink, TypeText, UseMeter, ViewSwitch, attention, pending, revealIn, useModel, type Model, type StructurePage } from "./parts";
import { PolicySql, QueryBody } from "./sections";

type Item = { id: string; cells: Record<string, React.ReactNode> };

export function VariantB({ page }: { page: StructurePage }) {
    return (
        <ProductionFrame on={page.production} className="@container">
            <div className="flex h-full min-h-0 flex-col">
                <header className="flex h-12 shrink-0 items-center gap-3 pl-2 pr-3" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                    <Breadcrumb page={page} />
                    {page.table?.comment ? (
                        <span className="min-w-0 flex-1 truncate text-[12.5px] @max-[980px]:hidden" style={{ color: g.mute }}>
                            {page.table.comment}
                        </span>
                    ) : (
                        <span className="flex-1" />
                    )}
                    {page.table ? (
                        <>
                            <ViewSwitch page={page} size="sm" />
                            <SendStructure page={page} table={page.table} />
                        </>
                    ) : null}
                </header>
                {page.table ? (
                    <Workbench key={`${page.table.name}:${page.where}`} page={page} table={page.table} />
                ) : (
                    <div className="min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                        <OtherObject page={page} />
                    </div>
                )}
            </div>
        </ProductionFrame>
    );
}

function Workbench({ page, table }: { page: StructurePage; table: PgTable }) {
    const model = useModel(table, page.where);
    const parts: L.SectionId[] = model.sections.filter((id) => id !== "reads");
    const asked = L.sectionOfPointer(page.pointer) ?? page.focus?.section ?? null;
    const [part, setPart] = useState<L.SectionId>(asked && parts.includes(asked) ? asked : parts[0]);
    const [chosen, setChosen] = useState<Record<string, string>>(() => {
        const at = L.sectionOfPointer(page.pointer);
        return at && page.pointer ? { [at]: page.pointer } : {};
    });
    const grid = gridOf(part, page, model);
    const selected = grid && grid.rows.length ? chosen[part] && grid.rows.some((row) => row.id === chosen[part]) ? chosen[part] : grid.rows[0].id : null;
    const select = (id: string) => setChosen({ ...chosen, [part]: id });
    const sql = page.view === "sql";

    const onKeyDown = (event: React.KeyboardEvent<HTMLDivElement>) => {
        if (!grid || !grid.rows.length) return;
        const at = grid.rows.findIndex((row) => row.id === selected);
        if (event.key === "ArrowDown" || event.key === "ArrowUp") {
            event.preventDefault();
            const next = grid.rows[Math.min(grid.rows.length - 1, Math.max(0, at + (event.key === "ArrowDown" ? 1 : -1)))];
            select(next.id);
            requestAnimationFrame(() => revealIn(event.currentTarget.querySelector<HTMLElement>('[role="row"][aria-selected="true"]'), "nearest", false));
        }
        if (event.key === "Enter" && selected) {
            const target = followOf(model, selected);
            if (target) page.openTable(target.table, target.pointer);
        }
    };

    return (
        <>
            <div className="flex h-11 shrink-0 items-center gap-1 overflow-x-auto px-2 [scrollbar-width:none]">
                {sql ? (
                    <>
                        <span className="px-2 text-[13px] font-medium" style={{ color: g.text }}>
                            CREATE statement
                        </span>
                        <span className="text-[12.5px]" style={{ color: g.mute }}>
                            {L.plural(model.statement.split("\n").length, "line", "lines")}, as pg_dump writes it
                        </span>
                        <span className="flex-1" />
                        <CopyStatement table={table} statement={model.statement} />
                    </>
                ) : (
                    <>
                        <div role="tablist" aria-label="Parts of the table" className="flex items-center gap-0.5">
                            {parts.map((id) => {
                                const on = id === part;
                                const count = countOf(model, id);
                                return (
                                    <button
                                        key={id}
                                        type="button"
                                        role="tab"
                                        aria-selected={on}
                                        onClick={() => setPart(id)}
                                        className={`flex h-7 shrink-0 items-center gap-1.5 rounded-[8px] px-2.5 text-[12.5px] transition-colors duration-150 ${on ? "bg-white/[0.08]" : "hover:bg-[var(--tint)]"}`}
                                        style={{ color: on ? g.text : g.mute }}
                                    >
                                        {L.sectionTitle[id]}
                                        {count !== null ? <span className="tabular-nums" style={{ color: on ? g.soft : g.faint }}>{count}</span> : null}
                                        {id === "policies" && table.kind === "table" && !table.rls ? <Dot color={attention.color} /> : null}
                                        {id === "keys" && table.kind === "table" && !table.primaryKey ? <Dot color={attention.color} /> : null}
                                        {id === "indexes" && table.indexes.some((index) => index.scans === 0) ? <Dot color={attention.color} /> : null}
                                        {id === "columns" && model.pending ? <Dot color={pending.color} /> : null}
                                    </button>
                                );
                            })}
                        </div>
                        <span className="flex-1" />
                        <span className="flex shrink-0 items-center gap-4 pl-3 pr-1">
                            <RowCount page={page} table={table} />
                            <span className="text-[12.5px] tabular-nums @max-[980px]:hidden" style={{ color: g.mute }}>
                                {table.kind === "view" ? "Nothing on disk" : `${fmt.bytes(model.sizes.total)} on disk`}
                            </span>
                        </span>
                    </>
                )}
            </div>
            {model.pending && !sql ? <MigrationNotice look="line" className="mx-2 mb-2 shrink-0" /> : null}
            {table.kind === "table" && !table.primaryKey && !sql ? (
                <div className="mx-2 mb-2 flex min-h-10 shrink-0 items-center gap-3 rounded-[10px] px-3.5 text-[13px]" style={{ background: attention.soft, color: g.text }}>
                    <Dot color={attention.color} />
                    No primary key
                    <span className="truncate" style={{ color: g.soft }}>
                        Nothing tells two rows apart for sure, so the grid shows its rows read only.
                    </span>
                </div>
            ) : null}
            <div className="flex min-h-0 flex-1 gap-1.5 px-1.5 pb-1.5">
                {sql ? (
                    <div className="min-h-0 flex-1 overflow-auto rounded-[12px] py-3 [scrollbar-width:thin]" style={{ background: "rgba(10,10,9,0.22)" }}>
                        <Statement code={model.statement} owners={model.owners} />
                    </div>
                ) : part === "query" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto rounded-[12px] px-5 py-4 [scrollbar-width:thin]" style={{ background: "#222221" }}>
                        <div className="max-w-[860px]">
                            <QueryBody page={page} model={model} />
                        </div>
                    </div>
                ) : grid ? (
                    <>
                        <div tabIndex={0} onKeyDown={onKeyDown} aria-label={`${L.sectionTitle[part]} of ${table.name}`} className="flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden rounded-[12px] outline-none focus-visible:shadow-[0_0_0_1px_rgba(237,236,234,0.35)]">
                            {grid.lead}
                            {grid.rows.length ? (
                                <Grid columns={grid.columns} rows={grid.rows} rowKey={(row) => row.id} selected={selected} onSelect={(id) => select(id)} density="dense" numbered={part === "columns"} className="min-h-0 flex-1" />
                            ) : (
                                <p className="px-4 py-4 text-[13px]" style={{ color: g.mute }}>
                                    {grid.empty}
                                </p>
                            )}
                        </div>
                        {selected ? (
                            <aside aria-label="Inspector" className="min-h-0 w-[340px] shrink-0 overflow-y-auto rounded-[12px] px-4 py-4 [scrollbar-width:thin] @max-[980px]:w-[280px]" style={{ background: "#222221" }}>
                                <Inspector page={page} model={model} id={selected} />
                            </aside>
                        ) : null}
                    </>
                ) : null}
            </div>
        </>
    );
}

function countOf(model: Model, id: L.SectionId): string | null {
    const { table } = model;
    switch (id) {
        case "columns":
            return fmt.int(table.columns.length + (model.pending ? 1 : 0));
        case "keys":
            return fmt.int((table.primaryKey ? 1 : 0) + model.out.length + model.in.length);
        case "indexes":
            return fmt.int(table.indexes.length);
        case "checks":
            return fmt.int(table.checks.length);
        case "triggers":
            return fmt.int(table.triggers.length);
        case "policies":
            return fmt.int(table.policies.length);
        case "code":
            return fmt.int(table.usedIn.length);
        default:
            return null;
    }
}

// The grid of each part --------------------------------------------------------------------------------------------------

const text = (value: React.ReactNode, tone: string = g.text) => <span style={{ color: tone }}>{value}</span>;
const code = (value: string, tone: string = g.text) => <Ident tone={tone}>{value}</Ident>;
const col = (key: string, label: string, width: number, align?: "right"): GridColumn<Item> => ({ key, label, width, align, render: (row) => row.cells[key] });
const deleteWord: Record<L.KeyOut["onDelete"], string> = { cascade: "Cascade", restrict: "Restrict", "no action": "No action", "set null": "Set NULL" };

function gridOf(part: L.SectionId, page: StructurePage, model: Model): { columns: GridColumn<Item>[]; rows: Item[]; empty: string; lead?: React.ReactNode } | null {
    const { table } = model;
    switch (part) {
        case "columns":
            return {
                columns: [col("name", "Name", 210), col("type", "Type", 176), col("null", "Can be NULL", 112), col("default", "Default", 220), col("comment", "Comment", 380)],
                rows: [
                    ...model.columns.map(({ column, touches }) => ({
                        id: `col:${column.name}`,
                        cells: {
                            name: (
                                <span className="flex min-w-0 items-center gap-1.5">
                                    {code(column.name)}
                                    {touches.primary ? <KeyRound size={11} strokeWidth={stroke} style={{ color: g.soft }} aria-label="Primary key" /> : null}
                                    {touches.out ? <ArrowRight size={11} strokeWidth={stroke} style={{ color: g.mute }} aria-label={`Points to ${touches.out.table}`} /> : null}
                                </span>
                            ),
                            type: <TypeText page={page} type={column.type} />,
                            null: text(column.nullable ? "Yes" : "No", column.nullable ? g.soft : g.faint),
                            default: <DefaultText value={column.default} />,
                            comment: text(column.comment ?? "", g.mute),
                        },
                    })),
                    ...(model.pending
                        ? [
                              {
                                  id: "col:source",
                                  cells: {
                                      name: (
                                          <span className="flex items-center gap-2">
                                              {code(model.pending.column.name, pending.color)}
                                              <Badge tone="blue">Not applied yet</Badge>
                                          </span>
                                      ),
                                      type: <TypeText page={page} type={model.pending.column.type} />,
                                      null: text(model.pending.column.nullable ? "Yes" : "No", g.faint),
                                      default: <DefaultText value={model.pending.column.default} />,
                                      comment: text(model.pending.column.comment ?? "", g.mute),
                                  },
                              },
                          ]
                        : []),
                ],
                empty: "",
            };
        case "keys": {
            const pk: Item[] = table.primaryKey ? [{ id: "pk", cells: { kind: text("Primary key"), columns: code(table.primaryKey.join(", ")), other: text("", g.mute), delete: text("", g.mute), name: code(`${table.name}_pkey`, g.mute) } }] : [];
            return {
                columns: [col("kind", "Key", 130), col("columns", "Column", 170), col("other", "Other side", 240), col("delete", "On delete", 110), col("name", "Constraint", 300)],
                rows: [
                    ...pk,
                    ...model.out.map((key) => ({ id: `fk:${key.column}`, cells: { kind: text("Points to"), columns: code(key.column), other: <TableLink page={page} table={key.table} column={key.target} />, delete: text(deleteWord[key.onDelete], g.soft), name: code(`${table.name}_${key.column}_fkey`, g.mute) } })),
                    ...model.in.map((key) => ({ id: `in:${key.table}.${key.column}`, cells: { kind: text("Pointed at by"), columns: code(key.target), other: <TableLink page={page} table={key.table} column={key.column} pointer={`fk:${key.column}`} />, delete: text(deleteWord[key.onDelete], g.soft), name: code(`${key.table}_${key.column}_fkey`, g.mute) } })),
                ],
                empty: "No key, and no other table points here.",
            };
        }
        case "indexes":
            return {
                columns: [col("name", "Name", 280), col("key", "Columns", 250), col("method", "Method", 84), col("unique", "Unique", 72), col("size", "Size", 84, "right"), col("used", "Used", 170, "right")],
                rows: model.sizes.indexes.map(({ index, bytes }) => ({
                    id: `index:${index.name}`,
                    cells: {
                        name: code(index.name),
                        key: code(L.indexKey(index), g.soft),
                        method: text(L.methodName[index.method], g.soft),
                        unique: text(index.unique ? "Yes" : "No", index.unique ? g.soft : g.faint),
                        size: <span className="tabular-nums" style={{ color: g.soft }}>{fmt.bytes(bytes)}</span>,
                        used: (
                            <span className="flex items-center gap-2.5 tabular-nums" style={{ color: index.scans === 0 ? attention.color : g.soft }}>
                                <UseMeter table={table} scans={index.scans} width={44} />
                                <span className="w-[80px] text-right">{index.scans === 0 ? "Never" : fmt.compact(index.scans)}</span>
                            </span>
                        ),
                    },
                })),
                empty: "No index. Every filter reads the whole table.",
            };
        case "checks":
            return {
                columns: [col("name", "Name", 300), col("expression", "Expression", 440)],
                rows: table.checks.map((check) => ({ id: `check:${check.name}`, cells: { name: code(check.name), expression: code(check.expression, g.soft) } })),
                empty: "No check beyond the types and NOT NULL.",
            };
        case "triggers":
            return {
                columns: [col("name", "Name", 280), col("when", "When", 230), col("function", "Runs", 220)],
                rows: table.triggers.map((trigger) => ({ id: `trigger:${trigger.name}`, cells: { name: code(trigger.name), when: text(L.triggerWhen(trigger), g.soft), function: code(trigger.function, g.soft) } })),
                empty: "No trigger runs on this table.",
            };
        case "policies":
            return {
                columns: [col("name", "Name", 330), col("command", "Command", 96), col("roles", "To", 130), col("using", "Using", 330), col("check", "With check", 220)],
                rows: table.policies.map((policy) => ({
                    id: `policy:${policy.name}`,
                    cells: { name: text(policy.name), command: code(policy.command, g.soft), roles: code(policy.roles.join(", "), g.soft), using: code(policy.using ?? "", g.soft), check: code(policy.check ?? "", g.soft) },
                })),
                empty: table.rls ? "No policy, so only the service key reads it." : "",
                lead: table.kind === "table" ? (
                    <div className="flex min-h-10 shrink-0 items-center gap-2.5 px-3.5 text-[12.5px]" style={{ color: table.rls ? g.soft : g.text, background: table.rls ? undefined : attention.soft, boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                        <Dot color={table.rls ? g.green : attention.color} />
                        {table.rls ? "Row level security on: a row shows only when a policy lets it." : "Row level security off: anyone with the project's anon key can read and change every row through the API."}
                    </div>
                ) : undefined,
            };
        case "size": {
            const share = (bytes: number) => (model.sizes.total ? bytes / model.sizes.total : 0);
            const bar = (bytes: number) => (
                <span className="flex items-center gap-2.5">
                    <span className="block h-[5px] w-[140px] overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.07)" }}>
                        <span className="block h-full rounded-full" style={{ width: `${share(bytes) * 100}%`, background: g.soft, opacity: 0.75 }} />
                    </span>
                    <span className="w-10 text-right tabular-nums" style={{ color: g.mute }}>
                        {Math.round(share(bytes) * 100)}%
                    </span>
                </span>
            );
            return {
                columns: [col("part", "Part", 300), col("bytes", "Size", 96, "right"), col("share", "Share of the whole", 220)],
                rows: [
                    { id: "size:table", cells: { part: text("Table and TOAST"), bytes: <span className="tabular-nums">{fmt.bytes(model.sizes.table)}</span>, share: bar(model.sizes.table) } },
                    ...model.sizes.indexes.map(({ index, bytes }) => ({ id: `size:${index.name}`, cells: { part: code(index.name, g.soft), bytes: <span className="tabular-nums">{fmt.bytes(bytes)}</span>, share: bar(bytes) } })),
                ],
                empty: "",
                lead: (
                    <div className="flex min-h-10 shrink-0 items-center gap-2 px-3.5 text-[12.5px]" style={{ color: g.soft, boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                        <span className="font-medium tabular-nums" style={{ color: g.text }}>
                            {fmt.bytes(model.sizes.total)}
                        </span>
                        on disk, on {model.where === "production" ? "Production" : "Local"}
                    </div>
                ),
            };
        }
        case "code":
            return {
                columns: [col("file", "File", 260), col("folder", "Folder", 420)],
                rows: table.usedIn.map((path) => {
                    const slash = path.lastIndexOf("/");
                    return { id: `code:${path}`, cells: { file: text(path.slice(slash + 1)), folder: text(path.slice(0, slash), g.mute) } };
                }),
                empty: "No file of the repository names this table.",
            };
        default:
            return null;
    }
}

/** The table a key row opens with Return. */
function followOf(model: Model, id: string): { table: string; pointer: string } | null {
    if (id.startsWith("fk:")) {
        const key = model.out.find((item) => `fk:${item.column}` === id);
        return key && L.tableByName.has(key.table) ? { table: key.table, pointer: `col:${key.target}` } : null;
    }
    if (id.startsWith("in:")) {
        const key = model.in.find((item) => `in:${item.table}.${item.column}` === id);
        return key ? { table: key.table, pointer: `fk:${key.column}` } : null;
    }
    return null;
}

// The inspector ----------------------------------------------------------------------------------------------------------

function Head({ kind, name, aside }: { kind: string; name: React.ReactNode; aside?: React.ReactNode }) {
    return (
        <div className="mb-4">
            <p className="text-[12px]" style={{ color: g.mute }}>
                {kind}
            </p>
            <div className="mt-0.5 flex items-center gap-2">
                <h3 className={`${mono} min-w-0 break-words text-[14px] font-medium`} style={{ color: g.text }}>
                    {name}
                </h3>
                {aside}
            </div>
        </div>
    );
}

function Rows({ rows }: { rows: [string, React.ReactNode][] }) {
    return (
        <dl className="grid gap-x-4 gap-y-1.5 text-[12.5px]" style={{ gridTemplateColumns: "92px minmax(0,1fr)" }}>
            {rows.map(([label, value]) => (
                <div key={label} className="contents">
                    <dt style={{ color: g.mute }}>{label}</dt>
                    <dd className="min-w-0 break-words" style={{ color: g.text }}>
                        {value}
                    </dd>
                </div>
            ))}
        </dl>
    );
}

function Block({ title, children }: { title: string; children: React.ReactNode }) {
    return (
        <section className="mt-5">
            <h4 className="mb-1.5 text-[12.5px] font-medium" style={{ color: g.soft }}>
                {title}
            </h4>
            {children}
        </section>
    );
}

function Inspector({ page, model, id }: { page: StructurePage; model: Model; id: string }) {
    const { table } = model;
    const [head, ...restParts] = id.split(":");
    const rest = restParts.join(":");
    if (head === "col") {
        const entry = model.columns.find((item) => item.column.name === rest);
        if (!entry)
            return (
                <>
                    <Head kind="Column, from the migration" name={rest} aside={<Badge tone="blue">Not applied yet</Badge>} />
                    <Rows rows={[["Type", <TypeText key="t" page={page} type={L.migration.column.type} />], ["Can be NULL", "No"], ["Default", <DefaultText key="d" value={L.migration.column.default} />], ["Comment", L.migration.column.comment ?? ""]]} />
                    <p className="mt-4 text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                        <Ident tone={g.soft}>{L.migration.fileName}</Ident> adds it, on {L.migration.branch}. It lands in this database when <Ident>{L.migration.command}</Ident> runs in a terminal of the workspace.
                    </p>
                </>
            );
        const { column, touches } = entry;
        const said: React.ReactNode[] = [];
        if (touches.primary) said.push(<p key="pk">{table.primaryKey && table.primaryKey.length > 1 ? `Part of the primary key, with ${table.primaryKey.filter((name) => name !== column.name).join(", ")}.` : "The primary key."}</p>);
        if (touches.out)
            said.push(
                <p key="out">
                    Points to <TableLink page={page} table={touches.out.table} column={touches.out.target} />. {L.outWords[touches.out.onDelete]}.
                </p>,
            );
        for (const key of touches.in)
            said.push(
                <p key={`in:${key.table}`}>
                    <TableLink page={page} table={key.table} column={key.column} pointer={`fk:${key.column}`} /> points here. {L.inWords[key.onDelete]}.
                </p>,
            );
        for (const index of touches.indexes)
            said.push(
                <p key={index.name}>
                    In the index <Ident>{index.name}</Ident>, used {L.usedWords(index.scans)}.
                </p>,
            );
        for (const check of touches.checks)
            said.push(
                <p key={check.name}>
                    Checked: <Ident tone={g.soft}>{check.expression}</Ident>
                </p>,
            );
        for (const policy of touches.policies)
            said.push(
                <p key={policy.name}>
                    Named by the policy &ldquo;{policy.name}&rdquo;.
                </p>,
            );
        return (
            <>
                <Head kind="Column" name={column.name} />
                <Rows rows={[["Type", <TypeText key="t" page={page} type={column.type} />], ["Can be NULL", column.nullable ? "Yes" : "No"], ["Default", column.default ? <DefaultText key="d" value={column.default} /> : <span style={{ color: g.mute }}>None</span>], ["Comment", column.comment ?? <span style={{ color: g.mute }}>None</span>]]} />
                <Block title="What touches it">
                    {said.length ? (
                        <div className="space-y-1.5 text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                            {said}
                        </div>
                    ) : (
                        <p className="text-[12.5px]" style={{ color: g.mute }}>
                            No key, index, check or policy names it.
                        </p>
                    )}
                </Block>
                {touches.common.length ? (
                    <Block title="Most common values">
                        <ul className="space-y-1">
                            {touches.common.map((item) => (
                                <li key={item.value} className="flex items-center gap-2.5 text-[12.5px]">
                                    <Ident className="w-[45%] truncate">{item.value}</Ident>
                                    <span className="block h-[5px] flex-1 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.07)" }}>
                                        <span className="block h-full rounded-full" style={{ width: `${item.share * 100}%`, background: g.soft, opacity: 0.75 }} />
                                    </span>
                                    <span className="w-9 text-right tabular-nums" style={{ color: g.mute }}>
                                        {Math.round(item.share * 100)}%
                                    </span>
                                </li>
                            ))}
                        </ul>
                        <p className="mt-1.5 text-[12px]" style={{ color: g.mute }}>
                            From Postgres&apos;s statistics, no scan.
                        </p>
                    </Block>
                ) : null}
            </>
        );
    }
    if (head === "pk" && table.primaryKey) {
        const index = table.indexes.find((item) => item.name === `${table.name}_pkey`);
        return (
            <>
                <Head kind="Primary key" name={`${table.name}_pkey`} />
                <Rows rows={[["Columns", <Ident key="c">{table.primaryKey.join(", ")}</Ident>], ["Index", index ? <Ident key="i" tone={g.soft}>{index.name}</Ident> : "None"], ["Used", index ? L.usedWords(index.scans) : "Never"]]} />
                <p className="mt-4 text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                    Postgres keeps it unique and never NULL, so an edit in the grid points at one row for sure.
                </p>
            </>
        );
    }
    if (head === "fk" || head === "in") {
        const out = head === "fk" ? model.out.find((item) => item.column === rest) : null;
        const inbound = head === "in" ? model.in.find((item) => `${item.table}.${item.column}` === rest) : null;
        const follow = followOf(model, id);
        if (out)
            return (
                <>
                    <Head kind="Foreign key, out" name={`${table.name}_${out.column}_fkey`} />
                    <Rows rows={[["Column", <Ident key="c">{out.column}</Ident>], ["Points to", <TableLink key="p" page={page} table={out.table} column={out.target} />], ["On delete", deleteWord[out.onDelete]]]} />
                    <p className="mt-4 text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                        {L.outWords[out.onDelete]}.
                    </p>
                    {follow ? (
                        <Button size="sm" className="mt-4" onClick={() => page.openTable(follow.table, follow.pointer)}>
                            Open {out.table}
                        </Button>
                    ) : null}
                </>
            );
        if (inbound)
            return (
                <>
                    <Head kind="Foreign key, in" name={`${inbound.table}_${inbound.column}_fkey`} />
                    <Rows rows={[["From", <TableLink key="f" page={page} table={inbound.table} column={inbound.column} pointer={`fk:${inbound.column}`} />], ["To", <Ident key="t">{inbound.target}</Ident>], ["On delete", deleteWord[inbound.onDelete]]]} />
                    <p className="mt-4 text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                        {L.inWords[inbound.onDelete]}.
                    </p>
                    <Button size="sm" className="mt-4" onClick={() => page.openTable(inbound.table, `fk:${inbound.column}`)}>
                        Open {inbound.table}
                    </Button>
                </>
            );
    }
    if (head === "index" || (head === "size" && rest !== "table")) {
        const entry = model.sizes.indexes.find((item) => item.index.name === rest);
        if (!entry) return null;
        const { index, bytes } = entry;
        const vector = model.vector?.index.name === index.name ? model.vector : null;
        return (
            <>
                <Head kind="Index" name={index.name} />
                <Rows rows={[["Method", L.methodName[index.method]], ["Unique", index.unique ? "Yes" : "No"], ["Size", fmt.bytes(bytes)], ["Used", <span key="u" style={{ color: index.scans === 0 ? attention.color : g.text }}>{index.scans === 0 ? "Never, since the server started" : L.usedWords(index.scans)}</span>]]} />
                {index.scans === 0 ? (
                    <p className="mt-4 text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                        It takes {fmt.bytes(bytes)} and every write still updates it. If no query needs it, the agent can drop it in a migration.
                    </p>
                ) : null}
                {vector ? (
                    <Block title="Vector search">
                        <Rows rows={[["Distance", vector.distance], ["Numbers", fmt.int(vector.dimensions)], ...vector.params.map((param): [string, React.ReactNode] => [param.name, param.value]), ["With a vector", `${fmt.int(vector.withVector)} of ${fmt.int(vector.rows)} rows`]]} />
                        <p className="mt-2.5 text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                            A query uses it when it orders by <Ident>{`${vector.column} ${vector.operator} $1`}</Ident>.
                        </p>
                    </Block>
                ) : null}
                <Block title="Definition">
                    <div className="rounded-[9px] px-2.5 py-2" style={{ background: "rgba(10,10,9,0.25)" }}>
                        <Statement code={`${index.definition};`} numbers={false} wrap />
                    </div>
                </Block>
            </>
        );
    }
    if (head === "check") {
        const check = table.checks.find((item) => item.name === rest);
        if (!check) return null;
        return (
            <>
                <Head kind="Check" name={check.name} />
                <div className="rounded-[9px] px-2.5 py-2" style={{ background: "rgba(10,10,9,0.25)" }}>
                    <Statement code={check.expression} numbers={false} wrap />
                </div>
                <p className="mt-4 text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                    Postgres refuses a row for which this is false.
                </p>
            </>
        );
    }
    if (head === "trigger") {
        const trigger = table.triggers.find((item) => item.name === rest);
        if (!trigger) return null;
        const name = trigger.function.replace(/\(.*$/, "");
        return (
            <>
                <Head kind="Trigger" name={trigger.name} />
                <Rows rows={[["When", L.triggerWhen(trigger)], ["Runs", <button key="r" type="button" onClick={() => page.open({ kind: "function", name })} className={`${mono} text-[0.94em] underline decoration-white/20 underline-offset-[3px] hover:decoration-white/60`}>{trigger.function}</button>]]} />
                <p className="mt-4 text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                    {L.functionDoc(trigger.function)}
                </p>
            </>
        );
    }
    if (head === "policy") {
        const policy = table.policies.find((item) => item.name === rest);
        if (!policy) return null;
        const sentence = L.policySentence(policy);
        return (
            <>
                <Head kind="Policy" name={<span className="font-system">{policy.name}</span>} />
                {sentence ? (
                    <p className="text-[13px] leading-[1.6]" style={{ color: g.soft }}>
                        <PhraseText phrase={sentence} page={page} />
                    </p>
                ) : null}
                <Block title="As SQL">
                    <PolicySql policy={policy} />
                </Block>
            </>
        );
    }
    if (head === "size") {
        return (
            <>
                <Head kind="Size on disk" name={<span className="font-system">Table and TOAST</span>} />
                <Rows rows={[["Size", fmt.bytes(model.sizes.table)], ["Indexes", fmt.bytes(model.sizes.indexBytes)], ["Whole", fmt.bytes(model.sizes.total)]]} />
                <p className="mt-4 text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                    The rows themselves, with the long values Postgres keeps aside in TOAST.
                </p>
            </>
        );
    }
    if (head === "code") {
        const others = model.table.usedIn.length;
        return (
            <>
                <Head kind="In the code" name={rest.slice(rest.lastIndexOf("/") + 1)} />
                <p className="break-words text-[12.5px] leading-[1.6]" style={{ color: g.mute }}>
                    {rest}
                </p>
                <p className="mt-4 text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                    One of {L.plural(others, "file", "files")} of the repository that name <Ident>{table.name}</Ident>. Completion ranks the table higher because of them.
                </p>
            </>
        );
    }
    return null;
}
