"use client";

// D2 "Home": the Drawer design, opened on a Home page instead of the last chat. Home puts the usage first, then what
// needs you (answered in place), what is ready to ship (Create PR, Merge), the chats to continue, and the day; a big
// composer at the bottom starts a new workspace, and a Talk button beside it starts a voice idea. Everything else
// lives in the drawer: Needs you, Ideas, New workspace, the workspaces, the account (Settings) and the Macs.
// Colors are CSS variables on the root, so light and dark are one palette swap.

import { AnimatePresence, animate, motion, useMotionValue, useScroll, useTransform, type PanInfo } from "framer-motion";
import {
    Archive,
    ArchiveRestore,
    ArrowLeft,
    ArrowUp,
    AudioLines,
    Bell,
    Bot,
    Camera,
    Check,
    ChevronDown,
    ChevronLeft,
    ChevronRight,
    CircleAlert,
    CircleCheck,
    Copy,
    Ellipsis,
    ExternalLink,
    FileDiff,
    FileText,
    Folder,
    GitBranch,
    GitMerge,
    GitPullRequest,
    Globe,
    Hammer,
    Home,
    Image as ImageIcon,
    Laptop,
    Lightbulb,
    Link2,
    Loader2,
    MailOpen,
    Menu,
    Mic,
    MicOff,
    Monitor,
    Pencil,
    Pin,
    PinOff,
    Play,
    Plus,
    RotateCcw,
    Search,
    Share,
    Smartphone,
    Square,
    SquarePen,
    SquareTerminal,
    Trash2,
    Users,
    Wifi,
    X,
} from "lucide-react";
import { useEffect, useMemo, useRef, useState } from "react";
import {
    account,
    accounts,
    activity,
    agentsToPick,
    count,
    efforts,
    feed,
    groups,
    machines,
    models,
    musicSteps,
    network,
    projectById,
    projects,
    stageLabel,
    talks,
    terminalKeys,
    terminalLines,
    terminalTabs,
    today,
    voices,
    xPosts,
    type AgentState,
    type Approval,
    type Ask,
    type Block,
    type ChangedFile,
    type Idea,
    type MachineId,
    type Stage,
    type ToolKind,
    type Workspace,
    type XPost,
} from "../data";
import { Rich, SAFE_BOTTOM, SAFE_TOP, SwipeRow, useDark } from "../kit";
import { usePhone } from "../state";
import type { PhoneMeta } from "./index";

export const meta: PhoneMeta = {
    id: "d2",
    name: "Home",
    inspiredBy: "Claude's home screen, the Drawer design",
    idea: "The app opens on Home, not in a chat: your usage first, then what needs you, answered right there, what is ready to ship with its one button (Create PR, Merge), and the chats to pick up. A big composer at the bottom starts a workspace, and Talk beside it saves a voice idea. Everything else is in the drawer.",
    tryThis: [
        "Allow the command on Home without opening the chat",
        "Group image sizes: Create PR, wait for the checks, then Merge and archive",
        "Admin charts: tap Merge, squash it into main",
        "Open Ideas from the drawer: type an idea, open one, Build it",
        "Tap Talk, let it run, End: the idea is saved",
        "Tap your name at the bottom of the drawer for Settings, or the Macs beside it",
        "Switch light and dark: every screen has both",
    ],
    light: "#FAF9F5",
    dark: "#262624",
};

// Claude's warm paper and terracotta, and Claude's warm charcoal for the night. One name, two values.
const LIGHT = {
    bg: "#FAF9F5",
    drawer: "#F1EEE6",
    card: "#FFFFFF",
    sunk: "#F0EDE5",
    raised: "#FFFFFF",
    ink: "#1F1E1B",
    body: "#3D3A35",
    soft: "#74706A",
    faint: "#A9A49B",
    line: "rgba(31,30,27,0.08)",
    lineStrong: "rgba(31,30,27,0.14)",
    hover: "rgba(31,30,27,0.07)",
    fill: "rgba(31,30,27,0.06)",
    accent: "#C96442",
    accentSoft: "#F5E6DE",
    accentInk: "#A94E30",
    add: "#2F8F55",
    addSoft: "#E3F1E8",
    onAdd: "#FFFFFF",
    onAccent: "#FFFFFF",
    addLine: "#E8F4EC",
    del: "#C2453A",
    delSoft: "#F8E1DE",
    delLine: "#FBE9E6",
    bubble: "#ECE7DD",
    code: "#EEEAE1",
    fileLine: "#E3B9A6",
    primary: "#1F1E1B",
    onPrimary: "#FFFFFF",
    sendOff: "#E6E2D9",
    bar: "#E4DFD4",
    barHot: "#E3B9A6",
    muted: "#C9C4BA",
    toast: "#2A2925",
    toastInk: "#FFFFFF",
    toastAction: "#F0A58A",
    scrim: "rgba(31,30,27,0.35)",
    glass: "rgba(241,238,230,0.55)",
    menu: "rgba(255,255,255,0.94)",
    shadow: "rgba(31,30,27,0.10)",
    shadowStrong: "rgba(31,30,27,0.18)",
    needs: "#D9622B",
    failed: "#C9433A",
    working: "#D49A1A",
    unread: "#3A78DC",
    idle: "#C3BEB4",
    merged: "#8B5CF6",
    mergedSoft: "#EEE7FD",
    talk: "#EBDFCB",
};
const DARK: typeof LIGHT = {
    bg: "#262624",
    drawer: "#1F1E1D",
    card: "#30302E",
    sunk: "#1F1E1D",
    raised: "#3A3936",
    ink: "#F5F4EE",
    body: "#D9D6CE",
    soft: "#A6A39A",
    faint: "#75726B",
    line: "rgba(255,255,255,0.07)",
    lineStrong: "rgba(255,255,255,0.13)",
    hover: "rgba(255,255,255,0.07)",
    fill: "rgba(255,255,255,0.06)",
    accent: "#D97757",
    accentSoft: "rgba(217,119,87,0.16)",
    accentInk: "#EB9A7C",
    add: "#6CC58E",
    addSoft: "rgba(108,197,142,0.15)",
    onAdd: "#0F2418",
    onAccent: "#2A140B",
    addLine: "rgba(108,197,142,0.11)",
    del: "#E5786D",
    delSoft: "rgba(229,120,109,0.16)",
    delLine: "rgba(229,120,109,0.12)",
    bubble: "#393937",
    code: "#3B3A37",
    fileLine: "#8A5543",
    primary: "#F5F4EE",
    onPrimary: "#1F1E1D",
    sendOff: "#3E3D3A",
    bar: "#3B3A37",
    barHot: "#8A5543",
    muted: "#55534E",
    toast: "#45443F",
    toastInk: "#F5F4EE",
    toastAction: "#F0A58A",
    scrim: "rgba(0,0,0,0.5)",
    glass: "rgba(20,20,19,0.55)",
    menu: "rgba(58,57,54,0.97)",
    shadow: "rgba(0,0,0,0.30)",
    shadowStrong: "rgba(0,0,0,0.45)",
    needs: "#EB7A47",
    failed: "#E5655B",
    working: "#E0AC33",
    unread: "#5B92EA",
    idle: "#6B6862",
    merged: "#A78BFA",
    mergedSoft: "rgba(167,139,250,0.16)",
    talk: "#3C362C",
};
type Palette = typeof LIGHT;
const C = Object.fromEntries(Object.keys(LIGHT).map((k) => [k, `var(--d2-${k})`])) as Record<keyof Palette, string>;
const varsOf = (p: Palette) => Object.fromEntries(Object.entries(p).map(([k, v]) => [`--d2-${k}`, v])) as React.CSSProperties;

const dot: Record<AgentState, string> = { "needs-you": C.needs, failed: C.failed, working: C.working, unread: C.unread, idle: C.idle };
const spring = { type: "spring" as const, stiffness: 420, damping: 40 };
const DRAWER = 322;
const serif = "var(--font-new-york)";
const mono = "var(--font-sf-mono)";
const ring = (width = 1, color = C.line) => `0 0 0 ${width}px ${color}`;

type Page = "home" | "chat" | "needs" | "ideas";
type Pushed = null | { kind: "idea"; id: string } | { kind: "x"; id: string } | { kind: "talk"; id: string };
type Sheet = null | "chats" | "plus" | "model" | "terminal" | "new" | "changes" | "pr" | "settings" | "machines" | "build";
type BuildSource = { title: string; from: Ask["from"]; preview: React.ReactNode; project?: string };

