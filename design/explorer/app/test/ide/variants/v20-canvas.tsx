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
    GripVertical,
    ListChecks,
    Maximize,
    MessageSquare,
    Mic,
    Minus,
    Paperclip,
    Plus,
    Search,
    SquarePlus,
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
    type WorkspaceStatus,
} from "../shared/data";
import { useIde } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 20, "Canvas": the workspace is a board. Chat, editor, terminal, changes, checks and files
// are cards you drag around, and lines show what the agent touched from the chat.

const c = {
    bg: "#0c0d0f",
    dot: "rgba(255,255,255,0.09)",
    card: "#15161a",
    bar: "#191a1f",
    well: "#0f1013",
    raised: "#1f2026",
    hover: "#25262d",
    line: "rgba(255,255,255,0.08)",
    lineStrong: "rgba(255,255,255,0.15)",
    text: "#ececef",
    soft: "#b1b2ba",
    mute: "#7a7c86",
    faint: "#4d4f58",
    accent: "#9382ff",
    accentSoft: "rgba(147,130,255,0.15)",
    add: "#6fd08c",
    del: "#f27d72",
    amber: "#f0b849",
    orange: "#f38d52",
    blue: "#6fa8ff",
};

const codeTheme: CodeTheme = {
    fg: "#d4d5db",
    comment: "#61636d",
    keyword: "#b3a6ff",
    string: "#8fd6a4",
    number: "#f0b849",
    type: "#7fc4e8",
    fn: "#ececef",
    prop: "#e3a6c4",
    punct: "#80828c",
    gutter: "#43454d",
    gutterActive: "#ececef",
    activeLine: "rgba(147,130,255,0.07)",
    flash: "rgba(147,130,255,0.30)",
    link: "#b3a6ff",
    hoverBg: "#1f2026",
    hoverBorder: "rgba(255,255,255,0.15)",
    hoverFg: "#ececef",
};

const stateColor: Record<AgentState, string> = {
    working: c.amber,
    "needs-you": c.orange,
    idle: c.faint,
    unread: c.blue,
    error: c.del,
};

// The board is laid out for 1512 x 945 and stretched to the window.
const BOARD_W = 1512;
const BOARD_H = 945;

type CardId = "chat" | "editor" | "terminal" | "changes" | "checks" | "files";
type Rect = { x: number; y: number; w: number; h: number };

const defaultRects: Record<CardId, Rect> = {
    files: { x: 12, y: 508, w: 248, h: 425 },
    chat: { x: 284, y: 60, w: 484, h: 873 },
    editor: { x: 824, y: 60, w: 676, h: 400 },
    terminal: { x: 824, y: 500, w: 328, h: 433 },
    changes: { x: 1164, y: 500, w: 336, h: 240 },
    checks: { x: 1164, y: 752, w: 180, h: 181 },
};

const cardMeta: Record<CardId, { title: string; icon: LucideIcon }> = {
    chat: { title: "Chat", icon: MessageSquare },
    editor: { title: "Editor", icon: FileCode2 },
    terminal: { title: "Terminal", icon: SquareTerminal },
    changes: { title: "Changes", icon: GitCompare },
    checks: { title: "Checks", icon: ListChecks },
    files: { title: "Files", icon: FolderTree },
};

const cardIds: CardId[] = ["chat", "editor", "terminal", "changes", "checks", "files"];

type Board = {
    rects: Record<CardId, Rect>;
    px: (rect: Rect) => { left: number; top: number; width: number; height: number };
    unit: { x: number; y: number };
    move: (id: CardId, x: number, y: number) => void;
    order: CardId[];
    raise: (id: CardId) => void;
    hidden: Set<CardId>;
    hide: (id: CardId) => void;
};

const BoardContext = createContext<Board | null>(null);

function useBoard(): Board {
    const board = useContext(BoardContext);
    if (!board) throw new Error("Card used outside the board");
    return board;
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
    if (path.endsWith(".md")) return <FileText className={`shrink-0 ${className}`} style={{ color: c.soft }} />;
    return <FileCode2 className={`shrink-0 ${className}`} style={{ color: c.blue }} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="rounded-[5px] border px-1 py-px font-inter text-[10.5px] font-medium" style={{ borderColor: c.line, color: c.soft, background: "rgba(255,255,255,0.04)" }}>
            {children}
        </kbd>
    );
}

function Diff({ added, removed }: { added: number | string; removed: number | string }) {
    return (
        <span className="shrink-0 whitespace-nowrap font-geist-mono text-[10.5px] tabular-nums">
            <span style={{ color: c.add }}>+{added}</span> <span style={{ color: c.del }}>-{removed}</span>
        </span>
    );
}

function HostTag({ host }: { host: HostId }) {
    return (
        <span className="flex shrink-0 items-center gap-1.5 text-[11px]" style={{ color: c.soft }}>
            <span className="size-1.5 rounded-full" style={{ background: hosts[host].color }} />
            {hosts[host].name}
        </span>
    );
}

// Card frame: drag by the header --------------------------------------------------------------

