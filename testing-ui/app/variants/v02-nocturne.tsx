"use client";

import { Fragment, useEffect, useRef, useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowLeft, ArrowUp, Check, ChevronRight, CornerDownLeft, GitBranch, GitPullRequest, LoaderCircle, MessageSquare, Mic, Minus, PanelBottom, PanelLeft, PanelRight, Paperclip, Plus, Search, X } from "lucide-react";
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
import { useIde, type SideTab } from "../shared/ide-state";
import { Sash, usePanels, useStored } from "../shared/kit";
import { CodeLine, CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeChrome } from "../shared/parts";

// Nocturne. Anodized metal at night: three cool greys, and the light does the rest.
// Every surface catches a hairline of light on its top edge, and the window has a faint indigo glow in its top left corner.
// Periwinkle marks what you act on (the primary button, focus, the chat you are in).
// Amber appears only where an agent waits for you. Green and red live only in diffs and failures.

const p = {
    base: "#0D0E12",
    panel: "#13141A",
    raised: "#1A1C24",
    lifted: "#1F212B",
    well: "#101116",
    line: "rgba(255,255,255,0.06)",
    lineStrong: "rgba(255,255,255,0.09)",
    highlight: "rgba(255,255,255,0.04)",
    glow: "rgba(116,124,255,0.06)",
    text: "#E8E9EE",
    prose: "#D6D8E1",
    soft: "#A3A7B6",
    mute: "#858A9E",
    faint: "#676C81",
    ink: "#0D0E12",
    accent: "#8B93FF",
    accentHover: "#A8B0FF",
    accentSoft: "rgba(139,147,255,0.13)",
    amber: "#F5B544",
    green: "#5FD0A0",
    red: "#F2777A",
    hover: "rgba(255,255,255,0.035)",
    selected: "rgba(255,255,255,0.065)",
};

// Colors that change on hover or focus go through CSS variables, so Tailwind classes can read the palette.
const vars = {
    "--text": p.text,
    "--soft": p.soft,
    "--mute": p.mute,
    "--accent": p.accent,
    "--accent-hover": p.accentHover,
    "--hover": p.hover,
    "--line": p.lineStrong,
    "--sb-thumb": "rgba(255,255,255,0.09)",
    "--selection": "rgba(139,147,255,0.30)",
} as React.CSSProperties;

const syntax: Syntax = "poimandres";

const codeChrome: CodeChrome = {
    gutter: p.faint,
    gutterActive: p.soft,
    activeLine: "rgba(255,255,255,0.03)",
    indentGuide: "rgba(255,255,255,0.045)",
    flash: "rgba(139,147,255,0.20)",
    link: p.accentHover,
    hoverBg: p.lifted,
    hoverBorder: "rgba(255,255,255,0.10)",
    hoverFg: p.text,
};

const sizes = {
    sidebar: { initial: 272, min: 232, max: 380 },
    tools: { initial: 432, min: 340, max: 720 },
    terminal: { initial: 260, min: 140, max: 560 },
};

const ring = "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[var(--accent)]";
const ease: [number, number, number, number] = [0.2, 0, 0, 1];
const sashColor = "rgba(139,147,255,0.55)";
const MINUS = "\u2212";

/** The light on the top edge of a small raised thing. */
const lit = `inset 0 1px 0 ${p.highlight}`;

/** A sheet: one of the large surfaces of the window. */
const sheet: React.CSSProperties = {
    background: `linear-gradient(180deg, rgba(255,255,255,0.016), rgba(255,255,255,0) 160px), ${p.panel}`,
    border: `1px solid ${p.line}`,
    boxShadow: `${lit}, 0 0 0 1px rgba(0,0,0,0.32), 0 24px 48px -28px rgba(2,3,12,0.9)`,
};

// Small parts -------------------------------------------------------------------------------

function TrafficLights() {
    return (
        <span className="absolute left-[18px] top-[16px] z-40 flex items-center gap-2" aria-hidden>
            <span className="size-3 rounded-full bg-[#ff5f57]" />
            <span className="size-3 rounded-full bg-[#febc2e]" />
            <span className="size-3 rounded-full bg-[#28c840]" />
        </span>
    );
}

/** What an agent is doing. Amber only when it waits for you, red only when it failed. */
function Mark({ state }: { state: AgentState }) {
    if (state === "idle") return null;
    const label = agentStateLabels[state];
    if (state === "working") {
        return <span role="img" aria-label={label} title={label} className="ide-pulse block size-[7px] shrink-0 rounded-full" style={{ boxShadow: `inset 0 0 0 1.5px ${p.soft}` }} />;
    }
    const color = state === "needs-you" ? p.amber : state === "error" ? p.red : p.text;
    return <span role="img" aria-label={label} title={label} className="block size-[6px] shrink-0 rounded-full" style={{ background: color, boxShadow: state === "needs-you" ? "0 0 0 3px rgba(245,181,68,0.16)" : undefined }} />;
}

/** Lines added and removed. Grey in lists of workspaces, green and red where the diff is the subject. */
function Counts({ added, removed, colored = false, className = "" }: { added: number | string; removed: number | string; colored?: boolean; className?: string }) {
    return (
        <span className={`shrink-0 whitespace-nowrap tabular-nums ${className}`} style={{ color: p.mute }}>
            <span style={{ color: colored ? p.green : undefined }}>+{added}</span>
            <span className="ml-1.5" style={{ color: colored ? p.red : undefined }}>
                {MINUS}
                {removed}
            </span>
        </span>
    );
}

function Key({ children, onAccent = false }: { children: React.ReactNode; onAccent?: boolean }) {
    return (
        <kbd
            className="inline-flex h-[18px] min-w-[18px] items-center justify-center rounded-[5px] px-1 font-inter text-[11px] font-medium"
            style={onAccent ? { background: "rgba(13,14,18,0.16)", color: "rgba(13,14,18,0.8)" } : { background: "rgba(255,255,255,0.05)", color: p.soft, boxShadow: `inset 0 1px 0 rgba(255,255,255,0.06), inset 0 0 0 1px ${p.line}, 0 1px 0 rgba(0,0,0,0.4)` }}
        >
            {children}
        </kbd>
    );
}

function IconButton({ label, onClick, disabled = false, size = 28, children }: { label: string; onClick?: () => void; disabled?: boolean; size?: number; children: React.ReactNode }) {
    return (
        <button
            type="button"
            aria-label={label}
            title={label}
            onClick={onClick}
            disabled={disabled}
            className={`flex shrink-0 items-center justify-center rounded-[7px] text-[var(--mute)] transition-colors duration-150 hover:bg-[var(--hover)] hover:text-[var(--text)] disabled:opacity-35 disabled:hover:bg-transparent disabled:hover:text-[var(--mute)] ${ring}`}
            style={{ width: size, height: size }}
        >
            {children}
        </button>
    );
}

