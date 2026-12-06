"use client";

import { useEffect, useRef, useState } from "react";
import { AnimatePresence, MotionConfig, motion } from "framer-motion";
import { ArrowLeft, ArrowUp, Check, ChevronRight, CornerUpLeft, GitBranch, GitPullRequest, Mic, Minus, PanelLeft, PanelRight, Paperclip, Plus, Search, Settings, SquareTerminal, X } from "lucide-react";
import {
    activeWorkspaceId,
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
    type GitMark,
    type TermLine,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import type { Syntax } from "../shared/highlight";
import { useIde, type SideTab } from "../shared/ide-state";
import { Sash, usePanels, useStored } from "../shared/kit";
import { CodeLine, CodeView, MatchText, RichText, baseName, dirName, compact, useChatScroll, useDismiss, useSearchInputFocus, type CodeChrome } from "../shared/parts";

// Ember. Warm charcoal, one amber accent, and book typography.
// The idea: the agent's answer reads like a well set page. The chat is the one lit sheet in the window;
// the workspaces and the tools rest on the dark desk around it, and only code gets a surface of its own.
// Six colors, one job each: charcoal holds, cream speaks, amber is yours (what you press, where you are),
// clay is an agent that waits for you, sage is added or passed, brick is removed or failed.

const p = {
    desk: "#1A1815",
    well: "#201D1A",
    page: "#252220",
    raised: "#2F2B27",
    float: "#353029",
    line: "rgba(255,240,220,0.08)",
    text: "#EFE9DF",
    soft: "#C2B9AB",
    mute: "#9C9385",
    faint: "#6E675C",
    amber: "#E8A857",
    clay: "#D4835F",
    sage: "#9DBF8A",
    brick: "#E07A6B",
    ink: "#1F1A12",
};

const cream = (alpha: number) => `rgba(255,240,220,${alpha})`;

// Colors that a hover or a focus class needs go through CSS variables.
const vars = {
    "--sb-thumb": cream(0.12),
    "--selection": "rgba(232,168,87,0.28)",
    "--amber": p.amber,
    "--text": p.text,
    "--soft": p.soft,
    "--mute": p.mute,
    "--faint": p.faint,
    "--hover": cream(0.045),
    "--selected": cream(0.075),
    "--code": cream(0.07),
    "--match": "rgba(232,168,87,0.2)",
    "--link-line": "rgba(232,168,87,0.45)",
    "--amber-line": "rgba(232,168,87,0.5)",
} as React.CSSProperties;

const syntax: Syntax = "vesper";

const codeChrome: CodeChrome = {
    gutter: p.faint,
    gutterActive: p.soft,
    activeLine: cream(0.035),
    indentGuide: cream(0.045),
    flash: "rgba(232,168,87,0.22)",
    link: p.amber,
    hoverBg: p.float,
    hoverBorder: p.line,
    hoverFg: p.text,
};

const shadow = {
    page: `0 0 0 1px ${cream(0.05)}, 0 30px 60px -30px rgba(6,4,2,0.7)`,
    composer: `0 0 0 1px var(--edge, ${cream(0.07)}), 0 14px 34px -16px rgba(6,4,2,0.7)`,
    float: `0 0 0 1px ${cream(0.09)}, 0 22px 48px -16px rgba(4,3,1,0.8)`,
    waiting: "0 0 0 1px rgba(212,131,95,0.38), 0 18px 44px -20px rgba(212,131,95,0.34)",
    quiet: `0 0 0 1px ${cream(0.06)}`,
};

const sizes = {
    sidebar: { initial: 284, min: 232, max: 360 },
    tools: { initial: 452, min: 360, max: 680 },
    terminal: { initial: 268, min: 140, max: 560 },
};

const ring = "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[color:var(--amber)]";
// A list that scrolls under another panel fades out instead of being cut.
const fadeOut = "[mask-image:linear-gradient(to_bottom,black_calc(100%-24px),transparent)]";
const ringIn = "focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-[color:var(--amber)]";

// Small parts -------------------------------------------------------------------------------

function useWindowSize() {
    const [size, setSize] = useState(() => ({ width: window.innerWidth, height: window.innerHeight }));
    useEffect(() => {
        const onResize = () => setSize({ width: window.innerWidth, height: window.innerHeight });
        window.addEventListener("resize", onResize);
        return () => window.removeEventListener("resize", onResize);
    }, []);
    return size;
}

function TrafficLights() {
    return (
        <span className="pointer-events-none absolute left-5 top-[22px] z-40 flex items-center gap-2" aria-hidden>
            <span className="size-3 rounded-full bg-[#ff5f57]" />
            <span className="size-3 rounded-full bg-[#febc2e]" />
            <span className="size-3 rounded-full bg-[#28c840]" />
        </span>
    );
}

function IconButton({ label, onClick, disabled, pressed, className = "", children }: { label: string; onClick?: () => void; disabled?: boolean; pressed?: boolean; className?: string; children: React.ReactNode }) {
    return (
        <button
            type="button"
            aria-label={label}
            title={label}
            aria-pressed={pressed}
            disabled={disabled}
            onClick={onClick}
            className={`flex size-7 shrink-0 items-center justify-center rounded-[8px] hover:bg-[var(--hover)] hover:text-[var(--text)] disabled:opacity-35 disabled:hover:bg-transparent disabled:hover:text-[var(--mute)] ${pressed ? "text-[var(--soft)]" : "text-[var(--mute)]"} ${ring} ${className}`}
        >
            {children}
        </button>
    );
}

/** The state of an agent as a shape: a ring that breathes while it works, a full dot when it has something for you. */
function StateMark({ state }: { state: AgentState }) {
    if (state === "idle") return null;
    const label = agentStateLabels[state];
    if (state === "working") {
        return <span role="img" aria-label={label} title={label} className="ide-pulse block size-[7px] shrink-0 rounded-full border-[1.5px]" style={{ borderColor: p.soft }} />;
    }
    const color = state === "needs-you" ? p.clay : state === "error" ? p.brick : p.text;
    return <span role="img" aria-label={label} title={label} className="block size-[7px] shrink-0 rounded-full" style={{ background: color, boxShadow: state === "needs-you" ? "0 0 0 3px rgba(212,131,95,0.2)" : undefined }} />;
}

/** Lines added and removed. Quiet in a list; sage and brick only where the diff is the subject. */
function Counts({ added, removed, colored = false, className = "text-[11.5px]" }: { added: number; removed: number; colored?: boolean; className?: string }) {
    return (
        <span className={`shrink-0 whitespace-nowrap tabular-nums ${className}`} style={{ color: p.mute }}>
            <span style={{ color: colored ? p.sage : undefined }}>+{compact(added)}</span> <span style={{ color: colored ? p.brick : undefined }}>{"−"}{compact(removed)}</span>
        </span>
    );
}

/** A text tab: the selected one is cream on a short amber rule. No box. */
function TextTab({ active, onClick, children, trail, shot, className = "" }: { active: boolean; onClick: () => void; children: React.ReactNode; trail?: React.ReactNode; shot?: string; className?: string }) {
    return (
        <button
            type="button"
            role="tab"
            aria-selected={active}
            data-shot={shot}
            onClick={onClick}
            className={`flex h-8 shrink-0 items-center gap-1.5 rounded-[8px] px-2.5 text-[13px] ${active ? "text-[var(--text)]" : "text-[var(--mute)] hover:text-[var(--soft)]"} ${ring} ${className}`}
        >
            <span className="relative flex h-full items-center">
                {children}
                {active ? <span className="absolute inset-x-0 bottom-[3px] h-[1.5px] rounded-full" style={{ background: p.amber }} /> : null}
            </span>
            {trail}
        </button>
    );
}

// Left: workspaces --------------------------------------------------------------------------

function Sidebar({ width, setWidth, max }: { width: number; setWidth: (value: number) => void; max: number }) {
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
        <aside className="relative flex shrink-0 flex-col" style={{ width }} aria-label="Workspaces">
            <div className="flex h-14 shrink-0 items-center justify-end pr-3">
                <IconButton label="New workspace (Cmd-N)">
                    <Plus size={16} strokeWidth={1.6} />
                </IconButton>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2.5 pb-3">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !folded.has(group.id);
                    return (
                        <section key={group.id} className="mt-4 first:mt-0">
                            <button type="button" onClick={() => fold(group.id)} aria-expanded={open} className={`group/head flex h-8 w-full items-center gap-2 rounded-[8px] px-2.5 text-left text-[12px] text-[var(--mute)] hover:text-[var(--soft)] ${ringIn}`}>
                                <span>{group.label}</span>
                                <span className="tabular-nums" style={{ color: p.faint }}>
                                    {rows.length}
                                </span>
                                <ChevronRight size={13} strokeWidth={1.75} className={`ml-auto transition-transform duration-150 ${open ? "rotate-90 opacity-0 group-hover/head:opacity-100" : ""}`} />
                            </button>
                            {open
                                ? rows.map((row) => {
                                      const selected = row.id === workspace.id;
                                      // Once the owner has answered the approval, that agent waits for nobody.
                                      const state: AgentState = row.id === activeWorkspaceId && row.agent === "needs-you" && approval !== "pending" ? "idle" : row.agent;
                                      const speaks = state === "needs-you" || state === "error" || state === "unread";
                                      return (
                                          <button
                                              key={row.id}
                                              type="button"
                                              onClick={() => selectWorkspace(row.id)}
                                              aria-current={selected ? "true" : undefined}
                                              className={`block w-full rounded-[10px] px-2.5 py-[7px] text-left ${ringIn} ${selected ? "bg-[var(--selected)]" : "hover:bg-[var(--hover)]"}`}
                                          >
                                              <span className="flex items-center gap-2">
                                                  <span className="flex w-[10px] shrink-0 justify-center">
                                                      <StateMark state={state} />
                                                  </span>
                                                  <span className="min-w-0 flex-1 truncate text-[13.5px] leading-5" style={{ color: selected || speaks ? p.text : state === "working" ? p.soft : p.mute, fontWeight: selected ? 500 : 400 }}>
                                                      {row.title}
                                                  </span>
                                                  {row.host !== "home" ? (
                                                      <span className="shrink-0 rounded-[5px] px-[5px] text-[11px] leading-4" style={{ color: p.mute, background: cream(0.06) }} title={`Runs on ${hosts[row.host].name}`}>
                                                          {hosts[row.host].short}
                                                      </span>
                                                  ) : null}
                                                  <Counts added={row.added} removed={row.removed} />
                                              </span>
                                              {speaks ? (
                                                  <span className="mt-px block truncate pl-[18px] text-[12.5px] leading-[18px]" style={{ color: p.mute }}>
                                                      {row.preview}
                                                  </span>
                                              ) : null}
                                          </button>
                                      );
                                  })
                                : null}
                        </section>
                    );
                })}
            </div>
            <div className="group/org flex h-14 shrink-0 items-center gap-2.5 pl-5 pr-3">
                <span className="flex size-6 shrink-0 items-center justify-center rounded-[7px] text-[11.5px] font-semibold" style={{ background: p.raised, color: p.soft }}>
                    {org.initial}
                </span>
                <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: p.soft }}>
                    {org.name}
                </span>
                <span className="text-[12px] tabular-nums" style={{ color: p.mute }} title={`${org.account}, 5-hour window`}>
                    {org.usage}% used
                </span>
                <IconButton label="Settings" className="-ml-1 opacity-0 focus-visible:opacity-100 group-hover/org:opacity-100">
                    <Settings size={15} strokeWidth={1.6} />
                </IconButton>
            </div>
            <Sash axis="x" value={width} set={setWidth} min={sizes.sidebar.min} max={max} className="-right-[3px]" color="rgba(232,168,87,0.6)" />
        </aside>
    );
}

