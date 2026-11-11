"use client";

import {
    ArrowLeft,
    ArrowUp,
    ArrowUpRight,
    Brain,
    Check,
    ChevronDown,
    ChevronLeft,
    ChevronRight,
    CircleDashed,
    CircleSlash,
    CornerDownRight,
    Eye,
    FileCode2,
    FileJson,
    FileText,
    Folder,
    FolderOpen,
    GitBranch,
    GitPullRequest,
    MessageSquareText,
    Mic,
    Paperclip,
    Pencil,
    Plus,
    Search,
    Settings,
    ShieldAlert,
    TerminalSquare,
    User,
    X,
    XCircle,
    type LucideIcon,
} from "lucide-react";
import { useEffect, useMemo, useRef, useState } from "react";
import { languageOf, searchProject } from "../shared/code";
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
    type Change,
    type Chat,
    type ChatBlock,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import { useIde } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 16, "Timeline": the chat is a spine of timed events. Every read, search, edit and command
// is its own node. Pick a node and the right pane shows what happened at that step.

const c = {
    bg: "#0d1217",
    side: "#0f151b",
    panel: "#10171d",
    raised: "#16202a",
    hover: "#1a2530",
    sunk: "#090d11",
    line: "rgba(148,170,190,0.14)",
    lineSoft: "rgba(148,170,190,0.08)",
    text: "#e7eef4",
    soft: "#b3c0cc",
    mute: "#7b8a98",
    faint: "#4d5b68",
    teal: "#2dd4bf",
    tealSoft: "rgba(45,212,191,0.10)",
    tealLine: "rgba(45,212,191,0.42)",
    add: "#5fd39a",
    del: "#f2807a",
    amber: "#e8b24e",
    blue: "#6db3f2",
};

const codeTheme: CodeTheme = {
    fg: "#d3dde6",
    comment: "#5c6b79",
    keyword: "#7fd8c9",
    string: "#e3c58a",
    number: "#f0a878",
    type: "#8fbcf0",
    fn: "#e7eef4",
    prop: "#b9c6d2",
    punct: "#70808f",
    gutter: "#3e4b58",
    gutterActive: "#b3c0cc",
    activeLine: "rgba(148,170,190,0.06)",
    flash: "rgba(45,212,191,0.26)",
    link: "#2dd4bf",
    hoverBg: "#16202a",
    hoverBorder: "rgba(148,170,190,0.22)",
    hoverFg: "#e7eef4",
};

const stateColor: Record<AgentState, string> = {
    working: c.teal,
    "needs-you": c.amber,
    idle: c.faint,
    unread: c.blue,
    error: c.del,
};

type RightTab = "detail" | "editor" | "files" | "changes" | "search" | "checks";
type ApprovalBlock = Extract<ChatBlock, { type: "approval" }>;

type StepBody =
    | { kind: "prompt"; text: string }
    | { kind: "thought"; text: string; seconds: number }
    | { kind: "tool"; call: ToolCall }
    | { kind: "reply"; text: string }
    | { kind: "approval"; block: ApprovalBlock };

type Step = {
    id: string;
    at: string;
    turn?: { model: string; seconds?: number; steps: number };
    group?: { key: string; summary: string };
    groupKey?: string;
    body: StepBody;
};

function clockOf(time: string): number | null {
    const match = time.match(/^(\d+):(\d+) (AM|PM)$/);
    if (!match) return null;
    return ((Number(match[1]) % 12) + (match[3] === "PM" ? 12 : 0)) * 3600 + Number(match[2]) * 60;
}

function stamp(seconds: number): string {
    const whole = Math.round(seconds);
    const hour = Math.floor(whole / 3600) % 12 || 12;
    const minute = String(Math.floor(whole / 60) % 60).padStart(2, "0");
    return `${hour}:${minute}:${String(whole % 60).padStart(2, "0")}`;
}

/** Flattens a chat into one timed step per event. Tool calls are never grouped away. */
function buildTimeline(chat: Chat): Step[] {
    const steps: Step[] = [];
    let clock = 0;
    for (const message of chat.messages) {
        const start = clockOf(message.time);
        if (start !== null) clock = Math.max(start, clock + 2);
        const bodies: { body: StepBody; seconds?: number; group?: { key: string; summary: string }; groupKey?: string }[] = [];
        message.blocks.forEach((block, index) => {
            if (block.type === "text") bodies.push({ body: message.role === "user" ? { kind: "prompt", text: block.text } : { kind: "reply", text: block.text } });
            else if (block.type === "thinking") bodies.push({ body: { kind: "thought", text: block.text, seconds: block.seconds }, seconds: block.seconds });
            else if (block.type === "approval") bodies.push({ body: { kind: "approval", block } });
            else {
                const key = `${message.id}-${index}`;
                block.calls.forEach((call, callIndex) =>
                    bodies.push({
                        body: { kind: "tool", call },
                        seconds: call.kind === "bash" ? call.seconds : undefined,
                        group: callIndex === 0 ? { key, summary: block.summary } : undefined,
                        groupKey: key,
                    }),
                );
            }
        });
        const known = bodies.reduce((sum, item) => sum + (item.seconds ?? 0), 0);
        const unknown = bodies.filter((item) => item.seconds === undefined).length;
        const each = message.seconds && unknown ? Math.max(1, (message.seconds - known) / unknown) : 2;
        bodies.forEach((item, index) => {
            steps.push({
                id: `${message.id}.${index}`,
                at: start === null ? message.time : stamp(clock),
                turn: message.role === "agent" && index === 0 ? { model: chat.model, seconds: message.seconds, steps: bodies.length } : undefined,
                group: item.group,
                groupKey: item.groupKey,
                body: item.body,
            });
            clock += item.seconds ?? each;
        });
    }
    return steps;
}

function stepIcon(body: StepBody): LucideIcon {
    if (body.kind === "prompt") return User;
    if (body.kind === "thought") return Brain;
    if (body.kind === "reply") return MessageSquareText;
    if (body.kind === "approval") return ShieldAlert;
    if (body.call.kind === "read") return Eye;
    if (body.call.kind === "search") return Search;
    if (body.call.kind === "edit") return Pencil;
    return TerminalSquare;
}

function stepKind(body: StepBody): string {
    if (body.kind === "prompt") return "Prompt";
    if (body.kind === "thought") return "Thought";
    if (body.kind === "reply") return "Reply";
    if (body.kind === "approval") return "Approval";
    if (body.call.kind === "bash") return "Command";
    return body.call.kind[0].toUpperCase() + body.call.kind.slice(1);
}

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
    if (path.endsWith(".json")) return <FileJson className={`shrink-0 ${className}`} style={{ color: c.amber }} />;
    if (path.endsWith(".md")) return <FileText className={`shrink-0 ${className}`} style={{ color: c.blue }} />;
    return <FileCode2 className={`shrink-0 ${className}`} style={{ color: c.mute }} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="rounded border px-1 py-px font-inter text-[10.5px] font-medium" style={{ borderColor: c.line, color: c.mute, background: c.lineSoft }}>
            {children}
        </kbd>
    );
}

function Label({ children }: { children: React.ReactNode }) {
    return (
        <span className="font-space-grotesk text-[10.5px] font-medium uppercase tracking-[0.1em]" style={{ color: c.faint }}>
            {children}
        </span>
    );
}

