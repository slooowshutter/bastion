"use client";

// The owner's projects (Lexenso, Blend AI, Personal) everywhere in the app: the store the Projects page edits, the
// project of a workspace (from its repository), the project in front (the Sidebar's switcher), the marks of a project
// and of a tool, the tools button of a chat's message box, and the way back to Dashboard → Projects. One store, so a
// tool connected or a repository moved on the Projects page shows at once in the Sidebar and in every chat.

import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Check, ChevronDown, ChevronRight, LayoutGrid, Plug } from "lucide-react";
import { organizations, workspaces, type ToolCall, type Workspace } from "./data";
import { useIde } from "./ide-state";
import { setDashboardPage } from "../dashboard";
import { setHomeMode } from "../variants/v11-home-mode";
import { and, brands, projects as seedProjects, repos as seedRepos, toolById, type BrandId, type Connection, type Project, type Repo, type ToolId } from "../dashboard/pages/projects.data";

export type { Connection, Project, Repo };

// The store --------------------------------------------------------------------------------------------------------

export type ProjectsState = { projects: Project[]; repos: Repo[]; chosen: string };
let state: ProjectsState = { projects: seedProjects, repos: seedRepos, chosen: seedProjects[0].id };
const listeners = new Set<() => void>();
const emit = () => listeners.forEach((listener) => listener());
const subscribe = (listener: () => void) => {
    listeners.add(listener);
    return () => listeners.delete(listener);
};

export function setProjects(change: (before: ProjectsState) => ProjectsState) {
    state = change(state);
    emit();
}
export const useProjects = () => useSyncExternalStore(subscribe, () => state, () => state);
export const changeProject = (id: string, change: (project: Project) => Project) => setProjects((before) => ({ ...before, projects: before.projects.map((project) => (project.id === id ? change(project) : project)) }));
export const changeTool = (id: string, tool: ToolId, change: (connection: Connection) => Connection) => changeProject(id, (project) => ({ ...project, tools: project.tools.map((connection) => (connection.tool === tool ? change(connection) : connection)) }));

/** The project of a workspace: the one its repository is in. A repository in no project gives none. */
export function projectOfRepo(s: ProjectsState, repo: string): Project | undefined {
    const id = s.repos.find((item) => item.world === repo)?.project;
    return id ? s.projects.find((project) => project.id === id) : undefined;
}
export const useProjectOf = (repo: string) => projectOfRepo(useProjects(), repo);

/** The project of a workspace, by its id: what an agent of the Dashboard carries. */
export const projectOfWorkspace = (s: ProjectsState, id: string | null | undefined) => projectOfRepo(s, workspaces.find((workspace) => workspace.id === id)?.repo ?? "");

/** The workspaces of a project, through its repositories. */
export const workspacesOf = (s: ProjectsState, id: string): Workspace[] => workspaces.filter((workspace) => projectOfRepo(s, workspace.repo)?.id === id);

/** How much of its Claude account's 5-hour window a project has used: the account is shared with the organization that has it. */
export const usageOf = (project: Project) => organizations.find((org) => org.account === project.account)?.usage;

// The project in front: the Sidebar's switcher. "all", or a project's id; kept in localStorage.

const SCOPE_KEY = "testing-ui.project-scope";
let scope: string | null = null;
const readScope = () => {
    if (scope !== null) return scope;
    scope = (typeof window === "undefined" ? null : window.localStorage.getItem(SCOPE_KEY)) ?? "all";
    return scope;
};
export function setScope(id: string) {
    scope = id;
    window.localStorage.setItem(SCOPE_KEY, id);
    emit();
}
/** The project in front, or null for every project. A project that is gone (made on another visit) counts as every project. */
export function useScope(): Project | null {
    const s = useProjects();
    const id = useSyncExternalStore(subscribe, readScope, () => "all");
    return s.projects.find((project) => project.id === id) ?? null;
}

/** Dashboard → Projects, on that project. */
export function openProject(id?: string) {
    if (id) setProjects((before) => ({ ...before, chosen: id }));
    setDashboardPage("projects");
    setHomeMode(true);
}

// Marks ------------------------------------------------------------------------------------------------------------