/** A tab drawn as a soft plate. The chat you are in takes the periwinkle tone, everything else a neutral one. */
function pill(active: boolean): string {
    return `flex h-7 shrink-0 items-center gap-2 rounded-[7px] px-2.5 text-[13px] font-medium transition-colors duration-150 ${active ? "" : "text-[var(--mute)] hover:bg-[var(--hover)] hover:text-[var(--soft)]"} ${ring}`;
}

const neutralPlate: React.CSSProperties = { background: p.selected, color: p.text, boxShadow: lit };
const accentPlate: React.CSSProperties = { background: p.accentSoft, color: "#E9EAFF", boxShadow: "inset 0 1px 0 rgba(168,176,255,0.10)" };

// Left: workspaces --------------------------------------------------------------------------

function WorkspaceRow({ row, selected, onSelect }: { row: Workspace; selected: boolean; onSelect: () => void }) {
    const speaks = row.agent === "needs-you" || row.agent === "error" || row.agent === "unread";
    return (
        <button
            type="button"
            onClick={onSelect}
            aria-current={selected ? "true" : undefined}
            className={`block w-full rounded-[8px] px-2.5 py-[7px] text-left transition-colors duration-150 ${selected ? "" : "hover:bg-[var(--hover)]"} ${ring}`}
            style={selected ? { background: p.selected, boxShadow: lit } : undefined}
        >
            <span className="flex items-center gap-2">
                <span className="flex w-2 shrink-0 justify-center">
                    <Mark state={row.agent} />
                </span>
                <span className="min-w-0 flex-1 truncate text-[13.5px] font-medium" style={{ color: selected || speaks ? p.text : p.soft }}>
                    {row.title}
                </span>
                <Counts added={compact(row.added)} removed={compact(row.removed)} className="text-[11.5px]" />
            </span>
            <span className="mt-[3px] flex items-center gap-1.5 pl-4 text-[12.5px] leading-[18px]" style={{ color: p.mute }}>
                {row.host !== "home" ? (
                    <span className="shrink-0 rounded-[4px] px-[5px] text-[11px] leading-[16px]" style={{ background: "rgba(255,255,255,0.055)", color: p.soft }} title={`Runs on ${hosts[row.host].name}`}>
                        {hosts[row.host].name}
                    </span>
                ) : null}
                <span className="truncate">{row.preview}</span>
            </span>
        </button>
    );
}

function Sidebar({ width, hide }: { width: number; hide: () => void }) {
    const { workspace, selectWorkspace } = useIde();
    // Finished work stays out of the way until it is asked for.
    const [folded, setFolded] = useState<Set<string>>(new Set(["done"]));
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    const fold = (id: string) =>
        setFolded((set) => {
            const next = new Set(set);
            if (next.has(id)) next.delete(id);
            else next.add(id);
            return next;
        });
    const arc = 2 * Math.PI * 5.5;

    return (
        <aside className="flex h-full shrink-0 flex-col" style={{ width }} aria-label="Workspaces">
            <div className="flex h-11 shrink-0 items-center justify-end gap-0.5 pr-2">
                <IconButton label="Hide workspaces (Cmd-B)" onClick={hide}>
                    <PanelLeft size={15} strokeWidth={1.6} />
                </IconButton>
                <IconButton label="New workspace">
                    <Plus size={16} strokeWidth={1.6} />
                </IconButton>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !folded.has(group.id);
                    return (
                        <section key={group.id} className="mt-4 first:mt-1">
                            <button type="button" onClick={() => fold(group.id)} aria-expanded={open} className={`group flex h-7 w-full items-center gap-2 rounded-[7px] px-2.5 text-left text-[12px] font-medium text-[var(--mute)] transition-colors duration-150 hover:text-[var(--soft)] ${ring}`}>
                                {group.label}
                                <span className="font-normal tabular-nums">{rows.length}</span>
                                <ChevronRight size={13} strokeWidth={1.75} className={`ml-auto transition-[opacity,transform] duration-150 group-hover:opacity-100 group-focus-visible:opacity-100 ${open ? "rotate-90 opacity-0" : ""}`} />
                            </button>
                            {open ? (
                                <div className="mt-0.5 space-y-px">
                                    {rows.map((row) => (
                                        <WorkspaceRow key={row.id} row={row} selected={row.id === workspace.id} onSelect={() => selectWorkspace(row.id)} />
                                    ))}
                                </div>
                            ) : null}
                        </section>
                    );
                })}
            </div>
            <div className="flex h-12 shrink-0 items-center gap-2.5 px-[18px]" title={`${org.account}, 5-hour window`}>
                <span className="flex size-[22px] shrink-0 items-center justify-center rounded-[6px] text-[11px] font-semibold" style={{ background: "rgba(255,255,255,0.07)", color: p.text, boxShadow: lit }}>
                    {org.initial}
                </span>
                <span className="min-w-0 flex-1 truncate text-[13px] font-medium" style={{ color: p.soft }}>
                    {org.name}
                </span>
                <svg width="14" height="14" viewBox="0 0 14 14" className="shrink-0 -rotate-90" aria-hidden>
                    <circle cx="7" cy="7" r="5.5" fill="none" stroke="rgba(255,255,255,0.10)" strokeWidth="1.75" />
                    <circle cx="7" cy="7" r="5.5" fill="none" stroke={p.soft} strokeWidth="1.75" strokeLinecap="round" strokeDasharray={`${(arc * org.usage) / 100} ${arc}`} />
                </svg>
                <span className="shrink-0 text-[12px] tabular-nums" style={{ color: p.mute }}>
                    {org.usage}% used
                </span>
            </div>
        </aside>
    );
}

// Center: the chat ---------------------------------------------------------------------------

