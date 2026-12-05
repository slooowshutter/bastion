"use client";

// D4 "Rail": the Drawer design with a drawer in two columns, as Slack and Discord draw theirs on a phone. A slim rail
// of round icons (Home, Needs you, Ideas, then one per project) and a panel beside it with what that icon holds.
// A short drag of the chat shows the rail alone, for a quick jump; a long one shows both. The chat stays Claude's.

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
    Hand,
    House,
    Image as ImageIcon,
    Laptop,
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
    Trash,
    Volume2,
    Wifi,
    X,
} from "lucide-react";
import { createContext, useContext, useEffect, useMemo, useRef, useState } from "react";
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
    id: "d4",
    name: "Rail",
    inspiredBy: "Slack and Discord for iPhone, on the Claude Drawer",
    idea: "The Drawer, in two columns. A slim rail of round icons holds the places (Home, Needs you, Ideas) and one icon per project; the panel beside it shows what the icon holds, so a project's workspaces are one tap away. A short drag shows the rail alone, to jump in one move. The next step of a workspace (Create PR, then Merge) waits above the keyboard.",
    tryThis: [
        "Drag the chat a little to the right: the rail alone peeks out. Tap Ideas or a project to jump",
        "Drag further (or tap ☰) for the panel; tap FitFight, Pitwall, Blend… on the rail to switch",
        "Open Group image sizes → Create PR, wait for the checks, then Merge → Archive",
        "Needs you on the rail: Allow the command without opening the chat",
        "Ideas → Talk: watch the transcript, End, and the idea is saved; then Build it on a post",
        "Tap your avatar at the bottom of the rail for Settings (voice, network); try dark mode",
    ],
    light: "#FAF9F5",
    dark: "#262624",
};

// Claude's warm paper and terracotta, and Claude's own dark: warm charcoal, off-white ink, the same terracotta.
const LIGHT = {
    bg: "#FAF9F5",
    drawer: "#F1EEE6",
    rail: "#E7E3D9",
    card: "#FFFFFF",
    sunk: "#F0EDE5",
    ink: "#1F1E1B",
    onInk: "#FFFFFF",
    body: "#3D3A35",
    soft: "#74706A",
    faint: "#A9A49B",
    line: "rgba(31,30,27,0.08)",
    lineStrong: "rgba(31,30,27,0.14)",
    wash: "rgba(31,30,27,0.06)",
    selected: "rgba(31,30,27,0.07)",
    accent: "#C96442",
    accentSoft: "#F5E6DE",
    add: "#2F8F55",
    del: "#C2453A",
    bubble: "#ECE7DD",
    code: "#EEEAE1",
    scrim: "#1F1E1B",
    glass: "rgba(241,238,230,0.55)",
    menu: "rgba(255,255,255,0.94)",
    toast: "#2A2925",
    undo: "#F0A58A",
    muted: "#C9C4BA",
    grey: "#8C877E",
    chartLow: "#E4DFD4",
    chartMid: "#E3B9A6",
    failSoft: "#F8E1DE",
    addSoft: "#E3F1E8",
    addLine: "#E8F4EC",
    delLine: "#FBE9E6",
    fileLine: "#E3B9A6",
    ph: "#A9A49B",
    shadow: "rgba(31,30,27,0.10)",
    talk: "#E9DCC6",
    dot: { "needs-you": "#D9622B", failed: "#C9433A", working: "#D49A1A", unread: "#3A78DC", idle: "#C3BEB4" } as Record<AgentState, string>,
};
type Palette = typeof LIGHT;
const DARK: Palette = {
    bg: "#262624",
    drawer: "#1F1E1D",
    rail: "#181817",
    card: "#30302E",
    sunk: "#1C1C1B",
    ink: "#F3F0E8",
    onInk: "#1F1E1D",
    body: "#D6D2C8",
    soft: "#A39F96",
    faint: "#75716A",
    line: "rgba(255,255,255,0.08)",
    lineStrong: "rgba(255,255,255,0.14)",
    wash: "rgba(255,255,255,0.06)",
    selected: "rgba(255,255,255,0.08)",
    accent: "#D97757",
    accentSoft: "rgba(217,119,87,0.18)",
    add: "#62C487",
    del: "#EB7A70",
    bubble: "#3A3936",
    code: "rgba(255,255,255,0.08)",
    scrim: "#000000",
    glass: "rgba(24,24,23,0.6)",
    menu: "rgba(52,52,50,0.97)",
    toast: "#3D3C39",
    undo: "#F0A58A",
    muted: "#55524D",
    grey: "#615D57",
    chartLow: "#3A3936",
    chartMid: "#8E5946",
    failSoft: "rgba(235,122,112,0.16)",
    addSoft: "rgba(98,196,135,0.16)",
    addLine: "rgba(98,196,135,0.12)",
    delLine: "rgba(235,122,112,0.12)",
    fileLine: "rgba(217,119,87,0.5)",
    ph: "#75716A",
    shadow: "rgba(0,0,0,0.45)",
    talk: "#3B342C",
    dot: { "needs-you": "#E8763F", failed: "#E5584D", working: "#E2AA2E", unread: "#5B93EE", idle: "#5E5A54" },
};
const Pal = createContext<Palette>(LIGHT);
const usePal = () => useContext(Pal);

const spring = { type: "spring" as const, stiffness: 420, damping: 40 };
const RAIL = 68;
const DRAWER = 354;
const serif = "var(--font-new-york)";
const mono = "var(--font-sf-mono)";

/** What the rail can hold: a place, or a project by its id. */
type RailPick = "home" | "needs" | "ideas" | string;
type Page =
    | { kind: "chat" }
    | { kind: "home" }
    | { kind: "needs" }
    | { kind: "ideas"; tab?: "ideas" | "talks" | "asks" }
    | { kind: "idea"; id: string }
    | { kind: "post"; id: string }
    | { kind: "talk"; id: string };
type Sheet = null | "chats" | "plus" | "model" | "terminal" | "new" | "changes" | "merge" | "settings" | "machines" | { build: { from: "idea" | "x"; id: string } };

export default function Design() {
    const C = useDark() ? DARK : LIGHT;
    return (
        <Pal.Provider value={C}>
            <App />
        </Pal.Provider>
    );
}

function App() {
    const C = usePal();
    const phone = usePhone();
    const [chatId, setChatId] = useState("c-rule");
    const [page, setPage] = useState<Page>({ kind: "chat" });
    const [sheet, setSheet] = useState<Sheet>(null);
    const [newIn, setNewIn] = useState<string | undefined>();
    const [menuFor, setMenuFor] = useState<string | null>(null);
    const [talking, setTalking] = useState(false);
    const [merged, setMerged] = useState<string | null>(null);
    const [pick, setPick] = useState<RailPick>("fitfight");
    const x = useMotionValue(0);
    const [drawer, setDrawer] = useState<"closed" | "rail" | "open">("closed");

    const openDrawer = (to: "closed" | "rail" | "open") => {
        setDrawer(to);
        animate(x, to === "open" ? DRAWER : to === "rail" ? RAIL : 0, spring);
    };
    const current = phone.chatOf(chatId);
    const go = (next: Page) => {
        setPage(next);
        openDrawer("closed");
    };
    const openChat = (id: string) => {
        setChatId(id);
        const owner = phone.chatOf(id);
        if (owner) setPick(owner.workspace.project);
        go({ kind: "chat" });
    };
    const newWorkspace = (project?: string) => {
        setNewIn(project);
        setSheet("new");
    };

    // The chat follows a finger to the right. It rests at three places: closed, the rail alone, or the whole drawer.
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
        const end = x.get() + info.velocity.x * 0.12;
        openDrawer(end > (RAIL + DRAWER) / 2 ? "open" : end > RAIL * 0.55 ? "rail" : "closed");
    };

    const dim = useTransform(x, [0, RAIL, DRAWER], [0, 0.14, 0.34]);
    const radius = useTransform(x, [0, RAIL, DRAWER], [0, 22, 28]);
    const railShift = useTransform(x, [0, RAIL], [-30, 0]);
    const panelShift = useTransform(x, [RAIL, DRAWER], [-50, 0]);
    const panelOpacity = useTransform(x, [RAIL, RAIL + 90], [0, 1]);

    // A tap on the rail: with the panel shown, it changes the panel; with the rail alone, it jumps there at once.
    const onRail = (to: RailPick) => {
        setPick(to);
        if (drawer === "rail") {
            if (to === "home") go({ kind: "home" });
            else if (to === "needs") go({ kind: "needs" });
            else if (to === "ideas") go({ kind: "ideas" });
            else openDrawer("open");
        }
    };

    const mergeTarget = current?.workspace;

    return (
        <div className="relative h-full w-full overflow-hidden" style={{ background: C.drawer, color: C.ink, ["--ph" as string]: C.ph }}>
            <style>{`.d4-ph::placeholder{color:var(--ph)}@keyframes d4-shimmer{from{background-position:100% 0}to{background-position:-150% 0}}`}</style>
            <motion.div className="absolute inset-y-0" style={{ left: RAIL, width: DRAWER - RAIL, x: panelShift, opacity: panelOpacity, pointerEvents: drawer === "open" ? "auto" : "none" }}>
                <Panel
                    pick={pick}
                    chatId={chatId}
                    page={page}
                    onChat={openChat}
                    onGo={go}
                    onNew={newWorkspace}
                    onMenu={setMenuFor}
                    onTalk={() => {
                        openDrawer("closed");
                        setTalking(true);
                    }}
                    onMachines={() => setSheet("machines")}
                />
            </motion.div>
            {/* The rail sits over the panel, which slides in from under it. */}
            <motion.div className="absolute inset-y-0 left-0 z-[1]" style={{ width: RAIL, x: railShift }}>
                <Rail pick={pick} onPick={onRail} onNew={() => newWorkspace(projectById[pick] ? pick : undefined)} onSettings={() => setSheet("settings")} onMachines={() => setSheet("machines")} />
            </motion.div>

            <motion.div
                className="absolute inset-0 z-[2] overflow-hidden"
                style={{ x, borderRadius: radius, background: C.bg, boxShadow: `-12px 0 40px ${C.shadow}`, touchAction: "pan-y" }}
                onPanStart={onPanStart}
                onPan={onPan}
                onPanEnd={onPanEnd}
                data-shot="main"
            >
                <AnimatePresence mode="popLayout" initial={false}>
                    <motion.div key={page.kind === "chat" ? `chat-${chatId}` : JSON.stringify(page)} className="absolute inset-0" initial={{ opacity: 0, x: 18 }} animate={{ opacity: 1, x: 0 }} exit={{ opacity: 0 }} transition={{ duration: 0.2 }}>
                        {page.kind === "home" ? (
                            <Dashboard onMenu={() => openDrawer("open")} onChat={openChat} onMachines={() => setSheet("machines")} />
                        ) : page.kind === "needs" ? (
                            <NeedsPage onMenu={() => openDrawer("open")} onChat={openChat} />
                        ) : page.kind === "ideas" ? (
                            <IdeasPage tab={page.tab ?? "ideas"} onTab={(tab) => setPage({ kind: "ideas", tab })} onMenu={() => openDrawer("open")} onOpen={(p) => setPage(p)} onTalk={() => setTalking(true)} onVoice={() => setSheet("settings")} onBuild={(b) => setSheet({ build: b })} onChat={openChat} />
                        ) : page.kind === "idea" ? (
                            <IdeaPage id={page.id} onBack={() => setPage({ kind: "ideas" })} onBuild={() => setSheet({ build: { from: "idea", id: page.id } })} onTalk={(id) => setPage({ kind: "talk", id })} />
                        ) : page.kind === "post" ? (
                            <PostPage id={page.id} onBack={() => setPage({ kind: "ideas" })} onBuild={() => setSheet({ build: { from: "x", id: page.id } })} />
                        ) : page.kind === "talk" ? (
                            <TalkPage id={page.id} onBack={() => setPage({ kind: "ideas", tab: "talks" })} onResume={() => setTalking(true)} />
                        ) : current ? (
                            <ChatView
                                chatId={chatId}
                                onMenu={() => openDrawer("open")}
                                onSheet={setSheet}
                                onNewChat={() => setChatId(phone.newChat(current.workspace.id).id)}
                            />
                        ) : (
                            <EmptyChat onMenu={() => openDrawer("open")} onHome={() => go({ kind: "home" })} />
                        )}
                    </motion.div>
                </AnimatePresence>
                <motion.div
                    className="absolute inset-0 z-40"
                    style={{ background: C.scrim, opacity: dim, pointerEvents: drawer !== "closed" ? "auto" : "none" }}
                    onClick={() => openDrawer("closed")}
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
                            initialProject={newIn}
                            onClose={() => setSheet(null)}
                            onMade={(w) => {
                                setSheet(null);
                                openChat(w.chats[0].id);
                            }}
                        />
                    </SheetShell>
                )}
                {sheet === "merge" && mergeTarget && (
                    <SheetShell key="merge" onClose={() => setSheet(null)}>
                        <MergeSheet
                            workspace={mergeTarget}
                            onClose={() => setSheet(null)}
                            onMerge={() => {
                                phone.merge(mergeTarget.id);
                                setSheet(null);
                                setTimeout(() => setMerged(mergeTarget.id), 260);
                            }}
                        />
                    </SheetShell>
                )}
                {sheet === "settings" && (
                    <SheetShell key="settings" onClose={() => setSheet(null)} tall>
                        <SettingsSheet onClose={() => setSheet(null)} onMachines={() => setSheet("machines")} />
                    </SheetShell>
                )}
                {sheet === "machines" && (
                    <SheetShell key="machines" onClose={() => setSheet(null)}>
                        <MachinesSheet onClose={() => setSheet(null)} />
                    </SheetShell>
                )}
                {sheet !== null && typeof sheet === "object" && (
                    <SheetShell key="build" onClose={() => setSheet(null)} tall>
                        <BuildItSheet
                            from={sheet.build.from}
                            id={sheet.build.id}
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
                                    window.dispatchEvent(new CustomEvent("d4-attach", { detail: what }));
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

            <AnimatePresence>
                {talking && (
                    <TalkLive
                        onClose={() => setTalking(false)}
                        onOpenIdea={(id) => {
                            setTalking(false);
                            go({ kind: "idea", id });
                        }}
                    />
                )}
            </AnimatePresence>

            <AnimatePresence>
                {merged && (
                    <MergedCard
                        workspaceId={merged}
                        onKeep={() => setMerged(null)}
                        onArchive={() => {
                            phone.archive(merged);
                            setMerged(null);
                            go({ kind: "home" });
                        }}
                    />
                )}
            </AnimatePresence>

            <UndoToast />
        </div>
    );
}

// The rail ----------------------------------------------------------------------------------------------------------

type Phone = ReturnType<typeof usePhone>;

/** The most urgent state among the workspaces of a project, for the dot on its rail icon. */
function projectState(phone: Phone, project: string): AgentState {
    const states = phone.active.filter((w) => w.project === project).map((w) => w.state);
    return (["needs-you", "failed", "working", "unread"] as AgentState[]).find((s) => states.includes(s)) ?? "idle";
}

/** The approval that waits in a workspace, with its chat, if there is one. */
function waitingIn(phone: Phone, w: Workspace): { chatId: string; approval: Approval } | undefined {
    for (const c of w.chats) {
        const b = [...phone.blocks(c.id)].reverse().find((x): x is Extract<Block, { kind: "approval" }> => x.kind === "approval" && x.approval.status === "waiting");
        if (b) return { chatId: c.id, approval: b.approval };
    }
}

