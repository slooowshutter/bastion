"use client";

// Machines, in the Notion layout: Notion's style, our page (TODO.md section 3). One line says what your devices are;
// then one calm card for each Mac and one for the phone: its role, whether it stays awake, what works on it and two
// small meters of its load. A click puts a Mac in front, under the cards: its facts, what it can do and cannot, its
// load, "Set up this Mac" as to-dos that run, and what works on it. Every state and every action is the Classic page's
// own (dashboard/pages/machines.data.ts and tools.data.ts): only the drawing is new.

import { useEffect, useRef, useState, type ReactNode } from "react";
import { BatteryFull, BatteryLow, BatteryMedium, Check, ChevronLeft, ChevronRight, KeyRound, Laptop, Monitor, Plug, PlugZap, Smartphone, SquareTerminal, X, type LucideIcon } from "lucide-react";
import { say } from "../data-area/kit";
import { setDashboardPage } from "../dashboard";
import { allowList, fmt, type DashAgent, type HostId } from "../dashboard/data";
import { AgentMark } from "../dashboard/kit";
import { KpiChart } from "@/components/ui/kpi-chart-clean";
import { cpuOf, loadBackMost, loadHistory, loadMean, loadPeriod, loadRanges, loadStory, loadTip, loginsToDo, macById, macList, machinesStore, memoryOf, phone, readiness, setupSteps, terminalsOn, workspacesOn, type LoadRange, type Mac, type SetupStep } from "../dashboard/pages/machines.data";
import { createStore, installTool, logInTool, toolboxNow, useToolbox, type Toolbox } from "../dashboard/pages/tools.data";
import { clockNow, selectAgent, useClock, useDashboard, type Dashboard } from "../dashboard/state";
import { Button, Callout, Caret, Fold, Heading, Page, Segmented, Spinner, Status, Tag, mono, n, stroke, tones, type Tone } from "./notion";

const count = (value: number, one: string, many = `${one}s`) => `${value} ${value === 1 ? one : many}`;
const listed = (words: string[]) => (words.length < 2 ? words.join("") : `${words.slice(0, -1).join(", ")} and ${words.at(-1)}`);
const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));
const iconOf = (mac: Mac): LucideIcon => (mac.laptop ? Laptop : Monitor);
const linkOf = (mac: Mac) => (mac.latency ? `Tailscale, ${mac.latency}` : "This computer");
/** The agents that are alive on a Mac: at work, paused, or stopped on a question or a failure. */
const alive = (agent: DashAgent) => agent.status === "running" || agent.status === "waiting" || agent.status === "failed" || agent.status === "paused";
const selectedWash = "color-mix(in srgb, var(--theme-accent) 9%, transparent)";
const selectedEdge = "color-mix(in srgb, var(--theme-accent) 62%, transparent)";

// Parts of this page -----------------------------------------------------------------------------------------------------

/** The tile a device's glyph sits on. */
function Tile({ icon: Icon, size = 32 }: { icon: LucideIcon; size?: number }) {
    return (
        <span className="flex shrink-0 items-center justify-center rounded-[7px]" style={{ width: size, height: size, background: n.tint, color: n.text }}>
            <Icon size={Math.round(size * 0.5)} strokeWidth={stroke} aria-hidden />
        </span>
    );
}

/** Notion's switch: a small pill with a white knob, the accent when on. */
function Toggle({ on, onChange, children, demo }: { on: boolean; onChange: (on: boolean) => void; children: ReactNode; demo?: string }) {
    return (
        <button
            type="button"
            role="switch"
            aria-checked={on}
            data-demo={demo}
            onClick={(event) => {
                event.stopPropagation();
                onChange(!on);
            }}
            className="-ml-1 inline-flex h-7 items-center gap-2 rounded-[6px] px-1 text-[13.5px] transition-colors duration-100 hover:bg-[var(--theme-tint)]"
            style={{ color: n.text }}
        >
            <span className="relative h-4 w-7 shrink-0 rounded-full transition-colors duration-150 motion-reduce:transition-none" style={{ background: on ? n.accent : "color-mix(in srgb, var(--theme-soft) 42%, transparent)" }}>
                <span
                    className="absolute left-0.5 top-0.5 size-3 rounded-full bg-white shadow-[0_1px_2px_rgba(0,0,0,0.3)] transition-transform duration-150 motion-reduce:transition-none"
                    style={{ transform: on ? "translateX(12px)" : undefined }}
                />
            </span>
            {children}
        </button>
    );
}

/** One measure of a load: its name, a thin bar, its value. Amber only when it is nearly full. */
function Meter({ label, share, value }: { label: string; share: number; value: string }) {
    const fill = share >= 90 ? tones.orange.dot : "color-mix(in srgb, var(--theme-text) 52%, transparent)";
    return (
        <div className="grid grid-cols-[70px_minmax(0,1fr)_auto] items-center gap-3 text-[13px] leading-5">
            <span style={{ color: n.soft }}>{label}</span>
            <span className="block h-1 overflow-hidden rounded-full" style={{ background: n.press }}>
                <span className="block h-full rounded-full transition-[width] duration-500 motion-reduce:transition-none" style={{ width: `${Math.min(100, Math.max(2, share))}%`, background: fill }} />
            </span>
            <span className="min-w-[76px] whitespace-nowrap text-right tabular-nums" style={{ color: n.text }}>
                {value}
            </span>
        </div>
    );
}

