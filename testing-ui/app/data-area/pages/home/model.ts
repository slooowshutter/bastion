"use client";

// The Data home's state, the same for the five variants: every connection with what it is doing now (connected,
// starting, asking a password, failing), the actions on it, and the draft of "Add a connection". The variants only
// draw it. `?state=` opens it in a given moment, for screenshots.

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { hosts } from "../../../shared/data";
import { useIde } from "../../../shared/ide-state";
import { connections, pastedAddress, type Connection, type ConnectionState, type Tag } from "../../data";
import { say, tagName, useDataNav } from "../../kit";
import { addedReach, connectionFrom, matches, reached, recognise, unrecognisedSample, type Recognised } from "./logic";

/** What a connection is doing now. `found` keeps what the engine first saw (the command, the user, the error). */
export type Live =
    | { kind: "connected" }
    | { kind: "not-running" }
    /** `docker compose up -d` is running: `lines` of its output are shown; 5 means it is connecting after. */
    | { kind: "starting"; lines: number }
    | { kind: "needs-password"; asking: boolean }
    | { kind: "connecting"; from: "password" | "retry" | "add"; tries?: number }
    | { kind: "failed"; tries: number };

export type Item = { connection: Connection; found: ConnectionState; live: Live; added: boolean };

export const homeStates = ["add", "parsed", "unrecognised", "added", "starting", "started", "password", "failed"] as const;

/** A connection waits for the owner: not running, a password to give, or an error. Connecting counts as waiting until it lands. */
export const needsYou = (item: Item) => item.found.kind !== "connected" && item.live.kind !== "connected";

function liveOf(state: ConnectionState): Live {
    if (state.kind === "not-running") return { kind: "not-running" };
    if (state.kind === "needs-password") return { kind: "needs-password", asking: false };
    if (state.kind === "failed") return { kind: "failed", tries: 1 };
    return { kind: "connected" };
}

/** The connection as it is once it answered: the server and the one fact it reported. */
function landed(item: Item): Item {
    const reach = reached[item.connection.id] ?? addedReach[item.connection.kind];
    return {
        ...item,
        live: { kind: "connected" },
        connection: { ...item.connection, state: { kind: "connected" }, server: item.connection.server || reach.server, summary: item.connection.summary || reach.summary },
    };
}

function added(text: string, taken: string[], index: number): Item | null {
    const result = recognise(text, taken);
    if (!result?.ok) return null;
    const connection = { ...connectionFrom(result.value, result.value.name, result.value.tag), id: `added-${index}` };
    return landed({ connection, found: { kind: "connected" }, live: { kind: "connected" }, added: true });
}

function initialItems(state: string | null): Item[] {
    const items = connections.map((connection): Item => {
        const item: Item = { connection, found: connection.state, live: liveOf(connection.state), added: false };
        if (state === "starting" && connection.id === "pg-test") return { ...item, live: { kind: "starting", lines: 3 } };
        if (state === "started" && connection.id === "pg-test") return landed(item);
        if (state === "password" && connection.id === "pg-preview") return { ...item, live: { kind: "needs-password", asking: true } };
        return item;
    });
    const extra = state === "added" ? added(pastedAddress, connections.map((connection) => connection.name), 1) : null;
    return extra ? [...items, extra] : items;
}

const focusOf: Record<string, string> = { starting: "pg-test", started: "pg-test", password: "pg-preview", failed: "pg-staging", added: "added-1" };

export type Draft = {
    text: string;
    setText: (text: string) => void;
    result: ReturnType<typeof recognise>;
    /** The name and the tag, as recognised until the owner changes them. */
    name: string;
    setName: (name: string) => void;
    tag: Tag;
    setTag: (tag: Tag) => void;
    value: Recognised | null;
    submit: () => void;
    reset: () => void;
};

export type Home = {
    items: Item[];
    /** The machine of the workspace, where the engine read the files and connects (12.9). */
    machine: string;
    waiting: Item[];
    start: (id: string) => void;
    ask: (id: string, asking: boolean) => void;
    connect: (id: string, password: string) => void;
    retry: (id: string) => void;
    open: (item: Item) => void;
    setTag: (id: string, tag: Tag) => void;
    forget: (id: string) => void;
    settings: () => void;
    adding: boolean;
    setAdding: (adding: boolean) => void;
    draft: Draft;
    /** The connection a state or an action brings into view (and selects, in a variant that selects). */
    focus: string | null;
    setFocus: (id: string | null) => void;
    query: string;
    setQuery: (query: string) => void;
    shown: (item: Item) => boolean;
};

