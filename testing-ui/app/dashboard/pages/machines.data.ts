"use client";

// The Machines page's own world: what each Mac is, how loaded it is, what "Set up this Mac" checks (TODO.md section 3).
// The Macs themselves, their workspaces and the allow list come from ../data, their terminals from app/shared/projects.
// The load is made from the Mac's name and the time, so it is the same on every load and it moves while the page is open.
// What the owner changes here (keep awake, the Mac of new workspaces, a setup) is kept outside React. A reload starts again.

import { projects } from "../../shared/projects";
import type { KpiTipList } from "@/components/ui/kpi-chart-clean";
import { MINUTE, NOW, agentById, fmt, hosts, machines, runs, seeded, workspaceById, workspaces, type HostId } from "../data";
import { cliTools, createStore, gapsBetween, loginsMissing, reposOn, type CliTool, type Toolbox } from "./tools.data";

// What each Mac is --------------------------------------------------------------------------------------------------------

export type Mac = {
    id: HostId;
    name: string;
    /** "Mac Studio" */
    model: string;
    chip: string;
    macos: string;
    /** "18 ms" over Tailscale, or null for the Mac in front of the owner. */
    latency: string | null;
    engine: string;
    cores: number;
    memory: number;
    disk: number;
    diskUsed: number;
    laptop: boolean;
    /** "Plugged in" */
    power: string;
    /** On battery: a long run needs the charger. */
    battery: number | null;
    /** The organization that has it as its server, when it is one at "now". */
    serverFor: string | null;
    /** The devices that look at it now. */
    lookedAtBy: string[];
};

const own: Record<HostId, Pick<Mac, "chip" | "macos" | "cores" | "memory" | "disk" | "diskUsed" | "laptop" | "power" | "battery" | "serverFor" | "lookedAtBy">> = {
    home: { chip: "M4 Max", macos: "macOS 26.1", cores: 16, memory: 64, disk: 994, diskUsed: 682, laptop: false, power: "Plugged in", battery: null, serverFor: "Personal", lookedAtBy: ["This Mac", "iPhone 17 Pro"] },
    work: { chip: "M5 Pro", macos: "macOS 26.0", cores: 14, memory: 36, disk: 994, diskUsed: 412, laptop: true, power: "Plugged in, lid open", battery: null, serverFor: "Work", lookedAtBy: ["This Mac"] },
    this: { chip: "M4", macos: "macOS 26.1", cores: 10, memory: 24, disk: 494, diskUsed: 301, laptop: true, power: "On battery, 72%", battery: 72, serverFor: null, lookedAtBy: [] },
};

/** The Macs, the server first. */
export const macList: Mac[] = machines.map((machine) => ({
    id: machine.id,
    name: hosts[machine.id].name,
    model: machine.model,
    latency: machine.latency ?? null,
    engine: machine.engine.replace("Engine ", ""),
    ...own[machine.id],
}));
export const macById = new Map(macList.map((mac) => [mac.id, mac]));

/** The phone is a device too, but it never holds a workspace: it is a screen for a Mac. */
export const phone = { name: "iPhone 17 Pro", looksAt: "home" as HostId };

// Load --------------------------------------------------------------------------------------------------------------------

const clamp = (value: number, low: number, high: number) => Math.min(high, Math.max(low, value));
const jitter = (key: string) => seeded(key)() - 0.5;

/** The share of the processor in use at a time of the world, in percent. Work Mac was busy while the GRIB2 scan ran. */
export function cpuOf(host: HostId, time: number): number {
    const before = (NOW - time) / MINUTE;
    const wobble = jitter(`${host}.cpu.${Math.floor(time / 3000)}`);
    if (host === "home") return Math.round(clamp(37 + 8 * Math.sin(before / 6.5) + 5 * Math.sin(before / 2.1) + wobble * 6, 6, 94));
    if (host === "work") {
        const scan = before > 4 && before < 31;
        return Math.round(clamp(scan ? 47 + 7 * Math.sin(before / 3.4) + wobble * 6 : (before <= 4 ? 6 : 11) + wobble * 3, 2, 94));
    }
    return Math.round(clamp(15 + 4 * Math.sin(before / 4.7) + wobble * 5, 3, 94));
}
/** The memory in use, in gigabytes. */
export function memoryOf(host: HostId, time: number): number {
    const before = (NOW - time) / MINUTE;
    const value = host === "home" ? 41.2 - (before / 60) * 3.4 + 0.6 * Math.sin(before / 9) : host === "work" ? (before > 4 && before < 31 ? 18.7 + 0.5 * Math.sin(before / 5) : 14.1) : 13.2 + 0.3 * Math.sin(before / 8);
    return Math.round(value * 10) / 10;
}