function ToolRow({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-7 items-center gap-3 text-[13px]">
            <span className="w-[60px] shrink-0" style={{ color: p.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className={`min-w-0 truncate rounded-[4px] text-[var(--soft)] transition-colors duration-150 hover:text-[var(--text)] ${ring}`}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="min-w-0 truncate font-jetbrains text-[12.5px] tracking-normal" style={{ color: p.soft }}>
                    {call.kind === "search" ? call.query : call.kind === "app" ? call.target : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: p.mute }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} colored /> : null}
                {call.kind === "bash" ? <span style={{ color: call.ok ? undefined : p.red }}>{`${call.result}, ${call.seconds}s`}</span> : null}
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
                className={`-ml-2 flex h-7 w-[calc(100%+16px)] items-center gap-1.5 rounded-[7px] px-2 text-left text-[13px] text-[var(--soft)] transition-colors duration-150 hover:bg-[var(--hover)] hover:text-[var(--text)] ${ring}`}
            >
                <ChevronRight size={13} strokeWidth={1.75} className={`-ml-0.5 shrink-0 transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ color: p.mute }} />
                {block.summary}
                {only && only.kind === "bash" ? (
                    <span className="ml-auto flex shrink-0 items-center gap-1.5 text-[12.5px]" style={{ color: only.ok ? p.mute : p.red }}>
                        {only.ok ? <Check size={13} strokeWidth={1.75} /> : <X size={13} strokeWidth={1.75} />}
                        {only.result}
                    </span>
                ) : null}
            </button>
            <AnimatePresence initial={false}>
                {open ? (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: reduce ? 0 : 0.16, ease }} className="overflow-hidden">
                        <div className="ml-[5px] mt-1 border-l py-0.5 pl-[17px]" style={{ borderColor: p.lineStrong }}>
                            {block.calls.map((call, index) => (
                                <ToolRow key={index} call={call} />
                            ))}
                        </div>
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </div>
    );
}

/** The one place where an agent waits for you: the only amber on the page, and the only primary button. */
function Approval({ block }: { block: Extract<ChatBlock, { type: "approval" }> }) {
    const { approval, answerApproval } = useIde();
    const pending = approval === "pending";
    const host = hosts[block.host];

    // Enter allows, as the keycap says, unless the owner is typing or a button has the focus.
    useEffect(() => {
        if (!pending) return;
        const onKey = (event: KeyboardEvent) => {
            const target = event.target as HTMLElement | null;
            const busy = target ? ["TEXTAREA", "INPUT", "BUTTON"].includes(target.tagName) : false;
            if (event.key !== "Enter" || busy || event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
            event.preventDefault();
            answerApproval("allowed");
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [pending, answerApproval]);

    return (
        <div
            className="relative overflow-hidden rounded-[10px] p-3.5"
            style={{ background: p.raised, border: `1px solid ${pending ? "rgba(245,181,68,0.16)" : p.line}`, boxShadow: `${lit}, 0 12px 28px -16px rgba(2,3,12,0.8)` }}
        >
            {pending ? <span aria-hidden className="pointer-events-none absolute inset-x-0 top-0 h-px" style={{ background: "linear-gradient(90deg, rgba(245,181,68,0.6), rgba(245,181,68,0) 60%)" }} /> : null}
            <div className="flex items-center gap-2.5 text-[13.5px]" style={{ color: p.soft }}>
                {pending ? <span className="ml-0.5 block size-[6px] shrink-0 rounded-full" style={{ background: p.amber, boxShadow: "0 0 0 3px rgba(245,181,68,0.16)" }} /> : null}
                <span>
                    {block.title} on{" "}
                    <span className="font-medium" style={{ color: p.text }}>
                        {host.name}
                    </span>
                </span>
            </div>
            <div className="mt-3 overflow-x-auto whitespace-pre rounded-[7px] px-3 py-2 font-jetbrains text-[13px] leading-[22px] tracking-normal" style={{ background: p.base, border: `1px solid ${p.line}`, color: p.text }}>
                <span className="select-none" style={{ color: p.faint }}>
                    ${" "}
                </span>
                {block.command}
            </div>
            {pending ? (
                <div className="mt-3.5 flex items-center gap-2">
                    <button
                        type="button"
                        onClick={() => answerApproval("allowed")}
                        className={`flex h-[30px] items-center gap-2 rounded-[7px] bg-[var(--accent)] pl-3 pr-1.5 text-[13px] font-semibold transition-colors duration-150 hover:bg-[var(--accent-hover)] ${ring}`}
                        style={{ color: p.ink, boxShadow: "inset 0 1px 0 rgba(255,255,255,0.28), 0 1px 2px rgba(4,5,20,0.5)" }}
                    >
                        Allow
                        <Key onAccent>
                            <CornerDownLeft size={11} strokeWidth={2.25} />
                        </Key>
                    </button>
                    <button
                        type="button"
                        onClick={() => answerApproval("always")}
                        className={`flex h-[30px] items-center rounded-[7px] bg-white/[0.06] px-3 text-[13px] font-medium transition-colors duration-150 hover:bg-white/[0.1] ${ring}`}
                        style={{ color: p.text, boxShadow: `inset 0 1px 0 rgba(255,255,255,0.05), inset 0 0 0 1px ${p.line}` }}
                    >
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className={`flex h-[30px] items-center rounded-[7px] px-3 text-[13px] font-medium text-[var(--soft)] transition-colors duration-150 hover:bg-[var(--hover)] hover:text-[var(--text)] ${ring}`}>
                        Deny
                    </button>
                </div>
            ) : (
                <div className="mt-3 flex items-center gap-2 text-[13px]" style={{ color: approval === "denied" ? p.red : p.soft }}>
                    {approval === "denied" ? <X size={14} strokeWidth={1.75} /> : <Check size={14} strokeWidth={1.75} />}
                    {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                </div>
            )}
        </div>
    );
}

const proseCode = "whitespace-nowrap rounded-[5px] bg-white/[0.06] px-[5px] py-[1.5px] font-jetbrains text-[0.85em] tracking-normal";

function Block({ block, id }: { block: ChatBlock; id: string }) {
    if (block.type === "text") {
        return (
            <RichText
                text={block.text}
                className="space-y-3 text-[15px] leading-[1.68] [text-wrap:pretty]"
                codeClassName={`${proseCode} text-[#DFE1EC]`}
                linkClassName={`cursor-pointer rounded-[3px] font-jetbrains text-[0.85em] tracking-normal text-[#CCD0FA] underline decoration-[rgba(204,208,250,0.32)] decoration-1 underline-offset-[5px] transition-colors duration-150 hover:text-[var(--accent-hover)] hover:decoration-[var(--accent-hover)] ${ring}`}
                boldClassName="font-semibold text-[#F2F3F7]"
                bulletClassName="text-[#676C81]"
                listClassName="space-y-2"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-baseline gap-2.5 text-[13px] leading-5">
                <span className="shrink-0" style={{ color: p.soft }}>
                    Thought for {block.seconds}s
                </span>
                <span className="truncate" style={{ color: p.mute }}>
                    {block.text}
                </span>
            </div>
        );
    }
    if (block.type === "tools") return <ToolGroup block={block} id={id} />;
    return <Approval block={block} />;
}

function Message({ message, model }: { message: ChatMessage; model: string }) {
    if (message.role === "user") {
        return (
            <div className="flex flex-col items-end">
                <div className="max-w-[88%] rounded-[10px] px-3.5 py-2.5" style={{ background: p.raised, border: `1px solid ${p.line}`, boxShadow: lit, color: p.text }}>
                    {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} className="text-[15px] leading-[1.6] [text-wrap:pretty]" codeClassName={proseCode} /> : null))}
                </div>
                <span className="mt-1.5 pr-0.5 text-[12px] tabular-nums" style={{ color: p.mute }}>
                    {message.time}
                </span>
            </div>
        );
    }
    return (
        <div className="space-y-3.5" style={{ color: p.prose }}>
            {message.blocks.map((block, index) => (
                <Block key={index} block={block} id={`${message.id}-${index}`} />
            ))}
            <div className="pt-0.5 text-[12px] tabular-nums" style={{ color: p.mute }}>
                {model}, {message.time}
                {message.seconds ? `, worked for ${message.seconds}s` : ""}
            </div>
        </div>
    );
}

