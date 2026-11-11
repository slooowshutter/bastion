"use client";

import {
    ArrowLeft,
    ArrowUp,
    ArrowUpRight,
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
    Mic,
    PanelLeft,
    Paperclip,
    Plus,
    Search,
    SquareTerminal,
    UnfoldVertical,
    FoldVertical,
    X,
    XCircle,
} from "lucide-react";
import { useCallback, useEffect, useState } from "react";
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
    type Change,
    type ChatBlock,
    type ChatMessage,
    type ToolCall,
    type TreeNode,
} from "../shared/data";
import { useIde } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeTheme } from "../shared/parts";

// Design 9, "Document": the conversation is a page you read. Serif title, pull quotes for prompts,
// prose for replies, and every edit embedded in the text as a diff that unfolds into the full file.

const c = {
    page: "#191817",
    bar: "#121110",
    well: "#141312",
    raised: "#23211f",
    hover: "rgba(237,230,217,0.055)",
    line: "rgba(237,230,217,0.085)",
    lineStrong: "rgba(237,230,217,0.16)",
    text: "#ede6d9",
    soft: "#c2baab",
    mute: "#8f887b",
    faint: "#625d54",
    accent: "#dba75a",
    accentSoft: "rgba(219,167,90,0.13)",
    add: "#a8b56a",
    del: "#e2776b",
    blue: "#8fb3c4",
};

const codeTheme: CodeTheme = {
    fg: "#ddd5c6",
    comment: "#746d62",
    keyword: "#e2776b",
    string: "#a8b56a",
    number: "#d79a86",
    type: "#dba75a",
    fn: "#8fb3c4",
    prop: "#c9a3b8",
    punct: "#958d80",
    gutter: "#55504a",
    gutterActive: "#ede6d9",
    activeLine: "rgba(237,230,217,0.04)",
    flash: "rgba(219,167,90,0.26)",
    link: "#f0c684",
    hoverBg: "#23211f",
    hoverBorder: "rgba(237,230,217,0.16)",
    hoverFg: "#ede6d9",
};

const stateColor: Record<AgentState, string> = {
    working: "#e3b341",
    "needs-you": "#e8894f",
    idle: c.faint,
    unread: c.blue,
    error: c.del,
};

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
    if (path.endsWith(".json")) return <FileJson className={`shrink-0 ${className}`} style={{ color: c.accent }} />;
    if (path.endsWith(".md")) return <FileText className={`shrink-0 ${className}`} style={{ color: c.soft }} />;
    return <FileCode2 className={`shrink-0 ${className}`} style={{ color: c.blue }} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd className="rounded border px-1 py-px font-inter text-[10.5px] font-medium" style={{ borderColor: c.line, color: c.mute, background: "rgba(237,230,217,0.03)" }}>
            {children}
        </kbd>
    );
}

function Diff({ added, removed }: { added: number | string; removed: number | string }) {
    return (
        <span className="shrink-0 whitespace-nowrap font-jetbrains text-[11px] tabular-nums">
            <span style={{ color: c.add }}>+{added}</span> <span style={{ color: c.del }}>-{removed}</span>
        </span>
    );
}

function Label({ children }: { children: React.ReactNode }) {
    return (
        <div className="text-[10.5px] font-semibold uppercase tracking-[0.1em]" style={{ color: c.faint }}>
            {children}
        </div>
    );
}

// Diff lines, shared by the embedded blocks and the margin ---------------------------

