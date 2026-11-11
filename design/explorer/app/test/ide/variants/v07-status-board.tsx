"use client";

import {
    ArrowLeft,
    ArrowUp,
    Bot,
    Check,
    CheckCircle2,
    ChevronDown,
    ChevronRight,
    ChevronsDownUp,
    ChevronsUpDown,
    CircleDashed,
    CircleDot,
    CircleSlash,
    FileCode2,
    FileDiff,
    FileJson,
    FileText,
    Folder,
    FolderOpen,
    GitBranch,
    GitPullRequest,
    Mic,
    Paperclip,
    Plus,
    Search,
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
    type WorkspaceStatus,
} from "../shared/data";
import { useIde, type SideTab } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 7, "Status Board": every workspace is a card on a board across the top, like a team's issues.
// The open workspace fills the rest: chat on the left, files, editor and terminal on the right, all at once.

const c = {
    bg: "#0a0a0c",
    panel: "#0f0f12",
    raised: "#16161a",
    hover: "#1b1b20",
    line: "rgba(255,255,255,0.065)",
    lineStrong: "rgba(255,255,255,0.11)",
    text: "#ededf0",
    soft: "#b0b0b8",
    mute: "#7b7b86",
    faint: "#52525c",
    violet: "#8b7cf6",
    violetText: "#b3a8ff",
    violetSoft: "rgba(139,124,246,0.13)",
    add: "#5fc98a",
    del: "#ec6a6a",
    orange: "#f0914a",
    blue: "#5ea2f5",
};

const codeTheme: CodeTheme = {
    fg: "#d4d4dc",
    comment: "#5f5f6b",
    keyword: "#b3a8ff",
    string: "#8fd0a5",
    number: "#e6b673",
    type: "#7fb7f0",
    fn: "#e9e9f0",
    prop: "#c9a3e8",
    punct: "#7b7b86",
    gutter: "#42424b",
    gutterActive: "#b0b0b8",
    activeLine: "rgba(255,255,255,0.03)",
    flash: "rgba(139,124,246,0.32)",
    link: "#b3a8ff",
    hoverBg: "#18181d",
    hoverBorder: "rgba(255,255,255,0.12)",
    hoverFg: "#ededf0",
};

const stateColor: Record<AgentState, string> = {
    working: c.violet,
    "needs-you": c.orange,
    idle: c.faint,
    unread: c.blue,
    error: c.del,
};

type RightView = "file" | "diff";

function StateBadge({ state }: { state: AgentState }) {
    const color = stateColor[state];
    return (
        <span
            className="flex h-[18px] shrink-0 items-center gap-1.5 rounded-[4px] px-1.5 text-[10.5px] font-medium"
            style={{ color: state === "idle" ? c.mute : color, background: state === "idle" ? "rgba(255,255,255,0.04)" : `${color}1f` }}
        >
            <span className={`size-[5px] rounded-full ${state === "working" ? "ide-pulse" : ""}`} style={{ background: color }} />
            {agentStateLabels[state]}
        </span>
    );
}

function StatusIcon({ status, className = "size-3.5" }: { status: WorkspaceStatus; className?: string }) {
    if (status === "in-progress") return <CircleDot className={className} style={{ color: c.orange }} />;
    if (status === "in-review") return <GitPullRequest className={className} style={{ color: c.violetText }} />;
    return <CheckCircle2 className={className} style={{ color: c.add }} />;
}

function FileIcon({ path, className = "size-3.5" }: { path: string; className?: string }) {
    if (path.endsWith(".json")) return <FileJson className={`shrink-0 ${className}`} style={{ color: c.mute }} />;
    if (path.endsWith(".md")) return <FileText className={`shrink-0 ${className}`} style={{ color: c.mute }} />;
    return <FileCode2 className={`shrink-0 ${className}`} style={{ color: c.mute }} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="rounded-[4px] border px-1 font-inter text-[10.5px] font-medium leading-[15px]" style={{ borderColor: c.lineStrong, color: c.mute }}>
            {children}
        </kbd>
    );
}

function Counts({ added, removed, className = "" }: { added: number; removed: number; className?: string }) {
    return (
        <span className={`shrink-0 font-jetbrains tabular-nums ${className}`}>
            <span style={{ color: c.add }}>+{compact(added)}</span> <span style={{ color: c.del }}>-{compact(removed)}</span>
        </span>
    );
}

// Board -------------------------------------------------------------------------

