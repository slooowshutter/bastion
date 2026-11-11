"use client";

import {
    ArrowUp,
    Building2,
    Check,
    CheckCircle2,
    ChevronDown,
    ChevronLeft,
    ChevronRight,
    ChevronsUpDown,
    CircleDashed,
    CircleSlash,
    FileCode2,
    FileDiff,
    FileJson,
    FileText,
    Folder,
    FolderGit2,
    GitBranch,
    GitCompare,
    GitPullRequest,
    ListFilter,
    MessageSquare,
    MessagesSquare,
    Mic,
    PanelBottom,
    PanelLeft,
    PanelRight,
    Paperclip,
    Plus,
    Search,
    SquareTerminal,
    X,
    XCircle,
} from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { languageOf } from "../shared/code";
import {
    agentStateLabels,
    changes,
    checks,
    efforts,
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
    type Workspace,
} from "../shared/data";
import { useIde } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 14, "One Tree": one navigator holds everything, like Xcode. Organization, status, workspace,
// then its chats, files, changes and terminals. Select a node and the middle shows it. Facts sit in the inspector.

const c = {
    chrome: "#1f1f24",
    editor: "#292a30",
    bar: "#2b2c33",
    field: "#17171b",
    line: "rgba(0,0,0,0.42)",
    hair: "rgba(255,255,255,0.08)",
    text: "#dfdfe0",
    soft: "#a9a9b0",
    mute: "#7f8089",
    faint: "#5c5d66",
    blue: "#0a84ff",
    select: "#0b59c8",
    folder: "#62b6f7",
    add: "#67c47e",
    del: "#ff6961",
    amber: "#ffd60a",
    orange: "#ff9f0a",
    purple: "#bf8cff",
};

const codeTheme: CodeTheme = {
    fg: "#dfdfe0",
    comment: "#7f8c98",
    keyword: "#ff7ab2",
    string: "#ff8170",
    number: "#d9c97c",
    type: "#6bdfff",
    fn: "#78c2b3",
    prop: "#b281eb",
    punct: "#a9a9b0",
    gutter: "#5c5d66",
    gutterActive: "#dfdfe0",
    activeLine: "#2f3239",
    flash: "rgba(10,132,255,0.35)",
    link: "#4ea1ff",
    hoverBg: "#1f1f24",
    hoverBorder: "rgba(255,255,255,0.16)",
    hoverFg: "#dfdfe0",
};

const stateColor: Record<AgentState, string> = {
    working: c.amber,
    "needs-you": c.orange,
    idle: c.faint,
    unread: c.blue,
    error: c.del,
};

type View = "chat" | "file" | "diff" | "terminal";

function StateDot({ state, size = 7 }: { state: AgentState; size?: number }) {
    return <span className={`inline-block shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`} style={{ width: size, height: size, background: stateColor[state] }} title={agentStateLabels[state]} />;
}

function FileIcon({ path, className = "size-[14px]", color }: { path: string; className?: string; color?: string }) {
    if (path.endsWith(".json")) return <FileJson className={`shrink-0 ${className}`} style={{ color: color ?? c.amber }} />;
    if (path.endsWith(".md")) return <FileText className={`shrink-0 ${className}`} style={{ color: color ?? c.soft }} />;
    return <FileCode2 className={`shrink-0 ${className}`} style={{ color: color ?? c.folder }} />;
}

function Counts({ added, removed, className = "", plain = false }: { added: number; removed: number; className?: string; plain?: boolean }) {
    return (
        <span className={`shrink-0 font-sf-mono tabular-nums ${className}`}>
            <span style={{ color: plain ? "inherit" : c.add }}>+{compact(added)}</span> <span style={{ color: plain ? "inherit" : c.del }}>-{compact(removed)}</span>
        </span>
    );
}

function ToolbarButton({ label, active, onClick, children }: { label: string; active?: boolean; onClick?: () => void; children: React.ReactNode }) {
    return (
        <button type="button" onClick={onClick} aria-label={label} title={label} aria-pressed={active} className="flex h-7 w-8 items-center justify-center rounded-md hover:bg-white/[0.08]" style={{ color: active ? c.blue : c.soft }}>
            {children}
        </button>
    );
}

// Navigator -----------------------------------------------------------------------

function Row({
    depth,
    open,
    onToggle,
    onClick,
    selected = false,
    icon,
    label,
    right,
    strong = false,
    dim = false,
    mono = false,
}: {
    depth: number;
    open?: boolean;
    onToggle?: () => void;
    onClick: () => void;
    selected?: boolean;
    icon: React.ReactNode;
    label: string;
    right?: React.ReactNode;
    strong?: boolean;
    dim?: boolean;
    mono?: boolean;
}) {
    const ref = useRef<HTMLDivElement>(null);
    // Keep the selected node in sight when the tree grows above it.
    useEffect(() => {
        if (selected) ref.current?.scrollIntoView({ block: "nearest" });
    }, [selected]);
    return (
        <div
            ref={ref}
            className={`group flex h-[24px] items-center rounded-[5px] pr-1.5 text-[12.5px] ${selected ? "" : "hover:bg-white/[0.05]"}`}
            style={{ paddingLeft: 2 + depth * 12, background: selected ? c.select : undefined, color: selected ? "#ffffff" : dim ? c.mute : c.text }}
        >
            {onToggle ? (
                <button type="button" onClick={onToggle} aria-label={open ? `Collapse ${label}` : `Expand ${label}`} className="flex size-4 shrink-0 items-center justify-center">
                    <ChevronRight className={`size-[11px] transition-transform ${open ? "rotate-90" : ""}`} strokeWidth={2.75} style={{ color: selected ? "#ffffff" : c.mute }} />
                </button>
            ) : (
                <span className="w-4 shrink-0" />
            )}
            <button type="button" onClick={onClick} className="flex h-full min-w-0 flex-1 items-center gap-1.5 text-left">
                {icon}
                <span className={`truncate ${mono ? "font-sf-mono text-[12px]" : ""}`} style={{ fontWeight: strong ? 600 : 400 }}>
                    {label}
                </span>
                {right ? <span className="ml-auto flex shrink-0 items-center gap-1.5 pl-1.5 text-[11px]" style={{ color: selected ? "rgba(255,255,255,0.85)" : c.mute }}>{right}</span> : null}
            </button>
        </div>
    );
}

function FileRows({ nodes, depth, view, setView }: { nodes: TreeNode[]; depth: number; view: View; setView: (view: View) => void }) {
    const { expanded, toggleFolder, openFile, activeFile } = useIde();
    return (
        <>
            {nodes.map((node) => {
                const open = expanded.has(node.path);
                const selected = view === "file" && node.path === activeFile;
                return node.kind === "dir" ? (
                    <div key={node.path}>
                        <Row depth={depth} open={open} onToggle={() => toggleFolder(node.path)} onClick={() => toggleFolder(node.path)} icon={<Folder className="size-[14px] shrink-0" style={{ color: c.folder }} fill={c.folder} fillOpacity={0.25} />} label={node.name} />
                        {open && node.children ? <FileRows nodes={node.children} depth={depth + 1} view={view} setView={setView} /> : null}
                    </div>
                ) : (
                    <Row
                        key={node.path}
                        depth={depth}
                        selected={selected}
                        onClick={() => {
                            openFile(node.path);
                            setView("file");
                        }}
                        icon={<FileIcon path={node.path} color={selected ? "#ffffff" : undefined} />}
                        label={node.name}
                        right={node.mark ? <span className="font-sf-mono font-semibold" style={{ color: selected ? "#ffffff" : c.folder }}>{node.mark}</span> : null}
                    />
                );
            })}
        </>
    );
}

