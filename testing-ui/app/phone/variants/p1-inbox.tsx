"use client";

// P1 Inbox: the phone as a triage tool. The first screen answers "what needs me?", and most answers
// (allow, retry, mark read, archive) happen right there, without opening a chat.

import { AnimatePresence, motion, useDragControls, type PanInfo } from "framer-motion";
import {
    Archive,
    ArrowUp,
    Bot,
    Check,
    ChevronDown,
    ChevronLeft,
    ChevronRight,
    CircleCheck,
    CircleX,
    Ellipsis,
    FileText,
    GitBranch,
    GitMerge,
    GitPullRequest,
    Globe,
    Inbox as InboxIcon,
    LayoutList,
    Loader,
    MailOpen,
    PencilLine,
    Pin,
    PinOff,
    Play,
    Plus,
    RotateCcw,
    Search,
    Square,
    SquareTerminal,
    TriangleAlert,
    X,
    Zap,
} from "lucide-react";
import { useEffect, useRef, useState } from "react";
import {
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
    quickReplies,
    stateColor,
    stateLabel,
    terminalKeys,
    terminalLines,
    terminalTabs,
    today,
    type Approval,
    type Block,
    type ChangedFile,
    type Chat,
    type MachineId,
    type ToolKind,
    type ToolStep,
    type Workspace,
} from "../data";
import { Rich, SAFE_BOTTOM, SAFE_TOP, SwipeRow } from "../kit";
import { usePhone } from "../state";
import type { PhoneMeta } from "./index";

export const meta: PhoneMeta = {
    id: "p1",
    name: "Inbox",
    inspiredBy: "Linear, Superhuman, Things 3",
    idea: "The phone is where you answer your agents, not where you browse them. The first screen is an inbox of what needs you, and each card holds its own answer: allow the command, retry on the other account, mark it read. A swipe right answers, a swipe left archives, and an empty inbox means you are free.",
    tryThis: [
        "Swipe the Standings card right to allow its command, or tap Allow",
        "Swipe any card left to archive it, then tap Undo",
        "Clear every card to reach inbox zero",
        "Open a chat, tap its title to switch chats or start a new one",
        "Tap the tools line to see each step, then Opus 5.5 to change the model",
        "Tap + to start a new workspace",
    ],
    tone: "light",
    background: "#0f0f0e",
};

// Palette ------------------------------------------------------------------------------------------------------------

const C = {
    bg: "#0f0f0e",
    card: "#191918",
    raised: "#222220",
    hover: "#2a2a28",
    line: "rgba(255,255,255,0.07)",
    lineStrong: "rgba(255,255,255,0.12)",
    text: "#f3f2ef",
    body: "#d6d4cf",
    soft: "#a3a19b",
    mute: "#73716b",
    faint: "#4a4945",
    accent: "#8b7cf7",
    accentSoft: "rgba(139,124,247,0.16)",
    add: "#6fd49a",
    del: "#f0766b",
    allow: "#34c27a",
    archive: "#6b5bd6",
    pin: "#e9a23b",
};
const mono = "var(--font-sf-mono)";
const spring = { type: "spring" as const, stiffness: 420, damping: 40 };

type Tab = "inbox" | "workspaces" | "dashboard";
type Route = { kind: "chat"; workspaceId: string; chatId: string } | { kind: "terminal"; workspaceId: string } | { kind: "archived" };

/** The chat to open for a workspace: the one in its most urgent state. */
const chatToOpen = (w: Workspace) => w.chats.find((c) => c.state === w.state) ?? w.chats[0];
const waitingApproval = (blocks: Block[]): Approval | undefined => {
    for (const b of blocks) if (b.kind === "approval" && b.approval.status === "waiting") return b.approval;
};

// The design ---------------------------------------------------------------------------------------------------------

export default function Design() {
    const phone = usePhone();
    const [tab, setTab] = useState<Tab>("inbox");
    const [stack, setStack] = useState<Route[]>([]);
    const [creating, setCreating] = useState(false);
    const [flash, setFlash] = useState<string | null>(null);

    useEffect(() => {
        if (!flash) return;
        const t = setTimeout(() => setFlash(null), 2600);
        return () => clearTimeout(t);
    }, [flash]);

    const open = (w: Workspace, chatId?: string) => {
        if (w.state === "unread") phone.markRead(w.id);
        setStack((s) => [...s, { kind: "chat", workspaceId: w.id, chatId: chatId ?? chatToOpen(w).id }]);
    };
    const push = (route: Route) => setStack((s) => [...s, route]);
    const pop = () => setStack((s) => s.slice(0, -1));
    const replaceTop = (route: Route) => setStack((s) => [...s.slice(0, -1), route]);
    const backLabel = (i: number) => {
        const below = stack[i - 1];
        if (below?.kind === "chat") return "Chat";
        if (below?.kind === "archived") return "Archived";
        return tab === "inbox" ? "Inbox" : tab === "workspaces" ? "Workspaces" : "Today";
    };

    return (
        <div className="relative h-full w-full select-none overflow-hidden [&_button]:outline-none [&_input]:select-text [&_textarea]:select-text" style={{ background: C.bg, color: C.text }}>
            <motion.div className="absolute inset-0" animate={{ x: stack.length ? -80 : 0, opacity: stack.length ? 0.6 : 1 }} transition={spring}>
                {tab === "inbox" && <InboxTab open={open} onFlash={setFlash} goWorkspaces={() => setTab("workspaces")} />}
                {tab === "workspaces" && <WorkspacesTab open={open} openArchived={() => push({ kind: "archived" })} />}
                {tab === "dashboard" && <DashboardTab open={open} />}
                <div className="pointer-events-none absolute inset-x-0 top-0 z-20" style={{ height: SAFE_TOP, background: "linear-gradient(#0f0f0e 55%, rgba(15,15,14,0))" }} />
                <TabBar tab={tab} setTab={setTab} onNew={() => setCreating(true)} hidden={stack.length > 0} />
            </motion.div>

            <AnimatePresence>
                {stack.map((route, i) => (
                    <Pushed key={`${i}-${route.kind}`} onBack={pop}>
                        {route.kind === "chat" && (
                            <ChatScreen
                                workspaceId={route.workspaceId}
                                chatId={route.chatId}
                                back={backLabel(i)}
                                onBack={pop}
                                onSwitch={(chatId) => replaceTop({ ...route, chatId })}
                                onTerminal={() => push({ kind: "terminal", workspaceId: route.workspaceId })}
                            />
                        )}
                        {route.kind === "terminal" && <TerminalScreen workspaceId={route.workspaceId} back={backLabel(i)} onBack={pop} />}
                        {route.kind === "archived" && <ArchivedScreen back={backLabel(i)} onBack={pop} open={open} />}
                    </Pushed>
                ))}
            </AnimatePresence>

            <Toast flash={flash} lifted={stack.length === 0} />

            <AnimatePresence>
                {creating && (
                    <NewWorkspaceSheet
                        onClose={() => setCreating(false)}
                        onCreate={(w) => {
                            setCreating(false);
                            setTimeout(() => open(w), 250);
                        }}
                    />
                )}
            </AnimatePresence>
        </div>
    );
}

// Navigation ---------------------------------------------------------------------------------------------------------

/** A screen pushed over the tabs. A drag from the left edge takes it back, as on the phone. */
function Pushed({ children, onBack }: { children: React.ReactNode; onBack: () => void }) {
    const controls = useDragControls();
    return (
        <motion.div
            className="absolute inset-0 z-20 shadow-[-20px_0_40px_rgba(0,0,0,.45)]"
            style={{ background: C.bg }}
            initial={{ x: "100%" }}
            animate={{ x: 0 }}
            exit={{ x: "100%" }}
            transition={spring}
            drag="x"
            dragControls={controls}
            dragListener={false}
            dragConstraints={{ left: 0, right: 402 }}
            dragElastic={0}
            onDragEnd={(_, info: PanInfo) => (info.offset.x > 120 || info.velocity.x > 500 ? onBack() : undefined)}
        >
            {children}
            <div className="absolute inset-y-0 left-0 z-30 w-[18px]" onPointerDown={(e) => controls.start(e)} style={{ touchAction: "none" }} />
        </motion.div>
    );
}

function TabBar({ tab, setTab, onNew, hidden }: { tab: Tab; setTab: (t: Tab) => void; onNew: () => void; hidden: boolean }) {
    const { needsYou, active } = usePhone();
    const inboxCount = needsYou.length + active.filter((w) => w.state === "unread").length;
    const items: { id: Tab; label: string; icon: React.ReactNode }[] = [
        { id: "inbox", label: "Inbox", icon: <InboxIcon size={21} strokeWidth={2} /> },
        { id: "workspaces", label: "Workspaces", icon: <LayoutList size={21} strokeWidth={2} /> },
        { id: "dashboard", label: "Today", icon: <Zap size={21} strokeWidth={2} /> },
    ];
    return (
        <motion.div className="absolute inset-x-0 z-30 flex items-center justify-center gap-3 px-5" style={{ bottom: SAFE_BOTTOM - 8 }} animate={{ y: hidden ? 120 : 0 }} transition={spring}>
            <div className="flex flex-1 items-center rounded-full p-[5px]" style={glass}>
                {items.map((item) => {
                    const on = item.id === tab;
                    return (
                        <button key={item.id} data-shot={`tab-${item.id}`} onClick={() => setTab(item.id)} className="relative flex h-[54px] flex-1 flex-col items-center justify-center gap-[2px] rounded-full">
                            {on && <motion.span layoutId="p1-tab" className="absolute inset-0 rounded-full" style={{ background: "rgba(255,255,255,0.1)" }} transition={spring} />}
                            <span className="relative" style={{ color: on ? C.text : C.soft }}>
                                {item.icon}
                                {item.id === "inbox" && inboxCount > 0 && (
                                    <span className="absolute -right-[9px] -top-[5px] flex h-[16px] min-w-[16px] items-center justify-center rounded-full px-[4px] text-[10.5px] font-semibold text-white" style={{ background: stateColor["needs-you"] }}>
                                        {inboxCount}
                                    </span>
                                )}
                            </span>
                            <span className="relative text-[10.5px] font-semibold" style={{ color: on ? C.text : C.soft }}>
                                {item.label}
                            </span>
                        </button>
                    );
                })}
            </div>
            <motion.button whileTap={{ scale: 0.9 }} data-shot="new-workspace" onClick={onNew} aria-label="New workspace" className="flex h-[64px] w-[64px] shrink-0 items-center justify-center rounded-full" style={{ ...glass, color: C.text }}>
                <Plus size={26} strokeWidth={2.2} />
            </motion.button>
        </motion.div>
    );
}