export default function Design() {
    const phone = usePhone();
    const dark = useDark();
    const [chatId, setChatId] = useState("c-rule");
    const [page, setPage] = useState<Page>("home");
    const [pushed, setPushed] = useState<Pushed>(null);
    const [sheet, setSheet] = useState<Sheet>(null);
    const [prFor, setPrFor] = useState<string | null>(null);
    const [build, setBuild] = useState<BuildSource | null>(null);
    const [settingsAt, setSettingsAt] = useState<"top" | "voice">("top");
    const [menuFor, setMenuFor] = useState<string | null>(null);
    const [talking, setTalking] = useState(false);
    const x = useMotionValue(0);
    const [drawerOpen, setDrawerOpen] = useState(false);

    const openDrawer = (open: boolean) => {
        setDrawerOpen(open);
        animate(x, open ? DRAWER : 0, spring);
    };
    const go = (next: Page) => {
        setPage(next);
        setPushed(null);
        openDrawer(false);
    };
    const openChat = (id: string) => {
        setChatId(id);
        go("chat");
    };
    const openPR = (workspaceId: string) => {
        setPrFor(workspaceId);
        setSheet("pr");
    };
    const openBuild = (source: BuildSource) => {
        setBuild(source);
        setSheet("build");
    };
    const openSettings = (at: "top" | "voice" = "top") => {
        setSettingsAt(at);
        setSheet("settings");
    };
    const current = phone.chatOf(chatId);

    // The page follows a finger to the right, as Claude's does; the drawer closes the same way back.
    const panStart = useRef<number | null>(null);
    const onPanStart = (e: PointerEvent, info: PanInfo) => {
        const target = e.target as HTMLElement;
        if (pushed || target.closest("textarea, input, [data-nopan]") || Math.abs(info.delta.y) > Math.abs(info.delta.x)) {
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

    const dim = useTransform(x, [0, DRAWER], [0, dark ? 0.5 : 0.32]);
    const radius = useTransform(x, [0, DRAWER], [0, 28]);
    const drawerShift = useTransform(x, [0, DRAWER], [-60, 0]);
    const menu = () => openDrawer(true);
    const close = () => setSheet(null);

    return (
        <div className="relative h-full w-full overflow-hidden" style={{ ...varsOf(dark ? DARK : LIGHT), background: C.drawer, color: C.ink, colorScheme: dark ? "dark" : "light" }}>
            <motion.div className="absolute inset-y-0 left-0" style={{ width: DRAWER, x: drawerShift }}>
                <Drawer
                    currentChat={chatId}
                    page={page}
                    onChat={openChat}
                    onPage={go}
                    onNew={() => setSheet("new")}
                    onMenu={setMenuFor}
                    onSettings={() => openSettings()}
                    onMachines={() => setSheet("machines")}
                />
            </motion.div>

            <motion.div
                className="absolute inset-0 overflow-hidden"
                style={{ x, borderRadius: radius, background: C.bg, boxShadow: `-12px 0 40px ${C.shadow}`, touchAction: "pan-y" }}
                onPanStart={onPanStart}
                onPan={onPan}
                onPanEnd={onPanEnd}
                data-shot="main"
            >
                {page === "home" ? (
                    <HomePage onMenu={menu} onChat={openChat} onPR={openPR} onSettings={() => openSettings()} onMachines={() => setSheet("machines")} onTalk={() => setTalking(true)} onNeeds={() => go("needs")} />
                ) : page === "needs" ? (
                    <NeedsPage onMenu={menu} onChat={openChat} onPR={openPR} />
                ) : page === "ideas" ? (
                    <IdeasPage onMenu={menu} onTalk={() => setTalking(true)} onPush={setPushed} onVoice={() => openSettings("voice")} onChat={openChat} onBuild={openBuild} />
                ) : current ? (
                    <ChatView
                        key={chatId}
                        chatId={chatId}
                        onMenu={menu}
                        onSheet={setSheet}
                        onPR={openPR}
                        onNewChat={() => setChatId(phone.newChat(current.workspace.id).id)}
                    />
                ) : (
                    <EmptyChat onMenu={menu} onHome={() => go("home")} />
                )}

                <AnimatePresence>
                    {pushed && (
                        <motion.div key={`${pushed.kind}-${pushed.id}`} className="absolute inset-0 z-30" style={{ background: C.bg, boxShadow: `-10px 0 30px ${C.shadow}` }} initial={{ x: "100%" }} animate={{ x: 0 }} exit={{ x: "100%" }} transition={{ type: "spring", stiffness: 380, damping: 40 }}>
                            {pushed.kind === "idea" ? (
                                <IdeaPage id={pushed.id} onBack={() => setPushed(null)} onTalk={(id) => setPushed({ kind: "talk", id })} onBuild={openBuild} />
                            ) : pushed.kind === "x" ? (
                                <XPostPage id={pushed.id} onBack={() => setPushed(null)} onBuild={openBuild} />
                            ) : (
                                <TalkPage id={pushed.id} onBack={() => setPushed(null)} onResume={() => setTalking(true)} />
                            )}
                        </motion.div>
                    )}
                </AnimatePresence>

                <motion.div
                    className="absolute inset-0 z-40"
                    style={{ background: "#000", opacity: dim, pointerEvents: drawerOpen ? "auto" : "none" }}
                    onClick={() => openDrawer(false)}
                    data-shot="scrim"
                />
            </motion.div>

            <AnimatePresence>
                {sheet === "chats" && current && (
                    <SheetShell key="chats" onClose={close}>
                        <ChatsSheet
                            workspace={current.workspace}
                            chatId={chatId}
                            onPick={(id) => {
                                setChatId(id);
                                close();
                            }}
                            onNew={() => {
                                setChatId(phone.newChat(current.workspace.id).id);
                                close();
                            }}
                            onTerminal={() => setSheet("terminal")}
                            onPR={() => openPR(current.workspace.id)}
                        />
                    </SheetShell>
                )}
                {sheet === "model" && current && (
                    <SheetShell key="model" onClose={close}>
                        <ModelSheet chatId={chatId} onDone={close} />
                    </SheetShell>
                )}
                {sheet === "terminal" && (
                    <SheetShell key="terminal" onClose={close} terminal tall>
                        <TerminalSheet machine={current?.workspace.machine ?? "home"} onClose={close} />
                    </SheetShell>
                )}
                {sheet === "changes" && current && (
                    <SheetShell key="changes" onClose={close} tall>
                        <ChangesSheet chatId={chatId} onClose={close} />
                    </SheetShell>
                )}
                {sheet === "new" && (
                    <SheetShell key="new" onClose={close} tall>
                        <NewWorkspaceSheet
                            onClose={close}
                            onMade={(w) => {
                                close();
                                openChat(w.chats[0].id);
                            }}
                        />
                    </SheetShell>
                )}
                {sheet === "pr" && prFor && (
                    <SheetShell key="pr" onClose={close} tall>
                        <PRSheet
                            workspaceId={prFor}
                            onClose={close}
                            onArchived={() => {
                                close();
                                if (current?.workspace.id === prFor) go("home");
                            }}
                        />
                    </SheetShell>
                )}
                {sheet === "build" && build && (
                    <SheetShell key="build" onClose={close} tall>
                        <BuildItSheet
                            source={build}
                            onClose={close}
                            onMade={(w) => {
                                close();
                                openChat(w.chats[0].id);
                            }}
                        />
                    </SheetShell>
                )}
                {sheet === "settings" && (
                    <SheetShell key="settings" onClose={close} tall>
                        <SettingsSheet at={settingsAt} onClose={close} onMachines={() => setSheet("machines")} />
                    </SheetShell>
                )}
                {sheet === "machines" && (
                    <SheetShell key="machines" onClose={close}>
                        <MachinesSheet onClose={close} />
                    </SheetShell>
                )}
            </AnimatePresence>
            {/* The "+" of the composer: its own sheet, since it carries what is attached. */}
            <AnimatePresence>
                {sheet === "plus" && (
                    <SheetShell key="plus" onClose={close}>
                        <PlusSheet
                            onPick={(what) => {
                                if (what === "terminal" || what === "changes") setSheet(what);
                                else {
                                    window.dispatchEvent(new CustomEvent("d2-attach", { detail: what }));
                                    close();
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
                        onPR={() => {
                            const id = menuFor;
                            setMenuFor(null);
                            openPR(id);
                        }}
                    />
                )}
            </AnimatePresence>

            <AnimatePresence>
                {talking && (
                    <LiveTalk
                        key="talk"
                        onClose={(saved) => {
                            setTalking(false);
                            if (saved) {
                                setPage("ideas");
                                openDrawer(false);
                                setPushed({ kind: "idea", id: saved.id });
                            }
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
    onPage,
    onNew,
    onMenu,
    onSettings,
    onMachines,
}: {
    currentChat: string;
    page: Page;
    onChat: (id: string) => void;
    onPage: (page: Page) => void;
    onNew: () => void;
    onMenu: (id: string) => void;
    onSettings: () => void;
    onMachines: () => void;
}) {
    const phone = usePhone();
    const [query, setQuery] = useState("");
    const [showArchived, setShowArchived] = useState(false);
    const archivedRef = useRef<HTMLDivElement>(null);
    useEffect(() => {
        if (!showArchived) return;
        const timer = setTimeout(() => {
            archivedRef.current?.scrollIntoView({ block: "end", behavior: "smooth" });
        }, 260);
        return () => clearTimeout(timer);
    }, [showArchived]);
    const q = query.trim().toLowerCase();
    const match = (w: Workspace) => !q || w.name.toLowerCase().includes(q) || w.branch.includes(q) || w.chats.some((c) => c.title.toLowerCase().includes(q));
    const list = phone.active.filter(match);
    const pinned = list.filter((w) => w.pinned);
    const rest = list.filter((w) => !w.pinned);
    const pendingIdeas = phone.ideas.filter((i) => i.pending).length;

    return (
        <div className="flex h-full flex-col" style={{ paddingTop: SAFE_TOP }}>
            <div className="px-4 pb-2 pt-1">
                <label className="flex h-[40px] items-center gap-2 rounded-[12px] px-3" style={{ background: C.fill }}>
                    <Search size={17} color={C.soft} strokeWidth={2} />
                    <input
                        value={query}
                        onChange={(e) => setQuery(e.target.value)}
                        placeholder="Search workspaces and chats"
                        className="min-w-0 flex-1 bg-transparent text-[16px] outline-none placeholder:text-[var(--d2-faint)]"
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
                    <DrawerAction icon={<Home size={19} strokeWidth={1.8} />} label="Home" active={page === "home"} onClick={() => onPage("home")} shot="drawer-home" />
                    <DrawerAction icon={<Bell size={19} strokeWidth={1.8} />} label="Needs you" active={page === "needs"} onClick={() => onPage("needs")} shot="drawer-needs" badge={phone.needsYou.length || undefined} />
                    <DrawerAction icon={<Lightbulb size={19} strokeWidth={1.8} />} label="Ideas" active={page === "ideas"} onClick={() => onPage("ideas")} shot="drawer-ideas" note={pendingIdeas ? `${pendingIdeas} not sent` : undefined} />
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
                {list.length === 0 && (
                    <div className="px-5 py-8 text-center text-[14px]" style={{ color: C.soft }}>
                        Nothing matches “{query}”.
                    </div>
                )}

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
                                                    {w.age === "now" ? "just now" : `${w.age} ago`}
                                                </div>
                                            </div>
                                            <button
                                                onClick={() => phone.unarchive(w.id)}
                                                className="flex h-[32px] items-center gap-1.5 rounded-full px-3 text-[13px] font-medium"
                                                style={{ background: C.card, color: C.ink, boxShadow: ring() }}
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

            <div className="mx-3 flex items-center gap-1 border-t pt-2" style={{ borderColor: C.line, marginBottom: SAFE_BOTTOM - 8 }}>
                <button onClick={onSettings} className="flex min-w-0 flex-1 items-center gap-3 rounded-[12px] px-2 py-2 text-left" data-shot="drawer-account">
                    <span className="flex h-[34px] w-[34px] shrink-0 items-center justify-center rounded-full text-[14px] font-semibold text-white" style={{ background: C.accent }}>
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
                <button onClick={onMachines} className="flex h-[44px] w-[44px] shrink-0 flex-col items-center justify-center gap-1 rounded-[12px]" aria-label="Machines" data-shot="drawer-machines">
                    <Monitor size={18} color={C.soft} strokeWidth={1.8} />
                    <span className="flex gap-[3px]">
                        {(Object.keys(machines) as MachineId[]).map((id) => (
                            <span key={id} className="h-[5px] w-[5px] rounded-full" style={{ background: machines[id].color }} />
                        ))}
                    </span>
                </button>
            </div>
        </div>
    );
}

function DrawerAction({ icon, label, active, onClick, shot, badge, note }: { icon: React.ReactNode; label: string; active?: boolean; onClick: () => void; shot: string; badge?: number; note?: string }) {
    return (
        <button onClick={onClick} className="flex h-[44px] items-center gap-3 rounded-[12px] px-3 text-left transition-colors" style={{ background: active ? C.hover : undefined }} data-shot={shot}>
            <span style={{ color: C.ink }}>{icon}</span>
            <span className="flex-1 text-[16px] font-medium">{label}</span>
            {note && (
                <span className="text-[12.5px]" style={{ color: C.accentInk }}>
                    {note}
                </span>
            )}
            {badge ? (
                <span className="flex h-[20px] min-w-[20px] items-center justify-center rounded-full px-1.5 text-[12px] font-semibold text-white" style={{ background: C.needs }}>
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

/** The stage of a workspace on its way to main, as a small chip. Building says nothing: it is the normal state. */
function StageChip({ stage, small }: { stage: Stage; small?: boolean }) {
    if (stage === "building") return null;
    const tone =
        stage === "ready-to-merge" ? { bg: C.addSoft, fg: C.add } : stage === "ready-for-pr" ? { bg: C.accentSoft, fg: C.accentInk } : stage === "merged" ? { bg: C.mergedSoft, fg: C.merged } : { bg: C.fill, fg: C.soft };
    return (
        <span className={`inline-flex shrink-0 items-center gap-1 rounded-full font-medium ${small ? "h-[18px] px-1.5 text-[11px]" : "h-[22px] px-2 text-[12px]"}`} style={{ background: tone.bg, color: tone.fg }}>
            {stage === "merged" ? <GitMerge size={small ? 10 : 12} /> : stage === "ready-to-merge" ? <Check size={small ? 10 : 12} strokeWidth={2.6} /> : <GitPullRequest size={small ? 10 : 12} />}
            {stageLabel[stage]}
        </span>
    );
}

function WorkspaceItem({ workspace: w, currentChat, page, onChat, onMenu }: { workspace: Workspace; currentChat: string; page: Page; onChat: (id: string) => void; onMenu: (id: string) => void }) {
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
    const endPress = () => {
        if (press.current) clearTimeout(press.current);
    };
    const showStage = w.stage !== "building" && w.state !== "needs-you" && w.state !== "failed";

    return (
        <div className="px-2">
            <SwipeRow
                radius={12}
                leading={[{ id: "pin", label: w.pinned ? "Unpin" : "Pin", icon: w.pinned ? <PinOff size={18} /> : <Pin size={18} />, color: "#D49A1A", onAction: () => phone.togglePin(w.id) }]}
                trailing={[
                    { id: "archive", label: "Archive", icon: <Archive size={18} />, color: "#C96442", onAction: () => phone.archive(w.id) },
                    { id: "more", label: "More", icon: <Ellipsis size={18} />, color: "#8C877E", onAction: () => onMenu(w.id) },
                ]}
            >
                <div
                    className="flex items-center gap-3 rounded-[12px] py-[9px] pl-3 pr-1"
                    style={{ background: holds ? C.hover : C.drawer }}
                    onPointerDown={startPress}
                    onPointerUp={endPress}
                    onPointerLeave={endPress}
                    onPointerMove={(e) => {
                        if (Math.abs(e.movementX) + Math.abs(e.movementY) > 3) endPress();
                    }}
                    onContextMenu={(e) => {
                        e.preventDefault();
                        onMenu(w.id);
                    }}
                    onClick={(e) => {
                        if (!held.current && Math.hypot(e.clientX - down.current.x, e.clientY - down.current.y) < 8) onChat(first.id);
                    }}
                    data-shot={`ws-${w.id}`}
                >
                    <ProjectBadge project={w.project} size={30} state={w.state} ringColor={C.drawer} />
                    <div className="min-w-0 flex-1">
                        <div className="flex items-baseline gap-2">
                            <span className={`truncate text-[15.5px] ${w.state === "unread" || w.state === "needs-you" ? "font-semibold" : "font-medium"}`}>{w.name}</span>
                            <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: C.faint }}>
                                {w.age}
                            </span>
                        </div>
                        <div className="flex items-center gap-1.5">
                            {showStage && <StageChip stage={w.stage} small />}
                            <span className="min-w-0 truncate text-[13px]" style={{ color: w.state === "needs-you" ? C.needs : w.state === "failed" ? C.failed : C.soft }}>
                                {w.state === "working" ? <Shimmer text={w.detail} /> : w.detail}
                            </span>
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
                                    <button key={c.id} onClick={() => onChat(c.id)} className="flex h-[38px] items-center gap-2.5 rounded-[10px] px-2.5 text-left" style={{ background: on ? C.hover : undefined }} data-shot={`chat-${c.id}`}>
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

function ContextMenu({ workspaceId, onClose, onTerminal, onPR }: { workspaceId: string; onClose: () => void; onTerminal: () => void; onPR: () => void }) {
    const phone = usePhone();
    const w = phone.workspace(workspaceId);
    if (!w) return null;
    const hasUnread = w.chats.some((c) => c.state === "unread");
    const items = [
        { id: "pin", label: w.pinned ? "Unpin" : "Pin", icon: w.pinned ? <PinOff size={18} /> : <Pin size={18} />, run: () => phone.togglePin(w.id) },
        { id: "read", label: "Mark as read", icon: <MailOpen size={18} />, run: () => phone.markRead(w.id), off: !hasUnread },
        { id: "terminal", label: "Open terminal", icon: <SquareTerminal size={18} />, run: onTerminal, keep: true },
        ...(w.stage !== "building" ? [{ id: "pr", label: w.stage === "ready-for-pr" ? "Create PR" : w.pr ? `PR #${w.pr}` : "Pull request", icon: <GitPullRequest size={18} />, run: onPR, keep: true }] : []),
        { id: "archive", label: "Archive", icon: <Archive size={18} />, run: () => phone.archive(w.id), danger: true },
    ];
    return (
        <motion.div className="absolute inset-0 z-[80] flex flex-col justify-center px-5" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose}>
            <div className="absolute inset-0" style={{ background: C.glass, backdropFilter: "blur(18px) saturate(1.2)", WebkitBackdropFilter: "blur(18px)" }} />
            <motion.div className="relative" initial={{ scale: 0.94, y: 8 }} animate={{ scale: 1, y: 0 }} exit={{ scale: 0.96, opacity: 0 }} transition={spring} onClick={(e) => e.stopPropagation()}>
                <div className="rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 18px 50px ${C.shadowStrong}` }}>
                    <div className="flex items-center gap-3">
                        <ProjectBadge project={w.project} size={38} state={w.state} ringColor={C.card} />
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
                        <StageChip stage={w.stage} small />
                    </div>
                </div>
                <div className="mt-2.5 w-[250px] overflow-hidden rounded-[14px]" style={{ background: C.menu, boxShadow: `0 18px 50px ${C.shadowStrong}` }}>
                    {items.map((item, i) => (
                        <button
                            key={item.id}
                            disabled={"off" in item && item.off}
                            onClick={() => {
                                item.run();
                                if (!("keep" in item)) onClose();
                            }}
                            className="flex h-[46px] w-full items-center justify-between px-4 text-[16.5px] disabled:opacity-35"
                            style={{ color: "danger" in item ? C.del : C.ink, borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}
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
                    className="absolute inset-x-4 z-[90] flex h-[50px] items-center gap-3 rounded-[16px] pl-4 pr-2"
                    style={{ bottom: SAFE_BOTTOM + 10, background: C.toast, color: C.toastInk, boxShadow: `0 12px 30px ${C.shadowStrong}` }}
                    initial={{ y: 80, opacity: 0 }}
                    animate={{ y: 0, opacity: 1 }}
                    exit={{ y: 80, opacity: 0 }}
                    transition={spring}
                >
                    <Archive size={17} className="shrink-0 opacity-70" />
                    <span className="min-w-0 flex-1 truncate text-[14.5px]">
                        Archived <span className="opacity-70">{phone.lastArchived.name}</span>
                    </span>
                    <button onClick={phone.undoArchive} className="h-[36px] rounded-[10px] px-3 text-[15px] font-semibold" style={{ color: C.toastAction }} data-shot="undo">
                        Undo
                    </button>
                </motion.div>
            )}
        </AnimatePresence>
    );
}

// Page frame -----------------------------------------------------------------------------------------------------------

/** The top of a page: ☰, a title that fades in once the big one scrolls away, and an action on the right. */
function PageHead({ onMenu, title, titleOpacity, right, onBack, backLabel }: { onMenu?: () => void; title: string; titleOpacity?: ReturnType<typeof useTransform<number, number>>; right?: React.ReactNode; onBack?: () => void; backLabel?: string }) {
    return (
        <header className="relative z-10 flex items-center px-2 pb-1" style={{ paddingTop: SAFE_TOP - 4, background: C.bg }}>
            {onBack ? (
                <button onClick={onBack} className="flex h-[44px] items-center gap-0.5 pl-1 pr-2 text-[16px]" style={{ color: C.ink }} data-shot="back">
                    <ChevronLeft size={24} strokeWidth={2} />
                    {backLabel}
                </button>
            ) : (
                <IconButton onClick={onMenu ?? (() => undefined)} label="Open the drawer" shot="menu">
                    <Menu size={22} strokeWidth={1.9} />
                </IconButton>
            )}
            <motion.span className="pointer-events-none absolute inset-x-[90px] text-center text-[16px] font-semibold" style={{ opacity: titleOpacity ?? 1, bottom: 14 }}>
                {title}
            </motion.span>
            <span className="flex-1" />
            {right ?? <span className="w-[44px]" />}
            <span className="pointer-events-none absolute inset-x-0 top-full h-5" style={{ background: `linear-gradient(${C.bg}, transparent)` }} />
        </header>
    );
}

function useFadingTitle() {
    const scroller = useRef<HTMLDivElement>(null);
    const { scrollY } = useScroll({ container: scroller });
    const opacity = useTransform(scrollY, [40, 80], [0, 1]);
    return { scroller, opacity };
}

// Home -----------------------------------------------------------------------------------------------------------------

function HomePage({
    onMenu,
    onChat,
    onPR,
    onSettings,
    onMachines,
    onTalk,
    onNeeds,
}: {
    onMenu: () => void;
    onChat: (id: string) => void;
    onPR: (id: string) => void;
    onSettings: () => void;
    onMachines: () => void;
    onTalk: () => void;
    onNeeds: () => void;
}) {
    const phone = usePhone();
    const { scroller, opacity } = useFadingTitle();
    const working = phone.active.filter((w) => w.state === "working");
    const shipping = phone.active.filter((w) => w.stage === "ready-for-pr" || w.stage === "in-review" || w.stage === "ready-to-merge");
    const recent = [...phone.active].filter((w) => w.state !== "needs-you" && w.state !== "failed" && w.stage !== "merged").sort((a, b) => a.ageMinutes - b.ageMinutes).slice(0, 6);
    const max = Math.max(...activity);
    const firstNeeds = phone.needsYou.slice(0, 2);

    return (
        <div className="relative flex h-full flex-col">
            <PageHead onMenu={onMenu} title="Home" titleOpacity={opacity} right={<IconButton onClick={onTalk} label="Talk" shot="home-talk-top"><AudioLines size={21} strokeWidth={1.9} /></IconButton>} />
            <div ref={scroller} className="flex-1 overflow-y-auto px-5" style={{ scrollbarWidth: "none", paddingBottom: 210 }} data-shot="home-scroll">
                <div className="text-[13px] font-medium" style={{ color: C.soft }}>
                    Saturday 28 November
                </div>
                <h1 className="mt-1 text-[32px] leading-[1.15] tracking-[-0.01em]" style={{ fontFamily: serif }}>
                    Good evening, Marc
                </h1>
                <p className="mt-2 text-[15.5px] leading-[1.5]" style={{ color: C.body }}>
                    {working.length === 1 ? "1 agent is" : `${working.length} agents are`} working{phone.needsYou.length ? `, ${phone.needsYou.length} ${phone.needsYou.length === 1 ? "needs" : "need"} you` : ""}, and {shipping.length} {shipping.length === 1 ? "is" : "are"} on the way to main.
                </p>

                <UsageHero onOpen={onSettings} />

                {phone.needsYou.length > 0 && (
                    <>
                        <HomeTitle action={phone.needsYou.length > firstNeeds.length ? { label: `All ${phone.needsYou.length}`, run: onNeeds } : undefined}>Needs you</HomeTitle>
                        <motion.div layout className="flex flex-col gap-2.5">
                            <AnimatePresence initial={false}>
                                {firstNeeds.map((w) => (
                                    <NeedCard key={w.id} workspace={w} onOpen={onChat} />
                                ))}
                            </AnimatePresence>
                        </motion.div>
                    </>
                )}

                {shipping.length > 0 && (
                    <>
                        <HomeTitle>Ready to ship</HomeTitle>
                        <Card pad={false}>
                            {shipping.map((w, i) => (
                                <ShipRow key={w.id} workspace={w} first={i === 0} onOpen={() => onChat(w.chats[0].id)} onPR={() => onPR(w.id)} />
                            ))}
                        </Card>
                    </>
                )}

                <HomeTitle>Continue</HomeTitle>
                <div className="-mx-5 flex gap-2.5 overflow-x-auto px-5 pb-1" style={{ scrollbarWidth: "none" }} data-nopan>
                    {recent.map((w) => {
                        const c = w.chats.find((x) => x.state === w.state) ?? w.chats[0];
                        return (
                            <button key={w.id} onClick={() => onChat(c.id)} className="flex w-[214px] shrink-0 flex-col rounded-[18px] p-3.5 text-left" style={{ background: C.card, boxShadow: ring() }} data-shot={`continue-${w.id}`}>
                                <span className="flex items-center gap-2">
                                    <ProjectBadge project={w.project} size={24} state={w.state} ringColor={C.card} />
                                    <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: C.soft }}>
                                        {c.title}
                                    </span>
                                    <span className="text-[12px]" style={{ color: C.faint }}>
                                        {w.age}
                                    </span>
                                </span>
                                <span className="mt-2.5 line-clamp-1 text-[15.5px] font-semibold">{w.name}</span>
                                <span className="mt-0.5 line-clamp-2 h-[38px] text-[13.5px] leading-[1.4]" style={{ color: C.soft }}>
                                    {w.state === "working" ? <Shimmer text={w.detail} /> : w.detail}
                                </span>
                            </button>
                        );
                    })}
                </div>

                <HomeTitle>Today</HomeTitle>
                <div className="grid grid-cols-2 gap-2">
                    <Stat label="Spent" value={`$${today.cost.toFixed(2)}`} note={`${today.costChange}% from yesterday`} />
                    <Stat label="Lines" value={<span style={{ color: C.add }}>+{today.linesAdded.toLocaleString("en-US")}</span>} note={`−${today.linesRemoved} removed`} />
                    <Stat label="Agent time" value={`${Math.floor(today.agentMinutes / 60)}h ${today.agentMinutes % 60}m`} note={`${today.tokens} tokens`} />
                    <Stat label="Merged" value={String(today.merged)} note="pull requests" />
                </div>
                <div className="mt-2">
                    <Card>
                        <div className="mb-3 flex items-baseline justify-between">
                            <span className="text-[14px] font-medium">Agent calls</span>
                            <span className="text-[12.5px]" style={{ color: C.faint }}>
                                last 24 hours
                            </span>
                        </div>
                        <div className="flex h-[72px] items-end gap-[3px]">
                            {activity.map((v, i) => (
                                <motion.div key={i} className="flex-1 rounded-[3px]" initial={{ height: 0 }} animate={{ height: `${Math.max(4, (v / max) * 100)}%` }} transition={{ delay: i * 0.015, ...spring }} style={{ background: i === activity.length - 1 ? C.accent : i > 16 ? C.barHot : C.bar }} />
                            ))}
                        </div>
                        <div className="mt-2 flex justify-between text-[11.5px]" style={{ color: C.faint }}>
                            <span>Yesterday 7 PM</span>
                            <span>Midnight</span>
                            <span>Now</span>
                        </div>
                    </Card>
                </div>

                <HomeTitle action={{ label: "Details", run: onMachines }}>Your Macs</HomeTitle>
                <div className="grid grid-cols-2 gap-2">
                    {(Object.keys(machines) as MachineId[]).map((id) => {
                        const m = machines[id];
                        const mine = phone.active.filter((w) => w.machine === id);
                        return (
                            <button key={id} onClick={onMachines} className="rounded-[18px] p-3.5 text-left" style={{ background: C.card, boxShadow: ring() }}>
                                <span className="flex items-center gap-2 text-[14.5px] font-medium">
                                    <span className="h-[8px] w-[8px] rounded-full" style={{ background: m.color }} />
                                    {m.name}
                                </span>
                                <span className="mt-1 block text-[12.5px]" style={{ color: C.soft }}>
                                    {mine.length} workspaces · {mine.filter((w) => w.state === "working").length} working
                                </span>
                                <span className="mt-2.5 flex flex-col gap-1.5">
                                    <MiniBar label="CPU" value={m.cpu} />
                                    <MiniBar label="RAM" value={m.memory} />
                                </span>
                            </button>
                        );
                    })}
                </div>

                <HomeTitle>Recent</HomeTitle>
                <div className="flex flex-col">
                    {feed.map((e) => {
                        const w = phone.workspace(e.workspace);
                        const color = e.kind === "needs" ? C.needs : e.kind === "failed" ? C.failed : e.kind === "started" ? C.working : e.kind === "merged" ? C.merged : C.add;
                        return (
                            <button key={e.id} onClick={() => w && onChat(w.chats[0].id)} className="flex items-start gap-3 py-2.5 text-left">
                                <span className="mt-[7px] h-[7px] w-[7px] shrink-0 rounded-full" style={{ background: color }} />
                                <span className="min-w-0 flex-1">
                                    <span className="block text-[15px]">{e.title}</span>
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

            <HomeComposer onTalk={onTalk} onMade={(w) => onChat(w.chats[0].id)} />
        </div>
    );
}

function HomeTitle({ children, action }: { children: React.ReactNode; action?: { label: string; run: () => void } }) {
    return (
        <div className="mb-2.5 mt-8 flex items-baseline justify-between">
            <h2 className="text-[20px]" style={{ fontFamily: serif }}>
                {children}
            </h2>
            {action && (
                <button onClick={action.run} className="flex items-center gap-0.5 text-[14px]" style={{ color: C.accentInk }}>
                    {action.label}
                    <ChevronRight size={15} />
                </button>
            )}
        </div>
    );
}

/** The usage, first thing on Home: the 5-hour window as the big number, the week under it. */
function UsageHero({ onOpen }: { onOpen: () => void }) {
    const left = 100 - account.fiveHour;
    return (
        <button onClick={onOpen} className="mt-5 block w-full rounded-[22px] p-4 text-left" style={{ background: C.card, boxShadow: `${ring()}, 0 1px 2px ${C.shadow}` }} data-shot="usage">
            <div className="flex items-center justify-between text-[13px]" style={{ color: C.soft }}>
                <span>
                    {account.name} · {account.plan}
                </span>
                <ChevronRight size={15} color={C.faint} />
            </div>
            <div className="mt-2 flex items-end gap-4">
                <div className="flex-1">
                    <div className="flex items-baseline gap-1.5">
                        <span className="text-[44px] leading-none tracking-[-0.02em]" style={{ fontFamily: serif }}>
                            {left}%
                        </span>
                        <span className="text-[14px]" style={{ color: C.soft }}>
                            left
                        </span>
                    </div>
                    <div className="mt-1 text-[13px]" style={{ color: C.soft }}>
                        of the 5-hour window · resets at {account.fiveHourReset}
                    </div>
                </div>
                <BigRing value={account.fiveHour} />
            </div>
            <div className="mt-4 flex items-center justify-between border-t pt-3 text-[13px]" style={{ borderColor: C.line }}>
                <span style={{ color: C.body }}>This week</span>
                <span className="flex items-center gap-2.5">
                    <span className="h-[5px] w-[80px] overflow-hidden rounded-full" style={{ background: C.sunk }}>
                        <span className="block h-full rounded-full" style={{ width: `${account.week}%`, background: C.soft }} />
                    </span>
                    <span className="tabular-nums" style={{ color: C.soft }}>
                        {account.week}% · resets {account.weekReset}
                    </span>
                </span>
            </div>
        </button>
    );
}

function BigRing({ value }: { value: number }) {
    const r = 25;
    const c = 2 * Math.PI * r;
    return (
        <span className="relative flex h-[62px] w-[62px] shrink-0 items-center justify-center">
            <svg width="62" height="62" viewBox="0 0 62 62" className="absolute inset-0 -rotate-90">
                <circle cx="31" cy="31" r={r} fill="none" stroke={C.sunk} strokeWidth="6" />
                <motion.circle cx="31" cy="31" r={r} fill="none" stroke={C.accent} strokeWidth="6" strokeLinecap="round" strokeDasharray={c} initial={{ strokeDashoffset: c }} animate={{ strokeDashoffset: c * (1 - value / 100) }} transition={{ ...spring, delay: 0.1 }} />
            </svg>
            <span className="text-center text-[10.5px] leading-[1.15]" style={{ color: C.soft }}>
                <span className="block text-[13px] font-semibold tabular-nums" style={{ color: C.ink }}>
                    {value}%
                </span>
                used
            </span>
        </span>
    );
}

/** One thing that waits for you, with its answer on the card: Allow or Deny a command, or go on with another account. */
function NeedCard({ workspace: w, onOpen }: { workspace: Workspace; onOpen: (chatId: string) => void }) {
    const phone = usePhone();
    const chat = w.chats.find((c) => c.state === w.state) ?? w.chats[0];
    const approval = phone.blocks(chat.id).find((b): b is Extract<Block, { kind: "approval" }> => b.kind === "approval" && b.approval.status === "waiting")?.approval;
    const failed = w.state === "failed";
    return (
        <motion.div layout initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, scale: 0.96, height: 0, marginTop: -10 }} transition={spring} className="overflow-hidden rounded-[20px] p-3.5" style={{ background: C.card, boxShadow: `${ring(1, failed ? C.delSoft : C.accentSoft)}, 0 6px 20px ${C.shadow}` }} data-shot={`need-${w.id}`} data-nopan>
            <button onClick={() => onOpen(chat.id)} className="flex w-full items-center gap-2.5 text-left">
                <ProjectBadge project={w.project} size={30} state={w.state} ringColor={C.card} />
                <span className="min-w-0 flex-1">
                    <span className="block truncate text-[15.5px] font-semibold">{w.name}</span>
                    <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                        {chat.title} · {machines[w.machine].name}
                    </span>
                </span>
                <span className="text-[12.5px]" style={{ color: C.faint }}>
                    {w.age}
                </span>
            </button>
            {failed ? (
                <>
                    <div className="mt-3 flex gap-2.5 rounded-[12px] px-3 py-2.5 text-[14px] leading-[1.45]" style={{ background: C.delLine, color: C.body }}>
                        <CircleAlert size={17} className="mt-[1px] shrink-0" color={C.failed} />
                        <span>{account.name} reached its 5-hour limit. It resets at {account.fiveHourReset}; account a is at 4%.</span>
                    </div>
                    <div className="mt-2.5 flex gap-2">
                        <button onClick={() => onOpen(chat.id)} className="h-[42px] flex-1 rounded-[14px] text-[15.5px] font-medium" style={{ background: C.sunk, color: C.ink }}>
                            Open
                        </button>
                        <button onClick={() => phone.send(chat.id, "Go on with Claude account a.")} className="flex h-[42px] flex-[1.8] items-center justify-center gap-2 rounded-[14px] text-[15.5px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot={`retry-${w.id}`}>
                            <RotateCcw size={16} />
                            Go on with account a
                        </button>
                    </div>
                </>
            ) : approval ? (
                <>
                    <div className="mt-3 text-[14px]" style={{ color: C.body }}>
                        {approval.detail}
                    </div>
                    <div className="mt-2 truncate rounded-[12px] px-3 py-2 text-[13.5px]" style={{ background: C.sunk, fontFamily: mono }}>
                        <span style={{ color: C.faint }}>$ </span>
                        {approval.command}
                    </div>
                    <div className="mt-2.5 flex gap-2">
                        <button onClick={() => phone.answer(chat.id, approval.id, false)} className="h-[42px] flex-1 rounded-[14px] text-[16px] font-medium" style={{ background: C.sunk, color: C.ink }} data-shot={`deny-${w.id}`}>
                            Deny
                        </button>
                        <button onClick={() => phone.answer(chat.id, approval.id, true)} className="h-[42px] flex-[1.6] rounded-[14px] text-[16px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot={`allow-${w.id}`}>
                            Allow
                        </button>
                    </div>
                </>
            ) : (
                <button onClick={() => onOpen(chat.id)} className="mt-2.5 h-[40px] w-full rounded-[14px] text-[15px] font-medium" style={{ background: C.sunk, color: C.ink }}>
                    Open the chat
                </button>
            )}
        </motion.div>
    );
}

/** A workspace on its way to main, with the one next step it needs. */
function ShipRow({ workspace: w, first, onOpen, onPR }: { workspace: Workspace; first: boolean; onOpen: () => void; onPR: () => void }) {
    const phone = usePhone();
    const action =
        w.stage === "ready-for-pr" ? (
            <ActionPill icon={<GitPullRequest size={15} />} label="Create PR" onClick={() => phone.createPR(w.id)} shot={`create-pr-${w.id}`} tone="accent" />
        ) : w.stage === "ready-to-merge" ? (
            <ActionPill icon={<GitMerge size={15} />} label="Merge" onClick={onPR} shot={`merge-${w.id}`} tone="add" />
        ) : w.checks === "running" && !w.review ? (
            <span className="flex h-[34px] items-center gap-1.5 px-2 text-[13px]" style={{ color: C.soft }}>
                <Loader2 size={14} className="animate-spin" />
                Checks
            </span>
        ) : (
            <ActionPill icon={<GitPullRequest size={15} />} label="View" onClick={onPR} shot={`view-pr-${w.id}`} />
        );
    const line =
        w.stage === "ready-for-pr"
            ? `+${count(w.added)} −${count(w.removed)} · no PR yet`
            : w.stage === "ready-to-merge"
              ? `PR #${w.pr} · checks pass`
              : w.review
                ? w.review
                : `PR #${w.pr} · checks running`;
    return (
        <div className="flex items-center gap-3 px-3.5 py-3" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }} data-shot={`ship-${w.id}`}>
            <button onClick={onOpen} className="flex min-w-0 flex-1 items-center gap-3 text-left">
                <ProjectBadge project={w.project} size={32} />
                <span className="min-w-0 flex-1">
                    <span className="flex items-center gap-1.5">
                        <span className="truncate text-[15px] font-semibold">{w.name}</span>
                    </span>
                    <span className="mt-0.5 flex items-center gap-1.5">
                        <StageChip stage={w.stage} small />
                        <span className="truncate text-[12.5px]" style={{ color: C.soft }}>
                            {line}
                        </span>
                    </span>
                </span>
            </button>
            {action}
        </div>
    );
}

function ActionPill({ icon, label, onClick, shot, tone }: { icon: React.ReactNode; label: string; onClick: () => void; shot: string; tone?: "accent" | "add" }) {
    const bg = tone === "accent" ? C.accent : tone === "add" ? C.add : C.sunk;
    const fg = tone === "accent" ? C.onAccent : tone === "add" ? C.onAdd : C.ink;
    return (
        <motion.button whileTap={{ scale: 0.95 }} onClick={onClick} className="flex h-[34px] shrink-0 items-center gap-1.5 rounded-full px-3.5 text-[14px] font-semibold" style={{ background: bg, color: fg }} data-shot={shot}>
            {icon}
            {label}
        </motion.button>
    );
}

/** Home's composer: what to build next. It starts a new workspace in the project and on the Mac picked by the chips. */
function HomeComposer({ onTalk, onMade }: { onTalk: () => void; onMade: (w: Workspace) => void }) {
    const phone = usePhone();
    const [text, setText] = useState("");
    const [project, setProject] = useState("fitfight");
    const [machine, setMachine] = useState<MachineId>("home");
    const [picking, setPicking] = useState(false);
    const ref = useRef<HTMLTextAreaElement>(null);
    useEffect(() => {
        const el = ref.current;
        if (!el) return;
        el.style.height = "0px";
        el.style.height = `${Math.min(110, el.scrollHeight)}px`;
    }, [text]);
    const ready = text.trim().length > 0;
    const start = () => {
        if (!ready) return;
        // The workspace's name: the request itself when short, else its first words up to 32 letters, without a dangling "to the".
        const clean = text.trim().split("\n")[0].replace(/[.,!?]+$/, "");
        let words = clean.split(/\s+/);
        if (clean.length > 40) {
            const kept: string[] = [];
            for (const word of words) if ([...kept, word].join(" ").length <= 32) kept.push(word);
            while (kept.length > 2 && /^(a|an|the|to|of|on|in|for|and|with)$/i.test(kept[kept.length - 1])) kept.pop();
            words = kept;
        }
        const joined = words.join(" ");
        const name = joined.charAt(0).toUpperCase() + joined.slice(1);
        onMade(phone.newWorkspace({ name, project, machine, prompt: text.trim() }));
        setText("");
    };
    const p = projectById[project];
    return (
        <div className="absolute inset-x-0 bottom-0 z-20 px-3" style={{ paddingBottom: SAFE_BOTTOM - 6 }} data-nopan>
            <div className="pointer-events-none absolute inset-x-0 -top-10 bottom-0" style={{ background: `linear-gradient(transparent, ${C.bg} 40%)` }} />
            <AnimatePresence>
                {picking && (
                    <>
                        <motion.div className="fixed inset-0 z-0" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={() => setPicking(false)} />
                        <motion.div className="absolute bottom-full left-4 z-10 mb-[-30px] w-[230px] overflow-hidden rounded-[16px]" style={{ background: C.menu, boxShadow: `0 18px 50px ${C.shadowStrong}, ${ring()}` }} initial={{ opacity: 0, y: 10, scale: 0.96 }} animate={{ opacity: 1, y: 0, scale: 1 }} exit={{ opacity: 0, y: 6, scale: 0.97 }} transition={spring}>
                            {projects.map((x, i) => (
                                <button
                                    key={x.id}
                                    onClick={() => {
                                        setProject(x.id);
                                        setPicking(false);
                                    }}
                                    className="flex h-[46px] w-full items-center gap-3 px-3.5 text-left text-[15.5px]"
                                    style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}
                                    data-shot={`home-project-${x.id}`}
                                >
                                    <ProjectBadge project={x.id} size={24} />
                                    <span className="flex-1">{x.name}</span>
                                    {x.id === project && <Check size={17} color={C.accent} strokeWidth={2.4} />}
                                </button>
                            ))}
                        </motion.div>
                    </>
                )}
            </AnimatePresence>
            <div className="relative flex items-end gap-2">
                <div className="flex-1 rounded-[26px] px-3 pb-2.5 pt-3" style={{ background: C.card, boxShadow: `${ring()}, 0 6px 24px ${C.shadow}` }}>
                    <textarea
                        ref={ref}
                        rows={1}
                        value={text}
                        onChange={(e) => setText(e.target.value)}
                        onKeyDown={(e) => {
                            if (e.key === "Enter" && !e.shiftKey) {
                                e.preventDefault();
                                start();
                            }
                        }}
                        placeholder="What should we build?"
                        className="block w-full resize-none bg-transparent px-1.5 text-[17px] leading-[1.4] outline-none placeholder:text-[var(--d2-faint)]"
                        data-shot="home-input"
                    />
                    <div className="mt-2.5 flex items-center gap-1.5">
                        <button onClick={() => setPicking((v) => !v)} className="flex h-[32px] items-center gap-1.5 rounded-full pl-1 pr-2.5 text-[13.5px] font-medium" style={{ background: C.sunk }} data-shot="home-project">
                            <ProjectBadge project={p.id} size={24} />
                            {p.name}
                            <ChevronDown size={13} color={C.soft} />
                        </button>
                        <button onClick={() => setMachine((m) => (m === "home" ? "work" : "home"))} className="flex h-[32px] items-center gap-1.5 rounded-full px-2.5 text-[13.5px]" style={{ background: C.sunk, color: C.body }} data-shot="home-mac">
                            <MachineDot id={machine} />
                            {machines[machine].short}
                        </button>
                        <span className="flex-1" />
                        <motion.button onClick={start} className="flex h-[34px] w-[34px] items-center justify-center rounded-full transition-colors" style={{ background: ready ? C.accent : C.sendOff }} aria-label="Start a workspace" data-shot="home-send">
                            <ArrowUp size={19} strokeWidth={2.4} color="#fff" />
                        </motion.button>
                    </div>
                </div>
                <motion.button whileTap={{ scale: 0.94 }} onClick={onTalk} className="mb-[2px] flex h-[58px] w-[58px] shrink-0 flex-col items-center justify-center gap-0.5 rounded-[22px]" style={{ background: C.talk, color: C.ink, boxShadow: `0 6px 24px ${C.shadow}` }} aria-label="Talk" data-shot="home-talk">
                    <AudioLines size={22} strokeWidth={2} />
                    <span className="text-[10.5px] font-semibold">Talk</span>
                </motion.button>
            </div>
        </div>
    );
}

// Needs you ------------------------------------------------------------------------------------------------------------

function NeedsPage({ onMenu, onChat, onPR }: { onMenu: () => void; onChat: (id: string) => void; onPR: (id: string) => void }) {
    const phone = usePhone();
    const { scroller, opacity } = useFadingTitle();
    const reviews = phone.active.filter((w) => w.stage === "ready-to-merge" || w.review);
    return (
        <div className="flex h-full flex-col">
            <PageHead onMenu={onMenu} title="Needs you" titleOpacity={opacity} />
            <div ref={scroller} className="flex-1 overflow-y-auto px-5 pb-12" style={{ scrollbarWidth: "none" }}>
                <h1 className="text-[32px] leading-[1.15]" style={{ fontFamily: serif }}>
                    Needs you
                </h1>
                <p className="mt-1.5 text-[15px]" style={{ color: C.soft }}>
                    {phone.needsYou.length ? "Answer here; the agent goes on at once." : "Nothing waits for you."}
                </p>
                <motion.div layout className="mt-5 flex flex-col gap-2.5">
                    <AnimatePresence initial={false}>
                        {phone.needsYou.map((w) => (
                            <NeedCard key={w.id} workspace={w} onOpen={onChat} />
                        ))}
                    </AnimatePresence>
                </motion.div>
                <AnimatePresence>
                    {phone.needsYou.length === 0 && (
                        <motion.div initial={{ opacity: 0, scale: 0.94 }} animate={{ opacity: 1, scale: 1 }} transition={spring} className="flex flex-col items-center py-10 text-center">
                            <span className="flex h-[64px] w-[64px] items-center justify-center rounded-full" style={{ background: C.addSoft }}>
                                <Check size={30} color={C.add} strokeWidth={2.4} />
                            </span>
                            <div className="mt-4 text-[22px]" style={{ fontFamily: serif }}>
                                You're clear
                            </div>
                            <div className="mt-1 text-[14.5px]" style={{ color: C.soft }}>
                                The agents tell you here when they need you.
                            </div>
                        </motion.div>
                    )}
                </AnimatePresence>
                {reviews.length > 0 && (
                    <>
                        <HomeTitle>Waiting on your review</HomeTitle>
                        <Card pad={false}>
                            {reviews.map((w, i) => (
                                <ShipRow key={w.id} workspace={w} first={i === 0} onOpen={() => onChat(w.chats[0].id)} onPR={() => onPR(w.id)} />
                            ))}
                        </Card>
                    </>
                )}
            </div>
        </div>
    );
}

// Ideas ----------------------------------------------------------------------------------------------------------------

const minutesOf = (age: string) => (age === "now" ? 0 : age.endsWith("m") ? parseInt(age) : age.endsWith("h") ? parseInt(age) * 60 : parseInt(age) * 1440);
const dayOf = (age: string) => (minutesOf(age) < 16 * 60 ? "Today" : minutesOf(age) < 40 * 60 ? "Yesterday" : "Earlier");

function IdeasPage({ onMenu, onTalk, onPush, onVoice, onChat, onBuild }: { onMenu: () => void; onTalk: () => void; onPush: (p: Pushed) => void; onVoice: () => void; onChat: (id: string) => void; onBuild: (s: BuildSource) => void }) {
    const phone = usePhone();
    const { scroller, opacity } = useFadingTitle();
    const [tab, setTab] = useState<"ideas" | "talks" | "asks">("ideas");
    const [filter, setFilter] = useState<"all" | "ideas" | "x">("all");
    const [typed, setTyped] = useState("");
    type Item = { kind: "idea"; idea: Idea; at: number } | { kind: "x"; post: XPost; at: number };
    const items: Item[] = [
        ...(filter !== "x" ? phone.ideas.map((idea) => ({ kind: "idea" as const, idea, at: minutesOf(idea.age) })) : []),
        ...(filter !== "ideas" ? xPosts.map((post) => ({ kind: "x" as const, post, at: minutesOf(post.age) })) : []),
    ].sort((a, b) => a.at - b.at);
    const days = ["Today", "Yesterday", "Earlier"].map((d) => ({ day: d, items: items.filter((i) => dayOf(i.kind === "idea" ? i.idea.age : i.post.age) === d) })).filter((d) => d.items.length);
    const pending = phone.ideas.filter((i) => i.pending).length;
    const add = () => {
        if (!typed.trim()) return;
        phone.addIdea({ title: "", body: typed.trim() });
        setTyped("");
    };
    const voice = voices[0];

    return (
        <div className="flex h-full flex-col">
            <PageHead onMenu={onMenu} title="Ideas" titleOpacity={opacity} />
            <div ref={scroller} className="flex-1 overflow-y-auto px-5 pb-12" style={{ scrollbarWidth: "none" }}>
                <h1 className="text-[32px] leading-[1.15]" style={{ fontFamily: serif }}>
                    Ideas
                </h1>
                <p className="mt-1 text-[14.5px]" style={{ color: C.soft }}>
                    {phone.ideas.length} ideas · {xPosts.length} posts{pending ? ` · ${pending} not sent yet` : ""}
                </p>

                <motion.button whileTap={{ scale: 0.98 }} onClick={onTalk} className="mt-4 flex h-[64px] w-full items-center justify-center gap-2.5 rounded-[20px] text-[19px] font-semibold" style={{ background: C.talk, color: C.ink }} data-shot="ideas-talk">
                    <AudioLines size={24} strokeWidth={2} />
                    Talk
                </motion.button>
                <button onClick={onVoice} className="mt-2 flex items-center gap-1.5 px-1 text-[13px]" style={{ color: C.soft }} data-shot="ideas-voice">
                    <Users size={13} />
                    Voice: {voice.name} · music lower it more
                    <ChevronRight size={13} />
                </button>

                <Segmented value={tab} onChange={setTab} options={[{ id: "ideas", label: "Ideas" }, { id: "talks", label: "Talks" }, { id: "asks", label: "Asks" }]} layoutId="d2-ideas-tab" />

                {tab === "ideas" && (
                    <>
                        <label className="mt-3 flex h-[48px] items-center gap-2 rounded-[14px] pl-3.5 pr-2" style={{ background: C.card, boxShadow: ring() }}>
                            <input
                                value={typed}
                                onChange={(e) => setTyped(e.target.value)}
                                onKeyDown={(e) => {
                                    if (e.key === "Enter") add();
                                }}
                                placeholder="Type an idea"
                                className="min-w-0 flex-1 bg-transparent text-[16px] outline-none placeholder:text-[var(--d2-faint)]"
                                data-shot="idea-input"
                            />
                            <button onClick={add} disabled={!typed.trim()} className="flex h-[34px] w-[34px] items-center justify-center rounded-full transition-colors disabled:opacity-100" style={{ background: typed.trim() ? C.accent : "transparent" }} aria-label="Save the idea" data-shot="idea-add">
                                {typed.trim() ? <ArrowUp size={18} color="#fff" strokeWidth={2.4} /> : <SquarePen size={18} color={C.soft} />}
                            </button>
                        </label>
                        <div className="mt-3 flex gap-1.5">
                            {(["all", "ideas", "x"] as const).map((f) => (
                                <button key={f} onClick={() => setFilter(f)} className="flex h-[32px] items-center rounded-full px-3.5 text-[14px] font-medium" style={{ background: filter === f ? C.primary : C.card, color: filter === f ? C.onPrimary : C.body, boxShadow: filter === f ? undefined : ring() }} data-shot={`filter-${f}`}>
                                    {f === "all" ? "All" : f === "ideas" ? "Ideas" : <XMark size={12} />}
                                </button>
                            ))}
                        </div>
                        {days.map((d) => (
                            <div key={d.day}>
                                <div className="mb-1.5 mt-5 flex justify-between px-1 text-[13px] font-medium" style={{ color: C.soft }}>
                                    <span>{d.day}</span>
                                    <span style={{ color: C.faint }}>{d.items.length}</span>
                                </div>
                                <Card pad={false}>
                                    <AnimatePresence initial={false}>
                                        {d.items.map((item, i) =>
                                            item.kind === "idea" ? (
                                                <IdeaRow key={item.idea.id} idea={item.idea} first={i === 0} onOpen={() => onPush({ kind: "idea", id: item.idea.id })} />
                                            ) : (
                                                <XRow key={item.post.id} post={item.post} first={i === 0} onOpen={() => onPush({ kind: "x", id: item.post.id })} />
                                            ),
                                        )}
                                    </AnimatePresence>
                                </Card>
                            </div>
                        ))}
                    </>
                )}

                {tab === "talks" && (
                    <div className="mt-4">
                        <Card pad={false}>
                            {talks.map((t, i) => (
                                <button key={t.id} onClick={() => onPush({ kind: "talk", id: t.id })} className="flex w-full items-start gap-3 px-3.5 py-3 text-left" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }} data-shot={`talk-${t.id}`}>
                                    <span className="mt-0.5 flex h-[34px] w-[34px] shrink-0 items-center justify-center rounded-full" style={{ background: C.talk }}>
                                        <AudioLines size={16} />
                                    </span>
                                    <span className="min-w-0 flex-1">
                                        <span className="block truncate text-[15.5px] font-semibold">{t.title}</span>
                                        <span className="block text-[12.5px]" style={{ color: C.soft }}>
                                            {t.when.replace(/ at .*/, "")} · {t.length} · {t.ideas} idea
                                        </span>
                                        <span className="mt-1 line-clamp-2 block text-[13.5px] leading-[1.4]" style={{ color: C.body }}>
                                            {t.summary}
                                        </span>
                                    </span>
                                    <ChevronRight size={16} color={C.faint} className="mt-2.5" />
                                </button>
                            ))}
                        </Card>
                    </div>
                )}

                {tab === "asks" && (
                    <div className="mt-4">
                        <p className="mb-3 px-1 text-[13.5px] leading-[1.45]" style={{ color: C.soft }}>
                            Every Build it: what you sent, from where, and what it became.
                        </p>
                        <Card pad={false}>
                            {phone.asks.map((a, i) => (
                                <AskRow
                                    key={a.id}
                                    ask={a}
                                    first={i === 0}
                                    onOpen={() => {
                                        const w = phone.active.find((x) => x.branch.endsWith(a.workspace ?? "--"));
                                        if (w) onChat(w.chats[0].id);
                                    }}
                                    onRetry={() => onBuild({ title: a.title, from: a.from, project: a.project, preview: <SourcePreview title={a.title} from={a.from} /> })}
                                />
                            ))}
                        </Card>
                    </div>
                )}
            </div>
        </div>
    );
}

function Segmented<T extends string>({ value, onChange, options, layoutId }: { value: T; onChange: (v: T) => void; options: { id: T; label: React.ReactNode }[]; layoutId: string }) {
    return (
        <div className="relative mt-4 flex rounded-[12px] p-[3px]" style={{ background: C.fill }}>
            {options.map((o) => (
                <button key={o.id} onClick={() => onChange(o.id)} className="relative z-[1] flex h-[34px] flex-1 items-center justify-center text-[14px] font-medium" style={{ color: value === o.id ? C.ink : C.soft }} data-shot={`seg-${o.id}`}>
                    {value === o.id && <motion.span layoutId={layoutId} className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.raised, boxShadow: `0 1px 4px ${C.shadow}` }} transition={spring} />}
                    {o.label}
                </button>
            ))}
        </div>
    );
}

function XMark({ size = 14 }: { size?: number }) {
    return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor" aria-label="X">
            <path d="M17.8 2.5h3.3l-7.2 8.2 8.5 10.8h-6.6l-5.2-6.6-5.9 6.6H1.4l7.7-8.8L1 2.5h6.8l4.7 6 5.3-6Zm-1.2 17h1.8L7.1 4.4H5.2l11.4 15.1Z" />
        </svg>
    );
}

function IdeaRow({ idea, first, onOpen }: { idea: Idea; first: boolean; onOpen: () => void }) {
    return (
        <motion.button layout initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: "auto" }} exit={{ opacity: 0, height: 0 }} onClick={onOpen} className="flex w-full items-start gap-3 px-3.5 py-3 text-left" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }} data-shot={`idea-${idea.id}`}>
            <span className="mt-0.5 flex h-[34px] w-[34px] shrink-0 items-center justify-center rounded-full" style={{ background: C.sunk }}>
                {idea.source === "voice" ? <AudioLines size={16} color={C.soft} /> : <Lightbulb size={16} color={C.soft} />}
            </span>
            <span className="min-w-0 flex-1">
                <span className="flex items-baseline gap-2">
                    <span className="truncate text-[15.5px] font-semibold">{idea.title}</span>
                    <span className="ml-auto shrink-0 text-[12.5px]" style={{ color: C.faint }}>
                        {idea.age}
                    </span>
                </span>
                <span className="flex items-baseline gap-2">
                    <span className="min-w-0 flex-1 truncate text-[13.5px]" style={{ color: C.soft }}>
                        {idea.summary || idea.body.split("\n")[0] || "No details yet"}
                    </span>
                    {idea.pending && (
                        <span className="shrink-0 text-[12px] font-medium" style={{ color: C.accentInk }}>
                            Not sent yet
                        </span>
                    )}
                </span>
            </span>
        </motion.button>
    );
}

function XAvatar({ post, size }: { post: XPost; size: number }) {
    return (
        <span className="relative shrink-0" style={{ width: size, height: size }}>
            <span className="flex h-full w-full items-center justify-center rounded-full font-semibold text-white" style={{ background: post.avatar, fontSize: size * 0.42 }}>
                {post.name[0]}
            </span>
            <span className="absolute -bottom-[2px] -right-[2px] flex h-[15px] w-[15px] items-center justify-center rounded-full" style={{ background: "#000", color: "#fff", boxShadow: `0 0 0 2px ${C.card}` }}>
                <XMark size={8} />
            </span>
        </span>
    );
}

function XRow({ post, first, onOpen }: { post: XPost; first: boolean; onOpen: () => void }) {
    return (
        <button onClick={onOpen} className="flex w-full items-start gap-3 px-3.5 py-3 text-left" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }} data-shot={`x-${post.id}`}>
            <XAvatar post={post} size={34} />
            <span className="min-w-0 flex-1">
                <span className="flex items-baseline gap-1.5 text-[14px]">
                    <span className="font-semibold">{post.name}</span>
                    <span className="truncate" style={{ color: C.faint }}>
                        @{post.handle} · {post.age}
                    </span>
                </span>
                <span className="mt-0.5 line-clamp-2 block text-[14.5px] leading-[1.4]" style={{ color: C.body }}>
                    {post.text.replace(/\n/g, " ")}
                </span>
                {post.folder && (
                    <span className="mt-1 flex items-center gap-1 text-[12px]" style={{ color: C.faint }}>
                        <Folder size={11} />
                        {post.folder}
                    </span>
                )}
            </span>
            {post.media === "video" && (
                <span className="mt-1 flex h-[44px] w-[60px] shrink-0 items-center justify-center rounded-[8px]" style={{ background: "#1c2433" }}>
                    <Play size={14} fill="#fff" color="#fff" />
                </span>
            )}
        </button>
    );
}

