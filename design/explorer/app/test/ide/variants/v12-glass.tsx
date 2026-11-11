"use client";

import { ArrowLeft, ArrowUp, Check, ChevronDown, ChevronRight, CircleDashed, FileCode2, Folder, FolderOpen, GitBranch, GitPullRequest, MessageCircle, Mic, Paperclip, Plus, Search, Settings2, SquareTerminal, X } from "lucide-react";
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

// Design 12, "Liquid Glass": every panel is a rounded glass island that floats over a deep
// wallpaper. The composer is a floating pill. Code and the terminal sit in a darker glass.

const c = {
    base: "#0a0e2a",
    text: "rgba(255,255,255,0.96)",
    soft: "rgba(255,255,255,0.78)",
    mute: "rgba(255,255,255,0.58)",
    faint: "rgba(255,255,255,0.4)",
    glass: "rgba(255,255,255,0.09)",
    glassHi: "rgba(255,255,255,0.16)",
    glassTop: "rgba(255,255,255,0.24)",
    dark: "rgba(6,9,30,0.52)",
    line: "rgba(255,255,255,0.12)",
    edge: "rgba(255,255,255,0.16)",
    add: "#86e8ae",
    del: "#ff97a3",
    amber: "#ffd479",
    orange: "#ffab66",
    blue: "#8ccbff",
};

/** The glass surface: a light translucent fill, a hairline edge and a 1px highlight on the top inside. */
const island: React.CSSProperties = {
    background: c.glass,
    border: `1px solid ${c.edge}`,
    boxShadow: "inset 0 1px 0 rgba(255,255,255,0.28), inset 0 0 0 1px rgba(255,255,255,0.03), 0 24px 60px -24px rgba(2,4,24,0.7)",
};
const darkGlass: React.CSSProperties = {
    background: c.dark,
    border: "1px solid rgba(255,255,255,0.09)",
    boxShadow: "inset 0 1px 0 rgba(255,255,255,0.08)",
};
const chipGlass: React.CSSProperties = {
    background: "rgba(255,255,255,0.12)",
    boxShadow: "inset 0 1px 0 rgba(255,255,255,0.22), inset 0 0 0 1px rgba(255,255,255,0.08)",
};
const menuGlass: React.CSSProperties = {
    background: "rgba(37,41,92,0.97)",
    border: "1px solid rgba(255,255,255,0.18)",
    boxShadow: "inset 0 1px 0 rgba(255,255,255,0.26), 0 24px 60px -12px rgba(2,4,24,0.75)",
};

const codeTheme: CodeTheme = {
    fg: "#e9edff",
    comment: "#8a93c2",
    keyword: "#ff9fd0",
    string: "#9df2ca",
    number: "#ffd58a",
    type: "#8fd6ff",
    fn: "#cdbdff",
    prop: "#b9c6ff",
    punct: "#99a2cf",
    gutter: "#5d6596",
    gutterActive: "#e9edff",
    activeLine: "rgba(255,255,255,0.055)",
    flash: "rgba(255,212,121,0.30)",
    link: "#8ccbff",
    hoverBg: "#232758",
    hoverBorder: "rgba(255,255,255,0.22)",
    hoverFg: "#f2f4ff",
};

const stateColor: Record<AgentState, string> = {
    working: c.amber,
    "needs-you": c.orange,
    idle: "rgba(255,255,255,0.28)",
    unread: c.blue,
    error: c.del,
};

function StateDot({ state, size = 8 }: { state: AgentState; size?: number }) {
    return <span className={`inline-block shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`} style={{ width: size, height: size, background: stateColor[state] }} title={agentStateLabels[state]} />;
}

function Counts({ added, removed }: { added: number; removed: number }) {
    return (
        <span className="shrink-0 font-sf-mono text-[10.5px] tabular-nums">
            <span style={{ color: c.add }}>+{compact(added)}</span> <span style={{ color: c.del }}>-{compact(removed)}</span>
        </span>
    );
}

function Wallpaper() {
    return (
        <div className="pointer-events-none absolute inset-0 overflow-hidden" aria-hidden>
            <div
                className="absolute inset-0"
                style={{
                    background:
                        "radial-gradient(60% 70% at 12% 8%, #4a2fc4 0%, transparent 62%), radial-gradient(55% 65% at 92% 92%, #0f9e96 0%, transparent 60%), radial-gradient(50% 60% at 62% 28%, #1e4fe0 0%, transparent 65%), radial-gradient(45% 55% at 22% 96%, #7a2aa8 0%, transparent 62%), #0a0e2a",
                }}
            />
            <div className="absolute left-[18%] top-[30%] size-[520px] rounded-full blur-[90px]" style={{ background: "rgba(124,92,255,0.5)" }} />
            <div className="absolute right-[14%] top-[6%] size-[380px] rounded-full blur-[80px]" style={{ background: "rgba(40,190,220,0.4)" }} />
            <div className="absolute bottom-[4%] left-[46%] h-[340px] w-[560px] rounded-full blur-[90px]" style={{ background: "rgba(30,90,255,0.45)" }} />
            <div className="absolute bottom-[26%] right-[6%] size-[300px] rounded-full blur-[80px]" style={{ background: "rgba(196,92,220,0.34)" }} />
        </div>
    );
}

