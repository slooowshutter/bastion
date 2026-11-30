"use client";

// Home's Overview, in the Notion layout: Notion's style, our page, after the ideas of TODO.md. On top, what waits on
// you (section 30): every decision, test and task in one short list, each answered in its row. Under it, two columns:
// the workspaces you touched last, each with its stage and what it runs (35, 44); and everything that runs on your Macs,
// by project and workspace, with the second copies and what was left behind (41), then the accounts' limits (36).

import { useState, type ReactNode } from "react";
import { Box, CircleAlert, FlaskConical, Globe, Hand, ListTodo, Server, Square, type LucideIcon } from "lucide-react";
import { say } from "../data-area/kit";
import { setDashboardPage } from "../dashboard";
import { fmt, hosts, lastSeen, workspaces, type DashAgent } from "../dashboard/data";
import { defaults, failureOf, tasks, tests, tiedFight, type Item as NeedItem } from "../dashboard/pages/needs-you.data";
import { useClock, useDashboard, type Dashboard } from "../dashboard/state";
import { useIde } from "../shared/ide-state";
import { ProjectIcon } from "../variants/v11-sidebar";
import { setHomeMode } from "../variants/v11-home-mode";
import { claudeAccounts } from "../variants/v11-settings";
import { Button, Heading, Page, Status, Tag, mono, n, stroke, tones, type Tone } from "./notion";
import { claudesWeb, running as runningAtStart, type Running } from "./running";

const projectName: Record<string, string> = { fitfight: "FitFight", bastion: "Bastion", "voice-agent": "Voice agent", pitlane: "Pitlane", blend: "Blend" };
const workspaceById = new Map(workspaces.map((workspace) => [workspace.id, workspace]));

/** "now", "4m", "2h", "Sat": how long ago, in minutes, for the order of the list. "Now" is Sunday. */
function minutesAgo(updated: string): number {
    if (updated === "now") return 0;
    const value = Number.parseInt(updated, 10);
    if (updated.endsWith("m")) return value;
    if (updated.endsWith("h")) return value * 60;
    const days: Record<string, number> = { Sat: 1, Fri: 2, Thu: 3, Wed: 4, Tue: 5, Mon: 6, Sun: 7 };
    return (days[updated] ?? 8) * 1440;
}
const agoWords = (updated: string) => (updated === "now" ? "now" : /^\d+m$/.test(updated) ? `${parseInt(updated, 10)} min` : /^\d+h$/.test(updated) ? `${parseInt(updated, 10)} h` : updated);

// ponytail: what the owner answered or stopped here, kept for the session at module level, so it survives the tab being rebuilt.
let answeredAtStart = new Set<string>();
let stoppedAtStart = new Set<string>();

// What waits on you ------------------------------------------------------------------------------------------------------

const kindLook: Record<NeedItem["kind"], { label: string; tone: Tone; icon: LucideIcon }> = {
    decide: { label: "Decide", tone: "orange", icon: Hand },
    test: { label: "Test", tone: "blue", icon: FlaskConical },
    do: { label: "Do", tone: "purple", icon: ListTodo },
};

type Need = { id: string; kind: NeedItem["kind"]; tone: Tone; icon: LucideIcon; title: ReactNode; detail?: ReactNode; workspace: string | null; project: string; waited: number; actions: ReactNode };

function NeedRow({ need }: { need: Need }) {
    const workspace = need.workspace ? workspaceById.get(need.workspace) : undefined;
    return (
        <li className="flex items-center gap-3 px-3.5 py-2.5" style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}>
            <span className="flex size-7 shrink-0 items-center justify-center rounded-[7px]" style={{ background: tones[need.tone].wash, color: tones[need.tone].dot }}>
                <need.icon size={15} strokeWidth={stroke} aria-hidden />
            </span>
            <div className="flex min-w-0 flex-1 flex-wrap items-center gap-x-4 gap-y-2">
                <div className="min-w-[220px] flex-1">
                    <p className="text-[14.5px] font-medium leading-[1.4]" style={{ color: n.text }}>
                        {need.title}
                    </p>
                    <p className="mt-1 flex flex-wrap items-center gap-x-2 gap-y-1 text-[13px]" style={{ color: n.soft }}>
                        <Tag tone={kindLook[need.kind].tone}>{kindLook[need.kind].label}</Tag>
                        <span>
                            {workspace ? workspace.title : need.project}
                            {need.waited ? `, waiting ${fmt.span(need.waited * 60_000)}` : ""}
                        </span>
                        {need.detail}
                    </p>
                </div>
                <div className="flex shrink-0 flex-wrap items-center gap-1.5">{need.actions}</div>
            </div>
        </li>
    );
}