/** A brand's mark, in the brand's color or, for a black mark, in the text's. On a quiet tile, or `bare` in a line of text. */
export function BrandMark({ id, size = 32, bare = false }: { id: BrandId | string; size?: number; bare?: boolean }) {
    const brand = brands[id as BrandId];
    if (!brand) return null;
    const glyph = (
        <svg viewBox="0 0 24 24" width={bare ? size : Math.round(size * 0.53)} height={bare ? size : Math.round(size * 0.53)} aria-hidden className="shrink-0" style={{ fill: brand.color ?? "var(--theme-text)" }}>
            <path d={brand.d} />
        </svg>
    );
    if (bare) return glyph;
    return (
        <span aria-hidden className="flex shrink-0 items-center justify-center" style={{ width: size, height: size, borderRadius: size >= 28 ? 8 : 5, background: "color-mix(in srgb, var(--theme-text) 7%, transparent)" }}>
            {glyph}
        </span>
    );
}

/** A project's mark: its first letter on its color. */
export function ProjectMark({ project, size }: { project: Pick<Project, "name" | "color">; size: number }) {
    return (
        <span aria-hidden className="flex shrink-0 items-center justify-center font-semibold" style={{ width: size, height: size, borderRadius: size > 32 ? 10 : size > 20 ? 6 : 4, background: project.color, color: "#1B1B1A", fontSize: Math.round(size * 0.48), lineHeight: 1 }}>
            {project.name.charAt(0).toUpperCase()}
        </span>
    );
}

/** Closes a popover on a click outside it and on Escape. */
function useClose(open: boolean, close: () => void) {
    const box = useRef<HTMLSpanElement>(null);
    useEffect(() => {
        if (!open) return;
        const onPointer = (event: PointerEvent) => {
            if (box.current && !box.current.contains(event.target as Node)) close();
        };
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape") close();
        };
        window.addEventListener("pointerdown", onPointer, true);
        window.addEventListener("keydown", onKey);
        return () => {
            window.removeEventListener("pointerdown", onPointer, true);
            window.removeEventListener("keydown", onKey);
        };
    }, [open, close]);
    return box;
}

/**
 * The project in front, as a filter at the top of a page (Agents, Needs you): the same choice as the Sidebar's
 * switcher, so picking Lexenso here shows Lexenso's workspaces there too.
 */
