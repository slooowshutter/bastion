"use client";

// Agents, in the Notion layout: no tree of cards. On the left, every agent as one row in a list grouped by what it
// needs (needs you, running, done), with its sub-agents as quiet indented rows under it. On the right, the agent in
// front: what it waits for, its steps as to-dos, the tools it called, and what you can do with it. Every number and
// every answer is the Dashboard's own (app/dashboard/state.ts).

import { CircleAlert, Hand, Pause, Play, Square, X } from "lucide-react";
import { branchCost, fmt, hosts, subsOf, toolById, workspaceById, type AgentStatus, type DashAgent, type StepState, type ToolId } from "../dashboard/data";
import { AgentMark, ToolMark } from "../dashboard/kit";
import { selectAgent, useClock, useDashboard, type Dashboard } from "../dashboard/state";
import { setHomeMode } from "../variants/v11-home-mode";
import { BrandMark, ProjectName, ProjectPicker, openProject, projectOfWorkspace, useProjects, useScope } from "../shared/project-tools";
import { and, toolById as projectToolById } from "../dashboard/pages/projects.data";
import { Button, Callout, Facts, Heading, Spinner, Status, Tag, mono, n, stroke, tones, type Tone } from "./notion";

const statusLook: Record<AgentStatus, { tone: Tone; label: string }> = {
    running: { tone: "blue", label: "Running" },
    waiting: { tone: "orange", label: "Needs you" },
    failed: { tone: "red", label: "Failed" },
    done: { tone: "green", label: "Done" },
    idle: { tone: "default", label: "Idle" },
    paused: { tone: "yellow", label: "Paused" },
    stopped: { tone: "default", label: "Stopped" },
};

function AgentStatusPill({ status }: { status: AgentStatus }) {
    const look = statusLook[status];
    return (
        <Status tone={look.tone} busy={status === "running"}>
            {look.label}
        </Status>
    );
}

/** A step as a to-do: ticked when done, turning while it runs, red when it failed, an empty box while it waits on you. */
function StepBox({ state }: { state: StepState }) {
    if (state === "running") return <Spinner size={14} label="Running" />;
    if (state === "done")
        return (
            <span role="img" aria-label="Done" className="flex size-4 shrink-0 items-center justify-center rounded-[3px]" style={{ background: n.accent }}>
                <svg viewBox="0 0 12 12" width="10" height="10" aria-hidden>
                    <path d="M2.5 6.2 5 8.5 9.5 3.5" fill="none" stroke="var(--theme-window)" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" />
                </svg>
            </span>
        );
    if (state === "failed")
        return (
            <span role="img" aria-label="Failed" className="flex size-4 shrink-0 items-center justify-center rounded-[3px]" style={{ background: tones.red.dot }}>
                <X size={11} strokeWidth={3} color="#fff" />
            </span>
        );
    return <Square size={16} strokeWidth={1.75} role="img" aria-label="Waiting for you" style={{ color: tones.orange.dot }} />;
}

// The list ------------------------------------------------------------------------------------------------------------

