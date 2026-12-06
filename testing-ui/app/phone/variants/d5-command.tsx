"use client";

// D5 "Command": the Drawer, made fast with one search. The field at the top of the drawer is also a command bar:
// typing finds workspaces, chats and ideas, and offers what to do with them ("Merge Admin charts", "Talk", "New
// workspace in FitFight…"). Pulling the chat's header down opens the same bar over the chat, as Spotlight does. The
// composer takes slash commands (/pr, /merge, /terminal, /model) and a mic that listens while it is held.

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
    CornerDownLeft,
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
    Lightbulb,
    Link,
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
    RotateCcw,
    Search,
    Settings,
    Share,
    Smartphone,
    Sparkles,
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
    id: "d5",
    name: "Command",
    inspiredBy: "Raycast, Arc Search, Things' Quick Find, Perplexity",
    idea: "The Drawer, with one search that does everything. The field at the top of the drawer finds any workspace, chat or idea, and also runs actions: “merge” offers Merge Admin charts, “talk” starts a talk. Pull the chat's title down for the same bar over the chat. In the composer, / opens the commands and a held mic turns your voice into the message.",
    tryThis: [
        "Pull the chat's title down, type “merge”, then tap Merge Admin charts → Squash and merge → Archive",
        "Open the drawer and type “pr”: Create PR for Group image sizes, then watch its checks pass",
        "Type / in the composer for /pr, /merge, /terminal, /model",
        "Press and hold the mic: speak, then let go to send",
        "Drawer → Ideas: Talk, then End to save an idea, and Build it to start a workspace from it",
        "Drawer → Needs you: allow the command in place; the account row opens Settings, the Macs row Machines",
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
    body: "#3D3A35",
    soft: "#74706A",
    faint: "#A9A49B",
    line: "rgba(31,30,27,0.08)",
    lineStrong: "rgba(31,30,27,0.14)",
    accent: "#C96442",
    accentSoft: "#F5E6DE",
    accentInk: "#B4532F",
    add: "#2F8F55",
    del: "#C2453A",
    wash: "rgba(31,30,27,0.06)",
    active: "rgba(31,30,27,0.07)",
    bubble: "#ECE7DD",
    code: "#EEEAE1",
    fileLine: "#E3B9A6",
    placeholder: "#A9A49B",
    placeholderBig: "#BDB8AE",
    barLo: "#E4DFD4",
    barHi: "#E3B9A6",
    addBg: "#E8F4EC",
    delBg: "#FBE9E6",
    failBg: "#F8E1DE",
    sendOff: "#E6E2D9",
    veil: "rgba(241,238,230,0.6)",
    menu: "rgba(255,255,255,0.94)",
    muted: "#C9C4BA",
    shadow: "31,30,27",
    scrim: "rgba(31,30,27,0.35)",
    toast: "#2A2925",
    toastInk: "#FFFFFF",
    toastAction: "#F0A58A",
    primary: "#1F1E1B",
    onPrimary: "#FFFFFF",
    ring: "rgba(31,30,27,0.1)",
    mark: "rgba(201,100,66,0.2)",
    merge: "#2F8F55",
    idle: "#C3BEB4",
    seg: "#FFFFFF",
};
const DARK: typeof LIGHT = {
    bg: "#262624",
    drawer: "#1F1E1C",
    card: "#30302E",
    sunk: "#1C1C1A",
    ink: "#F2EFE8",
    body: "#D7D3CA",
    soft: "#A39E94",
    faint: "#75716A",
    line: "rgba(242,239,232,0.08)",
    lineStrong: "rgba(242,239,232,0.14)",
    accent: "#D97757",
    accentSoft: "rgba(217,119,87,0.16)",
    accentInk: "#E8957A",
    add: "#6CC08A",
    del: "#E8776B",
    wash: "rgba(242,239,232,0.07)",
    active: "rgba(242,239,232,0.08)",
    bubble: "#3A3936",
    code: "rgba(242,239,232,0.09)",
    fileLine: "rgba(217,119,87,0.5)",
    placeholder: "#75716A",
    placeholderBig: "#5F5B55",
    barLo: "#3A3936",
    barHi: "rgba(217,119,87,0.55)",
    addBg: "rgba(108,192,138,0.13)",
    delBg: "rgba(232,119,107,0.13)",
    failBg: "rgba(232,119,107,0.16)",
    sendOff: "#3A3936",
    veil: "rgba(20,20,19,0.6)",
    menu: "rgba(52,52,50,0.97)",
    muted: "#55524D",
    shadow: "0,0,0",
    scrim: "rgba(0,0,0,0.5)",
    toast: "#F2EFE8",
    toastInk: "#1F1E1B",
    toastAction: "#C96442",
    primary: "#F2EFE8",
    onPrimary: "#1F1E1B",
    ring: "rgba(242,239,232,0.12)",
    mark: "rgba(217,119,87,0.3)",
    merge: "#5DB37C",
    idle: "#66625C",
    seg: "#55534F",
};
// ponytail: one palette object that the root fills for the current mode before its children draw, instead of a
// context read in each of the ~60 parts. It holds because the page draws one design at a time.
const C = { ...LIGHT };
const dot: Record<AgentState, string> = { "needs-you": "#D9622B", failed: "#C9433A", working: "#D49A1A", unread: "#3A78DC", idle: LIGHT.idle };
const stageColor: Record<Stage, string> = { building: "#D49A1A", "ready-for-pr": "#3A78DC", "in-review": "#8B5CF6", "ready-to-merge": "#2F8F55", merged: "#8B5CF6" };
const spring = { type: "spring" as const, stiffness: 420, damping: 40 };
const DRAWER = 322;
const serif = "var(--font-new-york)";
const mono = "var(--font-sf-mono)";
const shadow = (a: number, blur = 30, y = 10) => `0 ${y}px ${blur}px rgba(${C.shadow},${a})`;

type Page = "chat" | "home" | "needs" | "ideas";
type Detail = null | { kind: "idea"; id: string } | { kind: "post"; id: string } | { kind: "talk"; id: string };
type Sheet = null | "chats" | "plus" | "model" | "terminal" | "new" | "changes" | "settings" | "machines" | "build" | "pr";
type BuildFrom = { kind: "idea"; id: string } | { kind: "post"; id: string };

/** Everything a command can do, handed down from the root. */
type Go = {
    chat: (id: string) => void;
    page: (p: Exclude<Page, "chat">) => void;
    idea: (id: string) => void;
    post: (id: string) => void;
    talk: () => void;
    newWorkspace: (project?: string) => void;
    terminal: (workspaceId: string) => void;
    pr: (workspaceId: string) => void;
    sheet: (s: Sheet) => void;
    saveIdea: (text: string) => void;
};

export default function Design() {
    const phone = usePhone();
    const isDark = useDark();
    Object.assign(C, isDark ? DARK : LIGHT);
    dot.idle = C.idle;
    stageColor.merged = isDark ? "#A78BFA" : "#8B5CF6";

    const [chatId, setChatId] = useState("c-rule");
    const [page, setPage] = useState<Page>("chat");
    const [detail, setDetail] = useState<Detail>(null);
    const [sheet, setSheet] = useState<Sheet>(null);
    const [menuFor, setMenuFor] = useState<string | null>(null);
    const [newProject, setNewProject] = useState<string | undefined>();
    const [termFor, setTermFor] = useState<MachineId>("home");
    const [buildFrom, setBuildFrom] = useState<BuildFrom | null>(null);
    const [prFor, setPrFor] = useState<string | null>(null);
    const [celebrate, setCelebrate] = useState<string | null>(null);
    const [command, setCommand] = useState(false);
    const [talking, setTalking] = useState(false);
    const [toast, setToast] = useState<string | null>(null);
    const x = useMotionValue(0);
    const [drawerOpen, setDrawerOpen] = useState(false);

    const openDrawer = (open: boolean) => {
        setDrawerOpen(open);
        animate(x, open ? DRAWER : 0, spring);
    };
    const openChat = (id: string) => {
        setChatId(id);
        setPage("chat");
        setDetail(null);
        setCommand(false);
        openDrawer(false);
    };
    const current = phone.chatOf(chatId);
    const say = (text: string) => {
        setToast(text);
        setTimeout(() => setToast((t) => (t === text ? null : t)), 2200);
    };

    const go: Go = {
        chat: openChat,
        page: (p) => {
            setPage(p);
            setDetail(null);
            setCommand(false);
            openDrawer(false);
        },
        idea: (id) => {
            setPage("ideas");
            setDetail({ kind: "idea", id });
            setCommand(false);
            openDrawer(false);
        },
        post: (id) => {
            setPage("ideas");
            setDetail({ kind: "post", id });
            setCommand(false);
            openDrawer(false);
        },
        talk: () => {
            setCommand(false);
            openDrawer(false);
            setTalking(true);
        },
        newWorkspace: (project) => {
            setNewProject(project);
            setCommand(false);
            setSheet("new");
        },
        terminal: (workspaceId) => {
            setTermFor(phone.workspace(workspaceId)?.machine ?? "home");
            setCommand(false);
            setSheet("terminal");
        },
        pr: (workspaceId) => {
            setPrFor(workspaceId);
            setCommand(false);
            setSheet("pr");
        },
        sheet: (s) => {
            setCommand(false);
            setSheet(s);
        },
        saveIdea: (text) => {
            const made = phone.addIdea({ title: text, body: "" });
            setCommand(false);
            say(`Saved “${made.title}” to Ideas`);
        },
    };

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
    const vars = { "--d5-code": C.code, "--d5-ph": C.placeholder, "--d5-ph-big": C.placeholderBig, "--d5-mark": C.mark } as React.CSSProperties;
    const prWorkspace = prFor ? phone.workspace(prFor) : undefined;

    return (
        <div className="relative h-full w-full overflow-hidden" style={{ ...vars, background: C.drawer, color: C.ink }}>
            <motion.div className="absolute inset-y-0 left-0" style={{ width: DRAWER, x: drawerShift }}>
                <Drawer currentChat={chatId} page={page} go={go} onMenu={setMenuFor} drawerOpen={drawerOpen} />
            </motion.div>

            <motion.div
                className="absolute inset-0 overflow-hidden"
                style={{ x, borderRadius: radius, background: C.bg, boxShadow: `-12px 0 40px rgba(${C.shadow},${isDark ? 0.4 : 0.1})`, touchAction: "pan-y" }}
                onPanStart={onPanStart}
                onPan={onPan}
                onPanEnd={onPanEnd}
                data-shot="main"
            >
                {page === "home" ? (
                    <HomePage onMenu={() => openDrawer(true)} go={go} onSearch={() => setCommand(true)} />
                ) : page === "needs" ? (
                    <NeedsPage onMenu={() => openDrawer(true)} go={go} />
                ) : page === "ideas" ? (
                    <IdeasPage onMenu={() => openDrawer(true)} go={go} onSearch={() => setCommand(true)} />
                ) : current && !current.workspace.archived ? (
                    <ChatView
                        key={chatId}
                        chatId={chatId}
                        onMenu={() => openDrawer(true)}
                        onSheet={setSheet}
                        onSearch={() => setCommand(true)}
                        onNewChat={() => setChatId(phone.newChat(current.workspace.id).id)}
                        go={go}
                    />
                ) : (
                    <EmptyChat onMenu={() => openDrawer(true)} onHome={() => go.page("home")} />
                )}

                <AnimatePresence>
                    {detail && page === "ideas" && (
                        <motion.div
                            key={`${detail.kind}-${detail.id}`}
                            className="absolute inset-0 z-30"
                            style={{ background: C.bg, boxShadow: `-10px 0 30px rgba(${C.shadow},0.12)` }}
                            initial={{ x: "100%" }}
                            animate={{ x: 0 }}
                            exit={{ x: "100%" }}
                            transition={{ type: "spring", stiffness: 380, damping: 40 }}
                        >
                            {detail.kind === "idea" && !detail.id.startsWith("talk:") ? (
                                <IdeaDetail id={detail.id} onBack={() => setDetail(null)} onBuild={() => { setBuildFrom({ kind: "idea", id: detail.id }); setSheet("build"); }} onTalk={(id) => setDetail({ kind: "talk", id })} say={say} />
                            ) : detail.kind === "post" ? (
                                <PostDetail id={detail.id} onBack={() => setDetail(null)} onBuild={() => { setBuildFrom({ kind: "post", id: detail.id }); setSheet("build"); }} />
                            ) : (
                                <TalkDetail id={detail.id.replace(/^talk:/, "")} onBack={() => setDetail(null)} onResume={() => setTalking(true)} />
                            )}
                        </motion.div>
                    )}
                </AnimatePresence>

                <motion.div
                    className="absolute inset-0 z-40"
                    style={{ background: isDark ? "#000" : "#1F1E1B", opacity: dim, pointerEvents: drawerOpen ? "auto" : "none" }}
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
                            onTerminal={() => go.terminal(current.workspace.id)}
                            onPR={() => go.pr(current.workspace.id)}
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
                        <TerminalSheet machine={termFor} onClose={() => setSheet(null)} />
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
                            project={newProject}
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
                        <SettingsSheet onClose={() => setSheet(null)} />
                    </SheetShell>
                )}
                {sheet === "machines" && (
                    <SheetShell key="machines" onClose={() => setSheet(null)}>
                        <MachinesSheet onClose={() => setSheet(null)} />
                    </SheetShell>
                )}
                {sheet === "build" && buildFrom && (
                    <SheetShell key="build" onClose={() => setSheet(null)} tall>
                        <BuildSheet
                            from={buildFrom}
                            onClose={() => setSheet(null)}
                            onMade={(w) => {
                                setSheet(null);
                                openChat(w.chats[0].id);
                                say("Started. Asks keeps a note of it.");
                            }}
                        />
                    </SheetShell>
                )}
                {sheet === "pr" && prWorkspace && (
                    <SheetShell key="pr" onClose={() => setSheet(null)}>
                        <PRSheet
                            workspace={prWorkspace}
                            onClose={() => setSheet(null)}
                            onMerged={(id) => {
                                setSheet(null);
                                setCelebrate(id);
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
                                if (what === "terminal" && current) go.terminal(current.workspace.id);
                                else if (what === "changes") setSheet("changes");
                                else {
                                    window.dispatchEvent(new CustomEvent("d5-attach", { detail: what }));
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
                            go.terminal(menuFor);
                        }}
                        onPR={() => {
                            setMenuFor(null);
                            go.pr(menuFor);
                        }}
                    />
                )}
            </AnimatePresence>

            <AnimatePresence>{command && <CommandOverlay key="command" go={go} chatId={page === "chat" ? chatId : undefined} onClose={() => setCommand(false)} />}</AnimatePresence>
            <AnimatePresence>
                {talking && (
                    <TalkScreen
                        key="talk"
                        onEnd={(idea) => {
                            setTalking(false);
                            if (idea) {
                                go.idea(idea.id);
                                say("Saved one idea from your talk");
                            }
                        }}
                    />
                )}
            </AnimatePresence>
            <AnimatePresence>
                {celebrate && (
                    <Celebration
                        key="merged"
                        workspaceId={celebrate}
                        onArchive={() => {
                            phone.archive(celebrate);
                            setCelebrate(null);
                            go.page("home");
                        }}
                        onKeep={() => setCelebrate(null)}
                    />
                )}
            </AnimatePresence>

            <UndoToast />
            <AnimatePresence>
                {toast && (
                    <motion.div
                        key={toast}
                        className="absolute inset-x-4 z-[95] flex min-h-[48px] items-center gap-3 rounded-[16px] px-4 text-[14.5px]"
                        style={{ bottom: SAFE_BOTTOM + 10, background: C.toast, color: C.toastInk, boxShadow: "0 12px 30px rgba(0,0,0,0.25)" }}
                        initial={{ y: 80, opacity: 0 }}
                        animate={{ y: 0, opacity: 1 }}
                        exit={{ y: 80, opacity: 0 }}
                        transition={spring}
                    >
                        <CircleCheck size={17} className="shrink-0" color={C.toastAction} />
                        <span className="min-w-0 flex-1">{toast}</span>
                    </motion.div>
                )}
            </AnimatePresence>
        </div>
    );
}

// The command bar -----------------------------------------------------------------------------------------------------

type Cmd = { id: string; group: "Actions" | "Workspaces" | "Chats" | "Ideas" | "Places" | "Recent" | "Suggested"; title: string; sub?: string; icon: React.ReactNode; run: () => void; tone?: "merge" | "accent" };

