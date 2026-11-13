"use client";

import { Fragment, useCallback, useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowLeft, ArrowUp, Braces, Check, ChevronDown, ChevronRight, CircleMinus, FileCode, FileText, GitBranch, GitPullRequest, Mic, Paperclip, Plus, RotateCcw, Search, X } from "lucide-react";
import { DockviewReact, themeAbyssSpaced, type DockviewApi, type DockviewReadyEvent, type DockviewTheme, type IDockviewHeaderActionsProps, type IDockviewPanelHeaderProps, type IDockviewPanelProps, type IWatermarkPanelProps } from "dockview-react";
import "dockview-react/dist/styles/dockview.css";
import {
    agentStateLabels,
    changes,
    checks,
    efforts,
    fileTree,
    hosts,
    models,
    organizations,
    statusGroups,
    terminalCwd,
    terminals,
    workspaces,
    type AgentState,
    type Chat,
    type ChatBlock,
    type ChatMessage,
    type TermLine,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import type { Syntax } from "../shared/highlight";
import { useIde } from "../shared/ide-state";
import { CodeLine, CodeView, MatchText, RichText, baseName, compact, dirName, useDismiss, useSearchInputFocus, type CodeChrome } from "../shared/parts";

// Graphite, with every panel a tab that can be dragged anywhere, as in VS Code.
// Workspaces, each chat, each open file, Changes, Files, Checks, Search and each terminal are all tabs.
// Drag a tab onto another row of tabs to join it. Drag it onto a panel to share it: the middle joins,
// an edge splits the panel in two on that side. Every tab can be closed, and the "+" of any group
// opens a closed one again. The layout is kept across reloads.
// The docking itself is the library Dockview; this file gives it the Graphite look and feeds it our panels.

const p = {
    window: "#161615",
    sheet: "#1E1E1D",
    raised: "#272726",
    menu: "#2A2A29",
    line: "rgba(255,255,255,0.07)",
    tint: "rgba(255,255,255,0.045)",
    press: "rgba(255,255,255,0.075)",
    text: "#EDECEA",
    soft: "#A9A8A4",
    mute: "#908F89",
    faint: "#63625E",
    ink: "#1A1A19",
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

const syntax: Syntax = "vitesse-dark";
const mono = "font-sf-mono";
const stroke = 1.6;
const ease: [number, number, number, number] = [0.2, 0, 0, 1];
// Long secondary text dissolves at its end. No row of three dots.
const fadeRight = "linear-gradient(to right, #000 calc(100% - 28px), transparent)";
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

const LAYOUT_KEY = "testing-ui.v11.layout";

const dockTheme: DockviewTheme = {
    ...themeAbyssSpaced,
    name: "graphite",
    className: "dockview-theme-abyss-spaced dv-graphite",
    gap: 8,
    dndOverlayBorder: "1px solid rgba(237,236,234,0.22)",
};

const dockCss = `
.dockview-theme-abyss-spaced.dv-graphite {
    --dv-group-view-background-color: ${p.window};
    --dv-tabs-and-actions-container-background-color: ${p.sheet};
    --dv-activegroup-visiblepanel-tab-background-color: ${p.press};
    --dv-inactivegroup-visiblepanel-tab-background-color: ${p.press};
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
    --dv-border-radius: 14px;
    --dv-tab-border-radius: 8px;
    --dv-tab-font-size: 13px;
    --dv-tabs-and-actions-container-font-size: 13px;
    --dv-tabs-and-actions-container-height: 44px;
    --dv-tab-margin-block: 8px;
    --dv-tab-margin-inline: 1px;
    --dv-floating-group-border: none;
    padding: 0;
    background: transparent;
}
.dv-graphite .dv-groupview { box-shadow: inset 0 0 0 1px rgba(255,255,255,0.045); overflow: hidden; }
.dv-graphite .dv-tab { padding: 0; transition: background-color 150ms, color 150ms; }
.dv-graphite .dv-tab.dv-inactive-tab:hover { background-color: ${p.tint}; color: ${p.text}; }
.dv-graphite .dv-tab:focus-visible::after, .dv-graphite .dv-tab:has(:focus-visible)::after { outline: none !important; }
.dv-graphite .dv-tab .dock-close { display: flex; opacity: 0; }
.dv-graphite .dv-tab.dv-active-tab .dock-close, .dv-graphite .dv-tab:hover .dock-close, .dv-graphite .dock-close:focus-visible { opacity: 1; }
.dv-graphite .dv-drop-target-selection { border-radius: 12px; }
.dv-graphite .dv-content-container { color: ${p.text}; }
`;

type Kind = "workspaces" | "chat" | "file" | "changes" | "files" | "checks" | "search" | "terminal";
type PanelParams = { kind: Kind; id?: string };

// ponytail: one module-level note of which group asked for a new chat. A field in the shared state if two docks ever live at once.
let newChatGroup: string | null = null;

type PanelDef = { id: string; component: Kind; title: string; params: PanelParams };

/** Every panel that can exist, apart from files. A panel with no tab is a closed one, and the "+" menu offers it. */
function allPanels(chats: Chat[]): PanelDef[] {
    const fixed = (id: "workspaces" | "changes" | "files" | "checks" | "search", title: string): PanelDef => ({ id, component: id, title, params: { kind: id } });
    return [
        fixed("workspaces", "Workspaces"),
        ...chats.map((chat): PanelDef => ({ id: `chat:${chat.id}`, component: "chat", title: chat.title, params: { kind: "chat", id: chat.id } })),
        fixed("changes", "Changes"),
        fixed("files", "Files"),
        fixed("checks", "Checks"),
        fixed("search", "Search"),
        ...terminals.map((terminal): PanelDef => ({ id: `term:${terminal.id}`, component: "terminal", title: terminal.title, params: { kind: "terminal", id: terminal.id } })),
    ];
}

/** The first layout, and the one "Reset the layout" returns to: workspaces, chats, tools, terminals. */
function buildDefault(dock: DockviewApi, chats: Chat[]) {
    const defs = new Map(allPanels(chats).map((def) => [def.id, def]));
    const add = (id: string, rest: { position?: { referencePanel: string; direction?: "left" | "right" | "below" }; initialWidth?: number; initialHeight?: number; inactive?: boolean }) => {
        const def = defs.get(id);
        if (def) dock.addPanel<PanelParams>({ ...def, ...rest });
    };
    const first = `chat:${chats[0].id}`;
    chats.forEach((chat, index) => add(`chat:${chat.id}`, index === 0 ? {} : { position: { referencePanel: first }, inactive: true }));
    add("workspaces", { position: { referencePanel: first, direction: "left" }, initialWidth: 272 });
    add("changes", { position: { referencePanel: first, direction: "right" }, initialWidth: 470 });
    for (const id of ["files", "checks", "search"]) add(id, { position: { referencePanel: "changes" }, inactive: true });
    const firstTerminal = `term:${terminals[0].id}`;
    terminals.forEach((terminal, index) => add(`term:${terminal.id}`, index === 0 ? { position: { referencePanel: "changes", direction: "below" }, initialHeight: 250 } : { position: { referencePanel: firstTerminal }, inactive: true }));
    dock.getPanel(first)?.api.setActive();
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

/** The state of an agent, as one small mark. Apricot is kept for the agent that waits for the owner. */
function StateMark({ state }: { state: AgentState }) {
    const label = agentStateLabels[state];
    if (state === "idle") return null;
    if (state === "working") return <Working label={label} />;
    const color = state === "needs-you" ? p.apricot : state === "error" ? p.red : p.text;
    return <span role="img" aria-label={label} title={label} className="size-[7px] shrink-0 rounded-full" style={{ background: color, boxShadow: state === "needs-you" ? "0 0 0 3px rgba(242,166,90,0.16)" : undefined }} />;
}

/** Once the owner has answered, nothing waits for him any more, so the apricot leaves the screen. */
function settled(state: AgentState, answered: boolean): AgentState {
    return state === "needs-you" && answered ? "idle" : state;
}

function Counts({ added, removed, colored = false, className = "text-[12px]" }: { added: number | string; removed: number | string; colored?: boolean; className?: string }) {
    return (
        <span className={`shrink-0 whitespace-nowrap tabular-nums ${className}`} style={{ color: p.mute }}>
            <span style={{ color: colored ? p.green : undefined }}>+{added}</span>
            <span className="ml-1.5" style={{ color: colored ? p.red : undefined }}>
                {"−"}
                {removed}
            </span>
        </span>
    );
}

function FileGlyph({ path, size = 15 }: { path: string; size?: number }) {
    const Icon = path.endsWith(".json") ? Braces : path.endsWith(".md") ? FileText : FileCode;
    return <Icon size={size} strokeWidth={1.5} className="shrink-0" style={{ color: p.mute }} aria-hidden />;
}

// Workspaces -----------------------------------------------------------------------------------

function WorkspacesPanel() {
    const { workspace, selectWorkspace, approval } = useIde();
    const [folded, setFolded] = useState<Set<string>>(new Set(["done"]));
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    const fold = (id: string) =>
        setFolded((set) => {
            const next = new Set(set);
            if (next.has(id)) next.delete(id);
            else next.add(id);
            return next;
        });

    return (
        <div className="flex h-full flex-col">
            <nav className="min-h-0 flex-1 overflow-y-auto px-2 pb-3" aria-label="Workspaces">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !folded.has(group.id);
                    return (
                        <section key={group.id} className="mt-4 first:mt-0">
                            <button type="button" onClick={() => fold(group.id)} aria-expanded={open} className="group flex h-7 w-full items-center gap-2 rounded-lg px-3 text-left text-[12.5px] text-[var(--mute)] transition-colors duration-150 hover:text-[var(--text)]">
                                {group.label}
                                <span className="tabular-nums" style={{ color: p.faint }}>
                                    {rows.length}
                                </span>
                                <ChevronRight size={14} strokeWidth={stroke} className={`ml-auto transition-[transform,opacity] duration-150 ${open ? "rotate-90 opacity-0 group-hover:opacity-100 group-focus-visible:opacity-100" : ""}`} />
                            </button>
                            {open
                                ? rows.map((row) => {
                                      const selected = row.id === workspace.id;
                                      const state = settled(row.agent, approval !== "pending");
                                      const speaks = state === "needs-you" || state === "error" || state === "unread";
                                      return (
                                          <button
                                              key={row.id}
                                              type="button"
                                              onClick={() => selectWorkspace(row.id)}
                                              aria-current={selected ? "true" : undefined}
                                              className={`mt-0.5 block w-full rounded-[10px] px-3 pb-2 pt-[7px] text-left transition-colors duration-150 ${selected ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                                          >
                                              <span className="flex items-center gap-2.5">
                                                  <span className="min-w-0 flex-1 truncate text-[13px] leading-5" style={{ color: selected || speaks ? p.text : p.soft, fontWeight: selected ? 500 : 400 }}>
                                                      {row.title}
                                                  </span>
                                                  <StateMark state={state} />
                                              </span>
                                              <span className="mt-px flex items-center gap-2 text-[12px] leading-[18px]" style={{ color: selected ? p.soft : p.mute }}>
                                                  {row.host !== "home" ? (
                                                      <span className="shrink-0 rounded-[5px] px-1.5 text-[11px]" style={{ background: p.tint, color: p.soft }}>
                                                          {hosts[row.host].name}
                                                      </span>
                                                  ) : null}
                                                  <span className="min-w-0 flex-1 overflow-hidden whitespace-nowrap" style={{ maskImage: fadeRight, WebkitMaskImage: fadeRight }}>
                                                      {row.preview}
                                                  </span>
                                                  <Counts added={compact(row.added)} removed={compact(row.removed)} className="text-[11.5px]" />
                                              </span>
                                          </button>
                                      );
                                  })
                                : null}
                        </section>
                    );
                })}
            </nav>
            <div className="shrink-0 px-2 pb-2">
                <button type="button" title={`${org.account}, 5-hour window`} className="flex h-10 w-full items-center gap-2.5 rounded-[10px] px-3 text-left transition-colors duration-150 hover:bg-[var(--tint)]">
                    <span className="flex size-6 shrink-0 items-center justify-center rounded-[7px] text-[11.5px] font-medium" style={{ background: p.press, color: p.text }}>
                        {org.initial}
                    </span>
                    <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: p.soft }}>
                        {org.name}
                    </span>
                    <span className="text-[12px] tabular-nums" style={{ color: p.mute }}>
                        {org.usage}% used
                    </span>
                </button>
            </div>
        </div>
    );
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
    const open = openTools.has(id);
    const only = block.calls.length === 1 ? block.calls[0] : null;
    return (
        <div>
            <button
                type="button"
                onClick={() => toggleTools(id)}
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
            <div className="flex max-w-[720px] items-center gap-4 rounded-[10px] px-3 py-2" style={{ background: "rgba(255,255,255,0.03)" }}>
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
                <button type="button" onClick={() => answerApproval("allowed")} className="h-[30px] rounded-[8px] px-3.5 text-[13px] font-medium transition-colors duration-150 hover:bg-white" style={{ background: p.text, color: p.ink }}>
                    Allow
                </button>
                <button type="button" onClick={() => answerApproval("always")} className="h-[30px] rounded-[8px] bg-white/[0.08] px-3 text-[13px] transition-colors duration-150 hover:bg-white/[0.13]" style={{ color: p.text }}>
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
    if (block.type === "text") {
        return (
            <RichText
                text={block.text}
                className="space-y-2.5 text-[13.5px] leading-[1.6]"
                codeClassName={`whitespace-nowrap rounded-[5px] bg-white/[0.07] px-[5px] py-[2px] ${mono} text-[0.87em]`}
                linkClassName="cursor-pointer rounded-sm font-medium underline decoration-white/25 decoration-1 underline-offset-4 transition-colors duration-150 hover:decoration-white/70"
                boldClassName="font-medium"
                bulletClassName="text-[var(--faint)]"
                listClassName="space-y-1.5"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <p className="text-[13px] leading-[1.55]" style={{ color: p.mute }}>
                <span style={{ color: p.soft }}>Thought for {block.seconds}s.</span> {block.text}
            </p>
        );
    }
    if (block.type === "tools") return <ToolGroup block={block} id={id} />;
    return <Approval block={block} />;
}

function Message({ message, model }: { message: ChatMessage; model: string }) {
    if (message.role === "user") {
        return (
            <div className="flex flex-col items-end">
                <div className="max-w-[80%] rounded-[14px] px-3.5 py-2" style={{ background: p.raised }}>
                    {message.blocks.map((block, index) =>
                        block.type === "text" ? <RichText key={index} text={block.text} className="text-[13.5px] leading-[1.55]" codeClassName={`whitespace-nowrap rounded-[5px] bg-white/[0.08] px-[5px] py-[2px] ${mono} text-[0.87em]`} /> : null,
                    )}
                </div>
                <span className="mt-1 pr-1 text-[11.5px] tabular-nums" style={{ color: p.mute }}>
                    {message.time}
                </span>
            </div>
        );
    }
    return (
        <div className="space-y-3">
            {message.blocks.map((block, index) => (
                <Block key={index} block={block} id={`${message.id}-${index}`} />
            ))}
            <p className="text-[11.5px] tabular-nums" style={{ color: p.mute }}>
                {model} at {message.time}
                {message.seconds ? `, worked for ${message.seconds}s` : ""}
            </p>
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
                        <Message key={message.id} message={message} model={chat.model} />
                    ))}
                    {chat.state === "working" ? (
                        <div className="flex items-center gap-2.5 text-[13px]" style={{ color: p.soft }} role="status">
                            <Working label="Working" />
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
    const [draft, setDraft] = useState("");
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const [menuLeft, setMenuLeft] = useState(0);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const ready = draft.trim().length > 0;
    const send = () => {
        if (!ready) return;
        sendTo(chat.id, draft);
        setDraft("");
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
                className="relative rounded-[14px] shadow-[0_0_0_1px_rgba(255,255,255,0.05),0_20px_40px_-28px_rgba(8,8,6,0.9)] transition-shadow duration-150 focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.16),0_20px_40px_-28px_rgba(8,8,6,0.9)]"
                style={{ background: p.raised }}
            >
                <textarea
                    value={draft}
                    onChange={(event) => setDraft(event.target.value)}
                    onKeyDown={(event) => {
                        if (event.key === "Enter" && !event.shiftKey) {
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
    const { canGoBack, goBack } = useIde();
    const path = params.id ?? "";
    const parts = path.split("/");
    return (
        <div className="@container flex h-full flex-col">
            <div className="flex h-8 shrink-0 items-center gap-2 pl-3 pr-5 text-[12.5px]">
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
                <span className="ml-auto hidden shrink-0 pl-4 text-[12px] @[620px]:block" style={{ color: p.mute }}>
                    Hold {"⌘"} and click a name to open its definition
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                <CodeView path={path} syntax={syntax} chrome={codeChrome} className={`${mono} text-[12.5px] leading-[20px]`} gutterWidth={58} padTop={6} />
            </div>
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
    return (
        <div className="h-full overflow-y-auto px-2 pb-4">
            <Tree nodes={fileTree} depth={0} />
        </div>
    );
}

function ChangesPanel() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    const fade = "linear-gradient(to right, #000 calc(100% - 40px), transparent)";
    return (
        <div className="flex h-full flex-col">
            <div className="shrink-0 px-2 pb-2.5">
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            aria-current={selected ? "true" : undefined}
                            className={`flex h-8 w-full items-center gap-2 rounded-lg px-3 text-left text-[13px] transition-colors duration-150 ${selected ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                        >
                            <FileGlyph path={item.path} />
                            <span className="shrink-0" style={{ color: selected ? p.text : p.soft }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 flex-1 truncate text-[12px]" style={{ color: p.mute }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} colored />
                        </button>
                    );
                })}
            </div>
            <div className={`min-h-0 flex-1 overflow-auto ${mono} text-[12.5px] leading-[20px] [scrollbar-width:none]`} style={{ maskImage: fade, WebkitMaskImage: fade }}>
                <div className="min-w-max pb-8">
                    {change.diff.map((line, index) => {
                        if (line.kind === "hunk") {
                            // The raw "@@ -6,10 +6,14 @@" says nothing to a reader. The name of the place does.
                            const place = line.text.replace(/^@@.*?@@\s*/, "");
                            return (
                                <div key={index} className={`whitespace-pre pl-5 pr-10 ${index === 0 ? "pb-1.5" : "pb-1.5 pt-4"}`} style={{ color: p.mute }}>
                                    {place || `From line ${change.diff[index + 1]?.newLine ?? 1}`}
                                </div>
                            );
                        }
                        const tone = line.kind === "add" ? p.green : line.kind === "del" ? p.red : undefined;
                        return (
                            <button
                                key={index}
                                type="button"
                                onClick={() => openFile(change.path, line.newLine)}
                                title={line.newLine ? `Open at line ${line.newLine}` : "Open the file"}
                                className="flex w-full whitespace-pre text-left transition-shadow duration-100 hover:shadow-[inset_0_0_0_999px_rgba(255,255,255,0.04)]"
                                style={{ background: line.kind === "add" ? "rgba(123,197,143,0.085)" : line.kind === "del" ? "rgba(229,133,123,0.09)" : undefined }}
                            >
                                <span className="w-[46px] shrink-0 select-none text-right tabular-nums" style={{ color: tone ?? p.faint, opacity: tone ? 0.6 : 1 }}>
                                    {line.newLine ?? line.oldLine}
                                </span>
                                <span className="w-7 shrink-0 select-none text-center" style={{ color: tone }}>
                                    {line.kind === "add" ? "+" : line.kind === "del" ? "−" : ""}
                                </span>
                                <span className="pr-12">
                                    <CodeLine text={line.text} path={change.path} syntax={syntax} />
                                </span>
                            </button>
                        );
                    })}
                </div>
            </div>
        </div>
    );
}

function ChecksPanel() {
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
                    {results.length ? `${resultCount} results in ${results.length} files` : query.trim().length < 2 ? "Type two letters or more." : "Nothing found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-4">
                {results.map((file) => (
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
                                <span className={`w-[15px] shrink-0 text-right ${mono} text-[11.5px] tabular-nums`} style={{ color: p.faint }}>
                                    {match.line}
                                </span>
                                <span className={`truncate ${mono} text-[12px]`} style={{ color: p.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-white/[0.14] text-[var(--text)]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

// A terminal -----------------------------------------------------------------------------------

const termColor: Record<TermLine["kind"], string> = { prompt: p.text, out: p.soft, ok: p.soft, err: p.red, dim: p.mute, head: p.text };

function TerminalPanel({ params }: IDockviewPanelProps<PanelParams>) {
    const terminal = terminals.find((item) => item.id === params.id) ?? terminals[0];
    const ref = useRef<HTMLDivElement>(null);
    // A terminal shows its last line, where the caret is.
    useEffect(() => {
        const element = ref.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [terminal.id]);
    const prompt = (
        <>
            <span style={{ color: p.mute }}>{terminalCwd}</span>
            <span style={{ color: p.faint }}> {"❯"} </span>
        </>
    );
    return (
        <div ref={ref} className={`h-full overflow-y-auto px-5 pb-4 ${mono} text-[12.5px] leading-[20px]`} style={{ maskImage: fadeTop, WebkitMaskImage: fadeTop }}>
            {terminal.lines.map((line, index) =>
                line.kind === "prompt" ? (
                    <div key={index} className="mt-2 whitespace-pre-wrap break-words first:mt-0">
                        {prompt}
                        <span style={{ color: termColor.prompt }}>{line.text}</span>
                    </div>
                ) : (
                    <div key={index} className="min-h-[20px] whitespace-pre-wrap break-words" style={{ color: termColor[line.kind] }}>
                        {line.text.split("✔").map((piece, pieceIndex) => (
                            <Fragment key={pieceIndex}>
                                {pieceIndex > 0 ? <span style={{ color: p.green }}>{"✔"}</span> : null}
                                {piece}
                            </Fragment>
                        ))}
                    </div>
                ),
            )}
            <div className="mt-2">
                {prompt}
                <span className="ide-caret inline-block h-[15px] w-[7px] translate-y-[3px] rounded-[1px]" style={{ background: p.soft }} />
            </div>
        </div>
    );
}

// Tabs -------------------------------------------------------------------------------------------

/** One tab: a name, the one small thing worth knowing about it, and a way to close it. A double click gives its panel the whole window, and back. */
function DockTab({ api, containerApi, params }: IDockviewPanelHeaderProps<PanelParams>) {
    const { chats, approval } = useIde();
    const { kind, id } = params;
    const passed = checks.filter((check) => check.state === "passed").length;
    const chat = kind === "chat" ? chats.find((item) => item.id === id) : undefined;
    const terminal = kind === "terminal" ? terminals.find((item) => item.id === id) : undefined;
    const aside = kind === "changes" ? String(changes.length) : kind === "checks" ? `${passed}/${checks.length}` : terminal ? hosts[terminal.host].name : null;
    return (
        <div
            className="flex h-full items-center gap-2 px-2.5 text-[13px]"
            data-shot={kind === "files" || kind === "checks" ? kind : undefined}
            title={kind === "file" ? id : undefined}
            onDoubleClick={() => (containerApi.hasMaximizedGroup() ? containerApi.exitMaximizedGroup() : api.maximize())}
            onAuxClick={(event) => {
                if (event.button === 1) api.close();
            }}
        >
            {kind === "file" && id ? <FileGlyph path={id} size={14} /> : null}
            <span className={terminal ? `${mono} text-[12.5px]` : ""}>{chat?.title ?? api.title}</span>
            {aside ? (
                <span className="-ml-0.5 text-[12px] tabular-nums" style={{ color: p.mute }}>
                    {aside}
                </span>
            ) : null}
            {chat ? <StateMark state={settled(chat.state, approval !== "pending")} /> : null}
            <button type="button" aria-label={`Close ${chat?.title ?? api.title}`} title="Close" onClick={() => api.close()} onDoubleClick={(event) => event.stopPropagation()} className="dock-close -mr-1.5 size-5 items-center justify-center rounded-md text-[var(--mute)] transition-colors duration-150 hover:bg-white/[0.08] hover:text-[var(--text)]">
                <X size={13} strokeWidth={stroke} />
            </button>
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

/** After the tabs of every group: a "+" that starts a new chat here, or opens a tab that was closed. */
function GroupActions({ containerApi, group }: IDockviewHeaderActionsProps) {
    const { chats, newChat } = useIde();
    const [menu, setMenu] = useState<{ anchor: DOMRect; closed: PanelDef[] } | null>(null);
    return (
        <div className="flex h-full items-center pl-1">
            <button
                type="button"
                aria-label="New tab"
                title="New chat, or open a closed tab"
                aria-haspopup="menu"
                aria-expanded={menu !== null}
                onClick={(event) => setMenu(menu ? null : { anchor: event.currentTarget.getBoundingClientRect(), closed: allPanels(chats).filter((def) => !containerApi.getPanel(def.id)) })}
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
    const { chats } = useIde();
    return (
        <div className="flex h-full flex-col items-center justify-center gap-4 text-center">
            <p className="text-[14px]" style={{ color: p.soft }}>
                Every tab is closed.
            </p>
            <button type="button" onClick={() => buildDefault(containerApi, chats)} className="h-8 rounded-[9px] px-3.5 text-[13px] font-medium transition-colors duration-150 hover:bg-white" style={{ background: p.text, color: p.ink }}>
                Open the usual layout
            </button>
        </div>
    );
}

const components = {
    workspaces: WorkspacesPanel,
    chat: ChatPanel,
    file: FilePanel,
    changes: ChangesPanel,
    files: FilesPanel,
    checks: ChecksPanel,
    search: SearchPanel,
    terminal: TerminalPanel,
};

// The window -------------------------------------------------------------------------------------

export default function GraphiteDock() {
    const { workspace, chats, chat, openFiles, activeFile, openKey, searchFocusKey, selectChat, closeFile } = useIde();
    const [dock, setDock] = useState<DockviewApi | null>(null);
    // The docking library calls back outside React, so it reads the newest state from here.
    // `known` holds the chats that already had their tab once: a chat whose tab was closed must not come back by itself.
    const latest = useRef({ chats, openFiles, chatId: chat.id, selectChat, closeFile, mounted: true, rebuilding: false, known: new Set(chats.map((item) => item.id)) });
    Object.assign(latest.current, { chats, openFiles, chatId: chat.id, selectChat, closeFile });

    /** Makes the tabs match the state: a tab for each new chat and each open file, and none for a file that was closed. */
    const sync = useCallback((api: DockviewApi) => {
        const state = latest.current;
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
            const stale = (panel.id.startsWith("file:") && !state.openFiles.includes(panel.id.slice(5))) || (panel.id.startsWith("chat:") && !state.chats.some((item) => `chat:${item.id}` === panel.id));
            if (stale) panel.api.close();
        }
    }, []);

    const onReady = (event: DockviewReadyEvent) => {
        const api = event.api;
        const state = latest.current;
        let restored = false;
        try {
            const saved = localStorage.getItem(LAYOUT_KEY);
            if (saved) {
                api.fromJSON(JSON.parse(saved));
                restored = true;
                // A file whose tab was closed before the reload stays closed.
                for (const path of state.openFiles) if (!api.getPanel(`file:${path}`)) state.closeFile(path);
                state.openFiles = state.openFiles.filter((path) => api.getPanel(`file:${path}`));
            }
        } catch (error) {
            console.warn("The saved layout could not be read, so the first layout is used.", error);
        }
        if (!restored) {
            api.clear();
            buildDefault(api, state.chats);
        }
        sync(api);
        api.onDidLayoutChange(() => {
            if (!state.rebuilding) localStorage.setItem(LAYOUT_KEY, JSON.stringify(api.toJSON()));
        });
        api.onDidActivePanelChange(({ panel }) => {
            if (panel?.id.startsWith("chat:")) state.selectChat(panel.id.slice(5));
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

    useEffect(() => {
        if (dock) sync(dock);
    }, [dock, chats, openFiles, sync]);

    // A file was asked for (a link in the chat, the tree, a search result, a diff line): its tab comes forward.
    useEffect(() => {
        if (dock && openKey > 0 && activeFile) dock.getPanel(`file:${activeFile}`)?.api.setActive();
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [dock, openKey]);

    // Cmd-Shift-F brings the search tab forward, wherever it was dragged.
    useEffect(() => {
        if (dock && searchFocusKey > 0) dock.getPanel("search")?.api.setActive();
    }, [dock, searchFocusKey]);

    // Cmd-B, Cmd-Alt-B and Cmd-J hide and show the group that holds the workspaces, the changes, and the first terminal.
    useEffect(() => {
        if (!dock) return;
        const toggle = (id: string) => {
            const group = dock.getPanel(id)?.group;
            if (group) group.api.setVisible(!group.api.isVisible);
        };
        const onKey = (event: KeyboardEvent) => {
            if (!(event.metaKey || event.ctrlKey) || event.shiftKey) return;
            if (event.code === "KeyB" && event.altKey) toggle("changes");
            else if (event.code === "KeyB") toggle("workspaces");
            else if (event.code === "KeyJ") toggle(`term:${terminals[0].id}`);
            else return;
            event.preventDefault();
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [dock]);

    const reset = () => {
        if (!dock) return;
        const state = latest.current;
        state.rebuilding = true;
        dock.clear();
        buildDefault(dock, state.chats);
        state.chats.forEach((item) => state.known.add(item.id));
        sync(dock);
        state.rebuilding = false;
        localStorage.setItem(LAYOUT_KEY, JSON.stringify(dock.toJSON()));
    };

    return (
        <div
            id="v11-root"
            className="flex h-[100dvh] min-w-[1180px] flex-col overflow-hidden font-system text-[13px] [&_button:focus-visible]:outline-2 [&_button:focus-visible]:outline-offset-1 [&_button:focus-visible]:outline-[var(--focus)]"
            style={{ ...cssVars, background: p.window, color: p.text }}
        >
            <style>{dockCss}</style>
            <header className="flex h-11 shrink-0 items-center gap-3 pl-5 pr-3">
                <Lights />
                <h1 className="ml-3 shrink-0 text-[14px] font-semibold tracking-[-0.01em]">{workspace.title}</h1>
                <span className="flex min-w-0 items-center gap-1.5 text-[12.5px]" style={{ color: p.mute }}>
                    <GitBranch size={13} strokeWidth={stroke} className="shrink-0" />
                    <span className="truncate">{workspace.branch}</span>
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-1.5">
                    <button type="button" className="flex h-7 shrink-0 items-center gap-1.5 rounded-lg bg-white/[0.06] px-2.5 text-[12.5px] transition-colors duration-150 hover:bg-white/[0.1]" style={{ color: p.text }}>
                        <GitPullRequest size={14} strokeWidth={stroke} style={{ color: p.soft }} />
                        {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                    </button>
                    <IconButton label="Reset the layout" onClick={reset}>
                        <RotateCcw size={14} strokeWidth={stroke} />
                    </IconButton>
                </span>
            </header>
            <div className="relative min-h-0 flex-1">
                <div className="absolute inset-0 px-2 pb-2">
                    <DockviewReact theme={dockTheme} components={components} defaultTabComponent={DockTab} leftHeaderActionsComponent={GroupActions} watermarkComponent={EmptyDock} onReady={onReady} disableFloatingGroups />
                </div>
            </div>
        </div>
    );
}
