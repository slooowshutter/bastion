"use client";

// D3 "Stages": the Drawer design, organized by the way to main. The drawer groups workspaces by stage (Building,
// Ready for PR, In review, Ready to merge, Merged), and a row that is ready carries its next step as a pill, so a PR
// is opened or merged from the drawer. In a chat, a slim track under the title shows the four steps and opens the
// Ship sheet: the diff, the checks, the review and the one button that moves the work on.

import { AnimatePresence, animate, motion, useMotionValue, useScroll, useTransform, type PanInfo } from "framer-motion";
import {
    Archive,
    ArchiveRestore,
    ArrowLeft,
    ArrowUp,
    AudioLines,
    BadgeCheck,
    Bell,
    Bot,
    Camera,
    Check,
    ChevronDown,
    ChevronRight,
    CircleAlert,
    CircleCheck,
    Copy,
    Ellipsis,
    ExternalLink,
    Eye,
    FileDiff,
    FileText,
    Folder,
    GitBranch,
    GitMerge,
    GitPullRequest,
    GitPullRequestCreate,
    Globe,
    Hammer,
    Image as ImageIcon,
    LayoutDashboard,
    Lightbulb,
    Link as LinkIcon,
    LoaderCircle,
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
    RotateCw,
    Search,
    Share,
    Smartphone,
    Square,
    SquarePen,
    SquareTerminal,
    Trash2,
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
    machines,
    models,
    musicSteps,
    network,
    projectById,
    projects,
    stageOrder,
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
    id: "d3",
    name: "Stages",
    inspiredBy: "Linear's cycles, GitHub mobile, Conductor",
    idea: "The Drawer, organized by the way to main. Workspaces are grouped by stage, from Building to Merged, and a workspace that is ready carries its next step as a pill: open the PR or merge it right from the drawer. In a chat, a slim track under the title shows Build, PR, Review and Merge; a tap opens the Ship sheet with the diff, the checks and the one button that moves the work on.",
    tryThis: [
        "Open the drawer: Admin charts sits in Ready to merge, tap its Merge pill, then Merge into main",
        "Tap Create PR on Group image sizes in the drawer and watch it move to In review, then Ready to merge",
        "In a chat, tap the Build → PR → Review → Merge track under the title for the Ship sheet",
        "Ideas in the drawer: tap Talk, let Bastion talk, then End to save the idea",
        "Open an idea or an X post and tap Build it to start a workspace from it",
        "Switch to dark mode, and Settings (your name at the bottom of the drawer) to archive after every merge",
    ],
    light: "#FAF9F5",
    dark: "#262624",
};

// Claude's warm paper, its greys and its terracotta; and Claude's warm charcoal for the night.
type Palette = typeof LIGHT;
const LIGHT = {
    bg: "#FAF9F5",
    drawer: "#F1EEE6",
    card: "#FFFFFF",
    sunk: "#F0EDE5",
    ink: "#1F1E1B",
    inkOn: "#FFFFFF",
    body: "#3D3A35",
    soft: "#74706A",
    faint: "#A9A49B",
    line: "rgba(31,30,27,0.08)",
    lineStrong: "rgba(31,30,27,0.14)",
    tint: "rgba(31,30,27,0.06)",
    tintStrong: "rgba(31,30,27,0.09)",
    accent: "#C96442",
    accentSoft: "#F5E6DE",
    accentLine: "#E3B9A6",
    add: "#2F8F55",
    addSoft: "#E5F2E9",
    del: "#C2453A",
    delSoft: "#F9E4E1",
    bubble: "#ECE7DD",
    code: "#EEEAE1",
    sendOff: "#E6E2D9",
    barIdle: "#E4DFD4",
    toast: "#2A2925",
    menu: "rgba(255,255,255,0.94)",
    glass: "rgba(241,238,230,0.6)",
    scrim: "rgba(31,30,27,0.35)",
    mainScrim: "#1F1E1B",
    mutedBadge: "#C9C4BA",
    shadow: "rgba(31,30,27,0.16)",
    talkBg: "#F3EEE4",
    raised: "#FFFFFF",
    review: "#7E57C2",
    reviewSoft: "#EEE7F8",
    build: "#B7791F",
    buildSoft: "#F6ECD9",
    pr: "#2F6FD0",
    prSoft: "#E2ECFA",
};
const DARK: Palette = {
    bg: "#262624",
    drawer: "#1F1E1C",
    card: "#30302E",
    sunk: "#1C1B19",
    ink: "#F4F2EC",
    inkOn: "#1F1E1C",
    body: "#D8D5CD",
    soft: "#A29E95",
    faint: "#6F6B64",
    line: "rgba(255,255,255,0.08)",
    lineStrong: "rgba(255,255,255,0.14)",
    tint: "rgba(255,255,255,0.06)",
    tintStrong: "rgba(255,255,255,0.09)",
    accent: "#D97757",
    accentSoft: "rgba(217,119,87,0.16)",
    accentLine: "rgba(217,119,87,0.45)",
    add: "#5DBB7D",
    addSoft: "rgba(93,187,125,0.14)",
    del: "#E5736A",
    delSoft: "rgba(229,115,106,0.14)",
    bubble: "#3A3936",
    code: "#3A3936",
    sendOff: "#3E3D3A",
    barIdle: "#3B3A37",
    toast: "#3C3B38",
    menu: "rgba(52,51,48,0.96)",
    glass: "rgba(20,20,19,0.55)",
    scrim: "rgba(0,0,0,0.5)",
    mainScrim: "#000000",
    mutedBadge: "#4A4844",
    shadow: "rgba(0,0,0,0.45)",
    talkBg: "#1A1918",
    raised: "#4A4946",
    review: "#A98BEA",
    reviewSoft: "rgba(169,139,234,0.15)",
    build: "#E0A440",
    buildSoft: "rgba(224,164,64,0.14)",
    pr: "#6EA0F0",
    prSoft: "rgba(110,160,240,0.15)",
};
const DOT_LIGHT: Record<AgentState, string> = { "needs-you": "#D9622B", failed: "#C9433A", working: "#D49A1A", unread: "#3A78DC", idle: "#C3BEB4" };
const DOT_DARK: Record<AgentState, string> = { "needs-you": "#EE7A45", failed: "#E5736A", working: "#E3AE3A", unread: "#6EA0F0", idle: "#5C5953" };

// ponytail: one palette object, swapped in place on each render of the root, so every part reads `C` as before.
// The mode only changes through the root (it reads the page's context), so no part can draw with a stale palette.
const C: Palette = { ...LIGHT };
const dot: Record<AgentState, string> = { ...DOT_LIGHT };

const spring = { type: "spring" as const, stiffness: 420, damping: 40 };
const DRAWER = 322;
const serif = "var(--font-new-york)";
const mono = "var(--font-sf-mono)";

// The way to main --------------------------------------------------------------------------------------------------

type StageInfo = { label: string; icon: React.ComponentType<{ size?: number; color?: string; strokeWidth?: number }>; color: () => string; soft: () => string };
const stages: Record<Stage, StageInfo> = {
    building: { label: "Building", icon: Hammer, color: () => C.build, soft: () => C.buildSoft },
    "ready-for-pr": { label: "Ready for PR", icon: GitPullRequestCreate, color: () => C.pr, soft: () => C.prSoft },
    "in-review": { label: "In review", icon: Eye, color: () => C.review, soft: () => C.reviewSoft },
    "ready-to-merge": { label: "Ready to merge", icon: GitMerge, color: () => C.add, soft: () => C.addSoft },
    merged: { label: "Merged", icon: CircleCheck, color: () => C.soft, soft: () => C.tint },
};
const steps = ["Build", "PR", "Review", "Merge"] as const;
/** How far a stage is on the track: the steps done, and the step it is on (4 when it is in main). */
const progress: Record<Stage, { done: number; at: number; waiting: boolean }> = {
    building: { done: 0, at: 0, waiting: false },
    "ready-for-pr": { done: 1, at: 1, waiting: true },
    "in-review": { done: 2, at: 2, waiting: false },
    "ready-to-merge": { done: 3, at: 3, waiting: true },
    merged: { done: 4, at: 4, waiting: false },
};
type Check = { name: string; state: "passing" | "running" | "failing" | "note" };
function checksOf(w: Workspace): Check[] {
    if (!w.pr) return [];
    const run = w.checks ?? "passing";
    return [
        { name: "Type check", state: run === "running" ? "passing" : "passing" },
        { name: "Unit tests", state: run === "failing" ? "failing" : run === "running" ? "running" : "passing" },
        { name: "Build", state: run === "running" ? "running" : "passing" },
        { name: "Second agent review", state: w.review ? "note" : run === "running" ? "running" : "passing" },
    ];
}
/** The files of a workspace: those of its chat when it shows them, else a fair split of its counts. */
function filesOf(w: Workspace, blocks: Block[]): ChangedFile[] {
    const shown = blocks.find((b): b is Extract<Block, { kind: "changes" }> => b.kind === "changes");
    if (shown) return shown.files;
    const folder = w.branch.split("/")[1] ?? "app";
    if (!w.added && !w.removed) return [];
    return [
        { path: `src/${folder}/index.ts`, added: Math.round(w.added * 0.55), removed: Math.round(w.removed * 0.6), status: "modified" },
        { path: `src/${folder}/view.tsx`, added: Math.round(w.added * 0.3), removed: Math.round(w.removed * 0.4), status: "modified" },
        { path: `src/${folder}/${folder}.test.ts`, added: w.added - Math.round(w.added * 0.55) - Math.round(w.added * 0.3), removed: 0, status: "added" },
    ];
}

type Page =
    | { kind: "chat" }
    | { kind: "home" }
    | { kind: "needs" }
    | { kind: "ideas" }
    | { kind: "idea"; id: string }
    | { kind: "post"; id: string }
    | { kind: "talk"; id: string };
type IdeasTab = "ideas" | "talks" | "asks";
type Sheet = null | "chats" | "plus" | "model" | "terminal" | "new" | "changes" | "settings" | "machines";
type BuildFrom = { kind: "idea"; id: string } | { kind: "post"; id: string };

