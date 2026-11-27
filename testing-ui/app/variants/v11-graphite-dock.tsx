"use client";

import { Fragment, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowLeft, ArrowUp, Braces, Check, ChevronDown, ChevronRight, CircleMinus, Database, FileCode, FileDiff, FileText, FolderTree, GitBranch, GitPullRequest, House, LayoutDashboard, ListChecks, PanelLeft, Mic, Paperclip, Plus, RotateCcw, Search, Settings, X } from "lucide-react";
import { DockviewReact, themeAbyssSpaced, type DockviewApi, type DockviewReadyEvent, type DockviewTheme, type IDockviewHeaderActionsProps, type IDockviewPanelHeaderProps, type IDockviewPanelProps, type IWatermarkPanelProps } from "dockview-react";
import "dockview-react/dist/styles/dockview.css";
import {
    activeWorkspaceId,
    agentStateLabels,
    efforts,
    hosts,
    models,
    type AgentState,
    type Change,
    type Chat,
    type ChatBlock,
    type DiffLine,
    type ChatMessage,
    type TermLine,
    type Terminal,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import { useIde } from "../shared/ide-state";
import { CodeLine, CodeView, MatchText, RichText, baseName, dirName, useDismiss, useRowWindow, useSearchInputFocus, widest, type CodeChrome } from "../shared/parts";
import { LookRoot, PaletteLayer, openPalette, openSettings, useLook } from "./v11-palette";
import { ProjectSettingsPanel } from "./v11-project-settings";
import { useThemeLook } from "./theme-explorer";
import { connections } from "../data-area/data";
import { AgentTagChip, DataNavProvider, Toast, clearAgentTags, removeAgentTag, useAgentTags } from "../data-area/kit";
import { dataPageById } from "../data-area/registry";
import { DataPageView, setActiveDataPage } from "../data-area/shell";
import { DashboardView, setDashboardPage, type DashboardPageId } from "../dashboard";
import { SidebarPanel } from "./v11-sidebar";
import { setHomeMode, useHomeMode } from "./v11-home-mode";
import { useLayout } from "../notion-layout/store";
import { NotionChatPanel } from "../notion-layout/chat";
import { NotionChangesPanel, NotionFilePanel } from "../notion-layout/code";
import { NotionChecksPanel, NotionFilesPanel, NotionSearchPanel, NotionTerminalPanel } from "../notion-layout/tools";
import { Avatar } from "@/components/ui/avatar";
import { StatusBar } from "./statusbar";
import { EnvModeSwitch, EnvView, useEnvMode } from "./v11-env";
import { isEnvFile } from "../shared/env-file";

// Graphite, with every panel a tab that can be dragged anywhere, as in VS Code.
// Workspaces, each chat, each open file, Changes, Files, Checks, Search and each terminal are all tabs.
// Drag a tab onto another row of tabs to join it. Drag it onto a panel to share it: the middle joins,
// an edge splits the panel in two on that side. Every tab can be closed, and the "+" of any group
// lists every tool, open or closed, and the chats and terminals that were closed. The layout is kept across reloads.
// The docking itself is the library Dockview; this file gives it the Graphite look and feeds it our panels.

const p = {
    window: "var(--theme-window, #161615)",
    sheet: "var(--theme-sheet, #1E1E1D)",
    // The layers of the theme (surfacesOf): the frame around the work, the work, and what lifts off it.
    frame: "var(--theme-frame, #1A1A19)",
    work: "var(--theme-work, #1E1E1D)",
    card: "var(--theme-depth-card, none)",
    raised: "var(--theme-raised, #272726)",
    menu: "var(--theme-menu, #2A2A29)",
    line: "var(--theme-line, rgba(255,255,255,0.07))",
    tint: "var(--theme-tint, rgba(255,255,255,0.045))",
    press: "var(--theme-press, rgba(255,255,255,0.075))",
    text: "var(--theme-text, #EDECEA)",
    soft: "var(--theme-soft, #A9A8A4)",
    mute: "var(--theme-mute, #908F89)",
    faint: "var(--theme-faint, #63625E)",
    ink: "var(--theme-ink, #1A1A19)",
    apricot: "#F2A65A",
    green: "#7BC58F",
    red: "#E5857B",
};

// Hover and focus tones go through CSS variables, so Tailwind classes can read the palette.
const cssVars = {
    "--tint": p.tint,
    "--press": p.press,
    "--text": p.text,
    "--soft": p.soft,
    "--mute": p.mute,
    "--faint": p.faint,
    "--focus": "rgba(237,236,234,0.6)",
    "--sb-thumb": "rgba(255,255,255,0.1)",
    "--selection": "rgba(237,236,234,0.2)",
} as React.CSSProperties;

// The code font is a setting (Editor: Code font), so it is a variable that the root sets.
const mono = "font-[family-name:var(--code-font)]";
const stroke = 1.6;
const ease: [number, number, number, number] = [0.2, 0, 0, 1];
const fadeTop = "linear-gradient(to bottom, transparent, #000 16px)";
// Chat text and the message box share one column. It uses the width of its panel, up to a line that still reads well.
const column = "mx-auto w-full max-w-[1080px] px-7";

const codeChrome: CodeChrome = {
    gutter: p.faint,
    gutterActive: p.soft,
    activeLine: "rgba(255,255,255,0.035)",
    flash: "rgba(237,236,234,0.16)",
    link: p.text,
    hoverBg: p.menu,
    hoverBorder: p.line,
    hoverFg: p.text,
};

// The docking library in Graphite's clothes ---------------------------------------------------

// Each workspace keeps its own arrangement of tabs, as it was left.
const LAYOUT_KEY = "testing-ui.v11.layout";
type Layout = ReturnType<DockviewApi["toJSON"]>;

/** Tabs whose title changed since a layout was saved: the old title is replaced as the layout is read. */
// The Dashboard tab was called Home for a day, before Home became the whole window (v11-home-mode.ts).
const renamed: Record<string, [string, string]> = { workspaces: ["Workspaces", "Sidebar"], dashboard: ["Home", "Dashboard"] };

// A fixed theme keeps layouts of its own, without the Sidebar in the dock: the arrangement of the other themes waits for them.
const layoutId = ({ fixed, workspaceId }: { fixed: boolean; workspaceId: string }) => (fixed ? `fixed.${workspaceId}` : workspaceId);

function readLayout(workspaceId: string): Layout | null {
    // The key without a workspace is from before workspaces had their own layout; it was the first workspace's.
    const raw = localStorage.getItem(`${LAYOUT_KEY}.${workspaceId}`) ?? (workspaceId === activeWorkspaceId ? localStorage.getItem(LAYOUT_KEY) : null);
    try {
        const layout = raw ? (JSON.parse(raw) as Layout) : null;
        for (const [id, [before, after]] of Object.entries(renamed)) {
            const panel = layout?.panels[id];
            if (panel && panel.title === before) panel.title = after;
        }
        return layout;
    } catch {
        return null;
    }
}

function writeLayout(workspaceId: string, dock: DockviewApi) {
    localStorage.setItem(`${LAYOUT_KEY}.${workspaceId}`, JSON.stringify(dock.toJSON()));
}

// The theme decides how panels meet: apart by its gap, or flush with one line between them (.dv-lines).
const dockTheme = (split: "gap" | "line", gap: number): DockviewTheme => ({
    ...themeAbyssSpaced,
    name: "graphite",
    className: `dockview-theme-abyss-spaced dv-graphite${split === "line" ? " dv-lines" : ""}`,
    gap: split === "line" ? 0 : gap,
    dndOverlayBorder: "1px solid rgba(237,236,234,0.22)",
});

const dockCss = `
.dockview-theme-abyss-spaced.dv-graphite {
    --dv-group-view-background-color: ${p.window};
    --dv-tabs-and-actions-container-background-color: ${p.frame};
    --dv-activegroup-visiblepanel-tab-background-color: var(--theme-tab-active, ${p.press});
    --dv-inactivegroup-visiblepanel-tab-background-color: var(--theme-tab-active, ${p.press});
    --dv-activegroup-hiddenpanel-tab-background-color: transparent;
    --dv-inactivegroup-hiddenpanel-tab-background-color: transparent;
    --dv-activegroup-visiblepanel-tab-color: ${p.text};
    --dv-inactivegroup-visiblepanel-tab-color: ${p.text};
    --dv-activegroup-hiddenpanel-tab-color: ${p.soft};
    --dv-inactivegroup-hiddenpanel-tab-color: ${p.soft};
    --dv-tab-divider-color: transparent;
    --dv-separator-border: transparent;
    --dv-active-sash-color: rgba(237,236,234,0.3);
    --dv-drag-over-background-color: rgba(237,236,234,0.07);
    --dv-icon-hover-background-color: ${p.tint};
    --dv-spacing-padding: 0px;
    --dv-border-radius: var(--theme-panel-radius, 14px);
    --dv-tab-border-radius: var(--theme-tab-radius, 8px);
    --dv-tab-font-size: 13px;
    --dv-tabs-and-actions-container-font-size: 13px;
    --dv-tabs-and-actions-container-height: var(--theme-tab-bar, 44px);
    /* A floating tab keeps at least 24 px of height in a short bar: its margin gives way first. */
    --dv-tab-margin-block: min(var(--theme-tab-margin-block, 8px), calc((var(--theme-tab-bar, 44px) - 25px) / 2));
    --dv-tab-margin-inline: var(--theme-tab-margin-inline, 1px);
    --dv-floating-group-border: none;
    padding: 0;
    background: transparent;
}
.dv-graphite .dv-groupview { box-shadow: inset 0 0 0 1px rgba(255,255,255,0.045); overflow: hidden; --surface: ${p.frame}; }
/* The panel in front of a group sets its layer: the work (chats, files, pages) is lit, the tools around it sit back in the frame. */
.dv-graphite .dv-groupview:has(> .dv-content-container [data-surface="work"]) { --surface: ${p.work}; }
.dv-graphite .dv-groupview > .dv-content-container { background-color: var(--surface); }
.dv-graphite .dv-tab.dv-active-tab { box-shadow: var(--theme-tab-shadow, none); }
.dv-graphite .dv-tab { padding: 0; transition: background-color 150ms, color 150ms; }
.dv-graphite .dv-tab.dv-inactive-tab:hover { background-color: ${p.tint}; color: ${p.text}; }
.dv-graphite .dv-tab:focus-visible::after, .dv-graphite .dv-tab:has(:focus-visible)::after { outline: none !important; }
.dv-graphite .dv-tab .dock-close { display: flex; opacity: 0; }
.dv-graphite .dv-tab.dv-active-tab .dock-close, .dv-graphite .dv-tab:hover .dock-close, .dv-graphite .dock-close:focus-visible { opacity: 1; }
.dv-graphite .dv-drop-target-selection { border-radius: 12px; }
.dv-graphite .dv-content-container { color: ${p.text}; }
/* A full line under the tabs. The tabs stop one pixel short of it, so the tab in front sits on it instead of covering it. */
.dv-graphite .dv-tabs-and-actions-container { box-shadow: inset 0 -1px var(--theme-tab-line, ${p.line}); }
.dv-graphite .dv-tabs-container:not(.dv-tabs-container-vertical) .dv-tab { height: calc(var(--dv-tabs-and-actions-container-height) - 1px - 2 * var(--dv-tab-margin-block)); }
.dockview-theme-abyss-spaced.dv-graphite.dv-lines { --dv-separator-border: ${p.line}; --dv-border-radius: 0px; --dv-sash-border-radius: 0px; }
.dv-graphite.dv-lines .dv-groupview { box-shadow: none; }
.dv-graphite.dv-lines .dv-drop-target-selection { border-radius: 0; }
`;

type Kind = "workspaces" | "chat" | "file" | "changes" | "files" | "checks" | "search" | "settings" | "terminal" | "data" | "dashboard";
type PanelParams = { kind: Kind; id?: string };

// ponytail: one module-level note of which group asked for a new chat. A field in the shared state if two docks ever live at once.
let newChatGroup: string | null = null;

type PanelDef = { id: string; component: Kind; title: string; params: PanelParams };

/** Every panel that can exist, apart from files. A panel with no tab is a closed one, and the "+" menu offers it. */
function allPanels(chats: Chat[], terminals: Terminal[]): PanelDef[] {
    const fixed = (id: "workspaces" | "changes" | "files" | "checks" | "search" | "settings", title: string): PanelDef => ({ id, component: id, title, params: { kind: id } });
    return [
        fixed("workspaces", "Sidebar"),
        ...chats.map((chat): PanelDef => ({ id: `chat:${chat.id}`, component: "chat", title: chat.title, params: { kind: "chat", id: chat.id } })),
        fixed("changes", "Changes"),
        fixed("files", "Files"),
        fixed("checks", "Checks"),
        fixed("search", "Search"),
        fixed("settings", "Settings"),
        ...terminals.map((terminal): PanelDef => ({ id: `term:${terminal.id}`, component: "terminal", title: terminal.title, params: { kind: "terminal", id: terminal.id } })),
    ];
}

/** The first layout, and the one "Reset the layout" returns to: workspaces, chats, tools, terminals. */
/** `fixed`: the theme draws the Sidebar beside the dock, so the dock leaves it out. */
function buildDefault(dock: DockviewApi, chats: Chat[], terminals: Terminal[], fixed = false) {
    const defs = new Map(allPanels(chats, terminals).map((def) => [def.id, def]));
    const add = (id: string, rest: { position?: { referencePanel: string; direction?: "left" | "right" | "below" }; initialWidth?: number; initialHeight?: number; inactive?: boolean }) => {
        const def = defs.get(id);
        if (def) dock.addPanel<PanelParams>({ ...def, ...rest });
    };
    const first = `chat:${chats[0].id}`;
    chats.forEach((chat, index) => add(`chat:${chat.id}`, index === 0 ? {} : { position: { referencePanel: first }, inactive: true }));
    if (!fixed) add("workspaces", { position: { referencePanel: first, direction: "left" }, initialWidth: 272 });
    add("changes", { position: { referencePanel: first, direction: "right" }, initialWidth: TOOLS_WIDTH });
    for (const id of ["files", "checks", "search", "settings"]) add(id, { position: { referencePanel: "changes" }, inactive: true });
    const firstTerminal = `term:${terminals[0]?.id}`;
    terminals.forEach((terminal, index) => add(`term:${terminal.id}`, index === 0 ? { position: { referencePanel: "changes", direction: "below" }, initialHeight: 250 } : { position: { referencePanel: firstTerminal }, inactive: true }));
    dock.getPanel(first)?.api.setActive();
}

/** The tools' width: Changes, Files, Checks, Search and the Settings gear fit on one row in every theme. */
const TOOLS_WIDTH = 500;

/** Brings the Settings tab forward, or adds it to the tools' group (Changes, Files…). `inactive` adds it behind them. */
function openSettingsTab(dock: DockviewApi, inactive = false) {
    const open = dock.getPanel("settings");
    if (open) {
        if (!inactive) open.api.setActive();
        return;
    }
    const tools = ["search", "checks", "files", "changes"].map((id) => dock.getPanel(id)).find(Boolean);
    dock.addPanel<PanelParams>({ id: "settings", component: "settings", title: "Settings", params: { kind: "settings" }, position: tools ? { referenceGroup: tools.group.id } : undefined, inactive });
    if (tools && tools.group.width < TOOLS_WIDTH) tools.group.api.setSize({ width: TOOLS_WIDTH });
}

/** The Settings tab came after layouts were saved: it joins the tools of a saved layout once, so one closed later stays closed. */
function addSettingsOnce(dock: DockviewApi, workspaceId: string) {
    const key = `${LAYOUT_KEY}.settings.${workspaceId}`;
    if (localStorage.getItem(key)) return;
    localStorage.setItem(key, "1");
    if (dock.getPanel("changes") || dock.getPanel("files")) openSettingsTab(dock, true);
}

/** Opens a Data page as a tab (12.2): the one already open comes forward, else a new tab joins the group asked, or the chats. */
function openDataTab(dock: DockviewApi, page: string, groupId?: string) {
    const id = `data:${page}`;
    const open = dock.getPanel(id);
    if (open) {
        open.api.setActive();
        return;
    }
    const module = dataPageById.get(page);
    if (!module) return;
    const group = (groupId ? dock.getGroup(groupId) : undefined) ?? dock.panels.find((panel) => panel.id.startsWith("chat:"))?.group;
    dock.addPanel<PanelParams>({ id, component: "data", title: module.meta.title, params: { kind: "data", id: page }, position: group ? { referenceGroup: group.id } : undefined });
}

/** Opens the Dashboard as a tab, on the page asked: the tab already open comes forward. Home shows the same pages on the whole window. */
function openDashboardTab(dock: DockviewApi, page?: DashboardPageId, groupId?: string) {
    if (page) setDashboardPage(page);
    const open = dock.getPanel("dashboard");
    if (open) {
        open.api.setActive();
        return;
    }
    const group = (groupId ? dock.getGroup(groupId) : undefined) ?? dock.panels.find((panel) => panel.id.startsWith("chat:"))?.group;
    dock.addPanel<PanelParams>({ id: "dashboard", component: "dashboard", title: "Dashboard", params: { kind: "dashboard" }, position: group ? { referenceGroup: group.id } : undefined });
}

// Small parts ---------------------------------------------------------------------------------

function Lights() {
    return (
        <span className="flex shrink-0 items-center gap-2" aria-hidden>
            <span className="size-3 rounded-full bg-[#ff5f57]" />
            <span className="size-3 rounded-full bg-[#febc2e]" />
            <span className="size-3 rounded-full bg-[#28c840]" />
        </span>
    );
}

function IconButton({ label, onClick, disabled, className = "", children }: { label: string; onClick?: () => void; disabled?: boolean; className?: string; children: React.ReactNode }) {
    return (
        <button
            type="button"
            aria-label={label}
            title={label}
            onClick={onClick}
            disabled={disabled}
            className={`flex size-7 shrink-0 items-center justify-center rounded-lg text-[var(--mute)] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)] disabled:opacity-35 disabled:hover:bg-transparent disabled:hover:text-[var(--mute)] ${className}`}
        >
            {children}
        </button>
    );
}

/** An agent at work: a small arc that turns slowly. It stands still when the owner asked for less motion. */
function Working({ label }: { label: string }) {
    return (
        <span
            role="img"
            aria-label={label}
            title={label}
            className="size-[10px] shrink-0 animate-spin rounded-full border-[1.5px] [animation-duration:1.6s] motion-reduce:animate-none"
            style={{ borderColor: "rgba(169,168,164,0.28)", borderTopColor: p.soft }}
        />
    );
}

/** The agent's face: affectUI's pixel mark, made from the chat's id, in the theme's accent. It twinkles while the agent works. */
function AgentFace({ seed, working = false }: { seed: string; working?: boolean }) {
    const tile = { "--ui-avt-tile": p.raised, "--ui-avt-tile-low": p.sheet, "--ui-avt-edge": p.line } as React.CSSProperties;
    return <Avatar kind="agent" size={20} seed={seed} working={working} color="var(--theme-accent, #D9C7A5)" style={tile} data-demo="agent-face" />;
}

/** The state of an agent, as one small mark. Apricot is kept for the agent that waits for the owner. */
function StateMark({ state }: { state: AgentState }) {
    const label = agentStateLabels[state];
    if (state === "idle") return null;
    if (state === "working") return <Working label={label} />;
    const color = state === "needs-you" ? p.apricot : state === "error" ? p.red : p.text;
    return <span role="img" aria-label={label} title={label} className="size-[7px] shrink-0 rounded-full" style={{ background: color, boxShadow: state === "needs-you" ? "0 0 0 3px rgba(242,166,90,0.16)" : undefined }} />;
}

function Counts({ added, removed, colored = false, className = "text-[12px]" }: { added: number | string; removed: number | string; colored?: boolean; className?: string }) {
    return (
        <span className={`shrink-0 whitespace-nowrap tabular-nums ${className}`} style={{ color: p.mute }}>
            <span style={{ color: colored ? p.green : undefined }}>+{added.toLocaleString("en-US")}</span>
            <span className="ml-1.5" style={{ color: colored ? p.red : undefined }}>
                {"−"}
                {removed.toLocaleString("en-US")}
            </span>
        </span>
    );
}

function FileGlyph({ path, size = 15 }: { path: string; size?: number }) {
    const Icon = path.endsWith(".json") ? Braces : /\.(md|txt)$/.test(path) ? FileText : FileCode;
    return <Icon size={size} strokeWidth={1.5} className="shrink-0" style={{ color: p.mute }} aria-hidden />;
}

// A chat ---------------------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-7 items-center gap-3 text-[13px]">
            <span className="w-[58px] shrink-0" style={{ color: p.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} title={`Open ${call.path}`} className="min-w-0 truncate rounded-sm underline decoration-transparent underline-offset-4 transition-colors duration-150 hover:decoration-white/40" style={{ color: p.text }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className={`min-w-0 truncate ${mono} text-[12px]`} style={{ color: p.text }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: p.mute }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} colored /> : null}
                {call.kind === "bash" ? (
                    <span style={{ color: call.ok ? undefined : p.red }}>
                        {call.result}, {call.seconds}s
                    </span>
                ) : null}
            </span>
        </div>
    );
}