// Left: compact workspaces ------------------------------------------------------

function Sidebar() {
    const { workspace, selectWorkspace } = useIde();
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    return (
        <aside className="flex w-[236px] shrink-0 flex-col border-r" style={{ background: c.side, borderColor: c.line }}>
            <div className="flex h-11 shrink-0 items-center gap-2 px-3.5">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
                <button type="button" className="ml-auto rounded-md p-1.5 hover:bg-white/[0.05]" style={{ color: c.mute }} aria-label="New workspace">
                    <Plus className="size-4" />
                </button>
            </div>
            <button type="button" className="mx-2 flex items-center gap-2.5 rounded-md px-2 py-1.5 text-left hover:bg-white/[0.04]">
                <span className="flex size-6 items-center justify-center rounded-md font-space-grotesk text-[11px] font-semibold" style={{ background: c.tealSoft, color: c.teal, boxShadow: `inset 0 0 0 1px ${c.tealLine}` }}>
                    {org.initial}
                </span>
                <span className="min-w-0 flex-1">
                    <span className="block font-space-grotesk text-[13px] font-medium leading-4" style={{ color: c.text }}>
                        {org.name}
                    </span>
                    <span className="block text-[10.5px] leading-4 tabular-nums" style={{ color: c.mute }}>
                        {org.account}, {org.usage}% used
                    </span>
                </span>
                <ChevronDown className="size-3.5" style={{ color: c.faint }} />
            </button>
            <div className="mt-1 min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    return (
                        <section key={group.id} className="mt-3.5">
                            <div className="flex items-center justify-between px-2 pb-1.5">
                                <Label>{group.label}</Label>
                                <span className="font-jetbrains text-[10px] tabular-nums" style={{ color: c.faint }}>
                                    {rows.length}
                                </span>
                            </div>
                            {rows.map((row) => {
                                const selected = row.id === workspace.id;
                                const loud = row.agent === "unread" || row.agent === "needs-you";
                                return (
                                    <button
                                        key={row.id}
                                        type="button"
                                        onClick={() => selectWorkspace(row.id)}
                                        title={`${row.title}, ${agentStateLabels[row.agent]}`}
                                        className="relative flex h-[30px] w-full items-center gap-2 rounded-md pl-2.5 pr-2 text-left transition-colors hover:bg-white/[0.035]"
                                        style={{ background: selected ? c.hover : undefined }}
                                    >
                                        {selected ? <span className="absolute inset-y-1.5 left-0 w-[2px] rounded-full" style={{ background: c.teal }} /> : null}
                                        <StateDot state={row.agent} size={6} />
                                        <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: selected || loud ? c.text : c.soft, fontWeight: loud ? 600 : 400 }}>
                                            {row.title}
                                        </span>
                                        {row.host !== "home" ? <span className="size-1.5 shrink-0 rounded-full" style={{ background: hosts[row.host].color }} title={hosts[row.host].name} /> : null}
                                        <span className="shrink-0 font-jetbrains text-[10px] tabular-nums">
                                            <span style={{ color: c.add }}>+{compact(row.added)}</span> <span style={{ color: c.del }}>-{compact(row.removed)}</span>
                                        </span>
                                    </button>
                                );
                            })}
                        </section>
                    );
                })}
            </div>
            <div className="flex h-9 shrink-0 items-center gap-3 border-t px-3.5 text-[11px]" style={{ borderColor: c.line, color: c.mute }}>
                {(["home", "this", "work"] as const).map((id) => (
                    <span key={id} className="flex items-center gap-1.5">
                        <span className="size-1.5 rounded-full" style={{ background: hosts[id].color }} />
                        {hosts[id].short}
                    </span>
                ))}
                <button type="button" className="ml-auto rounded p-1 hover:bg-white/[0.05]" aria-label="Settings">
                    <Settings className="size-3.5" />
                </button>
            </div>
        </aside>
    );
}

// Center: the timeline ----------------------------------------------------------

function DiffStat({ added, removed }: { added: number; removed: number }) {
    return (
        <span className="shrink-0 font-jetbrains text-[11px] tabular-nums">
            <span style={{ color: c.add }}>+{added}</span> <span style={{ color: c.del }}>-{removed}</span>
        </span>
    );
}

