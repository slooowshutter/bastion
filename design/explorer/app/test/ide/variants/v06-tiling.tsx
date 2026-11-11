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
    LayoutPanelLeft,
    Maximize2,
    MessageSquare,
    Mic,
    Minimize2,
    PanelRight,
    Paperclip,
    Plus,
    Search,
    SquareTerminal,
    X,
    XCircle,
    type LucideIcon,
} from "lucide-react";
import { createContext, useContext, useEffect, useRef, useState } from "react";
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
import { CodeView, MatchText, RichText, baseName, compact, dirName, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 6, "Tiling": a tiling window manager. Six tiles with 6px gaps, two chats side by side,
// one accent border on the tile that has the keyboard. opt-1 to opt-6 moves between tiles.

const c = {
    bg: "#060607",
    tile: "#0d0e10",
    bar: "#111215",
    raised: "#17181c",
    hover: "#1b1c21",
    well: "#090a0b",
    line: "rgba(255,255,255,0.075)",
    lineStrong: "rgba(255,255,255,0.14)",
    text: "#e8e9ec",
    soft: "#aeb0b8",
    mute: "#73757f",
    faint: "#484a53",
    accent: "#b6f15a",
    accentSoft: "rgba(182,241,90,0.12)",
    accentLine: "rgba(182,241,90,0.35)",
    add: "#7bdc8d",
    del: "#ff7d73",
    amber: "#f4c152",
    orange: "#ff9b55",
    blue: "#7ab5ff",
};

const codeTheme: CodeTheme = {
    fg: "#d5d7dc",
    comment: "#5c5f69",
    keyword: "#b6f15a",
    string: "#f4c152",
    number: "#ff9b55",
    type: "#7ab5ff",
    fn: "#e8e9ec",
    prop: "#c2a8f5",
    punct: "#7d808a",
    gutter: "#3d3f47",
    gutterActive: "#b6f15a",
    activeLine: "rgba(182,241,90,0.05)",
    flash: "rgba(182,241,90,0.24)",
    link: "#b6f15a",
    hoverBg: "#17181c",
    hoverBorder: "rgba(182,241,90,0.35)",
    hoverFg: "#e8e9ec",
};

const stateColor: Record<AgentState, string> = {
    working: c.amber,
    "needs-you": c.orange,
    idle: c.faint,
    unread: c.blue,
    error: c.del,
};

type TileId = "ws" | "chat-a" | "chat-b" | "editor" | "side" | "term";
const tileOrder: TileId[] = ["ws", "chat-a", "chat-b", "editor", "side", "term"];

type Wm = {
    focus: TileId;
    setFocus: (id: TileId) => void;
    max: TileId | null;
    toggleMax: (id: TileId) => void;
    closed: Set<TileId>;
    close: (id: TileId) => void;
};

const WmContext = createContext<Wm | null>(null);

function useWm(): Wm {
    const wm = useContext(WmContext);
    if (!wm) throw new Error("Tile used outside the window manager");
    return wm;
}

function StateDot({ state, size = 7 }: { state: AgentState; size?: number }) {
    return (
        <span
            className={`inline-block shrink-0 rounded-[2px] ${state === "working" ? "ide-pulse" : ""}`}
            style={{ width: size, height: size, background: stateColor[state] }}
            title={agentStateLabels[state]}
        />
    );
}

function FileIcon({ path, className = "size-3.5" }: { path: string; className?: string }) {
    if (path.endsWith(".json")) return <FileJson className={`shrink-0 ${className}`} style={{ color: c.amber }} />;
    if (path.endsWith(".md")) return <FileText className={`shrink-0 ${className}`} style={{ color: c.soft }} />;
    return <FileCode2 className={`shrink-0 ${className}`} style={{ color: c.blue }} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="rounded-[3px] border px-1 py-px font-jetbrains text-[10px] leading-[13px]" style={{ borderColor: c.line, color: c.soft, background: "rgba(255,255,255,0.03)" }}>
            {children}
        </kbd>
    );
}

function HostChip({ host }: { host: HostId }) {
    return (
        <span className="flex shrink-0 items-center gap-1.5 rounded-[3px] border px-1.5 font-jetbrains text-[10px] leading-[15px]" style={{ borderColor: c.line, color: c.soft }}>
            <span className="size-1.5 rounded-full" style={{ background: hosts[host].color }} />
            {hosts[host].name}
        </span>
    );
}

function Diff({ added, removed }: { added: number | string; removed: number | string }) {
    return (
        <span className="shrink-0 font-jetbrains text-[10.5px] tabular-nums">
            <span style={{ color: c.add }}>+{added}</span> <span style={{ color: c.del }}>-{removed}</span>
        </span>
    );
}

// Tile frame --------------------------------------------------------------------

