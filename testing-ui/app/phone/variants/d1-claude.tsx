"use client";

// D1 "Claude": the Drawer design, complete. Chat first, as the Claude and ChatGPT apps are: the app opens in the last
// chat, and every place lives in a drawer on the left that pushes the chat aside (Dashboard, Needs you, Ideas, the
// workspaces, the account and the Macs). The chats of a workspace are a sheet under its title, an approval docks
// above the composer, and the next step to main (Create PR, Merge, Archive) docks there too. Light and dark.

import { AnimatePresence, animate, motion, useMotionValue, useScroll, useTransform, type PanInfo } from "framer-motion";
import {
    Archive,
    ArchiveRestore,
    ArrowUp,
    AudioLines,
    BadgeCheck,
    Bell,
    Bot,
    Camera,
    Check,
    ChevronDown,
    ChevronLeft,
    ChevronRight,
    CircleAlert,
    CircleCheck,
    ExternalLink,
    GitMerge,
    Hammer,
    Hand,
    Keyboard,
    Laptop,
    Lightbulb,
    Link2,
    LoaderCircle,
    Mic,
    MicOff,
    Monitor,
    Moon,
    PhoneOff,
    Play,
    RotateCw,
    Share,
    Smartphone,
    Sparkles,
    Sun,
    Trash2,
    Volume2,
    Wifi,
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
    agentsToPick,
    machines,
    models,
    musicSteps,
    network,
    projectById,
    projects,
    stageLabel,
    stageOrder,
    talks,
    terminalKeys,
    terminalLines,
    terminalTabs,
    today,
    voices,
    xPosts,
    type AgentState,
    type Idea,
    type Stage,
    type XPost,
    type Approval,
    type Block,
    type ChangedFile,
    type MachineId,
    type ToolKind,
    type Workspace,
} from "../data";
import { Rich, SAFE_BOTTOM, SAFE_TOP, SwipeRow, useDark } from "../kit";
import { usePhone } from "../state";
import type { PhoneMeta } from "./index";

export const meta: PhoneMeta = {
    id: "d1",
    name: "Claude",
    inspiredBy: "The Drawer, complete: Claude and ChatGPT for iPhone",
    idea: "The Drawer you picked, with nothing missing. It opens in the chat you left; the drawer holds Dashboard, Needs you, Ideas and every workspace, and the account and Macs at its foot. When the work is done, one bar above the keyboard takes it to main: Create PR, then Merge, then Archive.",
    tryThis: [
        "Open Group image sizes from the drawer, tap Create PR, wait for the checks, then Merge",
        "After the merge, Archive the workspace from the celebration (or Keep it)",
        "Needs you: Allow the command, or merge Admin charts, without opening a chat",
        "Ideas: tap Talk, let Bastion speak, then End to save an idea",
        "Open an idea or an X post and tap Build it: pick the project, agent and Mac",
        "Tap Marc at the foot of the drawer for usage, voice and network; switch to Dark",
    ],
    light: "#FAF9F5",
    dark: "#262624",
};

// Claude's warm paper, its greys and its terracotta, and the same in Claude's dark: warm charcoal and off-white.
const LIGHT = {
    bg: "#FAF9F5",
    drawer: "#F1EEE6",
    card: "#FFFFFF",
    sunk: "#F0EDE5",
    ink: "#1F1E1B",
    onInk: "#FFFFFF",
    body: "#3D3A35",
    soft: "#74706A",
    faint: "#A9A49B",
    line: "rgba(31,30,27,0.08)",
    lineStrong: "rgba(31,30,27,0.14)",
    hover: "rgba(31,30,27,0.07)",
    field: "rgba(31,30,27,0.06)",
    accent: "#C96442",
    accentSoft: "#F5E6DE",
    accentLine: "#E3B9A6",
    add: "#2F8F55",
    del: "#C2453A",
    addWash: "#E8F4EC",
    delWash: "#FBE9E6",
    failWash: "#F8E1DE",
    bubble: "#ECE7DD",
    code: "#EEEAE1",
    sendOff: "#E6E2D9",
    barOff: "#E4DFD4",
    mutedBadge: "#C9C4BA",
    placeholder: "#A9A49B",
    scrim: "rgba(31,30,27,0.35)",
    glass: "rgba(241,238,230,0.55)",
    menu: "rgba(255,255,255,0.94)",
    toast: "#2A2925",
    sand: "#E9DCC2",
    sandInk: "#3B3226",
    shadow: "rgba(31,30,27,0.10)",
    merged: "#8250DF",
};
const DARK: typeof LIGHT = {
    bg: "#262624",
    drawer: "#1C1B19",
    card: "#30302E",
    sunk: "#1F1E1C",
    ink: "#F5F3EE",
    onInk: "#1F1E1C",
    body: "#DEDAD2",
    soft: "#A29E96",
    faint: "#6F6B64",
    line: "rgba(245,243,238,0.08)",
    lineStrong: "rgba(245,243,238,0.14)",
    hover: "rgba(245,243,238,0.07)",
    field: "rgba(245,243,238,0.07)",
    accent: "#D97757",
    accentSoft: "rgba(217,119,87,0.16)",
    accentLine: "rgba(217,119,87,0.5)",
    add: "#5FBF83",
    del: "#EC7B6D",
    addWash: "rgba(95,191,131,0.14)",
    delWash: "rgba(236,123,109,0.14)",
    failWash: "rgba(236,123,109,0.16)",
    bubble: "#141413",
    code: "rgba(245,243,238,0.08)",
    sendOff: "#3D3C39",
    barOff: "#3A3936",
    mutedBadge: "#4A4844",
    placeholder: "#77736B",
    scrim: "rgba(0,0,0,0.5)",
    glass: "rgba(20,20,19,0.55)",
    menu: "rgba(48,48,46,0.96)",
    toast: "#3B3A37",
    sand: "#4A4033",
    sandInk: "#F2E6CF",
    shadow: "rgba(0,0,0,0.35)",
    merged: "#A57FF0",
};
// ponytail: one palette object, filled from LIGHT or DARK at the top of each render of Design (every part renders
// under it), so the 60-odd parts read `C.x` as before instead of each taking a prop or a hook.
const C = { ...LIGHT };
const DOT_LIGHT: Record<AgentState, string> = { "needs-you": "#D9622B", failed: "#C9433A", working: "#D49A1A", unread: "#3A78DC", idle: "#C3BEB4" };
const DOT_DARK: Record<AgentState, string> = { "needs-you": "#E8834F", failed: "#EC7B6D", working: "#E3B040", unread: "#6FA3F5", idle: "#5E5B55" };
const dot = { ...DOT_LIGHT };
const spring = { type: "spring" as const, stiffness: 420, damping: 40 };
const DRAWER = 322;
const serif = "var(--font-new-york)";
const mono = "var(--font-sf-mono)";

type Sheet = null | "chats" | "plus" | "model" | "terminal" | "new" | "changes" | "pr" | "build" | "settings" | "machines";
/** The main area: a chat, one of the places of the drawer, or a page pushed from Ideas. */
type Page =
    | { kind: "chat" }
    | { kind: "dashboard" }
    | { kind: "needs" }
    | { kind: "ideas"; tab?: IdeasTab }
    | { kind: "idea"; id: string }
    | { kind: "post"; id: string }
    | { kind: "talk"; id: string };
type IdeasTab = "ideas" | "talks" | "asks";
/** What Build it starts from: an idea or a post. */
type BuildFrom = { from: "idea" | "x"; title: string; text: string; ask: string; avatar?: string; name?: string };

