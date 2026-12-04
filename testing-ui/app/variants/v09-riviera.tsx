"use client";

import { useEffect, useRef, useState, type CSSProperties, type ReactNode } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowLeft, ArrowUp, ArrowUpRight, Check, ChevronDown, ChevronRight, ChevronUp, GitBranch, GitPullRequest, Laptop, MessageCircle, Mic, Minus, PanelLeft, PanelRight, Paperclip, Plus, Search, Settings, TriangleAlert, X } from "lucide-react";
import { activeWorkspaceId, agentStateLabels, changes, checks, efforts, fileTree, hosts, models, organizations, statusGroups, terminalCwd, terminals, workspaces, type AgentState, type ChatBlock, type ToolCall, type TreeNode } from "../shared/data";
import type { Syntax } from "../shared/highlight";
import { useIde, type SideTab } from "../shared/ide-state";
import { Sash, usePanels, useStored } from "../shared/kit";
import { CodeLine, CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeChrome } from "../shared/parts";

// Riviera: a Grand Prix poster from the sixties. Three flat fields of color sit side by side
// (navy, cream, sand), nothing has a shadow or a gradient, and the workspace title is set large.
// Each color has one job, so a color on the screen always means the same thing.
const c = {
    navy: "#14213D", // the ink: the sidebar block, the terminal, and all text
    cream: "#FBF6EA", // the page
    sand: "#F3E9D2", // the tools column, and the quiet blocks on the page (your messages, the composer)
    sea: "#1E5AA8", // you: the workspace you picked, file links, focus, search matches
    coral: "#E95F36", // the primary button, and where an agent waits for you
    sun: "#F2B134", // an agent at work
    palm: "#2E8B6E", // added lines and passed checks
    paper: "#FFFCF4", // a menu: the lightest sheet, held by a navy line
    // The same inks at other strengths.
    inkSoft: "rgba(20,33,61,0.7)",
    inkFaint: "rgba(20,33,61,0.5)",
    rule: "rgba(20,33,61,0.12)",
    creamSoft: "rgba(251,246,234,0.66)",
    creamFaint: "rgba(251,246,234,0.5)",
    creamLift: "rgba(251,246,234,0.1)",
    seaWash: "rgba(30,90,168,0.15)",
    coralWash: "#F8E2D2",
    coralInk: "#B5391A",
    palmWash: "#DAE6D6",
    palmInk: "#1D6650",
    // Palm and coral, lightened to read on navy.
    mint: "#7FD1B0",
    blush: "#FF9A7A",
};

const SYNTAX: Syntax = "gruvbox-light-soft";

// The one measure of the page: the title, the tabs, the chat and the composer share its two edges.
const COLUMN = 664;
const PAGE_PAD = 48;
const column = "mx-auto w-full max-w-[664px]";
// Chat prose is narrower than the column, to stay near 72 characters a line.
const prose = "max-w-[560px]";
// Code is always JetBrains Mono with ligatures off, so `=>` stays the two characters that are in the file.
const mono = "font-jetbrains [font-variant-ligatures:none]";

const sizes = {
    sidebar: { initial: 272, min: 232, max: 400 },
    tools: { initial: 448, min: 380, max: 720 },
    terminal: { initial: 252, min: 140, max: 520, folded: 44 },
};

function vars(values: Record<string, string>): CSSProperties {
    return values as CSSProperties;
}

const pageVars = vars({
    "--focus": c.sea,
    "--hover": "rgba(243,233,210,0.85)",
    "--chip": c.sand,
    "--sb-thumb": "rgba(20,33,61,0.16)",
    "--selection": "rgba(30,90,168,0.2)",
    "--sea": c.sea,
    "--sea-soft": "rgba(30,90,168,0.35)",
    "--navy": c.navy,
    "--coral": c.coral,
    "--coral-hover": "#F0714B",
    "--placeholder": "rgba(20,33,61,0.58)",
    "--mark": c.seaWash,
});
// Inside a sand block the quiet tone flips: chips and hovers take the cream of the page.
const sandVars = vars({ "--hover": "rgba(251,246,234,0.7)", "--chip": c.cream });
const navyVars = vars({ "--focus": c.cream, "--hover": "rgba(251,246,234,0.08)", "--sb-thumb": "rgba(251,246,234,0.22)", "--selection": "rgba(251,246,234,0.26)" });

const chip = `whitespace-nowrap rounded-[6px] bg-[var(--chip)] px-[5px] py-[2px] text-[13px] ${mono}`;
const ring = "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[color:var(--focus)]";
const ease = [0.2, 0, 0, 1] as const;

const codeChrome: CodeChrome = {
    gutter: "rgba(20,33,61,0.42)",
    gutterActive: c.navy,
    activeLine: "rgba(243,233,210,0.7)",
    indentGuide: "rgba(20,33,61,0.07)",
    flash: "rgba(30,90,168,0.2)",
    link: c.sea,
    hoverBg: c.paper,
    hoverBorder: c.navy,
    hoverFg: c.navy,
};

/** How long a fold or a menu takes. Nothing moves for a person who asked for less motion. */
function useMotionTime(): number {
    return useReducedMotion() ? 0 : 0.17;
}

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

function IconButton({ label, onClick, children, className = "", color = c.inkSoft, disabled = false }: { label: string; onClick?: () => void; children: ReactNode; className?: string; color?: string; disabled?: boolean }) {
    return (
        <button
            type="button"
            onClick={onClick}
            disabled={disabled}
            aria-label={label}
            title={label}
            className={`flex size-7 shrink-0 items-center justify-center rounded-[8px] hover:bg-[var(--hover)] disabled:opacity-35 disabled:hover:bg-transparent ${ring} ${className}`}
            style={{ color }}
        >
            {children}
        </button>
    );
}

/** What an agent does, as one flat mark: sun while it works, coral when it waits for you. Idle shows nothing. */
function AgentMark({ state, on }: { state: AgentState; on: "navy" | "sea" | "page" }) {
    const label = agentStateLabels[state];
    if (state === "idle") return null;
    if (state === "error") return <TriangleAlert size={13} strokeWidth={2.25} role="img" aria-label={label} style={{ color: on === "page" ? c.coralInk : on === "sea" ? c.cream : c.coral }} />;
    const color = state === "needs-you" ? c.coral : state === "working" ? c.sun : on === "page" ? c.navy : c.cream;
    return (
        <span
            role="img"
            aria-label={label}
            title={label}
            className={`inline-block size-2 shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`}
            // On the sea block a coral mark needs a cream edge to stay clear.
            style={{ background: color, outline: on === "sea" && state === "needs-you" ? `2px solid ${c.cream}` : undefined }}
        />
    );
}

