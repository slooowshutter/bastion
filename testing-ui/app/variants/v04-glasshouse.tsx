"use client";

import { Fragment, useEffect, useRef, useState } from "react";
import { AnimatePresence, MotionConfig, motion, useReducedMotion } from "framer-motion";
import { ArrowLeft, ArrowUp, Braces, Check, ChevronDown, ChevronRight, FileCode2, FileText, FlaskConical, GitBranch, GitPullRequestArrow, MessageCircle, Mic, Minus, PanelLeft, PanelRight, Paperclip, Plus, Search, Sprout, X } from "lucide-react";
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
    type TermLine,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import type { Syntax } from "../shared/highlight";
import { useIde, type SideTab } from "../shared/ide-state";
import { Sash, usePanels, useStored } from "../shared/kit";
import { CodeLine, CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeChrome } from "../shared/parts";

// Glasshouse: a Victorian glasshouse at dusk. Everything lives in deep, calm greens.
// Brass is the one memorable thing: it marks the moment an agent waits for you (the edge of the
// approval card, its Allow button, the send button once you have written something).
// Mint is for small living signs: an agent at work, the thing you have selected.
// Leaf and terracotta belong to diffs and failures and appear nowhere else.

const p = {
    base: "#0E1A16", // the window: the night outside the glass
    surface: "#13231D", // the chat sheet
    raised: "#1A2E26", // the composer, your messages, a selected row
    float: "#1F362D", // menus
    line: "rgba(190,230,210,0.08)",
    text: "#E6F0EA",
    soft: "#A3B8AD",
    mute: "#7F978B",
    faint: "#5C7267", // line numbers and bullets only
    mint: "#9EE6C2",
    brass: "#D9B36C",
    leaf: "#6FCF97",
    terracotta: "#E88C7D",
};

// Tones that are made from the palette.
const tone = {
    panel: "rgba(19,35,29,0.62)", // the tool cards sit a step behind the chat sheet
    hover: "rgba(190,230,210,0.055)",
    well: "rgba(8,17,14,0.55)",
    added: "rgba(111,207,151,0.085)",
    removed: "rgba(232,140,125,0.095)",
    brassFace: "linear-gradient(180deg, #EBCF93 0%, #D9B36C 46%, #C29A52 100%)",
    brassEdge: "linear-gradient(135deg, #F1DCA9 0%, #D9B36C 20%, #86692F 50%, #CDA65E 78%, #6E5524 100%)",
    brassInk: "#1C1606",
    shadow: "0 24px 48px -28px rgba(2,9,6,0.9)",
};

// Hover, focus and the colors that shared parts take as class names go through CSS variables.
const cssVars = {
    "--gh-hover": tone.hover,
    "--gh-raised": p.raised,
    "--gh-text": p.text,
    "--gh-soft": p.soft,
    "--gh-mute": p.mute,
    "--gh-faint": p.faint,
    "--gh-mint": p.mint,
    "--gh-focus": "rgba(158,230,194,0.75)",
    "--gh-link": "rgba(158,230,194,0.42)",
    "--gh-code": "rgba(190,230,210,0.08)",
    "--gh-match": "rgba(158,230,194,0.16)",
    "--sb-thumb": "rgba(190,230,210,0.13)",
    "--selection": "rgba(158,230,194,0.26)",
} as React.CSSProperties;

const syntax: Syntax = "everforest-dark";

const codeChrome: CodeChrome = {
    gutter: p.faint,
    gutterActive: p.soft,
    activeLine: "rgba(190,230,210,0.045)",
    indentGuide: "rgba(190,230,210,0.055)",
    flash: "rgba(158,230,194,0.2)",
    link: p.mint,
    hoverBg: p.float,
    hoverBorder: "rgba(190,230,210,0.14)",
    hoverFg: p.text,
};

const sizes = {
    sidebar: { initial: 280, min: 240, max: 360 },
    tools: { initial: 448, min: 360, max: 680 },
    terminal: { initial: 252, min: 132, max: 560 },
};

const terminalBar = 44;
// A list or a block of code that runs under an edge fades there, so the edge needs no line.
const fadeBottom = "linear-gradient(to bottom, #000 calc(100% - 28px), transparent)";
const fadeRight = "linear-gradient(to right, #000 calc(100% - 44px), transparent)";
const fadeTop = "linear-gradient(to bottom, transparent, #000 12px)";
const ring = "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[color:var(--gh-focus)]";
const quietHover = "transition-colors duration-150 hover:bg-[var(--gh-hover)]";
const ease = [0.2, 0, 0, 1] as const;

// Small parts -------------------------------------------------------------------------------

/** The state of an agent, as one small round mark. Idle draws nothing: silence is the calm state. */
function Mark({ state }: { state: AgentState }) {
    if (state === "idle") return null;
    const label = agentStateLabels[state];
    if (state === "working") {
        return <span role="img" aria-label={label} title={label} className="ide-pulse block size-[9px] shrink-0 rounded-full border-[1.5px]" style={{ borderColor: p.mint }} />;
    }
    if (state === "needs-you") {
        return <span role="img" aria-label={label} title={label} className="block size-2 shrink-0 rounded-full" style={{ background: p.brass, boxShadow: "0 0 0 3px rgba(217,179,108,0.16)" }} />;
    }
    return <span role="img" aria-label={label} title={label} className="block size-[6px] shrink-0 rounded-full" style={{ background: state === "error" ? p.terracotta : p.text }} />;
}

/** Once you have answered the approval, nothing waits for you any more, so the brass mark goes away. */
function useSettled() {
    const { approval } = useIde();
    return (state: AgentState): AgentState => (state === "needs-you" && approval !== "pending" ? "idle" : state);
}

/** Line counts. Quiet in lists; leaf and terracotta only where the diff is the subject. */
function Counts({ added, removed, colored = false, className = "" }: { added: number | string; removed: number | string; colored?: boolean; className?: string }) {
    return (
        <span className={`shrink-0 whitespace-nowrap tabular-nums ${className}`} style={{ color: p.mute }}>
            <span style={{ color: colored ? p.leaf : undefined }}>+{added}</span>
            <span className="ml-1.5" style={{ color: colored ? p.terracotta : undefined }}>
                {"−"}
                {removed}
            </span>
        </span>
    );
}