function BoardCard({ row }: { row: Workspace }) {
    const { workspace, selectWorkspace } = useIde();
    const selected = row.id === workspace.id;
    const host = hosts[row.host];
    return (
        <button
            type="button"
            onClick={() => selectWorkspace(row.id)}
            className={`flex h-full min-w-0 flex-col justify-between rounded-[7px] border px-2.5 py-2 text-left transition-colors ${selected ? "" : "hover:border-white/[0.13] hover:bg-white/[0.035]"}`}
            style={{
                borderColor: selected ? "rgba(139,124,246,0.65)" : c.line,
                background: selected ? c.violetSoft : c.raised,
                boxShadow: selected ? "0 0 0 1px rgba(139,124,246,0.25)" : undefined,
            }}
        >
            <span className="flex w-full items-center gap-2">
                <span className="min-w-0 flex-1 truncate text-[12.5px] font-medium" style={{ color: c.text }}>
                    {row.title}
                </span>
                <span className="shrink-0 text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                    {row.updated}
                </span>
            </span>
            <span className="w-full truncate text-[11.5px]" style={{ color: c.mute }}>
                {row.preview}
            </span>
            <span className="flex w-full items-center gap-2">
                <StateBadge state={row.agent} />
                <span className="flex min-w-0 items-center gap-1 text-[10.5px]" style={{ color: row.host === "home" ? c.faint : host.color }}>
                    <span className="size-[5px] shrink-0 rounded-full" style={{ background: host.color }} />
                    <span className="truncate">{host.name}</span>
                </span>
                <Counts added={row.added} removed={row.removed} className="ml-auto text-[10.5px]" />
            </span>
        </button>
    );
}

function Board({ orgId }: { orgId: string }) {
    const rows = workspaces.filter((item) => orgId === "all" || item.org === orgId);
    return (
        <div className="flex h-[212px] shrink-0 border-b" style={{ borderColor: c.line, background: c.panel }}>
            {statusGroups.map((group, index) => {
                const cards = rows.filter((item) => item.status === group.id);
                const columns = Math.max(1, Math.ceil(cards.length / 2));
                return (
                    <section key={group.id} className="flex min-w-[252px] flex-col border-l first:border-l-0" style={{ flex: `${columns} 1 0%`, borderColor: c.line }}>
                        <header className="flex h-9 shrink-0 items-center gap-2 px-3.5 text-[12px] font-medium" style={{ color: c.text }}>
                            <StatusIcon status={group.id} />
                            {group.label}
                            <span className="tabular-nums" style={{ color: c.faint }}>
                                {cards.length}
                            </span>
                            {index === 0 ? (
                                <button type="button" className="ml-auto flex size-5 items-center justify-center rounded-[5px] hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label="New workspace">
                                    <Plus className="size-3.5" />
                                </button>
                            ) : null}
                        </header>
                        <div className="min-h-0 flex-1 overflow-x-auto overflow-y-hidden px-2.5 pb-2.5">
                            <div className="grid h-full grid-flow-col grid-rows-2 gap-1.5" style={{ gridAutoColumns: "minmax(226px, 1fr)" }}>
                                {cards.map((row) => (
                                    <BoardCard key={row.id} row={row} />
                                ))}
                            </div>
                        </div>
                    </section>
                );
            })}
        </div>
    );
}

/** The board folded to one line: every workspace is still one click away. */
function BoardStrip({ orgId }: { orgId: string }) {
    const { workspace, selectWorkspace } = useIde();
    return (
        <div className="flex h-10 shrink-0 items-center gap-4 overflow-x-auto border-b px-3.5" style={{ borderColor: c.line, background: c.panel }}>
            {statusGroups.map((group) => (
                <div key={group.id} className="flex shrink-0 items-center gap-1">
                    <StatusIcon status={group.id} />
                    {workspaces
                        .filter((item) => item.status === group.id && (orgId === "all" || item.org === orgId))
                        .map((row) => {
                            const selected = row.id === workspace.id;
                            return (
                                <button
                                    key={row.id}
                                    type="button"
                                    onClick={() => selectWorkspace(row.id)}
                                    className={`flex h-6 items-center gap-1.5 rounded-[5px] px-2 text-[12px] ${selected ? "" : "hover:bg-white/[0.05]"}`}
                                    style={{ background: selected ? c.violetSoft : undefined, color: selected ? c.text : c.soft }}
                                >
                                    <span className={`size-[5px] rounded-full ${row.agent === "working" ? "ide-pulse" : ""}`} style={{ background: stateColor[row.agent] }} />
                                    {row.title}
                                </button>
                            );
                        })}
                </div>
            ))}
        </div>
    );
}