const glass: React.CSSProperties = {
    background: "rgba(44,43,40,0.62)",
    backdropFilter: "blur(22px) saturate(170%)",
    WebkitBackdropFilter: "blur(22px) saturate(170%)",
    boxShadow: "inset 0 0.5px 0 rgba(255,255,255,0.18), 0 0 0 0.5px rgba(255,255,255,0.08), 0 12px 32px rgba(0,0,0,0.45)",
};

function Toast({ flash, lifted }: { flash: string | null; lifted: boolean }) {
    const { lastArchived, undoArchive } = usePhone();
    const text = lastArchived ? `Archived “${lastArchived.name}”` : flash;
    return (
        <AnimatePresence>
            {text && (
                <motion.div
                    key={text}
                    initial={{ y: 30, opacity: 0, scale: 0.96 }}
                    animate={{ y: 0, opacity: 1, scale: 1 }}
                    exit={{ y: 20, opacity: 0 }}
                    transition={spring}
                    className="absolute inset-x-4 z-50 flex h-[50px] items-center gap-3 rounded-[18px] pl-4 pr-2 text-[14.5px]"
                    style={{ ...glass, background: "rgba(52,51,48,0.86)", bottom: lifted ? SAFE_BOTTOM + 78 : SAFE_BOTTOM + 70 }}
                >
                    {lastArchived ? <Archive size={17} color={C.soft} /> : <Check size={17} color={C.allow} strokeWidth={2.6} />}
                    <span className="flex-1 truncate">{text}</span>
                    {lastArchived && (
                        <button data-shot="undo" onClick={undoArchive} className="h-[36px] rounded-full px-4 text-[14.5px] font-semibold" style={{ color: C.accent }}>
                            Undo
                        </button>
                    )}
                </motion.div>
            )}
        </AnimatePresence>
    );
}

function LargeTitle({ title, sub, right }: { title: string; sub?: React.ReactNode; right?: React.ReactNode }) {
    return (
        <div className="px-5 pb-3" style={{ paddingTop: SAFE_TOP + 14 }}>
            <div className="flex items-end justify-between">
                <h1 className="text-[34px] font-bold leading-[1.1] tracking-[-0.025em]">{title}</h1>
                {right}
            </div>
            {sub && <div className="mt-1 text-[15px]" style={{ color: C.soft }}>{sub}</div>}
        </div>
    );
}

// Small parts --------------------------------------------------------------------------------------------------------

function Dot({ color, size = 8, pulse }: { color: string; size?: number; pulse?: boolean }) {
    return (
        <span className="relative inline-flex shrink-0" style={{ width: size, height: size }}>
            {pulse && <motion.span className="absolute inset-0 rounded-full" style={{ background: color }} animate={{ scale: [1, 2.2], opacity: [0.5, 0] }} transition={{ duration: 1.6, repeat: Infinity, ease: "easeOut" }} />}
            <span className="relative h-full w-full rounded-full" style={{ background: color }} />
        </span>
    );
}

function ProjectTile({ id, size = 36, state, ring = C.card }: { id: string; size?: number; state?: Workspace["state"]; ring?: string }) {
    const p = projectById[id];
    return (
        <span className="relative inline-flex shrink-0 items-center justify-center font-semibold" style={{ width: size, height: size, borderRadius: size * 0.3, background: `${p.color}22`, color: p.color, fontSize: size * 0.42 }}>
            {p.letter}
            {state && state !== "idle" && (
                <span className="absolute -bottom-[3px] -right-[3px] flex h-[14px] w-[14px] items-center justify-center rounded-full" style={{ background: ring }}>
                    <Dot color={stateColor[state]} size={9} pulse={state === "working"} />
                </span>
            )}
        </span>
    );
}

function MachineTag({ id }: { id: MachineId }) {
    const m = machines[id];
    return (
        <span className="inline-flex items-center gap-[5px]" style={{ color: C.soft }}>
            <Dot color={m.color} size={6} />
            {m.short}
        </span>
    );
}

function Counts({ added, removed, size = 12.5 }: { added: number; removed: number; size?: number }) {
    if (!added && !removed) return null;
    return (
        <span className="tabular-nums" style={{ fontFamily: mono, fontSize: size }}>
            <span style={{ color: C.add }}>+{count(added)}</span> <span style={{ color: C.del }}>−{count(removed)}</span>
        </span>
    );
}

function Shimmer({ text, size = 15 }: { text: string; size?: number }) {
    return (
        <motion.span
            className="inline-block bg-clip-text text-transparent"
            style={{ fontSize: size, backgroundImage: `linear-gradient(90deg, ${C.mute} 0%, ${C.mute} 35%, ${C.text} 50%, ${C.mute} 65%, ${C.mute} 100%)`, backgroundSize: "250% 100%", WebkitBackgroundClip: "text" }}
            animate={{ backgroundPositionX: ["100%", "-150%"] }}
            transition={{ duration: 1.8, repeat: Infinity, ease: "linear" }}
        >
            {text}
        </motion.span>
    );
}

function Pill({ children, onClick, tone = "plain", shot, grow }: { children: React.ReactNode; onClick: () => void; tone?: "plain" | "primary" | "danger" | "accent"; shot?: string; grow?: boolean }) {
    const style: React.CSSProperties =
        tone === "primary" ? { background: C.text, color: "#111" } : tone === "accent" ? { background: C.accent, color: "#fff" } : tone === "danger" ? { background: "rgba(240,118,107,0.14)", color: C.del } : { background: C.raised, color: C.text };
    return (
        <motion.button whileTap={{ scale: 0.96 }} data-shot={shot} onClick={onClick} className={`flex h-[40px] items-center justify-center gap-[6px] rounded-full px-4 text-[14.5px] font-semibold ${grow ? "flex-1" : ""}`} style={style}>
            {children}
        </motion.button>
    );
}

// Inbox --------------------------------------------------------------------------------------------------------------

function InboxTab({ open, onFlash, goWorkspaces }: { open: (w: Workspace) => void; onFlash: (s: string) => void; goWorkspaces: () => void }) {
    const phone = usePhone();
    const items = phone.active.filter((w) => w.state === "needs-you" || w.state === "failed" || w.state === "unread");
    const working = phone.active.filter((w) => w.state === "working");
    const approvals = items.filter((w) => w.state === "needs-you").length;
    const failed = items.filter((w) => w.state === "failed").length;
    const finished = items.filter((w) => w.state === "unread").length;
    const sub = [approvals && `${approvals} to approve`, failed && `${failed} stopped`, finished && `${finished} finished`].filter(Boolean).join(" · ");

    return (
        <div className="h-full overflow-y-auto pb-[140px]" style={{ scrollbarWidth: "none" }}>
            <LargeTitle title="Inbox" sub={items.length ? sub : "Nothing needs you"} right={<MachinesOnline />} />
            <div className="flex flex-col gap-3 px-4 pt-1">
                <AnimatePresence initial={false} mode="popLayout">
                    {items.map((w) => (
                        <motion.div key={w.id} layout initial={{ opacity: 0, scale: 0.96 }} animate={{ opacity: 1, scale: 1 }} exit={{ opacity: 0, height: 0, marginBottom: -12, transition: { duration: 0.25 } }} transition={spring}>
                            <TriageCard w={w} open={open} onFlash={onFlash} />
                        </motion.div>
                    ))}
                </AnimatePresence>
                {items.length === 0 && <InboxZero working={working.length} goWorkspaces={goWorkspaces} />}
            </div>
            {working.length > 0 && (
                <div className="mt-7 px-4">
                    <SectionHead label="Working now" count={working.length} />
                    <div className="overflow-hidden rounded-[18px]" style={{ background: C.card }}>
                        {working.map((w, i) => (
                            <button key={w.id} onClick={() => open(w)} className="flex w-full items-center gap-3 px-4 py-[11px] text-left active:bg-white/5" style={{ borderTop: i ? `0.5px solid ${C.line}` : undefined }}>
                                <ProjectTile id={w.project} size={30} state={w.state} />
                                <span className="min-w-0 flex-1">
                                    <span className="block truncate text-[15px] font-medium">{w.name}</span>
                                    <Shimmer text={w.detail} size={13.5} />
                                </span>
                                <span className="text-[13px]" style={{ color: C.mute }}>
                                    {w.age}
                                </span>
                            </button>
                        ))}
                    </div>
                </div>
            )}
        </div>
    );
}

function MachinesOnline() {
    return (
        <span className="mb-[6px] flex items-center gap-[6px] rounded-full px-3 py-[6px] text-[12.5px] font-medium" style={{ background: C.card, color: C.soft }}>
            <Dot color={machines.home.color} size={6} />
            <Dot color={machines.work.color} size={6} />
            2 Macs
        </span>
    );
}

function SectionHead({ label, count: n, right }: { label: string; count?: number; right?: React.ReactNode }) {
    return (
        <div className="mb-2 flex items-center justify-between px-1">
            <span className="text-[13px] font-semibold uppercase tracking-[0.06em]" style={{ color: C.mute }}>
                {label}
                {n !== undefined && <span className="ml-2" style={{ color: C.faint }}>{n}</span>}
            </span>
            {right}
        </div>
    );
}