function Tile({
    id,
    icon: Icon,
    title,
    host,
    meta,
    className,
    onFocus,
    children,
}: {
    id: TileId;
    icon: LucideIcon;
    title: string;
    host?: HostId;
    meta?: React.ReactNode;
    className: string;
    onFocus?: () => void;
    children: React.ReactNode;
}) {
    const wm = useWm();
    if (wm.closed.has(id) || (wm.max !== null && wm.max !== id)) return null;
    const focused = wm.focus === id;
    const maximized = wm.max === id;
    return (
        <section
            onPointerDownCapture={() => {
                if (!focused) wm.setFocus(id);
                onFocus?.();
            }}
            className={`relative flex min-h-0 min-w-0 flex-col overflow-hidden rounded-md border ${maximized ? "flex-1" : className}`}
            style={{ borderColor: focused ? c.accent : c.line, background: c.tile, boxShadow: focused ? `0 0 0 1px ${c.accentSoft}` : undefined }}
        >
            <header className="flex h-7 shrink-0 items-center gap-2 border-b pl-2.5 pr-1" style={{ borderColor: c.line, background: c.bar }}>
                <Icon className="size-3.5 shrink-0" style={{ color: focused ? c.accent : c.mute }} />
                <span className="truncate text-[12px] font-medium tracking-[-0.005em]" style={{ color: focused ? c.text : c.soft }}>
                    {title}
                </span>
                {host ? <HostChip host={host} /> : null}
                {meta}
                <span className="ml-auto flex shrink-0 items-center gap-0.5">
                    <span className="mr-1 font-jetbrains text-[10px] tabular-nums" style={{ color: focused ? c.accent : c.faint }}>
                        {"⌥"}
                        {tileOrder.indexOf(id) + 1}
                    </span>
                    <button
                        type="button"
                        onClick={() => wm.toggleMax(id)}
                        className="rounded p-1 hover:bg-white/[0.08]"
                        style={{ color: c.mute }}
                        aria-label={maximized ? `Restore ${title}` : `Maximize ${title}`}
                        title={maximized ? "Restore (opt-F)" : "Maximize (opt-F)"}
                    >
                        {maximized ? <Minimize2 className="size-3" /> : <Maximize2 className="size-3" />}
                    </button>
                    <button type="button" onClick={() => wm.close(id)} className="rounded p-1 hover:bg-white/[0.08]" style={{ color: c.mute }} aria-label={`Close ${title}`} title="Close tile (opt-W)">
                        <X className="size-3" />
                    </button>
                </span>
            </header>
            {children}
        </section>
    );
}

// Tile 1: workspaces --------------------------------------------------------------

function WorkspacesTile() {
    const { workspace, selectWorkspace } = useIde();
    return (
        <Tile id="ws" icon={LayoutPanelLeft} title="workspaces" className="w-[232px] shrink-0">
            <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-2">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    return (
                        <section key={group.id}>
                            <div className="flex items-center gap-2 px-1.5 pb-1 pt-3 font-jetbrains text-[10px] uppercase tracking-[0.08em]" style={{ color: c.mute }}>
                                <span>{group.label}</span>
                                <span className="h-px flex-1" style={{ background: c.line }} />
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
                                        className="relative block w-full rounded px-2 py-[5px] text-left transition-colors hover:bg-white/[0.04]"
                                        style={{ background: selected ? c.hover : undefined }}
                                    >
                                        {selected ? <span className="absolute inset-y-1.5 left-0 w-[2px] rounded-full" style={{ background: c.accent }} /> : null}
                                        <span className="flex items-center gap-2">
                                            <StateDot state={row.agent} />
                                            <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: selected || loud ? c.text : c.soft, fontWeight: loud ? 600 : 400 }}>
                                                {row.title}
                                            </span>
                                        </span>
                                        <span className="mt-0.5 flex items-center gap-1.5 pl-[15px] font-jetbrains text-[10px]" style={{ color: c.faint }}>
                                            <span className="truncate">{row.agent === "idle" ? row.repo : agentStateLabels[row.agent].toLowerCase()}</span>
                                            {row.host !== "home" ? (
                                                <span className="flex shrink-0 items-center gap-1" style={{ color: hosts[row.host].color }}>
                                                    <span className="size-1 rounded-full" style={{ background: hosts[row.host].color }} />
                                                    {hosts[row.host].short}
                                                </span>
                                            ) : null}
                                            <span className="ml-auto">
                                                <Diff added={compact(row.added)} removed={compact(row.removed)} />
                                            </span>
                                        </span>
                                    </button>
                                );
                            })}
                        </section>
                    );
                })}
            </div>
            <div className="shrink-0 space-y-1.5 border-t px-3 py-2.5" style={{ borderColor: c.line }}>
                {organizations.map((org) => (
                    <div key={org.id} className="flex items-center gap-2 text-[11px]" style={{ color: org.id === workspace.org ? c.text : c.mute }}>
                        <span
                            className="flex size-4 items-center justify-center rounded-[3px] font-jetbrains text-[9.5px] font-semibold"
                            style={{ background: org.id === workspace.org ? c.accent : c.raised, color: org.id === workspace.org ? "#0a0b0c" : c.soft }}
                        >
                            {org.initial}
                        </span>
                        <span className="w-[54px]">{org.name}</span>
                        <span className="h-[3px] flex-1 overflow-hidden rounded-full" style={{ background: c.raised }}>
                            <span className="block h-full rounded-full" style={{ width: `${org.usage}%`, background: org.id === workspace.org ? c.accent : c.mute }} />
                        </span>
                        <span className="w-7 text-right font-jetbrains text-[10px] tabular-nums" title={org.account}>
                            {org.usage}%
                        </span>
                    </div>
                ))}
            </div>
        </Tile>
    );
}