function DiffLines({ change, limit, size = "text-[12px] leading-[20px]" }: { change: Change; limit?: number; size?: string }) {
    const { openFile } = useIde();
    const lines = limit ? change.diff.slice(0, limit) : change.diff;
    return (
        <div className={`min-w-max font-jetbrains ${size}`}>
            {lines.map((line, index) =>
                line.kind === "hunk" ? (
                    <div key={index} className="whitespace-pre px-4 py-0.5 text-[0.92em]" style={{ color: c.faint }}>
                        {line.text}
                    </div>
                ) : (
                    <button
                        key={index}
                        type="button"
                        onClick={() => line.newLine && openFile(change.path, line.newLine)}
                        title={line.newLine ? `Open ${baseName(change.path)} at line ${line.newLine}` : undefined}
                        className="flex w-full whitespace-pre text-left hover:brightness-125"
                        style={{
                            background: line.kind === "add" ? "rgba(168,181,106,0.10)" : line.kind === "del" ? "rgba(226,119,107,0.10)" : undefined,
                            color: line.kind === "add" ? "#d3dcaa" : line.kind === "del" ? "#efb9b1" : c.soft,
                        }}
                    >
                        <span className="w-10 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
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
    );
}

// An edit, embedded in the prose. Unfolds in place to the whole file.
function EditEmbed({ path, added, removed }: { path: string; added: number; removed: number }) {
    const { openFile } = useIde();
    const [full, setFull] = useState(false);
    const change = changes.find((item) => item.path === path);
    const preview = 8;
    const rest = change ? Math.max(0, change.diff.length - preview) : 0;
    return (
        <figure id={`embed-${path}`} className="overflow-hidden rounded-lg border" style={{ borderColor: c.line, background: c.well }}>
            <figcaption className="flex h-9 items-center gap-2 border-b pl-3.5 pr-1.5" style={{ borderColor: c.line }}>
                <FileIcon path={path} />
                <span className="truncate font-jetbrains text-[12px]">
                    <span style={{ color: c.mute }}>{dirName(path)}/</span>
                    <span style={{ color: c.text }}>{baseName(path)}</span>
                </span>
                <Diff added={added} removed={removed} />
                <span className="ml-auto flex shrink-0 items-center gap-0.5 text-[11.5px]">
                    <button type="button" onClick={() => setFull(!full)} className="flex items-center gap-1.5 rounded-md px-2 py-1 hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        {full ? <FoldVertical className="size-3.5" /> : <UnfoldVertical className="size-3.5" />}
                        {full ? "Show the diff" : "Show the full file"}
                    </button>
                    <button type="button" onClick={() => openFile(path)} className="flex items-center gap-1 rounded-md px-2 py-1 hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        Open <ArrowUpRight className="size-3.5" />
                    </button>
                </span>
            </figcaption>
            {full || !change ? (
                <div className="max-h-[380px] overflow-auto">
                    <CodeView path={path} theme={codeTheme} className="font-jetbrains text-[12px] leading-[20px]" gutterWidth={48} padTop={8} italicComments />
                </div>
            ) : (
                <>
                    <div className="overflow-x-auto py-1.5">
                        <DiffLines change={change} limit={preview} />
                    </div>
                    {rest > 0 ? (
                        <button type="button" onClick={() => setFull(true)} className="flex w-full items-center gap-2 border-t px-4 py-1.5 text-left text-[11.5px] hover:bg-white/[0.03]" style={{ borderColor: c.line, color: c.mute }}>
                            <ChevronDown className="size-3.5" />
                            {rest} more diff lines. Unfold to read the whole file here.
                        </button>
                    ) : null}
                </>
            )}
        </figure>
    );
}

// The document -----------------------------------------------------------------------

function callText(call: ToolCall): string {
    if (call.kind === "read") return `Read ${baseName(call.path)} ${call.lines}`;
    if (call.kind === "search") return `Searched ${call.query}, ${call.hits} hits`;
    if (call.kind === "edit") return `Edited ${baseName(call.path)}`;
    return call.command;
}

function Block({ block, id }: { block: ChatBlock; id: string }) {
    const { openTools, toggleTools, approval, answerApproval, openFile } = useIde();
    if (block.type === "text") {
        return (
            <RichText
                text={block.text}
                className="space-y-3 text-[15.5px] leading-[1.72]"
                codeClassName="rounded-[4px] bg-[#ede6d9]/[0.08] px-1.5 py-px font-jetbrains text-[13px] text-[#ede6d9]"
                linkClassName="font-jetbrains text-[13px] text-[#f0c684] underline decoration-[#dba75a]/50 decoration-1 underline-offset-[5px] hover:decoration-[#f0c684]"
                boldClassName="font-semibold text-[#f6f0e5]"
                bulletClassName="text-[#625d54]"
                listClassName="space-y-2"
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <p className="font-newsreader text-[15px] italic leading-[1.6]" style={{ color: c.mute }}>
                Thought for {block.seconds}s. {block.text}
            </p>
        );
    }
    if (block.type === "tools") {
        const open = openTools.has(id);
        const edits = block.calls.filter((call) => call.kind === "edit");
        const only = block.calls.length === 1 ? block.calls[0] : null;
        return (
            <div className="space-y-3">
                <div>
                    <button type="button" onClick={() => toggleTools(id)} className="group flex w-full items-center gap-2 text-left text-[13px]" style={{ color: c.mute }}>
                        <ChevronRight className={`size-3.5 shrink-0 transition-transform ${open ? "rotate-90" : ""}`} />
                        <span className="shrink-0 group-hover:text-[#ede6d9]">{block.summary}</span>
                        <span className="h-px flex-1" style={{ background: c.line }} />
                        {only && only.kind === "bash" ? (
                            <span className="flex shrink-0 items-center gap-1 text-[12.5px]" style={{ color: only.ok ? c.add : c.del }}>
                                <Check className="size-3.5" /> {only.result}
                            </span>
                        ) : (
                            <span className="shrink-0 text-[12px] tabular-nums" style={{ color: c.faint }}>
                                {open ? "Hide" : "Show steps"}
                            </span>
                        )}
                    </button>
                    {open ? (
                        <ol className="mt-2 space-y-1 border-l pl-4 text-[13px]" style={{ borderColor: c.line, marginLeft: 6 }}>
                            {block.calls.map((call, index) => (
                                <li key={index} className="flex items-center gap-2.5">
                                    <span className="w-4 shrink-0 font-jetbrains text-[11px] tabular-nums" style={{ color: c.faint }}>
                                        {index + 1}
                                    </span>
                                    {call.kind === "read" || call.kind === "edit" ? (
                                        <button type="button" onClick={() => openFile(call.path)} className="truncate hover:underline" style={{ color: c.soft }}>
                                            {callText(call)}
                                        </button>
                                    ) : (
                                        <span className={`truncate ${call.kind === "bash" ? "font-jetbrains text-[12px]" : ""}`} style={{ color: c.soft }}>
                                            {callText(call)}
                                        </span>
                                    )}
                                    {call.kind === "edit" ? <Diff added={call.added} removed={call.removed} /> : null}
                                    {call.kind === "bash" ? (
                                        <span className="ml-auto shrink-0 font-jetbrains text-[11px]" style={{ color: call.ok ? c.add : c.del }}>
                                            {call.result} <span style={{ color: c.faint }}>{call.seconds}s</span>
                                        </span>
                                    ) : null}
                                </li>
                            ))}
                        </ol>
                    ) : null}
                </div>
                {edits.map((call) => (call.kind === "edit" ? <EditEmbed key={call.path} path={call.path} added={call.added} removed={call.removed} /> : null))}
            </div>
        );
    }
    const pending = approval === "pending";
    const host = hosts[block.host];
    return (
        <div className="rounded-lg border-l-[3px] py-3.5 pl-5 pr-4" style={{ borderColor: pending ? stateColor["needs-you"] : c.lineStrong, background: pending ? "rgba(232,137,79,0.07)" : c.hover }}>
            <div className="flex items-center gap-2 text-[13px]" style={{ color: c.soft }}>
                <SquareTerminal className="size-4" style={{ color: pending ? stateColor["needs-you"] : c.mute }} />
                <span className="font-newsreader text-[17px] font-medium" style={{ color: c.text }}>
                    {block.title}
                </span>
                on
                <span className="flex items-center gap-1.5 font-medium" style={{ color: c.text }}>
                    <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                </span>
            </div>
            <div className="mt-2.5 rounded-md border px-3 py-2 font-jetbrains text-[12.5px]" style={{ borderColor: c.line, background: c.well, color: c.text }}>
                <span style={{ color: c.faint }}>$ </span>
                {block.command}
            </div>
            {pending ? (
                <div className="mt-3 flex items-center gap-2">
                    <button type="button" onClick={() => answerApproval("allowed")} className="rounded-md px-3.5 py-1.5 text-[13px] font-semibold hover:brightness-110" style={{ background: c.text, color: c.page }}>
                        Allow
                    </button>
                    <button type="button" onClick={() => answerApproval("always")} className="rounded-md border px-3.5 py-1.5 text-[13px] font-medium hover:bg-white/[0.05]" style={{ borderColor: c.lineStrong, color: c.text }}>
                        Always allow
                    </button>
                    <button type="button" onClick={() => answerApproval("denied")} className="rounded-md px-3 py-1.5 text-[13px] font-medium hover:bg-white/[0.05]" style={{ color: c.soft }}>
                        Deny
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11.5px]" style={{ color: c.mute }}>
                        <Kbd>{"↵"}</Kbd> allow <Kbd>esc</Kbd> deny
                    </span>
                </div>
            ) : (
                <div className="mt-3 flex items-center gap-2 text-[13px]" style={{ color: approval === "denied" ? c.del : c.add }}>
                    {approval === "denied" ? <XCircle className="size-4" /> : <Check className="size-4" />}
                    {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                </div>
            )}
        </div>
    );
}

function messageTitle(message: ChatMessage): string {
    const first = message.blocks.find((block) => block.type === "text");
    const text = first && first.type === "text" ? first.text.replace(/\[\[([^\]]|\](?!\]))+\]\]/g, "the file").replace(/[`*]/g, "").replace(/^- /, "") : "Reply";
    return text.split("\n")[0];
}

function DocumentPage() {
    const { workspace, chat, model } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    const host = hosts[workspace.host];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <header className="shrink-0 px-10 pt-8">
                <div className="mx-auto max-w-[720px] border-b pb-5" style={{ borderColor: c.line }}>
                    <h1 className="font-newsreader text-[38px] font-medium leading-[1.1] tracking-[-0.015em]" style={{ color: c.text }}>
                        {workspace.title}
                    </h1>
                    <div className="mt-3 flex flex-wrap items-center gap-x-4 gap-y-1 text-[12.5px]" style={{ color: c.mute }}>
                        <span className="flex items-center gap-1.5 font-jetbrains text-[12px]">
                            <GitBranch className="size-3.5" /> {workspace.branch}
                        </span>
                        <span className="flex items-center gap-1.5" style={{ color: c.soft }}>
                            <span className="size-1.5 rounded-full" style={{ background: host.color }} /> {host.name}
                        </span>
                        <Diff added={compact(workspace.added)} removed={compact(workspace.removed)} />
                        <span>{model.name}</span>
                        <span className="flex items-center gap-1.5">
                            <StateDot state={workspace.agent} size={6} /> {agentStateLabels[workspace.agent]}
                        </span>
                    </div>
                </div>
            </header>
            <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto px-10">
                <article className="mx-auto max-w-[720px] space-y-8 pb-12 pt-7">
                    <h2 className="font-newsreader text-[22px] italic leading-none" style={{ color: c.soft }}>
                        {chat.title}
                    </h2>
                    {chat.messages.length === 0 ? (
                        <p className="font-newsreader text-[19px] italic" style={{ color: c.mute }}>
                            A blank page in {terminalCwd}. Ask for a change to start it.
                        </p>
                    ) : null}
                    {chat.messages.map((message) =>
                        message.role === "user" ? (
                            <blockquote key={message.id} id={`msg-${message.id}`} className="scroll-mt-6 border-l-2 pl-6" style={{ borderColor: c.accent }}>
                                <div className="mb-1.5 text-[11px] font-semibold uppercase tracking-[0.1em]" style={{ color: c.mute }}>
                                    You <span className="font-normal tabular-nums" style={{ color: c.faint }}>at {message.time}</span>
                                </div>
                                {message.blocks.map((block, index) =>
                                    block.type === "text" ? (
                                        <RichText key={index} text={block.text} className="font-newsreader text-[21px] leading-[1.45]" codeClassName="rounded-[4px] bg-[#ede6d9]/[0.08] px-1.5 font-jetbrains text-[15px]" />
                                    ) : null,
                                )}
                            </blockquote>
                        ) : (
                            <section key={message.id} id={`msg-${message.id}`} className="scroll-mt-6 space-y-4" style={{ color: c.text }}>
                                {message.blocks.map((block, index) => (
                                    <Block key={index} block={block} id={`${message.id}-${index}`} />
                                ))}
                                <div className="flex items-center gap-2 text-[11.5px] tabular-nums" style={{ color: c.faint }}>
                                    <span>{chat.model}</span>
                                    <span>{message.time}</span>
                                    {message.seconds ? <span>worked for {message.seconds}s</span> : null}
                                </div>
                            </section>
                        ),
                    )}
                    {chat.state === "working" ? (
                        <p className="flex items-center gap-2.5 font-newsreader text-[17px] italic" style={{ color: c.mute }}>
                            <span className="ide-pulse size-2 rounded-full" style={{ background: stateColor.working }} /> Writing
                        </p>
                    ) : null}
                </article>
            </div>
            <Composer />
        </div>
    );
}

function Composer() {
    const { draft, setDraft, send, model, setModel, effort, setEffort, workspace } = useIde();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const host = hosts[workspace.host];
    return (
        <div className="shrink-0 px-10 pb-4">
            <div className="mx-auto max-w-[720px] rounded-xl border" style={{ borderColor: c.lineStrong, background: c.raised }}>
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
                    className="block w-full resize-none bg-transparent px-4 pt-3 font-newsreader text-[18px] leading-[1.45] outline-none placeholder:italic placeholder:text-[#746d62]"
                    style={{ color: c.text }}
                />
                <div ref={ref} className="relative flex items-center gap-1 px-2.5 pb-2 pt-0.5 text-[12.5px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex items-center gap-1.5 rounded-md px-2 py-1 font-medium hover:bg-white/[0.06]" style={{ color: c.text }}>
                        {model.name}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex items-center gap-1.5 rounded-md px-2 py-1 hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        {effort}
                        <ChevronDown className="size-3" style={{ color: c.mute }} />
                    </button>
                    <button type="button" className="rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Attach a file">
                        <Paperclip className="size-3.5" />
                    </button>
                    <span className="ml-auto flex items-center gap-1.5 text-[11.5px]" style={{ color: c.mute }}>
                        <span className="size-1.5 rounded-full" style={{ background: host.color }} /> Runs on {host.name}
                    </span>
                    <button type="button" className="ml-2 rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Dictate">
                        <Mic className="size-4" />
                    </button>
                    <button type="button" onClick={send} className="flex size-7 items-center justify-center rounded-full" style={{ background: draft.trim() ? c.accent : c.faint, color: c.page }} aria-label="Send">
                        <ArrowUp className="size-4" />
                    </button>
                    {menu === "model" ? (
                        <div className="absolute bottom-[calc(100%+6px)] left-1 z-30 w-[300px] rounded-xl border p-1.5 shadow-[0_20px_50px_rgba(0,0,0,0.55)]" style={{ background: c.raised, borderColor: c.lineStrong }}>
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
                                            >
                                                <span className="flex-1">
                                                    <span className="block text-[13px]" style={{ color: c.text }}>
                                                        {item.name}
                                                    </span>
                                                    <span className="block text-[11.5px]" style={{ color: c.mute }}>
                                                        {item.note}
                                                    </span>
                                                </span>
                                                {item.id === model.id ? <Check className="size-4" style={{ color: c.accent }} /> : null}
                                            </button>
                                        ))}
                                </div>
                            ))}
                        </div>
                    ) : null}
                    {menu === "effort" ? (
                        <div className="absolute bottom-[calc(100%+6px)] left-[88px] z-30 w-[180px] rounded-xl border p-1.5 shadow-[0_20px_50px_rgba(0,0,0,0.55)]" style={{ background: c.raised, borderColor: c.lineStrong }}>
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
                                    {item === effort ? <Check className="size-4" style={{ color: c.accent }} /> : null}
                                </button>
                            ))}
                        </div>
                    ) : null}
                </div>
            </div>
        </div>
    );
}

// The full editor, one click from the prose -------------------------------------------

function EditorPage() {
    const { activeFile, openFiles, openFile, closeFile, canGoBack, goBack, setCenter, chat } = useIde();
    if (!activeFile) return null;
    const segments = activeFile.split("/");
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex h-11 shrink-0 items-center gap-1 border-b pl-4 pr-3" style={{ borderColor: c.line }}>
                <button type="button" onClick={() => setCenter("chat")} className="mr-2 flex items-center gap-1.5 rounded-md py-1 pl-1.5 pr-2.5 font-newsreader text-[15px] italic hover:bg-white/[0.05]" style={{ color: c.accent }}>
                    <ArrowLeft className="size-3.5" /> Back to {chat.title}
                </button>
                <span className="mr-1 h-4 w-px" style={{ background: c.line }} />
                <div className="flex min-w-0 flex-1 items-center gap-0.5 overflow-x-auto">
                    {openFiles.map((path) => {
                        const active = path === activeFile;
                        return (
                            <div key={path} className="group flex shrink-0 items-center gap-1 rounded-md py-1 pl-2.5 pr-1" style={{ background: active ? c.raised : undefined, color: active ? c.text : c.mute }}>
                                <button type="button" onClick={() => openFile(path)} className="flex items-center gap-1.5 font-jetbrains text-[12px]">
                                    <FileIcon path={path} />
                                    {baseName(path)}
                                </button>
                                <button type="button" onClick={() => closeFile(path)} className={`rounded p-0.5 hover:bg-white/10 ${active ? "" : "opacity-0 group-hover:opacity-100"}`} aria-label={`Close ${baseName(path)}`}>
                                    <X className="size-3" />
                                </button>
                            </div>
                        );
                    })}
                </div>
            </div>
            <div className="flex h-8 shrink-0 items-center gap-1.5 px-4 text-[12px]" style={{ color: c.mute }}>
                <button type="button" disabled={!canGoBack} onClick={goBack} className="rounded p-1 hover:bg-white/[0.06] disabled:opacity-30" aria-label="Go back to the previous file" title="Go back (ctrl -)">
                    <ArrowLeft className="size-3.5" />
                </button>
                {segments.map((segment, index) => (
                    <span key={index} className="flex items-center gap-1.5">
                        {index > 0 ? <ChevronRight className="size-3" style={{ color: c.faint }} /> : null}
                        <span style={{ color: index === segments.length - 1 ? c.text : c.mute }}>{segment}</span>
                    </span>
                ))}
                <span className="ml-auto flex items-center gap-1.5" style={{ color: c.mute }}>
                    <Kbd>{"⌘"}</Kbd> click a name to open its definition
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                <CodeView path={activeFile} theme={codeTheme} className="font-jetbrains text-[13px] leading-[22px]" gutterWidth={60} padTop={8} italicComments />
            </div>
            <div className="flex h-7 shrink-0 items-center gap-4 border-t px-4 text-[11px]" style={{ borderColor: c.line, color: c.mute }}>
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

// Left: the outline ---------------------------------------------------------------------

function Outline() {
    const { chat, center, setCenter, setSelectedChange, setSideTab, selectedChange, sideTab } = useIde();
    const jump = (id: string) => {
        setCenter("chat");
        window.setTimeout(() => document.getElementById(id)?.scrollIntoView({ block: "start", behavior: "smooth" }), 30);
    };
    return (
        <nav className="flex w-[228px] shrink-0 flex-col overflow-y-auto border-r px-4 pb-6 pt-8" style={{ borderColor: c.line }} aria-label="Outline">
            <Label>Outline</Label>
            <ol className="mt-2.5 space-y-px">
                {chat.messages.map((message, index) => (
                    <li key={message.id}>
                        <button type="button" onClick={() => jump(`msg-${message.id}`)} className="flex w-full items-baseline gap-2 rounded-md px-1.5 py-1 text-left hover:bg-white/[0.05]">
                            <span className="w-3 shrink-0 font-jetbrains text-[10px] tabular-nums" style={{ color: c.faint }}>
                                {index + 1}
                            </span>
                            <span
                                className={`line-clamp-2 min-w-0 flex-1 ${message.role === "user" ? "font-newsreader text-[14px] italic leading-[1.3]" : "text-[12px] leading-[1.4]"}`}
                                style={{ color: message.role === "user" ? c.text : c.mute }}
                            >
                                {messageTitle(message)}
                            </span>
                        </button>
                    </li>
                ))}
                {chat.messages.length === 0 ? (
                    <li className="px-1.5 text-[12px]" style={{ color: c.faint }}>
                        Nothing written yet.
                    </li>
                ) : null}
            </ol>
            <div className="mt-7">
                <Label>Touched files</Label>
            </div>
            <ul className="mt-2.5 space-y-px">
                {changes.map((item) => {
                    const active = center === "chat" && sideTab === "changes" && selectedChange === item.path;
                    return (
                        <li key={item.path}>
                            <button
                                type="button"
                                onClick={() => {
                                    setSelectedChange(item.path);
                                    setSideTab("changes");
                                }}
                                className="flex w-full items-center gap-2 rounded-md px-1.5 py-1 text-left hover:bg-white/[0.05]"
                                style={{ background: active ? c.hover : undefined }}
                                title={item.path}
                            >
                                <FileIcon path={item.path} className="size-3" />
                                <span className="min-w-0 flex-1 truncate font-jetbrains text-[11px]" style={{ color: c.soft }}>
                                    {baseName(item.path)}
                                </span>
                                <Diff added={item.added} removed={item.removed} />
                            </button>
                        </li>
                    );
                })}
            </ul>
        </nav>
    );
}

// Right: the margin (files, changes, checks) -----------------------------------------------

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
                            className="flex w-full items-center gap-1.5 rounded-md py-[3px] pr-2 text-left text-[12.5px] hover:bg-white/[0.05]"
                            style={{ paddingLeft: 6 + depth * 13, background: active ? c.accentSoft : undefined, color: active ? c.text : node.mark ? c.accent : c.soft }}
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
                                <span className="ml-auto font-jetbrains text-[10.5px]" style={{ color: c.accent }}>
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

function Margin() {
    const { sideTab, setSideTab, selectedChange, setSelectedChange } = useIde();
    const tab = sideTab === "search" ? "files" : sideTab;
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    const passed = checks.filter((check) => check.state === "passed").length;
    const tabs = [
        { id: "files" as const, label: "Files" },
        { id: "changes" as const, label: "Changes", count: `${changes.length}` },
        { id: "checks" as const, label: "Checks", count: `${passed}/${checks.length}` },
    ];
    return (
        <aside className="flex w-[336px] shrink-0 flex-col border-l" style={{ borderColor: c.line }}>
            <div className="flex shrink-0 items-baseline gap-5 px-5 pb-2 pt-8">
                {tabs.map((item) => {
                    const active = tab === item.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            onClick={() => setSideTab(item.id)}
                            className="flex items-baseline gap-1.5 border-b pb-1 font-newsreader text-[17px] transition-colors hover:text-[#ede6d9]"
                            style={{ color: active ? c.text : c.mute, borderColor: active ? c.accent : "transparent", fontStyle: active ? "normal" : "italic" }}
                        >
                            {item.label}
                            {item.count ? (
                                <span className="font-inter text-[10.5px] not-italic tabular-nums" style={{ color: c.faint }}>
                                    {item.count}
                                </span>
                            ) : null}
                        </button>
                    );
                })}
            </div>
            {tab === "files" ? (
                <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-4 pt-1">
                    <Tree nodes={fileTree} depth={0} />
                </div>
            ) : null}
            {tab === "changes" ? (
                <div className="flex min-h-0 flex-1 flex-col">
                    <div className="shrink-0 px-3 pb-2 pt-1">
                        {changes.map((item) => (
                            <button
                                key={item.path}
                                type="button"
                                onClick={() => setSelectedChange(item.path)}
                                className="flex w-full items-center gap-2 rounded-md px-2 py-1.5 text-left text-[12.5px] hover:bg-white/[0.05]"
                                style={{ background: item.path === change.path ? c.hover : undefined }}
                            >
                                <FileIcon path={item.path} />
                                <span className="shrink-0" style={{ color: c.text }}>
                                    {baseName(item.path)}
                                </span>
                                <span className="truncate text-[11px]" style={{ color: c.faint }}>
                                    {dirName(item.path)}
                                </span>
                                <span className="ml-auto shrink-0">
                                    <Diff added={item.added} removed={item.removed} />
                                </span>
                            </button>
                        ))}
                    </div>
                    <div className="mx-3 mb-3 min-h-0 flex-1 overflow-auto rounded-lg border py-1.5" style={{ borderColor: c.line, background: c.well }}>
                        <DiffLines change={change} size="text-[11px] leading-[18px]" />
                    </div>
                    <div className="shrink-0 px-5 pb-3 text-[11px]" style={{ color: c.faint }}>
                        Click a line to open the file there.
                    </div>
                </div>
            ) : null}
            {tab === "checks" ? (
                <ul className="px-3 pt-1">
                    {checks.map((check) => (
                        <li key={check.name} className="flex items-center gap-2.5 rounded-md px-2 py-2 text-[13px]">
                            {check.state === "passed" ? (
                                <Check className="size-4" style={{ color: c.add }} />
                            ) : check.state === "running" ? (
                                <CircleDashed className="ide-pulse size-4" style={{ color: stateColor.working }} />
                            ) : check.state === "failed" ? (
                                <XCircle className="size-4" style={{ color: c.del }} />
                            ) : (
                                <CircleSlash className="size-4" style={{ color: c.faint }} />
                            )}
                            <span style={{ color: check.state === "skipped" ? c.mute : c.text }}>{check.name}</span>
                            <span className="ml-auto font-jetbrains text-[11px] tabular-nums" style={{ color: c.faint }}>
                                {check.state === "skipped" ? "skipped" : check.state === "running" ? `running, ${check.duration}` : check.duration}
                            </span>
                        </li>
                    ))}
                </ul>
            ) : null}
        </aside>
    );
}

// Bottom strip: terminal --------------------------------------------------------------------

function TerminalStrip({ open, setOpen }: { open: boolean; setOpen: (open: boolean) => void }) {
    const { terminalId, setTerminalId, workspace } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const last = terminal.lines.filter((line) => line.text.trim()).at(-1);
    const hostColor = hosts[terminal.host].color;
    return (
        <div className="shrink-0 border-t" style={{ borderColor: c.line, background: c.bar }}>
            <div className="flex h-8 items-center gap-1 px-3">
                <SquareTerminal className="mr-1 size-3.5" style={{ color: c.mute }} />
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
                            className="flex items-center gap-1.5 rounded-md px-2 py-0.5 font-jetbrains text-[11.5px] hover:bg-white/[0.06]"
                            style={{ background: active ? c.raised : undefined, color: active ? c.text : c.mute }}
                        >
                            <span className="size-1.5 rounded-full" style={{ background: hosts[item.host].color }} />
                            {item.title}
                            <span className="font-inter text-[11px]" style={{ color: hosts[item.host].color }}>
                                {hosts[item.host].name}
                            </span>
                        </button>
                    );
                })}
                <button type="button" className="rounded-md p-1 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New terminal">
                    <Plus className="size-3.5" />
                </button>
                {!open && last ? (
                    <button type="button" onClick={() => setOpen(true)} className="ml-3 min-w-0 flex-1 truncate text-left font-jetbrains text-[11.5px]" style={{ color: last.kind === "err" ? c.del : last.kind === "ok" ? c.add : c.mute }}>
                        {last.text.trim()}
                    </button>
                ) : (
                    <span className="flex-1" />
                )}
                <button type="button" onClick={() => setOpen(!open)} className="flex items-center gap-1.5 rounded-md px-2 py-0.5 text-[11.5px] hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label={open ? "Collapse the terminal" : "Expand the terminal"}>
                    <Kbd>{"⌃"}`</Kbd>
                    {open ? <ChevronDown className="size-3.5" /> : <ChevronUp className="size-3.5" />}
                </button>
            </div>
            {open ? (
                <div className="h-[264px] overflow-y-auto border-t px-4 pb-3 pt-1 font-jetbrains text-[12px] leading-[19px]" style={{ borderColor: c.line }}>
                    {terminal.lines.map((line, index) =>
                        line.kind === "prompt" ? (
                            <div key={index} className="mt-1.5 whitespace-pre-wrap">
                                <span style={{ color: hostColor }}>{terminalCwd}</span>
                                <span style={{ color: c.mute }}> git:(</span>
                                <span style={{ color: c.accent }}>{workspace.branch}</span>
                                <span style={{ color: c.mute }}>)</span> <span style={{ color: c.text }}>{line.text}</span>
                            </div>
                        ) : (
                            <div
                                key={index}
                                className="min-h-[19px] whitespace-pre-wrap"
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
                        <span style={{ color: c.mute }}>)</span> <span className="ide-caret inline-block h-[13px] w-[7px] translate-y-[2px]" style={{ background: c.text }} />
                    </div>
                </div>
            ) : null}
        </div>
    );
}

// Overlays: workspace drawer and search -----------------------------------------------------

function WorkspaceDrawer({ close }: { close: () => void }) {
    const { workspace, selectWorkspace } = useIde();
    const ref = useDismiss<HTMLDivElement>(true, close);
    return (
        <div className="absolute inset-0 z-40" style={{ background: "rgba(10,9,8,0.55)" }}>
            <div ref={ref} className="flex h-full w-[348px] flex-col border-r shadow-[24px_0_60px_rgba(0,0,0,0.5)]" style={{ background: c.page, borderColor: c.lineStrong }}>
                <div className="flex h-11 shrink-0 items-center gap-2 px-4">
                    <span className="size-3 rounded-full bg-[#ff5f57]" />
                    <span className="size-3 rounded-full bg-[#febc2e]" />
                    <span className="size-3 rounded-full bg-[#28c840]" />
                    <button type="button" onClick={close} className="ml-auto rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="Close the workspace drawer">
                        <X className="size-4" />
                    </button>
                </div>
                <div className="flex items-baseline justify-between px-5 pb-1 pt-3">
                    <h2 className="font-newsreader text-[26px] font-medium tracking-[-0.01em]" style={{ color: c.text }}>
                        Workspaces
                    </h2>
                    <button type="button" className="flex items-center gap-1 rounded-md px-2 py-1 text-[12px] hover:bg-white/[0.06]" style={{ color: c.soft }}>
                        <Plus className="size-3.5" /> New
                    </button>
                </div>
                <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-4">
                    {statusGroups.map((group) => {
                        const rows = workspaces.filter((item) => item.status === group.id);
                        return (
                            <section key={group.id} className="mt-4">
                                <div className="flex items-center justify-between px-2 pb-1.5">
                                    <Label>{group.label}</Label>
                                    <span className="text-[10.5px] tabular-nums" style={{ color: c.faint }}>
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
                                            onClick={() => {
                                                selectWorkspace(row.id);
                                                close();
                                            }}
                                            className="flex w-full items-start gap-2.5 rounded-lg px-2 py-2 text-left hover:bg-white/[0.05]"
                                            style={{ background: selected ? c.hover : undefined }}
                                        >
                                            <span className="mt-[7px]">
                                                <StateDot state={row.agent} />
                                            </span>
                                            <span className="min-w-0 flex-1">
                                                <span className="flex items-baseline gap-2">
                                                    <span className="min-w-0 flex-1 truncate font-newsreader text-[16.5px] leading-[1.3]" style={{ color: selected || loud ? c.text : c.soft, fontWeight: loud ? 600 : 400 }}>
                                                        {row.title}
                                                    </span>
                                                    <Diff added={compact(row.added)} removed={compact(row.removed)} />
                                                </span>
                                                <span className="mt-0.5 flex items-center gap-2 text-[11.5px]" style={{ color: c.mute }}>
                                                    <span className="min-w-0 flex-1 truncate">{row.preview}</span>
                                                    {row.host !== "home" ? (
                                                        <span className="flex shrink-0 items-center gap-1" style={{ color: hosts[row.host].color }}>
                                                            <span className="size-1.5 rounded-full" style={{ background: hosts[row.host].color }} />
                                                            {hosts[row.host].name}
                                                        </span>
                                                    ) : null}
                                                    <span className="shrink-0 tabular-nums" style={{ color: c.faint }}>
                                                        {row.updated}
                                                    </span>
                                                </span>
                                            </span>
                                        </button>
                                    );
                                })}
                            </section>
                        );
                    })}
                </div>
                <div className="shrink-0 space-y-1.5 border-t px-5 py-3" style={{ borderColor: c.line }}>
                    {organizations.map((org) => (
                        <div key={org.id} className="flex items-center gap-2 text-[12px]" style={{ color: org.id === workspace.org ? c.text : c.mute }}>
                            <span className="flex size-5 items-center justify-center rounded-md font-newsreader text-[12px] font-semibold" style={{ background: org.id === workspace.org ? c.text : c.raised, color: org.id === workspace.org ? c.page : c.soft }}>
                                {org.initial}
                            </span>
                            {org.name}
                            <span className="ml-auto tabular-nums" style={{ color: c.mute }}>
                                {org.account}, {org.usage}% used
                            </span>
                        </div>
                    ))}
                </div>
            </div>
        </div>
    );
}