function IconButton({ label, onClick, children, disabled = false, pressed, size = 32 }: { label: string; onClick?: () => void; children: React.ReactNode; disabled?: boolean; pressed?: boolean; size?: number }) {
    return (
        <button
            type="button"
            onClick={onClick}
            disabled={disabled}
            aria-label={label}
            aria-pressed={pressed}
            title={label}
            className={`flex shrink-0 items-center justify-center rounded-[8px] text-[color:var(--gh-mute)] hover:text-[color:var(--gh-text)] disabled:opacity-35 disabled:hover:bg-transparent disabled:hover:text-[color:var(--gh-mute)] ${quietHover} ${ring}`}
            style={{ width: size, height: size }}
        >
            {children}
        </button>
    );
}

function FileGlyph({ path, size = 15 }: { path: string; size?: number }) {
    const name = baseName(path).toLowerCase();
    const Icon = name.endsWith(".json") ? Braces : name.endsWith(".md") ? FileText : name.includes(".test.") ? FlaskConical : FileCode2;
    return <Icon size={size} strokeWidth={1.5} className="shrink-0" style={{ color: p.mute }} aria-hidden />;
}

function TrafficLights() {
    return (
        <span className="flex shrink-0 items-center gap-2" aria-hidden>
            {["#ff5f57", "#febc2e", "#28c840"].map((color) => (
                <span key={color} className="size-3 rounded-full" style={{ background: color, boxShadow: "inset 0 0 0 0.5px rgba(0,0,0,0.18)" }} />
            ))}
        </span>
    );
}

// Left: workspaces --------------------------------------------------------------------------

function Sidebar({ width }: { width: number }) {
    const { workspace, selectWorkspace } = useIde();
    const settled = useSettled();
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
        <aside className="flex h-full shrink-0 flex-col" style={{ width }} aria-label="Workspaces">
            <div className="flex h-[52px] shrink-0 items-center justify-end pr-1.5">
                <IconButton label="New workspace">
                    <Plus size={17} strokeWidth={1.5} />
                </IconButton>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-1 pb-3">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !folded.has(group.id);
                    return (
                        <section key={group.id} className="mt-4 first:mt-1">
                            <button type="button" onClick={() => fold(group.id)} aria-expanded={open} className={`group flex h-8 w-full items-center gap-2 rounded-[8px] px-2.5 text-left ${ring}`}>
                                <span className="font-fraunces text-[15px] font-light italic transition-colors duration-150 group-hover:text-[color:var(--gh-text)]" style={{ color: p.soft }}>
                                    {group.label}
                                </span>
                                <span className="text-[12px] tabular-nums" style={{ color: p.mute }}>
                                    {rows.length}
                                </span>
                                <ChevronRight size={14} strokeWidth={1.5} className={`ml-auto transition-[transform,opacity] duration-150 group-hover:opacity-100 ${open ? "rotate-90 opacity-0" : "opacity-70"}`} style={{ color: p.mute }} aria-hidden />
                            </button>
                            {open
                                ? rows.map((row) => {
                                      const selected = row.id === workspace.id;
                                      const state = settled(row.agent);
                                      const speaks = state === "needs-you" || state === "error" || state === "unread";
                                      return (
                                          <button
                                              key={row.id}
                                              type="button"
                                              onClick={() => selectWorkspace(row.id)}
                                              aria-current={selected}
                                              className={`mt-0.5 flex w-full gap-2.5 rounded-[10px] px-2.5 py-2 text-left ${selected ? "" : quietHover} ${ring}`}
                                              style={{ background: selected ? p.raised : undefined, boxShadow: selected ? `inset 0 0 0 1px ${p.line}` : undefined }}
                                          >
                                              <span className="flex h-5 w-3 shrink-0 items-center justify-center">
                                                  <Mark state={state} />
                                              </span>
                                              <span className="min-w-0 flex-1">
                                                  <span className="flex items-baseline gap-2.5">
                                                      <span className="truncate text-[14px] leading-5" style={{ color: selected || speaks ? p.text : p.soft, fontWeight: selected ? 500 : 400 }}>
                                                          {row.title}
                                                      </span>
                                                      <Counts added={compact(row.added)} removed={compact(row.removed)} className="ml-auto text-[12px]" />
                                                  </span>
                                                  <span className="mt-0.5 flex items-baseline gap-2.5">
                                                      <span className={`text-[12.5px] leading-[18px] ${state === "needs-you" ? "line-clamp-2" : "truncate"}`} style={{ color: speaks ? p.soft : p.mute }}>
                                                          {row.preview}
                                                      </span>
                                                      {row.host !== "home" ? (
                                                          <span className="ml-auto shrink-0 text-[12px]" style={{ color: p.mute }} title={`Runs on ${hosts[row.host].name}`}>
                                                              {hosts[row.host].name}
                                                          </span>
                                                      ) : null}
                                                  </span>
                                              </span>
                                          </button>
                                      );
                                  })
                                : null}
                        </section>
                    );
                })}
            </div>
            <div className="flex h-12 shrink-0 items-center gap-2.5 pl-3.5 pr-3" title={`${org.account}, ${org.usage}% of the 5-hour window used`}>
                <UsageRing initial={org.initial} usage={org.usage} />
                <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: p.soft }}>
                    {org.name}
                </span>
                <span className="text-[12px] tabular-nums" style={{ color: p.mute }}>
                    {org.usage}% used
                </span>
            </div>
        </aside>
    );
}

/** The organization's initial inside a thin ring that fills with the usage of the account. */
function UsageRing({ initial, usage }: { initial: string; usage: number }) {
    const radius = 11;
    const length = 2 * Math.PI * radius;
    return (
        <span className="relative flex size-[26px] shrink-0 items-center justify-center text-[11.5px] font-medium" style={{ color: p.soft }}>
            <svg viewBox="0 0 26 26" className="absolute inset-0 -rotate-90" aria-hidden>
                <circle cx="13" cy="13" r={radius} fill="none" stroke="rgba(190,230,210,0.12)" strokeWidth="1.5" />
                <circle cx="13" cy="13" r={radius} fill="none" stroke={p.mint} strokeWidth="1.5" strokeLinecap="round" strokeDasharray={`${(length * usage) / 100} ${length}`} />
            </svg>
            {initial}
        </span>
    );
}

// Center: the chat ---------------------------------------------------------------------------

const proseCode = "rounded-[5px] bg-[var(--gh-code)] px-[5px] py-[1.5px] font-plex-mono text-[0.85em]";

