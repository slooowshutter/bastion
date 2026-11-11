"use client";

import {
    ArrowLeft,
    ArrowUp,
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
    FolderOpen,
    GitBranch,
    GitPullRequest,
    Maximize2,
    MessageSquare,
    Mic,
    Minimize2,
    Paperclip,
    Plus,
    Search,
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

// Design 13, "Bottom Dock": the editor sits on top, and one dock below holds everything else.
// Chats, terminals, Changes, Checks and Search are tabs of the same strip, like the VS Code panel.

const c = {
    bg: "#0b1220",
    side: "#090f1b",
    dock: "#0d1627",
    well: "#080d18",
    raised: "#131e34",
    hover: "rgba(140,172,255,0.07)",
    select: "rgba(76,194,255,0.12)",
    line: "rgba(140,172,255,0.11)",
    lineStrong: "rgba(140,172,255,0.2)",
    text: "#dfe7f7",
    soft: "#aab8d4",
    mute: "#7486a9",
    faint: "#46557a",
    accent: "#4cc2ff",
    add: "#5ad1a0",
    del: "#ff7b8a",
    amber: "#f2b65a",
};

const codeTheme: CodeTheme = {
    fg: "#d3dcf0",
    comment: "#566991",
    keyword: "#7cb4ff",
    string: "#8ee0b6",
    number: "#f2b65a",
    type: "#5fd6e0",
    fn: "#c8b0ff",
    prop: "#a9c4f5",
    punct: "#7486a9",
    gutter: "#3a4868",
    gutterActive: "#aab8d4",
    activeLine: "rgba(140,172,255,0.06)",
    flash: "rgba(76,194,255,0.30)",
    link: "#4cc2ff",
    hoverBg: "#131e34",
    hoverBorder: "rgba(140,172,255,0.25)",
    hoverFg: "#dfe7f7",
};

const stateColor: Record<AgentState, string> = {
    working: c.accent,
    "needs-you": c.amber,
    idle: c.faint,
    unread: c.text,
    error: c.del,
};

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
    const Icon = path.endsWith(".json") ? FileJson : path.endsWith(".md") ? FileText : FileCode2;
    return <Icon className="size-3.5 shrink-0" style={{ color: path.endsWith(".json") ? c.amber : path.endsWith(".md") ? c.soft : c.accent }} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="rounded-[3px] border px-1 py-px font-plex-sans text-[10.5px] font-medium" style={{ borderColor: c.lineStrong, color: c.mute }}>
            {children}
        </kbd>
    );
}

function Delta({ added, removed, short = false }: { added: number; removed: number; short?: boolean }) {
    return (
        <span className="shrink-0 font-plex-mono text-[10.5px] tabular-nums">
            <span style={{ color: c.add }}>+{short ? compact(added) : added}</span> <span style={{ color: c.del }}>-{short ? compact(removed) : removed}</span>
        </span>
    );
}

// Title bar ----------------------------------------------------------------------

function TitleBar() {
    const { workspace } = useIde();
    const host = hosts[workspace.host];
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    return (
        <header className="flex h-[38px] shrink-0 items-center gap-3 border-b pl-4 pr-3" style={{ background: c.side, borderColor: c.line }}>
            <div className="flex w-[236px] shrink-0 items-center gap-2">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
            </div>
            <span className="truncate text-[13px] font-semibold" style={{ color: c.text }}>
                {workspace.title}
            </span>
            <span className="flex min-w-0 items-center gap-1.5 font-plex-mono text-[11.5px]" style={{ color: c.mute }}>
                <GitBranch className="size-3.5 shrink-0" />
                <span className="truncate">{workspace.branch}</span>
            </span>
            <Delta added={workspace.added} removed={workspace.removed} short />
            <span className="ml-auto flex shrink-0 items-center gap-2 text-[11.5px]">
                <span className="flex h-6 items-center gap-1.5 rounded border px-2" style={{ borderColor: c.line, color: c.soft }}>
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                </span>
                <button type="button" className="flex h-6 items-center gap-1.5 rounded border px-2 hover:bg-white/[0.04]" style={{ borderColor: c.line, color: c.soft }} title={`${org.account}, ${org.usage}% used`}>
                    <span className="flex size-3.5 items-center justify-center rounded-[3px] text-[9px] font-bold" style={{ background: c.accent, color: c.well }}>
                        {org.initial}
                    </span>
                    {org.name}
                    <span className="tabular-nums" style={{ color: c.mute }}>
                        {org.usage}%
                    </span>
                    <ChevronDown className="size-3" style={{ color: c.mute }} />
                </button>
                <button type="button" className="flex h-6 items-center gap-1.5 rounded px-2.5 font-semibold hover:brightness-110" style={{ background: c.accent, color: c.well }}>
                    <GitPullRequest className="size-3.5" /> Create PR
                </button>
            </span>
        </header>
    );
}

