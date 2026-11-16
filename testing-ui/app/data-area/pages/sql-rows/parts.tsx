"use client";

// The chrome the five variants share: the connection and its tag, the tree of schemas, the title with its count,
// the four views of a table, the filter bar and its SQL switch, the review of the edits with the exact SQL,
// Export, Production's switch, and the CREATE statement. Variants choose where each one sits.

import { motion, useReducedMotion } from "framer-motion";
import { ChevronDown, ChevronRight, Download, Eye, Hash, Layers, Lock, Plus, Search, Table2, Tags, Variable, X, type LucideIcon } from "lucide-react";
import { Fragment, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { connections, createStatement, pendingMigration, pgEnums, pgFunctions, pgOtherSchemas, pgSequences, pgSystemSchemas, type Connection } from "../../data";
import { Button, Field, hues, IconButton, Kbd, Menu, MenuItem, MenuLabel, Segmented, Sheet, Source, Switch, TagMark, Working, ease, floatShadow, fmt, g, mono, say, stroke, useDismiss } from "../../kit";
import { authUsers, needsValue, openable, operators, tableId, transactionSql, type Condition, type Operator } from "./logic";
import { useRows } from "./model";

/** The width of a box, live: the variants fold their side parts when the dock makes them narrow. */
export function useBoxWidth<T extends HTMLElement>(): [React.RefObject<T | null>, number] {
    const ref = useRef<T>(null);
    const [width, setWidth] = useState(1400);
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const update = () => setWidth(element.clientWidth);
        update();
        const observer = new ResizeObserver(update);
        observer.observe(element);
        return () => observer.disconnect();
    }, []);
    return [ref, width];
}

/** A floating panel under a button, taller than a menu: the table switcher. */
export function Popover({ anchor, onClose, children, width = 320, height = 520 }: { anchor: DOMRect; onClose: () => void; children: React.ReactNode; width?: number; height?: number }) {
    const ref = useDismiss<HTMLDivElement>(true, onClose);
    const reduced = useReducedMotion();
    const left = Math.max(8, Math.min(anchor.left, window.innerWidth - width - 8));
    const top = anchor.bottom + 6;
    return createPortal(
        <motion.div
            ref={ref}
            role="dialog"
            aria-label="Tables"
            initial={reduced ? false : { opacity: 0, y: -4 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.14, ease }}
            className="fixed z-[200] flex flex-col overflow-hidden rounded-[14px]"
            style={{ left, top, width, maxHeight: Math.min(height, window.innerHeight - top - 12), background: g.menu, boxShadow: floatShadow }}
        >
            {children}
        </motion.div>,
        document.body,
    );
}

// The connection ------------------------------------------------------------------------------------------------------

const stateWord: Record<Connection["state"]["kind"], string> = { connected: "", "not-running": "Not running", "needs-password": "Needs a password", failed: "Failed" };

/** The connection with its tag and where it came from; a menu switches to another one of the project (12.2). */
export function ConnectionPicker({ compact = false }: { compact?: boolean }) {
    const m = useRows();
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const close = useCallback(() => setAnchor(null), []);
    const list = connections.filter((item) => item.kind === "postgres");
    const conn = m.conn;
    if (!conn) return null;
    return (
        <>
            <button
                type="button"
                aria-haspopup="menu"
                aria-expanded={anchor !== null}
                aria-label={`Connection ${conn.name}, ${conn.tag}. Switch connection`}
                onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())}
                className={`group flex min-w-0 max-w-full flex-col items-start rounded-[10px] text-left transition-colors duration-150 hover:bg-[var(--tint)] aria-expanded:bg-[var(--tint)] ${compact ? "px-2 py-1" : "w-full px-2.5 py-2"}`}
            >
                <span className="flex w-full min-w-0 items-center gap-2">
                    <span className="truncate text-[13.5px] font-semibold" style={{ color: g.text }}>
                        {conn.name}
                    </span>
                    <TagMark tag={conn.tag} size="sm" />
                    <ChevronDown size={13} strokeWidth={stroke} className="ml-auto shrink-0" style={{ color: g.mute }} aria-hidden />
                </span>
                {compact ? null : <Source connection={conn} className="mt-0.5 block max-w-full truncate" />}
            </button>
            {anchor ? (
                <Menu anchor={anchor} onClose={close} width={300}>
                    <MenuLabel>Postgres in this workspace</MenuLabel>
                    {list.map((item) => (
                        <MenuItem
                            key={item.id}
                            selected={item.id === m.connection}
                            onClick={() => {
                                close();
                                m.setConnection(item.id);
                            }}
                            hint={item.state.kind === "connected" ? <TagMark tag={item.tag} size="sm" /> : stateWord[item.state.kind]}
                        >
                            <span className="flex flex-col py-0.5">
                                <span>{item.name}</span>
                                <span className={`${mono} truncate text-[11.5px]`} style={{ color: g.mute }}>
                                    {item.source.file}
                                </span>
                            </span>
                        </MenuItem>
                    ))}
                </Menu>
            ) : null}
        </>
    );
}

// The tree of schemas (12.2, the sidebar) -------------------------------------------------------------------------------

// Long names dissolve at their end, as in v11: no row of three dots.
const fadeEnd = "linear-gradient(to right, #000 calc(100% - 20px), transparent)";

