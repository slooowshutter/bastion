"use client";

import {
    ArrowUp,
    Check,
    ChevronLeft,
    ChevronRight,
    ChevronsUpDown,
    CircleCheck,
    CircleDashed,
    CircleMinus,
    CircleX,
    FileText,
    Folder,
    GitPullRequest,
    Mic,
    PanelLeft,
    PanelRight,
    Paperclip,
    Plus,
    Search,
    SquareTerminal,
    X,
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
    type HostId,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import { useIde } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 11, "Native Mac": a macOS 26 app in the light appearance. Source-list sidebar, unified
// toolbar with a Chat | Code | Changes segmented control, and an Xcode-style inspector on the right.

const c = {
    window: "#f5f5f7",
    content: "#ffffff",
    sidebar: "#e9e9ee",
    label: "#1d1d1f",
    secondary: "#6e6e73",
    tertiary: "#a1a1a6",
    separator: "rgba(0,0,0,0.1)",
    fill: "rgba(0,0,0,0.055)",
    fillStrong: "rgba(0,0,0,0.09)",
    accent: "#007aff",
    green: "#248a3d",
    red: "#d70015",
    orange: "#c93400",
    yellow: "#b25000",
};

// System colors for dots. The shared host colors are tuned for dark screens.
const hostColor: Record<HostId, string> = { home: "#34c759", this: "#007aff", work: "#ff9500" };

const codeTheme: CodeTheme = {
    fg: "#262626",
    comment: "#5d6c79",
    keyword: "#9b2393",
    string: "#c41a16",
    number: "#1c00cf",
    type: "#0b4f79",
    fn: "#326d74",
    prop: "#3900a0",
    punct: "#262626",
    gutter: "#a1a1a6",
    gutterActive: "#1d1d1f",
    activeLine: "#ecf5ff",
    flash: "rgba(0,122,255,0.22)",
    link: "#007aff",
    hoverBg: "#ffffff",
    hoverBorder: "rgba(0,0,0,0.16)",
    hoverFg: "#1d1d1f",
};

const stateColor: Record<AgentState, string> = {
    working: "#ffcc00",
    "needs-you": "#ff9500",
    idle: "#c7c7cc",
    unread: "#007aff",
    error: "#ff3b30",
};

function StateDot({ state, size = 8 }: { state: AgentState; size?: number }) {
    return <span className={`inline-block shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`} style={{ width: size, height: size, background: stateColor[state] }} title={agentStateLabels[state]} />;
}

function Counts({ added, removed }: { added: number; removed: number }) {
    return (
        <span className="shrink-0 text-[11px] tabular-nums">
            <span style={{ color: c.green }}>+{compact(added)}</span> <span style={{ color: c.red }}>-{compact(removed)}</span>
        </span>
    );
}

/** A toolbar icon button, in the capsule style of macOS 26 toolbars. */
function ToolbarButton({ label, active, onClick, children }: { label: string; active?: boolean; onClick?: () => void; children: React.ReactNode }) {
    return (
        <button
            type="button"
            onClick={onClick}
            aria-label={label}
            aria-pressed={active}
            title={label}
            className="flex h-8 w-9 shrink-0 items-center justify-center rounded-full bg-white transition-colors hover:bg-[#f0f0f2] active:bg-[#e6e6ea]"
            style={{ color: active ? c.accent : "#4a4a4f", boxShadow: "0 0 0 0.5px rgba(0,0,0,0.12), 0 1px 2px rgba(0,0,0,0.06)" }}
        >
            {children}
        </button>
    );
}

const pushButton = "h-[26px] rounded-[7px] px-3 text-[13px] transition-colors";
const pushGray = { background: "#ffffff", color: c.label, boxShadow: "0 0 0 0.5px rgba(0,0,0,0.16), 0 1px 1.5px rgba(0,0,0,0.08)" };

// Sidebar: source list -------------------------------------------------------------

function Sidebar() {
    const { workspace, selectWorkspace } = useIde();
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    return (
        <aside className="flex w-[280px] shrink-0 flex-col border-r" style={{ background: c.sidebar, borderColor: c.separator }}>
            <div className="flex h-[52px] shrink-0 items-center gap-2 px-[18px]">
                <span className="size-3 rounded-full bg-[#ff5f57]" style={{ boxShadow: "inset 0 0 0 0.5px rgba(0,0,0,0.12)" }} />
                <span className="size-3 rounded-full bg-[#febc2e]" style={{ boxShadow: "inset 0 0 0 0.5px rgba(0,0,0,0.12)" }} />
                <span className="size-3 rounded-full bg-[#28c840]" style={{ boxShadow: "inset 0 0 0 0.5px rgba(0,0,0,0.12)" }} />
            </div>
            <div className="px-2.5">
                <button type="button" className="flex h-11 w-full items-center gap-2.5 rounded-lg px-2 text-left transition-colors hover:bg-black/[0.05]">
                    <span className="flex size-7 items-center justify-center rounded-[7px] text-[13px] font-semibold text-white" style={{ background: c.accent }}>
                        {org.initial}
                    </span>
                    <span className="min-w-0 flex-1 leading-tight">
                        <span className="block text-[13px] font-semibold" style={{ color: c.label }}>
                            {org.name}
                        </span>
                        <span className="block text-[11px]" style={{ color: c.secondary }}>
                            {org.account}, {org.usage}% used
                        </span>
                    </span>
                    <ChevronsUpDown className="size-3.5" style={{ color: c.secondary }} />
                </button>
            </div>
            <div className="mt-1 min-h-0 flex-1 overflow-y-auto px-2.5 pb-3">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    return (
                        <section key={group.id} className="mt-3.5">
                            <div className="flex h-6 items-center px-2 text-[11px] font-semibold" style={{ color: c.secondary }}>
                                {group.label}
                            </div>
                            {rows.map((row) => {
                                const selected = row.id === workspace.id;
                                return (
                                    <button
                                        key={row.id}
                                        type="button"
                                        onClick={() => selectWorkspace(row.id)}
                                        className={`flex h-[30px] w-full items-center gap-2 rounded-[7px] px-2 text-left transition-colors ${selected ? "" : "hover:bg-black/[0.04]"}`}
                                        style={{ background: selected ? c.fillStrong : undefined }}
                                    >
                                        <StateDot state={row.agent} />
                                        <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: c.label, fontWeight: row.agent === "unread" || row.agent === "needs-you" ? 600 : 400 }}>
                                            {row.title}
                                        </span>
                                        {row.host !== "home" ? (
                                            <span className="flex shrink-0 items-center gap-1 text-[11px]" style={{ color: c.secondary }}>
                                                <span className="size-[6px] rounded-full" style={{ background: hostColor[row.host] }} />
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
            <div className="flex h-10 shrink-0 items-center gap-2 border-t px-[18px] text-[12px]" style={{ borderColor: c.separator, color: c.secondary }}>
                <span className="size-2 rounded-full" style={{ background: hostColor.home }} />
                Home Mac online
                <button type="button" className="ml-auto flex size-6 items-center justify-center rounded-md transition-colors hover:bg-black/[0.06]" aria-label="New workspace" title="New workspace">
                    <Plus className="size-4" />
                </button>
            </div>
        </aside>
    );
}

// Toolbar ----------------------------------------------------------------------------

type MainView = "chat" | "code" | "changes";

function SearchField() {
    const { query, setQuery, results, resultCount, openFile, searchOpen, openSearch, closeSearch } = useIde();
    const inputRef = useSearchInputFocus();
    const ref = useDismiss<HTMLDivElement>(searchOpen, closeSearch);
    return (
        <div ref={ref} className="relative">
            <div
                className="flex h-8 w-[250px] items-center gap-1.5 rounded-full bg-white px-3 transition-shadow"
                style={{ boxShadow: searchOpen ? "0 0 0 3px rgba(0,122,255,0.35), 0 0 0 0.5px rgba(0,122,255,0.6)" : "0 0 0 0.5px rgba(0,0,0,0.12), 0 1px 2px rgba(0,0,0,0.06)" }}
            >
                <Search className="size-3.5 shrink-0" style={{ color: c.secondary }} />
                <input
                    ref={inputRef}
                    value={query}
                    onChange={(event) => setQuery(event.target.value)}
                    onFocus={() => {
                        if (!searchOpen) openSearch();
                    }}
                    placeholder="Search in all files"
                    aria-label="Search in all files"
                    className="min-w-0 flex-1 bg-transparent text-[13px] outline-none placeholder:text-[#a1a1a6]"
                    style={{ color: c.label }}
                />
                <span className="shrink-0 text-[11.5px]" style={{ color: c.tertiary }}>
                    {"⌘⇧"}F
                </span>
            </div>
            {searchOpen ? (
                <div className="absolute right-0 top-[calc(100%+8px)] z-50 flex max-h-[560px] w-[520px] flex-col overflow-hidden rounded-xl bg-white/95 backdrop-blur-xl" style={{ boxShadow: "0 0 0 0.5px rgba(0,0,0,0.18), 0 18px 50px rgba(0,0,0,0.22)" }}>
                    <div className="flex h-8 shrink-0 items-center border-b px-3.5 text-[11px] font-semibold tabular-nums" style={{ borderColor: c.separator, color: c.secondary }}>
                        {resultCount} results in {results.length} files
                        <span className="ml-auto font-normal">esc to close</span>
                    </div>
                    <div className="min-h-0 flex-1 overflow-y-auto p-1.5">
                        {results.length === 0 ? (
                            <div className="px-2 py-6 text-center text-[13px]" style={{ color: c.secondary }}>
                                No results
                            </div>
                        ) : null}
                        {results.map((file) => (
                            <div key={file.path} className="mb-1">
                                <div className="flex h-7 items-center gap-1.5 px-2 text-[12px]">
                                    <FileText className="size-3.5 shrink-0" style={{ color: c.accent }} />
                                    <span className="shrink-0 font-semibold" style={{ color: c.label }}>
                                        {baseName(file.path)}
                                    </span>
                                    <span className="truncate text-[11px]" style={{ color: c.secondary }}>
                                        {dirName(file.path)}
                                    </span>
                                    <span className="ml-auto shrink-0 rounded-full px-1.5 text-[11px] tabular-nums" style={{ background: c.fill, color: c.secondary }}>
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
                                        className="group flex h-[26px] w-full items-center gap-2.5 rounded-md pl-7 pr-2 text-left hover:bg-[#007aff]"
                                    >
                                        <span className="w-6 shrink-0 text-right text-[11px] tabular-nums group-hover:text-white/80" style={{ color: c.tertiary }}>
                                            {match.line}
                                        </span>
                                        <span className="truncate font-sf-mono text-[11.5px] text-[#3a3a3c] group-hover:text-white">
                                            <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-[#ffd60a]/60 text-black" />
                                        </span>
                                    </button>
                                ))}
                            </div>
                        ))}
                    </div>
                </div>
            ) : null}
        </div>
    );
}

function Toolbar({ view, setView, sidebarOpen, toggleSidebar, inspectorOpen, toggleInspector }: { view: MainView; setView: (view: MainView) => void; sidebarOpen: boolean; toggleSidebar: () => void; inspectorOpen: boolean; toggleInspector: () => void }) {
    const { workspace } = useIde();
    const segments: { id: MainView; label: string }[] = [
        { id: "chat", label: "Chat" },
        { id: "code", label: "Code" },
        { id: "changes", label: "Changes" },
    ];
    return (
        <header className="relative flex h-[52px] shrink-0 items-center gap-3 border-b px-3" style={{ background: c.window, borderColor: c.separator }}>
            {sidebarOpen ? null : <span className="w-[64px] shrink-0" />}
            <ToolbarButton label="Toggle sidebar" active={sidebarOpen} onClick={toggleSidebar}>
                <PanelLeft className="size-4" />
            </ToolbarButton>
            <div className="min-w-0 leading-tight">
                <div className="truncate text-[13px] font-bold" style={{ color: c.label }}>
                    {workspace.title}
                </div>
                <div className="flex items-center gap-1.5 truncate text-[11px]" style={{ color: c.secondary }}>
                    {workspace.branch}
                    <span className="size-[6px] shrink-0 rounded-full" style={{ background: hostColor[workspace.host] }} />
                    {hosts[workspace.host].name}
                </div>
            </div>
            <div className="absolute left-1/2 top-1/2 flex h-8 -translate-x-1/2 -translate-y-1/2 items-center rounded-full p-[3px]" style={{ background: "rgba(0,0,0,0.065)" }} role="tablist" aria-label="View">
                {segments.map((segment) => {
                    const active = view === segment.id;
                    return (
                        <button
                            key={segment.id}
                            type="button"
                            role="tab"
                            aria-selected={active}
                            onClick={() => setView(segment.id)}
                            className="flex h-[26px] w-[84px] items-center justify-center gap-1.5 rounded-full text-[13px] transition-colors"
                            style={active ? { background: "#ffffff", color: c.label, fontWeight: 600, boxShadow: "0 0 0 0.5px rgba(0,0,0,0.06), 0 1px 3px rgba(0,0,0,0.14)" } : { color: "#3a3a3c" }}
                        >
                            {segment.label}
                            {segment.id === "changes" ? (
                                <span className="text-[11px] font-normal tabular-nums" style={{ color: c.secondary }}>
                                    {changes.length}
                                </span>
                            ) : null}
                        </button>
                    );
                })}
            </div>
            <div className="ml-auto flex items-center gap-2.5">
                <button type="button" className="flex h-8 shrink-0 items-center gap-1.5 rounded-full bg-white px-3 text-[13px] transition-colors hover:bg-[#f0f0f2]" style={{ color: c.label, boxShadow: "0 0 0 0.5px rgba(0,0,0,0.12), 0 1px 2px rgba(0,0,0,0.06)" }}>
                    <GitPullRequest className="size-3.5" style={{ color: "#4a4a4f" }} />
                    {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                </button>
                <SearchField />
                <ToolbarButton label="Toggle inspector" active={inspectorOpen} onClick={toggleInspector}>
                    <PanelRight className="size-4" />
                </ToolbarButton>
            </div>
        </header>
    );
}

// Chat ---------------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-7 items-center gap-2 border-t px-3 text-[12px]" style={{ borderColor: "rgba(0,0,0,0.06)" }}>
            <span className="w-[58px] shrink-0" style={{ color: c.secondary }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="truncate font-sf-mono text-[11.5px] hover:underline" style={{ color: c.accent }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className="truncate font-sf-mono text-[11.5px]" style={{ color: c.label }}>
                    {call.kind === "search" ? call.query : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 text-[11px] tabular-nums" style={{ color: c.secondary }}>
                {call.kind === "read" ? `Lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} /> : null}
                {call.kind === "bash" ? (
                    <>
                        <span style={{ color: call.ok ? c.green : c.red }}>{call.result}</span>, {call.seconds}s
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
                className="space-y-2 text-[13.5px] leading-[1.6]"
                codeClassName="rounded-[5px] bg-black/[0.055] px-1.5 py-px font-sf-mono text-[12px] text-[#1d1d1f]"
                linkClassName="font-sf-mono text-[12px] text-[#007aff] hover:underline cursor-pointer"
                boldClassName="font-semibold"
                bulletClassName="text-[#a1a1a6]"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex items-center gap-1.5 text-[12px]" style={{ color: c.secondary }}>
                <CircleDashed className="size-3.5 shrink-0" />
                <span className="shrink-0">Thought for {block.seconds}s</span>
                <span className="truncate" style={{ color: c.tertiary }}>
                    {block.text}
                </span>
            </div>
        );
    }
    if (block.type === "tools") {
        const open = openTools.has(id);
        const single = block.calls.length === 1 ? block.calls[0] : null;
        return (
            <div className="overflow-hidden rounded-[10px]" style={{ background: c.window, boxShadow: "inset 0 0 0 0.5px rgba(0,0,0,0.1)" }}>
                <button type="button" onClick={() => toggleTools(id)} className="flex h-8 w-full items-center gap-1.5 px-2.5 text-left text-[12.5px] transition-colors hover:bg-black/[0.03]" style={{ color: c.label }} aria-expanded={open}>
                    <ChevronRight className={`size-3.5 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.secondary }} />
                    <span className="shrink-0">{block.summary}</span>
                    {!open && !single ? (
                        <span className="truncate pl-1 text-[11.5px]" style={{ color: c.tertiary }}>
                            {block.calls.map((call) => (call.kind === "bash" ? call.command : call.kind === "search" ? call.query : baseName(call.path))).join(", ")}
                        </span>
                    ) : null}
                    {single && single.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1 text-[12px]" style={{ color: single.ok ? c.green : c.red }}>
                            <CircleCheck className="size-3.5" /> {single.result}
                        </span>
                    ) : null}
                </button>
                {open ? block.calls.map((call, index) => <ToolLine key={index} call={call} />) : null}
            </div>
        );
    }
    const pending = approval === "pending";
    return (
        <div className="flex gap-3.5 rounded-[14px] bg-white p-4" style={{ boxShadow: pending ? "0 0 0 0.5px rgba(0,0,0,0.14), 0 8px 28px rgba(0,0,0,0.12)" : "0 0 0 0.5px rgba(0,0,0,0.14)" }}>
            <span className="flex size-10 shrink-0 items-center justify-center rounded-[10px]" style={{ background: pending ? "#ff9500" : "#c7c7cc" }}>
                <SquareTerminal className="size-5 text-white" />
            </span>
            <div className="min-w-0 flex-1">
                <div className="text-[13px] font-bold" style={{ color: c.label }}>
                    {block.title} on {hosts[block.host].name}?
                </div>
                <div className="mt-0.5 flex items-center gap-1.5 text-[11.5px]" style={{ color: c.secondary }}>
                    <span className="size-[6px] rounded-full" style={{ background: hostColor[block.host] }} />
                    The agent waits for your answer.
                </div>
                <div className="mt-2.5 rounded-[7px] px-2.5 py-1.5 font-sf-mono text-[12px]" style={{ background: c.window, color: c.label, boxShadow: "inset 0 0 0 0.5px rgba(0,0,0,0.1)" }}>
                    <span style={{ color: c.tertiary }}>$ </span>
                    {block.command}
                </div>
                {pending ? (
                    <div className="mt-3 flex items-center justify-end gap-2">
                        <button type="button" onClick={() => answerApproval("denied")} className={`${pushButton} hover:bg-[#f5f5f7]`} style={pushGray}>
                            Deny
                        </button>
                        <button type="button" onClick={() => answerApproval("always")} className={`${pushButton} hover:bg-[#f5f5f7]`} style={pushGray}>
                            Always Allow
                        </button>
                        <button type="button" onClick={() => answerApproval("allowed")} className={`${pushButton} font-medium text-white hover:brightness-110`} style={{ background: c.accent, boxShadow: "0 1px 1.5px rgba(0,60,140,0.3)" }}>
                            Allow
                        </button>
                    </div>
                ) : (
                    <div className="mt-3 flex items-center gap-1.5 text-[12.5px] font-medium" style={{ color: approval === "denied" ? c.red : c.green }}>
                        {approval === "denied" ? <CircleX className="size-4" /> : <CircleCheck className="size-4" />}
                        {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                    </div>
                )}
            </div>
        </div>
    );
}

/** A macOS pop-up menu: translucent, 6px rows, the hovered row turns accent blue. */
function Menu({ children, className }: { children: React.ReactNode; className: string }) {
    return (
        <div className={`absolute z-40 rounded-[10px] bg-[#f6f6f6]/90 p-[5px] backdrop-blur-2xl ${className}`} style={{ boxShadow: "0 0 0 0.5px rgba(0,0,0,0.2), 0 10px 36px rgba(0,0,0,0.2)" }} role="listbox">
            {children}
        </div>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const popUp = "flex h-[26px] items-center gap-1.5 rounded-[7px] pl-2.5 pr-1.5 text-[13px] transition-colors hover:bg-[#f5f5f7]";
    return (
        <div className="shrink-0 px-6 pb-4">
            <div className="mx-auto max-w-[720px] rounded-[16px] bg-white" style={{ boxShadow: "0 0 0 0.5px rgba(0,0,0,0.18), 0 4px 16px rgba(0,0,0,0.07)" }}>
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
                    className="block w-full resize-none bg-transparent px-4 pt-3 text-[13.5px] leading-[1.5] outline-none placeholder:text-[#a1a1a6]"
                    style={{ color: c.label }}
                />
                <div ref={ref} className="relative flex items-center gap-2 px-2.5 pb-2.5 pt-1">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className={popUp} style={pushGray} aria-haspopup="listbox" aria-expanded={menu === "model"}>
                        {model.name}
                        <ChevronsUpDown className="size-3.5 rounded-[4px] p-px text-white" style={{ background: c.accent }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className={popUp} style={pushGray} aria-haspopup="listbox" aria-expanded={menu === "effort"}>
                        {effort}
                        <ChevronsUpDown className="size-3.5 rounded-[4px] p-px text-white" style={{ background: c.accent }} />
                    </button>
                    <button type="button" className="flex size-[26px] items-center justify-center rounded-[7px] transition-colors hover:bg-black/[0.06]" style={{ color: c.secondary }} aria-label="Attach a file" title="Attach a file">
                        <Paperclip className="size-4" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11.5px]" style={{ color: c.secondary }}>
                        <span className="size-[6px] rounded-full" style={{ background: hostColor[workspace.host] }} />
                        Runs on {hosts[workspace.host].name}
                    </span>
                    <button type="button" className="flex size-[26px] items-center justify-center rounded-[7px] transition-colors hover:bg-black/[0.06]" style={{ color: c.secondary }} aria-label="Dictate" title="Dictate">
                        <Mic className="size-4" />
                    </button>
                    <button type="button" onClick={send} className="flex size-7 items-center justify-center rounded-full text-white transition-colors" style={{ background: draft.trim() ? c.accent : "#c7c7cc" }} aria-label="Send">
                        <ArrowUp className="size-4" strokeWidth={2.5} />
                    </button>
                    {menu === "model" ? (
                        <Menu className="bottom-[calc(100%+2px)] left-2.5 w-[340px]">
                            {(["Claude Code", "OpenCode"] as const).map((agent, groupIndex) => (
                                <div key={agent}>
                                    {groupIndex > 0 ? <div className="mx-2.5 my-[5px] h-px" style={{ background: c.separator }} /> : null}
                                    <div className="flex h-[22px] items-center px-2.5 text-[11px] font-semibold" style={{ color: c.secondary }}>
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
                                                className="group flex h-[24px] w-full items-center gap-1.5 rounded-[6px] px-1.5 text-left text-[13px] text-[#1d1d1f] hover:bg-[#007aff] hover:text-white"
                                            >
                                                <span className="flex w-3.5 shrink-0 justify-center">{item.id === model.id ? <Check className="size-3.5" strokeWidth={2.5} /> : null}</span>
                                                <span className="shrink-0">{item.name}</span>
                                                <span className="ml-auto truncate pl-3 text-[11.5px] text-[#6e6e73] group-hover:text-white/85">{item.note}</span>
                                            </button>
                                        ))}
                                </div>
                            ))}
                        </Menu>
                    ) : null}
                    {menu === "effort" ? (
                        <Menu className="bottom-[calc(100%+2px)] left-[108px] w-[160px]">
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
                                    className="flex h-[24px] w-full items-center gap-1.5 rounded-[6px] px-1.5 text-left text-[13px] text-[#1d1d1f] hover:bg-[#007aff] hover:text-white"
                                >
                                    <span className="flex w-3.5 shrink-0 justify-center">{item === effort ? <Check className="size-3.5" strokeWidth={2.5} /> : null}</span>
                                    {item}
                                </button>
                            ))}
                        </Menu>
                    ) : null}
                </div>
            </div>
        </div>
    );
}

