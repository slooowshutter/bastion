"use client";

// P2 "Drawer": chat first, as the Claude and ChatGPT apps are. The app opens in the last chat; every workspace
// lives in a drawer on the left that pushes the chat aside. The chats of a workspace are a sheet under its title,
// not a row of tabs, and an approval docks above the composer so it is never lost in the scroll.

import { AnimatePresence, animate, motion, useMotionValue, useScroll, useTransform, type PanInfo } from "framer-motion";
import {
    Archive,
    ArchiveRestore,
    ArrowUp,
    Bot,
    Camera,
    Check,
    ChevronDown,
    ChevronRight,
    CircleAlert,
    Copy,
    Ellipsis,
    FileDiff,
    FileText,
    Folder,
    GitBranch,
    GitPullRequest,
    Globe,
    Image as ImageIcon,
    LayoutDashboard,
    MailOpen,
    Menu,
    Pencil,
    Pin,
    PinOff,
    Plus,
    Search,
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
    groups,
    machines,
    models,
    projectById,
    projects,
    terminalKeys,
    terminalLines,
    terminalTabs,
    today,
    type AgentState,
    type Approval,
    type Block,
    type ChangedFile,
    type MachineId,
    type ToolKind,
    type Workspace,
} from "../data";
import { Rich, SAFE_BOTTOM, SAFE_TOP, SwipeRow } from "../kit";
import { usePhone } from "../state";
import type { PhoneMeta } from "./index";

export const meta: PhoneMeta = {
    id: "p2",
    name: "Drawer",
    inspiredBy: "Claude and ChatGPT for iPhone",
    idea: "The app opens in the chat you left, like Claude. Every workspace sits in a drawer on the left, and the chats of a workspace are one tap on its title instead of a row of tabs. An approval docks above the keyboard, so it waits for you in plain sight.",
    tryThis: [
        "Drag the chat to the right, or tap ☰, to open the drawer",
        "Swipe a workspace left to archive it, then tap Undo",
        "Hold a workspace (or tap ⋯) for Pin, Mark read, Terminal, Archive",
        "Tap the title to switch chats or start a new one",
        "Tap Allow on the docked card, then send a message",
        "Open Dashboard from the drawer",
    ],
    tone: "dark",
    background: "#FAF9F5",
};

// Claude's warm paper, its greys and its terracotta.
const C = {
    bg: "#FAF9F5",
    drawer: "#F1EEE6",
    card: "#FFFFFF",
    sunk: "#F0EDE5",
    ink: "#1F1E1B",
    body: "#3D3A35",
    soft: "#74706A",
    faint: "#A9A49B",
    line: "rgba(31,30,27,0.08)",
    lineStrong: "rgba(31,30,27,0.14)",
    accent: "#C96442",
    accentSoft: "#F5E6DE",
    add: "#2F8F55",
    del: "#C2453A",
};
const dot: Record<AgentState, string> = { "needs-you": "#D9622B", failed: "#C9433A", working: "#D49A1A", unread: "#3A78DC", idle: "#C3BEB4" };
const spring = { type: "spring" as const, stiffness: 420, damping: 40 };
const DRAWER = 322;
const serif = "var(--font-new-york)";
const mono = "var(--font-sf-mono)";

type Sheet = null | "chats" | "plus" | "model" | "terminal" | "new" | "changes";

export default function Design() {
    const phone = usePhone();
    const [chatId, setChatId] = useState("c-rule");
    const [page, setPage] = useState<"chat" | "dashboard">("chat");
    const [sheet, setSheet] = useState<Sheet>(null);
    const [menuFor, setMenuFor] = useState<string | null>(null);
    const x = useMotionValue(0);
    const [drawerOpen, setDrawerOpen] = useState(false);

    const openDrawer = (open: boolean) => {
        setDrawerOpen(open);
        animate(x, open ? DRAWER : 0, spring);
    };
    const openChat = (id: string) => {
        setChatId(id);
        setPage("chat");
        openDrawer(false);
    };
    const current = phone.chatOf(chatId);

    // The chat follows a finger to the right, as Claude's does; the drawer closes the same way back.
    const panStart = useRef<number | null>(null);
    const onPanStart = (e: PointerEvent, info: PanInfo) => {
        const target = e.target as HTMLElement;
        if (target.closest("textarea, input, [data-nopan]") || Math.abs(info.delta.y) > Math.abs(info.delta.x)) {
            panStart.current = null;
            return;
        }
        panStart.current = x.get();
    };
    const onPan = (_: PointerEvent, info: PanInfo) => {
        if (panStart.current === null) return;
        x.set(Math.min(DRAWER, Math.max(0, panStart.current + info.offset.x)));
    };
    const onPanEnd = (_: PointerEvent, info: PanInfo) => {
        if (panStart.current === null) return;
        panStart.current = null;
        openDrawer(x.get() + info.velocity.x * 0.15 > DRAWER / 2);
    };

    const dim = useTransform(x, [0, DRAWER], [0, 0.32]);
    const radius = useTransform(x, [0, DRAWER], [0, 28]);
    const drawerShift = useTransform(x, [0, DRAWER], [-60, 0]);

    return (
        <div className="relative h-full w-full overflow-hidden" style={{ background: C.drawer, color: C.ink }}>
            <motion.div className="absolute inset-y-0 left-0" style={{ width: DRAWER, x: drawerShift }}>
                <Drawer
                    currentChat={chatId}
                    page={page}
                    onChat={openChat}
                    onDashboard={() => {
                        setPage("dashboard");
                        openDrawer(false);
                    }}
                    onNew={() => setSheet("new")}
                    onMenu={setMenuFor}
                />
            </motion.div>

            <motion.div
                className="absolute inset-0 overflow-hidden"
                style={{ x, borderRadius: radius, background: C.bg, boxShadow: "-12px 0 40px rgba(31,30,27,0.10)", touchAction: "pan-y" }}
                onPanStart={onPanStart}
                onPan={onPan}
                onPanEnd={onPanEnd}
                data-shot="main"
            >
                {page === "dashboard" ? (
                    <Dashboard onMenu={() => openDrawer(true)} onChat={openChat} />
                ) : current ? (
                    <ChatView
                        key={chatId}
                        chatId={chatId}
                        onMenu={() => openDrawer(true)}
                        onSheet={setSheet}
                        onNewChat={() => setChatId(phone.newChat(current.workspace.id).id)}
                    />
                ) : (
                    <EmptyChat onMenu={() => openDrawer(true)} onNew={() => setSheet("new")} />
                )}
                <motion.div
                    className="absolute inset-0 z-40"
                    style={{ background: "#1F1E1B", opacity: dim, pointerEvents: drawerOpen ? "auto" : "none" }}
                    onClick={() => openDrawer(false)}
                    data-shot="scrim"
                />
            </motion.div>

            <AnimatePresence>
                {sheet === "chats" && current && (
                    <SheetShell key="chats" onClose={() => setSheet(null)}>
                        <ChatsSheet
                            workspace={current.workspace}
                            chatId={chatId}
                            onPick={(id) => {
                                setChatId(id);
                                setSheet(null);
                            }}
                            onNew={() => {
                                setChatId(phone.newChat(current.workspace.id).id);
                                setSheet(null);
                            }}
                            onTerminal={() => setSheet("terminal")}
                        />
                    </SheetShell>
                )}
                {sheet === "model" && current && (
                    <SheetShell key="model" onClose={() => setSheet(null)}>
                        <ModelSheet chatId={chatId} onDone={() => setSheet(null)} />
                    </SheetShell>
                )}
                {sheet === "terminal" && (
                    <SheetShell key="terminal" onClose={() => setSheet(null)} dark tall>
                        <TerminalSheet machine={current?.workspace.machine ?? "home"} onClose={() => setSheet(null)} />
                    </SheetShell>
                )}
                {sheet === "changes" && current && (
                    <SheetShell key="changes" onClose={() => setSheet(null)} tall>
                        <ChangesSheet chatId={chatId} onClose={() => setSheet(null)} />
                    </SheetShell>
                )}
                {sheet === "new" && (
                    <SheetShell key="new" onClose={() => setSheet(null)} tall>
                        <NewWorkspaceSheet
                            onClose={() => setSheet(null)}
                            onMade={(w) => {
                                setSheet(null);
                                openChat(w.chats[0].id);
                            }}
                        />
                    </SheetShell>
                )}
            </AnimatePresence>
            {/* The "+" of the composer: its own sheet, since it carries what is attached. */}
            <AnimatePresence>
                {sheet === "plus" && (
                    <SheetShell key="plus" onClose={() => setSheet(null)}>
                        <PlusSheet
                            onPick={(what) => {
                                if (what === "terminal" || what === "changes") setSheet(what);
                                else {
                                    window.dispatchEvent(new CustomEvent("p2-attach", { detail: what }));
                                    setSheet(null);
                                }
                            }}
                        />
                    </SheetShell>
                )}
            </AnimatePresence>

            <AnimatePresence>
                {menuFor && (
                    <ContextMenu
                        workspaceId={menuFor}
                        onClose={() => setMenuFor(null)}
                        onTerminal={() => {
                            setMenuFor(null);
                            setSheet("terminal");
                        }}
                    />
                )}
            </AnimatePresence>

            <UndoToast />
        </div>
    );
}

// The drawer ---------------------------------------------------------------------------------------------------------

