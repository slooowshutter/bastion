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
    FolderTree,
    GitBranch,
    GitCompare,
    ListChecks,
    Maximize2,
    Mic,
    Minimize2,
    Paperclip,
    Pin,
    Plus,
    Search,
    SquareTerminal,
    X,
    XCircle,
    type LucideIcon,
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
} from "../shared/data";
import { useIde } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 15, "Focus": one conversation on pure black and nothing else. Workspaces are a rail of dots,
// tools are a rail of icons, and a file opens as a peek window that floats over the chat.

const c = {
    bg: "#000000",
    surface: "#0b0b0c",
    raised: "#131314",
    hover: "#19191b",
    line: "rgba(255,255,255,0.08)",
    lineStrong: "rgba(255,255,255,0.14)",
    text: "#f4f4f5",
    body: "#d0d0d4",
    soft: "#a0a0a6",
    mute: "#6c6c73",
    faint: "#3f3f45",
    add: "#74d39a",
    del: "#f0766b",
    amber: "#f0b545",
    orange: "#f5894d",
    blue: "#6ea8ff",
};

const codeTheme: CodeTheme = {
    fg: "#d0d0d4",
    comment: "#5c5c63",
    keyword: "#9db4ff",
    string: "#9ed6b1",
    number: "#f0c078",
    type: "#f4f4f5",
    fn: "#f4f4f5",
    prop: "#b9b9c0",
    punct: "#74747b",
    gutter: "#3f3f45",
    gutterActive: "#f4f4f5",
    activeLine: "rgba(255,255,255,0.045)",
    flash: "rgba(110,168,255,0.28)",
    link: "#6ea8ff",
    hoverBg: "#19191b",
    hoverBorder: "rgba(255,255,255,0.14)",
    hoverFg: "#f4f4f5",
};

const stateColor: Record<AgentState, string> = {
    working: c.amber,
    "needs-you": c.orange,
    idle: c.faint,
    unread: c.blue,
    error: c.del,
};

type Drawer = "files" | "changes" | "checks" | "terminal";

function StateDot({ state, size = 8 }: { state: AgentState; size?: number }) {
    return (
        <span
            className={`inline-block shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`}
            style={{ width: size, height: size, background: stateColor[state] }}
            title={agentStateLabels[state]}
        />
    );
}

function FileIcon({ path, className = "size-3.5" }: { path: string; className?: string }) {
    if (path.endsWith(".json")) return <FileJson className={`shrink-0 ${className}`} style={{ color: c.soft }} />;
    if (path.endsWith(".md")) return <FileText className={`shrink-0 ${className}`} style={{ color: c.soft }} />;
    return <FileCode2 className={`shrink-0 ${className}`} style={{ color: c.soft }} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="rounded-[5px] border px-1.5 py-px font-inter text-[10.5px] font-medium" style={{ borderColor: c.line, color: c.soft, background: "rgba(255,255,255,0.04)" }}>
            {children}
        </kbd>
    );
}

function Diff({ added, removed }: { added: number | string; removed: number | string }) {
    return (
        <span className="shrink-0 whitespace-nowrap font-jetbrains text-[11px] tabular-nums">
            <span style={{ color: c.add }}>+{added}</span> <span style={{ color: c.del }}>-{removed}</span>
        </span>
    );
}

// Left rail: workspaces as dots ---------------------------------------------------------