// The soft edge of a scrolling area, in place of a hairline.
const fadeEdges: React.CSSProperties = {
    maskImage: "linear-gradient(to bottom, transparent 0, #000 24px, #000 calc(100% - 24px), transparent 100%)",
    WebkitMaskImage: "linear-gradient(to bottom, transparent 0, #000 24px, #000 calc(100% - 24px), transparent 100%)",
};

const fadeBottom: React.CSSProperties = {
    maskImage: "linear-gradient(to bottom, #000 calc(100% - 28px), transparent 100%)",
    WebkitMaskImage: "linear-gradient(to bottom, #000 calc(100% - 28px), transparent 100%)",
};

function ChatView() {
    const { chat, workspace } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto" style={fadeEdges}>
            <div className="mx-auto flex min-h-full w-full max-w-[580px] flex-col gap-8 px-7 pb-8 pt-7">
                {chat.messages.length === 0 ? (
                    <div className="m-auto flex flex-col items-center pb-6 text-center">
                        <span className="flex size-10 items-center justify-center rounded-[10px]" style={{ background: p.raised, border: `1px solid ${p.line}`, boxShadow: lit, color: p.soft }}>
                            <MessageSquare size={18} strokeWidth={1.5} />
                        </span>
                        <h2 className="mt-4 text-[17px] font-semibold tracking-[-0.02em]" style={{ color: p.text }}>
                            What should we work on?
                        </h2>
                        <p className="mt-1.5 max-w-[340px] text-[14px] leading-[1.6]" style={{ color: p.soft }}>
                            This chat starts fresh in {workspace.title}, on {hosts[workspace.host].name}.
                        </p>
                    </div>
                ) : null}
                {chat.messages.map((message) => (
                    <Message key={message.id} message={message} model={chat.model} />
                ))}
                {chat.state === "working" ? (
                    <div className="flex items-center gap-2.5 text-[13px]" style={{ color: p.soft }} role="status">
                        <span className="flex items-center gap-[3px]" aria-hidden>
                            {[0, 1, 2].map((dot) => (
                                <span key={dot} className="ide-pulse block size-1 rounded-full" style={{ background: p.soft, animationDelay: `${dot * 0.22}s` }} />
                            ))}
                        </span>
                        Working
                    </div>
                ) : null}
            </div>
        </div>
    );
}

function Menu({ open, width, label, children }: { open: boolean; width: number; label: string; children: React.ReactNode }) {
    const reduce = useReducedMotion();
    return (
        <AnimatePresence>
            {open ? (
                <motion.div
                    role="menu"
                    aria-label={label}
                    initial={{ opacity: 0, y: 4, scale: 0.98 }}
                    animate={{ opacity: 1, y: 0, scale: 1 }}
                    exit={{ opacity: 0, y: 2, scale: 0.99 }}
                    transition={{ duration: reduce ? 0 : 0.14, ease }}
                    className="absolute bottom-[calc(100%+8px)] left-0 z-40 origin-bottom-left rounded-[10px] p-1"
                    style={{ width, background: p.lifted, border: `1px solid ${p.lineStrong}`, boxShadow: `inset 0 1px 0 rgba(255,255,255,0.05), 0 0 0 1px rgba(0,0,0,0.4), 0 20px 44px -12px rgba(2,3,14,0.85)` }}
                >
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
    return (
        <button type="button" role="menuitemradio" aria-checked={selected} onClick={onClick} className={`flex h-8 w-full items-center gap-2 rounded-[6px] pl-2.5 pr-2 text-left text-[13px] transition-colors duration-100 hover:bg-white/[0.06] ${ring}`} style={{ color: p.text }}>
            <span className="flex min-w-0 flex-1 items-baseline gap-2">{children}</span>
            {selected ? <Check size={14} strokeWidth={2} className="shrink-0" style={{ color: p.accent }} /> : null}
        </button>
    );
}

function PickerButton({ open, onClick, shot, children }: { open: boolean; onClick: () => void; shot?: string; children: React.ReactNode }) {
    return (
        <button
            type="button"
            data-shot={shot}
            aria-haspopup="menu"
            aria-expanded={open}
            onClick={onClick}
            className={`flex h-7 items-center gap-1 rounded-[7px] pl-2 pr-1.5 text-[13px] transition-colors duration-150 hover:bg-[var(--hover)] hover:text-[var(--text)] ${open ? "bg-[var(--hover)] text-[var(--text)]" : "text-[var(--soft)]"} ${ring}`}
        >
            {children}
            <ChevronRight size={12} strokeWidth={1.75} className="rotate-90" style={{ color: p.mute }} />
        </button>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const host = hosts[workspace.host];
    const ready = draft.trim().length > 0;
    return (
        <div className="shrink-0">
            <div className="mx-auto w-full max-w-[580px] px-7 pb-6">
                <div
                    className="rounded-[10px] border border-[var(--line)] shadow-[inset_0_1px_0_rgba(255,255,255,0.045),0_14px_32px_-18px_rgba(2,3,12,0.9)] transition-[border-color,box-shadow] duration-150 has-[textarea:focus]:border-[rgba(139,147,255,0.5)] has-[textarea:focus]:shadow-[inset_0_1px_0_rgba(255,255,255,0.045),0_0_0_3px_rgba(139,147,255,0.12),0_14px_32px_-18px_rgba(2,3,12,0.9)]"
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
                        placeholder="Ask for a change, @ for files, / for skills"
                        aria-label="Message"
                        className="block w-full resize-none bg-transparent px-3.5 pb-1 pt-3 text-[15px] leading-[1.6] outline-none placeholder:text-[var(--mute)]"
                        style={{ color: p.text }}
                    />
                    <div ref={ref} className="flex items-center gap-0.5 px-1.5 pb-1.5">
                        <IconButton label="Attach a file">
                            <Paperclip size={15} strokeWidth={1.6} />
                        </IconButton>
                        <div className="relative">
                            <PickerButton shot="model" open={menu === "model"} onClick={() => setMenu(menu === "model" ? null : "model")}>
                                {model.name}
                            </PickerButton>
                            <Menu open={menu === "model"} width={308} label="Model">
                                {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                                    <div key={agent} className={index > 0 ? "mt-1" : ""}>
                                        <div className="px-2.5 pb-1 pt-1.5 text-[12px] font-medium" style={{ color: p.mute }}>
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
                                                    <span className="shrink-0 font-medium">{item.name}</span>
                                                    <span className="truncate text-[12.5px]" style={{ color: p.mute }}>
                                                        {item.note}
                                                    </span>
                                                </MenuItem>
                                            ))}
                                    </div>
                                ))}
                            </Menu>
                        </div>
                        <div className="relative">
                            <PickerButton open={menu === "effort"} onClick={() => setMenu(menu === "effort" ? null : "effort")}>
                                {effort}
                            </PickerButton>
                            <Menu open={menu === "effort"} width={196} label="Effort">
                                <div className="px-2.5 pb-1 pt-1.5 text-[12px] font-medium" style={{ color: p.mute }}>
                                    Effort
                                </div>
                                {efforts.map((item, level) => (
                                    <MenuItem
                                        key={item}
                                        selected={item === effort}
                                        onClick={() => {
                                            setEffort(item);
                                            setMenu(null);
                                        }}
                                    >
                                        <span className="flex shrink-0 items-end gap-[2px] self-center" aria-hidden>
                                            {efforts.map((_, bar) => (
                                                <span key={bar} className="block w-[2px] rounded-full" style={{ height: 4 + bar * 2, background: bar <= level ? p.soft : "rgba(255,255,255,0.12)" }} />
                                            ))}
                                        </span>
                                        <span className="ml-1 font-medium">{item}</span>
                                    </MenuItem>
                                ))}
                            </Menu>
                        </div>
                        <span className="ml-auto mr-1.5 truncate text-[12.5px]" style={{ color: p.mute }}>
                            Runs on {host.name}
                        </span>
                        <IconButton label="Dictate">
                            <Mic size={15} strokeWidth={1.6} />
                        </IconButton>
                        <button
                            type="button"
                            onClick={send}
                            disabled={!ready}
                            aria-label="Send"
                            title="Send (Enter)"
                            className={`ml-0.5 flex size-7 shrink-0 items-center justify-center rounded-[7px] transition-colors duration-150 ${ready ? "bg-[var(--accent)] hover:bg-[var(--accent-hover)]" : "bg-white/[0.06]"} ${ring}`}
                            style={{ color: ready ? p.ink : p.mute, boxShadow: ready ? "inset 0 1px 0 rgba(255,255,255,0.28)" : lit }}
                        >
                            <ArrowUp size={15} strokeWidth={2} />
                        </button>
                    </div>
                </div>
            </div>
        </div>
    );
}