/** On battery, its level: orange when it is kept awake or low, since a long run needs the charger. Otherwise the charger. */
function Power({ mac, awake }: { mac: Mac; awake: boolean }) {
    const level = mac.battery;
    const Icon = level === null ? (mac.laptop ? PlugZap : Plug) : level <= 20 ? BatteryLow : level <= 60 ? BatteryMedium : BatteryFull;
    const warn = level !== null && (awake || level <= 20);
    return (
        <span title={mac.power} aria-label={mac.power} className="flex shrink-0 items-center gap-1 text-[13px] tabular-nums" style={{ color: warn ? tones.orange.dot : n.soft }}>
            <Icon size={15} strokeWidth={stroke} aria-hidden />
            {level === null ? null : `${level}%`}
        </span>
    );
}

/** This Mac's real power, from the dev server's `pmset` every 30 seconds. Null until it answers, and where it cannot. */
function useThisPower(): Pick<Mac, "power" | "battery"> | null {
    const [power, setPower] = useState<Pick<Mac, "power" | "battery"> | null>(null);
    useEffect(() => {
        let live = true;
        const read = () =>
            fetch("/api/power")
                .then((response) => (response.ok ? response.json() : null))
                .then((value) => live && value && setPower(value))
                .catch((error) => console.warn("Could not read this Mac's power:", error));
        void read();
        const timer = setInterval(read, 30_000);
        return () => {
            live = false;
            clearInterval(timer);
        };
    }, []);
    return power;
}

/** What a Mac is, as short facts. Wider labels than the shared Facts: "Ready as a server" stays on one line. */
function MacFacts({ rows }: { rows: [string, ReactNode, string?][] }) {
    return (
        <dl className="grid grid-cols-[132px_minmax(0,1fr)] gap-x-4 gap-y-2 text-[14px] leading-[1.45]">
            {rows.map(([label, value, color]) => (
                <div key={label} className="contents">
                    <dt style={{ color: n.soft }}>{label}</dt>
                    <dd className="min-w-0" style={{ color: color ?? n.text }}>
                        {value}
                    </dd>
                </div>
            ))}
        </dl>
    );
}

/** A to-do's box: ticked when done, turning while it runs, orange and empty while it waits on you, empty until then. */
function TodoBox({ state, size = 16 }: { state: StepState; size?: number }) {
    if (state === "running") return <Spinner size={size - 3} label="Running" />;
    if (state === "done")
        return (
            <span role="img" aria-label="Done" className="flex shrink-0 items-center justify-center rounded-[3px]" style={{ width: size, height: size, background: n.accent }}>
                <svg viewBox="0 0 12 12" width={size - 6} height={size - 6} aria-hidden>
                    <path d="M2.5 6.2 5 8.5 9.5 3.5" fill="none" stroke="var(--theme-window)" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" />
                </svg>
            </span>
        );
    const waits = state === "waiting";
    return <span role="img" aria-label={waits ? "Waits for you" : "To do"} className="shrink-0 rounded-[3px]" style={{ width: size, height: size, boxShadow: `inset 0 0 0 1.5px ${waits ? tones.orange.dot : n.faint}` }} />;
}

// What a Mac can do (TODO.md section 3.6) ------------------------------------------------------------------------------------

/** What each Mac has beyond the command-line tools, as its engine reads it at start. */
const extrasStore = createStore<{ xcode: Record<HostId, string>; docker: Record<HostId, string | null> }>({
    xcode: { home: "Xcode 26.1 and the iOS Simulator", work: "Xcode 26.1 and the iOS Simulator", this: "Xcode 26.1 and the iOS Simulator" },
    docker: { home: "OrbStack, running", work: null, this: "OrbStack" },
});

type Job = { id: string; title: string; ok: boolean; detail: string; fix?: { label: string; run: () => void } };