export default function Design() {
    const dark = useDark();
    Object.assign(C, dark ? DARK : LIGHT);
    Object.assign(dot, dark ? DOT_DARK : DOT_LIGHT);

    const phone = usePhone();
    const [chatId, setChatId] = useState("c-rule");
    const [page, setPage] = useState<Page>({ kind: "chat" });
    const [ideasTab, setIdeasTab] = useState<IdeasTab>("ideas");
    const [sheet, setSheet] = useState<Sheet>(null);
    const [shipFor, setShipFor] = useState<string | null>(null);
    const [buildFrom, setBuildFrom] = useState<BuildFrom | null>(null);
    const [talking, setTalking] = useState(false);
    const [menuFor, setMenuFor] = useState<string | null>(null);
    const [autoArchive, setAutoArchive] = useState(false);
    const [notice, setNotice] = useState<string | null>(null);
    const x = useMotionValue(0);
    const [drawerOpen, setDrawerOpen] = useState(false);

    useEffect(() => {
        if (!notice) return;
        const timer = setTimeout(() => setNotice(null), 2600);
        return () => clearTimeout(timer);
    }, [notice]);

    const openDrawer = (open: boolean) => {
        setDrawerOpen(open);
        animate(x, open ? DRAWER : 0, spring);
    };
    const openChat = (id: string) => {
        setChatId(id);
        setPage({ kind: "chat" });
        openDrawer(false);
    };
    const go = (next: Page) => {
        setPage(next);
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

    const dim = useTransform(x, [0, DRAWER], [0, dark ? 0.5 : 0.32]);
    const radius = useTransform(x, [0, DRAWER], [0, 28]);
    const drawerShift = useTransform(x, [0, DRAWER], [-60, 0]);
    const menu = () => openDrawer(true);
    const back = () => setPage({ kind: "ideas" });

    const pageView = () => {
        switch (page.kind) {
            case "home":
                return <Dashboard onMenu={menu} onChat={openChat} onShip={setShipFor} />;
            case "needs":
                return <NeedsYou onMenu={menu} onChat={openChat} onShip={setShipFor} />;
            case "ideas":
                return (
                    <IdeasPage
                        tab={ideasTab}
                        onTab={setIdeasTab}
                        onMenu={menu}
                        onIdea={(id) => setPage({ kind: "idea", id })}
                        onPost={(id) => setPage({ kind: "post", id })}
                        onTalkPage={(id) => setPage({ kind: "talk", id })}
                        onTalk={() => setTalking(true)}
                        onVoice={() => setSheet("settings")}
                        onWorkspace={openChat}
                        onSaved={() => setNotice("Saved to Ideas")}
                    />
                );
            case "idea":
                return (
                    <IdeaPage
                        id={page.id}
                        onBack={back}
                        onBuild={() => setBuildFrom({ kind: "idea", id: page.id })}
                        onTalk={(id) => setPage({ kind: "talk", id })}
                        onDeleted={() => {
                            back();
                            setNotice("Idea deleted");
                        }}
                        onShared={() => setNotice("Link copied")}
                    />
                );
            case "post":
                return <PostPage id={page.id} onBack={back} onBuild={() => setBuildFrom({ kind: "post", id: page.id })} />;
            case "talk":
                return <TalkPage id={page.id} onBack={back} onResume={() => setTalking(true)} />;
            case "chat":
                return current ? (
                    <ChatView
                        key={chatId}
                        chatId={chatId}
                        onMenu={menu}
                        onSheet={setSheet}
                        onShip={() => setShipFor(current.workspace.id)}
                        onNewChat={() => setChatId(phone.newChat(current.workspace.id).id)}
                    />
                ) : (
                    <EmptyChat onMenu={menu} onNew={() => setSheet("new")} />
                );
        }
    };
    const pageKey = page.kind === "chat" ? `chat-${chatId}` : "id" in page ? `${page.kind}-${page.id}` : page.kind;
    const pushed = page.kind === "idea" || page.kind === "post" || page.kind === "talk";

    return (
        <div
            className="relative h-full w-full overflow-hidden"
            style={{ background: C.drawer, color: C.ink, ["--ph" as string]: C.faint, ["--code" as string]: C.code, ["--fileline" as string]: C.accentLine }}
        >
            <style>{`.d3-file{color:${C.accent};font-family:${mono};font-size:14px}`}</style>
            <motion.div className="absolute inset-y-0 left-0" style={{ width: DRAWER, x: drawerShift }}>
                <Drawer
                    currentChat={chatId}
                    page={page}
                    onChat={openChat}
                    onPlace={(kind) => go({ kind })}
                    onNew={() => setSheet("new")}
                    onMenu={setMenuFor}
                    onShip={setShipFor}
                    onSettings={() => setSheet("settings")}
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
                        initial={page.kind === "chat" ? { opacity: 0 } : { opacity: 0, x: pushed ? 70 : 0 }}
                        animate={{ opacity: 1, x: 0 }}
                        exit={{ opacity: 0 }}
                        transition={{ duration: 0.22, ease: "easeOut" }}
                    >
                        {pageView()}
                    </motion.div>
                </AnimatePresence>
                <motion.div
                    className="absolute inset-0 z-40"
                    style={{ background: C.mainScrim, opacity: dim, pointerEvents: drawerOpen ? "auto" : "none" }}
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
                            onShip={() => {
                                setSheet(null);
                                setShipFor(current.workspace.id);
                            }}
                        />
                    </SheetShell>
                )}
                {sheet === "model" && current && (
                    <SheetShell key="model" onClose={() => setSheet(null)}>
                        <ModelSheet chatId={chatId} onDone={() => setSheet(null)} />
                    </SheetShell>
                )}
                {sheet === "terminal" && (
                    <SheetShell key="terminal" onClose={() => setSheet(null)} terminal tall>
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
                {sheet === "settings" && (
                    <SheetShell key="settings" onClose={() => setSheet(null)} tall>
                        <SettingsSheet autoArchive={autoArchive} onAutoArchive={setAutoArchive} onClose={() => setSheet(null)} onMachines={() => setSheet("machines")} />
                    </SheetShell>
                )}
                {sheet === "machines" && (
                    <SheetShell key="machines" onClose={() => setSheet(null)}>
                        <MachinesSheet onClose={() => setSheet(null)} />
                    </SheetShell>
                )}
                {sheet === "plus" && (
                    <SheetShell key="plus" onClose={() => setSheet(null)}>
                        <PlusSheet
                            onPick={(what) => {
                                if (what === "terminal" || what === "changes") setSheet(what);
                                else {
                                    window.dispatchEvent(new CustomEvent("d3-attach", { detail: what }));
                                    setSheet(null);
                                }
                            }}
                        />
                    </SheetShell>
                )}
            </AnimatePresence>

            <AnimatePresence>
                {shipFor && (
                    <SheetShell key={`ship-${shipFor}`} onClose={() => setShipFor(null)} tall>
                        <ShipSheet
                            workspaceId={shipFor}
                            autoArchive={autoArchive}
                            onClose={() => setShipFor(null)}
                            onOpenChat={(id) => {
                                setShipFor(null);
                                openChat(id);
                            }}
                        />
                    </SheetShell>
                )}
                {buildFrom && (
                    <SheetShell key="build" onClose={() => setBuildFrom(null)} tall>
                        <BuildItSheet
                            from={buildFrom}
                            onClose={() => setBuildFrom(null)}
                            onMade={(w) => {
                                setBuildFrom(null);
                                openChat(w.chats[0].id);
                                setNotice(`Started ${w.name}`);
                            }}
                        />
                    </SheetShell>
                )}
            </AnimatePresence>

            <AnimatePresence>
                {talking && (
                    <TalkScreen
                        key="talk"
                        onEnd={(idea) => {
                            setTalking(false);
                            if (idea) {
                                setPage({ kind: "idea", id: idea.id });
                                openDrawer(false);
                                setNotice("Saved to Ideas");
                            }
                        }}
                    />
                )}
            </AnimatePresence>

            <AnimatePresence>
                {menuFor && (
                    <ContextMenu
                        workspaceId={menuFor}
                        onClose={() => setMenuFor(null)}
                        onShip={() => {
                            setShipFor(menuFor);
                            setMenuFor(null);
                        }}
                        onTerminal={() => {
                            setMenuFor(null);
                            setSheet("terminal");
                        }}
                    />
                )}
            </AnimatePresence>

            <UndoToast />
            <AnimatePresence>
                {notice && !phone.lastArchived && (
                    <motion.div
                        key={notice}
                        className="absolute left-1/2 z-[95] flex h-[44px] max-w-[340px] -translate-x-1/2 items-center gap-2.5 rounded-full pl-4 pr-5 text-white"
                        style={{ top: SAFE_TOP - 4, background: C.toast, boxShadow: "0 12px 30px rgba(0,0,0,0.25)" }}
                        initial={{ y: -60, opacity: 0, scale: 0.9 }}
                        animate={{ y: 0, opacity: 1, scale: 1 }}
                        exit={{ y: -60, opacity: 0, scale: 0.9 }}
                        transition={spring}
                    >
                        <Check size={17} color="#9ED6AF" strokeWidth={2.4} />
                        <span className="truncate text-[14.5px]">{notice}</span>
                    </motion.div>
                )}
            </AnimatePresence>
        </div>
    );
}

// The drawer ---------------------------------------------------------------------------------------------------------

type Place = "home" | "needs" | "ideas";

function Drawer({
    currentChat,
    page,
    onChat,
    onPlace,
    onNew,
    onMenu,
    onShip,
    onSettings,
    onMachines,
}: {
    currentChat: string;
    page: Page;
    onChat: (id: string) => void;
    onPlace: (place: Place) => void;
    onNew: () => void;
    onMenu: (id: string) => void;
    onShip: (id: string) => void;
    onSettings: () => void;
    onMachines: () => void;
}) {
    const phone = usePhone();
    const [query, setQuery] = useState("");
    const [showMerged, setShowMerged] = useState(false);
    const [showArchived, setShowArchived] = useState(false);
    const q = query.trim().toLowerCase();
    const match = (w: Workspace) => !q || w.name.toLowerCase().includes(q) || w.branch.includes(q) || w.chats.some((c) => c.title.toLowerCase().includes(q));
    const list = phone.active.filter(match);
    const waits = (w: Workspace) => w.state === "needs-you" || w.state === "failed";
    const needs = list.filter(waits);
    const pinned = list.filter((w) => !waits(w) && w.pinned);
    const rest = list.filter((w) => !waits(w) && !w.pinned);
    const shipReady = phone.active.filter((w) => w.stage === "ready-to-merge").length;
    const onIdeas = page.kind === "ideas" || page.kind === "idea" || page.kind === "post" || page.kind === "talk";
    const item = (w: Workspace) => <WorkspaceItem key={w.id} workspace={w} currentChat={currentChat} page={page} onChat={onChat} onMenu={onMenu} onShip={onShip} />;

    return (
        <div className="flex h-full select-none flex-col" style={{ paddingTop: SAFE_TOP }}>
            <div className="px-4 pb-2 pt-1">
                <label className="flex h-[40px] items-center gap-2 rounded-[12px] px-3" style={{ background: C.tint }}>
                    <Search size={17} color={C.soft} strokeWidth={2} />
                    <input
                        value={query}
                        onChange={(e) => setQuery(e.target.value)}
                        placeholder="Search workspaces and chats"
                        className="min-w-0 flex-1 bg-transparent text-[16px] outline-none placeholder:text-[color:var(--ph)]"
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
                <div className="flex flex-col px-2 pb-1">
                    <DrawerAction icon={<LayoutDashboard size={19} strokeWidth={1.8} />} label="Home" active={page.kind === "home"} onClick={() => onPlace("home")} shot="drawer-home" />
                    <DrawerAction icon={<Bell size={19} strokeWidth={1.8} />} label="Needs you" active={page.kind === "needs"} onClick={() => onPlace("needs")} shot="drawer-needs" badge={phone.needsYou.length + shipReady || undefined} />
                    <DrawerAction icon={<Lightbulb size={19} strokeWidth={1.8} />} label="Ideas" active={onIdeas} onClick={() => onPlace("ideas")} shot="drawer-ideas" note={`${phone.ideas.length}`} />
                    <DrawerAction icon={<SquarePen size={19} strokeWidth={1.8} />} label="New workspace" onClick={onNew} shot="drawer-new" />
                </div>

                {needs.length > 0 && <Section title="Needs you" count={needs.length} color={dot["needs-you"]} icon={Bell} />}
                {needs.map(item)}
                {pinned.length > 0 && <Section title="Pinned" count={pinned.length} icon={Pin} />}
                {pinned.map(item)}
                {stageOrder
                    .filter((s) => s !== "merged")
                    .map((s) => {
                        const items = rest.filter((w) => w.stage === s);
                        if (!items.length) return null;
                        return (
                            <motion.div key={s} layout="position">
                                <Section title={stages[s].label} count={items.length} color={stages[s].color()} icon={stages[s].icon} />
                                {items.map(item)}
                            </motion.div>
                        );
                    })}
                {(() => {
                    const merged = rest.filter((w) => w.stage === "merged");
                    if (!merged.length) return null;
                    return (
                        <div className="mt-1">
                            <button onClick={() => setShowMerged((v) => !v)} className="flex w-full items-center gap-2 px-5 pb-1 pt-4 text-left" data-shot="drawer-merged">
                                <CircleCheck size={13} color={C.soft} strokeWidth={2.2} />
                                <span className="text-[13px] font-medium" style={{ color: C.soft }}>
                                    Merged
                                </span>
                                <span className="text-[12.5px] tabular-nums" style={{ color: C.faint }}>
                                    {merged.length}
                                </span>
                                <motion.span className="ml-auto" animate={{ rotate: showMerged ? 90 : 0 }} transition={spring}>
                                    <ChevronRight size={14} color={C.faint} />
                                </motion.span>
                            </button>
                            <AnimatePresence initial={false}>
                                {showMerged && (
                                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} className="overflow-hidden">
                                        {merged.map(item)}
                                    </motion.div>
                                )}
                            </AnimatePresence>
                        </div>
                    );
                })()}
                {list.length === 0 && <div className="px-5 py-8 text-center text-[14px]" style={{ color: C.soft }}>Nothing matches “{query}”.</div>}

                {phone.archived.length > 0 && (
                    <div className="mt-3 px-2">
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
                                                    {w.stage === "merged" ? `Merged${w.pr ? ` · PR #${w.pr}` : ""}` : stages[w.stage].label} · {w.age} ago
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

            <div className="mx-3 flex items-center gap-1 border-t pt-2" style={{ borderColor: C.line, marginBottom: SAFE_BOTTOM - 6 }}>
                <button onClick={onSettings} className="flex min-w-0 flex-1 items-center gap-3 rounded-[12px] px-2 py-1.5 text-left" data-shot="drawer-settings">
                    <span className="flex h-[34px] w-[34px] shrink-0 items-center justify-center rounded-full text-[14px] font-semibold text-white" style={{ background: C.accent }}>
                        M
                    </span>
                    <span className="min-w-0 flex-1">
                        <span className="block text-[15px] font-medium">Marc</span>
                        <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                            Account b · {account.plan}
                        </span>
                    </span>
                    <UsageRing value={account.fiveHour} />
                </button>
                <button onClick={onMachines} className="flex h-[44px] w-[44px] shrink-0 items-center justify-center rounded-[12px]" aria-label="Machines" data-shot="drawer-machines">
                    <span className="relative">
                        <Monitor size={20} color={C.soft} strokeWidth={1.8} />
                        <span className="absolute -right-[3px] -top-[2px] flex gap-[2px]">
                            {(Object.keys(machines) as MachineId[]).map((id) => (
                                <span key={id} className="h-[6px] w-[6px] rounded-full" style={{ background: machines[id].color, boxShadow: `0 0 0 1.5px ${C.drawer}` }} />
                            ))}
                        </span>
                    </span>
                </button>
            </div>
        </div>
    );
}

function DrawerAction({ icon, label, active, onClick, shot, badge, note }: { icon: React.ReactNode; label: string; active?: boolean; onClick: () => void; shot: string; badge?: number; note?: string }) {
    return (
        <button onClick={onClick} className="flex h-[44px] items-center gap-3 rounded-[12px] px-3 text-left transition-opacity active:opacity-60" style={{ background: active ? C.tintStrong : undefined }} data-shot={shot}>
            <span style={{ color: C.ink }}>{icon}</span>
            <span className="flex-1 text-[16px] font-medium">{label}</span>
            {badge ? (
                <span className="flex h-[20px] min-w-[20px] items-center justify-center rounded-full px-1.5 text-[12px] font-semibold text-white" style={{ background: dot["needs-you"] }}>
                    {badge}
                </span>
            ) : note ? (
                <span className="text-[13px] tabular-nums" style={{ color: C.faint }}>
                    {note}
                </span>
            ) : null}
        </button>
    );
}

function Section({ title, count: n, color, icon: Icon }: { title: string; count?: number; color?: string; icon?: StageInfo["icon"] }) {
    return (
        <div className="flex items-center gap-2 px-5 pb-1 pt-4">
            {Icon && <Icon size={13} color={color ?? C.soft} strokeWidth={2.2} />}
            <span className="text-[13px] font-medium" style={{ color: C.soft }}>
                {title}
            </span>
            {n !== undefined && (
                <span className="text-[12.5px] tabular-nums" style={{ color: C.faint }}>
                    {n}
                </span>
            )}
        </div>
    );
}

/** The next step of a workspace that is ready, as a pill on its row: Create PR, or Merge. */
function StagePill({ workspace: w, onShip }: { workspace: Workspace; onShip: (id: string) => void }) {
    const phone = usePhone();
    const [opening, setOpening] = useState(false);
    if (w.stage === "ready-for-pr")
        return (
            <button
                onClick={(e) => {
                    e.stopPropagation();
                    setOpening(true);
                    phone.createPR(w.id);
                }}
                disabled={opening}
                className="flex h-[28px] shrink-0 items-center gap-1 rounded-full px-2.5 text-[12.5px] font-semibold"
                style={{ background: C.prSoft, color: C.pr }}
                data-shot={`pill-pr-${w.id}`}
            >
                {opening ? <LoaderCircle size={13} className="animate-spin" /> : <GitPullRequestCreate size={13} strokeWidth={2.2} />}
                {opening ? "Opening" : "Create PR"}
            </button>
        );
    if (w.stage === "ready-to-merge")
        return (
            <button
                onClick={(e) => {
                    e.stopPropagation();
                    onShip(w.id);
                }}
                className="flex h-[28px] shrink-0 items-center gap-1 rounded-full px-2.5 text-[12.5px] font-semibold text-white"
                style={{ background: C.add }}
                data-shot={`pill-merge-${w.id}`}
            >
                <GitMerge size={13} strokeWidth={2.2} />
                Merge
            </button>
        );
    if (w.stage === "in-review")
        return (
            <span className="flex h-[24px] shrink-0 items-center gap-1 rounded-full px-2 text-[11.5px] font-medium" style={{ background: C.reviewSoft, color: C.review }}>
                {w.checks === "running" ? <LoaderCircle size={11} className="animate-spin" /> : <Eye size={11} />}#{w.pr}
            </span>
        );
    return null;
}

function WorkspaceItem({
    workspace: w,
    currentChat,
    page,
    onChat,
    onMenu,
    onShip,
}: {
    workspace: Workspace;
    currentChat: string;
    page: Page;
    onChat: (id: string) => void;
    onMenu: (id: string) => void;
    onShip: (id: string) => void;
}) {
    const phone = usePhone();
    const holds = w.chats.some((c) => c.id === currentChat) && page.kind === "chat";
    const [open, setOpen] = useState(holds && w.chats.length > 1);
    const press = useRef<ReturnType<typeof setTimeout> | null>(null);
    const held = useRef(false);
    const first = w.chats.find((c) => c.state === w.state) ?? w.chats[0];
    const pill = w.stage === "ready-for-pr" || w.stage === "ready-to-merge" || w.stage === "in-review";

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

    return (
        <motion.div layout="position" className="px-2" transition={spring}>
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
                    style={{ background: holds ? C.tintStrong : C.drawer }}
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
                    <ProjectBadge project={w.project} size={30} state={w.state} />
                    <div className="min-w-0 flex-1">
                        <div className="flex items-baseline gap-2">
                            <span className={`truncate text-[15.5px] ${w.state === "unread" || w.state === "needs-you" ? "font-semibold" : "font-medium"}`}>{w.name}</span>
                            {!pill && (
                                <span className="ml-auto shrink-0 text-[12.5px] tabular-nums" style={{ color: C.faint }}>
                                    {w.age}
                                </span>
                            )}
                        </div>
                        <div className="truncate text-[13px]" style={{ color: w.state === "needs-you" ? dot["needs-you"] : w.state === "failed" ? dot.failed : C.soft }}>
                            {w.state === "working" ? (
                                <Shimmer text={w.detail} />
                            ) : w.stage === "in-review" && w.checks === "running" ? (
                                "Checks are running"
                            ) : w.stage === "ready-to-merge" ? (
                                <span>
                                    <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span> · checks pass
                                </span>
                            ) : (
                                w.detail
                            )}
                        </div>
                    </div>
                    {pill ? (
                        <span className="pr-1.5">
                            <StagePill workspace={w} onShip={onShip} />
                        </span>
                    ) : w.chats.length > 1 ? (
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
                                const on = c.id === currentChat && page.kind === "chat";
                                return (
                                    <button
                                        key={c.id}
                                        onClick={() => onChat(c.id)}
                                        className="flex h-[38px] items-center gap-2.5 rounded-[10px] px-2.5 text-left"
                                        style={{ background: on ? C.tintStrong : undefined }}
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
        </motion.div>
    );
}

function ContextMenu({ workspaceId, onClose, onTerminal, onShip }: { workspaceId: string; onClose: () => void; onTerminal: () => void; onShip: () => void }) {
    const phone = usePhone();
    const w = phone.workspace(workspaceId);
    if (!w) return null;
    const hasUnread = w.chats.some((c) => c.state === "unread");
    const S = stages[w.stage];
    const items = [
        { id: "ship", label: w.stage === "ready-for-pr" ? "Create PR" : w.stage === "ready-to-merge" ? "Merge" : "Ship", icon: <S.icon size={18} />, run: onShip, keep: true },
        { id: "pin", label: w.pinned ? "Unpin" : "Pin", icon: w.pinned ? <PinOff size={18} /> : <Pin size={18} />, run: () => phone.togglePin(w.id) },
        { id: "read", label: "Mark as read", icon: <MailOpen size={18} />, run: () => phone.markRead(w.id), off: !hasUnread },
        { id: "terminal", label: "Open terminal", icon: <SquareTerminal size={18} />, run: onTerminal, keep: true },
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
                    <div className="mt-3">
                        <Track workspace={w} compact />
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
                                if (!item.keep) onClose();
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
                    className="absolute inset-x-4 z-[96] flex h-[50px] items-center gap-3 rounded-[16px] pl-4 pr-2 text-white"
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

// The track: Build → PR → Review → Merge ---------------------------------------------------------------------------

/** The four steps to main, as four slim bars with their names. The step that is on fills, the one that waits glows. */
function Track({ workspace: w, compact, big }: { workspace: Workspace; compact?: boolean; big?: boolean }) {
    const p = progress[w.stage];
    const label = (i: number) => (i === 1 && w.pr ? `PR #${w.pr}` : steps[i]);
    return (
        <div className={`flex ${big ? "gap-2" : "gap-1.5"}`}>
            {steps.map((name, i) => {
                const done = i < p.done;
                const on = i === p.at && p.at < 4;
                const color = done ? (w.stage === "merged" ? C.add : C.accent) : on ? (p.waiting ? C.accent : stages[w.stage].color()) : C.lineStrong;
                return (
                    <div key={name} className="min-w-0 flex-1">
                        <div className={`relative overflow-hidden rounded-full ${big ? "h-[6px]" : "h-[3px]"}`} style={{ background: C.lineStrong }}>
                            <motion.div
                                className="absolute inset-y-0 left-0 rounded-full"
                                initial={false}
                                animate={{ width: done ? "100%" : on ? (p.waiting ? "100%" : "55%") : "0%", background: color }}
                                transition={{ duration: 0.6, ease: [0.2, 0.8, 0.2, 1], delay: done ? i * 0.12 : 0 }}
                            />
                            {on && !p.waiting && (
                                <motion.div
                                    className="absolute inset-y-0 w-[40%] rounded-full"
                                    style={{ background: `linear-gradient(90deg, transparent, ${color}, transparent)` }}
                                    animate={{ x: ["-100%", "260%"] }}
                                    transition={{ repeat: Infinity, duration: 1.6, ease: "linear" }}
                                />
                            )}
                            {on && p.waiting && <motion.div className="absolute inset-0 rounded-full" style={{ background: C.inkOn }} animate={{ opacity: [0, 0.35, 0] }} transition={{ repeat: Infinity, duration: 1.8 }} />}
                        </div>
                        {!compact && (
                            <div
                                className={`mt-1 truncate ${big ? "text-[12.5px]" : "text-[11px]"} ${on || done ? "font-medium" : ""}`}
                                style={{ color: on ? (p.waiting ? C.accent : stages[w.stage].color()) : done ? C.body : C.faint }}
                            >
                                {done && w.stage === "merged" && i === 3 ? "Merged" : label(i)}
                            </div>
                        )}
                    </div>
                );
            })}
        </div>
    );
}

/** The track under the title of a chat, with the next step at its end. A tap opens the Ship sheet. */
function TrackBar({ workspace: w, onShip }: { workspace: Workspace; onShip: () => void }) {
    const next =
        w.stage === "ready-for-pr"
            ? { text: "Create PR", color: C.pr, icon: GitPullRequestCreate }
            : w.stage === "ready-to-merge"
              ? { text: "Merge", color: C.add, icon: GitMerge }
              : w.stage === "in-review"
                ? { text: w.checks === "running" ? "Checks" : "Review", color: C.review, icon: w.checks === "running" ? LoaderCircle : Eye }
                : w.stage === "merged"
                  ? { text: "In main", color: C.add, icon: CircleCheck }
                  : { text: "Ship", color: C.soft, icon: null };
    const Icon = next.icon;
    return (
        <button onClick={onShip} className="flex w-full items-center gap-3 px-5 pb-2 pt-1 text-left" data-shot="track" data-nopan>
            <div className="min-w-0 flex-1">
                <Track workspace={w} />
            </div>
            <span
                className="flex h-[26px] shrink-0 items-center gap-1 rounded-full px-2.5 text-[12.5px] font-semibold"
                style={{ background: w.stage === "ready-to-merge" ? C.add : w.stage === "ready-for-pr" ? C.prSoft : C.tint, color: w.stage === "ready-to-merge" ? "#fff" : next.color }}
            >
                {Icon && <Icon size={13} strokeWidth={2.3} className={w.checks === "running" && w.stage === "in-review" ? "animate-spin" : ""} />}
                {next.text}
                {!Icon && <ChevronRight size={13} strokeWidth={2.3} />}
            </span>
        </button>
    );
}

// The chat -----------------------------------------------------------------------------------------------------------

function ChatView({ chatId, onMenu, onSheet, onShip, onNewChat }: { chatId: string; onMenu: () => void; onSheet: (s: Sheet) => void; onShip: () => void; onNewChat: () => void }) {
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
            <header className="relative z-10" style={{ paddingTop: SAFE_TOP - 4, background: C.bg }}>
                <div className="flex items-end px-2 pb-1">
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
                </div>
                <TrackBar workspace={w} onShip={onShip} />
                <span className="pointer-events-none absolute inset-x-0 top-full h-5" style={{ background: `linear-gradient(${C.bg}, transparent)` }} />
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
    const starters = ["Review the changes on this branch", "Run the tests and fix what fails", "Write the PR description"];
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
                {starters.map((s) => (
                    <button key={s} onClick={() => found && phone.send(found.chat.id, s)} className="rounded-[14px] px-4 py-3 text-left text-[15px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.body }}>
                        {s}
                    </button>
                ))}
            </div>
        </div>
    );
}

const richCode = "rounded-[6px] px-[5px] py-[1px] text-[14px] bg-[color:var(--code)]";
const richFile = "d3-file underline decoration-[color:var(--fileline)] decoration-[1.5px] underline-offset-[3px]";

function BlockView({ block: b, onChanges }: { block: Block; onChanges: () => void }) {
    const prose = "text-[16.5px] leading-[1.6]";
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
                    <Rich text={b.text} code={richCode} bold="font-semibold" file={richFile} />
                </div>
            );
        case "list":
            return (
                <ul className={`${prose} flex flex-col gap-2`} style={{ color: C.body }}>
                    {b.items.map((item) => (
                        <li key={item} className="flex gap-3">
                            <span className="mt-[11px] h-[5px] w-[5px] shrink-0 rounded-full" style={{ background: C.faint }} />
                            <span>
                                <Rich text={item} code={richCode} bold="font-semibold" file={richFile} />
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
}

/** Claude's mark while it works: a small star that turns. */
function Spark({ size = 18 }: { size?: number }) {
    return (
        <motion.svg width={size} height={size} viewBox="0 0 24 24" animate={{ rotate: 360 }} transition={{ repeat: Infinity, duration: 3.2, ease: "linear" }}>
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
                animation: "d3-shimmer 1.8s linear infinite",
                WebkitBackgroundClip: "text",
            }}
        >
            <style>{`@keyframes d3-shimmer{from{background-position:100% 0}to{background-position:-150% 0}}`}</style>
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
        <button onClick={onOpen} className="overflow-hidden rounded-[16px] text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-shot="changes">
            <div className="flex items-center gap-2.5 px-4 pb-2 pt-3">
                <FileDiff size={17} color={C.accent} />
                <span className="flex-1 text-[15px] font-medium">{files.length} files changed</span>
                <span className="text-[13px] tabular-nums" style={{ fontFamily: mono }}>
                    <span style={{ color: C.add }}>+{added}</span> <span style={{ color: C.del }}>−{removed}</span>
                </span>
                <ChevronRight size={16} color={C.faint} />
            </div>
            {files.map((f) => (
                <FileLine key={f.path} file={f} />
            ))}
        </button>
    );
}

function FileLine({ file: f }: { file: ChangedFile }) {
    const name = f.path.split("/").pop();
    const dir = f.path.slice(0, f.path.length - (name?.length ?? 0));
    return (
        <div className="flex items-center gap-2 border-t px-4 py-2 text-[13px]" style={{ borderColor: C.line, fontFamily: mono }}>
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
}

function DiffBar({ added, removed }: { added: number; removed: number }) {
    const total = Math.max(1, added + removed);
    const boxes = 5;
    const green = Math.round((added / total) * boxes);
    return (
        <span className="flex gap-[2px]">
            {Array.from({ length: boxes }, (_, i) => (
                <span key={i} className="h-[8px] w-[8px] rounded-[2px]" style={{ background: i < green ? C.add : C.del, opacity: 0.85 }} />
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
            style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, 0 10px 30px ${C.shadow}` }}
            initial={{ y: 30, opacity: 0, scale: 0.98 }}
            animate={{ y: 0, opacity: 1, scale: 1 }}
            exit={{ y: 20, opacity: 0, height: 0, marginBottom: 0, paddingTop: 0, paddingBottom: 0 }}
            transition={spring}
            data-shot="approval"
            data-nopan
        >
            <ApprovalBody chatId={chatId} approval={approval} />
        </motion.div>
    );
}

/** What an approval asks, and its two answers: in the chat, and on the Needs you page. */
function ApprovalBody({ chatId, approval }: { chatId: string; approval: Approval }) {
    const phone = usePhone();
    return (
        <>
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
                <button onClick={() => phone.answer(chatId, approval.id, true)} className="h-[42px] flex-[1.6] rounded-[14px] text-[16px] font-semibold" style={{ background: C.ink, color: C.inkOn }} data-shot="allow">
                    Allow
                </button>
            </div>
        </>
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
        window.addEventListener("d3-attach", onAttach);
        return () => window.removeEventListener("d3-attach", onAttach);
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
        <div className="rounded-[26px] px-3 pb-2.5 pt-3" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, 0 4px 18px ${C.shadow}` }} data-nopan>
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
                className="block w-full resize-none bg-transparent px-1.5 text-[17px] leading-[1.4] outline-none placeholder:text-[color:var(--ph)]"
                style={{ color: C.ink }}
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
                    <motion.button initial={{ scale: 0.7 }} animate={{ scale: 1 }} onClick={() => phone.stop(chatId)} className="flex h-[34px] w-[34px] items-center justify-center rounded-full" style={{ background: C.ink }} aria-label="Stop" data-shot="stop">
                        <Square size={12} fill={C.inkOn} color={C.inkOn} />
                    </motion.button>
                ) : (
                    <motion.button onClick={send} animate={{ background: canSend ? C.accent : C.sendOff }} className="flex h-[34px] w-[34px] items-center justify-center rounded-full" aria-label="Send" data-shot="send">
                        <ArrowUp size={19} strokeWidth={2.4} color="#fff" />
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
                <button onClick={onNew} className="mt-5 h-[46px] rounded-[14px] px-5 text-[16px] font-semibold" style={{ background: C.ink, color: C.inkOn }}>
                    New workspace
                </button>
            </div>
        </div>
    );
}

// Pages: a header that shows its title once the big one scrolls away ---------------------------------------------------

function PageFrame({
    title,
    onMenu,
    onBack,
    backLabel,
    action,
    children,
    footer,
    shot,
}: {
    title: string;
    onMenu?: () => void;
    onBack?: () => void;
    backLabel?: string;
    action?: React.ReactNode;
    children: React.ReactNode;
    footer?: React.ReactNode;
    shot?: string;
}) {
    const scroller = useRef<HTMLDivElement>(null);
    const { scrollY } = useScroll({ container: scroller });
    const titleOpacity = useTransform(scrollY, [40, 80], [0, 1]);
    return (
        <div className="flex h-full flex-col">
            <header className="relative z-10 flex items-center px-2 pb-1" style={{ paddingTop: SAFE_TOP - 4, background: C.bg }}>
                {onBack ? (
                    <button onClick={onBack} className="flex h-[44px] min-w-[44px] items-center gap-0.5 pl-1.5 pr-2 text-[16px]" style={{ color: C.accent }} data-shot="back">
                        <ArrowLeft size={21} strokeWidth={2} />
                        <span className="font-medium">{backLabel}</span>
                    </button>
                ) : (
                    <IconButton onClick={onMenu ?? (() => undefined)} label="Open the drawer" shot="menu">
                        <Menu size={22} strokeWidth={1.9} />
                    </IconButton>
                )}
                <motion.span className="pointer-events-none absolute left-1/2 max-w-[200px] -translate-x-1/2 truncate text-[16px] font-semibold" style={{ opacity: titleOpacity, bottom: 14 }}>
                    {title}
                </motion.span>
                <span className="flex-1" />
                <span className="flex min-w-[44px] justify-end">{action}</span>
                <span className="pointer-events-none absolute inset-x-0 top-full h-5" style={{ background: `linear-gradient(${C.bg}, transparent)` }} />
            </header>
            <div ref={scroller} className="flex-1 overflow-y-auto px-5" style={{ scrollbarWidth: "none", paddingBottom: footer ? 16 : 48 }} data-shot={shot}>
                {children}
            </div>
            {footer}
        </div>
    );
}

function BigTitle({ kicker, children, sub }: { kicker?: string; children: React.ReactNode; sub?: React.ReactNode }) {
    return (
        <div className="pt-1">
            {kicker && (
                <div className="text-[13px] font-medium" style={{ color: C.soft }}>
                    {kicker}
                </div>
            )}
            <h1 className="mt-1 text-[32px] leading-[1.15] tracking-[-0.01em]" style={{ fontFamily: serif }}>
                {children}
            </h1>
            {sub && (
                <p className="mt-2 text-[15.5px] leading-[1.5]" style={{ color: C.body }}>
                    {sub}
                </p>
            )}
        </div>
    );
}

// Home: the pipeline first ---------------------------------------------------------------------------------------------

function Pipeline({ onShip }: { onShip: (id: string) => void }) {
    const phone = usePhone();
    const live = phone.active;
    const counts = stageOrder.map((s) => ({ s, n: (s === "merged" ? phone.workspaces : live).filter((w) => w.stage === s).length }));
    const total = Math.max(1, counts.reduce((a, c) => a + c.n, 0));
    const merge = live.find((w) => w.stage === "ready-to-merge");
    return (
        <div className="rounded-[20px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-shot="pipeline">
            <div className="flex items-baseline justify-between">
                <span className="text-[15px] font-semibold">The way to main</span>
                <span className="text-[12.5px]" style={{ color: C.soft }}>
                    {total} workspaces
                </span>
            </div>
            <div className="mt-3 flex h-[8px] gap-[3px] overflow-hidden rounded-full">
                {counts.map(({ s, n }) => (
                    <motion.span key={s} className="h-full rounded-full" initial={{ flexGrow: 0 }} animate={{ flexGrow: n }} transition={spring} style={{ background: stages[s].color(), minWidth: n ? 6 : 0, flexBasis: 0 }} />
                ))}
            </div>
            <div className="mt-3 grid grid-cols-5 gap-1">
                {counts.map(({ s, n }) => {
                    const S = stages[s];
                    return (
                        <div key={s} className="flex flex-col items-start">
                            <span className="flex items-center gap-1">
                                <S.icon size={12} color={S.color()} strokeWidth={2.3} />
                                <span className="text-[22px] font-semibold tabular-nums leading-none tracking-[-0.02em]" style={{ color: n ? C.ink : C.faint }}>
                                    {n}
                                </span>
                            </span>
                            <span className="mt-1 text-[11px] leading-[1.25]" style={{ color: C.soft }}>
                                {S.label}
                            </span>
                        </div>
                    );
                })}
            </div>
            {merge && (
                <button onClick={() => onShip(merge.id)} className="mt-4 flex w-full items-center gap-3 rounded-[14px] p-3 text-left" style={{ background: C.addSoft }} data-shot="pipeline-merge">
                    <GitMerge size={18} color={C.add} />
                    <span className="min-w-0 flex-1">
                        <span className="block truncate text-[14.5px] font-semibold">{merge.name} is ready</span>
                        <span className="block text-[12.5px]" style={{ color: C.soft }}>
                            PR #{merge.pr} · checks pass · +{count(merge.added)} −{count(merge.removed)}
                        </span>
                    </span>
                    <span className="rounded-full px-3 py-1.5 text-[13px] font-semibold text-white" style={{ background: C.add }}>
                        Merge
                    </span>
                </button>
            )}
        </div>
    );
}

function Dashboard({ onMenu, onChat, onShip }: { onMenu: () => void; onChat: (id: string) => void; onShip: (id: string) => void }) {
    const phone = usePhone();
    const working = phone.active.filter((w) => w.state === "working");
    const max = Math.max(...activity);
    return (
        <PageFrame title="Home" onMenu={onMenu} shot="home">
            <BigTitle kicker="Saturday 28 November" sub={`${working.length} agents are working, ${phone.needsYou.length} ${phone.needsYou.length === 1 ? "needs" : "need"} you, and ${today.merged} pull requests merged today.`}>
                Good afternoon, Marc
            </BigTitle>

            <div className="mt-6">
                <Pipeline onShip={onShip} />
            </div>

            {phone.needsYou.length > 0 && (
                <>
                    <DashTitle>Needs you</DashTitle>
                    <div className="flex flex-col gap-2">
                        {phone.needsYou.map((w) => (
                            <button key={w.id} onClick={() => onChat((w.chats.find((c) => c.state === w.state) ?? w.chats[0]).id)} className="flex items-center gap-3 rounded-[16px] p-3.5 text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-shot={`dash-${w.id}`}>
                                <span className="flex h-[36px] w-[36px] items-center justify-center rounded-[11px]" style={{ background: w.state === "failed" ? C.delSoft : C.accentSoft }}>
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
                </>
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
                <Stat label="Lines" value={<span style={{ color: C.add }}>+{today.linesAdded.toLocaleString("en-US")}</span>} note={`−${today.linesRemoved} removed`} />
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
                            style={{ background: i === activity.length - 1 ? C.accent : i > 16 ? C.accentLine : C.barIdle }}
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
                <MachineRows />
            </Card>

            <DashTitle>Recent</DashTitle>
            <div className="flex flex-col">
                {feed.map((e) => {
                    const w = phone.workspace(e.workspace);
                    const color = e.kind === "needs" ? dot["needs-you"] : e.kind === "failed" ? dot.failed : e.kind === "started" ? dot.working : e.kind === "merged" ? C.review : C.add;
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
        </PageFrame>
    );
}

function MachineRows() {
    const phone = usePhone();
    return (
        <>
            {(Object.keys(machines) as MachineId[]).map((id, i) => {
                const m = machines[id];
                const on = phone.active.filter((w) => w.machine === id);
                return (
                    <div key={id} className={`flex items-center gap-3 ${i ? "mt-3 border-t pt-3" : ""}`} style={{ borderColor: C.line }}>
                        <span className="flex h-[38px] w-[38px] items-center justify-center rounded-[11px]" style={{ background: C.sunk }}>
                            <Monitor size={18} color={m.color} />
                        </span>
                        <span className="min-w-0 flex-1">
                            <span className="block text-[15px] font-medium">{m.name}</span>
                            <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                                <span style={{ color: m.online ? C.add : C.del }}>{m.online ? "Connected" : "Not connected"}</span> · {on.length} workspaces · {on.filter((w) => w.state === "working").length} working
                            </span>
                        </span>
                        <span className="flex w-[84px] flex-col gap-1.5">
                            <MiniBar label="CPU" value={m.cpu} />
                            <MiniBar label="RAM" value={m.memory} />
                        </span>
                    </div>
                );
            })}
        </>
    );
}

function DashTitle({ children }: { children: React.ReactNode }) {
    return (
        <h2 className="mb-2.5 mt-8 text-[20px]" style={{ fontFamily: serif }}>
            {children}
        </h2>
    );
}
function Card({ children, className }: { children: React.ReactNode; className?: string }) {
    return (
        <div className={`rounded-[18px] p-4 ${className ?? ""}`} style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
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

// Needs you: every answer in place, then what is ready to ship -------------------------------------------------------

function NeedsYou({ onMenu, onChat, onShip }: { onMenu: () => void; onChat: (id: string) => void; onShip: (id: string) => void }) {
    const phone = usePhone();
    const ship = phone.active.filter((w) => w.stage === "ready-to-merge" || w.stage === "ready-for-pr");
    const total = phone.needsYou.length + ship.length;
    return (
        <PageFrame title="Needs you" onMenu={onMenu} shot="needs">
            <BigTitle sub={total ? `${phone.needsYou.length} to answer, ${ship.length} ready to ship. Answer here; the chat follows.` : undefined}>Needs you</BigTitle>
            {total === 0 && (
                <motion.div initial={{ scale: 0.9, opacity: 0 }} animate={{ scale: 1, opacity: 1 }} className="mt-20 flex flex-col items-center text-center">
                    <span className="flex h-[64px] w-[64px] items-center justify-center rounded-full" style={{ background: C.addSoft }}>
                        <Check size={30} color={C.add} strokeWidth={2.4} />
                    </span>
                    <div className="mt-4 text-[22px]" style={{ fontFamily: serif }}>
                        Nothing waits on you
                    </div>
                    <div className="mt-1 text-[14.5px]" style={{ color: C.soft }}>
                        The agents will call when they need you.
                    </div>
                </motion.div>
            )}
            <AnimatePresence initial={false}>
                {phone.needsYou.length > 0 && <DashTitle key="t1">To answer</DashTitle>}
                {phone.needsYou.map((w) => {
                    const chat = w.chats.find((c) => c.state === w.state) ?? w.chats[0];
                    const ask = [...phone.blocks(chat.id)].reverse().find((b): b is Extract<Block, { kind: "approval" }> => b.kind === "approval" && b.approval.status === "waiting");
                    return (
                        <motion.div key={w.id} layout exit={{ opacity: 0, height: 0, marginBottom: 0 }} className="mb-3 overflow-hidden rounded-[20px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-shot={`needs-${w.id}`}>
                            <button onClick={() => onChat(chat.id)} className="mb-3 flex w-full items-center gap-2.5 text-left">
                                <ProjectBadge project={w.project} size={28} state={w.state} />
                                <span className="min-w-0 flex-1">
                                    <span className="block truncate text-[15px] font-semibold">{w.name}</span>
                                    <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                                        {chat.title} · {w.age}
                                    </span>
                                </span>
                                <ChevronRight size={16} color={C.faint} />
                            </button>
                            {ask ? (
                                <ApprovalBody chatId={chat.id} approval={ask.approval} />
                            ) : (
                                <>
                                    <div className="rounded-[12px] px-3 py-2.5 text-[14px] leading-[1.45]" style={{ background: C.delSoft, color: C.del }}>
                                        {w.detail}. Claude account a has 96% left.
                                    </div>
                                    <div className="mt-2.5 flex gap-2">
                                        <button onClick={() => onChat(chat.id)} className="h-[42px] flex-1 rounded-[14px] text-[15.5px] font-medium" style={{ background: C.sunk, color: C.ink }}>
                                            Open chat
                                        </button>
                                        <button onClick={() => phone.send(chat.id, "Go on with Claude account a.")} className="flex h-[42px] flex-[1.6] items-center justify-center gap-1.5 rounded-[14px] text-[15.5px] font-semibold" style={{ background: C.ink, color: C.inkOn }} data-shot={`retry-${w.id}`}>
                                            <RotateCw size={15} />
                                            Go on with account a
                                        </button>
                                    </div>
                                </>
                            )}
                        </motion.div>
                    );
                })}
            </AnimatePresence>
            {ship.length > 0 && <DashTitle>Ready to ship</DashTitle>}
            {ship.map((w) => (
                <motion.div key={w.id} layout className="mb-3 rounded-[20px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    <div className="flex items-center gap-2.5">
                        <ProjectBadge project={w.project} size={28} />
                        <span className="min-w-0 flex-1">
                            <span className="block truncate text-[15px] font-semibold">{w.name}</span>
                            <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                                {w.pr ? `PR #${w.pr} · ` : ""}
                                <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span>
                            </span>
                        </span>
                        <StagePill workspace={w} onShip={onShip} />
                    </div>
                    <div className="mt-3">
                        <Track workspace={w} />
                    </div>
                </motion.div>
            ))}
        </PageFrame>
    );
}

// Ideas ---------------------------------------------------------------------------------------------------------------

const dayOfAge = (age: string): "Today" | "Yesterday" | "Earlier" => {
    const n = parseInt(age, 10);
    if (age.endsWith("d")) return n <= 1 ? "Yesterday" : "Earlier";
    if (age.endsWith("h") && n >= 20) return "Yesterday";
    return "Today";
};

function IdeasPage({
    tab,
    onTab,
    onMenu,
    onIdea,
    onPost,
    onTalkPage,
    onTalk,
    onVoice,
    onWorkspace,
    onSaved,
}: {
    tab: IdeasTab;
    onTab: (t: IdeasTab) => void;
    onMenu: () => void;
    onIdea: (id: string) => void;
    onPost: (id: string) => void;
    onTalkPage: (id: string) => void;
    onTalk: () => void;
    onVoice: () => void;
    onWorkspace: (chatId: string) => void;
    onSaved: () => void;
}) {
    const phone = usePhone();
    const [filter, setFilter] = useState<"all" | "ideas" | "x">("all");
    const [typed, setTyped] = useState("");
    const pending = phone.ideas.filter((i) => i.pending).length;
    type Entry = { kind: "idea"; idea: Idea } | { kind: "post"; post: XPost };
    const entries: Entry[] = [
        ...(filter !== "x" ? phone.ideas.map((idea) => ({ kind: "idea" as const, idea })) : []),
        ...(filter !== "ideas" ? xPosts.map((post) => ({ kind: "post" as const, post })) : []),
    ];
    const ageOf = (e: Entry) => (e.kind === "idea" ? e.idea.age : e.post.age);
    const minutes = (age: string) => (age === "now" ? 0 : parseInt(age, 10) * (age.endsWith("d") ? 1440 : age.endsWith("h") ? 60 : 1));
    entries.sort((a, b) => minutes(ageOf(a)) - minutes(ageOf(b)));
    const days = (["Today", "Yesterday", "Earlier"] as const).map((d) => ({ d, items: entries.filter((e) => (e.kind === "idea" ? e.idea.day : dayOfAge(e.post.age)) === d) }));

    return (
        <PageFrame title="Ideas" onMenu={onMenu} shot="ideas">
            <BigTitle>Ideas</BigTitle>
            <div className="mt-1 text-[14px]" style={{ color: C.soft }}>
                {phone.ideas.length} ideas · {xPosts.length} posts{pending ? ` · ${pending} not sent yet` : ""}
            </div>

            <motion.button whileTap={{ scale: 0.98 }} onClick={onTalk} className="mt-5 flex h-[64px] w-full items-center justify-center gap-2.5 rounded-[22px] text-[18px] font-semibold text-white" style={{ background: C.accent, boxShadow: `0 10px 24px ${C.accentLine}` }} data-shot="talk">
                <AudioLines size={22} strokeWidth={2.2} />
                Talk
            </motion.button>
            <button onClick={onVoice} className="mt-2 flex h-[32px] w-full items-center justify-center gap-1.5 text-[13px]" style={{ color: C.soft }}>
                <Mic size={13} />
                Voice: Emma · music lower it more
                <ChevronRight size={13} />
            </button>

            <div className="relative mt-3 flex rounded-[12px] p-[3px]" style={{ background: C.tint }}>
                {(["ideas", "talks", "asks"] as const).map((t) => (
                    <button key={t} onClick={() => onTab(t)} className="relative z-[1] h-[36px] flex-1 text-[14px] font-medium capitalize" data-shot={`ideas-tab-${t}`}>
                        {tab === t && <motion.span layoutId="d3-ideas-tab" className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.raised, boxShadow: `0 1px 4px ${C.shadow}` }} transition={spring} />}
                        {t}
                    </button>
                ))}
            </div>

            {tab === "ideas" && (
                <>
                    <form
                        onSubmit={(e) => {
                            e.preventDefault();
                            if (!typed.trim()) return;
                            phone.addIdea({ title: typed.trim(), body: "" });
                            setTyped("");
                            onSaved();
                        }}
                        className="mt-4 flex h-[48px] items-center gap-2 rounded-[14px] pl-4 pr-2"
                        style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}
                    >
                        <input value={typed} onChange={(e) => setTyped(e.target.value)} placeholder="Type an idea" className="min-w-0 flex-1 bg-transparent text-[16px] outline-none placeholder:text-[color:var(--ph)]" style={{ color: C.ink }} data-shot="idea-input" />
                        <button type="submit" disabled={!typed.trim()} className="flex h-[34px] w-[34px] items-center justify-center rounded-full disabled:opacity-40" style={{ background: typed.trim() ? C.accent : C.sendOff }} aria-label="Save the idea" data-shot="idea-save">
                            <ArrowUp size={18} color="#fff" strokeWidth={2.4} />
                        </button>
                    </form>
                    <div className="mt-3 flex gap-2">
                        {(["all", "ideas", "x"] as const).map((f) => (
                            <button key={f} onClick={() => setFilter(f)} className="h-[32px] rounded-full px-3.5 text-[13.5px] font-medium" style={{ background: filter === f ? C.ink : C.tint, color: filter === f ? C.inkOn : C.body }} data-shot={`filter-${f}`}>
                                {f === "all" ? "All" : f === "ideas" ? "Ideas" : "X"}
                            </button>
                        ))}
                    </div>
                    {days.map(({ d, items }) =>
                        items.length ? (
                            <div key={d}>
                                <div className="mb-1.5 mt-5 flex justify-between px-1 text-[13px] font-medium" style={{ color: C.soft }}>
                                    <span>{d}</span>
                                    <span className="tabular-nums" style={{ color: C.faint }}>
                                        {items.length}
                                    </span>
                                </div>
                                <div className="overflow-hidden rounded-[18px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                                    <AnimatePresence initial={false}>
                                        {items.map((e, i) =>
                                            e.kind === "idea" ? (
                                                <motion.div key={e.idea.id} initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }}>
                                                    <IdeaRow idea={e.idea} first={i === 0} onOpen={() => onIdea(e.idea.id)} />
                                                </motion.div>
                                            ) : (
                                                <PostRow key={e.post.id} post={e.post} first={i === 0} onOpen={() => onPost(e.post.id)} />
                                            ),
                                        )}
                                    </AnimatePresence>
                                </div>
                            </div>
                        ) : null,
                    )}
                </>
            )}

            {tab === "talks" && (
                <div className="mt-4 flex flex-col gap-2">
                    {talks.map((t) => (
                        <button key={t.id} onClick={() => onTalkPage(t.id)} className="rounded-[18px] p-4 text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-shot={`talk-${t.id}`}>
                            <div className="flex items-baseline gap-2">
                                <span className="flex-1 truncate text-[16px] font-semibold">{t.title}</span>
                                <span className="shrink-0 text-[12.5px]" style={{ color: C.faint }}>
                                    {t.length}
                                </span>
                            </div>
                            <div className="mt-0.5 flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
                                <AudioLines size={12} />
                                {t.when} · {t.ideas} idea
                            </div>
                            <div className="mt-2 line-clamp-2 text-[14px] leading-[1.45]" style={{ color: C.body }}>
                                {t.summary}
                            </div>
                        </button>
                    ))}
                </div>
            )}

            {tab === "asks" && (
                <div className="mt-4 overflow-hidden rounded-[18px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    {phone.asks.map((a, i) => (
                        <AskRow key={a.id} ask={a} first={i === 0} onWorkspace={onWorkspace} />
                    ))}
                </div>
            )}
        </PageFrame>
    );
}

function IdeaRow({ idea, first, onOpen }: { idea: Idea; first: boolean; onOpen: () => void }) {
    return (
        <button onClick={onOpen} className="flex w-full items-start gap-3 px-3.5 py-3 text-left" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }} data-shot={`idea-${idea.id}`}>
            <span className="mt-0.5 flex h-[34px] w-[34px] shrink-0 items-center justify-center rounded-full" style={{ background: C.accentSoft }}>
                {idea.source === "voice" ? <AudioLines size={16} color={C.accent} /> : <Lightbulb size={16} color={C.accent} />}
            </span>
            <span className="min-w-0 flex-1">
                <span className="flex items-baseline gap-2">
                    <span className="truncate text-[15.5px] font-semibold">{idea.title}</span>
                    <span className="ml-auto shrink-0 text-[12.5px]" style={{ color: C.faint }}>
                        {idea.age}
                    </span>
                </span>
                <span className="flex items-baseline gap-2">
                    <span className="truncate text-[13.5px]" style={{ color: C.soft }}>
                        {idea.summary || idea.body.split("\n")[0] || "No words yet"}
                    </span>
                    {idea.pending && (
                        <span className="shrink-0 text-[12px] font-semibold" style={{ color: C.accent }}>
                            Not sent yet
                        </span>
                    )}
                </span>
            </span>
        </button>
    );
}

function Avatar({ post, size }: { post: XPost; size: number }) {
    return (
        <span className="relative block shrink-0" style={{ width: size, height: size }}>
            <span className="flex h-full w-full items-center justify-center rounded-full font-semibold text-white" style={{ background: post.avatar, fontSize: size * 0.34 }}>
                {post.name
                    .split(" ")
                    .map((p) => p[0])
                    .join("")}
            </span>
            <span className="absolute -bottom-[2px] -right-[2px] flex h-[16px] w-[16px] items-center justify-center rounded-full text-[9px] font-bold" style={{ background: "#000", color: "#fff", boxShadow: `0 0 0 2px ${C.card}` }}>
                𝕏
            </span>
        </span>
    );
}

function PostRow({ post, first, onOpen }: { post: XPost; first: boolean; onOpen: () => void }) {
    return (
        <button onClick={onOpen} className="flex w-full items-start gap-3 px-3.5 py-3 text-left" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }} data-shot={`post-${post.id}`}>
            <Avatar post={post} size={34} />
            <span className="min-w-0 flex-1">
                <span className="flex items-center gap-1 text-[14px]">
                    <span className="font-semibold">{post.name}</span>
                    {post.verified && <BadgeCheck size={14} color="#1D9BF0" />}
                    <span className="truncate" style={{ color: C.faint }}>
                        @{post.handle} · {post.age}
                    </span>
                </span>
                <span className="mt-0.5 line-clamp-3 whitespace-pre-line text-[14.5px] leading-[1.42]" style={{ color: C.body }}>
                    {post.text}
                </span>
                {post.folder && (
                    <span className="mt-1.5 flex items-center gap-1 text-[12px]" style={{ color: C.soft }}>
                        <Folder size={12} />
                        {post.folder}
                        {post.media === "video" && (
                            <>
                                <span>·</span>
                                <Play size={11} /> Video
                            </>
                        )}
                    </span>
                )}
            </span>
        </button>
    );
}

function AskRow({ ask: a, first, onWorkspace }: { ask: Ask; first: boolean; onWorkspace: (chatId: string) => void }) {
    const phone = usePhone();
    const ws = a.workspace ? phone.workspaces.find((w) => w.branch.endsWith(`/${a.workspace}`)) : undefined;
    const p = projectById[a.project];
    return (
        <div className="flex gap-3 px-3.5 py-3" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }}>
            <span className="mt-0.5 flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-full text-[13px] font-bold" style={{ background: a.from === "x" ? "#000" : C.accentSoft, color: "#fff" }}>
                {a.from === "x" ? "𝕏" : <Lightbulb size={15} color={C.accent} />}
            </span>
            <div className="min-w-0 flex-1">
                <div className="flex items-baseline gap-2">
                    <span className="line-clamp-2 flex-1 text-[14.5px] font-semibold leading-[1.35]">{a.title}</span>
                    <span className="shrink-0 text-[12px]" style={{ color: C.faint }}>
                        {a.age}
                    </span>
                </div>
                <div className="mt-1 flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
                    <Folder size={12} /> {p?.name ?? a.project} · {a.agent} · {a.device}
                </div>
                {a.note && (
                    <div className="mt-1 truncate text-[13px] italic" style={{ color: C.body }}>
                        “{a.note}”
                    </div>
                )}
                <div className="mt-1.5 text-[13px] font-medium">
                    {a.state === "starting" && (
                        <span className="flex items-center gap-1.5" style={{ color: dot.working }}>
                            <LoaderCircle size={13} className="animate-spin" /> Starting…
                        </span>
                    )}
                    {a.state === "started" && (
                        <button onClick={() => ws && onWorkspace(ws.chats[0].id)} disabled={!ws} className="flex items-center gap-1" style={{ color: C.add }}>
                            <span className="h-[6px] w-[6px] rounded-full" style={{ background: C.add }} />
                            In {a.workspace}
                            {ws && <ChevronRight size={13} />}
                        </button>
                    )}
                    {a.state === "failed" && (
                        <span className="flex items-center gap-1.5" style={{ color: C.del }}>
                            <CircleAlert size={13} /> {a.problem}
                        </span>
                    )}
                </div>
            </div>
        </div>
    );
}

function IdeaPage({ id, onBack, onBuild, onTalk, onDeleted, onShared }: { id: string; onBack: () => void; onBuild: () => void; onTalk: (talkId: string) => void; onDeleted: () => void; onShared: () => void }) {
    const phone = usePhone();
    const idea = phone.ideas.find((i) => i.id === id);
    if (!idea) return null;
    const talk = talks.find((t) => t.id === idea.talk);
    const lines = idea.body.split("\n").filter(Boolean);
    return (
        <PageFrame
            title={idea.title}
            onBack={onBack}
            backLabel="Ideas"
            action={
                <IconButton onClick={onShared} label="Share" shot="share">
                    <Share size={20} strokeWidth={1.9} />
                </IconButton>
            }
            footer={
                <div className="flex gap-2 px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM - 4 }}>
                    <button
                        onClick={() => {
                            phone.deleteIdea(idea.id);
                            onDeleted();
                        }}
                        className="flex h-[52px] w-[52px] items-center justify-center rounded-[16px]"
                        style={{ background: C.tint, color: C.del }}
                        aria-label="Delete"
                        data-shot="idea-delete"
                    >
                        <Trash2 size={20} />
                    </button>
                    <button onClick={onBuild} className="flex h-[52px] flex-1 items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.ink, color: C.inkOn }} data-shot="build-it">
                        <Hammer size={19} />
                        Build it
                    </button>
                </div>
            }
        >
            <h1 className="pt-1 text-[28px] leading-[1.2]" style={{ fontFamily: serif }}>
                {idea.title}
            </h1>
            <div className="mt-2 flex items-center gap-1.5 text-[13px]" style={{ color: C.soft }}>
                {idea.source === "voice" ? <AudioLines size={13} /> : <Pencil size={13} />}
                {idea.source === "voice" ? "Voice" : "Typed"} · {idea.age === "now" ? "just now" : `${idea.age} ago`}
                {idea.pending && (
                    <span className="ml-1 rounded-full px-2 py-0.5 text-[11.5px] font-semibold" style={{ background: C.accentSoft, color: C.accent }}>
                        Not sent yet
                    </span>
                )}
            </div>
            {talk && (
                <button onClick={() => onTalk(talk.id)} className="mt-1 flex items-center gap-1 text-[13px]" style={{ color: C.accent }} data-shot="idea-talk">
                    From the talk of {talk.when}
                    <ChevronRight size={13} />
                </button>
            )}
            {lines.length > 0 && (
                <ul className="mt-5 flex flex-col gap-2.5 text-[16.5px] leading-[1.5]" style={{ color: C.body }}>
                    {lines.map((l) => (
                        <li key={l} className="flex gap-3">
                            <span className="mt-[10px] h-[5px] w-[5px] shrink-0 rounded-full" style={{ background: C.faint }} />
                            {l}
                        </li>
                    ))}
                </ul>
            )}
            {idea.summary && (
                <div className="mt-5 rounded-[16px] p-4" style={{ background: C.sunk }}>
                    <div className="text-[12.5px] font-semibold uppercase tracking-[0.06em]" style={{ color: C.soft }}>
                        Summary
                    </div>
                    <div className="mt-1.5 text-[15.5px] leading-[1.5]" style={{ color: C.body }}>
                        {idea.summary}
                    </div>
                </div>
            )}
            {idea.photos && (
                <div className="mt-5 flex gap-2">
                    {Array.from({ length: idea.photos }, (_, i) => (
                        <div key={i} className="relative h-[96px] flex-1 overflow-hidden rounded-[14px]" style={{ background: [`linear-gradient(140deg,#1b2434,#0f1520)`, `linear-gradient(140deg,#f4f1ea,#ddd6c8)`, `linear-gradient(140deg,#2a3f6b,#4f7bd4)`][i % 3], boxShadow: `0 0 0 1px ${C.line}` }}>
                            {i === 0 && (
                                <div className="absolute inset-3 flex flex-col gap-1.5">
                                    {[80, 64, 72, 50].map((w, j) => (
                                        <span key={j} className="h-[6px] rounded-full" style={{ width: `${w}%`, background: j === 0 ? "#6ee7a0" : "rgba(255,255,255,0.3)" }} />
                                    ))}
                                </div>
                            )}
                            {i === 2 && (
                                <div className="absolute inset-x-3 bottom-3 flex h-[50px] items-end gap-1">
                                    {[40, 65, 50, 85, 70, 95].map((h, j) => (
                                        <span key={j} className="flex-1 rounded-t-[2px]" style={{ height: `${h}%`, background: j === 5 ? "#7cf0a0" : "rgba(255,255,255,0.65)" }} />
                                    ))}
                                </div>
                            )}
                        </div>
                    ))}
                </div>
            )}
            {idea.link && (
                <div className="mt-3 flex items-center gap-3 rounded-[14px] p-3" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    <span className="flex h-[36px] w-[36px] items-center justify-center rounded-[10px]" style={{ background: C.sunk }}>
                        <LinkIcon size={16} color={C.soft} />
                    </span>
                    <span className="min-w-0 flex-1">
                        <span className="block text-[14.5px] font-medium">{idea.link.split("/")[0]}</span>
                        <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                            /{idea.link.split("/").slice(1).join("/")}
                        </span>
                    </span>
                    <ExternalLink size={15} color={C.faint} />
                </div>
            )}
        </PageFrame>
    );
}

function PostPage({ id, onBack, onBuild }: { id: string; onBack: () => void; onBuild: () => void }) {
    const post = xPosts.find((p) => p.id === id);
    if (!post) return null;
    return (
        <PageFrame
            title={post.name}
            onBack={onBack}
            backLabel="Ideas"
            footer={
                <div className="px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM - 4 }}>
                    <button onClick={onBuild} className="flex h-[52px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.ink, color: C.inkOn }} data-shot="build-it">
                        <Hammer size={19} />
                        Build it
                    </button>
                </div>
            }
        >
            <div className="flex items-center gap-3 pt-2">
                <Avatar post={post} size={46} />
                <div className="min-w-0 flex-1">
                    <div className="flex items-center gap-1 text-[16.5px] font-semibold">
                        {post.name}
                        {post.verified && <BadgeCheck size={16} color="#1D9BF0" />}
                    </div>
                    <div className="text-[13.5px]" style={{ color: C.soft }}>
                        @{post.handle} · {post.age}
                    </div>
                </div>
            </div>
            <div className="mt-4 whitespace-pre-line text-[19px] leading-[1.45]" style={{ color: C.ink }}>
                {post.text}
            </div>
            {post.media === "video" && (
                <div className="relative mt-4 flex h-[210px] items-center justify-center overflow-hidden rounded-[18px]" style={{ background: "linear-gradient(150deg,#14161c,#2a2f3c 60%,#3c2d2a)" }}>
                    <div className="absolute inset-x-5 top-5 flex flex-col gap-2 opacity-60">
                        {[90, 70, 82, 55, 76].map((w, i) => (
                            <span key={i} className="h-[7px] rounded-full" style={{ width: `${w}%`, background: i === 2 ? "#f08a7e" : i === 3 ? "#7fd19b" : "rgba(255,255,255,0.35)" }} />
                        ))}
                    </div>
                    <span className="relative flex h-[56px] w-[56px] items-center justify-center rounded-full" style={{ background: "rgba(255,255,255,0.92)" }}>
                        <Play size={24} fill="#111" color="#111" className="ml-1" />
                    </span>
                    <span className="absolute bottom-3 right-3 rounded-[6px] px-1.5 py-0.5 text-[12px] font-medium text-white" style={{ background: "rgba(0,0,0,0.55)" }}>
                        0:42
                    </span>
                </div>
            )}
            <div className="mt-4 flex items-center gap-3 text-[13px]" style={{ color: C.soft }}>
                {post.folder && (
                    <span className="flex items-center gap-1">
                        <Folder size={13} /> {post.folder}
                    </span>
                )}
                <span className="flex items-center gap-1">
                    <ExternalLink size={13} /> Open on X
                </span>
            </div>
            <div className="mt-6 rounded-[16px] p-4 text-[14px] leading-[1.5]" style={{ background: C.sunk, color: C.body }}>
                Saved from your bookmarks. Build it starts a workspace with this post and its video in its <span style={{ fontFamily: mono, fontSize: 13 }}>.context</span> folder.
            </div>
        </PageFrame>
    );
}

function TalkPage({ id, onBack, onResume }: { id: string; onBack: () => void; onResume: () => void }) {
    const talk = talks.find((t) => t.id === id);
    if (!talk) return null;
    return (
        <PageFrame
            title={talk.title}
            onBack={onBack}
            backLabel="Talks"
            footer={
                <div className="px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM - 4 }}>
                    <button onClick={onResume} className="flex h-[52px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold text-white" style={{ background: C.accent }} data-shot="resume">
                        <AudioLines size={20} />
                        Resume
                    </button>
                </div>
            }
        >
            <h1 className="pt-1 text-[28px] leading-[1.2]" style={{ fontFamily: serif }}>
                {talk.title}
            </h1>
            <div className="mt-2 flex items-center gap-1.5 text-[13px]" style={{ color: C.soft }}>
                <AudioLines size={13} />
                {talk.when} · {talk.length} · {talk.ideas} idea
            </div>
            <div className="mt-5 rounded-[16px] p-4" style={{ background: C.sunk }}>
                <div className="text-[12.5px] font-semibold uppercase tracking-[0.06em]" style={{ color: C.soft }}>
                    Summary
                </div>
                <div className="mt-1.5 text-[15.5px] leading-[1.5]" style={{ color: C.body }}>
                    {talk.summary}
                </div>
            </div>
            <div className="mb-2 mt-6 text-[13px] font-semibold uppercase tracking-[0.06em]" style={{ color: C.soft }}>
                Transcript
            </div>
            <div className="flex flex-col gap-3.5">
                {talk.lines.map((l, i) => (
                    <div key={i}>
                        <div className="text-[12.5px] font-medium" style={{ color: l.who === "you" ? C.soft : C.accent }}>
                            {l.who === "you" ? "You" : "Bastion"}
                        </div>
                        <div className={`text-[16px] leading-[1.5] ${l.who === "you" ? "font-medium" : ""}`} style={{ color: l.who === "you" ? C.ink : C.body }}>
                            {l.text}
                        </div>
                    </div>
                ))}
            </div>
        </PageFrame>
    );
}

/** A talk with Bastion: the orb breathes with the voice, the words come in as they are said. End saves the idea. */
function TalkScreen({ onEnd }: { onEnd: (idea: Idea | null) => void }) {
    const phone = usePhone();
    const lines = talks[0].lines;
    const [shown, setShown] = useState(0);
    const [muted, setMuted] = useState(false);
    const [seconds, setSeconds] = useState(0);
    const [level, setLevel] = useState(0.3);
    const list = useRef<HTMLDivElement>(null);

    useEffect(() => {
        const timer = setInterval(() => setShown((n) => Math.min(lines.length, n + 1)), 1700);
        const clock = setInterval(() => setSeconds((s) => s + 1), 1000);
        const voice = setInterval(() => setLevel(0.25 + Math.random() * 0.75), 140);
        return () => {
            clearInterval(timer);
            clearInterval(clock);
            clearInterval(voice);
        };
    }, [lines.length]);
    useEffect(() => {
        const el = list.current;
        if (el) el.scrollTo({ top: el.scrollHeight, behavior: "smooth" });
    }, [shown]);

    const speaking = shown > 0 && lines[shown - 1]?.who === "bastion";
    const end = () => {
        if (shown < 2) return onEnd(null);
        onEnd(phone.addIdea({ title: "Leagues across small gyms", body: "Leagues of eight, matched by level.\nA small gym fills its leagues with members of other gyms.\nReset every Monday morning: two up, two down.", source: "voice" }));
    };
    const live = muted ? 0.15 : level;

    return (
        <motion.div className="absolute inset-0 z-[85] flex flex-col" style={{ background: C.talkBg, paddingTop: SAFE_TOP + 4, paddingBottom: SAFE_BOTTOM }} initial={{ y: "100%" }} animate={{ y: 0 }} exit={{ y: "100%" }} transition={{ type: "spring", stiffness: 300, damping: 34 }} data-shot="talk-screen">
            <div className="flex items-center justify-between px-5">
                <span className="text-[13px] font-medium tabular-nums" style={{ color: C.soft }}>
                    {Math.floor(seconds / 60)}:{String(seconds % 60).padStart(2, "0")}
                </span>
                <span className="text-[15px] font-semibold">Talking with Bastion</span>
                <span className="text-[13px]" style={{ color: C.soft }}>
                    Emma
                </span>
            </div>
            <div className="flex h-[300px] shrink-0 items-center justify-center">
                <div className="relative flex h-[220px] w-[220px] items-center justify-center">
                    {[1, 0.75, 0.52].map((s, i) => (
                        <motion.span
                            key={i}
                            className="absolute rounded-full"
                            style={{ width: 220 * s, height: 220 * s, background: C.accent, opacity: 0.1 + i * 0.12 }}
                            animate={{ scale: 0.82 + live * (0.18 + i * 0.06) * (speaking ? 1 : 0.6) }}
                            transition={{ type: "spring", stiffness: 180, damping: 14 }}
                        />
                    ))}
                    <motion.span className="relative flex h-[92px] w-[92px] items-center justify-center rounded-full" style={{ background: C.accent }} animate={{ scale: 0.95 + live * 0.12 }}>
                        <span className="flex h-[30px] items-center gap-[4px]">
                            {[0.5, 0.9, 0.65, 1, 0.55].map((h, i) => (
                                <motion.span key={i} className="w-[4px] rounded-full bg-white" animate={{ height: 8 + h * live * 22 }} transition={{ type: "spring", stiffness: 400, damping: 18 }} />
                            ))}
                        </span>
                    </motion.span>
                </div>
            </div>
            <div className="text-center text-[15px] font-medium" style={{ color: muted ? C.del : speaking ? C.accent : C.soft }}>
                {muted ? "Muted" : shown === 0 ? "Say what's on your mind" : speaking ? "Bastion is speaking" : "Listening"}
            </div>
            <div ref={list} className="mx-5 mt-4 flex-1 overflow-y-auto" style={{ scrollbarWidth: "none", maskImage: "linear-gradient(transparent, #000 22%)" }}>
                <div className="flex min-h-full flex-col justify-end gap-3 pb-2">
                    <AnimatePresence initial={false}>
                        {lines.slice(0, shown).map((l, i) => (
                            <motion.div key={i} initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.3 }}>
                                <div className="text-[12px] font-medium" style={{ color: l.who === "you" ? C.soft : C.accent }}>
                                    {l.who === "you" ? "You" : "Bastion"}
                                </div>
                                <div className="text-[16px] leading-[1.45]" style={{ color: i === shown - 1 ? C.ink : C.soft }}>
                                    {l.text}
                                </div>
                            </motion.div>
                        ))}
                    </AnimatePresence>
                </div>
            </div>
            <div className="flex items-center justify-center gap-8 px-5 pt-4">
                <button onClick={() => setMuted((m) => !m)} className="flex h-[60px] w-[60px] items-center justify-center rounded-full" style={{ background: muted ? C.ink : C.tintStrong, color: muted ? C.inkOn : C.ink }} aria-label="Mute" data-shot="talk-mute">
                    {muted ? <MicOff size={24} /> : <Mic size={24} />}
                </button>
                <button onClick={end} className="flex h-[60px] items-center gap-2 rounded-full px-7 text-[17px] font-semibold text-white" style={{ background: "#D44B3F" }} data-shot="talk-end">
                    <X size={20} strokeWidth={2.6} />
                    End
                </button>
            </div>
        </motion.div>
    );
}

/** Build it: an idea or a post becomes a workspace, with a note as its first message. */
function BuildItSheet({ from, onClose, onMade }: { from: BuildFrom; onClose: () => void; onMade: (w: Workspace) => void }) {
    const phone = usePhone();
    const idea = from.kind === "idea" ? phone.ideas.find((i) => i.id === from.id) : undefined;
    const post = from.kind === "post" ? xPosts.find((p) => p.id === from.id) : undefined;
    const title = idea?.title ?? (post ? `@${post.handle}: ${post.text.split("\n")[0]}` : "");
    const guess = /fitfight|league|gym/i.test(title) ? "fitfight" : /f1|pit stop/i.test(title) ? "f1" : /glossary/i.test(title) ? "glossary" : /openapi|mcp/i.test(title) ? "blend" : "pitwall";
    const [project, setProject] = useState(guess);
    const [agent, setAgent] = useState(agentsToPick[0]);
    const [machine, setMachine] = useState<MachineId>("home");
    const [note, setNote] = useState("");
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <SheetHead title="Build it" onClose={onClose} />
            <div className="flex-1 overflow-y-auto px-4 pt-1" style={{ scrollbarWidth: "none" }}>
                <div className="rounded-[16px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    {post ? (
                        <div className="flex gap-3">
                            <Avatar post={post} size={36} />
                            <div className="min-w-0 flex-1">
                                <div className="flex items-center gap-1 text-[14px]">
                                    <span className="font-semibold">{post.name}</span>
                                    {post.verified && <BadgeCheck size={14} color="#1D9BF0" />}
                                    <span style={{ color: C.faint }}>@{post.handle}</span>
                                </div>
                                <div className="mt-0.5 line-clamp-2 text-[14px] leading-[1.4]" style={{ color: C.body }}>
                                    {post.text}
                                </div>
                            </div>
                        </div>
                    ) : idea ? (
                        <div className="flex gap-3">
                            <span className="flex h-[36px] w-[36px] shrink-0 items-center justify-center rounded-full" style={{ background: C.accentSoft }}>
                                <Lightbulb size={17} color={C.accent} />
                            </span>
                            <div className="min-w-0 flex-1">
                                <div className="text-[15px] font-semibold">{idea.title}</div>
                                <div className="mt-0.5 line-clamp-2 text-[13.5px] leading-[1.4]" style={{ color: C.soft }}>
                                    {idea.summary || idea.body}
                                </div>
                            </div>
                        </div>
                    ) : null}
                </div>

                <FieldLabel>Project</FieldLabel>
                <div className="flex flex-wrap gap-2">
                    {projects.map((p) => (
                        <button key={p.id} onClick={() => setProject(p.id)} className="flex h-[40px] items-center gap-2 rounded-[12px] pl-1.5 pr-3 text-[14.5px]" style={{ background: C.card, boxShadow: `0 0 0 ${project === p.id ? 2 : 1}px ${project === p.id ? C.ink : C.line}` }} data-shot={`build-project-${p.id}`}>
                            <ProjectBadge project={p.id} size={28} />
                            {p.name}
                        </button>
                    ))}
                </div>

                <FieldLabel>Agent</FieldLabel>
                <Segmented options={agentsToPick.map((a) => ({ id: a, label: a, icon: <Bot size={15} /> }))} value={agent} onChange={setAgent} layoutId="d3-build-agent" />

                <FieldLabel>Runs on</FieldLabel>
                <Segmented options={(Object.keys(machines) as MachineId[]).map((id) => ({ id, label: machines[id].name, icon: <MachineDot id={id} /> }))} value={machine} onChange={(v) => setMachine(v as MachineId)} layoutId="d3-build-machine" />

                <FieldLabel>Note</FieldLabel>
                <textarea
                    value={note}
                    onChange={(e) => setNote(e.target.value)}
                    rows={3}
                    placeholder="What should the agent do with it?"
                    className="w-full resize-none rounded-[16px] p-3.5 text-[16px] leading-[1.45] outline-none placeholder:text-[color:var(--ph)]"
                    style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.ink }}
                    data-shot="build-note"
                />
                <p className="mt-2 px-1 text-[12.5px] leading-[1.5]" style={{ color: C.faint }}>
                    {machines[machine].name} makes a new workspace in {projectById[project].name}, puts the {post ? "post and its media" : "idea"} in its .context folder, and starts {agent} with your note.
                </p>
            </div>
            <div className="px-4 pt-3" style={{ paddingBottom: SAFE_BOTTOM }}>
                <button onClick={() => onMade(phone.buildIt({ title, from: post ? "x" : "idea", project, agent, machine, note: note.trim() }))} className="flex h-[54px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold text-white" style={{ background: C.accent }} data-shot="build-start">
                    <Hammer size={19} />
                    Start
                </button>
            </div>
        </div>
    );
}