function WorkspaceNode({ row, depth, view, setView, open, toggle }: { row: Workspace; depth: number; view: View; setView: (view: View) => void; open: Set<string>; toggle: (id: string) => void }) {
    const { workspace, selectWorkspace, chats, chat, selectChat, newChat, selectedChange, setSelectedChange, terminalId, setTerminalId } = useIde();
    const active = row.id === workspace.id;
    const shown = active && !open.has("ws-closed");
    const host = hosts[row.host];
    const section = (id: string) => !open.has(`closed-${id}`);
    return (
        <div>
            <Row
                depth={depth}
                open={shown}
                onToggle={() => (active ? toggle("ws-closed") : selectWorkspace(row.id))}
                onClick={() => {
                    selectWorkspace(row.id);
                    if (active && !shown) toggle("ws-closed");
                }}
                icon={<FolderGit2 className="size-[14px] shrink-0" style={{ color: active ? c.blue : c.soft }} />}
                label={row.title}
                strong={active || row.agent === "needs-you" || row.agent === "unread"}
                right={
                    <>
                        {row.host !== "home" ? (
                            <span className="font-medium" style={{ color: host.color }}>
                                {host.short}
                            </span>
                        ) : null}
                        <Counts added={row.added} removed={row.removed} className="text-[10.5px]" />
                        <StateDot state={row.agent} />
                    </>
                }
            />
            {shown ? (
                <>
                    <Row
                        depth={depth + 1}
                        open={section("chats")}
                        onToggle={() => toggle("closed-chats")}
                        onClick={() => toggle("closed-chats")}
                        icon={<MessagesSquare className="size-[14px] shrink-0" style={{ color: c.purple }} />}
                        label="Chats"
                        right={<span className="tabular-nums">{chats.length}</span>}
                    />
                    {section("chats") ? (
                        <>
                            {chats.map((item) => {
                                const selected = view === "chat" && item.id === chat.id;
                                return (
                                    <Row
                                        key={item.id}
                                        depth={depth + 2}
                                        selected={selected}
                                        onClick={() => {
                                            selectChat(item.id);
                                            setView("chat");
                                        }}
                                        icon={<MessageSquare className="size-[14px] shrink-0" style={{ color: selected ? "#ffffff" : c.purple }} />}
                                        label={item.title}
                                        right={
                                            <>
                                                <span>{item.model}</span>
                                                {item.state !== "idle" ? <StateDot state={item.state} /> : null}
                                            </>
                                        }
                                    />
                                );
                            })}
                            <Row
                                depth={depth + 2}
                                dim
                                onClick={() => {
                                    newChat();
                                    setView("chat");
                                }}
                                icon={<Plus className="size-[14px] shrink-0" style={{ color: c.mute }} />}
                                label="New chat"
                            />
                        </>
                    ) : null}
                    <Row depth={depth + 1} open={section("files")} onToggle={() => toggle("closed-files")} onClick={() => toggle("closed-files")} icon={<Folder className="size-[14px] shrink-0" style={{ color: c.folder }} fill={c.folder} fillOpacity={0.25} />} label="Files" right={<span>{row.repo}</span>} />
                    {section("files") ? <FileRows nodes={fileTree} depth={depth + 2} view={view} setView={setView} /> : null}
                    <Row
                        depth={depth + 1}
                        open={section("changes")}
                        onToggle={() => toggle("closed-changes")}
                        onClick={() => toggle("closed-changes")}
                        icon={<GitCompare className="size-[14px] shrink-0" style={{ color: c.add }} />}
                        label="Changes"
                        right={<span className="tabular-nums">{changes.length}</span>}
                    />
                    {section("changes")
                        ? changes.map((item) => {
                              const selected = view === "diff" && item.path === selectedChange;
                              return (
                                  <Row
                                      key={item.path}
                                      depth={depth + 2}
                                      selected={selected}
                                      onClick={() => {
                                          setSelectedChange(item.path);
                                          setView("diff");
                                      }}
                                      icon={<FileDiff className="size-[14px] shrink-0" style={{ color: selected ? "#ffffff" : c.add }} />}
                                      label={baseName(item.path)}
                                      right={<Counts added={item.added} removed={item.removed} className="text-[10.5px]" plain={selected} />}
                                  />
                              );
                          })
                        : null}
                    <Row
                        depth={depth + 1}
                        open={section("terminals")}
                        onToggle={() => toggle("closed-terminals")}
                        onClick={() => toggle("closed-terminals")}
                        icon={<SquareTerminal className="size-[14px] shrink-0" style={{ color: c.soft }} />}
                        label="Terminals"
                        right={<span className="tabular-nums">{terminals.length}</span>}
                    />
                    {section("terminals")
                        ? terminals.map((item) => {
                              const selected = view === "terminal" && item.id === terminalId;
                              return (
                                  <Row
                                      key={item.id}
                                      depth={depth + 2}
                                      selected={selected}
                                      mono
                                      onClick={() => {
                                          setTerminalId(item.id);
                                          setView("terminal");
                                      }}
                                      icon={<SquareTerminal className="size-[14px] shrink-0" style={{ color: selected ? "#ffffff" : c.soft }} />}
                                      label={item.title}
                                      right={
                                          <>
                                              <span style={{ color: selected ? "#ffffff" : hosts[item.host].color }}>{hosts[item.host].name}</span>
                                              <span className="size-[7px] rounded-full" style={{ background: hosts[item.host].color }} />
                                          </>
                                      }
                                  />
                              );
                          })
                        : null}
                </>
            ) : null}
        </div>
    );
}

