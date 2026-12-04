"use client";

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
import { highlight, syntaxNames, type Syntax } from "../shared/highlight";
import { Codicon, FileIcon, FolderIcon } from "../shared/icons";
import { useIde, type SideTab } from "../shared/ide-state";
import { CodeView, MatchText, RichText, baseName, compact, dirName, useChatScroll, useDismiss, useSearchInputFocus, type CodeChrome } from "../shared/parts";
import { vs } from "../theme";

// Design 15 docked, on the greys of VS Code's Default Dark Modern (see theme.ts).
// Color is a signal, never decoration: the interface is grey, one warm accent marks an agent that waits
// for you, red marks a failure, and syntax and diff colors live only where code is shown.
// Every panel is fixed in place with square hairlines; the chat box is the only round thing.

const c = {
    bar: vs["sideBar.background"],
    editor: vs["editor.background"],
    line: vs["sideBar.border"],
    text: vs.foreground,
    bright: vs["tab.activeForeground"],
    mute: vs.descriptionForeground,
    faint: vs["editorLineNumber.foreground"],
    selected: vs["list.inactiveSelectionBackground"],
    attention: vs["bastion.attention"],
    error: vs.errorForeground,
    add: vs["editorGutter.addedBackground"],
    del: vs["editorGutter.deletedBackground"],
};

// Hover and focus colors go through CSS variables, so Tailwind classes read them from theme.ts too.
const cssVars = {
    "--hover": vs["list.hoverBackground"],
    "--toolbar-hover": vs["toolbar.hoverBackground"],
    "--text": vs.foreground,
    "--bright": vs["tab.activeForeground"],
    "--primary-hover": vs["bastion.primaryHoverBackground"],
    "--secondary-hover": vs["button.secondaryHoverBackground"],
    "--status-hover": vs["statusBarItem.hoverBackground"],
    "--focus": vs["bastion.focusBorder"],
    "--placeholder": vs["input.placeholderForeground"],
    "--code-bg": vs["textCodeBlock.background"],
    "--match": vs["toolbar.hoverBackground"],
} as React.CSSProperties;

const codeChrome: CodeChrome = {
    gutter: vs["editorLineNumber.foreground"],
    gutterActive: vs["editorLineNumber.activeForeground"],
    lineBorder: vs["editor.lineHighlightBorder"],
    indentGuide: vs["editorIndentGuide.background1"],
    flash: vs["toolbar.hoverBackground"],
    link: vs["textLink.foreground"],
    hoverBg: vs["editorWidget.background"],
    hoverBorder: vs["editorWidget.border"],
    hoverFg: vs["editor.foreground"],
};

const sizes = {
    sidebar: { initial: 264, min: 220, max: 420 },
    right: { initial: 460, min: 340, max: 760 },
    terminal: { initial: 240, min: 120, max: 640 },
};

// Small parts -------------------------------------------------------------------------------

/** A value kept in localStorage, so a dragged panel or a chosen theme survives a reload. */
function useStored<T extends string | number>(key: string, initial: T): [T, (value: T) => void] {
    const [value, setValue] = useState<T>(() => {
        const saved = localStorage.getItem(`testing-ui.${key}`);
        if (saved === null) return initial;
        return (typeof initial === "number" ? Number(saved) || initial : saved) as T;
    });
    useEffect(() => localStorage.setItem(`testing-ui.${key}`, String(value)), [key, value]);
    return [value, setValue];
}

/** The drag handle on a panel edge. It sits over the hairline and shows a lighter line under the pointer. */
function Sash({ axis, value, set, min, max, invert = false, className }: { axis: "x" | "y"; value: number; set: (value: number) => void; min: number; max: number; invert?: boolean; className: string }) {
    const onPointerDown = (event: React.PointerEvent<HTMLDivElement>) => {
        event.preventDefault();
        const target = event.currentTarget;
        const start = axis === "x" ? event.clientX : event.clientY;
        target.setPointerCapture(event.pointerId);
        document.body.style.cursor = axis === "x" ? "col-resize" : "row-resize";
        const move = (moveEvent: PointerEvent) => {
            const delta = (axis === "x" ? moveEvent.clientX : moveEvent.clientY) - start;
            set(Math.round(Math.min(max, Math.max(min, value + (invert ? -delta : delta)))));
        };
        const end = () => {
            document.body.style.cursor = "";
            target.removeEventListener("pointermove", move);
            target.removeEventListener("pointerup", end);
            target.removeEventListener("pointercancel", end);
        };
        target.addEventListener("pointermove", move);
        target.addEventListener("pointerup", end);
        target.addEventListener("pointercancel", end);
    };
    const vertical = axis === "x";
    return (
        <div
            role="separator"
            aria-orientation={vertical ? "vertical" : "horizontal"}
            onPointerDown={onPointerDown}
            className={`group absolute z-30 ${vertical ? "inset-y-0 w-[7px] cursor-col-resize" : "inset-x-0 h-[7px] cursor-row-resize"} ${className}`}
        >
            <div
                className={`absolute opacity-0 transition-opacity duration-100 group-hover:opacity-100 group-hover:delay-300 group-active:opacity-100 ${vertical ? "inset-y-0 left-[3px] w-[2px] -translate-x-1/2" : "inset-x-0 top-[3px] h-[2px] -translate-y-1/2"}`}
                style={{ background: vs["bastion.focusBorder"] }}
            />
        </div>
    );
}

/** What an agent is doing, said as quietly as possible: a grey dot that breathes while it works, a colored one only when it wants you. */
function AgentMark({ state }: { state: AgentState }) {
    const label = agentStateLabels[state];
    if (state === "idle") return null;
    const color = state === "needs-you" ? c.attention : state === "error" ? c.error : state === "working" ? c.faint : c.text;
    return <span className={`inline-block size-[7px] shrink-0 rounded-full ${state === "working" ? "ide-pulse" : ""}`} style={{ background: color }} title={label} aria-label={label} />;
}