export default function Design() {
    const isDark = useDark();
    Object.assign(C, isDark ? DARK : LIGHT);
    Object.assign(dot, isDark ? DOT_DARK : DOT_LIGHT);
    const phone = usePhone();
    const [chatId, setChatId] = useState("c-rule");
    const [page, setPage] = useState<Page>({ kind: "chat" });
    const [sheet, setSheet] = useState<Sheet>(null);
    const [menuFor, setMenuFor] = useState<string | null>(null);
    const [prFor, setPrFor] = useState<string | null>(null);
    const [buildFrom, setBuildFrom] = useState<BuildFrom | null>(null);
    const [settingsView, setSettingsView] = useState<SettingsView>("main");
    const [talk, setTalk] = useState<string | null>(null);
    const [voice, setVoice] = useState({ voice: "emma", music: 2 });
    const x = useMotionValue(0);
    const [drawerOpen, setDrawerOpen] = useState(false);

    const openDrawer = (open: boolean) => {
        setDrawerOpen(open);
        animate(x, open ? DRAWER : 0, spring);
    };
    const go = (next: Page) => {
        setPage(next);
        openDrawer(false);
    };
    const openChat = (id: string) => {
        setChatId(id);
        go({ kind: "chat" });
    };
    const openPR = (workspaceId: string) => {
        setPrFor(workspaceId);
        setSheet("pr");
    };
    const openSettings = (view: SettingsView = "main") => {
        setSettingsView(view);
        setSheet("settings");
    };
    const build = (from: BuildFrom) => {
        setBuildFrom(from);
        setSheet("build");
    };
    const current = phone.chatOf(chatId);
    const ideaBack = () => setPage({ kind: "ideas" });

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

    const dim = useTransform(x, [0, DRAWER], [0, isDark ? 0.5 : 0.32]);
    const radius = useTransform(x, [0, DRAWER], [0, 28]);
    const drawerShift = useTransform(x, [0, DRAWER], [-60, 0]);
    const pushed = page.kind === "idea" || page.kind === "post" || page.kind === "talk";

    const main = (() => {
        switch (page.kind) {
            case "dashboard":
                return <Dashboard onMenu={() => openDrawer(true)} onChat={openChat} onPR={openPR} onSettings={() => openSettings()} />;
            case "needs":
                return <NeedsPage onMenu={() => openDrawer(true)} onChat={openChat} onPR={openPR} />;
            case "ideas":
                return (
                    <IdeasPage
                        tab={page.tab ?? "ideas"}
                        onTab={(tab) => setPage({ kind: "ideas", tab })}
                        onMenu={() => openDrawer(true)}
                        onOpen={(next) => setPage(next)}
                        onTalk={() => setTalk(talks[0].id)}
                        onVoice={() => openSettings("voice")}
                        voice={voice}
                        onBuild={build}
                        onChat={openChat}
                    />
                );
            case "idea":
                return <IdeaPage id={page.id} onBack={ideaBack} onTalk={(id) => setPage({ kind: "talk", id })} onBuild={build} />;
            case "post":
                return <PostPage id={page.id} onBack={ideaBack} onBuild={build} />;
            case "talk":
                return <TalkPage id={page.id} onBack={() => setPage({ kind: "ideas", tab: "talks" })} onResume={() => setTalk(page.id)} />;
            default:
                return current ? (
                    <ChatView
                        key={chatId}
                        chatId={chatId}
                        onMenu={() => openDrawer(true)}
                        onSheet={(s) => (s === "pr" ? openPR(current.workspace.id) : setSheet(s))}
                        onNewChat={() => setChatId(phone.newChat(current.workspace.id).id)}
                        onArchived={() => go({ kind: "dashboard" })}
                    />
                ) : (
                    <EmptyChat onMenu={() => openDrawer(true)} onNew={() => setSheet("new")} />
                );
        }
    })();
    const pageKey = page.kind === "chat" ? `chat-${chatId}` : page.kind === "idea" || page.kind === "post" || page.kind === "talk" ? `${page.kind}-${page.id}` : page.kind;

    return (
        <div
            className="relative h-full w-full overflow-hidden"
            style={{ background: C.drawer, color: C.ink, colorScheme: isDark ? "dark" : "light", ["--d1-ph" as string]: C.placeholder, ["--d1-press" as string]: C.hover, ["--d1-code" as string]: C.code, ["--d1-ink" as string]: C.ink, ["--d1-accent-line" as string]: C.accentLine }}
        >
            <motion.div className="absolute inset-y-0 left-0" style={{ width: DRAWER, x: drawerShift }}>
                <Drawer
                    currentChat={chatId}
                    page={page.kind}
                    onChat={openChat}
                    onPlace={(kind) => go(kind === "ideas" ? { kind: "ideas" } : { kind })}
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
                <AnimatePresence initial={false} mode="popLayout">
                    <motion.div
                        key={pageKey}
                        className="absolute inset-0"
                        style={{ background: C.bg }}
                        initial={pushed ? { x: 70, opacity: 0 } : { opacity: 0 }}
                        animate={{ x: 0, opacity: 1 }}
                        exit={{ opacity: 0 }}
                        transition={{ type: "spring", stiffness: 420, damping: 42, opacity: { duration: 0.16 } }}
                    >
                        {main}
                    </motion.div>
                </AnimatePresence>
                <motion.div
                    className="absolute inset-0 z-40"
                    style={{ background: "#0E0E0D", opacity: dim, pointerEvents: drawerOpen ? "auto" : "none" }}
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
                            onPR={() => openPR(current.workspace.id)}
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
                {sheet === "pr" && prFor && (
                    <SheetShell key="pr" onClose={() => setSheet(null)}>
                        <PRSheet
                            workspaceId={prFor}
                            onClose={() => setSheet(null)}
                            onArchive={() => {
                                phone.archive(prFor);
                                setSheet(null);
                                if (current?.workspace.id === prFor && page.kind === "chat") go({ kind: "dashboard" });
                            }}
                        />
                    </SheetShell>
                )}
                {sheet === "build" && buildFrom && (
                    <SheetShell key="build" onClose={() => setSheet(null)} tall>
                        <BuildSheet
                            source={buildFrom}
                            onClose={() => setSheet(null)}
                            onMade={(w) => {
                                setSheet(null);
                                openChat(w.chats[0].id);
                            }}
                        />
                    </SheetShell>
                )}
                {sheet === "settings" && (
                    <SheetShell key="settings" onClose={() => setSheet(null)} tall>
                        <SettingsSheet view={settingsView} onView={setSettingsView} voice={voice} onVoice={setVoice} onClose={() => setSheet(null)} onMachines={() => setSheet("machines")} />
                    </SheetShell>
                )}
                {sheet === "machines" && (
                    <SheetShell key="machines" onClose={() => setSheet(null)}>
                        <MachinesSheet onClose={() => setSheet(null)} />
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
                        onPR={() => {
                            const id = menuFor;
                            setMenuFor(null);
                            openPR(id);
                        }}
                    />
                )}
            </AnimatePresence>

            <AnimatePresence>
                {talk && (
                    <TalkOverlay
                        key="talk"
                        talkId={talk}
                        voiceName={voices.find((v) => v.id === voice.voice)?.name ?? "Emma"}
                        onClose={() => setTalk(null)}
                        onOpenIdea={(id) => {
                            setTalk(null);
                            go({ kind: "idea", id });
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
    onPlace,
    onNew,
    onMenu,
    onSettings,
    onMachines,
}: {
    currentChat: string;
    page: Page["kind"];
    onChat: (id: string) => void;
    onPlace: (kind: "dashboard" | "needs" | "ideas") => void;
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
                <label className="flex h-[40px] items-center gap-2 rounded-[12px] px-3" style={{ background: C.field }}>
                    <Search size={17} color={C.soft} strokeWidth={2} />
                    <input
                        value={query}
                        onChange={(e) => setQuery(e.target.value)}
                        placeholder="Search workspaces and chats"
                        className="min-w-0 flex-1 bg-transparent text-[16px] outline-none placeholder:text-[var(--d1-ph)]"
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
                    <DrawerAction icon={<LayoutDashboard size={19} strokeWidth={1.8} />} label="Dashboard" active={page === "dashboard"} onClick={() => onPlace("dashboard")} shot="drawer-dashboard" />
                    <DrawerAction icon={<Hand size={19} strokeWidth={1.8} />} label="Needs you" active={page === "needs"} onClick={() => onPlace("needs")} shot="drawer-needs" badge={waitingCount(phone) || undefined} />
                    <DrawerAction
                        icon={<Lightbulb size={19} strokeWidth={1.8} />}
                        label="Ideas"
                        active={page === "ideas" || page === "idea" || page === "post" || page === "talk"}
                        onClick={() => onPlace("ideas")}
                        shot="drawer-ideas"
                        note={phone.ideas.some((i) => i.pending) ? "1 not sent" : undefined}
                    />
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

            <div className="mx-3 flex items-center gap-1 border-t pt-2" style={{ borderColor: C.line, marginBottom: SAFE_BOTTOM - 8 }}>
                <button onClick={onSettings} className="flex min-w-0 flex-1 items-center gap-3 rounded-[12px] px-2 py-1.5 text-left active:bg-[var(--d1-press)]" data-shot="drawer-account">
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
                <button onClick={onMachines} className="relative flex h-[44px] w-[44px] shrink-0 items-center justify-center rounded-full active:bg-[var(--d1-press)]" aria-label="Machines" data-shot="drawer-machines">
                    <Monitor size={20} strokeWidth={1.8} color={C.soft} />
                    <span className="absolute bottom-[9px] right-[8px] flex gap-[2px] rounded-full p-[2px]" style={{ background: C.drawer }}>
                        {(Object.keys(machines) as MachineId[]).map((id) => (
                            <span key={id} className="h-[5px] w-[5px] rounded-full" style={{ background: machines[id].online ? machines[id].color : C.faint }} />
                        ))}
                    </span>
                </button>
            </div>
        </div>
    );
}

function DrawerAction({ icon, label, active, onClick, shot, badge, note }: { icon: React.ReactNode; label: string; active?: boolean; onClick: () => void; shot: string; badge?: number; note?: string }) {
    return (
        <button onClick={onClick} className="flex h-[44px] items-center gap-3 rounded-[12px] px-3 text-left transition-colors active:bg-[var(--d1-press)]" style={{ background: active ? C.hover : undefined }} data-shot={shot}>
            <span style={{ color: C.ink }}>{icon}</span>
            <span className="flex-1 text-[16px] font-medium">{label}</span>
            {note && (
                <span className="text-[12.5px]" style={{ color: C.accent }}>
                    {note}
                </span>
            )}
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
                    style={{ background: holds ? C.hover : C.drawer }}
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
                        {(w.state === "idle" || w.state === "unread") && w.stage !== "building" ? (
                            <StageLine workspace={w} />
                        ) : (
                            <div className="truncate text-[13px]" style={{ color: w.state === "needs-you" ? dot["needs-you"] : w.state === "failed" ? dot.failed : C.soft }}>
                                {w.state === "working" ? <Shimmer text={w.detail} /> : w.detail}
                            </div>
                        )}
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
                                        style={{ background: on ? C.hover : undefined }}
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

function ContextMenu({ workspaceId, onClose, onTerminal, onPR }: { workspaceId: string; onClose: () => void; onTerminal: () => void; onPR: () => void }) {
    const phone = usePhone();
    const w = phone.workspace(workspaceId);
    if (!w) return null;
    const hasUnread = w.chats.some((c) => c.state === "unread");
    const items = [
        { id: "pin", label: w.pinned ? "Unpin" : "Pin", icon: w.pinned ? <PinOff size={18} /> : <Pin size={18} />, run: () => phone.togglePin(w.id) },
        { id: "read", label: "Mark as read", icon: <MailOpen size={18} />, run: () => phone.markRead(w.id), off: !hasUnread },
        { id: "terminal", label: "Open terminal", icon: <SquareTerminal size={18} />, run: onTerminal },
        { id: "pr", label: prAction(w), icon: <GitPullRequest size={18} />, run: onPR },
        { id: "archive", label: "Archive", icon: <Archive size={18} />, run: () => phone.archive(w.id), danger: true },
    ];
    return (
        <motion.div className="absolute inset-0 z-[80] flex flex-col justify-center px-5" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose}>
            <div className="absolute inset-0" style={{ background: C.glass, backdropFilter: "blur(18px) saturate(1.2)", WebkitBackdropFilter: "blur(18px)" }} />
            <motion.div className="relative" initial={{ scale: 0.94, y: 8 }} animate={{ scale: 1, y: 0 }} exit={{ scale: 0.96, opacity: 0 }} transition={spring} onClick={(e) => e.stopPropagation()}>
                <div className="rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 18px 50px ${C.shadow}` }}>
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
                <div className="mt-2.5 w-[250px] overflow-hidden rounded-[14px]" style={{ background: C.menu, boxShadow: `0 18px 50px ${C.shadow}` }}>
                    {items.map((item, i) => (
                        <button
                            key={item.id}
                            disabled={item.off}
                            onClick={() => {
                                item.run();
                                if (item.id !== "terminal" && item.id !== "pr") onClose();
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
                    style={{ bottom: SAFE_BOTTOM + 10, background: C.toast, boxShadow: "0 12px 30px rgba(0,0,0,0.25)" }}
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

function ChatView({ chatId, onMenu, onSheet, onNewChat, onArchived }: { chatId: string; onMenu: () => void; onSheet: (s: Sheet) => void; onNewChat: () => void; onArchived: () => void }) {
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
                <span className="pointer-events-none absolute inset-x-0 top-full h-5" style={{ background: `linear-gradient(${C.bg}, ${C.bg}00)` }} />
                <IconButton onClick={onMenu} label="Open the drawer" shot="menu">
                    <Menu size={22} strokeWidth={1.9} />
                </IconButton>
                <button onClick={() => onSheet("chats")} className="flex min-w-0 flex-1 flex-col items-center px-1" data-shot="title">
                    <span className="flex max-w-full items-center gap-1.5">
                        <span className="truncate text-[16px] font-semibold">{w.name}</span>
                        {w.stage !== "building" && <StageChip stage={w.stage} />}
                    </span>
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
                <AnimatePresence mode="popLayout">
                    {waiting ? (
                        <DockedApproval key={waiting.approval.id} chatId={chatId} approval={waiting.approval} />
                    ) : (
                        w.stage !== "building" && (
                            <ShipBar
                                key={`ship-${w.stage}`}
                                workspace={w}
                                onOpen={() => onSheet("pr")}
                                onArchive={() => {
                                    phone.archive(w.id);
                                    onArchived();
                                }}
                            />
                        )
                    )}
                </AnimatePresence>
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
                    <div className="rounded-[20px] rounded-br-[6px] px-4 py-2.5 text-[16px] leading-[1.5]" style={{ background: C.bubble, color: C.ink }}>
                        {b.text}
                    </div>
                </div>
            );
        case "agent":
            return (
                <div className={`${prose} [&_code]:bg-[var(--d1-code)]`} style={{ color: C.body, fontFamily: "var(--font-system)" }}>
                    <style>{`.p2-file{color:${C.accent};font-family:${mono};font-size:14px}`}</style>
                    <Rich text={b.text} code={`${richCode} bg-[var(--d1-code)]`} bold="font-semibold text-[var(--d1-ink)]" file="p2-file underline decoration-[var(--d1-accent-line)] decoration-[1.5px] underline-offset-[3px]" />
                </div>
            );
        case "list":
            return (
                <ul className={`${prose} flex flex-col gap-2`} style={{ color: C.body }}>
                    {b.items.map((item) => (
                        <li key={item} className="flex gap-3">
                            <span className="mt-[11px] h-[5px] w-[5px] shrink-0 rounded-full" style={{ background: C.faint }} />
                            <span className="[&_code]:bg-[var(--d1-code)]">
                                <Rich text={item} code={`${richCode} bg-[var(--d1-code)]`} bold="font-semibold" file="p2-file underline decoration-[var(--d1-accent-line)] decoration-[1.5px] underline-offset-[3px]" />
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
                            <span className="rounded-[5px] px-1.5 text-[10.5px] font-semibold uppercase tracking-wide" style={{ background: C.addWash, color: C.add, fontFamily: "var(--font-system)" }}>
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
                <button onClick={() => phone.answer(chatId, approval.id, true)} className="h-[42px] flex-[1.6] rounded-[14px] text-[16px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot="allow">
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
                className="block w-full resize-none bg-transparent px-1.5 text-[17px] leading-[1.4] outline-none placeholder:text-[var(--d1-ph)]"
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
                        <Square size={12} fill={C.onInk} color={C.onInk} />
                    </motion.button>
                ) : (
                    <motion.button
                        onClick={send}
                        animate={{ background: canSend ? C.accent : C.sendOff }}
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
                <button onClick={onNew} className="mt-5 h-[46px] rounded-[14px] px-5 text-[16px] font-semibold" style={{ background: C.ink, color: C.onInk }}>
                    New workspace
                </button>
            </div>
        </div>
    );
}

// The Dashboard ------------------------------------------------------------------------------------------------------

function Dashboard({ onMenu, onChat, onPR, onSettings }: { onMenu: () => void; onChat: (id: string) => void; onPR: (id: string) => void; onSettings: () => void }) {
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
                <span className="pointer-events-none absolute inset-x-0 top-full h-5" style={{ background: `linear-gradient(${C.bg}, ${C.bg}00)` }} />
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
                                <span className="flex h-[36px] w-[36px] items-center justify-center rounded-[11px]" style={{ background: w.state === "failed" ? C.failWash : C.accentSoft }}>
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

                <ShipList onPR={onPR} onChat={onChat} />

                <DashTitle action={{ label: "Settings", run: onSettings }}>Usage</DashTitle>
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
                                style={{ background: i === activity.length - 1 ? C.accent : i > 16 ? C.accentLine : C.barOff }}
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

function DashTitle({ children, action }: { children: React.ReactNode; action?: { label: string; run: () => void } }) {
    return (
        <div className="mb-2.5 mt-8 flex items-baseline justify-between">
            <h2 className="text-[20px]" style={{ fontFamily: serif }}>
                {children}
            </h2>
            {action && (
                <button onClick={action.run} className="text-[14px] font-medium" style={{ color: C.accent }}>
                    {action.label}
                </button>
            )}
        </div>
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
            <motion.div className="absolute inset-0" style={{ background: C.scrim }} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose} data-shot="sheet-scrim" />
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
                    <span className="h-[5px] w-[38px] rounded-full" style={{ background: dark ? "rgba(255,255,255,0.25)" : C.lineStrong }} />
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
                    <button onClick={onClose} className="flex h-[32px] w-[32px] items-center justify-center rounded-full" style={{ background: dark ? "rgba(255,255,255,0.1)" : C.hover }} aria-label="Close" data-shot="sheet-close">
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
                <Chip icon={<GitPullRequest size={15} color={stageColor(w.stage)} />} label={w.pr ? `PR #${w.pr} · ${stageLabel[w.stage]}` : stageLabel[w.stage]} onClick={onPR} shot="chats-pr" />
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
            <button onClick={onNew} className="mt-3 flex h-[50px] items-center justify-center gap-2 rounded-[16px] text-[16px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot="new-chat">
                <SquarePen size={18} />
                New chat in this workspace
            </button>
        </div>
    );
}

function Chip({ icon, label, onClick, shot }: { icon: React.ReactNode; label: string; onClick?: () => void; shot?: string }) {
    return (
        <button onClick={onClick} disabled={!onClick} data-shot={shot} className="flex h-[34px] items-center gap-1.5 rounded-full px-3 text-[13.5px] disabled:cursor-default" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.body }}>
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
            <div className="relative flex rounded-[12px] p-[3px]" style={{ background: C.hover }}>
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
                                            <div key={i} className="flex whitespace-pre pr-4" style={{ background: l.kind === "add" ? C.addWash : l.kind === "del" ? C.delWash : l.kind === "hunk" ? C.sunk : undefined, color: l.kind === "hunk" ? C.soft : C.body }}>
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
                    className="w-full bg-transparent px-1 text-[26px] outline-none placeholder:text-[var(--d1-ph)]"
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
                <div className="relative flex rounded-[12px] p-[3px]" style={{ background: C.hover }}>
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
                    className="w-full resize-none rounded-[16px] p-3.5 text-[16px] leading-[1.45] outline-none placeholder:text-[var(--d1-ph)]"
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
        <button onClick={onClick} className="flex h-[44px] w-[44px] shrink-0 items-center justify-center rounded-full active:bg-[var(--d1-press)]" aria-label={label} data-shot={shot} style={{ color: C.ink }}>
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
                style={{ borderRadius: size * 0.3, background: muted ? C.mutedBadge : p.color, fontSize: size * 0.46, boxShadow: "inset 0 -1px 0 rgba(0,0,0,0.12)" }}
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
                <circle cx="17" cy="17" r={r} fill="none" stroke={C.lineStrong} strokeWidth="3" />
                <circle cx="17" cy="17" r={r} fill="none" stroke={C.accent} strokeWidth="3" strokeDasharray={c} strokeDashoffset={c * (1 - value / 100)} strokeLinecap="round" />
            </svg>
            <span className="absolute text-[9.5px] font-semibold tabular-nums" style={{ color: C.body }}>
                {value}%
            </span>
        </span>
    );
}

// Pull requests ------------------------------------------------------------------------------------------------------

/** Approvals and failures, and the PRs that wait for a merge: what the badge of Needs you counts. */
function waitingCount(phone: ReturnType<typeof usePhone>) {
    return phone.needsYou.length + phone.active.filter((w) => w.stage === "ready-to-merge").length;
}

/** The words of the next step of a workspace on its way to main. */
function prAction(w: Workspace) {
    if (w.stage === "ready-for-pr") return "Create PR";
    if (w.stage === "ready-to-merge") return "Merge PR";
    if (w.stage === "in-review" || w.stage === "merged") return `PR #${w.pr}`;
    return "Pull request";
}

function stageColor(stage: Stage) {
    return stage === "ready-to-merge" ? C.add : stage === "in-review" ? dot.working : stage === "merged" ? C.merged : stage === "ready-for-pr" ? C.accent : C.soft;
}

function StageChip({ stage }: { stage: Stage }) {
    const color = stageColor(stage);
    return (
        <span className="shrink-0 rounded-full px-[7px] py-[1px] text-[11px] font-semibold" style={{ color, background: `color-mix(in srgb, ${color} 14%, transparent)` }}>
            {stageLabel[stage]}
        </span>
    );
}

/** A drawer row's second line once the work is done: where its PR stands. */
function StageLine({ workspace: w }: { workspace: Workspace }) {
    const color = stageColor(w.stage);
    const words =
        w.stage === "ready-for-pr" ? "Ready for a pull request" : w.stage === "in-review" ? `PR #${w.pr} · ${w.checks === "running" ? "checks running" : "in review"}` : w.stage === "ready-to-merge" ? `PR #${w.pr} · ready to merge` : `PR #${w.pr} · merged`;
    return (
        <div className="flex items-center gap-1 truncate text-[13px]" style={{ color }}>
            {w.stage === "merged" ? <GitMerge size={12.5} strokeWidth={2.2} /> : <GitPullRequest size={12.5} strokeWidth={2.2} />}
            <span className="truncate">{words}</span>
        </div>
    );
}

/** The one next step of a chat's workspace, docked above the composer: Create PR, the checks, Merge, Archive. */
function ShipBar({ workspace: w, onOpen, onArchive }: { workspace: Workspace; onOpen: () => void; onArchive: () => void }) {
    const phone = usePhone();
    const color = stageColor(w.stage);
    const icon =
        w.stage === "in-review" ? (
            <LoaderCircle size={17} color={color} className="animate-spin" />
        ) : w.stage === "ready-to-merge" ? (
            <CircleCheck size={17} color={color} />
        ) : w.stage === "merged" ? (
            <GitMerge size={17} color={color} />
        ) : (
            <GitPullRequest size={17} color={color} />
        );
    const title = w.stage === "ready-for-pr" ? "Ready for a pull request" : w.stage === "in-review" ? `PR #${w.pr} · in review` : w.stage === "ready-to-merge" ? `PR #${w.pr} · ready to merge` : "Merged into main";
    const note =
        w.stage === "ready-for-pr"
            ? `+${count(w.added)} −${count(w.removed)} · the agent says it is done`
            : w.stage === "in-review"
              ? w.checks === "running"
                  ? "3 checks running"
                  : (w.review ?? "Waiting for the review")
              : w.stage === "ready-to-merge"
                ? "3 checks passed · no review notes"
                : `PR #${w.pr} · the branch is deleted`;
    const button =
        w.stage === "ready-for-pr"
            ? { label: "Create PR", run: () => phone.createPR(w.id), strong: true }
            : w.stage === "ready-to-merge"
              ? { label: "Merge", run: onOpen, strong: true }
              : w.stage === "merged"
                ? { label: "Archive", run: onArchive, strong: false }
                : { label: "Details", run: onOpen, strong: false };
    return (
        <motion.div
            layout
            className="mb-2 flex items-center gap-3 rounded-[18px] py-2 pl-3 pr-2"
            style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, 0 6px 20px ${C.shadow}` }}
            initial={{ y: 16, opacity: 0 }}
            animate={{ y: 0, opacity: 1 }}
            exit={{ y: 10, opacity: 0 }}
            transition={spring}
            data-nopan
            data-shot="ship"
        >
            <button onClick={onOpen} className="flex min-w-0 flex-1 items-center gap-3 text-left" data-shot="ship-open">
                <span className="flex h-[32px] w-[32px] shrink-0 items-center justify-center rounded-[10px]" style={{ background: `color-mix(in srgb, ${color} 13%, transparent)` }}>
                    {icon}
                </span>
                <span className="min-w-0">
                    <span className="block truncate text-[14.5px] font-semibold">{title}</span>
                    <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                        {note}
                    </span>
                </span>
            </button>
            <button
                onClick={button.run}
                className="h-[36px] shrink-0 rounded-[12px] px-3.5 text-[14.5px] font-semibold"
                style={button.strong ? { background: w.stage === "ready-to-merge" ? C.add : C.ink, color: w.stage === "ready-to-merge" ? "#fff" : C.onInk } : { background: C.hover, color: C.ink }}
                data-shot="ship-action"
            >
                {button.label}
            </button>
        </motion.div>
    );
}

/** The Dashboard's list of what is ready to ship. */
function ShipList({ onPR, onChat }: { onPR: (id: string) => void; onChat: (id: string) => void }) {
    const phone = usePhone();
    const ready = phone.active.filter((w) => w.stage === "ready-for-pr" || w.stage === "in-review" || w.stage === "ready-to-merge");
    if (!ready.length) return null;
    return (
        <>
            <DashTitle>Ready to ship</DashTitle>
            <div className="overflow-hidden rounded-[18px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                {ready.map((w, i) => (
                    <div key={w.id} className="flex items-center gap-3 px-4 py-3" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}>
                        <button onClick={() => onChat(w.chats[0].id)} className="flex min-w-0 flex-1 items-center gap-3 text-left">
                            <ProjectBadge project={w.project} size={30} />
                            <span className="min-w-0">
                                <span className="block truncate text-[15px] font-medium">{w.name}</span>
                                <StageLine workspace={w} />
                            </span>
                        </button>
                        {w.stage !== "in-review" && (
                            <button
                                onClick={() => (w.stage === "ready-for-pr" ? phone.createPR(w.id) : onPR(w.id))}
                                className="h-[32px] shrink-0 rounded-full px-3 text-[13.5px] font-semibold"
                                style={w.stage === "ready-to-merge" ? { background: C.add, color: "#fff" } : { background: C.hover, color: C.ink }}
                                data-shot={`ship-${w.id}`}
                            >
                                {w.stage === "ready-for-pr" ? "Create PR" : "Merge"}
                            </button>
                        )}
                    </div>
                ))}
            </div>
        </>
    );
}

const checkNames = ["Build", "Tests", "Lint"];

function PRSheet({ workspaceId, onClose, onArchive }: { workspaceId: string; onClose: () => void; onArchive: () => void }) {
    const phone = usePhone();
    const w = phone.workspace(workspaceId);
    const [merging, setMerging] = useState(false);
    const [copied, setCopied] = useState(false);
    if (!w) return null;
    const steps: { stage: Stage; label: string }[] = [
        { stage: "building", label: "Build" },
        { stage: "ready-for-pr", label: "PR" },
        { stage: "in-review", label: "Review" },
        { stage: "ready-to-merge", label: "Merge" },
    ];
    const at = stageOrder.indexOf(w.stage);
    const merge = () => {
        setMerging(true);
        setTimeout(() => {
            phone.merge(w.id);
            setMerging(false);
        }, 900);
    };

    if (w.stage === "merged") return <Merged workspace={w} onArchive={onArchive} onKeep={onClose} />;

    return (
        <div className="flex flex-col px-4" style={{ paddingBottom: SAFE_BOTTOM }} data-shot="pr-sheet">
            <SheetHead title={w.pr ? `Pull request #${w.pr}` : "Pull request"} onClose={onClose} />
            <div className="flex items-center gap-3 px-1 pb-4 pt-1">
                <ProjectBadge project={w.project} size={40} />
                <div className="min-w-0 flex-1">
                    <div className="truncate text-[18px] font-semibold">{w.name}</div>
                    <div className="mt-0.5 flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft, fontFamily: mono }}>
                        <GitBranch size={12} />
                        <span className="truncate">{w.branch}</span>
                        <span style={{ fontFamily: "var(--font-system)" }}>→</span>
                        <span>main</span>
                    </div>
                </div>
            </div>

            {/* Where the work is, from a branch to main. */}
            <div className="mb-4 flex items-center px-2">
                {steps.map((s, i) => {
                    const done = at > stageOrder.indexOf(s.stage);
                    const now = w.stage === s.stage;
                    return (
                        <div key={s.stage} className="flex flex-1 items-center last:flex-none">
                            <div className="flex w-[46px] flex-col items-center gap-1.5">
                                <motion.span
                                    className="flex h-[22px] w-[22px] items-center justify-center rounded-full"
                                    animate={{ background: done ? C.add : now ? C.ink : C.hover, scale: now ? 1.08 : 1 }}
                                    transition={spring}
                                >
                                    {done ? <Check size={13} color="#fff" strokeWidth={3} /> : <span className="h-[6px] w-[6px] rounded-full" style={{ background: now ? C.onInk : C.faint }} />}
                                </motion.span>
                                <span className="text-[11.5px] font-medium" style={{ color: now ? C.ink : C.soft }}>
                                    {s.label}
                                </span>
                            </div>
                            {i < steps.length - 1 && <motion.span className="mx-[-6px] mb-[18px] h-[2px] flex-1 rounded-full" animate={{ background: done ? C.add : C.lineStrong }} />}
                        </div>
                    );
                })}
            </div>

            <div className="overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                <div className="flex items-center gap-3 px-4 py-3">
                    <FileDiff size={17} color={C.soft} />
                    <span className="flex-1 text-[15px]">Changes</span>
                    <span className="text-[13px] tabular-nums" style={{ fontFamily: mono }}>
                        <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span>
                    </span>
                </div>
                {(w.stage === "in-review" || w.stage === "ready-to-merge") &&
                    checkNames.map((name) => {
                        const running = w.checks === "running";
                        return (
                            <div key={name} className="flex items-center gap-3 px-4 py-3" style={{ borderTop: `0.5px solid ${C.lineStrong}` }}>
                                {running ? <LoaderCircle size={17} color={dot.working} className="animate-spin" /> : <CircleCheck size={17} color={C.add} />}
                                <span className="flex-1 text-[15px]">{name}</span>
                                <span className="text-[13px]" style={{ color: running ? dot.working : C.add }}>
                                    {running ? "Running" : "Passed"}
                                </span>
                            </div>
                        );
                    })}
                {(w.stage === "in-review" || w.stage === "ready-to-merge") && (
                    <div className="flex items-start gap-3 px-4 py-3" style={{ borderTop: `0.5px solid ${C.lineStrong}` }}>
                        <Bot size={17} color={C.soft} className="mt-[1px]" />
                        <span className="flex-1 text-[14.5px] leading-[1.45]" style={{ color: C.body }}>
                            {w.review ?? (w.stage === "ready-to-merge" ? "Second agent: no notes. It would merge this." : "Second agent is reading the diff.")}
                        </span>
                    </div>
                )}
            </div>

            {w.stage === "building" && (
                <p className="mt-4 px-1 text-[14px] leading-[1.5]" style={{ color: C.soft }}>
                    The agent is still working. When it says the work is done, this turns into Create PR. You can open one now if you want an early look.
                </p>
            )}
            {w.stage === "ready-for-pr" && (
                <p className="mt-4 px-1 text-[14px] leading-[1.5]" style={{ color: C.soft }}>
                    The agent pushes <span style={{ fontFamily: mono, fontSize: 13 }}>{w.branch}</span>, writes the description from this chat and opens the PR. The checks start at once.
                </p>
            )}
            {w.stage === "ready-to-merge" && (
                <p className="mt-4 px-1 text-[14px] leading-[1.5]" style={{ color: C.soft }}>
                    Squash and merge into <span style={{ fontFamily: mono, fontSize: 13 }}>main</span> as one commit. The branch is deleted after; the workspace stays until you archive it.
                </p>
            )}

            <div className="mt-4 flex gap-2">
                {w.pr && (
                    <button
                        onClick={() => {
                            setCopied(true);
                            setTimeout(() => setCopied(false), 1400);
                        }}
                        className="flex h-[50px] items-center justify-center gap-2 rounded-[16px] px-4 text-[15.5px] font-medium"
                        style={{ background: C.hover, color: C.ink }}
                    >
                        {copied ? <Check size={17} color={C.add} /> : <ExternalLink size={17} />}
                        {copied ? "Link copied" : "GitHub"}
                    </button>
                )}
                {(w.stage === "building" || w.stage === "ready-for-pr") && (
                    <button onClick={() => phone.createPR(w.id)} className="flex h-[50px] flex-1 items-center justify-center gap-2 rounded-[16px] text-[16px] font-semibold" style={{ background: w.stage === "building" ? C.hover : C.ink, color: w.stage === "building" ? C.ink : C.onInk }} data-shot="pr-create">
                        <GitPullRequest size={18} />
                        {w.stage === "building" ? "Create PR now" : "Create pull request"}
                    </button>
                )}
                {w.stage === "in-review" && (
                    <button disabled className="flex h-[50px] flex-1 items-center justify-center gap-2 rounded-[16px] text-[16px] font-semibold" style={{ background: C.hover, color: C.soft }}>
                        <LoaderCircle size={17} className="animate-spin" />
                        Waiting for the checks
                    </button>
                )}
                {w.stage === "ready-to-merge" && (
                    <button onClick={merge} disabled={merging} className="flex h-[50px] flex-1 items-center justify-center gap-2 rounded-[16px] text-[16px] font-semibold text-white" style={{ background: C.add }} data-shot="pr-merge">
                        {merging ? <LoaderCircle size={18} className="animate-spin" /> : <GitMerge size={18} />}
                        {merging ? "Merging…" : "Squash and merge"}
                    </button>
                )}
            </div>
        </div>
    );
}

/** After a merge: a small celebration, then the question of the archive. */
function Merged({ workspace: w, onArchive, onKeep }: { workspace: Workspace; onArchive: () => void; onKeep: () => void }) {
    const bits = Array.from({ length: 14 }, (_, i) => i);
    const colors = [C.accent, C.add, dot.working, dot.unread, C.merged];
    return (
        <div className="flex flex-col items-center px-5 pt-6 text-center" style={{ paddingBottom: SAFE_BOTTOM }} data-shot="merged">
            <div className="relative flex h-[92px] w-[92px] items-center justify-center">
                {bits.map((i) => {
                    const angle = (i / bits.length) * Math.PI * 2;
                    return (
                        <motion.span
                            key={i}
                            className="absolute h-[7px] w-[7px] rounded-[2px]"
                            style={{ background: colors[i % colors.length] }}
                            initial={{ x: 0, y: 0, opacity: 1, scale: 0.4 }}
                            animate={{ x: Math.cos(angle) * 70, y: Math.sin(angle) * 70, opacity: 0, scale: 1, rotate: 200 }}
                            transition={{ duration: 1.1, ease: "easeOut", delay: 0.15 }}
                        />
                    );
                })}
                <motion.span className="flex h-[72px] w-[72px] items-center justify-center rounded-full" style={{ background: C.merged }} initial={{ scale: 0.3, opacity: 0 }} animate={{ scale: 1, opacity: 1 }} transition={{ type: "spring", stiffness: 380, damping: 16 }}>
                    <GitMerge size={34} color="#fff" strokeWidth={2.2} />
                </motion.span>
            </div>
            <div className="mt-4 text-[26px] leading-[1.2]" style={{ fontFamily: serif }}>
                Merged into main
            </div>
            <div className="mt-1.5 text-[14.5px]" style={{ color: C.soft }}>
                {w.name} · PR #{w.pr} ·{" "}
                <span style={{ fontFamily: mono, fontSize: 13 }}>
                    <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span>
                </span>
            </div>
            <div className="mt-6 w-full rounded-[16px] px-4 py-3 text-left text-[14.5px] leading-[1.45]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.body }}>
                Archive this workspace? Its chats stay readable in Archived, and you can bring it back.
            </div>
            <div className="mt-3 flex w-full gap-2">
                <button onClick={onKeep} className="h-[50px] flex-1 rounded-[16px] text-[16px] font-medium" style={{ background: C.hover, color: C.ink }} data-shot="merged-keep">
                    Keep it
                </button>
                <button onClick={onArchive} className="flex h-[50px] flex-[1.4] items-center justify-center gap-2 rounded-[16px] text-[16px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot="merged-archive">
                    <Archive size={18} />
                    Archive
                </button>
            </div>
        </div>
    );
}

// Pages: a header with ☰ or ‹, a big serif title, a body that scrolls -------------------------------------------------

function PageFrame({
    title,
    subtitle,
    onMenu,
    back,
    right,
    children,
    foot,
    big = true,
}: {
    title: string;
    subtitle?: React.ReactNode;
    onMenu?: () => void;
    back?: { label: string; run: () => void };
    right?: React.ReactNode;
    children: React.ReactNode;
    foot?: React.ReactNode;
    big?: boolean;
}) {
    const scroller = useRef<HTMLDivElement>(null);
    const { scrollY } = useScroll({ container: scroller });
    const titleOpacity = useTransform(scrollY, big ? [40, 80] : [0, 1], [0, 1]);
    return (
        <div className="flex h-full flex-col">
            <header className="relative z-10 flex h-[48px] shrink-0 items-center px-2" style={{ marginTop: SAFE_TOP - 6, background: C.bg }}>
                {back ? (
                    <button onClick={back.run} className="flex h-[44px] items-center gap-0.5 pl-1 pr-3 text-[16px]" style={{ color: C.ink }} data-shot="back">
                        <ChevronLeft size={24} strokeWidth={2} />
                        {back.label}
                    </button>
                ) : (
                    onMenu && (
                        <IconButton onClick={onMenu} label="Open the drawer" shot="menu">
                            <Menu size={22} strokeWidth={1.9} />
                        </IconButton>
                    )
                )}
                <motion.span className="pointer-events-none absolute inset-x-[90px] truncate text-center text-[16px] font-semibold" style={{ opacity: titleOpacity }}>
                    {title}
                </motion.span>
                <span className="flex-1" />
                {right}
                <span className="pointer-events-none absolute inset-x-0 top-full h-5" style={{ background: `linear-gradient(${C.bg}, ${C.bg}00)` }} />
            </header>
            <div ref={scroller} className="flex-1 overflow-y-auto px-5 pb-10" style={{ scrollbarWidth: "none" }}>
                {big && (
                    <>
                        <h1 className="mt-1 text-[32px] leading-[1.15] tracking-[-0.01em]" style={{ fontFamily: serif }}>
                            {title}
                        </h1>
                        {subtitle && (
                            <div className="mt-1.5 text-[14.5px]" style={{ color: C.soft }}>
                                {subtitle}
                            </div>
                        )}
                    </>
                )}
                {children}
            </div>
            {foot}
        </div>
    );
}

// Needs you ----------------------------------------------------------------------------------------------------------

function NeedsPage({ onMenu, onChat, onPR }: { onMenu: () => void; onChat: (id: string) => void; onPR: (id: string) => void }) {
    const phone = usePhone();
    const asks = phone.active.flatMap((w) =>
        w.chats
            .filter((c) => c.state === "needs-you")
            .flatMap((c) => phone.blocks(c.id).flatMap((b) => (b.kind === "approval" && b.approval.status === "waiting" ? [{ w, c, approval: b.approval }] : []))),
    );
    const stopped = phone.active.flatMap((w) => w.chats.filter((c) => c.state === "failed").map((c) => ({ w, c })));
    const merges = phone.active.filter((w) => w.stage === "ready-to-merge");
    const total = asks.length + stopped.length + merges.length;
    const [answered, setAnswered] = useState<{ name: string; allow: boolean } | null>(null);

    return (
        <PageFrame title="Needs you" subtitle={total ? `${total} ${total === 1 ? "thing waits" : "things wait"} for an answer` : "Nothing waits for you"} onMenu={onMenu}>
            <AnimatePresence initial={false}>
                {answered && (
                    <motion.div key="answered" initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: "auto" }} exit={{ opacity: 0, height: 0 }} className="overflow-hidden">
                        <div className="mt-5 flex items-center gap-2.5 rounded-[14px] px-3.5 py-3 text-[14px]" style={{ background: C.addWash, color: C.body }}>
                            <Check size={16} color={C.add} strokeWidth={2.6} />
                            {answered.allow ? "Allowed" : "Denied"} in {answered.name}. The agent goes on.
                        </div>
                    </motion.div>
                )}
            </AnimatePresence>

            {asks.length > 0 && <NeedsTitle>Approve</NeedsTitle>}
            <AnimatePresence initial={false}>
                {asks.map(({ w, c, approval }) => (
                    <motion.div key={approval.id} layout exit={{ opacity: 0, x: 60 }} className="mb-2.5 rounded-[18px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-shot={`needs-${w.id}`}>
                        <button onClick={() => onChat(c.id)} className="flex w-full items-center gap-3 text-left">
                            <ProjectBadge project={w.project} size={32} />
                            <span className="min-w-0 flex-1">
                                <span className="block truncate text-[15.5px] font-semibold">{w.name}</span>
                                <span className="flex items-center gap-1.5 truncate text-[12.5px]" style={{ color: C.soft }}>
                                    {c.title} · <MachineDot id={approval.machine} /> {machines[approval.machine].name}
                                </span>
                            </span>
                            <span className="text-[12.5px]" style={{ color: C.faint }}>
                                {c.age}
                            </span>
                        </button>
                        <div className="mt-2.5 text-[14px]" style={{ color: C.body }}>
                            {approval.detail}
                        </div>
                        <div className="mt-2 truncate rounded-[12px] px-3 py-2 text-[13.5px]" style={{ background: C.sunk, fontFamily: mono }}>
                            <span style={{ color: C.faint }}>$ </span>
                            {approval.command}
                        </div>
                        <div className="mt-2.5 flex gap-2">
                            <button
                                onClick={() => {
                                    phone.answer(c.id, approval.id, false);
                                    setAnswered({ name: w.name, allow: false });
                                }}
                                className="h-[42px] flex-1 rounded-[14px] text-[15.5px] font-medium"
                                style={{ background: C.sunk, color: C.ink }}
                            >
                                Deny
                            </button>
                            <button
                                onClick={() => {
                                    phone.answer(c.id, approval.id, true);
                                    setAnswered({ name: w.name, allow: true });
                                }}
                                className="h-[42px] flex-[1.6] rounded-[14px] text-[15.5px] font-semibold"
                                style={{ background: C.ink, color: C.onInk }}
                                data-shot="needs-allow"
                            >
                                Allow
                            </button>
                        </div>
                    </motion.div>
                ))}
            </AnimatePresence>

            {stopped.length > 0 && <NeedsTitle>Stopped</NeedsTitle>}
            {stopped.map(({ w, c }) => (
                <div key={c.id} className="mb-2.5 rounded-[18px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    <button onClick={() => onChat(c.id)} className="flex w-full items-center gap-3 text-left">
                        <span className="flex h-[32px] w-[32px] items-center justify-center rounded-[10px]" style={{ background: C.failWash }}>
                            <CircleAlert size={17} color={dot.failed} />
                        </span>
                        <span className="min-w-0 flex-1">
                            <span className="block truncate text-[15.5px] font-semibold">{w.name}</span>
                            <span className="block truncate text-[13px]" style={{ color: dot.failed }}>
                                {c.preview}
                            </span>
                        </span>
                    </button>
                    <div className="mt-2.5 text-[14px] leading-[1.45]" style={{ color: C.body }}>
                        Claude account b hit its 5-hour limit. It resets at {account.fiveHourReset}; account a is at {accounts[1].fiveHour}%.
                    </div>
                    <div className="mt-2.5 flex gap-2">
                        <button onClick={() => onChat(c.id)} className="h-[42px] flex-1 rounded-[14px] text-[15.5px] font-medium" style={{ background: C.sunk, color: C.ink }}>
                            Open chat
                        </button>
                        <button
                            onClick={() => {
                                phone.send(c.id, "Go on with Claude account a.");
                                onChat(c.id);
                            }}
                            className="flex h-[42px] flex-[1.6] items-center justify-center gap-2 rounded-[14px] text-[15.5px] font-semibold"
                            style={{ background: C.ink, color: C.onInk }}
                            data-shot="needs-retry"
                        >
                            <RotateCw size={16} />
                            Go on with account a
                        </button>
                    </div>
                </div>
            ))}

            {merges.length > 0 && <NeedsTitle>Ready to merge</NeedsTitle>}
            {merges.map((w) => (
                <div key={w.id} className="mb-2.5 flex items-center gap-3 rounded-[18px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    <button onClick={() => onChat(w.chats[0].id)} className="flex min-w-0 flex-1 items-center gap-3 text-left">
                        <ProjectBadge project={w.project} size={32} />
                        <span className="min-w-0">
                            <span className="block truncate text-[15.5px] font-semibold">{w.name}</span>
                            <StageLine workspace={w} />
                        </span>
                    </button>
                    <button onClick={() => onPR(w.id)} className="h-[38px] rounded-[12px] px-3.5 text-[14.5px] font-semibold text-white" style={{ background: C.add }} data-shot={`needs-merge-${w.id}`}>
                        Merge
                    </button>
                </div>
            ))}

            {total === 0 && (
                <div className="flex flex-col items-center pt-20 text-center">
                    <motion.span className="flex h-[64px] w-[64px] items-center justify-center rounded-full" style={{ background: C.addWash }} initial={{ scale: 0.5 }} animate={{ scale: 1 }} transition={{ type: "spring", stiffness: 300, damping: 14 }}>
                        <Check size={30} color={C.add} strokeWidth={2.6} />
                    </motion.span>
                    <div className="mt-4 text-[22px]" style={{ fontFamily: serif }}>
                        You’re clear
                    </div>
                    <div className="mt-1 text-[14.5px]" style={{ color: C.soft }}>
                        Every agent has what it needs.
                    </div>
                </div>
            )}
        </PageFrame>
    );
}

function NeedsTitle({ children }: { children: React.ReactNode }) {
    return (
        <div className="mb-2 mt-6 px-1 text-[13px] font-medium" style={{ color: C.soft }}>
            {children}
        </div>
    );
}

// Ideas --------------------------------------------------------------------------------------------------------------

const ageMinutes = (age: string) => {
    const n = parseFloat(age);
    if (age === "now") return 0;
    if (age.endsWith("m")) return n;
    if (age.endsWith("h")) return n * 60;
    return n * 1440;
};
const dayOf = (age: string): "Today" | "Yesterday" | "Earlier" => {
    const m = ageMinutes(age);
    return m < 16 * 60 ? "Today" : m < 40 * 60 ? "Yesterday" : "Earlier";
};

function Segmented<T extends string>({ value, options, onChange, id }: { value: T; options: { id: T; label: string }[]; onChange: (v: T) => void; id: string }) {
    return (
        <div className="relative flex rounded-[12px] p-[3px]" style={{ background: C.hover }}>
            {options.map((o) => (
                <button key={o.id} onClick={() => onChange(o.id)} className="relative z-[1] h-[34px] flex-1 text-[14px] font-medium" style={{ color: value === o.id ? C.ink : C.soft }} data-shot={`${id}-${o.id}`}>
                    {value === o.id && <motion.span layoutId={`d1-seg-${id}`} className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.card, boxShadow: `0 1px 4px ${C.shadow}` }} transition={spring} />}
                    {o.label}
                </button>
            ))}
        </div>
    );
}

function IdeasPage({
    tab,
    onTab,
    onMenu,
    onOpen,
    onTalk,
    onVoice,
    voice,
    onBuild,
    onChat,
}: {
    tab: IdeasTab;
    onTab: (t: IdeasTab) => void;
    onMenu: () => void;
    onOpen: (p: Page) => void;
    onTalk: () => void;
    onVoice: () => void;
    voice: { voice: string; music: number };
    onBuild: (from: BuildFrom) => void;
    onChat: (id: string) => void;
}) {
    const phone = usePhone();
    const [filter, setFilter] = useState<"all" | "ideas" | "x">("all");
    const [typed, setTyped] = useState("");
    const pending = phone.ideas.filter((i) => i.pending).length;
    type Row = { kind: "idea"; idea: Idea; min: number } | { kind: "post"; post: XPost; min: number };
    const rows: Row[] = [
        ...(filter === "x" ? [] : phone.ideas.map((idea) => ({ kind: "idea" as const, idea, min: ageMinutes(idea.age) }))),
        ...(filter === "ideas" ? [] : xPosts.map((post) => ({ kind: "post" as const, post, min: ageMinutes(post.age) }))),
    ].sort((a, b) => a.min - b.min);
    const days = (["Today", "Yesterday", "Earlier"] as const).map((day) => ({ day, rows: rows.filter((r) => dayOf(r.kind === "idea" ? r.idea.age : r.post.age) === day) })).filter((d) => d.rows.length);
    const add = () => {
        if (!typed.trim()) return;
        phone.addIdea({ title: "", body: typed.trim() });
        setTyped("");
    };

    return (
        <PageFrame
            title="Ideas"
            subtitle={`${phone.ideas.length} ideas · ${xPosts.length} posts${pending ? ` · ${pending} not sent yet` : ""}`}
            onMenu={onMenu}
        >
            <motion.button
                whileTap={{ scale: 0.98 }}
                onClick={onTalk}
                className="mt-5 flex h-[64px] w-full items-center justify-center gap-3 rounded-[20px] text-[19px] font-semibold"
                style={{ background: C.sand, color: C.sandInk }}
                data-shot="talk"
            >
                <AudioLines size={24} strokeWidth={2} />
                Talk
            </motion.button>
            <button onClick={onVoice} className="mt-2 flex items-center gap-1.5 px-1 text-[13px]" style={{ color: C.soft }} data-shot="voice-line">
                <Volume2 size={14} />
                Voice: {voices.find((v) => v.id === voice.voice)?.name} · music {musicSteps[voice.music].toLowerCase()}
                <ChevronRight size={13} />
            </button>

            <div className="mt-5">
                <Segmented
                    id="ideas"
                    value={tab}
                    onChange={onTab}
                    options={[
                        { id: "ideas", label: "Ideas" },
                        { id: "talks", label: "Talks" },
                        { id: "asks", label: "Asks" },
                    ]}
                />
            </div>

            {tab === "ideas" && (
                <>
                    <div className="mt-4 flex h-[48px] items-center gap-2 rounded-[16px] pl-4 pr-1.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-nopan>
                        <input
                            value={typed}
                            onChange={(e) => setTyped(e.target.value)}
                            onKeyDown={(e) => e.key === "Enter" && add()}
                            placeholder="Type an idea"
                            className="min-w-0 flex-1 bg-transparent text-[16px] outline-none placeholder:text-[var(--d1-ph)]"
                            data-shot="idea-input"
                        />
                        <motion.button onClick={add} animate={{ background: typed.trim() ? C.accent : C.sendOff }} className="flex h-[36px] w-[36px] items-center justify-center rounded-full" aria-label="Save the idea" data-shot="idea-add">
                            <ArrowUp size={18} strokeWidth={2.4} color="#fff" />
                        </motion.button>
                    </div>
                    <div className="mt-3 flex gap-1.5">
                        {(
                            [
                                ["all", "All"],
                                ["ideas", "Ideas"],
                                ["x", "X"],
                            ] as const
                        ).map(([id, label]) => (
                            <button key={id} onClick={() => setFilter(id)} className="h-[32px] rounded-full px-3.5 text-[13.5px] font-medium" style={filter === id ? { background: C.ink, color: C.onInk } : { background: C.hover, color: C.body }} data-shot={`filter-${id}`}>
                                {id === "x" ? <XMark size={12} /> : label}
                            </button>
                        ))}
                    </div>
                    {days.map(({ day, rows: list }) => (
                        <div key={day}>
                            <div className="mb-1.5 mt-5 flex justify-between px-1 text-[13px] font-medium" style={{ color: C.soft }}>
                                <span>{day}</span>
                                <span style={{ color: C.faint }}>{list.length}</span>
                            </div>
                            <div className="overflow-hidden rounded-[18px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                                <AnimatePresence initial={false}>
                                    {list.map((r, i) =>
                                        r.kind === "idea" ? (
                                            <motion.div key={r.idea.id} layout initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: "auto" }} exit={{ opacity: 0, height: 0 }} style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}>
                                                <SwipeRow trailing={[{ id: "delete", label: "Delete", icon: <Trash2 size={18} />, color: C.del, onAction: () => phone.deleteIdea(r.idea.id) }]} leading={[{ id: "build", label: "Build it", icon: <Hammer size={18} />, color: C.accent, onAction: () => onBuild(ideaSource(r.idea)) }]}>
                                                    <IdeaRow idea={r.idea} onOpen={() => onOpen({ kind: "idea", id: r.idea.id })} />
                                                </SwipeRow>
                                            </motion.div>
                                        ) : (
                                            <div key={r.post.id} style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}>
                                                <PostRow post={r.post} onOpen={() => onOpen({ kind: "post", id: r.post.id })} />
                                            </div>
                                        ),
                                    )}
                                </AnimatePresence>
                            </div>
                        </div>
                    ))}
                </>
            )}

            {tab === "talks" && (
                <div className="mt-4 overflow-hidden rounded-[18px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    {talks.map((t, i) => (
                        <button key={t.id} onClick={() => onOpen({ kind: "talk", id: t.id })} className="flex w-full items-center gap-3 px-4 py-3.5 text-left" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined, background: C.card }} data-shot={`talk-${t.id}`}>
                            <span className="flex h-[36px] w-[36px] shrink-0 items-center justify-center rounded-full" style={{ background: C.sand }}>
                                <AudioLines size={17} color={C.sandInk} />
                            </span>
                            <span className="min-w-0 flex-1">
                                <span className="block truncate text-[15.5px] font-medium">{t.title}</span>
                                <span className="block truncate text-[13px]" style={{ color: C.soft }}>
                                    {t.when.replace(/ at .*/, "")} · {t.length} · {t.ideas} idea
                                </span>
                            </span>
                            <ChevronRight size={16} color={C.faint} />
                        </button>
                    ))}
                </div>
            )}

            {tab === "asks" && (
                <>
                    <p className="mt-4 px-1 text-[13.5px] leading-[1.45]" style={{ color: C.soft }}>
                        Every Build it: what you sent, from where, and what it became.
                    </p>
                    <div className="mt-2 overflow-hidden rounded-[18px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                        {phone.asks.map((a, i) => {
                            const made = a.workspace ? phone.active.find((w) => w.branch.endsWith(`/${a.workspace}`)) : undefined;
                            return (
                                <div key={a.id} className="flex gap-3 px-4 py-3.5" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }} data-shot={`ask-${a.id}`}>
                                    <span className="mt-[2px] flex h-[32px] w-[32px] shrink-0 items-center justify-center rounded-full" style={{ background: a.from === "x" ? C.ink : C.sand }}>
                                        {a.from === "x" ? <XMark size={13} color={C.onInk} /> : <Lightbulb size={16} color={C.sandInk} />}
                                    </span>
                                    <div className="min-w-0 flex-1">
                                        <div className="flex items-baseline gap-2">
                                            <span className="line-clamp-2 text-[15px] font-medium leading-[1.35]">{a.title}</span>
                                            <span className="ml-auto shrink-0 text-[12.5px]" style={{ color: C.faint }}>
                                                {a.age}
                                            </span>
                                        </div>
                                        <div className="mt-1 flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
                                            <Folder size={12} />
                                            {projectById[a.project]?.name ?? a.project} · {a.agent} · {a.device}
                                        </div>
                                        {a.note && (
                                            <div className="mt-1 truncate text-[13px] italic" style={{ color: C.body }}>
                                                “{a.note}”
                                            </div>
                                        )}
                                        <div className="mt-1.5 text-[13px] font-medium">
                                            {a.state === "starting" && (
                                                <span className="flex items-center gap-1.5" style={{ color: dot.working }}>
                                                    <LoaderCircle size={13} className="animate-spin" />
                                                    Starting…
                                                </span>
                                            )}
                                            {a.state === "started" && (
                                                <button onClick={() => made && onChat(made.chats[0].id)} className="flex items-center gap-1" style={{ color: C.add }}>
                                                    <span className="h-[6px] w-[6px] rounded-full" style={{ background: C.add }} />
                                                    In {a.workspace}
                                                    {made && <ChevronRight size={13} />}
                                                </button>
                                            )}
                                            {a.state === "failed" && (
                                                <span className="flex items-center gap-2">
                                                    <span style={{ color: C.del }}>{a.problem}</span>
                                                    <button onClick={() => onBuild({ from: a.from, title: a.title, text: a.note ?? "", ask: a.title })} className="shrink-0 rounded-full px-2.5 py-1 text-[12.5px]" style={{ background: C.hover, color: C.ink }}>
                                                        Try again
                                                    </button>
                                                </span>
                                            )}
                                        </div>
                                    </div>
                                </div>
                            );
                        })}
                    </div>
                </>
            )}
        </PageFrame>
    );
}