// Load over time: the last hour, day, week or month, and the ones before ------------------------------------------------------

const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;
/** How far back the minutes go: Settings, Machines, "Keep minutes for". "Always" is a year, where the fake world starts. */
export function loadKeptDays(): number {
    const kept = savedSetting("machines.load.minutesFor");
    return kept === "always" ? 365 : Number(kept ?? 90) || 90;
}

const paris = (options: Intl.DateTimeFormatOptions) => {
    const format = new Intl.DateTimeFormat("en-US", { timeZone: "Europe/Paris", ...options });
    return (time: number) => format.format(time);
};
/** Sun 6:42 PM */
const weekdayClock = paris({ weekday: "short", hour: "numeric", minute: "2-digit" });
/** Sun, Nov 15, 6:42 PM */
const dateClock = paris({ weekday: "short", month: "short", day: "numeric", hour: "numeric", minute: "2-digit" });
/** Nov 15 */
const monthDay = paris({ month: "short", day: "numeric" });
/** Sun, Nov 15 */
const weekdayDate = paris({ weekday: "short", month: "short", day: "numeric" });

export type LoadRange = "hour" | "day" | "week" | "month";
/** Each range: how long it is, how far apart its points are, and how a point is named on the axis and in the tooltip. */
export const loadRanges: Record<LoadRange, { label: string; last: string; span: number; step: number; axis: (time: number) => string; tip: (time: number) => string }> = {
    hour: { label: "Hour", last: "Last hour", span: HOUR, step: MINUTE, axis: fmt.clock, tip: weekdayClock },
    day: { label: "Day", last: "Last 24 hours", span: DAY, step: HOUR, axis: fmt.clock, tip: weekdayClock },
    week: { label: "Week", last: "Last 7 days", span: 7 * DAY, step: 3 * HOUR, axis: monthDay, tip: dateClock },
    month: { label: "Month", last: "Last 30 days", span: 30 * DAY, step: DAY, axis: monthDay, tip: weekdayDate },
};
/** How many ranges back the owner can go before the engine has nothing kept. */
export const loadBackMost = (range: LoadRange) => Math.floor((loadKeptDays() * DAY) / loadRanges[range].span) - 1;

/** How busy the owner keeps the Macs at each hour, 0 to 1: work by day, agents into the evening, a quieter weekend. */
const weekdayRhythm = [0.3, 0.15, 0, 0, 0, 0, 0, 0.05, 0.3, 0.75, 1, 1, 0.85, 0.55, 0.8, 1, 1, 0.95, 0.85, 0.7, 0.6, 0.7, 0.65, 0.5];
const weekendRhythm = [0.4, 0.2, 0, 0, 0, 0, 0, 0, 0, 0.1, 0.25, 0.35, 0.35, 0.2, 0.3, 0.35, 0.4, 0.5, 0.6, 0.55, 0.45, 0.55, 0.6, 0.5];

/** The hour and the kind of day in Paris. ponytail: a fixed UTC+1, so the summer time before 25 October is an hour off. */
function parisClock(time: number) {
    const local = new Date(time + HOUR);
    const day = local.getUTCDay();
    return { hour: local.getUTCHours() + local.getUTCMinutes() / 60, weekend: day === 0 || day === 6, day: Math.floor((time + HOUR) / DAY) };
}