function AskRow({ ask: a, first, onOpen, onRetry }: { ask: Ask; first: boolean; onOpen: () => void; onRetry: () => void }) {
    return (
        <div className="flex items-start gap-3 px-3.5 py-3" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }} data-shot={`ask-${a.id}`}>
            <span className="mt-0.5 flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-full" style={{ background: a.from === "x" ? "#000" : C.sunk, color: a.from === "x" ? "#fff" : C.soft }}>
                {a.from === "x" ? <XMark size={12} /> : <Lightbulb size={15} />}
            </span>
            <div className="min-w-0 flex-1">
                <div className="flex items-baseline gap-2">
                    <span className="line-clamp-2 text-[14.5px] font-semibold leading-[1.35]">{a.title}</span>
                    <span className="ml-auto shrink-0 text-[12px]" style={{ color: C.faint }}>
                        {a.age}
                    </span>
                </div>
                <div className="mt-1 flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
                    <ProjectBadge project={a.project} size={15} />
                    {projectById[a.project].name} · {a.agent} · {a.device}
                </div>
                {a.note && (
                    <div className="mt-1 truncate text-[13px]" style={{ color: C.body }}>
                        “{a.note}”
                    </div>
                )}
                <div className="mt-1.5">
                    {a.state === "starting" ? (
                        <span className="flex items-center gap-1.5 text-[13px] font-medium" style={{ color: C.working }}>
                            <Loader2 size={13} className="animate-spin" />
                            Starting…
                        </span>
                    ) : a.state === "started" ? (
                        <button onClick={onOpen} className="flex items-center gap-1 text-[13px] font-medium" style={{ color: C.add }}>
                            <span className="h-[6px] w-[6px] rounded-full" style={{ background: C.add }} />
                            In {a.workspace}
                            <ChevronRight size={13} />
                        </button>
                    ) : (
                        <div className="flex items-center gap-2">
                            <span className="min-w-0 flex-1 text-[13px]" style={{ color: C.failed }}>
                                {a.problem}
                            </span>
                            <button onClick={onRetry} className="h-[30px] shrink-0 rounded-full px-3 text-[13px] font-semibold" style={{ background: C.sunk }} data-shot={`ask-retry-${a.id}`}>
                                Try again
                            </button>
                        </div>
                    )}
                </div>
            </div>
        </div>
    );
}

