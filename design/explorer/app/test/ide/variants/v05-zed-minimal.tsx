"use client";

import { ArrowLeft, ArrowUp, Check, ChevronDown, ChevronRight, Mic, Minus, Paperclip, Plus, X } from "lucide-react";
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
import { useIde, type SideTab } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 5, "Hairline": one near-black surface cut by 1px lines. No filled boxes, no cards.
// Text-only tabs with an underline, a key hint next to every action, color only for states.

const c = {
    bg: "#0a0a0a",
    line: "rgba(255,255,255,0.09)",
    lineStrong: "rgba(255,255,255,0.2)",
    text: "#ededed",
    soft: "#a6a6a6",
    mute: "#757575",
    faint: "#5e5e5e",
    add: "#5fc98a",
    del: "#ef6f63",
    amber: "#e8b04a",
    orange: "#ff8a3d",
    blue: "#5b9dff",
};

const codeTheme: CodeTheme = {
    fg: "#d6d6d6",
    comment: "#5e5e5e",
    keyword: "#c7a17f",
    string: "#9db899",
    number: "#c9b37e",
    type: "#8fb1cb",
    fn: "#f0f0f0",
    prop: "#b4b4b4",
    punct: "#777777",
    gutter: "#3d3d3d",
    gutterActive: "#bdbdbd",
    activeLine: "rgba(255,255,255,0.03)",
    flash: "rgba(232,176,74,0.26)",
    link: "#5b9dff",
    hoverBg: "#0a0a0a",
    hoverBorder: "rgba(255,255,255,0.2)",
    hoverFg: "#ededed",
};

const stateColor: Record<AgentState, string> = {
    working: c.amber,
    "needs-you": c.orange,
    idle: c.faint,
    unread: c.blue,
    error: c.del,
};

function StateDot({ state }: { state: AgentState }) {
    return (
        <span
            className={`inline-block size-[6px] shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`}
            style={state === "idle" ? { boxShadow: `inset 0 0 0 1px ${c.faint}` } : { background: stateColor[state] }}
            title={agentStateLabels[state]}
        />
    );
}

function Key({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="shrink-0 font-geist text-[11px] tracking-[0.04em]" style={{ color: c.mute }}>
            {children}
        </kbd>
    );
}

function Label({ children }: { children: React.ReactNode }) {
    return (
        <span className="text-[10px] font-medium uppercase tracking-[0.12em]" style={{ color: c.mute }}>
            {children}
        </span>
    );
}

/** A text-only tab. The active one gets a 1px underline that sits on the hairline below it. */
function TextTab({ active, onClick, children, color }: { active: boolean; onClick: () => void; children: React.ReactNode; color?: string }) {
    return (
        <button
            type="button"
            onClick={onClick}
            className="relative flex h-full shrink-0 items-center gap-1.5 whitespace-nowrap transition-colors hover:text-[#ededed]"
            style={{ color: active ? c.text : c.mute }}
        >
            {children}
            {active ? <span className="absolute inset-x-0 -bottom-px h-px" style={{ background: color ?? c.text }} /> : null}
        </button>
    );
}

// Top bar ------------------------------------------------------------------------

function TopBar() {
    const { workspace } = useIde();
    const host = hosts[workspace.host];
    return (
        <header className="grid h-10 shrink-0 grid-cols-[1fr_auto_1fr] items-center border-b px-3.5" style={{ borderColor: c.line }}>
            <div className="flex min-w-0 items-center gap-2">
                <span className="size-3 rounded-full bg-[#ff5f57]" />
                <span className="size-3 rounded-full bg-[#febc2e]" />
                <span className="size-3 rounded-full bg-[#28c840]" />
                <span className="ml-4 truncate font-medium" style={{ color: c.text }}>
                    {workspace.title}
                </span>
                <span className="truncate font-geist-mono text-[11.5px]" style={{ color: c.mute }}>
                    {workspace.branch}
                </span>
            </div>
            <button type="button" className="flex h-6 w-[360px] items-center gap-2 border-b text-left transition-colors hover:border-white/40" style={{ borderColor: c.lineStrong }}>
                <span className="flex-1" style={{ color: c.mute }}>
                    Go to anything
                </span>
                <Key>{"⌘"}K</Key>
            </button>
            <div className="flex items-center justify-end gap-4">
                <span className="flex items-center gap-1.5" style={{ color: c.soft }}>
                    <span className="size-[6px] rounded-full" style={{ background: host.color }} />
                    {host.name}
                </span>
                <button type="button" className="flex items-center gap-2 transition-colors hover:text-white" style={{ color: c.text }}>
                    Create PR <Key>{"⌘⇧"}P</Key>
                </button>
            </div>
        </header>
    );
}