/** Window tabs, as in Safari and Xcode: equal widths, the selected tab takes the content color. */
function TabBar({ children, onAdd, addLabel }: { children: React.ReactNode; onAdd?: () => void; addLabel?: string }) {
    return (
        <div className="flex h-[30px] shrink-0 items-stretch border-b" style={{ background: "#ececef", borderColor: c.separator }}>
            {children}
            {onAdd ? (
                <button type="button" onClick={onAdd} className="flex w-9 shrink-0 items-center justify-center transition-colors hover:bg-black/[0.06]" style={{ color: c.secondary }} aria-label={addLabel} title={addLabel}>
                    <Plus className="size-3.5" />
                </button>
            ) : null}
        </div>
    );
}

function ChatPane() {
    const { chats, chat, selectChat, newChat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <>
            <TabBar onAdd={newChat} addLabel="New chat">
                {chats.map((item) => {
                    const active = item.id === chat.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => selectChat(item.id)}
                            className={`flex min-w-0 flex-1 items-center justify-center gap-1.5 border-r px-3 text-[12px] transition-colors ${active ? "" : "hover:bg-black/[0.04]"}`}
                            style={{ borderColor: c.separator, background: active ? c.content : undefined, color: active ? c.label : c.secondary, fontWeight: active ? 500 : 400 }}
                        >
                            {item.state !== "idle" ? <StateDot state={item.state} size={7} /> : null}
                            <span className="truncate">{item.title}</span>
                            <span className="shrink-0 text-[11px] font-normal" style={{ color: c.tertiary }}>
                                {item.model}
                            </span>
                        </button>
                    );
                })}
            </TabBar>
            <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto">
                <div className="mx-auto max-w-[720px] space-y-5 px-6 pb-8 pt-6">
                    {chat.messages.length === 0 ? (
                        <div className="pt-24 text-center text-[13px]" style={{ color: c.secondary }}>
                            New chat in {terminalCwd}. Ask for a change.
                        </div>
                    ) : null}
                    {chat.messages.map((message) =>
                        message.role === "user" ? (
                            <div key={message.id} className="flex flex-col items-end">
                                <div className="max-w-[78%] rounded-[18px] px-3.5 py-2 text-[13.5px] leading-[1.45] text-white" style={{ background: c.accent }}>
                                    {message.blocks.map((block, index) => (block.type === "text" ? <RichText key={index} text={block.text} codeClassName="font-sf-mono text-[0.9em]" /> : null))}
                                </div>
                                <span className="mr-1 mt-1 text-[11px]" style={{ color: c.tertiary }}>
                                    {message.time}
                                </span>
                            </div>
                        ) : (
                            <div key={message.id} className="space-y-3" style={{ color: c.label }}>
                                {message.blocks.map((block, index) => (
                                    <Block key={index} block={block} id={`${message.id}-${index}`} />
                                ))}
                                <div className="text-[11px]" style={{ color: c.tertiary }}>
                                    {chat.model}, {message.time}
                                    {message.seconds ? `, ${message.seconds}s` : ""}
                                </div>
                            </div>
                        ),
                    )}
                    {chat.state === "working" ? (
                        <div className="flex items-center gap-2 text-[12.5px]" style={{ color: c.secondary }}>
                            <span className="ide-pulse size-2 rounded-full" style={{ background: stateColor.working }} /> Working
                        </div>
                    ) : null}
                </div>
            </div>
            <Composer />
        </>
    );
}

