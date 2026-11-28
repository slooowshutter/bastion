"use client";

// P3 "Deck": the home is the Dashboard, the workspaces are a deck of cards, and a card zooms open into its workspace,
// where the chats are pages you swipe through, as stories. Learns from Arc Search, Safari's tab grid, Wallet and Fitness.

import { AnimatePresence, animate, motion, useMotionValue, useTransform, type PanInfo } from "framer-motion";
import {
    Archive,
    ArchiveRestore,
    ArrowUp,
    Bot,
    Check,
    ChevronDown,
    ChevronLeft,
    CircleCheck,
    CircleX,
    Ellipsis,
    FileText,
    GitBranch,
    GitPullRequest,
    Globe,
    LoaderCircle,
    MailOpen,
    Pencil,
    Pin,
    PinOff,
    Plus,
    Search,
    Sparkles,
    Square,
    SquareTerminal,
    X,
} from "lucide-react";
import { useEffect, useMemo, useRef, useState } from "react";
import {
    account,
    activity,
    count,
    efforts,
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
    type Block,
    type ChangedFile,
    type Chat,
    type MachineId,
    type ToolKind,
    type ToolStep,
    type Workspace,
} from "../data";
import { Rich, SAFE_BOTTOM, SAFE_TOP, SCREEN, SwipeRow } from "../kit";
import { usePhone } from "../state";
import type { PhoneMeta } from "./index";

export const meta: PhoneMeta = {
    id: "p3",
    name: "Deck",
    inspiredBy: "Arc Search, Safari's tab grid, Wallet, Fitness",
    idea: "The home is the Dashboard: what needs you sits on top as a stack of cards you answer in place, then your usage, your Macs and your day. Every workspace is a card; tap one and it zooms open. Inside, each chat is a page you swipe to, like stories, instead of a row of tabs.",
    tryThis: [
        "Allow or Deny the command on the top card, or swipe it sideways to see the next thing that needs you",
        "Flick a workspace card up to archive it, then tap Undo",
        "Press and hold a card for Pin, Mark as read and Archive",
        "Open Standings tie-break and swipe left and right between its three chats",
        "Switch to Changes or Terminal at the bottom of a workspace",
        "Tap + to make a workspace; it opens as soon as it is made",
    ],
    tone: "light",
    background: "#07080b",
};

// Look ---------------------------------------------------------------------------------------------------------------

const C = {
    bg: "#07080b",
    card: "#111219",
    raised: "#191a23",
    high: "#22232e",
    line: "rgba(255,255,255,0.07)",
    lineStrong: "rgba(255,255,255,0.12)",
    text: "#f4f4f7",
    body: "#d4d4da",
    soft: "#a3a3ad",
    mute: "#6e6e79",
    add: "#74d39a",
    del: "#f0766b",
    orange: "#f5894d",
};
const ROUND = { fontFamily: "var(--font-rounded)" } as const;
const MONO = { fontFamily: "var(--font-sf-mono)" } as const;
const spring = { type: "spring", stiffness: 420, damping: 38 } as const;
const soft = { type: "spring", stiffness: 300, damping: 32 } as const;

const css = `
@keyframes p3-pulse { 0%,100% { opacity: 1; transform: scale(1) } 50% { opacity: .35; transform: scale(.82) } }
@keyframes p3-shimmer { from { background-position: 200% 0 } to { background-position: -200% 0 } }
@keyframes p3-blink { 0%,49% { opacity: 1 } 50%,100% { opacity: 0 } }
.p3-code { background: rgba(255,255,255,.08); font-family: var(--font-sf-mono) }
.p3-file { font-family: var(--font-sf-mono); font-size: .9em; text-decoration: underline; text-decoration-color: rgba(255,255,255,.3); text-underline-offset: 3px }
.p3-scroll { scrollbar-width: none } .p3-scroll::-webkit-scrollbar { display: none }
.p3-shimmer { background: linear-gradient(90deg, #6e6e79 0%, #6e6e79 35%, #f4f4f7 50%, #6e6e79 65%, #6e6e79 100%); background-size: 200% 100%; -webkit-background-clip: text; background-clip: text; color: transparent; animation: p3-shimmer 1.8s linear infinite }
`;

// The design ---------------------------------------------------------------------------------------------------------

type Sheet = null | "new" | "archived";
type Rect = { top: number; left: number; width: number; height: number };

/** Where a card sits on the screen, for the zoom to start and end on it. */
function cardRect(id: string): Rect | null {
    const card = document.querySelector(`[data-card="${id}"]`);
    const screen = card?.closest("[data-phone-screen]");
    if (!card || !screen) return null;
    const a = card.getBoundingClientRect();
    const b = screen.getBoundingClientRect();
    // Only a card that shows counts: one scrolled away gives the fade instead.
    if (a.bottom < b.top || a.top > b.bottom) return null;
    return { top: a.top - b.top, left: a.left - b.left, width: a.width, height: a.height };
}
const inset = (r: Rect | null) =>
    r ? `inset(${r.top}px ${SCREEN.width - r.left - r.width}px ${SCREEN.height - r.top - r.height}px ${r.left}px round 22px)` : "inset(30% 12% 30% 12% round 40px)";

export default function Design() {
    const phone = usePhone();
    const [openId, setOpenId] = useState<string | null>(null);
    const [sheet, setSheet] = useState<Sheet>(null);
    const [menuId, setMenuId] = useState<string | null>(null);
    const [rect, setRect] = useState<Rect | null>(null);
    const open = openId ? phone.workspace(openId) : undefined;
    const menuWs = menuId ? phone.workspace(menuId) : undefined;

    const openWorkspace = (id: string) => {
        setMenuId(null);
        setRect(cardRect(id));
        setOpenId(id);
    };
    const close = () => {
        if (openId) setRect(cardRect(openId));
        setOpenId(null);
    };

    return (
        <div className="absolute inset-0 overflow-hidden" style={{ background: C.bg, color: C.text }}>
            <style>{css}</style>
            <Home onOpen={openWorkspace} onMenu={setMenuId} onNew={() => setSheet("new")} onArchived={() => setSheet("archived")} hiddenId={openId} />

            <AnimatePresence custom={rect}>
                {open && !open.archived && (
                    <WorkspaceView
                        key={open.id}
                        ws={open}
                        rect={rect}
                        onClose={close}
                        onArchive={() => {
                            setRect(null);
                            setOpenId(null);
                            setTimeout(() => phone.archive(open.id), 380);
                        }}
                    />
                )}
            </AnimatePresence>

            <AnimatePresence>{menuWs && <CardMenu key={menuWs.id} ws={menuWs} onClose={() => setMenuId(null)} onOpen={() => openWorkspace(menuWs.id)} />}</AnimatePresence>

            <SheetPanel open={sheet === "new"} onClose={() => setSheet(null)} label="New workspace">
                <NewWorkspace
                    onDone={(id) => {
                        setSheet(null);
                        setTimeout(() => {
                            setRect(null);
                            setOpenId(id);
                        }, 260);
                    }}
                    onCancel={() => setSheet(null)}
                />
            </SheetPanel>
            <SheetPanel open={sheet === "archived"} onClose={() => setSheet(null)} label="Archived">
                <ArchivedList onClose={() => setSheet(null)} />
            </SheetPanel>

            <UndoToast lifted={!!open} />
        </div>
    );
}

// Home: the Dashboard, then the deck ---------------------------------------------------------------------------------

function Home({ onOpen, onMenu, onNew, onArchived, hiddenId }: { onOpen: (id: string) => void; onMenu: (id: string) => void; onNew: () => void; onArchived: () => void; hiddenId: string | null }) {
    const phone = usePhone();
    const running = machines.home.agents + machines.work.agents;
    return (
        <>
            <motion.div layoutScroll className="p3-scroll absolute inset-0 overflow-y-auto" data-shot="home-scroll">
                <div style={{ paddingTop: SAFE_TOP + 6, paddingBottom: SAFE_BOTTOM + 96 }} className="px-4">
                    <header className="flex items-end justify-between px-1 pb-4 pt-2">
                        <div>
                            <div className="flex items-center gap-1.5 text-[13px] font-medium" style={{ color: C.soft }}>
                                <span className="h-[7px] w-[7px] rounded-full" style={{ background: "#4ade80", animation: "p3-pulse 2s ease-in-out infinite" }} />
                                Sunday evening · {running} agents running
                            </div>
                            <h1 className="mt-1 text-[34px] font-bold leading-[1.05] tracking-[-0.03em]">Pitwall</h1>
                        </div>
                        <button
                            className="mb-1 flex h-[38px] items-center gap-2 rounded-full pl-1 pr-3 text-[13px] font-semibold"
                            style={{ background: C.raised, border: `1px solid ${C.line}` }}
                            aria-label="Personal, Claude account b"
                        >
                            <span className="flex h-[30px] w-[30px] items-center justify-center rounded-full bg-white text-[14px] font-bold text-black">P</span>
                            <span style={{ color: C.soft }}>Personal</span>
                        </button>
                    </header>

                    <NeedsYouStack onOpen={onOpen} />

                    <div className="mt-3 grid grid-cols-1 gap-3">
                        <UsageRings />
                        <div className="grid grid-cols-2 gap-3">
                            <MacCard id="home" />
                            <MacCard id="work" />
                        </div>
                        <TodayCard />
                    </div>

                    <div className="mb-3 mt-8 flex items-baseline justify-between px-1">
                        <h2 className="text-[22px] font-bold tracking-[-0.02em]">Workspaces</h2>
                        <span className="text-[14px] font-medium tabular-nums" style={{ color: C.mute, ...ROUND }}>
                            {phone.active.length}
                        </span>
                    </div>
                    <div className="grid grid-cols-2 gap-[10px]" data-shot="grid">
                        <AnimatePresence initial={false}>
                            {phone.active.map((ws) => (
                                <DeckCard key={ws.id} ws={ws} onOpen={() => onOpen(ws.id)} onMenu={() => onMenu(ws.id)} hidden={hiddenId === ws.id} />
                            ))}
                        </AnimatePresence>
                        <motion.button
                            layout
                            onClick={onNew}
                            data-shot="new-card"
                            whileTap={{ scale: 0.96 }}
                            className="flex h-[176px] flex-col items-center justify-center gap-2 rounded-[22px] text-[14px] font-semibold"
                            style={{ border: `1.5px dashed ${C.lineStrong}`, color: C.soft }}
                        >
                            <span className="flex h-[42px] w-[42px] items-center justify-center rounded-full" style={{ background: C.raised }}>
                                <Plus size={22} />
                            </span>
                            New workspace
                        </motion.button>
                    </div>
                    <motion.button
                        layout
                        onClick={onArchived}
                        data-shot="archived"
                        className="mt-4 flex w-full items-center justify-between rounded-[18px] px-4 py-[14px] text-[15px] font-medium"
                        style={{ background: C.card, border: `1px solid ${C.line}` }}
                    >
                        <span className="flex items-center gap-3">
                            <Archive size={18} style={{ color: C.soft }} />
                            Archived
                        </span>
                        <span className="tabular-nums" style={{ color: C.mute, ...ROUND }}>
                            {phone.archived.length}
                        </span>
                    </motion.button>
                    <p className="mt-3 text-center text-[12px]" style={{ color: C.mute }}>
                        Flick a card up to archive it. Hold it for more.
                    </p>
                </div>
            </motion.div>
            <div className="pointer-events-none absolute inset-x-0 top-0 z-10" style={{ height: SAFE_TOP - 4, background: `linear-gradient(${C.bg} 55%, ${C.bg}00)` }} />
            <motion.button
                onClick={onNew}
                data-shot="fab"
                whileTap={{ scale: 0.9 }}
                aria-label="New workspace"
                className="absolute right-5 z-20 flex h-[58px] w-[58px] items-center justify-center rounded-full text-black shadow-[0_12px_30px_-6px_rgba(0,0,0,.8),0_0_0_1px_rgba(255,255,255,.2)]"
                style={{ bottom: SAFE_BOTTOM + 10, background: "linear-gradient(180deg,#ffffff,#d9d9e0)" }}
            >
                <Plus size={26} strokeWidth={2.4} />
            </motion.button>
        </>
    );
}