const ideaSource = (idea: Idea): BuildFrom => ({ from: "idea", title: idea.title, text: idea.summary || idea.body, ask: idea.title });
const postSource = (post: XPost): BuildFrom => ({ from: "x", title: post.name, text: post.text, ask: `@${post.handle}: ${post.text.split("\n")[0]}`, avatar: post.avatar, name: post.handle });

function IdeaRow({ idea, onOpen }: { idea: Idea; onOpen: () => void }) {
    return (
        <button onClick={onOpen} className="flex w-full items-center gap-3 px-4 py-3 text-left" style={{ background: C.card }} data-shot={`idea-${idea.id}`}>
            <span className="flex h-[34px] w-[34px] shrink-0 items-center justify-center rounded-full" style={{ background: C.sand }}>
                {idea.source === "voice" ? <AudioLines size={16} color={C.sandInk} /> : <Lightbulb size={16} color={C.sandInk} />}
            </span>
            <span className="min-w-0 flex-1">
                <span className="flex items-baseline gap-2">
                    <span className="truncate text-[15.5px] font-medium">{idea.title}</span>
                    <span className="ml-auto shrink-0 text-[12.5px]" style={{ color: C.faint }}>
                        {idea.age}
                    </span>
                </span>
                <span className="flex items-center gap-2">
                    <span className="min-w-0 flex-1 truncate text-[13.5px]" style={{ color: C.soft }}>
                        {idea.summary || idea.body.split("\n")[0] || " "}
                    </span>
                    {idea.pending && (
                        <span className="shrink-0 text-[12px] font-medium" style={{ color: C.accent }}>
                            Not sent yet
                        </span>
                    )}
                </span>
            </span>
        </button>
    );
}

