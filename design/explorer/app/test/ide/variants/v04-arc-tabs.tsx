"use client";

import {
    ArrowLeft,
    ArrowUp,
    Check,
    ChevronDown,
    ChevronRight,
    CircleDashed,
    CircleSlash,
    Code2,
    FileCode2,
    FileJson,
    FileText,
    Folder,
    FolderOpen,
    GitBranch,
    GitPullRequest,
    MessageCircle,
    Mic,
    PanelLeft,
    PanelRight,
    Paperclip,
    Plus,
    Search,
    Settings,
    SquareTerminal,
    X,
    XCircle,
} from "lucide-react";
import { useEffect, useState } from "react";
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
import { useIde, type SideTab } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 4, "Arc Sidebar": the window is one tinted frame. Workspaces are tabs on the frame,
// the active one unfolds into its chats and open files, and the work sits in one inset card.

const c = {
    frame: "#2a2040",
    tab: "rgba(255,255,255,0.07)",
    tabActive: "rgba(255,255,255,0.15)",
    onFrame: "#f3eefb",
    onFrameSoft: "#c9c0dc",
    onFrameMute: "#978bb1",
    onFrameFaint: "#6f6488",
    card: "#16131d",
    raised: "#201c2b",
    sunken: "#110e17",
    line: "rgba(255,255,255,0.07)",
    lineStrong: "rgba(255,255,255,0.12)",
    text: "#eeeaf5",
    soft: "#bab3c8",
    mute: "#867e97",
    faint: "#5d566d",
    accent: "#c4a7ff",
    accentSoft: "rgba(196,167,255,0.14)",
    add: "#7fd8a0",
    del: "#ff8d8d",
    amber: "#f5c26b",
    coral: "#ff9670",
    sky: "#7cc4ff",
};

const codeTheme: CodeTheme = {
    fg: "#dcd7e6",
    comment: "#6c647d",
    keyword: "#c4a7ff",
    string: "#9fdcb0",
    number: "#f5c26b",
    type: "#7cc4ff",
    fn: "#ffb38a",
    prop: "#e5a6d3",
    punct: "#8a8299",
    gutter: "#4b4459",
    gutterActive: "#cfc8dc",
    activeLine: "rgba(196,167,255,0.06)",
    flash: "rgba(196,167,255,0.30)",
    link: "#c4a7ff",
    hoverBg: "#231e30",
    hoverBorder: "rgba(255,255,255,0.14)",
    hoverFg: "#eeeaf5",
};

const stateColor: Record<AgentState, string> = {
    working: c.amber,
    "needs-you": c.coral,
    idle: "rgba(255,255,255,0.22)",
    unread: c.sky,
    error: c.del,
};

const repoColor: Record<string, string> = {
    fitfight: "#8fd9a8",
    "voice-agent": "#8fb6ff",
    pitlane: "#ffa98a",
    blend: "#e3b1ff",
};

const favoriteIds = ["tie-break", "ide-rebuild", "voice-agent"];

function StateDot({ state, size = 7 }: { state: AgentState; size?: number }) {
    return (
        <span
            className={`inline-block shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`}
            style={{ width: size, height: size, background: stateColor[state] }}
            title={agentStateLabels[state]}
        />
    );
}

/** The tab "favicon": the repo's first letter on its color. */
function RepoMark({ repo, size = 18 }: { repo: string; size?: number }) {
    return (
        <span
            className="flex shrink-0 items-center justify-center rounded-[6px] font-bold uppercase text-[#1a1426]"
            style={{ width: size, height: size, fontSize: size * 0.56, background: repoColor[repo] ?? c.accent }}
            title={repo}
        >
            {repo[0]}
        </span>
    );
}

function FileIcon({ path, className = "size-3.5" }: { path: string; className?: string }) {
    if (path.endsWith(".json")) return <FileJson className={`shrink-0 ${className}`} style={{ color: c.amber }} />;
    if (path.endsWith(".md")) return <FileText className={`shrink-0 ${className}`} style={{ color: c.sky }} />;
    return <FileCode2 className={`shrink-0 ${className}`} style={{ color: c.accent }} />;
}

function Kbd({ children, onFrame = false }: { children: React.ReactNode; onFrame?: boolean }) {
    return (
        <kbd
            className="rounded-[5px] px-1.5 py-px font-manrope text-[10.5px] font-semibold"
            style={{ background: onFrame ? "rgba(255,255,255,0.09)" : "rgba(255,255,255,0.06)", color: onFrame ? c.onFrameMute : c.mute }}
        >
            {children}
        </kbd>
    );
}

function Counts({ added, removed, className = "" }: { added: number; removed: number; className?: string }) {
    return (
        <span className={`shrink-0 font-geist-mono tabular-nums ${className}`}>
            <span style={{ color: c.add }}>+{compact(added)}</span> <span style={{ color: c.del }}>-{compact(removed)}</span>
        </span>
    );
}

// Sidebar, on the frame ---------------------------------------------------------

