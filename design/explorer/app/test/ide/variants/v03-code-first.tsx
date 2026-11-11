"use client";

import {
    ArrowLeft,
    ArrowUp,
    CaseSensitive,
    Check,
    ChevronDown,
    ChevronRight,
    CircleCheck,
    CircleDashed,
    CircleSlash,
    CircleX,
    FileCode2,
    FileJson,
    FileText,
    Files,
    GitBranch,
    GitCompareArrows,
    Layers,
    Mic,
    Monitor,
    PanelBottom,
    PanelLeft,
    PanelRight,
    Paperclip,
    Plus,
    Regex,
    Search,
    Settings,
    SquareTerminal,
    TerminalSquare,
    WholeWord,
    X,
} from "lucide-react";
import { useState } from "react";
import { languageOf } from "../shared/code";
import {
    agentStateLabels,
    changes,
    checks,
    efforts,
    fileContents,
    fileTree,
    hosts,
    models,
    organizations,
    statusGroups,
    terminalCwd,
    terminals,
    workspaces,
    type AgentState,
    type ChatBlock,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import { useIde, type SideTab } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 3, "Code First": the Cursor and VS Code layout. The editor owns the middle,
// the activity bar switches the primary sidebar, and the agent lives in a panel on the right.

const c = {
    editor: "#1f1f1f",
    chrome: "#181818",
    input: "#2a2a2a",
    menu: "#1f1f1f",
    line: "#2b2b2b",
    lineStrong: "#3c3c3c",
    hover: "rgba(255,255,255,0.055)",
    select: "#04395e",
    text: "#cccccc",
    bright: "#f0f0f0",
    mute: "#9d9d9d",
    faint: "#6b6b6b",
    accent: "#0078d4",
    accentText: "#4daafc",
    add: "#73c991",
    del: "#f48771",
    modified: "#e2c08d",
    amber: "#e8a84c",
};

const codeTheme: CodeTheme = {
    fg: "#d4d4d4",
    comment: "#6a9955",
    keyword: "#569cd6",
    string: "#ce9178",
    number: "#b5cea8",
    type: "#4ec9b0",
    fn: "#dcdcaa",
    prop: "#9cdcfe",
    punct: "#b4b4b4",
    gutter: "#6e7681",
    gutterActive: "#cccccc",
    activeLine: "rgba(255,255,255,0.04)",
    flash: "rgba(0,120,212,0.40)",
    link: "#4daafc",
    hoverBg: "#202020",
    hoverBorder: "#454545",
    hoverFg: "#cccccc",
};

const stateColor: Record<AgentState, string> = {
    working: c.accentText,
    "needs-you": c.amber,
    idle: c.faint,
    unread: c.bright,
    error: c.del,
};

type View = "workspaces" | SideTab;

function StateDot({ state, size = 8 }: { state: AgentState; size?: number }) {
    return (
        <span
            className={`inline-block shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`}
            style={{ width: size, height: size, background: state === "idle" ? "transparent" : stateColor[state], boxShadow: state === "idle" ? `inset 0 0 0 1.5px ${c.faint}` : undefined }}
            title={agentStateLabels[state]}
        />
    );
}

function FileIcon({ path }: { path: string }) {
    if (path.endsWith(".json")) return <FileJson className="size-[15px] shrink-0" style={{ color: "#cbcb41" }} />;
    if (path.endsWith(".md")) return <FileText className="size-[15px] shrink-0" style={{ color: "#519aba" }} />;
    return <FileCode2 className="size-[15px] shrink-0" style={{ color: "#3b8eea" }} />;
}

function Delta({ added, removed, short = false }: { added: number; removed: number; short?: boolean }) {
    return (
        <span className="shrink-0 font-fira-code text-[10.5px] tabular-nums">
            <span style={{ color: c.add }}>+{short ? compact(added) : added}</span> <span style={{ color: c.del }}>-{short ? compact(removed) : removed}</span>
        </span>
    );
}

function CheckIcon({ state }: { state: (typeof checks)[number]["state"] }) {
    if (state === "passed") return <CircleCheck className="size-3.5 shrink-0" style={{ color: c.add }} />;
    if (state === "running") return <CircleDashed className="ide-pulse size-3.5 shrink-0" style={{ color: c.modified }} />;
    if (state === "failed") return <CircleX className="size-3.5 shrink-0" style={{ color: c.del }} />;
    return <CircleSlash className="size-3.5 shrink-0" style={{ color: c.faint }} />;
}

// Title bar ----------------------------------------------------------------------

function TitleBar({ shown, toggle }: { shown: { side: boolean; panel: boolean; agent: boolean }; toggle: (part: "side" | "panel" | "agent") => void }) {
    const { workspace, openSearch, canGoBack, goBack } = useIde();
    const layout = [
        { part: "side" as const, label: "Toggle the primary sidebar", Icon: PanelLeft },
        { part: "panel" as const, label: "Toggle the panel", Icon: PanelBottom },
        { part: "agent" as const, label: "Toggle the agent panel", Icon: PanelRight },
    ];
    return (
        <header className="relative flex h-9 shrink-0 items-center border-b px-3" style={{ background: c.chrome, borderColor: c.line }}>
            <div className="flex items-center gap-2">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
            </div>
            <div className="absolute left-1/2 flex -translate-x-1/2 items-center gap-1.5">
                <button type="button" disabled={!canGoBack} onClick={goBack} className="rounded p-1 hover:bg-white/[0.08] disabled:opacity-35" style={{ color: c.text }} aria-label="Go back" title="Go back">
                    <ArrowLeft className="size-4" />
                </button>
                <button
                    type="button"
                    onClick={openSearch}
                    title="Search files (cmd-shift-F)"
                    className="flex h-[24px] w-[460px] items-center justify-center gap-2 rounded-md border text-[12px] hover:bg-white/[0.07]"
                    style={{ borderColor: c.lineStrong, background: "rgba(255,255,255,0.04)", color: c.text }}
                >
                    <Search className="size-3.5" style={{ color: c.mute }} />
                    <span className="truncate">{workspace.title}</span>
                    <span className="truncate font-fira-code text-[11px]" style={{ color: c.mute }}>
                        {workspace.repo}
                    </span>
                </button>
            </div>
            <div className="ml-auto flex items-center gap-0.5">
                {layout.map(({ part, label, Icon }) => (
                    <button key={part} type="button" onClick={() => toggle(part)} aria-pressed={shown[part]} aria-label={label} title={label} className="rounded p-1.5 hover:bg-white/[0.08]" style={{ color: shown[part] ? c.text : c.faint }}>
                        <Icon className="size-4" />
                    </button>
                ))}
            </div>
        </header>
    );
}

// Activity bar -------------------------------------------------------------------

function ActivityBar({ view, pick }: { view: View | null; pick: (view: View) => void }) {
    const org = organizations[0];
    const waiting = workspaces.filter((item) => item.agent === "needs-you" || item.agent === "error").length;
    const items: { id: View; label: string; Icon: typeof Files; badge?: number }[] = [
        { id: "workspaces", label: "Workspaces", Icon: Layers, badge: waiting },
        { id: "files", label: "Explorer", Icon: Files },
        { id: "search", label: "Search (cmd-shift-F)", Icon: Search },
        { id: "changes", label: "Changes", Icon: GitCompareArrows, badge: changes.length },
        { id: "checks", label: "Checks", Icon: CircleCheck },
    ];
    return (
        <nav className="flex w-12 shrink-0 flex-col items-center border-r" style={{ background: c.chrome, borderColor: c.line }} aria-label="Views">
            {items.map(({ id, label, Icon, badge }) => {
                const active = view === id;
                return (
                    <button key={id} type="button" onClick={() => pick(id)} aria-label={label} aria-pressed={active} title={label} className="group relative flex h-12 w-12 items-center justify-center">
                        {active ? <span className="absolute inset-y-0 left-0 w-[2px]" style={{ background: c.accent }} /> : null}
                        <Icon className="size-[22px] group-hover:text-[#f0f0f0]" strokeWidth={1.5} style={{ color: active ? c.bright : undefined }} />
                        {badge ? (
                            <span className="absolute bottom-2 right-2 flex h-4 min-w-4 items-center justify-center rounded-full px-1 text-[9.5px] font-semibold tabular-nums text-white" style={{ background: c.accent }}>
                                {badge}
                            </span>
                        ) : null}
                    </button>
                );
            })}
            <div className="mt-auto flex flex-col items-center pb-1.5">
                <button type="button" className="flex h-11 w-12 items-center justify-center" aria-label={`${org.name}, ${org.account}, ${org.usage}% used`} title={`${org.name}, ${org.account}, ${org.usage}% used`}>
                    <span className="flex size-6 items-center justify-center rounded-full text-[11px] font-semibold" style={{ background: "#3a3d41", color: c.bright }}>
                        {org.initial}
                    </span>
                </button>
                <button type="button" className="flex h-11 w-12 items-center justify-center hover:text-[#f0f0f0]" aria-label="Settings" title="Settings">
                    <Settings className="size-[22px]" strokeWidth={1.5} />
                </button>
            </div>
        </nav>
    );
}

// Primary sidebar views ------------------------------------------------------------

function SideHeader({ title, children }: { title: string; children?: React.ReactNode }) {
    return (
        <div className="flex h-9 shrink-0 items-center pl-5 pr-2 text-[11px] uppercase tracking-[0.04em]" style={{ color: c.text }}>
            {title}
            <span className="ml-auto flex items-center gap-0.5">{children}</span>
        </div>
    );
}

function WorkspacesView() {
    const { workspace, selectWorkspace } = useIde();
    const [closed, setClosed] = useState<Set<string>>(new Set());
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    return (
        <>
            <SideHeader title="Workspaces">
                <button type="button" className="rounded p-1 hover:bg-white/[0.08]" aria-label="New workspace" title="New workspace">
                    <Plus className="size-4" />
                </button>
            </SideHeader>
            <div className="min-h-0 flex-1 overflow-y-auto">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !closed.has(group.id);
                    return (
                        <section key={group.id} className="border-t" style={{ borderColor: c.line }}>
                            <button
                                type="button"
                                aria-expanded={open}
                                onClick={() =>
                                    setClosed((set) => {
                                        const next = new Set(set);
                                        if (next.has(group.id)) next.delete(group.id);
                                        else next.add(group.id);
                                        return next;
                                    })
                                }
                                className="flex h-[22px] w-full items-center gap-1 px-1 text-left text-[11px] font-bold uppercase tracking-[0.03em]"
                                style={{ color: c.text }}
                            >
                                <ChevronRight className={`size-4 ${open ? "rotate-90" : ""}`} />
                                {group.label}
                                <span className="ml-auto mr-2 rounded-full px-1.5 text-[10.5px] font-medium tabular-nums" style={{ background: "#313131", color: c.text }}>
                                    {rows.length}
                                </span>
                            </button>
                            {open
                                ? rows.map((row) => {
                                      const selected = row.id === workspace.id;
                                      const loud = row.agent === "needs-you" || row.agent === "unread" || row.agent === "error";
                                      return (
                                          <button
                                              key={row.id}
                                              type="button"
                                              onClick={() => selectWorkspace(row.id)}
                                              className={`flex w-full items-start gap-2.5 py-[5px] pl-5 pr-3 text-left ${selected ? "" : "hover:bg-white/[0.055]"}`}
                                              style={{ background: selected ? c.select : undefined }}
                                          >
                                              <span className="flex h-[18px] items-center">
                                                  <StateDot state={row.agent} />
                                              </span>
                                              <span className="min-w-0 flex-1">
                                                  <span className="flex items-center gap-2">
                                                      <span className="min-w-0 flex-1 truncate text-[13px] leading-[18px]" style={{ color: selected || loud ? c.bright : c.text, fontWeight: loud ? 600 : 400 }}>
                                                          {row.title}
                                                      </span>
                                                      <Delta added={row.added} removed={row.removed} short />
                                                  </span>
                                                  <span className="flex items-center gap-2 text-[11.5px] leading-[17px]" style={{ color: selected ? "#b4c8d8" : c.mute }}>
                                                      <span className="min-w-0 flex-1 truncate" style={{ color: row.agent === "error" ? c.del : row.agent === "needs-you" ? c.amber : undefined }}>
                                                          {row.preview}
                                                      </span>
                                                      {row.host !== "home" ? (
                                                          <span className="flex shrink-0 items-center gap-1">
                                                              <span className="size-1.5 rounded-full" style={{ background: hosts[row.host].color }} />
                                                              {hosts[row.host].name}
                                                          </span>
                                                      ) : null}
                                                      <span className="shrink-0 tabular-nums">{row.updated}</span>
                                                  </span>
                                              </span>
                                          </button>
                                      );
                                  })
                                : null}
                        </section>
                    );
                })}
            </div>
            <div className="flex h-8 shrink-0 items-center gap-2 border-t px-5 text-[11.5px]" style={{ borderColor: c.line, color: c.mute }}>
                <span className="truncate">
                    {org.name}, {org.account}
                </span>
                <span className="ml-auto h-1 w-14 shrink-0 overflow-hidden rounded-full" style={{ background: "#313131" }}>
                    <span className="block h-full rounded-full" style={{ width: `${org.usage}%`, background: c.accent }} />
                </span>
                <span className="shrink-0 tabular-nums">{org.usage}%</span>
            </div>
        </>
    );
}