// Left: workspaces ---------------------------------------------------------------

function Workspaces() {
    const { workspace, selectWorkspace } = useIde();
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    return (
        <aside className="flex w-[236px] shrink-0 flex-col border-r" style={{ borderColor: c.line }}>
            <div className="flex h-8 shrink-0 items-center justify-between border-b px-3.5" style={{ borderColor: c.line }}>
                <Label>Workspaces</Label>
                <Key>{"⌘"}1</Key>
            </div>
            <button type="button" className="flex h-9 shrink-0 items-center gap-2 border-b px-3.5 text-left" style={{ borderColor: c.line }}>
                <span style={{ color: c.text }}>{org.name}</span>
                <span className="truncate text-[11.5px]" style={{ color: c.mute }}>
                    {org.account}
                </span>
                <span className="ml-auto font-geist-mono text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                    {org.usage}%
                </span>
                <ChevronDown className="size-3" style={{ color: c.faint }} />
            </button>
            <div className="min-h-0 flex-1 overflow-y-auto pb-3">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    return (
                        <section key={group.id}>
                            <div className="flex h-8 items-end justify-between px-3.5 pb-1.5">
                                <Label>{group.label}</Label>
                                <span className="font-geist-mono text-[10.5px] tabular-nums" style={{ color: c.faint }}>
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
                                        className="group relative flex h-7 w-full items-center gap-2 px-3.5 text-left"
                                    >
                                        {selected ? <span className="absolute inset-y-0 left-0 w-px" style={{ background: c.text }} /> : null}
                                        <StateDot state={row.agent} />
                                        <span className="min-w-0 flex-1 truncate transition-colors group-hover:text-[#ededed]" style={{ color: selected || loud ? c.text : c.soft }}>
                                            {row.title}
                                        </span>
                                        {row.host !== "home" ? (
                                            <span className="shrink-0 text-[10.5px]" style={{ color: hosts[row.host].color }} title={hosts[row.host].name}>
                                                {hosts[row.host].short}
                                            </span>
                                        ) : null}
                                        <span className="shrink-0 font-geist-mono text-[10.5px] tabular-nums">
                                            <span style={{ color: c.add }}>+{compact(row.added)}</span> <span style={{ color: c.del }}>-{compact(row.removed)}</span>
                                        </span>
                                    </button>
                                );
                            })}
                        </section>
                    );
                })}
            </div>
            <button type="button" className="flex h-8 shrink-0 items-center gap-2 border-t px-3.5 text-left transition-colors hover:text-[#ededed]" style={{ borderColor: c.line, color: c.soft }}>
                <Plus className="size-3" />
                <span className="flex-1">New workspace</span>
                <Key>{"⌘"}N</Key>
            </button>
        </aside>
    );
}

