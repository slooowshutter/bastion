"use client";

// Projects: Lexenso, Blend AI, Personal. Each project owns its repositories (a repository is in one project at most)
// and its tools: Jira, Notion, Slack and the others are connected to one project, with the account and the part of
// it (Jira projects, Notion pages, Slack channels) that this project uses. The agents of a project's workspaces see
// those and nothing else. Made-up connections (projects.data.ts); a sign in waits a moment and calls nothing.

import { useEffect, useRef, useState, type ReactNode } from "react";
import { createPortal } from "react-dom";
import { useReducedMotion, motion } from "framer-motion";
import { ArrowLeft, Check, FolderGit2, Plug, Plus, Search, Unplug, X } from "lucide-react";
import { Menu, MenuItem, MenuLabel, hues, say } from "../../data-area/kit";
import { hosts, workspaces } from "../../shared/data";
import { Button, Callout, Caret, Fold, Page as NotionPage, Segmented, Spinner, Status, Tag, ease, mono, n, stroke, tones } from "../../notion-layout/notion";
import { BrandMark, ProjectMark, changeProject, changeTool, setProjects, useProjects, type ProjectsState } from "../../shared/project-tools";
import { and, optionsOf, placeOf, toolById, tools, type Connection, type Project, type Repo, type Tool, type ToolId } from "./projects.data";

type State = ProjectsState;
const set = setProjects;

const toolOf = (id: ToolId) => toolById.get(id) as Tool;
const spacesOf = (repo: Repo) => workspaces.filter((workspace) => repo.world && workspace.repo === repo.world);
const plural = (count: number, one: string, many = `${one}s`) => `${count} ${count === 1 ? one : many}`;
const lower = (text: string) => text.charAt(0).toLowerCase() + text.slice(1);
const line = `inset 0 -1px 0 ${n.line}`;
const hover = "hover:bg-[var(--theme-tint)]";
const focus = "outline-none focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-[var(--theme-accent)]";

function SectionTitle({ children, count, action }: { children: ReactNode; count: number; action: ReactNode }) {
    return (
        <div className="flex items-center gap-3 pb-2">
            <h3 className="flex items-baseline gap-2 text-[16px] font-semibold tracking-[-0.01em]" style={{ color: n.text }}>
                {children}
                <span className="text-[14px] font-normal tabular-nums" style={{ color: n.faint }}>
                    {count}
                </span>
            </h3>
            <div className="ml-auto">{action}</div>
        </div>
    );
}

// The list of projects ------------------------------------------------------------------------------------------