function Rail({ pick, onPick, onNew, onSettings, onMachines }: { pick: RailPick; onPick: (p: RailPick) => void; onNew: () => void; onSettings: () => void; onMachines: () => void }) {
    const C = usePal();
    const phone = usePhone();
    const used = projects.filter((p) => phone.workspaces.some((w) => w.project === p.id));
    return (
        <div className="flex h-full flex-col items-center" style={{ background: C.rail, paddingTop: SAFE_TOP - 2, paddingBottom: SAFE_BOTTOM - 4 }}>
            <RailButton selected={pick === "home"} onClick={() => onPick("home")} label="Home" shot="rail-home">
                <House size={21} strokeWidth={1.9} />
            </RailButton>
            <RailButton selected={pick === "needs"} onClick={() => onPick("needs")} label="Needs you" shot="rail-needs" badge={phone.needsYou.length}>
                <Hand size={21} strokeWidth={1.9} />
            </RailButton>
            <RailButton selected={pick === "ideas"} onClick={() => onPick("ideas")} label="Ideas" shot="rail-ideas">
                <Lightbulb size={21} strokeWidth={1.9} />
            </RailButton>
            <span className="my-2 h-[2px] w-[28px] shrink-0 rounded-full" style={{ background: C.lineStrong }} />
            <div className="flex min-h-0 w-full flex-1 flex-col items-center overflow-y-auto" style={{ scrollbarWidth: "none" }}>
                {used.map((p) => (
                    <RailButton key={p.id} selected={pick === p.id} onClick={() => onPick(p.id)} label={p.name} shot={`rail-${p.id}`} color={p.color} state={projectState(phone, p.id)}>
                        <span className="text-[18px] font-semibold text-white">{p.letter}</span>
                    </RailButton>
                ))}
                <button onClick={onNew} className="mt-1 flex h-[44px] w-[44px] shrink-0 items-center justify-center rounded-full" style={{ background: C.card, color: C.accent, boxShadow: `0 0 0 1px ${C.line}` }} aria-label="New workspace" data-shot="rail-new">
                    <Plus size={22} strokeWidth={2.1} />
                </button>
            </div>
            <button onClick={onMachines} className="mt-2 flex h-[44px] w-[44px] items-center justify-center rounded-full" style={{ color: C.soft }} aria-label="Machines" data-shot="rail-machines">
                <span className="relative">
                    <Monitor size={21} strokeWidth={1.8} />
                    <span className="absolute -bottom-[2px] -right-[3px] flex gap-[2px] rounded-full p-[2px]" style={{ background: C.rail }}>
                        {(Object.keys(machines) as MachineId[]).map((id) => (
                            <span key={id} className="h-[5px] w-[5px] rounded-full" style={{ background: machines[id].online ? machines[id].color : C.faint }} />
                        ))}
                    </span>
                </span>
            </button>
            <button onClick={onSettings} className="relative mt-1 flex h-[48px] w-[48px] items-center justify-center" aria-label="Settings" data-shot="rail-account">
                <UsageRing value={account.fiveHour} size={46} />
                <span className="absolute flex h-[34px] w-[34px] items-center justify-center rounded-full text-[14px] font-semibold text-white" style={{ background: C.accent }}>
                    M
                </span>
            </button>
        </div>
    );
}

function RailButton({ selected, onClick, label, shot, children, badge, color, state }: { selected: boolean; onClick: () => void; label: string; shot: string; children: React.ReactNode; badge?: number; color?: string; state?: AgentState }) {
    const C = usePal();
    const lit = state === "needs-you" || state === "failed" || state === "unread";
    return (
        <div className="relative flex w-full shrink-0 justify-center py-[5px]">
            {/* Discord's pill: tall for the one in front, a dot for one with news. */}
            <motion.span className="absolute left-0 top-1/2 w-[4px] -translate-y-1/2 rounded-r-full" style={{ background: C.ink }} animate={{ height: selected ? 34 : lit ? 8 : 0, opacity: selected || lit ? 1 : 0 }} transition={spring} />
            <motion.button
                onClick={onClick}
                className="relative flex h-[44px] w-[44px] items-center justify-center"
                animate={{ borderRadius: selected ? 15 : 22 }}
                transition={spring}
                style={{ background: color ?? (selected ? C.accent : C.card), color: color ? "#fff" : selected ? "#fff" : C.body, boxShadow: color ? "inset 0 -1px 0 rgba(0,0,0,0.12)" : `0 0 0 1px ${C.line}` }}
                whileTap={{ scale: 0.92 }}
                aria-label={label}
                data-shot={shot}
            >
                {children}
                {badge ? (
                    <span className="absolute -right-[5px] -top-[4px] flex h-[19px] min-w-[19px] items-center justify-center rounded-full px-1 text-[11px] font-bold text-white" style={{ background: C.dot["needs-you"], boxShadow: `0 0 0 2.5px ${C.rail}` }}>
                        {badge}
                    </span>
                ) : null}
                {state && state !== "idle" && (
                    <span className="absolute -bottom-[3px] -right-[3px] flex rounded-full p-[2.5px]" style={{ background: C.rail }}>
                        <StateDot state={state} size={10} />
                    </span>
                )}
            </motion.button>
        </div>
    );
}

// The panel ---------------------------------------------------------------------------------------------------------

function Panel({
    pick,
    chatId,
    page,
    onChat,
    onGo,
    onNew,
    onMenu,
    onTalk,
    onMachines,
}: {
    pick: RailPick;
    chatId: string;
    page: Page;
    onChat: (id: string) => void;
    onGo: (p: Page) => void;
    onNew: (project?: string) => void;
    onMenu: (id: string) => void;
    onTalk: () => void;
    onMachines: () => void;
}) {
    const C = usePal();
    return (
        <div className="relative h-full overflow-hidden" style={{ background: C.drawer }}>
            <AnimatePresence mode="popLayout" initial={false}>
                <motion.div key={pick} className="absolute inset-0 flex flex-col" initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} transition={{ duration: 0.18 }}>
                    {pick === "home" ? (
                        <HomePanel onGo={onGo} onChat={onChat} onMachines={onMachines} />
                    ) : pick === "needs" ? (
                        <NeedsPanel onGo={onGo} onChat={onChat} />
                    ) : pick === "ideas" ? (
                        <IdeasPanel onGo={onGo} onTalk={onTalk} />
                    ) : (
                        <ProjectPanel project={pick} chatId={chatId} chatOpen={page.kind === "chat"} onChat={onChat} onNew={() => onNew(pick)} onMenu={onMenu} />
                    )}
                </motion.div>
            </AnimatePresence>
        </div>
    );
}

function PanelHead({ title, sub, action }: { title: React.ReactNode; sub?: React.ReactNode; action?: React.ReactNode }) {
    const C = usePal();
    return (
        <div className="flex shrink-0 items-start gap-2 px-4 pb-2" style={{ paddingTop: SAFE_TOP + 2 }}>
            <div className="min-w-0 flex-1">
                <div className="truncate text-[23px] leading-[1.15]" style={{ fontFamily: serif }}>
                    {title}
                </div>
                {sub && (
                    <div className="mt-0.5 truncate text-[12.5px]" style={{ color: C.soft }}>
                        {sub}
                    </div>
                )}
            </div>
            {action}
        </div>
    );
}

function PanelRow({ icon, label, onClick, shot, trail, strong }: { icon: React.ReactNode; label: React.ReactNode; onClick: () => void; shot?: string; trail?: React.ReactNode; strong?: boolean }) {
    const C = usePal();
    return (
        <button onClick={onClick} className="flex h-[44px] w-full items-center gap-3 rounded-[12px] px-3 text-left" style={{ color: C.ink }} data-shot={shot}>
            <span style={{ color: strong ? C.accent : C.body }}>{icon}</span>
            <span className={`flex-1 truncate text-[15.5px] ${strong ? "font-medium" : ""}`}>{label}</span>
            {trail ?? <ChevronRight size={16} color={C.faint} />}
        </button>
    );
}

function Section({ title, count: n, icon }: { title: string; count?: number; icon?: React.ReactNode }) {
    const C = usePal();
    return (
        <div className="flex items-center gap-1.5 px-4 pb-1 pt-4 text-[13px] font-medium" style={{ color: C.soft }}>
            {icon}
            <span className="flex-1">{title}</span>
            {n !== undefined && <span className="tabular-nums" style={{ color: C.faint }}>{n}</span>}
        </div>
    );
}

const stageIcon: Record<Stage, React.ComponentType<{ size?: number; color?: string; strokeWidth?: number }>> = {
    building: Hammer,
    "ready-for-pr": GitPullRequest,
    "in-review": LoaderCircle,
    "ready-to-merge": GitMerge,
    merged: Check,
};

