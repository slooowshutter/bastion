"use client";

import {
    ArrowLeft,
    ArrowRight,
    ArrowUp,
    Bot,
    Check,
    ChevronDown,
    ChevronRight,
    ChevronUp,
    CircleDashed,
    CircleSlash,
    FileCode2,
    FileJson,
    FileText,
    Folder,
    FolderOpen,
    GitBranch,
    GitMerge,
    GitPullRequest,
    MessageSquare,
    Mic,
    PanelLeft,
    Paperclip,
    Plus,
    Search,
    Settings,
    SquareTerminal,
    TerminalSquare,
    X,
    XCircle,
} from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { languageOf } from "../shared/code";
import {
    agentStateLabels,
    changes,
    chats as seedChats,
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
    type Change,
    type ChatBlock,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import { useIde, type SideTab } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 17, "Review Desk": the workspace is a pull request. Every change is stacked in the middle,
// and what the agents said sits on the lines it is about. The chat is the reviewer on the right.

const c = {
    bg: "#141414",
    panel: "#191919",
    raised: "#1f1f1f",
    hover: "#262626",
    sunk: "#0f0f0f",
    line: "rgba(255,255,255,0.09)",
    lineSoft: "rgba(255,255,255,0.055)",
    text: "#ededed",
    soft: "#b8b8b8",
    mute: "#858585",
    faint: "#5a5a5a",
    green: "#3fb950",
    greenBg: "rgba(63,185,80,0.13)",
    greenGutter: "rgba(63,185,80,0.22)",
    red: "#f85149",
    redBg: "rgba(248,81,73,0.12)",
    redGutter: "rgba(248,81,73,0.22)",
    violet: "#a78bfa",
    violetBg: "rgba(167,139,250,0.10)",
    violetLine: "rgba(167,139,250,0.38)",
    amber: "#d9a43a",
    blue: "#6ea8fe",
};

const codeTheme: CodeTheme = {
    fg: "#dcdcdc",
    comment: "#6e6e6e",
    keyword: "#c4a7ff",
    string: "#9dd6a5",
    number: "#e6b673",
    type: "#8cc4f0",
    fn: "#ededed",
    prop: "#c9c9c9",
    punct: "#8a8a8a",
    gutter: "#4a4a4a",
    gutterActive: "#c4c4c4",
    activeLine: "rgba(255,255,255,0.04)",
    flash: "rgba(167,139,250,0.28)",
    link: "#a78bfa",
    hoverBg: "#1f1f1f",
    hoverBorder: "rgba(255,255,255,0.14)",
    hoverFg: "#ededed",
};

const stateColor: Record<AgentState, string> = {
    working: c.green,
    "needs-you": c.violet,
    idle: c.faint,
    unread: c.blue,
    error: c.red,
};

// Inline comments come straight from what the two chats said, pinned to the line each one is about.
type Comment = { chatId: string; author: string; time: string; label: string; text: string };

function said(chatIndex: number, messageIndex: number, blockIndex: number, bullet?: number): Comment {
    const chat = seedChats[chatIndex];
    const message = chat.messages[messageIndex];
    const block = message.blocks[blockIndex];
    const whole = block.type === "text" ? block.text : "";
    const text = bullet === undefined ? whole : (whole.split("\n")[bullet] ?? "").replace(/^- /, "");
    return { chatId: chat.id, author: chat.model, time: message.time, label: chat.title, text };
}

const threads: Record<string, Comment[]> = {
    "web/lib/scoring/score-fight.ts:16": [said(0, 1, 2)],
    "web/lib/scoring/score-fight.ts:40": [said(0, 1, 3, 0)],
    "web/lib/scoring/score-fight.test.ts:8": [said(0, 1, 3, 2)],
    "web/app/api/v1/fights/[id]/standings/route.ts:19": [said(0, 1, 3, 1), said(1, 1, 2, 0)],
};
const outsideDiff: Comment[] = [said(1, 1, 2, 1)];
const threadCount = Object.keys(threads).length + 1;
const commentCount = Object.values(threads).reduce((sum, list) => sum + list.length, 0) + outsideDiff.length;

function StateDot({ state, size = 7, ring }: { state: AgentState; size?: number; ring?: string }) {
    return (
        <span
            className={`inline-block shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`}
            style={{ width: size, height: size, background: stateColor[state], boxShadow: ring ? `0 0 0 2px ${ring}` : undefined }}
            title={agentStateLabels[state]}
        />
    );
}

function FileIcon({ path, className = "size-3.5" }: { path: string; className?: string }) {
    if (path.endsWith(".json")) return <FileJson className={`shrink-0 ${className}`} style={{ color: c.amber }} />;
    if (path.endsWith(".md")) return <FileText className={`shrink-0 ${className}`} style={{ color: c.blue }} />;
    return <FileCode2 className={`shrink-0 ${className}`} style={{ color: c.mute }} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="rounded border px-1 py-px font-inter text-[10.5px] font-medium" style={{ borderColor: c.line, color: c.mute, background: "rgba(255,255,255,0.03)" }}>
            {children}
        </kbd>
    );
}

function Stat({ added, removed }: { added: number; removed: number }) {
    return (
        <span className="shrink-0 font-jetbrains text-[11px] tabular-nums">
            <span style={{ color: c.green }}>+{compact(added)}</span> <span style={{ color: c.red }}>-{compact(removed)}</span>
        </span>
    );
}

/** Five squares, like the diffstat next to a file on a pull request. */
function StatBlocks({ added, removed }: { added: number; removed: number }) {
    const total = added + removed;
    const green = total ? Math.round((added / total) * 5) : 0;
    return (
        <span className="flex shrink-0 gap-px">
            {[0, 1, 2, 3, 4].map((index) => (
                <span key={index} className="size-[7px] rounded-[1px]" style={{ background: index < green ? c.green : total ? c.red : c.faint }} />
            ))}
        </span>
    );
}

// Left: icon rail that opens into the full list ---------------------------------

// Two letters per workspace on the rail. A second choice keeps two workspaces from sharing a label.
const railInitials = new Map<string, string>();
for (const item of workspaces) {
    const words = item.title.split(" ");
    const options = /^\d/.test(words[0])
        ? [words[0].slice(0, 2)]
        : [words[0][0] + (words[1]?.[0] ?? ""), words[0][0] + (words.at(-1)?.[0] ?? ""), words[0].slice(0, 2)].map((value) => value.toUpperCase());
    const taken = new Set(railInitials.values());
    railInitials.set(item.id, options.find((value) => !taken.has(value)) ?? options[0]);
}