// Left sidebar: workspaces on top, explorer below ------------------------------------

function PaneHeader({ title, children }: { title: string; children?: React.ReactNode }) {
    return (
        <div className="flex h-8 shrink-0 items-center pl-3.5 pr-1.5 text-[10.5px] font-semibold uppercase tracking-[0.09em]" style={{ color: c.mute }}>
            {title}
            <span className="ml-auto flex items-center">{children}</span>
        </div>
    );
}

function Workspaces() {
    const { workspace, selectWorkspace } = useIde();
    return (
        <div className="flex max-h-[56%] min-h-0 shrink-0 flex-col">
            <PaneHeader title="Workspaces">
                <button type="button" className="rounded p-1.5 hover:bg-white/[0.06]" aria-label="New workspace" title="New workspace">
                    <Plus className="size-3.5" />
                </button>
            </PaneHeader>
            <div className="min-h-0 flex-1 overflow-y-auto pb-2">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    return (
                        <section key={group.id} className="mb-1.5">
                            <div className="flex h-6 items-center gap-2 px-3.5 text-[11px]" style={{ color: c.faint }}>
                                <span style={{ color: c.mute }}>{group.label}</span>
                                <span className="h-px flex-1" style={{ background: c.line }} />
                                <span className="tabular-nums">{rows.length}</span>
                            </div>
                            {rows.map((row) => {
                                const selected = row.id === workspace.id;
                                const loud = row.agent === "needs-you" || row.agent === "unread";
                                return (
                                    <button
                                        key={row.id}
                                        type="button"
                                        onClick={() => selectWorkspace(row.id)}
                                        title={`${row.title}, ${agentStateLabels[row.agent]}, ${hosts[row.host].name}`}
                                        className={`relative flex h-[26px] w-full items-center gap-2 pl-3.5 pr-2.5 text-left ${selected ? "" : "hover:bg-white/[0.04]"}`}
                                        style={{ background: selected ? c.select : undefined }}
                                    >
                                        {selected ? <span className="absolute inset-y-0 left-0 w-[2px]" style={{ background: c.accent }} /> : null}
                                        <StateDot state={row.agent} />
                                        <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: selected || loud ? c.text : c.soft, fontWeight: loud ? 600 : 400 }}>
                                            {row.title}
                                        </span>
                                        {row.host !== "home" ? (
                                            <span className="shrink-0 rounded-[3px] px-1 text-[10px] font-medium leading-[15px]" style={{ color: hosts[row.host].color, background: `${hosts[row.host].color}1f` }}>
                                                {hosts[row.host].short}
                                            </span>
                                        ) : null}
                                        <Delta added={row.added} removed={row.removed} short />
                                    </button>
                                );
                            })}
                        </section>
                    );
                })}
            </div>
        </div>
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
                            className={`flex h-6 w-full items-center gap-1.5 pr-3 text-left text-[12.5px] ${active ? "" : "hover:bg-white/[0.04]"}`}
                            style={{ paddingLeft: 12 + depth * 11, background: active ? c.select : undefined, color: active ? c.text : node.mark ? c.amber : c.soft }}
                        >
                            {node.kind === "dir" ? (
                                <>
                                    <ChevronRight className={`size-3 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.faint }} />
                                    {open ? <FolderOpen className="size-3.5 shrink-0" style={{ color: c.mute }} /> : <Folder className="size-3.5 shrink-0" style={{ color: c.mute }} />}
                                </>
                            ) : (
                                <>
                                    <span className="w-3 shrink-0" />
                                    <FileIcon path={node.path} />
                                </>
                            )}
                            <span className="min-w-0 flex-1 truncate">{node.name}</span>
                            {node.mark ? (
                                <span className="shrink-0 font-plex-mono text-[10.5px]" style={{ color: c.amber }}>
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

function Sidebar() {
    const { workspace } = useIde();
    return (
        <aside className="flex w-[268px] shrink-0 flex-col border-r" style={{ background: c.side, borderColor: c.line }}>
            <Workspaces />
            <div className="flex min-h-0 flex-1 flex-col border-t" style={{ borderColor: c.lineStrong }}>
                <PaneHeader title="Explorer">
                    <span className="pr-2 font-plex-mono text-[10.5px] font-normal normal-case tracking-normal" style={{ color: c.faint }}>
                        {workspace.repo}
                    </span>
                </PaneHeader>
                <div className="min-h-0 flex-1 overflow-y-auto pb-2">
                    <Tree nodes={fileTree} depth={0} />
                </div>
            </div>
            <div className="flex h-7 shrink-0 items-center gap-3 border-t px-3.5 text-[11px]" style={{ borderColor: c.line, color: c.mute }}>
                {(["home", "this", "work"] as const).map((id) => (
                    <span key={id} className="flex items-center gap-1.5">
                        <span className="size-1.5 rounded-full" style={{ background: hosts[id].color }} /> {hosts[id].name}
                    </span>
                ))}
            </div>
        </aside>
    );
}

// Editor -------------------------------------------------------------------------

function Editor() {
    const { openFiles, activeFile, openFile, closeFile, canGoBack, goBack } = useIde();
    const segments = activeFile ? activeFile.split("/") : [];
    return (
        <section className="flex min-h-0 flex-1 flex-col" style={{ background: c.bg }}>
            <div className="flex h-9 shrink-0 items-stretch overflow-hidden border-b" style={{ borderColor: c.line, background: c.side }}>
                {openFiles.map((path) => {
                    const active = path === activeFile;
                    return (
                        <div key={path} className={`group relative flex min-w-0 items-center border-r pl-3.5 pr-2 ${active ? "" : "hover:bg-white/[0.03]"}`} style={{ borderColor: c.line, background: active ? c.bg : undefined }}>
                            <button type="button" onClick={() => openFile(path)} title={path} className="flex min-w-0 items-center gap-2 text-[12.5px]" style={{ color: active ? c.text : c.mute }}>
                                <FileIcon path={path} />
                                <span className="truncate">{baseName(path)}</span>
                            </button>
                            <button type="button" onClick={() => closeFile(path)} className={`ml-2 shrink-0 rounded p-0.5 hover:bg-white/10 ${active ? "" : "opacity-0 group-hover:opacity-100"}`} style={{ color: c.mute }} aria-label={`Close ${baseName(path)}`}>
                                <X className="size-3" />
                            </button>
                            {active ? <span className="absolute inset-x-0 bottom-0 h-[2px]" style={{ background: c.accent }} /> : null}
                        </div>
                    );
                })}
            </div>
            {activeFile ? (
                <>
                    <div className="flex h-7 shrink-0 items-center gap-1.5 px-2.5 text-[12px]" style={{ color: c.mute }}>
                        <button type="button" disabled={!canGoBack} onClick={goBack} className="rounded p-1 hover:bg-white/[0.06] disabled:opacity-30" aria-label="Go back" title="Go back">
                            <ArrowLeft className="size-3.5" />
                        </button>
                        {segments.map((segment, index) => (
                            <span key={index} className="flex items-center gap-1.5">
                                {index > 0 ? <span style={{ color: c.faint }}>/</span> : null}
                                <span style={{ color: index === segments.length - 1 ? c.text : c.mute }}>{segment}</span>
                            </span>
                        ))}
                        <span className="ml-auto flex shrink-0 items-center gap-3 text-[11px]">
                            <span className="flex items-center gap-1.5">
                                <Kbd>{"⌘"}</Kbd> click a name to open its definition
                            </span>
                            <span style={{ color: c.faint }}>{languageOf(activeFile)}, Spaces: 4</span>
                        </span>
                    </div>
                    <div className="min-h-0 flex-1 overflow-auto">
                        <CodeView path={activeFile} theme={codeTheme} className="font-plex-mono text-[13px] leading-[21px]" gutterWidth={60} padTop={6} italicComments />
                    </div>
                </>
            ) : (
                <div className="flex flex-1 flex-col items-center justify-center gap-2 text-[12.5px]" style={{ color: c.mute }}>
                    <FileCode2 className="size-5" style={{ color: c.faint }} />
                    Open a file from the Explorer, or click a file link in a chat.
                </div>
            )}
        </section>
    );
}

// Dock: chat ---------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    return (
        <div className="flex h-[22px] items-center gap-2.5 font-plex-mono text-[11.5px]">
            <span className="w-10 shrink-0 uppercase tracking-[0.04em]" style={{ color: c.faint }}>
                {call.kind === "read" ? "read" : call.kind === "search" ? "grep" : call.kind === "edit" ? "edit" : "run"}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate hover:underline" style={{ color: c.accent }}>
                    {call.path}
                </button>
            ) : (
                <span className="truncate" style={{ color: c.soft }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="shrink-0 tabular-nums" style={{ color: c.mute }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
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
                className="max-w-[760px] space-y-1.5 text-[13.5px] leading-[1.6]"
                codeClassName="rounded-[3px] bg-[#8cacff]/[0.12] px-1 py-px font-plex-mono text-[12px] text-[#dfe7f7]"
                linkClassName="font-plex-mono text-[12px] text-[#4cc2ff] underline decoration-[#4cc2ff]/40 underline-offset-[3px] hover:decoration-[#4cc2ff] cursor-pointer"
                bulletClassName="text-[#46557a]"
                listClassName="space-y-1"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-2 text-[12px]" style={{ color: c.mute }}>
                <CircleDashed className="size-3.5 shrink-0" />
                <span className="shrink-0">Thought for {block.seconds}s</span>
                <span className="truncate italic" style={{ color: c.faint }}>
                    {block.text}
                </span>
            </div>
        );
    }
    if (block.type === "tools") {
        const open = openTools.has(id);
        const single = block.calls.length === 1 && block.calls[0].kind === "bash" ? block.calls[0] : null;
        return (
            <div className="max-w-[760px]">
                <button type="button" onClick={() => toggleTools(id)} aria-expanded={open} className="flex h-6 items-center gap-2 rounded pr-2 text-left text-[12px] hover:bg-white/[0.04]" style={{ color: c.soft }}>
                    <ChevronRight className={`size-3.5 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} />
                    <span className="shrink-0">{block.summary}</span>
                    {!open && !single ? (
                        <span className="truncate font-plex-mono text-[11px]" style={{ color: c.faint }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join(", ")}
                        </span>
                    ) : null}
                    {single ? (
                        <span className="flex shrink-0 items-center gap-1 font-plex-mono text-[11px]" style={{ color: c.add }}>
                            <Check className="size-3" /> {single.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="ml-[6px] mt-1 border-l pl-3.5" style={{ borderColor: c.lineStrong }}>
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
        <div className="flex max-w-[760px] items-center gap-3 rounded-md border py-2 pl-3 pr-2" style={{ borderColor: pending ? "rgba(242,182,90,0.5)" : c.line, background: pending ? "rgba(242,182,90,0.06)" : c.well }}>
            <SquareTerminal className="size-4 shrink-0" style={{ color: pending ? c.amber : c.mute }} />
            <div className="min-w-0 flex-1">
                <div className="flex items-center gap-1.5 text-[11.5px]" style={{ color: c.soft }}>
                    {block.title} on
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} />
                    <span style={{ color: c.text }}>{host.name}</span>
                </div>
                <div className="truncate font-plex-mono text-[12.5px]" style={{ color: c.text }}>
                    <span style={{ color: c.faint }}>$ </span>
                    {block.command}
                </div>
            </div>
            {pending ? (
                <div className="flex shrink-0 items-center gap-1.5">
                    <button type="button" onClick={() => answerApproval("denied")} className="h-7 rounded px-2.5 text-[12px] hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        Deny
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="h-7 rounded border px-2.5 text-[12px] hover:bg-white/[0.06]" style={{ borderColor: c.lineStrong, color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("allowed")} className="h-7 rounded px-3 text-[12px] font-semibold hover:brightness-110" style={{ background: c.amber, color: c.well }}>
                        Allow
                    </button>
                </div>
            ) : (
                <span className="flex shrink-0 items-center gap-1.5 pr-1.5 text-[12px]" style={{ color: approval === "denied" ? c.del : c.add }}>
                    {approval === "denied" ? <CircleX className="size-3.5" /> : <Check className="size-3.5" />}
                    {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                </span>
            )}
        </div>
    );
}

function Composer() {
    const { chat, draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const host = hosts[workspace.host];
    return (
        <div className="flex w-[400px] shrink-0 flex-col border-l p-2.5" style={{ borderColor: c.line, background: c.side }}>
            <div className="flex min-h-0 flex-1 flex-col rounded-md border focus-within:border-[#4cc2ff]/60" style={{ borderColor: c.lineStrong, background: c.raised }}>
                <div className="flex h-7 shrink-0 items-center gap-2 border-b px-2.5 text-[11px]" style={{ borderColor: c.line, color: c.mute }}>
                    <StateDot state={chat.state} size={6} />
                    <span className="truncate" style={{ color: c.soft }}>
                        {chat.title}
                    </span>
                    <span className="ml-auto flex shrink-0 items-center gap-1.5">
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                    </span>
                </div>
                <textarea
                    value={draft}
                    onChange={(event) => setDraft(event.target.value)}
                    onKeyDown={(event) => {
                        if (event.key === "Enter" && !event.shiftKey) {
                            event.preventDefault();
                            send();
                        }
                    }}
                    placeholder="Ask for a change, @ for files, / for skills"
                    className="block min-h-0 w-full flex-1 resize-none bg-transparent px-2.5 py-2 text-[13.5px] leading-[1.55] outline-none placeholder:text-[#5b6c90]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex shrink-0 items-center gap-0.5 px-1.5 pb-1.5 text-[12px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} aria-expanded={menu === "model"} className="flex h-7 items-center gap-1.5 rounded px-2 font-medium hover:bg-white/[0.06]" style={{ color: c.text }}>
                        {model.name}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} aria-expanded={menu === "effort"} className="flex h-7 items-center gap-1.5 rounded px-2 hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        {effort}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <span className="ml-auto flex items-center gap-0.5">
                        <button type="button" className="flex size-7 items-center justify-center rounded hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Attach a file" title="Attach a file">
                            <Paperclip className="size-3.5" />
                        </button>
                        <button type="button" className="flex size-7 items-center justify-center rounded hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Dictate" title="Dictate">
                            <Mic className="size-3.5" />
                        </button>
                        <button type="button" onClick={send} className="ml-1 flex h-7 items-center gap-1.5 rounded px-2.5 text-[12px] font-semibold" style={{ background: draft.trim() ? c.accent : "rgba(140,172,255,0.12)", color: draft.trim() ? c.well : c.mute }} aria-label="Send">
                            Send <ArrowUp className="size-3.5" />
                        </button>
                    </span>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+4px)] left-1 z-30 w-[310px] rounded-md border p-1 shadow-[0_16px_40px_rgba(2,6,16,0.7)]" style={{ background: c.raised, borderColor: c.lineStrong }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent) => (
                                <div key={agent}>
                                    <div className="px-2 pb-0.5 pt-1.5 text-[10.5px] font-semibold uppercase tracking-[0.09em]" style={{ color: c.mute }}>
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
                                                className="flex h-7 w-full items-center gap-2 rounded px-2 text-left hover:bg-white/[0.06]"
                                                style={{ background: item.id === model.id ? c.select : undefined }}
                                            >
                                                <span className="shrink-0 text-[12.5px]" style={{ color: c.text }}>
                                                    {item.name}
                                                </span>
                                                <span className="min-w-0 flex-1 truncate text-[11px]" style={{ color: c.mute }}>
                                                    {item.note}
                                                </span>
                                                {item.id === model.id ? <Check className="size-3.5 shrink-0" style={{ color: c.accent }} /> : null}
                                            </button>
                                        ))}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+4px)] left-[86px] z-30 w-[170px] rounded-md border p-1 shadow-[0_16px_40px_rgba(2,6,16,0.7)]" style={{ background: c.raised, borderColor: c.lineStrong }}>
                            <div className="px-2 pb-0.5 pt-1.5 text-[10.5px] font-semibold uppercase tracking-[0.09em]" style={{ color: c.mute }}>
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
                                    className="flex h-7 w-full items-center justify-between rounded px-2 text-left text-[12.5px] hover:bg-white/[0.06]"
                                    style={{ color: c.text, background: item === effort ? c.select : undefined }}
                                >
                                    {item}
                                    {item === effort ? <Check className="size-3.5" style={{ color: c.accent }} /> : null}
                                </button>
                            ))}
                        </div>
                    ) : null}
                </div>
            </div>
        </div>
    );
}