function Prose({ text }: { text: string }) {
    return (
        <RichText
            text={text}
            className="text-[15.5px] leading-[1.7] [&>p+p]:mt-3 [&>ul]:mt-2.5"
            codeClassName={proseCode}
            linkClassName={`rounded-[3px] font-plex-mono text-[0.85em] underline decoration-[color:var(--gh-link)] decoration-1 underline-offset-[5px] transition-colors duration-150 hover:text-[color:var(--gh-mint)] hover:decoration-[color:var(--gh-mint)] ${ring}`}
            boldClassName="font-semibold"
            bulletClassName="text-[color:var(--gh-faint)]"
            listClassName="space-y-2"
        />
    );
}

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-[30px] items-center gap-3 text-[13.5px]">
            <span className="w-[62px] shrink-0" style={{ color: p.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className={`flex min-w-0 items-center gap-1.5 rounded-[4px] text-[color:var(--gh-soft)] transition-colors duration-150 hover:text-[color:var(--gh-text)] ${ring}`}>
                    <FileGlyph path={call.path} size={14} />
                    <span className="truncate">{baseName(call.path)}</span>
                </button>
            ) : (
                <span className="truncate font-plex-mono text-[12.5px]" style={{ color: p.soft }}>
                    {call.kind === "search" ? call.query : call.kind === "app" ? call.target : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: p.mute }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} /> : null}
                {call.kind === "bash" ? <span style={{ color: call.ok ? undefined : p.terracotta }}>{`${call.result}, ${call.seconds}s`}</span> : null}
            </span>
        </div>
    );
}