function Card({ id, title, host, meta, tag, children }: { id: CardId; title?: string; host?: HostId; meta?: React.ReactNode; tag?: React.ReactNode; children: React.ReactNode }) {
    const board = useBoard();
    const drag = useRef<{ x: number; y: number; rect: Rect } | null>(null);
    const [dragging, setDragging] = useState(false);
    if (board.hidden.has(id)) return null;
    const rect = board.rects[id];
    const Icon = cardMeta[id].icon;
    const top = board.order.at(-1) === id;
    return (
        <div className="absolute" style={{ ...board.px(rect), zIndex: 10 + board.order.indexOf(id) }} onPointerDownCapture={() => board.raise(id)}>
            {tag ? <div className="absolute -top-[11px] left-3 z-10">{tag}</div> : null}
            <section
                className="flex size-full flex-col overflow-hidden rounded-xl border"
                style={{
                    background: c.card,
                    borderColor: top ? "rgba(147,130,255,0.55)" : c.line,
                    boxShadow: dragging ? "0 30px 70px rgba(0,0,0,0.65)" : "0 10px 30px rgba(0,0,0,0.35)",
                }}
                aria-label={cardMeta[id].title}
            >
                <header
                    className={`flex h-9 shrink-0 touch-none select-none items-center gap-2 border-b pl-1.5 pr-1.5 ${dragging ? "cursor-grabbing" : "cursor-grab"}`}
                    style={{ borderColor: c.line, background: c.bar }}
                    onPointerDown={(event) => {
                        if ((event.target as HTMLElement).closest("button")) return;
                        event.currentTarget.setPointerCapture(event.pointerId);
                        drag.current = { x: event.clientX, y: event.clientY, rect };
                        setDragging(true);
                    }}
                    onPointerMove={(event) => {
                        const start = drag.current;
                        if (!start) return;
                        board.move(id, start.rect.x + (event.clientX - start.x) / board.unit.x, start.rect.y + (event.clientY - start.y) / board.unit.y);
                    }}
                    onPointerUp={() => {
                        drag.current = null;
                        setDragging(false);
                    }}
                    onPointerCancel={() => {
                        drag.current = null;
                        setDragging(false);
                    }}
                    title="Drag to move this card"
                >
                    <GripVertical className="size-3.5 shrink-0" style={{ color: c.faint }} />
                    <Icon className="size-3.5 shrink-0" style={{ color: top ? c.accent : c.mute }} />
                    <span className="truncate text-[12.5px] font-semibold tracking-[-0.005em]" style={{ color: c.text }}>
                        {title ?? cardMeta[id].title}
                    </span>
                    {host ? <HostTag host={host} /> : null}
                    <span className="ml-auto flex min-w-0 shrink-0 items-center gap-1.5">
                        {meta}
                        <button type="button" onClick={() => board.hide(id)} className="rounded-md p-1 hover:bg-white/[0.08]" style={{ color: c.mute }} aria-label={`Remove the ${cardMeta[id].title} card`} title="Remove from the board">
                            <X className="size-3.5" />
                        </button>
                    </span>
                </header>
                {children}
            </section>
        </div>
    );
}