function ProjectPanel({ project, chatId, chatOpen, onChat, onNew, onMenu }: { project: string; chatId: string; chatOpen: boolean; onChat: (id: string) => void; onNew: () => void; onMenu: (id: string) => void }) {
    const C = usePal();
    const phone = usePhone();
    const p = projectById[project];
    const [query, setQuery] = useState("");
    const [showArchived, setShowArchived] = useState(false);
    const q = query.trim().toLowerCase();
    const match = (w: Workspace) => !q || w.name.toLowerCase().includes(q) || w.branch.includes(q) || w.chats.some((c) => c.title.toLowerCase().includes(q));
    const list = phone.active.filter((w) => w.project === project && match(w));
    const pinned = list.filter((w) => w.pinned);
    const rest = list.filter((w) => !w.pinned);
    const archived = phone.archived.filter((w) => w.project === project);

    return (
        <>
            <PanelHead title={p.name} sub={<span style={{ fontFamily: mono }}>{p.repo}</span>} />
            <div className="px-3 pb-1">
                <label className="flex h-[38px] items-center gap-2 rounded-[11px] px-3" style={{ background: C.wash }}>
                    <Search size={16} color={C.soft} strokeWidth={2} />
                    <input value={query} onChange={(e) => setQuery(e.target.value)} placeholder={`Search ${p.name}`} className="d4-ph min-w-0 flex-1 bg-transparent text-[15.5px] outline-none" data-shot="drawer-search" />
                    {query && (
                        <button onClick={() => setQuery("")} aria-label="Clear">
                            <X size={15} color={C.soft} />
                        </button>
                    )}
                </label>
            </div>
            <div className="flex-1 overflow-y-auto overscroll-contain pb-6" style={{ scrollbarWidth: "none" }}>
                <div className="px-1 pt-1">
                    <PanelRow icon={<SquarePen size={18} strokeWidth={1.9} />} label={`New workspace in ${p.name}`} onClick={onNew} shot="panel-new" trail={<span />} strong />
                </div>
                {pinned.length > 0 && <Section title="Pinned" icon={<Pin size={12} />} />}
                {pinned.map((w) => (
                    <WorkspaceItem key={w.id} workspace={w} chatId={chatId} chatOpen={chatOpen} onChat={onChat} onMenu={onMenu} showStage />
                ))}
                {stageOrder.map((s) => {
                    const items = rest.filter((w) => w.stage === s);
                    if (!items.length) return null;
                    const Icon = stageIcon[s];
                    return (
                        <div key={s}>
                            <Section title={stageLabel[s]} count={items.length} icon={<Icon size={12} strokeWidth={2.2} />} />
                            {items.map((w) => (
                                <WorkspaceItem key={w.id} workspace={w} chatId={chatId} chatOpen={chatOpen} onChat={onChat} onMenu={onMenu} />
                            ))}
                        </div>
                    );
                })}
                {list.length === 0 && (
                    <div className="px-6 py-10 text-center text-[14px] leading-[1.5]" style={{ color: C.soft }}>
                        {q ? `Nothing matches “${query}”.` : `No workspace in ${p.name} right now.`}
                    </div>
                )}
                {archived.length > 0 && (
                    <div className="mt-3 px-2">
                        <button onClick={() => setShowArchived((v) => !v)} className="flex h-[42px] w-full items-center gap-3 rounded-[12px] px-3 text-left" data-shot="drawer-archived">
                            <Archive size={17} color={C.soft} strokeWidth={1.8} />
                            <span className="flex-1 text-[14.5px]" style={{ color: C.soft }}>
                                Archived
                            </span>
                            <span className="text-[13px] tabular-nums" style={{ color: C.faint }}>
                                {archived.length}
                            </span>
                            <motion.span animate={{ rotate: showArchived ? 90 : 0 }}>
                                <ChevronRight size={15} color={C.faint} />
                            </motion.span>
                        </button>
                        <AnimatePresence initial={false}>
                            {showArchived && (
                                <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} className="overflow-hidden">
                                    {archived.map((w) => (
                                        <div key={w.id} className="flex items-center gap-2.5 py-2 pl-3 pr-1">
                                            <div className="min-w-0 flex-1">
                                                <div className="truncate text-[14.5px]" style={{ color: C.body }}>
                                                    {w.name}
                                                </div>
                                                <div className="truncate text-[12px]" style={{ color: C.faint }}>
                                                    {w.pr ? `PR #${w.pr} · ` : ""}
                                                    {w.age} ago
                                                </div>
                                            </div>
                                            <button onClick={() => phone.unarchive(w.id)} className="flex h-[30px] items-center gap-1.5 rounded-full px-2.5 text-[12.5px] font-medium" style={{ background: C.card, color: C.ink, boxShadow: `0 0 0 1px ${C.line}` }} data-shot={`restore-${w.id}`}>
                                                <ArchiveRestore size={13} />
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
        </>
    );
}

function WorkspaceItem({ workspace: w, chatId, chatOpen, onChat, onMenu, showStage }: { workspace: Workspace; chatId: string; chatOpen: boolean; onChat: (id: string) => void; onMenu: (id: string) => void; showStage?: boolean }) {
    const C = usePal();
    const phone = usePhone();
    const holds = w.chats.some((c) => c.id === chatId) && chatOpen;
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
    const Icon = stageIcon[w.stage];

    return (
        <div className="px-2">
            <SwipeRow
                radius={12}
                actionWidth={68}
                leading={[{ id: "pin", label: w.pinned ? "Unpin" : "Pin", icon: w.pinned ? <PinOff size={17} /> : <Pin size={17} />, color: "#D49A1A", onAction: () => phone.togglePin(w.id) }]}
                trailing={[
                    { id: "archive", label: "Archive", icon: <Archive size={17} />, color: C.accent, onAction: () => phone.archive(w.id) },
                    { id: "more", label: "More", icon: <Ellipsis size={17} />, color: C.grey, onAction: () => onMenu(w.id) },
                ]}
            >
                <div
                    className="flex items-center gap-2.5 rounded-[12px] py-[8px] pl-2.5 pr-0.5"
                    style={{ background: holds ? C.selected : C.drawer }}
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
                    <span className="relative flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-[9px]" style={{ background: w.stage === "ready-to-merge" ? C.addSoft : w.stage === "ready-for-pr" ? C.accentSoft : C.wash }}>
                        <Icon size={15} strokeWidth={2} color={w.stage === "ready-to-merge" ? C.add : w.stage === "ready-for-pr" ? C.accent : C.soft} />
                        {w.state !== "idle" && (
                            <span className="absolute -bottom-[3px] -right-[3px] flex rounded-full p-[2px]" style={{ background: holds ? C.drawer : C.drawer }}>
                                <StateDot state={w.state} size={8} />
                            </span>
                        )}
                    </span>
                    <div className="min-w-0 flex-1">
                        <div className="flex items-baseline gap-2">
                            <span className={`truncate text-[15px] ${w.state === "unread" || w.state === "needs-you" ? "font-semibold" : "font-medium"}`}>{w.name}</span>
                            <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: C.faint }}>
                                {w.age}
                            </span>
                        </div>
                        <div className="flex items-center gap-1.5 truncate text-[12.5px]" style={{ color: w.state === "needs-you" ? C.dot["needs-you"] : w.state === "failed" ? C.dot.failed : C.soft }}>
                            {showStage && w.stage !== "building" && <StageChip stage={w.stage} small />}
                            <span className="truncate">{w.state === "working" ? <Shimmer text={w.detail} /> : w.detail}</span>
                        </div>
                    </div>
                    {w.chats.length > 1 ? (
                        <button
                            onClick={(e) => {
                                e.stopPropagation();
                                setOpen((v) => !v);
                            }}
                            className="flex h-[36px] w-[28px] items-center justify-center"
                            aria-label={open ? "Hide chats" : "Show chats"}
                            data-shot={`expand-${w.id}`}
                        >
                            <motion.span animate={{ rotate: open ? 90 : 0 }} transition={spring}>
                                <ChevronRight size={15} color={C.faint} />
                            </motion.span>
                        </button>
                    ) : (
                        <span className="w-[28px]" />
                    )}
                </div>
            </SwipeRow>
            <AnimatePresence initial={false}>
                {open && (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.22 }} className="overflow-hidden">
                        <div className="relative ml-[24px] flex flex-col border-l py-1 pl-2" style={{ borderColor: C.lineStrong }}>
                            {w.chats.map((c) => {
                                const on = c.id === chatId && chatOpen;
                                return (
                                    <button key={c.id} onClick={() => onChat(c.id)} className="flex h-[36px] items-center gap-2.5 rounded-[10px] px-2.5 text-left" style={{ background: on ? C.selected : undefined }} data-shot={`chat-${c.id}`}>
                                        <StateDot state={c.state} size={7} />
                                        <span className={`flex-1 truncate text-[14px] ${on ? "font-medium" : ""}`} style={{ color: on ? C.ink : C.body }}>
                                            {c.title}
                                        </span>
                                        <span className="text-[11.5px]" style={{ color: C.faint }}>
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

function HomePanel({ onGo, onChat, onMachines }: { onGo: (p: Page) => void; onChat: (id: string) => void; onMachines: () => void }) {
    const C = usePal();
    const phone = usePhone();
    const working = phone.active.filter((w) => w.state === "working");
    const ready = phone.active.filter((w) => w.stage === "ready-for-pr" || w.stage === "ready-to-merge");
    return (
        <>
            <PanelHead title="Home" sub="Saturday 28 November" />
            <div className="flex-1 overflow-y-auto px-3 pb-6" style={{ scrollbarWidth: "none" }}>
                <button onClick={() => onGo({ kind: "home" })} className="mt-1 w-full rounded-[16px] p-3.5 text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-shot="panel-dashboard">
                    <div className="flex items-center justify-between">
                        <span className="text-[14px] font-medium">Usage</span>
                        <span className="flex items-center gap-0.5 text-[12.5px]" style={{ color: C.accent }}>
                            Dashboard <ChevronRight size={14} />
                        </span>
                    </div>
                    <Meter label="5-hour window" value={account.fiveHour} note={account.fiveHourReset} />
                    <Meter label="This week" value={account.week} note={account.weekReset} />
                </button>
                <div className="mt-2 grid grid-cols-2 gap-2">
                    <MiniStat label="Spent today" value={`$${today.cost.toFixed(2)}`} />
                    <MiniStat label="Merged" value={String(today.merged)} />
                </div>
                {ready.length > 0 && <Section title="Ready to ship" count={ready.length} icon={<GitPullRequest size={12} />} />}
                {ready.map((w) => (
                    <button key={w.id} onClick={() => onChat(w.chats[0].id)} className="flex w-full items-center gap-2.5 rounded-[12px] px-2.5 py-2 text-left" data-shot={`ready-${w.id}`}>
                        <ProjectBadge project={w.project} size={26} />
                        <span className="min-w-0 flex-1">
                            <span className="block truncate text-[14.5px] font-medium">{w.name}</span>
                            <StageChip stage={w.stage} small />
                        </span>
                    </button>
                ))}
                <Section title="Working now" count={working.length} />
                {working.map((w) => (
                    <button key={w.id} onClick={() => onChat(w.chats[0].id)} className="flex w-full items-center gap-2.5 rounded-[12px] px-2.5 py-2 text-left">
                        <ProjectBadge project={w.project} size={26} state="working" />
                        <span className="min-w-0 flex-1">
                            <span className="block truncate text-[14.5px] font-medium">{w.name}</span>
                            <span className="block truncate text-[12.5px]">
                                <Shimmer text={w.detail} />
                            </span>
                        </span>
                    </button>
                ))}
                <Section title="Machines" />
                <button onClick={onMachines} className="w-full rounded-[14px] px-3 py-1 text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-shot="panel-machines">
                    {(Object.keys(machines) as MachineId[]).map((id, i) => (
                        <div key={id} className="flex items-center gap-2.5 py-2.5" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}>
                            <MachineDot id={id} />
                            <span className="flex-1 text-[14.5px]">{machines[id].name}</span>
                            <span className="text-[12.5px]" style={{ color: C.soft }}>
                                {machines[id].agents} agents
                            </span>
                        </div>
                    ))}
                </button>
            </div>
        </>
    );
}

function MiniStat({ label, value }: { label: string; value: string }) {
    const C = usePal();
    return (
        <div className="rounded-[14px] px-3 py-2.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
            <div className="text-[12px]" style={{ color: C.soft }}>
                {label}
            </div>
            <div className="text-[20px] font-semibold tabular-nums tracking-[-0.02em]">{value}</div>
        </div>
    );
}

function NeedsPanel({ onGo, onChat }: { onGo: (p: Page) => void; onChat: (id: string) => void }) {
    const C = usePal();
    const phone = usePhone();
    return (
        <>
            <PanelHead
                title="Needs you"
                sub={phone.needsYou.length ? `${phone.needsYou.length} waiting for an answer` : "All clear"}
                action={
                    <button onClick={() => onGo({ kind: "needs" })} className="mt-1 flex h-[30px] items-center rounded-full px-3 text-[13px] font-medium" style={{ background: C.wash, color: C.body }} data-shot="panel-needs-page">
                        Open
                    </button>
                }
            />
            <div className="flex-1 overflow-y-auto px-3 pb-6" style={{ scrollbarWidth: "none" }}>
                {phone.needsYou.length === 0 ? <AllClear /> : <div className="flex flex-col gap-2 pt-1">{phone.needsYou.map((w) => <NeedCard key={w.id} workspace={w} onChat={onChat} compact />)}</div>}
            </div>
        </>
    );
}

function IdeasPanel({ onGo, onTalk }: { onGo: (p: Page) => void; onTalk: () => void }) {
    const C = usePal();
    const phone = usePhone();
    const [text, setText] = useState("");
    const notSent = phone.ideas.filter((i) => i.pending).length;
    return (
        <>
            <PanelHead title="Ideas" sub={`${phone.ideas.length} ideas · ${xPosts.length} posts${notSent ? ` · ${notSent} not sent yet` : ""}`} />
            <div className="flex-1 overflow-y-auto px-3 pb-6" style={{ scrollbarWidth: "none" }}>
                <TalkButton onClick={onTalk} />
                <IdeaInput value={text} onChange={setText} onAdd={() => {
                    if (!text.trim()) return;
                    phone.addIdea({ title: text.trim(), body: "" });
                    setText("");
                }} />
                <div className="mt-2 px-1">
                    <PanelRow icon={<Lightbulb size={18} strokeWidth={1.9} />} label="All ideas and posts" onClick={() => onGo({ kind: "ideas", tab: "ideas" })} shot="panel-ideas-all" trail={<span className="text-[13px] tabular-nums" style={{ color: C.faint }}>{phone.ideas.length + xPosts.length}</span>} />
                    <PanelRow icon={<AudioLines size={18} strokeWidth={1.9} />} label="Talks" onClick={() => onGo({ kind: "ideas", tab: "talks" })} shot="panel-talks" trail={<span className="text-[13px] tabular-nums" style={{ color: C.faint }}>{talks.length}</span>} />
                    <PanelRow icon={<Hammer size={18} strokeWidth={1.9} />} label="Asks" onClick={() => onGo({ kind: "ideas", tab: "asks" })} shot="panel-asks" trail={<span className="text-[13px] tabular-nums" style={{ color: C.faint }}>{phone.asks.length}</span>} />
                </div>
                <Section title="Recent" />
                {phone.ideas.slice(0, 5).map((i) => (
                    <button key={i.id} onClick={() => onGo({ kind: "idea", id: i.id })} className="flex w-full items-start gap-2.5 rounded-[12px] px-2 py-2 text-left" data-shot={`panel-idea-${i.id}`}>
                        <span className="mt-[1px] flex h-[26px] w-[26px] shrink-0 items-center justify-center rounded-full" style={{ background: C.talk }}>
                            {i.source === "voice" ? <AudioLines size={13} color={C.accent} /> : <Lightbulb size={13} color={C.accent} />}
                        </span>
                        <span className="min-w-0 flex-1">
                            <span className="block truncate text-[14.5px] font-medium">{i.title}</span>
                            <span className="block truncate text-[12.5px]" style={{ color: i.pending ? C.accent : C.soft }}>
                                {i.pending ? "Not sent yet" : i.summary || i.body.split("\n")[0]}
                            </span>
                        </span>
                        <span className="text-[11.5px]" style={{ color: C.faint }}>
                            {i.age}
                        </span>
                    </button>
                ))}
            </div>
        </>
    );
}

function TalkButton({ onClick }: { onClick: () => void }) {
    const C = usePal();
    return (
        <motion.button whileTap={{ scale: 0.97 }} onClick={onClick} className="relative mt-1 flex h-[54px] w-full items-center justify-center gap-2.5 overflow-hidden rounded-[18px] text-[17px] font-semibold" style={{ background: C.talk, color: C.ink }} data-shot="talk">
            <Bars playing={false} color={C.accent} />
            Talk
        </motion.button>
    );
}

function IdeaInput({ value, onChange, onAdd }: { value: string; onChange: (v: string) => void; onAdd: () => void }) {
    const C = usePal();
    return (
        <label className="mt-2 flex h-[44px] items-center gap-2 rounded-[14px] pl-3.5 pr-1.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
            <input
                value={value}
                onChange={(e) => onChange(e.target.value)}
                onKeyDown={(e) => {
                    if (e.key === "Enter") onAdd();
                }}
                placeholder="Type an idea"
                className="d4-ph min-w-0 flex-1 bg-transparent text-[15.5px] outline-none"
                data-shot="idea-input"
            />
            <motion.button onClick={onAdd} animate={{ opacity: value.trim() ? 1 : 0.35 }} className="flex h-[32px] w-[32px] items-center justify-center rounded-full" style={{ background: C.accent }} aria-label="Save idea" data-shot="idea-add">
                <ArrowUp size={17} color="#fff" strokeWidth={2.4} />
            </motion.button>
        </label>
    );
}

/** A waveform of five bars; it moves while someone speaks. */
function Bars({ playing, color, height = 18 }: { playing: boolean; color: string; height?: number }) {
    const base = [0.45, 0.8, 1, 0.7, 0.4];
    return (
        <span className="flex items-center gap-[3px]" style={{ height }}>
            {base.map((h, i) => (
                <motion.span
                    key={i}
                    className="w-[3px] rounded-full"
                    style={{ background: color, height: height * h }}
                    animate={playing ? { scaleY: [1, 0.35 + ((i * 37) % 60) / 100, 1.15, 0.6, 1] } : { scaleY: 1 }}
                    transition={playing ? { repeat: Infinity, duration: 0.9 + i * 0.13, ease: "easeInOut" } : { duration: 0.2 }}
                />
            ))}
        </span>
    );
}

function StageChip({ stage, small }: { stage: Stage; small?: boolean }) {
    const C = usePal();
    const tone = stage === "ready-to-merge" ? { bg: C.addSoft, fg: C.add } : stage === "ready-for-pr" ? { bg: C.accentSoft, fg: C.accent } : stage === "merged" ? { bg: "rgba(139,92,246,0.14)", fg: "#8B6CF0" } : { bg: C.wash, fg: C.soft };
    const Icon = stageIcon[stage];
    return (
        <span className={`inline-flex shrink-0 items-center gap-1 rounded-full font-medium ${small ? "h-[18px] px-1.5 text-[10.5px]" : "h-[20px] px-2 text-[11.5px]"}`} style={{ background: tone.bg, color: tone.fg }}>
            <Icon size={small ? 10 : 11} strokeWidth={2.4} />
            {stageLabel[stage]}
        </span>
    );
}

function AllClear() {
    const C = usePal();
    return (
        <div className="flex flex-col items-center px-6 py-14 text-center">
            <motion.span initial={{ scale: 0.6, opacity: 0 }} animate={{ scale: 1, opacity: 1 }} transition={spring} className="flex h-[52px] w-[52px] items-center justify-center rounded-full" style={{ background: C.addSoft }}>
                <Check size={26} color={C.add} strokeWidth={2.4} />
            </motion.span>
            <div className="mt-4 text-[20px]" style={{ fontFamily: serif }}>
                Nothing needs you
            </div>
            <div className="mt-1 text-[13.5px]" style={{ color: C.soft }}>
                The agents will ask here when they do.
            </div>
        </div>
    );
}

/** One thing that waits for the owner, answered right here: the command to allow, or the failure to go past. */
function NeedCard({ workspace: w, onChat, compact }: { workspace: Workspace; onChat: (id: string) => void; compact?: boolean }) {
    const C = usePal();
    const phone = usePhone();
    const waiting = waitingIn(phone, w);
    const chat = w.chats.find((c) => c.state === w.state) ?? w.chats[0];
    const failed = w.state === "failed";
    return (
        <motion.div layout initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, scale: 0.96 }} className="rounded-[18px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, padding: compact ? 12 : 14 }} data-shot={`need-${w.id}`}>
            <button onClick={() => onChat(chat.id)} className="flex w-full items-center gap-2.5 text-left">
                <ProjectBadge project={w.project} size={compact ? 28 : 32} />
                <span className="min-w-0 flex-1">
                    <span className={`block truncate font-semibold ${compact ? "text-[14.5px]" : "text-[15.5px]"}`}>{w.name}</span>
                    <span className="flex items-center gap-1.5 truncate text-[12.5px]" style={{ color: C.soft }}>
                        <MachineDot id={w.machine} />
                        {machines[w.machine].short} · {chat.title}
                    </span>
                </span>
                <ChevronRight size={16} color={C.faint} />
            </button>
            {waiting ? (
                <>
                    <div className="mt-2.5 text-[13px]" style={{ color: C.body }}>
                        {waiting.approval.detail}
                    </div>
                    <div className="mt-1.5 truncate rounded-[10px] px-2.5 py-1.5 text-[12.5px]" style={{ background: C.sunk, fontFamily: mono }}>
                        <span style={{ color: C.faint }}>$ </span>
                        {waiting.approval.command}
                    </div>
                    <div className="mt-2.5 flex gap-2">
                        <button onClick={() => phone.answer(waiting.chatId, waiting.approval.id, false)} className="h-[38px] flex-1 rounded-[12px] text-[14.5px] font-medium" style={{ background: C.sunk, color: C.ink }} data-shot={`need-deny-${w.id}`}>
                            Deny
                        </button>
                        <button onClick={() => phone.answer(waiting.chatId, waiting.approval.id, true)} className="h-[38px] flex-[1.5] rounded-[12px] text-[14.5px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot={`need-allow-${w.id}`}>
                            Allow
                        </button>
                    </div>
                </>
            ) : failed ? (
                <>
                    <div className="mt-2.5 flex items-start gap-2 text-[13px] leading-[1.45]" style={{ color: C.dot.failed }}>
                        <CircleAlert size={15} className="mt-[1px] shrink-0" />
                        {w.detail}
                    </div>
                    <button onClick={() => phone.send(chat.id, "Go on with Claude account a.")} className="mt-2.5 flex h-[38px] w-full items-center justify-center gap-1.5 rounded-[12px] text-[14.5px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot={`need-retry-${w.id}`}>
                        <RotateCw size={15} />
                        Go on with account a
                    </button>
                </>
            ) : (
                <div className="mt-2 text-[13px]" style={{ color: C.soft }}>
                    {w.detail}
                </div>
            )}
        </motion.div>
    );
}

function ContextMenu({ workspaceId, onClose, onTerminal }: { workspaceId: string; onClose: () => void; onTerminal: () => void }) {
    const C = usePal();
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
                    <div className="mt-3 flex flex-wrap items-center gap-x-3 gap-y-1.5 text-[12.5px]" style={{ color: C.soft }}>
                        <StageChip stage={w.stage} small />
                        <MachineName id={w.machine} />
                        <span>
                            <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span>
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
    const C = usePal();
    const phone = usePhone();
    return (
        <AnimatePresence>
            {phone.lastArchived && (
                <motion.div
                    key={phone.lastArchived.id}
                    className="absolute inset-x-4 z-[95] flex h-[50px] items-center gap-3 rounded-[16px] pl-4 pr-2 text-white"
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
                    <button onClick={phone.undoArchive} className="h-[36px] rounded-[10px] px-3 text-[15px] font-semibold" style={{ color: C.undo }} data-shot="undo">
                        Undo
                    </button>
                </motion.div>
            )}
        </AnimatePresence>
    );
}

// The chat -----------------------------------------------------------------------------------------------------------

function ChatView({ chatId, onMenu, onSheet, onNewChat }: { chatId: string; onMenu: () => void; onSheet: (s: Sheet) => void; onNewChat: () => void }) {
    const C = usePal();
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
    const ship = w.stage !== "building";
    return (
        <div className="relative flex h-full flex-col">
            <header className="relative z-10 flex items-end px-2 pb-1.5" style={{ paddingTop: SAFE_TOP - 4, background: C.bg }}>
                <span className="pointer-events-none absolute inset-x-0 top-full h-5" style={{ background: `linear-gradient(${C.bg}, transparent)` }} />
                <IconButton onClick={onMenu} label="Open the drawer" shot="menu">
                    <Menu size={22} strokeWidth={1.9} />
                </IconButton>
                <button onClick={() => onSheet("chats")} className="flex min-w-0 flex-1 flex-col items-center px-1" data-shot="title">
                    <span className="flex max-w-full items-center gap-1.5">
                        <span className="truncate text-[16px] font-semibold">{w.name}</span>
                        {w.stage !== "building" && <StageChip stage={w.stage} small />}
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
                    ) : ship ? (
                        <ShipBar key="ship" workspace={w} onMerge={() => onSheet("merge")} />
                    ) : null}
                </AnimatePresence>
                <Composer chatId={chatId} model={chat.model} effort={chat.effort} working={chat.state === "working"} onPlus={() => onSheet("plus")} onModel={() => onSheet("model")} />
            </div>
        </div>
    );
}

/**
 * The one next step of a workspace on its way to main, above the keyboard: Create PR when the work is ready, the
 * checks while it is in review, Merge when it is ready. A tap on the bar shows the checks and the review.
 */
function ShipBar({ workspace: w, onMerge }: { workspace: Workspace; onMerge: () => void }) {
    const C = usePal();
    const phone = usePhone();
    const [open, setOpen] = useState(false);
    const files = 3;
    const view =
        w.stage === "ready-for-pr"
            ? { icon: <GitPullRequest size={17} color={C.accent} />, tint: C.accentSoft, title: "Ready for a pull request", sub: `${files} files · +${count(w.added)} −${count(w.removed)}`, button: { label: "Create PR", bg: C.accent, fg: "#fff", run: () => phone.createPR(w.id), shot: "create-pr" } }
            : w.stage === "in-review"
              ? { icon: <LoaderCircle size={17} color={C.dot.working} className="animate-spin" />, tint: C.wash, title: `PR #${w.pr} · Checks running`, sub: w.review ?? "Build, tests and a second agent's review", button: { label: open ? "Hide" : "Details", bg: C.wash, fg: C.ink, run: () => setOpen((v) => !v), shot: "pr-details" } }
              : w.stage === "ready-to-merge"
                ? { icon: <GitMerge size={17} color={C.add} />, tint: C.addSoft, title: `PR #${w.pr} · Ready to merge`, sub: w.review ?? "3 checks passed · no review notes", button: { label: "Merge", bg: C.add, fg: "#fff", run: onMerge, shot: "merge" } }
                : { icon: <Check size={17} color="#8B6CF0" strokeWidth={2.4} />, tint: "rgba(139,92,246,0.14)", title: "Merged into main", sub: `PR #${w.pr} · the branch is deleted`, button: { label: "Archive", bg: C.wash, fg: C.ink, run: () => phone.archive(w.id), shot: "archive-merged" } };
    const checks = [
        { name: "Build", done: w.checks !== undefined },
        { name: "Tests · 42", done: w.checks === "passing" },
        { name: "Second agent review", done: w.checks === "passing", note: w.review },
    ];
    return (
        <motion.div
            layout
            className="mb-2 overflow-hidden rounded-[20px]"
            style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, 0 8px 26px ${C.shadow}` }}
            initial={{ y: 24, opacity: 0 }}
            animate={{ y: 0, opacity: 1 }}
            exit={{ y: 16, opacity: 0 }}
            transition={spring}
            data-nopan
            data-shot="ship"
        >
            <div className="flex items-center gap-2.5 p-2.5 pl-3">
                <button onClick={() => setOpen((v) => !v)} className="flex min-w-0 flex-1 items-center gap-2.5 text-left">
                    <span className="flex h-[34px] w-[34px] shrink-0 items-center justify-center rounded-[11px]" style={{ background: view.tint }}>
                        {view.icon}
                    </span>
                    <AnimatePresence mode="wait" initial={false}>
                        <motion.span key={w.stage} className="min-w-0 flex-1" initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -6 }} transition={{ duration: 0.18 }}>
                            <span className="block truncate text-[14.5px] font-semibold">{view.title}</span>
                            <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                                {view.sub}
                            </span>
                        </motion.span>
                    </AnimatePresence>
                </button>
                <motion.button whileTap={{ scale: 0.95 }} onClick={view.button.run} className="h-[36px] shrink-0 rounded-[12px] px-3.5 text-[14.5px] font-semibold" style={{ background: view.button.bg, color: view.button.fg }} data-shot={view.button.shot}>
                    {view.button.label}
                </motion.button>
            </div>
            <AnimatePresence initial={false}>
                {open && w.pr && (
                    <motion.div initial={{ height: 0 }} animate={{ height: "auto" }} exit={{ height: 0 }} className="overflow-hidden">
                        <div className="border-t px-3.5 pb-3 pt-2" style={{ borderColor: C.line }}>
                            {checks.map((c) => (
                                <div key={c.name} className="flex items-center gap-2.5 py-1.5 text-[13.5px]">
                                    {c.done ? <CircleCheck size={16} color={C.add} /> : <LoaderCircle size={16} color={C.dot.working} className="animate-spin" />}
                                    <span className="flex-1" style={{ color: C.body }}>
                                        {c.name}
                                    </span>
                                    <span className="text-[12px]" style={{ color: C.faint }}>
                                        {c.done ? "passed" : "running"}
                                    </span>
                                </div>
                            ))}
                            <div className="mt-1 flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft, fontFamily: mono }}>
                                <GitBranch size={12} />
                                <span className="truncate">{w.branch} → main</span>
                            </div>
                        </div>
                    </motion.div>
                )}
            </AnimatePresence>
        </motion.div>
    );
}

function MergeSheet({ workspace: w, onClose, onMerge }: { workspace: Workspace; onClose: () => void; onMerge: () => void }) {
    const C = usePal();
    const [how, setHow] = useState("Squash");
    const [drop, setDrop] = useState(true);
    return (
        <div className="flex flex-col px-4" style={{ paddingBottom: SAFE_BOTTOM }}>
            <SheetHead title={`Merge PR #${w.pr}`} onClose={onClose} />
            <div className="mt-1 rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                <div className="flex items-center gap-3">
                    <ProjectBadge project={w.project} size={36} />
                    <div className="min-w-0 flex-1">
                        <div className="truncate text-[16.5px] font-semibold">{w.name}</div>
                        <div className="flex items-center gap-1.5 truncate text-[12.5px]" style={{ color: C.soft, fontFamily: mono }}>
                            <GitBranch size={12} />
                            {w.branch} → main
                        </div>
                    </div>
                </div>
                <div className="mt-3.5 grid grid-cols-3 gap-2 text-center">
                    {[
                        { k: "Lines", v: <><span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span></> },
                        { k: "Checks", v: <span style={{ color: C.add }}>3 / 3</span> },
                        { k: "Review", v: <span style={{ color: C.add }}>OK</span> },
                    ].map((s) => (
                        <div key={s.k} className="rounded-[12px] py-2" style={{ background: C.sunk }}>
                            <div className="text-[15px] font-semibold tabular-nums" style={{ fontFamily: mono }}>
                                {s.v}
                            </div>
                            <div className="text-[11.5px]" style={{ color: C.soft }}>
                                {s.k}
                            </div>
                        </div>
                    ))}
                </div>
                <div className="mt-3 flex items-start gap-2 text-[13px] leading-[1.45]" style={{ color: C.body }}>
                    <Bot size={15} className="mt-[2px] shrink-0" color={C.soft} />
                    {w.review ?? "Second agent: nothing it would reject."}
                </div>
            </div>
            <div className="mb-2 mt-4 px-1 text-[13px] font-medium" style={{ color: C.soft }}>
                How
            </div>
            <Segmented options={["Squash", "Merge commit", "Rebase"]} value={how} onChange={setHow} id="merge-how" />
            <button onClick={() => setDrop((v) => !v)} className="mt-3 flex h-[48px] items-center justify-between rounded-[14px] px-4 text-[15px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                Delete the branch after
                <Toggle on={drop} />
            </button>
            <motion.button whileTap={{ scale: 0.98 }} onClick={onMerge} className="mt-4 flex h-[52px] items-center justify-center gap-2 rounded-[16px] text-[16.5px] font-semibold text-white" style={{ background: C.add }} data-shot="merge-confirm">
                <GitMerge size={19} />
                {how === "Squash" ? "Squash and merge into main" : how === "Rebase" ? "Rebase onto main" : "Merge into main"}
            </motion.button>
        </div>
    );
}

/** After a merge: a short moment of joy, then the one question that follows, whether to archive the workspace. */
function MergedCard({ workspaceId, onKeep, onArchive }: { workspaceId: string; onKeep: () => void; onArchive: () => void }) {
    const C = usePal();
    const phone = usePhone();
    const w = phone.workspace(workspaceId);
    if (!w) return null;
    const bits = Array.from({ length: 18 }, (_, i) => ({ a: Math.PI + (i / 17) * Math.PI, d: 58 + ((i * 29) % 40), c: ["#2F8F55", "#C96442", "#D49A1A", "#3A78DC", "#8B6CF0"][i % 5] }));
    return (
        <motion.div className="absolute inset-0 z-[85] flex items-center justify-center px-7" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
            <div className="absolute inset-0" style={{ background: C.glass, backdropFilter: "blur(16px)", WebkitBackdropFilter: "blur(16px)" }} onClick={onKeep} />
            <motion.div className="relative w-full rounded-[26px] px-5 pb-5 pt-7 text-center" style={{ background: C.card, boxShadow: `0 24px 60px ${C.shadow}` }} initial={{ scale: 0.9, y: 20 }} animate={{ scale: 1, y: 0 }} exit={{ scale: 0.95, opacity: 0 }} transition={spring} data-shot="merged-card">
                <div className="relative mx-auto h-[64px] w-[64px]">
                    {bits.map((b, i) => (
                        <motion.span key={i} className="absolute left-1/2 top-1/2 h-[7px] w-[7px] rounded-[2px]" style={{ background: b.c }} initial={{ x: -3, y: -3, opacity: 1, scale: 0.4 }} animate={{ x: Math.cos(b.a) * b.d - 3, y: Math.sin(b.a) * b.d - 3, opacity: 0, scale: 1, rotate: 200 }} transition={{ duration: 1.1, ease: "easeOut", delay: 0.12 }} />
                    ))}
                    <motion.span className="absolute inset-0 flex items-center justify-center rounded-full" style={{ background: C.addSoft }} initial={{ scale: 0.4 }} animate={{ scale: 1 }} transition={{ type: "spring", stiffness: 300, damping: 14 }}>
                        <GitMerge size={30} color={C.add} />
                    </motion.span>
                </div>
                <div className="mt-4 text-[24px]" style={{ fontFamily: serif }}>
                    Merged into main
                </div>
                <div className="mt-1 text-[13.5px]" style={{ color: C.soft }}>
                    PR #{w.pr} · <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span> · branch deleted
                </div>
                <div className="mt-5 rounded-[16px] p-3.5 text-left" style={{ background: C.sunk }}>
                    <div className="text-[15px] font-semibold">Archive {w.name}?</div>
                    <div className="mt-0.5 text-[13px] leading-[1.45]" style={{ color: C.soft }}>
                        It leaves the list. You can restore it from Archived at any time.
                    </div>
                </div>
                <div className="mt-3 flex gap-2">
                    <button onClick={onKeep} className="h-[46px] flex-1 rounded-[14px] text-[15.5px] font-medium" style={{ background: C.wash, color: C.ink }} data-shot="merged-keep">
                        Keep
                    </button>
                    <button onClick={onArchive} className="flex h-[46px] flex-[1.4] items-center justify-center gap-2 rounded-[14px] text-[15.5px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot="merged-archive">
                        <Archive size={17} />
                        Archive
                    </button>
                </div>
            </motion.div>
        </motion.div>
    );
}

function NewChatHello({ workspace: w }: { workspace: Workspace }) {
    const C = usePal();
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
                    <button key={idea} onClick={() => found && phone.send(found.chat.id, idea)} className="rounded-[14px] px-4 py-3 text-left text-[15px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.body }}>
                        {idea}
                    </button>
                ))}
            </div>
        </div>
    );
}

function BlockView({ block: b, onChanges }: { block: Block; onChanges: () => void }) {
    const C = usePal();
    const prose = "text-[16.5px] leading-[1.6]";
    const richCode = "rounded-[6px] px-[5px] py-[1px] text-[14px]";
    const fileStyle = `.d4-file{color:${C.accent};font-family:${mono};font-size:14px;text-decoration-color:${C.fileLine}}.d4-code{background:${C.code}}.d4-bold{color:${C.ink}}`;
    switch (b.kind) {
        case "user":
            return (
                <div className="flex justify-end pl-12">
                    <div className="whitespace-pre-wrap rounded-[20px] rounded-br-[6px] px-4 py-2.5 text-[16px] leading-[1.5]" style={{ background: C.bubble, color: C.ink }}>
                        {b.text}
                    </div>
                </div>
            );
        case "agent":
            return (
                <div className={prose} style={{ color: C.body }}>
                    <style>{fileStyle}</style>
                    <Rich text={b.text} code={`${richCode} d4-code`} bold="font-semibold d4-bold" file="d4-file underline decoration-[1.5px] underline-offset-[3px]" />
                </div>
            );
        case "list":
            return (
                <ul className={`${prose} flex flex-col gap-2`} style={{ color: C.body }}>
                    <style>{fileStyle}</style>
                    {b.items.map((item) => (
                        <li key={item} className="flex gap-3">
                            <span className="mt-[11px] h-[5px] w-[5px] shrink-0 rounded-full" style={{ background: C.faint }} />
                            <span>
                                <Rich text={item} code={`${richCode} d4-code`} bold="font-semibold d4-bold" file="d4-file underline decoration-[1.5px] underline-offset-[3px]" />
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
                <div className="flex items-center gap-2 text-[13.5px]" style={{ color: C.dot["needs-you"] }}>
                    <span className="relative flex h-2 w-2">
                        <span className="absolute inset-0 animate-ping rounded-full" style={{ background: C.dot["needs-you"], opacity: 0.5 }} />
                        <span className="relative h-2 w-2 rounded-full" style={{ background: C.dot["needs-you"] }} />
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
    return null;
}

/** Claude's mark while it works: a small star that turns. */
function Spark() {
    const C = usePal();
    return (
        <motion.svg width="18" height="18" viewBox="0 0 24 24" animate={{ rotate: 360 }} transition={{ repeat: Infinity, duration: 3.2, ease: "linear" }}>
            {[0, 45, 90, 135].map((r) => (
                <rect key={r} x="11" y="2" width="2" height="20" rx="1" fill={C.accent} transform={`rotate(${r} 12 12)`} />
            ))}
        </motion.svg>
    );
}

function Shimmer({ text }: { text: string }) {
    const C = usePal();
    return (
        <span
            className="bg-clip-text text-transparent"
            style={{
                backgroundImage: `linear-gradient(90deg, ${C.soft} 0%, ${C.soft} 40%, ${C.ink} 50%, ${C.soft} 60%, ${C.soft} 100%)`,
                backgroundSize: "250% 100%",
                animation: "d4-shimmer 1.8s linear infinite",
                WebkitBackgroundClip: "text",
            }}
        >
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
    const C = usePal();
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
    const C = usePal();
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
    const C = usePal();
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
    const C = usePal();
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
    const C = usePal();
    const phone = usePhone();
    return (
        <motion.div
            className="mb-2 overflow-hidden rounded-[22px] p-3.5"
            style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, 0 10px 30px ${C.shadow}` }}
            initial={{ y: 30, opacity: 0, scale: 0.98 }}
            animate={{ y: 0, opacity: 1, scale: 1 }}
            exit={{ y: 20, opacity: 0 }}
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
    const C = usePal();
    const phone = usePhone();
    const [text, setText] = useState("");
    const [attached, setAttached] = useState<string[]>([]);
    const ref = useRef<HTMLTextAreaElement>(null);

    useEffect(() => {
        const onAttach = (e: Event) => {
            const what = (e as CustomEvent<string>).detail;
            setAttached((list) => [...list, what === "photo" ? "IMG_2041.jpg" : what === "camera" ? "Photo.jpg" : "standings.csv"]);
        };
        window.addEventListener("d4-attach", onAttach);
        return () => window.removeEventListener("d4-attach", onAttach);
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
                className="d4-ph block w-full resize-none bg-transparent px-1.5 text-[17px] leading-[1.4] outline-none"
                style={{ color: C.ink }}
                data-shot="input"
            />
            <div className="mt-2.5 flex items-center gap-2">
                <button onClick={onPlus} className="flex h-[34px] w-[34px] items-center justify-center rounded-full" style={{ boxShadow: `0 0 0 1px ${C.lineStrong}`, color: C.ink }} aria-label="Add" data-shot="plus">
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
                        <Square size={12} fill={C.onInk} color={C.onInk} />
                    </motion.button>
                ) : (
                    <motion.button onClick={send} animate={{ background: canSend ? C.accent : C.chartLow }} className="flex h-[34px] w-[34px] items-center justify-center rounded-full" aria-label="Send" data-shot="send">
                        <ArrowUp size={19} strokeWidth={2.4} color={canSend ? "#fff" : C.faint} />
                    </motion.button>
                )}
            </div>
        </div>
    );
}

function EmptyChat({ onMenu, onHome }: { onMenu: () => void; onHome: () => void }) {
    const C = usePal();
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
                <button onClick={onHome} className="mt-5 h-[46px] rounded-[14px] px-5 text-[16px] font-semibold" style={{ background: C.ink, color: C.onInk }}>
                    Go to Home
                </button>
            </div>
        </div>
    );
}

// Pages --------------------------------------------------------------------------------------------------------------

/** The top of a page: ☰ or a way back, a title that shows once the big title scrolls away, and one action. */
function PageHead({ onMenu, back, title, titleOpacity, action }: { onMenu?: () => void; back?: { label: string; run: () => void }; title: string; titleOpacity?: ReturnType<typeof useTransform<number, number>>; action?: React.ReactNode }) {
    const C = usePal();
    return (
        <header className="relative z-10 flex h-[48px] shrink-0 items-center px-2" style={{ marginTop: SAFE_TOP - 4, background: C.bg }}>
            {back ? (
                <button onClick={back.run} className="flex h-[44px] items-center gap-0.5 pr-2 text-[16px]" style={{ color: C.ink }} data-shot="back">
                    <ChevronLeft size={24} strokeWidth={2} />
                    {back.label}
                </button>
            ) : (
                <IconButton onClick={onMenu ?? (() => undefined)} label="Open the drawer" shot="menu">
                    <Menu size={22} strokeWidth={1.9} />
                </IconButton>
            )}
            <motion.span className="pointer-events-none absolute inset-x-0 text-center text-[16px] font-semibold" style={{ opacity: titleOpacity ?? 1 }}>
                {title}
            </motion.span>
            <span className="flex-1" />
            {action ?? <span className="w-[44px]" />}
            <span className="pointer-events-none absolute inset-x-0 top-full h-5" style={{ background: `linear-gradient(${C.bg}, transparent)` }} />
        </header>
    );
}

function Dashboard({ onMenu, onChat, onMachines }: { onMenu: () => void; onChat: (id: string) => void; onMachines: () => void }) {
    const C = usePal();
    const phone = usePhone();
    const working = phone.active.filter((w) => w.state === "working");
    const max = Math.max(...activity);
    const scroller = useRef<HTMLDivElement>(null);
    const { scrollY } = useScroll({ container: scroller });
    const titleOpacity = useTransform(scrollY, [50, 90], [0, 1]);
    return (
        <div className="flex h-full flex-col">
            <PageHead onMenu={onMenu} title="Home" titleOpacity={titleOpacity} />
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

                {phone.needsYou.length > 0 && (
                    <>
                        <DashTitle>Needs you</DashTitle>
                        <div className="flex flex-col gap-2">
                            {phone.needsYou.map((w) => (
                                <NeedCard key={w.id} workspace={w} onChat={onChat} />
                            ))}
                        </div>
                    </>
                )}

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
                            <motion.div key={i} className="flex-1 rounded-[3px]" initial={{ height: 0 }} animate={{ height: `${Math.max(4, (v / max) * 100)}%` }} transition={{ delay: i * 0.015, ...spring }} style={{ background: i === activity.length - 1 ? C.accent : i > 16 ? C.chartMid : C.chartLow }} />
                        ))}
                    </div>
                    <div className="mt-2 flex justify-between text-[11.5px]" style={{ color: C.faint }}>
                        <span>Yesterday 4 PM</span>
                        <span>Midnight</span>
                        <span>Now</span>
                    </div>
                </Card>

                <DashTitle>Machines</DashTitle>
                <button onClick={onMachines} className="block w-full text-left" data-shot="dash-machines">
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
                </button>

                <DashTitle>Recent</DashTitle>
                <div className="flex flex-col">
                    {feed.map((e) => {
                        const w = phone.workspace(e.workspace);
                        const color = e.kind === "needs" ? C.dot["needs-you"] : e.kind === "failed" ? C.dot.failed : e.kind === "started" ? C.dot.working : e.kind === "merged" ? "#8B6CF0" : C.add;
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
    const C = usePal();
    return (
        <div className="rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
            {children}
        </div>
    );
}
function Stat({ label, value, note }: { label: string; value: React.ReactNode; note: string }) {
    const C = usePal();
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
    const C = usePal();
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
    const C = usePal();
    return (
        <span className="flex items-center gap-1.5 text-[10.5px]" style={{ color: C.faint }}>
            <span className="w-[24px]">{label}</span>
            <span className="h-[4px] flex-1 overflow-hidden rounded-full" style={{ background: C.sunk }}>
                <span className="block h-full rounded-full" style={{ width: `${value}%`, background: C.soft }} />
            </span>
        </span>
    );
}

function NeedsPage({ onMenu, onChat }: { onMenu: () => void; onChat: (id: string) => void }) {
    const C = usePal();
    const phone = usePhone();
    const scroller = useRef<HTMLDivElement>(null);
    const { scrollY } = useScroll({ container: scroller });
    const titleOpacity = useTransform(scrollY, [40, 80], [0, 1]);
    return (
        <div className="flex h-full flex-col">
            <PageHead onMenu={onMenu} title="Needs you" titleOpacity={titleOpacity} />
            <div ref={scroller} className="flex-1 overflow-y-auto px-5 pb-12" style={{ scrollbarWidth: "none" }}>
                <h1 className="text-[32px] leading-[1.15]" style={{ fontFamily: serif }}>
                    Needs you
                </h1>
                <p className="mt-1.5 text-[15px] leading-[1.5]" style={{ color: C.body }}>
                    {phone.needsYou.length ? "Answer here, or open the chat to read more first." : "Every agent has what it needs."}
                </p>
                <div className="mt-5 flex flex-col gap-2.5">
                    <AnimatePresence>
                        {phone.needsYou.map((w) => (
                            <NeedCard key={w.id} workspace={w} onChat={onChat} />
                        ))}
                    </AnimatePresence>
                </div>
                {phone.needsYou.length === 0 && <AllClear />}
            </div>
        </div>
    );
}

/** Minutes from "now", "4m", "2h" or "1d", to sort ideas and posts together. */
const minutesOf = (age: string) => (age === "now" ? 0 : parseInt(age, 10) * (age.endsWith("d") ? 1440 : age.endsWith("h") ? 60 : 1));
const dayOf = (age: string) => (minutesOf(age) < 16 * 60 ? "Today" : minutesOf(age) < 40 * 60 ? "Yesterday" : "Earlier");

function IdeasPage({
    tab,
    onTab,
    onMenu,
    onOpen,
    onTalk,
    onVoice,
    onBuild,
    onChat,
}: {
    tab: "ideas" | "talks" | "asks";
    onTab: (t: "ideas" | "talks" | "asks") => void;
    onMenu: () => void;
    onOpen: (p: Page) => void;
    onTalk: () => void;
    onVoice: () => void;
    onBuild: (b: { from: "idea" | "x"; id: string }) => void;
    onChat: (id: string) => void;
}) {
    const C = usePal();
    const phone = usePhone();
    const [filter, setFilter] = useState<"All" | "Ideas" | "X">("All");
    const [text, setText] = useState("");
    const scroller = useRef<HTMLDivElement>(null);
    const { scrollY } = useScroll({ container: scroller });
    const titleOpacity = useTransform(scrollY, [40, 80], [0, 1]);
    const items = [
        ...(filter !== "X" ? phone.ideas.map((i) => ({ kind: "idea" as const, idea: i, at: minutesOf(i.age), day: i.day as string })) : []),
        ...(filter !== "Ideas" ? xPosts.map((p) => ({ kind: "post" as const, post: p, at: minutesOf(p.age), day: dayOf(p.age) })) : []),
    ].sort((a, b) => a.at - b.at);
    const days = ["Today", "Yesterday", "Earlier"];
    const notSent = phone.ideas.filter((i) => i.pending).length;

    return (
        <div className="flex h-full flex-col">
            <PageHead onMenu={onMenu} title="Ideas" titleOpacity={titleOpacity} />
            <div ref={scroller} className="flex-1 overflow-y-auto px-5 pb-12" style={{ scrollbarWidth: "none" }}>
                <h1 className="text-[32px] leading-[1.15]" style={{ fontFamily: serif }}>
                    Ideas
                </h1>
                <div className="mt-0.5 text-[13.5px]" style={{ color: C.soft }}>
                    {phone.ideas.length} ideas · {xPosts.length} posts{notSent ? ` · ${notSent} not sent yet` : ""}
                </div>
                <div className="mt-4">
                    <TalkButton onClick={onTalk} />
                </div>
                <button onClick={onVoice} className="mt-2 flex items-center gap-1.5 px-1 text-[12.5px]" style={{ color: C.soft }} data-shot="voice-line">
                    <Volume2 size={13} />
                    Voice: Emma · music lower it more
                    <ChevronRight size={13} />
                </button>
                <div className="mt-4">
                    <Segmented options={["Ideas", "Talks", "Asks"]} value={tab === "ideas" ? "Ideas" : tab === "talks" ? "Talks" : "Asks"} onChange={(v) => onTab(v.toLowerCase() as "ideas" | "talks" | "asks")} id="ideas-tab" />
                </div>

                <AnimatePresence mode="wait" initial={false}>
                    <motion.div key={tab} initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} transition={{ duration: 0.16 }}>
                        {tab === "ideas" && (
                            <>
                                <IdeaInput
                                    value={text}
                                    onChange={setText}
                                    onAdd={() => {
                                        if (!text.trim()) return;
                                        phone.addIdea({ title: text.trim(), body: "" });
                                        setText("");
                                    }}
                                />
                                <div className="mt-3 flex gap-1.5">
                                    {(["All", "Ideas", "X"] as const).map((f) => (
                                        <button key={f} onClick={() => setFilter(f)} className="h-[32px] rounded-full px-3.5 text-[13.5px] font-medium" style={{ background: filter === f ? C.ink : C.wash, color: filter === f ? C.onInk : C.body }} data-shot={`filter-${f}`}>
                                            {f === "X" ? "𝕏 Posts" : f}
                                        </button>
                                    ))}
                                </div>
                                {days.map((d) => {
                                    const list = items.filter((i) => i.day === d);
                                    if (!list.length) return null;
                                    return (
                                        <div key={d}>
                                            <div className="mb-1 mt-5 flex justify-between px-1 text-[13px] font-medium" style={{ color: C.soft }}>
                                                {d}
                                                <span style={{ color: C.faint }}>{list.length}</span>
                                            </div>
                                            <div className="overflow-hidden rounded-[18px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                                                {list.map((item, i) =>
                                                    item.kind === "idea" ? (
                                                        <IdeaRow key={item.idea.id} idea={item.idea} first={i === 0} onOpen={() => onOpen({ kind: "idea", id: item.idea.id })} />
                                                    ) : (
                                                        <PostRow key={item.post.id} post={item.post} first={i === 0} onOpen={() => onOpen({ kind: "post", id: item.post.id })} />
                                                    ),
                                                )}
                                            </div>
                                        </div>
                                    );
                                })}
                            </>
                        )}
                        {tab === "talks" && (
                            <div className="mt-4 overflow-hidden rounded-[18px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                                {talks.map((t, i) => (
                                    <button key={t.id} onClick={() => onOpen({ kind: "talk", id: t.id })} className="flex w-full items-start gap-3 px-4 py-3.5 text-left" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }} data-shot={`talk-${t.id}`}>
                                        <span className="mt-[2px] flex h-[34px] w-[34px] shrink-0 items-center justify-center rounded-full" style={{ background: C.talk }}>
                                            <AudioLines size={16} color={C.accent} />
                                        </span>
                                        <span className="min-w-0 flex-1">
                                            <span className="block truncate text-[15.5px] font-medium">{t.title}</span>
                                            <span className="block text-[12.5px]" style={{ color: C.soft }}>
                                                {t.when.split(" at ")[0]} · {t.length} · {t.ideas} idea
                                            </span>
                                            <span className="mt-1 line-clamp-2 text-[13.5px] leading-[1.45]" style={{ color: C.body }}>
                                                {t.summary}
                                            </span>
                                        </span>
                                    </button>
                                ))}
                            </div>
                        )}
                        {tab === "asks" && (
                            <div className="mt-4 overflow-hidden rounded-[18px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                                {phone.asks.map((a, i) => (
                                    <AskRow key={a.id} ask={a} first={i === 0} onBuild={onBuild} onChat={onChat} />
                                ))}
                            </div>
                        )}
                    </motion.div>
                </AnimatePresence>
            </div>
        </div>
    );
}

function IdeaRow({ idea: i, first, onOpen }: { idea: Idea; first: boolean; onOpen: () => void }) {
    const C = usePal();
    return (
        <motion.button layout="position" initial={{ opacity: 0 }} animate={{ opacity: 1 }} onClick={onOpen} className="flex w-full items-start gap-3 px-4 py-3 text-left" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }} data-shot={`idea-${i.id}`}>
            <span className="mt-[2px] flex h-[32px] w-[32px] shrink-0 items-center justify-center rounded-full" style={{ background: C.talk }}>
                {i.source === "voice" ? <AudioLines size={15} color={C.accent} /> : <Lightbulb size={15} color={C.accent} />}
            </span>
            <span className="min-w-0 flex-1">
                <span className="flex items-baseline gap-2">
                    <span className="truncate text-[15.5px] font-medium">{i.title}</span>
                    <span className="ml-auto shrink-0 text-[12px]" style={{ color: C.faint }}>
                        {i.age}
                    </span>
                </span>
                <span className="flex items-center gap-2 text-[13px]" style={{ color: C.soft }}>
                    <span className="truncate">{i.summary || i.body.split("\n")[0] || "No text yet"}</span>
                    {i.pending && (
                        <span className="shrink-0 font-medium" style={{ color: C.accent }}>
                            Not sent yet
                        </span>
                    )}
                </span>
            </span>
        </motion.button>
    );
}

function XAvatar({ post, size }: { post: XPost; size: number }) {
    const C = usePal();
    return (
        <span className="relative shrink-0" style={{ width: size, height: size }}>
            <span className="flex h-full w-full items-center justify-center rounded-full font-semibold text-white" style={{ background: post.avatar, fontSize: size * 0.4 }}>
                {post.name.split(" ").map((p) => p[0]).join("")}
            </span>
            <span className="absolute -bottom-[2px] -right-[3px] flex h-[16px] w-[16px] items-center justify-center rounded-full text-[9px] font-bold" style={{ background: "#000", color: "#fff", boxShadow: `0 0 0 2px ${C.card}` }}>
                𝕏
            </span>
        </span>
    );
}

function PostRow({ post: p, first, onOpen }: { post: XPost; first: boolean; onOpen: () => void }) {
    const C = usePal();
    return (
        <button onClick={onOpen} className="flex w-full items-start gap-3 px-4 py-3 text-left" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }} data-shot={`post-${p.id}`}>
            <XAvatar post={p} size={32} />
            <span className="min-w-0 flex-1">
                <span className="flex items-center gap-1 text-[14px]">
                    <span className="shrink-0 font-semibold">{p.name}</span>
                    {p.verified && <BadgeCheck size={14} color="#1D9BF0" className="shrink-0" />}
                    <span className="min-w-0 truncate" style={{ color: C.faint }}>
                        @{p.handle} · {p.age}
                    </span>
                </span>
                <span className="mt-0.5 line-clamp-2 text-[14px] leading-[1.4]" style={{ color: C.body }}>
                    {p.text}
                </span>
                {p.folder && (
                    <span className="mt-1 flex items-center gap-1 text-[12px]" style={{ color: C.faint }}>
                        <Folder size={12} />
                        {p.folder}
                    </span>
                )}
            </span>
            {p.media === "video" && (
                <span className="relative mt-1 flex h-[44px] w-[58px] shrink-0 items-center justify-center overflow-hidden rounded-[8px]" style={{ background: "linear-gradient(135deg,#2b2a33,#4a3b5c)" }}>
                    <Play size={14} fill="#fff" color="#fff" />
                </span>
            )}
        </button>
    );
}

function AskRow({ ask: a, first, onBuild, onChat }: { ask: Ask; first: boolean; onBuild: (b: { from: "idea" | "x"; id: string }) => void; onChat: (id: string) => void }) {
    const C = usePal();
    const phone = usePhone();
    const made = a.workspace ? phone.workspaces.find((w) => w.branch.endsWith(a.workspace ?? "")) : undefined;
    return (
        <div className="flex items-start gap-3 px-4 py-3.5" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }} data-shot={`ask-${a.id}`}>
            <span className="mt-[2px] flex h-[32px] w-[32px] shrink-0 items-center justify-center rounded-full text-[13px] font-bold" style={{ background: a.from === "x" ? "#000" : C.talk, color: "#fff" }}>
                {a.from === "x" ? "𝕏" : <Lightbulb size={15} color={C.accent} />}
            </span>
            <div className="min-w-0 flex-1">
                <div className="flex items-baseline gap-2">
                    <span className="line-clamp-2 text-[14.5px] font-medium leading-[1.35]">{a.title}</span>
                    <span className="ml-auto shrink-0 text-[12px]" style={{ color: C.faint }}>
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
                    {a.state === "starting" ? (
                        <span className="flex items-center gap-1.5" style={{ color: C.dot.working }}>
                            <LoaderCircle size={13} className="animate-spin" />
                            Starting…
                        </span>
                    ) : a.state === "failed" ? (
                        <span className="flex flex-col gap-1.5" style={{ color: C.dot.failed }}>
                            <span className="flex items-center gap-1.5">
                                <CircleAlert size={13} />
                                {a.problem}
                            </span>
                            <button onClick={() => onBuild({ from: "x", id: "x-jonas" })} className="flex h-[30px] w-fit items-center gap-1.5 rounded-full px-3 text-[12.5px]" style={{ background: C.wash, color: C.ink }}>
                                <RotateCw size={12} />
                                Try again
                            </button>
                        </span>
                    ) : (
                        <button onClick={() => made && onChat(made.chats[0].id)} className="flex items-center gap-1" style={{ color: C.add }}>
                            <span className="h-[6px] w-[6px] rounded-full" style={{ background: C.add }} />
                            In {a.workspace}
                            <ChevronRight size={13} />
                        </button>
                    )}
                </div>
            </div>
        </div>
    );
}

function IdeaPage({ id, onBack, onBuild, onTalk }: { id: string; onBack: () => void; onBuild: () => void; onTalk: (talkId: string) => void }) {
    const C = usePal();
    const phone = usePhone();
    const idea = phone.ideas.find((i) => i.id === id);
    const [shared, setShared] = useState(false);
    if (!idea) return <PageGone onBack={onBack} what="This idea was deleted" />;
    const talk = talks.find((t) => t.id === idea.talk);
    const lines = idea.body.split("\n").filter(Boolean);
    return (
        <div className="flex h-full flex-col">
            <PageHead
                back={{ label: "Ideas", run: onBack }}
                title=""
                action={
                    <button
                        onClick={() => {
                            setShared(true);
                            setTimeout(() => setShared(false), 1600);
                        }}
                        className="flex h-[44px] w-[44px] items-center justify-center"
                        style={{ color: C.ink }}
                        aria-label="Share"
                        data-shot="share"
                    >
                        {shared ? <Check size={20} color={C.add} /> : <Share size={20} strokeWidth={1.9} />}
                    </button>
                }
            />
            <div className="flex-1 overflow-y-auto px-5 pb-6" style={{ scrollbarWidth: "none" }}>
                <h1 className="text-[28px] leading-[1.2]" style={{ fontFamily: serif }}>
                    {idea.title}
                </h1>
                <div className="mt-1.5 flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
                    {idea.source === "voice" ? <AudioLines size={13} /> : <Pencil size={12} />}
                    {idea.source === "voice" ? "Voice" : "Typed"} · {idea.age === "now" ? "just now" : `${idea.age} ago`}
                    {idea.pending && <span style={{ color: C.accent }}>· Not sent yet</span>}
                </div>
                {talk && (
                    <button onClick={() => onTalk(talk.id)} className="mt-1 flex items-center gap-1 text-[12.5px]" style={{ color: C.accent }} data-shot="idea-talk">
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
                    <div className="mt-5 rounded-[16px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                        <div className="text-[12.5px] font-medium" style={{ color: C.soft }}>
                            Summary
                        </div>
                        <div className="mt-1 text-[15.5px] leading-[1.5]" style={{ color: C.body }}>
                            {idea.summary}
                        </div>
                    </div>
                )}
                {idea.photos && (
                    <div className="mt-4 flex gap-2">
                        {Array.from({ length: idea.photos }, (_, i) => (
                            <span key={i} className="relative h-[86px] flex-1 overflow-hidden rounded-[12px]" style={{ background: [C.sunk, C.card, C.sunk][i], boxShadow: `0 0 0 1px ${C.line}` }}>
                                {/* Small drawings of the league table the photos show. */}
                                <span className="absolute inset-x-2 bottom-2 flex h-[54px] items-end gap-[3px]">
                                    {[0.4, 0.7, 0.55, 0.9, 0.65].map((h, j) => (
                                        <span key={j} className="flex-1 rounded-[2px]" style={{ height: `${h * 100}%`, background: i === 1 ? C.add : j === 3 ? C.accent : C.chartLow }} />
                                    ))}
                                </span>
                            </span>
                        ))}
                    </div>
                )}
                {idea.link && (
                    <div className="mt-3 flex items-center gap-3 rounded-[14px] px-3.5 py-3" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                        <LinkIcon size={17} color={C.soft} />
                        <span className="min-w-0 flex-1">
                            <span className="block text-[14px] font-medium">x.com</span>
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
                    className="flex h-[50px] w-[54px] items-center justify-center rounded-[16px]"
                    style={{ background: C.wash, color: C.del }}
                    aria-label="Delete"
                    data-shot="idea-delete"
                >
                    <Trash size={19} />
                </button>
                <motion.button whileTap={{ scale: 0.98 }} onClick={onBuild} className="flex h-[50px] flex-1 items-center justify-center gap-2 rounded-[16px] text-[16.5px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot="build-it">
                    <Hammer size={18} />
                    Build it
                </motion.button>
            </div>
        </div>
    );
}

function PageGone({ onBack, what }: { onBack: () => void; what: string }) {
    const C = usePal();
    return (
        <div className="flex h-full flex-col">
            <PageHead back={{ label: "Ideas", run: onBack }} title="" />
            <div className="flex flex-1 items-center justify-center text-[15px]" style={{ color: C.soft }}>
                {what}
            </div>
        </div>
    );
}

function PostPage({ id, onBack, onBuild }: { id: string; onBack: () => void; onBuild: () => void }) {
    const C = usePal();
    const p = xPosts.find((x) => x.id === id);
    if (!p) return <PageGone onBack={onBack} what="This post is gone" />;
    return (
        <div className="flex h-full flex-col">
            <PageHead back={{ label: "Ideas", run: onBack }} title="Post" />
            <div className="flex-1 overflow-y-auto px-5 pb-6 pt-2" style={{ scrollbarWidth: "none" }}>
                <div className="flex items-center gap-3">
                    <XAvatar post={p} size={46} />
                    <div className="min-w-0 flex-1">
                        <div className="flex items-center gap-1 text-[16.5px] font-semibold">
                            {p.name}
                            {p.verified && <BadgeCheck size={17} color="#1D9BF0" />}
                        </div>
                        <div className="text-[13.5px]" style={{ color: C.soft }}>
                            @{p.handle} · {p.age}
                        </div>
                    </div>
                </div>
                <div className="mt-4 whitespace-pre-line text-[18px] leading-[1.5]" style={{ color: C.ink }}>
                    {p.text}
                </div>
                {p.media === "video" && (
                    <div className="relative mt-4 flex aspect-video items-center justify-center overflow-hidden rounded-[16px]" style={{ background: "linear-gradient(135deg,#2b2a33,#4a3b5c 60%,#6b4a5a)" }}>
                        <span className="flex h-[54px] w-[54px] items-center justify-center rounded-full" style={{ background: "rgba(255,255,255,0.18)", backdropFilter: "blur(8px)" }}>
                            <Play size={22} fill="#fff" color="#fff" />
                        </span>
                        <span className="absolute bottom-2.5 right-3 rounded-[6px] px-1.5 py-0.5 text-[12px] text-white" style={{ background: "rgba(0,0,0,0.5)" }}>
                            0:42
                        </span>
                    </div>
                )}
                <div className="mt-4 flex items-center gap-4 text-[13px]" style={{ color: C.soft }}>
                    <span>
                        <b style={{ color: C.ink }}>214</b> replies
                    </span>
                    <span>
                        <b style={{ color: C.ink }}>1.2k</b> reposts
                    </span>
                    <span>
                        <b style={{ color: C.ink }}>8.9k</b> likes
                    </span>
                </div>
                {p.folder && (
                    <div className="mt-3 flex w-fit items-center gap-1.5 rounded-full px-3 py-1.5 text-[13px]" style={{ background: C.wash, color: C.body }}>
                        <Folder size={13} />
                        Bookmarked in {p.folder}
                    </div>
                )}
            </div>
            <div className="flex gap-2 px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM }}>
                <button className="flex h-[50px] items-center justify-center gap-1.5 rounded-[16px] px-4 text-[15px] font-medium" style={{ background: C.wash, color: C.ink }}>
                    <ExternalLink size={16} />
                    Open on 𝕏
                </button>
                <motion.button whileTap={{ scale: 0.98 }} onClick={onBuild} className="flex h-[50px] flex-1 items-center justify-center gap-2 rounded-[16px] text-[16.5px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot="build-it">
                    <Hammer size={18} />
                    Build it
                </motion.button>
            </div>
        </div>
    );
}

function TalkPage({ id, onBack, onResume }: { id: string; onBack: () => void; onResume: () => void }) {
    const C = usePal();
    const t = talks.find((x) => x.id === id);
    if (!t) return <PageGone onBack={onBack} what="This talk is gone" />;
    return (
        <div className="flex h-full flex-col">
            <PageHead back={{ label: "Talks", run: onBack }} title="" />
            <div className="flex-1 overflow-y-auto px-5 pb-6" style={{ scrollbarWidth: "none" }}>
                <h1 className="text-[28px] leading-[1.2]" style={{ fontFamily: serif }}>
                    {t.title}
                </h1>
                <div className="mt-1.5 flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
                    <AudioLines size={13} />
                    {t.when} · {t.length} · {t.ideas} idea
                </div>
                <div className="mt-4 rounded-[16px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    <div className="text-[12.5px] font-medium" style={{ color: C.soft }}>
                        Summary
                    </div>
                    <div className="mt-1 text-[15px] leading-[1.5]" style={{ color: C.body }}>
                        {t.summary}
                    </div>
                </div>
                <div className="mb-2 mt-6 text-[13px] font-medium" style={{ color: C.soft }}>
                    Transcript
                </div>
                <div className="flex flex-col gap-3.5">
                    {t.lines.map((l, i) => (
                        <div key={i}>
                            <div className="text-[12px] font-medium" style={{ color: l.who === "you" ? C.accent : C.soft }}>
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
                <motion.button whileTap={{ scale: 0.98 }} onClick={onResume} className="flex h-[52px] w-full items-center justify-center gap-2.5 rounded-[18px] text-[17px] font-semibold" style={{ background: C.talk, color: C.ink }} data-shot="resume">
                    <Bars playing={false} color={C.accent} />
                    Resume
                </motion.button>
            </div>
        </div>
    );
}

/**
 * A talk with Bastion, full screen. The lines of a talk come one by one, as if spoken; End saves what was said as an
 * idea, and shows it.
 */
function TalkLive({ onClose, onOpenIdea }: { onClose: () => void; onOpenIdea: (id: string) => void }) {
    const C = usePal();
    const phone = usePhone();
    const script = talks[0].lines.slice(0, -1);
    const [shown, setShown] = useState(1);
    const [muted, setMuted] = useState(false);
    const [seconds, setSeconds] = useState(0);
    const [saved, setSaved] = useState<Idea | null>(null);
    const list = useRef<HTMLDivElement>(null);
    useEffect(() => {
        if (saved) return;
        const tick = setInterval(() => setSeconds((s) => s + 1), 1000);
        const line = setInterval(() => setShown((n) => Math.min(script.length, n + 1)), 2100);
        return () => {
            clearInterval(tick);
            clearInterval(line);
        };
    }, [saved, script.length]);
    useEffect(() => {
        const el = list.current;
        if (el) el.scrollTo({ top: el.scrollHeight, behavior: "smooth" });
    }, [shown]);
    const speaking = script[shown - 1]?.who === "bastion";
    const end = () => setSaved(phone.addIdea({ title: "Leagues across small gyms", body: "Fill a league across gyms when a gym has fewer than forty active members.\nKeep eight people a league, matched by level.", source: "voice" }));

    return (
        <motion.div className="absolute inset-0 z-[88] flex flex-col" style={{ background: C.bg }} initial={{ y: "100%" }} animate={{ y: 0 }} exit={{ y: "100%" }} transition={{ type: "spring", stiffness: 300, damping: 34 }} data-shot="talk-live">
            <div className="flex items-center px-3" style={{ paddingTop: SAFE_TOP }}>
                <button onClick={onClose} className="flex h-[40px] w-[40px] items-center justify-center rounded-full" style={{ background: C.wash, color: C.ink }} aria-label="Close" data-shot="talk-close">
                    <ChevronDown size={20} />
                </button>
                <div className="flex-1 text-center">
                    <div className="text-[15px] font-semibold">Talking with Bastion</div>
                    <div className="text-[12.5px] tabular-nums" style={{ color: C.soft }}>
                        Emma · {String(Math.floor(seconds / 60)).padStart(1, "0")}:{String(seconds % 60).padStart(2, "0")}
                    </div>
                </div>
                <span className="w-[40px]" />
            </div>

            <AnimatePresence mode="wait">
                {saved ? (
                    <motion.div key="saved" className="flex flex-1 flex-col items-center justify-center px-6 text-center" initial={{ opacity: 0, scale: 0.96 }} animate={{ opacity: 1, scale: 1 }} transition={spring}>
                        <motion.span initial={{ scale: 0.5 }} animate={{ scale: 1 }} transition={{ type: "spring", stiffness: 300, damping: 14 }} className="flex h-[60px] w-[60px] items-center justify-center rounded-full" style={{ background: C.talk }}>
                            <Lightbulb size={28} color={C.accent} />
                        </motion.span>
                        <div className="mt-4 text-[24px]" style={{ fontFamily: serif }}>
                            1 idea saved
                        </div>
                        <div className="mt-4 w-full rounded-[18px] p-4 text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                            <div className="text-[16.5px] font-semibold">{saved.title}</div>
                            <div className="mt-1 text-[14px] leading-[1.45]" style={{ color: C.body }}>
                                {saved.body.split("\n")[0]}
                            </div>
                        </div>
                        <div className="mt-4 flex w-full gap-2">
                            <button onClick={onClose} className="h-[48px] flex-1 rounded-[15px] text-[15.5px] font-medium" style={{ background: C.wash, color: C.ink }} data-shot="talk-done">
                                Done
                            </button>
                            <button onClick={() => onOpenIdea(saved.id)} className="h-[48px] flex-[1.4] rounded-[15px] text-[15.5px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot="talk-open-idea">
                                Open the idea
                            </button>
                        </div>
                    </motion.div>
                ) : (
                    <motion.div key="live" className="flex min-h-0 flex-1 flex-col" exit={{ opacity: 0 }}>
                        <div className="flex h-[300px] shrink-0 items-center justify-center">
                            <div className="relative flex h-[200px] w-[200px] items-center justify-center">
                                {[0, 1, 2].map((i) => (
                                    <motion.span key={i} className="absolute inset-0 rounded-full" style={{ background: C.accent, opacity: 0.12 }} animate={muted ? { scale: 0.8 } : { scale: [0.75 + i * 0.08, 1 + i * 0.12, 0.75 + i * 0.08] }} transition={{ repeat: Infinity, duration: speaking ? 1.4 : 2.6, delay: i * 0.25, ease: "easeInOut" }} />
                                ))}
                                <motion.span className="relative flex h-[120px] w-[120px] items-center justify-center rounded-full" style={{ background: `radial-gradient(circle at 35% 30%, #E9A07F, ${C.accent} 60%, #9E4529)`, boxShadow: `0 20px 50px ${C.shadow}` }} animate={{ scale: muted ? 0.9 : speaking ? [1, 1.06, 0.98, 1.04, 1] : [1, 1.02, 1] }} transition={{ repeat: Infinity, duration: speaking ? 1.1 : 2.4 }}>
                                    <Bars playing={!muted} color="rgba(255,255,255,0.92)" height={30} />
                                </motion.span>
                            </div>
                        </div>
                        <div className="text-center text-[14px] font-medium" style={{ color: muted ? C.faint : speaking ? C.accent : C.soft }}>
                            {muted ? "Muted" : speaking ? "Bastion is speaking" : "Listening…"}
                        </div>
                        <div ref={list} className="mt-3 flex-1 overflow-y-auto px-6 pb-4" style={{ scrollbarWidth: "none", maskImage: "linear-gradient(transparent, #000 24px)" }}>
                            <div className="flex flex-col gap-3 pt-6">
                                {script.slice(0, shown).map((l, i) => (
                                    <motion.div key={i} initial={{ opacity: 0, y: 10 }} animate={{ opacity: i === shown - 1 ? 1 : 0.55, y: 0 }} transition={{ duration: 0.3 }}>
                                        <div className="text-[11.5px] font-medium" style={{ color: l.who === "you" ? C.accent : C.soft }}>
                                            {l.who === "you" ? "You" : "Bastion"}
                                        </div>
                                        <div className="text-[16.5px] leading-[1.45]" style={{ color: C.ink }}>
                                            {l.text}
                                        </div>
                                    </motion.div>
                                ))}
                            </div>
                        </div>
                        <div className="flex items-center justify-center gap-5 pt-2" style={{ paddingBottom: SAFE_BOTTOM + 8 }}>
                            <button onClick={() => setMuted((v) => !v)} className="flex h-[58px] w-[58px] items-center justify-center rounded-full" style={{ background: muted ? C.ink : C.wash, color: muted ? C.onInk : C.ink }} aria-label="Mute" data-shot="talk-mute">
                                {muted ? <MicOff size={22} /> : <Mic size={22} />}
                            </button>
                            <motion.button whileTap={{ scale: 0.95 }} onClick={end} className="flex h-[58px] items-center gap-2 rounded-full px-8 text-[17px] font-semibold text-white" style={{ background: C.del }} data-shot="talk-end">
                                <Square size={14} fill="#fff" />
                                End
                            </motion.button>
                        </div>
                    </motion.div>
                )}
            </AnimatePresence>
        </motion.div>
    );
}

// Sheets -------------------------------------------------------------------------------------------------------------

function SheetShell({ children, onClose, terminal, tall }: { children: React.ReactNode; onClose: () => void; terminal?: boolean; tall?: boolean }) {
    const C = usePal();
    useEffect(() => {
        const onKey = (e: KeyboardEvent) => {
            if (e.key === "Escape") onClose();
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [onClose]);
    return (
        <div className="absolute inset-0 z-[70]">
            <motion.div className="absolute inset-0" style={{ background: "rgba(0,0,0,0.38)" }} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose} data-shot="sheet-scrim" />
            <motion.div
                className="absolute inset-x-0 bottom-0 flex flex-col overflow-hidden rounded-t-[30px]"
                style={{ background: terminal ? "#141413" : C.bg, color: C.ink, top: tall ? SAFE_TOP - 6 : undefined, maxHeight: `calc(100% - ${SAFE_TOP - 6}px)`, boxShadow: `0 -10px 40px ${C.shadow}` }}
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
    const C = usePal();
    return (
        <div className="flex h-[48px] shrink-0 items-center px-4">
            <div className="w-[70px]">
                {onClose && (
                    <button onClick={onClose} className="flex h-[32px] w-[32px] items-center justify-center rounded-full" style={{ background: terminal ? "rgba(255,255,255,0.1)" : C.wash }} aria-label="Close" data-shot="sheet-close">
                        <X size={17} color={terminal ? "#ddd" : C.soft} strokeWidth={2.2} />
                    </button>
                )}
            </div>
            <div className="flex-1 truncate text-center text-[17px] font-semibold" style={{ color: terminal ? "#f4f2ee" : C.ink }}>
                {title}
            </div>
            <div className="flex w-[70px] justify-end">{action}</div>
        </div>
    );
}

function ChatsSheet({ workspace: w, chatId, onPick, onNew, onTerminal }: { workspace: Workspace; chatId: string; onPick: (id: string) => void; onNew: () => void; onTerminal: () => void }) {
    const C = usePal();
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
                <Chip icon={<StageChip stage={w.stage} small />} label={w.pr ? `#${w.pr}` : ""} />
                <Chip
                    icon={
                        <span className="text-[12px] tabular-nums" style={{ fontFamily: mono }}>
                            <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span>
                        </span>
                    }
                    label=""
                />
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
                            <span className="block truncate text-[13.5px]" style={{ color: c.state === "needs-you" ? C.dot["needs-you"] : C.soft }}>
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

function Chip({ icon, label, onClick }: { icon: React.ReactNode; label: string; onClick?: () => void }) {
    const C = usePal();
    return (
        <button onClick={onClick} disabled={!onClick} className="flex h-[34px] items-center gap-1.5 rounded-full px-3 text-[13.5px] disabled:cursor-default" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.body }}>
            {icon}
            {label}
        </button>
    );
}

function ModelSheet({ chatId, onDone }: { chatId: string; onDone: () => void }) {
    const C = usePal();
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
            <Segmented options={efforts} value={chat.effort} onChange={(e) => phone.setChoice(chatId, { effort: e })} id="effort" small />
            <p className="mt-2.5 px-1 text-[12.5px] leading-[1.45]" style={{ color: C.faint }}>
                More effort thinks longer before it answers. It costs more of the 5-hour window.
            </p>
        </div>
    );
}

function PlusSheet({ onPick }: { onPick: (what: "photo" | "camera" | "files" | "terminal" | "changes") => void }) {
    const C = usePal();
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
    const C = usePal();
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

function ProjectPicker({ value, onChange }: { value: string; onChange: (id: string) => void }) {
    const C = usePal();
    return (
        <div className="flex flex-wrap gap-2">
            {projects.map((p) => (
                <button key={p.id} onClick={() => onChange(p.id)} className="flex h-[40px] items-center gap-2 rounded-[12px] pl-1.5 pr-3 text-[14.5px]" style={{ background: C.card, boxShadow: `0 0 0 ${value === p.id ? 2 : 1}px ${value === p.id ? C.ink : C.line}` }} data-shot={`project-${p.id}`}>
                    <ProjectBadge project={p.id} size={28} />
                    {p.name}
                </button>
            ))}
        </div>
    );
}

function MachinePicker({ value, onChange }: { value: MachineId; onChange: (id: MachineId) => void }) {
    return <Segmented options={(Object.keys(machines) as MachineId[]).map((id) => machines[id].name)} value={machines[value].name} onChange={(name) => onChange((Object.keys(machines) as MachineId[]).find((id) => machines[id].name === name) ?? "home")} id="machine" dots />;
}

function NewWorkspaceSheet({ initialProject, onClose, onMade }: { initialProject?: string; onClose: () => void; onMade: (w: Workspace) => void }) {
    const C = usePal();
    const phone = usePhone();
    const [name, setName] = useState("");
    const [project, setProject] = useState(initialProject ?? projects[0].id);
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
                <input autoFocus value={name} onChange={(e) => setName(e.target.value)} placeholder="What are you building?" className="d4-ph w-full bg-transparent px-1 text-[26px] outline-none" style={{ fontFamily: serif, color: C.ink }} data-shot="new-name" />
                <div className="mt-1 flex h-[20px] items-center gap-1.5 px-1 text-[12.5px]" style={{ color: C.faint, fontFamily: mono }}>
                    <GitBranch size={12} />
                    bern/{slug || "branch-name"}
                </div>
                <FieldLabel>Project</FieldLabel>
                <ProjectPicker value={project} onChange={setProject} />
                <FieldLabel>Runs on</FieldLabel>
                <MachinePicker value={machine} onChange={setMachine} />
                <FieldLabel>First message</FieldLabel>
                <textarea value={prompt} onChange={(e) => setPrompt(e.target.value)} rows={5} placeholder="Tell the agent what to do. It starts as soon as the workspace is ready." className="d4-ph w-full resize-none rounded-[16px] p-3.5 text-[16px] leading-[1.45] outline-none" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.ink }} data-shot="new-prompt" />
                <div className="mt-2 flex items-center gap-1.5 px-1 text-[12.5px]" style={{ color: C.faint }}>
                    Opus 5.5 · High · {projectById[project].repo}
                </div>
            </div>
        </div>
    );
}

/** Build it: an idea or a post becomes a workspace, with the post and a note as its first message. */
function BuildItSheet({ from, id, onClose, onMade }: { from: "idea" | "x"; id: string; onClose: () => void; onMade: (w: Workspace) => void }) {
    const C = usePal();
    const phone = usePhone();
    const idea = from === "idea" ? phone.ideas.find((i) => i.id === id) : undefined;
    const post = from === "x" ? xPosts.find((p) => p.id === id) : undefined;
    const [project, setProject] = useState(post ? "pitwall" : idea?.title.includes("FitFight") || idea?.title.includes("League") ? "fitfight" : "pitwall");
    const [agent, setAgent] = useState(agentsToPick[0]);
    const [machine, setMachine] = useState<MachineId>("home");
    const [note, setNote] = useState("");
    const title = post ? `@${post.handle}: ${post.text.split("\n")[0]}` : idea?.title ?? "";
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <SheetHead title="Build it" onClose={onClose} />
            <div className="flex-1 overflow-y-auto px-4 pt-1" style={{ scrollbarWidth: "none" }}>
                <div className="flex items-start gap-3 rounded-[16px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    {post ? (
                        <XAvatar post={post} size={36} />
                    ) : (
                        <span className="flex h-[36px] w-[36px] shrink-0 items-center justify-center rounded-full" style={{ background: C.talk }}>
                            <Lightbulb size={17} color={C.accent} />
                        </span>
                    )}
                    <div className="min-w-0 flex-1">
                        {post && (
                            <div className="flex items-center gap-1 text-[14px] font-semibold">
                                {post.name}
                                {post.verified && <BadgeCheck size={14} color="#1D9BF0" />}
                                <span className="font-normal" style={{ color: C.faint }}>
                                    @{post.handle}
                                </span>
                            </div>
                        )}
                        <div className="line-clamp-3 text-[14.5px] leading-[1.4]" style={{ color: C.body }}>
                            {post ? post.text : idea?.title}
                        </div>
                        {idea?.summary && (
                            <div className="mt-1 line-clamp-2 text-[13px]" style={{ color: C.soft }}>
                                {idea.summary}
                            </div>
                        )}
                    </div>
                </div>
                <FieldLabel>Project</FieldLabel>
                <ProjectPicker value={project} onChange={setProject} />
                <FieldLabel>Agent</FieldLabel>
                <Segmented options={agentsToPick} value={agent} onChange={setAgent} id="agent" />
                <FieldLabel>Runs on</FieldLabel>
                <MachinePicker value={machine} onChange={setMachine} />
                <FieldLabel>Note</FieldLabel>
                <textarea value={note} onChange={(e) => setNote(e.target.value)} rows={3} placeholder={post ? "What to take from this post, for this project" : "Anything the agent should know first"} className="d4-ph w-full resize-none rounded-[16px] p-3.5 text-[15.5px] leading-[1.45] outline-none" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.ink }} data-shot="build-note" />
                <p className="mt-2 px-1 pb-3 text-[12.5px] leading-[1.45]" style={{ color: C.faint }}>
                    {machines[machine].name} makes a new workspace in {projectById[project].name}, puts the {post ? "post and its media" : "idea"} in its .context folder, and starts {agent} with your note.
                </p>
            </div>
            <div className="px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM }}>
                <motion.button whileTap={{ scale: 0.98 }} onClick={() => onMade(phone.buildIt({ title, from, project, agent, machine, note: note.trim() }))} className="flex h-[52px] w-full items-center justify-center gap-2 rounded-[16px] text-[16.5px] font-semibold" style={{ background: C.ink, color: C.onInk }} data-shot="build-start">
                    <Hammer size={18} />
                    Start
                </motion.button>
            </div>
        </div>
    );
}

