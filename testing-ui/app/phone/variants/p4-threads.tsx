"use client";

// P4 "Threads": the workspaces as conversations, as Telegram, iMessage and WhatsApp draw them.
// A list with pins, filters and Mail swipes; a workspace with several chats opens as Telegram's topics;
// a chat is a message thread with bubbles; the workspace's page is a contact page.

import { AnimatePresence, motion, useDragControls } from "framer-motion";
import {
    Archive,
    ArchiveRestore,
    ArrowUp,
    Bell,
    BookOpen,
    Bot,
    ChartColumn,
    Check,
    CheckCheck,
    ChevronDown,
    ChevronLeft,
    ChevronRight,
    Cpu,
    Ellipsis,
    FileDiff,
    FileText,
    GitBranch,
    GitPullRequest,
    Globe,
    Hash,
    MailOpen,
    MessageCircle,
    Pencil,
    Pin,
    PinOff,
    Plus,
    Search,
    Settings,
    Sparkles,
    Square,
    SquarePen,
    SquareTerminal,
    X,
} from "lucide-react";
import { useEffect, useMemo, useRef, useState } from "react";
import {
    account,
    accounts,
    activity,
    count,
    efforts,
    feed,
    machines,
    models,
    projectById,
    projects,
    quickReplies,
    stateColor,
    stateLabel,
    terminalKeys,
    terminalLines,
    terminalTabs,
    today,
    type AgentState,
    type Block,
    type Chat,
    type ChangedFile,
    type MachineId,
    type ToolKind,
    type ToolStep,
    type Workspace,
} from "../data";
import { Rich, SAFE_BOTTOM, SAFE_TOP, SwipeRow } from "../kit";
import { usePhone } from "../state";
import type { PhoneMeta } from "./index";

export const meta: PhoneMeta = {
    id: "p4",
    name: "Threads",
    inspiredBy: "Telegram, iMessage, WhatsApp",
    idea: "Every workspace is a conversation, in the list everyone already knows by heart. Pins on top, filters, and Mail swipes to archive or pin. A workspace with several chats opens as Telegram's topics, and a chat reads like messages: your words in blue, the agent's in grey, its tools folded into one bubble, and the approval as buttons under the message.",
    tryThis: [
        "Swipe a row left: a long swipe archives it, Undo brings it back",
        "Swipe a row right to pin it: it jumps up into the round pins",
        "Open Standings tie-break: its three chats are topics, then Allow the command",
        "Tap the grey activity bubble to see each tool step",
        "Tap the chat's title for the workspace page: branch, PR, checks, files",
        "Pull up Archived at the top of the list and swipe a row to restore it",
    ],
    tone: "light",
    background: "#000",
};

// Look -----------------------------------------------------------------------------------------------------------------

const BLUE = "#0A84FF";
const GROUPED = "#1C1C1E";
const RAISED = "#2C2C2E";
const SEP = "rgba(84,84,88,0.55)";
const LABEL2 = "rgba(235,235,245,0.6)";
const LABEL3 = "rgba(235,235,245,0.3)";
const AGENT_BUBBLE = "#26252A";
const NAV_H = 44;
const TAB_H = 50;
const spring = { type: "spring" as const, stiffness: 420, damping: 40 };

const needsCount = (w: Workspace) => w.chats.filter((c) => c.state === "needs-you" || c.state === "failed").length;
const unreadCount = (w: Workspace) => w.chats.filter((c) => c.state === "unread").length;

type Route = { k: "topics"; ws: string } | { k: "chat"; chat: string } | { k: "info"; ws: string } | { k: "terminal"; ws: string } | { k: "archive" };
type Tab = "workspaces" | "dashboard" | "settings";
type Filter = "all" | "needs" | "running" | "review" | "done";

// The design ---------------------------------------------------------------------------------------------------------

export default function Design() {
    const phone = usePhone();
    const [tab, setTab] = useState<Tab>("workspaces");
    const [stack, setStack] = useState<Route[]>([]);
    const [composing, setComposing] = useState(false);
    const [more, setMore] = useState<string | null>(null);
    const [modelFor, setModelFor] = useState<string | null>(null);

    const push = (route: Route) => setStack((s) => [...s, route]);
    const pop = () => setStack((s) => s.slice(0, -1));
    const open = (w: Workspace) => {
        phone.markRead(w.id);
        if (w.chats.length > 1) push({ k: "topics", ws: w.id });
        else if (w.chats[0]) push({ k: "chat", chat: w.chats[0].id });
    };
    const nav = { push, pop, open, openMore: setMore, openModel: setModelFor };
    const moreWs = more ? phone.workspace(more) : undefined;

    return (
        <div className="absolute inset-0 overflow-hidden bg-black text-white antialiased" style={{ fontFamily: "var(--font-system)" }}>
            <motion.div className="absolute inset-0" animate={{ x: stack.length ? -90 : 0, opacity: stack.length ? 0.6 : 1 }} transition={spring}>
                {tab === "workspaces" && <WorkspacesTab nav={nav} onCompose={() => setComposing(true)} />}
                {tab === "dashboard" && <DashboardTab nav={nav} />}
                {tab === "settings" && <SettingsTab />}
                <TabBar tab={tab} setTab={setTab} badge={phone.needsYou.length} />
            </motion.div>

            <AnimatePresence initial={false}>
                {stack.map((route, i) => (
                    <motion.div
                        key={`${i}-${route.k}-${"ws" in route ? route.ws : "chat" in route ? route.chat : ""}`}
                        className="absolute inset-0 z-10 bg-black shadow-[-20px_0_40px_rgba(0,0,0,.5)]"
                        initial={{ x: "100%" }}
                        animate={{ x: i === stack.length - 1 ? 0 : -90 }}
                        exit={{ x: "100%" }}
                        transition={spring}
                    >
                        {route.k === "topics" && <TopicsScreen wsId={route.ws} nav={nav} />}
                        {route.k === "chat" && <ChatScreen chatId={route.chat} nav={nav} backLabel={stack[i - 1]?.k === "topics" ? "Topics" : undefined} />}
                        {route.k === "info" && <InfoScreen wsId={route.ws} nav={nav} />}
                        {route.k === "terminal" && <TerminalScreen wsId={route.ws} nav={nav} />}
                        {route.k === "archive" && <ArchiveScreen nav={nav} />}
                    </motion.div>
                ))}
            </AnimatePresence>

            <UndoToast lifted={stack.length === 0} />

            <ActionSheet
                open={!!moreWs}
                onClose={() => setMore(null)}
                title={moreWs?.name}
                actions={
                    moreWs
                        ? [
                              { label: moreWs.pinned ? "Unpin" : "Pin", icon: moreWs.pinned ? <PinOff size={20} /> : <Pin size={20} />, run: () => phone.togglePin(moreWs.id) },
                              { label: "Mark as Read", icon: <MailOpen size={20} />, run: () => phone.markRead(moreWs.id), off: unreadCount(moreWs) === 0 },
                              { label: "Open Terminal", icon: <SquareTerminal size={20} />, run: () => push({ k: "terminal", ws: moreWs.id }) },
                              { label: "Workspace Info", icon: <BookOpen size={20} />, run: () => push({ k: "info", ws: moreWs.id }) },
                              { label: "Archive", icon: <Archive size={20} />, run: () => phone.archive(moreWs.id) },
                          ]
                        : []
                }
            />
            <ModelSheet chatId={modelFor} onClose={() => setModelFor(null)} />
            <NewWorkspaceSheet
                open={composing}
                onClose={() => setComposing(false)}
                onMade={(w) => {
                    setTab("workspaces");
                    if (w.chats[0]) setStack([{ k: "chat", chat: w.chats[0].id }]);
                }}
            />
        </div>
    );
}

type Nav = {
    push: (r: Route) => void;
    pop: () => void;
    open: (w: Workspace) => void;
    openMore: (id: string) => void;
    openModel: (chatId: string) => void;
};

// Parts --------------------------------------------------------------------------------------------------------------

function Avatar({ w, size, badge = true }: { w: Pick<Workspace, "project" | "state">; size: number; badge?: boolean }) {
    const p = projectById[w.project];
    const dot = Math.round(size * 0.3);
    return (
        <div className="relative shrink-0" style={{ width: size, height: size }}>
            <div
                className="flex h-full w-full items-center justify-center rounded-full font-semibold text-white"
                style={{ background: `linear-gradient(160deg, ${p.color}, color-mix(in oklab, ${p.color} 62%, black))`, fontSize: size * 0.42 }}
            >
                {p.letter}
            </div>
            {badge && w.state !== "idle" && (
                <span className="absolute bottom-[-1px] right-[-1px] rounded-full border-[2.5px] border-black" style={{ width: dot, height: dot, background: stateColor[w.state] }}>
                    {w.state === "working" && <motion.span className="absolute inset-0 rounded-full" style={{ background: stateColor.working }} animate={{ opacity: [1, 0.35, 1] }} transition={{ duration: 1.6, repeat: Infinity }} />}
                </span>
            )}
        </div>
    );
}

function NavBar({ left, center, right, title, solid = true }: { left?: React.ReactNode; center?: React.ReactNode; right?: React.ReactNode; title?: string; solid?: boolean }) {
    return (
        <div
            className="absolute inset-x-0 top-0 z-20 flex items-end transition-colors duration-200"
            style={{
                height: SAFE_TOP + NAV_H,
                background: solid ? "rgba(22,22,24,0.82)" : "transparent",
                backdropFilter: solid ? "blur(24px) saturate(180%)" : undefined,
                borderBottom: `0.5px solid ${solid ? SEP : "transparent"}`,
            }}
        >
            <div className="relative flex h-[44px] w-full items-center px-[8px]">
                <div className="z-10 flex min-w-[80px] items-center">{left}</div>
                <div className="absolute inset-x-[90px] flex items-center justify-center">
                    {center ?? (
                        <motion.span className="truncate text-[17px] font-semibold" animate={{ opacity: title ? 1 : 0 }}>
                            {title}
                        </motion.span>
                    )}
                </div>
                <div className="z-10 ml-auto flex min-w-[80px] items-center justify-end">{right}</div>
            </div>
        </div>
    );
}

function BackButton({ label, onClick, badge }: { label?: string; onClick: () => void; badge?: number }) {
    return (
        <button data-shot="back" onClick={onClick} className="flex h-[44px] items-center pr-2 text-[17px] active:opacity-50" style={{ color: BLUE }}>
            <ChevronLeft size={30} strokeWidth={2.2} className="-ml-[4px]" />
            {badge ? <span className="-ml-[2px] min-w-[22px] rounded-full px-[6px] text-center text-[14px] font-semibold leading-[22px] text-white" style={{ background: BLUE }}>{badge}</span> : <span className="-ml-[3px]">{label}</span>}
        </button>
    );
}

function IconButton({ children, onClick, shot, label }: { children: React.ReactNode; onClick: () => void; shot?: string; label: string }) {
    return (
        <button data-shot={shot} aria-label={label} onClick={onClick} className="flex h-[44px] w-[44px] items-center justify-center active:opacity-50" style={{ color: BLUE }}>
            {children}
        </button>
    );
}

function LargeTitle({ children, right }: { children: React.ReactNode; right?: React.ReactNode }) {
    return (
        <div className="flex items-end justify-between px-[16px] pb-[8px] pt-[2px]">
            <h1 className="text-[34px] font-bold leading-[41px] tracking-[0.37px]">{children}</h1>
            {right}
        </div>
    );
}