function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile } = useIde();
    return (
        <>
            {nodes.map((node) => {
                const open = expanded.has(node.path);
                const active = node.path === activeFile;
                return (
                    <div key={node.path} className="relative">
                        <button
                            type="button"
                            onClick={() => (node.kind === "dir" ? toggleFolder(node.path) : openFile(node.path))}
                            className={`flex h-[22px] w-full items-center gap-1 pr-4 text-left text-[13px] ${active ? "" : "hover:bg-white/[0.055]"}`}
                            style={{ paddingLeft: 12 + depth * 10, background: active ? c.select : undefined, color: active ? c.bright : node.mark ? c.modified : c.text }}
                        >
                            {node.kind === "dir" ? <ChevronRight className={`size-4 shrink-0 ${open ? "rotate-90" : ""}`} style={{ color: c.text }} /> : <span className="flex w-4 shrink-0" />}
                            {node.kind === "file" ? <FileIcon path={node.path} /> : null}
                            <span className={`min-w-0 flex-1 truncate ${node.kind === "file" ? "pl-0.5" : ""}`}>{node.name}</span>
                            {node.mark ? (
                                <span className="shrink-0 text-[11px] font-medium" style={{ color: c.modified }}>
                                    {node.mark}
                                </span>
                            ) : null}
                        </button>
                        {node.kind === "dir" && open && node.children ? (
                            <div className="relative">
                                <span className="pointer-events-none absolute inset-y-0 w-px" style={{ left: 19 + depth * 10, background: "rgba(255,255,255,0.07)" }} />
                                <Tree nodes={node.children} depth={depth + 1} />
                            </div>
                        ) : null}
                    </div>
                );
            })}
        </>
    );
}

