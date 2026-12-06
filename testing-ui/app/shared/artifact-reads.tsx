"use client";

// What an artifact reads in Bastion. A live page names what it reads when it is saved (`reads` of an artifact): a
// database of the Data tab, the workspaces, the agents, or opening a workspace. It asks through bastion.js
// (public/artifacts/bastion.js) by a message between windows, and gets back only the rows or the list it asked for.
// The owner sees each read beside the page, with a switch, and every call the page made; a call to something turned
// off is refused with the reason, and the page shows it. Keys of the Vault are the other half (artifact-keys.tsx).

import { useEffect, useRef, useState, useSyncExternalStore, type RefObject } from "react";
import { branchCost, fmt, hosts } from "../dashboard/data";
import { useDashboard, type Dashboard } from "../dashboard/state";
import { connectionById, pgRows, pgTables, type Row } from "../data-area/data";
import { say, Switch } from "../data-area/kit";
import { Button, n } from "../notion-layout/notion";
import type { Artifact } from "./artifacts";
import { workspaces } from "./data";

export type Read = "sql:pg-prod" | "sql:pg-local" | "workspaces" | "agents" | "open";

export const READS: Record<Read, { name: string; detail: string; production?: boolean }> = {
    "sql:pg-prod": { name: "fitfight on Production", detail: "Read only: one SELECT or WITH on the tables of the Data tab.", production: true },
    "sql:pg-local": { name: "fitfight on Local", detail: "One SELECT or WITH on the tables of the Data tab." },
    workspaces: { name: "Workspaces", detail: "Every workspace: its branch, its changes, its pull request and the state of its agent." },
    agents: { name: "Agents", detail: "Every agent: what it does, its model, and what it cost today." },
    open: { name: "Open in Bastion", detail: "Opens a workspace. It never sends a message or runs a command." },
};

// ---------- what the owner turned off, for each page, kept across reloads ----------

const STORE_KEY = "testing-ui.artifact-reads.off";
let off: Record<string, Read[]> | null = null;
const listeners = new Set<() => void>();
function readOff(): Record<string, Read[]> {
    if (off) return off;
    try {
        off = typeof window === "undefined" ? {} : (JSON.parse(window.localStorage.getItem(STORE_KEY) ?? "{}") as Record<string, Read[]>);
    } catch (error) {
        console.warn("What the owner turned off for artifacts could not be read, so every read is on.", error);
        off = {};
    }
    return off;
}
function setOff(id: string, read: Read, on: boolean) {
    const now = readOff()[id] ?? [];
    off = { ...readOff(), [id]: on ? now.filter((item) => item !== read) : [...new Set([...now, read])] };
    try {
        window.localStorage.setItem(STORE_KEY, JSON.stringify(off));
    } catch (error) {
        console.warn("What the owner turned off for artifacts could not be saved:", error);
    }
    listeners.forEach((listener) => listener());
}
const none: Read[] = [];
function useOff(id: string): Read[] {
    return useSyncExternalStore(
        (listener) => {
            listeners.add(listener);
            return () => listeners.delete(listener);
        },
        () => readOff()[id] ?? none,
        () => none,
    );
}

// ---------- the answers ----------

/** A call to something the page was not given, or that the owner turned off. */
class Refused extends Error {
    constructor(readonly read: Read) {
        super(`This page may not read ${READS[read].name}. Turn it on beside the page.`);
    }
}