function Rail({ open, toggle }: { open: boolean; toggle: () => void }) {
    const { workspace, selectWorkspace } = useIde();
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    return (
        <aside className="flex shrink-0 flex-col border-r transition-[width] duration-150" style={{ width: open ? 268 : 52, background: c.panel, borderColor: c.line }}>
            <div className={`flex h-10 shrink-0 items-center border-b ${open ? "gap-2 px-2.5" : "justify-center"}`} style={{ borderColor: c.lineSoft }}>
                <button type="button" onClick={toggle} className="flex size-7 items-center justify-center rounded-md hover:bg-white/[0.06]" style={{ color: open ? c.text : c.mute }} aria-label={open ? "Collapse workspaces" : "Expand workspaces"} aria-expanded={open}>
                    <PanelLeft className="size-4" />
                </button>
                {open ? (
                    <>
                        <span className="text-[12.5px] font-semibold" style={{ color: c.text }}>
                            Workspaces
                        </span>
                        <button type="button" className="ml-auto flex size-7 items-center justify-center rounded-md hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New workspace">
                            <Plus className="size-4" />
                        </button>
                    </>
                ) : null}
            </div>
            <div className={`min-h-0 flex-1 overflow-y-auto ${open ? "px-2 pb-3" : "pb-2"}`}>
                {statusGroups.map((group, groupIndex) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    return (
                        <section key={group.id}>
                            {open ? (
                                <div className="flex items-center justify-between px-2 pb-1 pt-3.5 text-[11px] font-medium" style={{ color: c.mute }}>
                                    <span>{group.label}</span>
                                    <span className="tabular-nums" style={{ color: c.faint }}>
                                        {rows.length}
                                    </span>
                                </div>
                            ) : (
                                <div className="mx-auto my-2 h-px w-5" style={{ background: groupIndex === 0 ? "transparent" : c.line }} title={group.label} />
                            )}
                            <div className={open ? "" : "flex flex-col items-center gap-1.5"}>
                                {rows.map((row) => {
                                    const selected = row.id === workspace.id;
                                    const loud = row.agent === "unread" || row.agent === "needs-you";
                                    if (!open) {
                                        return (
                                            <button
                                                key={row.id}
                                                type="button"
                                                onClick={() => selectWorkspace(row.id)}
                                                title={`${row.title}, ${agentStateLabels[row.agent]}, +${compact(row.added)} -${compact(row.removed)}`}
                                                aria-label={row.title}
                                                className="relative flex size-8 items-center justify-center rounded-lg text-[10.5px] font-semibold tracking-[0.02em] transition-colors hover:bg-white/[0.08]"
                                                style={{
                                                    background: selected ? c.text : c.raised,
                                                    color: selected ? c.bg : loud ? c.text : c.mute,
                                                    boxShadow: selected ? undefined : `inset 0 0 0 1px ${c.lineSoft}`,
                                                }}
                                            >
                                                {railInitials.get(row.id)}
                                                {row.agent !== "idle" ? (
                                                    <span className="absolute -right-[3px] -top-[3px]">
                                                        <StateDot state={row.agent} size={8} ring={c.panel} />
                                                    </span>
                                                ) : null}
                                            </button>
                                        );
                                    }
                                    return (
                                        <button
                                            key={row.id}
                                            type="button"
                                            onClick={() => selectWorkspace(row.id)}
                                            className="flex h-8 w-full items-center gap-2.5 rounded-md px-2 text-left hover:bg-white/[0.04]"
                                            style={{ background: selected ? c.hover : undefined }}
                                        >
                                            <StateDot state={row.agent} />
                                            <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: selected || loud ? c.text : c.soft, fontWeight: loud ? 600 : 400 }}>
                                                {row.title}
                                            </span>
                                            {row.host !== "home" ? (
                                                <span className="shrink-0 text-[10.5px]" style={{ color: hosts[row.host].color }}>
                                                    {hosts[row.host].short}
                                                </span>
                                            ) : null}
                                            <Stat added={row.added} removed={row.removed} />
                                        </button>
                                    );
                                })}
                            </div>
                        </section>
                    );
                })}
            </div>
            <div className={`flex shrink-0 items-center border-t py-2 ${open ? "gap-2.5 px-3" : "flex-col gap-1.5"}`} style={{ borderColor: c.lineSoft }}>
                <span className="flex size-7 shrink-0 items-center justify-center rounded-md text-[11px] font-semibold" style={{ background: c.raised, color: c.text, boxShadow: `inset 0 0 0 1px ${c.line}` }} title={`${org.name}, ${org.account}, ${org.usage}% used`}>
                    {org.initial}
                </span>
                {open ? (
                    <span className="min-w-0 flex-1">
                        <span className="block text-[12px] font-medium leading-4" style={{ color: c.text }}>
                            {org.name}
                        </span>
                        <span className="block truncate text-[10.5px] leading-4 tabular-nums" style={{ color: c.mute }}>
                            {org.account}, {org.usage}% used
                        </span>
                    </span>
                ) : null}
                <button type="button" className="flex size-7 items-center justify-center rounded-md hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Settings">
                    <Settings className="size-4" />
                </button>
            </div>
        </aside>
    );
}

// Center: the review --------------------------------------------------------------

const richCode = "rounded-[4px] bg-white/[0.08] px-1.5 py-px font-jetbrains text-[0.88em] text-[#ededed]";
const richLink = "rounded-[4px] bg-[rgba(167,139,250,0.12)] px-1.5 py-px font-jetbrains text-[0.88em] text-[#c4b5fd] shadow-[inset_0_0_0_1px_rgba(167,139,250,0.3)] hover:bg-[rgba(167,139,250,0.22)]";

function ThreadBox({ id, comments, resolved, toggleResolved }: { id: string; comments: Comment[]; resolved: boolean; toggleResolved: (id: string) => void }) {
    const { selectChat } = useIde();
    if (resolved) {
        return (
            <div className="sticky left-0 flex w-[100cqw] items-center gap-2 border-y px-4 py-1.5 font-inter text-[12px]" style={{ borderColor: c.lineSoft, background: c.panel, color: c.mute }}>
                <Check className="size-3.5" style={{ color: c.green }} />
                Resolved thread, {comments.length} {comments.length === 1 ? "comment" : "comments"} from {comments.map((comment) => comment.author).join(" and ")}
                <button type="button" onClick={() => toggleResolved(id)} className="ml-auto rounded px-1.5 py-0.5 hover:bg-white/[0.06]" style={{ color: c.soft }}>
                    Show
                </button>
            </div>
        );
    }
    return (
        <div className="sticky left-0 w-[100cqw] border-y py-2.5 pl-[92px] pr-4 font-inter" style={{ borderColor: c.lineSoft, background: c.panel }}>
            <div className="max-w-[720px] overflow-hidden rounded-lg border" style={{ borderColor: c.violetLine, background: c.bg }}>
                {comments.map((comment, index) => (
                    <div key={index} className="flex gap-2.5 border-t px-3 py-2.5 first:border-t-0" style={{ borderColor: c.lineSoft }}>
                        <span className="mt-px flex size-[22px] shrink-0 items-center justify-center rounded-md" style={{ background: c.violetBg, color: c.violet, boxShadow: `inset 0 0 0 1px ${c.violetLine}` }}>
                            <Bot className="size-3.5" />
                        </span>
                        <div className="min-w-0 flex-1">
                            <div className="flex items-center gap-2 text-[12px]">
                                <span className="font-semibold" style={{ color: c.text }}>
                                    {comment.author}
                                </span>
                                <button type="button" onClick={() => selectChat(comment.chatId)} className="rounded px-1.5 py-px text-[11px] hover:brightness-125" style={{ background: c.violetBg, color: c.violet }} title="Open this chat">
                                    {comment.label}
                                </button>
                                <span className="tabular-nums" style={{ color: c.faint }}>
                                    {comment.time}
                                </span>
                            </div>
                            <RichText text={comment.text} className="mt-1 text-[13px] leading-[1.6] text-[#d6d6d6]" codeClassName={richCode} linkClassName={richLink} boldClassName="font-semibold text-[#ededed]" />
                        </div>
                    </div>
                ))}
                <div className="flex items-center gap-1 border-t px-2 py-1.5 text-[12px]" style={{ borderColor: c.lineSoft, background: c.panel }}>
                    <button type="button" onClick={() => selectChat(comments[comments.length - 1].chatId)} className="flex items-center gap-1.5 rounded px-2 py-1 hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        <MessageSquare className="size-3.5" /> Reply in chat
                    </button>
                    <button type="button" onClick={() => toggleResolved(id)} className="flex items-center gap-1.5 rounded px-2 py-1 hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        <Check className="size-3.5" /> Resolve
                    </button>
                </div>
            </div>
        </div>
    );
}