function Section({ title, footer, children }: { title?: string; footer?: string; children: React.ReactNode }) {
    return (
        <section className="mx-[16px] mb-[30px]">
            {title && <div className="px-[16px] pb-[7px] text-[13px] uppercase tracking-[-0.08px]" style={{ color: LABEL2 }}>{title}</div>}
            <div className="overflow-hidden rounded-[12px]" style={{ background: GROUPED }}>
                {children}
            </div>
            {footer && <div className="px-[16px] pt-[7px] text-[13px] leading-[18px]" style={{ color: LABEL2 }}>{footer}</div>}
        </section>
    );
}

function Cell({ icon, iconBg, title, value, sub, chevron, onClick, last, tint, shot, children }: {
    icon?: React.ReactNode;
    iconBg?: string;
    title: React.ReactNode;
    value?: React.ReactNode;
    sub?: React.ReactNode;
    chevron?: boolean;
    onClick?: () => void;
    last?: boolean;
    tint?: string;
    shot?: string;
    children?: React.ReactNode;
}) {
    const Tag = onClick ? "button" : "div";
    return (
        <Tag data-shot={shot} onClick={onClick} className={`flex w-full items-center gap-[12px] pl-[16px] text-left ${onClick ? "active:bg-white/10" : ""}`}>
            {icon && (
                <span className="flex h-[29px] w-[29px] shrink-0 items-center justify-center rounded-[7px] text-white" style={{ background: iconBg ?? RAISED }}>
                    {icon}
                </span>
            )}
            <span className="flex min-h-[44px] flex-1 items-center gap-[8px] py-[10px] pr-[16px]" style={{ borderBottom: last ? undefined : `0.5px solid ${SEP}` }}>
                <span className="flex min-w-0 flex-1 flex-col">
                    <span className="truncate text-[17px] leading-[22px]" style={{ color: tint }}>{title}</span>
                    {sub && <span className="text-[13px] leading-[18px]" style={{ color: LABEL2 }}>{sub}</span>}
                </span>
                {value !== undefined && <span className="shrink-0 text-[17px]" style={{ color: LABEL2 }}>{value}</span>}
                {children}
                {chevron && <ChevronRight size={18} strokeWidth={2.4} style={{ color: LABEL3 }} className="shrink-0" />}
            </span>
        </Tag>
    );
}

function Toggle({ on, onChange }: { on: boolean; onChange: (v: boolean) => void }) {
    return (
        <button onClick={() => onChange(!on)} className="relative h-[31px] w-[51px] shrink-0 rounded-full transition-colors duration-200" style={{ background: on ? "#30D158" : "#39393D" }}>
            <motion.span className="absolute top-[2px] h-[27px] w-[27px] rounded-full bg-white shadow-[0_3px_8px_rgba(0,0,0,.15)]" animate={{ left: on ? 22 : 2 }} transition={spring} />
        </button>
    );
}

function MachineTag({ id }: { id: MachineId }) {
    const m = machines[id];
    return (
        <span className="inline-flex items-center gap-[4px] text-[12px] font-medium" style={{ color: LABEL2 }}>
            <span className="h-[6px] w-[6px] rounded-full" style={{ background: m.color }} />
            {m.short}
        </span>
    );
}

// Workspaces -----------------------------------------------------------------------------------------------------------

const filters: { id: Filter; label: string; test: (w: Workspace) => boolean }[] = [
    { id: "all", label: "All", test: () => true },
    { id: "needs", label: "Needs you", test: (w) => w.state === "needs-you" || w.state === "failed" },
    { id: "running", label: "Running", test: (w) => w.state === "working" },
    { id: "review", label: "Review", test: (w) => w.group === "in-review" },
    { id: "done", label: "Done", test: (w) => w.group === "done" },
];

function WorkspacesTab({ nav, onCompose }: { nav: Nav; onCompose: () => void }) {
    const phone = usePhone();
    const [scrolled, setScrolled] = useState(false);
    const [query, setQuery] = useState("");
    const [filter, setFilter] = useState<Filter>("all");

    const searching = query.trim().length > 0;
    const showPins = filter === "all" && !searching;
    const pins = phone.active.filter((w) => w.pinned);
    const rows = phone.active.filter((w) => filters.find((f) => f.id === filter)!.test(w)).filter((w) => !searching || `${w.name} ${w.branch} ${w.detail}`.toLowerCase().includes(query.toLowerCase())).filter((w) => !showPins || !w.pinned);

    return (
        <div className="absolute inset-0">
            <NavBar
                solid={scrolled}
                title={scrolled ? "Workspaces" : undefined}
                left={<button className="h-[44px] px-[8px] text-[17px] active:opacity-50" style={{ color: BLUE }} onClick={() => setFilter("all")}>Edit</button>}
                right={
                    <IconButton shot="new-workspace" label="New workspace" onClick={onCompose}>
                        <SquarePen size={23} strokeWidth={2} />
                    </IconButton>
                }
            />
            <div className="absolute inset-0 overflow-y-auto overscroll-contain [scrollbar-width:none]" onScroll={(e) => setScrolled(e.currentTarget.scrollTop > 38)} style={{ paddingTop: SAFE_TOP + NAV_H, paddingBottom: SAFE_BOTTOM + TAB_H + 24 }}>
                <LargeTitle>Workspaces</LargeTitle>
                <div className="px-[16px] pb-[10px]">
                    <label className="flex h-[36px] items-center gap-[6px] rounded-[10px] px-[8px]" style={{ background: "rgba(118,118,128,0.24)" }}>
                        <Search size={17} style={{ color: LABEL2 }} />
                        <input value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Search" className="flex-1 bg-transparent text-[17px] outline-none placeholder:text-[rgba(235,235,245,0.6)]" />
                        {searching && (
                            <button onClick={() => setQuery("")} className="flex h-[17px] w-[17px] items-center justify-center rounded-full" style={{ background: LABEL3 }}>
                                <X size={11} strokeWidth={3} className="text-black" />
                            </button>
                        )}
                    </label>
                </div>
                <div className="flex gap-[8px] overflow-x-auto px-[16px] pb-[6px] [scrollbar-width:none]">
                    {filters.map((f) => {
                        const n = phone.active.filter(f.test).length;
                        const on = filter === f.id;
                        return (
                            <button key={f.id} data-shot={`filter-${f.id}`} onClick={() => setFilter(f.id)} className="flex h-[32px] shrink-0 items-center gap-[6px] rounded-full px-[13px] text-[15px] font-medium transition-colors" style={{ background: on ? "#fff" : RAISED, color: on ? "#000" : "#fff" }}>
                                {f.label}
                                <span className="text-[13px] font-semibold tabular-nums" style={{ color: on ? "rgba(0,0,0,.45)" : f.id === "needs" && n ? stateColor["needs-you"] : LABEL2 }}>{n}</span>
                            </button>
                        );
                    })}
                </div>

                {showPins && pins.length > 0 && <Pins pins={pins} nav={nav} />}

                {filter === "all" && !searching && phone.archived.length > 0 && (
                    <button data-shot="archived-row" onClick={() => nav.push({ k: "archive" })} className="flex w-full items-center gap-[12px] pl-[16px] text-left active:bg-white/10">
                        <span className="flex h-[54px] w-[54px] shrink-0 items-center justify-center rounded-full" style={{ background: "#3A3A3C" }}>
                            <Archive size={24} style={{ color: LABEL2 }} />
                        </span>
                        <span className="flex min-w-0 flex-1 flex-col py-[11px] pr-[16px]" style={{ borderBottom: `0.5px solid ${SEP}` }}>
                            <span className="flex items-center justify-between">
                                <span className="text-[17px] font-semibold">Archived</span>
                                <span className="rounded-full px-[7px] text-[14px] font-medium leading-[21px]" style={{ background: "#48484A", color: LABEL2 }}>{phone.archived.length}</span>
                            </span>
                            <span className="truncate text-[15px] leading-[20px]" style={{ color: LABEL2 }}>{phone.archived.map((w) => w.name).join(", ")}</span>
                        </span>
                    </button>
                )}

                <AnimatePresence initial={false}>
                    {rows.map((w) => (
                        <motion.div key={w.id} layout initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: "auto" }} exit={{ opacity: 0, height: 0 }} transition={{ duration: 0.25 }}>
                            <WorkspaceRow w={w} nav={nav} />
                        </motion.div>
                    ))}
                </AnimatePresence>

                {rows.length === 0 && (
                    <div className="flex flex-col items-center gap-2 px-10 pt-16 text-center">
                        <MessageCircle size={40} style={{ color: LABEL3 }} />
                        <div className="text-[17px] font-semibold">{searching ? "No Results" : "Nothing here"}</div>
                        <div className="text-[15px]" style={{ color: LABEL2 }}>{searching ? `No workspace matches “${query}”.` : "No workspace is in this list right now."}</div>
                    </div>
                )}
            </div>
        </div>
    );
}

function Pins({ pins, nav }: { pins: Workspace[]; nav: Nav }) {
    return (
        <div className="flex flex-wrap justify-center gap-x-[26px] gap-y-[14px] px-[16px] pb-[14px] pt-[38px]">
            {pins.map((w) => {
                const ring = w.state === "needs-you" || w.state === "failed" || w.state === "working" ? stateColor[w.state] : w.state === "unread" ? BLUE : null;
                const pulse = w.state === "needs-you" || w.state === "working";
                return (
                    <button key={w.id} data-shot={`pin-${w.id}`} onClick={() => nav.open(w)} className="relative flex w-[92px] flex-col items-center gap-[7px] active:opacity-70">
                        {(w.state === "needs-you" || w.state === "unread") && (
                            <motion.span initial={{ scale: 0.6, opacity: 0 }} animate={{ scale: 1, opacity: 1 }} className="absolute -top-[24px] left-1/2 z-10 w-max max-w-[150px] -translate-x-1/2 rounded-[13px] px-[9px] py-[4px] text-[12px] leading-[15px] shadow-[0_4px_14px_rgba(0,0,0,.5)]" style={{ background: "#3A3A3C" }}>
                                <span className="line-clamp-1">{w.chats.find((c) => c.state === w.state)?.preview ?? w.detail}</span>
                                <span className="absolute -bottom-[4px] left-[22px] h-[10px] w-[10px] rotate-45 rounded-[2px]" style={{ background: "#3A3A3C" }} />
                            </motion.span>
                        )}
                        <span className="relative flex h-[84px] w-[84px] items-center justify-center">
                            {ring && <span className="absolute inset-0 rounded-full border-[3px]" style={{ borderColor: ring }} />}
                            {pulse && ring && <motion.span className="absolute inset-0 rounded-full border-[3px]" style={{ borderColor: ring }} animate={{ scale: [1, 1.16], opacity: [0.8, 0] }} transition={{ duration: 1.6, repeat: Infinity, ease: "easeOut" }} />}
                            <Avatar w={w} size={ring ? 72 : 84} badge={false} />
                        </span>
                        <span className="w-full truncate text-center text-[13px]" style={{ color: ring ? "#fff" : LABEL2 }}>{w.name}</span>
                    </button>
                );
            })}
        </div>
    );
}