function ProjectList({ s }: { s: State }) {
    const [naming, setNaming] = useState(false);
    const [name, setName] = useState("");
    const make = () => {
        const clean = name.trim();
        if (!clean) return setNaming(false);
        if (s.projects.some((project) => project.name.toLowerCase() === clean.toLowerCase())) return say(`There is already a project called ${clean}.`);
        const handle = clean.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "project";
        const id = `${handle}-${s.projects.length}`;
        set((before) => ({ ...before, chosen: id, projects: [...before.projects, { id, name: clean, color: hues[before.projects.length % hues.length], handle, who: `Marc at ${clean}`, host: "home", account: "Claude account b", tools: [] }] }));
        setName("");
        setNaming(false);
        say(`${clean} is made. Add its repositories, then its tools.`);
    };
    return (
        <nav aria-label="Projects" data-demo="projects-list" className="-mx-1 flex gap-1 overflow-x-auto pb-1 [scrollbar-width:none] @[900px]:sticky @[900px]:top-0 @[900px]:mx-0 @[900px]:flex-col @[900px]:self-start @[900px]:overflow-visible">
            {s.projects.map((project) => {
                const on = project.id === s.chosen;
                const repoCount = s.repos.filter((repo) => repo.project === project.id).length;
                const expired = project.tools.filter((connection) => connection.expired).length;
                return (
                    <button
                        key={project.id}
                        type="button"
                        aria-current={on ? "page" : undefined}
                        onClick={() => set((before) => ({ ...before, chosen: project.id }))}
                        className={`flex min-w-[196px] shrink-0 items-center gap-2.5 rounded-[7px] px-2 py-1.5 text-left transition-colors duration-100 ${on ? "" : hover} ${focus}`}
                        style={{ background: on ? n.press : undefined }}
                    >
                        <ProjectMark project={project} size={30} />
                        <span className="min-w-0 flex-1">
                            <span className="block truncate text-[14px] font-medium" style={{ color: n.text }}>
                                {project.name}
                            </span>
                            <span className="block truncate text-[12.5px]" style={{ color: n.soft }}>
                                {repoCount || project.tools.length ? `${plural(repoCount, "repository", "repositories")}, ${plural(project.tools.length, "tool")}` : "Nothing in it yet"}
                            </span>
                        </span>
                        {expired ? <span role="img" aria-label={`${plural(expired, "tool")} to sign in again`} title={`${plural(expired, "tool")} to sign in again`} className="size-[7px] shrink-0 rounded-full" style={{ background: tones.orange.dot }} /> : null}
                    </button>
                );
            })}
            {naming ? (
                <form
                    className="flex min-w-[196px] shrink-0 items-center gap-2.5 rounded-[7px] px-2 py-1.5"
                    style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}
                    onSubmit={(event) => {
                        event.preventDefault();
                        make();
                    }}
                >
                    <span aria-hidden className="flex size-[30px] shrink-0 items-center justify-center rounded-[7px]" style={{ background: n.tint, color: n.soft }}>
                        <Plus size={15} strokeWidth={stroke} />
                    </span>
                    <input
                        autoFocus
                        value={name}
                        onChange={(event) => setName(event.target.value)}
                        onBlur={make}
                        onKeyDown={(event) => {
                            if (event.key !== "Escape") return;
                            setName("");
                            setNaming(false);
                        }}
                        placeholder="Name of the project"
                        aria-label="Name of the new project"
                        className="h-8 min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[var(--theme-faint)]"
                        style={{ color: n.text }}
                    />
                </form>
            ) : (
                <button type="button" onClick={() => setNaming(true)} className={`flex min-w-[160px] shrink-0 items-center gap-2.5 rounded-[7px] px-2 py-1.5 text-left text-[14px] transition-colors duration-100 ${hover} ${focus}`} style={{ color: n.soft }}>
                    <span aria-hidden className="flex size-[30px] shrink-0 items-center justify-center rounded-[7px]" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                        <Plus size={15} strokeWidth={stroke} />
                    </span>
                    New project
                </button>
            )}
        </nav>
    );
}

// Repositories --------------------------------------------------------------------------------------------------

function AddRepo({ project, s }: { project: Project; s: State }) {
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const free = s.repos.filter((repo) => !repo.project);
    const taken = s.repos.filter((repo) => repo.project && repo.project !== project.id);
    const nameOf = (id: string | null) => s.projects.find((item) => item.id === id)?.name ?? "";
    const take = (repo: Repo) => {
        setAnchor(null);
        const from = repo.project;
        set((before) => ({ ...before, repos: before.repos.map((item) => (item === repo ? { ...item, project: project.id } : item)) }));
        const spaces = spacesOf(repo).length;
        say(from ? `${repo.owner}/${repo.name} moves from ${nameOf(from)} to ${project.name}${spaces ? `, with its ${plural(spaces, "workspace")}` : ""}.` : `${repo.owner}/${repo.name} is in ${project.name} now.`);
    };
    return (
        <>
            <Button small icon={Plus} aria-haspopup="menu" aria-expanded={anchor !== null} onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())}>
                Add repository
            </Button>
            {anchor ? (
                <Menu anchor={anchor} onClose={() => setAnchor(null)} width={320} align="right">
                    {free.length ? <MenuLabel>On GitHub, in no project</MenuLabel> : null}
                    {free.map((repo) => (
                        <MenuItem key={`${repo.owner}/${repo.name}`} onClick={() => take(repo)}>
                            {repo.owner}/{repo.name}
                        </MenuItem>
                    ))}
                    {taken.length ? <MenuLabel>In another project, it moves here</MenuLabel> : null}
                    {taken.map((repo) => (
                        <MenuItem key={`${repo.owner}/${repo.name}`} onClick={() => take(repo)} hint={nameOf(repo.project)}>
                            {repo.owner}/{repo.name}
                        </MenuItem>
                    ))}
                </Menu>
            ) : null}
        </>
    );
}