function WorkspaceRail() {
    const { workspace, selectWorkspace } = useIde();
    const [hover, setHover] = useState(false);
    const [pinned, setPinned] = useState(false);
    const open = hover || pinned;
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    return (
        <div className="relative z-30 w-11 shrink-0" onMouseEnter={() => setHover(true)} onMouseLeave={() => setHover(false)}>
            <div className="flex h-full w-11 flex-col items-center pb-3 pt-2">
                {statusGroups.map((group, groupIndex) => (
                    <div key={group.id} className={`flex w-full flex-col items-center ${groupIndex > 0 ? "mt-2 border-t pt-2" : ""}`} style={{ borderColor: c.line }}>
                        {workspaces
                            .filter((item) => item.status === group.id)
                            .map((row) => (
                                <button
                                    key={row.id}
                                    type="button"
                                    onClick={() => selectWorkspace(row.id)}
                                    className="relative flex h-7 w-full items-center justify-center hover:bg-white/[0.06]"
                                    aria-label={`${row.title}, ${agentStateLabels[row.agent]}`}
                                >
                                    {row.id === workspace.id ? <span className="absolute left-0 h-4 w-[2px] rounded-r-full" style={{ background: c.text }} /> : null}
                                    <StateDot state={row.agent} />
                                </button>
                            ))}
                    </div>
                ))}
                <button
                    type="button"
                    onClick={() => setPinned(!pinned)}
                    className="mt-auto flex size-7 items-center justify-center rounded-lg text-[11px] font-semibold hover:brightness-125"
                    style={{ background: c.raised, color: c.text }}
                    aria-label="Show all workspaces"
                    title="Show all workspaces"
                >
                    {org.initial}
                </button>
            </div>
            <div
                className="absolute bottom-2 left-1 top-0 flex w-[312px] flex-col overflow-hidden rounded-xl border transition-[opacity,translate] duration-150"
                style={{
                    background: c.surface,
                    borderColor: c.lineStrong,
                    boxShadow: "0 24px 60px rgba(0,0,0,0.8)",
                    opacity: open ? 1 : 0,
                    translate: open ? "0 0" : "-12px 0",
                    pointerEvents: open ? "auto" : "none",
                }}
                aria-hidden={!open}
            >
                <div className="flex shrink-0 items-center gap-2.5 px-4 pb-1 pt-3.5">
                    <span className="flex size-6 items-center justify-center rounded-md text-[11px] font-semibold" style={{ background: c.text, color: c.bg }}>
                        {org.initial}
                    </span>
                    <span className="min-w-0 flex-1">
                        <span className="block text-[13px] font-medium" style={{ color: c.text }}>
                            {org.name}
                        </span>
                        <span className="block text-[11px] tabular-nums" style={{ color: c.mute }}>
                            {org.account}, {org.usage}% used
                        </span>
                    </span>
                    <button
                        type="button"
                        onClick={() => setPinned(!pinned)}
                        className="rounded-md p-1.5 hover:bg-white/[0.07]"
                        style={{ color: pinned ? c.text : c.mute }}
                        aria-label={pinned ? "Unpin the workspace list" : "Keep the workspace list open"}
                        title={pinned ? "Unpin" : "Keep open"}
                        tabIndex={open ? 0 : -1}
                    >
                        <Pin className="size-3.5" fill={pinned ? "currentColor" : "none"} />
                    </button>
                </div>
                <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                    {statusGroups.map((group) => {
                        const rows = workspaces.filter((item) => item.status === group.id);
                        return (
                            <section key={group.id} className="mt-3">
                                <div className="flex items-center justify-between px-2 pb-1 text-[11px] font-medium" style={{ color: c.mute }}>
                                    <span>{group.label}</span>
                                    <span className="tabular-nums" style={{ color: c.faint }}>
                                        {rows.length}
                                    </span>
                                </div>
                                {rows.map((row) => {
                                    const selected = row.id === workspace.id;
                                    const loud = row.agent === "needs-you" || row.agent === "unread" || row.agent === "error";
                                    return (
                                        <button
                                            key={row.id}
                                            type="button"
                                            onClick={() => selectWorkspace(row.id)}
                                            tabIndex={open ? 0 : -1}
                                            className="flex w-full items-center gap-2.5 rounded-lg px-2 py-[7px] text-left hover:bg-white/[0.06]"
                                            style={{ background: selected ? c.hover : undefined }}
                                        >
                                            <StateDot state={row.agent} size={7} />
                                            <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: selected || loud ? c.text : c.soft, fontWeight: loud ? 600 : 400 }}>
                                                {row.title}
                                            </span>
                                            {row.host !== "home" ? (
                                                <span className="flex shrink-0 items-center gap-1 text-[10.5px]" style={{ color: hosts[row.host].color }}>
                                                    <span className="size-1.5 rounded-full" style={{ background: hosts[row.host].color }} />
                                                    {hosts[row.host].short}
                                                </span>
                                            ) : null}
                                            <Diff added={compact(row.added)} removed={compact(row.removed)} />
                                        </button>
                                    );
                                })}
                            </section>
                        );
                    })}
                </div>
                <button type="button" tabIndex={open ? 0 : -1} className="flex shrink-0 items-center gap-2 border-t px-4 py-2.5 text-left text-[12.5px] hover:bg-white/[0.04]" style={{ borderColor: c.line, color: c.soft }}>
                    <Plus className="size-3.5" /> New workspace
                    <span className="ml-auto">
                        <Kbd>{"⌘"}N</Kbd>
                    </span>
                </button>
            </div>
        </div>
    );
}