function ApprovalButtons({ large = false }: { large?: boolean }) {
    const { approval, answerApproval } = useIde();
    const size = large ? "h-8 px-3.5 text-[13px]" : "h-7 px-3 text-[12px]";
    if (approval !== "pending") {
        return (
            <div className="flex items-center gap-2 text-[12.5px]" style={{ color: approval === "denied" ? c.del : c.add }}>
                {approval === "denied" ? <XCircle className="size-3.5" /> : <Check className="size-3.5" />}
                {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
            </div>
        );
    }
    return (
        <div className="flex items-center gap-1.5">
            <button type="button" onClick={() => answerApproval("allowed")} className={`rounded-md font-semibold hover:brightness-110 ${size}`} style={{ background: c.teal, color: "#04201c" }}>
                Allow
            </button>
            <button type="button" onClick={() => answerApproval("always")} className={`rounded-md border font-medium hover:bg-white/[0.06] ${size}`} style={{ borderColor: c.line, color: c.text }}>
                Always allow
            </button>
            <button type="button" onClick={() => answerApproval("denied")} className={`rounded-md font-medium hover:bg-white/[0.06] ${size}`} style={{ color: c.soft }}>
                Deny
            </button>
        </div>
    );
}

function ToolPreview({ call }: { call: ToolCall }) {
    let rows: { sign: string; text: string; color: string }[] = [];
    if (call.kind === "edit") {
        const diff = changes.find((item) => item.path === call.path)?.diff ?? [];
        rows = diff
            .filter((line) => line.kind === "add" || line.kind === "del")
            .slice(0, 3)
            .map((line) => ({ sign: line.kind === "add" ? "+" : "-", text: line.text.trim(), color: line.kind === "add" ? c.add : c.del }));
    } else if (call.kind === "read") {
        rows = (fileContents[call.path] ?? "")
            .split("\n")
            .slice(0, 3)
            .map((text, index) => ({ sign: String(index + 1), text, color: c.faint }));
    } else if (call.kind === "search") {
        rows = searchProject(call.query)
            .slice(0, 3)
            .map((file) => ({ sign: String(file.matches.length), text: file.path, color: c.faint }));
    } else {
        rows = [{ sign: call.ok ? "ok" : "!", text: call.result, color: call.ok ? c.add : c.del }];
    }
    return (
        <div className="mt-1.5 overflow-hidden rounded-md border py-1 font-jetbrains text-[11px] leading-[17px]" style={{ borderColor: c.lineSoft, background: c.sunk }}>
            {rows.map((row, index) => (
                <div key={index} className="flex gap-2 px-2.5">
                    <span className="w-4 shrink-0 select-none text-right tabular-nums" style={{ color: row.color }}>
                        {row.sign}
                    </span>
                    <span className="truncate" style={{ color: c.soft }}>
                        {row.text}
                    </span>
                </div>
            ))}
        </div>
    );
}

function StepContent({ step, selected }: { step: Step; selected: boolean }) {
    const { openTools } = useIde();
    const body = step.body;
    if (body.kind === "prompt") {
        return (
            <div className="rounded-lg border px-3 py-2.5 text-[13.5px] leading-[1.6]" style={{ borderColor: selected ? c.tealLine : c.line, background: c.raised, color: c.text }}>
                <RichText text={body.text} />
            </div>
        );
    }
    if (body.kind === "thought") {
        return (
            <div className="flex h-[26px] items-center gap-2 text-[12.5px]">
                <span className="shrink-0" style={{ color: c.mute }}>
                    Thought for {body.seconds}s
                </span>
                <span className="truncate italic" style={{ color: c.faint }}>
                    {body.text}
                </span>
            </div>
        );
    }
    if (body.kind === "reply") {
        return (
            <RichText
                text={body.text}
                className="space-y-1.5 py-[3px] text-[13.5px] leading-[1.62]"
                codeClassName="rounded-[4px] bg-[rgba(148,170,190,0.12)] px-1.5 py-px font-jetbrains text-[12px] text-[#e7eef4]"
                linkClassName="rounded-[4px] bg-[rgba(45,212,191,0.10)] px-1.5 py-px font-jetbrains text-[12px] text-[#5fe3d1] shadow-[inset_0_0_0_1px_rgba(45,212,191,0.28)] hover:bg-[rgba(45,212,191,0.2)]"
                bulletClassName="text-[#4d5b68]"
            />
        );
    }
    if (body.kind === "approval") {
        const host = hosts[body.block.host];
        return (
            <div className="rounded-lg border" style={{ borderColor: "rgba(232,178,78,0.4)", background: "rgba(232,178,78,0.05)" }}>
                <div className="flex items-center gap-2 px-3 pt-2.5 text-[12.5px]" style={{ color: c.soft }}>
                    <span className="font-space-grotesk font-medium" style={{ color: c.amber }}>
                        Needs you
                    </span>
                    {body.block.title} on
                    <span className="flex items-center gap-1.5 font-medium" style={{ color: c.text }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                    </span>
                </div>
                <div className="mx-3 mt-2 rounded-md border px-2.5 py-1.5 font-jetbrains text-[12px]" style={{ borderColor: c.line, background: c.sunk, color: c.text }}>
                    <span style={{ color: c.faint }}>$ </span>
                    {body.block.command}
                </div>
                <div className="px-3 py-2.5">
                    <ApprovalButtons />
                </div>
            </div>
        );
    }
    const call = body.call;
    const previews = step.groupKey ? openTools.has(step.groupKey) : false;
    return (
        <div>
            <div className="flex h-[26px] items-center gap-2 text-[12.5px]">
                <span className="w-[58px] shrink-0 font-space-grotesk font-medium" style={{ color: selected ? c.teal : c.soft }}>
                    {call.kind === "read" ? "Read" : call.kind === "search" ? "Search" : call.kind === "edit" ? "Edit" : "Run"}
                </span>
                {call.kind === "search" ? (
                    <span className="truncate font-jetbrains text-[12px]" style={{ color: c.text }}>
                        {call.query}
                    </span>
                ) : call.kind === "bash" ? (
                    <span className="truncate font-jetbrains text-[12px]" style={{ color: c.text }}>
                        {call.command}
                    </span>
                ) : (
                    <span className="flex min-w-0 items-baseline gap-2">
                        <span className="shrink-0 font-jetbrains text-[12px]" style={{ color: c.text }}>
                            {baseName(call.path)}
                        </span>
                        <span className="truncate font-jetbrains text-[10.5px]" style={{ color: c.faint }}>
                            {dirName(call.path)}
                        </span>
                    </span>
                )}
                <span className="ml-auto flex shrink-0 items-center gap-2 pl-2 font-jetbrains text-[11px] tabular-nums" style={{ color: c.mute }}>
                    {call.kind === "read" ? `L${call.lines}` : null}
                    {call.kind === "search" ? `${call.hits} hits` : null}
                    {call.kind === "edit" ? <DiffStat added={call.added} removed={call.removed} /> : null}
                    {call.kind === "bash" ? (
                        <>
                            <span className="flex items-center gap-1" style={{ color: call.ok ? c.add : c.del }}>
                                {call.ok ? <Check className="size-3" /> : <X className="size-3" />}
                                {call.result}
                            </span>
                            <span style={{ color: c.faint }}>{call.seconds}s</span>
                        </>
                    ) : null}
                </span>
            </div>
            {previews ? <ToolPreview call={call} /> : null}
        </div>
    );
}

function TimelineView({ steps, selectedId, onSelect, rowRefs }: { steps: Step[]; selectedId: string | null; onSelect: (id: string) => void; rowRefs: React.RefObject<Map<string, HTMLDivElement>> }) {
    const { chat, openTools, toggleTools, approval } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    const grid = "grid grid-cols-[72px_28px_minmax(0,1fr)]";
    const rail = <span className="absolute inset-y-0 left-1/2 w-px -translate-x-1/2" style={{ background: c.line }} />;
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto">
            <div className="pb-6 pr-5 pt-3">
                {steps.length === 0 ? (
                    <div className="px-8 pt-24 text-center text-[13px]" style={{ color: c.mute }}>
                        New chat in {terminalCwd}. The first prompt starts the timeline.
                    </div>
                ) : null}
                {steps.map((step, index) => {
                    const selected = step.id === selectedId;
                    const Icon = stepIcon(step.body);
                    const kind = step.body.kind;
                    const pending = kind === "approval" && approval === "pending";
                    const quiet = kind === "thought" || kind === "tool";
                    return (
                        <div key={step.id}>
                            {step.turn ? (
                                <div className={`${grid} mt-1`}>
                                    <span />
                                    <span className="relative">{rail}</span>
                                    <div className="flex items-center gap-2 pb-1 pl-2.5 pt-2.5">
                                        <Label>{step.turn.model}</Label>
                                        <span className="h-px flex-1" style={{ background: c.lineSoft }} />
                                        <span className="font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                            {step.turn.steps} {step.turn.steps === 1 ? "step" : "steps"}
                                            {step.turn.seconds ? `, ${step.turn.seconds}s` : ""}
                                        </span>
                                    </div>
                                </div>
                            ) : null}
                            {kind === "prompt" ? (
                                <div className={`${grid} ${index > 0 ? "mt-1" : ""}`}>
                                    <span />
                                    <span className="relative">{index > 0 ? rail : null}</span>
                                    <div className="pb-1 pl-2.5 pt-2.5">
                                        <Label>You</Label>
                                    </div>
                                </div>
                            ) : null}
                            {step.group ? (
                                <div className={grid}>
                                    <span />
                                    <span className="relative">{rail}</span>
                                    <div className="flex items-center gap-2 pl-2.5 pt-1">
                                        <span className="text-[11px]" style={{ color: c.faint }}>
                                            {step.group.summary}
                                        </span>
                                        <button
                                            type="button"
                                            onClick={() => step.group && toggleTools(step.group.key)}
                                            className="flex items-center gap-1 rounded px-1 py-px text-[11px] hover:bg-white/[0.05]"
                                            style={{ color: c.mute }}
                                        >
                                            <ChevronRight className={`size-3 transition-transform ${openTools.has(step.group.key) ? "rotate-90" : ""}`} />
                                            {openTools.has(step.group.key) ? "Hide previews" : "Show previews"}
                                        </button>
                                    </div>
                                </div>
                            ) : null}
                            <div
                                ref={(element) => {
                                    if (element) rowRefs.current.set(step.id, element);
                                    else rowRefs.current.delete(step.id);
                                }}
                                role="button"
                                tabIndex={0}
                                aria-pressed={selected}
                                onClick={(event) => {
                                    // File links and approval buttons act on their own, without moving the selection.
                                    if (!(event.target as HTMLElement).closest("button")) onSelect(step.id);
                                }}
                                onKeyDown={(event) => {
                                    if (event.key === "Enter" && event.target === event.currentTarget) onSelect(step.id);
                                }}
                                className={`group ${grid} cursor-pointer outline-none`}
                            >
                                <span className="pr-2.5 pt-[11px] text-right font-jetbrains text-[10.5px] leading-4 tabular-nums" style={{ color: selected ? c.teal : c.faint }}>
                                    {step.at}
                                </span>
                                <span className="relative flex justify-center">
                                    {index === steps.length - 1 && chat.state !== "working" ? (
                                        <span className="absolute left-1/2 top-0 h-4 w-px -translate-x-1/2" style={{ background: c.line }} />
                                    ) : index === 0 ? (
                                        <span className="absolute bottom-0 left-1/2 top-4 w-px -translate-x-1/2" style={{ background: c.line }} />
                                    ) : (
                                        rail
                                    )}
                                    <span
                                        className={`relative flex items-center justify-center rounded-full transition-colors ${quiet ? "mt-[9px] size-5" : "mt-[7px] size-6"}`}
                                        style={{
                                            background: selected ? c.teal : kind === "prompt" ? c.text : pending ? c.amber : c.bg,
                                            color: selected ? "#04201c" : kind === "prompt" || pending ? c.bg : quiet ? c.mute : c.soft,
                                            boxShadow: selected || kind === "prompt" || pending ? `0 0 0 3px ${c.bg}` : `inset 0 0 0 1px ${c.line}, 0 0 0 3px ${c.bg}`,
                                        }}
                                    >
                                        <Icon className={quiet ? "size-[11px]" : "size-3"} strokeWidth={2.2} />
                                    </span>
                                </span>
                                <div className="min-w-0 py-[3px]">
                                    <div
                                        className="rounded-lg px-2.5 py-[3px] transition-colors group-hover:bg-white/[0.025]"
                                        style={{ background: selected ? c.tealSoft : undefined, boxShadow: selected ? `inset 0 0 0 1px ${c.tealLine}` : undefined }}
                                    >
                                        <StepContent step={step} selected={selected} />
                                    </div>
                                </div>
                            </div>
                        </div>
                    );
                })}
                {chat.state === "working" ? (
                    <div className={grid}>
                        <span className="pr-2.5 pt-[9px] text-right font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.teal }}>
                            now
                        </span>
                        <span className="relative flex justify-center">
                            <span className="absolute left-1/2 top-0 h-3 w-px -translate-x-1/2" style={{ background: c.line }} />
                            <span className="ide-pulse relative mt-[11px] size-2.5 rounded-full" style={{ background: c.teal, boxShadow: `0 0 0 3px ${c.bg}` }} />
                        </span>
                        <div className="py-[7px] pl-2.5 text-[12.5px]" style={{ color: c.soft }}>
                            Working
                        </div>
                    </div>
                ) : null}
            </div>
        </div>
    );
}

function Scrubber({ steps, selectedId, onSelect }: { steps: Step[]; selectedId: string | null; onSelect: (id: string) => void }) {
    const edits = steps.filter((step) => step.body.kind === "tool" && step.body.call.kind === "edit").length;
    const tools = steps.filter((step) => step.body.kind === "tool").length;
    return (
        <div className="flex h-9 shrink-0 items-center gap-3 border-b pl-4 pr-5" style={{ borderColor: c.line, background: c.panel }}>
            <span className="font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                {steps[0]?.at ?? "0:00:00"}
            </span>
            <div className="flex h-full min-w-0 flex-1 items-center gap-[3px]">
                {steps.map((step) => {
                    const selected = step.id === selectedId;
                    const kind = step.body.kind;
                    const tall = kind === "prompt" || kind === "approval";
                    return (
                        <button
                            key={step.id}
                            type="button"
                            onClick={() => onSelect(step.id)}
                            title={`${step.at}  ${stepKind(step.body)}`}
                            aria-label={`${stepKind(step.body)} at ${step.at}`}
                            className="group flex h-full min-w-0 flex-1 items-center"
                        >
                            <span
                                className="w-full rounded-full transition-all group-hover:brightness-150"
                                style={{
                                    height: selected ? 14 : tall ? 10 : 4,
                                    background: selected ? c.teal : kind === "prompt" ? c.soft : kind === "approval" ? c.amber : kind === "reply" ? c.mute : c.faint,
                                }}
                            />
                        </button>
                    );
                })}
            </div>
            <span className="font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                {steps.at(-1)?.at ?? "0:00:00"}
            </span>
            <span className="h-3.5 w-px" style={{ background: c.line }} />
            <span className="text-[11px] tabular-nums" style={{ color: c.mute }}>
                {steps.length} events, {tools} tool calls, {edits} edits
            </span>
        </div>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const host = hosts[workspace.host];
    return (
        <div className="shrink-0 pb-4 pl-4 pr-5">
            <div className="rounded-xl border" style={{ borderColor: c.line, background: c.raised }}>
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
                    placeholder="Add the next prompt to the timeline, @ for files, / for skills"
                    className="block w-full resize-none bg-transparent px-3.5 pt-3 text-[13.5px] leading-[1.55] outline-none placeholder:text-[#5d6b78]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex items-center gap-0.5 px-2 pb-2 pt-0.5 text-[12px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex h-7 items-center gap-1.5 rounded-md px-2 hover:bg-white/[0.06]" style={{ color: c.soft, background: menu === "model" ? "rgba(255,255,255,0.06)" : undefined }}>
                        <span className="font-space-grotesk font-medium" style={{ color: c.text }}>
                            {model.name}
                        </span>
                        <ChevronDown className="size-3" />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex h-7 items-center gap-1.5 rounded-md px-2 hover:bg-white/[0.06]" style={{ color: c.soft, background: menu === "effort" ? "rgba(255,255,255,0.06)" : undefined }}>
                        {effort}
                        <ChevronDown className="size-3" />
                    </button>
                    <button type="button" className="flex size-7 items-center justify-center rounded-md hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Attach">
                        <Paperclip className="size-3.5" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 pr-1 text-[11.5px]" style={{ color: c.mute }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                    </span>
                    <button type="button" className="flex size-7 items-center justify-center rounded-md hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Dictate">
                        <Mic className="size-4" />
                    </button>
                    <button type="button" onClick={send} className="ml-1 flex size-7 items-center justify-center rounded-md" style={{ background: draft.trim() ? c.teal : c.hover, color: draft.trim() ? "#04201c" : c.mute }} aria-label="Send">
                        <ArrowUp className="size-4" />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+6px)] left-1 z-30 w-[296px] rounded-xl border p-1.5 shadow-[0_18px_50px_-10px_rgba(0,0,0,0.7)]" style={{ background: c.raised, borderColor: c.line }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent) => (
                                <div key={agent}>
                                    <div className="px-2.5 pb-1 pt-2">
                                        <Label>{agent}</Label>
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
                                                style={{ background: item.id === model.id ? c.tealSoft : undefined }}
                                            >
                                                <span className="flex-1">
                                                    <span className="block text-[13px]" style={{ color: c.text }}>
                                                        {item.name}
                                                    </span>
                                                    <span className="block text-[11px]" style={{ color: c.mute }}>
                                                        {item.note}
                                                    </span>
                                                </span>
                                                {item.id === model.id ? <Check className="size-3.5" style={{ color: c.teal }} /> : null}
                                            </button>
                                        ))}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+6px)] left-[88px] z-30 w-[176px] rounded-xl border p-1.5 shadow-[0_18px_50px_-10px_rgba(0,0,0,0.7)]" style={{ background: c.raised, borderColor: c.line }}>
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
                                    {item === effort ? <Check className="size-3.5" style={{ color: c.teal }} /> : null}
                                </button>
                            ))}
                        </div>
                    ) : null}
                </div>
            </div>
        </div>
    );
}