function WorkspaceTab({ row }: { row: Workspace }) {
    const { workspace, selectWorkspace, chats, chat, selectChat, newChat, openFiles, activeFile, openFile, closeFile, center } = useIde();
    const active = row.id === workspace.id;
    const loud = row.agent === "needs-you" || row.agent === "unread";
    return (
        <div>
            <button
                type="button"
                onClick={() => selectWorkspace(row.id)}
                className={`flex h-9 w-full items-center gap-2.5 rounded-[10px] px-2.5 text-left transition-colors ${active ? "" : "hover:bg-white/[0.07]"}`}
                style={{ background: active ? c.tabActive : undefined, boxShadow: active ? "0 1px 2px rgba(0,0,0,0.25)" : undefined }}
            >
                <span className="relative">
                    <RepoMark repo={row.repo} />
                    {row.agent !== "idle" ? (
                        <span className="absolute -bottom-1 -right-1 flex rounded-full p-[2px]" style={{ background: active ? "#4b4260" : c.frame }}>
                            <StateDot state={row.agent} size={6} />
                        </span>
                    ) : null}
                </span>
                <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: active || loud ? c.onFrame : c.onFrameSoft, fontWeight: active || loud ? 600 : 500 }}>
                    {row.title}
                </span>
                {row.host !== "home" ? (
                    <span className="flex shrink-0 items-center gap-1 text-[10.5px] font-semibold" style={{ color: hosts[row.host].color }}>
                        <span className="size-1.5 rounded-full" style={{ background: hosts[row.host].color }} />
                        {hosts[row.host].short}
                    </span>
                ) : null}
                <Counts added={row.added} removed={row.removed} className="text-[10.5px]" />
            </button>
            {active ? (
                <div className="relative mb-1.5 ml-[19px] mt-1 space-y-px pl-3">
                    <span className="absolute bottom-1 left-0 top-1 w-px" style={{ background: "rgba(255,255,255,0.12)" }} />
                    {chats.map((item) => {
                        const on = center === "chat" && item.id === chat.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                onClick={() => selectChat(item.id)}
                                className={`flex h-[30px] w-full items-center gap-2 rounded-lg px-2 text-left text-[12.5px] transition-colors ${on ? "" : "hover:bg-white/[0.07]"}`}
                                style={{ background: on ? "rgba(255,255,255,0.11)" : undefined, color: on ? c.onFrame : c.onFrameSoft }}
                            >
                                <MessageCircle className="size-3.5 shrink-0" style={{ color: on ? c.accent : c.onFrameMute }} />
                                <span className="min-w-0 flex-1 truncate font-medium">{item.title}</span>
                                {item.state !== "idle" ? (
                                    <span className="flex items-center gap-1.5 text-[10.5px] font-semibold" style={{ color: stateColor[item.state] }}>
                                        {agentStateLabels[item.state]}
                                        <StateDot state={item.state} size={6} />
                                    </span>
                                ) : (
                                    <span className="text-[10.5px]" style={{ color: c.onFrameFaint }}>
                                        {item.model}
                                    </span>
                                )}
                            </button>
                        );
                    })}
                    <button type="button" onClick={newChat} className="flex h-[30px] w-full items-center gap-2 rounded-lg px-2 text-left text-[12.5px] font-medium hover:bg-white/[0.07]" style={{ color: c.onFrameMute }}>
                        <Plus className="size-3.5" /> New chat
                    </button>
                    {openFiles.length ? (
                        <div className="px-2 pb-0.5 pt-2 text-[10.5px] font-bold uppercase tracking-[0.08em]" style={{ color: c.onFrameFaint }}>
                            Open files
                        </div>
                    ) : null}
                    {openFiles.map((path) => {
                        const on = center === "code" && path === activeFile;
                        return (
                            <div
                                key={path}
                                className={`group flex h-[30px] items-center rounded-lg pr-1 text-[12.5px] transition-colors ${on ? "" : "hover:bg-white/[0.07]"}`}
                                style={{ background: on ? "rgba(255,255,255,0.11)" : undefined, color: on ? c.onFrame : c.onFrameSoft }}
                            >
                                <button type="button" onClick={() => openFile(path)} className="flex h-full min-w-0 flex-1 items-center gap-2 pl-2 text-left">
                                    <FileIcon path={path} />
                                    <span className="truncate font-geist-mono text-[12px]">{baseName(path)}</span>
                                </button>
                                <button type="button" onClick={() => closeFile(path)} className="rounded-md p-1 opacity-0 hover:bg-white/10 group-hover:opacity-100" style={{ color: c.onFrameMute }} aria-label={`Close ${baseName(path)}`}>
                                    <X className="size-3" />
                                </button>
                            </div>
                        );
                    })}
                </div>
            ) : null}
        </div>
    );
}