/** Every command the bar knows, for the state of the moment. */
function useCommands(go: Go, chatId?: string): { all: Cmd[]; recent: Cmd[]; suggested: Cmd[] } {
    const phone = usePhone();
    return useMemo(() => {
        const actions: Cmd[] = [];
        for (const w of phone.active) {
            if (w.stage === "ready-to-merge") actions.push({ id: `merge-${w.id}`, group: "Actions", title: `Merge ${w.name}`, sub: `PR #${w.pr} · checks passed`, icon: <GitMerge size={17} />, run: () => go.pr(w.id), tone: "merge" });
            if (w.stage === "ready-for-pr")
                actions.push({
                    id: `pr-${w.id}`,
                    group: "Actions",
                    title: `Create PR for ${w.name}`,
                    sub: `+${count(w.added)} −${count(w.removed)} · ${w.branch}`,
                    icon: <GitPullRequest size={17} />,
                    run: () => {
                        phone.createPR(w.id);
                        go.chat(w.chats[0].id);
                    },
                    tone: "accent",
                });
            if (w.stage === "in-review" && w.pr) actions.push({ id: `view-${w.id}`, group: "Actions", title: `View PR #${w.pr} of ${w.name}`, sub: w.checks === "running" ? "Checks running" : "In review", icon: <GitPullRequest size={17} />, run: () => go.pr(w.id) });
        }
        actions.push({ id: "talk", group: "Actions", title: "Talk", sub: "Think out loud with Bastion, save ideas", icon: <AudioLines size={17} />, run: go.talk, tone: "accent" });
        for (const p of projects) actions.push({ id: `new-${p.id}`, group: "Actions", title: `New workspace in ${p.name}…`, sub: p.repo, icon: <SquarePen size={17} />, run: () => go.newWorkspace(p.id) });
        for (const w of phone.active) actions.push({ id: `term-${w.id}`, group: "Actions", title: `Open terminal of ${w.name}`, sub: machines[w.machine].name, icon: <SquareTerminal size={17} />, run: () => go.terminal(w.id) });
        for (const w of phone.active.filter((w) => w.state === "unread")) actions.push({ id: `read-${w.id}`, group: "Actions", title: `Mark ${w.name} as read`, icon: <MailOpen size={17} />, run: () => phone.markRead(w.id) });
        for (const w of phone.active.filter((w) => w.stage === "merged")) actions.push({ id: `arch-${w.id}`, group: "Actions", title: `Archive ${w.name}`, sub: "Merged", icon: <Archive size={17} />, run: () => phone.archive(w.id) });

        const places: Cmd[] = [
            { id: "p-home", group: "Places", title: "Home", sub: "Usage, today, machines", icon: <House size={17} />, run: () => go.page("home") },
            { id: "p-needs", group: "Places", title: "Needs you", sub: `${phone.needsYou.length} waiting`, icon: <Hand size={17} />, run: () => go.page("needs") },
            { id: "p-ideas", group: "Places", title: "Ideas", sub: `${phone.ideas.length} ideas · Talks · Asks`, icon: <Lightbulb size={17} />, run: () => go.page("ideas") },
            { id: "p-settings", group: "Places", title: "Settings", sub: "Accounts, voice, network, notifications", icon: <Settings size={17} />, run: () => go.sheet("settings") },
            { id: "p-machines", group: "Places", title: "Machines", sub: "Home Mac, Work Mac", icon: <Monitor size={17} />, run: () => go.sheet("machines") },
        ];
        const spaces: Cmd[] = phone.active.map((w) => ({ id: `w-${w.id}`, group: "Workspaces", title: w.name, sub: w.branch, icon: <ProjectBadge project={w.project} size={22} state={w.state} />, run: () => go.chat((w.chats.find((c) => c.state === w.state) ?? w.chats[0]).id) }));
        const chats: Cmd[] = phone.active.flatMap((w) => (w.chats.length > 1 ? w.chats.map((c) => ({ id: `c-${c.id}`, group: "Chats" as const, title: c.title, sub: w.name, icon: <StateDot state={c.state} size={8} />, run: () => go.chat(c.id) })) : []));
        const ideaCmds: Cmd[] = [
            ...phone.ideas.map((i) => ({ id: `i-${i.id}`, group: "Ideas" as const, title: i.title, sub: i.summary || i.body.split("\n")[0], icon: <Lightbulb size={16} />, run: () => go.idea(i.id) })),
            ...xPosts.map((p) => ({ id: `x-${p.id}`, group: "Ideas" as const, title: p.text.split("\n")[0], sub: `${p.name} on X`, icon: <XMark size={14} />, run: () => go.post(p.id) })),
        ];

        const here = chatId ? phone.chatOf(chatId)?.workspace : undefined;
        const recent: Cmd[] = [
            ...(here ? here.chats.filter((c) => c.id !== chatId).map((c) => ({ id: `r-${c.id}`, group: "Recent" as const, title: c.title, sub: here.name, icon: <StateDot state={c.state} size={8} />, run: () => go.chat(c.id) })) : []),
            ...phone.active
                .filter((w) => w.id !== here?.id)
                .slice(0, 3)
                .map((w) => ({ id: `r-${w.id}`, group: "Recent" as const, title: w.name, sub: w.detail, icon: <ProjectBadge project={w.project} size={22} state={w.state} />, run: () => go.chat((w.chats.find((c) => c.state === w.state) ?? w.chats[0]).id) })),
        ].slice(0, 4);
        const suggested = [...actions.filter((a) => a.tone), actions.find((a) => a.id === "new-fitfight")].filter((a): a is Cmd => !!a).map((a) => ({ ...a, group: "Suggested" as const }));
        return { all: [...actions, ...spaces, ...chats, ...ideaCmds, ...places], recent, suggested };
    }, [phone, go, chatId]);
}

const groupOrder: Cmd["group"][] = ["Actions", "Workspaces", "Chats", "Ideas", "Places"];

const escape = (w: string) => w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

/** The commands that match: every word must be found; a title that starts with the words comes first. */
function filterCommands(all: Cmd[], query: string): Cmd[] {
    const q = query.trim().toLowerCase();
    const words = q.split(/\s+/).filter(Boolean);
    const scored = all
        .map((c) => {
            const title = c.title.toLowerCase();
            const hay = `${title} ${(c.sub ?? "").toLowerCase()}`;
            // A word of the query must start a word of the command: "pr" finds "PR" and "Price", not "Approve".
            if (!words.every((w) => new RegExp(`(^|[^a-z0-9])${escape(w)}`).test(hay))) return null;
            const score = title.startsWith(q) ? 0 : title.split(/\s+/).some((t) => t.startsWith(words[0])) ? 1 : title.includes(q) ? 2 : 3;
            return { c, score };
        })
        .filter((s): s is { c: Cmd; score: number } => !!s);
    const out: Cmd[] = [];
    for (const g of groupOrder) {
        const items = scored.filter((s) => s.c.group === g).sort((a, b) => a.score - b.score);
        out.push(...items.slice(0, g === "Actions" ? 5 : 4).map((s) => s.c));
    }
    return out;
}

/** A text with the words of the query marked. */
function Hl({ text, q }: { text: string; q: string }) {
    const words = q.trim().toLowerCase().split(/\s+/).filter(Boolean);
    if (!words.length) return <>{text}</>;
    const re = new RegExp(`(?<![a-z0-9])(${words.map(escape).join("|")})`, "gi");
    return (
        <>
            {text.split(re).map((part, i) =>
                i % 2 === 1 ? (
                    <mark key={i} className="rounded-[3px] px-[1px]" style={{ background: C.mark, color: "inherit" }}>
                        {part}
                    </mark>
                ) : (
                    <span key={i}>{part}</span>
                ),
            )}
        </>
    );
}

function CommandList({ items, query, onRun, dense, emptyTitle }: { items: Cmd[]; query: string; onRun: (c: Cmd) => void; dense?: boolean; emptyTitle?: string }) {
    let last: string | null = null;
    if (!items.length)
        return (
            <div className="px-5 py-8 text-center text-[14.5px]" style={{ color: C.soft }}>
                {emptyTitle ?? `Nothing for “${query}”.`}
            </div>
        );
    return (
        <div className="flex flex-col">
            {items.map((c, i) => {
                const head = c.group !== last ? c.group : null;
                last = c.group;
                const tone = c.tone === "merge" ? C.merge : c.tone === "accent" ? C.accent : C.soft;
                return (
                    <div key={c.id}>
                        {head && (
                            <div className={`px-3 pb-1 ${i ? "pt-4" : "pt-1"} text-[12px] font-semibold uppercase tracking-[0.06em]`} style={{ color: C.faint }}>
                                {head}
                            </div>
                        )}
                        <motion.button
                            layout="position"
                            onClick={() => onRun(c)}
                            className={`flex w-full items-center gap-3 rounded-[12px] px-3 text-left ${dense ? "py-[7px]" : "py-[9px]"}`}
                            style={{ background: i === 0 && query ? C.active : undefined }}
                            data-shot={`cmd-${c.id}`}
                        >
                            <span className="flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-[9px]" style={{ background: c.group === "Actions" || c.group === "Suggested" ? (c.tone ? `${tone}1f` : C.wash) : "transparent", color: tone }}>
                                {c.icon}
                            </span>
                            <span className="min-w-0 flex-1">
                                <span className="block truncate text-[15.5px]" style={{ color: C.ink }}>
                                    <Hl text={c.title} q={query} />
                                </span>
                                {c.sub && (
                                    <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                                        <Hl text={c.sub} q={query} />
                                    </span>
                                )}
                            </span>
                            {i === 0 && query ? (
                                <span className="flex h-[24px] items-center gap-1 rounded-[7px] px-1.5 text-[11.5px]" style={{ background: C.wash, color: C.soft }}>
                                    <CornerDownLeft size={12} />
                                </span>
                            ) : null}
                        </motion.button>
                    </div>
                );
            })}
        </div>
    );
}

/** The bar over the chat, Spotlight-style: recent things before typing, everything after. */
function CommandOverlay({ go, chatId, onClose }: { go: Go; chatId?: string; onClose: () => void }) {
    const [query, setQuery] = useState("");
    const { all, recent, suggested } = useCommands(go, chatId);
    const items = query.trim() ? filterCommands(all, query) : [...suggested, ...recent];
    const withIdea: Cmd[] = query.trim().length > 3 ? [...items, { id: "save-idea", group: "Ideas", title: `Save “${query.trim()}” as an idea`, icon: <Plus size={16} />, run: () => go.saveIdea(query.trim()) }] : items;
    useEffect(() => {
        const onKey = (e: KeyboardEvent) => e.key === "Escape" && onClose();
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [onClose]);
    return (
        <div className="absolute inset-0 z-[85]">
            <motion.div className="absolute inset-0" style={{ background: C.veil, backdropFilter: "blur(14px) saturate(1.1)", WebkitBackdropFilter: "blur(14px)" }} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose} data-shot="command-scrim" />
            <motion.div
                className="absolute inset-x-3 flex flex-col overflow-hidden rounded-[24px]"
                style={{ top: SAFE_TOP - 4, maxHeight: `calc(100% - ${SAFE_TOP + 300}px)`, minHeight: 0, background: C.card, boxShadow: `0 0 0 1px ${C.line}, ${shadow(0.22, 50, 20)}` }}
                initial={{ y: -40, opacity: 0, scale: 0.97 }}
                animate={{ y: 0, opacity: 1, scale: 1 }}
                exit={{ y: -30, opacity: 0, scale: 0.98 }}
                transition={spring}
                data-shot="command"
            >
                <label className="flex h-[54px] shrink-0 items-center gap-2.5 border-b px-4" style={{ borderColor: C.line }}>
                    <Search size={19} color={C.accent} strokeWidth={2.2} />
                    <input
                        autoFocus
                        value={query}
                        onChange={(e) => setQuery(e.target.value)}
                        onKeyDown={(e) => {
                            if (e.key === "Enter" && withIdea[0]) {
                                withIdea[0].run();
                                onClose();
                            }
                        }}
                        placeholder="Search or run a command"
                        className="min-w-0 flex-1 bg-transparent text-[17px] outline-none placeholder:text-[var(--d5-ph)]"
                        data-shot="command-input"
                    />
                    <button onClick={onClose} className="text-[15px] font-medium" style={{ color: C.accent }} data-shot="command-cancel">
                        Cancel
                    </button>
                </label>
                <div className="overflow-y-auto px-2 py-2" style={{ scrollbarWidth: "none" }}>
                    <CommandList
                        items={withIdea}
                        query={query}
                        onRun={(c) => {
                            c.run();
                            onClose();
                        }}
                    />
                </div>
                {!query && (
                    <div className="flex shrink-0 items-center gap-2 border-t px-4 py-2.5 text-[12.5px]" style={{ borderColor: C.line, color: C.faint }}>
                        <Sparkles size={13} />
                        Try “merge”, “talk”, “terminal ide” or a workspace's name
                    </div>
                )}
            </motion.div>
        </div>
    );
}

// The drawer ---------------------------------------------------------------------------------------------------------

function Drawer({ currentChat, page, go, onMenu, drawerOpen }: { currentChat: string; page: Page; go: Go; onMenu: (id: string) => void; drawerOpen: boolean }) {
    const phone = usePhone();
    const [query, setQuery] = useState("");
    const [showArchived, setShowArchived] = useState(false);
    const archivedRef = useRef<HTMLDivElement>(null);
    const { all } = useCommands(go, currentChat);
    useEffect(() => {
        if (!showArchived) return;
        const timer = setTimeout(() => {
            archivedRef.current?.scrollIntoView({ block: "end", behavior: "smooth" });
        }, 260);
        return () => clearTimeout(timer);
    }, [showArchived]);
    // A closed drawer forgets what was typed, so it opens on the list.
    useEffect(() => {
        if (!drawerOpen) setQuery("");
    }, [drawerOpen]);
    const typed = query.trim().length > 0;
    const results = typed ? filterCommands(all, query) : [];
    const pinned = phone.active.filter((w) => w.pinned);
    const rest = phone.active.filter((w) => !w.pinned);
    const readyToMerge = phone.active.filter((w) => w.stage === "ready-to-merge").length;
    const pendingIdeas = phone.ideas.filter((i) => i.pending).length;
    const online = (Object.keys(machines) as MachineId[]).filter((id) => machines[id].online);
    const run = (c: Cmd) => {
        c.run();
        setQuery("");
    };

    return (
        <div className="flex h-full flex-col" style={{ paddingTop: SAFE_TOP }}>
            <div className="px-3 pb-2 pt-1">
                <label className="flex h-[46px] items-center gap-2.5 rounded-[14px] px-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${typed ? C.accent : C.line}, ${shadow(0.05, 10, 2)}` }}>
                    <Search size={18} color={typed ? C.accent : C.soft} strokeWidth={2.1} />
                    <input
                        value={query}
                        onChange={(e) => setQuery(e.target.value)}
                        onKeyDown={(e) => e.key === "Enter" && results[0] && run(results[0])}
                        placeholder="Search or run a command"
                        className="min-w-0 flex-1 bg-transparent text-[16.5px] outline-none placeholder:text-[var(--d5-ph)]"
                        data-shot="drawer-search"
                    />
                    {query ? (
                        <button onClick={() => setQuery("")} className="flex h-[22px] w-[22px] items-center justify-center rounded-full" style={{ background: C.wash }} aria-label="Clear">
                            <X size={13} color={C.soft} strokeWidth={2.4} />
                        </button>
                    ) : (
                        <span className="flex h-[22px] items-center rounded-[6px] px-1.5 text-[12px] font-semibold" style={{ background: C.wash, color: C.faint, fontFamily: mono }}>
                            /
                        </span>
                    )}
                </label>
            </div>

            <div className="flex-1 overflow-y-auto overscroll-contain pb-4" style={{ scrollbarWidth: "none" }}>
                <AnimatePresence mode="wait" initial={false}>
                    {typed ? (
                        <motion.div key="results" className="px-1.5 pt-1" initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} transition={{ duration: 0.16 }} data-shot="drawer-results">
                            <CommandList
                                items={query.trim().length > 3 ? [...results, { id: "save-idea", group: "Ideas", title: `Save “${query.trim()}” as an idea`, icon: <Plus size={16} />, run: () => go.saveIdea(query.trim()) }] : results}
                                query={query}
                                onRun={run}
                                dense
                            />
                        </motion.div>
                    ) : (
                        <motion.div key="list" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.14 }}>
                            <div className="flex flex-col px-2 pb-1">
                                <DrawerAction icon={<House size={19} strokeWidth={1.8} />} label="Home" active={page === "home"} onClick={() => go.page("home")} shot="drawer-home" />
                                <DrawerAction icon={<Hand size={19} strokeWidth={1.8} />} label="Needs you" active={page === "needs"} onClick={() => go.page("needs")} shot="drawer-needs" badge={phone.needsYou.length + readyToMerge || undefined} />
                                <DrawerAction icon={<Lightbulb size={19} strokeWidth={1.8} />} label="Ideas" active={page === "ideas"} onClick={() => go.page("ideas")} shot="drawer-ideas" note={pendingIdeas ? `${pendingIdeas} not sent` : undefined} />
                                <DrawerAction icon={<SquarePen size={19} strokeWidth={1.8} />} label="New workspace" onClick={() => go.newWorkspace()} shot="drawer-new" />
                            </div>

                            {pinned.length > 0 && <Section title="Pinned" />}
                            {pinned.map((w) => (
                                <WorkspaceItem key={w.id} workspace={w} currentChat={currentChat} page={page} onChat={go.chat} onMenu={onMenu} />
                            ))}
                            {groups.map((g) => {
                                const items = rest.filter((w) => w.group === g.id);
                                if (!items.length) return null;
                                return (
                                    <div key={g.id}>
                                        <Section title={g.label} />
                                        {items.map((w) => (
                                            <WorkspaceItem key={w.id} workspace={w} currentChat={currentChat} page={page} onChat={go.chat} onMenu={onMenu} />
                                        ))}
                                    </div>
                                );
                            })}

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
                        </motion.div>
                    )}
                </AnimatePresence>
            </div>

            <div className="mx-3 border-t" style={{ borderColor: C.line, marginBottom: SAFE_BOTTOM - 10 }}>
                <button onClick={() => go.sheet("machines")} className="flex h-[40px] w-full items-center gap-2.5 px-2 text-left" data-shot="drawer-machines">
                    <Monitor size={16} color={C.soft} strokeWidth={1.9} />
                    <span className="flex-1 text-[13.5px]" style={{ color: C.soft }}>
                        {online.length} Macs online
                    </span>
                    <span className="flex gap-1">
                        {online.map((id) => (
                            <span key={id} className="h-[7px] w-[7px] rounded-full" style={{ background: machines[id].color }} />
                        ))}
                    </span>
                    <ChevronRight size={15} color={C.faint} />
                </button>
                <button onClick={() => go.sheet("settings")} className="flex w-full items-center gap-3 px-2 pb-2 pt-1 text-left" data-shot="drawer-account">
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
        </div>
    );
}

