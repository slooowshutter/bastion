"use client";

import { useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import {
    ArrowUp,
    ArrowUpRight,
    Check,
    ChevronDown,
    ChevronLeft,
    ChevronRight,
    File,
    FileBraces,
    FileCode,
    FileText,
    FlaskConical,
    Folder,
    FolderOpen,
    GitBranch,
    GitPullRequest,
    Hand,
    MessageCircle,
    Mic,
    Minus,
    Moon,
    PanelLeft,
    PanelRight,
    Paperclip,
    Plus,
    Search,
    Settings,
    SquareTerminal,
    X,
} from "lucide-react";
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
    type HostId,
    type TermLine,
    type ToolCall,
    type TreeNode,
    type Workspace,
} from "../shared/data";
import type { Syntax } from "../shared/highlight";
import { useIde, type SideTab } from "../shared/ide-state";
import { Sash, usePanels, useStored } from "../shared/kit";
import { CodeLine, CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeChrome } from "../shared/parts";

// Sorbet. Milk and white are the quiet ground and plum ink is the text.
// Grape is the one strong color: the action to take, and the focus.
// Each pastel has one job, the state it stands for. Text on a pastel stays ink; only a small glyph takes the deep partner.
const p = {
    milk: "#FFFBF5",
    card: "#FFFFFF",
    cream: "#F6F1EA",
    creamDeep: "#EEE7DD",
    tint: "#FBF8F3",
    ink: "#2B2540",
    soft: "#5F5978",
    faint: "#726C8C",
    gutter: "#9A93B4",
    grape: "#7152F5",
    grapeDeep: "#5F41E6",
    link: "#5234D2",
    lilac: { fill: "#D9CCFF", wash: "#F2EDFF", deep: "#5A3FD0" }, // unread, and your own words
    butter: { fill: "#FFE9A8", wash: "#FFF7DC", deep: "#7D5A00" }, // working
    peach: { fill: "#FFD3BF", wash: "#FFF2EA", deep: "#A8431B" }, // needs you
    mint: { fill: "#C6F0DC", wash: "#E8F8F0", deep: "#17704A" }, // done, passed, added
    sky: { fill: "#C9E4FF", wash: "#EAF4FF", deep: "#1E66A8" }, // idle, and plain information
    rose: { fill: "#FFCBD5", wash: "#FFEEF1", deep: "#B02A4C" }, // error, removed
    term: { text: "#EDE8FA", dim: "#A39CC2", cwd: "#C9B8FF", ok: "#A9E8CB", err: "#FFB59C" },
};

type Tone = { fill: string; wash: string; deep: string };

const stateTone: Record<AgentState, Tone> = { working: p.butter, "needs-you": p.peach, unread: p.lilac, error: p.rose, idle: p.sky };

// Shadows carry the grape of the palette, so a card seems to float on colored light.
const shadow = {
    card: "0 1px 2px rgba(43,37,64,0.04), 0 14px 36px rgba(113,82,245,0.09)",
    row: "0 1px 2px rgba(43,37,64,0.05), 0 6px 16px rgba(113,82,245,0.11)",
    segment: "0 1px 2px rgba(43,37,64,0.08), 0 3px 8px rgba(113,82,245,0.10)",
    bubble: "0 6px 18px rgba(113,82,245,0.12)",
    composer: "0 0 0 1px rgba(113,82,245,0.10), 0 10px 30px rgba(113,82,245,0.13)",
    composerFocus: "0 0 0 2px rgba(113,82,245,0.55), 0 12px 34px rgba(113,82,245,0.18)",
    menu: "0 0 0 1px rgba(113,82,245,0.08), 0 18px 44px rgba(113,82,245,0.22)",
    primary: "0 6px 16px rgba(113,82,245,0.34)",
    ask: "0 10px 28px rgba(255,140,92,0.12)",
    plum: "0 14px 34px rgba(43,37,64,0.24)",
};

// Hover and focus colors go through CSS variables, because an inline style would win over a hover class.
const cssVars = {
    "--sb-thumb": "rgba(113,82,245,0.22)",
    "--selection": "rgba(113,82,245,0.22)",
    "--ink": p.ink,
    "--soft": p.soft,
    "--faint": p.faint,
    "--grape": p.grape,
    "--grape-deep": p.grapeDeep,
    "--link": p.link,
    "--cream": p.cream,
    "--cream-deep": p.creamDeep,
    "--tint": p.tint,
    "--lilac-wash": p.lilac.wash,
    "--butter": p.butter.fill,
    "--rose-wash": p.rose.wash,
    "--rose-deep": p.rose.deep,
    "--hover": "rgba(43,37,64,0.05)",
    "--focus": p.grape,
    "--composer": shadow.composer,
    "--composer-focus": shadow.composerFocus,
} as React.CSSProperties;

const syntax: Syntax = "catppuccin-latte";

const codeChrome: CodeChrome = {
    gutter: p.gutter,
    gutterActive: p.ink,
    activeLine: "#F8F5FF",
    indentGuide: "#EFEAF8",
    flash: p.butter.fill,
    link: p.grape,
    hoverBg: p.card,
    hoverBorder: p.lilac.fill,
    hoverFg: p.ink,
};

const sizes = {
    sidebar: { initial: 308, min: 256, max: 380 },
    tools: { initial: 444, min: 380, max: 640 },
    terminal: { initial: 252, min: 140, max: 520 },
};

const focus = "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[color:var(--focus)]";
const sashColor = "rgba(113,82,245,0.55)";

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

/** Three dots that breathe one after the other: the sign of an agent at work. */
function Dots({ size = 4 }: { size?: number }) {
    return (
        <span className="flex items-center" style={{ gap: Math.max(2, size - 2) }} aria-hidden>
            {[0, 1, 2].map((index) => (
                <span key={index} className="ide-pulse rounded-full bg-current" style={{ width: size, height: size, animationDelay: `${index * 0.22}s` }} />
            ))}
        </span>
    );
}

/** The state of an agent as a pastel bead. A finished workspace gets the mint check. */
function Bead({ state, done = false, size = 32 }: { state: AgentState; done?: boolean; size?: number }) {
    const finished = done && state === "idle";
    const tone = finished ? p.mint : stateTone[state];
    const glyph = Math.round(size / 2);
    return (
        <span aria-hidden title={finished ? "Done" : agentStateLabels[state]} className="flex shrink-0 items-center justify-center rounded-full" style={{ width: size, height: size, background: tone.fill, color: tone.deep }}>
            {finished ? <Check size={glyph} strokeWidth={2.5} /> : null}
            {!finished && state === "working" ? <Dots size={Math.max(3, Math.round(size / 8))} /> : null}
            {!finished && state === "needs-you" ? <Hand size={glyph} strokeWidth={2} /> : null}
            {!finished && state === "unread" ? <span className="rounded-full bg-current" style={{ width: Math.round(size / 4), height: Math.round(size / 4) }} /> : null}
            {!finished && state === "error" ? (
                <span className="font-extrabold leading-none" style={{ fontSize: glyph + 2 }}>
                    !
                </span>
            ) : null}
            {!finished && state === "idle" ? <Moon size={glyph} strokeWidth={2} /> : null}
        </span>
    );
}

