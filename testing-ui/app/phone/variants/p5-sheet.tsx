"use client";

// P5, Pit wall: race control behind a bottom sheet. The scene is a timing tower of every workspace, the fuel
// (usage), the garages (the Macs), today and the race control messages. Over it, one sheet with three heights,
// as in Apple Maps: peek answers what needs you, half lists the workspaces, full adds the archive. A workspace
// opens as a card over the scene, which steps back, as an iOS sheet does.

import { AnimatePresence, animate, motion, useDragControls, useMotionValue, useTransform, type PanInfo } from "framer-motion";
import {
    Archive,
    ArchiveRestore,
    ArrowUp,
    Bot,
    Check,
    ChevronDown,
    ChevronRight,
    Ellipsis,
    Eye,
    FilePlus,
    FileText,
    GitBranch,
    Globe,
    MessageSquareText,
    Pencil,
    Pin,
    PinOff,
    Plus,
    Search,
    Square,
    SquareTerminal,
    Undo2,
    X,
} from "lucide-react";
import { useEffect, useMemo, useRef, useState } from "react";
import {
    account,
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
    type AgentState,
    type Approval,
    type Block,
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
    id: "p5",
    name: "Pit wall",
    inspiredBy: "Apple Maps sheets · Uber live trip · F1 timing tower",
    idea: "The app opens on race control: a timing tower of every agent, your usage as fuel, your Macs as garages and the day's numbers. One sheet sits over it, as in Maps: pulled low it answers what needs you right there, pulled up it lists and archives the workspaces. A workspace opens as a card over the scene, with its chats as chips instead of cut-off tabs.",
    tryThis: [
        "Allow or Deny the command from the sheet, without opening the chat",
        "Drag the sheet's handle up to half, then to full: the archive is at the bottom",
        "Swipe a workspace left to archive it (Undo at the top), right to pin it",
        "Tap a line of the timing tower: the workspace opens as a card; drag it down to close",
        "In the card: “Opus 5.5 · Extra high” changes model and effort; tap a tool line to see its laps",
        "The terminal button flips the card to the terminal",
    ],
    tone: "light",
    background: "#070708",
};

// Look ------------------------------------------------------------------------------------------------------------

const C = {
    bg: "#070708",
    text: "#f4f4f5",
    body: "#d6d6da",
    soft: "#a0a0a6",
    mute: "#6c6c73",
    faint: "#3f3f45",
    line: "rgba(255,255,255,0.08)",
    panel: "rgba(255,255,255,0.035)",
    add: "#74d39a",
    del: "#f0766b",
    live: "#ff2d2d",
    card: "#111113",
};
const mono = { fontFamily: "var(--font-sf-mono)" } as const;
const label = "text-[10.5px] font-semibold uppercase tracking-[0.14em]";
const spring = { type: "spring" as const, stiffness: 420, damping: 40 };
const carbon = {
    backgroundColor: C.bg,
    backgroundImage:
        "linear-gradient(rgba(255,255,255,0.028) 1px, transparent 1px), linear-gradient(90deg, rgba(255,255,255,0.028) 1px, transparent 1px), repeating-linear-gradient(45deg, rgba(255,255,255,0.012) 0 2px, transparent 2px 5px)",
    backgroundSize: "24px 24px, 24px 24px, auto",
};

/** The flag of a state in the tower: BOX is “come to the pit”, the owner is needed. */
const flag: Record<AgentState, string> = { "needs-you": "BOX", failed: "STOP", working: "RUN", unread: "NEW", idle: "—" };
const code = (name: string) => name.replace(/[^A-Za-z0-9]/g, "").slice(0, 3).toUpperCase();

// The sheet: its top at each height. The sheet is drawn at full height and moved down.
const TOP_FULL = 70;
const SHEET_H = SCREEN.height - TOP_FULL;
type Detent = "peek" | "half" | "full";
const detentY: Record<Detent, number> = { full: 0, half: 404 - TOP_FULL, peek: SCREEN.height - 292 - TOP_FULL };
const HEAD_H = 66;

type Pending = { workspace: Workspace; chat: Chat; approval?: Approval };

// The design --------------------------------------------------------------------------------------------------------

export default function Design() {
    const phone = usePhone();
    const [openId, setOpenId] = useState<string | null>(null);
    const [making, setMaking] = useState(false);
    const open = openId ? phone.workspace(openId) : undefined;

    return (
        <div className="absolute inset-0 overflow-hidden text-[15px]" style={{ background: "#000", color: C.text }}>
            {/* The scene and its sheet step back when a card is over them. */}
            <motion.div
                className="absolute inset-0 overflow-hidden"
                style={{ transformOrigin: "50% 0%" }}
                animate={open || making ? { scale: 0.92, y: 48, borderRadius: 40, filter: "brightness(0.7)" } : { scale: 1, y: 0, borderRadius: 0, filter: "brightness(1)" }}
                transition={spring}
            >
                <Scene onOpen={setOpenId} />
                <Sheet onOpen={setOpenId} onMake={() => setMaking(true)} />
            </motion.div>

            <AnimatePresence>{open && <WorkspaceCard key={open.id} workspace={open} onClose={() => setOpenId(null)} />}</AnimatePresence>
            <AnimatePresence>
                {making && (
                    <NewWorkspace
                        onClose={() => setMaking(false)}
                        onMade={(id) => {
                            setMaking(false);
                            setTimeout(() => setOpenId(id), 260);
                        }}
                    />
                )}
            </AnimatePresence>
            <UndoToast />
        </div>
    );
}

// The scene: race control ----------------------------------------------------------------------------------------

function Scene({ onOpen }: { onOpen: (id: string) => void }) {
    const { active, needsYou } = usePhone();
    const working = active.filter((w) => w.state === "working").length;
    return (
        <div className="absolute inset-0 overflow-y-auto" style={{ ...carbon, paddingTop: SAFE_TOP + 6, paddingBottom: 320 }} data-shot="scene">
            <div className="flex flex-col gap-5 px-4">
                <header className="flex items-end justify-between pt-1">
                    <div>
                        <div className={`${label} flex items-center gap-2`} style={{ color: C.soft }}>
                            <motion.span className="h-[7px] w-[7px] rounded-full" style={{ background: C.live }} animate={{ opacity: [1, 0.3, 1] }} transition={{ duration: 1.6, repeat: Infinity }} />
                            Race control · Live
                        </div>
                        <h1 className="mt-1 text-[30px] font-bold tracking-[-0.03em]">Pitwall</h1>
                    </div>
                    <div className="pb-1.5 text-right text-[12px] leading-[1.35]" style={{ color: C.soft }}>
                        <div className="tabular-nums">
                            <span style={{ color: C.text }}>{working}</span> running · <span style={{ color: stateColor["needs-you"] }}>{needsYou.length}</span> in the box
                        </div>
                        <div style={{ color: C.mute }}>{account.name} · {account.plan}</div>
                    </div>
                </header>

                <Panel>
                    <div className="flex flex-col gap-3 p-3.5">
                        <FuelGauge title="5-hour" used={account.fiveHour} note={`resets ${account.fiveHourReset}`} />
                        <FuelGauge title="Week" used={account.week} note={`resets ${account.weekReset}`} />
                    </div>
                </Panel>

                <Panel title="Timing" right={<span className="tabular-nums">{active.length} on track</span>}>
                    <div className={`${label} grid grid-cols-[26px_1fr_44px_40px] items-center gap-2 px-3.5 pb-1.5 pt-0.5`} style={{ color: C.faint }}>
                        <span>Pos</span>
                        <span className="pl-[11px]">Workspace</span>
                        <span className="text-center">Flag</span>
                        <span className="text-right">Gap</span>
                    </div>
                    <div className="flex flex-col pb-1.5">
                        {active.map((w, i) => (
                            <TowerLine key={w.id} workspace={w} position={i + 1} onOpen={() => onOpen(w.id)} />
                        ))}
                    </div>
                </Panel>

                <div className="grid grid-cols-2 gap-3">
                    {(Object.keys(machines) as MachineId[]).map((id) => (
                        <Garage key={id} id={id} />
                    ))}
                </div>

                <Panel title="Today" right={<span className="tabular-nums" style={{ color: C.add }}>{today.costChange}% vs yesterday</span>}>
                    <div className="grid grid-cols-2 gap-px px-3.5 pb-3.5">
                        <Stat value={`$${today.cost.toFixed(2)}`} label="Spent" />
                        <Stat value={today.tokens} label="Tokens" />
                        <Stat value={<><span style={{ color: C.add }}>+{count(today.linesAdded)}</span> <span style={{ color: C.del }}>−{count(today.linesRemoved)}</span></>} label="Lines" />
                        <Stat value={`${Math.floor(today.agentMinutes / 60)}h ${today.agentMinutes % 60}m`} label={`Agent time · ${today.merged} merged`} />
                    </div>
                    <Activity />
                </Panel>

                <Panel title="Race control messages">
                    <div className="flex flex-col pb-2">
                        {feed.map((event) => {
                            const tone = event.kind === "needs" ? stateColor["needs-you"] : event.kind === "failed" ? stateColor.failed : event.kind === "merged" ? "#a78bfa" : event.kind === "started" ? stateColor.working : C.add;
                            return (
                                <button key={event.id} onClick={() => onOpen(event.workspace)} className="flex items-center gap-3 px-3.5 py-2 text-left active:bg-white/5">
                                    <span className="w-[34px] text-[11px] tabular-nums" style={{ ...mono, color: C.mute }}>
                                        {event.at}
                                    </span>
                                    <span className="h-[18px] w-[3px] rounded-full" style={{ background: tone }} />
                                    <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: C.body }}>
                                        {event.title}
                                    </span>
                                </button>
                            );
                        })}
                    </div>
                </Panel>
            </div>
        </div>
    );
}