function Sidebar() {
    const { workspace, selectWorkspace } = useIde();
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    const favorites = favoriteIds.map((id) => workspaces.find((item) => item.id === id)).filter((item): item is Workspace => Boolean(item));
    return (
        <aside className="flex w-[292px] shrink-0 flex-col">
            <div className="flex h-12 shrink-0 items-center gap-2 pl-4 pr-2">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
                <button type="button" className="ml-auto rounded-lg p-1.5 hover:bg-white/[0.08]" style={{ color: c.onFrameMute }} aria-label="Hide sidebar">
                    <PanelLeft className="size-4" />
                </button>
            </div>
            <div className="px-3">
                <button type="button" className="flex h-9 w-full items-center gap-2.5 rounded-[11px] px-3 text-left text-[13px] font-medium transition-colors hover:bg-white/[0.11]" style={{ background: c.tab, color: c.onFrameMute }}>
                    <Search className="size-3.5" />
                    Go to anything
                    <span className="ml-auto">
                        <Kbd onFrame>{"⌘"}K</Kbd>
                    </span>
                </button>
                <div className="mt-2 grid grid-cols-3 gap-2">
                    {favorites.map((item) => {
                        const active = item.id === workspace.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                onClick={() => selectWorkspace(item.id)}
                                title={item.title}
                                className={`flex h-[60px] flex-col justify-between rounded-[12px] p-2.5 text-left transition-colors ${active ? "" : "hover:bg-white/[0.11]"}`}
                                style={{ background: active ? c.tabActive : c.tab }}
                            >
                                <span className="flex w-full items-center justify-between">
                                    <RepoMark repo={item.repo} size={20} />
                                    <StateDot state={item.agent} />
                                </span>
                                <span className="w-full truncate text-[11px] font-semibold" style={{ color: active ? c.onFrame : c.onFrameSoft }}>
                                    {item.title}
                                </span>
                            </button>
                        );
                    })}
                </div>
            </div>
            <div className="mt-4 flex items-center gap-2 px-5">
                <span className="text-[12px] font-bold tracking-[0.01em]" style={{ color: c.onFrame }}>
                    {org.name}
                </span>
                <span className="text-[11px] font-medium" style={{ color: c.onFrameMute }}>
                    {org.account}
                </span>
                <span className="ml-auto flex items-center gap-1.5 text-[10.5px] font-semibold tabular-nums" style={{ color: c.onFrameMute }}>
                    <span className="h-1 w-8 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.12)" }}>
                        <span className="block h-full rounded-full" style={{ width: `${org.usage}%`, background: c.accent }} />
                    </span>
                    {org.usage}%
                </span>
            </div>
            <div className="mx-5 mt-2.5 h-px" style={{ background: "rgba(255,255,255,0.09)" }} />
            <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-3">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id && item.org === org.id);
                    if (!rows.length) return null;
                    return (
                        <section key={group.id} className="mt-3">
                            <div className="flex items-center gap-2 px-2.5 pb-1 text-[10.5px] font-bold uppercase tracking-[0.08em]" style={{ color: c.onFrameFaint }}>
                                {group.label}
                                <span className="tabular-nums">{rows.length}</span>
                            </div>
                            <div className="space-y-px">
                                {rows.map((row) => (
                                    <WorkspaceTab key={row.id} row={row} />
                                ))}
                            </div>
                        </section>
                    );
                })}
                <button type="button" className="mt-3 flex h-9 w-full items-center gap-2.5 rounded-[10px] px-2.5 text-[13px] font-medium hover:bg-white/[0.07]" style={{ color: c.onFrameMute }}>
                    <span className="flex size-[18px] items-center justify-center">
                        <Plus className="size-4" />
                    </span>
                    New workspace
                    <span className="ml-auto">
                        <Kbd onFrame>{"⌘"}N</Kbd>
                    </span>
                </button>
            </div>
            <div className="flex h-12 shrink-0 items-center px-3">
                <button type="button" className="rounded-lg p-1.5 hover:bg-white/[0.08]" style={{ color: c.onFrameMute }} aria-label="Settings">
                    <Settings className="size-4" />
                </button>
                <div className="flex flex-1 items-center justify-center gap-1.5">
                    {organizations.map((item) => {
                        const active = item.id === org.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                title={`${item.name}, ${item.account}`}
                                aria-label={`Switch to ${item.name}`}
                                onClick={() => {
                                    const first = workspaces.find((row) => row.org === item.id);
                                    if (!active && first) selectWorkspace(first.id);
                                }}
                                className={`flex h-7 items-center gap-1.5 rounded-lg px-2 text-[11.5px] font-bold transition-colors ${active ? "" : "hover:bg-white/[0.08]"}`}
                                style={{ background: active ? c.tabActive : undefined, color: active ? c.onFrame : c.onFrameMute }}
                            >
                                <span className="flex size-4 items-center justify-center rounded-[5px] text-[9.5px]" style={{ background: active ? c.accent : "rgba(255,255,255,0.14)", color: active ? "#1a1426" : c.onFrameSoft }}>
                                    {item.initial}
                                </span>
                                {item.name}
                            </button>
                        );
                    })}
                </div>
                <span className="flex items-center gap-1.5 pr-1 text-[10.5px] font-semibold" style={{ color: c.onFrameMute }} title="Home Mac online">
                    <span className="size-1.5 rounded-full" style={{ background: hosts.home.color }} />
                    Home
                </span>
            </div>
        </aside>
    );
}

