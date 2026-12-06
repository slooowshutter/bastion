"use client";

// Agents: every agent, what it does, its sub-agents and its tools.
// On the left, who started whom: Chief, the agent of each workspace and their sub-agents (affectUI's Agent Tree).
// A click on a card shows that agent on the right: its run step by step, with the answer it waits for (Agent Monitor),
// and the tools it may use with every call it made (Tool Access Map). In a narrow tab the two stack, and a click
// brings the agent into view.

import { useEffect, useRef, useState } from "react";
import { AgentMonitor, type AgentMonitorState, type AgentRunStep, type AgentStepKind } from "@/components/ui/agent-monitor-clean";
import { AgentTree, type TreeAgent, type TreeAgentStatus } from "@/components/ui/agent-tree-clean";
import { ToolAccessMap, type MapAgentStatus, type ToolCall } from "@/components/ui/tool-access-map-clean";
import { say } from "../../data-area/kit";
import { branchCost, fmt, hosts, subsOf, toolById, tools, toolsOf, workspaceById, type AgentStatus, type AgentStep, type DashAgent, type ToolId } from "../data";
import { AgentMark, PageFrame, ToolMark } from "../kit";
import { clockNow, selectAgent, toReal, useClock, useDashboard } from "../state";
import { useLayout } from "../../notion-layout/store";
import { NotionAgents } from "../../notion-layout/agents";
import { BrandMark, ProjectPicker, projectOfWorkspace, useProjects, useScope } from "../../shared/project-tools";
import { and, toolById as projectToolById } from "./projects.data";

const treeStatus: Record<AgentStatus, TreeAgentStatus> = { running: "running", waiting: "waiting", failed: "failed", done: "done", idle: "done", paused: "stopped", stopped: "stopped" };
const monitorState: Record<AgentStatus, AgentMonitorState> = { running: "running", waiting: "waiting", failed: "failed", done: "finished", idle: "finished", paused: "paused", stopped: "cancelled" };
const mapStatus: Record<AgentStatus, MapAgentStatus> = { running: "running", waiting: "waiting", failed: "failed", done: "done", idle: "done", paused: "queued", stopped: "done" };
/** The Monitor draws these five itself. The other tools bring their mark. */
const plainKind: Partial<Record<ToolId, AgentStepKind>> = { read: "read", search: "search", edit: "edit", bash: "run", web: "web" };

/** A step as a call of its tool: a command is the input and what it printed the output, anything else says what it did. */
function callOf(step: AgentStep): ToolCall {
    const [first, ...rest] = (step.output ?? "").split("\n");
    const command = first.startsWith("$ ");
    const output = command ? rest.join("\n") : step.output;
    return {
        id: step.id,
        status: step.state === "failed" ? "failed" : step.state === "done" ? "done" : "running",
        input: command ? first.slice(2) : step.label,
        output: step.state === "failed" ? undefined : output,
        error: step.state === "failed" ? output : undefined,
        at: step.at,
        duration: step.took,
    };
}

/** Agents in the layout in front: a list and the agent in front (Notion), or the tree of cards (Classic). */
export function Page() {
    return useLayout() === "notion" ? <NotionAgents /> : <ClassicAgents />;
}