// What needs you: a stack you answer in place or swipe through -------------------------------------------------------

function NeedsYouStack({ onOpen }: { onOpen: (id: string) => void }) {
    const phone = usePhone();
    const items = phone.needsYou;
    const [index, setIndex] = useState(0);
    const at = items.length ? index % items.length : 0;
    const x = useMotionValue(0);
    const rotate = useTransform(x, [-300, 300], [-8, 8]);

    if (!items.length) {
        return (
            <motion.div initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} className="flex items-center gap-4 rounded-[26px] px-5 py-5" style={{ background: C.card, border: `1px solid ${C.line}` }}>
                <span className="flex h-[44px] w-[44px] items-center justify-center rounded-full" style={{ background: "rgba(116,211,154,.14)", color: C.add }}>
                    <Check size={22} strokeWidth={2.6} />
                </span>
                <div>
                    <div className="text-[17px] font-semibold">Nothing needs you</div>
                    <div className="text-[13.5px]" style={{ color: C.soft }}>
                        Your agents are working. You'll get a ping.
                    </div>
                </div>
            </motion.div>
        );
    }

    const order = items.map((_, i) => items[(at + i) % items.length]).slice(0, 3);
    const onDragEnd = (_: unknown, info: PanInfo) => {
        if (Math.abs(info.offset.x) > 110 || Math.abs(info.velocity.x) > 600) {
            const dir = info.offset.x > 0 ? 1 : -1;
            animate(x, dir * 460, { duration: 0.2, ease: "easeIn" }).then(() => {
                setIndex((i) => i + 1);
                x.set(0);
            });
        } else animate(x, 0, spring);
    };

    return (
        <div>
            <div className="mb-2 flex items-center justify-between px-1">
                <span className="text-[13px] font-semibold uppercase tracking-[0.08em]" style={{ color: C.orange }}>
                    Needs you
                </span>
                {items.length > 1 && (
                    <span className="flex items-center gap-1">
                        {items.map((w, i) => (
                            <span key={w.id} className="h-[6px] rounded-full transition-all duration-300" style={{ width: i === at ? 16 : 6, background: i === at ? C.text : C.high }} />
                        ))}
                    </span>
                )}
            </div>
            <div className="relative" style={{ height: 240 + (order.length - 1) * 10 }}>
                {[...order].reverse().map((ws, r) => {
                    const depth = order.length - 1 - r;
                    const top = depth === 0;
                    return (
                        <motion.div
                            key={ws.id}
                            className="absolute inset-x-0 top-0"
                            initial={false}
                            animate={{ y: depth * 10, scale: 1 - depth * 0.045, opacity: depth > 1 ? 0.5 : 1 }}
                            transition={spring}
                            style={{ zIndex: 10 - depth, ...(top ? { x, rotate } : {}) }}
                            drag={top && items.length > 1 ? "x" : false}
                            dragDirectionLock
                            dragMomentum={false}
                            onDragEnd={onDragEnd}
                            data-shot={top ? "hero" : undefined}
                        >
                            <NeedsYouCard ws={ws} dim={!top} onOpen={() => onOpen(ws.id)} />
                        </motion.div>
                    );
                })}
            </div>
        </div>
    );
}

function NeedsYouCard({ ws, dim, onOpen }: { ws: Workspace; dim: boolean; onOpen: () => void }) {
    const phone = usePhone();
    const project = projectById[ws.project];
    const chat = ws.chats.find((c) => c.state === ws.state) ?? ws.chats[0];
    const approval = phone.blocks(chat.id).find((b): b is Extract<Block, { kind: "approval" }> => b.kind === "approval" && b.approval.status === "waiting")?.approval;
    const failed = ws.state === "failed";
    const tint = failed ? C.del : C.orange;
    return (
        <div
            className="relative h-[240px] overflow-hidden rounded-[28px] p-5"
            style={{
                background: `radial-gradient(120% 90% at 0% 0%, ${tint}2e 0%, transparent 55%), linear-gradient(180deg, #1a1b24, #12131a)`,
                border: `1px solid ${tint}55`,
                boxShadow: dim ? "none" : `0 22px 50px -24px ${tint}88`,
            }}
        >
            <button className="flex w-full items-start gap-3 text-left" onClick={onOpen} data-shot={dim ? undefined : "hero-open"}>
                <ProjectBadge id={ws.project} size={40} />
                <div className="min-w-0 flex-1">
                    <div className="truncate text-[18px] font-semibold tracking-[-0.01em]">{ws.name}</div>
                    <div className="mt-[1px] flex items-center gap-1.5 text-[13px]" style={{ color: C.soft }}>
                        <span className="truncate">{chat.title}</span>
                        <span>·</span>
                        <span>{project?.name}</span>
                    </div>
                </div>
                <span className="mt-1 text-[13px] tabular-nums" style={{ color: C.mute }}>
                    {ws.age}
                </span>
            </button>
            {approval ? (
                <>
                    <div className="mt-4 flex items-center gap-2 text-[14.5px]" style={{ color: C.body }}>
                        <SquareTerminal size={17} style={{ color: C.orange }} />
                        Run a command on
                        <MachineName id={approval.machine} />
                    </div>
                    <div className="mt-2 truncate rounded-[14px] px-3.5 py-3 text-[14px]" style={{ background: "rgba(0,0,0,.45)", border: `1px solid ${C.line}`, ...MONO }}>
                        <span style={{ color: C.mute }}>$ </span>
                        {approval.command}
                    </div>
                    <div className="mt-4 grid grid-cols-[1fr_1.6fr] gap-2.5">
                        <motion.button
                            whileTap={{ scale: 0.95 }}
                            data-shot={dim ? undefined : "hero-deny"}
                            onClick={() => phone.answer(chat.id, approval.id, false)}
                            className="h-[48px] rounded-full text-[16px] font-semibold"
                            style={{ background: "rgba(255,255,255,.08)" }}
                        >
                            Deny
                        </motion.button>
                        <motion.button
                            whileTap={{ scale: 0.95 }}
                            data-shot={dim ? undefined : "hero-allow"}
                            onClick={() => phone.answer(chat.id, approval.id, true)}
                            className="h-[48px] rounded-full bg-white text-[16px] font-semibold text-black"
                        >
                            Allow
                        </motion.button>
                    </div>
                </>
            ) : failed ? (
                <>
                    <div className="mt-4 flex items-start gap-2 text-[15px] leading-[1.4]" style={{ color: C.body }}>
                        <CircleX size={18} className="mt-[1px] shrink-0" style={{ color: C.del }} />
                        {chat.preview}
                    </div>
                    <div className="mt-2 text-[13.5px] leading-[1.45]" style={{ color: C.soft }}>
                        Claude account b is at its limit. It resets at {account.fiveHourReset}.
                    </div>
                    <div className="absolute inset-x-5 bottom-5">
                        <motion.button whileTap={{ scale: 0.96 }} onClick={onOpen} className="h-[48px] w-full rounded-full bg-white text-[16px] font-semibold text-black">
                            Open the chat
                        </motion.button>
                    </div>
                </>
            ) : (
                <>
                    <div className="mt-4 text-[15px] leading-[1.45]" style={{ color: C.body }}>
                        {chat.preview}
                    </div>
                    <div className="absolute inset-x-5 bottom-5">
                        <motion.button whileTap={{ scale: 0.96 }} onClick={onOpen} className="h-[48px] w-full rounded-full bg-white text-[16px] font-semibold text-black">
                            Open the chat
                        </motion.button>
                    </div>
                </>
            )}
        </div>
    );
}

// The Dashboard's cards ----------------------------------------------------------------------------------------------

function Ring({ r, value, color, width = 13 }: { r: number; value: number; color: string; width?: number }) {
    const length = 2 * Math.PI * r;
    return (
        <>
            <circle r={r} cx={64} cy={64} fill="none" stroke={color} strokeOpacity={0.18} strokeWidth={width} />
            <motion.circle
                r={r}
                cx={64}
                cy={64}
                fill="none"
                stroke={color}
                strokeWidth={width}
                strokeLinecap="round"
                strokeDasharray={length}
                initial={{ strokeDashoffset: length }}
                animate={{ strokeDashoffset: length * (1 - value / 100) }}
                transition={{ duration: 1.1, ease: [0.2, 0.8, 0.2, 1], delay: 0.15 }}
                transform="rotate(-90 64 64)"
            />
        </>
    );
}

