"use client";

import { useEffect, useRef, useState, type CSSProperties, type ReactNode } from "react";
import { AnimatePresence, MotionConfig, motion } from "framer-motion";
import { ArrowLeft, ArrowUp, Check, ChevronDown, ChevronLeft, ChevronRight, CodeXml, File as FileGlyph, Folder, FolderOpen, GitBranch, GitPullRequest, Mic, PanelLeft, PanelRight, Paperclip, Plus, Search, X } from "lucide-react";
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
    terminals,
    workspaces,
    type AgentState,
    type ChatBlock,
    type ChatMessage,
    type Check as CheckRun,
    type DiffLine,
    type TermLine,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import type { Syntax } from "../shared/highlight";
import { useIde, type SideTab } from "../shared/ide-state";
import { Sash, usePanels, useStored } from "../shared/kit";
import { CodeLine, CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeChrome } from "../shared/parts";

// Velvet. Aubergine and rose, with a serif voice.
// The one memorable thing: what you say is set large in Instrument Serif, like a pull quote, under a serif headline.
// Everything else is quiet sans on deep plum. Each color has one job:
// rose is you (your words, your actions, what you selected), gold is an agent that waits for you,
// foam is good news, love is bad news, iris is a machine that is not Home Mac.

const p = {
    base: "#191724", // the window, and the wells that hold code
    surface: "#1F1D2E", // the cards: tools, composer, editor
    overlay: "#26233A", // selected pills and rows, menus
    text: "#E0DEF4",
    soft: "#BEBAD6", // names that are not selected
    subtle: "#938FAE", // secondary text
    muted: "#6E6A86", // line numbers and marks, never a sentence
    voice: "#F2DAD8", // your words: white with rose in it
    rose: "#EBBCBA",
    gold: "#F6C177",
    iris: "#C4A7E7",
    foam: "#9DD4CC",
    love: "#EB6F92",
};

const syntax: Syntax = "rose-pine";

// Hover and focus colors go through CSS variables, so Tailwind classes can read the palette.
const vars = {
    "--text": p.text,
    "--soft": p.soft,
    "--subtle": p.subtle,
    "--rose": p.rose,
    "--overlay": p.overlay,
    "--hover": "rgba(224, 222, 244, 0.05)",
    "--hover-strong": "rgba(224, 222, 244, 0.09)",
    "--rose-hover": "#F2CECC",
    "--add": "rgba(157, 212, 204, 0.09)",
    "--add-strong": "rgba(157, 212, 204, 0.16)",
    "--del": "rgba(235, 111, 146, 0.10)",
    "--del-strong": "rgba(235, 111, 146, 0.17)",
    "--sb-thumb": "rgba(147, 143, 174, 0.22)",
    "--selection": "rgba(235, 188, 186, 0.28)",
} as CSSProperties;

// Shadows carry the aubergine of the window, never grey.
const shadow = {
    card: "0 0 0 1px rgba(224, 222, 244, 0.035), 0 24px 48px -28px rgba(8, 6, 18, 0.9)",
    menu: "0 0 0 1px rgba(224, 222, 244, 0.06), 0 20px 48px -12px rgba(8, 6, 18, 0.75)",
    composer: "0 0 0 1px rgba(224, 222, 244, 0.045), 0 18px 40px -22px rgba(8, 6, 18, 0.9)",
};

const codeChrome: CodeChrome = {
    gutter: p.muted,
    gutterActive: p.soft,
    activeLine: "rgba(224, 222, 244, 0.04)",
    flash: "rgba(235, 188, 186, 0.24)",
    link: p.rose,
    hoverBg: p.overlay,
    hoverBorder: "rgba(224, 222, 244, 0.08)",
    hoverFg: p.text,
};

const sizes = {
    sidebar: { initial: 268, min: 232, max: 360 },
    tools: { initial: 452, min: 372, max: 720 },
    terminal: { initial: 236, min: 128, max: 520 },
};

const ring = "focus-visible:[outline:2px_solid_var(--rose)] focus-visible:[outline-offset:2px]";
// The text column: 560 pixels of text, which is about 72 characters of chat prose.
const column = "mx-auto w-full max-w-[608px] px-6";
const sashColor = "rgba(235, 188, 186, 0.5)";
const fadeBottom = "[mask-image:linear-gradient(to_bottom,#000_calc(100%-24px),transparent)]";

// Small parts -------------------------------------------------------------------------------

/** The state of an agent as one small dot. Gold only when it waits for you; nothing at all when it rests. */
function AgentMark({ state }: { state: AgentState }) {
    if (state === "idle") return null;
    const label = agentStateLabels[state];
    if (state === "needs-you") {
        return <span role="img" aria-label={label} title={label} className="size-2 rounded-full" style={{ background: p.gold, boxShadow: "0 0 0 3px rgba(246, 193, 119, 0.16)" }} />;
    }
    if (state === "working") {
        return <span role="img" aria-label={label} title={label} className="ide-pulse size-[7px] rounded-full" style={{ background: p.subtle }} />;
    }
    return <span role="img" aria-label={label} title={label} className="size-[7px] rounded-full" style={{ background: state === "error" ? p.love : p.text }} />;
}

/** Lines added and removed. Quiet in lists; colored only next to the diff itself. */
function Counts({ added, removed, colored = false, className = "" }: { added: number; removed: number; colored?: boolean; className?: string }) {
    return (
        <span className={`shrink-0 whitespace-nowrap tabular-nums ${className}`}>
            <span style={{ color: colored ? p.foam : undefined }}>+{compact(added)}</span>
            <span className="ml-1.5" style={{ color: colored ? p.love : undefined }}>
                {"−"}
                {compact(removed)}
            </span>
        </span>
    );
}

function IconButton({ label, onClick, disabled = false, children, className = "" }: { label: string; onClick?: () => void; disabled?: boolean; children: ReactNode; className?: string }) {
    return (
        <button
            type="button"
            aria-label={label}
            title={label}
            onClick={onClick}
            disabled={disabled}
            className={`flex size-[30px] shrink-0 items-center justify-center rounded-[10px] text-[var(--subtle)] transition-colors duration-150 hover:bg-[var(--hover)] hover:text-[var(--text)] disabled:opacity-35 disabled:hover:bg-transparent disabled:hover:text-[var(--subtle)] ${ring} ${className}`}
        >
            {children}
        </button>
    );
}