function ExplorerView() {
    const { workspace, openFiles, activeFile, openFile, closeFile } = useIde();
    return (
        <>
            <SideHeader title="Explorer" />
            <div className="min-h-0 flex-1 overflow-y-auto">
                <div className="flex h-[22px] items-center gap-1 border-t px-1 text-[11px] font-bold uppercase tracking-[0.03em]" style={{ borderColor: c.line, color: c.text }}>
                    <ChevronRight className="size-4 rotate-90" /> Open editors
                </div>
                {openFiles.map((path) => (
                    <div key={path} className="group flex h-[22px] items-center gap-1.5 pl-3 pr-3 text-[13px] hover:bg-white/[0.055]" style={{ background: path === activeFile ? c.select : undefined }}>
                        <button type="button" onClick={() => closeFile(path)} className="rounded opacity-0 hover:bg-white/10 group-hover:opacity-100" aria-label={`Close ${baseName(path)}`}>
                            <X className="size-3.5" />
                        </button>
                        <button type="button" onClick={() => openFile(path)} className="flex min-w-0 flex-1 items-center gap-1.5 text-left">
                            <FileIcon path={path} />
                            <span className="shrink-0" style={{ color: path === activeFile ? c.bright : c.text }}>
                                {baseName(path)}
                            </span>
                            <span className="truncate text-[11.5px]" style={{ color: c.mute }}>
                                {dirName(path)}
                            </span>
                        </button>
                    </div>
                ))}
                <div className="mt-1 flex h-[22px] items-center gap-1 border-t px-1 text-[11px] font-bold uppercase tracking-[0.03em]" style={{ borderColor: c.line, color: c.text }}>
                    <ChevronRight className="size-4 rotate-90" /> {workspace.repo}
                    <span className="ml-1 truncate font-fira-code text-[10.5px] font-normal normal-case tracking-normal" style={{ color: c.mute }}>
                        {workspace.branch}
                    </span>
                </div>
                <Tree nodes={fileTree} depth={0} />
            </div>
        </>
    );
}