// Center: the page --------------------------------------------------------------------------

const proseCode = "whitespace-nowrap rounded-[5px] bg-[var(--code)] px-[5px] py-[1.5px] font-jetbrains text-[0.79em] text-[var(--text)] [font-variant-ligatures:none]";
const proseLink = `rounded-[3px] font-jetbrains text-[0.79em] text-[var(--text)] underline decoration-[color:var(--link-line)] decoration-1 underline-offset-[5px] hover:text-[var(--amber)] hover:decoration-[color:var(--amber)] ${ring}`;

function ToolRow({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-7 items-center gap-3 text-[13px]">
            <span className="w-[58px] shrink-0" style={{ color: p.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} title={`Open ${call.path}`} className={`min-w-0 truncate rounded-[3px] text-[var(--soft)] hover:text-[var(--text)] hover:underline hover:underline-offset-4 ${ring}`}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="min-w-0 truncate font-jetbrains text-[12.5px]" style={{ color: p.soft }}>
                    {call.kind === "search" ? call.query : call.kind === "app" ? call.target : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: p.mute }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} className="text-[12px]" /> : null}
                {call.kind === "bash" ? (
                    <span style={{ color: call.ok ? undefined : p.brick }}>
                        {call.result}, {call.seconds}s
                    </span>
                ) : null}
            </span>
        </div>
    );
}