function UsageRings() {
    const rows = [
        { label: "5-hour window", value: account.fiveHour, note: `Resets at ${account.fiveHourReset}`, color: "#ff5a6a" },
        { label: "This week", value: account.week, note: `Resets ${account.weekReset}`, color: "#a3f05b" },
        { label: "Fable", value: account.fable, note: "Of the week", color: "#5ad8ff" },
    ];
    return (
        <div className="flex items-center gap-5 rounded-[26px] p-4 pr-5" style={{ background: C.card, border: `1px solid ${C.line}` }} data-shot="usage">
            <svg width={128} height={128} viewBox="0 0 128 128" className="shrink-0">
                <Ring r={57} value={rows[0].value} color={rows[0].color} />
                <Ring r={41} value={rows[1].value} color={rows[1].color} />
                <Ring r={25} value={rows[2].value} color={rows[2].color} />
            </svg>
            <div className="flex min-w-0 flex-1 flex-col gap-2.5">
                <div className="flex items-baseline justify-between">
                    <span className="text-[15px] font-semibold">Usage</span>
                    <span className="text-[12px]" style={{ color: C.mute }}>
                        {account.plan}
                    </span>
                </div>
                {rows.map((row) => (
                    <div key={row.label} className="flex items-center justify-between gap-2">
                        <div className="min-w-0">
                            <div className="truncate text-[12.5px]" style={{ color: C.soft }}>
                                {row.label}
                            </div>
                            <div className="truncate text-[11px]" style={{ color: C.mute }}>
                                {row.note}
                            </div>
                        </div>
                        <span className="text-[22px] font-bold tabular-nums leading-none" style={{ color: row.color, ...ROUND }}>
                            {row.value}
                            <span className="text-[13px]">%</span>
                        </span>
                    </div>
                ))}
            </div>
        </div>
    );
}

function Meter({ label, value }: { label: string; value: number }) {
    return (
        <div className="flex items-center gap-2 text-[11.5px]" style={{ color: C.mute }}>
            <span className="w-[28px]">{label}</span>
            <span className="h-[5px] flex-1 overflow-hidden rounded-full" style={{ background: C.high }}>
                <motion.span className="block h-full rounded-full" style={{ background: C.soft }} initial={{ width: 0 }} animate={{ width: `${value}%` }} transition={{ duration: 0.9, delay: 0.2 }} />
            </span>
            <span className="w-[28px] text-right tabular-nums" style={{ color: C.soft }}>
                {value}%
            </span>
        </div>
    );
}

function MacCard({ id }: { id: MachineId }) {
    const m = machines[id];
    return (
        <div className="rounded-[22px] p-3.5" style={{ background: C.card, border: `1px solid ${C.line}` }}>
            <div className="flex items-center justify-between">
                <span className="flex items-center gap-2 text-[14.5px] font-semibold">
                    <span className="h-[8px] w-[8px] rounded-full" style={{ background: m.color, boxShadow: `0 0 10px ${m.color}` }} />
                    {m.name}
                </span>
            </div>
            <div className="mt-2 flex items-baseline gap-1.5">
                <span className="text-[28px] font-bold leading-none" style={ROUND}>
                    {m.agents}
                </span>
                <span className="text-[12.5px]" style={{ color: C.soft }}>
                    agents · online
                </span>
            </div>
            <div className="mt-3 flex flex-col gap-1.5">
                <Meter label="CPU" value={m.cpu} />
                <Meter label="Mem" value={m.memory} />
            </div>
        </div>
    );
}

function TodayCard() {
    const max = Math.max(...activity);
    return (
        <div className="rounded-[26px] p-4" style={{ background: C.card, border: `1px solid ${C.line}` }} data-shot="today">
            <div className="flex items-baseline justify-between">
                <span className="text-[15px] font-semibold">Today</span>
                <span className="text-[12px]" style={{ color: C.mute }}>
                    Agent calls, last 24 hours
                </span>
            </div>
            <div className="mt-3 grid grid-cols-3 gap-2">
                <Stat value={`$${today.cost.toFixed(2)}`} label={<span style={{ color: C.add }}>↓ {Math.abs(today.costChange)}% on Saturday</span>} />
                <Stat
                    value={
                        <span>
                            <span style={{ color: C.add }}>+{count(today.linesAdded)}</span>
                        </span>
                    }
                    label={<span style={{ color: C.del }}>−{today.linesRemoved} lines</span>}
                />
                <Stat value={String(today.merged)} label="PRs merged" />
            </div>
            <div className="mt-4 flex h-[64px] items-end gap-[3px]">
                {activity.map((v, i) => (
                    <motion.span
                        key={i}
                        className="flex-1 rounded-[3px]"
                        initial={{ height: 2 }}
                        animate={{ height: Math.max(3, (v / max) * 64) }}
                        transition={{ ...soft, delay: 0.2 + i * 0.015 }}
                        style={{ background: i === activity.length - 1 ? "#fff" : i > 15 ? "#8b8bff" : "#3b3b52" }}
                    />
                ))}
            </div>
            <div className="mt-1.5 flex justify-between text-[11px]" style={{ color: C.mute }}>
                <span>7 PM</span>
                <span>Midnight</span>
                <span>Noon</span>
                <span>Now</span>
            </div>
        </div>
    );
}

function Stat({ value, label }: { value: React.ReactNode; label: React.ReactNode }) {
    return (
        <div className="min-w-0">
            <div className="truncate text-[24px] font-bold leading-[1.1] tracking-[-0.01em]" style={ROUND}>
                {value}
            </div>
            <div className="mt-0.5 truncate text-[11.5px]" style={{ color: C.soft }}>
                {label}
            </div>
        </div>
    );
}

// A card of the deck -------------------------------------------------------------------------------------------------

function ProjectBadge({ id, size = 30 }: { id: string; size?: number }) {
    const p = projectById[id];
    return (
        <span
            className="flex shrink-0 items-center justify-center font-bold text-white"
            style={{ width: size, height: size, borderRadius: size * 0.3, background: `linear-gradient(160deg, ${p?.color ?? "#666"}, ${p?.color ?? "#666"}aa)`, fontSize: size * 0.45, ...ROUND }}
        >
            {p?.letter ?? "?"}
        </span>
    );
}

function StateDot({ state, size = 8 }: { state: Workspace["state"]; size?: number }) {
    return (
        <span
            className="inline-block shrink-0 rounded-full"
            style={{ width: size, height: size, background: stateColor[state], animation: state === "working" ? "p3-pulse 1.4s ease-in-out infinite" : undefined, boxShadow: state === "idle" ? undefined : `0 0 8px ${stateColor[state]}aa` }}
        />
    );
}

function MachineName({ id, small }: { id: MachineId; small?: boolean }) {
    const m = machines[id];
    return (
        <span className={`inline-flex items-center gap-1.5 font-medium ${small ? "text-[12px]" : ""}`} style={{ color: small ? C.soft : C.text }}>
            <span className="rounded-full" style={{ width: small ? 6 : 8, height: small ? 6 : 8, background: m.color }} />
            {small ? m.short : m.name}
        </span>
    );
}

function DeckCard({ ws, onOpen, onMenu, hidden }: { ws: Workspace; onOpen: () => void; onMenu: () => void; hidden: boolean }) {
    const phone = usePhone();
    const y = useMotionValue(0);
    const opacity = useTransform(y, [-380, -180, 0], [0, 1, 1]);
    const scale = useTransform(y, [-320, 0], [0.82, 1]);
    const hint = useTransform(y, [-140, -60, 0], [1, 0, 0]);
    const press = useRef<ReturnType<typeof setTimeout> | null>(null);
    const longPressed = useRef(false);
    const dragged = useRef(false);
    const [lifted, setLifted] = useState(false);
    const project = projectById[ws.project];
    const tint = project?.color ?? "#888";

    const clear = () => {
        if (press.current) clearTimeout(press.current);
        press.current = null;
    };
    const onDragEnd = (_: unknown, info: PanInfo) => {
        if (info.offset.y < -120 || info.velocity.y < -700) {
            animate(y, -900, { duration: 0.28, ease: [0.4, 0, 1, 1] }).then(() => phone.archive(ws.id));
        } else animate(y, 0, spring);
    };

    return (
        <motion.div
            layout
            data-card={ws.id}
            initial={{ opacity: 0, scale: 0.9 }}
            animate={{ opacity: hidden ? 0 : 1, scale: 1 }}
            exit={{ opacity: 0, scale: 0.85, transition: { duration: 0.18 } }}
            transition={soft}
            style={{ borderRadius: 22, zIndex: lifted ? 30 : 0 }}
            className="relative"
        >
            <motion.div
                drag="y"
                dragDirectionLock
                dragConstraints={{ top: 0, bottom: 0 }}
                dragElastic={{ top: 1, bottom: 0.05 }}
                dragMomentum={false}
                onDragStart={() => {
                    dragged.current = true;
                    setLifted(true);
                    clear();
                }}
                onDragEnd={(e, info) => {
                    setLifted(false);
                    onDragEnd(e, info);
                }}
                onPointerDown={() => {
                    longPressed.current = false;
                    dragged.current = false;
                    clear();
                    press.current = setTimeout(() => {
                        longPressed.current = true;
                        onMenu();
                    }, 480);
                }}
                onPointerUp={clear}
                onPointerCancel={clear}
                onClick={() => {
                    clear();
                    if (!longPressed.current && !dragged.current) onOpen();
                }}
                whileTap={{ scale: 0.97 }}
                style={{
                    y,
                    opacity,
                    scale,
                    borderRadius: 22,
                    background: `radial-gradient(130% 80% at 0% 0%, ${tint}30 0%, transparent 60%), ${C.card}`,
                    border: `1px solid ${ws.state === "needs-you" ? `${C.orange}88` : ws.state === "failed" ? `${C.del}77` : C.line}`,
                }}
                className="relative flex h-[176px] cursor-pointer select-none flex-col p-3.5"
                data-shot={`card-${ws.id}`}
            >
                <div className="flex items-center gap-2">
                    <span className="relative shrink-0">
                        <ProjectBadge id={ws.project} size={28} />
                        {ws.pinned && (
                            <span className="absolute -bottom-1 -right-1 flex h-[15px] w-[15px] items-center justify-center rounded-full bg-white text-black" style={{ boxShadow: `0 0 0 2px ${C.card}` }} aria-label="Pinned">
                                <Pin size={9} strokeWidth={2.8} className="rotate-45" />
                            </span>
                        )}
                    </span>
                    <span className="flex min-w-0 items-center gap-1.5 text-[11.5px]">
                        {ws.state !== "idle" ? (
                            <>
                                <StateDot state={ws.state} size={7} />
                                <span className="truncate font-semibold" style={{ color: stateColor[ws.state] }}>
                                    {stateLabel[ws.state]}
                                </span>
                            </>
                        ) : (
                            <span className="truncate font-medium" style={{ color: C.mute }}>
                                {project?.name}
                            </span>
                        )}
                    </span>
                    <span className="flex-1" />
                    <button
                        onPointerDown={(e) => e.stopPropagation()}
                        onClick={(e) => {
                            e.stopPropagation();
                            onMenu();
                        }}
                        aria-label="More"
                        data-shot={`more-${ws.id}`}
                        className="-mr-2 -mt-1 flex h-[32px] w-[32px] shrink-0 items-center justify-center rounded-full"
                        style={{ color: C.soft }}
                    >
                        <Ellipsis size={18} />
                    </button>
                </div>
                <div className="mt-2.5 line-clamp-2 text-[15.5px] font-semibold leading-[1.22] tracking-[-0.01em]">{ws.name}</div>
                <div className="mt-1 line-clamp-2 text-[12.5px] leading-[1.35]" style={{ color: ws.state === "failed" ? C.del : ws.state === "needs-you" ? C.orange : C.soft }}>
                    {ws.detail}
                </div>
                <div className="mt-auto flex items-center justify-between pt-2 text-[11.5px]">
                    {ws.added + ws.removed > 0 ? (
                        <span className="font-medium tabular-nums">
                            <span style={{ color: C.add }}>+{count(ws.added)}</span> <span style={{ color: C.del }}>−{count(ws.removed)}</span>
                        </span>
                    ) : (
                        <span style={{ color: C.mute }}>No changes</span>
                    )}
                    <span className="flex items-center gap-1">
                        <MachineName id={ws.machine} small />
                        <span className="tabular-nums" style={{ color: C.mute }}>
                            · {ws.age}
                        </span>
                    </span>
                </div>
                <motion.div className="pointer-events-none absolute inset-x-0 -top-10 flex justify-center" style={{ opacity: hint }}>
                    <span className="flex items-center gap-1.5 rounded-full bg-white px-3 py-1.5 text-[12px] font-semibold text-black shadow-lg">
                        <Archive size={13} />
                        Let go to archive
                    </span>
                </motion.div>
            </motion.div>
        </motion.div>
    );
}