function needsOf(dash: Dashboard, approval: string, now: number, answer: (id: string, said: string) => void): Need[] {
    const agentNeeds = dash.needsYou.map((agent: DashAgent): Need => {
        const waitingStep = agent.steps.find((step) => step.state === "waiting");
        const waited = waitingStep ? Math.round((now - waitingStep.at) / 60_000) : 0;
        if (agent.status === "failed") {
            const failure = failureOf(agent);
            return {
                id: agent.id,
                kind: "decide",
                tone: "red",
                icon: CircleAlert,
                title: failure.title,
                workspace: agent.workspace,
                project: "",
                waited,
                actions: (
                    <>
                        <Button small onClick={() => dash.retry(agent.id)}>
                            Try again
                        </Button>
                        <Button small tone="ghost" onClick={() => dash.dismiss(agent.id)}>
                            Set aside
                        </Button>
                    </>
                ),
            };
        }
        return {
            id: agent.id,
            kind: "decide",
            tone: "orange",
            icon: Hand,
            title: `${agent.ask?.title ?? agent.task} on ${hosts[agent.ask?.host ?? agent.host].name}`,
            detail: agent.ask?.command ? (
                <code className={`${mono} rounded-[5px] px-1.5 py-0.5 text-[12.5px]`} style={{ background: "rgba(0,0,0,0.22)", color: n.text }}>
                    {agent.ask.command}
                </code>
            ) : (
                agent.ask?.question
            ),
            workspace: agent.workspace,
            project: "",
            waited,
            actions: (
                <>
                    <Button small tone="primary" onClick={() => dash.allow(agent.id)}>
                        Allow
                    </Button>
                    <Button small onClick={() => dash.deny(agent.id)}>
                        Deny
                    </Button>
                </>
            ),
        };
    });
    const testList = approval === "allowed" || approval === "always" ? [tiedFight, ...tests] : tests;
    const others = [...testList, ...tasks, ...defaults].map((item): Need => {
        const look = kindLook[item.kind];
        const base = { id: item.id, kind: item.kind, tone: look.tone, icon: look.icon, title: item.title, workspace: item.workspace, project: item.project === "Bastion" ? "Bastion" : item.project, waited: item.waited };
        if (item.kind === "test") {
            const link = item.links[0];
            return {
                ...base,
                actions: (
                    <>
                        {link ? (
                            <a href={link.address} target="_blank" rel="noreferrer" className="inline-flex h-7 items-center rounded-[6px] px-2.5 text-[13px] transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: n.text, boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                                Open <span className={`ml-1.5 ${mono} text-[12px]`} style={{ color: n.soft }}>{link.label}</span>
                            </a>
                        ) : null}
                        <Button small tone="ghost" onClick={() => answer(item.id, `Marked as tested: ${item.title}`)}>
                            Looks good
                        </Button>
                    </>
                ),
            };
        }
        if (item.kind === "do") {
            return {
                ...base,
                actions: (
                    <Button small onClick={() => answer(item.id, `${item.check.ok}. Done: ${item.title}`)}>
                        Done
                    </Button>
                ),
            };
        }
        return {
            ...base,
            actions: (
                <>
                    {item.options.slice(0, 2).map((option) => (
                        <Button key={option.id} small tone={option.proposed ? "primary" : "secondary"} onClick={() => answer(item.id, `${option.title}: ${item.title}`)}>
                            {option.title}
                        </Button>
                    ))}
                </>
            ),
        };
    });
    return [...agentNeeds, ...others];
}

// Workspaces ----------------------------------------------------------------------------------------------------------

/** The stage of a workspace, in one word (TODO.md, section 35), from its status and its agent. */
function stageOf(status: string, agent: string): { label: string; tone: Tone } {
    if (status === "done") return { label: "Merged", tone: "green" };
    if (status === "in-review") return { label: "In review", tone: "purple" };
    if (agent === "needs-you") return { label: "Waits on you", tone: "orange" };
    if (agent === "error") return { label: "Stuck", tone: "red" };
    if (agent === "working") return { label: "Building", tone: "blue" };
    return { label: "In progress", tone: "default" };
}