function DrawerAction({ icon, label, active, onClick, shot, badge, note }: { icon: React.ReactNode; label: string; active?: boolean; onClick: () => void; shot: string; badge?: number; note?: string }) {
    return (
        <button onClick={onClick} className="flex h-[44px] items-center gap-3 rounded-[12px] px-3 text-left" style={{ background: active ? C.active : undefined }} data-shot={shot}>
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

/** Where a workspace is on its way to main, as a small pill. */
function StageChip({ stage, pr, small }: { stage: Stage; pr?: number; small?: boolean }) {
    const color = stageColor[stage];
    const label = stage === "in-review" || stage === "ready-to-merge" ? (pr ? `#${pr} · ${stageLabel[stage]}` : stageLabel[stage]) : stageLabel[stage];
    return (
        <span className={`inline-flex shrink-0 items-center gap-1 rounded-full font-medium ${small ? "h-[18px] px-1.5 text-[11px]" : "h-[20px] px-2 text-[11.5px]"}`} style={{ background: `${color}1c`, color }}>
            {stage === "merged" ? <GitMerge size={small ? 10 : 11} strokeWidth={2.4} /> : stage === "building" ? <Hammer size={small ? 10 : 11} strokeWidth={2.4} /> : <GitPullRequest size={small ? 10 : 11} strokeWidth={2.4} />}
            {label}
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
    const showStage = w.stage !== "building";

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
                    style={{ background: holds ? C.active : C.drawer }}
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
                        <div className="flex min-w-0 items-center gap-1.5 text-[13px]" style={{ color: w.state === "needs-you" ? dot["needs-you"] : w.state === "failed" ? dot.failed : C.soft }}>
                            {showStage && <StageChip stage={w.stage} small />}
                            <span className="truncate">{w.state === "working" ? <Shimmer text={w.detail} /> : w.detail}</span>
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
                                    <button key={c.id} onClick={() => onChat(c.id)} className="flex h-[38px] items-center gap-2.5 rounded-[10px] px-2.5 text-left" style={{ background: on ? C.active : undefined }} data-shot={`chat-${c.id}`}>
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
        { id: "pin", label: w.pinned ? "Unpin" : "Pin", icon: <>{w.pinned ? <PinOff size={18} /> : <Pin size={18} />}</>, run: () => phone.togglePin(w.id) },
        { id: "read", label: "Mark as read", icon: <MailOpen size={18} />, run: () => phone.markRead(w.id), off: !hasUnread },
        ...(w.stage === "ready-for-pr"
            ? [{ id: "create-pr", label: "Create pull request", icon: <GitPullRequest size={18} />, run: () => phone.createPR(w.id) }]
            : w.stage === "ready-to-merge" || w.stage === "in-review"
              ? [{ id: "pr", label: w.stage === "ready-to-merge" ? `Merge PR #${w.pr}` : `View PR #${w.pr}`, icon: w.stage === "ready-to-merge" ? <GitMerge size={18} /> : <GitPullRequest size={18} />, run: onPR, keep: true }]
              : []),
        { id: "terminal", label: "Open terminal", icon: <SquareTerminal size={18} />, run: onTerminal, keep: true },
        { id: "archive", label: "Archive", icon: <Archive size={18} />, run: () => phone.archive(w.id), danger: true },
    ] as { id: string; label: string; icon: React.ReactNode; run: () => void; off?: boolean; danger?: boolean; keep?: boolean }[];
    return (
        <motion.div className="absolute inset-0 z-[80] flex flex-col justify-center px-5" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose}>
            <div className="absolute inset-0" style={{ background: C.veil, backdropFilter: "blur(18px) saturate(1.2)", WebkitBackdropFilter: "blur(18px)" }} />
            <motion.div className="relative" initial={{ scale: 0.94, y: 8 }} animate={{ scale: 1, y: 0 }} exit={{ scale: 0.96, opacity: 0 }} transition={spring} onClick={(e) => e.stopPropagation()}>
                <div className="rounded-[18px] p-4" style={{ background: C.card, boxShadow: shadow(0.18, 50, 18) }}>
                    <div className="flex items-center gap-3">
                        <ProjectBadge project={w.project} size={38} state={w.state} />
                        <div className="min-w-0 flex-1">
                            <div className="truncate text-[17px] font-semibold">{w.name}</div>
                            <div className="flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft, fontFamily: mono }}>
                                <GitBranch size={12} />
                                <span className="truncate">{w.branch}</span>
                            </div>
                        </div>
                        <StageChip stage={w.stage} pr={w.pr} />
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
                    </div>
                </div>
                <div className="mt-2.5 w-[260px] overflow-hidden rounded-[14px]" style={{ background: C.menu, boxShadow: shadow(0.18, 50, 18) }}>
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
                    className="absolute inset-x-4 z-[96] flex h-[50px] items-center gap-3 rounded-[16px] pl-4 pr-2"
                    style={{ bottom: SAFE_BOTTOM + 10, background: C.toast, color: C.toastInk, boxShadow: "0 12px 30px rgba(0,0,0,0.25)" }}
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

// The chat -----------------------------------------------------------------------------------------------------------

type Slash = { cmd: string; label: string; hint: string; icon: React.ReactNode; off?: boolean; run: () => void };

function ChatView({ chatId, onMenu, onSheet, onSearch, onNewChat, go }: { chatId: string; onMenu: () => void; onSheet: (s: Sheet) => void; onSearch: () => void; onNewChat: () => void; go: Go }) {
    const phone = usePhone();
    const found = phone.chatOf(chatId);
    const blocks = phone.blocks(chatId);
    const scroller = useRef<HTMLDivElement>(null);
    const waiting = [...blocks].reverse().find((b): b is Extract<Block, { kind: "approval" }> => b.kind === "approval" && b.approval.status === "waiting");

    useEffect(() => {
        const el = scroller.current;
        if (el) {
            el.scrollTo({ top: el.scrollHeight, behavior: blocks.length > 3 ? "smooth" : "auto" });
        }
    }, [blocks.length, chatId, waiting?.id]);

    // Pull the title (or the top of the chat) down to open the command bar, as Spotlight opens on the home screen.
    const pull = useMotionValue(0);
    const [armed, setArmed] = useState(false);
    const pulled = useRef(false);
    const startPull = (e: React.PointerEvent, fromScroller: boolean) => {
        if (fromScroller && (scroller.current?.scrollTop ?? 0) > 2) return;
        if ((e.target as HTMLElement).closest("[data-nopull]")) return;
        const start = { x: e.clientX, y: e.clientY };
        pulled.current = false;
        const move = (ev: PointerEvent) => {
            const dy = ev.clientY - start.y;
            const dx = ev.clientX - start.x;
            if (dy > 8 && dy > Math.abs(dx) * 1.2) {
                if (!pulled.current) {
                    document.body.style.userSelect = "none";
                    window.getSelection()?.removeAllRanges();
                }
                pulled.current = true;
                const v = Math.min(120, dy * 0.6);
                pull.set(v);
                setArmed(v > 54);
            }
        };
        const up = () => {
            window.removeEventListener("pointermove", move);
            window.removeEventListener("pointerup", up);
            document.body.style.userSelect = "";
            if (pull.get() > 54) onSearch();
            animate(pull, 0, spring);
            setArmed(false);
            setTimeout(() => (pulled.current = false), 30);
        };
        window.addEventListener("pointermove", move);
        window.addEventListener("pointerup", up);
    };
    const pillY = useTransform(pull, [0, 120], [-44, 40]);
    const pillOpacity = useTransform(pull, [0, 30, 60], [0, 0.6, 1]);
    const contentY = useTransform(pull, [0, 120], [0, 50]);

    if (!found) return null;
    const { workspace: w, chat } = found;
    const showStage = w.stage !== "building";
    const slash: Slash[] = [
        w.stage === "ready-for-pr"
            ? { cmd: "/pr", label: "Create a pull request", hint: `+${count(w.added)} −${count(w.removed)} · ${w.branch} → main`, icon: <GitPullRequest size={16} />, run: () => phone.createPR(w.id) }
            : w.stage === "building"
              ? { cmd: "/pr", label: "Ask for a pull request", hint: "The agent opens it when the work is ready", icon: <GitPullRequest size={16} />, run: () => phone.send(chatId, "Open a pull request when the work is ready.") }
              : w.stage === "merged"
                ? { cmd: "/pr", label: `PR #${w.pr ?? ""} is merged`, hint: "Nothing left to open", icon: <GitPullRequest size={16} />, off: true, run: () => {} }
                : { cmd: "/pr", label: `View PR #${w.pr}`, hint: w.checks === "running" ? "Checks running" : "Checks passed", icon: <GitPullRequest size={16} />, run: () => go.pr(w.id) },
        w.stage === "ready-to-merge"
            ? { cmd: "/merge", label: `Merge PR #${w.pr}`, hint: "Squash into main", icon: <GitMerge size={16} />, run: () => go.pr(w.id) }
            : { cmd: "/merge", label: "Merge", hint: w.stage === "in-review" ? "Not yet: the checks are still running" : w.stage === "merged" ? "Already merged" : "Open a pull request first", icon: <GitMerge size={16} />, off: true, run: () => {} },
        { cmd: "/terminal", label: "Open the terminal", hint: machines[w.machine].name, icon: <SquareTerminal size={16} />, run: () => go.terminal(w.id) },
        { cmd: "/model", label: "Model and effort", hint: `${chat.model} · ${chat.effort}`, icon: <Sparkles size={16} />, run: () => onSheet("model") },
        { cmd: "/changes", label: "See the changes", hint: `+${count(w.added)} −${count(w.removed)}`, icon: <FileDiff size={16} />, run: () => onSheet("changes") },
        { cmd: "/new", label: "New chat in this workspace", hint: w.name, icon: <SquarePen size={16} />, run: onNewChat },
    ];

    return (
        <div className="relative flex h-full flex-col">
            <header className="relative z-10 flex items-end px-1.5 pb-1.5" style={{ paddingTop: SAFE_TOP - 4, background: C.bg, touchAction: "none" }} onPointerDown={(e) => startPull(e, false)} data-shot="chat-header">
                <span className="pointer-events-none absolute inset-x-0 top-full h-5" style={{ background: `linear-gradient(${C.bg}, transparent)` }} />
                <IconButton onClick={onMenu} label="Open the drawer" shot="menu">
                    <Menu size={22} strokeWidth={1.9} />
                </IconButton>
                <button onClick={() => !pulled.current && onSheet("chats")} className="flex min-w-0 flex-1 flex-col items-center px-1" data-shot="title">
                    <span className="max-w-full truncate text-[16px] font-semibold">{w.name}</span>
                    <span className="flex max-w-full items-center gap-1 text-[12.5px]" style={{ color: C.soft }}>
                        <StateDot state={chat.state} size={6} />
                        <span className="truncate">{chat.title}</span>
                        {showStage ? <StageChip stage={w.stage} pr={w.pr} small /> : w.chats.length > 1 && <span style={{ color: C.faint }}>· {w.chats.length} chats</span>}
                        <ChevronDown size={13} strokeWidth={2.2} className="shrink-0" />
                    </span>
                </button>
                <IconButton onClick={onSearch} label="Search and commands" shot="search">
                    <Search size={20} strokeWidth={2} />
                </IconButton>
                <IconButton onClick={onNewChat} label="New chat" shot="compose">
                    <SquarePen size={20} strokeWidth={1.9} />
                </IconButton>
            </header>
            <motion.div className="pointer-events-none absolute inset-x-0 z-20 flex justify-center" style={{ top: SAFE_TOP + 44, y: pillY, opacity: pillOpacity }}>
                <span className="flex h-[36px] items-center gap-2 rounded-full px-4 text-[14px] font-medium" style={{ background: armed ? C.accent : C.card, color: armed ? "#fff" : C.body, boxShadow: `0 0 0 1px ${C.line}, ${shadow(0.12, 18, 6)}` }}>
                    <Search size={15} strokeWidth={2.2} />
                    {armed ? "Release to search" : "Pull to search"}
                </span>
            </motion.div>

            <motion.div ref={scroller} className="flex-1 overflow-y-auto px-5 pb-6 pt-2" style={{ scrollbarWidth: "none", y: contentY }} onPointerDown={(e) => startPull(e, true)} data-shot="scroller">
                {blocks.length === 0 ? (
                    <NewChatHello workspace={w} />
                ) : (
                    <div className="flex flex-col gap-4">
                        {blocks.map((b) => (
                            <BlockView key={b.id} block={b} onChanges={() => onSheet("changes")} />
                        ))}
                    </div>
                )}
            </motion.div>

            <div className="relative z-10 px-3" style={{ paddingBottom: SAFE_BOTTOM - 6 }}>
                <AnimatePresence mode="popLayout">
                    {waiting ? (
                        <DockedApproval key={waiting.approval.id} chatId={chatId} approval={waiting.approval} />
                    ) : (w.stage === "ready-for-pr" || w.stage === "in-review" || w.stage === "ready-to-merge") ? (
                        <ShipBar key={`ship-${w.stage}`} workspace={w} onPR={() => go.pr(w.id)} />
                    ) : null}
                </AnimatePresence>
                <Composer chatId={chatId} model={chat.model} effort={chat.effort} working={chat.state === "working"} onPlus={() => onSheet("plus")} onModel={() => onSheet("model")} slash={slash} />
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
                    <button key={idea} onClick={() => found && phone.send(found.chat.id, idea)} className="rounded-[14px] px-4 py-3 text-left text-[15px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.body }}>
                        {idea}
                    </button>
                ))}
            </div>
            <div className="mt-4 flex items-center gap-1.5 text-[12.5px]" style={{ color: C.faint }}>
                Type <span className="rounded-[5px] px-1 font-semibold" style={{ background: C.wash, fontFamily: mono }}>/</span> for commands, or hold <Mic size={12} /> to talk
            </div>
        </div>
    );
}