// The menu of a card: hold it, or tap ⋯ ------------------------------------------------------------------------------

function CardMenu({ ws, onClose, onOpen }: { ws: Workspace; onClose: () => void; onOpen: () => void }) {
    const phone = usePhone();
    const unread = ws.chats.some((c) => c.state === "unread");
    const items = [
        { id: "open", label: "Open", icon: <ChevronLeft size={18} className="rotate-180" />, run: onOpen },
        { id: "pin", label: ws.pinned ? "Unpin" : "Pin to the top", icon: ws.pinned ? <PinOff size={18} /> : <Pin size={18} />, run: () => (phone.togglePin(ws.id), onClose()) },
        ...(unread ? [{ id: "read", label: "Mark as read", icon: <MailOpen size={18} />, run: () => (phone.markRead(ws.id), onClose()) }] : []),
        { id: "archive", label: "Archive", icon: <Archive size={18} />, danger: true, run: () => (onClose(), setTimeout(() => phone.archive(ws.id), 200)) },
    ];
    return (
        <motion.div className="absolute inset-0 z-[70] flex flex-col items-center justify-center px-8" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
            <div className="absolute inset-0" style={{ background: "rgba(4,5,8,.55)", backdropFilter: "blur(22px) saturate(1.3)" }} onClick={onClose} />
            <motion.div initial={{ scale: 0.9, y: 10 }} animate={{ scale: 1, y: 0 }} exit={{ scale: 0.92, opacity: 0 }} transition={spring} className="relative w-full">
                <div className="rounded-[24px] p-4" style={{ background: `radial-gradient(130% 80% at 0% 0%, ${projectById[ws.project]?.color ?? "#888"}30, transparent 60%), ${C.card}`, border: `1px solid ${C.lineStrong}` }}>
                    <div className="flex items-center gap-2.5">
                        <ProjectBadge id={ws.project} size={34} />
                        <div className="min-w-0">
                            <div className="truncate text-[17px] font-semibold">{ws.name}</div>
                            <div className="flex items-center gap-1.5 truncate text-[12.5px]" style={{ color: C.mute, ...MONO }}>
                                <GitBranch size={12} />
                                {ws.branch}
                            </div>
                        </div>
                    </div>
                    <div className="mt-3 text-[14px] leading-[1.4]" style={{ color: C.soft }}>
                        {ws.detail}
                    </div>
                    <div className="mt-3 flex gap-1.5">
                        {ws.chats.map((c) => (
                            <span key={c.id} className="flex items-center gap-1.5 rounded-full px-2.5 py-1 text-[12px]" style={{ background: C.raised, color: C.body }}>
                                <StateDot state={c.state} size={6} />
                                {c.title}
                            </span>
                        ))}
                    </div>
                </div>
                <div className="mt-3 overflow-hidden rounded-[18px]" style={{ background: "rgba(40,41,52,.92)", backdropFilter: "blur(20px)" }}>
                    {items.map((item, i) => (
                        <button
                            key={item.id}
                            data-shot={`menu-${item.id}`}
                            onClick={item.run}
                            className="flex h-[48px] w-full items-center justify-between px-4 text-[16px] active:bg-white/10"
                            style={{ color: "danger" in item && item.danger ? C.del : C.text, borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}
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

// A workspace, zoomed open -------------------------------------------------------------------------------------------

type View = "chat" | "changes" | "terminal";

function WorkspaceView({ ws, rect, onClose, onArchive }: { ws: Workspace; rect: Rect | null; onClose: () => void; onArchive: () => void }) {
    const phone = usePhone();
    const [view, setView] = useState<View>("chat");
    const firstUrgent = Math.max(0, ws.chats.findIndex((c) => c.state === ws.state));
    const [index, setIndex] = useState(firstUrgent);
    const [menu, setMenu] = useState(false);
    const [sheetFor, setSheetFor] = useState<string | null>(null);
    const project = projectById[ws.project];
    const pages = ws.chats.length + 1;
    const chat = index < ws.chats.length ? ws.chats[index] : undefined;

    // The chats list can grow (a new chat comes first): keep the page in range.
    useEffect(() => {
        if (index >= pages) setIndex(pages - 1);
    }, [index, pages]);

    const newChat = () => {
        phone.newChat(ws.id);
        setIndex(0);
    };

    return (
        <motion.div
            className="absolute inset-0 z-40 flex flex-col overflow-hidden"
            style={{ background: `radial-gradient(120% 40% at 0% 0%, ${project?.color ?? "#888"}26 0%, transparent 60%), ${C.bg}` }}
            custom={rect}
            variants={{
                card: (r: Rect | null) => ({ clipPath: inset(r), opacity: r ? 1 : 0 }),
                full: { clipPath: "inset(0px 0px 0px 0px round 0px)", opacity: 1 },
            }}
            initial="card"
            animate="full"
            exit="card"
            transition={{ type: "spring", stiffness: 260, damping: 32 }}
        >
            <motion.div
                className="flex min-h-0 flex-1 flex-col"
                initial={{ opacity: 0, scale: 0.94 }}
                animate={{ opacity: 1, scale: 1, transition: { delay: 0.05, ...soft } }}
                exit={{ opacity: 0, scale: 0.96, transition: { duration: 0.16 } }}
            >
                <div style={{ height: SAFE_TOP }} className="shrink-0" />
                <header className="flex h-[52px] shrink-0 items-center gap-2 pl-2 pr-3">
                    <button onClick={onClose} aria-label="Back to the deck" data-shot="back" className="flex h-[44px] w-[44px] items-center justify-center rounded-full">
                        <span className="flex h-[34px] w-[34px] items-center justify-center rounded-full" style={{ background: "rgba(255,255,255,.08)" }}>
                            <ChevronDown size={20} />
                        </span>
                    </button>
                    <ProjectBadge id={ws.project} size={30} />
                    <div className="min-w-0 flex-1">
                        <div className="truncate text-[16.5px] font-semibold leading-tight">{ws.name}</div>
                        <div className="flex items-center gap-1 truncate text-[11.5px]" style={{ color: C.mute, ...MONO }}>
                            <GitBranch size={11} className="shrink-0" />
                            <span className="truncate">{ws.branch}</span>
                        </div>
                    </div>
                    <MachineName id={ws.machine} small />
                    <button onClick={() => setMenu(true)} aria-label="More" data-shot="ws-more" className="flex h-[44px] w-[40px] items-center justify-center" style={{ color: C.soft }}>
                        <Ellipsis size={20} />
                    </button>
                </header>

                {view === "chat" && <Stories ws={ws} index={index} onPick={setIndex} />}

                <div className="relative min-h-0 flex-1">
                    <AnimatePresence mode="popLayout" initial={false}>
                        {view === "chat" ? (
                            <motion.div key="chat" className="absolute inset-0" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
                                <Pager ws={ws} index={Math.min(index, pages - 1)} setIndex={setIndex} onNewChat={newChat} />
                            </motion.div>
                        ) : view === "changes" ? (
                            <motion.div key="changes" className="absolute inset-0" initial={{ opacity: 0, x: 20 }} animate={{ opacity: 1, x: 0 }} exit={{ opacity: 0 }}>
                                <ChangesView
                                    ws={ws}
                                    onAsk={(text) => {
                                        const target = chat ?? ws.chats[0];
                                        phone.send(target.id, text);
                                        setIndex(ws.chats.indexOf(target));
                                        setView("chat");
                                    }}
                                />
                            </motion.div>
                        ) : (
                            <motion.div key="terminal" className="absolute inset-0" initial={{ opacity: 0, x: 20 }} animate={{ opacity: 1, x: 0 }} exit={{ opacity: 0 }}>
                                <TerminalView />
                            </motion.div>
                        )}
                    </AnimatePresence>
                </div>

                {view === "chat" && chat && <Composer chat={chat} onChoices={() => setSheetFor(chat.id)} />}
                <Segments view={view} setView={setView} changes={ws.added + ws.removed} />
                <div style={{ height: SAFE_BOTTOM }} className="shrink-0" />
            </motion.div>

            <SheetPanel open={!!sheetFor} onClose={() => setSheetFor(null)} label="Model and effort">
                {sheetFor && <ChoicesSheet chatId={sheetFor} onDone={() => setSheetFor(null)} />}
            </SheetPanel>
            <AnimatePresence>
                {menu && (
                    <motion.div className="absolute inset-0 z-[60]" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
                        <div className="absolute inset-0 bg-black/40" onClick={() => setMenu(false)} />
                        <motion.div
                            initial={{ scale: 0.6, opacity: 0 }}
                            animate={{ scale: 1, opacity: 1 }}
                            exit={{ scale: 0.7, opacity: 0 }}
                            transition={spring}
                            style={{ top: SAFE_TOP + 48, transformOrigin: "top right", background: "rgba(40,41,52,.96)", backdropFilter: "blur(20px)" }}
                            className="absolute right-3 w-[230px] overflow-hidden rounded-[16px] shadow-2xl"
                        >
                            {[
                                { id: "pin", label: ws.pinned ? "Unpin" : "Pin to the top", icon: ws.pinned ? <PinOff size={17} /> : <Pin size={17} />, run: () => phone.togglePin(ws.id) },
                                { id: "new", label: "New chat", icon: <Plus size={17} />, run: () => (setView("chat"), newChat()) },
                                { id: "terminal", label: "Terminal", icon: <SquareTerminal size={17} />, run: () => setView("terminal") },
                                { id: "archive", label: "Archive", icon: <Archive size={17} />, run: onArchive, danger: true },
                            ].map((item, i) => (
                                <button
                                    key={item.id}
                                    data-shot={`ws-menu-${item.id}`}
                                    onClick={() => {
                                        setMenu(false);
                                        item.run();
                                    }}
                                    className="flex h-[46px] w-full items-center justify-between px-4 text-[15.5px] active:bg-white/10"
                                    style={{ color: item.danger ? C.del : C.text, borderTop: i ? `0.5px solid ${C.lineStrong}` : undefined }}
                                >
                                    {item.label}
                                    {item.icon}
                                </button>
                            ))}
                        </motion.div>
                    </motion.div>
                )}
            </AnimatePresence>
        </motion.div>
    );
}

/** The chats as stories: one segment per chat and one for a new chat; the one in front is lit. */
function Stories({ ws, index, onPick }: { ws: Workspace; index: number; onPick: (i: number) => void }) {
    const items = [...ws.chats.map((c) => ({ id: c.id, title: c.title, state: c.state as Chat["state"] | null })), { id: "new", title: "New chat", state: null }];
    return (
        <div className="flex shrink-0 gap-1.5 px-4 pb-2 pt-1" data-shot="stories">
            {items.map((item, i) => {
                const on = i === index;
                return (
                    <button key={item.id} onClick={() => onPick(i)} data-shot={`story-${i}`} className="flex min-w-0 flex-col gap-1.5 pb-1 pt-1 text-left" style={{ flex: item.state === null ? "0 0 54px" : "1 1 0" }}>
                        <span className="relative h-[3px] w-full overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,.14)" }}>
                            {on && <motion.span layoutId="p3-story" className="absolute inset-0 rounded-full bg-white" transition={spring} />}
                        </span>
                        <span className="flex min-w-0 items-center gap-1.5 text-[12.5px] font-medium" style={{ color: on ? C.text : C.mute }}>
                            {item.state === null ? <Plus size={13} /> : item.state !== "idle" && <StateDot state={item.state} size={6} />}
                            <span className="truncate">{item.state === null ? "New" : item.title}</span>
                        </span>
                    </button>
                );
            })}
        </div>
    );
}

/** The chats, side by side: swipe to the next one. The last page makes a new chat. */
function Pager({ ws, index, setIndex, onNewChat }: { ws: Workspace; index: number; setIndex: (i: number) => void; onNewChat: () => void }) {
    const W = SCREEN.width;
    const pages = ws.chats.length + 1;
    const x = useMotionValue(-index * W);

    useEffect(() => {
        animate(x, -index * W, spring);
    }, [index, W, x]);

    const onDragEnd = (_: unknown, info: PanInfo) => {
        let next = index;
        if (info.offset.x < -W / 5 || info.velocity.x < -450) next = index + 1;
        else if (info.offset.x > W / 5 || info.velocity.x > 450) next = index - 1;
        next = Math.max(0, Math.min(pages - 1, next));
        if (next === index) animate(x, -index * W, spring);
        else setIndex(next);
    };

    return (
        <div className="absolute inset-0 overflow-hidden">
            <motion.div
                className="flex h-full"
                style={{ x, width: pages * W }}
                drag="x"
                dragDirectionLock
                dragMomentum={false}
                dragElastic={0.15}
                dragConstraints={{ left: -(pages - 1) * W, right: 0 }}
                onDragEnd={onDragEnd}
                data-shot="pager"
            >
                {ws.chats.map((c, i) => (
                    <div key={c.id} className="h-full shrink-0" style={{ width: W }}>
                        {Math.abs(i - index) <= 1 && <ChatPage chat={c} active={i === index} />}
                    </div>
                ))}
                <div className="flex h-full shrink-0 flex-col items-center justify-center px-10 text-center" style={{ width: W }}>
                    <span className="flex h-[64px] w-[64px] items-center justify-center rounded-[22px]" style={{ background: C.raised, border: `1px solid ${C.line}` }}>
                        <Sparkles size={28} style={{ color: C.soft }} />
                    </span>
                    <div className="mt-4 text-[20px] font-semibold">A new chat in {ws.name}</div>
                    <div className="mt-1.5 text-[14px] leading-[1.45]" style={{ color: C.soft }}>
                        It shares the branch and the files. Use it for a side task, so this one stays on track.
                    </div>
                    <motion.button whileTap={{ scale: 0.95 }} onClick={onNewChat} data-shot="new-chat" className="mt-6 flex h-[50px] items-center gap-2 rounded-full bg-white px-6 text-[16px] font-semibold text-black">
                        <Plus size={19} strokeWidth={2.4} />
                        New chat
                    </motion.button>
                </div>
            </motion.div>
        </div>
    );
}

// A chat --------------------------------------------------------------------------------------------------------------

function ChatPage({ chat, active }: { chat: Chat; active: boolean }) {
    const phone = usePhone();
    const blocks = phone.blocks(chat.id);
    const ref = useRef<HTMLDivElement>(null);

    useEffect(() => {
        const el = ref.current;
        if (el) el.scrollTo({ top: el.scrollHeight, behavior: active ? "smooth" : "auto" });
    }, [blocks.length, active]);

    const richCode = "rounded-[6px] px-[5px] py-[1px] text-[0.88em]";
    const showReplies = active && chat.state !== "working" && chat.state !== "needs-you" && blocks.length > 0;

    return (
        <div ref={ref} className="p3-scroll h-full overflow-y-auto px-4 pb-4 pt-2">
            {blocks.length === 0 ? (
                <div className="flex h-full flex-col items-center justify-center px-6 text-center">
                    <div className="text-[22px] font-semibold tracking-[-0.01em]">What should this chat do?</div>
                    <div className="mt-2 text-[14px]" style={{ color: C.soft }}>
                        Type below, or start from one of these.
                    </div>
                    <div className="mt-5 flex flex-wrap justify-center gap-2">
                        {["Review the branch", "Write the tests", "Explain the code"].map((t) => (
                            <button key={t} onClick={() => phone.send(chat.id, t)} className="rounded-full px-3.5 py-2 text-[14px]" style={{ background: C.raised, border: `1px solid ${C.line}` }}>
                                {t}
                            </button>
                        ))}
                    </div>
                </div>
            ) : (
                <div className="flex flex-col gap-3.5">
                    {blocks.map((b) => (
                        <motion.div key={b.id} initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} transition={soft}>
                            <BlockView block={b} chat={chat} codeClass={richCode} />
                        </motion.div>
                    ))}
                    {showReplies && (
                        <div className="-mx-4 flex gap-2 overflow-x-auto px-4 pt-1 p3-scroll" data-shot="quick-replies">
                            {quickReplies.map((q) => (
                                <motion.button
                                    whileTap={{ scale: 0.95 }}
                                    key={q}
                                    onClick={() => phone.send(chat.id, q)}
                                    className="shrink-0 rounded-full px-3.5 py-2 text-[13.5px] font-medium"
                                    style={{ background: C.raised, border: `1px solid ${C.line}`, color: C.body }}
                                >
                                    {q}
                                </motion.button>
                            ))}
                        </div>
                    )}
                </div>
            )}
        </div>
    );
}

function BlockView({ block, chat, codeClass }: { block: Block; chat: Chat; codeClass: string }) {
    const phone = usePhone();
    const rich = (text: string) => <Rich text={text} code={`${codeClass} p3-code`} bold="font-semibold text-white" file="p3-file" />;
    switch (block.kind) {
        case "user":
            return (
                <div className="flex flex-col items-end">
                    <div className="max-w-[86%] rounded-[22px] rounded-br-[8px] px-4 py-2.5 text-[15.5px] leading-[1.4]" style={{ background: "#2b2c3a" }}>
                        {block.text}
                    </div>
                    <span className="mr-1 mt-1 text-[11px]" style={{ color: C.mute }}>
                        {block.time}
                    </span>
                </div>
            );
        case "agent":
            return (
                <div className="text-[15.5px] leading-[1.5]" style={{ color: C.body }}>
                    {rich(block.text)}
                </div>
            );
        case "list":
            return (
                <ul className="flex flex-col gap-2 text-[15px] leading-[1.45]" style={{ color: C.body }}>
                    {block.items.map((item) => (
                        <li key={item} className="flex gap-2.5">
                            <span className="mt-[9px] h-[5px] w-[5px] shrink-0 rounded-full" style={{ background: C.mute }} />
                            <span>
                                {rich(item)}
                            </span>
                        </li>
                    ))}
                </ul>
            );
        case "tools":
            return <PitStop summary={block.summary} took={block.took} steps={block.steps} />;
        case "changes":
            return <ChangesCard files={block.files} />;
        case "turn":
            return (
                <div className="flex items-center gap-2 text-[11.5px]" style={{ color: C.mute }}>
                    <Bot size={12} />
                    {block.model} · {block.time} · {block.took}
                </div>
            );
        case "thinking":
            return (
                <div className="flex items-center gap-2 text-[14.5px] font-medium">
                    <LoaderCircle size={15} className="animate-spin" style={{ color: C.soft }} />
                    <span className="p3-shimmer">{block.text}…</span>
                </div>
            );
        case "approval": {
            const a = block.approval;
            const waiting = a.status === "waiting";
            return (
                <motion.div
                    layout
                    className="overflow-hidden rounded-[22px] p-4"
                    style={{
                        background: waiting ? `radial-gradient(120% 90% at 0% 0%, ${C.orange}24, transparent 60%), ${C.card}` : C.card,
                        border: `1px solid ${waiting ? `${C.orange}77` : C.line}`,
                    }}
                    data-shot="approval"
                >
                    <div className="flex items-center gap-2 text-[14.5px]" style={{ color: C.body }}>
                        <SquareTerminal size={17} style={{ color: waiting ? C.orange : C.mute }} />
                        Run a command on <MachineName id={a.machine} />
                    </div>
                    <div className="mt-1 text-[13.5px]" style={{ color: C.soft }}>
                        {a.detail}
                    </div>
                    <div className="mt-3 truncate rounded-[12px] px-3 py-2.5 text-[13.5px]" style={{ background: "rgba(0,0,0,.45)", border: `1px solid ${C.line}`, ...MONO }}>
                        <span style={{ color: C.mute }}>$ </span>
                        {a.command}
                    </div>
                    {waiting ? (
                        <div className="mt-3 grid grid-cols-[1fr_1.6fr] gap-2.5">
                            <motion.button whileTap={{ scale: 0.95 }} onClick={() => phone.answer(chat.id, a.id, false)} data-shot="deny" className="h-[46px] rounded-full text-[15.5px] font-semibold" style={{ background: "rgba(255,255,255,.08)" }}>
                                Deny
                            </motion.button>
                            <motion.button whileTap={{ scale: 0.95 }} onClick={() => phone.answer(chat.id, a.id, true)} data-shot="allow" className="h-[46px] rounded-full bg-white text-[15.5px] font-semibold text-black">
                                Allow
                            </motion.button>
                        </div>
                    ) : (
                        <div className="mt-3 flex items-center gap-1.5 text-[13.5px] font-semibold" style={{ color: a.status === "allowed" ? C.add : C.del }}>
                            {a.status === "allowed" ? <CircleCheck size={16} /> : <CircleX size={16} />}
                            {a.status === "allowed" ? "You allowed it" : "You denied it"}
                        </div>
                    )}
                </motion.div>
            );
        }
    }
}

const toolIcon: Record<ToolKind, typeof FileText> = { read: FileText, edit: Pencil, bash: SquareTerminal, search: Search, web: Globe, agent: Bot };
const toolColor: Record<ToolKind, string> = { read: "#8ab4ff", edit: "#f0b545", bash: "#74d39a", search: "#c49bff", web: "#5ad8ff", agent: "#ff8fb1" };

/** The tools of a turn, folded into one line; open, a timeline of stops. */
function PitStop({ summary, took, steps }: { summary: string; took: string; steps: ToolStep[] }) {
    const [open, setOpen] = useState(false);
    const kinds = [...new Set(steps.map((s) => s.kind))];
    return (
        <motion.div layout className="overflow-hidden rounded-[18px]" style={{ background: C.card, border: `1px solid ${C.line}` }}>
            <button onClick={() => setOpen(!open)} className="flex w-full items-center gap-3 px-3.5 py-3 text-left" data-shot="pit-stop">
                <span className="flex">
                    {kinds.slice(0, 4).map((k, i) => {
                        const Icon = toolIcon[k];
                        return (
                            <span key={k} className="flex h-[26px] w-[26px] items-center justify-center rounded-full" style={{ background: `${toolColor[k]}22`, color: toolColor[k], marginLeft: i ? -6 : 0, boxShadow: `0 0 0 2px ${C.card}` }}>
                                <Icon size={13} />
                            </span>
                        );
                    })}
                </span>
                <span className="min-w-0 flex-1 truncate text-[14px] font-medium" style={{ color: C.body }}>
                    {summary}
                </span>
                <span className="text-[12px] tabular-nums" style={{ color: C.mute }}>
                    {took}
                </span>
                <motion.span animate={{ rotate: open ? 180 : 0 }} style={{ color: C.mute }}>
                    <ChevronDown size={16} />
                </motion.span>
            </button>
            <AnimatePresence initial={false}>
                {open && (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.25 }}>
                        <div className="relative px-3.5 pb-3.5">
                            <span className="absolute bottom-6 left-[27px] top-1 w-px" style={{ background: C.lineStrong }} />
                            {steps.map((s) => {
                                const Icon = toolIcon[s.kind];
                                return (
                                    <div key={s.id} className="relative flex gap-3 py-1.5">
                                        <span className="z-[1] flex h-[26px] w-[26px] shrink-0 items-center justify-center rounded-full" style={{ background: C.raised, color: toolColor[s.kind], border: `1px solid ${C.line}` }}>
                                            <Icon size={12} />
                                        </span>
                                        <div className="min-w-0 flex-1 pt-[3px]">
                                            <div className="flex items-baseline gap-1.5 text-[13.5px]">
                                                <span style={{ color: C.soft }}>{s.title}</span>
                                                <span className="truncate" style={{ ...MONO, fontSize: 12.5 }}>
                                                    {s.target}
                                                </span>
                                                {s.added !== undefined && (
                                                    <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={MONO}>
                                                        <span style={{ color: C.add }}>+{s.added}</span> <span style={{ color: C.del }}>−{s.removed}</span>
                                                    </span>
                                                )}
                                            </div>
                                            {s.output && (
                                                <div className="mt-1.5 rounded-[10px] px-2.5 py-2 text-[11.5px] leading-[1.55]" style={{ background: "rgba(0,0,0,.4)", ...MONO, color: C.soft }}>
                                                    {s.output.map((line) => (
                                                        <div key={line} className="truncate" style={{ color: line.startsWith("✓") ? C.add : undefined }}>
                                                            {line}
                                                        </div>
                                                    ))}
                                                </div>
                                            )}
                                        </div>
                                    </div>
                                );
                            })}
                        </div>
                    </motion.div>
                )}
            </AnimatePresence>
        </motion.div>
    );
}

function ChangesCard({ files }: { files: ChangedFile[] }) {
    const added = files.reduce((n, f) => n + f.added, 0);
    const removed = files.reduce((n, f) => n + f.removed, 0);
    return (
        <div className="overflow-hidden rounded-[18px]" style={{ background: C.card, border: `1px solid ${C.line}` }}>
            <div className="flex items-center justify-between px-3.5 py-2.5 text-[13px]" style={{ borderBottom: `1px solid ${C.line}` }}>
                <span className="font-semibold">{files.length} files changed</span>
                <span className="tabular-nums" style={MONO}>
                    <span style={{ color: C.add }}>+{added}</span> <span style={{ color: C.del }}>−{removed}</span>
                </span>
            </div>
            {files.map((f) => (
                <FileRow key={f.path} file={f} />
            ))}
        </div>
    );
}

function FileRow({ file }: { file: ChangedFile }) {
    const name = file.path.split("/").pop();
    const dir = file.path.slice(0, file.path.length - (name?.length ?? 0));
    const total = file.added + file.removed || 1;
    return (
        <div className="flex items-center gap-3 px-3.5 py-2.5">
            <FileText size={15} style={{ color: file.status === "added" ? C.add : C.soft }} className="shrink-0" />
            <div className="min-w-0 flex-1">
                <div className="truncate text-[13.5px]" style={MONO}>
                    {name}
                </div>
                <div className="truncate text-[11.5px]" style={{ color: C.mute }}>
                    {dir}
                </div>
            </div>
            <div className="flex shrink-0 flex-col items-end gap-1">
                <span className="text-[12px] tabular-nums" style={MONO}>
                    <span style={{ color: C.add }}>+{count(file.added)}</span> <span style={{ color: C.del }}>−{count(file.removed)}</span>
                </span>
                <span className="flex h-[4px] w-[46px] overflow-hidden rounded-full" style={{ background: C.high }}>
                    <span style={{ width: `${(file.added / total) * 100}%`, background: C.add }} />
                    <span style={{ width: `${(file.removed / total) * 100}%`, background: C.del }} />
                </span>
            </div>
        </div>
    );
}

// The composer and its sheet -----------------------------------------------------------------------------------------

function Composer({ chat, onChoices }: { chat: Chat; onChoices: () => void }) {
    const phone = usePhone();
    const [text, setText] = useState("");
    const working = chat.state === "working";
    const send = () => {
        const t = text.trim();
        if (!t) return;
        phone.send(chat.id, t);
        setText("");
    };
    return (
        <div className="shrink-0 px-3 pb-2 pt-1">
            <div className="rounded-[24px] px-3.5 pb-2 pt-3" style={{ background: C.raised, border: `1px solid ${C.lineStrong}` }}>
                <input
                    value={text}
                    onChange={(e) => setText(e.target.value)}
                    onKeyDown={(e) => e.key === "Enter" && send()}
                    placeholder={`Ask in ${chat.title}`}
                    data-shot="composer"
                    className="w-full bg-transparent text-[16px] outline-none placeholder:text-[#6e6e79]"
                />
                <div className="mt-2 flex items-center gap-1.5">
                    <button onClick={onChoices} data-shot="model" className="flex h-[32px] items-center gap-1 rounded-full px-3 text-[13px] font-semibold" style={{ background: "rgba(255,255,255,.07)" }}>
                        {chat.model}
                        <ChevronDown size={14} style={{ color: C.mute }} />
                    </button>
                    <button onClick={onChoices} data-shot="effort" className="flex h-[32px] items-center gap-1 rounded-full px-3 text-[13px] font-medium" style={{ background: "rgba(255,255,255,.07)", color: C.soft }}>
                        {chat.effort}
                        <ChevronDown size={14} style={{ color: C.mute }} />
                    </button>
                    <span className="flex-1" />
                    <AnimatePresence mode="popLayout" initial={false}>
                        {working && !text ? (
                            <motion.button key="stop" initial={{ scale: 0.6, opacity: 0 }} animate={{ scale: 1, opacity: 1 }} exit={{ scale: 0.6, opacity: 0 }} onClick={() => phone.stop(chat.id)} aria-label="Stop" data-shot="stop" className="flex h-[36px] w-[36px] items-center justify-center rounded-full bg-white text-black">
                                <Square size={13} fill="currentColor" />
                            </motion.button>
                        ) : (
                            <motion.button
                                key="send"
                                initial={{ scale: 0.6, opacity: 0 }}
                                animate={{ scale: 1, opacity: 1 }}
                                exit={{ scale: 0.6, opacity: 0 }}
                                onClick={send}
                                aria-label="Send"
                                data-shot="send"
                                className="flex h-[36px] w-[36px] items-center justify-center rounded-full transition-colors"
                                style={{ background: text.trim() ? "#fff" : "rgba(255,255,255,.1)", color: text.trim() ? "#000" : C.mute }}
                            >
                                <ArrowUp size={19} strokeWidth={2.5} />
                            </motion.button>
                        )}
                    </AnimatePresence>
                </div>
            </div>
        </div>
    );
}

function ChoicesSheet({ chatId, onDone }: { chatId: string; onDone: () => void }) {
    const phone = usePhone();
    const chat = phone.chatOf(chatId)?.chat;
    if (!chat) return null;
    return (
        <div className="px-4 pb-2">
            <div className="mb-2 px-1 text-[13px] font-semibold uppercase tracking-[0.06em]" style={{ color: C.mute }}>
                Model
            </div>
            <div className="overflow-hidden rounded-[18px]" style={{ background: C.raised }}>
                {models.map((m, i) => (
                    <button
                        key={m.id}
                        onClick={() => phone.setChoice(chatId, { model: m.name })}
                        data-shot={`model-${m.id}`}
                        className="flex h-[56px] w-full items-center justify-between px-4 text-left active:bg-white/5"
                        style={{ borderTop: i ? `0.5px solid ${C.line}` : undefined }}
                    >
                        <span>
                            <span className="block text-[16px] font-medium">{m.name}</span>
                            <span className="block text-[12.5px]" style={{ color: C.mute }}>
                                {m.note}
                            </span>
                        </span>
                        {chat.model === m.name && <Check size={19} style={{ color: "#8b8bff" }} strokeWidth={2.6} />}
                    </button>
                ))}
            </div>
            <div className="mb-2 mt-5 px-1 text-[13px] font-semibold uppercase tracking-[0.06em]" style={{ color: C.mute }}>
                Effort
            </div>
            <div className="relative flex rounded-[14px] p-1" style={{ background: C.raised }}>
                {efforts.map((e) => (
                    <button key={e} onClick={() => phone.setChoice(chatId, { effort: e })} data-shot={`effort-${e}`} className="relative h-[38px] flex-1 text-[13px] font-semibold" style={{ color: chat.effort === e ? "#000" : C.soft }}>
                        {chat.effort === e && <motion.span layoutId="p3-effort" className="absolute inset-0 rounded-[10px] bg-white" transition={spring} />}
                        <span className="relative">{e}</span>
                    </button>
                ))}
            </div>
            <button onClick={onDone} className="mt-5 h-[50px] w-full rounded-full bg-white text-[16px] font-semibold text-black">
                Done
            </button>
        </div>
    );
}

// Changes and the terminal -------------------------------------------------------------------------------------------

/** The changed files of a workspace: the real ones from its chats, else a split of its counts across its branch's files. */
function useChangedFiles(ws: Workspace): ChangedFile[] {
    const phone = usePhone();
    return useMemo(() => {
        const found = ws.chats.flatMap((c) => phone.blocks(c.id)).flatMap((b) => (b.kind === "changes" ? b.files : []));
        if (found.length || ws.added + ws.removed === 0) return found;
        const slug = ws.branch.split("/").pop() ?? "change";
        const parts = [0.55, 0.3, 0.15];
        const names = [`src/${slug}/index.ts`, `src/${slug}/${slug}.test.ts`, "README.md"];
        return parts.map((p, i) => ({ path: names[i], added: Math.round(ws.added * p), removed: Math.round(ws.removed * (i === 2 ? 0 : p / 0.85)), status: i === 1 ? ("added" as const) : ("modified" as const) }));
    }, [ws, phone]);
}

function ChangesView({ ws, onAsk }: { ws: Workspace; onAsk: (text: string) => void }) {
    const files = useChangedFiles(ws);
    const checks = ws.checks;
    return (
        <div className="p3-scroll h-full overflow-y-auto px-4 pb-4 pt-2" data-shot="changes-view">
            <div className="grid grid-cols-2 gap-2.5">
                <div className="rounded-[20px] p-3.5" style={{ background: C.card, border: `1px solid ${C.line}` }}>
                    <div className="flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
                        <GitPullRequest size={14} />
                        Pull request
                    </div>
                    <div className="mt-1.5 text-[22px] font-bold" style={ROUND}>
                        {ws.pr ? `#${ws.pr}` : "None yet"}
                    </div>
                    <div className="text-[12px]" style={{ color: C.mute }}>
                        {ws.pr ? (ws.group === "done" ? "Merged" : "Open, ready for review") : "Ask the agent to open one"}
                    </div>
                </div>
                <div className="rounded-[20px] p-3.5" style={{ background: C.card, border: `1px solid ${C.line}` }}>
                    <div className="flex items-center gap-1.5 text-[12.5px]" style={{ color: C.soft }}>
                        {checks === "failing" ? <CircleX size={14} style={{ color: C.del }} /> : checks === "running" ? <LoaderCircle size={14} className="animate-spin" style={{ color: "#f0b545" }} /> : <CircleCheck size={14} style={{ color: checks ? C.add : C.mute }} />}
                        Checks
                    </div>
                    <div className="mt-1.5 text-[22px] font-bold capitalize" style={{ ...ROUND, color: checks === "failing" ? C.del : checks === "passing" ? C.add : checks === "running" ? "#f0b545" : C.text }}>
                        {checks ?? "Not run"}
                    </div>
                    <div className="text-[12px]" style={{ color: C.mute }}>
                        {checks === "passing" ? "Tests and lint are green" : checks === "failing" ? "2 tests fail on CI" : checks === "running" ? "Started 2 min ago" : "No CI on this branch yet"}
                    </div>
                </div>
            </div>
            <div className="mt-2.5 flex gap-2">
                {!ws.pr && (
                    <motion.button whileTap={{ scale: 0.96 }} onClick={() => onAsk("Open a PR")} data-shot="ask-pr" className="h-[44px] flex-1 rounded-full bg-white text-[15px] font-semibold text-black">
                        Ask for a pull request
                    </motion.button>
                )}
                {checks === "failing" && (
                    <motion.button whileTap={{ scale: 0.96 }} onClick={() => onAsk("Fix the failing checks")} className="h-[44px] flex-1 rounded-full text-[15px] font-semibold" style={{ background: "rgba(240,118,107,.16)", color: C.del }}>
                        Ask to fix the checks
                    </motion.button>
                )}
            </div>
            <div className="mb-2 mt-5 flex items-baseline justify-between px-1">
                <span className="text-[17px] font-semibold">Files</span>
                <span className="text-[13px] tabular-nums" style={MONO}>
                    <span style={{ color: C.add }}>+{count(ws.added)}</span> <span style={{ color: C.del }}>−{count(ws.removed)}</span>
                </span>
            </div>
            {files.length ? (
                <div className="overflow-hidden rounded-[18px]" style={{ background: C.card, border: `1px solid ${C.line}` }}>
                    {files.map((f, i) => (
                        <div key={f.path} style={{ borderTop: i ? `0.5px solid ${C.line}` : undefined }}>
                            <FileRow file={f} />
                        </div>
                    ))}
                </div>
            ) : (
                <div className="rounded-[18px] px-4 py-6 text-center text-[14px]" style={{ background: C.card, color: C.soft }}>
                    No file changed yet.
                </div>
            )}
            <div className="mt-3 flex items-center gap-1.5 px-1 text-[12px]" style={{ color: C.mute, ...MONO }}>
                <GitBranch size={12} />
                {ws.branch}
            </div>
        </div>
    );
}

const toneColor = { mute: C.mute, add: C.add, del: C.del, amber: "#f0b545", blue: "#6ea8ff" } as const;

function TerminalView() {
    const [tab, setTab] = useState(terminalTabs[0].id);
    const [typed, setTyped] = useState<string[]>([]);
    const [input, setInput] = useState("");
    const [pressed, setPressed] = useState<string | null>(null);
    const ref = useRef<HTMLDivElement>(null);
    const lines = tab === "tests" ? terminalLines : [{ text: "Last login: Sun Nov 15 18:40 on ttys002", tone: "mute" as const }, { text: "" }, { text: "~ $ ", tone: "mute" as const }];

    useEffect(() => {
        ref.current?.scrollTo({ top: ref.current.scrollHeight });
    }, [typed.length, tab]);

    const run = () => {
        if (!input.trim()) return;
        setTyped((t) => [...t, input]);
        setInput("");
    };

    return (
        <div className="flex h-full flex-col px-3 pb-2 pt-1" data-shot="terminal-view">
            <div className="mb-2 flex gap-1.5 px-1">
                {terminalTabs.map((t) => (
                    <button
                        key={t.id}
                        onClick={() => {
                            setTab(t.id);
                            setTyped([]);
                        }}
                        className="flex h-[32px] items-center gap-1.5 rounded-full px-3 text-[13px] font-medium"
                        style={{ background: tab === t.id ? C.high : "transparent", color: tab === t.id ? C.text : C.mute, ...MONO }}
                    >
                        <span className="h-[6px] w-[6px] rounded-full" style={{ background: machines[t.machine].color }} />
                        {t.title}
                    </button>
                ))}
            </div>
            <div ref={ref} className="p3-scroll min-h-0 flex-1 overflow-y-auto rounded-[20px] px-3.5 py-3 text-[12px] leading-[1.6]" style={{ background: "#000", border: `1px solid ${C.line}`, ...MONO }}>
                {lines.map((l, i) => (
                    <div key={i} className="whitespace-pre-wrap break-all" style={{ color: l.tone ? toneColor[l.tone] : C.body }}>
                        {l.text || " "}
                        {i === lines.length - 1 && typed.length === 0 && <span className="inline-block h-[14px] w-[7px] translate-y-[2px] bg-white/80" style={{ animation: "p3-blink 1s infinite" }} />}
                    </div>
                ))}
                {typed.map((t, i) => (
                    <div key={i} className="whitespace-pre-wrap break-all">
                        <div style={{ color: C.body }}>{t}</div>
                        <div style={{ color: C.mute }}>zsh: ran on Home Mac</div>
                        <div style={{ color: C.mute }}>
                            ~ ${" "}
                            {i === typed.length - 1 && <span className="inline-block h-[14px] w-[7px] translate-y-[2px] bg-white/80" style={{ animation: "p3-blink 1s infinite" }} />}
                        </div>
                    </div>
                ))}
            </div>
            <div className="mt-2 flex items-center gap-2 rounded-[16px] px-3" style={{ background: C.raised, border: `1px solid ${C.line}` }}>
                <span style={{ color: C.mute, ...MONO }}>$</span>
                <input value={input} onChange={(e) => setInput(e.target.value)} onKeyDown={(e) => e.key === "Enter" && run()} placeholder="Type a command" data-shot="terminal-input" className="h-[42px] flex-1 bg-transparent text-[14px] outline-none placeholder:text-[#6e6e79]" style={MONO} />
                <button onClick={run} aria-label="Run" className="flex h-[30px] w-[30px] items-center justify-center rounded-full" style={{ background: input ? "#fff" : "rgba(255,255,255,.1)", color: input ? "#000" : C.mute }}>
                    <ArrowUp size={16} strokeWidth={2.5} />
                </button>
            </div>
            <div className="mt-2 flex gap-1.5">
                {terminalKeys.map((k) => (
                    <button
                        key={k}
                        onPointerDown={() => setPressed(k)}
                        onPointerUp={() => setPressed(null)}
                        onPointerLeave={() => setPressed(null)}
                        className="h-[38px] flex-1 rounded-[10px] text-[13px] font-medium transition-colors"
                        style={{ background: pressed === k ? C.high : C.raised, color: C.body, ...MONO }}
                    >
                        {k}
                    </button>
                ))}
            </div>
        </div>
    );
}

function Segments({ view, setView, changes }: { view: View; setView: (v: View) => void; changes: number }) {
    const items: { id: View; label: string }[] = [
        { id: "chat", label: "Chat" },
        { id: "changes", label: "Changes" },
        { id: "terminal", label: "Terminal" },
    ];
    return (
        <div className="shrink-0 px-3 pb-1 pt-1">
            <div className="flex rounded-full p-1" style={{ background: "rgba(255,255,255,.06)", border: `1px solid ${C.line}` }}>
                {items.map((item) => (
                    <button key={item.id} onClick={() => setView(item.id)} data-shot={`view-${item.id}`} className="relative h-[36px] flex-1 text-[14px] font-semibold" style={{ color: view === item.id ? "#000" : C.soft }}>
                        {view === item.id && <motion.span layoutId="p3-seg" className="absolute inset-0 rounded-full bg-white" transition={spring} />}
                        <span className="relative">
                            {item.label}
                            {item.id === "changes" && changes > 0 && <span className="ml-1 text-[12px] font-medium opacity-60">{count(changes)}</span>}
                        </span>
                    </button>
                ))}
            </div>
        </div>
    );
}

// Sheets -------------------------------------------------------------------------------------------------------------

function SheetPanel({ open, onClose, label, children }: { open: boolean; onClose: () => void; label: string; children: React.ReactNode }) {
    return (
        <AnimatePresence>
            {open && (
                <div className="absolute inset-0 z-[80]">
                    <motion.div className="absolute inset-0 bg-black/55" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose} />
                    <motion.div
                        className="absolute inset-x-0 bottom-0 rounded-t-[34px]"
                        style={{ background: "#16171f", border: `1px solid ${C.lineStrong}`, borderBottom: "none", paddingBottom: SAFE_BOTTOM }}
                        initial={{ y: "100%" }}
                        animate={{ y: 0 }}
                        exit={{ y: "100%" }}
                        transition={{ type: "spring", stiffness: 380, damping: 40 }}
                        drag="y"
                        dragConstraints={{ top: 0, bottom: 0 }}
                        dragElastic={{ top: 0, bottom: 0.9 }}
                        onDragEnd={(_, info) => (info.offset.y > 110 || info.velocity.y > 500) && onClose()}
                        data-shot="sheet"
                    >
                        <div className="flex justify-center pt-2">
                            <span className="h-[5px] w-[38px] rounded-full bg-white/20" />
                        </div>
                        <div className="flex items-center justify-between px-5 pb-3 pt-2">
                            <span className="text-[18px] font-semibold">{label}</span>
                            <button onClick={onClose} aria-label="Close" className="flex h-[32px] w-[32px] items-center justify-center rounded-full" style={{ background: "rgba(255,255,255,.08)", color: C.soft }}>
                                <X size={17} />
                            </button>
                        </div>
                        {children}
                    </motion.div>
                </div>
            )}
        </AnimatePresence>
    );
}

