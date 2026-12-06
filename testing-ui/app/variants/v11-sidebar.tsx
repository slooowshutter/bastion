"use client";

// The Sidebar tab of the dock, drawn as Notion draws its sidebar: a search, Home and what needs you, then every
// workspace by status with the icon of its project, the agent's state on that icon's corner, the Mac when it is not
// Home Mac, and the lines it changed. It takes every color from the theme in front, so each theme dresses it.
// The panel keeps the id "workspaces" (the landing page and the onboarding tour point at it); only its title says Sidebar.

import { useCallback, useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from "react";
import { createPortal } from "react-dom";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import {
    ArrowDown,
    ArrowUp,
    AudioLines,
    Blend,
    BookOpen,
    Bot,
    Box,
    Brain,
    Camera,
    Castle,
    Check,
    ChevronDown,
    ChevronsUpDown,
    CircleDashed,
    Cloud,
    Code,
    Cpu,
    Database,
    Dumbbell,
    Ellipsis,
    FileText,
    Flame,
    FolderPlus,
    Gamepad2,
    Gauge,
    GitPullRequest,
    Globe,
    Heart,
    House,
    Inbox,
    Layers,
    LayoutGrid,
    Leaf,
    Map,
    Music,
    Palette,
    Pencil,
    Plus,
    Rocket,
    Rows3,
    Search,
    Shapes,
    ShoppingCart,
    Smartphone,
    Star,
    Terminal,
    Trash2,
    Trophy,
    Undo2,
    Zap,
    type LucideIcon,
} from "lucide-react";
import { agentStateLabels, hosts, statusGroups, workspaces, type AgentState, type HostId, type Workspace } from "../shared/data";
import { ProjectMark, openProject, projectOfRepo, setScope, usageOf, useProjects, useScope, workspacesOf } from "../shared/project-tools";
import { createGroup, deleteGroup, editGroup, moveToGroup, reorderGroup, restore, setGroupBy, useGroups, type WorkspaceGroup } from "./v11-groups";
import { useIde } from "../shared/ide-state";
import { setDashboardPage } from "../dashboard";
import { setHomeMode, useHomeMode } from "./v11-home-mode";
import { compact } from "../shared/parts";

const p = {
    frame: "var(--theme-frame, #1A1A19)",
    press: "var(--theme-press, rgba(255,255,255,0.075))",
    tint: "var(--theme-tint, rgba(255,255,255,0.045))",
    line: "var(--theme-line, rgba(255,255,255,0.07))",
    text: "var(--theme-text, #EDECEA)",
    soft: "var(--theme-soft, #A9A8A4)",
    mute: "var(--theme-mute, #908F89)",
    faint: "var(--theme-faint, #63625E)",
    apricot: "#F2A65A",
    red: "#E5857B",
};
const stroke = 1.75;
// The hover of a sidebar row, after X's developer console, three times as strong. The label shrinks to 97% (95% while pressed) toward its own
// last visible letter: the first letters move most, each next one less, the last one not at all. The box is as wide as
// the text (never wider than the row allows), so a short title is anchored at its end, not at the end of the row.
// X's icon grows to 104% (96% while pressed); the project's icon, with the agent's mark on its corner, grows the same.
// Badges and counts are outside the label and never move. Off when the Mac asks for less motion.
const hoverShrink = "inline-block max-w-full align-top origin-right transition-transform duration-150 ease-out motion-safe:group-hover:scale-[0.97] motion-safe:group-active:scale-[0.95]";
const hoverGrow = "transition-transform duration-200 ease-out motion-safe:group-hover:scale-[1.04] motion-safe:group-active:scale-[0.96]";

/** The glyphs a project can wear, by name. It stands in for the images found in the project's files (TODO 50.1). */
export const iconGlyphs: Record<string, LucideIcon> = {
    Trophy, Castle, AudioLines, Gauge, Blend, Rocket, Code, Terminal, Globe, Smartphone, Database, Cloud, Cpu, Bot, Brain, Layers,
    Box, Zap, Flame, Leaf, Star, Heart, Music, Camera, Palette, Gamepad2, Dumbbell, ShoppingCart, BookOpen, Map,
};
/** Notion's colors of a page icon. */
export const iconColors = ["#9B9B9B", "#BA856F", "#E99A5C", "#CA9849", "#64B886", "#5E9BDD", "#A57BD9", "#D46A9F", "#E0675F"];

type IconPick = { glyph: string; color: string };
/** Each project has a page icon, as a Notion page has: a glyph in one of Notion's colors. */
const defaultIcons: Record<string, IconPick> = {
    fitfight: { glyph: "Trophy", color: "#CA9849" },
    bastion: { glyph: "Castle", color: "#5E9BDD" },
    "voice-agent": { glyph: "AudioLines", color: "#A57BD9" },
    pitlane: { glyph: "Gauge", color: "#E0675F" },
    blend: { glyph: "Blend", color: "#D46A9F" },
};

// The owner's picks, kept in localStorage and read by every icon on screen at once.
const ICON_KEY = "testing-ui.project-icons";
const iconListeners = new Set<() => void>();
const noPicks: Record<string, IconPick> = {};
let picks: Record<string, IconPick> | null = null;
function readPicks() {
    if (picks) return picks;
    try {
        picks = JSON.parse(localStorage.getItem(ICON_KEY) ?? "{}") as Record<string, IconPick>;
    } catch (error) {
        console.warn("The project icons could not be read, so the defaults are used.", error);
        picks = {};
    }
    return picks;
}
/** One click makes it the project's icon, everywhere. `null` gives the default back. */
export function setProjectIcon(repo: string, pick: Partial<IconPick> | null) {
    const next = { ...readPicks() };
    if (pick) next[repo] = { ...(next[repo] ?? defaultIcons[repo] ?? { glyph: "FileText", color: iconColors[0] }), ...pick };
    else delete next[repo];
    picks = next;
    localStorage.setItem(ICON_KEY, JSON.stringify(picks));
    iconListeners.forEach((listener) => listener());
}
const subscribeIcons = (listener: () => void) => {
    iconListeners.add(listener);
    return () => iconListeners.delete(listener);
};
/** The same icon, read once, for a menu built on a click. */
function projectLook(repo: string): { Icon: LucideIcon; color: string } {
    const pick = readPicks()[repo] ?? defaultIcons[repo];
    return { Icon: pick ? (iconGlyphs[pick.glyph] ?? FileText) : FileText, color: pick?.color ?? p.soft };
}

/** The icon of a project: the owner's pick, else its own. `picked` says whether the owner chose it. */
export function useProjectIcon(repo: string): { Icon: LucideIcon; glyph: string; color: string; picked: boolean } {
    const all = useSyncExternalStore(subscribeIcons, readPicks, () => noPicks);
    const pick = all[repo] ?? defaultIcons[repo];
    if (!pick) return { Icon: FileText, glyph: "", color: "var(--theme-soft)", picked: false };
    return { Icon: iconGlyphs[pick.glyph] ?? FileText, glyph: pick.glyph, color: pick.color, picked: Boolean(all[repo]) };
}

function Working({ size }: { size: number }) {
    return (
        <span
            role="img"
            aria-label={agentStateLabels.working}
            title={agentStateLabels.working}
            className="shrink-0 animate-spin rounded-full border-[1.5px] [animation-duration:1.4s] motion-reduce:animate-none"
            style={{ width: size, height: size, borderColor: `color-mix(in srgb, ${p.soft} 30%, transparent)`, borderTopColor: p.text }}
        />
    );
}

/** The agent's state as a dot: apricot when it waits for the owner, red on an error, the text color when unread. */
function StateDot({ state }: { state: AgentState }) {
    if (state === "idle") return null;
    if (state === "working") return <Working size={10} />;
    const color = state === "needs-you" ? p.apricot : state === "error" ? p.red : p.text;
    return <span role="img" aria-label={agentStateLabels[state]} title={agentStateLabels[state]} className="size-[7px] shrink-0 rounded-full" style={{ background: color }} />;
}

/** The project's icon, with the agent's state on its corner, as a presence dot sits on an avatar. */
export function ProjectIcon({ repo, state }: { repo: string; state: AgentState }) {
    const look = useProjectIcon(repo);
    return (
        <span className="relative flex size-5 shrink-0 items-center justify-center">
            <look.Icon size={16} strokeWidth={stroke} style={{ color: look.color }} aria-hidden />
            {state !== "idle" ? (
                <span className="absolute -bottom-[3px] -right-[4px] flex items-center justify-center rounded-full p-[2px]" style={{ background: p.frame }}>
                    <StateDot state={state} />
                </span>
            ) : null}
        </span>
    );
}

/** A Mac other than Home Mac, as Notion shows a person on a row: a small round initial. */
function MacInitial({ host }: { host: HostId }) {
    return (
        <span role="img" aria-label={`On ${hosts[host].name}`} title={`On ${hosts[host].name}`} className="flex size-[18px] shrink-0 items-center justify-center rounded-full text-[10px] font-semibold" style={{ background: p.press, color: p.soft }}>
            {hosts[host].short[0]}
        </span>
    );
}

function NavRow({ icon: Icon, label, active, onClick, menu, demo, children }: { icon: LucideIcon; label: string; active: boolean; onClick: (event: React.MouseEvent<HTMLButtonElement>) => void; menu?: boolean; demo?: string; children?: React.ReactNode }) {
    return (
        <button
            type="button"
            onClick={onClick}
            aria-haspopup={menu ? "menu" : undefined}
            onPointerDown={menu ? (event) => event.stopPropagation() : undefined}
            data-demo={demo}
            aria-current={active ? "page" : undefined}
            className={`flex h-[30px] w-full items-center gap-2 rounded-lg px-2 text-left text-[13.5px] font-medium transition-colors duration-150 ${active ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
            style={{ color: active ? p.text : p.soft }}
        >
            <span className="flex size-5 shrink-0 items-center justify-center">
                <Icon size={16} strokeWidth={stroke} />
            </span>
            <span className="min-w-0 flex-1 truncate">{label}</span>
            {children}
        </button>
    );
}

/**
 * The project in front, at the foot of the Sidebar, as the team switcher sits in Linear's and Vercel's: a click opens
 * every project above it. Picking one shows only its workspaces; All projects shows them all. Flat: a fill and a line.
 */
function ProjectSwitcher() {
    const s = useProjects();
    const project = useScope();
    const [open, setOpen] = useState(false);
    const reduce = useReducedMotion();
    const box = useRef<HTMLDivElement>(null);
    useEffect(() => {
        if (!open) return;
        const onPointer = (event: PointerEvent) => {
            if (box.current && !box.current.contains(event.target as Node)) setOpen(false);
        };
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape") setOpen(false);
        };
        window.addEventListener("pointerdown", onPointer, true);
        window.addEventListener("keydown", onKey);
        return () => {
            window.removeEventListener("pointerdown", onPointer, true);
            window.removeEventListener("keydown", onKey);
        };
    }, [open]);
    const pick = (id: string) => {
        setScope(id);
        setOpen(false);
    };
    const usage = project ? usageOf(project) : undefined;
    const row = "flex min-h-9 w-full items-center gap-2.5 rounded-[7px] px-2 text-left text-[13.5px] transition-colors duration-100 hover:bg-[var(--tint)]";
    return (
        <div ref={box} className="relative">
            <AnimatePresence>
                {open ? (
                    <motion.div
                        role="menu"
                        aria-label="Projects"
                        data-demo="sidebar-projects-menu"
                        initial={{ opacity: 0, y: reduce ? 0 : 4 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0, transition: { duration: reduce ? 0 : 0.1 } }}
                        transition={{ duration: reduce ? 0 : 0.14, ease: [0.2, 0, 0, 1] }}
                        className="absolute inset-x-0 bottom-[calc(100%+6px)] z-30 rounded-[10px] p-1"
                        style={{ background: "var(--theme-menu, var(--theme-raised))", boxShadow: "inset 0 0 0 1px color-mix(in srgb, var(--theme-text) 14%, transparent)" }}
                    >
                        <button type="button" role="menuitemradio" aria-checked={!project} onClick={() => pick("all")} className={row} style={{ color: p.text }}>
                            <span className="flex size-[22px] shrink-0 items-center justify-center rounded-[6px]" style={{ background: p.press, color: p.soft }}>
                                <LayoutGrid size={13} strokeWidth={stroke} aria-hidden />
                            </span>
                            <span className="min-w-0 flex-1 truncate">All projects</span>
                            <span className="text-[12px] tabular-nums" style={{ color: p.faint }}>
                                {workspaces.length}
                            </span>
                            <span className="flex w-4 shrink-0 justify-center">{project ? null : <Check size={14} strokeWidth={2} aria-hidden />}</span>
                        </button>
                        <div className="my-1 h-px" style={{ background: p.line }} />
                        {s.projects.map((item) => (
                            <button key={item.id} type="button" role="menuitemradio" aria-checked={project?.id === item.id} onClick={() => pick(item.id)} className={row} style={{ color: p.text }}>
                                <ProjectMark project={item} size={22} />
                                <span className="min-w-0 flex-1 truncate">{item.name}</span>
                                <span className="text-[12px] tabular-nums" style={{ color: p.faint }}>
                                    {workspacesOf(s, item.id).length}
                                </span>
                                <span className="flex w-4 shrink-0 justify-center">{project?.id === item.id ? <Check size={14} strokeWidth={2} aria-hidden /> : null}</span>
                            </button>
                        ))}
                        <div className="my-1 h-px" style={{ background: p.line }} />
                        <button
                            type="button"
                            role="menuitem"
                            onClick={() => {
                                setOpen(false);
                                openProject(project?.id);
                            }}
                            className={row}
                            style={{ color: p.soft }}
                        >
                            <span className="flex size-[22px] shrink-0 items-center justify-center">
                                <Plus size={15} strokeWidth={stroke} aria-hidden />
                            </span>
                            Manage projects
                        </button>
                    </motion.div>
                ) : null}
            </AnimatePresence>
            <button
                type="button"
                data-demo="sidebar-project"
                aria-haspopup="menu"
                aria-expanded={open}
                onClick={() => setOpen(!open)}
                title={project ? `${project.name}, ${project.account}, 5-hour window` : "Every project"}
                className={`group flex h-10 w-full items-center gap-2 rounded-lg px-2 text-left transition-colors duration-150 hover:bg-[var(--tint)] active:bg-[var(--press)] ${open ? "bg-[var(--tint)]" : ""}`}
            >
                <span className={`flex shrink-0 ${hoverGrow}`}>
                    {project ? (
                        <ProjectMark project={project} size={22} />
                    ) : (
                        <span className="flex size-[22px] items-center justify-center rounded-[6px]" style={{ background: p.press, color: p.soft }}>
                            <LayoutGrid size={13} strokeWidth={stroke} aria-hidden />
                        </span>
                    )}
                </span>
                <span className="min-w-0 flex-1 text-[13.5px] font-medium text-[var(--soft)] transition-colors duration-150 group-hover:text-[var(--text)]">
                    <span className={`truncate ${hoverShrink}`}>{project ? project.name : "All projects"}</span>
                </span>
                {usage !== undefined ? (
                    <span className="text-[12px] tabular-nums" style={{ color: p.mute }}>
                        {usage}% used
                    </span>
                ) : null}
                <ChevronsUpDown size={14} strokeWidth={stroke} className="shrink-0" style={{ color: p.faint }} aria-hidden />
            </button>
        </div>
    );
}

// ponytail: module-level, so the folded groups survive the panel being rebuilt when a workspace's layout comes back.
let foldedGroups = new Set(["done"]);

// The owner's groups (docs/TODO.md 116) ---------------------------------------------------------------------------

const accent = "var(--theme-accent, #5b9be6)";
const menuShadow = "0 0 0 1px rgba(255,255,255,0.08), 0 28px 56px -16px rgba(8,8,6,0.9), 0 6px 14px -6px rgba(8,8,6,0.6)";
const statusRank: Record<string, number> = { "in-progress": 0, "in-review": 1, done: 2 };

type MenuItem =
    | { kind: "label"; text: string }
    | { kind: "line" }
    | { kind: "item"; text: string; icon?: LucideIcon; color?: string; checked?: boolean; danger?: boolean; run: () => void };
type Point = { x: number; y: number };
type Drag = { kind: "ws" | "group"; id: string };
type Over = { key: string; after: boolean };

function Layer({ children }: { children: React.ReactNode }) {
    const root = typeof document === "undefined" ? null : document.getElementById("v11-root");
    return root ? createPortal(children, root) : null;
}

/** A menu or a small panel at a point: kept inside the window, closed by a click elsewhere or Escape, arrows move between its items. */
function Floating({ at, width, label, role, close, children }: { at: Point; width: number; label: string; role: "menu" | "dialog"; close: () => void; children: React.ReactNode }) {
    const ref = useRef<HTMLDivElement>(null);
    const [top, setTop] = useState(at.y);
    useLayoutEffect(() => {
        const box = ref.current?.getBoundingClientRect();
        if (box) setTop(Math.max(8, Math.min(at.y, window.innerHeight - box.height - 8)));
        ref.current?.querySelector<HTMLElement>(role === "menu" ? "[role^=menuitem]" : "[aria-pressed=true], button")?.focus();
    }, [at.y, role]);
    useEffect(() => {
        const onPointer = (event: PointerEvent) => {
            if (!ref.current?.contains(event.target as Node)) close();
        };
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape") close();
        };
        window.addEventListener("pointerdown", onPointer);
        window.addEventListener("keydown", onKey);
        return () => {
            window.removeEventListener("pointerdown", onPointer);
            window.removeEventListener("keydown", onKey);
        };
    }, [close]);
    return (
        <Layer>
            <motion.div
                ref={ref}
                role={role}
                aria-label={label}
                initial={{ opacity: 0, scale: 0.97 }}
                animate={{ opacity: 1, scale: 1 }}
                exit={{ opacity: 0, transition: { duration: 0.08 } }}
                transition={{ duration: 0.12, ease: [0.2, 0, 0, 1] }}
                onKeyDown={(event) => {
                    if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
                    event.preventDefault();
                    const items = [...(ref.current?.querySelectorAll<HTMLElement>(role === "menu" ? "[role^=menuitem]" : "button") ?? [])];
                    const at = items.indexOf(document.activeElement as HTMLElement);
                    items[(at + (event.key === "ArrowDown" ? 1 : -1) + items.length) % items.length]?.focus();
                }}
                className="fixed z-[60] origin-top-left rounded-[11px] p-1 text-[13px]"
                style={{ left: Math.max(8, Math.min(at.x, (typeof window === "undefined" ? 1e4 : window.innerWidth) - width - 8)), top, width, background: "var(--theme-menu, #2A2A29)", color: p.text, boxShadow: menuShadow }}
            >
                {children}
            </motion.div>
        </Layer>
    );
}

function Menu({ at, label, items, close }: { at: Point; label: string; items: MenuItem[]; close: () => void }) {
    return (
        <Floating at={at} width={232} label={label} role="menu" close={close}>
            {items.map((item, index) => {
                if (item.kind === "line") return <div key={index} className="mx-2 my-1 h-px" style={{ background: p.line }} />;
                if (item.kind === "label")
                    return (
                        <p key={index} className="truncate px-2 pb-1 pt-1.5 text-[12px]" style={{ color: p.mute }}>
                            {item.text}
                        </p>
                    );
                const Icon = item.icon;
                return (
                    <button
                        key={index}
                        type="button"
                        role={item.checked === undefined ? "menuitem" : "menuitemradio"}
                        aria-checked={item.checked}
                        onClick={() => {
                            close();
                            item.run();
                        }}
                        className="flex h-[30px] w-full items-center gap-2 rounded-[7px] px-2 text-left transition-colors duration-100 hover:bg-[var(--press)] focus-visible:bg-[var(--press)]"
                        style={{ color: item.danger ? p.red : p.text }}
                    >
                        <span className="flex size-4 shrink-0 items-center justify-center">{Icon ? <Icon size={15} strokeWidth={stroke} style={{ color: item.danger ? p.red : (item.color ?? p.soft) }} aria-hidden /> : null}</span>
                        <span className="min-w-0 flex-1 truncate">{item.text}</span>
                        {item.checked ? <Check size={14} strokeWidth={1.9} className="shrink-0" style={{ color: p.soft }} aria-hidden /> : null}
                    </button>
                );
            })}
        </Floating>
    );
}

/** The group's icon and color, as a project's page icon is picked: one click applies it, the panel stays open. */
function GroupLook({ group, at, close }: { group: WorkspaceGroup; at: Point; close: () => void }) {
    return (
        <Floating at={at} width={252} label={`Icon and color of ${group.name || "the group"}`} role="dialog" close={close}>
            <p className="px-2 pb-1.5 pt-1.5 text-[12px]" style={{ color: p.mute }}>
                Color
            </p>
            <div className="flex flex-wrap px-1 pb-2">
                {iconColors.map((color) => {
                    const on = group.color === color;
                    return (
                        <button key={color} type="button" aria-label={`Color ${color}`} aria-pressed={on} onClick={() => editGroup(group.id, { color })} className="flex size-[25px] items-center justify-center rounded-full transition-transform duration-100 hover:scale-110">
                            <span className="size-[15px] rounded-full" style={{ background: color, boxShadow: on ? `0 0 0 2px var(--theme-menu, #2A2A29), 0 0 0 3.5px ${color}` : undefined }} />
                        </button>
                    );
                })}
            </div>
            <div className="mx-2 mb-1 h-px" style={{ background: p.line }} />
            <p className="px-2 pb-1.5 pt-1 text-[12px]" style={{ color: p.mute }}>
                Icon
            </p>
            <div className="grid grid-cols-6 gap-0.5 px-0.5 pb-0.5">
                {Object.entries(iconGlyphs).map(([name, Glyph]) => {
                    const on = group.glyph === name;
                    return (
                        <button key={name} type="button" aria-label={name} title={name} aria-pressed={on} onClick={() => editGroup(group.id, { glyph: name })} className="flex h-[32px] items-center justify-center rounded-[7px] transition-colors duration-100 hover:bg-[var(--press)]" style={{ background: on ? p.press : undefined }}>
                            <Glyph size={16} strokeWidth={stroke} style={{ color: group.color }} aria-hidden />
                        </button>
                    );
                })}
            </div>
        </Floating>
    );
}