function WorkspaceRow({ w, nav }: { w: Workspace; nav: Nav }) {
    const phone = usePhone();
    const needs = needsCount(w);
    const unread = unreadCount(w);
    const badge = needs || unread;
    const lead = [
        ...(unread ? [{ id: "read", label: "Read", icon: <MailOpen size={22} />, color: BLUE, onAction: () => phone.markRead(w.id) }] : []),
        { id: "pin", label: w.pinned ? "Unpin" : "Pin", icon: w.pinned ? <PinOff size={22} /> : <Pin size={22} />, color: "#FF9F0A", onAction: () => phone.togglePin(w.id) },
    ];
    // A swipe ends with a click on the row: only a tap that did not move opens it.
    const down = useRef(0);
    const chatLine = w.chats.length > 1 ? w.chats.find((c) => c.state === w.state) ?? w.chats[0] : null;
    return (
        <SwipeRow
            leading={lead}
            trailing={[
                { id: "archive", label: "Archive", icon: <Archive size={22} />, color: "#5E5CE6", onAction: () => phone.archive(w.id) },
                { id: "more", label: "More", icon: <Ellipsis size={22} />, color: "#636366", onAction: () => nav.openMore(w.id) },
            ]}
            className="bg-black"
        >
            <button data-shot={`row-${w.id}`} onPointerDown={(e) => (down.current = e.clientX)} onClick={(e) => Math.abs(e.clientX - down.current) < 8 && nav.open(w)} className="flex w-full items-center gap-[12px] bg-black pl-[16px] text-left active:bg-[#1c1c1e]">
                <Avatar w={w} size={58} />
                <span className="flex min-w-0 flex-1 flex-col py-[10px] pr-[16px]" style={{ borderBottom: `0.5px solid ${SEP}` }}>
                    <span className="flex items-center gap-[6px]">
                        <span className="truncate text-[17px] font-semibold leading-[22px]">{w.name}</span>
                        {w.pinned && <Pin size={12} className="shrink-0 rotate-45" style={{ color: LABEL3 }} fill={LABEL3} />}
                        <span className="ml-auto shrink-0 text-[15px] tabular-nums" style={{ color: badge ? (needs ? stateColor["needs-you"] : BLUE) : LABEL2 }}>{w.age}</span>
                    </span>
                    <span className="flex items-start gap-[8px]">
                        <span className="line-clamp-2 min-w-0 flex-1 text-[15px] leading-[20px]" style={{ color: LABEL2 }}>
                            {chatLine && <span className="text-white/85">{chatLine.title}: </span>}
                            {w.state === "failed" ? <span style={{ color: stateColor.failed }}>{w.detail}</span> : w.state === "needs-you" ? <span style={{ color: stateColor["needs-you"] }}>{w.detail}</span> : w.state === "working" ? <TypingText text={w.detail} /> : w.detail}
                        </span>
                        <span className="flex shrink-0 flex-col items-end gap-[4px] pt-[2px]">
                            {badge ? <span className="min-w-[22px] rounded-full px-[7px] text-center text-[14px] font-semibold leading-[22px] text-white" style={{ background: needs ? stateColor["needs-you"] : BLUE }}>{badge}</span> : <span className="h-[22px]" />}
                            <MachineTag id={w.machine} />
                        </span>
                    </span>
                </span>
            </button>
        </SwipeRow>
    );
}

function TypingText({ text }: { text: string }) {
    return (
        <span style={{ color: stateColor.working }}>
            {text}
            <motion.span animate={{ opacity: [0.2, 1, 0.2] }} transition={{ duration: 1.4, repeat: Infinity }}>
                …
            </motion.span>
        </span>
    );
}

function UndoToast({ lifted }: { lifted: boolean }) {
    const phone = usePhone();
    const w = phone.lastArchived;
    return (
        <AnimatePresence>
            {w && (
                <motion.div
                    key={w.id}
                    initial={{ y: 30, opacity: 0, scale: 0.96 }}
                    animate={{ y: 0, opacity: 1, scale: 1 }}
                    exit={{ y: 30, opacity: 0, scale: 0.96 }}
                    transition={spring}
                    className="absolute inset-x-[12px] z-40 flex h-[52px] items-center gap-[12px] rounded-[16px] pl-[14px] pr-[6px] shadow-[0_10px_30px_rgba(0,0,0,.6)]"
                    style={{ bottom: SAFE_BOTTOM + (lifted ? TAB_H : 64) + 10, background: "rgba(44,44,46,0.96)", backdropFilter: "blur(20px)" }}
                >
                    <Archive size={20} style={{ color: "#A5A4FF" }} />
                    <span className="min-w-0 flex-1 truncate text-[15px]">
                        Archived <span className="font-semibold">{w.name}</span>
                    </span>
                    <button data-shot="undo" onClick={phone.undoArchive} className="h-[40px] rounded-[12px] px-[14px] text-[15px] font-semibold active:opacity-50" style={{ color: BLUE }}>
                        Undo
                    </button>
                </motion.div>
            )}
        </AnimatePresence>
    );
}

function TabBar({ tab, setTab, badge }: { tab: Tab; setTab: (t: Tab) => void; badge: number }) {
    const items: { id: Tab; label: string; icon: React.ReactNode }[] = [
        { id: "workspaces", label: "Workspaces", icon: <MessageCircle size={26} strokeWidth={tab === "workspaces" ? 2.3 : 1.8} fill={tab === "workspaces" ? BLUE : "none"} fillOpacity={0.25} /> },
        { id: "dashboard", label: "Dashboard", icon: <ChartColumn size={26} strokeWidth={tab === "dashboard" ? 2.3 : 1.8} /> },
        { id: "settings", label: "Settings", icon: <Settings size={26} strokeWidth={tab === "settings" ? 2.3 : 1.8} /> },
    ];
    return (
        <div className="absolute inset-x-0 bottom-0 z-20 flex" style={{ height: TAB_H + SAFE_BOTTOM, paddingBottom: SAFE_BOTTOM, background: "rgba(22,22,24,0.86)", backdropFilter: "blur(24px) saturate(180%)", borderTop: `0.5px solid ${SEP}` }}>
            {items.map((item) => (
                <button key={item.id} data-shot={`tab-${item.id}`} onClick={() => setTab(item.id)} className="relative flex flex-1 flex-col items-center justify-center gap-[2px] pt-[4px]" style={{ color: tab === item.id ? BLUE : "#8E8E93" }}>
                    <span className="relative">
                        {item.icon}
                        {item.id === "workspaces" && badge > 0 && <span className="absolute -right-[11px] -top-[3px] min-w-[19px] rounded-full border-[2px] border-[#161618] px-[4px] text-center text-[12px] font-semibold leading-[15px] text-white" style={{ background: "#FF453A" }}>{badge}</span>}
                    </span>
                    <span className="text-[10.5px] font-medium">{item.label}</span>
                </button>
            ))}
        </div>
    );
}

// Archive ------------------------------------------------------------------------------------------------------------