function TreeRow({ icon: Icon, label, aside, selected, onClick, depth = 0, dense, locked, title, open, pending = false }: { icon: LucideIcon; label: string; aside?: React.ReactNode; selected?: boolean; onClick?: () => void; depth?: number; dense: boolean; locked?: string | null; title?: string; open?: boolean; pending?: boolean }) {
    const body = (
        <>
            <Icon size={14} strokeWidth={stroke} className="shrink-0" style={{ color: selected ? g.soft : g.mute }} aria-hidden />
            <span className="min-w-0 flex-1 overflow-hidden whitespace-nowrap" style={{ color: selected ? g.text : g.soft, fontWeight: selected ? 500 : 400, maskImage: fadeEnd, WebkitMaskImage: fadeEnd }}>
                {label}
            </span>
            {locked ? <Lock size={11} strokeWidth={1.8} className="shrink-0" style={{ color: g.mute }} aria-label={locked} /> : null}
            {pending ? <span className="size-[6px] shrink-0 rounded-full" style={{ background: hues[0] }} aria-label="A migration of this workspace is not applied yet" /> : null}
            {aside !== undefined ? (
                <span className="shrink-0 pl-1 text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {aside}
                </span>
            ) : null}
        </>
    );
    const className = `flex w-full items-center gap-2 rounded-[8px] pr-2 text-left text-[13px] ${dense ? "h-[26px]" : "h-[30px]"}`;
    const style = { paddingLeft: 8 + depth * 14 };
    if (!onClick)
        return (
            <div className={className} style={style} title={title}>
                {body}
            </div>
        );
    return (
        <button type="button" onClick={onClick} title={title ?? locked ?? undefined} aria-current={selected ? "true" : undefined} aria-expanded={open} className={`${className} transition-colors duration-150 ${selected ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`} style={style}>
            {body}
        </button>
    );
}

function Group({ label, count, open, onToggle, dense, depth = 0, children }: { label: string; count: number; open: boolean; onToggle: () => void; dense: boolean; depth?: number; children: React.ReactNode }) {
    return (
        <div>
            <button type="button" onClick={onToggle} aria-expanded={open} className={`group flex w-full items-center gap-1.5 rounded-[8px] pr-2 text-left text-[12.5px] transition-colors duration-150 hover:text-[var(--text)] ${dense ? "h-[26px]" : "h-7"}`} style={{ paddingLeft: 8 + depth * 14, color: g.mute }}>
                <ChevronRight size={12} strokeWidth={1.8} className={`shrink-0 transition-transform duration-150 ${open ? "rotate-90" : ""}`} aria-hidden />
                {label}
                <span className="tabular-nums" style={{ color: g.faint }}>
                    {count}
                </span>
            </button>
            {open ? children : null}
        </div>
    );
}

/**
 * The schemas, open on `public`: tables with Postgres's estimate, views, materialized views, enums, functions and
 * sequences; the other schemas folded; the system ones behind a switch. A field filters by name.
 */