/** A heading of the list: a status, one of the owner's groups (its icon, ⋯, right-click, drag, rename), No group or Done. */
function Heading(props: {
    label: string;
    count: number;
    open: boolean;
    fold: () => void;
    leave: () => void;
    icon?: { Icon: LucideIcon; color: string };
    menu?: (at: Point) => void;
    /** "+": a new workspace in this group. */
    add?: (at: Point) => void;
    rename?: { commit: (name: string) => void; cancel: () => void };
    drag?: { start: () => void; end: () => void };
}) {
    const { label, count, open, fold, leave, icon, menu, add, rename, drag } = props;
    const settled = useRef(false);
    const Glyph = icon?.Icon;
    if (rename) {
        const done = (run: () => void) => {
            if (settled.current) return;
            settled.current = true;
            run();
        };
        return (
            <div className="flex h-[26px] items-center gap-1.5 rounded-md px-2 shadow-[inset_0_0_0_1px_var(--theme-line)]" style={{ background: p.tint }}>
                {Glyph ? <Glyph size={14} strokeWidth={stroke} className="shrink-0" style={{ color: icon?.color }} aria-hidden /> : null}
                <input
                    autoFocus
                    defaultValue={label}
                    placeholder="Name the group: UI, Voice, Engine…"
                    aria-label="Name of the group"
                    maxLength={40}
                    onFocus={(event) => {
                        settled.current = false;
                        event.currentTarget.select();
                    }}
                    onKeyDown={(event) => {
                        if (event.key === "Enter") done(() => rename.commit(event.currentTarget.value));
                        if (event.key === "Escape") done(rename.cancel);
                    }}
                    onBlur={(event) => done(() => rename.commit(event.currentTarget.value))}
                    className="min-w-0 flex-1 bg-transparent text-[12px] font-medium outline-none placeholder:text-[var(--faint)]"
                    style={{ color: p.text }}
                />
            </div>
        );
    }
    return (
        <div
            className="group/heading relative"
            onContextMenu={
                menu
                    ? (event) => {
                          event.preventDefault();
                          menu({ x: event.clientX, y: event.clientY });
                      }
                    : undefined
            }
        >
            <button
                type="button"
                onClick={fold}
                onPointerEnter={leave}
                aria-expanded={open}
                draggable={Boolean(drag)}
                onDragStart={
                    drag
                        ? (event) => {
                              event.dataTransfer.setData("text/plain", label);
                              event.dataTransfer.effectAllowed = "move";
                              drag.start();
                          }
                        : undefined
                }
                onDragEnd={drag?.end}
                title={drag ? `${label}: click to fold, drag to reorder, right-click for options` : undefined}
                className={`group relative flex h-[26px] w-full items-center gap-1.5 rounded-md px-2 text-left text-[12px] font-medium transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--soft)] ${menu && add ? "pr-14" : menu || add ? "pr-8" : ""}`}
                style={{ color: p.mute }}
            >
                {Glyph ? <Glyph size={14} strokeWidth={stroke} className="shrink-0" style={{ color: icon?.color }} aria-hidden /> : null}
                <span className="min-w-0 truncate">{label}</span>
                <span className="tabular-nums" style={{ color: p.faint }}>
                    {count}
                </span>
                <ChevronDown size={13} strokeWidth={2} className={`shrink-0 transition-[transform,opacity] duration-150 ${open ? "opacity-0 group-hover:opacity-100 group-focus-visible:opacity-100" : "-rotate-90"}`} />
            </button>
            {menu || add ? (
                <span className="absolute right-1 top-1/2 flex -translate-y-1/2 items-center opacity-0 transition-opacity duration-150 focus-within:opacity-100 group-hover/heading:opacity-100">
                    {add ? (
                        <HeadingTool label={`New workspace in ${label}`} icon={Plus} onClick={add} />
                    ) : null}
                    {menu ? <HeadingTool label={`Options of ${label}`} title="Rename, icon and color, order, delete" icon={Ellipsis} onClick={menu} /> : null}
                </span>
            ) : null}
        </div>
    );
}