// Sidebar island ---------------------------------------------------------------------

function Sidebar() {
    const { workspace, selectWorkspace } = useIde();
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    return (
        <aside className="flex w-[270px] shrink-0 flex-col rounded-[22px] backdrop-blur-2xl" style={island}>
            <div className="flex h-12 shrink-0 items-center gap-2 px-[18px]">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
                <button type="button" className="ml-auto flex size-7 items-center justify-center rounded-full transition-colors hover:bg-white/15" style={{ color: c.soft }} aria-label="New workspace" title="New workspace">
                    <Plus className="size-4" />
                </button>
            </div>
            <div className="px-2.5">
                <button type="button" className="flex w-full items-center gap-2.5 rounded-[14px] px-2 py-2 text-left transition-colors hover:bg-white/10">
                    <span className="flex size-8 items-center justify-center rounded-full text-[13px] font-semibold" style={{ ...chipGlass, color: c.text }}>
                        {org.initial}
                    </span>
                    <span className="min-w-0 flex-1 leading-tight">
                        <span className="block text-[13.5px] font-semibold" style={{ color: c.text }}>
                            {org.name}
                        </span>
                        <span className="block text-[11.5px]" style={{ color: c.mute }}>
                            {org.account}, {org.usage}% used
                        </span>
                    </span>
                    <ChevronDown className="size-3.5" style={{ color: c.mute }} />
                </button>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2.5 pb-2">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    return (
                        <section key={group.id} className="mt-3.5">
                            <div className="flex h-6 items-center justify-between px-2.5 text-[11px] font-semibold" style={{ color: c.mute }}>
                                {group.label}
                                <span className="font-normal tabular-nums">{rows.length}</span>
                            </div>
                            {rows.map((row) => {
                                const selected = row.id === workspace.id;
                                const loud = row.agent === "needs-you" || row.agent === "unread";
                                return (
                                    <button
                                        key={row.id}
                                        type="button"
                                        onClick={() => selectWorkspace(row.id)}
                                        className={`flex h-[34px] w-full items-center gap-2.5 rounded-[12px] px-2.5 text-left transition-colors ${selected ? "" : "hover:bg-white/[0.08]"}`}
                                        style={selected ? { background: c.glassHi, boxShadow: "inset 0 1px 0 rgba(255,255,255,0.26), inset 0 0 0 1px rgba(255,255,255,0.07)" } : undefined}
                                    >
                                        <StateDot state={row.agent} />
                                        <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: selected || loud ? c.text : c.soft, fontWeight: loud || selected ? 600 : 400 }}>
                                            {row.title}
                                        </span>
                                        {row.host !== "home" ? (
                                            <span className="shrink-0 text-[10.5px] font-medium" style={{ color: hosts[row.host].color }}>
                                                {hosts[row.host].short}
                                            </span>
                                        ) : null}
                                        <Counts added={row.added} removed={row.removed} />
                                    </button>
                                );
                            })}
                        </section>
                    );
                })}
            </div>
            <div className="flex h-11 shrink-0 items-center gap-2 border-t px-[18px] text-[12px]" style={{ borderColor: c.line, color: c.soft }}>
                <span className="size-2 rounded-full" style={{ background: hosts.home.color }} />
                Home Mac online
                <button type="button" className="ml-auto flex size-7 items-center justify-center rounded-full transition-colors hover:bg-white/15" style={{ color: c.mute }} aria-label="Settings" title="Settings">
                    <Settings2 className="size-4" />
                </button>
            </div>
        </aside>
    );
}