function ChatView() {
    const { chat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <div className="flex min-h-0 flex-1">
            <div ref={scrollRef} className="min-h-0 min-w-0 flex-1 overflow-y-auto">
                <div className="pb-4 pt-2">
                    {chat.messages.length === 0 ? (
                        <div className="px-5 pt-12 text-[13px]" style={{ color: c.mute }}>
                            New chat in {terminalCwd}. Ask for a change.
                        </div>
                    ) : null}
                    {chat.messages.map((message) => (
                        <div key={message.id} className="flex gap-4 px-5 py-2.5" style={{ background: message.role === "user" ? "rgba(140,172,255,0.045)" : undefined }}>
                            <div className="w-[76px] shrink-0 pt-px text-right">
                                <div className="text-[12px] font-semibold" style={{ color: message.role === "user" ? c.accent : c.text }}>
                                    {message.role === "user" ? "You" : chat.model}
                                </div>
                                <div className="font-plex-mono text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                                    {message.time}
                                </div>
                                {message.seconds ? (
                                    <div className="font-plex-mono text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                        {message.seconds}s
                                    </div>
                                ) : null}
                            </div>
                            <div className="min-w-0 flex-1 space-y-2.5" style={{ color: c.text }}>
                                {message.blocks.map((block, index) => (
                                    <Block key={index} block={block} id={`${message.id}-${index}`} />
                                ))}
                            </div>
                        </div>
                    ))}
                    {chat.state === "working" ? (
                        <div className="flex items-center gap-4 px-5 py-2.5 text-[12.5px]" style={{ color: c.soft }}>
                            <span className="flex w-[76px] shrink-0 justify-end">
                                <span className="ide-pulse size-2 rounded-full" style={{ background: c.accent }} />
                            </span>
                            Working
                        </div>
                    ) : null}
                </div>
            </div>
            <Composer />
        </div>
    );
}