function ToolGroup({ block, id }: { block: Extract<ChatBlock, { type: "tools" }>; id: string }) {
    const { openTools, toggleTools } = useIde();
    const reduce = useReducedMotion();
    const { toolsOpen } = useLook();
    // With "Open tool groups" on, a click folds a group instead of opening it.
    const open = openTools.has(id) !== toolsOpen;
    const only = block.calls.length === 1 ? block.calls[0] : null;
    return (
        <div>
            <button
                type="button"
                onClick={() => toggleTools(id)}
                data-demo="tool-group"
                data-tools={id}
                aria-expanded={open}
                className="group -mx-2 flex h-7 w-[calc(100%+16px)] items-center gap-2 rounded-lg px-2 text-left text-[13px] text-[var(--soft)] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]"
            >
                <ChevronRight size={14} strokeWidth={stroke} className={`shrink-0 transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ color: p.mute }} />
                {block.summary}
                {only && only.kind === "bash" ? (
                    <span className="ml-auto flex shrink-0 items-center gap-1.5 text-[12.5px]" style={{ color: only.ok ? p.mute : p.red }}>
                        {only.ok ? <Check size={13} strokeWidth={2} style={{ color: p.green }} /> : <X size={13} strokeWidth={2} />}
                        {only.result}
                    </span>
                ) : null}
            </button>
            <AnimatePresence initial={false}>
                {open ? (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: reduce ? 0 : 0.16, ease }} className="overflow-hidden">
                        <div className="mt-1 rounded-[10px] px-3 py-1" style={{ background: "rgba(255,255,255,0.03)" }}>
                            {block.calls.map((call, index) => (
                                <ToolLine key={index} call={call} />
                            ))}
                        </div>
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </div>
    );
}

/** The one warm object. It cools down to a single quiet line once the owner has answered. */
function Approval({ block }: { block: Extract<ChatBlock, { type: "approval" }> }) {
    const { approval, answerApproval } = useIde();
    const host = hosts[block.host];
    if (approval !== "pending") {
        const denied = approval === "denied";
        return (
            <div data-demo="approval" className="flex max-w-[720px] items-center gap-4 rounded-[10px] px-3 py-2" style={{ background: "rgba(255,255,255,0.03)" }}>
                <code className={`min-w-0 flex-1 truncate ${mono} text-[12.5px]`} style={{ color: p.soft }}>
                    {block.command}
                </code>
                <span className="flex shrink-0 items-center gap-1.5 text-[13px]" style={{ color: p.soft }}>
                    {denied ? <X size={14} strokeWidth={2} style={{ color: p.red }} /> : <Check size={14} strokeWidth={2} style={{ color: p.green }} />}
                    {denied ? "Denied" : approval === "always" ? `Always allowed on ${host.name}` : `Allowed on ${host.name}`}
                </span>
            </div>
        );
    }
    return (
        <div
            data-demo="approval"
            className="max-w-[720px] rounded-[12px] p-3.5"
            style={{
                background: "linear-gradient(180deg, rgba(242,166,90,0.105), rgba(242,166,90,0.06))",
                boxShadow: "inset 0 0 0 1px rgba(242,166,90,0.2), 0 20px 44px -24px rgba(242,166,90,0.32)",
            }}
        >
            <div className="flex items-center gap-2.5 text-[13.5px]">
                <span className="size-[7px] shrink-0 rounded-full" style={{ background: p.apricot, boxShadow: "0 0 0 3px rgba(242,166,90,0.18)" }} />
                <span className="font-medium" style={{ color: p.text }}>
                    {block.title}
                </span>
                <span style={{ color: "#CDB9A3" }}>on {host.name}</span>
            </div>
            <div className={`mt-2.5 rounded-[8px] px-3 py-2 ${mono} text-[12.5px] leading-5`} style={{ background: "rgba(18,17,15,0.5)", color: p.text }}>
                <span className="select-none" style={{ color: p.apricot, opacity: 0.75 }}>
                    ${" "}
                </span>
                {block.command}
            </div>
            <div className="mt-3 flex items-center gap-2">
                <button type="button" data-demo="allow" onClick={() => answerApproval("allowed")} className="h-[30px] rounded-[8px] px-3.5 text-[13px] font-medium transition-colors duration-150 hover:bg-white" style={{ background: p.text, color: p.ink }}>
                    Allow
                </button>
                <button type="button" data-demo="always-allow" onClick={() => answerApproval("always")} className="h-[30px] rounded-[8px] bg-white/[0.08] px-3 text-[13px] transition-colors duration-150 hover:bg-white/[0.13]" style={{ color: p.text }}>
                    Always allow
                </button>
                <button type="button" onClick={() => answerApproval("denied")} className="ml-auto h-[30px] rounded-[8px] px-3 text-[13px] text-[#CDB9A3] transition-colors duration-150 hover:bg-white/[0.07] hover:text-[var(--text)]">
                    Deny
                </button>
            </div>
        </div>
    );
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    const look = useLook();
    if (block.type === "text") {
        return (
            <RichText
                text={block.text}
                className="space-y-2.5 text-[length:var(--chat-size)] leading-[1.6]"
                codeClassName={`whitespace-nowrap rounded-[5px] bg-white/[0.07] px-[5px] py-[2px] ${mono} text-[0.87em]`}
                linkClassName="cursor-pointer rounded-sm font-medium underline decoration-white/25 decoration-1 underline-offset-4 transition-colors duration-150 hover:decoration-white/70"
                boldClassName="font-medium"
                bulletClassName="text-[var(--faint)]"
                listClassName="space-y-1.5"
            />
        );
    }
    if (block.type === "thinking") {
        if (!look.thinking) return null;
        return (
            <p className="text-[length:calc(var(--chat-size)-0.5px)] leading-[1.55]" style={{ color: p.mute }}>
                <span style={{ color: p.soft }}>Thought for {block.seconds}s.</span> {block.text}
            </p>
        );
    }
    if (block.type === "tools") return <ToolGroup block={block} id={id} />;
    return <Approval block={block} />;
}

function Message({ message, model, face }: { message: ChatMessage; model: string; face: string }) {
    const { times } = useLook();
    if (message.role === "user") {
        return (
            <div className="flex flex-col items-end">
                <div className="max-w-[80%] rounded-[14px] px-3.5 py-2" style={{ background: p.raised, boxShadow: p.card }}>
                    {message.blocks.map((block, index) =>
                        block.type === "text" ? <RichText key={index} text={block.text} className="text-[length:var(--chat-size)] leading-[1.55]" codeClassName={`whitespace-nowrap rounded-[5px] bg-white/[0.08] px-[5px] py-[2px] ${mono} text-[0.87em]`} /> : null,
                    )}
                </div>
                {times ? (
                    <span className="mt-1 pr-1 text-[11.5px] tabular-nums" style={{ color: p.mute }}>
                        {message.time}
                    </span>
                ) : null}
            </div>
        );
    }
    return (
        <div className="space-y-3">
            {message.blocks.map((block, index) => (
                <Block key={index} block={block} id={`${message.id}-${index}`} />
            ))}
            {times ? (
                <p className="flex items-center gap-2 text-[11.5px] tabular-nums" style={{ color: p.mute }}>
                    <AgentFace seed={face} />
                    {model} at {message.time}
                    {message.seconds ? `, worked for ${message.seconds < 60 ? `${message.seconds}s` : message.seconds < 3600 ? `${Math.round(message.seconds / 60)}m` : `${Math.floor(message.seconds / 3600)}h ${Math.round((message.seconds % 3600) / 60)}m`}` : ""}
                </p>
            ) : null}
        </div>
    );
}

function ChatView({ chat }: { chat: Chat }) {
    const { workspace } = useIde();
    const scrollRef = useRef<HTMLDivElement>(null);
    const fade = "linear-gradient(to bottom, transparent, #000 20px, #000 calc(100% - 20px), transparent)";
    // A chat shows its newest message.
    useEffect(() => {
        const element = scrollRef.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [chat.id, chat.messages.length]);
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto" style={{ maskImage: fade, WebkitMaskImage: fade }}>
            <div className={`${column} flex min-h-full flex-col pb-6 pt-5`}>
                {chat.messages.length === 0 ? (
                    <div className="flex flex-1 flex-col items-center justify-center pb-6 text-center">
                        <p className="text-[19px] font-medium tracking-[-0.015em]">What should we change?</p>
                        <p className="mt-1.5 text-[13.5px]" style={{ color: p.mute }}>
                            A new chat in {workspace.title}, on {hosts[workspace.host].name}.
                        </p>
                    </div>
                ) : null}
                <div className="space-y-6">
                    {chat.messages.map((message) => (
                        <Message key={message.id} message={message} model={chat.model} face={chat.id} />
                    ))}
                    {chat.state === "working" ? (
                        <div className="flex items-center gap-2.5 text-[13px]" style={{ color: p.soft }} role="status">
                            <AgentFace seed={chat.id} working />
                            {chat.model} is working
                        </div>
                    ) : null}
                </div>
            </div>
        </div>
    );
}

function Menu({ open, left, className, children }: { open: boolean; left: number; className: string; children: React.ReactNode }) {
    const reduce = useReducedMotion();
    return (
        <AnimatePresence>
            {open ? (
                <motion.div
                    role="menu"
                    initial={{ opacity: 0, y: reduce ? 0 : 4, scale: reduce ? 1 : 0.98 }}
                    animate={{ opacity: 1, y: 0, scale: 1 }}
                    exit={{ opacity: 0, transition: { duration: reduce ? 0 : 0.1 } }}
                    transition={{ duration: reduce ? 0 : 0.14, ease }}
                    className={`absolute bottom-[calc(100%+8px)] z-40 origin-bottom-left rounded-[12px] p-1.5 ${className}`}
                    style={{ left, background: p.menu, boxShadow: "0 0 0 1px rgba(255,255,255,0.08), 0 28px 56px -16px rgba(8,8,6,0.9), 0 6px 14px -6px rgba(8,8,6,0.6)" }}
                >
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
    return (
        <button type="button" role="menuitemradio" aria-checked={selected} onClick={onClick} className="flex h-8 w-full items-center gap-2.5 rounded-lg px-2.5 text-left text-[13px] transition-colors duration-100 hover:bg-white/[0.06]" style={{ color: p.text }}>
            {children}
            {selected ? <Check size={14} strokeWidth={stroke} className="ml-auto shrink-0" /> : null}
        </button>
    );
}

/** The message box of one chat. Each chat keeps its own unsent text, so two chats can sit side by side. */
function Composer({ chat }: { chat: Chat }) {
    const { sendTo, model, setModel, effort, setEffort, workspace } = useIde();
    const { sendWithCmd } = useLook();
    const tags = useAgentTags();
    const [draft, setDraft] = useState("");
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const [menuLeft, setMenuLeft] = useState(0);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const ready = draft.trim().length > 0 || tags.length > 0;
    const send = () => {
        if (!ready) return;
        // The tags from the Data tab go with the message, as their labels (12.4).
        sendTo(chat.id, [tags.map((tag) => `\`${tag.label}\``).join(" "), draft.trim()].filter(Boolean).join("\n"));
        setDraft("");
        clearAgentTags();
    };
    // A menu opens above the box, with its text in line with the text of its button.
    const toggle = (name: "model" | "effort", button: HTMLButtonElement) => {
        setMenuLeft(button.offsetLeft - 8);
        setMenu(menu === name ? null : name);
    };
    const picker = "flex h-7 items-center gap-1 rounded-lg pl-2 pr-1.5 text-[12.5px] transition-colors duration-150 hover:bg-white/[0.06] hover:text-[var(--text)] aria-expanded:bg-white/[0.06] aria-expanded:text-[var(--text)]";
    return (
        <div className={`${column} shrink-0 pb-4`}>
            <div
                ref={ref}
                className="relative rounded-[14px] transition-shadow duration-150 [box-shadow:0_0_0_1px_rgba(255,255,255,0.05),var(--theme-depth-card,0_0_#0000)] focus-within:[box-shadow:0_0_0_1px_rgba(255,255,255,0.16),var(--theme-depth-card,0_0_#0000)]"
                style={{ background: p.raised }}
            >
                {tags.length ? (
                    <div className="flex flex-wrap gap-1.5 px-3 pt-3">
                        {tags.map((tag) => (
                            <AgentTagChip key={tag.label} tag={tag} onRemove={() => removeAgentTag(tag.label)} />
                        ))}
                    </div>
                ) : null}
                <textarea
                    value={draft}
                    onChange={(event) => setDraft(event.target.value)}
                    onKeyDown={(event) => {
                        // Return sends, or ⌘ Return when the owner chose it (Chat: Send with); the other Return is a new line.
                        if (event.key === "Enter" && !event.shiftKey && (!sendWithCmd || event.metaKey || event.ctrlKey)) {
                            event.preventDefault();
                            send();
                        }
                    }}
                    rows={2}
                    placeholder="Ask for a change"
                    aria-label="Message"
                    className="block w-full resize-none bg-transparent px-3.5 pt-3 text-[13.5px] leading-[21px] outline-none placeholder:text-[var(--mute)]"
                    style={{ color: p.text }}
                />
                <div className="flex items-center gap-0.5 px-1.5 pb-1.5 pt-1">
                    <button type="button" data-shot="model" onClick={(event) => toggle("model", event.currentTarget)} aria-expanded={menu === "model"} aria-haspopup="menu" className={picker} style={{ color: menu === "model" ? undefined : p.text }}>
                        {model.name}
                        <ChevronDown size={13} strokeWidth={stroke} style={{ color: p.mute }} />
                    </button>
                    <button type="button" onClick={(event) => toggle("effort", event.currentTarget)} aria-expanded={menu === "effort"} aria-haspopup="menu" aria-label={`Effort: ${effort}`} className={`${picker} text-[var(--soft)]`}>
                        {effort}
                        <ChevronDown size={13} strokeWidth={stroke} style={{ color: p.mute }} />
                    </button>
                    <IconButton label="Attach a file">
                        <Paperclip size={14} strokeWidth={stroke} />
                    </IconButton>
                    <span className="ml-auto mr-1.5 truncate text-[12px]" style={{ color: p.mute }}>
                        Runs on {hosts[workspace.host].name}
                    </span>
                    <IconButton label="Dictate">
                        <Mic size={14} strokeWidth={stroke} />
                    </IconButton>
                    <button
                        type="button"
                        onClick={send}
                        disabled={!ready}
                        aria-label="Send"
                        title="Send (Enter)"
                        className="ml-1 flex size-7 shrink-0 items-center justify-center rounded-full transition-colors duration-150"
                        style={{ background: ready ? p.text : "rgba(255,255,255,0.07)", color: ready ? p.ink : p.mute }}
                    >
                        <ArrowUp size={15} strokeWidth={2} />
                    </button>
                    <Menu open={menu === "model"} left={menuLeft} className="w-[348px]">
                        {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                            <div key={agent} className={index > 0 ? "mt-1.5" : ""}>
                                <div className="px-2.5 pb-1 pt-1.5 text-[12px]" style={{ color: p.mute }}>
                                    {agent}
                                </div>
                                {models
                                    .filter((item) => item.agent === agent)
                                    .map((item) => (
                                        <MenuItem
                                            key={item.id}
                                            selected={item.id === model.id}
                                            onClick={() => {
                                                setModel(item.id);
                                                setMenu(null);
                                            }}
                                        >
                                            <span className="shrink-0">{item.name}</span>
                                            <span className="min-w-0 truncate text-[12px]" style={{ color: p.mute }}>
                                                {item.note}
                                            </span>
                                        </MenuItem>
                                    ))}
                            </div>
                        ))}
                    </Menu>
                    <Menu open={menu === "effort"} left={menuLeft} className="w-[176px]">
                        <div className="px-2.5 pb-1 pt-1.5 text-[12px]" style={{ color: p.mute }}>
                            Effort
                        </div>
                        {efforts.map((item) => (
                            <MenuItem
                                key={item}
                                selected={item === effort}
                                onClick={() => {
                                    setEffort(item);
                                    setMenu(null);
                                }}
                            >
                                {item}
                            </MenuItem>
                        ))}
                    </Menu>
                </div>
            </div>
        </div>
    );
}

