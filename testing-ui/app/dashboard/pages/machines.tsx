"use client";

// Machines: the Mac list. Every Mac that runs the engine, what it is, how it is linked, whether it stays awake, what
// works on it and how loaded it is (TODO.md section 3, "A devices page, any Mac as the server, and set up this Mac").
// On top, one card for each Mac (affectUI's Card, Badge, Switch and the agents' marks): a click shows that Mac in depth
// below. In depth: its facts and its actions, "Set up this Mac" as a trail of steps that runs (Agent Trail), its load
// over the last hour (KPI Chart), what works on it now and the commands always allowed on it.

import "./machines.css";
import { ChevronLeft, ChevronRight, Laptop, Monitor, Smartphone, SquareTerminal, type LucideIcon } from "lucide-react";
import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { AgentTrail, type TrailStep } from "@/components/ui/agent-trail-clean";
import { Badge } from "@/components/ui/badge-clean";
import { Button } from "@/components/ui/button-clean";
import { Card, CardContent, CardFooter, CardHeader } from "@/components/ui/card-clean";
import { KpiChart } from "@/components/ui/kpi-chart-clean";
import { SegmentedControl } from "@/components/ui/segmented-control-clean";
import { Switch } from "@/components/ui/switch-clean";
import { say } from "../../data-area/kit";
import { allowList, fmt, type DashAgent, type HostId } from "../data";
import { setDashboardPage } from "../index";
import { AgentMark, PageFrame } from "../kit";
import { clockNow, selectAgent, useClock, useDashboard } from "../state";
import { cpuOf, loadBackMost, loadHistory, loadMean, loadPeriod, loadRanges, loadStory, loadTip, loginsToDo, macById, macList, machinesStore, memoryOf, phone, readiness, setupSteps, terminalsOn, workspacesOn, type LoadRange, type Mac, type SetupStep } from "./machines.data";
import { installTool, logInTool, toolboxNow, useToolbox } from "./tools.data";
import { useLayout } from "../../notion-layout/store";
import { NotionMachines } from "../../notion-layout/machines";

const code = "font-[family-name:var(--code-font)]";
const count = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;
const listed = (words: string[]) => (words.length < 2 ? words.join("") : `${words.slice(0, -1).join(", ")} and ${words.at(-1)}`);
const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));
const iconOf = (mac: Mac): LucideIcon => (mac.laptop ? Laptop : Monitor);
/** The agents that are alive on a Mac: at work, paused, or stopped on a question or a failure. */
const alive = (agent: DashAgent) => agent.status === "running" || agent.status === "waiting" || agent.status === "failed" || agent.status === "paused";
const statusWord: Partial<Record<DashAgent["status"], string>> = { running: "At work", waiting: "Needs you", failed: "Failed", paused: "Paused" };
const statusTone: Partial<Record<DashAgent["status"], string>> = { waiting: "var(--at-amber)", failed: "var(--at-red)" };

/** The tile a Mac's glyph sits on. */
function Tile({ icon: Icon, size = 32 }: { icon: LucideIcon; size?: number }) {
    return (
        <span className="flex shrink-0 items-center justify-center" style={{ width: size, height: size, borderRadius: "var(--aui-radius)", background: "var(--at-tint)", color: "var(--at-text)" }}>
            <Icon size={size * 0.5} strokeWidth={1.6} aria-hidden />
        </span>
    );
}