function Repos({ project, s }: { project: Project; s: State }) {
    const mine = s.repos.filter((repo) => repo.project === project.id);
    const drop = (repo: Repo) => {
        set((before) => ({ ...before, repos: before.repos.map((item) => (item === repo ? { ...item, project: null } : item)) }));
        say(`${repo.owner}/${repo.name} is out of ${project.name}. Its agents no longer see ${project.name}'s tools.`);
    };
    return (
        <section data-demo="projects-repos" aria-label="Repositories" className="mt-8">
            <SectionTitle count={mine.length} action={<AddRepo project={project} s={s} />}>
                Repositories
            </SectionTitle>
            {mine.length ? (
                <ul style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                    {mine.map((repo) => {
                        const spaces = spacesOf(repo);
                        return (
                            <li key={`${repo.owner}/${repo.name}`} className="group flex min-h-[52px] items-center gap-3 px-1 py-2" style={{ boxShadow: line }}>
                                <BrandMark id="github" size={32} />
                                <span className="min-w-0 flex-1">
                                    <span className={`block truncate text-[14px] ${mono}`} style={{ color: n.text }}>
                                        <span style={{ color: n.soft }}>{repo.owner}/</span>
                                        {repo.name}
                                    </span>
                                    <span className="block truncate text-[13px]" style={{ color: n.soft }}>
                                        {spaces.length ? `${plural(spaces.length, "workspace")}: ${and(spaces.map((workspace) => workspace.title))}` : "No workspace yet"}
                                    </span>
                                </span>
                                <button
                                    type="button"
                                    aria-label={`Take ${repo.owner}/${repo.name} out of ${project.name}`}
                                    title={`Take it out of ${project.name}`}
                                    onClick={() => drop(repo)}
                                    className={`flex size-7 shrink-0 items-center justify-center rounded-[6px] opacity-0 transition-opacity duration-100 group-hover:opacity-100 focus-visible:opacity-100 ${hover} ${focus}`}
                                    style={{ color: n.soft }}
                                >
                                    <X size={15} strokeWidth={stroke} aria-hidden />
                                </button>
                            </li>
                        );
                    })}
                </ul>
            ) : (
                <Callout icon={<FolderGit2 size={17} strokeWidth={stroke} />}>No repository yet. Add one from GitHub: the workspaces made from it belong to {project.name}, and their agents use its tools.</Callout>
            )}
        </section>
    );
}

// Tools ---------------------------------------------------------------------------------------------------------

/** What a project picks from a tool: one chip for each, a check in front of the ones it sees. */
function Picks({ all, sees, onChange, label }: { all: string[]; sees: string[]; onChange: (next: string[]) => void; label: string }) {
    return (
        <div role="group" aria-label={label} className="flex flex-wrap gap-1.5">
            {all.map((option) => {
                const on = sees.includes(option);
                const last = on && sees.length === 1;
                return (
                    <label
                        key={option}
                        title={last ? "It sees one at least. Disconnect it to see nothing." : undefined}
                        className={`inline-flex h-7 items-center gap-1.5 rounded-[6px] pl-2 pr-2.5 text-[13px] transition-colors duration-100 has-[:focus-visible]:outline-2 has-[:focus-visible]:outline-[var(--theme-accent)] ${last ? "" : `cursor-pointer ${on ? "" : hover}`}`}
                        style={{ background: on ? n.press : undefined, boxShadow: on ? undefined : `inset 0 0 0 1px ${n.line}`, color: on ? n.text : n.soft }}
                    >
                        <input type="checkbox" checked={on} disabled={last} onChange={() => onChange(on ? sees.filter((item) => item !== option) : all.filter((item) => item === option || sees.includes(item)))} className="sr-only" />
                        <span aria-hidden className="flex size-3.5 items-center justify-center rounded-[4px]" style={{ background: on ? n.accent : undefined, boxShadow: on ? undefined : `inset 0 0 0 1.5px ${n.faint}` }}>
                            {on ? <Check size={11} strokeWidth={3} style={{ color: "var(--theme-window)" }} /> : null}
                        </span>
                        {option}
                    </label>
                );
            })}
        </div>
    );
}

function Fact({ label, children }: { label: string; children: ReactNode }) {
    return (
        <div className="contents">
            <dt className="pt-[3px]" style={{ color: n.soft }}>
                {label}
            </dt>
            <dd className="min-w-0" style={{ color: n.text }}>
                {children}
            </dd>
        </div>
    );
}