function LeadRow({ agent, dash, now, selected, showProject }: { agent: DashAgent; dash: Dashboard; now: number; selected: string; showProject: boolean }) {
    const subs = agent.kind === "chief" ? [] : subsOf(agent.id, dash.agents);
    const projects = useProjects();
    const project = showProject ? projectOfWorkspace(projects, agent.workspace) : undefined;
    const on = selected === agent.id;
    return (
        <li style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}>
            <button
                type="button"
                onClick={() => selectAgent(agent.id)}
                aria-current={on ? "true" : undefined}
                data-agent-row={agent.id}
                className={`flex w-full items-center gap-3 px-3.5 py-2.5 text-left transition-colors duration-100 ${on ? "bg-[color-mix(in_srgb,var(--theme-accent)_12%,transparent)]" : "hover:bg-[var(--theme-tint)]"}`}
            >
                <AgentMark agent={agent} size={24} />
                <span className="min-w-0 flex-1">
                    <span className="flex min-w-0 items-center gap-2">
                        <span className="truncate text-[14px] font-medium" style={{ color: n.text }}>
                            {agent.name}
                        </span>
                        {project ? <ProjectName project={project} size={13} className="shrink-0 text-[12.5px] text-[var(--theme-faint)]" /> : null}
                    </span>
                    <span className="mt-0.5 block truncate text-[13px]" style={{ color: n.soft }}>
                        {agent.task}
                    </span>
                </span>
                <span className="hidden w-[160px] justify-end @[900px]:flex">
                    <Tag>{agent.model}</Tag>
                </span>
                <span className="flex w-[104px] justify-end">
                    <AgentStatusPill status={agent.status} />
                </span>
                <span className="hidden w-[88px] whitespace-nowrap text-right text-[13px] tabular-nums @[760px]:block" style={{ color: n.soft }}>
                    {fmt.span((agent.ended ?? now) - agent.started)}
                </span>
                <span className="w-[58px] text-right text-[13.5px] tabular-nums" style={{ color: n.text }}>
                    {fmt.cost(branchCost(agent.id, dash.agents))}
                </span>
            </button>
            {subs.length ? (
                <ul className="pb-1.5 pl-[50px] pr-3.5">
                    {subs.map((sub) => {
                        const subOn = selected === sub.id;
                        return (
                            <li key={sub.id}>
                                <button
                                    type="button"
                                    onClick={() => selectAgent(sub.id)}
                                    aria-current={subOn ? "true" : undefined}
                                    className={`flex h-8 w-full items-center gap-2.5 rounded-[6px] pl-3 pr-1 text-left text-[13px] transition-colors duration-100 ${subOn ? "bg-[color-mix(in_srgb,var(--theme-accent)_12%,transparent)]" : "hover:bg-[var(--theme-tint)]"}`}
                                    style={{ boxShadow: `inset 1px 0 0 ${n.line}` }}
                                >
                                    <AgentMark agent={sub} size={20} />
                                    <span className="shrink-0" style={{ color: n.text }}>
                                        {sub.name}
                                    </span>
                                    <span className="min-w-0 flex-1 truncate" style={{ color: n.soft }}>
                                        {sub.task}
                                    </span>
                                    <span className="size-[7px] shrink-0 rounded-full" title={statusLook[sub.status].label} style={{ background: tones[statusLook[sub.status].tone].dot }} />
                                    <span className="w-[50px] shrink-0 text-right tabular-nums" style={{ color: n.soft }}>
                                        {fmt.cost(sub.cost)}
                                    </span>
                                </button>
                            </li>
                        );
                    })}
                </ul>
            ) : null}
        </li>
    );
}

// The agent in front --------------------------------------------------------------------------------------------------

