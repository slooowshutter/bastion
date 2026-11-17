"use client";

// The state of the rows page, the same for the five variants: the connection and the table, the filter, the sort,
// the rows read 200 at a time, the selected cell, the row on the right, the edits waiting for cmd-S and their undo,
// the review, the transaction, the read-only refusals and Production's switch. Variants only draw it.

import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from "react";
import { connectionById, fighters, pgEnums, type Cell, type PgTable, type Row } from "../../data";
import { say, useDataNav } from "../../kit";
import {
    allRows,
    editCount,
    editStatements,
    fileIn,
    findRow,
    noEdits,
    parseWhere,
    readOnlyReason,
    readRows,
    readableRows,
    refusal as transactionRefusal,
    rowMatches,
    sampleScale,
    sideOf,
    sortEntries,
    tableById,
    tableId,
    targetOf,
    toCsv,
    toJson,
    toMarkdown,
    whereSql,
    type Condition,
    type Edits,
    type Entry,
    type Side,
    type Sort,
    type Where,
} from "./logic";

export type Cursor = { key: string; column: string };
export type GridEntry = {
    key: string;
    /** The values shown: the row with the edits waiting on top. */
    row: Row;
    /** The row as the database has it; null for a new row. */
    base: Row | null;
    status: "new" | "deleted" | "changed" | null;
    changed: Set<string>;
};
export type Followed = { table: PgTable; entry: Entry; via: string };
type SendError = { key: string; message: string; detail: string };

const PAGE = 200;
const people0 = "r0";

/** Builds the edits of the "edits" screenshot: two rows changed, a new one copied from Production, one deleted. */
function presetEdits(withError: boolean): Edits {
    const newcomer = fighters()[240];
    return {
        changed: {
            r1: { city: "Brussels" },
            r5: { display_name: "Lukas Vincent" },
            ...(withError ? { r0: { username: "Marc Lamy" } } : {}),
        },
        added: [
            {
                key: "n1",
                values: { id: newcomer.id, username: newcomer.username, display_name: newcomer.displayName, city: newcomer.city.name, time_zone: newcomer.city.timeZone, club: newcomer.club },
            },
        ],
        deleted: ["r3"],
    };
}

type Init = {
    /** A field of the row panel to bring into view at the start: the JSON, the long text. */
    focus?: string;
    connection: string;
    table: string;
    where: Where;
    sqlMode: boolean;
    filterOpen: boolean;
    edits: Edits;
    cursor: Cursor | null;
    open: boolean;
    viewer: boolean;
    review: boolean;
    error: boolean;
    follow: boolean;
    refusal: boolean;
};

function initial(state: string | null): Init {
    const base: Init = { connection: "pg-local", table: "public.profiles", where: [], sqlMode: false, filterOpen: false, edits: noEdits, cursor: { key: people0, column: "display_name" }, open: true, viewer: false, review: false, error: false, follow: false, refusal: false };
    const paris: Where = [
        [
            { id: "f1", column: "city", op: "=", value: "Paris" },
            { id: "f2", column: "club", op: "is not null", value: "" },
        ],
    ];
    switch (state) {
        case "filter":
            return { ...base, where: paris, filterOpen: true, cursor: null, open: false };
        case "filter-sql":
            return { ...base, where: paris, filterOpen: true, sqlMode: true, cursor: null, open: false };
        case "edits":
            return { ...base, edits: presetEdits(false), cursor: { key: "r1", column: "city" } };
        case "review":
            return { ...base, edits: presetEdits(false), cursor: { key: "r1", column: "city" }, review: true };
        case "error":
            return { ...base, edits: presetEdits(true), cursor: { key: people0, column: "username" }, review: true, error: true };
        case "images":
            return { ...base, table: "public.group_images", cursor: { key: "r0", column: "thumbnail" } };
        case "viewer":
            return { ...base, table: "public.group_images", cursor: { key: "r0", column: "thumbnail" }, viewer: true };
        case "json":
            return { ...base, cursor: { key: people0, column: "preferences" }, focus: "preferences" };
        case "longtext":
            return { ...base, cursor: { key: "r29", column: "bio" }, focus: "bio" };
        case "fk":
            return { ...base, table: "public.fights", cursor: { key: "r0", column: "created_by" }, follow: true };
        case "readonly":
            return { ...base, table: "public.webhook_events_log", cursor: { key: "r1", column: "aspect_type" }, refusal: true, open: false };
        case "production":
            return { ...base, connection: "pg-prod" };
        case "row":
        default:
            return base;
    }
}