function ToolRow({ project, connection, others, open, toggle }: { project: Project; connection: Connection; others: Project[]; open: boolean; toggle: () => void }) {
    const tool = toolOf(connection.tool);
    const [signing, setSigning] = useState(false);
    const timer = useRef(0);
    useEffect(() => () => window.clearTimeout(timer.current), []);
    const elsewhere = others.flatMap((other) => other.tools.filter((item) => item.tool === connection.tool).map((item) => ({ project: other, same: item.who === connection.who })));
    const signIn = () => {
        setSigning(true);
        timer.current = window.setTimeout(() => {
            setSigning(false);
            changeTool(project.id, connection.tool, ({ expired: _, ...rest }) => rest);
            say(`${tool.name} works again for ${project.name}.`);
        }, 1400);
    };
    const disconnect = () => {
        changeProject(project.id, (before) => ({ ...before, tools: before.tools.filter((item) => item.tool !== connection.tool) }));
        say(`${tool.name} is disconnected from ${project.name}. Its agents lose it now.`);
    };
    const last = connection.used[0];
    return (
        <li data-tool={connection.tool} style={{ boxShadow: line }}>
            <button type="button" aria-expanded={open} onClick={toggle} className={`flex w-full items-center gap-3 rounded-[6px] px-1 py-2.5 text-left transition-colors duration-100 ${hover} ${focus}`}>
                <BrandMark id={connection.tool} />
                <span className="min-w-0 flex-1">
                    <span className="flex min-w-0 items-center gap-2">
                        <span className="text-[14px] font-medium" style={{ color: n.text }}>
                            {tool.name}
                        </span>
                        <Tag tone={connection.write ? "blue" : "default"}>{connection.write ? "Read and write" : "Read only"}</Tag>
                    </span>
                    <span className="mt-0.5 block truncate text-[13px]" style={{ color: n.soft }}>
                        {connection.place}, sees {and(connection.sees)}
                    </span>
                </span>
                {connection.expired ? (
                    <Status tone="orange">Sign in again</Status>
                ) : (
                    <span className="hidden shrink-0 text-[12.5px] @[640px]:inline" style={{ color: n.faint }}>
                        {last ? `Used ${lower(last.when)}` : "Not used yet"}
                    </span>
                )}
                <Caret open={open} />
            </button>
            <Fold open={open}>
                <div className="pb-4 pl-[45px] pr-1 pt-1.5">
                    {connection.expired ? (
                        <p className="mb-3.5 text-[14px] leading-[1.5]" style={{ color: tones.orange.dot }}>
                            {connection.expired}
                        </p>
                    ) : null}
                    <dl className="grid grid-cols-[112px_minmax(0,1fr)] gap-x-4 gap-y-3.5 text-[14px] @[640px]:grid-cols-[132px_minmax(0,1fr)]">
                        <Fact label="Signed in as">
                            {connection.who}, at {connection.place}
                        </Fact>
                        <Fact label="Sees">
                            <Picks
                                all={connection.all}
                                sees={connection.sees}
                                label={`The ${tool.noun} of ${tool.name} that ${project.name} sees`}
                                onChange={(next) => {
                                    changeTool(project.id, connection.tool, (before) => ({ ...before, sees: next }));
                                    say(`${project.name}'s agents now see ${and(next)} in ${tool.name}.`);
                                }}
                            />
                        </Fact>
                        <Fact label="Agents can">
                            <div className="flex flex-wrap items-center gap-x-3 gap-y-1.5">
                                <Segmented
                                    label={`What ${project.name}'s agents can do in ${tool.name}`}
                                    value={connection.write ? "write" : "read"}
                                    onChange={(id) => {
                                        changeTool(project.id, connection.tool, (before) => ({ ...before, write: id === "write" }));
                                        say(id === "write" ? `${project.name}'s agents can now write in ${tool.name}.` : `${project.name}'s agents now only read ${tool.name}.`);
                                    }}
                                    options={[
                                        { id: "read", label: "Read" },
                                        { id: "write", label: "Read and write" },
                                    ]}
                                />
                                <span className="text-[13px]" style={{ color: n.soft }}>
                                    {connection.write ? `${tool.read} ${tool.write}` : tool.read}
                                </span>
                            </div>
                        </Fact>
                        <Fact label="Last used">
                            {connection.used.length ? (
                                <ul className="flex flex-col gap-1">
                                    {connection.used.map((use) => (
                                        <li key={use.what} className="flex min-w-0 flex-wrap items-baseline gap-x-1.5">
                                            <span>{use.what}</span>
                                            <span style={{ color: n.soft }}>in {use.where}</span>
                                            <span className="tabular-nums" style={{ color: n.faint }}>
                                                {lower(use.when)}
                                            </span>
                                        </li>
                                    ))}
                                </ul>
                            ) : (
                                <span style={{ color: n.soft }}>Not used yet. An agent of {project.name} uses it when its work needs it.</span>
                            )}
                        </Fact>
                        {elsewhere.length ? (
                            <Fact label="Other projects">
                                <span style={{ color: n.soft }}>
                                    {and(elsewhere.map((item) => item.project.name))} {elsewhere.length === 1 ? "has" : "have"} {tool.name} too,{" "}
                                    {elsewhere.every((item) => item.same) ? "with the same account" : elsewhere.every((item) => !item.same) ? "with another account" : "one with this account"}. Nothing is shared: each project sees only what it picked.
                                </span>
                            </Fact>
                        ) : null}
                    </dl>
                    <div className="mt-4 flex flex-wrap items-center gap-2">
                        {connection.expired ? (
                            signing ? (
                                <span role="status" className="flex h-7 items-center gap-2 text-[13px]" style={{ color: n.soft }}>
                                    <Spinner size={12} label="" />
                                    Waiting for {tool.company} in your browser
                                </span>
                            ) : (
                                <Button small tone="primary" onClick={signIn}>
                                    Sign in to {tool.company} again
                                </Button>
                            )
                        ) : null}
                        <Button small tone="ghost" icon={Unplug} onClick={disconnect} style={{ color: tones.red.dot }}>
                            Disconnect
                        </Button>
                    </div>
                </div>
            </Fold>
        </li>
    );
}

