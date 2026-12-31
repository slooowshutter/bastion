"use client";

import { BastionIcon } from "../shared/bastion-icon";
import { Fragment, useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import {
    ArrowUp,
    AudioLines,
    Blend,
    BookOpen,
    Check,
    ChevronDown,
    ChevronLeft,
    ChevronsLeft,
    ChevronsRight,
    CircleDot,
    Clock,
    Diff,
    FileSearch,
    FileText,
    FlaskConical,
    Gauge,
    GitBranch,
    GitPullRequest,
    House,
    Inbox,
    ListChecks,
    MessageSquare,
    Mic,
    Minus,
    Monitor,
    PanelRight,
    Paperclip,
    PencilLine,
    Plus,
    Search,
    Sparkles,
    SquareKanban,
    SquarePen,
    SquareTerminal,
    Table2,
    Trophy,
    Type,
    X,
    type LucideIcon,
} from "lucide-react";
import { agentStateLabels, efforts, hosts, models, organizations, statusGroups, workspaces, type AgentState, type ChatBlock, type ChatMessage, type TermLine, type ToolCall, type TreeNode, type WorkspaceStatus } from "../shared/data";
import type { Syntax } from "../shared/highlight";
import { useIde, type SideTab } from "../shared/ide-state";
import { FileIcon, FolderIcon } from "../shared/icons";
import { Sash, usePanels, useStored } from "../shared/kit";
import { CodeLine, CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeChrome } from "../shared/parts";

// Notion. Bastion drawn the way Notion draws a workspace: a warm grey sidebar, pages with a big title and
// properties, toggles, callouts, a side peek and database views. The greys are Notion's own dark theme. One blue
// for what you can press, and Notion's named colors only where Notion puts them: tags and page icons.
// Orange is kept for an agent that waits for you, so the approval callout is the one warm thing on screen.

const n = {
    page: "#191919",
    side: "#202020",
    card: "#252525",
    well: "#1D1D1D",
    hover: "rgba(255,255,255,0.055)",
    press: "rgba(255,255,255,0.085)",
    line: "rgba(255,255,255,0.094)",
    edge: "rgba(255,255,255,0.05)",
    title: "#EBEBEB",
    text: "#D4D4D4",
    soft: "#9B9B9B",
    mute: "#878787",
    faint: "#5E5E5E",
    blue: "#2383E2",
    orange: "#D9874F",
    green: "#5AAB7E",
    red: "#E5625C",
    code: "#EE8078",
};

/** Notion's dark text colors: page icons. */
const ink = { gray: "#9B9B9B", brown: "#BA856F", orange: "#C77D48", yellow: "#CA9849", green: "#529E72", blue: "#4D8FD6", purple: "#9D68D3", pink: "#D15796", red: "#DF5452" };

/** Notion's dark tag colors: the fill of a select option, and the brighter dot of a status. */
const tag = {
    default: { fill: "#373737", dot: "#9B9B9B" },
    blue: { fill: "#28456C", dot: "#5B9BE6" },
    orange: { fill: "#854C1D", dot: "#E99A5C" },
    green: { fill: "#2B593F", dot: "#64B886" },
    red: { fill: "#6E3630", dot: "#EE6F66" },
    purple: { fill: "#492F64", dot: "#AE85E0" },
};
type TagTone = keyof typeof tag;

const cssVars = {
    "--hover": n.hover,
    "--press": n.press,
    "--title": n.title,
    "--text": n.text,
    "--soft": n.soft,
    "--mute": n.mute,
    "--sb-thumb": "rgba(255,255,255,0.13)",
    "--selection": "rgba(35,131,226,0.32)",
} as React.CSSProperties;

// Notion's focus ring, and the shimmer of a line an agent is still writing. Both rest when motion is reduced.
const css = `
.v12 button:focus-visible, .v12 [tabindex]:focus-visible { outline: none; box-shadow: 0 0 0 2px rgba(35,131,226,0.65); }
.v12 textarea:focus-visible, .v12 input:focus-visible { outline: none; }
@keyframes v12-shimmer { from { background-position: 150% 0; } to { background-position: -50% 0; } }
.v12-shimmer { background: linear-gradient(90deg, #878787 35%, #EBEBEB 50%, #878787 65%); background-size: 220% 100%; -webkit-background-clip: text; background-clip: text; color: transparent; animation: v12-shimmer 2.2s linear infinite; }
@media (prefers-reduced-motion: reduce) { .v12-shimmer { animation: none; background: none; color: #9B9B9B; } }
`;

const syntax: Syntax = "vitesse-dark";
const mono = "font-sf-mono";
const stroke = 1.75;
const ease: [number, number, number, number] = [0.2, 0, 0, 1];
const sashColor = "rgba(35,131,226,0.75)";
const column = "mx-auto w-full max-w-[736px] px-12";
const fadeTop = "linear-gradient(to bottom, transparent, #000 20px)";
const popover = "0 0 0 1px rgba(255,255,255,0.094), 0 3px 6px rgba(0,0,0,0.2), 0 9px 24px rgba(0,0,0,0.4)";

const codeChrome: CodeChrome = {
    gutter: n.faint,
    gutterActive: n.soft,
    activeLine: "rgba(255,255,255,0.03)",
    flash: "rgba(35,131,226,0.22)",
    link: n.title,
    hoverBg: n.card,
    hoverBorder: n.line,
    hoverFg: n.text,
};

const sizes = {
    sidebar: { initial: 288, min: 232, max: 380 },
    peek: { initial: 456, min: 360, max: 720 },
    terminal: { initial: 208, min: 96, max: 520 },
};

/** Each repository has a page icon, as a Notion page has: a glyph in one of Notion's colors. */
const repoLook: Record<string, { Icon: LucideIcon; color: string }> = {
    fitfight: { Icon: Trophy, color: ink.yellow },
    bastion: { Icon: BastionIcon, color: ink.blue },
    "voice-agent": { Icon: AudioLines, color: ink.purple },
    pitlane: { Icon: Gauge, color: ink.red },
    blend: { Icon: Blend, color: ink.pink },
};

const statusTone: Record<WorkspaceStatus, TagTone> = { "in-progress": "blue", "in-review": "purple", done: "green" };
const agentTone: Record<AgentState, TagTone> = { "needs-you": "orange", working: "blue", unread: "default", error: "red", idle: "default" };
const statusLabel = (status: WorkspaceStatus) => statusGroups.find((group) => group.id === status)?.label ?? status;

const languages: [RegExp, string][] = [
    [/\.tsx$/, "TSX"],
    [/\.ts$/, "TypeScript"],
    [/\.json$/, "JSON"],
    [/\.md$/, "Markdown"],
    [/\.sql$/, "SQL"],
    [/\.swift$/, "Swift"],
    [/\.rs$/, "Rust"],
    [/\.toml$/, "TOML"],
    [/\.py$/, "Python"],
    [/\.ya?ml$/, "YAML"],
    [/\.css$/, "CSS"],
    [/(^|\/)\.env|\.env$/, "Env"],
];
const languageOf = (path: string) => languages.find(([pattern]) => pattern.test(path))?.[1] ?? "Plain text";

// Small parts ---------------------------------------------------------------------------------

function Lights() {
    return (
        <div className="flex shrink-0 items-center gap-2" aria-hidden>
            {["#ff5f57", "#febc2e", "#28c840"].map((color) => (
                <span key={color} className="size-3 rounded-full" style={{ background: color, boxShadow: "inset 0 0 0 0.5px rgba(0,0,0,0.22)" }} />
            ))}
        </div>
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
            className={`flex size-7 shrink-0 items-center justify-center rounded-md transition-colors duration-100 disabled:pointer-events-none disabled:opacity-30 ${pressed ? "bg-[var(--press)] text-[var(--text)]" : "text-[var(--soft)] hover:bg-[var(--hover)] hover:text-[var(--text)]"} ${className}`}
        >
            {children}
        </button>
    );
}

function Spinner({ size = 12, label = "Working" }: { size?: number; label?: string }) {
    return (
        <span
            role="img"
            aria-label={label}
            title={label}
            className="shrink-0 animate-spin rounded-full border-[1.5px] [animation-duration:1.1s] motion-reduce:animate-none"
            style={{ width: size, height: size, borderColor: "rgba(155,155,155,0.28)", borderTopColor: n.text }}
        />
    );
}

const stateColor: Record<AgentState, string> = { "needs-you": n.orange, error: n.red, unread: n.blue, working: n.soft, idle: n.faint };

/** The state of an agent as one small mark. Nothing at all when it is idle. */
function StateMark({ state, size = 7 }: { state: AgentState; size?: number }) {
    if (state === "idle") return null;
    if (state === "working") return <Spinner size={size + 4} label={agentStateLabels.working} />;
    return <span role="img" aria-label={agentStateLabels[state]} title={agentStateLabels[state]} className="shrink-0 rounded-full" style={{ width: size, height: size, background: stateColor[state] }} />;
}

/** A page icon. With a state, the agent's mark sits on its corner, as a presence dot sits on an avatar. */
function RepoIcon({ repo, size = 18, state, ring = n.side }: { repo: string; size?: number; state?: AgentState; ring?: string }) {
    const look = repoLook[repo] ?? { Icon: FileText, color: ink.gray };
    return (
        <span className="relative flex shrink-0 items-center justify-center" style={{ width: size + 2, height: size + 2 }}>
            <look.Icon size={size} strokeWidth={size > 30 ? 1.5 : stroke} style={{ color: look.color }} aria-hidden />
            {state && state !== "idle" ? (
                <span className="absolute -bottom-[3px] -right-[4px] flex items-center justify-center rounded-full p-[2px]" style={{ background: ring }}>
                    <StateMark state={state} size={7} />
                </span>
            ) : null}
        </span>
    );
}

/** A select option, as Notion draws one. */
function Tag({ tone = "default", children, className = "" }: { tone?: TagTone; children: React.ReactNode; className?: string }) {
    return (
        <span className={`inline-flex h-[22px] shrink-0 items-center gap-1.5 whitespace-nowrap rounded-[4px] px-1.5 text-[13px] leading-none ${className}`} style={{ background: tag[tone].fill, color: "rgba(255,255,255,0.86)" }}>
            {children}
        </span>
    );
}

/** A status option: a pill with a dot, as Notion's Status property. */
function StatusPill({ state, small = false }: { state: AgentState; small?: boolean }) {
    const tone = agentTone[state];
    return (
        <span className={`inline-flex shrink-0 items-center gap-1.5 whitespace-nowrap rounded-full pl-2 pr-2.5 leading-none ${small ? "h-5 text-[12px]" : "h-[22px] text-[13px]"}`} style={{ background: tag[tone].fill, color: "rgba(255,255,255,0.86)" }}>
            <span className="size-[7px] shrink-0 rounded-full" style={{ background: tag[tone].dot }} />
            {agentStateLabels[state]}
        </span>
    );
}

function Counts({ added, removed, colored = false, className = "text-[12.5px]" }: { added: number; removed: number; colored?: boolean; className?: string }) {
    return (
        <span className={`shrink-0 whitespace-nowrap tabular-nums ${className}`} style={{ color: n.mute }}>
            <span style={{ color: colored ? n.green : undefined }}>+{compact(added)}</span>
            <span className="ml-1.5" style={{ color: colored ? n.red : undefined }}>
                {"−"}
                {compact(removed)}
            </span>
        </span>
    );
}

/** Notion's toggle: a small filled triangle that turns down when open. */
function Caret({ open, color = n.soft }: { open: boolean; color?: string }) {
    return (
        <span className="flex size-5 shrink-0 items-center justify-center" aria-hidden>
            <svg viewBox="0 0 100 100" width="9" height="9" className={`transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ fill: color }}>
                <polygon points="22,12 86,50 22,88" />
            </svg>
        </span>
    );
}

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

/** A Notion menu: a dark sheet that opens next to what was pressed. */
function Menu({ open, className, children }: { open: boolean; className: string; children: React.ReactNode }) {
    const reduce = useReducedMotion();
    return (
        <AnimatePresence>
            {open ? (
                <motion.div
                    role="menu"
                    initial={{ opacity: 0, y: reduce ? 0 : 4 }}
                    animate={{ opacity: 1, y: 0 }}
                    exit={{ opacity: 0, y: reduce ? 0 : 4 }}
                    transition={{ duration: reduce ? 0 : 0.14, ease }}
                    className={`absolute z-50 rounded-[10px] p-1 ${className}`}
                    style={{ background: n.card, boxShadow: popover }}
                >
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

function MenuLabel({ children }: { children: React.ReactNode }) {
    return <div className="px-2 pb-1 pt-2 text-[12px] font-medium first:pt-1.5" style={{ color: n.soft }}>{children}</div>;
}

function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
    return (
        <button type="button" role="menuitemradio" aria-checked={selected} onClick={onClick} className="flex min-h-8 w-full items-center gap-2.5 rounded-md px-2 py-1 text-left text-[14px] transition-colors duration-100 hover:bg-[var(--hover)]" style={{ color: n.text }}>
            {children}
            <span className="ml-auto flex w-4 shrink-0 justify-center">{selected ? <Check size={15} strokeWidth={2} style={{ color: n.title }} /> : null}</span>
        </button>
    );
}

/** A machine other than Home Mac, as Notion shows a person on a row: a small round initial. */
function HostAvatar({ host }: { host: keyof typeof hosts }) {
    return (
        <span role="img" aria-label={`Runs on ${hosts[host].name}`} title={`Runs on ${hosts[host].name}`} className="flex size-[18px] shrink-0 items-center justify-center rounded-full text-[10.5px] font-semibold" style={{ background: "#3A3A3A", color: n.text }}>
            {hosts[host].short[0]}
        </span>
    );
}

// Left: the sidebar ---------------------------------------------------------------------------

function SidebarRow({ icon, label, active, onClick, children }: { icon: React.ReactNode; label: string; active: boolean; onClick: () => void; children?: React.ReactNode }) {
    return (
        <button
            type="button"
            onClick={onClick}
            aria-current={active ? "page" : undefined}
            className={`flex h-[30px] w-full items-center gap-2 rounded-md px-2 text-left text-[14px] font-medium transition-colors duration-100 ${active ? "bg-[var(--press)]" : "hover:bg-[var(--hover)]"}`}
            style={{ color: active ? n.title : n.text }}
        >
            <span className="flex w-[22px] shrink-0 justify-center" style={{ color: n.soft }}>
                {icon}
            </span>
            <span className="min-w-0 flex-1 truncate">{label}</span>
            {children}
        </button>
    );
}

function OrgSwitcher() {
    const [open, setOpen] = useState(false);
    const close = useCallback(() => setOpen(false), []);
    const ref = useDismiss<HTMLDivElement>(open, close);
    const org = organizations[0];
    return (
        <div ref={ref} className="relative px-2 pb-2.5 pt-1.5">
            <button type="button" onClick={() => setOpen(!open)} aria-expanded={open} aria-haspopup="menu" className="flex h-9 w-full items-center gap-2 rounded-md px-2 text-left transition-colors duration-100 hover:bg-[var(--hover)]">
                <span className="flex size-[22px] shrink-0 items-center justify-center rounded-[5px] text-[12px] font-semibold" style={{ background: "#3A3A3A", color: n.title }}>
                    {org.initial}
                </span>
                <span className="text-[14px] font-medium" style={{ color: n.text }}>
                    {org.name}
                </span>
                <ChevronDown size={13} strokeWidth={2} style={{ color: n.mute }} />
                <span className="ml-auto text-[12.5px] tabular-nums" style={{ color: n.mute }}>
                    {org.usage}% used
                </span>
            </button>
            <Menu open={open} className="bottom-full left-2 mb-1 w-[248px]">
                <MenuLabel>Accounts</MenuLabel>
                {organizations.map((item) => (
                    <MenuItem key={item.id} selected={item.id === org.id} onClick={close}>
                        <span className="flex size-[22px] shrink-0 items-center justify-center rounded-[5px] text-[12px] font-semibold" style={{ background: "#3A3A3A", color: n.title }}>
                            {item.initial}
                        </span>
                        <span className="min-w-0">
                            <span className="block text-[14px]">{item.name}</span>
                            <span className="block text-[12px]" style={{ color: n.mute }}>
                                {item.account}, {item.usage}% used
                            </span>
                        </span>
                    </MenuItem>
                ))}
            </Menu>
        </div>
    );
}

function Sidebar({ width, home, setHome, close }: { width: number; home: boolean; setHome: (home: boolean) => void; close: () => void }) {
    const { workspace, selectWorkspace, agentOf, newChat, openSearch } = useIde();
    const [folded, setFolded] = useState<Set<WorkspaceStatus>>(() => new Set(["done"]));
    const waiting = workspaces.filter((item) => agentOf(item.id) === "needs-you");
    const open = (id: string) => {
        selectWorkspace(id);
        setHome(false);
    };
    return (
        <aside className="flex h-full flex-col" style={{ width, background: n.side, boxShadow: `inset -1px 0 0 ${n.edge}` }} aria-label="Workspaces">
            <div className="flex h-11 shrink-0 items-center pl-4 pr-2">
                <Lights />
                <IconButton label="Hide the sidebar (⌘B)" onClick={close} className="ml-auto">
                    <ChevronsLeft size={17} strokeWidth={stroke} />
                </IconButton>
                <IconButton
                    label="New chat"
                    onClick={() => {
                        newChat();
                        setHome(false);
                    }}
                >
                    <SquarePen size={16} strokeWidth={stroke} />
                </IconButton>
            </div>
            <div className="px-2 pt-1.5">
                <button
                    type="button"
                    onClick={() => {
                        setHome(false);
                        openSearch();
                    }}
                    className="flex h-8 w-full items-center gap-2 rounded-lg px-2.5 text-left text-[14px] transition-colors duration-100 hover:bg-white/[0.07]"
                    style={{ background: "rgba(255,255,255,0.045)", boxShadow: `inset 0 0 0 1px ${n.edge}`, color: n.mute }}
                >
                    <Search size={15} strokeWidth={stroke} />
                    Search in the branch
                    <span className="ml-auto text-[12px]" style={{ color: n.faint }}>
                        {"⇧⌘F"}
                    </span>
                </button>
            </div>
            <nav className="mt-2.5 space-y-px px-2">
                <SidebarRow icon={<House size={17} strokeWidth={stroke} />} label="Home" active={home} onClick={() => setHome(true)} />
                <SidebarRow icon={<Inbox size={17} strokeWidth={stroke} />} label="Needs you" active={false} onClick={() => (waiting[0] ? open(waiting[0].id) : setHome(true))}>
                    {waiting.length ? (
                        <span className="flex h-[18px] min-w-[18px] items-center justify-center rounded-full px-1 text-[11.5px] font-semibold tabular-nums" style={{ background: n.orange, color: "#1C120A" }}>
                            {waiting.length}
                        </span>
                    ) : null}
                </SidebarRow>
            </nav>
            <div className="mt-4 min-h-0 flex-1 overflow-y-auto px-2 pb-3 [scrollbar-width:thin]">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    if (!rows.length) return null;
                    const isFolded = folded.has(group.id);
                    return (
                        <section key={group.id} className="mb-3">
                            <button
                                type="button"
                                onClick={() => setFolded((set) => {
                                    const next = new Set(set);
                                    if (next.has(group.id)) next.delete(group.id);
                                    else next.add(group.id);
                                    return next;
                                })}
                                aria-expanded={!isFolded}
                                className="group flex h-[26px] w-full items-center gap-1 rounded-md px-2 text-left text-[12px] font-medium transition-colors duration-100 hover:bg-[var(--hover)]"
                                style={{ color: n.soft }}
                            >
                                {group.label}
                                <span className="tabular-nums" style={{ color: n.faint }}>
                                    {rows.length}
                                </span>
                                <ChevronDown size={13} strokeWidth={2} className={`ml-0.5 opacity-0 transition-[opacity,transform] duration-150 group-hover:opacity-100 ${isFolded ? "-rotate-90 opacity-100" : ""}`} />
                            </button>
                            {isFolded ? null : (
                                <div className="mt-px space-y-px">
                                    {rows.map((row) => {
                                        const selected = !home && row.id === workspace.id;
                                        return (
                                            <button
                                                key={row.id}
                                                type="button"
                                                onClick={() => open(row.id)}
                                                aria-current={selected ? "page" : undefined}
                                                title={`${row.title}, ${row.branch}`}
                                                className={`flex h-[30px] w-full items-center gap-2 rounded-md px-2 text-left text-[14px] transition-colors duration-100 ${selected ? "bg-[var(--press)]" : "hover:bg-[var(--hover)]"}`}
                                            >
                                                <RepoIcon repo={row.repo} state={agentOf(row.id)} ring={n.side} />
                                                <span className="min-w-0 flex-1 truncate font-medium" style={{ color: selected ? n.title : n.text }}>
                                                    {row.title}
                                                </span>
                                                {row.host !== "home" ? <HostAvatar host={row.host} /> : null}
                                                <Counts added={row.added} removed={row.removed} className="text-[12px]" />
                                            </button>
                                        );
                                    })}
                                </div>
                            )}
                        </section>
                    );
                })}
            </div>
            <OrgSwitcher />
        </aside>
    );
}

// Top: the tabs of the window, as Notion's desktop app has them ------------------------------

function TabBar({ home, setHome, sidebarOpen, openSidebar }: { home: boolean; setHome: (home: boolean) => void; sidebarOpen: boolean; openSidebar: () => void }) {
    const { chats, chat, selectChat, newChat, center, openFiles, activeFile, openFile, closeFile, canGoBack, goBack, openKey } = useIde();
    const stripRef = useRef<HTMLDivElement>(null);
    // A file asked for from anywhere brings its tab into view.
    useEffect(() => {
        stripRef.current?.querySelector('[aria-selected="true"]')?.scrollIntoView({ block: "nearest", inline: "nearest" });
    }, [openKey, chat.id]);
    const tab = (active: boolean) => `group flex h-[30px] max-w-[220px] shrink-0 items-center gap-2 rounded-lg pl-2.5 text-[13.5px] transition-colors duration-100 ${active ? "text-[var(--title)]" : "text-[var(--soft)] hover:bg-[var(--hover)] hover:text-[var(--text)]"}`;
    const activeStyle = (active: boolean): React.CSSProperties | undefined => (active ? { background: n.page, boxShadow: `0 0 0 1px ${n.edge}` } : undefined);
    return (
        <div className="flex h-11 shrink-0 items-center gap-1 pr-3" style={{ background: n.side, paddingLeft: sidebarOpen ? 10 : 16, boxShadow: `inset 0 -1px 0 ${n.edge}` }}>
            {sidebarOpen ? null : (
                <>
                    <Lights />
                    <IconButton label="Show the sidebar (⌘B)" onClick={openSidebar} className="ml-3">
                        <ChevronsRight size={17} strokeWidth={stroke} />
                    </IconButton>
                </>
            )}
            <IconButton
                label="Back"
                disabled={!canGoBack}
                onClick={() => {
                    setHome(false);
                    goBack();
                }}
            >
                <ChevronLeft size={18} strokeWidth={stroke} />
            </IconButton>
            <div ref={stripRef} role="tablist" aria-label="Open pages" className="ml-1 flex min-w-0 items-center gap-1 overflow-x-auto [scrollbar-width:none]">
                <button type="button" role="tab" aria-selected={home} aria-label="Home" title="Home" onClick={() => setHome(true)} className={`${tab(home)} justify-center !px-0 w-[34px]`} style={activeStyle(home)}>
                    <House size={15} strokeWidth={stroke} />
                </button>
                {chats.map((item) => {
                    const active = !home && center === "chat" && item.id === chat.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            role="tab"
                            aria-selected={active}
                            onClick={() => {
                                selectChat(item.id);
                                setHome(false);
                            }}
                            className={`${tab(active)} pr-3`}
                            style={activeStyle(active)}
                        >
                            <MessageSquare size={14} strokeWidth={stroke} className="shrink-0" style={{ color: active ? n.soft : undefined }} />
                            <span className="truncate">{item.title}</span>
                            <StateMark state={item.state} size={6} />
                        </button>
                    );
                })}
                {openFiles.length ? <span className="mx-1 h-4 w-px shrink-0" style={{ background: n.line }} aria-hidden /> : null}
                {openFiles.map((path) => {
                    const active = !home && center === "code" && path === activeFile;
                    return (
                        <div key={path} className={`${tab(active)} pr-1`} style={activeStyle(active)}>
                            <button
                                type="button"
                                role="tab"
                                aria-selected={active}
                                title={path}
                                onClick={() => {
                                    openFile(path);
                                    setHome(false);
                                }}
                                className="flex min-w-0 items-center gap-2 rounded-sm"
                            >
                                <FileIcon path={path} size={14} />
                                <span className="truncate">{baseName(path)}</span>
                            </button>
                            <button
                                type="button"
                                aria-label={`Close ${baseName(path)}`}
                                title={`Close ${baseName(path)}`}
                                onClick={() => closeFile(path)}
                                className={`flex size-5 shrink-0 items-center justify-center rounded-[4px] transition-opacity duration-100 hover:bg-[var(--press)] focus-visible:opacity-100 ${active ? "opacity-100" : "opacity-0 group-hover:opacity-100"}`}
                                style={{ color: n.soft }}
                            >
                                <X size={13} strokeWidth={2} />
                            </button>
                        </div>
                    );
                })}
            </div>
            <IconButton
                label="New chat"
                onClick={() => {
                    newChat();
                    setHome(false);
                }}
            >
                <Plus size={17} strokeWidth={stroke} />
            </IconButton>
        </div>
    );
}

// The bar on top of the page: where you are, and the few things you can do to the page ------------

function PageBar({ home, setHome, peekOpen, togglePeek, terminalOpen, toggleTerminal }: { home: boolean; setHome: (home: boolean) => void; peekOpen: boolean; togglePeek: () => void; terminalOpen: boolean; toggleTerminal: () => void }) {
    const { workspace, center, activeFile, setCenter } = useIde();
    const crumb = "flex h-7 min-w-0 items-center gap-1.5 rounded-md px-1.5 text-[14px] transition-colors duration-100";
    const slash = (
        <span className="shrink-0 text-[14px]" style={{ color: n.faint }}>
            /
        </span>
    );
    if (home) {
        return (
            <div className="flex h-11 shrink-0 items-center gap-1 px-3">
                <span className={crumb} style={{ color: n.text }}>
                    <House size={16} strokeWidth={stroke} style={{ color: n.soft }} />
                    Home
                </span>
            </div>
        );
    }
    const file = center === "code" ? activeFile : null;
    return (
        <div className="flex h-11 shrink-0 items-center gap-0.5 px-3">
            <span className={`${crumb} shrink-0`} style={{ color: n.soft }}>
                <RepoIcon repo={workspace.repo} size={15} />
                {workspace.repo}
            </span>
            {slash}
            <button type="button" onClick={() => { setHome(false); setCenter("chat"); }} className={`${crumb} shrink-0 hover:bg-[var(--hover)]`} style={{ color: file ? n.soft : n.text }}>
                {workspace.title}
            </button>
            {file ? (
                <>
                    {slash}
                    <span className={`${crumb} shrink-0`} style={{ color: n.text }}>
                        <FileIcon path={file} size={15} />
                        {baseName(file)}
                    </span>
                </>
            ) : null}
            <span className="ml-2 flex min-w-0 items-center gap-1.5 text-[13px]" style={{ color: n.mute }} title={workspace.branch}>
                <GitBranch size={14} strokeWidth={stroke} className="shrink-0" />
                <span className="truncate">{workspace.branch}</span>
            </span>
            <span className="ml-2.5 flex shrink-0 items-center gap-1.5 text-[13px]" style={{ color: n.mute }}>
                <Monitor size={14} strokeWidth={stroke} />
                {hosts[workspace.host].name}
            </span>
            <div className="ml-auto flex shrink-0 items-center gap-1 pl-4">
                <button type="button" className="flex h-7 items-center gap-1.5 rounded-md px-2 text-[14px] transition-colors duration-100 hover:bg-[var(--hover)]" style={{ color: n.text }}>
                    <GitPullRequest size={15} strokeWidth={stroke} style={{ color: n.soft }} />
                    {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                </button>
                <IconButton label={terminalOpen ? "Hide the terminal (⌘J)" : "Show the terminal (⌘J)"} pressed={peekOpen && terminalOpen} onClick={toggleTerminal}>
                    <SquareTerminal size={16} strokeWidth={stroke} />
                </IconButton>
                <IconButton label={peekOpen ? "Close the side peek (⌥⌘B)" : "Open the side peek (⌥⌘B)"} pressed={peekOpen} onClick={togglePeek}>
                    <PanelRight size={16} strokeWidth={stroke} />
                </IconButton>
            </div>
        </div>
    );
}

// The chat, as a page ---------------------------------------------------------------------------

function Property({ icon: Icon, label, children }: { icon: LucideIcon; label: string; children: React.ReactNode }) {
    return (
        <div className="flex min-h-[34px] items-center">
            <span className="flex w-[148px] shrink-0 items-center gap-2 text-[14px]" style={{ color: n.soft }}>
                <Icon size={16} strokeWidth={stroke} className="shrink-0" />
                {label}
            </span>
            <div className="flex min-w-0 flex-1 items-center gap-2 text-[14px]" style={{ color: n.text }}>
                {children}
            </div>
        </div>
    );
}

function PageHeader({ showPeek }: { showPeek: (tab: SideTab) => void }) {
    const { workspace, chat, agentOf, changes, checks } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    const added = changes.reduce((sum, item) => sum + item.added, 0);
    const removed = changes.reduce((sum, item) => sum + item.removed, 0);
    const value = "-mx-1.5 flex h-7 items-center gap-2 rounded-md px-1.5 transition-colors duration-100 hover:bg-[var(--hover)]";
    return (
        <header>
            <RepoIcon repo={workspace.repo} size={50} />
            <h1 className="mt-5 text-[40px] font-bold leading-[1.15] tracking-[-0.018em]" style={{ color: n.title }}>
                {chat.title}
            </h1>
            <div className="mt-5">
                <Property icon={CircleDot} label="Status">
                    <Tag tone={statusTone[workspace.status]}>{statusLabel(workspace.status)}</Tag>
                </Property>
                <Property icon={Sparkles} label="Agent">
                    <StatusPill state={chat.messages.length ? chat.state : agentOf(workspace.id) === "working" ? "working" : "idle"} />
                    <span style={{ color: n.soft }}>{chat.model}</span>
                </Property>
                <Property icon={Diff} label="Changes">
                    <button type="button" onClick={() => showPeek("changes")} className={value}>
                        <Counts added={added} removed={removed} colored className="text-[14px]" />
                        <span style={{ color: n.soft }}>in {changes.length} {changes.length === 1 ? "file" : "files"}</span>
                    </button>
                </Property>
                <Property icon={ListChecks} label="Checks">
                    {checks.length ? (
                        <button type="button" onClick={() => showPeek("checks")} className={value}>
                            {passed} of {checks.length} passed
                            {checks.some((check) => check.state === "running") ? <Spinner size={11} label="A check is running" /> : null}
                        </button>
                    ) : (
                        <span style={{ color: n.mute }}>Empty</span>
                    )}
                </Property>
            </div>
            <div className="mt-5 h-px" style={{ background: n.line }} />
        </header>
    );
}

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const Icon = call.kind === "read" ? FileText : call.kind === "search" ? Search : call.kind === "edit" ? PencilLine : SquareTerminal;
    const verb = call.kind === "app" ? call.verb : call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-[30px] items-center gap-2.5 text-[14px]">
            <Icon size={15} strokeWidth={stroke} className="shrink-0" style={{ color: n.mute }} />
            <span className="w-[66px] shrink-0" style={{ color: n.soft }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} title={`Open ${call.path}`} className="flex min-w-0 items-center gap-1.5 rounded-[4px] px-1 -mx-1 underline decoration-white/20 underline-offset-[3px] transition-colors duration-100 hover:bg-[var(--hover)] hover:decoration-white/50" style={{ color: n.text }}>
                    <FileIcon path={call.path} size={14} />
                    <span className="truncate">{baseName(call.path)}</span>
                </button>
            ) : (
                <code className={`min-w-0 truncate ${mono} text-[12.5px]`} style={{ color: n.text }}>
                    {call.kind === "search" ? call.query : call.kind === "app" ? call.target : call.command}
                </code>
            )}
            <span className="ml-auto shrink-0 pl-3 text-[13px] tabular-nums" style={{ color: n.mute }}>
                {call.kind === "app" ? call.result : null}
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} colored className="text-[13px]" /> : null}
                {call.kind === "bash" ? (
                    <span style={{ color: call.ok ? undefined : n.red }}>
                        {call.result}, {call.seconds}s
                    </span>
                ) : null}
            </span>
        </div>
    );
}

/** A Notion toggle: one line that opens in place, its children indented under the text. */
function Toggle({ id, label, after, children }: { id: string; label: React.ReactNode; after?: React.ReactNode; children: React.ReactNode }) {
    const { openTools, toggleTools } = useIde();
    const reduce = useReducedMotion();
    const open = openTools.has(id);
    return (
        <div>
            <button type="button" onClick={() => toggleTools(id)} aria-expanded={open} className="-mx-1.5 flex min-h-[30px] w-[calc(100%+12px)] min-w-0 items-center gap-1 rounded-md px-1 text-left text-[15px] transition-colors duration-100 hover:bg-[var(--hover)]">
                <Caret open={open} />
                {label}
                {after}
            </button>
            <AnimatePresence initial={false}>
                {open ? (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: reduce ? 0 : 0.16, ease }} className="overflow-hidden">
                        <div className="pb-1 pl-[26px] pt-0.5">{children}</div>
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </div>
    );
}

/** A Notion callout. While the agent waits it is warm, with the three answers; after, it is a quiet grey line. */
function Approval({ block }: { block: Extract<ChatBlock, { type: "approval" }> }) {
    const { approval, answerApproval } = useIde();
    const host = hosts[block.host];
    if (approval !== "pending") {
        const denied = approval === "denied";
        return (
            <div className="flex items-center gap-3 rounded-lg px-3.5 py-2.5" style={{ background: "rgba(255,255,255,0.04)" }}>
                <span className="flex size-5 shrink-0 items-center justify-center rounded-[4px]" style={{ background: denied ? tag.red.fill : tag.green.fill }}>
                    {denied ? <X size={13} strokeWidth={2.5} style={{ color: n.title }} /> : <Check size={13} strokeWidth={2.5} style={{ color: n.title }} />}
                </span>
                <span className="shrink-0 text-[14px]" style={{ color: n.text }}>
                    {denied ? "Denied" : approval === "always" ? `Always allowed on ${host.name}` : `Allowed on ${host.name}`}
                </span>
                <code className={`ml-auto min-w-0 truncate ${mono} text-[12.5px]`} style={{ color: n.mute }}>
                    {block.command}
                </code>
            </div>
        );
    }
    return (
        <div className="flex gap-3 rounded-lg p-4" style={{ background: "rgba(217,135,79,0.11)", boxShadow: "inset 0 0 0 1px rgba(217,135,79,0.16)" }}>
            <span className="flex size-6 shrink-0 items-center justify-center" aria-hidden>
                <SquareTerminal size={20} strokeWidth={stroke} style={{ color: n.orange }} />
            </span>
            <div className="min-w-0 flex-1">
                <p className="text-[15px] leading-6" style={{ color: n.title }}>
                    <span className="font-semibold">{block.title}</span>
                    <span style={{ color: "#D6B59B" }}> on {host.name}</span>
                </p>
                <div className={`mt-2.5 rounded-md px-3 py-2.5 ${mono} text-[13px] leading-5`} style={{ background: "rgba(0,0,0,0.24)", color: n.title }}>
                    <span className="select-none" style={{ color: n.orange }}>
                        ${" "}
                    </span>
                    {block.command}
                </div>
                <div className="mt-3 flex items-center gap-2">
                    <button type="button" onClick={() => answerApproval("allowed")} className="h-8 rounded-md px-3.5 text-[14px] font-medium text-white transition-[filter] duration-100 hover:brightness-110" style={{ background: n.blue }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="h-8 rounded-md px-3 text-[14px] transition-colors duration-100 hover:bg-white/[0.1]" style={{ background: "rgba(255,255,255,0.06)", boxShadow: `inset 0 0 0 1px ${n.line}`, color: n.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="ml-auto h-8 rounded-md px-3 text-[14px] transition-colors duration-100 hover:bg-[var(--hover)]" style={{ color: "#D6B59B" }}>
                        Deny
                    </button>
                </div>
            </div>
        </div>
    );
}

function Prose({ text, className = "" }: { text: string; className?: string }) {
    return (
        <RichText
            text={text}
            className={`space-y-2 text-[16px] leading-[1.65] ${className}`}
            codeClassName={`whitespace-nowrap rounded-[4px] bg-[rgba(135,131,120,0.15)] px-[0.38em] py-[0.12em] ${mono} text-[0.85em] text-[#EE8078]`}
            linkClassName="mx-px cursor-pointer rounded-[3px] font-medium text-[var(--title)] underline decoration-white/25 decoration-1 underline-offset-[4px] transition-colors duration-100 hover:bg-[var(--hover)] hover:decoration-white/60"
            linkIcon={(path) => (
                <span className="mr-[3px] inline-block h-[15px] align-[-2px] [&>img]:block">
                    <FileIcon path={path} size={15} />
                </span>
            )}
            boldClassName="font-semibold text-[var(--title)]"
            bulletClassName="w-3 text-center text-[var(--text)]"
            listClassName="space-y-1"
        />
    );
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    if (block.type === "text") return <Prose text={block.text} />;
    if (block.type === "thinking") {
        return (
            <Toggle
                id={id}
                label={<span className="shrink-0" style={{ color: n.soft }}>Thought for {block.seconds}s</span>}
                after={<ThinkingPreview id={id} text={block.text} />}
            >
                <p className="text-[15px] leading-[1.6]" style={{ color: n.soft }}>
                    {block.text}
                </p>
            </Toggle>
        );
    }
    if (block.type === "tools") {
        const only = block.calls.length === 1 ? block.calls[0] : null;
        return (
            <Toggle
                id={id}
                label={<span className="min-w-0 truncate" style={{ color: n.soft }}>{block.summary}</span>}
                after={
                    only && only.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1.5 pl-3 text-[13.5px]" style={{ color: only.ok ? n.soft : n.red }}>
                            {only.ok ? <Check size={14} strokeWidth={2.25} style={{ color: n.green }} /> : <X size={14} strokeWidth={2.25} />}
                            {only.result}
                        </span>
                    ) : null
                }
            >
                {block.calls.map((call, index) => (
                    <ToolLine key={index} call={call} />
                ))}
            </Toggle>
        );
    }
    return <Approval block={block} />;
}

/** The first words of a thought, after its label, until the toggle opens. */
function ThinkingPreview({ id, text }: { id: string; text: string }) {
    const { openTools } = useIde();
    if (openTools.has(id)) return null;
    return (
        <span className="ml-1.5 min-w-0 truncate" style={{ color: n.mute }}>
            {text}
        </span>
    );
}

function Message({ message, model }: { message: ChatMessage; model: string }) {
    if (message.role === "user") {
        return (
            <div className="group flex flex-col items-end">
                <div className="max-w-[84%] rounded-[18px] px-4 py-2.5" style={{ background: "rgba(255,255,255,0.065)" }}>
                    {message.blocks.map((block, index) => (block.type === "text" ? <Prose key={index} text={block.text} className="!leading-[1.55]" /> : null))}
                </div>
                <span className="mt-1.5 pr-1.5 text-[12px] tabular-nums" style={{ color: n.mute }}>
                    {message.time}
                </span>
            </div>
        );
    }
    return (
        <div className="space-y-3">
            {message.blocks.map((block, index) => (
                <Block key={index} block={block} id={`${message.id}-${index}`} />
            ))}
            <p className="pt-0.5 text-[12.5px] tabular-nums" style={{ color: n.mute }}>
                {model} at {message.time}
                {message.seconds ? `, worked for ${message.seconds}s` : ""}
            </p>
        </div>
    );
}

const starters: { icon: LucideIcon; label: string; text: string }[] = [
    { icon: FileSearch, label: "Review the changes", text: "Review the diff before I open the PR. Only real bugs." },
    { icon: FlaskConical, label: "Run the tests", text: "Run the tests and tell me what fails." },
    { icon: BookOpen, label: "Explain this branch", text: "Explain what this branch changes, in a few lines." },
];

/** A new chat is an empty Notion page: a grey prompt and a few ways to start. */
function EmptyChat() {
    const { workspace, setDraft } = useIde();
    return (
        <div className="mt-6">
            <p className="text-[16px]" style={{ color: n.mute }}>
                Ask anything about {workspace.title}. It runs on {hosts[workspace.host].name}.
            </p>
            <div className="mt-4 space-y-px">
                {starters.map((item) => (
                    <button key={item.label} type="button" onClick={() => setDraft(item.text)} className="-mx-2 flex h-9 w-[calc(100%+16px)] items-center gap-2.5 rounded-md px-2 text-left text-[15px] transition-colors duration-100 hover:bg-[var(--hover)]" style={{ color: n.soft }}>
                        <item.icon size={17} strokeWidth={stroke} />
                        {item.label}
                    </button>
                ))}
            </div>
        </div>
    );
}

function ChatPage({ showPeek }: { showPeek: (tab: SideTab) => void }) {
    const { chat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <div className="relative flex min-h-0 flex-1 flex-col">
            <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto" style={{ maskImage: fadeTop, WebkitMaskImage: fadeTop }}>
                <div className={`${column} pb-[188px] pt-12`}>
                    <PageHeader showPeek={showPeek} />
                    {chat.messages.length === 0 ? <EmptyChat /> : null}
                    <div className="mt-8 space-y-8">
                        {chat.messages.map((message) => (
                            <Message key={message.id} message={message} model={chat.model} />
                        ))}
                        {chat.state === "working" ? (
                            <div className="flex items-center gap-2.5 text-[15px]" role="status">
                                <Spinner size={13} />
                                <span className="v12-shimmer">{chat.model} is working</span>
                            </div>
                        ) : null}
                    </div>
                </div>
            </div>
            <Composer />
        </div>
    );
}

// The composer: Notion AI's box, at the foot of the page ----------------------------------------

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const close = useCallback(() => setMenu(null), []);
    const menuRef = useDismiss<HTMLDivElement>(menu !== null, close);
    const textRef = useRef<HTMLTextAreaElement>(null);
    // The box grows with the text, up to about eight lines.
    useLayoutEffect(() => {
        const element = textRef.current;
        if (!element) return;
        element.style.height = "0px";
        element.style.height = `${Math.min(element.scrollHeight, 200)}px`;
    }, [draft]);
    const agents = [...new Set(models.map((item) => item.agent))];
    const picker = (open: boolean) => `flex h-7 items-center gap-1 rounded-md px-2 text-[13.5px] transition-colors duration-100 ${open ? "bg-[var(--press)] text-[var(--text)]" : "text-[var(--soft)] hover:bg-[var(--hover)] hover:text-[var(--text)]"}`;
    const ready = draft.trim().length > 0;
    return (
        <div className="pointer-events-none absolute inset-x-0 bottom-0">
            <div className="h-12" style={{ background: `linear-gradient(to bottom, rgba(25,25,25,0), ${n.page})` }} />
            <div className="pb-5" style={{ background: n.page }}>
                <div className={`pointer-events-auto ${column}`}>
                    <div ref={menuRef} className="relative rounded-[16px] shadow-[0_0_0_1px_rgba(255,255,255,0.094),0_12px_32px_-8px_rgba(0,0,0,0.5)] transition-shadow duration-150 focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.2),0_12px_32px_-8px_rgba(0,0,0,0.55)]" style={{ background: n.card }}>
                        <textarea
                            ref={textRef}
                            value={draft}
                            rows={1}
                            onChange={(event) => setDraft(event.target.value)}
                            onKeyDown={(event) => {
                                if (event.key === "Enter" && !event.shiftKey && !event.nativeEvent.isComposing) {
                                    event.preventDefault();
                                    send();
                                }
                            }}
                            placeholder="Ask for a change"
                            aria-label="Message"
                            className="block w-full resize-none bg-transparent px-4 pb-1 pt-3.5 text-[15.5px] leading-6 outline-none placeholder:text-[#6F6F6F]"
                            style={{ color: n.title }}
                        />
                        <div className="flex items-center gap-0.5 px-2 pb-2 pt-1">
                            <IconButton label="Attach a file">
                                <Paperclip size={16} strokeWidth={stroke} />
                            </IconButton>
                            <button type="button" data-shot="model" onClick={() => setMenu(menu === "model" ? null : "model")} aria-expanded={menu === "model"} aria-haspopup="menu" className={picker(menu === "model")}>
                                <Sparkles size={14} strokeWidth={stroke} />
                                {model.name}
                                <ChevronDown size={13} strokeWidth={2} style={{ color: n.mute }} />
                            </button>
                            <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} aria-expanded={menu === "effort"} aria-haspopup="menu" className={picker(menu === "effort")}>
                                {effort}
                                <ChevronDown size={13} strokeWidth={2} style={{ color: n.mute }} />
                            </button>
                            <span className="ml-auto mr-1.5 flex items-center gap-1.5 text-[12.5px]" style={{ color: n.mute }}>
                                <Monitor size={13} strokeWidth={stroke} />
                                Runs on {hosts[workspace.host].name}
                            </span>
                            <IconButton label="Dictate">
                                <Mic size={16} strokeWidth={stroke} />
                            </IconButton>
                            <button
                                type="button"
                                aria-label="Send"
                                title="Send (Enter)"
                                disabled={!ready}
                                onClick={send}
                                className="ml-1 flex size-7 items-center justify-center rounded-full transition-colors duration-150"
                                style={{ background: ready ? n.blue : "rgba(255,255,255,0.08)", color: ready ? "#fff" : n.faint }}
                            >
                                <ArrowUp size={16} strokeWidth={2.25} />
                            </button>
                        </div>
                        <Menu open={menu === "model"} className="bottom-full left-10 mb-2 w-[368px]">
                            {agents.map((agent) => (
                                <Fragment key={agent}>
                                    <MenuLabel>{agent}</MenuLabel>
                                    {models
                                        .filter((item) => item.agent === agent)
                                        .map((item) => (
                                            <MenuItem
                                                key={item.id}
                                                selected={item.id === model.id}
                                                onClick={() => {
                                                    setModel(item.id);
                                                    close();
                                                }}
                                            >
                                                <span className="shrink-0">{item.name}</span>
                                                <span className="min-w-0 truncate text-[12.5px]" style={{ color: n.mute }}>
                                                    {item.note}
                                                </span>
                                            </MenuItem>
                                        ))}
                                </Fragment>
                            ))}
                        </Menu>
                        <Menu open={menu === "effort"} className="bottom-full left-[150px] mb-2 w-[200px]">
                            <MenuLabel>Effort</MenuLabel>
                            {efforts.map((item) => (
                                <MenuItem
                                    key={item}
                                    selected={item === effort}
                                    onClick={() => {
                                        setEffort(item);
                                        close();
                                    }}
                                >
                                    {item}
                                </MenuItem>
                            ))}
                        </Menu>
                    </div>
                </div>
            </div>
        </div>
    );
}