function TriageCard({ w, open, onFlash }: { w: Workspace; open: (w: Workspace) => void; onFlash: (s: string) => void }) {
    const phone = usePhone();
    const chat = chatToOpen(w);
    const approval = w.state === "needs-you" ? waitingApproval(phone.blocks(chat.id)) : undefined;
    const allow = () => {
        if (!approval) return open(w);
        phone.answer(chat.id, approval.id, true);
        onFlash(`Allowed on ${machines[approval.machine].name}`);
    };
    const retry = () => {
        phone.send(chat.id, "Continue on Claude account a.");
        onFlash("Retrying on Claude account a");
    };
    const primary =
        w.state === "needs-you"
            ? { id: "allow", label: "Allow", icon: <Check size={22} strokeWidth={2.6} />, color: C.allow, onAction: allow }
            : w.state === "failed"
              ? { id: "retry", label: "Retry", icon: <RotateCcw size={21} strokeWidth={2.4} />, color: C.accent, onAction: retry }
              : { id: "read", label: "Read", icon: <MailOpen size={21} strokeWidth={2.2} />, color: "#4f86e8", onAction: () => phone.markRead(w.id) };

    const kind = w.state === "needs-you" ? "Approve a command" : w.state === "failed" ? "Stopped" : "Finished";
    return (
        <SwipeRow radius={22} leading={[primary]} trailing={[{ id: "archive", label: "Archive", icon: <Archive size={21} strokeWidth={2.2} />, color: C.archive, onAction: () => phone.archive(w.id) }]} actionWidth={84}>
            <div className="rounded-[22px] p-4" style={{ background: C.card, boxShadow: w.state === "needs-you" ? `inset 0 0 0 1px ${stateColor["needs-you"]}40` : `inset 0 0 0 0.5px ${C.line}` }} data-shot={`card-${w.id}`}>
                <button onClick={() => open(w)} className="flex w-full items-start gap-3 text-left">
                    <ProjectTile id={w.project} size={38} />
                    <span className="min-w-0 flex-1">
                        <span className="flex items-center gap-2 text-[12.5px] font-semibold" style={{ color: stateColor[w.state] }}>
                            {w.state === "failed" ? <TriangleAlert size={13} strokeWidth={2.4} /> : <Dot color={stateColor[w.state]} size={7} pulse={w.state === "needs-you"} />}
                            {kind}
                            <span className="ml-auto font-normal" style={{ color: C.mute }}>
                                {w.age}
                            </span>
                        </span>
                        <span className="mt-[2px] block truncate text-[17px] font-semibold tracking-[-0.01em]">{w.name}</span>
                        <span className="mt-[1px] flex items-center gap-2 text-[13px]" style={{ color: C.mute }}>
                            <span className="truncate">{chat.title}</span>·<MachineTag id={w.machine} />
                        </span>
                    </span>
                </button>

                {approval ? (
                    <div className="mt-3">
                        <div className="text-[14.5px] leading-[1.4]" style={{ color: C.body }}>
                            {approval.detail}
                        </div>
                        <div className="mt-2 truncate rounded-[12px] px-3 py-[10px] text-[13.5px]" style={{ fontFamily: mono, background: "#0b0b0a", color: C.text, boxShadow: `inset 0 0 0 0.5px ${C.line}` }}>
                            <span style={{ color: C.mute }}>$ </span>
                            {approval.command}
                        </div>
                    </div>
                ) : (
                    <div className="mt-3 text-[14.5px] leading-[1.42]" style={{ color: w.state === "failed" ? C.body : C.body }}>
                        {w.state === "failed" ? "Claude account b hit its 5-hour limit. It resets at 4:10 AM; account a is at 4%." : chat.preview}
                    </div>
                )}

                <div className="mt-3 flex gap-2">
                    {w.state === "needs-you" && (
                        <>
                            <Pill tone="plain" onClick={() => approval && phone.answer(chat.id, approval.id, false)} grow shot={`deny-${w.id}`}>
                                Deny
                            </Pill>
                            <Pill tone="primary" onClick={allow} grow shot={`allow-${w.id}`}>
                                Allow
                            </Pill>
                        </>
                    )}
                    {w.state === "failed" && (
                        <>
                            <Pill onClick={() => open(w)}>Open</Pill>
                            <Pill tone="accent" onClick={retry} grow shot={`retry-${w.id}`}>
                                <RotateCcw size={15} strokeWidth={2.4} /> Retry on account a
                            </Pill>
                        </>
                    )}
                    {w.state === "unread" && (
                        <>
                            <Pill onClick={() => phone.markRead(w.id)} grow shot={`read-${w.id}`}>
                                Mark read
                            </Pill>
                            <Pill tone="primary" onClick={() => open(w)} grow>
                                Open chat
                            </Pill>
                        </>
                    )}
                </div>
            </div>
        </SwipeRow>
    );
}

function InboxZero({ working, goWorkspaces }: { working: number; goWorkspaces: () => void }) {
    return (
        <motion.div initial={{ opacity: 0, y: 12 }} animate={{ opacity: 1, y: 0 }} transition={{ ...spring, delay: 0.15 }} className="flex flex-col items-center px-6 pb-4 pt-14 text-center" data-shot="inbox-zero">
            <div className="relative flex h-[112px] w-[112px] items-center justify-center">
                {[0, 1, 2].map((i) => (
                    <motion.span key={i} className="absolute inset-0 rounded-full" style={{ border: `1.5px solid ${C.accent}` }} initial={{ scale: 0.6, opacity: 0.7 }} animate={{ scale: 1.7, opacity: 0 }} transition={{ duration: 2.4, delay: i * 0.8, repeat: Infinity, ease: "easeOut" }} />
                ))}
                <motion.span initial={{ scale: 0 }} animate={{ scale: 1 }} transition={{ type: "spring", stiffness: 300, damping: 14, delay: 0.2 }} className="flex h-[84px] w-[84px] items-center justify-center rounded-full" style={{ background: `radial-gradient(circle at 30% 25%, #a99cff, ${C.accent} 55%, #5b4bd0)`, boxShadow: `0 12px 40px ${C.accent}66` }}>
                    <motion.svg width="40" height="40" viewBox="0 0 24 24" fill="none" stroke="#fff" strokeWidth="2.8" strokeLinecap="round" strokeLinejoin="round">
                        <motion.path d="M5 12.5l4.5 4.5L19 7.5" initial={{ pathLength: 0 }} animate={{ pathLength: 1 }} transition={{ delay: 0.45, duration: 0.45 }} />
                    </motion.svg>
                </motion.span>
            </div>
            <div className="mt-7 text-[24px] font-bold tracking-[-0.02em]">You’re clear</div>
            <div className="mt-2 max-w-[270px] text-[15px] leading-[1.45]" style={{ color: C.soft }}>
                {working ? `Nothing needs you. ${working} ${working === 1 ? "agent is" : "agents are"} still working, and you’ll get a push when one asks.` : "Nothing needs you, and no agent is working."}
            </div>
            <button onClick={goWorkspaces} className="mt-5 flex h-[40px] items-center gap-1 rounded-full px-4 text-[14.5px] font-semibold" style={{ background: C.accentSoft, color: C.accent }}>
                See all workspaces <ChevronRight size={16} strokeWidth={2.4} />
            </button>
        </motion.div>
    );
}

// Workspaces ---------------------------------------------------------------------------------------------------------

