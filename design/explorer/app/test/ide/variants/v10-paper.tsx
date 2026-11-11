"use client";

import { ArrowLeft, ArrowUp, Check, ChevronDown, ChevronRight, CircleDashed, GitBranch, GitPullRequest, Mic, Minus, Paperclip, Plus, Search, Settings, X } from "lucide-react";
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
    type HostId,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import { useIde, type SideTab } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 10, "Paper": day mode. Warm paper and ink, serif titles, a light code theme printed in
// deep red, olive and navy. Conductor's three columns with room to breathe. You speak in quotes.

const c = {
    paper: "#f7f4ee",
    side: "#f1ede4",
    sheet: "#fdfbf7",
    cream: "#efe9dc",
    line: "rgba(29,27,23,0.11)",
    lineSoft: "rgba(29,27,23,0.065)",
    ink: "#1d1b17",
    soft: "#4b473f",
    mute: "#857f72",
    faint: "#aea798",
    vermilion: "#d43d1a",
    add: "#3d7a35",
    del: "#b3261e",
    ochre: "#b0741a",
    navy: "#1f3f7a",
};

// The shared host colors are tuned for dark screens. These are the same hues, inked for paper.
const hostInk: Record<HostId, string> = { home: "#2f8a4c", this: "#2c64c4", work: "#b8730f" };

const codeTheme: CodeTheme = {
    fg: "#33302a",
    comment: "#978f7f",
    keyword: "#a3271f",
    string: "#5d6a1c",
    number: "#96560f",
    type: "#1f3f7a",
    fn: "#141210",
    prop: "#4b473f",
    punct: "#8c8577",
    gutter: "#bdb6a7",
    gutterActive: "#4b473f",
    activeLine: "rgba(29,27,23,0.04)",
    flash: "rgba(212,61,26,0.20)",
    link: "#1f3f7a",
    hoverBg: "#fdfbf7",
    hoverBorder: "rgba(29,27,23,0.18)",
    hoverFg: "#1d1b17",
};

const stateColor: Record<AgentState, string> = {
    working: c.ochre,
    "needs-you": c.vermilion,
    idle: c.faint,
    unread: c.navy,
    error: c.del,
};

function StateDot({ state, size = 7 }: { state: AgentState; size?: number }) {
    return (
        <span
            className={`inline-block shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`}
            style={state === "idle" ? { width: size, height: size, boxShadow: `inset 0 0 0 1px ${c.faint}` } : { width: size, height: size, background: stateColor[state] }}
            title={agentStateLabels[state]}
        />
    );
}

function HostDot({ host }: { host: HostId }) {
    return <span className="inline-block size-[6px] shrink-0 rounded-full" style={{ background: hostInk[host] }} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="rounded-[4px] border px-1 py-px font-inter text-[10.5px] font-medium" style={{ borderColor: c.line, color: c.mute, background: c.sheet }}>
            {children}
        </kbd>
    );
}

function Counts({ added, removed, className = "text-[11px]" }: { added: number; removed: number; className?: string }) {
    return (
        <span className={`shrink-0 font-plex-mono tabular-nums ${className}`}>
            <span style={{ color: c.add }}>+{compact(added)}</span> <span style={{ color: c.del }}>-{compact(removed)}</span>
        </span>
    );
}

// Left: workspaces -----------------------------------------------------------------