// Dock: terminal, changes, checks, search ----------------------------------------------

function TerminalView() {
    const { terminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const host = hosts[terminal.host];
    const prompt = (
        <>
            <span style={{ color: host.color }}>{host.name}</span> <span style={{ color: c.accent }}>{terminalCwd}</span> <span style={{ color: c.mute }}>({workspace.branch})</span> <span style={{ color: c.faint }}>$</span>{" "}
        </>
    );
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-3 pt-2 font-plex-mono text-[12.5px] leading-[19px]" style={{ background: c.well }}>
            {terminal.lines.map((line, index) =>
                line.kind === "prompt" ? (
                    <div key={index} className="mt-1 whitespace-pre-wrap first:mt-0">
                        {prompt}
                        <span style={{ color: c.text }}>{line.text}</span>
                    </div>
                ) : (
                    <div key={index} className="min-h-[19px] whitespace-pre-wrap" style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.faint : line.kind === "head" ? c.text : c.soft }}>
                        {line.text}
                    </div>
                ),
            )}
            <div className="mt-1">
                {prompt}
                <span className="ide-caret inline-block h-[14px] w-[7px] translate-y-[2px]" style={{ background: c.accent }} />
            </div>
        </div>
    );
}

function ChangesView() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1">
            <div className="w-[360px] shrink-0 overflow-y-auto border-r py-1.5" style={{ borderColor: c.line }}>
                {changes.map((item) => {
                    const active = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            className={`relative flex w-full items-center gap-2.5 px-4 py-1.5 text-left ${active ? "" : "hover:bg-white/[0.04]"}`}
                            style={{ background: active ? c.select : undefined }}
                        >
                            {active ? <span className="absolute inset-y-0 left-0 w-[2px]" style={{ background: c.accent }} /> : null}
                            <FileIcon path={item.path} />
                            <span className="min-w-0 flex-1">
                                <span className="block truncate text-[12.5px]" style={{ color: c.text }}>
                                    {baseName(item.path)}
                                </span>
                                <span className="block truncate font-plex-mono text-[10.5px]" style={{ color: c.mute }}>
                                    {dirName(item.path)}
                                </span>
                            </span>
                            <Delta added={item.added} removed={item.removed} />
                        </button>
                    );
                })}
                <div className="px-4 pt-2 text-[11px]" style={{ color: c.faint }}>
                    Click a diff line to open it in the editor.
                </div>
            </div>
            <div className="min-w-0 flex-1 overflow-auto font-plex-mono text-[12px] leading-[19px]" style={{ background: c.well }}>
                <div className="min-w-max pb-3">
                    {change.diff.map((line, index) =>
                        line.kind === "hunk" ? (
                            <div key={index} className="whitespace-pre px-4 py-0.5" style={{ color: c.mute, background: "rgba(140,172,255,0.06)" }}>
                                {line.text}
                            </div>
                        ) : (
                            <button
                                key={index}
                                type="button"
                                onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                className="flex w-full whitespace-pre text-left hover:brightness-125"
                                style={{ background: line.kind === "add" ? "rgba(90,209,160,0.10)" : line.kind === "del" ? "rgba(255,123,138,0.10)" : undefined, color: line.kind === "add" ? "#c4f0dc" : line.kind === "del" ? "#ffc9cf" : c.soft }}
                            >
                                <span className="w-10 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                    {line.oldLine ?? ""}
                                </span>
                                <span className="w-10 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                    {line.newLine ?? ""}
                                </span>
                                <span className="w-5 shrink-0 select-none text-center" style={{ color: line.kind === "add" ? c.add : line.kind === "del" ? c.del : c.faint }}>
                                    {line.kind === "add" ? "+" : line.kind === "del" ? "-" : " "}
                                </span>
                                <span className="pr-6">{line.text}</span>
                            </button>
                        ),
                    )}
                </div>
            </div>
        </div>
    );
}