function Segmented({ options, value, onChange, layoutId }: { options: { id: string; label: string; icon?: React.ReactNode }[]; value: string; onChange: (id: string) => void; layoutId: string }) {
    return (
        <div className="relative flex rounded-[12px] p-[3px]" style={{ background: C.tint }}>
            {options.map((o) => (
                <button key={o.id} onClick={() => onChange(o.id)} className="relative z-[1] flex h-[40px] flex-1 items-center justify-center gap-2 text-[14.5px] font-medium" data-shot={`seg-${o.id}`}>
                    {value === o.id && <motion.span layoutId={layoutId} className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.raised, boxShadow: `0 1px 4px ${C.shadow}` }} transition={spring} />}
                    {o.icon}
                    {o.label}
                </button>
            ))}
        </div>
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
                style={{ background: terminal ? "#141413" : C.bg, color: C.ink, top: tall ? SAFE_TOP - 6 : undefined, maxHeight: `calc(100% - ${SAFE_TOP - 6}px)`, boxShadow: "0 -10px 40px rgba(0,0,0,0.18)" }}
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

function SheetHead({ title, onClose, action, terminal, onBack }: { title: React.ReactNode; onClose?: () => void; action?: React.ReactNode; terminal?: boolean; onBack?: () => void }) {
    return (
        <div className="flex h-[48px] shrink-0 items-center px-4">
            <div className="w-[80px]">
                {onBack ? (
                    <button onClick={onBack} className="flex h-[32px] items-center gap-0.5 text-[16px] font-medium" style={{ color: C.accent }} data-shot="sheet-back">
                        <ArrowLeft size={19} />
                        Back
                    </button>
                ) : (
                    onClose && (
                        <button onClick={onClose} className="flex h-[32px] w-[32px] items-center justify-center rounded-full" style={{ background: terminal ? "rgba(255,255,255,0.1)" : C.tint }} aria-label="Close" data-shot="sheet-close">
                            <X size={17} color={terminal ? "#ddd" : C.soft} strokeWidth={2.2} />
                        </button>
                    )
                )}
            </div>
            <div className="flex-1 truncate text-center text-[17px] font-semibold" style={{ color: terminal ? "#f4f2ee" : C.ink }}>
                {title}
            </div>
            <div className="flex w-[80px] justify-end">{action}</div>
        </div>
    );
}