export function SchemaTree({ dense = false, onPicked, autoFocus = false, opened = [] }: { dense?: boolean; onPicked?: () => void; autoFocus?: boolean; opened?: string[] }) {
    const m = useRows();
    const [query, setQuery] = useState("");
    const [open, setOpen] = useState<Set<string>>(() => new Set(["public", "public.tables", "public.views", ...opened]));
    const [system, setSystem] = useState(false);
    const toggle = (id: string) =>
        setOpen((set) => {
            const next = new Set(set);
            if (next.has(id)) next.delete(id);
            else next.add(id);
            return next;
        });
    const q = query.trim().toLowerCase();
    const hit = (name: string) => !q || name.toLowerCase().includes(q);
    const isOpen = (id: string) => (q ? true : open.has(id));
    const side = m.side;
    const publicTables = openable.filter((table) => table.schema === "public");
    const tables = publicTables.filter((table) => table.kind === "table" && hit(table.name));
    const views = publicTables.filter((table) => table.kind !== "table" && hit(table.name));
    const enums = pgEnums.filter((item) => hit(item.name));
    const functions = pgFunctions.filter((item) => hit(item.name));
    const sequences = pgSequences.filter((item) => hit(item.name));
    const pick = (id: string) => {
        m.openTable(id);
        onPicked?.();
    };
    const tableRow = (table: (typeof openable)[number], depth: number) => (
        <TreeRow
            key={tableId(table)}
            icon={table.kind === "view" ? Eye : table.kind === "materialized view" ? Layers : Table2}
            label={table.name}
            aside={fmt.compact(table.estimate[side])}
            selected={m.tableKey === tableId(table)}
            onClick={() => pick(tableId(table))}
            depth={depth}
            dense={dense}
            locked={!table.primaryKey && table.kind === "table" ? "No primary key: read only" : null}
            pending={table.schema === "public" && table.name === pendingMigration.table}
            title={table.name === pendingMigration.table ? "The migration of this workspace is not applied yet" : undefined}
        />
    );
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="px-2 pb-2">
                <Field icon={Search} value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Filter by name…" aria-label="Filter tables by name" name="table-filter" autoComplete="off" autoFocus={autoFocus} className={dense ? "h-7" : ""} />
            </div>
            <nav aria-label="Schemas" className="min-h-0 flex-1 overflow-y-auto overscroll-contain px-2 pb-3 [scrollbar-width:thin]">
                <Group label="public" count={publicTables.length} open={isOpen("public")} onToggle={() => toggle("public")} dense={dense}>
                    {tables.map((table) => tableRow(table, 1))}
                    {views.length ? (
                        <Group label="Views" count={views.length} open={isOpen("public.views")} onToggle={() => toggle("public.views")} dense={dense} depth={1}>
                            {views.map((table) => tableRow(table, 2))}
                        </Group>
                    ) : null}
                    {enums.length ? (
                        <Group label="Enums" count={enums.length} open={isOpen("public.enums")} onToggle={() => toggle("public.enums")} dense={dense} depth={1}>
                            {enums.map((item) => (
                                <Fragment key={item.name}>
                                    <TreeRow icon={Tags} label={item.name} aside={item.labels.length} onClick={() => toggle(`enum.${item.name}`)} open={open.has(`enum.${item.name}`)} depth={2} dense={dense} title={item.labels.join(", ")} />
                                    {open.has(`enum.${item.name}`) ? (
                                        <div className="flex flex-wrap gap-1 pb-1.5 pr-2 pt-0.5" style={{ paddingLeft: 8 + 3 * 14 }}>
                                            {item.labels.map((label) => (
                                                <span key={label} className={`${mono} rounded-[5px] px-1.5 text-[11.5px] leading-[18px]`} style={{ background: g.tint, color: g.soft }}>
                                                    {label}
                                                </span>
                                            ))}
                                        </div>
                                    ) : null}
                                </Fragment>
                            ))}
                        </Group>
                    ) : null}
                    {functions.length ? (
                        <Group label="Functions" count={functions.length} open={isOpen("public.functions")} onToggle={() => toggle("public.functions")} dense={dense} depth={1}>
                            {functions.map((item) => (
                                <Fragment key={item.name}>
                                    <TreeRow icon={Variable} label={item.name} onClick={() => toggle(`fn.${item.name}`)} open={open.has(`fn.${item.name}`)} depth={2} dense={dense} title={`${item.name}(${item.args}) returns ${item.returns}`} />
                                    {open.has(`fn.${item.name}`) ? (
                                        <div className="pb-2 pr-2 pt-0.5 text-[12px] leading-[1.5]" style={{ paddingLeft: 8 + 3 * 14, color: g.mute }}>
                                            <p className={`${mono} break-words text-[11.5px]`} style={{ color: g.soft }}>
                                                ({item.args || ""}) returns {item.returns}
                                            </p>
                                            <p className="mt-0.5">{item.doc}</p>
                                        </div>
                                    ) : null}
                                </Fragment>
                            ))}
                        </Group>
                    ) : null}
                    {sequences.length ? (
                        <Group label="Sequences" count={sequences.length} open={isOpen("public.sequences")} onToggle={() => toggle("public.sequences")} dense={dense} depth={1}>
                            {sequences.map((item) => (
                                <TreeRow key={item.name} icon={Hash} label={item.name} aside={`at ${fmt.int(item.last)}`} depth={2} dense={dense} />
                            ))}
                        </Group>
                    ) : null}
                </Group>
                {pgOtherSchemas.map((schema) => {
                    const listed = schema.tables.filter(([name]) => hit(name));
                    if (q && !listed.length) return null;
                    return (
                        <div key={schema.name} className="mt-0.5">
                            <Group label={schema.name} count={schema.tables.length} open={isOpen(schema.name)} onToggle={() => toggle(schema.name)} dense={dense}>
                                {listed.map(([name, rows]) =>
                                    schema.name === "auth" && name === "users" ? (
                                        tableRow(authUsers, 1)
                                    ) : (
                                        <TreeRow key={name} icon={Table2} label={name} aside={fmt.compact(side === "production" ? rows * 10 : rows)} depth={1} dense={dense} title={`Supabase manages ${schema.name}.${name}. Read it in the console.`} />
                                    ),
                                )}
                                {schema.name !== "auth" || listed.length > 1 ? (
                                    <p className="pb-1.5 pr-2 pt-1 text-[12px] leading-[1.45]" style={{ paddingLeft: 8 + 14, color: g.mute }}>
                                        {schema.tables.length ? "Supabase manages this schema. " : "Where the extensions keep their objects. "}
                                        <button type="button" onClick={() => m.nav.open("sql-console")} className="underline decoration-[rgba(255,255,255,0.25)] underline-offset-2 hover:text-[var(--text)]">
                                            Read it in the console
                                        </button>
                                    </p>
                                ) : null}
                            </Group>
                        </div>
                    );
                })}
                {system
                    ? pgSystemSchemas.map((name) => (
                          <div key={name} className="mt-0.5">
                              <Group label={name} count={0} open={open.has(name)} onToggle={() => toggle(name)} dense={dense}>
                                  <p className="pb-1.5 pr-2 pt-1 text-[12px] leading-[1.45]" style={{ paddingLeft: 8 + 14, color: g.mute }}>
                                      Postgres&apos;s own catalog, read only.{" "}
                                      <button type="button" onClick={() => m.nav.open("sql-console")} className="underline decoration-[rgba(255,255,255,0.25)] underline-offset-2 hover:text-[var(--text)]">
                                          Query it in the console
                                      </button>
                                  </p>
                              </Group>
                          </div>
                      ))
                    : null}
            </nav>
            <label className="flex h-9 shrink-0 cursor-pointer items-center gap-2.5 px-4 text-[12.5px]" style={{ color: g.mute, boxShadow: `inset 0 1px 0 ${g.line}` }}>
                <Switch on={system} onChange={setSystem} label="Show system schemas" />
                Show system schemas
            </label>
        </div>
    );
}

/** The table switcher of the variants without a tree: the same tree, in a panel under the table's name. */
export function TableSwitcher({ initialOpen = false, size = "md" }: { initialOpen?: boolean; size?: "md" | "lg" }) {
    const m = useRows();
    const button = useRef<HTMLButtonElement>(null);
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const close = useCallback(() => setAnchor(null), []);
    useEffect(() => {
        if (initialOpen && button.current) setAnchor(button.current.getBoundingClientRect());
    }, [initialOpen]);
    return (
        <>
            <button
                ref={button}
                type="button"
                aria-haspopup="dialog"
                aria-expanded={anchor !== null}
                aria-label={`Table ${m.table.name}. Switch table`}
                onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())}
                className="flex min-w-0 items-center gap-1.5 rounded-[8px] px-1.5 py-0.5 transition-colors duration-150 hover:bg-[var(--tint)] aria-expanded:bg-[var(--tint)]"
            >
                <span className={`truncate font-semibold tracking-[-0.01em] ${size === "lg" ? "text-[15px]" : "text-[14px]"}`} style={{ color: g.text }}>
                    {m.table.name}
                </span>
                <ChevronDown size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
            </button>
            {anchor ? (
                <Popover anchor={anchor} onClose={close} width={320}>
                    <div className="px-1 pb-1 pt-2.5">
                        <ConnectionPicker />
                    </div>
                    <SchemaTree onPicked={close} autoFocus />
                </Popover>
            ) : null}
        </>
    );
}