// A file, as a page with one big code block -------------------------------------------------------

function CodePage({ path }: { path: string }) {
    const { setCenter, chat, changes } = useIde();
    const change = changes.find((item) => item.path === path);
    return (
        <div className="relative flex min-h-0 flex-1 flex-col">
            <header className="shrink-0 px-12 pb-4 pt-5">
                <div className="flex items-center gap-3">
                    <FileIcon path={path} size={30} />
                    <h1 className="min-w-0 truncate text-[30px] font-bold tracking-[-0.015em]" style={{ color: n.title }}>
                        {baseName(path)}
                    </h1>
                </div>
                <div className="mt-3 flex items-center gap-2 text-[13.5px]" style={{ color: n.soft }}>
                    <Tag>{languageOf(path)}</Tag>
                    {change ? (
                        <Tag>
                            <Counts added={change.added} removed={change.removed} colored className="text-[13px]" />
                        </Tag>
                    ) : null}
                    <span className="ml-1 min-w-0 truncate" style={{ color: n.mute }}>
                        {dirName(path)}
                    </span>
                    <span className="ml-auto shrink-0 pl-4 text-[13px]" style={{ color: n.mute }}>
                        Hold {"⌘"} and click a name to open its definition
                    </span>
                </div>
            </header>
            <div className="mx-12 mb-6 min-h-0 flex-1 overflow-auto rounded-lg [scrollbar-width:thin]" style={{ background: n.side, boxShadow: `inset 0 0 0 1px ${n.edge}` }}>
                <CodeView path={path} syntax={syntax} chrome={codeChrome} className={`${mono} text-[13px] leading-[21px]`} gutterWidth={58} padTop={14} />
            </div>
            <button
                type="button"
                onClick={() => setCenter("chat")}
                className="absolute bottom-11 right-[72px] flex h-10 items-center gap-2 rounded-full pl-3.5 pr-4 text-[14px] font-medium transition-colors duration-100 hover:bg-[#2C2C2C]"
                style={{ background: n.card, color: n.title, boxShadow: popover }}
            >
                <MessageSquare size={16} strokeWidth={stroke} style={{ color: n.soft }} />
                Back to {chat.title}
            </button>
        </div>
    );
}