function SettingsSheet({ onClose, onMachines }: { onClose: () => void; onMachines: () => void }) {
    const C = usePal();
    const [voice, setVoice] = useState("emma");
    const [music, setMusic] = useState(musicSteps[2]);
    const [testing, setTesting] = useState(false);
    const [tested, setTested] = useState(false);
    const [notes, setNotes] = useState({ "Needs you": true, Failures: true, "Finished work": true, Merged: false });
    const [current, setCurrent] = useState(accounts[0].name);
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
            <div className="flex-1 overflow-y-auto px-4 pb-10" style={{ scrollbarWidth: "none" }}>
                <div className="flex items-center gap-3 px-1 py-3">
                    <span className="flex h-[52px] w-[52px] items-center justify-center rounded-full text-[21px] font-semibold text-white" style={{ background: C.accent }}>
                        M
                    </span>
                    <div>
                        <div className="text-[19px] font-semibold">Marc</div>
                        <div className="text-[13px]" style={{ color: C.soft }}>
                            Personal · 2 Macs · this iPhone
                        </div>
                    </div>
                </div>

                <GroupTitle>Claude accounts</GroupTitle>
                <Group>
                    {accounts.map((a, i) => (
                        <button key={a.name} onClick={() => setCurrent(a.name)} className="block w-full px-4 py-3 text-left" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }} data-shot={`account-${i}`}>
                            <div className="flex items-center gap-2">
                                <span className="flex-1 text-[15.5px] font-medium">{a.name}</span>
                                <span className="text-[12.5px]" style={{ color: C.soft }}>
                                    {a.plan}
                                </span>
                                <span className="w-[20px]">{current === a.name && <Check size={18} color={C.accent} strokeWidth={2.4} />}</span>
                            </div>
                            <Meter label="5-hour window" value={a.fiveHour} note={`resets ${a.fiveHourReset}`} />
                            <Meter label="This week" value={a.week} note={`resets ${a.weekReset}`} />
                        </button>
                    ))}
                </Group>

                <GroupTitle>Voice</GroupTitle>
                <Group>
                    {voices.map((v, i) => (
                        <button key={v.id} onClick={() => setVoice(v.id)} className="flex w-full items-center gap-3 px-4 py-2.5 text-left" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }} data-shot={`voice-${v.id}`}>
                            <span className="flex-1">
                                <span className="block text-[15.5px]">{v.name}</span>
                                <span className="block text-[12.5px]" style={{ color: C.soft }}>
                                    {v.note}
                                </span>
                            </span>
                            {voice === v.id && <Check size={18} color={C.accent} strokeWidth={2.4} />}
                        </button>
                    ))}
                </Group>
                <GroupTitle>Your music while talking</GroupTitle>
                <Group>
                    {musicSteps.map((m, i) => (
                        <button key={m} onClick={() => setMusic(m)} className="flex h-[46px] w-full items-center px-4 text-left text-[15.5px]" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}>
                            <span className="flex-1">{m}</span>
                            {music === m && <Check size={18} color={C.accent} strokeWidth={2.4} />}
                        </button>
                    ))}
                </Group>

                <GroupTitle
                    action={
                        <button
                            onClick={() => {
                                setTesting(true);
                                setTimeout(() => {
                                    setTesting(false);
                                    setTested(true);
                                }, 1600);
                            }}
                            className="flex h-[26px] items-center gap-1 rounded-full px-2.5 text-[12.5px] font-medium normal-case tracking-normal"
                            style={{ background: C.wash, color: C.ink }}
                            data-shot="network-test"
                        >
                            {testing ? <LoaderCircle size={12} className="animate-spin" /> : <Wifi size={12} />}
                            {testing ? "Testing" : "Test all"}
                        </button>
                    }
                >
                    Network, from Home Mac
                </GroupTitle>
                <Group>
                    {network.map((d, i) => (
                        <div key={d.name} className="flex items-center gap-3 px-4 py-2.5" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined, opacity: "offline" in d ? 0.5 : 1 }}>
                            <span className="flex h-[32px] w-[32px] items-center justify-center rounded-[9px]" style={{ background: C.wash }}>
                                {d.kind === "phone" ? <Smartphone size={16} color={C.soft} /> : <Laptop size={16} color={C.soft} />}
                            </span>
                            <span className="min-w-0 flex-1">
                                <span className="block truncate text-[14.5px] font-medium">{d.name}</span>
                                <span className="flex items-center gap-1.5 text-[12px]" style={{ color: C.soft }}>
                                    <span className="h-[6px] w-[6px] rounded-full" style={{ background: "offline" in d ? C.faint : d.state.startsWith("Open") ? C.add : C.dot.working }} />
                                    {d.state}
                                </span>
                            </span>
                            {testing && !("offline" in d) ? (
                                <LoaderCircle size={15} color={C.soft} className="animate-spin" />
                            ) : d.down ? (
                                <span className="text-right text-[12px] tabular-nums leading-[1.35]" style={{ color: tested ? C.ink : C.body }}>
                                    ↓ {d.down} Mbit/s
                                    <br />↑ {d.up} Mbit/s
                                </span>
                            ) : null}
                        </div>
                    ))}
                </Group>

                <GroupTitle>Notifications</GroupTitle>
                <Group>
                    {(Object.keys(notes) as (keyof typeof notes)[]).map((k, i) => (
                        <button key={k} onClick={() => setNotes((n) => ({ ...n, [k]: !n[k] }))} className="flex h-[48px] w-full items-center gap-3 px-4 text-left text-[15.5px]" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }} data-shot={`notify-${i}`}>
                            <Bell size={16} color={C.soft} />
                            <span className="flex-1">{k}</span>
                            <Toggle on={notes[k]} />
                        </button>
                    ))}
                </Group>

                <Group className="mt-6">
                    <button onClick={onMachines} className="flex h-[50px] w-full items-center gap-3 px-4 text-left text-[15.5px]" data-shot="settings-machines">
                        <Monitor size={17} color={C.soft} />
                        <span className="flex-1">Machines</span>
                        <span className="text-[13px]" style={{ color: C.faint }}>
                            2 Macs
                        </span>
                        <ChevronRight size={16} color={C.faint} />
                    </button>
                </Group>
            </div>
        </div>
    );
}