function TreeNavigator({ view, setView }: { view: View; setView: (view: View) => void }) {
    const { workspace } = useIde();
    // Ids in this set are folded. Files start folded so every workspace fits; opening a file unfolds them.
    const [open, setOpen] = useState<Set<string>>(new Set(["closed-files"]));
    const toggle = (id: string) =>
        setOpen((set) => {
            const next = new Set(set);
            if (next.has(id)) next.delete(id);
            else next.add(id);
            return next;
        });

    // Selecting a workspace from anywhere unfolds the path to it.
    useEffect(() => {
        setOpen((set) => {
            const next = new Set(set);
            next.delete(`org-${workspace.org}`);
            next.delete(`group-${workspace.org}-${workspace.status}`);
            next.delete("ws-closed");
            return next;
        });
    }, [workspace.id, workspace.org, workspace.status]);

    useEffect(() => {
        if (view !== "file") return;
        setOpen((set) => {
            if (!set.has("closed-files")) return set;
            const next = new Set(set);
            next.delete("closed-files");
            return next;
        });
    }, [view]);

    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-1.5 py-1.5">
            {organizations.map((org) => {
                const orgOpen = !open.has(`org-${org.id}`);
                const rows = workspaces.filter((row) => row.org === org.id);
                const loud = rows.filter((row) => row.agent === "needs-you" || row.agent === "error").length;
                return (
                    <div key={org.id}>
                        <Row
                            depth={0}
                            open={orgOpen}
                            onToggle={() => toggle(`org-${org.id}`)}
                            onClick={() => toggle(`org-${org.id}`)}
                            icon={<Building2 className="size-[14px] shrink-0" style={{ color: c.blue }} />}
                            label={org.name}
                            strong
                            right={
                                <>
                                    {loud ? <StateDot state="needs-you" /> : null}
                                    <span>
                                        {org.account}, <span className="tabular-nums">{org.usage}%</span>
                                    </span>
                                </>
                            }
                        />
                        {orgOpen
                            ? statusGroups.map((group) => {
                                  const inGroup = rows.filter((row) => row.status === group.id);
                                  if (!inGroup.length) return null;
                                  const id = `group-${org.id}-${group.id}`;
                                  const groupOpen = !open.has(id);
                                  return (
                                      <div key={group.id}>
                                          <Row
                                              depth={1}
                                              open={groupOpen}
                                              onToggle={() => toggle(id)}
                                              onClick={() => toggle(id)}
                                              dim
                                              icon={
                                                  group.id === "done" ? (
                                                      <CheckCircle2 className="size-[14px] shrink-0" style={{ color: c.add }} />
                                                  ) : group.id === "in-review" ? (
                                                      <GitPullRequest className="size-[14px] shrink-0" style={{ color: c.purple }} />
                                                  ) : (
                                                      <CircleDashed className="size-[14px] shrink-0" style={{ color: c.orange }} />
                                                  )
                                              }
                                              label={group.label}
                                              right={<span className="tabular-nums">{inGroup.length}</span>}
                                          />
                                          {groupOpen ? inGroup.map((row) => <WorkspaceNode key={row.id} row={row} depth={2} view={view} setView={setView} open={open} toggle={toggle} />) : null}
                                      </div>
                                  );
                              })
                            : null}
                    </div>
                );
            })}
        </div>
    );
}