/** The same state, small enough for a tab. */
function MiniBead({ state }: { state: AgentState }) {
    const tone = stateTone[state];
    return (
        <span aria-hidden title={agentStateLabels[state]} className="flex size-4 shrink-0 items-center justify-center rounded-full" style={{ background: tone.fill, color: tone.deep }}>
            <span className={`size-1.5 rounded-full bg-current ${state === "working" ? "ide-pulse" : ""}`} />
        </span>
    );
}

/** Line counts. Quiet in a list of workspaces; mint and rose where the change itself is the subject. */
function Counts({ added, removed, quiet = false, className = "text-[12.5px]" }: { added: number | string; removed: number | string; quiet?: boolean; className?: string }) {
    return (
        <span className={`shrink-0 whitespace-nowrap font-semibold tabular-nums ${className}`} style={{ color: p.faint }}>
            <span style={quiet ? undefined : { color: p.mint.deep }}>+{added}</span> <span style={quiet ? undefined : { color: p.rose.deep }}>-{removed}</span>
        </span>
    );
}

function IconButton({ label, onClick, children, pressed, disabled = false, className = "" }: { label: string; onClick?: () => void; children: React.ReactNode; pressed?: boolean; disabled?: boolean; className?: string }) {
    return (
        <button
            type="button"
            aria-label={label}
            title={label}
            aria-pressed={pressed}
            disabled={disabled}
            onClick={onClick}
            className={`flex size-9 shrink-0 items-center justify-center rounded-full text-[var(--faint)] transition-colors hover:bg-[var(--hover)] hover:text-[var(--ink)] disabled:opacity-40 disabled:hover:bg-transparent disabled:hover:text-[var(--faint)] ${focus} ${className}`}
        >
            {children}
        </button>
    );
}

/** A file by its kind: a flask for tests, braces for data, a page for prose. */
function DocGlyph({ path, size = 16, className = "" }: { path: string; size?: number; className?: string }) {
    const name = baseName(path).toLowerCase();
    const Icon = name.endsWith(".test.ts") ? FlaskConical : name.endsWith(".json") ? FileBraces : name.endsWith(".md") ? FileText : name.endsWith(".ts") ? FileCode : File;
    return <Icon size={size} strokeWidth={1.75} className={`shrink-0 ${className}`} aria-hidden />;
}

function MachineChip({ host }: { host: HostId }) {
    return (
        <span className="shrink-0 rounded-full px-2 text-[11.5px] font-bold leading-[19px]" style={{ background: p.sky.fill, color: p.ink }} title={`Runs on ${hosts[host].name}`}>
            {hosts[host].name}
        </span>
    );
}

// Left: workspaces --------------------------------------------------------------------------

function WorkspaceRow({ row, selected, onSelect }: { row: Workspace; selected: boolean; onSelect: () => void }) {
    const done = row.status === "done";
    const speaks = row.agent === "needs-you" || row.agent === "unread" || row.agent === "error";
    return (
        <button
            type="button"
            onClick={onSelect}
            aria-current={selected ? "true" : undefined}
            className={`flex w-full items-center gap-3 rounded-[18px] px-2.5 py-2 text-left transition-colors ${selected ? "" : "hover:bg-[var(--hover)]"} ${focus}`}
            style={selected ? { background: p.card, boxShadow: shadow.row } : undefined}
        >
            <Bead state={row.agent} done={done} />
            <span className="min-w-0 flex-1">
                <span className="flex items-baseline gap-2">
                    <span className={`min-w-0 flex-1 truncate text-[14px] leading-[20px] ${speaks || selected ? "font-extrabold" : "font-semibold"}`}>{row.title}</span>
                    <Counts added={compact(row.added)} removed={compact(row.removed)} quiet className="text-[11.5px]" />
                </span>
                <span className="mt-px flex items-center gap-2">
                    <span className="sr-only">{done && row.agent === "idle" ? "Done" : agentStateLabels[row.agent]}.</span>
                    <span className="min-w-0 flex-1 truncate text-[13px] font-medium leading-[19px]" style={{ color: p.soft }}>
                        {row.preview}
                    </span>
                    {row.host !== "home" ? <MachineChip host={row.host} /> : null}
                </span>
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
        <aside className="relative flex shrink-0 flex-col" style={{ width, maxWidth: "30vw" }} aria-label="Workspaces">
            <div className="flex h-[52px] shrink-0 items-center justify-end gap-0.5 pr-2.5">
                <IconButton label="Hide workspaces (Cmd-B)" onClick={fold}>
                    <PanelLeft size={18} strokeWidth={1.75} />
                </IconButton>
                <IconButton label="New workspace">
                    <Plus size={19} strokeWidth={1.75} />
                </IconButton>
            </div>
            <nav className="min-h-0 flex-1 overflow-y-auto px-3 pb-3 pt-1">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !folded.has(group.id);
                    return (
                        <section key={group.id} className="mt-4 first:mt-0">
                            <button
                                type="button"
                                onClick={() => toggle(group.id)}
                                aria-expanded={open}
                                className={`group/label flex h-8 w-full items-center gap-2 rounded-full px-2.5 text-left text-[13px] font-bold text-[var(--soft)] transition-colors hover:text-[var(--ink)] ${focus}`}
                            >
                                {group.label}
                                <span className="font-semibold tabular-nums text-[var(--faint)]">{rows.length}</span>
                                <ChevronRight size={14} strokeWidth={2.25} className={`ml-auto text-[var(--faint)] transition-[transform,opacity] duration-150 ${open ? "rotate-90 opacity-0 group-hover/label:opacity-100 group-focus-visible/label:opacity-100" : ""}`} />
                            </button>
                            {open ? (
                                <div className="mt-0.5 space-y-0.5">
                                    {rows.map((row) => (
                                        <WorkspaceRow key={row.id} row={row} selected={row.id === workspace.id} onSelect={() => selectWorkspace(row.id)} />
                                    ))}
                                </div>
                            ) : null}
                        </section>
                    );
                })}
            </nav>
            <div className="group/foot flex h-[64px] shrink-0 items-center gap-3 pl-[22px] pr-2.5">
                <span className="flex size-8 shrink-0 items-center justify-center rounded-full text-[13.5px] font-extrabold" style={{ background: p.lilac.fill, color: p.ink }}>
                    {org.initial}
                </span>
                <span className="min-w-0 flex-1">
                    <span className="block truncate text-[14px] font-bold leading-[19px]">{org.name}</span>
                    <span className="flex items-center gap-2 text-[12.5px] font-medium leading-[17px]" style={{ color: p.faint }} title={`${org.account}, 5-hour window`}>
                        <span className="h-[5px] w-11 overflow-hidden rounded-full" style={{ background: p.creamDeep }}>
                            <span className="block h-full rounded-full" style={{ width: `${org.usage}%`, background: p.grape }} />
                        </span>
                        <span className="tabular-nums">{org.usage}% used</span>
                    </span>
                </span>
                <IconButton label="Settings" className="opacity-0 focus-visible:opacity-100 group-hover/foot:opacity-100">
                    <Settings size={17} strokeWidth={1.75} />
                </IconButton>
            </div>
            <Sash axis="x" value={width} set={setWidth} min={sizes.sidebar.min} max={sizes.sidebar.max} className="right-[3px]" color={sashColor} />
        </aside>
    );
}

