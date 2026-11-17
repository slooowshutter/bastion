"use client";

// The state of the Redis server page, shared by its five variants: the connection, the facts read with INFO, the walk
// of "Find big keys", Pub/Sub, MONITOR and the console. A variant only draws it.

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { redisConsoleHistory, type RedisKeyRow } from "../../data";
import {
    NOW_MS,
    globTest,
    isPattern,
    localKeys,
    monitorEntry,
    published,
    runLine,
    sampleLines,
    serverFacts,
    walkSeconds,
    walkStep,
    type ConnId,
    type ConsoleWorld,
    type MonitorLine,
    type Outcome,
    type PubMessage,
    type ServerFacts,
} from "./logic";

export type LiveView = "pubsub" | "monitor" | "console";

export type WalkState = { status: "idle" | "walking" | "stopped" | "done"; read: number; total: number; top: RedisKeyRow[]; ms: number };
export type Walk = WalkState & { start: () => void; stop: () => void; resume: () => void };

export type Sub = { text: string; pattern: boolean; since: number };
export type PubSub = {
    subs: Sub[];
    add: (text: string) => void;
    remove: (text: string) => void;
    /** What is on screen: frozen while paused. */
    shown: PubMessage[];
    /** Messages that came while paused. */
    waiting: number;
    total: number;
    paused: boolean;
    setPaused: (paused: boolean) => void;
    clear: () => void;
    perMinute: number;
    /** When the first of the subscriptions started, in the content's time. */
    since: number;
};

export type Monitor = {
    running: boolean;
    start: () => void;
    stop: () => void;
    shown: MonitorLine[];
    waiting: number;
    total: number;
    paused: boolean;
    setPaused: (paused: boolean) => void;
    clear: () => void;
    filter: string;
    setFilter: (text: string) => void;
    perSecond: number;
};

export type ConsoleEntry = { id: number; line: string; at: number; outcome: Outcome };
export type Ask = Extract<Outcome, { kind: "ask" }>;
export type Console = {
    entries: ConsoleEntry[];
    history: string[];
    run: (line: string) => void;
    clear: () => void;
    ask: Ask | null;
    answer: (choice: "confirm" | "alternative" | "cancel") => void;
    input: string;
    setInput: (text: string) => void;
};

export type Model = {
    conn: ConnId;
    setConn: (id: ConnId) => void;
    local: "off" | "starting" | "on";
    startLocal: () => void;
    /** Null while the Local server is not running. */
    facts: ServerFacts | null;
    walk: Walk;
    pubsub: PubSub;
    monitor: Monitor;
    console: Console;
    view: LiveView;
    setView: (view: LiveView) => void;
    /** The time of the content now: data.ts's "now" plus what has passed since the page opened. */
    clockNow: number;
    /** The state asked by the URL, for the variant's own layout (a view open, a row picked). */
    shot: string | null;
};

const prefillMs = 26_000;
const tickMs = 250;

/** The state a screenshot asks for, read once when the page opens. */
function initialOf(shot: string | null, variant: string) {
    const local = shot === "monitor" || shot === "local-console";
    return {
        conn: (local || shot === "local-off" ? "redis-local" : "redis-upstash") as ConnId,
        local: (local ? "on" : "off") as "off" | "starting" | "on",
        view: (shot === "monitor" || shot === "monitor-refused" ? "monitor" : shot?.startsWith("console") || shot === "local-console" || (variant === "d" && shot !== "pubsub") ? "console" : "pubsub") as LiveView,
        listening: shot === null || shot === "pubsub" || shot === "bigkeys" || shot === "bigkeys-walking" || shot === "slowlog",
    };
}