function Counts({ added, removed, className = "" }: { added: number; removed: number; className?: string }) {
    return (
        <span className={`shrink-0 whitespace-nowrap tabular-nums ${className}`}>
            +{compact(added)} {"−"}
            {compact(removed)}
        </span>
    );
}

/** A panel that folds sideways. The panel inside keeps its own width, so its content never reflows while it moves. */
function Fold({ children }: { children: ReactNode }) {
    const time = useMotionTime();
    return (
        <motion.div initial={{ width: 0 }} animate={{ width: "auto" }} exit={{ width: 0 }} transition={{ duration: time, ease }} className="relative h-full shrink-0" style={{ overflow: "clip", overflowClipMargin: 4 }}>
            {children}
        </motion.div>
    );
}

/**
 * The fake data keeps saying "needs you" after you answer the approval. Here the marks follow your answer:
 * once you allow, the agent is at work (sun); once you deny, nothing waits (no mark). Coral never lies.
 */
function useAnswered(): (state: AgentState, asks: boolean) => AgentState {
    const { approval } = useIde();
    return (state, asks) => {
        if (!asks || state !== "needs-you" || approval === "pending") return state;
        return approval === "denied" ? "idle" : "working";
    };
}

// Left: the navy block ----------------------------------------------------------------------

function Sidebar({ width, setWidth, fold }: { width: number; setWidth: (value: number) => void; fold: () => void }) {
    const { workspace, selectWorkspace } = useIde();
    const answered = useAnswered();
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
        <aside className="relative flex h-full flex-col" style={{ width, background: c.navy, color: c.cream, ...navyVars }} aria-label="Workspaces">
            <div className="flex h-[52px] shrink-0 items-center pl-5 pr-3">
                <TrafficLights />
                <span className="ml-auto flex items-center gap-0.5">
                    <IconButton label="New workspace" color={c.creamSoft}>
                        <Plus size={17} strokeWidth={1.75} />
                    </IconButton>
                    <IconButton label="Hide workspaces (Cmd-B)" color={c.creamSoft} onClick={fold}>
                        <PanelLeft size={16} strokeWidth={1.75} />
                    </IconButton>
                </span>
            </div>
            <nav className="min-h-0 flex-1 overflow-y-auto px-2 pb-4">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !folded.has(group.id);
                    return (
                        <section key={group.id} className="mt-4 first:mt-1">
                            <button type="button" onClick={() => toggle(group.id)} aria-expanded={open} className={`group flex h-8 w-full items-center gap-2 rounded-[10px] px-3 text-left text-[12.5px] font-medium ${ring}`} style={{ color: c.creamSoft }}>
                                <span className="group-hover:text-[color:#FBF6EA]">{group.label}</span>
                                <span className="tabular-nums" style={{ color: c.creamFaint }}>
                                    {rows.length}
                                </span>
                                <ChevronRight size={14} strokeWidth={2} className={`ml-auto transition-transform duration-150 motion-reduce:transition-none ${open ? "rotate-90 opacity-0 group-hover:opacity-100 group-focus-visible:opacity-100" : ""}`} />
                            </button>
                            {open
                                ? rows.map((row) => {
                                      const selected = row.id === workspace.id;
                                      const agent = answered(row.agent, row.id === activeWorkspaceId);
                                      const speaks = agent === "needs-you" || agent === "error" || agent === "unread";
                                      const remote = row.host !== "home";
                                      const titleColor = selected || speaks ? c.cream : agent === "working" ? "rgba(251,246,234,0.9)" : "rgba(251,246,234,0.74)";
                                      return (
                                          <button
                                              key={row.id}
                                              type="button"
                                              onClick={() => selectWorkspace(row.id)}
                                              aria-current={selected ? "page" : undefined}
                                              className={`block w-full rounded-[10px] px-3 text-left ${ring} ${selected ? "" : "hover:bg-[var(--hover)]"}`}
                                              style={{ background: selected ? c.sea : undefined }}
                                          >
                                              <span className="flex h-9 items-center gap-2">
                                                  <span className="flex w-3.5 shrink-0 items-center">
                                                      <AgentMark state={agent} on={selected ? "sea" : "navy"} />
                                                  </span>
                                                  <span className="min-w-0 flex-1 truncate text-[14px]" style={{ color: titleColor, fontWeight: selected || speaks ? 500 : 400 }}>
                                                      {row.title}
                                                  </span>
                                                  <Counts added={row.added} removed={row.removed} className="text-[12px]" />
                                              </span>
                                              {speaks || remote ? (
                                                  <span className="-mt-1 flex items-center gap-2 pb-2.5 pl-[22px] text-[12.5px] leading-[18px]" style={{ color: selected ? "rgba(251,246,234,0.86)" : c.creamSoft }}>
                                                      {remote ? (
                                                          <span className="flex shrink-0 items-center gap-1.5" title={`Runs on ${hosts[row.host].name}`}>
                                                              <Laptop size={13} strokeWidth={1.75} />
                                                              {hosts[row.host].name}
                                                          </span>
                                                      ) : null}
                                                      {speaks ? <span className="truncate">{row.preview}</span> : null}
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
            <div className="group flex h-14 shrink-0 items-center gap-2.5 pl-5 pr-3">
                <span className="flex size-6 shrink-0 items-center justify-center rounded-[7px] text-[12px] font-semibold" style={{ background: c.creamLift }}>
                    {org.initial}
                </span>
                <span className="min-w-0 truncate text-[13.5px]">{org.name}</span>
                <span className="ml-auto text-[12px] tabular-nums" style={{ color: c.creamSoft }} title={`${org.account}, 5-hour window`}>
                    {org.usage}% used
                </span>
                <IconButton label="Settings" color={c.creamSoft}>
                    <Settings size={15} strokeWidth={1.75} />
                </IconButton>
            </div>
            <Sash axis="x" value={width} set={setWidth} min={sizes.sidebar.min} max={sizes.sidebar.max} className="-right-[4px]" color="rgba(30,90,168,0.9)" />
        </aside>
    );
}

// Center: the title and the tabs ------------------------------------------------------------

function Tab({ active, onClick, children }: { active: boolean; onClick: () => void; children: ReactNode }) {
    return (
        <button type="button" role="tab" aria-selected={active} onClick={onClick} className={`flex h-full shrink-0 items-center gap-2 rounded-[6px] text-[14.5px] font-medium hover:text-[color:var(--navy)] ${ring}`} style={{ color: active ? c.navy : c.inkSoft }}>
            {children}
        </button>
    );
}

/** The bar under the tab you are on. It sits on the rule that closes the header. */
function TabBar() {
    return <span className="pointer-events-none absolute inset-x-0 -bottom-1 h-[2px] rounded-full" style={{ background: c.navy }} />;
}

/** The state of the agent, set as the full stop of the title: coral when it waits for you, sun while it works. */
function TitleMark({ state }: { state: AgentState }) {
    if (state === "idle" || state === "unread") return null;
    const label = agentStateLabels[state];
    if (state === "error") return <TriangleAlert size={24} strokeWidth={2.25} role="img" aria-label={label} className="ml-2.5 shrink-0 translate-y-[1px]" style={{ color: c.coral }} />;
    return <span role="img" aria-label={label} title={label} className={`ml-[5px] inline-block size-[11px] shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`} style={{ background: state === "working" ? c.sun : c.coral }} />;
}

function Header() {
    const { workspace, chats, chat, selectChat, newChat, center, openFiles, activeFile, openFile, closeFile } = useIde();
    const showingCode = center === "code" && activeFile !== null;
    const answered = useAnswered();
    return (
        <header className="shrink-0 px-12 pt-12">
            <div className={column}>
                <h1 className="flex items-baseline font-bricolage text-[42px] font-bold leading-[48px] tracking-[-0.03em]" title={workspace.title}>
                    <span className="truncate">{workspace.title}</span>
                    <TitleMark state={answered(workspace.agent, workspace.id === activeWorkspaceId)} />
                </h1>
                <div className="mt-1 flex h-8 items-center gap-2 text-[13.5px]" style={{ color: c.inkSoft }}>
                    <GitBranch size={15} strokeWidth={1.75} className="shrink-0" />
                    <span className="min-w-0 truncate">{workspace.branch}</span>
                    <Counts added={workspace.added} removed={workspace.removed} className="ml-2" />
                    <button type="button" className={`ml-auto flex h-8 shrink-0 items-center gap-1.5 rounded-[10px] px-3 text-[13.5px] font-medium hover:bg-[var(--hover)] ${ring}`} style={{ background: c.sand, color: c.navy }}>
                        <GitPullRequest size={15} strokeWidth={1.75} />
                        {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                    </button>
                </div>
                <div className="relative mt-3">
                    <div className="-mx-1 flex h-10 items-stretch gap-6 overflow-x-auto px-1 py-1 [scrollbar-width:none]" role="tablist" aria-label="Chats and files">
                        {chats.map((item) => {
                            const active = !showingCode && item.id === chat.id;
                            return (
                                <span key={item.id} className="relative flex shrink-0">
                                    <Tab active={active} onClick={() => selectChat(item.id)}>
                                        {item.title}
                                        <AgentMark state={answered(item.state, item.messages.some((message) => message.blocks.some((block) => block.type === "approval")))} on="page" />
                                    </Tab>
                                    {active ? <TabBar /> : null}
                                </span>
                            );
                        })}
                        <IconButton label="New chat" onClick={newChat} className="-ml-2 self-center">
                            <Plus size={17} strokeWidth={1.75} />
                        </IconButton>
                        <span className="min-w-2 flex-1" />
                        {openFiles.map((path) => {
                            const active = showingCode && path === activeFile;
                            return (
                                <span key={path} className="group/file relative flex shrink-0 items-center">
                                    {/* The close button is on the left, as on a Mac tab, so the names end on the edge of the column. */}
                                    <button
                                        type="button"
                                        onClick={() => closeFile(path)}
                                        aria-label={`Close ${baseName(path)}`}
                                        title={`Close ${baseName(path)}`}
                                        className={`mr-1 flex size-5 items-center justify-center rounded-[6px] hover:bg-[var(--hover)] focus-visible:opacity-100 ${ring} ${active ? "" : "opacity-0 group-hover/file:opacity-100"}`}
                                        style={{ color: c.inkSoft }}
                                    >
                                        <X size={13} strokeWidth={2} />
                                    </button>
                                    <Tab active={active} onClick={() => openFile(path)}>
                                        {baseName(path)}
                                    </Tab>
                                    {active ? <span className="pointer-events-none absolute -bottom-1 left-6 right-0 h-[2px] rounded-full" style={{ background: c.navy }} /> : null}
                                </span>
                            );
                        })}
                    </div>
                    <div className="absolute inset-x-0 bottom-0 h-px" style={{ background: c.rule }} />
                </div>
            </div>
        </header>
    );
}

// Center: the chat --------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-8 items-center gap-3 text-[14px]">
            <span className="w-[66px] shrink-0" style={{ color: c.inkSoft }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} title={`Open ${call.path}`} className={`min-w-0 truncate rounded-[4px] font-medium text-[color:var(--sea)] underline decoration-[color:var(--sea-soft)] decoration-[1.5px] underline-offset-[3px] hover:decoration-[color:var(--sea)] ${ring}`}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className={`min-w-0 truncate text-[13px] ${mono}`}>{call.kind === "search" ? call.query : call.kind === "app" ? call.target : call.command}</span>
            )}
            <span className="ml-auto shrink-0 text-[13px] tabular-nums" style={{ color: c.inkSoft }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} /> : null}
                {call.kind === "bash" ? <span style={{ color: call.ok ? undefined : c.coralInk }}>{`${call.result}, ${call.seconds}s`}</span> : null}
            </span>
        </div>
    );
}

function Thought({ block }: { block: Extract<ChatBlock, { type: "thinking" }> }) {
    const [open, setOpen] = useState(false);
    return (
        <button type="button" onClick={() => setOpen(!open)} aria-expanded={open} title={open ? undefined : block.text} className={`flex w-full gap-2.5 rounded-[6px] text-left text-[14px] leading-[1.6] ${prose} ${ring}`} style={{ color: c.inkSoft }}>
            <span className="shrink-0 font-medium">Thought for {block.seconds}s</span>
            <span className={open ? "" : "truncate"}>{block.text}</span>
        </button>
    );
}

function ToolGroup({ block, id }: { block: Extract<ChatBlock, { type: "tools" }>; id: string }) {
    const { openTools, toggleTools } = useIde();
    const time = useMotionTime();
    const open = openTools.has(id);
    const only = block.calls.length === 1 ? block.calls[0] : null;
    return (
        <div>
            <button type="button" onClick={() => toggleTools(id)} aria-expanded={open} className={`-ml-2 flex h-8 items-center gap-1.5 rounded-[8px] pl-1.5 pr-3 text-left text-[14px] hover:bg-[var(--hover)] ${ring}`} style={{ color: c.inkSoft }}>
                <ChevronRight size={15} strokeWidth={2} className={`shrink-0 transition-transform duration-150 motion-reduce:transition-none ${open ? "rotate-90" : ""}`} />
                <span className="font-medium">{block.summary}</span>
                {only && only.kind === "bash" ? (
                    <span className="ml-2 flex items-center gap-1" style={{ color: only.ok ? c.palmInk : c.coralInk }}>
                        {only.ok ? <Check size={15} strokeWidth={2.25} /> : <X size={15} strokeWidth={2.25} />}
                        {only.result}
                    </span>
                ) : null}
            </button>
            <AnimatePresence initial={false}>
                {open ? (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: time, ease }} className="overflow-hidden">
                        <div className="mt-1.5 rounded-[12px] px-4 py-2" style={{ background: c.sand, ...sandVars }}>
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

/** The one loud thing on the page. While it waits for you it is a coral field; once you answer it turns to sand like the rest. */
function Approval({ block }: { block: Extract<ChatBlock, { type: "approval" }> }) {
    const { approval, answerApproval } = useIde();
    const pending = approval === "pending";
    const denied = approval === "denied";
    return (
        <div className="rounded-[16px] p-4" style={{ background: pending ? c.coralWash : c.sand, ...sandVars }}>
            <h3 className="flex items-center gap-2.5 font-bricolage text-[18px] font-semibold leading-6 tracking-[-0.012em]">
                {pending ? <span className="size-2 shrink-0 rounded-full" style={{ background: c.coral }} aria-hidden /> : null}
                {block.title} on {hosts[block.host].name}
            </h3>
            <div className={`mt-3 overflow-x-auto whitespace-pre rounded-[10px] px-3.5 py-2.5 text-[13px] leading-[21px] ${mono}`} style={{ background: c.navy, color: c.cream, ...navyVars }}>
                <span className="select-none" style={{ color: c.creamFaint }}>
                    ${" "}
                </span>
                {block.command}
            </div>
            {pending ? (
                <div className="mt-3 flex items-center gap-2">
                    <button type="button" onClick={() => answerApproval("allowed")} className={`flex h-9 items-center rounded-[10px] bg-[var(--coral)] px-[18px] text-[14.5px] font-semibold hover:bg-[var(--coral-hover)] ${ring}`}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className={`flex h-9 items-center rounded-[10px] px-4 text-[14.5px] font-medium hover:bg-[var(--hover)] ${ring}`} style={{ background: "rgba(251,246,234,0.9)" }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className={`flex h-9 items-center rounded-[10px] px-3.5 text-[14.5px] font-medium hover:bg-[var(--hover)] ${ring}`} style={{ color: c.inkSoft }}>
                        Deny
                    </button>
                </div>
            ) : (
                <div className="mt-3 flex h-9 items-center gap-2 text-[14.5px] font-medium" style={{ color: denied ? c.coralInk : c.palmInk }}>
                    {denied ? <X size={16} strokeWidth={2.25} /> : <Check size={16} strokeWidth={2.25} />}
                    {denied ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                </div>
            )}
        </div>
    );
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    if (block.type === "thinking") return <Thought block={block} />;
    if (block.type === "tools") return <ToolGroup block={block} id={id} />;
    if (block.type === "approval") return <Approval block={block} />;
    return (
        <RichText
            text={block.text}
            className={`space-y-3 text-[15.5px] leading-[1.7] ${prose}`}
            codeClassName={chip}
            linkClassName={`rounded-[4px] font-medium text-[color:var(--sea)] underline decoration-[color:var(--sea-soft)] decoration-[1.5px] underline-offset-[3px] hover:decoration-[color:var(--sea)] ${ring}`}
            boldClassName="font-semibold"
            bulletClassName="text-[color:rgba(20,33,61,0.5)]"
            listClassName="space-y-1.5"
        />
    );
}

/** A small flat postcard for an empty chat: the only picture in the app. */
function Postcard() {
    return (
        <svg width="88" height="88" viewBox="0 0 88 88" aria-hidden>
            <defs>
                <clipPath id="v09-card">
                    <rect width="88" height="88" rx="20" />
                </clipPath>
            </defs>
            <g clipPath="url(#v09-card)">
                <rect width="88" height="88" fill={c.sand} />
                <circle cx="60" cy="30" r="13" fill={c.sun} />
                <path d="M0 58 H88 V88 H0 Z" fill={c.sea} />
                <path d="M34 22 V52 H16 Z" fill={c.navy} />
                <path d="M38 30 V52 H52 Z" fill={c.coral} />
                <path d="M12 56 H58 L52 65 H19 Z" fill={c.navy} />
            </g>
        </svg>
    );
}

function EmptyChat() {
    const { workspace } = useIde();
    return (
        <div className="flex flex-1 flex-col justify-center pb-16">
            <Postcard />
            <h2 className="mt-7 font-bricolage text-[30px] font-bold leading-9 tracking-[-0.024em]">A fresh chat</h2>
            <p className="mt-2 max-w-[440px] text-[15.5px] leading-[1.7]" style={{ color: c.inkSoft }}>
                Say what should change in {workspace.title}. The agent works in {terminalCwd} on {hosts[workspace.host].name}.
            </p>
        </div>
    );
}

function ChatView() {
    const { chat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <div ref={scrollRef} className="flex min-h-0 flex-1 flex-col overflow-y-auto px-12" style={{ maskImage: "linear-gradient(to bottom, transparent 0, #000 24px)" }}>
            <div className={`${column} flex flex-1 flex-col gap-8 pb-8 pt-8`}>
                {chat.messages.length === 0 ? <EmptyChat /> : null}
                {chat.messages.map((message) =>
                    message.role === "user" ? (
                        <div key={message.id} className="flex flex-col items-end">
                            <div className="max-w-[540px] rounded-[16px] px-4 py-3" style={{ background: c.sand, ...sandVars }}>
                                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} className="text-[15.5px] leading-[1.6]" codeClassName={chip} /> : null))}
                            </div>
                            <div className="mt-1.5 pr-1 text-[12.5px] tabular-nums" style={{ color: c.inkSoft }}>
                                {message.time}
                            </div>
                        </div>
                    ) : (
                        <div key={message.id} className="flex flex-col gap-4">
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                            <div className="text-[12.5px] tabular-nums" style={{ color: c.inkSoft }}>
                                {chat.model}, {message.time}
                                {message.seconds ? `, ${message.seconds}s` : ""}
                            </div>
                        </div>
                    ),
                )}
                {chat.state === "working" ? (
                    <div className="flex items-center gap-2.5 text-[14px] font-medium" style={{ color: c.inkSoft }} role="status">
                        <span className="ide-pulse size-2.5 rounded-full" style={{ background: c.sun }} />
                        Working
                    </div>
                ) : null}
            </div>
        </div>
    );
}

// Center: the composer ----------------------------------------------------------------------

function Menu({ label, className, children }: { label: string; className: string; children: ReactNode }) {
    const time = useMotionTime();
    return (
        <motion.div
            role="menu"
            aria-label={label}
            initial={{ opacity: 0, y: 6 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: 4 }}
            transition={{ duration: time * 0.8, ease }}
            className={`absolute bottom-[calc(100%+8px)] left-0 z-40 rounded-[14px] border-[1.5px] p-1.5 ${className}`}
            style={{ background: c.paper, borderColor: c.navy, ...vars({ "--hover": c.sand }) }}
        >
            {children}
        </motion.div>
    );
}

function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: ReactNode }) {
    return (
        <button type="button" role="menuitemradio" aria-checked={selected} onClick={onClick} className={`flex h-9 w-full items-center gap-2 rounded-[8px] pl-2 pr-3 text-left text-[14.5px] hover:bg-[var(--hover)] ${ring}`}>
            <span className="flex w-4 shrink-0 justify-center" style={{ color: c.sea }}>
                {selected ? <Check size={15} strokeWidth={2.5} /> : null}
            </span>
            <span className="flex min-w-0 flex-1 items-baseline gap-3" style={{ fontWeight: selected ? 600 : 400 }}>
                {children}
            </span>
        </button>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const ready = draft.trim().length > 0;
    const pick = "flex h-8 items-center gap-1 rounded-[8px] pl-2.5 pr-1.5 text-[13.5px] hover:bg-[var(--hover)]";
    return (
        <div className="shrink-0 px-12 pb-6">
            <div className={`${column} rounded-[16px] outline-[1.5px] outline-transparent focus-within:outline-[color:var(--navy)]`} style={{ background: c.sand, ...sandVars }}>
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
                    aria-label="Message to the agent"
                    className="block w-full resize-none bg-transparent px-4 pt-3.5 text-[15.5px] leading-[1.6] outline-none placeholder:text-[color:var(--placeholder)]"
                    style={{ color: c.navy }}
                />
                <div ref={ref} className="flex items-center gap-0.5 px-2 pb-2 pt-1">
                    <span className="relative">
                        <button type="button" data-shot="model" onClick={() => setMenu(menu === "model" ? null : "model")} aria-haspopup="menu" aria-expanded={menu === "model"} className={`${pick} font-medium ${ring}`}>
                            {model.name}
                            <ChevronDown size={14} strokeWidth={2} style={{ color: c.inkFaint }} />
                        </button>
                        <AnimatePresence>
                            {menu === "model" ? (
                                <Menu label="Model" className="w-[380px]">
                                    {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                                        <div key={agent}>
                                            {index > 0 ? <div className="mx-2 my-1.5 h-px" style={{ background: c.rule }} /> : null}
                                            <div className="px-2 pb-1 pt-1.5 text-[12.5px] font-medium" style={{ color: c.inkSoft }}>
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
                                                        <span className="ml-auto truncate text-[13px] font-normal" style={{ color: c.inkSoft }}>
                                                            {item.note}
                                                        </span>
                                                    </MenuItem>
                                                ))}
                                        </div>
                                    ))}
                                </Menu>
                            ) : null}
                        </AnimatePresence>
                    </span>
                    <span className="relative">
                        <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} aria-haspopup="menu" aria-expanded={menu === "effort"} aria-label={`Effort: ${effort}`} className={`${pick} ${ring}`} style={{ color: c.inkSoft }}>
                            {effort}
                            <ChevronDown size={14} strokeWidth={2} style={{ color: c.inkFaint }} />
                        </button>
                        <AnimatePresence>
                            {menu === "effort" ? (
                                <Menu label="Effort" className="w-[188px]">
                                    <div className="px-2 pb-1 pt-1.5 text-[12.5px] font-medium" style={{ color: c.inkSoft }}>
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
                            ) : null}
                        </AnimatePresence>
                    </span>
                    <IconButton label="Attach a file" className="size-8">
                        <Paperclip size={16} strokeWidth={1.75} />
                    </IconButton>
                    <span className="ml-auto mr-1.5 truncate text-[13px]" style={{ color: c.inkSoft }}>
                        Runs on {hosts[workspace.host].name}
                    </span>
                    <IconButton label="Dictate" className="size-8">
                        <Mic size={16} strokeWidth={1.75} />
                    </IconButton>
                    <button
                        type="button"
                        onClick={send}
                        disabled={!ready}
                        aria-label="Send"
                        title="Send (Enter)"
                        className={`ml-1 flex size-8 shrink-0 items-center justify-center rounded-full ${ready ? "hover:bg-[var(--coral-hover)]" : ""} ${ring}`}
                        style={{ background: ready ? c.coral : "rgba(20,33,61,0.09)", color: ready ? c.navy : c.inkFaint }}
                    >
                        <ArrowUp size={17} strokeWidth={2.25} />
                    </button>
                </div>
            </div>
        </div>
    );
}