/** A pill tab: the selected one sits on a soft raised tone, the others are only words. */
function Pill({ selected, onClick, children, shot, title }: { selected: boolean; onClick: () => void; children: ReactNode; shot?: string; title?: string }) {
    return (
        <button
            type="button"
            role="tab"
            aria-selected={selected}
            data-shot={shot}
            title={title}
            onClick={onClick}
            className={`flex h-[30px] shrink-0 items-center gap-2 rounded-full px-3 text-[13.5px] transition-colors duration-150 ${ring} ${selected ? "text-[var(--text)]" : "text-[var(--subtle)] hover:bg-[var(--hover)] hover:text-[var(--text)]"}`}
            style={{ background: selected ? p.overlay : undefined }}
        >
            {children}
        </button>
    );
}

function Kbd({ children }: { children: ReactNode }) {
    return (
        <kbd className="inline-flex h-[20px] min-w-[20px] items-center justify-center rounded-[6px] px-1 font-instrument-sans text-[12px]" style={{ background: p.overlay, color: p.soft }}>
            {children}
        </kbd>
    );
}

// The window chrome -------------------------------------------------------------------------

function WindowControls({ sidebarOpen, toggleSidebar }: { sidebarOpen: boolean; toggleSidebar: () => void }) {
    return (
        <div className="absolute left-5 top-[14px] z-20 flex h-[30px] items-center gap-4">
            <span className="flex items-center gap-2" aria-hidden>
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
            </span>
            <IconButton label={sidebarOpen ? "Hide workspaces (Cmd-B)" : "Show workspaces (Cmd-B)"} onClick={toggleSidebar}>
                <PanelLeft size={16} strokeWidth={1.6} />
            </IconButton>
        </div>
    );
}

// Left: workspaces ---------------------------------------------------------------------------