function XMark({ size, color }: { size: number; color?: string }) {
    return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill={color ?? "currentColor"} aria-label="X">
            <path d="M17.8 2.5h3.1l-6.8 7.8 8 10.6h-6.3l-4.9-6.4-5.6 6.4H2.2l7.3-8.3L1.8 2.5h6.4l4.4 5.9 5.2-5.9Zm-1.1 16.5h1.7L7.4 4.3H5.6L16.7 19Z" />
        </svg>
    );
}

function Avatar({ post, size }: { post: XPost; size: number }) {
    return (
        <span className="relative shrink-0" style={{ width: size, height: size }}>
            <span className="flex h-full w-full items-center justify-center rounded-full font-semibold text-white" style={{ background: post.avatar, fontSize: size * 0.44 }}>
                {post.name[0]}
            </span>
            <span className="absolute -bottom-[2px] -right-[2px] flex h-[15px] w-[15px] items-center justify-center rounded-full" style={{ background: C.ink, boxShadow: `0 0 0 2px ${C.card}` }}>
                <XMark size={8} color={C.onInk} />
            </span>
        </span>
    );
}

function PostRow({ post, onOpen }: { post: XPost; onOpen: () => void }) {
    return (
        <button onClick={onOpen} className="flex w-full gap-3 px-4 py-3 text-left" data-shot={`post-${post.id}`}>
            <Avatar post={post} size={34} />
            <span className="min-w-0 flex-1">
                <span className="flex items-center gap-1 text-[14.5px]">
                    <span className="font-semibold">{post.name}</span>
                    {post.verified && <BadgeCheck size={14} color="#1D9BF0" />}
                    <span className="truncate" style={{ color: C.faint }}>
                        @{post.handle} · {post.age}
                    </span>
                </span>
                <span className="mt-0.5 line-clamp-2 text-[14px] leading-[1.4]" style={{ color: C.body }}>
                    {post.text.replace("\n", " ")}
                </span>
                {post.folder && (
                    <span className="mt-1 flex items-center gap-1 text-[12px]" style={{ color: C.soft }}>
                        <Folder size={11} /> {post.folder}
                        {post.media === "video" && (
                            <>
                                <span>·</span>
                                <Play size={10} fill={C.soft} /> Video
                            </>
                        )}
                    </span>
                )}
            </span>
        </button>
    );
}