function Panel({ title, right, children }: { title?: string; right?: React.ReactNode; children: React.ReactNode }) {
    return (
        <section className="overflow-hidden rounded-[18px] border" style={{ background: "rgba(16,16,18,0.86)", borderColor: C.line }}>
            {title && (
                <div className="flex items-center justify-between px-3.5 pb-2 pt-3">
                    <span className={label} style={{ color: C.soft }}>
                        {title}
                    </span>
                    <span className="text-[11.5px]" style={{ color: C.mute }}>
                        {right}
                    </span>
                </div>
            )}
            {children}
        </section>
    );
}

/** Usage as fuel: twenty cells, the ones left lit. */
function FuelGauge({ title, used, note }: { title: string; used: number; note: string }) {
    const left = 100 - used;
    const lit = Math.round(left / 5);
    const color = left > 40 ? C.add : left > 15 ? stateColor.working : C.del;
    return (
        <div className="flex flex-col gap-1.5">
            <div className="flex items-baseline justify-between">
                <span className={label} style={{ color: C.soft }}>
                    Fuel · {title}
                </span>
                <span className="text-[12px] tabular-nums" style={{ color: C.mute }}>
                    <span className="text-[15px] font-semibold" style={{ color: C.text }}>
                        {left}%
                    </span>{" "}
                    left · {note}
                </span>
            </div>
            <div className="flex gap-[3px]">
                {Array.from({ length: 20 }, (_, i) => (
                    <span key={i} className="h-[9px] flex-1 rounded-[2px]" style={{ background: i < lit ? color : "rgba(255,255,255,0.07)", opacity: i < lit ? 0.55 + (i / 20) * 0.45 : 1 }} />
                ))}
            </div>
        </div>
    );
}

function TowerLine({ workspace: w, position, onOpen }: { workspace: Workspace; position: number; onOpen: () => void }) {
    const color = stateColor[w.state];
    const project = projectById[w.project];
    return (
        <button onClick={onOpen} className="grid min-h-[46px] grid-cols-[26px_1fr_44px_40px] items-center gap-2 px-3.5 text-left active:bg-white/5" data-shot={`tower-${w.id}`}>
            <span className="flex h-[22px] w-[24px] items-center justify-center rounded-[5px] text-[12px] font-bold tabular-nums" style={{ background: position <= 3 ? "#f4f4f5" : "rgba(255,255,255,0.08)", color: position <= 3 ? "#000" : C.soft }}>
                {position}
            </span>
            <span className="flex min-w-0 items-center gap-2">
                <span className="h-[26px] w-[3px] shrink-0 rounded-full" style={{ background: project?.color }} />
                <span className="flex min-w-0 flex-col">
                    <span className="flex min-w-0 items-baseline gap-2">
                        <span className="text-[13.5px] font-bold tracking-[0.04em]">{code(w.name)}</span>
                        <span className="truncate text-[12.5px]" style={{ color: C.soft }}>
                            {w.name}
                        </span>
                        {w.pinned && <Pin size={10} className="shrink-0" style={{ color: C.mute }} />}
                    </span>
                    <span className="text-[10.5px] tabular-nums" style={{ ...mono, color: C.mute }}>
                        <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span> · {machines[w.machine].short}
                    </span>
                </span>
            </span>
            <motion.span
                className="flex h-[20px] items-center justify-center rounded-[5px] text-[10px] font-bold tracking-[0.08em]"
                style={{ background: w.state === "idle" ? "transparent" : `${color}24`, color: w.state === "idle" ? C.faint : color, border: w.state === "idle" ? `1px solid ${C.line}` : "none" }}
                animate={w.state === "working" ? { opacity: [1, 0.45, 1] } : { opacity: 1 }}
                transition={w.state === "working" ? { duration: 1.4, repeat: Infinity } : undefined}
            >
                {flag[w.state]}
            </motion.span>
            <span className="text-right text-[12px] tabular-nums" style={{ ...mono, color: w.age === "now" ? C.text : C.soft }}>
                {w.age === "now" ? "NOW" : `+${w.age}`}
            </span>
        </button>
    );
}

function Garage({ id }: { id: MachineId }) {
    const m = machines[id];
    const { active } = usePhone();
    const running = active.filter((w) => w.machine === id && w.state === "working").length;
    return (
        <Panel>
            <div className="flex flex-col gap-2.5 p-3.5">
                <div className="flex items-center justify-between">
                    <span className={label} style={{ color: C.soft }}>
                        Garage
                    </span>
                    <span className="flex items-center gap-1.5 text-[11px]" style={{ color: m.online ? C.add : C.mute }}>
                        <span className="h-[6px] w-[6px] rounded-full" style={{ background: m.online ? C.add : C.mute }} />
                        {m.online ? "Online" : "Away"}
                    </span>
                </div>
                <div className="flex items-center gap-2">
                    <span className="h-[9px] w-[9px] rounded-full" style={{ background: m.color }} />
                    <span className="text-[16px] font-semibold">{m.name}</span>
                </div>
                <Meter label="CPU" value={m.cpu} />
                <Meter label="MEM" value={m.memory} />
                <div className="text-[12px] tabular-nums" style={{ color: C.mute }}>
                    <span style={{ color: C.text }}>{m.agents}</span> agents · {running} running
                </div>
            </div>
        </Panel>
    );
}

function Meter({ label: name, value }: { label: string; value: number }) {
    return (
        <div className="flex items-center gap-2 text-[10.5px] tabular-nums" style={{ ...mono, color: C.mute }}>
            <span className="w-[26px]">{name}</span>
            <span className="h-[4px] flex-1 overflow-hidden rounded-full bg-white/[0.07]">
                <span className="block h-full rounded-full" style={{ width: `${value}%`, background: value > 80 ? C.del : C.soft }} />
            </span>
            <span className="w-[26px] text-right" style={{ color: C.soft }}>
                {value}%
            </span>
        </div>
    );
}

function Stat({ value, label: name }: { value: React.ReactNode; label: string }) {
    return (
        <div className="flex flex-col gap-0.5 py-2">
            <span className="text-[20px] font-semibold tracking-[-0.02em] tabular-nums">{value}</span>
            <span className="text-[11.5px]" style={{ color: C.mute }}>
                {name}
            </span>
        </div>
    );
}

function Activity() {
    const max = Math.max(...activity);
    return (
        <div className="border-t px-3.5 pb-3 pt-3" style={{ borderColor: C.line }}>
            <div className="mb-2 flex justify-between">
                <span className={label} style={{ color: C.soft }}>
                    Agent calls · 24h
                </span>
                <span className="text-[11px] tabular-nums" style={{ color: C.mute }}>
                    peak {max}/h
                </span>
            </div>
            <div className="flex h-[46px] items-end gap-[3px]">
                {activity.map((v, i) => (
                    <span key={i} className="flex-1 rounded-[2px]" style={{ height: `${Math.max(6, (v / max) * 100)}%`, background: i === activity.length - 1 ? C.live : `rgba(255,255,255,${0.14 + (v / max) * 0.5})` }} />
                ))}
            </div>
            <div className="mt-1 flex justify-between text-[10px] tabular-nums" style={{ ...mono, color: C.faint }}>
                <span>19:00</span>
                <span>01:00</span>
                <span>07:00</span>
                <span>13:00</span>
                <span>now</span>
            </div>
        </div>
    );
}

// The sheet ----------------------------------------------------------------------------------------------------------