// The title, the count, the views ----------------------------------------------------------------------------------------

/** The kind and the read-only mark of a table, beside its name. */
export function TableMarks() {
    const m = useRows();
    return (
        <>
            {m.table.kind !== "table" ? <span className="shrink-0 rounded-[6px] px-1.5 text-[11.5px] leading-5" style={{ background: g.tint, color: g.soft }}>{m.table.kind === "view" ? "View" : "Materialized view"}</span> : null}
            {m.tableReason ? (
                <span title={m.tableReason} className="inline-flex shrink-0 items-center gap-1 rounded-[6px] px-1.5 text-[11.5px] leading-5" style={{ background: "rgba(242,166,90,0.12)", color: g.apricot }}>
                    <Lock size={11} strokeWidth={1.8} aria-hidden />
                    Read only
                </span>
            ) : null}
        </>
    );
}

/** "About 240 rows" from Postgres's estimate, and Count, which runs the exact count only when asked (12.2). */
export function RowCount({ className = "" }: { className?: string }) {
    const m = useRows();
    const shown = m.entries.length - m.edits.added.length;
    let text: string;
    if (typeof m.exact === "number") text = m.filtered ? `${fmt.int(m.exact)} ${m.exact === 1 ? "row matches" : "rows match"}` : `${fmt.int(m.exact)} rows`;
    else if (m.filtered) text = m.more ? `More than ${fmt.int(shown)} match` : `${fmt.int(shown)} ${shown === 1 ? "row matches" : "rows match"}`;
    else text = `About ${fmt.int(m.table.estimate[m.side])} rows`;
    return (
        <span className={`inline-flex min-w-0 items-center gap-2 text-[12.5px] ${className}`} style={{ color: g.mute }}>
            <span className="truncate tabular-nums" title={m.exact === null && !m.filtered ? "Postgres's estimate, from the last ANALYZE" : undefined}>
                {text}
            </span>
            {m.exact === "counting" ? (
                <span className="inline-flex items-center gap-1.5">
                    <Working label="Counting" />
                    Counting…
                </span>
            ) : typeof m.exact === "number" || (m.filtered && !m.more) ? null : (
                <button type="button" onClick={m.count} title="Runs count(*): exact, and slow on a big table" className="rounded-md px-1.5 py-0.5 text-[12.5px] text-[var(--soft)] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]">
                    Count
                </button>
            )}
        </span>
    );
}

/** Rows, Structure, SQL, Console: the four views of a table (12.2). Structure and Console open their own tab. */
export function ViewTabs({ size = "sm" }: { size?: "sm" | "md" }) {
    const m = useRows();
    return (
        <Segmented
            size={size}
            label="View"
            value={m.view}
            onChange={(id: "rows" | "sql" | "structure" | "console") => {
                if (id === "structure") m.nav.open("sql-structure");
                else if (id === "console") m.nav.open("sql-console");
                else m.setView(id);
            }}
            options={[
                { id: "rows", label: "Rows" },
                { id: "structure", label: "Structure" },
                { id: "sql", label: "SQL" },
                { id: "console", label: "Console" },
            ]}
        />
    );
}

/** The SQL view: the CREATE statement of the table, to copy (12.2). */
export function CreateView() {
    const m = useRows();
    const code = useMemo(() => createStatement(m.table), [m.table]);
    return (
        <div className="h-full overflow-auto px-5 py-4 [scrollbar-width:thin]">
            <div className="mx-auto max-w-[920px]">
                <p className="mb-3 text-[12.5px]" style={{ color: g.mute }}>
                    The statement that makes {tableId(m.table)}, as pg_dump writes it.
                </p>
                <div className="rounded-[10px]" style={{ background: "rgba(255,255,255,0.035)" }}>
                    <SqlText code={code} className="px-4 py-3.5" />
                </div>
                <div className="mt-3">
                    <Button
                        size="sm"
                        onClick={() => {
                            void navigator.clipboard?.writeText(code).catch((error: unknown) => console.warn("Copy failed", error));
                            say("Copied the CREATE statement");
                        }}
                    >
                        Copy
                    </Button>
                </div>
            </div>
        </div>
    );
}

/** "The migration of this workspace is not applied yet" (12.4), next to the table it touches. Applying it stays the project's command. */
export function MigrationLine({ className = "" }: { className?: string }) {
    const m = useRows();
    if (m.table.schema !== "public" || m.table.name !== pendingMigration.table || m.production) return null;
    const file = pendingMigration.file.slice(pendingMigration.file.lastIndexOf("/") + 1);
    const column = /ADD COLUMN (\w+)/.exec(pendingMigration.sql)?.[1] ?? "";
    return (
        <div className={`flex min-h-9 items-center gap-2.5 rounded-[10px] px-3 py-1.5 text-[12.5px] ${className}`} style={{ background: "rgba(143,184,232,0.1)" }}>
            <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: hues[0] }} />
            <p className="min-w-0 flex-1 truncate" style={{ color: g.text }} title={`${pendingMigration.file} adds the column ${column}`}>
                The migration of this workspace is not applied yet
                <span style={{ color: g.soft }}>
                    : <span className={mono}>{file}</span> adds the column <span className={mono}>{column}</span>
                </span>
            </p>
            <button type="button" onClick={() => m.nav.open("sql-structure")} className="shrink-0 rounded-md px-1.5 py-0.5 font-medium text-[var(--text)] transition-colors duration-150 hover:bg-white/[0.08]">
                Show it
            </button>
        </div>
    );
}