/** Some days carry a long job: a migration, a big test run, a scan. */
const heavyOn = (host: HostId, day: number) => seeded(`${host}.heavy.${day}`)() > 0.72;

/** The processor and the memory, both in percent, before the last hour. Null while the Mac sleeps. */
function pastLoad(host: HostId, time: number): { cpu: number; memory: number } | null {
    const { hour, weekend, day } = parisClock(time);
    const table = weekend ? weekendRhythm : weekdayRhythm;
    const at = Math.floor(hour);
    const busy = table[at] + (table[(at + 1) % 24] - table[at]) * (hour - at);
    const heavy = heavyOn(host, day) ? 1 : 0;
    const noise = jitter(`${host}.past.${Math.floor(time / (5 * MINUTE))}`);
    if (host === "home") {
        // The server: kept awake, agents round the clock, and the nightly checks at half past three.
        const night = Math.max(0, 1 - Math.abs(hour - 3.5));
        return { cpu: clamp(10 + 40 * busy + 24 * heavy * busy + 34 * night + noise * 8, 3, 96), memory: clamp(52 + 16 * busy + 6 * heavy + noise * 2, 20, 96) };
    }
    if (host === "work") {
        // The work server: kept awake, busy on work days, nearly idle on the weekend.
        const work = weekend ? 0.12 * busy : busy;
        return { cpu: clamp(4 + 46 * work + 22 * heavy * work + noise * 4, 2, 96), memory: clamp(36 + 22 * work + 4 * heavy * work + noise * 2, 20, 96) };
    }
    // This Mac sleeps at night: nobody keeps it awake.
    if (busy < 0.05) return null;
    return { cpu: clamp(8 + 20 * busy + 9 * heavy * busy + noise * 6, 3, 96), memory: clamp(48 + 10 * busy + noise * 2, 20, 96) };
}

/** The load at a time: the live model over the last hour, the owner's rhythm before it. */
function loadAt(host: HostId, time: number): { cpu: number; memory: number } | null {
    if (NOW - time >= HOUR) return pastLoad(host, time);
    return { cpu: cpuOf(host, time), memory: (memoryOf(host, time) / (macById.get(host)?.memory ?? 1)) * 100 };
}

export type LoadHistory = {
    labels: string[];
    tips: string[];
    /** What ran at each point; null while the Mac slept. */
    what: (LoadWhat | null)[];
    /** The mean of each step, in percent; null while the Mac slept through most of it. */
    cpu: (number | null)[];
    memory: (number | null)[];
    /** The highest reading of the processor and when it was. */
    peak: { value: number; time: number } | null;
};

/** A range of load, `back` ranges before now, oldest first. Each point is the mean of the step before it. */
export function loadHistory(host: HostId, range: LoadRange, back = 0): LoadHistory {
    const { span, step, axis, tip } = loadRanges[range];
    const end = NOW - back * span;
    const steps = span / step;
    const times = Array.from({ length: steps + 1 }, (_, index) => end - (steps - index) * step);
    // A step is read every 15 minutes, at most 24 times: a day of the month is read each hour.
    const reads = Math.max(1, Math.min(24, Math.round(step / (15 * MINUTE))));
    let peak: LoadHistory["peak"] = null;
    const points = times.map((time) => {
        const samples = Array.from({ length: reads }, (_, index) => time - (index * step) / reads).flatMap((at) => {
            const load = loadAt(host, at);
            // The first point's step reaches back before the range: its readings count in the mean, not for the peak.
            if (load && at > end - span && (!peak || load.cpu > peak.value)) peak = { value: load.cpu, time: at };
            return load ? [load] : [];
        });
        if (samples.length * 2 < reads) return null;
        const mean = (key: "cpu" | "memory") => Math.round(samples.reduce((sum, load) => sum + load[key], 0) / samples.length);
        return { cpu: mean("cpu"), memory: mean("memory") };
    });
    return {
        labels: times.map(axis),
        tips: times.map(tip),
        what: times.map((time, index) => { const point = points[index]; return point ? loadWhat(host, time, point.cpu) : null; }),
        cpu: points.map((point) => point?.cpu ?? null),
        memory: points.map((point) => point?.memory ?? null),
        peak,
    };
}

