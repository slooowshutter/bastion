"use client";

import { useEffect, useRef, useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowUp, Check, ChevronDown, ChevronLeft, ChevronRight, ChevronUp, Folder, FolderOpen, GitBranch, Mic, Minus, PanelLeft, PanelRight, Paperclip, Plus, Search, X } from "lucide-react";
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
    type ChatBlock,
    type ChatMessage,
    type DiffLine,
    type TermLine,
    type ToolCall,
    type TreeNode,
    type Workspace,
} from "../shared/data";
import type { Syntax } from "../shared/highlight";
import { FileIcon } from "../shared/icons";
import { useIde, type SideTab } from "../shared/ide-state";
import { Sash, usePanels, useStored } from "../shared/kit";
import { CodeLine, CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeChrome } from "../shared/parts";

// Porcelain: a bright, native Mac window in the spirit of Things 3 and Apple Notes.
// The chat is a page of text in one narrow column, and the workspace title sits on that same column.
// Around it: a source list on window material, and a white inspector behind one hairline.
// Blue is the accent. Orange appears only where an agent waits for you. Green and red belong to diffs and failures.

const p = {
    // Surfaces
    mist: "#F2F2F4",
    white: "#FFFFFF",
    raised: "#F5F5F7",
    line: "rgba(0,0,0,0.08)",
    // Text
    ink: "#1D1D1F",
    soft: "#68686D",
    mute: "#A1A1A6",
    // Signals, each with one job
    blue: "#2870EE",
    orange: "#F28C28",
    green: "#2DA44E",
    red: "#E5484D",
    // The same signals, tuned for small text and for tints behind text
    greenText: "#1A7F37",
    redText: "#C62D32",
    blueTint: "rgba(40,112,238,0.12)",
    greenTint: "rgba(45,164,78,0.11)",
    redTint: "rgba(229,72,77,0.09)",
    // Neutral selection and hover, for everything that is not the source list
    pill: "rgba(0,0,0,0.055)",
    // Shadows carry a little navy, so they read as air and not as dirt
    cardShadow: "0 0 0 0.5px rgba(27,39,71,0.05), 0 1px 2px rgba(27,39,71,0.05), 0 10px 28px -10px rgba(27,39,71,0.14)",
    popShadow: "0 0 0 0.5px rgba(27,39,71,0.14), 0 2px 6px rgba(27,39,71,0.06), 0 16px 40px -8px rgba(27,39,71,0.24)",
    waitShadow: "0 1px 2px rgba(242,140,40,0.10), 0 12px 30px -12px rgba(242,140,40,0.38)",
};

const cssVars = {
    "--ink": p.ink,
    "--soft": p.soft,
    "--mute": p.mute,
    "--line": p.line,
    "--blue": p.blue,
    "--hover": "rgba(0,0,0,0.045)",
    "--press": "rgba(0,0,0,0.085)",
    "--focus": "rgba(40,112,238,0.5)",
    "--sb-thumb": "rgba(0,0,0,0.16)",
    "--selection": "rgba(40,112,238,0.2)",
    "--composer-shadow": p.cardShadow,
    "--composer-focus": `0 0 0 3.5px rgba(40,112,238,0.16), ${p.cardShadow}`,
} as React.CSSProperties;

// The few rules that Tailwind classes cannot reach: the Mac spinner, and the rows and the hover card inside the shared CodeView.
const localCss = `
@keyframes v07-spin { to { transform: rotate(360deg); } }
.v07-spin { animation: v07-spin 0.9s steps(8, end) infinite; }
@media (prefers-reduced-motion: reduce) { .v07-spin { animation: none; } }
.v07-code > div.flex { border-radius: 6px; }
.v07-code > div.fixed { border-radius: 10px; padding: 8px 12px; box-shadow: ${p.popShadow} !important; }
`;

const syntax: Syntax = "github-light-default";

const codeChrome: CodeChrome = {
    gutter: "#B7B7BC",
    gutterActive: p.soft,
    activeLine: "rgba(40,112,238,0.06)",
    indentGuide: "rgba(0,0,0,0.05)",
    flash: "rgba(40,112,238,0.22)",
    link: p.blue,
    hoverBg: p.white,
    hoverBorder: "rgba(0,0,0,0.06)",
    hoverFg: p.ink,
};

// The chat column, and the room that every panel may take.
const column = 544;
const sizes = {
    sidebar: { initial: 264, min: 224, max: 380 },
    tools: { initial: 456, min: 360, max: 640 },
    terminal: { initial: 296, min: 160, max: 520 },
};

const ring = "focus-visible:[outline:3px_solid_var(--focus)] focus-visible:[outline-offset:1px]";
const ease = [0.2, 0.8, 0.2, 1] as const;

// Small parts -------------------------------------------------------------------------------

function TrafficLights() {
    return (
        <span className="flex shrink-0 items-center gap-2" aria-hidden>
            {["#ff5f57", "#febc2e", "#28c840"].map((color) => (
                <span key={color} className="size-3 rounded-full" style={{ background: color, boxShadow: "inset 0 0 0 0.5px rgba(0,0,0,0.14)" }} />
            ))}
        </span>
    );
}

function IconButton({ label, onClick, children, className = "" }: { label: string; onClick?: () => void; children: React.ReactNode; className?: string }) {
    return (
        <button type="button" onClick={onClick} aria-label={label} title={label} className={`flex size-7 shrink-0 items-center justify-center rounded-[8px] text-[var(--soft)] hover:bg-[var(--hover)] hover:text-[var(--ink)] active:bg-[var(--press)] ${ring} ${className}`}>
            {children}
        </button>
    );
}

/** The Mac activity indicator: eight spokes that turn in steps. */
function Spinner({ size = 14, color = p.soft }: { size?: number; color?: string }) {
    return (
        <svg width={size} height={size} viewBox="0 0 16 16" className="v07-spin shrink-0" aria-hidden>
            {Array.from({ length: 8 }, (_, index) => (
                <rect key={index} x="7.05" y="1.2" width="1.9" height="4.3" rx="0.95" fill={color} opacity={0.18 + (index / 7) * 0.72} transform={`rotate(${index * 45} 8 8)`} />
            ))}
        </svg>
    );
}

/** A small ring that fills, like the project circle of Things. */
function Ring({ value, size, color, width = 2 }: { value: number; size: number; color: string; width?: number }) {
    const radius = (size - width) / 2;
    const around = 2 * Math.PI * radius;
    return (
        <svg width={size} height={size} className="shrink-0 -rotate-90" aria-hidden>
            <circle cx={size / 2} cy={size / 2} r={radius} fill="none" stroke="rgba(0,0,0,0.09)" strokeWidth={width} />
            <circle cx={size / 2} cy={size / 2} r={radius} fill="none" stroke={color} strokeWidth={width} strokeLinecap="round" strokeDasharray={`${around * value} ${around}`} />
        </svg>
    );
}