// Home: every workspace as a Notion database, on a board or in a table ----------------------------

function HomePage({ open }: { open: (id: string) => void }) {
    const { agentOf } = useIde();
    const [view, setView] = useStored<"board" | "table">("v12.homeView", "board");
    const waiting = workspaces.filter((item) => agentOf(item.id) === "needs-you").length;
    const views: { id: "board" | "table"; label: string; icon: LucideIcon }[] = [
        { id: "board", label: "Board", icon: SquareKanban },
        { id: "table", label: "Table", icon: Table2 },
    ];
    return (
        <div className="min-h-0 flex-1 overflow-auto [scrollbar-width:thin]">
            <div className="px-24 pb-20 pt-12">
                <House size={48} strokeWidth={1.5} style={{ color: n.soft }} aria-hidden />
                <h1 className="mt-5 text-[40px] font-bold leading-[1.15] tracking-[-0.018em]" style={{ color: n.title }}>
                    Workspaces
                </h1>
                <p className="mt-2 text-[16px]" style={{ color: n.mute }}>
                    {workspaces.length} workspaces, {waiting === 1 ? "1 needs you" : `${waiting} need you`}.
                </p>
                <div className="mt-7 flex h-10 items-center gap-1" role="tablist" aria-label="Views" style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}>
                    {views.map((item) => {
                        const active = item.id === view;
                        return (
                            <div key={item.id} className="relative flex h-full items-center">
                                <button type="button" role="tab" aria-selected={active} onClick={() => setView(item.id)} className="flex h-7 items-center gap-1.5 rounded-md px-2 text-[14px] transition-colors duration-100 hover:bg-[var(--hover)]" style={{ color: active ? n.title : n.soft }}>
                                    <item.icon size={15} strokeWidth={stroke} />
                                    {item.label}
                                </button>
                                {active ? <span className="absolute inset-x-1 bottom-0 h-[2px] rounded-full" style={{ background: n.text }} /> : null}
                            </div>
                        );
                    })}
                </div>
                {view === "board" ? <Board open={open} /> : <Table open={open} />}
            </div>
        </div>
    );
}