/** The folded sidebar: one bead for each workspace, so the state of every agent stays in view. */
function Rail({ unfold }: { unfold: () => void }) {
    const { workspace, selectWorkspace } = useIde();
    return (
        <aside className="flex w-[92px] shrink-0 flex-col items-center pb-3 pt-[48px]" aria-label="Workspaces">
            <IconButton label="Show workspaces (Cmd-B)" onClick={unfold}>
                <PanelLeft size={18} strokeWidth={1.75} />
            </IconButton>
            <div className="mt-1 flex min-h-0 w-full flex-1 flex-col items-center overflow-y-auto py-1 [scrollbar-width:none]">
                {statusGroups.map((group) => (
                    <div key={group.id} className="mt-4 flex flex-col items-center gap-1 first:mt-0">
                        {workspaces
                            .filter((item) => item.status === group.id)
                            .map((row) => {
                                const selected = row.id === workspace.id;
                                const done = row.status === "done";
                                const label = `${row.title}, ${done && row.agent === "idle" ? "Done" : agentStateLabels[row.agent]}`;
                                return (
                                    <button
                                        key={row.id}
                                        type="button"
                                        onClick={() => selectWorkspace(row.id)}
                                        aria-label={label}
                                        aria-current={selected ? "true" : undefined}
                                        title={label}
                                        className={`flex size-11 shrink-0 items-center justify-center rounded-full transition-colors ${selected ? "" : "hover:bg-[var(--hover)]"} ${focus}`}
                                        style={selected ? { background: p.card, boxShadow: shadow.row } : undefined}
                                    >
                                        <Bead state={row.agent} done={done} size={30} />
                                    </button>
                                );
                            })}
                    </div>
                ))}
            </div>
        </aside>
    );
}