function FileDiff({
    change,
    index,
    resolved,
    toggleResolved,
    viewed,
    toggleViewed,
    register,
}: {
    change: Change;
    index: number;
    resolved: Set<string>;
    toggleResolved: (id: string) => void;
    viewed: boolean;
    toggleViewed: () => void;
    register: (element: HTMLElement | null) => void;
}) {
    const { openFile, selectedChange, setSelectedChange, setDraft } = useIde();
    const count = change.diff.reduce((sum, line) => sum + (line.newLine ? (threads[`${change.path}:${line.newLine}`]?.length ?? 0) : 0), 0);
    const selected = selectedChange === change.path;
    return (
        <section ref={register} className="scroll-mt-3 rounded-lg border" style={{ borderColor: selected ? "rgba(255,255,255,0.2)" : c.line }} onMouseDown={() => setSelectedChange(change.path)}>
            <div className={`sticky top-0 z-10 flex h-10 items-center gap-2.5 border-b px-3 ${viewed ? "rounded-lg border-b-0" : "rounded-t-lg"}`} style={{ borderColor: c.line, background: c.raised }}>
                <button type="button" onClick={toggleViewed} className="rounded p-0.5 hover:bg-white/[0.08]" style={{ color: c.mute }} aria-label={viewed ? "Expand file" : "Collapse file"}>
                    <ChevronDown className={`size-4 transition-transform ${viewed ? "-rotate-90" : ""}`} />
                </button>
                <span className="font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                    {index + 1}/{changes.length}
                </span>
                <FileIcon path={change.path} />
                <button type="button" onClick={() => openFile(change.path)} className="min-w-0 truncate font-jetbrains text-[12.5px] hover:underline" title="Open the full file">
                    <span style={{ color: c.mute }}>{dirName(change.path)}/</span>
                    <span className="font-semibold" style={{ color: c.text }}>
                        {baseName(change.path)}
                    </span>
                </button>
                <Stat added={change.added} removed={change.removed} />
                <StatBlocks added={change.added} removed={change.removed} />
                <span className="ml-auto flex shrink-0 items-center gap-3 text-[12px]" style={{ color: c.mute }}>
                    {count ? (
                        <span className="flex items-center gap-1.5 tabular-nums" style={{ color: c.violet }}>
                            <MessageSquare className="size-3.5" /> {count}
                        </span>
                    ) : null}
                    <button type="button" onClick={toggleViewed} className="flex items-center gap-1.5 rounded px-1.5 py-1 hover:bg-white/[0.06]" style={{ color: viewed ? c.text : c.soft }} aria-pressed={viewed}>
                        <span className="flex size-3.5 items-center justify-center rounded-[3px] border" style={{ borderColor: viewed ? c.violet : c.faint, background: viewed ? c.violet : "transparent" }}>
                            {viewed ? <Check className="size-2.5" style={{ color: c.bg }} strokeWidth={3} /> : null}
                        </span>
                        Viewed
                    </button>
                    <button type="button" onClick={() => openFile(change.path)} className="rounded border px-2 py-1 text-[11.5px] font-medium hover:bg-white/[0.06]" style={{ borderColor: c.line, color: c.text }}>
                        Open file
                    </button>
                </span>
            </div>
            {viewed ? null : (
                <div className="@container overflow-x-auto rounded-b-lg font-jetbrains text-[12px] leading-[22px]" style={{ background: c.bg }}>
                    <div className="min-w-max">
                        {change.diff.map((line, lineIndex) => {
                            if (line.kind === "hunk") {
                                return (
                                    <div key={lineIndex} className="flex whitespace-pre" style={{ background: "rgba(110,168,254,0.07)", color: c.mute }}>
                                        <span className="w-[92px] shrink-0" style={{ background: "rgba(110,168,254,0.10)" }} />
                                        <span className="px-3">{line.text}</span>
                                    </div>
                                );
                            }
                            const target = line.newLine ?? line.oldLine ?? 1;
                            const threadId = line.newLine ? `${change.path}:${line.newLine}` : "";
                            const thread = threads[threadId];
                            const add = line.kind === "add";
                            const del = line.kind === "del";
                            return (
                                <div key={lineIndex}>
                                    <div
                                        role="button"
                                        tabIndex={-1}
                                        onClick={() => openFile(change.path, target)}
                                        title="Open the file at this line"
                                        className="group relative flex cursor-pointer whitespace-pre hover:brightness-125"
                                        style={{ background: add ? c.greenBg : del ? c.redBg : undefined, color: add ? "#d3f2d8" : del ? "#f8d2cf" : c.soft }}
                                    >
                                        <span className="w-[46px] shrink-0 select-none pr-2.5 text-right tabular-nums" style={{ color: del ? "#f1a19c" : c.faint, background: del ? c.redGutter : add ? c.greenGutter : undefined }}>
                                            {line.oldLine ?? ""}
                                        </span>
                                        <span className="w-[46px] shrink-0 select-none pr-2.5 text-right tabular-nums" style={{ color: add ? "#9fdfa8" : c.faint, background: del ? c.redGutter : add ? c.greenGutter : undefined }}>
                                            {line.newLine ?? ""}
                                        </span>
                                        <button
                                            type="button"
                                            onClick={(event) => {
                                                event.stopPropagation();
                                                setDraft(`On ${baseName(change.path)}:${target}, `);
                                            }}
                                            className="absolute left-[80px] top-[2px] hidden size-[18px] items-center justify-center rounded-[4px] group-hover:flex"
                                            style={{ background: c.violet, color: c.bg }}
                                            aria-label={`Comment on line ${target}`}
                                            title="Ask the agent about this line"
                                        >
                                            <Plus className="size-3" strokeWidth={3} />
                                        </button>
                                        <span className="w-7 shrink-0 select-none text-center" style={{ color: add ? c.green : del ? c.red : c.faint }}>
                                            {add ? "+" : del ? "-" : " "}
                                        </span>
                                        <span className="pr-6">{line.text}</span>
                                    </div>
                                    {thread ? <ThreadBox id={threadId} comments={thread} resolved={resolved.has(threadId)} toggleResolved={toggleResolved} /> : null}
                                </div>
                            );
                        })}
                    </div>
                </div>
            )}
        </section>
    );
}

