"use client";

// The Machines page's own world: what each Mac is, how loaded it is, what "Set up this Mac" checks (TODO.md section 3).
// The Macs themselves, their workspaces and the allow list come from ../data, their terminals from app/shared/projects.
// The load is made from the Mac's name and the time, so it is the same on every load and it moves while the page is open.
// What the owner changes here (keep awake, the Mac of new workspaces, a setup) is kept outside React. A reload starts again.

import { projects } from "../../shared/projects";
import { MINUTE, NOW, fmt, hosts, machines, seeded, workspaces, type HostId } from "../data";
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
/** The last hour in steps of five minutes, oldest first: the processor and the memory, both in percent. */
export function loadHistory(host: HostId): { labels: string[]; cpu: number[]; memory: number[] } {
    const mac = macById.get(host);
    const times = Array.from({ length: 13 }, (_, index) => NOW - (12 - index) * 5 * MINUTE);
    return {
        labels: times.map(fmt.clock),
        cpu: times.map((time) => cpuOf(host, time)),
        memory: times.map((time) => Math.round((memoryOf(host, time) / (mac?.memory ?? 1)) * 100)),
    };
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
    const loggedIn = logins.filter((tool) => box[tool.id]?.[host]?.login).length;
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
            items: logins.map((tool) => ({ title: tool.command, detail: box[tool.id]?.[host]?.login ? `Logged in as ${tool.login?.who}` : "Not logged in", ms: 260 })),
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
