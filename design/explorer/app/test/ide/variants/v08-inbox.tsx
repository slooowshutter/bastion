"use client";

import {
    ArrowLeft,
    ArrowUp,
    Check,
    CheckCheck,
    ChevronDown,
    ChevronRight,
    ChevronUp,
    CircleDashed,
    CircleSlash,
    Code2,
    CornerDownLeft,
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
    PenSquare,
    Plus,
    Reply,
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
} from "../shared/data";
import { useIde } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 8, "Agent Inbox": workspaces arrive like mail. The ones that need you are on top,
// each with the agent's last line. Answer, mark done, move on. Code slides over the conversation.

const c = {
    bg: "#0e1220",
    list: "#0b0f1b",
    raised: "#161c30",
    hover: "#131a2c",
    deep: "#090c16",
    line: "rgba(150,170,230,0.10)",
    lineStrong: "rgba(150,170,230,0.18)",
    text: "#e8ecf7",
    soft: "#aab3cd",
    mute: "#737d9c",
    faint: "#4c5574",
    accent: "#7c95ff",
    accentSoft: "rgba(124,149,255,0.14)",
    add: "#62d39a",
    del: "#ff7b86",
    amber: "#f3bd5e",
    coral: "#ff9462",
};

const codeTheme: CodeTheme = {
    fg: "#d7dcec",
    comment: "#5d6787",
    keyword: "#9fb0ff",
    string: "#8fdcb4",
    number: "#f3bd5e",
    type: "#6fd0e8",
    fn: "#f0c58a",
    prop: "#d6a8f0",
    punct: "#7f89a8",
    gutter: "#3e4767",
    gutterActive: "#aab3cd",
    activeLine: "rgba(124,149,255,0.07)",
    flash: "rgba(124,149,255,0.32)",
    link: "#9fb0ff",
    hoverBg: "#182036",
    hoverBorder: "rgba(150,170,230,0.22)",
    hoverFg: "#e8ecf7",
};

const stateColor: Record<AgentState, string> = {
    working: c.amber,
    "needs-you": c.coral,
    idle: c.faint,
    unread: c.accent,
    error: c.del,
};

const repoColor: Record<string, string> = {
    fitfight: "#62d39a",
    "voice-agent": "#7c95ff",
    pitlane: "#ff9462",
    blend: "#d6a8f0",
};

type Grouping = "attention" | "status";
type PanelTab = "files" | "changes" | "checks";

const attentionGroups: { id: string; label: string; states: AgentState[] }[] = [
    { id: "needs", label: "Needs you", states: ["needs-you", "error"] },
    { id: "working", label: "Working", states: ["working"] },
    { id: "unread", label: "Unread", states: ["unread"] },
    { id: "idle", label: "Idle", states: ["idle"] },
];

function groupRows(grouping: Grouping, marked: Set<string>): { id: string; label: string; rows: Workspace[] }[] {
    if (grouping === "status") {
        return statusGroups.map((group) => ({
            id: group.id,
            label: group.label,
            rows: workspaces.filter((row) => (group.id === "done" ? row.status === "done" || marked.has(row.id) : row.status === group.id && !marked.has(row.id))),
        }));
    }
    return [
        ...attentionGroups.map((group) => ({ id: group.id, label: group.label, rows: workspaces.filter((row) => group.states.includes(row.agent) && !marked.has(row.id)) })),
        { id: "marked", label: "Marked done", rows: workspaces.filter((row) => marked.has(row.id)) },
    ];
}

function StateBadge({ state }: { state: AgentState }) {
    const color = stateColor[state];
    return (
        <span className="flex h-[18px] shrink-0 items-center gap-1.5 rounded-full px-2 text-[10.5px] font-semibold" style={{ color: state === "idle" ? c.mute : color, background: state === "idle" ? "rgba(150,170,230,0.08)" : `${color}22` }}>
            <span className={`size-[5px] rounded-full ${state === "working" ? "ide-pulse" : ""}`} style={{ background: state === "idle" ? c.mute : color }} />
            {agentStateLabels[state]}
        </span>
    );
}

function RepoMark({ repo, size = 22 }: { repo: string; size?: number }) {
    const color = repoColor[repo] ?? c.accent;
    return (
        <span className="flex shrink-0 items-center justify-center rounded-[7px] font-bold uppercase" style={{ width: size, height: size, fontSize: size * 0.5, color, background: `${color}22`, boxShadow: `inset 0 0 0 1px ${color}44` }} title={repo}>
            {repo[0]}
        </span>
    );
}