function ToolGroup({ block, id }: { block: Extract<ChatBlock, { type: "tools" }>; id: string }) {
    const { openTools, toggleTools } = useIde();
    const open = openTools.has(id);
    const only = block.calls.length === 1 ? block.calls[0] : null;
    return (
        <div className="px-4">
            <button type="button" onClick={() => toggleTools(id)} aria-expanded={open} className={`-ml-5 flex h-7 w-[calc(100%+20px)] items-center gap-1.5 rounded-[6px] text-left text-[13px] text-[var(--mute)] hover:text-[var(--text)] ${ring}`}>
                <ChevronRight size={14} strokeWidth={1.75} className={`shrink-0 transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ color: p.faint }} />
                <span>{block.summary}</span>
                {only && only.kind === "bash" && !open ? (
                    <span className="ml-auto flex shrink-0 items-center gap-1.5 text-[12px]" style={{ color: only.ok ? p.mute : p.brick }}>
                        {only.ok ? <Check size={13} strokeWidth={2} style={{ color: p.sage }} /> : <X size={13} strokeWidth={2} />}
                        {only.result}
                    </span>
                ) : null}
            </button>
            <AnimatePresence initial={false}>
                {open ? (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} className="overflow-hidden">
                        <div className="pb-1 pt-0.5">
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

function Approval({ block }: { block: Extract<ChatBlock, { type: "approval" }> }) {
    const { approval, answerApproval } = useIde();
    const pending = approval === "pending";
    const denied = approval === "denied";
    const quiet = `flex h-8 items-center rounded-[8px] px-3.5 text-[13px] ${ring}`;
    return (
        <div className="rounded-[14px] p-1.5" style={{ background: p.raised, boxShadow: pending ? shadow.waiting : shadow.quiet }}>
            <div className="flex h-9 items-center gap-2.5 px-2.5 text-[13.5px]" style={{ color: p.soft }}>
                {pending ? <StateMark state="needs-you" /> : null}
                <span>
                    {block.title} on <span style={{ color: p.text }}>{hosts[block.host].name}</span>
                </span>
            </div>
            <div className="overflow-x-auto whitespace-pre rounded-[8px] px-3 py-2.5 font-jetbrains text-[13px] leading-5 [font-variant-ligatures:none]" style={{ background: p.desk, color: p.text }}>
                <span className="select-none" style={{ color: p.faint }}>
                    ${" "}
                </span>
                {block.command}
            </div>
            {pending ? (
                <div className="mt-1.5 flex items-center gap-1.5">
                    <button type="button" onClick={() => answerApproval("allowed")} className={`${quiet} font-semibold hover:brightness-110`} style={{ background: p.amber, color: p.ink }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className={`${quiet} text-[var(--text)] hover:brightness-125`} style={{ background: cream(0.08) }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className={`${quiet} text-[var(--soft)] hover:bg-[var(--hover)] hover:text-[var(--text)]`}>
                        Deny
                    </button>
                </div>
            ) : (
                <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="mt-1.5 flex h-8 items-center gap-2 px-2.5 text-[13px]" style={{ color: denied ? p.brick : p.soft }}>
                    {denied ? <X size={14} strokeWidth={2} /> : <Check size={14} strokeWidth={2} style={{ color: p.sage }} />}
                    {denied ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                </motion.div>
            )}
        </div>
    );
}

function AgentMessage({ message, model }: { message: ChatMessage; model: string }) {
    return (
        <article className="space-y-4">
            {message.blocks.map((block, index) => {
                if (block.type === "text") {
                    return (
                        <RichText
                            key={index}
                            text={block.text}
                            className="space-y-4 px-4 font-newsreader text-[16.5px] leading-[1.7] [text-wrap:pretty] [&>ul]:mt-3"
                            codeClassName={proseCode}
                            linkClassName={proseLink}
                            boldClassName="font-semibold"
                            bulletClassName="w-2 shrink-0 text-center text-[var(--faint)]"
                            listClassName="-ml-[18px] space-y-2"
                        />
                    );
                }
                if (block.type === "thinking") {
                    return (
                        <p key={index} className="px-4 font-newsreader text-[15.5px] italic leading-[1.65]" style={{ color: p.mute }}>
                            <span className="mr-2.5 font-dm-sans text-[12.5px] not-italic">Thought for {block.seconds}s</span>
                            {block.text}
                        </p>
                    );
                }
                if (block.type === "tools") return <ToolGroup key={index} block={block} id={`${message.id}-${index}`} />;
                return <Approval key={index} block={block} />;
            })}
            <p className="px-4 text-[12px] tabular-nums" style={{ color: p.mute }}>
                {model}, {message.time}
                {message.seconds ? `, ${message.seconds}s` : ""}
            </p>
        </article>
    );
}

function UserMessage({ message }: { message: ChatMessage }) {
    return (
        <div className="group/mine relative flex justify-end">
            <div className="max-w-[86%] rounded-[14px] px-4 py-2.5" style={{ background: p.raised }}>
                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} className="space-y-2 text-[15px] leading-[1.55] [text-wrap:pretty]" codeClassName="rounded-[5px] bg-[var(--code)] px-[5px] py-px font-jetbrains text-[0.85em]" /> : null))}
            </div>
            <time className="absolute -bottom-[22px] right-1 text-[11.5px] tabular-nums opacity-0 transition-opacity duration-150 group-hover/mine:opacity-100" style={{ color: p.mute }}>
                {message.time}
            </time>
        </div>
    );
}

function ChatPage() {
    const { chat, workspace } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    const empty = chat.messages.length === 0;
    return (
        <div className="relative flex min-h-0 flex-1 flex-col">
            <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto px-6">
                {empty ? (
                    <div className="flex h-full flex-col items-center justify-center pb-10 text-center">
                        <h2 className="font-newsreader text-[27px] leading-[1.25] tracking-[-0.01em]" style={{ color: p.text }}>
                            What would you like to change?
                        </h2>
                        <p className="mt-2.5 text-[13.5px]" style={{ color: p.mute }}>
                            A new chat in {workspace.title}, on {hosts[workspace.host].name}.
                        </p>
                    </div>
                ) : (
                    <div className="mx-auto w-full max-w-[568px] space-y-9 pb-9 pt-7">
                        {chat.messages.map((message) => (message.role === "user" ? <UserMessage key={message.id} message={message} /> : <AgentMessage key={message.id} message={message} model={chat.model} />))}
                        {chat.state === "working" ? (
                            <div className="flex items-center gap-2.5 px-4" style={{ color: p.mute }} role="status">
                                <StateMark state="working" />
                                <span className="font-newsreader text-[15.5px] italic">Working</span>
                            </div>
                        ) : null}
                    </div>
                )}
            </div>
            <div className="pointer-events-none absolute inset-x-0 top-0 h-6" style={{ background: `linear-gradient(${p.page}, rgba(37,34,32,0))` }} />
            <div className="pointer-events-none absolute inset-x-0 bottom-0 h-8" style={{ background: `linear-gradient(rgba(37,34,32,0), ${p.page})` }} />
        </div>
    );
}

function Menu({ open, label, className, children }: { open: boolean; label: string; className: string; children: React.ReactNode }) {
    return (
        <AnimatePresence>
            {open ? (
                <motion.div
                    role="menu"
                    aria-label={label}
                    initial={{ opacity: 0, y: 4 }}
                    animate={{ opacity: 1, y: 0 }}
                    exit={{ opacity: 0, y: 2 }}
                    transition={{ duration: 0.14 }}
                    className={`absolute bottom-[calc(100%+8px)] left-0 z-40 rounded-[12px] p-1 ${className}`}
                    style={{ background: p.float, boxShadow: shadow.float }}
                >
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
    return (
        <button type="button" role="menuitemradio" aria-checked={selected} onClick={onClick} className={`flex h-[34px] w-full items-center gap-3 rounded-[8px] pl-2.5 pr-2 text-left text-[13.5px] text-[var(--text)] hover:bg-[var(--selected)] ${ringIn}`}>
            <span className="flex min-w-0 flex-1 items-baseline gap-2.5">{children}</span>
            <span className="flex w-4 shrink-0 justify-center">{selected ? <Check size={14} strokeWidth={2} style={{ color: p.amber }} /> : null}</span>
        </button>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const ready = draft.trim().length > 0;
    const picker = `flex h-7 items-center gap-1 rounded-[8px] pl-2 pr-1.5 text-[12.5px] hover:bg-[var(--hover)] hover:text-[var(--text)] ${ring}`;
    return (
        <div className="shrink-0 px-6 pb-5">
            <div className="mx-auto max-w-[568px] rounded-[14px] has-[textarea:focus]:[--edge:var(--amber-line)]" style={{ background: p.raised, boxShadow: shadow.composer }}>
                <textarea
                    value={draft}
                    onChange={(event) => setDraft(event.target.value)}
                    onKeyDown={(event) => {
                        if (event.key === "Enter" && !event.shiftKey) {
                            event.preventDefault();
                            send();
                        }
                    }}
                    rows={1}
                    placeholder="Ask for a change, @ for files, / for skills"
                    aria-label="Message"
                    className="block max-h-[220px] min-h-[46px] w-full resize-none bg-transparent px-4 pt-3.5 text-[15px] leading-[1.5] outline-hidden [field-sizing:content] placeholder:text-[var(--mute)]"
                    style={{ color: p.text, caretColor: p.amber }}
                />
                <div ref={ref} className="flex items-center gap-0.5 px-2 pb-2 pt-1">
                    <span className="relative">
                        <button type="button" data-shot="model" onClick={() => setMenu(menu === "model" ? null : "model")} aria-haspopup="menu" aria-expanded={menu === "model"} className={`${picker} text-[var(--soft)]`}>
                            {model.name}
                            <ChevronRight size={12} strokeWidth={1.75} className="rotate-90" style={{ color: p.faint }} />
                        </button>
                        <Menu open={menu === "model"} label="Model" className="w-[352px]">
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
                                                <span className="truncate text-[12.5px]" style={{ color: p.mute }}>
                                                    {item.note}
                                                </span>
                                            </MenuItem>
                                        ))}
                                </div>
                            ))}
                        </Menu>
                    </span>
                    <span className="relative">
                        <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} aria-haspopup="menu" aria-expanded={menu === "effort"} aria-label={`Effort: ${effort}`} className={`${picker} text-[var(--mute)]`}>
                            {effort}
                            <ChevronRight size={12} strokeWidth={1.75} className="rotate-90" style={{ color: p.faint }} />
                        </button>
                        <Menu open={menu === "effort"} label="Effort" className="w-[176px]">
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
                    </span>
                    <IconButton label="Attach a file">
                        <Paperclip size={15} strokeWidth={1.6} />
                    </IconButton>
                    <span className="ml-auto mr-1.5 truncate text-[12px]" style={{ color: p.mute }}>
                        Runs on {hosts[workspace.host].name}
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
                        className={`ml-1 flex size-[30px] shrink-0 items-center justify-center rounded-full ${ready ? "hover:brightness-110" : ""} ${ring}`}
                        style={{ background: ready ? p.amber : cream(0.07), color: ready ? p.ink : p.faint }}
                    >
                        <ArrowUp size={16} strokeWidth={2.25} />
                    </button>
                </div>
            </div>
        </div>
    );
}

// Center: a file ----------------------------------------------------------------------------

function EditorView({ path }: { path: string }) {
    const { canGoBack, goBack, setCenter, chat } = useIde();
    const dir = dirName(path);
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex h-10 shrink-0 items-center gap-2 pl-[18px] pr-4 text-[12.5px]">
                <IconButton label="Go back to the last place" disabled={!canGoBack} onClick={goBack}>
                    <ArrowLeft size={15} strokeWidth={1.75} />
                </IconButton>
                <span className="flex min-w-0 items-baseline whitespace-pre">
                    {dir ? (
                        <>
                            <span className="min-w-0 truncate" style={{ color: p.mute }}>
                                {dir.split("/").join(" / ")}
                            </span>
                            <span className="shrink-0" style={{ color: p.mute }}>
                                {" / "}
                            </span>
                        </>
                    ) : null}
                    <span className="shrink-0" style={{ color: p.text }}>
                        {baseName(path)}
                    </span>
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-1.5 pl-4 text-[12px]" style={{ color: p.mute }}>
                    <kbd className="flex h-[18px] min-w-[18px] items-center justify-center rounded-[5px] px-1 font-dm-sans text-[11.5px]" style={{ background: cream(0.07), color: p.soft }}>
                        {"⌘"}
                    </kbd>
                    click a name to open its definition
                </span>
                <button type="button" onClick={() => setCenter("chat")} title={`Back to ${chat.title}`} className={`ml-2 flex h-7 shrink-0 items-center gap-1.5 rounded-[8px] pl-2 pr-2.5 text-[12.5px] text-[var(--text)] hover:brightness-125 ${ring}`} style={{ background: cream(0.08) }}>
                    <CornerUpLeft size={14} strokeWidth={1.75} style={{ color: p.amber }} />
                    Back to chat
                </button>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                <CodeView path={path} syntax={syntax} chrome={codeChrome} className="font-jetbrains text-[13px] leading-[21px] [font-variant-ligatures:none]" gutterWidth={62} padTop={6} />
            </div>
        </div>
    );
}

function PageHeader({ lead, trail }: { lead: boolean; trail: React.ReactNode }) {
    const { workspace, chats, chat, selectChat, newChat, center, openFiles, activeFile, openFile, closeFile, approval } = useIde();
    const showingCode = center === "code" && activeFile !== null;
    return (
        <header className="shrink-0">
            <div className="flex h-10 items-center gap-3 pr-2.5 pt-[3px]" style={{ paddingLeft: lead ? 116 : 24 }}>
                <h1 className="truncate font-newsreader text-[17.5px] font-medium leading-none tracking-[-0.005em]" style={{ color: p.text }}>
                    {workspace.title}
                </h1>
                <span className="flex min-w-0 items-center gap-1.5 text-[12.5px]" style={{ color: p.mute }}>
                    <GitBranch size={13} strokeWidth={1.6} className="shrink-0" />
                    <span className="truncate">{workspace.branch}</span>
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-1.5">
                    <button type="button" className={`flex h-7 items-center gap-1.5 rounded-[8px] px-2.5 text-[12.5px] text-[var(--soft)] hover:bg-[var(--hover)] hover:text-[var(--text)] ${ring}`}>
                        <GitPullRequest size={14} strokeWidth={1.6} />
                        {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                    </button>
                    {trail}
                </span>
            </div>
            <div className="flex h-9 items-center px-3.5" role="tablist" aria-label="Chats and files">
                <div className="flex min-w-0 items-center overflow-x-auto [scrollbar-width:none]">
                    {chats.map((item) => {
                        const state: AgentState = item.state === "needs-you" && approval !== "pending" ? "idle" : item.state;
                        return (
                            <TextTab key={item.id} active={!showingCode && item.id === chat.id} onClick={() => selectChat(item.id)} trail={<StateMark state={state} />}>
                                <span className="max-w-[180px] truncate">{item.title}</span>
                            </TextTab>
                        );
                    })}
                    <IconButton label="New chat" onClick={newChat} className="ml-0.5">
                        <Plus size={15} strokeWidth={1.6} />
                    </IconButton>
                    {openFiles.length ? <span className="mx-3 h-3.5 w-px shrink-0" style={{ background: p.line }} /> : null}
                    {openFiles.map((path) => {
                        const active = showingCode && path === activeFile;
                        return (
                            <span key={path} className="group/file relative flex shrink-0 items-center">
                                <TextTab active={active} onClick={() => openFile(path)} className="pr-7 font-jetbrains !text-[12px]">
                                    {baseName(path)}
                                </TextTab>
                                <button
                                    type="button"
                                    onClick={() => closeFile(path)}
                                    aria-label={`Close ${baseName(path)}`}
                                    title="Close"
                                    className={`absolute right-1 flex size-5 items-center justify-center rounded-[6px] text-[var(--mute)] hover:bg-[var(--selected)] hover:text-[var(--text)] focus-visible:opacity-100 group-hover/file:opacity-100 ${active ? "" : "opacity-0"} ${ring}`}
                                >
                                    <X size={12} strokeWidth={1.75} />
                                </button>
                            </span>
                        );
                    })}
                </div>
            </div>
        </header>
    );
}

// Right: changes, files, checks, search -----------------------------------------------------

function hunkLabel(text: string): string {
    const match = text.match(/^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@\s*(.*)$/);
    if (!match) return text;
    return match[2] ? match[2] : `From line ${match[1]}`;
}

function ChangesPane() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0">
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            aria-current={selected ? "true" : undefined}
                            className={`flex h-8 w-full items-baseline gap-2 rounded-[8px] px-2.5 text-left text-[13px] leading-8 ${ringIn} ${selected ? "bg-[var(--selected)]" : "hover:bg-[var(--hover)]"}`}
                        >
                            <span className="shrink-0" style={{ color: selected ? p.text : p.soft }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 flex-1 truncate text-[12px]" style={{ color: p.mute }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} />
                        </button>
                    );
                })}
            </div>
            <div className="mt-2 flex min-h-0 flex-1 flex-col overflow-hidden rounded-[12px]" style={{ background: p.well }}>
                <div className="flex h-10 shrink-0 items-center gap-3 pl-4 pr-3 text-[12.5px]">
                    <button type="button" onClick={() => openFile(change.path)} title="Open the file" className={`flex min-w-0 items-baseline rounded-[3px] hover:underline hover:underline-offset-4 ${ring}`} style={{ color: p.text }}>
                        <span className="min-w-0 truncate" style={{ color: p.mute }}>
                            {dirName(change.path)}/
                        </span>
                        <span className="shrink-0">{baseName(change.path)}</span>
                    </button>
                    <Counts added={change.added} removed={change.removed} colored className="ml-auto text-[12px]" />
                </div>
                <div className="min-h-0 flex-1 overflow-auto font-jetbrains text-[12.5px] leading-5 [font-variant-ligatures:none] [mask-image:linear-gradient(to_right,black_calc(100%-32px),transparent)]">
                    <div className="min-w-max pb-4">
                        {change.diff.map((line, index) => {
                            if (line.kind === "hunk") {
                                return (
                                    <div key={index} className={`sticky left-0 w-fit whitespace-pre pl-4 pb-1.5 font-dm-sans text-[12px] ${index === 0 ? "pt-0.5" : "pt-4"}`} style={{ color: p.mute }}>
                                        {hunkLabel(line.text)}
                                    </div>
                                );
                            }
                            // A removed line has no new number: it opens the file at the next line that still exists.
                            const target = line.newLine ?? change.diff.slice(index).find((next) => next.newLine)?.newLine;
                            return (
                                <button
                                    key={index}
                                    type="button"
                                    onClick={() => openFile(change.path, target)}
                                    title={target ? `Open at line ${target}` : "Open the file"}
                                    className={`flex w-full whitespace-pre text-left hover:brightness-125 ${ringIn}`}
                                    style={{ background: line.kind === "add" ? "rgba(157,191,138,0.1)" : line.kind === "del" ? "rgba(224,122,107,0.1)" : undefined }}
                                >
                                    <span className="w-[42px] shrink-0 select-none pr-2.5 text-right tabular-nums" style={{ color: p.faint }}>
                                        {line.newLine ?? ""}
                                    </span>
                                    <span className="w-[18px] shrink-0 select-none" style={{ color: line.kind === "add" ? p.sage : line.kind === "del" ? p.brick : p.faint }}>
                                        {line.kind === "add" ? "+" : line.kind === "del" ? "−" : " "}
                                    </span>
                                    <span className="pr-10" style={{ opacity: line.kind === "del" ? 0.72 : 1 }}>
                                        <CodeLine text={line.text} path={change.path} syntax={syntax} />
                                    </span>
                                </button>
                            );
                        })}
                    </div>
                </div>
            </div>
        </div>
    );
}

const markWords: Record<GitMark, string> = { M: "changed", A: "new", U: "new" };

function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile, center } = useIde();
    return (
        <>
            {nodes.map((node) => {
                const isDir = node.kind === "dir";
                const open = expanded.has(node.path);
                const active = !isDir && center === "code" && node.path === activeFile;
                return (
                    <div key={node.path}>
                        <button
                            type="button"
                            onClick={() => (isDir ? toggleFolder(node.path) : openFile(node.path))}
                            aria-expanded={isDir ? open : undefined}
                            className={`flex h-7 w-full items-center rounded-[8px] pr-2.5 text-left text-[13px] ${ringIn} ${active ? "bg-[var(--selected)]" : "hover:bg-[var(--hover)]"}`}
                            style={{ paddingLeft: 4 + depth * 14, color: isDir ? p.soft : p.text }}
                        >
                            <span className="flex w-5 shrink-0 justify-center" style={{ color: p.faint }}>
                                {isDir ? <ChevronRight size={13} strokeWidth={1.75} className={`transition-transform duration-150 ${open ? "rotate-90" : ""}`} /> : null}
                            </span>
                            <span className="truncate">{node.name}</span>
                            {node.mark ? (
                                <span className="ml-auto shrink-0 pl-3 text-[11.5px]" style={{ color: p.mute }}>
                                    {markWords[node.mark]}
                                </span>
                            ) : null}
                        </button>
                        {isDir && open && node.children ? <Tree nodes={node.children} depth={depth + 1} /> : null}
                    </div>
                );
            })}
        </>
    );
}

function ChecksPane() {
    return (
        <div className="min-h-0 flex-1 overflow-y-auto">
            {checks.map((check) => (
                <div key={check.name} className="flex h-9 items-center gap-3 px-2.5 text-[13px]">
                    <span className="-ml-0.5 flex w-4 shrink-0 justify-center">
                        {check.state === "passed" ? <Check size={15} strokeWidth={2} style={{ color: p.sage }} /> : null}
                        {check.state === "failed" ? <X size={15} strokeWidth={2} style={{ color: p.brick }} /> : null}
                        {check.state === "running" ? <StateMark state="working" /> : null}
                        {check.state === "skipped" ? <Minus size={15} strokeWidth={1.75} style={{ color: p.faint }} /> : null}
                    </span>
                    <span style={{ color: check.state === "skipped" ? p.mute : check.state === "failed" ? p.brick : p.text }}>{check.name}</span>
                    <span className="ml-auto text-[12px] tabular-nums" style={{ color: p.mute }}>
                        {check.state === "skipped" ? "Skipped" : check.state === "running" ? `Running, ${check.duration}` : check.duration}
                    </span>
                </div>
            ))}
        </div>
    );
}

function SearchPane() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <label className="flex h-9 shrink-0 items-center gap-2.5 rounded-[10px] border border-transparent px-3 focus-within:border-[color:var(--amber-line)]" style={{ background: p.well }}>
                <Search size={14} strokeWidth={1.75} style={{ color: p.mute }} />
                <input
                    ref={inputRef}
                    value={query}
                    onChange={(event) => setQuery(event.target.value)}
                    placeholder="Search in all files"
                    aria-label="Search in all files"
                    className="min-w-0 flex-1 bg-transparent text-[13px] outline-hidden placeholder:text-[var(--mute)]"
                    style={{ color: p.text, caretColor: p.amber }}
                />
            </label>
            <p className="shrink-0 px-2.5 pb-1 pt-3 text-[12px]" style={{ color: p.mute }}>
                {results.length ? `${resultCount} results in ${results.length} files` : query.trim().length < 2 ? "Type two letters or more." : "No results found."}
            </p>
            <div className={`min-h-0 flex-1 overflow-y-auto pb-6 ${fadeOut}`}>
                {results.map((file) => (
                    <section key={file.path} className="mt-2.5 first:mt-1">
                        <div className="flex h-7 items-baseline gap-2 px-2.5 text-[13px] leading-7">
                            <span className="shrink-0" style={{ color: p.text }}>
                                {baseName(file.path)}
                            </span>
                            <span className="min-w-0 flex-1 truncate text-[12px]" style={{ color: p.mute }}>
                                {dirName(file.path)}
                            </span>
                            <span className="shrink-0 text-[11.5px] tabular-nums" style={{ color: p.mute }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} title={`Open at line ${match.line}`} className={`flex h-7 w-full items-center gap-3 rounded-[8px] px-2.5 text-left hover:bg-[var(--hover)] ${ringIn}`}>
                                <span className="w-5 shrink-0 text-right text-[11.5px] tabular-nums" style={{ color: p.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-jetbrains text-[12.5px]" style={{ color: p.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-[var(--match)] text-[var(--text)]" />
                                </span>
                            </button>
                        ))}
                    </section>
                ))}
            </div>
        </div>
    );
}

function TermText({ line }: { line: TermLine }) {
    // A result line starts with a sign. The sign takes the color, the words stay calm.
    const parts = line.text.match(/^(\s*)(\S+)(.*)$/);
    if ((line.kind === "ok" || line.kind === "head") && parts) {
        return (
            <>
                {parts[1]}
                <span style={{ color: line.kind === "ok" ? p.sage : p.faint }}>{parts[2]}</span>
                <span style={{ color: line.kind === "head" ? p.text : p.soft }}>{parts[3]}</span>
            </>
        );
    }
    return <>{line.text}</>;
}

function TerminalTabs() {
    const { terminalId, setTerminalId } = useIde();
    return (
        <div className="flex min-w-0 items-center" role="tablist" aria-label="Terminals">
            {terminals.map((item) => (
                <TextTab
                    key={item.id}
                    active={item.id === terminalId}
                    onClick={() => setTerminalId(item.id)}
                    trail={
                        <span className="text-[12px]" style={{ color: p.mute }}>
                            {hosts[item.host].name}
                        </span>
                    }
                >
                    {item.title}
                </TextTab>
            ))}
        </div>
    );
}

function TerminalBody() {
    const { terminalId } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const scrollRef = useRef<HTMLDivElement>(null);
    // A terminal shows its last line, where the prompt is.
    useEffect(() => {
        const element = scrollRef.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [terminal.id]);
    const lineColor: Record<TermLine["kind"], string> = { prompt: p.text, out: p.soft, ok: p.soft, err: p.brick, dim: p.mute, head: p.text };
    const prompt = (
        <>
            <span style={{ color: p.mute }}>{terminalCwd}</span>
            <span style={{ color: p.amber }}> {"❯"} </span>
        </>
    );
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto px-4 pb-3.5 pt-3 font-jetbrains text-[12.5px] leading-5 [font-variant-ligatures:none] [mask-image:linear-gradient(to_bottom,transparent,black_12px)]">
            {terminal.lines.map((line, index) =>
                line.kind === "prompt" ? (
                    <div key={index} className="mt-2 whitespace-pre-wrap break-all first:mt-0">
                        {prompt}
                        <span style={{ color: lineColor.prompt }}>{line.text}</span>
                    </div>
                ) : (
                    <div key={index} className="min-h-5 whitespace-pre-wrap break-all" style={{ color: lineColor[line.kind] }}>
                        <TermText line={line} />
                    </div>
                ),
            )}
            <div className="mt-2">
                {prompt}
                <span className="ide-caret inline-block h-[15px] w-[7px] translate-y-[3px] rounded-[1px]" style={{ background: p.amber }} />
            </div>
        </div>
    );
}

function ToolsColumn({ width, setWidth, max, toolsOpen, terminalOpen, terminalHeight, setTerminalHeight, terminalMax, toggles }: { width: number; setWidth: (value: number) => void; max: number; toolsOpen: boolean; terminalOpen: boolean; terminalHeight: number; setTerminalHeight: (value: number) => void; terminalMax: number; toggles: React.ReactNode }) {
    const { sideTab, setSideTab, openSearch } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    const tabs: { id: SideTab; label: string; count?: string }[] = [
        { id: "changes", label: "Changes", count: String(changes.length) },
        { id: "files", label: "Files" },
        { id: "checks", label: "Checks", count: `${passed}/${checks.length}` },
        { id: "search", label: "Search" },
    ];
    return (
        <motion.aside initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="relative flex shrink-0 flex-col pb-2 pl-3 pr-2" style={{ width }} aria-label="Workspace tools">
            <div className="flex h-14 shrink-0 items-center pr-1">
                {toolsOpen ? (
                    <div className="-ml-0.5 flex min-w-0 items-center" role="tablist" aria-label="Tools">
                        {tabs.map((tab) => (
                            <TextTab
                                key={tab.id}
                                active={tab.id === sideTab}
                                shot={tab.id}
                                onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))}
                                trail={
                                    tab.count ? (
                                        <span className="text-[12px] tabular-nums" style={{ color: p.mute }}>
                                            {tab.count}
                                        </span>
                                    ) : null
                                }
                            >
                                {tab.label}
                            </TextTab>
                        ))}
                    </div>
                ) : (
                    <TerminalTabs />
                )}
                <span className="ml-auto flex shrink-0 items-center gap-0.5">{toggles}</span>
            </div>
            {toolsOpen ? (
                <div className="flex min-h-0 flex-1 flex-col">
                    {sideTab === "changes" ? <ChangesPane /> : null}
                    {sideTab === "files" ? (
                        <div className={`min-h-0 flex-1 overflow-y-auto pb-6 ${fadeOut}`}>
                            <Tree nodes={fileTree} depth={0} />
                        </div>
                    ) : null}
                    {sideTab === "checks" ? <ChecksPane /> : null}
                    {sideTab === "search" ? <SearchPane /> : null}
                </div>
            ) : null}
            {terminalOpen ? (
                <section className={`relative flex flex-col overflow-visible rounded-[12px] ${toolsOpen ? "mt-2 shrink-0" : "min-h-0 flex-1 pt-3.5"}`} style={{ height: toolsOpen ? terminalHeight : undefined, background: p.well }} aria-label="Terminal">
                    {toolsOpen ? (
                        <div className="flex h-9 shrink-0 items-end px-1.5">
                            <TerminalTabs />
                        </div>
                    ) : null}
                    <TerminalBody />
                    {toolsOpen ? <Sash axis="y" value={terminalHeight} set={setTerminalHeight} min={sizes.terminal.min} max={terminalMax} invert className="-top-[7px]" color="rgba(232,168,87,0.6)" /> : null}
                </section>
            ) : null}
            <Sash axis="x" value={width} set={setWidth} min={sizes.tools.min} max={max} invert className="left-[2px]" color="rgba(232,168,87,0.6)" />
        </motion.aside>
    );
}

// The window --------------------------------------------------------------------------------

export default function Ember() {
    const { center, activeFile } = useIde();
    const { sidebarOpen, setSidebarOpen, toolsOpen, setToolsOpen, terminalOpen, setTerminalOpen } = usePanels();
    const [sidebarStored, setSidebarWidth] = useStored("v06.sidebar", sizes.sidebar.initial);
    const [toolsStored, setToolsWidth] = useStored("v06.tools", sizes.tools.initial);
    const [terminalStored, setTerminalHeight] = useStored("v06.terminal", sizes.terminal.initial);
    const size = useWindowSize();

    // The page keeps at least 500 pixels, whatever the panels were dragged to.
    const sidebarWidth = Math.min(sidebarStored, sizes.sidebar.max);
    const toolsMax = Math.max(sizes.tools.min, Math.min(sizes.tools.max, size.width - (sidebarOpen ? sidebarWidth : 0) - 500));
    const toolsWidth = Math.min(toolsStored, toolsMax);
    const terminalMax = Math.max(sizes.terminal.min, Math.min(sizes.terminal.max, size.height - 300));
    const terminalHeight = Math.min(terminalStored, terminalMax);

    const columnOpen = toolsOpen || terminalOpen;
    const file = center === "code" ? activeFile : null;

    const toggles = (
        <>
            <IconButton label={terminalOpen ? "Hide the terminal (Cmd-J)" : "Show the terminal (Cmd-J)"} pressed={terminalOpen} onClick={() => setTerminalOpen(!terminalOpen)}>
                <SquareTerminal size={16} strokeWidth={1.6} />
            </IconButton>
            <IconButton label={toolsOpen ? "Hide the tools (Cmd-Alt-B)" : "Show the tools (Cmd-Alt-B)"} pressed={toolsOpen} onClick={() => setToolsOpen(!toolsOpen)}>
                <PanelRight size={16} strokeWidth={1.6} />
            </IconButton>
        </>
    );

    return (
        <MotionConfig reducedMotion="user" transition={{ duration: 0.16, ease: [0.2, 0, 0, 1] }}>
            <div className="relative flex h-[100dvh] min-w-[1180px] overflow-hidden font-dm-sans text-[13px] leading-[1.4]" style={{ ...vars, background: p.desk, color: p.text }}>
                <TrafficLights />
                <IconButton label={sidebarOpen ? "Hide the workspaces (Cmd-B)" : "Show the workspaces (Cmd-B)"} pressed={sidebarOpen} onClick={() => setSidebarOpen(!sidebarOpen)} className="absolute left-[82px] top-[14px] z-40">
                    <PanelLeft size={16} strokeWidth={1.6} />
                </IconButton>
                {sidebarOpen ? <Sidebar width={sidebarWidth} setWidth={setSidebarWidth} max={sizes.sidebar.max} /> : null}
                <main className="relative my-2 flex min-w-0 flex-1 flex-col overflow-hidden rounded-[14px]" style={{ background: p.page, boxShadow: shadow.page, marginLeft: sidebarOpen ? 0 : 8, marginRight: columnOpen ? 0 : 8 }}>
                    <PageHeader lead={!sidebarOpen} trail={columnOpen ? null : toggles} />
                    {file ? (
                        <EditorView path={file} />
                    ) : (
                        <>
                            <ChatPage />
                            <Composer />
                        </>
                    )}
                </main>
                <AnimatePresence initial={false}>
                    {columnOpen ? (
                        <ToolsColumn
                            key="tools"
                            width={toolsWidth}
                            setWidth={setToolsWidth}
                            max={toolsMax}
                            toolsOpen={toolsOpen}
                            terminalOpen={terminalOpen}
                            terminalHeight={terminalHeight}
                            setTerminalHeight={setTerminalHeight}
                            terminalMax={terminalMax}
                            toggles={toggles}
                        />
                    ) : null}
                </AnimatePresence>
            </div>
        </MotionConfig>
    );
}