function ChatsSheet({ workspace: w, chatId, onPick, onNew, onTerminal, onShip }: { workspace: Workspace; chatId: string; onPick: (id: string) => void; onNew: () => void; onTerminal: () => void; onShip: () => void }) {
    const S = stages[w.stage];
    return (
        <div className="flex flex-col px-4" style={{ paddingBottom: SAFE_BOTTOM }}>
            <div className="flex items-center gap-3 px-1 pb-4 pt-2">
                <ProjectBadge project={w.project} size={42} />
                <div className="min-w-0 flex-1">
                    <div className="truncate text-[19px] font-semibold">{w.name}</div>
                    <div className="mt-0.5 flex items-center gap-1 truncate text-[12.5px]" style={{ color: C.soft, fontFamily: mono }}>
                        <GitBranch size={12} />
                        {w.branch}
                    </div>
                </div>
            </div>
            <div className="mb-3 flex gap-2">
                <Chip icon={<S.icon size={14} color={S.color()} />} label={S.label} onClick={onShip} />
                <Chip icon={<SquareTerminal size={15} />} label="Terminal" onClick={onTerminal} />
                <Chip icon={<MachineDot id={w.machine} />} label={machines[w.machine].short} />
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
            <button onClick={onNew} className="mt-3 flex h-[50px] items-center justify-center gap-2 rounded-[16px] text-[16px] font-semibold" style={{ background: C.ink, color: C.inkOn }} data-shot="new-chat">
                <SquarePen size={18} />
                New chat in this workspace
            </button>
        </div>
    );
}