/** The jobs a Mac can do: yes, or no with what is missing and the one click that adds it. */
function jobsOf(mac: Mac, box: Toolbox, extras: ReturnType<typeof extrasStore.get>): Job[] {
    const has = (id: string) => Boolean(box[id]?.[mac.id]);
    const install = (ids: string[], what: string) => () => {
        ids.forEach((id) => installTool(id, mac.id));
        say(`Installed ${what} on ${mac.name}`);
    };
    const agents = [
        { id: "claude", name: "Claude Code" },
        { id: "codex", name: "Codex" },
        { id: "opencode", name: "OpenCode" },
    ];
    const agentsIn = agents.filter((agent) => has(agent.id));
    const agentsOut = agents.filter((agent) => !has(agent.id));
    const kinds = [
        { name: "web", tools: ["node", "pnpm"] },
        { name: "Python", tools: ["uv"] },
        { name: "Rust", tools: ["cargo"] },
    ];
    const kindsIn = kinds.filter((kind) => kind.tools.every(has));
    const kindsOut = kinds.filter((kind) => !kind.tools.every(has));
    const toolsOut = kindsOut.flatMap((kind) => kind.tools.filter((id) => !has(id)));
    const docker = extras.docker[mac.id];
    return [
        {
            id: "agents",
            title: "Run agents",
            ok: agentsIn.length > 0,
            detail: `${listed(agentsIn.map((agent) => agent.name))}${agentsOut.length ? `. ${listed(agentsOut.map((agent) => agent.name))} ${agentsOut.length === 1 ? "is" : "are"} not installed` : ""}`,
            fix: agentsOut.length
                ? {
                      label: "Install",
                      run: install(
                          agentsOut.map((agent) => agent.id),
                          listed(agentsOut.map((agent) => agent.name)),
                      ),
                  }
                : undefined,
        },
        {
            id: "build",
            title: "Build and test",
            ok: kindsIn.length > 0,
            detail: `${listed(kindsIn.map((kind) => kind.name)).replace(/^web/, "Web")}${kindsOut.length ? `. ${listed(kindsOut.map((kind) => kind.name))} needs ${listed(toolsOut)}` : ""}`,
            fix: toolsOut.length ? { label: "Install", run: install(toolsOut, listed(toolsOut)) } : undefined,
        },
        { id: "xcode", title: "iOS and Mac apps", ok: true, detail: extras.xcode[mac.id] },
        {
            id: "docker",
            title: "Linux containers",
            ok: docker !== null,
            detail: docker ?? "Docker is not installed",
            fix:
                docker === null
                    ? {
                          label: "Install",
                          run: () => {
                              extrasStore.set((s) => ({ docker: { ...s.docker, [mac.id]: "OrbStack" } }));
                              say(`Installed OrbStack on ${mac.name}`);
                          },
                      }
                    : undefined,
        },
        { id: "screen", title: "Let an agent drive its screen", ok: true, detail: "Screen Sharing is on" },
    ];
}

function JobRow({ job }: { job: Job }) {
    return (
        <li className="flex items-start gap-2.5 py-[7px]">
            <span className="flex h-5 w-4 shrink-0 items-center justify-center" style={{ color: job.ok ? tones.green.dot : tones.red.dot }}>
                {job.ok ? <Check size={15} strokeWidth={2.2} role="img" aria-label="Yes" /> : <X size={15} strokeWidth={2.2} role="img" aria-label="No" />}
            </span>
            <span className="min-w-0 flex-1">
                <span className="block text-[14px] leading-5" style={{ color: n.text }}>
                    {job.title}
                </span>
                <span className="mt-0.5 block text-[13px] leading-[1.45]" style={{ color: n.soft }}>
                    {job.detail}
                </span>
            </span>
            {job.fix ? (
                <Button small onClick={job.fix.run}>
                    {job.fix.label}
                </Button>
            ) : null}
        </li>
    );
}

// "Set up this Mac", as to-dos ---------------------------------------------------------------------------------------------

type StepState = "done" | "running" | "pending" | "waiting";
type ItemView = { title: string; detail?: string; state: StepState };
type StepView = { step: SetupStep; state: StepState; items: ItemView[]; note: ReactNode };

/** A setup that runs: the plan it walks, where it is, and when the step it is on began. */
type Run = { host: HostId; plan: SetupStep[]; step: number; item: number };

function SetupRow({ view, open, toggle }: { view: StepView; open: boolean; toggle: () => void }) {
    const code = view.step.id === "tools" || view.step.id === "logins";
    return (
        <li>
            <button type="button" onClick={toggle} aria-expanded={open} className="flex min-h-9 w-full items-center gap-2 rounded-[6px] pr-2 text-left transition-colors duration-100 hover:bg-[var(--theme-tint)]">
                <Caret open={open} size={8} />
                <TodoBox state={view.state} />
                <span className="ml-0.5 min-w-0 flex-1 truncate text-[14px]" style={{ color: view.state === "done" ? n.soft : n.text }}>
                    {view.step.title}
                </span>
                <span className="shrink-0 whitespace-nowrap pl-2 text-[13px] tabular-nums">{view.note}</span>
            </button>
            <Fold open={open}>
                <ul className="pb-2 pl-[54px] pr-2 pt-0.5">
                    {view.items.length ? (
                        view.items.map((item) => (
                            <li key={item.title} className="flex h-7 items-center gap-2.5 text-[13.5px]">
                                <TodoBox state={item.state} size={14} />
                                <span className={`min-w-0 flex-1 truncate ${code ? `${mono} text-[12.5px]` : ""}`} style={{ color: item.state === "pending" ? n.soft : n.text }}>
                                    {item.title}
                                </span>
                                {item.detail ? (
                                    <span className="shrink-0 text-[13px]" style={{ color: item.state === "waiting" ? tones.orange.dot : n.soft }}>
                                        {item.detail}
                                    </span>
                                ) : null}
                            </li>
                        ))
                    ) : (
                        <li className="flex h-7 items-center text-[13.5px]" style={{ color: n.soft }}>
                            Nothing to check here.
                        </li>
                    )}
                </ul>
            </Fold>
        </li>
    );
}

// Load over time ------------------------------------------------------------------------------------------------------------

/** A quiet square button with one glyph: the arrows of the load chart. */
function StepButton({ icon: Icon, label, title, disabled, onClick }: { icon: LucideIcon; label: string; title: string; disabled: boolean; onClick: () => void }) {
    return (
        <button
            type="button"
            aria-label={label}
            title={title}
            disabled={disabled}
            onClick={onClick}
            className="flex size-7 items-center justify-center rounded-[6px] transition-colors duration-100 enabled:hover:bg-[var(--theme-tint)] disabled:cursor-default"
            style={{ color: disabled ? n.faint : n.soft }}
        >
            <Icon size={16} strokeWidth={stroke} aria-hidden />
        </button>
    );
}

