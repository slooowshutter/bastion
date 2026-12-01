"use client";

// Usage: what each Claude account has left, which chats wait for a reset, and what the work costs.
// On top, one card for each account (affectUI's Usage Meter): its 5-hour window or its week, what took it, the other
// windows under it with their resets, and the button that makes it the account of new chats.
// Then "Continue at the reset" (TODO.md section 23): the chats that stopped at a usage limit and go on by themselves
// when it resets, each with its own switch and the way to another account, the longest wait, and the order in which
// accounts take over at a limit. Beside it the dollars by model (Compact Breakdown), and under it by workspace, with
// each sub-agent, its model, its tokens and its time (Cost Waterfall). One period for both.

import "./usage.css";
import { useState } from "react";
import { Avatar } from "@/components/ui/avatar";
import { Badge } from "@/components/ui/badge-clean";
import { Button } from "@/components/ui/button-clean";
import { Card, CardContent, CardHeader } from "@/components/ui/card-clean";
import { CompactBreakdown } from "@/components/ui/compact-breakdown-clean";
import { CostWaterfall, type CostStep } from "@/components/ui/cost-waterfall-clean";
import { SegmentedControl } from "@/components/ui/segmented-control-clean";
import { Switch } from "@/components/ui/switch-clean";
import { UsageMeter } from "@/components/ui/usage-meter-clean";
import { say } from "../../data-area/kit";
import { branchCost, fmt, spend, subsOf, today, type DashAgent } from "../data";
import { PageFrame } from "../kit";
import { useClock, useDashboard } from "../state";
import { accountById, accounts, continuesAt, fateOf, longestWaits, orders, shortName, tokensIn, until, usageStore, waiting, weekByModel, weekByWorkspace, when, type AccountWindows, type LongestWait, type Waiting } from "./usage.data";

const count = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;
const windows = [
    { id: "five", label: "5 hours" },
    { id: "week", label: "Week" },
];
const periods = [
    { id: "today", label: "Today" },
    { id: "week", label: "Week" },
];
/** One hue for the parts of a total: the accent, lighter for each smaller part. */
const tints = [100, 72, 50, 34, 22, 14];
/** "Friday 9:00 AM" */
const dayClock = (time: number) => `${new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/Paris", weekday: "long" }).format(time)} ${fmt.clock(time)}`;

/** What Bastion writes in a chat when its limit has reset. After more than a day it says how long the chat waited. */
function continueLine(wait: Waiting): string {
    const days = Math.round((wait.resetsAt - wait.stoppedAt) / 86_400_000);
    return `The usage limit reset at ${fmt.clock(wait.resetsAt)}. Continue the task from where you stopped.${days >= 1 ? ` You waited ${count(days, "day")}. Other work may have changed the main branch. Check before you go on.` : ""}`;
}