function Kbd({ children }: { children: React.ReactNode }) {
    return (
        <kbd
            className="inline-flex h-[17px] min-w-[17px] items-center justify-center rounded-[3px] border px-[3px] font-sans text-[11px]"
            style={{ background: vs["keybindingLabel.background"], borderColor: vs["keybindingLabel.border"], color: c.mute, boxShadow: `inset 0 -1px 0 ${vs["keybindingLabel.bottomBorder"]}` }}
        >
            {children}
        </kbd>
    );
}

/** Line counts. Grey in lists; green and red only where the diff itself is the subject. */
function Diff({ added, removed, colored = false, className = "text-[11px]" }: { added: number | string; removed: number | string; colored?: boolean; className?: string }) {
    return (
        <span className={`shrink-0 whitespace-nowrap font-mono tabular-nums ${className}`} style={{ color: c.faint }}>
            <span style={{ color: colored ? c.add : undefined }}>+{added}</span> <span style={{ color: colored ? c.del : undefined }}>-{removed}</span>
        </span>
    );
}

/** A VS Code action: a 22 pixel icon button, grey until the pointer is on it. */
function Action({ label, icon, onClick }: { label: string; icon: string; onClick?: () => void }) {
    return (
        <button type="button" onClick={onClick} aria-label={label} title={label} className="flex size-[22px] shrink-0 items-center justify-center rounded-[5px] hover:bg-[var(--toolbar-hover)] hover:text-[var(--text)]" style={{ color: c.faint }}>
            <Codicon name={icon} />
        </button>
    );
}

function Button({ children, onClick, kind = "secondary" }: { children: React.ReactNode; onClick?: () => void; kind?: "primary" | "secondary" | "ghost" }) {
    const look = {
        primary: { className: "hover:bg-[var(--primary-hover)]", background: vs["bastion.primaryBackground"], color: vs["bastion.primaryForeground"] },
        secondary: { className: "hover:bg-[var(--secondary-hover)]", background: vs["button.secondaryBackground"], color: vs["button.secondaryForeground"] },
        ghost: { className: "hover:bg-[var(--toolbar-hover)] hover:text-[var(--text)]", background: "transparent", color: c.mute },
    }[kind];
    return (
        <button type="button" onClick={onClick} className={`flex h-[26px] shrink-0 items-center gap-1.5 rounded-[2px] px-[11px] text-[13px] ${look.className}`} style={{ background: look.background, color: look.color, fontWeight: kind === "primary" ? 500 : 400 }}>
            {children}
        </button>
    );
}

function TrafficLights() {
    return (
        <span className="flex shrink-0 items-center gap-2" aria-hidden>
            <span className="size-3 rounded-full bg-[#ff5f57]" />
            <span className="size-3 rounded-full bg-[#febc2e]" />
            <span className="size-3 rounded-full bg-[#28c840]" />
        </span>
    );
}

// Left: workspaces --------------------------------------------------------------------------

function Sidebar({ width, setWidth }: { width: number; setWidth: (value: number) => void }) {
    const { workspace, selectWorkspace } = useIde();
    const [folded, setFolded] = useState<Set<string>>(new Set(["done"]));
    const org = organizations.find((item) => item.id === workspace.org) ?? organizations[0];
    const fold = (id: string) =>
        setFolded((set) => {
            const next = new Set(set);
            if (next.has(id)) next.delete(id);
            else next.add(id);
            return next;
        });

    return (
        <aside className="relative flex shrink-0 flex-col border-r" style={{ width, borderColor: c.line, background: c.bar }} aria-label="Workspaces">
            <div className="flex h-[35px] shrink-0 items-center pl-[13px] pr-2">
                <TrafficLights />
                <span className="ml-auto">
                    <Action label="New workspace (Cmd-N)" icon="add" />
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto pb-3">
                {statusGroups.map((group) => {
                    const rows = workspaces.filter((item) => item.status === group.id);
                    const open = !folded.has(group.id);
                    return (
                        <section key={group.id} className="mt-2 first:mt-1">
                            <button type="button" onClick={() => fold(group.id)} className="group flex h-7 w-full items-center gap-1.5 pl-4 pr-3 text-left text-[12px]" aria-expanded={open}>
                                <span className="group-hover:text-[var(--text)]" style={{ color: c.mute }}>
                                    {group.label}
                                </span>
                                <span className="tabular-nums" style={{ color: c.faint }}>
                                    {rows.length}
                                </span>
                                <Codicon name={open ? "chevron-down" : "chevron-right"} size={14} className="ml-auto opacity-0 group-hover:opacity-100" style={{ color: c.mute }} />
                            </button>
                            {open
                                ? rows.map((row) => {
                                      const selected = row.id === workspace.id;
                                      const speaks = row.agent === "needs-you" || row.agent === "error" || row.agent === "unread";
                                      return (
                                          <button
                                              key={row.id}
                                              type="button"
                                              onClick={() => selectWorkspace(row.id)}
                                              className={`block w-full pl-4 pr-3 text-left ${selected ? "" : "hover:bg-[var(--hover)]"}`}
                                              style={{ background: selected ? c.selected : undefined }}
                                              aria-current={selected}
                                          >
                                              <span className="flex h-[30px] items-center gap-2.5">
                                                  <span className="flex w-3 shrink-0 justify-center">
                                                      <AgentMark state={row.agent} />
                                                  </span>
                                                  <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: selected || speaks ? c.bright : row.agent === "idle" ? c.mute : c.text }}>
                                                      {row.title}
                                                  </span>
                                                  {row.host !== "home" ? (
                                                      <span className="flex shrink-0" style={{ color: c.faint }} title={`Runs on ${hosts[row.host].name}`}>
                                                          <Codicon name="remote" size={12} />
                                                      </span>
                                                  ) : null}
                                                  <Diff added={compact(row.added)} removed={compact(row.removed)} />
                                              </span>
                                              {speaks ? (
                                                  <span className="-mt-1 block truncate pb-2 pl-[22px] text-[12px]" style={{ color: c.mute }}>
                                                      {row.preview}
                                                  </span>
                                              ) : null}
                                          </button>
                                      );
                                  })
                                : null}
                        </section>
                    );
                })}
            </div>
            <div className="flex h-11 shrink-0 items-center gap-2.5 border-t pl-4 pr-2" style={{ borderColor: c.line }}>
                <span className="flex size-[22px] shrink-0 items-center justify-center text-[11px] font-semibold" style={{ background: c.selected, color: c.text }}>
                    {org.initial}
                </span>
                <span className="min-w-0 flex-1 truncate text-[12px]" style={{ color: c.text }}>
                    {org.name}
                </span>
                <span className="text-[11px] tabular-nums" style={{ color: c.faint }} title={`${org.account}, 5-hour window`}>
                    {org.usage}% used
                </span>
                <Action label="Settings" icon="settings-gear" />
            </div>
            <Sash axis="x" value={width} set={setWidth} min={sizes.sidebar.min} max={sizes.sidebar.max} className="-right-[4px]" />
        </aside>
    );
}