// Center: the chat -----------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex items-center gap-2.5 text-[13.5px] leading-[26px]">
            <span className="w-[62px] shrink-0" style={{ color: c.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate font-jetbrains text-[12.5px] hover:underline" style={{ color: c.body }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="truncate font-jetbrains text-[12.5px]" style={{ color: c.body }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 font-jetbrains text-[11.5px] tabular-nums" style={{ color: c.mute }}>
                {call.kind === "read" ? call.lines : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Diff added={call.added} removed={call.removed} /> : null}
                {call.kind === "bash" ? (
                    <span style={{ color: call.ok ? c.add : c.del }}>
                        {call.result} <span style={{ color: c.mute }}>{call.seconds}s</span>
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
                className="space-y-3 text-[16px] leading-[1.7]"
                codeClassName="rounded-md bg-white/[0.09] px-1.5 py-0.5 font-jetbrains text-[13.5px] text-[#f4f4f5]"
                linkClassName="font-jetbrains text-[13.5px] text-[#f4f4f5] underline decoration-white/35 underline-offset-4 hover:decoration-white"
                boldClassName="font-semibold text-[#f4f4f5]"
                bulletClassName="text-[#3f3f45]"
                listClassName="space-y-2"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-2.5 text-[13.5px]" style={{ color: c.mute }}>
                <CircleDashed className="size-4 shrink-0" />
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
            <div>
                <button type="button" onClick={() => toggleTools(id)} className="group -mx-2 flex w-[calc(100%+16px)] items-center gap-2.5 rounded-lg px-2 py-1 text-left text-[13.5px] hover:bg-white/[0.05]" style={{ color: c.mute }}>
                    <ChevronRight className={`size-4 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} />
                    <span className="shrink-0 group-hover:text-[#f4f4f5]">{block.summary}</span>
                    {only && only.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1.5" style={{ color: only.ok ? c.add : c.del }}>
                            <Check className="size-3.5" /> {only.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="ml-[7px] mt-1 border-l pl-5" style={{ borderColor: c.line }}>
                        {block.calls.map((call, index) => (
                            <ToolLine key={index} call={call} />
                        ))}
                    </div>
                ) : null}
            </div>
        );
    }
    const pending = approval === "pending";
    const host = hosts[block.host];
    return (
        <div className="rounded-2xl border p-5" style={{ borderColor: pending ? "rgba(245,137,77,0.5)" : c.line, background: c.surface }}>
            <div className="flex items-center gap-2.5 text-[14px]" style={{ color: c.soft }}>
                <SquareTerminal className="size-[18px]" style={{ color: pending ? c.orange : c.mute }} />
                {block.title} on
                <span className="flex items-center gap-1.5 font-medium" style={{ color: c.text }}>
                    <span className="size-2 rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
            </div>
            <div className="mt-3 rounded-lg px-3.5 py-2.5 font-jetbrains text-[13.5px]" style={{ background: c.bg, color: c.text, boxShadow: `inset 0 0 0 1px ${c.line}` }}>
                <span style={{ color: c.mute }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="mt-4 flex items-center gap-2">
                    <button type="button" onClick={() => answerApproval("allowed")} className="rounded-full px-5 py-2 text-[14px] font-semibold hover:brightness-90" style={{ background: c.text, color: c.bg }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="rounded-full px-4 py-2 text-[14px] font-medium hover:bg-white/[0.12]" style={{ background: c.raised, color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="rounded-full px-4 py-2 text-[14px] font-medium hover:bg-white/[0.07]" style={{ color: c.soft }}>
                        Deny
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[12px]" style={{ color: c.mute }}>
                        <Kbd>{"↵"}</Kbd> allow <Kbd>esc</Kbd> deny
                    </span>
                </div>
            ) : (
                <div className="mt-4 flex items-center gap-2 text-[14px]" style={{ color: approval === "denied" ? c.del : c.add }}>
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
            <div className="mx-auto max-w-[680px] space-y-9 px-4 pb-12 pt-10">
                {chat.messages.length === 0 ? (
                    <div className="pt-32 text-center text-[16px]" style={{ color: c.mute }}>
                        New chat in {terminalCwd}. Ask for a change.
                    </div>
                ) : null}
                {chat.messages.map((message) =>
                    message.role === "user" ? (
                        <div key={message.id}>
                            <div className="mb-1.5 flex items-center gap-2 text-[12px] tabular-nums" style={{ color: c.mute }}>
                                You <span style={{ color: c.faint }}>{message.time}</span>
                            </div>
                            {message.blocks.map((block, index) =>
                                block.type === "text" ? (
                                    <RichText key={index} text={block.text} className="text-[19px] font-medium leading-[1.5] tracking-[-0.011em] text-[#f4f4f5]" codeClassName="rounded-md bg-white/[0.09] px-1.5 py-0.5 font-jetbrains text-[15px]" />
                                ) : null,
                            )}
                        </div>
                    ) : (
                        <div key={message.id} className="space-y-4" style={{ color: c.body }}>
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                            <div className="flex items-center gap-2.5 text-[12px] tabular-nums" style={{ color: c.faint }}>
                                <span>{chat.model}</span>
                                <span>{message.time}</span>
                                {message.seconds ? <span>{message.seconds}s</span> : null}
                            </div>
                        </div>
                    ),
                )}
                {chat.state === "working" ? (
                    <div className="flex items-center gap-2.5 text-[14px]" style={{ color: c.mute }}>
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
        <div className="shrink-0 px-4 pb-6">
            <div className="mx-auto max-w-[712px] rounded-[20px] border focus-within:border-white/25" style={{ borderColor: c.lineStrong, background: c.surface }}>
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
                    className="block w-full resize-none bg-transparent px-5 pt-4 text-[16px] leading-[1.5] outline-none placeholder:text-[#55555b]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex items-center gap-1 px-3 pb-3 pt-1 text-[13px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex items-center gap-1.5 rounded-full px-2.5 py-1 font-medium hover:bg-white/[0.07]" style={{ color: c.text }}>
                        {model.name}
                        <ChevronDown className="size-3.5" style={{ color: c.mute }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex items-center gap-1.5 rounded-full px-2.5 py-1 hover:bg-white/[0.07]" style={{ color: c.soft }}>
                        {effort}
                        <ChevronDown className="size-3.5" style={{ color: c.mute }} />
                    </button>
                    <button type="button" className="rounded-full p-1.5 hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label="Attach a file">
                        <Paperclip className="size-4" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[12px]" style={{ color: c.mute }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                    </span>
                    <button type="button" className="ml-2 rounded-full p-1.5 hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label="Dictate">
                        <Mic className="size-[18px]" />
                    </button>
                    <button type="button" onClick={send} className="flex size-8 items-center justify-center rounded-full" style={{ background: draft.trim() ? c.text : c.raised, color: draft.trim() ? c.bg : c.mute }} aria-label="Send">
                        <ArrowUp className="size-4" />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+8px)] left-2 z-20 w-[312px] rounded-2xl border p-1.5" style={{ background: c.raised, borderColor: c.lineStrong, boxShadow: "0 24px 60px rgba(0,0,0,0.85)" }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent) => (
                                <div key={agent}>
                                    <div className="px-3 pb-1 pt-2.5 text-[11px] font-medium" style={{ color: c.mute }}>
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
                                                className="flex w-full items-center gap-2 rounded-xl px-3 py-2 text-left hover:bg-white/[0.07]"
                                            >
                                                <span className="flex-1">
                                                    <span className="block text-[14px]" style={{ color: c.text }}>
                                                        {item.name}
                                                    </span>
                                                    <span className="block text-[12px]" style={{ color: c.mute }}>
                                                        {item.note}
                                                    </span>
                                                </span>
                                                {item.id === model.id ? <Check className="size-4" style={{ color: c.text }} /> : null}
                                            </button>
                                        ))}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+8px)] left-[104px] z-20 w-[188px] rounded-2xl border p-1.5" style={{ background: c.raised, borderColor: c.lineStrong, boxShadow: "0 24px 60px rgba(0,0,0,0.85)" }}>
                            {efforts.map((item) => (
                                <button
                                    key={item}
                                    type="button"
                                    onClick={() => {
                                        setEffort(item);
                                        setMenu(null);
                                    }}
                                    className="flex w-full items-center justify-between rounded-xl px-3 py-2 text-left text-[14px] hover:bg-white/[0.07]"
                                    style={{ color: c.text }}
                                >
                                    {item}
                                    {item === effort ? <Check className="size-4" /> : null}
                                </button>
                            ))}
                        </div>
                    ) : null}
                </div>
            </div>
        </div>
    );
}

// The peek window --------------------------------------------------------------------------

function Peek({ full, setFull }: { full: boolean; setFull: (full: boolean) => void }) {
    const { activeFile, openFiles, openFile, closeFile, canGoBack, goBack, setCenter } = useIde();
    if (!activeFile) return null;
    return (
        <div className="absolute inset-0 z-20 flex items-center justify-center">
            {full ? null : <button type="button" onClick={() => setCenter("chat")} className="absolute inset-0 cursor-default" style={{ background: "rgba(0,0,0,0.62)" }} aria-label="Close the peek and go back to the chat" />}
            <section
                className={`relative flex flex-col overflow-hidden ${full ? "size-full" : "h-[76%] w-[80%] rounded-2xl border"}`}
                style={{ background: c.surface, borderColor: c.lineStrong, boxShadow: full ? undefined : "0 40px 100px rgba(0,0,0,0.9), 0 0 0 1px rgba(255,255,255,0.03)" }}
                aria-label={`Peek: ${activeFile}`}
            >
                <header className="flex h-11 shrink-0 items-center gap-2 border-b pl-3 pr-2" style={{ borderColor: c.line }}>
                    <button type="button" disabled={!canGoBack} onClick={goBack} className="rounded-md p-1.5 hover:bg-white/[0.07] disabled:opacity-30" style={{ color: c.soft }} aria-label="Go back to the previous file" title="Go back (ctrl -)">
                        <ArrowLeft className="size-4" />
                    </button>
                    <FileIcon path={activeFile} className="size-4" />
                    <span className="min-w-0 truncate font-jetbrains text-[12.5px]">
                        <span style={{ color: c.mute }}>{dirName(activeFile)}/</span>
                        <span style={{ color: c.text }}>{baseName(activeFile)}</span>
                    </span>
                    <span className="ml-auto flex shrink-0 items-center gap-1">
                        <button type="button" onClick={() => setFull(!full)} className="flex items-center gap-1.5 rounded-md px-2.5 py-1.5 text-[12.5px] hover:bg-white/[0.07]" style={{ color: c.soft }}>
                            {full ? <Minimize2 className="size-3.5" /> : <Maximize2 className="size-3.5" />}
                            {full ? "Back to peek" : "Open full"}
                        </button>
                        <button type="button" onClick={() => setCenter("chat")} className="flex items-center gap-1.5 rounded-md py-1.5 pl-2.5 pr-2 text-[12.5px] hover:bg-white/[0.07]" style={{ color: c.soft }} aria-label="Close and go back to the chat">
                            <Kbd>esc</Kbd>
                            <X className="size-4" />
                        </button>
                    </span>
                </header>
                <div className="flex h-9 shrink-0 items-center gap-1 border-b px-2" style={{ borderColor: c.line }}>
                    <div className="flex min-w-0 flex-1 items-center gap-0.5 overflow-x-auto">
                        {openFiles.map((path) => {
                            const active = path === activeFile;
                            return (
                                <div key={path} className="group flex shrink-0 items-center gap-1 rounded-md py-1 pl-2.5 pr-1" style={{ background: active ? c.hover : undefined, color: active ? c.text : c.mute }}>
                                    <button type="button" onClick={() => openFile(path)} className="font-jetbrains text-[12px]">
                                        {baseName(path)}
                                    </button>
                                    <button type="button" onClick={() => closeFile(path)} className={`rounded p-0.5 hover:bg-white/10 ${active ? "" : "opacity-0 group-hover:opacity-100"}`} aria-label={`Close ${baseName(path)}`}>
                                        <X className="size-3" />
                                    </button>
                                </div>
                            );
                        })}
                    </div>
                    <span className="flex shrink-0 items-center gap-1.5 pr-1.5 text-[11.5px]" style={{ color: c.mute }}>
                        <Kbd>{"⌘"}</Kbd> click a name to follow it, here in the peek
                    </span>
                </div>
                <div className="min-h-0 flex-1 overflow-auto" style={{ background: c.bg }}>
                    <CodeView path={activeFile} theme={codeTheme} className="font-jetbrains text-[13px] leading-[22px]" gutterWidth={60} padTop={10} />
                </div>
                <footer className="flex h-7 shrink-0 items-center gap-4 border-t px-4 text-[11px]" style={{ borderColor: c.line, color: c.mute }}>
                    <span>{languageOf(activeFile)}</span>
                    <span>Spaces: 4</span>
                    <span>UTF-8</span>
                    <span className="ml-auto flex items-center gap-1.5">
                        <span className="size-1.5 rounded-full" style={{ background: hosts.home.color }} /> Saved on Home Mac
                    </span>
                </footer>
            </section>
        </div>
    );
}

// Right rail drawers -----------------------------------------------------------------------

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
                            className="flex w-full items-center gap-2 rounded-lg py-[5px] pr-2.5 text-left text-[13px] hover:bg-white/[0.06]"
                            style={{ paddingLeft: 8 + depth * 14, background: active ? c.hover : undefined, color: active ? c.text : node.mark ? c.amber : c.soft }}
                        >
                            {node.kind === "dir" ? (
                                <>
                                    <ChevronRight className={`size-3.5 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.faint }} />
                                    {open ? <FolderOpen className="size-4 shrink-0" style={{ color: c.mute }} /> : <Folder className="size-4 shrink-0" style={{ color: c.mute }} />}
                                </>
                            ) : (
                                <>
                                    <span className="w-3.5 shrink-0" />
                                    <FileIcon path={node.path} className="size-4" />
                                </>
                            )}
                            <span className="truncate">{node.name}</span>
                            {node.mark ? (
                                <span className="ml-auto font-jetbrains text-[10.5px]" style={{ color: c.amber }}>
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

function ChangesBody() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 px-2.5 pb-2.5">
                {changes.map((item) => (
                    <button
                        key={item.path}
                        type="button"
                        onClick={() => setSelectedChange(item.path)}
                        className="flex w-full items-center gap-2 rounded-lg px-2.5 py-2 text-left text-[13px] hover:bg-white/[0.06]"
                        style={{ background: item.path === change.path ? c.hover : undefined }}
                    >
                        <FileIcon path={item.path} />
                        <span className="shrink-0" style={{ color: c.text }}>
                            {baseName(item.path)}
                        </span>
                        <span className="min-w-0 truncate text-[11.5px]" style={{ color: c.mute }}>
                            {dirName(item.path)}
                        </span>
                        <span className="ml-auto shrink-0">
                            <Diff added={item.added} removed={item.removed} />
                        </span>
                    </button>
                ))}
            </div>
            <div className="min-h-0 flex-1 overflow-auto border-t py-2 font-jetbrains text-[11.5px] leading-[20px]" style={{ borderColor: c.line, background: c.bg }}>
                <div className="min-w-max">
                    {change.diff.map((line, index) =>
                        line.kind === "hunk" ? (
                            <div key={index} className="whitespace-pre px-4 py-1" style={{ color: c.mute }}>
                                {line.text}
                            </div>
                        ) : (
                            <button
                                key={index}
                                type="button"
                                onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                title={line.newLine ? `Peek at line ${line.newLine}` : undefined}
                                className="flex w-full whitespace-pre text-left hover:brightness-125"
                                style={{
                                    background: line.kind === "add" ? "rgba(116,211,154,0.10)" : line.kind === "del" ? "rgba(240,118,107,0.10)" : undefined,
                                    color: line.kind === "add" ? "#c3ecd2" : line.kind === "del" ? "#f6c0ba" : c.soft,
                                }}
                            >
                                <span className="w-10 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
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

function ChecksBody() {
    return (
        <div className="px-2.5">
            {checks.map((check) => (
                <div key={check.name} className="flex items-center gap-3 rounded-lg px-2.5 py-2.5 text-[14px]">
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
                    <span className="ml-auto font-jetbrains text-[11.5px] tabular-nums" style={{ color: c.mute }}>
                        {check.state === "skipped" ? "skipped" : check.state === "running" ? `running, ${check.duration}` : check.duration}
                    </span>
                </div>
            ))}
        </div>
    );
}

function TerminalBody() {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const hostColor = hosts[terminal.host].color;
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex shrink-0 items-center gap-1 px-2.5 pb-2.5">
                {terminals.map((item) => {
                    const active = item.id === terminal.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => setTerminalId(item.id)}
                            className="flex items-center gap-2 rounded-lg px-2.5 py-1.5 text-[12.5px] hover:bg-white/[0.06]"
                            style={{ background: active ? c.hover : undefined, color: active ? c.text : c.mute }}
                        >
                            <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                            <span className="font-jetbrains">{item.title}</span>
                            <span className="text-[11.5px]" style={{ color: hosts[item.host].color }}>
                                {hosts[item.host].name}
                            </span>
                        </button>
                    );
                })}
                <button type="button" className="rounded-lg p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-4" />
                </button>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto border-t px-4 pb-4 pt-2 font-jetbrains text-[12px] leading-[20px]" style={{ borderColor: c.line, background: c.bg }}>
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className="mt-2 whitespace-pre-wrap break-words">
                            <span style={{ color: hostColor }}>{terminalCwd}</span>
                            <span style={{ color: c.mute }}> git:(</span>
                            <span style={{ color: c.body }}>{workspace.branch}</span>
                            <span style={{ color: c.mute }}>)</span> <span style={{ color: c.text }}>{line.text}</span>
                        </div>
                    ) : (
                        <div
                            key={index}
                            className="min-h-[20px] whitespace-pre-wrap break-words"
                            style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.mute : line.kind === "head" ? c.text : c.soft }}
                        >
                            {line.text}
                        </div>
                    ),
                )}
                <div className="mt-2">
                    <span style={{ color: hostColor }}>{terminalCwd}</span>
                    <span style={{ color: c.mute }}> git:(</span>
                    <span style={{ color: c.body }}>{workspace.branch}</span>
                    <span style={{ color: c.mute }}>)</span> <span className="ide-caret inline-block h-[14px] w-[8px] translate-y-[2px]" style={{ background: c.text }} />
                </div>
            </div>
        </div>
    );
}