function SearchView() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <>
            <SideHeader title="Search" />
            <div className="shrink-0 px-4 pb-2">
                <div className="flex h-[26px] items-center gap-1 rounded-[3px] border pl-2 pr-1 focus-within:border-[#0078d4]" style={{ background: c.input, borderColor: c.lineStrong }}>
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent text-[13px] outline-none placeholder:text-[#7a7a7a]"
                        style={{ color: c.text }}
                    />
                    <CaseSensitive className="size-4" style={{ color: c.mute }} />
                    <WholeWord className="size-4" style={{ color: c.mute }} />
                    <Regex className="size-3.5" style={{ color: c.mute }} />
                </div>
                <div className="mt-2 text-[12px] tabular-nums" style={{ color: c.mute }}>
                    {resultCount} results in {results.length} files
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto pb-3">
                {results.map((file) => (
                    <div key={file.path}>
                        <div className="flex h-[22px] items-center gap-1 pl-2 pr-3 text-[13px]" style={{ color: c.text }}>
                            <ChevronRight className="size-4 shrink-0 rotate-90" />
                            <FileIcon path={file.path} />
                            <span className="shrink-0 pl-0.5">{baseName(file.path)}</span>
                            <span className="min-w-0 flex-1 truncate pl-1 text-[11.5px]" style={{ color: c.mute }}>
                                {dirName(file.path)}
                            </span>
                            <span className="flex h-4 min-w-4 shrink-0 items-center justify-center rounded-full px-1 text-[10.5px] tabular-nums" style={{ background: "#313131", color: c.text }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} title={`Line ${match.line}`} className="flex h-[22px] w-full items-center pl-[46px] pr-3 text-left hover:bg-white/[0.055]">
                                <span className="truncate font-fira-code text-[12px]" style={{ color: c.text }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[2px] bg-[#9e6a03]/60 text-[#f0f0f0]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
                {results.length === 0 ? (
                    <div className="px-5 pt-2 text-[12.5px]" style={{ color: c.mute }}>
                        No results found.
                    </div>
                ) : null}
            </div>
        </>
    );
}

function ChangesView() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <>
            <SideHeader title="Changes" />
            <div className="flex h-[22px] shrink-0 items-center gap-1 border-t px-1 text-[11px] font-bold uppercase tracking-[0.03em]" style={{ borderColor: c.line, color: c.text }}>
                <ChevronRight className="size-4 rotate-90" /> Changed files
                <span className="ml-auto mr-2 rounded-full px-1.5 text-[10.5px] font-medium tabular-nums" style={{ background: "#313131" }}>
                    {changes.length}
                </span>
            </div>
            <div className="shrink-0 pb-1">
                {changes.map((item) => (
                    <button
                        key={item.path}
                        type="button"
                        onClick={() => setSelectedChange(item.path)}
                        className={`flex h-[22px] w-full items-center gap-1.5 pl-5 pr-3 text-left text-[13px] ${item.path === change.path ? "" : "hover:bg-white/[0.055]"}`}
                        style={{ background: item.path === change.path ? c.select : undefined }}
                    >
                        <FileIcon path={item.path} />
                        <span className="shrink-0" style={{ color: c.modified }}>
                            {baseName(item.path)}
                        </span>
                        <span className="min-w-0 flex-1 truncate text-[11.5px]" style={{ color: c.mute }}>
                            {dirName(item.path)}
                        </span>
                        <Delta added={item.added} removed={item.removed} />
                    </button>
                ))}
            </div>
            <div className="flex h-[22px] shrink-0 items-center gap-1 border-t px-1 text-[11px] font-bold uppercase tracking-[0.03em]" style={{ borderColor: c.line, color: c.text }}>
                <ChevronRight className="size-4 rotate-90" /> Diff
                <span className="truncate font-fira-code text-[10.5px] font-normal normal-case tracking-normal" style={{ color: c.mute }}>
                    {baseName(change.path)}
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto font-fira-code text-[11.5px] leading-[19px]" style={{ background: c.editor }}>
                <div className="min-w-max pb-3">
                    {change.diff.map((line, index) =>
                        line.kind === "hunk" ? (
                            <div key={index} className="whitespace-pre px-3" style={{ color: c.accentText, background: "rgba(0,120,212,0.10)" }}>
                                {line.text}
                            </div>
                        ) : (
                            <button
                                key={index}
                                type="button"
                                title="Open this line in the editor"
                                onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                className="flex w-full whitespace-pre text-left hover:brightness-125"
                                style={{ background: line.kind === "add" ? "rgba(46,160,67,0.18)" : line.kind === "del" ? "rgba(248,81,73,0.16)" : undefined, color: c.text }}
                            >
                                <span className="w-8 shrink-0 select-none pr-1.5 text-right tabular-nums" style={{ color: c.faint }}>
                                    {line.newLine ?? line.oldLine}
                                </span>
                                <span className="w-3.5 shrink-0 select-none" style={{ color: line.kind === "add" ? c.add : line.kind === "del" ? c.del : c.faint }}>
                                    {line.kind === "add" ? "+" : line.kind === "del" ? "-" : " "}
                                </span>
                                <span className="pr-4">{line.text}</span>
                            </button>
                        ),
                    )}
                </div>
            </div>
        </>
    );
}

function ChecksView() {
    const { workspace } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <>
            <SideHeader title="Checks" />
            <div className="border-t px-5 py-3" style={{ borderColor: c.line }}>
                <div className="text-[13px]" style={{ color: c.bright }}>
                    {passed} of {checks.length} passed
                </div>
                <div className="mt-0.5 truncate font-fira-code text-[11px]" style={{ color: c.mute }}>
                    {workspace.branch}
                </div>
                <div className="mt-2.5 flex h-1 gap-0.5">
                    {checks.map((check) => (
                        <span key={check.name} className={`flex-1 ${check.state === "running" ? "ide-pulse" : ""}`} style={{ background: check.state === "passed" ? c.add : check.state === "running" ? c.modified : check.state === "failed" ? c.del : "#3c3c3c" }} />
                    ))}
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto">
                {checks.map((check) => (
                    <div key={check.name} className="flex h-[26px] items-center gap-2 pl-5 pr-4 text-[13px] hover:bg-white/[0.055]">
                        <CheckIcon state={check.state} />
                        <span style={{ color: check.state === "skipped" ? c.mute : c.text }}>{check.name}</span>
                        <span className="ml-auto text-[11.5px] tabular-nums" style={{ color: c.mute }}>
                            {check.state === "skipped" ? "Skipped" : check.state === "running" ? `Running, ${check.duration}` : check.duration}
                        </span>
                    </div>
                ))}
            </div>
        </>
    );
}

// Editor -------------------------------------------------------------------------

function Minimap({ path }: { path: string }) {
    const lines = (fileContents[path] ?? "").split("\n");
    return (
        <div className="relative w-[68px] shrink-0 overflow-hidden border-l" style={{ borderColor: "rgba(255,255,255,0.04)" }} aria-hidden>
            <div className="absolute inset-x-0 top-0 h-[112px]" style={{ background: "rgba(121,121,121,0.14)" }} />
            <div className="space-y-px px-1.5 pt-3">
                {lines.map((line, index) => {
                    const indent = line.length - line.trimStart().length;
                    return <div key={index} className="h-[2px] rounded-[1px]" style={{ marginLeft: Math.min(indent, 24), width: Math.min(line.trim().length * 0.7, 52), background: line.trim().startsWith("//") ? "rgba(106,153,85,0.55)" : "rgba(212,212,212,0.26)" }} />;
                })}
            </div>
        </div>
    );
}

function Editor() {
    const { openFiles, activeFile, openFile, closeFile, canGoBack, goBack } = useIde();
    const segments = activeFile ? activeFile.split("/") : [];
    return (
        <div className="flex min-h-0 flex-1 flex-col" style={{ background: c.editor }}>
            <div className="flex h-[35px] shrink-0 items-stretch overflow-hidden" style={{ background: c.chrome }}>
                {openFiles.map((path) => {
                    const active = path === activeFile;
                    return (
                        <div key={path} className="group relative flex min-w-0 items-center border-r pl-3 pr-2" style={{ borderColor: c.line, background: active ? c.editor : undefined }}>
                            <button type="button" onClick={() => openFile(path)} title={path} className="flex min-w-0 items-center gap-1.5 text-[13px]" style={{ color: active ? c.bright : c.mute }}>
                                <FileIcon path={path} />
                                <span className="truncate">{baseName(path)}</span>
                            </button>
                            <button type="button" onClick={() => closeFile(path)} className={`ml-2 shrink-0 rounded p-0.5 hover:bg-white/10 ${active ? "" : "opacity-0 group-hover:opacity-100"}`} style={{ color: c.text }} aria-label={`Close ${baseName(path)}`}>
                                <X className="size-3.5" />
                            </button>
                            {active ? <span className="absolute inset-x-0 top-0 h-px" style={{ background: c.accent }} /> : <span className="absolute inset-x-0 bottom-0 h-px" style={{ background: c.line }} />}
                        </div>
                    );
                })}
                <div className="flex-1 border-b" style={{ borderColor: c.line }} />
            </div>
            {activeFile ? (
                <>
                    <div className="flex h-[24px] shrink-0 items-center gap-1 px-2 text-[12.5px]" style={{ color: c.mute }}>
                        <button type="button" disabled={!canGoBack} onClick={goBack} className="rounded p-0.5 hover:bg-white/[0.08] disabled:opacity-35" aria-label="Go back" title="Go back">
                            <ArrowLeft className="size-3.5" />
                        </button>
                        {segments.map((segment, index) => (
                            <span key={index} className="flex items-center gap-1">
                                {index > 0 ? <ChevronRight className="size-3.5" style={{ color: c.faint }} /> : null}
                                {index === segments.length - 1 ? <FileIcon path={activeFile} /> : null}
                                <span style={{ color: index === segments.length - 1 ? c.text : c.mute }}>{segment}</span>
                            </span>
                        ))}
                        <span className="ml-auto flex shrink-0 items-center gap-1.5 text-[11.5px]" style={{ color: c.faint }}>
                            <kbd className="rounded-[3px] border px-1 font-inter text-[10.5px]" style={{ borderColor: c.lineStrong, color: c.mute }}>
                                {"⌘"} click
                            </kbd>
                            Go to definition
                        </span>
                    </div>
                    <div className="flex min-h-0 flex-1">
                        <div className="min-h-0 min-w-0 flex-1 overflow-auto">
                            <CodeView path={activeFile} theme={codeTheme} className="font-fira-code text-[13px] leading-[20px]" gutterWidth={62} padTop={4} />
                        </div>
                        <Minimap path={activeFile} />
                    </div>
                </>
            ) : (
                <div className="flex flex-1 flex-col items-center justify-center gap-3 text-[13px]" style={{ color: c.mute }}>
                    <Files className="size-8" strokeWidth={1.25} style={{ color: c.faint }} />
                    Open a file from the Explorer, or click a file link in the chat.
                </div>
            )}
        </div>
    );
}

// Bottom panel -------------------------------------------------------------------

function Panel({ close }: { close: () => void }) {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const host = hosts[terminal.host];
    const prompt = (
        <>
            <span style={{ color: host.color }}>{terminalCwd}</span> <span style={{ color: c.accentText }}>git:(</span>
            <span style={{ color: c.del }}>{workspace.branch}</span>
            <span style={{ color: c.accentText }}>)</span>{" "}
        </>
    );
    return (
        <section className="flex h-[236px] shrink-0 flex-col border-t" style={{ background: c.chrome, borderColor: c.line }}>
            <div className="flex h-[35px] shrink-0 items-center gap-5 pl-5 pr-2 text-[11px] uppercase tracking-[0.04em]">
                <span className="relative flex h-full items-center" style={{ color: c.bright }}>
                    Terminal
                    <span className="absolute inset-x-0 bottom-[5px] h-px" style={{ background: c.accent }} />
                </span>
                <span className="flex items-center gap-1.5 normal-case tracking-normal" style={{ color: c.mute }}>
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} />
                    {terminal.title} on {host.name}
                </span>
                <span className="ml-auto flex items-center gap-0.5">
                    <button type="button" className="rounded p-1 hover:bg-white/[0.08]" aria-label="New terminal" title="New terminal">
                        <Plus className="size-4" />
                    </button>
                    <button type="button" onClick={close} className="rounded p-1 hover:bg-white/[0.08]" aria-label="Close the panel" title="Close the panel">
                        <X className="size-4" />
                    </button>
                </span>
            </div>
            <div className="flex min-h-0 flex-1">
                <div className="min-h-0 min-w-0 flex-1 overflow-y-auto pb-2 pl-5 pr-3 font-fira-code text-[12px] leading-[18px]">
                    {terminal.lines.map((line, index) =>
                        line.kind === "prompt" ? (
                            <div key={index} className="whitespace-pre-wrap">
                                {prompt}
                                <span style={{ color: c.bright }}>{line.text}</span>
                            </div>
                        ) : (
                            <div key={index} className="min-h-[18px] whitespace-pre-wrap" style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.faint : line.kind === "head" ? c.bright : c.text }}>
                                {line.text}
                            </div>
                        ),
                    )}
                    <div>
                        {prompt}
                        <span className="ide-caret inline-block h-[14px] w-[7px] translate-y-[2px]" style={{ background: c.text }} />
                    </div>
                </div>
                <div className="w-[176px] shrink-0 border-l py-0.5" style={{ borderColor: c.line }}>
                    {terminals.map((item) => {
                        const active = item.id === terminal.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                onClick={() => setTerminalId(item.id)}
                                className={`relative flex h-[22px] w-full items-center gap-1.5 pl-3 pr-2 text-left text-[12.5px] ${active ? "" : "hover:bg-white/[0.055]"}`}
                                style={{ background: active ? "rgba(255,255,255,0.08)" : undefined, color: active ? c.bright : c.text }}
                            >
                                {active ? <span className="absolute inset-y-0 left-0 w-px" style={{ background: c.accent }} /> : null}
                                <TerminalSquare className="size-3.5 shrink-0" />
                                <span>{item.title}</span>
                                <span className="ml-auto flex items-center gap-1.5 text-[11px]" style={{ color: c.mute }}>
                                    <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                                    {hosts[item.host].name}
                                </span>
                            </button>
                        );
                    })}
                </div>
            </div>
        </section>
    );
}