function ArchiveScreen({ nav }: { nav: Nav }) {
    const phone = usePhone();
    return (
        <div className="absolute inset-0">
            <NavBar left={<BackButton label="Workspaces" onClick={nav.pop} />} title="Archived" />
            <div className="absolute inset-0 overflow-y-auto [scrollbar-width:none]" style={{ paddingTop: SAFE_TOP + NAV_H + 8, paddingBottom: SAFE_BOTTOM + 20 }}>
                <div className="px-[16px] pb-[12px] text-[13px] leading-[18px]" style={{ color: LABEL2 }}>
                    Archived workspaces keep their branch and chats on the Mac. Swipe a row to bring it back.
                </div>
                <AnimatePresence initial={false}>
                    {phone.archived.map((w) => (
                        <motion.div key={w.id} layout exit={{ opacity: 0, height: 0 }} transition={{ duration: 0.25 }}>
                            <SwipeRow
                                leading={[{ id: "restore", label: "Restore", icon: <ArchiveRestore size={22} />, color: "#30D158", onAction: () => phone.unarchive(w.id) }]}
                                trailing={[{ id: "restore", label: "Restore", icon: <ArchiveRestore size={22} />, color: "#30D158", onAction: () => phone.unarchive(w.id) }]}
                                className="bg-black"
                            >
                                <div data-shot={`archived-${w.id}`} className="flex w-full items-center gap-[12px] bg-black pl-[16px]">
                                    <Avatar w={w} size={54} badge={false} />
                                    <span className="flex min-w-0 flex-1 flex-col py-[11px] pr-[16px]" style={{ borderBottom: `0.5px solid ${SEP}` }}>
                                        <span className="flex items-center justify-between gap-2">
                                            <span className="truncate text-[17px] font-semibold">{w.name}</span>
                                            <span className="shrink-0 text-[15px]" style={{ color: LABEL2 }}>{w.age}</span>
                                        </span>
                                        <span className="truncate text-[15px]" style={{ color: LABEL2 }}>{w.detail}</span>
                                        <span className="mt-[2px] flex items-center gap-[10px] text-[12px]" style={{ color: LABEL3 }}>
                                            <span className="font-sf-mono">{w.branch}</span>
                                            {w.pr && <span>PR #{w.pr}</span>}
                                        </span>
                                    </span>
                                </div>
                            </SwipeRow>
                        </motion.div>
                    ))}
                </AnimatePresence>
                {phone.archived.length === 0 && (
                    <div className="flex flex-col items-center gap-2 px-10 pt-24 text-center">
                        <Archive size={40} style={{ color: LABEL3 }} />
                        <div className="text-[17px] font-semibold">No Archived Workspaces</div>
                        <div className="text-[15px]" style={{ color: LABEL2 }}>Swipe a workspace left to archive it.</div>
                    </div>
                )}
            </div>
        </div>
    );
}

// Topics -------------------------------------------------------------------------------------------------------------

function TopicIcon({ state, size = 44 }: { state: AgentState; size?: number }) {
    const color = state === "idle" ? "#8E8E93" : state === "unread" ? BLUE : stateColor[state];
    return (
        <span className="relative flex shrink-0 items-center justify-center rounded-full" style={{ width: size, height: size, background: `color-mix(in oklab, ${color} 22%, transparent)` }}>
            <Hash size={size * 0.48} strokeWidth={2.4} style={{ color }} />
            {state === "working" && <motion.span className="absolute inset-0 rounded-full border-2" style={{ borderColor: color }} animate={{ opacity: [0.9, 0.2, 0.9] }} transition={{ duration: 1.6, repeat: Infinity }} />}
        </span>
    );
}

function TopicsScreen({ wsId, nav }: { wsId: string; nav: Nav }) {
    const phone = usePhone();
    const w = phone.workspace(wsId);
    if (!w) return null;
    return (
        <div className="absolute inset-0">
            <NavBar
                left={<BackButton label="Back" onClick={nav.pop} />}
                center={
                    <button data-shot="topics-header" onClick={() => nav.push({ k: "info", ws: w.id })} className="flex flex-col items-center leading-tight active:opacity-60">
                        <span className="text-[17px] font-semibold">{w.name}</span>
                        <span className="text-[12px]" style={{ color: LABEL2 }}>{w.chats.length} topics · {machines[w.machine].name}</span>
                    </button>
                }
                right={
                    <button onClick={() => nav.push({ k: "info", ws: w.id })} className="pr-[8px]">
                        <Avatar w={w} size={36} badge={false} />
                    </button>
                }
            />
            <div className="absolute inset-0 overflow-y-auto [scrollbar-width:none]" style={{ paddingTop: SAFE_TOP + NAV_H, paddingBottom: SAFE_BOTTOM + 20 }}>
                <button
                    data-shot="topic-new"
                    onClick={() => {
                        const made = phone.newChat(w.id);
                        nav.push({ k: "chat", chat: made.id });
                    }}
                    className="flex w-full items-center gap-[12px] pl-[16px] text-left active:bg-white/10"
                >
                    <span className="flex h-[44px] w-[44px] items-center justify-center rounded-full" style={{ background: "rgba(10,132,255,0.18)" }}>
                        <Plus size={22} strokeWidth={2.4} style={{ color: BLUE }} />
                    </span>
                    <span className="flex-1 py-[16px] text-[17px]" style={{ color: BLUE, borderBottom: `0.5px solid ${SEP}` }}>New Topic</span>
                </button>
                {w.chats.map((c) => (
                    <button key={c.id} data-shot={`topic-${c.id}`} onClick={() => nav.push({ k: "chat", chat: c.id })} className="flex w-full items-center gap-[12px] pl-[16px] text-left active:bg-white/10">
                        <TopicIcon state={c.state} />
                        <span className="flex min-w-0 flex-1 flex-col py-[11px] pr-[16px]" style={{ borderBottom: `0.5px solid ${SEP}` }}>
                            <span className="flex items-center gap-2">
                                <span className="truncate text-[17px] font-semibold">{c.title}</span>
                                <span className="ml-auto shrink-0 text-[15px]" style={{ color: c.state === "needs-you" ? stateColor["needs-you"] : LABEL2 }}>{c.age}</span>
                            </span>
                            <span className="flex items-center gap-2">
                                <span className="line-clamp-2 flex-1 text-[15px] leading-[20px]" style={{ color: c.state === "needs-you" || c.state === "failed" ? stateColor[c.state] : LABEL2 }}>
                                    {c.state === "working" ? <TypingText text={c.preview || "Working"} /> : c.preview || "No messages yet"}
                                </span>
                                {c.state !== "idle" && c.state !== "working" && <span className="h-[10px] w-[10px] shrink-0 rounded-full" style={{ background: c.state === "unread" ? BLUE : stateColor[c.state] }} />}
                            </span>
                            <span className="mt-[3px] text-[12px]" style={{ color: LABEL3 }}>{c.model} · {c.effort}</span>
                        </span>
                    </button>
                ))}
            </div>
        </div>
    );
}

// Chat ---------------------------------------------------------------------------------------------------------------

type Side = "user" | "agent" | "center";
const sideOf = (b: Block): Side => (b.kind === "user" ? "user" : b.kind === "turn" ? "center" : "agent");

function ChatScreen({ chatId, nav, backLabel }: { chatId: string; nav: Nav; backLabel?: string }) {
    const phone = usePhone();
    const found = phone.chatOf(chatId);
    const blocks = phone.blocks(chatId);
    const scroller = useRef<HTMLDivElement>(null);
    const first = useRef(true);

    useEffect(() => {
        const el = scroller.current;
        if (!el) return;
        el.scrollTo({ top: el.scrollHeight, behavior: first.current ? "auto" : "smooth" });
        first.current = false;
    }, [blocks.length]);

    if (!found) return null;
    const { workspace: w, chat } = found;
    const working = chat.state === "working";
    const others = phone.needsYou.filter((x) => x.id !== w.id).length;
    const multi = w.chats.length > 1;

    return (
        <div className="absolute inset-0 flex flex-col" style={{ background: "#000" }}>
            <NavBar
                left={<BackButton label={backLabel ?? "Back"} badge={backLabel ? undefined : others || undefined} onClick={nav.pop} />}
                center={
                    <button data-shot="chat-header" onClick={() => nav.push({ k: "info", ws: w.id })} className="flex max-w-full items-center gap-[8px] active:opacity-60">
                        <Avatar w={w} size={34} badge={false} />
                        <span className="flex min-w-0 flex-col items-start leading-tight">
                            <span className="max-w-[170px] truncate text-[16px] font-semibold">{w.name}</span>
                            <span className="max-w-[170px] truncate text-[12px]" style={{ color: working ? BLUE : LABEL2 }}>
                                {working ? "working…" : multi ? `# ${chat.title}` : `${machines[w.machine].name} · ${w.branch}`}
                            </span>
                        </span>
                    </button>
                }
                right={
                    <IconButton shot="terminal" label="Terminal" onClick={() => nav.push({ k: "terminal", ws: w.id })}>
                        <SquareTerminal size={24} strokeWidth={1.9} />
                    </IconButton>
                }
            />
            <div ref={scroller} className="flex-1 overflow-y-auto px-[10px] [scrollbar-width:none]" style={{ paddingTop: SAFE_TOP + NAV_H + 10 }}>
                <div className="flex min-h-full flex-col justify-end">
                <div className="flex justify-center pb-[10px]">
                    <span className="rounded-full px-[10px] py-[3px] text-[13px] font-medium" style={{ background: "rgba(255,255,255,0.1)", color: LABEL2 }}>Today</span>
                </div>
                {blocks.length === 0 && (
                    <div className="mx-auto mt-[90px] flex max-w-[260px] flex-col items-center gap-3 rounded-[22px] px-6 py-6 text-center" style={{ background: "rgba(255,255,255,0.06)" }}>
                        <TopicIcon state="idle" size={56} />
                        <div className="text-[17px] font-semibold">{chat.title}</div>
                        <div className="text-[14px] leading-[19px]" style={{ color: LABEL2 }}>
                            A new chat in {w.name}, on {machines[w.machine].name}. Ask for anything.
                        </div>
                    </div>
                )}
                {blocks.map((b, i) => {
                    const next = blocks[i + 1];
                    const tail = !next || sideOf(next) !== sideOf(b);
                    const prev = blocks[i - 1];
                    const gap = prev && sideOf(prev) !== sideOf(b) ? 12 : 3;
                    return (
                        <motion.div key={b.id} initial={{ opacity: 0, y: 12, scale: 0.98 }} animate={{ opacity: 1, y: 0, scale: 1 }} transition={{ type: "spring", stiffness: 500, damping: 36 }} style={{ marginTop: gap }}>
                            <BlockView b={b} tail={tail} chatId={chatId} w={w} nav={nav} />
                        </motion.div>
                    );
                })}
                <div className="h-[14px]" />
                </div>
            </div>
            <Composer chatId={chatId} chat={chat} w={w} nav={nav} working={working} />
        </div>
    );
}

// The iMessage tail: a rounded corner of the bubble's color, cut by a smaller one of the page's color.
function Tail({ side, color }: { side: "left" | "right"; color: string }) {
    const right = side === "right";
    return (
        <>
            <span className="absolute bottom-0 h-[20px] w-[20px]" style={{ background: color, [right ? "right" : "left"]: -7, [right ? "borderBottomLeftRadius" : "borderBottomRightRadius"]: 16 }} />
            <span className="absolute bottom-0 h-[20px] w-[10px] bg-black" style={{ [right ? "right" : "left"]: -10, [right ? "borderBottomLeftRadius" : "borderBottomRightRadius"]: 10 }} />
        </>
    );
}

function Bubble({ side, tail, children, color, wide, pad = true }: { side: "left" | "right"; tail: boolean; children: React.ReactNode; color: string; wide?: boolean; pad?: boolean }) {
    return (
        <div className={`flex ${side === "right" ? "justify-end pr-[6px]" : "justify-start pl-[6px]"}`}>
            <div className={`relative ${wide ? "w-[86%]" : "max-w-[80%]"} rounded-[19px] ${pad ? "px-[13px] py-[8px]" : ""}`} style={{ background: color }}>
                {tail && <Tail side={side} color={color} />}
                <div className="relative">{children}</div>
            </div>
        </div>
    );
}

const richCode = "rounded-[5px] bg-white/10 px-[4px] py-[1px] font-sf-mono text-[14px]";
const richFile = "whitespace-nowrap font-sf-mono text-[14px] text-[#64B5FF] underline decoration-[#64B5FF]/40 underline-offset-2";

function BlockView({ b, tail, chatId, w, nav }: { b: Block; tail: boolean; chatId: string; w: Workspace; nav: Nav }) {
    const phone = usePhone();
    switch (b.kind) {
        case "user":
            return (
                <Bubble side="right" tail={tail} color={BLUE}>
                    <span className="text-[17px] leading-[22px]">{b.text}</span>
                    <span className="float-right ml-[8px] mt-[6px] flex translate-y-[3px] items-center gap-[3px] text-[11px] text-white/70">
                        {b.time}
                        <CheckCheck size={14} />
                    </span>
                </Bubble>
            );
        case "agent":
            return (
                <Bubble side="left" tail={tail} color={AGENT_BUBBLE}>
                    <span className="text-[17px] leading-[23px]">
                        <Rich text={b.text} code={richCode} file={richFile} bold="font-semibold" />
                    </span>
                </Bubble>
            );
        case "list":
            return (
                <Bubble side="left" tail={tail} color={AGENT_BUBBLE}>
                    <ul className="flex flex-col gap-[6px] py-[2px]">
                        {b.items.map((item) => (
                            <li key={item} className="flex gap-[8px] text-[17px] leading-[23px]">
                                <span className="mt-[9px] h-[5px] w-[5px] shrink-0 rounded-full bg-white/50" />
                                <span>
                                    <Rich text={item} code={richCode} file={richFile} bold="font-semibold" />
                                </span>
                            </li>
                        ))}
                    </ul>
                </Bubble>
            );
        case "tools":
            return <ToolsBubble steps={b.steps} summary={b.summary} took={b.took} tail={tail} />;
        case "changes":
            return <ChangesBubble files={b.files} tail={tail} onOpen={() => nav.push({ k: "info", ws: w.id })} />;
        case "turn":
            return (
                <div className="flex justify-center py-[6px]">
                    <span className="flex items-center gap-[6px] rounded-full px-[10px] py-[3px] text-[12px]" style={{ background: "rgba(255,255,255,0.08)", color: LABEL2 }}>
                        <Sparkles size={11} />
                        {b.model} · {b.time} · {b.took}
                    </span>
                </div>
            );
        case "thinking":
            return (
                <Bubble side="left" tail={tail} color={AGENT_BUBBLE}>
                    <span className="flex h-[22px] items-center gap-[5px] px-[2px]">
                        {[0, 1, 2].map((i) => (
                            <motion.span key={i} className="h-[8px] w-[8px] rounded-full bg-white/55" animate={{ opacity: [0.3, 1, 0.3], y: [0, -2, 0] }} transition={{ duration: 1.1, repeat: Infinity, delay: i * 0.18 }} />
                        ))}
                    </span>
                </Bubble>
            );
        case "approval": {
            const a = b.approval;
            const m = machines[a.machine];
            const waiting = a.status === "waiting";
            return (
                <div className="flex flex-col items-start pl-[6px]">
                    <div className="relative w-[86%] rounded-[19px] px-[13px] pb-[11px] pt-[9px]" style={{ background: AGENT_BUBBLE }}>
                        <div className="flex items-center gap-[7px] text-[14px] font-semibold" style={{ color: waiting ? stateColor["needs-you"] : LABEL2 }}>
                            <SquareTerminal size={16} />
                            {a.title} on
                            <span className="inline-flex items-center gap-[4px] text-white">
                                <span className="h-[7px] w-[7px] rounded-full" style={{ background: m.color }} />
                                {m.name}
                            </span>
                        </div>
                        <div className="mt-[4px] text-[16px] leading-[21px]">{a.detail}</div>
                        <div className="mt-[8px] overflow-x-auto rounded-[10px] bg-black/50 px-[11px] py-[9px] font-sf-mono text-[13.5px] [scrollbar-width:none]">
                            <span style={{ color: LABEL3 }}>$ </span>
                            {a.command}
                        </div>
                        {!waiting && (
                            <div className="mt-[9px] flex items-center gap-[6px] text-[14px] font-medium" style={{ color: a.status === "allowed" ? "#30D158" : "#FF453A" }}>
                                {a.status === "allowed" ? <Check size={16} strokeWidth={2.6} /> : <X size={16} strokeWidth={2.6} />}
                                {a.status === "allowed" ? "You allowed it" : "You denied it"}
                            </div>
                        )}
                        {tail && !waiting && <Tail side="left" color={AGENT_BUBBLE} />}
                    </div>
                    <AnimatePresence>
                        {waiting && (
                            <motion.div exit={{ opacity: 0, height: 0 }} className="mt-[4px] flex w-[86%] gap-[4px]">
                                <button data-shot="approve-deny" onClick={() => phone.answer(chatId, a.id, false)} className="h-[42px] flex-1 rounded-[12px] text-[16px] font-semibold active:opacity-60" style={{ background: "rgba(118,118,128,0.3)", backdropFilter: "blur(10px)" }}>
                                    Deny
                                </button>
                                <button data-shot="approve-allow" onClick={() => phone.answer(chatId, a.id, true)} className="flex h-[42px] flex-[1.6] items-center justify-center gap-[6px] rounded-[12px] text-[16px] font-semibold active:opacity-60" style={{ background: BLUE }}>
                                    <Check size={18} strokeWidth={2.6} />
                                    Allow
                                </button>
                            </motion.div>
                        )}
                    </AnimatePresence>
                </div>
            );
        }
    }
}

const toolIcon: Record<ToolKind, { icon: typeof FileText; color: string }> = {
    read: { icon: FileText, color: "#64D2FF" },
    edit: { icon: Pencil, color: "#FF9F0A" },
    bash: { icon: SquareTerminal, color: "#30D158" },
    search: { icon: Search, color: "#BF5AF2" },
    web: { icon: Globe, color: "#5E5CE6" },
    agent: { icon: Bot, color: "#FF375F" },
};

function ToolsBubble({ steps, summary, took, tail }: { steps: ToolStep[]; summary: string; took: string; tail: boolean }) {
    const [open, setOpen] = useState(false);
    const kinds = [...new Set(steps.map((s) => s.kind))].slice(0, 4);
    return (
        <Bubble side="left" tail={tail} color={AGENT_BUBBLE} wide pad={false}>
            <button data-shot="tools-toggle" onClick={() => setOpen(!open)} className="flex w-full items-center gap-[10px] px-[11px] py-[9px] text-left">
                <span className="flex shrink-0">
                    {kinds.map((k, i) => {
                        const T = toolIcon[k];
                        return (
                            <span key={k} className="flex h-[28px] w-[28px] items-center justify-center rounded-full border-[2px]" style={{ borderColor: AGENT_BUBBLE, background: `color-mix(in oklab, ${T.color} 26%, #1c1c1e)`, marginLeft: i ? -9 : 0, zIndex: 10 - i }}>
                                <T.icon size={13} strokeWidth={2.4} style={{ color: T.color }} />
                            </span>
                        );
                    })}
                </span>
                <span className="flex min-w-0 flex-1 flex-col">
                    <span className="line-clamp-2 text-[15px] font-medium leading-[19px]">{summary}</span>
                    <span className="text-[12.5px]" style={{ color: LABEL2 }}>
                        {steps.length} {steps.length === 1 ? "step" : "steps"} · {took}
                    </span>
                </span>
                <motion.span animate={{ rotate: open ? 180 : 0 }}>
                    <ChevronDown size={18} style={{ color: LABEL2 }} />
                </motion.span>
            </button>
            <AnimatePresence initial={false}>
                {open && (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.25 }} className="overflow-hidden">
                        <div className="mx-[11px] mb-[10px] flex flex-col border-t border-white/10 pt-[6px]">
                            {steps.map((s) => {
                                const T = toolIcon[s.kind];
                                return (
                                    <div key={s.id} className="flex flex-col py-[5px]">
                                        <div className="flex items-center gap-[9px]">
                                            <T.icon size={15} strokeWidth={2.2} style={{ color: T.color }} className="shrink-0" />
                                            <span className="text-[14px]" style={{ color: LABEL2 }}>{s.title}</span>
                                            <span className="min-w-0 flex-1 truncate font-sf-mono text-[13px]">{s.target}</span>
                                            {s.added !== undefined && (
                                                <span className="shrink-0 font-sf-mono text-[12.5px]">
                                                    <span className="text-[#30D158]">+{s.added}</span> <span className="text-[#FF6961]">−{s.removed}</span>
                                                </span>
                                            )}
                                            {s.status === "done" && s.added === undefined && <Check size={14} className="shrink-0 text-[#30D158]" />}
                                        </div>
                                        {s.output && (
                                            <div className="ml-[24px] mt-[5px] rounded-[8px] bg-black/45 px-[9px] py-[6px] font-sf-mono text-[11.5px] leading-[17px]" style={{ color: LABEL2 }}>
                                                {s.output.map((line) => (
                                                    <div key={line} className={`truncate ${line.startsWith("✓") || line.includes("passed") ? "text-[#30D158]" : ""}`}>{line}</div>
                                                ))}
                                            </div>
                                        )}
                                    </div>
                                );
                            })}
                        </div>
                    </motion.div>
                )}
            </AnimatePresence>
        </Bubble>
    );
}