function WorkspacesTab({ open, openArchived }: { open: (w: Workspace) => void; openArchived: () => void }) {
    const phone = usePhone();
    const [query, setQuery] = useState("");
    const q = query.trim().toLowerCase();
    const shown = phone.active.filter((w) => !q || w.name.toLowerCase().includes(q) || w.branch.includes(q) || projectById[w.project].name.toLowerCase().includes(q));
    const pinned = shown.filter((w) => w.pinned);
    const sections = [{ id: "pinned", label: "Pinned", items: pinned }, ...groups.map((g) => ({ id: g.id, label: g.label, items: shown.filter((w) => !w.pinned && w.group === g.id) }))].filter((s) => s.items.length);

    return (
        <div className="h-full overflow-y-auto pb-[140px]" style={{ scrollbarWidth: "none" }}>
            <LargeTitle title="Workspaces" />
            <div className="px-4 pb-2">
                <label className="flex h-[40px] items-center gap-2 rounded-[12px] px-3" style={{ background: C.card }}>
                    <Search size={17} color={C.mute} />
                    <input value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Search workspaces and branches" className="flex-1 bg-transparent text-[16px] outline-none placeholder:text-[#73716b]" data-shot="search" />
                    {query && (
                        <button onClick={() => setQuery("")} aria-label="Clear">
                            <X size={16} color={C.mute} />
                        </button>
                    )}
                </label>
            </div>
            {sections.map((s) => (
                <div key={s.id} className="mt-4 px-4">
                    <SectionHead label={s.label} count={s.items.length} />
                    <div className="overflow-hidden rounded-[18px]" style={{ background: C.card }}>
                        <AnimatePresence initial={false}>
                            {s.items.map((w, i) => (
                                <motion.div key={w.id} layout exit={{ opacity: 0, height: 0 }} transition={spring} style={{ borderTop: i ? `0.5px solid ${C.line}` : undefined }}>
                                    <SwipeRow
                                        leading={[{ id: "pin", label: w.pinned ? "Unpin" : "Pin", icon: w.pinned ? <PinOff size={20} /> : <Pin size={20} />, color: C.pin, onAction: () => phone.togglePin(w.id) }]}
                                        trailing={[{ id: "archive", label: "Archive", icon: <Archive size={20} />, color: C.archive, onAction: () => phone.archive(w.id) }]}
                                    >
                                        <WorkspaceRow w={w} onOpen={() => open(w)} />
                                    </SwipeRow>
                                </motion.div>
                            ))}
                        </AnimatePresence>
                    </div>
                </div>
            ))}
            {sections.length === 0 && (
                <div className="px-6 pt-16 text-center text-[15px]" style={{ color: C.mute }}>
                    No workspace matches “{query}”.
                </div>
            )}
            <div className="mt-6 px-4">
                <button onClick={openArchived} data-shot="archived" className="flex h-[52px] w-full items-center gap-3 rounded-[18px] px-4 text-left" style={{ background: C.card }}>
                    <Archive size={18} color={C.soft} />
                    <span className="flex-1 text-[16px]">Archived</span>
                    <span className="text-[15px]" style={{ color: C.mute }}>
                        {phone.archived.length}
                    </span>
                    <ChevronRight size={17} color={C.faint} />
                </button>
            </div>
        </div>
    );
}

function WorkspaceRow({ w, onOpen }: { w: Workspace; onOpen: () => void }) {
    const urgent = w.state === "needs-you" || w.state === "failed";
    return (
        <button onClick={onOpen} className="flex w-full items-start gap-3 px-4 py-3 text-left active:bg-white/5" style={{ background: C.card }} data-shot={`row-${w.id}`}>
            <ProjectTile id={w.project} size={36} state={w.state} />
            <span className="min-w-0 flex-1">
                <span className="flex items-baseline gap-2">
                    <span className="flex-1 truncate text-[16px]" style={{ fontWeight: w.state === "idle" ? 500 : 600 }}>
                        {w.pinned && <Pin size={12} className="mr-1 inline -translate-y-[1px]" color={C.pin} fill={C.pin} />}
                        {w.name}
                    </span>
                    <span className="text-[13px]" style={{ color: C.mute }}>
                        {w.age}
                    </span>
                </span>
                <span className="mt-[1px] block truncate text-[14px]" style={{ color: urgent ? stateColor[w.state] : C.soft }}>
                    {w.state === "working" ? <Shimmer text={w.detail} size={14} /> : w.detail}
                </span>
                <span className="mt-[5px] flex items-center gap-3 text-[12.5px]" style={{ color: C.mute }}>
                    <MachineTag id={w.machine} />
                    {w.pr && (
                        <span className="inline-flex items-center gap-1">
                            <GitPullRequest size={12} /> #{w.pr}
                        </span>
                    )}
                    {w.checks && <Checks state={w.checks} />}
                    <span className="ml-auto">
                        <Counts added={w.added} removed={w.removed} size={12} />
                    </span>
                </span>
            </span>
        </button>
    );
}

function Checks({ state }: { state: NonNullable<Workspace["checks"]> }) {
    if (state === "passing") return <span className="inline-flex items-center gap-1" style={{ color: C.add }}><CircleCheck size={12} /> Checks</span>;
    if (state === "failing") return <span className="inline-flex items-center gap-1" style={{ color: C.del }}><CircleX size={12} /> Checks</span>;
    return (
        <span className="inline-flex items-center gap-1" style={{ color: stateColor.working }}>
            <motion.span animate={{ rotate: 360 }} transition={{ duration: 1.4, repeat: Infinity, ease: "linear" }} className="inline-flex"><Loader size={12} /></motion.span> Checks
        </span>
    );
}

function ArchivedScreen({ back, onBack, open }: { back: string; onBack: () => void; open: (w: Workspace) => void }) {
    const phone = usePhone();
    return (
        <div className="h-full overflow-y-auto pb-16">
            <NavBar back={back} onBack={onBack} title="Archived" />
            <div className="px-5 pb-3 text-[14px] leading-[1.45]" style={{ color: C.soft }}>
                An archived workspace keeps its branch and chats. Restore it to see it in your lists again.
            </div>
            <div className="px-4">
                <div className="overflow-hidden rounded-[18px]" style={{ background: C.card }}>
                    <AnimatePresence initial={false}>
                        {phone.archived.map((w, i) => (
                            <motion.div key={w.id} layout exit={{ opacity: 0, height: 0 }} transition={spring} className="flex items-center gap-3 px-4 py-3" style={{ borderTop: i ? `0.5px solid ${C.line}` : undefined }}>
                                <button onClick={() => open(w)} className="flex min-w-0 flex-1 items-center gap-3 text-left">
                                    <ProjectTile id={w.project} size={34} />
                                    <span className="min-w-0 flex-1">
                                        <span className="block truncate text-[16px] font-medium">{w.name}</span>
                                        <span className="block truncate text-[13px]" style={{ color: C.mute }}>
                                            {w.age} ago · {w.branch}
                                        </span>
                                    </span>
                                </button>
                                <Pill onClick={() => phone.unarchive(w.id)} shot={`restore-${w.id}`}>
                                    Restore
                                </Pill>
                            </motion.div>
                        ))}
                    </AnimatePresence>
                    {phone.archived.length === 0 && (
                        <div className="px-4 py-8 text-center text-[15px]" style={{ color: C.mute }}>
                            Nothing archived.
                        </div>
                    )}
                </div>
            </div>
        </div>
    );
}

// Dashboard ----------------------------------------------------------------------------------------------------------

function DashboardTab({ open }: { open: (w: Workspace) => void }) {
    const phone = usePhone();
    const main = accounts[0];
    const max = Math.max(...activity);
    const hours = `${Math.floor(today.agentMinutes / 60)}h ${today.agentMinutes % 60}m`;
    const working = phone.active.filter((w) => w.state === "working").length;
    return (
        <div className="h-full overflow-y-auto pb-[140px]" style={{ scrollbarWidth: "none" }} data-shot="dashboard">
            <LargeTitle title="Today" sub={`${working} agents working · ${phone.needsYou.length} need you`} />
            <div className="flex flex-col gap-3 px-4">
                <Card>
                    <div className="flex items-center gap-5">
                        <Rings outer={main.fiveHour} inner={main.week} />
                        <div className="flex min-w-0 flex-1 flex-col gap-3">
                            <div>
                                <div className="text-[13px] font-medium" style={{ color: C.soft }}>{main.name} · {main.plan}</div>
                            </div>
                            <UsageLine color={C.accent} label="5-hour window" value={main.fiveHour} note={`Resets ${main.fiveHourReset}`} />
                            <UsageLine color="#5ed3c1" label="This week" value={main.week} note={`Resets ${main.weekReset}`} />
                        </div>
                    </div>
                    <div className="mt-4 flex items-center gap-3 pt-3 text-[13.5px]" style={{ borderTop: `0.5px solid ${C.line}` }}>
                        <span style={{ color: C.soft }}>{accounts[1].name}</span>
                        <span className="ml-auto tabular-nums" style={{ color: C.mute }}>
                            5h {accounts[1].fiveHour}% · week {accounts[1].week}%
                        </span>
                    </div>
                </Card>

                <div className="grid grid-cols-2 gap-3">
                    <Stat label="Spent" value={`$${today.cost.toFixed(2)}`} note={<span style={{ color: C.add }}>{Math.abs(today.costChange)}% less than yesterday</span>} />
                    <Stat label="Lines" value={<Counts added={today.linesAdded} removed={today.linesRemoved} size={19} />} note={`${phone.active.length} open workspaces`} />
                    <Stat label="Merged" value={`${today.merged} PRs`} note="#12 and #208" />
                    <Stat label="Agent time" value={hours} note={`${today.tokens} tokens`} />
                </div>

                <Card>
                    <div className="flex items-baseline justify-between">
                        <span className="text-[15px] font-semibold">Activity</span>
                        <span className="text-[12.5px]" style={{ color: C.mute }}>Calls per hour · 24h</span>
                    </div>
                    <div className="mt-4 flex h-[78px] items-end gap-[3px]">
                        {activity.map((v, i) => (
                            <motion.span key={i} className="flex-1 rounded-[3px]" initial={{ height: 0 }} animate={{ height: `${Math.max(4, (v / max) * 100)}%` }} transition={{ ...spring, delay: i * 0.015 }} style={{ background: i === activity.length - 1 ? C.accent : i >= activity.length - 6 ? `${C.accent}99` : "rgba(255,255,255,0.14)" }} />
                        ))}
                    </div>
                    <div className="mt-2 flex justify-between text-[11.5px]" style={{ color: C.mute }}>
                        <span>24h ago</span>
                        <span>12h</span>
                        <span>now</span>
                    </div>
                </Card>

                <SectionHead label="Machines" />
                <div className="grid grid-cols-2 gap-3">
                    {Object.values(machines).map((m) => (
                        <Card key={m.id} pad={14}>
                            <div className="flex items-center gap-2">
                                <Dot color={m.color} size={8} />
                                <span className="text-[15px] font-semibold">{m.name}</span>
                            </div>
                            <div className="mt-1 text-[12.5px]" style={{ color: C.add }}>
                                Online · {m.agents} agents
                            </div>
                            <div className="mt-3 flex flex-col gap-2">
                                <Meter label="CPU" value={m.cpu} />
                                <Meter label="Memory" value={m.memory} />
                            </div>
                        </Card>
                    ))}
                </div>

                <div className="mt-2">
                    <SectionHead label="Recent" />
                </div>
                <div className="overflow-hidden rounded-[18px]" style={{ background: C.card }}>
                    {feed.map((e, i) => {
                        const w = phone.workspace(e.workspace);
                        const icon = { needs: <Dot color={stateColor["needs-you"]} size={8} pulse />, failed: <TriangleAlert size={15} color={C.del} />, done: <CircleCheck size={15} color={C.add} />, merged: <GitMerge size={15} color={C.accent} />, started: <Play size={14} color={stateColor.working} /> }[e.kind];
                        return (
                            <button key={e.id} onClick={() => w && open(w)} className="flex w-full items-center gap-3 px-4 py-[11px] text-left active:bg-white/5" style={{ borderTop: i ? `0.5px solid ${C.line}` : undefined }}>
                                <span className="flex w-[18px] justify-center">{icon}</span>
                                <span className="min-w-0 flex-1">
                                    <span className="block truncate text-[14.5px]">{e.title}</span>
                                    <span className="block truncate text-[12.5px]" style={{ color: C.mute }}>{w?.name}</span>
                                </span>
                                <span className="text-[12.5px]" style={{ color: C.mute }}>{e.at}</span>
                            </button>
                        );
                    })}
                </div>
            </div>
        </div>
    );
}

function Card({ children, pad = 16 }: { children: React.ReactNode; pad?: number }) {
    return (
        <div className="rounded-[20px]" style={{ background: C.card, padding: pad }}>
            {children}
        </div>
    );
}

function Stat({ label, value, note }: { label: string; value: React.ReactNode; note: React.ReactNode }) {
    return (
        <Card pad={14}>
            <div className="text-[12.5px] font-medium" style={{ color: C.soft }}>{label}</div>
            <div className="mt-1 text-[22px] font-semibold tabular-nums tracking-[-0.02em]">{value}</div>
            <div className="mt-[2px] truncate text-[12px]" style={{ color: C.mute }}>{note}</div>
        </Card>
    );
}

function Rings({ outer, inner }: { outer: number; inner: number }) {
    const ring = (r: number, value: number, color: string, delay: number) => {
        const c = 2 * Math.PI * r;
        return (
            <>
                <circle cx="50" cy="50" r={r} stroke="rgba(255,255,255,0.08)" strokeWidth="9" fill="none" />
                <motion.circle cx="50" cy="50" r={r} stroke={color} strokeWidth="9" fill="none" strokeLinecap="round" strokeDasharray={c} initial={{ strokeDashoffset: c }} animate={{ strokeDashoffset: c * (1 - value / 100) }} transition={{ duration: 1, delay, ease: [0.2, 0.8, 0.2, 1] }} transform="rotate(-90 50 50)" />
            </>
        );
    };
    return (
        <div className="relative h-[104px] w-[104px] shrink-0">
            <svg viewBox="0 0 100 100" className="h-full w-full">
                {ring(44, outer, C.accent, 0.1)}
                {ring(31, inner, "#5ed3c1", 0.25)}
            </svg>
            <div className="absolute inset-0 flex flex-col items-center justify-center">
                <span className="text-[19px] font-bold tabular-nums">{outer}%</span>
                <span className="text-[10px] font-medium" style={{ color: C.mute }}>5-hour</span>
            </div>
        </div>
    );
}

function UsageLine({ color, label, value, note }: { color: string; label: string; value: number; note: string }) {
    return (
        <div>
            <div className="flex items-baseline justify-between text-[13.5px]">
                <span className="flex items-center gap-[6px]"><Dot color={color} size={7} />{label}</span>
                <span className="font-semibold tabular-nums">{value}%</span>
            </div>
            <div className="text-[12px]" style={{ color: C.mute }}>{note}</div>
        </div>
    );
}

function Meter({ label, value }: { label: string; value: number }) {
    return (
        <div>
            <div className="flex justify-between text-[11.5px]" style={{ color: C.mute }}>
                <span>{label}</span>
                <span className="tabular-nums">{value}%</span>
            </div>
            <div className="mt-1 h-[5px] overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.08)" }}>
                <motion.div className="h-full rounded-full" style={{ background: value > 80 ? C.del : C.soft }} initial={{ width: 0 }} animate={{ width: `${value}%` }} transition={{ duration: 0.8 }} />
            </div>
        </div>
    );
}