export function Page() {
    const dash = useDashboard();
    const now = useClock(20_000);
    const state = usageStore.use();
    /** The waiting chat whose move to another account the owner is about to confirm. */
    const [asking, setAsking] = useState<string | null>(null);

    // Accounts ----------------------------------------------------------------------------------------------------------------
    const meter = (account: AccountWindows) => {
        const five = state.window === "five";
        const shown = five ? account.five : account.week;
        const reset = shown.resetsAt === null ? "starts with its next message" : `resets ${when(shown.resetsAt, now)}`;
        const other = five ? { label: `This week, to ${dayClock(account.week.resetsAt)}`, used: account.week.used } : { label: account.five.resetsAt === null ? "5-hour window, not started" : `5-hour window, to ${fmt.clock(account.five.resetsAt)}`, used: account.five.used };
        const mine = state.newChats === account.id;
        return (
            <UsageMeter
                key={account.id}
                className="!max-w-none"
                title={`${account.name}, ${account.org}`}
                plan={`${account.plan}, ${reset}`}
                total={100}
                unit="%"
                used={shown.parts}
                limits={[{ ...other, total: 100, unit: "%" }, ...(account.fable === null ? [] : [{ label: "Fable this week", used: account.fable, total: 100, unit: "%" }])]}
                periods={windows}
                period={state.window}
                onPeriodChange={(id) => usageStore.set(() => ({ window: id === "week" ? "week" : "five" }))}
                upgradeLabel={mine ? "New chats start here" : "Use for new chats"}
                topUpLabel={mine ? "New chats start here" : "Use for new chats"}
                onUpgrade={() => {
                    usageStore.set(() => ({ newChats: mine ? "auto" : account.id }));
                    say(mine ? "New chats pick their account by themselves again" : `New chats start on ${account.name}`);
                }}
            />
        );
    };

    // Chats that wait ---------------------------------------------------------------------------------------------------------
    const waits = waiting.filter((wait) => !state.moved[wait.id]);
    const fates = waits.map((wait) => fateOf(wait, state, now));
    const armed = waits.filter((_, index) => fates[index].armed);
    const first = waits[0];
    const account = first ? accountById.get(first.account) : undefined;
    /** The account a waiting chat can go on with today: one that has Fable left, outside its own order. */
    const other = accounts.find((item) => item.id !== first?.account && item.fable !== null && item.fable < 100);
    const move = (wait: Waiting) => {
        if (!other) return;
        usageStore.set((s) => ({ moved: { ...s.moved, [wait.id]: other.id } }));
        setAsking(null);
        say(`${wait.chat} goes on with ${other.name}`);
    };
    const arm = (wait: Waiting, on: boolean) => {
        usageStore.set((s) => ({ armed: { ...s.armed, [wait.id]: on } }));
        say(on ? `${wait.chat} continues by itself ${when(wait.resetsAt, now)}` : `${wait.chat} waits for you`);
    };

    /** "Switch accounts at the limit" and the order of each organization. A tab of middle width shows it beside the third account. */
    const orderCard = (demo: string, show: string) => (
        // The Card sets its own "display", so the wrapper is what shows or hides.
        <div data-demo={demo} className={show}>
            <Card as="section" aria-label="Switch accounts at the limit" className="h-full">
                <Switch
                    placement="end"
                    label="Switch accounts at the limit"
                    description={state.autoSwitch ? "A chat moves to the next account of its organization that has usage. It waits only when none has." : "Off: a chat stays on its account, and waits there for the reset."}
                    checked={state.autoSwitch}
                    onChange={(event) => {
                        usageStore.set(() => ({ autoSwitch: event.target.checked }));
                        say(event.target.checked ? "At a limit, chats move to the next account with usage" : "At a limit, chats stay on their account");
                    }}
                />
                <div className="flex flex-wrap gap-2" data-off={!state.autoSwitch || undefined}>
                    {orders.map((order) => (
                        <Badge key={order.org} tone="neutral" size="md">
                            {order.org}: {order.accounts.map((id, index) => `${index ? "then " : "account "}${id}`).join(", ")}
                        </Badge>
                    ))}
                </div>
            </Card>
        </div>
    );

    // The page in one sentence, as Settings says it.
    const b = accountById.get("b");
    const sentence = [
        b ? `On track. Account ${b.id} should reach ${dayClock(b.week.resetsAt).split(" ")[0]}'s reset with room to spare.` : "",
        waits.length && account ? `${count(waits.length, "chat")} of ${shortName(account.id)} ${waits.length === 1 ? "waits" : "wait"} for its Fable limit to reset ${when(first.resetsAt, now)}${armed.length === waits.length ? `, and ${waits.length === 1 ? "continues by itself" : "continue by themselves"}` : ""}.` : "No chat waits for a reset.",
    ].join(" ");

    // Spend -------------------------------------------------------------------------------------------------------------------
    const isToday = state.period === "today";
    const timeOf = (agent: DashAgent) => (agent.ended ?? now) - agent.started;
    const stateOf = (agent: DashAgent): CostStep["status"] => (agent.status === "running" ? "running" : agent.status === "failed" ? "failed" : "done");
    /** One agent's own turns: a row that carries a cost. */
    const turns = (agent: DashAgent, name: string, id = agent.id): CostStep => {
        const input = tokensIn(agent.id, agent.tokens);
        return { id, name, kind: "llm", status: stateOf(agent), model: agent.model, cost: agent.cost, tokensIn: input, tokensOut: agent.tokens - input, duration: timeOf(agent), input: agent.task, output: agent.error ? undefined : agent.preview, error: agent.error };
    };
    /** A workspace: alone when its agent worked alone, else the agent's own turns (named by its task) and each sub-agent under it. */
    const row = (lead: DashAgent): CostStep => {
        const subs = lead.kind === "chief" ? [] : subsOf(lead.id, dash.agents);
        if (!subs.length) return turns(lead, lead.name);
        return { id: lead.id, name: lead.name, kind: "agent", status: [lead, ...subs].some((agent) => agent.status === "running") ? "running" : stateOf(lead), duration: timeOf(lead), input: lead.task, output: lead.preview, children: [turns(lead, lead.task, `${lead.id}.own`), ...subs.map((sub) => turns(sub, sub.name))] };
    };
    const chief = dash.byId.get("chief");
    const costOf = (agent: DashAgent) => (agent.kind === "chief" ? agent.cost : branchCost(agent.id, dash.agents));
    const todaySteps = [...(chief ? [chief] : []), ...dash.leads].sort((x, y) => costOf(y) - costOf(x)).map(row);
    const weekSteps: CostStep[] = weekByWorkspace.map((item) => {
        const input = tokensIn(item.id, item.tokens);
        return { id: item.id, name: item.label, kind: "llm", status: "done", model: item.model, cost: item.cost, tokensIn: input, tokensOut: item.tokens - input, duration: item.hours * 3_600_000, input: item.task };
    });
    const byModel = isToday
        ? [...dash.agents.reduce((sums, agent) => sums.set(agent.model, (sums.get(agent.model) ?? 0) + agent.cost), new Map<string, number>())].map(([label, value]) => ({ label, value: Math.round(value * 100) / 100 })).filter((part) => part.value > 0).sort((x, y) => y.value - x.value)
        : weekByModel;
    const setPeriod = (id: string) => usageStore.set(() => ({ period: id === "week" ? "week" : "today" }));

    return (
        <PageFrame id="usage">
            <p data-demo="usage-summary" className="max-w-[78ch] px-0.5 pb-4 pt-1 text-[14.5px] leading-[1.55]">
                {sentence}
            </p>

            <div data-demo="usage-accounts" className="usage-accounts grid items-start gap-4 @[720px]:grid-cols-2 @[1040px]:grid-cols-3">
                {accounts.map(meter)}
                {orderCard("usage-order-beside", "hidden @[720px]:block @[1040px]:hidden")}
            </div>

            <div className="mt-4 grid items-start gap-4 @[1040px]:grid-cols-[minmax(0,1fr)_360px]">
                <Card as="section" data-demo="usage-waiting" aria-label="Continue at the reset" className="usage-waiting">
                    <CardHeader
                        title="Continue at the reset"
                        description="A chat that stops at a usage limit waits for the reset, then goes on by itself."
                        titleAs="h2"
                        action={
                            <Switch
                                aria-label="Continue at the reset"
                                data-demo="usage-continue"
                                checked={state.continueAtReset}
                                onChange={(event) => {
                                    usageStore.set(() => ({ continueAtReset: event.target.checked, armed: {} }));
                                    say(event.target.checked ? "Chats continue by themselves at the reset" : "At a limit, chats now wait for you");
                                }}
                            />
                        }
                    />
                    <CardContent className="grid gap-4">
                        <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-2">
                            <div className="min-w-0 text-[13px] leading-5">
                                Longest wait
                                <span className="ml-2 text-[12.5px]" style={{ color: "var(--at-soft)" }}>
                                    A limit that resets later than this waits for you
                                </span>
                            </div>
                            <SegmentedControl<LongestWait> variant="tray" size="sm" aria-label="Longest wait" disabled={!state.continueAtReset} value={state.longestWait} onChange={(value) => usageStore.set(() => ({ longestWait: value }))} options={longestWaits.map((item) => ({ value: item.value, label: item.label }))} />
                        </div>

                        {first && account ? (
                            <div className="usage-limit">
                                <div className="flex flex-wrap items-baseline justify-between gap-x-4 gap-y-0.5">
                                    <h3 className="flex items-center gap-2 text-[13px] font-medium leading-5">
                                        <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: "var(--at-amber)" }} />
                                        {first.limit}, {account.name}
                                    </h3>
                                    <p className="text-[12.5px] leading-5 tabular-nums" style={{ color: "var(--at-soft)" }}>
                                        Resets {when(first.resetsAt, now)}, in {until(first.resetsAt, now)}
                                    </p>
                                </div>
                                <p className="mt-0.5 text-[12.5px] leading-[18px]" style={{ color: "var(--at-soft)" }}>
                                    {state.autoSwitch ? `The next account of ${account.org}, ${shortName("c")}, is a Pro plan with no Fable.` : "Chats stay on their account at a limit."} So {waits.length === 1 ? "this chat waits" : `these ${waits.length} chats wait`}.
                                </p>
                                <ul className="mt-2 grid">
                                    {waits.map((wait, index) => {
                                        const fate = fates[index];
                                        const place = armed.indexOf(wait);
                                        return (
                                            <li key={wait.id} className="usage-wait" data-wait={wait.id} data-armed={fate.armed || undefined}>
                                                <Avatar kind="agent" seed={wait.id} name={wait.chat} size={24} />
                                                <div className="min-w-0 flex-1">
                                                    <p className="truncate text-[13px] font-medium leading-5">{wait.chat}</p>
                                                    <p className="truncate text-[12.5px] leading-[18px]" style={{ color: "var(--at-soft)" }}>
                                                        {wait.workspace}, stopped at {fmt.clock(wait.stoppedAt)}
                                                    </p>
                                                </div>
                                                {asking === wait.id && other ? (
                                                    <div className="usage-wait__confirm">
                                                        <p className="text-[12.5px] leading-[18px]">
                                                            {other.name} is your {other.org.toLowerCase()} account. Its first request reads the whole chat again, with no cache.
                                                        </p>
                                                        <div className="flex shrink-0 gap-2">
                                                            <Button variant="ghost" size="sm" onClick={() => setAsking(null)}>
                                                                Keep waiting
                                                            </Button>
                                                            <Button variant="primary" size="sm" onClick={() => move(wait)}>
                                                                Continue
                                                            </Button>
                                                        </div>
                                                    </div>
                                                ) : (
                                                    <div className="usage-wait__side">
                                                        <span className="text-[12.5px] leading-5 tabular-nums" style={{ color: fate.armed ? "var(--at-soft)" : "var(--at-amber)" }}>
                                                            {fate.armed ? (place === 0 ? `Continues ${when(continuesAt(wait, 0), now)}` : `Then ${place * 30} seconds later`) : fate.tooFar ? "Waits for you, the reset is too far" : "Waits for you"}
                                                        </span>
                                                        <Switch size="sm" aria-label={`Continue ${wait.chat} by itself at the reset`} disabled={fate.tooFar} checked={fate.armed} onChange={(event) => arm(wait, event.target.checked)} />
                                                        {other ? (
                                                            <Button variant="secondary" size="sm" onClick={() => setAsking(wait.id)}>
                                                                Continue on {shortName(other.id)}
                                                            </Button>
                                                        ) : null}
                                                    </div>
                                                )}
                                            </li>
                                        );
                                    })}
                                </ul>
                                {armed.length ? (
                                    <p className="usage-line">
                                        <span>At the reset, Bastion writes in {armed.length === 1 ? "the chat" : "each chat"}</span>
                                        {continueLine(armed[0])}
                                    </p>
                                ) : null}
                            </div>
                        ) : (
                            <p className="usage-limit text-[13px] leading-5" style={{ color: "var(--at-soft)" }}>
                                No chat waits for a reset. When an account reaches a limit and no other account of its organization can take the chat, it shows here with the time it goes on.
                            </p>
                        )}
                    </CardContent>
                </Card>

                <div className="grid min-w-0 gap-4">
                    <div data-demo="usage-models">
                        <CompactBreakdown
                            className="!max-w-none"
                            title="Spend by model"
                            periods={periods}
                            period={state.period}
                            onPeriodChange={setPeriod}
                            items={byModel.map((part, index) => ({ id: part.label, label: part.label, value: part.value, color: `color-mix(in srgb, var(--at-accent) ${tints[index] ?? 10}%, var(--at-raised))` }))}
                            delta={spend[state.period].change}
                            format={fmt.cost}
                            totalLabel={isToday ? "Today, at API prices" : "This week, at API prices"}
                            footer={isToday ? `${fmt.compact(today.tokens)} tokens in ${fmt.int(today.calls)} tool calls` : "Your three plans cost $420 a month"}
                        />
                    </div>
                    {orderCard("usage-order", "@[720px]:hidden @[1040px]:block")}
                </div>
            </div>

            <div data-demo="usage-spend" className="mt-4">
                <CostWaterfall
                    key={state.period}
                    title={isToday ? "Today by workspace" : "This week by workspace"}
                    task={isToday ? "At API prices, with each sub-agent" : "At API prices"}
                    steps={isToday ? todaySteps : weekSteps}
                    status={isToday ? undefined : "done"}
                    className="@[1040px]:![--ui-cwfc-step:340px]"
                    defaultCollapsed={todaySteps.filter((item) => item.children).map((item) => item.id).slice(2)}
                    formatCost={fmt.cost}
                />
            </div>
        </PageFrame>
    );
}