function BottomActions({ children }: { children: React.ReactNode }) {
    return (
        <div className="flex gap-2 px-4 pt-3" style={{ paddingBottom: SAFE_BOTTOM, background: C.bg, boxShadow: `0 -1px 0 ${C.line}` }} data-nopan>
            {children}
        </div>
    );
}

function IdeaPage({ id, onBack, onTalk, onBuild }: { id: string; onBack: () => void; onTalk: (talkId: string) => void; onBuild: (from: BuildFrom) => void }) {
    const phone = usePhone();
    const idea = phone.ideas.find((i) => i.id === id);
    const [shared, setShared] = useState(false);
    if (!idea) return <PageFrame title="Idea" back={{ label: "Ideas", run: onBack }}>{null}</PageFrame>;
    const talk = talks.find((t) => t.id === idea.talk);
    const lines = idea.body.split("\n").filter(Boolean);
    return (
        <PageFrame
            title={idea.title}
            big={false}
            back={{ label: "Ideas", run: onBack }}
            right={
                <button
                    onClick={() => {
                        setShared(true);
                        setTimeout(() => setShared(false), 1400);
                    }}
                    className="flex h-[44px] w-[44px] items-center justify-center"
                    aria-label="Share"
                    data-shot="idea-share"
                >
                    {shared ? <Check size={20} color={C.add} /> : <Share size={20} strokeWidth={1.9} />}
                </button>
            }
            foot={
                <BottomActions>
                    <button
                        onClick={() => {
                            phone.deleteIdea(idea.id);
                            onBack();
                        }}
                        className="flex h-[52px] w-[52px] items-center justify-center rounded-[16px]"
                        style={{ background: C.hover }}
                        aria-label="Delete"
                        data-shot="idea-delete"
                    >
                        <Trash2 size={19} color={C.del} />
                    </button>
                    <button onClick={() => onBuild(ideaSource(idea))} className="flex h-[52px] flex-1 items-center justify-center gap-2 rounded-[16px] text-[16.5px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot="idea-build">
                        <Hammer size={18} />
                        Build it
                    </button>
                </BottomActions>
            }
        >
            <h1 className="mt-1 text-[30px] leading-[1.15] tracking-[-0.01em]" style={{ fontFamily: serif }}>
                {idea.title}
            </h1>
            <div className="mt-2 flex items-center gap-1.5 text-[13px]" style={{ color: C.soft }}>
                {idea.source === "voice" ? <AudioLines size={14} /> : <Keyboard size={14} />}
                {idea.source === "voice" ? "Voice" : "Typed"} · {idea.age === "now" ? "just now" : `${idea.age} ago`}
                {idea.pending && (
                    <span className="ml-1 rounded-full px-2 py-[1px] text-[11.5px] font-semibold" style={{ background: C.accentSoft, color: C.accent }}>
                        Not sent yet
                    </span>
                )}
            </div>
            {talk && (
                <button onClick={() => onTalk(talk.id)} className="mt-1 flex items-center gap-1 text-[13px]" style={{ color: C.accent }} data-shot="idea-talk">
                    From the talk “{talk.title}” <ChevronRight size={13} />
                </button>
            )}
            {lines.length > 0 && (
                <ul className="mt-5 flex flex-col gap-2.5 text-[16.5px] leading-[1.55]" style={{ color: C.body }}>
                    {lines.map((l) => (
                        <li key={l} className="flex gap-3">
                            <span className="mt-[11px] h-[5px] w-[5px] shrink-0 rounded-full" style={{ background: C.faint }} />
                            {l}
                        </li>
                    ))}
                </ul>
            )}
            {idea.summary && (
                <div className="mt-5 rounded-[16px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    <div className="flex items-center gap-1.5 text-[12.5px] font-medium" style={{ color: C.soft }}>
                        <Sparkles size={13} color={C.accent} />
                        Summary
                    </div>
                    <div className="mt-1.5 text-[15.5px] leading-[1.5]" style={{ color: C.body }}>
                        {idea.summary}
                    </div>
                </div>
            )}
            {(idea.photos ?? 0) > 0 && (
                <div className="mt-5 flex gap-2">
                    {Array.from({ length: idea.photos ?? 0 }, (_, i) => (
                        <span key={i} className="h-[96px] flex-1 rounded-[14px]" style={{ background: [`linear-gradient(135deg,#2b3a55,#0f1626)`, `linear-gradient(135deg,#f3efe6,#d9d2c3)`, `linear-gradient(135deg,#6d8cff,#a7b9ff)`][i % 3], boxShadow: `0 0 0 1px ${C.line}` }} />
                    ))}
                </div>
            )}
            {idea.link && (
                <div className="mt-3 flex items-center gap-3 rounded-[14px] px-3.5 py-3" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    <Link2 size={17} color={C.soft} />
                    <span className="min-w-0 flex-1">
                        <span className="block text-[14.5px] font-medium">{idea.link.split("/")[0]}</span>
                        <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                            /{idea.link.split("/").slice(1).join("/")}
                        </span>
                    </span>
                </div>
            )}
        </PageFrame>
    );
}

