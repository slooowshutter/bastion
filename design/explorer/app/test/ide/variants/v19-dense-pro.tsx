"use client";

import {
    ArrowLeft,
    ArrowUp,
    Bot,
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
    Folder,
    FolderGit2,
    GitBranch,
    GitCompareArrows,
    Layers,
    Mic,
    Minus,
    Paperclip,
    Play,
    Plus,
    Search,
    Settings,
    Square,
    SquareTerminal,
    TerminalSquare,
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
import { useIde } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 19, "Dense Pro": JetBrains density. Stripe buttons on three window edges open and close
// tool windows, every row is 22px, and everything is on screen at once.

const c = {
    editor: "#1e1f22",
    tool: "#2b2d30",
    gap: "#1e1f22",
    line: "#393b40",
    field: "#1e1f22",
    hover: "rgba(255,255,255,0.06)",
    select: "#2e436e",
    text: "#dfe1e5",
    soft: "#b4b8bf",
    mute: "#868a91",
    faint: "#5a5d63",
    accent: "#3574f0",
    accentText: "#6b9bfa",
    add: "#6aab73",
    del: "#e0706c",
    amber: "#e0a850",
};

const codeTheme: CodeTheme = {
    fg: "#bcbec4",
    comment: "#7a7e85",
    keyword: "#cf8e6d",
    string: "#6aab73",
    number: "#2aacb8",
    type: "#d5b778",
    fn: "#56a8f5",
    prop: "#c77dbb",
    punct: "#9da0a8",
    gutter: "#4b5059",
    gutterActive: "#a1a3ab",
    activeLine: "#26282e",
    flash: "rgba(53,116,240,0.38)",
    link: "#6b9bfa",
    hoverBg: "#2b2d30",
    hoverBorder: "#43454a",
    hoverFg: "#dfe1e5",
};

const stateColor: Record<AgentState, string> = {
    working: c.accentText,
    "needs-you": c.amber,
    idle: c.faint,
    unread: c.text,
    error: c.del,
};

type BottomTool = "terminal" | "search" | "changes";

function StateDot({ state, size = 7 }: { state: AgentState; size?: number }) {
    return (
        <span
            className={`inline-block shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`}
            style={{ width: size, height: size, background: state === "idle" ? "transparent" : stateColor[state], boxShadow: state === "idle" ? `inset 0 0 0 1.5px ${c.faint}` : undefined }}
            title={agentStateLabels[state]}
        />
    );
}

function FileIcon({ path }: { path: string }) {
    if (path.endsWith(".json")) return <FileJson className="size-3.5 shrink-0" style={{ color: c.amber }} />;
    if (path.endsWith(".md")) return <FileText className="size-3.5 shrink-0" style={{ color: c.mute }} />;
    return <FileCode2 className="size-3.5 shrink-0" style={{ color: "#548af7" }} />;
}

function Delta({ added, removed, short = false }: { added: number; removed: number; short?: boolean }) {
    return (
        <span className="shrink-0 font-jetbrains text-[10.5px] tabular-nums">
            <span style={{ color: c.add }}>+{short ? compact(added) : added}</span> <span style={{ color: c.del }}>-{short ? compact(removed) : removed}</span>
        </span>
    );
}

function IconButton({ label, onClick, disabled, children }: { label: string; onClick?: () => void; disabled?: boolean; children: React.ReactNode }) {
    return (
        <button type="button" onClick={onClick} disabled={disabled} aria-label={label} title={label} className="flex size-[22px] shrink-0 items-center justify-center rounded hover:bg-white/[0.08] disabled:opacity-35 disabled:hover:bg-transparent" style={{ color: c.soft }}>
            {children}
        </button>
    );
}

/** One tool window: a 28px header with the name, its own actions and a hide button, then the content. */
function ToolWindow({ title, extra, actions, hide, className = "", children }: { title: string; extra?: React.ReactNode; actions?: React.ReactNode; hide: () => void; className?: string; children: React.ReactNode }) {
    return (
        <section className={`flex min-h-0 min-w-0 flex-col ${className}`} style={{ background: c.tool }}>
            <div className="flex h-7 shrink-0 items-center gap-2 pl-2.5 pr-1">
                <span className="shrink-0 text-[12px] font-semibold" style={{ color: c.text }}>
                    {title}
                </span>
                <div className="flex min-w-0 flex-1 items-center gap-0.5 self-stretch">{extra}</div>
                {actions}
                <IconButton label={`Hide ${title}`} onClick={hide}>
                    <Minus className="size-3.5" />
                </IconButton>
            </div>
            {children}
        </section>
    );
}

// Top toolbar --------------------------------------------------------------------

function Toolbar() {
    const { workspace, openSearch, canGoBack, goBack } = useIde();
    const [running, setRunning] = useState(false);
    const host = hosts[workspace.host];
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    const widget = "flex h-7 items-center gap-1.5 rounded-md px-2 text-[12px] hover:bg-white/[0.07]";
    return (
        <header className="flex h-10 shrink-0 items-center gap-1 border-b pl-3.5 pr-2" style={{ background: c.tool, borderColor: c.gap }}>
            <div className="mr-3 flex items-center gap-2">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
            </div>
            <button type="button" className={widget} style={{ color: c.text }} title={`${org.name}, ${org.account}, ${org.usage}% used`}>
                <span className="flex size-5 items-center justify-center rounded text-[10px] font-bold uppercase text-white" style={{ background: c.accent }}>
                    {workspace.repo.slice(0, 2)}
                </span>
                <span className="font-medium">{workspace.repo}</span>
                <ChevronDown className="size-3" style={{ color: c.mute }} />
            </button>
            <button type="button" className={widget} style={{ color: c.text }}>
                <GitBranch className="size-3.5" style={{ color: c.mute }} />
                <span className="font-jetbrains text-[11.5px]">{workspace.branch}</span>
                <ChevronDown className="size-3" style={{ color: c.mute }} />
            </button>
            <span className="mx-1 h-4 w-px" style={{ background: c.line }} />
            <IconButton label="Go back" onClick={goBack} disabled={!canGoBack}>
                <ArrowLeft className="size-3.5" />
            </IconButton>
            <span className="ml-2 truncate text-[12px]" style={{ color: c.mute }}>
                {workspace.title}
            </span>
            <span className="ml-2 flex">
                <Delta added={workspace.added} removed={workspace.removed} short />
            </span>
            <div className="ml-auto flex shrink-0 items-center gap-1">
                <button type="button" className={widget} style={{ color: c.text }} title={`Run configuration: dev server on ${host.name}`}>
                    <SquareTerminal className="size-3.5" style={{ color: c.add }} />
                    <span className="font-medium">dev server</span>
                    <span className="flex items-center gap-1 text-[11px]" style={{ color: c.mute }}>
                        <span className={`size-1.5 rounded-full ${running ? "ide-pulse" : ""}`} style={{ background: host.color }} />
                        {host.name}
                    </span>
                    <ChevronDown className="size-3" style={{ color: c.mute }} />
                </button>
                <button type="button" onClick={() => setRunning(true)} aria-label="Run dev server" title={`Run dev server on ${host.name}`} className="flex size-7 items-center justify-center rounded-md hover:bg-white/[0.07]">
                    <Play className="size-4" style={{ color: c.add, fill: running ? c.add : "transparent" }} />
                </button>
                <button type="button" onClick={() => setRunning(false)} disabled={!running} aria-label="Stop dev server" title="Stop dev server" className="flex size-7 items-center justify-center rounded-md hover:bg-white/[0.07] disabled:hover:bg-transparent">
                    <Square className="size-3.5" style={{ color: running ? c.del : c.faint, fill: running ? c.del : "transparent" }} />
                </button>
                <span className="mx-1 h-4 w-px" style={{ background: c.line }} />
                <button type="button" onClick={openSearch} aria-label="Search in all files" title="Search in all files (cmd-shift-F)" className="flex size-7 items-center justify-center rounded-md hover:bg-white/[0.07]" style={{ color: c.soft }}>
                    <Search className="size-4" />
                </button>
                <button type="button" aria-label="Settings" title="Settings" className="flex size-7 items-center justify-center rounded-md hover:bg-white/[0.07]" style={{ color: c.soft }}>
                    <Settings className="size-4" />
                </button>
            </div>
        </header>
    );
}

// Stripes ------------------------------------------------------------------------

function StripeButton({ label, Icon, active, side, onClick }: { label: string; Icon: typeof Layers; active: boolean; side: "left" | "right"; onClick: () => void }) {
    return (
        <button
            type="button"
            onClick={onClick}
            aria-pressed={active}
            title={`${active ? "Hide" : "Show"} ${label}`}
            className={`flex w-full flex-col items-center gap-1.5 py-2.5 ${active ? "" : "hover:bg-white/[0.06]"}`}
            style={{ background: active ? c.line : undefined, color: active ? c.text : c.mute }}
        >
            <Icon className="size-3.5" style={{ color: active ? c.accentText : undefined }} />
            <span className={`text-[11px] font-medium leading-none tracking-[0.01em] [writing-mode:vertical-rl] ${side === "left" ? "rotate-180" : ""}`}>{label}</span>
        </button>
    );
}

// Left tool windows: Workspaces and Project ------------------------------------------

function WorkspacesTool({ hide }: { hide: () => void }) {
    const { workspace, selectWorkspace } = useIde();
    const [closed, setClosed] = useState<Set<string>>(new Set());
    return (
        <ToolWindow
            title="Workspaces"
            hide={hide}
            className="shrink-0"
            actions={
                <IconButton label="New workspace">
                    <Plus className="size-3.5" />
                </IconButton>
            }
        >
            <div className="pb-1.5">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !closed.has(group.id);
                    return (
                        <div key={group.id}>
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
                                className="flex h-[22px] w-full items-center gap-1 pl-1.5 pr-2.5 text-left text-[12px] hover:bg-white/[0.05]"
                                style={{ color: c.soft }}
                            >
                                <ChevronRight className={`size-3.5 ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} />
                                <span className="font-medium">{group.label}</span>
                                <span className="tabular-nums" style={{ color: c.mute }}>
                                    {rows.length}
                                </span>
                            </button>
                            {open
                                ? rows.map((row) => {
                                      const selected = row.id === workspace.id;
                                      const loud = row.agent === "needs-you" || row.agent === "unread";
                                      return (
                                          <button
                                              key={row.id}
                                              type="button"
                                              onClick={() => selectWorkspace(row.id)}
                                              title={`${row.title}, ${agentStateLabels[row.agent]}, ${hosts[row.host].name}: ${row.preview}`}
                                              className={`flex h-[22px] w-full items-center gap-2 pl-[26px] pr-2.5 text-left text-[12px] ${selected ? "" : "hover:bg-white/[0.05]"}`}
                                              style={{ background: selected ? c.select : undefined }}
                                          >
                                              <StateDot state={row.agent} />
                                              <span className="min-w-0 flex-1 truncate" style={{ color: selected || loud ? c.text : c.soft, fontWeight: loud ? 600 : 400 }}>
                                                  {row.title}
                                              </span>
                                              {row.host !== "home" ? (
                                                  <span className="flex shrink-0 items-center gap-1 text-[10.5px]" style={{ color: c.mute }}>
                                                      <span className="size-1.5 rounded-full" style={{ background: hosts[row.host].color }} />
                                                      {hosts[row.host].short}
                                                  </span>
                                              ) : null}
                                              <Delta added={row.added} removed={row.removed} short />
                                          </button>
                                      );
                                  })
                                : null}
                        </div>
                    );
                })}
            </div>
        </ToolWindow>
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
                    <div key={node.path}>
                        <button
                            type="button"
                            onClick={() => (node.kind === "dir" ? toggleFolder(node.path) : openFile(node.path))}
                            className={`flex h-[22px] w-full items-center gap-1 pr-2.5 text-left text-[12px] ${active ? "" : "hover:bg-white/[0.05]"}`}
                            style={{ paddingLeft: 6 + depth * 12, background: active ? c.select : undefined, color: node.mark ? c.accentText : active ? c.text : c.soft }}
                        >
                            {node.kind === "dir" ? <ChevronRight className={`size-3.5 shrink-0 ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} /> : <span className="w-3.5 shrink-0" />}
                            {node.kind === "dir" ? <Folder className="size-3.5 shrink-0" style={{ color: c.mute, fill: "rgba(134,138,145,0.25)" }} /> : <FileIcon path={node.path} />}
                            <span className="min-w-0 flex-1 truncate pl-0.5">{node.name}</span>
                            {node.mark ? (
                                <span className="shrink-0 font-jetbrains text-[10px]" style={{ color: c.accentText }}>
                                    {node.mark}
                                </span>
                            ) : null}
                        </button>
                        {node.kind === "dir" && open && node.children ? <Tree nodes={node.children} depth={depth + 1} /> : null}
                    </div>
                );
            })}
        </>
    );
}