// Agent panel --------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    return (
        <div className="flex h-[22px] items-center gap-2 text-[12px]">
            <span className="w-12 shrink-0" style={{ color: c.mute }}>
                {call.kind === "read" ? "Read" : call.kind === "search" ? "Grep" : call.kind === "edit" ? "Edit" : "Run"}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="flex min-w-0 items-center gap-1 hover:underline" style={{ color: c.text }}>
                    <FileIcon path={call.path} />
                    <span className="truncate">{baseName(call.path)}</span>
                </button>
            ) : (
                <span className="truncate font-fira-code text-[11.5px]" style={{ color: c.text }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 font-fira-code text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                {call.kind === "read" ? `L${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Delta added={call.added} removed={call.removed} /> : null}
                {call.kind === "bash" ? (
                    <span style={{ color: call.ok ? c.add : c.del }}>
                        {call.result} in {call.seconds}s
                    </span>
                ) : null}
            </span>
        </div>
    );
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    const { openTools, toggleTools, approval, answerApproval } = useIde();
    if (block.type === "text") {
        return (
            <RichText
                text={block.text}
                className="space-y-2 text-[13px] leading-[1.6]"
                codeClassName="rounded-[3px] bg-white/[0.08] px-1 py-px font-fira-code text-[11.5px] text-[#e7c9a0]"
                linkClassName="font-fira-code text-[11.5px] text-[#4daafc] hover:underline cursor-pointer"
                boldClassName="font-semibold text-[#f0f0f0]"
                bulletClassName="text-[#6b6b6b]"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-1.5 text-[12px]" style={{ color: c.mute }}>
                <ChevronRight className="size-3.5 shrink-0" />
                <span className="shrink-0">Thought for {block.seconds}s</span>
                <span className="truncate" style={{ color: c.faint }}>
                    {block.text}
                </span>
            </div>
        );
    }
    if (block.type === "tools") {
        const open = openTools.has(id);
        const single = block.calls.length === 1 && block.calls[0].kind === "bash" ? block.calls[0] : null;
        return (
            <div>
                <button type="button" onClick={() => toggleTools(id)} aria-expanded={open} className="-mx-1 flex h-6 w-[calc(100%+8px)] items-center gap-1.5 rounded px-1 text-left text-[12px] hover:bg-white/[0.055]" style={{ color: c.mute }}>
                    <ChevronRight className={`size-3.5 shrink-0 ${open ? "rotate-90" : ""}`} />
                    <span className="shrink-0" style={{ color: c.text }}>
                        {block.summary}
                    </span>
                    {!open && !single ? <span className="truncate text-[11.5px]">{block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join(", ")}</span> : null}
                    {single ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1 text-[11.5px]" style={{ color: c.add }}>
                            <Check className="size-3" /> {single.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="ml-[7px] mt-0.5 border-l pl-3" style={{ borderColor: c.lineStrong }}>
                        {block.calls.map((call, index) => (
                            <ToolLine key={index} call={call} />
                        ))}
                    </div>
                ) : null}
            </div>
        );
    }
    const host = hosts[block.host];
    const pending = approval === "pending";
    return (
        <div className="overflow-hidden rounded-md border" style={{ borderColor: pending ? c.accent : c.lineStrong, background: c.editor }}>
            <div className="flex h-8 items-center gap-2 px-2.5 text-[12px]" style={{ color: c.text }}>
                <SquareTerminal className="size-3.5" style={{ color: pending ? c.accentText : c.mute }} />
                {block.title}
                <span className="ml-auto flex items-center gap-1.5" style={{ color: c.mute }}>
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
            </div>
            <div className="border-y px-2.5 py-2 font-fira-code text-[12px]" style={{ borderColor: c.line, background: c.chrome, color: c.bright }}>
                <span style={{ color: c.faint }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="flex items-center gap-1.5 p-2">
                    <button type="button" onClick={() => answerApproval("allowed")} className="flex h-[26px] items-center gap-1.5 rounded-[3px] px-3 text-[12px] font-medium text-white hover:brightness-110" style={{ background: c.accent }}>
                        Allow <span className="text-[10.5px] opacity-70">{"↵"}</span>
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="h-[26px] rounded-[3px] px-3 text-[12px] hover:brightness-125" style={{ background: "#313131", color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="ml-auto h-[26px] rounded-[3px] px-2.5 text-[12px] hover:bg-white/[0.08]" style={{ color: c.mute }}>
                        Deny
                    </button>
                </div>
            ) : (
                <div className="flex items-center gap-1.5 px-2.5 py-2 text-[12px]" style={{ color: approval === "denied" ? c.del : c.add }}>
                    {approval === "denied" ? <CircleX className="size-3.5" /> : <Check className="size-3.5" />}
                    {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                </div>
            )}
        </div>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const host = hosts[workspace.host];
    return (
        <div className="shrink-0 px-3 pb-3">
            <div className="rounded-lg border focus-within:border-[#0078d4]" style={{ borderColor: c.lineStrong, background: c.input }}>
                <textarea
                    value={draft}
                    onChange={(event) => setDraft(event.target.value)}
                    onKeyDown={(event) => {
                        if (event.key === "Enter" && !event.shiftKey) {
                            event.preventDefault();
                            send();
                        }
                    }}
                    rows={3}
                    placeholder="Ask for a change, @ for files, / for skills"
                    className="block w-full resize-none bg-transparent px-2.5 pt-2 text-[13px] leading-[1.5] outline-none placeholder:text-[#7a7a7a]"
                    style={{ color: c.bright }}
                />
                <div ref={ref} className="relative flex items-center gap-0.5 px-1.5 pb-1.5 text-[12px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} aria-expanded={menu === "model"} className="flex h-6 items-center gap-1 rounded px-1.5 hover:bg-white/[0.08]" style={{ color: c.text }}>
                        {model.name}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} aria-expanded={menu === "effort"} className="flex h-6 items-center gap-1 rounded px-1.5 hover:bg-white/[0.08]" style={{ color: c.mute }}>
                        {effort}
                        <ChevronDown className="size-3" />
                    </button>
                    <span className="ml-auto flex items-center gap-0.5">
                        <button type="button" className="flex size-6 items-center justify-center rounded hover:bg-white/[0.08]" style={{ color: c.mute }} aria-label="Attach a file" title="Attach a file">
                            <Paperclip className="size-3.5" />
                        </button>
                        <button type="button" className="flex size-6 items-center justify-center rounded hover:bg-white/[0.08]" style={{ color: c.mute }} aria-label="Dictate" title="Dictate">
                            <Mic className="size-3.5" />
                        </button>
                        <button type="button" onClick={send} className="ml-1 flex size-6 items-center justify-center rounded-full" style={{ background: draft.trim() ? c.accent : "#3c3c3c", color: draft.trim() ? "#fff" : c.mute }} aria-label="Send">
                            <ArrowUp className="size-3.5" />
                        </button>
                    </span>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+4px)] left-0 z-30 w-[340px] rounded-md border py-1 shadow-[0_8px_32px_rgba(0,0,0,0.55)]" style={{ background: c.menu, borderColor: "#454545" }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent, group) => (
                                <div key={agent} className={group > 0 ? "mt-1 border-t pt-1" : ""} style={{ borderColor: c.lineStrong }}>
                                    <div className="px-3 py-1 text-[11px]" style={{ color: c.mute }}>
                                        {agent}
                                    </div>
                                    {models
                                        .filter((item) => item.agent === agent)
                                        .map((item) => (
                                            <button
                                                key={item.id}
                                                type="button"
                                                onClick={() => {
                                                    setModel(item.id);
                                                    setMenu(null);
                                                }}
                                                className="mx-1 flex h-[26px] w-[calc(100%-8px)] items-center gap-2 rounded-[3px] px-2 text-left text-[13px] hover:bg-[#04395e]"
                                                style={{ color: c.text }}
                                            >
                                                <Check className="size-3.5 shrink-0" style={{ opacity: item.id === model.id ? 1 : 0 }} />
                                                <span className="shrink-0">{item.name}</span>
                                                <span className="ml-auto truncate text-[11.5px]" style={{ color: c.mute }}>
                                                    {item.note}
                                                </span>
                                            </button>
                                        ))}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+4px)] left-[72px] z-30 w-[170px] rounded-md border py-1 shadow-[0_8px_32px_rgba(0,0,0,0.55)]" style={{ background: c.menu, borderColor: "#454545" }}>
                            <div className="px-3 py-1 text-[11px]" style={{ color: c.mute }}>
                                Effort
                            </div>
                            {efforts.map((item) => (
                                <button
                                    key={item}
                                    type="button"
                                    onClick={() => {
                                        setEffort(item);
                                        setMenu(null);
                                    }}
                                    className="mx-1 flex h-[26px] w-[calc(100%-8px)] items-center gap-2 rounded-[3px] px-2 text-left text-[13px] hover:bg-[#04395e]"
                                    style={{ color: c.text }}
                                >
                                    <Check className="size-3.5 shrink-0" style={{ opacity: item === effort ? 1 : 0 }} />
                                    {item}
                                </button>
                            ))}
                        </div>
                    ) : null}
                </div>
            </div>
            <div className="mt-1.5 flex items-center gap-1.5 px-1 text-[11px]" style={{ color: c.mute }}>
                <span className="size-1.5 rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                <span className="ml-auto" style={{ color: c.faint }}>
                    Enter to send
                </span>
            </div>
        </div>
    );
}

function AgentPanel() {
    const { chats, chat, selectChat, newChat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <aside className="flex w-[400px] shrink-0 flex-col border-l" style={{ background: c.chrome, borderColor: c.line }}>
            <div className="flex h-[35px] shrink-0 items-stretch border-b pr-1" style={{ borderColor: c.line }}>
                <div className="flex min-w-0 flex-1 items-stretch overflow-hidden">
                    {chats.map((item) => {
                        const active = item.id === chat.id;
                        return (
                            <button key={item.id} type="button" onClick={() => selectChat(item.id)} title={`${item.title}, ${item.model}`} className={`relative flex items-center gap-1.5 px-2.5 text-[12px] hover:text-[#f0f0f0] ${active ? "shrink-0" : "min-w-0"}`} style={{ color: active ? c.bright : c.mute }}>
                                {item.state !== "idle" ? <StateDot state={item.state} size={6} /> : null}
                                <span className="truncate">{item.title}</span>
                                {active ? <span className="absolute inset-x-2.5 bottom-0 h-px" style={{ background: c.accent }} /> : null}
                            </button>
                        );
                    })}
                </div>
                <button type="button" onClick={newChat} className="my-auto shrink-0 rounded p-1 hover:bg-white/[0.08]" aria-label="New chat" title="New chat">
                    <Plus className="size-4" />
                </button>
            </div>
            <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto">
                <div className="space-y-4 px-3.5 pb-5 pt-3.5">
                    {chat.messages.length === 0 ? (
                        <div className="pt-16 text-center text-[12.5px]" style={{ color: c.mute }}>
                            New chat in {terminalCwd}. Ask for a change.
                        </div>
                    ) : null}
                    {chat.messages.map((message) =>
                        message.role === "user" ? (
                            <div key={message.id} className="rounded-md border px-2.5 py-2 text-[13px] leading-[1.55]" style={{ borderColor: c.lineStrong, background: c.input, color: c.bright }}>
                                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} /> : null))}
                                <div className="mt-1 text-right text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                    {message.time}
                                </div>
                            </div>
                        ) : (
                            <div key={message.id} className="space-y-2.5 px-0.5" style={{ color: c.text }}>
                                {message.blocks.map((block, index) => (
                                    <Block key={index} block={block} id={`${message.id}-${index}`} />
                                ))}
                                <div className="flex items-center gap-2 text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                    <span>{chat.model}</span>
                                    <span>{message.time}</span>
                                    {message.seconds ? <span>{message.seconds}s</span> : null}
                                </div>
                            </div>
                        ),
                    )}
                    {chat.state === "working" ? (
                        <div className="flex items-center gap-2 px-0.5 text-[12.5px]" style={{ color: c.mute }}>
                            <span className="ide-pulse size-2 rounded-full" style={{ background: c.accentText }} /> Working
                        </div>
                    ) : null}
                </div>
            </div>
            <Composer />
        </aside>
    );
}