function Sidebar() {
    const { workspace, selectWorkspace } = useIde();
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    return (
        <aside className="flex w-[288px] shrink-0 flex-col border-r" style={{ background: c.side, borderColor: c.line }}>
            <div className="flex h-12 shrink-0 items-center gap-2 px-5">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
                <button type="button" className="ml-auto rounded-md p-1.5 transition-colors hover:bg-black/[0.05]" style={{ color: c.mute }} aria-label="Search workspaces">
                    <Search className="size-4" />
                </button>
                <button type="button" className="rounded-md p-1.5 transition-colors hover:bg-black/[0.05]" style={{ color: c.mute }} aria-label="New workspace">
                    <Plus className="size-4" />
                </button>
            </div>
            <button type="button" className="mx-3 flex items-center gap-3 rounded-lg px-2 py-2 text-left transition-colors hover:bg-black/[0.04]">
                <span className="flex size-8 items-center justify-center rounded-full border font-newsreader text-[17px] italic" style={{ borderColor: c.ink, color: c.ink }}>
                    {org.initial}
                </span>
                <span className="min-w-0 flex-1">
                    <span className="block font-newsreader text-[17px] font-medium leading-5" style={{ color: c.ink }}>
                        {org.name}
                    </span>
                    <span className="block text-[11.5px]" style={{ color: c.mute }}>
                        {org.account}, {org.usage}% used
                    </span>
                </span>
                <ChevronDown className="size-3.5" style={{ color: c.mute }} />
            </button>
            <div className="mt-1 min-h-0 flex-1 overflow-y-auto px-3 pb-4">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    return (
                        <section key={group.id} className="mt-5">
                            <div className="mb-1 flex items-baseline gap-2 border-b px-2 pb-1.5" style={{ borderColor: c.line }}>
                                <span className="font-newsreader text-[15px] italic" style={{ color: c.soft }}>
                                    {group.label}
                                </span>
                                <span className="ml-auto text-[11px] tabular-nums" style={{ color: c.mute }}>
                                    {rows.length}
                                </span>
                            </div>
                            {rows.map((row) => {
                                const selected = row.id === workspace.id;
                                const loud = row.agent === "needs-you" || row.agent === "unread";
                                return (
                                    <button
                                        key={row.id}
                                        type="button"
                                        onClick={() => selectWorkspace(row.id)}
                                        className={`flex w-full items-start gap-2.5 rounded-lg border px-2 py-2 text-left transition-colors ${selected ? "" : "hover:bg-black/[0.035]"}`}
                                        style={{ background: selected ? c.sheet : undefined, borderColor: selected ? c.line : "transparent", boxShadow: selected ? "0 1px 2px rgba(29,27,23,0.05)" : undefined }}
                                    >
                                        <span className="flex h-[18px] items-center">
                                            <StateDot state={row.agent} />
                                        </span>
                                        <span className="min-w-0 flex-1">
                                            <span className="flex items-center gap-2">
                                                <span className="min-w-0 flex-1 truncate text-[13px] leading-[18px]" style={{ color: c.ink, fontWeight: loud || selected ? 600 : 450 }}>
                                                    {row.title}
                                                </span>
                                                <Counts added={row.added} removed={row.removed} className="text-[10.5px]" />
                                            </span>
                                            <span className="mt-0.5 flex items-center gap-1.5 text-[11.5px] leading-4" style={{ color: row.agent === "needs-you" ? c.vermilion : row.agent === "error" ? c.del : c.mute }}>
                                                <span className="min-w-0 flex-1 truncate">{row.preview}</span>
                                                {row.host !== "home" ? (
                                                    <span className="flex shrink-0 items-center gap-1" style={{ color: hostInk[row.host] }}>
                                                        <HostDot host={row.host} />
                                                        {hosts[row.host].short}
                                                    </span>
                                                ) : (
                                                    <span className="shrink-0 tabular-nums" style={{ color: c.faint }}>
                                                        {row.updated}
                                                    </span>
                                                )}
                                            </span>
                                        </span>
                                    </button>
                                );
                            })}
                        </section>
                    );
                })}
            </div>
            <div className="flex h-11 shrink-0 items-center gap-2 border-t px-5 text-[12px]" style={{ borderColor: c.line, color: c.soft }}>
                <HostDot host="home" />
                Home Mac online
                <button type="button" className="ml-auto rounded-md p-1.5 transition-colors hover:bg-black/[0.05]" style={{ color: c.mute }} aria-label="Settings">
                    <Settings className="size-4" />
                </button>
            </div>
        </aside>
    );
}