function Drawer({
    currentChat,
    page,
    onChat,
    onDashboard,
    onNew,
    onMenu,
}: {
    currentChat: string;
    page: "chat" | "dashboard";
    onChat: (id: string) => void;
    onDashboard: () => void;
    onNew: () => void;
    onMenu: (id: string) => void;
}) {
    const phone = usePhone();
    const [query, setQuery] = useState("");
    const [showArchived, setShowArchived] = useState(false);
    const archivedRef = useRef<HTMLDivElement>(null);
    useEffect(() => {
        if (!showArchived) return;
        const timer = setTimeout(() => archivedRef.current?.scrollIntoView({ block: "end", behavior: "smooth" }), 260);
        return () => clearTimeout(timer);
    }, [showArchived]);
    const q = query.trim().toLowerCase();
    const match = (w: Workspace) => !q || w.name.toLowerCase().includes(q) || w.branch.includes(q) || w.chats.some((c) => c.title.toLowerCase().includes(q));
    const list = phone.active.filter(match);
    const pinned = list.filter((w) => w.pinned);
    const rest = list.filter((w) => !w.pinned);

    return (
        <div className="flex h-full flex-col" style={{ paddingTop: SAFE_TOP }}>
            <div className="px-4 pb-2 pt-1">
                <label className="flex h-[40px] items-center gap-2 rounded-[12px] px-3" style={{ background: "rgba(31,30,27,0.06)" }}>
                    <Search size={17} color={C.soft} strokeWidth={2} />
                    <input
                        value={query}
                        onChange={(e) => setQuery(e.target.value)}
                        placeholder="Search workspaces and chats"
                        className="min-w-0 flex-1 bg-transparent text-[16px] outline-none placeholder:text-[#9a958c]"
                        data-shot="drawer-search"
                    />
                    {query && (
                        <button onClick={() => setQuery("")} aria-label="Clear">
                            <X size={16} color={C.soft} />
                        </button>
                    )}
                </label>
            </div>

            <div className="flex-1 overflow-y-auto overscroll-contain pb-4" style={{ scrollbarWidth: "none" }}>
                <div className="flex flex-col px-2 pb-2">
                    <DrawerAction icon={<LayoutDashboard size={19} strokeWidth={1.8} />} label="Dashboard" active={page === "dashboard"} onClick={onDashboard} shot="drawer-dashboard" badge={phone.needsYou.length || undefined} />
                    <DrawerAction icon={<SquarePen size={19} strokeWidth={1.8} />} label="New workspace" onClick={onNew} shot="drawer-new" />
                </div>

                {pinned.length > 0 && <Section title="Pinned" />}
                {pinned.map((w) => (
                    <WorkspaceItem key={w.id} workspace={w} currentChat={currentChat} page={page} onChat={onChat} onMenu={onMenu} />
                ))}
                {groups.map((g) => {
                    const items = rest.filter((w) => w.group === g.id);
                    if (!items.length) return null;
                    return (
                        <div key={g.id}>
                            <Section title={g.label} />
                            {items.map((w) => (
                                <WorkspaceItem key={w.id} workspace={w} currentChat={currentChat} page={page} onChat={onChat} onMenu={onMenu} />
                            ))}
                        </div>
                    );
                })}
                {list.length === 0 && <div className="px-5 py-8 text-center text-[14px]" style={{ color: C.soft }}>Nothing matches “{query}”.</div>}

                {phone.archived.length > 0 && (
                    <div ref={archivedRef} className="mt-3 px-2">
                        <button onClick={() => setShowArchived((v) => !v)} className="flex h-[44px] w-full items-center gap-3 rounded-[12px] px-3 text-left" data-shot="drawer-archived">
                            <Archive size={18} color={C.soft} strokeWidth={1.8} />
                            <span className="flex-1 text-[15px]" style={{ color: C.soft }}>
                                Archived
                            </span>
                            <span className="text-[14px] tabular-nums" style={{ color: C.faint }}>
                                {phone.archived.length}
                            </span>
                            <motion.span animate={{ rotate: showArchived ? 90 : 0 }}>
                                <ChevronRight size={16} color={C.faint} />
                            </motion.span>
                        </button>
                        <AnimatePresence initial={false}>
                            {showArchived && (
                                <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} className="overflow-hidden">
                                    {phone.archived.map((w) => (
                                        <div key={w.id} className="flex items-center gap-3 py-2 pl-3 pr-1">
                                            <ProjectBadge project={w.project} size={26} muted />
                                            <div className="min-w-0 flex-1">
                                                <div className="truncate text-[15px]" style={{ color: C.body }}>
                                                    {w.name}
                                                </div>
                                                <div className="truncate text-[12.5px]" style={{ color: C.faint }}>
                                                    {w.pr ? `PR #${w.pr} · ` : ""}
                                                    {w.age} ago
                                                </div>
                                            </div>
                                            <button
                                                onClick={() => phone.unarchive(w.id)}
                                                className="flex h-[32px] items-center gap-1.5 rounded-full px-3 text-[13px] font-medium"
                                                style={{ background: C.card, color: C.ink, boxShadow: `0 0 0 1px ${C.line}` }}
                                                data-shot={`restore-${w.id}`}
                                            >
                                                <ArchiveRestore size={14} />
                                                Restore
                                            </button>
                                        </div>
                                    ))}
                                </motion.div>
                            )}
                        </AnimatePresence>
                    </div>
                )}
            </div>

            <button onClick={onDashboard} className="mx-3 flex items-center gap-3 border-t px-2 py-3 text-left" style={{ borderColor: C.line, marginBottom: SAFE_BOTTOM - 8 }}>
                <span className="flex h-[34px] w-[34px] items-center justify-center rounded-full text-[14px] font-semibold text-white" style={{ background: C.accent }}>
                    M
                </span>
                <span className="min-w-0 flex-1">
                    <span className="block text-[15px] font-medium">Marc</span>
                    <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                        {account.name} · {account.plan}
                    </span>
                </span>
                <UsageRing value={account.fiveHour} />
            </button>
        </div>
    );
}

function DrawerAction({ icon, label, active, onClick, shot, badge }: { icon: React.ReactNode; label: string; active?: boolean; onClick: () => void; shot: string; badge?: number }) {
    return (
        <button onClick={onClick} className="flex h-[44px] items-center gap-3 rounded-[12px] px-3 text-left transition-colors active:bg-black/5" style={{ background: active ? "rgba(31,30,27,0.07)" : undefined }} data-shot={shot}>
            <span style={{ color: C.ink }}>{icon}</span>
            <span className="flex-1 text-[16px] font-medium">{label}</span>
            {badge ? (
                <span className="flex h-[20px] min-w-[20px] items-center justify-center rounded-full px-1.5 text-[12px] font-semibold text-white" style={{ background: dot["needs-you"] }}>
                    {badge}
                </span>
            ) : null}
        </button>
    );
}

function Section({ title }: { title: string }) {
    return (
        <div className="px-5 pb-1 pt-4 text-[13px] font-medium" style={{ color: C.soft }}>
            {title}
        </div>
    );
}

function WorkspaceItem({ workspace: w, currentChat, page, onChat, onMenu }: { workspace: Workspace; currentChat: string; page: string; onChat: (id: string) => void; onMenu: (id: string) => void }) {
    const phone = usePhone();
    const holds = w.chats.some((c) => c.id === currentChat) && page === "chat";
    const [open, setOpen] = useState(holds && w.chats.length > 1);
    const press = useRef<ReturnType<typeof setTimeout> | null>(null);
    const held = useRef(false);
    const first = w.chats.find((c) => c.state === w.state) ?? w.chats[0];

    const down = useRef({ x: 0, y: 0 });
    const startPress = (e: React.PointerEvent) => {
        down.current = { x: e.clientX, y: e.clientY };
        held.current = false;
        press.current = setTimeout(() => {
            held.current = true;
            onMenu(w.id);
        }, 480);
    };
    const endPress = () => press.current && clearTimeout(press.current);

    return (
        <div className="px-2">
            <SwipeRow
                radius={12}
                leading={[{ id: "pin", label: w.pinned ? "Unpin" : "Pin", icon: w.pinned ? <PinOff size={18} /> : <Pin size={18} />, color: "#D49A1A", onAction: () => phone.togglePin(w.id) }]}
                trailing={[
                    { id: "archive", label: "Archive", icon: <Archive size={18} />, color: C.accent, onAction: () => phone.archive(w.id) },
                    { id: "more", label: "More", icon: <Ellipsis size={18} />, color: "#8C877E", onAction: () => onMenu(w.id) },
                ]}
            >
                <div
                    className="flex items-center gap-3 rounded-[12px] py-[9px] pl-3 pr-1"
                    style={{ background: holds ? "rgba(31,30,27,0.07)" : C.drawer }}
                    onPointerDown={startPress}
                    onPointerUp={endPress}
                    onPointerLeave={endPress}
                    onPointerMove={(e) => Math.abs(e.movementX) + Math.abs(e.movementY) > 3 && endPress()}
                    onContextMenu={(e) => {
                        e.preventDefault();
                        onMenu(w.id);
                    }}
                    onClick={(e) => !held.current && Math.hypot(e.clientX - down.current.x, e.clientY - down.current.y) < 8 && onChat(first.id)}
                    data-shot={`ws-${w.id}`}
                >
                    <ProjectBadge project={w.project} size={30} state={w.state} />
                    <div className="min-w-0 flex-1">
                        <div className="flex items-baseline gap-2">
                            <span className={`truncate text-[15.5px] ${w.state === "unread" || w.state === "needs-you" ? "font-semibold" : "font-medium"}`}>{w.name}</span>
                            <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: C.faint }}>
                                {w.age}
                            </span>
                        </div>
                        <div className="truncate text-[13px]" style={{ color: w.state === "needs-you" ? dot["needs-you"] : w.state === "failed" ? dot.failed : C.soft }}>
                            {w.state === "working" ? <Shimmer text={w.detail} /> : w.detail}
                        </div>
                    </div>
                    {w.chats.length > 1 ? (
                        <button
                            onClick={(e) => {
                                e.stopPropagation();
                                setOpen((v) => !v);
                            }}
                            className="flex h-[36px] w-[30px] items-center justify-center"
                            aria-label={open ? "Hide chats" : "Show chats"}
                            data-shot={`expand-${w.id}`}
                        >
                            <motion.span animate={{ rotate: open ? 90 : 0 }} transition={spring}>
                                <ChevronRight size={16} color={C.faint} />
                            </motion.span>
                        </button>
                    ) : (
                        <span className="w-[30px]" />
                    )}
                </div>
            </SwipeRow>
            <AnimatePresence initial={false}>
                {open && (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.22 }} className="overflow-hidden">
                        <div className="relative ml-[26px] flex flex-col border-l py-1 pl-2" style={{ borderColor: C.lineStrong }}>
                            {w.chats.map((c) => {
                                const on = c.id === currentChat && page === "chat";
                                return (
                                    <button
                                        key={c.id}
                                        onClick={() => onChat(c.id)}
                                        className="flex h-[38px] items-center gap-2.5 rounded-[10px] px-2.5 text-left"
                                        style={{ background: on ? "rgba(31,30,27,0.07)" : undefined }}
                                        data-shot={`chat-${c.id}`}
                                    >
                                        <StateDot state={c.state} size={7} />
                                        <span className={`flex-1 truncate text-[14.5px] ${on ? "font-medium" : ""}`} style={{ color: on ? C.ink : C.body }}>
                                            {c.title}
                                        </span>
                                        <span className="text-[12px]" style={{ color: C.faint }}>
                                            {c.age}
                                        </span>
                                    </button>
                                );
                            })}
                        </div>
                    </motion.div>
                )}
            </AnimatePresence>
        </div>
    );
}