export function useRedisModel(shot: string | null, variant = "a"): Model {
    const first = useMemo(() => initialOf(shot, variant), [shot, variant]);
    const [openedAt] = useState(() => Date.now());
    const [now, setNow] = useState(openedAt);
    const [conn, setConnState] = useState<ConnId>(first.conn);
    const [local, setLocal] = useState(first.local);
    const [localSince, setLocalSince] = useState(openedAt - (first.local === "on" ? 94_000 : 0));
    const [flushed, setFlushed] = useState(false);
    const [view, setView] = useState<LiveView>(first.view);

    useEffect(() => {
        const id = setInterval(() => setNow(Date.now()), tickMs);
        return () => clearInterval(id);
    }, []);

    const seconds = (now - (conn === "redis-local" ? localSince : openedAt)) / 1000;
    const connected = conn === "redis-upstash" || local === "on";
    const facts = useMemo(() => (connected ? serverFacts(conn, seconds, conn === "redis-local" && flushed) : null), [connected, conn, Math.floor(seconds / 2), flushed]); // eslint-disable-line react-hooks/exhaustive-deps
    const clockNow = NOW_MS + (now - openedAt);

    const startLocal = useCallback(() => {
        setLocal("starting");
        setTimeout(() => {
            setLocal("on");
            setLocalSince(Date.now());
        }, 1_600);
    }, []);

    const walk = useWalk(conn, facts, shot);
    const pubsub = usePubSub(conn, connected, now, openedAt, first.listening);
    const monitor = useMonitor(conn, connected, now, openedAt, shot === "monitor");
    const consoleState = useConsole(conn, facts, seconds, clockNow, shot, setView, pubsub.add, monitor.start, () => setFlushed(true));

    const setConn = useCallback((id: ConnId) => {
        setConnState(id);
    }, []);

    return { conn, setConn, local, startLocal, facts, walk, pubsub, monitor, console: consoleState, view, setView, clockNow, shot };
}

// Find big keys -------------------------------------------------------------------------------------------------------

function useWalk(conn: ConnId, facts: ServerFacts | null, shot: string | null): Walk {
    const total = facts?.walkTotal ?? 0;
    const [state, setState] = useState<Record<ConnId, WalkState>>(() => {
        const empty = (id: ConnId): WalkState => ({ status: "idle", read: 0, total: id === "redis-local" ? localKeys().length : 1_204_000, top: [], ms: 0 });
        const upstash = empty("redis-upstash");
        if (shot === "bigkeys") {
            const done = walkStep("redis-upstash", 0, upstash.total, []);
            return { "redis-upstash": { ...upstash, status: "done", read: done.cursor, top: done.top, ms: 8_412 }, "redis-local": empty("redis-local") };
        }
        if (shot === "bigkeys-walking") {
            const part = walkStep("redis-upstash", 0, 458_000, []);
            return { "redis-upstash": { ...upstash, status: "walking", read: part.cursor, top: part.top, ms: 3_204 }, "redis-local": empty("redis-local") };
        }
        return { "redis-upstash": upstash, "redis-local": empty("redis-local") };
    });
    const current = state[conn];
    const walking = current.status === "walking";

    useEffect(() => {
        if (!walking) return;
        const rate = current.total / (walkSeconds[conn] * 1000);
        let last = performance.now();
        let frame = 0;
        const step = (time: number) => {
            const elapsed = Math.min(80, time - last);
            last = time;
            setState((all) => {
                const walk = all[conn];
                if (walk.status !== "walking") return all;
                const until = Math.min(walk.total, Math.ceil(walk.read + rate * elapsed));
                const next = walkStep(conn, walk.read, until, walk.top);
                const done = next.cursor >= walk.total;
                return { ...all, [conn]: { ...walk, read: next.cursor, top: next.top, ms: walk.ms + elapsed, status: done ? "done" : "walking" } };
            });
            frame = requestAnimationFrame(step);
        };
        frame = requestAnimationFrame(step);
        return () => cancelAnimationFrame(frame);
    }, [walking, conn, current.total]);

    const set = useCallback((patch: (walk: WalkState) => WalkState) => setState((all) => ({ ...all, [conn]: patch(all[conn]) })), [conn]);
    return {
        ...current,
        total: total || current.total,
        start: () => set((walk) => ({ ...walk, status: "walking", read: 0, top: [], ms: 0, total: total || walk.total })),
        stop: () => set((walk) => ({ ...walk, status: "stopped" })),
        resume: () => set((walk) => ({ ...walk, status: "walking" })),
    };
}

// Pub/Sub ---------------------------------------------------------------------------------------------------------------