function Tools({ project, s, open, setOpen, onAdd }: { project: Project; s: State; open: string | null; setOpen: (id: string | null) => void; onAdd: (tool?: ToolId) => void }) {
    const others = s.projects.filter((item) => item.id !== project.id);
    const quick = (["jira", "linear", "notion", "slack"] as ToolId[]).filter((id) => !project.tools.some((connection) => connection.tool === id));
    return (
        <section data-demo="projects-tools" aria-label="Tools" className="mt-9">
            <SectionTitle
                count={project.tools.length}
                action={
                    <Button small icon={Plus} onClick={() => onAdd()}>
                        Add a tool
                    </Button>
                }
            >
                Tools
            </SectionTitle>
            {project.tools.length ? (
                <ul style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                    {project.tools.map((connection) => {
                        const id = `${project.id}:${connection.tool}`;
                        return <ToolRow key={id} project={project} connection={connection} others={others} open={open === id} toggle={() => setOpen(open === id ? null : id)} />;
                    })}
                </ul>
            ) : (
                <Callout
                    icon={<Plug size={17} strokeWidth={stroke} />}
                    actions={quick.map((id) => (
                        <Button key={id} small onClick={() => onAdd(id)}>
                            <BrandMark id={id} size={18} />
                            {toolOf(id).name}
                        </Button>
                    ))}
                >
                    No tool yet. Connect the Jira, Notion or Slack that {project.name} uses, with its own account: its agents will see them, and no other project will.
                </Callout>
            )}
        </section>
    );
}

// Add a tool ----------------------------------------------------------------------------------------------------

type Step = { at: "pick" } | { at: "sign"; tool: ToolId; waiting: boolean } | { at: "scope"; tool: ToolId; who: string; place: string; all: string[]; picked: string[]; write: boolean };

