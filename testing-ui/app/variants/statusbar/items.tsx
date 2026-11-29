"use client";

// The content of the status bar: one list of items, the same for all twenty looks. A look only draws them.
// Every value comes from the shared state (useIde) or the settings, so the bar follows the app:
// pick another workspace and the branch, the Mac and the checks follow; allow the dev server in the chat and a server appears.

import type { LucideIcon } from "lucide-react";
import { Bell, Braces, CircleAlert, Clock, Coins, CornerDownLeft, FileDiff, Gauge, GitBranch, Indent, ListChecks, Loader, Milestone, MonitorSmartphone, RefreshCw, Server, Sparkles, SquareTerminal, TextCursor, Feather, ArrowDownToLine, BrainCircuit } from "lucide-react";
import { hosts, models, organizations, statusGroups, workspaces, type HostId } from "../../shared/data";
import { useIde } from "../../shared/ide-state";
import { baseName } from "../../shared/parts";
import { say } from "../../data-area/kit";
import { claudeAccounts, machines } from "../v11-settings";
import { openSettings, useSettings } from "../v11-palette";
import { catalog, itemKey, type GroupId, type ItemId } from "./catalog";

export type Tone = "plain" | "ok" | "warn" | "error" | "busy" | "accent";

export type MenuRow = { id: string; text: string; detail?: string; tone?: Tone; selected?: boolean; run?: () => void };

export type StatusItem = {
    id: ItemId;
    group: GroupId;
    /** The name of the item, as Settings lists it: "Checks", "5-hour window". */
    name: string;
    /** One word for the same: "Checks", "5 hours". */
    short: string;
    icon: LucideIcon;
    /** The value, short enough to stand alone: "3 of 5", "21%", "Home Mac". */
    text: string;
    /** What the value is about, for looks with room for it: "1 running", "5-hour window". */
    detail?: string;
    tone: Tone;
    /** A share from 0 to 100, for looks that draw bars or rings. */
    meter?: number;
    /** Lines added and removed, for looks that color them. */
    diff?: [number, number];
    /** The full sentence, for the tooltip and screen readers. */
    title: string;
    /** A click opens these rows above the item. */
    menu?: { title: string; rows: MenuRow[]; footer?: { text: string; run: () => void } };
    /** Or a click does this. */
    run?: () => void;
};

export type Opener = (item: StatusItem, anchor: HTMLElement) => void;

/** What every look receives: the items of each side, and how to open one. */
export type BarProps = { left: StatusItem[]; right: StatusItem[]; open: Opener; openId: string | null; /** An agent works somewhere, whether the Working item is on or not. */ busy: boolean };

export const toneColor: Record<Tone, string> = {
    plain: "var(--theme-soft, #A9A8A4)",
    ok: "#7BC58F",
    warn: "#F2A65A",
    error: "#E5857B",
    busy: "#8FB8E8",
    accent: "var(--theme-accent, #F2A65A)",
};

/** The dock: lets an item bring a panel forward. */
export type BarActions = { focus: (panelId: string) => void };

const languages: Record<string, string> = { ts: "TypeScript", tsx: "TypeScript JSX", js: "JavaScript", json: "JSON", md: "Markdown", swift: "Swift", sql: "SQL", rs: "Rust", py: "Python", css: "CSS", toml: "TOML", yml: "YAML", yaml: "YAML" };

const hostIcon: LucideIcon = MonitorSmartphone;