function SourcePreview({ title, from }: { title: string; from: Ask["from"] }) {
    return (
        <div className="flex items-start gap-3 rounded-[16px] p-3.5" style={{ background: C.card, boxShadow: ring() }}>
            <span className="flex h-[32px] w-[32px] shrink-0 items-center justify-center rounded-full" style={{ background: from === "x" ? "#000" : C.sunk, color: from === "x" ? "#fff" : C.soft }}>
                {from === "x" ? <XMark size={13} /> : <Lightbulb size={16} />}
            </span>
            <span className="line-clamp-3 text-[14.5px] leading-[1.4]" style={{ color: C.body }}>
                {title}
            </span>
        </div>
    );
}

function IdeaPage({ id, onBack, onTalk, onBuild }: { id: string; onBack: () => void; onTalk: (id: string) => void; onBuild: (s: BuildSource) => void }) {
    const phone = usePhone();
    const idea = phone.ideas.find((i) => i.id === id);
    const [shared, setShared] = useState(false);
    if (!idea)
        return (
            <div className="flex h-full flex-col">
                <PageHead onBack={onBack} backLabel="Ideas" title="" />
            </div>
        );
    const lines = idea.body.split("\n").filter(Boolean);
    const talk = talks.find((t) => t.id === idea.talk);
    return (
        <div className="flex h-full flex-col">
            <PageHead
                onBack={onBack}
                backLabel="Ideas"
                title=""
                right={
                    <IconButton
                        onClick={() => {
                            setShared(true);
                            setTimeout(() => setShared(false), 1600);
                        }}
                        label="Share"
                        shot="idea-share"
                    >
                        {shared ? <Check size={20} color={C.add} /> : <Share size={20} strokeWidth={1.9} />}
                    </IconButton>
                }
            />
            <div className="flex-1 overflow-y-auto px-5 pb-6" style={{ scrollbarWidth: "none" }}>
                <h1 className="text-[28px] leading-[1.2]" style={{ fontFamily: serif }}>
                    {idea.title}
                </h1>
                <div className="mt-1.5 flex items-center gap-1.5 text-[13px]" style={{ color: C.soft }}>
                    {idea.source === "voice" ? <AudioLines size={13} /> : <Lightbulb size={13} />}
                    {idea.source === "voice" ? "Voice" : "Typed"} · {idea.age === "now" ? "just now" : `${idea.age} ago`}
                    {idea.pending && (
                        <span className="font-medium" style={{ color: C.accentInk }}>
                            · not sent yet
                        </span>
                    )}
                </div>
                {talk && (
                    <button onClick={() => onTalk(talk.id)} className="mt-1 flex items-center gap-1 text-[13px]" style={{ color: C.accentInk }} data-shot="idea-talk-link">
                        From the talk of {talk.when}
                        <ChevronRight size={13} />
                    </button>
                )}
                {lines.length > 0 && (
                    <ul className="mt-5 flex flex-col gap-2 text-[16.5px] leading-[1.55]" style={{ color: C.body }}>
                        {lines.map((l) => (
                            <li key={l} className="flex gap-3">
                                <span className="mt-[11px] h-[5px] w-[5px] shrink-0 rounded-full" style={{ background: C.faint }} />
                                {l}
                            </li>
                        ))}
                    </ul>
                )}
                {idea.summary && (
                    <div className="mt-5 rounded-[16px] p-4" style={{ background: C.card, boxShadow: ring() }}>
                        <div className="text-[12.5px] font-medium" style={{ color: C.soft }}>
                            Summary
                        </div>
                        <div className="mt-1 text-[15.5px] leading-[1.5]">{idea.summary}</div>
                    </div>
                )}
                {idea.photos && (
                    <div className="mt-4 flex gap-2">
                        {Array.from({ length: idea.photos }, (_, i) => (
                            <span key={i} className="flex h-[86px] flex-1 items-end rounded-[12px] p-2" style={{ background: [`linear-gradient(135deg,#1d2b3a,#0e1620)`, `linear-gradient(135deg,#eceae4,#d7d2c7)`, `linear-gradient(135deg,#d7e8ff,#8fb4f0)`][i % 3] }}>
                                <ImageIcon size={14} color={i === 1 ? "#666" : "#fff"} />
                            </span>
                        ))}
                    </div>
                )}
                {idea.link && (
                    <div className="mt-3 flex items-center gap-3 rounded-[14px] p-3" style={{ background: C.card, boxShadow: ring() }}>
                        <span className="flex h-[34px] w-[34px] items-center justify-center rounded-[10px]" style={{ background: C.sunk }}>
                            <Link2 size={16} color={C.soft} />
                        </span>
                        <span className="min-w-0 flex-1">
                            <span className="block text-[14.5px] font-medium">x.com</span>
                            <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                                {idea.link.replace("x.com", "")}
                            </span>
                        </span>
                        <ExternalLink size={15} color={C.faint} />
                    </div>
                )}
            </div>
            <div className="flex gap-2 px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM }}>
                <button
                    onClick={() => {
                        phone.deleteIdea(idea.id);
                        onBack();
                    }}
                    className="flex h-[52px] w-[52px] items-center justify-center rounded-[16px]"
                    style={{ background: C.card, boxShadow: ring(), color: C.del }}
                    aria-label="Delete"
                    data-shot="idea-delete"
                >
                    <Trash2 size={19} />
                </button>
                <button onClick={() => onBuild({ title: idea.title, from: "idea", project: idea.title.includes("FitFight") || idea.title.includes("gym") ? "fitfight" : "pitwall", preview: <SourcePreview title={idea.title} from="idea" /> })} className="flex h-[52px] flex-1 items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot="idea-build">
                    <Hammer size={18} />
                    Build it
                </button>
            </div>
        </div>
    );
}