// Center: a file ----------------------------------------------------------------------------

function Editor({ path, gutter }: { path: string; gutter: number }) {
    const { canGoBack, goBack, chat, selectChat } = useIde();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 px-12">
                <div className={`${column} flex h-14 items-center gap-2 text-[13.5px]`}>
                    <IconButton label="Go back to where you were" onClick={goBack} disabled={!canGoBack} className="-ml-1.5">
                        <ArrowLeft size={16} strokeWidth={1.75} />
                    </IconButton>
                    <span className="flex min-w-0 items-baseline" title={path}>
                        <span className="truncate" style={{ color: c.inkSoft }}>
                            {dirName(path)}/
                        </span>
                        <span className="shrink-0 font-semibold">{baseName(path)}</span>
                    </span>
                    <span className="ml-auto hidden shrink-0 items-center gap-1.5 pl-3 text-[13px] min-[1320px]:flex" style={{ color: c.inkSoft }}>
                        <kbd className="flex h-5 min-w-5 items-center justify-center rounded-[6px] px-1 font-dm-sans text-[12px]" style={{ background: c.sand, color: c.navy }}>
                            {"⌘"}
                        </kbd>
                        click a name to open its definition
                    </span>
                    <button type="button" onClick={() => selectChat(chat.id)} className={`ml-3 flex h-8 shrink-0 items-center gap-1.5 rounded-[10px] px-3 text-[13.5px] font-medium hover:bg-[var(--hover)] max-[1319px]:ml-auto ${ring}`} style={{ background: c.sand }}>
                        <MessageCircle size={15} strokeWidth={1.75} />
                        Back to chat
                    </button>
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                {/* The gutter is as wide as the margin of the page, so the code starts on the edge the title starts on. */}
                <CodeView path={path} syntax={SYNTAX} chrome={codeChrome} className={`text-[13px] leading-[21px] ${mono}`} gutterWidth={gutter} padTop={4} />
            </div>
        </div>
    );
}