function BlockView({ block: b, onChanges }: { block: Block; onChanges: () => void }) {
    const prose = "text-[16.5px] leading-[1.6]";
    const richCode = "rounded-[6px] px-[5px] py-[1px] text-[14px] bg-[var(--d5-code)]";
    const file = "d5-file underline decoration-[1.5px] underline-offset-[3px]";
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
                    <style>{`.d5-file{color:${C.accent};font-family:${mono};font-size:14px;text-decoration-color:${C.fileLine}}`}</style>
                    <Rich text={b.text} code={richCode} bold="font-semibold" file={file} />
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
                    <span className="shrink-0">{b.approval.status === "allowed" ? "You allowed" : "You denied"}</span>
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
                animation: "d5-shimmer 1.8s linear infinite",
                WebkitBackgroundClip: "text",
            }}
        >
            <style>{`@keyframes d5-shimmer{from{background-position:100% 0}to{background-position:-150% 0}}`}</style>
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
            <button onClick={() => setOpen((v) => !v)} className="min-h-[32px] py-1 text-left text-[14.5px] leading-[1.45]" style={{ color: C.soft }} data-shot="tools">
                {block.summary}
                <span className="whitespace-nowrap" style={{ color: C.faint }}>
                    {" "}
                    · {block.took}
                    <motion.span className="ml-1 inline-flex translate-y-[2px]" animate={{ rotate: open ? 90 : 0 }} transition={spring}>
                        <ChevronRight size={15} />
                    </motion.span>
                </span>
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
        <button onClick={onOpen} className="overflow-hidden rounded-[16px] text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, 0 1px 2px rgba(${C.shadow},0.04)` }} data-shot="changes">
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
                            <span className="rounded-[5px] px-1.5 text-[10.5px] font-semibold uppercase tracking-wide" style={{ background: C.addBg, color: C.add, fontFamily: "var(--font-system)" }}>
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
            layout
            className="mb-2 overflow-hidden rounded-[22px] p-3.5"
            style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, ${shadow(0.1)}` }}
            initial={{ y: 30, opacity: 0, scale: 0.98 }}
            animate={{ y: 0, opacity: 1, scale: 1 }}
            exit={{ y: 20, opacity: 0, scale: 0.98 }}
            transition={spring}
            data-shot="approval"
            data-nopan
        >
            <ApprovalBody approval={approval} onAnswer={(allow) => phone.answer(chatId, approval.id, allow)} />
        </motion.div>
    );
}

/** The question and its two answers: in the chat's dock and on the Needs you page. */
function ApprovalBody({ approval, onAnswer }: { approval: Approval; onAnswer: (allow: boolean) => void }) {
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
                <button onClick={() => onAnswer(false)} className="h-[42px] flex-1 rounded-[14px] text-[16px] font-medium" style={{ background: C.sunk, color: C.ink }} data-shot="deny">
                    Deny
                </button>
                <button onClick={() => onAnswer(true)} className="h-[42px] flex-[1.6] rounded-[14px] text-[16px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot="allow">
                    Allow
                </button>
            </div>
        </>
    );
}

/** The one next step to main, docked where the approval docks: Create PR, then View PR while it runs, then Merge. */
function ShipBar({ workspace: w, onPR }: { workspace: Workspace; onPR: () => void }) {
    const phone = usePhone();
    const running = w.stage === "in-review" && w.checks === "running";
    const color = stageColor[w.stage];
    const title = w.stage === "ready-for-pr" ? "Ready for a pull request" : w.stage === "ready-to-merge" ? `PR #${w.pr} is ready to merge` : running ? `PR #${w.pr} · checks running` : `PR #${w.pr} · in review`;
    const sub = w.stage === "ready-for-pr" ? `+${count(w.added)} −${count(w.removed)} · ${w.branch} → main` : w.stage === "ready-to-merge" ? "3 checks passed · the second agent has no note" : (w.review ?? "The second agent is reading the diff");
    return (
        <motion.div
            layout
            className="mb-2 flex items-center gap-3 rounded-[20px] py-2.5 pl-3 pr-2.5"
            style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, ${shadow(0.08, 24, 8)}` }}
            initial={{ y: 24, opacity: 0, scale: 0.98 }}
            animate={{ y: 0, opacity: 1, scale: 1 }}
            exit={{ y: 16, opacity: 0, scale: 0.98 }}
            transition={spring}
            data-shot="ship"
            data-nopan
        >
            <button onClick={onPR} className="flex min-w-0 flex-1 items-center gap-3 text-left" disabled={w.stage === "ready-for-pr"}>
                <span className="flex h-[34px] w-[34px] shrink-0 items-center justify-center rounded-[10px]" style={{ background: `${color}1f`, color }}>
                    {running ? (
                        <motion.span animate={{ rotate: 360 }} transition={{ repeat: Infinity, duration: 1, ease: "linear" }} className="flex">
                            <LoaderCircle size={18} />
                        </motion.span>
                    ) : w.stage === "ready-to-merge" ? (
                        <GitMerge size={18} />
                    ) : (
                        <GitPullRequest size={18} />
                    )}
                </span>
                <span className="min-w-0 flex-1">
                    <span className="block truncate text-[15px] font-semibold">{title}</span>
                    <span className="block truncate text-[12.5px]" style={{ color: C.soft, fontFamily: w.stage === "ready-for-pr" ? mono : undefined }}>
                        {sub}
                    </span>
                </span>
            </button>
            {w.stage === "ready-for-pr" ? (
                <button onClick={() => phone.createPR(w.id)} className="h-[38px] shrink-0 rounded-[12px] px-3.5 text-[15px] font-semibold text-white" style={{ background: C.accent }} data-shot="create-pr">
                    Create PR
                </button>
            ) : w.stage === "ready-to-merge" ? (
                <button onClick={onPR} className="flex h-[38px] shrink-0 items-center gap-1.5 rounded-[12px] px-3.5 text-[15px] font-semibold text-white" style={{ background: C.merge }} data-shot="merge">
                    <GitMerge size={16} />
                    Merge
                </button>
            ) : (
                <button onClick={onPR} className="h-[38px] shrink-0 rounded-[12px] px-3.5 text-[15px] font-medium" style={{ background: C.sunk, color: C.ink }} data-shot="view-pr">
                    View PR
                </button>
            )}
        </motion.div>
    );
}

const spoken = "Run the scoring tests again and tell me what fails".split(" ");

function Composer({ chatId, model, effort, working, onPlus, onModel, slash }: { chatId: string; model: string; effort: string; working: boolean; onPlus: () => void; onModel: () => void; slash: Slash[] }) {
    const phone = usePhone();
    const [text, setText] = useState("");
    const [attached, setAttached] = useState<string[]>([]);
    const ref = useRef<HTMLTextAreaElement>(null);

    useEffect(() => {
        const onAttach = (e: Event) => setAttached((list) => [...list, (e as CustomEvent<string>).detail === "photo" ? "IMG_2041.jpg" : (e as CustomEvent<string>).detail === "camera" ? "Photo.jpg" : "standings.csv"]);
        window.addEventListener("d5-attach", onAttach);
        return () => window.removeEventListener("d5-attach", onAttach);
    }, []);
    useEffect(() => {
        const el = ref.current;
        if (!el) return;
        el.style.height = "0px";
        el.style.height = `${Math.min(120, el.scrollHeight)}px`;
    }, [text]);

    // Slash commands: "/" alone lists them all, "/me" narrows to /merge.
    const word = text.startsWith("/") && !text.includes(" ") ? text.toLowerCase() : null;
    const matches = word !== null ? slash.filter((s) => s.cmd.startsWith(word)) : [];
    const runSlash = (s: Slash) => {
        if (s.off) return;
        s.run();
        setText("");
    };

    // Hold to talk: the words come while the mic is held; letting go sends them, moving away cancels.
    const [listening, setListening] = useState(false);
    const [heard, setHeard] = useState(0);
    const [cancel, setCancel] = useState(false);
    const [hint, setHint] = useState(false);
    const heardRef = useRef(0);
    const startListen = (e: React.PointerEvent) => {
        e.preventDefault();
        const start = { x: e.clientX, y: e.clientY, at: Date.now() };
        heardRef.current = 0;
        setHeard(0);
        setCancel(false);
        setListening(true);
        let gone = false;
        const timer = setInterval(() => {
            heardRef.current = Math.min(spoken.length, heardRef.current + 1);
            setHeard(heardRef.current);
        }, 150);
        const move = (ev: PointerEvent) => {
            gone = Math.hypot(ev.clientX - start.x, ev.clientY - start.y) > 90;
            setCancel(gone);
        };
        const up = () => {
            clearInterval(timer);
            window.removeEventListener("pointermove", move);
            window.removeEventListener("pointerup", up);
            setListening(false);
            if (Date.now() - start.at < 350) {
                setHint(true);
                setTimeout(() => setHint(false), 1600);
                return;
            }
            if (!gone && heardRef.current > 0) phone.send(chatId, spoken.slice(0, heardRef.current).join(" "));
        };
        window.addEventListener("pointermove", move);
        window.addEventListener("pointerup", up);
    };

    const canSend = text.trim().length > 0 || attached.length > 0;
    const send = () => {
        if (word !== null) {
            const first = matches.find((s) => !s.off);
            if (first) runSlash(first);
            return;
        }
        if (!canSend) return;
        const extra = attached.length ? ` (${attached.join(", ")})` : "";
        phone.send(chatId, (text.trim() || "Look at this") + extra);
        setText("");
        setAttached([]);
    };

    return (
        <div className="relative" data-nopan>
            <AnimatePresence>
                {matches.length > 0 && (
                    <motion.div
                        className="absolute inset-x-0 bottom-full mb-2 overflow-hidden rounded-[20px] py-1.5"
                        style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, ${shadow(0.14, 30, 10)}` }}
                        initial={{ opacity: 0, y: 10, scale: 0.98 }}
                        animate={{ opacity: 1, y: 0, scale: 1 }}
                        exit={{ opacity: 0, y: 8 }}
                        transition={spring}
                        data-shot="slash-menu"
                    >
                        {matches.map((s, i) => (
                            <button key={s.cmd} onClick={() => runSlash(s)} disabled={s.off} className="flex w-full items-center gap-3 px-3 py-2 text-left disabled:cursor-default" style={{ opacity: s.off ? 0.5 : 1, background: i === 0 && !s.off ? C.active : undefined }} data-shot={`slash-${s.cmd.slice(1)}`}>
                                <span className="flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-[9px]" style={{ background: C.wash, color: C.ink }}>
                                    {s.icon}
                                </span>
                                <span className="min-w-0 flex-1">
                                    <span className="flex items-baseline gap-2">
                                        <span className="text-[14.5px] font-semibold" style={{ fontFamily: mono, color: C.accent }}>
                                            {s.cmd}
                                        </span>
                                        <span className="truncate text-[15px]" style={{ color: C.ink }}>
                                            {s.label}
                                        </span>
                                    </span>
                                    <span className="block truncate text-[12.5px]" style={{ color: C.soft }}>
                                        {s.hint}
                                    </span>
                                </span>
                            </button>
                        ))}
                    </motion.div>
                )}
                {hint && (
                    <motion.div key="hint" className="absolute bottom-full right-2 mb-2 rounded-[12px] px-3 py-2 text-[13.5px]" style={{ background: C.toast, color: C.toastInk }} initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }}>
                        Hold the mic to talk
                    </motion.div>
                )}
            </AnimatePresence>

            <div className="rounded-[26px] px-3 pb-2.5 pt-3" style={{ background: C.card, boxShadow: `0 0 0 1px ${listening ? C.accent : C.line}, 0 4px 18px rgba(${C.shadow},0.07)` }}>
                {attached.length > 0 && !listening && (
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
                {listening ? (
                    <div className="min-h-[24px] px-1.5" data-shot="listening">
                        <div className="text-[17px] leading-[1.4]" style={{ color: cancel ? C.faint : C.ink }}>
                            {heard ? spoken.slice(0, heard).join(" ") : <span style={{ color: C.faint }}>Listening…</span>}
                            <motion.span className="ml-[2px] inline-block h-[1.05em] w-[2px] translate-y-[3px]" style={{ background: C.accent }} animate={{ opacity: [1, 0, 1] }} transition={{ repeat: Infinity, duration: 0.9 }} />
                        </div>
                    </div>
                ) : (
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
                        placeholder="Reply, or type / for commands"
                        className="block w-full resize-none bg-transparent px-1.5 text-[17px] leading-[1.4] outline-none placeholder:text-[var(--d5-ph)]"
                        style={{ color: C.ink, fontFamily: word !== null ? mono : undefined }}
                        data-shot="input"
                    />
                )}
                <div className="mt-2.5 flex items-center gap-2">
                    {listening ? (
                        <>
                            <Waveform active={!cancel} />
                            <span className="ml-1 text-[13px] font-medium" style={{ color: cancel ? C.del : C.soft }}>
                                {cancel ? "Let go to cancel" : "Let go to send"}
                            </span>
                        </>
                    ) : (
                        <>
                            <button onClick={onPlus} className="flex h-[34px] w-[34px] items-center justify-center rounded-full" style={{ boxShadow: `0 0 0 1px ${C.lineStrong}`, color: C.ink }} aria-label="Add" data-shot="plus">
                                <Plus size={19} strokeWidth={2} />
                            </button>
                            <button onClick={onModel} className="flex h-[34px] items-center gap-1 rounded-full px-3 text-[14px]" style={{ color: C.body }} data-shot="model">
                                <span className="font-medium">{model}</span>
                                <span style={{ color: C.faint }}>· {effort}</span>
                                <ChevronDown size={14} color={C.soft} />
                            </button>
                        </>
                    )}
                    <span className="flex-1" />
                    {canSend || word !== null ? (
                        <motion.button onClick={send} animate={{ background: canSend ? C.accent : C.sendOff }} className="flex h-[34px] w-[34px] items-center justify-center rounded-full" aria-label="Send" data-shot="send">
                            <ArrowUp size={19} strokeWidth={2.4} color="#fff" />
                        </motion.button>
                    ) : working ? (
                        <motion.button initial={{ scale: 0.7 }} animate={{ scale: 1 }} onClick={() => phone.stop(chatId)} className="flex h-[34px] w-[34px] items-center justify-center rounded-full" style={{ background: C.primary }} aria-label="Stop" data-shot="stop">
                            <Square size={12} fill={C.onPrimary} color={C.onPrimary} />
                        </motion.button>
                    ) : (
                        <span className="relative flex h-[34px] w-[34px] items-center justify-center">
                            {listening && <motion.span className="absolute inset-[-10px] rounded-full" style={{ background: cancel ? C.delBg : C.accentSoft }} animate={{ scale: [1, 1.18, 1] }} transition={{ repeat: Infinity, duration: 1.1 }} />}
                            <motion.button
                                onPointerDown={startListen}
                                onContextMenu={(e) => e.preventDefault()}
                                animate={{ scale: listening ? 1.25 : 1, background: listening ? (cancel ? C.del : C.accent) : C.wash }}
                                transition={spring}
                                className="relative flex h-[34px] w-[34px] touch-none select-none items-center justify-center rounded-full"
                                aria-label="Hold to talk"
                                data-shot="mic"
                            >
                                {cancel ? <MicOff size={17} color="#fff" /> : <Mic size={17} color={listening ? "#fff" : C.ink} strokeWidth={2.1} />}
                            </motion.button>
                        </span>
                    )}
                </div>
            </div>
        </div>
    );
}

/** A voice that moves: bars that rise and fall, out of step. */
function Waveform({ active, bars = 22, height = 26, color }: { active: boolean; bars?: number; height?: number; color?: string }) {
    return (
        <span className="flex items-center gap-[3px]" style={{ height }}>
            {Array.from({ length: bars }, (_, i) => {
                const a = 0.25 + 0.75 * Math.abs(Math.sin(i * 1.7));
                const b = 0.2 + 0.8 * Math.abs(Math.cos(i * 0.9 + 1));
                return (
                    <motion.span
                        key={i}
                        className="w-[3px] rounded-full"
                        style={{ background: color ?? C.accent, height }}
                        animate={active ? { scaleY: [a, b, a * 0.6, b * 0.9, a] } : { scaleY: 0.15 }}
                        transition={active ? { repeat: Infinity, duration: 1.1 + (i % 5) * 0.13, ease: "easeInOut" } : { duration: 0.2 }}
                    />
                );
            })}
        </span>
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
                <Archive size={30} color={C.faint} />
                <div className="mt-3 text-[26px]" style={{ fontFamily: serif }}>
                    This chat was archived
                </div>
                <p className="mt-2 text-[15px]" style={{ color: C.soft }}>
                    Find it again under Archived, at the end of the drawer.
                </p>
                <button onClick={onHome} className="mt-5 h-[46px] rounded-[14px] px-5 text-[16px] font-semibold" style={{ background: C.primary, color: C.onPrimary }}>
                    Go Home
                </button>
            </div>
        </div>
    );
}

// Pages of the drawer ------------------------------------------------------------------------------------------------

/** A page's top bar: the drawer on the left, its title fading in once the big one has scrolled away. */
function PageBar({ title, onMenu, scroller, right }: { title: string; onMenu: () => void; scroller: React.RefObject<HTMLDivElement | null>; right?: React.ReactNode }) {
    const { scrollY } = useScroll({ container: scroller });
    const titleOpacity = useTransform(scrollY, [40, 80], [0, 1]);
    return (
        <header className="relative z-10 flex items-center px-1.5 pb-1" style={{ paddingTop: SAFE_TOP - 4, background: C.bg }}>
            <IconButton onClick={onMenu} label="Open the drawer" shot="menu">
                <Menu size={22} strokeWidth={1.9} />
            </IconButton>
            <motion.span className="flex-1 text-center text-[16px] font-semibold" style={{ opacity: titleOpacity }}>
                {title}
            </motion.span>
            <span className="flex w-[44px] justify-end">{right}</span>
            <span className="pointer-events-none absolute inset-x-0 top-full h-5" style={{ background: `linear-gradient(${C.bg}, transparent)` }} />
        </header>
    );
}