/** What an agent is doing. Nothing when it is idle; the only orange in the window when it waits for you. */
function AgentMark({ state }: { state: AgentState }) {
    const label = agentStateLabels[state];
    if (state === "idle") return null;
    if (state === "working") {
        return (
            <span role="img" aria-label={label} title={label} className="flex">
                <Spinner size={13} />
            </span>
        );
    }
    if (state === "error") {
        return (
            <svg role="img" aria-label={label} width="13" height="13" viewBox="0 0 16 16" className="shrink-0">
                <title>{label}</title>
                <circle cx="8" cy="8" r="7.5" fill={p.red} />
                <path d="M8 4.3v4.6" stroke="#fff" strokeWidth="1.8" strokeLinecap="round" />
                <circle cx="8" cy="11.5" r="1.05" fill="#fff" />
            </svg>
        );
    }
    const color = state === "needs-you" ? p.orange : p.blue;
    return <span role="img" aria-label={label} title={label} className="size-2 shrink-0 rounded-full" style={{ background: color, boxShadow: state === "needs-you" ? "0 0 0 3px rgba(242,140,40,0.2)" : undefined }} />;
}

/** Line counts in rounded figures. Grey in lists; green and red only where the diff is the subject. */
function Counts({ added, removed, colored = false, className = "" }: { added: number | string; removed: number | string; colored?: boolean; className?: string }) {
    return (
        <span className={`shrink-0 whitespace-nowrap font-rounded tabular-nums ${className}`} style={{ color: p.soft }}>
            <span style={{ color: colored ? p.greenText : undefined }}>+{added}</span> <span style={{ color: colored ? p.redText : undefined }}>{"−"}{removed}</span>
        </span>
    );
}

// Left: the source list ---------------------------------------------------------------------

function WorkspaceRow({ row, selected, onSelect }: { row: Workspace; selected: boolean; onSelect: () => void }) {
    const speaks = row.agent === "needs-you" || row.agent === "error" || row.agent === "unread";
    return (
        <button
            type="button"
            onClick={onSelect}
            aria-current={selected}
            title={row.preview}
            className={`block w-full rounded-[9px] px-2 py-[6px] text-left ${selected ? "" : "hover:bg-[var(--hover)]"} ${ring}`}
            style={{ background: selected ? p.blueTint : undefined }}
        >
            <span className="flex h-5 items-center gap-2">
                <span className="flex w-4 shrink-0 items-center justify-center">
                    <AgentMark state={row.agent} />
                </span>
                <span className="min-w-0 flex-1 truncate text-[13.5px]" style={{ fontWeight: selected || speaks ? 600 : 500 }}>
                    {row.title}
                </span>
                <Counts added={compact(row.added)} removed={compact(row.removed)} className="text-[11.5px]" />
            </span>
            <span className="mt-0.5 flex h-[18px] items-center gap-2 pl-6 text-[12.5px]" style={{ color: p.soft }}>
                <span className="min-w-0 flex-1 truncate">{row.preview}</span>
                {row.host !== "home" ? <span className="shrink-0 text-[11.5px]">{hosts[row.host].name}</span> : null}
            </span>
        </button>
    );
}

function Sidebar({ width, setWidth, fold }: { width: number; setWidth: (value: number) => void; fold: () => void }) {
    const { workspace, selectWorkspace } = useIde();
    const [folded, setFolded] = useState<Set<string>>(new Set(["done"]));
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    const toggle = (id: string) =>
        setFolded((set) => {
            const next = new Set(set);
            if (next.has(id)) next.delete(id);
            else next.add(id);
            return next;
        });

    return (
        <aside
            className="relative flex shrink-0 flex-col"
            style={{ width, background: `radial-gradient(130% 55% at 0% 0%, rgba(40,112,238,0.055), transparent 62%), ${p.mist}`, boxShadow: `inset -1px 0 0 rgba(0,0,0,0.06)` }}
            aria-label="Workspaces"
        >
            <div className="flex h-[52px] shrink-0 items-center pl-5 pr-3">
                <TrafficLights />
                <IconButton label="Hide the workspaces (Cmd-B)" onClick={fold} className="ml-4">
                    <PanelLeft size={16} strokeWidth={1.6} />
                </IconButton>
                <IconButton label="New workspace (Cmd-N)" className="ml-auto">
                    <Plus size={17} strokeWidth={1.6} />
                </IconButton>
            </div>
            <nav className="min-h-0 flex-1 overflow-y-auto px-2 pb-3 pt-1">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !folded.has(group.id);
                    return (
                        <section key={group.id} className="mt-4 first:mt-0">
                            <button type="button" onClick={() => toggle(group.id)} aria-expanded={open} className={`group/head flex h-7 w-full items-center rounded-[7px] px-2 text-left text-[11.5px] font-semibold ${ring}`} style={{ color: p.soft }}>
                                {group.label}
                                {open ? null : <span className="ml-1.5 font-rounded font-medium tabular-nums">{rows.length}</span>}
                                <ChevronRight size={12} strokeWidth={2.25} className={`ml-auto ${open ? "rotate-90 opacity-0 group-hover/head:opacity-100 group-focus-visible/head:opacity-100" : ""}`} />
                            </button>
                            {open ? (
                                <div className="space-y-px">
                                    {rows.map((row) => (
                                        <WorkspaceRow key={row.id} row={row} selected={row.id === workspace.id} onSelect={() => selectWorkspace(row.id)} />
                                    ))}
                                </div>
                            ) : null}
                        </section>
                    );
                })}
            </nav>
            <div className="flex h-[52px] shrink-0 items-center gap-2.5 pl-[18px] pr-4">
                <span className="flex size-[22px] shrink-0 items-center justify-center rounded-full bg-white font-rounded text-[11.5px] font-semibold" style={{ color: p.soft, boxShadow: "0 0 0 0.5px rgba(27,39,71,0.12), 0 1px 2px rgba(27,39,71,0.08)" }}>
                    {org.initial}
                </span>
                <span className="min-w-0 flex-1 truncate text-[13px] font-medium">{org.name}</span>
                <span className="flex shrink-0 items-center gap-1.5 font-rounded text-[12px] tabular-nums" style={{ color: p.soft }} title={`${org.account}, 5-hour window`}>
                    <Ring value={org.usage / 100} size={13} color={p.blue} />
                    {org.usage}% used
                </span>
            </div>
            <Sash axis="x" value={width} set={setWidth} min={sizes.sidebar.min} max={sizes.sidebar.max} className="-right-[3px]" color="rgba(40,112,238,0.55)" />
        </aside>
    );
}

// Center: the header that the chat and the editor share -------------------------------------