function ToolGroup({ block, id }: { block: Extract<ChatBlock, { type: "tools" }>; id: string }) {
    const { openTools, toggleTools } = useIde();
    const open = openTools.has(id);
    const only = block.calls.length === 1 ? block.calls[0] : null;
    return (
        <div>
            <button
                type="button"
                onClick={() => toggleTools(id)}
                aria-expanded={open}
                className={`-ml-2 flex h-8 items-center gap-1.5 rounded-[8px] pl-1.5 pr-3 text-[14px] text-[color:var(--gh-soft)] hover:text-[color:var(--gh-text)] ${quietHover} ${ring}`}
            >
                <ChevronRight size={15} strokeWidth={1.5} className={`transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ color: p.mute }} aria-hidden />
                {block.summary}
                {only && only.kind === "bash" ? (
                    <span className="ml-2 flex items-center gap-1.5 text-[13px]" style={{ color: only.ok ? p.mute : p.terracotta }}>
                        {only.ok ? <Check size={14} strokeWidth={1.75} style={{ color: p.leaf }} aria-hidden /> : <X size={14} strokeWidth={1.75} aria-hidden />}
                        {only.result}
                    </span>
                ) : null}
            </button>
            <AnimatePresence initial={false}>
                {open ? (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} className="overflow-hidden">
                        {/* The stem: one thin line that ties the calls to their group. */}
                        <div className="mb-1 ml-[5px] mt-1 border-l pl-[18px]" style={{ borderColor: "rgba(158,230,194,0.2)" }}>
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

/** The one place where brass lives: an agent waits for your answer. */
function Approval({ block }: { block: Extract<ChatBlock, { type: "approval" }> }) {
    const { approval, answerApproval } = useIde();
    const pending = approval === "pending";
    const host = hosts[block.host];
    const frame: React.CSSProperties = pending
        ? { border: "1px solid transparent", background: `linear-gradient(${p.raised}, ${p.raised}) padding-box, ${tone.brassEdge} border-box`, boxShadow: "0 18px 40px -32px rgba(217,179,108,0.34)" }
        : { border: `1px solid ${p.line}`, background: "rgba(26,46,38,0.55)" };
    return (
        <div className="-mx-4 rounded-[14px] p-4 transition-shadow duration-200" style={frame}>
            <h3 className="font-fraunces text-[18px] font-light leading-6" style={{ color: p.text }}>
                {block.title} on {host.name}
            </h3>
            <div className="mt-3 overflow-x-auto whitespace-pre rounded-[8px] px-3.5 py-2.5 font-plex-mono text-[13px] leading-5" style={{ background: p.base, color: p.text }}>
                <span className="select-none" style={{ color: p.mute }}>
                    {"$ "}
                </span>
                {block.command}
            </div>
            {pending ? (
                <div className="mt-4 flex items-center gap-2">
                    <button
                        type="button"
                        onClick={() => answerApproval("allowed")}
                        className={`h-9 rounded-[9px] px-5 text-[14px] font-semibold transition-[filter] duration-150 hover:brightness-110 active:brightness-95 ${ring}`}
                        style={{ background: tone.brassFace, color: tone.brassInk, boxShadow: "inset 0 1px 0 rgba(255,246,220,0.6), inset 0 -1px 0 rgba(88,62,18,0.4), 0 8px 18px -10px rgba(217,179,108,0.7)" }}
                    >
                        Allow
                    </button>
                    <button
                        type="button"
                        onClick={() => answerApproval("always")}
                        className={`h-9 rounded-[9px] px-4 text-[14px] transition-colors duration-150 hover:bg-[rgba(190,230,210,0.13)] ${ring}`}
                        style={{ background: "rgba(190,230,210,0.075)", color: p.text }}
                    >
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className={`h-9 rounded-[9px] px-3.5 text-[14px] text-[color:var(--gh-soft)] hover:text-[color:var(--gh-text)] ${quietHover} ${ring}`}>
                        Deny
                    </button>
                </div>
            ) : (
                <div className="mt-3.5 flex items-center gap-2 text-[14px]" style={{ color: p.soft }}>
                    {approval === "denied" ? <X size={16} strokeWidth={1.75} style={{ color: p.terracotta }} aria-hidden /> : <Check size={16} strokeWidth={1.75} style={{ color: p.mint }} aria-hidden />}
                    {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                </div>
            )}
        </div>
    );
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    if (block.type === "text") return <Prose text={block.text} />;
    if (block.type === "tools") return <ToolGroup block={block} id={id} />;
    if (block.type === "approval") return <Approval block={block} />;
    // The thought is the agent's inner voice, so it gets the serif, in italics.
    return (
        <p className="text-[15.5px] leading-[1.65]">
            <span className="mr-2.5 text-[13px]" style={{ color: p.mute }}>
                Thought for {block.seconds}s
            </span>
            <span className="font-fraunces font-light italic" style={{ color: p.soft }}>
                {block.text}
            </span>
        </p>
    );
}

function ChatView() {
    const { chat, workspace } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    const empty = chat.messages.length === 0;
    return (
        <div
            ref={scrollRef}
            className="min-h-0 flex-1 overflow-y-auto [scrollbar-gutter:stable_both-edges]"
            // The chat fades under the tabs and the composer, so no line has to be drawn there.
            style={{ maskImage: "linear-gradient(to bottom, transparent 0, #000 20px, #000 calc(100% - 20px), transparent 100%)" }}
        >
            <div className={`mx-auto w-full max-w-[672px] px-6 ${empty ? "flex min-h-full flex-col justify-center pb-16" : "space-y-7 pb-8 pt-7"}`}>
                {empty ? (
                    <div className="px-4">
                        <Sprout size={26} strokeWidth={1.25} style={{ color: p.mint }} aria-hidden />
                        <h2 className="mt-5 font-fraunces text-[30px] font-light leading-[1.2] tracking-[-0.01em]" style={{ color: p.text }}>
                            What would you like to change?
                        </h2>
                        <p className="mt-3 text-[15.5px] leading-[1.7]" style={{ color: p.soft }}>
                            This chat works in {terminalCwd}, on {hosts[workspace.host].name}.
                        </p>
                    </div>
                ) : null}
                {chat.messages.map((message) =>
                    message.role === "user" ? (
                        <div key={message.id} className="flex flex-col items-end">
                            <div className="max-w-[84%] rounded-[16px] px-4 py-2.5" style={{ background: p.raised, color: p.text }}>
                                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} className="text-[15.5px] leading-[1.6]" codeClassName={proseCode} /> : null))}
                            </div>
                            <span className="mr-1 mt-1.5 text-[12px] tabular-nums" style={{ color: p.mute }}>
                                {message.time}
                            </span>
                        </div>
                    ) : (
                        <div key={message.id} className="px-4" style={{ color: p.text }}>
                            <div className="space-y-3.5">
                                {message.blocks.map((block, index) => (
                                    <Block key={index} block={block} id={`${message.id}-${index}`} />
                                ))}
                            </div>
                            <div className="mt-3.5 text-[12.5px] tabular-nums" style={{ color: p.mute }}>
                                {chat.model}, {message.time}
                                {message.seconds ? `, ${message.seconds}s` : ""}
                            </div>
                        </div>
                    ),
                )}
                {chat.state === "working" ? (
                    <div className="flex items-center gap-2.5 px-4 text-[14px]" style={{ color: p.soft }}>
                        <Mark state="working" />
                        Working
                    </div>
                ) : null}
            </div>
        </div>
    );
}

// The composer --------------------------------------------------------------------------------

function Menu({ open, className, label, children }: { open: boolean; className: string; label: string; children: React.ReactNode }) {
    return (
        <AnimatePresence>
            {open ? (
                <motion.div
                    role="menu"
                    aria-label={label}
                    initial={{ opacity: 0, y: 6 }}
                    animate={{ opacity: 1, y: 0 }}
                    exit={{ opacity: 0, y: 4 }}
                    transition={{ duration: 0.14, ease }}
                    className={`absolute bottom-[calc(100%+10px)] z-40 rounded-[12px] p-1 ${className}`}
                    style={{ background: p.float, boxShadow: `0 0 0 1px rgba(190,230,210,0.1), ${tone.shadow}, 0 8px 20px -8px rgba(2,9,6,0.7)` }}
                >
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
    return (
        <button type="button" role="menuitemradio" aria-checked={selected} onClick={onClick} className={`flex h-9 w-full items-center gap-3 rounded-[8px] pl-3 pr-2.5 text-left text-[14px] hover:bg-[rgba(190,230,210,0.07)] ${ring}`} style={{ color: p.text }}>
            <span className="flex min-w-0 flex-1 items-baseline gap-2.5">{children}</span>
            {selected ? <Check size={15} strokeWidth={1.75} className="shrink-0" style={{ color: p.mint }} aria-hidden /> : null}
        </button>
    );
}

function PickerButton({ open, onClick, children, shot }: { open: boolean; onClick: () => void; children: React.ReactNode; shot?: string }) {
    return (
        <button
            type="button"
            data-shot={shot}
            onClick={onClick}
            aria-haspopup="menu"
            aria-expanded={open}
            className={`flex h-8 items-center gap-1 rounded-[8px] pl-2.5 pr-1.5 text-[13.5px] hover:text-[color:var(--gh-text)] ${quietHover} ${ring}`}
            style={{ color: open ? p.text : p.soft, background: open ? tone.hover : undefined }}
        >
            {children}
            <ChevronDown size={14} strokeWidth={1.5} style={{ color: p.mute }} aria-hidden />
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
        <div className="mx-auto w-full max-w-[672px] shrink-0 px-6 pb-5">
            <div className="rounded-[16px] border transition-colors duration-150 focus-within:border-[rgba(158,230,194,0.3)]" style={{ borderColor: p.line, background: p.raised, boxShadow: tone.shadow }}>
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
                    aria-label="Message"
                    placeholder="Ask for a change, @ for files, / for skills"
                    className="block w-full resize-none bg-transparent px-4 pt-3.5 text-[15.5px] leading-[1.6] outline-none placeholder:text-[color:var(--gh-mute)]"
                    style={{ color: p.text }}
                />
                <div ref={ref} className="flex items-center gap-0.5 px-2 pb-2 pt-1">
                    <span className="relative">
                        <PickerButton shot="model" open={menu === "model"} onClick={() => setMenu(menu === "model" ? null : "model")}>
                            {model.name}
                        </PickerButton>
                        <Menu open={menu === "model"} className="left-0 w-[316px]" label="Model">
                            {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                                <div key={agent} className={index > 0 ? "mt-1.5" : ""}>
                                    <div className="px-3 pb-1 pt-2 text-[12px]" style={{ color: p.mute }}>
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
                        <PickerButton open={menu === "effort"} onClick={() => setMenu(menu === "effort" ? null : "effort")}>
                            {effort}
                        </PickerButton>
                        <Menu open={menu === "effort"} className="left-0 w-[188px]" label="Effort">
                            <div className="px-3 pb-1 pt-2 text-[12px]" style={{ color: p.mute }}>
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
                        <Paperclip size={16} strokeWidth={1.5} />
                    </IconButton>
                    <span className="ml-auto mr-1.5 truncate text-[12.5px]" style={{ color: p.mute }}>
                        Runs on {host.name}
                    </span>
                    <IconButton label="Dictate">
                        <Mic size={16} strokeWidth={1.5} />
                    </IconButton>
                    <button
                        type="button"
                        onClick={send}
                        disabled={!ready}
                        aria-label="Send"
                        title="Send (Enter)"
                        className={`ml-1 flex size-8 shrink-0 items-center justify-center rounded-full transition-[filter] duration-150 enabled:hover:brightness-110 ${ring}`}
                        style={ready ? { background: tone.brassFace, color: tone.brassInk, boxShadow: "inset 0 1px 0 rgba(255,246,220,0.6), 0 6px 14px -8px rgba(217,179,108,0.7)" } : { background: "rgba(190,230,210,0.07)", color: p.mute }}
                    >
                        <ArrowUp size={17} strokeWidth={2} />
                    </button>
                </div>
            </div>
        </div>
    );
}

// Center: a file -----------------------------------------------------------------------------

function Editor({ path }: { path: string }) {
    const { canGoBack, goBack, setCenter } = useIde();
    const folder = dirName(path);
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex h-11 shrink-0 items-center gap-1.5 pl-3 pr-5 text-[13px]">
                <button type="button" onClick={() => setCenter("chat")} className={`flex h-8 shrink-0 items-center gap-2 rounded-[8px] pl-2.5 pr-3 transition-colors duration-150 hover:bg-[rgba(190,230,210,0.12)] ${ring}`} style={{ background: "rgba(190,230,210,0.07)", color: p.text }}>
                    <MessageCircle size={15} strokeWidth={1.5} style={{ color: p.soft }} aria-hidden />
                    Back to chat
                </button>
                <IconButton label="Go back to the place you came from" onClick={goBack} disabled={!canGoBack}>
                    <ArrowLeft size={16} strokeWidth={1.5} />
                </IconButton>
                <span className="min-w-0 truncate" style={{ color: p.mute }}>
                    {folder ? `${folder}/` : ""}
                    <span style={{ color: p.soft }}>{baseName(path)}</span>
                </span>
                <span className="ml-auto shrink-0 pl-4 text-[12.5px]" style={{ color: p.mute }}>
                    Hold {"⌘"} and click a name to open its definition
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                <CodeView path={path} syntax={syntax} chrome={codeChrome} className="font-plex-mono text-[13px] leading-[22px]" gutterWidth={60} padTop={6} />
            </div>
        </div>
    );
}

/** One row for the chats (left) and the open files (right). The selected one is a soft raised pill. */
function Tabs() {
    const { chats, chat, selectChat, newChat, center, openFiles, activeFile, openFile, closeFile } = useIde();
    const settled = useSettled();
    const showingCode = center === "code" && activeFile !== null;
    const pill = "flex h-8 shrink-0 items-center rounded-[8px] text-[13.5px] transition-colors duration-150";
    return (
        <div className="flex h-10 shrink-0 items-center gap-1 px-3">
            <div className="flex min-w-0 items-center gap-1" role="tablist" aria-label="Chats">
                {chats.map((item) => {
                    const active = !showingCode && item.id === chat.id;
                    const state = settled(item.state);
                    return (
                        <button
                            key={item.id}
                            type="button"
                            role="tab"
                            aria-selected={active}
                            onClick={() => selectChat(item.id)}
                            className={`${pill} min-w-0 gap-2 px-3 ${active ? "" : "hover:bg-[var(--gh-hover)] hover:text-[color:var(--gh-text)]"} ${ring}`}
                            style={{ background: active ? p.raised : undefined, color: active ? p.text : p.mute }}
                        >
                            <Mark state={state} />
                            <span className="truncate">{item.title}</span>
                        </button>
                    );
                })}
                <IconButton label="New chat" onClick={newChat}>
                    <Plus size={16} strokeWidth={1.5} />
                </IconButton>
            </div>
            <div className="ml-auto flex min-w-0 items-center gap-1 overflow-x-auto pl-3 [scrollbar-width:none]" role="tablist" aria-label="Open files">
                {openFiles.map((path) => {
                    const active = showingCode && path === activeFile;
                    return (
                        <div key={path} className={`group/file ${pill} pr-1 ${active ? "" : "hover:bg-[var(--gh-hover)]"}`} style={{ background: active ? p.raised : undefined }}>
                            <button type="button" role="tab" aria-selected={active} onClick={() => openFile(path)} className={`flex h-full items-center gap-2 rounded-[8px] pl-2.5 pr-1 group-hover/file:text-[color:var(--gh-text)] ${ring}`} style={{ color: active ? p.text : p.mute }}>
                                <FileGlyph path={path} size={14} />
                                <span className="max-w-[180px] truncate">{baseName(path)}</span>
                            </button>
                            <button
                                type="button"
                                onClick={() => closeFile(path)}
                                aria-label={`Close ${baseName(path)}`}
                                className={`flex size-6 items-center justify-center rounded-[6px] text-[color:var(--gh-mute)] transition-opacity duration-150 hover:bg-[rgba(190,230,210,0.1)] hover:text-[color:var(--gh-text)] focus-visible:opacity-100 group-hover/file:opacity-100 ${active ? "" : "opacity-0"} ${ring}`}
                            >
                                <X size={14} strokeWidth={1.5} />
                            </button>
                        </div>
                    );
                })}
            </div>
        </div>
    );
}

// Right: changes, files, checks, search ------------------------------------------------------

function ChangesBody() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 px-1.5 pb-2.5">
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            aria-current={selected}
                            className={`flex h-9 w-full items-center gap-2 rounded-[8px] px-3 text-left ${selected ? "" : quietHover} ${ring}`}
                            style={{ background: selected ? p.raised : undefined }}
                        >
                            <FileGlyph path={item.path} />
                            <span className="shrink-0 text-[13.5px]" style={{ color: selected ? p.text : p.soft }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 truncate text-[12.5px]" style={{ color: p.mute }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} colored className="ml-auto pl-2 text-[12.5px]" />
                        </button>
                    );
                })}
            </div>
            <div className="min-h-0 flex-1 overflow-auto font-plex-mono text-[12.5px] leading-[21px]" style={{ maskImage: `${fadeBottom}, ${fadeRight}`, maskComposite: "intersect" }}>
                <div className="min-w-max pb-8">
                    {change.diff.map((line, index) => {
                        if (line.kind === "hunk") {
                            // Only the place the hunk is in, without the "@@" numbers: the line numbers are in the margin already.
                            const place = line.text.replace(/^@@.*?@@\s*/, "");
                            return (
                                <div key={index} className={`flex h-[30px] items-end whitespace-pre pb-1 pl-[18px] pr-4 text-[12px] ${index > 0 ? "mt-2" : ""}`} style={{ color: p.mute }}>
                                    {place || " "}
                                </div>
                            );
                        }
                        const add = line.kind === "add";
                        const del = line.kind === "del";
                        return (
                            <button
                                key={index}
                                type="button"
                                onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                title={line.newLine ? `Open at line ${line.newLine}` : undefined}
                                className="flex w-full whitespace-pre text-left transition-[filter] duration-100 hover:brightness-[1.35] focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-[color:var(--gh-focus)]"
                                style={{ background: add ? tone.added : del ? tone.removed : undefined }}
                            >
                                <span className="w-[46px] shrink-0 select-none pr-2.5 text-right tabular-nums" style={{ color: p.faint }}>
                                    {line.newLine ?? ""}
                                </span>
                                <span className="w-[18px] shrink-0 select-none" style={{ color: add ? p.leaf : del ? p.terracotta : p.faint }}>
                                    {add ? "+" : del ? "−" : " "}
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

/** A folder that holds nothing but one folder shares its row with it ("app/api/v1"), so the tree stays short. */
function folderChain(node: TreeNode): { last: TreeNode; names: string[] } {
    const names = [node.name];
    let last = node;
    while (last.kind === "dir" && last.children?.length === 1 && last.children[0].kind === "dir") {
        last = last.children[0];
        names.push(last.name);
    }
    return { last, names };
}

function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile, center } = useIde();
    return (
        <>
            {nodes.map((node) => {
                const dir = node.kind === "dir";
                const { last, names } = folderChain(node);
                const open = expanded.has(last.path);
                const active = center === "code" && node.path === activeFile;
                return (
                    <div key={node.path}>
                        <button
                            type="button"
                            onClick={() => (dir ? toggleFolder(last.path) : openFile(node.path))}
                            aria-expanded={dir ? open : undefined}
                            aria-current={active}
                            className={`flex h-[30px] w-full items-center gap-2 rounded-[8px] pr-3 text-left text-[13.5px] ${active ? "" : quietHover} ${ring}`}
                            style={{ paddingLeft: 12 + depth * 14, background: active ? p.raised : undefined, color: dir ? p.soft : p.text }}
                        >
                            {dir ? <ChevronRight size={15} strokeWidth={1.5} className={`shrink-0 transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ color: p.mute }} aria-hidden /> : <FileGlyph path={node.path} />}
                            <span className="truncate">
                                {names.map((name, index) => (
                                    <Fragment key={index}>
                                        {index > 0 ? (
                                            <span className="mx-[3px]" style={{ color: p.faint }}>
                                                /
                                            </span>
                                        ) : null}
                                        {name}
                                    </Fragment>
                                ))}
                            </span>
                            {node.mark ? <span role="img" aria-label="Changed" title="Changed" className="ml-auto size-[5px] shrink-0 rounded-full" style={{ background: p.leaf }} /> : null}
                        </button>
                        {dir && open && last.children ? <Tree nodes={last.children} depth={depth + 1} /> : null}
                    </div>
                );
            })}
        </>
    );
}