function Chip({ icon, label, onClick }: { icon: React.ReactNode; label: string; onClick?: () => void }) {
    return (
        <button onClick={onClick} disabled={!onClick} className="flex h-[34px] items-center gap-1.5 rounded-full px-3 text-[13.5px] disabled:cursor-default" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.body }} data-shot={`chip-${label.toLowerCase().replace(/\s+/g, "-")}`}>
            {icon}
            {label}
        </button>
    );
}

// The Ship sheet: diff, checks, review, and the one button ------------------------------------------------------------

function Confetti() {
    const pieces = useMemo(
        () =>
            Array.from({ length: 34 }, (_, i) => ({
                left: (i * 37) % 100,
                delay: (i % 7) * 0.05,
                turn: (i % 2 ? 1 : -1) * (180 + ((i * 53) % 360)),
                drift: ((i * 29) % 60) - 30,
                fall: 300 + ((i * 41) % 220),
                w: 6 + (i % 3) * 2,
                tone: i % 5,
            })),
        [],
    );
    const tones = [C.accent, C.add, C.pr, C.review, C.build];
    return (
        <div className="pointer-events-none absolute inset-x-0 top-0 z-20 h-[520px] overflow-hidden">
            {pieces.map((p, i) => (
                <motion.span
                    key={i}
                    className="absolute top-0 rounded-[2px]"
                    style={{ left: `${p.left}%`, width: p.w, height: p.w * 0.45, background: tones[p.tone] }}
                    initial={{ y: -20, x: 0, rotate: 0, opacity: 1 }}
                    animate={{ y: p.fall, x: p.drift, rotate: p.turn, opacity: 0 }}
                    transition={{ duration: 1.9, delay: p.delay, ease: [0.15, 0.6, 0.4, 1] }}
                />
            ))}
        </div>
    );
}