function Tabs() {
    const { chats, chat, selectChat, newChat, center, openFiles, activeFile, openFile, closeFile } = useIde();
    const showingCode = center === "code" && activeFile !== null;
    return (
        <div role="tablist" aria-label="Chats and files" className="-ml-3.5 mt-3 flex items-center gap-0.5 overflow-x-auto p-1 [scrollbar-width:none]" style={{ marginRight: "calc(12px - var(--pad))" }}>
            {chats.map((item) => {
                const active = !showingCode && item.id === chat.id;
                return (
                    <button
                        key={item.id}
                        type="button"
                        role="tab"
                        aria-selected={active}
                        onClick={() => selectChat(item.id)}
                        className={`flex h-[30px] shrink-0 items-center gap-2 rounded-[8px] px-2.5 text-[13.5px] font-medium ${active ? "" : "hover:bg-[var(--hover)] hover:text-[var(--ink)]"} ${ring}`}
                        style={{ background: active ? p.pill : undefined, color: active ? p.ink : p.soft }}
                    >
                        {item.title}
                        <AgentMark state={item.state} />
                    </button>
                );
            })}
            <IconButton label="New chat" onClick={newChat} className="!size-[30px]">
                <Plus size={16} strokeWidth={1.6} />
            </IconButton>
            {openFiles.length ? <span className="mx-1.5 h-4 w-px shrink-0" style={{ background: p.line }} aria-hidden /> : null}
            {openFiles.map((path) => {
                const active = showingCode && path === activeFile;
                return (
                    <div key={path} className={`group/tab flex h-[30px] shrink-0 items-center rounded-[8px] pl-2.5 pr-1 ${active ? "" : "hover:bg-[var(--hover)]"}`} style={{ background: active ? p.pill : undefined }}>
                        <button type="button" role="tab" aria-selected={active} onClick={() => openFile(path)} className={`flex h-full items-center gap-1.5 rounded-[6px] text-[13.5px] font-medium ${ring}`} style={{ color: active ? p.ink : p.soft }}>
                            <FileIcon path={path} size={14} />
                            <span className="max-w-[168px] truncate">{baseName(path)}</span>
                        </button>
                        <button
                            type="button"
                            onClick={() => closeFile(path)}
                            aria-label={`Close ${baseName(path)}`}
                            title="Close"
                            className={`ml-1 flex size-5 items-center justify-center rounded-full text-[var(--soft)] hover:bg-[var(--press)] hover:text-[var(--ink)] ${ring} ${active ? "" : "opacity-0 focus-visible:opacity-100 group-hover/tab:opacity-100"}`}
                        >
                            <X size={12} strokeWidth={2} />
                        </button>
                    </div>
                );
            })}
        </div>
    );
}

function Header({ sidebarOpen, toolsOpen, showSidebar, showTools }: { sidebarOpen: boolean; toolsOpen: boolean; showSidebar: () => void; showTools: () => void }) {
    const { workspace } = useIde();
    return (
        <header className="relative shrink-0 pb-1" style={{ paddingInline: "var(--pad)" }}>
            {sidebarOpen ? null : (
                <div className="absolute left-5 top-0 flex h-[52px] items-center">
                    <TrafficLights />
                    <IconButton label="Show the workspaces (Cmd-B)" onClick={showSidebar} className="ml-4">
                        <PanelLeft size={16} strokeWidth={1.6} />
                    </IconButton>
                </div>
            )}
            {toolsOpen ? null : (
                <div className="absolute right-2.5 top-0 flex h-[52px] items-center">
                    <IconButton label="Show the tools (Cmd-Alt-B)" onClick={showTools}>
                        <PanelRight size={16} strokeWidth={1.6} />
                    </IconButton>
                </div>
            )}
            {/* Without the source list, the title steps aside for the traffic lights, and only as far as it must. */}
            <div className="pt-3" style={sidebarOpen ? undefined : { paddingLeft: "max(0px, calc(132px - var(--pad)))" }}>
                <h1 className="truncate font-rounded text-[22px] font-bold leading-7 tracking-[-0.01em]">{workspace.title}</h1>
                <p className="mt-0.5 flex items-center gap-1.5 text-[13px] leading-[18px]" style={{ color: p.soft }}>
                    <GitBranch size={13} strokeWidth={1.75} className="shrink-0" style={{ color: p.mute }} />
                    <span className="truncate">{workspace.branch}</span>
                    <Counts added={compact(workspace.added)} removed={compact(workspace.removed)} className="ml-2 text-[12.5px]" />
                </p>
            </div>
            <Tabs />
        </header>
    );
}

// Center: the chat ---------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-8 items-center gap-3 px-3 text-[13.5px]">
            <span className="w-[60px] shrink-0" style={{ color: p.soft }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} title={`Open ${call.path}`} className={`flex min-w-0 items-center gap-1.5 rounded-[5px] hover:underline hover:underline-offset-[3px] ${ring}`}>
                    <FileIcon path={call.path} size={14} />
                    <span className="truncate">{baseName(call.path)}</span>
                </button>
            ) : (
                <span className="truncate font-sf-mono text-[12.5px]">{call.kind === "search" ? call.query : call.kind === "app" ? call.target : call.command}</span>
            )}
            <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: p.soft }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} colored /> : null}
                {call.kind === "bash" ? (
                    <span style={{ color: call.ok ? undefined : p.redText }}>
                        {call.result}, {call.seconds}s
                    </span>
                ) : null}
            </span>
        </div>
    );
}

