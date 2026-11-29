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
    LayoutGrid,
    MessageSquare,
    Mic,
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
import { useIde, type SideTab } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 1, "Bastion": Conductor's three columns, kept familiar, plus a real editor.
// Chats and open files share one tab strip in the middle, so code is one click from the conversation.

const c = {
    bg: "#131314",
    side: "#18181a",
    panel: "#161617",
    raised: "#1f1f22",
    hover: "#232327",
    line: "rgba(255,255,255,0.07)",
    text: "#ececec",
    soft: "#b4b4b8",
    mute: "#7d7d84",
    faint: "#55555b",
    add: "#6fcf8f",
    del: "#f07a6e",
    amber: "#f2b24b",
    orange: "#f08a4b",
    blue: "#6aa7ff",
};

const codeTheme: CodeTheme = {
    fg: "#d6d6da",
    comment: "#6b6b73",
    keyword: "#f09a72",
    string: "#a9d18e",
    number: "#e8bd6c",
    type: "#86c5e8",
    fn: "#ecd58e",
    prop: "#c9b1f0",
    punct: "#8c8c94",
    gutter: "#4a4a50",
    gutterActive: "#c8c8cc",
    activeLine: "rgba(255,255,255,0.035)",
    flash: "rgba(242,178,75,0.30)",
    link: "#6aa7ff",
    hoverBg: "#202024",
    hoverBorder: "rgba(255,255,255,0.12)",
    hoverFg: "#e6e6ea",
};

const stateColor: Record<AgentState, string> = {
    working: c.amber,
    "needs-you": c.orange,
    idle: c.faint,
    unread: c.blue,
    error: c.del,
};

function StateDot({ state, size = 7 }: { state: AgentState; size?: number }) {
    return (
        <span
            className={`inline-block shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`}
            style={{ width: size, height: size, background: stateColor[state] }}
            title={agentStateLabels[state]}
        />
    );
}

function FileIcon({ path, className = "size-3.5" }: { path: string; className?: string }) {
    if (path.endsWith(".json")) return <FileJson className={className} style={{ color: "#e8bd6c" }} />;
    if (path.endsWith(".md")) return <FileText className={className} style={{ color: "#86c5e8" }} />;
    return <FileCode2 className={className} style={{ color: "#6aa7ff" }} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="rounded border px-1 py-px font-inter text-[10.5px] font-medium" style={{ borderColor: c.line, color: c.mute, background: "rgba(255,255,255,0.03)" }}>
            {children}
        </kbd>
    );
}

// Left: workspaces -------------------------------------------------------------

