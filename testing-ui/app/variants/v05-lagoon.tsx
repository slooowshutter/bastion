"use client";

import { useEffect, useRef, useState } from "react";
import { AnimatePresence, MotionConfig, motion } from "framer-motion";
import { ArrowLeft, ArrowUp, Check, ChevronDown, ChevronLeft, ChevronRight, File as FileGlyph, Folder, FolderOpen, GitBranch, GitPullRequest, LoaderCircle, Mic, Minus, PanelLeft, PanelRight, Paperclip, Plus, Search, X } from "lucide-react";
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
    type TermLine,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import type { Syntax } from "../shared/highlight";
import { useIde, type ApprovalAnswer, type SideTab } from "../shared/ide-state";
import { Sash, usePanels, useStored } from "../shared/kit";
import { CodeLine, CodeView, MatchText, RichText, baseName, dirName, compact, useChatScroll, useDismiss, useSearchInputFocus, type CodeChrome } from "../shared/parts";

// Lagoon. Frosted glass cards float on a slow mesh of color, in the spirit of Arc and Dia.
// The one memorable thing is the color that breathes behind the glass. Everything on the glass is
// white type in three strengths, so the color never has to compete with the interface.
// Peach is the only accent, and it has one job: an agent waits for you.

const p = {
    // The water. These four only ever live behind the glass.
    teal: "#0B3B46",
    violet: "#3B2A6B",
    plum: "#6B2A5B",
    peach: "#F2A07B",
    night: "#070B18",
    // The glass. Places where you read are deeper, so the type holds its contrast.
    glass: "rgba(16,18,28,0.55)",
    glassDeep: "rgba(14,16,27,0.66)",
    well: "rgba(8,10,20,0.50)",
    edge: "rgba(255,255,255,0.12)",
    // The type.
    text: "#F4F5FA",
    soft: "rgba(255,255,255,0.76)",
    mute: "rgba(255,255,255,0.60)",
    faint: "rgba(255,255,255,0.34)",
    ink: "#14151F",
    // Two quiet signals, only where code or a result is the subject.
    mint: "#8FE3C4",
    rose: "#F0909E",
    focus: "#CFC8FF",
};

const syntax: Syntax = "catppuccin-macchiato";

const vars = {
    "--text": p.text,
    "--soft": p.soft,
    "--mute": p.mute,
    "--focus": p.focus,
    "--hover": "rgba(255,255,255,0.06)",
    "--selected": "rgba(255,255,255,0.10)",
    "--mark": "rgba(207,200,255,0.26)",
    "--sb-thumb": "rgba(255,255,255,0.16)",
    "--selection": "rgba(170,150,255,0.40)",
} as React.CSSProperties;

const codeChrome: CodeChrome = {
    gutter: p.faint,
    gutterActive: p.soft,
    activeLine: "rgba(255,255,255,0.045)",
    indentGuide: "rgba(255,255,255,0.055)",
    flash: "rgba(207,200,255,0.24)",
    link: p.focus,
    hoverBg: "#1A1C2D",
    hoverBorder: "rgba(255,255,255,0.14)",
    hoverFg: p.text,
};

const size = {
    sidebar: { initial: 288, min: 240, max: 380 },
    tools: { initial: 448, min: 360, max: 680 },
    terminal: { initial: 264, min: 140, max: 520, folded: 44 },
};

// The drift is pure CSS and very slow. It stops under reduced motion.
const css = `
@keyframes lagoon-drift-a { 0%, 100% { transform: translate3d(0, 0, 0) scale(1); } 50% { transform: translate3d(5%, 6%, 0) scale(1.12); } }
@keyframes lagoon-drift-b { 0%, 100% { transform: translate3d(0, 0, 0) scale(1.06); } 50% { transform: translate3d(-6%, 5%, 0) scale(0.94); } }
@keyframes lagoon-drift-c { 0%, 100% { transform: translate3d(0, 0, 0) scale(1); } 50% { transform: translate3d(6%, -5%, 0) scale(1.1); } }
@keyframes lagoon-drift-d { 0%, 100% { transform: translate3d(0, 0, 0) scale(1); } 50% { transform: translate3d(9%, -7%, 0) scale(1.16); } }
@keyframes lagoon-enter { from { opacity: 0; } }
.lagoon-drift-a { animation: lagoon-drift-a 56s ease-in-out infinite; }
.lagoon-drift-b { animation: lagoon-drift-b 68s ease-in-out infinite; }
.lagoon-drift-c { animation: lagoon-drift-c 62s ease-in-out infinite; }
.lagoon-drift-d { animation: lagoon-drift-d 48s ease-in-out infinite; }
.lagoon-enter { animation: lagoon-enter 180ms ease-out; }
@media (prefers-reduced-motion: reduce) {
    .lagoon-drift-a, .lagoon-drift-b, .lagoon-drift-c, .lagoon-drift-d, .lagoon-enter { animation: none; }
}
`;

const ring = "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[color:var(--focus)]";
const ringInside = "focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-[color:var(--focus)]";
const ico = { size: 16, strokeWidth: 1.6 } as const;
const small = { size: 14, strokeWidth: 1.6 } as const;
const minus = "−";

// Small parts -------------------------------------------------------------------------------

/** False for the first paint, so nothing animates in on load. True after, so a panel that unfolds fades in. */
function useSettled(): boolean {
    const [settled, setSettled] = useState(false);
    useEffect(() => setSettled(true), []);
    return settled;
}

/** Once the owner answers the approval, nobody waits any more: the peach leaves the workspace and its chat. */
function afterAnswer(state: AgentState, hasApproval: boolean, approval: ApprovalAnswer): AgentState {
    if (!hasApproval || state !== "needs-you" || approval === "pending") return state;
    return approval === "denied" ? "idle" : "working";
}

function asksApproval(messages: ChatMessage[]): boolean {
    return messages.some((message) => message.blocks.some((block) => block.type === "approval"));
}

/**
 * The frosted plate behind a card. It is a sibling of the content and not its parent: a backdrop filter
 * on a parent would catch the editor's hover card and would blind the blur of the glass that floats inside.
 */
function Plate({ tone, enter = false }: { tone: string; enter?: boolean }) {
    return (
        <div
            aria-hidden
            className={`pointer-events-none absolute inset-0 rounded-[inherit] ${enter ? "lagoon-enter" : ""}`}
            style={{
                background: `linear-gradient(180deg, rgba(255,255,255,0.05), rgba(255,255,255,0) 140px), ${tone}`,
                border: `1px solid ${p.edge}`,
                backdropFilter: "blur(30px) saturate(150%)",
                WebkitBackdropFilter: "blur(30px) saturate(150%)",
                boxShadow: "0 28px 64px -32px rgba(5,3,30,0.80), inset 0 1px 0 rgba(255,255,255,0.06)",
            }}
        />
    );
}

