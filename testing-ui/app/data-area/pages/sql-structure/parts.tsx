"use client";

// What the five variants of the structure page share: the page's state (which object, which connection, the way back),
// the schema tree and the breadcrumb menus, the switch between the views of a table, the CREATE statement in the
// owner's syntax colors with the lines of each part, the notices, and the small atoms (names, types, defaults, links).
// Each variant arranges these its own way; the content and the words stay the same in all five.

import { ArrowLeft, ArrowUpRight, Check, ChevronDown, ChevronRight, Copy, Eye, Hash, Layers, ListOrdered, SquareFunction, Table2, type LucideIcon } from "lucide-react";
import { Fragment, useEffect, useMemo, useRef, useState } from "react";
import { useReducedMotion } from "framer-motion";
import { connectionById, connections, pgCommonValues, pgEnums, pgFunctions, pgOtherSchemas, pgSequences, pgSystemSchemas, pgTables, type Connection, type PgTable } from "../../data";
import { Button, Field, IconButton, Menu, Segmented, SendToAgent, Source, TagMark, Working, fmt, g, hues, mono, say, stroke, useDataNav } from "../../kit";
import { highlight, syntaxForeground } from "../../../shared/highlight";
import { useLook } from "../../../variants/v11-palette";
import * as L from "./logic";

// Tones of this page: blue for the migration that waits, apricot for what deserves a look. ------------------------------

export const pending = { color: hues[0], soft: "rgba(143,184,232,0.1)", line: "rgba(143,184,232,0.28)" };
export const attention = { color: g.apricot, soft: "rgba(242,166,90,0.1)", line: "rgba(242,166,90,0.28)" };

// The page's state ---------------------------------------------------------------------------------------------------

type Route = { selection: L.Selection; connection: L.ConnId; pointer: string | null };
type Count = { rows: number; ms: number } | "running";

/** Which object is open, on which connection, the view, the part asked first, and the way back. */
export function useStructure(state: string | null) {
    const start = (asked: string | null) => {
        const initial = L.initialOf(asked);
        return { route: { selection: initial.selection, connection: initial.connection, pointer: initial.pointer }, view: initial.view, focus: initial.focus ? { section: initial.focus, n: 1 } : null };
    };
    const [asked, setAsked] = useState(state);
    const [route, setRoute] = useState<Route>(() => start(state).route);
    const [view, setView] = useState<"structure" | "sql">(() => start(state).view);
    const [focus, setFocus] = useState<{ section: L.SectionId; n: number } | null>(() => start(state).focus);
    const [history, setHistory] = useState<Route[]>([]);
    const [counts, setCounts] = useState<Record<string, Count>>({});
    if (asked !== state) {
        const next = start(state);
        setAsked(state);
        setRoute(next.route);
        setView(next.view);
        setFocus(next.focus);
        setHistory([]);
    }

    const connection: Connection = connectionById.get(route.connection) ?? connections[0];
    const where = L.whereOf(route.connection);
    const table = route.selection.kind === "table" ? L.tableByName.get(route.selection.name) ?? null : null;
    const countKey = `${route.connection}:${route.selection.name}`;

    const open = (selection: L.Selection, pointer: string | null = null) => {
        if (selection.kind === route.selection.kind && selection.name === route.selection.name) {
            setRoute({ ...route, pointer });
            return;
        }
        setHistory((list) => [...list, route]);
        setRoute({ ...route, selection, pointer });
        setView("structure");
        setFocus(null);
    };
    return {
        route,
        selection: route.selection,
        connection,
        where,
        production: connection.tag === "production",
        table,
        view,
        setView,
        focus,
        focusTo: (section: L.SectionId) => setFocus((current) => ({ section, n: (current?.n ?? 0) + 1 })),
        pointer: route.pointer,
        setPointer: (pointer: string | null) => setRoute((current) => ({ ...current, pointer })),
        open,
        openTable: (name: string, pointer: string | null = null) => open({ kind: "table", name }, pointer),
        canGoBack: history.length > 0,
        back: () => {
            const last = history[history.length - 1];
            if (!last) return;
            setHistory(history.slice(0, -1));
            setRoute({ ...last, connection: route.connection });
            setView("structure");
        },
        setConnection: (id: L.ConnId) => setRoute((current) => ({ ...current, connection: id })),
        counted: counts[countKey] ?? null,
        count: () => {
            if (!table) return;
            const result = L.exactCount(table, where);
            setCounts((all) => ({ ...all, [countKey]: "running" }));
            setTimeout(() => setCounts((all) => ({ ...all, [countKey]: result })), Math.min(result.ms, 1400) + 220);
        },
    };
}
export type StructurePage = ReturnType<typeof useStructure>;

// What a table is made of, worked out once per table and connection ------------------------------------------------------

export function useModel(table: PgTable, where: L.Where) {
    return useMemo(() => {
        const statement = prettyStatement(L.statementOf(table));
        return {
            table,
            where,
            columns: table.columns.map((column) => ({ column, touches: L.touchesOf(table, column) })),
            pending: L.pendingFor(table, where) ? L.migration : null,
            out: L.keysOut(table),
            in: L.keysIn(table),
            sizes: L.sizesOf(table, where),
            vector: L.vectorIndexOf(table, where),
            notes: L.notesOf(table, where),
            sections: L.sectionsOf(table),
            statement,
            owners: L.lineOwners(table, statement),
        };
    }, [table, where]);
}
export type Model = ReturnType<typeof useModel>;

