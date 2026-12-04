"use client";

import { useEffect, useId, useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowLeft, ArrowUp, Check, ChevronDown, ChevronRight, ChevronUp, CircleDashed, FileCode, FileJson, FileText, Folder, FolderOpen, GitBranch, MessageSquare, Mic, Minus, PanelLeft, PanelRight, Paperclip, Plus, Search, Settings2, X } from "lucide-react";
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
    type Check as CheckRow,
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

// Kinari: the color of undyed cloth and paper. Japanese stationery: unbleached paper, indigo ink, one red seal.
// Everything is ink on paper. The vermilion seal is the only red, and it sits only where an agent waits for you.
// The workspaces are an index written on the desk, the chat is a notebook page, the tools are a second page
// with the tabs of a paper organizer, and the terminal is a slip under it.

const k = {
    paper: "#EFEDE6", // the desk: the window, the index, a note of the owner
    sheet: "#F7F5EF", // a page: the chat, the tools, the terminal
    leaf: "#FCFBF7", // a fresh slip: the composer, a menu, the approval card
    shade: "#E7E4DA", // paper in shadow: the tabs behind, a row under the pointer
    rule: "#D9D5C8", // ruled lines and the edge of a sheet
    edge: "#CBC6B8", // the outline of a button or a field
    ink: "#22304A", // indigo: text, and the one solid button
    soft: "#566075", // ink diluted once: secondary text
    faint: "#687083", // ink diluted twice: notes on a sheet
    mute: "#9BA1AC", // marks that are not read: line numbers, chevrons, bullets
    seal: "#D9442F", // vermilion: only where an agent waits for you
    moss: "#4C6F42", // added lines, passed checks
    rust: "#96503C", // removed lines, failures
};

const wash = {
    hover: "rgba(34, 48, 74, 0.055)",
    mark: "rgba(34, 48, 74, 0.11)",
    added: "rgba(107, 143, 94, 0.15)",
    removed: "rgba(181, 83, 60, 0.11)",
};

// Colors that a Tailwind class needs (hover, focus, placeholder) go through CSS variables.
const cssVars = {
    "--k-paper": k.paper,
    "--k-sheet": k.sheet,
    "--k-shade": k.shade,
    "--k-rule": k.rule,
    "--k-ink": k.ink,
    "--k-ink-up": "#2E3F60",
    "--k-soft": k.soft,
    "--k-faint": k.faint,
    "--k-mute": k.mute,
    "--k-hover": wash.hover,
    "--k-mark": wash.mark,
    "--sb-thumb": "rgba(34, 48, 74, 0.16)",
    "--selection": "rgba(34, 48, 74, 0.16)",
} as React.CSSProperties;

// Shadows carry the indigo of the ink, never grey.
const shadow = {
    sheet: "0 1px 0 rgba(34, 48, 74, 0.03), 0 16px 32px -26px rgba(34, 48, 74, 0.32)",
    slip: "0 1px 2px rgba(34, 48, 74, 0.06)",
    card: "0 10px 24px -18px rgba(34, 48, 74, 0.3)",
    menu: "0 1px 2px rgba(34, 48, 74, 0.06), 0 18px 40px -16px rgba(34, 48, 74, 0.32)",
};

const sheetStyle: React.CSSProperties = { background: k.sheet, borderColor: k.rule, boxShadow: shadow.sheet };

const syntax: Syntax = "kanagawa-lotus";

const codeChrome: CodeChrome = {
    gutter: k.mute,
    gutterActive: k.ink,
    activeLine: "rgba(34, 48, 74, 0.045)",
    indentGuide: "rgba(34, 48, 74, 0.07)",
    flash: "rgba(34, 48, 74, 0.16)",
    link: "#2C4C8C",
    hoverBg: k.leaf,
    hoverBorder: k.rule,
    hoverFg: k.ink,
};

const sizes = {
    index: { initial: 280, min: 236, max: 380 },
    tools: { initial: 476, min: 380, max: 720 },
    terminal: { initial: 236, min: 128, max: 520 },
};

const ring = "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[color:var(--k-ink)]";
const ringInside = "focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-[color:var(--k-ink)]";
const sashColor = "rgba(34, 48, 74, 0.35)";

// Small parts -------------------------------------------------------------------------------

function TrafficLights() {
    return (
        <span className="flex shrink-0 items-center gap-2" aria-hidden>
            <span className="size-3 rounded-full bg-[#ff5f57]" />
            <span className="size-3 rounded-full bg-[#febc2e]" />
            <span className="size-3 rounded-full bg-[#28c840]" />
        </span>
    );
}

/**
 * The hanko. Small, it is a plain vermilion square set a little askew, as a stamp lands.
 * Large, it is carved: a frame and a pit board on its pole, and the ink did not take everywhere.
 */
function Seal({ size, label, carved = false }: { size: number; label: string; carved?: boolean }) {
    const id = useId();
    if (!carved) {
        return <span role="img" aria-label={label} title={label} className="block shrink-0 -rotate-[7deg]" style={{ width: size, height: size, borderRadius: size * 0.24, background: k.seal }} />;
    }
    return (
        <svg role="img" aria-label={label} width={size} height={size} viewBox="0 0 32 32" className="block shrink-0 -rotate-[5deg]">
            <title>{label}</title>
            <defs>
                <filter id={id} x="0" y="0" width="100%" height="100%">
                    <feTurbulence type="fractalNoise" baseFrequency="1.1" numOctaves="2" seed="7" result="grain" />
                    <feColorMatrix in="grain" type="matrix" values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 -7 5.1" result="ink" />
                    <feComposite in="SourceGraphic" in2="ink" operator="in" />
                </filter>
            </defs>
            <g filter={`url(#${id})`}>
                <rect x="1" y="1" width="30" height="30" rx="5.5" fill={k.seal} />
                <rect x="5" y="5" width="22" height="22" rx="2.5" fill="none" stroke={k.leaf} strokeWidth="1.3" />
                <path d="M12.6 22.6V9.9h7.2v6.6h-7.2" fill="none" stroke={k.leaf} strokeWidth="2" strokeLinecap="square" />
            </g>
        </svg>
    );
}