function Card({ label, tone = p.glass, enter, className = "", children }: { label: string; tone?: string; enter: boolean; className?: string; children: React.ReactNode }) {
    return (
        <section aria-label={label} className={`relative h-full min-h-0 rounded-[20px] ${className}`}>
            <Plate tone={tone} enter={enter} />
            <div className={`relative flex h-full min-h-0 flex-col overflow-hidden rounded-[20px] ${enter ? "lagoon-enter" : ""}`}>{children}</div>
        </section>
    );
}

/** A deeper bed for code, diff and terminal. Radius 14 inside a card of 20 with 6 of padding. */
function Well({ className = "", children }: { className?: string; children: React.ReactNode }) {
    return (
        <div className={`overflow-hidden rounded-[14px] ${className}`} style={{ background: p.well, boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.05)" }}>
            {children}
        </div>
    );
}

function IconButton({ label, onClick, disabled = false, children }: { label: string; onClick?: () => void; disabled?: boolean; children: React.ReactNode }) {
    return (
        <button
            type="button"
            aria-label={label}
            title={label}
            onClick={onClick}
            disabled={disabled}
            className={`flex size-8 shrink-0 items-center justify-center rounded-full text-[color:var(--mute)] transition-colors duration-150 hover:bg-[var(--hover)] hover:text-[color:var(--text)] disabled:opacity-35 disabled:hover:bg-transparent disabled:hover:text-[color:var(--mute)] ${ring}`}
        >
            {children}
        </button>
    );
}

function TrafficLights() {
    return (
        <span className="flex shrink-0 items-center gap-2" aria-hidden>
            <span className="size-3 rounded-full bg-[#ff5f57]" />
            <span className="size-3 rounded-full bg-[#febc2e]" />
            <span className="size-3 rounded-full bg-[#28c840]" />
        </span>
    );
}

/** What an agent does. Peach when it waits for you, a ring that breathes while it works, a white dot for something to read. */
function StateMark({ state }: { state: AgentState }) {
    const label = agentStateLabels[state];
    if (state === "idle") return <span className="size-2 shrink-0" aria-hidden />;
    if (state === "working") return <span role="img" aria-label={label} title={label} className="ide-pulse size-2 shrink-0 rounded-full border-[1.5px]" style={{ borderColor: p.soft }} />;
    const color = state === "needs-you" ? p.peach : state === "error" ? p.rose : p.text;
    const glow = state === "needs-you" ? "0 0 0 3px rgba(242,160,123,0.20), 0 0 14px rgba(242,160,123,0.60)" : undefined;
    return <span role="img" aria-label={label} title={label} className="size-2 shrink-0 rounded-full" style={{ background: color, boxShadow: glow }} />;
}

/** Line counts. White and quiet in a list, mint and rose only where the diff is the subject. */
function Counts({ added, removed, tinted = false }: { added: number; removed: number; tinted?: boolean }) {
    return (
        <span className="shrink-0 whitespace-nowrap text-[12px] tabular-nums" style={{ color: p.mute }}>
            <span style={{ color: tinted ? p.mint : undefined }}>+{compact(added)}</span> <span style={{ color: tinted ? p.rose : undefined }}>{minus + compact(removed)}</span>
        </span>
    );
}

// The water ---------------------------------------------------------------------------------

function Water() {
    // A soft bell, not a disc: the color falls away without an edge.
    const pool = (color: string, peak: number) => {
        const stop = (share: number, at: number) => `rgba(${color},${(peak * share).toFixed(3)}) ${at}%`;
        return `radial-gradient(closest-side, ${stop(1, 0)}, ${stop(0.78, 24)}, ${stop(0.46, 48)}, ${stop(0.18, 72)}, ${stop(0, 100)})`;
    };
    return (
        <div aria-hidden className="pointer-events-none absolute inset-0 overflow-hidden" style={{ background: p.night }}>
            <div className="absolute inset-0" style={{ background: `linear-gradient(125deg, ${p.teal} 0%, #182C58 42%, ${p.violet} 68%, #4A285F 100%)` }} />
            <div className="lagoon-drift-a absolute rounded-full" style={{ left: "-22%", top: "-42%", width: "78%", height: "120%", background: pool("16,118,126", 0.78) }} />
            <div className="lagoon-drift-b absolute rounded-full" style={{ left: "38%", top: "-48%", width: "84%", height: "132%", background: pool("96,68,188", 0.74) }} />
            <div className="lagoon-drift-c absolute rounded-full" style={{ left: "-12%", top: "34%", width: "92%", height: "118%", background: pool("150,44,118", 0.74) }} />
            <div className="lagoon-drift-a absolute rounded-full" style={{ left: "56%", top: "44%", width: "68%", height: "100%", background: pool("10,88,104", 0.70) }} />
            <div className="lagoon-drift-d absolute rounded-full" style={{ left: "-16%", top: "50%", width: "50%", height: "66%", background: pool("242,160,123", 0.66) }} />
            <div className="absolute inset-0" style={{ background: "radial-gradient(120% 100% at 50% 38%, rgba(6,8,20,0) 48%, rgba(6,8,20,0.42) 100%)" }} />
        </div>
    );
}

// Left: workspaces --------------------------------------------------------------------------

function Workspaces({ enter, fold }: { enter: boolean; fold: () => void }) {
    const { workspace, selectWorkspace, approval } = useIde();
    const [closed, setClosed] = useState<Set<string>>(new Set(["done"]));
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    const toggle = (id: string) =>
        setClosed((set) => {
            const next = new Set(set);
            if (next.has(id)) next.delete(id);
            else next.add(id);
            return next;
        });

    return (
        <Card label="Workspaces" enter={enter}>
            <div className="flex h-[52px] shrink-0 items-center pl-[18px] pr-2.5">
                <TrafficLights />
                <span className="ml-auto flex items-center">
                    <IconButton label="Hide workspaces (Cmd-B)" onClick={fold}>
                        <PanelLeft {...ico} />
                    </IconButton>
                    <IconButton label="New workspace">
                        <Plus {...ico} />
                    </IconButton>
                </span>
            </div>
            <nav className="min-h-0 flex-1 overflow-y-auto px-2 pb-2">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !closed.has(group.id);
                    return (
                        <section key={group.id} className="mt-3 first:mt-0">
                            <button type="button" onClick={() => toggle(group.id)} aria-expanded={open} className={`group flex h-8 w-full items-center gap-2 rounded-[12px] pl-3 pr-2.5 text-left text-[12.5px] text-[color:var(--mute)] hover:text-[color:var(--text)] ${ring}`}>
                                <span className="font-medium">{group.label}</span>
                                <span className="tabular-nums opacity-70">{rows.length}</span>
                                <ChevronRight size={13} strokeWidth={1.6} className={`ml-auto transition-transform duration-150 ${open ? "rotate-90 opacity-0 group-hover:opacity-100" : ""}`} />
                            </button>
                            {open
                                ? rows.map((row) => {
                                      const selected = row.id === workspace.id;
                                      const state = afterAnswer(row.agent, row.id === activeWorkspaceId, approval);
                                      const speaks = state === "needs-you" || state === "error" || state === "unread";
                                      const away = row.host !== "home";
                                      return (
                                          <button
                                              key={row.id}
                                              type="button"
                                              onClick={() => selectWorkspace(row.id)}
                                              aria-current={selected}
                                              className={`block w-full rounded-[12px] px-3 py-2 text-left transition-colors duration-150 ${selected ? "bg-[var(--selected)]" : "hover:bg-[var(--hover)]"} ${ring}`}
                                              style={{ boxShadow: selected ? "inset 0 1px 0 rgba(255,255,255,0.07)" : undefined }}
                                          >
                                              <span className="flex h-5 items-center gap-2.5">
                                                  <StateMark state={state} />
                                                  <span className={`min-w-0 flex-1 truncate text-[14px] ${speaks || selected ? "font-semibold" : "font-medium"}`} style={{ color: state === "idle" && !selected ? p.soft : p.text }}>
                                                      {row.title}
                                                  </span>
                                                  <Counts added={row.added} removed={row.removed} />
                                              </span>
                                              {speaks || away ? (
                                                  <span className="mt-1 flex items-baseline gap-2 pl-[18px] text-[12.5px] leading-[18px]">
                                                      {away ? (
                                                          <span className="shrink-0" style={{ color: p.soft }}>
                                                              {hosts[row.host].name}
                                                          </span>
                                                      ) : null}
                                                      {speaks ? (
                                                          <span className={state === "needs-you" ? "line-clamp-2" : "truncate"} style={{ color: state === "needs-you" ? p.peach : p.mute }}>
                                                              {row.preview}
                                                          </span>
                                                      ) : null}
                                                  </span>
                                              ) : null}
                                          </button>
                                      );
                                  })
                                : null}
                        </section>
                    );
                })}
            </nav>
            <div className="shrink-0 p-2">
                <button type="button" title={`${org.account}, 5-hour window`} className={`flex h-11 w-full items-center gap-2.5 rounded-[12px] px-2.5 text-left transition-colors duration-150 hover:bg-[var(--hover)] ${ring}`}>
                    <span className="flex size-7 shrink-0 items-center justify-center rounded-full text-[12px] font-semibold" style={{ background: "rgba(255,255,255,0.14)", color: p.text }}>
                        {org.initial}
                    </span>
                    <span className="min-w-0 flex-1 truncate text-[13.5px] font-medium">{org.name}</span>
                    <span className="text-[12px] tabular-nums" style={{ color: p.soft }}>
                        {org.usage}% used
                    </span>
                </button>
            </div>
        </Card>
    );
}