// Chat card -------------------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex items-center gap-2 text-[12px] leading-[22px]">
            <span className="w-[52px] shrink-0" style={{ color: c.mute }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate font-geist-mono text-[11.5px] hover:underline" style={{ color: c.soft }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="truncate font-geist-mono text-[11.5px]" style={{ color: c.soft }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 font-geist-mono text-[10.5px] tabular-nums" style={{ color: c.mute }}>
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
                className="space-y-2 text-[13.5px] leading-[1.62]"
                codeClassName="rounded-[5px] bg-white/[0.08] px-1.5 py-px font-geist-mono text-[12px] text-[#ececef]"
                linkClassName="rounded-[5px] bg-[#9382ff]/[0.16] px-1.5 py-px font-geist-mono text-[12px] text-[#c4baff] hover:bg-[#9382ff]/30"
                bulletClassName="text-[#4d4f58]"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-2 text-[12px]" style={{ color: c.mute }}>
                <CircleDashed className="size-3.5 shrink-0" />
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
            <div className="rounded-lg border" style={{ borderColor: c.line, background: c.well }}>
                <button type="button" onClick={() => toggleTools(id)} className="flex w-full items-center gap-2 rounded-lg px-2.5 py-2 text-left text-[12.5px] hover:bg-white/[0.03]" style={{ color: c.soft }}>
                    <ChevronRight className={`size-3.5 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.mute }} />
                    <span className="shrink-0">{block.summary}</span>
                    {!open && !only ? (
                        <span className="truncate font-geist-mono text-[10.5px]" style={{ color: c.faint }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join(", ")}
                        </span>
                    ) : null}
                    {only && only.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1 text-[12px]" style={{ color: only.ok ? c.add : c.del }}>
                            <Check className="size-3.5" /> {only.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="border-t px-3 py-2 pl-8" style={{ borderColor: c.line }}>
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
        <div className="rounded-xl border" style={{ borderColor: pending ? "rgba(243,141,82,0.45)" : c.line, background: pending ? "rgba(243,141,82,0.06)" : c.well }}>
            <div className="flex items-center gap-2 px-3.5 pt-3 text-[12.5px]" style={{ color: c.soft }}>
                <SquareTerminal className="size-4" style={{ color: pending ? c.orange : c.mute }} />
                {block.title} on
                <span className="flex items-center gap-1.5 font-medium" style={{ color: c.text }}>
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
            </div>
            <div className="mx-3.5 mt-2.5 rounded-md border px-3 py-2 font-geist-mono text-[12px]" style={{ borderColor: c.line, background: c.bg, color: c.text }}>
                <span style={{ color: c.mute }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="flex items-center gap-1.5 px-3.5 py-3">
                    <button type="button" onClick={() => answerApproval("allowed")} className="rounded-lg px-3 py-1.5 text-[12.5px] font-semibold hover:brightness-110" style={{ background: c.text, color: c.bg }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="rounded-lg px-3 py-1.5 text-[12.5px] font-medium hover:bg-white/[0.12]" style={{ background: c.raised, color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="rounded-lg px-3 py-1.5 text-[12.5px] font-medium hover:bg-white/[0.07]" style={{ color: c.soft }}>
                        Deny
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11px]" style={{ color: c.mute }}>
                        <Kbd>{"↵"}</Kbd> allow <Kbd>esc</Kbd> deny
                    </span>
                </div>
            ) : (
                <div className="flex items-center gap-2 px-3.5 py-3 text-[12.5px]" style={{ color: approval === "denied" ? c.del : c.add }}>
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
        <div className="shrink-0 p-2.5 pt-0">
            <div className="rounded-xl border focus-within:border-[#9382ff]/60" style={{ borderColor: c.lineStrong, background: c.raised }}>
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
                    className="block w-full resize-none bg-transparent px-3.5 pt-3 text-[13.5px] leading-[1.5] outline-none placeholder:text-[#666872]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex items-center gap-0.5 px-2 pb-2 pt-0.5 text-[12px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex items-center gap-1 rounded-md px-2 py-1 font-medium hover:bg-white/[0.07]" style={{ color: c.text }}>
                        {model.name}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex items-center gap-1 rounded-md px-2 py-1 hover:bg-white/[0.07]" style={{ color: c.soft }}>
                        {effort}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" className="rounded-md p-1.5 hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label="Attach a file">
                        <Paperclip className="size-3.5" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 whitespace-nowrap text-[11px]" style={{ color: c.mute }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                    </span>
                    <button type="button" className="ml-1 rounded-md p-1.5 hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label="Dictate">
                        <Mic className="size-4" />
                    </button>
                    <button type="button" onClick={send} className="flex size-7 items-center justify-center rounded-lg text-white" style={{ background: draft.trim() ? c.accent : c.hover, color: draft.trim() ? "#0c0d0f" : c.mute }} aria-label="Send">
                        <ArrowUp className="size-4" />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+6px)] left-1 z-20 w-[288px] rounded-xl border p-1.5 shadow-[0_20px_50px_rgba(0,0,0,0.7)]" style={{ background: c.raised, borderColor: c.lineStrong }}>
                            {(["Claude Code", "OpenCode"] as const).map((agent) => (
                                <div key={agent}>
                                    <div className="px-2.5 pb-1 pt-2 text-[10.5px] font-semibold uppercase tracking-[0.07em]" style={{ color: c.mute }}>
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
                                                style={{ background: item.id === model.id ? c.accentSoft : undefined }}
                                            >
                                                <span className="flex-1">
                                                    <span className="block text-[13px]" style={{ color: c.text }}>
                                                        {item.name}
                                                    </span>
                                                    <span className="block text-[11px]" style={{ color: c.mute }}>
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
                        <div className="absolute bottom-[calc(100%+6px)] left-[84px] z-20 w-[172px] rounded-xl border p-1.5 shadow-[0_20px_50px_rgba(0,0,0,0.7)]" style={{ background: c.raised, borderColor: c.lineStrong }}>
                            {efforts.map((item) => (
                                <button
                                    key={item}
                                    type="button"
                                    onClick={() => {
                                        setEffort(item);
                                        setMenu(null);
                                    }}
                                    className="flex w-full items-center justify-between rounded-lg px-2.5 py-1.5 text-left text-[13px] hover:bg-white/[0.07]"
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
        </div>
    );
}

function ChatCard() {
    const { chats, chat, selectChat, newChat, workspace } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <Card id="chat" host={workspace.host}>
            <div className="flex h-9 shrink-0 items-center gap-0.5 border-b px-1.5" style={{ borderColor: c.line }}>
                {chats.map((item) => {
                    const active = item.id === chat.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => selectChat(item.id)}
                            className="flex min-w-0 items-center gap-1.5 rounded-md px-2.5 py-1 text-[12px] hover:bg-white/[0.05]"
                            style={{ background: active ? c.raised : undefined, color: active ? c.text : c.mute }}
                        >
                            <span className="truncate">{item.title}</span>
                            {item.state !== "idle" ? <StateDot state={item.state} size={6} /> : null}
                        </button>
                    );
                })}
                <button type="button" onClick={newChat} className="shrink-0 rounded-md p-1.5 hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label="New chat" title="New chat">
                    <Plus className="size-3.5" />
                </button>
            </div>
            <div ref={scrollRef} className="min-h-0 flex-1 space-y-5 overflow-y-auto px-4 py-4">
                {chat.messages.length === 0 ? (
                    <div className="pt-24 text-center text-[13px]" style={{ color: c.mute }}>
                        New chat in {terminalCwd}. Ask for a change.
                    </div>
                ) : null}
                {chat.messages.map((message) =>
                    message.role === "user" ? (
                        <div key={message.id} className="flex flex-col items-end gap-1">
                            <div className="max-w-[88%] rounded-xl rounded-br-[4px] px-3.5 py-2.5 text-[13.5px] leading-[1.55]" style={{ background: c.accentSoft, color: c.text, boxShadow: "inset 0 0 0 1px rgba(147,130,255,0.22)" }}>
                                {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} codeClassName="rounded-[5px] bg-white/[0.1] px-1.5 py-px font-geist-mono text-[12px]" /> : null))}
                            </div>
                            <span className="pr-1 text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                {message.time}
                            </span>
                        </div>
                    ) : (
                        <div key={message.id} className="space-y-3" style={{ color: c.text }}>
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                            <div className="flex items-center gap-2 text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                <span>{chat.model}</span>
                                <span>{message.time}</span>
                                {message.seconds ? <span>{message.seconds}s</span> : null}
                            </div>
                        </div>
                    ),
                )}
                {chat.state === "working" ? (
                    <div className="flex items-center gap-2 text-[12.5px]" style={{ color: c.mute }}>
                        <span className="ide-pulse size-2 rounded-full" style={{ background: c.amber }} /> Working
                    </div>
                ) : null}
            </div>
            <Composer />
        </Card>
    );
}

// Editor card -----------------------------------------------------------------------------------

function LinkTag({ icon: Icon, onClick, children }: { icon: LucideIcon; onClick: () => void; children: React.ReactNode }) {
    return (
        <button
            type="button"
            onClick={onClick}
            className="flex h-[22px] items-center gap-1.5 whitespace-nowrap rounded-full border pl-2 pr-2.5 text-[11px] font-medium hover:brightness-125"
            style={{ background: "#1d1a33", borderColor: "rgba(147,130,255,0.6)", color: "#d2caff" }}
        >
            <Icon className="size-3" />
            {children}
        </button>
    );
}

function EditorCard() {
    const { openFiles, activeFile, openFile, closeFile, canGoBack, goBack } = useIde();
    const edit = changes[0];
    const segments = activeFile ? activeFile.split("/") : [];
    return (
        <Card
            id="editor"
            title={activeFile ? baseName(activeFile) : "Editor"}
            host="home"
            meta={activeFile ? <span className="text-[11px]" style={{ color: c.mute }}>{languageOf(activeFile)}</span> : null}
            tag={
                <LinkTag icon={MessageSquare} onClick={() => openFile(edit.path, edit.diff.find((line) => line.kind === "add")?.newLine)}>
                    edited {baseName(edit.path)}
                    <span className="font-geist-mono text-[10.5px] tabular-nums">
                        <span style={{ color: c.add }}>+{edit.added}</span> <span style={{ color: c.del }}>-{edit.removed}</span>
                    </span>
                </LinkTag>
            }
        >
            <div className="flex h-8 shrink-0 items-center gap-0.5 border-b pl-1 pr-2.5" style={{ borderColor: c.line }}>
                <button type="button" disabled={!canGoBack} onClick={goBack} className="rounded-md p-1.5 hover:bg-white/[0.07] disabled:opacity-30" style={{ color: c.soft }} aria-label="Go back" title="Go back (ctrl -)">
                    <ArrowLeft className="size-3.5" />
                </button>
                <div className="flex min-w-0 flex-1 items-center gap-0.5 overflow-x-auto">
                    {openFiles.map((path) => {
                        const active = path === activeFile;
                        return (
                            <div key={path} className="group flex shrink-0 items-center gap-1 rounded-md py-[3px] pl-2 pr-1" style={{ background: active ? c.raised : undefined, color: active ? c.text : c.mute }}>
                                <button type="button" onClick={() => openFile(path)} className="flex items-center gap-1.5 font-geist-mono text-[11.5px]">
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
                <span className="flex shrink-0 items-center gap-1.5 text-[11px]" style={{ color: c.mute }}>
                    <Kbd>{"⌘"}</Kbd> click a name to open its definition
                </span>
            </div>
            {activeFile ? (
                <>
                    <div className="flex h-6 shrink-0 items-center gap-1 px-3 text-[11px]" style={{ color: c.mute }}>
                        {segments.map((segment, index) => (
                            <span key={index} className="flex items-center gap-1">
                                {index > 0 ? <ChevronRight className="size-3" style={{ color: c.faint }} /> : null}
                                <span style={{ color: index === segments.length - 1 ? c.text : c.mute }}>{segment}</span>
                            </span>
                        ))}
                    </div>
                    <div className="min-h-0 flex-1 overflow-auto" style={{ background: c.well }}>
                        <CodeView path={activeFile} theme={codeTheme} className="font-geist-mono text-[12px] leading-[19px]" gutterWidth={46} padTop={6} />
                    </div>
                </>
            ) : (
                <div className="flex flex-1 items-center justify-center px-6 text-center text-[12.5px]" style={{ color: c.mute }}>
                    No file open. Pick one in the Files card, or click a file name in the chat.
                </div>
            )}
        </Card>
    );
}

// Terminal, changes, checks, files cards --------------------------------------------------------

function TerminalCard() {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const hostColor = hosts[terminal.host].color;
    const ran = terminals[0].lines.find((line) => line.kind === "prompt");
    return (
        <Card
            id="terminal"
            title={terminal.title}
            host={terminal.host}
            tag={
                <LinkTag icon={MessageSquare} onClick={() => setTerminalId(terminals[0].id)}>
                    ran {ran ? ran.text.split(" ").slice(0, 2).join(" ") : "a command"}
                </LinkTag>
            }
        >
            <div className="flex h-8 shrink-0 items-center gap-0.5 border-b px-1.5" style={{ borderColor: c.line }}>
                {terminals.map((item) => {
                    const active = item.id === terminal.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => setTerminalId(item.id)}
                            className="flex items-center gap-1.5 rounded-md px-2 py-[3px] text-[11.5px] hover:bg-white/[0.05]"
                            style={{ background: active ? c.raised : undefined, color: active ? c.text : c.mute }}
                        >
                            <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                            <span className="font-geist-mono">{item.title}</span>
                            <span className="text-[10.5px]" style={{ color: hosts[item.host].color }}>
                                {hosts[item.host].name}
                            </span>
                        </button>
                    );
                })}
                <button type="button" className="rounded-md p-1.5 hover:bg-white/[0.07]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-3.5" />
                </button>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-3 pt-1 font-geist-mono text-[11px] leading-[17px]" style={{ background: c.well }}>
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className="mt-1.5 whitespace-pre-wrap break-words">
                            <span style={{ color: hostColor }}>{terminalCwd}</span>
                            <span style={{ color: c.mute }}> git:(</span>
                            <span style={{ color: c.accent }}>{workspace.branch}</span>
                            <span style={{ color: c.mute }}>)</span> <span style={{ color: c.text }}>{line.text}</span>
                        </div>
                    ) : (
                        <div
                            key={index}
                            className="min-h-[17px] whitespace-pre-wrap break-words"
                            style={{ color: line.kind === "ok" ? c.add : line.kind === "err" ? c.del : line.kind === "dim" ? c.faint : line.kind === "head" ? c.text : c.soft }}
                        >
                            {line.text}
                        </div>
                    ),
                )}
                <div className="mt-1.5">
                    <span style={{ color: hostColor }}>{terminalCwd}</span> <span className="ide-caret inline-block h-[12px] w-[7px] translate-y-[2px]" style={{ background: c.soft }} />
                </div>
            </div>
        </Card>
    );
}

function ChangesCard() {
    const { selectedChange, setSelectedChange, openFile, workspace } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <Card id="changes" meta={<Diff added={compact(workspace.added)} removed={compact(workspace.removed)} />}>
            <div className="shrink-0 p-1">
                {changes.map((item) => (
                    <button
                        key={item.path}
                        type="button"
                        onClick={() => setSelectedChange(item.path)}
                        className="flex w-full items-center gap-2 rounded-md px-2 py-1 text-left text-[12px] hover:bg-white/[0.05]"
                        style={{ background: item.path === change.path ? c.raised : undefined }}
                    >
                        <FileIcon path={item.path} className="size-3" />
                        <span className="shrink-0" style={{ color: c.text }}>
                            {baseName(item.path)}
                        </span>
                        <span className="min-w-0 truncate text-[10.5px]" style={{ color: c.faint }}>
                            {dirName(item.path)}
                        </span>
                        <span className="ml-auto shrink-0">
                            <Diff added={item.added} removed={item.removed} />
                        </span>
                    </button>
                ))}
            </div>
            <div className="min-h-0 flex-1 overflow-auto border-t font-geist-mono text-[10.5px] leading-[17px]" style={{ borderColor: c.line, background: c.well }}>
                <div className="min-w-max pb-2">
                    {change.diff.map((line, index) =>
                        line.kind === "hunk" ? (
                            <div key={index} className="whitespace-pre px-2.5 py-0.5" style={{ color: c.mute }}>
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
                                    background: line.kind === "add" ? "rgba(111,208,140,0.10)" : line.kind === "del" ? "rgba(242,125,114,0.10)" : undefined,
                                    color: line.kind === "add" ? "#c2ebcd" : line.kind === "del" ? "#f6c2bc" : c.soft,
                                }}
                            >
                                <span className="w-7 shrink-0 select-none pr-1.5 text-right tabular-nums" style={{ color: c.faint }}>
                                    {line.newLine ?? line.oldLine}
                                </span>
                                <span className="w-3 shrink-0 select-none" style={{ color: line.kind === "add" ? c.add : line.kind === "del" ? c.del : c.faint }}>
                                    {line.kind === "add" ? "+" : line.kind === "del" ? "-" : " "}
                                </span>
                                <span className="pr-3">{line.text}</span>
                            </button>
                        ),
                    )}
                </div>
            </div>
        </Card>
    );
}

function ChecksCard() {
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <Card id="checks" meta={<span className="text-[11px] tabular-nums" style={{ color: c.mute }}>{passed}/{checks.length}</span>}>
            <div className="min-h-0 flex-1 overflow-y-auto p-1">
                {checks.map((check) => (
                    <div key={check.name} className="flex items-center gap-2 rounded-md px-2 py-[5px] text-[12px]" title={check.state === "skipped" ? "Skipped" : `${check.state}, ${check.duration}`}>
                        {check.state === "passed" ? (
                            <Check className="size-3.5 shrink-0" style={{ color: c.add }} />
                        ) : check.state === "running" ? (
                            <CircleDashed className="ide-pulse size-3.5 shrink-0" style={{ color: c.amber }} />
                        ) : check.state === "failed" ? (
                            <XCircle className="size-3.5 shrink-0" style={{ color: c.del }} />
                        ) : (
                            <CircleSlash className="size-3.5 shrink-0" style={{ color: c.faint }} />
                        )}
                        <span className="min-w-0 flex-1 truncate" style={{ color: check.state === "skipped" ? c.mute : c.text }}>
                            {check.name}
                        </span>
                        <span className="shrink-0 font-geist-mono text-[10px] tabular-nums" style={{ color: check.state === "running" ? c.amber : c.faint }}>
                            {check.state === "skipped" ? "skipped" : check.duration}
                        </span>
                    </div>
                ))}
            </div>
        </Card>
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
                            className="flex w-full items-center gap-1.5 rounded-md py-[3px] pr-2 text-left text-[12px] hover:bg-white/[0.05]"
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

function FilesCard() {
    const { workspace } = useIde();
    return (
        <Card id="files" meta={<span className="font-geist-mono text-[11px]" style={{ color: c.mute }}>{workspace.repo}</span>}>
            <div className="min-h-0 flex-1 overflow-y-auto p-1">
                <Tree nodes={fileTree} depth={0} />
            </div>
        </Card>
    );
}

// Floating chrome: workspace switcher, toolbar, minimap, search -----------------------------------

function WorkspaceSwitcher() {
    const { workspace, selectWorkspace } = useIde();
    const [open, setOpen] = useState(true);
    const [folded, setFolded] = useState<Set<WorkspaceStatus>>(new Set());
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    return (
        <div className="absolute left-3 top-11 z-40 flex max-h-[calc(100%-56px)] w-[248px] flex-col overflow-hidden rounded-xl border" style={{ background: c.card, borderColor: c.lineStrong, boxShadow: "0 16px 40px rgba(0,0,0,0.5)" }}>
            <button type="button" onClick={() => setOpen(!open)} className="flex shrink-0 items-center gap-2.5 px-2.5 py-2 text-left hover:bg-white/[0.04]" aria-expanded={open} aria-label="Workspaces">
                <span className="flex size-6 shrink-0 items-center justify-center rounded-md text-[11px] font-semibold" style={{ background: c.accent, color: "#0c0d0f" }}>
                    {org.initial}
                </span>
                <span className="min-w-0 flex-1">
                    <span className="block truncate text-[12.5px] font-semibold" style={{ color: c.text }}>
                        {open ? `${org.name} workspaces` : workspace.title}
                    </span>
                    <span className="block truncate text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                        {org.account}, {org.usage}% used
                    </span>
                </span>
                <ChevronDown className={`size-4 shrink-0 transition-transform ${open ? "" : "-rotate-90"}`} style={{ color: c.mute }} />
            </button>
            {open ? (
                <div className="min-h-0 flex-1 overflow-y-auto border-t px-1 pb-1.5" style={{ borderColor: c.line }}>
                    {statusGroups.map((group) => {
                        const rows = workspaces.filter((item) => item.status === group.id);
                        const closed = folded.has(group.id);
                        return (
                            <section key={group.id}>
                                <button
                                    type="button"
                                    onClick={() =>
                                        setFolded((set) => {
                                            const next = new Set(set);
                                            if (next.has(group.id)) next.delete(group.id);
                                            else next.add(group.id);
                                            return next;
                                        })
                                    }
                                    className="flex w-full items-center gap-1 rounded-md px-1.5 pb-1 pt-2 text-left text-[10.5px] font-semibold uppercase tracking-[0.07em] hover:text-[#ececef]"
                                    style={{ color: c.mute }}
                                    aria-expanded={!closed}
                                >
                                    <ChevronRight className={`size-3 transition-transform ${closed ? "" : "rotate-90"}`} />
                                    {group.label}
                                    <span className="ml-auto tabular-nums" style={{ color: c.faint }}>
                                        {rows.length}
                                    </span>
                                </button>
                                {closed
                                    ? null
                                    : rows.map((row) => {
                                          const selected = row.id === workspace.id;
                                          const loud = row.agent === "needs-you" || row.agent === "unread" || row.agent === "error";
                                          return (
                                              <button
                                                  key={row.id}
                                                  type="button"
                                                  onClick={() => selectWorkspace(row.id)}
                                                  className="flex h-[27px] w-full items-center gap-2 rounded-md px-2 text-left hover:bg-white/[0.05]"
                                                  style={{ background: selected ? c.accentSoft : undefined }}
                                                  title={`${row.title}, ${agentStateLabels[row.agent]}`}
                                              >
                                                  <StateDot state={row.agent} size={6} />
                                                  <span className="min-w-0 flex-1 truncate text-[12px]" style={{ color: selected || loud ? c.text : c.soft, fontWeight: loud ? 600 : 400 }}>
                                                      {row.title}
                                                  </span>
                                                  {row.host !== "home" ? <span className="size-1.5 shrink-0 rounded-full" style={{ background: hosts[row.host].color }} title={hosts[row.host].name} /> : null}
                                                  <Diff added={compact(row.added)} removed={compact(row.removed)} />
                                              </button>
                                          );
                                      })}
                            </section>
                        );
                    })}
                </div>
            ) : null}
        </div>
    );
}

function SearchOverlay() {
    const { query, setQuery, results, resultCount, openFile, closeSearch } = useIde();
    const inputRef = useSearchInputFocus();
    const ref = useDismiss<HTMLDivElement>(true, closeSearch);
    return (
        <div className="absolute inset-0 z-[70] flex justify-center pt-[12vh]" style={{ background: "rgba(8,9,10,0.62)" }}>
            <div ref={ref} className="flex h-fit max-h-[64vh] w-[660px] flex-col overflow-hidden rounded-2xl border" style={{ background: c.card, borderColor: "rgba(147,130,255,0.5)", boxShadow: "0 30px 80px rgba(0,0,0,0.7)" }}>
                <div className="flex shrink-0 items-center gap-3 border-b px-4 py-3.5" style={{ borderColor: c.line }}>
                    <Search className="size-[18px] shrink-0" style={{ color: c.accent }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-geist-mono text-[15px] outline-none placeholder:text-[#666872]"
                        style={{ color: c.text }}
                    />
                    <span className="shrink-0 text-[11.5px] tabular-nums" style={{ color: c.mute }}>
                        {resultCount} results in {results.length} files
                    </span>
                    <Kbd>esc</Kbd>
                </div>
                <div className="min-h-0 flex-1 overflow-y-auto px-2 py-2">
                    {results.length === 0 ? (
                        <p className="py-8 text-center text-[13px]" style={{ color: c.mute }}>
                            {query.trim().length < 2 ? "Type two letters or more." : "Nothing in this project matches."}
                        </p>
                    ) : null}
                    {results.map((file) => (
                        <div key={file.path} className="mb-1.5">
                            <div className="flex items-center gap-2 px-2 py-1.5 text-[12.5px]" style={{ color: c.text }}>
                                <FileIcon path={file.path} />
                                <span className="font-medium">{baseName(file.path)}</span>
                                <span className="truncate text-[11px]" style={{ color: c.faint }}>
                                    {dirName(file.path)}
                                </span>
                                <span className="ml-auto rounded-full px-1.5 text-[10.5px] tabular-nums" style={{ background: c.raised, color: c.soft }}>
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
                                    className="flex w-full items-baseline gap-3 rounded-md py-1 pl-8 pr-2 text-left hover:bg-white/[0.06]"
                                >
                                    <span className="w-6 shrink-0 text-right font-geist-mono text-[10.5px] tabular-nums" style={{ color: c.faint }}>
                                        {match.line}
                                    </span>
                                    <span className="truncate font-geist-mono text-[12px]" style={{ color: c.soft }}>
                                        <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-[#9382ff]/30 text-[#ddd6ff]" />
                                    </span>
                                </button>
                            ))}
                        </div>
                    ))}
                </div>
                <div className="flex shrink-0 items-center gap-4 border-t px-4 py-2 text-[11px]" style={{ borderColor: c.line, color: c.mute }}>
                    <span className="flex items-center gap-1.5">
                        <Kbd>{"↵"}</Kbd> open in the Editor card
                    </span>
                    <span className="ml-auto flex items-center gap-1.5">
                        <Kbd>{"⌘⇧"}F</Kbd> search all files
                    </span>
                </div>
            </div>
        </div>
    );
}

const zoomSteps = [0.8, 0.9, 1, 1.1];

export default function Canvas() {
    const { workspace, activeFile, flash, searchOpen, openSearch, terminalId } = useIde();
    const rootRef = useRef<HTMLDivElement>(null);
    const [size, setSize] = useState({ w: BOARD_W, h: BOARD_H });
    const [rects, setRects] = useState(defaultRects);
    const [order, setOrder] = useState<CardId[]>(["files", "checks", "changes", "terminal", "editor", "chat"]);
    const [hidden, setHidden] = useState<Set<CardId>>(new Set());
    const [zoom, setZoom] = useState(1);
    const [addOpen, setAddOpen] = useState(false);
    const addRef = useDismiss<HTMLDivElement>(addOpen, () => setAddOpen(false));

    useEffect(() => {
        const element = rootRef.current;
        if (!element) return;
        const measure = () => setSize({ w: element.clientWidth, h: element.clientHeight });
        measure();
        const observer = new ResizeObserver(measure);
        observer.observe(element);
        return () => observer.disconnect();
    }, []);

    const raise = (id: CardId) => setOrder((current) => (current.at(-1) === id ? current : [...current.filter((item) => item !== id), id]));
    const show = (id: CardId) => {
        setHidden((set) => {
            if (!set.has(id)) return set;
            const next = new Set(set);
            next.delete(id);
            return next;
        });
        raise(id);
    };

    // A file opened from anywhere (chat link, search, diff line) brings the Editor card to the front.
    const fileKey = `${activeFile}:${flash ? flash.key : 0}`;
    const seenFileKey = useRef(fileKey);
    useEffect(() => {
        if (seenFileKey.current === fileKey) return;
        seenFileKey.current = fileKey;
        if (activeFile) show("editor");
    }, [fileKey, activeFile]);

    const sx = size.w / BOARD_W;
    const sy = size.h / BOARD_H;
    const px = (rect: Rect) => ({
        left: ((rect.x - BOARD_W / 2) * zoom + BOARD_W / 2) * sx,
        top: ((rect.y - BOARD_H / 2) * zoom + BOARD_H / 2) * sy,
        width: rect.w * zoom * sx,
        height: rect.h * zoom * sy,
    });

    const board: Board = {
        rects,
        px,
        unit: { x: sx * zoom, y: sy * zoom },
        move: (id, x, y) =>
            setRects((current) => ({
                ...current,
                [id]: { ...current[id], x: Math.min(Math.max(x, 0), BOARD_W - current[id].w), y: Math.min(Math.max(y, 0), BOARD_H - current[id].h) },
            })),
        order,
        raise,
        hidden,
        hide: (id) => setHidden((set) => new Set(set).add(id)),
    };

    // Connectors start on the chat card's right edge and end on the left edge of the card they touched.
    const chatPx = px(rects.chat);
    const links = (
        [
            { to: "editor" as const, from: 0.3 },
            { to: "terminal" as const, from: 0.62 },
        ] satisfies { to: CardId; from: number }[]
    )
        .filter((link) => !hidden.has("chat") && !hidden.has(link.to))
        .map((link) => {
            const target = px(rects[link.to]);
            const x1 = chatPx.left + chatPx.width;
            const y1 = chatPx.top + chatPx.height * link.from;
            const x2 = target.left;
            const y2 = target.top + 18;
            const bend = Math.max(36, Math.abs(x2 - x1) / 2);
            return { id: link.to, x1, y1, x2, y2, d: `M ${x1} ${y1} C ${x1 + bend} ${y1}, ${x2 - bend} ${y2}, ${x2} ${y2}` };
        });

    const host = hosts[workspace.host];
    const zoomIndex = zoomSteps.indexOf(zoom);
    const mapScale = 128 / BOARD_W;
    const terminalHost = terminals.find((item) => item.id === terminalId)?.host ?? "home";

    return (
        <BoardContext.Provider value={board}>
            <div
                ref={rootRef}
                className="relative h-[100dvh] min-w-[1280px] overflow-hidden font-inter antialiased"
                style={{
                    background: c.bg,
                    backgroundImage: `radial-gradient(${c.dot} 1px, transparent 1.5px)`,
                    backgroundSize: `${24 * zoom}px ${24 * zoom}px`,
                    backgroundPosition: "12px 12px",
                    color: c.text,
                    ["--sb-thumb" as string]: "rgba(255,255,255,0.12)",
                }}
            >
                <FilesCard />
                <ChecksCard />
                <ChangesCard />
                <TerminalCard />
                <EditorCard />
                <ChatCard />

                <svg className="pointer-events-none absolute inset-0 z-[5] size-full" aria-hidden>
                    {links.map((link) => (
                        <g key={link.id}>
                            <path d={link.d} fill="none" stroke={c.accent} strokeWidth={1.5} strokeOpacity={0.75} strokeDasharray="1 5" strokeLinecap="round" />
                        </g>
                    ))}
                </svg>
                <svg className="pointer-events-none absolute inset-0 z-[35] size-full" aria-hidden>
                    {links.map((link) => (
                        <g key={link.id}>
                            <circle cx={link.x1} cy={link.y1} r={4} fill={c.bg} stroke={c.accent} strokeWidth={1.5} />
                            <circle cx={link.x2} cy={link.y2} r={4} fill={c.accent} stroke={c.bg} strokeWidth={1.5} />
                        </g>
                    ))}
                </svg>

                <div className="absolute left-4 top-[14px] z-40 flex items-center gap-2">
                    <span className="size-3 rounded-full bg-[#ff5f57]" />
                    <span className="size-3 rounded-full bg-[#febc2e]" />
                    <span className="size-3 rounded-full bg-[#28c840]" />
                </div>
                <WorkspaceSwitcher />

                <div ref={addRef} className="absolute left-1/2 top-2.5 z-40 flex h-9 -translate-x-1/2 items-center gap-0.5 rounded-xl border px-1" style={{ background: c.card, borderColor: c.lineStrong, boxShadow: "0 10px 30px rgba(0,0,0,0.45)" }}>
                    <button type="button" disabled={zoomIndex <= 0} onClick={() => setZoom(zoomSteps[zoomIndex - 1])} className="rounded-lg p-1.5 hover:bg-white/[0.07] disabled:opacity-30" style={{ color: c.soft }} aria-label="Zoom out">
                        <Minus className="size-3.5" />
                    </button>
                    <span className="w-11 text-center font-geist-mono text-[11.5px] tabular-nums" style={{ color: c.text }}>
                        {Math.round(zoom * 100)}%
                    </span>
                    <button type="button" disabled={zoomIndex >= zoomSteps.length - 1} onClick={() => setZoom(zoomSteps[zoomIndex + 1])} className="rounded-lg p-1.5 hover:bg-white/[0.07] disabled:opacity-30" style={{ color: c.soft }} aria-label="Zoom in">
                        <Plus className="size-3.5" />
                    </button>
                    <span className="mx-1 h-4 w-px" style={{ background: c.line }} />
                    <button
                        type="button"
                        onClick={() => {
                            setZoom(1);
                            setRects(defaultRects);
                        }}
                        className="flex items-center gap-1.5 rounded-lg px-2 py-1.5 text-[12px] hover:bg-white/[0.07]"
                        style={{ color: c.soft }}
                        title="Put every card back and fit the window"
                    >
                        <Maximize className="size-3.5" /> Fit
                    </button>
                    <button type="button" onClick={() => setAddOpen(!addOpen)} className="flex items-center gap-1.5 rounded-lg px-2 py-1.5 text-[12px] hover:bg-white/[0.07]" style={{ color: addOpen ? c.text : c.soft, background: addOpen ? c.raised : undefined }} aria-expanded={addOpen}>
                        <SquarePlus className="size-3.5" /> Add card
                    </button>
                    {addOpen ? (
                        <div className="absolute right-0 top-[calc(100%+6px)] w-[200px] rounded-xl border p-1.5 shadow-[0_20px_50px_rgba(0,0,0,0.7)]" style={{ background: c.raised, borderColor: c.lineStrong }}>
                            {cardIds.map((id) => {
                                const Icon = cardMeta[id].icon;
                                const on = !hidden.has(id);
                                return (
                                    <button
                                        key={id}
                                        type="button"
                                        onClick={() => (on ? board.hide(id) : show(id))}
                                        className="flex w-full items-center gap-2.5 rounded-lg px-2.5 py-1.5 text-left text-[12.5px] hover:bg-white/[0.07]"
                                        style={{ color: on ? c.text : c.soft }}
                                    >
                                        <Icon className="size-3.5" style={{ color: on ? c.accent : c.mute }} />
                                        {cardMeta[id].title}
                                        {on ? <Check className="ml-auto size-3.5" style={{ color: c.accent }} /> : <span className="ml-auto text-[11px]" style={{ color: c.mute }}>Add</span>}
                                    </button>
                                );
                            })}
                        </div>
                    ) : null}
                </div>

                <div className="absolute right-3 top-2.5 z-40 flex h-9 max-w-[500px] items-center gap-2.5 rounded-xl border pl-3 pr-1" style={{ background: c.card, borderColor: c.lineStrong, boxShadow: "0 10px 30px rgba(0,0,0,0.45)" }}>
                    <span className="truncate text-[12.5px] font-semibold">{workspace.title}</span>
                    <span className="flex min-w-0 items-center gap-1 font-geist-mono text-[11px]" style={{ color: c.mute }}>
                        <GitBranch className="size-3 shrink-0" />
                        <span className="truncate">{workspace.branch}</span>
                    </span>
                    <span className="flex shrink-0 items-center gap-1.5 text-[11.5px]" style={{ color: c.soft }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                    </span>
                    <button type="button" onClick={openSearch} className="flex shrink-0 items-center gap-1.5 rounded-lg px-2 py-1.5 hover:bg-white/[0.07]" style={{ color: c.soft }} aria-label="Search in all files" title="Search in all files">
                        <Search className="size-3.5" />
                        <Kbd>{"⌘⇧"}F</Kbd>
                    </button>
                </div>

                <div className="absolute bottom-3 right-3 z-40 w-[144px] rounded-xl border p-2" style={{ background: c.card, borderColor: c.lineStrong, boxShadow: "0 10px 30px rgba(0,0,0,0.45)" }} aria-label="Minimap">
                    <div className="relative overflow-hidden rounded-md" style={{ width: 128, height: BOARD_H * mapScale, background: c.well }}>
                        {cardIds
                            .filter((id) => !hidden.has(id))
                            .map((id) => {
                                const rect = rects[id];
                                const top = order.at(-1) === id;
                                return (
                                    <button
                                        key={id}
                                        type="button"
                                        onClick={() => raise(id)}
                                        className="absolute rounded-[2px]"
                                        style={{
                                            left: rect.x * mapScale,
                                            top: rect.y * mapScale,
                                            width: rect.w * mapScale,
                                            height: rect.h * mapScale,
                                            background: top ? c.accent : id === "chat" ? "rgba(147,130,255,0.4)" : "rgba(255,255,255,0.16)",
                                        }}
                                        aria-label={`Bring the ${cardMeta[id].title} card to the front`}
                                        title={cardMeta[id].title}
                                    />
                                );
                            })}
                        <span className="pointer-events-none absolute rounded-[3px] border" style={{ borderColor: "rgba(255,255,255,0.45)", inset: `${((1 - 1 / zoom) / 2) * 100}%` }} />
                    </div>
                    <div className="mt-1.5 flex items-center justify-between text-[10.5px] tabular-nums" style={{ color: c.mute }}>
                        <span>{cardIds.length - hidden.size} cards</span>
                        <span className="flex items-center gap-1">
                            <span className="size-1.5 rounded-full" style={{ background: hosts[terminalHost].color }} />
                            {Math.round(zoom * 100)}%
                        </span>
                    </div>
                </div>

                {searchOpen ? <SearchOverlay /> : null}
            </div>
        </BoardContext.Provider>
    );
}
