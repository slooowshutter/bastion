"use client";

import {
    ArrowLeft,
    ArrowUp,
    Check,
    ChevronDown,
    ChevronRight,
    CircleDashed,
    CircleSlash,
    FileCode2,
    FileJson,
    FileText,
    Folder,
    FolderOpen,
    GitBranch,
    GitPullRequest,
    GripVertical,
    Mic,
    PanelLeftClose,
    PanelLeftOpen,
    Paperclip,
    Plus,
    Search,
    Settings,
    SquareTerminal,
    TerminalSquare,
    X,
    XCircle,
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

// Design 2, "Split Center": the conversation and the code sit side by side, always.
// A narrow workspaces rail on the left, one bottom panel under both panes.

const c = {
    window: "#08090a",
    rail: "#0c0d0f",
    pane: "#101113",
    editor: "#0e0f11",
    raised: "#17191d",
    hover: "#1b1d22",
    line: "rgba(255,255,255,0.07)",
    lineStrong: "rgba(255,255,255,0.12)",
    text: "#eceef2",
    soft: "#aeb2bb",
    mute: "#767a85",
    faint: "#4d515b",
    accent: "#3d7dff",
    accentSoft: "rgba(61,125,255,0.14)",
    accentText: "#8fb4ff",
    add: "#46c98b",
    del: "#f0685f",
    amber: "#e3a53a",
};

const codeTheme: CodeTheme = {
    fg: "#d5d8df",
    comment: "#5c616d",
    keyword: "#7aa5ff",
    string: "#9bd3a8",
    number: "#e0b46c",
    type: "#7fd0dc",
    fn: "#eceef2",
    prop: "#b9c0cf",
    punct: "#7b808c",
    gutter: "#3f434c",
    gutterActive: "#aeb2bb",
    activeLine: "rgba(255,255,255,0.03)",
    flash: "rgba(61,125,255,0.32)",
    link: "#8fb4ff",
    hoverBg: "#17191d",
    hoverBorder: "rgba(255,255,255,0.14)",
    hoverFg: "#eceef2",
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
    return <Icon className="size-3.5 shrink-0" style={{ color: c.mute }} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="rounded-[4px] border px-1 py-px font-geist text-[10.5px] font-medium" style={{ borderColor: c.line, color: c.mute, background: "rgba(255,255,255,0.03)" }}>
            {children}
        </kbd>
    );
}

function Delta({ added, removed, short = false }: { added: number; removed: number; short?: boolean }) {
    return (
        <span className="shrink-0 font-geist-mono text-[10.5px] tabular-nums">
            <span style={{ color: c.add }}>+{short ? compact(added) : added}</span> <span style={{ color: c.del }}>-{short ? compact(removed) : removed}</span>
        </span>
    );
}

// Window title bar -------------------------------------------------------------