function ChecksBody() {
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-3">
            <h3 className="px-3 pb-3 pt-1 font-fraunces text-[21px] font-light leading-7" style={{ color: p.text }}>
                {passed} of {checks.length} passed
            </h3>
            {checks.map((check) => (
                <div key={check.name} className={`flex h-10 items-center gap-3 rounded-[8px] px-3 text-[14px] ${quietHover}`}>
                    <span className="flex w-4 shrink-0 justify-center">
                        {check.state === "passed" ? <Check size={16} strokeWidth={1.75} style={{ color: p.leaf }} aria-hidden /> : null}
                        {check.state === "running" ? <Mark state="working" /> : null}
                        {check.state === "failed" ? <X size={16} strokeWidth={1.75} style={{ color: p.terracotta }} aria-hidden /> : null}
                        {check.state === "skipped" ? <Minus size={16} strokeWidth={1.5} style={{ color: p.faint }} aria-hidden /> : null}
                    </span>
                    <span style={{ color: check.state === "skipped" ? p.mute : check.state === "failed" ? p.terracotta : p.text }}>{check.name}</span>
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
            <div className="shrink-0 px-[18px] pb-2 pt-0.5">
                <label className="flex h-10 items-center gap-2.5 rounded-[10px] border px-3 transition-colors duration-150 focus-within:border-[rgba(158,230,194,0.38)]" style={{ borderColor: p.line, background: tone.well }}>
                    <Search size={15} strokeWidth={1.5} style={{ color: p.mute }} aria-hidden />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        spellCheck={false}
                        className="min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[color:var(--gh-mute)]"
                        style={{ color: p.text }}
                    />
                </label>
                <p className="mt-3 text-[12.5px]" style={{ color: p.mute }}>
                    {results.length ? `${resultCount} results in ${results.length} files` : query.trim().length < 2 ? "Type two letters or more." : "No results found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-7" style={{ maskImage: fadeBottom }}>
                {results.map((file) => (
                    <div key={file.path} className="mt-2.5 first:mt-0">
                        <div className="flex h-8 items-center gap-2 px-3">
                            <FileGlyph path={file.path} />
                            <span className="shrink-0 text-[13.5px]" style={{ color: p.text }}>
                                {baseName(file.path)}
                            </span>
                            <span className="min-w-0 truncate text-[12.5px]" style={{ color: p.mute }}>
                                {dirName(file.path)}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className={`flex h-[30px] w-full items-center gap-3 rounded-[8px] pl-3 pr-3 text-left ${quietHover} ${ring}`}>
                                <span className="w-[15px] shrink-0 text-right text-[11.5px] tabular-nums" style={{ color: p.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-plex-mono text-[12.5px]" style={{ color: p.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-[var(--gh-match)] px-px text-[color:var(--gh-mint)]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

function ToolsCard() {
    const { sideTab, setSideTab, openSearch } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    const tabs: { id: SideTab; label: string; count?: string }[] = [
        { id: "changes", label: "Changes", count: String(changes.length) },
        { id: "files", label: "Files" },
        { id: "checks", label: "Checks", count: `${passed}/${checks.length}` },
        { id: "search", label: "Search" },
    ];
    return (
        <section className="flex min-h-0 flex-1 flex-col overflow-hidden rounded-[14px]" style={{ background: tone.panel }} aria-label="Workspace tools">
            <div className="flex h-[52px] shrink-0 items-center px-2" role="tablist" aria-label="Tools">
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
                            className={`relative flex h-9 items-baseline gap-1.5 rounded-[8px] px-2.5 pt-[7px] transition-colors duration-150 hover:text-[color:var(--gh-text)] ${ring}`}
                            style={{ color: active ? p.text : p.mute }}
                        >
                            <span className="font-fraunces text-[16.5px] font-light leading-5">{tab.label}</span>
                            {tab.count ? (
                                <span className="text-[12px] tabular-nums" style={{ color: p.mute }}>
                                    {tab.count}
                                </span>
                            ) : null}
                            {active ? <motion.span layoutId="v04-tool-tab" transition={{ duration: 0.18, ease }} className="absolute inset-x-2.5 bottom-[2px] h-[1.5px] rounded-full" style={{ background: p.mint }} /> : null}
                        </button>
                    );
                })}
            </div>
            {sideTab === "changes" ? <ChangesBody /> : null}
            {sideTab === "files" ? (
                <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-7" style={{ maskImage: fadeBottom }}>
                    <Tree nodes={fileTree} depth={0} />
                </div>
            ) : null}
            {sideTab === "checks" ? <ChecksBody /> : null}
            {sideTab === "search" ? <SearchBody /> : null}
        </section>
    );
}

// Right, below: the terminals ----------------------------------------------------------------

/** A test mark or a section arrow at the start of a line takes a color; the words stay quiet. */
function TermText({ line }: { line: TermLine }) {
    const parts = line.kind === "ok" || line.kind === "head" ? line.text.match(/^(\s*)(\S)(.*)$/) : null;
    if (!parts) return <>{line.text}</>;
    return (
        <>
            {parts[1]}
            <span style={{ color: line.kind === "ok" ? p.leaf : p.mute }}>{parts[2]}</span>
            {parts[3]}
        </>
    );
}

function TerminalCard({ open, setOpen, height }: { open: boolean; setOpen: (open: boolean) => void; height: number }) {
    const { terminalId, setTerminalId } = useIde();
    const reduced = useReducedMotion();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    // The fold glides; a drag on the edge must follow the pointer at once.
    const before = useRef(open);
    const toggled = before.current !== open;
    useEffect(() => {
        before.current = open;
    }, [open]);
    // A terminal shows its newest line and the caret, also while its edge is dragged.
    const linesRef = useRef<HTMLDivElement>(null);
    useEffect(() => {
        const element = linesRef.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [terminal.id, height, open]);
    const lineColor: Record<TermLine["kind"], string> = { prompt: p.text, out: p.soft, ok: p.soft, err: p.terracotta, dim: p.mute, head: p.text };
    const prompt = (
        <>
            <span style={{ color: p.mute }}>{terminalCwd}</span>
            <span style={{ color: p.mint }}> {"❯"} </span>
        </>
    );
    return (
        <motion.section
            initial={false}
            animate={{ height: open ? height : terminalBar }}
            transition={{ duration: toggled && !reduced ? 0.18 : 0, ease }}
            className="flex shrink-0 flex-col overflow-hidden rounded-[14px]"
            style={{ background: tone.panel }}
            aria-label="Terminal"
        >
            <div className="flex shrink-0 items-center gap-1 pl-[18px] pr-1.5" style={{ height: terminalBar }}>
                <h3 className="mr-2.5 font-fraunces text-[16.5px] font-light leading-5" style={{ color: p.text }}>
                    Terminal
                </h3>
                <div className="flex min-w-0 items-center gap-1" role="tablist" aria-label="Terminals">
                    {terminals.map((item) => {
                        const active = item.id === terminal.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                role="tab"
                                aria-selected={active}
                                onClick={() => {
                                    setTerminalId(item.id);
                                    if (!open) setOpen(true);
                                }}
                                className={`flex h-7 shrink-0 items-baseline gap-1.5 rounded-[7px] px-2.5 pt-[5px] text-[13px] transition-colors duration-150 ${active ? "" : "hover:bg-[var(--gh-hover)]"} ${ring}`}
                                style={{ background: active ? p.raised : undefined, color: active ? p.text : p.soft }}
                            >
                                {item.title}
                                <span className="text-[12px]" style={{ color: p.mute }}>
                                    {hosts[item.host].name}
                                </span>
                            </button>
                        );
                    })}
                </div>
                <span className="ml-auto">
                    <IconButton label={open ? "Fold the terminal (Cmd-J)" : "Open the terminal (Cmd-J)"} onClick={() => setOpen(!open)} pressed={open}>
                        <ChevronDown size={16} strokeWidth={1.5} className={`transition-transform duration-150 ${open ? "" : "rotate-180"}`} />
                    </IconButton>
                </span>
            </div>
            <div ref={linesRef} className="min-h-0 flex-1 overflow-y-auto px-[18px] pb-4 pt-3 text-[12.5px] leading-5" style={{ fontFamily: "var(--nf-plex-mono), Menlo, monospace", maskImage: fadeTop }} aria-hidden={!open}>
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className="mt-2 whitespace-pre-wrap break-words first:mt-0">
                            {prompt}
                            <span style={{ color: lineColor.prompt }}>{line.text}</span>
                        </div>
                    ) : (
                        <div key={index} className="min-h-5 whitespace-pre-wrap break-words" style={{ color: lineColor[line.kind] }}>
                            <TermText line={line} />
                        </div>
                    ),
                )}
                <div className="mt-2">
                    {prompt}
                    <span className="ide-caret inline-block h-[15px] w-[7.5px] translate-y-[3px] rounded-[1.5px]" style={{ background: p.mint }} />
                </div>
            </div>
        </motion.section>
    );
}

// The window ---------------------------------------------------------------------------------

function useWindowSize(): { width: number; height: number } {
    const [size, setSize] = useState(() => ({ width: window.innerWidth, height: window.innerHeight }));
    useEffect(() => {
        const onResize = () => setSize({ width: window.innerWidth, height: window.innerHeight });
        window.addEventListener("resize", onResize);
        return () => window.removeEventListener("resize", onResize);
    }, []);
    return size;
}

export default function Glasshouse() {
    const { workspace, center, activeFile } = useIde();
    const { sidebarOpen, setSidebarOpen, toolsOpen, setToolsOpen, terminalOpen, setTerminalOpen } = usePanels();
    const [storedSidebar, setSidebarWidth] = useStored("v04.sidebar", sizes.sidebar.initial);
    const [storedTools, setToolsWidth] = useStored("v04.tools", sizes.tools.initial);
    const [storedTerminal, setTerminalHeight] = useStored("v04.terminal", sizes.terminal.initial);
    const reduced = useReducedMotion();
    const win = useWindowSize();
    const file = center === "code" ? activeFile : null;

    // A stored size never squeezes the chat: the panels give way when the window is small.
    const sidebarWidth = Math.min(sizes.sidebar.max, Math.max(sizes.sidebar.min, storedSidebar));
    const toolsRoom = Math.max(win.width, 1180) - 16 - (sidebarOpen ? sidebarWidth + 8 : 0) - 8 - 430;
    const toolsMax = Math.max(sizes.tools.min, Math.min(sizes.tools.max, toolsRoom));
    const toolsWidth = Math.min(toolsMax, Math.max(sizes.tools.min, storedTools));
    const terminalMax = Math.max(sizes.terminal.min, Math.min(sizes.terminal.max, win.height - 16 - 8 - 240));
    const terminalHeight = Math.min(terminalMax, Math.max(sizes.terminal.min, storedTerminal));

    const fold = { duration: reduced ? 0 : 0.18, ease };
    const sashColor = "rgba(158,230,194,0.5)";

    return (
        <MotionConfig reducedMotion="user" transition={{ duration: 0.16, ease }}>
            <div
                className="relative flex h-[100dvh] min-w-[1180px] overflow-hidden p-2 font-figtree text-[13.5px]"
                style={{
                    ...cssVars,
                    color: p.text,
                    // Dusk through the glass: a breath of mint from above, the warmth of a lamp from below.
                    background: `radial-gradient(1100px 620px at 8% -12%, rgba(158,230,194,0.075), transparent 62%), radial-gradient(900px 520px at 104% 112%, rgba(217,179,108,0.045), transparent 60%), ${p.base}`,
                }}
            >
                <div className="absolute left-[22px] top-2 z-40 flex h-[52px] items-center gap-3">
                    <TrafficLights />
                    <IconButton label={sidebarOpen ? "Hide the workspaces (Cmd-B)" : "Show the workspaces (Cmd-B)"} onClick={() => setSidebarOpen(!sidebarOpen)} pressed={sidebarOpen}>
                        <PanelLeft size={17} strokeWidth={1.5} />
                    </IconButton>
                </div>

                <AnimatePresence initial={false}>
                    {sidebarOpen ? (
                        <motion.div key="sidebar" initial={{ width: 0, opacity: 0 }} animate={{ width: "auto", opacity: 1 }} exit={{ width: 0, opacity: 0 }} transition={fold} className="flex shrink-0 overflow-hidden">
                            <Sidebar width={sidebarWidth} />
                            <div className="relative w-2 shrink-0">
                                <Sash axis="x" value={sidebarWidth} set={setSidebarWidth} min={sizes.sidebar.min} max={sizes.sidebar.max} className="left-0" color={sashColor} />
                            </div>
                        </motion.div>
                    ) : null}
                </AnimatePresence>

                <main className="flex min-w-0 flex-1 flex-col overflow-hidden rounded-[14px]" style={{ background: p.surface, boxShadow: `inset 0 1px 0 rgba(190,230,210,0.05), ${tone.shadow}` }}>
                    <header className="flex h-[52px] shrink-0 items-center gap-4 pr-2.5 transition-[padding] duration-200" style={{ paddingLeft: sidebarOpen ? 24 : 122 }}>
                        <div className="flex min-w-0 items-baseline gap-3.5">
                            <h1 className="truncate font-fraunces text-[22px] font-light leading-7 tracking-[-0.012em]" style={{ color: p.text }}>
                                {workspace.title}
                            </h1>
                            <span className="flex min-w-0 items-baseline gap-1.5 text-[13px]" style={{ color: p.mute }}>
                                <GitBranch size={13} strokeWidth={1.5} className="relative top-[2px] shrink-0" aria-hidden />
                                <span className="truncate">{workspace.branch}</span>
                            </span>
                        </div>
                        <div className="ml-auto flex shrink-0 items-center gap-1.5">
                            <button type="button" className={`flex h-8 items-center gap-2 rounded-[8px] border px-3 text-[13px] text-[color:var(--gh-soft)] hover:text-[color:var(--gh-text)] ${quietHover} ${ring}`} style={{ borderColor: "rgba(190,230,210,0.12)" }}>
                                <GitPullRequestArrow size={14} strokeWidth={1.5} aria-hidden />
                                {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                            </button>
                            <IconButton label={toolsOpen ? "Hide the tools (Cmd-Alt-B)" : "Show the tools (Cmd-Alt-B)"} onClick={() => setToolsOpen(!toolsOpen)} pressed={toolsOpen}>
                                <PanelRight size={17} strokeWidth={1.5} />
                            </IconButton>
                        </div>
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
                </main>

                <AnimatePresence initial={false}>
                    {toolsOpen ? (
                        <motion.div key="tools" initial={{ width: 0, opacity: 0 }} animate={{ width: "auto", opacity: 1 }} exit={{ width: 0, opacity: 0 }} transition={fold} className="flex shrink-0 overflow-hidden">
                            <div className="relative w-2 shrink-0">
                                <Sash axis="x" value={toolsWidth} set={setToolsWidth} min={sizes.tools.min} max={toolsMax} invert className="left-0" color={sashColor} />
                            </div>
                            <div className="flex h-full shrink-0 flex-col" style={{ width: toolsWidth }}>
                                <ToolsCard />
                                <div className="relative h-2 shrink-0">{terminalOpen ? <Sash axis="y" value={terminalHeight} set={setTerminalHeight} min={sizes.terminal.min} max={terminalMax} invert className="top-0" color={sashColor} /> : null}</div>
                                <TerminalCard open={terminalOpen} setOpen={setTerminalOpen} height={terminalHeight} />
                            </div>
                        </motion.div>
                    ) : null}
                </AnimatePresence>
            </div>
        </MotionConfig>
    );
}