// Right: detail, editor, files, changes, search, checks -------------------------

function DiffBlock({ change }: { change: Change }) {
    const { openFile } = useIde();
    return (
        <div className="min-w-max py-1.5 font-jetbrains text-[11.5px] leading-[20px]">
            {change.diff.map((line, index) =>
                line.kind === "hunk" ? (
                    <div key={index} className="mb-0.5 mt-1 whitespace-pre px-3 first:mt-0" style={{ color: c.mute, background: c.lineSoft }}>
                        {line.text}
                    </div>
                ) : (
                    <button
                        key={index}
                        type="button"
                        onClick={() => openFile(change.path, line.newLine ?? line.oldLine)}
                        title="Open the file at this line"
                        className="flex w-full whitespace-pre text-left hover:brightness-125"
                        style={{
                            background: line.kind === "add" ? "rgba(95,211,154,0.10)" : line.kind === "del" ? "rgba(242,128,122,0.10)" : undefined,
                            color: line.kind === "add" ? "#c4efd9" : line.kind === "del" ? "#f7c5c1" : c.soft,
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
                        <span className="pr-4">{line.text}</span>
                    </button>
                ),
            )}
        </div>
    );
}

function TerminalLines({ id }: { id: string }) {
    const { workspace } = useIde();
    const terminal = terminals.find((item) => item.id === id) ?? terminals[0];
    return (
        <>
            {terminal.lines.map((line, index) =>
                line.kind === "prompt" ? (
                    <div key={index} className="mt-1.5 whitespace-pre-wrap first:mt-0">
                        <span style={{ color: hosts[terminal.host].color }}>{terminalCwd}</span>
                        <span style={{ color: c.faint }}> git:(</span>
                        <span style={{ color: c.teal }}>{workspace.branch}</span>
                        <span style={{ color: c.faint }}>)</span> <span style={{ color: c.text }}>{line.text}</span>
                    </div>
                ) : (
                    <div key={index} className="min-h-[18px] whitespace-pre-wrap" style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.faint : line.kind === "head" ? c.text : c.soft }}>
                        {line.text}
                    </div>
                ),
            )}
        </>
    );
}