function ToolGroup({ block, id }: { block: Extract<ChatBlock, { type: "tools" }>; id: string }) {
    const { openTools, toggleTools } = useIde();
    const reduced = useReducedMotion();
    const open = openTools.has(id);
    const only = block.calls.length === 1 ? block.calls[0] : null;
    return (
        <div>
            <button type="button" onClick={() => toggleTools(id)} aria-expanded={open} className={`group/tools -ml-2 flex h-7 items-center rounded-[8px] pl-1 pr-2.5 text-[14px] hover:bg-[var(--hover)] ${ring}`} style={{ color: p.soft }}>
                <ChevronRight size={14} strokeWidth={2} className={`mr-1 transition-transform duration-150 motion-reduce:transition-none ${open ? "rotate-90" : ""}`} style={{ color: p.mute }} />
                <span className="group-hover/tools:text-[var(--ink)]">{block.summary}</span>
                {only && only.kind === "bash" ? (
                    <span className="ml-3 flex items-center gap-1 text-[13px]" style={{ color: only.ok ? p.greenText : p.redText }}>
                        {only.ok ? <Check size={13} strokeWidth={2.5} /> : <X size={13} strokeWidth={2.5} />}
                        {only.result}
                    </span>
                ) : null}
            </button>
            <AnimatePresence initial={false}>
                {open ? (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: reduced ? 0 : 0.18, ease }} className="overflow-hidden">
                        <div className="mt-1.5 rounded-[12px] py-1" style={{ background: p.raised }}>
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

function CardButton({ kind, onClick, children }: { kind: "primary" | "secondary" | "plain"; onClick: () => void; children: React.ReactNode }) {
    const look = {
        primary: { className: "text-white hover:brightness-[1.06] active:brightness-95", style: { background: p.blue, boxShadow: "inset 0 1px 0 rgba(255,255,255,0.2), 0 1px 2px rgba(40,112,238,0.4)" } },
        secondary: { className: "text-[var(--ink)] hover:bg-[rgba(0,0,0,0.085)] active:bg-[rgba(0,0,0,0.12)]", style: { background: p.pill } },
        plain: { className: "text-[var(--soft)] hover:bg-[var(--hover)] hover:text-[var(--ink)] active:bg-[var(--press)]", style: {} },
    }[kind];
    return (
        <button type="button" onClick={onClick} className={`flex h-8 shrink-0 items-center rounded-[8px] px-3.5 text-[13.5px] font-medium ${look.className} ${ring}`} style={look.style}>
            {children}
        </button>
    );
}

/** The one place that asks something of you. It carries the orange until you answer. */
function Approval({ block }: { block: Extract<ChatBlock, { type: "approval" }> }) {
    const { approval, answerApproval } = useIde();
    const pending = approval === "pending";
    const denied = approval === "denied";
    return (
        <div className="rounded-[16px] border bg-white" style={{ borderColor: pending ? "rgba(242,140,40,0.45)" : p.line, boxShadow: pending ? p.waitShadow : undefined }}>
            <div className="flex h-11 items-center gap-2.5 px-5 text-[14px]">
                {pending ? <AgentMark state="needs-you" /> : null}
                <span className="font-medium" style={{ color: pending ? p.ink : p.soft }}>
                    {block.title} on {hosts[block.host].name}
                </span>
            </div>
            <div className="mx-2 rounded-[8px] px-3 py-2.5 font-sf-mono text-[12.5px] leading-5" style={{ background: p.raised }}>
                <span className="select-none" style={{ color: p.mute }}>
                    ${" "}
                </span>
                {block.command}
            </div>
            {pending ? (
                <div className="flex items-center gap-2 p-2 pt-3">
                    <CardButton kind="primary" onClick={() => answerApproval("allowed")}>
                        Allow
                    </CardButton>
                    <CardButton kind="secondary" onClick={() => answerApproval("always")}>
                        Always allow
                    </CardButton>
                    <CardButton kind="plain" onClick={() => answerApproval("denied")}>
                        Deny
                    </CardButton>
                </div>
            ) : (
                <div className="flex h-11 items-center gap-2 px-5 text-[13.5px]" style={{ color: denied ? p.redText : p.greenText }}>
                    {denied ? <X size={15} strokeWidth={2.25} /> : <Check size={15} strokeWidth={2.25} />}
                    <span style={{ color: p.ink }}>{denied ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}</span>
                </div>
            )}
        </div>
    );
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    if (block.type === "text") {
        return (
            <RichText
                text={block.text}
                className="space-y-3 text-[15px] leading-6"
                codeClassName="rounded-[5px] bg-[rgba(0,0,0,0.05)] px-[5px] py-[2px] font-sf-mono text-[12.5px]"
                linkClassName={`cursor-pointer rounded-[4px] font-medium text-[var(--blue)] hover:underline hover:underline-offset-[3px] ${ring}`}
                boldClassName="font-semibold"
                bulletClassName="text-[var(--mute)]"
                listClassName="space-y-1.5"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <p className="text-[14px] leading-[22px]" style={{ color: p.soft }}>
                <span className="font-medium">Thought for {block.seconds}s.</span> {block.text}
            </p>
        );
    }
    if (block.type === "tools") return <ToolGroup block={block} id={id} />;
    return <Approval block={block} />;
}

function Message({ message }: { message: ChatMessage }) {
    const { chat } = useIde();
    if (message.role === "user") {
        return (
            <div className="flex flex-col items-end">
                <div className="max-w-[86%] rounded-[18px] rounded-br-[6px] px-4 py-2.5" style={{ background: p.raised }}>
                    {message.blocks.map((block, index) =>
                        block.type === "text" ? <RichText key={index} text={block.text} className="text-[15px] leading-6" codeClassName="rounded-[5px] bg-[rgba(0,0,0,0.06)] px-[5px] py-[2px] font-sf-mono text-[12.5px]" /> : null,
                    )}
                </div>
                <time className="mr-1 mt-1.5 text-[12px] tabular-nums" style={{ color: p.soft }}>
                    {message.time}
                </time>
            </div>
        );
    }
    return (
        <div className="space-y-3.5">
            {message.blocks.map((block, index) => (
                <Block key={index} block={block} id={`${message.id}-${index}`} />
            ))}
            <p className="pt-0.5 text-[12px] tabular-nums" style={{ color: p.soft }}>
                {chat.model}, {message.time}
                {message.seconds ? `, ${message.seconds}s` : ""}
            </p>
        </div>
    );
}

function ChatView() {
    const { chat, workspace } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    const folder = workspace.branch.split("/").pop() ?? workspace.branch;
    return (
        <div className="relative min-h-0 flex-1">
            <div ref={scrollRef} className="h-full overflow-y-auto">
                <div className="flex min-h-full flex-col gap-7 pb-8 pt-5" style={{ paddingInline: "var(--pad)" }}>
                    {chat.messages.length === 0 ? (
                        <div className="flex flex-1 flex-col items-center justify-center pb-10 text-center">
                            <h2 className="font-rounded text-[22px] font-semibold leading-7 tracking-[-0.01em]">A fresh chat</h2>
                            <p className="mt-2 max-w-[340px] text-[15px] leading-6" style={{ color: p.soft }}>
                                Ask for a change in {folder}. The agent asks you before it runs a command.
                            </p>
                        </div>
                    ) : null}
                    {chat.messages.map((message) => (
                        <Message key={message.id} message={message} />
                    ))}
                    {chat.state === "working" ? (
                        <div role="status" aria-label="Working" className="flex h-9 w-[58px] items-center justify-center gap-[5px] rounded-[18px] rounded-bl-[6px]" style={{ background: p.raised }}>
                            {[0, 1, 2].map((dot) => (
                                <span key={dot} className="ide-pulse size-[6px] rounded-full" style={{ background: p.mute, animationDelay: `${dot * 0.22}s` }} />
                            ))}
                        </div>
                    ) : null}
                </div>
            </div>
            <div className="pointer-events-none absolute inset-x-0 top-0 h-5" style={{ background: "linear-gradient(#fff, rgba(255,255,255,0))" }} aria-hidden />
            <div className="pointer-events-none absolute inset-x-0 bottom-0 h-6" style={{ background: "linear-gradient(rgba(255,255,255,0), #fff)" }} aria-hidden />
        </div>
    );
}

// Center: the composer -----------------------------------------------------------------------

function Popover({ open, label, className, children }: { open: boolean; label: string; className: string; children: React.ReactNode }) {
    const reduced = useReducedMotion();
    return (
        <AnimatePresence>
            {open ? (
                <motion.div
                    role="menu"
                    aria-label={label}
                    initial={reduced ? false : { opacity: 0, y: 6, scale: 0.97 }}
                    animate={{ opacity: 1, y: 0, scale: 1 }}
                    exit={{ opacity: 0, transition: { duration: reduced ? 0 : 0.1 } }}
                    transition={{ duration: 0.15, ease }}
                    className={`absolute bottom-[calc(100%+8px)] left-0 z-40 origin-bottom-left rounded-[12px] p-[5px] ${className}`}
                    style={{ background: "rgba(255,255,255,0.94)", backdropFilter: "blur(24px) saturate(1.8)", boxShadow: p.popShadow }}
                >
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

function MenuLabel({ children }: { children: React.ReactNode }) {
    return (
        <div className="px-2.5 pb-1 pt-1.5 text-[11.5px] font-semibold" style={{ color: p.soft }}>
            {children}
        </div>
    );
}

/** A Mac menu item: the pointer paints it blue, a check marks the choice. */
function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
    return (
        <button type="button" role="menuitemradio" aria-checked={selected} onClick={onClick} className={`group/item flex h-[30px] w-full items-center rounded-[7px] pl-1.5 pr-2.5 text-left text-[13.5px] hover:bg-[var(--blue)] hover:text-white ${ring}`}>
            <span className="flex w-[22px] shrink-0 justify-center">{selected ? <Check size={14} strokeWidth={2.5} /> : null}</span>
            {children}
        </button>
    );
}

function PickerButton({ open, onClick, strong, children, shot }: { open: boolean; onClick: () => void; strong: boolean; children: React.ReactNode; shot?: string }) {
    return (
        <button
            type="button"
            data-shot={shot}
            onClick={onClick}
            aria-haspopup="menu"
            aria-expanded={open}
            className={`flex h-7 shrink-0 items-center gap-1 rounded-[8px] pl-2 pr-1.5 text-[13px] hover:bg-[var(--hover)] hover:text-[var(--ink)] ${open ? "bg-[var(--hover)]" : ""} ${ring}`}
            style={{ color: strong ? p.ink : p.soft, fontWeight: strong ? 500 : 400 }}
        >
            {children}
            <ChevronDown size={13} strokeWidth={2} style={{ color: p.mute }} />
        </button>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const ready = draft.trim().length > 0;
    return (
        <div className="shrink-0 pb-5" style={{ paddingInline: "var(--pad)" }}>
            <div className="rounded-[18px] border border-[rgba(0,0,0,0.09)] bg-white shadow-[var(--composer-shadow)] focus-within:border-[rgba(40,112,238,0.55)] focus-within:shadow-[var(--composer-focus)]">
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
                    placeholder="Ask for a change, @ for files, / for skills"
                    aria-label="Message"
                    className="block w-full resize-none bg-transparent px-4 pb-1 pt-3.5 text-[15px] leading-6 outline-none placeholder:text-[var(--mute)]"
                />
                <div ref={ref} className="flex items-center gap-0.5 px-2 pb-2">
                    <IconButton label="Attach a file">
                        <Paperclip size={16} strokeWidth={1.6} />
                    </IconButton>
                    <span className="relative flex">
                        <PickerButton shot="model" open={menu === "model"} onClick={() => setMenu(menu === "model" ? null : "model")} strong>
                            {model.name}
                        </PickerButton>
                        <Popover open={menu === "model"} label="Model" className="w-[316px]">
                            {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                                <div key={agent}>
                                    {index > 0 ? <div className="mx-2.5 my-[5px] h-px" style={{ background: p.line }} /> : null}
                                    <MenuLabel>{agent}</MenuLabel>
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
                                                <span className="ml-auto truncate pl-4 text-[12.5px] text-[var(--soft)] group-hover/item:text-white/85">{item.note}</span>
                                            </MenuItem>
                                        ))}
                                </div>
                            ))}
                        </Popover>
                    </span>
                    <span className="relative flex">
                        <PickerButton open={menu === "effort"} onClick={() => setMenu(menu === "effort" ? null : "effort")} strong={false}>
                            {effort}
                        </PickerButton>
                        <Popover open={menu === "effort"} label="Effort" className="w-[176px]">
                            <MenuLabel>Effort</MenuLabel>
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
                        </Popover>
                    </span>
                    <span className="ml-auto mr-1 min-w-0 truncate pl-2 text-[12.5px]" style={{ color: p.soft }}>
                        Runs on {hosts[workspace.host].name}
                    </span>
                    <IconButton label="Dictate">
                        <Mic size={16} strokeWidth={1.6} />
                    </IconButton>
                    <button
                        type="button"
                        onClick={send}
                        disabled={!ready}
                        aria-label="Send"
                        title="Send (Return)"
                        className={`ml-1 flex size-7 shrink-0 items-center justify-center rounded-full ${ready ? "hover:brightness-[1.06] active:brightness-95" : ""} ${ring}`}
                        style={{ background: ready ? p.blue : p.pill, color: ready ? "#fff" : p.mute, boxShadow: ready ? "inset 0 1px 0 rgba(255,255,255,0.2), 0 1px 2px rgba(40,112,238,0.4)" : undefined }}
                    >
                        <ArrowUp size={16} strokeWidth={2.25} />
                    </button>
                </div>
            </div>
        </div>
    );
}

// Center: a file -----------------------------------------------------------------------------

function Editor({ path }: { path: string }) {
    const { canGoBack, goBack, setCenter } = useIde();
    const parts = path.split("/");
    return (
        <div className="relative flex min-h-0 flex-1 flex-col">
            <div className="flex h-9 shrink-0 items-center text-[12.5px]" style={{ paddingInline: "var(--pad)" }}>
                {/* The arrow hangs in the margin, so the path starts on the edge of the title. */}
                <button
                    type="button"
                    disabled={!canGoBack}
                    onClick={goBack}
                    aria-label="Go back to the last file"
                    title="Go back to the last file"
                    className={`-ml-[34px] mr-1.5 flex size-7 shrink-0 items-center justify-center rounded-[8px] text-[var(--soft)] hover:bg-[var(--hover)] hover:text-[var(--ink)] disabled:text-[var(--mute)] disabled:opacity-60 disabled:hover:bg-transparent ${ring}`}
                >
                    <ChevronLeft size={17} strokeWidth={1.75} />
                </button>
                <span className="flex min-w-0 items-center gap-1 overflow-hidden whitespace-nowrap" style={{ color: p.soft }}>
                    {parts.map((part, index) => {
                        const last = index === parts.length - 1;
                        return (
                            <span key={index} className="flex shrink-0 items-center gap-1">
                                <span style={last ? { color: p.ink, fontWeight: 500 } : undefined}>{part}</span>
                                {last ? null : <ChevronRight size={11} strokeWidth={2} style={{ color: p.mute }} />}
                            </span>
                        );
                    })}
                </span>
                <button type="button" onClick={() => setCenter("chat")} className={`-mr-2 ml-auto flex h-7 shrink-0 items-center rounded-[8px] px-2 text-[13px] font-medium text-[var(--blue)] hover:bg-[rgba(40,112,238,0.08)] ${ring}`}>
                    Back to chat
                </button>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                <div className="min-w-max" style={{ paddingLeft: "calc(var(--pad) - 48px)" }}>
                    <CodeView path={path} syntax={syntax} chrome={codeChrome} className="v07-code font-sf-mono text-[12.5px] leading-[21px]" gutterWidth={48} padTop={6} />
                </div>
            </div>
            <p className="pointer-events-none absolute bottom-4 right-5 flex items-center gap-1.5 rounded-full bg-white py-1.5 pl-2 pr-3 text-[12px]" style={{ color: p.soft, boxShadow: p.cardShadow }}>
                <kbd className="flex h-[18px] min-w-[18px] items-center justify-center rounded-[5px] px-1 font-system text-[11.5px]" style={{ background: p.pill, color: p.ink }}>
                    {"⌘"}
                </kbd>
                Click a name to open its definition
            </p>
        </div>
    );
}

// Right: changes, files, checks, search ------------------------------------------------------

const toolTabs: { id: SideTab; label: string }[] = [
    { id: "changes", label: "Changes" },
    { id: "files", label: "Files" },
    { id: "checks", label: "Checks" },
    { id: "search", label: "Search" },
];

/** The Mac segmented control: a grey track, a white thumb that slides, and thin dividers between the segments at rest. */
function Segmented() {
    const { sideTab, setSideTab, openSearch } = useIde();
    const at = toolTabs.findIndex((tab) => tab.id === sideTab);
    return (
        <div role="tablist" aria-label="Tools" className="relative flex h-7 min-w-0 flex-1 rounded-[8px] p-0.5" style={{ background: "rgba(0,0,0,0.06)" }}>
            <span
                aria-hidden
                className="absolute inset-y-0.5 left-0.5 rounded-[6px] bg-white transition-transform duration-200 ease-out motion-reduce:transition-none"
                style={{ width: `calc((100% - 4px) / ${toolTabs.length})`, transform: `translateX(${at * 100}%)`, boxShadow: "0 0 0 0.5px rgba(27,39,71,0.07), 0 1px 2.5px rgba(27,39,71,0.16)" }}
            />
            {toolTabs.map((tab, index) => {
                const active = index === at;
                const divider = index > 0 && !active && index - 1 !== at;
                return (
                    <button
                        key={tab.id}
                        type="button"
                        role="tab"
                        aria-selected={active}
                        data-shot={tab.id === "files" || tab.id === "checks" ? tab.id : undefined}
                        onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))}
                        className={`relative flex-1 rounded-[6px] text-[12.5px] font-medium ${active ? "" : "hover:text-[var(--ink)]"} ${ring}`}
                        style={{ color: active ? p.ink : p.soft }}
                    >
                        {divider ? <span aria-hidden className="absolute -left-px bottom-[5px] top-[5px] w-px" style={{ background: "rgba(0,0,0,0.1)" }} /> : null}
                        {tab.label}
                    </button>
                );
            })}
        </div>
    );
}