export function useHome(state: string | null): Home {
    const nav = useDataNav();
    const { workspace } = useIde();
    const machine = hosts[workspace.host].name;
    const [items, setItems] = useState<Item[]>(() => initialItems(state));
    const [adding, setAdding] = useState(() => state === "add" || state === "parsed" || state === "unrecognised");
    const [text, setText] = useState(() => (state === "parsed" ? pastedAddress : state === "unrecognised" ? unrecognisedSample : ""));
    const [name, setName] = useState<string | null>(null);
    const [tag, setTag] = useState<Tag | null>(null);
    const [focus, setFocus] = useState<string | null>(() => (state ? (focusOf[state] ?? null) : null));
    const [query, setQuery] = useState("");
    const count = useRef(state === "added" ? 1 : 0);

    // Every step of a start or a connect is a timer; they stop when the page closes.
    const timers = useRef<number[]>([]);
    useEffect(() => {
        const list = timers.current;
        return () => list.forEach((id) => window.clearTimeout(id));
    }, []);
    const later = useCallback((ms: number, run: () => void) => {
        timers.current.push(window.setTimeout(run, ms));
    }, []);
    const update = useCallback((id: string, change: (item: Item) => Item) => setItems((list) => list.map((item) => (item.connection.id === id ? change(item) : item))), []);
    const nameOf = useCallback((id: string) => items.find((item) => item.connection.id === id)?.connection.name ?? "", [items]);

    const land = useCallback(
        (id: string) => {
            update(id, landed);
            say(`${nameOf(id)} is connected.`);
        },
        [nameOf, update],
    );

    const start = useCallback(
        (id: string) => {
            setFocus(id);
            update(id, (item) => ({ ...item, live: { kind: "starting", lines: 0 } }));
            for (let line = 1; line <= 5; line++) later(line * 420, () => update(id, (item) => (item.live.kind === "starting" ? { ...item, live: { kind: "starting", lines: line } } : item)));
            later(5 * 420 + 650, () => land(id));
        },
        [land, later, update],
    );

    const connect = useCallback(
        (id: string, password: string) => {
            if (!password) return;
            update(id, (item) => ({ ...item, live: { kind: "connecting", from: "password" } }));
            later(900, () => land(id));
        },
        [land, later, update],
    );

    const retry = useCallback(
        (id: string) => {
            update(id, (item) => ({ ...item, live: { kind: "connecting", from: "retry", tries: item.live.kind === "failed" ? item.live.tries : 1 } }));
            // The address in the file has not changed, so the server gives the same answer.
            later(1100, () => update(id, (item) => ({ ...item, live: { kind: "failed", tries: (item.live.kind === "connecting" ? (item.live.tries ?? 1) : 1) + 1 } })));
        },
        [later, update],
    );

    const draftResult = useMemo(
        () =>
            recognise(
                text,
                items.map((item) => item.connection.name),
            ),
        [text, items],
    );
    const value = draftResult?.ok ? draftResult.value : null;
    const resetDraft = useCallback(() => {
        setText("");
        setName(null);
        setTag(null);
    }, []);
    const submit = useCallback(() => {
        if (!value) return;
        count.current += 1;
        const id = `added-${count.current}`;
        const connection: Connection = { ...connectionFrom(value, name ?? value.name, tag ?? value.tag), id };
        setItems((list) => [...list, { connection, found: { kind: "connected" }, live: { kind: "connecting", from: "add" }, added: true }]);
        later(900, () => update(id, landed));
        setAdding(false);
        resetDraft();
        setFocus(id);
        say(`Added ${connection.name}. Its address is in the Keychain of ${machine}.`);
    }, [later, machine, name, resetDraft, tag, update, value]);

    return {
        items,
        machine,
        waiting: items.filter(needsYou),
        start,
        ask: (id, asking) => {
            setFocus(id);
            update(id, (item) => (item.live.kind === "needs-password" ? { ...item, live: { kind: "needs-password", asking } } : item));
        },
        connect,
        retry,
        open: (item) => {
            if (item.live.kind === "connected") nav.open(item.connection.page);
        },
        setTag: (id, next) => {
            update(id, (item) => ({ ...item, connection: { ...item.connection, tag: next, edits: next === "local" } }));
            say(`${nameOf(id)} is ${tagName[next]} now, for this project on ${machine}.`);
        },
        forget: (id) => {
            const forgotten = nameOf(id);
            setItems((list) => list.filter((item) => item.connection.id !== id));
            say(`Forgot ${forgotten}. Its address left the Keychain.`);
        },
        settings: () => nav.open("settings"),
        adding,
        setAdding: (next) => {
            setAdding(next);
            if (!next) resetDraft();
        },
        draft: {
            text,
            setText: (next) => {
                setText(next);
                setName(null);
                setTag(null);
            },
            result: draftResult,
            name: name ?? value?.name ?? "",
            setName,
            tag: tag ?? value?.tag ?? "remote",
            setTag,
            value,
            submit,
            reset: resetDraft,
        },
        focus,
        setFocus,
        query,
        setQuery,
        shown: (item) => matches(item.connection, query),
    };
}