function HomePage({ onMenu, go, onSearch }: { onMenu: () => void; go: Go; onSearch: () => void }) {
    const phone = usePhone();
    const working = phone.active.filter((w) => w.state === "working");
    const ready = phone.active.filter((w) => w.stage === "ready-to-merge");
    const max = Math.max(...activity);
    const scroller = useRef<HTMLDivElement>(null);
    return (
        <div className="flex h-full flex-col">
            <PageBar
                title="Home"
                onMenu={onMenu}
                scroller={scroller}
                right={
                    <IconButton onClick={onSearch} label="Search and commands" shot="search">
                        <Search size={20} strokeWidth={2} />
                    </IconButton>
                }
            />
            <div ref={scroller} className="flex-1 overflow-y-auto px-5 pb-12" style={{ scrollbarWidth: "none" }} data-shot="home-scroll">
                <div className="text-[13px] font-medium" style={{ color: C.soft }}>
                    Saturday 28 November
                </div>
                <h1 className="mt-1 text-[32px] leading-[1.15] tracking-[-0.01em]" style={{ fontFamily: serif }}>
                    Good afternoon, Marc
                </h1>
                <p className="mt-2 text-[15.5px] leading-[1.5]" style={{ color: C.body }}>
                    {working.length} agents are working, {phone.needsYou.length} {phone.needsYou.length === 1 ? "needs" : "need"} you, and {ready.length === 0 ? "no pull request waits" : ready.length === 1 ? "one pull request is ready" : `${ready.length} pull requests are ready`} to merge.
                </p>

                <button onClick={onSearch} className="mt-5 flex h-[50px] w-full items-center gap-3 rounded-[16px] px-4 text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}, ${shadow(0.05, 12, 3)}` }} data-shot="home-command">
                    <Search size={18} color={C.accent} strokeWidth={2.2} />
                    <span className="flex-1 text-[16px]" style={{ color: C.faint }}>
                        Search or run a command
                    </span>
                    <span className="flex h-[22px] items-center rounded-[6px] px-1.5 text-[12px] font-semibold" style={{ background: C.wash, color: C.faint, fontFamily: mono }}>
                        /
                    </span>
                </button>

                <DashTitle>Usage</DashTitle>
                <Card>
                    <div className="flex items-center gap-4">
                        <BigRing value={account.fiveHour} label="5-hour" />
                        <BigRing value={account.week} label="Week" />
                        <div className="min-w-0 flex-1">
                            <div className="text-[15px] font-medium">{account.name}</div>
                            <div className="text-[12.5px] leading-[1.5]" style={{ color: C.soft }}>
                                5-hour resets at {account.fiveHourReset}
                                <br />
                                Week resets {account.weekReset}
                            </div>
                        </div>
                    </div>
                    <div className="mt-3 border-t pt-3" style={{ borderColor: C.line }}>
                        {accounts.slice(1).map((a) => (
                            <div key={a.name} className="flex items-center justify-between text-[13.5px]">
                                <span style={{ color: C.body }}>{a.name}</span>
                                <span className="tabular-nums" style={{ color: C.soft }}>
                                    {a.fiveHour}% · {a.week}% this week
                                </span>
                            </div>
                        ))}
                    </div>
                </Card>

                {(phone.needsYou.length > 0 || ready.length > 0) && (
                    <>
                        <DashTitle>Needs you</DashTitle>
                        <div className="flex flex-col gap-2">
                            {phone.needsYou.map((w) => (
                                <button key={w.id} onClick={() => go.chat((w.chats.find((c) => c.state === w.state) ?? w.chats[0]).id)} className="flex items-center gap-3 rounded-[16px] p-3.5 text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-shot={`home-${w.id}`}>
                                    <span className="flex h-[36px] w-[36px] items-center justify-center rounded-[11px]" style={{ background: w.state === "failed" ? C.failBg : C.accentSoft }}>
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
                            {ready.map((w) => (
                                <button key={w.id} onClick={() => go.pr(w.id)} className="flex items-center gap-3 rounded-[16px] p-3.5 text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-shot={`home-merge-${w.id}`}>
                                    <span className="flex h-[36px] w-[36px] items-center justify-center rounded-[11px]" style={{ background: `${C.merge}1f`, color: C.merge }}>
                                        <GitMerge size={18} />
                                    </span>
                                    <span className="min-w-0 flex-1">
                                        <span className="block truncate text-[15.5px] font-semibold">{w.name}</span>
                                        <span className="block truncate text-[13.5px]" style={{ color: C.merge }}>
                                            PR #{w.pr} is ready to merge
                                        </span>
                                    </span>
                                    <ChevronRight size={17} color={C.faint} />
                                </button>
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
                            <motion.div key={i} className="flex-1 rounded-[3px]" initial={{ height: 0 }} animate={{ height: `${Math.max(4, (v / max) * 100)}%` }} transition={{ delay: i * 0.015, ...spring }} style={{ background: i === activity.length - 1 ? C.accent : i > 16 ? C.barHi : C.barLo }} />
                        ))}
                    </div>
                    <div className="mt-2 flex justify-between text-[11.5px]" style={{ color: C.faint }}>
                        <span>Yesterday 4 PM</span>
                        <span>Midnight</span>
                        <span>Now</span>
                    </div>
                </Card>

                <DashTitle>Machines</DashTitle>
                <button onClick={() => go.sheet("machines")} className="block w-full text-left">
                    <Card>
                        {(Object.keys(machines) as MachineId[]).map((id, i) => {
                            const m = machines[id];
                            return (
                                <div key={id} className={`flex items-center gap-3 ${i ? "mt-3 border-t pt-3" : ""}`} style={{ borderColor: C.line }}>
                                    <span className="flex h-[36px] w-[36px] items-center justify-center rounded-[10px]" style={{ background: C.sunk }}>
                                        <Monitor size={17} color={m.color} />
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
                        const color = e.kind === "needs" ? dot["needs-you"] : e.kind === "failed" ? dot.failed : e.kind === "started" ? dot.working : e.kind === "merged" ? stageColor.merged : C.add;
                        return (
                            <button key={e.id} onClick={() => w && !w.archived && go.chat(w.chats[0].id)} className="flex items-start gap-3 py-2.5 text-left">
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
function BigRing({ value, label }: { value: number; label: string }) {
    const r = 25;
    const c = 2 * Math.PI * r;
    return (
        <span className="flex flex-col items-center gap-1">
            <span className="relative flex h-[60px] w-[60px] items-center justify-center">
                <svg width="60" height="60" viewBox="0 0 60 60" className="-rotate-90">
                    <circle cx="30" cy="30" r={r} fill="none" stroke={C.ring} strokeWidth="5" />
                    <motion.circle cx="30" cy="30" r={r} fill="none" stroke={C.accent} strokeWidth="5" strokeDasharray={c} initial={{ strokeDashoffset: c }} animate={{ strokeDashoffset: c * (1 - value / 100) }} transition={{ ...spring, delay: 0.1 }} strokeLinecap="round" />
                </svg>
                <span className="absolute text-[14px] font-semibold tabular-nums">{value}%</span>
            </span>
            <span className="text-[11.5px]" style={{ color: C.soft }}>
                {label}
            </span>
        </span>
    );
}

/** Every approval and failure, answered in place, and the pull requests that wait for a merge. */
function NeedsPage({ onMenu, go }: { onMenu: () => void; go: Go }) {
    const phone = usePhone();
    const scroller = useRef<HTMLDivElement>(null);
    const asks = phone.active.flatMap((w) =>
        w.chats
            .filter((c) => c.state === "needs-you")
            .map((c) => ({ w, c, approval: [...phone.blocks(c.id)].reverse().find((b): b is Extract<Block, { kind: "approval" }> => b.kind === "approval" && b.approval.status === "waiting")?.approval }))
            .filter((x): x is { w: Workspace; c: Workspace["chats"][number]; approval: Approval } => !!x.approval),
    );
    const failed = phone.active.filter((w) => w.state === "failed");
    const ready = phone.active.filter((w) => w.stage === "ready-to-merge");
    const none = !asks.length && !failed.length && !ready.length;
    return (
        <div className="flex h-full flex-col">
            <PageBar title="Needs you" onMenu={onMenu} scroller={scroller} />
            <div ref={scroller} className="flex-1 overflow-y-auto px-4 pb-12" style={{ scrollbarWidth: "none" }}>
                <h1 className="px-1 text-[32px] leading-[1.15]" style={{ fontFamily: serif }}>
                    Needs you
                </h1>
                <p className="mt-1 px-1 text-[15px]" style={{ color: C.soft }}>
                    {none ? "Nothing waits for you." : `${asks.length + failed.length + ready.length} things wait for you. Answer them here.`}
                </p>
                <AnimatePresence initial={false}>
                    {none && (
                        <motion.div key="none" className="flex flex-col items-center py-20 text-center" initial={{ opacity: 0, scale: 0.95 }} animate={{ opacity: 1, scale: 1 }}>
                            <span className="flex h-[64px] w-[64px] items-center justify-center rounded-full" style={{ background: C.addBg }}>
                                <Check size={30} color={C.add} strokeWidth={2.4} />
                            </span>
                            <div className="mt-4 text-[22px]" style={{ fontFamily: serif }}>
                                All clear
                            </div>
                            <div className="mt-1 text-[14.5px]" style={{ color: C.soft }}>
                                The agents will call you when they need you.
                            </div>
                        </motion.div>
                    )}
                </AnimatePresence>
                {asks.length > 0 && <NeedsTitle>Waiting for an answer</NeedsTitle>}
                <AnimatePresence initial={false}>
                    {asks.map(({ w, c, approval }) => (
                        <motion.div key={approval.id} layout exit={{ opacity: 0, height: 0, marginBottom: 0 }} className="mb-2 overflow-hidden rounded-[20px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                            <button onClick={() => go.chat(c.id)} className="mb-3 flex w-full items-center gap-2 text-left">
                                <ProjectBadge project={w.project} size={22} />
                                <span className="min-w-0 flex-1 truncate text-[13.5px]" style={{ color: C.soft }}>
                                    <span style={{ color: C.ink }} className="font-medium">
                                        {w.name}
                                    </span>{" "}
                                    · {c.title}
                                </span>
                                <span className="text-[12.5px]" style={{ color: C.faint }}>
                                    {c.age}
                                </span>
                            </button>
                            <ApprovalBody approval={approval} onAnswer={(allow) => phone.answer(c.id, approval.id, allow)} />
                        </motion.div>
                    ))}
                </AnimatePresence>
                {failed.length > 0 && <NeedsTitle>Stopped</NeedsTitle>}
                {failed.map((w) => (
                    <div key={w.id} className="mb-2 rounded-[20px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                        <div className="flex items-center gap-2.5">
                            <span className="flex h-[30px] w-[30px] items-center justify-center rounded-[9px]" style={{ background: C.failBg }}>
                                <CircleAlert size={17} color={dot.failed} />
                            </span>
                            <div className="min-w-0 flex-1">
                                <div className="truncate text-[15px] font-semibold">{w.name}</div>
                                <div className="text-[13px]" style={{ color: dot.failed }}>
                                    {w.detail}
                                </div>
                            </div>
                        </div>
                        <p className="mt-2 text-[13.5px] leading-[1.45]" style={{ color: C.soft }}>
                            Claude account b hit its 5-hour limit. It resets at {account.fiveHourReset}; account a is at 4%.
                        </p>
                        <div className="mt-3 flex gap-2">
                            <button onClick={() => go.chat(w.chats[0].id)} className="h-[40px] flex-1 rounded-[13px] text-[15px] font-medium" style={{ background: C.sunk, color: C.ink }}>
                                Open
                            </button>
                            <button onClick={() => phone.send(w.chats[0].id, "Go on with Claude account a.")} className="flex h-[40px] flex-[1.6] items-center justify-center gap-1.5 rounded-[13px] text-[15px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot={`retry-${w.id}`}>
                                <RotateCcw size={15} />
                                Go on with account a
                            </button>
                        </div>
                    </div>
                ))}
                {ready.length > 0 && <NeedsTitle>Ready to merge</NeedsTitle>}
                {ready.map((w) => (
                    <div key={w.id} className="mb-2 flex items-center gap-3 rounded-[20px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                        <ProjectBadge project={w.project} size={34} />
                        <div className="min-w-0 flex-1">
                            <div className="truncate text-[15px] font-semibold">{w.name}</div>
                            <div className="text-[13px]" style={{ color: C.soft }}>
                                PR #{w.pr} · <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span>
                            </div>
                        </div>
                        <button onClick={() => go.pr(w.id)} className="flex h-[38px] items-center gap-1.5 rounded-[12px] px-3.5 text-[15px] font-semibold text-white" style={{ background: C.merge }} data-shot={`needs-merge-${w.id}`}>
                            <GitMerge size={16} />
                            Merge
                        </button>
                    </div>
                ))}
            </div>
        </div>
    );
}

function NeedsTitle({ children }: { children: React.ReactNode }) {
    return (
        <div className="mb-2 mt-6 px-1 text-[13px] font-semibold uppercase tracking-[0.06em]" style={{ color: C.faint }}>
            {children}
        </div>
    );
}

// Ideas ---------------------------------------------------------------------------------------------------------------

const minutesOf = (age: string) => (age === "now" ? 0 : parseInt(age, 10) * (age.endsWith("d") ? 1440 : age.endsWith("h") ? 60 : 1));
const dayOf = (minutes: number): Idea["day"] => (minutes < 12 * 60 ? "Today" : minutes < 48 * 60 ? "Yesterday" : "Earlier");

type Entry = { kind: "idea"; idea: Idea; minutes: number; day: Idea["day"] } | { kind: "post"; post: XPost; minutes: number; day: Idea["day"] };

function IdeasPage({ onMenu, go, onSearch }: { onMenu: () => void; go: Go; onSearch: () => void }) {
    const phone = usePhone();
    const scroller = useRef<HTMLDivElement>(null);
    const [tab, setTab] = useState<"ideas" | "talks" | "asks">("ideas");
    const [filter, setFilter] = useState<"all" | "ideas" | "x">("all");
    const [typed, setTyped] = useState("");
    const entries: Entry[] = [
        ...phone.ideas.map((idea) => ({ kind: "idea" as const, idea, minutes: minutesOf(idea.age), day: idea.day })),
        ...xPosts.map((post) => ({ kind: "post" as const, post, minutes: minutesOf(post.age), day: dayOf(minutesOf(post.age)) })),
    ]
        .filter((e) => filter === "all" || (filter === "ideas" ? e.kind === "idea" : e.kind === "post"))
        .sort((a, b) => a.minutes - b.minutes);
    const pending = phone.ideas.filter((i) => i.pending).length;
    const add = () => {
        if (!typed.trim()) return;
        phone.addIdea({ title: typed.trim(), body: "" });
        setTyped("");
    };
    return (
        <div className="flex h-full flex-col">
            <PageBar
                title="Ideas"
                onMenu={onMenu}
                scroller={scroller}
                right={
                    <IconButton onClick={onSearch} label="Search and commands" shot="search">
                        <Search size={20} strokeWidth={2} />
                    </IconButton>
                }
            />
            <div ref={scroller} className="flex-1 overflow-y-auto px-4 pb-12" style={{ scrollbarWidth: "none" }} data-shot="ideas-scroll">
                <h1 className="px-1 text-[32px] leading-[1.15]" style={{ fontFamily: serif }}>
                    Ideas
                </h1>
                <p className="mt-1 px-1 text-[14.5px]" style={{ color: C.soft }}>
                    {phone.ideas.length} ideas · {xPosts.length} posts{pending ? ` · ${pending} not sent yet` : ""}
                </p>

                <button onClick={go.talk} className="relative mt-4 flex h-[64px] w-full items-center justify-center gap-2.5 overflow-hidden rounded-[20px] text-[19px] font-semibold" style={{ background: C.accentSoft, color: C.accentInk }} data-shot="talk">
                    <AudioLines size={22} strokeWidth={2.2} />
                    Talk
                </button>
                <button onClick={() => go.sheet("settings")} className="mt-2 flex items-center gap-1 px-1 text-[13px]" style={{ color: C.soft }}>
                    Voice: Emma · music lower it more <ChevronRight size={13} />
                </button>

                <div className="relative mt-4 flex rounded-[12px] p-[3px]" style={{ background: C.wash }}>
                    {(["ideas", "talks", "asks"] as const).map((t) => (
                        <button key={t} onClick={() => setTab(t)} className="relative z-[1] h-[34px] flex-1 text-[14px] font-medium capitalize" style={{ color: tab === t ? C.ink : C.soft }} data-shot={`ideas-tab-${t}`}>
                            {tab === t && <motion.span layoutId="d5-ideas-tab" className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.seg, boxShadow: `0 1px 4px rgba(${C.shadow},0.12)` }} transition={spring} />}
                            {t}
                        </button>
                    ))}
                </div>

                {tab === "ideas" && (
                    <>
                        <label className="mt-3 flex h-[48px] items-center gap-2 rounded-[14px] pl-4 pr-1.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                            <input value={typed} onChange={(e) => setTyped(e.target.value)} onKeyDown={(e) => e.key === "Enter" && add()} placeholder="Type an idea" className="min-w-0 flex-1 bg-transparent text-[16px] outline-none placeholder:text-[var(--d5-ph)]" data-shot="idea-input" />
                            <AnimatePresence>
                                {typed.trim() && (
                                    <motion.button initial={{ scale: 0.6, opacity: 0 }} animate={{ scale: 1, opacity: 1 }} exit={{ scale: 0.6, opacity: 0 }} onClick={add} className="flex h-[36px] w-[36px] items-center justify-center rounded-full" style={{ background: C.accent }} aria-label="Save the idea" data-shot="idea-save">
                                        <ArrowUp size={18} color="#fff" strokeWidth={2.4} />
                                    </motion.button>
                                )}
                            </AnimatePresence>
                        </label>
                        <div className="mt-3 flex gap-2">
                            {(["all", "ideas", "x"] as const).map((f) => (
                                <button key={f} onClick={() => setFilter(f)} className="flex h-[32px] items-center gap-1.5 rounded-full px-3.5 text-[14px] font-medium" style={{ background: filter === f ? C.primary : C.card, color: filter === f ? C.onPrimary : C.body, boxShadow: filter === f ? undefined : `0 0 0 1px ${C.line}` }} data-shot={`ideas-filter-${f}`}>
                                    {f === "x" ? <XMark size={12} /> : f === "all" ? "All" : "Ideas"}
                                </button>
                            ))}
                        </div>
                        {(["Today", "Yesterday", "Earlier"] as const).map((day) => {
                            const items = entries.filter((e) => e.day === day);
                            if (!items.length) return null;
                            return (
                                <div key={day}>
                                    <div className="mb-1.5 mt-5 flex justify-between px-1 text-[13px] font-medium" style={{ color: C.soft }}>
                                        <span>{day}</span>
                                        <span style={{ color: C.faint }}>{items.length}</span>
                                    </div>
                                    <div className="overflow-hidden rounded-[18px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                                        <AnimatePresence initial={false}>
                                            {items.map((e, i) =>
                                                e.kind === "idea" ? (
                                                    <motion.div key={e.idea.id} layout initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: "auto" }} exit={{ opacity: 0, height: 0 }}>
                                                        <IdeaRow idea={e.idea} first={i === 0} onOpen={() => go.idea(e.idea.id)} />
                                                    </motion.div>
                                                ) : (
                                                    <PostRow key={e.post.id} post={e.post} first={i === 0} onOpen={() => go.post(e.post.id)} />
                                                ),
                                            )}
                                        </AnimatePresence>
                                    </div>
                                </div>
                            );
                        })}
                    </>
                )}

                {tab === "talks" && (
                    <div className="mt-4 flex flex-col gap-2">
                        {talks.map((t) => (
                            <button key={t.id} onClick={() => go.idea(`talk:${t.id}`)} className="rounded-[18px] p-4 text-left" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }} data-shot={`talk-${t.id}`}>
                                <div className="flex items-baseline gap-2">
                                    <span className="flex-1 truncate text-[16px] font-semibold">{t.title}</span>
                                    <span className="text-[12.5px]" style={{ color: C.faint }}>
                                        {t.length}
                                    </span>
                                </div>
                                <div className="mt-0.5 flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
                                    <AudioLines size={12} /> {t.when} · {t.ideas} idea
                                </div>
                                <p className="mt-2 line-clamp-2 text-[14px] leading-[1.45]" style={{ color: C.body }}>
                                    {t.summary}
                                </p>
                            </button>
                        ))}
                    </div>
                )}

                {tab === "asks" && (
                    <div className="mt-4 overflow-hidden rounded-[18px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                        {phone.asks.map((a, i) => (
                            <AskRow key={a.id} ask={a} first={i === 0} go={go} />
                        ))}
                    </div>
                )}
            </div>
        </div>
    );
}

function IdeaRow({ idea, first, onOpen }: { idea: Idea; first: boolean; onOpen: () => void }) {
    return (
        <button onClick={onOpen} className="flex w-full items-start gap-3 px-3.5 py-3 text-left" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }} data-shot={`idea-${idea.id}`}>
            <span className="mt-0.5 flex h-[32px] w-[32px] shrink-0 items-center justify-center rounded-full" style={{ background: idea.pending ? C.accentSoft : C.wash }}>
                {idea.source === "voice" ? <AudioLines size={15} color={idea.pending ? C.accent : C.soft} /> : <Lightbulb size={15} color={idea.pending ? C.accent : C.soft} />}
            </span>
            <span className="min-w-0 flex-1">
                <span className="flex items-baseline gap-2">
                    <span className="flex-1 truncate text-[15.5px] font-semibold">{idea.title}</span>
                    <span className="shrink-0 text-[12.5px]" style={{ color: C.faint }}>
                        {idea.age}
                    </span>
                </span>
                <span className="flex items-baseline gap-2">
                    <span className="block min-w-0 flex-1 truncate text-[13.5px]" style={{ color: C.soft }}>
                        {idea.summary || idea.body.split("\n")[0] || "Typed on the iPhone"}
                    </span>
                    {idea.pending && (
                        <span className="shrink-0 text-[12.5px] font-medium" style={{ color: C.accent }}>
                            Not sent yet
                        </span>
                    )}
                </span>
            </span>
        </button>
    );
}

function PostRow({ post, first, onOpen }: { post: XPost; first: boolean; onOpen: () => void }) {
    return (
        <button onClick={onOpen} className="flex w-full items-start gap-3 px-3.5 py-3 text-left" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }} data-shot={`post-${post.id}`}>
            <Avatar post={post} size={32} />
            <span className="min-w-0 flex-1">
                <span className="flex items-center gap-1 text-[14.5px]">
                    <span className="truncate font-semibold">{post.name}</span>
                    {post.verified && <BadgeCheck size={14} color="#1D9BF0" fill="#1D9BF0" stroke={C.card} />}
                    <span className="truncate" style={{ color: C.faint }}>
                        @{post.handle} · {post.age}
                    </span>
                </span>
                <span className="mt-0.5 line-clamp-2 text-[14px] leading-[1.4]" style={{ color: C.body }}>
                    {post.text.split("\n")[0]}
                </span>
                {post.folder && (
                    <span className="mt-1 flex items-center gap-1 text-[12px]" style={{ color: C.faint }}>
                        <Folder size={11} /> {post.folder}
                    </span>
                )}
            </span>
            {post.media === "video" && (
                <span className="relative mt-0.5 h-[46px] w-[60px] shrink-0 overflow-hidden rounded-[8px]" style={{ background: `linear-gradient(135deg, ${post.avatar}, #1F1E1B)` }}>
                    <Play size={14} fill="#fff" color="#fff" className="absolute left-1/2 top-1/2 -translate-x-1/2 -translate-y-1/2" />
                </span>
            )}
        </button>
    );
}