/** A small button on a heading's right, shown on hover: "+" and "⋯". Opens its menu under itself. */
function HeadingTool({ label, title, icon: Icon, onClick }: { label: string; title?: string; icon: LucideIcon; onClick: (at: Point) => void }) {
    return (
        <button
            type="button"
            aria-label={label}
            title={title ?? label}
            aria-haspopup="menu"
            onPointerDown={(event) => event.stopPropagation()}
            onClick={(event) => {
                const box = event.currentTarget.getBoundingClientRect();
                onClick({ x: box.left, y: box.bottom + 4 });
            }}
            className="flex size-[22px] items-center justify-center rounded-md transition-colors duration-150 hover:bg-[var(--press)] hover:text-[var(--text)]"
            style={{ color: p.soft }}
        >
            <Icon size={15} strokeWidth={stroke} aria-hidden />
        </button>
    );
}

function IconButton({ icon: Icon, label, onClick, demo }: { icon: LucideIcon; label: string; onClick: (event: React.MouseEvent<HTMLButtonElement>) => void; demo?: string }) {
    return (
        <button
            type="button"
            aria-label={label}
            title={label}
            data-demo={demo}
            onPointerDown={(event) => event.stopPropagation()}
            onClick={onClick}
            className="flex size-[24px] items-center justify-center rounded-md transition-colors duration-150 hover:bg-[var(--press)] hover:text-[var(--text)]"
            style={{ color: p.mute }}
        >
            <Icon size={15} strokeWidth={stroke} aria-hidden />
        </button>
    );
}