function ClassicAgents() {
    const dash = useDashboard();
    const now = useClock();
    const chief = dash.byId.get("chief");
    // Open at first: the branches where a sub-agent still works. The others fold to one line.
    const [collapsed, setCollapsed] = useState<string[]>(() => dash.leads.filter((lead) => !subsOf(lead.id, dash.agents).some((sub) => sub.status === "running")).map((lead) => lead.id));
    // Calls the owner ran again by hand, by agent and tool.
    const [replays, setReplays] = useState<Record<string, ToolCall[]>>({});
    const timers = useRef<ReturnType<typeof setTimeout>[]>([]);
    useEffect(() => () => timers.current.forEach(clearTimeout), []);
    const detail = useRef<HTMLElement>(null);
    const list = useRef<HTMLElement>(null);
    // The tree nests each card inside its parent's, so one click calls onSelect for the card and then for every card
    // above it: only the first call of a click counts.
    const clicked = useRef(false);

    // The agent in depth: the one asked for, or at first the one that needs the owner most.
    const first = dash.needsYou.find((agent) => agent.kind === "workspace") ?? dash.running[0] ?? chief;
    useEffect(() => {
        if (!dash.selected && first) selectAgent(first.id);
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, []);
    const projects = useProjects();
    const scope = useScope();
    // A project shows its own workspaces' agents under Chief, who works across every project.
    const leads = scope ? dash.leads.filter((item) => projectOfWorkspace(projects, item.workspace)?.id === scope.id) : dash.leads;
    const family = new Set(["chief", ...leads.flatMap((item) => [item.id, ...subsOf(item.id, dash.agents).map((sub) => sub.id)])]);
    const picked = dash.byId.get(dash.selected ?? "") ?? first;
    const agent = picked && family.has(picked.id) ? picked : (leads.find((item) => item.status === "waiting") ?? leads[0] ?? chief);
    if (!chief || !agent) return null;
    const project = projectOfWorkspace(projects, agent.workspace);

    const tree = (item: DashAgent): TreeAgent => ({
        id: item.id,
        name: item.name,
        task: item.task,
        model: item.model,
        avatar: <AgentMark agent={item} />,
        status: treeStatus[item.status],
        ask: item.ask?.question,
        error: item.error,
        cost: item.cost,
        started: item.started,
        ended: item.ended,
        children: (item.kind === "chief" ? leads : subsOf(item.id, dash.agents)).map(tree),
    });
    const select = (id: string) => {
        if (clicked.current) return;
        clicked.current = true;
        queueMicrotask(() => (clicked.current = false));
        selectAgent(id);
        // Stacked (a narrow tab): the agent's card is below the list, so it comes into view.
        const stacked = detail.current && list.current && detail.current.getBoundingClientRect().top >= list.current.getBoundingClientRect().bottom;
        if (stacked) detail.current?.scrollIntoView({ behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth", block: "start" });
    };

    const lead = agent.kind === "workspace";
    const workspace = workspaceById.get(agent.id);
    const steps: AgentRunStep[] = agent.steps.map((step) => ({
        id: step.id,
        label: step.label,
        kind: plainKind[step.tool],
        icon: plainKind[step.tool] ? undefined : <ToolMark tool={step.tool} />,
        state: step.state === "waiting" ? "queued" : step.state,
        since: toReal(step.at),
        took: step.took,
        tool: toolById.get(step.tool)?.name,
        // The step's card: the command or the place on one line of code, and under it what came out, when and where.
        output: step.output?.split("\n")[0],
        detail: [...(step.output?.split("\n").slice(1) ?? []), `${fmt.clock(step.at)} on ${hosts[agent.host].name}`].join(". "),
    }));
    // The tools show the agent with the ones that work with it: a workspace's agent and its sub-agents.
    const head = agent.kind === "sub" ? (dash.byId.get(agent.parent ?? "") ?? agent) : agent;
    const teamOf = agent.kind === "chief" ? [agent] : [head, ...subsOf(head.id, dash.agents)];
    const calls = (owner: DashAgent, tool: ToolId) => [...owner.steps.filter((step) => step.tool === tool && step.state !== "waiting").map(callOf), ...(replays[`${owner.id}:${tool}`] ?? [])];
    const replay = (source: ToolCall, input: unknown, tool: string, ownerId: string) => {
        const owner = dash.byId.get(ownerId) ?? agent;
        const key = `${owner.id}:${tool}`;
        const id = `again-${clockNow()}`;
        const put = (call: ToolCall) => setReplays((all) => ({ ...all, [key]: [...(all[key] ?? []).filter((item) => item.id !== id), call] }));
        put({ id, status: "running", input, at: clockNow(), replay: true });
        say(`Running again: ${typeof input === "string" ? input : (toolById.get(tool as ToolId)?.name ?? tool)}`);
        timers.current.push(setTimeout(() => put({ id, status: source.status === "failed" ? "failed" : "done", input, output: source.output, error: source.error, at: clockNow(), duration: source.duration ?? 800, replay: true }), 1600));
    };

    return (
        <PageFrame id="agents">
            <div className="mb-3 flex items-center gap-3">
                <p className="min-w-0 flex-1 text-[13px]" style={{ color: "var(--at-soft)" }}>
                    {scope ? `${leads.length} ${leads.length === 1 ? "workspace" : "workspaces"} of ${scope.name}, under Chief.` : "Every project's workspaces, under Chief."}
                </p>
                <ProjectPicker />
            </div>
            {/* The card of the agent in depth carries the accent, around the tree's own shadow. Written three attributes deep, to hold under the pointer too. */}
            <style>{`.aui-theme.aui-theme .ui-agtc__card[data-card="${agent.id}"][data-card][data-card] { box-shadow: 0 0 0 1.5px var(--at-accent), var(--ui-agtc-shadow); }`}</style>
            <div className="grid items-start gap-4 @[1040px]:grid-cols-[minmax(0,1fr)_548px]">
                <section ref={list} data-demo="agents-tree" className="min-w-0">
                    <AgentTree
                        className="!max-w-none"
                        root={tree(chief)}
                        now={now}
                        collapsed={collapsed}
                        onCollapsedChange={setCollapsed}
                        onSelect={(item) => select(item.id)}
                        onResolve={(item, action) => (action === "approve" ? dash.allow(item.id) : action === "reject" ? dash.deny(item.id) : action === "retry" ? dash.retry(item.id) : dash.dismiss(item.id))}
                    />
                </section>
                <aside ref={detail} data-demo="agents-detail" aria-label={`${agent.name}, in depth`} className="grid min-w-0 scroll-mt-2 gap-4 @[1040px]:sticky @[1040px]:top-2">
                    <div data-demo="agents-monitor">
                        <AgentMonitor
                            key={agent.id}
                            className="!max-w-none"
                            state={monitorState[agent.status]}
                            agent={{ name: agent.name, role: `${agent.model} on ${hosts[agent.host].name}`, mark: <AgentMark agent={agent} /> }}
                            steps={steps}
                            since={toReal(agent.started)}
                            until={agent.ended !== undefined ? toReal(agent.ended) : undefined}
                            pausedFor={dash.pausedFor(agent.id)}
                            cost={branchCost(agent.id, dash.agents)}
                            ask={agent.ask ? { title: agent.ask.title, command: agent.ask.command, icon: <ToolMark tool="bash" /> } : undefined}
                            outcome={lead && workspace ? { added: workspace.added, removed: workspace.removed } : { note: agent.preview }}
                            error={agent.error}
                            onAllow={() => dash.allow(agent.id)}
                            onDecline={() => dash.deny(agent.id)}
                            onPause={lead ? () => dash.pause(agent.id) : undefined}
                            onResume={lead ? () => dash.resume(agent.id) : undefined}
                            onCancel={lead ? () => dash.stop(agent.id) : undefined}
                            onRetry={lead ? () => dash.retry(agent.id) : undefined}
                            onOpenLog={agent.workspace ? () => dash.open(agent.id) : undefined}
                        />
                    </div>
                    <div data-demo="agents-tools">
                        <ToolAccessMap
                            key={`tools-${head.id}`}
                            className="!max-w-none"
                            title="Tools"
                            tools={[
                                ...tools.map((tool) => ({ id: tool.id, name: tool.name, icon: <ToolMark tool={tool.id} />, description: tool.does })),
                                // The tools of the agent's project: only its own project's Jira, Notion or Slack.
                                ...(project?.tools ?? []).map((connection) => ({ id: `project:${connection.tool}`, name: projectToolById.get(connection.tool)?.name ?? connection.tool, icon: <BrandMark id={connection.tool} size={14} bare />, description: `${project?.name}'s ${projectToolById.get(connection.tool)?.name}: ${connection.write ? "reads and writes" : "reads"} ${and(connection.sees)}` })),
                            ]}
                            agents={teamOf.map((member) => ({ id: member.id, name: member.name, model: member.model, avatar: <AgentMark agent={member} />, status: mapStatus[member.status], task: member.task, tools: [...toolsOf(member).map((tool) => ({ id: tool, calls: calls(member, tool) })), ...(member.kind === "chief" ? [] : (project?.tools ?? []).map((connection) => ({ id: `project:${connection.tool}`, calls: [] })))] }))}
                            agent={agent.id}
                            onAgentChange={selectAgent}
                            formatTime={fmt.clock}
                            onReplay={(call, input, tool, owner) => replay(call, input, tool.id, owner.id)}
                        />
                    </div>
                </aside>
            </div>
        </PageFrame>
    );
}