function Avatar({ post, size }: { post: XPost; size: number }) {
    return (
        <span className="relative shrink-0" style={{ width: size, height: size }}>
            <span className="flex h-full w-full items-center justify-center rounded-full font-semibold text-white" style={{ background: post.avatar, fontSize: size * 0.42 }}>
                {post.name[0]}
            </span>
            <span className="absolute -bottom-[2px] -right-[2px] flex h-[15px] w-[15px] items-center justify-center rounded-full" style={{ background: "#000", boxShadow: `0 0 0 1.5px ${C.card}` }}>
                <XMark size={8} color="#fff" />
            </span>
        </span>
    );
}

/** The X logo, drawn: lucide has no mark for it. */
function XMark({ size = 14, color }: { size?: number; color?: string }) {
    return (
        <svg width={size} height={size} viewBox="0 0 24 24" fill={color ?? "currentColor"} aria-label="X">
            <path d="M17.75 3h3.07l-6.7 7.66L22 21h-6.17l-4.83-6.32L5.47 21H2.4l7.17-8.2L2 3h6.33l4.37 5.77L17.75 3Zm-1.08 16.17h1.7L7.4 4.74H5.58l11.09 14.43Z" />
        </svg>
    );
}

function AskRow({ ask: a, first, go }: { ask: Ask; first: boolean; go: Go }) {
    const phone = usePhone();
    const made = phone.active.find((w) => w.branch.endsWith(a.workspace ?? "--none--"));
    return (
        <div className="px-3.5 py-3" style={{ borderTop: first ? undefined : `0.5px solid ${C.lineStrong}` }}>
            <div className="flex items-start gap-3">
                <span className="mt-0.5 flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-full" style={{ background: a.from === "x" ? "#000" : C.wash, boxShadow: a.from === "x" ? `0 0 0 1px ${C.lineStrong}` : undefined }}>
                    {a.from === "x" ? <XMark size={12} color="#fff" /> : <Lightbulb size={14} color={C.soft} />}
                </span>
                <div className="min-w-0 flex-1">
                    <div className="flex items-baseline gap-2">
                        <span className="line-clamp-2 flex-1 text-[14.5px] font-semibold leading-[1.35]">{a.title}</span>
                        <span className="shrink-0 text-[12.5px]" style={{ color: C.faint }}>
                            {a.age}
                        </span>
                    </div>
                    <div className="mt-0.5 flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
                        <Folder size={11} /> {projectById[a.project]?.name ?? a.project} · {a.agent} · {a.device}
                    </div>
                    {a.note && (
                        <div className="mt-1 truncate text-[13px] italic" style={{ color: C.body }}>
                            “{a.note}”
                        </div>
                    )}
                    <div className="mt-1.5 text-[13px] font-medium">
                        {a.state === "starting" ? (
                            <span className="flex items-center gap-1.5" style={{ color: dot.working }}>
                                <span className="h-[7px] w-[7px] rounded-full" style={{ background: dot.working }} />
                                <Shimmer text="Starting…" />
                            </span>
                        ) : a.state === "failed" ? (
                            <span className="flex items-center gap-1.5" style={{ color: C.del }}>
                                <CircleAlert size={13} /> {a.problem}
                            </span>
                        ) : (
                            <button onClick={() => made && go.chat(made.chats[0].id)} className="flex items-center gap-1.5" style={{ color: C.add }}>
                                <span className="h-[7px] w-[7px] rounded-full" style={{ background: C.add }} />
                                In {a.workspace}
                                <ChevronRight size={13} />
                            </button>
                        )}
                    </div>
                </div>
            </div>
        </div>
    );
}

/** A pushed page's top bar: back to where it came from, and an action on the right. */
function BackBar({ label, onBack, right }: { label: string; onBack: () => void; right?: React.ReactNode }) {
    return (
        <header className="flex items-center px-1.5 pb-1" style={{ paddingTop: SAFE_TOP - 4 }}>
            <button onClick={onBack} className="flex h-[44px] items-center gap-0.5 pr-3 text-[16.5px]" style={{ color: C.accent }} data-shot="back">
                <ChevronLeft size={26} strokeWidth={2} />
                {label}
            </button>
            <span className="flex-1" />
            {right}
        </header>
    );
}

function IdeaDetail({ id, onBack, onBuild, onTalk, say }: { id: string; onBack: () => void; onBuild: () => void; onTalk: (talkId: string) => void; say: (t: string) => void }) {
    const phone = usePhone();
    const idea = phone.ideas.find((i) => i.id === id);
    if (!idea)
        return (
            <div className="flex h-full flex-col">
                <BackBar label="Ideas" onBack={onBack} />
                <div className="flex flex-1 items-center justify-center text-[15px]" style={{ color: C.soft }}>
                    This idea was deleted.
                </div>
            </div>
        );
    const lines = idea.body.split("\n").filter(Boolean);
    return (
        <div className="flex h-full flex-col">
            <BackBar
                label="Ideas"
                onBack={onBack}
                right={
                    <IconButton onClick={() => say("Copied a link to this idea")} label="Share" shot="idea-share">
                        <Share size={20} />
                    </IconButton>
                }
            />
            <div className="flex-1 overflow-y-auto px-5 pb-6" style={{ scrollbarWidth: "none" }}>
                <h1 className="text-[28px] leading-[1.2]" style={{ fontFamily: serif }}>
                    {idea.title}
                </h1>
                <div className="mt-1.5 flex flex-wrap items-center gap-x-2 gap-y-1 text-[13px]" style={{ color: C.soft }}>
                    <span className="flex items-center gap-1">
                        {idea.source === "voice" ? <AudioLines size={13} /> : <Pencil size={13} />}
                        {idea.source === "voice" ? "Voice" : idea.source === "shared" ? "Shared" : "Typed"}
                    </span>
                    <span>· {idea.age === "now" ? "just now" : `${idea.age} ago`}</span>
                    {idea.pending && <span style={{ color: C.accent }}>· Not sent yet</span>}
                </div>
                {idea.talk && (
                    <button onClick={() => idea.talk && onTalk(idea.talk)} className="mt-1 flex items-center gap-1 text-[13px]" style={{ color: C.accent }} data-shot="idea-talk">
                        From the talk “{talks.find((t) => t.id === idea.talk)?.title}” <ChevronRight size={13} />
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
                    <div className="mt-5 rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                        <div className="flex items-center gap-1.5 text-[12.5px] font-medium" style={{ color: C.soft }}>
                            <Sparkles size={13} color={C.accent} /> Summary
                        </div>
                        <p className="mt-1.5 text-[15.5px] leading-[1.5]" style={{ color: C.ink }}>
                            {idea.summary}
                        </p>
                    </div>
                )}
                {idea.photos ? (
                    <div className="mt-4 grid grid-cols-3 gap-2">
                        {Array.from({ length: idea.photos }, (_, i) => (
                            <span key={i} className="flex aspect-[3/4] items-end rounded-[14px] p-2" style={{ background: [`linear-gradient(160deg,#2b2a27,#0f0f0e)`, `linear-gradient(160deg,#f4f1ea,#d9d3c6)`, `linear-gradient(160deg,#dfe6f5,#8fa3d4)`][i % 3], boxShadow: `0 0 0 1px ${C.line}` }}>
                                <span className="flex w-full flex-col gap-1">
                                    {[0.9, 0.7, 0.8, 0.5].map((w, j) => (
                                        <span key={j} className="h-[4px] rounded-full" style={{ width: `${w * 100}%`, background: i === 1 ? "rgba(0,0,0,0.18)" : "rgba(255,255,255,0.35)" }} />
                                    ))}
                                </span>
                            </span>
                        ))}
                    </div>
                ) : null}
                {idea.link && (
                    <div className="mt-3 flex items-center gap-3 rounded-[16px] px-3.5 py-3" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                        <span className="flex h-[34px] w-[34px] items-center justify-center rounded-[10px]" style={{ background: C.wash }}>
                            <Link size={16} color={C.soft} />
                        </span>
                        <span className="min-w-0 flex-1">
                            <span className="block text-[14.5px] font-medium">{idea.link.split("/")[0]}</span>
                            <span className="block truncate text-[12.5px]" style={{ color: C.soft, fontFamily: mono }}>
                                /{idea.link.split("/").slice(1).join("/")}
                            </span>
                        </span>
                        <ExternalLink size={16} color={C.faint} />
                    </div>
                )}
                <button
                    onClick={() => {
                        phone.deleteIdea(idea.id);
                        onBack();
                    }}
                    className="mt-6 flex h-[44px] items-center gap-2 px-1 text-[15px]"
                    style={{ color: C.del }}
                    data-shot="idea-delete"
                >
                    <Trash2 size={17} />
                    Delete this idea
                </button>
            </div>
            <div className="px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM }}>
                <button onClick={onBuild} className="flex h-[52px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot="build-it">
                    <Hammer size={18} />
                    Build it
                </button>
            </div>
        </div>
    );
}

function PostDetail({ id, onBack, onBuild }: { id: string; onBack: () => void; onBuild: () => void }) {
    const post = xPosts.find((p) => p.id === id);
    if (!post) return null;
    return (
        <div className="flex h-full flex-col">
            <BackBar label="Ideas" onBack={onBack} />
            <div className="flex-1 overflow-y-auto px-5 pb-6" style={{ scrollbarWidth: "none" }}>
                <div className="flex items-center gap-3">
                    <Avatar post={post} size={46} />
                    <div className="min-w-0">
                        <div className="flex items-center gap-1 text-[17px] font-semibold">
                            {post.name}
                            {post.verified && <BadgeCheck size={17} color="#1D9BF0" fill="#1D9BF0" stroke={C.bg} />}
                        </div>
                        <div className="text-[14px]" style={{ color: C.soft }}>
                            @{post.handle} · {post.age}
                        </div>
                    </div>
                </div>
                <p className="mt-4 whitespace-pre-wrap text-[18px] leading-[1.5]" style={{ color: C.ink }}>
                    {post.text}
                </p>
                {post.media === "video" && (
                    <div className="relative mt-4 aspect-video overflow-hidden rounded-[18px]" style={{ background: `linear-gradient(135deg, ${post.avatar}, #141413)` }}>
                        <span className="absolute left-1/2 top-1/2 flex h-[54px] w-[54px] -translate-x-1/2 -translate-y-1/2 items-center justify-center rounded-full" style={{ background: "rgba(0,0,0,0.45)", backdropFilter: "blur(8px)" }}>
                            <Play size={22} fill="#fff" color="#fff" />
                        </span>
                        <span className="absolute bottom-2.5 right-3 rounded-[6px] px-1.5 text-[12px] font-medium text-white" style={{ background: "rgba(0,0,0,0.5)" }}>
                            0:48
                        </span>
                    </div>
                )}
                <div className="mt-4 flex items-center gap-3 text-[13px]" style={{ color: C.soft }}>
                    {post.folder && (
                        <span className="flex items-center gap-1">
                            <Folder size={13} /> {post.folder}
                        </span>
                    )}
                    <span>Bookmarked on X</span>
                </div>
                <button className="mt-4 flex h-[46px] w-full items-center gap-3 rounded-[14px] px-4 text-left text-[15px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    <XMark size={14} />
                    <span className="flex-1">Open on X</span>
                    <ExternalLink size={16} color={C.faint} />
                </button>
            </div>
            <div className="px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM }}>
                <button onClick={onBuild} className="flex h-[52px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot="build-it">
                    <Hammer size={18} />
                    Build it
                </button>
            </div>
        </div>
    );
}

function TalkDetail({ id, onBack, onResume }: { id: string; onBack: () => void; onResume: () => void }) {
    const talk = talks.find((t) => t.id === id);
    if (!talk) return null;
    return (
        <div className="flex h-full flex-col">
            <BackBar label="Back" onBack={onBack} />
            <div className="flex-1 overflow-y-auto px-5 pb-6" style={{ scrollbarWidth: "none" }}>
                <h1 className="text-[28px] leading-[1.2]" style={{ fontFamily: serif }}>
                    {talk.title}
                </h1>
                <div className="mt-1.5 flex items-center gap-1.5 text-[13px]" style={{ color: C.soft }}>
                    <AudioLines size={13} /> {talk.when} · {talk.length} · {talk.ideas} idea
                </div>
                <div className="mt-4 rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    <div className="flex items-center gap-1.5 text-[12.5px] font-medium" style={{ color: C.soft }}>
                        <Sparkles size={13} color={C.accent} /> Summary
                    </div>
                    <p className="mt-1.5 text-[15.5px] leading-[1.5]">{talk.summary}</p>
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
                            <div className={`text-[16px] leading-[1.5] ${l.who === "you" ? "font-medium" : ""}`} style={{ color: l.who === "you" ? C.ink : C.body }}>
                                {l.text}
                            </div>
                        </div>
                    ))}
                </div>
            </div>
            <div className="px-4 pt-2" style={{ paddingBottom: SAFE_BOTTOM }}>
                <button onClick={onResume} className="flex h-[52px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.accentSoft, color: C.accentInk }} data-shot="resume">
                    <AudioLines size={19} />
                    Resume
                </button>
            </div>
        </div>
    );
}