/** The seal leaves once the owner has answered: nobody waits any more. */
function settled(state: AgentState, answered: boolean): AgentState {
    return state === "needs-you" && answered ? "idle" : state;
}

/** What an agent is doing: a ring that breathes while it works, a dot of ink for news, a cross for a failure, the seal when it waits. */
function AgentMark({ state, small = false }: { state: AgentState; small?: boolean }) {
    const label = agentStateLabels[state];
    if (state === "idle") return null;
    if (state === "needs-you") return <Seal size={small ? 8 : 10} label={label} />;
    if (state === "error") return <X size={small ? 11 : 13} strokeWidth={2.25} className="shrink-0" style={{ color: k.rust }} aria-label={label} />;
    if (state === "working") return <span role="img" aria-label={label} title={label} className="ide-pulse block size-[8px] shrink-0 rounded-full border-[1.5px]" style={{ borderColor: k.ink }} />;
    return <span role="img" aria-label={label} title={label} className="block size-[6px] shrink-0 rounded-full" style={{ background: k.ink }} />;
}

/** Lines added and removed. Plain ink in a list; moss and rust only where the change itself is the subject. */
function Counts({ added, removed, colored = false, className = "" }: { added: number | string; removed: number | string; colored?: boolean; className?: string }) {
    return (
        <span className={`shrink-0 whitespace-nowrap tabular-nums ${className}`}>
            <span style={{ color: colored ? k.moss : undefined }}>+{added}</span>
            <span className="ml-1.5" style={{ color: colored ? k.rust : undefined }}>
                {"−"}
                {removed}
            </span>
        </span>
    );
}

function IconButton({ label, onClick, disabled = false, className = "", children }: { label: string; onClick?: () => void; disabled?: boolean; className?: string; children: React.ReactNode }) {
    return (
        <button
            type="button"
            aria-label={label}
            title={label}
            onClick={onClick}
            disabled={disabled}
            className={`flex size-7 shrink-0 items-center justify-center rounded-[5px] text-[color:var(--k-faint)] transition-colors hover:bg-[var(--k-hover)] hover:text-[color:var(--k-ink)] disabled:opacity-35 disabled:hover:bg-transparent disabled:hover:text-[color:var(--k-faint)] ${ring} ${className}`}
        >
            {children}
        </button>
    );
}

function Button({ kind, onClick, small = false, children }: { kind: "solid" | "line" | "quiet"; onClick?: () => void; small?: boolean; children: React.ReactNode }) {
    const look = {
        solid: "bg-[var(--k-ink)] text-[#FCFBF7] hover:bg-[var(--k-ink-up)]",
        line: "border border-[#CBC6B8] text-[color:var(--k-ink)] hover:bg-[var(--k-hover)]",
        quiet: "text-[color:var(--k-soft)] hover:bg-[var(--k-hover)] hover:text-[color:var(--k-ink)]",
    }[kind];
    return (
        <button type="button" onClick={onClick} className={`flex shrink-0 items-center gap-1.5 rounded-[5px] font-medium transition-colors ${small ? "h-7 px-2.5 text-[13px]" : "h-8 px-3.5 text-[14px]"} ${look} ${ring}`}>
            {children}
        </button>
    );
}

function FileGlyph({ path, size = 15 }: { path: string; size?: number }) {
    const Icon = path.endsWith(".json") ? FileJson : path.endsWith(".md") ? FileText : FileCode;
    return <Icon size={size} strokeWidth={1.5} className="shrink-0" style={{ color: k.faint }} />;
}

// Left: the index of workspaces ---------------------------------------------------------------

function WorkspaceRow({ row }: { row: Workspace }) {
    const { workspace, selectWorkspace, approval } = useIde();
    const selected = row.id === workspace.id;
    const state = settled(row.agent, approval !== "pending");
    const speaks = state === "needs-you" || state === "unread" || state === "error";
    const away = row.host !== "home";
    return (
        <button
            type="button"
            onClick={() => selectWorkspace(row.id)}
            aria-current={selected ? "true" : undefined}
            className={`block w-full rounded-[5px] py-[7px] pl-2 pr-2.5 text-left transition-colors ${selected ? "" : "hover:bg-[var(--k-shade)]"} ${ring}`}
            style={selected ? { background: k.sheet, boxShadow: `0 0 0 1px ${k.rule}, ${shadow.slip}` } : undefined}
        >
            <span className="flex h-5 items-center gap-2">
                <span className="flex size-4 shrink-0 items-center justify-center">
                    <AgentMark state={state} />
                </span>
                <span className="min-w-0 flex-1 truncate text-[14px]" style={{ color: selected || state !== "idle" ? k.ink : k.soft, fontWeight: selected ? 560 : 450 }}>
                    {row.title}
                </span>
                <Counts added={compact(row.added)} removed={compact(row.removed)} className="text-[12px] text-[color:var(--k-soft)]" />
            </span>
            {speaks || away ? (
                <span className="mt-[3px] flex gap-2 pl-6 text-[12.5px] leading-[18px]" style={{ color: k.soft }}>
                    {away ? <span className="shrink-0 font-medium">{hosts[row.host].name}</span> : null}
                    {speaks ? (
                        <span className="min-w-0 truncate" style={{ color: state === "error" ? k.rust : undefined }}>
                            {row.preview}
                        </span>
                    ) : null}
                </span>
            ) : null}
        </button>
    );
}