function XPostPage({ id, onBack, onBuild }: { id: string; onBack: () => void; onBuild: (s: BuildSource) => void }) {
    const post = xPosts.find((p) => p.id === id);
    if (!post) return null;
    const firstLine = post.text.split("\n")[0];
    return (
        <div className="flex h-full flex-col">
            <PageHead onBack={onBack} backLabel="Ideas" title="Post" right={<IconButton onClick={() => undefined} label="Open on X" shot="x-open"><ExternalLink size={19} /></IconButton>} />
            <div className="flex-1 overflow-y-auto px-5 pb-6" style={{ scrollbarWidth: "none" }}>
                <div className="flex items-center gap-3">
                    <XAvatar post={post} size={44} />
                    <div>
                        <div className="flex items-center gap-1 text-[16px] font-semibold">
                            {post.name}
                            {post.verified && <CircleCheck size={15} fill="#1d9bf0" color="#fff" />}
                        </div>
                        <div className="text-[13.5px]" style={{ color: C.soft }}>
                            @{post.handle} · {post.age}
                        </div>
                    </div>
                </div>
                <div className="mt-4 whitespace-pre-line text-[18px] leading-[1.5]">{post.text}</div>
                {post.media === "video" && (
                    <div className="mt-4 flex h-[200px] items-center justify-center rounded-[16px]" style={{ background: "linear-gradient(160deg,#1c2433,#0d1117)" }}>
                        <span className="flex h-[52px] w-[52px] items-center justify-center rounded-full" style={{ background: "rgba(255,255,255,0.18)", backdropFilter: "blur(8px)" }}>
                            <Play size={20} fill="#fff" color="#fff" />
                        </span>
                    </div>
                )}
                {post.folder && (
                    <div className="mt-4 flex items-center gap-1.5 text-[13px]" style={{ color: C.soft }}>
                        <Folder size={13} />
                        Bookmarked in {post.folder}
                    </div>
                )}
            </div>
            <div className="px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM }}>
                <button onClick={() => onBuild({ title: `@${post.handle}: ${firstLine}`, from: "x", project: "pitwall", preview: <SourcePreview title={`@${post.handle}: ${firstLine}`} from="x" /> })} className="flex h-[52px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot="x-build">
                    <Hammer size={18} />
                    Build it
                </button>
            </div>
        </div>
    );
}

function TalkPage({ id, onBack, onResume }: { id: string; onBack: () => void; onResume: () => void }) {
    const talk = talks.find((t) => t.id === id);
    if (!talk) return null;
    return (
        <div className="flex h-full flex-col">
            <PageHead onBack={onBack} backLabel="Talks" title="" />
            <div className="flex-1 overflow-y-auto px-5 pb-6" style={{ scrollbarWidth: "none" }}>
                <h1 className="text-[28px] leading-[1.2]" style={{ fontFamily: serif }}>
                    {talk.title}
                </h1>
                <div className="mt-1.5 flex items-center gap-1.5 text-[13px]" style={{ color: C.soft }}>
                    <AudioLines size={13} />
                    {talk.when} · {talk.length} · {talk.ideas} idea
                </div>
                <div className="mt-5 rounded-[16px] p-4" style={{ background: C.card, boxShadow: ring() }}>
                    <div className="text-[12.5px] font-medium" style={{ color: C.soft }}>
                        Summary
                    </div>
                    <div className="mt-1 text-[15.5px] leading-[1.5]">{talk.summary}</div>
                </div>
                <div className="mb-2 mt-6 text-[13px] font-medium" style={{ color: C.soft }}>
                    Transcript
                </div>
                <div className="flex flex-col gap-3.5">
                    {talk.lines.map((l, i) => (
                        <div key={i}>
                            <div className="text-[12.5px]" style={{ color: l.who === "you" ? C.soft : C.accentInk }}>
                                {l.who === "you" ? "You" : "Bastion"}
                            </div>
                            <div className={`text-[16px] leading-[1.5] ${l.who === "you" ? "font-medium" : ""}`} style={{ color: l.who === "you" ? C.ink : C.body }}>
                                {l.text}
                            </div>
                        </div>
                    ))}
                </div>
            </div>
            <div className="px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM }}>
                <button onClick={onResume} className="flex h-[52px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.talk, color: C.ink }} data-shot="talk-resume">
                    <AudioLines size={19} />
                    Resume
                </button>
            </div>
        </div>
    );
}