function Board({ open }: { open: (id: string) => void }) {
    const { agentOf } = useIde();
    return (
        <div className="mt-5 flex items-start gap-3">
            {statusGroups.map((group) => {
                const rows = workspaces.filter((item) => item.status === group.id);
                return (
                    <section key={group.id} className="w-[276px] shrink-0" aria-label={group.label}>
                        <div className="flex h-8 items-center gap-2 px-1">
                            <Tag tone={statusTone[group.id]}>{group.label}</Tag>
                            <span className="text-[14px] tabular-nums" style={{ color: n.mute }}>
                                {rows.length}
                            </span>
                        </div>
                        <div className="mt-1.5 space-y-2">
                            {rows.map((row) => {
                                const state = agentOf(row.id);
                                return (
                                    <button
                                        key={row.id}
                                        type="button"
                                        onClick={() => open(row.id)}
                                        className="block w-full rounded-[10px] px-3 pb-3 pt-2.5 text-left transition-colors duration-100 hover:bg-[#2B2B2B]"
                                        style={{ background: n.card, boxShadow: "0 0 0 1px rgba(255,255,255,0.05), 0 2px 4px rgba(0,0,0,0.2)" }}
                                    >
                                        <span className="flex items-center gap-2">
                                            <RepoIcon repo={row.repo} size={16} />
                                            <span className="min-w-0 truncate text-[14px] font-medium" style={{ color: n.title }}>
                                                {row.title}
                                            </span>
                                        </span>
                                        <span className="mt-1.5 line-clamp-2 block text-[13px] leading-[1.45]" style={{ color: n.soft }}>
                                            {row.preview}
                                        </span>
                                        <span className="mt-2.5 flex flex-wrap items-center gap-1.5">
                                            {state !== "idle" ? <StatusPill state={state} small /> : null}
                                            {row.host !== "home" ? (
                                                <span className="inline-flex h-5 items-center rounded-[4px] px-1.5 text-[12px]" style={{ background: tag.default.fill, color: "rgba(255,255,255,0.8)" }}>
                                                    {hosts[row.host].name}
                                                </span>
                                            ) : null}
                                            {row.pr ? (
                                                <span className="inline-flex h-5 items-center gap-1 rounded-[4px] px-1.5 text-[12px]" style={{ background: tag.default.fill, color: "rgba(255,255,255,0.8)" }}>
                                                    <GitPullRequest size={12} strokeWidth={2} />#{row.pr}
                                                </span>
                                            ) : null}
                                            <Counts added={row.added} removed={row.removed} colored className="ml-auto text-[12px]" />
                                        </span>
                                    </button>
                                );
                            })}
                        </div>
                    </section>
                );
            })}
        </div>
    );
}