/** Every item of the catalog, whether on or off. The bar shows the ones that are on; Settings shows them all. */
export function useAllItems(actions: BarActions): StatusItem[] {
    const ide = useIde();
    const { get } = useSettings();
    const { workspace, chat, model, effort, setModel, checks, changes, terminals, activeFile, flash, approval, agentOf, selectWorkspace } = ide;
    const host = hosts[workspace.host];
    const machine = machines.find((item) => item.id === workspace.host);
    const account = claudeAccounts.find((item) => item.name === organizations.find((org) => org.id === workspace.org)?.account) ?? claudeAccounts[0];

    const passed = checks.filter((check) => check.state === "passed").length;
    const failed = checks.filter((check) => check.state === "failed");
    const running = checks.filter((check) => check.state === "running");
    const counted = checks.filter((check) => check.state !== "skipped").length;
    const added = changes.reduce((sum, change) => sum + change.added, 0);
    const removed = changes.reduce((sum, change) => sum + change.removed, 0);
    const busyTerms = terminals.filter((terminal) => terminal.running);

    const waiting = workspaces.filter((item) => agentOf(item.id) === "needs-you");
    const working = workspaces.filter((item) => agentOf(item.id) === "working");
    const go = (id: string) => () => selectWorkspace(id);

    // TODO 41: what runs in the workspace, whoever started it. Allowing the dev server in the chat starts a second copy of web.
    const started = approval === "allowed" || approval === "always";
    const servers: { name: string; port?: number; who: string; age: string; extra?: string; tone: Tone }[] = [
        { name: "web", port: 41020, who: "You", age: "12 min", tone: "ok" },
        ...(started ? [{ name: "web", port: 3000, who: "Claude", age: "just now", tone: "ok" as Tone }] : []),
        { name: "Chrome", who: "Claude", age: "40 min", extra: "2 pages, 410 MB", tone: "busy" },
    ];
    const twice = servers.filter((server) => server.name === "web").length > 1;

    // ponytail: the editor does not report its caret, so the line is the last one asked for, else the line the chat talks about.
    const line = flash && flash.path === activeFile ? flash.line : 15;
    const ext = activeFile?.split(".").pop() ?? "";
    const tab = String(get("editor.tabSize"));
    const used = Math.min(188, 22 + chat.messages.length * 9);
    const stageNext = workspace.agent === "needs-you" || approval === "pending" ? "next: answer the agent" : workspace.pr ? "next: review the PR" : "next: open a PR";

    const all: Record<ItemId, Omit<StatusItem, "id" | "group" | "name" | "short">> = {
        host: {
            icon: hostIcon,
            text: host.name,
            detail: machine?.latency ?? "this computer",
            tone: "ok",
            title: `Runs on ${host.name}${machine?.latency ? `, over Tailscale, ${machine.latency}` : ""}`,
            menu: {
                title: "Macs",
                rows: machines.map((item) => ({
                    id: item.id,
                    text: hosts[item.id as HostId].name,
                    detail: item.status === "this" ? `${item.model}, this computer` : `${item.model}, ${item.latency}`,
                    tone: "ok" as Tone,
                    selected: item.id === workspace.host,
                })),
                footer: { text: "Open Machines settings", run: () => openSettings("machines") },
            },
        },
        branch: {
            icon: GitBranch,
            text: workspace.branch,
            detail: "2 to push",
            tone: "plain",
            title: `On ${workspace.branch}, 2 commits not pushed yet`,
            run: () => actions.focus("changes"),
        },
        changes: {
            icon: FileDiff,
            text: `+${added} −${removed}`,
            detail: `${changes.length} ${changes.length === 1 ? "file" : "files"}`,
            tone: "plain",
            diff: [added, removed],
            title: `${added} lines added and ${removed} removed, in ${changes.length} files`,
            run: () => actions.focus("changes"),
        },
        checks: {
            icon: ListChecks,
            text: `${passed} of ${counted}`,
            detail: failed.length ? `${failed.length} failed` : running.length ? `${running[0].name}, ${running[0].duration}` : "all passed",
            tone: failed.length ? "error" : running.length ? "busy" : "ok",
            meter: counted ? Math.round((passed / counted) * 100) : 100,
            title: `Checks: ${passed} of ${counted} passed${running.length ? `, ${running.map((check) => check.name).join(" and ")} running` : ""}${failed.length ? `, ${failed.length} failed` : ""}`,
            run: () => actions.focus("checks"),
        },
        stage: {
            icon: Milestone,
            text: statusGroups.find((group) => group.id === workspace.status)?.label ?? "In progress",
            detail: stageNext,
            tone: "plain",
            title: `${statusGroups.find((group) => group.id === workspace.status)?.label}, ${stageNext}`,
        },
        servers: {
            icon: Server,
            text: `${servers.length} running`,
            detail: twice ? "web runs twice" : servers.map((server) => (server.port ? `:${server.port}` : server.name)).join(", "),
            tone: twice ? "warn" : "ok",
            title: twice ? "Two copies of web run: yours on :41020 and Claude's on :3000" : `${servers.length} servers and browsers run in this workspace`,
            menu: {
                title: "Running in this workspace",
                rows: [
                    ...servers.map((server, index) => ({
                        id: `server-${index}`,
                        text: server.port ? `${server.name}  :${server.port}` : server.name,
                        detail: `${server.who}, ${server.age}${server.extra ? `, ${server.extra}` : ""}`,
                        tone: server.tone,
                        run: () => say(server.port ? `Opened http://localhost:${server.port}` : "Chrome has no window: it is a browser of the agent"),
                    })),
                    ...(twice ? [{ id: "twice", text: "Two copies of web run", detail: "Keep yours, and stop Claude's", tone: "warn" as Tone, run: () => say("Stopped Claude's web on :3000. Claude now uses yours on :41020") }] : []),
                ],
                footer: { text: "Stop all", run: () => say("Stopped everything that ran in this workspace") },
            },
        },
        terminals: {
            icon: SquareTerminal,
            text: `${terminals.length} ${terminals.length === 1 ? "terminal" : "terminals"}`,
            detail: busyTerms.length ? `${busyTerms[0].title} running` : "all idle",
            tone: busyTerms.length ? "busy" : "plain",
            title: `${terminals.length} terminals${busyTerms.length ? `, ${busyTerms.map((terminal) => terminal.title).join(", ")} running a command` : ""}`,
            run: () => actions.focus(`term:${terminals[0]?.id}`),
        },
        needsYou: {
            icon: CircleAlert,
            text: waiting.length ? `${waiting.length} ${waiting.length === 1 ? "needs" : "need"} you` : "No one waits",
            detail: waiting.length ? waiting[0].title : undefined,
            tone: waiting.length ? "warn" : "plain",
            title: waiting.length ? `Waiting for you: ${waiting.map((item) => item.title).join(", ")}` : "No agent waits for you",
            menu: {
                title: "Waiting for you",
                rows: waiting.length ? waiting.map((item) => ({ id: item.id, text: item.title, detail: `${hosts[item.host].name}, ${item.updated}`, tone: "warn" as Tone, selected: item.id === workspace.id, run: go(item.id) })) : [{ id: "none", text: "No agent waits for you" }],
            },
        },
        working: {
            icon: Loader,
            text: `${working.length} working`,
            detail: working[0]?.title,
            tone: working.length ? "busy" : "plain",
            title: working.length ? `Working: ${working.map((item) => item.title).join(", ")}` : "No agent works now",
            menu: {
                title: "At work",
                rows: working.length ? working.map((item) => ({ id: item.id, text: item.title, detail: hosts[item.host].name, tone: "busy" as Tone, selected: item.id === workspace.id, run: go(item.id) })) : [{ id: "none", text: "No agent works now" }],
            },
        },
        retry: {
            icon: RefreshCw,
            text: "Retrying 3 of 10",
            detail: "Anthropic is overloaded",
            tone: "warn",
            title: "Conductor IDE rebuild retries: Anthropic is overloaded. Next try in 8 seconds",
            run: go("ide-rebuild"),
        },
        cursor: {
            icon: TextCursor,
            text: activeFile ? `Ln ${line}, Col 22` : "",
            detail: activeFile ? baseName(activeFile) : undefined,
            tone: "plain",
            title: activeFile ? `Line ${line}, column 22 of ${baseName(activeFile)}. Click to go to a line` : "",
            run: () => window.dispatchEvent(new KeyboardEvent("keydown", { code: "KeyG", key: "g", ctrlKey: true, bubbles: true })),
        },
        indent: {
            icon: Indent,
            text: `Spaces: ${tab}`,
            tone: "plain",
            title: `Indented with ${tab} spaces. Click to change`,
            run: () => openSettings("editor", "editor.tabSize"),
        },
        encoding: {
            icon: CornerDownLeft,
            text: "UTF-8",
            detail: "LF",
            tone: "plain",
            title: "UTF-8, lines end with LF",
        },
        language: {
            icon: Braces,
            text: activeFile ? (languages[ext] ?? "Plain text") : "",
            tone: "plain",
            title: activeFile ? `${languages[ext] ?? "Plain text"}` : "",
        },
        model: {
            icon: Sparkles,
            text: model.name,
            detail: effort,
            tone: "plain",
            title: `${model.name} with ${effort.toLowerCase()} effort, for the chat in front. Click to change`,
            menu: {
                title: "Model of this chat",
                rows: models.map((item) => ({ id: item.id, text: item.name, detail: item.agent, selected: item.id === model.id, run: () => setModel(item.id) })),
                footer: { text: "Open Chat settings", run: () => openSettings("chat", "chat.model") },
            },
        },
        context: {
            icon: BrainCircuit,
            text: `${Math.round((used / 200) * 100)}%`,
            detail: `${used}k of 200k`,
            tone: used > 160 ? "warn" : "plain",
            meter: Math.round((used / 200) * 100),
            title: `The context of this chat holds ${used}k of 200k tokens`,
        },
        usage: {
            icon: Gauge,
            text: `${account.fiveHour}%`,
            detail: "5-hour window",
            tone: account.fiveHour >= 90 ? "error" : account.fiveHour >= 75 ? "warn" : "plain",
            meter: account.fiveHour,
            title: `${account.name}: ${account.fiveHour}% of the 5-hour window, ${account.week}% of the week. ${account.fiveHourReset}`,
            menu: {
                title: account.name,
                rows: [
                    { id: "five", text: `5-hour window  ${account.fiveHour}%`, detail: account.fiveHourReset },
                    { id: "week", text: `This week  ${account.week}%`, detail: account.weekReset },
                    { id: "fable", text: `Fable this week  ${account.fable}%`, detail: "Counts toward the week too" },
                ],
                footer: { text: "Open Usage", run: () => openSettings("usage") },
            },
        },
        fable: {
            icon: Feather,
            text: `${account.fable}%`,
            detail: "Fable this week",
            tone: "plain",
            meter: account.fable,
            title: `${account.name}: ${account.fable}% of the weekly Fable limit`,
            run: () => openSettings("usage"),
        },
        reset: {
            icon: Clock,
            text: account.fiveHourReset.replace("Resets at ", ""),
            detail: "next reset",
            tone: "plain",
            title: `The 5-hour window of ${account.name} starts again at ${account.fiveHourReset.replace("Resets at ", "")}`,
        },
        cost: {
            icon: Coins,
            text: "$263",
            detail: "this week",
            tone: "plain",
            title: "This workspace used $263 this week, at API prices",
            run: () => openSettings("usage"),
        },
        update: {
            icon: ArrowDownToLine,
            text: "Restart to update",
            detail: "0.5.1",
            tone: "accent",
            title: "Bastion 0.5.1 is ready. Restart now, or when no agent works",
            menu: {
                title: "Bastion 0.5.1 is ready",
                rows: [
                    { id: "now", text: "Restart now", detail: "Chats on Home Mac go on", run: () => say("Bastion restarts now") },
                    { id: "idle", text: "Restart when idle", detail: "When no agent works on this Mac", run: () => say("Bastion restarts when no agent works") },
                ],
            },
        },
        notifications: {
            icon: Bell,
            text: "3",
            detail: "new",
            tone: "accent",
            title: "3 notifications",
            menu: {
                title: "Notifications",
                rows: [
                    { id: "n1", text: "Tie-break rule needs you", detail: "Run a command on Home Mac, 2:21 PM", tone: "warn", run: go("tie-break") },
                    { id: "n2", text: "Group image sizes finished", detail: "Worked for 6 min, 1:48 PM", tone: "ok", run: go("group-image") },
                    { id: "n3", text: "Scaleway auto scaling stopped", detail: "The turn failed after 10 tries, 1:12 PM", tone: "error", run: go("scaleway") },
                ],
            },
        },
    };

    return catalog.map((entry) => ({ id: entry.id, group: entry.group, name: entry.name, short: entry.short, ...all[entry.id] }));
}