function ChatPanel({ params }: IDockviewPanelProps<PanelParams>) {
    const { chats } = useIde();
    const chat = chats.find((item) => item.id === params.id);
    if (!chat) return null;
    return (
        <div className="flex h-full flex-col">
            <ChatView chat={chat} />
            <Composer chat={chat} />
        </div>
    );
}

// A file ---------------------------------------------------------------------------------------

function FilePanel({ params }: IDockviewPanelProps<PanelParams>) {
    const { canGoBack, goBack, changes } = useIde();
    const look = useLook();
    const path = params.id ?? "";
    const parts = path.split("/");
    const binary = changes.find((change) => change.path === path)?.bytes;
    // An env file opens organized, with "Raw" at the top right (v11-env.tsx).
    const env = isEnvFile(path) && binary === undefined;
    const envMode = useEnvMode();
    return (
        <div className="@container flex h-full flex-col">
            <div className={`flex h-8 shrink-0 items-center gap-2 pl-3 text-[12.5px] ${env ? "pr-2.5" : "pr-5"}`}>
                <IconButton label="Go back to the previous place" disabled={!canGoBack} onClick={goBack}>
                    <ArrowLeft size={14} strokeWidth={stroke} />
                </IconButton>
                <span className="flex min-w-0 items-center truncate" style={{ color: p.mute }}>
                    {parts.map((part, index) => (
                        <Fragment key={index}>
                            {index > 0 ? (
                                <span className="mx-1.5" style={{ color: p.faint }}>
                                    /
                                </span>
                            ) : null}
                            <span style={{ color: index === parts.length - 1 ? p.text : undefined }}>{part}</span>
                        </Fragment>
                    ))}
                </span>
                {env ? (
                    <span className="ml-auto pl-4">
                        <EnvModeSwitch mode={envMode.mode} onChange={envMode.choose} />
                    </span>
                ) : look.hint ? (
                    <span className="ml-auto hidden shrink-0 pl-4 text-[12px] @[620px]:block" style={{ color: p.mute }}>
                        Hold {"⌘"} and click a name to open its definition
                    </span>
                ) : null}
            </div>
            {binary !== undefined ? (
                <p className="px-5 pt-3 text-[12.5px]" style={{ color: p.mute }}>
                    A binary file, {size(binary)}. There are no lines to show.
                </p>
            ) : env && envMode.mode === "organized" ? (
                <EnvView path={path} onRaw={() => envMode.show("raw")} />
            ) : (
                <div className="min-h-0 flex-1 overflow-auto">
                    <CodeView path={path} syntax={look.syntax} chrome={codeChrome} className={`${mono} text-[length:var(--code-size)] leading-[var(--code-leading)]`} gutterWidth={58} padTop={6} />
                </div>
            )}
        </div>
    );
}