function FindNavigator() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="px-2.5 pt-2">
                <div className="flex items-center gap-1 text-[11.5px]" style={{ color: c.soft }}>
                    Find <ChevronRight className="size-3" style={{ color: c.faint }} /> Text <ChevronRight className="size-3" style={{ color: c.faint }} /> Containing
                </div>
                <div className="mt-1.5 flex h-[26px] items-center gap-1.5 rounded-md px-2 focus-within:shadow-[0_0_0_3px_rgba(10,132,255,0.4)]" style={{ background: c.field, boxShadow: `inset 0 0 0 1px ${c.hair}` }}>
                    <Search className="size-3 shrink-0" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Text"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent text-[12.5px] outline-none placeholder:text-[#5c5d66]"
                        style={{ color: c.text }}
                    />
                </div>
                <div className="flex h-7 items-center justify-between text-[11px]" style={{ color: c.mute }}>
                    <span>In workspace, ignoring case</span>
                    <span className="tabular-nums">
                        {resultCount} results in {results.length} files
                    </span>
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto border-t px-1.5 py-1" style={{ borderColor: c.line }}>
                {results.map((file) => (
                    <div key={file.path}>
                        <div className="flex h-[24px] items-center gap-1.5 px-1 text-[12.5px]" style={{ color: c.text }} title={file.path}>
                            <ChevronDown className="size-[11px] shrink-0" strokeWidth={2.75} style={{ color: c.mute }} />
                            <FileIcon path={file.path} />
                            <span className="shrink-0 font-semibold">{baseName(file.path)}</span>
                            <span className="truncate text-[11px]" style={{ color: c.mute }}>
                                {dirName(file.path)}
                            </span>
                            <span className="ml-auto shrink-0 rounded-full px-1.5 text-[10.5px] tabular-nums" style={{ background: "rgba(255,255,255,0.08)", color: c.soft }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-[24px] w-full items-center gap-2 rounded-[5px] pl-[26px] pr-1.5 text-left hover:bg-white/[0.05]">
                                <span className="flex size-[14px] shrink-0 items-center justify-center rounded-[3px] text-[9px] font-bold" style={{ background: "rgba(255,255,255,0.1)", color: c.soft }}>
                                    T
                                </span>
                                <span className="truncate font-sf-mono text-[11.5px]" style={{ color: c.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[2px] bg-[#ffd60a]/25 font-semibold text-white" />
                                </span>
                                <span className="ml-auto shrink-0 pl-1 font-sf-mono text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                    {match.line}
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
                {results.length === 0 ? (
                    <div className="px-2 pt-6 text-center text-[12px]" style={{ color: c.mute }}>
                        No results. Type 2 letters or more.
                    </div>
                ) : null}
            </div>
        </div>
    );
}

function Navigator({ view, setView }: { view: View; setView: (view: View) => void }) {
    const { sideTab, setSideTab, openSearch } = useIde();
    const finding = sideTab === "search";
    return (
        <aside className="flex w-[300px] shrink-0 flex-col border-r" style={{ background: c.chrome, borderColor: c.line }}>
            <div className="flex h-[30px] shrink-0 items-center justify-center gap-1 border-b" style={{ borderColor: c.line }}>
                <button type="button" onClick={() => setSideTab("files")} aria-label="Workspace navigator" title="Workspace navigator" aria-pressed={!finding} className="flex h-[22px] w-8 items-center justify-center rounded-[5px] hover:bg-white/[0.07]" style={{ color: finding ? c.mute : c.blue }}>
                    <Folder className="size-[15px]" fill={finding ? "none" : c.blue} fillOpacity={0.3} />
                </button>
                <button type="button" onClick={openSearch} aria-label="Find navigator" title="Find navigator (cmd-shift-F)" aria-pressed={finding} className="flex h-[22px] w-8 items-center justify-center rounded-[5px] hover:bg-white/[0.07]" style={{ color: finding ? c.blue : c.mute }}>
                    <Search className="size-[15px]" strokeWidth={finding ? 2.5 : 2} />
                </button>
            </div>
            {finding ? <FindNavigator /> : <TreeNavigator view={view} setView={setView} />}
            <div className="flex h-[30px] shrink-0 items-center gap-1.5 border-t px-2" style={{ borderColor: c.line }}>
                <button type="button" className="flex size-5 items-center justify-center rounded hover:bg-white/[0.08]" style={{ color: c.soft }} aria-label="New workspace" title="New workspace">
                    <Plus className="size-3.5" />
                </button>
                <div className="flex h-[22px] flex-1 items-center gap-1.5 rounded-md px-1.5 text-[11.5px]" style={{ background: c.field, color: c.faint, boxShadow: `inset 0 0 0 1px ${c.hair}` }}>
                    <ListFilter className="size-3" /> Filter
                </div>
            </div>
        </aside>
    );
}

// Chat ------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    return (
        <div className="flex h-[22px] items-center gap-2 text-[12px]">
            <span className="w-[52px] shrink-0" style={{ color: c.mute }}>
                {call.kind === "read" ? "Read" : call.kind === "edit" ? "Edited" : call.kind === "search" ? "Searched" : "Ran"}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="flex min-w-0 items-center gap-1.5 hover:underline" style={{ color: c.text }}>
                    <FileIcon path={call.path} className="size-3" />
                    <span className="truncate font-sf-mono text-[11.5px]">{baseName(call.path)}</span>
                </button>
            ) : (
                <span className="truncate font-sf-mono text-[11.5px]" style={{ color: c.text }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 font-sf-mono text-[11px] tabular-nums" style={{ color: c.mute }}>
                {call.kind === "read" ? (
                    call.lines
                ) : call.kind === "search" ? (
                    `${call.hits} hits`
                ) : call.kind === "edit" ? (
                    <Counts added={call.added} removed={call.removed} />
                ) : (
                    <>
                        <span style={{ color: call.ok ? c.add : c.del }}>{call.result}</span> {call.seconds}s
                    </>
                )}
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
                className="space-y-2 text-[13.5px] leading-[1.6]"
                codeClassName="rounded-[4px] bg-black/30 px-1 py-px font-sf-mono text-[12px] text-[#dfdfe0]"
                linkClassName="font-sf-mono text-[12px] text-[#4ea1ff] hover:underline"
                boldClassName="font-semibold text-white"
                bulletClassName="text-[#7f8089]"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-1.5 text-[12px]" style={{ color: c.mute }}>
                <CircleDashed className="size-3 shrink-0" />
                <span className="shrink-0">Thought for {block.seconds}s</span>
                <span className="truncate" style={{ color: c.faint }}>
                    {block.text}
                </span>
            </div>
        );
    }
    if (block.type === "tools") {
        const open = openTools.has(id);
        const only = block.calls.length === 1 ? block.calls[0] : null;
        return (
            <div className="rounded-lg" style={{ background: "rgba(0,0,0,0.2)", boxShadow: `inset 0 0 0 1px ${c.hair}` }}>
                <button type="button" onClick={() => toggleTools(id)} className="flex h-[30px] w-full items-center gap-1.5 px-2.5 text-left text-[12px]" style={{ color: c.text }}>
                    <ChevronRight className={`size-[11px] shrink-0 transition-transform ${open ? "rotate-90" : ""}`} strokeWidth={2.75} style={{ color: c.mute }} />
                    <span className="shrink-0 font-medium">{block.summary}</span>
                    {!open && !only ? (
                        <span className="truncate pl-1 font-sf-mono text-[11px]" style={{ color: c.mute }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join(", ")}
                        </span>
                    ) : null}
                    {only && only.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1" style={{ color: only.ok ? c.add : c.del }}>
                            <CheckCircle2 className="size-3.5" /> {only.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="border-t px-2.5 py-1.5 pl-[27px]" style={{ borderColor: c.hair }}>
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
        <div className="rounded-[10px] p-3.5" style={{ background: c.chrome, boxShadow: `inset 0 0 0 1px ${pending ? "rgba(255,159,10,0.5)" : c.hair}` }}>
            <div className="flex items-start gap-3">
                <span className="flex size-9 shrink-0 items-center justify-center rounded-lg" style={{ background: pending ? "rgba(255,159,10,0.16)" : "rgba(255,255,255,0.06)" }}>
                    <SquareTerminal className="size-5" style={{ color: pending ? c.orange : c.mute }} />
                </span>
                <div className="min-w-0 flex-1">
                    <div className="text-[13px] font-semibold" style={{ color: "#ffffff" }}>
                        {block.title} on {host.name}?
                    </div>
                    <div className="mt-0.5 flex items-center gap-1.5 text-[11.5px]" style={{ color: c.mute }}>
                        <span className="size-[7px] rounded-full" style={{ background: host.color }} /> The agent waits until you answer.
                    </div>
                    <div className="mt-2.5 rounded-md px-2.5 py-1.5 font-sf-mono text-[12px]" style={{ background: c.field, color: c.text, boxShadow: `inset 0 0 0 1px ${c.hair}` }}>
                        <span style={{ color: c.faint }}>$ </span>
                        {block.command}
                    </div>
                    {pending ? (
                        <div className="mt-3 flex items-center justify-end gap-2">
                            <button type="button" onClick={() => answerApproval("denied")} className="h-[26px] rounded-md px-3.5 text-[12.5px] hover:brightness-125" style={{ background: "#48484f", color: "#ffffff" }}>
                                Deny
                            </button>
                            <button type="button" onClick={() => answerApproval("always")} className="h-[26px] rounded-md px-3.5 text-[12.5px] hover:brightness-125" style={{ background: "#48484f", color: "#ffffff" }}>
                                Always allow
                            </button>
                            <button type="button" onClick={() => answerApproval("allowed")} className="h-[26px] rounded-md px-4 text-[12.5px] font-medium hover:brightness-110" style={{ background: c.blue, color: "#ffffff" }}>
                                Allow
                            </button>
                        </div>
                    ) : (
                        <div className="mt-2.5 flex items-center gap-1.5 text-[12px] font-medium" style={{ color: approval === "denied" ? c.del : c.add }}>
                            {approval === "denied" ? <XCircle className="size-3.5" /> : <CheckCircle2 className="size-3.5" />}
                            {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                        </div>
                    )}
                </div>
            </div>
        </div>
    );
}

function ChatView() {
    const { chat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto">
            <div className="mx-auto max-w-[700px] space-y-5 px-6 pb-5 pt-5">
                {chat.messages.length === 0 ? (
                    <div className="pt-16 text-center text-[13px]" style={{ color: c.mute }}>
                        New chat in {terminalCwd}. Ask for a change.
                    </div>
                ) : null}
                {chat.messages.map((message) =>
                    message.role === "user" ? (
                        <div key={message.id} className="flex flex-col items-end gap-1">
                            <div className="max-w-[82%] rounded-[16px] px-3.5 py-2 text-[13.5px] leading-[1.5] text-white" style={{ background: c.select }}>
                                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} /> : null))}
                            </div>
                            <span className="pr-1 text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                {message.time}
                            </span>
                        </div>
                    ) : (
                        <div key={message.id} className="space-y-2.5" style={{ color: c.text }}>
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
                    <div className="flex items-center gap-2 text-[12.5px]" style={{ color: c.soft }}>
                        <span className="ide-pulse size-2 rounded-full" style={{ background: c.amber }} /> Working
                    </div>
                ) : null}
            </div>
        </div>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const host = hosts[workspace.host];
    const menuStyle = { background: "rgba(40,40,46,0.98)", boxShadow: "0 0 0 1px rgba(255,255,255,0.14), 0 0 0 1.5px rgba(0,0,0,0.6), 0 18px 40px rgba(0,0,0,0.55)" };
    return (
        <div className="shrink-0 px-6 pb-3.5">
            <div className="mx-auto max-w-[700px] rounded-[10px] focus-within:shadow-[0_0_0_3px_rgba(10,132,255,0.35)]" style={{ background: c.chrome, boxShadow: `inset 0 0 0 1px ${c.hair}` }}>
                <textarea
                    value={draft}
                    onChange={(event) => setDraft(event.target.value)}
                    onKeyDown={(event) => {
                        if (event.key === "Enter" && !event.shiftKey) {
                            event.preventDefault();
                            send();
                        }
                    }}
                    rows={2}
                    placeholder="Ask for a change, @ for files, / for skills"
                    className="block w-full resize-none bg-transparent px-3 pt-2.5 text-[13.5px] leading-[1.5] outline-none placeholder:text-[#5c5d66]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex items-center gap-1.5 px-2 pb-2 pt-0.5 text-[12px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex h-[22px] items-center gap-1 rounded-[5px] pl-2 pr-1 hover:brightness-125" style={{ background: "#3a3a41", color: c.text }} aria-label="Choose model">
                        {model.name}
                        <ChevronsUpDown className="size-3" style={{ color: c.soft }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex h-[22px] items-center gap-1 rounded-[5px] pl-2 pr-1 hover:brightness-125" style={{ background: "#3a3a41", color: c.text }} aria-label="Choose effort">
                        {effort}
                        <ChevronsUpDown className="size-3" style={{ color: c.soft }} />
                    </button>
                    <button type="button" className="flex size-[22px] items-center justify-center rounded-[5px] hover:bg-white/[0.08]" style={{ color: c.soft }} aria-label="Attach">
                        <Paperclip className="size-3.5" />
                    </button>
                    <button type="button" className="flex size-[22px] items-center justify-center rounded-[5px] hover:bg-white/[0.08]" style={{ color: c.soft }} aria-label="Dictate">
                        <Mic className="size-3.5" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11.5px]" style={{ color: c.mute }}>
                        <span className="size-[7px] rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                    </span>
                    <button type="button" onClick={send} className="flex size-[22px] items-center justify-center rounded-full text-white transition-colors" style={{ background: draft.trim() ? c.blue : "#48484f" }} aria-label="Send">
                        <ArrowUp className="size-3.5" strokeWidth={2.5} />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+4px)] left-2 z-30 w-[340px] rounded-[9px] p-[5px]" style={menuStyle}>
                            {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                                <div key={agent}>
                                    {index > 0 ? <div className="mx-2 my-[5px] h-px" style={{ background: "rgba(255,255,255,0.1)" }} /> : null}
                                    <div className="px-[22px] py-[3px] text-[11px] font-semibold" style={{ color: c.mute }}>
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
                                                className="group flex h-[24px] w-full items-center rounded-[5px] pr-2 text-left text-[13px] hover:bg-[#0a84ff]"
                                                style={{ color: c.text }}
                                            >
                                                <span className="flex w-[22px] shrink-0 items-center justify-center">{item.id === model.id ? <Check className="size-3" strokeWidth={3} /> : null}</span>
                                                <span className="shrink-0 whitespace-nowrap group-hover:text-white">{item.name}</span>
                                                <span className="ml-auto min-w-0 truncate pl-3 text-[11.5px] group-hover:text-white/80" style={{ color: c.mute }}>
                                                    {item.note}
                                                </span>
                                            </button>
                                        ))}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+4px)] left-[92px] z-30 w-[150px] rounded-[9px] p-[5px]" style={menuStyle}>
                            {efforts.map((item) => (
                                <button
                                    key={item}
                                    type="button"
                                    onClick={() => {
                                        setEffort(item);
                                        setMenu(null);
                                    }}
                                    className="flex h-[24px] w-full items-center rounded-[5px] pr-2 text-left text-[13px] hover:bg-[#0a84ff] hover:text-white"
                                    style={{ color: c.text }}
                                >
                                    <span className="flex w-[22px] shrink-0 items-center justify-center">{item === effort ? <Check className="size-3" strokeWidth={3} /> : null}</span>
                                    {item}
                                </button>
                            ))}
                        </div>
                    ) : null}
                </div>
            </div>
        </div>
    );
}