/** pg_dump writes each index, trigger and policy on one long line; this breaks them where a person reads them. */
function prettyStatement(sql: string): string {
    return sql
        .split("\n")
        .map((line) => {
            if (/^CREATE (UNIQUE )?INDEX /.test(line)) return line.replace(" USING ", "\n    USING ");
            if (line.startsWith("CREATE TRIGGER ")) return line.replace(/ (BEFORE|AFTER) /, "\n    $1 ").replace(" FOR EACH ROW ", "\n    FOR EACH ROW ");
            if (line.startsWith("CREATE POLICY ")) return line.replace(" FOR ", "\n    FOR ").replace(" USING ", "\n    USING ").replace(" WITH CHECK ", "\n    WITH CHECK ");
            return line;
        })
        .join("\n");
}

/**
 * Scrolls an element into view inside its own scroller only. `scrollIntoView` would also move the clipped panels around
 * it (and the window), which shifts the whole page.
 */
export function revealIn(element: HTMLElement | null, block: "center" | "nearest" | "start" = "nearest", smooth = true) {
    if (!element) return;
    let parent = element.parentElement;
    while (parent && !(parent.scrollHeight > parent.clientHeight + 1 && /(auto|scroll)/.test(getComputedStyle(parent).overflowY))) parent = parent.parentElement;
    if (!parent) return;
    const box = parent.getBoundingClientRect();
    const rect = element.getBoundingClientRect();
    const offset = rect.top - box.top + parent.scrollTop;
    let top = parent.scrollTop;
    if (block === "start") top = offset - 20;
    else if (block === "center") top = offset - Math.max(20, (parent.clientHeight - rect.height) / 2);
    else if (rect.top < box.top + 8) top = offset - 20;
    else if (rect.bottom > box.bottom - 8) top = offset + rect.height - parent.clientHeight + 20;
    parent.scrollTo({ top: Math.max(0, top), behavior: smooth ? "smooth" : "auto" });
}

// Atoms ----------------------------------------------------------------------------------------------------------------

/** A name of the database, in the code font. */
export function Ident({ children, tone = g.text, className = "" }: { children: React.ReactNode; tone?: string; className?: string }) {
    return (
        <span translate="no" className={`${mono} text-[0.94em] ${className}`} style={{ color: tone }}>
            {children}
        </span>
    );
}

/** A table name that opens that table. `auth.users` belongs to Supabase and does not open. */
export function TableLink({ page, table, column, pointer, className = "" }: { page: StructurePage; table: string; column?: string; pointer?: string; className?: string }) {
    const label = column ? `${table}.${column}` : table;
    if (!L.tableByName.has(table))
        return (
            <span title="Supabase Auth keeps this table" className={`${mono} text-[0.94em] ${className}`} style={{ color: g.soft }}>
                {label}
            </span>
        );
    return (
        <button
            type="button"
            onClick={() => page.openTable(table, pointer ?? (column ? `col:${column}` : null))}
            className={`group/link inline-flex items-center gap-0.5 rounded-[5px] ${mono} text-[0.94em] underline decoration-white/20 underline-offset-[3px] transition-colors duration-150 hover:decoration-white/60 ${className}`}
            style={{ color: g.text }}
        >
            {label}
            <ArrowUpRight size={12} strokeWidth={stroke} className="shrink-0 opacity-50 transition-opacity duration-150 group-hover/link:opacity-100" aria-hidden />
        </button>
    );
}

/** A column type; an enum opens its labels. */
export function TypeText({ page, type, className = "" }: { page: StructurePage; type: string; className?: string }) {
    if (L.enumByName.has(type))
        return (
            <button type="button" onClick={() => page.open({ kind: "enum", name: type })} className={`${mono} rounded-[5px] text-[0.94em] underline decoration-white/15 underline-offset-[3px] transition-colors duration-150 hover:decoration-white/50 ${className}`} style={{ color: g.soft }}>
                {type}
            </button>
        );
    return (
        <span className={`${mono} text-[0.94em] ${className}`} style={{ color: g.soft }}>
            {type === "timestamp with time zone" ? "timestamptz" : type}
        </span>
    );
}

/** A default as Postgres keeps it, its cast quieter. */
export function DefaultText({ value }: { value?: string }) {
    if (!value) return null;
    const [main, cast] = L.splitDefault(value);
    return (
        <span className={`${mono} text-[0.94em]`} style={{ color: g.soft }}>
            {main}
            {cast ? <span style={{ color: g.faint }}>{cast}</span> : null}
        </span>
    );
}

/** A sentence with names in the code font; a table name opens it. */
export function PhraseText({ phrase, page }: { phrase: L.Phrase; page: StructurePage }) {
    return (
        <>
            {phrase.map((part, index) =>
                typeof part === "string" ? (
                    <Fragment key={index}>{part}</Fragment>
                ) : part.table ? (
                    <TableLink key={index} page={page} table={part.table} />
                ) : (
                    <Ident key={index}>{part.code}</Ident>
                ),
            )}
        </>
    );
}

/** The share of the busiest index, as a short bar. Never used: an empty bar and the words in apricot. */
export function UseMeter({ table, scans, width = 56 }: { table: PgTable; scans: number; width?: number }) {
    const share = L.useShare(table, scans);
    return (
        <span className="block h-[5px] overflow-hidden rounded-full" style={{ width, background: scans === 0 ? attention.soft : "rgba(255,255,255,0.07)" }} aria-hidden>
            <span className="block h-full rounded-full" style={{ width: `${share * 100}%`, background: g.soft, opacity: 0.75 }} />
        </span>
    );
}

export function Dot({ color, className = "" }: { color: string; className?: string }) {
    return <span aria-hidden className={`inline-block size-[7px] shrink-0 rounded-full ${className}`} style={{ background: color }} />;
}