/** A talk: Bastion listens and answers, the words come as they are said, and End keeps what was decided. */
function TalkScreen({ onEnd }: { onEnd: (idea: Idea | null) => void }) {
    const phone = usePhone();
    const lines = talks[0].lines;
    const [shown, setShown] = useState(1);
    const [seconds, setSeconds] = useState(0);
    const [muted, setMuted] = useState(false);
    const [saved, setSaved] = useState<Idea | null>(null);
    const list = useRef<HTMLDivElement>(null);
    useEffect(() => {
        const a = setInterval(() => setShown((n) => Math.min(lines.length, n + 1)), 1700);
        const b = setInterval(() => setSeconds((s) => s + 1), 1000);
        return () => {
            clearInterval(a);
            clearInterval(b);
        };
    }, [lines.length]);
    useEffect(() => {
        const el = list.current;
        if (el) {
            el.scrollTo({ top: el.scrollHeight, behavior: "smooth" });
        }
    }, [shown]);
    const speaking = lines[shown - 1]?.who ?? "bastion";
    const end = () => {
        if (shown < 2) return onEnd(null);
        const idea = phone.addIdea({ title: "Leagues across small gyms", body: "Thirty to forty active members per gym.\nA league of eight takes members from nearby gyms when one is too small.", source: "voice" });
        setSaved(idea);
        setTimeout(() => onEnd(idea), 1300);
    };
    return (
        <motion.div className="absolute inset-0 z-[90] flex flex-col" style={{ background: C.bg }} initial={{ y: "100%" }} animate={{ y: 0 }} exit={{ y: "100%" }} transition={{ type: "spring", stiffness: 340, damping: 38 }} data-shot="talk-screen">
            <div className="pointer-events-none absolute inset-0" style={{ background: `radial-gradient(120% 60% at 50% 30%, ${C.accentSoft}, transparent 70%)` }} />
            <div className="relative flex items-center justify-between px-5" style={{ paddingTop: SAFE_TOP }}>
                <span className="text-[14px] font-medium tabular-nums" style={{ color: C.soft }}>
                    {Math.floor(seconds / 60)}:{String(seconds % 60).padStart(2, "0")}
                </span>
                <span className="text-[15px] font-semibold">Talking with Bastion</span>
                <span className="text-[14px]" style={{ color: C.soft }}>
                    Emma
                </span>
            </div>
            <div className="relative flex h-[250px] shrink-0 items-center justify-center">
                {[0, 1, 2].map((i) => (
                    <motion.span key={i} className="absolute rounded-full" style={{ width: 150 + i * 46, height: 150 + i * 46, border: `1.5px solid ${C.accent}`, opacity: 0.18 - i * 0.05 }} animate={muted ? { scale: 1 } : { scale: [1, 1.06, 1] }} transition={{ repeat: Infinity, duration: 2.4, delay: i * 0.3 }} />
                ))}
                <motion.span
                    className="relative flex h-[140px] w-[140px] items-center justify-center rounded-full"
                    style={{ background: `radial-gradient(circle at 35% 30%, ${C.accentInk}, ${C.accent} 55%, #8F3F22)`, boxShadow: `0 20px 60px ${C.accent}55` }}
                    animate={muted ? { scale: 0.92 } : speaking === "bastion" ? { scale: [1, 1.08, 0.98, 1.05, 1] } : { scale: [1, 1.03, 1] }}
                    transition={{ repeat: Infinity, duration: speaking === "bastion" ? 1.4 : 2.2 }}
                >
                    <Waveform active={!muted} bars={9} height={40} color="rgba(255,255,255,0.92)" />
                </motion.span>
            </div>
            <div className="relative text-center text-[13.5px] font-medium" style={{ color: C.soft }}>
                {saved ? "Saved one idea" : muted ? "You are muted" : speaking === "bastion" ? "Bastion is talking" : "Listening"}
            </div>
            <div ref={list} className="relative mt-3 flex-1 overflow-y-auto px-6 pb-4" style={{ scrollbarWidth: "none", maskImage: "linear-gradient(transparent, #000 18%)" }}>
                <div className="flex flex-col gap-3 pt-10">
                    <AnimatePresence initial={false}>
                        {lines.slice(0, shown).map((l, i) => (
                            <motion.div key={i} initial={{ opacity: 0, y: 12 }} animate={{ opacity: i < shown - 3 ? 0.45 : 1, y: 0 }} transition={spring}>
                                <div className="text-[12px] font-semibold uppercase tracking-[0.05em]" style={{ color: l.who === "you" ? C.faint : C.accent }}>
                                    {l.who === "you" ? "You" : "Bastion"}
                                </div>
                                <div className="text-[17px] leading-[1.45]" style={{ color: C.ink }}>
                                    {l.text}
                                </div>
                            </motion.div>
                        ))}
                    </AnimatePresence>
                    <AnimatePresence>
                        {saved && (
                            <motion.div initial={{ opacity: 0, scale: 0.94 }} animate={{ opacity: 1, scale: 1 }} className="flex items-center gap-3 rounded-[16px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                                <span className="flex h-[32px] w-[32px] items-center justify-center rounded-full" style={{ background: C.accentSoft }}>
                                    <Lightbulb size={16} color={C.accent} />
                                </span>
                                <span className="min-w-0 flex-1">
                                    <span className="block text-[12.5px]" style={{ color: C.soft }}>
                                        Saved to Ideas
                                    </span>
                                    <span className="block truncate text-[15.5px] font-semibold">{saved.title}</span>
                                </span>
                                <Check size={18} color={C.add} strokeWidth={2.4} />
                            </motion.div>
                        )}
                    </AnimatePresence>
                </div>
            </div>
            <div className="relative flex items-center justify-center gap-6 px-6 pt-3" style={{ paddingBottom: SAFE_BOTTOM + 10 }}>
                <button onClick={() => setMuted((m) => !m)} className="flex h-[60px] w-[60px] items-center justify-center rounded-full" style={{ background: muted ? C.primary : C.card, boxShadow: `0 0 0 1px ${C.line}`, color: muted ? C.onPrimary : C.ink }} aria-label={muted ? "Unmute" : "Mute"} data-shot="talk-mute">
                    {muted ? <MicOff size={22} /> : <Mic size={22} />}
                </button>
                <button onClick={end} disabled={!!saved} className="flex h-[60px] flex-1 items-center justify-center gap-2 rounded-full text-[17px] font-semibold text-white" style={{ background: C.del, maxWidth: 220 }} data-shot="talk-end">
                    {saved ? <Check size={20} /> : <X size={20} strokeWidth={2.4} />}
                    {saved ? "Saved" : "End"}
                </button>
            </div>
        </motion.div>
    );
}

/** After a merge: a short burst, then the question that keeps the drawer clean. */
function Celebration({ workspaceId, onArchive, onKeep }: { workspaceId: string; onArchive: () => void; onKeep: () => void }) {
    const phone = usePhone();
    const w = phone.workspace(workspaceId);
    if (!w) return null;
    const colors = [C.accent, C.merge, "#D49A1A", "#3A78DC", "#8B5CF6"];
    return (
        <motion.div className="absolute inset-0 z-[88] flex items-center justify-center px-6" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
            <div className="absolute inset-0" style={{ background: C.veil, backdropFilter: "blur(16px)", WebkitBackdropFilter: "blur(16px)" }} onClick={onKeep} />
            <motion.div className="relative w-full rounded-[28px] px-6 pb-5 pt-8 text-center" style={{ background: C.card, boxShadow: shadow(0.22, 60, 24) }} initial={{ scale: 0.9, y: 20 }} animate={{ scale: 1, y: 0 }} exit={{ scale: 0.95, opacity: 0 }} transition={spring} data-shot="celebration">
                <div className="relative mx-auto h-[76px] w-[76px]">
                    {Array.from({ length: 16 }, (_, i) => {
                        const angle = (i / 16) * Math.PI * 2;
                        return (
                            <motion.span
                                key={i}
                                className="absolute left-1/2 top-1/2 h-[8px] w-[8px] rounded-full"
                                style={{ background: colors[i % colors.length], marginLeft: -4, marginTop: -4 }}
                                initial={{ x: 0, y: 0, opacity: 1, scale: 0.6 }}
                                animate={{ x: Math.cos(angle) * (70 + (i % 3) * 16), y: Math.sin(angle) * (70 + (i % 3) * 16), opacity: 0, scale: 1 }}
                                transition={{ duration: 1.1, ease: "easeOut", delay: 0.1 }}
                            />
                        );
                    })}
                    <motion.span className="absolute inset-0 flex items-center justify-center rounded-full" style={{ background: `${C.merge}24`, color: C.merge }} initial={{ scale: 0.4, rotate: -30 }} animate={{ scale: 1, rotate: 0 }} transition={{ type: "spring", stiffness: 300, damping: 14 }}>
                        <GitMerge size={34} strokeWidth={2.2} />
                    </motion.span>
                </div>
                <div className="mt-5 text-[26px] leading-[1.2]" style={{ fontFamily: serif }}>
                    Merged into main
                </div>
                <div className="mt-1.5 text-[14px]" style={{ color: C.soft }}>
                    {w.name} · PR #{w.pr} · <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span>
                </div>
                <div className="mt-6 border-t pt-4 text-[15px] font-medium" style={{ borderColor: C.line }}>
                    Archive this workspace?
                </div>
                <div className="mt-0.5 text-[13px]" style={{ color: C.soft }}>
                    Its branch is gone. Archived keeps it if you need it.
                </div>
                <div className="mt-4 flex gap-2">
                    <button onClick={onKeep} className="h-[46px] flex-1 rounded-[14px] text-[16px] font-medium" style={{ background: C.sunk, color: C.ink }} data-shot="celebrate-keep">
                        Keep
                    </button>
                    <button onClick={onArchive} className="flex h-[46px] flex-[1.4] items-center justify-center gap-2 rounded-[14px] text-[16px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot="celebrate-archive">
                        <Archive size={17} />
                        Archive
                    </button>
                </div>
            </motion.div>
        </motion.div>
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
                style={{ background: dark ? "#141413" : C.bg, color: dark ? "#EDEAE4" : C.ink, top: tall ? SAFE_TOP - 6 : undefined, maxHeight: `calc(100% - ${SAFE_TOP - 6}px)`, boxShadow: "0 -10px 40px rgba(0,0,0,0.14)" }}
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
                    <button onClick={onClose} className="flex h-[32px] w-[32px] items-center justify-center rounded-full" style={{ background: dark ? "rgba(255,255,255,0.1)" : C.active }} aria-label="Close" data-shot="sheet-close">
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
                <StageChip stage={w.stage} pr={w.pr} />
            </div>
            <div className="mb-3 flex gap-2 overflow-x-auto" style={{ scrollbarWidth: "none" }}>
                <Chip icon={<SquareTerminal size={15} />} label="Terminal" onClick={onTerminal} />
                {w.pr && <Chip icon={<GitPullRequest size={15} />} label={`PR #${w.pr}`} onClick={onPR} />}
                <Chip icon={<MachineDot id={w.machine} />} label={machines[w.machine].name} />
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
                            <span className="block truncate text-[13.5px]" style={{ color: c.state === "needs-you" ? dot["needs-you"] : C.soft }}>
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
        <button onClick={onClick} disabled={!onClick} className="flex h-[34px] shrink-0 items-center gap-1.5 rounded-full px-3 text-[13.5px] disabled:cursor-default" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.body }}>
            {icon}
            {label}
        </button>
    );
}

function Segmented<T extends string>({ value, options, onChange, id }: { value: T; options: { id: T; label: React.ReactNode }[]; onChange: (v: T) => void; id: string }) {
    return (
        <div className="relative flex rounded-[12px] p-[3px]" style={{ background: C.wash }}>
            {options.map((o) => (
                <button key={o.id} onClick={() => onChange(o.id)} className="relative z-[1] flex h-[38px] flex-1 items-center justify-center gap-2 text-[14px] font-medium" style={{ color: value === o.id ? C.ink : C.soft }} data-shot={`${id}-${o.id}`}>
                    {value === o.id && <motion.span layoutId={`d5-${id}`} className="absolute inset-0 -z-[1] rounded-[9px]" style={{ background: C.seg, boxShadow: `0 1px 4px rgba(${C.shadow},0.14)` }} transition={spring} />}
                    {o.label}
                </button>
            ))}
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
            <Segmented id="effort" value={chat.effort} options={efforts.map((e) => ({ id: e, label: <span className="text-[13px]">{e}</span> }))} onChange={(e) => phone.setChoice(chatId, { effort: e })} />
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
                    <span className="text-[13px]" style={{ fontFamily: mono, color: C.faint }}>
                        /terminal
                    </span>
                </button>
                <button onClick={() => onPick("changes")} className="flex h-[54px] w-full items-center gap-3 px-4 text-left" style={{ borderTop: `0.5px solid ${C.lineStrong}` }} data-shot="plus-changes">
                    <FileDiff size={20} color={C.soft} />
                    <span className="flex-1 text-[16px]">Changes</span>
                    <span className="text-[13px]" style={{ fontFamily: mono, color: C.faint }}>
                        /changes
                    </span>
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
                    className="h-[38px] flex-1 bg-transparent text-[15px] text-[#EDEAE4] outline-none placeholder:text-[#6d6a64]"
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
                                            <div key={i} className="flex whitespace-pre pr-4" style={{ background: l.kind === "add" ? C.addBg : l.kind === "del" ? C.delBg : l.kind === "hunk" ? C.sunk : undefined, color: l.kind === "hunk" ? C.soft : C.body }}>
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

function NewWorkspaceSheet({ project: first, onClose, onMade }: { project?: string; onClose: () => void; onMade: (w: Workspace) => void }) {
    const phone = usePhone();
    const [name, setName] = useState("");
    const [project, setProject] = useState(first ?? projects[0].id);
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
                <input autoFocus value={name} onChange={(e) => setName(e.target.value)} placeholder="What are you building?" className="w-full bg-transparent px-1 text-[26px] outline-none placeholder:text-[var(--d5-ph-big)]" style={{ fontFamily: serif, color: C.ink }} data-shot="new-name" />
                <div className="mt-1 flex h-[20px] items-center gap-1.5 px-1 text-[12.5px]" style={{ color: C.faint, fontFamily: mono }}>
                    <GitBranch size={12} />
                    bern/{slug || "branch-name"}
                </div>

                <FieldLabel>Project</FieldLabel>
                <ProjectPicker value={project} onChange={setProject} />

                <FieldLabel>Runs on</FieldLabel>
                <MachinePicker value={machine} onChange={setMachine} id="new-machine" />

                <FieldLabel>First message</FieldLabel>
                <textarea value={prompt} onChange={(e) => setPrompt(e.target.value)} rows={5} placeholder="Tell the agent what to do. It starts as soon as the workspace is ready." className="w-full resize-none rounded-[16px] p-3.5 text-[16px] leading-[1.45] outline-none placeholder:text-[var(--d5-ph)]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.ink }} data-shot="new-prompt" />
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
                <button key={p.id} onClick={() => onChange(p.id)} className="flex h-[40px] items-center gap-2 rounded-[12px] pl-1.5 pr-3 text-[14.5px]" style={{ background: C.card, boxShadow: `0 0 0 ${value === p.id ? 2 : 1}px ${value === p.id ? C.ink : C.line}`, color: C.ink }} data-shot={`project-${p.id}`}>
                    <ProjectBadge project={p.id} size={28} />
                    {p.name}
                </button>
            ))}
        </div>
    );
}

function MachinePicker({ value, onChange, id }: { value: MachineId; onChange: (m: MachineId) => void; id: string }) {
    return (
        <Segmented
            id={id}
            value={value}
            onChange={onChange}
            options={(Object.keys(machines) as MachineId[]).map((m) => ({
                id: m,
                label: (
                    <>
                        <MachineDot id={m} />
                        {machines[m].name}
                    </>
                ),
            }))}
        />
    );
}