function Sidebar() {
    const { workspace, selectWorkspace } = useIde();
    const org = organizations[0];
    return (
        <aside className="flex w-[268px] shrink-0 flex-col border-r" style={{ background: c.side, borderColor: c.line }}>
            <div className="flex h-11 items-center gap-2 px-4">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
            </div>
            <button type="button" className="mx-2.5 flex items-center gap-2.5 rounded-lg px-2 py-1.5 text-left hover:bg-white/[0.04]">
                <span className="flex size-6 items-center justify-center rounded-md text-[11px] font-semibold text-black" style={{ background: "#e9e4dc" }}>
                    {org.initial}
                </span>
                <span className="min-w-0 flex-1">
                    <span className="block text-[13px] font-medium" style={{ color: c.text }}>
                        {org.name}
                    </span>
                    <span className="block text-[11px]" style={{ color: c.mute }}>
                        {org.account} · {org.usage}% used
                    </span>
                </span>
                <ChevronDown className="size-3.5" style={{ color: c.mute }} />
            </button>
            <nav className="mt-2 space-y-px px-2.5 text-[13px]" style={{ color: c.soft }}>
                <button type="button" className="flex w-full items-center gap-2.5 rounded-md px-2 py-1.5 hover:bg-white/[0.04]">
                    <LayoutGrid className="size-4" style={{ color: c.mute }} /> Dashboard
                </button>
                <button type="button" className="flex w-full items-center gap-2.5 rounded-md px-2 py-1.5 hover:bg-white/[0.04]">
                    <Plus className="size-4" style={{ color: c.mute }} /> New workspace
                    <span className="ml-auto">
                        <Kbd>{"⌘"}N</Kbd>
                    </span>
                </button>
                <button type="button" className="flex w-full items-center gap-2.5 rounded-md px-2 py-1.5 hover:bg-white/[0.04]">
                    <Search className="size-4" style={{ color: c.mute }} /> Search
                    <span className="ml-auto">
                        <Kbd>{"⌘"}K</Kbd>
                    </span>
                </button>
            </nav>
            <div className="mt-3 min-h-0 flex-1 overflow-y-auto px-2.5 pb-3">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    return (
                        <section key={group.id} className="mt-3">
                            <div className="flex items-center justify-between px-2 pb-1 text-[11px] font-medium uppercase tracking-[0.06em]" style={{ color: c.faint }}>
                                <span>{group.label}</span>
                                <span className="tabular-nums">{rows.length}</span>
                            </div>
                            {rows.map((row) => {
                                const selected = row.id === workspace.id;
                                return (
                                    <button
                                        key={row.id}
                                        type="button"
                                        onClick={() => selectWorkspace(row.id)}
                                        className="group flex w-full items-center gap-2.5 rounded-md px-2 py-[7px] text-left transition-colors"
                                        style={{ background: selected ? c.hover : undefined }}
                                    >
                                        <StateDot state={row.agent} />
                                        <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: selected || row.agent === "unread" ? c.text : c.soft, fontWeight: row.agent === "unread" || row.agent === "needs-you" ? 600 : 400 }}>
                                            {row.title}
                                        </span>
                                        {row.host !== "home" ? (
                                            <span className="text-[10.5px]" style={{ color: hosts[row.host].color }}>
                                                {hosts[row.host].short}
                                            </span>
                                        ) : null}
                                        <span className="shrink-0 font-mono text-[10.5px] tabular-nums">
                                            <span style={{ color: c.add }}>+{compact(row.added)}</span> <span style={{ color: c.del }}>-{compact(row.removed)}</span>
                                        </span>
                                    </button>
                                );
                            })}
                        </section>
                    );
                })}
            </div>
            <div className="flex items-center gap-2 border-t px-4 py-2.5 text-[11.5px]" style={{ borderColor: c.line, color: c.mute }}>
                <span className="size-1.5 rounded-full" style={{ background: hosts.home.color }} />
                Home Mac online
                <Settings className="ml-auto size-4 cursor-pointer hover:text-white" />
            </div>
        </aside>
    );
}