// Center: tabs, jump bar, content, debug area -----------------------------------------

function TerminalBody({ large = false }: { large?: boolean }) {
    const { terminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const host = hosts[terminal.host];
    return (
        <div className={`min-h-0 flex-1 overflow-y-auto font-sf-mono ${large ? "px-5 py-4 text-[12.5px] leading-[20px]" : "px-3 py-2 text-[11.5px] leading-[17px]"}`} style={{ background: c.chrome }}>
            {terminal.lines.map((line, index) =>
                line.kind === "prompt" ? (
                    <div key={index} className="mt-1 whitespace-pre-wrap break-all first:mt-0">
                        <span style={{ color: host.color }}>marc@{host.name.toLowerCase().replace(" ", "-")}</span> <span style={{ color: c.folder }}>{terminalCwd}</span> <span style={{ color: c.mute }}>({workspace.branch}) %</span>{" "}
                        <span style={{ color: "#ffffff" }}>{line.text}</span>
                    </div>
                ) : (
                    <div key={index} className={`whitespace-pre-wrap break-all ${large ? "min-h-[20px]" : "min-h-[17px]"}`} style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.faint : line.kind === "head" ? "#ffffff" : c.soft }}>
                        {line.text}
                    </div>
                ),
            )}
            <div className="mt-1">
                <span style={{ color: host.color }}>marc@{host.name.toLowerCase().replace(" ", "-")}</span> <span style={{ color: c.folder }}>{terminalCwd}</span> <span style={{ color: c.mute }}>%</span>{" "}
                <span className="ide-caret inline-block h-[13px] w-[7px] translate-y-[2px]" style={{ background: c.soft }} />
            </div>
        </div>
    );
}

function DebugArea({ onHide }: { onHide: () => void }) {
    const { terminalId, setTerminalId } = useIde();
    return (
        <div className="flex h-[196px] shrink-0 flex-col border-t" style={{ borderColor: c.line }}>
            <div className="flex h-[26px] shrink-0 items-center gap-1 border-b px-2" style={{ background: c.bar, borderColor: c.line }}>
                <button type="button" onClick={onHide} className="flex size-5 items-center justify-center rounded hover:bg-white/[0.08]" style={{ color: c.blue }} aria-label="Hide the terminal area" title="Hide the terminal area">
                    <ChevronDown className="size-3.5" strokeWidth={2.5} />
                </button>
                {terminals.map((item) => {
                    const active = item.id === terminalId;
                    return (
                        <button key={item.id} type="button" onClick={() => setTerminalId(item.id)} className={`flex h-5 items-center gap-1.5 rounded-[5px] px-2 text-[11.5px] ${active ? "" : "hover:bg-white/[0.06]"}`} style={{ background: active ? "rgba(255,255,255,0.12)" : undefined, color: active ? "#ffffff" : c.soft }}>
                            <span className="size-[7px] rounded-full" style={{ background: hosts[item.host].color }} />
                            <span className="font-sf-mono text-[11px]">{item.title}</span>
                            <span style={{ color: hosts[item.host].color }}>{hosts[item.host].name}</span>
                        </button>
                    );
                })}
                <button type="button" className="flex size-5 items-center justify-center rounded hover:bg-white/[0.08]" style={{ color: c.soft }} aria-label="New terminal">
                    <Plus className="size-3.5" />
                </button>
                <span className="ml-auto text-[11px]" style={{ color: c.mute }}>
                    zsh, 120 x 9
                </span>
            </div>
            <TerminalBody />
        </div>
    );
}