function ChangesBubble({ files, tail, onOpen }: { files: ChangedFile[]; tail: boolean; onOpen: () => void }) {
    const added = files.reduce((s, f) => s + f.added, 0);
    const removed = files.reduce((s, f) => s + f.removed, 0);
    return (
        <Bubble side="left" tail={tail} color={AGENT_BUBBLE} wide pad={false}>
            <button data-shot="changes" onClick={onOpen} className="flex w-full items-center gap-[11px] px-[11px] pb-[8px] pt-[10px] text-left">
                <span className="flex h-[44px] w-[44px] shrink-0 items-center justify-center rounded-[11px]" style={{ background: BLUE }}>
                    <FileDiff size={22} />
                </span>
                <span className="flex flex-1 flex-col">
                    <span className="text-[16px] font-semibold leading-[20px]">{files.length} files changed</span>
                    <span className="font-sf-mono text-[13px]">
                        <span className="text-[#30D158]">+{added}</span> <span className="text-[#FF6961]">−{removed}</span>
                    </span>
                </span>
                <ChevronRight size={18} style={{ color: LABEL3 }} />
            </button>
            <div className="mx-[11px] mb-[9px] flex flex-col gap-[3px] border-t border-white/10 pt-[7px]">
                {files.map((f) => (
                    <div key={f.path} className="flex items-center gap-[8px] text-[13px]">
                        <span className="h-[6px] w-[6px] shrink-0 rounded-full" style={{ background: f.status === "added" ? "#30D158" : f.status === "deleted" ? "#FF6961" : "#FF9F0A" }} />
                        <span className="min-w-0 flex-1 truncate font-sf-mono" style={{ color: LABEL2 }}>
                            {f.path.split("/").slice(0, -1).join("/")}/<span className="text-white">{f.path.split("/").pop()}</span>
                        </span>
                        <span className="shrink-0 font-sf-mono text-[12px] text-[#30D158]">+{f.added}</span>
                    </div>
                ))}
            </div>
        </Bubble>
    );
}

function Composer({ chatId, chat, w, nav, working }: { chatId: string; chat: Chat; w: Workspace; nav: Nav; working: boolean }) {
    const phone = usePhone();
    const [text, setText] = useState("");
    const [plus, setPlus] = useState(false);
    const blocks = phone.blocks(chatId);
    const waiting = blocks.some((b) => b.kind === "approval" && b.approval.status === "waiting");
    const send = (value: string) => {
        if (!value.trim()) return;
        phone.send(chatId, value.trim());
        setText("");
    };
    return (
        <div className="relative z-10" style={{ paddingBottom: SAFE_BOTTOM, background: "rgba(14,14,16,0.88)", backdropFilter: "blur(24px) saturate(180%)", borderTop: `0.5px solid ${SEP}` }}>
            <div className="flex gap-[6px] overflow-x-auto px-[10px] pt-[8px] [scrollbar-width:none]">
                <button data-shot="model-chip" onClick={() => nav.openModel(chatId)} className="flex h-[30px] shrink-0 items-center gap-[5px] rounded-full px-[11px] text-[13px] font-medium" style={{ background: "rgba(10,132,255,0.16)", color: "#64B5FF" }}>
                    <Sparkles size={13} />
                    {chat.model} · {chat.effort}
                    <ChevronDown size={13} />
                </button>
                {!working &&
                    !waiting &&
                    quickReplies.map((q) => (
                        <button key={q} onClick={() => send(q)} className="h-[30px] shrink-0 rounded-full border px-[11px] text-[13px] active:bg-white/10" style={{ borderColor: "rgba(255,255,255,0.14)", color: "rgba(255,255,255,0.85)" }}>
                            {q}
                        </button>
                    ))}
            </div>
            <div className="flex items-end gap-[8px] px-[10px] pb-[8px] pt-[8px]">
                <div className="relative">
                    <button data-shot="plus" onClick={() => setPlus(!plus)} aria-label="More" className="flex h-[36px] w-[36px] items-center justify-center rounded-full" style={{ background: RAISED }}>
                        <motion.span animate={{ rotate: plus ? 45 : 0 }} transition={spring}>
                            <Plus size={22} strokeWidth={2.2} style={{ color: LABEL2 }} />
                        </motion.span>
                    </button>
                    <AnimatePresence>
                        {plus && (
                            <>
                                <div className="fixed inset-0 z-20" onClick={() => setPlus(false)} />
                                <motion.div
                                    initial={{ opacity: 0, scale: 0.85, y: 10 }}
                                    animate={{ opacity: 1, scale: 1, y: 0 }}
                                    exit={{ opacity: 0, scale: 0.85, y: 10 }}
                                    transition={spring}
                                    className="absolute bottom-[46px] left-0 z-30 w-[240px] origin-bottom-left overflow-hidden rounded-[14px] shadow-[0_16px_40px_rgba(0,0,0,.6)]"
                                    style={{ background: "rgba(44,44,46,0.97)", backdropFilter: "blur(30px)" }}
                                >
                                    {[
                                        { label: "Terminal", icon: <SquareTerminal size={19} />, run: () => nav.push({ k: "terminal", ws: w.id }) },
                                        { label: "Model and effort", icon: <Sparkles size={19} />, run: () => nav.openModel(chatId) },
                                        { label: "Workspace info", icon: <BookOpen size={19} />, run: () => nav.push({ k: "info", ws: w.id }) },
                                        {
                                            label: "New topic",
                                            icon: <Hash size={19} />,
                                            run: () => {
                                                const made = phone.newChat(w.id);
                                                nav.push({ k: "chat", chat: made.id });
                                            },
                                        },
                                    ].map((item, i, all) => (
                                        <button
                                            key={item.label}
                                            onClick={() => {
                                                setPlus(false);
                                                item.run();
                                            }}
                                            className="flex h-[46px] w-full items-center justify-between px-[16px] text-[17px] active:bg-white/10"
                                            style={{ borderBottom: i < all.length - 1 ? `0.5px solid ${SEP}` : undefined }}
                                        >
                                            {item.label}
                                            <span style={{ color: LABEL2 }}>{item.icon}</span>
                                        </button>
                                    ))}
                                </motion.div>
                            </>
                        )}
                    </AnimatePresence>
                </div>
                <div className="flex min-h-[36px] flex-1 items-end rounded-[18px] border pl-[14px] pr-[4px]" style={{ borderColor: "rgba(255,255,255,0.16)" }}>
                    <textarea
                        data-shot="composer-input"
                        value={text}
                        rows={1}
                        onChange={(e) => setText(e.target.value)}
                        onKeyDown={(e) => {
                            if (e.key === "Enter" && !e.shiftKey) {
                                e.preventDefault();
                                send(text);
                            }
                        }}
                        placeholder={working ? "Add to the queue…" : "Message"}
                        className="max-h-[110px] flex-1 resize-none bg-transparent py-[7px] text-[17px] leading-[22px] outline-none placeholder:text-[rgba(235,235,245,0.35)]"
                    />
                    {working && !text ? (
                        <button data-shot="stop" onClick={() => phone.stop(chatId)} aria-label="Stop" className="mb-[4px] flex h-[28px] w-[28px] items-center justify-center rounded-full bg-white">
                            <Square size={11} fill="#000" className="text-black" />
                        </button>
                    ) : (
                        <motion.button data-shot="send" onClick={() => send(text)} aria-label="Send" animate={{ scale: text.trim() ? 1 : 0.6, opacity: text.trim() ? 1 : 0 }} transition={spring} className="mb-[4px] flex h-[28px] w-[28px] items-center justify-center rounded-full" style={{ background: BLUE }}>
                            <ArrowUp size={18} strokeWidth={2.8} />
                        </motion.button>
                    )}
                </div>
            </div>
        </div>
    );
}

