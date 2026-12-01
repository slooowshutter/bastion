"use client";

import { ArrowLeft, ArrowUp, Check, ChevronDown, ChevronRight, FileCode2, FileJson, FileText, Folder, FolderOpen, GitBranch, GitPullRequest, Mic, Paperclip, Plus, Search, Settings, X } from "lucide-react";
import { useEffect, useRef, useState } from "react";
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

// Design 18, "Pit Wall": a timing screen for agents. Workspaces are a timing tower, the chat is a
// radio transcript, and changes, checks and the terminal are telemetry panels. Square, dense, loud only where it matters.

const c = {
    bg: "#0b0b0d",
    panel: "#111114",
    raised: "#18181c",
    hover: "#1f1f24",
    line: "rgba(255,255,255,0.10)",
    lineSoft: "rgba(255,255,255,0.06)",
    white: "#ffffff",
    text: "#f2f2f4",
    soft: "#b9b9c0",
    mute: "#85858e",
    faint: "#55555d",
    red: "#e10600",
    purple: "#b45cff",
    green: "#2fd15a",
    yellow: "#f6c700",
    gray: "#3a3a42",
};

const codeTheme: CodeTheme = {
    fg: "#e4e4e8",
    comment: "#66666f",
    keyword: "#ff5a52",
    string: "#f6c700",
    number: "#b45cff",
    type: "#7fd4ff",
    fn: "#ffffff",
    prop: "#c2c2c9",
    punct: "#7c7c85",
    gutter: "#46464e",
    gutterActive: "#ffffff",
    activeLine: "rgba(255,255,255,0.05)",
    flash: "rgba(225,6,0,0.34)",
    link: "#ff5a52",
    hoverBg: "#18181c",
    hoverBorder: "rgba(255,255,255,0.18)",
    hoverFg: "#f2f2f4",
};

const stateColor: Record<AgentState, string> = {
    "needs-you": c.purple,
    working: c.green,
    unread: c.yellow,
    error: c.red,
    idle: c.gray,
};

const stateCode: Record<AgentState, string> = {
    "needs-you": "YOU",
    working: "RUN",
    unread: "NEW",
    error: "ERR",
    idle: "IDLE",
};

// One thin bar per repository, like the color next to a name on a timing screen.
const repoColor: Record<string, string> = {
    fitfight: "#ff8a00",
    "voice-agent": "#3aa0ff",
    pitlane: "#ff5fa2",
    blend: "#36d6c3",
};

type TelemetryTab = "changes" | "files" | "search";

const caps = "font-titillium font-semibold uppercase tracking-[0.08em]";

function StateBox({ state, wide = false }: { state: AgentState; wide?: boolean }) {
    return (
        <span
            className={`flex h-[18px] shrink-0 items-center justify-center rounded-[2px] font-titillium text-[10px] font-bold uppercase leading-none tracking-[0.06em] ${wide ? "px-1.5" : "w-[38px]"} ${state === "working" ? "ide-pulse" : ""}`}
            style={{ background: stateColor[state], color: state === "idle" ? c.mute : state === "error" || state === "needs-you" ? c.white : "#0b0b0d" }}
            title={agentStateLabels[state]}
        >
            {wide ? agentStateLabels[state] : stateCode[state]}
        </span>
    );
}

function HostTag({ id }: { id: keyof typeof hosts }) {
    return (
        <span className={`flex shrink-0 items-center gap-1.5 text-[10.5px] ${caps}`} style={{ color: c.soft }}>
            <span className="size-1.5 rounded-full" style={{ background: hosts[id].color }} />
            {hosts[id].name}
        </span>
    );
}

function FileIcon({ path }: { path: string }) {
    if (path.endsWith(".json")) return <FileJson className="size-3.5 shrink-0" style={{ color: c.yellow }} />;
    if (path.endsWith(".md")) return <FileText className="size-3.5 shrink-0" style={{ color: c.soft }} />;
    return <FileCode2 className="size-3.5 shrink-0" style={{ color: c.mute }} />;
}

function PanelTitle({ children, right }: { children: React.ReactNode; right?: React.ReactNode }) {
    return (
        <div className="flex h-8 shrink-0 items-center gap-2 border-b px-3" style={{ borderColor: c.line, background: c.panel }}>
            <span className="h-3 w-[3px]" style={{ background: c.red }} />
            <span className={`text-[11.5px] ${caps}`} style={{ color: c.text }}>
                {children}
            </span>
            <span className="ml-auto flex items-center gap-2">{right}</span>
        </div>
    );
}

// Top strip -------------------------------------------------------------------------