function ProjectTool({ hide }: { hide: () => void }) {
    const { workspace } = useIde();
    return (
        <ToolWindow
            title="Project"
            hide={hide}
            className="flex-1"
            extra={
                <span className="truncate font-jetbrains text-[10.5px]" style={{ color: c.mute }}>
                    {workspace.repo}
                </span>
            }
        >
            <div className="min-h-0 flex-1 overflow-y-auto pb-1.5">
                <Tree nodes={fileTree} depth={0} />
            </div>
        </ToolWindow>
    );
}

// Editor -------------------------------------------------------------------------

function Editor() {
    const { openFiles, activeFile, openFile, closeFile } = useIde();
    const segments = activeFile ? activeFile.split("/") : [];
    return (
        <section className="flex min-h-0 min-w-0 flex-1 flex-col" style={{ background: c.editor }}>
            <div className="flex h-8 shrink-0 items-stretch overflow-hidden border-b" style={{ borderColor: c.tool }}>
                {openFiles.map((path) => {
                    const active = path === activeFile;
                    return (
                        <div key={path} className={`group relative flex min-w-0 items-center pl-2.5 pr-1.5 ${active ? "" : "hover:bg-white/[0.04]"}`}>
                            <button type="button" onClick={() => openFile(path)} title={path} className="flex min-w-0 items-center gap-1.5 text-[12px]" style={{ color: active ? c.text : c.mute }}>
                                <FileIcon path={path} />
                                <span className="truncate">{baseName(path)}</span>
                            </button>
                            <button type="button" onClick={() => closeFile(path)} className={`ml-1.5 shrink-0 rounded p-0.5 hover:bg-white/10 ${active ? "" : "opacity-0 group-hover:opacity-100"}`} style={{ color: c.mute }} aria-label={`Close ${baseName(path)}`}>
                                <X className="size-3" />
                            </button>
                            {active ? <span className="absolute inset-x-0 bottom-0 h-[3px]" style={{ background: c.accent }} /> : null}
                        </div>
                    );
                })}
                <span className="ml-auto flex shrink-0 items-center gap-1.5 px-3 text-[11px]" style={{ color: c.add }} title="No problems in this file">
                    <Check className="size-3.5" />
                </span>
            </div>
            {activeFile ? (
                <>
                    <div className="min-h-0 flex-1 overflow-auto">
                        <CodeView path={activeFile} theme={codeTheme} className="font-jetbrains text-[12.5px] leading-[20px]" gutterWidth={50} padTop={4} />
                    </div>
                    <div className="flex h-6 shrink-0 items-center gap-1 border-t px-2.5 text-[11.5px]" style={{ borderColor: c.tool, color: c.mute }}>
                        {segments.map((segment, index) => (
                            <span key={index} className="flex items-center gap-1">
                                {index > 0 ? <ChevronRight className="size-3" style={{ color: c.faint }} /> : null}
                                <span style={{ color: index === segments.length - 1 ? c.soft : c.mute }}>{segment}</span>
                            </span>
                        ))}
                        <span className="ml-auto flex shrink-0 items-center gap-1.5 text-[11px]">
                            <kbd className="rounded-[3px] border px-1 font-inter text-[10px]" style={{ borderColor: c.line, color: c.soft }}>
                                {"⌘"} click
                            </kbd>
                            opens the declaration
                        </span>
                    </div>
                </>
            ) : (
                <div className="flex flex-1 flex-col items-center justify-center gap-1.5 text-[12px]" style={{ color: c.mute }}>
                    <span>Open a file from the Project tree</span>
                    <span>
                        Search in all files <span style={{ color: c.accentText }}>{"⌘⇧"}F</span>
                    </span>
                </div>
            )}
        </section>
    );
}