function SearchOverlay() {
    const { query, setQuery, results, resultCount, openFile, closeSearch } = useIde();
    const inputRef = useSearchInputFocus();
    const ref = useDismiss<HTMLDivElement>(true, closeSearch);
    return (
        <div className="absolute inset-0 z-50 flex justify-center pt-[11vh]" style={{ background: "rgba(10,9,8,0.6)" }}>
            <div ref={ref} className="flex h-fit max-h-[68vh] w-[720px] flex-col overflow-hidden rounded-2xl border shadow-[0_30px_80px_rgba(0,0,0,0.6)]" style={{ background: c.page, borderColor: c.lineStrong }}>
                <div className="flex shrink-0 items-center gap-3 border-b px-5 py-4" style={{ borderColor: c.line }}>
                    <Search className="size-5 shrink-0" style={{ color: c.mute }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent font-newsreader text-[24px] leading-none outline-none placeholder:italic placeholder:text-[#625d54]"
                        style={{ color: c.text }}
                    />
                    <span className="shrink-0 text-[12px] tabular-nums" style={{ color: c.mute }}>
                        {resultCount} results in {results.length} files
                    </span>
                    <Kbd>esc</Kbd>
                </div>
                <div className="min-h-0 flex-1 overflow-y-auto px-3 py-2">
                    {results.length === 0 ? (
                        <p className="px-3 py-8 text-center font-newsreader text-[17px] italic" style={{ color: c.mute }}>
                            {query.trim().length < 2 ? "Type two letters or more." : "Nothing in this project matches."}
                        </p>
                    ) : null}
                    {results.map((file) => (
                        <div key={file.path} className="mb-2">
                            <div className="flex items-center gap-2 px-2 py-1.5 text-[13px]" style={{ color: c.text }}>
                                <FileIcon path={file.path} />
                                <span className="font-medium">{baseName(file.path)}</span>
                                <span className="truncate text-[11.5px]" style={{ color: c.faint }}>
                                    {dirName(file.path)}
                                </span>
                                <span className="ml-auto text-[11px] tabular-nums" style={{ color: c.mute }}>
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
                                    className="flex w-full items-baseline gap-3 rounded-md py-1 pl-8 pr-2 text-left hover:bg-white/[0.05]"
                                >
                                    <span className="w-6 shrink-0 text-right font-jetbrains text-[11px] tabular-nums" style={{ color: c.faint }}>
                                        {match.line}
                                    </span>
                                    <span className="truncate font-jetbrains text-[12.5px]" style={{ color: c.soft }}>
                                        <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-[#dba75a]/25 px-px text-[#f6d9a8]" />
                                    </span>
                                </button>
                            ))}
                        </div>
                    ))}
                </div>
                <div className="flex shrink-0 items-center gap-4 border-t px-5 py-2 text-[11.5px]" style={{ borderColor: c.line, color: c.mute }}>
                    <span className="flex items-center gap-1.5">
                        <Kbd>{"↵"}</Kbd> open the file at that line
                    </span>
                    <span className="ml-auto flex items-center gap-1.5">
                        <Kbd>{"⌘⇧"}F</Kbd> search all files
                    </span>
                </div>
            </div>
        </div>
    );
}

