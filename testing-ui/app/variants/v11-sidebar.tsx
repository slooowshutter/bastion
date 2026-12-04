"use client";

// The Sidebar tab of the dock, drawn as Notion draws its sidebar: a search, Home and what needs you, then every
// workspace by status with the icon of its project, the agent's state on that icon's corner, the Mac when it is not
// Home Mac, and the lines it changed. It takes every color from the theme in front, so each theme dresses it.
// The panel keeps the id "workspaces" (the landing page and the onboarding tour point at it); only its title says Sidebar.

import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import {
    AudioLines,
    Blend,
    BookOpen,
    Bot,
    Check,
    ChevronsUpDown,
    Box,
    Brain,
    Camera,
    Castle,
    ChevronDown,
    Cloud,
    Code,
    Cpu,
    Database,
    Dumbbell,
    FileText,
    Flame,
    Gamepad2,
    Gauge,
    Globe,
    Heart,
    House,
    Inbox,
    LayoutGrid,
    Layers,
    Leaf,
    Map,
    Music,
    Palette,
    Plus,
    Rocket,
    Search,
    ShoppingCart,
    Smartphone,
    Star,
    Terminal,
    Trophy,
    Zap,
    type LucideIcon,
} from "lucide-react";
import { agentStateLabels, hosts, statusGroups, workspaces, type AgentState, type HostId } from "../shared/data";
import { ProjectMark, openProject, projectOfRepo, setScope, usageOf, useProjects, useScope, workspacesOf } from "../shared/project-tools";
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

function NavRow({ icon: Icon, label, active, onClick, children }: { icon: LucideIcon; label: string; active: boolean; onClick: () => void; children?: React.ReactNode }) {
    return (
        <button
            type="button"
            onClick={onClick}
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

/** Home and Needs you turn on Home, the whole window right of the Sidebar; a workspace turns it off and shows its tabs. */
export function SidebarPanel() {
    const { workspace, selectWorkspace, agentOf, openSearch } = useIde();
    const homeShown = useHomeMode();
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

    return (
        <div className="flex h-full flex-col">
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
                </div>
            </div>
            <nav className="relative mt-3 min-h-0 flex-1 overflow-y-auto px-2 pb-3" aria-label="Workspaces" data-demo="workspaces" onPointerLeave={leave}>
                <motion.div
                    aria-hidden
                    className="pointer-events-none absolute inset-x-2 top-0 rounded-lg"
                    style={{ background: p.tint }}
                    initial={false}
                    animate={{ y: hover.top, height: hover.height, opacity: hover.on ? 1 : 0 }}
                    transition={{ ...(hover.jump || reduce ? { duration: 0 } : { type: "spring", bounce: 0, duration: 0.25 }), opacity: { duration: reduce ? 0 : 0.15, ease: [0.2, 0, 0, 1] } }}
                />
                {statusGroups.map((group) => {
                    const rows = shown.filter((item) => item.status === group.id);
                    if (!rows.length && project) return null;
                    const open = !folded.has(group.id);
                    return (
                        <section key={group.id} className="mt-3 first:mt-0">
                            <button type="button" onClick={() => fold(group.id)} onPointerEnter={leave} aria-expanded={open} className="group relative flex h-[26px] w-full items-center gap-1.5 rounded-md px-2 text-left text-[12px] font-medium transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: p.mute }}>
                                {group.label}
                                <span className="tabular-nums" style={{ color: p.faint }}>
                                    {rows.length}
                                </span>
                                <ChevronDown size={13} strokeWidth={2} className={`transition-[transform,opacity] duration-150 ${open ? "opacity-0 group-hover:opacity-100 group-focus-visible:opacity-100" : "-rotate-90"}`} />
                            </button>
                            {open ? (
                                <div className="mt-px space-y-px">
                                    {rows.map((row) => {
                                        const current = row.id === workspace.id;
                                        // With Home in front, the workspace keeps a lighter mark: its tabs are still the ones open.
                                        const fill = current ? (homeShown ? "bg-[var(--tint)]" : "bg-[var(--press)]") : "";
                                        return (
                                            <button
                                                key={row.id}
                                                type="button"
                                                onClick={() => {
                                                    selectWorkspace(row.id);
                                                    setHomeMode(false);
                                                }}
                                                onPointerEnter={(event) => hoverRow(event.currentTarget)}
                                                data-demo={`ws-${row.id}`}
                                                aria-current={current ? "true" : undefined}
                                                title={`${row.title}, ${row.branch}${row.host !== "home" ? `, on ${hosts[row.host].name}` : ""}`}
                                                className={`group relative flex h-[30px] w-full items-center gap-2 rounded-lg px-2 text-left transition-colors duration-150 active:bg-[var(--press)] ${fill}`}
                                            >
                                                <span className={`flex shrink-0 ${hoverGrow}`}>
                                                    <ProjectIcon repo={row.repo} state={agentOf(row.id)} />
                                                </span>
                                                <span className={`min-w-0 flex-1 text-[13.5px] font-medium transition-colors duration-150 ${current ? "text-[var(--text)]" : "text-[var(--soft)] group-hover:text-[var(--text)]"}`}>
                                                    <span className={`truncate ${hoverShrink}`}>{row.title}</span>
                                                </span>
                                                {row.host !== "home" ? <MacInitial host={row.host} /> : null}
                                                <span className="shrink-0 whitespace-nowrap text-[11.5px] tabular-nums" style={{ color: p.faint }}>
                                                    +{compact(row.added)}
                                                    <span className="ml-1.5">
                                                        {"−"}
                                                        {compact(row.removed)}
                                                    </span>
                                                </span>
                                            </button>
                                        );
                                    })}
                                </div>
                            ) : null}
                        </section>
                    );
                })}
                {project && !shown.length ? (
                    <div className="px-2 pt-2 text-[13px] leading-[1.5]" style={{ color: p.mute }}>
                        No workspace in {project.name} yet.{" "}
                        <button type="button" onClick={() => openProject(project.id)} className="underline decoration-[color-mix(in_srgb,var(--theme-text)_30%,transparent)] underline-offset-[3px] hover:text-[var(--text)]">
                            Add a repository
                        </button>
                    </div>
                ) : null}
            </nav>
            <div className="shrink-0 px-2 pb-2">
                <ProjectSwitcher />
            </div>
        </div>
    );
}
