"use client";

// The state of the Redis keys page, the same for its five variants: the walk, the filter, the tree, the open key,
// the edits waiting for cmd-S, and the sheets. A variant only draws it, so flipping variants keeps your place.

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { say, useNow } from "../../kit";
import { scanKeys, type Connection, type RedisType, type RedisValue } from "../../data";
import {
    BATCH,
    PAGE,
    STRETCH,
    addKey,
    applyEdits,
    baseValue,
    dbTotal,
    foldersOf,
    globToRegExp,
    isDeleted,
    loadedOf,
    localRedis,
    moreOf,
    newFolder,
    patternOf,
    readBatch,
    removeKey,
    splitter,
    sameTarget,
    totalOf,
    upstash,
    type DeleteRule,
    type Edit,
    type Folder,
    type KeyEntry,
    type ViewAs,
} from "./logic";

type Unsaved = Edit extends infer E ? (E extends Edit ? Omit<E, "id"> : never) : never;

export type DeleteSheet = { kind: "delete"; pattern: string; type: RedisType | null; phase: "counting" | "confirm" | "deleting" | "stopped"; read: number; matched: number; deleted: number };
export type Sheet = { kind: "review" } | DeleteSheet | { kind: "empty"; typed: string } | null;

/** What a screenshot state opens, inside a view (a menu, an editor). The views read it once, when they mount. */
export type Opening = { viewAs?: ViewAs; viewAsMenu?: boolean; typeMenu?: boolean; lifetime?: boolean; editField?: string; rename?: boolean };

type Setup = {
    live: boolean;
    readTo: number;
    /** The walk shows as running but holds still, for a screenshot of the tree while it grows. */
    frozen: boolean;
    selected: string | null;
    expanded: string[];
    pattern: string;
    type: RedisType | null;
    editsOn: boolean;
    pending: Unsaved[];
    sheet: "review" | "counting" | "delete" | "deleting" | "empty" | null;
    gone: boolean;
    opening: Opening;
    connection: "upstash" | "local";
};

const session = "session:8f2c1a7e09b44d1c";
const leaderboard = "leaderboard:fight:9a03f1c2";
const standings = "cache:fight:9a03f1c2:standings";

/** Each state a screenshot can ask for (`?state=`), and what it opens. */
function setupOf(state: string | null): Setup {
    const base: Setup = { live: false, readTo: STRETCH, frozen: false, selected: leaderboard, expanded: foldersOf(leaderboard), pattern: "", type: null, editsOn: false, pending: [], sheet: null, gone: false, opening: {}, connection: "upstash" };
    const open = (name: string, extra: Partial<Setup> = {}): Setup => ({ ...base, selected: name, expanded: foldersOf(name), ...extra });
    switch (state) {
        case null:
            return { ...base, live: true, readTo: 0 };
        case "walking":
            return { ...base, readTo: 17_000, frozen: true, expanded: [...foldersOf(leaderboard), "cache:", "cache:fight:"] };
        case "filter":
            return open(standings, { pattern: "cache:fight:*", expanded: [...foldersOf(standings)] });
        case "types":
            return { ...base, opening: { typeMenu: true } };
        case "type":
            return open(leaderboard, { type: "zset", expanded: [...foldersOf(leaderboard), "bull:", "bull:strava-sync:"] });
        case "string":
            return open("cache:fight:9a03f1c2:summary.gz", { opening: { viewAs: "gzip" } });
        case "view-as":
            return open("cache:fight:9a03f1c2:summary.gz", { opening: { viewAs: "hex", viewAsMenu: true } });
        case "image":
            return open("cache:og:fight:9a03f1c2.png");
        case "text":
            return open("cache:profile:2c835484-f3e3-4224-ac1e-89af9ed02560");
        case "lifetime":
            return open("ratelimit:strava:app:15min", { expanded: ["ratelimit:", "ratelimit:strava:", "ratelimit:strava:app:"] });
        case "hash":
            return open(session);
        case "list":
            return open("notify:outbox");
        case "set":
            return open("strava:dedupe:2026-11-15");
        case "zset":
            return open(leaderboard);
        case "stream":
            return open("events:activity");
        case "json":
            return open(standings);
        case "edits-on":
            return open(session, { editsOn: true });
        case "edit":
        case "review":
            return open(session, {
                editsOn: true,
                sheet: state === "review" ? "review" : null,
                pending: [
                    { key: session, op: "hset", field: "app_version", value: "2.9.2 (421)", was: "2.9.1 (418)" },
                    { key: session, op: "hdel", field: "csrf", was: "0f1c8e2a9b7d4e61" },
                    { key: session, op: "hset", field: "push_enabled", value: "true", was: null },
                    { key: session, op: "expire", seconds: 604_800, was: 1_209_311 },
                ],
            });
        case "edit-field":
            return open(session, { editsOn: true, opening: { editField: "device" } });
        case "ttl":
            return open("ratelimit:strava:app:15min", { editsOn: true, expanded: ["ratelimit:", "ratelimit:strava:", "ratelimit:strava:app:"], opening: { lifetime: true } });
        case "rename":
            return open(leaderboard, { editsOn: true, opening: { rename: true } });
        case "counting":
        case "delete":
        case "deleting":
            return open(standings, { pattern: "cache:fight:*", editsOn: true, sheet: state });
        case "empty":
            return { ...base, editsOn: true, sheet: "empty" };
        case "gone":
            return { ...base, gone: true, expanded: ["ratelimit:", "ratelimit:api:"] };
        case "local":
            return { ...base, connection: "local", selected: null };
        default:
            return base;
    }
}