function FileIcon({ path, className = "size-3.5" }: { path: string; className?: string }) {
    if (path.endsWith(".json")) return <FileJson className={`shrink-0 ${className}`} style={{ color: c.amber }} />;
    if (path.endsWith(".md")) return <FileText className={`shrink-0 ${className}`} style={{ color: "#6fd0e8" }} />;
    return <FileCode2 className={`shrink-0 ${className}`} style={{ color: c.accent }} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="inline-flex h-[18px] min-w-[18px] items-center justify-center rounded-[5px] px-1 font-dm-sans text-[10.5px] font-semibold" style={{ background: "rgba(150,170,230,0.12)", color: c.soft }}>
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

// Inbox (left) ------------------------------------------------------------------

function InboxRow({ row, marked }: { row: Workspace; marked: boolean }) {
    const { workspace, selectWorkspace } = useIde();
    const selected = row.id === workspace.id;
    const loud = !marked && (row.agent === "needs-you" || row.agent === "unread" || row.agent === "error");
    const host = hosts[row.host];
    return (
        <button
            type="button"
            onClick={() => selectWorkspace(row.id)}
            className={`relative flex w-full gap-3 px-4 py-2.5 text-left transition-colors ${selected ? "" : "hover:bg-[#131a2c]"}`}
            style={{ background: selected ? c.raised : undefined, opacity: marked ? 0.55 : 1 }}
        >
            {selected ? <span className="absolute inset-y-0 left-0 w-[3px]" style={{ background: c.accent }} /> : null}
            <span className="relative mt-0.5">
                <RepoMark repo={row.repo} />
                {loud ? <span className="absolute -left-[11px] top-[8px] size-[6px] rounded-full" style={{ background: stateColor[row.agent] }} /> : null}
            </span>
            <span className="min-w-0 flex-1">
                <span className="flex items-center gap-2">
                    <span className="min-w-0 truncate text-[13.5px]" style={{ color: loud || selected ? c.text : c.soft, fontWeight: loud ? 700 : 500, textDecoration: marked ? "line-through" : undefined }}>
                        {row.title}
                    </span>
                    {marked ? <CheckCheck className="size-3.5 shrink-0" style={{ color: c.add }} /> : <StateBadge state={row.agent} />}
                    <span className="ml-auto shrink-0 text-[11px] font-medium tabular-nums" style={{ color: loud ? c.soft : c.faint }}>
                        {row.updated}
                    </span>
                </span>
                <span className="mt-1 flex items-center gap-2 text-[12px]">
                    <span className="min-w-0 flex-1 truncate" style={{ color: c.mute }}>
                        {row.preview}
                    </span>
                    <span className="flex shrink-0 items-center gap-1 text-[10.5px] font-semibold" style={{ color: row.host === "home" ? c.faint : host.color }}>
                        <span className="size-[5px] rounded-full" style={{ background: host.color }} />
                        {host.short}
                    </span>
                    <Counts added={row.added} removed={row.removed} className="w-[74px] text-right text-[10.5px]" />
                </span>
            </span>
        </button>
    );
}

function InboxList() {
    const { workspace, selectWorkspace } = useIde();
    const [grouping, setGrouping] = useState<Grouping>("attention");
    const [marked, setMarked] = useState<Set<string>>(new Set());
    const groups = groupRows(grouping, marked).filter((group) => group.rows.length);
    const needs = workspaces.filter((row) => (row.agent === "needs-you" || row.agent === "error") && !marked.has(row.id)).length;

    // J and K walk the list in the order it is shown. E marks the open workspace done.
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            const target = event.target as HTMLElement;
            if (event.metaKey || event.ctrlKey || event.altKey || target.tagName === "INPUT" || target.tagName === "TEXTAREA") return;
            const key = event.key.toLowerCase();
            if (key === "j" || key === "k") {
                const order = groupRows(grouping, marked).flatMap((group) => group.rows);
                const next = order[order.findIndex((row) => row.id === workspace.id) + (key === "j" ? 1 : -1)];
                if (next) selectWorkspace(next.id);
            }
            if (key === "e") {
                setMarked((set) => {
                    const copy = new Set(set);
                    if (copy.has(workspace.id)) copy.delete(workspace.id);
                    else copy.add(workspace.id);
                    return copy;
                });
            }
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [grouping, marked, workspace.id, selectWorkspace]);

    return (
        <aside className="flex w-[384px] shrink-0 flex-col border-r" style={{ background: c.list, borderColor: c.line }}>
            <div className="flex h-11 shrink-0 items-center gap-2 px-4">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
                <button type="button" className="ml-auto flex size-7 items-center justify-center rounded-lg hover:bg-white/[0.06]" style={{ color: c.soft }} aria-label="New workspace" title="New workspace">
                    <PenSquare className="size-4" />
                </button>
            </div>
            <div className="flex items-end justify-between px-4 pb-3 pt-1">
                <div>
                    <div className="text-[20px] font-bold leading-6 tracking-[-0.01em]" style={{ color: c.text }}>
                        Inbox
                    </div>
                    <div className="mt-0.5 text-[12px] font-medium" style={{ color: c.mute }}>
                        <span style={{ color: needs ? c.coral : c.mute }}>{needs} need you</span>, {workspaces.length} workspaces
                    </div>
                </div>
                <div className="flex h-7 items-center rounded-lg p-[2px] text-[11.5px] font-semibold" style={{ background: "rgba(150,170,230,0.08)" }} role="group" aria-label="Group by">
                    {(
                        [
                            { id: "attention", label: "Attention" },
                            { id: "status", label: "Status" },
                        ] as const
                    ).map((item) => (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => setGrouping(item.id)}
                            className="h-full rounded-[6px] px-2.5 transition-colors"
                            style={{ background: grouping === item.id ? c.raised : undefined, color: grouping === item.id ? c.text : c.mute, boxShadow: grouping === item.id ? "0 1px 2px rgba(0,0,0,0.4)" : undefined }}
                        >
                            {item.label}
                        </button>
                    ))}
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto border-t" style={{ borderColor: c.line }}>
                {groups.map((group) => (
                    <section key={group.id}>
                        <div className="sticky top-0 z-10 flex h-8 items-center gap-2 px-4 text-[11px] font-bold uppercase tracking-[0.07em]" style={{ background: c.list, color: group.id === "needs" ? c.coral : c.mute }}>
                            {group.label}
                            <span className="tabular-nums" style={{ color: c.faint }}>
                                {group.rows.length}
                            </span>
                        </div>
                        {group.rows.map((row) => (
                            <InboxRow key={row.id} row={row} marked={marked.has(row.id)} />
                        ))}
                    </section>
                ))}
            </div>
            <div className="shrink-0 border-t px-4 py-2.5" style={{ borderColor: c.line }}>
                <div className="flex items-center gap-3 text-[11px] font-medium" style={{ color: c.mute }}>
                    <span className="flex items-center gap-1">
                        <Kbd>J</Kbd>
                        <Kbd>K</Kbd> move
                    </span>
                    <span className="flex items-center gap-1">
                        <Kbd>E</Kbd> mark done
                    </span>
                    <span className="flex items-center gap-1">
                        <Kbd>{"⌘⇧"}F</Kbd> search
                    </span>
                </div>
                <div className="mt-2 flex items-center gap-3 text-[11px] font-medium" style={{ color: c.faint }}>
                    {organizations.map((org) => (
                        <span key={org.id} className="flex items-center gap-1.5" title={org.account}>
                            <span style={{ color: c.mute }}>{org.name}</span>
                            <span className="h-[3px] w-6 overflow-hidden rounded-full" style={{ background: "rgba(150,170,230,0.14)" }}>
                                <span className="block h-full" style={{ width: `${org.usage}%`, background: c.accent }} />
                            </span>
                            <span className="tabular-nums">{org.usage}%</span>
                        </span>
                    ))}
                    <span className="ml-auto flex items-center gap-1.5" style={{ color: c.mute }}>
                        <span className="size-[5px] rounded-full" style={{ background: hosts.home.color }} /> Home Mac online
                    </span>
                </div>
            </div>
        </aside>
    );
}