// Right: the sand column --------------------------------------------------------------------

/** A folder and the folders under it that hold nothing else, so `app/api/v1` is one row and not three steps of a stair. */
function folderChain(node: TreeNode, expanded: Set<string>): TreeNode[] {
    const chain = [node];
    let last = node;
    while (last.kind === "dir" && expanded.has(last.path) && last.children?.length === 1 && last.children[0].kind === "dir") {
        last = last.children[0];
        chain.push(last);
    }
    return chain;
}

function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile, center } = useIde();
    return (
        <>
            {nodes.map((node) => {
                const dir = node.kind === "dir";
                const chain = dir ? folderChain(node, expanded) : [node];
                const last = chain[chain.length - 1];
                const open = expanded.has(last.path);
                const active = center === "code" && node.path === activeFile;
                return (
                    <div key={node.path}>
                        <button
                            type="button"
                            onClick={() => (dir ? toggleFolder(last.path) : openFile(node.path))}
                            aria-expanded={dir ? open : undefined}
                            title={dir ? last.path : node.path}
                            className={`flex h-[30px] w-full items-center gap-1.5 rounded-[8px] pr-3 text-left text-[14px] ${ring} ${active ? "" : "hover:bg-[var(--hover)]"}`}
                            style={{ paddingLeft: 8 + depth * 16, background: active ? c.cream : undefined }}
                        >
                            <span className="flex w-3.5 shrink-0 justify-center" style={{ color: c.inkFaint }}>
                                {dir ? <ChevronRight size={14} strokeWidth={2} className={`transition-transform duration-150 motion-reduce:transition-none ${open ? "rotate-90" : ""}`} /> : null}
                            </span>
                            <span className="truncate" style={{ fontWeight: dir || active ? 500 : 400, color: dir || active ? c.navy : "rgba(20,33,61,0.82)" }}>
                                {chain.map((part, index) => (
                                    <span key={part.path}>
                                        {index > 0 ? <span style={{ color: c.inkFaint, fontWeight: 400 }}> / </span> : null}
                                        {part.name}
                                    </span>
                                ))}
                            </span>
                            {node.mark ? (
                                <span className="ml-auto pl-2 text-[12px]" style={{ color: c.inkSoft }} title="Changed in this workspace">
                                    {node.mark}
                                </span>
                            ) : null}
                        </button>
                        {dir && open && last.children ? <Tree nodes={last.children} depth={depth + 1} /> : null}
                    </div>
                );
            })}
        </>
    );
}