function AddTool({ project, s, start, onClose, onDone }: { project: Project; s: State; start?: ToolId; onClose: () => void; onDone: (tool: ToolId) => void }) {
    const reduce = useReducedMotion();
    const [step, setStep] = useState<Step>(start ? { at: "sign", tool: start, waiting: false } : { at: "pick" });
    const [query, setQuery] = useState("");
    const timer = useRef(0);
    const closeWith = useRef(onClose);
    closeWith.current = onClose;
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape") closeWith.current();
        };
        window.addEventListener("keydown", onKey);
        return () => {
            window.removeEventListener("keydown", onKey);
            window.clearTimeout(timer.current);
        };
    }, []);

    const others = s.projects.filter((item) => item.id !== project.id);
    const mine = s.repos.filter((repo) => repo.project === project.id);
    const has = (id: ToolId) => project.tools.some((connection) => connection.tool === id);
    const back = () => {
        window.clearTimeout(timer.current);
        setStep({ at: "pick" });
    };
    const scope = (tool: ToolId, who: string, place: string, all: string[]) => setStep({ at: "scope", tool, who, place, all, picked: all.slice(0, 1), write: false });
    const signIn = (tool: ToolId) => {
        setStep({ at: "sign", tool, waiting: true });
        timer.current = window.setTimeout(
            () =>
                scope(
                    tool,
                    project.who,
                    placeOf(tool, project),
                    optionsOf(
                        tool,
                        mine.map((repo) => repo.title),
                        mine.map((repo) => repo.name),
                    ),
                ),
            1400,
        );
    };
    const connect = (done: Extract<Step, { at: "scope" }>) => {
        const tool = toolOf(done.tool);
        changeProject(project.id, (before) => ({ ...before, tools: [...before.tools, { tool: done.tool, place: done.place, who: done.who, all: done.all, sees: done.picked, write: done.write, used: [] }] }));
        say(`${tool.name} is connected to ${project.name}. Only its agents see ${and(done.picked)}.`);
        onDone(done.tool);
    };

    const words = query.trim().toLowerCase();
    const shown = tools.filter((tool) => !words || `${tool.name} ${tool.holds} ${tool.group}`.toLowerCase().includes(words));
    const groups = [...new Set(shown.map((tool) => tool.group))];
    const title = step.at === "pick" ? `Add a tool to ${project.name}` : `Connect ${toolOf(step.tool).name} to ${project.name}`;

    let body: ReactNode;
    if (step.at === "pick") {
        body = (
            <>
                <div className="px-5 pb-3">
                    <p className="text-[13.5px] leading-[1.5]" style={{ color: n.soft }}>
                        Only {project.name}&apos;s agents will use it. {and(others.map((item) => item.name))} will not see it.
                    </p>
                    <label className="mt-3.5 flex h-9 items-center gap-2 rounded-[7px] px-2.5 has-[:focus-visible]:outline-2 has-[:focus-visible]:outline-[var(--theme-accent)]" style={{ background: n.tint, color: n.soft }}>
                        <Search size={15} strokeWidth={stroke} aria-hidden />
                        <input autoFocus value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Search tools" aria-label="Search tools" className="h-full min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[var(--theme-faint)]" style={{ color: n.text }} />
                    </label>
                </div>
                <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-4 [scrollbar-width:thin]">
                    {groups.map((group) => (
                        <section key={group} aria-label={group}>
                            <h3 className="px-2 pb-1 pt-3 text-[12.5px]" style={{ color: n.soft }}>
                                {group}
                            </h3>
                            <div className="grid grid-cols-1 gap-0.5 @[480px]:grid-cols-2">
                                {shown
                                    .filter((tool) => tool.group === group)
                                    .map((tool) => {
                                        const added = has(tool.id);
                                        const elsewhere = others.filter((item) => item.tools.some((connection) => connection.tool === tool.id));
                                        return (
                                            <button
                                                key={tool.id}
                                                type="button"
                                                disabled={added}
                                                onClick={() => setStep({ at: "sign", tool: tool.id, waiting: false })}
                                                className={`flex items-center gap-3 rounded-[8px] px-2 py-2 text-left transition-colors duration-100 disabled:cursor-default ${added ? "" : hover} ${focus}`}
                                            >
                                                <BrandMark id={tool.id} size={34} />
                                                <span className="min-w-0 flex-1">
                                                    <span className="block text-[14px] font-medium" style={{ color: n.text }}>
                                                        {tool.name}
                                                    </span>
                                                    <span className="block truncate text-[12.5px]" style={{ color: n.soft }}>
                                                        {added ? `Connected to ${project.name}` : elsewhere.length ? `${tool.holds}, in ${and(elsewhere.map((item) => item.name))} too` : tool.holds}
                                                    </span>
                                                </span>
                                                {added ? <Check size={15} strokeWidth={2} className="shrink-0" style={{ color: tones.green.dot }} aria-hidden /> : null}
                                            </button>
                                        );
                                    })}
                            </div>
                        </section>
                    ))}
                    {shown.length ? null : (
                        <p className="px-2 py-8 text-center text-[14px]" style={{ color: n.soft }}>
                            No tool matches “{query.trim()}”.
                        </p>
                    )}
                </div>
            </>
        );
    } else if (step.at === "sign") {
        const tool = toolOf(step.tool);
        const reuse = others.flatMap((item) => item.tools.filter((connection) => connection.tool === step.tool).map((connection) => ({ project: item, connection })))[0];
        body = (
            <div className="px-5 pb-5">
                <p className="text-[14px] leading-[1.55]" style={{ color: n.text }}>
                    Bastion opens {tool.company} in your browser. Sign in with the account {project.name} uses, then pick the {tool.noun} its agents may see.
                </p>
                {reuse ? (
                    <p className="mt-2 text-[13.5px] leading-[1.5]" style={{ color: n.soft }}>
                        {reuse.project.name} is signed in to {tool.name} as {reuse.connection.who}. The same account can serve both, each project with its own {tool.noun}.
                    </p>
                ) : null}
                <div className="mt-5 flex flex-wrap items-center gap-2">
                    {step.waiting ? (
                        <>
                            <span role="status" className="flex h-8 items-center gap-2 pr-2 text-[14px]" style={{ color: n.soft }}>
                                <Spinner size={13} label="" />
                                Waiting for {tool.company} in your browser
                            </span>
                            <Button tone="ghost" onClick={() => (window.clearTimeout(timer.current), setStep({ at: "sign", tool: step.tool, waiting: false }))}>
                                Cancel
                            </Button>
                        </>
                    ) : (
                        <>
                            <Button tone="primary" autoFocus onClick={() => signIn(step.tool)}>
                                Sign in with {tool.company}
                            </Button>
                            {reuse ? <Button onClick={() => scope(step.tool, reuse.connection.who, reuse.connection.place, reuse.connection.all)}>Use the account of {reuse.project.name}</Button> : null}
                        </>
                    )}
                </div>
            </div>
        );
    } else {
        const tool = toolOf(step.tool);
        body = (
            <>
                <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-5 [scrollbar-width:thin]">
                    <p className="flex flex-wrap items-center gap-x-2 gap-y-1 text-[14px]" style={{ color: n.soft }}>
                        <Status tone="green">Signed in</Status>
                        as {step.who}, at {step.place}
                    </p>
                    <fieldset className="mt-5">
                        <legend className="text-[14px] font-medium" style={{ color: n.text }}>
                            Which {tool.noun} can {project.name}&apos;s agents see?
                        </legend>
                        <div className="mt-2.5 rounded-[8px]" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                            {step.all.map((option, index) => {
                                const on = step.picked.includes(option);
                                return (
                                    <label key={option} className={`flex h-10 cursor-pointer items-center gap-3 px-3 text-[14px] transition-colors duration-100 has-[:focus-visible]:outline-2 has-[:focus-visible]:outline-offset-[-2px] has-[:focus-visible]:outline-[var(--theme-accent)] ${hover}`} style={{ boxShadow: index ? `inset 0 1px 0 ${n.line}` : undefined, color: on ? n.text : n.soft }}>
                                        <input type="checkbox" checked={on} onChange={() => setStep({ ...step, picked: on ? step.picked.filter((item) => item !== option) : step.all.filter((item) => item === option || step.picked.includes(item)) })} className="sr-only" />
                                        <span aria-hidden className="flex size-4 shrink-0 items-center justify-center rounded-[4px]" style={{ background: on ? n.accent : undefined, boxShadow: on ? undefined : `inset 0 0 0 1.5px ${n.faint}` }}>
                                            {on ? <Check size={12} strokeWidth={3} style={{ color: "var(--theme-window)" }} /> : null}
                                        </span>
                                        {option}
                                    </label>
                                );
                            })}
                        </div>
                    </fieldset>
                    <div className="mt-5">
                        <p className="text-[14px] font-medium" style={{ color: n.text }}>
                            What can they do?
                        </p>
                        <div className="mt-2.5 flex flex-wrap items-center gap-x-3 gap-y-1.5">
                            <Segmented
                                label={`What ${project.name}'s agents can do in ${tool.name}`}
                                value={step.write ? "write" : "read"}
                                onChange={(id) => setStep({ ...step, write: id === "write" })}
                                options={[
                                    { id: "read", label: "Read" },
                                    { id: "write", label: "Read and write" },
                                ]}
                            />
                            <span className="text-[13px]" style={{ color: n.soft }}>
                                {step.write ? `${tool.read} ${tool.write}` : tool.read}
                            </span>
                        </div>
                    </div>
                </div>
                <footer className="flex shrink-0 items-center justify-end gap-2 px-5 py-3.5" style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                    <Button tone="ghost" onClick={onClose}>
                        Cancel
                    </Button>
                    <Button tone="primary" disabled={!step.picked.length} onClick={() => connect(step)}>
                        Connect {tool.name}
                    </Button>
                </footer>
            </>
        );
    }

    if (typeof document === "undefined") return null;
    return createPortal(
        <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            transition={{ duration: reduce ? 0 : 0.14, ease }}
            className="fixed inset-0 z-[250] flex items-center justify-center p-6 font-system"
            style={{ background: "color-mix(in srgb, var(--theme-window) 84%, transparent)" }}
            onPointerDown={(event) => event.target === event.currentTarget && onClose()}
        >
            <motion.div
                role="dialog"
                aria-modal
                aria-labelledby="add-tool-title"
                data-demo="projects-add-tool"
                initial={{ opacity: 0, y: reduce ? 0 : 6 }}
                animate={{ opacity: 1, y: 0 }}
                transition={{ duration: reduce ? 0 : 0.18, ease }}
                className="@container flex max-h-[min(640px,100%)] w-[min(600px,100%)] flex-col overflow-hidden rounded-[12px]"
                style={{ background: n.raised, boxShadow: `inset 0 0 0 1px ${n.line}`, color: n.text }}
            >
                <header className="flex shrink-0 items-center gap-3 px-5 pb-3 pt-4">
                    {step.at === "pick" ? null : (
                        <button type="button" aria-label="Back to every tool" onClick={back} className={`-ml-1.5 flex size-7 shrink-0 items-center justify-center rounded-[6px] ${hover} ${focus}`} style={{ color: n.soft }}>
                            <ArrowLeft size={16} strokeWidth={stroke} aria-hidden />
                        </button>
                    )}
                    {step.at === "pick" ? null : <BrandMark id={step.tool} size={32} />}
                    <h2 id="add-tool-title" className="min-w-0 flex-1 truncate text-[17px] font-semibold tracking-[-0.01em]">
                        {title}
                    </h2>
                    <button type="button" aria-label="Close" onClick={onClose} className={`-mr-1.5 flex size-7 shrink-0 items-center justify-center rounded-[6px] ${hover} ${focus}`} style={{ color: n.soft }}>
                        <X size={16} strokeWidth={stroke} aria-hidden />
                    </button>
                </header>
                {body}
            </motion.div>
        </motion.div>,
        document.body,
    );
}