/** The name of a range: "Last 7 days", or its dates once the owner went back. */
export function loadPeriod(range: LoadRange, back: number): string {
    if (!back) return loadRanges[range].last;
    const { span } = loadRanges[range];
    const end = NOW - back * span;
    const name = range === "hour" || range === "day" ? weekdayClock : monthDay;
    return `${name(end - span)} to ${name(end)}`;
}

/** The mean of the readings of a range, leaving out the time asleep; null when it slept all along. */
export function loadMean(values: (number | null)[]): number | null {
    const readings = values.filter((value): value is number => value !== null);
    return readings.length ? Math.round(readings.reduce((sum, value) => sum + value, 0) / readings.length) : null;
}

/** A range of load in one sentence: the processor's mean and peak, the memory in gigabytes, the time asleep. */
export function loadStory(history: LoadHistory, mac: Mac): string {
    const mean = loadMean(history.cpu);
    const memory = history.memory.filter((value): value is number => value !== null);
    if (mean === null || !history.peak) return `${mac.name} slept the whole time.`;
    const gb = (share: number) => Math.round((share / 100) * mac.memory);
    const asleep = Math.round((history.cpu.filter((value) => value === null).length / history.cpu.length) * 100);
    const low = gb(Math.min(...memory));
    const high = gb(Math.max(...memory));
    // The process behind the peak, when one job made it.
    const busiest = loadWhat(mac.id, history.peak.time, history.peak.value).top.find((process) => process.name && process.cpu >= 10);
    return [
        `The processor ran at ${mean}% on average and peaked at ${Math.round(history.peak.value)}%, ${dateClock(history.peak.time)}${busiest ? `: ${busiest.name}, ${busiest.what}, took ${busiest.cpu}%` : ""}.`,
        `Memory ${low === high ? `stayed at ${low}` : `went from ${low} to ${high}`} of ${mac.memory} GB.`,
        asleep ? `${mac.name} slept ${asleep}% of the time.` : "",
    ]
        .filter(Boolean)
        .join(" ");
}

// What ran: the processes behind a point of the chart -------------------------------------------------------------------------

export type LoadProcess = { name: string; what: string; cpu: number };
/** What a Mac ran at a point of the chart: how many processes, how many agents, the busiest processes and then the others in one row. */
export type LoadWhat = { processes: number; agents: number; top: LoadProcess[] };

type Job = { name: string; what: string };
/** What runs on a Mac all the time, and its share of that small load. */
const background: Record<HostId, (Job & { weight: number })[]> = {
    home: [{ name: "kernel_task", what: "macOS", weight: 3 }, { name: "bastion", what: "Engine", weight: 3 }, { name: "WindowServer", what: "Screen", weight: 2 }, { name: "tailscaled", what: "Tailscale", weight: 1 }],
    work: [{ name: "kernel_task", what: "macOS", weight: 3 }, { name: "bastion", what: "Engine", weight: 3 }, { name: "WindowServer", what: "Screen", weight: 2 }, { name: "tailscaled", what: "Tailscale", weight: 1 }],
    this: [{ name: "WindowServer", what: "Screen", weight: 4 }, { name: "Google Chrome", what: "Browser", weight: 3 }, { name: "kernel_task", what: "macOS", weight: 2 }, { name: "bastion", what: "Engine", weight: 1 }],
};
/** The command an agent's work runs as, by workspace. ponytail: the rest are node. */
const commandOf: Record<string, string> = { "part-5-cards": "cargo", scaleway: "scw", "proto-compat": "python3" };
/** Before the runs the Dashboard knows: the usual jobs of each Mac, the long one of a heavy day, the nightly checks. */
const usualJobs: Record<HostId, Job[]> = {
    home: [{ name: "cargo", what: "Engine tests" }, { name: "node", what: "Dev server" }, { name: "node", what: "Live timing feed" }, { name: "postgres", what: "Local database" }, { name: "xcodebuild", what: "iPhone build" }],
    work: [{ name: "node", what: "Voice agent tests" }, { name: "python3", what: "Glossary build" }, { name: "node", what: "Dev server" }],
    this: [{ name: "cargo", what: "Part 4 build" }, { name: "python3", what: "Schema check" }, { name: "node", what: "Dev server" }],
};
const longJob: Record<HostId, Job> = { home: { name: "cargo", what: "Full test run" }, work: { name: "node", what: "GRIB2 archive scan" }, this: { name: "cargo", what: "Release build" } };
const baseProcesses: Record<HostId, number> = { home: 488, work: 452, this: 571 };
const RUNS_FROM = NOW - 3 * HOUR;