function PostPage({ id, onBack, onBuild }: { id: string; onBack: () => void; onBuild: (from: BuildFrom) => void }) {
    const post = xPosts.find((p) => p.id === id);
    if (!post) return null;
    return (
        <PageFrame
            title={post.name}
            big={false}
            back={{ label: "Ideas", run: onBack }}
            foot={
                <BottomActions>
                    <button className="flex h-[52px] items-center justify-center gap-2 rounded-[16px] px-4 text-[15.5px] font-medium" style={{ background: C.hover, color: C.ink }}>
                        <XMark size={14} /> Open
                    </button>
                    <button onClick={() => onBuild(postSource(post))} className="flex h-[52px] flex-1 items-center justify-center gap-2 rounded-[16px] text-[16.5px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot="post-build">
                        <Hammer size={18} />
                        Build it
                    </button>
                </BottomActions>
            }
        >
            <div className="mt-3 flex items-center gap-3">
                <Avatar post={post} size={46} />
                <div>
                    <div className="flex items-center gap-1 text-[16.5px] font-semibold">
                        {post.name}
                        {post.verified && <BadgeCheck size={16} color="#1D9BF0" />}
                    </div>
                    <div className="text-[14px]" style={{ color: C.soft }}>
                        @{post.handle} · {post.age}
                    </div>
                </div>
            </div>
            <div className="mt-4 whitespace-pre-line text-[19px] leading-[1.45]" style={{ color: C.ink }}>
                {post.text}
            </div>
            {post.media === "video" && (
                <div className="relative mt-4 flex aspect-video items-center justify-center overflow-hidden rounded-[18px]" style={{ background: "linear-gradient(135deg,#1d2433,#3a2a2a)" }}>
                    <span className="absolute left-4 top-4 right-4 flex flex-col gap-1.5 opacity-60">
                        {[80, 55, 70, 40].map((w, i) => (
                            <span key={i} className="h-[6px] rounded-full bg-white/40" style={{ width: `${w}%` }} />
                        ))}
                    </span>
                    <span className="flex h-[54px] w-[54px] items-center justify-center rounded-full bg-white/90">
                        <Play size={22} fill="#111" color="#111" className="ml-[3px]" />
                    </span>
                    <span className="absolute bottom-3 right-3 rounded-[6px] bg-black/60 px-1.5 text-[12px] text-white">0:42</span>
                </div>
            )}
            {post.folder && (
                <div className="mt-4 flex items-center gap-1.5 text-[13.5px]" style={{ color: C.soft }}>
                    <Folder size={14} />
                    In your bookmark folder {post.folder}
                </div>
            )}
        </PageFrame>
    );
}