/** The pull request: its checks, the second agent's note, and the merge. */
function PRSheet({ workspace: w, onClose, onMerged }: { workspace: Workspace; onClose: () => void; onMerged: (id: string) => void }) {
    const phone = usePhone();
    const [deleteBranch, setDeleteBranch] = useState(true);
    const [merging, setMerging] = useState(false);
    const running = w.checks === "running" || w.stage === "in-review";
    const checks = [
        { name: "Build", note: "1m 12s" },
        { name: "Tests", note: "42 passed" },
        { name: "Lint and types", note: "No problem" },
    ];
    const merge = () => {
        setMerging(true);
        setTimeout(() => {
            phone.merge(w.id);
            onMerged(w.id);
        }, 900);
    };
    return (
        <div className="flex flex-col px-4" style={{ paddingBottom: SAFE_BOTTOM }} data-shot="pr-sheet">
            <SheetHead title="Pull request" onClose={onClose} />
            <div className="px-1 pt-1">
                <div className="flex items-center gap-2">
                    <StageChip stage={w.stage} pr={w.pr} />
                </div>
                <div className="mt-2 text-[24px] leading-[1.2]" style={{ fontFamily: serif }}>
                    {w.name}
                </div>
                <div className="mt-1.5 flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft, fontFamily: mono }}>
                    <GitBranch size={12} />
                    <span className="truncate">{w.branch}</span>
                    <span style={{ color: C.faint }}>→</span>
                    <span>main</span>
                </div>
            </div>
            <div className="mt-4 overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                {checks.map((c, i) => (
                    <div key={c.name} className="flex h-[46px] items-center gap-3 px-4" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}>
                        {running && i > 0 ? (
                            <motion.span animate={{ rotate: 360 }} transition={{ repeat: Infinity, duration: 1, ease: "linear" }} className="flex">
                                <LoaderCircle size={18} color={dot.working} />
                            </motion.span>
                        ) : (
                            <CircleCheck size={18} color={C.add} />
                        )}
                        <span className="flex-1 text-[15px]">{c.name}</span>
                        <span className="text-[13px]" style={{ color: C.soft }}>
                            {running && i > 0 ? "Running" : c.note}
                        </span>
                    </div>
                ))}
            </div>
            <div className="mt-2 flex gap-3 rounded-[16px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                <span className="flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-full" style={{ background: C.accentSoft }}>
                    <Bot size={16} color={C.accent} />
                </span>
                <span className="min-w-0 flex-1">
                    <span className="block text-[13px] font-medium" style={{ color: C.soft }}>
                        Second agent's review
                    </span>
                    <span className="block text-[14.5px] leading-[1.45]">{w.review?.replace(/^Second agent: /, "") ?? (running ? "Reading the diff…" : "No note. It would merge this as it is.")}</span>
                </span>
            </div>
            <div className="mt-2 flex items-center gap-3 rounded-[16px] px-4 py-3" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                <span className="flex-1">
                    <span className="block text-[15px]">Squash into one commit</span>
                    <span className="block text-[12.5px] tabular-nums" style={{ color: C.soft }}>
                        <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span> · {w.chats.length} chat{w.chats.length > 1 ? "s" : ""} of work
                    </span>
                </span>
                <span className="text-[13px]" style={{ color: C.soft }}>
                    Delete branch
                </span>
                <Toggle on={deleteBranch} onChange={setDeleteBranch} shot="pr-delete-branch" />
            </div>
            {w.stage === "ready-to-merge" ? (
                <button onClick={merge} disabled={merging} className="mt-4 flex h-[54px] items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold text-white" style={{ background: C.merge }} data-shot="squash-merge">
                    {merging ? (
                        <motion.span animate={{ rotate: 360 }} transition={{ repeat: Infinity, duration: 0.9, ease: "linear" }} className="flex">
                            <LoaderCircle size={20} />
                        </motion.span>
                    ) : (
                        <GitMerge size={19} />
                    )}
                    {merging ? "Merging…" : "Squash and merge"}
                </button>
            ) : w.stage === "ready-for-pr" ? (
                <button
                    onClick={() => {
                        phone.createPR(w.id);
                    }}
                    className="mt-4 flex h-[54px] items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold text-white"
                    style={{ background: C.accent }}
                >
                    <GitPullRequest size={19} />
                    Create pull request
                </button>
            ) : (
                <div className="mt-4 flex h-[54px] items-center justify-center gap-2 rounded-[16px] text-[16px] font-medium" style={{ background: C.sunk, color: C.soft }}>
                    <motion.span animate={{ rotate: 360 }} transition={{ repeat: Infinity, duration: 1.2, ease: "linear" }} className="flex">
                        <LoaderCircle size={18} />
                    </motion.span>
                    Merge opens when the checks pass
                </div>
            )}
            <button className="mt-2 flex h-[40px] items-center justify-center gap-1.5 text-[14.5px]" style={{ color: C.accent }}>
                Open on GitHub <ExternalLink size={14} />
            </button>
        </div>
    );
}

function Toggle({ on, onChange, shot }: { on: boolean; onChange: (v: boolean) => void; shot?: string }) {
    return (
        <button onClick={() => onChange(!on)} className="relative h-[31px] w-[51px] shrink-0 rounded-full transition-colors" style={{ background: on ? C.add : C.lineStrong }} role="switch" aria-checked={on} data-shot={shot}>
            <motion.span className="absolute top-[2px] h-[27px] w-[27px] rounded-full bg-white" style={{ boxShadow: "0 2px 6px rgba(0,0,0,0.2)" }} animate={{ left: on ? 22 : 2 }} transition={spring} />
        </button>
    );
}

/** Build it: an idea or a post becomes a workspace, with a note as the agent's first message. */
function BuildSheet({ from, onClose, onMade }: { from: BuildFrom; onClose: () => void; onMade: (w: Workspace) => void }) {
    const phone = usePhone();
    const idea = from.kind === "idea" ? phone.ideas.find((i) => i.id === from.id) : undefined;
    const post = from.kind === "post" ? xPosts.find((p) => p.id === from.id) : undefined;
    const [project, setProject] = useState(post ? "pitwall" : idea?.title.includes("FitFight") || idea?.title.includes("League") ? "fitfight" : "pitwall");
    const [agent, setAgent] = useState(agentsToPick[0]);
    const [machine, setMachine] = useState<MachineId>("home");
    const [note, setNote] = useState("");
    const title = post ? `@${post.handle}: ${post.text.split("\n")[0]}` : (idea?.title ?? "");
    return (
        <div className="flex min-h-0 flex-1 flex-col" data-shot="build-sheet">
            <SheetHead title="Build it" onClose={onClose} />
            <div className="flex-1 overflow-y-auto px-4 pt-1" style={{ scrollbarWidth: "none" }}>
                <div className="flex gap-3 rounded-[16px] p-3.5" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    {post ? (
                        <Avatar post={post} size={36} />
                    ) : (
                        <span className="flex h-[36px] w-[36px] shrink-0 items-center justify-center rounded-full" style={{ background: C.accentSoft }}>
                            <Lightbulb size={17} color={C.accent} />
                        </span>
                    )}
                    <span className="min-w-0 flex-1">
                        <span className="block text-[14px] font-semibold">{post ? post.name : "Idea"}</span>
                        <span className="line-clamp-2 text-[14px] leading-[1.4]" style={{ color: C.body }}>
                            {post ? post.text.split("\n")[0] : idea?.title}
                        </span>
                    </span>
                </div>
                <FieldLabel>Project</FieldLabel>
                <ProjectPicker value={project} onChange={setProject} />
                <FieldLabel>Agent</FieldLabel>
                <Segmented id="build-agent" value={agent} onChange={setAgent} options={agentsToPick.map((a) => ({ id: a, label: a }))} />
                <FieldLabel>Mac</FieldLabel>
                <MachinePicker value={machine} onChange={setMachine} id="build-machine" />
                <FieldLabel>Note</FieldLabel>
                <textarea value={note} onChange={(e) => setNote(e.target.value)} rows={3} placeholder="What should the agent do with it? (optional)" className="w-full resize-none rounded-[16px] p-3.5 text-[16px] leading-[1.45] outline-none placeholder:text-[var(--d5-ph)]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.ink }} data-shot="build-note" />
                <p className="mt-2 px-1 text-[12.5px] leading-[1.5]" style={{ color: C.faint }}>
                    {machines[machine].name} makes a new workspace in {projectById[project].repo}, puts the {post ? "post and its media" : "idea"} in its .context folder, and starts {agent} with your note.
                </p>
            </div>
            <div className="px-4 pt-3" style={{ paddingBottom: SAFE_BOTTOM }}>
                <button onClick={() => onMade(phone.buildIt({ title, from: post ? "x" : "idea", project, agent, machine, note: note.trim() }))} className="flex h-[52px] w-full items-center justify-center gap-2 rounded-[16px] text-[17px] font-semibold" style={{ background: C.primary, color: C.onPrimary }} data-shot="build-start">
                    <Hammer size={18} />
                    Start
                </button>
            </div>
        </div>
    );
}

function SettingsSheet({ onClose }: { onClose: () => void }) {
    const [voice, setVoice] = useState("emma");
    const [music, setMusic] = useState(2);
    const [testing, setTesting] = useState<"idle" | "running" | "done">("idle");
    const [notify, setNotify] = useState({ needs: true, failed: true, done: false, merged: true });
    const test = () => {
        setTesting("running");
        setTimeout(() => setTesting("done"), 1800);
    };
    return (
        <div className="flex min-h-0 flex-1 flex-col" data-shot="settings">
            <SheetHead title="Settings" onClose={onClose} />
            <div className="flex-1 overflow-y-auto px-4 pb-4" style={{ paddingBottom: SAFE_BOTTOM, scrollbarWidth: "none" }}>
                <div className="flex items-center gap-3 px-1 py-3">
                    <span className="flex h-[52px] w-[52px] items-center justify-center rounded-full text-[21px] font-semibold text-white" style={{ background: C.accent }}>
                        M
                    </span>
                    <span>
                        <span className="block text-[19px] font-semibold">Marc</span>
                        <span className="block text-[13.5px]" style={{ color: C.soft }}>
                            Personal · paired with Home Mac
                        </span>
                    </span>
                </div>

                <GroupTitle>Claude accounts</GroupTitle>
                <Card>
                    {accounts.map((a, i) => (
                        <div key={a.name} className={i ? "mt-4 border-t pt-4" : ""} style={{ borderColor: C.line }}>
                            <div className="flex items-baseline justify-between">
                                <span className="text-[15px] font-medium">{a.name}</span>
                                <span className="text-[12.5px]" style={{ color: C.soft }}>
                                    {a.org} · {a.plan}
                                    {i === 0 ? " · in use" : ""}
                                </span>
                            </div>
                            <Meter label="5-hour window" value={a.fiveHour} note={`resets ${a.fiveHourReset}`} />
                            <Meter label="This week" value={a.week} note={`resets ${a.weekReset}`} />
                        </div>
                    ))}
                </Card>

                <GroupTitle>Voice</GroupTitle>
                <div className="overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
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
                </div>
                <div className="mb-2 mt-4 px-1 text-[13px]" style={{ color: C.soft }}>
                    Your music while you talk
                </div>
                <Segmented id="music" value={String(music)} onChange={(v) => setMusic(Number(v))} options={musicSteps.map((s, i) => ({ id: String(i), label: <span className="text-[12.5px]">{["Keep", "A little", "More", "A lot"][i] ?? s}</span> }))} />
                <p className="mt-2 px-1 text-[12.5px]" style={{ color: C.faint }}>
                    {musicSteps[music]}, only while you or Bastion speak.
                </p>

                <GroupTitle
                    right={
                        <button onClick={test} className="flex h-[28px] items-center gap-1.5 rounded-full px-3 text-[13px] font-medium" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}`, color: C.ink }} data-shot="network-test">
                            {testing === "running" ? (
                                <motion.span animate={{ rotate: 360 }} transition={{ repeat: Infinity, duration: 0.9, ease: "linear" }} className="flex">
                                    <LoaderCircle size={13} />
                                </motion.span>
                            ) : (
                                <Wifi size={13} />
                            )}
                            {testing === "running" ? "Testing" : "Test all"}
                        </button>
                    }
                >
                    Network
                </GroupTitle>
                <div className="overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    {network.map((d, i) => (
                        <div key={d.name} className="flex items-center gap-3 px-4 py-2.5" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined, opacity: "offline" in d && d.offline ? 0.5 : 1 }}>
                            <span className="flex h-[32px] w-[32px] items-center justify-center rounded-[9px]" style={{ background: C.wash }}>
                                {d.kind === "phone" ? <Smartphone size={16} color={C.soft} /> : <Monitor size={16} color={C.soft} />}
                            </span>
                            <span className="min-w-0 flex-1">
                                <span className="block truncate text-[15px]">{d.name}</span>
                                <span className="block truncate text-[12px]" style={{ color: C.soft }}>
                                    {d.state}
                                </span>
                            </span>
                            {"down" in d && d.down ? (
                                <span className="text-right text-[12px] tabular-nums leading-[1.35]" style={{ color: C.body }}>
                                    ↓ {testing === "done" ? (Number(d.down) * 1.04).toFixed(1) : d.down} Mbit/s
                                    <br />↑ {d.up} Mbit/s
                                </span>
                            ) : null}
                        </div>
                    ))}
                </div>

                <GroupTitle>Notifications</GroupTitle>
                <div className="overflow-hidden rounded-[16px]" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    {(
                        [
                            ["needs", "An agent needs me", "Approvals and questions"],
                            ["failed", "An agent stopped", "Limits and errors"],
                            ["merged", "A pull request is ready", "Checks passed, ready to merge"],
                            ["done", "An agent finished", "Every turn that ends"],
                        ] as const
                    ).map(([key, label, note], i) => (
                        <div key={key} className="flex items-center gap-3 px-4 py-2.5" style={{ borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}>
                            <Bell size={16} color={C.soft} />
                            <span className="flex-1">
                                <span className="block text-[15px]">{label}</span>
                                <span className="block text-[12px]" style={{ color: C.soft }}>
                                    {note}
                                </span>
                            </span>
                            <Toggle on={notify[key]} onChange={(v) => setNotify((n) => ({ ...n, [key]: v }))} shot={`notify-${key}`} />
                        </div>
                    ))}
                </div>
            </div>
        </div>
    );
}

function GroupTitle({ children, right }: { children: React.ReactNode; right?: React.ReactNode }) {
    return (
        <div className="mb-2 mt-6 flex items-center justify-between px-1">
            <span className="text-[13px] font-semibold uppercase tracking-[0.06em]" style={{ color: C.faint }}>
                {children}
            </span>
            {right}
        </div>
    );
}

function MachinesSheet({ onClose }: { onClose: () => void }) {
    const phone = usePhone();
    return (
        <div className="flex flex-col px-4" style={{ paddingBottom: SAFE_BOTTOM }} data-shot="machines">
            <SheetHead title="Machines" onClose={onClose} />
            <div className="flex flex-col gap-2 pt-1">
                {(Object.keys(machines) as MachineId[]).map((id) => {
                    const m = machines[id];
                    const mine = phone.active.filter((w) => w.machine === id);
                    const working = mine.filter((w) => w.state === "working").length;
                    const needs = mine.filter((w) => w.state === "needs-you").length;
                    return (
                        <div key={id} className="rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                            <div className="flex items-center gap-3">
                                <span className="flex h-[42px] w-[42px] items-center justify-center rounded-[12px]" style={{ background: `${m.color}22` }}>
                                    <Monitor size={21} color={m.color} />
                                </span>
                                <span className="min-w-0 flex-1">
                                    <span className="block text-[17px] font-semibold">{m.name}</span>
                                    <span className="flex items-center gap-1.5 text-[13px]" style={{ color: C.soft }}>
                                        <span className="h-[7px] w-[7px] rounded-full" style={{ background: m.online ? C.add : C.del }} />
                                        <span style={{ color: m.online ? C.add : C.del }}>{m.online ? "Connected" : "Not connected"}</span>· {id === "home" ? "home-mac" : "work-mac"}
                                    </span>
                                </span>
                            </div>
                            <div className="mt-3 text-[13.5px]" style={{ color: C.body }}>
                                {mine.length} workspaces · {working} working{needs ? ` · ${needs} needs you` : ""}
                            </div>
                            <div className="mt-3 flex flex-col gap-2">
                                <MiniBar label="CPU" value={m.cpu} />
                                <MiniBar label="RAM" value={m.memory} />
                            </div>
                        </div>
                    );
                })}
                <div className="flex items-center gap-3 rounded-[18px] p-4" style={{ background: C.card, boxShadow: `0 0 0 1px ${C.line}` }}>
                    <span className="flex h-[42px] w-[42px] items-center justify-center rounded-[12px]" style={{ background: C.wash }}>
                        <Smartphone size={20} color={C.soft} />
                    </span>
                    <span>
                        <span className="block text-[16px] font-semibold">This iPhone</span>
                        <span className="block text-[13px]" style={{ color: C.soft }}>
                            Screen only · the work runs on your Macs
                        </span>
                    </span>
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
        <button onClick={onClick} className="flex h-[44px] w-[44px] shrink-0 items-center justify-center rounded-full" aria-label={label} data-shot={shot} data-nopull={shot === "menu" ? true : undefined} style={{ color: C.ink }}>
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
                <circle cx="17" cy="17" r={r} fill="none" stroke={C.ring} strokeWidth="3" />
                <circle cx="17" cy="17" r={r} fill="none" stroke={C.accent} strokeWidth="3" strokeDasharray={c} strokeDashoffset={c * (1 - value / 100)} strokeLinecap="round" />
            </svg>
            <span className="absolute text-[9.5px] font-semibold tabular-nums" style={{ color: C.body }}>
                {value}%
            </span>
        </span>
    );
}