/** What ran on a Mac at a time with its processor at `cpu` percent. The shares of the processes add up to `cpu`. */
export function loadWhat(host: HostId, time: number, cpu: number): LoadWhat {
    const pick = seeded(`${host}.what.${Math.floor(time / MINUTE)}`);
    let agents: string[];
    let jobs: Job[];
    if (time >= RUNS_FROM) {
        // The runs of the Dashboard: an agent is a claude process, and its bash work is one more.
        const on = runs.filter((run) => agentById.get(run.agent)?.host === host && run.start <= time && (run.end ?? NOW) >= time);
        agents = [...new Set(on.map((run) => run.agent))].map((id) => workspaceById.get(id)?.title ?? id);
        jobs = on.filter((run) => run.status !== "waiting" && run.tools.includes("bash")).map((run) => ({ name: commandOf[run.agent] ?? "node", what: run.title }));
    } else {
        // Before them: as many jobs and agents as the load holds, the same ones for three hours.
        const { hour, day } = parisClock(time);
        const block = seeded(`${host}.jobs.${Math.floor(time / (3 * HOUR))}`);
        const usual = usualJobs[host];
        const first = Math.floor(block() * usual.length);
        jobs = Array.from({ length: cpu >= 45 ? 2 : cpu >= 18 ? 1 : 0 }, (_, k) => usual[(first + k) % usual.length]);
        if (host === "home" && hour > 2.5 && hour < 4.5) jobs.unshift({ name: "cargo", what: "Nightly checks" });
        else if (jobs.length && heavyOn(host, day)) jobs[0] = longJob[host];
        const mine = workspaces.filter((workspace) => workspace.host === host);
        const start = Math.floor(block() * mine.length);
        agents = Array.from({ length: Math.min(mine.length, Math.round(cpu / 12)) }, (_, k) => mine[(start + k) % mine.length].title);
    }
    const sum = (values: number[]) => values.reduce((total, value) => total + value, 0);
    // macOS takes a little, each agent a little more, the jobs the rest. With no job, the background takes it all.
    const floor = Math.min(cpu, 2.5 + pick() * 2);
    const claude = agents.map(() => 0.6 + pick() * 1.4);
    const fit = Math.min(1, (cpu - floor) / (sum(claude) || 1));
    const rest = cpu - floor - sum(claude) * fit;
    const jobWeights = jobs.map((_, k) => (k ? 0.3 : 0.7) + pick() * 0.2);
    const quiet = background[host];
    const quietTotal = jobs.length ? floor : floor + rest;
    const rounded = (list: LoadProcess[]) => list.map((process) => ({ ...process, cpu: Math.round(process.cpu) })).sort((a, b) => b.cpu - a.cpu);
    // The jobs and the agents first, as many as five; macOS only when there is little else. The rest is one row.
    const named = rounded([...agents.map((what, k) => ({ name: "claude", what, cpu: claude[k] * fit })), ...jobs.map((job, k) => ({ ...job, cpu: (rest * jobWeights[k]) / sum(jobWeights) }))]).slice(0, 5);
    const macos = rounded(quiet.map((job) => ({ ...job, cpu: (quietTotal * job.weight) / sum(quiet.map((one) => one.weight)) }))).filter((process) => process.cpu >= 1);
    const shown = [...named, ...macos.slice(0, Math.max(0, 3 - named.length))];
    const processes = baseProcesses[host] + agents.length * 14 + jobs.length * 6 + Math.round(jitter(`${host}.count.${Math.floor(time / MINUTE)}`) * 24);
    const others = Math.max(0, Math.round(cpu) - sum(shown.map((process) => process.cpu)));
    return { processes, agents: agents.length, top: [...shown, { name: "", what: `${processes - shown.length} other processes`, cpu: others }] };
}