function Table({ open }: { open: (id: string) => void }) {
    const { agentOf } = useIde();
    const rows = statusGroups.flatMap((group) => workspaces.filter((item) => item.status === group.id));
    const cols = "grid grid-cols-[minmax(220px,1.6fr)_118px_132px_112px_minmax(180px,1.2fr)_76px]";
    const cell = "flex min-w-0 items-center gap-2 px-2.5";
    const head: { icon: LucideIcon; label: string }[] = [
        { icon: Type, label: "Name" },
        { icon: CircleDot, label: "Status" },
        { icon: Sparkles, label: "Agent" },
        { icon: Monitor, label: "Runs on" },
        { icon: GitBranch, label: "Branch" },
        { icon: Clock, label: "Edited" },
    ];
    return (
        <div className="mt-1 min-w-[940px]" role="table">
            <div role="row" className={`${cols} h-9 text-[13.5px]`} style={{ color: n.soft, boxShadow: `inset 0 -1px 0 ${n.line}` }}>
                {head.map((item, index) => (
                    <span key={item.label} role="columnheader" className={cell} style={{ boxShadow: index ? `inset 1px 0 0 ${n.line}` : undefined }}>
                        <item.icon size={14} strokeWidth={stroke} className="shrink-0" />
                        {item.label}
                    </span>
                ))}
            </div>
            {rows.map((row) => (
                <button key={row.id} type="button" role="row" onClick={() => open(row.id)} className={`${cols} h-[38px] w-full text-left text-[14px] transition-colors duration-100 hover:bg-[var(--hover)]`} style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}>
                    <span role="cell" className={cell}>
                        <RepoIcon repo={row.repo} size={16} />
                        <span className="truncate font-medium" style={{ color: n.title }}>
                            {row.title}
                        </span>
                        <Counts added={row.added} removed={row.removed} className="ml-auto text-[12px]" />
                    </span>
                    <span role="cell" className={cell} style={{ boxShadow: `inset 1px 0 0 ${n.line}` }}>
                        <Tag tone={statusTone[row.status]}>{statusLabel(row.status)}</Tag>
                    </span>
                    <span role="cell" className={cell} style={{ boxShadow: `inset 1px 0 0 ${n.line}` }}>
                        <StatusPill state={agentOf(row.id)} small />
                    </span>
                    <span role="cell" className={cell} style={{ boxShadow: `inset 1px 0 0 ${n.line}`, color: n.text }}>
                        {hosts[row.host].name}
                    </span>
                    <span role="cell" className={cell} style={{ boxShadow: `inset 1px 0 0 ${n.line}`, color: n.soft }}>
                        <span className="truncate">{row.branch}</span>
                    </span>
                    <span role="cell" className={cell} style={{ boxShadow: `inset 1px 0 0 ${n.line}`, color: n.mute }}>
                        {row.updated}
                    </span>
                </button>
            ))}
        </div>
    );
}