function NewWorkspace({ onDone, onCancel }: { onDone: (id: string) => void; onCancel: () => void }) {
    const phone = usePhone();
    const [name, setName] = useState("");
    const [project, setProject] = useState(projects[0].id);
    const [machine, setMachine] = useState<MachineId>("home");
    const [prompt, setPrompt] = useState("");
    const ready = name.trim().length > 0;
    return (
        <div className="flex flex-col gap-4 px-4 pb-2">
            <input
                autoFocus
                value={name}
                onChange={(e) => setName(e.target.value)}
                placeholder="Name it, like “Dark mode”"
                data-shot="new-name"
                className="h-[52px] rounded-[16px] px-4 text-[17px] font-medium outline-none placeholder:text-[#6e6e79]"
                style={{ background: C.raised, border: `1px solid ${C.line}` }}
            />
            <div>
                <div className="mb-2 px-1 text-[13px] font-semibold" style={{ color: C.mute }}>
                    Project
                </div>
                <div className="p3-scroll -mx-4 flex gap-2 overflow-x-auto px-4">
                    {projects.map((p) => (
                        <button
                            key={p.id}
                            onClick={() => setProject(p.id)}
                            data-shot={`project-${p.id}`}
                            className="flex shrink-0 items-center gap-2 rounded-full py-1.5 pl-1.5 pr-3.5 text-[14px] font-medium transition-colors"
                            style={{ background: project === p.id ? `${p.color}2e` : C.raised, border: `1px solid ${project === p.id ? `${p.color}aa` : C.line}` }}
                        >
                            <ProjectBadge id={p.id} size={26} />
                            {p.name}
                        </button>
                    ))}
                </div>
            </div>
            <div>
                <div className="mb-2 px-1 text-[13px] font-semibold" style={{ color: C.mute }}>
                    Runs on
                </div>
                <div className="grid grid-cols-2 gap-2">
                    {(["home", "work"] as MachineId[]).map((id) => (
                        <button
                            key={id}
                            onClick={() => setMachine(id)}
                            className="flex h-[52px] items-center gap-2.5 rounded-[16px] px-3.5 text-left"
                            style={{ background: C.raised, border: `1.5px solid ${machine === id ? "#fff" : C.line}` }}
                        >
                            <span className="h-[9px] w-[9px] rounded-full" style={{ background: machines[id].color }} />
                            <span className="flex-1">
                                <span className="block text-[15px] font-semibold">{machines[id].name}</span>
                                <span className="block text-[11.5px]" style={{ color: C.mute }}>
                                    {machines[id].agents} agents running
                                </span>
                            </span>
                            {machine === id && <Check size={17} strokeWidth={2.6} />}
                        </button>
                    ))}
                </div>
            </div>
            <textarea
                value={prompt}
                onChange={(e) => setPrompt(e.target.value)}
                rows={3}
                placeholder="What should the agent do first? (optional)"
                data-shot="new-prompt"
                className="resize-none rounded-[16px] px-4 py-3 text-[15.5px] leading-[1.4] outline-none placeholder:text-[#6e6e79]"
                style={{ background: C.raised, border: `1px solid ${C.line}` }}
            />
            <div className="grid grid-cols-[1fr_2fr] gap-2.5">
                <button onClick={onCancel} className="h-[52px] rounded-full text-[16px] font-semibold" style={{ background: "rgba(255,255,255,.08)" }}>
                    Cancel
                </button>
                <motion.button
                    whileTap={{ scale: ready ? 0.96 : 1 }}
                    disabled={!ready}
                    data-shot="create"
                    onClick={() => onDone(phone.newWorkspace({ name: name.trim(), project, machine, prompt: prompt.trim() }).id)}
                    className="h-[52px] rounded-full text-[16px] font-semibold transition-colors"
                    style={{ background: ready ? "#fff" : "rgba(255,255,255,.1)", color: ready ? "#000" : C.mute }}
                >
                    {prompt.trim() ? "Create and start" : "Create"}
                </motion.button>
            </div>
        </div>
    );
}