/** The list under a point's values in the chart's tooltip. */
export function loadTip(history: LoadHistory, index: number, mac: Mac): KpiTipList | null {
    if (index < 0 || index >= history.what.length) return null;
    const what = history.what[index];
    if (!what) return { head: `${mac.name} was asleep`, rows: [] };
    const agents = what.agents ? `${what.agents} ${what.agents === 1 ? "agent" : "agents"}` : "no agent";
    return { head: `${what.processes} processes, ${agents}`, side: "Processor", rows: what.top.map((process) => ({ label: process.name, note: process.what, value: process.cpu ? `${process.cpu}%` : "<1%" })) };
}

// What runs on a Mac -----------------------------------------------------------------------------------------------------------

export type MacTerminal = { id: string; title: string; workspace: string; running: boolean };
/** The terminals open on a Mac, the ones with a command still going first. */
export function terminalsOn(host: HostId): MacTerminal[] {
    return workspaces
        .flatMap((workspace) => (projects[workspace.id]?.terminals ?? []).filter((terminal) => terminal.host === host).map((terminal) => ({ id: terminal.id, title: terminal.title, workspace: workspace.title, running: terminal.running === true })))
        .sort((a, b) => Number(b.running) - Number(a.running));
}
export const workspacesOn = (host: HostId) => workspaces.filter((workspace) => workspace.host === host);

// What the owner changes ----------------------------------------------------------------------------------------------------

type MachinesState = {
    /** The Mac shown in depth. */
    selected: HostId;
    /** Settings, "Run new workspaces on". */
    newOn: HostId;
    /** Keep awake while agents work. */
    awake: Record<HostId, boolean>;
    /** Its engine listens to the owner's other devices. */
    server: Record<HostId, boolean>;
    /** The permissions, the link, the tools and the settings are in place. The logins are read from the tools. */
    setUp: Record<HostId, boolean>;
    /** Entries of the allow list the owner removed. */
    removed: string[];
    /** The range of the load chart, and how many such ranges back it looks. */
    loadRange: LoadRange;
    loadBack: number;
};

/** What Settings holds, when the owner changed it there: the same browser store, read once. */
export function savedSetting(id: string): string | boolean | undefined {
    if (typeof window === "undefined") return undefined;
    try {
        const saved = JSON.parse(window.localStorage.getItem("testing-ui.v11.settings") ?? "{}") as { values?: Record<string, string | boolean> };
        return saved.values?.[id];
    } catch {
        return undefined;
    }
}
const isHost = (value: unknown): value is HostId => value === "home" || value === "work" || value === "this";

const savedNewOn = savedSetting("machines.newOn");
const savedAwake = savedSetting("machines.awake");
export const machinesStore = createStore<MachinesState>({
    selected: "home",
    newOn: isHost(savedNewOn) ? savedNewOn : "home",
    awake: { home: typeof savedAwake === "boolean" ? savedAwake : true, work: true, this: false },
    server: { home: true, work: true, this: false },
    setUp: { home: true, work: true, this: false },
    removed: [],
    loadRange: "day",
    loadBack: 0,
});

// "Set up this Mac" -------------------------------------------------------------------------------------------------------

export type SetupItem = { title: string; detail: string; ms: number; /** A tool to install when this line is reached. */ install?: CliTool };
export type SetupStep = {
    id: "permissions" | "link" | "tools" | "settings" | "logins";
    title: string;
    /** One word while it runs. */
    doing: string;
    items: SetupItem[];
    /** What it found, once done. */
    fact: string;
};