// Status bar ---------------------------------------------------------------------

function StatusBar() {
    const { workspace, activeFile, flash, model, effort } = useIde();
    const host = hosts[workspace.host];
    const running = checks.filter((check) => check.state === "running").length;
    const line = flash && flash.path === activeFile ? flash.line : 1;
    const item = "flex h-full items-center gap-1.5 px-2 hover:bg-white/[0.08]";
    return (
        <footer className="flex h-[22px] shrink-0 items-stretch border-t text-[12px]" style={{ background: c.chrome, borderColor: c.line, color: c.text }}>
            <span className="flex items-center gap-1.5 px-2.5 font-medium text-white" style={{ background: c.accent }} title="The code and the agents run on this machine">
                <Monitor className="size-3.5" />
                {host.name}
                <span className="size-1.5 rounded-full" style={{ background: host.color }} />
            </span>
            <span className={item}>
                <GitBranch className="size-3.5" />
                {workspace.branch}
            </span>
            <span className={item} title="No problems">
                <CircleX className="size-3.5" /> 0 problems
            </span>
            {running ? (
                <span className={item}>
                    <CircleDashed className="ide-pulse size-3.5" style={{ color: c.modified }} /> {running} check running
                </span>
            ) : null}
            <span className="ml-auto flex items-stretch">
                {activeFile ? (
                    <>
                        <span className={`${item} tabular-nums`}>Ln {line}, Col 1</span>
                        <span className={item}>Spaces: 4</span>
                        <span className={item}>UTF-8</span>
                        <span className={item}>{languageOf(activeFile)}</span>
                    </>
                ) : null}
                <span className={item}>
                    {model.name}, {effort}
                </span>
            </span>
        </footer>
    );
}