/** The processor over the last minute and a half, one point every three seconds, drawn in its own range so its moves show. */
function Spark({ host, now }: { host: HostId; now: number }) {
    const raw = Array.from({ length: 32 }, (_, index) => cpuOf(host, now - (31 - index) * 3000));
    // Each point with its two neighbours: the line breathes instead of trembling.
    const values = raw.slice(1, -1).map((value, index) => (raw[index] + value + raw[index + 2]) / 3);
    const low = Math.max(0, Math.min(...values) - 6);
    const high = Math.min(100, Math.max(...values) + 6);
    const points = values.map((value, index) => `${((index / (values.length - 1)) * 100).toFixed(2)},${(19 - ((value - low) / (high - low)) * 18).toFixed(2)}`).join(" ");
    return (
        <svg viewBox="0 0 100 20" preserveAspectRatio="none" className="h-5 w-full" aria-hidden>
            <polyline points={points} fill="none" stroke="var(--at-accent)" strokeWidth={1.4} strokeLinejoin="round" strokeLinecap="round" vectorEffect="non-scaling-stroke" />
        </svg>
    );
}

function Bar({ share }: { share: number }) {
    return (
        <span className="block h-[5px] w-full overflow-hidden rounded-full" style={{ background: "var(--at-press)" }}>
            <span className="block h-full rounded-full transition-[width] duration-500 motion-reduce:transition-none" style={{ width: `${Math.min(100, Math.max(0, share))}%`, background: share >= 90 ? "var(--at-amber)" : "color-mix(in srgb, var(--at-text) 58%, var(--at-raised))" }} />
        </span>
    );
}

/** One measure of a Mac's load: its name, a drawing of it, its value. */
function Load({ label, value, children }: { label: string; value: string; children: ReactNode }) {
    return (
        <div className="grid grid-cols-[62px_minmax(0,1fr)_auto] items-center gap-3 text-[12.5px] leading-5">
            <span style={{ color: "var(--at-soft)" }}>{label}</span>
            {children}
            <span className="min-w-[74px] whitespace-nowrap text-right tabular-nums">{value}</span>
        </div>
    );
}

/** One fact of a Mac in depth. */
function Fact({ label, children, tone }: { label: string; children: ReactNode; tone?: string }) {
    return (
        <div className="grid grid-cols-[132px_minmax(0,1fr)] gap-3 py-[5px] text-[13px] leading-5">
            <dt style={{ color: "var(--at-soft)" }}>{label}</dt>
            <dd className="min-w-0" style={{ color: tone }}>
                {children}
            </dd>
        </div>
    );
}

/** The period of the load chart: its name, the arrows that step to the one before or after, and the range. */
function LoadControls({ range, back }: { range: LoadRange; back: number }) {
    const most = loadBackMost(range);
    const step = (by: number) => machinesStore.set(() => ({ loadBack: back + by }));
    return (
        <div className="flex flex-wrap items-center justify-end gap-x-2 gap-y-1.5">
            <span className="text-[12.5px] tabular-nums" style={{ color: "var(--at-soft)" }} aria-live="polite">
                {loadPeriod(range, back)}
            </span>
            <span className="flex items-center">
                <Button variant="ghost" size="sm" icon={<ChevronLeft size={15} strokeWidth={1.8} />} aria-label="Earlier" title={back >= most ? "Older minutes are not kept: Settings, Machines, Keep minutes for" : "Earlier"} disabled={back >= most} onClick={() => step(1)} />
                <Button variant="ghost" size="sm" icon={<ChevronRight size={15} strokeWidth={1.8} />} aria-label="Later" title="Later" disabled={!back} onClick={() => step(-1)} />
            </span>
            <SegmentedControl<LoadRange>
                variant="tray"
                size="sm"
                aria-label="Range of the load chart"
                value={range}
                onChange={(value) => machinesStore.set(() => ({ loadRange: value, loadBack: 0 }))}
                options={(Object.keys(loadRanges) as LoadRange[]).map((id) => ({ value: id, label: loadRanges[id].label }))}
            />
        </div>
    );
}

/** A setup that runs: the plan it walks, where it is, and when the step it is on began. */
type Run = { host: HostId; plan: SetupStep[]; step: number; item: number; since: number };

/** The page in the layout in front: its Notion version, given the Classic one to show until it is built. */
export function Page() {
    return useLayout() === "notion" ? <NotionMachines fallback={<ClassicPage />} /> : <ClassicPage />;
}