function WorkspaceList({ items }: { items: Running[] }) {
    const { workspace: current, selectWorkspace, agentOf } = useIde();
    const [all, setAll] = useState(false);
    const recent = [...workspaces].sort((a, b) => minutesAgo(a.updated) - minutesAgo(b.updated));
    const shown = all ? recent : recent.slice(0, 7);
    return (
        <section>
            <div className="flex items-baseline">
                <Heading count={workspaces.length} className="mt-0">
                    Workspaces
                </Heading>
                <button type="button" onClick={() => setAll(!all)} className="ml-auto rounded-[5px] px-1.5 py-0.5 text-[13px] transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: n.soft }}>
                    {all ? "Only the recent ones" : `All ${workspaces.length}`}
                </button>
            </div>
            <ul className="mt-3 overflow-hidden rounded-[10px]" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                {shown.map((row) => {
                    const state = agentOf(row.id);
                    const stage = stageOf(row.status, state);
                    const runs = items.filter((item) => item.workspace === row.id).length;
                    const selected = row.id === current.id;
                    return (
                        <li key={row.id} style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}>
                            <button type="button" onClick={() => { selectWorkspace(row.id); setHomeMode(false); }} aria-current={selected ? "true" : undefined} title={`${row.title}, ${row.branch}`} className="flex w-full items-center gap-3 px-3.5 py-2.5 text-left transition-colors duration-100 hover:bg-[var(--theme-tint)]">
                                <ProjectIcon repo={row.repo} state={state} />
                                <span className="min-w-0 flex-1">
                                    <span className="block truncate text-[14px] font-medium" style={{ color: n.text }}>
                                        {row.title}
                                    </span>
                                    <span className="mt-1 flex min-w-0 items-center gap-2 text-[13px]" style={{ color: n.soft }}>
                                        <Tag tone={stage.tone}>{stage.label}</Tag>
                                        <span className="truncate">{row.preview}</span>
                                    </span>
                                </span>
                                <span className="flex shrink-0 flex-col items-end gap-1 text-[12.5px] tabular-nums" style={{ color: n.soft }}>
                                    <span>{agoWords(row.updated)}</span>
                                    {runs ? (
                                        <span className="flex items-center gap-1" title={`${runs} running`}>
                                            <span className="size-[6px] rounded-full" style={{ background: tones.green.dot }} />
                                            {runs} running
                                        </span>
                                    ) : (
                                        <span style={{ color: n.faint }}>{projectName[row.repo] ?? row.repo}</span>
                                    )}
                                </span>
                            </button>
                        </li>
                    );
                })}
            </ul>
        </section>
    );
}

// What runs -----------------------------------------------------------------------------------------------------------

const kindIcon: Record<Running["kind"], LucideIcon> = { server: Server, browser: Globe, container: Box };
const memoryWords = (mb: number) => (mb >= 1000 ? `${(mb / 1000).toFixed(1)} GB` : `${mb} MB`);

function RunningRow({ item, stop }: { item: Running; stop: (item: Running) => void }) {
    const Icon = kindIcon[item.kind];
    const agent = item.who && item.who !== "You" ? item.who.split(",")[0] : item.who;
    return (
        <li className="group flex h-8 items-center gap-2 text-[13.5px]" title={`${item.command}, ${memoryWords(item.memory)}${item.who ? `, started by ${item.who}` : ""}, ${item.age}`}>
            <Icon size={14} strokeWidth={stroke} className="shrink-0" style={{ color: item.workspace ? tones.green.dot : n.faint }} aria-hidden />
            <span className="shrink-0" style={{ color: n.text }}>
                {item.name}
            </span>
            {item.port ? (
                <a href={`http://localhost:${item.port}`} target="_blank" rel="noreferrer" className={`shrink-0 rounded-[4px] px-1 ${mono} text-[12.5px] underline decoration-transparent underline-offset-2 transition-colors duration-100 hover:decoration-current`} style={{ color: n.soft }}>
                    :{item.port}
                </a>
            ) : item.pages ? (
                <span className="shrink-0 text-[12.5px]" style={{ color: n.soft }}>
                    {item.pages === 1 ? "1 page" : `${item.pages} pages`}
                </span>
            ) : null}
            <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: n.faint }}>
                {agent ? `${agent}, ${item.age}` : item.age}
            </span>
            <button type="button" aria-label={`Stop ${item.name}`} title="Stop" onClick={() => stop(item)} className="flex size-6 shrink-0 items-center justify-center rounded-[5px] opacity-0 transition-opacity duration-100 hover:bg-[var(--theme-press)] focus-visible:opacity-100 group-hover:opacity-100" style={{ color: n.soft }}>
                <Square size={11} strokeWidth={2.2} />
            </button>
        </li>
    );
}

