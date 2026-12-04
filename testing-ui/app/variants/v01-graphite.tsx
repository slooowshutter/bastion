"use client";

import { Fragment, useEffect, useRef, useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowLeft, ArrowUp, Braces, Check, ChevronDown, ChevronRight, CircleMinus, FileCode, FileText, GitBranch, GitPullRequest, MessageCircle, Mic, PanelLeft, PanelRight, Paperclip, Plus, Search, X } from "lucide-react";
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
    type TermLine,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import type { Syntax } from "../shared/highlight";
import { useIde, type SideTab } from "../shared/ide-state";
import { Sash, usePanels, useStored } from "../shared/kit";
import { CodeLine, CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeChrome } from "../shared/parts";

// Graphite. A dark window where the sidebar is the window itself, and all the work sits on one rounded sheet.
// Neutral tones, type and space carry the whole hierarchy. Apricot appears only where an agent waits for the owner,
// so the approval card is the one warm object on screen. Green and red live only in diffs and results.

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
const sashColor = "rgba(237,236,234,0.3)";
// Long secondary text dissolves at its end. No row of three dots.
const fadeRight = "linear-gradient(to right, #000 calc(100% - 28px), transparent)";
const fadeTop = "linear-gradient(to bottom, transparent, #000 16px)";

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

const sizes = {
    sidebar: { initial: 280, min: 232, max: 380 },
    tools: { initial: 480, min: 360, max: 720 },
    terminal: { initial: 216, min: 96, max: 520 },
};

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