function OpenButton({ path, line, label = "Open file" }: { path: string; line?: number; label?: string }) {
    const { openFile } = useIde();
    return (
        <button type="button" onClick={() => openFile(path, line)} className="flex h-7 shrink-0 items-center gap-1.5 rounded-md border px-2.5 text-[12px] font-medium hover:bg-white/[0.05]" style={{ borderColor: c.line, color: c.text }}>
            <ArrowUpRight className="size-3.5" style={{ color: c.teal }} /> {label}
        </button>
    );
}

function DetailBody({ step }: { step: Step }) {
    const { setQuery, openSearch, setTerminalId, chat } = useIde();
    const body = step.body;
    const pad = "px-4 py-4";
    if (body.kind === "prompt" || body.kind === "reply") {
        const links = [...body.text.matchAll(/\[\[((?:[^\]]|\](?!\]))+?):(\d+)\]\]/g)].map((match) => ({ path: match[1], line: Number(match[2]) }));
        return (
            <div className={`min-h-0 flex-1 overflow-y-auto ${pad}`}>
                <RichText
                    text={body.text}
                    className="space-y-2 text-[14.5px] leading-[1.65]"
                    codeClassName="rounded-[4px] bg-[rgba(148,170,190,0.12)] px-1.5 py-px font-jetbrains text-[12.5px] text-[#e7eef4]"
                    linkClassName="rounded-[4px] bg-[rgba(45,212,191,0.10)] px-1.5 py-px font-jetbrains text-[12.5px] text-[#5fe3d1] shadow-[inset_0_0_0_1px_rgba(45,212,191,0.28)] hover:bg-[rgba(45,212,191,0.2)]"
                    bulletClassName="text-[#4d5b68]"
                />
                {links.length ? (
                    <div className="mt-5">
                        <Label>Files in this reply</Label>
                        <div className="mt-2 space-y-1">
                            {links.map((link) => (
                                <div key={`${link.path}:${link.line}`} className="flex items-center gap-2 rounded-md border py-1.5 pl-2.5 pr-1.5" style={{ borderColor: c.lineSoft, background: c.panel }}>
                                    <FileIcon path={link.path} />
                                    <span className="font-jetbrains text-[12px]" style={{ color: c.text }}>
                                        {baseName(link.path)}:{link.line}
                                    </span>
                                    <span className="min-w-0 flex-1 truncate font-jetbrains text-[11px]" style={{ color: c.faint }}>
                                        {dirName(link.path)}
                                    </span>
                                    <OpenButton path={link.path} line={link.line} label="Open" />
                                </div>
                            ))}
                        </div>
                    </div>
                ) : null}
            </div>
        );
    }
    if (body.kind === "thought") {
        return (
            <div className={pad}>
                <p className="border-l-2 pl-3.5 text-[14.5px] italic leading-[1.65]" style={{ borderColor: c.tealLine, color: c.soft }}>
                    {body.text}
                </p>
                <p className="mt-3 text-[12px]" style={{ color: c.mute }}>
                    {chat.model} thought for {body.seconds}s before the first tool call.
                </p>
            </div>
        );
    }
    if (body.kind === "approval") {
        const host = hosts[body.block.host];
        return (
            <div className={pad}>
                <div className="rounded-xl border p-4" style={{ borderColor: "rgba(232,178,78,0.4)", background: "rgba(232,178,78,0.05)" }}>
                    <div className="flex items-center gap-2 text-[13px]" style={{ color: c.soft }}>
                        {body.block.title} on
                        <span className="flex items-center gap-1.5 font-medium" style={{ color: c.text }}>
                            <span className="size-2 rounded-full" style={{ background: host.color }} /> {host.name}
                        </span>
                    </div>
                    <div className="mt-3 rounded-lg border px-3.5 py-3 font-jetbrains text-[13.5px]" style={{ borderColor: c.line, background: c.sunk, color: c.text }}>
                        <span style={{ color: c.faint }}>$ </span>
                        {body.block.command}
                    </div>
                    <div className="mt-4 flex items-center justify-between">
                        <ApprovalButtons large />
                        <span className="flex items-center gap-1.5 text-[11.5px]" style={{ color: c.mute }}>
                            <Kbd>{"↵"}</Kbd> allow <Kbd>esc</Kbd> deny
                        </span>
                    </div>
                </div>
                <p className="mt-3 text-[12px] leading-[1.6]" style={{ color: c.mute }}>
                    The timeline waits at this step. The command runs in <span style={{ color: c.soft }}>{terminalCwd}</span> on {host.name}.
                </p>
            </div>
        );
    }
    const call = body.call;
    if (call.kind === "edit") {
        const change = changes.find((item) => item.path === call.path);
        return (
            <div className="min-h-0 flex-1 overflow-auto" style={{ background: c.sunk }}>
                {change ? <DiffBlock change={change} /> : null}
            </div>
        );
    }
    if (call.kind === "read") {
        return (
            <div className="min-h-0 flex-1 overflow-auto" style={{ background: c.sunk }}>
                <CodeView path={call.path} theme={codeTheme} className="font-jetbrains text-[12.5px] leading-[20px]" gutterWidth={48} padTop={10} />
            </div>
        );
    }
    if (call.kind === "search") {
        const found = searchProject(call.query);
        return (
            <div className="flex min-h-0 flex-1 flex-col">
                <div className="flex items-center gap-2 px-4 pb-2 pt-3 text-[12px]" style={{ color: c.mute }}>
                    <span className="tabular-nums">
                        {call.hits} hits in {found.length} files
                    </span>
                    <button
                        type="button"
                        onClick={() => {
                            setQuery(call.query);
                            openSearch();
                        }}
                        className="ml-auto flex h-7 items-center gap-1.5 rounded-md border px-2.5 text-[12px] font-medium hover:bg-white/[0.05]"
                        style={{ borderColor: c.line, color: c.text }}
                    >
                        <Search className="size-3.5" style={{ color: c.teal }} /> Search again
                    </button>
                </div>
                <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                    <SearchResults files={found} />
                </div>
            </div>
        );
    }
    const terminal = terminals.find((item) => item.lines[0]?.kind === "prompt" && item.lines[0].text === call.command);
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex items-center gap-3 px-4 py-3 text-[12px]" style={{ color: c.mute }}>
                <span className="flex items-center gap-1.5" style={{ color: call.ok ? c.add : c.del }}>
                    {call.ok ? <Check className="size-3.5" /> : <XCircle className="size-3.5" />} {call.result}
                </span>
                <span className="font-jetbrains tabular-nums">{call.seconds}s</span>
                {terminal ? (
                    <button type="button" onClick={() => setTerminalId(terminal.id)} className="ml-auto flex h-7 items-center gap-1.5 rounded-md border px-2.5 text-[12px] font-medium hover:bg-white/[0.05]" style={{ borderColor: c.line, color: c.text }}>
                        <TerminalSquare className="size-3.5" style={{ color: c.teal }} /> Show in terminal
                    </button>
                ) : null}
            </div>
            <div className="mx-4 mb-4 min-h-0 flex-1 overflow-y-auto rounded-lg border px-3.5 py-3 font-jetbrains text-[12px] leading-[18px]" style={{ borderColor: c.line, background: c.sunk }}>
                {terminal ? (
                    <TerminalLines id={terminal.id} />
                ) : (
                    <>
                        <div style={{ color: c.text }}>
                            <span style={{ color: c.faint }}>$ </span>
                            {call.command}
                        </div>
                        <div style={{ color: call.ok ? c.add : c.del }}>{call.result}</div>
                    </>
                )}
            </div>
        </div>
    );
}