/** The load of the Mac in front over the last hour, day, week or month, or any such range before it. */
function LoadOverTime({ mac, range, back }: { mac: Mac; range: LoadRange; back: number }) {
    const history = loadHistory(mac.id, range, back);
    const average = loadMean(history.cpu);
    const most = loadBackMost(range);
    const step = (by: number) => machinesStore.set(() => ({ loadBack: back + by }));
    return (
        <section data-demo="machines-history" className="mt-10">
            <div className="flex flex-wrap items-center gap-x-3 gap-y-2">
                <Heading className="mt-0">Load over time</Heading>
                <span className="ml-auto flex flex-wrap items-center justify-end gap-x-2 gap-y-2">
                    <span className="text-[13px] tabular-nums" style={{ color: n.soft }} aria-live="polite">
                        {loadPeriod(range, back)}
                    </span>
                    <span className="flex items-center">
                        <StepButton icon={ChevronLeft} label="Earlier" title={back >= most ? "Older minutes are not kept: Settings, Machines, Keep minutes for" : "Earlier"} disabled={back >= most} onClick={() => step(1)} />
                        <StepButton icon={ChevronRight} label="Later" title="Later" disabled={!back} onClick={() => step(-1)} />
                    </span>
                    <Segmented<LoadRange>
                        label="Range of the load chart"
                        value={range}
                        onChange={(id) => machinesStore.set(() => ({ loadRange: id, loadBack: 0 }))}
                        options={(Object.keys(loadRanges) as LoadRange[]).map((id) => ({ id, label: loadRanges[id].label }))}
                    />
                </span>
            </div>
            {/* The chart of the Classic page in Notion's dress: a hairline edge on the sheet, no lift. A new range draws its lines in again. */}
            <div className="mt-3">
                <KpiChart
                    key={`${mac.id}.${range}.${back}`}
                    className="!max-w-none !rounded-[10px] !bg-transparent !shadow-[inset_0_0_0_1px_var(--theme-line)] ![--ui-kpic-card:var(--theme-sheet)] ![--ui-kpic-plot:168px]"
                    title={`Average load on ${mac.name}`}
                    value={average === null ? "Asleep" : `${average}%`}
                    labels={history.labels}
                    tooltipLabels={history.tips}
                    tooltipList={(index) => loadTip(history, index, mac)}
                    series={[
                        { label: "Processor", color: n.accent, values: history.cpu },
                        { label: "Memory", color: "color-mix(in srgb, var(--theme-text) 42%, transparent)", values: history.memory },
                    ]}
                    format={(value) => `${Math.round(value)}%`}
                    defaultIndex={history.labels.length - 1}
                    emptyText={`${mac.name} slept the whole time`}
                    footer={loadStory(history, mac)}
                />
            </div>
        </section>
    );
}

// The cards ----------------------------------------------------------------------------------------------------------------

/** A card of the grid: a hairline edge, the accent around the one in front. */
function cardStyle(on: boolean) {
    return { background: on ? selectedWash : undefined, boxShadow: `inset 0 0 0 ${on ? 1.5 : 1}px ${on ? selectedEdge : n.line}` };
}

