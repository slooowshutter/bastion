"use client";

// affectUI blocks on the landing page, live and wearing the theme, for the chapters that name one (`chapter.block` in content.ts).
// They are the Dashboard's own blocks with the Dashboard's own world (app/dashboard), so what the page shows beside the app
// is what the app's Dashboard shows inside it. Each is about 380 px wide. A variant places `<ChapterBlock id={chapter.block} />`.

import { useState, type ReactNode } from "react";
import { AgentMonitor, type AgentMonitorState, type AgentRunStep, type AgentStepKind } from "@/components/ui/agent-monitor-clean";
import { CompactBreakdown } from "@/components/ui/compact-breakdown-clean";
import { AuiTheme } from "../dashboard/aui-theme";
import { branchCost, fmt, hosts, spend, toolById, workspaceById, type AgentStatus, type ToolId } from "../dashboard/data";
import { AgentMark, ToolMark } from "../dashboard/kit";
import { toReal, useDashboard } from "../dashboard/state";
import { IdeProvider } from "../shared/ide-state";

const monitorState: Record<AgentStatus, AgentMonitorState> = { running: "running", waiting: "waiting", failed: "failed", done: "finished", idle: "finished", paused: "paused", stopped: "cancelled" };
const plainKind: Partial<Record<ToolId, AgentStepKind>> = { read: "read", search: "search", edit: "edit", bash: "run", web: "web" };

/** One agent at work: the one that waits for the owner. Allow, decline, pause and retry all answer. */
function Fleet() {
    const dash = useDashboard();
    const agent = dash.byId.get("tie-break") ?? dash.leads[0];
    if (!agent) return null;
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
        output: step.output?.split("\n")[0],
        detail: [...(step.output?.split("\n").slice(1) ?? []), `${fmt.clock(step.at)} on ${hosts[agent.host].name}`].join(". "),
    }));
    return (
        <AgentMonitor
            className="!max-w-none"
            state={monitorState[agent.status]}
            agent={{ name: agent.name, role: `${agent.model} on ${hosts[agent.host].name}`, mark: <AgentMark agent={agent} /> }}
            steps={steps}
            since={toReal(agent.started)}
            until={agent.ended !== undefined ? toReal(agent.ended) : undefined}
            pausedFor={dash.pausedFor(agent.id)}
            cost={branchCost(agent.id, dash.agents)}
            ask={agent.ask ? { title: agent.ask.title, command: agent.ask.command, icon: <ToolMark tool="bash" /> } : undefined}
            outcome={workspace ? { added: workspace.added, removed: workspace.removed } : { note: agent.preview }}
            error={agent.error}
            onAllow={() => dash.allow(agent.id)}
            onDecline={() => dash.deny(agent.id)}
            onPause={() => dash.pause(agent.id)}
            onResume={() => dash.resume(agent.id)}
            onCancel={() => dash.stop(agent.id)}
            onRetry={() => dash.retry(agent.id)}
        />
    );
}

const periods = [
    { id: "today", label: "Today" },
    { id: "week", label: "Week" },
];
/** One hue for the parts of a total: the accent, lighter for each smaller part. */
const tints = [100, 76, 56, 40, 28, 19, 13];

/** What the day cost, by workspace: the four largest and the rest as one, so the block stays small. The period switches. */
function Usage() {
    const [period, setPeriod] = useState<"today" | "week">("today");
    const all = spend[period].parts;
    const parts = [...all.slice(0, 4), { id: "others", label: `${all.length - 4} other workspaces`, value: all.slice(4).reduce((sum, part) => sum + part.value, 0) }];
    return (
        <CompactBreakdown
            className="!max-w-none"
            title="Spend by workspace"
            periods={periods}
            period={period}
            onPeriodChange={(id) => setPeriod(id === "week" ? "week" : "today")}
            items={parts.map((part, index) => ({ ...part, color: `color-mix(in srgb, var(--at-accent) ${tints[index] ?? 10}%, var(--at-raised))` }))}
            delta={spend[period].change}
            format={fmt.cost}
            totalLabel={period === "today" ? "Today, at API prices" : "This week, at API prices"}
        />
    );
}

export const blocks: Record<string, () => ReactNode> = { fleet: Fleet, usage: Usage };

/**
 * The live block of a chapter, or nothing when the chapter names none.
 * It brings its own small world (the Dashboard reads the workspaces' states), so it works anywhere on the page.
 */
export function ChapterBlock({ id, className }: { id?: string; className?: string }) {
    const Block = id ? blocks[id] : undefined;
    if (!Block) return null;
    return (
        <IdeProvider>
            <AuiTheme className={className}>
                <Block />
            </AuiTheme>
        </IdeProvider>
    );
}