// Changes, files, checks, search ---------------------------------------------------------------

function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile } = useIde();
    const row = "flex h-7 w-full items-center gap-2 rounded-lg pr-3 text-left text-[13px] transition-colors duration-150";
    return (
        <>
            {nodes.map((node) => {
                if (node.kind === "file") {
                    const active = node.path === activeFile;
                    return (
                        <button key={node.path} type="button" onClick={() => openFile(node.path)} className={`${row} ${active ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`} style={{ paddingLeft: 12 + depth * 16, color: p.text }}>
                            <FileGlyph path={node.path} />
                            <span className="truncate">{node.name}</span>
                            {node.mark ? <span role="img" aria-label="Changed" title="Changed" className="ml-auto size-[5px] shrink-0 rounded-full" style={{ background: p.soft }} /> : null}
                        </button>
                    );
                }
                // A folder that holds only one folder shares its row with it, so a deep path reads as one line.
                const chain = [node];
                let last = node;
                while (expanded.has(last.path) && last.children?.length === 1 && last.children[0].kind === "dir") {
                    last = last.children[0];
                    chain.push(last);
                }
                const open = expanded.has(last.path);
                const target = last.path;
                return (
                    <div key={node.path}>
                        <button type="button" onClick={() => toggleFolder(target)} aria-expanded={open} className={`${row} text-[var(--soft)] hover:bg-[var(--tint)] hover:text-[var(--text)]`} style={{ paddingLeft: 12 + depth * 16 }}>
                            <ChevronRight size={14} strokeWidth={stroke} className={`shrink-0 transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ color: p.mute }} />
                            <span className="truncate">
                                {chain.map((item, index) => (
                                    <Fragment key={item.path}>
                                        {index > 0 ? (
                                            <span className="mx-1" style={{ color: p.faint }}>
                                                /
                                            </span>
                                        ) : null}
                                        {item.name}
                                    </Fragment>
                                ))}
                            </span>
                        </button>
                        {open && last.children ? <Tree nodes={last.children} depth={depth + 1} /> : null}
                    </div>
                );
            })}
        </>
    );
}

function FilesPanel() {
    const { fileTree } = useIde();
    return (
        <div className="h-full overflow-y-auto px-2 pb-4">
            <Tree nodes={fileTree} depth={0} />
        </div>
    );
}

/** "57 KB", for a binary file. */
const size = (bytes: number) => (bytes < 1024 ? `${bytes} bytes` : bytes < 1024 * 1024 ? `${Math.round(bytes / 1024)} KB` : `${(bytes / 1024 / 1024).toFixed(1)} MB`);

function ChangesPanel() {
    const { changes, selectedChange, setSelectedChange } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    const listRef = useRef<HTMLDivElement>(null);
    const [overflows, setOverflows] = useState(false);
    // A long list scrolls on its own and keeps the diff in view; the file picked elsewhere (a chat link) is scrolled to.
    useLayoutEffect(() => {
        const list = listRef.current;
        if (!list) return;
        setOverflows(list.scrollHeight > list.clientHeight);
        list.querySelector('[aria-current="true"]')?.scrollIntoView({ block: "nearest" });
    }, [change?.path, changes.length]);
    if (!change) return <Quiet title="No changes yet" detail="The agent has not edited a file on this branch." />;
    return (
        <div className="flex h-full flex-col">
            <div ref={listRef} className="max-h-[40%] shrink-0 overflow-y-auto px-2 pb-2.5 [scrollbar-width:thin]" style={{ borderBottom: overflows ? `1px solid ${p.line}` : undefined }}>
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    const from = item.oldPath ? (dirName(item.oldPath) === dirName(item.path) ? baseName(item.oldPath) : dirName(item.oldPath)) : null;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            aria-current={selected ? "true" : undefined}
                            title={item.oldPath ? `${item.oldPath} → ${item.path}` : item.isDeleted ? `${item.path}, deleted` : item.path}
                            className={`flex h-8 w-full items-center gap-2 rounded-lg px-3 text-left text-[13px] transition-colors duration-150 ${selected ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                        >
                            <FileGlyph path={item.path} />
                            <span className={`min-w-0 truncate ${item.isDeleted ? "line-through decoration-1" : ""}`} style={{ color: item.isDeleted ? p.mute : selected ? p.text : p.soft }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 flex-[1_1_0] truncate text-[12px]" style={{ color: p.mute }}>
                                {from ? `from ${from}` : dirName(item.path)}
                            </span>
                            {item.bytes !== undefined || (item.oldPath && !item.diff.length) ? (
                                <span className="shrink-0 text-[12px]" style={{ color: p.mute }}>
                                    {item.bytes !== undefined ? "Binary" : "Moved"}
                                </span>
                            ) : (
                                <Counts added={item.added} removed={item.removed} colored />
                            )}
                        </button>
                    );
                })}
            </div>
            <Diff key={change.path} change={change} />
        </div>
    );
}

/** A diff as rows of one height, so only the rows in view are drawn: a hunk opens with a blank row (but the first) and the name of its place. */
type DiffRow = { kind: "gap" } | { kind: "place"; text: string } | DiffLine;

function Diff({ change }: { change: Change }) {
    const { openFile } = useIde();
    const look = useLook();
    const diffRows = useMemo(
        () =>
            change.diff.flatMap((line, index): DiffRow[] => {
                if (line.kind !== "hunk") return [line];
                // The raw "@@ -6,10 +6,14 @@" says nothing to a reader. The name of the place does.
                const place = { kind: "place" as const, text: line.text.replace(/^@@.*?@@\s*/, "") || `From line ${change.diff[index + 1]?.newLine ?? 1}` };
                return index === 0 ? [place] : [{ kind: "gap" }, place];
            }),
        [change],
    );
    const width = useMemo(() => widest(change.diff.map((line) => line.text)), [change]);
    const rows = useRowWindow(diffRows.length);
    const fade = "linear-gradient(to right, #000 calc(100% - 40px), transparent)";
    const code = `${mono} text-[length:var(--code-size)] leading-[var(--code-leading)]`;
    const note = (text: string) => (
        <p className="px-5 pb-1.5 pt-2 text-[12.5px]" style={{ color: p.mute }}>
            {text}
        </p>
    );

    if (change.bytes !== undefined) return note(`A binary file, ${size(change.bytes)}. There are no lines to show.`);
    if (!change.diff.length) return note(change.oldPath ? `Moved from ${change.oldPath}, with nothing changed inside.` : "Nothing changed inside.");
    return (
        <div className={`min-h-0 flex-1 overflow-auto ${code} [scrollbar-width:none]`} style={{ maskImage: fade, WebkitMaskImage: fade }}>
            {change.oldPath ? <div className="font-sans">{note(`Moved from ${change.oldPath}`)}</div> : null}
            {change.isDeleted ? <div className="font-sans">{note("Deleted on this branch")}</div> : null}
            <div ref={rows.ref} className="min-w-max" style={{ paddingTop: rows.top, paddingBottom: rows.bottom + 32, minWidth: `calc(122px + ${width}ch)` }}>
                {diffRows.slice(rows.start, rows.end).map((line, offset) => {
                    const index = rows.start + offset;
                    if (line.kind === "gap") return <div key={index} data-row aria-hidden className="whitespace-pre"> </div>;
                    if (line.kind === "place" || line.kind === "hunk") {
                        return (
                            <div key={index} data-row className="whitespace-pre pl-5 pr-10" style={{ color: p.mute }}>
                                {line.text}
                            </div>
                        );
                    }
                    const tone = line.kind === "add" ? p.green : line.kind === "del" ? p.red : undefined;
                    const body = (
                        <>
                            <span className="w-[46px] shrink-0 select-none text-right tabular-nums" style={{ color: tone ?? p.faint, opacity: tone ? 0.6 : 1 }}>
                                {line.newLine ?? line.oldLine}
                            </span>
                            <span className="w-7 shrink-0 select-none text-center" style={{ color: tone }}>
                                {line.kind === "add" ? "+" : line.kind === "del" ? "−" : ""}
                            </span>
                            <span className="pr-12">
                                <CodeLine text={line.text} path={change.path} syntax={look.syntax} />
                            </span>
                        </>
                    );
                    const background = line.kind === "add" ? "rgba(123,197,143,0.085)" : line.kind === "del" ? "rgba(229,133,123,0.09)" : undefined;
                    // A deleted file is in no tree, so its lines open nothing.
                    if (change.isDeleted) {
                        return (
                            <div key={index} data-row className="flex w-full whitespace-pre" style={{ background }}>
                                {body}
                            </div>
                        );
                    }
                    return (
                        <button
                            key={index}
                            type="button"
                            data-row
                            onClick={() => openFile(change.path, line.newLine)}
                            title={line.newLine ? `Open at line ${line.newLine}` : "Open the file"}
                            className="flex w-full whitespace-pre text-left transition-shadow duration-100 hover:shadow-[inset_0_0_0_999px_rgba(255,255,255,0.04)]"
                            style={{ background }}
                        >
                            {body}
                        </button>
                    );
                })}
            </div>
        </div>
    );
}

/** What a tool says when it has nothing to show. */
function Quiet({ title, detail }: { title: string; detail: string }) {
    return (
        <div className="px-5 pt-3">
            <p className="text-[13px]" style={{ color: p.soft }}>
                {title}
            </p>
            <p className="mt-1 text-[12.5px] leading-[1.5]" style={{ color: p.mute }}>
                {detail}
            </p>
        </div>
    );
}

function ChecksPanel() {
    const { checks } = useIde();
    if (!checks.length) return <Quiet title="No checks yet" detail="They run on GitHub once the branch has a pull request." />;
    return (
        <div className="h-full overflow-y-auto px-2">
            {checks.map((check) => (
                <div key={check.name} className="flex h-8 items-center gap-3 px-3 text-[13px]">
                    <span className="flex w-4 shrink-0 justify-center">
                        {check.state === "passed" ? <Check size={14} strokeWidth={2} style={{ color: p.green }} /> : null}
                        {check.state === "failed" ? <X size={14} strokeWidth={2} style={{ color: p.red }} /> : null}
                        {check.state === "running" ? <Working label="Running" /> : null}
                        {check.state === "skipped" ? <CircleMinus size={14} strokeWidth={stroke} style={{ color: p.faint }} /> : null}
                    </span>
                    <span style={{ color: check.state === "skipped" ? p.mute : p.text }}>{check.name}</span>
                    <span className="ml-auto text-[12px] tabular-nums" style={{ color: p.mute }}>
                        {check.state === "skipped" ? "Skipped" : check.state === "running" ? `Running, ${check.duration}` : check.duration}
                    </span>
                </div>
            ))}
        </div>
    );
}

function SearchPanel() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    // ponytail: the first 500 matching lines, as a list to read, not to scroll through; window the rows if 500 is ever too few.
    let room = 500;
    const shown = results.flatMap((file) => {
        if (room <= 0) return [];
        const matches = file.matches.slice(0, room);
        room -= matches.length;
        return [{ ...file, matches }];
    });
    const hidden = results.reduce((sum, file) => sum + file.matches.length, 0) - shown.reduce((sum, file) => sum + file.matches.length, 0);
    // The search tab is for typing, so it takes the keyboard when it comes forward.
    useEffect(() => inputRef.current?.focus(), [inputRef]);
    return (
        <div className="flex h-full flex-col">
            <div className="shrink-0 px-3 pb-2">
                <label className="flex h-8 items-center gap-2.5 rounded-[9px] px-3 shadow-[0_0_0_1px_rgba(255,255,255,0)] transition-shadow duration-150 focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.18)]" style={{ background: p.raised }}>
                    <Search size={14} strokeWidth={stroke} className="shrink-0" style={{ color: p.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent text-[13px] outline-none placeholder:text-[var(--mute)]"
                        style={{ color: p.text }}
                    />
                </label>
                <p className="mt-2.5 px-2 text-[12px]" style={{ color: p.mute }}>
                    {results.length ? `${resultCount.toLocaleString("en-US")} result${resultCount === 1 ? "" : "s"} in ${results.length.toLocaleString("en-US")} file${results.length === 1 ? "" : "s"}` : query.trim().length < 2 ? "Type two letters or more." : "Nothing found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-4">
                {shown.map((file) => (
                    <div key={file.path} className="mt-2.5 first:mt-0.5">
                        <div className="flex h-7 items-center gap-2 px-3 text-[13px]">
                            <FileGlyph path={file.path} />
                            <span className="shrink-0" style={{ color: p.text }}>
                                {baseName(file.path)}
                            </span>
                            <span className="min-w-0 truncate text-[12px]" style={{ color: p.mute }}>
                                {dirName(file.path)}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-[26px] w-full items-center gap-3 rounded-lg pl-3 pr-3 text-left transition-colors duration-150 hover:bg-[var(--tint)]">
                                <span className={`min-w-[15px] shrink-0 text-right ${mono} text-[11.5px] tabular-nums`} style={{ color: p.faint, width: `${String(file.matches.at(-1)?.line ?? 1).length}ch` }}>
                                    {match.line}
                                </span>
                                <span className={`truncate ${mono} text-[12px]`} style={{ color: p.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-white/[0.14] text-[var(--text)]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
                {hidden ? (
                    <p className="px-3 pt-4 text-[12px]" style={{ color: p.mute }}>
                        {hidden.toLocaleString("en-US")} more lines match. Type more to narrow the search.
                    </p>
                ) : null}
            </div>
        </div>
    );
}

// A terminal -----------------------------------------------------------------------------------

const termColor: Record<TermLine["kind"], string> = { prompt: p.text, out: p.soft, ok: p.soft, err: p.red, dim: p.mute, head: p.text };

function TerminalPanel({ params }: IDockviewPanelProps<PanelParams>) {
    const { terminals, terminalCwd } = useIde();
    const terminal = terminals.find((item) => item.id === params.id);
    const ref = useRef<HTMLDivElement>(null);
    const look = useLook();
    // A terminal shows its last line, where the caret is.
    useEffect(() => {
        const element = ref.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [terminal?.id]);
    if (!terminal) return null;
    // The caret follows Terminal: Cursor and Blinking cursor, and scales with the font.
    const shape = look.cursor === "bar" ? "h-[1.15em] w-[2px] translate-y-[0.22em]" : look.cursor === "underline" ? "h-[2px] w-[0.6em]" : "h-[1.15em] w-[0.6em] translate-y-[0.22em]";
    const caret = <span className={`${look.blink ? "ide-caret " : ""}inline-block rounded-[1px] ${shape}`} style={{ background: p.soft }} />;
    const prompt = (
        <>
            <span style={{ color: p.mute }}>{terminalCwd}</span>
            <span style={{ color: p.faint }}> {"❯"} </span>
        </>
    );
    return (
        <div ref={ref} className={`h-full overflow-y-auto px-5 pb-4 ${mono} text-[length:var(--term-size)] leading-[var(--term-leading)]`} style={{ maskImage: fadeTop, WebkitMaskImage: fadeTop }}>
            {terminal.lines.map((line, index) =>
                line.kind === "prompt" ? (
                    <div key={index} className="mt-2 whitespace-pre-wrap break-all first:mt-0">
                        {prompt}
                        <span style={{ color: termColor.prompt }}>{line.text}</span>
                    </div>
                ) : (
                    <div key={index} className="min-h-[20px] whitespace-pre-wrap break-all" style={{ color: termColor[line.kind] }}>
                        {line.text.split("✔").map((piece, pieceIndex) => (
                            <Fragment key={pieceIndex}>
                                {pieceIndex > 0 ? <span style={{ color: p.green }}>{"✔"}</span> : null}
                                {piece}
                            </Fragment>
                        ))}
                    </div>
                ),
            )}
            {/* A command that still runs holds the terminal: no prompt yet, only the caret. */}
            <div className={terminal.running ? "" : "mt-2"}>
                {terminal.running ? null : prompt}
                {caret}
            </div>
        </div>
    );
}

// Tabs -------------------------------------------------------------------------------------------

/** One tab: a name, the one small thing worth knowing about it, and a way to close it. A double click gives its panel the whole window, and back. */
function DockTab({ api, containerApi, params }: IDockviewPanelHeaderProps<PanelParams>) {
    const { chats, changes, checks, terminals } = useIde();
    const { tabCounts } = useLook();
    const { kind, id } = params;
    // A fixed theme keeps the tools open: only what the owner opens (chats, terminals, files, pages) closes.
    const closable = !useThemeLook().theme.fixed || !["changes", "files", "checks", "search", "settings"].includes(kind);
    const passed = checks.filter((check) => check.state === "passed").length;
    const chat = kind === "chat" ? chats.find((item) => item.id === id) : undefined;
    const terminal = kind === "terminal" ? terminals.find((item) => item.id === id) : undefined;
    const aside = kind === "changes" && tabCounts ? String(changes.length) : kind === "checks" && tabCounts && checks.length ? `${passed}/${checks.length}` : terminal ? hosts[terminal.host].name : null;
    return (
        <div
            className="flex h-full items-center gap-2 px-2.5 text-[13px]"
            data-demo={`tab-${api.id}`}
            data-shot={kind === "files" || kind === "checks" ? kind : undefined}
            title={kind === "file" ? id : kind === "settings" ? "Settings of this project" : undefined}
            onDoubleClick={() => (containerApi.hasMaximizedGroup() ? containerApi.exitMaximizedGroup() : api.maximize())}
            onAuxClick={(event) => {
                if (event.button === 1 && closable) api.close();
            }}
        >
            {kind === "file" && id ? <FileGlyph path={id} size={14} /> : null}
            {kind === "data" ? <Database size={14} strokeWidth={stroke} className="shrink-0" style={{ color: p.mute }} aria-hidden /> : null}
            {kind === "dashboard" ? <LayoutDashboard size={14} strokeWidth={stroke} className="shrink-0" style={{ color: p.mute }} aria-hidden /> : null}
            {/* Settings is a gear, not a word, so it still fits after Changes, Files, Checks and Search in the usual width. */}
            {kind === "settings" ? (
                <Settings size={15} strokeWidth={stroke} className="shrink-0" aria-label="Settings" />
            ) : (
                <span className={terminal ? `${mono} text-[12.5px]` : ""}>{chat?.title ?? api.title}</span>
            )}
            {aside ? (
                <span className="-ml-0.5 text-[12px] tabular-nums" style={{ color: p.mute }}>
                    {aside}
                </span>
            ) : null}
            {chat ? <StateMark state={chat.state} /> : null}
            {/* The gear keeps no room for a close button: a middle click closes it, the "+" brings it back. */}
            {kind === "settings" || !closable ? null : <button type="button" aria-label={`Close ${chat?.title ?? api.title}`} title="Close" onClick={() => api.close()} onDoubleClick={(event) => event.stopPropagation()} className="dock-close -mr-1.5 size-5 items-center justify-center rounded-md text-[var(--mute)] transition-colors duration-150 hover:bg-white/[0.08] hover:text-[var(--text)]">
                <X size={13} strokeWidth={stroke} />
            </button>}
        </div>
    );
}

/** A menu that is not cut by the edge of its panel: it is drawn on the window, under the button that opened it. */
function PopMenu({ anchor, close, children }: { anchor: DOMRect; close: () => void; children: React.ReactNode }) {
    const ref = useDismiss<HTMLDivElement>(true, close);
    const root = document.getElementById("v11-root");
    if (!root) return null;
    const left = Math.min(anchor.left - 8, window.innerWidth - 248);
    return createPortal(
        <div ref={ref} role="menu" className="fixed z-50 w-[232px] rounded-[12px] p-1.5" style={{ left, top: anchor.bottom + 6, background: p.menu, boxShadow: "0 0 0 1px rgba(255,255,255,0.08), 0 28px 56px -16px rgba(8,8,6,0.9), 0 6px 14px -6px rgba(8,8,6,0.6)" }}>
            {children}
        </div>,
        root,
    );
}

function PopItem({ onClick, children }: { onClick: () => void; children: React.ReactNode }) {
    return (
        <button type="button" role="menuitem" onClick={onClick} className="flex h-8 w-full items-center gap-2.5 rounded-lg px-2.5 text-left text-[13px] transition-colors duration-100 hover:bg-white/[0.06]" style={{ color: p.text }}>
            {children}
        </button>
    );
}

const toolIcon = { workspaces: PanelLeft, changes: FileDiff, files: FolderTree, checks: ListChecks, search: Search, settings: Settings } as const;

/** After the tabs of every group: a "+" that starts a new chat here, opens any tool (or brings it forward), or opens a closed chat or terminal again. */
function GroupActions({ containerApi, group }: IDockviewHeaderActionsProps) {
    const { chats, terminals, newChat } = useIde();
    const { fixed } = useThemeLook().theme;
    const [menu, setMenu] = useState<{ anchor: DOMRect; tools: PanelDef[]; closed: PanelDef[] } | null>(null);
    const toggle = (event: React.MouseEvent<HTMLButtonElement>) => {
        if (menu) return setMenu(null);
        const defs = allPanels(chats, terminals);
        // The tools have no id of their own; chats and terminals do.
        setMenu({ anchor: event.currentTarget.getBoundingClientRect(), tools: defs.filter((def) => !def.params.id && !(fixed && def.id === "workspaces")), closed: defs.filter((def) => def.params.id && !containerApi.getPanel(def.id)) });
    };
    return (
        <div className="flex h-full items-center pl-1">
            <button
                type="button"
                aria-label="New tab"
                title="New chat, or open a tool or a closed tab"
                aria-haspopup="menu"
                aria-expanded={menu !== null}
                onClick={toggle}
                className="flex size-7 shrink-0 items-center justify-center rounded-lg text-[var(--mute)] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)] aria-expanded:bg-[var(--tint)] aria-expanded:text-[var(--text)]"
            >
                <Plus size={15} strokeWidth={stroke} />
            </button>
            {menu ? (
                <PopMenu anchor={menu.anchor} close={() => setMenu(null)}>
                    <PopItem
                        onClick={() => {
                            newChatGroup = group.id;
                            newChat();
                            setMenu(null);
                        }}
                    >
                        New chat
                    </PopItem>
                    <PopItem
                        onClick={() => {
                            openDataTab(containerApi, "home", group.id);
                            setMenu(null);
                        }}
                    >
                        <Database size={14} strokeWidth={stroke} style={{ color: p.soft }} aria-hidden />
                        Data
                        <span className="ml-auto text-[12px] tabular-nums" style={{ color: p.mute }}>
                            {connections.length} connections
                        </span>
                    </PopItem>
                    <PopItem
                        onClick={() => {
                            setDashboardPage("overview");
                            setHomeMode(true);
                            setMenu(null);
                        }}
                    >
                        <House size={14} strokeWidth={stroke} style={{ color: p.soft }} aria-hidden />
                        Home
                    </PopItem>
                    {menu.tools.map((def) => {
                        const Icon = toolIcon[def.params.kind as keyof typeof toolIcon];
                        return (
                            <PopItem
                                key={def.id}
                                onClick={() => {
                                    const open = containerApi.getPanel(def.id);
                                    if (open) open.api.setActive();
                                    else containerApi.addPanel<PanelParams>({ ...def, position: { referenceGroup: group.id } });
                                    setMenu(null);
                                }}
                            >
                                <Icon size={14} strokeWidth={stroke} style={{ color: p.soft }} aria-hidden />
                                {def.title}
                            </PopItem>
                        );
                    })}
                    {menu.closed.length ? (
                        <div className="px-2.5 pb-1 pt-2.5 text-[12px]" style={{ color: p.mute }}>
                            Open again
                        </div>
                    ) : null}
                    {menu.closed.map((def) => (
                        <PopItem
                            key={def.id}
                            onClick={() => {
                                containerApi.addPanel<PanelParams>({ ...def, position: { referenceGroup: group.id } });
                                setMenu(null);
                            }}
                        >
                            <span className={def.params.kind === "terminal" ? `${mono} text-[12.5px]` : ""}>{def.title}</span>
                            {def.params.kind === "terminal" || def.params.kind === "chat" ? (
                                <span className="ml-auto text-[12px]" style={{ color: p.mute }}>
                                    {def.params.kind === "chat" ? "Chat" : "Terminal"}
                                </span>
                            ) : null}
                        </PopItem>
                    ))}
                </PopMenu>
            ) : null}
        </div>
    );
}

/** What the window shows when every tab was closed: a way back. */
function EmptyDock({ containerApi }: IWatermarkPanelProps) {
    const { chats, terminals } = useIde();
    const { fixed } = useThemeLook().theme;
    return (
        <div className="flex h-full flex-col items-center justify-center gap-4 text-center">
            <p className="text-[14px]" style={{ color: p.soft }}>
                Every tab is closed.
            </p>
            <button type="button" onClick={() => buildDefault(containerApi, chats, terminals, fixed)} className="h-8 rounded-[9px] px-3.5 text-[13px] font-medium transition-colors duration-150 hover:bg-white" style={{ background: p.text, color: p.ink }}>
                Open the usual layout
            </button>
        </div>
    );
}

/** A Data page in a tab. A link inside it opens the next page as a tab of the same group. */
function DataPanel({ params, api, containerApi }: IDockviewPanelProps<PanelParams>) {
    const module = dataPageById.get(params.id ?? "home");
    if (!module) return null;
    return (
        <DataNavProvider value={{ standalone: false, open: (page) => openDataTab(containerApi, page, api.group.id) }}>
            <DataPageView module={module} />
        </DataNavProvider>
    );
}

/** Home in a tab: the Dashboard, with every workspace, agent and Mac. */
function DashboardPanel() {
    return <DashboardView />;
}

/** The Sidebar in a tab. */
function SidebarTab() {
    return <SidebarPanel />;
}

/** Every panel carries its id (`data-demo="panel-changes"`, `panel-chat:tie-rule`), so the landing page's tour can point at it. */
/** The work (chats, files, pages) is lit; the tools around it sit back in the frame (surfacesOf in theme-explorer). */
const workKinds = new Set<Kind>(["chat", "file", "data", "dashboard"]);

function tagged(Panel: (props: IDockviewPanelProps<PanelParams>) => React.ReactNode) {
    return function Tagged(props: IDockviewPanelProps<PanelParams>) {
        return (
            <div className="h-full" data-demo={`panel-${props.api.id}`} data-surface={workKinds.has(props.params.kind) ? "work" : "frame"}>
                <Panel {...props} />
            </div>
        );
    };
}

/** A panel in the layout in front: its Notion version, which is given the Classic one to show until it is built. */
function byLayout(Classic: (props: IDockviewPanelProps<PanelParams>) => React.ReactNode, Notion: (props: IDockviewPanelProps<PanelParams> & { fallback: React.ReactNode }) => React.ReactNode) {
    return function ByLayout(props: IDockviewPanelProps<PanelParams>) {
        const layout = useLayout();
        return layout === "notion" ? <Notion {...props} fallback={<Classic {...props} />} /> : <Classic {...props} />;
    };
}

const components = {
    data: tagged(DataPanel),
    dashboard: tagged(DashboardPanel),
    workspaces: tagged(SidebarTab),
    chat: tagged(byLayout(ChatPanel, NotionChatPanel)),
    file: tagged(byLayout(FilePanel, NotionFilePanel)),
    changes: tagged(byLayout(ChangesPanel, NotionChangesPanel)),
    files: tagged(byLayout(FilesPanel, NotionFilesPanel)),
    checks: tagged(byLayout(ChecksPanel, NotionChecksPanel)),
    search: tagged(byLayout(SearchPanel, NotionSearchPanel)),
    terminal: tagged(byLayout(TerminalPanel, NotionTerminalPanel)),
    settings: tagged(ProjectSettingsPanel),
};

// The window -------------------------------------------------------------------------------------

/** `statusBar`: off in the frame of the landing page, whose tour knows the window without it. */
export default function GraphiteDock({ statusBar = true }: { statusBar?: boolean }) {
    const { workspace, chats, chat, terminals, openFiles, activeFile, openKey, searchFocusKey, selectChat, closeFile } = useIde();
    const [dock, setDock] = useState<DockviewApi | null>(null);
    const { split, gap, theme: { fixed = false } } = useThemeLook();
    const theme = useMemo(() => dockTheme(split, gap), [split, gap]);
    // The Sidebar of a fixed theme, beside the dock, which ⌘B shows and hides.
    const [sidebar, setSidebar] = useState(true);
    const aside = fixed && sidebar;
    const home = useHomeMode();
    const stageRef = useRef<HTMLDivElement>(null);
    // Where Home goes: beside the Sidebar, on the side the owner put it; the whole window when the Sidebar is hidden.
    const [beside, setBeside] = useState<{ left: number; right: number }>({ left: 0, right: 0 });
    // The docking library calls back outside React, so it reads the newest state from here.
    // `known` holds the chats that already had their tab once: a chat whose tab was closed must not come back by itself.
    // `workspaceId` is the workspace the tabs show now; it trails the state for a moment when the owner picks another one.
    const latest = useRef({ workspaceId: workspace.id, fixed, chats, terminals, openFiles, chatId: chat.id, selectChat, closeFile, mounted: true, rebuilding: false, known: new Set(chats.map((item) => item.id)) });
    Object.assign(latest.current, { chats, terminals, openFiles, chatId: chat.id, selectChat, closeFile });

    /** Makes the tabs match the state: a tab for each new chat and each open file, and none for what is gone. */
    const sync = useCallback((api: DockviewApi) => {
        const state = latest.current;
        if (state.fixed) api.getPanel("workspaces")?.api.close();
        const home = () => (api.getPanel(`chat:${state.chatId}`) ?? api.panels.find((panel) => panel.id.startsWith("chat:")) ?? api.panels[0])?.group;
        for (const item of state.chats) {
            if (state.known.has(item.id)) continue;
            state.known.add(item.id);
            if (api.getPanel(`chat:${item.id}`)) continue;
            const group = (newChatGroup ? api.getGroup(newChatGroup) : undefined) ?? home();
            newChatGroup = null;
            api.addPanel<PanelParams>({ id: `chat:${item.id}`, component: "chat", title: item.title, params: { kind: "chat", id: item.id }, position: group ? { referenceGroup: group.id } : undefined });
        }
        for (const path of state.openFiles) {
            if (api.getPanel(`file:${path}`)) continue;
            const group = home();
            api.addPanel<PanelParams>({ id: `file:${path}`, component: "file", title: baseName(path), params: { kind: "file", id: path }, position: group ? { referenceGroup: group.id } : undefined, inactive: true });
        }
        for (const panel of [...api.panels]) {
            const [kind, ...rest] = panel.id.split(":");
            const key = rest.join(":");
            const stale =
                (kind === "file" && !state.openFiles.includes(key)) || (kind === "chat" && !state.chats.some((item) => item.id === key)) || (kind === "term" && !state.terminals.some((item) => item.id === key));
            if (stale) panel.api.close();
        }
    }, []);

    /** A file whose tab was closed in a saved layout stays closed. */
    const keepClosedFiles = useCallback((api: DockviewApi) => {
        const state = latest.current;
        for (const path of state.openFiles) if (!api.getPanel(`file:${path}`)) state.closeFile(path);
        state.openFiles = state.openFiles.filter((path) => api.getPanel(`file:${path}`));
    }, []);

    /**
     * The first visit to a workspace: its chats, files and terminals take the places of the ones before,
     * so the window keeps its shape: the workspaces, the tools and the terminals stay where the owner put them.
     */
    const swapIn = useCallback((api: DockviewApi) => {
        const state = latest.current;
        const before = api.panels.filter((panel) => /^(chat|file|term):/.test(panel.id));
        const active = api.activePanel;
        let chatGroup = (active && /^(chat|file):/.test(active.id) ? active.group : undefined) ?? before.find((panel) => /^(chat|file):/.test(panel.id))?.group;
        let termGroup = before.find((panel) => panel.id.startsWith("term:"))?.group;
        for (const item of state.chats) {
            state.known.add(item.id);
            const position = chatGroup ? { referenceGroup: chatGroup.id } : api.getPanel("workspaces") ? { referencePanel: "workspaces", direction: "right" as const } : undefined;
            chatGroup = api.addPanel<PanelParams>({ id: `chat:${item.id}`, component: "chat", title: item.title, params: { kind: "chat", id: item.id }, position, inactive: item.id !== state.chatId }).group;
        }
        for (const [index, item] of state.terminals.entries()) {
            const position = termGroup ? { referenceGroup: termGroup.id } : api.getPanel("changes") ? { referencePanel: "changes", direction: "below" as const } : undefined;
            termGroup = api.addPanel<PanelParams>({ id: `term:${item.id}`, component: "terminal", title: item.title, params: { kind: "terminal", id: item.id }, position, inactive: index > 0, initialHeight: 250 }).group;
        }
        for (const panel of before) if (!(panel.id.startsWith("file:") && state.openFiles.includes(panel.id.slice(5)))) panel.api.close();
    }, []);

    const onReady = (event: DockviewReadyEvent) => {
        const api = event.api;
        const state = latest.current;
        let restored = false;
        try {
            const saved = readLayout(layoutId(state));
            if (saved) {
                api.fromJSON(saved);
                restored = true;
                keepClosedFiles(api);
                addSettingsOnce(api, state.workspaceId);
            }
        } catch (error) {
            console.warn("The saved layout could not be read, so the first layout is used.", error);
        }
        if (!restored) {
            api.clear();
            buildDefault(api, state.chats, state.terminals, state.fixed);
        }
        sync(api);
        api.onDidLayoutChange(() => {
            if (!state.rebuilding) writeLayout(layoutId(state), api);
        });
        api.onDidActivePanelChange(({ panel }) => {
            // The picker of the window follows the Data tab in front.
            if (panel) setActiveDataPage(panel.id.startsWith("data:") ? panel.id.slice(5) : null);
            if (panel?.id.startsWith("chat:") && !state.rebuilding) state.selectChat(panel.id.slice(5));
        });
        api.onDidRemovePanel((panel) => {
            if (!panel.id.startsWith("file:") || state.rebuilding) return;
            // Wait a moment: when the whole design goes away its tabs go too, and that must not close the files.
            queueMicrotask(() => {
                const path = panel.id.slice(5);
                if (state.mounted && state.openFiles.includes(path)) state.closeFile(path);
            });
        });
        setDock(api);
    };

    useEffect(() => {
        const state = latest.current;
        state.mounted = true;
        return () => {
            state.mounted = false;
        };
    }, []);

    // The owner picked another workspace: the tabs of the one before are kept for later, and this one's come back as it was left.
    // Before paint, so the window never shows one workspace's tabs with another's content. It runs before the sync below.
    useLayoutEffect(() => {
        const state = latest.current;
        if (!dock || state.workspaceId === workspace.id) return;
        state.rebuilding = true;
        writeLayout(layoutId(state), dock);
        state.workspaceId = workspace.id;
        const saved = readLayout(layoutId(state));
        let restored = false;
        if (saved) {
            try {
                dock.fromJSON(saved);
                restored = true;
                keepClosedFiles(dock);
                addSettingsOnce(dock, workspace.id);
            } catch (error) {
                console.warn("The saved layout of this workspace could not be read.", error);
                dock.clear();
                buildDefault(dock, state.chats, state.terminals, state.fixed);
            }
        } else {
            swapIn(dock);
        }
        if (restored) state.chats.forEach((item) => state.known.add(item.id));
        sync(dock);
        state.rebuilding = false;
        dock.getPanel(`chat:${state.chatId}`)?.api.setActive();
        writeLayout(layoutId(state), dock);
    }, [dock, workspace.id, sync, swapIn, keepClosedFiles]);

    // A fixed theme came in front, or went: the window takes that kind of theme's own layout. The open chats, files and terminals stay open.
    useLayoutEffect(() => {
        const state = latest.current;
        if (!dock || state.fixed === fixed) return;
        state.rebuilding = true;
        writeLayout(layoutId(state), dock);
        state.fixed = fixed;
        const saved = readLayout(layoutId(state));
        let restored = false;
        if (saved) {
            try {
                dock.fromJSON(saved);
                restored = true;
            } catch (error) {
                console.warn("The saved layout of this kind of theme could not be read, so the first layout is used.", error);
            }
        }
        if (!restored) {
            dock.clear();
            buildDefault(dock, state.chats, state.terminals, state.fixed);
        }
        sync(dock);
        state.rebuilding = false;
        dock.getPanel(`chat:${state.chatId}`)?.api.setActive();
        writeLayout(layoutId(state), dock);
    }, [dock, fixed, sync]);

    useEffect(() => {
        if (dock) sync(dock);
    }, [dock, chats, openFiles, sync]);

    // A file was asked for (a link in the chat, the tree, a search result, a diff line): its tab comes forward.
    useEffect(() => {
        if (dock && openKey > 0 && activeFile) dock.getPanel(`file:${activeFile}`)?.api.setActive();
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [dock, openKey]);

    useEffect(() => {
        if (!dock || !home) return;
        const measure = () => {
            const stage = stageRef.current?.getBoundingClientRect();
            const group = dock.getPanel("workspaces")?.group;
            const side = group?.api.isVisible ? group.element.getBoundingClientRect() : null;
            if (!stage || !side || side.width === 0) return setBeside({ left: 0, right: 0 });
            const onLeft = side.left - stage.left < stage.right - side.right;
            setBeside(onLeft ? { left: Math.round(side.right - stage.left), right: 0 } : { left: 0, right: Math.round(stage.right - side.left) });
        };
        measure();
        const layout = dock.onDidLayoutChange(measure);
        const observer = new ResizeObserver(measure);
        if (stageRef.current) observer.observe(stageRef.current);
        return () => {
            layout.dispose();
            observer.disconnect();
        };
    }, [dock, home]);

    // Cmd-Shift-F brings the search tab forward, wherever it was dragged.
    useEffect(() => {
        if (dock && searchFocusKey > 0) dock.getPanel("search")?.api.setActive();
    }, [dock, searchFocusKey]);

    // Cmd-B, Cmd-Alt-B and Cmd-J hide and show the group that holds the workspaces, the changes, and the terminals.
    useEffect(() => {
        if (!dock) return;
        const toggle = (panel: { group: { api: { isVisible: boolean; setVisible: (visible: boolean) => void } } } | undefined) => {
            if (panel) panel.group.api.setVisible(!panel.group.api.isVisible);
        };
        const onKey = (event: KeyboardEvent) => {
            if (!(event.metaKey || event.ctrlKey) || event.shiftKey) return;
            if (event.code === "KeyB" && event.altKey) toggle(dock.getPanel("changes"));
            else if (event.code === "KeyB" && fixed) setSidebar((shown) => !shown);
            else if (event.code === "KeyB") toggle(dock.getPanel("workspaces"));
            else if (event.code === "KeyJ") toggle(dock.panels.find((panel) => panel.id.startsWith("term:")));
            else return;
            event.preventDefault();
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [dock, fixed]);

    const reset = () => {
        if (!dock) return;
        const state = latest.current;
        state.rebuilding = true;
        dock.clear();
        buildDefault(dock, state.chats, state.terminals, state.fixed);
        state.chats.forEach((item) => state.known.add(item.id));
        sync(dock);
        state.rebuilding = false;
        writeLayout(layoutId(state), dock);
    };

    // A handle for the landing page, which shows this window in a frame and drives it: see app/landing.
    useEffect(() => {
        const host = window as unknown as { __dock?: unknown };
        host.__dock = dock ? { api: dock, reset, openData: (page: string) => openDataTab(dock, page), openDashboard: (page?: DashboardPageId) => openDashboardTab(dock, page), openProjectSettings: () => openSettingsTab(dock) } : undefined;
        return () => {
            host.__dock = undefined;
        };
    });

    return (
        <LookRoot
            id="v11-root"
            className="flex h-[100dvh] min-w-[1180px] flex-col overflow-hidden font-system text-[13px] [&_button:focus-visible]:outline-2 [&_button:focus-visible]:outline-offset-1 [&_button:focus-visible]:outline-[var(--focus)]"
            style={{ ...cssVars, background: p.window, color: p.text }}
        >
            <style>{dockCss}</style>
            <div className="flex min-h-0 flex-1">
                {/* A fixed theme, as in Conductor: the Sidebar runs the full height of the window, under the window's buttons, and never moves. */}
                {aside ? (
                    <aside data-demo="fixed-sidebar" className="flex w-[272px] shrink-0 flex-col" style={{ background: p.frame, borderRight: `1px solid ${p.line}` }}>
                        <div className="flex h-11 shrink-0 items-center pl-5">
                            <Lights />
                        </div>
                        <div className="min-h-0 flex-1">
                            <SidebarPanel />
                        </div>
                    </aside>
                ) : null}
                <div className="flex min-w-0 flex-1 flex-col">
                    <header className="relative flex h-11 shrink-0 items-center gap-3 pl-5 pr-3">
                        {aside ? null : <Lights />}
                        {/* The title and branch stop before the command center, so a long name never runs under it. */}
                        <div className={`flex min-w-0 items-center gap-3 ${aside ? "" : "ml-3"}`} style={{ maxWidth: `calc(50% - min(200px, 15vw) - ${aside ? 32 : 108}px)` }}>
                            {home ? (
                                <h1 className="flex items-center gap-2 text-[14px] font-semibold tracking-[-0.01em]">
                                    <House size={15} strokeWidth={stroke} style={{ color: p.soft }} aria-hidden />
                                    Home
                                </h1>
                            ) : (
                                <>
                                    <h1 className="min-w-0 shrink truncate text-[14px] font-semibold tracking-[-0.01em]">{workspace.title}</h1>
                                    <span className="flex min-w-0 shrink-[2] items-center gap-1.5 text-[12.5px]" style={{ color: p.mute }}>
                                        <GitBranch size={13} strokeWidth={stroke} className="shrink-0" />
                                        <span className="truncate">{workspace.branch}</span>
                                    </span>
                                </>
                            )}
                        </div>
                        {/* The command center, as in VS Code: the visible door to ⌘P. */}
                        <button
                            type="button"
                            onClick={() => openPalette()}
                            data-demo="command-center"
                            title="Go to a file, or type > for commands and settings"
                            className="absolute left-1/2 top-1/2 flex h-7 w-[min(400px,30vw)] -translate-x-1/2 -translate-y-1/2 items-center gap-2 rounded-lg bg-white/[0.045] pl-2.5 pr-1.5 text-[12.5px] text-[var(--mute)] transition-colors duration-150 hover:bg-white/[0.075] hover:text-[var(--soft)]"
                        >
                            <Search size={13} strokeWidth={stroke} className="shrink-0" />
                            <span className="min-w-0 flex-1 truncate text-left">Search files, commands and settings</span>
                            <kbd className="flex h-5 items-center rounded-[5px] bg-white/[0.06] px-1.5 font-system text-[11.5px] text-[var(--soft)]">{"⌘"}P</kbd>
                        </button>
                        <span className="ml-auto flex shrink-0 items-center gap-1.5">
                            <IconButton label={home ? `Back to ${workspace.title}` : "Home"} onClick={() => setHomeMode(!home)} className={home ? "bg-[var(--press)] !text-[var(--text)]" : ""}>
                                <House size={15} strokeWidth={stroke} />
                            </IconButton>
                            {/* The database button shows only when the engine found something, with the count (12.2). What belongs to a workspace hides on Home. */}
                            {connections.length && !home ? (
                                <button
                                    type="button"
                                    onClick={() => dock && openDataTab(dock, "home")}
                                    title={`Data: ${connections.length} connections found in this workspace`}
                                    aria-label={`Data, ${connections.length} connections`}
                                    className="flex h-7 shrink-0 items-center gap-1.5 rounded-lg px-2 text-[12.5px] text-[var(--soft)] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]"
                                >
                                    <Database size={14} strokeWidth={stroke} />
                                    <span className="tabular-nums">{connections.length}</span>
                                </button>
                            ) : null}
                            {home ? null : (
                                <>
                                    <button type="button" className="flex h-7 shrink-0 items-center gap-1.5 rounded-lg bg-white/[0.06] px-2.5 text-[12.5px] transition-colors duration-150 hover:bg-white/[0.1]" style={{ color: p.text }}>
                                        <GitPullRequest size={14} strokeWidth={stroke} style={{ color: p.soft }} />
                                        {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                                    </button>
                                    <IconButton label="Reset the layout" onClick={reset}>
                                        <RotateCcw size={14} strokeWidth={stroke} />
                                    </IconButton>
                                </>
                            )}
                            <IconButton label="Settings (⌘,)" onClick={() => openSettings()}>
                                <Settings size={15} strokeWidth={stroke} />
                            </IconButton>
                        </span>
                    </header>
                    <div ref={stageRef} className="relative isolate min-h-0 flex-1">
                        {/* Apart, the panels keep the gap from the window's edges too; flush, they meet the title bar on a line. */}
                        <div className="absolute inset-0" style={split === "line" ? { borderTop: `1px solid ${p.line}` } : { padding: `0 ${gap}px ${gap}px` }}>
                            <DockviewReact theme={theme} components={components} defaultTabComponent={DockTab} leftHeaderActionsComponent={GroupActions} watermarkComponent={EmptyDock} onReady={onReady} disableFloatingGroups />
                        </div>
                        {/* Home: everything beside the Sidebar. The workspace's tabs wait behind it, as they were. */}
                        {home ? (
                            <div
                                // Above the dock's sashes (z-index 100 and more), which would otherwise take clicks on Home. The stage is
                                // isolated, so menus and dialogs of the window still open above Home.
                                className="absolute z-[1000]"
                                style={
                                    split === "line"
                                        ? { top: 1, bottom: 0, left: beside.left, right: beside.right }
                                        : { top: 0, bottom: gap, left: beside.left + gap, right: beside.right + gap }
                                }
                            >
                                <div
                                    data-demo="home"
                                    data-surface="work"
                                    className="h-full overflow-hidden"
                                    style={{
                                        background: p.work,
                                        borderRadius: split === "line" ? 0 : "var(--theme-panel-radius, 14px)",
                                        boxShadow: split === "line" ? `inset 1px 0 0 ${p.line}` : "var(--theme-depth-panel, inset 0 0 0 1px rgba(255,255,255,0.045))",
                                    }}
                                >
                                    <DashboardView />
                                </div>
                            </div>
                        ) : null}
                    </div>
                </div>
            </div>
            {statusBar ? <StatusBar actions={{ focus: (id) => dock?.getPanel(id)?.api.setActive() }} /> : null}
            <PaletteLayer actions={{ reset, openData: (page) => dock && openDataTab(dock, page) }} />
            <Toast />
        </LookRoot>
    );
}