// Center: the chat ---------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-8 items-center gap-3 text-[13.5px]">
            <span className="w-[66px] shrink-0" style={{ color: p.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className={`min-w-0 truncate rounded-[6px] text-left underline decoration-white/20 underline-offset-4 hover:decoration-white/70 ${ring}`}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="min-w-0 truncate font-geist-mono text-[12.5px]">{call.kind === "search" ? call.query : call.kind === "app" ? call.target : call.command}</span>
            )}
            <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: p.mute }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} tinted /> : null}
                {call.kind === "bash" ? <span style={{ color: call.ok ? undefined : p.rose }}>{`${call.result}, ${call.seconds}s`}</span> : null}
            </span>
        </div>
    );
}

function Approval({ block }: { block: Extract<ChatBlock, { type: "approval" }> }) {
    const { approval, answerApproval } = useIde();
    const pending = approval === "pending";
    const denied = approval === "denied";
    return (
        <div
            className="rounded-[18px] p-4 transition-colors duration-200"
            style={{
                background: pending ? "linear-gradient(180deg, rgba(242,160,123,0.13), rgba(242,160,123,0.05))" : "rgba(255,255,255,0.045)",
                boxShadow: pending ? "inset 0 0 0 1px rgba(242,160,123,0.42), 0 22px 48px -26px rgba(242,160,123,0.55)" : "inset 0 0 0 1px rgba(255,255,255,0.08)",
            }}
        >
            <div className="flex h-5 items-center gap-2.5 text-[14px]">
                {pending ? <StateMark state="needs-you" /> : null}
                <span style={{ color: p.soft }}>
                    {block.title} on <span style={{ color: p.text, fontWeight: 600 }}>{hosts[block.host].name}</span>
                </span>
                {pending ? (
                    <span className="ml-auto text-[12.5px] font-medium" style={{ color: p.peach }}>
                        {agentStateLabels["needs-you"]}
                    </span>
                ) : null}
            </div>
            <div className="mt-3 overflow-x-auto whitespace-pre rounded-[12px] px-3.5 py-2.5 font-geist-mono text-[13px] leading-[22px]" style={{ background: "rgba(8,10,20,0.55)", color: p.text }}>
                <span className="select-none" style={{ color: p.mute }}>
                    ${" "}
                </span>
                {block.command}
            </div>
            {pending ? (
                <div className="mt-3.5 flex items-center gap-2">
                    <button type="button" onClick={() => answerApproval("allowed")} className={`h-9 rounded-full px-5 text-[13.5px] font-semibold transition-transform duration-150 hover:brightness-95 active:scale-[0.97] ${ring}`} style={{ background: p.text, color: p.ink }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className={`h-9 rounded-full bg-white/[0.10] px-4 text-[13.5px] font-medium transition-colors duration-150 hover:bg-white/[0.16] ${ring}`}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className={`h-9 rounded-full px-4 text-[13.5px] font-medium text-[color:var(--soft)] transition-colors duration-150 hover:bg-[var(--hover)] hover:text-[color:var(--text)] ${ring}`}>
                        Deny
                    </button>
                </div>
            ) : (
                <motion.div initial={{ opacity: 0, y: 4 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.18, ease: "easeOut" }} className="mt-3.5 flex h-9 items-center gap-2.5 text-[14px]" style={{ color: p.soft }}>
                    <span className="flex size-5 items-center justify-center rounded-full" style={{ background: denied ? "rgba(240,144,158,0.16)" : "rgba(143,227,196,0.16)", color: denied ? p.rose : p.mint }}>
                        {denied ? <X size={12} strokeWidth={2.2} /> : <Check size={12} strokeWidth={2.2} />}
                    </span>
                    {denied ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                </motion.div>
            )}
        </div>
    );
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    const { openTools, toggleTools } = useIde();
    if (block.type === "text") {
        return (
            <RichText
                text={block.text}
                className="space-y-3 text-[15.5px] leading-[1.7]"
                codeClassName="rounded-[6px] bg-white/[0.09] px-[5px] py-[2px] font-geist-mono text-[0.84em]"
                linkClassName={`rounded-[4px] font-medium underline decoration-white/30 underline-offset-4 transition-colors duration-150 hover:decoration-white/80 ${ring}`}
                boldClassName="font-semibold"
                bulletClassName="text-[color:var(--mute)]"
                listClassName="space-y-2"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <p className="border-l-2 pl-3.5 text-[14px] leading-[1.6]" style={{ borderColor: "rgba(255,255,255,0.14)", color: p.mute }}>
                <span style={{ color: p.soft }}>Thought for {block.seconds}s.</span> {block.text}
            </p>
        );
    }
    if (block.type === "tools") {
        const open = openTools.has(id);
        const only = block.calls.length === 1 ? block.calls[0] : null;
        return (
            <div>
                <button type="button" onClick={() => toggleTools(id)} aria-expanded={open} className={`-ml-2.5 flex h-8 items-center gap-1.5 rounded-full pl-2 pr-3.5 text-[13.5px] text-[color:var(--soft)] transition-colors duration-150 hover:bg-[var(--hover)] hover:text-[color:var(--text)] ${ring}`}>
                    <ChevronRight size={14} strokeWidth={1.6} className={`transition-transform duration-150 ${open ? "rotate-90" : ""}`} />
                    {block.summary}
                    {only && only.kind === "bash" ? (
                        <span className="ml-1.5 flex items-center gap-1.5 text-[12.5px]" style={{ color: only.ok ? p.mute : p.rose }}>
                            {only.ok ? <Check size={13} strokeWidth={2} style={{ color: p.mint }} /> : <X size={13} strokeWidth={2} />}
                            {only.result}
                        </span>
                    ) : null}
                </button>
                <AnimatePresence initial={false}>
                    {open ? (
                        <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.16, ease: "easeOut" }} className="overflow-hidden">
                            <div className="mt-1.5 rounded-[14px] px-4 py-2" style={{ background: "rgba(255,255,255,0.045)", boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.05)" }}>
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
    return <Approval block={block} />;
}

function Conversation() {
    const { chat, workspace, approval } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    const state = afterAnswer(chat.state, asksApproval(chat.messages), approval);
    // The words fade out before they reach the composer, so the glass pill floats over calm water.
    const fade = "linear-gradient(to bottom, transparent 0, #000 20px, #000 calc(100% - 176px), transparent calc(100% - 132px))";

    if (chat.messages.length === 0) {
        return (
            <div className="flex min-h-0 flex-1 flex-col items-center justify-center px-8 pb-[150px] text-center">
                <h2 className="text-[24px] font-semibold tracking-[-0.02em]">What would you like to change?</h2>
                <p className="mt-2.5 text-[15px] leading-[1.6]" style={{ color: p.soft }}>
                    A new chat in {terminalCwd}. It runs on {hosts[workspace.host].name}.
                </p>
            </div>
        );
    }

    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto" style={{ maskImage: fade, WebkitMaskImage: fade }}>
            <div className="mx-auto max-w-[664px] space-y-8 px-6 pb-[184px] pt-7">
                {chat.messages.map((message) =>
                    message.role === "user" ? (
                        <div key={message.id} className="flex flex-col items-end">
                            <div className="max-w-[86%] rounded-[20px] rounded-br-[7px] px-4 py-2.5" style={{ background: "rgba(255,255,255,0.105)", boxShadow: "inset 0 1px 0 rgba(255,255,255,0.08)" }}>
                                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} className="text-[15.5px] leading-[1.65]" codeClassName="rounded-[6px] bg-white/[0.10] px-[5px] py-[2px] font-geist-mono text-[0.84em]" /> : null))}
                            </div>
                            <span className="mt-1.5 pr-1 text-[12px] tabular-nums" style={{ color: p.mute }}>
                                {message.time}
                            </span>
                        </div>
                    ) : (
                        <div key={message.id} className="space-y-4">
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                            <div className="flex items-center gap-3 text-[12px] tabular-nums" style={{ color: p.mute }}>
                                <span>{chat.model}</span>
                                <span>{message.time}</span>
                                {message.seconds ? <span>took {message.seconds}s</span> : null}
                            </div>
                        </div>
                    ),
                )}
                {state === "working" ? (
                    <div className="flex items-center gap-2.5 text-[14px]" style={{ color: p.soft }} role="status">
                        <span className="ide-pulse size-2 rounded-full" style={{ background: p.text }} />
                        {agentStateLabels.working}
                    </div>
                ) : null}
            </div>
        </div>
    );
}