/** Row level security, said in one short line with its dot. */
export function RlsState({ table }: { table: PgTable }) {
    return (
        <span className="inline-flex items-center gap-2 text-[12.5px]" style={{ color: table.rls ? g.soft : attention.color }}>
            <Dot color={table.rls ? g.green : attention.color} />
            {table.rls ? "Row level security on" : "Row level security off"}
        </span>
    );
}

// The header of a table: its views, its count, "Send to agent" -------------------------------------------------------------

/** Rows, Structure, SQL, Console (12.2). Rows and Console are pages of their own. */
export function ViewSwitch({ page, size = "md", onSql }: { page: StructurePage; size?: "sm" | "md"; onSql?: () => void }) {
    const nav = useDataNav();
    return (
        <Segmented
            label="View of the table"
            size={size}
            value={page.view}
            onChange={(id) => {
                if (id === "rows") nav.open("sql-rows");
                else if (id === "console") nav.open("sql-console");
                else if (id === "sql" && onSql) onSql();
                else page.setView(id);
            }}
            options={[
                { id: "rows" as const, label: "Rows" },
                { id: "structure" as const, label: "Structure" },
                { id: "sql" as const, label: "SQL" },
                { id: "console" as const, label: "Console" },
            ]}
        />
    );
}

export function SendStructure({ page, table, size = "sm", tone = "quiet" }: { page: StructurePage; table: PgTable; size?: "sm" | "md"; tone?: "quiet" | "ghost" }) {
    return <SendToAgent tag={L.structureTag(table)} production={page.production} size={size} tone={tone} />;
}

/** Postgres's estimate, and "Count" for the exact number, which is never automatic (12.2). */
export function RowCount({ page, table }: { page: StructurePage; table: PgTable }) {
    const estimate = table.estimate[page.where];
    if (table.kind === "view")
        return (
            <span className="text-[12.5px]" style={{ color: g.mute }}>
                No rows of its own
            </span>
        );
    const counted = page.counted;
    return (
        <span aria-live="polite" className="inline-flex items-center gap-2 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
            {counted && counted !== "running" ? (
                <span title={`Counted in ${fmt.ms(counted.ms)}`} style={{ color: g.soft }}>
                    Exactly {L.plural(counted.rows, "row", "rows")}
                </span>
            ) : (
                <span title="Postgres's estimate">About {L.plural(estimate, "row", "rows")}</span>
            )}
            {counted === "running" ? (
                <Working label="Counting" />
            ) : counted ? null : (
                <button type="button" onClick={page.count} className="rounded-md px-1.5 py-0.5 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]" style={{ color: g.soft }}>
                    Count
                </button>
            )}
        </span>
    );
}

export function BackButton({ page }: { page: StructurePage }) {
    if (!page.canGoBack) return null;
    return <IconButton label="Back" icon={ArrowLeft} onClick={page.back} />;
}

// The CREATE statement --------------------------------------------------------------------------------------------------

/** Copies a statement and says so. */
export function copyText(text: string, what: string) {
    if (!navigator.clipboard) {
        say("The clipboard is not available here");
        return;
    }
    navigator.clipboard.writeText(text).then(
        () => say(`Copied ${what}`),
        (error: unknown) => say(`Could not copy: ${error instanceof Error ? error.message : String(error)}`),
    );
}

export function CopyStatement({ table, statement, size = "sm", tone = "quiet", label = "Copy", className = "" }: { table: PgTable; statement: string; size?: "sm" | "md"; tone?: "quiet" | "ghost"; label?: string; className?: string }) {
    return (
        <Button tone={tone} size={size} icon={Copy} className={className} onClick={() => copyText(statement, `the CREATE statement of ${table.name}`)}>
            {label}
        </Button>
    );
}

/**
 * The statement in the owner's syntax colors (the editor's theme). `lit` lights the lines of one part and dims the rest;
 * a click on a line says which part it makes. Wrapped lines hang under their first word.
 */
export function Statement({ code, owners, lit = [], onPick, numbers = true, wrap = false, dim = true, className = "" }: { code: string; owners?: (string | null)[]; lit?: string[]; onPick?: (owner: string) => void; numbers?: boolean; wrap?: boolean; dim?: boolean; className?: string }) {
    const look = useLook();
    const reduced = useReducedMotion();
    const lines = useMemo(() => highlight(code, "statement.sql", look.syntax), [code, look.syntax]);
    const foreground = syntaxForeground(look.syntax);
    const box = useRef<HTMLDivElement>(null);
    const litKey = lit.join("|");
    useEffect(() => {
        if (!litKey) return;
        revealIn(box.current?.querySelector<HTMLElement>('[data-lit="true"]') ?? null, "nearest", !reduced);
    }, [litKey, reduced]);
    const anyLit = lit.length > 0;
    return (
        <div ref={box} translate="no" className={`${mono} text-[length:var(--code-size,12.5px)] leading-[var(--code-leading,20px)] ${className}`} style={{ color: foreground }}>
            {lines.map((tokens, index) => {
                const owner = owners?.[index] ?? null;
                const on = Boolean(owner && lit.includes(owner));
                const first = on && !(owners?.[index - 1] && lit.includes(owners[index - 1] ?? ""));
                return (
                    <div
                        key={index}
                        data-line={index + 1}
                        data-lit={first ? "true" : undefined}
                        onClick={owner && onPick ? () => onPick(owner) : undefined}
                        className={`flex rounded-[5px] transition-[opacity,background-color] duration-150 ${owner && onPick ? "cursor-pointer" : ""}`}
                        style={{ background: on ? "rgba(255,255,255,0.065)" : undefined, opacity: anyLit && dim && !on ? 0.4 : 1 }}
                    >
                        {numbers ? (
                            <span aria-hidden className="w-9 shrink-0 select-none pr-3 text-right tabular-nums" style={{ color: on ? g.soft : g.faint }}>
                                {index + 1}
                            </span>
                        ) : null}
                        <span className={`min-w-0 flex-1 pr-4 ${wrap ? "whitespace-pre-wrap break-words" : "whitespace-pre"}`} style={wrap ? hang(tokens) : undefined}>
                            {tokens.length === 0 || (tokens.length === 1 && tokens[0].content === "") ? " " : null}
                            {tokens.map((token, at) => (
                                <span key={at} style={{ color: token.color, fontStyle: token.italic ? "italic" : undefined }}>
                                    {token.content}
                                </span>
                            ))}
                        </span>
                    </div>
                );
            })}
        </div>
    );
}