function usePubSub(conn: ConnId, connected: boolean, now: number, openedAt: number, listening: boolean): PubSub {
    const start = openedAt - prefillMs;
    const [subs, setSubs] = useState<Sub[]>(() => (listening ? [{ text: "standings:*", pattern: true, since: start }, { text: "notifications", pattern: false, since: start }] : []));
    const [messages, setMessages] = useState<PubMessage[]>([]);
    const [paused, setPausedState] = useState(false);
    const [frozen, setFrozen] = useState(0);
    const [cleared, setCleared] = useState(0);
    // Where the stream of published messages is: its index and the time of its next message.
    const stream = useRef<{ conn: ConnId; index: number; due: number }>({ conn, index: 0, due: start });

    useEffect(() => {
        if (stream.current.conn !== conn) {
            stream.current = { conn, index: 0, due: Date.now() };
            setSubs([]);
            setMessages([]);
            setPausedState(false);
        }
    }, [conn]);

    useEffect(() => {
        if (!connected) return;
        const tests = subs.map((sub) => ({ sub, test: sub.pattern ? globTest(sub.text) : (channel: string) => channel === sub.text }));
        const arrived: PubMessage[] = [];
        const target = Math.max(now, openedAt);
        while (stream.current.due <= target) {
            const index = stream.current.index;
            const item = published(conn, index);
            const at = stream.current.due;
            const match = tests.find(({ sub, test }) => sub.since <= at && test(item.channel));
            if (match) arrived.push({ seq: index, channel: item.channel, via: match.sub.text, at: NOW_MS + (at - openedAt), message: item.message });
            stream.current = { conn, index: index + 1, due: at + item.gap };
        }
        if (arrived.length) setMessages((list) => [...list, ...arrived].slice(-600));
    }, [now, connected, conn, subs, openedAt]);

    const visible = messages.filter((message) => message.seq >= cleared);
    const shown = paused ? visible.slice(0, frozen) : visible;
    const recent = visible.filter((message) => message.at >= NOW_MS + (now - openedAt) - 60_000);
    return {
        subs,
        add: (text: string) => {
            const value = text.trim();
            if (!value) return;
            setSubs((list) => (list.some((sub) => sub.text === value) ? list : [...list, { text: value, pattern: isPattern(value), since: Date.now() }]));
        },
        remove: (text: string) => setSubs((list) => list.filter((sub) => sub.text !== text)),
        shown,
        waiting: visible.length - shown.length,
        total: visible.length,
        paused,
        setPaused: (value: boolean) => {
            setFrozen(visible.length);
            setPausedState(value);
        },
        clear: () => {
            setCleared(stream.current.index);
            setFrozen(0);
        },
        perMinute: recent.length,
        since: NOW_MS + (Math.min(...subs.map((sub) => sub.since), now) - openedAt),
    };
}

// MONITOR ---------------------------------------------------------------------------------------------------------------

function useMonitor(conn: ConnId, connected: boolean, now: number, openedAt: number, startNow: boolean): Monitor {
    const [running, setRunning] = useState(startNow);
    const [lines, setLines] = useState<MonitorLine[]>([]);
    const [paused, setPausedState] = useState(false);
    const [frozen, setFrozen] = useState(0);
    const [filter, setFilter] = useState("");
    const feed = useRef({ index: 0, due: startNow ? openedAt - 4_000 : Date.now() });

    useEffect(() => {
        setRunning(false);
        setLines([]);
    }, [conn]);
    useEffect(() => {
        if (startNow && conn === "redis-local") setRunning(true);
    }, [startNow, conn]);

    useEffect(() => {
        if (!running || !connected || conn !== "redis-local") return;
        const arrived: MonitorLine[] = [];
        // About 38 commands a second, the load of the Local server, in small bursts.
        while (feed.current.due <= now) {
            const index = feed.current.index;
            arrived.push(monitorEntry(index, NOW_MS + (feed.current.due - openedAt)));
            feed.current = { index: index + 1, due: feed.current.due + 8 + ((index * 7919) % 41) };
        }
        if (arrived.length) setLines((list) => [...list, ...arrived].slice(-500));
    }, [now, running, connected, conn, openedAt]);

    const test = filter.trim().toLowerCase();
    const matching = test ? lines.filter((line) => `${line.command} ${line.args.join(" ")} ${line.addr}`.toLowerCase().includes(test)) : lines;
    const shown = paused ? matching.filter((line) => line.seq < frozen) : matching;
    const lastSecond = lines.filter((line) => line.at >= NOW_MS + (now - openedAt) - 1_000).length;
    return {
        running,
        start: () => {
            feed.current = { index: feed.current.index, due: Date.now() };
            setRunning(true);
            setPausedState(false);
        },
        stop: () => setRunning(false),
        shown: shown.slice(-300),
        waiting: matching.length - shown.length,
        total: lines.length,
        paused,
        setPaused: (value: boolean) => {
            setFrozen(feed.current.index);
            setPausedState(value);
        },
        clear: () => setLines([]),
        filter,
        setFilter,
        perSecond: lastSecond,
    };
}