function Menu({ left, width, children }: { left: number; width: number; children: React.ReactNode }) {
    return (
        <motion.div
            role="menu"
            initial={{ opacity: 0, y: 6, scale: 0.98 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            exit={{ opacity: 0, y: 4, scale: 0.98 }}
            transition={{ duration: 0.14, ease: "easeOut" }}
            className="absolute bottom-[calc(100%+8px)] z-40 origin-bottom-left rounded-[18px] p-1.5"
            style={{
                left,
                width,
                background: "rgba(26,28,44,0.82)",
                border: `1px solid ${p.edge}`,
                backdropFilter: "blur(30px) saturate(150%)",
                WebkitBackdropFilter: "blur(30px) saturate(150%)",
                boxShadow: "0 24px 60px -18px rgba(5,3,30,0.85), inset 0 1px 0 rgba(255,255,255,0.07)",
            }}
        >
            {children}
        </motion.div>
    );
}

function MenuLabel({ children }: { children: React.ReactNode }) {
    return (
        <div className="px-3 pb-1 pt-2 text-[12px]" style={{ color: p.mute }}>
            {children}
        </div>
    );
}

function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
    return (
        <button type="button" role="menuitemradio" aria-checked={selected} onClick={onClick} className={`flex h-9 w-full items-center gap-2 rounded-[12px] pl-3 pr-2.5 text-left text-[14px] transition-colors duration-100 hover:bg-white/[0.08] ${ringInside}`}>
            <span className="flex min-w-0 flex-1 items-baseline gap-2.5">{children}</span>
            {selected ? <Check size={15} strokeWidth={2} /> : null}
        </button>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<{ kind: "model" | "effort"; left: number } | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const ready = draft.trim().length > 0;
    const picker = "flex h-8 items-center gap-1 rounded-full pl-3 pr-2 text-[13px] font-medium transition-colors duration-150 hover:bg-[var(--hover)] aria-expanded:bg-[var(--hover)]";
    const open = (kind: "model" | "effort") => (event: React.MouseEvent<HTMLButtonElement>) => setMenu(menu?.kind === kind ? null : { kind, left: event.currentTarget.offsetLeft });

    return (
        <div className="pointer-events-none absolute inset-x-0 bottom-0 z-20 px-5 pb-4">
            <div ref={ref} className="pointer-events-auto relative mx-auto max-w-[680px]">
                <div className="group/composer relative rounded-[24px]" style={{ boxShadow: "0 26px 56px -24px rgba(5,3,30,0.90)" }}>
                    <div
                        aria-hidden
                        className="pointer-events-none absolute inset-0 rounded-[inherit] transition-[border-color] duration-150 group-focus-within/composer:!border-white/[0.34]"
                        style={{
                            background: "linear-gradient(180deg, rgba(255,255,255,0.09), rgba(255,255,255,0.045))",
                            border: "1px solid rgba(255,255,255,0.16)",
                            backdropFilter: "blur(30px) saturate(150%)",
                            WebkitBackdropFilter: "blur(30px) saturate(150%)",
                            boxShadow: "inset 0 1px 0 rgba(255,255,255,0.10)",
                        }}
                    />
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
                        className="relative block w-full resize-none bg-transparent px-5 pt-4 text-[15.5px] leading-[1.6] outline-none placeholder:text-[color:var(--mute)]"
                        style={{ color: p.text }}
                    />
                    <div className="relative flex items-center gap-0.5 pb-2.5 pl-2.5 pr-2.5 pt-1">
                        <IconButton label="Attach a file">
                            <Paperclip {...ico} />
                        </IconButton>
                        <button type="button" data-shot="model" aria-haspopup="menu" aria-expanded={menu?.kind === "model"} onClick={open("model")} className={`${picker} ${ring}`}>
                            {model.name}
                            <ChevronDown size={13} strokeWidth={1.8} style={{ color: p.mute }} />
                        </button>
                        <button type="button" aria-haspopup="menu" aria-expanded={menu?.kind === "effort"} onClick={open("effort")} className={`${picker} text-[color:var(--soft)] ${ring}`}>
                            {effort}
                            <ChevronDown size={13} strokeWidth={1.8} style={{ color: p.mute }} />
                        </button>
                        <span className="ml-auto mr-1.5 truncate text-[12.5px]" style={{ color: p.mute }}>
                            Runs on {hosts[workspace.host].name}
                        </span>
                        <IconButton label="Dictate">
                            <Mic {...ico} />
                        </IconButton>
                        <button
                            type="button"
                            onClick={send}
                            disabled={!ready}
                            aria-label="Send"
                            title="Send (Enter)"
                            className={`ml-1 flex size-8 shrink-0 items-center justify-center rounded-full transition-colors duration-150 ${ring}`}
                            style={{ background: ready ? p.text : "rgba(255,255,255,0.10)", color: ready ? p.ink : p.mute }}
                        >
                            <ArrowUp size={16} strokeWidth={2} />
                        </button>
                    </div>
                </div>
                <AnimatePresence>
                    {menu?.kind === "model" ? (
                        <Menu key="model" left={menu.left} width={320}>
                            {(["Claude Code", "OpenCode"] as const).map((agent) => (
                                <div key={agent}>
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
                                                <span className="shrink-0 font-medium">{item.name}</span>
                                                <span className="truncate text-[12.5px]" style={{ color: p.mute }}>
                                                    {item.note}
                                                </span>
                                            </MenuItem>
                                        ))}
                                </div>
                            ))}
                        </Menu>
                    ) : null}
                    {menu?.kind === "effort" ? (
                        <Menu key="effort" left={menu.left} width={188}>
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
                                    <span className="font-medium">{item}</span>
                                </MenuItem>
                            ))}
                        </Menu>
                    ) : null}
                </AnimatePresence>
            </div>
        </div>
    );
}