/** What a hunk header says, without the numbers: the line of code it sits under, or where it starts. */
function hunkLabel(text: string): string {
    const context = text.replace(/^@@[^@]*@@\s*/, "");
    if (context) return context;
    const start = text.match(/\+(\d+)/)?.[1];
    return start ? `From line ${start}` : "";
}

function ChangesBody() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 px-3">
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            aria-current={selected ? "true" : undefined}
                            className={`flex h-9 w-full items-center gap-2 rounded-[10px] px-3 text-left ${ring} ${selected ? "" : "hover:bg-[var(--hover)]"}`}
                            style={{ background: selected ? c.cream : undefined }}
                        >
                            <span className="shrink-0 text-[14px] font-medium">{baseName(item.path)}</span>
                            <span className="min-w-0 truncate text-[13px]" style={{ color: c.inkSoft }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} className="ml-auto pl-2 text-[12.5px] text-[color:rgba(20,33,61,0.7)]" />
                        </button>
                    );
                })}
            </div>
            <div className="mx-3 mt-3 flex min-h-0 flex-1 flex-col overflow-hidden rounded-[14px]" style={{ background: c.cream, ...vars({ "--hover": "rgba(243,233,210,0.85)" }) }}>
                <div className="flex h-11 shrink-0 items-center gap-3 pl-4 pr-2 text-[13.5px]">
                    <span className="min-w-0 truncate font-semibold">{baseName(change.path)}</span>
                    <span className="shrink-0 tabular-nums">
                        <span style={{ color: c.palmInk }}>+{change.added}</span>{" "}
                        <span style={{ color: c.coralInk }}>
                            {"−"}
                            {change.removed}
                        </span>
                    </span>
                    <IconButton label={`Open ${baseName(change.path)}`} onClick={() => openFile(change.path)} className="ml-auto">
                        <ArrowUpRight size={16} strokeWidth={1.75} />
                    </IconButton>
                </div>
                <div className={`min-h-0 flex-1 overflow-auto text-[12.5px] leading-[21px] ${mono}`}>
                    <div className="min-w-max pb-4">
                        {change.diff.map((line, index) =>
                            line.kind === "hunk" ? (
                                <div key={index} className={`whitespace-pre pb-1.5 pl-4 pr-4 text-[12px] ${index === 0 ? "pt-0.5" : "pt-5"}`} style={{ color: c.inkSoft }}>
                                    {hunkLabel(line.text)}
                                </div>
                            ) : (
                                <button
                                    key={index}
                                    type="button"
                                    onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                    title={line.newLine ? `Open at line ${line.newLine}` : undefined}
                                    className="flex w-full whitespace-pre bg-[var(--row)] text-left hover:bg-[var(--row-hover)] focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-[color:var(--focus)]"
                                    style={vars(
                                        line.kind === "add"
                                            ? { "--row": c.palmWash, "--row-hover": "#CDDDCA" }
                                            : line.kind === "del"
                                              ? { "--row": c.coralWash, "--row-hover": "#F4D5C2" }
                                              : { "--row": "transparent", "--row-hover": "rgba(243,233,210,0.8)" },
                                    )}
                                >
                                    <span className="w-11 shrink-0 select-none pr-3 text-right tabular-nums" style={{ color: "rgba(20,33,61,0.45)" }}>
                                        {line.newLine ?? ""}
                                    </span>
                                    <span className="w-4 shrink-0 select-none" style={{ color: line.kind === "add" ? c.palmInk : c.coralInk }}>
                                        {line.kind === "add" ? "+" : line.kind === "del" ? "−" : " "}
                                    </span>
                                    <span className="pr-5">
                                        <CodeLine text={line.text} path={change.path} syntax={SYNTAX} />
                                    </span>
                                </button>
                            ),
                        )}
                    </div>
                </div>
            </div>
        </div>
    );
}