function DiffView() {
    const { selectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="min-h-0 flex-1 overflow-auto font-sf-mono text-[12.5px] leading-[20px]" style={{ background: c.editor }}>
            <div className="min-w-max pb-16 pt-1">
                {change.diff.map((line, index) =>
                    line.kind === "hunk" ? (
                        <div key={index} className="my-1 whitespace-pre px-4 py-0.5 text-[11.5px]" style={{ color: c.soft, background: "rgba(255,255,255,0.05)" }}>
                            {line.text}
                        </div>
                    ) : (
                        <button
                            key={index}
                            type="button"
                            title="Open this line in the editor"
                            onClick={() => line.newLine && openFile(change.path, line.newLine)}
                            className="flex w-full whitespace-pre text-left hover:brightness-125"
                            style={{ background: line.kind === "add" ? "rgba(103,196,126,0.14)" : line.kind === "del" ? "rgba(255,105,97,0.14)" : undefined, color: line.kind === "context" ? c.soft : c.text }}
                        >
                            <span className="w-11 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                {line.oldLine ?? ""}
                            </span>
                            <span className="w-11 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                {line.newLine ?? ""}
                            </span>
                            <span className="w-[3px] shrink-0 self-stretch" style={{ background: line.kind === "add" ? c.add : line.kind === "del" ? c.del : "transparent" }} />
                            <span className="pl-4 pr-8">{line.text}</span>
                        </button>
                    ),
                )}
            </div>
        </div>
    );
}

function Center({ view, setView, debugOpen, setDebugOpen }: { view: View; setView: (view: View) => void; debugOpen: boolean; setDebugOpen: (open: boolean) => void }) {
    const { workspace, chats, chat, selectChat, newChat, openFiles, activeFile, openFile, closeFile, canGoBack, goBack, selectedChange, terminalId } = useIde();
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const shown: View = view === "file" && !activeFile ? "chat" : view;
    const crumbs: { label: string; icon: React.ReactNode }[] = [
        { label: org.name, icon: <Building2 className="size-3" style={{ color: c.blue }} /> },
        { label: workspace.title, icon: <FolderGit2 className="size-3" style={{ color: c.blue }} /> },
    ];
    if (shown === "chat") crumbs.push({ label: "Chats", icon: <MessagesSquare className="size-3" style={{ color: c.purple }} /> }, { label: chat.title, icon: <MessageSquare className="size-3" style={{ color: c.purple }} /> });
    if (shown === "terminal") crumbs.push({ label: "Terminals", icon: <SquareTerminal className="size-3" style={{ color: c.soft }} /> }, { label: `${terminal.title} on ${hosts[terminal.host].name}`, icon: <span className="size-[7px] rounded-full" style={{ background: hosts[terminal.host].color }} /> });
    if (shown === "diff") crumbs.push({ label: "Changes", icon: <GitCompare className="size-3" style={{ color: c.add }} /> }, { label: baseName(selectedChange), icon: <FileDiff className="size-3" style={{ color: c.add }} /> });
    if (shown === "file" && activeFile) {
        const parts = activeFile.split("/");
        parts.slice(-3).forEach((part, index, list) => crumbs.push({ label: part, icon: index === list.length - 1 ? <FileIcon path={activeFile} className="size-3" /> : <Folder className="size-3" style={{ color: c.folder }} fill={c.folder} fillOpacity={0.25} /> }));
    }
    return (
        <main className="flex min-w-0 flex-1 flex-col" style={{ background: c.editor }}>
            <div className="flex h-[28px] shrink-0 items-stretch border-b" style={{ background: c.chrome, borderColor: c.line }}>
                {chats.map((item) => {
                    const active = shown === "chat" && item.id === chat.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => {
                                selectChat(item.id);
                                setView("chat");
                            }}
                            className={`flex min-w-0 max-w-[190px] flex-1 items-center justify-center gap-1.5 border-r px-2 text-[12px] ${active ? "" : "hover:bg-white/[0.04]"}`}
                            style={{ borderColor: c.line, background: active ? c.editor : undefined, color: active ? "#ffffff" : c.mute }}
                        >
                            <MessageSquare className="size-3 shrink-0" style={{ color: active ? c.purple : c.faint }} />
                            <span className="truncate">{item.title}</span>
                            {item.state !== "idle" ? <StateDot state={item.state} size={6} /> : null}
                        </button>
                    );
                })}
                <button type="button" onClick={() => { newChat(); setView("chat"); }} className="flex w-8 shrink-0 items-center justify-center border-r hover:bg-white/[0.06]" style={{ borderColor: c.line, color: c.soft }} aria-label="New chat" title="New chat">
                    <Plus className="size-3.5" />
                </button>
                {openFiles.map((path) => {
                    const active = shown === "file" && path === activeFile;
                    return (
                        <div key={path} className={`group relative flex min-w-0 max-w-[190px] flex-1 items-center justify-center border-r text-[12px] ${active ? "" : "hover:bg-white/[0.04]"}`} style={{ borderColor: c.line, background: active ? c.editor : undefined, color: active ? "#ffffff" : c.mute }}>
                            <button type="button" onClick={() => closeFile(path)} className="absolute left-1.5 flex size-4 items-center justify-center rounded opacity-0 hover:bg-white/[0.14] group-hover:opacity-100" aria-label={`Close ${baseName(path)}`}>
                                <X className="size-3" />
                            </button>
                            <button
                                type="button"
                                onClick={() => {
                                    openFile(path);
                                    setView("file");
                                }}
                                className="flex h-full min-w-0 flex-1 items-center justify-center gap-1.5 px-6"
                            >
                                <FileIcon path={path} className="size-3" />
                                <span className="truncate">{baseName(path)}</span>
                            </button>
                        </div>
                    );
                })}
                <span className="flex-1" />
            </div>
            <div className="flex h-[26px] shrink-0 items-center gap-0.5 border-b px-1.5 text-[11.5px]" style={{ borderColor: c.line, background: c.editor, color: c.soft }}>
                <button type="button" disabled={!canGoBack} onClick={goBack} className="flex size-5 items-center justify-center rounded hover:bg-white/[0.08] disabled:opacity-30" aria-label="Go back" title="Go back">
                    <ChevronLeft className="size-3.5" strokeWidth={2.5} />
                </button>
                <span className="flex size-5 items-center justify-center opacity-30">
                    <ChevronRight className="size-3.5" strokeWidth={2.5} />
                </span>
                <span className="ml-1 flex min-w-0 items-center overflow-hidden whitespace-nowrap">
                    {crumbs.map((crumb, index) => (
                        <span key={index} className="flex shrink-0 items-center">
                            {index > 0 ? <ChevronRight className="mx-1 size-3" style={{ color: c.faint }} /> : null}
                            <span className="flex items-center gap-1.5" style={{ color: index === crumbs.length - 1 ? c.text : c.soft }}>
                                {crumb.icon}
                                {crumb.label}
                            </span>
                        </span>
                    ))}
                </span>
                {shown === "file" ? (
                    <span className="ml-auto flex shrink-0 items-center gap-1.5 pl-3 pr-1 text-[11px]" style={{ color: c.mute }}>
                        <kbd className="rounded-[4px] px-1 font-system text-[10.5px]" style={{ background: "rgba(255,255,255,0.1)", color: c.soft }}>
                            {"⌘"}
                        </kbd>
                        click a name to jump to its definition
                    </span>
                ) : null}
                {shown === "diff" ? (
                    <span className="ml-auto shrink-0 pl-3 pr-1 text-[11px]" style={{ color: c.mute }}>
                        Click a line to open it in the editor
                    </span>
                ) : null}
            </div>
            {shown === "chat" ? (
                <>
                    <ChatView />
                    <Composer />
                </>
            ) : null}
            {shown === "file" && activeFile ? (
                <>
                    <div className="min-h-0 flex-1 overflow-auto">
                        <CodeView path={activeFile} theme={codeTheme} className="font-sf-mono text-[12.5px] leading-[20px]" gutterWidth={52} padTop={8} />
                    </div>
                    <div className="flex h-[22px] shrink-0 items-center gap-4 border-t px-3 text-[11px]" style={{ borderColor: c.line, color: c.mute, background: c.editor }}>
                        <span>{languageOf(activeFile)}</span>
                        <span>4 spaces</span>
                        <span className="ml-auto flex items-center gap-1.5">
                            <span className="size-[7px] rounded-full" style={{ background: hosts[workspace.host].color }} /> Saved on {hosts[workspace.host].name}
                        </span>
                    </div>
                </>
            ) : null}
            {shown === "diff" ? <DiffView /> : null}
            {shown === "terminal" ? <TerminalBody large /> : null}
            {debugOpen && shown !== "terminal" ? <DebugArea onHide={() => setDebugOpen(false)} /> : null}
        </main>
    );
}