function DiffRow({ line, path, radius, open }: { line: DiffLine; path: string; radius: string; open: () => void }) {
    const tint = line.kind === "add" ? p.greenTint : line.kind === "del" ? p.redTint : "transparent";
    const hover = line.kind === "add" ? "rgba(45,164,78,0.19)" : line.kind === "del" ? "rgba(229,72,77,0.16)" : "rgba(0,0,0,0.04)";
    const number = line.newLine ?? line.oldLine;
    return (
        <button
            type="button"
            onClick={open}
            title={line.newLine ? `Open at line ${line.newLine}` : "Open the file"}
            className={`flex w-full whitespace-pre bg-[var(--row)] text-left hover:bg-[var(--row-hover)] focus-visible:[outline:2px_solid_var(--focus)] focus-visible:[outline-offset:-2px] ${radius}`}
            style={{ "--row": tint, "--row-hover": hover } as React.CSSProperties}
        >
            <span className="w-9 shrink-0 select-none pr-1 text-right tabular-nums" style={{ color: p.mute }}>
                {number}
            </span>
            <span className="w-6 shrink-0 select-none text-center" style={{ color: line.kind === "add" ? p.greenText : line.kind === "del" ? p.redText : "transparent" }}>
                {line.kind === "add" ? "+" : line.kind === "del" ? "−" : " "}
            </span>
            <span className="pr-10">
                <CodeLine text={line.text} path={path} syntax={syntax} />
            </span>
        </button>
    );
}