/** A wrapped line hangs four spaces under its own start. */
function hang(tokens: { content: string }[]): React.CSSProperties {
    const indent = (/^ */.exec(tokens.map((token) => token.content).join(""))?.[0].length ?? 0) + 4;
    return { paddingLeft: `${indent}ch`, textIndent: `-${indent}ch` };
}

// Notices -----------------------------------------------------------------------------------------------------------

/** "The migration of this workspace is not applied yet" (12.4), next to the table it touches. */
export function MigrationNotice({ look = "card", className = "" }: { look?: "card" | "banner" | "line"; className?: string }) {
    const [shown, setShown] = useState(false);
    const migration = L.migration;
    const actions = (
        <div className="flex shrink-0 items-center gap-1.5">
            <Button size="sm" tone="ghost" onClick={() => setShown(!shown)} aria-expanded={shown}>
                {shown ? "Hide the migration" : "Show the migration"}
            </Button>
            <Button size="sm" tone="quiet" icon={Copy} onClick={() => copyText(migration.command, `${migration.command}`)}>
                Copy the command
            </Button>
        </div>
    );
    const sentence = (
        <>
            <Ident tone={g.soft}>{migration.fileName}</Ident> adds the column <Ident>{migration.column.name}</Ident>. Run <Ident tone={g.soft}>{migration.command}</Ident> in a terminal of the workspace to apply it.
        </>
    );
    if (look === "line")
        return (
            <div className={`rounded-[10px] ${className}`} style={{ background: pending.soft }}>
                <div className="flex min-h-10 items-center gap-3 px-3.5 py-1.5">
                    <Dot color={pending.color} />
                    <p className="min-w-0 flex-1 truncate text-[13px]" style={{ color: g.text }}>
                        The migration of this workspace is not applied yet
                        <span style={{ color: g.soft }}>
                            {": "}
                            <Ident tone={g.soft}>{migration.fileName}</Ident>
                        </span>
                    </p>
                    {actions}
                </div>
                {shown ? <MigrationSql /> : null}
            </div>
        );
    return (
        <div className={`rounded-[12px] ${className}`} style={{ background: pending.soft, boxShadow: look === "banner" ? `inset 3px 0 0 ${pending.color}` : `inset 0 0 0 1px ${pending.line}` }}>
            <div className="flex flex-wrap items-start gap-x-6 gap-y-3 px-4 py-3.5">
                <div className="min-w-[260px] flex-1">
                    <p className="flex items-center gap-2 text-[13.5px] font-medium" style={{ color: g.text }}>
                        <Dot color={pending.color} />
                        The migration of this workspace is not applied yet
                    </p>
                    <p className="mt-1 pl-[15px] text-[13px] leading-[1.6]" style={{ color: g.soft }}>
                        {sentence}
                    </p>
                </div>
                {actions}
            </div>
            {shown ? <MigrationSql /> : null}
        </div>
    );
}

function MigrationSql() {
    return (
        <div className="px-4 pb-3.5">
            <div className="rounded-[9px] px-3 py-2.5" style={{ background: "rgba(10,10,9,0.28)" }}>
                <p className="mb-1.5 text-[12px]" style={{ color: g.mute }}>
                    {L.migration.file}, on {L.migration.branch}
                </p>
                <Statement code={L.migration.sql} numbers={false} wrap />
            </div>
        </div>
    );
}

/** No primary key: the grid shows the rows read only (12.3). */
export function NoKeyNotice({ look = "card", className = "" }: { look?: "card" | "banner" | "line"; className?: string }) {
    return (
        <div className={`flex items-start gap-3 rounded-[12px] ${look === "line" ? "px-3.5 py-2.5" : "px-4 py-3.5"} ${className}`} style={{ background: attention.soft, boxShadow: look === "banner" ? `inset 3px 0 0 ${attention.color}` : look === "card" ? `inset 0 0 0 1px ${attention.line}` : undefined }}>
            <Dot color={attention.color} className="mt-[7px]" />
            <div className="min-w-0 flex-1">
                <p className="text-[13.5px] font-medium" style={{ color: g.text }}>
                    No primary key
                </p>
                <p className="mt-0.5 text-[13px] leading-[1.6]" style={{ color: g.soft }}>
                    Nothing tells two rows apart for sure, so an edit cannot point at one row. The grid shows its rows read only.
                </p>
            </div>
        </div>
    );
}

// Navigation: the schema tree, the breadcrumb, the connection menu -----------------------------------------------------------

const postgresConnections = connections.filter((item) => item.kind === "postgres");

function stateWords(connection: Connection): string | null {
    switch (connection.state.kind) {
        case "connected":
            return null;
        case "not-running":
            return "Not running";
        case "needs-password":
            return "Needs a password";
        case "failed":
            return "Failed";
    }
}