function TitleBar() {
    const { workspace, openSearch } = useIde();
    const host = hosts[workspace.host];
    return (
        <header className="flex h-10 shrink-0 items-center border-b" style={{ background: c.rail, borderColor: c.line }}>
            <div className="flex w-[230px] shrink-0 items-center gap-2 px-4">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
            </div>
            <div className="flex min-w-0 flex-1 items-center gap-3 pr-3">
                <span className="truncate text-[13px] font-semibold tracking-[-0.01em]" style={{ color: c.text }}>
                    {workspace.title}
                </span>
                <span className="flex min-w-0 items-center gap-1.5 font-geist-mono text-[11.5px]" style={{ color: c.mute }}>
                    <GitBranch className="size-3.5 shrink-0" />
                    <span className="truncate">{workspace.branch}</span>
                </span>
                <Delta added={workspace.added} removed={workspace.removed} short />
                <span className="ml-auto flex shrink-0 items-center gap-2">
                    <span className="flex h-6 items-center gap-1.5 rounded-md border px-2 text-[11.5px] font-medium" style={{ borderColor: c.line, color: c.soft }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                    </span>
                    <button type="button" onClick={openSearch} className="flex h-6 items-center gap-2 rounded-md border px-2 text-[11.5px] hover:bg-white/[0.05]" style={{ borderColor: c.line, color: c.mute }}>
                        <Search className="size-3" /> Search files <Kbd>{"⌘⇧"}F</Kbd>
                    </button>
                    <button type="button" className="flex h-6 items-center gap-1.5 rounded-md px-2.5 text-[11.5px] font-semibold text-white hover:brightness-110" style={{ background: c.accent }}>
                        <GitPullRequest className="size-3.5" /> Create PR
                    </button>
                </span>
            </div>
        </header>
    );
}

// Left rail: workspaces ----------------------------------------------------------

function Rail() {
    const { workspace, selectWorkspace } = useIde();
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    return (
        <aside className="flex w-[230px] shrink-0 flex-col border-r" style={{ background: c.rail, borderColor: c.line }}>
            <div className="flex items-center gap-1 p-2">
                <button type="button" className="flex min-w-0 flex-1 items-center gap-2 rounded-md px-1.5 py-1 text-left hover:bg-white/[0.05]">
                    <span className="flex size-5 shrink-0 items-center justify-center rounded-[5px] text-[10.5px] font-semibold text-white" style={{ background: c.accent }}>
                        {org.initial}
                    </span>
                    <span className="min-w-0 flex-1">
                        <span className="block truncate text-[12.5px] font-medium leading-4" style={{ color: c.text }}>
                            {org.name}
                        </span>
                        <span className="block truncate text-[10.5px] leading-[14px]" style={{ color: c.mute }}>
                            {org.account}, {org.usage}%
                        </span>
                    </span>
                    <ChevronDown className="size-3 shrink-0" style={{ color: c.mute }} />
                </button>
                <button type="button" className="rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.soft }} aria-label="New workspace" title="New workspace">
                    <Plus className="size-4" />
                </button>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-2">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    return (
                        <section key={group.id} className="mt-2.5 first:mt-1">
                            <div className="flex h-6 items-center justify-between px-2 text-[10.5px] font-medium uppercase tracking-[0.07em]" style={{ color: c.faint }}>
                                <span>{group.label}</span>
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
                                        className={`relative flex h-7 w-full items-center gap-2 rounded-md pl-2 pr-1.5 text-left ${selected ? "" : "hover:bg-white/[0.04]"}`}
                                        style={{ background: selected ? c.accentSoft : undefined }}
                                    >
                                        {selected ? <span className="absolute -left-1.5 top-1.5 h-4 w-[3px] rounded-r-full" style={{ background: c.accent }} /> : null}
                                        <StateDot state={row.agent} />
                                        <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: selected || loud ? c.text : c.soft, fontWeight: loud ? 600 : 400 }}>
                                            {row.title}
                                        </span>
                                        {row.host !== "home" ? <span className="size-1.5 shrink-0 rounded-full" style={{ background: hosts[row.host].color }} /> : null}
                                        <Delta added={row.added} removed={row.removed} short />
                                    </button>
                                );
                            })}
                        </section>
                    );
                })}
            </div>
            <div className="flex h-8 shrink-0 items-center gap-3 border-t px-3 text-[10.5px]" style={{ borderColor: c.line, color: c.mute }}>
                {(["home", "this", "work"] as const).map((id) => (
                    <span key={id} className="flex items-center gap-1.5">
                        <span className="size-1.5 rounded-full" style={{ background: hosts[id].color }} /> {hosts[id].short}
                    </span>
                ))}
                <button type="button" className="ml-auto rounded p-1 hover:bg-white/[0.06]" aria-label="Settings">
                    <Settings className="size-3.5" />
                </button>
            </div>
        </aside>
    );
}