function IconButton({ label, onClick, disabled, expanded, className = "", children }: { label: string; onClick?: () => void; disabled?: boolean; expanded?: boolean; className?: string; children: React.ReactNode }) {
    return (
        <button
            type="button"
            aria-label={label}
            aria-expanded={expanded}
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

const pill = (active: boolean) =>
    `flex h-7 shrink-0 items-center gap-2 rounded-lg px-2.5 text-[13px] transition-colors duration-150 ${active ? "bg-[var(--press)] text-[var(--text)]" : "text-[var(--soft)] hover:bg-[var(--tint)] hover:text-[var(--text)]"}`;

/** Folds a panel away. The panel keeps its own size inside, so a drag of its edge never fights the motion. */
function Fold({ open, axis, children }: { open: boolean; axis: "x" | "y"; children: React.ReactNode }) {
    const reduce = useReducedMotion();
    const closed = axis === "x" ? { width: 0, opacity: 0 } : { height: 0, opacity: 0 };
    const shown = axis === "x" ? { width: "auto", opacity: 1 } : { height: "auto", opacity: 1 };
    return (
        <AnimatePresence initial={false}>
            {open ? (
                <motion.div key="fold" initial={closed} animate={shown} exit={closed} transition={{ duration: reduce ? 0 : 0.18, ease }} className="shrink-0 overflow-hidden">
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

// Left: workspaces, on the window itself ------------------------------------------------------

function Sidebar({ width }: { width: number }) {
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
        <aside className="flex h-full flex-col" style={{ width }} aria-label="Workspaces">
            <div className="flex h-14 shrink-0 items-center justify-end pr-3 pt-2">
                <IconButton label="New workspace">
                    <Plus size={16} strokeWidth={stroke} />
                </IconButton>
            </div>
            <nav className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !folded.has(group.id);
                    return (
                        <section key={group.id} className="mt-5 first:mt-1">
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
                                              className={`mt-0.5 block w-full rounded-[10px] px-3 pb-[9px] pt-2 text-left transition-colors duration-150 ${selected ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                                          >
                                              <span className="flex items-center gap-2.5">
                                                  <span className="min-w-0 flex-1 truncate text-[13.5px] leading-5" style={{ color: selected || speaks ? p.text : p.soft, fontWeight: selected ? 500 : 400 }}>
                                                      {row.title}
                                                  </span>
                                                  <StateMark state={state} />
                                              </span>
                                              <span className="mt-0.5 flex items-center gap-2 text-[12px] leading-[18px]" style={{ color: selected ? p.soft : p.mute }}>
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
                <button type="button" title={`${org.account}, 5-hour window`} className="flex h-11 w-full items-center gap-2.5 rounded-[10px] px-3 text-left transition-colors duration-150 hover:bg-[var(--tint)]">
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
        </aside>
    );
}

// Center: the chat -----------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-8 items-center gap-3 text-[13.5px]">
            <span className="w-[62px] shrink-0" style={{ color: p.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} title={`Open ${call.path}`} className="min-w-0 truncate rounded-sm underline decoration-transparent underline-offset-4 transition-colors duration-150 hover:decoration-white/40" style={{ color: p.text }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className={`min-w-0 truncate ${mono} text-[12.5px]`} style={{ color: p.text }}>
                    {call.kind === "search" ? call.query : call.kind === "app" ? call.target : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: p.mute }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} colored className="text-[12.5px]" /> : null}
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
                className="group -mx-2 flex h-8 w-[calc(100%+16px)] items-center gap-2 rounded-lg px-2 text-left text-[14px] text-[var(--soft)] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]"
            >
                <ChevronRight size={15} strokeWidth={stroke} className={`shrink-0 transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ color: p.mute }} />
                {block.summary}
                {only && only.kind === "bash" ? (
                    <span className="ml-auto flex shrink-0 items-center gap-1.5 text-[13px]" style={{ color: only.ok ? p.mute : p.red }}>
                        {only.ok ? <Check size={14} strokeWidth={2} style={{ color: p.green }} /> : <X size={14} strokeWidth={2} />}
                        {only.result}
                    </span>
                ) : null}
            </button>
            <AnimatePresence initial={false}>
                {open ? (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: reduce ? 0 : 0.16, ease }} className="overflow-hidden">
                        <div className="mt-1.5 rounded-[12px] px-3.5 py-1.5" style={{ background: "rgba(255,255,255,0.03)" }}>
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
            <div className="flex items-center gap-4 rounded-[12px] px-3.5 py-2.5" style={{ background: "rgba(255,255,255,0.03)" }}>
                <code className={`min-w-0 flex-1 truncate ${mono} text-[13px]`} style={{ color: p.soft }}>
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
            className="rounded-[14px] p-4"
            style={{
                background: "linear-gradient(180deg, rgba(242,166,90,0.105), rgba(242,166,90,0.06))",
                boxShadow: "inset 0 0 0 1px rgba(242,166,90,0.2), 0 20px 44px -24px rgba(242,166,90,0.32)",
            }}
        >
            <div className="flex items-center gap-2.5 text-[14px]">
                <span className="size-[7px] shrink-0 rounded-full" style={{ background: p.apricot, boxShadow: "0 0 0 3px rgba(242,166,90,0.18)" }} />
                <span className="font-medium" style={{ color: p.text }}>
                    {block.title}
                </span>
                <span style={{ color: "#CDB9A3" }}>on {host.name}</span>
            </div>
            <div className={`mt-3 rounded-[8px] px-3 py-2.5 ${mono} text-[13px] leading-5`} style={{ background: "rgba(18,17,15,0.5)", color: p.text }}>
                <span className="select-none" style={{ color: p.apricot, opacity: 0.75 }}>
                    ${" "}
                </span>
                {block.command}
            </div>
            <div className="mt-3.5 flex items-center gap-2">
                <button type="button" onClick={() => answerApproval("allowed")} className="h-8 rounded-[9px] px-4 text-[13.5px] font-medium transition-colors duration-150 hover:bg-white" style={{ background: p.text, color: p.ink }}>
                    Allow
                </button>
                <button type="button" onClick={() => answerApproval("always")} className="h-8 rounded-[9px] bg-white/[0.08] px-3.5 text-[13.5px] transition-colors duration-150 hover:bg-white/[0.13]" style={{ color: p.text }}>
                    Always allow
                </button>
                <button type="button" onClick={() => answerApproval("denied")} className="ml-auto h-8 rounded-[9px] px-3.5 text-[13.5px] text-[#CDB9A3] transition-colors duration-150 hover:bg-white/[0.07] hover:text-[var(--text)]">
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
                className="space-y-3 text-[15.5px] leading-[1.7]"
                codeClassName={`whitespace-nowrap rounded-[5px] bg-white/[0.07] px-[5px] py-[2px] ${mono} text-[0.84em]`}
                linkClassName="cursor-pointer rounded-sm font-medium underline decoration-white/25 decoration-1 underline-offset-[5px] transition-colors duration-150 hover:decoration-white/70"
                boldClassName="font-medium"
                bulletClassName="text-[var(--faint)]"
                listClassName="space-y-2"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <p className="text-[14px] leading-[1.6]" style={{ color: p.mute }}>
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
                <div className="max-w-[88%] rounded-[18px] px-4 py-2.5" style={{ background: p.raised }}>
                    {message.blocks.map((block, index) =>
                        block.type === "text" ? <RichText key={index} text={block.text} className="text-[15.5px] leading-[1.6]" codeClassName={`whitespace-nowrap rounded-[5px] bg-white/[0.08] px-[5px] py-[2px] ${mono} text-[0.84em]`} /> : null,
                    )}
                </div>
                <span className="mt-1.5 pr-1 text-[12px] tabular-nums" style={{ color: p.mute }}>
                    {message.time}
                </span>
            </div>
        );
    }
    return (
        <div className="space-y-4">
            {message.blocks.map((block, index) => (
                <Block key={index} block={block} id={`${message.id}-${index}`} />
            ))}
            <p className="text-[12px] tabular-nums" style={{ color: p.mute }}>
                {model} at {message.time}
                {message.seconds ? `, worked for ${message.seconds}s` : ""}
            </p>
        </div>
    );
}

function ChatView() {
    const { chat, workspace } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    const fade = "linear-gradient(to bottom, transparent, #000 24px, #000 calc(100% - 24px), transparent)";
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto" style={{ maskImage: fade, WebkitMaskImage: fade }}>
            <div className="mx-auto flex min-h-full w-full max-w-[592px] flex-col px-6 pb-8 pt-7">
                {chat.messages.length === 0 ? (
                    <div className="flex flex-1 flex-col items-center justify-center pb-6 text-center">
                        <p className="text-[21px] font-medium tracking-[-0.015em]">What should we change?</p>
                        <p className="mt-2 text-[14.5px]" style={{ color: p.mute }}>
                            A new chat in {workspace.title}, on {hosts[workspace.host].name}.
                        </p>
                    </div>
                ) : null}
                <div className="space-y-8">
                    {chat.messages.map((message) => (
                        <Message key={message.id} message={message} model={chat.model} />
                    ))}
                    {chat.state === "working" ? (
                        <div className="flex items-center gap-2.5 text-[14px]" style={{ color: p.soft }} role="status">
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
                    className={`absolute bottom-[calc(100%+8px)] z-40 origin-bottom-left rounded-[14px] p-1.5 ${className}`}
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
        <button type="button" role="menuitemradio" aria-checked={selected} onClick={onClick} className="flex h-9 w-full items-center gap-2.5 rounded-lg px-2.5 text-left text-[13.5px] transition-colors duration-100 hover:bg-white/[0.06]" style={{ color: p.text }}>
            {children}
            {selected ? <Check size={15} strokeWidth={stroke} className="ml-auto shrink-0" /> : null}
        </button>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const [menuLeft, setMenuLeft] = useState(0);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const ready = draft.trim().length > 0;
    // A menu opens above the composer, with its text in line with the text of its button.
    const toggle = (name: "model" | "effort", button: HTMLButtonElement) => {
        setMenuLeft(button.offsetLeft - 8);
        setMenu(menu === name ? null : name);
    };
    const picker = "flex h-7 items-center gap-1 rounded-lg pl-2 pr-1.5 text-[13px] transition-colors duration-150 hover:bg-white/[0.06] hover:text-[var(--text)] aria-expanded:bg-white/[0.06] aria-expanded:text-[var(--text)]";
    return (
        <div className="shrink-0 px-2 pb-4">
            <div
                ref={ref}
                className="relative mx-auto max-w-[576px] rounded-[18px] shadow-[0_0_0_1px_rgba(255,255,255,0.05),0_20px_40px_-28px_rgba(8,8,6,0.9)] transition-shadow duration-150 focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.16),0_20px_40px_-28px_rgba(8,8,6,0.9)]"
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
                    className="block w-full resize-none bg-transparent px-4 pt-3.5 text-[15.5px] leading-[24px] outline-none placeholder:text-[var(--mute)]"
                    style={{ color: p.text }}
                />
                <div className="flex items-center gap-0.5 px-2 pb-2 pt-1.5">
                    <button type="button" data-shot="model" onClick={(event) => toggle("model", event.currentTarget)} aria-expanded={menu === "model"} aria-haspopup="menu" className={picker} style={{ color: menu === "model" ? undefined : p.text }}>
                        {model.name}
                        <ChevronDown size={14} strokeWidth={stroke} style={{ color: p.mute }} />
                    </button>
                    <button type="button" onClick={(event) => toggle("effort", event.currentTarget)} aria-expanded={menu === "effort"} aria-haspopup="menu" aria-label={`Effort: ${effort}`} className={`${picker} text-[var(--soft)]`}>
                        {effort}
                        <ChevronDown size={14} strokeWidth={stroke} style={{ color: p.mute }} />
                    </button>
                    <IconButton label="Attach a file">
                        <Paperclip size={15} strokeWidth={stroke} />
                    </IconButton>
                    <span className="ml-auto mr-1.5 truncate text-[12.5px]" style={{ color: p.mute }}>
                        Runs on {hosts[workspace.host].name}
                    </span>
                    <IconButton label="Dictate">
                        <Mic size={15} strokeWidth={stroke} />
                    </IconButton>
                    <button
                        type="button"
                        onClick={send}
                        disabled={!ready}
                        aria-label="Send"
                        title="Send (Enter)"
                        className="ml-1 flex size-8 shrink-0 items-center justify-center rounded-full transition-colors duration-150"
                        style={{ background: ready ? p.text : "rgba(255,255,255,0.07)", color: ready ? p.ink : p.mute }}
                    >
                        <ArrowUp size={16} strokeWidth={2} />
                    </button>
                    <Menu open={menu === "model"} left={menuLeft} className="w-[364px]">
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
                                            <span className="min-w-0 truncate text-[12.5px]" style={{ color: p.mute }}>
                                                {item.note}
                                            </span>
                                        </MenuItem>
                                    ))}
                            </div>
                        ))}
                    </Menu>
                    <Menu open={menu === "effort"} left={menuLeft} className="w-[184px]">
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

// Center: a file -------------------------------------------------------------------------------

function Editor({ path }: { path: string }) {
    const { canGoBack, goBack, setCenter } = useIde();
    const parts = path.split("/");
    return (
        <div className="relative flex min-h-0 flex-1 flex-col">
            <div className="flex h-9 shrink-0 items-center gap-2 pl-3 pr-5 text-[13px]">
                <IconButton label="Go back to the previous place" disabled={!canGoBack} onClick={goBack}>
                    <ArrowLeft size={15} strokeWidth={stroke} />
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
                <span className="ml-auto shrink-0 pl-4 text-[12.5px]" style={{ color: p.mute }}>
                    Hold {"⌘"} and click a name to open its definition
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                <CodeView path={path} syntax={syntax} chrome={codeChrome} className={`${mono} text-[12.5px] leading-[21px]`} gutterWidth={62} padTop={8} />
            </div>
            <div className="pointer-events-none absolute inset-x-0 bottom-0 h-28" style={{ background: `linear-gradient(to top, ${p.sheet} 18%, transparent)` }} />
            <div className="pointer-events-none absolute inset-x-0 bottom-5 flex justify-center">
                <button
                    type="button"
                    onClick={() => setCenter("chat")}
                    className="pointer-events-auto flex h-9 items-center gap-2 rounded-full pl-3.5 pr-4 text-[13px] font-medium transition-colors duration-150 hover:bg-[#313130]"
                    style={{ background: p.raised, color: p.text, boxShadow: "0 0 0 1px rgba(255,255,255,0.08), 0 16px 32px -12px rgba(8,8,6,0.9)" }}
                >
                    <MessageCircle size={15} strokeWidth={stroke} />
                    Back to chat
                </button>
            </div>
        </div>
    );
}

/** Chats as soft pills, then the open files. One row for everything that can fill the center. */
function Tabs() {
    const { chats, chat, selectChat, newChat, center, openFiles, activeFile, openFile, closeFile, approval } = useIde();
    const showingCode = center === "code" && activeFile !== null;
    return (
        <div className="flex h-9 shrink-0 items-start gap-0.5 overflow-x-auto px-2.5 [scrollbar-width:none]" role="tablist" aria-label="Chats and open files">
            {chats.map((item) => {
                const active = !showingCode && item.id === chat.id;
                return (
                    <button key={item.id} type="button" role="tab" aria-selected={active} onClick={() => selectChat(item.id)} className={pill(active)}>
                        {item.title}
                        <StateMark state={settled(item.state, approval !== "pending")} />
                    </button>
                );
            })}
            <IconButton label="New chat" onClick={newChat}>
                <Plus size={15} strokeWidth={stroke} />
            </IconButton>
            {openFiles.length ? <span className="mx-2 mt-[7px] h-3.5 w-px shrink-0" style={{ background: p.line }} /> : null}
            {openFiles.map((path) => {
                const active = showingCode && path === activeFile;
                return (
                    <div key={path} className={`group relative flex h-7 shrink-0 items-center rounded-lg transition-colors duration-150 ${active ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                        <button
                            type="button"
                            role="tab"
                            aria-selected={active}
                            onClick={() => openFile(path)}
                            title={path}
                            className={`flex h-full items-center gap-1.5 rounded-lg pl-2.5 text-[13px] transition-colors duration-150 ${active ? "pr-1 text-[var(--text)]" : "pr-2.5 text-[var(--soft)] group-hover:text-[var(--text)]"}`}
                        >
                            <FileGlyph path={path} size={14} />
                            {baseName(path)}
                        </button>
                        <button
                            type="button"
                            aria-label={`Close ${baseName(path)}`}
                            title="Close"
                            onClick={() => closeFile(path)}
                            className={`flex size-5 items-center justify-center rounded-md text-[var(--mute)] transition-colors duration-150 hover:text-[var(--text)] ${active ? "mr-1 hover:bg-white/[0.08]" : "absolute right-1 opacity-0 focus-visible:opacity-100 group-hover:opacity-100"}`}
                            style={active ? undefined : { background: "#282827", boxShadow: "-6px 0 6px #282827" }}
                        >
                            <X size={13} strokeWidth={stroke} />
                        </button>
                    </div>
                );
            })}
        </div>
    );
}

// Right: changes, files, checks, search, and the terminal ---------------------------------------

function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile, center } = useIde();
    const row = "flex h-[30px] w-full items-center gap-2 rounded-lg pr-3 text-left text-[13px] transition-colors duration-150";
    return (
        <>
            {nodes.map((node) => {
                if (node.kind === "file") {
                    const active = center === "code" && node.path === activeFile;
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
                            <ChevronRight size={15} strokeWidth={stroke} className={`shrink-0 transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ color: p.mute }} />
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

function ChangesBody() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    const fade = "linear-gradient(to right, #000 calc(100% - 40px), transparent)";
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 px-2 pb-3">
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            aria-current={selected ? "true" : undefined}
                            className={`flex h-9 w-full items-center gap-2 rounded-lg px-3 text-left text-[13px] transition-colors duration-150 ${selected ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                        >
                            <FileGlyph path={item.path} />
                            <span className="shrink-0" style={{ color: selected ? p.text : p.soft }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: p.mute }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} colored />
                        </button>
                    );
                })}
            </div>
            <div className={`min-h-0 flex-1 overflow-auto ${mono} text-[12.5px] leading-[21px] [scrollbar-width:none]`} style={{ maskImage: fade, WebkitMaskImage: fade }}>
                <div className="min-w-max pb-8">
                    {change.diff.map((line, index) => {
                        if (line.kind === "hunk") {
                            // The raw "@@ -6,10 +6,14 @@" says nothing to a reader. The name of the place does.
                            const place = line.text.replace(/^@@.*?@@\s*/, "");
                            return (
                                <div key={index} className={`whitespace-pre pl-5 pr-10 ${index === 0 ? "pb-1.5" : "pb-1.5 pt-5"}`} style={{ color: p.mute }}>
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

function ChecksBody() {
    return (
        <div className="px-2">
            {checks.map((check) => (
                <div key={check.name} className="flex h-9 items-center gap-3 px-3 text-[13.5px]">
                    <span className="flex w-4 shrink-0 justify-center">
                        {check.state === "passed" ? <Check size={15} strokeWidth={2} style={{ color: p.green }} /> : null}
                        {check.state === "failed" ? <X size={15} strokeWidth={2} style={{ color: p.red }} /> : null}
                        {check.state === "running" ? <Working label="Running" /> : null}
                        {check.state === "skipped" ? <CircleMinus size={14} strokeWidth={stroke} style={{ color: p.faint }} /> : null}
                    </span>
                    <span style={{ color: check.state === "skipped" ? p.mute : p.text }}>{check.name}</span>
                    <span className="ml-auto text-[12.5px] tabular-nums" style={{ color: p.mute }}>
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
            <div className="shrink-0 px-3 pb-2">
                <label className="flex h-9 items-center gap-2.5 rounded-[10px] px-3 shadow-[0_0_0_1px_rgba(255,255,255,0)] transition-shadow duration-150 focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.18)]" style={{ background: p.raised }}>
                    <Search size={15} strokeWidth={stroke} className="shrink-0" style={{ color: p.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent text-[13.5px] outline-none placeholder:text-[var(--mute)]"
                        style={{ color: p.text }}
                    />
                </label>
                <p className="mt-3 px-2 text-[12.5px]" style={{ color: p.mute }}>
                    {results.length ? `${resultCount} results in ${results.length} files` : query.trim().length < 2 ? "Type two letters or more." : "Nothing found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-4">
                {results.map((file) => (
                    <div key={file.path} className="mt-3 first:mt-1">
                        <div className="flex h-8 items-center gap-2 px-3 text-[13px]">
                            <FileGlyph path={file.path} />
                            <span className="shrink-0" style={{ color: p.text }}>
                                {baseName(file.path)}
                            </span>
                            <span className="min-w-0 truncate text-[12.5px]" style={{ color: p.mute }}>
                                {dirName(file.path)}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-7 w-full items-center gap-3 rounded-lg pl-3 pr-3 text-left transition-colors duration-150 hover:bg-[var(--tint)]">
                                <span className={`w-[15px] shrink-0 text-right ${mono} text-[11.5px] tabular-nums`} style={{ color: p.faint }}>
                                    {match.line}
                                </span>
                                <span className={`truncate ${mono} text-[12.5px]`} style={{ color: p.soft }}>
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

const termColor: Record<TermLine["kind"], string> = { prompt: p.text, out: p.soft, ok: p.soft, err: p.red, dim: p.mute, head: p.text };

function TerminalBody({ height }: { height: number }) {
    const { terminalId } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const ref = useRef<HTMLDivElement>(null);
    // A terminal shows its last line, where the caret is.
    useEffect(() => {
        const element = ref.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [terminalId, height]);
    const prompt = (
        <>
            <span style={{ color: p.mute }}>{terminalCwd}</span>
            <span style={{ color: p.faint }}> {"❯"} </span>
        </>
    );
    return (
        <div ref={ref} className={`overflow-y-auto px-5 pb-4 ${mono} text-[12.5px] leading-[20px]`} style={{ height, maskImage: fadeTop, WebkitMaskImage: fadeTop }}>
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

function Tools({ width, terminalOpen, setTerminalOpen, terminalHeight, setTerminalHeight }: { width: number; terminalOpen: boolean; setTerminalOpen: (open: boolean) => void; terminalHeight: number; setTerminalHeight: (value: number) => void }) {
    const { sideTab, setSideTab, openSearch, terminalId, setTerminalId } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    const tabs: { id: SideTab; label: string; count?: string }[] = [
        { id: "changes", label: "Changes", count: String(changes.length) },
        { id: "files", label: "Files" },
        { id: "checks", label: "Checks", count: `${passed}/${checks.length}` },
        { id: "search", label: "Search" },
    ];
    return (
        <aside className="flex h-full flex-col border-l" style={{ width, borderColor: p.line }} aria-label="Workspace tools">
            <div className="flex h-12 shrink-0 items-center gap-0.5 pl-2.5 pr-12" role="tablist" aria-label="Tools">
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
                        >
                            {tab.label}
                            {tab.count ? (
                                <span className="-ml-0.5 text-[12px] tabular-nums" style={{ color: p.mute }}>
                                    {tab.count}
                                </span>
                            ) : null}
                        </button>
                    );
                })}
            </div>
            <div className="relative flex min-h-0 flex-1 flex-col">
                {sideTab === "changes" ? <ChangesBody /> : null}
                {sideTab === "files" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-4">
                        <Tree nodes={fileTree} depth={0} />
                    </div>
                ) : null}
                {sideTab === "checks" ? <ChecksBody /> : null}
                {sideTab === "search" ? <SearchBody /> : null}
                {terminalOpen ? <Sash axis="y" value={terminalHeight} set={setTerminalHeight} min={sizes.terminal.min} max={sizes.terminal.max} invert className="-bottom-[4px]" color={sashColor} /> : null}
            </div>
            <section className="shrink-0 border-t" style={{ borderColor: p.line }} aria-label="Terminal">
                <div className="flex h-11 items-center gap-0.5 pl-2.5 pr-3" role="tablist" aria-label="Terminals">
                    {terminals.map((item) => {
                        const active = terminalOpen && item.id === terminalId;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                role="tab"
                                aria-selected={active}
                                onClick={() => {
                                    setTerminalId(item.id);
                                    setTerminalOpen(true);
                                }}
                                className={pill(active)}
                            >
                                <span className={mono + " text-[12.5px]"}>{item.title}</span>
                                <span className="-ml-0.5 text-[12px]" style={{ color: p.mute }}>
                                    {hosts[item.host].name}
                                </span>
                            </button>
                        );
                    })}
                    <IconButton label={terminalOpen ? "Hide the terminal (Cmd-J)" : "Show the terminal (Cmd-J)"} expanded={terminalOpen} onClick={() => setTerminalOpen(!terminalOpen)} className="ml-auto">
                        <ChevronDown size={16} strokeWidth={stroke} className={`transition-transform duration-150 ${terminalOpen ? "" : "rotate-180"}`} />
                    </IconButton>
                </div>
                <Fold open={terminalOpen} axis="y">
                    <TerminalBody height={terminalHeight} />
                </Fold>
            </section>
        </aside>
    );
}

// The window -------------------------------------------------------------------------------------

export default function Graphite() {
    const { workspace, center, activeFile } = useIde();
    const { sidebarOpen, setSidebarOpen, toolsOpen, setToolsOpen, terminalOpen, setTerminalOpen } = usePanels();
    const [sidebarWidth, setSidebarWidth] = useStored("v01.sidebar", sizes.sidebar.initial);
    const [toolsWidth, setToolsWidth] = useStored("v01.tools", sizes.tools.initial);
    const [terminalHeight, setTerminalHeight] = useStored("v01.terminal", sizes.terminal.initial);
    const file = center === "code" ? activeFile : null;

    return (
        <div
            className="relative flex h-[100dvh] min-w-[1180px] overflow-hidden font-system text-[13px] [&_button:focus-visible]:outline-2 [&_button:focus-visible]:outline-offset-1 [&_button:focus-visible]:outline-[var(--focus)]"
            style={{ ...cssVars, background: p.window, color: p.text }}
        >
            <div className="absolute left-5 top-[18px] z-40 flex h-7 items-center gap-3">
                <Lights />
                <IconButton label={sidebarOpen ? "Hide the workspaces (Cmd-B)" : "Show the workspaces (Cmd-B)"} expanded={sidebarOpen} onClick={() => setSidebarOpen(!sidebarOpen)}>
                    <PanelLeft size={16} strokeWidth={stroke} />
                </IconButton>
            </div>
            <Fold open={sidebarOpen} axis="x">
                <Sidebar width={sidebarWidth} />
            </Fold>
            <div className={`relative flex min-w-0 flex-1 py-2 pr-2 ${sidebarOpen ? "" : "pl-2"}`}>
                {sidebarOpen ? <Sash axis="x" value={sidebarWidth} set={setSidebarWidth} min={sizes.sidebar.min} max={sizes.sidebar.max} className="-left-[4px]" color={sashColor} /> : null}
                <div className="relative flex min-w-0 flex-1 overflow-hidden rounded-[14px]" style={{ background: p.sheet, boxShadow: "0 0 0 1px rgba(255,255,255,0.045), 0 24px 48px -28px rgba(6,6,5,0.9)" }}>
                    <main className="relative flex min-w-0 flex-1 flex-col">
                        <header className={`flex h-12 shrink-0 items-center gap-3 transition-[padding] duration-200 ${sidebarOpen ? "pl-5" : "pl-[116px]"} ${toolsOpen ? "pr-3" : "pr-12"}`}>
                            <h1 className="shrink-0 text-[15px] font-semibold tracking-[-0.01em]">{workspace.title}</h1>
                            <span className="flex min-w-0 items-center gap-1.5 text-[13px]" style={{ color: p.mute }}>
                                <GitBranch size={13} strokeWidth={stroke} className="shrink-0" />
                                <span className="truncate">{workspace.branch}</span>
                            </span>
                            <button type="button" className="ml-auto flex h-7 shrink-0 items-center gap-1.5 rounded-lg bg-white/[0.06] px-2.5 text-[13px] transition-colors duration-150 hover:bg-white/[0.1]" style={{ color: p.text }}>
                                <GitPullRequest size={14} strokeWidth={stroke} style={{ color: p.soft }} />
                                {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                            </button>
                        </header>
                        <Tabs />
                        {file ? (
                            <Editor path={file} />
                        ) : (
                            <>
                                <ChatView />
                                <Composer />
                            </>
                        )}
                        {toolsOpen ? <Sash axis="x" value={toolsWidth} set={setToolsWidth} min={sizes.tools.min} max={sizes.tools.max} invert className="-right-[4px]" color={sashColor} /> : null}
                    </main>
                    <Fold open={toolsOpen} axis="x">
                        <Tools width={toolsWidth} terminalOpen={terminalOpen} setTerminalOpen={setTerminalOpen} terminalHeight={terminalHeight} setTerminalHeight={setTerminalHeight} />
                    </Fold>
                    <IconButton label={toolsOpen ? "Hide the tools (Cmd-Alt-B)" : "Show the tools (Cmd-Alt-B)"} expanded={toolsOpen} onClick={() => setToolsOpen(!toolsOpen)} className="absolute right-3 top-[10px] z-10">
                        <PanelRight size={16} strokeWidth={stroke} />
                    </IconButton>
                </div>
            </div>
        </div>
    );
}