// Right tool windows: Agent and Checks -----------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    return (
        <div className="flex h-[22px] items-center gap-2 text-[11.5px]">
            <span className="w-9 shrink-0" style={{ color: c.mute }}>
                {call.kind === "read" ? "Read" : call.kind === "search" ? "Find" : call.kind === "edit" ? "Edit" : "Run"}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate font-jetbrains text-[11px] hover:underline" style={{ color: c.accentText }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="truncate font-jetbrains text-[11px]" style={{ color: c.soft }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                {call.kind === "read" ? call.lines : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Delta added={call.added} removed={call.removed} /> : null}
                {call.kind === "bash" ? (
                    <span style={{ color: call.ok ? c.add : c.del }}>
                        {call.result}, {call.seconds}s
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
                className="space-y-1.5 text-[12.5px] leading-[1.55]"
                codeClassName="rounded-[3px] bg-[#1e1f22] px-1 py-px font-jetbrains text-[11px] text-[#cf8e6d]"
                linkClassName="font-jetbrains text-[11px] text-[#6b9bfa] hover:underline cursor-pointer"
                boldClassName="font-semibold text-[#dfe1e5]"
                bulletClassName="text-[#5a5d63]"
                listClassName="space-y-1"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex h-[22px] items-center gap-1.5 text-[11.5px]" style={{ color: c.mute }}>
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
        const single = block.calls.length === 1 && block.calls[0].kind === "bash" ? block.calls[0] : null;
        return (
            <div className="rounded" style={{ background: c.editor }}>
                <button type="button" onClick={() => toggleTools(id)} aria-expanded={open} className="flex h-[22px] w-full items-center gap-1 rounded px-1 text-left text-[11.5px] hover:bg-white/[0.05]" style={{ color: c.soft }}>
                    <ChevronRight className={`size-3.5 shrink-0 ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} />
                    <span className="shrink-0">{block.summary}</span>
                    {!open && !single ? (
                        <span className="truncate pl-1 font-jetbrains text-[10.5px]" style={{ color: c.mute }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join(", ")}
                        </span>
                    ) : null}
                    {single ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1 pr-1 font-jetbrains text-[10.5px]" style={{ color: c.add }}>
                            <Check className="size-3" /> {single.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="px-2 pb-1 pl-[22px]">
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
        <div className="rounded border" style={{ borderColor: pending ? c.accent : c.line, background: c.editor }}>
            <div className="flex h-6 items-center gap-1.5 px-2 text-[11.5px]" style={{ color: c.soft }}>
                <SquareTerminal className="size-3.5" style={{ color: pending ? c.accentText : c.mute }} />
                <span className="font-medium" style={{ color: c.text }}>
                    {block.title}
                </span>
                <span className="ml-auto flex items-center gap-1">
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
            </div>
            <div className="px-2 pb-1.5 font-jetbrains text-[11.5px]" style={{ color: c.text }}>
                <span style={{ color: c.faint }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="flex items-center gap-1.5 border-t px-1.5 py-1.5" style={{ borderColor: c.line }}>
                    <button type="button" onClick={() => answerApproval("allowed")} className="h-6 rounded px-3 text-[12px] font-medium text-white hover:brightness-110" style={{ background: c.accent }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="h-6 rounded border px-2.5 text-[12px] hover:bg-white/[0.06]" style={{ borderColor: "#4e5157", color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="h-6 rounded border px-2.5 text-[12px] hover:bg-white/[0.06]" style={{ borderColor: "#4e5157", color: c.text }}>
                        Deny
                    </button>
                </div>
            ) : (
                <div className="flex h-7 items-center gap-1.5 border-t px-2 text-[11.5px]" style={{ borderColor: c.line, color: approval === "denied" ? c.del : c.add }}>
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
    const picker = "flex h-[22px] items-center gap-1 rounded px-1.5 text-[11.5px] hover:bg-white/[0.07]";
    return (
        <div className="shrink-0 border-t p-1.5" style={{ borderColor: c.gap }}>
            <div className="rounded border focus-within:border-[#3574f0]" style={{ borderColor: c.line, background: c.field }}>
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
                    className="block w-full resize-none bg-transparent px-2 pt-1.5 text-[12.5px] leading-[1.5] outline-none placeholder:text-[#6f737a]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex items-center gap-0.5 px-1 pb-1">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} aria-expanded={menu === "model"} className={picker} style={{ color: c.text }}>
                        {model.name}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} aria-expanded={menu === "effort"} className={picker} style={{ color: c.soft }}>
                        {effort}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <span className="ml-auto flex items-center gap-0.5">
                        <span className="mr-1 flex items-center gap-1 text-[10.5px]" style={{ color: c.mute }}>
                            <span className="size-1.5 rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                        </span>
                        <IconButton label="Attach a file">
                            <Paperclip className="size-3.5" />
                        </IconButton>
                        <IconButton label="Dictate">
                            <Mic className="size-3.5" />
                        </IconButton>
                        <button type="button" onClick={send} aria-label="Send" title="Send (Enter)" className="flex size-[22px] items-center justify-center rounded" style={{ background: draft.trim() ? c.accent : c.line, color: draft.trim() ? "#fff" : c.mute }}>
                            <ArrowUp className="size-3.5" />
                        </button>
                    </span>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+4px)] left-0 z-30 w-[320px] rounded-md border py-1 shadow-[0_8px_24px_rgba(0,0,0,0.5)]" style={{ background: c.tool, borderColor: "#43454a" }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent, group) => (
                                <div key={agent} className={group > 0 ? "mt-1 border-t pt-1" : ""} style={{ borderColor: c.line }}>
                                    <div className="flex h-[22px] items-center px-2.5 text-[11px]" style={{ color: c.mute }}>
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
                                                className="flex h-[22px] w-full items-center gap-2 px-2.5 text-left text-[12px] hover:bg-[#2e436e]"
                                                style={{ color: c.text }}
                                            >
                                                <Check className="size-3 shrink-0" style={{ opacity: item.id === model.id ? 1 : 0, color: c.accentText }} />
                                                <span className="shrink-0">{item.name}</span>
                                                <span className="ml-auto truncate text-[11px]" style={{ color: c.mute }}>
                                                    {item.note}
                                                </span>
                                            </button>
                                        ))}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+4px)] left-[70px] z-30 w-[150px] rounded-md border py-1 shadow-[0_8px_24px_rgba(0,0,0,0.5)]" style={{ background: c.tool, borderColor: "#43454a" }}>
                            <div className="flex h-[22px] items-center px-2.5 text-[11px]" style={{ color: c.mute }}>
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
                                    className="flex h-[22px] w-full items-center gap-2 px-2.5 text-left text-[12px] hover:bg-[#2e436e]"
                                    style={{ color: c.text }}
                                >
                                    <Check className="size-3 shrink-0" style={{ opacity: item === effort ? 1 : 0, color: c.accentText }} />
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

function AgentTool({ hide }: { hide: () => void }) {
    const { chats, chat, selectChat, newChat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <ToolWindow
            title="Agent"
            hide={hide}
            className="flex-1"
            extra={chats.map((item) => {
                const active = item.id === chat.id;
                return (
                    <button
                        key={item.id}
                        type="button"
                        onClick={() => selectChat(item.id)}
                        title={`${item.title}, ${item.model}, ${agentStateLabels[item.state]}`}
                        className={`relative flex h-full items-center gap-1.5 px-1.5 text-[12px] ${active ? "shrink-0" : "min-w-0 hover:bg-white/[0.05]"}`}
                        style={{ color: active ? c.text : c.mute }}
                    >
                        {item.state !== "idle" ? <StateDot state={item.state} size={6} /> : null}
                        <span className="truncate">{item.title}</span>
                        {active ? <span className="absolute inset-x-0 bottom-0 h-[3px]" style={{ background: c.accent }} /> : null}
                    </button>
                );
            })}
            actions={
                <IconButton label="New chat" onClick={newChat}>
                    <Plus className="size-3.5" />
                </IconButton>
            }
        >
            <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto border-t" style={{ borderColor: c.gap }}>
                <div className="space-y-3 px-2.5 pb-4 pt-2.5">
                    {chat.messages.length === 0 ? (
                        <div className="pt-10 text-center text-[12px]" style={{ color: c.mute }}>
                            New chat in {terminalCwd}. Ask for a change.
                        </div>
                    ) : null}
                    {chat.messages.map((message) => (
                        <div key={message.id}>
                            <div className="mb-1 flex h-[18px] items-center gap-1.5 text-[11px]" style={{ color: c.mute }}>
                                <span className="font-semibold" style={{ color: message.role === "user" ? c.accentText : c.soft }}>
                                    {message.role === "user" ? "You" : chat.model}
                                </span>
                                <span className="tabular-nums">{message.time}</span>
                                {message.seconds ? <span className="tabular-nums">{message.seconds}s</span> : null}
                            </div>
                            {message.role === "user" ? (
                                <div className="rounded px-2 py-1.5 text-[12.5px] leading-[1.55]" style={{ background: "#35373c", color: c.text }}>
                                    {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} /> : null))}
                                </div>
                            ) : (
                                <div className="space-y-1.5" style={{ color: c.soft }}>
                                    {message.blocks.map((block, index) => (
                                        <Block key={index} block={block} id={`${message.id}-${index}`} />
                                    ))}
                                </div>
                            )}
                        </div>
                    ))}
                    {chat.state === "working" ? (
                        <div className="flex h-[22px] items-center gap-2 text-[12px]" style={{ color: c.soft }}>
                            <span className="ide-pulse size-2 rounded-full" style={{ background: c.accentText }} /> Working
                        </div>
                    ) : null}
                </div>
            </div>
            <Composer />
        </ToolWindow>
    );
}

function ChecksTool({ hide }: { hide: () => void }) {
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <ToolWindow
            title="Checks"
            hide={hide}
            className="shrink-0"
            extra={
                <span className="text-[11px] tabular-nums" style={{ color: c.mute }}>
                    {passed} of {checks.length} passed
                </span>
            }
        >
            <div className="pb-1.5">
                {checks.map((check) => (
                    <div key={check.name} className="flex h-[22px] items-center gap-2 px-2.5 text-[12px] hover:bg-white/[0.05]">
                        {check.state === "passed" ? (
                            <CircleCheck className="size-3.5" style={{ color: c.add }} />
                        ) : check.state === "running" ? (
                            <CircleDashed className="ide-pulse size-3.5" style={{ color: c.amber }} />
                        ) : check.state === "failed" ? (
                            <CircleX className="size-3.5" style={{ color: c.del }} />
                        ) : (
                            <CircleSlash className="size-3.5" style={{ color: c.faint }} />
                        )}
                        <span style={{ color: check.state === "skipped" ? c.mute : c.text }}>{check.name}</span>
                        <span className="ml-auto font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                            {check.state === "skipped" ? "skipped" : check.state === "running" ? `running ${check.duration}` : check.duration}
                        </span>
                    </div>
                ))}
            </div>
        </ToolWindow>
    );
}

// Bottom tool windows: Terminal, Search, Changes ---------------------------------------

function TerminalTool({ hide }: { hide: () => void }) {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const host = hosts[terminal.host];
    const prompt = (
        <>
            <span style={{ color: host.color }}>{terminalCwd}</span> <span style={{ color: c.accentText }}>git:(</span>
            <span style={{ color: c.amber }}>{workspace.branch}</span>
            <span style={{ color: c.accentText }}>)</span>{" "}
        </>
    );
    return (
        <ToolWindow
            title="Terminal"
            hide={hide}
            className="h-full"
            extra={terminals.map((item) => {
                const active = item.id === terminal.id;
                return (
                    <button key={item.id} type="button" onClick={() => setTerminalId(item.id)} className={`relative flex h-full shrink-0 items-center gap-1.5 px-2 text-[12px] ${active ? "" : "hover:bg-white/[0.05]"}`} style={{ color: active ? c.text : c.mute }}>
                        <span>{item.title}</span>
                        <span className="flex items-center gap-1 text-[11px]" style={{ color: c.mute }}>
                            <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                            {hosts[item.host].name}
                        </span>
                        {active ? <span className="absolute inset-x-0 bottom-0 h-[3px]" style={{ background: c.accent }} /> : null}
                    </button>
                );
            })}
            actions={
                <IconButton label="New terminal">
                    <Plus className="size-3.5" />
                </IconButton>
            }
        >
            <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-2 pt-1.5 font-jetbrains text-[12px] leading-[18px]" style={{ background: c.editor }}>
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className="whitespace-pre-wrap">
                            {prompt}
                            <span style={{ color: c.text }}>{line.text}</span>
                        </div>
                    ) : (
                        <div key={index} className="min-h-[18px] whitespace-pre-wrap" style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.mute : line.kind === "head" ? c.text : c.soft }}>
                            {line.text}
                        </div>
                    ),
                )}
                <div>
                    {prompt}
                    <span className="ide-caret inline-block h-[13px] w-[7px] translate-y-[2px]" style={{ background: c.soft }} />
                </div>
            </div>
        </ToolWindow>
    );
}

function SearchTool({ hide }: { hide: () => void }) {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    const [picked, setPicked] = useState<{ path: string; line: number } | null>(null);
    const first = results[0] ? { path: results[0].path, line: results[0].matches[0].line } : null;
    const shown = picked && results.some((file) => file.path === picked.path && file.matches.some((match) => match.line === picked.line)) ? picked : first;
    const lines = shown ? (fileContents[shown.path] ?? "").split("\n") : [];
    const from = shown ? Math.max(1, shown.line - 3) : 1;
    return (
        <ToolWindow
            title="Search"
            hide={hide}
            className="h-full"
            extra={
                <>
                    <div className="my-auto flex h-[22px] w-[300px] items-center gap-1.5 rounded border px-1.5 focus-within:border-[#3574f0]" style={{ borderColor: c.line, background: c.field }}>
                        <Search className="size-3.5 shrink-0" style={{ color: c.mute }} />
                        <input
                            ref={inputRef}
                            value={query}
                            onChange={(event) => setQuery(event.target.value)}
                            placeholder="Search in all files"
                            aria-label="Search in all files"
                            className="min-w-0 flex-1 bg-transparent font-jetbrains text-[12px] outline-none placeholder:text-[#6f737a]"
                            style={{ color: c.text }}
                        />
                    </div>
                    <span className="my-auto pl-2 text-[11px] tabular-nums" style={{ color: c.mute }}>
                        {resultCount} results in {results.length} files
                    </span>
                </>
            }
        >
            <div className="flex min-h-0 flex-1 border-t" style={{ borderColor: c.gap }}>
                <div className="min-h-0 w-[46%] shrink-0 overflow-y-auto border-r py-1" style={{ borderColor: c.gap }}>
                    {results.map((file) => (
                        <div key={file.path}>
                            <div className="flex h-[22px] items-center gap-1 pl-1.5 pr-2.5 text-[12px]" style={{ color: c.text }}>
                                <ChevronRight className="size-3.5 shrink-0 rotate-90" style={{ color: c.mute }} />
                                <FileIcon path={file.path} />
                                <span className="shrink-0 pl-0.5">{baseName(file.path)}</span>
                                <span className="min-w-0 flex-1 truncate pl-1 text-[11px]" style={{ color: c.mute }}>
                                    {dirName(file.path)}
                                </span>
                                <span className="shrink-0 text-[11px] tabular-nums" style={{ color: c.mute }}>
                                    {file.matches.length}
                                </span>
                            </div>
                            {file.matches.map((match) => {
                                const active = shown?.path === file.path && shown.line === match.line;
                                return (
                                    <button
                                        key={match.line}
                                        type="button"
                                        onMouseEnter={() => setPicked({ path: file.path, line: match.line })}
                                        onFocus={() => setPicked({ path: file.path, line: match.line })}
                                        onClick={() => openFile(file.path, match.line)}
                                        className="flex h-[22px] w-full items-center gap-2 pl-[42px] pr-2.5 text-left"
                                        style={{ background: active ? c.select : undefined }}
                                    >
                                        <span className="w-5 shrink-0 text-right font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                                            {match.line}
                                        </span>
                                        <span className="truncate font-jetbrains text-[11.5px]" style={{ color: c.soft }}>
                                            <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[2px] bg-[#7a5c1e] text-[#f5e3b3]" />
                                        </span>
                                    </button>
                                );
                            })}
                        </div>
                    ))}
                    {results.length === 0 ? (
                        <div className="px-2.5 pt-2 text-[12px]" style={{ color: c.mute }}>
                            Nothing found.
                        </div>
                    ) : null}
                </div>
                <div className="min-h-0 min-w-0 flex-1 overflow-auto font-jetbrains text-[11.5px] leading-[19px]" style={{ background: c.editor }}>
                    {shown ? (
                        <div className="min-w-max py-1">
                            {lines.slice(from - 1, from + 8).map((text, index) => {
                                const line = from + index;
                                return (
                                    <div key={line} className="flex whitespace-pre" style={{ background: line === shown.line ? "rgba(53,116,240,0.2)" : undefined, color: line === shown.line ? c.text : c.soft }}>
                                        <span className="w-10 shrink-0 select-none pr-3 text-right tabular-nums" style={{ color: "#4b5059" }}>
                                            {line}
                                        </span>
                                        <span className="pr-4">{text}</span>
                                    </div>
                                );
                            })}
                        </div>
                    ) : null}
                </div>
            </div>
        </ToolWindow>
    );
}

function ChangesTool({ hide }: { hide: () => void }) {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <ToolWindow
            title="Changes"
            hide={hide}
            className="h-full"
            extra={
                <span className="text-[11px] tabular-nums" style={{ color: c.mute }}>
                    {changes.length} files. Click a diff line to open it in the editor.
                </span>
            }
        >
            <div className="flex min-h-0 flex-1 border-t" style={{ borderColor: c.gap }}>
                <div className="min-h-0 w-[340px] shrink-0 overflow-y-auto border-r py-1" style={{ borderColor: c.gap }}>
                    {changes.map((item) => (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            className={`flex h-[22px] w-full items-center gap-1.5 px-2.5 text-left text-[12px] ${item.path === change.path ? "" : "hover:bg-white/[0.05]"}`}
                            style={{ background: item.path === change.path ? c.select : undefined }}
                        >
                            <FileIcon path={item.path} />
                            <span className="shrink-0" style={{ color: c.accentText }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 flex-1 truncate text-[11px]" style={{ color: c.mute }}>
                                {dirName(item.path)}
                            </span>
                            <Delta added={item.added} removed={item.removed} />
                        </button>
                    ))}
                </div>
                <div className="min-h-0 min-w-0 flex-1 overflow-auto font-jetbrains text-[11.5px] leading-[19px]" style={{ background: c.editor }}>
                    <div className="min-w-max pb-2">
                        {change.diff.map((line, index) =>
                            line.kind === "hunk" ? (
                                <div key={index} className="whitespace-pre px-3" style={{ color: c.mute, background: c.tool }}>
                                    {line.text}
                                </div>
                            ) : (
                                <button
                                    key={index}
                                    type="button"
                                    onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                    className="flex w-full whitespace-pre text-left hover:brightness-125"
                                    style={{ background: line.kind === "add" ? "#294436" : line.kind === "del" ? "#45302b" : undefined, color: line.kind === "context" ? c.soft : c.text }}
                                >
                                    <span className="w-9 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: "#6f737a" }}>
                                        {line.oldLine ?? ""}
                                    </span>
                                    <span className="w-9 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: "#6f737a" }}>
                                        {line.newLine ?? ""}
                                    </span>
                                    <span className="w-4 shrink-0 select-none" style={{ color: line.kind === "add" ? c.add : line.kind === "del" ? c.del : c.faint }}>
                                        {line.kind === "add" ? "+" : line.kind === "del" ? "-" : " "}
                                    </span>
                                    <span className="pr-4">{line.text}</span>
                                </button>
                            ),
                        )}
                    </div>
                </div>
            </div>
        </ToolWindow>
    );
}

// Window -------------------------------------------------------------------------

export default function DensePro() {
    const { workspace, activeFile, flash, model, effort, sideTab, setSideTab, openSearch, searchFocusKey } = useIde();
    const [left, setLeft] = useState({ workspaces: true, project: true });
    const [right, setRight] = useState({ agent: true, checks: false });
    // The bottom tool follows the shared side tab. Hiding it remembers the search key,
    // so cmd-shift-F (which moves the key) always brings Search back.
    const [bottomHiddenAt, setBottomHiddenAt] = useState<number | null>(null);
    const bottom: BottomTool | null = bottomHiddenAt === searchFocusKey ? null : sideTab === "search" ? "search" : sideTab === "changes" ? "changes" : "terminal";
    const pickBottom = (tool: BottomTool) => {
        if (bottom === tool) {
            setBottomHiddenAt(searchFocusKey);
            return;
        }
        setBottomHiddenAt(null);
        if (tool === "search") openSearch();
        else setSideTab(tool === "changes" ? "changes" : "files");
    };
    const hideBottom = () => setBottomHiddenAt(searchFocusKey);
    const host = hosts[workspace.host];
    const running = checks.filter((check) => check.state === "running").length;
    const bottomButtons: { id: BottomTool; label: string; Icon: typeof Layers }[] = [
        { id: "terminal", label: "Terminal", Icon: TerminalSquare },
        { id: "search", label: "Search", Icon: Search },
        { id: "changes", label: "Changes", Icon: GitCompareArrows },
    ];
    return (
        <div className="flex h-[100dvh] min-w-[1280px] flex-col overflow-hidden font-inter text-[12px] antialiased" style={{ background: c.gap, color: c.soft, ["--sb-thumb" as string]: "rgba(255,255,255,0.14)" }}>
            <Toolbar />
            <div className="flex min-h-0 flex-1">
                <nav className="flex w-[26px] shrink-0 flex-col border-r" style={{ background: c.tool, borderColor: c.gap }} aria-label="Left tool windows">
                    <StripeButton label="Workspaces" Icon={Layers} side="left" active={left.workspaces} onClick={() => setLeft({ ...left, workspaces: !left.workspaces })} />
                    <StripeButton label="Project" Icon={FolderGit2} side="left" active={left.project} onClick={() => setLeft({ ...left, project: !left.project })} />
                </nav>
                <div className="flex min-w-0 flex-1 flex-col">
                    <div className="flex min-h-0 flex-1 gap-px">
                        {left.workspaces || left.project ? (
                            <div className="flex w-[272px] shrink-0 flex-col gap-px">
                                {left.workspaces ? <WorkspacesTool hide={() => setLeft({ ...left, workspaces: false })} /> : null}
                                {left.project ? <ProjectTool hide={() => setLeft({ ...left, project: false })} /> : <div className="flex-1" style={{ background: c.tool }} />}
                            </div>
                        ) : null}
                        <Editor />
                        {right.agent || right.checks ? (
                            <div className="flex w-[392px] shrink-0 flex-col gap-px">
                                {right.agent ? <AgentTool hide={() => setRight({ ...right, agent: false })} /> : null}
                                {right.checks ? <ChecksTool hide={() => setRight({ ...right, checks: false })} /> : null}
                                {right.agent ? null : <div className="flex-1" style={{ background: c.tool }} />}
                            </div>
                        ) : null}
                    </div>
                    {bottom ? (
                        <div className="h-[212px] shrink-0 border-t" style={{ borderColor: c.gap }}>
                            {bottom === "terminal" ? <TerminalTool hide={hideBottom} /> : null}
                            {bottom === "search" ? <SearchTool hide={hideBottom} /> : null}
                            {bottom === "changes" ? <ChangesTool hide={hideBottom} /> : null}
                        </div>
                    ) : null}
                </div>
                <nav className="flex w-[26px] shrink-0 flex-col border-l" style={{ background: c.tool, borderColor: c.gap }} aria-label="Right tool windows">
                    <StripeButton label="Agent" Icon={Bot} side="right" active={right.agent} onClick={() => setRight({ ...right, agent: !right.agent })} />
                    <StripeButton label="Checks" Icon={CircleCheck} side="right" active={right.checks} onClick={() => setRight({ ...right, checks: !right.checks })} />
                </nav>
            </div>
            <footer className="flex h-6 shrink-0 items-stretch border-t pr-2.5 text-[11px]" style={{ background: c.tool, borderColor: c.gap, color: c.mute }}>
                <span className="w-[26px] shrink-0" />
                {bottomButtons.map(({ id, label, Icon }) => {
                    const active = bottom === id;
                    return (
                        <button key={id} type="button" onClick={() => pickBottom(id)} aria-pressed={active} title={`${active ? "Hide" : "Show"} ${label}`} className={`flex items-center gap-1.5 px-2.5 font-medium ${active ? "" : "hover:bg-white/[0.06]"}`} style={{ background: active ? c.line : undefined, color: active ? c.text : c.mute }}>
                            <Icon className="size-3.5" style={{ color: active ? c.accentText : undefined }} />
                            {label}
                            {id === "changes" ? <span className="tabular-nums">{changes.length}</span> : null}
                        </button>
                    );
                })}
                <span className="ml-auto flex items-center gap-4">
                    {running ? (
                        <span className="flex items-center gap-1.5">
                            <CircleDashed className="ide-pulse size-3" style={{ color: c.amber }} /> {running} check running
                        </span>
                    ) : null}
                    <span className="flex items-center gap-1.5">
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                    </span>
                    {activeFile ? (
                        <>
                            <span className="tabular-nums">{flash && flash.path === activeFile ? flash.line : 1}:1</span>
                            <span>LF</span>
                            <span>UTF-8</span>
                            <span>4 spaces</span>
                            <span>{languageOf(activeFile)}</span>
                        </>
                    ) : null}
                    <span>
                        {model.name}, {effort}
                    </span>
                </span>
            </footer>
        </div>
    );
}