function MacCard({
    mac,
    on,
    dash,
    now,
    settingUp,
    server,
    awake,
    newHere,
    onSelect,
    onAwake,
}: {
    mac: Mac;
    on: boolean;
    dash: Dashboard;
    now: number;
    settingUp: boolean;
    server: boolean;
    awake: boolean;
    newHere: boolean;
    onSelect: () => void;
    onAwake: (on: boolean) => void;
}) {
    const working = dash.agents.filter((agent) => agent.host === mac.id && alive(agent));
    const busy = working.filter((agent) => agent.status === "running").length;
    const terminals = terminalsOn(mac.id).filter((terminal) => terminal.running).length;
    const risk = !awake && busy > 0;
    const cpu = cpuOf(mac.id, now);
    const memory = memoryOf(mac.id, now);
    const state: { color: string; text: string } = awake
        ? { color: tones.green.dot, text: "Kept awake while agents work" }
        : risk
          ? { color: tones.orange.dot, text: `It can sleep while ${count(busy, "agent")} work` }
          : { color: n.faint, text: "Awake, sleeps when it is idle" };
    return (
        <article
            data-mac={mac.id}
            onClick={onSelect}
            className={`@container flex min-w-0 cursor-pointer flex-col rounded-[10px] px-4 pb-3 pt-4 transition-[background-color,box-shadow] duration-100 ${on ? "" : "hover:bg-[var(--theme-tint)]"}`}
            style={cardStyle(on)}
        >
            <div className="flex items-start gap-3">
                <Tile icon={iconOf(mac)} />
                <div className="min-w-0 flex-1">
                    <button
                        type="button"
                        aria-pressed={on}
                        onClick={(event) => {
                            event.stopPropagation();
                            onSelect();
                        }}
                        className="block max-w-full truncate rounded-[4px] text-left text-[14.5px] font-medium leading-5"
                        style={{ color: n.text }}
                    >
                        {mac.name}
                    </button>
                    <p className="truncate text-[13px] leading-5" style={{ color: n.soft }}>
                        {mac.model}
                        {/* A narrow card keeps the model; the link is always in the facts of the Mac in front. */}
                        <span className="hidden @[340px]:inline">, {mac.latency ? `Tailscale ${mac.latency}` : "this computer"}</span>
                    </p>
                </div>
                <Tag tone={server ? "green" : "default"}>{server ? "Server" : "Not a server"}</Tag>
            </div>

            <p className="mt-3.5 flex items-center gap-2 text-[13px] leading-5" style={{ color: risk ? tones.orange.dot : n.soft }}>
                {settingUp ? <Spinner size={10} label="" /> : <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: state.color }} />}
                <span className="truncate">{settingUp ? "Being set up" : state.text}</span>
            </p>

            {/* The agents' marks share the first line only, so the counts under it keep the whole width. */}
            <div className="mt-3">
                <div className="flex h-6 items-center justify-between gap-3">
                    <p className="truncate text-[14px]" style={{ color: n.text }}>
                        {busy ? `${count(busy, "agent")} at work` : "No agent at work"}
                    </p>
                    {working.length ? (
                        <span className="flex shrink-0 items-center gap-1" aria-hidden>
                            {working.slice(0, 4).map((agent) => (
                                <AgentMark key={agent.id} agent={agent} />
                            ))}
                            {working.length > 4 ? (
                                <span className="pl-0.5 text-[12.5px] tabular-nums" style={{ color: n.soft }}>
                                    +{working.length - 4}
                                </span>
                            ) : null}
                        </span>
                    ) : null}
                </div>
                <p className="truncate text-[13px] leading-5" style={{ color: n.soft }}>
                    {count(workspacesOn(mac.id).length, "workspace")}, {terminals ? `${count(terminals, "terminal")} ${terminals === 1 ? "runs" : "run"}` : "no terminal runs"}
                </p>
            </div>

            <div className="mt-3.5 grid gap-1.5">
                <Meter label="Processor" share={cpu} value={`${cpu}%`} />
                <Meter label="Memory" share={(memory / mac.memory) * 100} value={`${Math.round(memory)} of ${mac.memory} GB`} />
            </div>

            <div className="mt-auto flex items-center gap-2 pt-3.5">
                <Toggle on={awake} onChange={onAwake} demo={`machines-awake-${mac.id}`}>
                    Keep awake
                </Toggle>
                <span className="ml-auto flex min-w-0 items-center gap-2">
                    {newHere ? <Tag>New workspaces</Tag> : null}
                    <Power mac={mac} awake={awake} />
                </span>
            </div>
        </article>
    );
}

/** The phone: a device too, but a screen for a Mac. It holds no workspace, so it has no load and no setup. */
function PhoneCard({ onShow }: { onShow: () => void }) {
    const mac = macById.get(phone.looksAt);
    return (
        <article className="flex min-w-0 flex-col rounded-[10px] px-4 pb-3 pt-4" style={cardStyle(false)}>
            <div className="flex items-start gap-3">
                <Tile icon={Smartphone} />
                <div className="min-w-0 flex-1">
                    <p className="truncate text-[14.5px] font-medium leading-5" style={{ color: n.text }}>
                        {phone.name}
                    </p>
                    <p className="truncate text-[13px] leading-5" style={{ color: n.soft }}>
                        The Bastion app
                    </p>
                </div>
                <Tag>Screen only</Tag>
            </div>
            <p className="mt-3.5 flex items-center gap-2 text-[13px] leading-5" style={{ color: n.soft }}>
                <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: tones.green.dot }} />
                <span className="truncate">Signed in, looks at {mac?.name}</span>
            </p>
            <p className="mt-3 text-[14px] leading-[1.5]" style={{ color: n.text }}>
                A phone holds no workspace: it is a screen.
            </p>
            <p className="mt-1 text-[13px] leading-[1.5]" style={{ color: n.soft }}>
                It runs nothing itself. The chats, diffs and approvals it shows run on {mac?.name}.
            </p>
            <div className="mt-auto flex items-center pt-3.5">
                <Button small tone="ghost" icon={iconOf(mac ?? macList[0])} className="-ml-1.5" onClick={onShow}>
                    Show {mac?.name}
                </Button>
            </div>
        </article>
    );
}

// The page -------------------------------------------------------------------------------------------------------------