function ChecksView() {
    const { workspace } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-5 py-4">
            <div className="flex items-baseline gap-2 text-[12.5px]" style={{ color: c.mute }}>
                <span className="text-[15px] font-semibold tabular-nums" style={{ color: c.text }}>
                    {passed} of {checks.length} passed
                </span>
                on <span className="font-plex-mono text-[12px]">{workspace.branch}</span>
            </div>
            <div className="mt-3 grid grid-cols-5 gap-2.5">
                {checks.map((check) => {
                    const color = check.state === "passed" ? c.add : check.state === "running" ? c.amber : check.state === "failed" ? c.del : c.faint;
                    const Icon = check.state === "passed" ? CircleCheck : check.state === "running" ? CircleDashed : check.state === "failed" ? CircleX : CircleSlash;
                    return (
                        <div key={check.name} className="rounded-md border px-3 py-2.5" style={{ borderColor: c.line, background: c.raised }}>
                            <div className="flex items-center gap-2 text-[11px] font-medium" style={{ color }}>
                                <Icon className={`size-3.5 ${check.state === "running" ? "ide-pulse" : ""}`} />
                                {check.state === "passed" ? "Passed" : check.state === "running" ? "Running" : check.state === "failed" ? "Failed" : "Skipped"}
                            </div>
                            <div className="mt-2 truncate text-[13px] font-medium" style={{ color: check.state === "skipped" ? c.mute : c.text }}>
                                {check.name}
                            </div>
                            <div className="mt-0.5 h-4 font-plex-mono text-[11px] tabular-nums" style={{ color: c.mute }}>
                                {check.duration}
                            </div>
                        </div>
                    );
                })}
            </div>
        </div>
    );
}