// Center: the chat ---------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-9 items-center gap-2.5 px-3 text-[14px]">
            <span className="w-[66px] shrink-0 font-medium" style={{ color: p.soft }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className={`flex min-w-0 items-center gap-1.5 rounded-[6px] font-bold underline decoration-transparent underline-offset-4 transition-colors hover:decoration-[var(--ink)] ${focus}`}>
                    <DocGlyph path={call.path} size={15} className="text-[var(--soft)]" />
                    <span className="truncate">{baseName(call.path)}</span>
                </button>
            ) : (
                <span className="truncate font-geist-mono text-[12.5px]">{call.kind === "search" ? call.query : call.kind === "app" ? call.target : call.command}</span>
            )}
            <span className="ml-auto shrink-0 pl-2 text-[13px] font-medium tabular-nums" style={{ color: p.soft }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} className="text-[13px]" /> : null}
                {call.kind === "bash" ? (
                    <span style={{ color: call.ok ? undefined : p.rose.deep }}>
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
                className={`inline-flex h-9 items-center gap-1.5 rounded-full bg-[var(--cream)] pl-2.5 pr-3.5 text-[14px] font-bold text-[var(--soft)] transition-colors hover:bg-[var(--cream-deep)] hover:text-[var(--ink)] ${focus}`}
            >
                <ChevronRight size={15} strokeWidth={2.25} className={`transition-transform duration-150 ${open ? "rotate-90" : ""}`} />
                {block.summary}
                {only && only.kind === "bash" ? (
                    <span className="-mr-1.5 ml-1.5 inline-flex h-6 items-center gap-1 rounded-full pl-1.5 pr-2.5 text-[12.5px]" style={{ background: only.ok ? p.mint.fill : p.rose.fill, color: p.ink }}>
                        {only.ok ? <Check size={13} strokeWidth={2.75} style={{ color: p.mint.deep }} /> : <X size={13} strokeWidth={2.75} style={{ color: p.rose.deep }} />}
                        {only.result}
                    </span>
                ) : null}
            </button>
            <AnimatePresence initial={false}>
                {open ? (
                    <motion.div
                        initial={reduce ? false : { height: 0, opacity: 0 }}
                        animate={{ height: "auto", opacity: 1 }}
                        exit={reduce ? { opacity: 0 } : { height: 0, opacity: 0 }}
                        transition={{ duration: reduce ? 0 : 0.16, ease: [0.2, 0.8, 0.2, 1] }}
                        className="overflow-hidden"
                    >
                        <div className="mt-2 rounded-[18px] p-1.5" style={{ background: p.tint }}>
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

/** The one thing on the screen that asks for an answer: a peach card with the grape button. */
function Approval({ block }: { block: Extract<ChatBlock, { type: "approval" }> }) {
    const { approval, answerApproval } = useIde();
    const pending = approval === "pending";
    const tone = pending ? p.peach : approval === "denied" ? p.rose : p.mint;
    const host = hosts[block.host];
    return (
        <div className="rounded-[24px] p-3 transition-colors duration-200" style={{ background: tone.wash, boxShadow: pending ? shadow.ask : undefined }}>
            <div className="flex items-center gap-3 px-1.5 pb-3 pt-1.5">
                <span className="flex size-8 shrink-0 items-center justify-center rounded-full transition-colors duration-200" style={{ background: tone.fill, color: tone.deep }} aria-hidden>
                    {pending ? <SquareTerminal size={17} strokeWidth={2} /> : approval === "denied" ? <X size={17} strokeWidth={2.5} /> : <Check size={17} strokeWidth={2.5} />}
                </span>
                <span className="text-[15px] font-medium" style={{ color: p.soft }}>
                    {block.title} on <strong className="font-extrabold text-[var(--ink)]">{host.name}</strong>
                </span>
            </div>
            <div className="overflow-x-auto whitespace-pre rounded-[12px] px-4 py-3 font-geist-mono text-[13px] leading-[20px]" style={{ background: p.card }}>
                <span className="select-none" style={{ color: p.faint }}>
                    ${" "}
                </span>
                {block.command}
            </div>
            {pending ? (
                <div className="flex items-center gap-2 px-0.5 pb-0.5 pt-3">
                    <button
                        type="button"
                        onClick={() => answerApproval("allowed")}
                        className={`flex h-10 items-center rounded-full bg-[var(--grape)] px-5 text-[14.5px] font-extrabold text-white transition-colors hover:bg-[var(--grape-deep)] ${focus}`}
                        style={{ boxShadow: shadow.primary }}
                    >
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className={`flex h-10 items-center rounded-full bg-white px-[18px] text-[14.5px] font-bold text-[var(--ink)] transition-colors hover:bg-[var(--tint)] ${focus}`}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className={`flex h-10 items-center rounded-full px-4 text-[14.5px] font-bold text-[var(--soft)] transition-colors hover:bg-[var(--rose-wash)] hover:text-[var(--rose-deep)] ${focus}`}>
                        Deny
                    </button>
                </div>
            ) : (
                <p className="px-1.5 pb-1 pt-3 text-[14.5px] font-bold">{approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}</p>
            )}
        </div>
    );
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    if (block.type === "text") {
        return (
            <RichText
                text={block.text}
                className="space-y-3 text-[15.5px] font-medium leading-[1.65]"
                codeClassName="rounded-[7px] bg-[var(--cream)] px-[5px] py-[2px] font-geist-mono text-[0.83em] font-normal"
                linkClassName={`inline-flex items-baseline gap-1 rounded-[6px] font-bold text-[var(--link)] underline decoration-transparent underline-offset-4 transition-colors hover:decoration-[var(--link)] [&>svg]:translate-y-[2px] ${focus}`}
                boldClassName="font-extrabold"
                bulletClassName="text-[var(--faint)]"
                listClassName="space-y-2"
                linkIcon={(path) => <DocGlyph path={path} size={14} />}
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <p className="flex items-baseline gap-2 text-[14px] font-medium" style={{ color: p.faint }}>
                <span className="shrink-0 font-bold" style={{ color: p.soft }}>
                    Thought for {block.seconds}s
                </span>
                <span className="truncate">{block.text}</span>
            </p>
        );
    }
    if (block.type === "tools") return <ToolGroup block={block} id={id} />;
    return <Approval block={block} />;
}

function UserMessage({ message }: { message: ChatMessage }) {
    return (
        <div className="flex flex-col items-end">
            <div className="max-w-[84%] rounded-[22px] rounded-br-[8px] px-[18px] py-3" style={{ background: p.lilac.fill, boxShadow: shadow.bubble }}>
                {message.blocks.map((block, index) =>
                    block.type === "text" ? <RichText key={index} text={block.text} className="text-[15.5px] font-semibold leading-[1.6]" codeClassName="rounded-[7px] bg-white/60 px-[5px] py-[2px] font-geist-mono text-[0.83em] font-normal" /> : null,
                )}
            </div>
            <span className="mt-1.5 pr-1.5 text-[12.5px] font-medium tabular-nums" style={{ color: p.faint }}>
                {message.time}
            </span>
        </div>
    );
}

/** Three scoops. The only ornament in the design, kept for the moment a chat is empty. */
function Scoops() {
    return (
        <span className="relative block h-[68px] w-[108px]" aria-hidden>
            <span className="absolute left-0 top-3 size-14 rounded-full" style={{ background: p.peach.fill }} />
            <span className="absolute left-[26px] top-0 size-14 rounded-full mix-blend-multiply" style={{ background: p.lilac.fill }} />
            <span className="absolute left-[52px] top-3 size-14 rounded-full mix-blend-multiply" style={{ background: p.mint.fill }} />
        </span>
    );
}

function ChatView() {
    const { chat, workspace } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    const fade = "linear-gradient(to bottom, transparent 0, #000 20px)";
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto" style={{ maskImage: fade, WebkitMaskImage: fade }}>
            <div className="mx-auto flex min-h-full max-w-[760px] flex-col gap-7 px-[30px] pb-7 pt-6">
                {chat.messages.length === 0 ? (
                    <div className="flex flex-1 flex-col items-center justify-center pb-6 text-center">
                        <Scoops />
                        <p className="mt-6 text-[20px] font-extrabold tracking-[-0.01em]">What should we change?</p>
                        <p className="mt-1.5 max-w-[340px] text-[15px] font-medium leading-[1.6]" style={{ color: p.soft }}>
                            This chat works in {terminalCwd}, on {hosts[workspace.host].name}. Ask in plain words.
                        </p>
                    </div>
                ) : null}
                {chat.messages.map((message) =>
                    message.role === "user" ? (
                        <UserMessage key={message.id} message={message} />
                    ) : (
                        <div key={message.id} className="max-w-[536px] space-y-3.5">
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                            <p className="pt-0.5 text-[12.5px] font-medium tabular-nums" style={{ color: p.faint }}>
                                {chat.model}, {message.time}
                                {message.seconds ? `, ${message.seconds}s` : ""}
                            </p>
                        </div>
                    ),
                )}
                {chat.state === "working" ? (
                    <div className="flex">
                        <span className="inline-flex h-9 items-center gap-2.5 rounded-full pl-3.5 pr-4 text-[14px] font-bold" style={{ background: p.butter.fill }} role="status">
                            <span style={{ color: p.butter.deep }}>
                                <Dots size={5} />
                            </span>
                            Working
                        </span>
                    </div>
                ) : null}
            </div>
        </div>
    );
}

// The composer -------------------------------------------------------------------------------

function Popover({ open, label, className, children }: { open: boolean; label: string; className: string; children: React.ReactNode }) {
    const reduce = useReducedMotion();
    return (
        <AnimatePresence>
            {open ? (
                <motion.div
                    role="menu"
                    aria-label={label}
                    initial={reduce ? false : { opacity: 0, y: 6, scale: 0.97 }}
                    animate={{ opacity: 1, y: 0, scale: 1 }}
                    exit={reduce ? { opacity: 0 } : { opacity: 0, y: 4, scale: 0.98 }}
                    transition={{ duration: reduce ? 0 : 0.15, ease: [0.2, 0.8, 0.2, 1] }}
                    className={`absolute bottom-[calc(100%+10px)] left-0 z-40 origin-bottom-left rounded-[20px] p-1.5 ${className}`}
                    style={{ background: p.card, boxShadow: shadow.menu }}
                >
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
    return (
        <button
            type="button"
            role="menuitemradio"
            aria-checked={selected}
            onClick={onClick}
            className={`flex h-10 w-full items-center gap-3 rounded-[14px] px-3 text-left text-[14.5px] transition-colors ${selected ? "bg-[var(--lilac-wash)]" : "hover:bg-[var(--tint)]"} ${focus}`}
        >
            <span className="flex min-w-0 flex-1 items-center gap-2.5">{children}</span>
            {selected ? <Check size={16} strokeWidth={2.5} className="shrink-0" style={{ color: p.grape }} /> : null}
        </button>
    );
}

/** Effort as five rising bars, so the level reads before the word does. */
function Meter({ level }: { level: number }) {
    return (
        <span className="flex shrink-0 items-end gap-[2px]" aria-hidden>
            {efforts.map((item, index) => (
                <span key={item} className="w-[3px] rounded-full" style={{ height: 4 + index * 2, background: index < level ? p.lilac.deep : p.lilac.fill }} />
            ))}
        </span>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const host = hosts[workspace.host];
    const ready = draft.trim().length > 0;
    return (
        <div className="shrink-0 px-[30px] pb-6 pt-1">
            <div className="mx-auto max-w-[700px] rounded-[24px] bg-white transition-shadow duration-150 [box-shadow:var(--composer)] has-[textarea:focus]:[box-shadow:var(--composer-focus)]">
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
                    className="block w-full resize-none bg-transparent px-5 pt-4 text-[15.5px] font-medium leading-[24px] outline-none placeholder:text-[var(--faint)]"
                />
                <div ref={ref} className="flex items-center gap-1 px-2.5 pb-2.5 pt-1.5">
                    <span className="relative shrink-0">
                        <button
                            type="button"
                            data-shot="model"
                            aria-haspopup="menu"
                            aria-expanded={menu === "model"}
                            onClick={() => setMenu(menu === "model" ? null : "model")}
                            className={`flex h-9 items-center gap-1.5 rounded-full bg-[var(--cream)] pl-3.5 pr-2.5 text-[13.5px] font-bold transition-colors hover:bg-[var(--cream-deep)] ${focus}`}
                        >
                            {model.name}
                            <ChevronDown size={15} strokeWidth={2.25} className="text-[var(--soft)]" />
                        </button>
                        <Popover open={menu === "model"} label="Model" className="w-[336px]">
                            {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                                <div key={agent} className={index > 0 ? "mt-1.5" : ""}>
                                    <p className="px-3 pb-1 pt-2 text-[12.5px] font-bold" style={{ color: p.faint }}>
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
                                                <span className="shrink-0 font-bold">{item.name}</span>
                                                <span className="truncate text-[13px] font-medium" style={{ color: p.soft }}>
                                                    {item.note}
                                                </span>
                                            </MenuItem>
                                        ))}
                                </div>
                            ))}
                        </Popover>
                    </span>
                    <span className="relative shrink-0">
                        <button
                            type="button"
                            aria-haspopup="menu"
                            aria-expanded={menu === "effort"}
                            onClick={() => setMenu(menu === "effort" ? null : "effort")}
                            className={`flex h-9 items-center gap-2 rounded-full pl-3 pr-2.5 text-[13.5px] font-bold text-[var(--soft)] transition-colors hover:bg-[var(--cream)] hover:text-[var(--ink)] ${focus}`}
                        >
                            <Meter level={efforts.indexOf(effort) + 1} />
                            {effort}
                            <ChevronDown size={15} strokeWidth={2.25} className="text-[var(--faint)]" />
                        </button>
                        <Popover open={menu === "effort"} label="Effort" className="w-[212px]">
                            <p className="px-3 pb-1 pt-2 text-[12.5px] font-bold" style={{ color: p.faint }}>
                                Effort
                            </p>
                            {efforts.map((item, index) => (
                                <MenuItem
                                    key={item}
                                    selected={item === effort}
                                    onClick={() => {
                                        setEffort(item);
                                        setMenu(null);
                                    }}
                                >
                                    <Meter level={index + 1} />
                                    <span className="font-bold">{item}</span>
                                </MenuItem>
                            ))}
                        </Popover>
                    </span>
                    <IconButton label="Attach a file">
                        <Paperclip size={17} strokeWidth={1.75} />
                    </IconButton>
                    <span className="ml-auto min-w-0 truncate pl-2 pr-1 text-[13px] font-medium" style={{ color: p.faint }}>
                        Runs on {host.name}
                    </span>
                    <IconButton label="Dictate">
                        <Mic size={17} strokeWidth={1.75} />
                    </IconButton>
                    <button
                        type="button"
                        onClick={send}
                        disabled={!ready}
                        aria-label="Send"
                        title="Send (Enter)"
                        className={`ml-0.5 flex size-9 shrink-0 items-center justify-center rounded-full transition-colors ${ready ? "bg-[var(--grape)] text-white hover:bg-[var(--grape-deep)]" : "bg-[var(--lilac-wash)] text-[#A596EE]"} ${focus}`}
                        style={ready ? { boxShadow: shadow.primary } : undefined}
                    >
                        <ArrowUp size={18} strokeWidth={2.5} />
                    </button>
                </div>
            </div>
        </div>
    );
}

// Center: a file -----------------------------------------------------------------------------

function Editor({ path }: { path: string }) {
    const { canGoBack, goBack, setCenter } = useIde();
    const dir = dirName(path).split("/").filter(Boolean).join(" / ");
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex h-12 shrink-0 items-center gap-1.5 pl-4 pr-6">
                <button
                    type="button"
                    onClick={() => setCenter("chat")}
                    className={`flex h-9 shrink-0 items-center gap-2 rounded-full bg-[var(--lilac-wash)] pl-3 pr-3.5 text-[13.5px] font-bold transition-colors hover:bg-[#E8E0FF] ${focus}`}
                >
                    <MessageCircle size={15} strokeWidth={2.25} style={{ color: p.lilac.deep }} />
                    Back to chat
                </button>
                <IconButton label="Go back to the previous file" disabled={!canGoBack} onClick={goBack}>
                    <ChevronLeft size={18} strokeWidth={2} />
                </IconButton>
                <span className="flex min-w-0 items-baseline gap-1.5 text-[13.5px]">
                    {dir ? (
                        <span className="min-w-0 truncate font-medium" style={{ color: p.faint }}>
                            {dir} /
                        </span>
                    ) : null}
                    <span className="shrink-0 font-bold">{baseName(path)}</span>
                </span>
                <span className="ml-auto hidden shrink-0 items-center gap-1.5 pl-3 text-[13px] font-medium @min-[690px]:flex" style={{ color: p.faint }}>
                    <kbd className="flex h-[22px] min-w-[22px] items-center justify-center rounded-[7px] px-1 font-nunito text-[12.5px] font-bold" style={{ background: p.cream, color: p.soft }}>
                        {"⌘"}
                    </kbd>
                    click a name to open its definition
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                <CodeView path={path} syntax={syntax} chrome={codeChrome} className="font-geist-mono text-[13px] leading-[22px]" gutterWidth={64} padTop={6} />
            </div>
        </div>
    );
}

function CenterTabs() {
    const { chats, chat, selectChat, newChat, center, openFiles, activeFile, openFile, closeFile } = useIde();
    const showingCode = center === "code" && activeFile !== null;
    return (
        <div className="flex h-11 shrink-0 items-center gap-1 overflow-x-auto px-4 [scrollbar-width:none]" role="tablist" aria-label="Chats and files">
            {chats.map((item) => {
                const active = !showingCode && item.id === chat.id;
                return (
                    <button
                        key={item.id}
                        type="button"
                        role="tab"
                        aria-selected={active}
                        onClick={() => selectChat(item.id)}
                        className={`flex h-9 shrink-0 items-center gap-2 rounded-full px-3.5 text-[14px] font-bold transition-colors ${active ? "bg-[var(--cream)] text-[var(--ink)]" : "text-[var(--soft)] hover:bg-[var(--tint)] hover:text-[var(--ink)]"} ${focus}`}
                    >
                        {item.state === "idle" ? null : <MiniBead state={item.state} />}
                        <span className="max-w-[180px] truncate">{item.title}</span>
                    </button>
                );
            })}
            <IconButton label="New chat" onClick={newChat}>
                <Plus size={18} strokeWidth={1.75} />
            </IconButton>
            {openFiles.map((path, index) => {
                const active = showingCode && path === activeFile;
                return (
                    <div key={path} className={`group/tab flex h-9 shrink-0 items-center rounded-full pl-3.5 pr-1 transition-colors ${index === 0 ? "ml-2" : ""} ${active ? "bg-[var(--cream)]" : "hover:bg-[var(--tint)]"}`}>
                        <button
                            type="button"
                            role="tab"
                            aria-selected={active}
                            onClick={() => openFile(path)}
                            className={`flex h-full items-center gap-2 rounded-full text-[14px] font-bold transition-colors ${active ? "text-[var(--ink)]" : "text-[var(--soft)] group-hover/tab:text-[var(--ink)]"} ${focus}`}
                        >
                            <DocGlyph path={path} size={15} />
                            <span className="max-w-[170px] truncate">{baseName(path)}</span>
                        </button>
                        <button
                            type="button"
                            onClick={() => closeFile(path)}
                            aria-label={`Close ${baseName(path)}`}
                            title="Close"
                            className={`ml-1 flex size-7 items-center justify-center rounded-full text-[var(--soft)] transition-colors hover:bg-[var(--cream-deep)] hover:text-[var(--ink)] focus-visible:opacity-100 ${active ? "" : "opacity-0 group-hover/tab:opacity-100"} ${focus}`}
                        >
                            <X size={14} strokeWidth={2.25} />
                        </button>
                    </div>
                );
            })}
        </div>
    );
}

function Header({ toolsOpen, toggleTools, terminalOpen, toggleTerminal }: { toolsOpen: boolean; toggleTools: () => void; terminalOpen: boolean; toggleTerminal: () => void }) {
    const { workspace } = useIde();
    return (
        <header className="flex h-[58px] shrink-0 items-center gap-3 pl-[30px] pr-3 pt-1.5">
            <h1 className="truncate text-[17.5px] font-extrabold tracking-[-0.01em]">{workspace.title}</h1>
            <span className="flex min-w-0 items-center gap-1.5 text-[13.5px] font-medium" style={{ color: p.faint }}>
                <GitBranch size={14} strokeWidth={2} className="shrink-0" />
                <span className="truncate">{workspace.branch}</span>
            </span>
            <span className="ml-auto flex shrink-0 items-center gap-1">
                <Counts added={compact(workspace.added)} removed={compact(workspace.removed)} className="mr-2 text-[13px]" />
                <button type="button" className={`mr-1 flex h-9 items-center gap-2 rounded-full bg-[var(--cream)] pl-3 pr-3.5 text-[13.5px] font-bold transition-colors hover:bg-[var(--cream-deep)] ${focus}`}>
                    <GitPullRequest size={15} strokeWidth={2} style={{ color: p.soft }} />
                    {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                </button>
                <IconButton label={toolsOpen ? "Hide the tools (Cmd-Alt-B)" : "Show the tools (Cmd-Alt-B)"} pressed={toolsOpen} onClick={toggleTools}>
                    <PanelRight size={18} strokeWidth={1.75} />
                </IconButton>
                <IconButton label={terminalOpen ? "Hide the terminal (Cmd-J)" : "Show the terminal (Cmd-J)"} pressed={terminalOpen} onClick={toggleTerminal}>
                    <SquareTerminal size={18} strokeWidth={1.75} />
                </IconButton>
            </span>
        </header>
    );
}

// Right: changes, files, checks, search ------------------------------------------------------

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
                            className={`flex h-[30px] w-full items-center gap-2 rounded-[10px] pr-2 text-left text-[13.5px] transition-colors ${active ? "bg-[var(--lilac-wash)]" : "hover:bg-[var(--tint)]"} ${focus}`}
                            style={{ paddingLeft: 8 + depth * 14 }}
                        >
                            <span className="flex w-3.5 shrink-0 justify-center" style={{ color: p.faint }}>
                                {isDir ? <ChevronRight size={14} strokeWidth={2.25} className={`transition-transform duration-150 ${open ? "rotate-90" : ""}`} /> : null}
                            </span>
                            {isDir ? (
                                open ? (
                                    <FolderOpen size={16} strokeWidth={1.75} className="shrink-0" style={{ color: p.sky.deep, fill: p.sky.wash }} />
                                ) : (
                                    <Folder size={16} strokeWidth={1.75} className="shrink-0" style={{ color: p.sky.deep, fill: p.sky.fill }} />
                                )
                            ) : (
                                <DocGlyph path={node.path} className={active ? "text-[var(--ink)]" : "text-[var(--faint)]"} />
                            )}
                            <span className={`truncate ${isDir ? "font-bold" : "font-semibold"}`}>{node.name}</span>
                            {node.mark ? (
                                <span className="ml-auto flex size-[18px] shrink-0 items-center justify-center rounded-full text-[10.5px] font-extrabold" style={{ background: p.butter.fill }} title={node.mark === "M" ? "Modified" : node.mark === "A" ? "Added" : "Untracked"}>
                                    {node.mark}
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

/** "@@ -6,10 +6,14 @@ export type X = {" reads as: the line the hunk starts on, then the code it sits in. */
function hunkParts(text: string): { line: string; context: string } {
    const match = text.match(/^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@\s*(.*)$/);
    return match ? { line: match[1], context: match[2] } : { line: "", context: text };
}

function ChangesBody() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 space-y-0.5 px-2">
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            aria-current={selected ? "true" : undefined}
                            className={`flex h-10 w-full items-center gap-2.5 rounded-[16px] pl-3 pr-3.5 text-left transition-colors ${selected ? "bg-[var(--lilac-wash)]" : "hover:bg-[var(--tint)]"} ${focus}`}
                        >
                            <DocGlyph path={item.path} className={selected ? "text-[var(--ink)]" : "text-[var(--soft)]"} />
                            <span className="shrink-0 text-[14px] font-bold">{baseName(item.path)}</span>
                            <span className="min-w-0 flex-1 truncate text-[13px] font-medium" style={{ color: p.soft }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} />
                        </button>
                    );
                })}
            </div>
            <div className="flex h-10 shrink-0 items-center gap-2 pl-5 pr-2.5 pt-1">
                <span className="min-w-0 truncate text-[12.5px] font-semibold" style={{ color: p.faint }}>
                    {change.path}
                </span>
                <IconButton label="Open the file" onClick={() => openFile(change.path)} className="ml-auto size-8">
                    <ArrowUpRight size={16} strokeWidth={2} />
                </IconButton>
            </div>
            <div className="mx-2 mb-2 min-h-0 flex-1 overflow-auto rounded-[16px] font-geist-mono text-[12.5px] leading-[21px]" style={{ background: p.milk }}>
                <div className="min-w-max pb-3">
                    {change.diff.map((line, index) => {
                        if (line.kind === "hunk") {
                            const hunk = hunkParts(line.text);
                            return (
                                <div key={index} className="whitespace-pre pb-1.5 pl-4 pr-5 pt-4 first:pt-3" style={{ color: p.faint }}>
                                    {hunk.context ? <span className="text-[12px]">{hunk.context}</span> : <span className="font-nunito text-[12.5px] font-bold">From line {hunk.line}</span>}
                                </div>
                            );
                        }
                        const tone = line.kind === "add" ? p.mint : line.kind === "del" ? p.rose : null;
                        const row = (
                            <>
                                <span className="w-10 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: tone ? tone.deep : p.gutter, opacity: tone ? 0.75 : 1 }}>
                                    {line.newLine ?? line.oldLine ?? ""}
                                </span>
                                <span className="w-4 shrink-0 select-none font-semibold" style={{ color: tone?.deep }}>
                                    {line.kind === "add" ? "+" : line.kind === "del" ? "-" : " "}
                                </span>
                                <span className="pr-5">
                                    <CodeLine text={line.text} path={change.path} syntax={syntax} />
                                </span>
                            </>
                        );
                        return line.newLine ? (
                            <button
                                key={index}
                                type="button"
                                onClick={() => openFile(change.path, line.newLine)}
                                title={`Open at line ${line.newLine}`}
                                className="flex w-full whitespace-pre text-left transition-[filter] hover:brightness-[0.96] focus-visible:brightness-[0.93] focus-visible:outline-none"
                                style={{ background: tone ? tone.wash : p.milk }}
                            >
                                {row}
                            </button>
                        ) : (
                            <div key={index} className="flex whitespace-pre" style={{ background: tone?.wash }}>
                                {row}
                            </div>
                        );
                    })}
                </div>
            </div>
        </div>
    );
}