/** Home and Needs you turn on Home, the whole window right of the Sidebar; a workspace turns it off and shows its tabs. */
export function SidebarPanel() {
    const { workspace, selectWorkspace, createWorkspace, agentOf, openSearch } = useIde();
    const homeShown = useHomeMode();
    const grouping = useGroups();
    const { groups, of, by } = grouping;
    const openHome = () => {
        setDashboardPage("overview");
        setHomeMode(true);
    };
    const openNeedsYou = () => {
        setDashboardPage("needs-you");
        setHomeMode(true);
    };
    const [folded, setFolded] = useState(foldedGroups);
    // One hover background for the whole list, as in X's developer console: it slides from row to row,
    // and fades in on the row where the pointer arrives instead of flying in from the last one.
    const [hover, setHover] = useState({ top: 0, height: 0, on: false, jump: true });
    const reduce = useReducedMotion();
    const hoverRow = (row: HTMLElement) => setHover((h) => ({ top: row.offsetTop, height: row.offsetHeight, on: true, jump: !h.on }));
    const leave = () => setHover((h) => (h.on ? { ...h, on: false } : h));
    const waiting = workspaces.filter((item) => agentOf(item.id) === "needs-you").length;
    const projects = useProjects();
    const project = useScope();
    // The project in front shows only its workspaces; the one open stays, so its tabs never lose their row.
    const shown = project ? workspaces.filter((item) => projectOfRepo(projects, item.repo)?.id === project.id || item.id === workspace.id) : workspaces;
    const fold = (id: string) =>
        setFolded((set) => {
            const next = new Set(set);
            if (next.has(id)) next.delete(id);
            else next.add(id);
            foldedGroups = next;
            return next;
        });

    const [menu, setMenu] = useState<{ at: Point; label: string; items: MenuItem[] } | null>(null);
    const [look, setLook] = useState<{ id: string; at: Point } | null>(null);
    // A new group is named in place; Escape or an empty name takes it away again, with the workspace it was made for.
    const [renaming, setRenaming] = useState<{ id: string; before?: typeof grouping } | null>(null);
    const [undo, setUndo] = useState<{ text: string; detail: string; before: typeof grouping; key: number } | null>(null);
    const [drag, setDrag] = useState<Drag | null>(null);
    const [over, setOver] = useState<Over | null>(null);
    const closeMenu = useCallback(() => setMenu(null), []);
    const closeLook = useCallback(() => setLook(null), []);
    useEffect(() => {
        if (!undo) return;
        const id = window.setTimeout(() => setUndo(null), 7000);
        return () => window.clearTimeout(id);
    }, [undo]);

    const glyphOf = (group: WorkspaceGroup) => iconGlyphs[group.glyph] ?? Layers;
    const nameOf = (group: WorkspaceGroup) => group.name || "New group";
    const unfold = (key: string) =>
        setFolded((set) => {
            if (!set.has(key)) return set;
            const next = new Set(set);
            next.delete(key);
            foldedGroups = next;
            return next;
        });
    // A new workspace opens at once; its row comes into view, in its group when it was made from one.
    const [made, setMade] = useState<string | null>(null);
    useEffect(() => {
        if (made) document.querySelector(`[data-demo="ws-${CSS.escape(made)}"]`)?.scrollIntoView({ block: "nearest" });
    }, [made]);
    const newWorkspace = (repo: string, group: WorkspaceGroup | null) => {
        const id = createWorkspace(repo);
        if (group) moveToGroup(id, group.id);
        unfold(by === "status" ? "in-progress" : (group?.id ?? "none"));
        setHomeMode(false);
        setMade(id);
    };
    /** The repositories of the project in front (of every project when none is), by project. A pick makes the workspace. */
    const newWorkspaceMenu = (at: Point, group: WorkspaceGroup | null) => {
        const label = group ? `New workspace in ${nameOf(group)}` : "New workspace";
        if (menu?.label === label) return setMenu(null);
        const owners = (project ? [project] : projects.projects).map((owner) => ({ owner, repos: projects.repos.filter((repo) => repo.project === owner.id && repo.world) })).filter((entry) => entry.repos.length);
        const items: MenuItem[] = [];
        if (group || owners.length === 1) items.push({ kind: "label", text: group ? label : `New workspace in ${owners[0].owner.name}` });
        for (const { owner, repos } of owners) {
            if (owners.length > 1) items.push({ kind: "label", text: owner.name });
            for (const repo of repos) {
                const world = repo.world ?? "";
                const look = projectLook(world);
                items.push({ kind: "item", text: repo.title, icon: look.Icon, color: look.color, run: () => newWorkspace(world, group) });
            }
        }
        items.push({ kind: "line" }, { kind: "item", text: "Add a repository", icon: FolderPlus, run: () => openProject(project?.id) });
        setMenu({ at, label, items });
    };
    const newGroup = (workspaceID?: string) => {
        setMenu(null);
        const id = createGroup(workspaceID);
        setRenaming({ id, before: grouping });
    };
    const rowMenu = (id: string, at: Point) =>
        setMenu({
            at,
            label: "Move to group",
            items: [
                { kind: "label", text: "Move to group" },
                ...groups.map((group): MenuItem => ({ kind: "item", text: nameOf(group), icon: glyphOf(group), color: group.color, checked: of[id] === group.id, run: () => moveToGroup(id, group.id) })),
                { kind: "item", text: "No group", icon: CircleDashed, checked: !groups.some((group) => group.id === of[id]), run: () => moveToGroup(id, null) },
                { kind: "line" },
                { kind: "item", text: "New group with it", icon: Plus, run: () => newGroup(id) },
            ],
        });
    const groupMenu = (group: WorkspaceGroup, at: Point) => {
        if (menu?.label === `Options of ${nameOf(group)}`) return setMenu(null);
        const index = groups.findIndex((item) => item.id === group.id);
        const count = workspaces.filter((item) => of[item.id] === group.id).length;
        const items: MenuItem[] = [
            { kind: "item", text: "New workspace here", icon: Plus, run: () => newWorkspaceMenu(at, group) },
            { kind: "line" },
            { kind: "item", text: "Rename", icon: Pencil, run: () => setRenaming({ id: group.id }) },
            { kind: "item", text: "Icon and color", icon: glyphOf(group), color: group.color, run: () => setLook({ id: group.id, at }) },
            { kind: "line" },
        ];
        if (index > 0) items.push({ kind: "item", text: "Move up", icon: ArrowUp, run: () => reorderGroup(group.id, groups[index - 1].id) });
        if (index < groups.length - 1) items.push({ kind: "item", text: "Move down", icon: ArrowDown, run: () => reorderGroup(group.id, groups[index + 2]?.id ?? null) });
        if (groups.length > 1) items.push({ kind: "line" });
        items.push({
            kind: "item",
            text: "Delete group",
            icon: Trash2,
            danger: true,
            run: () => {
                const before = deleteGroup(group.id);
                const moved = count ? `${count} now in No group` : "";
                setUndo({ text: `Deleted “${nameOf(group)}”`, detail: moved, before, key: Date.now() });
            },
        });
        setMenu({ at, label: `Options of ${nameOf(group)}`, items });
    };
    const viewMenu = (event: React.MouseEvent<HTMLButtonElement>) => {
        const box = event.currentTarget.getBoundingClientRect();
        if (menu) return setMenu(null);
        setMenu({
            at: { x: box.left, y: box.bottom + 4 },
            label: "Group by",
            items: [
                { kind: "label", text: "Group by" },
                { kind: "item", text: "My groups", icon: Shapes, checked: by === "groups", run: () => setGroupBy("groups") },
                { kind: "item", text: "Status", icon: Rows3, checked: by === "status", run: () => setGroupBy("status") },
                { kind: "line" },
                { kind: "item", text: "New group", icon: Plus, run: () => newGroup() },
            ],
        });
    };

    // Drag and drop: a workspace onto a group (or No group), a group's heading above or below another.
    const canDrop = (key: string) => (drag?.kind === "ws" ? key !== "done" : drag?.kind === "group" ? key !== "done" && key !== drag.id : false);
    const dropZone = (key: string) => ({
        onDragOver: (event: React.DragEvent<HTMLElement>) => {
            if (!canDrop(key)) return;
            event.preventDefault();
            event.dataTransfer.dropEffect = "move";
            const box = event.currentTarget.getBoundingClientRect();
            const after = drag?.kind === "group" && key !== "none" && event.clientY > box.top + Math.min(box.height / 2, 26);
            if (over?.key !== key || over.after !== after) setOver({ key, after });
        },
        onDragLeave: (event: React.DragEvent<HTMLElement>) => {
            if (!event.currentTarget.contains(event.relatedTarget as Node)) setOver((now) => (now?.key === key ? null : now));
        },
        onDrop: (event: React.DragEvent<HTMLElement>) => {
            event.preventDefault();
            if (drag && canDrop(key)) {
                if (drag.kind === "ws") moveToGroup(drag.id, key === "none" ? null : key);
                else {
                    const index = groups.findIndex((group) => group.id === key);
                    const before = key === "none" ? null : over?.after ? (groups[index + 1]?.id ?? null) : key;
                    if (before !== drag.id) reorderGroup(drag.id, before);
                }
            }
            setDrag(null);
            setOver(null);
        },
    });
    const dropLook = (key: string): React.CSSProperties | undefined => {
        if (!drag || over?.key !== key) return undefined;
        if (drag.kind === "ws") return { background: `color-mix(in srgb, ${accent} 9%, transparent)`, boxShadow: `inset 0 0 0 1px color-mix(in srgb, ${accent} 50%, transparent)` };
        return { borderRadius: 0, boxShadow: `inset 0 ${over.after ? -2 : 2}px 0 0 ${accent}` };
    };
    const endDrag = () => {
        setDrag(null);
        setOver(null);
    };

    const row = (item: Workspace, marks: boolean) => {
        const current = item.id === workspace.id;
        // With Home in front, the workspace keeps a lighter mark: its tabs are still the ones open.
        const fill = current ? (homeShown ? "bg-[var(--tint)]" : "bg-[var(--press)]") : "";
        const group = groups.find((entry) => entry.id === of[item.id]);
        return (
            <button
                key={item.id}
                type="button"
                onClick={() => {
                    selectWorkspace(item.id);
                    setHomeMode(false);
                }}
                onContextMenu={(event) => {
                    event.preventDefault();
                    rowMenu(item.id, { x: event.clientX, y: event.clientY });
                }}
                draggable={by === "groups" && item.status !== "done"}
                onDragStart={(event) => {
                    event.dataTransfer.setData("text/plain", item.title);
                    event.dataTransfer.effectAllowed = "move";
                    leave();
                    setDrag({ kind: "ws", id: item.id });
                }}
                onDragEnd={endDrag}
                onPointerEnter={(event) => !drag && hoverRow(event.currentTarget)}
                data-demo={`ws-${item.id}`}
                aria-current={current ? "true" : undefined}
                title={`${item.title}, ${item.branch}${item.host !== "home" ? `, on ${hosts[item.host].name}` : ""}${group ? `, in ${nameOf(group)}` : ""}`}
                className={`group relative flex h-[30px] w-full items-center gap-2 rounded-lg px-2 text-left transition-[background-color,opacity] duration-150 active:bg-[var(--press)] ${fill} ${drag?.id === item.id ? "opacity-40" : ""}`}
            >
                <span className={`flex shrink-0 ${hoverGrow}`}>
                    <ProjectIcon repo={item.repo} state={agentOf(item.id)} />
                </span>
                <span className={`min-w-0 flex-1 text-[13.5px] font-medium transition-colors duration-150 ${current ? "text-[var(--text)]" : "text-[var(--soft)] group-hover:text-[var(--text)]"}`}>
                    <span className={`truncate ${hoverShrink}`}>{item.title}</span>
                </span>
                {item.host !== "home" ? <MacInitial host={item.host} /> : null}
                {/* Grouped by theme, the status moves onto the row: a pull request mark while it is in review. */}
                {marks && item.status === "in-review" ? (
                    <span role="img" aria-label={`In review${item.pr ? `, pull request ${item.pr}` : ""}`} title={`In review${item.pr ? `, #${item.pr}` : ""}`} className="flex shrink-0">
                        <GitPullRequest size={13} strokeWidth={stroke} style={{ color: p.mute }} aria-hidden />
                    </span>
                ) : null}
                <span className="shrink-0 whitespace-nowrap text-[11.5px] tabular-nums" style={{ color: p.faint }}>
                    +{compact(item.added)}
                    <span className="ml-1.5">
                        {"−"}
                        {compact(item.removed)}
                    </span>
                </span>
            </button>
        );
    };

    const section = (key: string, label: string, heading: React.ReactNode, rows: Workspace[], marks: boolean, empty?: string) => {
        const open = !folded.has(key);
        return (
            <section key={key} aria-label={label} data-demo={`group-${key}`} {...dropZone(key)} className="mt-3 rounded-lg transition-[background-color,box-shadow] duration-100" style={dropLook(key)}>
                {heading}
                {open && rows.length ? <div className="mt-px space-y-px">{rows.map((item) => row(item, marks))}</div> : null}
                {open && !rows.length && empty ? (
                    <p className="mx-1 mt-px flex h-[30px] items-center rounded-lg border border-dashed px-2.5 text-[12px]" style={{ borderColor: p.line, color: p.faint }}>
                        {empty}
                    </p>
                ) : null}
            </section>
        );
    };

    const active = shown.filter((item) => item.status !== "done");
    const byStatus = (rows: Workspace[]) => [...rows].sort((a, b) => statusRank[a.status] - statusRank[b.status]);
    const loose = byStatus(active.filter((item) => !groups.some((group) => group.id === of[item.id])));
    const done = shown.filter((item) => item.status === "done");
    const lookGroup = look ? groups.find((group) => group.id === look.id) : undefined;

    return (
        <div className="relative flex h-full flex-col">
            <div className="shrink-0 px-2 pt-2">
                <button
                    type="button"
                    onClick={() => {
                        setHomeMode(false);
                        openSearch();
                    }}
                    title="Search in every file of the branch"
                    className="flex h-8 w-full items-center gap-2 rounded-lg px-2.5 text-left text-[13px] shadow-[inset_0_0_0_1px_var(--theme-line)] transition-colors duration-150 hover:bg-[var(--press)]"
                    style={{ background: p.tint, color: p.mute }}
                >
                    <Search size={15} strokeWidth={stroke} className="shrink-0" />
                    <span className="min-w-0 flex-1 truncate">Search in the branch</span>
                    <span className="shrink-0 text-[11.5px]" style={{ color: p.faint }}>
                        {"⇧⌘F"}
                    </span>
                </button>
                <div className="mt-2 space-y-px">
                    <NavRow icon={House} label="Home" active={homeShown} onClick={openHome} />
                    <NavRow icon={Inbox} label="Needs you" active={false} onClick={openNeedsYou}>
                        {waiting ? (
                            <span className="flex h-[18px] min-w-[18px] items-center justify-center rounded-full px-1 text-[11px] font-semibold tabular-nums" style={{ background: p.apricot, color: "#20140A" }}>
                                {waiting}
                            </span>
                        ) : null}
                    </NavRow>
                    <NavRow
                        icon={Plus}
                        label="New workspace"
                        active={false}
                        menu
                        demo="sidebar-new-workspace"
                        onClick={(event) => {
                            const box = event.currentTarget.getBoundingClientRect();
                            newWorkspaceMenu({ x: box.left, y: box.bottom + 4 }, null);
                        }}
                    />
                </div>
                <div className="mt-3 flex h-[26px] items-center gap-0.5 pl-2 pr-0.5" data-demo="sidebar-groups-header">
                    <span className="min-w-0 flex-1 truncate text-[12px] font-medium" style={{ color: p.faint }}>
                        Workspaces
                    </span>
                    <IconButton icon={by === "groups" ? Shapes : Rows3} label={by === "groups" ? "Grouped by my groups. Change" : "Grouped by status. Change"} onClick={viewMenu} demo="sidebar-group-by" />
                </div>
            </div>
            <nav className="relative min-h-0 flex-1 overflow-y-auto px-2 pb-3" aria-label="Workspaces" data-demo="workspaces" onPointerLeave={leave}>
                <motion.div
                    aria-hidden
                    className="pointer-events-none absolute inset-x-2 top-0 rounded-lg"
                    style={{ background: p.tint }}
                    initial={false}
                    animate={{ y: hover.top, height: hover.height, opacity: hover.on ? 1 : 0 }}
                    transition={{ ...(hover.jump || reduce ? { duration: 0 } : { type: "spring", bounce: 0, duration: 0.25 }), opacity: { duration: reduce ? 0 : 0.15, ease: [0.2, 0, 0, 1] } }}
                />
                {by === "status"
                    ? statusGroups.map((group) => {
                          const rows = shown.filter((item) => item.status === group.id);
                          if (!rows.length && project) return null;
                          return section(group.id, group.label, <Heading label={group.label} count={rows.length} open={!folded.has(group.id)} fold={() => fold(group.id)} leave={leave} />, rows, false);
                      })
                    : null}
                {by === "groups" ? (
                    <>
                        {groups.map((group) => {
                            const rows = byStatus(active.filter((item) => of[item.id] === group.id));
                            const naming = renaming?.id === group.id;
                            if (!rows.length && project && !naming && drag?.kind !== "ws") return null;
                            return section(
                                group.id,
                                nameOf(group),
                                <Heading
                                    key={naming ? "naming" : "shown"}
                                    label={naming ? group.name : nameOf(group)}
                                    count={rows.length}
                                    open={!folded.has(group.id)}
                                    fold={() => fold(group.id)}
                                    leave={leave}
                                    icon={{ Icon: glyphOf(group), color: group.color }}
                                    menu={(at) => groupMenu(group, at)}
                                    add={(at) => newWorkspaceMenu(at, group)}
                                    drag={{ start: () => setDrag({ kind: "group", id: group.id }), end: endDrag }}
                                    rename={
                                        naming
                                            ? {
                                                  commit: (name) => {
                                                      const clean = name.trim();
                                                      if (clean) editGroup(group.id, { name: clean });
                                                      else if (renaming?.before) restore(renaming.before);
                                                      setRenaming(null);
                                                  },
                                                  cancel: () => {
                                                      if (renaming?.before) restore(renaming.before);
                                                      setRenaming(null);
                                                  },
                                              }
                                            : undefined
                                    }
                                />,
                                rows,
                                true,
                                drag?.kind === "ws" ? "Drop here" : "Drag a workspace here",
                            );
                        })}
                        <button
                            type="button"
                            onClick={() => newGroup()}
                            onPointerEnter={leave}
                            data-demo="group-new"
                            className="mt-2 flex h-[28px] w-full items-center gap-1.5 rounded-md px-2 text-left text-[12px] font-medium transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--soft)]"
                            style={{ color: p.faint }}
                        >
                            <Plus size={14} strokeWidth={stroke} className="shrink-0" aria-hidden />
                            New group
                        </button>
                        {loose.length || drag?.kind === "ws"
                            ? section("none", "No group", <Heading label="No group" count={loose.length} open={!folded.has("none")} fold={() => fold("none")} leave={leave} icon={{ Icon: CircleDashed, color: p.faint }} />, loose, true, "Drop here to take it out of its group")
                            : null}
                        {done.length ? section("done", "Done", <Heading label="Done" count={done.length} open={!folded.has("done")} fold={() => fold("done")} leave={leave} />, done, false) : null}
                    </>
                ) : null}
                {project && !shown.length ? (
                    <div className="px-2 pt-2 text-[13px] leading-[1.5]" style={{ color: p.mute }}>
                        No workspace in {project.name} yet.{" "}
                        <button type="button" onClick={() => openProject(project.id)} className="underline decoration-[color-mix(in_srgb,var(--theme-text)_30%,transparent)] underline-offset-[3px] hover:text-[var(--text)]">
                            Add a repository
                        </button>
                    </div>
                ) : null}
            </nav>
            <AnimatePresence>
                {undo ? (
                    <motion.div
                        key={undo.key}
                        role="status"
                        initial={{ opacity: 0, y: 6 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0, y: 6, transition: { duration: 0.1 } }}
                        transition={{ duration: 0.16, ease: [0.2, 0, 0, 1] }}
                        className="absolute inset-x-2 bottom-[54px] z-10 flex items-center gap-2 rounded-[10px] py-1.5 pl-3 pr-1.5 text-[12.5px]"
                        style={{ background: "var(--theme-menu, #2A2A29)", boxShadow: menuShadow, color: p.text }}
                    >
                        <span className="min-w-0 flex-1 leading-[17px]">
                            <span className="block truncate">{undo.text}</span>
                            {undo.detail ? (
                                <span className="block truncate text-[11.5px]" style={{ color: p.mute }}>
                                    {undo.detail}
                                </span>
                            ) : null}
                        </span>
                        <button
                            type="button"
                            onClick={() => {
                                restore(undo.before);
                                setUndo(null);
                            }}
                            className="flex h-7 shrink-0 items-center gap-1 rounded-md px-2 font-medium transition-colors duration-150 hover:bg-[var(--press)]"
                            style={{ color: p.text }}
                        >
                            <Undo2 size={14} strokeWidth={stroke} aria-hidden />
                            Undo
                        </button>
                    </motion.div>
                ) : null}
            </AnimatePresence>
            <div className="shrink-0 px-2 pb-2">
                <ProjectSwitcher />
            </div>
            <AnimatePresence>
                {menu ? <Menu key="menu" at={menu.at} label={menu.label} items={menu.items} close={closeMenu} /> : null}
                {lookGroup && look ? <GroupLook key="look" group={lookGroup} at={look.at} close={closeLook} /> : null}
            </AnimatePresence>
        </div>
    );
}