function Sheet({ onOpen, onMake }: { onOpen: (id: string) => void; onMake: () => void }) {
    const phone = usePhone();
    const y = useMotionValue(detentY.peek);
    const controls = useDragControls();
    const [detent, setDetent] = useState<Detent>("peek");
    const [query, setQuery] = useState("");
    const bodyHeight = useTransform(y, (v) => SHEET_H - v - HEAD_H);

    const go = (to: Detent) => {
        setDetent(to);
        animate(y, detentY[to], spring);
    };
    const onDragEnd = (_: unknown, info: PanInfo) => {
        const aim = y.get() + info.velocity.y * 0.18;
        const nearest = (Object.keys(detentY) as Detent[]).reduce((a, b) => (Math.abs(detentY[a] - aim) < Math.abs(detentY[b] - aim) ? a : b));
        go(nearest);
    };

    const pending: Pending[] = phone.needsYou.map((w) => {
        const chat = w.chats.find((c) => c.state === w.state) ?? w.chats[0];
        const block = phone.blocks(chat.id).find((b): b is Extract<Block, { kind: "approval" }> => b.kind === "approval" && b.approval.status === "waiting");
        return { workspace: w, chat, approval: block?.approval };
    });
    const q = query.trim().toLowerCase();
    const shown = phone.active.filter((w) => !q || w.name.toLowerCase().includes(q) || w.branch.includes(q));
    const archived = phone.archived.filter((w) => !q || w.name.toLowerCase().includes(q));

    return (
        <motion.div
            className="absolute inset-x-0 z-20 flex flex-col overflow-hidden rounded-t-[30px] border-t"
            style={{ top: TOP_FULL, height: SHEET_H, y, background: "rgba(28,28,32,0.84)", backdropFilter: "blur(30px) saturate(1.6)", WebkitBackdropFilter: "blur(30px) saturate(1.6)", borderColor: "rgba(255,255,255,0.1)", boxShadow: "0 -20px 60px rgba(0,0,0,0.55)" }}
            drag="y"
            dragControls={controls}
            dragListener={false}
            dragConstraints={{ top: 0, bottom: detentY.peek }}
            dragElastic={0.12}
            dragMomentum={false}
            onDragEnd={onDragEnd}
        >
            <div className="shrink-0 cursor-grab touch-none px-4 pt-2" style={{ height: HEAD_H }} onPointerDown={(e) => controls.start(e)} data-shot="sheet-handle">
                <button className="mx-auto mb-2 block h-[5px] w-[38px] rounded-full bg-white/25" aria-label="Sheet size" onClick={() => go(detent === "peek" ? "half" : detent === "half" ? "full" : "peek")} data-shot="grabber" />
                <div className="flex items-center gap-2">
                    <label className="flex h-[40px] flex-1 items-center gap-2 rounded-[12px] bg-white/[0.08] px-3" onPointerDown={(e) => e.stopPropagation()}>
                        <Search size={16} style={{ color: C.mute }} />
                        <input
                            value={query}
                            onChange={(e) => setQuery(e.target.value)}
                            onFocus={() => go("full")}
                            placeholder="Search workspaces"
                            className="min-w-0 flex-1 bg-transparent text-[16px] outline-none placeholder:text-[#6c6c73]"
                            data-shot="search"
                        />
                        {query && (
                            <button onClick={() => setQuery("")} aria-label="Clear">
                                <X size={15} style={{ color: C.mute }} />
                            </button>
                        )}
                    </label>
                    <button onPointerDown={(e) => e.stopPropagation()} onClick={onMake} className="flex h-[40px] w-[40px] items-center justify-center rounded-full bg-white text-black active:scale-95" aria-label="New workspace" data-shot="new-workspace">
                        <Plus size={20} strokeWidth={2.4} />
                    </button>
                </div>
            </div>

            <motion.div className="overflow-y-auto overscroll-contain" style={{ height: bodyHeight, paddingBottom: SAFE_BOTTOM }} data-shot="sheet-body">
                {pending.length > 0 && !q && (
                    <div className="pb-2 pt-1">
                        <div className="flex items-baseline justify-between px-4 pb-2">
                            <span className={label} style={{ color: stateColor["needs-you"] }}>
                                Box box · {pending.length} {pending.length === 1 ? "needs" : "need"} you
                            </span>
                            {pending.length > 1 && <span className="text-[11.5px]" style={{ color: C.mute }}>swipe →</span>}
                        </div>
                        <div className="flex snap-x snap-mandatory scroll-px-4 gap-2.5 overflow-x-auto px-4 [scrollbar-width:none]">
                            {pending.map((p) => (
                                <BoxCard key={p.workspace.id} pending={p} onOpen={() => onOpen(p.workspace.id)} single={pending.length === 1} />
                            ))}
                        </div>
                    </div>
                )}

                {groups.map((g) => {
                    const rows = shown.filter((w) => w.group === g.id);
                    if (!rows.length) return null;
                    return (
                        <div key={g.id} className="pt-3">
                            <div className="flex justify-between px-4 pb-1.5">
                                <span className={label} style={{ color: C.soft }}>
                                    {g.label}
                                </span>
                                <span className="text-[11.5px] tabular-nums" style={{ color: C.mute }}>
                                    {rows.length}
                                </span>
                            </div>
                            <div className="mx-3 overflow-hidden rounded-[16px] bg-white/[0.045]">
                                {rows.map((w, i) => (
                                    <SwipeRow
                                        key={w.id}
                                        leading={[{ id: "pin", label: w.pinned ? "Unpin" : "Pin", icon: w.pinned ? <PinOff size={18} /> : <Pin size={18} />, color: "#d18a1f", onAction: () => phone.togglePin(w.id) }]}
                                        trailing={[
                                            { id: "archive", label: "Archive", icon: <Archive size={18} />, color: "#5e5ce6", onAction: () => phone.archive(w.id) },
                                            ...(w.state === "unread" ? [{ id: "read", label: "Read", icon: <Eye size={18} />, color: "#3a3a40", onAction: () => phone.markRead(w.id) }] : []),
                                        ]}
                                    >
                                        <WorkspaceRow workspace={w} last={i === rows.length - 1} onOpen={() => onOpen(w.id)} />
                                    </SwipeRow>
                                ))}
                            </div>
                        </div>
                    );
                })}
                {shown.length === 0 && archived.length === 0 && (
                    <div className="px-6 py-10 text-center text-[14px]" style={{ color: C.mute }}>
                        No workspace matches “{query}”.
                    </div>
                )}

                {archived.length > 0 && (
                    <div className="pb-6 pt-5">
                        <div className="flex justify-between px-4 pb-1.5">
                            <span className={label} style={{ color: C.mute }}>
                                Archived
                            </span>
                            <span className="text-[11.5px] tabular-nums" style={{ color: C.mute }}>
                                {archived.length}
                            </span>
                        </div>
                        <div className="mx-3 overflow-hidden rounded-[16px] bg-white/[0.03]">
                            {archived.map((w, i) => (
                                <div key={w.id} className={`flex min-h-[54px] items-center gap-3 px-3.5 ${i < archived.length - 1 ? "border-b" : ""}`} style={{ borderColor: C.line }}>
                                    <ProjectMark project={w.project} state="idle" dim />
                                    <div className="min-w-0 flex-1">
                                        <div className="truncate text-[15px]" style={{ color: C.soft }}>
                                            {w.name}
                                        </div>
                                        <div className="truncate text-[12px]" style={{ color: C.mute }}>
                                            {w.pr ? `PR #${w.pr} · ` : ""}
                                            {w.age} ago
                                        </div>
                                    </div>
                                    <button onClick={() => phone.unarchive(w.id)} className="flex h-[32px] items-center gap-1.5 rounded-full bg-white/[0.08] px-3 text-[13px] font-medium active:bg-white/15" data-shot={`restore-${w.id}`}>
                                        <ArchiveRestore size={14} />
                                        Restore
                                    </button>
                                </div>
                            ))}
                        </div>
                        <p className="px-5 pt-3 text-[12px] leading-[1.45]" style={{ color: C.faint }}>
                            Archived workspaces keep their branch and chats. Restore puts one back on track.
                        </p>
                    </div>
                )}
            </motion.div>
        </motion.div>
    );
}

function ProjectMark({ project, state, dim, size = 36 }: { project: string; state: AgentState; dim?: boolean; size?: number }) {
    const p = projectById[project];
    return (
        <span className="relative shrink-0">
            <span className="flex items-center justify-center rounded-[10px] text-[14px] font-bold" style={{ width: size, height: size, background: `${p?.color ?? "#555"}${dim ? "1f" : "2e"}`, color: p?.color, opacity: dim ? 0.7 : 1 }}>
                {p?.letter}
            </span>
            {state !== "idle" && (
                <motion.span
                    className="absolute -right-[3px] -top-[3px] h-[12px] w-[12px] rounded-full border-[2.5px]"
                    style={{ background: stateColor[state], borderColor: "#202024" }}
                    animate={state === "working" ? { scale: [1, 0.75, 1] } : undefined}
                    transition={state === "working" ? { duration: 1.4, repeat: Infinity } : undefined}
                />
            )}
        </span>
    );
}

function WorkspaceRow({ workspace: w, last, onOpen }: { workspace: Workspace; last: boolean; onOpen: () => void }) {
    const urgent = w.state === "needs-you" || w.state === "failed";
    // A swipe ends with a click on the row: only a tap that did not move opens it.
    const down = useRef(0);
    return (
        <button onPointerDown={(e) => (down.current = e.clientX)} onClick={(e) => Math.abs(e.clientX - down.current) < 8 && onOpen()} className="flex w-full items-center gap-3 bg-[#1f1f23] pl-3.5 text-left active:bg-[#26262b]" data-shot={`row-${w.id}`}>
            <ProjectMark project={w.project} state={w.state} />
            <div className={`flex min-h-[62px] min-w-0 flex-1 items-center gap-2 py-2.5 pr-3.5 ${last ? "" : "border-b"}`} style={{ borderColor: C.line }}>
                <div className="min-w-0 flex-1">
                    <div className="flex items-center gap-1.5">
                        <span className={`truncate text-[15.5px] ${w.state === "unread" || urgent ? "font-semibold" : "font-medium"}`}>{w.name}</span>
                        {w.pinned && <Pin size={11} className="shrink-0" style={{ color: C.mute }} />}
                    </div>
                    <div className="truncate text-[13px]" style={{ color: urgent ? stateColor[w.state] : C.mute }}>
                        {w.state === "working" ? <Shimmer text={w.detail} /> : w.detail}
                    </div>
                </div>
                <div className="flex shrink-0 flex-col items-end gap-0.5">
                    <span className="text-[12px] tabular-nums" style={{ color: C.mute }}>
                        {w.age}
                    </span>
                    <span className="text-[11px] tabular-nums" style={mono}>
                        {w.added + w.removed > 0 ? (
                            <>
                                <span style={{ color: C.add }}>+{count(w.added)}</span> <span style={{ color: C.del }}>−{count(w.removed)}</span>
                            </>
                        ) : (
                            <span style={{ color: C.faint }}>—</span>
                        )}
                    </span>
                </div>
            </div>
        </button>
    );
}