function ContextMenu({ workspaceId, onClose, onTerminal }: { workspaceId: string; onClose: () => void; onTerminal: () => void }) {
    const phone = usePhone();
    const w = phone.workspace(workspaceId);
    if (!w) return null;
    const hasUnread = w.chats.some((c) => c.state === "unread");
    const items = [
        { id: "pin", label: w.pinned ? "Unpin" : "Pin", icon: w.pinned ? <PinOff size={18} /> : <Pin size={18} />, run: () => phone.togglePin(w.id) },
        { id: "read", label: "Mark as read", icon: <MailOpen size={18} />, run: () => phone.markRead(w.id), off: !hasUnread },
        { id: "terminal", label: "Open terminal", icon: <SquareTerminal size={18} />, run: onTerminal },
        { id: "archive", label: "Archive", icon: <Archive size={18} />, run: () => phone.archive(w.id), danger: true },
    ];
    return (
        <motion.div className="absolute inset-0 z-[80] flex flex-col justify-center px-5" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose}>
            <div className="absolute inset-0" style={{ background: "rgba(241,238,230,0.55)", backdropFilter: "blur(18px) saturate(1.2)", WebkitBackdropFilter: "blur(18px)" }} />
            <motion.div className="relative" initial={{ scale: 0.94, y: 8 }} animate={{ scale: 1, y: 0 }} exit={{ scale: 0.96, opacity: 0 }} transition={spring} onClick={(e) => e.stopPropagation()}>
                <div className="rounded-[18px] p-4" style={{ background: C.card, boxShadow: "0 18px 50px rgba(31,30,27,0.18)" }}>
                    <div className="flex items-center gap-3">
                        <ProjectBadge project={w.project} size={38} state={w.state} />
                        <div className="min-w-0 flex-1">
                            <div className="truncate text-[17px] font-semibold">{w.name}</div>
                            <div className="flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft, fontFamily: mono }}>
                                <GitBranch size={12} />
                                <span className="truncate">{w.branch}</span>
                            </div>
                        </div>
                    </div>
                    <div className="mt-3 text-[14px] leading-[1.45]" style={{ color: C.body }}>
                        {w.detail}
                    </div>
                    <div className="mt-3 flex items-center gap-3 text-[12.5px]" style={{ color: C.soft }}>
                        <MachineName id={w.machine} />
                        <span>
                            <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span>
                        </span>
                        <span>
                            {w.chats.length} chat{w.chats.length > 1 ? "s" : ""}
                        </span>
                        {w.pr && (
                            <span className="flex items-center gap-1">
                                <GitPullRequest size={12} />#{w.pr}
                            </span>
                        )}
                    </div>
                </div>
                <div className="mt-2.5 w-[250px] overflow-hidden rounded-[14px]" style={{ background: "rgba(255,255,255,0.92)", boxShadow: "0 18px 50px rgba(31,30,27,0.18)" }}>
                    {items.map((item, i) => (
                        <button
                            key={item.id}
                            disabled={item.off}
                            onClick={() => {
                                item.run();
                                if (item.id !== "terminal") onClose();
                            }}
                            className="flex h-[46px] w-full items-center justify-between px-4 text-[16.5px] disabled:opacity-35"
                            style={{ color: item.danger ? C.del : C.ink, borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}
                            data-shot={`menu-${item.id}`}
                        >
                            {item.label}
                            {item.icon}
                        </button>
                    ))}
                </div>
            </motion.div>
        </motion.div>
    );
}

function UndoToast() {
    const phone = usePhone();
    return (
        <AnimatePresence>
            {phone.lastArchived && (
                <motion.div
                    key={phone.lastArchived.id}
                    className="absolute inset-x-4 z-[90] flex h-[50px] items-center gap-3 rounded-[16px] pl-4 pr-2 text-white"
                    style={{ bottom: SAFE_BOTTOM + 10, background: "#2A2925", boxShadow: "0 12px 30px rgba(0,0,0,0.25)" }}
                    initial={{ y: 80, opacity: 0 }}
                    animate={{ y: 0, opacity: 1 }}
                    exit={{ y: 80, opacity: 0 }}
                    transition={spring}
                >
                    <Archive size={17} className="shrink-0 opacity-70" />
                    <span className="min-w-0 flex-1 truncate text-[14.5px]">
                        Archived <span className="opacity-70">{phone.lastArchived.name}</span>
                    </span>
                    <button onClick={phone.undoArchive} className="h-[36px] rounded-[10px] px-3 text-[15px] font-semibold" style={{ color: "#F0A58A" }} data-shot="undo">
                        Undo
                    </button>
                </motion.div>
            )}
        </AnimatePresence>
    );
}

// The chat -----------------------------------------------------------------------------------------------------------

function ChatView({ chatId, onMenu, onSheet, onNewChat }: { chatId: string; onMenu: () => void; onSheet: (s: Sheet) => void; onNewChat: () => void }) {
    const phone = usePhone();
    const found = phone.chatOf(chatId);
    const blocks = phone.blocks(chatId);
    const scroller = useRef<HTMLDivElement>(null);
    const waiting = [...blocks].reverse().find((b): b is Extract<Block, { kind: "approval" }> => b.kind === "approval" && b.approval.status === "waiting");

    useEffect(() => {
        const el = scroller.current;
        if (el) el.scrollTo({ top: el.scrollHeight, behavior: blocks.length > 3 ? "smooth" : "auto" });
    }, [blocks.length, chatId, waiting?.id]);

    if (!found) return null;
    const { workspace: w, chat } = found;
    return (
        <div className="relative flex h-full flex-col">
            <header className="relative z-10 flex items-end px-2 pb-1.5" style={{ paddingTop: SAFE_TOP - 4, background: C.bg }}>
                <span className="pointer-events-none absolute inset-x-0 top-full h-5" style={{ background: `linear-gradient(${C.bg}, rgba(250,249,245,0))` }} />
                <IconButton onClick={onMenu} label="Open the drawer" shot="menu">
                    <Menu size={22} strokeWidth={1.9} />
                </IconButton>
                <button onClick={() => onSheet("chats")} className="flex min-w-0 flex-1 flex-col items-center px-1" data-shot="title">
                    <span className="max-w-full truncate text-[16px] font-semibold">{w.name}</span>
                    <span className="flex max-w-full items-center gap-1 text-[12.5px]" style={{ color: C.soft }}>
                        <StateDot state={chat.state} size={6} />
                        <span className="truncate">{chat.title}</span>
                        {w.chats.length > 1 && <span style={{ color: C.faint }}>· {w.chats.length} chats</span>}
                        <ChevronDown size={13} strokeWidth={2.2} />
                    </span>
                </button>
                <IconButton onClick={onNewChat} label="New chat" shot="compose">
                    <SquarePen size={21} strokeWidth={1.9} />
                </IconButton>
            </header>

            <div ref={scroller} className="flex-1 overflow-y-auto px-5 pb-6 pt-2" style={{ scrollbarWidth: "none" }} data-shot="scroller">
                {blocks.length === 0 ? (
                    <NewChatHello workspace={w} />
                ) : (
                    <div className="flex flex-col gap-4">
                        {blocks.map((b) => (
                            <BlockView key={b.id} block={b} onChanges={() => onSheet("changes")} />
                        ))}
                    </div>
                )}
            </div>

            <div className="relative z-10 px-3" style={{ paddingBottom: SAFE_BOTTOM - 6 }}>
                <AnimatePresence>{waiting && <DockedApproval key={waiting.approval.id} chatId={chatId} approval={waiting.approval} />}</AnimatePresence>
                <Composer chatId={chatId} model={chat.model} effort={chat.effort} working={chat.state === "working"} onPlus={() => onSheet("plus")} onModel={() => onSheet("model")} />
            </div>
        </div>
    );
}

function NewChatHello({ workspace: w }: { workspace: Workspace }) {
    const phone = usePhone();
    const found = phone.chatOf(w.chats[0].id);
    const ideas = ["Review the changes on this branch", "Run the tests and fix what fails", "Write the PR description"];
    return (
        <div className="flex h-full flex-col items-center justify-center pb-10 text-center">
            <ProjectBadge project={w.project} size={44} />
            <div className="mt-4 text-[26px] leading-[1.2]" style={{ fontFamily: serif }}>
                What next for
                <br />
                {w.name}?
            </div>
            <div className="mt-2 flex items-center gap-1.5 text-[13px]" style={{ color: C.soft, fontFamily: mono }}>
                <GitBranch size={12} /> {w.branch}
            </div>
            <div className="mt-7 flex w-full flex-col gap-2">
                {ideas.map((idea) => (
                    <button
                        key={idea}
                        onClick={() => found && phone.send(found.chat.id, idea)}
                        className="rounded-[14px] px-4 py-3 text-left text-[15px]"
                        style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.body }}
                    >
                        {idea}
                    </button>
                ))}
            </div>
        </div>
    );
}