function TalkPage({ id, onBack, onResume }: { id: string; onBack: () => void; onResume: () => void }) {
    const talk = talks.find((t) => t.id === id);
    if (!talk) return null;
    return (
        <PageFrame
            title={talk.title}
            big={false}
            back={{ label: "Talks", run: onBack }}
            foot={
                <BottomActions>
                    <button onClick={onResume} className="flex h-[54px] flex-1 items-center justify-center gap-2.5 rounded-[18px] text-[17px] font-semibold" style={{ background: C.sand, color: C.sandInk }} data-shot="talk-resume">
                        <AudioLines size={20} />
                        Resume
                    </button>
                </BottomActions>
            }
        >
            <h1 className="mt-1 text-[30px] leading-[1.15]" style={{ fontFamily: serif }}>
                {talk.title}
            </h1>
            <div className="mt-2 flex items-center gap-1.5 text-[13px]" style={{ color: C.soft }}>
                <AudioLines size={14} />
                {talk.when} · {talk.length} · {talk.ideas} idea
            </div>
            <div className="mt-5 rounded-[16px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                <div className="flex items-center gap-1.5 text-[12.5px] font-medium" style={{ color: C.soft }}>
                    <Sparkles size={13} color={C.accent} />
                    Summary
                </div>
                <div className="mt-1.5 text-[15.5px] leading-[1.5]" style={{ color: C.body }}>
                    {talk.summary}
                </div>
            </div>
            <div className="mb-2 mt-6 text-[13px] font-medium" style={{ color: C.soft }}>
                Transcript
            </div>
            <div className="flex flex-col gap-3.5">
                {talk.lines.map((l, i) => (
                    <div key={i}>
                        <div className="text-[12.5px] font-medium" style={{ color: l.who === "you" ? C.soft : C.accent }}>
                            {l.who === "you" ? "You" : "Bastion"}
                        </div>
                        <div className="text-[16px] leading-[1.5]" style={{ color: l.who === "you" ? C.ink : C.body, fontWeight: l.who === "you" ? 500 : 400 }}>
                            {l.text}
                        </div>
                    </div>
                ))}
            </div>
        </PageFrame>
    );
}

/** Talk: a full screen voice chat with Bastion. The lines come one by one; End saves what was said as an idea. */
function TalkOverlay({ talkId, voiceName, onClose, onOpenIdea }: { talkId: string; voiceName: string; onClose: () => void; onOpenIdea: (id: string) => void }) {
    const phone = usePhone();
    const talk = talks.find((t) => t.id === talkId) ?? talks[0];
    const [shown, setShown] = useState(1);
    const [seconds, setSeconds] = useState(0);
    const [muted, setMuted] = useState(false);
    const [saved, setSaved] = useState<Idea | null>(null);
    const speaking = talk.lines[Math.min(shown, talk.lines.length) - 1]?.who === "bastion";
    useEffect(() => {
        if (saved) return;
        const tick = setInterval(() => setSeconds((s) => s + 1), 1000);
        const next = setInterval(() => setShown((n) => Math.min(n + 1, talk.lines.length)), 2200);
        return () => {
            clearInterval(tick);
            clearInterval(next);
        };
    }, [saved, talk.lines.length]);
    const end = () => {
        if (shown < 2) return onClose();
        setSaved(phone.addIdea({ title: "Leagues across small gyms", body: "Fill leagues across gyms when a gym has fewer than forty members.\nEight people per league, matched by level.\nReset every Monday morning.", source: "voice" }));
    };
    const recent = talk.lines.slice(0, shown).slice(-3);
    return (
        <motion.div className="absolute inset-0 z-[95] flex flex-col" style={{ background: C.bg, paddingTop: SAFE_TOP }} initial={{ y: "100%" }} animate={{ y: 0 }} exit={{ y: "100%" }} transition={{ type: "spring", stiffness: 340, damping: 38 }} data-shot="talk-screen">
            <div className="flex items-center justify-between px-5 pt-2">
                <div>
                    <div className="text-[15px] font-semibold">Talking with Bastion</div>
                    <div className="text-[13px] tabular-nums" style={{ color: C.soft }}>
                        {voiceName} · {String(Math.floor(seconds / 60)).padStart(1, "0")}:{String(seconds % 60).padStart(2, "0")}
                    </div>
                </div>
                <button onClick={onClose} className="flex h-[36px] w-[36px] items-center justify-center rounded-full" style={{ background: C.hover }} aria-label="Close">
                    <ChevronDown size={20} />
                </button>
            </div>

            {saved ? (
                <motion.div className="flex flex-1 flex-col items-center justify-center px-6 text-center" initial={{ opacity: 0, y: 20 }} animate={{ opacity: 1, y: 0 }}>
                    <span className="flex h-[64px] w-[64px] items-center justify-center rounded-full" style={{ background: C.sand }}>
                        <Lightbulb size={28} color={C.sandInk} />
                    </span>
                    <div className="mt-4 text-[13px] font-medium" style={{ color: C.soft }}>
                        Saved to Ideas
                    </div>
                    <div className="mt-1 text-[26px] leading-[1.2]" style={{ fontFamily: serif }}>
                        {saved.title}
                    </div>
                    <div className="mt-6 flex w-full gap-2">
                        <button onClick={onClose} className="h-[50px] flex-1 rounded-[16px] text-[16px] font-medium" style={{ background: C.hover, color: C.ink }}>
                            Done
                        </button>
                        <button onClick={() => onOpenIdea(saved.id)} className="h-[50px] flex-[1.4] rounded-[16px] text-[16px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot="talk-open-idea">
                            Open the idea
                        </button>
                    </div>
                </motion.div>
            ) : (
                <>
                    <div className="flex flex-1 items-center justify-center">
                        <div className="relative flex h-[220px] w-[220px] items-center justify-center">
                            {[0, 1, 2].map((i) => (
                                <motion.span
                                    key={i}
                                    className="absolute rounded-full"
                                    style={{ inset: i * 22, background: C.accent, opacity: 0.1 + i * 0.12 }}
                                    animate={{ scale: muted ? 1 : speaking ? [1, 1.1 - i * 0.02, 1] : [1, 1.04, 1] }}
                                    transition={{ repeat: Infinity, duration: speaking ? 1.1 : 2.4, delay: i * 0.15, ease: "easeInOut" }}
                                />
                            ))}
                            <span className="relative flex h-[88px] items-center gap-[5px]">
                                {[0, 1, 2, 3, 4].map((i) => (
                                    <motion.span key={i} className="w-[6px] rounded-full" style={{ background: "#fff" }} animate={{ height: muted ? 8 : [14, 34 + ((i * 13) % 24), 14] }} transition={{ repeat: Infinity, duration: 0.7 + i * 0.09, ease: "easeInOut" }} />
                                ))}
                            </span>
                        </div>
                    </div>
                    <div className="flex min-h-[200px] flex-col justify-end gap-3 px-6 pb-6">
                        <AnimatePresence initial={false}>
                            {recent.map((l, i) => (
                                <motion.div key={l.text} layout initial={{ opacity: 0, y: 14 }} animate={{ opacity: i === recent.length - 1 ? 1 : 0.45, y: 0 }} exit={{ opacity: 0 }}>
                                    <div className="text-[12px] font-medium" style={{ color: l.who === "you" ? C.soft : C.accent }}>
                                        {l.who === "you" ? "You" : "Bastion"}
                                    </div>
                                    <div className="text-[17px] leading-[1.45]">{l.text}</div>
                                </motion.div>
                            ))}
                        </AnimatePresence>
                    </div>
                    <div className="flex items-center justify-center gap-10 pt-2" style={{ paddingBottom: SAFE_BOTTOM + 14 }}>
                        <button onClick={() => setMuted((m) => !m)} className="flex h-[64px] w-[64px] items-center justify-center rounded-full" style={{ background: muted ? C.ink : C.hover }} aria-label={muted ? "Unmute" : "Mute"} data-shot="talk-mute">
                            {muted ? <MicOff size={24} color={C.onInk} /> : <Mic size={24} />}
                        </button>
                        <button onClick={end} className="flex h-[64px] w-[64px] items-center justify-center rounded-full text-white" style={{ background: "#D9443A" }} aria-label="End" data-shot="talk-end">
                            <PhoneOff size={24} />
                        </button>
                    </div>
                </>
            )}
        </motion.div>
    );
}

// Build it -----------------------------------------------------------------------------------------------------------

function BuildSheet({ source, onClose, onMade }: { source: BuildFrom; onClose: () => void; onMade: (w: Workspace) => void }) {
    const phone = usePhone();
    const [project, setProject] = useState(source.from === "x" ? "pitwall" : "fitfight");
    const [agent, setAgent] = useState(agentsToPick[0]);
    const [machine, setMachine] = useState<MachineId>("home");
    const [note, setNote] = useState("");
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <SheetHead title="Build it" onClose={onClose} />
            <div className="flex-1 overflow-y-auto px-4 pt-1" style={{ scrollbarWidth: "none" }}>
                <div className="flex gap-3 rounded-[16px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    {source.from === "x" ? (
                        <span className="flex h-[34px] w-[34px] shrink-0 items-center justify-center rounded-full text-[13px] font-semibold text-white" style={{ background: source.avatar }}>
                            {source.title
                                .split(" ")
                                .map((p) => p[0])
                                .join("")}
                        </span>
                    ) : (
                        <span className="flex h-[34px] w-[34px] shrink-0 items-center justify-center rounded-full" style={{ background: C.sand }}>
                            <Lightbulb size={16} color={C.sandInk} />
                        </span>
                    )}
                    <div className="min-w-0 flex-1">
                        <div className="text-[15px] font-semibold">
                            {source.title}
                            {source.name && (
                                <span className="font-normal" style={{ color: C.faint }}>
                                    {" "}
                                    @{source.name}
                                </span>
                            )}
                        </div>
                        <div className="mt-0.5 line-clamp-3 text-[14px] leading-[1.4]" style={{ color: C.body }}>
                            {source.text}
                        </div>
                    </div>
                </div>

                <FieldLabel>Project</FieldLabel>
                <div className="flex flex-wrap gap-2">
                    {projects.map((p) => (
                        <button
                            key={p.id}
                            onClick={() => setProject(p.id)}
                            className="flex h-[40px] items-center gap-2 rounded-[12px] pl-1.5 pr-3 text-[14.5px]"
                            style={{ background: C.card, boxShadow: `0 0 0 ${project === p.id ? 2 : 1}px ${project === p.id ? C.ink : C.line}` }}
                            data-shot={`build-project-${p.id}`}
                        >
                            <ProjectBadge project={p.id} size={28} />
                            {p.name}
                        </button>
                    ))}
                </div>

                <FieldLabel>Agent</FieldLabel>
                <Segmented id="agent" value={agent} onChange={setAgent} options={agentsToPick.map((a) => ({ id: a, label: a }))} />

                <FieldLabel>Runs on</FieldLabel>
                <Segmented id="build-mac" value={machine} onChange={setMachine} options={(Object.keys(machines) as MachineId[]).map((id) => ({ id, label: machines[id].name }))} />

                <FieldLabel>Note</FieldLabel>
                <textarea
                    value={note}
                    onChange={(e) => setNote(e.target.value)}
                    rows={3}
                    placeholder="What should the agent do with it?"
                    className="w-full resize-none rounded-[16px] p-3.5 text-[16px] leading-[1.45] outline-none placeholder:text-[var(--d1-ph)]"
                    style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}
                    data-shot="build-note"
                />
                <p className="mt-2 px-1 pb-4 text-[12.5px] leading-[1.5]" style={{ color: C.faint }}>
                    {machines[machine].name} makes a new workspace in {projectById[project].repo}, puts the {source.from === "x" ? "post and its media" : "idea"} in its .context folder, and starts {agent} with your note.
                </p>
            </div>
            <div className="px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM }}>
                <button
                    onClick={() => onMade(phone.buildIt({ title: source.ask, from: source.from, project, agent, machine, note: note.trim() }))}
                    className="flex h-[54px] w-full items-center justify-center gap-2 rounded-[18px] text-[17px] font-semibold"
                    style={{ background: C.ink, color: C.onInk }}
                    data-shot="build-start"
                >
                    <Hammer size={19} />
                    Start
                </button>
            </div>
        </div>
    );
}