// Middle: chat -------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "read" : call.kind === "search" ? "grep" : call.kind === "edit" ? "edit" : "run";
    return (
        <div className="flex h-6 items-center gap-3 font-geist-mono text-[11.5px]">
            <span className="w-8 shrink-0" style={{ color: c.faint }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate underline-offset-[3px] hover:underline" style={{ color: c.soft }}>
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
                {call.kind === "edit" ? (
                    <>
                        <span style={{ color: c.add }}>+{call.added}</span> <span style={{ color: c.del }}>-{call.removed}</span>
                    </>
                ) : null}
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
                className="space-y-2 text-[13px] leading-[1.65]"
                codeClassName="font-geist-mono text-[12px] text-[#ededed] border-b border-white/20"
                linkClassName="font-geist-mono text-[12px] text-[#5b9dff] underline decoration-[#5b9dff]/40 underline-offset-[3px] hover:decoration-[#5b9dff] cursor-pointer"
                boldClassName="font-semibold text-white"
                bulletClassName="text-[#4d4d4d]"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-baseline gap-3 text-[12px]" style={{ color: c.mute }}>
                <span className="shrink-0 font-geist-mono text-[11px]" style={{ color: c.faint }}>
                    thought {block.seconds}s
                </span>
                <span className="truncate">{block.text}</span>
            </div>
        );
    }
    if (block.type === "tools") {
        const open = openTools.has(id);
        const single = block.calls.length === 1 ? block.calls[0] : null;
        return (
            <div className="border-y" style={{ borderColor: c.line }}>
                <button type="button" onClick={() => toggleTools(id)} className="group flex h-8 w-full items-center gap-2 text-left text-[12px]" style={{ color: c.soft }}>
                    {open ? <Minus className="size-3" style={{ color: c.mute }} /> : <Plus className="size-3" style={{ color: c.mute }} />}
                    <span className="transition-colors group-hover:text-[#ededed]">{block.summary}</span>
                    {single && single.kind === "bash" ? (
                        <span className="ml-auto font-geist-mono text-[11px]" style={{ color: single.ok ? c.add : c.del }}>
                            {single.result}
                        </span>
                    ) : (
                        <span className="ml-auto font-geist-mono text-[11px] tabular-nums" style={{ color: c.faint }}>
                            {block.calls.filter((call) => call.kind === "edit").length} edits
                        </span>
                    )}
                </button>
                {open ? (
                    <div className="border-t py-1.5 pl-5" style={{ borderColor: c.line }}>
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
        <div className="border" style={{ borderColor: pending ? c.orange : c.line }}>
            <div className="flex h-8 items-center gap-2 border-b px-3" style={{ borderColor: pending ? "rgba(255,138,61,0.35)" : c.line }}>
                <span className="text-[10px] font-medium uppercase tracking-[0.12em]" style={{ color: pending ? c.orange : c.mute }}>
                    {pending ? "Needs you" : "Answered"}
                </span>
                <span style={{ color: c.soft }}>{block.title} on</span>
                <span className="flex items-center gap-1.5" style={{ color: c.text }}>
                    <span className="size-[6px] rounded-full" style={{ background: host.color }} />
                    {host.name}
                </span>
            </div>
            <div className="px-3 py-2.5 font-geist-mono text-[12px]" style={{ color: c.text }}>
                <span style={{ color: c.faint }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="grid grid-cols-3 border-t" style={{ borderColor: "rgba(255,138,61,0.35)" }}>
                    <button type="button" onClick={() => answerApproval("allowed")} className="flex h-8 items-center justify-between px-3 font-medium transition-colors hover:bg-white/[0.04]" style={{ color: c.text }}>
                        Allow <Key>{"↵"}</Key>
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="flex h-8 items-center justify-between border-l px-3 transition-colors hover:bg-white/[0.04]" style={{ color: c.soft, borderColor: "rgba(255,138,61,0.35)" }}>
                        Always allow <Key>{"⇧↵"}</Key>
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="flex h-8 items-center justify-between border-l px-3 transition-colors hover:bg-white/[0.04]" style={{ color: c.soft, borderColor: "rgba(255,138,61,0.35)" }}>
                        Deny <Key>esc</Key>
                    </button>
                </div>
            ) : (
                <div className="flex h-8 items-center gap-2 border-t px-3" style={{ borderColor: c.line, color: approval === "denied" ? c.del : c.add }}>
                    {approval === "denied" ? <X className="size-3" /> : <Check className="size-3" />}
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
        <div className="shrink-0 border-t" style={{ borderColor: c.lineStrong }}>
            <textarea
                value={draft}
                onChange={(event) => setDraft(event.target.value)}
                onKeyDown={(event) => {
                    if (event.key === "Enter" && !event.shiftKey) {
                        event.preventDefault();
                        send();
                    }
                }}
                rows={3}
                placeholder="Ask for a change. @ adds a file, / runs a skill."
                className="block w-full resize-none bg-transparent px-5 pt-3.5 text-[13px] leading-[1.6] outline-none placeholder:text-[#5a5a5a]"
                style={{ color: c.text }}
            />
            <div ref={ref} className="relative flex h-9 items-center gap-4 border-t px-5" style={{ borderColor: c.line }}>
                <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex items-center gap-1.5 transition-colors hover:text-white" style={{ color: c.text }} aria-haspopup="listbox" aria-expanded={menu === "model"}>
                    {model.name}
                    <ChevronDown className="size-3" style={{ color: c.mute }} />
                </button>
                <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex items-center gap-1.5 transition-colors hover:text-white" style={{ color: c.soft }} aria-haspopup="listbox" aria-expanded={menu === "effort"}>
                    {effort}
                    <ChevronDown className="size-3" style={{ color: c.mute }} />
                </button>
                <button type="button" className="transition-colors hover:text-white" style={{ color: c.mute }} aria-label="Attach a file">
                    <Paperclip className="size-3.5" />
                </button>
                <button type="button" className="transition-colors hover:text-white" style={{ color: c.mute }} aria-label="Dictate">
                    <Mic className="size-3.5" />
                </button>
                <span className="ml-auto flex items-center gap-1.5 text-[11.5px]" style={{ color: c.mute }}>
                    <span className="size-[6px] rounded-full" style={{ background: host.color }} />
                    Runs on {host.name}
                </span>
                <button type="button" onClick={send} className="flex items-center gap-2 transition-colors" style={{ color: draft.trim() ? c.text : c.mute }} aria-label="Send">
                    Send <ArrowUp className="size-3.5" /> <Key>{"↵"}</Key>
                </button>
                {menu === "model" ? (
                    <div className="absolute bottom-full left-5 z-40 mb-px w-[400px] border" style={{ background: c.bg, borderColor: c.lineStrong }} role="listbox">
                        {(["Claude Code", "OpenCode"] as const).map((agent, groupIndex) => (
                            <div key={agent} className={groupIndex > 0 ? "border-t" : ""} style={{ borderColor: c.line }}>
                                <div className="flex h-7 items-end px-3 pb-1">
                                    <Label>{agent}</Label>
                                </div>
                                {models
                                    .filter((item) => item.agent === agent)
                                    .map((item) => {
                                        const index = models.indexOf(item) + 1;
                                        return (
                                            <button
                                                key={item.id}
                                                type="button"
                                                role="option"
                                                aria-selected={item.id === model.id}
                                                onClick={() => {
                                                    setModel(item.id);
                                                    setMenu(null);
                                                }}
                                                className="flex h-8 w-full items-center gap-3 px-3 text-left transition-colors hover:bg-white/[0.04]"
                                            >
                                                <span className="w-3 shrink-0">{item.id === model.id ? <Check className="size-3" style={{ color: c.text }} /> : null}</span>
                                                <span className="shrink-0 whitespace-nowrap" style={{ color: item.id === model.id ? c.text : c.soft }}>
                                                    {item.name}
                                                </span>
                                                <span className="truncate text-[11.5px]" style={{ color: c.mute }}>
                                                    {item.note}
                                                </span>
                                                <span className="ml-auto">
                                                    <Key>
                                                        {"⌥"}
                                                        {index}
                                                    </Key>
                                                </span>
                                            </button>
                                        );
                                    })}
                            </div>
                        ))}
                    </div>
                ) : null}
                {menu === "effort" ? (
                    <div className="absolute bottom-full left-[104px] z-40 mb-px w-[180px] border" style={{ background: c.bg, borderColor: c.lineStrong }} role="listbox">
                        <div className="flex h-7 items-end px-3 pb-1">
                            <Label>Effort</Label>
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
                                className="flex h-8 w-full items-center gap-3 px-3 text-left transition-colors hover:bg-white/[0.04]"
                                style={{ color: item === effort ? c.text : c.soft }}
                            >
                                <span className="w-3 shrink-0">{item === effort ? <Check className="size-3" /> : null}</span>
                                {item}
                            </button>
                        ))}
                    </div>
                ) : null}
            </div>
        </div>
    );
}