/** The panel of the row before a row is chosen: it stays in place, so a click never moves the grid. */
export function NoRow({ className = "" }: { className?: string }) {
    return (
        <div className={`px-6 text-center ${className}`}>
            <p className="text-[13.5px] font-medium" style={{ color: g.text }}>
                Select a row
            </p>
            <p className="mx-auto mt-1.5 max-w-[32ch] text-[12.5px] leading-[1.55]" style={{ color: g.mute }}>
                Its values show here as a form, with the rows that point to it.
            </p>
        </div>
    );
}

// SQL, set like code -------------------------------------------------------------------------------------------------------

const keywords = new Set(
    "BEGIN COMMIT UPDATE SET WHERE INSERT INTO VALUES DELETE FROM AND OR NOT NULL IS IN ILIKE LIKE DEFAULT CREATE TABLE INDEX UNIQUE ON USING CONSTRAINT PRIMARY KEY FOREIGN REFERENCES CASCADE RESTRICT CHECK COMMENT ALTER ENABLE ROW LEVEL SECURITY POLICY FOR TO WITH TRIGGER BEFORE AFTER EACH EXECUTE FUNCTION VIEW MATERIALIZED AS SELECT JOIN LEFT GROUP BY ORDER OVER PARTITION DATA".split(" "),
);

/** SQL with its words, strings and numbers in Graphite's quiet colors. */
export function SqlText({ code, className = "", wrap = false }: { code: string; className?: string; wrap?: boolean }) {
    const parts = useMemo(() => code.split(/('(?:[^']|'')*'|"[^"]*"|--[^\n]*|\b\d+(?:\.\d+)?\b|\b[A-Za-z_]+\b)/g), [code]);
    return (
        <pre className={`${mono} overflow-x-auto text-[12.5px] leading-[20px] ${wrap ? "whitespace-pre-wrap break-words" : ""} ${className}`} style={{ color: g.soft }}>
            {parts.map((part, index) => {
                if (!part) return null;
                if (part.startsWith("'")) return <span key={index} style={{ color: "#E8B07A" }}>{part}</span>;
                if (part.startsWith("--")) return <span key={index} style={{ color: g.mute }}>{part}</span>;
                if (/^\d/.test(part)) return <span key={index} style={{ color: "#8FB8E8" }}>{part}</span>;
                if (part === "NULL" || part === "true" || part === "false") return <span key={index} style={{ color: "#C9A6E8" }}>{part}</span>;
                if (keywords.has(part)) return <span key={index} style={{ color: g.text }}>{part}</span>;
                return <Fragment key={index}>{part}</Fragment>;
            })}
        </pre>
    );
}

// The filter bar (12.2): rows of column, operator, value; a SQL switch that turns them into a WHERE ----------------

function Picker<T extends string>({ value, options, onPick, label, render, width = 220, className = "" }: { value: T; options: { id: T; label: React.ReactNode; hint?: string }[]; onPick: (id: T) => void; label: string; render: React.ReactNode; width?: number; className?: string }) {
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const close = useCallback(() => setAnchor(null), []);
    return (
        <>
            <button
                type="button"
                aria-label={label}
                aria-haspopup="menu"
                aria-expanded={anchor !== null}
                onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())}
                className={`inline-flex h-8 shrink-0 items-center gap-1.5 rounded-[8px] px-2.5 text-[13px] transition-colors duration-150 hover:bg-white/[0.08] aria-expanded:bg-white/[0.08] ${className}`}
                style={{ background: "rgba(255,255,255,0.05)", color: g.text }}
            >
                {render}
                <ChevronDown size={13} strokeWidth={stroke} className="ml-auto shrink-0" style={{ color: g.mute }} aria-hidden />
            </button>
            {anchor ? (
                <Menu anchor={anchor} onClose={close} width={width}>
                    {options.map((option) => (
                        <MenuItem
                            key={option.id}
                            selected={option.id === value}
                            hint={option.hint}
                            onClick={() => {
                                onPick(option.id);
                                close();
                            }}
                        >
                            {option.label}
                        </MenuItem>
                    ))}
                </Menu>
            ) : null}
        </>
    );
}

function ConditionRow({ condition, index, onChange, onRemove, onApply }: { condition: Condition; index: number; onChange: (patch: Partial<Condition>) => void; onRemove: () => void; onApply: () => void }) {
    const m = useRows();
    const column = m.table.columns.find((item) => item.name === condition.column);
    const opWord = (op: Operator) => (op === "in" ? "in" : op);
    return (
        <div className="flex min-w-0 items-center gap-1.5" data-condition={index}>
            <span className="w-[44px] shrink-0 text-right text-[12.5px]" style={{ color: g.mute }}>
                {index === 0 ? "Where" : "and"}
            </span>
            <Picker
                label="Column"
                value={condition.column}
                onPick={(id) => onChange({ column: id })}
                options={m.table.columns.map((item) => ({ id: item.name, label: <span className={mono}>{item.name}</span>, hint: item.type.replace("timestamp with time zone", "timestamptz") }))}
                render={<span className={`${mono} truncate text-[12.5px]`}>{condition.column}</span>}
                className="w-[168px]"
                width={280}
            />
            <Picker label="Operator" value={condition.op} onPick={(id) => onChange({ op: id })} options={operators.map((op) => ({ id: op, label: opWord(op) }))} render={<span className="truncate">{opWord(condition.op)}</span>} className="w-[118px]" width={180} />
            {needsValue(condition.op) ? (
                <input
                    aria-label="Value"
                    value={condition.value}
                    spellCheck={false}
                    name="filter-value"
                    autoComplete="off"
                    placeholder={condition.op === "in" ? "Paris, Lyon…" : column?.type === "uuid" ? "2c835484-…" : "Value…"}
                    onChange={(event) => onChange({ value: event.target.value })}
                    onKeyDown={(event) => {
                        if (event.key === "Enter") {
                            event.preventDefault();
                            onApply();
                        }
                    }}
                    className={`h-8 min-w-0 flex-1 rounded-[8px] px-2.5 text-[13px] outline-none transition-shadow duration-150 placeholder:text-[var(--mute)] focus:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)] ${column && (column.type === "uuid" || column.type.startsWith("timestamp")) ? `${mono} text-[12.5px]` : ""}`}
                    style={{ background: "rgba(255,255,255,0.05)", color: g.text }}
                />
            ) : (
                <span className="flex-1" />
            )}
            <IconButton label="Remove this condition" icon={X} onClick={onRemove} />
        </div>
    );
}