/** The answer to one SELECT, from the fake Postgres of the Data tab. */
function select(connection: string, query: string): { columns: string[]; rows: Row[]; total: number } {
    const store = connectionById.get(connection);
    if (!store || store.kind !== "postgres") throw new Error(`No Postgres connection is called ${connection}.`);
    if (store.state.kind !== "connected") throw new Error(`${store.name} is not connected.`);
    if (!/^\s*(select|with)\b/i.test(query) || /;\s*\S/.test(query)) throw new Error("Read only: a page runs one SELECT or WITH.");
    // ponytail: reads the table, the column list and the limit, not a SQL engine. The engine runs the query itself.
    const table = /\bfrom\s+(?:public\.)?"?(\w+)"?/i.exec(query)?.[1] ?? "";
    if (!pgTables.some((item) => item.name === table)) throw new Error(`relation "${table}" does not exist`);
    const limit = Math.min(5000, Number(/\blimit\s+(\d+)/i.exec(query)?.[1] ?? 200));
    const { rows, total } = pgRows(table, 0, limit, store.tag === "production" ? "production" : "local");
    const list = /^\s*select\s+([\s\S]+?)\s+from\b/i.exec(query)?.[1].trim() ?? "*";
    const columns = list === "*" ? Object.keys(rows[0] ?? {}) : list.split(",").map((column) => column.trim());
    return { columns, rows: list === "*" ? rows : rows.map((row) => Object.fromEntries(columns.map((column) => [column, row[column] ?? null]))), total };
}

type Answer = { value: unknown; detail: string; result: string };

/** One call of a page, answered if the page names that read and the owner left it on. */
function answer(tool: string, args: Record<string, unknown>, artifact: Artifact, allowed: Set<Read>, dash: Dashboard, quiet: boolean): Answer {
    const need = (read: Read) => {
        if (!allowed.has(read)) throw new Refused(read);
    };
    const id = typeof args.id === "string" ? args.id : undefined;
    const workspaceOf = (workspace: (typeof workspaces)[number]) => ({
        id: workspace.id,
        title: workspace.title,
        repo: workspace.repo,
        branch: workspace.branch,
        status: workspace.status,
        agent: dash.byId.get(workspace.id)?.status ?? "idle",
        added: workspace.added,
        removed: workspace.removed,
        machine: hosts[workspace.host].name,
        pr: workspace.pr ?? null,
    });
    switch (tool) {
        case "sql": {
            const connection = String(args.connection ?? "");
            const query = String(args.query ?? "");
            need(`sql:${connection}` as Read);
            const value = select(connection, query);
            return { value, detail: query, result: `${fmt.int(value.rows.length)} rows` };
        }
        case "workspace": {
            const target = id ?? artifact.workspace;
            // Its own workspace needs nothing: the page was made in it.
            if (target !== artifact.workspace) need("workspaces");
            const workspace = workspaces.find((item) => item.id === target);
            if (!workspace) throw new Error(`No open workspace is called ${target}.`);
            return { value: workspaceOf(workspace), detail: `workspace ${workspace.title}`, result: "1 workspace" };
        }
        case "workspaces":
            need("workspaces");
            return { value: workspaces.map(workspaceOf), detail: "every workspace", result: `${workspaces.length} workspaces` };
        case "agents": {
            need("agents");
            const value = dash.agents
                .filter((agent) => agent.kind !== "sub")
                .map((agent) => ({ id: agent.id, name: agent.name, model: agent.model, status: agent.status, task: agent.task, workspace: agent.workspace, cost: branchCost(agent.id, dash.agents), tokens: agent.tokens }));
            return { value, detail: "every agent", result: `${value.length} agents` };
        }
        case "open": {
            need("open");
            // A thumbnail cannot be clicked: only the page at full size opens a workspace.
            if (quiet) throw new Error("Open the page to use it.");
            const workspace = workspaces.find((item) => item.id === id);
            if (!workspace) throw new Error(`No workspace is called ${id}.`);
            dash.open(workspace.id);
            return { value: true, detail: `open ${workspace.title}`, result: "Opened" };
        }
        default:
            throw new Error(`Bastion has no tool called ${tool}.`);
    }
}

// ---------- the bridge ----------

/** One call a page made, for the list beside it. */
export type ReadCall = { key: number; at: number; detail: string; result: string; ok: boolean; refused?: Read };

