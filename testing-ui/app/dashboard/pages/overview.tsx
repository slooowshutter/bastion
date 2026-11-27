"use client";

// Overview: what is happening across everything, right now.
// The hero is affectUI's Mission Control: what happened since the owner looked, who runs under whom, what needs an
// answer. Under it, the last three hours as one lane per agent (Agent Lanes) and the day's dollars by workspace
// (Compact Breakdown). Every answer goes through state.ts, so the count of the page list follows.

import { useState } from "react";
import { AgentLanes, type LaneTask } from "@/components/ui/agent-lanes-clean";
import { CompactBreakdown } from "@/components/ui/compact-breakdown-clean";
import { MissionControl, type MissionAgent } from "@/components/ui/mission-control-clean";
import { branchCost, claudeAccounts, fmt, lastSeen, spend, subsOf, type DashAgent } from "../data";
import { setDashboardPage } from "../index";
import { AgentMark, PageFrame } from "../kit";
import { selectAgent, useClock, useDashboard } from "../state";
import { useLayout } from "../../notion-layout/store";
import { NotionOverview } from "../../notion-layout/home";

const HOURS = 3 * 3_600_000;
const periods = [
    { id: "today", label: "Today" },
    { id: "week", label: "Week" },
];
/** One hue for the parts of a total: the accent, lighter for each smaller part. */
const tints = [100, 76, 56, 40, 28, 19, 13];

/** The Overview in the layout in front: Notion's page, or the Classic one below. */
export function Page() {
    return useLayout() === "notion" ? <NotionOverview /> : <ClassicOverview />;
}

function ClassicOverview() {
    const dash = useDashboard();
    const now = useClock();
    const [period, setPeriod] = useState<"today" | "week">("today");

    const mission = (agent: DashAgent): MissionAgent => ({
        id: agent.id,
        name: agent.name,
        model: agent.model,
        avatar: <AgentMark agent={agent} />,
        status: agent.status === "stopped" || agent.status === "paused" ? "idle" : agent.status,
        task: agent.task,
        ask: agent.ask?.question,
        error: agent.error,
        cost: branchCost(agent.id, dash.agents),
        started: agent.started,
        ended: agent.ended,
        children: subsOf(agent.id, dash.agents).map(mission),
    });
    const openAgent = (id: string) => {
        selectAgent(id);
        setDashboardPage("agents");
    };
    const tasks: LaneTask[] = dash.runs.map((run) => ({ id: run.id, agentId: run.agent, title: run.title, status: run.status, start: run.start, end: run.end, summary: run.summary, ask: run.status === "waiting" ? dash.byId.get(run.agent)?.ask?.question : undefined }));
    // The six biggest parts, and the rest as one.
    const all = spend[period].parts;
    const parts = all.length > 7 ? [...all.slice(0, 6), { id: "others", label: `${all.length - 6} others`, value: all.slice(6).reduce((sum, part) => sum + part.value, 0) }] : all;
    const account = claudeAccounts[0];

    return (
        <PageFrame id="overview">
            <div data-demo="overview-mission">
                <MissionControl
                    title={`${fmt.day(now)}, ${fmt.clock(now)}`}
                    agents={dash.leads.map(mission)}
                    events={dash.events}
                    since={lastSeen}
                    now={now}
                    onApprove={(agent) => dash.allow(agent.id)}
                    onReject={(agent) => dash.deny(agent.id)}
                    onRetry={(agent) => dash.retry(agent.id)}
                    onDismiss={(agent) => dash.dismiss(agent.id)}
                />
            </div>
            <div className="mt-4 grid items-start gap-4 @[1040px]:grid-cols-[minmax(0,1fr)_360px]">
                <div data-demo="overview-timeline">
                    <AgentLanes
                        className="!max-w-none ![--ui-alnc-names:248px]"
                        title="Timeline"
                        span={HOURS}
                        now={now}
                        agents={dash.leads.map((agent) => ({ id: agent.id, name: agent.name, model: agent.model, avatar: <AgentMark agent={agent} /> }))}
                        tasks={tasks}
                        onApprove={(task) => dash.allow(task.agentId)}
                        onReject={(task) => dash.deny(task.agentId)}
                        onOpen={(task) => openAgent(task.agentId)}
                    />
                </div>
                <div data-demo="overview-spend">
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
                        footer={`${account.name} has used ${account.fiveHour}% of its 5-hour window`}
                    />
                </div>
            </div>
        </PageFrame>
    );
}