// Settings and machines ----------------------------------------------------------------------------------------------

type SettingsView = "main" | "voice" | "network";

function SettingsSheet({
    view,
    onView,
    voice,
    onVoice,
    onClose,
    onMachines,
}: {
    view: SettingsView;
    onView: (v: SettingsView) => void;
    voice: { voice: string; music: number };
    onVoice: (v: { voice: string; music: number }) => void;
    onClose: () => void;
    onMachines: () => void;
}) {
    const isDark = useDark();
    const [notify, setNotify] = useState({ approvals: true, finished: true, failures: true, brief: false });
    const [playing, setPlaying] = useState<string | null>(null);
    const [tested, setTested] = useState<Record<string, "testing" | "done">>({});
    const test = (name: string) => {
        setTested((t) => ({ ...t, [name]: "testing" }));
        setTimeout(() => setTested((t) => ({ ...t, [name]: "done" })), 1400);
    };
    const back = (
        <button onClick={() => onView("main")} className="flex items-center text-[16px]" style={{ color: C.accent }} data-shot="settings-back">
            <ChevronLeft size={22} />
            Settings
        </button>
    );
    return (
        <div className="relative flex min-h-0 flex-1 flex-col">
            <AnimatePresence initial={false} mode="popLayout">
                <motion.div key={view} className="flex min-h-0 flex-1 flex-col" initial={{ x: view === "main" ? -40 : 60, opacity: 0 }} animate={{ x: 0, opacity: 1 }} exit={{ opacity: 0 }} transition={spring}>
                    {view === "main" && (
                        <>
                            <SheetHead title="Settings" onClose={onClose} />
                            <div className="flex-1 overflow-y-auto px-4" style={{ paddingBottom: SAFE_BOTTOM, scrollbarWidth: "none" }}>
                                <div className="flex items-center gap-3 px-1 pb-2 pt-1">
                                    <span className="flex h-[48px] w-[48px] items-center justify-center rounded-full text-[19px] font-semibold text-white" style={{ background: C.accent }}>
                                        M
                                    </span>
                                    <div>
                                        <div className="text-[18px] font-semibold">Marc</div>
                                        <div className="text-[13.5px]" style={{ color: C.soft }}>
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
                                                        <span className="rounded-full px-1.5 text-[11px] font-semibold" style={{ background: C.accentSoft, color: C.accent }}>
                                                            In use
                                                        </span>
                                                    )}
                                                </span>
                                                <span className="text-[12.5px]" style={{ color: C.soft }}>
                                                    {a.plan}
                                                </span>
                                            </div>
                                            <Meter label="5-hour window" value={a.fiveHour} note={`Resets at ${a.fiveHourReset}`} />
                                            <Meter label="This week" value={a.week} note={`Resets ${a.weekReset}`} />
                                        </div>
                                    ))}
                                </Card>
                                <FieldLabel>This app</FieldLabel>
                                <List>
                                    <ListRow icon={<AudioLines size={18} />} label="Voice" value={voices.find((v) => v.id === voice.voice)?.name} onClick={() => onView("voice")} shot="settings-voice" />
                                    <ListRow icon={<Wifi size={18} />} label="Network" value={`${network.length} devices`} onClick={() => onView("network")} shot="settings-network" />
                                    <ListRow icon={<Monitor size={18} />} label="Machines" value="2 Macs" onClick={onMachines} shot="settings-machines" />
                                    <ListRow icon={isDark ? <Moon size={18} /> : <Sun size={18} />} label="Appearance" value={`${isDark ? "Dark" : "Light"} · follows iPhone`} />
                                </List>
                                <FieldLabel>Notifications</FieldLabel>
                                <List>
                                    {(
                                        [
                                            ["approvals", "An agent asks to run something"],
                                            ["failures", "An agent stops"],
                                            ["finished", "An agent finishes"],
                                            ["brief", "Morning brief at 8"],
                                        ] as const
                                    ).map(([id, label]) => (
                                        <ListRow key={id} icon={<Bell size={18} />} label={label} right={<Toggle on={notify[id]} onChange={(on) => setNotify((n) => ({ ...n, [id]: on }))} />} />
                                    ))}
                                </List>
                            </div>
                        </>
                    )}
                    {view === "voice" && (
                        <>
                            <SheetHead title="Voice" onClose={onClose} />
                            <div className="-mt-1 px-3">{back}</div>
                            <div className="flex-1 overflow-y-auto px-4" style={{ paddingBottom: SAFE_BOTTOM, scrollbarWidth: "none" }}>
                                <FieldLabel>Your music while talking</FieldLabel>
                                <List>
                                    {musicSteps.map((m, i) => (
                                        <ListRow key={m} label={m} onClick={() => onVoice({ ...voice, music: i })} right={voice.music === i ? <Check size={19} color={C.accent} strokeWidth={2.4} /> : null} shot={`music-${i}`} />
                                    ))}
                                </List>
                                <p className="mt-2 px-1 text-[12.5px] leading-[1.45]" style={{ color: C.faint }}>
                                    Only while you or Bastion speak. The step applies at once, also during a talk.
                                </p>
                                <FieldLabel>Voice</FieldLabel>
                                <List>
                                    {voices.map((v) => (
                                        <ListRow
                                            key={v.id}
                                            label={v.name}
                                            note={playing === v.id ? "Playing a sample…" : v.note}
                                            onClick={() => {
                                                onVoice({ ...voice, voice: v.id });
                                                setPlaying(v.id);
                                                setTimeout(() => setPlaying((p) => (p === v.id ? null : p)), 1600);
                                            }}
                                            right={voice.voice === v.id ? <Check size={19} color={C.accent} strokeWidth={2.4} /> : null}
                                            shot={`voice-${v.id}`}
                                        />
                                    ))}
                                </List>
                            </div>
                        </>
                    )}
                    {view === "network" && (
                        <>
                            <SheetHead title="Network" onClose={onClose} />
                            <div className="-mt-1 flex items-center justify-between px-3">
                                {back}
                                <button onClick={() => network.forEach((d) => !d.offline && test(d.name))} className="h-[32px] rounded-full px-3 text-[14px] font-medium" style={{ background: C.hover }} data-shot="test-all">
                                    Test all
                                </button>
                            </div>
                            <div className="flex-1 overflow-y-auto px-4" style={{ paddingBottom: SAFE_BOTTOM, scrollbarWidth: "none" }}>
                                <FieldLabel>From Home Mac, over Tailscale</FieldLabel>
                                <List>
                                    {network.map((d) => {
                                        const t = tested[d.name];
                                        const speeds = d.down ? { down: d.down, up: d.up } : t === "done" ? { down: "31.6", up: "8.2" } : null;
                                        return (
                                            <div key={d.name} className="flex items-center gap-3 px-4 py-3" style={{ opacity: d.offline ? 0.5 : 1 }}>
                                                <span className="flex h-[34px] w-[34px] items-center justify-center rounded-[10px]" style={{ background: C.sunk }}>
                                                    {d.kind === "phone" ? <Smartphone size={17} color={C.soft} /> : <Laptop size={17} color={C.soft} />}
                                                </span>
                                                <span className="min-w-0 flex-1">
                                                    <span className="block truncate text-[15px] font-medium">{d.name}</span>
                                                    <span className="flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
                                                        <span className="h-[6px] w-[6px] rounded-full" style={{ background: d.offline ? C.faint : d.state.startsWith("Closed") ? dot.working : C.add }} />
                                                        {d.state}
                                                    </span>
                                                </span>
                                                {t === "testing" ? (
                                                    <LoaderCircle size={18} color={C.soft} className="animate-spin" />
                                                ) : speeds ? (
                                                    <span className="text-right text-[12.5px] font-medium tabular-nums leading-[1.35]">
                                                        ↓ {speeds.down} Mbit/s
                                                        <br />↑ {speeds.up} Mbit/s
                                                    </span>
                                                ) : (
                                                    !d.offline && (
                                                        <button onClick={() => test(d.name)} className="text-[14px] font-medium" style={{ color: C.accent }}>
                                                            Test
                                                        </button>
                                                    )
                                                )}
                                            </div>
                                        );
                                    })}
                                </List>
                                <p className="mt-2 px-1 text-[12.5px] leading-[1.5]" style={{ color: C.faint }}>
                                    A test pings the device from the Mac, then measures the speed both ways through the Pitwall app. A device where the app is closed gets the ping only.
                                </p>
                            </div>
                        </>
                    )}
                </motion.div>
            </AnimatePresence>
        </div>
    );
}

function List({ children }: { children: React.ReactNode }) {
    return (
        <div className="d1-list overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
            <style>{`.d1-list > * + * { border-top: 0.5px solid ${C.lineStrong} }`}</style>
            {children}
        </div>
    );
}

function ListRow({ icon, label, note, value, onClick, right, shot }: { icon?: React.ReactNode; label: string; note?: string; value?: string; onClick?: () => void; right?: React.ReactNode; shot?: string }) {
    const inner = (
        <>
            {icon && <span style={{ color: C.soft }}>{icon}</span>}
            <span className="min-w-0 flex-1">
                <span className="block text-[15.5px]">{label}</span>
                {note && (
                    <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                        {note}
                    </span>
                )}
            </span>
            {value && (
                <span className="text-[14px]" style={{ color: C.soft }}>
                    {value}
                </span>
            )}
            {right}
            {onClick && right === undefined && <ChevronRight size={16} color={C.faint} />}
        </>
    );
    return onClick ? (
        <button onClick={onClick} className="flex min-h-[50px] w-full items-center gap-3 px-4 py-2 text-left" data-shot={shot}>
            {inner}
        </button>
    ) : (
        <div className="flex min-h-[50px] items-center gap-3 px-4 py-2">{inner}</div>
    );
}

function Toggle({ on, onChange }: { on: boolean; onChange: (on: boolean) => void }) {
    return (
        <button onClick={() => onChange(!on)} className="relative h-[31px] w-[51px] shrink-0 rounded-full transition-colors" style={{ background: on ? C.add : C.lineStrong }} aria-pressed={on}>
            <motion.span className="absolute top-[2px] h-[27px] w-[27px] rounded-full bg-white" style={{ boxShadow: "0 2px 6px rgba(0,0,0,0.2)" }} animate={{ left: on ? 22 : 2 }} transition={spring} />
        </button>
    );
}

function MachinesSheet({ onClose }: { onClose: () => void }) {
    const phone = usePhone();
    return (
        <div className="flex flex-col px-4" style={{ paddingBottom: SAFE_BOTTOM }} data-shot="machines-sheet">
            <SheetHead title="Machines" onClose={onClose} />
            <FieldLabel>Macs</FieldLabel>
            <div className="flex flex-col gap-2">
                {(Object.keys(machines) as MachineId[]).map((id) => {
                    const m = machines[id];
                    const mine = phone.active.filter((w) => w.machine === id);
                    const working = mine.filter((w) => w.state === "working").length;
                    const needs = mine.filter((w) => w.state === "needs-you").length;
                    return (
                        <div key={id} className="rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                            <div className="flex items-center gap-3">
                                <span className="flex h-[42px] w-[42px] items-center justify-center rounded-[12px]" style={{ background: `color-mix(in srgb, ${m.color} 16%, transparent)` }}>
                                    <Monitor size={21} color={m.color} />
                                </span>
                                <span className="min-w-0 flex-1">
                                    <span className="block text-[16.5px] font-semibold">{m.name}</span>
                                    <span className="flex items-center gap-1.5 text-[13px]" style={{ color: C.add }}>
                                        <span className="h-[6px] w-[6px] rounded-full" style={{ background: C.add }} />
                                        Connected
                                        <span style={{ color: C.faint }}>· {m.short.toLowerCase()}-mac</span>
                                    </span>
                                </span>
                            </div>
                            <div className="mt-3 text-[13.5px]" style={{ color: C.body }}>
                                {mine.length} workspaces · {working} working{needs ? ` · ${needs} needs you` : ""}
                            </div>
                            <div className="mt-2.5 flex flex-col gap-1.5">
                                <MiniBar label="CPU" value={m.cpu} />
                                <MiniBar label="RAM" value={m.memory} />
                            </div>
                        </div>
                    );
                })}
            </div>
            <FieldLabel>Phones</FieldLabel>
            <div className="flex items-center gap-3 rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                <span className="flex h-[42px] w-[42px] items-center justify-center rounded-[12px]" style={{ background: C.sunk }}>
                    <Smartphone size={20} color={C.soft} />
                </span>
                <span>
                    <span className="block text-[16px] font-semibold">This iPhone</span>
                    <span className="block text-[13px]" style={{ color: C.soft }}>
                        Screen only · work runs on your Macs
                    </span>
                </span>
            </div>
        </div>
    );
}