function ChangesBody() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 space-y-px px-2">
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            aria-current={selected}
                            className={`flex h-8 w-full items-center gap-2 rounded-[8px] pl-2 pr-2.5 text-left ${selected ? "" : "hover:bg-[var(--hover)]"} ${ring}`}
                            style={{ background: selected ? p.pill : undefined }}
                        >
                            <FileIcon path={item.path} size={15} />
                            <span className="shrink-0 text-[13.5px]" style={{ fontWeight: selected ? 500 : 400 }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: p.soft }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} colored className="text-[12px]" />
                        </button>
                    );
                })}
            </div>
            <div className="relative mt-2 min-h-0 flex-1">
                <div className="h-full overflow-auto font-sf-mono text-[12.5px] leading-5">
                    <div className="w-max min-w-full px-2 pb-6">
                        {change.diff.map((line, index) => {
                            if (line.kind === "hunk") {
                                const where = line.text.replace(/^@@.*?@@\s*/, "");
                                return (
                                    <div key={index} className={`flex h-7 items-center whitespace-pre pl-[60px] text-[12px] ${index > 0 ? "mt-3" : ""}`} style={{ color: p.soft }}>
                                        {where}
                                    </div>
                                );
                            }
                            // A run of added or removed lines reads as one soft block.
                            const before = change.diff[index - 1]?.kind;
                            const after = change.diff[index + 1]?.kind;
                            const plain = line.kind === "context";
                            const radius = plain ? "rounded-[6px]" : `${before === line.kind ? "" : "rounded-t-[6px]"} ${after === line.kind ? "" : "rounded-b-[6px]"}`;
                            const target = line.newLine ?? change.diff.slice(index).find((next) => next.newLine)?.newLine;
                            return <DiffRow key={index} line={line} path={change.path} radius={radius} open={() => openFile(change.path, target)} />;
                        })}
                    </div>
                </div>
                <div className="pointer-events-none absolute inset-y-0 right-0 w-8" style={{ background: "linear-gradient(to right, rgba(255,255,255,0), #fff)" }} aria-hidden />
            </div>
        </div>
    );
}