function AgentDetail({ agent, dash, now }: { agent: DashAgent; dash: Dashboard; now: number }) {
    const workspace = workspaceById.get(agent.kind === "sub" ? (agent.parent ?? "") : agent.id);
    const lead = agent.kind === "workspace";
    const parent = agent.kind === "sub" ? dash.byId.get(agent.parent ?? "") : undefined;
    // The tools it called, with how many times, in the order it first called them.
    const used = agent.steps.reduce<Map<ToolId, number>>((all, step) => all.set(step.tool, (all.get(step.tool) ?? 0) + 1), new Map());
    const project = projectOfWorkspace(useProjects(), agent.workspace);
    return (
        <div>
            <div className="flex items-start gap-3">
                <AgentMark agent={agent} size={32} />
                <div className="min-w-0 flex-1">
                    <h2 className="text-[18px] font-semibold leading-[1.3] tracking-[-0.01em]" style={{ color: n.text }}>
                        {agent.name}
                    </h2>
                    <p className="mt-0.5 text-[13.5px]" style={{ color: n.soft }}>
                        {agent.task}
                    </p>
                </div>
                <AgentStatusPill status={agent.status} />
            </div>

            {agent.status === "waiting" && agent.ask ? (
                <div className="mt-5">
                    <Callout
                        tone="orange"
                        icon={<Hand size={18} strokeWidth={stroke} />}
                        actions={
                            <>
                                <Button tone="primary" onClick={() => dash.allow(agent.id)}>
                                    Allow
                                </Button>
                                <Button onClick={() => dash.deny(agent.id)}>Deny</Button>
                            </>
                        }
                    >
                        <p className="font-medium">
                            {agent.ask.title} on {hosts[agent.ask.host].name}
                        </p>
                        <p className="mt-0.5" style={{ color: n.soft }}>
                            {agent.ask.question}
                        </p>
                        {agent.ask.command ? (
                            <p className={`mt-2 rounded-[6px] px-3 py-2 ${mono} text-[12.5px]`} style={{ background: "rgba(0,0,0,0.22)", color: n.text }}>
                                <span className="select-none" style={{ color: tones.orange.dot }}>
                                    ${" "}
                                </span>
                                {agent.ask.command}
                            </p>
                        ) : null}
                    </Callout>
                </div>
            ) : null}
            {agent.status === "failed" ? (
                <div className="mt-5">
                    <Callout
                        tone="red"
                        icon={<CircleAlert size={18} strokeWidth={stroke} />}
                        actions={
                            <>
                                <Button onClick={() => dash.retry(agent.id)}>Try again</Button>
                                <Button tone="ghost" onClick={() => dash.dismiss(agent.id)}>
                                    Set aside
                                </Button>
                            </>
                        }
                    >
                        <p className="font-medium">It stopped on an error</p>
                        <p className="mt-0.5" style={{ color: n.soft }}>
                            {agent.error}
                        </p>
                    </Callout>
                </div>
            ) : null}

            <div className="mt-5">
                <Facts
                    rows={[
                        ["Model", `${agent.model}, ${agent.harness}`],
                        ["Runs on", hosts[agent.host].name],
                        ...(project
                            ? ([
                                  [
                                      "Project",
                                      <button key="project" type="button" onClick={() => openProject(project.id)} className="-mx-1 rounded-[4px] px-1 transition-colors duration-100 hover:bg-[var(--theme-tint)]">
                                          <ProjectName project={project} />
                                      </button>,
                                  ],
                              ] as [string, React.ReactNode][])
                            : []),
                        ...(workspace ? ([["Workspace", workspace.title]] as [string, string][]) : []),
                        ...(parent ? ([["Started by", parent.name]] as [string, string][]) : []),
                        ["Time", `${fmt.span((agent.ended ?? now) - agent.started)}, since ${fmt.clock(agent.started)}`],
                        ["Cost", `${fmt.cost(branchCost(agent.id, dash.agents))}, ${fmt.compact(agent.tokens)} tokens`],
                    ]}
                />
            </div>

            <Heading className="mt-7" count={agent.steps.length}>
                Steps
            </Heading>
            <ul className="mt-2">
                {agent.steps.map((step) => (
                    <li key={step.id} className="flex gap-2.5 py-1">
                        <span className="flex h-[22px] w-4 shrink-0 items-center justify-center">
                            <StepBox state={step.state} />
                        </span>
                        <div className="min-w-0 flex-1">
                            <p className="flex items-center gap-2 text-[14px] leading-[22px]" style={{ color: step.state === "done" ? n.soft : n.text }}>
                                <span className="shrink-0" style={{ color: n.soft }}>
                                    <ToolMark tool={step.tool} size={14} />
                                </span>
                                <span className="min-w-0">{step.label}</span>
                                {step.took ? (
                                    <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: n.faint }}>
                                        {fmt.span(step.took)}
                                    </span>
                                ) : null}
                            </p>
                            {step.output ? (
                                <p className={`mt-0.5 ${mono} text-[12.5px] leading-[19px] [overflow-wrap:anywhere]`} style={{ color: n.soft }}>
                                    {step.output.split("\n")[0]}
                                </p>
                            ) : null}
                        </div>
                    </li>
                ))}
            </ul>

            {used.size ? (
                <>
                    <Heading className="mt-7">Tools it called</Heading>
                    <div className="mt-2.5 flex flex-wrap gap-1.5">
                        {[...used.entries()].map(([tool, count]) => (
                            <span key={tool} className="inline-flex h-7 items-center gap-1.5 rounded-[6px] px-2 text-[13px]" style={{ color: n.text, boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                                <span style={{ color: n.soft }}>
                                    <ToolMark tool={tool} size={13} />
                                </span>
                                {toolById.get(tool)?.name ?? tool}
                                <span className="tabular-nums" style={{ color: n.faint }}>
                                    {count}
                                </span>
                            </span>
                        ))}
                    </div>
                </>
            ) : null}

            {project && agent.kind !== "chief" ? (
                <>
                    <Heading className="mt-7" count={project.tools.length}>
                        {project.name}&apos;s tools
                    </Heading>
                    {project.tools.length ? (
                        <ul className="mt-2">
                            {project.tools.map((connection) => (
                                <li key={connection.tool} className="flex items-center gap-2.5 py-1.5 text-[14px]">
                                    <BrandMark id={connection.tool} size={24} />
                                    <span className="min-w-0 flex-1">
                                        <span className="block" style={{ color: n.text }}>
                                            {projectToolById.get(connection.tool)?.name}
                                        </span>
                                        <span className="block truncate text-[12.5px]" style={{ color: n.soft }}>
                                            Sees {and(connection.sees)}
                                        </span>
                                    </span>
                                    {connection.expired ? <Status tone="orange">Sign in again</Status> : <Tag tone={connection.write ? "blue" : "default"}>{connection.write ? "Read and write" : "Read only"}</Tag>}
                                </li>
                            ))}
                        </ul>
                    ) : (
                        <p className="mt-2 text-[14px]" style={{ color: n.soft }}>
                            {project.name} has no tool yet.
                        </p>
                    )}
                </>
            ) : null}

            <div className="mt-7 flex flex-wrap items-center gap-2">
                {workspace ? (
                    <Button
                        onClick={() => {
                            dash.open(agent.kind === "sub" ? (agent.parent ?? agent.id) : agent.id);
                            setHomeMode(false);
                        }}
                    >
                        Open the workspace
                    </Button>
                ) : null}
                {lead && agent.status === "running" ? (
                    <Button tone="ghost" icon={Pause} onClick={() => dash.pause(agent.id)}>
                        Pause
                    </Button>
                ) : null}
                {lead && agent.status === "paused" ? (
                    <Button tone="ghost" icon={Play} onClick={() => dash.resume(agent.id)}>
                        Go on
                    </Button>
                ) : null}
                {lead && (agent.status === "running" || agent.status === "paused") ? (
                    <Button tone="ghost" onClick={() => dash.stop(agent.id)}>
                        Stop
                    </Button>
                ) : null}
            </div>
        </div>
    );
}