function BlockView({ block: b, onChanges }: { block: Block; onChanges: () => void }) {
    const prose = "text-[16.5px] leading-[1.6]";
    const richCode = "rounded-[6px] px-[5px] py-[1px] text-[14px]";
    const rich = (text: string) => <Rich text={text} code={richCode} bold="font-semibold" file="underline decoration-[1.5px] underline-offset-[3px]" />;
    switch (b.kind) {
        case "user":
            return (
                <div className="flex justify-end pl-12">
                    <div className="rounded-[20px] rounded-br-[6px] px-4 py-2.5 text-[16px] leading-[1.5]" style={{ background: "#ECE7DD", color: C.ink }}>
                        {b.text}
                    </div>
                </div>
            );
        case "agent":
            return (
                <div className={`${prose} [&_code]:bg-[#EEEAE1]`} style={{ color: C.body, fontFamily: "var(--font-system)" }}>
                    <style>{`.p2-file{color:${C.accent};font-family:${mono};font-size:14px}`}</style>
                    <Rich text={b.text} code={`${richCode} bg-[#EEEAE1]`} bold="font-semibold text-[#1F1E1B]" file="p2-file underline decoration-[#E3B9A6] decoration-[1.5px] underline-offset-[3px]" />
                </div>
            );
        case "list":
            return (
                <ul className={`${prose} flex flex-col gap-2`} style={{ color: C.body }}>
                    {b.items.map((item) => (
                        <li key={item} className="flex gap-3">
                            <span className="mt-[11px] h-[5px] w-[5px] shrink-0 rounded-full" style={{ background: C.faint }} />
                            <span className="[&_code]:bg-[#EEEAE1]">
                                <Rich text={item} code={`${richCode} bg-[#EEEAE1]`} bold="font-semibold" file="p2-file underline decoration-[#E3B9A6] decoration-[1.5px] underline-offset-[3px]" />
                            </span>
                        </li>
                    ))}
                </ul>
            );
        case "tools":
            return <ToolsLine block={b} />;
        case "changes":
            return <ChangesCard files={b.files} onOpen={onChanges} />;
        case "turn":
            return <TurnMeta model={b.model} time={b.time} took={b.took} />;
        case "approval":
            return b.approval.status === "waiting" ? (
                <div className="flex items-center gap-2 text-[13.5px]" style={{ color: dot["needs-you"] }}>
                    <span className="relative flex h-2 w-2">
                        <span className="absolute inset-0 animate-ping rounded-full" style={{ background: dot["needs-you"], opacity: 0.5 }} />
                        <span className="relative h-2 w-2 rounded-full" style={{ background: dot["needs-you"] }} />
                    </span>
                    Waiting for your answer below
                </div>
            ) : (
                <div className="flex items-center gap-2.5 rounded-[12px] px-3 py-2.5 text-[13.5px]" style={{ background: C.sunk, color: C.soft }}>
                    {b.approval.status === "allowed" ? <Check size={15} color={C.add} strokeWidth={2.4} /> : <X size={15} color={C.del} strokeWidth={2.4} />}
                    <span>{b.approval.status === "allowed" ? "You allowed" : "You denied"}</span>
                    <code className="truncate text-[12.5px]" style={{ fontFamily: mono, color: C.body }}>
                        {b.approval.command}
                    </code>
                </div>
            );
        case "thinking":
            return (
                <div className="flex items-center gap-2.5 text-[15px]">
                    <Spark />
                    <Shimmer text={`${b.text}…`} />
                </div>
            );
    }
    return rich("");
}

/** Claude's mark while it works: a small star that turns. */
function Spark() {
    return (
        <motion.svg width="18" height="18" viewBox="0 0 24 24" animate={{ rotate: 360 }} transition={{ repeat: Infinity, duration: 3.2, ease: "linear" }}>
            {[0, 45, 90, 135].map((r) => (
                <rect key={r} x="11" y="2" width="2" height="20" rx="1" fill={C.accent} transform={`rotate(${r} 12 12)`} />
            ))}
        </motion.svg>
    );
}

function Shimmer({ text }: { text: string }) {
    return (
        <span
            className="bg-clip-text text-transparent"
            style={{
                backgroundImage: `linear-gradient(90deg, ${C.soft} 0%, ${C.soft} 40%, ${C.ink} 50%, ${C.soft} 60%, ${C.soft} 100%)`,
                backgroundSize: "250% 100%",
                animation: "p2-shimmer 1.8s linear infinite",
                WebkitBackgroundClip: "text",
            }}
        >
            <style>{`@keyframes p2-shimmer{from{background-position:100% 0}to{background-position:-150% 0}}`}</style>
            {text}
        </span>
    );
}

const toolIcon: Record<ToolKind, React.ComponentType<{ size?: number; color?: string; strokeWidth?: number }>> = {
    read: FileText,
    edit: Pencil,
    bash: SquareTerminal,
    search: Search,
    web: Globe,
    agent: Bot,
};

function ToolsLine({ block }: { block: Extract<Block, { kind: "tools" }> }) {
    const [open, setOpen] = useState(false);
    return (
        <div>
            <button onClick={() => setOpen((v) => !v)} className="flex min-h-[32px] items-center gap-2 text-left text-[14.5px]" style={{ color: C.soft }} data-shot="tools">
                <span>{block.summary}</span>
                <span style={{ color: C.faint }}>· {block.took}</span>
                <motion.span animate={{ rotate: open ? 90 : 0 }} transition={spring}>
                    <ChevronRight size={15} />
                </motion.span>
            </button>
            <AnimatePresence initial={false}>
                {open && (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.24 }} className="overflow-hidden">
                        <div className="relative mt-1.5 flex flex-col gap-3 pb-1 pl-1">
                            <div className="absolute bottom-3 left-[14px] top-3 w-px" style={{ background: C.lineStrong }} />
                            {block.steps.map((s) => {
                                const Icon = toolIcon[s.kind];
                                return (
                                    <div key={s.id} className="relative flex gap-3">
                                        <span className="z-[1] flex h-[28px] w-[28px] shrink-0 items-center justify-center rounded-full" style={{ background: C.bg, boxShadow: `0 0 0 1px ${C.lineStrong}` }}>
                                            <Icon size={14} color={C.soft} strokeWidth={2} />
                                        </span>
                                        <div className="min-w-0 flex-1 pt-[4px]">
                                            <div className="flex items-baseline gap-1.5 text-[14px]">
                                                <span style={{ color: C.soft }}>{s.title}</span>
                                                <span className="truncate" style={{ fontFamily: mono, fontSize: 13, color: C.ink }}>
                                                    {s.target}
                                                </span>
                                                {s.added !== undefined && (
                                                    <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ fontFamily: mono }}>
                                                        <span style={{ color: C.add }}>+{s.added}</span> <span style={{ color: C.del }}>−{s.removed}</span>
                                                    </span>
                                                )}
                                            </div>
                                            {s.output && (
                                                <pre className="mt-1.5 overflow-x-auto rounded-[10px] px-3 py-2 text-[12px] leading-[1.6]" style={{ background: C.sunk, fontFamily: mono, color: C.body, scrollbarWidth: "none" }}>
                                                    {s.output.join("\n")}
                                                </pre>
                                            )}
                                        </div>
                                    </div>
                                );
                            })}
                        </div>
                    </motion.div>
                )}
            </AnimatePresence>
        </div>
    );
}

function ChangesCard({ files, onOpen }: { files: ChangedFile[]; onOpen: () => void }) {
    const added = files.reduce((n, f) => n + f.added, 0);
    const removed = files.reduce((n, f) => n + f.removed, 0);
    return (
        <button onClick={onOpen} className="overflow-hidden rounded-[16px] text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, 0 1px 2px rgba(31,30,27,0.04)` }} data-shot="changes">
            <div className="flex items-center gap-2.5 px-4 pb-2 pt-3">
                <FileDiff size={17} color={C.accent} />
                <span className="flex-1 text-[15px] font-medium">
                    {files.length} files changed
                </span>
                <span className="text-[13px] tabular-nums" style={{ fontFamily: mono }}>
                    <span style={{ color: C.add }}>+{added}</span> <span style={{ color: C.del }}>−{removed}</span>
                </span>
                <ChevronRight size={16} color={C.faint} />
            </div>
            {files.map((f) => {
                const name = f.path.split("/").pop();
                const dir = f.path.slice(0, f.path.length - (name?.length ?? 0));
                return (
                    <div key={f.path} className="flex items-center gap-2 border-t px-4 py-2 text-[13px]" style={{ borderColor: C.line, fontFamily: mono }}>
                        <span className="min-w-0 flex-1 truncate">
                            <span style={{ color: C.faint }}>{dir}</span>
                            <span style={{ color: C.ink }}>{name}</span>
                        </span>
                        {f.status === "added" && (
                            <span className="rounded-[5px] px-1.5 text-[10.5px] font-semibold uppercase tracking-wide" style={{ background: "#E3F1E8", color: C.add, fontFamily: "var(--font-system)" }}>
                                New
                            </span>
                        )}
                        <DiffBar added={f.added} removed={f.removed} />
                    </div>
                );
            })}
        </button>
    );
}

function DiffBar({ added, removed }: { added: number; removed: number }) {
    const total = Math.max(1, added + removed);
    const boxes = 5;
    const green = Math.round((added / total) * boxes);
    return (
        <span className="flex gap-[2px]">
            {Array.from({ length: boxes }, (_, i) => (
                <span key={i} className="h-[8px] w-[8px] rounded-[2px]" style={{ background: i < green ? C.add : i < Math.round(((added + removed) / total) * boxes) ? C.del : C.lineStrong, opacity: 0.85 }} />
            ))}
        </span>
    );
}

function TurnMeta({ model, time, took }: { model: string; time: string; took: string }) {
    const [copied, setCopied] = useState(false);
    return (
        <div className="-mt-1 flex items-center gap-1 text-[12.5px]" style={{ color: C.faint }}>
            <button
                onClick={() => {
                    setCopied(true);
                    setTimeout(() => setCopied(false), 1400);
                }}
                className="-ml-2 flex h-[32px] w-[32px] items-center justify-center rounded-full"
                aria-label="Copy"
            >
                {copied ? <Check size={15} color={C.add} /> : <Copy size={15} />}
            </button>
            <span>{model}</span>
            <span>·</span>
            <span>{time}</span>
            <span>·</span>
            <span>{took}</span>
        </div>
    );
}