function TopStrip() {
    const { workspace } = useIde();
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    const order: AgentState[] = ["needs-you", "working", "unread", "error", "idle"];
    return (
        <div className="flex h-10 shrink-0 items-center gap-4 border-b pl-3.5 pr-3" style={{ borderColor: c.line, background: c.panel }}>
            <span className="flex items-center gap-2">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
            </span>
            <span className="flex items-center gap-2">
                <span className="h-4 w-[5px] -skew-x-12" style={{ background: c.red }} />
                <span className="font-titillium text-[15px] font-black uppercase italic leading-none tracking-[0.04em]" style={{ color: c.white }}>
                    Bastion
                </span>
            </span>
            <button type="button" className="flex h-7 items-center gap-2.5 rounded-[3px] border px-2 hover:bg-white/[0.05]" style={{ borderColor: c.line }}>
                <span className={`text-[11.5px] ${caps}`} style={{ color: c.text }}>
                    {org.name}
                </span>
                <span className="text-[11.5px]" style={{ color: c.mute }}>
                    {org.account}
                </span>
                <span className="flex items-center gap-1.5">
                    <span className="h-1 w-12 overflow-hidden rounded-full" style={{ background: c.gray }}>
                        <span className="block h-full" style={{ width: `${org.usage}%`, background: c.white }} />
                    </span>
                    <span className="font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.soft }}>
                        {org.usage}%
                    </span>
                </span>
                <ChevronDown className="size-3" style={{ color: c.mute }} />
            </button>
            <div className="ml-auto flex items-center gap-3">
                {order.map((state) => (
                    <span key={state} className="flex items-center gap-1.5">
                        <span className="size-2 rounded-[1px]" style={{ background: stateColor[state] }} />
                        <span className={`text-[10.5px] ${caps}`} style={{ color: c.mute }}>
                            {agentStateLabels[state]}
                        </span>
                        <span className="font-jetbrains text-[11.5px] font-semibold tabular-nums" style={{ color: c.text }}>
                            {workspaces.filter((item) => item.agent === state).length}
                        </span>
                    </span>
                ))}
                <span className="h-4 w-px" style={{ background: c.line }} />
                {(["home", "this", "work"] as const).map((id) => (
                    <HostTag key={id} id={id} />
                ))}
                <button type="button" className="rounded-[3px] p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Settings">
                    <Settings className="size-3.5" />
                </button>
            </div>
        </div>
    );
}

// Left: the timing tower ------------------------------------------------------------

function Tower() {
    const { workspace, selectWorkspace } = useIde();
    let position = 0;
    return (
        <aside className="flex w-[348px] shrink-0 flex-col border-r" style={{ borderColor: c.line, background: c.bg }}>
            <div className={`flex h-8 shrink-0 items-center border-b pl-2 pr-2.5 text-[10px] ${caps}`} style={{ borderColor: c.line, color: c.mute, background: c.panel }}>
                <span className="w-[30px] text-center">Pos</span>
                <span className="ml-3 flex-1">Workspace</span>
                <span className="w-[76px] text-right">Gap +/-</span>
                <span className="ml-2.5 w-[38px] text-center">State</span>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    return (
                        <section key={group.id}>
                            <div className="flex h-7 items-center gap-2 border-b pl-2.5 pr-2.5" style={{ borderColor: c.lineSoft, background: c.raised }}>
                                <span className={`text-[10.5px] ${caps}`} style={{ color: c.soft }}>
                                    {group.label}
                                </span>
                                <span className="h-px flex-1" style={{ background: c.line }} />
                                <span className="font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                                    {rows.length}
                                </span>
                            </div>
                            {rows.map((row) => {
                                position += 1;
                                const selected = row.id === workspace.id;
                                const loud = row.agent === "needs-you" || row.agent === "unread" || row.agent === "error";
                                return (
                                    <button
                                        key={row.id}
                                        type="button"
                                        onClick={() => selectWorkspace(row.id)}
                                        className="block w-full border-b text-left transition-colors hover:bg-white/[0.04]"
                                        style={{ borderColor: c.lineSoft, background: selected ? c.hover : undefined }}
                                        aria-current={selected}
                                    >
                                        <span className="flex h-[34px] items-center pl-2 pr-2.5">
                                            <span
                                                className="flex h-[22px] w-[30px] shrink-0 items-center justify-center rounded-[2px] font-titillium text-[12px] font-bold tabular-nums"
                                                style={{ background: selected ? c.white : "transparent", color: selected ? c.bg : c.soft, boxShadow: selected ? undefined : `inset 0 0 0 1px ${c.line}` }}
                                            >
                                                P{position}
                                            </span>
                                            <span className="ml-2 h-[22px] w-[4px] shrink-0 rounded-[1px]" style={{ background: repoColor[row.repo] ?? c.mute }} title={row.repo} />
                                            <span className="ml-2 min-w-0 flex-1 truncate font-plex-condensed text-[13.5px] uppercase leading-none tracking-[0.02em]" style={{ color: selected || loud ? c.white : c.soft, fontWeight: selected || loud ? 700 : 600 }}>
                                                {row.title}
                                            </span>
                                            {row.host !== "home" ? <span className="ml-1.5 size-1.5 shrink-0 rounded-full" style={{ background: hosts[row.host].color }} title={hosts[row.host].name} /> : null}
                                            <span className="w-[76px] shrink-0 whitespace-nowrap text-right font-jetbrains text-[10.5px] tabular-nums">
                                                <span style={{ color: c.green }}>+{compact(row.added)}</span> <span style={{ color: row.removed ? "#ff5a52" : c.faint }}>-{compact(row.removed)}</span>
                                            </span>
                                            <span className="ml-2.5">
                                                <StateBox state={row.agent} />
                                            </span>
                                        </span>
                                        {selected ? (
                                            <span className="flex items-center gap-2 pb-2 pl-[52px] pr-2.5 text-[11.5px] leading-4" style={{ color: c.soft }}>
                                                <span className="min-w-0 flex-1 truncate">{row.preview}</span>
                                                <span className="shrink-0 font-jetbrains text-[10px]" style={{ color: c.mute }}>
                                                    {row.repo}, {row.updated}
                                                </span>
                                            </span>
                                        ) : null}
                                    </button>
                                );
                            })}
                        </section>
                    );
                })}
            </div>
            <button type="button" className={`flex h-9 shrink-0 items-center justify-center gap-2 border-t text-[11.5px] hover:bg-white/[0.05] ${caps}`} style={{ borderColor: c.line, color: c.text, background: c.panel }}>
                <Plus className="size-3.5" style={{ color: c.red }} /> New workspace
            </button>
        </aside>
    );
}

// Center: radio transcript and editor -------------------------------------------------

const richCode = "rounded-[2px] bg-white/[0.10] px-1.5 py-px font-jetbrains text-[0.84em] text-white";
const richLink = "rounded-[2px] border-b border-[#e10600] bg-[rgba(225,6,0,0.14)] px-1.5 py-px font-jetbrains text-[0.84em] text-white hover:bg-[rgba(225,6,0,0.32)]";