function DetailPane({ steps, step, onSelect }: { steps: Step[]; step: Step | undefined; onSelect: (id: string) => void }) {
    if (!step) {
        return (
            <div className="flex flex-1 items-center justify-center px-10 text-center text-[13px]" style={{ color: c.mute }}>
                Pick a step on the timeline to see what happened there.
            </div>
        );
    }
    const index = steps.indexOf(step);
    const body = step.body;
    const Icon = stepIcon(body);
    const path = body.kind === "tool" && (body.call.kind === "edit" || body.call.kind === "read") ? body.call.path : null;
    let title = "";
    if (body.kind === "prompt") title = "Your prompt";
    else if (body.kind === "thought") title = `Thought for ${body.seconds}s`;
    else if (body.kind === "reply") title = "Agent reply";
    else if (body.kind === "approval") title = body.block.title;
    else if (body.call.kind === "search") title = body.call.query;
    else if (body.call.kind === "bash") title = body.call.command;
    else title = baseName(body.call.path);
    const mono = body.kind === "tool";
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 border-b px-4 pb-3 pt-3" style={{ borderColor: c.line }}>
                <div className="flex items-center gap-2">
                    <span className="flex size-5 items-center justify-center rounded-full" style={{ background: c.teal, color: "#04201c" }}>
                        <Icon className="size-[11px]" strokeWidth={2.2} />
                    </span>
                    <span className="font-space-grotesk text-[11px] font-medium uppercase tracking-[0.1em]" style={{ color: c.teal }}>
                        {stepKind(body)}
                    </span>
                    <span className="font-jetbrains text-[11px] tabular-nums" style={{ color: c.mute }}>
                        {step.at}
                    </span>
                    <span className="ml-auto text-[11px] tabular-nums" style={{ color: c.mute }}>
                        Step {index + 1} of {steps.length}
                    </span>
                    <span className="flex">
                        <button type="button" disabled={index === 0} onClick={() => onSelect(steps[index - 1].id)} className="rounded-l-md border p-1 hover:bg-white/[0.05] disabled:opacity-30" style={{ borderColor: c.line, color: c.soft }} aria-label="Previous step">
                            <ChevronLeft className="size-3.5" />
                        </button>
                        <button type="button" disabled={index === steps.length - 1} onClick={() => onSelect(steps[index + 1].id)} className="-ml-px rounded-r-md border p-1 hover:bg-white/[0.05] disabled:opacity-30" style={{ borderColor: c.line, color: c.soft }} aria-label="Next step">
                            <ChevronRight className="size-3.5" />
                        </button>
                    </span>
                </div>
                <div className="mt-2.5 flex items-center gap-3">
                    <div className="min-w-0 flex-1">
                        <div className={`truncate text-[16px] font-medium leading-6 ${mono ? "font-jetbrains text-[14.5px]" : "font-space-grotesk"}`} style={{ color: c.text }}>
                            {title}
                        </div>
                        {body.kind === "tool" ? (
                            <div className="mt-0.5 flex items-center gap-2 truncate font-jetbrains text-[11px]" style={{ color: c.mute }}>
                                {body.call.kind === "edit" ? (
                                    <>
                                        {dirName(body.call.path)} <DiffStat added={body.call.added} removed={body.call.removed} />
                                    </>
                                ) : null}
                                {body.call.kind === "read" ? `${dirName(body.call.path)}, lines ${body.call.lines}` : null}
                                {body.call.kind === "search" ? "Search in all files" : null}
                                {body.call.kind === "bash" ? `Ran in ${terminalCwd}` : null}
                            </div>
                        ) : null}
                    </div>
                    {path ? <OpenButton path={path} line={body.kind === "tool" && body.call.kind === "read" ? Number(body.call.lines.split("-")[0]) : undefined} /> : null}
                </div>
            </div>
            <DetailBody step={step} />
        </div>
    );
}