/** The items the owner left on, without the ones that have nothing to say now (the cursor with no file in front). */
export function useStatusItems(actions: BarActions): { left: StatusItem[]; right: StatusItem[]; all: StatusItem[] } {
    const { get } = useSettings();
    const all = useAllItems(actions);
    const shown = all.filter((item) => get(itemKey(item.id)) === true && item.text !== "");
    const side = (id: ItemId) => catalog.find((entry) => entry.id === id)?.side;
    return { left: shown.filter((item) => side(item.id) === "left"), right: shown.filter((item) => side(item.id) === "right"), all };
}

// Parts every look may use --------------------------------------------------------------------------------------

/** The clickable item. A look gives it its own class and style. */
export function Hit({ item, open, className = "", style, children, active }: { item: StatusItem; open: Opener; className?: string; style?: React.CSSProperties; children: React.ReactNode; active?: boolean }) {
    return (
        <button
            type="button"
            title={item.title}
            aria-label={item.title}
            aria-haspopup={item.menu ? "menu" : undefined}
            aria-expanded={item.menu ? active : undefined}
            data-status-item={item.id}
            data-active={active ? "" : undefined}
            onClick={(event) => open(item, event.currentTarget)}
            className={`flex shrink-0 items-center whitespace-nowrap outline-none focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-[var(--focus,rgba(237,236,234,0.6))] ${className}`}
            style={style}
        >
            {children}
        </button>
    );
}