/** One thing in the box: the command to allow, or the stop to fix, answered right here. */
function BoxCard({ pending, onOpen, single }: { pending: Pending; onOpen: () => void; single: boolean }) {
    const phone = usePhone();
    const { workspace: w, chat, approval } = pending;
    const color = stateColor[w.state];
    return (
        <div className={`flex shrink-0 snap-start flex-col gap-2.5 rounded-[18px] border p-3.5 ${single ? "w-full" : "w-[330px]"}`} style={{ background: `linear-gradient(180deg, ${color}14, rgba(255,255,255,0.03))`, borderColor: `${color}55` }}>
            <button onClick={onOpen} className="flex items-center gap-2.5 text-left" data-shot={`box-open-${w.id}`}>
                <ProjectMark project={w.project} state="idle" size={30} />
                <div className="min-w-0 flex-1">
                    <div className="truncate text-[15px] font-semibold">{w.name}</div>
                    <div className="flex items-center gap-1.5 text-[12px]" style={{ color: C.mute }}>
                        <span className="h-[6px] w-[6px] rounded-full" style={{ background: machines[w.machine].color }} />
                        {machines[w.machine].name} · {chat.title}
                    </div>
                </div>
                <ChevronRight size={17} style={{ color: C.mute }} />
            </button>
            {approval ? (
                <>
                    <div className="flex items-center gap-2 rounded-[10px] bg-black/50 px-3 py-2.5 text-[13px]" style={mono}>
                        <span style={{ color: C.mute }}>$</span>
                        <span className="truncate">{approval.command}</span>
                    </div>
                    <div className="flex gap-2">
                        <button onClick={() => phone.answer(chat.id, approval.id, false)} className="h-[42px] flex-1 rounded-full bg-white/[0.09] text-[15px] font-semibold active:bg-white/15" data-shot="box-deny">
                            Deny
                        </button>
                        <button onClick={() => phone.answer(chat.id, approval.id, true)} className="h-[42px] flex-[1.6] rounded-full bg-white text-[15px] font-semibold text-black active:scale-[0.98]" data-shot="box-allow">
                            Allow
                        </button>
                    </div>
                </>
            ) : (
                <>
                    <div className="text-[13.5px] leading-[1.4]" style={{ color }}>
                        {w.detail}
                    </div>
                    <div className="flex gap-2">
                        <button onClick={onOpen} className="h-[42px] flex-1 rounded-full bg-white/[0.09] text-[15px] font-semibold active:bg-white/15">
                            Open
                        </button>
                        <button onClick={() => phone.send(chat.id, "Switch to Claude account a and carry on.")} className="h-[42px] flex-[1.6] rounded-full bg-white text-[15px] font-semibold text-black active:scale-[0.98]">
                            Go on with account a
                        </button>
                    </div>
                </>
            )}
        </div>
    );
}

function UndoToast() {
    const { lastArchived, undoArchive } = usePhone();
    return (
        <AnimatePresence>
            {lastArchived && (
                <motion.div
                    key={lastArchived.id}
                    initial={{ y: -40, opacity: 0, scale: 0.9 }}
                    animate={{ y: 0, opacity: 1, scale: 1 }}
                    exit={{ y: -30, opacity: 0, scale: 0.92 }}
                    transition={spring}
                    className="absolute top-[58px] z-[90] flex h-[44px] items-center gap-3 rounded-full pl-4 pr-1.5 shadow-[0_10px_40px_rgba(0,0,0,0.6)]"
                    style={{ background: "rgba(44,44,50,0.92)", backdropFilter: "blur(20px)", x: "-50%", left: "50%" }}
                >
                    <Archive size={15} style={{ color: C.soft }} />
                    <span className="max-w-[190px] truncate text-[14px]">{lastArchived.name}</span>
                    <button onClick={undoArchive} className="flex h-[32px] items-center gap-1 rounded-full bg-white px-3 text-[13px] font-semibold text-black" data-shot="undo">
                        <Undo2 size={13} />
                        Undo
                    </button>
                </motion.div>
            )}
        </AnimatePresence>
    );
}

// The workspace card ---------------------------------------------------------------------------------------------

const CARD_TOP = 68;

function Card({ children, onClose, zIndex = 40 }: { children: (startDrag: (e: React.PointerEvent) => void) => React.ReactNode; onClose: () => void; zIndex?: number }) {
    const controls = useDragControls();
    return (
        <motion.div
            className="absolute inset-x-0 bottom-0 flex flex-col overflow-hidden rounded-t-[34px]"
            style={{ top: CARD_TOP, zIndex, background: C.card, boxShadow: "0 -10px 50px rgba(0,0,0,0.6)" }}
            initial={{ y: SCREEN.height }}
            animate={{ y: 0 }}
            exit={{ y: SCREEN.height }}
            transition={spring}
            drag="y"
            dragControls={controls}
            dragListener={false}
            dragConstraints={{ top: 0, bottom: 0 }}
            dragElastic={{ top: 0.02, bottom: 0.9 }}
            onDragEnd={(_, info) => {
                if (info.offset.y > 120 || info.velocity.y > 700) onClose();
            }}
        >
            {children((e) => controls.start(e))}
        </motion.div>
    );
}