// Center: the chat ---------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : call.kind === "edit" ? "Edited" : "Ran";
    return (
        <div className="flex h-[26px] items-center gap-2 text-[13px]">
            <span className="w-[60px] shrink-0" style={{ color: c.faint }}>
                {verb}
            </span>
            {call.kind === "read" || call.kind === "edit" ? (
                <button type="button" onClick={() => openFile(call.path)} className="flex min-w-0 items-center gap-1.5 hover:underline hover:underline-offset-4" style={{ color: c.text }}>
                    <FileIcon calm path={call.path} size={14} />
                    <span className="truncate">{baseName(call.path)}</span>
                </button>
            ) : (
                <span className="truncate font-mono text-[12px]" style={{ color: c.text }}>
                    {call.kind === "search" ? call.query : call.kind === "app" ? call.target : call.command}
                </span>
            )}
            <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: c.faint }}>
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Diff added={call.added} removed={call.removed} className="text-[12px]" /> : null}
                {call.kind === "bash" ? (
                    <span style={{ color: call.ok ? c.faint : c.error }}>
                        {call.result}, {call.seconds}s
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
                className="space-y-2.5 text-[14px] leading-[1.65]"
                codeClassName="rounded-[3px] bg-[var(--code-bg)] px-1 py-px font-mono text-[12px] text-[var(--text)]"
                linkClassName="inline-flex items-baseline gap-1 text-[var(--bright)] underline decoration-white/25 underline-offset-4 hover:decoration-white/70 [&>img]:translate-y-[2px]"
                boldClassName="font-semibold text-[var(--bright)]"
                bulletClassName="text-[#6E7681]"
                listClassName="space-y-1"
                linkIcon={(path) => <FileIcon calm path={path} size={14} />}
            />
        );
    }
    if (block.type === "thinking") {
        return (
            <div className="flex h-[22px] items-center gap-2 text-[13px]" style={{ color: c.faint }}>
                <span className="shrink-0">Thought for {block.seconds}s</span>
                <span className="truncate opacity-80">{block.text}</span>
            </div>
        );
    }
    if (block.type === "tools") {
        const open = openTools.has(id);
        const only = block.calls.length === 1 ? block.calls[0] : null;
        return (
            <div className="border" style={{ borderColor: open ? c.line : "transparent" }}>
                <button type="button" onClick={() => toggleTools(id)} className="group flex h-[26px] w-full items-center gap-1 pl-0.5 pr-2.5 text-left text-[13px] hover:bg-[var(--hover)]" style={{ color: c.faint }} aria-expanded={open}>
                    <Codicon name={open ? "chevron-down" : "chevron-right"} />
                    <span className="group-hover:text-[var(--text)]">{block.summary}</span>
                    {only && only.kind === "bash" ? (
                        <span className="ml-auto flex shrink-0 items-center gap-1 text-[12px]" style={{ color: only.ok ? c.faint : c.error }}>
                            <Codicon name={only.ok ? "check" : "error"} size={14} /> {only.result}
                        </span>
                    ) : null}
                </button>
                {open ? (
                    <div className="border-t px-3 py-1" style={{ borderColor: c.line }}>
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
        <div className="border" style={{ borderColor: pending ? `${c.attention}66` : c.line, background: vs["editorWidget.background"] }}>
            <div className="flex h-9 items-center gap-2 px-3.5 text-[13px]" style={{ color: c.mute }}>
                <Codicon name="terminal" style={{ color: pending ? c.attention : c.faint }} />
                {block.title} on
                <span style={{ color: c.bright }}>{host.name}</span>
            </div>
            <div className="px-3.5 pb-3.5">
                <div className="border px-3 py-2 font-mono text-[12px] leading-[18px]" style={{ borderColor: c.line, background: c.bar, color: c.bright }}>
                    <span style={{ color: c.faint }}>$ </span>
                    {block.command}
                </div>
                {pending ? (
                    <div className="mt-3 flex items-center gap-2">
                        <Button kind="primary" onClick={() => answerApproval("allowed")}>
                            Allow
                        </Button>
                        <Button onClick={() => answerApproval("always")}>Always allow</Button>
                        <Button kind="ghost" onClick={() => answerApproval("denied")}>
                            Deny
                        </Button>
                        <span className="ml-auto flex items-center gap-1.5 text-[12px]" style={{ color: c.faint }}>
                            <Kbd>{"↵"}</Kbd> allow
                        </span>
                    </div>
                ) : (
                    <div className="mt-3 flex items-center gap-1.5 text-[13px]" style={{ color: approval === "denied" ? c.error : c.mute }}>
                        <Codicon name={approval === "denied" ? "error" : "check"} />
                        {approval === "denied" ? "Denied" : approval === "always" ? "Allowed, and always for this command" : "Allowed"}
                    </div>
                )}
            </div>
        </div>
    );
}

function ChatView() {
    const { chat } = useIde();
    const scrollRef = useChatScroll<HTMLDivElement>();
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto">
            <div className="mx-auto max-w-[740px] space-y-8 px-6 pb-10 pt-8">
                {chat.messages.length === 0 ? (
                    <p className="pt-40 text-center text-[13px]" style={{ color: c.faint }}>
                        New chat in {terminalCwd}. Ask for a change.
                    </p>
                ) : null}
                {chat.messages.map((message) =>
                    message.role === "user" ? (
                        <div key={message.id}>
                            <div className="mb-1.5 text-[12px] tabular-nums" style={{ color: c.faint }}>
                                You, {message.time}
                            </div>
                            <div className="border px-3.5 py-2.5" style={{ borderColor: c.line, background: c.bar }}>
                                {message.blocks.map((block, index) =>
                                    block.type === "text" ? (
                                        <RichText key={index} text={block.text} className="text-[14px] leading-[1.6] text-[var(--bright)]" codeClassName="rounded-[3px] bg-[var(--code-bg)] px-1 py-px font-mono text-[12px]" />
                                    ) : null,
                                )}
                            </div>
                        </div>
                    ) : (
                        <div key={message.id} className="space-y-3.5" style={{ color: c.text }}>
                            {message.blocks.map((block, index) => (
                                <Block key={index} block={block} id={`${message.id}-${index}`} />
                            ))}
                            <div className="text-[12px] tabular-nums" style={{ color: c.faint }}>
                                {chat.model}, {message.time}
                                {message.seconds ? `, ${message.seconds}s` : ""}
                            </div>
                        </div>
                    ),
                )}
                {chat.state === "working" ? (
                    <div className="flex items-center gap-2 text-[13px]" style={{ color: c.mute }}>
                        <Codicon name="loading" className="codicon-modifier-spin" size={14} /> Working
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
    const ready = draft.trim().length > 0;
    return (
        <div className="shrink-0 px-6 pb-4 pt-1">
            <div className="mx-auto max-w-[740px] rounded-[10px] border focus-within:border-[var(--focus)]" style={{ borderColor: vs["input.border"], background: vs["editorWidget.background"] }}>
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
                    className="block w-full resize-none bg-transparent px-3.5 pt-3 text-[14px] leading-[21px] outline-none placeholder:text-[var(--placeholder)]"
                    style={{ color: vs["input.foreground"] }}
                />
                <div ref={ref} className="relative flex items-center gap-0.5 px-2 pb-2 pt-1 text-[12px]">
                    <button type="button" onClick={() => setMenu(menu === "model" ? null : "model")} className="flex h-[24px] items-center gap-1 rounded-[5px] pl-1.5 pr-1 hover:bg-[var(--toolbar-hover)]" style={{ color: c.text }} aria-expanded={menu === "model"}>
                        {model.name}
                        <Codicon name="chevron-down" size={12} style={{ color: c.faint }} />
                    </button>
                    <button type="button" onClick={() => setMenu(menu === "effort" ? null : "effort")} className="flex h-[24px] items-center gap-1 rounded-[5px] pl-1.5 pr-1 hover:bg-[var(--toolbar-hover)]" style={{ color: c.mute }} aria-expanded={menu === "effort"}>
                        {effort}
                        <Codicon name="chevron-down" size={12} style={{ color: c.faint }} />
                    </button>
                    <Action label="Attach a file" icon="attach" />
                    <span className="ml-auto mr-1" style={{ color: c.faint }}>
                        Runs on {host.name}
                    </span>
                    <Action label="Dictate" icon="mic" />
                    <button
                        type="button"
                        onClick={send}
                        disabled={!ready}
                        className="ml-1 flex size-[26px] items-center justify-center rounded-full"
                        style={{ background: ready ? vs["bastion.primaryBackground"] : vs["button.secondaryBackground"], color: ready ? vs["bastion.primaryForeground"] : c.faint }}
                        aria-label="Send"
                        title="Send (Enter)"
                    >
                        <Codicon name="arrow-up" />
                    </button>
                    {menu === "model" ? (
                        <Menu className="left-1 w-[340px]">
                            {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                                <div key={agent} className={index > 0 ? "mt-1 border-t pt-1" : ""} style={{ borderColor: c.line }}>
                                    <MenuLabel>{agent}</MenuLabel>
                                    {models
                                        .filter((item) => item.agent === agent)
                                        .map((item) => (
                                            <MenuItem
                                                key={item.id}
                                                selected={item.id === model.id}
                                                onClick={() => {
                                                    setModel(item.id);
                                                    setMenu(null);
                                                }}
                                            >
                                                <span className="shrink-0">{item.name}</span>
                                                <span className="ml-2 truncate text-[12px]" style={{ color: c.faint }}>
                                                    {item.note}
                                                </span>
                                            </MenuItem>
                                        ))}
                                </div>
                            ))}
                        </Menu>
                    ) : null}
                    {menu === "effort" ? (
                        <Menu className="left-[78px] w-[170px]">
                            <MenuLabel>Effort</MenuLabel>
                            {efforts.map((item) => (
                                <MenuItem
                                    key={item}
                                    selected={item === effort}
                                    onClick={() => {
                                        setEffort(item);
                                        setMenu(null);
                                    }}
                                >
                                    {item}
                                </MenuItem>
                            ))}
                        </Menu>
                    ) : null}
                </div>
            </div>
        </div>
    );
}

function Menu({ className, children }: { className: string; children: React.ReactNode }) {
    return (
        <div className={`absolute bottom-[calc(100%+4px)] z-40 border py-1 ${className}`} style={{ background: vs["menu.background"], borderColor: vs["menu.border"], boxShadow: `0 2px 8px ${vs["widget.shadow"]}` }}>
            {children}
        </div>
    );
}

function MenuLabel({ children }: { children: React.ReactNode }) {
    return (
        <div className="px-3 pb-0.5 pt-1 text-[11px]" style={{ color: c.faint }}>
            {children}
        </div>
    );
}

function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
    return (
        <button type="button" onClick={onClick} className="mx-1 flex h-[26px] w-[calc(100%-8px)] items-center pl-1 pr-2 text-left text-[13px] hover:bg-[var(--hover)]" style={{ color: selected ? c.bright : c.text }}>
            <span className="flex w-5 shrink-0 justify-center">{selected ? <Codicon name="check" size={14} /> : null}</span>
            <span className="flex min-w-0 flex-1 items-baseline">{children}</span>
        </button>
    );
}

// Center: a file -----------------------------------------------------------------------------

function Editor({ path, syntax }: { path: string; syntax: Syntax }) {
    const { canGoBack, goBack } = useIde();
    const parts = path.split("/");
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="flex h-[24px] shrink-0 items-center gap-0.5 pl-1.5 pr-3 text-[12px]">
                <button type="button" disabled={!canGoBack} onClick={goBack} className="flex size-[20px] items-center justify-center rounded-[4px] hover:bg-[var(--toolbar-hover)] disabled:opacity-40 disabled:hover:bg-transparent" style={{ color: c.mute }} aria-label="Go back" title="Go back (Ctrl-minus)">
                    <Codicon name="arrow-left" size={14} />
                </button>
                <span className="ml-1 flex min-w-0 items-center gap-0.5" style={{ color: c.faint }}>
                    {parts.map((part, index) => {
                        const last = index === parts.length - 1;
                        return (
                            <span key={index} className="flex shrink-0 items-center gap-0.5">
                                <span style={{ color: last ? c.text : undefined }}>{part}</span>
                                {last ? null : <Codicon name="chevron-right" size={14} />}
                            </span>
                        );
                    })}
                </span>
                <span className="ml-auto flex shrink-0 items-center gap-1.5" style={{ color: c.faint }}>
                    <Kbd>{"⌘"}</Kbd> click a name to go to its definition
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto">
                <CodeView path={path} syntax={syntax} chrome={codeChrome} />
            </div>
        </div>
    );
}