/** A talk with Bastion, the voice agent: the orb breathes with whoever speaks, the transcript fills in, End saves the idea. */
function LiveTalk({ onClose }: { onClose: (saved: Idea | null) => void }) {
    const phone = usePhone();
    const script = talks[0].lines;
    const [shown, setShown] = useState(1);
    const [muted, setMuted] = useState(false);
    const [seconds, setSeconds] = useState(0);
    const [saving, setSaving] = useState<Idea | null>(null);
    const body = useRef<HTMLDivElement>(null);
    useEffect(() => {
        const tick = setInterval(() => setSeconds((s) => s + 1), 1000);
        const lines = setInterval(() => setShown((n) => Math.min(script.length, n + 1)), 1700);
        return () => {
            clearInterval(tick);
            clearInterval(lines);
        };
    }, [script.length]);
    useEffect(() => {
        const el = body.current;
        if (el) el.scrollTo({ top: el.scrollHeight, behavior: "smooth" });
    }, [shown]);
    const speaking = script[Math.min(shown, script.length) - 1]?.who ?? "you";
    const done = shown >= script.length;
    const end = () => {
        if (saving) return;
        const idea = phone.addIdea({ title: "Leagues across small gyms", body: "Fill a league from several gyms when one gym is small.\nThirty to forty active members per gym.\nThe league still resets every Monday.", source: "voice" });
        setSaving(idea);
        setTimeout(() => onClose(idea), 1300);
    };
    return (
        <motion.div className="absolute inset-0 z-[95] flex flex-col" style={{ background: C.bg }} initial={{ opacity: 0, scale: 1.04 }} animate={{ opacity: 1, scale: 1 }} exit={{ opacity: 0, scale: 1.03 }} transition={{ duration: 0.28 }} data-shot="live-talk">
            <div className="flex items-center justify-between px-4" style={{ paddingTop: SAFE_TOP }}>
                <button onClick={() => onClose(null)} className="flex h-[36px] w-[36px] items-center justify-center rounded-full" style={{ background: C.fill }} aria-label="Close" data-shot="talk-close">
                    <X size={18} color={C.soft} />
                </button>
                <span className="flex items-center gap-2 text-[14px] font-medium" style={{ color: C.soft }}>
                    <span className="h-[7px] w-[7px] animate-pulse rounded-full" style={{ background: C.failed }} />
                    Talk · {Math.floor(seconds / 60)}:{String(seconds % 60).padStart(2, "0")}
                </span>
                <span className="w-[36px]" />
            </div>
            <div className="flex flex-col items-center pt-8">
                <Orb speaking={!saving && !muted && !done ? speaking : null} />
                <div className="mt-6 text-[15px] font-medium" style={{ color: C.soft }}>
                    {saving ? "Saved to Ideas" : done ? "Tap End to save the idea" : muted ? "You're muted" : speaking === "you" ? "Listening…" : `${voices[0].name} is speaking`}
                </div>
            </div>
            <div ref={body} className="mt-4 flex-1 overflow-y-auto px-6 pb-4" style={{ scrollbarWidth: "none", maskImage: "linear-gradient(transparent, #000 18%)" }}>
                <div className="flex flex-col gap-3.5 pt-10">
                    {script.slice(0, shown).map((l, i) => (
                        <motion.div key={i} initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} transition={spring}>
                            <div className="text-[12.5px]" style={{ color: l.who === "you" ? C.soft : C.accentInk }}>
                                {l.who === "you" ? "You" : "Bastion"}
                            </div>
                            <div className="text-[17px] leading-[1.45]" style={{ color: l.who === "you" ? C.ink : C.body }}>
                                {l.text}
                            </div>
                        </motion.div>
                    ))}
                    <AnimatePresence>
                        {saving && (
                            <motion.div initial={{ opacity: 0, y: 12, scale: 0.97 }} animate={{ opacity: 1, y: 0, scale: 1 }} transition={spring} className="flex items-center gap-3 rounded-[16px] p-3.5" style={{ background: C.card, boxShadow: ring() }}>
                                <span className="flex h-[34px] w-[34px] items-center justify-center rounded-full" style={{ background: C.addSoft }}>
                                    <Check size={17} color={C.add} strokeWidth={2.6} />
                                </span>
                                <span>
                                    <span className="block text-[15px] font-semibold">{saving.title}</span>
                                    <span className="block text-[13px]" style={{ color: C.soft }}>
                                        New idea, saved
                                    </span>
                                </span>
                            </motion.div>
                        )}
                    </AnimatePresence>
                </div>
            </div>
            <div className="flex items-center justify-center gap-6 px-6 pt-3" style={{ paddingBottom: SAFE_BOTTOM + 8 }}>
                <button onClick={() => setMuted((m) => !m)} className="flex h-[60px] w-[60px] items-center justify-center rounded-full" style={{ background: muted ? C.primary : C.card, color: muted ? C.onPrimary : C.ink, boxShadow: ring() }} aria-label={muted ? "Unmute" : "Mute"} data-shot="talk-mute">
                    {muted ? <MicOff size={22} /> : <Mic size={22} />}
                </button>
                <motion.button whileTap={{ scale: 0.95 }} onClick={end} className="flex h-[60px] flex-1 items-center justify-center gap-2 rounded-full text-[17px] font-semibold text-white" style={{ background: done ? C.accent : C.failed }} data-shot="talk-end">
                    {saving ? <Loader2 size={19} className="animate-spin" /> : <Square size={15} fill="#fff" />}
                    {saving ? "Saving" : "End"}
                </motion.button>
            </div>
        </motion.div>
    );
}

function Orb({ speaking }: { speaking: "you" | "bastion" | null }) {
    const bars = 5;
    return (
        <div className="relative flex h-[180px] w-[180px] items-center justify-center">
            <motion.span className="absolute inset-0 rounded-full" style={{ background: `radial-gradient(circle at 35% 30%, ${C.fileLine}, ${C.accent} 55%, ${C.accentInk})`, filter: "blur(0.5px)" }} animate={{ scale: speaking === "bastion" ? [1, 1.08, 0.98, 1.05, 1] : speaking === "you" ? [1, 1.03, 1] : 1 }} transition={{ repeat: Infinity, duration: speaking === "bastion" ? 1.4 : 2.4, ease: "easeInOut" }} />
            <motion.span className="absolute -inset-5 rounded-full" style={{ background: C.accent, opacity: 0.12 }} animate={{ scale: speaking ? [1, 1.12, 1] : 1, opacity: speaking ? [0.14, 0.05, 0.14] : 0.08 }} transition={{ repeat: Infinity, duration: 2.2 }} />
            <span className="relative flex items-center gap-[5px]">
                {Array.from({ length: bars }, (_, i) => (
                    <motion.span key={i} className="w-[6px] rounded-full bg-white/90" animate={{ height: speaking ? [10, 18 + ((i * 13) % 26), 12, 26 - ((i * 7) % 12), 10] : 8 }} transition={{ repeat: Infinity, duration: 0.9 + i * 0.12, ease: "easeInOut" }} />
                ))}
            </span>
        </div>
    );
}

// The chat -----------------------------------------------------------------------------------------------------------

function ChatView({ chatId, onMenu, onSheet, onNewChat, onPR }: { chatId: string; onMenu: () => void; onSheet: (s: Sheet) => void; onNewChat: () => void; onPR: (workspaceId: string) => void }) {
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
            <ShipBar workspace={w} onPR={() => onPR(w.id)} />
            <div className="relative z-[5] h-0">
                <span className="pointer-events-none absolute inset-x-0 top-0 h-5" style={{ background: `linear-gradient(${C.bg}, transparent)` }} />
            </div>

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

/**
 * The way to main, under the title, once there is a step to take: Create PR when the work is ready, the checks while
 * they run, Merge when the PR is ready, Merged after. While the agent builds, nothing shows.
 */
function ShipBar({ workspace: w, onPR }: { workspace: Workspace; onPR: () => void }) {
    const phone = usePhone();
    if (w.stage === "building") return null;
    const content =
        w.stage === "ready-for-pr" ? (
            <>
                <BarIcon tone="accent">
                    <GitPullRequest size={15} />
                </BarIcon>
                <BarText title="Ready for a pull request" note={`+${count(w.added)} −${count(w.removed)} · ${w.branch}`} />
                <ActionPill icon={<GitPullRequest size={14} />} label="Create PR" onClick={() => phone.createPR(w.id)} shot="bar-create-pr" tone="accent" />
            </>
        ) : w.stage === "in-review" ? (
            <>
                <BarIcon>{w.checks === "running" ? <Loader2 size={15} className="animate-spin" /> : <GitPullRequest size={15} />}</BarIcon>
                <BarText title={`PR #${w.pr} · ${w.checks === "running" ? "checks running" : "in review"}`} note={w.review ?? "The second agent is reading the diff"} />
                <ActionPill icon={<ChevronRight size={14} />} label="View" onClick={onPR} shot="bar-view-pr" />
            </>
        ) : w.stage === "ready-to-merge" ? (
            <>
                <BarIcon tone="add">
                    <Check size={15} strokeWidth={2.6} />
                </BarIcon>
                <BarText title={`PR #${w.pr} is ready to merge`} note="Checks pass · no review notes" />
                <ActionPill icon={<GitMerge size={14} />} label="Merge" onClick={onPR} shot="bar-merge" tone="add" />
            </>
        ) : (
            <>
                <BarIcon tone="merged">
                    <GitMerge size={15} />
                </BarIcon>
                <BarText title={`PR #${w.pr} merged into main`} note={`+${count(w.added)} −${count(w.removed)} · squashed`} />
                <ActionPill icon={<Archive size={14} />} label="Archive" onClick={() => phone.archive(w.id)} shot="bar-archive" />
            </>
        );
    return (
        <motion.div key={w.stage} initial={{ opacity: 0, y: -6 }} animate={{ opacity: 1, y: 0 }} transition={spring} className="relative z-10 mx-3 mb-1 flex items-center gap-2.5 rounded-[16px] py-2 pl-2.5 pr-2" style={{ background: C.card, boxShadow: `${ring()}, 0 2px 10px ${C.shadow}` }} data-shot="shipbar" data-nopan>
            {content}
        </motion.div>
    );
}

function BarIcon({ children, tone }: { children: React.ReactNode; tone?: "accent" | "add" | "merged" }) {
    const bg = tone === "accent" ? C.accentSoft : tone === "add" ? C.addSoft : tone === "merged" ? C.mergedSoft : C.sunk;
    const fg = tone === "accent" ? C.accentInk : tone === "add" ? C.add : tone === "merged" ? C.merged : C.soft;
    return (
        <span className="flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-[10px]" style={{ background: bg, color: fg }}>
            {children}
        </span>
    );
}

function BarText({ title, note }: { title: string; note: string }) {
    return (
        <span className="min-w-0 flex-1">
            <span className="block truncate text-[14px] font-semibold">{title}</span>
            <span className="block truncate text-[12px]" style={{ color: C.soft }}>
                {note}
            </span>
        </span>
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
                    <button key={idea} onClick={() => found && phone.send(found.chat.id, idea)} className="rounded-[14px] px-4 py-3 text-left text-[15px]" style={{ background: C.card, boxShadow: ring(), color: C.body }}>
                        {idea}
                    </button>
                ))}
            </div>
        </div>
    );
}

function BlockView({ block: b, onChanges }: { block: Block; onChanges: () => void }) {
    const prose = "text-[16.5px] leading-[1.6]";
    const richCode = "rounded-[6px] px-[5px] py-[1px] text-[14px] bg-[var(--d2-code)]";
    const file = "d2-file underline decoration-[var(--d2-fileLine)] decoration-[1.5px] underline-offset-[3px]";
    switch (b.kind) {
        case "user":
            return (
                <div className="flex justify-end pl-12">
                    <div className="whitespace-pre-line rounded-[20px] rounded-br-[6px] px-4 py-2.5 text-[16px] leading-[1.5]" style={{ background: C.bubble, color: C.ink }}>
                        {b.text}
                    </div>
                </div>
            );
        case "agent":
            return (
                <div className={prose} style={{ color: C.body }}>
                    <style>{`.d2-file{color:${C.accentInk};font-family:${mono};font-size:14px}`}</style>
                    <Rich text={b.text} code={richCode} bold="font-semibold text-[var(--d2-ink)]" file={file} />
                </div>
            );
        case "list":
            return (
                <ul className={`${prose} flex flex-col gap-2`} style={{ color: C.body }}>
                    {b.items.map((item) => (
                        <li key={item} className="flex gap-3">
                            <span className="mt-[11px] h-[5px] w-[5px] shrink-0 rounded-full" style={{ background: C.faint }} />
                            <span>
                                <Rich text={item} code={richCode} bold="font-semibold" file={file} />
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
                <div className="flex items-center gap-2 text-[13.5px]" style={{ color: C.needs }}>
                    <span className="relative flex h-2 w-2">
                        <span className="absolute inset-0 animate-ping rounded-full" style={{ background: C.needs, opacity: 0.5 }} />
                        <span className="relative h-2 w-2 rounded-full" style={{ background: C.needs }} />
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
                animation: "d2-shimmer 1.8s linear infinite",
                WebkitBackgroundClip: "text",
            }}
        >
            <style>{`@keyframes d2-shimmer{from{background-position:100% 0}to{background-position:-150% 0}}`}</style>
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
                                        <span className="z-[1] flex h-[28px] w-[28px] shrink-0 items-center justify-center rounded-full" style={{ background: C.bg, boxShadow: ring(1, C.lineStrong) }}>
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
        <button onClick={onOpen} className="overflow-hidden rounded-[16px] text-left" style={{ background: C.card, boxShadow: `${ring()}, 0 1px 2px ${C.shadow}` }} data-shot="changes">
            <div className="flex items-center gap-2.5 px-4 pb-2 pt-3">
                <FileDiff size={17} color={C.accent} />
                <span className="flex-1 text-[15px] font-medium">{files.length} files changed</span>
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
                            <span className="rounded-[5px] px-1.5 text-[10.5px] font-semibold uppercase tracking-wide" style={{ background: C.addSoft, color: C.add, fontFamily: "var(--font-system)" }}>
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
            style={{ background: C.card, boxShadow: `${ring()}, 0 10px 30px ${C.shadow}` }}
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
                <button onClick={() => phone.answer(chatId, approval.id, true)} className="h-[42px] flex-[1.6] rounded-[14px] text-[16px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot="allow">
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
        const onAttach = (e: Event) => {
            const what = (e as CustomEvent<string>).detail;
            setAttached((list) => [...list, what === "photo" ? "IMG_2041.jpg" : what === "camera" ? "Photo.jpg" : "standings.csv"]);
        };
        window.addEventListener("d2-attach", onAttach);
        return () => window.removeEventListener("d2-attach", onAttach);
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
        <div className="rounded-[26px] px-3 pb-2.5 pt-3" style={{ background: C.card, boxShadow: `${ring()}, 0 4px 18px ${C.shadow}` }} data-nopan>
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
                className="block w-full resize-none bg-transparent px-1.5 text-[17px] leading-[1.4] outline-none placeholder:text-[var(--d2-faint)]"
                data-shot="input"
            />
            <div className="mt-2.5 flex items-center gap-2">
                <button onClick={onPlus} className="flex h-[34px] w-[34px] items-center justify-center rounded-full" style={{ boxShadow: ring(1, C.lineStrong) }} aria-label="Add" data-shot="plus">
                    <Plus size={19} strokeWidth={2} />
                </button>
                <button onClick={onModel} className="flex h-[34px] items-center gap-1 rounded-full px-3 text-[14px]" style={{ color: C.body }} data-shot="model">
                    <span className="font-medium">{model}</span>
                    <span style={{ color: C.faint }}>· {effort}</span>
                    <ChevronDown size={14} color={C.soft} />
                </button>
                <span className="flex-1" />
                {working && !canSend ? (
                    <motion.button initial={{ scale: 0.7 }} animate={{ scale: 1 }} onClick={() => phone.stop(chatId)} className="flex h-[34px] w-[34px] items-center justify-center rounded-full" style={{ background: C.primary }} aria-label="Stop" data-shot="stop">
                        <Square size={12} style={{ fill: C.onPrimary, color: C.onPrimary }} />
                    </motion.button>
                ) : (
                    <button onClick={send} className="flex h-[34px] w-[34px] items-center justify-center rounded-full transition-colors" style={{ background: canSend ? C.accent : C.sendOff }} aria-label="Send" data-shot="send">
                        <ArrowUp size={19} strokeWidth={2.4} color="#fff" />
                    </button>
                )}
            </div>
        </div>
    );
}

function EmptyChat({ onMenu, onHome }: { onMenu: () => void; onHome: () => void }) {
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
                <button onClick={onHome} className="mt-5 h-[46px] rounded-[14px] px-5 text-[16px] font-semibold" style={{ background: C.primary, color: C.onPrimary }}>
                    Back to Home
                </button>
            </div>
        </div>
    );
}

function Card({ children, pad = true }: { children: React.ReactNode; pad?: boolean }) {
    return (
        <div className={`overflow-hidden rounded-[18px] ${pad ? "p-4" : ""}`} style={{ background: C.card, boxShadow: ring() }}>
            {children}
        </div>
    );
}
function Stat({ label, value, note }: { label: string; value: React.ReactNode; note: string }) {
    return (
        <div className="rounded-[18px] p-4" style={{ background: C.card, boxShadow: ring() }}>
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
            <span className="w-[24px] text-right tabular-nums">{value}%</span>
        </span>
    );
}

// Sheets -------------------------------------------------------------------------------------------------------------

function SheetShell({ children, onClose, terminal, tall }: { children: React.ReactNode; onClose: () => void; terminal?: boolean; tall?: boolean }) {
    useEffect(() => {
        const onKey = (e: KeyboardEvent) => {
            if (e.key === "Escape") onClose();
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [onClose]);
    return (
        <div className="absolute inset-0 z-[70]">
            <motion.div className="absolute inset-0" style={{ background: C.scrim }} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose} data-shot="sheet-scrim" />
            <motion.div
                className="absolute inset-x-0 bottom-0 flex flex-col overflow-hidden rounded-t-[30px]"
                style={{ background: terminal ? "#141413" : C.bg, top: tall ? SAFE_TOP - 6 : undefined, maxHeight: `calc(100% - ${SAFE_TOP - 6}px)`, boxShadow: `0 -10px 40px ${C.shadow}` }}
                initial={{ y: "100%" }}
                animate={{ y: 0 }}
                exit={{ y: "100%" }}
                transition={{ type: "spring", stiffness: 380, damping: 38 }}
                drag="y"
                dragConstraints={{ top: 0, bottom: 0 }}
                dragElastic={{ top: 0, bottom: 0.7 }}
                onDragEnd={(_, info) => {
                    if (info.offset.y > 110 || info.velocity.y > 600) onClose();
                }}
            >
                <div className="flex shrink-0 justify-center pb-1 pt-2">
                    <span className="h-[5px] w-[38px] rounded-full" style={{ background: terminal ? "rgba(255,255,255,0.25)" : C.lineStrong }} />
                </div>
                {children}
            </motion.div>
        </div>
    );
}

function SheetHead({ title, onClose, action, terminal }: { title: React.ReactNode; onClose?: () => void; action?: React.ReactNode; terminal?: boolean }) {
    return (
        <div className="flex h-[48px] shrink-0 items-center px-4">
            <div className="w-[70px]">
                {onClose && (
                    <button onClick={onClose} className="flex h-[32px] w-[32px] items-center justify-center rounded-full" style={{ background: terminal ? "rgba(255,255,255,0.1)" : C.hover }} aria-label="Close" data-shot="sheet-close">
                        <X size={17} color={terminal ? "#ddd" : C.soft} strokeWidth={2.2} />
                    </button>
                )}
            </div>
            <div className="flex-1 text-center text-[17px] font-semibold" style={{ color: terminal ? "#f4f2ee" : C.ink }}>
                {title}
            </div>
            <div className="flex w-[70px] justify-end">{action}</div>
        </div>
    );
}

function ChatsSheet({ workspace: w, chatId, onPick, onNew, onTerminal, onPR }: { workspace: Workspace; chatId: string; onPick: (id: string) => void; onNew: () => void; onTerminal: () => void; onPR: () => void }) {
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
            <div className="mb-3 flex flex-wrap gap-2">
                <Chip icon={<SquareTerminal size={15} />} label="Terminal" onClick={onTerminal} />
                <Chip icon={<MachineDot id={w.machine} />} label={machines[w.machine].name} />
                {w.stage !== "building" ? (
                    <Chip icon={<GitPullRequest size={15} />} label={w.pr ? `PR #${w.pr} · ${stageLabel[w.stage]}` : stageLabel[w.stage]} onClick={onPR} />
                ) : (
                    <Chip
                        icon={
                            <span className="text-[12px] tabular-nums" style={{ fontFamily: mono }}>
                                <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span>
                            </span>
                        }
                        label=""
                    />
                )}
            </div>
            <div className="overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: ring() }}>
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
                            <span className="block truncate text-[13.5px]" style={{ color: c.state === "needs-you" ? C.needs : C.soft }}>
                                {c.preview || "Empty"}
                            </span>
                        </span>
                        <span className="w-[20px]">{c.id === chatId && <Check size={18} color={C.accent} strokeWidth={2.4} />}</span>
                    </button>
                ))}
            </div>
            <button onClick={onNew} className="mt-3 flex h-[50px] items-center justify-center gap-2 rounded-[16px] text-[16px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot="new-chat">
                <SquarePen size={18} />
                New chat in this workspace
            </button>
        </div>
    );
}