function Sidebar({ width, setWidth }: { width: number; setWidth: (value: number) => void }) {
    const { workspace, selectWorkspace } = useIde();
    const [folded, setFolded] = useState<Set<string>>(() => new Set(["done"]));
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
            <div className="flex h-[58px] shrink-0 items-start justify-end pr-3 pt-[14px]">
                <IconButton label="New workspace (Cmd-N)">
                    <Plus size={16} strokeWidth={1.6} />
                </IconButton>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !folded.has(group.id);
                    return (
                        <section key={group.id} className="mt-5 first:mt-0">
                            <button
                                type="button"
                                onClick={() => fold(group.id)}
                                aria-expanded={open}
                                className={`group flex h-8 w-full items-center gap-2 rounded-[10px] pl-3 pr-2.5 text-left text-[12.5px] font-medium text-[var(--subtle)] transition-colors duration-150 hover:text-[var(--text)] ${ring}`}
                            >
                                {group.label}
                                <span className="font-normal tabular-nums" style={{ color: p.muted }}>
                                    {rows.length}
                                </span>
                                <ChevronRight size={14} strokeWidth={1.6} className={`ml-auto transition-[transform,opacity] duration-150 ${open ? "rotate-90 opacity-0 group-hover:opacity-100 group-focus-visible:opacity-100" : ""}`} />
                            </button>
                            {open
                                ? rows.map((row) => {
                                      const selected = row.id === workspace.id;
                                      const speaks = row.agent === "needs-you" || row.agent === "error" || row.agent === "unread";
                                      return (
                                          <button
                                              key={row.id}
                                              type="button"
                                              onClick={() => selectWorkspace(row.id)}
                                              aria-current={selected ? "true" : undefined}
                                              className={`flex w-full gap-2.5 rounded-[12px] py-2 pl-3 pr-2.5 text-left transition-colors duration-150 ${ring} ${selected ? "" : "hover:bg-[var(--hover)]"}`}
                                              style={{ background: selected ? p.overlay : undefined }}
                                          >
                                              <span className="flex h-5 w-2 shrink-0 items-center justify-center">
                                                  <AgentMark state={row.agent} />
                                              </span>
                                              <span className="min-w-0 flex-1">
                                                  <span className="block truncate text-[14px] leading-5" style={{ color: selected || speaks ? p.text : p.soft, fontWeight: speaks ? 500 : 400 }}>
                                                      {row.title}
                                                  </span>
                                                  <span className="mt-0.5 flex items-baseline gap-2.5 text-[12.5px] leading-[18px]" style={{ color: p.subtle }}>
                                                      {row.host !== "home" ? (
                                                          <span className="shrink-0" style={{ color: p.iris }}>
                                                              {hosts[row.host].name}
                                                          </span>
                                                      ) : null}
                                                      <span className="min-w-0 flex-1 overflow-hidden whitespace-nowrap [mask-image:linear-gradient(to_right,#000_calc(100%-24px),transparent)]">{row.preview}</span>
                                                      <Counts added={row.added} removed={row.removed} className="text-[12px]" />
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
            <div className="flex h-[56px] shrink-0 items-center gap-2.5 pl-5 pr-4">
                <span className="flex size-[26px] shrink-0 items-center justify-center rounded-[9px] font-instrument-serif text-[17px] leading-none" style={{ background: p.overlay, color: p.voice }} aria-hidden>
                    {org.initial}
                </span>
                <span className="min-w-0 flex-1 truncate text-[13.5px]" style={{ color: p.soft }}>
                    {org.name}
                </span>
                <span className="text-[12.5px] tabular-nums" style={{ color: p.subtle }} title={`${org.account}, 5-hour window`}>
                    {org.usage}% used
                </span>
            </div>
            <Sash axis="x" value={width} set={setWidth} min={sizes.sidebar.min} max={sizes.sidebar.max} className="-right-[4px]" color={sashColor} />
        </aside>
    );
}

// Center: the masthead -----------------------------------------------------------------------

/** An open file among the chat pills. Its mark turns into a close button under the pointer, as a Safari tab does. */
function FileTab({ path, active }: { path: string; active: boolean }) {
    const { openFile, closeFile } = useIde();
    const ref = useRef<HTMLSpanElement>(null);
    useEffect(() => {
        if (active) ref.current?.scrollIntoView({ block: "nearest", inline: "nearest" });
    }, [active]);
    return (
        <span ref={ref} className={`group/tab relative flex h-[30px] shrink-0 items-center rounded-full transition-colors duration-150 ${active ? "" : "hover:bg-[var(--hover)]"}`} style={{ background: active ? p.overlay : undefined }}>
            <button
                type="button"
                role="tab"
                aria-selected={active}
                onClick={() => openFile(path)}
                title={path}
                className={`flex h-full items-center gap-2 rounded-full pl-3 pr-3.5 text-[13.5px] transition-colors duration-150 ${ring} ${active ? "text-[var(--text)]" : "text-[var(--subtle)] group-hover/tab:text-[var(--text)]"}`}
            >
                <CodeXml size={14} strokeWidth={1.6} className={active ? "opacity-0" : "transition-opacity duration-150 group-focus-within/tab:opacity-0 group-hover/tab:opacity-0"} />
                {baseName(path)}
            </button>
            <button
                type="button"
                onClick={() => closeFile(path)}
                aria-label={`Close ${baseName(path)}`}
                title="Close"
                className={`absolute left-[7px] flex size-6 items-center justify-center rounded-full text-[var(--subtle)] transition-[color,background-color,opacity] duration-150 hover:bg-[var(--hover-strong)] hover:text-[var(--text)] ${ring} ${active ? "" : "opacity-0 focus-visible:opacity-100 group-hover/tab:opacity-100"}`}
            >
                <X size={13} strokeWidth={1.8} />
            </button>
        </span>
    );
}

/** The headline of the workspace, its byline, and one row of pills: the chats, then the open files. It shares the column of the conversation. */
function Masthead({ clearOfLights }: { clearOfLights: boolean }) {
    const { workspace, chats, chat, selectChat, newChat, center, activeFile, openFiles } = useIde();
    const showingCode = center === "code" && activeFile !== null;
    const host = hosts[workspace.host];
    return (
        <header className={`shrink-0 ${clearOfLights ? "" : "@max-[920px]/main:pt-9"}`}>
            <div className={`${column} pt-[14px]`}>
                <h1 className="truncate font-instrument-serif text-[32px] leading-[38px] tracking-[-0.005em]" style={{ color: p.text }}>
                    {workspace.title}
                </h1>
                <div className="mt-0.5 flex h-6 items-center gap-4 text-[13px]" style={{ color: p.subtle }}>
                    <span className="flex min-w-0 items-center gap-1.5">
                        <GitBranch size={13} strokeWidth={1.6} className="shrink-0" />
                        <span className="truncate">{workspace.branch}</span>
                    </span>
                    <Counts added={workspace.added} removed={workspace.removed} />
                    {workspace.host !== "home" ? (
                        <span className="shrink-0" style={{ color: p.iris }}>
                            {host.name}
                        </span>
                    ) : null}
                    <button type="button" className={`-mr-2.5 ml-auto flex h-7 shrink-0 items-center gap-1.5 rounded-full px-2.5 text-[var(--subtle)] transition-colors duration-150 hover:bg-[var(--hover)] hover:text-[var(--text)] ${ring}`}>
                        <GitPullRequest size={14} strokeWidth={1.6} />
                        {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                    </button>
                </div>
                <div className="-mx-4 mt-3 flex items-center gap-1 overflow-x-auto px-1 py-1 [scrollbar-width:none]" role="tablist" aria-label="Chats and open files">
                    {chats.map((item) => (
                        <Pill key={item.id} selected={!showingCode && item.id === chat.id} onClick={() => selectChat(item.id)}>
                            {item.state === "idle" ? null : <AgentMark state={item.state} />}
                            {item.title}
                        </Pill>
                    ))}
                    <IconButton label="New chat" onClick={newChat} className="!rounded-full">
                        <Plus size={15} strokeWidth={1.6} />
                    </IconButton>
                    {openFiles.length ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1 pl-4">
                            {openFiles.map((path) => (
                                <FileTab key={path} path={path} active={showingCode && path === activeFile} />
                            ))}
                        </span>
                    ) : null}
                </div>
            </div>
        </header>
    );
}

// Center: the conversation -------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-8 items-center gap-3 px-2.5 text-[13.5px]">
            <span className="w-[62px] shrink-0" style={{ color: p.subtle }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} title={`Open ${call.path}`} className={`min-w-0 truncate rounded-[4px] text-[var(--soft)] underline decoration-transparent underline-offset-4 transition-colors duration-150 hover:text-[var(--text)] hover:decoration-[var(--rose)] ${ring}`}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="min-w-0 truncate font-jetbrains text-[12.5px]" style={{ color: p.soft }}>
                    {call.kind === "search" ? call.query : call.kind === "app" ? call.target : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: p.subtle }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} /> : null}
                {call.kind === "bash" ? (
                    <span style={{ color: call.ok ? undefined : p.love }}>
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
        <div className="-mx-2.5 rounded-[14px] transition-colors duration-150" style={{ background: open ? p.surface : "transparent" }}>
            <button
                type="button"
                onClick={() => toggleTools(id)}
                aria-expanded={open}
                className={`flex h-9 w-full items-center gap-2 rounded-[14px] px-2.5 text-left text-[14px] text-[var(--subtle)] transition-colors duration-150 hover:text-[var(--text)] ${open ? "" : "hover:bg-[var(--hover)]"} ${ring}`}
            >
                <ChevronRight size={15} strokeWidth={1.6} className={`shrink-0 transition-transform duration-150 ${open ? "rotate-90" : ""}`} />
                {block.summary}
                {only && only.kind === "bash" ? (
                    <span className="ml-auto flex shrink-0 items-center gap-1.5 text-[13px]" style={{ color: only.ok ? p.subtle : p.love }}>
                        {only.ok ? <Check size={14} strokeWidth={2} style={{ color: p.foam }} /> : <X size={14} strokeWidth={2} />}
                        {only.result}
                    </span>
                ) : null}
            </button>
            <AnimatePresence initial={false}>
                {open ? (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.16, ease: "easeOut" }} className="overflow-hidden">
                        <div className="pb-1.5">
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

/** The one place where an agent waits for you: gold until you answer, then it goes quiet. */
function Approval({ block }: { block: Extract<ChatBlock, { type: "approval" }> }) {
    const { approval, answerApproval } = useIde();
    const pending = approval === "pending";
    const host = hosts[block.host];
    return (
        <div
            className="rounded-[18px] p-1.5 transition-shadow duration-200"
            style={{
                background: p.surface,
                boxShadow: pending ? "0 0 0 1px rgba(246, 193, 119, 0.3), 0 20px 44px -26px rgba(246, 193, 119, 0.22)" : shadow.card,
            }}
        >
            <div className="flex h-10 items-center gap-2.5 px-3 text-[14px]" style={{ color: p.soft }}>
                <span className="size-2 shrink-0 rounded-full" style={{ background: pending ? p.gold : p.muted }} aria-hidden />
                <span>
                    {block.title} on <span style={{ color: p.text }}>{host.name}</span>
                </span>
            </div>
            <div className="overflow-x-auto rounded-[12px] px-4 py-3 font-jetbrains text-[13px] leading-[22px]" style={{ background: p.base, color: p.text }}>
                <span className="select-none" style={{ color: p.muted }}>
                    ${" "}
                </span>
                <span className="whitespace-pre">{block.command}</span>
            </div>
            {pending ? (
                <div className="flex items-center gap-2 px-1.5 pb-1.5 pt-3">
                    <button type="button" onClick={() => answerApproval("allowed")} className={`h-9 rounded-full px-5 text-[14px] font-semibold transition-colors duration-150 hover:bg-[var(--rose-hover)] ${ring}`} style={{ background: p.rose, color: p.base }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className={`h-9 rounded-full bg-[var(--overlay)] px-4 text-[14px] text-[var(--text)] transition-colors duration-150 hover:bg-[#2E2A45] ${ring}`}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className={`h-9 rounded-full px-4 text-[14px] text-[var(--subtle)] transition-colors duration-150 hover:bg-[var(--hover)] hover:text-[var(--text)] ${ring}`}>
                        Deny
                    </button>
                </div>
            ) : (
                <div className="flex h-[54px] items-center gap-2 px-3 text-[14px]" style={{ color: approval === "denied" ? p.love : p.soft }} role="status">
                    {approval === "denied" ? <X size={15} strokeWidth={2} /> : <Check size={15} strokeWidth={2} style={{ color: p.foam }} />}
                    {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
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
                className="space-y-3 text-pretty text-[16px] leading-[1.7]"
                codeClassName="rounded-[6px] bg-[var(--overlay)] px-[5px] py-[2px] font-jetbrains text-[0.84em] text-[var(--text)]"
                linkClassName={`rounded-[4px] font-medium text-[var(--text)] underline decoration-[rgba(235,188,186,0.5)] decoration-1 underline-offset-[5px] transition-colors duration-150 hover:text-[var(--rose)] hover:decoration-[var(--rose)] ${ring}`}
                boldClassName="font-semibold"
                bulletClassName="text-[var(--subtle)]"
                listClassName="space-y-2"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <p className="max-w-[500px] text-pretty text-[14px] leading-[1.6]" style={{ color: p.subtle }}>
                <span style={{ color: p.soft }}>Thought for {block.seconds}s.</span> {block.text}
            </p>
        );
    }
    if (block.type === "tools") return <ToolGroup block={block} id={id} />;
    return <Approval block={block} />;
}

function Message({ message, model, first }: { message: ChatMessage; model: string; first: boolean }) {
    if (message.role === "user") {
        return (
            <article className={first ? "" : "mt-14"} aria-label={`You, ${message.time}`}>
                {message.blocks.map((block, index) =>
                    block.type === "text" ? (
                        <RichText
                            key={index}
                            text={block.text}
                            className="text-balance font-instrument-serif text-[26px] leading-[1.24] tracking-[-0.003em]"
                            codeClassName="rounded-[6px] bg-[var(--overlay)] px-[6px] py-[2px] font-jetbrains text-[0.62em]"
                        />
                    ) : null,
                )}
                <div className="mt-2.5 text-[12.5px] tabular-nums" style={{ color: p.subtle }}>
                    {message.time === "now" ? "Just now" : message.time}
                </div>
            </article>
        );
    }
    return (
        <article className={first ? "" : "mt-7"} style={{ color: p.text }}>
            <div className="space-y-4">
                {message.blocks.map((block, index) => (
                    <Block key={index} block={block} id={`${message.id}-${index}`} />
                ))}
            </div>
            <div className="mt-4 text-[12.5px] tabular-nums" style={{ color: p.subtle }}>
                {model}, {message.time}
                {message.seconds ? `, ${message.seconds}s` : ""}
            </div>
        </article>
    );
}

function Conversation() {
    const { chat, workspace } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    const host = hosts[workspace.host];
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto [mask-image:linear-gradient(to_bottom,transparent,#000_28px,#000_calc(100%-28px),transparent)]">
            <div className={`${column} flex min-h-full flex-col pb-9 pt-9`} style={{ color: p.voice }}>
                {chat.messages.length === 0 ? (
                    <div className="my-auto pb-16">
                        <h2 className="font-instrument-serif text-[34px] leading-[1.15]">What would you like to change?</h2>
                        <p className="mt-3 max-w-[460px] text-pretty text-[16px] leading-[1.7]" style={{ color: p.subtle }}>
                            This chat starts fresh in {workspace.title}, on {host.name}. Ask for a change, or type @ to point at a file.
                        </p>
                    </div>
                ) : null}
                {chat.messages.map((message, index) => (
                    <Message key={message.id} message={message} model={chat.model} first={index === 0} />
                ))}
                {chat.state === "working" ? (
                    <div className="mt-7 flex items-center gap-2.5 text-[14px]" style={{ color: p.subtle }} role="status">
                        <span className="ide-pulse size-2 rounded-full" style={{ background: p.rose }} aria-hidden />
                        {chat.model} is working
                    </div>
                ) : null}
            </div>
        </div>
    );
}

// Center: the composer -----------------------------------------------------------------------

function Menu({ label, className, children }: { label: string; className: string; children: ReactNode }) {
    return (
        <motion.div
            role="menu"
            aria-label={label}
            initial={{ opacity: 0, y: 6, scale: 0.98 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            exit={{ opacity: 0, y: 4, scale: 0.98 }}
            transition={{ duration: 0.14, ease: "easeOut" }}
            className={`absolute bottom-[calc(100%+10px)] left-0 z-40 origin-bottom-left rounded-[16px] p-1.5 ${className}`}
            style={{ background: p.overlay, boxShadow: shadow.menu }}
        >
            {children}
        </motion.div>
    );
}

function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: ReactNode }) {
    return (
        <button
            type="button"
            role="menuitemradio"
            aria-checked={selected}
            onClick={onClick}
            className={`flex h-9 w-full items-center gap-2 rounded-[10px] pl-2 pr-3 text-left text-[14px] transition-colors duration-100 hover:bg-[var(--hover-strong)] ${ring}`}
            style={{ color: selected ? p.text : p.soft }}
        >
            <span className="flex w-5 shrink-0 justify-center">{selected ? <Check size={15} strokeWidth={2} style={{ color: p.rose }} /> : null}</span>
            {children}
        </button>
    );
}

function PickerButton({ open, onClick, shot, label, children }: { open: boolean; onClick: () => void; shot?: string; label: string; children: ReactNode }) {
    return (
        <button
            type="button"
            data-shot={shot}
            aria-haspopup="menu"
            aria-expanded={open}
            aria-label={label}
            onClick={onClick}
            className={`flex h-[30px] items-center gap-1 rounded-full pl-2.5 pr-2 text-[13.5px] transition-colors duration-150 hover:bg-[var(--hover)] hover:text-[var(--text)] ${ring} ${open ? "bg-[var(--hover)] text-[var(--text)]" : "text-[var(--soft)]"}`}
        >
            {children}
            <ChevronDown size={14} strokeWidth={1.6} style={{ color: p.subtle }} />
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
        <div className="shrink-0 pb-5">
            <div className={column}>
                <div className="group relative -mx-4">
                    {/* The only glow in the window: a little rose light under the place where you write. */}
                    <div aria-hidden className="pointer-events-none absolute -inset-x-5 -bottom-6 top-3 rounded-[44px] blur-[34px]" style={{ background: "rgba(235, 188, 186, 0.08)" }} />
                    <div className="relative rounded-[20px]" style={{ background: p.surface, boxShadow: shadow.composer }}>
                        <span aria-hidden className="pointer-events-none absolute inset-0 rounded-[20px] opacity-0 transition-opacity duration-150 group-focus-within:opacity-100" style={{ boxShadow: "inset 0 0 0 1px rgba(235, 188, 186, 0.32)" }} />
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
                            className="block w-full resize-none bg-transparent px-4 pt-3.5 text-[16px] leading-[26px] outline-none placeholder:text-[var(--subtle)]"
                            style={{ color: p.text }}
                        />
                        <div ref={ref} className="flex items-center gap-0.5 px-1.5 pb-1.5 pt-1.5">
                            <span className="relative">
                                <PickerButton open={menu === "model"} onClick={() => setMenu(menu === "model" ? null : "model")} shot="model" label={`Model: ${model.name}`}>
                                    {model.name}
                                </PickerButton>
                                <AnimatePresence>
                                    {menu === "model" ? (
                                        <Menu label="Model" className="w-[372px]">
                                            {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                                                <div key={agent} className={index > 0 ? "mt-1.5" : ""}>
                                                    <div className="px-3 pb-1 pt-2 text-[12.5px]" style={{ color: p.subtle }}>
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
                                                                <span className="ml-auto truncate pl-3 text-[12.5px]" style={{ color: p.subtle }}>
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
                                <PickerButton open={menu === "effort"} onClick={() => setMenu(menu === "effort" ? null : "effort")} label={`Effort: ${effort}`}>
                                    {effort}
                                </PickerButton>
                                <AnimatePresence>
                                    {menu === "effort" ? (
                                        <Menu label="Effort" className="w-[188px]">
                                            <div className="px-3 pb-1 pt-2 text-[12.5px]" style={{ color: p.subtle }}>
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
                            <IconButton label="Attach a file" className="!rounded-full">
                                <Paperclip size={15} strokeWidth={1.6} />
                            </IconButton>
                            <span className="ml-auto mr-2 text-[12.5px]" style={{ color: p.subtle }}>
                                Runs on {host.name}
                            </span>
                            <IconButton label="Dictate" className="!rounded-full">
                                <Mic size={15} strokeWidth={1.6} />
                            </IconButton>
                            <button
                                type="button"
                                onClick={send}
                                disabled={!ready}
                                aria-label="Send"
                                title="Send (Enter)"
                                className={`ml-1 flex size-8 shrink-0 items-center justify-center rounded-full transition-colors duration-150 ${ring} ${ready ? "hover:bg-[var(--rose-hover)]" : ""}`}
                                style={{ background: ready ? p.rose : p.overlay, color: ready ? p.base : p.subtle }}
                            >
                                <ArrowUp size={16} strokeWidth={2} />
                            </button>
                        </div>
                    </div>
                </div>
            </div>
        </div>
    );
}

// Center: a file -----------------------------------------------------------------------------

function Editor({ path }: { path: string }) {
    const { chat, selectChat, canGoBack, goBack } = useIde();
    const parts = path.split("/");
    return (
        <div className="min-h-0 flex-1 px-2 pb-3 pt-2">
            <div className="flex h-full flex-col rounded-[18px] p-1.5" style={{ background: p.surface, boxShadow: shadow.card }}>
                <div className="flex h-10 shrink-0 items-center gap-1 pl-1 pr-3.5 text-[13px]" style={{ color: p.subtle }}>
                    <button
                        type="button"
                        onClick={() => selectChat(chat.id)}
                        className={`mr-1 flex h-[30px] shrink-0 items-center gap-1.5 rounded-full pl-2.5 pr-3.5 text-[13.5px] font-medium transition-colors duration-150 hover:bg-[rgba(235,188,186,0.2)] ${ring}`}
                        style={{ background: "rgba(235, 188, 186, 0.12)", color: p.rose }}
                    >
                        <ArrowLeft size={15} strokeWidth={1.8} />
                        Back to chat
                    </button>
                    <IconButton label="Go back to where you were" onClick={goBack} disabled={!canGoBack}>
                        <ChevronLeft size={16} strokeWidth={1.6} />
                    </IconButton>
                    <span className="flex min-w-0 items-center gap-1.5 overflow-hidden whitespace-nowrap pl-1">
                        {parts.map((part, index) => {
                            const last = index === parts.length - 1;
                            return (
                                <span key={index} className="flex shrink-0 items-center gap-1.5">
                                    <span style={{ color: last ? p.text : undefined }}>{part}</span>
                                    {last ? null : <span style={{ color: p.muted }}>/</span>}
                                </span>
                            );
                        })}
                    </span>
                    <span className="ml-auto flex shrink-0 items-center gap-2 pl-4 text-[12.5px] @max-[720px]/main:hidden">
                        <Kbd>{"⌘"}</Kbd>
                        click a name to open its definition
                    </span>
                </div>
                <div className="mt-1.5 min-h-0 flex-1 overflow-auto rounded-[12px]" style={{ background: p.base }}>
                    <CodeView path={path} syntax={syntax} chrome={codeChrome} className="font-jetbrains text-[13px] leading-[22px]" gutterWidth={60} padTop={14} />
                </div>
            </div>
        </div>
    );
}

// Right: the tools ---------------------------------------------------------------------------

/** "@@ -6,10 +6,14 @@ export type X = {" reads as its code part alone, or as "Line 5" when there is none. */
function hunkLabel(text: string): { code: string | null; line: string } {
    const match = text.match(/^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@\s*(.*)$/);
    if (!match) return { code: text, line: "" };
    return { code: match[2] || null, line: match[1] };
}

const diffRow: Record<Exclude<DiffLine["kind"], "hunk">, string> = {
    context: "hover:bg-[var(--hover)]",
    add: "bg-[var(--add)] hover:bg-[var(--add-strong)]",
    del: "bg-[var(--del)] hover:bg-[var(--del-strong)]",
};

function ChangesBody() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 pb-1.5">
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            aria-pressed={selected}
                            className={`flex h-9 w-full items-center gap-2.5 rounded-[12px] pl-3.5 pr-3.5 text-left text-[13.5px] transition-colors duration-150 ${ring} ${selected ? "" : "hover:bg-[var(--hover)]"}`}
                            style={{ background: selected ? p.overlay : undefined }}
                        >
                            <span className="shrink-0" style={{ color: selected ? p.text : p.soft }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: p.subtle }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} colored={selected} className="text-[12.5px] text-[var(--subtle)]" />
                        </button>
                    );
                })}
            </div>
            <div className="min-h-0 flex-1 overflow-hidden rounded-[12px]" style={{ background: p.base }}>
                <div className="h-full overflow-auto font-jetbrains text-[12.5px] leading-[22px] [mask-image:linear-gradient(to_right,#000_calc(100%-28px),transparent)]">
                    <div className="min-w-max pb-4 pt-1">
                        {change.diff.map((line, index) => {
                            if (line.kind === "hunk") {
                                const label = hunkLabel(line.text);
                                return (
                                    <div key={index} className="flex whitespace-pre pb-1.5 pt-3 opacity-70">
                                        <span className="w-[46px] shrink-0 select-none pr-3 text-right tabular-nums" style={{ color: p.muted }}>
                                            {label.code ? "" : label.line}
                                        </span>
                                        <span className="w-5 shrink-0" />
                                        <span style={{ color: p.subtle }}>{label.code ? <CodeLine text={label.code} path={change.path} syntax={syntax} /> : "New lines"}</span>
                                    </div>
                                );
                            }
                            return (
                                <button
                                    key={index}
                                    type="button"
                                    onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                    title={line.newLine ? `Open at line ${line.newLine}` : undefined}
                                    className={`flex w-full whitespace-pre text-left transition-colors duration-100 focus-visible:[outline:2px_solid_var(--rose)] focus-visible:[outline-offset:-2px] ${diffRow[line.kind]}`}
                                >
                                    <span className="w-[46px] shrink-0 select-none pr-3 text-right tabular-nums" style={{ color: p.muted }}>
                                        {line.newLine ?? line.oldLine ?? ""}
                                    </span>
                                    <span className="w-5 shrink-0 select-none" style={{ color: line.kind === "add" ? p.foam : p.love }}>
                                        {line.kind === "add" ? "+" : line.kind === "del" ? "−" : " "}
                                    </span>
                                    <span className="pr-5">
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

function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile, center } = useIde();
    return (
        <>
            {nodes.map((node) => {
                const open = expanded.has(node.path);
                const isDir = node.kind === "dir";
                const active = center === "code" && node.path === activeFile;
                return (
                    <div key={node.path}>
                        <button
                            type="button"
                            onClick={() => (isDir ? toggleFolder(node.path) : openFile(node.path))}
                            aria-expanded={isDir ? open : undefined}
                            className={`flex h-[30px] w-full items-center gap-2 rounded-[10px] pr-3.5 text-left text-[13.5px] transition-colors duration-150 ${ring} ${active ? "" : "hover:bg-[var(--hover)]"}`}
                            style={{ paddingLeft: 8 + depth * 14, background: active ? p.overlay : undefined, color: active || node.mark ? p.text : p.soft }}
                        >
                            <span className="flex w-3.5 shrink-0 justify-center" style={{ color: p.muted }}>
                                {isDir ? <ChevronRight size={14} strokeWidth={1.6} className={`transition-transform duration-150 ${open ? "rotate-90" : ""}`} /> : null}
                            </span>
                            <span className="flex shrink-0" style={{ color: isDir ? p.subtle : p.muted }}>
                                {isDir ? open ? <FolderOpen size={15} strokeWidth={1.5} /> : <Folder size={15} strokeWidth={1.5} /> : <FileGlyph size={15} strokeWidth={1.5} />}
                            </span>
                            <span className="truncate">{node.name}</span>
                            {node.mark ? <span className="ml-auto size-1.5 shrink-0 rounded-full" style={{ background: p.rose }} role="img" aria-label="Changed" title="Changed in this workspace" /> : null}
                        </button>
                        {isDir && open && node.children ? <Tree nodes={node.children} depth={depth + 1} /> : null}
                    </div>
                );
            })}
        </>
    );
}

function CheckMark({ state }: { state: CheckRun["state"] }) {
    if (state === "passed") return <Check size={15} strokeWidth={2} style={{ color: p.foam }} />;
    if (state === "failed") return <X size={15} strokeWidth={2} style={{ color: p.love }} />;
    if (state === "running") return <span className="ide-pulse size-2 rounded-full" style={{ background: p.text }} />;
    return <span className="h-px w-2.5 rounded-full" style={{ background: p.muted }} />;
}

function ChecksBody() {
    const passed = checks.filter((check) => check.state === "passed").length;
    const running = checks.filter((check) => check.state === "running").length;
    return (
        <div className="min-h-0 flex-1 overflow-y-auto">
            <p className="px-3.5 pb-2 pt-1.5 text-[13px]" style={{ color: p.subtle }}>
                {passed} of {checks.length} passed{running ? `, ${running} still running` : ""}
            </p>
            {checks.map((check) => (
                <div key={check.name} className="flex h-10 items-center gap-3 rounded-[12px] px-3.5 text-[14px] transition-colors duration-150 hover:bg-[var(--hover)]">
                    <span className="flex w-4 shrink-0 justify-center">
                        <CheckMark state={check.state} />
                    </span>
                    <span style={{ color: check.state === "skipped" ? p.subtle : check.state === "failed" ? p.love : p.text }}>{check.name}</span>
                    <span className="ml-auto text-[12.5px] tabular-nums" style={{ color: p.subtle }}>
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
            <label className="group relative flex h-10 shrink-0 items-center gap-2.5 rounded-[12px] px-3.5" style={{ background: p.base }}>
                <span aria-hidden className="pointer-events-none absolute inset-0 rounded-[12px] opacity-0 transition-opacity duration-150 group-focus-within:opacity-100" style={{ boxShadow: "inset 0 0 0 1px rgba(235, 188, 186, 0.36)" }} />
                <Search size={15} strokeWidth={1.6} style={{ color: p.subtle }} />
                <input
                    ref={inputRef}
                    value={query}
                    onChange={(event) => setQuery(event.target.value)}
                    placeholder="Search in all files"
                    aria-label="Search in all files"
                    className="min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[var(--subtle)]"
                    style={{ color: p.text }}
                />
            </label>
            <p className="shrink-0 px-3.5 pb-1 pt-3 text-[13px]" style={{ color: p.subtle }}>
                {results.length ? `${resultCount} results in ${results.length} files` : query.trim().length < 2 ? "Type two letters or more." : "Nothing matches that."}
            </p>
            <div className={`min-h-0 flex-1 overflow-y-auto pb-6 ${fadeBottom}`}>
                {results.map((file) => (
                    <section key={file.path} className="mt-3 first:mt-1">
                        <div className="flex h-8 items-baseline gap-2.5 px-3.5 pt-1.5 text-[13.5px]">
                            <span className="shrink-0" style={{ color: p.text }}>
                                {baseName(file.path)}
                            </span>
                            <span className="min-w-0 truncate text-[12.5px]" style={{ color: p.subtle }}>
                                {dirName(file.path)}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button
                                key={match.line}
                                type="button"
                                onClick={() => openFile(file.path, match.line)}
                                title={`Open at line ${match.line}`}
                                className={`flex h-[30px] w-full items-center gap-3.5 rounded-[10px] pl-3.5 pr-3.5 text-left transition-colors duration-150 hover:bg-[var(--hover)] ${ring}`}
                            >
                                <span className="w-5 shrink-0 text-right font-jetbrains text-[12px] tabular-nums" style={{ color: p.muted }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-jetbrains text-[12.5px]" style={{ color: p.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[4px] bg-[rgba(235,188,186,0.2)] px-[1px] text-[var(--rose-hover)]" />
                                </span>
                            </button>
                        ))}
                    </section>
                ))}
            </div>
        </div>
    );
}

// The terminal -------------------------------------------------------------------------------

const termColor: Record<TermLine["kind"], string> = { prompt: p.text, out: p.soft, ok: p.soft, err: p.love, dim: p.subtle, head: p.text };

/** A passed test keeps its words quiet: only the tick is colored, and the timing steps back. */
function TermText({ line }: { line: TermLine }) {
    const tick = line.kind === "ok" ? line.text.match(/^(\s*)(✔)(.*?)(\s\([\d.]+ms\))?$/) : null;
    if (tick) {
        return (
            <>
                {tick[1]}
                <span style={{ color: p.foam }}>{tick[2]}</span>
                {tick[3]}
                {tick[4] ? <span style={{ color: p.subtle }}>{tick[4]}</span> : null}
            </>
        );
    }
    if (line.kind === "ok") return <span style={{ color: p.foam }}>{line.text}</span>;
    return <>{line.text}</>;
}

function TerminalWell({ height, setHeight, hide }: { height: number; setHeight: (value: number) => void; hide: () => void }) {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const cwd = workspace.branch.split("/").pop() ?? workspace.branch;
    const prompt = (
        <>
            <span style={{ color: p.subtle }}>{cwd}</span>
            <span style={{ color: p.rose }}> {"❯"} </span>
        </>
    );
    return (
        <section className="relative mt-1.5 flex shrink-0 flex-col rounded-[12px]" style={{ height, background: p.base }} aria-label="Terminal">
            <div className="flex h-11 shrink-0 items-center gap-1 pl-1.5 pr-1.5" role="tablist" aria-label="Terminals">
                {terminals.map((item) => (
                    <Pill key={item.id} selected={item.id === terminal.id} onClick={() => setTerminalId(item.id)}>
                        {item.title}
                        <span style={{ color: item.host === "home" ? p.subtle : p.iris }}>{hosts[item.host].name}</span>
                    </Pill>
                ))}
                <IconButton label="Hide the terminal (Cmd-J)" onClick={hide} className="ml-auto">
                    <ChevronDown size={16} strokeWidth={1.6} />
                </IconButton>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-3.5 pt-0.5 font-jetbrains text-[12.5px] leading-[21px]">
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className="mt-2 whitespace-pre-wrap break-words first:mt-0">
                            {prompt}
                            <span style={{ color: termColor.prompt }}>{line.text}</span>
                        </div>
                    ) : (
                        <div key={index} className="min-h-[21px] whitespace-pre-wrap break-words" style={{ color: termColor[line.kind], fontWeight: line.kind === "head" ? 500 : 400 }}>
                            <TermText line={line} />
                        </div>
                    ),
                )}
                <div className="mt-2">
                    {prompt}
                    <span className="ide-caret inline-block h-[15px] w-[7px] translate-y-[3px] rounded-[1.5px]" style={{ background: p.rose }} />
                </div>
            </div>
            <Sash axis="y" value={height} set={setHeight} min={sizes.terminal.min} max={sizes.terminal.max} invert className="-top-[5px]" color={sashColor} />
        </section>
    );
}

function Tools({
    width,
    setWidth,
    hide,
    terminalOpen,
    setTerminalOpen,
    terminalHeight,
    setTerminalHeight,
}: {
    width: number;
    setWidth: (value: number) => void;
    hide: () => void;
    terminalOpen: boolean;
    setTerminalOpen: (open: boolean) => void;
    terminalHeight: number;
    setTerminalHeight: (value: number) => void;
}) {
    const { sideTab, setSideTab, openSearch } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    const tabs: { id: SideTab; label: string; count?: string; shot?: string }[] = [
        { id: "changes", label: "Changes", count: String(changes.length) },
        { id: "files", label: "Files", shot: "files" },
        { id: "checks", label: "Checks", count: `${passed}/${checks.length}`, shot: "checks" },
        { id: "search", label: "Search" },
    ];
    return (
        <aside className="relative shrink-0 py-3 pl-1 pr-3" style={{ width }} aria-label="Workspace tools">
            <div className="flex h-full flex-col rounded-[18px] p-1.5" style={{ background: p.surface, boxShadow: shadow.card }}>
                <div className="flex h-10 shrink-0 items-center gap-1 px-1" role="tablist" aria-label="Tools">
                    {tabs.map((tab) => (
                        <Pill key={tab.id} selected={tab.id === sideTab} onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))} shot={tab.shot}>
                            {tab.label}
                            {tab.count ? (
                                <span className="tabular-nums" style={{ color: p.subtle }}>
                                    {tab.count}
                                </span>
                            ) : null}
                        </Pill>
                    ))}
                    <IconButton label="Hide the tools (Cmd-Alt-B)" onClick={hide} className="ml-auto">
                        <PanelRight size={16} strokeWidth={1.6} />
                    </IconButton>
                </div>
                <div className="flex min-h-0 flex-1 flex-col pt-1.5">
                    {sideTab === "changes" ? <ChangesBody /> : null}
                    {sideTab === "files" ? (
                        <div className={`min-h-0 flex-1 overflow-y-auto pb-6 ${fadeBottom}`}>
                            <Tree nodes={fileTree} depth={0} />
                        </div>
                    ) : null}
                    {sideTab === "checks" ? <ChecksBody /> : null}
                    {sideTab === "search" ? <SearchBody /> : null}
                </div>
                {terminalOpen ? (
                    <TerminalWell height={terminalHeight} setHeight={setTerminalHeight} hide={() => setTerminalOpen(false)} />
                ) : (
                    <button
                        type="button"
                        onClick={() => setTerminalOpen(true)}
                        aria-label="Show the terminal (Cmd-J)"
                        title="Show the terminal (Cmd-J)"
                        className={`mt-1.5 flex h-10 shrink-0 items-center rounded-[12px] pl-4 pr-3 text-[13.5px] text-[var(--subtle)] transition-colors duration-150 hover:text-[var(--text)] ${ring}`}
                        style={{ background: p.base }}
                    >
                        Terminal
                        <ChevronDown size={16} strokeWidth={1.6} className="ml-auto rotate-180" />
                    </button>
                )}
            </div>
            <Sash axis="x" value={width} set={setWidth} min={sizes.tools.min} max={sizes.tools.max} invert className="left-0" color={sashColor} />
        </aside>
    );
}

// The window ---------------------------------------------------------------------------------

export default function Velvet() {
    const { center, activeFile } = useIde();
    const { sidebarOpen, setSidebarOpen, toolsOpen, setToolsOpen, terminalOpen, setTerminalOpen } = usePanels();
    const [sidebarWidth, setSidebarWidth] = useStored("v03.sidebar", sizes.sidebar.initial);
    const [toolsWidth, setToolsWidth] = useStored("v03.tools", sizes.tools.initial);
    const [terminalHeight, setTerminalHeight] = useStored("v03.terminal", sizes.terminal.initial);
    const file = center === "code" ? activeFile : null;

    return (
        <MotionConfig reducedMotion="user">
            <div className="relative flex h-[100dvh] min-w-[1180px] overflow-hidden font-instrument-sans text-[14px]" style={{ ...vars, background: p.base, color: p.text }}>
                <WindowControls sidebarOpen={sidebarOpen} toggleSidebar={() => setSidebarOpen(!sidebarOpen)} />
                {sidebarOpen ? <Sidebar width={sidebarWidth} setWidth={setSidebarWidth} /> : null}
                <main className="@container/main flex min-w-0 flex-1 flex-col overflow-hidden">
                    <Masthead clearOfLights={sidebarOpen} />
                    {file ? (
                        <Editor path={file} />
                    ) : (
                        <>
                            <Conversation />
                            <Composer />
                        </>
                    )}
                </main>
                {toolsOpen ? (
                    <Tools width={toolsWidth} setWidth={setToolsWidth} hide={() => setToolsOpen(false)} terminalOpen={terminalOpen} setTerminalOpen={setTerminalOpen} terminalHeight={terminalHeight} setTerminalHeight={setTerminalHeight} />
                ) : (
                    <IconButton label="Show the tools (Cmd-Alt-B)" onClick={() => setToolsOpen(true)} className="absolute right-[22px] top-[23px] z-20">
                        <PanelRight size={16} strokeWidth={1.6} />
                    </IconButton>
                )}
            </div>
        </MotionConfig>
    );
}