/** A tab: the selected one takes the page color and white text; nothing else marks it. */
function EditorTab({ active, onClick, icon, label, end }: { active: boolean; onClick: () => void; icon: React.ReactNode; label: string; end: React.ReactNode }) {
    return (
        <div className={`group relative -mb-px flex h-[calc(100%+1px)] shrink-0 items-center border-r ${active ? "" : "hover:bg-[var(--hover)]"}`} style={{ borderColor: vs["tab.border"], background: active ? vs["tab.activeBackground"] : vs["tab.inactiveBackground"] }}>
            <button type="button" role="tab" aria-selected={active} onClick={onClick} className="flex h-full items-center gap-1.5 pl-3 pr-1 text-[13px]" style={{ color: active ? c.bright : c.faint }}>
                {icon}
                <span className="max-w-[170px] truncate">{label}</span>
            </button>
            <span className="mr-2 flex size-5 items-center justify-center">{end}</span>
        </div>
    );
}

function CenterTabs() {
    const { chats, chat, selectChat, newChat, center, openFiles, activeFile, openFile, closeFile } = useIde();
    const showingCode = center === "code" && activeFile !== null;
    return (
        <div className="flex h-[35px] shrink-0 items-stretch border-b" style={{ borderColor: vs["editorGroupHeader.tabsBorder"], background: vs["editorGroupHeader.tabsBackground"] }} role="tablist" aria-label="Chats and files">
            <div className="flex min-w-0 flex-1 items-stretch overflow-x-auto [scrollbar-width:none]">
                {chats.map((item) => (
                    <EditorTab key={item.id} active={!showingCode && item.id === chat.id} onClick={() => selectChat(item.id)} icon={<Codicon name="comment" size={14} />} label={item.title} end={<AgentMark state={item.state} />} />
                ))}
                <button type="button" onClick={newChat} className="flex w-[35px] shrink-0 items-center justify-center border-r hover:bg-[var(--hover)] hover:text-[var(--text)]" style={{ borderColor: vs["tab.border"], color: c.faint }} aria-label="New chat" title="New chat">
                    <Codicon name="add" />
                </button>
                {openFiles.map((path) => {
                    const active = showingCode && path === activeFile;
                    return (
                        <EditorTab
                            key={path}
                            active={active}
                            onClick={() => openFile(path)}
                            icon={<FileIcon calm path={path} size={14} />}
                            label={baseName(path)}
                            end={
                                <button
                                    type="button"
                                    onClick={() => closeFile(path)}
                                    className={`flex size-5 items-center justify-center rounded-[4px] hover:bg-[var(--toolbar-hover)] ${active ? "" : "opacity-0 group-hover:opacity-100"}`}
                                    style={{ color: c.mute }}
                                    aria-label={`Close ${baseName(path)}`}
                                >
                                    <Codicon name="close" size={14} />
                                </button>
                            }
                        />
                    );
                })}
            </div>
        </div>
    );
}