// Middle: chat ---------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex items-baseline gap-3 py-[3px]">
            <span className="w-16 shrink-0 font-newsreader text-[13.5px] italic" style={{ color: c.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate font-plex-mono text-[12px] underline decoration-black/20 underline-offset-[3px] hover:decoration-black/60" style={{ color: c.ink }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="truncate font-plex-mono text-[12px]" style={{ color: c.ink }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 font-plex-mono text-[11px] tabular-nums" style={{ color: c.mute }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} /> : null}
                {call.kind === "bash" ? (
                    <>
                        <span style={{ color: call.ok ? c.add : c.del }}>{call.result}</span>, {call.seconds}s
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
                className="space-y-2.5 text-[14.5px] leading-[1.7]"
                codeClassName="rounded-[4px] bg-[#1d1b17]/[0.06] px-1.5 py-px font-plex-mono text-[12.5px] text-[#1d1b17]"
                linkClassName="font-plex-mono text-[12.5px] text-[#1f3f7a] underline decoration-[#1f3f7a]/35 underline-offset-[3px] hover:decoration-[#1f3f7a] cursor-pointer"
                boldClassName="font-semibold text-[#1d1b17]"
                bulletClassName="text-[#aea798]"
                listClassName="space-y-2"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <p className="font-newsreader text-[15px] italic leading-[1.5]" style={{ color: c.mute }}>
                <CircleDashed className="mr-2 inline size-3.5 -translate-y-px" />
                Thought for {block.seconds}s. {block.text}
            </p>
        );
    }
    if (block.type === "tools") {
        const open = openTools.has(id);
        const single = block.calls.length === 1 ? block.calls[0] : null;
        return (
            <div className="border-y" style={{ borderColor: c.line }}>
                <button type="button" onClick={() => toggleTools(id)} className="group flex w-full items-center gap-2.5 py-2 text-left text-[13px]" style={{ color: c.soft }}>
                    {open ? <Minus className="size-3.5" style={{ color: c.mute }} /> : <Plus className="size-3.5" style={{ color: c.mute }} />}
                    <span className="shrink-0 group-hover:underline group-hover:decoration-black/30 group-hover:underline-offset-[3px]">{block.summary}</span>
                    {!open && !single ? (
                        <span className="truncate font-plex-mono text-[11px]" style={{ color: c.faint }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join(", ")}
                        </span>
                    ) : null}
                    {single && single.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1.5 text-[12.5px]" style={{ color: single.ok ? c.add : c.del }}>
                            <Check className="size-3.5" /> {single.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="border-t py-2 pl-6" style={{ borderColor: c.lineSoft }}>
                        {block.calls.map((call, index) => (
                            <ToolLine key={index} call={call} />
                        ))}
                    </div>
                ) : null}
            </div>
        );
    }
    const pending = approval === "pending";
    return (
        <div className="rounded-[10px] border" style={{ borderColor: pending ? c.vermilion : c.line, background: c.sheet, boxShadow: pending ? "0 1px 0 rgba(212,61,26,0.12), 0 8px 24px -16px rgba(29,27,23,0.35)" : undefined }}>
            <div className="px-5 pt-4">
                <div className="text-[10.5px] font-semibold uppercase tracking-[0.14em]" style={{ color: pending ? c.vermilion : c.mute }}>
                    {pending ? "Needs you" : "Answered"}
                </div>
                <div className="mt-1 flex items-center gap-2 font-newsreader text-[19px] font-medium leading-6" style={{ color: c.ink }}>
                    {block.title} on {hosts[block.host].name}
                    <HostDot host={block.host} />
                </div>
            </div>
            <div className="mx-5 mt-3 rounded-md border px-3.5 py-2.5 font-plex-mono text-[13px]" style={{ borderColor: c.line, background: c.cream, color: c.ink }}>
                <span style={{ color: c.mute }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="flex items-center gap-2 px-5 py-4">
                    <button type="button" onClick={() => answerApproval("allowed")} className="rounded-md px-4 py-1.5 text-[13px] font-semibold transition-opacity hover:opacity-85" style={{ background: c.ink, color: c.paper }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="rounded-md border px-3.5 py-1.5 text-[13px] font-medium transition-colors hover:bg-black/[0.04]" style={{ borderColor: "rgba(29,27,23,0.25)", color: c.ink }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="rounded-md px-3 py-1.5 text-[13px] font-medium transition-colors hover:bg-black/[0.04]" style={{ color: c.soft }}>
                        Deny
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11.5px]" style={{ color: c.mute }}>
                        <Kbd>{"↵"}</Kbd> allow <Kbd>esc</Kbd> deny
                    </span>
                </div>
            ) : (
                <div className="flex items-center gap-2 px-5 py-4 text-[13px] font-medium" style={{ color: approval === "denied" ? c.del : c.add }}>
                    {approval === "denied" ? <X className="size-3.5" /> : <Check className="size-3.5" />}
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
            <div className="mx-auto max-w-[720px] px-10 pb-12 pt-9">
                {chat.messages.length === 0 ? (
                    <div className="pt-24 text-center font-newsreader text-[19px] italic" style={{ color: c.mute }}>
                        A new chat in {terminalCwd}. Ask for a change.
                    </div>
                ) : null}
                {chat.messages.map((message, messageIndex) =>
                    message.role === "user" ? (
                        <blockquote key={message.id} className={`ml-6 border-l pl-5 ${messageIndex > 0 ? "mt-10" : ""}`} style={{ borderColor: c.ink }}>
                            <div className="font-newsreader text-[18px] leading-[1.5]" style={{ color: c.ink }}>
                                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} codeClassName="font-plex-mono text-[0.8em]" /> : null))}
                            </div>
                            <footer className="mt-1.5 text-[11px] uppercase tracking-[0.1em]" style={{ color: c.mute }}>
                                You, {message.time}
                            </footer>
                        </blockquote>
                    ) : (
                        <div key={message.id} className="mt-7 space-y-4" style={{ color: c.soft }}>
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                            <div className="text-[11px] uppercase tracking-[0.1em]" style={{ color: c.mute }}>
                                {chat.model}, {message.time}
                                {message.seconds ? `, ${message.seconds}s` : ""}
                            </div>
                        </div>
                    ),
                )}
                {chat.state === "working" ? (
                    <div className="mt-7 flex items-center gap-2.5 font-newsreader text-[15px] italic" style={{ color: c.ochre }}>
                        <span className="ide-pulse size-2 rounded-full" style={{ background: c.ochre }} /> Working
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
    const chip = "flex items-center gap-1.5 rounded-md border px-2.5 py-1 transition-colors hover:bg-black/[0.04]";
    const menuBox = { background: c.sheet, borderColor: "rgba(29,27,23,0.16)", boxShadow: "0 18px 40px -18px rgba(29,27,23,0.35), 0 2px 6px rgba(29,27,23,0.06)" };
    return (
        <div className="shrink-0 px-10 pb-6">
            <div className="mx-auto max-w-[720px] rounded-[14px] border" style={{ borderColor: "rgba(29,27,23,0.18)", background: c.sheet, boxShadow: "0 1px 2px rgba(29,27,23,0.04), 0 14px 32px -22px rgba(29,27,23,0.4)" }}>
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
                    placeholder="Ask for a change. @ adds a file, / runs a skill."
                    className="block w-full resize-none bg-transparent px-5 pt-4 font-newsreader text-[17px] leading-[1.5] outline-none placeholder:italic placeholder:text-[#aea798]"
                    style={{ color: c.ink }}
                />
                <div ref={ref} className="relative flex items-center gap-1.5 px-3.5 pb-3 pt-1.5 text-[12.5px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className={chip} style={{ borderColor: c.line, color: c.ink }} aria-haspopup="listbox" aria-expanded={menu === "model"}>
                        <span className="font-medium">{model.name}</span>
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className={chip} style={{ borderColor: c.line, color: c.soft }} aria-haspopup="listbox" aria-expanded={menu === "effort"}>
                        {effort}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" className="rounded-md p-1.5 transition-colors hover:bg-black/[0.05]" style={{ color: c.mute }} aria-label="Attach a file">
                        <Paperclip className="size-4" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[12px]" style={{ color: c.mute }}>
                        <HostDot host={workspace.host} /> Runs on {host.name}
                    </span>
                    <button type="button" className="ml-1 rounded-md p-1.5 transition-colors hover:bg-black/[0.05]" style={{ color: c.mute }} aria-label="Dictate">
                        <Mic className="size-4" />
                    </button>
                    <button type="button" onClick={send} className="flex size-8 items-center justify-center rounded-full transition-colors" style={{ background: draft.trim() ? c.ink : "rgba(29,27,23,0.22)", color: c.paper }} aria-label="Send">
                        <ArrowUp className="size-4" />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+4px)] left-3.5 z-40 w-[320px] rounded-xl border p-1.5" style={menuBox} role="listbox">
                            {(["Claude Code", "OpenCode"] as const).map((agent, groupIndex) => (
                                <div key={agent} className={groupIndex > 0 ? "mt-1 border-t pt-1" : ""} style={{ borderColor: c.lineSoft }}>
                                    <div className="px-2.5 pb-0.5 pt-2 font-newsreader text-[14px] italic" style={{ color: c.mute }}>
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
                                                className="flex w-full items-center gap-2 rounded-lg px-2.5 py-1.5 text-left transition-colors hover:bg-black/[0.045]"
                                            >
                                                <span className="flex-1">
                                                    <span className="block text-[13px] font-medium" style={{ color: c.ink }}>
                                                        {item.name}
                                                    </span>
                                                    <span className="block text-[11.5px]" style={{ color: c.mute }}>
                                                        {item.note}
                                                    </span>
                                                </span>
                                                {item.id === model.id ? <Check className="size-4" style={{ color: c.vermilion }} /> : null}
                                            </button>
                                        ))}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+4px)] left-[118px] z-40 w-[184px] rounded-xl border p-1.5" style={menuBox} role="listbox">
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
                                    className="flex w-full items-center justify-between rounded-lg px-2.5 py-1.5 text-left text-[13px] transition-colors hover:bg-black/[0.045]"
                                    style={{ color: c.ink, fontWeight: item === effort ? 600 : 400 }}
                                >
                                    {item}
                                    {item === effort ? <Check className="size-4" style={{ color: c.vermilion }} /> : null}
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
            <div className="flex h-10 shrink-0 items-center gap-2 border-b px-5 text-[12.5px]" style={{ borderColor: c.lineSoft, color: c.mute }}>
                <button type="button" disabled={!canGoBack} onClick={goBack} className="-ml-1.5 rounded-md p-1 transition-colors hover:bg-black/[0.05] disabled:opacity-30" aria-label="Go back" title="Go back">
                    <ArrowLeft className="size-4" />
                </button>
                <span className="flex min-w-0 items-center gap-1.5 overflow-hidden whitespace-nowrap">
                    {segments.map((segment, index) => (
                        <span key={index} className="flex items-center gap-1.5">
                            {index > 0 ? <ChevronRight className="size-3" style={{ color: c.faint }} /> : null}
                            <span style={index === segments.length - 1 ? { color: c.ink, fontWeight: 500 } : undefined}>{segment}</span>
                        </span>
                    ))}
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-1.5 pl-4 text-[12px]">
                    <Kbd>{"⌘"}</Kbd> click a name to open its definition
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto" style={{ background: c.sheet }}>
                <CodeView path={activeFile} theme={codeTheme} className="font-plex-mono text-[13px] leading-[22px]" gutterWidth={64} padTop={16} italicComments />
            </div>
            <div className="flex h-8 shrink-0 items-center gap-5 border-t px-5 text-[11.5px]" style={{ borderColor: c.line, color: c.mute }}>
                <span>{languageOf(activeFile)}</span>
                <span>Spaces: 4</span>
                <span>UTF-8</span>
                <span className="ml-auto flex items-center gap-1.5">
                    <HostDot host="home" /> Saved on Home Mac
                </span>
            </div>
        </div>
    );
}