// Chat (detail) ------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    return (
        <div className="flex h-6 items-center gap-2 text-[12px]">
            <span className="size-1 shrink-0 rounded-full" style={{ background: c.faint }} />
            <span className="shrink-0" style={{ color: c.mute }}>
                {call.kind === "read" ? "Read" : call.kind === "edit" ? "Edited" : call.kind === "search" ? "Searched for" : "Ran"}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate font-jetbrains text-[11.5px] hover:underline" style={{ color: c.accent }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="truncate font-jetbrains text-[11.5px]" style={{ color: c.soft }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 font-jetbrains text-[11px] tabular-nums" style={{ color: c.faint }}>
                {call.kind === "read" ? (
                    `lines ${call.lines}`
                ) : call.kind === "search" ? (
                    `${call.hits} hits`
                ) : call.kind === "edit" ? (
                    <Counts added={call.added} removed={call.removed} />
                ) : (
                    <>
                        <span style={{ color: call.ok ? c.add : c.del }}>{call.result}</span> in {call.seconds}s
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
                className="space-y-2 text-[14.5px] leading-[1.65]"
                codeClassName="rounded-[5px] bg-[#96aae6]/[0.12] px-1.5 py-px font-jetbrains text-[12.5px] text-[#e8ecf7]"
                linkClassName="rounded-[5px] bg-[#7c95ff]/[0.16] px-1.5 py-px font-jetbrains text-[12.5px] text-[#aab9ff] underline decoration-[#7c95ff]/40 underline-offset-[3px] hover:bg-[#7c95ff]/[0.28]"
                boldClassName="font-bold text-white"
                bulletClassName="text-[#4c5574]"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-2 text-[12.5px]" style={{ color: c.mute }}>
                <CircleDashed className="size-3.5 shrink-0" />
                <span className="shrink-0 font-medium">Thought for {block.seconds}s</span>
                <span className="truncate italic" style={{ color: c.faint }}>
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
                <button type="button" onClick={() => toggleTools(id)} className="-ml-2 flex h-7 max-w-full items-center gap-2 rounded-lg px-2 text-left text-[12.5px] font-medium hover:bg-white/[0.05]" style={{ color: c.soft }}>
                    <ChevronRight className={`size-3.5 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} />
                    <span className="shrink-0">{block.summary}</span>
                    {only && only.kind === "bash" ? (
                        <span className="flex shrink-0 items-center gap-1" style={{ color: only.ok ? c.add : c.del }}>
                            <Check className="size-3.5" /> {only.result}
                        </span>
                    ) : null}
                    {!open && !only ? (
                        <span className="truncate font-jetbrains text-[11px] font-normal" style={{ color: c.faint }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join(", ")}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="ml-[7px] mt-1 border-l pl-4" style={{ borderColor: c.lineStrong }}>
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
        <div className="overflow-hidden rounded-[14px] border" style={{ borderColor: pending ? "rgba(255,148,98,0.45)" : c.line, background: c.raised }}>
            <div className="flex items-center gap-2.5 px-4 pt-3.5">
                <span className="flex size-7 items-center justify-center rounded-lg" style={{ background: pending ? "rgba(255,148,98,0.16)" : "rgba(150,170,230,0.10)" }}>
                    <SquareTerminal className="size-4" style={{ color: pending ? c.coral : c.mute }} />
                </span>
                <div>
                    <div className="text-[13.5px] font-bold" style={{ color: c.text }}>
                        {block.title}
                    </div>
                    <div className="flex items-center gap-1.5 text-[11.5px] font-medium" style={{ color: c.mute }}>
                        on <span className="size-[5px] rounded-full" style={{ background: host.color }} />
                        <span style={{ color: c.soft }}>{host.name}</span>
                    </div>
                </div>
            </div>
            <div className="mx-4 mt-3 rounded-lg px-3 py-2 font-jetbrains text-[12.5px]" style={{ background: c.deep, color: c.text }}>
                <span style={{ color: c.faint }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="flex items-center gap-2 px-4 py-3.5">
                    <button type="button" onClick={() => answerApproval("allowed")} className="flex h-8 items-center gap-2 rounded-lg px-3.5 text-[12.5px] font-bold text-[#0b0f1b] hover:brightness-110" style={{ background: c.accent }}>
                        Allow <CornerDownLeft className="size-3 opacity-70" />
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="h-8 rounded-lg px-3.5 text-[12.5px] font-semibold hover:bg-white/[0.1]" style={{ background: "rgba(150,170,230,0.12)", color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="flex h-8 items-center gap-2 rounded-lg px-3 text-[12.5px] font-semibold hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        Deny <Kbd>esc</Kbd>
                    </button>
                </div>
            ) : (
                <div className="flex items-center gap-2 px-4 py-3.5 text-[12.5px] font-semibold" style={{ color: approval === "denied" ? c.del : c.add }}>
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
            <div className="mx-auto max-w-[740px] space-y-6 px-8 pb-6 pt-6">
                {chat.messages.length === 0 ? (
                    <div className="pt-20 text-center text-[13.5px]" style={{ color: c.mute }}>
                        New chat in {terminalCwd}. Ask for a change.
                    </div>
                ) : null}
                {chat.messages.map((message) =>
                    message.role === "user" ? (
                        <div key={message.id} className="rounded-[14px] border-l-[3px] px-4 py-3" style={{ background: c.raised, borderColor: c.accent }}>
                            <div className="flex items-center gap-2 text-[11.5px] font-semibold" style={{ color: c.mute }}>
                                <span style={{ color: c.accent }}>You</span>
                                <span className="tabular-nums">{message.time}</span>
                            </div>
                            <div className="mt-1 text-[14.5px] leading-[1.6]" style={{ color: c.text }}>
                                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} /> : null))}
                            </div>
                        </div>
                    ) : (
                        <div key={message.id} className="space-y-3 px-1" style={{ color: "#dfe4f3" }}>
                            <div className="flex items-center gap-2 text-[11.5px] font-semibold" style={{ color: c.mute }}>
                                <span style={{ color: c.soft }}>{chat.model}</span>
                                <span className="tabular-nums">{message.time}</span>
                                {message.seconds ? <span className="tabular-nums">worked {message.seconds}s</span> : null}
                            </div>
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                        </div>
                    ),
                )}
                {chat.state === "working" ? (
                    <div className="flex items-center gap-2.5 px-1 text-[13px] font-semibold" style={{ color: c.soft }}>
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
        <div className="shrink-0 px-8 pb-4">
            <div className="mx-auto max-w-[740px] rounded-[14px] border transition-colors focus-within:border-[#7c95ff]/60" style={{ borderColor: c.lineStrong, background: c.raised }}>
                <textarea
                    id="v08-composer"
                    value={draft}
                    onChange={(event) => setDraft(event.target.value)}
                    onKeyDown={(event) => {
                        if (event.key === "Enter" && !event.shiftKey) {
                            event.preventDefault();
                            send();
                        }
                    }}
                    rows={2}
                    placeholder="Reply to the agent, @ for files, / for skills"
                    className="block w-full resize-none bg-transparent px-4 pt-3 text-[14.5px] leading-[1.55] outline-none placeholder:text-[#5b6585]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex items-center gap-1 px-2.5 pb-2.5 pt-0.5 text-[12.5px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex h-7 items-center gap-1.5 rounded-lg px-2 font-bold hover:bg-white/[0.06]" style={{ color: c.text }} aria-label="Choose model">
                        {model.name}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex h-7 items-center gap-1.5 rounded-lg px-2 font-medium hover:bg-white/[0.06]" style={{ color: c.soft }} aria-label="Choose effort">
                        {effort}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <span className="mx-1 h-4 w-px" style={{ background: c.line }} />
                    <button type="button" className="flex size-7 items-center justify-center rounded-lg hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Attach">
                        <Paperclip className="size-4" />
                    </button>
                    <button type="button" className="flex size-7 items-center justify-center rounded-lg hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Dictate">
                        <Mic className="size-4" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11.5px] font-medium" style={{ color: c.mute }}>
                        <span className="size-[5px] rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                    </span>
                    <button type="button" onClick={send} className="ml-2 flex h-7 items-center gap-1.5 rounded-lg px-2.5 text-[12px] font-bold transition-colors" style={{ background: draft.trim() ? c.accent : "rgba(150,170,230,0.12)", color: draft.trim() ? "#0b0f1b" : c.mute }} aria-label="Send">
                        Send <ArrowUp className="size-3.5" />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+8px)] left-2 z-30 w-[320px] overflow-hidden rounded-[14px] border shadow-[0_24px_60px_rgba(0,0,0,0.6)]" style={{ background: "#1a2138", borderColor: c.lineStrong }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                                <div key={agent} className={`p-1.5 ${index > 0 ? "border-t" : ""}`} style={{ borderColor: c.line }}>
                                    <div className="px-2.5 pb-1 pt-1.5 text-[10.5px] font-bold uppercase tracking-[0.07em]" style={{ color: c.mute }}>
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
                                                    className={`flex h-9 w-full items-center gap-2.5 rounded-lg px-2.5 text-left ${on ? "" : "hover:bg-white/[0.06]"}`}
                                                    style={{ background: on ? c.accentSoft : undefined }}
                                                >
                                                    <span className="text-[13px] font-semibold" style={{ color: c.text }}>
                                                        {item.name}
                                                    </span>
                                                    <span className="truncate text-[11.5px]" style={{ color: c.mute }}>
                                                        {item.note}
                                                    </span>
                                                    {on ? <Check className="ml-auto size-4 shrink-0" style={{ color: c.accent }} /> : null}
                                                </button>
                                            );
                                        })}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+8px)] left-[92px] z-30 w-[180px] rounded-[14px] border p-1.5 shadow-[0_24px_60px_rgba(0,0,0,0.6)]" style={{ background: "#1a2138", borderColor: c.lineStrong }}>
                            <div className="px-2.5 pb-1 pt-1.5 text-[10.5px] font-bold uppercase tracking-[0.07em]" style={{ color: c.mute }}>
                                Effort
                            </div>
                            {efforts.map((item) => {
                                const on = item === effort;
                                return (
                                    <button
                                        key={item}
                                        type="button"
                                        onClick={() => {
                                            setEffort(item);
                                            setMenu(null);
                                        }}
                                        className={`flex h-8 w-full items-center justify-between rounded-lg px-2.5 text-left text-[13px] font-semibold ${on ? "" : "hover:bg-white/[0.06]"}`}
                                        style={{ background: on ? c.accentSoft : undefined, color: c.text }}
                                    >
                                        {item}
                                        {on ? <Check className="size-4" style={{ color: c.accent }} /> : null}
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

function TerminalDrawer() {
    const { terminalId, setTerminalId, workspace } = useIde();
    const [open, setOpen] = useState(true);
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const host = hosts[terminal.host];
    const last = terminal.lines[terminal.lines.length - 1];
    return (
        <div className={`flex shrink-0 flex-col border-t ${open ? "h-[218px]" : ""}`} style={{ borderColor: c.line, background: c.deep }}>
            <div className="flex h-9 shrink-0 items-center gap-1 px-3">
                <button type="button" onClick={() => setOpen(!open)} className="flex h-7 items-center gap-2 rounded-lg pl-1.5 pr-2 text-[12px] font-bold hover:bg-white/[0.06]" style={{ color: c.soft }} aria-expanded={open} aria-label={open ? "Hide terminal" : "Show terminal"}>
                    {open ? <ChevronDown className="size-3.5" /> : <ChevronUp className="size-3.5" />}
                    Terminal
                </button>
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
                            className={`flex h-7 items-center gap-1.5 rounded-lg px-2.5 text-[12px] ${active ? "" : "hover:bg-white/[0.05]"}`}
                            style={{ background: active ? c.raised : undefined, color: active ? c.text : c.mute }}
                        >
                            <span className="size-[6px] rounded-full" style={{ background: hosts[item.host].color }} />
                            <span className="font-jetbrains text-[11.5px] font-medium">{item.title}</span>
                            <span className="text-[11px] font-medium" style={{ color: hosts[item.host].color }}>
                                {hosts[item.host].name}
                            </span>
                        </button>
                    );
                })}
                <button type="button" className="flex size-7 items-center justify-center rounded-lg hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-3.5" />
                </button>
                {!open ? (
                    <span className="ml-2 min-w-0 truncate font-jetbrains text-[11.5px]" style={{ color: last.kind === "err" ? c.del : c.faint }}>
                        {last.text}
                    </span>
                ) : null}
            </div>
            {open ? (
                <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-3 font-jetbrains text-[12px] leading-[19px]">
                    {terminal.lines.map((line, index) =>
                        line.kind === "prompt" ? (
                            <div key={index} className="mt-1 whitespace-pre-wrap break-all first:mt-0">
                                <span style={{ color: host.color }}>{host.short.toLowerCase()}</span>
                                <span style={{ color: c.faint }}>:</span>
                                <span style={{ color: c.accent }}>{terminalCwd}</span>
                                <span style={{ color: c.faint }}> ({workspace.branch}) $ </span>
                                <span style={{ color: c.text }}>{line.text}</span>
                            </div>
                        ) : (
                            <div key={index} className="min-h-[19px] whitespace-pre-wrap break-all" style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.faint : line.kind === "head" ? c.text : c.soft }}>
                                {line.text}
                            </div>
                        ),
                    )}
                    <div className="mt-1">
                        <span style={{ color: host.color }}>{host.short.toLowerCase()}</span>
                        <span style={{ color: c.faint }}>:</span>
                        <span style={{ color: c.accent }}>{terminalCwd}</span>
                        <span style={{ color: c.faint }}> $ </span>
                        <span className="ide-caret inline-block h-[14px] w-[7px] translate-y-[2px]" style={{ background: c.accent }} />
                    </div>
                </div>
            ) : null}
        </div>
    );
}

// Code slide-over -----------------------------------------------------------------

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
                            className={`flex h-[26px] w-full items-center gap-1.5 rounded-md pr-2 text-left text-[12.5px] ${active ? "" : "hover:bg-white/[0.05]"}`}
                            style={{ paddingLeft: 6 + depth * 10, background: active ? c.accentSoft : undefined, color: active ? c.text : node.mark ? c.amber : c.soft }}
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
                                <span className="ml-auto font-jetbrains text-[10px] font-bold" style={{ color: c.amber }}>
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

function CodePanel() {
    const { center, setCenter, sideTab, setSideTab, openFiles, activeFile, openFile, closeFile, canGoBack, goBack, flash, selectedChange, setSelectedChange, workspace } = useIde();
    const [diff, setDiff] = useState(false);
    const open = center === "code";
    const tab: PanelTab = sideTab === "search" ? "files" : sideTab;
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    const showDiff = diff || !activeFile;
    const shownPath = showDiff ? change.path : (activeFile ?? change.path);
    const segments = shownPath.split("/");

    // Any jump to a file shows the editor, not the diff.
    useEffect(() => {
        setDiff(false);
    }, [activeFile, flash]);

    const tabs: { id: PanelTab; label: string; count?: number }[] = [
        { id: "files", label: "Files" },
        { id: "changes", label: "Changes", count: changes.length },
        { id: "checks", label: "Checks" },
    ];
    return (
        <>
            <button
                type="button"
                aria-label="Close code"
                tabIndex={open ? 0 : -1}
                onClick={() => setCenter("chat")}
                className={`absolute inset-0 z-20 cursor-default transition-opacity duration-200 ${open ? "opacity-100" : "pointer-events-none opacity-0"}`}
                style={{ background: "rgba(5,7,14,0.55)" }}
            />
            <section
                aria-hidden={!open}
                className={`absolute inset-y-0 right-0 z-20 flex w-[64%] min-w-[660px] flex-col border-l transition-transform duration-200 ease-out ${open ? "translate-x-0" : "pointer-events-none translate-x-full"}`}
                style={{ background: c.bg, borderColor: c.lineStrong, boxShadow: open ? "-28px 0 60px rgba(0,0,0,0.5)" : undefined }}
            >
                <header className="flex h-[52px] shrink-0 items-center gap-2 border-b px-3" style={{ borderColor: c.line }}>
                    <button type="button" onClick={() => setCenter("chat")} className="flex h-8 items-center gap-2 rounded-lg px-2 text-[12.5px] font-semibold hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        <X className="size-4" /> Close <Kbd>esc</Kbd>
                    </button>
                    <span className="mx-1 h-4 w-px" style={{ background: c.line }} />
                    <Code2 className="size-4" style={{ color: c.accent }} />
                    <span className="text-[13.5px] font-bold" style={{ color: c.text }}>
                        Code
                    </span>
                    <span className="truncate font-jetbrains text-[11.5px]" style={{ color: c.mute }}>
                        {workspace.branch}
                    </span>
                    <span className="ml-auto flex shrink-0 items-center gap-1.5 text-[11.5px] font-medium" style={{ color: c.mute }}>
                        <Kbd>{"⌘"}</Kbd> click a name to open its definition
                    </span>
                </header>
                <div className="flex min-h-0 flex-1">
                    <div className="flex w-[228px] shrink-0 flex-col border-r" style={{ borderColor: c.line, background: c.list }}>
                        <div className="flex h-10 shrink-0 items-center gap-0.5 px-2">
                            {tabs.map((item) => {
                                const active = tab === item.id;
                                return (
                                    <button
                                        key={item.id}
                                        type="button"
                                        onClick={() => {
                                            setSideTab(item.id);
                                            if (item.id === "changes") setDiff(true);
                                        }}
                                        className={`flex h-7 items-center gap-1.5 rounded-lg px-2.5 text-[12px] font-semibold ${active ? "" : "hover:bg-white/[0.05]"}`}
                                        style={{ background: active ? c.raised : undefined, color: active ? c.text : c.mute }}
                                    >
                                        {item.label}
                                        {item.count ? (
                                            <span className="tabular-nums" style={{ color: active ? c.accent : c.faint }}>
                                                {item.count}
                                            </span>
                                        ) : null}
                                    </button>
                                );
                            })}
                        </div>
                        <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-2">
                            {tab === "files" ? (
                                <Tree
                                    nodes={fileTree}
                                    depth={0}
                                    onOpen={(path) => {
                                        openFile(path);
                                        setDiff(false);
                                    }}
                                />
                            ) : null}
                            {tab === "changes"
                                ? changes.map((item) => {
                                      const active = showDiff && item.path === change.path;
                                      return (
                                          <button
                                              key={item.path}
                                              type="button"
                                              onClick={() => {
                                                  setSelectedChange(item.path);
                                                  setDiff(true);
                                              }}
                                              className={`mb-px flex w-full flex-col gap-0.5 rounded-md px-2 py-1.5 text-left ${active ? "" : "hover:bg-white/[0.05]"}`}
                                              style={{ background: active ? c.accentSoft : undefined }}
                                          >
                                              <span className="flex w-full items-center gap-1.5 text-[12.5px]">
                                                  <FileIcon path={item.path} />
                                                  <span className="truncate font-semibold" style={{ color: c.text }}>
                                                      {baseName(item.path)}
                                                  </span>
                                                  <Counts added={item.added} removed={item.removed} className="ml-auto text-[10.5px]" />
                                              </span>
                                              <span className="w-full truncate pl-5 text-[10.5px]" style={{ color: c.faint }}>
                                                  {dirName(item.path)}
                                              </span>
                                          </button>
                                      );
                                  })
                                : null}
                            {tab === "checks"
                                ? checks.map((check) => (
                                      <div key={check.name} className="flex h-8 items-center gap-2 rounded-md px-2 text-[12.5px] font-medium">
                                          {check.state === "passed" ? (
                                              <Check className="size-3.5 shrink-0" style={{ color: c.add }} />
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
                                          <span className="ml-auto shrink-0 font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                              {check.state === "skipped" ? "skipped" : check.duration}
                                          </span>
                                      </div>
                                  ))
                                : null}
                        </div>
                    </div>
                    <div className="flex min-w-0 flex-1 flex-col">
                        <div className="flex h-10 shrink-0 items-center gap-1 overflow-x-auto px-2">
                            {openFiles.map((path) => {
                                const active = !showDiff && path === activeFile;
                                return (
                                    <div key={path} className={`group flex h-7 shrink-0 items-center rounded-lg pr-1 text-[12px] ${active ? "" : "hover:bg-white/[0.05]"}`} style={{ background: active ? c.raised : undefined, color: active ? c.text : c.mute }}>
                                        <button
                                            type="button"
                                            onClick={() => {
                                                openFile(path);
                                                setDiff(false);
                                            }}
                                            className="flex h-full items-center gap-1.5 pl-2.5 pr-1"
                                        >
                                            <FileIcon path={path} className="size-3" />
                                            <span className="font-jetbrains text-[11.5px]">{baseName(path)}</span>
                                        </button>
                                        <button type="button" onClick={() => closeFile(path)} className={`rounded p-0.5 hover:bg-white/10 ${active ? "" : "opacity-0 group-hover:opacity-100"}`} aria-label={`Close ${baseName(path)}`}>
                                            <X className="size-3" />
                                        </button>
                                    </div>
                                );
                            })}
                            <button type="button" onClick={() => setDiff(true)} className={`flex h-7 shrink-0 items-center gap-1.5 rounded-lg px-2.5 text-[12px] ${showDiff ? "" : "hover:bg-white/[0.05]"}`} style={{ background: showDiff ? c.raised : undefined, color: showDiff ? c.text : c.mute }}>
                                <FileDiff className="size-3" style={{ color: c.amber }} />
                                Diff
                            </button>
                        </div>
                        <div className="flex h-8 shrink-0 items-center gap-1 border-y px-2 text-[11.5px] font-medium" style={{ borderColor: c.line, color: c.mute }}>
                            <button type="button" disabled={!canGoBack} onClick={goBack} className="mr-1 flex size-6 items-center justify-center rounded-md hover:bg-white/[0.07] disabled:opacity-30" aria-label="Go back" title="Go back">
                                <ArrowLeft className="size-3.5" />
                            </button>
                            <span className="flex min-w-0 items-center gap-0.5 overflow-hidden whitespace-nowrap">
                                {segments.slice(-4).map((segment, index, list) => (
                                    <span key={index} className="flex shrink-0 items-center gap-0.5">
                                        {index > 0 || segments.length > 4 ? <ChevronRight className="size-3" style={{ color: c.faint }} /> : null}
                                        <span style={{ color: index === list.length - 1 ? c.text : c.mute }}>{segment}</span>
                                    </span>
                                ))}
                            </span>
                            <span className="ml-auto flex shrink-0 items-center gap-2 pl-2" style={{ color: c.faint }}>
                                {showDiff ? (
                                    <>
                                        <Counts added={change.added} removed={change.removed} className="text-[11px]" /> click a line to open it
                                    </>
                                ) : (
                                    languageOf(shownPath)
                                )}
                            </span>
                        </div>
                        {showDiff ? (
                            <div className="min-h-0 flex-1 overflow-auto font-jetbrains text-[12px] leading-[20px]">
                                <div className="min-w-max pb-10 pt-1">
                                    {change.diff.map((line, index) =>
                                        line.kind === "hunk" ? (
                                            <div key={index} className="whitespace-pre px-3 py-1 text-[11px]" style={{ color: c.accent, background: "rgba(124,149,255,0.07)" }}>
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
                                                    background: line.kind === "add" ? "rgba(98,211,154,0.10)" : line.kind === "del" ? "rgba(255,123,134,0.10)" : undefined,
                                                    color: line.kind === "add" ? "#c4efd8" : line.kind === "del" ? "#ffc4c9" : c.soft,
                                                }}
                                            >
                                                <span className="w-10 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                                    {line.newLine ?? line.oldLine}
                                                </span>
                                                <span className="w-4 shrink-0 select-none" style={{ color: line.kind === "add" ? c.add : line.kind === "del" ? c.del : c.faint }}>
                                                    {line.kind === "add" ? "+" : line.kind === "del" ? "-" : " "}
                                                </span>
                                                <span className="pr-6">{line.text}</span>
                                            </button>
                                        ),
                                    )}
                                </div>
                            </div>
                        ) : (
                            <div className="min-h-0 flex-1 overflow-auto">
                                <CodeView path={shownPath} theme={codeTheme} className="font-jetbrains text-[12.5px] leading-[21px]" gutterWidth={48} padTop={10} />
                            </div>
                        )}
                        <div className="flex h-7 shrink-0 items-center gap-4 border-t px-3 text-[11px] font-medium" style={{ borderColor: c.line, color: c.mute }}>
                            <span>{languageOf(shownPath)}</span>
                            <span>Spaces: 4</span>
                            <span>UTF-8</span>
                            <span className="ml-auto flex items-center gap-1.5">
                                <span className="size-[5px] rounded-full" style={{ background: hosts[workspace.host].color }} /> Saved on {hosts[workspace.host].name}
                            </span>
                        </div>
                    </div>
                </div>
            </section>
        </>
    );
}

// Search overlay --------------------------------------------------------------------

function SearchOverlay() {
    const { searchOpen, closeSearch, query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    if (!searchOpen) return null;
    return (
        <div className="fixed inset-0 z-40 flex justify-center pt-[11vh]" style={{ background: "rgba(5,7,14,0.6)" }} onClick={closeSearch}>
            <div
                role="dialog"
                aria-label="Search in all files"
                onClick={(event) => event.stopPropagation()}
                className="flex h-fit max-h-[70vh] w-[720px] flex-col overflow-hidden rounded-[16px] border shadow-[0_40px_100px_rgba(0,0,0,0.7)]"
                style={{ background: "#141a2d", borderColor: c.lineStrong }}
            >
                <div className="flex h-14 shrink-0 items-center gap-3 border-b px-5" style={{ borderColor: c.line }}>
                    <Search className="size-[18px] shrink-0" style={{ color: c.accent }} />
                    <input
                        ref={inputRef}
                        autoFocus
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-jetbrains text-[15px] outline-none placeholder:text-[#4c5574]"
                        style={{ color: c.text }}
                    />
                    <span className="shrink-0 text-[12px] font-medium tabular-nums" style={{ color: c.mute }}>
                        {resultCount} results in {results.length} files
                    </span>
                </div>
                <div className="min-h-0 flex-1 overflow-y-auto p-2">
                    {results.length === 0 ? (
                        <div className="px-3 py-8 text-center text-[13px]" style={{ color: c.mute }}>
                            {query.trim().length < 2 ? "Type 2 letters or more to search every file." : "No file contains this text."}
                        </div>
                    ) : null}
                    {results.map((file) => (
                        <div key={file.path} className="mb-1.5">
                            <div className="flex h-8 items-center gap-2 px-3 text-[12.5px]">
                                <FileIcon path={file.path} />
                                <span className="font-bold" style={{ color: c.text }}>
                                    {baseName(file.path)}
                                </span>
                                <span className="truncate text-[11.5px]" style={{ color: c.faint }}>
                                    {dirName(file.path)}
                                </span>
                                <span className="ml-auto rounded-full px-1.5 text-[10.5px] font-semibold tabular-nums" style={{ background: "rgba(150,170,230,0.12)", color: c.soft }}>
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
                                    className="flex h-[30px] w-full items-center gap-3 rounded-lg pl-9 pr-3 text-left hover:bg-[#7c95ff]/[0.12]"
                                >
                                    <span className="w-6 shrink-0 text-right font-jetbrains text-[11px] tabular-nums" style={{ color: c.faint }}>
                                        {match.line}
                                    </span>
                                    <span className="truncate font-jetbrains text-[12.5px]" style={{ color: c.soft }}>
                                        <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-[#f3bd5e]/25 text-[#ffdc9c]" />
                                    </span>
                                </button>
                            ))}
                        </div>
                    ))}
                </div>
                <div className="flex h-10 shrink-0 items-center gap-4 border-t px-5 text-[11.5px] font-medium" style={{ borderColor: c.line, color: c.mute }}>
                    <span className="flex items-center gap-1.5">
                        <Kbd>{"↵"}</Kbd> open in the editor
                    </span>
                    <span className="flex items-center gap-1.5">
                        <Kbd>esc</Kbd> close
                    </span>
                    <span className="ml-auto flex items-center gap-1.5">
                        <Kbd>{"⌘⇧"}F</Kbd> search every file
                    </span>
                </div>
            </div>
        </div>
    );
}

// Detail (right) ----------------------------------------------------------------------

function Detail() {
    const { workspace, chats, chat, selectChat, newChat, approval, answerApproval, center, setCenter, activeFile, openSearch } = useIde();
    const host = hosts[workspace.host];
    const canApprove = approval === "pending" && chat.messages.some((message) => message.blocks.some((block) => block.type === "approval"));
    return (
        <main className="relative flex min-w-0 flex-1 flex-col overflow-hidden" style={{ background: c.bg }}>
            <header className="flex h-[60px] shrink-0 items-center gap-3 border-b px-6" style={{ borderColor: c.line }}>
                <RepoMark repo={workspace.repo} size={28} />
                <div className="min-w-0">
                    <div className="flex items-center gap-2">
                        <span className="truncate text-[15.5px] font-bold tracking-[-0.01em]" style={{ color: c.text }}>
                            {workspace.title}
                        </span>
                        <StateBadge state={workspace.agent} />
                    </div>
                    <div className="mt-0.5 flex items-center gap-2 text-[11.5px] font-medium" style={{ color: c.mute }}>
                        <span className="flex min-w-0 items-center gap-1 font-jetbrains text-[11px]">
                            <GitBranch className="size-3 shrink-0" />
                            <span className="truncate">{workspace.branch}</span>
                        </span>
                        <span className="flex shrink-0 items-center gap-1.5">
                            <span className="size-[5px] rounded-full" style={{ background: host.color }} /> {host.name}
                        </span>
                        <Counts added={workspace.added} removed={workspace.removed} className="text-[11px]" />
                    </div>
                </div>
                <div className="ml-auto flex shrink-0 items-center gap-1.5 text-[12.5px] font-semibold">
                    <button
                        type="button"
                        disabled={!canApprove}
                        onClick={() => answerApproval("allowed")}
                        className="flex h-8 items-center gap-1.5 rounded-lg px-3 font-bold transition-colors enabled:hover:brightness-110 disabled:opacity-40"
                        style={{ background: canApprove ? c.accent : "rgba(150,170,230,0.12)", color: canApprove ? "#0b0f1b" : c.soft }}
                    >
                        <Check className="size-3.5" /> Approve
                    </button>
                    <button type="button" onClick={() => document.querySelector<HTMLTextAreaElement>("#v08-composer")?.focus()} className="flex h-8 items-center gap-1.5 rounded-lg px-3 hover:bg-white/[0.1]" style={{ background: "rgba(150,170,230,0.10)", color: c.text }}>
                        <Reply className="size-3.5" /> Reply
                    </button>
                    <button type="button" className="flex h-8 items-center gap-1.5 rounded-lg px-3 hover:bg-white/[0.1]" style={{ background: "rgba(150,170,230,0.10)", color: c.text }}>
                        <GitPullRequest className="size-3.5" /> {workspace.pr ? `Open PR #${workspace.pr}` : "Open PR"}
                    </button>
                    <span className="mx-1 h-5 w-px" style={{ background: c.line }} />
                    <button type="button" onClick={() => setCenter(center === "code" ? "chat" : "code")} className="flex h-8 items-center gap-1.5 rounded-lg px-2.5 hover:bg-white/[0.06]" style={{ color: c.soft }} title={activeFile ?? "Code"}>
                        <Code2 className="size-4" /> Code
                    </button>
                    <button type="button" onClick={openSearch} className="flex size-8 items-center justify-center rounded-lg hover:bg-white/[0.06]" style={{ color: c.soft }} aria-label="Search in all files" title="Search in all files">
                        <Search className="size-4" />
                    </button>
                </div>
            </header>
            <div className="flex h-10 shrink-0 items-center gap-1 border-b px-5" style={{ borderColor: c.line }}>
                {chats.map((item) => {
                    const active = item.id === chat.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => selectChat(item.id)}
                            className={`flex h-7 items-center gap-2 rounded-lg px-2.5 text-[12.5px] transition-colors ${active ? "" : "hover:bg-white/[0.05]"}`}
                            style={{ background: active ? c.raised : undefined, color: active ? c.text : c.mute }}
                        >
                            {item.state !== "idle" ? <span className={`size-[6px] rounded-full ${item.state === "working" ? "ide-pulse" : ""}`} style={{ background: stateColor[item.state] }} title={agentStateLabels[item.state]} /> : null}
                            <span className="max-w-[170px] truncate font-semibold">{item.title}</span>
                            <span className="text-[11px] font-medium" style={{ color: c.faint }}>
                                {item.model}
                            </span>
                        </button>
                    );
                })}
                <button type="button" onClick={newChat} className="flex size-7 items-center justify-center rounded-lg hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New chat">
                    <Plus className="size-4" />
                </button>
            </div>
            <ChatView />
            <Composer />
            <TerminalDrawer />
            <CodePanel />
        </main>
    );
}

export default function Inbox() {
    const { searchOpen, center, setCenter } = useIde();

    // Escape closes the search first, then the code panel.
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape" && !searchOpen && center === "code") setCenter("chat");
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [searchOpen, center, setCenter]);

    return (
        <div className="flex h-[100dvh] min-w-[1240px] overflow-hidden font-dm-sans antialiased" style={{ background: c.bg, color: c.text, ["--sb-thumb" as string]: "rgba(150,170,230,0.18)" }}>
            <InboxList />
            <Detail />
            <SearchOverlay />
        </div>
    );
}