function ReviewPane({ showChecks }: { showChecks: () => void }) {
    const { workspace, selectedChange, setSelectedChange } = useIde();
    const [verdict, setVerdict] = useState<"none" | "approved" | "changes">("none");
    const [merging, setMerging] = useState(false);
    const [resolved, setResolved] = useState<Set<string>>(new Set());
    const [viewed, setViewed] = useState<Set<string>>(new Set());
    const sections = useRef(new Map<string, HTMLElement>());
    const flip = (set: Set<string>, id: string) => {
        const next = new Set(set);
        if (next.has(id)) next.delete(id);
        else next.add(id);
        return next;
    };
    const passed = checks.filter((check) => check.state === "passed").length;
    const running = checks.filter((check) => check.state === "running").length;
    const skipped = checks.filter((check) => check.state === "skipped").length;
    const host = hosts[workspace.host];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 border-b px-6 pb-3 pt-4" style={{ borderColor: c.line }}>
                <div className="flex items-center gap-3">
                    <h1 className="min-w-0 truncate text-[19px] font-semibold leading-7 tracking-[-0.01em]" style={{ color: c.text }}>
                        {workspace.title}
                        <span className="ml-2 font-normal tabular-nums" style={{ color: c.faint }}>
                            {workspace.pr ? `#${workspace.pr}` : "draft"}
                        </span>
                    </h1>
                    <div className="ml-auto flex shrink-0 items-center gap-1.5">
                        <button
                            type="button"
                            onClick={() => setVerdict(verdict === "changes" ? "none" : "changes")}
                            className="flex h-8 items-center gap-1.5 rounded-md border px-3 text-[12.5px] font-medium hover:bg-white/[0.05]"
                            style={{ borderColor: verdict === "changes" ? c.red : c.line, color: verdict === "changes" ? c.red : c.text, background: verdict === "changes" ? c.redBg : undefined }}
                        >
                            {verdict === "changes" ? <XCircle className="size-3.5" /> : null}
                            {verdict === "changes" ? "Changes requested" : "Request changes"}
                        </button>
                        <button
                            type="button"
                            onClick={() => setVerdict(verdict === "approved" ? "none" : "approved")}
                            className="flex h-8 items-center gap-1.5 rounded-md border px-3 text-[12.5px] font-medium hover:bg-white/[0.05]"
                            style={{ borderColor: verdict === "approved" ? c.green : c.line, color: verdict === "approved" ? c.green : c.text, background: verdict === "approved" ? c.greenBg : undefined }}
                        >
                            <Check className="size-3.5" />
                            {verdict === "approved" ? "Approved" : "Approve"}
                        </button>
                        <button
                            type="button"
                            onClick={() => setMerging(!merging)}
                            className="flex h-8 items-center gap-1.5 rounded-md px-3.5 text-[12.5px] font-semibold hover:brightness-110"
                            style={{ background: merging ? c.raised : "#2a9d43", color: merging ? c.soft : "#ffffff", boxShadow: merging ? `inset 0 0 0 1px ${c.line}` : undefined }}
                        >
                            <GitMerge className="size-3.5" />
                            {merging ? "Merges when checks pass" : "Merge"}
                        </button>
                    </div>
                </div>
                <div className="mt-2 flex flex-wrap items-center gap-x-2.5 gap-y-1.5 text-[12px]" style={{ color: c.mute }}>
                    <span className="flex h-[22px] items-center gap-1.5 rounded-full px-2.5 text-[11.5px] font-semibold" style={{ background: workspace.status === "done" ? c.violetBg : c.greenBg, color: workspace.status === "done" ? c.violet : c.green }}>
                        {workspace.status === "done" ? <GitMerge className="size-3" /> : <GitPullRequest className="size-3" />}
                        {workspace.status === "done" ? "Merged" : workspace.status === "in-review" ? "In review" : "In progress"}
                    </span>
                    <span className="flex items-center gap-1.5">
                        <span className="rounded-[5px] px-1.5 py-0.5 font-jetbrains text-[11.5px]" style={{ background: "rgba(110,168,254,0.12)", color: c.blue }}>
                            {workspace.branch}
                        </span>
                        <ArrowRight className="size-3.5" style={{ color: c.faint }} />
                        <span className="rounded-[5px] px-1.5 py-0.5 font-jetbrains text-[11.5px]" style={{ background: "rgba(110,168,254,0.12)", color: c.blue }}>
                            develop
                        </span>
                    </span>
                    <span className="flex items-center gap-1.5">
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                    </span>
                    <span className="h-3 w-px" style={{ background: c.line }} />
                    <button type="button" onClick={showChecks} className="flex items-center gap-2 rounded px-1 py-0.5 hover:bg-white/[0.06]" title="Show checks">
                        <span className="flex gap-[3px]">
                            {checks.map((check) => (
                                <span
                                    key={check.name}
                                    className={`h-2.5 w-1.5 rounded-[1.5px] ${check.state === "running" ? "ide-pulse" : ""}`}
                                    style={{ background: check.state === "passed" ? c.green : check.state === "running" ? c.amber : check.state === "failed" ? c.red : c.faint }}
                                />
                            ))}
                        </span>
                        <span className="tabular-nums" style={{ color: c.soft }}>
                            {passed} passed, {running} running, {skipped} skipped
                        </span>
                    </button>
                    <span className="flex items-center gap-1.5 pl-1 tabular-nums" style={{ color: c.violet }}>
                        <MessageSquare className="size-3.5" /> {commentCount} comments in {threadCount} threads
                    </span>
                </div>
                <div className="mt-3 flex items-center gap-1.5">
                    <span className="mr-1 text-[12px] font-medium tabular-nums" style={{ color: c.soft }}>
                        {changes.length} files changed
                    </span>
                    {changes.map((change) => {
                        const active = change.path === selectedChange;
                        return (
                            <button
                                key={change.path}
                                type="button"
                                onClick={() => {
                                    setSelectedChange(change.path);
                                    sections.current.get(change.path)?.scrollIntoView({ block: "start", behavior: "smooth" });
                                }}
                                className="flex h-7 items-center gap-2 rounded-md border px-2 text-[12px] hover:bg-white/[0.05]"
                                style={{ borderColor: active ? "rgba(255,255,255,0.22)" : c.lineSoft, background: active ? c.raised : undefined, color: active ? c.text : c.soft }}
                            >
                                <FileIcon path={change.path} />
                                <span className="font-jetbrains text-[11.5px]">{baseName(change.path)}</span>
                                <Stat added={change.added} removed={change.removed} />
                                {viewed.has(change.path) ? <Check className="size-3" style={{ color: c.violet }} /> : null}
                            </button>
                        );
                    })}
                    <span className="ml-auto text-[11.5px] tabular-nums" style={{ color: c.mute }}>
                        {viewed.size} of {changes.length} viewed
                    </span>
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto" style={{ background: c.sunk }}>
                <div className="space-y-3 px-6 pb-8 pt-3">
                    {changes.map((change, index) => (
                        <FileDiff
                            key={change.path}
                            change={change}
                            index={index}
                            resolved={resolved}
                            toggleResolved={(id) => setResolved((set) => flip(set, id))}
                            viewed={viewed.has(change.path)}
                            toggleViewed={() => setViewed((set) => flip(set, change.path))}
                            register={(element) => {
                                if (element) sections.current.set(change.path, element);
                                else sections.current.delete(change.path);
                            }}
                        />
                    ))}
                    <section className="@container overflow-hidden rounded-lg border" style={{ borderColor: c.line }}>
                        <div className="flex h-10 items-center gap-2.5 border-b px-3 text-[12.5px]" style={{ borderColor: c.line, background: c.raised, color: c.text }}>
                            <MessageSquare className="size-3.5" style={{ color: c.violet }} />
                            <span className="font-semibold">Outside this diff</span>
                            <span style={{ color: c.mute }}>1 note about code this branch does not change</span>
                        </div>
                        <ThreadBox id="outside" comments={outsideDiff} resolved={resolved.has("outside")} toggleResolved={(id) => setResolved((set) => flip(set, id))} />
                    </section>
                </div>
            </div>
        </div>
    );
}