function MachinesSheet({ onClose }: { onClose: () => void }) {
    const C = usePal();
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
            <GroupTitle>Macs</GroupTitle>
            <Group>
                {(Object.keys(machines) as MachineId[]).map((id, i) => {
                    const m = machines[id];
                    const here = phone.active.filter((w) => w.machine === id);
                    const working = here.filter((w) => w.state === "working").length;
                    const needs = here.filter((w) => w.state === "needs-you").length;
                    return (
                        <div key={id} className="flex gap-3 px-4 py-3.5" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}>
                            <span className="flex h-[40px] w-[40px] shrink-0 items-center justify-center rounded-[11px]" style={{ background: `${m.color}22` }}>
                                <Monitor size={19} color={m.color} />
                            </span>
                            <div className="min-w-0 flex-1">
                                <div className="text-[16px] font-semibold">{m.name}</div>
                                <div className="flex items-center gap-1.5 text-[12.5px]">
                                    <span className="h-[6px] w-[6px] rounded-full" style={{ background: C.add }} />
                                    <span style={{ color: C.add }}>Connected</span>
                                    <span style={{ color: C.faint }}>· {id === "home" ? "home-mac" : "work-mac"}</span>
                                </div>
                                <div className="mt-0.5 text-[12.5px]" style={{ color: C.soft }}>
                                    {here.length} workspaces · {working} working{needs ? ` · ${needs} needs you` : ""}
                                </div>
                                <div className="mt-2 flex flex-col gap-1.5">
                                    <MiniBar label="CPU" value={m.cpu} />
                                    <MiniBar label="RAM" value={m.memory} />
                                </div>
                            </div>
                        </div>
                    );
                })}
            </Group>
            <GroupTitle>Phones</GroupTitle>
            <Group>
                <div className="flex items-center gap-3 px-4 py-3">
                    <span className="flex h-[40px] w-[40px] items-center justify-center rounded-[11px]" style={{ background: C.wash }}>
                        <Smartphone size={19} color={C.soft} />
                    </span>
                    <div>
                        <div className="text-[16px] font-semibold">This iPhone</div>
                        <div className="text-[12.5px]" style={{ color: C.soft }}>
                            Screen only · the work runs on your Macs
                        </div>
                    </div>
                </div>
            </Group>
        </div>
    );
}