function SearchView() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1">
            <div className="w-[360px] shrink-0 border-r p-3" style={{ borderColor: c.line }}>
                <div className="flex h-8 items-center gap-2 rounded border px-2.5 focus-within:border-[#4cc2ff]" style={{ borderColor: c.lineStrong, background: c.well }}>
                    <Search className="size-3.5 shrink-0" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-plex-mono text-[12.5px] outline-none placeholder:text-[#5b6c90]"
                        style={{ color: c.text }}
                    />
                </div>
                <div className="mt-2.5 text-[12px] tabular-nums" style={{ color: c.soft }}>
                    {resultCount} results in {results.length} files
                </div>
                <div className="mt-2 space-y-px">
                    {results.map((file) => (
                        <button key={file.path} type="button" onClick={() => openFile(file.path, file.matches[0].line)} className="flex h-6 w-full items-center gap-2 rounded px-1.5 text-left text-[12px] hover:bg-white/[0.05]" style={{ color: c.soft }}>
                            <FileIcon path={file.path} />
                            <span className="min-w-0 flex-1 truncate">{baseName(file.path)}</span>
                            <span className="font-plex-mono text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                                {file.matches.length}
                            </span>
                        </button>
                    ))}
                </div>
            </div>
            <div className="min-h-0 min-w-0 flex-1 overflow-y-auto pb-3" style={{ background: c.well }}>
                {results.map((file) => (
                    <div key={file.path}>
                        <div className="sticky top-0 flex h-7 items-center gap-2 border-b px-4 text-[12px]" style={{ borderColor: c.line, background: c.dock, color: c.text }}>
                            <FileIcon path={file.path} />
                            <span className="font-medium">{baseName(file.path)}</span>
                            <span className="truncate font-plex-mono text-[11px]" style={{ color: c.mute }}>
                                {dirName(file.path)}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-[23px] w-full items-center gap-3 px-4 text-left hover:bg-white/[0.05]">
                                <span className="w-7 shrink-0 text-right font-plex-mono text-[11px] tabular-nums" style={{ color: c.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-plex-mono text-[12px]" style={{ color: c.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[2px] bg-[#4cc2ff]/25 text-[#dfe7f7]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
                {results.length === 0 ? (
                    <div className="px-4 pt-4 text-[12.5px]" style={{ color: c.mute }}>
                        No results. Try another word.
                    </div>
                ) : null}
            </div>
        </div>
    );
}

// Dock ---------------------------------------------------------------------------

function Dock() {
    const { chats, chat, selectChat, newChat, sideTab, setSideTab, openSearch, terminalId, setTerminalId } = useIde();
    // Chats and terminals are this dock's own tabs. Changes, Checks and Search follow the shared side tab,
    // so cmd-shift-F brings Search to the front.
    const [own, setOwn] = useState<"chat" | "terminal">("chat");
    const [tall, setTall] = useState(false);
    const view = sideTab === "files" ? own : sideTab;
    const tab = (active: boolean) => `relative flex h-full shrink-0 items-center gap-2 border-r px-3 text-[12.5px] ${active ? "" : "hover:bg-white/[0.03]"}`;
    const tabStyle = (active: boolean) => ({ borderColor: c.line, color: active ? c.text : c.mute, background: active ? c.dock : undefined });
    const top = <span className="absolute inset-x-0 top-0 h-[2px]" style={{ background: c.accent }} />;
    return (
        <section className="flex shrink-0 flex-col border-t" style={{ height: tall ? "68%" : "45%", background: c.dock, borderColor: c.lineStrong }}>
            <div className="flex h-9 shrink-0 items-stretch border-b" style={{ borderColor: c.line, background: c.side }}>
                {chats.map((item) => {
                    const active = view === "chat" && item.id === chat.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => {
                                selectChat(item.id);
                                setOwn("chat");
                                setSideTab("files");
                            }}
                            title={`${item.title}, ${agentStateLabels[item.state]}`}
                            className={tab(active)}
                            style={tabStyle(active)}
                        >
                            <MessageSquare className="size-3.5" />
                            {item.title}
                            <StateDot state={item.state} size={6} />
                            {active ? top : null}
                        </button>
                    );
                })}
                <button
                    type="button"
                    onClick={() => {
                        newChat();
                        setOwn("chat");
                        setSideTab("files");
                    }}
                    className="flex w-9 shrink-0 items-center justify-center border-r hover:bg-white/[0.04]"
                    style={{ borderColor: c.line, color: c.mute }}
                    aria-label="New chat"
                    title="New chat"
                >
                    <Plus className="size-3.5" />
                </button>
                {terminals.map((item) => {
                    const active = view === "terminal" && item.id === terminalId;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => {
                                setTerminalId(item.id);
                                setOwn("terminal");
                                setSideTab("files");
                            }}
                            className={tab(active)}
                            style={tabStyle(active)}
                        >
                            <TerminalSquare className="size-3.5" />
                            <span className="font-plex-mono text-[12px]">{item.title}</span>
                            <span className="flex items-center gap-1.5 text-[11px]" style={{ color: hosts[item.host].color }}>
                                <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                                {hosts[item.host].name}
                            </span>
                            {active ? top : null}
                        </button>
                    );
                })}
                <button type="button" onClick={() => setSideTab("changes")} className={tab(view === "changes")} style={tabStyle(view === "changes")}>
                    Changes
                    <span className="rounded-[3px] px-1 font-plex-mono text-[10.5px] tabular-nums" style={{ background: "rgba(140,172,255,0.12)", color: c.soft }}>
                        {changes.length}
                    </span>
                    {view === "changes" ? top : null}
                </button>
                <button type="button" onClick={() => setSideTab("checks")} className={tab(view === "checks")} style={tabStyle(view === "checks")}>
                    Checks
                    <CircleDashed className="ide-pulse size-3" style={{ color: c.amber }} />
                    {view === "checks" ? top : null}
                </button>
                <button type="button" onClick={openSearch} className={tab(view === "search")} style={tabStyle(view === "search")}>
                    Search
                    <Kbd>{"⌘⇧"}F</Kbd>
                    {view === "search" ? top : null}
                </button>
                <button type="button" onClick={() => setTall(!tall)} className="my-auto ml-auto mr-1.5 rounded p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label={tall ? "Make the dock smaller" : "Make the dock taller"} title={tall ? "Make the dock smaller" : "Make the dock taller"}>
                    {tall ? <Minimize2 className="size-3.5" /> : <Maximize2 className="size-3.5" />}
                </button>
            </div>
            {view === "chat" ? <ChatView /> : null}
            {view === "terminal" ? <TerminalView /> : null}
            {view === "changes" ? <ChangesView /> : null}
            {view === "checks" ? <ChecksView /> : null}
            {view === "search" ? <SearchView /> : null}
        </section>
    );
}

export default function BottomDock() {
    return (
        <div className="flex h-[100dvh] min-w-[1280px] flex-col overflow-hidden font-plex-sans antialiased" style={{ background: c.bg, color: c.text, ["--sb-thumb" as string]: "rgba(140,172,255,0.18)" }}>
            <TitleBar />
            <div className="flex min-h-0 flex-1">
                <Sidebar />
                <div className="flex min-w-0 flex-1 flex-col">
                    <Editor />
                    <Dock />
                </div>
            </div>
        </div>
    );
}