const drawerTitles: Record<Drawer, string> = { files: "Files", changes: "Changes", checks: "Checks", terminal: "Terminal" };

function SideDrawer({ drawer, shown, close }: { drawer: Drawer; shown: boolean; close: () => void }) {
    const { workspace } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <aside
            className="absolute bottom-2 right-0 top-0 z-10 flex w-[440px] flex-col overflow-hidden rounded-xl border transition-[translate,opacity] duration-200 ease-out"
            style={{
                background: c.surface,
                borderColor: c.lineStrong,
                boxShadow: "-24px 0 60px rgba(0,0,0,0.75)",
                translate: shown ? "0 0" : "24px 0",
                opacity: shown ? 1 : 0,
                pointerEvents: shown ? "auto" : "none",
            }}
            aria-hidden={!shown}
            aria-label={drawerTitles[drawer]}
        >
            <header className="flex h-12 shrink-0 items-center gap-2.5 pl-5 pr-2.5">
                <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: c.text }}>
                    {drawerTitles[drawer]}
                </h2>
                <span className="text-[12px] tabular-nums" style={{ color: c.mute }}>
                    {drawer === "files" ? workspace.repo : null}
                    {drawer === "changes" ? `${changes.length} files` : null}
                    {drawer === "checks" ? `${passed} of ${checks.length} passed` : null}
                    {drawer === "terminal" ? terminalCwd : null}
                </span>
                {drawer === "changes" ? <Diff added={compact(workspace.added)} removed={compact(workspace.removed)} /> : null}
                <button type="button" onClick={close} tabIndex={shown ? 0 : -1} className="ml-auto rounded-md p-1.5 hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label={`Close ${drawerTitles[drawer]}`}>
                    <X className="size-4" />
                </button>
            </header>
            {drawer === "files" ? (
                <div className="min-h-0 flex-1 overflow-y-auto px-2.5 pb-4">
                    <Tree nodes={fileTree} depth={0} />
                </div>
            ) : null}
            {drawer === "changes" ? <ChangesBody /> : null}
            {drawer === "checks" ? <ChecksBody /> : null}
            {drawer === "terminal" ? <TerminalBody /> : null}
        </aside>
    );
}