function GroupTitle({ children, action }: { children: React.ReactNode; action?: React.ReactNode }) {
    const C = usePal();
    return (
        <div className="mb-1.5 mt-5 flex items-center justify-between px-1 text-[13px] font-medium" style={{ color: C.soft }}>
            {children}
            {action}
        </div>
    );
}

function Group({ children, className }: { children: React.ReactNode; className?: string }) {
    const C = usePal();
    return (
        <div className={`overflow-hidden rounded-[16px] ${className ?? ""}`} style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
            {children}
        </div>
    );
}

function FieldLabel({ children }: { children: React.ReactNode }) {
    const C = usePal();
    return (
        <div className="mb-2 mt-6 px-1 text-[13px] font-medium" style={{ color: C.soft }}>
            {children}
        </div>
    );
}

function Segmented({ options, value, onChange, id, small, dots }: { options: string[]; value: string; onChange: (v: string) => void; id: string; small?: boolean; dots?: boolean }) {
    const C = usePal();
    return (
        <div className="relative flex rounded-[12px] p-[3px]" style={{ background: C.wash }}>
            {options.map((o) => (
                <button key={o} onClick={() => onChange(o)} className={`relative z-[1] flex flex-1 items-center justify-center gap-2 font-medium ${small ? "h-[36px] text-[13px]" : "h-[38px] text-[14.5px]"}`} style={{ color: value === o ? C.ink : C.soft }} data-shot={`${id}-${o.replace(/\s+/g, "-")}`}>
                    {value === o && <motion.span layoutId={`d4-seg-${id}`} className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.card, boxShadow: `0 1px 4px ${C.shadow}` }} transition={spring} />}
                    {dots && <MachineDot id={o.startsWith("Home") ? "home" : "work"} />}
                    {o}
                </button>
            ))}
        </div>
    );
}