function CheckIcon({ state }: { state: Check["state"] }) {
    if (state === "running") return <LoaderCircle size={16} color={C.build} className="animate-spin" />;
    if (state === "failing") return <X size={16} color={C.del} strokeWidth={2.6} />;
    if (state === "note") return <Eye size={16} color={C.review} />;
    return <Check size={16} color={C.add} strokeWidth={2.6} />;
}

function ShipSheet({ workspaceId, autoArchive, onClose, onOpenChat }: { workspaceId: string; autoArchive: boolean; onClose: () => void; onOpenChat: (chatId: string) => void }) {
    const phone = usePhone();
    const w = phone.workspace(workspaceId);
    const [phase, setPhase] = useState<"view" | "merging" | "done">("view");
    const [opening, setOpening] = useState(false);
    const archived = useRef(false);

    useEffect(() => {
        if (phase !== "done" || !autoArchive || archived.current) return;
        archived.current = true;
        const timer = setTimeout(() => phone.archive(workspaceId), 900);
        return () => clearTimeout(timer);
    }, [phase, autoArchive, phone, workspaceId]);
    useEffect(() => {
        if (w?.stage !== "ready-for-pr") setOpening(false);
    }, [w?.stage]);

    if (!w) return null;
    const files = filesOf(w, phone.blocks(w.chats[0].id));
    const checks = checksOf(w);
    const added = files.reduce((n, f) => n + f.added, 0) || w.added;
    const removed = files.reduce((n, f) => n + f.removed, 0) || w.removed;
    const chat = w.chats[0];

    if (phase === "done")
        return (
            <div className="relative flex min-h-0 flex-1 flex-col" data-shot="ship-done">
                <Confetti />
                <SheetHead title="" onClose={onClose} />
                <div className="flex flex-1 flex-col items-center justify-center px-6 pb-10 text-center">
                    <motion.span initial={{ scale: 0, rotate: -40 }} animate={{ scale: 1, rotate: 0 }} transition={{ type: "spring", stiffness: 260, damping: 14, delay: 0.1 }} className="flex h-[84px] w-[84px] items-center justify-center rounded-full" style={{ background: C.add, boxShadow: `0 14px 40px ${C.addSoft}` }}>
                        <GitMerge size={38} color="#fff" strokeWidth={2.2} />
                    </motion.span>
                    <motion.div initial={{ y: 12, opacity: 0 }} animate={{ y: 0, opacity: 1 }} transition={{ delay: 0.25 }} className="mt-6 text-[34px] leading-none" style={{ fontFamily: serif }}>
                        In main
                    </motion.div>
                    <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} transition={{ delay: 0.35 }} className="mt-3 text-[15px] leading-[1.5]" style={{ color: C.soft }}>
                        {w.name}: PR #{w.pr} squashed into <span style={{ fontFamily: mono, fontSize: 14 }}>main</span>,{" "}
                        <span className="whitespace-nowrap">
                            <span style={{ color: C.add }}>+{count(added)}</span> <span style={{ color: C.del }}>−{count(removed)}</span>
                        </span>
                        . The branch is deleted.
                    </motion.div>
                    <div className="mt-7 w-full">
                        <Track workspace={w} big />
                    </div>
                </div>
                <div className="flex flex-col gap-2 px-4 pt-3" style={{ paddingBottom: SAFE_BOTTOM }}>
                    {autoArchive ? (
                        <>
                            <div className="flex items-center justify-center gap-2 pb-2 text-[14px]" style={{ color: C.soft }}>
                                <Archive size={15} /> Archived, as set in Settings
                            </div>
                            <button onClick={onClose} className="h-[52px] rounded-[16px] text-[17px] font-semibold" style={{ background: C.ink, color: C.inkOn }} data-shot="ship-close">
                                Done
                            </button>
                        </>
                    ) : (
                        <>
                            <div className="pb-1 text-center text-[15px] font-medium">Archive this workspace?</div>
                            <button
                                onClick={() => {
                                    phone.archive(w.id);
                                    onClose();
                                }}
                                className="flex h-[52px] items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold"
                                style={{ background: C.ink, color: C.inkOn }}
                                data-shot="ship-archive"
                            >
                                <Archive size={18} />
                                Archive
                            </button>
                            <button onClick={onClose} className="h-[48px] rounded-[16px] text-[16px] font-medium" style={{ background: C.tint, color: C.ink }} data-shot="ship-keep">
                                Keep it
                            </button>
                        </>
                    )}
                </div>
            </div>
        );

    const action = () => {
        switch (w.stage) {
            case "building":
                return (
                    <button onClick={() => (setOpening(true), phone.createPR(w.id))} disabled={opening} className="flex h-[54px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.tint, color: C.ink }} data-shot="ship-pr">
                        {opening ? <LoaderCircle size={18} className="animate-spin" /> : <GitPullRequestCreate size={18} />}
                        {opening ? "Opening the PR" : "Open a PR now"}
                    </button>
                );
            case "ready-for-pr":
                return (
                    <button onClick={() => (setOpening(true), phone.createPR(w.id))} disabled={opening} className="flex h-[54px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold text-white" style={{ background: C.pr }} data-shot="ship-pr">
                        {opening ? <LoaderCircle size={18} className="animate-spin" /> : <GitPullRequestCreate size={18} />}
                        {opening ? "Pushing and opening" : "Create pull request"}
                    </button>
                );
            case "in-review":
                return w.checks === "running" ? (
                    <button disabled className="flex h-[54px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.reviewSoft, color: C.review }}>
                        <LoaderCircle size={18} className="animate-spin" />
                        Checks are running
                    </button>
                ) : (
                    <button
                        onClick={() => {
                            phone.send(chat.id, "Answer the review note and push the fix.");
                            onOpenChat(chat.id);
                        }}
                        className="flex h-[54px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold"
                        style={{ background: C.ink, color: C.inkOn }}
                        data-shot="ship-answer"
                    >
                        <Eye size={18} />
                        Ask the agent to answer
                    </button>
                );
            case "ready-to-merge":
                return (
                    <button
                        onClick={() => {
                            setPhase("merging");
                            setTimeout(() => {
                                phone.merge(w.id);
                                setPhase("done");
                            }, 900);
                        }}
                        disabled={phase === "merging"}
                        className="flex h-[54px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold text-white"
                        style={{ background: C.add }}
                        data-shot="ship-merge"
                    >
                        {phase === "merging" ? <LoaderCircle size={18} className="animate-spin" /> : <GitMerge size={18} />}
                        {phase === "merging" ? "Merging" : "Merge into main"}
                    </button>
                );
            case "merged":
                return (
                    <button onClick={onClose} className="flex h-[54px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.tint, color: C.ink }}>
                        <CircleCheck size={18} color={C.add} />
                        In main
                    </button>
                );
        }
    };

    const S = stages[w.stage];
    return (
        <div className="flex min-h-0 flex-1 flex-col" data-shot="ship">
            <SheetHead title="Ship" onClose={onClose} />
            <div className="flex-1 overflow-y-auto px-4 pb-4" style={{ scrollbarWidth: "none" }}>
                <div className="flex items-center gap-3 pt-1">
                    <ProjectBadge project={w.project} size={44} />
                    <div className="min-w-0 flex-1">
                        <div className="truncate text-[20px] font-semibold">{w.name}</div>
                        <div className="mt-0.5 flex items-center gap-1 truncate text-[12.5px]" style={{ color: C.soft, fontFamily: mono }}>
                            <GitBranch size={12} />
                            {w.branch} <span style={{ color: C.faint }}>→</span> main
                        </div>
                    </div>
                </div>
                <div className="mt-5">
                    <Track workspace={w} big />
                </div>
                <motion.div key={w.stage} initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} className="mt-4 flex items-start gap-3 rounded-[16px] p-3.5" style={{ background: S.soft() }}>
                    <S.icon size={18} color={S.color()} strokeWidth={2.2} />
                    <div className="min-w-0 flex-1 text-[14.5px] leading-[1.45]" style={{ color: C.body }}>
                        <span className="font-semibold" style={{ color: C.ink }}>
                            {S.label}.{" "}
                        </span>
                        {w.stage === "building" && "The agent is still at work. Open a PR now as a draft, or wait for it to say it is done."}
                        {w.stage === "ready-for-pr" && "The work is done and the tests pass on the Mac. Creating the PR pushes the branch and runs the checks."}
                        {w.stage === "in-review" && (w.checks === "running" ? `PR #${w.pr} is open. The checks run and a second agent reads the diff.` : `PR #${w.pr} has a note from the review.`)}
                        {w.stage === "ready-to-merge" && `PR #${w.pr}: every check passes and the review has no note. Merging squashes it into main.`}
                        {w.stage === "merged" && `PR #${w.pr} is in main.`}
                    </div>
                </motion.div>

                {w.review && w.stage === "in-review" && (
                    <div className="mt-2 flex gap-3 rounded-[16px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                        <span className="flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-full" style={{ background: C.reviewSoft }}>
                            <Bot size={15} color={C.review} />
                        </span>
                        <div className="text-[14.5px] leading-[1.45]" style={{ color: C.body }}>
                            <div className="text-[12.5px] font-medium" style={{ color: C.soft }}>
                                Review note
                            </div>
                            {w.review.replace(/^Second agent: /, "")}
                        </div>
                    </div>
                )}

                <div className="mb-2 mt-6 flex items-baseline justify-between px-1 text-[13px] font-medium" style={{ color: C.soft }}>
                    <span>Checks</span>
                    {w.pr && (
                        <span className="flex items-center gap-1" style={{ color: C.faint }}>
                            <GitPullRequest size={12} /> #{w.pr}
                        </span>
                    )}
                </div>
                {checks.length ? (
                    <div className="overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                        {checks.map((c, i) => (
                            <div key={c.name} className="flex h-[46px] items-center gap-3 px-4" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}>
                                <span className="flex w-[18px] justify-center">
                                    <CheckIcon state={c.state} />
                                </span>
                                <span className="flex-1 text-[15px]">{c.name}</span>
                                <span className="text-[12.5px]" style={{ color: c.state === "running" ? C.build : c.state === "failing" ? C.del : c.state === "note" ? C.review : C.faint }}>
                                    {c.state === "running" ? "Running" : c.state === "failing" ? "Failed" : c.state === "note" ? "1 note" : c.name === "Unit tests" ? "42 passed" : "Passed"}
                                </span>
                            </div>
                        ))}
                    </div>
                ) : (
                    <div className="rounded-[16px] px-4 py-3.5 text-[14px]" style={{ background: C.sunk, color: C.soft }}>
                        The checks run once the PR is open: type check, unit tests, build, and a second agent's review.
                    </div>
                )}

                <div className="mb-2 mt-6 flex items-baseline justify-between px-1 text-[13px] font-medium" style={{ color: C.soft }}>
                    <span>Changes</span>
                    <span className="tabular-nums" style={{ fontFamily: mono }}>
                        <span style={{ color: C.add }}>+{count(added)}</span> <span style={{ color: C.del }}>−{count(removed)}</span>
                    </span>
                </div>
                {files.length ? (
                    <div className="overflow-hidden rounded-[16px] [&>div:first-child]:border-t-0" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                        {files.map((f) => (
                            <FileLine key={f.path} file={f} />
                        ))}
                    </div>
                ) : (
                    <div className="rounded-[16px] px-4 py-3.5 text-[14px]" style={{ background: C.sunk, color: C.soft }}>
                        No changes yet.
                    </div>
                )}
                <button onClick={() => onOpenChat(chat.id)} className="mt-4 flex h-[44px] w-full items-center justify-center gap-1.5 text-[15px] font-medium" style={{ color: C.accent }} data-shot="ship-chat">
                    Open the chat
                    <ChevronRight size={15} />
                </button>
            </div>
            <div className="px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM, boxShadow: `0 -1px 0 ${C.line}` }}>
                {w.stage === "ready-to-merge" && (
                    <div className="pb-2 text-center text-[12.5px]" style={{ color: C.soft }}>
                        Squash and merge into main · delete the branch
                    </div>
                )}
                {action()}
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
            <div className="relative flex rounded-[12px] p-[3px]" style={{ background: C.tint }}>
                {efforts.map((e) => (
                    <button key={e} onClick={() => phone.setChoice(chatId, { effort: e })} className="relative z-[1] h-[36px] flex-1 text-[13px] font-medium" data-shot={`effort-${e}`}>
                        {chat.effort === e && <motion.span layoutId="d3-effort" className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.raised, boxShadow: `0 1px 4px ${C.shadow}` }} transition={spring} />}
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
        const el = body.current;
        if (el) el.scrollTo({ top: el.scrollHeight });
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
                                            <div key={i} className="flex whitespace-pre pr-4" style={{ background: l.kind === "add" ? C.addSoft : l.kind === "del" ? C.delSoft : l.kind === "hunk" ? C.sunk : undefined, color: l.kind === "hunk" ? C.soft : C.body }}>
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
                <input autoFocus value={name} onChange={(e) => setName(e.target.value)} placeholder="What are you building?" className="w-full bg-transparent px-1 text-[26px] outline-none placeholder:text-[color:var(--ph)]" style={{ fontFamily: serif, color: C.ink }} data-shot="new-name" />
                <div className="mt-1 flex h-[20px] items-center gap-1.5 px-1 text-[12.5px]" style={{ color: C.faint, fontFamily: mono }}>
                    <GitBranch size={12} />
                    bern/{slug || "branch-name"}
                </div>

                <FieldLabel>Project</FieldLabel>
                <div className="flex flex-wrap gap-2">
                    {projects.map((p) => (
                        <button key={p.id} onClick={() => setProject(p.id)} className="flex h-[40px] items-center gap-2 rounded-[12px] pl-1.5 pr-3 text-[14.5px]" style={{ background: C.card, boxShadow: `0 0 0 ${project === p.id ? 2 : 1}px ${project === p.id ? C.ink : C.line}` }} data-shot={`project-${p.id}`}>
                            <ProjectBadge project={p.id} size={28} />
                            {p.name}
                        </button>
                    ))}
                </div>

                <FieldLabel>Runs on</FieldLabel>
                <Segmented options={(Object.keys(machines) as MachineId[]).map((id) => ({ id, label: machines[id].name, icon: <MachineDot id={id} /> }))} value={machine} onChange={(v) => setMachine(v as MachineId)} layoutId="d3-machine" />

                <FieldLabel>First message</FieldLabel>
                <textarea
                    value={prompt}
                    onChange={(e) => setPrompt(e.target.value)}
                    rows={5}
                    placeholder="Tell the agent what to do. It starts as soon as the workspace is ready."
                    className="w-full resize-none rounded-[16px] p-3.5 text-[16px] leading-[1.45] outline-none placeholder:text-[color:var(--ph)]"
                    style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.ink }}
                    data-shot="new-prompt"
                />
                <div className="mt-2 flex items-center gap-1.5 px-1 text-[12.5px]" style={{ color: C.faint }}>
                    Opus 5.5 · High · {projectById[project].repo}
                </div>
            </div>
        </div>
    );
}