// Tiles 2 and 3: chats ------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "read" : call.kind === "search" ? "grep" : call.kind === "edit" ? "edit" : "$";
    return (
        <div className="flex items-center gap-2 font-jetbrains text-[11px] leading-[18px]">
            <span className="w-7 shrink-0" style={{ color: call.kind === "bash" ? c.accent : c.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate hover:underline" style={{ color: c.soft }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="truncate" style={{ color: c.soft }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0" style={{ color: c.faint }}>
                {call.kind === "read" ? call.lines : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Diff added={call.added} removed={call.removed} /> : null}
                {call.kind === "bash" ? (
                    <span style={{ color: call.ok ? c.add : c.del }}>
                        {call.result} <span style={{ color: c.faint }}>{call.seconds}s</span>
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
                className="space-y-2 text-[13px] leading-[1.6]"
                codeClassName="rounded-[3px] bg-white/[0.07] px-1 py-px font-jetbrains text-[11.5px] text-[#e8e9ec]"
                linkClassName="rounded-[3px] bg-[#b6f15a]/[0.12] px-1 py-px font-jetbrains text-[11.5px] text-[#c9f585] hover:bg-[#b6f15a]/25"
                bulletClassName="text-[#484a53]"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-2 font-jetbrains text-[11px]" style={{ color: c.mute }}>
                <CircleDashed className="size-3 shrink-0" />
                <span className="shrink-0">thought {block.seconds}s</span>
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
            <div className="rounded border" style={{ borderColor: c.line, background: c.well }}>
                <button type="button" onClick={() => toggleTools(id)} className="flex w-full items-center gap-2 px-2.5 py-1.5 text-left text-[12px] hover:bg-white/[0.03]" style={{ color: c.soft }}>
                    <ChevronRight className={`size-3 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} />
                    <span className="shrink-0">{block.summary}</span>
                    {!open && !only ? (
                        <span className="truncate font-jetbrains text-[10.5px]" style={{ color: c.faint }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join("  ")}
                        </span>
                    ) : null}
                    {only && only.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1 font-jetbrains text-[11px]" style={{ color: only.ok ? c.add : c.del }}>
                            <Check className="size-3" /> {only.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="space-y-0.5 border-t px-2.5 py-2" style={{ borderColor: c.line }}>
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
        <div className="rounded border" style={{ borderColor: pending ? "rgba(255,155,85,0.45)" : c.line, background: pending ? "rgba(255,155,85,0.05)" : c.well }}>
            <div className="flex items-center gap-2 px-3 pt-2.5 text-[12px]" style={{ color: c.soft }}>
                <SquareTerminal className="size-3.5" style={{ color: c.orange }} />
                {block.title} on
                <span className="flex items-center gap-1.5 font-medium" style={{ color: c.text }}>
                    <span className="size-1.5 rounded-full" style={{ background: hosts[block.host].color }} />
                    {hosts[block.host].name}
                </span>
            </div>
            <div className="mx-3 mt-2 rounded-[3px] border px-2.5 py-1.5 font-jetbrains text-[11.5px]" style={{ borderColor: c.line, background: c.bg, color: c.text }}>
                <span style={{ color: c.accent }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="flex items-center gap-1.5 px-3 py-2.5">
                    <button type="button" onClick={() => answerApproval("allowed")} className="rounded-[4px] px-2.5 py-1 text-[12px] font-semibold text-[#0a0b0c] hover:brightness-110" style={{ background: c.accent }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="rounded-[4px] border px-2.5 py-1 text-[12px] font-medium hover:bg-white/[0.06]" style={{ borderColor: c.lineStrong, color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="rounded-[4px] px-2.5 py-1 text-[12px] font-medium hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        Deny
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[10.5px]" style={{ color: c.mute }}>
                        <Kbd>{"↵"}</Kbd> allow <Kbd>esc</Kbd> deny
                    </span>
                </div>
            ) : (
                <div className="flex items-center gap-2 px-3 py-2.5 text-[12px]" style={{ color: approval === "denied" ? c.del : c.add }}>
                    {approval === "denied" ? <XCircle className="size-3.5" /> : <Check className="size-3.5" />}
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
        <div className="shrink-0 border-t" style={{ borderColor: c.accentLine, background: c.bar }}>
            <div className="flex gap-2 px-3 pt-2.5">
                <span className="select-none font-jetbrains text-[13px] leading-[20px]" style={{ color: c.accent }}>
                    {">"}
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
                    placeholder="Ask for a change, @ for files, / for skills"
                    className="block min-w-0 flex-1 resize-none bg-transparent text-[13px] leading-[20px] outline-none placeholder:text-[#585a63]"
                    style={{ color: c.text }}
                />
            </div>
            <div ref={ref} className="relative flex items-center gap-0.5 px-2 pb-2 pt-1 text-[11.5px]">
                <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex items-center gap-1 rounded px-1.5 py-1 font-medium hover:bg-white/[0.06]" style={{ color: c.text }}>
                    {model.name}
                    <ChevronDown className="size-3" style={{ color: c.mute }} />
                </button>
                <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex items-center gap-1 rounded px-1.5 py-1 hover:bg-white/[0.06]" style={{ color: c.soft }}>
                    {effort}
                    <ChevronDown className="size-3" style={{ color: c.mute }} />
                </button>
                <button type="button" className="rounded p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Attach a file">
                    <Paperclip className="size-3.5" />
                </button>
                <span className="ml-auto flex items-center gap-1.5 whitespace-nowrap text-[10.5px]" style={{ color: c.mute }}>
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} />
                    Runs on {host.name}
                </span>
                <button type="button" className="ml-1 rounded p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Dictate">
                    <Mic className="size-3.5" />
                </button>
                <button
                    type="button"
                    onClick={send}
                    className="flex size-6 items-center justify-center rounded-[4px] text-[#0a0b0c]"
                    style={{ background: draft.trim() ? c.accent : c.faint }}
                    aria-label="Send"
                >
                    <ArrowUp className="size-3.5" />
                </button>
                {menu === "model" ? (
                    <div className="absolute bottom-[calc(100%+4px)] left-2 z-20 w-[272px] rounded-md border p-1 shadow-[0_16px_40px_rgba(0,0,0,0.7)]" style={{ background: c.raised, borderColor: c.lineStrong }}>
                        {(["Claude Code", "OpenCode"] as const).map((agent) => (
                            <div key={agent}>
                                <div className="px-2 pb-1 pt-2 font-jetbrains text-[9.5px] uppercase tracking-[0.08em]" style={{ color: c.mute }}>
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
                                            className="flex w-full items-center gap-2 rounded px-2 py-1.5 text-left hover:bg-white/[0.06]"
                                            style={{ background: item.id === model.id ? c.accentSoft : undefined }}
                                        >
                                            <span className="min-w-0 flex-1">
                                                <span className="block text-[12.5px]" style={{ color: c.text }}>
                                                    {item.name}
                                                </span>
                                                <span className="block text-[10.5px]" style={{ color: c.mute }}>
                                                    {item.note}
                                                </span>
                                            </span>
                                            {item.id === model.id ? <Check className="size-3.5" style={{ color: c.accent }} /> : null}
                                        </button>
                                    ))}
                            </div>
                        ))}
                    </div>
                ) : null}
                {menu === "effort" ? (
                    <div className="absolute bottom-[calc(100%+4px)] left-[76px] z-20 w-[168px] rounded-md border p-1 shadow-[0_16px_40px_rgba(0,0,0,0.7)]" style={{ background: c.raised, borderColor: c.lineStrong }}>
                        {efforts.map((item) => (
                            <button
                                key={item}
                                type="button"
                                onClick={() => {
                                    setEffort(item);
                                    setMenu(null);
                                }}
                                className="flex w-full items-center justify-between rounded px-2 py-1.5 text-left text-[12.5px] hover:bg-white/[0.06]"
                                style={{ color: c.text, background: item === effort ? c.accentSoft : undefined }}
                            >
                                {item}
                                {item === effort ? <Check className="size-3.5" style={{ color: c.accent }} /> : null}
                            </button>
                        ))}
                    </div>
                ) : null}
            </div>
        </div>
    );
}

function ChatTile({ id, chatId }: { id: "chat-a" | "chat-b"; chatId: string }) {
    const { chats, chat: active, selectChat, workspace } = useIde();
    const item = chats.find((entry) => entry.id === chatId);
    const scrollRef = useRef<HTMLDivElement>(null);
    const count = item ? item.messages.length : 0;
    useEffect(() => {
        const element = scrollRef.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [chatId, count]);
    if (!item) return null;
    const isActive = active.id === item.id;
    return (
        <Tile
            id={id}
            icon={MessageSquare}
            title={item.title}
            host={workspace.host}
            meta={
                <span className="flex min-w-0 items-center gap-1.5 font-jetbrains text-[10px]" style={{ color: c.mute }}>
                    <span className="truncate">{item.model}</span>
                    {item.state !== "idle" ? <StateDot state={item.state} size={6} /> : null}
                </span>
            }
            className="flex-1"
            onFocus={() => {
                if (!isActive) selectChat(item.id);
            }}
        >
            <div ref={scrollRef} className="min-h-0 flex-1 space-y-4 overflow-y-auto px-3.5 py-3.5">
                {item.messages.length === 0 ? (
                    <div className="pt-16 text-center text-[12.5px]" style={{ color: c.mute }}>
                        New chat in {terminalCwd}. Ask for a change.
                    </div>
                ) : null}
                {item.messages.map((message) =>
                    message.role === "user" ? (
                        <div key={message.id} className="rounded-r border-l-2 py-2 pl-3 pr-3" style={{ borderColor: c.accent, background: "rgba(255,255,255,0.03)" }}>
                            <div className="mb-1 flex items-center font-jetbrains text-[10px] uppercase tracking-[0.08em]" style={{ color: c.mute }}>
                                you
                                <span className="ml-auto normal-case tracking-normal" style={{ color: c.faint }}>
                                    {message.time}
                                </span>
                            </div>
                            {message.blocks.map((block, index) =>
                                block.type === "text" ? <RichText key={index} text={block.text} className="text-[13px] leading-[1.6]" codeClassName="rounded-[3px] bg-white/[0.07] px-1 py-px font-jetbrains text-[11.5px]" /> : null,
                            )}
                        </div>
                    ) : (
                        <div key={message.id} className="space-y-2.5" style={{ color: c.text }}>
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                            <div className="flex items-center gap-2 font-jetbrains text-[10px]" style={{ color: c.faint }}>
                                <span>{message.time}</span>
                                {message.seconds ? <span>took {message.seconds}s</span> : null}
                            </div>
                        </div>
                    ),
                )}
                {item.state === "working" ? (
                    <div className="flex items-center gap-2 font-jetbrains text-[11px]" style={{ color: c.amber }}>
                        <span className="ide-pulse size-1.5 rounded-[2px]" style={{ background: c.amber }} /> working
                    </div>
                ) : null}
            </div>
            {isActive ? (
                <Composer />
            ) : (
                <button type="button" onClick={() => selectChat(item.id)} className="flex h-8 shrink-0 items-center gap-2 border-t px-3 text-left text-[11.5px] hover:bg-white/[0.03]" style={{ borderColor: c.line, color: c.mute }}>
                    <span className="font-jetbrains" style={{ color: c.faint }}>
                        {">"}
                    </span>
                    Click this tile to reply here
                    <span className="ml-auto">
                        <Kbd>
                            {"⌥"}
                            {tileOrder.indexOf(id) + 1}
                        </Kbd>
                    </span>
                </button>
            )}
        </Tile>
    );
}

// Tile 4: editor -----------------------------------------------------------------

function EditorTile() {
    const { openFiles, activeFile, openFile, closeFile, canGoBack, goBack } = useIde();
    const segments = activeFile ? activeFile.split("/") : [];
    return (
        <Tile id="editor" icon={FileCode2} title={activeFile ? baseName(activeFile) : "editor"} host="home" className="flex-[42]">
            <div className="flex h-7 shrink-0 items-stretch border-b" style={{ borderColor: c.line }}>
                <button type="button" disabled={!canGoBack} onClick={goBack} className="flex w-8 items-center justify-center border-r hover:bg-white/[0.05] disabled:opacity-30" style={{ borderColor: c.line, color: c.soft }} aria-label="Go back" title="Go back (ctrl -)">
                    <ArrowLeft className="size-3.5" />
                </button>
                <div className="flex min-w-0 flex-1 items-stretch overflow-x-auto">
                    {openFiles.map((path) => {
                        const active = path === activeFile;
                        return (
                            <div key={path} className="group relative flex shrink-0 items-center gap-1.5 border-r pl-2.5 pr-1.5" style={{ borderColor: c.line, background: active ? c.tile : c.bar, color: active ? c.text : c.mute }}>
                                {active ? <span className="absolute inset-x-0 top-0 h-px" style={{ background: c.accent }} /> : null}
                                <button type="button" onClick={() => openFile(path)} className="flex items-center gap-1.5 font-jetbrains text-[11px]">
                                    <FileIcon path={path} className="size-3" />
                                    {baseName(path)}
                                </button>
                                <button type="button" onClick={() => closeFile(path)} className={`rounded p-0.5 hover:bg-white/10 ${active ? "" : "opacity-0 group-hover:opacity-100"}`} aria-label={`Close ${baseName(path)}`}>
                                    <X className="size-3" />
                                </button>
                            </div>
                        );
                    })}
                </div>
                <span className="flex shrink-0 items-center gap-1.5 px-2.5 text-[10.5px]" style={{ color: c.mute }}>
                    <Kbd>{"⌘"}</Kbd> click a name to open its definition
                </span>
            </div>
            {activeFile ? (
                <>
                    <div className="flex h-6 shrink-0 items-center gap-1 px-3 font-jetbrains text-[10.5px]" style={{ color: c.mute }}>
                        {segments.map((segment, index) => (
                            <span key={index} className="flex items-center gap-1">
                                {index > 0 ? <span style={{ color: c.faint }}>/</span> : null}
                                <span style={{ color: index === segments.length - 1 ? c.text : c.mute }}>{segment}</span>
                            </span>
                        ))}
                        <span className="ml-auto" style={{ color: c.faint }}>
                            {languageOf(activeFile)} · spaces 4 · utf-8
                        </span>
                    </div>
                    <div className="min-h-0 flex-1 overflow-auto">
                        <CodeView path={activeFile} theme={codeTheme} className="font-jetbrains text-[12px] leading-[19px]" gutterWidth={48} padTop={2} />
                    </div>
                </>
            ) : (
                <div className="flex flex-1 items-center justify-center text-[12.5px]" style={{ color: c.mute }}>
                    No file open. Pick one in Files, or click a file name in a chat.
                </div>
            )}
        </Tile>
    );
}

// Tile 5: files, changes, checks, search --------------------------------------------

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
                            className="flex w-full items-center gap-1.5 rounded-[3px] py-[2.5px] pr-2 text-left text-[12px] hover:bg-white/[0.04]"
                            style={{ paddingLeft: 6 + depth * 12, background: active ? c.accentSoft : undefined, color: active ? c.text : node.mark ? c.amber : c.soft }}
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
                                <span className="ml-auto font-jetbrains text-[10px]" style={{ color: c.amber }}>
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

function ChangesPanel() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 p-1.5">
                {changes.map((item) => (
                    <button
                        key={item.path}
                        type="button"
                        onClick={() => setSelectedChange(item.path)}
                        className="flex w-full items-center gap-2 rounded-[3px] px-2 py-[5px] text-left text-[12px] hover:bg-white/[0.04]"
                        style={{ background: item.path === change.path ? c.hover : undefined }}
                    >
                        <FileIcon path={item.path} />
                        <span className="shrink-0" style={{ color: c.text }}>
                            {baseName(item.path)}
                        </span>
                        <span className="truncate font-jetbrains text-[10px]" style={{ color: c.faint }}>
                            {dirName(item.path)}
                        </span>
                        <span className="ml-auto">
                            <Diff added={item.added} removed={item.removed} />
                        </span>
                    </button>
                ))}
            </div>
            <div className="min-h-0 flex-1 overflow-auto border-t font-jetbrains text-[11px] leading-[18px]" style={{ borderColor: c.line, background: c.well }}>
                <div className="min-w-max pb-2">
                    {change.diff.map((line, index) =>
                        line.kind === "hunk" ? (
                            <div key={index} className="whitespace-pre px-3 py-0.5" style={{ color: c.mute, background: "rgba(255,255,255,0.03)" }}>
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
                                    background: line.kind === "add" ? "rgba(123,220,141,0.09)" : line.kind === "del" ? "rgba(255,125,115,0.09)" : undefined,
                                    color: line.kind === "add" ? "#c4ecca" : line.kind === "del" ? "#f7c1bb" : c.soft,
                                }}
                            >
                                <span className="w-8 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                    {line.newLine ?? line.oldLine}
                                </span>
                                <span className="w-3.5 shrink-0 select-none" style={{ color: line.kind === "add" ? c.add : line.kind === "del" ? c.del : c.faint }}>
                                    {line.kind === "add" ? "+" : line.kind === "del" ? "-" : " "}
                                </span>
                                <span className="pr-3">{line.text}</span>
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
        <div className="p-1.5">
            {checks.map((check) => (
                <div key={check.name} className="flex items-center gap-2.5 rounded-[3px] px-2 py-[7px] text-[12px]">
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
                    <span className="ml-auto font-jetbrains text-[10.5px] tabular-nums" style={{ color: check.state === "running" ? c.amber : c.faint }}>
                        {check.state === "skipped" ? "skipped" : check.state === "running" ? `running ${check.duration}` : check.duration}
                    </span>
                </div>
            ))}
        </div>
    );
}

function SearchPanel() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 p-2">
                <div className="flex items-center gap-2 rounded-[4px] border px-2 py-1.5 focus-within:border-[#b6f15a]/60" style={{ borderColor: c.lineStrong, background: c.well }}>
                    <Search className="size-3.5 shrink-0" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-jetbrains text-[12px] outline-none placeholder:text-[#585a63]"
                        style={{ color: c.text }}
                    />
                    <Kbd>{"⌘⇧"}F</Kbd>
                </div>
                <div className="mt-2 px-0.5 font-jetbrains text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                    {resultCount} results in {results.length} files
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-2">
                {results.map((file) => (
                    <div key={file.path} className="mb-1.5">
                        <div className="flex items-center gap-1.5 px-1.5 py-1 text-[12px]" style={{ color: c.text }}>
                            <FileIcon path={file.path} />
                            <span className="shrink-0">{baseName(file.path)}</span>
                            <span className="truncate font-jetbrains text-[10px]" style={{ color: c.faint }}>
                                {dirName(file.path)}
                            </span>
                            <span className="ml-auto rounded-[3px] px-1 font-jetbrains text-[10px] tabular-nums" style={{ background: c.raised, color: c.soft }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex w-full items-baseline gap-2 rounded-[3px] py-[2px] pl-5 pr-1.5 text-left hover:bg-white/[0.05]">
                                <span className="w-5 shrink-0 text-right font-jetbrains text-[10px] tabular-nums" style={{ color: c.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-jetbrains text-[11px]" style={{ color: c.soft }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[2px] bg-[#b6f15a]/25 text-[#d6f9a0]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

function SideTile() {
    const { sideTab, setSideTab, openSearch, workspace } = useIde();
    const tabs: { id: SideTab; label: string; count?: number }[] = [
        { id: "files", label: "Files" },
        { id: "changes", label: "Changes", count: changes.length },
        { id: "checks", label: "Checks", count: checks.filter((check) => check.state === "passed").length },
        { id: "search", label: "Search" },
    ];
    return (
        <Tile id="side" icon={PanelRight} title={tabs.find((tab) => tab.id === sideTab)?.label.toLowerCase() ?? "files"} host={workspace.host} className="flex-[58]">
            <div className="flex h-7 shrink-0 items-stretch border-b" style={{ borderColor: c.line }}>
                {tabs.map((tab) => {
                    const active = sideTab === tab.id;
                    return (
                        <button
                            key={tab.id}
                            type="button"
                            onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))}
                            className="relative flex flex-1 items-center justify-center gap-1.5 border-r text-[11.5px] last:border-r-0 hover:bg-white/[0.04]"
                            style={{ borderColor: c.line, color: active ? c.text : c.mute, background: active ? c.tile : c.bar }}
                        >
                            {active ? <span className="absolute inset-x-0 top-0 h-px" style={{ background: c.accent }} /> : null}
                            {tab.label}
                            {tab.count ? (
                                <span className="font-jetbrains text-[10px] tabular-nums" style={{ color: c.faint }}>
                                    {tab.count}
                                </span>
                            ) : null}
                        </button>
                    );
                })}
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
        </Tile>
    );
}

// Tile 6: terminal ---------------------------------------------------------------

function TerminalTile() {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const hostColor = hosts[terminal.host].color;
    return (
        <Tile id="term" icon={SquareTerminal} title={terminal.title} host={terminal.host} className="flex-[42]">
            <div className="flex h-7 shrink-0 items-stretch border-b" style={{ borderColor: c.line }}>
                {terminals.map((item) => {
                    const active = item.id === terminal.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => setTerminalId(item.id)}
                            className="relative flex items-center gap-1.5 border-r px-2.5 font-jetbrains text-[11px] hover:bg-white/[0.04]"
                            style={{ borderColor: c.line, color: active ? c.text : c.mute, background: active ? c.tile : c.bar }}
                        >
                            {active ? <span className="absolute inset-x-0 top-0 h-px" style={{ background: c.accent }} /> : null}
                            <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                            {item.title}
                            <span className="text-[10px]" style={{ color: hosts[item.host].color }}>
                                {hosts[item.host].name}
                            </span>
                        </button>
                    );
                })}
                <button type="button" className="flex w-7 items-center justify-center hover:bg-white/[0.05]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-3.5" />
                </button>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-2.5 pt-1 font-jetbrains text-[11px] leading-[17px]" style={{ background: c.well }}>
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className="mt-1.5 whitespace-pre-wrap break-all">
                            <span style={{ color: hostColor }}>{terminalCwd}</span>
                            <span style={{ color: c.mute }}> git:(</span>
                            <span style={{ color: c.accent }}>{workspace.branch}</span>
                            <span style={{ color: c.mute }}>)</span> <span style={{ color: c.text }}>{line.text}</span>
                        </div>
                    ) : (
                        <div
                            key={index}
                            className="min-h-[17px] whitespace-pre-wrap break-all"
                            style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.faint : line.kind === "head" ? c.text : c.soft }}
                        >
                            {line.text}
                        </div>
                    ),
                )}
                <div className="mt-1.5">
                    <span style={{ color: hostColor }}>{terminalCwd}</span>
                    <span style={{ color: c.mute }}> git:(</span>
                    <span style={{ color: c.accent }}>{workspace.branch}</span>
                    <span style={{ color: c.mute }}>)</span> <span className="ide-caret inline-block h-[12px] w-[7px] translate-y-[2px]" style={{ background: c.accent }} />
                </div>
            </div>
        </Tile>
    );
}

// The window manager ---------------------------------------------------------------

export default function Tiling() {
    const { workspace, chats, chat, selectChat, newChat, activeFile, flash, searchFocusKey } = useIde();
    const [focus, setFocus] = useState<TileId>("chat-a");
    const [max, setMax] = useState<TileId | null>(null);
    const [closed, setClosed] = useState<Set<TileId>>(new Set());
    const [slots, setSlots] = useState<[string, string]>([chats[0].id, chats[1].id]);
    const lastSlot = useRef(0);
    const fileKey = `${activeFile}:${flash ? flash.key : 0}`;
    const seenFileKey = useRef(fileKey);
    const seenSearchKey = useRef(searchFocusKey);

    const reveal = (id: TileId) => {
        setFocus(id);
        setClosed((set) => {
            if (!set.has(id)) return set;
            const next = new Set(set);
            next.delete(id);
            return next;
        });
        setMax((current) => (current !== null && current !== id ? id : current));
    };

    // The active chat always sits in a tile. A chat that is not tiled yet replaces the chat tile used last.
    useEffect(() => {
        const index = slots.indexOf(chat.id);
        if (index >= 0) {
            lastSlot.current = index;
            reveal(index === 0 ? "chat-a" : "chat-b");
            return;
        }
        const target = lastSlot.current;
        setSlots((current) => (target === 0 ? [chat.id, current[1]] : [current[0], chat.id]));
        reveal(target === 0 ? "chat-a" : "chat-b");
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [chat.id]);

    useEffect(() => {
        if (seenFileKey.current === fileKey) return;
        seenFileKey.current = fileKey;
        if (activeFile) reveal("editor");
    }, [fileKey, activeFile]);

    useEffect(() => {
        if (seenSearchKey.current === searchFocusKey) return;
        seenSearchKey.current = searchFocusKey;
        reveal("side");
    }, [searchFocusKey]);

    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if (!event.altKey || event.metaKey || event.ctrlKey) return;
            const digit = /^Digit([1-6])$/.exec(event.code);
            if (digit) {
                event.preventDefault();
                const id = tileOrder[Number(digit[1]) - 1];
                reveal(id);
                if (id === "chat-a" || id === "chat-b") selectChat(slots[id === "chat-a" ? 0 : 1]);
            } else if (event.code === "KeyF") {
                event.preventDefault();
                setMax((current) => (current === focus ? null : focus));
            } else if (event.code === "KeyW") {
                event.preventDefault();
                setClosed((set) => new Set(set).add(focus));
                setMax(null);
            }
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    });

    const wm: Wm = {
        focus,
        setFocus,
        max,
        toggleMax: (id) => {
            setFocus(id);
            setMax((current) => (current === id ? null : id));
        },
        closed,
        close: (id) => {
            setClosed((set) => new Set(set).add(id));
            setMax(null);
        },
    };

    const shown = (id: TileId) => !closed.has(id) && (max === null || max === id);
    const chatRow = shown("chat-a") || shown("chat-b");
    const centerCol = chatRow || shown("editor");
    const rightCol = shown("side") || shown("term");
    const host = hosts[workspace.host];
    const tileNames: Record<TileId, string> = { ws: "Workspaces", "chat-a": "Chat, left", "chat-b": "Chat, right", editor: "Editor", side: "Files", term: "Terminal" };

    return (
        <WmContext.Provider value={wm}>
            <div className="flex h-[100dvh] min-w-[1280px] flex-col overflow-hidden font-space-grotesk antialiased" style={{ background: c.bg, color: c.text, ["--sb-thumb" as string]: "rgba(255,255,255,0.12)" }}>
                <header className="flex h-8 shrink-0 items-center gap-3 px-3">
                    <span className="flex items-center gap-2">
                        <span className="size-3 rounded-full bg-[#ff5f57]" />
                        <span className="size-3 rounded-full bg-[#febc2e]" />
                        <span className="size-3 rounded-full bg-[#28c840]" />
                    </span>
                    <span className="ml-1 flex items-center gap-[3px]">
                        {tileOrder.map((id, index) => {
                            const active = focus === id && shown(id);
                            const hidden = closed.has(id);
                            return (
                                <button
                                    key={id}
                                    type="button"
                                    onClick={() => {
                                        reveal(id);
                                        if (id === "chat-a" || id === "chat-b") selectChat(slots[id === "chat-a" ? 0 : 1]);
                                    }}
                                    className="flex h-[18px] w-[20px] items-center justify-center rounded-[3px] font-jetbrains text-[10.5px] tabular-nums hover:brightness-125"
                                    style={{
                                        background: active ? c.accent : hidden ? "transparent" : c.raised,
                                        color: active ? "#0a0b0c" : hidden ? c.faint : c.soft,
                                        border: hidden ? `1px dashed ${c.faint}` : "1px solid transparent",
                                    }}
                                    aria-label={`Focus tile ${index + 1}: ${tileNames[id]}`}
                                    title={`${tileNames[id]}${hidden ? " (closed, click to open)" : ""}`}
                                >
                                    {index + 1}
                                </button>
                            );
                        })}
                    </span>
                    <span className="h-3.5 w-px" style={{ background: c.line }} />
                    <span className="truncate text-[13px] font-semibold tracking-[-0.01em]">{workspace.title}</span>
                    <span className="flex min-w-0 items-center gap-1.5 font-jetbrains text-[11px]" style={{ color: c.mute }}>
                        <GitBranch className="size-3 shrink-0" />
                        <span className="truncate">{workspace.branch}</span>
                    </span>
                    <Diff added={compact(workspace.added)} removed={compact(workspace.removed)} />
                    <HostChip host={workspace.host} />
                    <span className="ml-auto flex shrink-0 items-center gap-[3px]">
                        <span className="mr-1.5 font-jetbrains text-[10px] uppercase tracking-[0.08em]" style={{ color: c.faint }}>
                            chats
                        </span>
                        {chats.map((item) => {
                            const slot = slots.indexOf(item.id);
                            const active = item.id === chat.id;
                            return (
                                <button
                                    key={item.id}
                                    type="button"
                                    onClick={() => selectChat(item.id)}
                                    className="flex h-[22px] items-center gap-1.5 rounded-[4px] border px-2 text-[11.5px] hover:bg-white/[0.05]"
                                    style={{ borderColor: active ? c.accentLine : c.line, color: active ? c.text : slot >= 0 ? c.soft : c.mute, background: active ? c.accentSoft : undefined }}
                                    title={slot >= 0 ? `Tiled in tile ${slot + 2}` : "Not tiled. Click to load it into the last chat tile."}
                                >
                                    {item.state !== "idle" ? <StateDot state={item.state} size={6} /> : null}
                                    <span className="max-w-[132px] truncate">{item.title}</span>
                                    <span className="font-jetbrains text-[9.5px] tabular-nums" style={{ color: active ? c.accent : c.faint }}>
                                        {slot >= 0 ? slot + 2 : "·"}
                                    </span>
                                </button>
                            );
                        })}
                        <button type="button" onClick={newChat} className="flex size-[22px] items-center justify-center rounded-[4px] border hover:bg-white/[0.06]" style={{ borderColor: c.line, color: c.soft }} aria-label="New chat" title="New chat">
                            <Plus className="size-3.5" />
                        </button>
                    </span>
                </header>

                <div className="flex min-h-0 flex-1 gap-1.5 px-1.5">
                    <WorkspacesTile />
                    {centerCol ? (
                        <div className="flex min-w-0 flex-1 flex-col gap-1.5">
                            {chatRow ? (
                                <div className="flex min-h-0 flex-[58] gap-1.5">
                                    <ChatTile id="chat-a" chatId={slots[0]} />
                                    <ChatTile id="chat-b" chatId={slots[1]} />
                                </div>
                            ) : null}
                            <EditorTile />
                        </div>
                    ) : null}
                    {rightCol ? (
                        <div className={`flex min-w-0 flex-col gap-1.5 ${centerCol ? "w-[368px] shrink-0" : "flex-1"}`}>
                            <SideTile />
                            <TerminalTile />
                        </div>
                    ) : null}
                </div>

                <footer className="flex h-7 shrink-0 items-center gap-4 px-3 text-[10.5px]" style={{ color: c.mute }}>
                    <span className="font-jetbrains" style={{ color: c.accent }}>
                        {max ? "[M] monocle" : "[]= tiled"}
                    </span>
                    <span className="flex items-center gap-1.5">
                        <Kbd>{"⌥"}1</Kbd> to <Kbd>{"⌥"}6</Kbd> focus a tile
                    </span>
                    <span className="flex items-center gap-1.5">
                        <Kbd>{"⌥"}F</Kbd> maximize
                    </span>
                    <span className="flex items-center gap-1.5">
                        <Kbd>{"⌥"}W</Kbd> close
                    </span>
                    <span className="flex items-center gap-1.5">
                        <Kbd>{"⌘⇧"}F</Kbd> search all files
                    </span>
                    <span className="ml-auto flex items-center gap-1.5 font-jetbrains">
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} />
                        {host.name} online
                    </span>
                    <span className="font-jetbrains" style={{ color: c.faint }}>
                        {organizations.find((org) => org.id === workspace.org)?.account}
                    </span>
                </footer>
            </div>
        </WmContext.Provider>
    );
}