function Chip({ icon, label, onClick }: { icon: React.ReactNode; label: string; onClick?: () => void }) {
    return (
        <button onClick={onClick} disabled={!onClick} className="flex h-[34px] items-center gap-1.5 rounded-full px-3 text-[13.5px] disabled:cursor-default" style={{ background: C.card, boxShadow: ring(), color: C.body }} data-shot={label ? `chip-${label.split(" ")[0].toLowerCase()}` : undefined}>
            {icon}
            {label}
        </button>
    );
}

/**
 * The pull request: what goes into main, the checks, the review, and the one button its stage allows. Merge squashes
 * the branch into main; then a small celebration, and the choice to archive the workspace or keep it.
 */
function PRSheet({ workspaceId, onClose, onArchived }: { workspaceId: string; onClose: () => void; onArchived: () => void }) {
    const phone = usePhone();
    const w = phone.workspace(workspaceId);
    const [merging, setMerging] = useState(false);
    if (!w) return null;
    const files = w.id === "ws-tie" ? 3 : Math.max(2, Math.round((w.added + w.removed) / 60));
    const checks = [
        { name: "Typecheck", state: w.checks === "failing" ? "pass" : w.checks === "running" ? "pass" : "pass" },
        { name: "Unit tests", state: w.checks === "failing" ? "fail" : w.checks === "running" ? "run" : "pass" },
        { name: "Build", state: w.checks === "running" ? "wait" : "pass" },
    ];
    const merged = w.stage === "merged";
    const merge = () => {
        setMerging(true);
        setTimeout(() => {
            phone.merge(w.id);
            setMerging(false);
        }, 900);
    };

    if (merged)
        return (
            <div className="flex flex-1 flex-col items-center px-6 text-center" style={{ paddingBottom: SAFE_BOTTOM }} data-shot="merged">
                <div className="flex flex-1 flex-col items-center justify-center">
                    <div className="relative flex h-[120px] w-[120px] items-center justify-center">
                        {Array.from({ length: 12 }, (_, i) => {
                            const a = (i / 12) * Math.PI * 2;
                            return (
                                <motion.span
                                    key={i}
                                    className="absolute h-[8px] w-[8px] rounded-full"
                                    style={{ background: [C.accent, C.add, C.merged, C.working][i % 4] }}
                                    initial={{ x: 0, y: 0, opacity: 1, scale: 0.4 }}
                                    animate={{ x: Math.cos(a) * 70, y: Math.sin(a) * 70, opacity: 0, scale: 1 }}
                                    transition={{ duration: 0.9, ease: "easeOut", delay: 0.15 }}
                                />
                            );
                        })}
                        <motion.span className="flex h-[84px] w-[84px] items-center justify-center rounded-full" style={{ background: C.merged }} initial={{ scale: 0.3 }} animate={{ scale: 1 }} transition={{ type: "spring", stiffness: 300, damping: 14 }}>
                            <GitMerge size={38} color="#fff" strokeWidth={2.2} />
                        </motion.span>
                    </div>
                    <div className="mt-5 text-[28px] leading-[1.2]" style={{ fontFamily: serif }}>
                        Merged into main
                    </div>
                    <div className="mt-2 text-[15px] leading-[1.5]" style={{ color: C.soft }}>
                        PR #{w.pr} · {w.name}
                        <br />
                        <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span> in {files} files, squashed. The branch is deleted.
                    </div>
                    <div className="mt-8 w-full rounded-[18px] p-4 text-left" style={{ background: C.card, boxShadow: ring() }}>
                        <div className="text-[16px] font-semibold">Archive this workspace?</div>
                        <div className="mt-0.5 text-[13.5px]" style={{ color: C.soft }}>
                            Its chats stay in Archived. You can restore it any time.
                        </div>
                    </div>
                </div>
                <div className="flex w-full gap-2">
                    <button onClick={onClose} className="h-[52px] flex-1 rounded-[16px] text-[16.5px] font-medium" style={{ background: C.card, boxShadow: ring() }} data-shot="merged-keep">
                        Keep
                    </button>
                    <button
                        onClick={() => {
                            phone.archive(w.id);
                            onArchived();
                        }}
                        className="flex h-[52px] flex-[1.6] items-center justify-center gap-2 rounded-[16px] text-[16.5px] font-semibold"
                        style={{ background: C.primary, color: C.onPrimary }}
                        data-shot="merged-archive"
                    >
                        <Archive size={18} />
                        Archive
                    </button>
                </div>
            </div>
        );

    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <SheetHead title={w.pr ? `Pull request #${w.pr}` : "Pull request"} onClose={onClose} />
            <div className="flex-1 overflow-y-auto px-4 pt-2" style={{ scrollbarWidth: "none" }}>
                <div className="flex items-center gap-3 px-1">
                    <ProjectBadge project={w.project} size={40} />
                    <div className="min-w-0 flex-1">
                        <div className="truncate text-[19px] font-semibold">{w.name}</div>
                        <div className="mt-0.5">
                            <StageChip stage={w.stage} />
                        </div>
                    </div>
                </div>
                <div className="mt-4 flex items-center gap-2 rounded-[14px] px-3.5 py-3 text-[13.5px]" style={{ background: C.card, boxShadow: ring(), fontFamily: mono }}>
                    <GitBranch size={14} color={C.soft} />
                    <span className="min-w-0 flex-1 truncate">{w.branch}</span>
                    <ArrowLeft size={14} color={C.faint} className="rotate-180" />
                    <span className="font-semibold">main</span>
                </div>
                <div className="mt-2 grid grid-cols-3 gap-2">
                    <MiniStat label="Files" value={String(files)} />
                    <MiniStat label="Added" value={`+${count(w.added)}`} color={C.add} />
                    <MiniStat label="Removed" value={`−${count(w.removed)}`} color={C.del} />
                </div>

                <FieldLabel>Checks</FieldLabel>
                <div className="overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: ring() }}>
                    {checks.map((c, i) => (
                        <div key={c.name} className="flex h-[48px] items-center gap-3 px-4" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}>
                            {c.state === "pass" ? <CircleCheck size={18} color={C.add} /> : c.state === "fail" ? <CircleAlert size={18} color={C.failed} /> : c.state === "run" ? <Loader2 size={18} color={C.working} className="animate-spin" /> : <span className="h-[16px] w-[16px] rounded-full" style={{ boxShadow: ring(1.5, C.faint) }} />}
                            <span className="flex-1 text-[15px]">{c.name}</span>
                            <span className="text-[13px]" style={{ color: C.soft }}>
                                {c.state === "pass" ? "Passed" : c.state === "fail" ? "Failed" : c.state === "run" ? "Running" : "Queued"}
                            </span>
                        </div>
                    ))}
                </div>

                <FieldLabel>Review</FieldLabel>
                <div className="flex gap-3 rounded-[16px] p-4" style={{ background: C.card, boxShadow: ring() }}>
                    <span className="flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-full" style={{ background: C.accentSoft }}>
                        <Bot size={16} color={C.accent} />
                    </span>
                    <div className="text-[14.5px] leading-[1.45]" style={{ color: C.body }}>
                        {w.review ?? (w.stage === "ready-to-merge" ? "Second agent: read the whole diff, nothing to change." : "The second agent reads the diff once the checks pass.")}
                    </div>
                </div>
                {w.review && (
                    <button
                        onClick={() => {
                            phone.send(w.chats[0].id, "Answer the review note on the polling interval, then push.");
                            onClose();
                        }}
                        className="mt-2 w-full rounded-[14px] py-3 text-[15px] font-medium"
                        style={{ background: C.sunk }}
                        data-shot="pr-answer-review"
                    >
                        Ask the agent to answer the review
                    </button>
                )}
            </div>
            <div className="px-4 pt-3" style={{ paddingBottom: SAFE_BOTTOM }}>
                {w.stage === "ready-to-merge" ? (
                    <>
                        <motion.button whileTap={{ scale: 0.98 }} onClick={merge} disabled={merging} className="flex h-[54px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.add, color: C.onAdd }} data-shot="pr-merge">
                            {merging ? <Loader2 size={19} className="animate-spin" /> : <GitMerge size={19} />}
                            {merging ? "Merging" : "Squash and merge"}
                        </motion.button>
                        <div className="mt-2 text-center text-[12.5px]" style={{ color: C.faint }}>
                            One commit on main · the branch is deleted after
                        </div>
                    </>
                ) : w.stage === "ready-for-pr" ? (
                    <button
                        onClick={() => {
                            phone.createPR(w.id);
                        }}
                        className="flex h-[54px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold"
                        style={{ background: C.accent, color: C.onAccent }}
                        data-shot="pr-create"
                    >
                        <GitPullRequest size={19} />
                        Create pull request
                    </button>
                ) : (
                    <button disabled className="flex h-[54px] w-full items-center justify-center gap-2 rounded-[16px] text-[16px] font-medium" style={{ background: C.sunk, color: C.soft }}>
                        <Loader2 size={17} className="animate-spin" />
                        Merge opens when the checks pass
                    </button>
                )}
            </div>
        </div>
    );
}

function MiniStat({ label, value, color }: { label: string; value: string; color?: string }) {
    return (
        <div className="rounded-[14px] px-3 py-2.5" style={{ background: C.card, boxShadow: ring() }}>
            <div className="text-[12px]" style={{ color: C.soft }}>
                {label}
            </div>
            <div className="text-[19px] font-semibold tabular-nums" style={{ color: color ?? C.ink }}>
                {value}
            </div>
        </div>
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
            <div className="mt-1 overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: ring() }}>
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
            <div className="relative flex rounded-[12px] p-[3px]" style={{ background: C.fill }}>
                {efforts.map((e) => (
                    <button key={e} onClick={() => phone.setChoice(chatId, { effort: e })} className="relative z-[1] h-[36px] flex-1 text-[13px] font-medium" data-shot={`effort-${e}`}>
                        {chat.effort === e && <motion.span layoutId="d2-effort" className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.raised, boxShadow: `0 1px 4px ${C.shadow}` }} transition={spring} />}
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
                    <button key={t.id} onClick={() => onPick(t.id)} className="flex h-[86px] flex-col items-center justify-center gap-2 rounded-[18px] text-[14px]" style={{ background: C.card, boxShadow: ring(), color: C.ink }} data-shot={`plus-${t.id}`}>
                        {t.icon}
                        {t.label}
                    </button>
                ))}
            </div>
            <div className="mt-3 overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: ring() }}>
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
            <SheetHead terminal onClose={onClose} title="Terminal" />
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
                        onClick={() => {
                            if (k === "ctrl") setCtrl((v) => !v);
                            else if (k === "esc") setTyped("");
                        }}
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
                {files.length === 0 && (
                    <div className="py-16 text-center text-[15px]" style={{ color: C.soft }}>
                        No changes in this chat yet.
                    </div>
                )}
                {files.map((f) => (
                    <div key={f.path} className="mb-2 overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: ring() }}>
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
                                            <div key={i} className="flex whitespace-pre pr-4" style={{ background: l.kind === "add" ? C.addLine : l.kind === "del" ? C.delLine : l.kind === "hunk" ? C.sunk : undefined, color: l.kind === "hunk" ? C.soft : C.body }}>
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
                    <button disabled={!ready} onClick={() => onMade(phone.newWorkspace({ name: name.trim(), project, machine, prompt: prompt.trim() }))} className="h-[32px] rounded-full px-3.5 text-[15px] font-semibold text-white disabled:opacity-35" style={{ background: C.accent }} data-shot="create">
                        Create
                    </button>
                }
            />
            <div className="flex-1 overflow-y-auto px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM, scrollbarWidth: "none" }}>
                <input autoFocus value={name} onChange={(e) => setName(e.target.value)} placeholder="What are you building?" className="w-full bg-transparent px-1 text-[26px] outline-none placeholder:text-[var(--d2-faint)]" style={{ fontFamily: serif }} data-shot="new-name" />
                <div className="mt-1 flex h-[20px] items-center gap-1.5 px-1 text-[12.5px]" style={{ color: C.faint, fontFamily: mono }}>
                    <GitBranch size={12} />
                    bern/{slug || "branch-name"}
                </div>
                <FieldLabel>Project</FieldLabel>
                <ProjectPicker value={project} onChange={setProject} />
                <FieldLabel>Runs on</FieldLabel>
                <MachinePicker value={machine} onChange={setMachine} layoutId="d2-machine" />
                <FieldLabel>First message</FieldLabel>
                <textarea value={prompt} onChange={(e) => setPrompt(e.target.value)} rows={5} placeholder="Tell the agent what to do. It starts as soon as the workspace is ready." className="w-full resize-none rounded-[16px] p-3.5 text-[16px] leading-[1.45] outline-none placeholder:text-[var(--d2-faint)]" style={{ background: C.card, boxShadow: ring() }} data-shot="new-prompt" />
                <div className="mt-2 flex items-center gap-1.5 px-1 text-[12.5px]" style={{ color: C.faint }}>
                    Opus 5.5 · High · {projectById[project].repo}
                </div>
            </div>
        </div>
    );
}