// Center: a file -----------------------------------------------------------------------------

function Editor({ path }: { path: string }) {
    const { canGoBack, goBack } = useIde();
    const parts = path.split("/");
    return (
        <div className="flex min-h-0 flex-1 flex-col px-1.5 pb-1.5">
            <Well className="flex min-h-0 flex-1 flex-col">
                <div className="flex h-11 shrink-0 items-center gap-1.5 pl-1.5 pr-4 text-[12.5px]">
                    <IconButton label="Go back" onClick={goBack} disabled={!canGoBack}>
                        <ArrowLeft {...small} />
                    </IconButton>
                    <span className="flex min-w-0 items-center gap-1.5 truncate" style={{ color: p.mute }}>
                        {parts.map((part, index) => (
                            <span key={index} className="flex shrink-0 items-center gap-1.5">
                                <span style={{ color: index === parts.length - 1 ? p.text : undefined, fontWeight: index === parts.length - 1 ? 500 : undefined }}>{part}</span>
                                {index === parts.length - 1 ? null : <span style={{ color: p.faint }}>/</span>}
                            </span>
                        ))}
                    </span>
                    <span className="ml-auto flex shrink-0 items-center gap-2 pl-4" style={{ color: p.mute }}>
                        <kbd className="flex h-5 min-w-5 items-center justify-center rounded-[6px] px-1 font-manrope text-[12px]" style={{ background: "rgba(255,255,255,0.09)", color: p.soft }}>
                            {"⌘"}
                        </kbd>
                        click a name to open its definition
                    </span>
                </div>
                <div className="min-h-0 flex-1 overflow-auto">
                    <CodeView path={path} syntax={syntax} chrome={codeChrome} className="font-geist-mono text-[12.5px] leading-[21px]" gutterWidth={60} padTop={4} />
                </div>
            </Well>
        </div>
    );
}

function Pill({ active, children, className = "" }: { active: boolean; children: React.ReactNode; className?: string }) {
    return (
        <div className={`flex h-8 shrink-0 items-center rounded-full transition-colors duration-150 ${active ? "bg-[var(--selected)] text-[color:var(--text)]" : "text-[color:var(--soft)] hover:bg-[var(--hover)] hover:text-[color:var(--text)]"} ${className}`} style={{ boxShadow: active ? "inset 0 1px 0 rgba(255,255,255,0.07)" : undefined }}>
            {children}
        </div>
    );
}