function DockedApproval({ chatId, approval }: { chatId: string; approval: Approval }) {
    const phone = usePhone();
    return (
        <motion.div
            className="mb-2 overflow-hidden rounded-[22px] p-3.5"
            style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, 0 10px 30px rgba(31,30,27,0.10)` }}
            initial={{ y: 30, opacity: 0, scale: 0.98 }}
            animate={{ y: 0, opacity: 1, scale: 1 }}
            exit={{ y: 20, opacity: 0, height: 0, marginBottom: 0, paddingTop: 0, paddingBottom: 0 }}
            transition={spring}
            data-shot="approval"
            data-nopan
        >
            <div className="flex items-center gap-2.5">
                <span className="flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-[9px]" style={{ background: C.accentSoft }}>
                    <SquareTerminal size={17} color={C.accent} />
                </span>
                <div className="min-w-0 flex-1">
                    <div className="flex items-center gap-1.5 text-[15px] font-semibold">
                        Run on <MachineDot id={approval.machine} /> {machines[approval.machine].name}?
                    </div>
                    <div className="truncate text-[13px]" style={{ color: C.soft }}>
                        {approval.detail}
                    </div>
                </div>
            </div>
            <div className="mt-2.5 truncate rounded-[12px] px-3 py-2 text-[13.5px]" style={{ background: C.sunk, fontFamily: mono }}>
                <span style={{ color: C.faint }}>$ </span>
                {approval.command}
            </div>
            <div className="mt-2.5 flex gap-2">
                <button onClick={() => phone.answer(chatId, approval.id, false)} className="h-[42px] flex-1 rounded-[14px] text-[16px] font-medium" style={{ background: C.sunk, color: C.ink }} data-shot="deny">
                    Deny
                </button>
                <button onClick={() => phone.answer(chatId, approval.id, true)} className="h-[42px] flex-[1.6] rounded-[14px] text-[16px] font-semibold text-white" style={{ background: C.ink }} data-shot="allow">
                    Allow
                </button>
            </div>
        </motion.div>
    );
}

function Composer({ chatId, model, effort, working, onPlus, onModel }: { chatId: string; model: string; effort: string; working: boolean; onPlus: () => void; onModel: () => void }) {
    const phone = usePhone();
    const [text, setText] = useState("");
    const [attached, setAttached] = useState<string[]>([]);
    const ref = useRef<HTMLTextAreaElement>(null);

    useEffect(() => {
        const onAttach = (e: Event) => setAttached((list) => [...list, (e as CustomEvent<string>).detail === "photo" ? "IMG_2041.jpg" : (e as CustomEvent<string>).detail === "camera" ? "Photo.jpg" : "standings.csv"]);
        window.addEventListener("p2-attach", onAttach);
        return () => window.removeEventListener("p2-attach", onAttach);
    }, []);
    useEffect(() => {
        const el = ref.current;
        if (!el) return;
        el.style.height = "0px";
        el.style.height = `${Math.min(120, el.scrollHeight)}px`;
    }, [text]);

    const canSend = text.trim().length > 0 || attached.length > 0;
    const send = () => {
        if (!canSend) return;
        const extra = attached.length ? ` (${attached.join(", ")})` : "";
        phone.send(chatId, (text.trim() || "Look at this") + extra);
        setText("");
        setAttached([]);
    };

    return (
        <div className="rounded-[26px] px-3 pb-2.5 pt-3" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, 0 4px 18px rgba(31,30,27,0.07)` }} data-nopan>
            {attached.length > 0 && (
                <div className="mb-2 flex flex-wrap gap-1.5 px-1">
                    {attached.map((name, i) => (
                        <span key={name + i} className="flex h-[30px] items-center gap-1.5 rounded-[9px] pl-2 pr-1 text-[13px]" style={{ background: C.sunk, color: C.body }}>
                            {name.endsWith(".csv") ? <Folder size={14} /> : <ImageIcon size={14} />}
                            {name}
                            <button onClick={() => setAttached((list) => list.filter((_, j) => j !== i))} className="flex h-[22px] w-[22px] items-center justify-center" aria-label="Remove">
                                <X size={13} />
                            </button>
                        </span>
                    ))}
                </div>
            )}
            <textarea
                ref={ref}
                rows={1}
                value={text}
                onChange={(e) => setText(e.target.value)}
                onKeyDown={(e) => {
                    if (e.key === "Enter" && !e.shiftKey) {
                        e.preventDefault();
                        send();
                    }
                }}
                placeholder="Reply to the agent…"
                className="block w-full resize-none bg-transparent px-1.5 text-[17px] leading-[1.4] outline-none placeholder:text-[#A9A49B]"
                data-shot="input"
            />
            <div className="mt-2.5 flex items-center gap-2">
                <button onClick={onPlus} className="flex h-[34px] w-[34px] items-center justify-center rounded-full" style={{ boxShadow: `0 0 0 1px ${C.lineStrong}` }} aria-label="Add" data-shot="plus">
                    <Plus size={19} strokeWidth={2} />
                </button>
                <button onClick={onModel} className="flex h-[34px] items-center gap-1 rounded-full px-3 text-[14px]" style={{ color: C.body }} data-shot="model">
                    <span className="font-medium">{model}</span>
                    <span style={{ color: C.faint }}>· {effort}</span>
                    <ChevronDown size={14} color={C.soft} />
                </button>
                <span className="flex-1" />
                {working && !canSend ? (
                    <motion.button
                        initial={{ scale: 0.7 }}
                        animate={{ scale: 1 }}
                        onClick={() => phone.stop(chatId)}
                        className="flex h-[34px] w-[34px] items-center justify-center rounded-full"
                        style={{ background: C.ink }}
                        aria-label="Stop"
                        data-shot="stop"
                    >
                        <Square size={12} fill="#fff" color="#fff" />
                    </motion.button>
                ) : (
                    <motion.button
                        onClick={send}
                        animate={{ background: canSend ? C.accent : "#E6E2D9" }}
                        className="flex h-[34px] w-[34px] items-center justify-center rounded-full"
                        aria-label="Send"
                        data-shot="send"
                    >
                        <ArrowUp size={19} strokeWidth={2.4} color={canSend ? "#fff" : "#fff"} />
                    </motion.button>
                )}
            </div>
        </div>
    );
}

function EmptyChat({ onMenu, onNew }: { onMenu: () => void; onNew: () => void }) {
    return (
        <div className="flex h-full flex-col" style={{ paddingTop: SAFE_TOP - 4 }}>
            <div className="px-2">
                <IconButton onClick={onMenu} label="Open the drawer" shot="menu">
                    <Menu size={22} />
                </IconButton>
            </div>
            <div className="flex flex-1 flex-col items-center justify-center px-8 text-center">
                <div className="text-[26px]" style={{ fontFamily: serif }}>
                    This chat was archived
                </div>
                <button onClick={onNew} className="mt-5 h-[46px] rounded-[14px] px-5 text-[16px] font-semibold text-white" style={{ background: C.ink }}>
                    New workspace
                </button>
            </div>
        </div>
    );
}

// The Dashboard ------------------------------------------------------------------------------------------------------