// Settings and Machines ---------------------------------------------------------------------------------------------

function Toggle({ on, onChange, shot }: { on: boolean; onChange: (on: boolean) => void; shot?: string }) {
    return (
        <button onClick={() => onChange(!on)} className="relative h-[31px] w-[51px] shrink-0 rounded-full transition-colors" style={{ background: on ? C.add : C.tintStrong }} aria-pressed={on} data-shot={shot}>
            <motion.span className="absolute top-[2px] h-[27px] w-[27px] rounded-full bg-white" style={{ boxShadow: "0 2px 6px rgba(0,0,0,0.2)" }} animate={{ left: on ? 22 : 2 }} transition={spring} />
        </button>
    );
}

function Group({ title, children, foot }: { title?: string; children: React.ReactNode; foot?: string }) {
    return (
        <div className="mt-6">
            {title && (
                <div className="mb-2 px-1 text-[13px] font-medium" style={{ color: C.soft }}>
                    {title}
                </div>
            )}
            <div className="overflow-hidden rounded-[16px] [&>*+*]:border-t" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, borderColor: C.line }}>
                {children}
            </div>
            {foot && (
                <div className="mt-2 px-1 text-[12.5px] leading-[1.45]" style={{ color: C.faint }}>
                    {foot}
                </div>
            )}
        </div>
    );
}