// Chat ---------------------------------------------------------------------------------------------------------------

function NavBar({ back, onBack, title, children, right }: { back: string; onBack: () => void; title?: string; children?: React.ReactNode; right?: React.ReactNode }) {
    return (
        <div className="relative z-10 flex h-[52px] items-center px-2" style={{ marginTop: SAFE_TOP }}>
            <button onClick={onBack} data-shot="back" className="flex h-[44px] items-center gap-[2px] pr-2 text-[17px]" style={{ color: C.accent }}>
                <ChevronLeft size={27} strokeWidth={2.3} />
                <span className="max-w-[112px] truncate">{back}</span>
            </button>
            <div className="flex min-w-0 flex-1 justify-center">{children ?? <span className="text-[17px] font-semibold">{title}</span>}</div>
            <div className="flex min-w-[96px] justify-end">{right}</div>
        </div>
    );
}

function ChatScreen({ workspaceId, chatId, back, onBack, onSwitch, onTerminal }: { workspaceId: string; chatId: string; back: string; onBack: () => void; onSwitch: (id: string) => void; onTerminal: () => void }) {
    const phone = usePhone();
    const w = phone.workspace(workspaceId);
    const chat = w?.chats.find((c) => c.id === chatId) ?? w?.chats[0];
    const blocks = chat ? phone.blocks(chat.id) : [];
    const [switcher, setSwitcher] = useState(false);
    const [menu, setMenu] = useState(false);
    const [picker, setPicker] = useState(false);
    const scroller = useRef<HTMLDivElement>(null);

    useEffect(() => {
        scroller.current?.scrollTo({ top: scroller.current.scrollHeight, behavior: blocks.length > 2 ? "smooth" : "auto" });
    }, [blocks.length, chatId]);

    if (!w || !chat) return null;
    const busy = chat.state === "working";

    return (
        <div className="relative flex h-full flex-col">
            <div className="absolute inset-x-0 top-0 z-20 pb-[6px]" style={{ background: "rgba(15,15,14,0.82)", backdropFilter: "blur(20px) saturate(160%)", WebkitBackdropFilter: "blur(20px) saturate(160%)", borderBottom: `0.5px solid ${C.line}` }}>
                <NavBar
                    back={back}
                    onBack={onBack}
                    right={
                        <>
                            <IconButton label="Terminal" shot="terminal" onClick={onTerminal}>
                                <SquareTerminal size={21} />
                            </IconButton>
                            <IconButton label="More" shot="more" onClick={() => setMenu(true)}>
                                <Ellipsis size={22} />
                            </IconButton>
                        </>
                    }
                >
                    <button onClick={() => setSwitcher((s) => !s)} data-shot="chat-switcher" className="flex min-w-0 flex-col items-center rounded-[12px] px-2 py-[3px] active:bg-white/5">
                        <span className="flex max-w-[190px] items-center gap-1 text-[16px] font-semibold">
                            <span className="truncate">{chat.title}</span>
                            <motion.span animate={{ rotate: switcher ? 180 : 0 }} className="inline-flex shrink-0">
                                <ChevronDown size={15} strokeWidth={2.6} color={C.soft} />
                            </motion.span>
                        </span>
                        <span className="flex max-w-[190px] items-center gap-1 text-[12px]" style={{ color: C.mute }}>
                            <span className="truncate">{chat.title === w.name ? w.branch : w.name}</span>
                            {w.chats.length > 1 && <span className="shrink-0">· {w.chats.length} chats</span>}
                        </span>
                    </button>
                </NavBar>
            </div>

            <div ref={scroller} data-shot="chat-scroll" className="flex-1 overflow-y-auto px-4" style={{ paddingTop: SAFE_TOP + 66, paddingBottom: 200, scrollbarWidth: "none" }}>
                <ChatIntro w={w} />
                <div className="flex flex-col gap-4">
                    {blocks.map((b) => (
                        <BlockView key={b.id} block={b} chatId={chat.id} />
                    ))}
                    {blocks.length === 0 && (
                        <div className="pt-20 text-center">
                            <div className="text-[20px] font-semibold">New chat</div>
                            <div className="mt-1 text-[15px]" style={{ color: C.soft }}>
                                In {w.name}, on {machines[w.machine].name}.
                            </div>
                        </div>
                    )}
                </div>
            </div>

            <Composer chat={chat} busy={busy} onPicker={() => setPicker(true)} />

            <AnimatePresence>
                {switcher && <ChatSwitcher w={w} current={chat.id} onClose={() => setSwitcher(false)} onPick={(id) => { setSwitcher(false); onSwitch(id); }} />}
            </AnimatePresence>
            <AnimatePresence>
                {menu && (
                    <ActionSheet onClose={() => setMenu(false)} title={w.name} sub={w.branch}>
                        <SheetRow icon={<SquareTerminal size={19} />} label="Open terminal" onClick={() => { setMenu(false); onTerminal(); }} />
                        <SheetRow icon={w.pinned ? <PinOff size={19} /> : <Pin size={19} />} label={w.pinned ? "Unpin" : "Pin to the top"} onClick={() => { phone.togglePin(w.id); setMenu(false); }} />
                        {w.pr && <SheetRow icon={<GitPullRequest size={19} />} label={`Pull request #${w.pr}`} note="On GitHub" onClick={() => setMenu(false)} />}
                        <SheetRow icon={<Archive size={19} />} label="Archive workspace" danger shot="archive-workspace" onClick={() => { setMenu(false); onBack(); setTimeout(() => phone.archive(w.id), 280); }} />
                    </ActionSheet>
                )}
            </AnimatePresence>
            <AnimatePresence>{picker && <ModelSheet chat={chat} onClose={() => setPicker(false)} />}</AnimatePresence>
        </div>
    );
}

function IconButton({ children, label, onClick, shot }: { children: React.ReactNode; label: string; onClick: () => void; shot?: string }) {
    return (
        <button aria-label={label} data-shot={shot} onClick={onClick} className="flex h-[44px] w-[44px] items-center justify-center rounded-full active:bg-white/10" style={{ color: C.accent }}>
            {children}
        </button>
    );
}

function ChatIntro({ w }: { w: Workspace }) {
    return (
        <div className="mb-5 flex items-center gap-3 rounded-[16px] px-3 py-[10px]" style={{ background: C.card }}>
            <ProjectTile id={w.project} size={32} />
            <span className="min-w-0 flex-1 text-[12.5px]" style={{ color: C.mute }}>
                <span className="flex items-center gap-1 truncate" style={{ fontFamily: mono, color: C.soft }}>
                    <GitBranch size={12} /> {w.branch}
                </span>
                <span className="mt-[2px] flex items-center gap-2">
                    <MachineTag id={w.machine} />
                    {w.pr && <span>PR #{w.pr}</span>}
                    {w.checks && <Checks state={w.checks} />}
                </span>
            </span>
            <Counts added={w.added} removed={w.removed} />
        </div>
    );
}

function BlockView({ block, chatId }: { block: Block; chatId: string }) {
    const richCode = "rounded-[5px] px-[5px] py-[1px] text-[0.88em]";
    switch (block.kind) {
        case "user":
            return (
                <motion.div initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} className="flex flex-col items-end">
                    <div className="max-w-[82%] rounded-[20px] rounded-br-[6px] px-4 py-[10px] text-[16px] leading-[1.42]" style={{ background: C.raised }}>
                        {block.text}
                    </div>
                    <span className="mt-1 pr-1 text-[11.5px]" style={{ color: C.faint }}>{block.time}</span>
                </motion.div>
            );
        case "agent":
            return (
                <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} className="text-[16px] leading-[1.5]" style={{ color: C.body }}>
                    <RichText text={block.text} codeClass={richCode} />
                </motion.div>
            );
        case "list":
            return (
                <ul className="-mt-1 flex flex-col gap-2 text-[16px] leading-[1.5]" style={{ color: C.body }}>
                    {block.items.map((item) => (
                        <li key={item} className="flex gap-3">
                            <span className="mt-[10px] h-[5px] w-[5px] shrink-0 rounded-full" style={{ background: C.mute }} />
                            <span>
                                <RichText text={item} codeClass={richCode} />
                            </span>
                        </li>
                    ))}
                </ul>
            );
        case "tools":
            return <ToolsBlock summary={block.summary} took={block.took} steps={block.steps} />;
        case "changes":
            return <ChangesBlock files={block.files} />;
        case "turn":
            return (
                <div className="flex items-center gap-2 text-[12px]" style={{ color: C.faint }}>
                    <span>{block.model}</span>·<span>{block.time}</span>·<span>{block.took}</span>
                </div>
            );
        case "approval":
            return <ApprovalBlock approval={block.approval} chatId={chatId} />;
        case "thinking":
            return (
                <div className="flex items-center gap-2">
                    <motion.span className="h-[8px] w-[8px] rounded-full" style={{ background: C.accent }} animate={{ scale: [1, 1.4, 1], opacity: [1, 0.5, 1] }} transition={{ duration: 1.2, repeat: Infinity }} />
                    <Shimmer text={block.text} />
                </div>
            );
    }
}