function Index({ width, setWidth, fold }: { width: number; setWidth: (value: number) => void; fold: () => void }) {
    const { workspace } = useIde();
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
        <aside className="relative flex shrink-0 flex-col" style={{ width }} aria-label="Workspaces">
            <div className="flex h-[60px] shrink-0 items-center pl-5 pr-2.5">
                <TrafficLights />
                <span className="ml-auto flex items-center gap-0.5">
                    <IconButton label="New workspace (Cmd-N)">
                        <Plus size={16} strokeWidth={1.75} />
                    </IconButton>
                    <IconButton label="Hide the workspaces (Cmd-B)" onClick={fold}>
                        <PanelLeft size={16} strokeWidth={1.6} />
                    </IconButton>
                </span>
            </div>
            <nav className="min-h-0 flex-1 overflow-y-auto px-2.5 pb-4">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !folded.has(group.id);
                    return (
                        <section key={group.id} className="mt-5 first:mt-0">
                            <button
                                type="button"
                                onClick={() => toggle(group.id)}
                                aria-expanded={open}
                                className={`group flex h-7 w-full items-center gap-2 rounded-[5px] pl-2.5 pr-2 text-left text-[12.5px] ${ring}`}
                                style={{ color: k.soft }}
                            >
                                <span className="font-medium group-hover:text-[color:var(--k-ink)]">{group.label}</span>
                                <span className="tabular-nums">{rows.length}</span>
                                <ChevronRight size={14} strokeWidth={1.75} className={`ml-auto transition-[transform,opacity] duration-150 ${open ? "rotate-90 opacity-0 group-hover:opacity-100 group-focus-visible:opacity-100" : ""}`} style={{ color: k.faint }} />
                            </button>
                            <div className="mx-2.5 mb-1.5 h-px" style={{ background: k.rule }} />
                            {open ? (
                                <div className="space-y-px">
                                    {rows.map((row) => (
                                        <WorkspaceRow key={row.id} row={row} />
                                    ))}
                                </div>
                            ) : null}
                        </section>
                    );
                })}
            </nav>
            <div className="flex h-[52px] shrink-0 items-center gap-2.5 pl-5 pr-2.5">
                <span className="flex size-[22px] shrink-0 items-center justify-center rounded-[5px] font-newsreader text-[13px] font-semibold leading-none" style={{ background: k.sheet, boxShadow: `0 0 0 1px ${k.rule}` }}>
                    {org.initial}
                </span>
                <span className="min-w-0 truncate text-[13.5px] font-medium">{org.name}</span>
                <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: k.soft }} title={`${org.account}, 5-hour window`}>
                    {org.usage}% used
                </span>
                <IconButton label="Settings">
                    <Settings2 size={16} strokeWidth={1.6} />
                </IconButton>
            </div>
            <Sash axis="x" value={width} set={setWidth} min={sizes.index.min} max={sizes.index.max} className="-right-[4px]" color={sashColor} />
        </aside>
    );
}