function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile, center } = useIde();
    return (
        <>
            {nodes.map((node) => {
                const open = expanded.has(node.path);
                const dir = node.kind === "dir";
                const active = center === "code" && node.path === activeFile;
                return (
                    <div key={node.path}>
                        <button
                            type="button"
                            onClick={() => (dir ? toggleFolder(node.path) : openFile(node.path))}
                            aria-expanded={dir ? open : undefined}
                            aria-current={active}
                            className={`flex h-7 w-full items-center gap-1.5 rounded-[7px] pr-2.5 text-left text-[13px] ${active ? "" : "hover:bg-[var(--hover)]"} ${ring}`}
                            style={{ paddingLeft: 6 + depth * 14, background: active ? p.pill : undefined }}
                        >
                            <span className="flex w-3.5 shrink-0 justify-center" style={{ color: p.mute }}>
                                {dir ? <ChevronRight size={12} strokeWidth={2.25} className={open ? "rotate-90" : ""} /> : null}
                            </span>
                            {dir ? (
                                open ? (
                                    <FolderOpen size={15} strokeWidth={1.6} className="shrink-0" style={{ color: "#5C95F2", fill: "rgba(40,112,238,0.14)" }} />
                                ) : (
                                    <Folder size={15} strokeWidth={1.6} className="shrink-0" style={{ color: "#5C95F2", fill: "rgba(40,112,238,0.14)" }} />
                                )
                            ) : (
                                <FileIcon path={node.path} size={15} />
                            )}
                            <span className="truncate" style={{ fontWeight: active ? 500 : 400 }}>
                                {node.name}
                            </span>
                            {node.mark ? (
                                <span className="ml-auto pl-2 font-rounded text-[11px] font-semibold" style={{ color: p.soft }} title={node.mark === "M" ? "Modified" : node.mark === "A" ? "Added" : "Untracked"}>
                                    {node.mark}
                                </span>
                            ) : null}
                        </button>
                        {dir && open && node.children ? <Tree nodes={node.children} depth={depth + 1} /> : null}
                    </div>
                );
            })}
        </>
    );
}

function ChecksBody() {
    const count = (state: string) => checks.filter((check) => check.state === state).length;
    const passed = count("passed");
    const rest = [
        [count("failed"), "failed"],
        [count("running"), "running"],
        [count("skipped"), "skipped"],
    ]
        .filter(([n]) => n)
        .map(([n, word]) => `${n} ${word}`)
        .join(", ");
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-4">
            <div className="flex items-center gap-3.5 pb-4 pt-2">
                <Ring value={passed / checks.length} size={34} width={3.5} color={p.green} />
                <div>
                    <p className="font-rounded text-[17px] font-semibold leading-[22px] tabular-nums">
                        {passed} of {checks.length} passed
                    </p>
                    <p className="text-[12.5px] leading-[18px]" style={{ color: p.soft }}>
                        {rest}
                    </p>
                </div>
            </div>
            {checks.map((check, index) => (
                <div key={check.name} className="flex h-10 items-center gap-3 text-[13.5px]" style={{ boxShadow: index > 0 ? `inset 0 1px 0 ${p.line}` : undefined }}>
                    <span className="flex w-4 shrink-0 justify-center">
                        {check.state === "passed" ? <Check size={15} strokeWidth={2.5} style={{ color: p.green }} /> : null}
                        {check.state === "failed" ? <X size={15} strokeWidth={2.5} style={{ color: p.red }} /> : null}
                        {check.state === "running" ? <Spinner size={14} /> : null}
                        {check.state === "skipped" ? <Minus size={15} strokeWidth={2} style={{ color: p.mute }} /> : null}
                    </span>
                    <span style={{ color: check.state === "skipped" ? p.soft : check.state === "failed" ? p.redText : p.ink }}>{check.name}</span>
                    <span className="ml-auto font-rounded text-[12.5px] tabular-nums" style={{ color: p.soft }}>
                        {check.state === "skipped" ? "Skipped" : check.state === "running" ? `Running, ${check.duration}` : check.duration}
                    </span>
                </div>
            ))}
        </div>
    );
}