// Chat island ------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-7 items-center gap-2.5 text-[12.5px]">
            <span className="w-16 shrink-0" style={{ color: c.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate font-sf-mono text-[12px] underline decoration-white/30 underline-offset-[3px] hover:decoration-white" style={{ color: c.text }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="truncate font-sf-mono text-[12px]" style={{ color: c.text }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 font-sf-mono text-[11px] tabular-nums" style={{ color: c.mute }}>
                {call.kind === "read" ? call.lines : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} /> : null}
                {call.kind === "bash" ? (
                    <>
                        <span style={{ color: call.ok ? c.add : c.del }}>{call.result}</span> {call.seconds}s
                    </>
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
                className="space-y-2 text-[14px] leading-[1.65]"
                codeClassName="rounded-[7px] bg-[#06091e]/45 px-1.5 py-0.5 font-sf-mono text-[12px] text-white"
                linkClassName="rounded-full bg-white/15 px-2 py-0.5 font-sf-mono text-[12px] text-white shadow-[inset_0_1px_0_rgba(255,255,255,0.25)] hover:bg-white/25 cursor-pointer"
                boldClassName="font-semibold text-white"
                bulletClassName="text-white/40"
                listClassName="space-y-2"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-2 text-[12.5px]" style={{ color: c.mute }}>
                <CircleDashed className="size-3.5 shrink-0" />
                <span className="shrink-0" style={{ color: c.soft }}>
                    Thought for {block.seconds}s
                </span>
                <span className="truncate">{block.text}</span>
            </div>
        );
    }
    if (block.type === "tools") {
        const open = openTools.has(id);
        const single = block.calls.length === 1 ? block.calls[0] : null;
        return (
            <div className="rounded-[16px]" style={darkGlass}>
                <button type="button" onClick={() => toggleTools(id)} className="flex h-10 w-full items-center gap-2 rounded-[16px] px-3.5 text-left text-[13px] transition-colors hover:bg-white/[0.05]" style={{ color: c.text }} aria-expanded={open}>
                    <ChevronRight className={`size-3.5 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} />
                    <span className="shrink-0">{block.summary}</span>
                    {!open && !single ? (
                        <span className="truncate pl-1 font-sf-mono text-[11px]" style={{ color: c.faint }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join("  ")}
                        </span>
                    ) : null}
                    {single && single.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1.5 text-[12.5px]" style={{ color: single.ok ? c.add : c.del }}>
                            <Check className="size-3.5" /> {single.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="border-t px-3.5 py-2 pl-9" style={{ borderColor: c.line }}>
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
        <div
            className="rounded-[20px] p-4"
            style={{
                background: pending ? "rgba(255,171,102,0.16)" : "rgba(255,255,255,0.07)",
                border: `1px solid ${pending ? "rgba(255,190,130,0.5)" : c.line}`,
                boxShadow: "inset 0 1px 0 rgba(255,255,255,0.26)",
            }}
        >
            <div className="flex items-center gap-2 text-[13px]" style={{ color: c.text }}>
                <SquareTerminal className="size-4" style={{ color: pending ? c.orange : c.mute }} />
                <span className="font-semibold">{block.title}</span>
                <span style={{ color: c.soft }}>on</span>
                <span className="flex items-center gap-1.5 font-semibold">
                    <span className="size-2 rounded-full" style={{ background: host.color }} />
                    {host.name}
                </span>
                {pending ? (
                    <span className="ml-auto rounded-full px-2 py-0.5 text-[11px] font-semibold" style={{ background: "rgba(255,171,102,0.28)", color: "#ffe2c4" }}>
                        Needs you
                    </span>
                ) : null}
            </div>
            <div className="mt-3 rounded-[12px] px-3.5 py-2.5 font-sf-mono text-[12.5px]" style={{ ...darkGlass, color: c.text }}>
                <span style={{ color: c.faint }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="mt-3.5 flex items-center gap-2">
                    <button type="button" onClick={() => answerApproval("allowed")} className="h-8 rounded-full bg-white px-4 text-[13px] font-semibold text-[#141a44] transition-opacity hover:opacity-90">
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="h-8 rounded-full px-4 text-[13px] font-medium transition-colors hover:bg-white/25" style={{ ...chipGlass, color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="h-8 rounded-full px-3.5 text-[13px] font-medium transition-colors hover:bg-white/15" style={{ color: c.soft }}>
                        Deny
                    </button>
                    <span className="ml-auto text-[11.5px]" style={{ color: c.mute }}>
                        Return allows, Esc denies
                    </span>
                </div>
            ) : (
                <div className="mt-3.5 flex items-center gap-2 text-[13px] font-medium" style={{ color: approval === "denied" ? c.del : c.add }}>
                    {approval === "denied" ? <X className="size-4" /> : <Check className="size-4" />}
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
    const chip = "flex h-8 shrink-0 items-center gap-1.5 rounded-full px-3 text-[12.5px] transition-colors hover:bg-white/25";
    return (
        <div className="pointer-events-none absolute inset-x-0 bottom-0 z-20 px-6 pb-3.5">
            <div ref={ref} className="pointer-events-auto relative mx-auto max-w-[760px]">
                <div
                    className="flex min-h-[56px] items-center gap-1.5 rounded-[28px] py-2 pl-2.5 pr-2 backdrop-blur-2xl"
                    style={{ background: "rgba(44,50,112,0.88)", border: "1px solid rgba(255,255,255,0.22)", boxShadow: "inset 0 1px 0 rgba(255,255,255,0.34), 0 18px 44px -14px rgba(2,4,24,0.75)" }}
                >
                    <button type="button" className="flex size-9 shrink-0 items-center justify-center rounded-full transition-colors hover:bg-white/15" style={{ color: c.soft }} aria-label="Attach a file" title="Attach a file">
                        <Paperclip className="size-4" />
                    </button>
                    <textarea
                        value={draft}
                        onChange={(event) => setDraft(event.target.value)}
                        onKeyDown={(event) => {
                            if (event.key === "Enter" && !event.shiftKey) {
                                event.preventDefault();
                                send();
                            }
                        }}
                        rows={1}
                        placeholder="Ask for a change"
                        aria-label="Message"
                        className="block min-w-0 flex-1 resize-none bg-transparent py-1.5 text-[14px] leading-[1.5] outline-none placeholder:text-white/50"
                        style={{ color: c.text }}
                    />
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className={chip} style={{ ...chipGlass, color: c.text }} aria-haspopup="listbox" aria-expanded={menu === "model"}>
                        <span className="font-medium">{model.name}</span>
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className={chip} style={{ ...chipGlass, color: c.text }} aria-haspopup="listbox" aria-expanded={menu === "effort"}>
                        {effort}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" className="flex size-9 shrink-0 items-center justify-center rounded-full transition-colors hover:bg-white/15" style={{ color: c.soft }} aria-label="Dictate" title="Dictate">
                        <Mic className="size-4" />
                    </button>
                    <button type="button" onClick={send} className="flex size-9 shrink-0 items-center justify-center rounded-full transition-colors" style={draft.trim() ? { background: "#ffffff", color: "#141a44" } : { ...chipGlass, color: c.mute }} aria-label="Send">
                        <ArrowUp className="size-4" strokeWidth={2.5} />
                    </button>
                </div>
                <div className="mt-1.5 flex items-center justify-center gap-1.5 text-[11px]" style={{ color: c.mute }}>
                    <span className="size-[6px] rounded-full" style={{ background: host.color }} />
                    Runs on {host.name}. Return sends, @ adds a file, / runs a skill.
                </div>
                {menu === "model" ? (
                    <div className="absolute bottom-[calc(100%+8px)] right-[186px] z-40 w-[320px] rounded-[20px] p-1.5 backdrop-blur-2xl" style={menuGlass} role="listbox">
                        {(["Claude Code", "OpenCode"] as const).map((agent, groupIndex) => (
                            <div key={agent} className={groupIndex > 0 ? "mt-1 border-t pt-1" : ""} style={{ borderColor: c.line }}>
                                <div className="px-3 pb-1 pt-2 text-[11px] font-semibold" style={{ color: c.mute }}>
                                    {agent}
                                </div>
                                {models
                                    .filter((item) => item.agent === agent)
                                    .map((item) => (
                                        <button
                                            key={item.id}
                                            type="button"
                                            role="option"
                                            aria-selected={item.id === model.id}
                                            onClick={() => {
                                                setModel(item.id);
                                                setMenu(null);
                                            }}
                                            className="flex w-full items-center gap-2 rounded-[14px] px-3 py-1.5 text-left transition-colors hover:bg-white/15"
                                            style={item.id === model.id ? { background: "rgba(255,255,255,0.1)" } : undefined}
                                        >
                                            <span className="flex-1 leading-tight">
                                                <span className="block text-[13px] font-medium" style={{ color: c.text }}>
                                                    {item.name}
                                                </span>
                                                <span className="block text-[11.5px]" style={{ color: c.mute }}>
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
                    <div className="absolute bottom-[calc(100%+8px)] right-[88px] z-40 w-[190px] rounded-[20px] p-1.5 backdrop-blur-2xl" style={menuGlass} role="listbox">
                        <div className="px-3 pb-1 pt-2 text-[11px] font-semibold" style={{ color: c.mute }}>
                            Effort
                        </div>
                        {efforts.map((item) => (
                            <button
                                key={item}
                                type="button"
                                role="option"
                                aria-selected={item === effort}
                                onClick={() => {
                                    setEffort(item);
                                    setMenu(null);
                                }}
                                className="flex h-8 w-full items-center justify-between rounded-[14px] px-3 text-left text-[13px] transition-colors hover:bg-white/15"
                                style={{ color: c.text, background: item === effort ? "rgba(255,255,255,0.1)" : undefined }}
                            >
                                {item}
                                {item === effort ? <Check className="size-4" /> : null}
                            </button>
                        ))}
                    </div>
                ) : null}
            </div>
        </div>
    );
}

function ChatView() {
    const { chat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <div className="relative flex min-h-0 flex-1 flex-col">
            <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto">
                <div className="mx-auto max-w-[760px] space-y-6 px-6 pb-[124px] pt-5">
                    {chat.messages.length === 0 ? (
                        <div className="pt-24 text-center text-[13.5px]" style={{ color: c.mute }}>
                            New chat in {terminalCwd}. Ask for a change.
                        </div>
                    ) : null}
                    {chat.messages.map((message) =>
                        message.role === "user" ? (
                            <div key={message.id} className="flex flex-col items-end">
                                <div className="max-w-[82%] rounded-[20px] rounded-br-[8px] px-4 py-2.5 text-[14px] leading-[1.55]" style={{ background: c.glassHi, color: c.text, boxShadow: "inset 0 1px 0 rgba(255,255,255,0.3), inset 0 0 0 1px rgba(255,255,255,0.08)" }}>
                                    {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} codeClassName="font-sf-mono text-[0.9em]" /> : null))}
                                </div>
                                <span className="mr-1.5 mt-1 text-[11px]" style={{ color: c.faint }}>
                                    {message.time}
                                </span>
                            </div>
                        ) : (
                            <div key={message.id} className="space-y-3.5" style={{ color: "rgba(255,255,255,0.92)" }}>
                                {message.blocks.map((block, index) => (
                                    <Block key={index} block={block} id={`${message.id}-${index}`} />
                                ))}
                                <div className="text-[11px]" style={{ color: c.faint }}>
                                    {chat.model}, {message.time}
                                    {message.seconds ? `, ${message.seconds}s` : ""}
                                </div>
                            </div>
                        ),
                    )}
                    {chat.state === "working" ? (
                        <div className="flex items-center gap-2 text-[13px]" style={{ color: c.amber }}>
                            <span className="ide-pulse size-2 rounded-full" style={{ background: c.amber }} /> Working
                        </div>
                    ) : null}
                </div>
            </div>
            <Composer />
        </div>
    );
}

function CodePane() {
    const { activeFile, canGoBack, goBack } = useIde();
    if (!activeFile) return null;
    const segments = activeFile.split("/");
    return (
        <div className="flex min-h-0 flex-1 flex-col px-2.5 pb-2.5">
            <div className="flex min-h-0 flex-1 flex-col overflow-hidden rounded-[16px]" style={darkGlass}>
                <div className="flex h-10 shrink-0 items-center gap-1.5 border-b px-3 text-[12px]" style={{ borderColor: c.line, color: c.mute }}>
                    <button type="button" disabled={!canGoBack} onClick={goBack} className="flex size-7 items-center justify-center rounded-full transition-colors hover:bg-white/15 disabled:opacity-30 disabled:hover:bg-transparent" style={{ color: c.text }} aria-label="Go back" title="Go back">
                        <ArrowLeft className="size-4" />
                    </button>
                    <span className="flex min-w-0 items-center gap-1.5 overflow-hidden whitespace-nowrap">
                        {segments.map((segment, index) => (
                            <span key={index} className="flex items-center gap-1.5">
                                {index > 0 ? <ChevronRight className="size-3" style={{ color: c.faint }} /> : null}
                                <span style={{ color: index === segments.length - 1 ? c.text : c.mute }}>{segment}</span>
                            </span>
                        ))}
                    </span>
                    <span className="ml-auto shrink-0 pl-3 text-[11.5px]">{"⌘"}-click a name to open its definition</span>
                </div>
                <div className="min-h-0 flex-1 overflow-auto">
                    <CodeView path={activeFile} theme={codeTheme} className="font-sf-mono text-[12.5px] leading-[21px]" gutterWidth={56} padTop={12} />
                </div>
                <div className="flex h-7 shrink-0 items-center gap-4 border-t px-4 text-[11px]" style={{ borderColor: c.line, color: c.mute }}>
                    <span>{languageOf(activeFile)}</span>
                    <span>Spaces: 4</span>
                    <span className="ml-auto flex items-center gap-1.5">
                        <span className="size-[6px] rounded-full" style={{ background: hosts.home.color }} />
                        Saved on Home Mac
                    </span>
                </div>
            </div>
        </div>
    );
}

function ChatIsland() {
    const { workspace, chats, chat, selectChat, newChat, openFiles, activeFile, openFile, closeFile, center, setCenter } = useIde();
    const host = hosts[workspace.host];
    const active = { background: c.glassHi, boxShadow: "inset 0 1px 0 rgba(255,255,255,0.28), inset 0 0 0 1px rgba(255,255,255,0.07)", color: c.text };
    return (
        <main className="flex min-w-0 flex-1 flex-col rounded-[22px] backdrop-blur-2xl" style={island}>
            <header className="flex h-[52px] shrink-0 items-center gap-3 px-5">
                <span className="truncate text-[15px] font-semibold" style={{ color: c.text }}>
                    {workspace.title}
                </span>
                <span className="flex min-w-0 items-center gap-1.5 truncate font-sf-mono text-[11.5px]" style={{ color: c.mute }}>
                    <GitBranch className="size-3.5 shrink-0" /> {workspace.branch}
                </span>
                <span className="flex h-6 shrink-0 items-center gap-1.5 rounded-full px-2.5 text-[11.5px] font-medium" style={{ ...chipGlass, color: c.text }}>
                    <span className="size-[7px] rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
                <button type="button" className="ml-auto flex h-8 shrink-0 items-center gap-1.5 rounded-full px-3.5 text-[12.5px] font-medium transition-colors hover:bg-white/25" style={{ ...chipGlass, color: c.text }}>
                    <GitPullRequest className="size-3.5" /> {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                </button>
            </header>
            <div className="flex h-11 shrink-0 items-center gap-1 overflow-hidden px-3.5 pb-2.5">
                {chats.map((item) => {
                    const on = center === "chat" && item.id === chat.id;
                    return (
                        <button key={item.id} type="button" onClick={() => selectChat(item.id)} className={`flex h-8 shrink-0 items-center gap-2 rounded-full px-3 text-[12.5px] transition-colors ${on ? "font-medium" : "hover:bg-white/10"}`} style={on ? active : { color: c.soft }}>
                            <MessageCircle className="size-3.5" />
                            <span className="max-w-[150px] truncate">{item.title}</span>
                            {item.state !== "idle" ? <StateDot state={item.state} size={7} /> : null}
                        </button>
                    );
                })}
                <button type="button" onClick={newChat} className="flex size-8 shrink-0 items-center justify-center rounded-full transition-colors hover:bg-white/15" style={{ color: c.soft }} aria-label="New chat" title="New chat">
                    <Plus className="size-4" />
                </button>
                {openFiles.length ? <span className="mx-1.5 h-4 w-px shrink-0" style={{ background: c.edge }} /> : null}
                {openFiles.map((path) => {
                    const on = center === "code" && path === activeFile;
                    return (
                        <span key={path} className={`group flex h-8 shrink-0 items-center gap-1 rounded-full pl-3 pr-1.5 text-[12.5px] transition-colors ${on ? "font-medium" : "hover:bg-white/10"}`} style={on ? active : { color: c.soft }}>
                            <button type="button" onClick={() => (path === activeFile ? setCenter("code") : openFile(path))} className="flex items-center gap-1.5">
                                <FileCode2 className="size-3.5" />
                                <span className="font-sf-mono text-[12px]">{baseName(path)}</span>
                            </button>
                            <button type="button" onClick={() => closeFile(path)} className="flex size-5 items-center justify-center rounded-full opacity-0 transition-opacity hover:bg-white/20 focus-visible:opacity-100 group-hover:opacity-100" aria-label={`Close ${baseName(path)}`}>
                                <X className="size-3" />
                            </button>
                        </span>
                    );
                })}
            </div>
            {center === "code" && activeFile ? <CodePane /> : <ChatView />}
        </main>
    );
}

// Right island: files, changes, checks, search ---------------------------------------------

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
                            className={`flex h-[27px] w-full items-center gap-1.5 rounded-[10px] pr-2.5 text-left text-[12.5px] transition-colors ${active ? "" : "hover:bg-white/[0.08]"}`}
                            style={{ paddingLeft: 8 + depth * 13, background: active ? c.glassHi : undefined, color: active ? c.text : node.mark ? c.amber : c.soft, boxShadow: active ? "inset 0 1px 0 rgba(255,255,255,0.24)" : undefined }}
                        >
                            {node.kind === "dir" ? (
                                <>
                                    <ChevronRight className={`size-3 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.faint }} />
                                    {open ? <FolderOpen className="size-3.5 shrink-0" style={{ color: c.blue }} /> : <Folder className="size-3.5 shrink-0" style={{ color: c.blue }} />}
                                </>
                            ) : (
                                <>
                                    <span className="w-3 shrink-0" />
                                    <FileCode2 className="size-3.5 shrink-0" style={{ color: active ? c.text : c.mute }} />
                                </>
                            )}
                            <span className="truncate">{node.name}</span>
                            {node.mark ? (
                                <span className="ml-auto font-sf-mono text-[10.5px] font-semibold" style={{ color: c.amber }}>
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
            <div className="shrink-0 px-3 pt-1">
                <div className="flex h-9 items-center gap-2 rounded-full px-3.5 focus-within:ring-2 focus-within:ring-white/35" style={darkGlass}>
                    <Search className="size-3.5 shrink-0" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-sf-mono text-[12.5px] outline-none placeholder:text-white/45 selection:bg-white/30"
                        style={{ color: c.text }}
                    />
                    <span className="shrink-0 text-[11px]" style={{ color: c.mute }}>
                        {"⌘⇧"}F
                    </span>
                </div>
                <div className="px-2 py-2 text-[11.5px] tabular-nums" style={{ color: c.mute }}>
                    {resultCount} results in {results.length} files
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                {results.map((file) => (
                    <div key={file.path} className="mb-2">
                        <div className="flex h-7 items-center gap-1.5 px-2 text-[12.5px]">
                            <FileCode2 className="size-3.5 shrink-0" style={{ color: c.blue }} />
                            <span className="shrink-0 font-medium" style={{ color: c.text }}>
                                {baseName(file.path)}
                            </span>
                            <span className="truncate text-[11px]" style={{ color: c.mute }}>
                                {dirName(file.path)}
                            </span>
                            <span className="ml-auto shrink-0 rounded-full px-1.5 text-[10.5px] tabular-nums" style={{ background: "rgba(255,255,255,0.14)", color: c.text }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-[26px] w-full items-center gap-2.5 rounded-[10px] pl-7 pr-2 text-left transition-colors hover:bg-white/10">
                                <span className="w-5 shrink-0 text-right font-sf-mono text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-sf-mono text-[11.5px]" style={{ color: c.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[4px] bg-[#ffd479]/30 text-[#ffe9b8]" />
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
            <div className="shrink-0 px-2 pb-2">
                {changes.map((item) => {
                    const active = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            className={`flex h-8 w-full items-center gap-2 rounded-[10px] px-2.5 text-left text-[12.5px] transition-colors ${active ? "" : "hover:bg-white/[0.08]"}`}
                            style={active ? { background: c.glassHi, boxShadow: "inset 0 1px 0 rgba(255,255,255,0.24)" } : undefined}
                        >
                            <FileCode2 className="size-3.5 shrink-0" style={{ color: active ? c.text : c.mute }} />
                            <span className="shrink-0" style={{ color: c.text }}>
                                {baseName(item.path)}
                            </span>
                            <span className="truncate text-[11px]" style={{ color: c.mute }}>
                                {dirName(item.path)}
                            </span>
                            <span className="ml-auto">
                                <Counts added={item.added} removed={item.removed} />
                            </span>
                        </button>
                    );
                })}
            </div>
            <div className="mx-2.5 mb-2.5 min-h-0 flex-1 overflow-auto rounded-[14px] font-sf-mono text-[11.5px] leading-[19px]" style={darkGlass}>
                <div className="min-w-max py-1.5">
                    {change.diff.map((line, index) =>
                        line.kind === "hunk" ? (
                            <div key={index} className="whitespace-pre px-3 py-1 text-[11px]" style={{ color: c.blue }}>
                                {line.text}
                            </div>
                        ) : (
                            <button
                                key={index}
                                type="button"
                                onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                title={line.newLine ? `Open at line ${line.newLine}` : undefined}
                                className="flex w-full whitespace-pre text-left hover:brightness-125"
                                style={{
                                    background: line.kind === "add" ? "rgba(134,232,174,0.13)" : line.kind === "del" ? "rgba(255,151,163,0.13)" : undefined,
                                    color: line.kind === "add" ? "#d3f8e1" : line.kind === "del" ? "#ffd5da" : c.soft,
                                }}
                            >
                                <span className="w-8 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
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
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-2.5 pb-3">
            {checks.map((check) => {
                const color = check.state === "passed" ? c.add : check.state === "running" ? c.amber : check.state === "failed" ? c.del : c.faint;
                return (
                    <div key={check.name} className="mb-1.5 flex h-10 items-center gap-2.5 rounded-[12px] px-3 text-[13px]" style={{ background: "rgba(255,255,255,0.06)", boxShadow: "inset 0 1px 0 rgba(255,255,255,0.12)" }}>
                        {check.state === "passed" ? <Check className="size-4 shrink-0" style={{ color }} /> : check.state === "running" ? <CircleDashed className="ide-pulse size-4 shrink-0" style={{ color }} /> : check.state === "failed" ? <X className="size-4 shrink-0" style={{ color }} /> : <span className="mx-1 size-2 shrink-0 rounded-full" style={{ boxShadow: `inset 0 0 0 1.5px ${c.faint}` }} />}
                        <span style={{ color: check.state === "skipped" ? c.mute : c.text }}>{check.name}</span>
                        <span className="ml-auto text-[11.5px] tabular-nums" style={{ color: check.state === "running" ? c.amber : c.mute }}>
                            {check.state === "skipped" ? "Skipped" : check.state === "running" ? `Running, ${check.duration}` : check.duration}
                        </span>
                    </div>
                );
            })}
        </div>
    );
}

function RightIsland() {
    const { sideTab, setSideTab, openSearch } = useIde();
    const tabs: { id: SideTab; label: string; count?: number }[] = [
        { id: "files", label: "Files" },
        { id: "changes", label: "Changes", count: changes.length },
        { id: "checks", label: "Checks" },
        { id: "search", label: "Search" },
    ];
    return (
        <section className="flex min-h-0 flex-1 flex-col rounded-[22px] backdrop-blur-2xl" style={island}>
            <div className="shrink-0 p-2.5">
                <div className="flex h-9 items-center rounded-full p-[3px]" style={{ background: "rgba(6,9,30,0.34)", boxShadow: "inset 0 1px 2px rgba(0,0,0,0.3), inset 0 0 0 1px rgba(255,255,255,0.06)" }} role="tablist" aria-label="Side panel">
                    {tabs.map((tab) => {
                        const active = sideTab === tab.id;
                        return (
                            <button
                                key={tab.id}
                                type="button"
                                role="tab"
                                aria-selected={active}
                                onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))}
                                className={`flex h-full flex-1 items-center justify-center gap-1.5 rounded-full text-[12.5px] transition-colors ${active ? "font-semibold" : "hover:text-white"}`}
                                style={active ? { background: "rgba(255,255,255,0.22)", color: c.text, boxShadow: "inset 0 1px 0 rgba(255,255,255,0.4), 0 2px 8px rgba(2,4,24,0.35)" } : { color: c.soft }}
                            >
                                {tab.label}
                                {tab.count ? (
                                    <span className="text-[11px] font-normal tabular-nums" style={{ color: c.mute }}>
                                        {tab.count}
                                    </span>
                                ) : null}
                            </button>
                        );
                    })}
                </div>
            </div>
            {sideTab === "files" ? (
                <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                    <Tree nodes={fileTree} depth={0} />
                </div>
            ) : null}
            {sideTab === "changes" ? <ChangesPanel /> : null}
            {sideTab === "checks" ? <ChecksPanel /> : null}
            {sideTab === "search" ? <SearchPanel /> : null}
        </section>
    );
}

function TerminalIsland() {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const host = hosts[terminal.host];
    return (
        <section className="flex h-[38%] min-h-[250px] shrink-0 flex-col overflow-hidden rounded-[22px] backdrop-blur-2xl" style={{ ...island, background: "rgba(6,9,30,0.5)" }}>
            <div className="flex h-11 shrink-0 items-center gap-1 px-2.5">
                {terminals.map((item) => {
                    const active = item.id === terminal.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => setTerminalId(item.id)}
                            className={`flex h-7 items-center gap-1.5 rounded-full px-3 text-[12px] transition-colors ${active ? "" : "hover:bg-white/10"}`}
                            style={active ? { ...chipGlass, color: c.text } : { color: c.soft }}
                        >
                            <span className="size-[7px] rounded-full" style={{ background: hosts[item.host].color }} />
                            <span className="font-sf-mono">{item.title}</span>
                            <span className="text-[11.5px]" style={{ color: hosts[item.host].color }}>
                                {hosts[item.host].name}
                            </span>
                        </button>
                    );
                })}
                <button type="button" className="flex size-7 items-center justify-center rounded-full transition-colors hover:bg-white/15" style={{ color: c.soft }} aria-label="New terminal" title="New terminal">
                    <Plus className="size-3.5" />
                </button>
                <span className="ml-auto pr-2 text-[11px] font-semibold" style={{ color: c.mute }}>
                    Terminal
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-3 font-sf-mono text-[11.5px] leading-[18px]">
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className={`whitespace-pre-wrap break-words ${index > 0 ? "mt-2" : ""}`}>
                            <span style={{ color: host.color }}>{terminalCwd}</span>
                            <span style={{ color: c.mute }}> ({workspace.branch}) </span>
                            <span style={{ color: c.text }}>{line.text}</span>
                        </div>
                    ) : (
                        <div key={index} className="min-h-[18px] whitespace-pre-wrap break-words" style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.faint : line.kind === "head" ? c.text : c.soft }}>
                            {line.text}
                        </div>
                    ),
                )}
                <div className="mt-2">
                    <span style={{ color: host.color }}>{terminalCwd}</span>
                    <span style={{ color: c.mute }}> ({workspace.branch}) </span>
                    <span className="ide-caret inline-block h-[13px] w-[7px] translate-y-[2px] rounded-[1px]" style={{ background: c.text }} />
                </div>
            </div>
        </section>
    );
}

export default function Glass() {
    return (
        <div className="relative h-[100dvh] min-w-[1240px] overflow-hidden font-system antialiased" style={{ background: c.base, color: c.text, ["--sb-thumb" as string]: "rgba(255,255,255,0.22)" }}>
            <Wallpaper />
            <div className="relative flex h-full gap-2.5 p-2.5">
                <Sidebar />
                <ChatIsland />
                <div className="flex w-[408px] shrink-0 flex-col gap-2.5">
                    <RightIsland />
                    <TerminalIsland />
                </div>
            </div>
        </div>
    );
}