function RunningList({ items, stop, keepYours }: { items: Running[]; stop: (item: Running) => void; keepYours: (workspace: string) => void }) {
    const total = items.reduce((sum, item) => sum + item.memory, 0);
    const macs = new Set(items.map((item) => item.host)).size;
    const left = items.filter((item) => item.workspace === null);
    // By project, then by workspace, in the order of the workspaces you touched last.
    const byWorkspace = [...new Set(items.flatMap((item) => (item.workspace ? [item.workspace] : [])))].sort((a, b) => minutesAgo(workspaceById.get(a)?.updated ?? "") - minutesAgo(workspaceById.get(b)?.updated ?? ""));
    const projects = [...new Set(byWorkspace.map((id) => workspaceById.get(id)?.repo ?? ""))];
    return (
        <section>
            <Heading className="mt-0" count={items.length}>
                Running
            </Heading>
            <p className="mt-1 text-[13px]" style={{ color: n.soft }}>
                On {macs === 1 ? "1 Mac" : `${macs} Macs`}, {memoryWords(total)} of memory
            </p>
            <div className="mt-3 space-y-4">
                {projects.map((repo) => (
                    <div key={repo}>
                        <p className="flex items-center gap-1.5 text-[12.5px] font-medium" style={{ color: n.soft }}>
                            {projectName[repo] ?? repo}
                        </p>
                        {byWorkspace
                            .filter((id) => workspaceById.get(id)?.repo === repo)
                            .map((id) => {
                                const workspace = workspaceById.get(id);
                                const mine = items.filter((item) => item.workspace === id);
                                const names = mine.filter((item) => item.kind === "server").map((item) => item.name);
                                const twice = names.find((name, index) => names.indexOf(name) !== index);
                                return (
                                    <div key={id} className="mt-1.5 rounded-[8px] px-2.5 pb-1 pt-1.5" style={{ background: tones.default.wash, boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                                        <p className="flex items-center gap-1.5 text-[13px]" style={{ color: n.text }}>
                                            <span className="truncate font-medium">{workspace?.title}</span>
                                            {workspace && workspace.host !== "home" ? (
                                                <span className="shrink-0 text-[12px]" style={{ color: n.faint }}>
                                                    {hosts[workspace.host].name}
                                                </span>
                                            ) : null}
                                        </p>
                                        <ul className="mt-0.5">
                                            {mine.map((item) => (
                                                <RunningRow key={item.id} item={item} stop={stop} />
                                            ))}
                                        </ul>
                                        {twice ? (
                                            <div className="mb-1.5 mt-0.5 flex items-center gap-2 rounded-[6px] px-2 py-1.5 text-[12.5px]" style={{ background: tones.orange.wash, color: n.text }}>
                                                <span className="min-w-0 flex-1">Two copies of {twice} run.</span>
                                                <button type="button" onClick={() => keepYours(id)} className="shrink-0 rounded-[5px] px-1.5 py-0.5 font-medium transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: tones.orange.dot }}>
                                                    Keep yours
                                                </button>
                                            </div>
                                        ) : null}
                                    </div>
                                );
                            })}
                    </div>
                ))}
                {left.length ? (
                    <div>
                        <p className="flex items-center text-[12.5px] font-medium" style={{ color: n.soft }}>
                            Left behind
                            <button type="button" onClick={() => left.forEach(stop)} className="ml-auto rounded-[5px] px-1.5 py-0.5 font-normal transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: n.text }}>
                                Stop all {left.length}
                            </button>
                        </p>
                        <div className="mt-1.5 rounded-[8px] px-2.5 py-1" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                            <p className="pt-0.5 text-[12.5px]" style={{ color: n.faint }}>
                                From workspaces that are archived. Nothing stopped them.
                            </p>
                            <ul>
                                {left.map((item) => (
                                    <RunningRow key={item.id} item={{ ...item, age: `${item.from}, ${item.age}` }} stop={stop} />
                                ))}
                            </ul>
                        </div>
                    </div>
                ) : null}
            </div>
        </section>
    );
}

// Limits --------------------------------------------------------------------------------------------------------------

function Meter({ label, value, note }: { label: string; value: number; note: string }) {
    const tone = value >= 80 ? tones.red.dot : value >= 60 ? tones.orange.dot : n.text;
    return (
        <div title={note}>
            <div className="flex items-baseline justify-between text-[12.5px]" style={{ color: n.soft }}>
                <span>{label}</span>
                <span className="tabular-nums" style={{ color: n.text }}>
                    {value}%
                </span>
            </div>
            <div className="mt-1 h-[5px] overflow-hidden rounded-full" style={{ background: n.press }}>
                <div className="h-full rounded-full" style={{ width: `${Math.max(2, value)}%`, background: tone, opacity: 0.85 }} />
            </div>
        </div>
    );
}

function Limits({ spent }: { spent: number }) {
    return (
        <section>
            <Heading className="mt-0">Limits</Heading>
            <p className="mt-1 text-[13px]" style={{ color: n.soft }}>
                <span className="tabular-nums" style={{ color: n.text }}>
                    {fmt.cost(spent)}
                </span>{" "}
                spent today, at API prices
            </p>
            <div className="mt-3 space-y-3">
                {claudeAccounts.map((account) => (
                    <div key={account.id}>
                        <p className="flex items-baseline gap-2 text-[13.5px]">
                            <span style={{ color: n.text }}>{account.name}</span>
                            <span className="text-[12.5px]" style={{ color: n.faint }}>
                                {account.org}, {account.plan}
                            </span>
                        </p>
                        <div className="mt-1.5 grid grid-cols-2 gap-3">
                            <Meter label="5 hours" value={account.fiveHour} note={account.fiveHourReset} />
                            <Meter label="Week" value={account.week} note={account.weekReset} />
                        </div>
                    </div>
                ))}
            </div>
        </section>
    );
}

// The Overview -----------------------------------------------------------------------------------------------------------

export function NotionOverview() {
    const dash = useDashboard();
    const { approval } = useIde();
    const now = useClock();
    const [answered, setAnswered] = useState(answeredAtStart);
    const [stopped, setStopped] = useState(stoppedAtStart);
    const [allNeeds, setAllNeeds] = useState(false);

    const answer = (id: string, said: string) => {
        const next = new Set(answered).add(id);
        answeredAtStart = next;
        setAnswered(next);
        say(said);
    };
    const stop = (item: Running) => {
        setStopped((before) => {
            const next = new Set(before).add(item.id);
            stoppedAtStart = next;
            return next;
        });
        say(`Stopped ${item.name}${item.port ? ` on :${item.port}` : ""}`);
    };
    // Once the owner allows the dev server of Standings tie-break, Claude's copy of web runs beside the owner's.
    const items = [...runningAtStart, ...(approval === "allowed" || approval === "always" ? [claudesWeb] : [])].filter((item) => !stopped.has(item.id));
    const keepYours = (workspace: string) => items.filter((item) => item.workspace === workspace && item.kind === "server" && item.who !== "You" && items.some((other) => other.workspace === workspace && other.who === "You" && other.name === item.name)).forEach(stop);

    // As the Classic Overview counts: each event once, and a question answered or a failure handled counts as done.
    const since = dash.events.filter((event) => event.at >= lastSeen && event.at <= now + 60_000);
    const kindOf = (event: (typeof since)[number]) => {
        const agent = dash.byId.get(event.agent);
        if (!agent || event.kind === "done") return event.kind;
        if (event.kind === "needs" && agent.status !== "waiting") return "done";
        if (event.kind === "failed" && agent.status !== "failed") return "done";
        return event.kind;
    };
    const count = (kind: "done" | "needs" | "failed") => since.filter((event) => kindOf(event) === kind).length;
    const spent = dash.agents.reduce((sum, agent) => sum + agent.cost, 0);
    const working = dash.running.length;

    const needs = needsOf(dash, approval, now, answer).filter((need) => !answered.has(need.id));
    const shownNeeds = allNeeds ? needs : needs.slice(0, 4);
    const kinds = (["decide", "test", "do"] as const).map((kind) => ({ kind, count: needs.filter((need) => need.kind === kind).length })).filter((item) => item.count);

    return (
        <div className="h-full" data-dashboard-page="overview" data-layout="notion">
            <Page top={16}>
                <div className="flex flex-wrap items-center gap-x-3 gap-y-1">
                    <span className="text-[18px] font-semibold tracking-[-0.01em]" style={{ color: n.text }}>
                        {fmt.day(now)}, {fmt.clock(now)}
                    </span>
                    <span className="ml-auto flex items-center gap-2.5 text-[14px]">
                        {working ? (
                            <Status tone="blue" busy>
                                {working} agents at work
                            </Status>
                        ) : null}
                    </span>
                </div>
                <div className="mt-2 flex flex-wrap items-center gap-2 text-[14px]">
                    <span className="mr-0.5" style={{ color: n.soft }}>
                        Since you looked at {fmt.clock(lastSeen)}
                    </span>
                    <Status tone="green">{count("done")} done</Status>
                    <Status tone="orange">{count("needs")} need you</Status>
                    <Status tone="red">{count("failed")} failed</Status>
                </div>

                {/* One grid: Needs you across the top, then the workspaces and the limits beside what runs. On a wide window,
                    what runs takes a third column from the top, and the limits sit beside the workspaces. */}
                <div className="mt-7 grid gap-x-8 gap-y-9 @[760px]:grid-cols-[minmax(0,1fr)_minmax(260px,320px)] @[1320px]:grid-cols-[minmax(0,1.25fr)_minmax(0,1fr)_minmax(320px,400px)]">
                    <section className="min-w-0 @[760px]:col-span-2 @[1320px]:col-span-2">
                        <div className="flex flex-wrap items-baseline gap-x-3 gap-y-1">
                            <Heading count={needs.length} className="mt-0">
                                Needs you
                            </Heading>
                            <span className="flex items-center gap-1.5">
                                {kinds.map((item) => (
                                    <Tag key={item.kind} tone={kindLook[item.kind].tone}>
                                        {item.count} {kindLook[item.kind].label.toLowerCase()}
                                    </Tag>
                                ))}
                            </span>
                            <button type="button" onClick={() => setDashboardPage("needs-you")} className="ml-auto rounded-[5px] px-1.5 py-0.5 text-[13px] transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: n.soft }}>
                                Open Needs you
                            </button>
                        </div>
                        {needs.length ? (
                            <ul className="mt-3 overflow-hidden rounded-[10px]" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                                {shownNeeds.map((need) => (
                                    <NeedRow key={need.id} need={need} />
                                ))}
                                {needs.length > shownNeeds.length ? (
                                    <li>
                                        <button type="button" onClick={() => setAllNeeds(true)} className="flex h-10 w-full items-center px-3.5 text-left text-[13.5px] transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: n.soft }}>
                                            {needs.length - shownNeeds.length} more
                                        </button>
                                    </li>
                                ) : null}
                            </ul>
                        ) : (
                            <p className="mt-3 text-[14.5px]" style={{ color: n.soft }}>
                                Nothing waits on you.
                            </p>
                        )}
                    </section>
                    <div className="min-w-0 @[760px]:col-start-1 @[760px]:row-start-2 @[1320px]:col-start-1 @[1320px]:row-start-2">
                        <WorkspaceList items={items} />
                    </div>
                    <div className="min-w-0 @[760px]:col-start-2 @[760px]:row-span-2 @[760px]:row-start-2 @[1320px]:col-start-3 @[1320px]:row-span-2 @[1320px]:row-start-1">
                        <RunningList items={items} stop={stop} keepYours={keepYours} />
                    </div>
                    <div className="min-w-0 @[760px]:col-start-1 @[760px]:row-start-3 @[1320px]:col-start-2 @[1320px]:row-start-2">
                        <Limits spent={spent} />
                    </div>
                </div>
            </Page>
        </div>
    );
}