function ChecksBody() {
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-6 pb-4">
            <h2 className="pt-2 font-bricolage text-[26px] font-bold leading-8 tracking-[-0.022em]">
                {passed} of {checks.length} passed
            </h2>
            <div className="mt-4">
                {checks.map((check) => (
                    <div key={check.name} className="flex h-10 items-center gap-3 text-[14.5px]">
                        <span className="flex size-[18px] shrink-0 items-center justify-center">
                            {check.state === "passed" ? (
                                <span className="flex size-[18px] items-center justify-center rounded-full" style={{ background: c.palm, color: c.cream }}>
                                    <Check size={12} strokeWidth={3} />
                                </span>
                            ) : null}
                            {check.state === "running" ? <span className="ide-pulse size-[14px] rounded-full" style={{ background: c.sun }} /> : null}
                            {check.state === "failed" ? (
                                <span className="flex size-[18px] items-center justify-center rounded-full" style={{ background: c.coral, color: c.navy }}>
                                    <X size={12} strokeWidth={3} />
                                </span>
                            ) : null}
                            {check.state === "skipped" ? (
                                <span className="flex size-[18px] items-center justify-center rounded-full" style={{ background: "rgba(20,33,61,0.1)", color: c.inkSoft }}>
                                    <Minus size={12} strokeWidth={2.5} />
                                </span>
                            ) : null}
                        </span>
                        <span style={{ color: check.state === "skipped" ? c.inkSoft : check.state === "failed" ? c.coralInk : c.navy, fontWeight: check.state === "failed" ? 500 : 400 }}>{check.name}</span>
                        <span className="ml-auto text-[13px] tabular-nums" style={{ color: c.inkSoft }}>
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
            <div className="shrink-0 px-3">
                <label className="flex h-10 items-center gap-2.5 rounded-[12px] px-3 outline-[1.5px] outline-transparent focus-within:outline-[color:var(--sea)]" style={{ background: c.cream }}>
                    <Search size={16} strokeWidth={1.75} style={{ color: c.inkSoft }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent text-[14.5px] outline-none placeholder:text-[color:var(--placeholder)]"
                        style={{ color: c.navy }}
                    />
                </label>
                <p className="mt-3 px-3 text-[13px]" style={{ color: c.inkSoft }}>
                    {results.length ? `${resultCount} results in ${results.length} files` : query.trim().length < 2 ? "Type two letters or more." : "No results found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-3">
                {results.map((file) => (
                    <div key={file.path} className="mt-4">
                        <div className="flex h-8 items-center gap-2 px-3">
                            <span className="shrink-0 text-[14px] font-medium">{baseName(file.path)}</span>
                            <span className="min-w-0 truncate text-[13px]" style={{ color: c.inkSoft }}>
                                {dirName(file.path)}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} title={`Open at line ${match.line}`} className={`flex h-[30px] w-full items-center gap-3 rounded-[8px] px-3 text-left hover:bg-[var(--hover)] ${ring}`}>
                                <span className="w-5 shrink-0 text-right text-[12px] tabular-nums" style={{ color: c.inkSoft }}>
                                    {match.line}
                                </span>
                                <span className={`truncate text-[12.5px] ${mono}`} style={{ color: "rgba(20,33,61,0.82)" }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[4px] bg-[var(--mark)] px-[1px] py-[2px] font-medium text-[color:var(--navy)]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

/** The terminal: a navy card that folds down to its own tab bar, so the way back is always where it was. */
function TerminalCard({ open, setOpen, height, setHeight }: { open: boolean; setOpen: (open: boolean) => void; height: number; setHeight: (value: number) => void }) {
    const { terminalId, setTerminalId } = useIde();
    const time = useMotionTime();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    // A fold is animated; a drag of the edge is not, or the card would trail the pointer.
    const was = useRef(open);
    const toggled = was.current !== open;
    useEffect(() => {
        was.current = open;
    }, [open]);
    const prompt = (
        <>
            <span style={{ color: c.creamSoft }}>{terminalCwd}</span>
            <span style={{ color: c.creamFaint }}> {"›"} </span>
        </>
    );
    return (
        <motion.section initial={false} animate={{ height: open ? height : sizes.terminal.folded }} transition={{ duration: toggled ? time : 0, ease }} className="relative mx-3 mb-3 mt-3 shrink-0" style={navyVars} aria-label="Terminal">
            <div className="group/term flex h-full flex-col overflow-hidden rounded-[14px]" style={{ background: c.navy, color: c.cream }}>
                <div className="flex h-11 shrink-0 items-center gap-1 px-2">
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
                                    className={`flex h-7 shrink-0 items-center gap-2 rounded-[8px] px-2.5 text-[13px] ${ring} ${active ? "" : "hover:bg-[var(--hover)]"}`}
                                    style={{ background: active ? c.creamLift : undefined, color: active ? c.cream : c.creamSoft }}
                                >
                                    <span className="font-medium">{item.title}</span>
                                    <span style={{ color: c.creamSoft }}>{hosts[item.host].name}</span>
                                </button>
                            );
                        })}
                    </div>
                    <span className="ml-auto flex items-center gap-0.5">
                        <IconButton label="New terminal" color={c.creamSoft} className="opacity-0 focus-visible:opacity-100 group-hover/term:opacity-100">
                            <Plus size={16} strokeWidth={1.75} />
                        </IconButton>
                        <IconButton label={open ? "Fold the terminal (Cmd-J)" : "Open the terminal (Cmd-J)"} color={c.creamSoft} onClick={() => setOpen(!open)}>
                            {open ? <ChevronDown size={16} strokeWidth={1.75} /> : <ChevronUp size={16} strokeWidth={1.75} />}
                        </IconButton>
                    </span>
                </div>
                <div className={`min-h-0 flex-1 overflow-y-auto px-4 pb-3 pt-1 text-[12.5px] leading-[20px] ${mono}`} role="tabpanel" style={{ color: "rgba(251,246,234,0.88)" }}>
                    {terminal.lines.map((line, index) => {
                        if (line.kind === "prompt") {
                            return (
                                <div key={index} className="mt-2 whitespace-pre-wrap break-words first:mt-0">
                                    {prompt}
                                    <span className="font-medium" style={{ color: c.cream }}>
                                        {line.text}
                                    </span>
                                </div>
                            );
                        }
                        if (line.kind === "ok") {
                            // Only the mark is green; the sentence stays cream, so a passing run is quiet.
                            const [, lead = "", mark = "", rest = line.text] = line.text.match(/^(\s*)(\S)(.*)$/) ?? [];
                            return (
                                <div key={index} className="min-h-[20px] whitespace-pre-wrap break-words">
                                    {lead}
                                    <span style={{ color: c.mint }}>{mark}</span>
                                    {rest}
                                </div>
                            );
                        }
                        const look: CSSProperties = line.kind === "err" ? { color: c.blush } : line.kind === "dim" ? { color: c.creamFaint } : line.kind === "head" ? { color: c.cream, fontWeight: 500 } : {};
                        return (
                            <div key={index} className="min-h-[20px] whitespace-pre-wrap break-words" style={look}>
                                {line.text}
                            </div>
                        );
                    })}
                    <div className="mt-2">
                        {prompt}
                        <span className="ide-caret inline-block h-[15px] w-[7px] translate-y-[3px]" style={{ background: c.cream }} />
                    </div>
                </div>
            </div>
            {open ? <Sash axis="y" value={height} set={setHeight} min={sizes.terminal.min} max={sizes.terminal.max} invert className="-top-[10px]" color="rgba(30,90,168,0.9)" /> : null}
        </motion.section>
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
        <aside className="relative flex h-full flex-col" style={{ width, background: c.sand, ...vars({ "--hover": "rgba(251,246,234,0.62)" }) }} aria-label="Workspace tools">
            <div className="flex h-[60px] shrink-0 items-center pl-6 pr-3">
                <div className="flex h-9 items-stretch gap-5" role="tablist" aria-label="Tools">
                    {tabs.map((tab) => {
                        const active = tab.id === sideTab;
                        return (
                            <span key={tab.id} className="relative flex">
                                <button
                                    type="button"
                                    role="tab"
                                    aria-selected={active}
                                    data-shot={tab.id}
                                    onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))}
                                    className={`flex items-center gap-1.5 rounded-[6px] text-[14.5px] font-medium hover:text-[color:var(--navy)] ${ring}`}
                                    style={{ color: active ? c.navy : c.inkSoft }}
                                >
                                    {tab.label}
                                    {tab.count ? (
                                        <span className="text-[13px] font-normal tabular-nums" style={{ color: c.inkSoft }}>
                                            {tab.count}
                                        </span>
                                    ) : null}
                                </button>
                                {active ? <span className="pointer-events-none absolute inset-x-0 bottom-0 h-[2px] rounded-full" style={{ background: c.navy }} /> : null}
                            </span>
                        );
                    })}
                </div>
                <IconButton label="Hide tools (Cmd-Alt-B)" onClick={fold} className="ml-auto">
                    <PanelRight size={16} strokeWidth={1.75} />
                </IconButton>
            </div>
            <div className="flex min-h-0 flex-1 flex-col">
                {sideTab === "changes" ? <ChangesBody /> : null}
                {sideTab === "files" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-3">
                        <Tree nodes={fileTree} depth={0} />
                    </div>
                ) : null}
                {sideTab === "checks" ? <ChecksBody /> : null}
                {sideTab === "search" ? <SearchBody /> : null}
            </div>
            <TerminalCard open={terminalOpen} setOpen={setTerminalOpen} height={terminalHeight} setHeight={setTerminalHeight} />
            <Sash axis="x" value={width} set={setWidth} min={sizes.tools.min} max={sizes.tools.max} invert className="-left-[4px]" color="rgba(30,90,168,0.9)" />
        </aside>
    );
}

// The window --------------------------------------------------------------------------------

export default function Riviera() {
    const { center, activeFile } = useIde();
    const { sidebarOpen, setSidebarOpen, toolsOpen, setToolsOpen, terminalOpen, setTerminalOpen } = usePanels();
    const [sidebarWidth, setSidebarWidth] = useStored("v09.sidebar", sizes.sidebar.initial);
    const [toolsWidth, setToolsWidth] = useStored("v09.tools", sizes.tools.initial);
    const [terminalHeight, setTerminalHeight] = useStored("v09.terminal", sizes.terminal.initial);
    const file = center === "code" ? activeFile : null;

    // The width of the page, to hang the line numbers of the editor in its margin.
    const mainRef = useRef<HTMLElement>(null);
    const [pageWidth, setPageWidth] = useState(COLUMN + PAGE_PAD * 2);
    useEffect(() => {
        const element = mainRef.current;
        if (!element) return;
        const observer = new ResizeObserver(([entry]) => setPageWidth(entry.contentRect.width));
        observer.observe(element);
        return () => observer.disconnect();
    }, []);
    const gutter = Math.max(PAGE_PAD, Math.round((pageWidth - COLUMN) / 2));

    return (
        <div className="flex h-[100dvh] min-w-[1180px] overflow-hidden font-dm-sans text-[14px]" style={{ background: c.cream, color: c.navy, ...pageVars }}>
            <AnimatePresence initial={false}>
                {sidebarOpen ? (
                    <Fold key="sidebar">
                        <Sidebar width={sidebarWidth} setWidth={setSidebarWidth} fold={() => setSidebarOpen(false)} />
                    </Fold>
                ) : null}
            </AnimatePresence>
            <main ref={mainRef} className="relative flex min-w-0 flex-1 flex-col" style={{ background: c.cream }}>
                {sidebarOpen ? null : (
                    <div className="absolute left-5 top-3 z-20 flex h-7 items-center gap-3">
                        <TrafficLights />
                        <IconButton label="Show workspaces (Cmd-B)" onClick={() => setSidebarOpen(true)}>
                            <PanelLeft size={16} strokeWidth={1.75} />
                        </IconButton>
                    </div>
                )}
                {toolsOpen ? null : (
                    <div className="absolute right-3 top-4 z-20">
                        <IconButton label="Show tools (Cmd-Alt-B)" onClick={() => setToolsOpen(true)}>
                            <PanelRight size={16} strokeWidth={1.75} />
                        </IconButton>
                    </div>
                )}
                <Header />
                {file ? (
                    <Editor path={file} gutter={gutter} />
                ) : (
                    <>
                        <ChatView />
                        <Composer />
                    </>
                )}
            </main>
            <AnimatePresence initial={false}>
                {toolsOpen ? (
                    <Fold key="tools">
                        <Tools width={toolsWidth} setWidth={setToolsWidth} fold={() => setToolsOpen(false)} terminalOpen={terminalOpen} setTerminalOpen={setTerminalOpen} terminalHeight={terminalHeight} setTerminalHeight={setTerminalHeight} />
                    </Fold>
                ) : null}
            </AnimatePresence>
        </div>
    );
}