function EditorPane() {
    const { openFiles, activeFile, openFile, closeFile, canGoBack, goBack } = useIde();
    if (!activeFile) {
        return (
            <div className="flex flex-1 items-center justify-center px-10 text-center text-[13px]" style={{ color: c.mute }}>
                No file is open. Pick one in Files or click a file link on the timeline.
            </div>
        );
    }
    const segments = activeFile.split("/");
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex h-9 shrink-0 items-stretch overflow-x-auto border-b" style={{ borderColor: c.line, background: c.panel }}>
                {openFiles.map((path) => {
                    const active = path === activeFile;
                    return (
                        <div key={path} className="group relative flex shrink-0 items-center gap-1.5 border-r pl-3 pr-1.5 text-[12px]" style={{ borderColor: c.lineSoft, color: active ? c.text : c.mute, background: active ? c.bg : undefined }}>
                            <button type="button" onClick={() => openFile(path)} className="flex items-center gap-1.5">
                                <FileIcon path={path} />
                                <span className="font-jetbrains">{baseName(path)}</span>
                            </button>
                            <button type="button" onClick={() => closeFile(path)} className={`rounded p-0.5 hover:bg-white/10 group-hover:opacity-100 ${active ? "opacity-70" : "opacity-0"}`} aria-label={`Close ${baseName(path)}`}>
                                <X className="size-3" />
                            </button>
                            {active ? <span className="absolute inset-x-0 top-0 h-[2px]" style={{ background: c.teal }} /> : null}
                        </div>
                    );
                })}
            </div>
            <div className="flex h-8 shrink-0 items-center gap-1 border-b px-2.5 text-[11.5px]" style={{ borderColor: c.lineSoft, color: c.mute }}>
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
                <span className="ml-auto flex shrink-0 items-center gap-1.5 pl-3" style={{ color: c.faint }}>
                    <Kbd>{"⌘"}</Kbd> click a name to open it
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto" style={{ background: c.bg }}>
                <CodeView path={activeFile} theme={codeTheme} className="font-jetbrains text-[12.5px] leading-[20px]" gutterWidth={48} padTop={10} />
            </div>
            <div className="flex h-6 shrink-0 items-center gap-4 border-t px-3 text-[10.5px]" style={{ borderColor: c.lineSoft, color: c.mute }}>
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
                            className="flex h-[26px] w-full items-center gap-1.5 rounded pr-2.5 text-left text-[12.5px] hover:bg-white/[0.04]"
                            style={{ paddingLeft: 8 + depth * 14, background: active ? c.tealSoft : undefined, color: node.mark ? c.text : c.soft }}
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

function SearchResults({ files }: { files: ReturnType<typeof searchProject> }) {
    const { openFile } = useIde();
    return (
        <>
            {files.map((file) => (
                <div key={file.path} className="mb-2">
                    <div className="flex items-center gap-1.5 px-2 py-1 text-[12.5px]" style={{ color: c.text }}>
                        <FileIcon path={file.path} />
                        <span className="shrink-0">{baseName(file.path)}</span>
                        <span className="truncate font-jetbrains text-[10.5px]" style={{ color: c.faint }}>
                            {dirName(file.path)}
                        </span>
                        <span className="ml-auto rounded px-1.5 font-jetbrains text-[10.5px] tabular-nums" style={{ background: c.raised, color: c.soft }}>
                            {file.matches.length}
                        </span>
                    </div>
                    {file.matches.map((match) => (
                        <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex w-full items-baseline gap-2.5 rounded py-[3px] pl-7 pr-2 text-left hover:bg-white/[0.04]">
                            <span className="w-5 shrink-0 text-right font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                {match.line}
                            </span>
                            <span className="truncate font-jetbrains text-[12px]" style={{ color: c.soft }}>
                                <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-sm bg-[rgba(45,212,191,0.22)] text-[#8ff0e2]" />
                            </span>
                        </button>
                    ))}
                </div>
            ))}
        </>
    );
}

function SearchPane() {
    const { query, setQuery, results, resultCount } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="px-3 pb-2 pt-3">
                <div className="flex h-9 items-center gap-2 rounded-lg border px-3 focus-within:border-[rgba(45,212,191,0.55)]" style={{ borderColor: c.line, background: c.sunk }}>
                    <Search className="size-3.5" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-jetbrains text-[12.5px] outline-none placeholder:text-[#4d5b68]"
                        style={{ color: c.text }}
                    />
                    <Kbd>{"⌘⇧"}F</Kbd>
                </div>
                <div className="mt-2 px-1 text-[11.5px] tabular-nums" style={{ color: c.mute }}>
                    {resultCount} results in {results.length} files
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                <SearchResults files={results} />
            </div>
        </div>
    );
}

function ChangesPane() {
    const { selectedChange, setSelectedChange } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 space-y-px border-b p-2" style={{ borderColor: c.line }}>
                {changes.map((item) => (
                    <button
                        key={item.path}
                        type="button"
                        onClick={() => setSelectedChange(item.path)}
                        className="flex h-[30px] w-full items-center gap-2 rounded-md px-2 text-left text-[12.5px] hover:bg-white/[0.04]"
                        style={{ background: item.path === change.path ? c.hover : undefined }}
                    >
                        <FileIcon path={item.path} />
                        <span className="shrink-0" style={{ color: c.text }}>
                            {baseName(item.path)}
                        </span>
                        <span className="truncate font-jetbrains text-[10.5px]" style={{ color: c.faint }}>
                            {dirName(item.path)}
                        </span>
                        <span className="ml-auto">
                            <DiffStat added={item.added} removed={item.removed} />
                        </span>
                    </button>
                ))}
            </div>
            <div className="min-h-0 flex-1 overflow-auto" style={{ background: c.sunk }}>
                <DiffBlock change={change} />
            </div>
        </div>
    );
}

function ChecksPane() {
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <div className="min-h-0 flex-1 overflow-y-auto p-3">
            <div className="px-1 pb-2 text-[11.5px] tabular-nums" style={{ color: c.mute }}>
                {passed} of {checks.length} passed
            </div>
            {checks.map((check) => (
                <div key={check.name} className="flex h-9 items-center gap-2.5 border-t px-1 text-[12.5px]" style={{ borderColor: c.lineSoft }}>
                    {check.state === "passed" ? (
                        <Check className="size-3.5" style={{ color: c.add }} />
                    ) : check.state === "running" ? (
                        <CircleDashed className="ide-pulse size-3.5" style={{ color: c.teal }} />
                    ) : check.state === "failed" ? (
                        <XCircle className="size-3.5" style={{ color: c.del }} />
                    ) : (
                        <CircleSlash className="size-3.5" style={{ color: c.faint }} />
                    )}
                    <span style={{ color: check.state === "skipped" ? c.mute : c.text }}>{check.name}</span>
                    <span className="ml-auto font-jetbrains text-[11px] tabular-nums" style={{ color: check.state === "running" ? c.teal : c.faint }}>
                        {check.state === "skipped" ? "skipped" : check.state === "running" ? `running, ${check.duration}` : check.duration}
                    </span>
                </div>
            ))}
        </div>
    );
}