function CheckBead({ check }: { check: CheckRow }) {
    const tone = check.state === "passed" ? p.mint : check.state === "running" ? p.butter : check.state === "failed" ? p.rose : null;
    return (
        <span className="flex size-7 shrink-0 items-center justify-center rounded-full" style={{ background: tone ? tone.fill : p.cream, color: tone ? tone.deep : p.soft }} aria-hidden>
            {check.state === "passed" ? <Check size={15} strokeWidth={2.5} /> : null}
            {check.state === "running" ? <Dots size={3} /> : null}
            {check.state === "failed" ? <X size={15} strokeWidth={2.5} /> : null}
            {check.state === "skipped" ? <Minus size={15} strokeWidth={2.5} /> : null}
        </span>
    );
}

function ChecksBody() {
    const passed = checks.filter((check) => check.state === "passed").length;
    const bar: Record<CheckRow["state"], string> = { passed: p.mint.fill, running: p.butter.fill, failed: p.rose.fill, skipped: p.creamDeep };
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
            <div className="px-3 pb-4 pt-1.5">
                <p className="text-[15px] font-extrabold">
                    {passed} of {checks.length} passed
                </p>
                <div className="mt-3 flex gap-1.5" aria-hidden>
                    {checks.map((check) => (
                        <span key={check.name} className={`h-2 flex-1 rounded-full ${check.state === "running" ? "ide-pulse" : ""}`} style={{ background: bar[check.state] }} />
                    ))}
                </div>
            </div>
            {checks.map((check) => (
                <div key={check.name} className="flex h-12 items-center gap-3 px-3">
                    <CheckBead check={check} />
                    <span className="truncate text-[14.5px] font-bold" style={{ color: check.state === "skipped" ? p.soft : check.state === "failed" ? p.rose.deep : p.ink }}>
                        {check.name}
                    </span>
                    <span className="ml-auto shrink-0 text-[13px] font-medium tabular-nums" style={{ color: p.faint }}>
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
                <label className="flex h-11 items-center gap-2.5 rounded-full px-4 transition-shadow duration-150 focus-within:[box-shadow:0_0_0_2px_rgba(113,82,245,0.55)]" style={{ background: p.cream }}>
                    <Search size={16} strokeWidth={2} className="shrink-0" style={{ color: p.soft }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent text-[14.5px] font-semibold outline-none placeholder:font-medium placeholder:text-[var(--soft)]"
                    />
                </label>
                <p className="px-2 pb-1 pt-3 text-[13px] font-medium" style={{ color: p.faint }}>
                    {results.length ? `${resultCount} results in ${results.length} files` : query.trim().length < 2 ? "Type two letters or more." : "No results found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                {results.map((file) => (
                    <div key={file.path} className="mt-2.5">
                        <div className="flex h-8 items-center gap-2 px-3">
                            <DocGlyph path={file.path} className="text-[var(--soft)]" />
                            <span className="shrink-0 text-[14px] font-bold">{baseName(file.path)}</span>
                            <span className="min-w-0 flex-1 truncate text-[13px] font-medium" style={{ color: p.faint }}>
                                {dirName(file.path)}
                            </span>
                            <span className="shrink-0 text-[12.5px] font-semibold tabular-nums" style={{ color: p.faint }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className={`flex h-[30px] w-full items-center gap-3 rounded-[10px] pl-3 pr-3 text-left transition-colors hover:bg-[var(--tint)] ${focus}`}>
                                <span className="w-6 shrink-0 text-right font-geist-mono text-[12px] tabular-nums" style={{ color: p.gutter }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-geist-mono text-[12.5px]" style={{ color: p.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[4px] bg-[var(--butter)] px-[1px] text-[var(--ink)]" />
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
        <section className="flex min-h-0 flex-1 flex-col overflow-hidden rounded-[24px]" style={{ background: p.card, boxShadow: shadow.card }} aria-label="Workspace tools">
            <div className="shrink-0 p-3">
                <div className="grid h-10 grid-cols-4 gap-0.5 rounded-full p-1" style={{ background: p.cream }} role="tablist" aria-label="Tools">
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
                                className={`flex min-w-0 items-center justify-center gap-1.5 rounded-full text-[13.5px] font-bold transition-colors ${active ? "text-[var(--ink)]" : "text-[var(--soft)] hover:text-[var(--ink)]"} ${focus}`}
                                style={active ? { background: p.card, boxShadow: shadow.segment } : undefined}
                            >
                                {tab.label}
                                {tab.count ? <span className="text-[12.5px] font-semibold tabular-nums text-[var(--soft)]">{tab.count}</span> : null}
                            </button>
                        );
                    })}
                </div>
            </div>
            {sideTab === "changes" ? <ChangesBody /> : null}
            {sideTab === "files" ? (
                <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                    <Tree nodes={fileTree} depth={0} />
                </div>
            ) : null}
            {sideTab === "checks" ? <ChecksBody /> : null}
            {sideTab === "search" ? <SearchBody /> : null}
        </section>
    );
}

// Right: the terminal ------------------------------------------------------------------------

/** A test line keeps its text plain and lets only its mark take the color. */
function TermText({ line }: { line: TermLine }) {
    const marked = line.kind === "ok" || line.kind === "head" ? line.text.match(/^(\s*)(\S)(.*)$/) : null;
    if (!marked) return <>{line.text}</>;
    return (
        <>
            {marked[1]}
            <span style={{ color: line.kind === "ok" ? p.term.ok : p.term.cwd }}>{marked[2]}</span>
            {marked[3]}
        </>
    );
}

function TerminalCard({ height, setHeight, fill, hide }: { height: number; setHeight: (value: number) => void; fill: boolean; hide: () => void }) {
    const { terminalId, setTerminalId } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const prompt = (
        <>
            <span style={{ color: p.term.cwd }}>{terminalCwd}</span>
            <span style={{ color: p.term.dim }}> {"❯"} </span>
        </>
    );
    // The newest line stays in view (the column is reversed), and older lines leave softly under the tabs.
    const fade = "linear-gradient(to bottom, transparent 0, #000 14px)";
    const lineColor: Record<TermLine["kind"], string> = { prompt: "#FFFFFF", out: p.term.text, ok: p.term.text, err: p.term.err, dim: p.term.dim, head: "#FFFFFF" };
    return (
        <section className={`relative ${fill ? "min-h-0 flex-1" : "shrink-0"}`} style={fill ? undefined : { height, maxHeight: "60%" }} aria-label="Terminal">
            <div
                className="flex h-full flex-col overflow-hidden rounded-[24px]"
                style={{ background: p.ink, boxShadow: shadow.plum, ["--focus" as string]: p.lilac.fill, ["--sb-thumb" as string]: "rgba(217,204,255,0.28)", ["--selection" as string]: "rgba(217,204,255,0.30)", ["--term-dim" as string]: p.term.dim }}
            >
                <div className="flex h-[52px] shrink-0 items-center gap-1 pl-3 pr-2.5" role="tablist" aria-label="Terminals">
                    {terminals.map((item) => {
                        const active = item.id === terminal.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                role="tab"
                                aria-selected={active}
                                onClick={() => setTerminalId(item.id)}
                                className={`flex h-8 items-center gap-2 rounded-full px-3.5 text-[13.5px] font-bold transition-colors ${active ? "bg-white/[0.12] text-white" : "text-[var(--term-dim)] hover:bg-white/[0.06] hover:text-white"} ${focus}`}
                            >
                                {item.title}
                                <span className="font-medium text-[var(--term-dim)]">{hosts[item.host].name}</span>
                            </button>
                        );
                    })}
                    <button
                        type="button"
                        onClick={hide}
                        aria-label="Hide the terminal (Cmd-J)"
                        title="Hide the terminal (Cmd-J)"
                        className={`ml-auto flex size-8 items-center justify-center rounded-full text-[var(--term-dim)] transition-colors hover:bg-white/[0.08] hover:text-white ${focus}`}
                    >
                        <ChevronDown size={18} strokeWidth={2} />
                    </button>
                </div>
                <div className="flex min-h-0 flex-1 flex-col-reverse overflow-y-auto px-5 pb-4 font-geist-mono text-[12.5px] leading-[21px]" style={{ color: p.term.text, maskImage: fade, WebkitMaskImage: fade }}>
                    <div className="mb-auto pt-1">
                    {terminal.lines.map((line, index) =>
                        line.kind === "prompt" ? (
                            <div key={index} className="mt-2 whitespace-pre-wrap break-words first:mt-0">
                                {prompt}
                                <span style={{ color: lineColor.prompt }}>{line.text}</span>
                            </div>
                        ) : (
                            <div key={index} className={`min-h-[21px] whitespace-pre-wrap break-words ${line.kind === "head" ? "font-semibold" : ""}`} style={{ color: lineColor[line.kind] }}>
                                <TermText line={line} />
                            </div>
                        ),
                    )}
                    <div className="mt-2">
                        {prompt}
                        <span className="ide-caret inline-block h-[15px] w-[8px] translate-y-[3px] rounded-[2px]" style={{ background: p.lilac.fill }} />
                    </div>
                    </div>
                </div>
            </div>
            {fill ? null : <Sash axis="y" value={height} set={setHeight} min={sizes.terminal.min} max={sizes.terminal.max} invert className="-top-[10px]" color={sashColor} />}
        </section>
    );
}

// The window ---------------------------------------------------------------------------------

export default function Sorbet() {
    const { center, activeFile } = useIde();
    const { sidebarOpen, setSidebarOpen, toolsOpen, setToolsOpen, terminalOpen, setTerminalOpen } = usePanels();
    const [sidebarWidth, setSidebarWidth] = useStored("v10.sidebar", sizes.sidebar.initial);
    const [toolsWidth, setToolsWidth] = useStored("v10.tools", sizes.tools.initial);
    const [terminalHeight, setTerminalHeight] = useStored("v10.terminal", sizes.terminal.initial);
    const file = center === "code" ? activeFile : null;

    return (
        <div className="relative flex h-[100dvh] min-w-[1180px] overflow-hidden font-nunito text-[14px]" style={{ ...cssVars, background: p.milk, color: p.ink }}>
            <div className="pointer-events-none absolute left-5 top-5 z-20">
                <TrafficLights />
            </div>
            {sidebarOpen ? <Sidebar width={sidebarWidth} setWidth={setSidebarWidth} fold={() => setSidebarOpen(false)} /> : <Rail unfold={() => setSidebarOpen(true)} />}
            <div className="flex min-w-0 flex-1 gap-3 py-3 pr-3">
                <main className="@container flex min-w-0 flex-1 flex-col overflow-hidden rounded-[24px]" style={{ background: p.card, boxShadow: shadow.card }}>
                    <Header toolsOpen={toolsOpen} toggleTools={() => setToolsOpen(!toolsOpen)} terminalOpen={terminalOpen} toggleTerminal={() => setTerminalOpen(!terminalOpen)} />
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
                {toolsOpen || terminalOpen ? (
                    <aside className="relative flex shrink-0 flex-col gap-3" style={{ width: toolsWidth, maxWidth: "42vw" }} aria-label="Tools and terminal">
                        {toolsOpen ? <ToolsCard /> : null}
                        {terminalOpen ? <TerminalCard height={terminalHeight} setHeight={setTerminalHeight} fill={!toolsOpen} hide={() => setTerminalOpen(false)} /> : null}
                        <Sash axis="x" value={toolsWidth} set={setToolsWidth} min={sizes.tools.min} max={sizes.tools.max} invert className="-left-[10px]" color={sashColor} />
                    </aside>
                ) : null}
            </div>
        </div>
    );
}