// Code and changes ---------------------------------------------------------------------

function CodePane() {
    const { openFiles, activeFile, openFile, closeFile, canGoBack, goBack } = useIde();
    const segments = activeFile ? activeFile.split("/") : [];
    return (
        <>
            <TabBar>
                {openFiles.map((path) => {
                    const active = path === activeFile;
                    return (
                        <div key={path} className={`group relative flex min-w-0 flex-1 items-center justify-center border-r text-[12px] transition-colors ${active ? "" : "hover:bg-black/[0.04]"}`} style={{ borderColor: c.separator, background: active ? c.content : undefined }}>
                            <button
                                type="button"
                                onClick={() => closeFile(path)}
                                className="absolute left-1.5 flex size-4 items-center justify-center rounded-[4px] opacity-0 transition-opacity hover:bg-black/10 focus-visible:opacity-100 group-hover:opacity-100"
                                style={{ color: c.secondary }}
                                aria-label={`Close ${baseName(path)}`}
                            >
                                <X className="size-3" />
                            </button>
                            <button type="button" onClick={() => openFile(path)} className="flex h-full min-w-0 flex-1 items-center justify-center gap-1.5 px-7" style={{ color: active ? c.label : c.secondary, fontWeight: active ? 500 : 400 }}>
                                <FileText className="size-3.5 shrink-0" style={{ color: active ? c.accent : c.tertiary }} />
                                <span className="truncate">{baseName(path)}</span>
                            </button>
                        </div>
                    );
                })}
            </TabBar>
            {activeFile ? (
                <>
                    <div className="flex h-7 shrink-0 items-center gap-1 border-b px-2 text-[12px]" style={{ borderColor: c.separator, color: c.secondary }}>
                        <button type="button" disabled={!canGoBack} onClick={goBack} className="flex size-5 items-center justify-center rounded-[5px] transition-colors hover:bg-black/[0.07] disabled:opacity-30 disabled:hover:bg-transparent" aria-label="Go back" title="Go back">
                            <ChevronLeft className="size-4" />
                        </button>
                        <span className="flex size-5 items-center justify-center opacity-30" aria-hidden>
                            <ChevronRight className="size-4" />
                        </span>
                        <span className="ml-1 flex min-w-0 items-center gap-1 overflow-hidden whitespace-nowrap">
                            {segments.map((segment, index) => {
                                const last = index === segments.length - 1;
                                return (
                                    <span key={index} className="flex items-center gap-1">
                                        {index > 0 ? <ChevronRight className="size-3" style={{ color: c.tertiary }} /> : null}
                                        {last ? <FileText className="size-3.5" style={{ color: c.accent }} /> : <Folder className="size-3.5" style={{ color: "#5aa9f5" }} fill="#9fd0ff" />}
                                        <span style={{ color: last ? c.label : c.secondary }}>{segment}</span>
                                    </span>
                                );
                            })}
                        </span>
                        <span className="ml-auto shrink-0 pl-3 pr-1 text-[11.5px]" style={{ color: c.tertiary }}>
                            {"⌘"}-click a name to jump to its definition
                        </span>
                    </div>
                    <div className="min-h-0 flex-1 overflow-auto">
                        <CodeView path={activeFile} theme={codeTheme} className="font-sf-mono text-[12px] leading-[19px]" gutterWidth={50} padTop={8} />
                    </div>
                    <div className="flex h-6 shrink-0 items-center gap-4 border-t px-3 text-[11px]" style={{ background: c.window, borderColor: c.separator, color: c.secondary }}>
                        <span>{languageOf(activeFile)}</span>
                        <span>4 spaces</span>
                        <span className="ml-auto flex items-center gap-1.5">
                            <span className="size-[6px] rounded-full" style={{ background: hostColor.home }} />
                            Saved on Home Mac
                        </span>
                    </div>
                </>
            ) : (
                <div className="flex flex-1 items-center justify-center text-[13px]" style={{ color: c.tertiary }}>
                    No file open
                </div>
            )}
        </>
    );
}