function TerminalPanel() {
    const { terminalId, setTerminalId } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    return (
        <div className="flex h-[228px] shrink-0 flex-col border-t" style={{ borderColor: c.line, background: c.sunk }}>
            <div className="flex h-9 shrink-0 items-center gap-0.5 border-b px-2" style={{ borderColor: c.lineSoft }}>
                <TerminalSquare className="mx-1.5 size-3.5" style={{ color: c.faint }} />
                {terminals.map((item) => {
                    const active = item.id === terminal.id;
                    return (
                        <button key={item.id} type="button" onClick={() => setTerminalId(item.id)} className="flex h-6 items-center gap-1.5 rounded-md px-2 text-[12px] hover:bg-white/[0.04]" style={{ background: active ? c.hover : undefined, color: active ? c.text : c.mute }}>
                            <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                            <span className="font-jetbrains">{item.title}</span>
                            <span className="text-[11px]" style={{ color: active ? c.soft : c.faint }}>
                                {hosts[item.host].name}
                            </span>
                        </button>
                    );
                })}
                <button type="button" className="rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-3.5" />
                </button>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-3.5 py-2.5 font-jetbrains text-[11.5px] leading-[18px]">
                <TerminalLines id={terminal.id} />
                <div className="mt-1.5">
                    <span style={{ color: hosts[terminal.host].color }}>{terminalCwd}</span> <span className="ide-caret inline-block h-[13px] w-[7px] translate-y-[2px]" style={{ background: c.teal }} />
                </div>
            </div>
        </div>
    );
}

export default function Timeline() {
    const { workspace, chats, chat, selectChat, newChat, center, setCenter, activeFile, flash, searchFocusKey, openFiles } = useIde();
    const steps = useMemo(() => buildTimeline(chat), [chat]);
    const [picked, setPicked] = useState<string | null>(null);
    const [tab, setTab] = useState<RightTab>("detail");
    const rowRefs = useRef(new Map<string, HTMLDivElement>());
    const seenSearchKey = useRef(searchFocusKey);

    // The shared state says "code" when a file link, a diff line or cmd-click opens a file.
    useEffect(() => {
        if (center === "code") setTab("editor");
    }, [center, activeFile, flash]);

    useEffect(() => {
        if (searchFocusKey === seenSearchKey.current) return;
        seenSearchKey.current = searchFocusKey;
        setTab("search");
        setCenter("chat");
    }, [searchFocusKey, setCenter]);

    const fallback = steps.find((step) => step.body.kind === "tool" && step.body.call.kind === "edit") ?? steps.at(-1);
    const selected = steps.find((step) => step.id === picked) ?? fallback;
    const showTab = (next: RightTab) => {
        setTab(next);
        if (next !== "editor") setCenter("chat");
    };
    const select = (id: string) => {
        setPicked(id);
        showTab("detail");
        rowRefs.current.get(id)?.scrollIntoView({ block: "nearest", behavior: "smooth" });
    };
    const host = hosts[workspace.host];
    const tabs: { id: RightTab; label: string; count?: number }[] = [
        { id: "detail", label: "Detail" },
        { id: "editor", label: "Editor", count: openFiles.length },
        { id: "files", label: "Files" },
        { id: "changes", label: "Changes", count: changes.length },
        { id: "search", label: "Search" },
        { id: "checks", label: "Checks" },
    ];

    return (
        <div className="flex h-[100dvh] min-w-[1280px] overflow-hidden font-inter antialiased" style={{ background: c.bg, color: c.text, ["--sb-thumb" as string]: "rgba(148,170,190,0.2)" }}>
            <Sidebar />
            <main className="flex min-w-0 flex-1 flex-col">
                <header className="flex h-11 shrink-0 items-center gap-3 border-b pl-4 pr-3" style={{ borderColor: c.line }}>
                    <span className="truncate font-space-grotesk text-[14.5px] font-semibold" style={{ color: c.text }}>
                        {workspace.title}
                    </span>
                    <span className="flex min-w-0 items-center gap-1.5 font-jetbrains text-[11px]" style={{ color: c.mute }}>
                        <GitBranch className="size-3.5 shrink-0" /> <span className="truncate">{workspace.branch}</span>
                    </span>
                    <span className="flex shrink-0 items-center gap-1.5 text-[11.5px]" style={{ color: c.soft }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                    </span>
                    <button type="button" className="ml-auto flex h-7 shrink-0 items-center gap-1.5 rounded-md border px-2.5 text-[12px] font-medium hover:bg-white/[0.05]" style={{ borderColor: c.line, color: c.text }}>
                        <GitPullRequest className="size-3.5" /> {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                    </button>
                </header>
                <div className="flex h-9 shrink-0 items-stretch border-b pl-2" style={{ borderColor: c.line }}>
                    {chats.map((item) => {
                        const active = item.id === chat.id;
                        return (
                            <button key={item.id} type="button" onClick={() => selectChat(item.id)} className="relative flex shrink-0 items-center gap-2 px-3 text-[12.5px] hover:text-white" style={{ color: active ? c.text : c.mute }}>
                                <CornerDownRight className="size-3" style={{ color: active ? c.teal : c.faint }} />
                                <span className="max-w-[160px] truncate whitespace-nowrap font-medium">{item.title}</span>
                                {active ? (
                                    <span className="whitespace-nowrap text-[11px]" style={{ color: c.mute }}>
                                        {item.model}
                                    </span>
                                ) : null}
                                {item.state !== "idle" ? <StateDot state={item.state} size={6} /> : null}
                                {active ? <span className="absolute inset-x-2 -bottom-px h-[2px]" style={{ background: c.teal }} /> : null}
                            </button>
                        );
                    })}
                    <button type="button" onClick={newChat} className="my-auto ml-1 rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New chat">
                        <Plus className="size-3.5" />
                    </button>
                </div>
                <Scrubber steps={steps} selectedId={tab === "detail" ? (selected?.id ?? null) : null} onSelect={select} />
                <TimelineView steps={steps} selectedId={tab === "detail" ? (selected?.id ?? null) : null} onSelect={select} rowRefs={rowRefs} />
                <Composer />
            </main>
            <aside className="flex w-[42%] min-w-[540px] max-w-[760px] shrink-0 flex-col border-l" style={{ background: c.panel, borderColor: c.line }}>
                <div className="flex h-11 shrink-0 items-center gap-0.5 border-b px-2.5" style={{ borderColor: c.line }}>
                    {tabs.map((item) => {
                        const active = tab === item.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                onClick={() => showTab(item.id)}
                                className="flex h-7 items-center gap-1.5 rounded-md px-2.5 font-space-grotesk text-[12.5px] font-medium hover:bg-white/[0.04]"
                                style={{ background: active ? c.tealSoft : undefined, color: active ? c.teal : c.mute }}
                            >
                                {item.label}
                                {item.count ? (
                                    <span className="font-jetbrains text-[10.5px] tabular-nums" style={{ color: active ? c.teal : c.faint }}>
                                        {item.count}
                                    </span>
                                ) : null}
                            </button>
                        );
                    })}
                </div>
                <div className="flex min-h-0 flex-1 flex-col" style={{ background: c.bg }}>
                    {tab === "detail" ? <DetailPane steps={steps} step={selected} onSelect={select} /> : null}
                    {tab === "editor" ? <EditorPane /> : null}
                    {tab === "files" ? (
                        <div className="min-h-0 flex-1 overflow-y-auto p-2">
                            <Tree nodes={fileTree} depth={0} />
                        </div>
                    ) : null}
                    {tab === "changes" ? <ChangesPane /> : null}
                    {tab === "search" ? <SearchPane /> : null}
                    {tab === "checks" ? <ChecksPane /> : null}
                </div>
                <TerminalPanel />
            </aside>
        </div>
    );
}