// Chat pane ----------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Search" : call.kind === "edit" ? "Edit" : "Run";
    return (
        <div className="flex h-6 items-center gap-2 font-geist-mono text-[11.5px]">
            <span className="w-11 shrink-0 font-geist text-[11px]" style={{ color: c.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate hover:underline" style={{ color: c.accentText }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="truncate" style={{ color: c.soft }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 tabular-nums" style={{ color: c.faint }}>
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
                className="space-y-2 text-[13.5px] leading-[1.62]"
                codeClassName="rounded-[4px] bg-white/[0.07] px-1 py-px font-geist-mono text-[12px] text-[#eceef2]"
                linkClassName="rounded-[4px] bg-[#3d7dff]/15 px-1 py-px font-geist-mono text-[12px] text-[#8fb4ff] hover:bg-[#3d7dff]/30 cursor-pointer"
                bulletClassName="text-[#4d515b]"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-2 text-[12px]" style={{ color: c.mute }}>
                <CircleDashed className="size-3.5 shrink-0" />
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
            <div className="rounded-md border" style={{ borderColor: c.line, background: c.editor }}>
                <button type="button" onClick={() => toggleTools(id)} aria-expanded={open} className="flex h-8 w-full items-center gap-2 px-2.5 text-left text-[12px] hover:bg-white/[0.03]" style={{ color: c.soft }}>
                    <ChevronRight className={`size-3.5 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} />
                    <span className="shrink-0">{block.summary}</span>
                    {!open && !single ? (
                        <span className="truncate font-geist-mono text-[11px]" style={{ color: c.faint }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join(", ")}
                        </span>
                    ) : null}
                    {single ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1 font-geist-mono text-[11px]" style={{ color: c.add }}>
                            <Check className="size-3" /> {single.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="border-t px-2.5 py-1.5 pl-8" style={{ borderColor: c.line }}>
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
        <div className="overflow-hidden rounded-lg border" style={{ borderColor: pending ? "rgba(61,125,255,0.5)" : c.line, background: c.editor }}>
            <div className="flex h-9 items-center gap-2 border-b px-3 text-[12px]" style={{ borderColor: c.line, color: c.soft }}>
                <SquareTerminal className="size-3.5" style={{ color: pending ? c.accent : c.mute }} />
                <span className="font-medium" style={{ color: c.text }}>
                    {block.title}
                </span>
                <span className="ml-auto flex items-center gap-1.5">
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
            </div>
            <div className="px-3 py-2.5 font-geist-mono text-[12.5px]" style={{ color: c.text }}>
                <span style={{ color: c.faint }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="flex items-center gap-1.5 border-t px-3 py-2" style={{ borderColor: c.line }}>
                    <button type="button" onClick={() => answerApproval("allowed")} className="h-7 rounded-md px-3 text-[12px] font-semibold text-white hover:brightness-110" style={{ background: c.accent }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="h-7 rounded-md border px-3 text-[12px] font-medium hover:bg-white/[0.06]" style={{ borderColor: c.lineStrong, color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="h-7 rounded-md px-3 text-[12px] font-medium hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        Deny
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11px]" style={{ color: c.mute }}>
                        <Kbd>{"↵"}</Kbd> allow <Kbd>esc</Kbd> deny
                    </span>
                </div>
            ) : (
                <div className="flex items-center gap-2 border-t px-3 py-2 text-[12px]" style={{ borderColor: c.line, color: approval === "denied" ? c.del : c.add }}>
                    {approval === "denied" ? <XCircle className="size-3.5" /> : <Check className="size-3.5" />}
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
        <div className="shrink-0 px-4 pb-4">
            <div className="rounded-lg border focus-within:border-[#3d7dff]/70" style={{ borderColor: c.lineStrong, background: c.raised }}>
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
                    className="block w-full resize-none bg-transparent px-3 pt-2.5 text-[13.5px] leading-[1.55] outline-none placeholder:text-[#5f636e]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex items-center gap-0.5 px-1.5 pb-1.5 text-[12px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} aria-expanded={menu === "model"} className="flex h-7 items-center gap-1.5 rounded-md px-2 font-medium hover:bg-white/[0.06]" style={{ color: c.text }}>
                        {model.name}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} aria-expanded={menu === "effort"} className="flex h-7 items-center gap-1.5 rounded-md px-2 hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        {effort}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" className="flex size-7 items-center justify-center rounded-md hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Attach a file">
                        <Paperclip className="size-3.5" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 pr-1 text-[11px]" style={{ color: c.mute }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                    </span>
                    <button type="button" className="flex size-7 items-center justify-center rounded-md hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Dictate">
                        <Mic className="size-3.5" />
                    </button>
                    <button type="button" onClick={send} className="flex size-7 items-center justify-center rounded-md text-white" style={{ background: draft.trim() ? c.accent : "#2a2d34", color: draft.trim() ? "#fff" : c.mute }} aria-label="Send">
                        <ArrowUp className="size-4" />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+4px)] left-1 z-30 w-[290px] rounded-lg border p-1 shadow-[0_16px_48px_rgba(0,0,0,0.6)]" style={{ background: c.raised, borderColor: c.lineStrong }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent) => (
                                <div key={agent}>
                                    <div className="px-2 pb-1 pt-2 text-[10.5px] font-medium uppercase tracking-[0.07em]" style={{ color: c.faint }}>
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
                                                className="flex h-8 w-full items-center gap-2 rounded-md px-2 text-left hover:bg-white/[0.06]"
                                                style={{ background: item.id === model.id ? c.accentSoft : undefined }}
                                            >
                                                <span className="shrink-0 text-[12.5px] font-medium" style={{ color: c.text }}>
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
                        <div className="absolute bottom-[calc(100%+4px)] left-[88px] z-30 w-[168px] rounded-lg border p-1 shadow-[0_16px_48px_rgba(0,0,0,0.6)]" style={{ background: c.raised, borderColor: c.lineStrong }}>
                            <div className="px-2 pb-1 pt-2 text-[10.5px] font-medium uppercase tracking-[0.07em]" style={{ color: c.faint }}>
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
                                    className="flex h-7 w-full items-center justify-between rounded-md px-2 text-left text-[12.5px] hover:bg-white/[0.06]"
                                    style={{ color: c.text, background: item === effort ? c.accentSoft : undefined }}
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

function ChatPane() {
    const { chats, chat, selectChat, newChat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <section className="flex min-w-0 flex-1 basis-0 flex-col" style={{ background: c.pane }}>
            <div className="flex h-9 shrink-0 items-stretch border-b" style={{ borderColor: c.line }}>
                {chats.map((item) => {
                    const active = item.id === chat.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => selectChat(item.id)}
                            className={`relative flex min-w-0 items-center gap-2 border-r px-3 text-[12.5px] ${active ? "" : "hover:bg-white/[0.03]"}`}
                            style={{ borderColor: c.line, color: active ? c.text : c.mute, background: active ? c.raised : undefined }}
                        >
                            <StateDot state={item.state} size={6} />
                            <span className="truncate">{item.title}</span>
                            {active ? <span className="absolute inset-x-0 top-0 h-[2px]" style={{ background: c.accent }} /> : null}
                        </button>
                    );
                })}
                <button type="button" onClick={newChat} className="flex w-9 shrink-0 items-center justify-center hover:bg-white/[0.04]" style={{ color: c.mute }} aria-label="New chat" title="New chat">
                    <Plus className="size-3.5" />
                </button>
                <span className="ml-auto flex shrink-0 items-center gap-1.5 px-3 text-[11px]" style={{ color: c.mute }}>
                    {chat.model}
                    <span style={{ color: c.faint }}>/</span>
                    {agentStateLabels[chat.state]}
                </span>
            </div>
            <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto">
                <div className="space-y-5 px-5 pb-6 pt-5">
                    {chat.messages.length === 0 ? (
                        <div className="pt-20 text-center text-[13px]" style={{ color: c.mute }}>
                            New chat in {terminalCwd}. Ask for a change.
                        </div>
                    ) : null}
                    {chat.messages.map((message) =>
                        message.role === "user" ? (
                            <div key={message.id} className="rounded-lg border-l-2 py-2.5 pl-3.5 pr-3 text-[13.5px] leading-[1.6]" style={{ borderColor: c.accent, background: c.raised, color: c.text }}>
                                <div className="mb-1 flex items-center gap-2 text-[11px]" style={{ color: c.mute }}>
                                    <span className="font-medium" style={{ color: c.soft }}>
                                        You
                                    </span>
                                    <span className="tabular-nums">{message.time}</span>
                                </div>
                                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} /> : null))}
                            </div>
                        ) : (
                            <div key={message.id} className="space-y-3 pl-1" style={{ color: c.text }}>
                                {message.blocks.map((block, index) => (
                                    <Block key={index} block={block} id={`${message.id}-${index}`} />
                                ))}
                                <div className="flex items-center gap-2 text-[11px] tabular-nums" style={{ color: c.faint }}>
                                    <span>{message.time}</span>
                                    {message.seconds ? <span>Worked for {message.seconds}s</span> : null}
                                </div>
                            </div>
                        ),
                    )}
                    {chat.state === "working" ? (
                        <div className="flex items-center gap-2 pl-1 text-[12.5px]" style={{ color: c.soft }}>
                            <span className="ide-pulse size-2 rounded-full" style={{ background: c.accent }} /> Working
                        </div>
                    ) : null}
                </div>
            </div>
            <Composer />
        </section>
    );
}

// Editor pane --------------------------------------------------------------------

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
                            className={`flex h-6 w-full items-center gap-1.5 pr-2 text-left text-[12px] ${active ? "" : "hover:bg-white/[0.04]"}`}
                            style={{ paddingLeft: 8 + depth * 9, background: active ? c.accentSoft : undefined, color: active ? c.text : node.mark ? c.amber : c.soft }}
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
                                <span className="shrink-0 font-geist-mono text-[10px]" style={{ color: c.amber }}>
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

function EditorPane() {
    const { openFiles, activeFile, openFile, closeFile, canGoBack, goBack } = useIde();
    const [treeOpen, setTreeOpen] = useState(true);
    const segments = activeFile ? activeFile.split("/") : [];
    return (
        <section className="flex min-w-0 flex-1 basis-0" style={{ background: c.editor }}>
            {treeOpen ? (
                <div className="flex w-[188px] shrink-0 flex-col border-r" style={{ borderColor: c.line, background: c.pane }}>
                    <div className="flex h-9 shrink-0 items-center border-b pl-3 pr-1 text-[10.5px] font-medium uppercase tracking-[0.07em]" style={{ borderColor: c.line, color: c.mute }}>
                        Files
                        <button type="button" onClick={() => setTreeOpen(false)} className="ml-auto rounded p-1.5 hover:bg-white/[0.06]" aria-label="Hide the file tree" title="Hide the file tree">
                            <PanelLeftClose className="size-3.5" />
                        </button>
                    </div>
                    <div className="min-h-0 flex-1 overflow-y-auto py-1">
                        <Tree nodes={fileTree} depth={0} />
                    </div>
                </div>
            ) : null}
            <div className="flex min-w-0 flex-1 flex-col">
                <div className="flex h-9 shrink-0 items-stretch overflow-hidden border-b" style={{ borderColor: c.line, background: c.pane }}>
                    {treeOpen ? null : (
                        <button type="button" onClick={() => setTreeOpen(true)} className="flex w-9 shrink-0 items-center justify-center border-r hover:bg-white/[0.04]" style={{ borderColor: c.line, color: c.mute }} aria-label="Show the file tree" title="Show the file tree">
                            <PanelLeftOpen className="size-3.5" />
                        </button>
                    )}
                    {openFiles.map((path) => {
                        const active = path === activeFile;
                        return (
                            <div key={path} className={`group relative flex min-w-0 items-center border-r pl-3 pr-1.5 ${active ? "" : "hover:bg-white/[0.03]"}`} style={{ borderColor: c.line, background: active ? c.editor : undefined }}>
                                <button type="button" onClick={() => openFile(path)} title={path} className="flex min-w-0 items-center gap-1.5 text-[12px]" style={{ color: active ? c.text : c.mute }}>
                                    <FileIcon path={path} />
                                    <span className="truncate font-geist-mono">{baseName(path)}</span>
                                </button>
                                <button type="button" onClick={() => closeFile(path)} className={`ml-1.5 shrink-0 rounded p-0.5 hover:bg-white/10 ${active ? "" : "opacity-0 group-hover:opacity-100"}`} style={{ color: c.mute }} aria-label={`Close ${baseName(path)}`}>
                                    <X className="size-3" />
                                </button>
                                {active ? <span className="absolute inset-x-0 top-0 h-[2px]" style={{ background: c.accent }} /> : null}
                            </div>
                        );
                    })}
                </div>
                {activeFile ? (
                    <>
                        <div className="flex h-7 shrink-0 items-center gap-1 border-b px-2 text-[11.5px]" style={{ borderColor: c.line, color: c.mute }}>
                            <button type="button" disabled={!canGoBack} onClick={goBack} className="rounded p-1 hover:bg-white/[0.06] disabled:opacity-30" aria-label="Go back" title="Go back">
                                <ArrowLeft className="size-3.5" />
                            </button>
                            <div className="flex min-w-0 items-center gap-1 overflow-hidden">
                                {segments.map((segment, index) => (
                                    <span key={index} className="flex shrink-0 items-center gap-1 last:shrink">
                                        {index > 0 ? <ChevronRight className="size-3" style={{ color: c.faint }} /> : null}
                                        <span className="truncate" style={{ color: index === segments.length - 1 ? c.text : c.mute }}>
                                            {segment}
                                        </span>
                                    </span>
                                ))}
                            </div>
                        </div>
                        <div className="min-h-0 flex-1 overflow-auto">
                            <CodeView path={activeFile} theme={codeTheme} className="font-geist-mono text-[12.5px] leading-[20px]" gutterWidth={46} padTop={10} />
                        </div>
                        <div className="flex h-6 shrink-0 items-center gap-4 border-t px-3 text-[11px]" style={{ borderColor: c.line, color: c.mute }}>
                            <span>{languageOf(activeFile)}</span>
                            <span>Spaces: 4</span>
                            <span className="flex items-center gap-1.5">
                                <Kbd>{"⌘"}</Kbd> click opens the definition
                            </span>
                            <span className="ml-auto flex items-center gap-1.5">
                                <span className="size-1.5 rounded-full" style={{ background: hosts.home.color }} /> Saved on {hosts.home.name}
                            </span>
                        </div>
                    </>
                ) : (
                    <div className="flex flex-1 flex-col items-center justify-center gap-2 text-[12.5px]" style={{ color: c.mute }}>
                        <FileCode2 className="size-5" style={{ color: c.faint }} />
                        Open a file from the tree, or click a file link in the chat.
                    </div>
                )}
            </div>
        </section>
    );
}

// Bottom panel: terminals, changes, checks, search ---------------------------------

function TerminalView() {
    const { terminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const host = hosts[terminal.host];
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-3 pt-1.5 font-geist-mono text-[12px] leading-[19px]">
            {terminal.lines.map((line, index) =>
                line.kind === "prompt" ? (
                    <div key={index} className="mt-1 whitespace-pre-wrap">
                        <span style={{ color: host.color }}>{terminalCwd}</span>
                        <span style={{ color: c.mute }}> git:(</span>
                        <span style={{ color: c.accentText }}>{workspace.branch}</span>
                        <span style={{ color: c.mute }}>)</span> <span style={{ color: c.text }}>{line.text}</span>
                    </div>
                ) : (
                    <div key={index} className="min-h-[19px] whitespace-pre-wrap" style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.faint : line.kind === "head" ? c.text : c.soft }}>
                        {line.text}
                    </div>
                ),
            )}
            <div className="mt-1">
                <span style={{ color: host.color }}>{terminalCwd}</span>
                <span style={{ color: c.mute }}> git:(</span>
                <span style={{ color: c.accentText }}>{workspace.branch}</span>
                <span style={{ color: c.mute }}>)</span> <span className="ide-caret inline-block h-[14px] w-[7px] translate-y-[2px]" style={{ background: c.soft }} />
            </div>
        </div>
    );
}

function ChangesView() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1">
            <div className="w-[340px] shrink-0 overflow-y-auto border-r p-1.5" style={{ borderColor: c.line }}>
                {changes.map((item) => (
                    <button
                        key={item.path}
                        type="button"
                        onClick={() => setSelectedChange(item.path)}
                        className={`flex h-7 w-full items-center gap-2 rounded-md px-2 text-left text-[12px] ${item.path === change.path ? "" : "hover:bg-white/[0.04]"}`}
                        style={{ background: item.path === change.path ? c.accentSoft : undefined }}
                    >
                        <FileIcon path={item.path} />
                        <span className="shrink-0" style={{ color: c.text }}>
                            {baseName(item.path)}
                        </span>
                        <span className="min-w-0 flex-1 truncate text-[11px]" style={{ color: c.faint }}>
                            {dirName(item.path)}
                        </span>
                        <Delta added={item.added} removed={item.removed} />
                    </button>
                ))}
                <div className="px-2 pt-2 text-[11px]" style={{ color: c.faint }}>
                    Click a line in the diff to open it in the editor.
                </div>
            </div>
            <div className="min-w-0 flex-1 overflow-auto font-geist-mono text-[11.5px] leading-[19px]">
                <div className="min-w-max">
                    {change.diff.map((line, index) =>
                        line.kind === "hunk" ? (
                            <div key={index} className="whitespace-pre px-3 py-0.5" style={{ color: c.accentText, background: "rgba(61,125,255,0.07)" }}>
                                {line.text}
                            </div>
                        ) : (
                            <button
                                key={index}
                                type="button"
                                onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                className="flex w-full whitespace-pre text-left hover:brightness-125"
                                style={{
                                    background: line.kind === "add" ? "rgba(70,201,139,0.10)" : line.kind === "del" ? "rgba(240,104,95,0.10)" : undefined,
                                    color: line.kind === "add" ? "#bfecd3" : line.kind === "del" ? "#f5bdb8" : c.soft,
                                }}
                            >
                                <span className="w-9 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                    {line.oldLine ?? ""}
                                </span>
                                <span className="w-9 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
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
    );
}

function ChecksView() {
    const { workspace } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <div className="flex min-h-0 flex-1">
            <div className="w-[440px] shrink-0 overflow-y-auto border-r p-1.5" style={{ borderColor: c.line }}>
                {checks.map((check) => (
                    <div key={check.name} className="flex h-7 items-center gap-2.5 rounded-md px-2 text-[12px]">
                        {check.state === "passed" ? (
                            <Check className="size-3.5" style={{ color: c.add }} />
                        ) : check.state === "running" ? (
                            <CircleDashed className="ide-pulse size-3.5" style={{ color: c.accent }} />
                        ) : check.state === "failed" ? (
                            <XCircle className="size-3.5" style={{ color: c.del }} />
                        ) : (
                            <CircleSlash className="size-3.5" style={{ color: c.faint }} />
                        )}
                        <span style={{ color: check.state === "skipped" ? c.mute : c.text }}>{check.name}</span>
                        <span className="ml-auto font-geist-mono text-[11px] tabular-nums" style={{ color: check.state === "running" ? c.accentText : c.faint }}>
                            {check.state === "skipped" ? "skipped" : check.state === "running" ? `running, ${check.duration}` : check.duration}
                        </span>
                    </div>
                ))}
            </div>
            <div className="flex min-w-0 flex-1 flex-col justify-center gap-3 px-8">
                <div className="flex items-baseline gap-2">
                    <span className="text-[28px] font-semibold tabular-nums tracking-[-0.02em]" style={{ color: c.text }}>
                        {passed}/{checks.length}
                    </span>
                    <span className="text-[12.5px]" style={{ color: c.mute }}>
                        checks passed on <span className="font-geist-mono text-[12px]">{workspace.branch}</span>
                    </span>
                </div>
                <div className="flex h-1.5 max-w-[420px] gap-1">
                    {checks.map((check) => (
                        <span
                            key={check.name}
                            className={`flex-1 rounded-full ${check.state === "running" ? "ide-pulse" : ""}`}
                            style={{ background: check.state === "passed" ? c.add : check.state === "running" ? c.accent : check.state === "failed" ? c.del : c.faint }}
                        />
                    ))}
                </div>
            </div>
        </div>
    );
}

function SearchView() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex shrink-0 items-center gap-3 px-3 pb-1.5 pt-2.5">
                <div className="flex h-8 w-[420px] items-center gap-2 rounded-md border px-2.5 focus-within:border-[#3d7dff]" style={{ borderColor: c.lineStrong, background: c.editor }}>
                    <Search className="size-3.5 shrink-0" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-geist-mono text-[12.5px] outline-none placeholder:text-[#5f636e]"
                        style={{ color: c.text }}
                    />
                    <span className="font-geist-mono text-[11px]" style={{ color: c.faint }}>
                        Aa .*
                    </span>
                </div>
                <span className="text-[11.5px] tabular-nums" style={{ color: c.mute }}>
                    {resultCount} results in {results.length} files
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                <div className="columns-2 gap-4">
                    {results.map((file) => (
                        <div key={file.path} className="mb-2 break-inside-avoid">
                            <div className="flex h-6 items-center gap-1.5 px-1.5 text-[12px]" style={{ color: c.text }}>
                                <FileIcon path={file.path} />
                                <span className="shrink-0 font-medium">{baseName(file.path)}</span>
                                <span className="min-w-0 flex-1 truncate text-[11px]" style={{ color: c.faint }}>
                                    {dirName(file.path)}
                                </span>
                                <span className="rounded px-1.5 text-[10.5px] tabular-nums" style={{ background: c.raised, color: c.soft }}>
                                    {file.matches.length}
                                </span>
                            </div>
                            {file.matches.map((match) => (
                                <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-6 w-full items-center gap-2 rounded px-1.5 text-left hover:bg-white/[0.05]">
                                    <span className="w-7 shrink-0 text-right font-geist-mono text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                        {match.line}
                                    </span>
                                    <span className="truncate font-geist-mono text-[11.5px]" style={{ color: c.soft }}>
                                        <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-sm bg-[#3d7dff]/30 text-white" />
                                    </span>
                                </button>
                            ))}
                        </div>
                    ))}
                </div>
                {results.length === 0 ? (
                    <div className="px-2 pt-4 text-[12px]" style={{ color: c.mute }}>
                        No results. Try another word.
                    </div>
                ) : null}
            </div>
        </div>
    );
}

function BottomPanel() {
    const { sideTab, setSideTab, openSearch, terminalId, setTerminalId } = useIde();
    const view = sideTab === "files" ? "terminal" : sideTab;
    const tab = (active: boolean) => `relative flex h-full items-center gap-2 px-3 text-[12px] ${active ? "" : "hover:bg-white/[0.03]"}`;
    const underline = <span className="absolute inset-x-2 bottom-0 h-[2px] rounded-full" style={{ background: c.accent }} />;
    return (
        <section className="flex h-[236px] shrink-0 flex-col border-t" style={{ background: c.rail, borderColor: c.lineStrong }}>
            <div className="flex h-9 shrink-0 items-center border-b pr-2" style={{ borderColor: c.line }}>
                {terminals.map((item) => {
                    const active = view === "terminal" && item.id === terminalId;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => {
                                setTerminalId(item.id);
                                setSideTab("files");
                            }}
                            className={tab(active)}
                            style={{ color: active ? c.text : c.mute }}
                        >
                            <TerminalSquare className="size-3.5" />
                            <span className="font-geist-mono">{item.title}</span>
                            <span className="flex items-center gap-1.5 text-[11px]" style={{ color: active ? c.soft : c.mute }}>
                                <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                                {hosts[item.host].name}
                            </span>
                            {active ? underline : null}
                        </button>
                    );
                })}
                <button type="button" className="flex size-7 items-center justify-center rounded-md hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New terminal" title="New terminal">
                    <Plus className="size-3.5" />
                </button>
                <span className="mx-2 h-4 w-px" style={{ background: c.lineStrong }} />
                <button type="button" onClick={() => setSideTab("changes")} className={tab(view === "changes")} style={{ color: view === "changes" ? c.text : c.mute }}>
                    Changes
                    <span className="rounded px-1 text-[10.5px] tabular-nums" style={{ background: c.raised, color: c.soft }}>
                        {changes.length}
                    </span>
                    {view === "changes" ? underline : null}
                </button>
                <button type="button" onClick={() => setSideTab("checks")} className={tab(view === "checks")} style={{ color: view === "checks" ? c.text : c.mute }}>
                    Checks
                    <CircleDashed className="ide-pulse size-3" style={{ color: c.accent }} />
                    {view === "checks" ? underline : null}
                </button>
                <button type="button" onClick={openSearch} className={tab(view === "search")} style={{ color: view === "search" ? c.text : c.mute }}>
                    Search
                    <Kbd>{"⌘⇧"}F</Kbd>
                    {view === "search" ? underline : null}
                </button>
            </div>
            {view === "terminal" ? <TerminalView /> : null}
            {view === "changes" ? <ChangesView /> : null}
            {view === "checks" ? <ChecksView /> : null}
            {view === "search" ? <SearchView /> : null}
        </section>
    );
}

export default function SplitCenter() {
    return (
        <div className="flex h-[100dvh] min-w-[1240px] flex-col overflow-hidden font-geist antialiased" style={{ background: c.window, color: c.text, ["--sb-thumb" as string]: "rgba(255,255,255,0.12)" }}>
            <TitleBar />
            <div className="flex min-h-0 flex-1">
                <Rail />
                <div className="flex min-w-0 flex-1 flex-col">
                    <div className="flex min-h-0 flex-1">
                        <ChatPane />
                        <div className="flex w-[7px] shrink-0 cursor-col-resize items-center justify-center border-x" style={{ background: c.window, borderColor: c.line }} role="separator" aria-orientation="vertical" aria-label="Resize chat and editor">
                            <GripVertical className="size-3 scale-x-150" style={{ color: c.faint }} />
                        </div>
                        <EditorPane />
                    </div>
                    <BottomPanel />
                </div>
            </div>
        </div>
    );
}