// Workspace info (the contact page) ---------------------------------------------------------------------------------------------

function InfoScreen({ wsId, nav }: { wsId: string; nav: Nav }) {
    const phone = usePhone();
    const w = phone.workspace(wsId);
    const [scrolled, setScrolled] = useState(false);
    const files = useMemo(() => {
        if (!w) return [];
        for (const c of w.chats) {
            const found = phone.blocks(c.id).find((b) => b.kind === "changes");
            if (found && found.kind === "changes") return found.files;
        }
        return [];
    }, [w, phone]);
    if (!w) return null;
    const m = machines[w.machine];
    const p = projectById[w.project];
    const checks = w.checks ? { passing: ["Passing", "#30D158"], failing: ["Failing", "#FF453A"], running: ["Running", "#FF9F0A"] }[w.checks] : null;
    const actions = [
        { label: "message", icon: <MessageCircle size={21} />, run: () => (w.chats.length > 1 ? nav.push({ k: "topics", ws: w.id }) : w.chats[0] && nav.push({ k: "chat", chat: w.chats[0].id })) },
        { label: "terminal", icon: <SquareTerminal size={21} />, run: () => nav.push({ k: "terminal", ws: w.id }) },
        { label: w.pinned ? "unpin" : "pin", icon: w.pinned ? <PinOff size={21} /> : <Pin size={21} />, run: () => phone.togglePin(w.id) },
        {
            label: w.archived ? "restore" : "archive",
            icon: w.archived ? <ArchiveRestore size={21} /> : <Archive size={21} />,
            run: () => {
                if (w.archived) phone.unarchive(w.id);
                else {
                    phone.archive(w.id);
                    nav.pop();
                }
            },
        },
    ];
    return (
        <div className="absolute inset-0" style={{ background: "#000" }}>
            <NavBar solid={scrolled} title={scrolled ? w.name : undefined} left={<BackButton label="Back" onClick={nav.pop} />} />
            <div className="absolute inset-0 overflow-y-auto [scrollbar-width:none]" onScroll={(e) => setScrolled(e.currentTarget.scrollTop > 130)} style={{ paddingTop: SAFE_TOP + NAV_H, paddingBottom: SAFE_BOTTOM + 30 }}>
                <div className="flex flex-col items-center px-[20px] pb-[22px] pt-[6px]">
                    <Avatar w={w} size={104} />
                    <h2 className="mt-[12px] text-center text-[26px] font-semibold leading-[31px]">{w.name}</h2>
                    <div className="mt-[3px] flex items-center gap-[6px] text-[15px]" style={{ color: w.state === "idle" ? LABEL2 : stateColor[w.state] }}>
                        <span className="h-[8px] w-[8px] rounded-full" style={{ background: stateColor[w.state] }} />
                        {stateLabel[w.state]} · {w.age === "now" ? "just now" : `${w.age} ago`}
                    </div>
                    <div className="mt-[18px] flex w-full gap-[8px]">
                        {actions.map((a) => (
                            <button key={a.label} data-shot={`info-${a.label}`} onClick={a.run} className="flex h-[58px] flex-1 flex-col items-center justify-center gap-[3px] rounded-[12px] active:opacity-60" style={{ background: GROUPED, color: BLUE }}>
                                {a.icon}
                                <span className="text-[12px] font-medium">{a.label}</span>
                            </button>
                        ))}
                    </div>
                </div>

                <Section>
                    <Cell title="Project" value={p.name} icon={<span className="text-[14px] font-bold">{p.letter}</span>} iconBg={p.color} />
                    <Cell title="Machine" icon={<Cpu size={17} />} iconBg="#636366" value={<span className="flex items-center gap-[6px]"><span className="h-[7px] w-[7px] rounded-full" style={{ background: m.color }} />{m.name}</span>} />
                    <Cell title="Branch" icon={<GitBranch size={17} />} iconBg="#5E5CE6" sub={<span className="font-sf-mono text-[13px]">{w.branch}</span>} last={!w.pr && !checks} />
                    {w.pr && <Cell title={`Pull request #${w.pr}`} icon={<GitPullRequest size={17} />} iconBg="#30D158" value={w.group === "done" ? "Merged" : "Open"} chevron last={!checks} />}
                    {checks && <Cell title="Checks" icon={<Check size={17} strokeWidth={2.6} />} iconBg={checks[1]} value={<span style={{ color: checks[1] }}>{checks[0]}</span>} last />}
                </Section>

                <Section title={`Changes · +${count(w.added)} −${count(w.removed)}`} footer={files.length ? undefined : "The full list of changed files is on the Mac."}>
                    {files.length ? (
                        files.map((f, i) => (
                            <Cell key={f.path} last={i === files.length - 1} icon={<FileText size={16} />} iconBg={f.status === "added" ? "#30D158" : "#FF9F0A"} title={<span className="font-sf-mono text-[15px]">{f.path.split("/").pop()}</span>} sub={f.path.split("/").slice(0, -1).join("/")}>
                                <span className="font-sf-mono text-[13px]">
                                    <span className="text-[#30D158]">+{f.added}</span> <span className="text-[#FF6961]">−{f.removed}</span>
                                </span>
                            </Cell>
                        ))
                    ) : (
                        <Cell title="Lines changed" icon={<FileDiff size={16} />} iconBg="#FF9F0A" last value={<span className="font-sf-mono text-[15px]"><span className="text-[#30D158]">+{count(w.added)}</span> <span className="text-[#FF6961]">−{count(w.removed)}</span></span>} />
                    )}
                </Section>

                <Section title={`${w.chats.length} ${w.chats.length === 1 ? "chat" : "topics"}`}>
                    {w.chats.map((c, i) => (
                        <Cell key={c.id} last={i === w.chats.length - 1} icon={<Hash size={17} />} iconBg={c.state === "idle" ? "#636366" : c.state === "unread" ? BLUE : stateColor[c.state]} title={c.title} sub={`${c.model} · ${c.effort}`} chevron onClick={() => nav.push({ k: "chat", chat: c.id })} />
                    ))}
                </Section>

                <Section>
                    <Cell title={w.archived ? "Restore Workspace" : "Archive Workspace"} tint={BLUE} onClick={actions[3].run} last />
                </Section>
            </div>
        </div>
    );
}

// Terminal -----------------------------------------------------------------------------------------------------------

const toneColor = { mute: "rgba(235,235,245,0.45)", add: "#30D158", del: "#FF6961", amber: "#FF9F0A", blue: "#64B5FF" };

function TerminalScreen({ wsId, nav }: { wsId: string; nav: Nav }) {
    const phone = usePhone();
    const w = phone.workspace(wsId);
    const [tab, setTab] = useState(terminalTabs[0].id);
    const [typed, setTyped] = useState("");
    const [ctrl, setCtrl] = useState(false);
    if (!w) return null;
    const lines = tab === "tests" ? terminalLines : [{ text: `~/${w.branch.split("/")[1]} $ `, tone: "mute" as const }];
    const last = lines.length - 1;
    return (
        <div className="absolute inset-0 flex flex-col bg-[#0b0b0c]">
            <NavBar
                left={<BackButton label="Chat" onClick={nav.pop} />}
                center={
                    <div className="flex rounded-[9px] p-[2px]" style={{ background: "rgba(118,118,128,0.24)" }}>
                        {terminalTabs.map((t) => (
                            <button key={t.id} data-shot={`term-${t.id}`} onClick={() => setTab(t.id)} className="flex h-[28px] items-center gap-[5px] rounded-[7px] px-[14px] text-[13px] font-semibold" style={{ background: tab === t.id ? "#636366" : "transparent" }}>
                                <span className="h-[6px] w-[6px] rounded-full" style={{ background: machines[t.machine].color }} />
                                {t.title}
                            </button>
                        ))}
                    </div>
                }
                right={<IconButton label="New terminal" onClick={() => setTab(tab === "tests" ? "zsh" : "tests")}><Plus size={24} /></IconButton>}
            />
            <div className="flex-1 overflow-auto px-[14px] font-sf-mono text-[11.5px] leading-[18px] [scrollbar-width:none]" style={{ paddingTop: SAFE_TOP + NAV_H + 12 }}>
                {lines.map((line, i) => (
                    <div key={i} className="whitespace-pre" style={{ color: line.tone ? toneColor[line.tone] : "rgba(255,255,255,0.88)" }}>
                        {line.text || " "}
                        {i === last && (
                            <>
                                <span className="text-white">{typed}</span>
                                <motion.span className="inline-block h-[15px] w-[8px] translate-y-[3px] bg-white/80" animate={{ opacity: [1, 0, 1] }} transition={{ duration: 1, repeat: Infinity }} />
                            </>
                        )}
                    </div>
                ))}
            </div>
            <div style={{ paddingBottom: SAFE_BOTTOM, background: "rgba(28,28,30,0.95)", borderTop: `0.5px solid ${SEP}` }}>
                <div className="flex items-center gap-[6px] px-[8px] pt-[8px]">
                    {terminalKeys.map((k) => (
                        <button
                            key={k}
                            onClick={() => (k === "ctrl" ? setCtrl(!ctrl) : k === "esc" ? setTyped("") : undefined)}
                            className="h-[36px] flex-1 rounded-[8px] font-sf-mono text-[13px] active:bg-white/30"
                            style={{ background: k === "ctrl" && ctrl ? BLUE : "#3A3A3C" }}
                        >
                            {k}
                        </button>
                    ))}
                </div>
                <div className="flex items-center gap-[8px] px-[8px] py-[8px]">
                    <input
                        value={typed}
                        onChange={(e) => setTyped(e.target.value)}
                        placeholder={`Type on ${machines[terminalTabs.find((t) => t.id === tab)!.machine].name}`}
                        className="h-[36px] flex-1 rounded-[18px] border bg-transparent px-[14px] font-sf-mono text-[14px] outline-none placeholder:text-[rgba(235,235,245,0.35)]"
                        style={{ borderColor: "rgba(255,255,255,0.16)" }}
                    />
                    <button onClick={() => setTyped("")} className="flex h-[32px] w-[32px] items-center justify-center rounded-full" style={{ background: BLUE }} aria-label="Run">
                        <ArrowUp size={18} strokeWidth={2.8} />
                    </button>
                </div>
            </div>
        </div>
    );
}

// Dashboard ----------------------------------------------------------------------------------------------------------