export function NotionMachines(_: { fallback: ReactNode }) {
    const dash = useDashboard();
    const now = useClock(3000);
    const state = machinesStore.use();
    const box = useToolbox();
    const extras = extrasStore.use();
    const [run, setRun] = useState<Run | null>(null);
    /** The Mac whose logins open in a terminal right now. */
    const [loggingIn, setLoggingIn] = useState<HostId | null>(null);
    /** The setup steps the owner opened, by Mac. */
    const [opened, setOpened] = useState<Set<string>>(() => new Set());
    const turn = useRef(0);
    useEffect(() => () => void turn.current++, []);

    const thisPower = useThisPower();
    const macs = thisPower ? macList.map((item) => (item.id === "this" ? { ...item, ...thisPower } : item)) : macList;
    const mac = macs.find((item) => item.id === state.selected) ?? macs[0];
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
            for (let item = 0; item < Math.max(1, plan[step].items.length); item++) {
                setRun({ host, plan, step, item });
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
        setLoggingIn(host);
        await sleep(1700);
        if (turn.current !== id) return;
        logins.forEach((tool) => logInTool(tool.id, host));
        setLoggingIn(null);
        say(`${name} is ready as a server`);
    };

    // The Mac in front ------------------------------------------------------------------------------------------------------
    const server = state.server[mac.id];
    const ready = readiness(mac.id, box, state);
    const running = run?.host === mac.id ? run : null;
    const plan = running?.plan ?? setupSteps(mac.id, box);
    const logins = loginsToDo(mac.id, box);
    const isSetUp = state.setUp[mac.id];
    const waitsOn = (title: string) => logins.some((tool) => tool.command === title);
    const steps: StepView[] = plan.map((step, index): StepView => {
        const items = (upTo: number, live = -1): ItemView[] =>
            step.items.map((item, at) => ({
                title: item.title,
                detail: at < upTo ? item.detail : undefined,
                state: at < upTo ? (step.id === "logins" && !running && waitsOn(item.title) ? "waiting" : "done") : at === live ? "running" : "pending",
            }));
        const quiet = (text: string, color: string = n.faint) => <span style={{ color }}>{text}</span>;
        if (running) {
            if (index < running.step) return { step, state: "done", items: items(step.items.length), note: quiet(step.fact) };
            if (index === running.step) return { step, state: "running", items: items(running.item, running.item), note: quiet(step.doing, n.soft) };
            return { step, state: "pending", items: items(0), note: step.id === "logins" && !isSetUp ? quiet("Yours to do") : null };
        }
        if (!isSetUp) return { step, state: "pending", items: items(0), note: step.id === "tools" ? quiet(step.fact, n.soft) : step.id === "logins" ? quiet("Yours to do") : null };
        if (step.id === "logins" && loggingIn === mac.id) return { step, state: "running", items: items(step.items.length), note: quiet("Logging in", n.soft) };
        if (step.id === "logins" && logins.length) return { step, state: "waiting", items: items(step.items.length), note: quiet(step.fact, tones.orange.dot) };
        return { step, state: "done", items: items(step.items.length), note: quiet(step.fact) };
    });
    const toggleStep = (key: string) =>
        setOpened((before) => {
            const next = new Set(before);
            if (next.has(key)) next.delete(key);
            else next.add(key);
            return next;
        });

    const memoryNow = memoryOf(mac.id, now);
    const cpuNow = cpuOf(mac.id, now);
    const atWork = agentsOn(mac.id);
    const terminals = terminalsOn(mac.id);
    const live = terminals.filter((terminal) => terminal.running);
    const allowed = allowList.filter((entry) => entry.host === mac.id && !state.removed.includes(entry.id));
    const battery = mac.battery !== null && state.awake[mac.id];
    const jobs = jobsOf(mac, box, extras);

    // The line on top.
    const servers = macList.filter((item) => state.server[item.id]).map((item) => item.name);
    const atWorkAll = dash.agents.filter((agent) => alive(agent) && agent.status === "running").length;

    return (
        <div className="h-full" data-dashboard-page="machines" data-layout="notion">
            <Page top={16}>
                <p className="text-[14.5px] leading-[1.5]" style={{ color: n.soft }}>
                    <span className="font-semibold" style={{ color: n.text }}>
                        {count(macList.length, "Mac")} and a phone.
                    </span>{" "}
                    {listed(servers)} {servers.length === 1 ? "serves" : "serve"} your devices, {count(atWorkAll, "agent")} at work, and new workspaces run on {macById.get(state.newOn)?.name}.
                </p>

                <div data-demo="machines-list" className="mt-4 grid gap-3 @[620px]:grid-cols-2 @[1040px]:grid-cols-4">
                    {macs.map((item) => (
                        <MacCard
                            key={item.id}
                            mac={item}
                            on={item.id === mac.id}
                            dash={dash}
                            now={now}
                            settingUp={run?.host === item.id}
                            server={state.server[item.id]}
                            awake={state.awake[item.id]}
                            newHere={state.newOn === item.id}
                            onSelect={() => select(item.id)}
                            onAwake={(on) => keepAwake(item.id, on)}
                        />
                    ))}
                    <PhoneCard onShow={() => select(phone.looksAt)} />
                </div>

                {/* The Mac in front, set apart from the cards by one line. */}
                <section aria-label={`${mac.name}, in depth`} className="mt-9 pt-7" style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                    <div className="flex flex-wrap items-center gap-x-4 gap-y-3">
                        <Tile icon={iconOf(mac)} size={36} />
                        <div className="min-w-0 flex-1">
                            <h2 className="flex items-center gap-2.5 text-[18px] font-semibold leading-[1.3] tracking-[-0.01em]" style={{ color: n.text }}>
                                {mac.name}
                                <Tag tone={server ? "green" : "default"}>{server ? "Server" : "Not a server"}</Tag>
                            </h2>
                            <p className="mt-0.5 text-[13.5px]" style={{ color: n.soft }}>
                                {mac.model}, {mac.chip}, {mac.cores} cores, {mac.memory} GB
                            </p>
                        </div>
                        <div className="flex flex-wrap items-center gap-2">
                            <Button data-demo="machines-terminal" icon={SquareTerminal} onClick={() => say(`Opened a terminal on ${mac.name}`)}>
                                Open a terminal
                            </Button>
                            {ready.ready && !server ? (
                                <Button tone="primary" data-demo="machines-make-server" onClick={() => makeServer(mac.id)}>
                                    Make it a server
                                </Button>
                            ) : null}
                        </div>
                    </div>

                    <div className="mt-7 grid gap-x-12 gap-y-9 @[760px]:grid-cols-2 @[1100px]:grid-cols-3">
                        {/* What it is, and what it can do. */}
                        <div className="min-w-0">
                            <section data-demo="machines-facts">
                                <Heading className="mt-0">About</Heading>
                                <div className="mt-3">
                                    <MacFacts
                                        rows={[
                                            ["Link", linkOf(mac)],
                                            ["Engine", `${mac.engine}, ${mac.macos}`],
                                            ["Power", battery ? `${mac.power}. Plug it in for a long run` : mac.power, battery ? tones.orange.dot : undefined],
                                            ["Server for", server ? (mac.serverFor ?? "Your other devices") : "Nothing yet"],
                                            ["Looked at by", mac.lookedAtBy.length ? listed(mac.lookedAtBy) : "No other device"],
                                            [
                                                "New workspaces",
                                                state.newOn === mac.id ? (
                                                    "Run here"
                                                ) : (
                                                    <button
                                                        type="button"
                                                        data-demo="machines-new-here"
                                                        onClick={() => runNewHere(mac.id)}
                                                        className="rounded-[4px] underline decoration-[color-mix(in_srgb,var(--theme-soft)_55%,transparent)] underline-offset-[3px] transition-colors duration-100 hover:decoration-[var(--theme-text)]"
                                                        style={{ color: n.text }}
                                                    >
                                                        Run them here
                                                    </button>
                                                ),
                                            ],
                                            ["Ready as a server", running ? "Being set up" : ready.text, ready.ready || running ? undefined : tones.orange.dot],
                                        ]}
                                    />
                                </div>
                            </section>
                            <Heading className="mt-9">
                                What it can do
                            </Heading>
                            <ul className="mt-2">
                                {jobs.map((job) => (
                                    <JobRow key={job.id} job={job} />
                                ))}
                            </ul>
                        </div>

                        {/* Its setup, as to-dos that run. */}
                        <div className="min-w-0">
                            <section data-demo="machines-setup">
                                <div className="flex items-center gap-3">
                                    <Heading className="mt-0">{isSetUp && !running ? `${mac.name} is set up` : `Set up ${mac.id === "this" ? "this Mac" : mac.name}`}</Heading>
                                    <span className="ml-auto">
                                        {isSetUp ? (
                                            <Button small tone="ghost" data-demo="machines-setup-run" disabled={Boolean(running)} onClick={() => void setUp(mac.id)}>
                                                {running ? "Checking…" : "Check again"}
                                            </Button>
                                        ) : (
                                            <Button small tone="primary" data-demo="machines-setup-run" disabled={Boolean(running)} onClick={() => void setUp(mac.id)}>
                                                {running ? "Setting up…" : "Set up this Mac"}
                                            </Button>
                                        )}
                                    </span>
                                </div>
                                {!isSetUp && !running ? (
                                    <p className="mt-1.5 text-[13.5px] leading-[1.5]" style={{ color: n.soft }}>
                                        Run it while you sit at {mac.id === "this" ? "this Mac" : mac.name}: macOS asks for each permission on its own screen.
                                    </p>
                                ) : null}
                                <ul className="-ml-1 mt-2">
                                    {steps.map((view, index) => {
                                        const key = `${mac.id}.${view.step.id}`;
                                        const open = running?.step === index || opened.has(key);
                                        return <SetupRow key={key} view={view} open={open} toggle={() => toggleStep(key)} />;
                                    })}
                                </ul>
                                {isSetUp && !running && logins.length && loggingIn !== mac.id ? (
                                    <div className="mt-3">
                                        <Callout
                                            tone="orange"
                                            icon={<KeyRound size={18} strokeWidth={stroke} />}
                                            actions={
                                                <Button tone="primary" onClick={() => void logIn(mac.id)}>
                                                    Log in
                                                </Button>
                                            }
                                        >
                                            <p className="font-medium">
                                                {listed(logins.map((tool) => tool.command))} {logins.length === 1 ? "is" : "are"} not logged in on {mac.name}
                                            </p>
                                            <p className="mt-0.5" style={{ color: n.soft }}>
                                                A login is never copied: it opens in a terminal on {mac.name}.
                                            </p>
                                        </Callout>
                                    </div>
                                ) : null}
                            </section>
                        </div>

                        {/* Its load, what works on it, and what it may run without asking. */}
                        <div className="min-w-0 @[760px]:col-start-1 @[1100px]:col-start-auto">
                            <section data-demo="machines-load" className="mb-9">
                                <Heading className="mt-0">Load now</Heading>
                                <div className="mt-3 grid gap-2">
                                    <Meter label="Processor" share={cpuNow} value={`${cpuNow}%`} />
                                    <Meter label="Memory" share={(memoryNow / mac.memory) * 100} value={`${Math.round(memoryNow)} of ${mac.memory} GB`} />
                                    <Meter label="Disk" share={(mac.diskUsed / mac.disk) * 100} value={`${mac.disk - mac.diskUsed} GB free`} />
                                </div>
                            </section>
                            <section data-demo="machines-work">
                                <div className="flex items-baseline gap-3">
                                    <Heading className="mt-0" count={atWork.length + live.length}>
                                        At work
                                    </Heading>
                                    <span className="ml-auto text-[13px]" style={{ color: n.soft }}>
                                        {count(workspacesOn(mac.id).length, "workspace")}
                                    </span>
                                </div>
                                {atWork.length || live.length ? (
                                    <ul className="-mx-1.5 mt-2">
                                        {atWork.map((agent) => (
                                            <li key={agent.id}>
                                                <button
                                                    type="button"
                                                    onClick={() => openAgent(agent.id)}
                                                    className="flex h-9 w-full items-center gap-2.5 rounded-[6px] px-1.5 text-left transition-colors duration-100 hover:bg-[var(--theme-tint)]"
                                                >
                                                    <AgentMark agent={agent} />
                                                    <span className="min-w-0 flex-1 truncate text-[14px]" style={{ color: n.text }}>
                                                        {agent.kind === "sub" ? `${agent.name} of ${dash.byId.get(agent.parent ?? "")?.name ?? "an agent"}` : agent.name}
                                                        <span className="ml-2 text-[13px]" style={{ color: n.soft }}>
                                                            {agent.model}
                                                        </span>
                                                    </span>
                                                    <AgentState agent={agent} />
                                                </button>
                                            </li>
                                        ))}
                                        {live.map((terminal) => (
                                            <li key={terminal.id} className="flex h-9 items-center gap-2.5 px-1.5">
                                                <span className="flex size-5 shrink-0 items-center justify-center" style={{ color: n.soft }}>
                                                    <SquareTerminal size={15} strokeWidth={stroke} aria-hidden />
                                                </span>
                                                <span className="min-w-0 flex-1 truncate">
                                                    <span className={`${mono} text-[12.5px]`} style={{ color: n.text }}>
                                                        {terminal.title}
                                                    </span>
                                                    <span className="ml-2 text-[13px]" style={{ color: n.soft }}>
                                                        {terminal.workspace}
                                                    </span>
                                                </span>
                                                <span className="flex shrink-0 items-center gap-1.5 text-[13px]" style={{ color: n.soft }}>
                                                    <span aria-hidden className="size-[6px] rounded-full" style={{ background: tones.green.dot }} />
                                                    Running
                                                </span>
                                            </li>
                                        ))}
                                    </ul>
                                ) : (
                                    <p className="mt-2 text-[14px] leading-[1.5]" style={{ color: n.soft }}>
                                        Nothing works on {mac.name} right now. Its {count(workspacesOn(mac.id).length, "workspace")} and {count(terminals.length, "terminal")} rest.
                                    </p>
                                )}
                            </section>

                            <section data-demo="machines-allow" className="mt-9">
                                <Heading className="mt-0" count={allowed.length || undefined}>
                                    Always allowed
                                </Heading>
                                {allowed.length ? (
                                    <ul className="-mx-1.5 mt-2">
                                        {allowed.map((entry) => (
                                            <li key={entry.id} className="group flex min-h-11 items-center gap-2 rounded-[6px] px-1.5 py-1 transition-colors duration-100 hover:bg-[var(--theme-tint)]">
                                                <span className="min-w-0 flex-1">
                                                    <code className={`${mono} block truncate text-[12.5px] leading-5`} style={{ color: n.text }}>
                                                        {entry.command}
                                                    </code>
                                                    <span className="block truncate text-[13px] leading-[18px]" style={{ color: n.soft }}>
                                                        In {entry.folder}, since {entry.added}
                                                    </span>
                                                </span>
                                                <Button
                                                    small
                                                    tone="ghost"
                                                    aria-label={`Remove ${entry.command} from the allow list`}
                                                    className="opacity-0 focus-visible:opacity-100 group-hover:opacity-100 [@media(hover:none)]:opacity-100"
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
                                    <p className="mt-2 text-[14px] leading-[1.5]" style={{ color: n.soft }}>
                                        Nothing runs without asking on {mac.name}. Choose Always on an approval and the command lands here.
                                    </p>
                                )}
                            </section>
                        </div>
                    </div>

                    <LoadOverTime mac={mac} range={state.loadRange} back={state.loadBack} />
                </section>
            </Page>
        </div>
    );
}

/** How an agent is doing, at the end of its row: how long it has worked, or a status when it waits or stopped. */
const agentLook: Partial<Record<DashAgent["status"], { tone: Tone; label: string }>> = { waiting: { tone: "orange", label: "Needs you" }, failed: { tone: "red", label: "Failed" }, paused: { tone: "yellow", label: "Paused" } };
function AgentState({ agent }: { agent: DashAgent }) {
    const look = agentLook[agent.status];
    if (look) return <Status tone={look.tone}>{look.label}</Status>;
    return (
        <span className="shrink-0 text-[13px] tabular-nums" style={{ color: n.soft }}>
            {fmt.span(clockNow() - agent.started)}
        </span>
    );
}