export default function Document() {
    const { workspace, chats, chat, selectChat, newChat, center, activeFile, searchOpen, openSearch } = useIde();
    const [drawer, setDrawer] = useState(false);
    const [termOpen, setTermOpen] = useState(false);
    const closeDrawer = useCallback(() => setDrawer(false), []);

    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if ((event.metaKey || event.ctrlKey) && event.key === "\\") {
                event.preventDefault();
                setDrawer((value) => !value);
            }
            if (event.ctrlKey && event.key === "`") {
                event.preventDefault();
                setTermOpen((value) => !value);
            }
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, []);

    const showCode = center === "code" && activeFile !== null;
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];

    return (
        <div className="relative flex h-[100dvh] min-w-[1240px] flex-col overflow-hidden font-inter antialiased" style={{ background: c.page, color: c.text, ["--sb-thumb" as string]: "rgba(237,230,217,0.13)" }}>
            <header className="flex h-11 shrink-0 items-end gap-1 pl-4 pr-3" style={{ background: c.bar }}>
                <span className="flex h-11 items-center gap-2">
                    <span className="size-3 rounded-full bg-[#ff5f57]" />
                    <span className="size-3 rounded-full bg-[#febc2e]" />
                    <span className="size-3 rounded-full bg-[#28c840]" />
                </span>
                <button
                    type="button"
                    onClick={() => setDrawer(true)}
                    className="mb-1.5 ml-3 flex h-8 items-center gap-2 rounded-md pl-2 pr-2.5 text-[12.5px] hover:bg-white/[0.06]"
                    style={{ color: c.soft }}
                    aria-label="Open the workspace drawer"
                    title="Workspaces (cmd-backslash)"
                >
                    <PanelLeft className="size-4" />
                    <span className="max-w-[170px] truncate">{org.name} / {workspace.repo}</span>
                    <Kbd>{"⌘"}\</Kbd>
                </button>
                <div className="ml-3 flex min-w-0 flex-1 items-end gap-0.5">
                    {chats.map((item) => {
                        const active = item.id === chat.id;
                        return (
                            <button
                                key={item.id}
                                type="button"
                                onClick={() => selectChat(item.id)}
                                className="flex h-9 min-w-0 items-center gap-2 rounded-t-lg px-3.5 text-[13px] transition-colors hover:text-[#ede6d9]"
                                style={{ background: active ? c.page : undefined, color: active ? c.text : c.mute }}
                            >
                                <FileText className="size-3.5 shrink-0" style={{ color: active ? c.accent : c.faint }} />
                                <span className="max-w-[170px] truncate">{item.title}</span>
                                {item.state !== "idle" ? <StateDot state={item.state} size={6} /> : null}
                            </button>
                        );
                    })}
                    <button type="button" onClick={newChat} className="mb-1.5 ml-1 rounded-md p-1.5 hover:bg-white/[0.06]" style={{ color: c.mute }} aria-label="New chat" title="New chat">
                        <Plus className="size-4" />
                    </button>
                </div>
                <button type="button" onClick={openSearch} className="mb-1.5 flex h-8 w-[236px] items-center gap-2 rounded-md border px-2.5 text-[12.5px] hover:bg-white/[0.04]" style={{ borderColor: c.line, color: c.mute }}>
                    <Search className="size-3.5" />
                    Search in all files
                    <span className="ml-auto">
                        <Kbd>{"⌘⇧"}F</Kbd>
                    </span>
                </button>
            </header>
            <div className="flex min-h-0 flex-1">
                <Outline />
                <main className="flex min-w-0 flex-1 flex-col">{showCode ? <EditorPage /> : <DocumentPage />}</main>
                <Margin />
            </div>
            <TerminalStrip open={termOpen} setOpen={setTermOpen} />
            {drawer ? <WorkspaceDrawer close={closeDrawer} /> : null}
            {searchOpen ? <SearchOverlay /> : null}
        </div>
    );
}