// Chat ------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    if (call.kind === "bash")
        return (
            <div className="flex items-center gap-2.5">
                <span className="w-14 shrink-0 font-semibold" style={{ color: c.mute }}>
                    Ran
                </span>
                <span className="truncate font-geist-mono text-[12px]" style={{ color: c.soft }}>
                    {call.command}
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-1 font-semibold" style={{ color: call.ok ? c.add : c.del }}>
                    <Check className="size-3" /> {call.result}
                </span>
                <span className="shrink-0 font-geist-mono text-[11px] tabular-nums" style={{ color: c.faint }}>
                    {call.seconds}s
                </span>
            </div>
        );
    if (call.kind === "search")
        return (
            <div className="flex items-center gap-2.5">
                <span className="w-14 shrink-0 font-semibold" style={{ color: c.mute }}>
                    Searched
                </span>
                <span className="font-geist-mono text-[12px]" style={{ color: c.soft }}>
                    {call.query}
                </span>
                <span className="ml-auto text-[11.5px] tabular-nums" style={{ color: c.faint }}>
                    {call.hits} hits
                </span>
            </div>
        );
    return (
        <div className="flex items-center gap-2.5">
            <span className="w-14 shrink-0 font-semibold" style={{ color: c.mute }}>
                {call.kind === "read" ? "Read" : "Edited"}
            </span>
            <button type="button" onClick={() => openFile(call.path)} className="truncate font-geist-mono text-[12px] hover:underline" style={{ color: c.accent }}>
                {baseName(call.path)}
            </button>
            {call.kind === "read" ? (
                <span className="ml-auto font-geist-mono text-[11px] tabular-nums" style={{ color: c.faint }}>
                    lines {call.lines}
                </span>
            ) : (
                <Counts added={call.added} removed={call.removed} className="ml-auto text-[11px]" />
            )}
        </div>
    );
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    const { openTools, toggleTools, approval, answerApproval } = useIde();
    if (block.type === "text") {
        return (
            <RichText
                text={block.text}
                className="space-y-2 text-[14.5px] leading-[1.7]"
                codeClassName="rounded-md bg-white/[0.07] px-1.5 py-0.5 font-geist-mono text-[12.5px] text-[#eeeaf5]"
                linkClassName="rounded-md bg-[#c4a7ff]/[0.14] px-1.5 py-0.5 font-geist-mono text-[12.5px] font-medium text-[#d5c0ff] hover:bg-[#c4a7ff]/25"
                boldClassName="font-bold text-white"
                bulletClassName="text-[#867e97]"
                listClassName="space-y-2"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-2 text-[12.5px]" style={{ color: c.mute }}>
                <CircleDashed className="size-3.5 shrink-0" />
                <span className="shrink-0 font-semibold">Thought for {block.seconds}s</span>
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
            <div className="overflow-hidden rounded-[14px] text-[12.5px]" style={{ background: c.raised }}>
                <button type="button" onClick={() => toggleTools(id)} className="flex h-10 w-full items-center gap-2.5 px-3.5 text-left hover:bg-white/[0.03]" style={{ color: c.soft }}>
                    <ChevronRight className={`size-3.5 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} />
                    <span className="shrink-0 font-semibold" style={{ color: c.text }}>
                        {block.summary}
                    </span>
                    {!open && !only ? (
                        <span className="truncate font-geist-mono text-[11.5px]" style={{ color: c.faint }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join("  ")}
                        </span>
                    ) : null}
                    {only && only.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1 font-semibold" style={{ color: only.ok ? c.add : c.del }}>
                            <Check className="size-3.5" /> {only.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="space-y-2 border-t px-3.5 py-3 pl-[38px]" style={{ borderColor: c.line }}>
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
        <div className="rounded-[18px] p-4" style={{ background: pending ? "rgba(255,150,112,0.09)" : c.raised, boxShadow: pending ? "inset 0 0 0 1px rgba(255,150,112,0.32)" : undefined }}>
            <div className="flex items-center gap-2 text-[13px] font-semibold" style={{ color: c.text }}>
                <SquareTerminal className="size-4" style={{ color: c.coral }} />
                {block.title} on
                <span className="flex items-center gap-1.5 rounded-full px-2 py-0.5 text-[12px]" style={{ background: "rgba(255,255,255,0.07)" }}>
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
            </div>
            <div className="mt-3 rounded-xl px-3.5 py-2.5 font-geist-mono text-[12.5px]" style={{ background: c.sunken, color: c.text }}>
                <span style={{ color: c.faint }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="mt-3 flex items-center gap-2">
                    <button type="button" onClick={() => answerApproval("allowed")} className="h-8 rounded-full px-4 text-[12.5px] font-bold text-[#1a1426] transition-opacity hover:opacity-90" style={{ background: c.onFrame }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="h-8 rounded-full bg-white/[0.08] px-4 text-[12.5px] font-semibold hover:bg-white/[0.13]" style={{ color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="h-8 rounded-full px-3 text-[12.5px] font-semibold hover:bg-white/[0.08]" style={{ color: c.soft }}>
                        Deny
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11.5px] font-medium" style={{ color: c.mute }}>
                        <Kbd>{"↵"}</Kbd> allow <Kbd>esc</Kbd> deny
                    </span>
                </div>
            ) : (
                <div className="mt-3 flex items-center gap-2 text-[12.5px] font-semibold" style={{ color: approval === "denied" ? c.del : c.add }}>
                    {approval === "denied" ? <XCircle className="size-4" /> : <Check className="size-4" />}
                    {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                </div>
            )}
        </div>
    );
}

function ChatView() {
    const { chat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto">
            <div className="mx-auto max-w-[720px] space-y-7 px-8 pb-8 pt-7">
                {chat.messages.length === 0 ? (
                    <div className="pt-28 text-center">
                        <div className="text-[17px] font-bold" style={{ color: c.text }}>
                            {chat.title}
                        </div>
                        <div className="mt-1.5 text-[13.5px]" style={{ color: c.mute }}>
                            A new chat in {terminalCwd}. Ask for a change.
                        </div>
                    </div>
                ) : null}
                {chat.messages.map((message) =>
                    message.role === "user" ? (
                        <div key={message.id} className="flex flex-col items-end gap-1.5">
                            <div className="max-w-[84%] rounded-[20px] rounded-br-[6px] px-4 py-3 text-[14.5px] leading-[1.6]" style={{ background: "#3a2d57", color: c.onFrame }}>
                                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} /> : null))}
                            </div>
                            <span className="pr-1 text-[11px] font-medium tabular-nums" style={{ color: c.faint }}>
                                {message.time}
                            </span>
                        </div>
                    ) : (
                        <div key={message.id} className="space-y-3.5" style={{ color: c.text }}>
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                            <div className="flex items-center gap-2 text-[11px] font-medium tabular-nums" style={{ color: c.faint }}>
                                <span>{chat.model}</span>
                                <span>{message.time}</span>
                                {message.seconds ? <span>worked {message.seconds}s</span> : null}
                            </div>
                        </div>
                    ),
                )}
                {chat.state === "working" ? (
                    <div className="flex items-center gap-2.5 text-[13px] font-semibold" style={{ color: c.soft }}>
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
    return (
        <div className="shrink-0 px-8 pb-6">
            <div className="mx-auto max-w-[720px] rounded-[22px] p-1.5" style={{ background: c.raised, boxShadow: `inset 0 0 0 1px ${c.lineStrong}` }}>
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
                    className="block w-full resize-none bg-transparent px-3.5 pt-2.5 text-[14.5px] leading-[1.55] outline-none placeholder:text-[#746c85]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex items-center gap-1.5 pt-1 text-[12.5px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex h-8 items-center gap-1.5 rounded-full bg-white/[0.06] px-3 font-bold hover:bg-white/[0.11]" style={{ color: c.text }} aria-label="Choose model">
                        {model.name}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex h-8 items-center gap-1.5 rounded-full bg-white/[0.06] px-3 font-semibold hover:bg-white/[0.11]" style={{ color: c.soft }} aria-label="Choose effort">
                        {effort}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" className="flex size-8 items-center justify-center rounded-full hover:bg-white/[0.08]" style={{ color: c.mute }} aria-label="Attach">
                        <Paperclip className="size-4" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11.5px] font-semibold" style={{ color: c.mute }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                    </span>
                    <button type="button" className="ml-1 flex size-8 items-center justify-center rounded-full hover:bg-white/[0.08]" style={{ color: c.mute }} aria-label="Dictate">
                        <Mic className="size-4" />
                    </button>
                    <button type="button" onClick={send} className="flex size-8 items-center justify-center rounded-full text-[#1a1426] transition-colors" style={{ background: draft.trim() ? c.accent : "#4a425a" }} aria-label="Send">
                        <ArrowUp className="size-4" strokeWidth={2.5} />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+10px)] left-0 z-30 w-[312px] rounded-[18px] p-2 shadow-[0_24px_60px_-12px_rgba(0,0,0,0.7)]" style={{ background: "#262133", boxShadow: `0 24px 60px -12px rgba(0,0,0,0.7), inset 0 0 0 1px ${c.lineStrong}` }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent) => (
                                <div key={agent}>
                                    <div className="px-3 pb-1 pt-2.5 text-[10.5px] font-bold uppercase tracking-[0.08em]" style={{ color: c.mute }}>
                                        {agent}
                                    </div>
                                    {models
                                        .filter((item) => item.agent === agent)
                                        .map((item) => {
                                            const on = item.id === model.id;
                                            return (
                                                <button
                                                    key={item.id}
                                                    type="button"
                                                    onClick={() => {
                                                        setModel(item.id);
                                                        setMenu(null);
                                                    }}
                                                    className={`flex w-full items-center gap-3 rounded-xl px-3 py-2 text-left ${on ? "" : "hover:bg-white/[0.06]"}`}
                                                    style={{ background: on ? c.accentSoft : undefined }}
                                                >
                                                    <span className="min-w-0 flex-1">
                                                        <span className="block text-[13px] font-bold" style={{ color: c.text }}>
                                                            {item.name}
                                                        </span>
                                                        <span className="block text-[11.5px] font-medium" style={{ color: c.mute }}>
                                                            {item.note}
                                                        </span>
                                                    </span>
                                                    {on ? <Check className="size-4" style={{ color: c.accent }} /> : null}
                                                </button>
                                            );
                                        })}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+10px)] left-[104px] z-30 w-[188px] rounded-[18px] p-2" style={{ background: "#262133", boxShadow: `0 24px 60px -12px rgba(0,0,0,0.7), inset 0 0 0 1px ${c.lineStrong}` }}>
                            <div className="px-3 pb-1 pt-1.5 text-[10.5px] font-bold uppercase tracking-[0.08em]" style={{ color: c.mute }}>
                                Effort
                            </div>
                            {efforts.map((item, index) => {
                                const on = item === effort;
                                return (
                                    <button
                                        key={item}
                                        type="button"
                                        onClick={() => {
                                            setEffort(item);
                                            setMenu(null);
                                        }}
                                        className={`flex h-9 w-full items-center gap-2.5 rounded-xl px-3 text-left text-[13px] font-semibold ${on ? "" : "hover:bg-white/[0.06]"}`}
                                        style={{ background: on ? c.accentSoft : undefined, color: c.text }}
                                    >
                                        <span className="flex items-end gap-[2px]">
                                            {efforts.map((_, bar) => (
                                                <span key={bar} className="w-[3px] rounded-full" style={{ height: 4 + bar * 2, background: bar <= index ? c.accent : "rgba(255,255,255,0.14)" }} />
                                            ))}
                                        </span>
                                        {item}
                                        {on ? <Check className="ml-auto size-3.5" style={{ color: c.accent }} /> : null}
                                    </button>
                                );
                            })}
                        </div>
                    ) : null}
                </div>
            </div>
        </div>
    );
}

// Code ------------------------------------------------------------------------

function CodePane() {
    const { activeFile, openFiles, openFile, closeFile, canGoBack, goBack, workspace } = useIde();
    if (!activeFile) {
        return (
            <div className="flex min-h-0 flex-1 flex-col items-center justify-center gap-2 text-center">
                <Code2 className="size-6" style={{ color: c.faint }} />
                <div className="text-[14px] font-bold" style={{ color: c.text }}>
                    No file open
                </div>
                <div className="text-[13px]" style={{ color: c.mute }}>
                    Pick a file in Files, or click a file link in the chat.
                </div>
            </div>
        );
    }
    const segments = activeFile.split("/");
    return (
        <div className="flex min-h-0 min-w-0 flex-1 flex-col">
            <div className="flex h-11 shrink-0 items-center gap-1 overflow-x-auto px-3">
                {openFiles.map((path) => {
                    const active = path === activeFile;
                    return (
                        <div
                            key={path}
                            className={`group flex h-8 shrink-0 items-center rounded-[10px] pr-1.5 text-[12.5px] transition-colors ${active ? "" : "hover:bg-white/[0.05]"}`}
                            style={{ background: active ? c.raised : undefined, color: active ? c.text : c.mute }}
                        >
                            <button type="button" onClick={() => openFile(path)} className="flex h-full items-center gap-2 pl-3 pr-1.5">
                                <FileIcon path={path} />
                                <span className="font-geist-mono text-[12px]">{baseName(path)}</span>
                            </button>
                            <button type="button" onClick={() => closeFile(path)} className={`rounded-md p-0.5 hover:bg-white/10 ${active ? "" : "opacity-0 group-hover:opacity-100"}`} aria-label={`Close ${baseName(path)}`}>
                                <X className="size-3" />
                            </button>
                        </div>
                    );
                })}
            </div>
            <div className="flex h-8 shrink-0 items-center gap-1.5 border-b px-3 text-[12px] font-medium" style={{ borderColor: c.line, color: c.mute }}>
                <button type="button" disabled={!canGoBack} onClick={goBack} className="mr-1 flex size-6 items-center justify-center rounded-md hover:bg-white/[0.07] disabled:opacity-30" aria-label="Go back" title="Go back">
                    <ArrowLeft className="size-3.5" />
                </button>
                <span className="flex min-w-0 items-center gap-1 overflow-hidden whitespace-nowrap">
                    {segments.map((segment, index) => (
                        <span key={index} className="flex shrink-0 items-center gap-1">
                            {index > 0 ? <ChevronRight className="size-3" style={{ color: c.faint }} /> : null}
                            <span style={{ color: index === segments.length - 1 ? c.text : c.mute }}>{segment}</span>
                        </span>
                    ))}
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-1.5 pl-3 text-[11.5px]" style={{ color: c.mute }}>
                    <Kbd>{"⌘"}</Kbd> click a name to open its definition
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                <CodeView path={activeFile} theme={codeTheme} className="font-geist-mono text-[13px] leading-[22px]" />
            </div>
            <div className="flex h-7 shrink-0 items-center gap-4 border-t px-4 text-[11px] font-medium" style={{ borderColor: c.line, color: c.mute }}>
                <span>{languageOf(activeFile)}</span>
                <span>Spaces: 4</span>
                <span>UTF-8</span>
                <span className="ml-auto flex items-center gap-1.5">
                    <span className="size-1.5 rounded-full" style={{ background: hosts[workspace.host].color }} /> Saved on {hosts[workspace.host].name}
                </span>
            </div>
        </div>
    );
}

// Right panel inside the card ---------------------------------------------------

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
                            className={`flex h-7 w-full items-center gap-1.5 rounded-lg pr-2.5 text-left text-[12.5px] font-medium ${active ? "" : "hover:bg-white/[0.05]"}`}
                            style={{ paddingLeft: 8 + depth * 13, background: active ? c.accentSoft : undefined, color: active ? c.text : node.mark ? c.amber : c.soft }}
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
                            <span className="truncate">{node.name}</span>
                            {node.mark ? (
                                <span className="ml-auto font-geist-mono text-[10.5px] font-semibold" style={{ color: c.amber }}>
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

function SearchPanel() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="px-3 pt-1">
                <div className="flex h-9 items-center gap-2 rounded-[11px] px-3" style={{ background: c.sunken, boxShadow: `inset 0 0 0 1px ${c.accent}66` }}>
                    <Search className="size-3.5 shrink-0" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-geist-mono text-[12.5px] outline-none placeholder:text-[#5d566d]"
                        style={{ color: c.text }}
                    />
                    <Kbd>{"⌘⇧"}F</Kbd>
                </div>
                <div className="px-1 pb-1 pt-2.5 text-[11.5px] font-semibold tabular-nums" style={{ color: c.mute }}>
                    {resultCount} results in {results.length} files
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                {results.map((file) => (
                    <div key={file.path} className="mb-2">
                        <div className="flex h-7 items-center gap-2 px-2 text-[12.5px] font-semibold" style={{ color: c.text }}>
                            <FileIcon path={file.path} />
                            <span className="shrink-0">{baseName(file.path)}</span>
                            <span className="truncate text-[11px] font-medium" style={{ color: c.faint }}>
                                {dirName(file.path)}
                            </span>
                            <span className="ml-auto rounded-full px-1.5 text-[10.5px] tabular-nums" style={{ background: "rgba(255,255,255,0.07)", color: c.soft }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-[26px] w-full items-center gap-2.5 rounded-lg pl-7 pr-2 text-left hover:bg-white/[0.05]">
                                <span className="w-5 shrink-0 text-right font-geist-mono text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-geist-mono text-[12px]" style={{ color: c.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[4px] bg-[#c4a7ff]/25 px-px text-[#e4d6ff]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
                {results.length === 0 ? (
                    <div className="px-2 pt-6 text-center text-[12.5px]" style={{ color: c.mute }}>
                        Type 2 letters or more to search every file.
                    </div>
                ) : null}
            </div>
        </div>
    );
}

function ChangesPanel() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="space-y-px px-2">
                {changes.map((item) => {
                    const active = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            className={`flex h-8 w-full items-center gap-2 rounded-lg px-2.5 text-left text-[12.5px] ${active ? "" : "hover:bg-white/[0.05]"}`}
                            style={{ background: active ? c.accentSoft : undefined }}
                        >
                            <FileIcon path={item.path} />
                            <span className="shrink-0 font-semibold" style={{ color: c.text }}>
                                {baseName(item.path)}
                            </span>
                            <span className="truncate text-[11px] font-medium" style={{ color: c.faint }}>
                                {dirName(item.path)}
                            </span>
                            <Counts added={item.added} removed={item.removed} className="ml-auto text-[11px]" />
                        </button>
                    );
                })}
            </div>
            <div className="mx-3 mb-3 mt-2 min-h-0 flex-1 overflow-auto rounded-[12px] py-1 font-geist-mono text-[11.5px] leading-[20px]" style={{ background: c.sunken }}>
                <div className="min-w-max">
                    {change.diff.map((line, index) =>
                        line.kind === "hunk" ? (
                            <div key={index} className="whitespace-pre px-3 py-0.5" style={{ color: c.accent, background: "rgba(196,167,255,0.07)" }}>
                                {line.text}
                            </div>
                        ) : (
                            <button
                                key={index}
                                type="button"
                                title="Open this line in the editor"
                                onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                className="flex w-full whitespace-pre text-left hover:brightness-125"
                                style={{
                                    background: line.kind === "add" ? "rgba(127,216,160,0.10)" : line.kind === "del" ? "rgba(255,141,141,0.10)" : undefined,
                                    color: line.kind === "add" ? "#c6efd3" : line.kind === "del" ? "#ffc9c9" : c.soft,
                                }}
                            >
                                <span className="w-9 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                    {line.newLine ?? line.oldLine}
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
    );
}

function ChecksPanel() {
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-3">
            <div className="rounded-[12px] px-3.5 py-3" style={{ background: c.raised }}>
                <div className="flex items-baseline justify-between text-[12.5px] font-semibold" style={{ color: c.text }}>
                    <span>
                        {passed} of {checks.length} passed
                    </span>
                    <span className="text-[11.5px] font-medium" style={{ color: c.amber }}>
                        1 running
                    </span>
                </div>
                <div className="mt-2.5 flex gap-1">
                    {checks.map((check) => (
                        <span
                            key={check.name}
                            className={`h-1.5 flex-1 rounded-full ${check.state === "running" ? "ide-pulse" : ""}`}
                            style={{ background: check.state === "passed" ? c.add : check.state === "running" ? c.amber : check.state === "failed" ? c.del : "rgba(255,255,255,0.12)" }}
                        />
                    ))}
                </div>
            </div>
            <div className="mt-2 space-y-px">
                {checks.map((check) => (
                    <div key={check.name} className="flex h-9 items-center gap-2.5 rounded-lg px-2.5 text-[12.5px] font-medium">
                        {check.state === "passed" ? (
                            <Check className="size-4" style={{ color: c.add }} />
                        ) : check.state === "running" ? (
                            <CircleDashed className="ide-pulse size-4" style={{ color: c.amber }} />
                        ) : check.state === "failed" ? (
                            <XCircle className="size-4" style={{ color: c.del }} />
                        ) : (
                            <CircleSlash className="size-4" style={{ color: c.faint }} />
                        )}
                        <span style={{ color: check.state === "skipped" ? c.mute : c.text }}>{check.name}</span>
                        <span className="ml-auto font-geist-mono text-[11px] tabular-nums" style={{ color: c.faint }}>
                            {check.state === "skipped" ? "skipped" : check.duration}
                        </span>
                    </div>
                ))}
            </div>
        </div>
    );
}

function TerminalPanel() {
    const { terminalId, setTerminalId, workspace } = useIde();
    const [open, setOpen] = useState(true);
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const host = hosts[terminal.host];
    return (
        <div className={`m-2 mt-0 flex shrink-0 flex-col overflow-hidden rounded-[14px] ${open ? "h-[40%] min-h-[250px]" : ""}`} style={{ background: c.sunken }}>
            <div className="flex h-10 shrink-0 items-center gap-1 px-1.5">
                {terminals.map((item) => {
                    const active = item.id === terminal.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => {
                                setTerminalId(item.id);
                                setOpen(true);
                            }}
                            className={`flex h-7 items-center gap-1.5 rounded-lg px-2.5 text-[12px] font-semibold ${active ? "" : "hover:bg-white/[0.05]"}`}
                            style={{ background: active ? "rgba(255,255,255,0.08)" : undefined, color: active ? c.text : c.mute }}
                        >
                            <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                            <span className="font-geist-mono">{item.title}</span>
                            <span className="text-[11px] font-medium" style={{ color: active ? hosts[item.host].color : c.faint }}>
                                {hosts[item.host].name}
                            </span>
                        </button>
                    );
                })}
                <button type="button" className="flex size-7 items-center justify-center rounded-lg hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-3.5" />
                </button>
                <button type="button" onClick={() => setOpen(!open)} className="ml-auto flex size-7 items-center justify-center rounded-lg hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label={open ? "Hide terminal" : "Show terminal"}>
                    <ChevronDown className={`size-3.5 transition-transform ${open ? "" : "rotate-180"}`} />
                </button>
            </div>
            {open ? (
                <div className="min-h-0 flex-1 overflow-y-auto px-3.5 pb-3 font-geist-mono text-[11.5px] leading-[19px]">
                    {terminal.lines.map((line, index) =>
                        line.kind === "prompt" ? (
                            <div key={index} className="mt-1.5 whitespace-pre-wrap break-all first:mt-0">
                                <span style={{ color: host.color }}>{terminalCwd}</span>
                                <span style={{ color: c.faint }}> on </span>
                                <span style={{ color: c.accent }}>{workspace.branch}</span>
                                <span style={{ color: c.faint }}> $ </span>
                                <span style={{ color: c.text }}>{line.text}</span>
                            </div>
                        ) : (
                            <div
                                key={index}
                                className="min-h-[19px] whitespace-pre-wrap break-all"
                                style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.faint : line.kind === "head" ? c.text : c.soft }}
                            >
                                {line.text}
                            </div>
                        ),
                    )}
                    <div className="mt-1.5">
                        <span style={{ color: host.color }}>{terminalCwd}</span>
                        <span style={{ color: c.faint }}> $ </span>
                        <span className="ide-caret inline-block h-[13px] w-[7px] translate-y-[2px] rounded-[1px]" style={{ background: c.accent }} />
                    </div>
                </div>
            ) : null}
        </div>
    );
}

function RightPanel() {
    const { sideTab, setSideTab, openSearch } = useIde();
    const tabs: { id: SideTab; label: string; count?: number }[] = [
        { id: "files", label: "Files" },
        { id: "changes", label: "Changes", count: changes.length },
        { id: "checks", label: "Checks" },
        { id: "search", label: "Search" },
    ];
    return (
        <aside className="flex w-[392px] shrink-0 flex-col border-l" style={{ borderColor: c.line }}>
            <div className="flex h-12 shrink-0 items-center gap-1 px-3">
                {tabs.map((tab) => {
                    const active = sideTab === tab.id;
                    return (
                        <button
                            key={tab.id}
                            type="button"
                            onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))}
                            className={`flex h-7 items-center gap-1.5 rounded-full px-3 text-[12.5px] font-semibold transition-colors ${active ? "" : "hover:bg-white/[0.05]"}`}
                            style={{ background: active ? "rgba(255,255,255,0.09)" : undefined, color: active ? c.text : c.mute }}
                        >
                            {tab.label}
                            {tab.count ? (
                                <span className="tabular-nums" style={{ color: active ? c.accent : c.faint }}>
                                    {tab.count}
                                </span>
                            ) : null}
                        </button>
                    );
                })}
            </div>
            <div className="flex min-h-0 flex-1 flex-col">
                {sideTab === "files" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-2">
                        <Tree nodes={fileTree} depth={0} />
                    </div>
                ) : null}
                {sideTab === "changes" ? <ChangesPanel /> : null}
                {sideTab === "checks" ? <ChecksPanel /> : null}
                {sideTab === "search" ? <SearchPanel /> : null}
            </div>
            <TerminalPanel />
        </aside>
    );
}

// The card ----------------------------------------------------------------------

function Card() {
    const { workspace, center, setCenter, chat, activeFile, searchFocusKey } = useIde();
    const [panelOpen, setPanelOpen] = useState(true);
    const host = hosts[workspace.host];

    // Cmd-shift-F must show the search box even when the panel is hidden.
    useEffect(() => {
        if (searchFocusKey > 0) setPanelOpen(true);
    }, [searchFocusKey]);

    return (
        <main className="flex min-w-0 flex-1 flex-col overflow-hidden rounded-[14px]" style={{ background: c.card, boxShadow: "0 0 0 1px rgba(0,0,0,0.35), 0 8px 24px -8px rgba(0,0,0,0.5)" }}>
            <header className="relative flex h-[52px] shrink-0 items-center gap-3 border-b pl-5 pr-3" style={{ borderColor: c.line }}>
                <div className="flex min-w-0 items-center gap-3" style={{ maxWidth: "calc(50% - 120px)" }}>
                    <RepoMark repo={workspace.repo} size={20} />
                    <span className="shrink-0 text-[14.5px] font-bold" style={{ color: c.text }}>
                        {workspace.title}
                    </span>
                    <span className="flex min-w-0 items-center gap-1.5 font-geist-mono text-[11.5px]" style={{ color: c.mute }}>
                        <GitBranch className="size-3.5 shrink-0" />
                        <span className="truncate">{workspace.branch}</span>
                    </span>
                </div>
                <div className="absolute left-1/2 flex h-8 -translate-x-1/2 items-center rounded-full p-[3px]" style={{ background: c.sunken, boxShadow: `inset 0 0 0 1px ${c.line}` }}>
                    {(
                        [
                            { id: "chat", label: "Chat", icon: MessageCircle, detail: chat.title },
                            { id: "code", label: "Code", icon: Code2, detail: activeFile ? baseName(activeFile) : "No file" },
                        ] as const
                    ).map((item) => {
                        const active = center === item.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                onClick={() => setCenter(item.id)}
                                title={item.detail}
                                className="flex h-[26px] items-center gap-1.5 rounded-full px-3.5 text-[12.5px] font-bold transition-colors"
                                style={{ background: active ? "#3a2d57" : undefined, color: active ? c.onFrame : c.mute }}
                            >
                                <item.icon className="size-3.5" />
                                {item.label}
                            </button>
                        );
                    })}
                </div>
                <div className="ml-auto flex shrink-0 items-center gap-2">
                    <span className="flex h-7 items-center gap-1.5 rounded-full px-2.5 text-[11.5px] font-semibold" style={{ background: "rgba(255,255,255,0.05)", color: c.soft }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                    </span>
                    <button type="button" className="flex h-7 items-center gap-1.5 rounded-full bg-white/[0.08] px-3 text-[12px] font-bold hover:bg-white/[0.13]" style={{ color: c.text }}>
                        <GitPullRequest className="size-3.5" /> {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                    </button>
                    <button
                        type="button"
                        onClick={() => setPanelOpen(!panelOpen)}
                        className="flex size-7 items-center justify-center rounded-lg hover:bg-white/[0.08]"
                        style={{ color: panelOpen ? c.accent : c.mute }}
                        aria-label={panelOpen ? "Hide side panel" : "Show side panel"}
                        aria-pressed={panelOpen}
                    >
                        <PanelRight className="size-4" />
                    </button>
                </div>
            </header>
            <div className="flex min-h-0 flex-1">
                <div className="flex min-w-0 flex-1 flex-col">
                    {center === "code" ? (
                        <CodePane />
                    ) : (
                        <>
                            <ChatView />
                            <Composer />
                        </>
                    )}
                </div>
                {panelOpen ? <RightPanel /> : null}
            </div>
        </main>
    );
}

export default function ArcTabs() {
    return (
        <div className="flex h-[100dvh] min-w-[1240px] overflow-hidden py-2 pr-2 font-manrope antialiased" style={{ background: c.frame, color: c.text, ["--sb-thumb" as string]: "rgba(255,255,255,0.14)" }}>
            <Sidebar />
            <Card />
        </div>
    );
}