function Meter({ label, value, sub, color }: { label: string; value: number; sub: string; color: string }) {
    return (
        <div className="flex flex-col gap-[6px] px-[16px] py-[11px]">
            <div className="flex items-baseline justify-between">
                <span className="text-[15px]">{label}</span>
                <span className="text-[15px] font-semibold tabular-nums">{value}%</span>
            </div>
            <div className="h-[6px] overflow-hidden rounded-full bg-white/10">
                <motion.div className="h-full rounded-full" style={{ background: color }} initial={{ width: 0 }} animate={{ width: `${value}%` }} transition={{ duration: 0.8, ease: "easeOut" }} />
            </div>
            <span className="text-[12px]" style={{ color: LABEL2 }}>{sub}</span>
        </div>
    );
}

function DashboardTab({ nav }: { nav: Nav }) {
    const phone = usePhone();
    const [scrolled, setScrolled] = useState(false);
    const max = Math.max(...activity);
    const working = phone.active.filter((w) => w.state === "working").length;
    const feedIcon = { needs: [SquareTerminal, stateColor["needs-you"]], failed: [X, stateColor.failed], done: [Check, "#30D158"], merged: [GitPullRequest, "#BF5AF2"], started: [Sparkles, stateColor.working] } as const;
    return (
        <div className="absolute inset-0">
            <NavBar solid={scrolled} title={scrolled ? "Dashboard" : undefined} />
            <div className="absolute inset-0 overflow-y-auto [scrollbar-width:none]" onScroll={(e) => setScrolled(e.currentTarget.scrollTop > 38)} style={{ paddingTop: SAFE_TOP + NAV_H, paddingBottom: SAFE_BOTTOM + TAB_H + 24 }}>
                <LargeTitle>Dashboard</LargeTitle>
                <div className="px-[16px] pb-[16px] text-[15px]" style={{ color: LABEL2 }}>
                    {working} agents working, {phone.needsYou.length} waiting for you
                </div>

                <div className="mx-[16px] mb-[30px] grid grid-cols-2 gap-[10px]">
                    {[
                        { label: "Spent today", value: `$${today.cost.toFixed(2)}`, sub: `${today.costChange}% vs yesterday`, color: "#30D158" },
                        { label: "Needs you", value: String(phone.needsYou.length), sub: "approvals and failures", color: stateColor["needs-you"] },
                        { label: "Lines changed", value: `+${count(today.linesAdded)}`, sub: `−${today.linesRemoved} removed`, color: BLUE },
                        { label: "Merged", value: String(today.merged), sub: `${Math.round(today.agentMinutes / 60)}h ${today.agentMinutes % 60}m of agent time`, color: "#BF5AF2" },
                    ].map((t) => (
                        <div key={t.label} className="flex flex-col rounded-[12px] px-[14px] py-[12px]" style={{ background: GROUPED }}>
                            <span className="text-[13px] font-medium" style={{ color: t.color }}>{t.label}</span>
                            <span className="mt-[2px] text-[28px] font-semibold leading-[34px] tabular-nums">{t.value}</span>
                            <span className="text-[12px]" style={{ color: LABEL2 }}>{t.sub}</span>
                        </div>
                    ))}
                </div>

                <Section title="Waiting for you">
                    {phone.needsYou.length === 0 && <Cell title="Nothing waits" sub="Every agent has what it needs." last />}
                    {phone.needsYou.map((w, i) => (
                        <button key={w.id} onClick={() => nav.open(w)} className="flex w-full items-center gap-[12px] pl-[16px] text-left active:bg-white/10">
                            <Avatar w={w} size={36} />
                            <span className="flex min-w-0 flex-1 items-center gap-2 py-[10px] pr-[16px]" style={{ borderBottom: i < phone.needsYou.length - 1 ? `0.5px solid ${SEP}` : undefined }}>
                                <span className="flex min-w-0 flex-1 flex-col">
                                    <span className="truncate text-[16px] font-medium">{w.name}</span>
                                    <span className="truncate text-[13px]" style={{ color: stateColor[w.state] }}>{w.detail}</span>
                                </span>
                                <ChevronRight size={18} style={{ color: LABEL3 }} />
                            </span>
                        </button>
                    ))}
                </Section>

                <Section title={`${account.name} · ${account.plan}`}>
                    <Meter label="5-hour window" value={account.fiveHour} sub={`Resets at ${account.fiveHourReset}`} color={BLUE} />
                    <div style={{ borderTop: `0.5px solid ${SEP}` }} className="ml-[16px]" />
                    <Meter label="This week" value={account.week} sub={`Resets ${account.weekReset}`} color="#5E5CE6" />
                    <div style={{ borderTop: `0.5px solid ${SEP}` }} className="ml-[16px]" />
                    <Meter label="Fable" value={account.fable} sub="Long tasks this week" color="#BF5AF2" />
                </Section>

                <Section title="Activity · last 24 hours" footer={`${today.tokens} tokens today, ${today.agentMinutes} agent minutes.`}>
                    <div className="px-[14px] pb-[10px] pt-[14px]">
                        <div className="flex h-[96px] items-end gap-[3px]">
                            {activity.map((v, i) => (
                                <motion.div key={i} className="flex-1 rounded-[3px]" style={{ background: i === activity.length - 1 ? BLUE : "rgba(10,132,255,0.45)" }} initial={{ height: 0 }} animate={{ height: `${Math.max(4, (v / max) * 100)}%` }} transition={{ duration: 0.6, delay: i * 0.015 }} />
                            ))}
                        </div>
                        <div className="mt-[6px] flex justify-between text-[11px]" style={{ color: LABEL3 }}>
                            <span>6 PM</span>
                            <span>12 AM</span>
                            <span>6 AM</span>
                            <span>12 PM</span>
                            <span>Now</span>
                        </div>
                    </div>
                </Section>

                <Section title="Machines">
                    {Object.values(machines).map((m, i, all) => (
                        <div key={m.id} className="flex items-center gap-[12px] pl-[16px]">
                            <span className="flex h-[29px] w-[29px] items-center justify-center rounded-[7px]" style={{ background: "#636366" }}>
                                <Cpu size={17} />
                            </span>
                            <span className="flex flex-1 flex-col gap-[6px] py-[11px] pr-[16px]" style={{ borderBottom: i < all.length - 1 ? `0.5px solid ${SEP}` : undefined }}>
                                <span className="flex items-center justify-between">
                                    <span className="flex items-center gap-[7px] text-[17px]">
                                        {m.name}
                                        <span className="h-[7px] w-[7px] rounded-full" style={{ background: m.online ? "#30D158" : "#8E8E93" }} />
                                    </span>
                                    <span className="text-[15px]" style={{ color: LABEL2 }}>{m.agents} agents</span>
                                </span>
                                <span className="flex gap-[14px] text-[12px]" style={{ color: LABEL2 }}>
                                    {[["CPU", m.cpu], ["Memory", m.memory]].map(([label, v]) => (
                                        <span key={label} className="flex flex-1 items-center gap-[6px]">
                                            {label}
                                            <span className="h-[4px] flex-1 overflow-hidden rounded-full bg-white/10">
                                                <span className="block h-full rounded-full" style={{ width: `${v}%`, background: m.color }} />
                                            </span>
                                            <span className="tabular-nums">{v}%</span>
                                        </span>
                                    ))}
                                </span>
                            </span>
                        </div>
                    ))}
                </Section>

                <Section title="Recent">
                    {feed.map((e, i) => {
                        const w = phone.workspace(e.workspace);
                        const [Icon, color] = feedIcon[e.kind];
                        return (
                            <button key={e.id} onClick={() => w && !w.archived && nav.open(w)} className="flex w-full items-center gap-[12px] pl-[16px] text-left active:bg-white/10">
                                <span className="flex h-[29px] w-[29px] shrink-0 items-center justify-center rounded-full" style={{ background: `color-mix(in oklab, ${color} 22%, transparent)` }}>
                                    <Icon size={15} strokeWidth={2.4} style={{ color }} />
                                </span>
                                <span className="flex min-w-0 flex-1 items-center gap-2 py-[10px] pr-[16px]" style={{ borderBottom: i < feed.length - 1 ? `0.5px solid ${SEP}` : undefined }}>
                                    <span className="flex min-w-0 flex-1 flex-col">
                                        <span className="truncate text-[15px]">{e.title}</span>
                                        <span className="truncate text-[13px]" style={{ color: LABEL2 }}>{w?.name}</span>
                                    </span>
                                    <span className="shrink-0 text-[13px]" style={{ color: LABEL3 }}>{e.at}</span>
                                </span>
                            </button>
                        );
                    })}
                </Section>
            </div>
        </div>
    );
}

// Settings -----------------------------------------------------------------------------------------------------------

function SettingsTab() {
    const [scrolled, setScrolled] = useState(false);
    const [notify, setNotify] = useState({ needs: true, failed: true, done: false, sound: true });
    const [current, setCurrent] = useState(account.name);
    return (
        <div className="absolute inset-0" style={{ background: "#000" }}>
            <NavBar solid={scrolled} title={scrolled ? "Settings" : undefined} />
            <div className="absolute inset-0 overflow-y-auto [scrollbar-width:none]" onScroll={(e) => setScrolled(e.currentTarget.scrollTop > 38)} style={{ paddingTop: SAFE_TOP + NAV_H, paddingBottom: SAFE_BOTTOM + TAB_H + 24 }}>
                <LargeTitle>Settings</LargeTitle>
                <div className="h-[10px]" />
                <Section>
                    <div className="flex items-center gap-[14px] px-[16px] py-[12px]">
                        <span className="flex h-[60px] w-[60px] items-center justify-center rounded-full bg-gradient-to-b from-[#8E8E93] to-[#48484A] text-[24px] font-semibold">M</span>
                        <span className="flex flex-col">
                            <span className="text-[20px] font-semibold">Marc</span>
                            <span className="text-[14px]" style={{ color: LABEL2 }}>Personal · 2 Macs paired</span>
                        </span>
                    </div>
                </Section>
                <Section title="Claude accounts" footer="New chats use the account with a check.">
                    {accounts.map((a, i) => (
                        <Cell key={a.name} last={i === accounts.length - 1} onClick={() => setCurrent(a.name)} icon={<Sparkles size={16} />} iconBg="#D97757" title={a.name} sub={`${a.org} · ${a.plan} · ${a.fiveHour}% of 5 hours`}>
                            {current === a.name && <Check size={20} strokeWidth={2.6} style={{ color: BLUE }} />}
                        </Cell>
                    ))}
                </Section>
                <Section title="Machines">
                    {Object.values(machines).map((m, i, all) => (
                        <Cell key={m.id} last={i === all.length - 1} icon={<Cpu size={17} />} iconBg="#636366" title={m.name} sub={m.online ? "Online" : "Offline"} value={<span className="h-[8px] w-[8px] rounded-full inline-block" style={{ background: m.color }} />} />
                    ))}
                </Section>
                <Section title="Notifications" footer="An approval always reaches you, even in Focus.">
                    <Cell icon={<Bell size={17} />} iconBg="#FF9F0A" title="Needs you"><Toggle on={notify.needs} onChange={(v) => setNotify({ ...notify, needs: v })} /></Cell>
                    <Cell icon={<X size={17} strokeWidth={2.6} />} iconBg="#FF453A" title="Failed"><Toggle on={notify.failed} onChange={(v) => setNotify({ ...notify, failed: v })} /></Cell>
                    <Cell icon={<Check size={17} strokeWidth={2.6} />} iconBg="#30D158" title="Done"><Toggle on={notify.done} onChange={(v) => setNotify({ ...notify, done: v })} /></Cell>
                    <Cell icon={<Bell size={17} />} iconBg="#5E5CE6" title="Sound" last><Toggle on={notify.sound} onChange={(v) => setNotify({ ...notify, sound: v })} /></Cell>
                </Section>
                <div className="pb-4 text-center text-[13px]" style={{ color: LABEL3 }}>Pitwall 1.0 (214)</div>
            </div>
        </div>
    );
}