// Center: the chat, a notebook page -----------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-7 items-center gap-3 text-[13.5px]">
            <span className="w-[62px] shrink-0" style={{ color: k.faint }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className={`min-w-0 truncate rounded-[2px] underline decoration-transparent underline-offset-4 transition-colors hover:decoration-[color:var(--k-mute)] ${ring}`}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="min-w-0 truncate font-plex-mono text-[12.5px]">{call.kind === "search" ? call.query : call.kind === "app" ? call.target : call.command}</span>
            )}
            <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: k.faint }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} colored /> : null}
                {call.kind === "bash" ? <span style={{ color: call.ok ? undefined : k.rust }}>{`${call.result}, ${call.seconds}s`}</span> : null}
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
            <button
                type="button"
                onClick={() => toggleTools(id)}
                aria-expanded={open}
                className={`-ml-2 flex h-8 items-center gap-1.5 rounded-[5px] pl-1.5 pr-3 text-[14px] text-[color:var(--k-soft)] transition-colors hover:bg-[var(--k-hover)] hover:text-[color:var(--k-ink)] ${ring}`}
            >
                <ChevronRight size={15} strokeWidth={1.75} className={`transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ color: k.mute }} />
                {block.summary}
                {only && only.kind === "bash" ? (
                    <span className="ml-2 flex items-center gap-1 text-[13px]" style={{ color: only.ok ? k.moss : k.rust }}>
                        {only.ok ? <Check size={14} strokeWidth={2} /> : <X size={14} strokeWidth={2} />}
                        {only.result}
                    </span>
                ) : null}
            </button>
            <AnimatePresence initial={false}>
                {open ? (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: reduced ? 0 : 0.16, ease: "easeOut" }} className="overflow-hidden">
                        <div className="ml-[6px] mt-1 border-l py-0.5 pl-[18px]" style={{ borderColor: k.rule }}>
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

function Approval({ block }: { block: Extract<ChatBlock, { type: "approval" }> }) {
    const { approval, answerApproval } = useIde();
    const pending = approval === "pending";
    return (
        <div className="relative mt-5 rounded-[6px] border px-5 pb-5 pt-[18px] transition-colors duration-200" style={{ borderColor: pending ? k.seal : k.rule, background: k.leaf, boxShadow: pending ? shadow.card : undefined }}>
            {pending ? (
                <span className="absolute -top-[15px] right-6">
                    <Seal size={34} label="Waits for your answer" carved />
                </span>
            ) : null}
            <p className="text-[15.5px] leading-6">
                <span className="font-semibold">{block.title}</span>
                <span style={{ color: k.soft }}> on {hosts[block.host].name}</span>
            </p>
            <div className="mt-3 rounded-[4px] px-3.5 py-2.5 font-plex-mono text-[13px] leading-5" style={{ background: k.paper }}>
                <span className="select-none" style={{ color: k.mute }}>
                    ${" "}
                </span>
                {block.command}
            </div>
            {pending ? (
                <div className="mt-4 flex items-center gap-2">
                    <Button kind="solid" onClick={() => answerApproval("allowed")}>
                        Allow
                    </Button>
                    <Button kind="line" onClick={() => answerApproval("always")}>
                        Always allow
                    </Button>
                    <Button kind="quiet" onClick={() => answerApproval("denied")}>
                        Deny
                    </Button>
                </div>
            ) : (
                <p role="status" className="mt-4 flex h-8 items-center gap-2 text-[14px]" style={{ color: k.soft }}>
                    {approval === "denied" ? <X size={16} strokeWidth={1.75} /> : <Check size={16} strokeWidth={2} style={{ color: k.moss }} />}
                    {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                </p>
            )}
        </div>
    );
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    if (block.type === "text") {
        return (
            <RichText
                text={block.text}
                className="space-y-3 text-[15.5px] leading-[1.68]"
                codeClassName="rounded-[3px] bg-[var(--k-paper)] px-[5px] py-[2px] font-plex-mono text-[0.84em]"
                linkClassName={`cursor-pointer rounded-[2px] font-plex-mono text-[0.84em] underline decoration-[color:var(--k-mute)] decoration-1 underline-offset-[5px] transition-colors hover:decoration-[color:var(--k-ink)] ${ring}`}
                boldClassName="font-semibold"
                bulletClassName="text-[color:var(--k-mute)]"
                listClassName="space-y-1.5"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <p className="font-newsreader text-[16px] italic leading-[1.6]" style={{ color: k.soft }}>
                <span className="mr-2 font-instrument-sans text-[13px] not-italic" style={{ color: k.faint }}>
                    Thought for {block.seconds}s
                </span>
                {block.text}
            </p>
        );
    }
    if (block.type === "tools") return <ToolGroup block={block} id={id} />;
    return <Approval block={block} />;
}

function OwnerNote({ message }: { message: ChatMessage }) {
    return (
        <div className="flex flex-col items-end">
            <div className="max-w-[86%] rounded-[6px] px-4 py-[11px]" style={{ background: k.paper }}>
                {message.blocks.map((block, index) =>
                    block.type === "text" ? <RichText key={index} text={block.text} className="space-y-2 text-[15.5px] leading-[1.62]" codeClassName="rounded-[3px] bg-[var(--k-sheet)] px-[5px] py-[2px] font-plex-mono text-[0.84em]" /> : null,
                )}
            </div>
            <span className="mt-1.5 pr-0.5 text-[12.5px] tabular-nums" style={{ color: k.faint }}>
                {message.time}
            </span>
        </div>
    );
}

function ChatView() {
    const { chat, workspace } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto">
            {chat.messages.length === 0 ? (
                <div className="flex min-h-full flex-col items-center justify-center px-8 pb-10 text-center">
                    <p className="font-newsreader text-[27px] leading-9 tracking-[-0.01em]">A blank page</p>
                    <p className="mt-2 max-w-[380px] text-[15.5px] leading-[1.65]" style={{ color: k.soft }}>
                        Ask for a change, and the agent starts on {workspace.branch}. It runs on {hosts[workspace.host].name}.
                    </p>
                </div>
            ) : (
                <div className="mx-auto w-full max-w-[652px] space-y-9 px-8 pb-9 pt-10">
                    {chat.messages.map((message) =>
                        message.role === "user" ? (
                            <OwnerNote key={message.id} message={message} />
                        ) : (
                            <div key={message.id} className="space-y-4">
                                {message.blocks.map((block, index) => (
                                    <Block key={index} block={block} id={`${message.id}-${index}`} />
                                ))}
                                <p className="pt-0.5 text-[12.5px] tabular-nums" style={{ color: k.faint }}>
                                    {chat.model}, {message.time}
                                    {message.seconds ? `, ${message.seconds}s` : ""}
                                </p>
                            </div>
                        ),
                    )}
                    {chat.state === "working" ? (
                        <p role="status" className="flex items-center gap-2.5 text-[14px]" style={{ color: k.soft }}>
                            <span className="ide-pulse block size-[8px] rounded-full border-[1.5px]" style={{ borderColor: k.ink }} />
                            {chat.model} is working
                        </p>
                    ) : null}
                </div>
            )}
        </div>
    );
}

function Menu({ open, label, className, children }: { open: boolean; label: string; className: string; children: React.ReactNode }) {
    const reduced = useReducedMotion();
    const shift = reduced ? 0 : 5;
    return (
        <AnimatePresence>
            {open ? (
                <motion.div
                    role="menu"
                    aria-label={label}
                    initial={{ opacity: 0, y: shift }}
                    animate={{ opacity: 1, y: 0 }}
                    exit={{ opacity: 0, y: shift }}
                    transition={{ duration: reduced ? 0 : 0.14, ease: "easeOut" }}
                    className={`absolute bottom-[calc(100%+10px)] z-40 rounded-[7px] border p-1 ${className}`}
                    style={{ background: k.leaf, borderColor: k.rule, boxShadow: shadow.menu }}
                >
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
    return (
        <button type="button" role="menuitemradio" aria-checked={selected} onClick={onClick} className={`flex h-[34px] w-full items-center rounded-[3px] pl-2 pr-3 text-left text-[14px] transition-colors hover:bg-[var(--k-hover)] ${ringInside}`}>
            <span className="flex w-6 shrink-0">{selected ? <Check size={15} strokeWidth={2} /> : null}</span>
            <span className="flex min-w-0 flex-1 items-baseline gap-3" style={{ fontWeight: selected ? 560 : 450 }}>
                {children}
            </span>
        </button>
    );
}

function PickerButton({ open, onClick, shot, strong = false, children }: { open: boolean; onClick: () => void; shot?: string; strong?: boolean; children: React.ReactNode }) {
    return (
        <button
            type="button"
            data-shot={shot}
            aria-haspopup="menu"
            aria-expanded={open}
            onClick={onClick}
            className={`flex h-7 items-center gap-1 rounded-[5px] pl-2 pr-1.5 text-[13.5px] transition-colors hover:bg-[var(--k-hover)] ${open ? "bg-[var(--k-hover)]" : ""} ${ring}`}
            style={{ color: strong ? k.ink : k.soft, fontWeight: strong ? 520 : 450 }}
        >
            {children}
            <ChevronDown size={14} strokeWidth={1.75} style={{ color: k.mute }} />
        </button>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const ready = draft.trim().length > 0;
    return (
        <div className="shrink-0 px-8 pb-6">
            <div className="mx-auto max-w-[588px] rounded-[6px] border border-[#CBC6B8] transition-colors focus-within:border-[color:var(--k-soft)]" style={{ background: k.leaf, boxShadow: shadow.card }}>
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
                    aria-label="Message to the agent"
                    placeholder="Ask for a change, @ for files, / for skills"
                    className="block w-full resize-none bg-transparent px-4 pb-1 pt-3.5 text-[15.5px] leading-[1.6] outline-none placeholder:text-[color:var(--k-faint)]"
                    style={{ color: k.ink }}
                />
                <div ref={ref} className="flex items-center gap-0.5 px-2 pb-2">
                    <span className="relative">
                        <PickerButton shot="model" strong open={menu === "model"} onClick={() => setMenu(menu === "model" ? null : "model")}>
                            {model.name}
                        </PickerButton>
                        <Menu open={menu === "model"} label="Model" className="left-0 w-[336px]">
                            {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                                <div key={agent} className={index > 0 ? "mt-1 border-t pt-1" : ""} style={{ borderColor: k.rule }}>
                                    <p className="px-3 pb-1 pt-2 text-[12.5px]" style={{ color: k.faint }}>
                                        {agent}
                                    </p>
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
                                                <span className="ml-auto truncate text-[12.5px] font-normal" style={{ color: k.faint }}>
                                                    {item.note}
                                                </span>
                                            </MenuItem>
                                        ))}
                                </div>
                            ))}
                        </Menu>
                    </span>
                    <span className="relative">
                        <PickerButton open={menu === "effort"} onClick={() => setMenu(menu === "effort" ? null : "effort")}>
                            {effort}
                        </PickerButton>
                        <Menu open={menu === "effort"} label="Effort" className="left-0 w-[184px]">
                            <p className="px-3 pb-1 pt-2 text-[12.5px]" style={{ color: k.faint }}>
                                Effort
                            </p>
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
                    </span>
                    <IconButton label="Attach a file">
                        <Paperclip size={16} strokeWidth={1.6} />
                    </IconButton>
                    <span className="ml-auto mr-1.5 text-[12.5px]" style={{ color: k.faint }}>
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
                        title="Send (Enter)"
                        className={`ml-1 flex size-[30px] shrink-0 items-center justify-center rounded-[5px] transition-colors ${ready ? "hover:bg-[var(--k-ink-up)]" : ""} ${ring}`}
                        style={{ background: ready ? k.ink : k.shade, color: ready ? k.leaf : k.faint }}
                    >
                        <ArrowUp size={17} strokeWidth={2} />
                    </button>
                </div>
            </div>
        </div>
    );
}

// Center: a file ------------------------------------------------------------------------------

function Editor({ path }: { path: string }) {
    const { canGoBack, goBack, setCenter } = useIde();
    const parts = path.split("/");
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex h-11 shrink-0 items-center gap-1.5 pl-4 pr-4 text-[13px]">
                <IconButton label="Go back to the last place" onClick={goBack} disabled={!canGoBack}>
                    <ArrowLeft size={16} strokeWidth={1.75} />
                </IconButton>
                <span className="flex min-w-0 items-center gap-1.5 truncate" style={{ color: k.faint }}>
                    {parts.map((part, index) => (
                        <span key={index} className="flex shrink-0 items-center gap-1.5">
                            <span style={index === parts.length - 1 ? { color: k.ink, fontWeight: 520 } : undefined}>{part}</span>
                            {index === parts.length - 1 ? null : <span style={{ color: k.mute }}>/</span>}
                        </span>
                    ))}
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-4 pl-4">
                    <span style={{ color: k.faint }}>Hold {"⌘"} and click a name to open its definition</span>
                    <Button kind="line" small onClick={() => setCenter("chat")}>
                        <MessageSquare size={14} strokeWidth={1.75} />
                        Back to the chat
                    </Button>
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                <CodeView path={path} syntax={syntax} chrome={codeChrome} className="font-plex-mono text-[13px] leading-[21px]" gutterWidth={62} padTop={6} />
            </div>
        </div>
    );
}

/** Chats on the left, open files on the right. The line under the open one is a stroke of the pen on the ruled line. */
function PageTabs() {
    const { chats, chat, selectChat, newChat, center, openFiles, activeFile, openFile, closeFile, approval } = useIde();
    const showingCode = center === "code" && activeFile !== null;
    const stroke = <span className="absolute inset-x-2.5 -bottom-px h-[2px] rounded-full" style={{ background: k.ink }} />;
    return (
        <div className="flex h-[38px] shrink-0 items-stretch border-b pl-[22px] pr-4" style={{ borderColor: k.rule }}>
            <div role="tablist" aria-label="Chats" className="flex min-w-0 items-stretch overflow-x-auto [scrollbar-width:none]">
                {chats.map((item) => {
                    const active = !showingCode && item.id === chat.id;
                    const state = settled(item.state, approval !== "pending");
                    return (
                        <button
                            key={item.id}
                            type="button"
                            role="tab"
                            aria-selected={active}
                            onClick={() => selectChat(item.id)}
                            className={`relative flex shrink-0 items-center gap-2 px-2.5 text-[14px] transition-colors hover:text-[color:var(--k-ink)] ${ringInside}`}
                            style={{ color: active ? k.ink : k.soft, fontWeight: active ? 560 : 450 }}
                        >
                            <span className="max-w-[190px] truncate">{item.title}</span>
                            <AgentMark state={state} small />
                            {active ? stroke : null}
                        </button>
                    );
                })}
            </div>
            <IconButton label="New chat" onClick={newChat} className="ml-1 self-center">
                <Plus size={16} strokeWidth={1.75} />
            </IconButton>
            <div role="tablist" aria-label="Open files" className="ml-auto flex min-w-0 items-stretch overflow-x-auto pl-4 [scrollbar-width:none]">
                {openFiles.map((path) => {
                    const active = showingCode && path === activeFile;
                    return (
                        <div key={path} className="group/tab relative flex shrink-0 items-center">
                            <button
                                type="button"
                                role="tab"
                                aria-selected={active}
                                onClick={() => openFile(path)}
                                className={`flex h-full items-center gap-1.5 pl-2.5 pr-1 text-[13.5px] transition-colors hover:text-[color:var(--k-ink)] ${ringInside}`}
                                style={{ color: active ? k.ink : k.soft, fontWeight: active ? 560 : 450 }}
                            >
                                <FileGlyph path={path} size={14} />
                                <span className="max-w-[170px] truncate">{baseName(path)}</span>
                            </button>
                            <button
                                type="button"
                                onClick={() => closeFile(path)}
                                aria-label={`Close ${baseName(path)}`}
                                title="Close"
                                className={`mr-1.5 flex size-5 items-center justify-center rounded-[4px] text-[color:var(--k-faint)] transition-[opacity,background-color] hover:bg-[var(--k-hover)] hover:text-[color:var(--k-ink)] focus-visible:opacity-100 ${active ? "" : "opacity-0 group-hover/tab:opacity-100"} ${ringInside}`}
                            >
                                <X size={13} strokeWidth={1.75} />
                            </button>
                            {active ? stroke : null}
                        </div>
                    );
                })}
            </div>
        </div>
    );
}

function Page({ lights, showIndex, showTools }: { lights: boolean; showIndex?: () => void; showTools?: () => void }) {
    const { workspace, center, activeFile } = useIde();
    const file = center === "code" ? activeFile : null;
    return (
        <section className="flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden rounded-[6px] border" style={sheetStyle} aria-label={workspace.title}>
            <header className={`flex h-[52px] shrink-0 items-center gap-3 pr-4 pt-1 ${lights ? "pl-3" : "pl-8"}`}>
                {lights ? (
                    <span className="mr-1 flex items-center gap-3">
                        <TrafficLights />
                        {showIndex ? (
                            <IconButton label="Show the workspaces (Cmd-B)" onClick={showIndex}>
                                <PanelLeft size={16} strokeWidth={1.6} />
                            </IconButton>
                        ) : null}
                    </span>
                ) : null}
                <h1 className="min-w-0 shrink truncate font-newsreader text-[21px] font-medium leading-7 tracking-[-0.012em]">{workspace.title}</h1>
                <span className="flex min-w-0 shrink-[2] items-center gap-1.5 pt-0.5 text-[13px]" style={{ color: k.faint }}>
                    <GitBranch size={14} strokeWidth={1.6} className="shrink-0" />
                    <span className="truncate">{workspace.branch}</span>
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-3 pl-2">
                    <Counts added={compact(workspace.added)} removed={compact(workspace.removed)} className="text-[13px] text-[color:var(--k-faint)]" />
                    <Button kind="line" small>
                        {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                    </Button>
                    {showTools ? (
                        <IconButton label="Show the tools (Cmd-Alt-B)" onClick={showTools}>
                            <PanelRight size={16} strokeWidth={1.6} />
                        </IconButton>
                    ) : null}
                </span>
            </header>
            <PageTabs />
            {file ? (
                <Editor path={file} />
            ) : (
                <>
                    <ChatView />
                    <Composer />
                </>
            )}
        </section>
    );
}

// Right: the second page, with the tabs of an organizer -----------------------------------------

function diffStart(text: string): string {
    const line = text.match(/\+(\d+)/)?.[1];
    return line ? `From line ${line}` : text;
}

function DiffRow({ line, path }: { line: DiffLine; path: string }) {
    const { openFile } = useIde();
    const indent = line.text.length - line.text.trimStart().length;
    return (
        <button
            type="button"
            onClick={() => line.newLine && openFile(path, line.newLine)}
            title={line.newLine ? `Open at line ${line.newLine}` : undefined}
            className={`flex w-full text-left transition-[filter] hover:brightness-[0.97] ${ringInside}`}
            style={{ background: line.kind === "add" ? wash.added : line.kind === "del" ? wash.removed : k.sheet }}
        >
            <span className="w-10 shrink-0 select-none pr-1 text-right tabular-nums" style={{ color: k.mute }}>
                {line.newLine ?? line.oldLine ?? ""}
            </span>
            <span className="w-6 shrink-0 select-none text-center" style={{ color: line.kind === "add" ? k.moss : k.rust }}>
                {line.kind === "add" ? "+" : line.kind === "del" ? "−" : ""}
            </span>
            <span className="min-w-0 flex-1 whitespace-pre-wrap pr-4 [overflow-wrap:anywhere]" style={{ paddingLeft: `${indent}ch` }}>
                <CodeLine text={line.text.trimStart()} path={path} syntax={syntax} />
            </span>
        </button>
    );
}

function ChangesBody() {
    const { selectedChange, setSelectedChange } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 space-y-px border-b p-2" style={{ borderColor: k.rule }}>
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            aria-current={selected ? "true" : undefined}
                            className={`flex h-8 w-full items-center gap-2 rounded-[4px] pl-2.5 pr-3 text-left text-[13.5px] transition-colors ${selected ? "" : "hover:bg-[var(--k-hover)]"} ${ringInside}`}
                            style={{ background: selected ? k.paper : undefined }}
                        >
                            <FileGlyph path={item.path} />
                            <span className="shrink-0" style={{ fontWeight: selected ? 560 : 450 }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 truncate text-[12.5px]" style={{ color: k.faint }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} colored className="ml-auto pl-2 text-[12.5px]" />
                        </button>
                    );
                })}
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto pb-6 font-plex-mono text-[12.5px] leading-[21px]">
                {change.diff.map((line, index) =>
                    line.kind === "hunk" ? (
                        <div key={index} className="flex items-center gap-3 px-4 pb-2 pt-4 font-instrument-sans text-[12.5px]" style={{ color: k.faint }}>
                            {diffStart(line.text)}
                            <span className="h-px flex-1" style={{ background: k.rule }} />
                        </div>
                    ) : (
                        <DiffRow key={index} line={line} path={change.path} />
                    ),
                )}
            </div>
        </div>
    );
}

function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile, center } = useIde();
    return (
        <>
            {nodes.map((node) => {
                const isDir = node.kind === "dir";
                const open = expanded.has(node.path);
                const active = center === "code" && node.path === activeFile;
                return (
                    <div key={node.path}>
                        <button
                            type="button"
                            onClick={() => (isDir ? toggleFolder(node.path) : openFile(node.path))}
                            aria-expanded={isDir ? open : undefined}
                            aria-current={active ? "true" : undefined}
                            className={`flex h-[29px] w-full items-center gap-2 rounded-[4px] pr-3 text-left text-[13.5px] transition-colors ${active ? "" : "hover:bg-[var(--k-hover)]"} ${ringInside}`}
                            style={{ paddingLeft: 6 + depth * 15, background: active ? k.paper : undefined, fontWeight: active ? 560 : 450 }}
                        >
                            <span className="flex w-3.5 shrink-0 justify-center" style={{ color: k.mute }}>
                                {isDir ? <ChevronRight size={14} strokeWidth={1.75} className={`transition-transform duration-150 ${open ? "rotate-90" : ""}`} /> : null}
                            </span>
                            {isDir ? open ? <FolderOpen size={15} strokeWidth={1.5} className="shrink-0" style={{ color: k.soft }} /> : <Folder size={15} strokeWidth={1.5} className="shrink-0" style={{ color: k.soft }} /> : <FileGlyph path={node.path} />}
                            <span className="truncate">{node.name}</span>
                            {node.mark ? <span role="img" aria-label="Changed" title="Changed" className="ml-auto block size-[5px] shrink-0 rounded-full" style={{ background: k.soft }} /> : null}
                        </button>
                        {isDir && open && node.children ? <Tree nodes={node.children} depth={depth + 1} /> : null}
                    </div>
                );
            })}
        </>
    );
}

function CheckMark({ state }: { state: CheckRow["state"] }) {
    if (state === "passed") return <Check size={16} strokeWidth={2} style={{ color: k.moss }} />;
    if (state === "failed") return <X size={16} strokeWidth={2} style={{ color: k.rust }} />;
    if (state === "running") return <CircleDashed size={16} strokeWidth={1.75} className="ide-pulse" style={{ color: k.ink }} />;
    return <Minus size={16} strokeWidth={1.75} style={{ color: k.mute }} />;
}

function ChecksBody() {
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-5 pt-5">
            <p className="font-newsreader text-[19px] leading-7 tracking-[-0.01em]">
                {passed} of {checks.length} passed
            </p>
            <div className="mt-3">
                {checks.map((check) => (
                    <div key={check.name} className="flex h-[42px] items-center gap-3 border-t text-[14px]" style={{ borderColor: k.rule }}>
                        <span className="flex w-4 shrink-0 justify-center">
                            <CheckMark state={check.state} />
                        </span>
                        <span style={{ color: check.state === "skipped" ? k.faint : check.state === "failed" ? k.rust : k.ink }}>{check.name}</span>
                        <span className="ml-auto text-[12.5px] tabular-nums" style={{ color: k.faint }}>
                            {check.state === "skipped" ? "Skipped" : check.state === "running" ? `Running, ${check.duration}` : check.duration}
                        </span>
                    </div>
                ))}
            </div>
        </div>
    );
}

function SearchBody() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 px-5 pt-4">
                <label className="flex h-10 items-center gap-2.5 border-b transition-colors focus-within:border-[color:var(--k-ink)]" style={{ borderColor: k.edge }}>
                    <Search size={16} strokeWidth={1.75} className="shrink-0" style={{ color: k.faint }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent text-[15px] outline-none placeholder:text-[color:var(--k-faint)]"
                        style={{ color: k.ink }}
                    />
                </label>
                <p className="mt-2.5 text-[12.5px] tabular-nums" style={{ color: k.faint }}>
                    {results.length ? `${resultCount} results in ${results.length} files` : query.trim().length < 2 ? "Type two letters or more." : "Nothing found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-4 pt-1">
                {results.map((file) => (
                    <div key={file.path} className="mt-3">
                        <div className="flex h-7 items-center gap-2 px-3 text-[13.5px]">
                            <FileGlyph path={file.path} />
                            <span className="shrink-0 font-medium">{baseName(file.path)}</span>
                            <span className="min-w-0 truncate text-[12.5px]" style={{ color: k.faint }}>
                                {dirName(file.path)}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className={`flex h-[27px] w-full items-center gap-3 rounded-[4px] pl-3 pr-3 text-left transition-colors hover:bg-[var(--k-hover)] ${ringInside}`}>
                                <span className="w-[23px] shrink-0 text-right font-plex-mono text-[12px] tabular-nums" style={{ color: k.mute }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-plex-mono text-[12.5px]" style={{ color: k.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[2px] bg-[var(--k-mark)] px-px text-[color:var(--k-ink)]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

/** One terminal line. A passed test keeps its words in ink; only the check mark turns moss. */
function TermText({ line }: { line: TermLine }) {
    const color = { prompt: k.ink, out: k.soft, ok: k.moss, err: k.rust, dim: k.faint, head: k.ink }[line.kind];
    const passed = line.kind === "ok" ? line.text.match(/^(\s*✔)(.*)$/) : null;
    if (passed) {
        return (
            <div className="min-h-5 whitespace-pre-wrap break-words" style={{ color: k.soft }}>
                <span style={{ color: k.moss }}>{passed[1]}</span>
                {passed[2]}
            </div>
        );
    }
    return (
        <div className="min-h-5 whitespace-pre-wrap break-words" style={{ color, fontWeight: line.kind === "head" ? 500 : 400 }}>
            {line.text}
        </div>
    );
}

function Terminal({ height, setHeight, fold }: { height: number; setHeight: (value: number) => void; fold: () => void }) {
    const { terminalId, setTerminalId } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const prompt = (
        <>
            <span style={{ color: k.faint }}>{terminalCwd}</span>
            <span style={{ color: k.mute }}> {"❯"} </span>
        </>
    );
    return (
        <section className="relative mt-2 flex shrink-0 flex-col rounded-[6px] border" style={{ height, ...sheetStyle }} aria-label="Terminal">
            <div className="flex h-[38px] shrink-0 items-stretch border-b pl-2.5 pr-1.5" style={{ borderColor: k.rule }}>
                <div role="tablist" aria-label="Terminals" className="flex items-stretch">
                    {terminals.map((item) => {
                        const active = item.id === terminal.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                role="tab"
                                aria-selected={active}
                                onClick={() => setTerminalId(item.id)}
                                className={`group relative flex items-center px-2.5 text-[13.5px] transition-colors ${ringInside}`}
                                style={{ color: active ? k.ink : k.soft }}
                            >
                                <span className="flex items-baseline gap-1.5">
                                    <span className="group-hover:text-[color:var(--k-ink)]" style={{ fontWeight: active ? 560 : 450 }}>
                                        {item.title}
                                    </span>
                                    <span className="text-[12.5px]" style={{ color: k.faint }}>
                                        {hosts[item.host].name}
                                    </span>
                                </span>
                                {active ? <span className="absolute inset-x-2.5 -bottom-px h-[2px] rounded-full" style={{ background: k.ink }} /> : null}
                            </button>
                        );
                    })}
                </div>
                <IconButton label="Hide the terminal (Cmd-J)" onClick={fold} className="ml-auto self-center">
                    <ChevronDown size={16} strokeWidth={1.75} />
                </IconButton>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-3 pt-2.5 font-plex-mono text-[12.5px] leading-5">
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className="mt-2 whitespace-pre-wrap break-words first:mt-0">
                            {prompt}
                            <span style={{ fontWeight: 500 }}>{line.text}</span>
                        </div>
                    ) : (
                        <TermText key={index} line={line} />
                    ),
                )}
                <div className="mt-2">
                    {prompt}
                    <span className="ide-caret inline-block h-[15px] w-[7px] translate-y-[3px]" style={{ background: k.ink }} />
                </div>
            </div>
            <Sash axis="y" value={height} set={setHeight} min={sizes.terminal.min} max={sizes.terminal.max} invert className="-top-[8px]" color={sashColor} />
        </section>
    );
}

function Tools({ width, setWidth, fold, terminalOpen, setTerminalOpen, terminalHeight, setTerminalHeight }: { width: number; setWidth: (value: number) => void; fold: () => void; terminalOpen: boolean; setTerminalOpen: (open: boolean) => void; terminalHeight: number; setTerminalHeight: (value: number) => void }) {
    const { sideTab, setSideTab, openSearch } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    const tabs: { id: SideTab; label: string; count?: string }[] = [
        { id: "changes", label: "Changes", count: String(changes.length) },
        { id: "files", label: "Files" },
        { id: "checks", label: "Checks", count: `${passed}/${checks.length}` },
        { id: "search", label: "Search" },
    ];
    return (
        <aside className="relative my-2 ml-2 mr-2 flex shrink-0 flex-col" style={{ width }} aria-label="Workspace tools">
            <div className="flex h-[34px] shrink-0 items-end">
                <div role="tablist" aria-label="Tools" className="flex items-end gap-[3px]">
                    {tabs.map((tab) => {
                        const active = tab.id === sideTab;
                        return (
                            <button
                                key={tab.id}
                                type="button"
                                role="tab"
                                aria-selected={active}
                                data-shot={tab.id}
                                onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))}
                                className={`relative flex items-center gap-1.5 rounded-t-[5px] border border-b-0 px-3.5 text-[13.5px] transition-colors ${active ? "z-10 -mb-px h-[35px] pb-px" : "h-[29px] hover:bg-[var(--k-paper)] hover:text-[color:var(--k-ink)]"} ${ringInside}`}
                                style={{ borderColor: k.rule, background: active ? k.sheet : k.shade, color: active ? k.ink : k.soft, fontWeight: active ? 560 : 450 }}
                            >
                                {tab.label}
                                {tab.count ? (
                                    <span className="text-[12px] font-normal tabular-nums" style={{ color: k.faint }}>
                                        {tab.count}
                                    </span>
                                ) : null}
                            </button>
                        );
                    })}
                </div>
                <IconButton label="Hide the tools (Cmd-Alt-B)" onClick={fold} className="mb-[3px] ml-auto">
                    <PanelRight size={16} strokeWidth={1.6} />
                </IconButton>
            </div>
            <section className="flex min-h-0 flex-1 flex-col overflow-hidden rounded-[6px] rounded-tl-none border" style={sheetStyle}>
                {sideTab === "changes" ? <ChangesBody /> : null}
                {sideTab === "files" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto p-2">
                        <Tree nodes={fileTree} depth={0} />
                    </div>
                ) : null}
                {sideTab === "checks" ? <ChecksBody /> : null}
                {sideTab === "search" ? <SearchBody /> : null}
            </section>
            {terminalOpen ? (
                <Terminal height={terminalHeight} setHeight={setTerminalHeight} fold={() => setTerminalOpen(false)} />
            ) : (
                <button
                    type="button"
                    onClick={() => setTerminalOpen(true)}
                    title="Show the terminal (Cmd-J)"
                    className={`mt-2 flex h-[38px] shrink-0 items-center rounded-[6px] border pl-5 pr-3 text-[13.5px] text-[color:var(--k-soft)] transition-colors hover:text-[color:var(--k-ink)] ${ring}`}
                    style={sheetStyle}
                >
                    Terminal
                    <ChevronUp size={16} strokeWidth={1.75} className="ml-auto" style={{ color: k.faint }} />
                </button>
            )}
            <Sash axis="x" value={width} set={setWidth} min={sizes.tools.min} max={sizes.tools.max} invert className="-left-[8px]" color={sashColor} />
        </aside>
    );
}

// The window ----------------------------------------------------------------------------------

export default function Kinari() {
    const { sidebarOpen, setSidebarOpen, toolsOpen, setToolsOpen, terminalOpen, setTerminalOpen } = usePanels();
    const [indexWidth, setIndexWidth] = useStored("v08.index", sizes.index.initial);
    const [toolsWidth, setToolsWidth] = useStored("v08.tools", sizes.tools.initial);
    const [terminalHeight, setTerminalHeight] = useStored("v08.terminal", sizes.terminal.initial);

    // The terminal lives on the second page. Cmd-J while that page is folded brings both back.
    // This listener is added after the one of usePanels, so it has the last word.
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if (!(event.metaKey || event.ctrlKey) || event.shiftKey || event.altKey || event.code !== "KeyJ" || toolsOpen) return;
            setToolsOpen(true);
            setTerminalOpen(true);
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [toolsOpen, setToolsOpen, setTerminalOpen]);

    return (
        <div className="flex h-[100dvh] min-w-[1180px] overflow-hidden font-instrument-sans text-[14px]" style={{ ...cssVars, background: k.paper, color: k.ink }}>
            {sidebarOpen ? <Index width={indexWidth} setWidth={setIndexWidth} fold={() => setSidebarOpen(false)} /> : null}
            <main className={`flex min-w-0 flex-1 flex-col py-2 ${sidebarOpen ? "" : "pl-2"} ${toolsOpen ? "" : "pr-2"}`}>
                <Page lights={!sidebarOpen} showIndex={sidebarOpen ? undefined : () => setSidebarOpen(true)} showTools={toolsOpen ? undefined : () => setToolsOpen(true)} />
            </main>
            {toolsOpen ? (
                <Tools width={toolsWidth} setWidth={setToolsWidth} fold={() => setToolsOpen(false)} terminalOpen={terminalOpen} setTerminalOpen={setTerminalOpen} terminalHeight={terminalHeight} setTerminalHeight={setTerminalHeight} />
            ) : null}
        </div>
    );
}
