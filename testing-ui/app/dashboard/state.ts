"use client";

// The Dashboard, live: the world of data.ts, moved by the app (a chat's agent starts, asks or ends: `useIde().agentOf`)
// and by what the owner does on a Dashboard page (allow, deny, retry, set aside, pause, stop). Kept outside React, so
// every page, the page list and the dock tab agree, and a count goes down everywhere at once. A reload starts the day again.

import { useEffect, useMemo, useState, useSyncExternalStore } from "react";
import { say } from "../data-area/kit";
import { useIde } from "../shared/ide-state";
import { NOW, agents as startAgents, events as startEvents, hosts, leadIds, runs as startRuns, statusOfState, workspaces, type AgentState, type AgentStatus, type DashAgent, type DashEvent, type Run } from "./data";

// The clock: "now" of data.ts when the page opens, then real seconds --------------------------------------------------------

let opened: number | null = null;
/** The time of the fake world: 18:42 when the page opened, ticking since. */
export function clockNow(): number {
    opened ??= Date.now();
    return NOW + (Date.now() - opened);
}
/** The same, refreshed every `everyMs`: give it to an affectUI block as `now`, so its timers count from the world's time. */
export function useClock(everyMs = 1000): number {
    const [now, setNow] = useState(clockNow);
    useEffect(() => {
        const id = setInterval(() => setNow(clockNow()), everyMs);
        return () => clearInterval(id);
    }, [everyMs]);
    return now;
}
/** A time of the fake world on the real clock, for the blocks that count from `Date.now()` and take no `now` (Agent Monitor). */
export function toReal(time: number): number {
    return time - clockNow() + Date.now();
}

// What the owner did ------------------------------------------------------------------------------------------------------

/** An answer given on the Dashboard. It holds while the workspace list still shows the state it answered (`live`). */
type Answer = { status: AgentStatus; at: number; live: AgentState | null };
type Store = { answers: Record<string, Answer>; events: DashEvent[]; /** Milliseconds each agent spent paused, before its last "go on". */ paused: Record<string, number>; selected: string | null };
let store: Store = { answers: {}, events: startEvents, paused: {}, selected: null };
const listeners = new Set<() => void>();
const subscribe = (listener: () => void) => {
    listeners.add(listener);
    return () => listeners.delete(listener);
};
function update(change: (now: Store) => Partial<Store>) {
    store = { ...store, ...change(store) };
    listeners.forEach((listener) => listener());
}
/** When a state of the app (not an answer given here) was first seen, so "ended" has a time. */
const seenAt = new Map<string, number>();

/** The agent the page "Agents" shows in depth. Any page can set it, then call `setDashboardPage("agents")`. */
export function selectAgent(id: string) {
    update(() => ({ selected: id }));
}

function resolve(live: Record<string, AgentState>, answers: Store["answers"]): DashAgent[] {
    const leads = new Map<string, DashAgent>();
    return startAgents.map((agent): DashAgent => {
        if (agent.kind === "chief") return agent;
        if (agent.kind === "sub") {
            // A sub-agent works only while the agent that started it works.
            const lead = leads.get(agent.parent ?? "");
            if (agent.status !== "running" || !lead || lead.status === "running") return agent;
            return { ...agent, status: lead.status === "paused" ? "paused" : "stopped", ended: lead.ended ?? answers[lead.id]?.at ?? clockNow(), steps: agent.steps.map((step) => (step.state === "running" ? { ...step, state: "done" } : step)) };
        }
        const state = live[agent.id];
        const answer = answers[agent.id];
        const holds = answer !== undefined && answer.live === state;
        const status = holds ? answer.status : statusOfState(state);
        let next = agent;
        if (status !== agent.status) {
            const key = `${agent.id}:${status}`;
            const at = holds ? answer.at : (seenAt.get(key) ?? seenAt.set(key, clockNow()).get(key) ?? NOW);
            const working = status === "running";
            const open = working || status === "waiting" || status === "paused";
            next = {
                ...agent,
                status,
                ask: status === "waiting" ? agent.ask : undefined,
                error: status === "failed" ? (agent.error ?? "It stopped on an error") : undefined,
                // A second try starts its clock again; an approved one goes on with the run it was in.
                started: working && agent.status === "failed" ? at : agent.started,
                ended: open ? undefined : at,
                steps: agent.steps.map((step, index) => (index < agent.steps.length - 1 || step.state === "done" || status === "paused" ? step : working ? { ...step, state: "running", at } : { ...step, state: status === "failed" ? "failed" : "done", took: Math.max(1000, at - step.at) })),
            };
        }
        leads.set(agent.id, next);
        return next;
    });
}