// The page ------------------------------------------------------------------------------------------------------------

const groups: { id: string; label: string; tone: Tone; has: (status: AgentStatus) => boolean }[] = [
    { id: "needs", label: "Needs you", tone: "orange", has: (status) => status === "waiting" || status === "failed" },
    { id: "running", label: "Running", tone: "blue", has: (status) => status === "running" || status === "paused" },
    { id: "done", label: "Done", tone: "green", has: (status) => status === "done" || status === "idle" || status === "stopped" },
];

export function NotionAgents() {
    const dash = useDashboard();
    const now = useClock();
    const projects = useProjects();
    const scope = useScope();
    const chief = dash.byId.get("chief");
    const first = dash.needsYou.find((agent) => agent.kind === "workspace") ?? dash.running[0] ?? chief;
    const agent = dash.byId.get(dash.selected ?? "") ?? first;
    if (!agent) return null;
    // Chief works across every project: it shows with All projects. A project shows its own workspaces' agents.
    const leads = scope ? dash.leads.filter((item) => projectOfWorkspace(projects, item.workspace)?.id === scope.id) : chief ? [chief, ...dash.leads] : dash.leads;
    const family = new Set(leads.flatMap((item) => [item.id, ...subsOf(item.id, dash.agents).map((sub) => sub.id)]));
    const counted = scope ? dash.agents.filter((item) => family.has(item.id)) : dash.agents;
    const total = counted.reduce((sum, item) => sum + item.cost, 0);
    // The agent in front stays in the project in front: another project's agent gives way to this one's first.
    const front = scope && !family.has(agent.id) ? (leads.find((item) => item.status === "waiting") ?? leads[0]) : agent;

    return (
        <div data-dashboard-page="agents" data-layout="notion" className="@container h-full overflow-hidden">
            <div className="grid h-full @[980px]:grid-cols-[minmax(0,1fr)_minmax(380px,460px)]">
                <div className="min-w-0 overflow-y-auto px-[clamp(20px,2.5cqw,40px)] pb-16 pt-4 [scrollbar-width:thin]">
                    <div className="flex flex-wrap items-center gap-x-4 gap-y-2">
                        <p className="min-w-0 flex-1 text-[14px]" style={{ color: n.soft }}>
                            <span className="font-semibold" style={{ color: n.text }}>
                                {counted.length} agents
                            </span>{" "}
                            today{scope ? ` in ${scope.name}` : ""}, {counted.filter((item) => item.status === "running").length} running, {fmt.cost(total)} spent at API prices.
                        </p>
                        <ProjectPicker />
                    </div>
                    {scope && !leads.length ? (
                        <p className="mt-6 text-[14px]" style={{ color: n.soft }}>
                            No agent works in {scope.name} today.
                        </p>
                    ) : null}
                    {groups.map((group) => {
                        const rows = leads.filter((item) => group.has(item.status));
                        if (!rows.length) return null;
                        return (
                            <section key={group.id} className="mt-6">
                                <div className="flex items-center gap-2">
                                    <Status tone={group.tone}>{group.label}</Status>
                                    <span className="text-[13.5px] tabular-nums" style={{ color: n.faint }}>
                                        {rows.length}
                                    </span>
                                </div>
                                <ul className="mt-2.5 overflow-hidden rounded-[10px]" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                                    {rows.map((item) => (
                                        <LeadRow key={item.id} agent={item} dash={dash} now={now} selected={front?.id ?? ""} showProject={!scope} />
                                    ))}
                                </ul>
                            </section>
                        );
                    })}
                </div>
                {front ? (
                    <aside aria-label={`${front.name}, in depth`} className="min-w-0 overflow-y-auto px-7 pb-16 pt-4 [scrollbar-width:thin]" style={{ boxShadow: `inset 1px 0 0 ${n.line}` }}>
                        <AgentDetail key={front.id} agent={front} dash={dash} now={now} />
                    </aside>
                ) : null}
            </div>
        </div>
    );
}