function ArchivedList({ onClose }: { onClose: () => void }) {
    const phone = usePhone();
    if (!phone.archived.length) {
        return (
            <div className="px-6 pb-6 pt-4 text-center">
                <div className="text-[16px] font-semibold">Nothing archived</div>
                <div className="mt-1 text-[14px]" style={{ color: C.soft }}>
                    Flick a card up on the home to archive it.
                </div>
                <button onClick={onClose} className="mt-5 h-[48px] w-full rounded-full bg-white text-[16px] font-semibold text-black">
                    Done
                </button>
            </div>
        );
    }
    return (
        <div className="px-4 pb-2">
            <div className="max-h-[440px] overflow-y-auto overflow-x-hidden rounded-[18px] p3-scroll" style={{ background: C.raised }}>
                <AnimatePresence initial={false}>
                    {phone.archived.map((ws, i) => (
                        <motion.div key={ws.id} layout exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.22 }} style={{ borderTop: i ? `0.5px solid ${C.line}` : undefined }}>
                            <SwipeRow leading={[{ id: "restore", label: "Restore", icon: <ArchiveRestore size={18} />, color: "#3b82f6", onAction: () => phone.unarchive(ws.id) }]}>
                                <div className="flex items-center gap-3 px-3.5 py-3" style={{ background: C.raised }}>
                                    <ProjectBadge id={ws.project} size={32} />
                                    <div className="min-w-0 flex-1">
                                        <div className="truncate text-[15.5px] font-medium">{ws.name}</div>
                                        <div className="truncate text-[12.5px]" style={{ color: C.mute }}>
                                            {ws.detail} · {ws.age}
                                        </div>
                                    </div>
                                    <button onClick={() => phone.unarchive(ws.id)} data-shot={`restore-${ws.id}`} className="h-[32px] shrink-0 rounded-full px-3 text-[13px] font-semibold" style={{ background: "rgba(255,255,255,.08)" }}>
                                        Restore
                                    </button>
                                </div>
                            </SwipeRow>
                        </motion.div>
                    ))}
                </AnimatePresence>
            </div>
            <p className="mt-3 text-center text-[12px]" style={{ color: C.mute }}>
                Swipe right on a row to restore it.
            </p>
        </div>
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
                    initial={{ y: 80, opacity: 0 }}
                    animate={{ y: 0, opacity: 1 }}
                    exit={{ y: 80, opacity: 0 }}
                    transition={spring}
                    className="absolute inset-x-4 z-[90] flex h-[52px] items-center gap-3 rounded-full pl-4 pr-1.5 shadow-[0_16px_40px_-10px_rgba(0,0,0,.8)]"
                    style={{ bottom: SAFE_BOTTOM + (lifted ? 156 : 80), background: "rgba(44,45,58,.96)", backdropFilter: "blur(20px)", border: `1px solid ${C.lineStrong}` }}
                    data-shot="toast"
                >
                    <Archive size={17} style={{ color: C.soft }} />
                    <span className="min-w-0 flex-1 truncate text-[14.5px]">
                        Archived <span className="font-semibold">{w.name}</span>
                    </span>
                    <button onClick={phone.undoArchive} data-shot="undo" className="h-[40px] rounded-full bg-white px-4 text-[14.5px] font-semibold text-black">
                        Undo
                    </button>
                </motion.div>
            )}
        </AnimatePresence>
    );
}