export type ReadState = {
    artifact: Artifact;
    reads: { read: Read; on: boolean }[];
    /** The calls since the page last loaded, newest first. */
    calls: ReadCall[];
    /** Reads the page asked for that are turned off. */
    refused: Read[];
    set: (read: Read, on: boolean) => void;
};

/**
 * Answers the reads of the page in `frame`. A thumbnail passes `quiet`: it answers the same, but keeps no list of
 * calls and opens nothing.
 */
export function useReadBridge(artifact: Artifact, frame: RefObject<HTMLIFrameElement | null>, src: string, quiet = false): ReadState {
    const dash = useDashboard();
    const turnedOff = useOff(artifact.id);
    const names = artifact.reads ?? [];
    const allowed = new Set(names.filter((read) => !turnedOff.includes(read)));
    const [calls, setCalls] = useState<ReadCall[]>([]);
    const count = useRef(0);
    // The listener lives as long as the page; what it answers with is always the latest.
    const latest = useRef({ artifact, allowed, dash });
    latest.current = { artifact, allowed, dash };

    // A new page (another theme, another artifact) starts its list again.
    useEffect(() => setCalls([]), [src, artifact.id]);
    // A switch changed, here or in another view of the same page: the page reads again with what it may read now.
    const offKey = turnedOff.join(" ");
    const shown = useRef(offKey);
    useEffect(() => {
        if (shown.current === offKey) return;
        shown.current = offKey;
        setCalls([]);
        const element = frame.current;
        if (element) element.src = element.src;
    }, [offKey, frame]);

    useEffect(() => {
        if (!artifact.reads?.length) return;
        const onMessage = (event: MessageEvent) => {
            const page = frame.current?.contentWindow;
            // Only the page in this frame speaks here; its origin is "null", so the window itself is the proof.
            if (!page || event.source !== page) return;
            const data = event.data as { type?: string; id?: unknown; tool?: unknown; args?: unknown };
            if (data?.type !== "bastion.read" || typeof data.id !== "number" || typeof data.tool !== "string") return;
            const { artifact, allowed, dash } = latest.current;
            const args = (data.args && typeof data.args === "object" ? data.args : {}) as Record<string, unknown>;
            const reply = (message: { ok: true; data: unknown } | { ok: false; error: string }) => page.postMessage({ type: "bastion.read.reply", id: data.id, ...message }, "*");
            const log = (call: Omit<ReadCall, "key" | "at">) => quiet || setCalls((all) => [{ ...call, key: ++count.current, at: Date.now() }, ...all].slice(0, 40));
            try {
                const done = answer(data.tool, args, artifact, allowed, dash, quiet);
                // As long as the engine would take: a query a little longer than a list.
                const ms = data.tool === "sql" ? 18 + Math.round(Math.random() * 40) : 4 + Math.round(Math.random() * 8);
                window.setTimeout(() => {
                    reply({ ok: true, data: done.value });
                    log({ detail: done.detail, result: `${done.result}, ${ms} ms`, ok: true });
                }, ms);
            } catch (error) {
                const message = error instanceof Error ? error.message : String(error);
                reply({ ok: false, error: message });
                const refused = error instanceof Refused ? error.read : undefined;
                log({ detail: String(args.query ?? args.id ?? data.tool), result: refused ? "Refused" : message, ok: false, refused });
            }
        };
        window.addEventListener("message", onMessage);
        return () => window.removeEventListener("message", onMessage);
    }, [artifact.reads, frame, quiet]);

    return {
        artifact,
        reads: names.map((read) => ({ read, on: allowed.has(read) })),
        calls,
        refused: [...new Set(calls.flatMap((call) => (call.refused && !allowed.has(call.refused) ? [call.refused] : [])))],
        set: (read, on) => {
            setOff(artifact.id, read, on);
            say(on ? `${artifact.title} may read ${READS[read].name} again` : `${artifact.title} no longer reads ${READS[read].name}`);
        },
    };
}