// The console -----------------------------------------------------------------------------------------------------------

function useConsole(conn: ConnId, facts: ServerFacts | null, seconds: number, clockNow: number, shot: string | null, setView: (view: LiveView) => void, listen: (channel: string) => void, startMonitor: () => void, flush: () => void): Console {
    const written = useRef<Record<ConnId, Map<string, string | null>>>({ "redis-upstash": new Map(), "redis-local": new Map() });
    const [flushed, setFlushed] = useState(false);
    const [entries, setEntries] = useState<Record<ConnId, ConsoleEntry[]>>(() => ({ "redis-upstash": [], "redis-local": [] }));
    const [history, setHistory] = useState<Record<ConnId, string[]>>(() => ({ "redis-upstash": redisConsoleHistory.map((item) => item.command), "redis-local": [] }));
    const [ask, setAsk] = useState<Ask | null>(null);
    const [inputs, setInputs] = useState<Record<ConnId, string>>(() => ({ "redis-upstash": shot === "console" ? "ZRANGE leaderboard:fight:4c1e9b2a 0 " : shot === "console-menu" ? "XIN" : "", "redis-local": "" }));
    const counter = useRef(0);
    const seeded = useRef(false);

    const world = useCallback((): ConsoleWorld | null => (facts ? { id: conn, facts, seconds, written: written.current[conn], flushed: conn === "redis-local" && flushed } : null), [conn, facts, seconds, flushed]);

    const push = useCallback(
        (line: string, outcome: Outcome) => {
            counter.current += 1;
            const entry = { id: counter.current, line, at: clockNow, outcome };
            setEntries((all) => ({ ...all, [conn]: [...all[conn], entry].slice(-200) }));
        },
        [conn, clockNow],
    );

    const run = useCallback(
        (line: string) => {
            const trimmed = line.trim();
            const current = world();
            if (!trimmed || !current) return;
            setHistory((all) => ({ ...all, [conn]: [trimmed, ...all[conn].filter((item) => item !== trimmed)].slice(0, 100) }));
            const outcome = runLine(trimmed, current);
            if (outcome.kind === "ask") {
                setAsk(outcome);
                return;
            }
            if (outcome.kind === "open") {
                if (outcome.view === "pubsub" && outcome.channel) listen(outcome.channel);
                if (outcome.view === "monitor" && conn === "redis-local") startMonitor();
                setView(outcome.view);
            }
            push(trimmed, outcome);
        },
        [world, conn, push, listen, startMonitor, setView],
    );

    // The console states open with two answers already there, as if just typed.
    useEffect(() => {
        if (seeded.current || !facts || !(shot === "console" || shot === "console-menu" || shot === "console-refused" || shot === "console-ask" || shot === "local-console")) return;
        seeded.current = true;
        const lines = shot === "console-refused" ? [...sampleLines, "SET flags maintenance"] : shot === "local-console" ? ["INFO memory", "SET cache:profile:test hello", "GET cache:profile:test"] : sampleLines;
        lines.forEach((line) => run(line));
        if (shot === "console-ask") run("KEYS session:*");
    }, [facts, shot, run]);

    return {
        entries: entries[conn],
        history: history[conn],
        run,
        clear: () => setEntries((all) => ({ ...all, [conn]: [] })),
        ask,
        answer: (choice) => {
            const current = world();
            const pending = ask;
            setAsk(null);
            if (!pending || !current || choice === "cancel") return;
            if (choice === "alternative" && pending.alternative) {
                run(pending.alternative);
                return;
            }
            const outcome = runLine(pending.command, current, true);
            if (/^FLUSH/i.test(pending.command) && outcome.kind === "answer") {
                setFlushed(true);
                flush();
            }
            push(pending.command, outcome);
        },
        input: inputs[conn],
        setInput: (text) => setInputs((all) => ({ ...all, [conn]: text })),
    };
}