// Middle: chats and code -------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    if (call.kind === "read")
        return (
            <div className="flex items-center gap-2">
                <span style={{ color: c.mute }}>Read</span>
                <button type="button" onClick={() => openFile(call.path)} className="font-mono text-[12px] hover:underline" style={{ color: c.soft }}>
                    {baseName(call.path)}
                </button>
                <span className="font-mono text-[11px]" style={{ color: c.faint }}>
                    {call.lines}
                </span>
            </div>
        );
    if (call.kind === "search")
        return (
            <div className="flex items-center gap-2">
                <span style={{ color: c.mute }}>Searched</span>
                <span className="font-mono text-[12px]" style={{ color: c.soft }}>
                    {call.query}
                </span>
                <span className="text-[11px]" style={{ color: c.faint }}>
                    {call.hits} hits
                </span>
            </div>
        );
    if (call.kind === "edit")
        return (
            <div className="flex items-center gap-2">
                <span style={{ color: c.mute }}>Edited</span>
                <button type="button" onClick={() => openFile(call.path)} className="font-mono text-[12px] hover:underline" style={{ color: c.soft }}>
                    {baseName(call.path)}
                </button>
                <span className="font-mono text-[11px]">
                    <span style={{ color: c.add }}>+{call.added}</span> <span style={{ color: c.del }}>-{call.removed}</span>
                </span>
            </div>
        );
    return (
        <div className="flex items-center gap-2">
            <TerminalSquare className="size-3.5" style={{ color: c.mute }} />
            <span className="font-mono text-[12px]" style={{ color: c.soft }}>
                {call.command}
            </span>
            <span className="ml-auto flex items-center gap-1 text-[11.5px]" style={{ color: call.ok ? c.add : c.del }}>
                <Check className="size-3" /> {call.result}
            </span>
            <span className="font-mono text-[11px]" style={{ color: c.faint }}>
                {call.seconds}s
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
                className="space-y-2 text-[14px] leading-[1.65]"
                codeClassName="rounded-[5px] border border-white/[0.06] bg-white/[0.06] px-1.5 py-px font-mono text-[12.5px] text-[#e6e6ea]"
                linkClassName="rounded-[5px] border border-[#6aa7ff]/25 bg-[#6aa7ff]/10 px-1.5 py-px font-mono text-[12.5px] text-[#9cc3ff] hover:bg-[#6aa7ff]/20"
                bulletClassName="text-[#55555b]"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-2 text-[12.5px]" style={{ color: c.mute }}>
                <CircleDashed className="size-3.5" />
                <span>Thought for {block.seconds}s</span>
                <span className="truncate italic" style={{ color: c.faint }}>
                    {block.text}
                </span>
            </div>
        );
    }
    if (block.type === "tools") {
        const open = openTools.has(id);
        return (
            <div className="rounded-lg border text-[12.5px]" style={{ borderColor: c.line, background: "rgba(255,255,255,0.015)" }}>
                <button type="button" onClick={() => toggleTools(id)} className="flex w-full items-center gap-2 px-3 py-2 text-left" style={{ color: c.soft }}>
                    <ChevronRight className={`size-3.5 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} />
                    {block.summary}
                    {!open && block.calls.length > 1 ? (
                        <span className="truncate font-mono text-[11px]" style={{ color: c.faint }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join(" · ")}
                        </span>
                    ) : null}
                    {block.calls.length === 1 && block.calls[0].kind === "bash" ? (
                        <span className="ml-auto flex items-center gap-1" style={{ color: c.add }}>
                            <Check className="size-3" /> {block.calls[0].result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="space-y-1.5 border-t px-3 py-2.5 pl-8" style={{ borderColor: c.line }}>
                        {block.calls.map((call, index) => (
                            <ToolLine key={index} call={call} />
                        ))}
                    </div>
                ) : null}
            </div>
        );
    }
    const host = hosts[block.host];
    return (
        <div className="overflow-hidden rounded-xl border" style={{ borderColor: approval === "pending" ? "rgba(240,138,75,0.35)" : c.line, background: approval === "pending" ? "rgba(240,138,75,0.06)" : "transparent" }}>
            <div className="flex items-center gap-2 px-4 pt-3 text-[12.5px]" style={{ color: c.soft }}>
                <SquareTerminal className="size-4" style={{ color: c.orange }} />
                {block.title} on
                <span className="flex items-center gap-1.5 font-medium" style={{ color: c.text }}>
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
            </div>
            <div className="mx-4 mt-2.5 rounded-md border px-3 py-2 font-mono text-[12.5px]" style={{ borderColor: c.line, background: "#0f0f10", color: c.text }}>
                <span style={{ color: c.faint }}>$ </span>
                {block.command}
            </div>
            {approval === "pending" ? (
                <div className="flex items-center gap-2 px-4 py-3">
                    <button type="button" onClick={() => answerApproval("allowed")} className="rounded-md px-3 py-1.5 text-[12.5px] font-semibold text-black" style={{ background: c.text }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="rounded-md px-3 py-1.5 text-[12.5px] font-medium hover:bg-white/10" style={{ background: c.raised, color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="rounded-md px-3 py-1.5 text-[12.5px] font-medium hover:bg-white/10" style={{ color: c.soft }}>
                        Deny
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11.5px]" style={{ color: c.mute }}>
                        <Kbd>{"↵"}</Kbd> allow <Kbd>esc</Kbd> deny
                    </span>
                </div>
            ) : (
                <div className="flex items-center gap-2 px-4 py-3 text-[12.5px]" style={{ color: approval === "denied" ? c.del : c.add }}>
                    {approval === "denied" ? <XCircle className="size-3.5" /> : <Check className="size-3.5" />}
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
            <div className="mx-auto max-w-[760px] space-y-7 px-8 pb-10 pt-8">
                {chat.messages.length === 0 ? (
                    <div className="pt-24 text-center text-[13.5px]" style={{ color: c.mute }}>
                        New chat in {terminalCwd}. Ask for a change.
                    </div>
                ) : null}
                {chat.messages.map((message) =>
                    message.role === "user" ? (
                        <div key={message.id} className="flex justify-end">
                            <div className="max-w-[86%] rounded-2xl rounded-br-md px-4 py-3 text-[14px] leading-[1.6]" style={{ background: c.raised, color: c.text }}>
                                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} /> : null))}
                            </div>
                        </div>
                    ) : (
                        <div key={message.id} className="space-y-3.5" style={{ color: c.text }}>
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                            <div className="flex items-center gap-3 text-[11.5px]" style={{ color: c.faint }}>
                                {message.seconds ? <span>{message.seconds}s</span> : null}
                                <span>{message.time}</span>
                            </div>
                        </div>
                    ),
                )}
                {chat.state === "working" ? (
                    <div className="flex items-center gap-2 text-[13px]" style={{ color: c.mute }}>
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
        <div className="px-8 pb-5">
            <div className="mx-auto max-w-[760px] rounded-2xl border shadow-[0_8px_30px_-12px_rgba(0,0,0,0.6)]" style={{ borderColor: "rgba(255,255,255,0.1)", background: c.raised }}>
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
                    className="block w-full resize-none bg-transparent px-4 pt-3.5 text-[14px] leading-[1.55] outline-none placeholder:text-[#6d6d74]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex items-center gap-1 px-2.5 pb-2.5 pt-1 text-[12.5px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex items-center gap-1.5 rounded-md px-2 py-1 hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        <span className="font-medium" style={{ color: c.text }}>
                            {model.name}
                        </span>
                        <ChevronDown className="size-3" />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex items-center gap-1.5 rounded-md px-2 py-1 hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        {effort}
                        <ChevronDown className="size-3" />
                    </button>
                    <button type="button" className="rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Attach">
                        <Paperclip className="size-3.5" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11.5px]" style={{ color: c.mute }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                    </span>
                    <button type="button" className="ml-2 rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Dictate">
                        <Mic className="size-4" />
                    </button>
                    <button type="button" onClick={send} className="flex size-7 items-center justify-center rounded-lg text-black" style={{ background: draft.trim() ? c.text : "#5a5a60" }} aria-label="Send">
                        <ArrowUp className="size-4" />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+6px)] left-1 w-[300px] rounded-xl border p-1.5 shadow-2xl" style={{ background: "#1c1c1f", borderColor: "rgba(255,255,255,0.1)" }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent) => (
                                <div key={agent}>
                                    <div className="px-2.5 pb-1 pt-2 text-[10.5px] font-medium uppercase tracking-[0.06em]" style={{ color: c.faint }}>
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
                                                className="flex w-full items-center gap-2 rounded-lg px-2.5 py-1.5 text-left hover:bg-white/[0.06]"
                                            >
                                                <span className="flex-1">
                                                    <span className="block text-[13px]" style={{ color: c.text }}>
                                                        {item.name}
                                                    </span>
                                                    <span className="block text-[11px]" style={{ color: c.mute }}>
                                                        {item.note}
                                                    </span>
                                                </span>
                                                {item.id === model.id ? <Check className="size-3.5" style={{ color: c.text }} /> : null}
                                            </button>
                                        ))}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+6px)] left-24 w-[180px] rounded-xl border p-1.5 shadow-2xl" style={{ background: "#1c1c1f", borderColor: "rgba(255,255,255,0.1)" }}>
                            {efforts.map((item) => (
                                <button
                                    key={item}
                                    type="button"
                                    onClick={() => {
                                        setEffort(item);
                                        setMenu(null);
                                    }}
                                    className="flex w-full items-center justify-between rounded-lg px-2.5 py-1.5 text-left text-[13px] hover:bg-white/[0.06]"
                                    style={{ color: c.text }}
                                >
                                    {item}
                                    {item === effort ? <Check className="size-3.5" /> : null}
                                </button>
                            ))}
                        </div>
                    ) : null}
                </div>
            </div>
        </div>
    );
}

function CodePane() {
    const { activeFile, canGoBack, goBack } = useIde();
    if (!activeFile) return null;
    const segments = activeFile.split("/");
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex h-9 shrink-0 items-center gap-1.5 border-b px-3 text-[12px]" style={{ borderColor: c.line, color: c.mute }}>
                <button type="button" disabled={!canGoBack} onClick={goBack} className="rounded p-1 hover:bg-white/[0.06] disabled:opacity-30" aria-label="Go back" title="Go back (ctrl -)">
                    <ArrowLeft className="size-3.5" />
                </button>
                {segments.map((segment, index) => (
                    <span key={index} className="flex items-center gap-1.5">
                        {index > 0 ? <ChevronRight className="size-3" style={{ color: c.faint }} /> : null}
                        <span style={{ color: index === segments.length - 1 ? c.text : c.mute }}>{segment}</span>
                    </span>
                ))}
                <span className="ml-auto flex items-center gap-1.5" style={{ color: c.faint }}>
                    <Kbd>{"⌘"}</Kbd> click a name to open it
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto" style={{ background: c.bg }}>
                <CodeView path={activeFile} theme={codeTheme} className="font-jetbrains text-[13px] leading-[21px]" />
            </div>
            <div className="flex h-6 shrink-0 items-center gap-4 border-t px-3 text-[11px]" style={{ borderColor: c.line, color: c.mute }}>
                <span>{languageOf(activeFile)}</span>
                <span>Spaces: 4</span>
                <span>UTF-8</span>
                <span className="ml-auto flex items-center gap-1.5">
                    <span className="size-1.5 rounded-full" style={{ background: hosts.home.color }} /> Saved on Home Mac
                </span>
            </div>
        </div>
    );
}

function Center() {
    const { workspace, chats, chat, selectChat, newChat, openFiles, activeFile, openFile, closeFile, center, setCenter } = useIde();
    const host = hosts[workspace.host];
    return (
        <main className="flex min-w-0 flex-1 flex-col" style={{ background: c.bg }}>
            <header className="flex h-11 shrink-0 items-center gap-3 border-b px-4" style={{ borderColor: c.line }}>
                <span className="text-[14px] font-semibold" style={{ color: c.text }}>
                    {workspace.title}
                </span>
                <span className="flex items-center gap-1.5 font-mono text-[11.5px]" style={{ color: c.mute }}>
                    <GitBranch className="size-3.5" /> {workspace.branch}
                </span>
                <span className="flex items-center gap-1.5 rounded-full border px-2 py-0.5 text-[11.5px] font-medium" style={{ borderColor: c.line, color: c.soft }}>
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
                <span className="ml-auto flex items-center gap-2">
                    <button type="button" className="flex items-center gap-1.5 rounded-md border px-2.5 py-1 text-[12px] font-medium hover:bg-white/[0.05]" style={{ borderColor: c.line, color: c.text }}>
                        <GitPullRequest className="size-3.5" /> Create PR
                    </button>
                </span>
            </header>
            <div className="flex h-10 shrink-0 items-end gap-0.5 overflow-x-auto overflow-y-hidden whitespace-nowrap border-b px-2 [scrollbar-width:none]" style={{ borderColor: c.line }}>
                {chats.map((item) => {
                    const active = center === "chat" && item.id === chat.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => selectChat(item.id)}
                            className="relative flex h-9 shrink-0 items-center gap-2 rounded-t-md px-3 text-[12.5px]"
                            style={{ color: active ? c.text : c.mute, background: active ? "rgba(255,255,255,0.04)" : undefined }}
                        >
                            <MessageSquare className="size-3.5" />
                            <span className="max-w-[140px] truncate">{item.title}</span>
                            {item.state !== "idle" ? <StateDot state={item.state} size={6} /> : null}
                            {active ? <span className="absolute inset-x-2 -bottom-px h-[2px] rounded-full" style={{ background: c.text }} /> : null}
                        </button>
                    );
                })}
                <button type="button" onClick={newChat} className="mb-1 ml-0.5 shrink-0 rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New chat">
                    <Plus className="size-3.5" />
                </button>
                <span className="mx-2 mb-2.5 h-4 w-px shrink-0" style={{ background: c.line }} />
                {openFiles.map((path) => {
                    const active = center === "code" && path === activeFile;
                    return (
                        <div
                            key={path}
                            className="group relative flex h-9 shrink-0 items-center gap-1.5 rounded-t-md pl-3 pr-1.5 text-[12.5px]"
                            style={{ color: active ? c.text : c.mute, background: active ? "rgba(255,255,255,0.04)" : undefined }}
                        >
                            <button type="button" onClick={() => (active ? setCenter("code") : openFile(path))} className="flex items-center gap-1.5">
                                <FileIcon path={path} />
                                <span className="font-mono text-[12px]">{baseName(path)}</span>
                            </button>
                            <button type="button" onClick={() => closeFile(path)} className="rounded p-0.5 opacity-0 hover:bg-white/10 group-hover:opacity-100" aria-label={`Close ${baseName(path)}`}>
                                <X className="size-3" />
                            </button>
                            {active ? <span className="absolute inset-x-2 -bottom-px h-[2px] rounded-full" style={{ background: c.blue }} /> : null}
                        </div>
                    );
                })}
            </div>
            {center === "code" && activeFile ? (
                <CodePane />
            ) : (
                <>
                    <ChatView />
                    <Composer />
                </>
            )}
        </main>
    );
}

// Right: files, changes, checks, search, terminal -------------------------------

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
                            className="flex w-full items-center gap-1.5 rounded py-[3px] pr-2 text-left text-[12.5px] hover:bg-white/[0.04]"
                            style={{ paddingLeft: 8 + depth * 14, background: active ? "rgba(106,167,255,0.10)" : undefined, color: node.mark ? c.amber : c.soft }}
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
                                <span className="ml-auto font-mono text-[10.5px]" style={{ color: c.amber }}>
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
            <div className="p-2.5">
                <div className="flex items-center gap-2 rounded-md border px-2.5 py-1.5" style={{ borderColor: "rgba(106,167,255,0.45)", background: "#121213" }}>
                    <Search className="size-3.5" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-mono text-[12.5px] outline-none"
                        style={{ color: c.text }}
                    />
                    <span className="font-mono text-[11px]" style={{ color: c.faint }}>
                        Aa .*
                    </span>
                </div>
                <div className="mt-2 px-0.5 text-[11.5px]" style={{ color: c.mute }}>
                    {resultCount} results in {results.length} files
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-3">
                {results.map((file) => (
                    <div key={file.path} className="mb-1.5">
                        <div className="flex items-center gap-1.5 px-1.5 py-1 text-[12.5px]" style={{ color: c.text }}>
                            <FileIcon path={file.path} />
                            <span>{baseName(file.path)}</span>
                            <span className="truncate text-[11px]" style={{ color: c.faint }}>
                                {dirName(file.path)}
                            </span>
                            <span className="ml-auto rounded-full px-1.5 text-[10.5px] tabular-nums" style={{ background: c.raised, color: c.soft }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button
                                key={match.line}
                                type="button"
                                onClick={() => openFile(file.path, match.line)}
                                className="flex w-full items-baseline gap-2 rounded px-1.5 py-[3px] pl-6 text-left hover:bg-white/[0.04]"
                            >
                                <span className="w-6 shrink-0 text-right font-mono text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-mono text-[12px]" style={{ color: c.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-sm bg-[#f2b24b]/25 text-[#ffd892]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

function ChangesPanel() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="space-y-px p-1.5">
                {changes.map((item) => (
                    <button
                        key={item.path}
                        type="button"
                        onClick={() => setSelectedChange(item.path)}
                        className="flex w-full items-center gap-2 rounded-md px-2 py-1.5 text-left text-[12.5px] hover:bg-white/[0.04]"
                        style={{ background: item.path === change.path ? c.hover : undefined }}
                    >
                        <FileIcon path={item.path} />
                        <span style={{ color: c.text }}>{baseName(item.path)}</span>
                        <span className="truncate text-[11px]" style={{ color: c.faint }}>
                            {dirName(item.path)}
                        </span>
                        <span className="ml-auto shrink-0 font-mono text-[11px]">
                            <span style={{ color: c.add }}>+{item.added}</span> <span style={{ color: c.del }}>-{item.removed}</span>
                        </span>
                    </button>
                ))}
            </div>
            <div className="mx-2.5 mb-2.5 min-h-0 flex-1 overflow-auto rounded-lg border font-jetbrains text-[11.5px] leading-[19px]" style={{ borderColor: c.line, background: "#111112" }}>
                {change.diff.map((line, index) =>
                    line.kind === "hunk" ? (
                        <div key={index} className="whitespace-pre px-3 py-1" style={{ color: c.blue, background: "rgba(106,167,255,0.06)" }}>
                            {line.text}
                        </div>
                    ) : (
                        <button
                            key={index}
                            type="button"
                            onClick={() => line.newLine && openFile(change.path, line.newLine)}
                            className="flex w-full whitespace-pre text-left"
                            style={{
                                background: line.kind === "add" ? "rgba(111,207,143,0.09)" : line.kind === "del" ? "rgba(240,122,110,0.09)" : undefined,
                                color: line.kind === "add" ? "#bfe8cb" : line.kind === "del" ? "#f6c0b9" : c.soft,
                            }}
                        >
                            <span className="w-8 shrink-0 select-none pr-2 text-right" style={{ color: c.faint }}>
                                {line.newLine ?? line.oldLine}
                            </span>
                            <span className="w-4 shrink-0 select-none" style={{ color: line.kind === "add" ? c.add : line.kind === "del" ? c.del : c.faint }}>
                                {line.kind === "add" ? "+" : line.kind === "del" ? "-" : " "}
                            </span>
                            <span className="pr-3">{line.text}</span>
                        </button>
                    ),
                )}
            </div>
        </div>
    );
}

function ChecksPanel() {
    return (
        <div className="space-y-px p-1.5">
            {checks.map((check) => (
                <div key={check.name} className="flex items-center gap-2.5 rounded-md px-2 py-2 text-[12.5px]">
                    {check.state === "passed" ? (
                        <Check className="size-3.5" style={{ color: c.add }} />
                    ) : check.state === "running" ? (
                        <CircleDashed className="ide-pulse size-3.5" style={{ color: c.amber }} />
                    ) : check.state === "failed" ? (
                        <XCircle className="size-3.5" style={{ color: c.del }} />
                    ) : (
                        <CircleSlash className="size-3.5" style={{ color: c.faint }} />
                    )}
                    <span style={{ color: check.state === "skipped" ? c.mute : c.text }}>{check.name}</span>
                    <span className="ml-auto font-mono text-[11px]" style={{ color: c.faint }}>
                        {check.state === "skipped" ? "skipped" : check.duration}
                    </span>
                </div>
            ))}
        </div>
    );
}

function TerminalPanel() {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    return (
        <div className="flex h-[42%] min-h-[240px] flex-col border-t" style={{ borderColor: c.line }}>
            <div className="flex h-9 shrink-0 items-center gap-0.5 px-2">
                {terminals.map((item) => {
                    const active = item.id === terminal.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => setTerminalId(item.id)}
                            className="flex items-center gap-1.5 rounded-md px-2.5 py-1 text-[12px]"
                            style={{ background: active ? c.hover : undefined, color: active ? c.text : c.mute }}
                        >
                            <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                            {item.title}
                            <span className="text-[11px]" style={{ color: hosts[item.host].color }}>
                                {hosts[item.host].name}
                            </span>
                        </button>
                    );
                })}
                <button type="button" className="rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-3.5" />
                </button>
                <button type="button" className="ml-auto rounded-md border px-2 py-0.5 text-[11.5px] hover:bg-white/[0.05]" style={{ borderColor: c.line, color: c.soft }}>
                    Run
                </button>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-3 font-jetbrains text-[11.5px] leading-[18px]" style={{ background: "#0f0f10" }}>
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className="mt-1.5 whitespace-pre-wrap">
                            <span style={{ color: hosts[terminal.host].color }}>{terminalCwd}</span>
                            <span style={{ color: c.blue }}> git:(</span>
                            <span style={{ color: c.del }}>{workspace.branch}</span>
                            <span style={{ color: c.blue }}>)</span> <span style={{ color: c.text }}>{line.text}</span>
                        </div>
                    ) : (
                        <div
                            key={index}
                            className="min-h-[18px] whitespace-pre-wrap"
                            style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.faint : line.kind === "head" ? c.text : c.soft }}
                        >
                            {line.text}
                        </div>
                    ),
                )}
                <div className="mt-1.5">
                    <span style={{ color: hosts[terminal.host].color }}>{terminalCwd}</span> <span className="ide-caret inline-block h-[13px] w-[7px] translate-y-[2px]" style={{ background: c.soft }} />
                </div>
            </div>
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
        <aside className="flex w-[420px] shrink-0 flex-col border-l" style={{ background: c.panel, borderColor: c.line }}>
            <div className="flex h-11 shrink-0 items-center gap-0.5 border-b px-2" style={{ borderColor: c.line }}>
                {tabs.map((tab) => {
                    const active = sideTab === tab.id;
                    return (
                        <button
                            key={tab.id}
                            type="button"
                            onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))}
                            className="flex items-center gap-1.5 rounded-md px-2.5 py-1 text-[12.5px]"
                            style={{ background: active ? c.hover : undefined, color: active ? c.text : c.mute }}
                        >
                            {tab.label}
                            {tab.count ? <span className="tabular-nums" style={{ color: c.faint }}>{tab.count}</span> : null}
                        </button>
                    );
                })}
                <span className="ml-auto pr-1">
                    <Kbd>{"⌘⇧"}F</Kbd>
                </span>
            </div>
            <div className="flex min-h-0 flex-1 flex-col">
                {sideTab === "files" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto p-1.5">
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

export default function Bastion() {
    return (
        <div className="flex h-[100dvh] min-w-[1180px] overflow-hidden font-inter antialiased" style={{ background: c.bg, color: c.text, ["--sb-thumb" as string]: "rgba(255,255,255,0.12)" }}>
            <Sidebar />
            <Center />
            <RightPanel />
        </div>
    );
}