function Tabs() {
    const { chats, chat, selectChat, newChat, center, setCenter, openFiles, activeFile, openFile, closeFile, approval } = useIde();
    const coding = center === "code" && activeFile !== null;

    if (coding) {
        return (
            <div className="flex h-11 shrink-0 items-center gap-1 pl-3 pr-3">
                <button type="button" onClick={() => setCenter("chat")} className={`mr-1 flex h-8 shrink-0 items-center gap-1 rounded-full bg-white/[0.10] pl-2 pr-3.5 text-[13px] font-medium transition-colors duration-150 hover:bg-white/[0.16] ${ring}`}>
                    <ChevronLeft size={15} strokeWidth={1.8} />
                    Back to chat
                </button>
                <div className="flex min-w-0 flex-1 items-center gap-1 overflow-x-auto py-1 [scrollbar-width:none]" role="tablist" aria-label="Open files">
                    {openFiles.map((path) => {
                        const active = path === activeFile;
                        return (
                            <Pill key={path} active={active} className="group pl-3.5 pr-1">
                                <button type="button" role="tab" aria-selected={active} onClick={() => openFile(path)} className={`rounded-full text-[13px] font-medium ${ring}`}>
                                    {baseName(path)}
                                </button>
                                <button type="button" onClick={() => closeFile(path)} aria-label={`Close ${baseName(path)}`} title="Close" className={`ml-1 flex size-6 items-center justify-center rounded-full text-[color:var(--mute)] transition-opacity duration-150 hover:bg-white/[0.10] hover:text-[color:var(--text)] ${active ? "" : "opacity-0 focus-visible:opacity-100 group-hover:opacity-100"} ${ring}`}>
                                    <X size={13} strokeWidth={1.8} />
                                </button>
                            </Pill>
                        );
                    })}
                </div>
            </div>
        );
    }

    return (
        <div className="flex h-11 shrink-0 items-center gap-1 pl-3 pr-3">
            <div className="flex min-w-0 flex-1 items-center gap-1 overflow-x-auto py-1 [scrollbar-width:none]" role="tablist" aria-label="Chats">
                {chats.map((item) => {
                    const active = item.id === chat.id;
                    const state = afterAnswer(item.state, asksApproval(item.messages), approval);
                    return (
                        <Pill key={item.id} active={active}>
                            <button type="button" role="tab" aria-selected={active} onClick={() => selectChat(item.id)} className={`flex h-full items-center gap-2 rounded-full px-3.5 text-[13px] font-medium ${ring}`}>
                                {item.title}
                                {state === "idle" ? null : <StateMark state={state} />}
                            </button>
                        </Pill>
                    );
                })}
                <IconButton label="New chat" onClick={newChat}>
                    <Plus {...ico} />
                </IconButton>
            </div>
            {activeFile ? (
                <button type="button" onClick={() => setCenter("code")} title="Open the editor" className={`flex h-8 shrink-0 items-center gap-1.5 rounded-full px-3 text-[13px] text-[color:var(--mute)] transition-colors duration-150 hover:bg-[var(--hover)] hover:text-[color:var(--text)] ${ring}`}>
                    <FileGlyph {...small} />
                    {baseName(activeFile)}
                    {openFiles.length > 1 ? <span className="tabular-nums">+{openFiles.length - 1}</span> : null}
                </button>
            ) : null}
        </div>
    );
}