// Right: the side peek, with the branch's changes, files, checks and search -------------------------

function DiffBody() {
    const { changes, selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    if (!change) {
        return (
            <p className="px-5 pt-4 text-[14px]" style={{ color: n.mute }}>
                No changes in this branch yet.
            </p>
        );
    }
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="max-h-[40%] shrink-0 overflow-y-auto px-2 pb-2 pt-2">
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            aria-current={selected ? "true" : undefined}
                            title={item.path}
                            className={`flex h-8 w-full items-center gap-2 rounded-md px-2 text-left text-[14px] transition-colors duration-100 ${selected ? "bg-[var(--press)]" : "hover:bg-[var(--hover)]"}`}
                        >
                            <FileIcon path={item.path} size={16} />
                            <span className="shrink-0" style={{ color: selected ? n.title : n.text }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: n.mute }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} colored />
                        </button>
                    );
                })}
            </div>
            <div className={`mx-3 mb-3 min-h-0 flex-1 overflow-auto rounded-lg ${mono} text-[12.5px] leading-[21px] [scrollbar-width:thin]`} style={{ background: n.well, boxShadow: `inset 0 0 0 1px ${n.edge}` }}>
                <div className="min-w-max py-2.5">
                    {change.diff.map((line, index) => {
                        if (line.kind === "hunk") {
                            // The raw "@@ -6,10 +6,14 @@" says nothing to a reader. The name of the place does.
                            const place = line.text.replace(/^@@.*?@@\s*/, "");
                            return (
                                <div key={index} className={`whitespace-pre px-4 font-system text-[12.5px] ${index === 0 ? "pb-1" : "pb-1 pt-4"}`} style={{ color: n.mute }}>
                                    {place ? `In ${place.replace(/\s*\{$/, "")}` : `From line ${change.diff[index + 1]?.newLine ?? 1}`}
                                </div>
                            );
                        }
                        const tone = line.kind === "add" ? n.green : line.kind === "del" ? n.red : undefined;
                        return (
                            <button
                                key={index}
                                type="button"
                                onClick={() => openFile(change.path, line.newLine)}
                                title={line.newLine ? `Open at line ${line.newLine}` : "Open the file"}
                                className="flex w-full whitespace-pre text-left transition-shadow duration-100 hover:shadow-[inset_0_0_0_999px_rgba(255,255,255,0.04)]"
                                style={{ background: line.kind === "add" ? "rgba(90,171,126,0.12)" : line.kind === "del" ? "rgba(229,98,92,0.12)" : undefined }}
                            >
                                <span className="w-[44px] shrink-0 select-none text-right tabular-nums" style={{ color: tone ?? n.faint, opacity: tone ? 0.7 : 1 }}>
                                    {line.newLine ?? line.oldLine}
                                </span>
                                <span className="w-7 shrink-0 select-none text-center" style={{ color: tone }}>
                                    {line.kind === "add" ? "+" : line.kind === "del" ? "−" : ""}
                                </span>
                                <span className="pr-10">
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

/** The branch as Notion's page tree: a triangle to open a folder, colorful icons, a dot on what changed. */
function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile, center } = useIde();
    const row = "flex h-[28px] w-full items-center gap-1.5 rounded-md pr-2.5 text-left text-[14px] transition-colors duration-100";
    return (
        <>
            {nodes.map((node) => {
                if (node.kind === "file") {
                    const active = center === "code" && node.path === activeFile;
                    return (
                        <button key={node.path} type="button" onClick={() => openFile(node.path)} className={`${row} ${active ? "bg-[var(--press)]" : "hover:bg-[var(--hover)]"}`} style={{ paddingLeft: 26 + depth * 18, color: active ? n.title : n.text }}>
                            <FileIcon path={node.path} size={16} />
                            <span className="truncate">{node.name}</span>
                            {node.mark ? <span role="img" aria-label="Changed" title="Changed in this branch" className="ml-auto size-[6px] shrink-0 rounded-full" style={{ background: node.mark === "M" ? n.soft : n.green }} /> : null}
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
                const isOpen = expanded.has(last.path);
                const target = last.path;
                return (
                    <div key={node.path}>
                        <button type="button" onClick={() => toggleFolder(target)} aria-expanded={isOpen} className={`${row} hover:bg-[var(--hover)]`} style={{ paddingLeft: 4 + depth * 18, color: n.text }}>
                            <Caret open={isOpen} color={n.mute} />
                            <FolderIcon path={last.path} open={isOpen} size={16} />
                            <span className="truncate">
                                {chain.map((item, index) => (
                                    <Fragment key={item.path}>
                                        {index > 0 ? <span style={{ color: n.faint }}> / </span> : null}
                                        {item.name}
                                    </Fragment>
                                ))}
                            </span>
                        </button>
                        {isOpen && last.children ? <Tree nodes={last.children} depth={depth + 1} /> : null}
                    </div>
                );
            })}
        </>
    );
}

/** Checks as Notion to-dos: a ticked box for a pass, a red box for a failure, a turning one while it runs. */
function ChecksBody() {
    const { checks } = useIde();
    if (!checks.length) {
        return (
            <p className="px-5 pt-4 text-[14px]" style={{ color: n.mute }}>
                No checks ran on this branch.
            </p>
        );
    }
    return (
        <div className="px-3 pt-2">
            {checks.map((check) => (
                <div key={check.name} className="flex h-9 items-center gap-3 px-2 text-[14px]">
                    <span className="flex size-4 shrink-0 items-center justify-center">
                        {check.state === "passed" ? (
                            <span className="flex size-4 items-center justify-center rounded-[3px]" style={{ background: n.blue }} role="img" aria-label="Passed">
                                <Check size={12} strokeWidth={3} color="#fff" />
                            </span>
                        ) : null}
                        {check.state === "failed" ? (
                            <span className="flex size-4 items-center justify-center rounded-[3px]" style={{ background: n.red }} role="img" aria-label="Failed">
                                <X size={12} strokeWidth={3} color="#fff" />
                            </span>
                        ) : null}
                        {check.state === "running" ? <Spinner size={14} label="Running" /> : null}
                        {check.state === "skipped" ? (
                            <span className="flex size-4 items-center justify-center rounded-[3px]" style={{ boxShadow: `inset 0 0 0 1.5px ${n.faint}` }} role="img" aria-label="Skipped">
                                <Minus size={11} strokeWidth={2.5} style={{ color: n.mute }} />
                            </span>
                        ) : null}
                    </span>
                    <span style={{ color: check.state === "skipped" ? n.mute : n.text }}>{check.name}</span>
                    <span className="ml-auto text-[13px] tabular-nums" style={{ color: n.mute }}>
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
            <div className="shrink-0 px-3 pb-1 pt-3">
                <label className="flex h-9 items-center gap-2 rounded-md px-2.5 shadow-[inset_0_0_0_1px_rgba(255,255,255,0.05)] transition-shadow duration-100 focus-within:shadow-[inset_0_0_0_1px_rgba(35,131,226,0.6),0_0_0_2px_rgba(35,131,226,0.28)]" style={{ background: "rgba(255,255,255,0.055)" }}>
                    <Search size={16} strokeWidth={stroke} className="shrink-0" style={{ color: n.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[#6F6F6F]"
                        style={{ color: n.title }}
                    />
                </label>
                <p className="mt-2.5 px-1 text-[12.5px]" style={{ color: n.mute }}>
                    {results.length ? `${resultCount} results in ${results.length} ${results.length === 1 ? "file" : "files"}` : query.trim().length < 2 ? "Type two letters or more." : "Nothing found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-4 [scrollbar-width:thin]">
                {results.map((file) => (
                    <div key={file.path} className="mt-2.5">
                        <div className="flex h-8 items-center gap-2 px-2 text-[14px]" title={file.path}>
                            <FileIcon path={file.path} size={16} />
                            <span className="shrink-0 font-medium" style={{ color: n.title }}>
                                {baseName(file.path)}
                            </span>
                            <span className="min-w-0 truncate text-[12.5px]" style={{ color: n.mute }}>
                                {dirName(file.path)}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-7 w-full items-center gap-3 rounded-md pl-2 pr-2 text-left transition-colors duration-100 hover:bg-[var(--hover)]">
                                <span className={`w-6 shrink-0 text-right ${mono} text-[11.5px] tabular-nums`} style={{ color: n.faint }}>
                                    {match.line}
                                </span>
                                <span className={`truncate ${mono} text-[12.5px]`} style={{ color: n.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[2px] bg-[rgba(202,152,73,0.34)] text-[#F3E3C8]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

const termColor: Record<TermLine["kind"], string> = { prompt: n.title, out: n.soft, ok: n.soft, err: n.red, dim: n.mute, head: n.text };

function TerminalBody({ height }: { height: number }) {
    const { terminals, terminalId, terminalCwd } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const ref = useRef<HTMLDivElement>(null);
    // A terminal shows its last line, where the caret is.
    useEffect(() => {
        const element = ref.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [terminalId, height]);
    if (!terminal) return null;
    const prompt = (
        <>
            <span style={{ color: n.mute }}>{terminalCwd}</span>
            <span style={{ color: n.faint }}> {"❯"} </span>
        </>
    );
    return (
        <div className="px-3 pb-3">
            <div className="rounded-lg" style={{ background: n.well, boxShadow: `inset 0 0 0 1px ${n.edge}` }}>
                <div ref={ref} className={`overflow-y-auto px-4 py-3 ${mono} text-[12.5px] leading-[20px] [scrollbar-width:thin]`} style={{ height, maskImage: fadeTop, WebkitMaskImage: fadeTop }}>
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
                                    {pieceIndex > 0 ? <span style={{ color: n.green }}>{"✔"}</span> : null}
                                    {piece}
                                </Fragment>
                            ))}
                        </div>
                    ),
                )}
                {terminal.running ? null : (
                    <div className="mt-2">
                        {prompt}
                        <span className="ide-caret inline-block h-[15px] w-[7px] translate-y-[3px] rounded-[1px]" style={{ background: n.soft }} />
                    </div>
                )}
                </div>
            </div>
        </div>
    );
}

function Peek({ width, setWidth, terminalOpen, setTerminalOpen, terminalHeight, setTerminalHeight }: { width: number; setWidth: (value: number) => void; terminalOpen: boolean; setTerminalOpen: (open: boolean) => void; terminalHeight: number; setTerminalHeight: (value: number) => void }) {
    const { sideTab, setSideTab, openSearch, changes, checks, fileTree, terminals, terminalId, setTerminalId } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    const tabs: { id: SideTab; label: string; icon: LucideIcon; count?: string }[] = [
        { id: "changes", label: "Changes", icon: Diff, count: String(changes.length) },
        { id: "files", label: "Files", icon: FileText },
        { id: "checks", label: "Checks", icon: ListChecks, count: checks.length ? `${passed}/${checks.length}` : undefined },
        { id: "search", label: "Search", icon: Search },
    ];
    return (
        <aside className="relative flex h-full flex-col" style={{ width, background: n.side, boxShadow: `inset 1px 0 0 ${n.edge}` }} aria-label="Side peek">
            <Sash axis="x" value={width} set={setWidth} min={sizes.peek.min} max={sizes.peek.max} invert className="-left-[3px]" color={sashColor} />
            <div className="flex h-11 shrink-0 items-center gap-0.5 px-2" role="tablist" aria-label="Branch" style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}>
                {tabs.map((tab) => {
                    const active = tab.id === sideTab;
                    return (
                        <div key={tab.id} className="relative flex h-full items-center">
                            <button
                                type="button"
                                role="tab"
                                aria-selected={active}
                                data-shot={tab.id === "files" || tab.id === "checks" ? tab.id : undefined}
                                onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))}
                                className="flex h-7 items-center gap-1.5 rounded-md px-2 text-[14px] transition-colors duration-100 hover:bg-[var(--hover)]"
                                style={{ color: active ? n.title : n.soft }}
                            >
                                <tab.icon size={15} strokeWidth={stroke} />
                                {tab.label}
                                {tab.count ? (
                                    <span className="text-[12.5px] tabular-nums" style={{ color: n.mute }}>
                                        {tab.count}
                                    </span>
                                ) : null}
                            </button>
                            {active ? <span className="absolute inset-x-1 bottom-0 h-[2px] rounded-full" style={{ background: n.text }} /> : null}
                        </div>
                    );
                })}
            </div>
            <div className="relative flex min-h-0 flex-1 flex-col">
                {sideTab === "changes" ? <DiffBody /> : null}
                {sideTab === "files" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-4 pt-2 [scrollbar-width:thin]">
                        <Tree nodes={fileTree} depth={0} />
                    </div>
                ) : null}
                {sideTab === "checks" ? <ChecksBody /> : null}
                {sideTab === "search" ? <SearchBody /> : null}
            </div>
            <section className="relative shrink-0" style={{ boxShadow: `inset 0 1px 0 ${n.line}` }} aria-label="Terminal">
                {terminalOpen ? <Sash axis="y" value={terminalHeight} set={setTerminalHeight} min={sizes.terminal.min} max={sizes.terminal.max} invert className="-top-[3px]" color={sashColor} /> : null}
                <div className="flex h-10 items-center gap-0.5 px-2" role="tablist" aria-label="Terminals">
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
                                className={`flex h-7 items-center gap-1.5 rounded-md px-2 text-[13.5px] transition-colors duration-100 ${active ? "bg-[var(--press)]" : "hover:bg-[var(--hover)]"}`}
                                style={{ color: active ? n.title : n.soft }}
                            >
                                <SquareTerminal size={14} strokeWidth={stroke} />
                                {item.title}
                                <span className="text-[12.5px]" style={{ color: n.mute }}>
                                    {hosts[item.host].name}
                                </span>
                            </button>
                        );
                    })}
                    <IconButton label={terminalOpen ? "Hide the terminal (⌘J)" : "Show the terminal (⌘J)"} onClick={() => setTerminalOpen(!terminalOpen)} className="ml-auto">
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

export default function NotionDesign() {
    const { center, activeFile, searchFocusKey, selectWorkspace, setSideTab } = useIde();
    const { sidebarOpen, setSidebarOpen, toolsOpen, setToolsOpen, terminalOpen, setTerminalOpen } = usePanels();
    const [sidebarWidth, setSidebarWidth] = useStored("v12.sidebar", sizes.sidebar.initial);
    const [peekWidth, setPeekWidth] = useStored("v12.peek", sizes.peek.initial);
    const [terminalHeight, setTerminalHeight] = useStored("v12.terminal", sizes.terminal.initial);
    const [home, setHome] = useState(false);

    // Search lives in the side peek, so cmd-shift-F leaves Home for the workspace.
    useEffect(() => {
        if (searchFocusKey > 0) setHome(false);
    }, [searchFocusKey]);

    const file = !home && center === "code" ? activeFile : null;
    const showPeek = (tab: SideTab) => {
        setSideTab(tab);
        setToolsOpen(true);
    };
    const open = (id: string) => {
        selectWorkspace(id);
        setHome(false);
    };

    return (
        <div className="v12 flex h-[100dvh] min-w-[1180px] overflow-hidden font-system antialiased" style={{ ...cssVars, background: n.page, color: n.text }}>
            <style>{css}</style>
            <Fold open={sidebarOpen} axis="x">
                <Sidebar width={sidebarWidth} home={home} setHome={setHome} close={() => setSidebarOpen(false)} />
            </Fold>
            <div className="relative flex min-w-0 flex-1 flex-col">
                {sidebarOpen ? <Sash axis="x" value={sidebarWidth} set={setSidebarWidth} min={sizes.sidebar.min} max={sizes.sidebar.max} className="-left-[4px]" color={sashColor} /> : null}
                <TabBar home={home} setHome={setHome} sidebarOpen={sidebarOpen} openSidebar={() => setSidebarOpen(true)} />
                <div className="flex min-h-0 flex-1">
                    <main className="flex min-w-0 flex-1 flex-col">
                        <PageBar
                            home={home}
                            setHome={setHome}
                            peekOpen={toolsOpen}
                            togglePeek={() => setToolsOpen(!toolsOpen)}
                            terminalOpen={terminalOpen}
                            toggleTerminal={() => {
                                if (!toolsOpen) {
                                    setToolsOpen(true);
                                    setTerminalOpen(true);
                                } else setTerminalOpen(!terminalOpen);
                            }}
                        />
                        {home ? <HomePage open={open} /> : file ? <CodePage path={file} /> : <ChatPage showPeek={showPeek} />}
                    </main>
                    {home ? null : (
                        <Fold open={toolsOpen} axis="x">
                            <Peek width={peekWidth} setWidth={setPeekWidth} terminalOpen={terminalOpen} setTerminalOpen={setTerminalOpen} terminalHeight={terminalHeight} setTerminalHeight={setTerminalHeight} />
                        </Fold>
                    )}
                </div>
            </div>
        </div>
    );
}