function CodePane() {
    const { activeFile, openFiles, openFile, closeFile, canGoBack, goBack, setCenter } = useIde();
    const segments = activeFile ? activeFile.split("/") : [];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex h-10 shrink-0 items-stretch border-b" style={{ borderColor: c.line, background: c.panel }}>
                <button type="button" onClick={() => setCenter("chat")} className="m-1.5 flex shrink-0 items-center gap-1.5 rounded-md border px-2.5 text-[12px] font-medium hover:bg-white/[0.06]" style={{ borderColor: c.line, color: c.text }}>
                    <ArrowLeft className="size-3.5" /> Back to review
                </button>
                <div className="flex min-w-0 flex-1 items-stretch overflow-x-auto border-l" style={{ borderColor: c.lineSoft }}>
                    {openFiles.map((path) => {
                        const active = path === activeFile;
                        const changed = changes.some((change) => change.path === path);
                        return (
                            <div key={path} className="group relative flex shrink-0 items-center gap-1.5 border-r pl-3 pr-1.5 text-[12px]" style={{ borderColor: c.lineSoft, color: active ? c.text : c.mute, background: active ? c.bg : undefined }}>
                                <button type="button" onClick={() => openFile(path)} className="flex items-center gap-1.5">
                                    <FileIcon path={path} />
                                    <span className="font-jetbrains">{baseName(path)}</span>
                                    {changed ? (
                                        <span className="font-jetbrains text-[10.5px] font-semibold" style={{ color: c.amber }}>
                                            M
                                        </span>
                                    ) : null}
                                </button>
                                <button type="button" onClick={() => closeFile(path)} className={`rounded p-0.5 hover:bg-white/10 group-hover:opacity-100 ${active ? "opacity-70" : "opacity-0"}`} aria-label={`Close ${baseName(path)}`}>
                                    <X className="size-3" />
                                </button>
                                {active ? <span className="absolute inset-x-0 bottom-0 h-[2px]" style={{ background: c.violet }} /> : null}
                            </div>
                        );
                    })}
                </div>
            </div>
            {activeFile ? (
                <>
                    <div className="flex h-8 shrink-0 items-center gap-1 border-b px-3 text-[12px]" style={{ borderColor: c.lineSoft, color: c.mute }}>
                        <button type="button" disabled={!canGoBack} onClick={goBack} className="rounded p-1 hover:bg-white/[0.06] disabled:opacity-30" aria-label="Go back" title="Go back to the last file">
                            <ArrowLeft className="size-3.5" />
                        </button>
                        {segments.map((segment, index) => (
                            <span key={index} className="flex items-center gap-1">
                                {index > 0 ? <ChevronRight className="size-3" style={{ color: c.faint }} /> : null}
                                <span style={{ color: index === segments.length - 1 ? c.text : c.mute }}>{segment}</span>
                            </span>
                        ))}
                        <span className="ml-auto flex items-center gap-1.5" style={{ color: c.faint }}>
                            <Kbd>{"⌘"}</Kbd> click a name to open its definition
                        </span>
                    </div>
                    <div className="min-h-0 flex-1 overflow-auto" style={{ background: c.bg }}>
                        <CodeView path={activeFile} theme={codeTheme} className="font-jetbrains text-[13px] leading-[21px]" />
                    </div>
                    <div className="flex h-6 shrink-0 items-center gap-4 border-t px-3 text-[11px]" style={{ borderColor: c.lineSoft, color: c.mute }}>
                        <span>{languageOf(activeFile)}</span>
                        <span>Spaces: 4</span>
                        <span>UTF-8</span>
                        <span className="ml-auto flex items-center gap-1.5">
                            <span className="size-1.5 rounded-full" style={{ background: hosts.home.color }} /> Saved on Home Mac
                        </span>
                    </div>
                </>
            ) : (
                <div className="flex flex-1 items-center justify-center text-[13px]" style={{ color: c.mute }}>
                    No file is open. Go back to the review and click a file name.
                </div>
            )}
        </div>
    );
}