function RichText({ text, codeClass }: { text: string; codeClass: string }) {
    return (
        <span className="[&_code]:bg-white/[0.08] [&_strong]:font-semibold [&_strong]:text-[#f3f2ef]">
            <Rich text={text} code={codeClass + " font-[var(--font-sf-mono)]"} file="text-[#a99cff] font-medium" />
        </span>
    );
}

const toolIcon: Record<ToolKind, React.ReactNode> = {
    read: <FileText size={14} />,
    edit: <PencilLine size={14} />,
    bash: <SquareTerminal size={14} />,
    search: <Search size={14} />,
    web: <Globe size={14} />,
    agent: <Bot size={14} />,
};

function ToolsBlock({ summary, took, steps }: { summary: string; took: string; steps: ToolStep[] }) {
    const [open, setOpen] = useState(false);
    const kinds = Array.from(new Set(steps.map((s) => s.kind)));
    return (
        <div className="rounded-[16px]" style={{ background: open ? C.card : "transparent", boxShadow: `inset 0 0 0 0.5px ${C.lineStrong}` }}>
            <button onClick={() => setOpen((o) => !o)} data-shot="tools" className="flex h-[44px] w-full items-center gap-3 px-3 text-left">
                <span className="flex -space-x-[3px]">
                    {kinds.slice(0, 3).map((k) => (
                        <span key={k} className="flex h-[22px] w-[22px] items-center justify-center rounded-full" style={{ background: C.raised, color: C.soft, boxShadow: `0 0 0 2px ${open ? C.card : C.bg}` }}>
                            {toolIcon[k]}
                        </span>
                    ))}
                </span>
                <span className="min-w-0 flex-1 truncate text-[14.5px]" style={{ color: C.soft }}>
                    {summary}
                </span>
                <span className="text-[12.5px] tabular-nums" style={{ color: C.mute }}>{took}</span>
                <motion.span animate={{ rotate: open ? 90 : 0 }} className="inline-flex">
                    <ChevronRight size={16} color={C.mute} />
                </motion.span>
            </button>
            <AnimatePresence initial={false}>
                {open && (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.25 }} className="overflow-hidden">
                        <div className="relative px-3 pb-3">
                            <span className="absolute bottom-6 left-[22px] top-2 w-px" style={{ background: C.line }} />
                            {steps.map((s) => (
                                <div key={s.id} className="relative flex gap-3 py-[6px]">
                                    <span className="relative z-[1] mt-[1px] flex h-[22px] w-[22px] shrink-0 items-center justify-center rounded-full" style={{ background: C.raised, color: s.status === "failed" ? C.del : C.soft }}>
                                        {toolIcon[s.kind]}
                                    </span>
                                    <span className="min-w-0 flex-1">
                                        <span className="flex items-center gap-2 text-[14px]">
                                            <span style={{ color: C.soft }}>{s.title}</span>
                                            <span className="truncate" style={{ fontFamily: mono, fontSize: 13, color: C.text }}>{s.target}</span>
                                            {s.added !== undefined && <span className="ml-auto"><Counts added={s.added} removed={s.removed ?? 0} size={12} /></span>}
                                        </span>
                                        {s.output && (
                                            <span className="mt-[6px] block overflow-x-auto rounded-[10px] px-3 py-2 text-[12px] leading-[1.6]" style={{ fontFamily: mono, background: "#0b0b0a", color: C.soft }}>
                                                {s.output.map((line) => (
                                                    <span key={line} className="block whitespace-pre" style={{ color: line.startsWith("✓") ? C.add : undefined }}>
                                                        {line}
                                                    </span>
                                                ))}
                                            </span>
                                        )}
                                    </span>
                                </div>
                            ))}
                        </div>
                    </motion.div>
                )}
            </AnimatePresence>
        </div>
    );
}

const diffs: Record<string, { t: "ctx" | "add" | "del"; s: string }[]> = {
    "score-fight.ts": [
        { t: "ctx", s: "export function competitionRank(rows: Row[], score: number) {" },
        { t: "del", s: "  return rows.findIndex((r) => r.score === score) + 1;" },
        { t: "add", s: "  const above = rows.filter((r) => r.score > score).length;" },
        { t: "add", s: "  return above + 1;" },
        { t: "ctx", s: "}" },
    ],
    "route.ts": [
        { t: "ctx", s: "  rank: competitionRank(rows, row.score)," },
        { t: "add", s: "  tied: row.tiedWith," },
        { t: "ctx", s: "}));" },
    ],
    "score-fight.test.ts": [
        { t: "add", s: "it(\"ranks ties together\", () => {" },
        { t: "add", s: "  expect(competitionRank(rows, 9000)).toBe(1);" },
        { t: "add", s: "});" },
    ],
};

function ChangesBlock({ files }: { files: ChangedFile[] }) {
    const [open, setOpen] = useState<string | null>(null);
    const added = files.reduce((n, f) => n + f.added, 0);
    const removed = files.reduce((n, f) => n + f.removed, 0);
    return (
        <div className="overflow-hidden rounded-[16px]" style={{ background: C.card }}>
            <div className="flex items-center justify-between px-4 pb-1 pt-3">
                <span className="text-[13px] font-semibold" style={{ color: C.soft }}>{files.length} files changed</span>
                <Counts added={added} removed={removed} />
            </div>
            {files.map((f) => {
                const name = f.path.split("/").pop() ?? f.path;
                const isOpen = open === f.path;
                return (
                    <div key={f.path} style={{ borderTop: `0.5px solid ${C.line}` }}>
                        <button onClick={() => setOpen(isOpen ? null : f.path)} data-shot={`file-${name}`} className="flex min-h-[48px] w-full items-center gap-3 px-4 text-left active:bg-white/5">
                            <span className="h-[7px] w-[7px] shrink-0 rounded-full" style={{ background: f.status === "added" ? C.add : f.status === "deleted" ? C.del : stateColor.working }} />
                            <span className="min-w-0 flex-1">
                                <span className="block truncate text-[14.5px]" style={{ fontFamily: mono, fontSize: 13.5 }}>{name}</span>
                                <span className="block truncate text-[11.5px]" style={{ color: C.mute }}>{f.path.slice(0, -name.length - 1)}</span>
                            </span>
                            <Counts added={f.added} removed={f.removed} size={12} />
                            <motion.span animate={{ rotate: isOpen ? 90 : 0 }} className="inline-flex"><ChevronRight size={15} color={C.faint} /></motion.span>
                        </button>
                        <AnimatePresence initial={false}>
                            {isOpen && (
                                <motion.div initial={{ height: 0 }} animate={{ height: "auto" }} exit={{ height: 0 }} className="overflow-hidden">
                                    <div className="overflow-x-auto py-2 text-[11.5px] leading-[1.7]" style={{ fontFamily: mono, background: "#0b0b0a" }}>
                                        {(diffs[name] ?? []).map((l, i) => (
                                            <div key={i} className="whitespace-pre px-4" style={{ background: l.t === "add" ? "rgba(111,212,154,0.1)" : l.t === "del" ? "rgba(240,118,107,0.1)" : undefined, color: l.t === "add" ? C.add : l.t === "del" ? C.del : C.soft }}>
                                                {l.t === "add" ? "+ " : l.t === "del" ? "− " : "  "}
                                                {l.s}
                                            </div>
                                        ))}
                                    </div>
                                </motion.div>
                            )}
                        </AnimatePresence>
                    </div>
                );
            })}
        </div>
    );
}

function ApprovalBlock({ approval, chatId }: { approval: Approval; chatId: string }) {
    const phone = usePhone();
    const m = machines[approval.machine];
    const waiting = approval.status === "waiting";
    return (
        <motion.div layout className="rounded-[20px] p-4" style={{ background: C.card, boxShadow: waiting ? `inset 0 0 0 1px ${stateColor["needs-you"]}55, 0 0 30px ${stateColor["needs-you"]}14` : `inset 0 0 0 0.5px ${C.line}` }}>
            <div className="flex items-center gap-2 text-[13.5px] font-semibold">
                <SquareTerminal size={16} color={stateColor["needs-you"]} />
                <span style={{ color: C.soft }}>Run a command on</span>
                <Dot color={m.color} size={7} />
                {m.name}
            </div>
            <div className="mt-2 text-[15px]" style={{ color: C.body }}>{approval.detail}</div>
            <div className="mt-3 rounded-[12px] px-3 py-[10px] text-[13.5px]" style={{ fontFamily: mono, background: "#0b0b0a", boxShadow: `inset 0 0 0 0.5px ${C.line}` }}>
                <span style={{ color: C.mute }}>$ </span>
                {approval.command}
            </div>
            {waiting ? (
                <div className="mt-3 flex gap-2">
                    <Pill onClick={() => phone.answer(chatId, approval.id, false)} grow shot="chat-deny">Deny</Pill>
                    <Pill tone="primary" onClick={() => phone.answer(chatId, approval.id, true)} grow shot="chat-allow">Allow</Pill>
                </div>
            ) : (
                <div className="mt-3 flex items-center gap-2 text-[14px] font-medium" style={{ color: approval.status === "allowed" ? C.add : C.del }}>
                    {approval.status === "allowed" ? <CircleCheck size={16} /> : <CircleX size={16} />}
                    {approval.status === "allowed" ? "Allowed" : "Denied"}
                </div>
            )}
        </motion.div>
    );
}