function ToolRow({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "bash" ? "RUN" : call.kind.toUpperCase();
    return (
        <div className="flex h-6 items-center gap-2.5 font-jetbrains text-[11.5px]">
            <span className="w-[46px] shrink-0 font-titillium text-[10.5px] font-bold tracking-[0.08em]" style={{ color: c.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate hover:underline" style={{ color: c.text }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="truncate" style={{ color: c.text }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto flex shrink-0 items-center gap-2.5 tabular-nums" style={{ color: c.mute }}>
                {call.kind === "read" ? `L${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? (
                    <span>
                        <span style={{ color: c.green }}>+{call.added}</span> <span style={{ color: call.removed ? "#ff5a52" : c.faint }}>-{call.removed}</span>
                    </span>
                ) : null}
                {call.kind === "bash" ? (
                    <>
                        <span style={{ color: call.ok ? c.green : "#ff5a52" }}>{call.result}</span>
                        <span>{call.seconds.toFixed(1)}s</span>
                    </>
                ) : null}
            </span>
        </div>
    );
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    const { openTools, toggleTools, approval, answerApproval } = useIde();
    if (block.type === "text") {
        return <RichText text={block.text} className="space-y-1.5 text-[14.5px] leading-[1.55]" codeClassName={richCode} linkClassName={richLink} boldClassName="font-bold text-white" bulletClassName="text-[#e10600]" />;
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-2.5 text-[12.5px]">
                <span className={`shrink-0 text-[10.5px] ${caps}`} style={{ color: c.mute }}>
                    Thought {block.seconds.toFixed(1)}s
                </span>
                <span className="truncate italic" style={{ color: c.mute }}>
                    {block.text}
                </span>
            </div>
        );
    }
    if (block.type === "tools") {
        const open = openTools.has(id);
        const only = block.calls.length === 1 ? block.calls[0] : null;
        return (
            <div className="rounded-[3px] border" style={{ borderColor: c.line, background: c.panel }}>
                <button type="button" onClick={() => toggleTools(id)} className="flex h-8 w-full items-center gap-2 px-2.5 text-left" aria-expanded={open}>
                    <ChevronRight className={`size-3.5 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} />
                    <span className={`shrink-0 text-[11px] ${caps}`} style={{ color: c.text }}>
                        {block.summary}
                    </span>
                    {!open && !only ? (
                        <span className="truncate font-jetbrains text-[10.5px]" style={{ color: c.mute }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join("  /  ")}
                        </span>
                    ) : null}
                    {only && only.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-2.5 font-jetbrains text-[11.5px] tabular-nums">
                            <span style={{ color: only.ok ? c.green : "#ff5a52" }}>{only.result}</span>
                            <span style={{ color: c.mute }}>{only.seconds.toFixed(1)}s</span>
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="border-t px-2.5 py-1.5 pl-[30px]" style={{ borderColor: c.lineSoft }}>
                        {block.calls.map((call, index) => (
                            <ToolRow key={index} call={call} />
                        ))}
                    </div>
                ) : null}
            </div>
        );
    }
    const pending = approval === "pending";
    return (
        <div className="overflow-hidden rounded-[3px]" style={{ boxShadow: `inset 0 0 0 ${pending ? 2 : 1}px ${pending ? c.purple : c.line}`, background: c.panel }}>
            <div className="flex h-8 items-center gap-2.5 px-3.5" style={{ background: pending ? c.purple : c.raised }}>
                <span className={`text-[12px] ${caps}`} style={{ color: c.white, fontWeight: 700 }}>
                    {pending ? "Your call" : "Call made"}
                </span>
                <span className={`text-[11px] ${caps}`} style={{ color: pending ? "rgba(255,255,255,0.82)" : c.mute }}>
                    {block.title}
                </span>
                <span className={`ml-auto flex items-center gap-1.5 text-[10.5px] ${caps}`} style={{ color: c.white }}>
                    <span className="size-1.5 rounded-full" style={{ background: hosts[block.host].color, boxShadow: "0 0 0 2px rgba(0,0,0,0.35)" }} />
                    {hosts[block.host].name}
                </span>
            </div>
            <div className="px-3.5 pb-3.5 pt-3">
                <div className="font-jetbrains text-[17px] font-medium leading-7" style={{ color: c.white }}>
                    <span style={{ color: c.faint }}>$ </span>
                    {block.command}
                </div>
                {pending ? (
                    <div className="mt-3 flex items-center gap-2">
                        <button type="button" onClick={() => answerApproval("allowed")} className={`flex h-10 items-center gap-2 rounded-[3px] px-6 text-[13.5px] hover:brightness-90 ${caps}`} style={{ background: c.white, color: c.bg, fontWeight: 700 }}>
                            <Check className="size-4" strokeWidth={3} /> Allow
                        </button>
                        <button type="button" onClick={() => answerApproval("always")} className={`h-10 rounded-[3px] border px-4 text-[12.5px] hover:bg-white/[0.07] ${caps}`} style={{ borderColor: "rgba(255,255,255,0.28)", color: c.white }}>
                            Always allow
                        </button>
                        <button type="button" onClick={() => answerApproval("denied")} className={`h-10 rounded-[3px] px-4 text-[12.5px] hover:bg-white/[0.07] ${caps}`} style={{ color: c.soft }}>
                            Deny
                        </button>
                        <span className="ml-auto font-jetbrains text-[10.5px]" style={{ color: c.mute }}>
                            enter allow, esc deny
                        </span>
                    </div>
                ) : (
                    <div className={`mt-2.5 flex items-center gap-2 text-[12px] ${caps}`} style={{ color: approval === "denied" ? "#ff5a52" : c.green }}>
                        {approval === "denied" ? <X className="size-3.5" strokeWidth={3} /> : <Check className="size-3.5" strokeWidth={3} />}
                        {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                    </div>
                )}
            </div>
        </div>
    );
}

function Transcript() {
    const { chat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto">
            <div className="mx-auto max-w-[860px] px-5 pb-6 pt-4">
                {chat.messages.length === 0 ? (
                    <div className={`pt-24 text-center text-[12px] ${caps}`} style={{ color: c.mute }}>
                        Channel open in {terminalCwd}. No radio yet.
                    </div>
                ) : null}
                {chat.messages.map((message) => {
                    const user = message.role === "user";
                    return (
                        <div key={message.id} className="grid grid-cols-[86px_minmax(0,1fr)] gap-x-3 border-t py-3.5 first:border-t-0" style={{ borderColor: c.lineSoft }}>
                            <div className="pt-[3px]">
                                <span
                                    className="inline-flex h-[18px] items-center rounded-[2px] px-1.5 font-titillium text-[10.5px] font-bold uppercase leading-none tracking-[0.06em]"
                                    style={{ background: user ? c.white : c.red, color: user ? c.bg : c.white }}
                                >
                                    {user ? "You" : chat.model}
                                </span>
                                <div className="mt-1.5 font-jetbrains text-[10.5px] leading-4 tabular-nums" style={{ color: c.mute }}>
                                    {message.time}
                                </div>
                                {message.seconds ? (
                                    <div className="font-jetbrains text-[10.5px] leading-4 tabular-nums" style={{ color: c.faint }}>
                                        {message.seconds.toFixed(1)}s
                                    </div>
                                ) : null}
                            </div>
                            <div className="min-w-0 space-y-3 border-l-2 pl-4" style={{ borderColor: user ? c.white : "rgba(225,6,0,0.55)", color: user ? c.white : "#dcdce2" }}>
                                {message.blocks.map((block, index) =>
                                    user && block.type === "text" ? (
                                        <RichText key={index} text={block.text} className="text-[15px] font-semibold leading-[1.5]" codeClassName={richCode} />
                                    ) : (
                                        <Block key={index} block={block} id={`${message.id}-${index}`} />
                                    ),
                                )}
                            </div>
                        </div>
                    );
                })}
                {chat.state === "working" ? (
                    <div className="grid grid-cols-[86px_minmax(0,1fr)] gap-x-3 border-t py-3.5" style={{ borderColor: c.lineSoft }}>
                        <div>
                            <StateBox state="working" />
                        </div>
                        <div className={`border-l-2 pl-4 text-[12px] ${caps}`} style={{ borderColor: c.green, color: c.green }}>
                            {chat.model} is working
                        </div>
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
    return (
        <div className="shrink-0 px-5 pb-4">
            <div className="mx-auto max-w-[820px] rounded-[3px] border focus-within:border-white/40" style={{ borderColor: "rgba(255,255,255,0.18)", background: c.panel }}>
                <div className="flex items-start gap-3 px-3 pt-2.5">
                    <span className={`mt-[3px] flex h-[18px] shrink-0 items-center rounded-[2px] px-1.5 text-[10.5px] leading-none ${caps}`} style={{ background: c.white, color: c.bg, fontWeight: 700 }}>
                        You
                    </span>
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
                        placeholder={`Radio ${model.name}. @ for files, / for skills`}
                        className="block min-w-0 flex-1 resize-none bg-transparent text-[14.5px] leading-[1.55] outline-none placeholder:text-[#62626b]"
                        style={{ color: c.white }}
                    />
                </div>
                <div ref={ref} className="relative flex h-9 items-center gap-1 border-t px-1.5" style={{ borderColor: c.lineSoft }}>
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className={`flex h-6 items-center gap-1.5 rounded-[2px] px-2 text-[11.5px] hover:bg-white/[0.08] ${caps}`} style={{ color: c.white, background: menu === "model" ? "rgba(255,255,255,0.08)" : undefined }}>
                        <span className="size-1.5 rounded-[1px]" style={{ background: c.red }} />
                        {model.name}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className={`flex h-6 items-center gap-1.5 rounded-[2px] px-2 text-[11.5px] hover:bg-white/[0.08] ${caps}`} style={{ color: c.soft, background: menu === "effort" ? "rgba(255,255,255,0.08)" : undefined }}>
                        <span className="flex items-end gap-px">
                            {efforts.map((item, index) => (
                                <span key={item} className="w-[3px] rounded-[0.5px]" style={{ height: 4 + index * 2, background: index <= efforts.indexOf(effort) ? c.white : c.gray }} />
                            ))}
                        </span>
                        {effort}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" className="flex size-6 items-center justify-center rounded-[2px] hover:bg-white/[0.08]" style={{ color: c.mute }} aria-label="Attach">
                        <Paperclip className="size-3.5" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 pr-1.5">
                        <span className={`text-[10.5px] ${caps}`} style={{ color: c.mute }}>
                            Runs on
                        </span>
                        <HostTag id={workspace.host} />
                    </span>
                    <button type="button" className="flex size-6 items-center justify-center rounded-[2px] hover:bg-white/[0.08]" style={{ color: c.mute }} aria-label="Dictate">
                        <Mic className="size-4" />
                    </button>
                    <button type="button" onClick={send} className={`flex h-6 items-center gap-1 rounded-[2px] pl-2 pr-1.5 text-[11px] ${caps}`} style={{ background: draft.trim() ? c.red : c.gray, color: draft.trim() ? c.white : c.mute, fontWeight: 700 }} aria-label="Send">
                        Send <ArrowUp className="size-3.5" strokeWidth={2.6} />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+6px)] left-0 z-30 w-[320px] rounded-[3px] border shadow-[0_20px_50px_rgba(0,0,0,0.75)]" style={{ background: c.raised, borderColor: "rgba(255,255,255,0.2)" }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent) => (
                                <div key={agent}>
                                    <div className={`flex h-7 items-center gap-2 border-b px-3 text-[10.5px] ${caps}`} style={{ borderColor: c.lineSoft, color: c.mute, background: c.panel }}>
                                        <span className="h-2.5 w-[3px]" style={{ background: c.red }} />
                                        {agent}
                                    </div>
                                    {models
                                        .filter((item) => item.agent === agent)
                                        .map((item) => {
                                            const active = item.id === model.id;
                                            return (
                                                <button
                                                    key={item.id}
                                                    type="button"
                                                    onClick={() => {
                                                        setModel(item.id);
                                                        setMenu(null);
                                                    }}
                                                    className="flex h-9 w-full items-center gap-2.5 border-b px-3 text-left hover:bg-white/[0.07]"
                                                    style={{ borderColor: c.lineSoft, background: active ? "rgba(255,255,255,0.06)" : undefined }}
                                                >
                                                    <span className="font-titillium text-[13px] font-bold uppercase tracking-[0.04em]" style={{ color: c.white }}>
                                                        {item.name}
                                                    </span>
                                                    <span className="truncate text-[12px]" style={{ color: c.mute }}>
                                                        {item.note}
                                                    </span>
                                                    {active ? <span className={`ml-auto rounded-[2px] px-1.5 py-0.5 text-[9.5px] leading-none ${caps}`} style={{ background: c.red, color: c.white, fontWeight: 700 }}>On</span> : null}
                                                </button>
                                            );
                                        })}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+6px)] left-[104px] z-30 w-[188px] rounded-[3px] border shadow-[0_20px_50px_rgba(0,0,0,0.75)]" style={{ background: c.raised, borderColor: "rgba(255,255,255,0.2)" }}>
                            {efforts.map((item) => (
                                <button
                                    key={item}
                                    type="button"
                                    onClick={() => {
                                        setEffort(item);
                                        setMenu(null);
                                    }}
                                    className={`flex h-8 w-full items-center justify-between border-b px-3 text-left text-[12px] last:border-b-0 hover:bg-white/[0.07] ${caps}`}
                                    style={{ borderColor: c.lineSoft, color: item === effort ? c.white : c.soft }}
                                >
                                    {item}
                                    {item === effort ? <Check className="size-3.5" style={{ color: c.red }} strokeWidth={3} /> : null}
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
            <div className="flex h-8 shrink-0 items-center gap-1.5 border-b px-2.5 font-jetbrains text-[11.5px]" style={{ borderColor: c.line, color: c.mute }}>
                <button type="button" disabled={!canGoBack} onClick={goBack} className="rounded-[2px] p-1 hover:bg-white/[0.08] disabled:opacity-30" aria-label="Go back" title="Go back">
                    <ArrowLeft className="size-3.5" />
                </button>
                {segments.map((segment, index) => (
                    <span key={index} className="flex items-center gap-1.5">
                        {index > 0 ? <span style={{ color: c.faint }}>/</span> : null}
                        <span style={{ color: index === segments.length - 1 ? c.white : c.mute }}>{segment}</span>
                    </span>
                ))}
                <span className={`ml-auto flex items-center gap-1.5 font-titillium text-[10.5px] ${caps}`} style={{ color: c.mute }}>
                    <kbd className="rounded-[2px] border px-1 font-inter text-[10.5px]" style={{ borderColor: c.line, color: c.soft }}>
                        {"⌘"}
                    </kbd>
                    click a name to open its definition
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                <CodeView path={activeFile} theme={codeTheme} className="font-jetbrains text-[13px] leading-[21px]" />
            </div>
            <div className={`flex h-6 shrink-0 items-center gap-4 border-t px-3 text-[10px] ${caps}`} style={{ borderColor: c.line, color: c.mute, background: c.panel }}>
                <span>{languageOf(activeFile)}</span>
                <span>Spaces 4</span>
                <span>UTF-8</span>
                <span className="ml-auto flex items-center gap-2">
                    Saved on <HostTag id="home" />
                </span>
            </div>
        </div>
    );
}

function Center() {
    const { workspace, chats, chat, selectChat, newChat, openFiles, activeFile, openFile, closeFile, center, setCenter } = useIde();
    const position = workspaces.findIndex((item) => item.id === workspace.id) + 1;
    return (
        <main className="flex min-w-0 flex-1 flex-col" style={{ background: c.bg }}>
            <header className="flex h-12 shrink-0 items-center gap-3 border-b px-4" style={{ borderColor: c.line }}>
                <span className="flex h-6 items-center rounded-[2px] px-1.5 font-titillium text-[13px] font-bold tabular-nums" style={{ background: c.white, color: c.bg }}>
                    P{position}
                </span>
                <span className="h-6 w-[4px] rounded-[1px]" style={{ background: repoColor[workspace.repo] ?? c.mute }} />
                <h1 className="min-w-0 shrink truncate font-titillium text-[19px] font-bold uppercase leading-none tracking-[0.03em]" style={{ color: c.white }}>
                    {workspace.title}
                </h1>
                <StateBox state={workspace.agent} wide />
                <span className="flex min-w-0 shrink-[20] items-center gap-1.5 font-jetbrains text-[11px]" style={{ color: c.mute }}>
                    <GitBranch className="size-3.5 shrink-0" /> <span className="truncate">{workspace.branch}</span>
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-3">
                    <span className="hidden min-[1640px]:flex">
                        <HostTag id={workspace.host} />
                    </span>
                    <button type="button" className={`flex h-7 items-center gap-1.5 rounded-[3px] border px-2.5 text-[11px] hover:bg-white/[0.07] ${caps}`} style={{ borderColor: "rgba(255,255,255,0.22)", color: c.white }}>
                        <GitPullRequest className="size-3.5" /> {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                    </button>
                </span>
            </header>
            <div className="flex h-9 shrink-0 items-stretch overflow-x-auto border-b" style={{ borderColor: c.line, background: c.panel }}>
                {chats.map((item, index) => {
                    const active = center === "chat" && item.id === chat.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => selectChat(item.id)}
                            className="relative flex shrink-0 items-center gap-2 border-r px-3 hover:bg-white/[0.04]"
                            style={{ borderColor: c.lineSoft, background: active ? c.bg : undefined }}
                        >
                            <span className="font-jetbrains text-[10px] tabular-nums" style={{ color: active ? c.red : c.faint }}>
                                CH{index + 1}
                            </span>
                            <span className={`max-w-[170px] truncate text-[11.5px] ${caps}`} style={{ color: active ? c.white : c.mute }}>
                                {item.title}
                            </span>
                            {item.state !== "idle" ? <span className={`size-2 rounded-[1px] ${item.state === "working" ? "ide-pulse" : ""}`} style={{ background: stateColor[item.state] }} title={agentStateLabels[item.state]} /> : null}
                            {active ? <span className="absolute inset-x-0 top-0 h-[2px]" style={{ background: c.red }} /> : null}
                        </button>
                    );
                })}
                <button type="button" onClick={newChat} className="flex w-9 shrink-0 items-center justify-center border-r hover:bg-white/[0.06]" style={{ borderColor: c.lineSoft, color: c.mute }} aria-label="New chat">
                    <Plus className="size-3.5" />
                </button>
                <span className="w-3 shrink-0 border-r" style={{ borderColor: c.lineSoft, background: c.bg }} />
                {openFiles.map((path) => {
                    const active = center === "code" && path === activeFile;
                    return (
                        <div key={path} className="group relative flex shrink-0 items-center gap-1.5 border-r pl-3 pr-1.5" style={{ borderColor: c.lineSoft, background: active ? c.bg : undefined }}>
                            <button type="button" onClick={() => (path === activeFile ? setCenter("code") : openFile(path))} className="flex items-center gap-1.5">
                                <FileIcon path={path} />
                                <span className="font-jetbrains text-[11.5px]" style={{ color: active ? c.white : c.mute }}>
                                    {baseName(path)}
                                </span>
                            </button>
                            <button type="button" onClick={() => closeFile(path)} className={`rounded-[2px] p-0.5 hover:bg-white/10 group-hover:opacity-100 ${active ? "opacity-70" : "opacity-0"}`} style={{ color: c.soft }} aria-label={`Close ${baseName(path)}`}>
                                <X className="size-3" />
                            </button>
                            {active ? <span className="absolute inset-x-0 top-0 h-[2px]" style={{ background: c.white }} /> : null}
                        </div>
                    );
                })}
            </div>
            {center === "code" && activeFile ? (
                <CodePane />
            ) : (
                <>
                    <Transcript />
                    <Composer />
                </>
            )}
        </main>
    );
}

// Right: telemetry --------------------------------------------------------------------

function ChangesTelemetry() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    const peak = Math.max(...changes.map((item) => Math.max(item.added, item.removed)));
    const added = changes.reduce((sum, item) => sum + item.added, 0);
    const removed = changes.reduce((sum, item) => sum + item.removed, 0);
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 border-b" style={{ borderColor: c.line }}>
                {changes.map((item) => {
                    const active = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            className="relative flex h-9 w-full items-center gap-2 border-b pl-3 pr-3 text-left hover:bg-white/[0.04]"
                            style={{ borderColor: c.lineSoft, background: active ? c.hover : undefined }}
                        >
                            {active ? <span className="absolute inset-y-0 left-0 w-[3px]" style={{ background: c.red }} /> : null}
                            <span className="w-[136px] shrink-0 truncate font-jetbrains text-[11.5px]" style={{ color: active ? c.white : c.soft }}>
                                {baseName(item.path)}
                            </span>
                            <span className="w-6 shrink-0 text-right font-jetbrains text-[10.5px] tabular-nums" style={{ color: item.removed ? "#ff5a52" : c.faint }}>
                                -{item.removed}
                            </span>
                            <span className="flex h-3 w-[52px] shrink-0 justify-end">
                                <span className="h-full rounded-l-[1px]" style={{ width: `${(item.removed / peak) * 100}%`, background: c.red }} />
                            </span>
                            <span className="h-5 w-px shrink-0" style={{ background: "rgba(255,255,255,0.35)" }} />
                            <span className="flex h-3 min-w-0 flex-1">
                                <span className="h-full rounded-r-[1px]" style={{ width: `${(item.added / peak) * 100}%`, background: c.green }} />
                            </span>
                            <span className="w-7 shrink-0 font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.green }}>
                                +{item.added}
                            </span>
                        </button>
                    );
                })}
                <div className={`flex h-7 items-center gap-2 px-3 text-[10.5px] ${caps}`} style={{ color: c.mute }}>
                    <span>Delta to develop</span>
                    <span className="ml-auto font-jetbrains text-[11px] tabular-nums tracking-normal">
                        <span style={{ color: c.green }}>+{added}</span> <span style={{ color: "#ff5a52" }}>-{removed}</span>
                    </span>
                </div>
            </div>
            <div className="flex h-7 shrink-0 items-center gap-2 border-b px-3 font-jetbrains text-[10.5px]" style={{ borderColor: c.lineSoft, color: c.mute }}>
                <span className="truncate">{dirName(change.path)}/</span>
                <button type="button" onClick={() => openFile(change.path)} className={`ml-auto shrink-0 font-titillium text-[10.5px] hover:underline ${caps}`} style={{ color: c.white }}>
                    Open file
                </button>
            </div>
            <div className="min-h-0 flex-1 overflow-auto font-jetbrains text-[11px] leading-[19px]">
                <div className="min-w-max pb-2">
                    {change.diff.map((line, index) =>
                        line.kind === "hunk" ? (
                            <div key={index} className="whitespace-pre px-3" style={{ color: c.mute, background: c.raised }}>
                                {line.text}
                            </div>
                        ) : (
                            <button
                                key={index}
                                type="button"
                                onClick={() => openFile(change.path, line.newLine ?? line.oldLine)}
                                title="Open the file at this line"
                                className="flex w-full whitespace-pre text-left hover:brightness-150"
                                style={{
                                    background: line.kind === "add" ? "rgba(47,209,90,0.13)" : line.kind === "del" ? "rgba(225,6,0,0.2)" : undefined,
                                    color: line.kind === "add" ? "#c9f5d4" : line.kind === "del" ? "#ffc9c6" : c.soft,
                                }}
                            >
                                <span className="w-9 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                    {line.newLine ?? line.oldLine}
                                </span>
                                <span className="w-[3px] shrink-0" style={{ background: line.kind === "add" ? c.green : line.kind === "del" ? c.red : "transparent" }} />
                                <span className="pl-2.5 pr-4">{line.text}</span>
                            </button>
                        ),
                    )}
                </div>
            </div>
        </div>
    );
}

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
                            className="relative flex h-6 w-full items-center gap-1.5 pr-3 text-left font-jetbrains text-[11.5px] hover:bg-white/[0.05]"
                            style={{ paddingLeft: 10 + depth * 12, background: active ? c.hover : undefined, color: node.mark || active ? c.white : c.soft }}
                        >
                            {active ? <span className="absolute inset-y-0 left-0 w-[3px]" style={{ background: c.red }} /> : null}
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
                                <span className="ml-auto flex size-4 items-center justify-center rounded-[2px] text-[9.5px] font-bold" style={{ background: c.yellow, color: c.bg }}>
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