// Center: a file -----------------------------------------------------------------------------

function Editor({ path }: { path: string }) {
    const { canGoBack, goBack } = useIde();
    const parts = path.split("/");
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex h-9 shrink-0 items-center gap-1.5 pl-2.5 pr-4 text-[12.5px]">
                <IconButton label="Go back to the last place" onClick={goBack} disabled={!canGoBack} size={24}>
                    <ArrowLeft size={14} strokeWidth={1.75} />
                </IconButton>
                <span className="flex min-w-0 items-center gap-1.5 overflow-hidden whitespace-nowrap" style={{ color: p.mute }}>
                    {parts.map((part, index) => (
                        <Fragment key={index}>
                            <span className={index === parts.length - 1 ? "font-medium" : ""} style={{ color: index === parts.length - 1 ? p.text : undefined }}>
                                {part}
                            </span>
                            {index === parts.length - 1 ? null : <span style={{ color: p.faint }}>/</span>}
                        </Fragment>
                    ))}
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-1.5 pl-4" style={{ color: p.mute }}>
                    <Key>{"\u2318"}</Key>
                    click a name to open its definition
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                <CodeView path={path} syntax={syntax} chrome={codeChrome} className="font-jetbrains text-[13px] leading-[22px] tracking-normal" gutterWidth={60} padTop={6} />
            </div>
        </div>
    );
}

function CenterTabs() {
    const { chats, chat, selectChat, newChat, center, setCenter, openFiles, activeFile, openFile, closeFile } = useIde();
    const showingCode = center === "code" && activeFile !== null;
    return (
        <div className="flex h-11 shrink-0 items-center gap-2 px-2">
            <div className="flex min-w-0 flex-1 items-center gap-0.5 overflow-x-auto p-0.5 [scrollbar-width:none]" role="tablist" aria-label="Chats and files">
                {chats.map((item) => {
                    const active = !showingCode && item.id === chat.id;
                    return (
                        <button key={item.id} type="button" role="tab" aria-selected={active} onClick={() => selectChat(item.id)} className={pill(active)} style={active ? accentPlate : undefined}>
                            <Mark state={item.state} />
                            {item.title}
                        </button>
                    );
                })}
                <IconButton label="New chat" onClick={newChat}>
                    <Plus size={15} strokeWidth={1.6} />
                </IconButton>
                {openFiles.length ? <span className="mx-1.5 h-3.5 w-px shrink-0" style={{ background: p.lineStrong }} aria-hidden /> : null}
                {openFiles.map((path) => {
                    const active = showingCode && path === activeFile;
                    return (
                        <div key={path} className={`group flex h-7 shrink-0 items-center rounded-[7px] transition-colors duration-150 ${active ? "" : "hover:bg-[var(--hover)]"}`} style={active ? neutralPlate : undefined}>
                            <button type="button" role="tab" aria-selected={active} onClick={() => openFile(path)} className={`flex h-full items-center rounded-[7px] pl-2.5 pr-1 text-[13px] font-medium transition-colors duration-150 ${active ? "" : "text-[var(--mute)] group-hover:text-[var(--soft)]"} ${ring}`}>
                                {baseName(path)}
                            </button>
                            <button
                                type="button"
                                onClick={() => closeFile(path)}
                                aria-label={`Close ${baseName(path)}`}
                                className={`mr-1 flex size-5 items-center justify-center rounded-[5px] text-[var(--mute)] transition-[opacity,color,background-color] duration-150 hover:bg-white/[0.08] hover:text-[var(--text)] focus-visible:opacity-100 ${active ? "" : "opacity-0 group-hover:opacity-100"} ${ring}`}
                            >
                                <X size={12} strokeWidth={2} />
                            </button>
                        </div>
                    );
                })}
            </div>
            {showingCode ? (
                <button type="button" onClick={() => setCenter("chat")} className={`flex h-7 shrink-0 items-center gap-1.5 rounded-[7px] bg-white/[0.06] px-2.5 text-[13px] font-medium transition-colors duration-150 hover:bg-white/[0.1] ${ring}`} style={{ color: p.text, boxShadow: `inset 0 1px 0 rgba(255,255,255,0.05), inset 0 0 0 1px ${p.line}` }}>
                    <MessageSquare size={13} strokeWidth={1.75} style={{ color: p.soft }} />
                    Back to chat
                </button>
            ) : null}
        </div>
    );
}

// Right: changes, files, checks, search ------------------------------------------------------