function Composer({ chat, busy, onPicker }: { chat: Chat; busy: boolean; onPicker: () => void }) {
    const phone = usePhone();
    const [text, setText] = useState("");
    const send = (value = text) => {
        const v = value.trim();
        if (!v) return;
        phone.send(chat.id, v);
        setText("");
    };
    return (
        <div className="absolute inset-x-0 bottom-0 z-10 px-3" style={{ paddingBottom: SAFE_BOTTOM - 4, background: "linear-gradient(rgba(15,15,14,0), #0f0f0e 28%)", paddingTop: 24 }}>
            <AnimatePresence>
                {!busy && !text && (
                    <motion.div initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: 8 }} className="-mx-3 mb-2 flex gap-2 overflow-x-auto px-3" style={{ scrollbarWidth: "none" }}>
                        {quickReplies.map((q) => (
                            <button key={q} onClick={() => send(q)} className="h-[34px] shrink-0 rounded-full px-[14px] text-[14px]" style={{ background: C.card, color: C.body, boxShadow: `inset 0 0 0 0.5px ${C.lineStrong}` }}>
                                {q}
                            </button>
                        ))}
                    </motion.div>
                )}
            </AnimatePresence>
            <div className="rounded-[24px] px-4 pb-2 pt-3" style={{ background: C.card, boxShadow: `inset 0 0 0 0.5px ${C.lineStrong}, 0 8px 30px rgba(0,0,0,0.4)` }}>
                <textarea
                    value={text}
                    onChange={(e) => setText(e.target.value)}
                    onKeyDown={(e) => {
                        if (e.key === "Enter" && !e.shiftKey) {
                            e.preventDefault();
                            send();
                        }
                    }}
                    rows={1}
                    placeholder={busy ? "Add to the queue…" : "Ask for a change"}
                    data-shot="composer"
                    className="max-h-[110px] w-full resize-none bg-transparent text-[16.5px] leading-[1.4] outline-none placeholder:text-[#73716b]"
                />
                <div className="mt-1 flex items-center gap-1">
                    <button onClick={onPicker} data-shot="model" className="-ml-2 flex h-[34px] items-center gap-1 rounded-full px-2 text-[14px] font-medium active:bg-white/5" style={{ color: C.soft }}>
                        <Zap size={14} color={C.accent} fill={C.accent} />
                        {chat.model}
                        <span style={{ color: C.mute }}>· {chat.effort}</span>
                        <ChevronDown size={14} color={C.mute} />
                    </button>
                    <span className="flex-1" />
                    {busy && !text ? (
                        <motion.button whileTap={{ scale: 0.9 }} onClick={() => phone.stop(chat.id)} data-shot="stop" aria-label="Stop" className="flex h-[34px] w-[34px] items-center justify-center rounded-full" style={{ background: C.text }}>
                            <Square size={12} fill="#111" color="#111" />
                        </motion.button>
                    ) : (
                        <motion.button whileTap={{ scale: 0.9 }} onClick={() => send()} data-shot="send" aria-label="Send" disabled={!text.trim()} className="flex h-[34px] w-[34px] items-center justify-center rounded-full transition-colors" style={{ background: text.trim() ? C.accent : C.raised, color: text.trim() ? "#fff" : C.mute }}>
                            <ArrowUp size={19} strokeWidth={2.6} />
                        </motion.button>
                    )}
                </div>
            </div>
        </div>
    );
}

function ChatSwitcher({ w, current, onClose, onPick }: { w: Workspace; current: string; onClose: () => void; onPick: (id: string) => void }) {
    const phone = usePhone();
    return (
        <>
            <motion.div className="absolute inset-0 z-30" style={{ background: "rgba(0,0,0,0.35)" }} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose} />
            <motion.div
                className="absolute left-1/2 z-40 w-[350px] overflow-hidden rounded-[22px]"
                style={{ ...glass, background: "rgba(38,37,35,0.92)", top: SAFE_TOP + 54, x: "-50%", transformOrigin: "50% 0%" }}
                initial={{ opacity: 0, scale: 0.85, y: -10 }}
                animate={{ opacity: 1, scale: 1, y: 0 }}
                exit={{ opacity: 0, scale: 0.9, y: -8, transition: { duration: 0.15 } }}
                transition={{ type: "spring", stiffness: 520, damping: 36 }}
            >
                <div className="px-4 pb-1 pt-3 text-[12.5px] font-semibold uppercase tracking-[0.06em]" style={{ color: C.mute }}>
                    Chats in {w.name}
                </div>
                {w.chats.map((c) => (
                    <button key={c.id} onClick={() => onPick(c.id)} className="flex w-full items-center gap-3 px-4 py-[10px] text-left active:bg-white/5">
                        <span className="flex w-[16px] justify-center">{c.state !== "idle" ? <Dot color={stateColor[c.state]} size={8} pulse={c.state === "working"} /> : <Dot color={C.faint} size={6} />}</span>
                        <span className="min-w-0 flex-1">
                            <span className="block truncate text-[16px] font-medium">{c.title}</span>
                            <span className="block truncate text-[13px]" style={{ color: c.state === "needs-you" || c.state === "failed" ? stateColor[c.state] : C.mute }}>
                                {c.state === "idle" ? c.preview || "No message yet" : `${stateLabel[c.state]} · ${c.preview}`}
                            </span>
                        </span>
                        <span className="text-[12.5px]" style={{ color: C.mute }}>{c.age}</span>
                        <span className="w-[18px]">{c.id === current && <Check size={17} color={C.accent} strokeWidth={2.6} />}</span>
                    </button>
                ))}
                <button
                    data-shot="new-chat"
                    onClick={() => onPick(phone.newChat(w.id).id)}
                    className="flex h-[50px] w-full items-center gap-3 px-4 text-[16px] font-medium"
                    style={{ borderTop: `0.5px solid ${C.lineStrong}`, color: C.accent }}
                >
                    <Plus size={18} strokeWidth={2.4} /> New chat
                </button>
            </motion.div>
        </>
    );
}

// Sheets -------------------------------------------------------------------------------------------------------------

function Sheet({ children, onClose, height }: { children: React.ReactNode; onClose: () => void; height?: number }) {
    const controls = useDragControls();
    return (
        <>
            <motion.div className="absolute inset-0 z-[60]" style={{ background: "rgba(0,0,0,0.5)" }} initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose} />
            <motion.div
                className="absolute inset-x-[8px] bottom-[8px] z-[61] flex flex-col overflow-hidden rounded-[40px]"
                style={{ background: "#1c1c1a", height, boxShadow: `inset 0 0.5px 0 rgba(255,255,255,0.12)` }}
                initial={{ y: "105%" }}
                animate={{ y: 0 }}
                exit={{ y: "105%" }}
                transition={{ type: "spring", stiffness: 380, damping: 38 }}
                drag="y"
                dragControls={controls}
                dragListener={false}
                dragConstraints={{ top: 0, bottom: 0 }}
                dragElastic={{ top: 0.05, bottom: 0.9 }}
                onDragEnd={(_, info) => (info.offset.y > 110 || info.velocity.y > 600 ? onClose() : undefined)}
            >
                <div className="flex h-[22px] shrink-0 cursor-grab items-center justify-center" onPointerDown={(e) => controls.start(e)} style={{ touchAction: "none" }}>
                    <span className="h-[5px] w-[36px] rounded-full" style={{ background: "rgba(255,255,255,0.22)" }} />
                </div>
                <div onPointerDown={(e) => controls.start(e)} style={{ touchAction: "none" }} className="shrink-0" />
                {children}
            </motion.div>
        </>
    );
}

function ActionSheet({ children, onClose, title, sub }: { children: React.ReactNode; onClose: () => void; title: string; sub?: string }) {
    return (
        <Sheet onClose={onClose}>
            <div className="px-6 pb-2 pt-1">
                <div className="text-[17px] font-semibold">{title}</div>
                {sub && <div className="text-[13px]" style={{ color: C.mute, fontFamily: mono }}>{sub}</div>}
            </div>
            <div className="mx-4 mb-4 overflow-hidden rounded-[20px]" style={{ background: C.raised }}>
                {children}
            </div>
            <div className="px-4 pb-[18px]">
                <button onClick={onClose} className="h-[52px] w-full rounded-full text-[17px] font-semibold" style={{ background: C.raised }}>
                    Cancel
                </button>
            </div>
        </Sheet>
    );
}

function SheetRow({ icon, label, note, onClick, danger, shot }: { icon: React.ReactNode; label: string; note?: string; onClick: () => void; danger?: boolean; shot?: string }) {
    return (
        <button onClick={onClick} data-shot={shot} className="flex h-[54px] w-full items-center gap-3 px-4 text-left text-[16.5px] active:bg-white/5 [&+&]:border-t [&+&]:border-white/[0.07]" style={{ color: danger ? C.del : C.text }}>
            <span style={{ color: danger ? C.del : C.soft }}>{icon}</span>
            <span className="flex-1">{label}</span>
            {note && <span className="text-[14px]" style={{ color: C.mute }}>{note}</span>}
        </button>
    );
}

function ModelSheet({ chat, onClose }: { chat: Chat; onClose: () => void }) {
    const phone = usePhone();
    const effortIndex = Math.max(0, efforts.indexOf(chat.effort));
    return (
        <Sheet onClose={onClose}>
            <div className="px-6 pb-3 pt-1 text-[20px] font-bold tracking-[-0.01em]" data-shot="model-sheet">Model</div>
            <div className="mx-4 overflow-hidden rounded-[20px]" style={{ background: C.raised }}>
                {models.map((m, i) => {
                    const on = m.name === chat.model;
                    return (
                        <button key={m.id} onClick={() => phone.setChoice(chat.id, { model: m.name })} className="flex h-[58px] w-full items-center gap-3 px-4 text-left active:bg-white/5" style={{ borderTop: i ? `0.5px solid ${C.line}` : undefined }}>
                            <span className="flex h-[30px] w-[30px] items-center justify-center rounded-[9px]" style={{ background: on ? C.accentSoft : "rgba(255,255,255,0.06)" }}>
                                <Sparkle on={on} />
                            </span>
                            <span className="flex-1">
                                <span className="block text-[16px] font-medium">{m.name}</span>
                                <span className="block text-[13px]" style={{ color: C.mute }}>{m.note}</span>
                            </span>
                            {on && <Check size={19} color={C.accent} strokeWidth={2.6} />}
                        </button>
                    );
                })}
            </div>
            <div className="px-6 pb-2 pt-5 flex items-baseline justify-between">
                <span className="text-[15px] font-semibold">Effort</span>
                <span className="text-[14px]" style={{ color: C.accent }}>{chat.effort}</span>
            </div>
            <div className="mx-4 mb-2 flex rounded-[14px] p-[3px]" style={{ background: C.raised }}>
                {efforts.map((e, i) => (
                    <button key={e} data-shot={`effort-${i}`} onClick={() => phone.setChoice(chat.id, { effort: e })} className="relative h-[40px] flex-1 text-[13px] font-medium" style={{ color: i === effortIndex ? C.text : C.soft }}>
                        {i === effortIndex && <motion.span layoutId="p1-effort" className="absolute inset-0 rounded-[11px]" style={{ background: C.hover, boxShadow: "0 2px 8px rgba(0,0,0,0.3)" }} transition={spring} />}
                        <span className="relative">{e === "Extra high" ? "X-high" : e}</span>
                    </button>
                ))}
            </div>
            <div className="px-6 pb-3 text-[12.5px]" style={{ color: C.mute }}>Higher effort thinks longer and uses more of your 5-hour window.</div>
            <div className="px-4 pb-[18px] pt-2">
                <button onClick={onClose} data-shot="done" className="h-[52px] w-full rounded-full text-[17px] font-semibold" style={{ background: C.text, color: "#111" }}>
                    Done
                </button>
            </div>
        </Sheet>
    );
}