function Dashboard({ onMenu, onChat }: { onMenu: () => void; onChat: (id: string) => void }) {
    const phone = usePhone();
    const working = phone.active.filter((w) => w.state === "working");
    const max = Math.max(...activity);
    const scroller = useRef<HTMLDivElement>(null);
    const { scrollY } = useScroll({ container: scroller });
    const titleOpacity = useTransform(scrollY, [50, 90], [0, 1]);
    return (
        <div className="flex h-full flex-col">
            <header className="relative z-10 flex items-center px-2 pb-1" style={{ paddingTop: SAFE_TOP - 4, background: C.bg }}>
                <IconButton onClick={onMenu} label="Open the drawer" shot="menu">
                    <Menu size={22} strokeWidth={1.9} />
                </IconButton>
                <motion.span className="flex-1 text-center text-[16px] font-semibold" style={{ opacity: titleOpacity }}>
                    Dashboard
                </motion.span>
                <span className="w-[44px]" />
                <span className="pointer-events-none absolute inset-x-0 top-full h-5" style={{ background: `linear-gradient(${C.bg}, rgba(250,249,245,0))` }} />
            </header>
            <div ref={scroller} className="flex-1 overflow-y-auto px-5 pb-12" style={{ scrollbarWidth: "none" }}>
                <div className="text-[13px] font-medium" style={{ color: C.soft }}>
                    Saturday 28 November
                </div>
                <h1 className="mt-1 text-[32px] leading-[1.15] tracking-[-0.01em]" style={{ fontFamily: serif }}>
                    Good afternoon, Marc
                </h1>
                <p className="mt-2 text-[15.5px] leading-[1.5]" style={{ color: C.body }}>
                    {working.length} agents are working, {phone.needsYou.length} {phone.needsYou.length === 1 ? "needs" : "need"} you, and {today.merged} pull requests merged today.
                </p>

                {phone.needsYou.length > 0 && (
                    <div className="mt-6 flex flex-col gap-2">
                        {phone.needsYou.map((w) => (
                            <button key={w.id} onClick={() => onChat((w.chats.find((c) => c.state === w.state) ?? w.chats[0]).id)} className="flex items-center gap-3 rounded-[16px] p-3.5 text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-shot={`dash-${w.id}`}>
                                <span className="flex h-[36px] w-[36px] items-center justify-center rounded-[11px]" style={{ background: w.state === "failed" ? "#F8E1DE" : C.accentSoft }}>
                                    {w.state === "failed" ? <CircleAlert size={18} color={dot.failed} /> : <SquareTerminal size={18} color={C.accent} />}
                                </span>
                                <span className="min-w-0 flex-1">
                                    <span className="block truncate text-[15.5px] font-semibold">{w.name}</span>
                                    <span className="block truncate text-[13.5px]" style={{ color: w.state === "failed" ? dot.failed : dot["needs-you"] }}>
                                        {w.detail}
                                    </span>
                                </span>
                                <ChevronRight size={17} color={C.faint} />
                            </button>
                        ))}
                    </div>
                )}

                <DashTitle>Usage</DashTitle>
                <Card>
                    {accounts.map((a, i) => (
                        <div key={a.name} className={i ? "mt-4 border-t pt-4" : ""} style={{ borderColor: C.line }}>
                            <div className="flex items-baseline justify-between">
                                <span className="text-[15px] font-medium">{a.name}</span>
                                <span className="text-[12.5px]" style={{ color: C.soft }}>
                                    {a.org} · {a.plan}
                                </span>
                            </div>
                            <Meter label="5-hour window" value={a.fiveHour} note={`Resets at ${a.fiveHourReset}`} />
                            <Meter label="This week" value={a.week} note={`Resets ${a.weekReset}`} />
                        </div>
                    ))}
                </Card>

                <DashTitle>Today</DashTitle>
                <div className="grid grid-cols-2 gap-2">
                    <Stat label="Spent" value={`$${today.cost.toFixed(2)}`} note={`${today.costChange}% from yesterday`} />
                    <Stat label="Lines" value={<><span style={{ color: C.add }}>+{today.linesAdded.toLocaleString("en-US")}</span></>} note={`−${today.linesRemoved} removed`} />
                    <Stat label="Agent time" value={`${Math.floor(today.agentMinutes / 60)}h ${today.agentMinutes % 60}m`} note={`${today.tokens} tokens`} />
                    <Stat label="Merged" value={String(today.merged)} note="pull requests" />
                </div>

                <DashTitle>Last 24 hours</DashTitle>
                <Card>
                    <div className="flex h-[84px] items-end gap-[3px]">
                        {activity.map((v, i) => (
                            <motion.div
                                key={i}
                                className="flex-1 rounded-[3px]"
                                initial={{ height: 0 }}
                                animate={{ height: `${Math.max(4, (v / max) * 100)}%` }}
                                transition={{ delay: i * 0.015, ...spring }}
                                style={{ background: i === activity.length - 1 ? C.accent : i > 16 ? "#E3B9A6" : "#E4DFD4" }}
                            />
                        ))}
                    </div>
                    <div className="mt-2 flex justify-between text-[11.5px]" style={{ color: C.faint }}>
                        <span>Yesterday 4 PM</span>
                        <span>Midnight</span>
                        <span>Now</span>
                    </div>
                </Card>

                <DashTitle>Machines</DashTitle>
                <Card>
                    {(Object.keys(machines) as MachineId[]).map((id, i) => {
                        const m = machines[id];
                        return (
                            <div key={id} className={`flex items-center gap-3 ${i ? "mt-3 border-t pt-3" : ""}`} style={{ borderColor: C.line }}>
                                <span className="flex h-[36px] w-[36px] items-center justify-center rounded-[10px]" style={{ background: C.sunk }}>
                                    <span className="h-[9px] w-[9px] rounded-full" style={{ background: m.color }} />
                                </span>
                                <span className="flex-1">
                                    <span className="block text-[15px] font-medium">{m.name}</span>
                                    <span className="block text-[12.5px]" style={{ color: C.soft }}>
                                        {m.online ? "Online" : "Offline"} · {m.agents} agents
                                    </span>
                                </span>
                                <span className="flex w-[92px] flex-col gap-1.5">
                                    <MiniBar label="CPU" value={m.cpu} />
                                    <MiniBar label="RAM" value={m.memory} />
                                </span>
                            </div>
                        );
                    })}
                </Card>

                <DashTitle>Recent</DashTitle>
                <div className="flex flex-col">
                    {feed.map((e) => {
                        const w = phone.workspace(e.workspace);
                        const color = e.kind === "needs" ? dot["needs-you"] : e.kind === "failed" ? dot.failed : e.kind === "started" ? dot.working : e.kind === "merged" ? "#8B5CF6" : C.add;
                        return (
                            <button key={e.id} onClick={() => w && onChat(w.chats[0].id)} className="flex items-start gap-3 py-2.5 text-left">
                                <span className="mt-[7px] h-[7px] w-[7px] shrink-0 rounded-full" style={{ background: color }} />
                                <span className="min-w-0 flex-1">
                                    <span className="block text-[15px]" style={{ color: C.ink }}>
                                        {e.title}
                                    </span>
                                    <span className="block truncate text-[13px]" style={{ color: C.soft }}>
                                        {w?.name}
                                    </span>
                                </span>
                                <span className="text-[12.5px]" style={{ color: C.faint }}>
                                    {e.at}
                                </span>
                            </button>
                        );
                    })}
                </div>
            </div>
        </div>
    );
}

function DashTitle({ children }: { children: React.ReactNode }) {
    return (
        <h2 className="mb-2.5 mt-8 text-[20px]" style={{ fontFamily: serif }}>
            {children}
        </h2>
    );
}
function Card({ children }: { children: React.ReactNode }) {
    return (
        <div className="rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
            {children}
        </div>
    );
}
function Stat({ label, value, note }: { label: string; value: React.ReactNode; note: string }) {
    return (
        <div className="rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
            <div className="text-[13px]" style={{ color: C.soft }}>
                {label}
            </div>
            <div className="mt-1 text-[26px] font-semibold tabular-nums tracking-[-0.02em]">{value}</div>
            <div className="text-[12.5px]" style={{ color: C.faint }}>
                {note}
            </div>
        </div>
    );
}
function Meter({ label, value, note }: { label: string; value: number; note: string }) {
    return (
        <div className="mt-3">
            <div className="flex justify-between text-[13px]">
                <span style={{ color: C.body }}>{label}</span>
                <span className="tabular-nums" style={{ color: C.soft }}>
                    {value}% · {note}
                </span>
            </div>
            <div className="mt-1.5 h-[6px] overflow-hidden rounded-full" style={{ background: C.sunk }}>
                <motion.div className="h-full rounded-full" initial={{ width: 0 }} animate={{ width: `${value}%` }} transition={spring} style={{ background: value > 80 ? C.del : C.accent }} />
            </div>
        </div>
    );
}
function MiniBar({ label, value }: { label: string; value: number }) {
    return (
        <span className="flex items-center gap-1.5 text-[10.5px]" style={{ color: C.faint }}>
            <span className="w-[24px]">{label}</span>
            <span className="h-[4px] flex-1 overflow-hidden rounded-full" style={{ background: C.sunk }}>
                <span className="block h-full rounded-full" style={{ width: `${value}%`, background: C.soft }} />
            </span>
        </span>
    );
}

// Sheets -------------------------------------------------------------------------------------------------------------

function SheetShell({ children, onClose, dark, tall }: { children: React.ReactNode; onClose: () => void; dark?: boolean; tall?: boolean }) {
    useEffect(() => {
        const onKey = (e: KeyboardEvent) => e.key === "Escape" && onClose();
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [onClose]);
    return (
        <div className="absolute inset-0 z-[70]">
            <motion.div className="absolute inset-0" style={{ background: "rgba(31,30,27,0.35)" }} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose} data-shot="sheet-scrim" />
            <motion.div
                className="absolute inset-x-0 bottom-0 flex flex-col overflow-hidden rounded-t-[30px]"
                style={{ background: dark ? "#141413" : C.bg, top: tall ? SAFE_TOP - 6 : undefined, maxHeight: `calc(100% - ${SAFE_TOP - 6}px)`, boxShadow: "0 -10px 40px rgba(0,0,0,0.12)" }}
                initial={{ y: "100%" }}
                animate={{ y: 0 }}
                exit={{ y: "100%" }}
                transition={{ type: "spring", stiffness: 380, damping: 38 }}
                drag="y"
                dragConstraints={{ top: 0, bottom: 0 }}
                dragElastic={{ top: 0, bottom: 0.7 }}
                dragListener
                onDragEnd={(_, info) => (info.offset.y > 110 || info.velocity.y > 600) && onClose()}
            >
                <div className="flex shrink-0 justify-center pb-1 pt-2">
                    <span className="h-[5px] w-[38px] rounded-full" style={{ background: dark ? "rgba(255,255,255,0.25)" : "rgba(31,30,27,0.18)" }} />
                </div>
                {children}
            </motion.div>
        </div>
    );
}

function SheetHead({ title, onClose, action, dark }: { title: React.ReactNode; onClose?: () => void; action?: React.ReactNode; dark?: boolean }) {
    return (
        <div className="flex h-[48px] shrink-0 items-center px-4">
            <div className="w-[70px]">
                {onClose && (
                    <button onClick={onClose} className="flex h-[32px] w-[32px] items-center justify-center rounded-full" style={{ background: dark ? "rgba(255,255,255,0.1)" : "rgba(31,30,27,0.07)" }} aria-label="Close" data-shot="sheet-close">
                        <X size={17} color={dark ? "#ddd" : C.soft} strokeWidth={2.2} />
                    </button>
                )}
            </div>
            <div className="flex-1 text-center text-[17px] font-semibold" style={{ color: dark ? "#f4f2ee" : C.ink }}>
                {title}
            </div>
            <div className="flex w-[70px] justify-end">{action}</div>
        </div>
    );
}