function Toggle({ on }: { on: boolean }) {
    const C = usePal();
    return (
        <span className="relative flex h-[30px] w-[50px] shrink-0 rounded-full p-[2px] transition-colors" style={{ background: on ? C.add : C.lineStrong }}>
            <motion.span className="h-[26px] w-[26px] rounded-full bg-white" animate={{ x: on ? 20 : 0 }} transition={spring} style={{ boxShadow: "0 2px 4px rgba(0,0,0,0.2)" }} />
        </span>
    );
}

// Small parts --------------------------------------------------------------------------------------------------------

function IconButton({ children, onClick, label, shot }: { children: React.ReactNode; onClick: () => void; label: string; shot: string }) {
    const C = usePal();
    return (
        <button onClick={onClick} className="flex h-[44px] w-[44px] shrink-0 items-center justify-center rounded-full" aria-label={label} data-shot={shot} style={{ color: C.ink }}>
            {children}
        </button>
    );
}

function StateDot({ state, size }: { state: AgentState; size: number }) {
    const C = usePal();
    return (
        <span className="relative inline-flex shrink-0" style={{ width: size, height: size }}>
            {state === "working" && <span className="absolute inset-0 animate-ping rounded-full" style={{ background: C.dot[state], opacity: 0.45 }} />}
            <span className="relative rounded-full" style={{ width: size, height: size, background: C.dot[state] }} />
        </span>
    );
}

function ProjectBadge({ project, size, state, muted }: { project: string; size: number; state?: AgentState; muted?: boolean }) {
    const C = usePal();
    const p = projectById[project];
    return (
        <span className="relative block shrink-0" style={{ width: size, height: size }}>
            <span className="flex h-full w-full items-center justify-center font-semibold text-white" style={{ borderRadius: size * 0.3, background: muted ? C.muted : p.color, fontSize: size * 0.46, boxShadow: "inset 0 -1px 0 rgba(0,0,0,0.12)" }}>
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
    const C = usePal();
    return (
        <span className="flex shrink-0 items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
            <MachineDot id={id} />
            {machines[id].name}
        </span>
    );
}

function UsageRing({ value, size = 34 }: { value: number; size?: number }) {
    const C = usePal();
    const r = size / 2 - 2.5;
    const c = 2 * Math.PI * r;
    return (
        <svg width={size} height={size} viewBox={`0 0 ${size} ${size}`} className="-rotate-90">
            <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke={C.lineStrong} strokeWidth="2.5" />
            <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke={C.accent} strokeWidth="2.5" strokeDasharray={c} strokeDashoffset={c * (1 - value / 100)} strokeLinecap="round" />
        </svg>
    );
}