function Sparkle({ on }: { on: boolean }) {
    return <Zap size={16} color={on ? C.accent : C.soft} fill={on ? C.accent : "none"} />;
}

function NewWorkspaceSheet({ onClose, onCreate }: { onClose: () => void; onCreate: (w: Workspace) => void }) {
    const phone = usePhone();
    const [name, setName] = useState("");
    const [project, setProject] = useState(projects[0].id);
    const [machine, setMachine] = useState<MachineId>("home");
    const [prompt, setPrompt] = useState("");
    const ready = name.trim().length > 0;
    const create = () => ready && onCreate(phone.newWorkspace({ name: name.trim(), project, machine, prompt: prompt.trim() }));
    const input = useRef<HTMLInputElement>(null);
    useEffect(() => {
        const t = setTimeout(() => input.current?.focus(), 350);
        return () => clearTimeout(t);
    }, []);
    return (
        <Sheet onClose={onClose} height={740}>
            <div className="flex items-center px-4 pb-2">
                <button onClick={onClose} className="h-[40px] px-2 text-[17px]" style={{ color: C.soft }}>Cancel</button>
                <span className="flex-1 text-center text-[17px] font-semibold">New workspace</span>
                <button onClick={create} disabled={!ready} data-shot="create" className="h-[36px] rounded-full px-4 text-[16px] font-semibold transition-colors" style={{ background: ready ? C.accent : C.raised, color: ready ? "#fff" : C.mute }}>
                    Create
                </button>
            </div>
            <div className="flex-1 overflow-y-auto px-4 pb-6" style={{ scrollbarWidth: "none" }}>
                <div className="mt-2 rounded-[18px] px-4 py-3" style={{ background: C.raised }}>
                    <input ref={input} value={name} onChange={(e) => setName(e.target.value)} placeholder="What is it about?" data-shot="ws-name" className="w-full bg-transparent text-[20px] font-semibold outline-none placeholder:text-[#5e5c57]" />
                    <div className="mt-1 truncate text-[13px]" style={{ fontFamily: mono, color: C.mute }}>
                        bern/{name.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "…"}
                    </div>
                </div>

                <div className="mb-2 mt-5 px-1 text-[13px] font-semibold uppercase tracking-[0.06em]" style={{ color: C.mute }}>Project</div>
                <div className="grid grid-cols-2 gap-2">
                    {projects.map((p) => {
                        const on = p.id === project;
                        return (
                            <button key={p.id} onClick={() => setProject(p.id)} className="flex h-[56px] items-center gap-3 rounded-[16px] px-3 text-left transition-colors" style={{ background: on ? C.accentSoft : C.raised, boxShadow: on ? `inset 0 0 0 1.5px ${C.accent}` : undefined }}>
                                <ProjectTile id={p.id} size={30} />
                                <span className="min-w-0 flex-1">
                                    <span className="block truncate text-[15px] font-medium">{p.name}</span>
                                    <span className="block truncate text-[11.5px]" style={{ color: C.mute }}>{p.repo}</span>
                                </span>
                            </button>
                        );
                    })}
                </div>

                <div className="mb-2 mt-5 px-1 text-[13px] font-semibold uppercase tracking-[0.06em]" style={{ color: C.mute }}>Runs on</div>
                <div className="flex rounded-[16px] p-[3px]" style={{ background: C.raised }}>
                    {(Object.keys(machines) as MachineId[]).map((id) => {
                        const m = machines[id];
                        const on = id === machine;
                        return (
                            <button key={id} onClick={() => setMachine(id)} className="relative flex h-[50px] flex-1 flex-col items-center justify-center">
                                {on && <motion.span layoutId="p1-machine" className="absolute inset-0 rounded-[13px]" style={{ background: C.hover, boxShadow: "0 2px 8px rgba(0,0,0,0.3)" }} transition={spring} />}
                                <span className="relative flex items-center gap-2 text-[15px] font-medium">
                                    <Dot color={m.color} size={7} />
                                    {m.name}
                                </span>
                                <span className="relative text-[11.5px]" style={{ color: C.mute }}>{m.agents} agents · CPU {m.cpu}%</span>
                            </button>
                        );
                    })}
                </div>

                <div className="mb-2 mt-5 px-1 text-[13px] font-semibold uppercase tracking-[0.06em]" style={{ color: C.mute }}>First message</div>
                <div className="rounded-[18px] px-4 py-3" style={{ background: C.raised }}>
                    <textarea value={prompt} onChange={(e) => setPrompt(e.target.value)} rows={4} placeholder="Tell the agent what to do. It starts as soon as the workspace is ready." data-shot="ws-prompt" className="w-full resize-none bg-transparent text-[16px] leading-[1.45] outline-none placeholder:text-[#5e5c57]" />
                    <div className="mt-1 flex items-center gap-1 text-[13px]" style={{ color: C.mute }}>
                        <Zap size={13} color={C.accent} fill={C.accent} /> Opus 5.5 · High
                    </div>
                </div>
            </div>
        </Sheet>
    );
}

// Terminal -----------------------------------------------------------------------------------------------------------

function TerminalScreen({ workspaceId, back, onBack }: { workspaceId: string; back: string; onBack: () => void }) {
    const phone = usePhone();
    const w = phone.workspace(workspaceId);
    const [tab, setTab] = useState(terminalTabs[0].id);
    const [typed, setTyped] = useState("");
    const [lines, setLines] = useState<Record<string, { text: string; tone?: string }[]>>({
        tests: terminalLines,
        zsh: [{ text: "Last login: Sat Nov 28 09:12 on ttys004", tone: "mute" }, { text: "~ $ ", tone: "mute" }],
    });
    const [ctrl, setCtrl] = useState(false);
    const shown = lines[tab] ?? [];
    const end = useRef<HTMLDivElement>(null);
    useEffect(() => {
        end.current?.scrollIntoView({ block: "end" });
    }, [shown.length, tab]);
    const tones: Record<string, string> = { mute: "#8a8780", add: C.add, del: C.del, amber: stateColor.working, blue: stateColor.unread };
    const submit = () => {
        setLines((all) => {
            const cur = all[tab] ?? [];
            const prompt = cur[cur.length - 1]?.text ?? "$ ";
            const out = typed.trim() === "" ? [] : typed.trim() === "clear" ? null : [{ text: `zsh: ran “${typed.trim()}”`, tone: "mute" }];
            if (out === null) return { ...all, [tab]: [{ text: prompt, tone: "mute" }] };
            return { ...all, [tab]: [...cur.slice(0, -1), { text: prompt + typed }, ...out, { text: prompt, tone: "mute" }] };
        });
        setTyped("");
    };
    return (
        <div className="flex h-full flex-col" style={{ background: "#0a0a09" }} data-shot="terminal-screen">
            <NavBar back={back} onBack={onBack} right={<span className="pr-3 text-[13px]" style={{ color: C.mute }}>{w ? machines[w.machine].short : ""}</span>}>
                <div className="flex rounded-full p-[3px]" style={{ background: C.card }}>
                    {terminalTabs.map((t) => (
                        <button key={t.id} onClick={() => setTab(t.id)} className="relative flex h-[32px] items-center gap-[6px] px-4 text-[14px] font-medium" style={{ color: t.id === tab ? C.text : C.soft }}>
                            {t.id === tab && <motion.span layoutId="p1-term" className="absolute inset-0 rounded-full" style={{ background: C.hover }} transition={spring} />}
                            <span className="relative flex"><Dot color={machines[t.machine].color} size={6} /></span>
                            <span className="relative" style={{ fontFamily: mono }}>{t.title}</span>
                        </button>
                    ))}
                </div>
            </NavBar>
            <div className="flex-1 overflow-y-auto px-4 pt-3 text-[11.5px] leading-[1.7]" style={{ fontFamily: mono, scrollbarWidth: "none" }}>
                {shown.map((l, i) => (
                    <div key={i} className="whitespace-pre-wrap break-all" style={{ color: l.tone ? tones[l.tone] : "#e7e5e0" }}>
                        {l.text || " "}
                        {i === shown.length - 1 && (
                            <>
                                <span style={{ color: "#e7e5e0" }}>{typed}</span>
                                <motion.span className="ml-[1px] inline-block h-[15px] w-[8px] translate-y-[3px]" style={{ background: C.accent }} animate={{ opacity: [1, 0] }} transition={{ duration: 0.9, repeat: Infinity, repeatType: "reverse" }} />
                            </>
                        )}
                    </div>
                ))}
                <div ref={end} className="h-4" />
            </div>
            <div className="px-2 pt-2" style={{ paddingBottom: SAFE_BOTTOM - 6, background: "#141413", borderTop: `0.5px solid ${C.line}` }}>
                <div className="flex gap-[6px] overflow-x-auto pb-2" style={{ scrollbarWidth: "none" }}>
                    {terminalKeys.map((k) => (
                        <button key={k} onClick={() => (k === "ctrl" ? setCtrl((c) => !c) : undefined)} className="h-[38px] min-w-[44px] shrink-0 rounded-[10px] px-3 text-[14px] font-medium" style={{ fontFamily: mono, background: k === "ctrl" && ctrl ? C.accent : C.raised, color: C.text, boxShadow: "0 1px 0 rgba(0,0,0,0.5)" }}>
                            {k}
                        </button>
                    ))}
                </div>
                <form onSubmit={(e) => { e.preventDefault(); submit(); }} className="flex items-center gap-2 rounded-[12px] px-3" style={{ background: C.card }}>
                    <span style={{ fontFamily: mono, color: C.accent }}>$</span>
                    <input value={typed} onChange={(e) => setTyped(e.target.value)} placeholder="Type a command" className="h-[42px] flex-1 bg-transparent text-[15px] outline-none placeholder:text-[#5e5c57]" style={{ fontFamily: mono }} data-shot="term-input" />
                    <button type="submit" aria-label="Run" className="flex h-[30px] w-[30px] items-center justify-center rounded-full" style={{ background: typed ? C.accent : C.raised }}>
                        <ArrowUp size={16} strokeWidth={2.6} />
                    </button>
                </form>
            </div>
        </div>
    );
}