function SqlEditor({ onEscape }: { onEscape?: () => void }) {
    const m = useRows();
    return (
        <div>
            <textarea
                aria-label="WHERE, written by hand"
                name="where"
                autoComplete="off"
                value={m.sqlText}
                spellCheck={false}
                rows={Math.min(5, Math.max(2, m.sqlText.split("\n").length))}
                onChange={(event) => m.setSqlText(event.target.value)}
                onKeyDown={(event) => {
                    if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
                        event.preventDefault();
                        m.applySql();
                    } else if (event.key === "Escape") onEscape?.();
                }}
                className={`${mono} block w-full resize-none rounded-[9px] px-3 py-2 text-[12.5px] leading-[20px] outline-none transition-shadow duration-150 focus:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)]`}
                style={{ background: "rgba(255,255,255,0.05)", color: g.text, boxShadow: m.sqlError ? `inset 0 0 0 1px rgba(229,133,123,0.6)` : undefined }}
            />
            {m.sqlError ? (
                <p role="alert" className="mt-1.5 text-[12.5px]" style={{ color: g.red }}>
                    {m.sqlError}
                </p>
            ) : null}
        </div>
    );
}

/** The filter bar: a block under the title (calm variants) or one line of chips (the workbench). */
export function FilterBar({ mode = "bar" }: { mode?: "bar" | "chips" }) {
    const m = useRows();
    const update = (id: string, patch: Partial<Condition>) => m.setDraft((rows) => rows.map((row) => (row.id === id ? { ...row, ...patch } : row)));
    const remove = (id: string) => {
        const next = m.draft.filter((row) => row.id !== id);
        m.setDraft(next);
        m.applyFilter(next);
    };
    const apply = () => (m.sqlMode ? m.applySql() : m.applyFilter());
    if (mode === "chips") return <FilterChips />;
    return (
        <div className="space-y-1.5 px-4 pb-3 pt-1" role="search" aria-label="Filter rows">
            {m.sqlMode ? (
                <SqlEditor onEscape={() => m.setFilterOpen(false)} />
            ) : (
                m.draft.map((condition, index) => <ConditionRow key={condition.id} condition={condition} index={index} onChange={(patch) => update(condition.id, patch)} onRemove={() => remove(condition.id)} onApply={apply} />)
            )}
            <div className="flex items-center gap-2 pt-0.5">
                {m.sqlMode ? null : (
                    <Button size="sm" tone="ghost" icon={Plus} onClick={() => m.setDraft((rows) => [...rows, m.newCondition()])} className="ml-[50px]">
                        Add a condition
                    </Button>
                )}
                <label className="ml-auto flex cursor-pointer items-center gap-2 text-[12.5px]" style={{ color: g.soft }}>
                    SQL
                    <Switch on={m.sqlMode} onChange={m.setSqlMode} label="Write the filter as SQL" />
                </label>
                <Button size="sm" tone="ghost" onClick={m.clearFilter}>
                    Clear
                </Button>
                <Button size="sm" tone="primary" onClick={apply}>
                    Apply
                    <span className="ml-0.5 text-[11.5px] opacity-60">{m.sqlMode ? "⌘↩" : "↩"}</span>
                </Button>
            </div>
        </div>
    );
}