// The page ------------------------------------------------------------------------------------------------------

export function Page() {
    const s = useProjects();
    const project = s.projects.find((item) => item.id === s.chosen) ?? s.projects[0];
    const [adding, setAdding] = useState<{ tool?: ToolId } | null>(null);
    const [open, setOpen] = useState<string | null>(null);
    const mine = s.repos.filter((repo) => repo.project === project.id);
    const spaces = mine.reduce((sum, repo) => sum + spacesOf(repo).length, 0);
    const others = s.projects.filter((item) => item.id !== project.id).map((item) => item.name);
    return (
        <div className="h-full" data-dashboard-page="projects" data-layout="notion">
            <NotionPage top={16}>
                <div className="mx-auto max-w-[1180px]">
                    <p className="text-[15px]" style={{ color: n.soft }}>
                        <span className="font-semibold" style={{ color: n.text }}>
                            {plural(s.projects.length, "project")}
                        </span>
                        , each with its own repositories and tools. An agent sees only those of its project.
                    </p>
                    <div className="mt-6 grid gap-x-10 gap-y-6 @[900px]:grid-cols-[220px_minmax(0,1fr)]">
                        <ProjectList s={s} />
                        <section aria-labelledby="project-name" className="min-w-0 max-w-[880px]">
                            <header className="flex items-center gap-3.5">
                                <ProjectMark project={project} size={44} />
                                <div className="min-w-0">
                                    <h2 id="project-name" className="truncate text-[22px] font-semibold leading-tight tracking-[-0.015em]" style={{ color: n.text }}>
                                        {project.name}
                                    </h2>
                                    <p className="mt-0.5 text-[13.5px]" style={{ color: n.soft }}>
                                        Its agents run on {hosts[project.host].name}, with {project.account}.
                                    </p>
                                </div>
                            </header>
                            <p data-demo="projects-promise" className="mt-4 max-w-[680px] text-[14.5px] leading-[1.55]" style={{ color: n.soft }}>
                                {spaces > 1 ? `The agents of its ${spaces} workspaces` : spaces ? "The agents of its workspace" : "Its agents"} use these repositories and tools, and only these.{others.length ? ` ${and(others)} never see them.` : ""}
                            </p>
                            <Repos project={project} s={s} />
                            <Tools project={project} s={s} open={open} setOpen={setOpen} onAdd={(tool) => setAdding({ tool })} />
                        </section>
                    </div>
                </div>
            </NotionPage>
            {adding ? (
                <AddTool
                    key={project.id}
                    project={project}
                    s={s}
                    start={adding.tool}
                    onClose={() => setAdding(null)}
                    onDone={(tool) => {
                        setAdding(null);
                        setOpen(`${project.id}:${tool}`);
                        // The new tool is last in the list: show it once its details have opened.
                        window.setTimeout(() => document.querySelector(`[data-tool="${tool}"]`)?.scrollIntoView({ block: "nearest", behavior: "smooth" }), 240);
                    }}
                />
            ) : null}
        </div>
    );
}