function TitleBar({ orgId, setOrgId, boardOpen, setBoardOpen }: { orgId: string; setOrgId: (id: string) => void; boardOpen: boolean; setBoardOpen: (open: boolean) => void }) {
    const { openSearch } = useIde();
    const needs = workspaces.filter((item) => item.agent === "needs-you").length;
    const working = workspaces.filter((item) => item.agent === "working").length;
    return (
        <div className="flex h-10 shrink-0 items-center gap-3 border-b pl-3.5 pr-2.5" style={{ borderColor: c.line, background: c.panel }}>
            <span className="flex items-center gap-2">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
            </span>
            <div className="ml-2 flex h-6 items-center rounded-[6px] border p-px text-[12px]" style={{ borderColor: c.line }}>
                {[{ id: "all", name: "All" }, ...organizations].map((item) => {
                    const active = item.id === orgId;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => setOrgId(item.id)}
                            className="h-full rounded-[4px] px-2.5 font-medium transition-colors"
                            style={{ background: active ? c.hover : undefined, color: active ? c.text : c.mute }}
                        >
                            {item.name}
                        </button>
                    );
                })}
            </div>
            <span className="flex items-center gap-3 text-[11.5px]" style={{ color: c.mute }}>
                <span className="flex items-center gap-1.5">
                    <span className="size-[5px] rounded-full" style={{ background: c.orange }} />
                    <span className="tabular-nums">{needs}</span> needs you
                </span>
                <span className="flex items-center gap-1.5">
                    <span className="ide-pulse size-[5px] rounded-full" style={{ background: c.violet }} />
                    <span className="tabular-nums">{working}</span> working
                </span>
            </span>
            <span className="ml-auto flex items-center gap-3 text-[11.5px]" style={{ color: c.mute }}>
                {organizations.map((item) => (
                    <span key={item.id} className="flex items-center gap-1.5" title={`${item.name}: ${item.account}`}>
                        {item.account}
                        <span className="h-[3px] w-7 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.09)" }}>
                            <span className="block h-full" style={{ width: `${item.usage}%`, background: c.violet }} />
                        </span>
                        <span className="tabular-nums" style={{ color: c.soft }}>
                            {item.usage}%
                        </span>
                    </span>
                ))}
            </span>
            <button type="button" onClick={openSearch} className="flex h-6 items-center gap-2 rounded-[6px] border px-2 text-[12px] hover:bg-white/[0.04]" style={{ borderColor: c.line, color: c.mute }}>
                <Search className="size-3" /> Search files <Kbd>{"⌘⇧"}F</Kbd>
            </button>
            <button
                type="button"
                onClick={() => setBoardOpen(!boardOpen)}
                className="flex size-6 items-center justify-center rounded-[6px] hover:bg-white/[0.07]"
                style={{ color: c.mute }}
                aria-label={boardOpen ? "Fold the board" : "Unfold the board"}
                title={boardOpen ? "Fold the board" : "Unfold the board"}
            >
                {boardOpen ? <ChevronsDownUp className="size-3.5" /> : <ChevronsUpDown className="size-3.5" />}
            </button>
        </div>
    );
}