/** The other Postgres connections of the project. Only a connected one opens here; the others open on the Data home. */
function ConnectionMenuItems({ page, close }: { page: StructurePage; close: () => void }) {
    const nav = useDataNav();
    return (
        <>
            {postgresConnections.map((item) => {
                const words = stateWords(item);
                const on = item.id === page.connection.id;
                return (
                    <button
                        key={item.id}
                        type="button"
                        role="menuitem"
                        onClick={() => {
                            close();
                            if (words) nav.open("home");
                            else page.setConnection(item.id as L.ConnId);
                        }}
                        className="flex w-full items-start gap-2.5 rounded-lg px-2.5 py-1.5 text-left transition-colors duration-100 hover:bg-white/[0.06]"
                    >
                        <span className="min-w-0 flex-1">
                            <span className="flex items-center gap-2 text-[13px]" style={{ color: g.text }}>
                                <span className="truncate">{item.name}</span>
                                <TagMark tag={item.tag} size="sm" />
                            </span>
                            <Source connection={item} className="block truncate text-[11.5px]" />
                        </span>
                        {words ? (
                            <span className="mt-0.5 shrink-0 text-[12px]" style={{ color: g.mute }}>
                                {words}
                            </span>
                        ) : on ? (
                            <Check size={14} strokeWidth={2} className="mt-1 shrink-0" style={{ color: g.soft }} aria-hidden />
                        ) : null}
                    </button>
                );
            })}
        </>
    );
}

/** The connection with its tag and where it came from; a click switches to another connection of the project. */
export function ConnectionHeader({ page, compact = false }: { page: StructurePage; compact?: boolean }) {
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const connection = page.connection;
    return (
        <>
            <button
                type="button"
                aria-haspopup="menu"
                aria-expanded={anchor !== null}
                aria-label={`Connection: ${connection.name}, ${connection.tag}`}
                onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())}
                className={`flex min-w-0 items-center gap-2 rounded-lg text-left transition-colors duration-150 hover:bg-[var(--tint)] aria-expanded:bg-[var(--tint)] ${compact ? "h-8 px-2" : "w-full px-2.5 py-2"}`}
            >
                {compact ? (
                    <>
                        <span className="text-[13px] font-medium" style={{ color: g.text }}>
                            {connection.name}
                        </span>
                        <TagMark tag={connection.tag} size="sm" />
                    </>
                ) : (
                    <span className="min-w-0 flex-1">
                        <span className="flex items-center gap-2.5">
                            <span className="truncate text-[13.5px] font-semibold" style={{ color: g.text }}>
                                {connection.name}
                            </span>
                            <TagMark tag={connection.tag} size="sm" />
                        </span>
                        <Source connection={connection} className="mt-0.5 block truncate text-[11.5px]" />
                    </span>
                )}
                <ChevronDown size={13} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
            </button>
            {anchor ? (
                <Menu anchor={anchor} onClose={() => setAnchor(null)} width={300}>
                    <ConnectionMenuItems page={page} close={() => setAnchor(null)} />
                </Menu>
            ) : null}
        </>
    );
}

type ObjectGroup = { id: string; title: string; icon: LucideIcon; items: { selection: L.Selection; fact: string | null }[] };

/** The objects of `public`, grouped as Postgres groups them (12.2), with the row estimate of each table. */
function objectGroups(where: L.Where): ObjectGroup[] {
    const estimate = (table: PgTable) => (table.kind === "view" ? null : fmt.compact(table.estimate[where]));
    const ofKind = (kind: PgTable["kind"]) => pgTables.filter((table) => table.kind === kind).map((table) => ({ selection: { kind: "table" as const, name: table.name }, fact: estimate(table) }));
    return [
        { id: "tables", title: "Tables", icon: Table2, items: ofKind("table") },
        { id: "views", title: "Views", icon: Eye, items: ofKind("view") },
        { id: "matviews", title: "Materialized views", icon: Layers, items: ofKind("materialized view") },
        { id: "enums", title: "Enums", icon: ListOrdered, items: pgEnums.map((item) => ({ selection: { kind: "enum" as const, name: item.name }, fact: L.plural(item.labels.length, "label", "labels") })) },
        { id: "functions", title: "Functions", icon: SquareFunction, items: pgFunctions.map((item) => ({ selection: { kind: "function" as const, name: item.name }, fact: null })) },
        { id: "sequences", title: "Sequences", icon: Hash, items: pgSequences.map((item) => ({ selection: { kind: "sequence" as const, name: item.name }, fact: null })) },
    ];
}

const same = (a: L.Selection, b: L.Selection) => a.kind === b.kind && a.name === b.name;

/** The migration's dot beside the table it touches, on the connection it is not applied to. */
function PendingMark({ page, name }: { page: StructurePage; name: string }) {
    const table = L.tableByName.get(name);
    if (!table || !L.pendingFor(table, page.where)) return null;
    return <span title="The migration of this workspace is not applied yet" aria-label="The migration of this workspace is not applied yet" className="size-[6px] shrink-0 rounded-full" style={{ background: pending.color }} />;
}