/** +26 −2, in the colors of a diff. */
export function DiffText({ diff, quiet = false }: { diff: [number, number]; quiet?: boolean }) {
    return (
        <span className="tabular-nums">
            <span style={{ color: quiet ? undefined : toneColor.ok }}>+{diff[0]}</span> <span style={{ color: quiet ? undefined : toneColor.error }}>−{diff[1]}</span>
        </span>
    );
}

/** The text of an item: a diff in its colors, anything else as it is. */
export function Value({ item, quiet = false }: { item: StatusItem; quiet?: boolean }) {
    return item.diff ? <DiffText diff={item.diff} quiet={quiet} /> : <span className="tabular-nums">{item.text}</span>;
}

/** A share as a short bar. */
export function MeterBar({ value, color, width = 36, height = 4, track = "color-mix(in srgb, var(--theme-text, #EDECEA) 12%, transparent)" }: { value: number; color: string; width?: number; height?: number; track?: string }) {
    return (
        <span className="relative inline-block shrink-0 overflow-hidden rounded-full" style={{ width, height, background: track }}>
            <span className="absolute inset-y-0 left-0 rounded-full" style={{ width: `${Math.max(4, Math.min(100, value))}%`, background: color }} />
        </span>
    );
}

/** A share as a small ring. */
export function Ring({ value, color, size = 13, width = 2, track = "color-mix(in srgb, var(--theme-text, #EDECEA) 14%, transparent)" }: { value: number; color: string; size?: number; width?: number; track?: string }) {
    const r = (size - width) / 2;
    const length = 2 * Math.PI * r;
    return (
        <svg width={size} height={size} viewBox={`0 0 ${size} ${size}`} className="shrink-0 -rotate-90" aria-hidden>
            <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke={track} strokeWidth={width} />
            <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke={color} strokeWidth={width} strokeLinecap="round" strokeDasharray={`${(Math.max(2, value) / 100) * length} ${length}`} />
        </svg>
    );
}