function ChangesPane() {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1">
            <div className="flex w-[280px] shrink-0 flex-col border-r" style={{ borderColor: c.separator, background: "#fafafc" }}>
                <div className="flex h-[30px] shrink-0 items-center border-b px-3.5 text-[11px] font-semibold" style={{ borderColor: c.separator, color: c.secondary }}>
                    {changes.length} changed files
                </div>
                <div className="min-h-0 flex-1 overflow-y-auto p-2">
                    {changes.map((item) => {
                        const active = item.path === change.path;
                        return (
                            <button
                                key={item.path}
                                type="button"
                                onClick={() => setSelectedChange(item.path)}
                                className={`flex h-11 w-full items-center gap-2 rounded-[7px] px-2 text-left ${active ? "" : "hover:bg-black/[0.04]"}`}
                                style={{ background: active ? c.accent : undefined }}
                            >
                                <FileText className="size-4 shrink-0" style={{ color: active ? "#ffffff" : c.accent }} />
                                <span className="min-w-0 flex-1 leading-tight">
                                    <span className="block truncate text-[13px]" style={{ color: active ? "#ffffff" : c.label }}>
                                        {baseName(item.path)}
                                    </span>
                                    <span className="block truncate text-[11px]" style={{ color: active ? "rgba(255,255,255,0.8)" : c.secondary }}>
                                        {dirName(item.path)}
                                    </span>
                                </span>
                                <span className="shrink-0 text-[11px] tabular-nums" style={{ color: active ? "#ffffff" : undefined }}>
                                    <span style={{ color: active ? undefined : c.green }}>+{item.added}</span> <span style={{ color: active ? undefined : c.red }}>-{item.removed}</span>
                                </span>
                            </button>
                        );
                    })}
                </div>
            </div>
            <div className="flex min-w-0 flex-1 flex-col">
                <div className="flex h-[30px] shrink-0 items-center gap-2 border-b px-3.5 text-[12px]" style={{ borderColor: c.separator, color: c.secondary }}>
                    <span className="truncate" style={{ color: c.label }}>
                        {change.path}
                    </span>
                    <span className="ml-auto shrink-0 text-[11.5px]" style={{ color: c.tertiary }}>
                        Click a line to open it in Code
                    </span>
                </div>
                <div className="min-h-0 flex-1 overflow-auto font-sf-mono text-[12px] leading-[19px]">
                    <div className="min-w-max pb-6">
                        {change.diff.map((line, index) =>
                            line.kind === "hunk" ? (
                                <div key={index} className="whitespace-pre border-y px-3.5 py-0.5 text-[11px]" style={{ color: c.secondary, background: c.window, borderColor: "rgba(0,0,0,0.06)" }}>
                                    {line.text}
                                </div>
                            ) : (
                                <button
                                    key={index}
                                    type="button"
                                    onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                    title={line.newLine ? `Open at line ${line.newLine}` : undefined}
                                    className="flex w-full whitespace-pre text-left hover:brightness-[0.97]"
                                    style={{ background: line.kind === "add" ? "#e6f6ea" : line.kind === "del" ? "#fdeaea" : "#ffffff", color: c.label }}
                                >
                                    <span className="w-10 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.tertiary }}>
                                        {line.oldLine ?? ""}
                                    </span>
                                    <span className="w-10 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.tertiary }}>
                                        {line.newLine ?? ""}
                                    </span>
                                    <span className="w-5 shrink-0 select-none text-center" style={{ color: line.kind === "add" ? c.green : line.kind === "del" ? c.red : c.tertiary }}>
                                        {line.kind === "add" ? "+" : line.kind === "del" ? "-" : " "}
                                    </span>
                                    <span className="pr-6">{line.text}</span>
                                </button>
                            ),
                        )}
                    </div>
                </div>
            </div>
        </div>
    );
}