function TerminalDrawer({ open, toggle }: { open: boolean; toggle: () => void }) {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    return (
        <div className="flex shrink-0 flex-col border-t" style={{ borderColor: c.line, background: c.panel, height: open ? 208 : 34 }}>
            <div className="flex h-[33px] shrink-0 items-center gap-0.5 px-2">
                <button type="button" onClick={toggle} className="mr-1 flex h-6 items-center gap-1.5 rounded-md px-1.5 text-[12px] font-medium hover:bg-white/[0.06]" style={{ color: c.soft }} aria-expanded={open}>
                    <TerminalSquare className="size-3.5" style={{ color: c.mute }} /> Terminal
                </button>
                {terminals.map((item) => {
                    const active = item.id === terminal.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => {
                                setTerminalId(item.id);
                                if (!open) toggle();
                            }}
                            className="flex h-6 items-center gap-1.5 rounded-md px-2 text-[12px] hover:bg-white/[0.05]"
                            style={{ background: active && open ? c.hover : undefined, color: active ? c.text : c.mute }}
                        >
                            <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                            <span className="font-jetbrains">{item.title}</span>
                            <span className="text-[11px]" style={{ color: c.mute }}>
                                {hosts[item.host].name}
                            </span>
                        </button>
                    );
                })}
                <button type="button" className="rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-3.5" />
                </button>
                <button type="button" onClick={toggle} className="ml-auto rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label={open ? "Close terminal drawer" : "Open terminal drawer"}>
                    {open ? <ChevronDown className="size-3.5" /> : <ChevronUp className="size-3.5" />}
                </button>
            </div>
            {open ? (
                <div className="min-h-0 flex-1 overflow-y-auto border-t px-4 py-2.5 font-jetbrains text-[11.5px] leading-[18px]" style={{ borderColor: c.lineSoft, background: c.sunk }}>
                    {terminal.lines.map((line, index) =>
                        line.kind === "prompt" ? (
                            <div key={index} className="mt-1.5 whitespace-pre-wrap first:mt-0">
                                <span style={{ color: hosts[terminal.host].color }}>{terminalCwd}</span>
                                <span style={{ color: c.faint }}> git:(</span>
                                <span style={{ color: c.violet }}>{workspace.branch}</span>
                                <span style={{ color: c.faint }}>)</span> <span style={{ color: c.text }}>{line.text}</span>
                            </div>
                        ) : (
                            <div key={index} className="min-h-[18px] whitespace-pre-wrap" style={{ color: line.kind === "ok" ? c.green : line.kind === "err" ? c.red : line.kind === "dim" ? c.faint : line.kind === "head" ? c.text : c.soft }}>
                                {line.text}
                            </div>
                        ),
                    )}
                    <div className="mt-1.5">
                        <span style={{ color: hosts[terminal.host].color }}>{terminalCwd}</span> <span className="ide-caret inline-block h-[13px] w-[7px] translate-y-[2px]" style={{ background: c.soft }} />
                    </div>
                </div>
            ) : null}
        </div>
    );
}

// Right: files, search, checks, then the chat -------------------------------------