export default function CodeFirst() {
    const { sideTab, setSideTab, openSearch, searchFocusKey } = useIde();
    // The Workspaces view is local to this design. It stays in front until cmd-shift-F moves the search key.
    const [workspacesAt, setWorkspacesAt] = useState<number | null>(searchFocusKey);
    // Hiding the sidebar is undone by cmd-shift-F the same way, so search always shows.
    const [sideHiddenAt, setSideHiddenAt] = useState<number | null>(null);
    const [shown, setShown] = useState({ panel: true, agent: true });
    const view: View = workspacesAt === searchFocusKey ? "workspaces" : sideTab;
    const sideVisible = sideHiddenAt !== searchFocusKey;
    const pick = (next: View) => {
        if (next === view && sideVisible) {
            setSideHiddenAt(searchFocusKey);
            return;
        }
        setSideHiddenAt(null);
        if (next === "workspaces") {
            setWorkspacesAt(searchFocusKey);
        } else if (next === "search") {
            setWorkspacesAt(null);
            openSearch();
        } else {
            setWorkspacesAt(null);
            setSideTab(next);
        }
    };
    const toggle = (part: "side" | "panel" | "agent") => {
        if (part === "side") setSideHiddenAt(sideVisible ? searchFocusKey : null);
        else setShown((state) => ({ ...state, [part]: !state[part] }));
    };
    return (
        <div className="flex h-[100dvh] min-w-[1280px] flex-col overflow-hidden font-inter text-[13px] antialiased" style={{ background: c.chrome, color: c.mute, ["--sb-thumb" as string]: "rgba(121,121,121,0.4)" }}>
            <TitleBar shown={{ side: sideVisible, ...shown }} toggle={toggle} />
            <div className="flex min-h-0 flex-1">
                <ActivityBar view={sideVisible ? view : null} pick={pick} />
                {sideVisible ? (
                    <aside className="flex w-[304px] shrink-0 flex-col border-r" style={{ background: c.chrome, borderColor: c.line }}>
                        {view === "workspaces" ? <WorkspacesView /> : null}
                        {view === "files" ? <ExplorerView /> : null}
                        {view === "search" ? <SearchView /> : null}
                        {view === "changes" ? <ChangesView /> : null}
                        {view === "checks" ? <ChecksView /> : null}
                    </aside>
                ) : null}
                <main className="flex min-w-0 flex-1 flex-col">
                    <Editor />
                    {shown.panel ? <Panel close={() => setShown((state) => ({ ...state, panel: false }))} /> : null}
                </main>
                {shown.agent ? <AgentPanel /> : null}
            </div>
            <StatusBar />
        </div>
    );
}