/** A status dot, for the items whose tone is a state. */
export function Dot({ tone, size = 6 }: { tone: Tone; size?: number }) {
    return <span className="shrink-0 rounded-full" style={{ width: size, height: size, background: toneColor[tone] }} />;
}

/** Whether the tone of an item says something (a state), or the item is only information. */
export const speaks = (item: StatusItem) => item.tone !== "plain";

/** The number an item carries, for looks with no room for words: a count, a share, a time. Null when it has none. */
export function figure(item: StatusItem): string | null {
    if (item.diff) return null;
    if (item.id === "checks") return item.text.replace(" of ", "/");
    if (item.meter !== undefined) return item.text;
    if (item.id === "reset" || item.id === "cost" || item.id === "notifications") return item.text;
    if (item.id === "cursor") return item.text.replace("Ln ", "").replace(", Col ", ":");
    if (item.id === "update") return item.detail ?? null;
    const count = /^\d+/.exec(item.text);
    return count ? count[0] : null;
}

// Where a side gives way, it fades over 24 px instead of ending on a hard edge. Each side keeps 24 px of room for it.
const fadeOut = "linear-gradient(to right, #000 calc(100% - 24px), transparent)";
const fadeIn = "linear-gradient(to left, #000 calc(100% - 24px), transparent)";

/**
 * The two sides of a bar, from the left edge and to the right edge. When the window is too narrow for every item,
 * both sides give way in proportion to their length, from the middle: the Mac at the left edge and the notifications
 * at the right edge always stay. Each side fades where it is cut.
 * ponytail: no priorities as VS Code has; turn items off (right-click the bar) when a narrow window cuts too much.
 */
export function Spread({ left, right, className = "items-center" }: { left: React.ReactNode; right: React.ReactNode; className?: string }) {
    return (
        <>
            <div className={`flex min-w-0 shrink overflow-hidden pr-6 ${className}`} style={{ maskImage: fadeOut, WebkitMaskImage: fadeOut }}>
                {left}
            </div>
            <span className="min-w-0 flex-1" />
            <div className={`flex min-w-0 shrink justify-end overflow-hidden pl-6 ${className}`} style={{ maskImage: fadeIn, WebkitMaskImage: fadeIn }}>
                {right}
            </div>
        </>
    );
}