function ChatCard({ sidebarOpen, toolsOpen, showSidebar, showTools }: { sidebarOpen: boolean; toolsOpen: boolean; showSidebar: () => void; showTools: () => void }) {
    const { workspace, center, activeFile } = useIde();
    const file = center === "code" ? activeFile : null;
    return (
        <Card label="Chat" tone={p.glassDeep} enter={false} className="min-w-0 flex-1">
            <header className="flex h-[52px] shrink-0 items-center gap-3 pr-2.5" style={{ paddingLeft: sidebarOpen ? 22 : 18 }}>
                {sidebarOpen ? null : (
                    <span className="flex items-center gap-2">
                        <TrafficLights />
                        <IconButton label="Show workspaces (Cmd-B)" onClick={showSidebar}>
                            <PanelLeft {...ico} />
                        </IconButton>
                    </span>
                )}
                <h1 className="truncate text-[15.5px] font-semibold tracking-[-0.01em]">{workspace.title}</h1>
                <span className="flex min-w-0 items-center gap-1.5 text-[13px]" style={{ color: p.mute }}>
                    <GitBranch size={13} strokeWidth={1.6} className="shrink-0" />
                    <span className="truncate">{workspace.branch}</span>
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-1">
                    <button type="button" className={`flex h-8 items-center gap-2 rounded-full bg-white/[0.08] pl-3 pr-3.5 text-[13px] font-medium transition-colors duration-150 hover:bg-white/[0.14] ${ring}`}>
                        <GitPullRequest {...small} />
                        {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                    </button>
                    {toolsOpen ? null : (
                        <IconButton label="Show tools (Cmd-Alt-B)" onClick={showTools}>
                            <PanelRight {...ico} />
                        </IconButton>
                    )}
                </span>
            </header>
            <Tabs />
            {file ? (
                <Editor path={file} />
            ) : (
                <>
                    <Conversation />
                    <Composer />
                </>
            )}
        </Card>
    );
}

// Right: changes, files, checks, search ------------------------------------------------------

function ChangesBody() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 px-2 pb-2">
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button key={item.path} type="button" onClick={() => setSelectedChange(item.path)} aria-current={selected} className={`flex h-9 w-full items-center gap-2 rounded-[12px] px-3 text-left transition-colors duration-150 ${selected ? "bg-[var(--selected)]" : "hover:bg-[var(--hover)]"} ${ring}`}>
                            <span className="shrink-0 text-[13.5px] font-medium" style={{ color: selected ? p.text : p.soft }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: p.mute }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} tinted={selected} />
                        </button>
                    );
                })}
            </div>
            <Well className="mx-1.5 mb-1.5 min-h-0 flex-1">
                <div className="h-full overflow-auto py-2 font-geist-mono text-[12.5px] leading-[21px]">
                    <div className="min-w-max">
                        {change.diff.map((line, index) => {
                            if (line.kind === "hunk") {
                                // The line ranges are for machines. A person only needs to know where the piece sits.
                                const where = line.text.replace(/^@@.*?@@\s*/, "");
                                return (
                                    <div key={index} className={`flex h-7 items-center whitespace-pre pl-[58px] pr-4 text-[12px] ${index > 0 ? "mt-2 border-t pt-2" : ""}`} style={{ color: p.mute, borderColor: "rgba(255,255,255,0.07)", boxSizing: "content-box" }}>
                                        {where}
                                    </div>
                                );
                            }
                            const tint = line.kind === "add" ? "rgba(143,227,196,0.10)" : line.kind === "del" ? "rgba(240,144,158,0.12)" : undefined;
                            const row = (
                                <>
                                    <span className="w-[42px] shrink-0 select-none text-right tabular-nums" style={{ color: p.faint }}>
                                        {line.newLine ?? line.oldLine ?? ""}
                                    </span>
                                    <span className="w-4 shrink-0 select-none text-center" style={{ color: line.kind === "add" ? p.mint : p.rose }}>
                                        {line.kind === "add" ? "+" : line.kind === "del" ? minus : " "}
                                    </span>
                                    <span className="pr-5" style={{ opacity: line.kind === "del" ? 0.72 : 1 }}>
                                        <CodeLine text={line.text} path={change.path} syntax={syntax} />
                                    </span>
                                </>
                            );
                            return line.newLine ? (
                                <button key={index} type="button" onClick={() => openFile(change.path, line.newLine)} title={`Open at line ${line.newLine}`} className={`flex w-full whitespace-pre text-left hover:brightness-125 ${line.kind === "context" ? "hover:bg-white/[0.05]" : ""} ${ringInside}`} style={{ background: tint }}>
                                    {row}
                                </button>
                            ) : (
                                <div key={index} className="flex w-full whitespace-pre" style={{ background: tint }}>
                                    {row}
                                </div>
                            );
                        })}
                    </div>
                </div>
            </Well>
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
                            className={`flex h-[30px] w-full items-center gap-2 rounded-[10px] pr-3 text-left text-[13.5px] transition-colors duration-150 ${active ? "bg-[var(--selected)]" : "hover:bg-[var(--hover)]"} ${ring}`}
                            style={{ paddingLeft: 8 + depth * 14, color: dir ? p.soft : p.text }}
                        >
                            <span className="flex w-3.5 shrink-0 justify-center" style={{ color: p.mute }}>
                                {dir ? <ChevronRight size={13} strokeWidth={1.6} className={`transition-transform duration-150 ${open ? "rotate-90" : ""}`} /> : null}
                            </span>
                            <span className="flex shrink-0" style={{ color: p.mute }}>
                                {dir ? open ? <FolderOpen {...small} /> : <Folder {...small} /> : <FileGlyph {...small} />}
                            </span>
                            <span className="truncate">{node.name}</span>
                            {node.mark ? (
                                <span className="ml-auto pl-2 text-[11.5px] font-medium" style={{ color: p.mute }} title="Modified">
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
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-2">
            <div className="px-3 pb-4 pt-1">
                <p className="text-[14px]" style={{ color: p.soft }}>
                    <span className="font-semibold" style={{ color: p.text }}>
                        {passed} of {checks.length}
                    </span>{" "}
                    checks passed
                </p>
                <div className="mt-3 flex gap-1.5" aria-hidden>
                    {checks.map((check) => (
                        <span key={check.name} className={`h-1 flex-1 rounded-full ${check.state === "running" ? "ide-pulse" : ""}`} style={{ background: check.state === "passed" ? p.mint : check.state === "failed" ? p.rose : check.state === "running" ? p.soft : "rgba(255,255,255,0.14)" }} />
                    ))}
                </div>
            </div>
            {checks.map((check) => (
                <div key={check.name} className="flex h-10 items-center gap-3 rounded-[12px] px-3 text-[14px] transition-colors duration-150 hover:bg-[var(--hover)]">
                    <span className="flex size-5 shrink-0 items-center justify-center rounded-full" style={{ background: check.state === "passed" ? "rgba(143,227,196,0.16)" : check.state === "failed" ? "rgba(240,144,158,0.16)" : "rgba(255,255,255,0.08)", color: check.state === "passed" ? p.mint : check.state === "failed" ? p.rose : p.soft }}>
                        {check.state === "passed" ? <Check size={12} strokeWidth={2.2} /> : null}
                        {check.state === "failed" ? <X size={12} strokeWidth={2.2} /> : null}
                        {check.state === "running" ? <LoaderCircle size={12} strokeWidth={2.2} className="animate-spin motion-reduce:animate-none" /> : null}
                        {check.state === "skipped" ? <Minus size={12} strokeWidth={2.2} /> : null}
                    </span>
                    <span className="font-medium" style={{ color: check.state === "skipped" ? p.mute : p.text }}>
                        {check.name}
                    </span>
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
            <div className="shrink-0 px-2.5">
                <label className="flex h-10 items-center gap-2.5 rounded-[12px] border border-white/[0.10] bg-white/[0.07] px-3.5 transition-colors duration-150 focus-within:border-white/[0.32]">
                    <Search {...small} style={{ color: p.mute }} />
                    <input ref={inputRef} value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Search in all files" aria-label="Search in all files" className="min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[color:var(--mute)]" style={{ color: p.text }} />
                </label>
                <p className="px-2 pb-2 pt-3 text-[12.5px]" style={{ color: p.mute }} role="status">
                    {results.length ? `${resultCount} results in ${results.length} files` : query.trim().length < 2 ? "Type two letters or more." : "No results found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-2">
                {results.map((file) => (
                    <div key={file.path} className="mb-3">
                        <div className="flex h-8 items-center gap-2 px-2.5">
                            <span className="shrink-0 text-[13.5px] font-medium">{baseName(file.path)}</span>
                            <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: p.mute }}>
                                {dirName(file.path)}
                            </span>
                            <span className="text-[12px] tabular-nums" style={{ color: p.mute }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className={`flex h-[30px] w-full items-center gap-3 rounded-[10px] px-2.5 text-left transition-colors duration-150 hover:bg-[var(--hover)] ${ring}`}>
                                <span className="w-5 shrink-0 text-right text-[12px] tabular-nums" style={{ color: p.mute }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-geist-mono text-[12.5px]" style={{ color: p.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[4px] bg-[var(--mark)] px-[2px] py-[1px] text-[color:var(--text)]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

function Tools({ enter, fold }: { enter: boolean; fold: () => void }) {
    const { sideTab, setSideTab, openSearch } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    const tabs: { id: SideTab; label: string; count?: string; shot?: string }[] = [
        { id: "changes", label: "Changes", count: String(changes.length) },
        { id: "files", label: "Files", shot: "files" },
        { id: "checks", label: "Checks", count: `${passed} of ${checks.length}`, shot: "checks" },
        { id: "search", label: "Search" },
    ];
    return (
        <Card label="Tools" enter={enter} className="flex-1">
            <div className="flex h-[52px] shrink-0 items-center gap-1 pl-2.5 pr-2.5" role="tablist" aria-label="Tools">
                {tabs.map((tab) => {
                    const active = tab.id === sideTab;
                    return (
                        <Pill key={tab.id} active={active}>
                            <button type="button" role="tab" aria-selected={active} data-shot={tab.shot} title={tab.id === "search" ? "Search in all files (Cmd-Shift-F)" : undefined} onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))} className={`flex h-full items-center gap-2 rounded-full px-3.5 text-[13px] font-medium ${ring}`}>
                                {tab.label}
                                {tab.count ? (
                                    <span className="font-normal tabular-nums" style={{ color: p.mute }}>
                                        {tab.count}
                                    </span>
                                ) : null}
                            </button>
                        </Pill>
                    );
                })}
                <span className="ml-auto">
                    <IconButton label="Hide tools (Cmd-Alt-B)" onClick={fold}>
                        <PanelRight {...ico} />
                    </IconButton>
                </span>
            </div>
            {sideTab === "changes" ? <ChangesBody /> : null}
            {sideTab === "files" ? (
                <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-2">
                    <Tree nodes={fileTree} depth={0} />
                </div>
            ) : null}
            {sideTab === "checks" ? <ChecksBody /> : null}
            {sideTab === "search" ? <SearchBody /> : null}
        </Card>
    );
}

// Right: the terminal ------------------------------------------------------------------------

function TerminalCard({ enter, open, setOpen }: { enter: boolean; open: boolean; setOpen: (open: boolean) => void }) {
    const { terminalId, setTerminalId } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const scrollRef = useRef<HTMLDivElement>(null);
    const tone: Record<TermLine["kind"], string> = { prompt: p.text, out: p.soft, ok: p.soft, err: p.rose, dim: p.mute, head: p.text };

    // A terminal rests at its last line, where the caret is.
    useEffect(() => {
        const element = scrollRef.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [terminal.id, open]);

    const prompt = (
        <>
            <span style={{ color: p.soft }}>{terminalCwd}</span>
            <span style={{ color: p.mute }}> {"❯"} </span>
        </>
    );

    return (
        <Card label="Terminal" enter={enter}>
            <div className="flex h-[42px] shrink-0 items-center gap-1 pl-2.5 pr-2" role="tablist" aria-label="Terminals">
                {terminals.map((item) => {
                    const active = open && item.id === terminal.id;
                    return (
                        <Pill key={item.id} active={active} className="!h-7">
                            <button
                                type="button"
                                role="tab"
                                aria-selected={active}
                                onClick={() => {
                                    setTerminalId(item.id);
                                    setOpen(true);
                                }}
                                className={`flex h-full items-center gap-2 rounded-full px-3 text-[13px] font-medium ${ring}`}
                            >
                                {item.title}
                                <span className="font-normal" style={{ color: p.mute }}>
                                    {hosts[item.host].name}
                                </span>
                            </button>
                        </Pill>
                    );
                })}
                <span className="ml-auto">
                    <IconButton label={open ? "Hide terminal (Cmd-J)" : "Show terminal (Cmd-J)"} onClick={() => setOpen(!open)}>
                        <ChevronDown {...ico} className={`transition-transform duration-150 ${open ? "" : "rotate-180"}`} />
                    </IconButton>
                </span>
            </div>
            {open ? (
                <Well className="mx-1.5 mb-1.5 min-h-0 flex-1">
                    <div ref={scrollRef} className="h-full overflow-y-auto px-4 py-3 font-geist-mono text-[12.5px] leading-[20px]">
                        {terminal.lines.map((line, index) => {
                            if (line.kind === "prompt") {
                                return (
                                    <div key={index} className="mt-2 whitespace-pre-wrap break-words first:mt-0">
                                        {prompt}
                                        <span style={{ color: tone.prompt }}>{line.text}</span>
                                    </div>
                                );
                            }
                            // A passed line keeps white type. Only its tick is mint.
                            const tick = line.kind === "ok" ? line.text.match(/^(\s*)(\S)(.*)$/) : null;
                            return (
                                <div key={index} className="min-h-[20px] whitespace-pre-wrap break-words" style={{ color: tone[line.kind], fontWeight: line.kind === "head" ? 500 : undefined }}>
                                    {tick ? (
                                        <>
                                            {tick[1]}
                                            <span style={{ color: p.mint }}>{tick[2]}</span>
                                            {tick[3]}
                                        </>
                                    ) : (
                                        line.text
                                    )}
                                </div>
                            );
                        })}
                        <div className="mt-2">
                            {prompt}
                            <span className="ide-caret inline-block h-[15px] w-[7px] translate-y-[3px] rounded-[1px]" style={{ background: p.text }} />
                        </div>
                    </div>
                </Well>
            ) : null}
        </Card>
    );
}

// The window ---------------------------------------------------------------------------------

export default function Lagoon() {
    const { sidebarOpen, setSidebarOpen, toolsOpen, setToolsOpen, terminalOpen, setTerminalOpen } = usePanels();
    const settled = useSettled();
    const [sidebarWidth, setSidebarWidth] = useStored("v05.sidebar", size.sidebar.initial);
    const [toolsWidth, setToolsWidth] = useStored("v05.tools", size.tools.initial);
    const [terminalHeight, setTerminalHeight] = useStored("v05.terminal", size.terminal.initial);
    const sash = "rgba(255,255,255,0.5)";

    // Cmd-J while the right side is folded: bring it back with the terminal open.
    const lastTerminal = useRef(terminalOpen);
    useEffect(() => {
        if (lastTerminal.current !== terminalOpen && !toolsOpen) {
            setToolsOpen(true);
            setTerminalOpen(true);
        }
        lastTerminal.current = terminalOpen;
    }, [terminalOpen, toolsOpen, setToolsOpen, setTerminalOpen]);

    return (
        <MotionConfig reducedMotion="user">
            <div className="relative h-[100dvh] min-w-[1180px] overflow-hidden font-manrope text-[14px]" style={{ ...vars, background: p.night, color: p.text }}>
                <style>{css}</style>
                <Water />
                <div className="relative flex h-full gap-[10px] p-[10px]">
                    {sidebarOpen ? (
                        <div className="relative shrink-0" style={{ width: sidebarWidth }}>
                            <Workspaces enter={settled} fold={() => setSidebarOpen(false)} />
                            <Sash axis="x" value={sidebarWidth} set={setSidebarWidth} min={size.sidebar.min} max={size.sidebar.max} className="-right-[9px]" color={sash} />
                        </div>
                    ) : null}
                    <ChatCard sidebarOpen={sidebarOpen} toolsOpen={toolsOpen} showSidebar={() => setSidebarOpen(true)} showTools={() => setToolsOpen(true)} />
                    {toolsOpen ? (
                        <div className="relative flex shrink-0 flex-col gap-[10px]" style={{ width: toolsWidth }}>
                            <div className="min-h-0 flex-1">
                                <Tools enter={settled} fold={() => setToolsOpen(false)} />
                            </div>
                            <div className="relative shrink-0" style={{ height: terminalOpen ? terminalHeight : size.terminal.folded }}>
                                <TerminalCard enter={settled} open={terminalOpen} setOpen={setTerminalOpen} />
                                {terminalOpen ? <Sash axis="y" value={terminalHeight} set={setTerminalHeight} min={size.terminal.min} max={size.terminal.max} invert className="-top-[8px]" color={sash} /> : null}
                            </div>
                            <Sash axis="x" value={toolsWidth} set={setToolsWidth} min={size.tools.min} max={size.tools.max} invert className="-left-[8px]" color={sash} />
                        </div>
                    ) : null}
                </div>
            </div>
        </MotionConfig>
    );
}