export function useRowsModel({ state, autoOpen, openAtStart = true, start }: { state: string | null; autoOpen: boolean; /** Without a state asked, the row starts open. */ openAtStart?: boolean; /** The cell a variant starts on, when no state is asked. */ start?: Cursor }) {
    const nav = useDataNav();
    const init = useMemo(() => {
        const value = initial(state);
        return state === null && start ? { ...value, cursor: start } : value;
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [state]);
    const [connection, setConnectionId] = useState(init.connection);
    const [tableKey, setTableKey] = useState(init.table);
    const [view, setView] = useState<"rows" | "sql">("rows");
    const [applied, setApplied] = useState<Where>(init.where);
    const [draft, setDraft] = useState<Condition[]>(init.where[0] ?? []);
    const [sqlMode, setSqlModeState] = useState(init.sqlMode);
    const [sqlText, setSqlText] = useState(() => (init.sqlMode ? whereSql(tableById.get(init.table) as PgTable, init.where) : ""));
    const [sqlError, setSqlError] = useState<string | null>(null);
    const [filterOpen, setFilterOpen] = useState(init.filterOpen);
    const [sort, setSort] = useState<Sort>(null);
    const [limit, setLimit] = useState(PAGE);
    const [loadingMore, setLoadingMore] = useState(false);
    const [exact, setExact] = useState<number | "counting" | null>(null);
    const [allEdits, setAllEdits] = useState<Record<string, Edits>>(() => ({ [init.table]: init.edits }));
    const [history, setHistory] = useState<Record<string, Edits[]>>({});
    const [committed, setCommitted] = useState<Record<string, Edits>>({});
    const [cursor, setCursor] = useState<Cursor | null>(init.cursor);
    const [selected, setSelected] = useState<string[]>(init.cursor ? [init.cursor.key] : []);
    const cursorRef = useRef(cursor);
    cursorRef.current = cursor;
    const setOpen = useCallback((on: boolean) => setOpenKey(on ? cursorRef.current?.key ?? null : null), []);
    // The row open on the right (or unfolded): which one, so a variant can keep it while the cursor moves on.
    const [openKey, setOpenKey] = useState<string | null>(init.open && (openAtStart || state !== null) ? init.cursor?.key ?? null : null);
    const open = openKey !== null;
    const [viewer, setViewer] = useState(init.viewer);
    const [followed, setFollowed] = useState<Followed[]>([]);
    const [editing, setEditing] = useState<Cursor | null>(null);
    const [notice, setNotice] = useState<{ text: string; key?: string; column?: string } | null>(null);
    const [review, setReview] = useState(init.review);
    const [sending, setSending] = useState(false);
    const [sendError, setSendError] = useState<SendError | null>(null);
    const [prodEdits, setProdEdits] = useState(false);
    const [askingProd, setAskingProd] = useState(false);
    const [focusField, setFocusField] = useState<{ column: string; at: number; /** Put the caret in it, to edit. */ edit?: boolean } | null>(init.focus ? { column: init.focus, at: 1 } : null);
    const newCounter = useRef(1);
    const timers = useRef<ReturnType<typeof setTimeout>[]>([]);
    const later = useCallback((ms: number, run: () => void) => {
        timers.current.push(setTimeout(run, ms));
    }, []);
    useEffect(() => () => timers.current.forEach(clearTimeout), []);

    const table = tableById.get(tableKey) as PgTable;
    const side: Side = sideOf(connection);
    const conn = connectionById.get(connection) ?? connectionById.get("pg-local");
    const production = conn?.tag === "production";
    const tableReason = readOnlyReason(table);
    const readOnly = tableReason ?? (production && !prodEdits ? "Edits are off on Production. Turn them on to change rows." : null);
    const edits = allEdits[tableKey] ?? noEdits;
    const overlay = committed[`${tableKey}:${side}`] ?? noEdits;
    const filtered = applied.some((group) => group.length > 0);

    // The rows: 200 at a time, read through the filter and the sort, with what was saved on top ----------------------
    const result = useMemo(() => {
        const apply = (entries: Entry[]) =>
            entries.filter((entry) => !overlay.deleted.includes(entry.key)).map((entry) => (overlay.changed[entry.key] ? { key: entry.key, row: { ...entry.row, ...overlay.changed[entry.key] } } : entry));
        const saved = overlay.added.map((added) => ({ key: added.key, row: added.values }));
        if (!filtered && !sort) {
            const entries = apply(readRows(table, side, limit));
            return { entries: [...saved, ...entries], more: limit < readableRows(table, side), matched: null as number | null };
        }
        const all = sortEntries(table, apply(allRows(table, side)).filter((entry) => rowMatches(table, entry.row, applied)), sort);
        return { entries: [...saved.filter((entry) => rowMatches(table, entry.row, applied)), ...all.slice(0, limit)], more: all.length > limit, matched: Math.round(all.length * sampleScale(table, side)) };
    }, [table, side, limit, filtered, sort, applied, overlay]);

    const baseByKey = useMemo(() => new Map(result.entries.map((entry) => [entry.key, entry.row])), [result.entries]);
    const original = useCallback((key: string) => baseByKey.get(key), [baseByKey]);

    const entries: GridEntry[] = useMemo(() => {
        const fresh: GridEntry[] = edits.added.map((added) => ({ key: added.key, row: added.values, base: null, status: "new", changed: new Set(Object.keys(added.values)) }));
        const rows: GridEntry[] = result.entries.map((entry) => {
            const change = edits.changed[entry.key];
            const deleted = edits.deleted.includes(entry.key);
            return {
                key: entry.key,
                row: change ? { ...entry.row, ...change } : entry.row,
                base: entry.row,
                status: deleted ? "deleted" : change ? "changed" : null,
                changed: new Set(change ? Object.keys(change) : []),
            };
        });
        return [...fresh, ...rows];
    }, [edits, result.entries]);
    const entryByKey = useMemo(() => new Map(entries.map((entry) => [entry.key, entry])), [entries]);
    const statements = useMemo(() => editStatements(table, edits, original), [table, edits, original]);
    const changes = editCount(edits);

    // The error of the "error" screenshot, as the transaction would give it.
    useEffect(() => {
        if (!init.error) return;
        setSendError(transactionRefusal(tableById.get(init.table) as PgTable, init.edits, (key) => readRows(tableById.get(init.table) as PgTable, "local", 400).find((entry) => entry.key === key)?.row));
    }, [init]);

    // A foreign key followed from the first screen of "fk".
    useEffect(() => {
        if (!init.follow) return;
        const fights = tableById.get(init.table) as PgTable;
        const row = readRows(fights, "local", 1)[0]?.row;
        const target = targetOf("profiles");
        const found = row && target ? findRow(target, "id", row.created_by, "local") : null;
        if (found && target) setFollowed([{ table: target, entry: found, via: "created_by" }]);
    }, [init]);

    useEffect(() => {
        if (init.refusal) setNotice({ text: readOnlyReason(tableById.get(init.table) as PgTable) ?? "", key: init.cursor?.key, column: init.cursor?.column });
    }, [init]);

    // Notices go away by themselves, except the one a screenshot asked for.
    const refuse = useCallback(
        (text: string, at?: Cursor) => {
            setNotice({ text, key: at?.key, column: at?.column });
            later(4500, () => setNotice((current) => (current?.text === text ? null : current)));
        },
        [later],
    );

    // Edits, with their undo ---------------------------------------------------------------------------------------------
    const commitEdits = useCallback(
        (next: (current: Edits) => Edits) => {
            setAllEdits((all) => {
                const current = all[tableKey] ?? noEdits;
                const updated = next(current);
                if (updated === current) return all;
                setHistory((past) => ({ ...past, [tableKey]: [...(past[tableKey] ?? []), current].slice(-100) }));
                return { ...all, [tableKey]: updated };
            });
            setSendError(null);
        },
        [tableKey],
    );

    const setCell = useCallback(
        (key: string, column: string, value: Cell) => {
            commitEdits((current) => {
                const added = current.added.find((row) => row.key === key);
                if (added) return { ...current, added: current.added.map((row) => (row.key === key ? { ...row, values: { ...row.values, [column]: value } } : row)) };
                const base = baseByKey.get(key);
                if (!base) return current;
                const before = { ...(current.changed[key] ?? {}) };
                const same = JSON.stringify(base[column]) === JSON.stringify(value);
                if (same) delete before[column];
                else before[column] = value;
                if (JSON.stringify(before) === JSON.stringify(current.changed[key] ?? {})) return current;
                const changed = { ...current.changed };
                if (Object.keys(before).length) changed[key] = before;
                else delete changed[key];
                return { ...current, changed };
            });
        },
        [commitEdits, baseByKey],
    );

    const firstColumn = table.columns.find((column) => !column.default && !column.nullable)?.name ?? table.columns[0].name;

    const addRow = useCallback(() => {
        if (readOnly) return refuse(readOnly);
        const key = `n${++newCounter.current}`;
        commitEdits((current) => ({ ...current, added: [{ key, values: {} }, ...current.added] }));
        setCursor({ key, column: firstColumn });
        setSelected([key]);
        setEditing({ key, column: firstColumn });
        setViewer(false);
        setFollowed([]);
    }, [readOnly, refuse, commitEdits, firstColumn]);

    const deleteRows = useCallback(
        (keys: string[]) => {
            if (readOnly) return refuse(readOnly, cursor ?? undefined);
            if (!keys.length) return;
            commitEdits((current) => {
                const fresh = new Set(current.added.map((row) => row.key));
                const old = keys.filter((key) => !fresh.has(key));
                const allDeleted = old.length > 0 && old.every((key) => current.deleted.includes(key));
                return {
                    ...current,
                    added: current.added.filter((row) => !keys.includes(row.key)),
                    deleted: allDeleted ? current.deleted.filter((key) => !old.includes(key)) : [...new Set([...current.deleted, ...old])],
                };
            });
        },
        [readOnly, refuse, commitEdits, cursor],
    );

    const undo = useCallback(() => {
        const past = history[tableKey] ?? [];
        if (!past.length) return say("Nothing to undo");
        const previous = past[past.length - 1];
        setHistory((all) => ({ ...all, [tableKey]: past.slice(0, -1) }));
        setAllEdits((all) => ({ ...all, [tableKey]: previous }));
        setSendError(null);
        setEditing(null);
    }, [history, tableKey]);

    const discard = useCallback(() => {
        commitEdits(() => noEdits);
        setReview(false);
    }, [commitEdits]);

    const send = useCallback(() => {
        if (!changes || sending) return;
        setSending(true);
        later(520, () => {
            setSending(false);
            const refused = transactionRefusal(table, edits, original);
            if (refused) {
                setSendError(refused);
                setReview(true);
                return;
            }
            const saved = changes;
            setCommitted((all) => {
                const key = `${tableKey}:${side}`;
                const before = all[key] ?? noEdits;
                const changed = { ...before.changed };
                for (const [rowKey, values] of Object.entries(edits.changed)) changed[rowKey] = { ...(changed[rowKey] ?? {}), ...values };
                return { ...all, [key]: { changed, added: [...edits.added.map((row) => ({ key: `s${row.key}`, values: row.values })), ...before.added], deleted: [...before.deleted, ...edits.deleted] } };
            });
            setAllEdits((all) => ({ ...all, [tableKey]: noEdits }));
            setHistory((all) => ({ ...all, [tableKey]: [] }));
            setReview(false);
            setSendError(null);
            setEditing(null);
            if (cursor && (edits.deleted.includes(cursor.key) || cursor.key.startsWith("n"))) setCursor(null);
            say(`Saved ${saved} ${saved === 1 ? "change" : "changes"} in one transaction`);
        });
    }, [changes, sending, later, table, edits, original, tableKey, side, cursor]);

    /** cmd-S: Local sends at once; Production and an open review show the SQL first, then send. */
    const requestSend = useCallback(() => {
        if (!changes) return say("No changes to send");
        if (review) return send();
        if (production) return setReview(true);
        send();
    }, [changes, review, production, send]);

    // Selection and the row on the right ------------------------------------------------------------------------------------
    const select = useCallback(
        (key: string, column: string, how: "single" | "toggle" | "range" = "single") => {
            setCursor({ key, column });
            setEditing((current) => (current && (current.key !== key || current.column !== column) ? null : current));
            setFollowed([]);
            if (how === "toggle") setSelected((keys) => (keys.includes(key) ? keys.filter((item) => item !== key) : [...keys, key]));
            else if (how === "range" && cursor) {
                const from = entries.findIndex((entry) => entry.key === cursor.key);
                const to = entries.findIndex((entry) => entry.key === key);
                const [low, high] = from < to ? [from, to] : [to, from];
                setSelected(entries.slice(low, high + 1).map((entry) => entry.key));
            } else setSelected([key]);
            if (autoOpen) setOpenKey(key);
        },
        [autoOpen, cursor, entries],
    );

    /** A click on a JSON, long text or file cell opens it in full on the right (12.2, 16.4). */
    const reveal = useCallback(
        (key: string, column: string) => {
            select(key, column);
            setOpenKey(key);
            setFocusField({ column, at: Date.now() });
            const value = entryByKey.get(key)?.row[column];
            const columnDef = table.columns.find((item) => item.name === column);
            if (columnDef && value !== undefined && fileIn(value, columnDef)?.base64) setViewer(true);
        },
        [select, entryByKey, table],
    );

    const moveCursor = useCallback(
        (rows: number, columns: number) => {
            if (!entries.length) return;
            const names = table.columns.map((column) => column.name);
            const rowIndex = Math.max(0, entries.findIndex((entry) => entry.key === cursor?.key));
            const columnIndex = Math.max(0, names.indexOf(cursor?.column ?? names[0]));
            const nextRow = Math.min(entries.length - 1, Math.max(0, rowIndex + rows));
            const nextColumn = Math.min(names.length - 1, Math.max(0, columnIndex + columns));
            select(entries[nextRow].key, names[nextColumn]);
        },
        [entries, table, cursor, select],
    );

    const startEdit = useCallback(
        (at: Cursor) => {
            if (readOnly) return refuse(readOnly, at);
            const column = table.columns.find((item) => item.name === at.column);
            const entry = entryByKey.get(at.key);
            if (!column || !entry) return;
            if (entry.status === "deleted") return refuse("This row is marked for deletion. Press cmd-Z to bring it back.", at);
            if (column.type === "boolean") return setCell(at.key, at.column, !(entry.row[at.column] === true));
            if (column.type === "jsonb" || column.holds === "base64-image" || column.holds === "vector") {
                setOpenKey(at.key);
                setViewer(false);
                setFocusField({ column: at.column, at: Date.now(), edit: true });
                return;
            }
            setEditing(at);
        },
        [readOnly, refuse, table, entryByKey, setCell],
    );

    const follow = useCallback(
        (column: string, value: Cell, fromRow = true, fromKey?: string) => {
            const def = (followed.length && !fromRow ? followed[followed.length - 1].table : table).columns.find((item) => item.name === column);
            const ref = def?.references;
            const target = ref ? targetOf(ref.table) : undefined;
            if (!ref || !target) return;
            const found = findRow(target, ref.column, value, side);
            if (!found) return say(`No ${target.name} row has ${ref.column} ${String(value)}`);
            setFollowed((stack) => [...(fromRow ? [] : stack), { table: target, entry: found, via: column }]);
            setOpenKey((current) => fromKey ?? current ?? cursorRef.current?.key ?? null);
            setViewer(false);
        },
        [table, side, followed],
    );

    // Tables, connections, filters ---------------------------------------------------------------------------------------
    const resetView = useCallback(() => {
        setSort(null);
        setLimit(PAGE);
        setExact(null);
        setCursor(null);
        setSelected([]);
        setFollowed([]);
        setEditing(null);
        setViewer(false);
        setNotice(null);
        setSendError(null);
        setReview(false);
        setView("rows");
        setOpen(false);
    }, []);

    const openTable = useCallback(
        (key: string, where: Where = []) => {
            if (!tableById.has(key)) return;
            setTableKey(key);
            setApplied(where);
            setDraft(where[0] ?? []);
            setSqlModeState(false);
            setSqlText("");
            setSqlError(null);
            setFilterOpen(where.length > 0);
            resetView();
        },
        [resetView],
    );

    const setConnection = useCallback(
        (id: string) => {
            const target = connectionById.get(id);
            if (!target) return;
            if (target.state.kind !== "connected" || target.kind !== "postgres") return nav.open("home");
            setConnectionId(id);
            setProdEdits(false);
            resetView();
        },
        [nav, resetView],
    );

    const newCondition = useCallback((): Condition => ({ id: `c${Date.now()}${Math.round(Math.random() * 1000)}`, column: table.columns[1]?.name ?? table.columns[0].name, op: "=", value: "" }), [table]);

    const openFilter = useCallback(() => {
        setFilterOpen(true);
        setDraft((rows) => (rows.length ? rows : [newCondition()]));
    }, [newCondition]);

    const applyFilter = useCallback(
        (rows?: Condition[]) => {
            const conditions = rows ?? draft;
            setApplied(conditions.length ? [conditions] : []);
            setLimit(PAGE);
            setExact(null);
        },
        [draft],
    );

    const setSqlMode = useCallback(
        (on: boolean) => {
            if (on) {
                setSqlText(whereSql(table, draft.length ? [draft] : applied) || "WHERE ");
                setSqlError(null);
                setSqlModeState(true);
                return;
            }
            const parsed = parseWhere(table, sqlText);
            if ("error" in parsed) return setSqlError(parsed.error);
            if (parsed.where.length > 1) return setSqlError("This WHERE has OR, so it stays as SQL.");
            setDraft(parsed.where[0] ?? []);
            setSqlError(null);
            setSqlModeState(false);
        },
        [table, draft, applied, sqlText],
    );

    const applySql = useCallback(() => {
        const parsed = parseWhere(table, sqlText);
        if ("error" in parsed) return setSqlError(parsed.error);
        setSqlError(null);
        setApplied(parsed.where);
        setLimit(PAGE);
        setExact(null);
    }, [table, sqlText]);

    const clearFilter = useCallback(() => {
        setApplied([]);
        setDraft([]);
        setSqlText("");
        setSqlError(null);
        setSqlModeState(false);
        setFilterOpen(false);
        setLimit(PAGE);
        setExact(null);
    }, []);

    /** "12 fights" in the row panel: that table, filtered to the rows that point here. */
    const openPointer = useCallback(
        (target: PgTable, column: string, value: Cell) => openTable(tableId(target), [[{ id: `p${column}`, column, op: "=", value: String(value) }]]),
        [openTable],
    );

    const toggleSort = useCallback((key: string) => {
        setSort((current) => (!current || current.key !== key ? { key, dir: "asc" } : current.dir === "asc" ? { key, dir: "desc" } : null));
        setLimit(PAGE);
    }, []);

    const loadMore = useCallback(() => {
        if (!result.more || loadingMore) return;
        setLoadingMore(true);
        later(280, () => {
            setLimit((value) => value + PAGE);
            setLoadingMore(false);
        });
    }, [result.more, loadingMore, later]);

    const count = useCallback(() => {
        setExact("counting");
        const big = table.estimate[side] > 20_000;
        later(big ? 1_600 : 520, () => {
            if (filtered) setExact(result.matched ?? 0);
            else setExact(Math.round(allRows(table, side).length * sampleScale(table, side)) + overlay.added.length - overlay.deleted.length);
        });
    }, [table, side, filtered, result.matched, later, overlay]);

    // Export (12.2) and Send to agent (12.4) -------------------------------------------------------------------------------
    const shownRows = useMemo(() => entries.filter((entry) => entry.status !== "new").map((entry) => entry.base ?? entry.row), [entries]);
    const selectedRows = useMemo(() => selected.map((key) => entryByKey.get(key)).filter((entry): entry is GridEntry => !!entry).map((entry) => entry.row), [selected, entryByKey]);
    const exportRows = useCallback(
        (kind: "csv" | "json" | "markdown") => {
            const rows = shownRows;
            if (kind === "markdown") {
                const text = toMarkdown(table.columns, rows);
                void navigator.clipboard?.writeText(text).catch((error: unknown) => console.warn("Copy failed", error));
                return say(`Copied ${rows.length} rows as a Markdown table`);
            }
            const body = kind === "csv" ? toCsv(table.columns, rows) : toJson(rows);
            const blob = new Blob([body], { type: kind === "csv" ? "text/csv" : "application/json" });
            const url = URL.createObjectURL(blob);
            const link = document.createElement("a");
            link.href = url;
            link.download = `${table.name}.${kind}`;
            link.click();
            later(1000, () => URL.revokeObjectURL(url));
            say(`Exported ${rows.length} rows as ${kind.toUpperCase()}`);
        },
        [shownRows, table, later],
    );
    const agentTag = useCallback(() => {
        const rows = selectedRows.length ? selectedRows.length : shownRows.length;
        return { kind: "rows" as const, label: `${table.name}: ${rows} ${rows === 1 ? "row" : "rows"}`, detail: `As a Markdown table, from ${production ? "Production" : "Local"}` };
    }, [selectedRows, shownRows, table, production]);

    // Keys of the whole page: cmd-F, cmd-Z, cmd-S ------------------------------------------------------------------------
    const keys = useRef({ openFilter, undo, requestSend });
    keys.current = { openFilter, undo, requestSend };
    const root = useRef<HTMLDivElement>(null);
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if (!(event.metaKey || event.ctrlKey) || event.altKey) return;
            const target = event.target as HTMLElement | null;
            // The page, the body (nothing focused), or the review sheet, which is drawn outside the page.
            const inside = !!target && (target === document.body || !!root.current?.contains(target) || !!target.closest('[role="dialog"]'));
            if (!inside) return;
            const typing = !!target && (target.tagName === "INPUT" || target.tagName === "TEXTAREA");
            const key = event.key.toLowerCase();
            if (key === "s") {
                event.preventDefault();
                keys.current.requestSend();
            } else if (key === "z" && !event.shiftKey && !typing) {
                event.preventDefault();
                keys.current.undo();
            } else if (key === "f") {
                event.preventDefault();
                keys.current.openFilter();
            }
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, []);

    const cursorEntry = cursor ? entryByKey.get(cursor.key) ?? null : null;

    return {
        root,
        state,
        connection,
        conn,
        production,
        side,
        table,
        tableKey,
        enums: pgEnums,
        view,
        setView,
        readOnly,
        tableReason,
        prodEdits,
        askingProd,
        setAskingProd,
        turnOnEdits: () => {
            setProdEdits(true);
            setAskingProd(false);
            say("Edits are on for Production until this screen closes");
        },
        // rows
        entries,
        entryByKey,
        more: result.more,
        matched: result.matched,
        filtered,
        loadingMore,
        loadMore,
        exact,
        count,
        sort,
        toggleSort,
        // filter
        filterOpen,
        setFilterOpen,
        openFilter,
        draft,
        setDraft,
        newCondition,
        applied,
        applyFilter,
        sqlMode,
        setSqlMode,
        sqlText,
        setSqlText,
        sqlError,
        applySql,
        clearFilter,
        // selection and the right side
        cursor,
        cursorEntry,
        selected,
        select,
        reveal,
        moveCursor,
        open,
        openKey,
        setOpen,
        openRow: setOpenKey,
        viewer,
        setViewer,
        followed,
        follow,
        back: () => setFollowed((stack) => stack.slice(0, -1)),
        focusField,
        setFocusField,
        // edits
        edits,
        changes,
        statements,
        editing,
        setEditing,
        startEdit,
        setCell,
        addRow,
        deleteRows,
        undo,
        canUndo: (history[tableKey] ?? []).length > 0,
        discard,
        review,
        setReview,
        sending,
        sendError,
        send,
        requestSend,
        notice,
        setNotice,
        refuse,
        // tables
        openTable,
        openPointer,
        setConnection,
        nav,
        // out
        exportRows,
        agentTag,
        shownCount: shownRows.length,
        selectedCount: selectedRows.length,
    };
}

export type RowsModel = ReturnType<typeof useRowsModel>;
const ModelContext = createContext<RowsModel | null>(null);
export const RowsProvider = ModelContext.Provider;
export function useRows(): RowsModel {
    const model = useContext(ModelContext);
    if (!model) throw new Error("useRows is used outside RowsProvider");
    return model;
}