export function ProjectPicker({ align = "right" }: { align?: "left" | "right" }) {
    const s = useProjects();
    const project = useScope();
    const [open, setOpen] = useState(false);
    const reduce = useReducedMotion();
    const box = useClose(open, () => setOpen(false));
    const pick = (id: string) => {
        setScope(id);
        setOpen(false);
    };
    const row = "flex h-8 w-full items-center gap-2.5 rounded-[6px] px-2 text-left text-[13.5px] transition-colors duration-100 hover:bg-[var(--theme-tint)]";
    return (
        <span ref={box} className="relative flex shrink-0">
            <button
                type="button"
                data-demo="project-picker"
                aria-haspopup="menu"
                aria-expanded={open}
                aria-label={`Project: ${project ? project.name : "All projects"}`}
                onClick={() => setOpen(!open)}
                className={`flex h-7 items-center gap-1.5 rounded-[6px] pl-1.5 pr-1.5 text-[13px] transition-colors duration-100 hover:bg-[var(--theme-tint)] ${open ? "bg-[var(--theme-press)]" : ""}`}
                style={{ color: "var(--theme-text)", boxShadow: "inset 0 0 0 1px var(--theme-line)" }}
            >
                {project ? <ProjectMark project={project} size={16} /> : <LayoutGrid size={14} strokeWidth={1.75} style={{ color: "var(--theme-soft)" }} aria-hidden />}
                {project ? project.name : "All projects"}
                <ChevronDown size={13} strokeWidth={1.75} style={{ color: "var(--theme-faint)" }} aria-hidden />
            </button>
            <AnimatePresence>
                {open ? (
                    <motion.div
                        role="menu"
                        aria-label="Projects"
                        initial={{ opacity: 0, y: reduce ? 0 : -4 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0, transition: { duration: reduce ? 0 : 0.1 } }}
                        transition={{ duration: reduce ? 0 : 0.14, ease: [0.2, 0, 0, 1] }}
                        className={`absolute top-[calc(100%+6px)] z-50 w-[232px] rounded-[10px] p-1 ${align === "right" ? "right-0" : "left-0"}`}
                        style={{ background: "var(--theme-menu, var(--theme-raised))", boxShadow: "inset 0 0 0 1px color-mix(in srgb, var(--theme-text) 14%, transparent)", color: "var(--theme-text)" }}
                    >
                        <button type="button" role="menuitemradio" aria-checked={!project} onClick={() => pick("all")} className={row}>
                            <span className="flex size-[18px] items-center justify-center" style={{ color: "var(--theme-soft)" }}>
                                <LayoutGrid size={14} strokeWidth={1.75} aria-hidden />
                            </span>
                            <span className="min-w-0 flex-1 truncate">All projects</span>
                            <span className="flex w-4 justify-center">{project ? null : <Check size={14} strokeWidth={2} aria-hidden />}</span>
                        </button>
                        {s.projects.map((item) => (
                            <button key={item.id} type="button" role="menuitemradio" aria-checked={project?.id === item.id} onClick={() => pick(item.id)} className={row}>
                                <ProjectMark project={item} size={18} />
                                <span className="min-w-0 flex-1 truncate">{item.name}</span>
                                <span className="flex w-4 justify-center">{project?.id === item.id ? <Check size={14} strokeWidth={2} aria-hidden /> : null}</span>
                            </button>
                        ))}
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </span>
    );
}

/** A project's name with its mark, in a line of text. */
export function ProjectName({ project, size = 14, className = "" }: { project: Pick<Project, "name" | "color">; size?: number; className?: string }) {
    return (
        <span className={`inline-flex min-w-0 items-center gap-1.5 ${className}`}>
            <ProjectMark project={project} size={size} />
            <span className="truncate">{project.name}</span>
        </span>
    );
}

// A chat's tools ---------------------------------------------------------------------------------------------------

/**
 * The button of a chat's message box that says which tools its agent has: the marks of its project's tools. It opens,
 * above itself, the list of them with what each may see and do, and the way to Dashboard → Projects. Flat: a fill and
 * a line, no shadow.
 */
export function ProjectToolsButton({ repo, size = "classic" }: { repo: string; size?: "classic" | "notion" }) {
    const s = useProjects();
    const project = projectOfRepo(s, repo);
    const [open, setOpen] = useState(false);
    const reduce = useReducedMotion();
    const box = useRef<HTMLSpanElement>(null);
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

    const tools = project?.tools ?? [];
    const expired = tools.filter((connection) => connection.expired);
    const others = s.projects.filter((item) => item.id !== project?.id).map((item) => `${item.name}'s`);
    const text = size === "notion" ? "text-[13px]" : "text-[12.5px]";
    const names = tools.map((connection) => toolById.get(connection.tool)?.name ?? connection.tool);
    const label = !project ? "This workspace is in no project, so its agent has no tools" : tools.length ? `Tools of ${project.name}: ${and(names)}` : `${project.name} has no tool yet`;
    const go = () => {
        setOpen(false);
        openProject(project?.id);
    };

    return (
        <span ref={box} className="relative flex shrink-0">
            <button
                type="button"
                data-demo="chat-project-tools"
                aria-haspopup="dialog"
                aria-expanded={open}
                aria-label={label}
                title={label}
                onClick={() => setOpen(!open)}
                className={`flex h-7 shrink-0 items-center gap-1.5 rounded-[7px] px-1.5 ${text} transition-colors duration-100 hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)] ${open ? "bg-[var(--theme-press)] text-[var(--theme-text)]" : "text-[var(--theme-soft)]"}`}
            >
                {tools.length ? (
                    <span className="flex items-center">
                        {tools.slice(0, 3).map((connection, index) => (
                            <span key={connection.tool} className="flex size-[18px] items-center justify-center rounded-[5px]" style={{ marginLeft: index ? -4 : 0, background: "var(--theme-raised)", boxShadow: "0 0 0 1.5px var(--theme-raised)" }}>
                                <span className="flex size-[18px] items-center justify-center rounded-[5px]" style={{ background: "color-mix(in srgb, var(--theme-text) 9%, transparent)" }}>
                                    <BrandMark id={connection.tool} size={11} bare />
                                </span>
                            </span>
                        ))}
                    </span>
                ) : (
                    <Plug size={14} strokeWidth={1.75} aria-hidden />
                )}
                <span className="whitespace-nowrap">{!project ? "No project" : tools.length ? `${tools.length} ${tools.length === 1 ? "tool" : "tools"}` : "No tools"}</span>
                {expired.length ? <span aria-hidden className="size-[6px] shrink-0 rounded-full" style={{ background: "#E99A5C" }} /> : null}
            </button>
            <AnimatePresence>
                {open ? (
                    <motion.div
                        role="dialog"
                        aria-label={project ? `Tools of ${project.name}` : "No project"}
                        initial={{ opacity: 0, y: reduce ? 0 : 4 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0, transition: { duration: reduce ? 0 : 0.1 } }}
                        transition={{ duration: reduce ? 0 : 0.14, ease: [0.2, 0, 0, 1] }}
                        className="absolute bottom-[calc(100%+8px)] left-0 z-50 w-[340px] rounded-[10px] p-1.5 text-[13px]"
                        style={{ background: "var(--theme-menu, var(--theme-raised))", boxShadow: "inset 0 0 0 1px color-mix(in srgb, var(--theme-text) 14%, transparent)", color: "var(--theme-text)" }}
                    >
                        {project ? (
                            <>
                                <div className="flex items-center gap-2 px-2 pb-1 pt-1.5">
                                    <ProjectMark project={project} size={18} />
                                    <span className="min-w-0 flex-1 truncate font-medium">{project.name}</span>
                                    <button type="button" onClick={go} className="flex h-6 shrink-0 items-center gap-0.5 rounded-[5px] pl-1.5 pr-1 text-[12.5px] transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: "var(--theme-soft)" }}>
                                        Manage
                                        <ChevronRight size={13} strokeWidth={1.75} aria-hidden />
                                    </button>
                                </div>
                                <p className="px-2 pb-2 text-[12.5px] leading-[1.45]" style={{ color: "var(--theme-soft)" }}>
                                    {tools.length ? `This chat's agent has ${project.name}'s tools, and only these.` : `${project.name} has no tool yet, so this chat's agent has none.`} {others.length ? `${and(others)} never reach it.` : ""}
                                </p>
                                {tools.length ? (
                                    <ul className="pt-1" style={{ boxShadow: "inset 0 1px 0 var(--theme-line)" }}>
                                        {tools.map((connection) => {
                                            const tool = toolById.get(connection.tool);
                                            return (
                                                <li key={connection.tool} className="flex items-center gap-2.5 rounded-[6px] px-2 py-1.5">
                                                    <BrandMark id={connection.tool} size={26} />
                                                    <span className="min-w-0 flex-1">
                                                        <span className="block truncate">{tool?.name}</span>
                                                        <span className="block truncate text-[12px]" style={{ color: "var(--theme-soft)" }}>
                                                            Sees {and(connection.sees)}
                                                        </span>
                                                    </span>
                                                    {connection.expired ? (
                                                        <button type="button" onClick={go} className="shrink-0 rounded-[5px] px-1.5 py-0.5 text-[12px] transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: "#E99A5C" }}>
                                                            Sign in again
                                                        </button>
                                                    ) : (
                                                        <span className="shrink-0 text-[12px]" style={{ color: "var(--theme-faint)" }}>
                                                            {connection.write ? "Read and write" : "Read only"}
                                                        </span>
                                                    )}
                                                </li>
                                            );
                                        })}
                                    </ul>
                                ) : (
                                    <button type="button" onClick={go} className="mx-2 mb-1.5 flex h-7 items-center rounded-[6px] px-2.5 text-[12.5px] transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ boxShadow: "inset 0 0 0 1px var(--theme-line)" }}>
                                        Add a tool to {project.name}
                                    </button>
                                )}
                            </>
                        ) : (
                            <div className="px-2 py-1.5">
                                <p className="text-[12.5px] leading-[1.45]" style={{ color: "var(--theme-soft)" }}>
                                    This workspace&apos;s repository is in no project, so its agent has no tools. Put it in a project to give it that project&apos;s Jira, Notion or Slack.
                                </p>
                                <button type="button" onClick={go} className="mt-2.5 flex h-7 items-center rounded-[6px] px-2.5 text-[12.5px] transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ boxShadow: "inset 0 0 0 1px var(--theme-line)" }}>
                                    Choose a project
                                </button>
                            </div>
                        )}
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </span>
    );
}

// A call through a project's tool, in a chat ---------------------------------------------------------------------

type AppCall = Extract<ToolCall, { kind: "app" }>;

/** What the call reached, after the tool's mark: "VOX-209 Pick the call architecture". */
export function AppCallTarget({ call, className = "" }: { call: AppCall; className?: string }) {
    return (
        <span className={`flex min-w-0 items-center gap-1.5 ${className}`} style={{ color: "var(--theme-text)" }}>
            <BrandMark id={call.tool} size={13} bare />
            <span className="truncate">{call.target}</span>
        </span>
    );
}

/** Where the call went: the tool, and the project it belongs to, so the owner sees it is that project's Jira. */
export function AppCallSource({ call }: { call: AppCall }) {
    const { workspace } = useIde();
    const project = useProjectOf(workspace.repo);
    const name = toolById.get(call.tool as ToolId)?.name ?? call.tool;
    return (
        <span className="flex items-center gap-1.5" title={project ? `${project.name}'s ${name}` : name}>
            {call.result ? <span>{call.result},</span> : null}
            {project ? <ProjectMark project={project} size={13} /> : null}
            <span>{project ? `${project.name}'s ${name}` : name}</span>
        </span>
    );
}