// Right: changes, files, checks, search ------------------------------------------------------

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
                            className={`relative flex h-[22px] w-full items-center pr-3 text-left text-[13px] ${active ? "" : "hover:bg-[var(--hover)]"}`}
                            style={{ paddingLeft: 8 + depth * 8, background: active ? c.selected : undefined, color: active ? c.bright : c.text }}
                        >
                            {Array.from({ length: depth }, (_, level) => (
                                <span key={level} className="absolute inset-y-0 w-px opacity-0 transition-opacity group-hover/tree:opacity-100" style={{ left: 16 + level * 8, background: vs["tree.indentGuidesStroke"] }} />
                            ))}
                            <span className="flex w-4 shrink-0 justify-center" style={{ color: c.faint }}>
                                {node.kind === "dir" ? <Codicon name={open ? "chevron-down" : "chevron-right"} /> : null}
                            </span>
                            <span className="mx-1.5 flex">{node.kind === "dir" ? <FolderIcon calm path={node.path} open={open} /> : <FileIcon calm path={node.path} />}</span>
                            <span className="truncate">{node.name}</span>
                            {node.mark ? (
                                <span className="ml-auto pl-2 text-[11px]" style={{ color: c.faint }}>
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

function DiffLineText({ text, path, syntax }: { text: string; path: string; syntax: Syntax }) {
    const tokens = highlight(text, path, syntax)[0] ?? [];
    return (
        <>
            {tokens.map((token, index) => (
                <span key={index} style={{ color: token.color, fontStyle: token.italic ? "italic" : undefined }}>
                    {token.content}
                </span>
            ))}
        </>
    );
}

function ChangesBody({ syntax }: { syntax: Syntax }) {
    const { selectedChange, setSelectedChange, openFile } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 pb-1">
                {changes.map((item) => {
                    const selected = item.path === change.path;
                    return (
                        <button
                            key={item.path}
                            type="button"
                            onClick={() => setSelectedChange(item.path)}
                            className={`flex h-[24px] w-full items-center gap-1.5 pl-4 pr-3 text-left text-[13px] ${selected ? "" : "hover:bg-[var(--hover)]"}`}
                            style={{ background: selected ? c.selected : undefined }}
                        >
                            <FileIcon calm path={item.path} size={14} />
                            <span className="shrink-0" style={{ color: selected ? c.bright : c.text }}>
                                {baseName(item.path)}
                            </span>
                            <span className="min-w-0 truncate text-[12px]" style={{ color: c.faint }}>
                                {dirName(item.path)}
                            </span>
                            <span className="ml-auto">
                                <Diff added={item.added} removed={item.removed} />
                            </span>
                        </button>
                    );
                })}
            </div>
            <div className="flex h-[26px] shrink-0 items-center gap-1.5 border-y pl-4 pr-2 text-[12px]" style={{ borderColor: c.line, color: c.faint }}>
                <span className="min-w-0 truncate">{change.path}</span>
                <Diff added={change.added} removed={change.removed} colored />
                <span className="ml-auto">
                    <Action label="Open file" icon="go-to-file" onClick={() => openFile(change.path)} />
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-auto font-mono text-[12px] leading-[18px]" style={{ background: c.editor }}>
                <div className="min-w-max pb-6">
                    {change.diff.map((line, index) =>
                        line.kind === "hunk" ? (
                            <div key={index} className="whitespace-pre px-3 pb-0.5 pt-2" style={{ color: c.faint }}>
                                {line.text}
                            </div>
                        ) : (
                            <button
                                key={index}
                                type="button"
                                onClick={() => line.newLine && openFile(change.path, line.newLine)}
                                title={line.newLine ? `Open at line ${line.newLine}` : undefined}
                                className="flex w-full whitespace-pre text-left hover:brightness-125"
                                style={{ background: line.kind === "add" ? vs["bastion.diffInserted"] : line.kind === "del" ? vs["bastion.diffRemoved"] : undefined }}
                            >
                                <span className="w-9 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                    {line.oldLine ?? ""}
                                </span>
                                <span className="w-9 shrink-0 select-none pr-2 text-right tabular-nums" style={{ color: c.faint }}>
                                    {line.newLine ?? ""}
                                </span>
                                <span className="w-4 shrink-0 select-none" style={{ color: line.kind === "add" ? c.add : line.kind === "del" ? c.del : c.faint }}>
                                    {line.kind === "add" ? "+" : line.kind === "del" ? "-" : " "}
                                </span>
                                <span className="pr-4">
                                    <DiffLineText text={line.text} path={change.path} syntax={syntax} />
                                </span>
                            </button>
                        ),
                    )}
                </div>
            </div>
        </div>
    );
}

function ChecksBody() {
    return (
        <div>
            {checks.map((check) => (
                <div key={check.name} className="flex h-[28px] items-center gap-2.5 pl-4 pr-3 text-[13px] hover:bg-[var(--hover)]">
                    {check.state === "passed" ? <Codicon name="check" size={14} style={{ color: c.mute }} /> : null}
                    {check.state === "running" ? <Codicon name="loading" size={14} className="codicon-modifier-spin" style={{ color: c.mute }} /> : null}
                    {check.state === "failed" ? <Codicon name="error" size={14} style={{ color: c.error }} /> : null}
                    {check.state === "skipped" ? <Codicon name="circle-slash" size={14} style={{ color: c.faint }} /> : null}
                    <span style={{ color: check.state === "skipped" ? c.faint : check.state === "failed" ? c.error : c.text }}>{check.name}</span>
                    <span className="ml-auto text-[12px] tabular-nums" style={{ color: c.faint }}>
                        {check.state === "skipped" ? "skipped" : check.state === "running" ? `running, ${check.duration}` : check.duration}
                    </span>
                </div>
            ))}
        </div>
    );
}

function SearchBody() {
    const { query, setQuery, results, resultCount, openFile } = useIde();
    const inputRef = useSearchInputFocus();
    return (
        <div className="flex min-h-0 flex-1 flex-col">
            <div className="shrink-0 px-3 pb-1 pt-1">
                <label className="flex h-[28px] items-center gap-2 rounded-[2px] border px-2 focus-within:border-[var(--focus)]" style={{ borderColor: vs["input.border"] }}>
                    <Codicon name="search" size={14} style={{ color: c.faint }} />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent text-[13px] outline-none placeholder:text-[var(--placeholder)]"
                        style={{ color: vs["input.foreground"] }}
                    />
                </label>
                <p className="mt-2 text-[12px]" style={{ color: c.faint }}>
                    {results.length ? `${resultCount} results in ${results.length} files` : query.trim().length < 2 ? "Type two letters or more." : "No results found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto pb-2">
                {results.map((file) => (
                    <div key={file.path} className="mt-1">
                        <div className="flex h-[24px] items-center gap-1.5 pl-3 pr-3 text-[13px]" style={{ color: c.text }}>
                            <FileIcon calm path={file.path} size={14} />
                            <span>{baseName(file.path)}</span>
                            <span className="min-w-0 truncate text-[12px]" style={{ color: c.faint }}>
                                {dirName(file.path)}
                            </span>
                            <span className="ml-auto text-[12px] tabular-nums" style={{ color: c.faint }}>
                                {file.matches.length}
                            </span>
                        </div>
                        {file.matches.map((match) => (
                            <button key={match.line} type="button" onClick={() => openFile(file.path, match.line)} className="flex h-[22px] w-full items-center gap-3 pl-8 pr-3 text-left hover:bg-[var(--hover)]">
                                <span className="w-5 shrink-0 text-right text-[11px] tabular-nums" style={{ color: c.faint }}>
                                    {match.line}
                                </span>
                                <span className="truncate font-mono text-[12px]" style={{ color: c.mute }}>
                                    <MatchText text={match.text} ranges={match.ranges} markClassName="bg-[var(--match)] text-[var(--bright)]" />
                                </span>
                            </button>
                        ))}
                    </div>
                ))}
            </div>
        </div>
    );
}

function Terminal({ height, setHeight, close }: { height: number; setHeight: (value: number) => void; close: () => void }) {
    const { terminalId, setTerminalId } = useIde();
    const terminal = terminals.find((item) => item.id === terminalId) ?? terminals[0];
    const prompt = (
        <>
            <span style={{ color: c.mute }}>{terminalCwd}</span>
            <span style={{ color: c.faint }}> {"❯"} </span>
        </>
    );
    const lineColor = { prompt: c.bright, out: c.text, ok: c.text, err: c.error, dim: c.faint, head: c.bright };
    return (
        <section className="relative flex shrink-0 flex-col border-t" style={{ height, borderColor: vs["panel.border"], background: vs["panel.background"] }} aria-label="Terminal">
            <div className="flex h-[32px] shrink-0 items-stretch gap-1 pl-2 pr-2" role="tablist" aria-label="Terminals">
                {terminals.map((item) => {
                    const active = item.id === terminal.id;
                    return (
                        <button
                            key={item.id}
                            type="button"
                            role="tab"
                            aria-selected={active}
                            onClick={() => setTerminalId(item.id)}
                            className="relative flex items-center gap-1.5 px-2 text-[12px] hover:text-[var(--text)]"
                            style={{ color: active ? c.bright : c.faint }}
                        >
                            {item.title}
                            <span style={{ color: c.faint }}>{hosts[item.host].name}</span>
                            {active ? <span className="absolute inset-x-2 bottom-[4px] h-px" style={{ background: c.text }} /> : null}
                        </button>
                    );
                })}
                <span className="ml-auto flex items-center gap-0.5">
                    <Action label="New terminal" icon="add" />
                    <Action label="Hide terminal (Cmd-J)" icon="close" onClick={close} />
                </span>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-3 font-mono text-[12px] leading-[18px]" style={{ color: vs["terminal.foreground"] }}>
                {terminal.lines.map((line, index) =>
                    line.kind === "prompt" ? (
                        <div key={index} className="mt-1.5 whitespace-pre-wrap break-words first:mt-0">
                            {prompt}
                            <span style={{ color: lineColor.prompt }}>{line.text}</span>
                        </div>
                    ) : (
                        <div key={index} className="min-h-[18px] whitespace-pre-wrap break-words" style={{ color: lineColor[line.kind] }}>
                            {line.text}
                        </div>
                    ),
                )}
                <div className="mt-1.5">
                    {prompt}
                    <span className="ide-caret inline-block h-[14px] w-[7px] translate-y-[3px]" style={{ background: c.text }} />
                </div>
            </div>
            <Sash axis="y" value={height} set={setHeight} min={sizes.terminal.min} max={sizes.terminal.max} invert className="-top-[4px]" />
        </section>
    );
}

function RightPanel({ width, setWidth, syntax, terminalOpen, terminalHeight, setTerminalHeight, closeTerminal }: { width: number; setWidth: (value: number) => void; syntax: Syntax; terminalOpen: boolean; terminalHeight: number; setTerminalHeight: (value: number) => void; closeTerminal: () => void }) {
    const { sideTab, setSideTab, openSearch } = useIde();
    const passed = checks.filter((check) => check.state === "passed").length;
    const tabs: { id: SideTab; label: string; count?: string }[] = [
        { id: "changes", label: "Changes", count: String(changes.length) },
        { id: "files", label: "Files" },
        { id: "checks", label: "Checks", count: `${passed}/${checks.length}` },
        { id: "search", label: "Search" },
    ];
    return (
        <aside className="relative flex shrink-0 flex-col border-l" style={{ width, borderColor: c.line, background: c.bar }} aria-label="Workspace tools">
            <div className="flex h-[35px] shrink-0 items-stretch gap-1 px-2" role="tablist">
                {tabs.map((tab) => {
                    const active = tab.id === sideTab;
                    return (
                        <button
                            key={tab.id}
                            type="button"
                            role="tab"
                            aria-selected={active}
                            onClick={() => (tab.id === "search" ? openSearch() : setSideTab(tab.id))}
                            className="relative flex items-center gap-1.5 px-2 text-[13px] hover:text-[var(--text)]"
                            style={{ color: active ? c.bright : c.faint }}
                        >
                            {tab.label}
                            {tab.count ? (
                                <span className="text-[12px] tabular-nums" style={{ color: c.faint }}>
                                    {tab.count}
                                </span>
                            ) : null}
                            {active ? <span className="absolute inset-x-2 bottom-[6px] h-px" style={{ background: c.text }} /> : null}
                        </button>
                    );
                })}
            </div>
            <div className="group/tree flex min-h-0 flex-1 flex-col overflow-y-auto">
                {sideTab === "changes" ? <ChangesBody syntax={syntax} /> : null}
                {sideTab === "files" ? (
                    <div className="pb-2">
                        <Tree nodes={fileTree} depth={0} />
                    </div>
                ) : null}
                {sideTab === "checks" ? <ChecksBody /> : null}
                {sideTab === "search" ? <SearchBody /> : null}
            </div>
            {terminalOpen ? <Terminal height={terminalHeight} setHeight={setTerminalHeight} close={closeTerminal} /> : null}
            <Sash axis="x" value={width} set={setWidth} min={sizes.right.min} max={sizes.right.max} invert className="-left-[4px]" />
        </aside>
    );
}

// The window ---------------------------------------------------------------------------------

function StatusItem({ children, onClick, title }: { children: React.ReactNode; onClick?: () => void; title?: string }) {
    return (
        <button type="button" onClick={onClick} title={title} className="flex h-full items-center gap-1 px-[6px] hover:bg-[var(--status-hover)] hover:text-[var(--text)]">
            {children}
        </button>
    );
}

export default function DarkModern() {
    const { workspace, center, activeFile, model, effort, searchFocusKey } = useIde();
    const [sidebarWidth, setSidebarWidth] = useStored("sidebar", sizes.sidebar.initial);
    const [rightWidth, setRightWidth] = useStored("right", sizes.right.initial);
    const [terminalHeight, setTerminalHeight] = useStored("terminal", sizes.terminal.initial);
    const [syntax, setSyntax] = useStored<Syntax>("syntax", "dark-modern");
    const [sidebarOpen, setSidebarOpen] = useState(true);
    const [rightOpen, setRightOpen] = useState(true);
    const [terminalOpen, setTerminalOpen] = useState(true);
    const host = hosts[workspace.host];
    const file = center === "code" ? activeFile : null;
    const passed = checks.filter((check) => check.state === "passed").length;
    const showTerminal = rightOpen && terminalOpen;

    // Cmd-shift-F shows the search tab, so the right panel has to be there.
    useEffect(() => {
        if (searchFocusKey > 0) setRightOpen(true);
    }, [searchFocusKey]);

    const toggleTerminal = () => {
        if (showTerminal) setTerminalOpen(false);
        else {
            setRightOpen(true);
            setTerminalOpen(true);
        }
    };

    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if (!(event.metaKey || event.ctrlKey) || event.shiftKey) return;
            if (event.code === "KeyB" && event.altKey) setRightOpen((open) => !open);
            else if (event.code === "KeyB") setSidebarOpen((open) => !open);
            else if (event.code === "KeyJ") {
                setRightOpen(true);
                setTerminalOpen((open) => !open);
            } else return;
            event.preventDefault();
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, []);

    return (
        <div className="flex h-[100dvh] min-w-[1180px] flex-col overflow-hidden font-sans text-[13px]" style={{ ...cssVars, background: c.bar, color: c.text }}>
            <div className="flex min-h-0 flex-1">
                {sidebarOpen ? <Sidebar width={sidebarWidth} setWidth={setSidebarWidth} /> : null}
                <main className="flex min-w-0 flex-1 flex-col" style={{ background: c.editor }}>
                    <header className="flex h-[35px] shrink-0 items-center gap-3 pl-4 pr-2" style={{ background: vs["titleBar.activeBackground"] }}>
                        {sidebarOpen ? null : <TrafficLights />}
                        <span className={`truncate text-[13px] ${sidebarOpen ? "" : "ml-2"}`} style={{ color: c.bright }}>
                            {workspace.title}
                        </span>
                        <span className="flex min-w-0 items-center gap-1 text-[12px]" style={{ color: c.faint }}>
                            <Codicon name="git-branch" size={14} />
                            <span className="truncate">{workspace.branch}</span>
                        </span>
                        <span className="ml-auto flex shrink-0 items-center gap-3">
                            <Diff added={compact(workspace.added)} removed={compact(workspace.removed)} className="text-[12px]" />
                            <Button>
                                <Codicon name="git-pull-request" size={14} />
                                {workspace.pr ? `PR #${workspace.pr}` : "Create PR"}
                            </Button>
                            <span className="flex items-center">
                                <Action label="Toggle workspaces (Cmd-B)" icon={sidebarOpen ? "layout-sidebar-left" : "layout-sidebar-left-off"} onClick={() => setSidebarOpen(!sidebarOpen)} />
                                <Action label="Toggle terminal (Cmd-J)" icon={showTerminal ? "layout-panel" : "layout-panel-off"} onClick={toggleTerminal} />
                                <Action label="Toggle the right panel (Cmd-Alt-B)" icon={rightOpen ? "layout-sidebar-right" : "layout-sidebar-right-off"} onClick={() => setRightOpen(!rightOpen)} />
                            </span>
                        </span>
                    </header>
                    <CenterTabs />
                    {file ? (
                        <Editor path={file} syntax={syntax} />
                    ) : (
                        <>
                            <ChatView />
                            <Composer />
                        </>
                    )}
                </main>
                {rightOpen ? (
                    <RightPanel width={rightWidth} setWidth={setRightWidth} syntax={syntax} terminalOpen={terminalOpen} terminalHeight={terminalHeight} setTerminalHeight={setTerminalHeight} closeTerminal={() => setTerminalOpen(false)} />
                ) : null}
            </div>
            <footer className="flex h-[22px] shrink-0 items-stretch border-t px-1 text-[12px]" style={{ borderColor: vs["statusBar.border"], background: vs["statusBar.background"], color: c.faint }}>
                <StatusItem title="The machine this workspace runs on">
                    <Codicon name="remote" size={14} /> {host.name}
                </StatusItem>
                <StatusItem title="Branch">
                    <Codicon name="git-branch" size={14} /> {workspace.branch}
                </StatusItem>
                <StatusItem title="Checks">
                    <Codicon name="check" size={14} /> {passed} of {checks.length}
                </StatusItem>
                <span className="ml-auto flex items-stretch">
                    {file ? (
                        <>
                            <StatusItem>Spaces: 4</StatusItem>
                            <StatusItem>UTF-8</StatusItem>
                            <StatusItem>{languageOf(file)}</StatusItem>
                        </>
                    ) : (
                        <StatusItem title="Model">
                            {model.name}, {effort}
                        </StatusItem>
                    )}
                    <StatusItem title="Syntax colors: click to switch" onClick={() => setSyntax(syntax === "dark-modern" ? "github-dark-default" : "dark-modern")}>
                        <Codicon name="symbol-color" size={14} /> {syntaxNames[syntax]}
                    </StatusItem>
                </span>
            </footer>
        </div>
    );
}