function ChatsSheet({ workspace: w, chatId, onPick, onNew, onTerminal }: { workspace: Workspace; chatId: string; onPick: (id: string) => void; onNew: () => void; onTerminal: () => void }) {
    return (
        <div className="flex flex-col px-4" style={{ paddingBottom: SAFE_BOTTOM }}>
            <div className="flex items-center gap-3 px-1 pb-4 pt-2">
                <ProjectBadge project={w.project} size={42} />
                <div className="min-w-0 flex-1">
                    <div className="truncate text-[19px] font-semibold">{w.name}</div>
                    <div className="mt-0.5 flex items-center gap-2 text-[12.5px]" style={{ color: C.soft }}>
                        <span className="flex min-w-0 items-center gap-1 truncate" style={{ fontFamily: mono }}>
                            <GitBranch size={12} />
                            {w.branch}
                        </span>
                    </div>
                </div>
            </div>
            <div className="mb-3 flex gap-2">
                <Chip icon={<SquareTerminal size={15} />} label="Terminal" onClick={onTerminal} />
                <Chip icon={<MachineDot id={w.machine} />} label={machines[w.machine].name} />
                <Chip icon={<span className="text-[12px] tabular-nums" style={{ fontFamily: mono }}><span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span></span>} label="" />
            </div>
            <div className="overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                {w.chats.map((c, i) => (
                    <button key={c.id} onClick={() => onPick(c.id)} className="flex w-full items-center gap-3 px-4 py-3 text-left" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }} data-shot={`pick-${c.id}`}>
                        <StateDot state={c.state} size={9} />
                        <span className="min-w-0 flex-1">
                            <span className="flex items-baseline gap-2">
                                <span className="truncate text-[16px] font-medium">{c.title}</span>
                                <span className="ml-auto shrink-0 text-[12.5px]" style={{ color: C.faint }}>
                                    {c.age}
                                </span>
                            </span>
                            <span className="block truncate text-[13.5px]" style={{ color: c.state === "needs-you" ? dot["needs-you"] : C.soft }}>
                                {c.preview || "Empty"}
                            </span>
                        </span>
                        <span className="w-[20px]">{c.id === chatId && <Check size={18} color={C.accent} strokeWidth={2.4} />}</span>
                    </button>
                ))}
            </div>
            <button onClick={onNew} className="mt-3 flex h-[50px] items-center justify-center gap-2 rounded-[16px] text-[16px] font-semibold text-white" style={{ background: C.ink }} data-shot="new-chat">
                <SquarePen size={18} />
                New chat in this workspace
            </button>
        </div>
    );
}

function Chip({ icon, label, onClick }: { icon: React.ReactNode; label: string; onClick?: () => void }) {
    return (
        <button onClick={onClick} disabled={!onClick} className="flex h-[34px] items-center gap-1.5 rounded-full px-3 text-[13.5px] disabled:cursor-default" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.body }}>
            {icon}
            {label}
        </button>
    );
}

function ModelSheet({ chatId, onDone }: { chatId: string; onDone: () => void }) {
    const phone = usePhone();
    const chat = phone.chatOf(chatId)?.chat;
    if (!chat) return null;
    return (
        <div className="flex flex-col px-4" style={{ paddingBottom: SAFE_BOTTOM }}>
            <SheetHead
                title="Model"
                action={
                    <button onClick={onDone} className="text-[16px] font-semibold" style={{ color: C.accent }} data-shot="model-done">
                        Done
                    </button>
                }
            />
            <div className="mt-1 overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                {models.map((m, i) => (
                    <button key={m.id} onClick={() => phone.setChoice(chatId, { model: m.name })} className="flex w-full items-center gap-3 px-4 py-3 text-left" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }} data-shot={`model-${m.id}`}>
                        <span className="flex-1">
                            <span className="block text-[16px] font-medium">{m.name}</span>
                            <span className="block text-[13px]" style={{ color: C.soft }}>
                                {m.note}
                            </span>
                        </span>
                        {chat.model === m.name && <Check size={19} color={C.accent} strokeWidth={2.4} />}
                    </button>
                ))}
            </div>
            <div className="mb-2 mt-5 px-1 text-[13px] font-medium" style={{ color: C.soft }}>
                Effort
            </div>
            <div className="relative flex rounded-[12px] p-[3px]" style={{ background: "rgba(31,30,27,0.07)" }}>
                {efforts.map((e) => (
                    <button key={e} onClick={() => phone.setChoice(chatId, { effort: e })} className="relative z-[1] h-[36px] flex-1 text-[13px] font-medium" data-shot={`effort-${e}`}>
                        {chat.effort === e && <motion.span layoutId="p2-effort" className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.card, boxShadow: "0 1px 4px rgba(31,30,27,0.12)" }} transition={spring} />}
                        {e}
                    </button>
                ))}
            </div>
            <p className="mt-2.5 px-1 text-[12.5px] leading-[1.45]" style={{ color: C.faint }}>
                More effort thinks longer before it answers. It costs more of the 5-hour window.
            </p>
        </div>
    );
}

function PlusSheet({ onPick }: { onPick: (what: "photo" | "camera" | "files" | "terminal" | "changes") => void }) {
    const tiles = [
        { id: "camera" as const, label: "Camera", icon: <Camera size={22} /> },
        { id: "photo" as const, label: "Photos", icon: <ImageIcon size={22} /> },
        { id: "files" as const, label: "Files", icon: <Folder size={22} /> },
    ];
    return (
        <div className="flex flex-col px-4" style={{ paddingBottom: SAFE_BOTTOM }}>
            <div className="grid grid-cols-3 gap-2 pt-3">
                {tiles.map((t) => (
                    <button key={t.id} onClick={() => onPick(t.id)} className="flex h-[86px] flex-col items-center justify-center gap-2 rounded-[18px] text-[14px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.ink }} data-shot={`plus-${t.id}`}>
                        {t.icon}
                        {t.label}
                    </button>
                ))}
            </div>
            <div className="mt-3 overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                <button onClick={() => onPick("terminal")} className="flex h-[54px] w-full items-center gap-3 px-4 text-left" data-shot="plus-terminal">
                    <SquareTerminal size={20} color={C.soft} />
                    <span className="flex-1 text-[16px]">Terminal</span>
                    <ChevronRight size={17} color={C.faint} />
                </button>
                <button onClick={() => onPick("changes")} className="flex h-[54px] w-full items-center gap-3 px-4 text-left" style={{ borderTop: `0.5px solid ${C.lineStrong}` }} data-shot="plus-changes">
                    <FileDiff size={20} color={C.soft} />
                    <span className="flex-1 text-[16px]">Changes</span>
                    <ChevronRight size={17} color={C.faint} />
                </button>
            </div>
        </div>
    );
}

function TerminalSheet({ machine, onClose }: { machine: MachineId; onClose: () => void }) {
    const [tab, setTab] = useState(terminalTabs.find((t) => t.machine === machine)?.id ?? terminalTabs[0].id);
    const [typed, setTyped] = useState("");
    const [ctrl, setCtrl] = useState(false);
    const [lines, setLines] = useState(terminalLines);
    const body = useRef<HTMLDivElement>(null);
    useEffect(() => {
        body.current?.scrollTo({ top: body.current.scrollHeight });
    }, [lines]);
    const tone = { mute: "#8b8780", add: "#7fd19b", del: "#f08a7e", amber: "#f0c060", blue: "#8ab4ff" };
    const shown = tab === "tests" ? lines : [{ text: "~ $ ", tone: "mute" as const }];
    return (
        <div className="flex min-h-0 flex-1 flex-col" style={{ color: "#EDEAE4" }}>
            <SheetHead dark onClose={onClose} title="Terminal" />
            <div className="flex gap-1.5 px-4 pb-2">
                {terminalTabs.map((t) => (
                    <button key={t.id} onClick={() => setTab(t.id)} className="flex h-[32px] items-center gap-1.5 rounded-full px-3 text-[13.5px]" style={{ background: tab === t.id ? "rgba(255,255,255,0.12)" : "transparent", color: tab === t.id ? "#fff" : "#9a968f", fontFamily: mono }} data-shot={`term-${t.id}`}>
                        <span className="h-[6px] w-[6px] rounded-full" style={{ background: machines[t.machine].color }} />
                        {t.title}
                    </button>
                ))}
            </div>
            <div ref={body} className="flex-1 overflow-y-auto px-4 pb-3 text-[12.5px] leading-[1.6]" style={{ fontFamily: mono, scrollbarWidth: "none" }}>
                {shown.map((l, i) => (
                    <div key={i} className="min-h-[1.6em] whitespace-pre-wrap" style={{ color: l.tone ? tone[l.tone] : "#EDEAE4" }}>
                        {l.text}
                        {i === shown.length - 1 && (
                            <>
                                <span style={{ color: "#EDEAE4" }}>{typed}</span>
                                <span className="ml-[1px] inline-block h-[1.1em] w-[7px] translate-y-[2px] animate-pulse" style={{ background: "#EDEAE4" }} />
                            </>
                        )}
                    </div>
                ))}
            </div>
            <div className="flex gap-1.5 overflow-x-auto px-3 py-2" style={{ background: "#1E1D1B", scrollbarWidth: "none" }}>
                {terminalKeys.map((k) => (
                    <button
                        key={k}
                        onClick={() => (k === "ctrl" ? setCtrl((v) => !v) : k === "esc" ? setTyped("") : undefined)}
                        className="h-[38px] min-w-[44px] shrink-0 rounded-[9px] px-2.5 text-[14px]"
                        style={{ background: k === "ctrl" && ctrl ? "#EDEAE4" : "#343230", color: k === "ctrl" && ctrl ? "#141413" : "#EDEAE4", fontFamily: mono }}
                    >
                        {k}
                    </button>
                ))}
            </div>
            <div className="flex items-center gap-2 px-3 pt-2" style={{ background: "#1E1D1B", paddingBottom: SAFE_BOTTOM }}>
                <span style={{ fontFamily: mono, color: "#8b8780" }}>$</span>
                <input
                    value={typed}
                    onChange={(e) => setTyped(e.target.value)}
                    onKeyDown={(e) => {
                        if (e.key !== "Enter" || tab !== "tests") return;
                        if (ctrl && typed === "c") {
                            setTyped("");
                            setCtrl(false);
                            return;
                        }
                        const last = lines[lines.length - 1];
                        setLines([...lines.slice(0, -1), { text: last.text + typed, tone: last.tone }, { text: typed ? `zsh: ran ${typed.split(" ")[0]}` : "", tone: "mute" }, { text: last.text, tone: last.tone }]);
                        setTyped("");
                    }}
                    placeholder="Type a command"
                    className="h-[38px] flex-1 bg-transparent text-[15px] outline-none placeholder:text-[#6d6a64]"
                    style={{ fontFamily: mono }}
                    data-shot="term-input"
                />
            </div>
        </div>
    );
}