function Chat() {
    const { chats, chat, selectChat, newChat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <section className="flex min-w-0 flex-1 flex-col border-r" style={{ borderColor: c.line }}>
            <div className="flex h-8 shrink-0 items-center gap-5 border-b px-5" style={{ borderColor: c.line }}>
                {chats.map((item) => (
                    <TextTab key={item.id} active={item.id === chat.id} onClick={() => selectChat(item.id)}>
                        {item.title}
                        {item.state !== "idle" ? <StateDot state={item.state} /> : null}
                    </TextTab>
                ))}
                <button type="button" onClick={newChat} className="ml-auto flex shrink-0 items-center gap-2 transition-colors hover:text-[#ededed]" style={{ color: c.mute }} aria-label="New chat">
                    <Plus className="size-3" />
                    <Key>{"⌘"}T</Key>
                </button>
            </div>
            <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto">
                {chat.messages.length === 0 ? (
                    <div className="px-5 pt-6" style={{ color: c.mute }}>
                        New chat in {terminalCwd}. Ask for a change.
                    </div>
                ) : null}
                {chat.messages.map((message) => (
                    <article key={message.id} className="border-b px-5 pb-5 pt-3.5" style={{ borderColor: c.line }}>
                        <div className="mb-2.5 flex items-center gap-3">
                            <Label>{message.role === "user" ? "You" : chat.model}</Label>
                            <span className="ml-auto font-geist-mono text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                {message.seconds ? `${message.seconds}s · ` : ""}
                                {message.time}
                            </span>
                        </div>
                        <div className="space-y-3" style={{ color: message.role === "user" ? c.text : "#d8d8d8" }}>
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                        </div>
                    </article>
                ))}
                {chat.state === "working" ? (
                    <div className="flex h-10 items-center gap-2 px-5" style={{ color: c.amber }}>
                        <span className="ide-pulse size-[6px] rounded-full" style={{ background: c.amber }} />
                        Working
                        <span className="ml-auto">
                            <Key>esc to stop</Key>
                        </span>
                    </div>
                ) : null}
            </div>
            <Composer />
        </section>
    );
}