function Row({ children, onClick, shot }: { children: React.ReactNode; onClick?: () => void; shot?: string }) {
    const Tag = onClick ? "button" : "div";
    return (
        <Tag onClick={onClick} className="flex min-h-[52px] w-full items-center gap-3 px-4 py-2.5 text-left" style={{ borderColor: C.lineStrong }} data-shot={shot}>
            {children}
        </Tag>
    );
}

function SettingsSheet({ autoArchive, onAutoArchive, onClose, onMachines }: { autoArchive: boolean; onAutoArchive: (on: boolean) => void; onClose: () => void; onMachines: () => void }) {
    const [view, setView] = useState<"main" | "voice" | "network">("main");
    const [using, setUsing] = useState(accounts[0].name);
    const [voice, setVoice] = useState(voices[0].id);
    const [music, setMusic] = useState(musicSteps[2]);
    const [notify, setNotify] = useState({ needs: true, failed: true, done: false, merged: true });
    const [tested, setTested] = useState<Record<string, "testing" | "done">>({});
    const test = (name: string) => {
        setTested((t) => ({ ...t, [name]: "testing" }));
        setTimeout(() => setTested((t) => ({ ...t, [name]: "done" })), 1300);
    };

    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <SheetHead
                title={view === "main" ? "Settings" : view === "voice" ? "Voice" : "Network"}
                onClose={view === "main" ? onClose : undefined}
                onBack={view === "main" ? undefined : () => setView("main")}
                action={
                    view === "network" ? (
                        <button onClick={() => network.forEach((d) => !d.offline && test(d.name))} className="h-[30px] rounded-full px-3 text-[13.5px] font-semibold" style={{ background: C.tint, color: C.ink }} data-shot="test-all">
                            Test all
                        </button>
                    ) : undefined
                }
            />
            <AnimatePresence mode="popLayout" initial={false}>
                <motion.div key={view} className="flex-1 overflow-y-auto px-4" style={{ paddingBottom: SAFE_BOTTOM + 8, scrollbarWidth: "none" }} initial={{ x: view === "main" ? -40 : 40, opacity: 0 }} animate={{ x: 0, opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.2 }}>
                    {view === "main" && (
                        <>
                            <div className="flex items-center gap-3 px-1 pt-2">
                                <span className="flex h-[52px] w-[52px] items-center justify-center rounded-full text-[21px] font-semibold text-white" style={{ background: C.accent }}>
                                    M
                                </span>
                                <span>
                                    <span className="block text-[19px] font-semibold">Marc</span>
                                    <span className="block text-[13.5px]" style={{ color: C.soft }}>
                                        Personal · 2 Macs · this iPhone
                                    </span>
                                </span>
                            </div>
                            <Group title="Claude accounts" foot="New chats use the account you pick. A chat that hits a limit offers the other one.">
                                {accounts.map((a) => (
                                    <Row key={a.name} onClick={() => setUsing(a.name)} shot={`account-${a.name.slice(-1)}`}>
                                        <span className="min-w-0 flex-1">
                                            <span className="flex items-baseline justify-between">
                                                <span className="text-[15.5px] font-medium">{a.name}</span>
                                                <span className="text-[12.5px]" style={{ color: C.soft }}>
                                                    {a.plan}
                                                </span>
                                            </span>
                                            <span className="mt-2 flex gap-3">
                                                <UsageBar label="5-hour" value={a.fiveHour} />
                                                <UsageBar label="Week" value={a.week} />
                                            </span>
                                        </span>
                                        <span className="flex w-[22px] justify-end">{using === a.name && <Check size={19} color={C.accent} strokeWidth={2.4} />}</span>
                                    </Row>
                                ))}
                            </Group>
                            <Group title="Shipping" foot="Merging squashes the PR into main and deletes its branch. With this on, the workspace goes to Archived right after, and Undo brings it back.">
                                <Row>
                                    <GitMerge size={19} color={C.add} />
                                    <span className="flex-1 text-[15.5px]">Archive after merge</span>
                                    <Toggle on={autoArchive} onChange={onAutoArchive} shot="auto-archive" />
                                </Row>
                            </Group>
                            <Group title="Bastion">
                                <Row onClick={() => setView("voice")} shot="settings-voice">
                                    <AudioLines size={19} color={C.soft} />
                                    <span className="flex-1 text-[15.5px]">Voice</span>
                                    <span className="text-[14px]" style={{ color: C.soft }}>
                                        {voices.find((v) => v.id === voice)?.name}
                                    </span>
                                    <ChevronRight size={16} color={C.faint} />
                                </Row>
                                <Row onClick={onMachines} shot="settings-machines">
                                    <Monitor size={19} color={C.soft} />
                                    <span className="flex-1 text-[15.5px]">Machines</span>
                                    <span className="text-[14px]" style={{ color: C.soft }}>
                                        2 Macs
                                    </span>
                                    <ChevronRight size={16} color={C.faint} />
                                </Row>
                                <Row onClick={() => setView("network")} shot="settings-network">
                                    <Wifi size={19} color={C.soft} />
                                    <span className="flex-1 text-[15.5px]">Network</span>
                                    <span className="text-[14px]" style={{ color: C.soft }}>
                                        Tailscale
                                    </span>
                                    <ChevronRight size={16} color={C.faint} />
                                </Row>
                            </Group>
                            <Group title="Notifications">
                                {(
                                    [
                                        ["needs", "An agent needs you"],
                                        ["failed", "An agent stopped"],
                                        ["done", "An agent finished"],
                                        ["merged", "A PR is ready to merge"],
                                    ] as const
                                ).map(([k, label]) => (
                                    <Row key={k}>
                                        <span className="flex-1 text-[15.5px]">{label}</span>
                                        <Toggle on={notify[k]} onChange={(on) => setNotify((n) => ({ ...n, [k]: on }))} />
                                    </Row>
                                ))}
                            </Group>
                        </>
                    )}
                    {view === "voice" && (
                        <>
                            <Group title="Your music while talking" foot="Only while you or Bastion speak.">
                                {musicSteps.map((m) => (
                                    <Row key={m} onClick={() => setMusic(m)}>
                                        <span className="flex-1 text-[15.5px]">{m}</span>
                                        {music === m && <Check size={19} color={C.accent} strokeWidth={2.4} />}
                                    </Row>
                                ))}
                            </Group>
                            <Group title="Voice" foot="Tap a voice to hear it. Your next talk uses it.">
                                {voices.map((v) => (
                                    <Row key={v.id} onClick={() => setVoice(v.id)} shot={`voice-${v.id}`}>
                                        <span className="min-w-0 flex-1">
                                            <span className="block text-[15.5px] font-medium">{v.name}</span>
                                            <span className="block text-[13px]" style={{ color: C.soft }}>
                                                {v.note}
                                            </span>
                                        </span>
                                        {voice === v.id && <Check size={19} color={C.accent} strokeWidth={2.4} />}
                                    </Row>
                                ))}
                            </Group>
                        </>
                    )}
                    {view === "network" && (
                        <Group title="From charlot" foot="A tap on a device tests it from the Mac: Tailscale's ping, then the speed both ways over the Bastion app.">
                            {network.map((d) => {
                                const state = tested[d.name];
                                const speeds = d.down ? { down: d.down, up: d.up } : state === "done" ? { down: "31.2", up: "9.8" } : null;
                                return (
                                    <Row key={d.name} onClick={d.offline ? undefined : () => test(d.name)}>
                                        <span className="flex h-[34px] w-[34px] items-center justify-center rounded-[10px]" style={{ background: C.sunk, opacity: d.offline ? 0.5 : 1 }}>
                                            {d.kind === "phone" ? <Smartphone size={17} color={C.soft} /> : <Monitor size={17} color={C.soft} />}
                                        </span>
                                        <span className="min-w-0 flex-1" style={{ opacity: d.offline ? 0.5 : 1 }}>
                                            <span className="block truncate text-[15px] font-medium">{d.name}</span>
                                            <span className="flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
                                                <span className="h-[6px] w-[6px] rounded-full" style={{ background: d.offline ? C.faint : d.state.startsWith("Closed") ? C.build : C.add }} />
                                                {d.state}
                                            </span>
                                        </span>
                                        {state === "testing" ? (
                                            <LoaderCircle size={17} color={C.soft} className="animate-spin" />
                                        ) : speeds ? (
                                            <span className="text-right text-[12.5px] font-medium tabular-nums leading-[1.35]">
                                                ↓ {speeds.down} Mbit/s
                                                <br />↑ {speeds.up} Mbit/s
                                            </span>
                                        ) : d.offline ? null : (
                                            <span className="text-[13.5px] font-medium" style={{ color: C.accent }}>
                                                Test
                                            </span>
                                        )}
                                    </Row>
                                );
                            })}
                        </Group>
                    )}
                </motion.div>
            </AnimatePresence>
        </div>
    );
}

function UsageBar({ label, value }: { label: string; value: number }) {
    return (
        <span className="flex-1">
            <span className="flex justify-between text-[11.5px]" style={{ color: C.soft }}>
                <span>{label}</span>
                <span className="tabular-nums">{value}%</span>
            </span>
            <span className="mt-1 block h-[5px] overflow-hidden rounded-full" style={{ background: C.sunk }}>
                <span className="block h-full rounded-full" style={{ width: `${value}%`, background: C.accent }} />
            </span>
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
            <div className="mb-2 mt-2 px-1 text-[13px] font-medium" style={{ color: C.soft }}>
                Macs
            </div>
            <div className="flex flex-col gap-2">
                {(Object.keys(machines) as MachineId[]).map((id) => {
                    const m = machines[id];
                    const on = phone.active.filter((w) => w.machine === id);
                    const needs = on.filter((w) => w.state === "needs-you").length;
                    return (
                        <div key={id} className="rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                            <div className="flex items-center gap-3">
                                <span className="flex h-[42px] w-[42px] items-center justify-center rounded-[12px]" style={{ background: `${m.color}22` }}>
                                    <Monitor size={21} color={m.color} />
                                </span>
                                <span className="min-w-0 flex-1">
                                    <span className="block text-[17px] font-semibold">{m.name}</span>
                                    <span className="block text-[13px]" style={{ color: C.soft }}>
                                        <span style={{ color: C.add }}>● Connected</span> · {id === "home" ? "home-mac" : "work-mac"}
                                    </span>
                                </span>
                            </div>
                            <div className="mt-3 text-[13.5px]" style={{ color: C.body }}>
                                {on.length} workspaces · {on.filter((w) => w.state === "working").length} working{needs ? ` · ${needs} needs you` : ""}
                            </div>
                            <div className="mt-3 flex gap-4">
                                <UsageBar label="CPU" value={m.cpu} />
                                <UsageBar label="Memory" value={m.memory} />
                            </div>
                        </div>
                    );
                })}
            </div>
            <div className="mb-2 mt-5 px-1 text-[13px] font-medium" style={{ color: C.soft }}>
                Phones
            </div>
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

function ProjectBadge({ project, size, state, muted }: { project: string; size: number; state?: AgentState; muted?: boolean }) {
    const p = projectById[project];
    return (
        <span className="relative block shrink-0" style={{ width: size, height: size }}>
            <span className="flex h-full w-full items-center justify-center font-semibold text-white" style={{ borderRadius: size * 0.3, background: muted ? C.mutedBadge : p.color, fontSize: size * 0.46, boxShadow: "inset 0 -1px 0 rgba(0,0,0,0.12)" }}>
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
        <span className="relative flex h-[34px] w-[34px] shrink-0 items-center justify-center">
            <svg width="34" height="34" viewBox="0 0 34 34" className="-rotate-90">
                <circle cx="17" cy="17" r={r} fill="none" stroke={C.tintStrong} strokeWidth="3" />
                <circle cx="17" cy="17" r={r} fill="none" stroke={C.accent} strokeWidth="3" strokeDasharray={c} strokeDashoffset={c * (1 - value / 100)} strokeLinecap="round" />
            </svg>
            <span className="absolute text-[9.5px] font-semibold tabular-nums" style={{ color: C.body }}>
                {value}%
            </span>
        </span>
    );
}