function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile, center } = useIde();
    return (
        <>
            {nodes.map((node) => {
                const open = expanded.has(node.path);
                const active = center === "code" && node.path === activeFile;
                return (
                    <div key={node.path}>
                        <button
                            type="button"
                            onClick={() => (node.kind === "dir" ? toggleFolder(node.path) : openFile(node.path))}
                            className="flex h-6 w-full items-center gap-1.5 rounded pr-2 text-left text-[12.5px] hover:bg-white/[0.05]"
                            style={{ paddingLeft: 6 + depth * 12, background: active ? c.violetBg : undefined, color: node.mark ? c.text : c.soft }}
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
                                <span className="ml-auto font-jetbrains text-[10.5px] font-semibold" style={{ color: c.amber }}>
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
            <div className="px-2.5 pb-1.5 pt-2.5">
                <div className="flex h-8 items-center gap-2 rounded-md border px-2.5 focus-within:border-[rgba(167,139,250,0.6)]" style={{ borderColor: c.line, background: c.sunk }}>
                    <Search className="size-3.5" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-jetbrains text-[12.5px] outline-none placeholder:text-[#5a5a5a]"
                        style={{ color: c.text }}
                    />
                    <span className="text-[11px] tabular-nums" style={{ color: c.mute }}>
                        {resultCount} in {results.length} files
                    </span>
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-2">
                {results.map((file) => (
                    <div key={file.path} className="mb-1">
                        <div className="flex items-center gap-1.5 px-1.5 py-1 text-[12.5px]" style={{ color: c.text }}>
                            <FileIcon path={file.path} />
                            <span className="shrink-0">{baseName(file.path)}</span>
                            <span className="truncate text-[11px]" style={{ color: c.faint }}>
                                {dirName(file.path)}
                            </span>
                            <span className="ml-auto rounded-full px-1.5 text-[10.5px] tabular-nums" style={{ background: c.hover, color: c.soft }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex w-full items-baseline gap-2 rounded py-[2px] pl-6 pr-1.5 text-left hover:bg-white/[0.05]">
                                <span className="w-5 shrink-0 text-right font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-jetbrains text-[11.5px]" style={{ color: c.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-sm bg-[rgba(167,139,250,0.28)] text-[#ddd0ff]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

function ChecksPanel() {
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-2.5 py-1.5">
            {checks.map((check) => (
                <div key={check.name} className="flex h-9 items-center gap-2.5 border-b px-1 text-[12.5px] last:border-b-0" style={{ borderColor: c.lineSoft }}>
                    {check.state === "passed" ? (
                        <Check className="size-3.5" style={{ color: c.green }} />
                    ) : check.state === "running" ? (
                        <CircleDashed className="ide-pulse size-3.5" style={{ color: c.amber }} />
                    ) : check.state === "failed" ? (
                        <XCircle className="size-3.5" style={{ color: c.red }} />
                    ) : (
                        <CircleSlash className="size-3.5" style={{ color: c.faint }} />
                    )}
                    <span style={{ color: check.state === "skipped" ? c.mute : c.text }}>{check.name}</span>
                    <span className="ml-auto font-jetbrains text-[11px] tabular-nums" style={{ color: check.state === "running" ? c.amber : c.faint }}>
                        {check.state === "skipped" ? "skipped" : check.state === "running" ? `running, ${check.duration}` : check.duration}
                    </span>
                </div>
            ))}
        </div>
    );
}

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    if (call.kind === "bash") {
        return (
            <div className="flex items-center gap-2">
                <TerminalSquare className="size-3.5 shrink-0" style={{ color: c.mute }} />
                <span className="truncate font-jetbrains text-[11.5px]" style={{ color: c.soft }}>
                    {call.command}
                </span>
                <span className="ml-auto shrink-0 text-[11.5px]" style={{ color: call.ok ? c.green : c.red }}>
                    {call.result}
                </span>
                <span className="shrink-0 font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                    {call.seconds}s
                </span>
            </div>
        );
    }
    if (call.kind === "search") {
        return (
            <div className="flex items-center gap-2">
                <span className="w-9 shrink-0" style={{ color: c.mute }}>
                    Search
                </span>
                <span className="truncate font-jetbrains text-[11.5px]" style={{ color: c.soft }}>
                    {call.query}
                </span>
                <span className="ml-auto shrink-0 text-[11px] tabular-nums" style={{ color: c.faint }}>
                    {call.hits} hits
                </span>
            </div>
        );
    }
    return (
        <div className="flex items-center gap-2">
            <span className="w-9 shrink-0" style={{ color: c.mute }}>
                {call.kind === "read" ? "Read" : "Edit"}
            </span>
            <button type="button" onClick={() => openFile(call.path)} className="truncate font-jetbrains text-[11.5px] hover:underline" style={{ color: c.soft }}>
                {baseName(call.path)}
            </button>
            <span className="ml-auto shrink-0 font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                {call.kind === "read" ? call.lines : <Stat added={call.added} removed={call.removed} />}
            </span>
        </div>
    );
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    const { openTools, toggleTools, approval, answerApproval } = useIde();
    if (block.type === "text") {
        return <RichText text={block.text} className="space-y-1.5 text-[13px] leading-[1.6]" codeClassName={richCode} linkClassName={richLink} bulletClassName="text-[#5a5a5a]" />;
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
        const only = block.calls.length === 1 ? block.calls[0] : null;
        return (
            <div className="rounded-md border text-[12px]" style={{ borderColor: c.line, background: c.panel }}>
                <button type="button" onClick={() => toggleTools(id)} className="flex h-8 w-full items-center gap-2 px-2.5 text-left" style={{ color: c.soft }} aria-expanded={open}>
                    <ChevronRight className={`size-3.5 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} />
                    <span className="shrink-0">{block.summary}</span>
                    {!open && !only ? (
                        <span className="truncate font-jetbrains text-[10.5px]" style={{ color: c.faint }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join(", ")}
                        </span>
                    ) : null}
                    {only && only.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1" style={{ color: only.ok ? c.green : c.red }}>
                            <Check className="size-3" /> {only.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="space-y-1.5 border-t px-2.5 py-2 pl-[30px]" style={{ borderColor: c.lineSoft }}>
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
        <div className="overflow-hidden rounded-lg border" style={{ borderColor: pending ? c.violetLine : c.line, background: pending ? c.violetBg : "transparent" }}>
            <div className="flex items-center gap-2 px-3 pt-2.5 text-[12px]" style={{ color: c.soft }}>
                <SquareTerminal className="size-3.5" style={{ color: c.violet }} />
                {block.title} on
                <span className="flex items-center gap-1.5 font-medium" style={{ color: c.text }}>
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
            </div>
            <div className="mx-3 mt-2 rounded-md border px-2.5 py-1.5 font-jetbrains text-[12px]" style={{ borderColor: c.line, background: c.sunk, color: c.text }}>
                <span style={{ color: c.faint }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="flex items-center gap-1.5 px-3 py-2.5">
                    <button type="button" onClick={() => answerApproval("allowed")} className="h-7 rounded-md px-3 text-[12px] font-semibold hover:brightness-110" style={{ background: c.violet, color: "#16121f" }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="h-7 rounded-md border px-3 text-[12px] font-medium hover:bg-white/[0.06]" style={{ borderColor: c.line, color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="h-7 rounded-md px-3 text-[12px] font-medium hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        Deny
                    </button>
                </div>
            ) : (
                <div className="flex items-center gap-2 px-3 py-2.5 text-[12px]" style={{ color: approval === "denied" ? c.red : c.green }}>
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
            <div className="space-y-5 px-4 pb-5 pt-4">
                {chat.messages.length === 0 ? (
                    <div className="pt-16 text-center text-[12.5px]" style={{ color: c.mute }}>
                        New chat in {terminalCwd}. Ask about the diff.
                    </div>
                ) : null}
                {chat.messages.map((message) =>
                    message.role === "user" ? (
                        <div key={message.id}>
                            <div className="rounded-lg border px-3 py-2.5 text-[13px] leading-[1.6]" style={{ borderColor: c.line, background: c.raised, color: c.text }}>
                                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} /> : null))}
                            </div>
                            <div className="mt-1 text-right text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                You, {message.time}
                            </div>
                        </div>
                    ) : (
                        <div key={message.id} className="space-y-3" style={{ color: "#dcdcdc" }}>
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                            <div className="flex items-center gap-2 text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                <span>{chat.model}</span>
                                <span>{message.time}</span>
                                {message.seconds ? <span>worked {message.seconds}s</span> : null}
                            </div>
                        </div>
                    ),
                )}
                {chat.state === "working" ? (
                    <div className="flex items-center gap-2 text-[12.5px]" style={{ color: c.mute }}>
                        <span className="ide-pulse size-2 rounded-full" style={{ background: c.violet }} /> Working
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
        <div className="shrink-0 px-3 pb-3">
            <div className="rounded-xl border focus-within:border-[rgba(167,139,250,0.5)]" style={{ borderColor: c.line, background: c.raised }}>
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
                    placeholder="Ask about the diff, @ for files, / for skills"
                    className="block w-full resize-none bg-transparent px-3 pt-2.5 text-[13px] leading-[1.55] outline-none placeholder:text-[#666666]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex items-center gap-0.5 px-1.5 pb-1.5 text-[12px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex h-7 items-center gap-1 rounded-md px-2 hover:bg-white/[0.07]" style={{ color: c.soft, background: menu === "model" ? "rgba(255,255,255,0.07)" : undefined }}>
                        <span className="font-medium" style={{ color: c.text }}>
                            {model.name}
                        </span>
                        <ChevronDown className="size-3" />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex h-7 items-center gap-1 rounded-md px-2 hover:bg-white/[0.07]" style={{ color: c.soft, background: menu === "effort" ? "rgba(255,255,255,0.07)" : undefined }}>
                        {effort}
                        <ChevronDown className="size-3" />
                    </button>
                    <button type="button" className="flex size-7 items-center justify-center rounded-md hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label="Attach">
                        <Paperclip className="size-3.5" />
                    </button>
                    <button type="button" className="ml-auto flex size-7 items-center justify-center rounded-md hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label="Dictate">
                        <Mic className="size-4" />
                    </button>
                    <button type="button" onClick={send} className="flex size-7 items-center justify-center rounded-md" style={{ background: draft.trim() ? c.violet : c.hover, color: draft.trim() ? "#16121f" : c.mute }} aria-label="Send">
                        <ArrowUp className="size-4" />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+6px)] left-0 z-30 w-[288px] rounded-xl border p-1.5 shadow-[0_18px_50px_-8px_rgba(0,0,0,0.8)]" style={{ background: "#212121", borderColor: "rgba(255,255,255,0.12)" }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent) => (
                                <div key={agent}>
                                    <div className="px-2.5 pb-1 pt-2 text-[11px] font-medium" style={{ color: c.mute }}>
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
                                                className="flex w-full items-center gap-2 rounded-lg px-2.5 py-1.5 text-left hover:bg-white/[0.07]"
                                            >
                                                <span className="flex-1">
                                                    <span className="block text-[13px]" style={{ color: c.text }}>
                                                        {item.name}
                                                    </span>
                                                    <span className="block text-[11px]" style={{ color: c.mute }}>
                                                        {item.note}
                                                    </span>
                                                </span>
                                                {item.id === model.id ? <Check className="size-3.5" style={{ color: c.violet }} /> : null}
                                            </button>
                                        ))}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+6px)] left-[84px] z-30 w-[176px] rounded-xl border p-1.5 shadow-[0_18px_50px_-8px_rgba(0,0,0,0.8)]" style={{ background: "#212121", borderColor: "rgba(255,255,255,0.12)" }}>
                            {efforts.map((item) => (
                                <button
                                    key={item}
                                    type="button"
                                    onClick={() => {
                                        setEffort(item);
                                        setMenu(null);
                                    }}
                                    className="flex w-full items-center justify-between rounded-lg px-2.5 py-1.5 text-left text-[13px] hover:bg-white/[0.07]"
                                    style={{ color: c.text }}
                                >
                                    {item}
                                    {item === effort ? <Check className="size-3.5" style={{ color: c.violet }} /> : null}
                                </button>
                            ))}
                        </div>
                    ) : null}
                </div>
            </div>
            <div className="flex items-center gap-1.5 px-1 pt-2 text-[11px]" style={{ color: c.mute }}>
                <span className="size-1.5 rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                <span className="ml-auto flex items-center gap-1.5">
                    <Kbd>{"↵"}</Kbd> send
                </span>
            </div>
        </div>
    );
}

function RightColumn({ toolsOpen, setToolsOpen }: { toolsOpen: boolean; setToolsOpen: (open: boolean) => void }) {
    const { sideTab, setSideTab, openSearch, chats, chat, selectChat, newChat, center, setCenter } = useIde();
    const shown: SideTab = sideTab === "changes" ? "files" : sideTab;
    const tabs: { id: SideTab; label: string }[] = [
        { id: "files", label: "Files" },
        { id: "search", label: "Search" },
        { id: "checks", label: "Checks" },
    ];
    // Picking a chat must not close a file that is open in the middle.
    const pickChat = (id: string) => {
        selectChat(id);
        if (center === "code") setCenter("code");
    };
    return (
        <aside className="flex w-[432px] shrink-0 flex-col border-l" style={{ background: c.bg, borderColor: c.line }}>
            <div className="flex shrink-0 flex-col border-b" style={{ borderColor: c.line, background: c.panel, height: toolsOpen ? 272 : 40 }}>
                <div className="flex h-10 shrink-0 items-center gap-0.5 px-2">
                    {tabs.map((tab) => {
                        const active = toolsOpen && shown === tab.id;
                        return (
                            <button
                                key={tab.id}
                                type="button"
                                onClick={() => {
                                    setToolsOpen(true);
                                    if (tab.id === "search") openSearch();
                                    else setSideTab(tab.id);
                                }}
                                className="flex h-7 items-center gap-1.5 rounded-md px-2.5 text-[12.5px] font-medium hover:bg-white/[0.05]"
                                style={{ background: active ? c.hover : undefined, color: active ? c.text : c.mute }}
                            >
                                {tab.label}
                                {tab.id === "checks" ? (
                                    <span className="tabular-nums" style={{ color: c.faint }}>
                                        {checks.filter((check) => check.state === "passed").length}/{checks.length}
                                    </span>
                                ) : null}
                            </button>
                        );
                    })}
                    <span className="ml-auto flex items-center gap-1.5">
                        <Kbd>{"⌘⇧"}F</Kbd>
                        <button type="button" onClick={() => setToolsOpen(!toolsOpen)} className="rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label={toolsOpen ? "Collapse panel" : "Expand panel"} aria-expanded={toolsOpen}>
                            {toolsOpen ? <ChevronUp className="size-3.5" /> : <ChevronDown className="size-3.5" />}
                        </button>
                    </span>
                </div>
                {toolsOpen ? (
                    <div className="flex min-h-0 flex-1 flex-col border-t" style={{ borderColor: c.lineSoft }}>
                        {shown === "files" ? (
                            <div className="min-h-0 flex-1 overflow-y-auto p-1.5">
                                <Tree nodes={fileTree} depth={0} />
                            </div>
                        ) : null}
                        {shown === "search" ? <SearchPanel /> : null}
                        {shown === "checks" ? <ChecksPanel /> : null}
                    </div>
                ) : null}
            </div>
            <div className="flex h-10 shrink-0 items-stretch border-b px-1.5" style={{ borderColor: c.line }}>
                {chats.map((item) => {
                    const active = item.id === chat.id;
                    return (
                        <button key={item.id} type="button" onClick={() => pickChat(item.id)} className="relative flex min-w-0 items-center gap-1.5 px-2.5 text-[12.5px] hover:text-white" style={{ color: active ? c.text : c.mute }}>
                            <span className="truncate font-medium">{item.title}</span>
                            {item.state !== "idle" ? <StateDot state={item.state} size={6} /> : null}
                            {active ? <span className="absolute inset-x-2 -bottom-px h-[2px]" style={{ background: c.violet }} /> : null}
                        </button>
                    );
                })}
                <button type="button" onClick={newChat} className="my-auto ml-auto shrink-0 rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New chat">
                    <Plus className="size-3.5" />
                </button>
            </div>
            <ChatView />
            <Composer />
        </aside>
    );
}

export default function ReviewDesk() {
    const { workspace, center, searchFocusKey, setSideTab } = useIde();
    const [railOpen, setRailOpen] = useState(false);
    const [terminalOpen, setTerminalOpen] = useState(true);
    const [toolsOpen, setToolsOpen] = useState(true);
    const seenSearchKey = useRef(searchFocusKey);

    useEffect(() => {
        if (searchFocusKey === seenSearchKey.current) return;
        seenSearchKey.current = searchFocusKey;
        setToolsOpen(true);
    }, [searchFocusKey]);

    return (
        <div className="flex h-[100dvh] min-w-[1240px] flex-col overflow-hidden font-inter antialiased" style={{ background: c.bg, color: c.text, ["--sb-thumb" as string]: "rgba(255,255,255,0.14)" }}>
            <div className="flex h-10 shrink-0 items-center gap-2 border-b px-3.5" style={{ borderColor: c.line, background: c.panel }}>
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
                <span className="ml-4 flex items-center gap-2 text-[12.5px]" style={{ color: c.mute }}>
                    <span>{workspace.repo}</span>
                    <span style={{ color: c.faint }}>/</span>
                    <span className="flex items-center gap-1.5 font-medium" style={{ color: c.text }}>
                        <GitBranch className="size-3.5" style={{ color: c.mute }} /> {workspace.branch}
                    </span>
                </span>
                <span className="ml-auto flex items-center gap-3 text-[11.5px]" style={{ color: c.mute }}>
                    <span className="flex items-center gap-1.5">
                        <span className="size-1.5 rounded-full" style={{ background: hosts.home.color }} /> Home Mac online
                    </span>
                    <span className="flex items-center gap-1.5">
                        <Kbd>{"⌘⇧"}F</Kbd> search all files
                    </span>
                </span>
            </div>
            <div className="flex min-h-0 flex-1">
                <Rail open={railOpen} toggle={() => setRailOpen(!railOpen)} />
                <main className="flex min-w-0 flex-1 flex-col">
                    {center === "code" ? (
                        <CodePane />
                    ) : (
                        <ReviewPane
                            showChecks={() => {
                                setToolsOpen(true);
                                setSideTab("checks");
                            }}
                        />
                    )}
                    <TerminalDrawer open={terminalOpen} toggle={() => setTerminalOpen(!terminalOpen)} />
                </main>
                <RightColumn toolsOpen={toolsOpen} setToolsOpen={setToolsOpen} />
            </div>
        </div>
    );
}