// Inspector -----------------------------------------------------------------------

function Field({ label, children }: { label: string; children: React.ReactNode }) {
    return (
        <div className="flex min-h-[24px] items-center gap-2 py-[2px] text-[12px]">
            <span className="w-[68px] shrink-0 text-right" style={{ color: c.soft }}>
                {label}
            </span>
            <div className="min-w-0 flex-1" style={{ color: c.text }}>
                {children}
            </div>
        </div>
    );
}

function Popup({ label, value, onChange, children }: { label: string; value: string; onChange: (value: string) => void; children: React.ReactNode }) {
    return (
        <div className="relative">
            <select aria-label={label} value={value} onChange={(event) => onChange(event.target.value)} className="h-[22px] w-full appearance-none truncate rounded-[5px] pl-2 pr-6 font-system text-[12px] outline-none focus:shadow-[0_0_0_3px_rgba(10,132,255,0.4)]" style={{ background: "#3a3a41", color: c.text }}>
                {children}
            </select>
            <span className="pointer-events-none absolute right-[3px] top-[3px] flex size-4 items-center justify-center rounded-[4px]" style={{ background: c.blue }}>
                <ChevronsUpDown className="size-2.5 text-white" strokeWidth={3} />
            </span>
        </div>
    );
}

function Section({ title, children }: { title: string; children: React.ReactNode }) {
    return (
        <section className="border-b px-3 pb-3 pt-2.5" style={{ borderColor: c.line }}>
            <h3 className="pb-1.5 text-[12px] font-bold" style={{ color: c.text }}>
                {title}
            </h3>
            {children}
        </section>
    );
}

function Inspector() {
    const { workspace, model, setModel, effort, setEffort, chat } = useIde();
    const host = hosts[workspace.host];
    const group = statusGroups.find((item) => item.id === workspace.status) ?? statusGroups[0];
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    return (
        <aside className="flex w-[284px] shrink-0 flex-col overflow-y-auto border-l" style={{ background: c.chrome, borderColor: c.line }}>
            <div className="flex h-[30px] shrink-0 items-center justify-center border-b text-[11.5px] font-semibold" style={{ borderColor: c.line, color: c.soft }}>
                Workspace Inspector
            </div>
            <Section title="Identity">
                <Field label="Name">
                    <div className="truncate rounded-[5px] px-2 py-[3px]" style={{ background: c.field, boxShadow: `inset 0 0 0 1px ${c.hair}` }}>
                        {workspace.title}
                    </div>
                </Field>
                <Field label="Status">
                    <span className="flex items-center gap-1.5">
                        <StateDot state={workspace.agent} /> {group.label}, {agentStateLabels[workspace.agent].toLowerCase()}
                    </span>
                </Field>
                <Field label="Account">
                    <span className="truncate">
                        {org.name}, {org.account}
                    </span>
                </Field>
                <Field label="Usage">
                    <span className="flex items-center gap-2">
                        <span className="h-[5px] flex-1 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.1)" }}>
                            <span className="block h-full rounded-full" style={{ width: `${org.usage}%`, background: c.blue }} />
                        </span>
                        <span className="tabular-nums" style={{ color: c.soft }}>
                            {org.usage}%
                        </span>
                    </span>
                </Field>
            </Section>
            <Section title="Source Control">
                <Field label="Repository">{workspace.repo}</Field>
                <Field label="Branch">
                    <span className="flex items-start gap-1.5 font-sf-mono text-[11px] leading-[16px]">
                        <GitBranch className="mt-[2px] size-3 shrink-0" style={{ color: c.soft }} />
                        <span className="break-all">{workspace.branch}</span>
                    </span>
                </Field>
                <Field label="Changes">
                    <Counts added={workspace.added} removed={workspace.removed} className="text-[11.5px]" /> <span style={{ color: c.mute }}>in {changes.length} files</span>
                </Field>
                <Field label="Pull request">
                    {workspace.pr ? (
                        <span className="flex items-center gap-1.5" style={{ color: "#4ea1ff" }}>
                            <GitPullRequest className="size-3" /> #{workspace.pr}
                        </span>
                    ) : (
                        <button type="button" className="h-[22px] rounded-[5px] px-2.5 text-[12px] hover:brightness-125" style={{ background: "#48484f", color: "#ffffff" }}>
                            Create PR
                        </button>
                    )}
                </Field>
            </Section>
            <Section title="Machine">
                <Field label="Runs on">
                    <span className="flex items-center gap-1.5">
                        <span className="size-[7px] rounded-full" style={{ background: host.color }} /> {host.name}
                    </span>
                </Field>
                <Field label="Terminals">
                    <span className="flex flex-col">
                        {terminals.map((item) => (
                            <span key={item.id} className="flex items-center gap-1.5">
                                <span className="size-[7px] rounded-full" style={{ background: hosts[item.host].color }} />
                                <span className="font-sf-mono text-[11px]">{item.title}</span>
                                <span style={{ color: c.mute }}>{hosts[item.host].name}</span>
                            </span>
                        ))}
                    </span>
                </Field>
            </Section>
            <Section title="Agent">
                <Field label="Chat">
                    <span className="truncate">{chat.title}</span>
                </Field>
                <Field label="Model">
                    <Popup label="Model" value={model.id} onChange={setModel}>
                        {(["Claude Code", "OpenCode"] as const).map((agent) => (
                            <optgroup key={agent} label={agent}>
                                {models
                                    .filter((item) => item.agent === agent)
                                    .map((item) => (
                                        <option key={item.id} value={item.id}>
                                            {item.name}
                                        </option>
                                    ))}
                            </optgroup>
                        ))}
                    </Popup>
                </Field>
                <Field label="Effort">
                    <Popup label="Effort" value={effort} onChange={(value) => setEffort(efforts.find((item) => item === value) ?? effort)}>
                        {efforts.map((item) => (
                            <option key={item} value={item}>
                                {item}
                            </option>
                        ))}
                    </Popup>
                </Field>
                <Field label="">
                    <span className="text-[11px] leading-[14px]" style={{ color: c.mute }}>
                        {model.agent}. {model.note}.
                    </span>
                </Field>
            </Section>
            <Section title="Checks">
                {checks.map((check) => (
                    <div key={check.name} className="flex h-[24px] items-center gap-2 text-[12px]">
                        {check.state === "passed" ? (
                            <CheckCircle2 className="size-3.5 shrink-0" style={{ color: c.add }} />
                        ) : check.state === "running" ? (
                            <CircleDashed className="ide-pulse size-3.5 shrink-0" style={{ color: c.amber }} />
                        ) : check.state === "failed" ? (
                            <XCircle className="size-3.5 shrink-0" style={{ color: c.del }} />
                        ) : (
                            <CircleSlash className="size-3.5 shrink-0" style={{ color: c.faint }} />
                        )}
                        <span className="truncate" style={{ color: check.state === "skipped" ? c.mute : c.text }}>
                            {check.name}
                        </span>
                        <span className="ml-auto shrink-0 font-sf-mono text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                            {check.state === "skipped" ? "skipped" : check.duration}
                        </span>
                    </div>
                ))}
            </Section>
        </aside>
    );
}