const count = (n: number, one: string, many = `${one}s`) => `${n} ${n === 1 ? one : many}`;
const listed = (words: string[]) => (words.length < 2 ? words.join("") : `${words.slice(0, -1).join(", ")} and ${words.at(-1)}`);

/** A Mac that already serves an organization needs what its own projects use. Any other Mac is compared with Home Mac, the server. */
const servesItsOwn = (host: HostId) => macById.get(host)?.serverFor != null;

/** What the setup of a Mac walks through. */
export function setupSteps(host: HostId, box: Toolbox): SetupStep[] {
    const mac = macById.get(host);
    const server = servesItsOwn(host);
    const gaps = server ? [] : gapsBetween("home", host, box);
    const needed = server ? cliTools.filter((tool) => tool.usedBy.some((repo) => reposOn(host).includes(repo))) : cliTools.filter((tool) => box[tool.id]?.home);
    const have = needed.filter((tool) => box[tool.id]?.[host]).length;
    const logins = needed.filter((tool) => tool.login && box[tool.id]?.[host]);
    const loggedIn = logins.filter((tool) => box[tool.id]?.[host]?.accounts?.length).length;
    return [
        {
            id: "permissions",
            title: "macOS permissions",
            doing: "Asking",
            items: ["The projects folder", "Background items", "The Keychain", "Notifications"].map((title, index) => ({ title, detail: "Granted", ms: 520 + index * 90 })),
            fact: "4 granted",
        },
        {
            id: "link",
            title: host === "this" ? "Tailscale and iCloud" : "The link",
            doing: "Checking",
            items: [
                { title: "Tailscale", detail: mac?.latency ? `Connected, ${mac.latency}` : "Connected, key good for 142 days", ms: 620 },
                { title: "iCloud Desktop and Documents", detail: "Off", ms: 380 },
            ],
            fact: mac?.latency ?? "Connected",
        },
        {
            id: "tools",
            title: "Tools",
            doing: gaps.length ? "Installing" : "Checking",
            items: gaps.length ? gaps.map((gap, index) => ({ title: gap.tool.command, detail: gap.tool.latest, ms: 900 + ((index * 37) % 5) * 130, install: gap.tool })) : [{ title: server ? "What its projects use" : "Compared with Home Mac", detail: "Nothing is missing", ms: 700 }],
            fact: gaps.length ? `${count(gaps.length, "tool")} missing` : `${have} of ${needed.length} installed`,
        },
        {
            id: "settings",
            title: "Settings with no secret",
            doing: "Copying",
            items: ["Agent settings", "Skills and plugins", "The MCP list", "Git settings"].map((title) => ({ title, detail: host === "home" ? "The source" : "Copied", ms: 300 })),
            fact: host === "home" ? "The source" : "Same as Home Mac",
        },
        {
            id: "logins",
            title: "Logins",
            doing: "Checking",
            items: logins.map((tool) => ({ title: tool.command, detail: box[tool.id]?.[host]?.accounts?.length ? `Logged in as ${box[tool.id]?.[host]?.accounts?.join(", ")}` : "Not logged in", ms: 260 })),
            fact: `${loggedIn} of ${logins.length} logged in`,
        },
    ];
}

/** The logins a Mac still needs: for its own projects, or for everything Home Mac is logged in to. */
export const loginsToDo = (host: HostId, box: Toolbox) => loginsMissing(host, box, !servesItsOwn(host));

/** Ready as a server: yes, or what is missing, in the owner's words. */
export function readiness(host: HostId, box: Toolbox, state: Pick<MachinesState, "setUp">): { ready: boolean; text: string } {
    const logins = loginsToDo(host, box);
    if (!state.setUp[host]) {
        const gaps = gapsBetween("home", host, box).length;
        return { ready: false, text: gaps ? `Not yet: ${count(gaps, "tool")} and the permissions are missing` : "Not yet: the permissions are missing" };
    }
    if (logins.length) return { ready: false, text: `Not yet: ${listed(logins.map((tool) => tool.command))} ${logins.length === 1 ? "is" : "are"} not logged in` };
    return { ready: true, text: "Yes" };
}