// Sheets -------------------------------------------------------------------------------------------------------------

function Sheet({ open, onClose, children, top = 60, shot }: { open: boolean; onClose: () => void; children: React.ReactNode; top?: number; shot?: string }) {
    const controls = useDragControls();
    return (
        <AnimatePresence>
            {open && (
                <>
                    <motion.div key="dim" className="absolute inset-0 z-50 bg-black/55" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose} />
                    <motion.div
                        key="sheet"
                        data-shot={shot}
                        className="absolute inset-x-0 bottom-0 z-50 flex flex-col overflow-hidden rounded-t-[14px]"
                        style={{ top, background: GROUPED === "#1C1C1E" ? "#1C1C1E" : GROUPED }}
                        initial={{ y: "100%" }}
                        animate={{ y: 0 }}
                        exit={{ y: "100%" }}
                        transition={{ type: "spring", stiffness: 380, damping: 40 }}
                        drag="y"
                        dragListener={false}
                        dragControls={controls}
                        dragConstraints={{ top: 0, bottom: 0 }}
                        dragElastic={{ top: 0, bottom: 0.7 }}
                        onDragEnd={(_, info) => (info.offset.y > 110 || info.velocity.y > 600) && onClose()}
                    >
                        <div className="flex shrink-0 justify-center pb-[2px] pt-[6px]" onPointerDown={(e) => controls.start(e)} style={{ touchAction: "none" }}>
                            <span className="h-[5px] w-[36px] rounded-full bg-white/25" />
                        </div>
                        <div className="flex min-h-0 flex-1 flex-col" onPointerDown={(e) => (e.target as HTMLElement).closest("[data-grab]") && controls.start(e)}>
                            {children}
                        </div>
                    </motion.div>
                </>
            )}
        </AnimatePresence>
    );
}

function ActionSheet({ open, onClose, title, actions }: { open: boolean; onClose: () => void; title?: string; actions: { label: string; icon: React.ReactNode; run: () => void; off?: boolean }[] }) {
    return (
        <AnimatePresence>
            {open && (
                <>
                    <motion.div className="absolute inset-0 z-50 bg-black/55" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose} />
                    <motion.div className="absolute inset-x-[8px] z-50 flex flex-col gap-[8px]" style={{ bottom: SAFE_BOTTOM }} initial={{ y: 400 }} animate={{ y: 0 }} exit={{ y: 400 }} transition={{ type: "spring", stiffness: 420, damping: 40 }}>
                        <div className="overflow-hidden rounded-[14px]" style={{ background: "rgba(44,44,46,0.97)", backdropFilter: "blur(30px)" }}>
                            {title && <div className="px-4 py-[12px] text-center text-[13px] font-semibold" style={{ color: LABEL2, borderBottom: `0.5px solid ${SEP}` }}>{title}</div>}
                            {actions
                                .filter((a) => !a.off)
                                .map((a, i, all) => (
                                    <button
                                        key={a.label}
                                        data-shot={`more-${a.label.toLowerCase().replace(/\s/g, "-")}`}
                                        onClick={() => {
                                            onClose();
                                            a.run();
                                        }}
                                        className="flex h-[57px] w-full items-center justify-center gap-[10px] text-[20px] active:bg-white/10"
                                        style={{ color: BLUE, borderBottom: i < all.length - 1 ? `0.5px solid ${SEP}` : undefined }}
                                    >
                                        {a.icon}
                                        {a.label}
                                    </button>
                                ))}
                        </div>
                        <button onClick={onClose} className="h-[57px] rounded-[14px] text-[20px] font-semibold active:bg-white/10" style={{ background: "rgba(44,44,46,0.97)", color: BLUE }}>
                            Cancel
                        </button>
                    </motion.div>
                </>
            )}
        </AnimatePresence>
    );
}

function ModelSheet({ chatId, onClose }: { chatId: string | null; onClose: () => void }) {
    const phone = usePhone();
    const found = chatId ? phone.chatOf(chatId) : undefined;
    const chat = found?.chat;
    return (
        <Sheet open={!!chat} onClose={onClose} top={340} shot="model-sheet">
            {chat && chatId && (
                <>
                    <div data-grab className="flex h-[44px] shrink-0 items-center justify-between px-[16px]">
                        <span className="w-[60px]" />
                        <span className="text-[17px] font-semibold">Model</span>
                        <button onClick={onClose} className="w-[60px] text-right text-[17px] font-semibold" style={{ color: BLUE }}>Done</button>
                    </div>
                    <div className="flex-1 overflow-y-auto pt-[8px] [scrollbar-width:none]">
                        <div className="mx-[16px] mb-[22px] overflow-hidden rounded-[12px]" style={{ background: RAISED }}>
                            {models.map((m, i) => (
                                <button key={m.id} data-shot={`model-${m.id}`} onClick={() => phone.setChoice(chatId, { model: m.name })} className="flex w-full items-center gap-[12px] pl-[16px] text-left active:bg-white/10">
                                    <span className="flex flex-1 items-center py-[10px] pr-[16px]" style={{ borderBottom: i < models.length - 1 ? `0.5px solid ${SEP}` : undefined }}>
                                        <span className="flex flex-1 flex-col">
                                            <span className="text-[17px]">{m.name}</span>
                                            <span className="text-[13px]" style={{ color: LABEL2 }}>{m.note}</span>
                                        </span>
                                        {chat.model === m.name && <Check size={20} strokeWidth={2.6} style={{ color: BLUE }} />}
                                    </span>
                                </button>
                            ))}
                        </div>
                        <div className="px-[32px] pb-[7px] text-[13px] uppercase" style={{ color: LABEL2 }}>Effort</div>
                        <div className="mx-[16px] flex rounded-[9px] p-[2px]" style={{ background: "rgba(118,118,128,0.24)" }}>
                            {efforts.map((e) => (
                                <button key={e} data-shot={`effort-${e}`} onClick={() => phone.setChoice(chatId, { effort: e })} className="relative h-[32px] flex-1 text-[13px] font-semibold">
                                    {chat.effort === e && <motion.span layoutId="p4-effort" className="absolute inset-0 rounded-[7px] bg-[#636366] shadow-[0_3px_8px_rgba(0,0,0,.12)]" transition={spring} />}
                                    <span className="relative">{e}</span>
                                </button>
                            ))}
                        </div>
                        <div className="px-[32px] pt-[8px] text-[13px] leading-[18px]" style={{ color: LABEL2 }}>
                            More effort thinks longer before it answers. It applies to the next message in “{chat.title}”.
                        </div>
                    </div>
                </>
            )}
        </Sheet>
    );
}

function NewWorkspaceSheet({ open, onClose, onMade }: { open: boolean; onClose: () => void; onMade: (w: Workspace) => void }) {
    const phone = usePhone();
    const [name, setName] = useState("");
    const [project, setProject] = useState(projects[0].id);
    const [machine, setMachine] = useState<MachineId>("home");
    const [prompt, setPrompt] = useState("");
    const ready = name.trim().length > 0;
    const close = () => {
        onClose();
        setTimeout(() => {
            setName("");
            setPrompt("");
        }, 300);
    };
    return (
        <Sheet open={open} onClose={close} top={58} shot="new-sheet">
            <div data-grab className="flex h-[48px] shrink-0 items-center justify-between px-[16px]">
                <button onClick={close} className="w-[70px] text-left text-[17px]" style={{ color: BLUE }}>Cancel</button>
                <span className="text-[17px] font-semibold">New Workspace</span>
                <button
                    data-shot="create"
                    disabled={!ready}
                    onClick={() => {
                        const w = phone.newWorkspace({ name: name.trim(), project, machine, prompt: prompt.trim() });
                        close();
                        onMade(w);
                    }}
                    className="w-[70px] text-right text-[17px] font-semibold"
                    style={{ color: ready ? BLUE : LABEL3 }}
                >
                    Create
                </button>
            </div>
            <div className="flex-1 overflow-y-auto pt-[12px] [scrollbar-width:none]">
                <div className="flex flex-col items-center pb-[20px]">
                    <Avatar w={{ project, state: "idle" }} size={76} badge={false} />
                </div>
                <div className="mx-[16px] mb-[24px] overflow-hidden rounded-[12px]" style={{ background: RAISED }}>
                    <input data-shot="new-name" autoFocus value={name} onChange={(e) => setName(e.target.value)} placeholder="Name, like “Standings tie-break”" className="h-[48px] w-full bg-transparent px-[16px] text-[17px] outline-none placeholder:text-[rgba(235,235,245,0.3)]" />
                </div>
                <div className="px-[32px] pb-[7px] text-[13px] uppercase" style={{ color: LABEL2 }}>Project</div>
                <div className="mb-[20px] flex gap-[14px] overflow-x-auto px-[16px] pb-1 pt-[5px] [scrollbar-width:none]">
                    {projects.map((p) => (
                        <button key={p.id} data-shot={`new-project-${p.id}`} onClick={() => setProject(p.id)} className="flex w-[62px] shrink-0 flex-col items-center gap-[6px]">
                            <span className="relative flex h-[56px] w-[56px] items-center justify-center rounded-full text-[22px] font-semibold" style={{ background: p.color, boxShadow: project === p.id ? `0 0 0 3px #1C1C1E, 0 0 0 5.5px ${BLUE}` : undefined }}>
                                {p.letter}
                            </span>
                            <span className="w-full truncate text-center text-[12px]" style={{ color: project === p.id ? "#fff" : LABEL2 }}>{p.name}</span>
                        </button>
                    ))}
                </div>
                <div className="px-[32px] pb-[7px] text-[13px] uppercase" style={{ color: LABEL2 }}>Runs on</div>
                <div className="mx-[16px] mb-[24px] flex rounded-[9px] p-[2px]" style={{ background: "rgba(118,118,128,0.24)" }}>
                    {Object.values(machines).map((m) => (
                        <button key={m.id} onClick={() => setMachine(m.id)} className="relative flex h-[34px] flex-1 items-center justify-center gap-[6px] text-[14px] font-semibold">
                            {machine === m.id && <motion.span layoutId="p4-machine" className="absolute inset-0 rounded-[7px] bg-[#636366]" transition={spring} />}
                            <span className="relative h-[7px] w-[7px] rounded-full" style={{ background: m.color }} />
                            <span className="relative">{m.name}</span>
                        </button>
                    ))}
                </div>
                <div className="px-[32px] pb-[7px] text-[13px] uppercase" style={{ color: LABEL2 }}>First message</div>
                <div className="mx-[16px] overflow-hidden rounded-[12px]" style={{ background: RAISED }}>
                    <textarea value={prompt} onChange={(e) => setPrompt(e.target.value)} rows={5} placeholder="What should the agent do? You can leave it empty and write later." className="w-full resize-none bg-transparent px-[16px] py-[12px] text-[17px] leading-[22px] outline-none placeholder:text-[rgba(235,235,245,0.3)]" />
                </div>
                <div className="px-[32px] pt-[8px] text-[13px] leading-[18px]" style={{ color: LABEL2 }}>
                    A new branch from main, in its own folder on {machines[machine].name}.
                </div>
            </div>
        </Sheet>
    );
}