/** The runs of data.ts as they stand: a run that reached "now" follows its agent (allowed, stopped, tried again). */
function liveRuns(byId: Map<string, DashAgent>): Run[] {
    return startRuns.flatMap((run): Run[] => {
        const agent = byId.get(run.agent);
        if (!agent) return [run];
        if (run.end === undefined) {
            if (agent.status === "running" || agent.status === "paused") return [{ ...run, status: "running" }];
            if (agent.status === "waiting") return [{ ...run, status: "waiting" }];
            return [{ ...run, status: agent.status === "failed" ? "failed" : "done", end: agent.ended ?? clockNow() }];
        }
        const last = startRuns.findLast((item) => item.agent === run.agent) === run;
        if (last && run.status === "failed" && agent.status === "running") return [run, { ...run, id: `${run.id}.again`, title: `${run.title}, second try`, status: "running", start: agent.started, end: undefined, summary: undefined }];
        return [run];
    });
}

export type Dashboard = {
    /** Every agent as it stands now: Chief, the workspaces' agents, their sub-agents. */
    agents: DashAgent[];
    byId: Map<string, DashAgent>;
    /** The workspaces' agents that worked today, the ones that need the owner first (the order of `leadIds`). */
    leads: DashAgent[];
    /** The agents that wait for an answer or that failed: what the page "Needs you" counts. */
    needsYou: DashAgent[];
    running: DashAgent[];
    events: DashEvent[];
    runs: Run[];
    /** The agent the page "Agents" shows in depth. */
    selected: string | null;
    /** Milliseconds an agent has been paused in all. */
    pausedFor: (id: string) => number;
    /** Answers: each one changes the agent everywhere and says what happened in a toast. */
    allow: (id: string) => void;
    deny: (id: string) => void;
    retry: (id: string) => void;
    /** Sets a failure aside: the agent then counts as done. */
    dismiss: (id: string) => void;
    pause: (id: string) => void;
    resume: (id: string) => void;
    stop: (id: string) => void;
    /** Goes to the agent's workspace in the app. */
    open: (id: string) => void;
};

export function useDashboard(): Dashboard {
    const ide = useIde();
    const { answers, events, paused, selected } = useSyncExternalStore(subscribe, () => store, () => store);
    // The states of the workspace list, as one word per workspace: the memo below follows it.
    const liveKey = workspaces.map((workspace) => ide.agentOf(workspace.id)).join(" ");
    const agents = useMemo(() => {
        const states = liveKey.split(" ") as AgentState[];
        return resolve(Object.fromEntries(workspaces.map((workspace, index) => [workspace.id, states[index]])), answers);
    }, [liveKey, answers]);
    return useMemo(() => {
        const byId = new Map(agents.map((agent) => [agent.id, agent]));
        const answer = (id: string, status: AgentStatus, said: (agent: DashAgent) => string) => {
            const agent = byId.get(id);
            if (!agent) return;
            const lead = agent.kind === "sub" ? (agent.parent ?? id) : id;
            const at = clockNow();
            const before = store.answers[lead];
            update((now) => ({
                answers: { ...now.answers, [lead]: { status, at, live: ide.agentOf(lead) } },
                paused: before?.status === "paused" ? { ...now.paused, [lead]: (now.paused[lead] ?? 0) + (at - before.at) } : now.paused,
            }));
            say(said(agent));
        };
        const command = (agent: DashAgent) => agent.ask?.command ?? agent.name;
        return {
            agents,
            byId,
            leads: leadIds.flatMap((id) => byId.get(id) ?? []),
            needsYou: agents.filter((agent) => agent.status === "waiting" || agent.status === "failed"),
            running: agents.filter((agent) => agent.status === "running" && agent.kind !== "chief"),
            events,
            runs: liveRuns(byId),
            selected,
            pausedFor: (id) => (paused[id] ?? 0) + (answers[id]?.status === "paused" && byId.get(id)?.status === "paused" ? clockNow() - answers[id].at : 0),
            allow: (id) => {
                answer(id, "running", (agent) => `Allowed on ${hosts[agent.ask?.host ?? agent.host].name}: ${command(agent)}`);
                // The chat of the workspace on screen holds the same question: it is answered there too.
                if (ide.workspace.id === id && ide.approval === "pending") ide.answerApproval("allowed");
            },
            deny: (id) => {
                answer(id, "done", (agent) => `Denied: ${command(agent)}`);
                if (ide.workspace.id === id && ide.approval === "pending") ide.answerApproval("denied");
            },
            retry: (id) => answer(id, "running", (agent) => `${agent.name} tries again`),
            dismiss: (id) => answer(id, "done", (agent) => `Set aside: ${agent.error ?? agent.name}`),
            pause: (id) => answer(id, "paused", (agent) => `Paused ${agent.name}`),
            resume: (id) => answer(id, "running", (agent) => `${agent.name} goes on`),
            stop: (id) => answer(id, "stopped", (agent) => `Stopped ${agent.name}`),
            open: (id) => {
                const agent = byId.get(id);
                const workspace = workspaces.find((item) => item.id === agent?.workspace);
                if (!workspace) return;
                ide.selectWorkspace(workspace.id);
                say(`Opened the workspace ${workspace.title}`);
            },
        };
    }, [agents, answers, events, paused, selected, ide]);
}