// Chat (left) -------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "edit" ? "Edit" : call.kind === "search" ? "Search" : "Run";
    return (
        <div className="flex h-6 items-center gap-2.5 text-[12px]">
            <span className="w-11 shrink-0" style={{ color: c.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate font-jetbrains text-[11.5px] hover:underline" style={{ color: c.soft }}>
                    {call.path}
                </button>
            ) : (
                <span className="truncate font-jetbrains text-[11.5px]" style={{ color: c.soft }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 font-jetbrains text-[11px] tabular-nums" style={{ color: c.faint }}>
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
                className="space-y-1.5 text-[13.5px] leading-[1.65]"
                codeClassName="rounded-[4px] border border-white/[0.07] bg-white/[0.04] px-1 py-px font-jetbrains text-[12px] text-[#ededf0]"
                linkClassName="rounded-[4px] bg-[#8b7cf6]/[0.14] px-1 py-px font-jetbrains text-[12px] text-[#b3a8ff] hover:bg-[#8b7cf6]/25"
                boldClassName="font-semibold text-white"
                bulletClassName="text-[#52525c]"
                listClassName="space-y-1"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-2 text-[12px]" style={{ color: c.mute }}>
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
        const last = block.calls[block.calls.length - 1];
        return (
            <div className="rounded-[6px] border" style={{ borderColor: c.line }}>
                <button type="button" onClick={() => toggleTools(id)} className="flex h-8 w-full items-center gap-2 px-2.5 text-left text-[12px] hover:bg-white/[0.025]" style={{ color: c.soft }}>
                    <ChevronRight className={`size-3 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.faint }} />
                    <span className="shrink-0 font-medium">{block.summary}</span>
                    {!open && block.calls.length > 1 ? (
                        <span className="truncate font-jetbrains text-[11px]" style={{ color: c.faint }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join(", ")}
                        </span>
                    ) : null}
                    {block.calls.length === 1 && last.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1" style={{ color: last.ok ? c.add : c.del }}>
                            <Check className="size-3" /> {last.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="border-t px-2.5 py-1.5 pl-[30px]" style={{ borderColor: c.line }}>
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
        <div className="overflow-hidden rounded-[8px] border" style={{ borderColor: pending ? "rgba(240,145,74,0.4)" : c.line, background: c.panel }}>
            <div className="flex h-8 items-center gap-2 border-b px-3 text-[12px]" style={{ borderColor: c.line, color: c.soft }}>
                <SquareTerminal className="size-3.5" style={{ color: pending ? c.orange : c.mute }} />
                <span className="font-medium" style={{ color: c.text }}>
                    {block.title}
                </span>
                on
                <span className="flex items-center gap-1.5" style={{ color: c.text }}>
                    <span className="size-[5px] rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
                {pending ? (
                    <span className="ml-auto text-[11px] font-medium" style={{ color: c.orange }}>
                        Waiting for you
                    </span>
                ) : null}
            </div>
            <div className="px-3 py-2.5 font-jetbrains text-[12px]" style={{ color: c.text }}>
                <span style={{ color: c.faint }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="flex items-center gap-1.5 border-t px-3 py-2" style={{ borderColor: c.line }}>
                    <button type="button" onClick={() => answerApproval("allowed")} className="flex h-7 items-center gap-2 rounded-[6px] px-2.5 text-[12px] font-medium text-white hover:brightness-110" style={{ background: "#6f5ee6" }}>
                        Allow <span className="text-[10.5px] opacity-70">{"↵"}</span>
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="h-7 rounded-[6px] border px-2.5 text-[12px] font-medium hover:bg-white/[0.05]" style={{ borderColor: c.lineStrong, color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="flex h-7 items-center gap-2 rounded-[6px] px-2.5 text-[12px] font-medium hover:bg-white/[0.05]" style={{ color: c.soft }}>
                        Deny <Kbd>esc</Kbd>
                    </button>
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

function ChatView() {
    const { chat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto">
            <div className="mx-auto max-w-[720px] px-6 pb-6 pt-5">
                {chat.messages.length === 0 ? (
                    <div className="pt-16 text-center text-[13px]" style={{ color: c.mute }}>
                        New chat in {terminalCwd}. Ask for a change.
                    </div>
                ) : null}
                {chat.messages.map((message, index) => {
                    const user = message.role === "user";
                    return (
                        <div key={message.id} className="relative flex gap-3 pb-5">
                            {index < chat.messages.length - 1 ? <span className="absolute bottom-0 left-[10px] top-7 w-px" style={{ background: c.line }} /> : null}
                            <span
                                className="mt-px flex size-[21px] shrink-0 items-center justify-center rounded-full text-[10px] font-semibold"
                                style={{ background: user ? "#2a2a31" : c.violetSoft, color: user ? c.text : c.violetText }}
                            >
                                {user ? "M" : <Bot className="size-3" />}
                            </span>
                            <div className="min-w-0 flex-1">
                                <div className="flex h-[22px] items-center gap-2 text-[12px]">
                                    <span className="font-medium" style={{ color: c.text }}>
                                        {user ? "Marc" : chat.model}
                                    </span>
                                    <span className="tabular-nums" style={{ color: c.faint }}>
                                        {message.time}
                                    </span>
                                    {message.seconds ? (
                                        <span className="tabular-nums" style={{ color: c.faint }}>
                                            worked {message.seconds}s
                                        </span>
                                    ) : null}
                                </div>
                                <div className="mt-1 space-y-2.5" style={{ color: user ? c.text : "#dcdce2" }}>
                                    {message.blocks.map((block, blockIndex) => (
                                        <Block key={blockIndex} block={block} id={`${message.id}-${blockIndex}`} />
                                    ))}
                                </div>
                            </div>
                        </div>
                    );
                })}
                {chat.state === "working" ? (
                    <div className="flex items-center gap-3 text-[12.5px]" style={{ color: c.soft }}>
                        <span className="flex size-[21px] items-center justify-center rounded-full" style={{ background: c.violetSoft }}>
                            <span className="ide-pulse size-1.5 rounded-full" style={{ background: c.violet }} />
                        </span>
                        Working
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
        <div className="shrink-0 px-6 pb-4">
            <div className="mx-auto max-w-[720px] rounded-[8px] border transition-colors focus-within:border-[#8b7cf6]/60" style={{ borderColor: c.lineStrong, background: c.panel }}>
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
                    className="block w-full resize-none bg-transparent px-3 pt-2.5 text-[13.5px] leading-[1.55] outline-none placeholder:text-[#5c5c66]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex items-center gap-1 px-2 pb-2 pt-0.5 text-[12px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex h-6 items-center gap-1.5 rounded-[5px] border px-2 font-medium hover:bg-white/[0.05]" style={{ borderColor: c.line, color: c.text }} aria-label="Choose model">
                        <Bot className="size-3" style={{ color: c.violetText }} />
                        {model.name}
                        <ChevronDown className="size-3" style={{ color: c.faint }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex h-6 items-center gap-1.5 rounded-[5px] border px-2 hover:bg-white/[0.05]" style={{ borderColor: c.line, color: c.soft }} aria-label="Choose effort">
                        {effort}
                        <ChevronDown className="size-3" style={{ color: c.faint }} />
                    </button>
                    <button type="button" className="flex size-6 items-center justify-center rounded-[5px] hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Attach">
                        <Paperclip className="size-3.5" />
                    </button>
                    <button type="button" className="flex size-6 items-center justify-center rounded-[5px] hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Dictate">
                        <Mic className="size-3.5" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11.5px]" style={{ color: c.mute }}>
                        <span className="size-[5px] rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                    </span>
                    <button type="button" onClick={send} className="ml-1.5 flex size-6 items-center justify-center rounded-[5px] text-white transition-colors" style={{ background: draft.trim() ? "#6f5ee6" : "#2a2a31" }} aria-label="Send">
                        <ArrowUp className="size-3.5" />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+6px)] left-2 z-30 w-[280px] rounded-[8px] border py-1 shadow-[0_16px_48px_rgba(0,0,0,0.6)]" style={{ background: "#17171b", borderColor: c.lineStrong }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                                <div key={agent} className={index > 0 ? "mt-1 border-t pt-1" : ""} style={{ borderColor: c.line }}>
                                    <div className="px-3 py-1.5 text-[11px] font-medium" style={{ color: c.mute }}>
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
                                                className="mx-1 flex h-8 w-[calc(100%-8px)] items-center gap-2 rounded-[5px] px-2 text-left text-[12.5px] hover:bg-white/[0.06]"
                                            >
                                                <span className="flex size-3.5 items-center justify-center">{item.id === model.id ? <Check className="size-3.5" style={{ color: c.violetText }} /> : null}</span>
                                                <span style={{ color: c.text }}>{item.name}</span>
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
                        <div className="absolute bottom-[calc(100%+6px)] left-[118px] z-30 w-[168px] rounded-[8px] border py-1 shadow-[0_16px_48px_rgba(0,0,0,0.6)]" style={{ background: "#17171b", borderColor: c.lineStrong }}>
                            <div className="px-3 py-1.5 text-[11px] font-medium" style={{ color: c.mute }}>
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
                                    className="mx-1 flex h-7 w-[calc(100%-8px)] items-center gap-2 rounded-[5px] px-2 text-left text-[12.5px] hover:bg-white/[0.06]"
                                    style={{ color: c.text }}
                                >
                                    <span className="flex size-3.5 items-center justify-center">{item === effort ? <Check className="size-3.5" style={{ color: c.violetText }} /> : null}</span>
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

function ChatColumn() {
    const { chats, chat, selectChat, newChat } = useIde();
    return (
        <section className="flex min-w-0 flex-col" style={{ flex: "54 1 0%" }}>
            <div className="flex h-9 shrink-0 items-center gap-0.5 border-b px-2.5" style={{ borderColor: c.line }}>
                {chats.map((item) => {
                    const active = item.id === chat.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => selectChat(item.id)}
                            className="relative flex h-full items-center gap-2 px-2.5 text-[12.5px] transition-colors hover:text-white"
                            style={{ color: active ? c.text : c.mute }}
                        >
                            {item.state !== "idle" ? <span className={`size-[5px] rounded-full ${item.state === "working" ? "ide-pulse" : ""}`} style={{ background: stateColor[item.state] }} title={agentStateLabels[item.state]} /> : null}
                            <span className="max-w-[160px] truncate font-medium">{item.title}</span>
                            <span className="text-[11px]" style={{ color: c.faint }}>
                                {item.model}
                            </span>
                            {active ? <span className="absolute inset-x-2.5 -bottom-px h-px" style={{ background: c.violet }} /> : null}
                        </button>
                    );
                })}
                <button type="button" onClick={newChat} className="ml-1 flex size-6 items-center justify-center rounded-[5px] hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label="New chat">
                    <Plus className="size-3.5" />
                </button>
            </div>
            <ChatView />
            <Composer />
        </section>
    );
}

// Right column: lists, editor, terminal -------------------------------------------

function Tree({ nodes, depth, onOpen }: { nodes: TreeNode[]; depth: number; onOpen: (path: string) => void }) {
    const { expanded, toggleFolder, activeFile } = useIde();
    return (
        <>
            {nodes.map((node) => {
                const open = expanded.has(node.path);
                const active = node.path === activeFile;
                return (
                    <div key={node.path}>
                        <button
                            type="button"
                            onClick={() => (node.kind === "dir" ? toggleFolder(node.path) : onOpen(node.path))}
                            className={`flex h-[24px] w-full items-center gap-1.5 rounded-[5px] pr-2 text-left text-[12px] ${active ? "" : "hover:bg-white/[0.04]"}`}
                            style={{ paddingLeft: 6 + depth * 10, background: active ? c.violetSoft : undefined, color: active ? c.text : c.soft }}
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
                                <span className="ml-auto font-jetbrains text-[10px] font-medium" style={{ color: c.orange }}>
                                    {node.mark}
                                </span>
                            ) : null}
                        </button>
                        {node.kind === "dir" && open && node.children ? <Tree nodes={node.children} depth={depth + 1} onOpen={onOpen} /> : null}
                    </div>
                );
            })}
        </>
    );
}

function SearchList() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="p-2">
                <div className="flex h-7 items-center gap-2 rounded-[6px] border px-2 focus-within:border-[#8b7cf6]/70" style={{ borderColor: c.lineStrong, background: c.bg }}>
                    <Search className="size-3 shrink-0" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-jetbrains text-[12px] outline-none placeholder:text-[#52525c]"
                        style={{ color: c.text }}
                    />
                </div>
                <div className="px-0.5 pt-2 text-[11px] tabular-nums" style={{ color: c.mute }}>
                    {resultCount} results in {results.length} files
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-2">
                {results.map((file) => (
                    <div key={file.path} className="mb-1.5">
                        <div className="flex h-6 items-center gap-1.5 px-1.5 text-[12px]" style={{ color: c.text }} title={file.path}>
                            <FileIcon path={file.path} />
                            <span className="truncate font-medium">{baseName(file.path)}</span>
                            <span className="ml-auto shrink-0 rounded-[4px] px-1 text-[10.5px] tabular-nums" style={{ background: "rgba(255,255,255,0.06)", color: c.soft }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-[22px] w-full items-center gap-2 rounded-[5px] px-1.5 text-left hover:bg-white/[0.04]">
                                <span className="w-5 shrink-0 text-right font-jetbrains text-[10px] tabular-nums" style={{ color: c.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-jetbrains text-[11px]" style={{ color: c.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[2px] bg-[#8b7cf6]/30 text-white" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

function DiffView() {
    const { selectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="min-h-0 flex-1 overflow-auto font-jetbrains text-[12px] leading-[20px]" style={{ background: c.bg }}>
            <div className="min-w-max pb-10">
                {change.diff.map((line, index) =>
                    line.kind === "hunk" ? (
                        <div key={index} className="whitespace-pre border-y px-3 py-0.5 text-[11px]" style={{ color: c.mute, borderColor: c.line, background: c.panel }}>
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
                                background: line.kind === "add" ? "rgba(95,201,138,0.10)" : line.kind === "del" ? "rgba(236,106,106,0.10)" : undefined,
                                color: line.kind === "add" ? "#c3ecd2" : line.kind === "del" ? "#f3c0c0" : c.soft,
                            }}
                        >
                            <span className="w-9 shrink-0 select-none pr-1.5 text-right tabular-nums" style={{ color: c.faint }}>
                                {line.oldLine ?? ""}
                            </span>
                            <span className="w-9 shrink-0 select-none pr-1.5 text-right tabular-nums" style={{ color: c.faint }}>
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
    );
}

function EditorPane({ view, setView }: { view: RightView; setView: (view: RightView) => void }) {
    const { openFiles, activeFile, openFile, closeFile, canGoBack, goBack, selectedChange, workspace } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    const showDiff = view === "diff" || !activeFile;
    const segments = (showDiff ? change.path : (activeFile ?? "")).split("/");
    return (
        <div className="flex min-h-0 min-w-0 flex-1 flex-col">
            <div className="flex h-8 shrink-0 items-stretch overflow-x-auto border-b" style={{ borderColor: c.line, background: c.panel }}>
                {openFiles.map((path) => {
                    const active = !showDiff && path === activeFile;
                    return (
                        <div key={path} className="group relative flex shrink-0 items-center border-r pr-1.5 text-[12px]" style={{ borderColor: c.line, background: active ? c.bg : undefined, color: active ? c.text : c.mute }}>
                            <button
                                type="button"
                                onClick={() => {
                                    openFile(path);
                                    setView("file");
                                }}
                                className="flex h-full items-center gap-1.5 pl-2.5 pr-1"
                            >
                                <FileIcon path={path} className="size-3" />
                                {baseName(path)}
                            </button>
                            <button type="button" onClick={() => closeFile(path)} className={`rounded-[4px] p-0.5 hover:bg-white/10 ${active ? "" : "opacity-0 group-hover:opacity-100"}`} aria-label={`Close ${baseName(path)}`}>
                                <X className="size-3" />
                            </button>
                            {active ? <span className="absolute inset-x-0 top-0 h-px" style={{ background: c.violet }} /> : null}
                        </div>
                    );
                })}
                <button type="button" onClick={() => setView("diff")} className="relative flex shrink-0 items-center gap-1.5 border-r px-2.5 text-[12px]" style={{ borderColor: c.line, background: showDiff ? c.bg : undefined, color: showDiff ? c.text : c.mute }}>
                    <FileDiff className="size-3" style={{ color: c.violetText }} />
                    Diff: {baseName(change.path)}
                    {showDiff ? <span className="absolute inset-x-0 top-0 h-px" style={{ background: c.violet }} /> : null}
                </button>
            </div>
            <div className="flex h-7 shrink-0 items-center gap-1 border-b px-2 text-[11.5px]" style={{ borderColor: c.line, color: c.mute }}>
                <button type="button" disabled={!canGoBack} onClick={goBack} className="mr-0.5 flex size-5 items-center justify-center rounded-[4px] hover:bg-white/[0.07] disabled:opacity-30" aria-label="Go back" title="Go back">
                    <ArrowLeft className="size-3" />
                </button>
                <span className="flex min-w-0 items-center gap-0.5 overflow-hidden whitespace-nowrap">
                    {segments.slice(-4).map((segment, index, list) => (
                        <span key={index} className="flex shrink-0 items-center gap-0.5">
                            {index > 0 || segments.length > 4 ? <ChevronRight className="size-3" style={{ color: c.faint }} /> : null}
                            <span style={{ color: index === list.length - 1 ? c.text : c.mute }}>{segment}</span>
                        </span>
                    ))}
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-1.5 pl-2 text-[11px]" style={{ color: c.faint }}>
                    {showDiff ? (
                        <>
                            <Counts added={change.added} removed={change.removed} /> click a line to open it
                        </>
                    ) : (
                        <>
                            <Kbd>{"⌘"}</Kbd> click opens the definition
                        </>
                    )}
                </span>
            </div>
            {showDiff ? (
                <DiffView />
            ) : (
                <div className="min-h-0 flex-1 overflow-auto" style={{ background: c.bg }}>
                    <CodeView path={activeFile ?? change.path} theme={codeTheme} className="font-jetbrains text-[12px] leading-[20px]" gutterWidth={44} padTop={8} />
                </div>
            )}
            <div className="flex h-[22px] shrink-0 items-center gap-3 border-t px-2.5 text-[10.5px]" style={{ borderColor: c.line, color: c.mute, background: c.panel }}>
                <span>{languageOf(showDiff ? change.path : (activeFile ?? ""))}</span>
                <span>Spaces: 4</span>
                <span className="ml-auto flex items-center gap-1.5">
                    <span className="size-[5px] rounded-full" style={{ background: hosts[workspace.host].color }} /> Saved on {hosts[workspace.host].name}
                </span>
            </div>
        </div>
    );
}

function TerminalPanel() {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const host = hosts[terminal.host];
    return (
        <div className="flex h-[30%] min-h-[168px] shrink-0 flex-col border-t" style={{ borderColor: c.line }}>
            <div className="flex h-8 shrink-0 items-center gap-0.5 border-b px-2" style={{ borderColor: c.line, background: c.panel }}>
                <SquareTerminal className="mr-1 size-3.5" style={{ color: c.mute }} />
                {terminals.map((item) => {
                    const active = item.id === terminal.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => setTerminalId(item.id)}
                            className={`flex h-6 items-center gap-1.5 rounded-[5px] px-2 text-[12px] ${active ? "" : "hover:bg-white/[0.04]"}`}
                            style={{ background: active ? c.hover : undefined, color: active ? c.text : c.mute }}
                        >
                            <span className="size-[5px] rounded-full" style={{ background: hosts[item.host].color }} />
                            <span className="font-jetbrains text-[11.5px]">{item.title}</span>
                            <span className="text-[11px]" style={{ color: hosts[item.host].color }}>
                                {hosts[item.host].name}
                            </span>
                        </button>
                    );
                })}
                <button type="button" className="flex size-6 items-center justify-center rounded-[5px] hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-3.5" />
                </button>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-3 py-2 font-jetbrains text-[11.5px] leading-[18px]" style={{ background: c.bg }}>
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className="mt-1 whitespace-pre-wrap break-all first:mt-0">
                            <span style={{ color: host.color }}>{terminalCwd}</span> <span style={{ color: c.violetText }}>{workspace.branch}</span> <span style={{ color: c.faint }}>$</span>{" "}
                            <span style={{ color: c.text }}>{line.text}</span>
                        </div>
                    ) : (
                        <div
                            key={index}
                            className="min-h-[18px] whitespace-pre-wrap break-all"
                            style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.faint : line.kind === "head" ? c.text : c.soft }}
                        >
                            {line.text}
                        </div>
                    ),
                )}
                <div className="mt-1">
                    <span style={{ color: host.color }}>{terminalCwd}</span> <span style={{ color: c.faint }}>$</span> <span className="ide-caret inline-block h-[13px] w-[7px] translate-y-[2px]" style={{ background: c.violet }} />
                </div>
            </div>
        </div>
    );
}

function RightColumn() {
    const { sideTab, setSideTab, openSearch, openFile, activeFile, flash, selectedChange, setSelectedChange } = useIde();
    const [view, setView] = useState<RightView>("file");

    // Any jump to a file (chat link, search hit, diff line, cmd-click) shows the editor, not the diff.
    useEffect(() => {
        setView("file");
    }, [activeFile, flash]);

    const tabs: { id: SideTab; label: string }[] = [
        { id: "files", label: "Files" },
        { id: "changes", label: "Changes" },
        { id: "checks", label: "Checks" },
        { id: "search", label: "Search" },
    ];
    return (
        <section className="flex min-w-0 flex-col border-l" style={{ flex: "46 1 0%", borderColor: c.line }}>
            <div className="flex min-h-0 flex-1">
                <div className="flex w-[248px] shrink-0 flex-col border-r" style={{ borderColor: c.line, background: c.panel }}>
                    <div className="flex h-9 shrink-0 items-center border-b px-2" style={{ borderColor: c.line }}>
                        <div className="flex h-6 w-full items-center rounded-[6px] border p-px" style={{ borderColor: c.line, background: c.bg }}>
                            {tabs.map((tab) => {
                                const active = sideTab === tab.id;
                                return (
                                    <button
                                        key={tab.id}
                                        type="button"
                                        onClick={() => {
                                            if (tab.id === "search") openSearch();
                                            else setSideTab(tab.id);
                                            if (tab.id === "changes") setView("diff");
                                        }}
                                        className="flex h-full flex-1 items-center justify-center gap-1 rounded-[4px] text-[11.5px] font-medium transition-colors"
                                        style={{ background: active ? c.hover : undefined, color: active ? c.text : c.mute }}
                                    >
                                        {tab.label}
                                    </button>
                                );
                            })}
                        </div>
                    </div>
                    {sideTab === "files" ? (
                        <div className="min-h-0 flex-1 overflow-y-auto p-1.5">
                            <Tree
                                nodes={fileTree}
                                depth={0}
                                onOpen={(path) => {
                                    openFile(path);
                                    setView("file");
                                }}
                            />
                        </div>
                    ) : null}
                    {sideTab === "changes" ? (
                        <div className="min-h-0 flex-1 overflow-y-auto p-1.5">
                            <div className="flex h-6 items-center justify-between px-1.5 text-[11px]" style={{ color: c.mute }}>
                                <span>{changes.length} files changed</span>
                                <Counts added={changes.reduce((sum, item) => sum + item.added, 0)} removed={changes.reduce((sum, item) => sum + item.removed, 0)} />
                            </div>
                            {changes.map((item) => {
                                const active = item.path === selectedChange && view === "diff";
                                return (
                                    <button
                                        key={item.path}
                                        type="button"
                                        onClick={() => {
                                            setSelectedChange(item.path);
                                            setView("diff");
                                        }}
                                        className={`flex h-10 w-full flex-col justify-center rounded-[5px] px-1.5 text-left ${active ? "" : "hover:bg-white/[0.04]"}`}
                                        style={{ background: active ? c.violetSoft : undefined }}
                                    >
                                        <span className="flex w-full items-center gap-1.5 text-[12px]">
                                            <span className="font-jetbrains text-[10px] font-medium" style={{ color: c.orange }}>
                                                M
                                            </span>
                                            <span className="truncate font-medium" style={{ color: c.text }}>
                                                {baseName(item.path)}
                                            </span>
                                            <Counts added={item.added} removed={item.removed} className="ml-auto text-[10.5px]" />
                                        </span>
                                        <span className="w-full truncate pl-[15px] text-[10.5px]" style={{ color: c.faint }}>
                                            {dirName(item.path)}
                                        </span>
                                    </button>
                                );
                            })}
                        </div>
                    ) : null}
                    {sideTab === "checks" ? (
                        <div className="min-h-0 flex-1 overflow-y-auto p-1.5">
                            <div className="flex h-6 items-center px-1.5 text-[11px]" style={{ color: c.mute }}>
                                {checks.filter((check) => check.state === "passed").length} of {checks.length} passed, 1 running
                            </div>
                            {checks.map((check) => (
                                <div key={check.name} className="flex h-7 items-center gap-2 rounded-[5px] px-1.5 text-[12px]">
                                    {check.state === "passed" ? (
                                        <CheckCircle2 className="size-3.5" style={{ color: c.add }} />
                                    ) : check.state === "running" ? (
                                        <CircleDashed className="ide-pulse size-3.5" style={{ color: c.violetText }} />
                                    ) : check.state === "failed" ? (
                                        <XCircle className="size-3.5" style={{ color: c.del }} />
                                    ) : (
                                        <CircleSlash className="size-3.5" style={{ color: c.faint }} />
                                    )}
                                    <span className="truncate" style={{ color: check.state === "skipped" ? c.mute : c.text }}>
                                        {check.name}
                                    </span>
                                    <span className="ml-auto shrink-0 font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                        {check.state === "skipped" ? "skipped" : check.duration}
                                    </span>
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {sideTab === "search" ? <SearchList /> : null}
                </div>
                <EditorPane view={view} setView={setView} />
            </div>
            <TerminalPanel />
        </section>
    );
}

// Open workspace ------------------------------------------------------------------

function WorkspaceBar() {
    const { workspace } = useIde();
    const host = hosts[workspace.host];
    const group = statusGroups.find((item) => item.id === workspace.status) ?? statusGroups[0];
    return (
        <div className="flex h-10 shrink-0 items-center gap-3 border-b px-3.5" style={{ borderColor: c.line }}>
            <span className="flex items-center gap-1.5 text-[12px]" style={{ color: c.mute }}>
                <StatusIcon status={workspace.status} /> {group.label}
            </span>
            <ChevronRight className="size-3" style={{ color: c.faint }} />
            <span className="text-[13.5px] font-semibold" style={{ color: c.text }}>
                {workspace.title}
            </span>
            <StateBadge state={workspace.agent} />
            <span className="flex min-w-0 items-center gap-1.5 font-jetbrains text-[11.5px]" style={{ color: c.mute }}>
                <GitBranch className="size-3 shrink-0" />
                <span className="truncate">
                    {workspace.repo}/{workspace.branch}
                </span>
            </span>
            <span className="ml-auto flex shrink-0 items-center gap-2 text-[12px]">
                <Counts added={workspace.added} removed={workspace.removed} className="text-[11.5px]" />
                <span className="flex h-6 items-center gap-1.5 rounded-[6px] border px-2" style={{ borderColor: c.line, color: c.soft }}>
                    <span className="size-[5px] rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
                <button type="button" className="flex h-6 items-center gap-1.5 rounded-[6px] border px-2 font-medium hover:bg-white/[0.05]" style={{ borderColor: c.lineStrong, color: c.text }}>
                    <GitPullRequest className="size-3" /> {workspace.pr ? `Open PR #${workspace.pr}` : "Create PR"}
                </button>
            </span>
        </div>
    );
}

export default function StatusBoard() {
    const [orgId, setOrgId] = useState("all");
    const [boardOpen, setBoardOpen] = useState(true);
    return (
        <div className="flex h-[100dvh] min-w-[1280px] flex-col overflow-hidden font-inter antialiased" style={{ background: c.bg, color: c.text, ["--sb-thumb" as string]: "rgba(255,255,255,0.1)" }}>
            <TitleBar orgId={orgId} setOrgId={setOrgId} boardOpen={boardOpen} setBoardOpen={setBoardOpen} />
            {boardOpen ? <Board orgId={orgId} /> : <BoardStrip orgId={orgId} />}
            <WorkspaceBar />
            <div className="flex min-h-0 flex-1">
                <ChatColumn />
                <RightColumn />
            </div>
        </div>
    );
}