/** "@@ -6,10 +6,14 @@ export type X = {" becomes "Line 6" and the name of the place, which is all a reader needs. */
function hunkLabel(text: string): { line: string; place: string } {
    const match = text.match(/^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@ ?(.*)$/);
    return match ? { line: `Line ${match[1]}`, place: match[2] } : { line: text, place: "" };
}

function DiffRow({ line, path }: { line: DiffLine; path: string }) {
    const { openFile } = useIde();
    if (line.kind === "hunk") {
        const label = hunkLabel(line.text);
        return (
            <div className="flex h-8 items-center whitespace-pre pl-4 pr-10 font-inter text-[12px] tracking-[-0.011em] [&:not(:first-child)]:mt-2" style={{ color: p.mute }}>
                {label.line}
                {label.place ? <span className="ml-3 font-jetbrains text-[12px] tracking-normal">{label.place}</span> : null}
            </div>
        );
    }
    const tone = line.kind === "add" ? "rgba(95,208,160,0.085)" : line.kind === "del" ? "rgba(242,119,122,0.085)" : undefined;
    const body = (
        <>
            <span className="w-11 shrink-0 select-none pr-3 text-right tabular-nums" style={{ color: p.faint }}>
                {line.newLine ?? ""}
            </span>
            <span className="w-4 shrink-0 select-none" style={{ color: line.kind === "add" ? p.green : p.red }}>
                {line.kind === "add" ? "+" : line.kind === "del" ? MINUS : " "}
            </span>
            <span className="pr-10" style={{ opacity: line.kind === "del" ? 0.72 : 1 }}>
                <CodeLine text={line.text} path={path} syntax={syntax} />
            </span>
        </>
    );
    if (!line.newLine) {
        return (
            <div className="flex whitespace-pre" style={{ background: tone }}>
                {body}
            </div>
        );
    }
    return (
        <button
            type="button"
            onClick={() => openFile(path, line.newLine)}
            title={`Open at line ${line.newLine}`}
            className={`flex w-full whitespace-pre text-left transition-[filter,background-color] duration-100 focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-[var(--accent)] ${tone ? "hover:brightness-[1.35]" : "hover:bg-[var(--hover)]"}`}
            style={{ background: tone }}
        >
            {body}
        </button>
    );
}

function ChangesView() {
    const { selectedChange, setSelectedChange } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 space-y-px px-2 pb-2">
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            aria-current={selected ? "true" : undefined}
                            className={`flex h-8 w-full items-center gap-2 rounded-[7px] px-2.5 text-left text-[13px] transition-colors duration-150 ${selected ? "" : "hover:bg-[var(--hover)]"} ${ring}`}
                            style={selected ? { background: p.selected, boxShadow: lit } : undefined}
                        >
                            <span className="shrink-0 font-medium" style={{ color: selected ? p.text : p.soft }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: p.mute }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} colored className="text-[12px]" />
                        </button>
                    );
                })}
            </div>
            <div className="relative min-h-0 flex-1" style={{ background: p.well, boxShadow: `inset 0 1px 0 ${p.line}` }}>
                <div className="h-full overflow-auto font-jetbrains text-[12.5px] leading-[21px] tracking-normal">
                    <div className="min-w-max pb-6 pt-1">
                        {change.diff.map((line, index) => (
                            <DiffRow key={index} line={line} path={change.path} />
                        ))}
                    </div>
                </div>
                <div className="pointer-events-none absolute inset-y-0 right-0 w-10" style={{ background: `linear-gradient(90deg, rgba(16,17,22,0), ${p.well})` }} aria-hidden />
            </div>
        </div>
    );
}