/** The sidebar of 12.2: the connection, a filter, `public` open with its objects, the other schemas folded. */
export function SchemaTree({ page, className = "" }: { page: StructurePage; className?: string }) {
    const [filter, setFilter] = useState("");
    const [folded, setFolded] = useState<Record<string, boolean>>({ auth: true, storage: true, realtime: true, supabase_migrations: true, extensions: true });
    const [system, setSystem] = useState(false);
    const query = filter.trim().toLowerCase();
    const groups = objectGroups(page.where)
        .map((group) => ({ ...group, items: group.items.filter((item) => !query || item.selection.name.includes(query)) }))
        .filter((group) => group.items.length);
    const others = pgOtherSchemas.map((schema) => ({ ...schema, tables: schema.tables.filter(([name]) => !query || name.includes(query)) })).filter((schema) => !query || schema.tables.length);
    return (
        <nav aria-label="Schemas" className={`flex min-h-0 flex-col ${className}`}>
            <div className="shrink-0 px-2 pt-2">
                <ConnectionHeader page={page} />
                <Field placeholder="Filter by name…" aria-label="Filter by name" name="schema-filter" autoComplete="off" spellCheck={false} value={filter} onChange={(event) => setFilter(event.target.value)} className="mx-0.5 mt-2" />
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3 pt-2 [scrollbar-width:thin]">
                <TreeFold label="public" open={!folded.public} onToggle={() => setFolded({ ...folded, public: !folded.public })} fact={null} />
                {!folded.public ? (
                    <div className="pb-1">
                        {groups.map((group) => (
                            <div key={group.id} className="mt-1.5">
                                <p className="flex h-6 items-center pl-7 text-[12px]" style={{ color: g.mute }}>
                                    {group.title}
                                </p>
                                {group.items.map((item) => {
                                    const on = same(item.selection, page.selection);
                                    const Icon = group.icon;
                                    return (
                                        <button
                                            key={item.selection.name}
                                            type="button"
                                            aria-current={on ? "page" : undefined}
                                            onClick={() => page.open(item.selection)}
                                            className={`flex h-7 w-full items-center gap-2 rounded-lg pl-7 pr-2 text-left text-[13px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                                        >
                                            <Icon size={13} strokeWidth={stroke} className="shrink-0" style={{ color: on ? g.soft : g.faint }} aria-hidden />
                                            <span className="min-w-0 flex-1 truncate" style={{ color: on ? g.text : g.soft }}>
                                                {item.selection.name}
                                            </span>
                                            <PendingMark page={page} name={item.selection.name} />
                                            {item.fact ? (
                                                <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                                    {item.fact}
                                                </span>
                                            ) : null}
                                        </button>
                                    );
                                })}
                            </div>
                        ))}
                        {groups.length === 0 ? (
                            <p className="py-2 pl-7 text-[12.5px]" style={{ color: g.mute }}>
                                Nothing in public is called {filter.trim()}
                            </p>
                        ) : null}
                    </div>
                ) : null}
                <div className="mt-2">
                    {others.map((schema) => (
                        <div key={schema.name}>
                            <TreeFold label={schema.name} open={!folded[schema.name] || Boolean(query)} onToggle={() => setFolded({ ...folded, [schema.name]: !folded[schema.name] })} fact={schema.tables.length ? L.plural(schema.tables.length, "table", "tables") : "Empty"} />
                            {!folded[schema.name] || query
                                ? schema.tables.map(([name, rows]) => (
                                      <p key={name} title="Supabase keeps this schema" className="flex h-7 items-center gap-2 pl-7 pr-2 text-[13px]" style={{ color: g.mute }}>
                                          <Table2 size={13} strokeWidth={stroke} className="shrink-0" style={{ color: g.faint }} aria-hidden />
                                          <span className="min-w-0 flex-1 truncate">{name}</span>
                                          <span className="shrink-0 text-[12px] tabular-nums">{fmt.compact(rows)}</span>
                                      </p>
                                  ))
                                : null}
                        </div>
                    ))}
                    {system
                        ? pgSystemSchemas.map((name) => (
                              <p key={name} className="flex h-7 items-center gap-2 pl-7 pr-2 text-[13px]" style={{ color: g.mute }}>
                                  <span className="min-w-0 flex-1 truncate">{name}</span>
                                  <span className="shrink-0 text-[12px]">System</span>
                              </p>
                          ))
                        : null}
                </div>
                <button type="button" onClick={() => setSystem(!system)} className="mt-2 h-7 rounded-lg px-2 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]" style={{ color: g.mute }}>
                    {system ? "Hide the system schemas" : "Show the system schemas"}
                </button>
            </div>
        </nav>
    );
}

function TreeFold({ label, open, onToggle, fact }: { label: string; open: boolean; onToggle: () => void; fact: string | null }) {
    return (
        <button type="button" aria-expanded={open} onClick={onToggle} className="flex h-7 w-full items-center gap-1.5 rounded-lg px-2 text-left text-[13px] transition-colors duration-150 hover:bg-[var(--tint)]">
            <ChevronRight size={13} strokeWidth={stroke} className="shrink-0 transition-transform duration-150 motion-reduce:transition-none" style={{ color: g.mute, transform: open ? "rotate(90deg)" : undefined }} aria-hidden />
            <span className="min-w-0 flex-1 truncate font-medium" style={{ color: g.text }}>
                {label}
            </span>
            {fact ? (
                <span className="shrink-0 text-[12px]" style={{ color: g.mute }}>
                    {fact}
                </span>
            ) : null}
        </button>
    );
}

/** The breadcrumb's menu of the objects of `public`, with a filter: Return opens the first match. */
export function ObjectMenu({ page, className = "" }: { page: StructurePage; className?: string }) {
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const [filter, setFilter] = useState("");
    const query = filter.trim().toLowerCase();
    const groups = objectGroups(page.where)
        .map((group) => ({ ...group, items: group.items.filter((item) => !query || item.selection.name.includes(query)) }))
        .filter((group) => group.items.length);
    const close = () => {
        setAnchor(null);
        setFilter("");
    };
    const pick = (selection: L.Selection) => {
        close();
        page.open(selection);
    };
    return (
        <>
            <button
                type="button"
                aria-haspopup="menu"
                aria-expanded={anchor !== null}
                aria-label={`Open another object, now ${page.selection.name}`}
                onClick={(event) => (anchor ? close() : setAnchor(event.currentTarget.getBoundingClientRect()))}
                className={`inline-flex h-8 min-w-0 items-center gap-1.5 rounded-lg px-2 transition-colors duration-150 hover:bg-[var(--tint)] aria-expanded:bg-[var(--tint)] ${className}`}
            >
                <span className="truncate text-[13.5px] font-semibold" style={{ color: g.text }}>
                    {page.selection.name}
                </span>
                <PendingMark page={page} name={page.selection.name} />
                <ChevronDown size={13} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
            </button>
            {anchor ? (
                <Menu anchor={anchor} onClose={close} width={300}>
                    <Field
                        autoFocus
                        placeholder="Filter by name…"
                        aria-label="Filter by name"
                        name="object-filter"
                        autoComplete="off"
                        spellCheck={false}
                        value={filter}
                        onChange={(event) => setFilter(event.target.value)}
                        onKeyDown={(event) => {
                            const first = groups[0]?.items[0];
                            if (event.key === "Enter" && first) pick(first.selection);
                        }}
                        className="mb-1"
                    />
                    {groups.map((group) => (
                        <div key={group.id}>
                            <p className="px-2.5 pb-1 pt-2 text-[12px]" style={{ color: g.mute }}>
                                {group.title}
                            </p>
                            {group.items.map((item) => (
                                <button key={item.selection.name} type="button" role="menuitem" onClick={() => pick(item.selection)} className="flex h-8 w-full items-center gap-2.5 rounded-lg px-2.5 text-left text-[13px] transition-colors duration-100 hover:bg-white/[0.06]">
                                    <span className="min-w-0 flex-1 truncate" style={{ color: g.text }}>
                                        {item.selection.name}
                                    </span>
                                    <PendingMark page={page} name={item.selection.name} />
                                    {item.fact ? (
                                        <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                            {item.fact}
                                        </span>
                                    ) : null}
                                    {same(item.selection, page.selection) ? <Check size={14} strokeWidth={2} className="shrink-0" style={{ color: g.soft }} aria-hidden /> : null}
                                </button>
                            ))}
                        </div>
                    ))}
                    {groups.length === 0 ? (
                        <p className="px-2.5 py-2 text-[12.5px]" style={{ color: g.mute }}>
                            Nothing in public is called {filter.trim()}
                        </p>
                    ) : null}
                </Menu>
            ) : null}
        </>
    );
}

/** connection / public / object, for the variants without a tree. */
export function Breadcrumb({ page }: { page: StructurePage }) {
    return (
        <div className="flex min-w-0 items-center gap-0.5">
            <BackButton page={page} />
            <ConnectionHeader page={page} compact />
            <span className="px-1 text-[13px]" style={{ color: g.faint }} aria-hidden>
                /
            </span>
            <span className="px-1 text-[13px]" style={{ color: g.mute }}>
                public
            </span>
            <span className="px-1 text-[13px]" style={{ color: g.faint }} aria-hidden>
                /
            </span>
            <ObjectMenu page={page} />
        </div>
    );
}

// Enums, functions and sequences: the same in the five variants, laid in each one's frame ----------------------------------

/** An object that is not a table: its words, what uses it, and its statement. */
export function OtherObject({ page, wide = false, className }: { page: StructurePage; wide?: boolean; className?: string }) {
    const selection = page.selection;
    const nav = useDataNav();
    if (selection.kind === "enum") {
        const item = L.enumByName.get(selection.name);
        if (!item) return null;
        const uses = L.enumUses(item.name);
        const shares = uses.map((use) => pgCommonValues[`${use.table}.${use.column}`]).find(Boolean) ?? [];
        const defaultOf = (use: { table: string; column: string }) => L.tableByName.get(use.table)?.columns.find((column) => column.name === use.column)?.default;
        return (
            <ObjectFrame kind="Enum" name={item.name} wide={wide} className={className} detail="Its labels, in the order Postgres compares them.">
                <ol className="space-y-1">
                    {item.labels.map((label, index) => {
                        const share = shares.find((entry) => entry.value === label)?.share;
                        return (
                            <li key={label} className="flex h-9 items-center gap-3 rounded-[9px] px-3" style={{ background: "rgba(255,255,255,0.03)" }}>
                                <span className="w-4 text-right text-[12px] tabular-nums" style={{ color: g.faint }}>
                                    {index + 1}
                                </span>
                                <Ident className="min-w-0 flex-1">{`'${label}'`}</Ident>
                                {share !== undefined ? (
                                    <span className="flex items-center gap-2.5 text-[12px] tabular-nums" style={{ color: g.mute }} title="From Postgres's statistics (pg_stats)">
                                        <span className="block h-[5px] w-24 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.07)" }}>
                                            <span className="block h-full rounded-full" style={{ width: `${share * 100}%`, background: hues[0] }} />
                                        </span>
                                        <span className="w-[76px] whitespace-nowrap text-right">{Math.round(share * 100)} percent</span>
                                    </span>
                                ) : null}
                            </li>
                        );
                    })}
                </ol>
                <ObjectSection title="Used by">
                    {uses.map((use) => (
                        <p key={`${use.table}.${use.column}`} className="flex items-center gap-3 text-[13px]" style={{ color: g.soft }}>
                            <TableLink page={page} table={use.table} column={use.column} />
                            {defaultOf(use) ? (
                                <span>
                                    Default <DefaultText value={defaultOf(use)} />
                                </span>
                            ) : null}
                        </p>
                    ))}
                </ObjectSection>
                <ObjectStatement code={L.enumStatement(item)} what={`the CREATE TYPE statement of ${item.name}`} />
            </ObjectFrame>
        );
    }
    if (selection.kind === "function") {
        const item = L.functionByName.get(selection.name);
        if (!item) return null;
        const uses = L.functionUses(item.name);
        return (
            <ObjectFrame kind={item.returns === "trigger" ? "Trigger function" : "Function"} name={`${item.name}()`} wide={wide} className={className} detail={item.doc}>
                <Facts
                    rows={[
                        ["Takes", item.args ? <Ident tone={g.soft}>{item.args}</Ident> : "Nothing"],
                        ["Returns", <Ident key="r" tone={g.soft}>{item.returns}</Ident>],
                        ["Language", <Ident key="l" tone={g.soft}>{item.language}</Ident>],
                    ]}
                />
                <ObjectSection title="Used by">
                    {uses.length ? (
                        uses.map((use) => (
                            <p key={`${use.table}:${use.name}`} className="flex flex-wrap items-baseline gap-x-2 text-[13px] leading-[1.7]" style={{ color: g.soft }}>
                                <span>{use.what === "policy" ? "The policy" : "The trigger"}</span>
                                <span style={{ color: g.text }}>{use.what === "policy" ? `“${use.name}”` : <Ident>{use.name}</Ident>}</span>
                                <span>on</span>
                                <TableLink page={page} table={use.table} pointer={`${use.what}:${use.name}`} />
                            </p>
                        ))
                    ) : (
                        <p className="text-[13px]" style={{ color: g.mute }}>
                            No policy or trigger calls it. The app calls it through the API.
                        </p>
                    )}
                </ObjectSection>
                <ObjectStatement code={L.functionSignature(item)} what={`the signature of ${item.name}`} />
                <p className="mt-3 text-[12.5px] leading-[1.6]" style={{ color: g.mute }}>
                    Its body stays in the migration that made it.{" "}
                    <button type="button" onClick={() => nav.open("sql-console")} className="underline decoration-white/20 underline-offset-[3px] hover:decoration-white/60" style={{ color: g.soft }}>
                        Open the console
                    </button>{" "}
                    to call it.
                </p>
            </ObjectFrame>
        );
    }
    const item = L.sequenceByName.get(selection.name);
    if (!item) return null;
    return (
        <ObjectFrame kind="Sequence" name={item.name} wide={wide} className={className} detail="The next invite code of a fight comes from here.">
            <Facts
                rows={[
                    ["Last value", <span key="v" className="tabular-nums">{fmt.int(item.last)}</span>],
                    ["Steps by", <span key="s" className="tabular-nums">{item.increment}</span>],
                ]}
            />
            <ObjectStatement code={L.sequenceStatement(item)} what={`the CREATE SEQUENCE statement of ${item.name}`} />
        </ObjectFrame>
    );
}

function ObjectFrame({ kind, name, detail, wide, children, className = "px-8 py-7" }: { kind: string; name: string; detail: string; wide: boolean; children: React.ReactNode; className?: string }) {
    return (
        <div className={`${wide ? "max-w-[760px]" : "max-w-[640px]"} ${className}`}>
            <p className="text-[12.5px]" style={{ color: g.mute }}>
                {kind} in public
            </p>
            <h2 className={`${mono} mt-1 text-[16px] font-medium`} style={{ color: g.text }}>
                {name}
            </h2>
            <p className="mb-6 mt-1.5 text-[13.5px] leading-[1.6]" style={{ color: g.soft }}>
                {detail}
            </p>
            {children}
        </div>
    );
}

function ObjectSection({ title, children }: { title: string; children: React.ReactNode }) {
    return (
        <section className="mt-7">
            <h3 className="mb-2 text-[13.5px] font-semibold" style={{ color: g.text }}>
                {title}
            </h3>
            <div className="space-y-1">{children}</div>
        </section>
    );
}

function ObjectStatement({ code, what }: { code: string; what: string }) {
    return (
        <section className="mt-7">
            <div className="mb-2 flex items-center">
                <h3 className="text-[13.5px] font-semibold" style={{ color: g.text }}>
                    Statement
                </h3>
                <Button size="sm" tone="ghost" icon={Copy} className="ml-auto" onClick={() => copyText(code, what)}>
                    Copy
                </Button>
            </div>
            <div className="rounded-[10px] px-3 py-3" style={{ background: "rgba(255,255,255,0.03)" }}>
                <Statement code={code} numbers={false} />
            </div>
        </section>
    );
}

function Facts({ rows }: { rows: [React.ReactNode, React.ReactNode][] }) {
    return (
        <dl className="grid gap-x-6 gap-y-2 text-[13px]" style={{ gridTemplateColumns: "96px minmax(0,1fr)" }}>
            {rows.map(([label, value], index) => (
                <Fragment key={index}>
                    <dt style={{ color: g.mute }}>{label}</dt>
                    <dd className="min-w-0 break-words" style={{ color: g.text }}>
                        {value}
                    </dd>
                </Fragment>
            ))}
        </dl>
    );
}

/** The kind of a table and where it lives, in words: "Table in public". */
export const kindLine = (table: PgTable) => `${L.kindWord(table)} in ${table.schema}`;

/** Size on disk in a line: "104 KB on disk". A view keeps nothing. */
export const sizeLine = (model: Model) => (model.table.kind === "view" ? "Nothing on disk" : `${fmt.bytes(model.sizes.total)} on disk`);

/** The policy's command and roles, in words: "Read, for signed-in people". */
export function policyHead(policy: PgTable["policies"][number]) {
    const roles = policy.roles.map((role) => L.roleWords[role] ?? role);
    return `${L.commandWords[policy.command]}, for ${roles.join(" and ").replace(/^./, (char) => char.toLowerCase())}`;
}