// Inspector ----------------------------------------------------------------------------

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
                            className={`flex h-6 w-full items-center gap-1.5 rounded-[6px] pr-2 text-left text-[13px] ${active ? "" : "hover:bg-black/[0.04]"}`}
                            style={{ paddingLeft: 4 + depth * 14, background: active ? c.accent : undefined, color: active ? "#ffffff" : c.label }}
                        >
                            {node.kind === "dir" ? <ChevronRight className={`size-3 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} style={{ color: c.secondary }} strokeWidth={2.5} /> : <span className="w-3 shrink-0" />}
                            {node.kind === "dir" ? <Folder className="size-4 shrink-0" style={{ color: "#3f9bf2" }} fill="#8cc8ff" /> : <FileText className="size-4 shrink-0" style={{ color: active ? "#ffffff" : c.secondary }} />}
                            <span className="truncate">{node.name}</span>
                            {node.mark ? (
                                <span className="ml-auto text-[11px] font-semibold" style={{ color: active ? "#ffffff" : c.yellow }}>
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

function ChecksList() {
    const passed = checks.filter((check) => check.state === "passed").length;
    return (
        <div className="min-h-0 flex-1 overflow-y-auto p-3">
            <div className="overflow-hidden rounded-[10px] bg-white" style={{ boxShadow: "0 0 0 0.5px rgba(0,0,0,0.12)" }}>
                {checks.map((check, index) => (
                    <div key={check.name} className={`flex h-9 items-center gap-2.5 px-3 text-[13px] ${index > 0 ? "border-t" : ""}`} style={{ borderColor: "rgba(0,0,0,0.08)" }}>
                        {check.state === "passed" ? (
                            <CircleCheck className="size-4 shrink-0" style={{ color: "#34c759" }} />
                        ) : check.state === "running" ? (
                            <CircleDashed className="ide-pulse size-4 shrink-0" style={{ color: "#ff9500" }} />
                        ) : check.state === "failed" ? (
                            <CircleX className="size-4 shrink-0" style={{ color: "#ff3b30" }} />
                        ) : (
                            <CircleMinus className="size-4 shrink-0" style={{ color: c.tertiary }} />
                        )}
                        <span className="truncate" style={{ color: check.state === "skipped" ? c.secondary : c.label }}>
                            {check.name}
                        </span>
                        <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: c.secondary }}>
                            {check.state === "skipped" ? "Skipped" : check.state === "running" ? `Running, ${check.duration}` : check.duration}
                        </span>
                    </div>
                ))}
            </div>
            <div className="px-3 pt-2 text-[11px]" style={{ color: c.secondary }}>
                {passed} of {checks.length} checks passed.
            </div>
        </div>
    );
}

function TerminalView() {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 px-3 pb-2.5 pt-3">
                <div className="flex h-7 items-center rounded-[8px] p-[2px]" style={{ background: "rgba(0,0,0,0.065)" }} role="tablist" aria-label="Terminals">
                    {terminals.map((item) => {
                        const active = item.id === terminal.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                role="tab"
                                aria-selected={active}
                                onClick={() => setTerminalId(item.id)}
                                className="flex h-6 min-w-0 flex-1 items-center justify-center gap-1.5 rounded-[6px] text-[12px]"
                                style={active ? { background: "#ffffff", color: c.label, fontWeight: 500, boxShadow: "0 0 0 0.5px rgba(0,0,0,0.06), 0 1px 2px rgba(0,0,0,0.12)" } : { color: "#3a3a3c" }}
                            >
                                <span className="size-[7px] shrink-0 rounded-full" style={{ background: hostColor[item.host] }} />
                                <span className="truncate">
                                    {item.title}, {hosts[item.host].name}
                                </span>
                            </button>
                        );
                    })}
                    <button type="button" className="flex h-6 w-7 shrink-0 items-center justify-center rounded-[6px] transition-colors hover:bg-black/[0.06]" style={{ color: c.secondary }} aria-label="New terminal" title="New terminal">
                        <Plus className="size-3.5" />
                    </button>
                </div>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto border-t bg-white px-3 py-2.5 font-sf-mono text-[11px] leading-[17px]" style={{ borderColor: c.separator }}>
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className={`whitespace-pre-wrap break-words ${index > 0 ? "mt-2" : ""}`}>
                            <span className="font-semibold" style={{ color: c.label }}>
                                {terminalCwd}
                            </span>
                            <span style={{ color: c.secondary }}> ({workspace.branch}) % </span>
                            <span style={{ color: c.label }}>{line.text}</span>
                        </div>
                    ) : (
                        <div key={index} className="min-h-[17px] whitespace-pre-wrap break-words" style={{ color: line.kind === "ok" ? c.green : line.kind === "err" ? c.red : line.kind === "dim" ? c.tertiary : line.kind === "head" ? c.label : "#3a3a3c", fontWeight: line.kind === "head" ? 600 : 400 }}>
                            {line.text}
                        </div>
                    ),
                )}
                <div className="mt-2">
                    <span className="font-semibold" style={{ color: c.label }}>
                        {terminalCwd}
                    </span>
                    <span style={{ color: c.secondary }}> ({workspace.branch}) % </span>
                    <span className="ide-caret inline-block h-[13px] w-[7px] translate-y-[2px]" style={{ background: "#6e6e73" }} />
                </div>
            </div>
        </div>
    );
}

type InspectorTab = "files" | "checks" | "terminal";

function Inspector() {
    const [tab, setTab] = useState<InspectorTab>("files");
    const { terminalId } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const tabs: { id: InspectorTab; label: string; icon: React.ReactNode }[] = [
        { id: "files", label: "Files", icon: <Folder className="size-4" /> },
        { id: "checks", label: "Checks", icon: <CircleCheck className="size-4" /> },
        { id: "terminal", label: "Terminal", icon: <SquareTerminal className="size-4" /> },
    ];
    return (
        <aside className="flex w-[348px] shrink-0 flex-col border-l" style={{ background: c.window, borderColor: c.separator }}>
            <div className="flex h-[30px] shrink-0 items-center justify-center gap-1 border-b" style={{ borderColor: c.separator }} role="tablist" aria-label="Inspector">
                {tabs.map((item) => {
                    const active = item.id === tab;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            role="tab"
                            aria-selected={active}
                            aria-label={item.label}
                            title={item.label}
                            onClick={() => setTab(item.id)}
                            className={`flex h-[22px] w-10 items-center justify-center rounded-[6px] transition-colors ${active ? "" : "hover:bg-black/[0.06]"}`}
                            style={{ color: active ? c.accent : c.secondary, background: active ? "rgba(0,122,255,0.13)" : undefined }}
                        >
                            {item.icon}
                        </button>
                    );
                })}
            </div>
            <div className="flex h-8 shrink-0 items-center px-3.5 text-[11px] font-semibold" style={{ color: c.secondary }}>
                {tab === "files" ? "Files" : tab === "checks" ? "Checks" : "Terminal"}
                <span className="ml-auto flex items-center gap-1.5 font-normal">
                    {tab === "files" ? `${changes.length} modified` : null}
                    {tab === "checks" ? "1 running" : null}
                    {tab === "terminal" ? (
                        <>
                            <span className="size-[6px] rounded-full" style={{ background: hostColor[terminal.host] }} />
                            {hosts[terminal.host].name}
                        </>
                    ) : null}
                </span>
            </div>
            {tab === "files" ? (
                <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-3">
                    <Tree nodes={fileTree} depth={0} />
                </div>
            ) : null}
            {tab === "checks" ? <ChecksList /> : null}
            {tab === "terminal" ? <TerminalView /> : null}
        </aside>
    );
}

export default function NativeMac() {
    const { center, setCenter, activeFile, flash } = useIde();
    const [showChanges, setShowChanges] = useState(false);
    const [sidebarOpen, setSidebarOpen] = useState(true);
    const [inspectorOpen, setInspectorOpen] = useState(true);

    // A file opened from anywhere (chat link, tree, search, diff line) leaves Changes for Code.
    useEffect(() => setShowChanges(false), [center, activeFile, flash]);

    const view: MainView = showChanges ? "changes" : center;
    const setView = (next: MainView) => {
        setShowChanges(next === "changes");
        if (next !== "changes") setCenter(next);
    };

    return (
        <div className="flex h-[100dvh] min-w-[1240px] overflow-hidden font-system text-[13px] antialiased" style={{ background: c.window, color: c.label, ["--sb-thumb" as string]: "rgba(0,0,0,0.22)" }}>
            {sidebarOpen ? <Sidebar /> : null}
            <div className="relative flex min-w-0 flex-1 flex-col">
                {sidebarOpen ? null : (
                    <div className="absolute left-[18px] top-5 z-10 flex gap-2">
                        <span className="size-3 rounded-full bg-[#ff5f57]" />
                        <span className="size-3 rounded-full bg-[#febc2e]" />
                        <span className="size-3 rounded-full bg-[#28c840]" />
                    </div>
                )}
                <Toolbar view={view} setView={setView} sidebarOpen={sidebarOpen} toggleSidebar={() => setSidebarOpen((open) => !open)} inspectorOpen={inspectorOpen} toggleInspector={() => setInspectorOpen((open) => !open)} />
                <div className="flex min-h-0 flex-1">
                    <main className="flex min-w-0 flex-1 flex-col" style={{ background: c.content }}>
                        {view === "chat" ? <ChatPane /> : view === "code" ? <CodePane /> : <ChangesPane />}
                    </main>
                    {inspectorOpen ? <Inspector /> : null}
                </div>
            </div>
        </div>
    );
}