export type Walk = { db: number; cursor: number; target: number; running: boolean };

export function useRedisKeys(state: string | null) {
    const setup = useMemo(() => setupOf(state), [state]);
    const now = useNow(1000);

    // The keys read, by name, the tree they make, and the deleted ones the walk must skip.
    const all = useRef(new Map<string, KeyEntry>());
    const root = useRef<Folder>(newFolder());
    const rules = useRef<Record<number, DeleteRule[]>>({});
    const deletedNames = useRef<Record<number, Set<string>>>({});
    const counters = useRef({ duplicates: 0, deletedSeen: 0, deletedTotal: {} as Record<number, number> });
    const [version, setVersion] = useState(0);
    const bump = useCallback(() => setVersion((value) => value + 1), []);

    const [connectionId, setConnectionId] = useState<"upstash" | "local">(setup.connection);
    const [localStarted, setLocalStarted] = useState<"stopped" | "starting" | "started">("stopped");
    const [walk, setWalk] = useState<Walk>(() => ({ db: 0, cursor: Math.min(setup.readTo, dbTotal(0)), target: setup.live ? STRETCH : setup.readTo, running: setup.live || setup.frozen }));
    const [pattern, setPatternText] = useState(setup.pattern);
    const [type, setTypeState] = useState<RedisType | null>(setup.type);
    const [expanded, setExpanded] = useState(() => new Set(setup.expanded));
    const [selected, setSelected] = useState<string | null>(setup.selected);
    const [editsOn, setEditsOn] = useState(setup.editsOn);
    const nextId = useRef(1);
    const [pending, setPending] = useState<Edit[]>(() => setup.pending.map((edit) => ({ ...edit, id: nextId.current++ }) as Edit));
    const [applied, setApplied] = useState<Edit[]>([]);
    const [loaded, setLoaded] = useState<Record<string, number>>({});
    const [sheet, setSheet] = useState<Sheet>(null);
    const [opening] = useState<Opening>(setup.opening);
    const countJob = useRef<{ cursor: number; matched: number[] } | null>(null);

    const db = walk.db;
    const match = useMemo(() => globToRegExp(patternOf(pattern)), [pattern]);
    const keeps = useCallback((entry: { name: string; type: RedisType }) => (!type || entry.type === type) && match.test(entry.name), [match, type]);
    const keepsRef = useRef(keeps);
    keepsRef.current = keeps;

    /** Reads one batch of SCAN into the tree: duplicates merge, deleted keys stay out. */
    const readOne = useCallback((dbIndex: number, cursor: number) => {
        const rows = readBatch(dbIndex, cursor);
        const readAt = Date.now();
        const dbRules = rules.current[dbIndex] ?? [];
        const names = deletedNames.current[dbIndex] ?? new Set<string>();
        rows.forEach((row, offset) => {
            const entry: KeyEntry = { ...row, at: cursor + offset, readAt };
            if (isDeleted(entry, dbRules, names)) {
                counters.current.deletedSeen++;
                return;
            }
            if (all.current.has(row.name)) {
                counters.current.duplicates++;
                return;
            }
            all.current.set(row.name, entry);
            if (keepsRef.current(entry)) addKey(root.current, entry);
        });
    }, []);

    // The first read: a screenshot state reads its keys at once; the live page walks (below).
    const started = useRef(false);
    if (!started.current) {
        started.current = true;
        const until = Math.min(setup.readTo, dbTotal(0));
        for (let cursor = 0; cursor < until; cursor += BATCH) readOne(0, cursor);
        if (setup.gone) {
            const victim = [...all.current.values()].find((entry) => entry.name.startsWith("ratelimit:api:") && entry.ttl !== null && entry.ttl < 40);
            if (victim) {
                victim.readAt = Date.now() - ((victim.ttl ?? 0) + 12) * 1000;
                setup.selected = victim.name;
            }
        }
    }
    useEffect(() => {
        if (setup.gone && setup.selected) setSelected(setup.selected);
    }, [setup]);

    // The live walk: a batch every 30 ms until the stretch is read.
    useEffect(() => {
        if (!walk.running || setup.frozen) return;
        const id = setTimeout(() => {
            const total = dbTotal(walk.db);
            if (walk.cursor >= total || walk.cursor >= walk.target) {
                setWalk((value) => ({ ...value, running: false }));
                return;
            }
            readOne(walk.db, walk.cursor);
            setWalk((value) => ({ ...value, cursor: Math.min(total, value.cursor + BATCH) }));
            bump();
        }, 30);
        return () => clearTimeout(id);
    }, [walk, readOne, setup.frozen, bump]);

    /** The tree again from the keys read, when the filter changes: the read keys filter at once, the walk goes on. */
    const rebuild = useCallback(() => {
        const next = newFolder();
        for (const entry of all.current.values()) if (keepsRef.current(entry)) addKey(next, entry);
        root.current = next;
        bump();
    }, [bump]);
    const firstFilter = useRef(true);
    useEffect(() => {
        if (firstFilter.current) {
            firstFilter.current = false;
            return;
        }
        rebuild();
    }, [keeps, rebuild]);

    const setPattern = useCallback((text: string) => setPatternText(text), []);
    const setType = useCallback((next: RedisType | null) => setTypeState(next), []);

    const readMore = useCallback(() => setWalk((value) => ({ ...value, target: Math.min(dbTotal(value.db), value.cursor + STRETCH), running: true })), []);
    const stop = useCallback(() => setWalk((value) => ({ ...value, target: value.cursor, running: false })), []);

    const reset = useCallback(
        (dbIndex: number) => {
            all.current = new Map();
            root.current = newFolder();
            counters.current.duplicates = 0;
            counters.current.deletedSeen = 0;
            setSelected(null);
            setExpanded(new Set());
            setLoaded({});
            setWalk({ db: dbIndex, cursor: 0, target: STRETCH, running: true });
            bump();
        },
        [bump],
    );
    const setDb = useCallback((dbIndex: number) => reset(dbIndex), [reset]);

    const toggle = useCallback((path: string, open?: boolean) => {
        setExpanded((set) => {
            const next = new Set(set);
            const want = open ?? !next.has(path);
            if (want) {
                // Opening a folder opens the folders it sits in, so a chain row opens in one click.
                for (const outer of foldersOf(`${path}x`)) next.add(outer);
                next.add(path);
            } else next.delete(path);
            return next;
        });
    }, []);

    const select = useCallback((name: string | null) => {
        setSelected(name);
        if (name) setExpanded((set) => new Set([...set, ...foldersOf(name)]));
    }, []);

    const entryOf = useCallback((name: string | null) => (name ? (all.current.get(name) ?? null) : null), []);
    const remaining = useCallback((entry: KeyEntry) => (entry.ttl === null ? null : Math.max(0, entry.ttl - (now - entry.readAt) / 1000)), [now]);

    /** The value as it shows: the pages loaded so far, with the edits already sent laid over it. */
    const valueOf = useCallback(
        (entry: KeyEntry): RedisValue => {
            const base = baseValue(entry.name, entry.type);
            const first = base.type === "stream" ? base.entries.length : Math.min(totalOf(base), PAGE);
            const want = loaded[entry.name] ?? first;
            const value = want > loadedOf(base) ? moreOf(entry.name, base, loadedOf(base), want - loadedOf(base)) : base;
            return applyEdits(value, applied.filter((edit) => edit.key === entry.name));
        },
        [loaded, applied],
    );
    const loadMore = useCallback(
        (entry: KeyEntry) => {
            const base = baseValue(entry.name, entry.type);
            const step = base.type === "stream" ? base.entries.length : PAGE;
            setLoaded((map) => ({ ...map, [entry.name]: Math.min(totalOf(base), (map[entry.name] ?? (base.type === "stream" ? step : Math.min(totalOf(base), PAGE))) + step) }));
        },
        [],
    );

    // Edits -----------------------------------------------------------------------------------------------------

    const stage = useCallback((edit: Unsaved) => {
        setPending((list) => {
            const others = list.filter((item) => !sameTarget(item, edit as Edit));
            const before = list.find((item) => sameTarget(item, edit as Edit));
            // An edit that puts back what was there before is no edit.
            if (edit.op === "hset" && edit.was === edit.value) return others;
            if (edit.op === "set" && edit.was === edit.value) return others;
            if (edit.op === "lset" && edit.was === edit.value) return others;
            if (edit.op === "zadd" && edit.was === edit.score) return others;
            if (edit.op === "expire" && edit.was === edit.seconds) return others;
            if (before?.op === "hset" && before.was === null && edit.op === "hdel") return others;
            if (before?.op === "sadd" && edit.op === "srem") return others;
            return [...others, { ...edit, id: nextId.current++ } as Edit];
        });
    }, []);
    const unstage = useCallback((id: number) => setPending((list) => list.filter((item) => item.id !== id)), []);
    const undo = useCallback(() => setPending((list) => list.slice(0, -1)), []);
    const discard = useCallback(() => setPending([]), []);

    const send = useCallback(() => {
        if (!pending.length) return;
        const count = pending.length;
        let follow: string | null | undefined;
        for (const edit of pending) {
            const entry = all.current.get(edit.key);
            if (edit.op === "expire" && entry) {
                entry.ttl = edit.seconds;
                entry.readAt = Date.now();
            } else if (edit.op === "rename" && entry) {
                removeKey(root.current, entry);
                all.current.delete(entry.name);
                const moved: KeyEntry = { ...entry, name: edit.to };
                all.current.set(moved.name, moved);
                if (keepsRef.current(moved)) addKey(root.current, moved);
                (deletedNames.current[db] ??= new Set()).add(entry.name);
                if (selected === edit.key) follow = edit.to;
            } else if (edit.op === "unlink" && entry) {
                removeKey(root.current, entry);
                all.current.delete(entry.name);
                (deletedNames.current[db] ??= new Set()).add(entry.name);
                counters.current.deletedSeen++;
                counters.current.deletedTotal[db] = (counters.current.deletedTotal[db] ?? 0) + 1;
                if (selected === edit.key) follow = null;
            }
        }
        setApplied((list) => [...list, ...pending.filter((edit) => edit.op !== "expire" && edit.op !== "rename" && edit.op !== "unlink")]);
        setPending([]);
        setSheet(null);
        if (follow !== undefined) select(follow);
        bump();
        say(`Sent ${count} ${count === 1 ? "change" : "changes"} to ${upstash.name}`);
    }, [pending, db, selected, select, bump]);

    // cmd-S sends, cmd-Z takes back the last edit that waits (12.3).
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if (!(event.metaKey || event.ctrlKey)) return;
            if (event.key === "s" && pending.length) {
                event.preventDefault();
                send();
            } else if (event.key === "z" && pending.length && !(event.target instanceof HTMLInputElement || event.target instanceof HTMLTextAreaElement)) {
                event.preventDefault();
                undo();
            }
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [pending.length, send, undo]);

    // Delete all matching: count first with a walk of every key, then UNLINK in batches (12.6) ----------------------

    const askDeleteMatching = useCallback(() => {
        countJob.current = { cursor: 0, matched: [] };
        setSheet({ kind: "delete", pattern: patternOf(pattern), type, phase: "counting", read: 0, matched: 0, deleted: 0 });
    }, [pattern, type]);

    /** Counts a stretch of the walk for the sheet; returns true when the whole database is read. */
    const countStretch = useCallback(
        (batchesToRead: number, test: (row: { name: string; type: RedisType }) => boolean) => {
            const job = countJob.current;
            if (!job) return true;
            const total = dbTotal(db);
            const dbRules = rules.current[db] ?? [];
            const names = deletedNames.current[db] ?? new Set<string>();
            for (let i = 0; i < batchesToRead && job.cursor < total; i++) {
                // Batches the page already read come from its cache; the rest are read and let go, to keep memory low.
                const rows = job.cursor < walk.cursor ? readBatch(db, job.cursor) : scanKeys(job.cursor, BATCH, db).keys;
                rows.forEach((row, offset) => {
                    const at = job.cursor + offset;
                    if (!isDeleted({ ...row, at }, dbRules, names) && test(row)) job.matched.push(at);
                });
                job.cursor = Math.min(total, job.cursor + BATCH);
            }
            return job.cursor >= total;
        },
        [db, walk.cursor],
    );

    /** Takes the deleted keys out of the tree and out of every later walk. `below` is where a stop left the walk. */
    const finishDelete = useCallback(
        (job: DeleteSheet, below: number) => {
            const rule: DeleteRule = { match: globToRegExp(job.pattern), type: job.type, below };
            (rules.current[db] ??= []).push(rule);
            let gone = 0;
            for (const entry of [...all.current.values()]) {
                if (isDeleted(entry, [rule], new Set())) {
                    removeKey(root.current, entry);
                    all.current.delete(entry.name);
                    gone++;
                }
            }
            counters.current.deletedSeen += gone;
            counters.current.deletedTotal[db] = (counters.current.deletedTotal[db] ?? 0) + job.deleted;
            if (selected && !all.current.has(selected)) setSelected(null);
            setPending((list) => list.filter((edit) => all.current.has(edit.key)));
            countJob.current = null;
            bump();
            if (below === Infinity) {
                setSheet(null);
                say(`Deleted ${job.deleted.toLocaleString("en-US")} keys matching ${job.pattern}`);
            } else setSheet({ ...job, phase: "stopped" });
        },
        [db, selected, bump],
    );

    const deleting = sheet?.kind === "delete" ? sheet : null;
    // A screenshot of the count or of the deletes holds the sheet still.
    const stillSheet = setup.sheet === "counting" || setup.sheet === "deleting";
    useEffect(() => {
        if (!deleting || stillSheet) return;
        const test = (row: { name: string; type: RedisType }) => (!deleting.type || row.type === deleting.type) && globToRegExp(deleting.pattern).test(row.name);
        if (deleting.phase === "counting") {
            const id = setTimeout(() => {
                const done = countStretch(16, test);
                const job = countJob.current;
                if (!job) return;
                setSheet({ ...deleting, read: job.cursor, matched: job.matched.length, phase: done ? "confirm" : "counting" });
            }, 16);
            return () => clearTimeout(id);
        }
        if (deleting.phase === "deleting") {
            if (deleting.deleted >= deleting.matched) {
                finishDelete(deleting, Infinity);
                return;
            }
            const id = setTimeout(() => setSheet({ ...deleting, deleted: Math.min(deleting.matched, deleting.deleted + 4 * BATCH) }), 70);
            return () => clearTimeout(id);
        }
    }, [deleting, countStretch, finishDelete, stillSheet]);

    const confirmDelete = useCallback(() => {
        if (deleting?.phase === "confirm") setSheet({ ...deleting, phase: "deleting", deleted: 0 });
    }, [deleting]);
    const stopDelete = useCallback(() => {
        const job = countJob.current;
        if (deleting?.phase !== "deleting" || !job) return;
        finishDelete(deleting, job.matched[deleting.deleted] ?? Infinity);
    }, [deleting, finishDelete]);

    /** Empties the database after its name is typed. Refused on Production (12.6). */
    const emptyDb = useCallback(() => {
        const total = dbTotal(db) - (counters.current.deletedTotal[db] ?? 0);
        (rules.current[db] ??= []).push({ match: /^/, type: null, below: Infinity });
        counters.current.deletedSeen += all.current.size;
        counters.current.deletedTotal[db] = dbTotal(db);
        all.current = new Map();
        root.current = newFolder();
        setSelected(null);
        setPending([]);
        setSheet(null);
        setWalk((value) => ({ ...value, cursor: dbTotal(db), target: dbTotal(db), running: false }));
        bump();
        say(`Emptied db${db}: ${total.toLocaleString("en-US")} keys deleted`);
    }, [db, bump]);

    // The sheets a screenshot asks for, set up once the keys are read.
    const sheetDone = useRef(false);
    useEffect(() => {
        if (sheetDone.current || !setup.sheet) return;
        sheetDone.current = true;
        if (setup.sheet === "review") setSheet({ kind: "review" });
        else if (setup.sheet === "empty") setSheet({ kind: "empty", typed: "db" });
        else {
            const job = { cursor: 0, matched: [] as number[] };
            countJob.current = job;
            const test = (row: { name: string; type: RedisType }) => match.test(row.name);
            const read = setup.sheet === "counting" ? 412_000 : dbTotal(0);
            for (let cursor = 0; cursor < read; cursor += BATCH) {
                scanKeys(cursor, BATCH, 0).keys.forEach((row, offset) => {
                    if (test(row)) job.matched.push(cursor + offset);
                });
                job.cursor = Math.min(dbTotal(0), cursor + BATCH);
            }
            const phase = setup.sheet === "counting" ? "counting" : setup.sheet === "delete" ? "confirm" : "deleting";
            setSheet({ kind: "delete", pattern: patternOf(pattern), type, phase, read: job.cursor, matched: job.matched.length, deleted: setup.sheet === "deleting" ? 48_000 : 0 });
        }
    }, [setup, match, pattern, type]);

    // What the walk line says --------------------------------------------------------------------------------------

    const deletedTotal = counters.current.deletedTotal[db] ?? 0;
    const total = Math.max(0, dbTotal(db) - deletedTotal);
    const read = Math.max(0, Math.min(total, walk.cursor - counters.current.deletedSeen));
    const filtering = pattern.trim() !== "" || type !== null;
    const connection: Connection = connectionId === "local" ? localRedis : upstash;

    return {
        version,
        now,
        connection,
        connectionId,
        setConnectionId,
        localStarted,
        startLocal: () => {
            setLocalStarted("starting");
            say(`Running ${localRedis.state.kind === "not-running" ? localRedis.state.command : "the service"} on Home Mac`);
            setTimeout(() => setLocalStarted("started"), 1400);
        },
        db,
        setDb,
        read,
        total,
        running: walk.running,
        done: walk.cursor >= dbTotal(db),
        readMore,
        stop,
        duplicates: counters.current.duplicates,
        pattern,
        setPattern,
        type,
        setType,
        filtering,
        matching: root.current.count,
        root: root.current,
        expanded,
        toggle,
        selected,
        select,
        entryOf,
        remaining,
        valueOf,
        loadMore,
        editsOn,
        setEditsOn: (on: boolean) => {
            setEditsOn(on);
            if (!on) setPending([]);
            say(on ? `Edits on for ${upstash.name}. They wait for cmd-S.` : `Edits off. ${upstash.name} is read only again.`);
        },
        pending,
        stage,
        unstage,
        undo,
        discard,
        send,
        sheet,
        setSheet,
        askDeleteMatching,
        confirmDelete,
        stopDelete,
        emptyDb,
        opening,
        shot: state,
    };
}

export type RedisKeys = ReturnType<typeof useRedisKeys>;