/** The workbench's filter: one line, each condition a chip that opens its row; SQL turns the line into a WHERE. */
function FilterChips() {
    const m = useRows();
    const [editingId, setEditingId] = useState<string | null>(null);
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const close = useCallback(() => {
        setAnchor(null);
        setEditingId(null);
    }, []);
    const conditions = m.applied[0] ?? [];
    const editingCondition = m.draft.find((row) => row.id === editingId);
    const label = (condition: Condition) => (needsValue(condition.op) ? `${condition.column} ${condition.op} ${condition.value}` : `${condition.column} ${condition.op}`);
    return (
        <div className="flex min-h-10 items-center gap-1.5 px-3 py-1.5" role="search" aria-label="Filter rows">
            <span className="shrink-0 pl-1 pr-1 text-[12.5px]" style={{ color: g.mute }}>
                Where
            </span>
            {m.sqlMode ? (
                <input
                    aria-label="WHERE, written by hand"
                    value={m.sqlText.replace(/\n\s*/g, " ")}
                    spellCheck={false}
                    autoFocus
                    onChange={(event) => m.setSqlText(event.target.value)}
                    onKeyDown={(event) => {
                        if (event.key === "Enter") {
                            event.preventDefault();
                            m.applySql();
                        }
                    }}
                    className={`${mono} h-7 min-w-0 flex-1 rounded-[7px] px-2.5 text-[12.5px] outline-none focus:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)]`}
                    style={{ background: "rgba(255,255,255,0.05)", color: g.text, boxShadow: m.sqlError ? `inset 0 0 0 1px rgba(229,133,123,0.6)` : undefined }}
                />
            ) : (
                <div className="flex min-w-0 flex-1 flex-wrap items-center gap-1.5">
                    {m.applied.flat().map((condition) => (
                        <span key={condition.id} className="inline-flex h-7 max-w-[280px] items-center rounded-[7px] text-[12.5px]" style={{ background: "rgba(255,255,255,0.06)", color: g.text }}>
                            <button
                                type="button"
                                onClick={(event) => {
                                    setEditingId(condition.id);
                                    setAnchor(event.currentTarget.getBoundingClientRect());
                                }}
                                className={`${mono} min-w-0 truncate rounded-l-[7px] pl-2.5 pr-1.5 text-[12px] hover:text-white`}
                            >
                                {label(condition)}
                            </button>
                            <button type="button" aria-label={`Remove ${label(condition)}`} onClick={() => m.applyFilter(conditions.filter((row) => row.id !== condition.id))} className="flex h-full items-center rounded-r-[7px] pr-1.5 text-[var(--mute)] hover:text-[var(--text)]">
                                <X size={12} strokeWidth={2} aria-hidden />
                            </button>
                        </span>
                    ))}
                    <button
                        type="button"
                        onClick={(event) => {
                            const fresh = m.newCondition();
                            m.setDraft([...conditions, fresh]);
                            setEditingId(fresh.id);
                            setAnchor(event.currentTarget.getBoundingClientRect());
                        }}
                        className="inline-flex h-7 items-center gap-1 rounded-[7px] px-2 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]"
                        style={{ color: g.mute }}
                    >
                        <Plus size={13} strokeWidth={stroke} aria-hidden />
                        {conditions.length ? "And" : "Add a condition"}
                    </button>
                </div>
            )}
            {m.sqlError && m.sqlMode ? (
                <span role="alert" className="max-w-[40%] shrink truncate text-[12px]" style={{ color: g.red }} title={m.sqlError}>
                    {m.sqlError}
                </span>
            ) : null}
            <label className="ml-1 flex shrink-0 cursor-pointer items-center gap-2 text-[12.5px]" style={{ color: g.soft }}>
                SQL
                <Switch
                    on={m.sqlMode}
                    onChange={(on) => {
                        if (on) m.setDraft(conditions);
                        m.setSqlMode(on);
                    }}
                    label="Write the filter as SQL"
                />
            </label>
            {anchor && editingCondition ? (
                <Popover anchor={anchor} onClose={close} width={560} height={140}>
                    <div className="p-3">
                        <ConditionRow
                            condition={editingCondition}
                            index={0}
                            onChange={(patch) => m.setDraft((rows) => rows.map((row) => (row.id === editingCondition.id ? { ...row, ...patch } : row)))}
                            onRemove={() => {
                                m.applyFilter(conditions.filter((row) => row.id !== editingCondition.id));
                                close();
                            }}
                            onApply={() => {
                                m.applyFilter(m.draft);
                                close();
                            }}
                        />
                        <div className="mt-2.5 flex justify-end gap-2">
                            <Button size="sm" tone="ghost" onClick={close}>
                                Cancel
                            </Button>
                            <Button
                                size="sm"
                                tone="primary"
                                onClick={() => {
                                    m.applyFilter(m.draft);
                                    close();
                                }}
                            >
                                Apply
                            </Button>
                        </div>
                    </div>
                </Popover>
            ) : null}
        </div>
    );
}

// Edits: the summary, the review with the exact SQL (12.3) ------------------------------------------------------------------

/** "2 changed, 1 new, 1 deleted", each with its color. */
export function ChangesSummary({ className = "" }: { className?: string }) {
    const m = useRows();
    const changed = Object.keys(m.edits.changed).filter((key) => !m.edits.deleted.includes(key)).length;
    const parts = [
        { count: changed, word: "changed", color: g.changedText },
        { count: m.edits.added.length, word: "new", color: g.green },
        { count: m.edits.deleted.length, word: "deleted", color: g.red },
    ].filter((part) => part.count);
    return (
        <span className={`inline-flex items-center gap-3 text-[12.5px] ${className}`} style={{ color: g.soft }}>
            {parts.map((part) => (
                <span key={part.word} className="inline-flex items-center gap-1.5 tabular-nums">
                    <span aria-hidden className="size-[7px] rounded-full" style={{ background: part.color }} />
                    {part.count} {part.word}
                </span>
            ))}
        </span>
    );
}

const kindColor = { update: g.changedText, insert: g.green, delete: g.red } as const;