// Spotlight search ------------------------------------------------------------------------

function Spotlight() {
    const { query, setQuery, results, resultCount, openFile, closeSearch } = useIde();
    const inputRef = useSearchInputFocus();
    const ref = useDismiss<HTMLDivElement>(true, closeSearch);
    return (
        <div className="absolute inset-0 z-50 flex justify-center pt-[14vh]" style={{ background: "rgba(0,0,0,0.6)" }}>
            <div ref={ref} className="flex h-fit max-h-[62vh] w-[680px] flex-col overflow-hidden rounded-[20px] border" style={{ background: c.raised, borderColor: c.lineStrong, boxShadow: "0 40px 100px rgba(0,0,0,0.9)" }}>
                <div className="flex shrink-0 items-center gap-3.5 px-5 py-4">
                    <Search className="size-[22px] shrink-0" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent text-[22px] font-light leading-none tracking-[-0.01em] outline-none placeholder:text-[#55555b]"
                        style={{ color: c.text }}
                    />
                    <span className="shrink-0 text-[12px] tabular-nums" style={{ color: c.mute }}>
                        {resultCount} results in {results.length} files
                    </span>
                </div>
                <div className="min-h-0 flex-1 overflow-y-auto border-t px-2.5 py-2" style={{ borderColor: c.line }}>
                    {results.length === 0 ? (
                        <p className="py-8 text-center text-[14px]" style={{ color: c.mute }}>
                            {query.trim().length < 2 ? "Type two letters or more." : "Nothing in this project matches."}
                        </p>
                    ) : null}
                    {results.map((file) => (
                        <div key={file.path} className="mb-1.5">
                            <div className="flex items-center gap-2 px-2.5 py-1.5 text-[13px]" style={{ color: c.text }}>
                                <FileIcon path={file.path} />
                                <span className="font-medium">{baseName(file.path)}</span>
                                <span className="truncate text-[11.5px]" style={{ color: c.mute }}>
                                    {dirName(file.path)}
                                </span>
                                <span className="ml-auto rounded-full px-1.5 text-[11px] tabular-nums" style={{ background: c.hover, color: c.soft }}>
                                    {file.matches.length}
                                </span>
                            </div>
                            {file.matches.map((match) => (
                                <button
                                    key={match.line}
                                    type="button"
                                    onClick={() => {
                                        openFile(file.path, match.line);
                                        closeSearch();
                                    }}
                                    className="flex w-full items-baseline gap-3 rounded-lg py-1.5 pl-9 pr-2.5 text-left hover:bg-white/[0.07]"
                                >
                                    <span className="w-6 shrink-0 text-right font-jetbrains text-[11px] tabular-nums" style={{ color: c.faint }}>
                                        {match.line}
                                    </span>
                                    <span className="truncate font-jetbrains text-[12.5px]" style={{ color: c.soft }}>
                                        <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-[#6ea8ff]/25 text-[#cfe1ff]" />
                                    </span>
                                </button>
                            ))}
                        </div>
                    ))}
                </div>
                <div className="flex shrink-0 items-center gap-4 border-t px-5 py-2.5 text-[11.5px]" style={{ borderColor: c.line, color: c.mute }}>
                    <span className="flex items-center gap-1.5">
                        <Kbd>{"↵"}</Kbd> peek at the line
                    </span>
                    <span className="flex items-center gap-1.5">
                        <Kbd>esc</Kbd> close
                    </span>
                    <span className="ml-auto flex items-center gap-1.5">
                        <Kbd>{"⌘⇧"}F</Kbd> search all files
                    </span>
                </div>
            </div>
        </div>
    );
}

export default function FocusPeek() {
    const { workspace, chats, chat, selectChat, newChat, center, setCenter, activeFile, searchOpen, openSearch } = useIde();
    const [drawer, setDrawer] = useState<Drawer>("files");
    const [drawerOpen, setDrawerOpen] = useState(false);
    const [full, setFull] = useState(false);
    const peeking = center === "code" && activeFile !== null;
    const host = hosts[workspace.host];

    useEffect(() => {
        if (!peeking || searchOpen) return;
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape") setCenter("chat");
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [peeking, searchOpen, setCenter]);

    const tools: { id: Drawer; label: string; icon: LucideIcon; badge?: string }[] = [
        { id: "files", label: "Files", icon: FolderTree },
        { id: "changes", label: "Changes", icon: GitCompare, badge: String(changes.length) },
        { id: "checks", label: "Checks", icon: ListChecks },
        { id: "terminal", label: "Terminal", icon: SquareTerminal },
    ];

    return (
        <div className="relative flex h-[100dvh] min-w-[1180px] flex-col overflow-hidden font-inter antialiased" style={{ background: c.bg, color: c.text, ["--sb-thumb" as string]: "rgba(255,255,255,0.12)" }}>
            <header className="grid h-12 shrink-0 grid-cols-[1fr_auto_1fr] items-center gap-6 px-4">
                <div className="flex min-w-0 items-center gap-3">
                    <span className="flex shrink-0 items-center gap-2">
                        <span className="size-3 rounded-full bg-[#ff5f57]" />
                        <span className="size-3 rounded-full bg-[#febc2e]" />
                        <span className="size-3 rounded-full bg-[#28c840]" />
                    </span>
                    <span className="ml-2 truncate text-[13px] font-medium" style={{ color: c.text }}>
                        {workspace.title}
                    </span>
                    <span className="flex min-w-0 items-center gap-1.5 font-jetbrains text-[11.5px]" style={{ color: c.mute }}>
                        <GitBranch className="size-3.5 shrink-0" />
                        <span className="truncate">{workspace.branch}</span>
                    </span>
                </div>
                <nav className="flex items-center gap-1" aria-label="Chats">
                    {chats.map((item) => {
                        const active = item.id === chat.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                onClick={() => selectChat(item.id)}
                                className="flex items-center gap-2 rounded-full px-3.5 py-1.5 text-[13px] transition-colors hover:text-[#f4f4f5]"
                                style={{ background: active ? c.raised : undefined, color: active ? c.text : c.mute }}
                            >
                                <span className="max-w-[160px] truncate">{item.title}</span>
                                {item.state !== "idle" ? <StateDot state={item.state} size={6} /> : null}
                            </button>
                        );
                    })}
                    <button type="button" onClick={newChat} className="rounded-full p-1.5 hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label="New chat" title="New chat">
                        <Plus className="size-4" />
                    </button>
                </nav>
                <div className="flex items-center justify-end gap-3 text-[12px]" style={{ color: c.mute }}>
                    <Diff added={compact(workspace.added)} removed={compact(workspace.removed)} />
                    <span className="flex items-center gap-1.5" style={{ color: c.soft }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                    </span>
                </div>
            </header>
            <div className="flex min-h-0 flex-1">
                <WorkspaceRail />
                <main className="relative flex min-w-0 flex-1 flex-col">
                    <ChatView />
                    <Composer />
                    <SideDrawer drawer={drawer} shown={drawerOpen} close={() => setDrawerOpen(false)} />
                    {peeking ? <Peek full={full} setFull={setFull} /> : null}
                </main>
                <nav className="flex w-11 shrink-0 flex-col items-center gap-1 pb-3 pt-2" aria-label="Tools">
                    {tools.map((tool) => {
                        const active = drawerOpen && drawer === tool.id;
                        return (
                            <button
                                key={tool.id}
                                type="button"
                                onClick={() => {
                                    if (active) setDrawerOpen(false);
                                    else {
                                        setDrawer(tool.id);
                                        setDrawerOpen(true);
                                    }
                                }}
                                className="relative flex size-8 items-center justify-center rounded-lg transition-colors hover:bg-white/[0.08] hover:text-[#f4f4f5]"
                                style={{ background: active ? c.hover : undefined, color: active ? c.text : c.mute }}
                                aria-label={tool.label}
                                aria-pressed={active}
                                title={tool.label}
                            >
                                <tool.icon className="size-[17px]" strokeWidth={1.75} />
                                {tool.badge ? (
                                    <span className="absolute -right-0.5 -top-0.5 flex h-[14px] min-w-[14px] items-center justify-center rounded-full px-1 text-[9px] font-semibold tabular-nums" style={{ background: c.raised, color: c.soft, boxShadow: `0 0 0 2px ${c.bg}` }}>
                                        {tool.badge}
                                    </span>
                                ) : null}
                            </button>
                        );
                    })}
                    <span className="my-1 h-px w-5" style={{ background: c.line }} />
                    <button
                        type="button"
                        onClick={openSearch}
                        className="flex size-8 items-center justify-center rounded-lg transition-colors hover:bg-white/[0.08] hover:text-[#f4f4f5]"
                        style={{ color: searchOpen ? c.text : c.mute, background: searchOpen ? c.hover : undefined }}
                        aria-label="Search in all files"
                        title="Search in all files (cmd-shift-F)"
                    >
                        <Search className="size-[17px]" strokeWidth={1.75} />
                    </button>
                </nav>
            </div>
            {searchOpen ? <Spotlight /> : null}
        </div>
    );
}