function WorkspaceCard({ workspace: w, onClose }: { workspace: Workspace; onClose: () => void }) {
    const phone = usePhone();
    const [chatId, setChatId] = useState(() => (w.chats.find((c) => c.state === w.state) ?? w.chats[0]).id);
    const [terminal, setTerminal] = useState(false);
    const [menu, setMenu] = useState(false);
    const [picker, setPicker] = useState<"chats" | "model" | null>(null);
    const chat = w.chats.find((c) => c.id === chatId) ?? w.chats[0];

    useEffect(() => {
        if (w.state === "unread") phone.markRead(w.id);
        // Reading marks it read once, when it opens.
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, []);

    return (
        <Card onClose={onClose}>
            {(startDrag) => (
                <>
                    <div className="relative shrink-0 touch-none border-b px-4 pt-2" style={{ borderColor: C.line }} onPointerDown={startDrag}>
                        <div className="mx-auto mb-2 h-[5px] w-[38px] rounded-full bg-white/20" />
                        <div className="flex items-start gap-2.5">
                            <ProjectMark project={w.project} state="idle" size={38} />
                            <div className="min-w-0 flex-1">
                                <div className="truncate text-[18px] font-semibold tracking-[-0.01em]">{w.name}</div>
                                <div className="flex items-center gap-1.5 text-[12px]" style={{ color: C.mute }}>
                                    <GitBranch size={11} />
                                    <span className="truncate" style={mono}>
                                        {w.branch}
                                    </span>
                                    <span className="shrink-0">·</span>
                                    <span className="h-[6px] w-[6px] shrink-0 rounded-full" style={{ background: machines[w.machine].color }} />
                                    <span className="shrink-0">{machines[w.machine].short}</span>
                                </div>
                            </div>
                            <div className="flex shrink-0 items-center gap-1" onPointerDown={(e) => e.stopPropagation()}>
                                <RoundButton label={terminal ? "Chat" : "Terminal"} onClick={() => setTerminal((t) => !t)} active={terminal} shot="terminal">
                                    {terminal ? <MessageSquareText size={17} /> : <SquareTerminal size={17} />}
                                </RoundButton>
                                <RoundButton label="More" onClick={() => setMenu((m) => !m)} shot="menu">
                                    <Ellipsis size={18} />
                                </RoundButton>
                                <RoundButton label="Close" onClick={onClose} shot="close">
                                    <X size={17} />
                                </RoundButton>
                            </div>
                        </div>
                        {!terminal && (
                            <div onPointerDown={(e) => e.stopPropagation()}>
                                <ChatChips chats={w.chats} selected={chat.id} onSelect={setChatId} onMore={() => setPicker("chats")} onNew={() => setChatId(phone.newChat(w.id).id)} />
                            </div>
                        )}
                        {terminal && <div className="h-3" />}
                        <AnimatePresence>
                            {menu && (
                                <WorkspaceMenu
                                    workspace={w}
                                    onClose={() => setMenu(false)}
                                    onArchive={() => {
                                        setMenu(false);
                                        onClose();
                                        setTimeout(() => phone.archive(w.id), 280);
                                    }}
                                />
                            )}
                        </AnimatePresence>
                    </div>

                    <div className="relative min-h-0 flex-1" style={{ perspective: 1200 }}>
                        <AnimatePresence mode="wait" initial={false}>
                            {terminal ? (
                                <motion.div key="term" className="absolute inset-0" initial={{ rotateY: -80, opacity: 0 }} animate={{ rotateY: 0, opacity: 1 }} exit={{ rotateY: 80, opacity: 0 }} transition={{ duration: 0.24 }}>
                                    <Terminal />
                                </motion.div>
                            ) : (
                                <motion.div key="chat" className="absolute inset-0" initial={{ rotateY: 80, opacity: 0 }} animate={{ rotateY: 0, opacity: 1 }} exit={{ rotateY: -80, opacity: 0 }} transition={{ duration: 0.24 }}>
                                    <ChatView chat={chat} workspace={w} onModel={() => setPicker("model")} />
                                </motion.div>
                            )}
                        </AnimatePresence>
                    </div>

                    <AnimatePresence>
                        {picker === "model" && <ModelSheet chat={chat} onClose={() => setPicker(null)} />}
                        {picker === "chats" && (
                            <ChatsSheet
                                workspace={w}
                                selected={chat.id}
                                onPick={(id) => {
                                    setChatId(id);
                                    setPicker(null);
                                }}
                                onNew={() => {
                                    setChatId(phone.newChat(w.id).id);
                                    setPicker(null);
                                }}
                                onClose={() => setPicker(null)}
                            />
                        )}
                    </AnimatePresence>
                </>
            )}
        </Card>
    );
}

function RoundButton({ children, label: name, onClick, active, shot }: { children: React.ReactNode; label: string; onClick: () => void; active?: boolean; shot?: string }) {
    return (
        <button onClick={onClick} aria-label={name} className="flex h-[34px] w-[34px] items-center justify-center rounded-full active:scale-95" style={{ background: active ? C.text : "rgba(255,255,255,0.08)", color: active ? "#000" : C.soft }} data-shot={shot}>
            {children}
        </button>
    );
}

function WorkspaceMenu({ workspace: w, onClose, onArchive }: { workspace: Workspace; onClose: () => void; onArchive: () => void }) {
    const phone = usePhone();
    const item = "flex h-[44px] w-full items-center justify-between px-4 text-[15px] active:bg-white/10";
    return (
        <>
            <div className="fixed inset-0 z-10" onPointerDown={(e) => e.stopPropagation()} onClick={onClose} />
            <motion.div
                initial={{ opacity: 0, scale: 0.85, y: -8 }}
                animate={{ opacity: 1, scale: 1, y: 0 }}
                exit={{ opacity: 0, scale: 0.9 }}
                transition={{ type: "spring", stiffness: 600, damping: 38 }}
                className="absolute right-3 top-[60px] z-20 w-[230px] origin-top-right overflow-hidden rounded-[14px] shadow-[0_20px_60px_rgba(0,0,0,0.7)]"
                style={{ background: "rgba(44,44,50,0.96)", backdropFilter: "blur(20px)" }}
                onPointerDown={(e) => e.stopPropagation()}
            >
                <button
                    className={item}
                    onClick={() => {
                        phone.togglePin(w.id);
                        onClose();
                    }}
                >
                    {w.pinned ? "Unpin" : "Pin to the top"} {w.pinned ? <PinOff size={16} /> : <Pin size={16} />}
                </button>
                <div className="h-px bg-white/10" />
                <div className={`${item} cursor-default`} style={{ color: C.soft }}>
                    {w.pr ? `Pull request #${w.pr}` : "No pull request yet"}
                    <Globe size={16} />
                </div>
                <div className="h-px bg-white/10" />
                <button className={item} style={{ color: "#a5a3ff" }} onClick={onArchive} data-shot="menu-archive">
                    Archive workspace <Archive size={16} />
                </button>
            </motion.div>
        </>
    );
}

/** The chats as chips: every chip whole, the rest behind “N more”. A guess of each chip's width keeps it simple. */
function ChatChips({ chats, selected, onSelect, onMore, onNew }: { chats: Chat[]; selected: string; onSelect: (id: string) => void; onMore: () => void; onNew: () => void }) {
    const shown = useMemo(() => {
        const width = (c: Chat) => 26 + c.title.length * 6.5 + (c.state === "idle" ? 0 : 13);
        const all = chats.reduce((sum, c) => sum + width(c) + 6, 0);
        const budget = SCREEN.width - 32 - 40 - (all > SCREEN.width - 72 ? 84 : 0);
        const picked: Chat[] = [];
        let used = 0;
        for (const c of chats) {
            if (used + width(c) > budget) break;
            picked.push(c);
            used += width(c) + 6;
        }
        const sel = chats.find((c) => c.id === selected);
        if (sel && !picked.includes(sel)) {
            while (picked.length && used + width(sel) > budget) used -= width(picked.pop() as Chat) + 6;
            picked.push(sel);
        }
        return picked;
    }, [chats, selected]);
    const hidden = chats.filter((c) => !shown.includes(c));
    const hiddenUrgent = hidden.find((c) => c.state !== "idle");

    return (
        <div className="flex items-center gap-1.5 py-2.5" data-shot="chips">
            {shown.map((c) => {
                const on = c.id === selected;
                return (
                    <button key={c.id} onClick={() => onSelect(c.id)} className="flex h-[32px] shrink-0 items-center gap-1.5 rounded-full px-3 text-[13.5px] transition-colors" style={{ background: on ? C.text : "rgba(255,255,255,0.07)", color: on ? "#000" : C.soft, fontWeight: on ? 600 : 500 }} data-shot={`chip-${c.id}`}>
                        {c.state !== "idle" && <StateDot state={c.state} size={7} ring={on} />}
                        {c.title}
                    </button>
                );
            })}
            {hidden.length > 0 && (
                <button onClick={onMore} className="flex h-[32px] shrink-0 items-center gap-1.5 rounded-full border px-3 text-[13px] font-medium" style={{ borderColor: C.line, color: C.soft }} data-shot="chips-more">
                    {hiddenUrgent && <StateDot state={hiddenUrgent.state} size={7} />}
                    {hidden.length} more
                    <ChevronDown size={13} />
                </button>
            )}
            <span className="flex-1" />
            <button onClick={onNew} aria-label="New chat" className="flex h-[32px] w-[32px] shrink-0 items-center justify-center rounded-full bg-white/[0.07] active:bg-white/15" style={{ color: C.soft }} data-shot="new-chat">
                <Plus size={17} />
            </button>
        </div>
    );
}

function StateDot({ state, size = 8, ring }: { state: AgentState; size?: number; ring?: boolean }) {
    return (
        <motion.span
            className="shrink-0 rounded-full"
            style={{ width: size, height: size, background: stateColor[state], boxShadow: ring ? "0 0 0 1.5px rgba(0,0,0,0.15)" : undefined }}
            animate={state === "working" ? { opacity: [1, 0.35, 1] } : undefined}
            transition={state === "working" ? { duration: 1.4, repeat: Infinity } : undefined}
        />
    );
}

// The chat ---------------------------------------------------------------------------------------------------------

function ChatView({ chat, workspace: w, onModel }: { chat: Chat; workspace: Workspace; onModel: () => void }) {
    const phone = usePhone();
    const blocks = phone.blocks(chat.id);
    const scroller = useRef<HTMLDivElement>(null);
    const [text, setText] = useState("");
    const working = chat.state === "working";
    const waiting = blocks.some((b) => b.kind === "approval" && b.approval.status === "waiting");

    useEffect(() => {
        const el = scroller.current;
        if (el) el.scrollTo({ top: el.scrollHeight, behavior: "smooth" });
    }, [blocks.length, chat.id]);

    const send = (value: string) => {
        const v = value.trim();
        if (!v) return;
        phone.send(chat.id, v);
        setText("");
    };

    return (
        <div className="absolute inset-0">
            <div ref={scroller} className="absolute inset-0 overflow-y-auto px-4 pt-4" style={{ paddingBottom: 190 }} data-shot="chat-scroll">
                {blocks.length === 0 ? (
                    <div className="flex flex-col items-center gap-2 pt-24 text-center">
                        <span className="flex h-[52px] w-[52px] items-center justify-center rounded-[16px] bg-white/[0.06]">
                            <Bot size={24} style={{ color: C.soft }} />
                        </span>
                        <div className="text-[17px] font-semibold">New chat</div>
                        <div className="max-w-[260px] text-[13.5px] leading-[1.45]" style={{ color: C.mute }}>
                            On {machines[w.machine].name}, in <span style={mono}>{w.branch}</span>. Ask for a change, or pick one below.
                        </div>
                    </div>
                ) : (
                    <div className="flex flex-col gap-4">
                        {blocks.map((b) => (
                            <BlockView key={b.id} block={b} chatId={chat.id} />
                        ))}
                    </div>
                )}
            </div>

            {/* The composer floats over the end of the chat. */}
            <div className="absolute inset-x-0 bottom-0 px-3" style={{ paddingBottom: SAFE_BOTTOM + 4, background: `linear-gradient(to bottom, transparent, ${C.card} 34%)`, paddingTop: 28 }}>
                {!working && !waiting && (
                    <div className="-mx-3 mb-2 flex gap-1.5 overflow-x-auto px-3 [scrollbar-width:none]">
                        {(blocks.length === 0 ? ["Run the tests", "Explain this branch", "Open a PR", "What changed?"] : quickReplies).map((q) => (
                            <button key={q} onClick={() => send(q)} className="h-[32px] shrink-0 rounded-full border px-3 text-[13px] active:bg-white/10" style={{ borderColor: "rgba(255,255,255,0.12)", color: C.body }} data-shot={`quick-${q}`}>
                                {q}
                            </button>
                        ))}
                    </div>
                )}
                <div className="rounded-[24px] border px-3.5 pb-2 pt-2.5" style={{ background: "#1c1c20", borderColor: "rgba(255,255,255,0.1)" }}>
                    <textarea
                        value={text}
                        onChange={(e) => setText(e.target.value)}
                        onKeyDown={(e) => {
                            if (e.key === "Enter" && !e.shiftKey) {
                                e.preventDefault();
                                send(text);
                            }
                        }}
                        rows={1}
                        placeholder={working ? "Add to the queue…" : "Ask for a change"}
                        className="block max-h-[96px] w-full resize-none bg-transparent text-[16px] leading-[22px] outline-none placeholder:text-[#6c6c73]"
                        style={{ height: Math.min(96, 22 * Math.max(1, text.split("\n").length)) }}
                        data-shot="composer"
                    />
                    <div className="mt-2 flex items-center gap-2">
                        <button onClick={onModel} className="flex h-[30px] items-center gap-1 rounded-full bg-white/[0.07] px-2.5 text-[12.5px] font-medium active:bg-white/15" style={{ color: C.body }} data-shot="model">
                            {chat.model} <span style={{ color: C.mute }}>·</span> {chat.effort}
                            <ChevronDown size={12} style={{ color: C.mute }} />
                        </button>
                        <span className="flex-1" />
                        {working && !text.trim() ? (
                            <button onClick={() => phone.stop(chat.id)} aria-label="Stop" className="flex h-[34px] w-[34px] items-center justify-center rounded-full bg-white text-black active:scale-95" data-shot="stop">
                                <Square size={12} fill="currentColor" />
                            </button>
                        ) : (
                            <button onClick={() => send(text)} aria-label="Send" disabled={!text.trim()} className="flex h-[34px] w-[34px] items-center justify-center rounded-full transition-colors active:scale-95" style={{ background: text.trim() ? C.text : "rgba(255,255,255,0.08)", color: text.trim() ? "#000" : C.faint }} data-shot="send">
                                <ArrowUp size={18} strokeWidth={2.4} />
                            </button>
                        )}
                    </div>
                </div>
            </div>
        </div>
    );
}

const richCode = "rounded-[5px] bg-white/[0.09] px-[5px] py-[1px] text-[0.88em]";
const richFile = "underline decoration-white/30 underline-offset-[3px] text-[0.88em]";

function BlockView({ block: b, chatId }: { block: Block; chatId: string }) {
    const phone = usePhone();
    switch (b.kind) {
        case "user":
            return (
                <div className="flex flex-col items-end gap-1">
                    <div className="max-w-[86%] rounded-[20px] rounded-br-[6px] bg-[#2a2a30] px-3.5 py-2.5 text-[15.5px] leading-[1.42]">{b.text}</div>
                    <span className="pr-1 text-[11px]" style={{ color: C.faint }}>
                        {b.time}
                    </span>
                </div>
            );
        case "agent":
            return (
                <p className="text-[15.5px] leading-[1.5]" style={{ color: C.body }}>
                    <Rich text={b.text} code={`${richCode}`} bold="font-semibold text-white" file={richFile} />
                </p>
            );
        case "list":
            return (
                <ul className="-mt-1 flex flex-col gap-2 text-[15px] leading-[1.48]" style={{ color: C.body }}>
                    {b.items.map((item) => (
                        <li key={item} className="flex gap-2.5">
                            <span className="mt-[9px] h-[5px] w-[5px] shrink-0 rounded-full bg-white/35" />
                            <span>
                                <Rich text={item} code={richCode} bold="font-semibold text-white" file={richFile} />
                            </span>
                        </li>
                    ))}
                </ul>
            );
        case "tools":
            return <Laps summary={b.summary} took={b.took} steps={b.steps} />;
        case "changes":
            return <Changes files={b.files} />;
        case "turn":
            return (
                <div className={`${label} flex items-center gap-2`} style={{ color: C.faint }}>
                    <span className="h-px flex-1 bg-white/[0.06]" />
                    {b.model} · {b.time} · {b.took}
                    <span className="h-px flex-1 bg-white/[0.06]" />
                </div>
            );
        case "thinking":
            return (
                <div className="flex items-center gap-2.5 text-[14.5px]">
                    <motion.span className="h-[8px] w-[8px] rounded-full" style={{ background: stateColor.working }} animate={{ scale: [1, 0.6, 1], opacity: [1, 0.5, 1] }} transition={{ duration: 1.2, repeat: Infinity }} />
                    <Shimmer text={b.text} />
                </div>
            );
        case "approval": {
            const a = b.approval;
            const m = machines[a.machine];
            if (a.status !== "waiting")
                return (
                    <div className="flex items-center gap-2.5 rounded-[14px] border px-3.5 py-2.5 text-[13.5px]" style={{ borderColor: C.line, color: C.soft }}>
                        {a.status === "allowed" ? <Check size={15} style={{ color: C.add }} /> : <X size={15} style={{ color: C.del }} />}
                        <span className="min-w-0 flex-1 truncate">
                            {a.status === "allowed" ? "Allowed" : "Denied"} <span style={mono}>{a.command}</span>
                        </span>
                    </div>
                );
            return (
                <div className="flex flex-col gap-3 rounded-[18px] border p-3.5" style={{ borderColor: `${stateColor["needs-you"]}70`, background: `linear-gradient(180deg, ${stateColor["needs-you"]}12, transparent)` }}>
                    <div className="flex items-center gap-2 text-[14px]">
                        <SquareTerminal size={17} style={{ color: stateColor["needs-you"] }} />
                        <span style={{ color: C.soft }}>{a.title} on</span>
                        <span className="h-[7px] w-[7px] rounded-full" style={{ background: m.color }} />
                        <span className="font-semibold">{m.name}</span>
                    </div>
                    <div className="text-[13.5px]" style={{ color: C.soft }}>
                        {a.detail}
                    </div>
                    <div className="rounded-[10px] bg-black/60 px-3 py-2.5 text-[13.5px]" style={mono}>
                        <span style={{ color: C.mute }}>$ </span>
                        {a.command}
                    </div>
                    <div className="flex gap-2">
                        <button onClick={() => phone.answer(chatId, a.id, false)} className="h-[44px] flex-1 rounded-full bg-white/[0.09] text-[15.5px] font-semibold active:bg-white/15" data-shot="deny">
                            Deny
                        </button>
                        <button onClick={() => phone.answer(chatId, a.id, true)} className="h-[44px] flex-[1.6] rounded-full bg-white text-[15.5px] font-semibold text-black active:scale-[0.98]" data-shot="allow">
                            Allow
                        </button>
                    </div>
                </div>
            );
        }
    }
}

function Shimmer({ text }: { text: string }) {
    return (
        <motion.span
            className="bg-clip-text text-transparent"
            style={{ backgroundImage: `linear-gradient(90deg, ${C.mute} 0%, ${C.mute} 35%, ${C.text} 50%, ${C.mute} 65%, ${C.mute} 100%)`, backgroundSize: "250% 100%", WebkitBackgroundClip: "text" }}
            animate={{ backgroundPosition: ["100% 0%", "-50% 0%"] }}
            transition={{ duration: 1.8, repeat: Infinity, ease: "linear" }}
        >
            {text}
        </motion.span>
    );
}

const toolIcon: Record<ToolKind, React.ComponentType<{ size?: number; style?: React.CSSProperties }>> = {
    read: FileText,
    edit: Pencil,
    bash: SquareTerminal,
    search: Search,
    web: Globe,
    agent: Bot,
};

/** The tool steps of a turn as laps: one line, and the timeline when it opens. */
function Laps({ summary, took, steps }: { summary: string; took: string; steps: ToolStep[] }) {
    const [open, setOpen] = useState(false);
    const running = steps.some((s) => s.status === "running");
    const failed = steps.some((s) => s.status === "failed");
    return (
        <div className="rounded-[14px] border" style={{ borderColor: C.line, background: "rgba(255,255,255,0.025)" }}>
            <button onClick={() => setOpen((o) => !o)} className="flex min-h-[44px] w-full items-center gap-2.5 px-3 text-left" data-shot="laps">
                <span className="flex h-[22px] w-[22px] items-center justify-center rounded-full" style={{ background: failed ? `${C.del}26` : running ? `${stateColor.working}26` : `${C.add}1f` }}>
                    {failed ? <X size={12} style={{ color: C.del }} /> : <Check size={12} strokeWidth={3} style={{ color: running ? stateColor.working : C.add }} />}
                </span>
                <span className="min-w-0 flex-1 truncate text-[14px]" style={{ color: C.body }}>
                    {summary}
                </span>
                <span className="text-[11.5px] tabular-nums" style={{ ...mono, color: C.mute }}>
                    {took}
                </span>
                <motion.span animate={{ rotate: open ? 90 : 0 }}>
                    <ChevronRight size={15} style={{ color: C.mute }} />
                </motion.span>
            </button>
            <AnimatePresence initial={false}>
                {open && (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: 0.22 }} className="overflow-hidden">
                        <div className="relative px-3 pb-3 pt-0.5">
                            <span className="absolute bottom-6 left-[22px] top-3 w-px bg-white/10" />
                            {steps.map((s, i) => {
                                const Icon = toolIcon[s.kind];
                                return (
                                    <div key={s.id} className="relative flex gap-2.5 py-1.5">
                                        <span className="z-[1] flex h-[22px] w-[22px] shrink-0 items-center justify-center rounded-full border" style={{ background: "#18181b", borderColor: C.line }}>
                                            <Icon size={11} style={{ color: C.soft }} />
                                        </span>
                                        <div className="min-w-0 flex-1">
                                            <div className="flex items-baseline gap-2 text-[13.5px]">
                                                <span className="w-[16px] text-[10px] tabular-nums" style={{ ...mono, color: C.faint }}>
                                                    L{i + 1}
                                                </span>
                                                <span style={{ color: C.soft }}>{s.title}</span>
                                                <span className="min-w-0 truncate" style={{ ...mono, fontSize: 12.5 }}>
                                                    {s.target}
                                                </span>
                                                {(s.added ?? 0) + (s.removed ?? 0) > 0 && (
                                                    <span className="ml-auto shrink-0 text-[11px]" style={mono}>
                                                        <span style={{ color: C.add }}>+{s.added}</span> {(s.removed ?? 0) > 0 && <span style={{ color: C.del }}>−{s.removed}</span>}
                                                    </span>
                                                )}
                                            </div>
                                            {s.output && (
                                                <div className="ml-[24px] mt-1.5 rounded-[8px] bg-black/50 px-2.5 py-2 text-[11.5px] leading-[1.55]" style={{ ...mono, color: C.soft }}>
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
        </div>
    );
}

function Changes({ files }: { files: { path: string; added: number; removed: number; status: string }[] }) {
    const added = files.reduce((s, f) => s + f.added, 0);
    const removed = files.reduce((s, f) => s + f.removed, 0);
    return (
        <div className="overflow-hidden rounded-[14px] border" style={{ borderColor: C.line }}>
            <div className="flex items-center justify-between px-3 py-2.5">
                <span className={label} style={{ color: C.soft }}>
                    {files.length} files changed
                </span>
                <span className="text-[12px]" style={mono}>
                    <span style={{ color: C.add }}>+{added}</span> <span style={{ color: C.del }}>−{removed}</span>
                </span>
            </div>
            {files.map((f) => {
                const slash = f.path.lastIndexOf("/");
                return (
                    <div key={f.path} className="flex min-h-[40px] items-center gap-2.5 border-t px-3" style={{ borderColor: C.line }}>
                        {f.status === "added" ? <FilePlus size={14} style={{ color: C.add }} /> : <FileText size={14} style={{ color: C.mute }} />}
                        <span className="min-w-0 flex-1 truncate text-[13px]" style={mono}>
                            <span style={{ color: C.mute }}>{f.path.slice(0, slash + 1)}</span>
                            {f.path.slice(slash + 1)}
                        </span>
                        <span className="text-[11.5px]" style={mono}>
                            <span style={{ color: C.add }}>+{f.added}</span> {f.removed > 0 && <span style={{ color: C.del }}>−{f.removed}</span>}
                        </span>
                    </div>
                );
            })}
        </div>
    );
}

// Sheets inside the card -------------------------------------------------------------------------------------------

function InnerSheet({ children, onClose, title }: { children: React.ReactNode; onClose: () => void; title: string }) {
    return (
        <>
            <motion.div className="absolute inset-0 z-30 bg-black/50" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onClick={onClose} />
            <motion.div
                className="absolute inset-x-2 bottom-2 z-40 overflow-hidden rounded-[30px] border"
                style={{ background: "#242428", borderColor: "rgba(255,255,255,0.08)", paddingBottom: SAFE_BOTTOM - 10 }}
                initial={{ y: 500 }}
                animate={{ y: 0 }}
                exit={{ y: 500 }}
                transition={spring}
                drag="y"
                dragConstraints={{ top: 0, bottom: 0 }}
                dragElastic={{ top: 0.02, bottom: 0.9 }}
                onDragEnd={(_, info) => {
                    if (info.offset.y > 90 || info.velocity.y > 600) onClose();
                }}
            >
                <div className="mx-auto mb-1 mt-2 h-[5px] w-[36px] rounded-full bg-white/20" />
                <div className="flex items-center justify-between px-5 pb-2 pt-1">
                    <span className="text-[17px] font-semibold">{title}</span>
                    <button onClick={onClose} aria-label="Close" className="flex h-[30px] w-[30px] items-center justify-center rounded-full bg-white/10" style={{ color: C.soft }}>
                        <X size={15} />
                    </button>
                </div>
                {children}
            </motion.div>
        </>
    );
}

function ModelSheet({ chat, onClose }: { chat: Chat; onClose: () => void }) {
    const phone = usePhone();
    return (
        <InnerSheet title="Model and effort" onClose={onClose}>
            <div className="mx-3 overflow-hidden rounded-[16px] bg-white/[0.05]">
                {models.map((m, i) => (
                    <button key={m.id} onClick={() => phone.setChoice(chat.id, { model: m.name })} className={`flex min-h-[54px] w-full items-center gap-3 px-4 text-left active:bg-white/10 ${i ? "border-t" : ""}`} style={{ borderColor: C.line }} data-shot={`model-${m.id}`}>
                        <div className="flex-1">
                            <div className="text-[15.5px] font-medium">{m.name}</div>
                            <div className="text-[12.5px]" style={{ color: C.mute }}>
                                {m.note}
                            </div>
                        </div>
                        {chat.model === m.name && <Check size={18} style={{ color: C.text }} />}
                    </button>
                ))}
            </div>
            <div className={`${label} px-5 pb-2 pt-5`} style={{ color: C.soft }}>
                Effort
            </div>
            <div className="mx-3 flex rounded-[12px] bg-white/[0.06] p-[3px]">
                {efforts.map((e) => {
                    const on = chat.effort === e;
                    return (
                        <button key={e} onClick={() => phone.setChoice(chat.id, { effort: e })} className="relative h-[34px] flex-1 text-[12.5px] font-medium" style={{ color: on ? "#000" : C.soft }}>
                            {on && <motion.span layoutId="p5-effort" className="absolute inset-0 rounded-[9px] bg-white" transition={{ type: "spring", stiffness: 500, damping: 38 }} />}
                            <span className="relative">{e}</span>
                        </button>
                    );
                })}
            </div>
            <div className="px-5 pb-3 pt-3 text-[12px] leading-[1.45]" style={{ color: C.mute }}>
                For this chat only. Higher effort thinks longer and uses more of the 5-hour window.
            </div>
        </InnerSheet>
    );
}

function ChatsSheet({ workspace: w, selected, onPick, onNew, onClose }: { workspace: Workspace; selected: string; onPick: (id: string) => void; onNew: () => void; onClose: () => void }) {
    return (
        <InnerSheet title={`${w.chats.length} chats`} onClose={onClose}>
            <div className="mx-3 overflow-hidden rounded-[16px] bg-white/[0.05]">
                {w.chats.map((c, i) => (
                    <button key={c.id} onClick={() => onPick(c.id)} className={`flex min-h-[60px] w-full items-center gap-3 px-4 text-left active:bg-white/10 ${i ? "border-t" : ""}`} style={{ borderColor: C.line }} data-shot={`chats-${c.id}`}>
                        <StateDot state={c.state} size={9} />
                        <div className="min-w-0 flex-1">
                            <div className="flex items-baseline justify-between gap-2">
                                <span className="truncate text-[15.5px] font-medium">{c.title}</span>
                                <span className="shrink-0 text-[12px]" style={{ color: C.mute }}>
                                    {c.age}
                                </span>
                            </div>
                            <div className="truncate text-[13px]" style={{ color: c.state === "needs-you" ? stateColor["needs-you"] : C.mute }}>
                                {c.preview || stateLabel[c.state]}
                            </div>
                        </div>
                        {c.id === selected && <Check size={17} />}
                    </button>
                ))}
            </div>
            <button onClick={onNew} className="mx-3 mb-3 mt-3 flex h-[48px] w-[calc(100%-24px)] items-center justify-center gap-2 rounded-[14px] bg-white text-[15.5px] font-semibold text-black">
                <Plus size={18} /> New chat
            </button>
        </InnerSheet>
    );
}

// The terminal -----------------------------------------------------------------------------------------------------

function Terminal() {
    const [tab, setTab] = useState(terminalTabs[0].id);
    const [typed, setTyped] = useState("");
    const [history, setHistory] = useState<string[]>([]);
    const [ctrl, setCtrl] = useState(false);
    const scroller = useRef<HTMLDivElement>(null);
    const lines = tab === "tests" ? terminalLines : [{ text: "Last login: Sat Nov 28 09:12 on ttys004", tone: "mute" as const }, { text: "~ $ ", tone: "mute" as const }];
    const tones = { mute: C.mute, add: C.add, del: C.del, amber: stateColor.working, blue: stateColor.unread };

    useEffect(() => {
        scroller.current?.scrollTo({ top: scroller.current.scrollHeight });
    }, [history.length, tab]);

    const run = () => {
        if (!typed.trim()) return;
        setHistory((h) => [...h, typed]);
        setTyped("");
    };

    return (
        <div className="absolute inset-0 flex flex-col bg-[#09090a]" style={mono}>
            <div className="flex shrink-0 items-center gap-1.5 px-3 py-2">
                {terminalTabs.map((t) => (
                    <button key={t.id} onClick={() => setTab(t.id)} className="flex h-[30px] items-center gap-1.5 rounded-[8px] px-2.5 text-[12.5px]" style={{ background: tab === t.id ? "rgba(255,255,255,0.1)" : "transparent", color: tab === t.id ? C.text : C.mute }} data-shot={`term-${t.id}`}>
                        <span className="h-[6px] w-[6px] rounded-full" style={{ background: machines[t.machine].color }} />
                        {t.title}
                    </button>
                ))}
                <span className="ml-auto text-[11px]" style={{ color: C.faint }}>
                    {machines[terminalTabs.find((t) => t.id === tab)?.machine ?? "home"].name}
                </span>
            </div>
            <div ref={scroller} className="min-h-0 flex-1 overflow-y-auto px-3.5 pb-3 text-[12.5px] leading-[1.6]" onClick={() => document.getElementById("p5-term-input")?.focus()}>
                {lines.slice(0, -1).map((l, i) => (
                    <div key={i} className="whitespace-pre" style={{ color: l.tone ? tones[l.tone] : C.body }}>
                        {l.text || " "}
                    </div>
                ))}
                {history.map((h, i) => (
                    <div key={i}>
                        <div className="whitespace-pre" style={{ color: C.mute }}>
                            {lines[lines.length - 1].text}
                            <span style={{ color: C.text }}>{h}</span>
                        </div>
                        <div style={{ color: C.soft }}>{h.startsWith("ls") ? "node_modules  package.json  web  README.md" : h.startsWith("git") ? "On branch standings-tie-break · nothing to commit" : `ran: ${h}`}</div>
                    </div>
                ))}
                <div className="flex whitespace-pre" style={{ color: C.mute }}>
                    {lines[lines.length - 1].text}
                    <input
                        id="p5-term-input"
                        value={typed}
                        onChange={(e) => setTyped(e.target.value)}
                        onKeyDown={(e) => e.key === "Enter" && run()}
                        className="min-w-0 flex-1 bg-transparent outline-none"
                        style={{ color: C.text, caretColor: C.add }}
                        autoComplete="off"
                        spellCheck={false}
                        data-shot="term-input"
                    />
                </div>
            </div>
            <div className="flex shrink-0 gap-1.5 overflow-x-auto border-t px-2.5 pt-2 [scrollbar-width:none]" style={{ borderColor: C.line, paddingBottom: SAFE_BOTTOM + 2 }}>
                {terminalKeys.map((k) => (
                    <button
                        key={k}
                        onClick={() => {
                            if (k === "ctrl") setCtrl((c) => !c);
                            else if (k === "esc") setTyped("");
                            else if (k === "↑" && history.length) setTyped(history[history.length - 1]);
                        }}
                        className="flex h-[36px] min-w-[44px] items-center justify-center rounded-[9px] px-2.5 text-[13px] active:bg-white/20"
                        style={{ background: k === "ctrl" && ctrl ? C.text : "rgba(255,255,255,0.08)", color: k === "ctrl" && ctrl ? "#000" : C.body }}
                    >
                        {k}
                    </button>
                ))}
            </div>
        </div>
    );
}

// A new workspace --------------------------------------------------------------------------------------------------

function NewWorkspace({ onClose, onMade }: { onClose: () => void; onMade: (id: string) => void }) {
    const phone = usePhone();
    const [name, setName] = useState("");
    const [project, setProject] = useState(projects[0].id);
    const [machine, setMachine] = useState<MachineId>("home");
    const [prompt, setPrompt] = useState("");
    const ready = name.trim().length > 0;
    const make = () => {
        if (!ready) return;
        onMade(phone.newWorkspace({ name: name.trim(), project, machine, prompt: prompt.trim() }).id);
    };
    return (
        <Card onClose={onClose} zIndex={45}>
            {(startDrag) => (
                <>
                    <div className="shrink-0 touch-none px-4 pt-2" onPointerDown={startDrag}>
                        <div className="mx-auto mb-2 h-[5px] w-[38px] rounded-full bg-white/20" />
                        <div className="flex h-[44px] items-center justify-between">
                            <button onClick={onClose} className="text-[16px]" style={{ color: C.soft }}>
                                Cancel
                            </button>
                            <span className="text-[17px] font-semibold">New workspace</span>
                            <button onClick={make} disabled={!ready} className="text-[16px] font-semibold" style={{ color: ready ? C.text : C.faint }} data-shot="create">
                                Start
                            </button>
                        </div>
                    </div>
                    <div className="flex-1 overflow-y-auto px-4 pb-10 pt-3">
                        <input
                            autoFocus
                            value={name}
                            onChange={(e) => setName(e.target.value)}
                            placeholder="What is it about?"
                            className="h-[52px] w-full rounded-[14px] bg-white/[0.06] px-4 text-[17px] font-medium outline-none placeholder:text-[#6c6c73]"
                            data-shot="ws-name"
                        />
                        <div className="px-1 pt-1.5 text-[12px]" style={{ color: C.mute }}>
                            Branch <span style={mono}>bern/{name.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "…"}</span>
                        </div>

                        <div className={`${label} px-1 pb-2 pt-6`} style={{ color: C.soft }}>
                            Project
                        </div>
                        <div className="grid grid-cols-2 gap-2">
                            {projects.map((p) => {
                                const on = p.id === project;
                                return (
                                    <button key={p.id} onClick={() => setProject(p.id)} className="flex h-[56px] items-center gap-2.5 rounded-[14px] border px-3 text-left" style={{ borderColor: on ? C.text : C.line, background: on ? "rgba(255,255,255,0.06)" : "transparent" }} data-shot={`project-${p.id}`}>
                                        <span className="flex h-[30px] w-[30px] items-center justify-center rounded-[9px] text-[13px] font-bold" style={{ background: `${p.color}2e`, color: p.color }}>
                                            {p.letter}
                                        </span>
                                        <span className="min-w-0">
                                            <div className="text-[14.5px] font-medium">{p.name}</div>
                                            <div className="truncate text-[11px]" style={{ ...mono, color: C.mute }}>
                                                {p.repo}
                                            </div>
                                        </span>
                                    </button>
                                );
                            })}
                        </div>

                        <div className={`${label} px-1 pb-2 pt-6`} style={{ color: C.soft }}>
                            Garage
                        </div>
                        <div className="flex rounded-[12px] bg-white/[0.06] p-[3px]">
                            {(Object.keys(machines) as MachineId[]).map((id) => {
                                const on = id === machine;
                                return (
                                    <button key={id} onClick={() => setMachine(id)} className="relative flex h-[40px] flex-1 items-center justify-center gap-2 text-[14px] font-medium" style={{ color: on ? "#000" : C.soft }}>
                                        {on && <motion.span layoutId="p5-machine" className="absolute inset-0 rounded-[9px] bg-white" transition={{ type: "spring", stiffness: 500, damping: 38 }} />}
                                        <span className="relative h-[7px] w-[7px] rounded-full" style={{ background: machines[id].color }} />
                                        <span className="relative">{machines[id].name}</span>
                                        <span className="relative text-[11.5px] tabular-nums" style={{ color: on ? "#555" : C.mute }}>
                                            {machines[id].cpu}%
                                        </span>
                                    </button>
                                );
                            })}
                        </div>

                        <div className={`${label} px-1 pb-2 pt-6`} style={{ color: C.soft }}>
                            First message
                        </div>
                        <textarea
                            value={prompt}
                            onChange={(e) => setPrompt(e.target.value)}
                            rows={4}
                            placeholder="Tell the agent what to do. You can leave it empty and write later."
                            className="w-full resize-none rounded-[14px] bg-white/[0.06] px-4 py-3 text-[15.5px] leading-[1.45] outline-none placeholder:text-[#6c6c73]"
                            data-shot="ws-prompt"
                        />
                        <button onClick={make} disabled={!ready} className="mt-5 flex h-[52px] w-full items-center justify-center rounded-full text-[16.5px] font-semibold transition-colors" style={{ background: ready ? C.text : "rgba(255,255,255,0.08)", color: ready ? "#000" : C.faint }} data-shot="create-bottom">
                            Start on {machines[machine].name}
                        </button>
                    </div>
                </>
            )}
        </Card>
    );
}