// ---------- beside the page ----------

// The viewer sits over the whole window, outside the root that sets the editor's face: name the Mac's own after it.
const code = 'var(--code-font, "SF Mono"), "SF Mono", ui-monospace, Menlo, monospace';
const clock = (at: number) => new Date(at).toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit", second: "2-digit" });

/** What the page reads, a switch for each, and every call it made since it loaded. */
export function ReadsPanel({ state }: { state: ReadState }) {
    const { artifact, reads, calls, refused } = state;
    return (
        <aside data-demo="artifact-reads" aria-label={`What ${artifact.title} reads`} className="flex w-[320px] shrink-0 flex-col overflow-hidden rounded-[12px]" style={{ background: n.raised, boxShadow: `0 0 0 1px ${n.line}` }}>
            <h3 className="px-4 pb-1 pt-3.5 text-[13px] font-medium" style={{ color: n.text }}>
                What this page reads
            </h3>
            <p className="px-4 text-[12.5px] leading-[1.45]" style={{ color: n.soft }}>
                It asks Bastion for each one and gets back only the answer. Turn one off and the page reads it no more.
            </p>
            {refused.length ? (
                <div role="alert" className="mx-3 mt-3 rounded-[10px] px-3 py-2.5 text-[12.5px] leading-[1.45]" style={{ background: "color-mix(in srgb, var(--at-red, #E5857B) 13%, transparent)", color: n.text }}>
                    It asked for {refused.map((read) => READS[read].name).join(" and ")}, which you turned off.
                    <div className="mt-2">
                        <Button small tone="secondary" onClick={() => refused.forEach((read) => state.set(read, true))}>
                            Turn it on
                        </Button>
                    </div>
                </div>
            ) : null}
            <ul className="mt-2 px-2">
                {reads.map(({ read, on }) => (
                    <li key={read} className="flex items-start gap-3 rounded-[8px] px-2 py-2">
                        <div className="min-w-0 flex-1">
                            <p className="flex items-center gap-2 text-[13px]" style={{ color: on ? n.text : n.soft }}>
                                {READS[read].production ? <span aria-label="Production" title="Production" className="size-[7px] shrink-0 rounded-full" style={{ background: "var(--at-red, #E5857B)" }} /> : null}
                                {READS[read].name}
                            </p>
                            <p className="text-[12px] leading-[1.45]" style={{ color: n.soft }}>
                                {READS[read].detail}
                            </p>
                        </div>
                        <span className="pt-0.5">
                            <Switch on={on} onChange={(next) => state.set(read, next)} label={`${artifact.title} may read ${READS[read].name}`} />
                        </span>
                    </li>
                ))}
            </ul>
            <h3 className="mt-2 px-4 pb-1.5 pt-3 text-[12.5px] font-medium" style={{ color: n.soft, boxShadow: `inset 0 1px 0 ${n.line}` }}>
                Calls since it loaded
            </h3>
            <ol className="min-h-0 flex-1 overflow-y-auto px-4 pb-3 [scrollbar-width:thin]">
                {calls.length ? (
                    calls.map((call) => (
                        <li key={call.key} className="py-[5px] text-[12px]">
                            <div className="flex items-baseline gap-2">
                                <span className="shrink-0 tabular-nums" style={{ color: n.soft }}>
                                    {clock(call.at)}
                                </span>
                                <span className="ml-auto min-w-0 truncate text-right" style={{ color: call.ok ? n.soft : "var(--at-red, #E5857B)" }} title={call.result}>
                                    {call.result}
                                </span>
                            </div>
                            <p className="truncate text-[11.5px]" style={{ color: n.text, fontFamily: code }} title={call.detail}>
                                {call.detail}
                            </p>
                        </li>
                    ))
                ) : (
                    <li className="py-1 text-[12.5px]" style={{ color: n.soft }}>
                        No call yet.
                    </li>
                )}
            </ol>
        </aside>
    );
}