function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile, center } = useIde();
    return (
        <>
            {nodes.map((node) => {
                const dir = node.kind === "dir";
                const open = expanded.has(node.path);
                const active = center === "code" && node.path === activeFile;
                return (
                    <div key={node.path}>
                        <button
                            type="button"
                            onClick={() => (dir ? toggleFolder(node.path) : openFile(node.path))}
                            aria-expanded={dir ? open : undefined}
                            aria-current={active ? "true" : undefined}
                            className={`flex h-[26px] w-full items-center gap-1.5 rounded-[7px] pr-2.5 text-left text-[13px] transition-colors duration-150 ${active ? "" : "hover:bg-[var(--hover)]"} ${ring}`}
                            style={{ paddingLeft: 8 + depth * 14, ...(active ? { background: p.selected, boxShadow: lit } : {}) }}
                        >
                            <span className="flex w-3.5 shrink-0 justify-center" style={{ color: p.mute }}>
                                {dir ? <ChevronRight size={13} strokeWidth={1.75} className={`transition-transform duration-150 ${open ? "rotate-90" : ""}`} /> : null}
                            </span>
                            <span className="truncate" style={{ color: dir ? p.soft : p.text }}>
                                {node.name}
                            </span>
                            {node.mark ? (
                                <span className="ml-auto pl-3 text-[11.5px] font-medium" style={{ color: p.mute }} title={node.mark === "M" ? "Modified" : node.mark === "A" ? "Added" : "Untracked"}>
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

function ChecksView() {
    const passed = checks.filter((check) => check.state === "passed").length;
    const running = checks.filter((check) => check.state === "running").length;
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
            <div className="px-2.5 pb-4 pt-1">
                <div className="flex items-baseline justify-between text-[13px]">
                    <span className="font-medium" style={{ color: p.text }}>
                        {passed} of {checks.length} passed
                    </span>
                    {running ? (
                        <span className="text-[12.5px]" style={{ color: p.mute }}>
                            {running} running
                        </span>
                    ) : null}
                </div>
                <div className="mt-3 flex gap-1" aria-hidden>
                    {checks.map((check) => (
                        <span
                            key={check.name}
                            className={`h-[3px] flex-1 rounded-full ${check.state === "running" ? "ide-pulse" : ""}`}
                            style={{ background: check.state === "passed" ? "rgba(232,233,238,0.55)" : check.state === "failed" ? p.red : check.state === "running" ? "rgba(232,233,238,0.3)" : "rgba(255,255,255,0.08)" }}
                        />
                    ))}
                </div>
            </div>
            {checks.map((check) => (
                <div key={check.name} className="flex h-9 items-center gap-2.5 rounded-[7px] px-2.5 text-[13px] transition-colors duration-150 hover:bg-[var(--hover)]">
                    <span className="flex w-4 shrink-0 justify-center" style={{ color: check.state === "failed" ? p.red : check.state === "skipped" ? p.faint : p.soft }}>
                        {check.state === "passed" ? <Check size={14} strokeWidth={1.75} /> : null}
                        {check.state === "running" ? <LoaderCircle size={14} strokeWidth={1.75} className="animate-spin [animation-duration:1.6s] motion-reduce:animate-none" /> : null}
                        {check.state === "failed" ? <X size={14} strokeWidth={1.75} /> : null}
                        {check.state === "skipped" ? <Minus size={14} strokeWidth={1.75} /> : null}
                    </span>
                    <span style={{ color: check.state === "failed" ? p.red : check.state === "skipped" ? p.mute : p.text }}>{check.name}</span>
                    <span className="ml-auto text-[12.5px] tabular-nums" style={{ color: p.mute }}>
                        {check.state === "skipped" ? "Skipped" : check.state === "running" ? `Running for ${check.duration}` : check.duration}
                    </span>
                </div>
            ))}
        </div>
    );
}

function SearchView() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 px-3 pb-2 pt-0.5">
                <label className="flex h-8 items-center gap-2 rounded-[8px] border border-[var(--line)] px-2.5 shadow-[inset_0_1px_2px_rgba(0,0,0,0.25)] transition-[border-color,box-shadow] duration-150 focus-within:border-[rgba(139,147,255,0.55)] focus-within:shadow-[inset_0_1px_2px_rgba(0,0,0,0.25),0_0_0_3px_rgba(139,147,255,0.12)]" style={{ background: p.well }}>
                    <Search size={14} strokeWidth={1.75} className="shrink-0" style={{ color: p.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        spellCheck={false}
                        className="min-w-0 flex-1 bg-transparent text-[13px] outline-none placeholder:text-[var(--mute)]"
                        style={{ color: p.text }}
                    />
                </label>
                <p className="mt-2.5 px-0.5 text-[12.5px]" style={{ color: p.mute }}>
                    {results.length ? `${resultCount} results in ${results.length} files` : query.trim().length < 2 ? "Type two letters or more." : "No results found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                {results.map((file) => (
                    <div key={file.path} className="mt-2 first:mt-0">
                        <div className="flex h-7 items-center gap-2 px-2.5 text-[13px]">
                            <span className="shrink-0 font-medium" style={{ color: p.text }}>
                                {baseName(file.path)}
                            </span>
                            <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: p.mute }}>
                                {dirName(file.path)}
                            </span>
                            <span className="shrink-0 text-[12px] tabular-nums" style={{ color: p.mute }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className={`flex h-7 w-full items-center gap-3 rounded-[7px] px-2.5 text-left transition-colors duration-150 hover:bg-[var(--hover)] ${ring}`}>
                                <span className="w-5 shrink-0 text-right text-[11.5px] tabular-nums" style={{ color: p.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-jetbrains text-[12.5px] tracking-normal" style={{ color: p.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-[rgba(139,147,255,0.24)] text-[#F2F3FF]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

function Tools() {
    const { sideTab, setSideTab, openSearch } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    const tabs: { id: SideTab; label: string; count?: string }[] = [
        { id: "changes", label: "Changes", count: String(changes.length) },
        { id: "files", label: "Files" },
        { id: "checks", label: "Checks", count: `${passed}/${checks.length}` },
        { id: "search", label: "Search" },
    ];
    return (
        <section className="flex min-h-0 flex-1 flex-col overflow-hidden rounded-[10px]" style={sheet} aria-label="Workspace tools">
            <div className="flex h-11 shrink-0 items-center gap-0.5 px-2" role="tablist" aria-label="Tools">
                {tabs.map((tab) => {
                    const active = tab.id === sideTab;
                    return (
                        <button
                            key={tab.id}
                            type="button"
                            role="tab"
                            aria-selected={active}
                            data-shot={tab.id === "files" || tab.id === "checks" ? tab.id : undefined}
                            onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))}
                            className={pill(active)}
                            style={active ? neutralPlate : undefined}
                        >
                            {tab.label}
                            {tab.count ? (
                                <span className="-ml-0.5 text-[12px] font-normal tabular-nums" style={{ color: p.mute }}>
                                    {tab.count}
                                </span>
                            ) : null}
                        </button>
                    );
                })}
            </div>
            {sideTab === "changes" ? <ChangesView /> : null}
            {sideTab === "files" ? (
                <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-5" style={fadeBottom}>
                    <Tree nodes={fileTree} depth={0} />
                </div>
            ) : null}
            {sideTab === "checks" ? <ChecksView /> : null}
            {sideTab === "search" ? <SearchView /> : null}
        </section>
    );
}

// Right, below: terminals --------------------------------------------------------------------

function TermRow({ line }: { line: TermLine }) {
    if (line.kind === "ok") {
        const match = line.text.match(/^(\s*)(\u2714)(.*)$/);
        if (match) {
            return (
                <div className="min-h-[20px] whitespace-pre-wrap break-words" style={{ color: p.soft }}>
                    {match[1]}
                    <span style={{ color: p.green }}>{match[2]}</span>
                    {match[3]}
                </div>
            );
        }
    }
    const color = { prompt: p.text, out: p.soft, ok: p.text, err: p.red, dim: p.mute, head: p.text }[line.kind];
    return (
        <div className={`min-h-[20px] whitespace-pre-wrap break-words ${line.kind === "head" ? "font-medium" : ""}`} style={{ color }}>
            {line.text}
        </div>
    );
}

function TerminalCard({ height, hide }: { height?: number; hide: () => void }) {
    const { terminalId, setTerminalId } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const bodyRef = useRef<HTMLDivElement>(null);

    // A terminal shows its last lines, so each tab opens at the bottom.
    useEffect(() => {
        const element = bodyRef.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [terminal.id, height]);

    const prompt = (
        <>
            <span style={{ color: p.soft }}>{terminalCwd}</span>
            <span className="whitespace-pre" style={{ color: p.mute }}>
                {" \u276F "}
            </span>
        </>
    );
    return (
        <section className={`group/term flex shrink-0 flex-col overflow-hidden rounded-[10px] ${height === undefined ? "min-h-0 flex-1" : ""}`} style={{ ...sheet, height }} aria-label="Terminal">
            <div className="flex h-10 shrink-0 items-center gap-0.5 px-2">
                <div className="flex min-w-0 flex-1 items-center gap-0.5" role="tablist" aria-label="Terminals">
                    {terminals.map((item) => {
                        const active = item.id === terminal.id;
                        return (
                            <button key={item.id} type="button" role="tab" aria-selected={active} onClick={() => setTerminalId(item.id)} className={pill(active)} style={active ? neutralPlate : undefined}>
                                {item.title}
                                <span className="-ml-0.5 text-[12px] font-normal" style={{ color: p.mute }}>
                                    {hosts[item.host].name}
                                </span>
                            </button>
                        );
                    })}
                </div>
                <span className="opacity-0 transition-opacity duration-150 focus-within:opacity-100 group-hover/term:opacity-100">
                    <IconButton label="Hide terminal (Cmd-J)" onClick={hide} size={24}>
                        <X size={13} strokeWidth={1.75} />
                    </IconButton>
                </span>
            </div>
            <div ref={bodyRef} className="min-h-0 flex-1 overflow-y-auto px-4 pb-3 pt-1 font-jetbrains text-[12.5px] leading-[20px] tracking-normal">
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className="mt-2 whitespace-pre-wrap break-words first:mt-0">
                            {prompt}
                            <span style={{ color: p.text }}>{line.text}</span>
                        </div>
                    ) : (
                        <TermRow key={index} line={line} />
                    ),
                )}
                <div className="mt-2 flex items-center">
                    {prompt}
                    <span className="ide-caret inline-block h-[15px] w-[7px] rounded-[1px]" style={{ background: p.accent }} />
                </div>
            </div>
        </section>
    );
}

// The window ---------------------------------------------------------------------------------

export default function Nocturne() {
    const { workspace, center, activeFile } = useIde();
    const { sidebarOpen, setSidebarOpen, toolsOpen, setToolsOpen, terminalOpen, setTerminalOpen } = usePanels();
    const [sidebarWidth, setSidebarWidth] = useStored("v02.sidebar", sizes.sidebar.initial);
    const [toolsWidth, setToolsWidth] = useStored("v02.tools", sizes.tools.initial);
    const [terminalHeight, setTerminalHeight] = useStored("v02.terminal", sizes.terminal.initial);
    const reduce = useReducedMotion();
    const fold = { duration: reduce ? 0 : 0.18, ease };
    const file = center === "code" ? activeFile : null;
    const rightOpen = toolsOpen || terminalOpen;

    return (
        <div
            // Code never takes ligatures: in a diff, ">=" must stay two characters.
            className="relative flex h-[100dvh] min-w-[1180px] overflow-hidden font-inter text-[13px] antialiased [&_.font-jetbrains]:[font-variant-ligatures:none]"
            style={{
                ...vars,
                background: `radial-gradient(1100px 640px at 0% 0%, ${p.glow}, rgba(116,124,255,0) 62%), ${p.base}`,
                boxShadow: "inset 0 1px 0 rgba(255,255,255,0.05)",
                color: p.text,
                letterSpacing: "-0.011em",
            }}
        >
            <TrafficLights />
            <AnimatePresence initial={false}>
                {sidebarOpen ? (
                    <motion.div key="sidebar" className="h-full shrink-0 overflow-hidden" initial={{ width: 0, opacity: 0 }} animate={{ width: "auto", opacity: 1 }} exit={{ width: 0, opacity: 0 }} transition={fold}>
                        <Sidebar width={sidebarWidth} hide={() => setSidebarOpen(false)} />
                    </motion.div>
                ) : null}
            </AnimatePresence>
            <div className="flex min-w-0 flex-1 flex-col">
                <motion.header className="flex h-11 shrink-0 items-center gap-3 pr-2" initial={false} animate={{ paddingLeft: sidebarOpen ? 18 : 84 }} transition={fold}>
                    {sidebarOpen ? null : (
                        <IconButton label="Show workspaces (Cmd-B)" onClick={() => setSidebarOpen(true)}>
                            <PanelLeft size={15} strokeWidth={1.6} />
                        </IconButton>
                    )}
                    <h1 className="shrink-0 text-[13.5px] font-semibold tracking-[-0.016em]" style={{ color: p.text }}>
                        {workspace.title}
                    </h1>
                    <span className="flex min-w-0 items-center gap-1.5 text-[12.5px]" style={{ color: p.mute }}>
                        <GitBranch size={13} strokeWidth={1.75} className="shrink-0" />
                        <span className="truncate">{workspace.branch}</span>
                    </span>
                    <div className="ml-auto flex shrink-0 items-center gap-0.5">
                        <button type="button" className={`mr-1.5 flex h-7 items-center gap-1.5 rounded-[7px] bg-white/[0.05] px-2.5 text-[12.5px] font-medium transition-colors duration-150 hover:bg-white/[0.09] ${ring}`} style={{ color: p.text, boxShadow: `inset 0 1px 0 rgba(255,255,255,0.05), inset 0 0 0 1px ${p.line}` }}>
                            <GitPullRequest size={13} strokeWidth={1.75} style={{ color: p.soft }} />
                            {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                        </button>
                        <IconButton label={terminalOpen ? "Hide terminal (Cmd-J)" : "Show terminal (Cmd-J)"} onClick={() => setTerminalOpen(!terminalOpen)}>
                            <PanelBottom size={15} strokeWidth={1.6} />
                        </IconButton>
                        <IconButton label={toolsOpen ? "Hide tools (Cmd-Alt-B)" : "Show tools (Cmd-Alt-B)"} onClick={() => setToolsOpen(!toolsOpen)}>
                            <PanelRight size={15} strokeWidth={1.6} />
                        </IconButton>
                    </div>
                </motion.header>
                <div className="flex min-h-0 flex-1 pb-2 pr-2" style={{ paddingLeft: sidebarOpen ? 0 : 8 }}>
                    <div className="relative min-w-0 flex-1">
                        <main className="flex h-full flex-col overflow-hidden rounded-[10px]" style={sheet}>
                            <CenterTabs />
                            {file ? (
                                <Editor path={file} />
                            ) : (
                                <>
                                    <ChatView />
                                    <Composer />
                                </>
                            )}
                        </main>
                        {sidebarOpen ? <Sash axis="x" value={sidebarWidth} set={setSidebarWidth} min={sizes.sidebar.min} max={sizes.sidebar.max} className="-left-[4px]" color={sashColor} /> : null}
                        {rightOpen ? <Sash axis="x" value={toolsWidth} set={setToolsWidth} min={sizes.tools.min} max={sizes.tools.max} invert className="-right-[8px]" color={sashColor} /> : null}
                    </div>
                    <AnimatePresence initial={false}>
                        {rightOpen ? (
                            <motion.div key="right" className="h-full shrink-0 overflow-hidden" initial={{ width: 0, opacity: 0 }} animate={{ width: "auto", opacity: 1 }} exit={{ width: 0, opacity: 0 }} transition={fold}>
                                <div className="relative flex h-full flex-col gap-2 pl-2" style={{ width: toolsWidth + 8 }}>
                                    {toolsOpen ? <Tools /> : null}
                                    {terminalOpen ? <TerminalCard height={toolsOpen ? terminalHeight : undefined} hide={() => setTerminalOpen(false)} /> : null}
                                    {toolsOpen && terminalOpen ? (
                                        <div className="absolute left-2 right-0 h-0" style={{ bottom: terminalHeight + 8 }}>
                                            <Sash axis="y" value={terminalHeight} set={setTerminalHeight} min={sizes.terminal.min} max={sizes.terminal.max} invert className="top-0" color={sashColor} />
                                        </div>
                                    ) : null}
                                </div>
                            </motion.div>
                        ) : null}
                    </AnimatePresence>
                </div>
            </div>
        </div>
    );
}