// Right half: switcher, rail, editor, terminal --------------------------------------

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
                            className="group relative flex h-6 w-full items-center gap-1 pr-3 text-left"
                            style={{ paddingLeft: 12 + depth * 10 }}
                        >
                            {active ? <span className="absolute inset-y-0 left-0 w-px" style={{ background: c.text }} /> : null}
                            {node.kind === "dir" ? <ChevronRight className={`size-3 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.faint }} /> : <span className="w-3 shrink-0" />}
                            <span className="truncate transition-colors group-hover:text-[#ededed]" style={{ color: active ? c.text : node.mark ? c.amber : node.kind === "dir" ? c.soft : c.mute }}>
                                {node.name}
                            </span>
                            {node.mark ? (
                                <span className="ml-auto font-geist-mono text-[10px]" style={{ color: c.amber }}>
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

function SearchRail() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex h-9 shrink-0 items-center gap-2 border-b px-3" style={{ borderColor: c.lineStrong }}>
                <input
                    ref={inputRef}
                    value={query}
                    onChange={(event) => setQuery(event.target.value)}
                    placeholder="Search all files"
                    aria-label="Search all files"
                    className="min-w-0 flex-1 bg-transparent font-geist-mono text-[12px] outline-none placeholder:text-[#5a5a5a]"
                    style={{ color: c.text }}
                />
                <Key>Aa</Key>
                <Key>.*</Key>
            </div>
            <div className="flex h-7 shrink-0 items-center px-3 text-[11.5px] tabular-nums" style={{ color: c.mute }}>
                {resultCount} results in {results.length} files
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto pb-3">
                {results.map((file) => (
                    <div key={file.path} className="border-t pb-1" style={{ borderColor: c.line }}>
                        <div className="flex h-7 items-center gap-2 px-3">
                            <span className="truncate" style={{ color: c.text }}>
                                {baseName(file.path)}
                            </span>
                            <span className="ml-auto font-geist-mono text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-[22px] w-full items-center gap-2 px-3 text-left transition-colors hover:bg-white/[0.04]">
                                <span className="w-5 shrink-0 text-right font-geist-mono text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-geist-mono text-[11.5px]" style={{ color: c.mute }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="bg-transparent text-[#e8b04a] underline decoration-[#e8b04a]/50 underline-offset-[3px]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

function ChangesRail({ onPick }: { onPick: () => void }) {
    const { selectedChange, setSelectedChange } = useIde();
    const added = changes.reduce((sum, item) => sum + item.added, 0);
    const removed = changes.reduce((sum, item) => sum + item.removed, 0);
    return (
        <div className="min-h-0 flex-1 overflow-y-auto">
            <div className="flex h-7 items-center px-3 text-[11.5px] tabular-nums" style={{ color: c.mute }}>
                {changes.length} files
                <span className="ml-auto font-geist-mono text-[10.5px]">
                    <span style={{ color: c.add }}>+{added}</span> <span style={{ color: c.del }}>-{removed}</span>
                </span>
            </div>
            {changes.map((item) => {
                const active = item.path === selectedChange;
                return (
                    <button
                        key={item.path}
                        type="button"
                        onClick={() => {
                            setSelectedChange(item.path);
                            onPick();
                        }}
                        className="group relative flex w-full flex-col justify-center border-t px-3 py-1.5 text-left"
                        style={{ borderColor: c.line }}
                    >
                        {active ? <span className="absolute inset-y-0 left-0 w-px" style={{ background: c.text }} /> : null}
                        <span className="flex w-full items-center gap-2">
                            <span className="truncate transition-colors group-hover:text-[#ededed]" style={{ color: active ? c.text : c.soft }}>
                                {baseName(item.path)}
                            </span>
                            <span className="ml-auto shrink-0 font-geist-mono text-[10.5px] tabular-nums">
                                <span style={{ color: c.add }}>+{item.added}</span> <span style={{ color: c.del }}>-{item.removed}</span>
                            </span>
                        </span>
                        <span className="w-full truncate text-[11px]" style={{ color: c.faint }}>
                            {dirName(item.path)}
                        </span>
                    </button>
                );
            })}
        </div>
    );
}

function ChecksRail() {
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <div className="min-h-0 flex-1 overflow-y-auto">
            <div className="flex h-7 items-center px-3 text-[11.5px] tabular-nums" style={{ color: c.mute }}>
                {passed} of {checks.length} passed
            </div>
            {checks.map((check) => {
                const color = check.state === "passed" ? c.add : check.state === "running" ? c.amber : check.state === "failed" ? c.del : c.faint;
                return (
                    <div key={check.name} className="flex h-8 items-center gap-2 border-t px-3" style={{ borderColor: c.line }}>
                        <span
                            className={`size-[6px] shrink-0 rounded-full ${check.state === "running" ? "ide-pulse" : ""}`}
                            style={check.state === "skipped" ? { boxShadow: `inset 0 0 0 1px ${c.faint}` } : { background: color }}
                        />
                        <span className="truncate" style={{ color: check.state === "skipped" ? c.mute : c.text }}>
                            {check.name}
                        </span>
                        <span className="ml-auto shrink-0 font-geist-mono text-[10.5px] tabular-nums" style={{ color: check.state === "running" ? c.amber : c.faint }}>
                            {check.state === "skipped" ? "skipped" : check.state === "running" ? `running ${check.duration}` : check.duration}
                        </span>
                    </div>
                );
            })}
        </div>
    );
}

function DiffView() {
    const { selectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="min-h-0 flex-1 overflow-auto pb-10 pt-2 font-geist-mono text-[12px] leading-[20px]">
            <div className="min-w-max">
                {change.diff.map((line, index) =>
                    line.kind === "hunk" ? (
                        <div key={index} className="mb-1 mt-2 whitespace-pre border-y px-4 py-0.5 text-[11px]" style={{ color: c.mute, borderColor: c.line }}>
                            {line.text}
                        </div>
                    ) : (
                        <button
                            key={index}
                            type="button"
                            onClick={() => line.newLine && openFile(change.path, line.newLine)}
                            title={line.newLine ? `Open at line ${line.newLine}` : undefined}
                            className="flex w-full whitespace-pre text-left transition-colors hover:bg-white/[0.04]"
                            style={{ color: line.kind === "add" ? c.add : line.kind === "del" ? c.del : c.mute }}
                        >
                            <span className="w-10 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                {line.oldLine ?? ""}
                            </span>
                            <span className="w-10 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                {line.newLine ?? ""}
                            </span>
                            <span className="w-5 shrink-0 select-none text-center">{line.kind === "add" ? "+" : line.kind === "del" ? "-" : " "}</span>
                            <span className="pr-8">{line.text}</span>
                        </button>
                    ),
                )}
            </div>
        </div>
    );
}

function Terminal() {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const host = hosts[terminal.host];
    return (
        <div className="flex h-[34%] min-h-[220px] shrink-0 flex-col border-t" style={{ borderColor: c.lineStrong }}>
            <div className="flex h-8 shrink-0 items-center gap-5 border-b px-4" style={{ borderColor: c.line }}>
                <Label>Terminal</Label>
                {terminals.map((item) => (
                    <TextTab key={item.id} active={item.id === terminal.id} onClick={() => setTerminalId(item.id)}>
                        <span className="size-[6px] rounded-full" style={{ background: hosts[item.host].color }} />
                        {item.title}
                        <span className="text-[11.5px]" style={{ color: c.mute }}>
                            {hosts[item.host].name}
                        </span>
                    </TextTab>
                ))}
                <button type="button" className="transition-colors hover:text-[#ededed]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-3" />
                </button>
                <span className="ml-auto">
                    <Key>{"⌘"}J</Key>
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-4 py-2 font-geist-mono text-[11.5px] leading-[18px]">
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className={`whitespace-pre-wrap ${index > 0 ? "mt-2" : ""}`}>
                            <span style={{ color: host.color }}>{terminalCwd}</span>
                            <span style={{ color: c.faint }}> {workspace.branch} </span>
                            <span style={{ color: c.mute }}>$ </span>
                            <span style={{ color: c.text }}>{line.text}</span>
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
                <div className="mt-2">
                    <span style={{ color: host.color }}>{terminalCwd}</span>
                    <span style={{ color: c.faint }}> {workspace.branch} </span>
                    <span style={{ color: c.mute }}>$ </span>
                    <span className="ide-caret inline-block h-[13px] w-[7px] translate-y-[2px]" style={{ background: c.text }} />
                </div>
            </div>
        </div>
    );
}

const railTabs: { id: SideTab; label: string; hint: string }[] = [
    { id: "files", label: "Files", hint: "⌘⇧E" },
    { id: "changes", label: "Changes", hint: "⌘⇧G" },
    { id: "checks", label: "Checks", hint: "⌘⇧C" },
    { id: "search", label: "Search", hint: "⌘⇧F" },
];

function RightHalf() {
    const { sideTab, setSideTab, openSearch, searchFocusKey, openFiles, activeFile, openFile, closeFile, canGoBack, goBack, flash, selectedChange } = useIde();
    const [railOpen, setRailOpen] = useState(true);
    const [diffOpen, setDiffOpen] = useState(false);

    // Opening a file from anywhere (chat link, tree, search, diff line) brings the editor back.
    useEffect(() => setDiffOpen(false), [activeFile, flash]);
    useEffect(() => {
        if (searchFocusKey > 0) setRailOpen(true);
    }, [searchFocusKey]);

    const pick = (tab: SideTab) => {
        if (tab === sideTab && railOpen && tab !== "search") {
            setRailOpen(false);
            return;
        }
        setRailOpen(true);
        if (tab === "search") openSearch();
        else setSideTab(tab);
        if (tab === "changes") setDiffOpen(true);
    };

    const showDiff = diffOpen || !activeFile;
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    const segments = (showDiff ? change.path : (activeFile ?? "")).split("/");

    return (
        <section className="flex w-1/2 min-w-0 shrink-0 flex-col">
            <div className="flex h-8 shrink-0 items-center gap-5 border-b px-4" style={{ borderColor: c.line }}>
                {railTabs.map((tab) => (
                    <TextTab key={tab.id} active={railOpen && sideTab === tab.id} onClick={() => pick(tab.id)}>
                        {tab.label}
                        {tab.id === "changes" ? (
                            <span className="font-geist-mono text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                                {changes.length}
                            </span>
                        ) : null}
                        <Key>{tab.hint}</Key>
                    </TextTab>
                ))}
            </div>
            <div className="flex min-h-0 flex-1">
                {railOpen ? (
                    <div className="flex w-[232px] shrink-0 flex-col border-r" style={{ borderColor: c.line }}>
                        {sideTab === "files" ? (
                            <div className="min-h-0 flex-1 overflow-y-auto py-1.5">
                                <Tree nodes={fileTree} depth={0} />
                            </div>
                        ) : null}
                        {sideTab === "changes" ? <ChangesRail onPick={() => setDiffOpen(true)} /> : null}
                        {sideTab === "checks" ? <ChecksRail /> : null}
                        {sideTab === "search" ? <SearchRail /> : null}
                    </div>
                ) : null}
                <div className="flex min-w-0 flex-1 flex-col">
                    <div className="flex h-8 shrink-0 items-center gap-5 overflow-hidden border-b px-4" style={{ borderColor: c.line }}>
                        {openFiles.map((path) => {
                            const active = !showDiff && path === activeFile;
                            return (
                                <span key={path} className="group relative flex h-full shrink-0 items-center gap-1.5">
                                    <button
                                        type="button"
                                        onClick={() => {
                                            if (path !== activeFile) openFile(path);
                                            setDiffOpen(false);
                                        }}
                                        className="font-geist-mono text-[11.5px] transition-colors hover:text-[#ededed]"
                                        style={{ color: active ? c.text : c.mute }}
                                    >
                                        {baseName(path)}
                                    </button>
                                    <button type="button" onClick={() => closeFile(path)} className="opacity-0 transition-opacity hover:text-white focus-visible:opacity-100 group-hover:opacity-100" style={{ color: c.mute }} aria-label={`Close ${baseName(path)}`}>
                                        <X className="size-3" />
                                    </button>
                                    {active ? <span className="absolute inset-x-0 -bottom-px h-px" style={{ background: c.text }} /> : null}
                                </span>
                            );
                        })}
                        {showDiff ? (
                            <span className="relative flex h-full shrink-0 items-center gap-2 font-geist-mono text-[11.5px]" style={{ color: c.text }}>
                                <span style={{ color: c.amber }}>diff</span>
                                {baseName(change.path)}
                                <span className="absolute inset-x-0 -bottom-px h-px" style={{ background: c.amber }} />
                            </span>
                        ) : null}
                    </div>
                    <div className="flex h-7 shrink-0 items-center gap-1.5 border-b px-4 text-[11.5px]" style={{ borderColor: c.line, color: c.mute }}>
                        <button type="button" disabled={!canGoBack} onClick={goBack} className="mr-1 flex items-center gap-1.5 transition-colors hover:text-white disabled:opacity-30 disabled:hover:text-inherit" aria-label="Go back" title="Go back">
                            <ArrowLeft className="size-3" />
                            <Key>{"⌃"}-</Key>
                        </button>
                        <span className="flex min-w-0 items-center gap-1.5 overflow-hidden whitespace-nowrap">
                            {segments.map((segment, index) => (
                                <span key={index} className="flex items-center gap-1.5">
                                    {index > 0 ? <span style={{ color: c.faint }}>/</span> : null}
                                    <span style={{ color: index === segments.length - 1 ? c.text : c.mute }}>{segment}</span>
                                </span>
                            ))}
                        </span>
                        <span className="ml-auto flex shrink-0 items-center gap-2 pl-3">
                            {showDiff ? (
                                <span>
                                    <span className="font-geist-mono text-[10.5px] tabular-nums" style={{ color: c.add }}>
                                        +{change.added}
                                    </span>{" "}
                                    <span className="font-geist-mono text-[10.5px] tabular-nums" style={{ color: c.del }}>
                                        -{change.removed}
                                    </span>
                                    <span className="ml-2">Click a line to open it</span>
                                </span>
                            ) : (
                                <>
                                    <Key>{"⌘"}-click</Key> opens the definition
                                </>
                            )}
                        </span>
                    </div>
                    {showDiff ? (
                        <DiffView />
                    ) : activeFile ? (
                        <div className="min-h-0 flex-1 overflow-auto">
                            <CodeView path={activeFile} theme={codeTheme} className="font-geist-mono text-[12.5px] leading-[20px]" gutterWidth={52} padTop={10} />
                        </div>
                    ) : null}
                </div>
            </div>
            <Terminal />
        </section>
    );
}

function StatusBar() {
    const { workspace, activeFile, model, effort } = useIde();
    const hints: [string, string][] = [
        ["⌘K", "Go to anything"],
        ["⌘1", "Workspaces"],
        ["⌘⇧F", "Search"],
        ["⌘J", "Terminal"],
    ];
    return (
        <footer className="flex h-7 shrink-0 items-center gap-5 border-t px-3.5 text-[11.5px]" style={{ borderColor: c.line, color: c.mute }}>
            <span className="flex items-center gap-1.5">
                <span className="size-[6px] rounded-full" style={{ background: hosts.home.color }} />
                Home Mac online
            </span>
            <span className="font-geist-mono text-[11px]">{workspace.repo}</span>
            <span>
                {model.name}, {effort}
            </span>
            <span className="ml-auto flex items-center gap-5">
                {hints.map(([key, label]) => (
                    <span key={key} className="flex items-center gap-1.5">
                        <Key>{key}</Key>
                        {label}
                    </span>
                ))}
                {activeFile ? <span>{languageOf(activeFile)}</span> : null}
            </span>
        </footer>
    );
}

export default function ZedMinimal() {
    return (
        <div className="flex h-[100dvh] min-w-[1240px] flex-col overflow-hidden font-geist text-[12.5px] antialiased" style={{ background: c.bg, color: c.text, ["--sb-thumb" as string]: "rgba(255,255,255,0.14)" }}>
            <TopBar />
            <div className="flex min-h-0 flex-1">
                <Workspaces />
                <Chat />
                <RightHalf />
            </div>
            <StatusBar />
        </div>
    );
}