function ProjectPicker({ value, onChange }: { value: string; onChange: (id: string) => void }) {
    return (
        <div className="flex flex-wrap gap-2">
            {projects.map((p) => (
                <button key={p.id} onClick={() => onChange(p.id)} className="flex h-[40px] items-center gap-2 rounded-[12px] pl-1.5 pr-3 text-[14.5px]" style={{ background: C.card, boxShadow: ring(value === p.id ? 2 : 1, value === p.id ? C.ink : C.line) }} data-shot={`project-${p.id}`}>
                    <ProjectBadge project={p.id} size={28} />
                    {p.name}
                </button>
            ))}
        </div>
    );
}

function MachinePicker({ value, onChange, layoutId }: { value: MachineId; onChange: (id: MachineId) => void; layoutId: string }) {
    return (
        <div className="relative flex rounded-[12px] p-[3px]" style={{ background: C.fill }}>
            {(Object.keys(machines) as MachineId[]).map((id) => (
                <button key={id} onClick={() => onChange(id)} className="relative z-[1] flex h-[40px] flex-1 items-center justify-center gap-2 text-[14.5px] font-medium" data-shot={`machine-${id}`}>
                    {value === id && <motion.span layoutId={layoutId} className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.raised, boxShadow: `0 1px 4px ${C.shadow}` }} transition={spring} />}
                    <MachineDot id={id} />
                    {machines[id].name}
                </button>
            ))}
        </div>
    );
}

/** Build it: an idea or a post becomes a workspace, with the post and a note as its first message. */
function BuildItSheet({ source, onClose, onMade }: { source: BuildSource; onClose: () => void; onMade: (w: Workspace) => void }) {
    const phone = usePhone();
    const [project, setProject] = useState(source.project ?? "pitwall");
    const [agent, setAgent] = useState(agentsToPick[0]);
    const [machine, setMachine] = useState<MachineId>("home");
    const [note, setNote] = useState("");
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <SheetHead title="Build it" onClose={onClose} />
            <div className="flex-1 overflow-y-auto px-4 pt-1" style={{ scrollbarWidth: "none" }}>
                {source.preview}
                <FieldLabel>Project</FieldLabel>
                <ProjectPicker value={project} onChange={setProject} />
                <FieldLabel>Agent</FieldLabel>
                <div className="relative flex rounded-[12px] p-[3px]" style={{ background: C.fill }}>
                    {agentsToPick.map((a) => (
                        <button key={a} onClick={() => setAgent(a)} className="relative z-[1] flex h-[40px] flex-1 items-center justify-center gap-2 text-[14.5px] font-medium" data-shot={`agent-${a.split(" ")[0]}`}>
                            {agent === a && <motion.span layoutId="d2-agent" className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.raised, boxShadow: `0 1px 4px ${C.shadow}` }} transition={spring} />}
                            <Bot size={15} />
                            {a}
                        </button>
                    ))}
                </div>
                <FieldLabel>Runs on</FieldLabel>
                <MachinePicker value={machine} onChange={setMachine} layoutId="d2-build-machine" />
                <FieldLabel>Note</FieldLabel>
                <textarea value={note} onChange={(e) => setNote(e.target.value)} rows={3} placeholder="What should the agent take from it?" className="w-full resize-none rounded-[16px] p-3.5 text-[16px] leading-[1.45] outline-none placeholder:text-[var(--d2-faint)]" style={{ background: C.card, boxShadow: ring() }} data-shot="build-note" />
                <p className="mt-2 px-1 text-[12.5px] leading-[1.5]" style={{ color: C.faint }}>
                    {machines[machine].name} makes a new workspace in {projectById[project].repo}, puts the {source.from === "x" ? "post and its media" : "idea"} in its .context folder, and starts {agent} with your note.
                </p>
            </div>
            <div className="px-4 pt-3" style={{ paddingBottom: SAFE_BOTTOM }}>
                <motion.button whileTap={{ scale: 0.98 }} onClick={() => onMade(phone.buildIt({ title: source.title, from: source.from, project, agent, machine, note: note.trim() }))} className="flex h-[54px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot="build-start">
                    <Hammer size={18} />
                    Start
                </motion.button>
            </div>
        </div>
    );
}

function SettingsSheet({ at, onClose, onMachines }: { at: "top" | "voice"; onClose: () => void; onMachines: () => void }) {
    const [voice, setVoice] = useState(voices[0].id);
    const [music, setMusic] = useState(2);
    const [testing, setTesting] = useState(false);
    const [tested, setTested] = useState(false);
    const [notify, setNotify] = useState({ needs: true, failed: true, done: false, merged: true });
    const voiceRef = useRef<HTMLDivElement>(null);
    useEffect(() => {
        if (at !== "voice") return;
        const timer = setTimeout(() => {
            voiceRef.current?.scrollIntoView({ block: "start", behavior: "smooth" });
        }, 350);
        return () => clearTimeout(timer);
    }, [at]);
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <SheetHead
                title="Settings"
                action={
                    <button onClick={onClose} className="text-[16px] font-semibold" style={{ color: C.accent }} data-shot="settings-done">
                        Done
                    </button>
                }
            />
            <div className="flex-1 overflow-y-auto px-4 pt-1" style={{ paddingBottom: SAFE_BOTTOM + 10, scrollbarWidth: "none" }}>
                <div className="flex items-center gap-3 px-1 pb-2">
                    <span className="flex h-[50px] w-[50px] items-center justify-center rounded-full text-[20px] font-semibold text-white" style={{ background: C.accent }}>
                        M
                    </span>
                    <div>
                        <div className="text-[19px] font-semibold">Marc</div>
                        <div className="text-[13px]" style={{ color: C.soft }}>
                            Personal · 2 Macs · this iPhone
                        </div>
                    </div>
                </div>

                <FieldLabel>Claude accounts</FieldLabel>
                <Card>
                    {accounts.map((a, i) => (
                        <div key={a.name} className={i ? "mt-4 border-t pt-4" : ""} style={{ borderColor: C.line }}>
                            <div className="flex items-baseline justify-between">
                                <span className="flex items-center gap-2 text-[15px] font-medium">
                                    {a.name}
                                    {i === 0 && (
                                        <span className="rounded-full px-1.5 text-[11px] font-semibold" style={{ background: C.accentSoft, color: C.accentInk }}>
                                            In use
                                        </span>
                                    )}
                                </span>
                                <span className="text-[12.5px]" style={{ color: C.soft }}>
                                    {a.org} · {a.plan}
                                </span>
                            </div>
                            <Meter label="5-hour window" value={a.fiveHour} note={`resets ${a.fiveHourReset}`} />
                            <Meter label="This week" value={a.week} note={`resets ${a.weekReset}`} />
                        </div>
                    ))}
                </Card>

                <div ref={voiceRef}>
                    <FieldLabel>Voice</FieldLabel>
                </div>
                <div className="overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: ring() }}>
                    {voices.map((v, i) => (
                        <button key={v.id} onClick={() => setVoice(v.id)} className="flex w-full items-center gap-3 px-4 py-2.5 text-left" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }} data-shot={`voice-${v.id}`}>
                            <span className="flex-1">
                                <span className="block text-[15.5px] font-medium">{v.name}</span>
                                <span className="block text-[12.5px]" style={{ color: C.soft }}>
                                    {v.note}
                                </span>
                            </span>
                            {voice === v.id && <Check size={18} color={C.accent} strokeWidth={2.4} />}
                        </button>
                    ))}
                </div>
                <div className="mb-2 mt-4 px-1 text-[13px]" style={{ color: C.soft }}>
                    Your music while talking
                </div>
                <div className="relative flex rounded-[12px] p-[3px]" style={{ background: C.fill }}>
                    {musicSteps.map((m, i) => (
                        <button key={m} onClick={() => setMusic(i)} className="relative z-[1] h-[36px] flex-1 text-[12px] font-medium" data-shot={`music-${i}`}>
                            {music === i && <motion.span layoutId="d2-music" className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.raised, boxShadow: `0 1px 4px ${C.shadow}` }} transition={spring} />}
                            {["Keep", "A little", "More", "A lot"][i]}
                        </button>
                    ))}
                </div>
                <p className="mt-2 px-1 text-[12.5px]" style={{ color: C.faint }}>
                    {musicSteps[music]}, only while you or {voices.find((v) => v.id === voice)?.name} speak.
                </p>

                <div className="mb-2 mt-6 flex items-center justify-between px-1">
                    <span className="text-[13px] font-medium" style={{ color: C.soft }}>
                        Network · from charlot
                    </span>
                    <button
                        onClick={() => {
                            setTesting(true);
                            setTimeout(() => {
                                setTesting(false);
                                setTested(true);
                            }, 1800);
                        }}
                        className="flex h-[28px] items-center gap-1.5 rounded-full px-3 text-[13px] font-semibold"
                        style={{ background: C.card, boxShadow: ring() }}
                        data-shot="network-test"
                    >
                        {testing ? <Loader2 size={13} className="animate-spin" /> : <Wifi size={13} />}
                        {testing ? "Testing" : "Test all"}
                    </button>
                </div>
                <div className="overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: ring() }}>
                    {network.map((d, i) => (
                        <div key={d.name} className="flex items-center gap-3 px-4 py-2.5" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined, opacity: "offline" in d ? 0.5 : 1 }}>
                            <span className="flex h-[32px] w-[32px] items-center justify-center rounded-[9px]" style={{ background: C.sunk }}>
                                {d.kind === "phone" ? <Smartphone size={16} color={C.soft} /> : <Laptop size={16} color={C.soft} />}
                            </span>
                            <span className="min-w-0 flex-1">
                                <span className="block truncate text-[14.5px] font-medium">{d.name}</span>
                                <span className="block truncate text-[12px]" style={{ color: C.soft }}>
                                    {d.state}
                                </span>
                            </span>
                            {d.down && (
                                <span className="text-right text-[12px] tabular-nums" style={{ color: tested ? C.add : C.body }}>
                                    ↓ {d.down}
                                    <br />↑ {d.up} Mb/s
                                </span>
                            )}
                        </div>
                    ))}
                </div>

                <FieldLabel>Notifications</FieldLabel>
                <div className="overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: ring() }}>
                    {(
                        [
                            ["needs", "An agent needs you"],
                            ["failed", "An agent stopped or failed"],
                            ["done", "An agent finished"],
                            ["merged", "A pull request merged"],
                        ] as const
                    ).map(([k, label], i) => (
                        <button key={k} onClick={() => setNotify((n) => ({ ...n, [k]: !n[k] }))} className="flex h-[50px] w-full items-center px-4 text-left" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }} data-shot={`notify-${k}`}>
                            <span className="flex-1 text-[15.5px]">{label}</span>
                            <Toggle on={notify[k]} />
                        </button>
                    ))}
                </div>

                <button onClick={onMachines} className="mt-4 flex h-[52px] w-full items-center gap-3 rounded-[16px] px-4 text-left" style={{ background: C.card, boxShadow: ring() }} data-shot="settings-machines">
                    <Monitor size={18} color={C.soft} />
                    <span className="flex-1 text-[15.5px]">Macs and this iPhone</span>
                    <ChevronRight size={16} color={C.faint} />
                </button>
            </div>
        </div>
    );
}

function Toggle({ on }: { on: boolean }) {
    return (
        <span className="relative h-[31px] w-[51px] rounded-full transition-colors" style={{ background: on ? C.add : C.lineStrong }}>
            <motion.span className="absolute top-[2px] h-[27px] w-[27px] rounded-full bg-white" style={{ boxShadow: "0 2px 4px rgba(0,0,0,0.2)" }} animate={{ left: on ? 22 : 2 }} transition={spring} />
        </span>
    );
}

function MachinesSheet({ onClose }: { onClose: () => void }) {
    const phone = usePhone();
    return (
        <div className="flex flex-col px-4" style={{ paddingBottom: SAFE_BOTTOM }}>
            <SheetHead
                title="Machines"
                action={
                    <button onClick={onClose} className="text-[16px] font-semibold" style={{ color: C.accent }} data-shot="machines-done">
                        Done
                    </button>
                }
            />
            <FieldLabel>Macs</FieldLabel>
            <div className="overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: ring() }}>
                {(Object.keys(machines) as MachineId[]).map((id, i) => {
                    const m = machines[id];
                    const mine = phone.active.filter((w) => w.machine === id);
                    const needs = mine.filter((w) => w.state === "needs-you").length;
                    return (
                        <div key={id} className="flex items-start gap-3 px-4 py-3.5" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}>
                            <span className="flex h-[40px] w-[40px] shrink-0 items-center justify-center rounded-[11px]" style={{ background: `${m.color}22` }}>
                                <Monitor size={20} color={m.color} />
                            </span>
                            <div className="min-w-0 flex-1">
                                <div className="text-[16px] font-semibold">{m.name}</div>
                                <div className="flex items-center gap-1.5 text-[13px]">
                                    <span className="h-[6px] w-[6px] rounded-full" style={{ background: C.add }} />
                                    <span style={{ color: C.add }}>Connected</span>
                                    <span style={{ color: C.faint }}>· {id === "home" ? "home-mac" : "work-mac"}</span>
                                </div>
                                <div className="mt-0.5 text-[13px]" style={{ color: C.soft }}>
                                    {mine.length} workspaces · {mine.filter((w) => w.state === "working").length} working{needs ? ` · ${needs} needs you` : ""}
                                </div>
                                <div className="mt-2.5 flex flex-col gap-1.5">
                                    <MiniBar label="CPU" value={m.cpu} />
                                    <MiniBar label="RAM" value={m.memory} />
                                </div>
                            </div>
                        </div>
                    );
                })}
            </div>
            <FieldLabel>Phones</FieldLabel>
            <div className="flex items-center gap-3 rounded-[16px] px-4 py-3.5" style={{ background: C.card, boxShadow: ring() }}>
                <span className="flex h-[40px] w-[40px] items-center justify-center rounded-[11px]" style={{ background: C.sunk }}>
                    <Smartphone size={20} color={C.soft} />
                </span>
                <div>
                    <div className="text-[16px] font-semibold">This iPhone</div>
                    <div className="text-[13px]" style={{ color: C.soft }}>
                        Screen only · work runs on your Macs
                    </div>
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
        <button onClick={onClick} className="flex h-[44px] w-[44px] shrink-0 items-center justify-center rounded-full transition-opacity active:opacity-60" aria-label={label} data-shot={shot} style={{ color: C.ink }}>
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

function ProjectBadge({ project, size, state, muted, ringColor = C.drawer }: { project: string; size: number; state?: AgentState; muted?: boolean; ringColor?: string }) {
    const p = projectById[project];
    return (
        <span className="relative block shrink-0" style={{ width: size, height: size }}>
            <span className="flex h-full w-full items-center justify-center font-semibold text-white" style={{ borderRadius: size * 0.3, background: muted ? C.muted : p.color, fontSize: size * 0.46, boxShadow: "inset 0 -1px 0 rgba(0,0,0,0.12)" }}>
                {p.letter}
            </span>
            {state && state !== "idle" && (
                <span className="absolute -bottom-[3px] -right-[3px] flex rounded-full p-[2px]" style={{ background: ringColor }}>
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
        <span className="relative flex h-[34px] w-[34px] shrink-0 items-center justify-center">
            <svg width="34" height="34" viewBox="0 0 34 34" className="-rotate-90">
                <circle cx="17" cy="17" r={r} fill="none" stroke={C.lineStrong} strokeWidth="3" />
                <circle cx="17" cy="17" r={r} fill="none" stroke={C.accent} strokeWidth="3" strokeDasharray={c} strokeDashoffset={c * (1 - value / 100)} strokeLinecap="round" />
            </svg>
            <span className="absolute text-[9.5px] font-semibold tabular-nums" style={{ color: C.body }}>
                {value}%
            </span>
        </span>
    );
}