/** "Review N changes": the exact SQL, sent in one transaction with cmd-S. A refusal shows Postgres's words. */
export function ReviewSheet() {
    const m = useRows();
    if (!m.review) return null;
    const count = m.statements.length;
    const conn = m.conn;
    return (
        <Sheet
            title={`Review ${count} ${count === 1 ? "change" : "changes"}${m.production ? " to Production" : ""}`}
            detail={
                <>
                    They run in one transaction on <span className={mono}>{conn?.name}</span>, {m.production ? "the Production database" : "your Local database"}: all of it passes, or none.
                </>
            }
            danger={m.production}
            width={640}
            onClose={() => m.setReview(false)}
            actions={
                <>
                    <Button
                        tone="ghost"
                        onClick={() => {
                            void navigator.clipboard?.writeText(transactionSql(m.statements)).catch((error: unknown) => console.warn("Copy failed", error));
                        }}
                        className="mr-auto"
                    >
                        Copy SQL
                    </Button>
                    <Button tone="ghost" onClick={() => m.setReview(false)}>
                        Keep editing
                    </Button>
                    <Button tone={m.production ? "danger" : "primary"} onClick={m.send} disabled={m.sending || !count}>
                        {m.sending ? "Sending…" : "Send in one transaction"}
                        <span className="ml-1 text-[11.5px] opacity-60">⌘S</span>
                    </Button>
                </>
            }
        >
            {m.sendError ? (
                <div role="alert" className="mb-3 rounded-[10px] px-3.5 py-3" style={{ background: "rgba(229,133,123,0.1)", boxShadow: "inset 0 0 0 1px rgba(229,133,123,0.25)" }}>
                    <p className="text-[13px] font-medium" style={{ color: "#F1A79F" }}>
                        Postgres refused the transaction. Nothing was saved.
                    </p>
                    <p className={`${mono} mt-1 text-[12px] leading-[1.5]`} style={{ color: g.text }}>
                        ERROR: {m.sendError.message}
                    </p>
                    <p className="mt-1 text-[12.5px]" style={{ color: g.soft }}>
                        {m.sendError.detail}
                    </p>
                </div>
            ) : null}
            <div className="space-y-1.5 pb-2" data-review-sql>
                <SqlText code="BEGIN;" className="px-3" />
                {m.statements.map((statement) => {
                    const failed = m.sendError?.key === statement.key;
                    return (
                        <div key={`${statement.kind}-${statement.key}`} className="relative rounded-[9px] py-2 pl-4 pr-3" style={{ background: failed ? "rgba(229,133,123,0.1)" : "rgba(255,255,255,0.035)" }}>
                            <span aria-hidden className="absolute bottom-2 left-1.5 top-2 w-[3px] rounded-full" style={{ background: kindColor[statement.kind] }} />
                            <SqlText code={statement.sql} />
                        </div>
                    );
                })}
                <SqlText code="COMMIT;" className="px-3" />
            </div>
        </Sheet>
    );
}

// Export, Production ----------------------------------------------------------------------------------------------------------

/** Export: the rows shown, as CSV or JSON, or copied as a Markdown table (12.2). */
export function ExportButton({ initialOpen = false, iconOnly = false }: { initialOpen?: boolean; iconOnly?: boolean }) {
    const m = useRows();
    const button = useRef<HTMLButtonElement>(null);
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const close = useCallback(() => setAnchor(null), []);
    useEffect(() => {
        if (initialOpen && button.current) setAnchor(button.current.getBoundingClientRect());
    }, [initialOpen]);
    return (
        <>
            <button
                ref={button}
                type="button"
                aria-label="Export"
                aria-haspopup="menu"
                aria-expanded={anchor !== null}
                onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())}
                className={`inline-flex h-7 shrink-0 items-center gap-1.5 rounded-lg text-[12.5px] font-medium transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)] aria-expanded:bg-[var(--tint)] ${iconOnly ? "w-7 justify-center" : "px-2.5"}`}
                style={{ color: g.soft }}
            >
                <Download size={13} strokeWidth={stroke} aria-hidden />
                {iconOnly ? null : "Export"}
            </button>
            {anchor ? (
                <Menu anchor={anchor} onClose={close} width={264} align="right">
                    <MenuLabel>The {fmt.int(m.shownCount)} rows shown</MenuLabel>
                    <MenuItem onClick={() => (close(), m.exportRows("csv"))} hint=".csv">
                        Export as CSV
                    </MenuItem>
                    <MenuItem onClick={() => (close(), m.exportRows("json"))} hint=".json">
                        Export as JSON
                    </MenuItem>
                    <MenuItem onClick={() => (close(), m.exportRows("markdown"))}>Copy as a Markdown table</MenuItem>
                </Menu>
            ) : null}
        </>
    );
}

/** On Production, edits start off; turning them on asks, and lasts until the screen closes (12.1). */
export function ProductionSwitch({ className = "" }: { className?: string }) {
    const m = useRows();
    if (!m.production) return null;
    return (
        <>
            {m.tableReason ? null : m.prodEdits ? (
                <span className={`inline-flex shrink-0 items-center gap-1.5 text-[12.5px] ${className}`} style={{ color: g.red }}>
                    Edits on for this screen
                </span>
            ) : (
                <span className={`inline-flex shrink-0 items-center gap-2 text-[12.5px] ${className}`} style={{ color: g.soft }}>
                    <Lock size={12} strokeWidth={1.8} style={{ color: g.red }} aria-hidden />
                    Edits are off
                    <button type="button" onClick={() => m.setAskingProd(true)} className="rounded-md px-1.5 py-0.5 font-medium transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: g.text }}>
                        Turn on
                    </button>
                </span>
            )}
            {m.askingProd ? (
                <Sheet
                    title="Turn on edits for Production?"
                    detail="Your changes go to the live database of FitFight, still in one transaction after cmd-S. Edits turn off again the next time this screen opens."
                    danger
                    width={460}
                    onClose={() => m.setAskingProd(false)}
                    actions={
                        <>
                            <Button tone="ghost" onClick={() => m.setAskingProd(false)}>
                                Cancel
                            </Button>
                            <Button tone="danger" onClick={m.turnOnEdits}>
                                Turn on edits
                            </Button>
                        </>
                    }
                />
            ) : null}
        </>
    );
}

/** The buttons of the selection or the table that every variant needs: add a row, with its key. */
export function AddRowButton({ iconOnly = false }: { iconOnly?: boolean }) {
    const m = useRows();
    if (iconOnly) return <IconButton label="Add a row" icon={Plus} onClick={m.addRow} />;
    return (
        <Button size="sm" tone="ghost" icon={Plus} onClick={m.addRow} title={m.readOnly ?? "Add a row"}>
            Add row
        </Button>
    );
}

/** The keys of the grid, for the help of a quiet status line. */
export function KeyHint({ keys, children }: { keys: string; children: React.ReactNode }) {
    return (
        <span className="inline-flex items-center gap-1.5">
            <Kbd>{keys}</Kbd>
            {children}
        </span>
    );
}