function Center() {
    const { workspace, chats, chat, selectChat, newChat, openFiles, activeFile, openFile, closeFile, center, setCenter } = useIde();
    return (
        <main className="flex min-w-0 flex-1 flex-col" style={{ background: c.paper }}>
            <header className="mx-auto flex w-full max-w-[720px] shrink-0 items-end gap-4 px-10 pb-3 pt-5">
                <div className="min-w-0">
                    <h1 className="truncate font-newsreader text-[27px] font-medium leading-8 tracking-[-0.01em]" style={{ color: c.ink }}>
                        {workspace.title}
                    </h1>
                    <div className="mt-1 flex items-center gap-3 text-[12px]" style={{ color: c.mute }}>
                        <span className="flex items-center gap-1.5 font-plex-mono text-[11.5px]">
                            <GitBranch className="size-3.5" /> {workspace.branch}
                        </span>
                        <span className="flex items-center gap-1.5" style={{ color: c.soft }}>
                            <HostDot host={workspace.host} /> {hosts[workspace.host].name}
                        </span>
                        <Counts added={workspace.added} removed={workspace.removed} />
                    </div>
                </div>
                <button type="button" className="mb-1 ml-auto flex shrink-0 items-center gap-2 rounded-md border px-3 py-1.5 text-[12.5px] font-medium transition-colors hover:bg-black/[0.04]" style={{ borderColor: "rgba(29,27,23,0.28)", color: c.ink }}>
                    <GitPullRequest className="size-3.5" /> {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                </button>
            </header>
            <div className="shrink-0 border-b" style={{ borderColor: c.line }}>
            <div className="mx-auto flex h-10 w-full max-w-[720px] items-stretch gap-6 overflow-hidden px-10">
                {chats.map((item) => {
                    const active = center === "chat" && item.id === chat.id;
                    return (
                        <button key={item.id} type="button" onClick={() => selectChat(item.id)} className="relative flex shrink-0 items-center gap-2 text-[13px] transition-colors hover:text-[#1d1b17]" style={{ color: active ? c.ink : c.mute, fontWeight: active ? 600 : 450 }}>
                            <span className="max-w-[160px] truncate">{item.title}</span>
                            {item.state !== "idle" ? <StateDot state={item.state} size={6} /> : null}
                            {active ? <span className="absolute inset-x-0 -bottom-px h-[2px]" style={{ background: c.ink }} /> : null}
                        </button>
                    );
                })}
                <button type="button" onClick={newChat} className="-ml-2 self-center rounded-md p-1.5 transition-colors hover:bg-black/[0.05]" style={{ color: c.mute }} aria-label="New chat">
                    <Plus className="size-4" />
                </button>
                {openFiles.length ? <span className="my-3 w-px shrink-0" style={{ background: c.line }} /> : null}
                {openFiles.map((path) => {
                    const active = center === "code" && path === activeFile;
                    return (
                        <span key={path} className="group relative flex shrink-0 items-center gap-1.5" style={{ color: active ? c.ink : c.mute }}>
                            <button type="button" onClick={() => (path === activeFile ? setCenter("code") : openFile(path))} className="font-plex-mono text-[12px] transition-colors hover:text-[#1d1b17]" style={{ fontWeight: active ? 500 : 400 }}>
                                {baseName(path)}
                            </button>
                            <button type="button" onClick={() => closeFile(path)} className="rounded p-0.5 opacity-0 transition-opacity hover:bg-black/[0.07] focus-visible:opacity-100 group-hover:opacity-100" aria-label={`Close ${baseName(path)}`}>
                                <X className="size-3" />
                            </button>
                            {active ? <span className="absolute inset-x-0 -bottom-px h-[2px]" style={{ background: c.vermilion }} /> : null}
                        </span>
                    );
                })}
            </div>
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

// Right: files, changes, checks, search, terminal -------------------------------------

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
                            className={`flex h-[26px] w-full items-center gap-1.5 rounded-md pr-2.5 text-left text-[12.5px] transition-colors ${active ? "" : "hover:bg-black/[0.04]"}`}
                            style={{ paddingLeft: 10 + depth * 13, background: active ? "rgba(29,27,23,0.075)" : undefined }}
                        >
                            {node.kind === "dir" ? <ChevronRight className={`size-3 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.faint }} /> : <span className="w-3 shrink-0" />}
                            <span className={`truncate ${node.kind === "file" ? "font-plex-mono text-[12px]" : ""}`} style={{ color: node.kind === "dir" ? c.soft : c.ink, fontWeight: active ? 500 : 400 }}>
                                {node.name}
                            </span>
                            {node.mark ? (
                                <span className="ml-auto font-plex-mono text-[10.5px] font-medium" style={{ color: c.ochre }}>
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
            <div className="shrink-0 px-5 pt-4">
                <div className="flex items-center gap-2.5 border-b pb-2" style={{ borderColor: c.ink }}>
                    <Search className="size-4 shrink-0" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-plex-mono text-[13px] outline-none placeholder:text-[#aea798] selection:bg-[#d43d1a]/20"
                        style={{ color: c.ink }}
                    />
                    <Kbd>{"⌘⇧"}F</Kbd>
                </div>
                <div className="py-2.5 font-newsreader text-[14px] italic tabular-nums" style={{ color: c.mute }}>
                    {resultCount} results in {results.length} files
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-4">
                {results.map((file) => (
                    <div key={file.path} className="mb-3">
                        <div className="flex items-baseline gap-2 px-2 pb-1">
                            <span className="shrink-0 text-[12.5px] font-semibold" style={{ color: c.ink }}>
                                {baseName(file.path)}
                            </span>
                            <span className="truncate text-[11.5px]" style={{ color: c.mute }}>
                                {dirName(file.path)}
                            </span>
                            <span className="ml-auto shrink-0 text-[11px] tabular-nums" style={{ color: c.mute }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-[26px] w-full items-center gap-3 rounded-md px-2 text-left transition-colors hover:bg-black/[0.04]">
                                <span className="w-5 shrink-0 text-right font-plex-mono text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-plex-mono text-[12px]" style={{ color: c.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-[#d43d1a]/15 text-[#a3271f]" />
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
            <div className="shrink-0 px-3 pb-2 pt-2.5">
                {changes.map((item) => {
                    const active = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            className={`flex h-8 w-full items-center gap-2 rounded-md px-2.5 text-left transition-colors ${active ? "" : "hover:bg-black/[0.04]"}`}
                            style={{ background: active ? "rgba(29,27,23,0.075)" : undefined }}
                        >
                            <span className="shrink-0 font-plex-mono text-[12px]" style={{ color: c.ink, fontWeight: active ? 500 : 400 }}>
                                {baseName(item.path)}
                            </span>
                            <span className="truncate text-[11.5px]" style={{ color: c.mute }}>
                                {dirName(item.path)}
                            </span>
                            <span className="ml-auto">
                                <Counts added={item.added} removed={item.removed} />
                            </span>
                        </button>
                    );
                })}
            </div>
            <div className="min-h-0 flex-1 overflow-auto border-t font-plex-mono text-[11.5px] leading-[20px]" style={{ borderColor: c.line, background: c.sheet }}>
                <div className="min-w-max pb-4">
                    {change.diff.map((line, index) =>
                        line.kind === "hunk" ? (
                            <div key={index} className="whitespace-pre px-4 py-1 text-[11px]" style={{ color: c.navy, background: "rgba(31,63,122,0.06)" }}>
                                {line.text}
                            </div>
                        ) : (
                            <button
                                key={index}
                                type="button"
                                onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                title={line.newLine ? `Open at line ${line.newLine}` : undefined}
                                className="flex w-full whitespace-pre text-left hover:brightness-[0.97]"
                                style={{
                                    background: line.kind === "add" ? "rgba(61,122,53,0.11)" : line.kind === "del" ? "rgba(179,38,30,0.09)" : c.sheet,
                                    color: line.kind === "add" ? "#234d1e" : line.kind === "del" ? "#7d1a15" : c.soft,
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
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-5 pt-2">
            {checks.map((check) => (
                <div key={check.name} className="flex h-11 items-center gap-3 border-b text-[13px]" style={{ borderColor: c.lineSoft }}>
                    {check.state === "passed" ? (
                        <Check className="size-4" style={{ color: c.add }} />
                    ) : check.state === "running" ? (
                        <CircleDashed className="ide-pulse size-4" style={{ color: c.ochre }} />
                    ) : check.state === "failed" ? (
                        <X className="size-4" style={{ color: c.del }} />
                    ) : (
                        <Minus className="size-4" style={{ color: c.faint }} />
                    )}
                    <span style={{ color: check.state === "skipped" ? c.mute : c.ink }}>{check.name}</span>
                    <span className="ml-auto font-newsreader text-[14px] italic tabular-nums" style={{ color: check.state === "running" ? c.ochre : c.mute }}>
                        {check.state === "skipped" ? "skipped" : check.state === "running" ? `running, ${check.duration}` : check.duration}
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
        <div className="flex h-[40%] min-h-[250px] shrink-0 flex-col border-t" style={{ borderColor: c.line, background: c.cream }}>
            <div className="flex h-10 shrink-0 items-center gap-1 border-b px-3" style={{ borderColor: c.lineSoft }}>
                {terminals.map((item) => {
                    const active = item.id === terminal.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => setTerminalId(item.id)}
                            className={`flex items-center gap-2 rounded-md px-2.5 py-1 text-[12.5px] transition-colors ${active ? "" : "hover:bg-black/[0.04]"}`}
                            style={{ background: active ? c.sheet : undefined, color: active ? c.ink : c.mute, boxShadow: active ? `inset 0 0 0 1px ${c.line}` : undefined }}
                        >
                            <HostDot host={item.host} />
                            <span className="font-plex-mono text-[12px]">{item.title}</span>
                            <span className="text-[11.5px]" style={{ color: hostInk[item.host] }}>
                                {hosts[item.host].name}
                            </span>
                        </button>
                    );
                })}
                <button type="button" className="rounded-md p-1.5 transition-colors hover:bg-black/[0.05]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-3.5" />
                </button>
                <span className="ml-auto pr-1 font-newsreader text-[14px] italic" style={{ color: c.mute }}>
                    Terminal
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-5 py-3 font-plex-mono text-[11.5px] leading-[19px]">
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className={`whitespace-pre-wrap ${index > 0 ? "mt-2" : ""}`}>
                            <span style={{ color: hostInk[terminal.host], fontWeight: 500 }}>{terminalCwd}</span>
                            <span style={{ color: c.mute }}> {workspace.branch} $ </span>
                            <span style={{ color: c.ink, fontWeight: 500 }}>{line.text}</span>
                        </div>
                    ) : (
                        <div
                            key={index}
                            className="min-h-[19px] whitespace-pre-wrap"
                            style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.mute : line.kind === "head" ? c.ink : c.soft, fontWeight: line.kind === "head" ? 500 : 400 }}
                        >
                            {line.text}
                        </div>
                    ),
                )}
                <div className="mt-2">
                    <span style={{ color: hostInk[terminal.host], fontWeight: 500 }}>{terminalCwd}</span>
                    <span style={{ color: c.mute }}> {workspace.branch} $ </span>
                    <span className="ide-caret inline-block h-[14px] w-[7px] translate-y-[2px]" style={{ background: c.ink }} />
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
        <aside className="flex w-[420px] shrink-0 flex-col border-l" style={{ background: c.paper, borderColor: c.line }}>
            <div className="flex h-12 shrink-0 items-stretch gap-6 border-b px-5" style={{ borderColor: c.line }}>
                {tabs.map((tab) => {
                    const active = sideTab === tab.id;
                    return (
                        <button
                            key={tab.id}
                            type="button"
                            onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))}
                            className="relative flex items-center gap-1.5 font-newsreader text-[16px] transition-colors hover:text-[#1d1b17]"
                            style={{ color: active ? c.ink : c.mute, fontWeight: active ? 500 : 400 }}
                        >
                            {tab.label}
                            {tab.count ? (
                                <span className="font-inter text-[11px] tabular-nums" style={{ color: c.mute }}>
                                    {tab.count}
                                </span>
                            ) : null}
                            {active ? <span className="absolute inset-x-0 -bottom-px h-[2px]" style={{ background: c.ink }} /> : null}
                        </button>
                    );
                })}
            </div>
            <div className="flex min-h-0 flex-1 flex-col">
                {sideTab === "files" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto px-3 py-3">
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

export default function Paper() {
    return (
        <div className="flex h-[100dvh] min-w-[1240px] overflow-hidden font-inter antialiased" style={{ background: c.paper, color: c.ink, ["--sb-thumb" as string]: "rgba(29,27,23,0.18)" }}>
            <Sidebar />
            <Center />
            <RightPanel />
        </div>
    );
}