function SearchTelemetry() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 border-b p-2.5" style={{ borderColor: c.lineSoft }}>
                <div className="flex h-8 items-center gap-2 rounded-[3px] border px-2.5 focus-within:border-white/50" style={{ borderColor: "rgba(255,255,255,0.2)", background: c.bg }}>
                    <Search className="size-3.5" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-jetbrains text-[12px] outline-none placeholder:text-[#55555d]"
                        style={{ color: c.white }}
                    />
                    <span className="font-jetbrains text-[10.5px]" style={{ color: c.mute }}>
                        {"⌘⇧"}F
                    </span>
                </div>
                <div className={`mt-2 flex items-center gap-2 text-[10.5px] ${caps}`} style={{ color: c.mute }}>
                    <span className="font-jetbrains text-[12px] font-semibold tabular-nums tracking-normal" style={{ color: c.white }}>
                        {resultCount}
                    </span>
                    results in
                    <span className="font-jetbrains text-[12px] font-semibold tabular-nums tracking-normal" style={{ color: c.white }}>
                        {results.length}
                    </span>
                    files
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto pb-2">
                {results.map((file) => (
                    <div key={file.path}>
                        <div className="flex h-7 items-center gap-2 px-3 font-jetbrains text-[11.5px]" style={{ background: c.raised, color: c.white }}>
                            <FileIcon path={file.path} />
                            <span className="shrink-0">{baseName(file.path)}</span>
                            <span className="truncate text-[10px]" style={{ color: c.mute }}>
                                {dirName(file.path)}
                            </span>
                            <span className="ml-auto tabular-nums" style={{ color: c.soft }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-6 w-full items-center gap-2.5 px-3 text-left hover:bg-white/[0.05]">
                                <span className="w-6 shrink-0 text-right font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-jetbrains text-[11.5px]" style={{ color: c.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[1px] bg-[#e10600] px-px text-white" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

function ChecksTelemetry() {
    const tone = { passed: c.green, running: c.yellow, failed: c.red, skipped: c.gray };
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <div className="shrink-0 border-t" style={{ borderColor: c.line }}>
            <PanelTitle
                right={
                    <span className="font-jetbrains text-[11px] tabular-nums" style={{ color: c.soft }}>
                        {passed}/{checks.length}
                    </span>
                }
            >
                Checks
            </PanelTitle>
            <div className="flex gap-[3px] px-3 pt-2.5">
                {checks.map((check, index) => (
                    <span key={check.name} className="min-w-0 flex-1">
                        <span className={`block h-1.5 rounded-[1px] ${check.state === "running" ? "ide-pulse" : ""}`} style={{ background: tone[check.state] }} />
                        <span className="mt-1 block font-jetbrains text-[9.5px]" style={{ color: c.mute }}>
                            S{index + 1}
                        </span>
                    </span>
                ))}
            </div>
            <div className="pb-1.5 pt-0.5">
                {checks.map((check, index) => (
                    <div key={check.name} className="flex h-[26px] items-center gap-2.5 px-3">
                        <span className="w-5 shrink-0 font-jetbrains text-[10.5px]" style={{ color: c.mute }}>
                            S{index + 1}
                        </span>
                        <span className="size-2 shrink-0 rounded-[1px]" style={{ background: tone[check.state] }} />
                        <span className="truncate font-titillium text-[12.5px] font-semibold uppercase tracking-[0.04em]" style={{ color: check.state === "skipped" ? c.mute : c.text }}>
                            {check.name}
                        </span>
                        <span className={`ml-auto shrink-0 text-[10px] ${caps}`} style={{ color: check.state === "skipped" ? c.faint : tone[check.state] }}>
                            {check.state}
                        </span>
                        <span className="w-[58px] shrink-0 text-right font-jetbrains text-[11.5px] tabular-nums" style={{ color: check.state === "passed" ? c.green : check.state === "running" ? c.yellow : c.faint }}>
                            {check.duration || "no time"}
                        </span>
                    </div>
                ))}
            </div>
        </div>
    );
}

function LiveFeed() {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    return (
        <div className="flex h-[236px] shrink-0 flex-col border-t" style={{ borderColor: c.line }}>
            <div className="flex h-8 shrink-0 items-stretch border-b" style={{ borderColor: c.line, background: c.panel }}>
                <span className="flex items-center gap-2 border-r px-3" style={{ borderColor: c.lineSoft }}>
                    <span className="ide-pulse size-2 rounded-full" style={{ background: c.red }} />
                    <span className={`text-[11.5px] ${caps}`} style={{ color: c.text }}>
                        Live feed
                    </span>
                </span>
                {terminals.map((item) => {
                    const active = item.id === terminal.id;
                    return (
                        <button key={item.id} type="button" onClick={() => setTerminalId(item.id)} className="relative flex items-center gap-1.5 border-r px-2.5 hover:bg-white/[0.05]" style={{ borderColor: c.lineSoft, background: active ? c.bg : undefined }}>
                            <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                            <span className="font-jetbrains text-[11.5px]" style={{ color: active ? c.white : c.mute }}>
                                {item.title}
                            </span>
                            <span className={`text-[10px] ${caps}`} style={{ color: active ? c.soft : c.faint }}>
                                {hosts[item.host].name}
                            </span>
                            {active ? <span className="absolute inset-x-0 top-0 h-[2px]" style={{ background: c.white }} /> : null}
                        </button>
                    );
                })}
                <button type="button" className="flex w-8 items-center justify-center hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-3.5" />
                </button>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-3 py-2 font-jetbrains text-[11px] leading-[17px]">
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className="mt-1.5 whitespace-pre-wrap first:mt-0">
                            <span style={{ color: hosts[terminal.host].color }}>{terminalCwd}</span>
                            <span style={{ color: c.faint }}> git:(</span>
                            <span style={{ color: "#ff5a52" }}>{workspace.branch}</span>
                            <span style={{ color: c.faint }}>)</span> <span style={{ color: c.white }}>{line.text}</span>
                        </div>
                    ) : (
                        <div key={index} className="min-h-[17px] whitespace-pre-wrap" style={{ color: line.kind === "ok" ? c.green : line.kind === "err" ? "#ff5a52" : line.kind === "dim" ? c.faint : line.kind === "head" ? c.white : c.soft }}>
                            {line.text}
                        </div>
                    ),
                )}
                <div className="mt-1.5">
                    <span style={{ color: hosts[terminal.host].color }}>{terminalCwd}</span> <span className="ide-caret inline-block h-[12px] w-[7px] translate-y-[2px]" style={{ background: c.white }} />
                </div>
            </div>
        </div>
    );
}

function Telemetry() {
    const { searchFocusKey, openSearch } = useIde();
    const [tab, setTab] = useState<TelemetryTab>("changes");
    const seenSearchKey = useRef(searchFocusKey);

    useEffect(() => {
        if (searchFocusKey === seenSearchKey.current) return;
        seenSearchKey.current = searchFocusKey;
        setTab("search");
    }, [searchFocusKey]);

    const tabs: { id: TelemetryTab; label: string; count?: number }[] = [
        { id: "changes", label: "Changes", count: changes.length },
        { id: "files", label: "Files" },
        { id: "search", label: "Search" },
    ];
    return (
        <aside className="flex w-[400px] shrink-0 flex-col border-l" style={{ borderColor: c.line, background: c.bg }}>
            <div className="flex h-8 shrink-0 items-stretch border-b" style={{ borderColor: c.line, background: c.panel }}>
                {tabs.map((item) => {
                    const active = tab === item.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => (item.id === "search" ? openSearch() : setTab(item.id))}
                            className={`relative flex items-center gap-2 border-r px-3.5 text-[11.5px] hover:bg-white/[0.05] ${caps}`}
                            style={{ borderColor: c.lineSoft, color: active ? c.white : c.mute, background: active ? c.bg : undefined }}
                        >
                            {item.label}
                            {item.count ? (
                                <span className="font-jetbrains text-[10.5px] tabular-nums tracking-normal" style={{ color: active ? c.soft : c.faint }}>
                                    {item.count}
                                </span>
                            ) : null}
                            {active ? <span className="absolute inset-x-0 top-0 h-[2px]" style={{ background: c.red }} /> : null}
                        </button>
                    );
                })}
                <span className="ml-auto flex items-center pr-3 font-jetbrains text-[10.5px]" style={{ color: c.mute }}>
                    {"⌘⇧"}F
                </span>
            </div>
            <div className="flex min-h-0 flex-1 flex-col">
                {tab === "changes" ? <ChangesTelemetry /> : null}
                {tab === "files" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto py-1.5">
                        <Tree nodes={fileTree} depth={0} />
                    </div>
                ) : null}
                {tab === "search" ? <SearchTelemetry /> : null}
            </div>
            <ChecksTelemetry />
            <LiveFeed />
        </aside>
    );
}

export default function Bastion() {
    return (
        <div className="flex h-[100dvh] min-w-[1280px] flex-col overflow-hidden font-titillium antialiased" style={{ background: c.bg, color: c.text, ["--sb-thumb" as string]: "rgba(255,255,255,0.18)" }}>
            <TopStrip />
            <div className="flex min-h-0 flex-1">
                <Tower />
                <Center />
                <Telemetry />
            </div>
        </div>
    );
}