const fakeDiff: { n?: number; text: string; kind?: "add" | "del" | "hunk" }[] = [
    { text: "@@ -12,9 +12,23 @@ export function competitionRank", kind: "hunk" },
    { n: 12, text: "export function competitionRank(rows: Row[]) {" },
    { n: 13, text: "-  return rows.map((row, i) => ({ ...row, rank: i + 1 }));", kind: "del" },
    { n: 13, text: "+  const sorted = [...rows].sort(byScoreThenId);", kind: "add" },
    { n: 14, text: "+  return sorted.map((row) => {", kind: "add" },
    { n: 15, text: "+    const above = sorted.filter((r) => r.score > row.score);", kind: "add" },
    { n: 16, text: "+    const tiedWith = sorted.filter((r) => r.score === row.score).length - 1;", kind: "add" },
    { n: 17, text: "+    return { ...row, rank: above.length + 1, tiedWith };", kind: "add" },
    { n: 18, text: "+  });", kind: "add" },
    { n: 19, text: "}" },
];

function ChangesSheet({ chatId, onClose }: { chatId: string; onClose: () => void }) {
    const phone = usePhone();
    const files = useMemo(() => {
        const found = phone.blocks(chatId).find((b): b is Extract<Block, { kind: "changes" }> => b.kind === "changes");
        return found?.files ?? [];
    }, [phone, chatId]);
    const [open, setOpen] = useState<string | undefined>(files[0]?.path);
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <SheetHead title="Changes" onClose={onClose} />
            <div className="flex-1 overflow-y-auto px-4" style={{ paddingBottom: SAFE_BOTTOM, scrollbarWidth: "none" }}>
                {files.length === 0 && <div className="py-16 text-center text-[15px]" style={{ color: C.soft }}>No changes in this chat yet.</div>}
                {files.map((f) => (
                    <div key={f.path} className="mb-2 overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                        <button onClick={() => setOpen(open === f.path ? undefined : f.path)} className="flex w-full items-center gap-2 px-4 py-3 text-left">
                            <span className="min-w-0 flex-1 truncate text-[13.5px]" style={{ fontFamily: mono }}>
                                {f.path.split("/").pop()}
                            </span>
                            <span className="text-[12.5px]" style={{ fontFamily: mono }}>
                                <span style={{ color: C.add }}>+{f.added}</span> <span style={{ color: C.del }}>−{f.removed}</span>
                            </span>
                            <motion.span animate={{ rotate: open === f.path ? 90 : 0 }}>
                                <ChevronRight size={16} color={C.faint} />
                            </motion.span>
                        </button>
                        <AnimatePresence initial={false}>
                            {open === f.path && (
                                <motion.div initial={{ height: 0 }} animate={{ height: "auto" }} exit={{ height: 0 }} className="overflow-hidden">
                                    <div className="overflow-x-auto border-t py-1 text-[11.5px] leading-[1.7]" style={{ borderColor: C.line, fontFamily: mono, scrollbarWidth: "none" }}>
                                        {fakeDiff.map((l, i) => (
                                            <div key={i} className="flex whitespace-pre pr-4" style={{ background: l.kind === "add" ? "#E8F4EC" : l.kind === "del" ? "#FBE9E6" : l.kind === "hunk" ? C.sunk : undefined, color: l.kind === "hunk" ? C.soft : C.body }}>
                                                <span className="w-[34px] shrink-0 select-none pr-2 text-right" style={{ color: C.faint }}>
                                                    {l.n ?? ""}
                                                </span>
                                                {l.text}
                                            </div>
                                        ))}
                                    </div>
                                </motion.div>
                            )}
                        </AnimatePresence>
                    </div>
                ))}
            </div>
        </div>
    );
}

function NewWorkspaceSheet({ onClose, onMade }: { onClose: () => void; onMade: (w: Workspace) => void }) {
    const phone = usePhone();
    const [name, setName] = useState("");
    const [project, setProject] = useState(projects[0].id);
    const [machine, setMachine] = useState<MachineId>("home");
    const [prompt, setPrompt] = useState("");
    const ready = name.trim().length > 0;
    const slug = name.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <SheetHead
                title="New workspace"
                onClose={onClose}
                action={
                    <button
                        disabled={!ready}
                        onClick={() => onMade(phone.newWorkspace({ name: name.trim(), project, machine, prompt: prompt.trim() }))}
                        className="h-[32px] rounded-full px-3.5 text-[15px] font-semibold text-white disabled:opacity-35"
                        style={{ background: C.accent }}
                        data-shot="create"
                    >
                        Create
                    </button>
                }
            />
            <div className="flex-1 overflow-y-auto px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM, scrollbarWidth: "none" }}>
                <input
                    autoFocus
                    value={name}
                    onChange={(e) => setName(e.target.value)}
                    placeholder="What are you building?"
                    className="w-full bg-transparent px-1 text-[26px] outline-none placeholder:text-[#BDB8AE]"
                    style={{ fontFamily: serif }}
                    data-shot="new-name"
                />
                <div className="mt-1 flex h-[20px] items-center gap-1.5 px-1 text-[12.5px]" style={{ color: C.faint, fontFamily: mono }}>
                    <GitBranch size={12} />
                    bern/{slug || "branch-name"}
                </div>

                <FieldLabel>Project</FieldLabel>
                <div className="flex flex-wrap gap-2">
                    {projects.map((p) => (
                        <button
                            key={p.id}
                            onClick={() => setProject(p.id)}
                            className="flex h-[40px] items-center gap-2 rounded-[12px] pl-1.5 pr-3 text-[14.5px]"
                            style={{ background: C.card, boxShadow: `0 0 0 ${project === p.id ? 2 : 1}px ${project === p.id ? C.ink : C.line}` }}
                            data-shot={`project-${p.id}`}
                        >
                            <ProjectBadge project={p.id} size={28} />
                            {p.name}
                        </button>
                    ))}
                </div>

                <FieldLabel>Runs on</FieldLabel>
                <div className="relative flex rounded-[12px] p-[3px]" style={{ background: "rgba(31,30,27,0.07)" }}>
                    {(Object.keys(machines) as MachineId[]).map((id) => (
                        <button key={id} onClick={() => setMachine(id)} className="relative z-[1] flex h-[40px] flex-1 items-center justify-center gap-2 text-[14.5px] font-medium" data-shot={`machine-${id}`}>
                            {machine === id && <motion.span layoutId="p2-machine" className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.card, boxShadow: "0 1px 4px rgba(31,30,27,0.12)" }} transition={spring} />}
                            <MachineDot id={id} />
                            {machines[id].name}
                        </button>
                    ))}
                </div>

                <FieldLabel>First message</FieldLabel>
                <textarea
                    value={prompt}
                    onChange={(e) => setPrompt(e.target.value)}
                    rows={5}
                    placeholder="Tell the agent what to do. It starts as soon as the workspace is ready."
                    className="w-full resize-none rounded-[16px] p-3.5 text-[16px] leading-[1.45] outline-none placeholder:text-[#A9A49B]"
                    style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}
                    data-shot="new-prompt"
                />
                <div className="mt-2 flex items-center gap-1.5 px-1 text-[12.5px]" style={{ color: C.faint }}>
                    Opus 5.5 · High · {projectById[project].repo}
                </div>
            </div>
        </div>
    );
}

function FieldLabel({ children }: { children: React.ReactNode }) {
    return (
        <div className="mb-2 mt-6 px-1 text-[13px] font-medium" style={{ color: C.soft }}>
            {children}
        </div>
    );
}

// Small parts --------------------------------------------------------------------------------------------------------

function IconButton({ children, onClick, label, shot }: { children: React.ReactNode; onClick: () => void; label: string; shot: string }) {
    return (
        <button onClick={onClick} className="flex h-[44px] w-[44px] shrink-0 items-center justify-center rounded-full active:bg-black/5" aria-label={label} data-shot={shot} style={{ color: C.ink }}>
            {children}
        </button>
    );
}

function StateDot({ state, size }: { state: AgentState; size: number }) {
    return (
        <span className="relative inline-flex shrink-0" style={{ width: size, height: size }}>
            {state === "working" && <span className="absolute inset-0 animate-ping rounded-full" style={{ background: dot[state], opacity: 0.45 }} />}
            <span className="relative rounded-full" style={{ width: size, height: size, background: dot[state] }} />
        </span>
    );
}

function ProjectBadge({ project, size, state, muted }: { project: string; size: number; state?: AgentState; muted?: boolean }) {
    const p = projectById[project];
    return (
        <span className="relative block shrink-0" style={{ width: size, height: size }}>
            <span
                className="flex h-full w-full items-center justify-center font-semibold text-white"
                style={{ borderRadius: size * 0.3, background: muted ? "#C9C4BA" : p.color, fontSize: size * 0.46, boxShadow: "inset 0 -1px 0 rgba(0,0,0,0.12)" }}
            >
                {p.letter}
            </span>
            {state && state !== "idle" && (
                <span className="absolute -bottom-[3px] -right-[3px] flex rounded-full p-[2px]" style={{ background: C.drawer }}>
                    <StateDot state={state} size={Math.max(8, size * 0.3)} />
                </span>
            )}
        </span>
    );
}

function MachineDot({ id }: { id: MachineId }) {
    return <span className="h-[7px] w-[7px] shrink-0 rounded-full" style={{ background: machines[id].color }} />;
}

function MachineName({ id }: { id: MachineId }) {
    return (
        <span className="flex shrink-0 items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
            <MachineDot id={id} />
            {machines[id].name}
        </span>
    );
}

function UsageRing({ value }: { value: number }) {
    const r = 13;
    const c = 2 * Math.PI * r;
    return (
        <span className="relative flex h-[34px] w-[34px] items-center justify-center">
            <svg width="34" height="34" viewBox="0 0 34 34" className="-rotate-90">
                <circle cx="17" cy="17" r={r} fill="none" stroke="rgba(31,30,27,0.1)" strokeWidth="3" />
                <circle cx="17" cy="17" r={r} fill="none" stroke={C.accent} strokeWidth="3" strokeDasharray={c} strokeDashoffset={c * (1 - value / 100)} strokeLinecap="round" />
            </svg>
            <span className="absolute text-[9.5px] font-semibold tabular-nums" style={{ color: C.body }}>
                {value}%
            </span>
        </span>
    );
}