// Window ------------------------------------------------------------------------

function Toolbar({ navOpen, setNavOpen, debugOpen, setDebugOpen, inspectorOpen, setInspectorOpen }: { navOpen: boolean; setNavOpen: (open: boolean) => void; debugOpen: boolean; setDebugOpen: (open: boolean) => void; inspectorOpen: boolean; setInspectorOpen: (open: boolean) => void }) {
    const { workspace, chat } = useIde();
    const host = hosts[workspace.host];
    return (
        <header className="flex h-[52px] shrink-0 items-center gap-2 border-b px-3" style={{ background: c.bar, borderColor: c.line }}>
            <span className="flex items-center gap-2 pl-1 pr-3">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
            </span>
            <ToolbarButton label={navOpen ? "Hide navigator" : "Show navigator"} active={navOpen} onClick={() => setNavOpen(!navOpen)}>
                <PanelLeft className="size-[17px]" />
            </ToolbarButton>
            <div className="ml-2 min-w-0">
                <div className="truncate text-[13px] font-bold leading-4" style={{ color: "#ffffff" }}>
                    {workspace.title}
                </div>
                <div className="flex items-center gap-1 truncate font-sf-mono text-[10.5px] leading-[14px]" style={{ color: c.mute }}>
                    <GitBranch className="size-2.5 shrink-0" /> {workspace.branch}
                </div>
            </div>
            <div className="mx-auto flex h-7 w-[46%] max-w-[620px] min-w-[360px] items-center gap-2 rounded-md px-2.5 text-[12px]" style={{ background: "rgba(0,0,0,0.25)", boxShadow: `inset 0 0 0 1px ${c.hair}` }}>
                <FolderGit2 className="size-3.5 shrink-0" style={{ color: c.blue }} />
                <span className="shrink-0" style={{ color: c.text }}>
                    {workspace.repo}
                </span>
                <ChevronRight className="size-3 shrink-0" style={{ color: c.faint }} />
                <span className="flex shrink-0 items-center gap-1.5" style={{ color: c.text }}>
                    <span className="size-[7px] rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
                <span className="mx-1 h-3.5 w-px shrink-0" style={{ background: c.hair }} />
                <span className="min-w-0 flex-1 truncate" style={{ color: c.soft }}>
                    <span style={{ color: stateColor[workspace.agent] === c.faint ? c.soft : stateColor[workspace.agent] }}>{agentStateLabels[workspace.agent]}</span>: {workspace.preview}
                </span>
                <span className="shrink-0 tabular-nums" style={{ color: c.mute }}>
                    {chat.model}, {workspace.updated}
                </span>
            </div>
            <ToolbarButton label="New workspace">
                <Plus className="size-[17px]" />
            </ToolbarButton>
            <ToolbarButton label={debugOpen ? "Hide the terminal area" : "Show the terminal area"} active={debugOpen} onClick={() => setDebugOpen(!debugOpen)}>
                <PanelBottom className="size-[17px]" />
            </ToolbarButton>
            <ToolbarButton label={inspectorOpen ? "Hide inspector" : "Show inspector"} active={inspectorOpen} onClick={() => setInspectorOpen(!inspectorOpen)}>
                <PanelRight className="size-[17px]" />
            </ToolbarButton>
        </header>
    );
}

export default function UnifiedTree() {
    const { center, activeFile, flash, chat, searchFocusKey } = useIde();
    const [view, setView] = useState<View>("chat");
    const [navOpen, setNavOpen] = useState(true);
    const [debugOpen, setDebugOpen] = useState(true);
    const [inspectorOpen, setInspectorOpen] = useState(true);

    // File links, search hits, diff lines and cmd-click move the shared state. Follow them.
    useEffect(() => {
        setView(center === "code" ? "file" : "chat");
    }, [center, activeFile, flash, chat.id]);

    // Cmd-shift-F must show the find navigator even when the navigator is hidden.
    useEffect(() => {
        if (searchFocusKey > 0) setNavOpen(true);
    }, [searchFocusKey]);

    return (
        <div className="flex h-[100dvh] min-w-[1240px] flex-col overflow-hidden font-system antialiased" style={{ background: c.chrome, color: c.text, ["--sb-thumb" as string]: "rgba(255,255,255,0.18)" }}>
            <Toolbar navOpen={navOpen} setNavOpen={setNavOpen} debugOpen={debugOpen} setDebugOpen={setDebugOpen} inspectorOpen={inspectorOpen} setInspectorOpen={setInspectorOpen} />
            <div className="flex min-h-0 flex-1">
                {navOpen ? <Navigator view={view} setView={setView} /> : null}
                <Center view={view} setView={setView} debugOpen={debugOpen} setDebugOpen={setDebugOpen} />
                {inspectorOpen ? <Inspector /> : null}
            </div>
        </div>
    );
}