function ClassicPage() {
    const dash = useDashboard();
    const now = useClock(3000);
    const state = machinesStore.use();
    const box = useToolbox();
    const [run, setRun] = useState<Run | null>(null);
    /** The Mac whose logins open in a terminal right now, and since when. */
    const [loggingIn, setLoggingIn] = useState<{ host: HostId; since: number } | null>(null);
    const turn = useRef(0);
    useEffect(() => () => void turn.current++, []);

    const mac = macById.get(state.selected) ?? macList[0];
    const select = (host: HostId) => machinesStore.set(() => ({ selected: host }));
    const agentsOn = (host: HostId) => dash.agents.filter((agent) => agent.host === host && alive(agent));
    const openAgent = (id: string) => {
        selectAgent(id);
        setDashboardPage("agents");
    };

    const keepAwake = (host: HostId, on: boolean) => {
        const name = macById.get(host)?.name ?? host;
        const working = agentsOn(host).filter((agent) => agent.status === "running").length;
        machinesStore.set((s) => ({ awake: { ...s.awake, [host]: on } }));
        say(on ? `${name} stays awake while agents work` : working ? `${name} can now sleep while ${count(working, "agent")} work` : `${name} sleeps when it is idle`);
    };
    const runNewHere = (host: HostId) => {
        machinesStore.set(() => ({ newOn: host }));
        say(`New workspaces run on ${macById.get(host)?.name}`);
    };
    const makeServer = (host: HostId) => {
        machinesStore.set((s) => ({ server: { ...s.server, [host]: true }, awake: { ...s.awake, [host]: true } }));
        say(`${macById.get(host)?.name} is a server now. It stays awake so your other devices can reach it`);
    };

    /** Walks the setup of a Mac: each step, each line of it, then the logins that only the owner can do. */
    const setUp = async (host: HostId) => {
        const id = ++turn.current;
        const name = macById.get(host)?.name ?? host;
        const again = machinesStore.get().setUp[host];
        const plan = setupSteps(host, toolboxNow());
        for (let step = 0; step < plan.length; step++) {
            const since = Date.now();
            for (let item = 0; item < Math.max(1, plan[step].items.length); item++) {
                setRun({ host, plan, step, item, since });
                await sleep(again ? 260 : (plan[step].items[item]?.ms ?? 500));
                if (turn.current !== id) return;
                const tool = plan[step].items[item]?.install;
                if (tool) installTool(tool.id, host);
            }
        }
        machinesStore.set((s) => ({ setUp: { ...s.setUp, [host]: true } }));
        setRun(null);
        const logins = loginsToDo(host, toolboxNow());
        say(logins.length ? `${name} is set up. ${count(logins.length, "login")} ${logins.length === 1 ? "waits" : "wait"} for you` : again ? `${name} is still ready as a server` : `${name} is ready as a server`);
    };
    const logIn = async (host: HostId) => {
        const id = ++turn.current;
        const name = macById.get(host)?.name ?? host;
        const logins = loginsToDo(host, toolboxNow());
        say(`Opened ${logins.length === 1 ? `the login of ${logins[0].command}` : count(logins.length, "login")} in a terminal on ${name}`);
        setLoggingIn({ host, since: Date.now() });
        await sleep(1700);
        if (turn.current !== id) return;
        logins.forEach((tool) => logInTool(tool.id, host));
        setLoggingIn(null);
        say(`${name} is ready as a server`);
    };

    // The Mac in depth ----------------------------------------------------------------------------------------------------
    const server = state.server[mac.id];
    const ready = readiness(mac.id, box, state);
    const running = run?.host === mac.id ? run : null;
    const plan = running?.plan ?? setupSteps(mac.id, box);
    const logins = loginsToDo(mac.id, box);
    const isSetUp = state.setUp[mac.id];
    const trail: TrailStep[] = plan.map((step, index): TrailStep => {
        const lines = (upTo: number, live = -1) => step.items.map((item, at) => ({ id: item.title, title: item.title, detail: at < upTo ? item.detail : undefined, state: at < upTo ? ("done" as const) : at === live ? ("running" as const) : ("pending" as const) }));
        const base = { id: step.id, title: step.title };
        if (running) {
            if (index < running.step) return { ...base, state: "done", duration: step.fact, substeps: lines(step.items.length) };
            if (index === running.step) return { ...base, state: "running", status: step.doing, startedAt: running.since, substeps: lines(running.item, running.item) };
            return { ...base, state: "pending", gate: step.id === "logins" && !isSetUp };
        }
        if (!isSetUp) return { ...base, state: "pending", gate: step.id === "logins", substeps: step.id === "tools" || step.id === "permissions" ? lines(0) : undefined };
        if (step.id === "logins" && loggingIn?.host === mac.id) return { ...base, state: "running", status: "Logging in", startedAt: loggingIn.since, substeps: lines(step.items.length) };
        if (step.id === "logins" && logins.length) {
            return { ...base, state: "waiting", gate: true, substeps: lines(step.items.length), ask: `${listed(logins.map((tool) => tool.command))} ${logins.length === 1 ? "is" : "are"} not logged in on ${mac.name}. A login is never copied: it opens in a terminal on ${mac.name}.` };
        }
        return { ...base, state: "done", duration: step.fact, substeps: lines(step.items.length) };
    });
    const history = useMemo(() => loadHistory(mac.id, state.loadRange, state.loadBack), [mac.id, state.loadRange, state.loadBack]);
    const average = loadMean(history.cpu);
    const series = useMemo(
        () => [
            { label: "Processor", color: "var(--at-accent)", values: history.cpu },
            { label: "Memory", color: "color-mix(in srgb, var(--at-text) 46%, var(--at-raised))", values: history.memory },
        ],
        [history],
    );
    const atWork = agentsOn(mac.id);
    const terminals = terminalsOn(mac.id);
    const live = terminals.filter((terminal) => terminal.running);
    const allowed = allowList.filter((entry) => entry.host === mac.id && !state.removed.includes(entry.id));
    const battery = mac.battery !== null && state.awake[mac.id];

    return (
        <PageFrame id="machines">
            <div data-demo="machines-list" className="grid gap-4 @[600px]:grid-cols-2 @[860px]:grid-cols-3">
                {macList.map((item) => {
                    const working = agentsOn(item.id);
                    const busy = working.filter((agent) => agent.status === "running").length;
                    const awake = state.awake[item.id];
                    const cpu = cpuOf(item.id, now);
                    const memory = memoryOf(item.id, now);
                    const on = item.id === mac.id;
                    const running = terminalsOn(item.id).filter((terminal) => terminal.running).length;
                    const risk = !awake && busy > 0;
                    return (
                        <Card key={item.id} as="article" interactive selected={on} data-mac={item.id} className="mac-card">
                            <CardHeader
                                icon={<Tile icon={iconOf(item)} />}
                                title={
                                    <button type="button" aria-pressed={on} onClick={() => select(item.id)}>
                                        {item.name}
                                    </button>
                                }
                                description={item.model}
                                action={
                                    <span className="text-[12.5px] tabular-nums" style={{ color: "var(--at-soft)" }}>
                                        {item.latency ? `Tailscale, ${item.latency}` : "This computer"}
                                    </span>
                                }
                            />
                            <CardContent className="@container grid grid-cols-1 gap-3.5">
                                <p className="flex items-center gap-2 text-[12.5px] leading-5" style={{ color: risk ? "var(--at-amber)" : "var(--at-soft)" }}>
                                    <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: risk ? "var(--at-amber)" : "var(--at-green)" }} />
                                    <span className="truncate">{awake ? "Kept awake while agents work" : risk ? `It can sleep while ${count(busy, "agent")} work` : "Awake, sleeps when it is idle"}</span>
                                </p>
                                <div className="flex min-h-[44px] items-center justify-between gap-3">
                                    <div className="min-w-0">
                                        <p className="text-[13px] leading-5">{busy ? `${count(busy, "agent")} at work` : "No agent at work"}</p>
                                        <p className="truncate text-[12.5px] leading-5" style={{ color: "var(--at-soft)" }}>
                                            {count(workspacesOn(item.id).length, "workspace")}
                                            {/* A narrow card keeps the room for the agents' marks. */}
                                            <span className={working.length > 1 ? "hidden @[300px]:inline" : undefined}>, {running ? `${count(running, "terminal")} ${running === 1 ? "runs" : "run"}` : "no terminal runs"}</span>
                                        </p>
                                    </div>
                                    {working.length ? (
                                        <div className="flex shrink-0 items-center gap-1" aria-hidden>
                                            {working.slice(0, 5).map((agent, index) => (
                                                <span key={agent.id} className={index > 2 ? "hidden @[300px]:block" : undefined}>
                                                    <AgentMark agent={agent} />
                                                </span>
                                            ))}
                                            {working.length > 3 ? (
                                                <span className="pl-0.5 text-[12px] tabular-nums @[300px]:hidden" style={{ color: "var(--at-soft)" }}>
                                                    +{working.length - 3}
                                                </span>
                                            ) : null}
                                            {working.length > 5 ? (
                                                <span className="hidden pl-0.5 text-[12px] tabular-nums @[300px]:block" style={{ color: "var(--at-soft)" }}>
                                                    +{working.length - 5}
                                                </span>
                                            ) : null}
                                        </div>
                                    ) : null}
                                </div>
                                <div className="grid gap-1.5">
                                    <Load label="Processor" value={`${cpu}%`}>
                                        <Spark host={item.id} now={now} />
                                    </Load>
                                    <Load label="Memory" value={`${Math.round(memory)} of ${item.memory} GB`}>
                                        <Bar share={(memory / item.memory) * 100} />
                                    </Load>
                                    <Load label="Disk" value={`${item.disk - item.diskUsed} GB free`}>
                                        <Bar share={(item.diskUsed / item.disk) * 100} />
                                    </Load>
                                </div>
                            </CardContent>
                            <CardFooter className="mac-card__foot">
                                <Switch size="sm" label="Keep awake" checked={awake} onChange={(event) => keepAwake(item.id, event.target.checked)} data-demo={`machines-awake-${item.id}`} />
                                {state.newOn === item.id ? (
                                    <Badge tone="neutral" className="ml-auto">
                                        New workspaces
                                    </Badge>
                                ) : null}
                            </CardFooter>
                        </Card>
                    );
                })}
            </div>
            <p className="mt-3 flex items-center gap-2 px-1 text-[12.5px] leading-5" style={{ color: "var(--at-soft)" }}>
                <Smartphone size={14} strokeWidth={1.6} aria-hidden />
                <span>
                    {phone.name} is signed in too. A phone holds no workspace: it is a screen, and it looks at {macById.get(phone.looksAt)?.name} now.
                </span>
            </p>

            <div className="mt-5 grid items-start gap-4 @[1040px]:grid-cols-[minmax(0,1fr)_420px]">
                <div className="grid min-w-0 gap-4 @[1040px]:order-2">
                    <Card as="section" data-demo="machines-facts" aria-label={`${mac.name}, in depth`}>
                        <CardHeader
                            icon={<Tile icon={iconOf(mac)} />}
                            title={mac.name}
                            description={`${mac.model}, ${mac.chip}, ${mac.cores} cores, ${mac.memory} GB`}
                            action={server ? <Badge tone="success">Server</Badge> : <Badge tone="neutral">Not a server</Badge>}
                            titleAs="h2"
                        />
                        <CardContent>
                            <dl>
                                <Fact label="Link">{mac.latency ? `Tailscale, ${mac.latency}` : "This computer"}</Fact>
                                <Fact label="Engine">
                                    {mac.engine}, {mac.macos}
                                </Fact>
                                <Fact label="Power" tone={battery ? "var(--at-amber)" : undefined}>
                                    {battery ? `${mac.power}. Plug it in for a long run` : mac.power}
                                </Fact>
                                <Fact label="Server for">{server ? (mac.serverFor ?? "Your other devices") : "Nothing yet"}</Fact>
                                <Fact label="Looked at by">{mac.lookedAtBy.length ? listed(mac.lookedAtBy) : "No other device"}</Fact>
                                <Fact label="New workspaces">
                                    {state.newOn === mac.id ? (
                                        "Run here"
                                    ) : (
                                        <button type="button" data-demo="machines-new-here" onClick={() => runNewHere(mac.id)} className="mac-link">
                                            Run them here
                                        </button>
                                    )}
                                </Fact>
                                <Fact label="Ready as a server" tone={ready.ready ? undefined : "var(--at-amber)"}>
                                    {running ? "Being set up" : ready.text}
                                </Fact>
                            </dl>
                        </CardContent>
                        <CardFooter>
                            <Button variant="secondary" size="sm" data-demo="machines-terminal" onClick={() => say(`Opened a terminal on ${mac.name}`)}>
                                Open a terminal
                            </Button>
                            {ready.ready && !server ? (
                                <Button variant="primary" size="sm" data-demo="machines-make-server" onClick={() => makeServer(mac.id)}>
                                    Make it a server
                                </Button>
                            ) : null}
                            {isSetUp ? (
                                <Button variant="ghost" size="sm" data-demo="machines-setup-run" disabled={Boolean(running)} onClick={() => void setUp(mac.id)}>
                                    {running ? "Checking" : "Check again"}
                                </Button>
                            ) : (
                                <Button variant="primary" size="sm" data-demo="machines-setup-run" loading={Boolean(running)} onClick={() => void setUp(mac.id)}>
                                    Set up this Mac
                                </Button>
                            )}
                        </CardFooter>
                    </Card>
                    <div data-demo="machines-setup">
                        <AgentTrail
                            key={mac.id}
                            className="!max-w-none"
                            title={isSetUp && !running ? `${mac.name} is set up` : `Set up ${mac.id === "this" ? "this Mac" : mac.name}`}
                            steps={trail}
                            labels={{ approval: "Yours to do", waiting: "Needs you", approve: "Log in", pending: "To do" }}
                            onApprove={() => void logIn(mac.id)}
                        />
                    </div>
                    <Card as="section" data-demo="machines-allow">
                        <CardHeader title={`Always allowed on ${mac.name}`} action={allowed.length ? <span className="text-[12.5px]" style={{ color: "var(--at-soft)" }}>{count(allowed.length, "command")}</span> : null} titleAs="h2" />
                        <CardContent>
                            {allowed.length ? (
                                <ul className="-mx-2 grid">
                                    {allowed.map((entry) => (
                                        <li key={entry.id} className="mac-row" data-plain>
                                            <span className="min-w-0 flex-1">
                                                <code className={`${code} block truncate text-[12.5px] leading-5`}>{entry.command}</code>
                                                <span className="block truncate text-[12.5px] leading-[18px]" style={{ color: "var(--at-soft)" }}>
                                                    In {entry.folder}, since {entry.added}
                                                </span>
                                            </span>
                                            <Button
                                                variant="ghost"
                                                size="sm"
                                                className="mac-row__action"
                                                aria-label={`Remove ${entry.command} from the allow list`}
                                                onClick={() => {
                                                    machinesStore.set((s) => ({ removed: [...s.removed, entry.id] }));
                                                    say(`${mac.name} asks again before: ${entry.command}`);
                                                }}
                                            >
                                                Remove
                                            </Button>
                                        </li>
                                    ))}
                                </ul>
                            ) : (
                                <p className="text-[13px] leading-5" style={{ color: "var(--at-soft)" }}>
                                    Nothing runs without asking on {mac.name}. Choose Always on an approval and the command lands here.
                                </p>
                            )}
                        </CardContent>
                    </Card>
                </div>

                <div className="grid min-w-0 gap-4">
                    <div data-demo="machines-load" className="@container relative">
                        {/* The range sits in the chart's title row when there is room, above the chart when not. A new range draws its lines in again. */}
                        <div className="relative mb-2 @[620px]:absolute @[620px]:right-4 @[620px]:top-[13px] @[620px]:z-[1] @[620px]:mb-0">
                            <LoadControls range={state.loadRange} back={state.loadBack} />
                        </div>
                        <KpiChart
                            key={`${mac.id}.${state.loadRange}.${state.loadBack}`}
                            className="!max-w-none"
                            title={`Average load on ${mac.name}`}
                            value={average === null ? "Asleep" : `${average}%`}
                            labels={history.labels}
                            tooltipLabels={history.tips}
                            tooltipList={(index) => loadTip(history, index, mac)}
                            series={series}
                            format={(value) => `${Math.round(value)}%`}
                            defaultIndex={history.labels.length - 1}
                            emptyText={`${mac.name} slept the whole time`}
                            footer={loadStory(history, mac)}
                        />
                    </div>
                    <Card as="section" data-demo="machines-work">
                        <CardHeader title={`At work on ${mac.name}`} action={<span className="text-[12.5px]" style={{ color: "var(--at-soft)" }}>{count(workspacesOn(mac.id).length, "workspace")}</span>} titleAs="h2" />
                        <CardContent>
                            {atWork.length || live.length ? (
                                <ul className="-mx-2 grid">
                                    {atWork.map((agent) => (
                                        <li key={agent.id}>
                                            <button type="button" onClick={() => openAgent(agent.id)} className="mac-row">
                                                <AgentMark agent={agent} />
                                                <span className="min-w-0 flex-1 truncate">
                                                    {agent.kind === "sub" ? `${agent.name} of ${dash.byId.get(agent.parent ?? "")?.name ?? "an agent"}` : agent.name}
                                                    <span className="ml-2" style={{ color: "var(--at-soft)" }}>
                                                        {agent.model}
                                                    </span>
                                                </span>
                                                <span className="shrink-0 text-[12.5px] tabular-nums" style={{ color: statusTone[agent.status] ?? "var(--at-soft)" }}>
                                                    {agent.status === "running" ? fmt.span(clockNow() - agent.started) : statusWord[agent.status]}
                                                </span>
                                            </button>
                                        </li>
                                    ))}
                                    {live.map((terminal) => (
                                        <li key={terminal.id} className="mac-row" data-plain>
                                            <span className="flex size-5 shrink-0 items-center justify-center" style={{ color: "var(--at-soft)" }}>
                                                <SquareTerminal size={15} strokeWidth={1.6} aria-hidden />
                                            </span>
                                            <span className="min-w-0 flex-1 truncate">
                                                <span className={`${code} text-[12.5px]`}>{terminal.title}</span>
                                                <span className="ml-2" style={{ color: "var(--at-soft)" }}>
                                                    {terminal.workspace}
                                                </span>
                                            </span>
                                            <span className="shrink-0 text-[12.5px]" style={{ color: "var(--at-soft)" }}>
                                                Running
                                            </span>
                                        </li>
                                    ))}
                                </ul>
                            ) : (
                                <p className="text-[13px] leading-5" style={{ color: "var(--at-soft)" }}>
                                    Nothing works on {mac.name} right now. Its {count(workspacesOn(mac.id).length, "workspace")} and {count(terminals.length, "terminal")} rest.
                                </p>
                            )}
                        </CardContent>
                    </Card>
                </div>
            </div>
        </PageFrame>
    );
}