function SearchBody() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 px-3">
                <label className="flex h-8 items-center gap-2 rounded-[8px] bg-[rgba(0,0,0,0.05)] px-2.5 focus-within:bg-white focus-within:shadow-[0_0_0_3px_var(--focus)]">
                    <Search size={14} strokeWidth={2} style={{ color: p.soft }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent text-[13.5px] outline-none placeholder:text-[var(--mute)]"
                    />
                </label>
                <p className="px-1 pb-1 pt-2.5 text-[12.5px]" style={{ color: p.soft }}>
                    {results.length ? `${resultCount} results in ${results.length} files` : query.trim().length < 2 ? "Type two letters or more." : "No results found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                {results.map((file) => (
                    <div key={file.path} className="mt-2.5">
                        <div className="flex h-7 items-center gap-2 px-2">
                            <FileIcon path={file.path} size={15} />
                            <span className="shrink-0 text-[13.5px] font-medium">{baseName(file.path)}</span>
                            <span className="min-w-0 truncate text-[12.5px]" style={{ color: p.soft }}>
                                {dirName(file.path)}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} title={`Open at line ${match.line}`} className={`flex h-7 w-full items-center gap-3 rounded-[7px] pl-2 pr-2.5 text-left hover:bg-[var(--hover)] ${ring}`}>
                                <span className="w-[15px] shrink-0 text-right font-sf-mono text-[11.5px] tabular-nums" style={{ color: p.mute }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-sf-mono text-[12.5px]" style={{ color: "#3F3F44" }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-[rgba(40,112,238,0.16)] text-[var(--ink)]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

// Right, below: the terminal, light like the rest ------------------------------------------------

function TermRow({ line }: { line: TermLine }) {
    if (line.kind === "ok") {
        // Only the mark is green; the words stay ink, so a passing run is quiet.
        const [, lead, mark, rest] = line.text.match(/^(\s*)(\S)(.*)$/) ?? ["", "", "", line.text];
        return (
            <div className="min-h-5 whitespace-pre-wrap break-words" style={{ color: "#3F3F44" }}>
                {lead}
                <span style={{ color: p.greenText }}>{mark}</span>
                {rest}
            </div>
        );
    }
    const look: Record<Exclude<TermLine["kind"], "ok" | "prompt">, React.CSSProperties> = {
        out: { color: "#3F3F44" },
        dim: { color: p.soft },
        err: { color: p.redText },
        head: { color: p.ink, fontWeight: 600 },
    };
    return (
        <div className="min-h-5 whitespace-pre-wrap break-words" style={look[line.kind === "prompt" ? "out" : line.kind]}>
            {line.text}
        </div>
    );
}

function TerminalDock({ open, setOpen, height, setHeight }: { open: boolean; setOpen: (open: boolean) => void; height: number; setHeight: (value: number) => void }) {
    const { terminalId, setTerminalId } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const bodyRef = useRef<HTMLDivElement>(null);

    // A terminal rests on its last line.
    useEffect(() => {
        const body = bodyRef.current;
        if (body) body.scrollTop = body.scrollHeight;
    }, [terminal.id, open, height]);

    if (!open) {
        return (
            <div className="shrink-0 px-2.5 pb-2.5">
                <button type="button" onClick={() => setOpen(true)} aria-expanded={false} title="Show the terminal (Cmd-J)" className={`flex h-10 w-full items-center rounded-[12px] pl-4 pr-3 text-[13px] font-medium hover:text-[var(--ink)] ${ring}`} style={{ background: p.raised, color: p.soft }}>
                    Terminal
                    <ChevronUp size={16} strokeWidth={1.75} className="ml-auto" />
                </button>
            </div>
        );
    }
    const prompt = (
        <>
            <span style={{ color: p.soft }}>{terminalCwd}</span>
            <span style={{ color: p.blue }}> {"❯"} </span>
        </>
    );
    return (
        <section className="relative shrink-0 px-2.5 pb-2.5" style={{ height }} aria-label="Terminal">
            <div className="flex h-full flex-col overflow-hidden rounded-[12px]" style={{ background: p.raised }}>
                <div className="flex h-11 shrink-0 items-center gap-0.5 px-2" role="tablist" aria-label="Terminals">
                    {terminals.map((item) => {
                        const active = item.id === terminal.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                role="tab"
                                aria-selected={active}
                                onClick={() => setTerminalId(item.id)}
                                className={`flex h-7 items-center gap-1.5 rounded-[8px] px-2.5 text-[13px] ${active ? "bg-white" : "hover:bg-[var(--hover)]"} ${ring}`}
                                style={{ boxShadow: active ? "0 0 0 0.5px rgba(27,39,71,0.07), 0 1px 2.5px rgba(27,39,71,0.12)" : undefined }}
                            >
                                <span className="font-medium" style={{ color: active ? p.ink : p.soft }}>
                                    {item.title}
                                </span>
                                <span className="text-[12px]" style={{ color: p.soft }}>
                                    {hosts[item.host].name}
                                </span>
                            </button>
                        );
                    })}
                    <IconButton label="Hide the terminal (Cmd-J)" onClick={() => setOpen(false)} className="ml-auto">
                        <ChevronDown size={16} strokeWidth={1.75} />
                    </IconButton>
                </div>
                <div ref={bodyRef} className="min-h-0 flex-1 overflow-y-auto px-4 pb-3.5 font-sf-mono text-[12.5px] leading-5">
                    {terminal.lines.map((line, index) =>
                        line.kind === "prompt" ? (
                            <div key={index} className="mt-2 whitespace-pre-wrap break-words first:mt-0">
                                {prompt}
                                <span className="font-medium">{line.text}</span>
                            </div>
                        ) : (
                            <TermRow key={index} line={line} />
                        ),
                    )}
                    <div className="mt-2">
                        {prompt}
                        <span className="ide-caret inline-block h-[15px] w-[7px] translate-y-[3px] rounded-[1.5px]" style={{ background: "rgba(29,29,31,0.6)" }} />
                    </div>
                </div>
            </div>
            <Sash axis="y" value={height} set={setHeight} min={sizes.terminal.min} max={sizes.terminal.max} invert className="-top-[4px]" color="rgba(40,112,238,0.55)" />
        </section>
    );
}

function Inspector({ width, setWidth, fold, terminalOpen, setTerminalOpen, terminalHeight, setTerminalHeight }: { width: number; setWidth: (value: number) => void; fold: () => void; terminalOpen: boolean; setTerminalOpen: (open: boolean) => void; terminalHeight: number; setTerminalHeight: (value: number) => void }) {
    const { sideTab } = useIde();
    return (
        <aside className="relative flex shrink-0 flex-col bg-white" style={{ width, boxShadow: `inset 1px 0 0 ${p.line}` }} aria-label="Workspace tools">
            <div className="flex h-[52px] shrink-0 items-center gap-2 pl-3.5 pr-2.5">
                <Segmented />
                <IconButton label="Hide the tools (Cmd-Alt-B)" onClick={fold}>
                    <PanelRight size={16} strokeWidth={1.6} />
                </IconButton>
            </div>
            <div className="flex min-h-0 flex-1 flex-col pt-1">
                {sideTab === "changes" ? <ChangesBody /> : null}
                {sideTab === "files" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                        <Tree nodes={fileTree} depth={0} />
                    </div>
                ) : null}
                {sideTab === "checks" ? <ChecksBody /> : null}
                {sideTab === "search" ? <SearchBody /> : null}
            </div>
            <TerminalDock open={terminalOpen} setOpen={setTerminalOpen} height={terminalHeight} setHeight={setTerminalHeight} />
            <Sash axis="x" value={width} set={setWidth} min={sizes.tools.min} max={sizes.tools.max} invert className="-left-[3px]" color="rgba(40,112,238,0.55)" />
        </aside>
    );
}

// The window ---------------------------------------------------------------------------------

export default function Porcelain() {
    const { center, activeFile } = useIde();
    const [sidebarWidth, setSidebarWidth] = useStored("v07.sidebar", sizes.sidebar.initial);
    const [toolsWidth, setToolsWidth] = useStored("v07.tools", sizes.tools.initial);
    const [terminalHeight, setTerminalHeight] = useStored("v07.terminal", sizes.terminal.initial);
    const { sidebarOpen, setSidebarOpen, toolsOpen, setToolsOpen, terminalOpen, setTerminalOpen } = usePanels();
    const file = center === "code" ? activeFile : null;

    // The terminal lives in the tools. Cmd-J with the tools folded brings both back.
    useEffect(() => {
        if (toolsOpen) return;
        const onKey = (event: KeyboardEvent) => {
            if ((event.metaKey || event.ctrlKey) && !event.shiftKey && !event.altKey && event.code === "KeyJ") {
                setToolsOpen(true);
                setTerminalOpen(true);
            }
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [toolsOpen, setToolsOpen, setTerminalOpen]);

    // One column for the title, the chat and the composer, centered in the room that the open panels leave.
    const layout = {
        "--pad": `max(48px, calc((max(100vw, 1180px) - ${sidebarOpen ? sidebarWidth : 0}px - ${toolsOpen ? toolsWidth : 0}px - ${column}px) / 2))`,
    } as React.CSSProperties;

    return (
        <div className="flex h-[100dvh] min-w-[1180px] overflow-hidden font-system text-[13px]" style={{ ...cssVars, ...layout, background: p.white, color: p.ink }}>
            <style>{localCss}</style>
            {sidebarOpen ? <Sidebar width={sidebarWidth} setWidth={setSidebarWidth} fold={() => setSidebarOpen(false)} /> : null}
            <main className="flex min-w-0 flex-1 flex-col">
                <Header sidebarOpen={sidebarOpen} toolsOpen={toolsOpen} showSidebar={() => setSidebarOpen(true)} showTools={() => setToolsOpen(true)} />
                {file ? (
                    <Editor path={file} />
                ) : (
                    <>
                        <ChatView />
                        <Composer />
                    </>
                )}
            </main>
            {toolsOpen ? (
                <Inspector width={toolsWidth} setWidth={setToolsWidth} fold={() => setToolsOpen(false)} terminalOpen={terminalOpen} setTerminalOpen={setTerminalOpen} terminalHeight={terminalHeight} setTerminalHeight={setTerminalHeight} />
            ) : null}
        </div>
    );
}
