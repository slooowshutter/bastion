"use client";

// The chat of a workspace, in the Notion layout: one reading column, centered, read like a Notion page. The agent's
// words are prose with Notion's red inline code and file links; its thought and its tool calls fold under Notion's small
// triangle; an approval is the one orange callout, with the theme's accent on Allow. The owner's messages are a soft
// bubble on the right, and the message box is Notion AI's box at the foot of the column. No page header, no title, no
// properties. Same state and actions as the Classic chat (ChatPanel in variants/v11-graphite-dock.tsx).

import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode, type RefObject } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowUp, BookOpen, Check, ChevronDown, FileSearch, FileText, FlaskConical, Mic, Monitor, Paperclip, PencilLine, Plug, Search, SquareTerminal, X, type LucideIcon } from "lucide-react";
import { Avatar, type AvatarSize } from "@/components/ui/avatar";
import { efforts, hosts, models, type Chat, type ChatBlock, type ChatMessage, type ToolCall } from "../shared/data";
import { useIde } from "../shared/ide-state";
import { AppCallSource, BrandMark, ProjectToolsButton } from "../shared/project-tools";
import { ArtifactCard } from "../shared/artifacts";
import { FileIcon } from "../shared/icons";
import { RichText, baseName, useDismiss } from "../shared/parts";
import { AgentTagChip, clearAgentTags, removeAgentTag, useAgentTags } from "../data-area/kit";
import { useThemeLook } from "../variants/theme-explorer";
import { useLook } from "../variants/v11-palette";
import { Button, Callout, Caret, Fold, ease, mono, n, stroke, tones } from "./notion";

// The reading column: about 760 px of text, centered, with room at its sides in a narrow tab.
const column = "mx-auto w-full max-w-[840px] px-[clamp(20px,4.5cqw,40px)]";
// The owner's chat text size (Settings, Appearance), one step up: the Notion layout reads at 14.5 px where Classic reads at 13.5.
const body = "text-[length:calc(var(--chat-size)+1px)] leading-[1.6]";
// Toggles, tool lines and the composer's own controls sit a step under the prose.
const quiet = "text-[length:var(--chat-size)]";
const fade = "linear-gradient(to bottom, transparent, #000 20px, #000 calc(100% - 20px), transparent)";
const popover = `0 0 0 1px ${n.line}, 0 3px 6px rgba(0,0,0,0.2), 0 9px 24px rgba(0,0,0,0.4)`;

// The shimmer of the line that says the agent is working. It rests when motion is reduced.
// Toggles in a row sit close together, as in Notion; a toggle keeps the usual room before and after prose.
const css = `
@keyframes nchat-shimmer { from { background-position: 150% 0; } to { background-position: -50% 0; } }
.nchat-shimmer { background: linear-gradient(90deg, var(--theme-soft) 35%, var(--theme-text) 50%, var(--theme-soft) 65%); background-size: 220% 100%; -webkit-background-clip: text; background-clip: text; color: transparent; animation: nchat-shimmer 2.2s linear infinite; }
@media (prefers-reduced-motion: reduce) { .nchat-shimmer { animation: none; background: none; color: var(--theme-soft); } }
.nchat-toggle:has(> button[aria-expanded="false"]):has(+ .nchat-toggle) { margin-block-end: 2px; }
`;

/** The color of text on the accent, as the primary Button of notion.tsx picks it: white on a deep accent, the window's color on a light one. */
function useOnAccent() {
    const { colors } = useThemeLook();
    return useMemo(() => {
        const hex = colors.accent.replace("#", "");
        const [r, g, b] = [0, 2, 4].map((at) => parseInt(hex.slice(at, at + 2), 16) / 255).map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
        return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.32 ? colors.window : "#ffffff";
    }, [colors.accent, colors.window]);
}

function IconButton({ label, onClick, children }: { label: string; onClick?: () => void; children: ReactNode }) {
    return (
        <button type="button" aria-label={label} title={label} onClick={onClick} className="flex size-7 shrink-0 items-center justify-center rounded-[6px] transition-colors duration-100 hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)]" style={{ color: n.soft }}>
            {children}
        </button>
    );
}

/** The agent's face: affectUI's pixel mark, made from the chat's id, in the theme's accent. It twinkles while the agent works. */
function AgentFace({ seed, working = false, size = 20 }: { seed: string; working?: boolean; size?: AvatarSize }) {
    const tile = { "--ui-avt-tile": n.raised, "--ui-avt-tile-low": "var(--theme-sheet)", "--ui-avt-edge": n.line } as React.CSSProperties;
    return <Avatar kind="agent" size={size} seed={seed} working={working} color={n.accent} style={tile} data-demo="agent-face" />;
}

// Prose ------------------------------------------------------------------------------------------------------------

/** The agent's words, and the owner's: Notion's red inline code, and file links with their icon that open the editor. */
function Prose({ text, className = "" }: { text: string; className?: string }) {
    return (
        <div style={{ "--nchat-code": tones.red.dot } as React.CSSProperties}>
            <RichText
                text={text}
                className={`space-y-2 ${body} ${className}`}
                codeClassName={`whitespace-nowrap rounded-[4px] bg-[color-mix(in_srgb,var(--theme-soft)_15%,transparent)] px-[0.38em] py-[0.12em] ${mono} text-[0.85em] text-[var(--nchat-code)]`}
                linkClassName="mx-px cursor-pointer rounded-[3px] font-medium underline decoration-[color-mix(in_srgb,var(--theme-text)_28%,transparent)] decoration-1 underline-offset-[4px] transition-colors duration-100 hover:bg-[var(--theme-tint)] hover:decoration-[color-mix(in_srgb,var(--theme-text)_70%,transparent)]"
                linkIcon={(path) => (
                    <span className="mr-[3px] inline-block h-[15px] align-[-2px] [&>img]:block">
                        <FileIcon path={path} size={15} />
                    </span>
                )}
                boldClassName="font-semibold"
                bulletClassName="w-3 shrink-0 text-center"
                listClassName="space-y-1"
            />
        </div>
    );
}

// Toggles: the thought and the tool calls ---------------------------------------------------------------------------

/** Notion's toggle: one line with the small triangle, and what it holds opens in place, in line with its words. */
function Toggle({ id, open, tools = false, label, after, children }: { id: string; open: boolean; tools?: boolean; label: ReactNode; after?: ReactNode; children: ReactNode }) {
    const { toggleTools } = useIde();
    return (
        <div className="nchat-toggle">
            <button
                type="button"
                onClick={() => toggleTools(id)}
                aria-expanded={open}
                data-demo={tools ? "tool-group" : undefined}
                data-tools={tools ? id : undefined}
                className={`-ml-1.5 flex min-h-[30px] w-[calc(100%+12px)] min-w-0 items-center gap-1.5 rounded-[6px] pr-1.5 text-left ${quiet} transition-colors duration-100 hover:bg-[var(--theme-tint)]`}
            >
                <Caret open={open} />
                {label}
                {after}
            </button>
            <Fold open={open}>
                <div className="pb-1 pl-5 pt-0.5">{children}</div>
            </Fold>
        </div>
    );
}

function Counts({ added, removed }: { added: number; removed: number }) {
    return (
        <span className="whitespace-nowrap tabular-nums">
            <span style={{ color: tones.green.dot }}>+{added.toLocaleString("en-US")}</span>
            <span className="ml-1.5" style={{ color: tones.red.dot }}>
                {"−"}
                {removed.toLocaleString("en-US")}
            </span>
        </span>
    );
}

const toolLook: Record<ToolCall["kind"], { icon: LucideIcon; verb: string }> = {
    read: { icon: FileText, verb: "Read" },
    search: { icon: Search, verb: "Searched" },
    edit: { icon: PencilLine, verb: "Edited" },
    bash: { icon: SquareTerminal, verb: "Ran" },
    app: { icon: Plug, verb: "Used" },
};

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const { icon: Icon, verb } = toolLook[call.kind];
    return (
        <div className={`flex h-[30px] items-center gap-2.5 ${quiet}`}>
            {call.kind === "app" ? <BrandMark id={call.tool} size={15} bare /> : <Icon size={15} strokeWidth={stroke} className="shrink-0" style={{ color: n.faint }} aria-hidden />}
            <span className="w-[62px] shrink-0" style={{ color: n.soft }}>
                {call.kind === "app" ? call.verb : verb}
            </span>
            {call.kind === "app" ? (
                <span className="min-w-0 truncate" style={{ color: n.text }}>
                    {call.target}
                </span>
            ) : call.kind === "read" || call.kind === "edit" ? (
                <button
                    type="button"
                    onClick={() => openFile(call.path)}
                    title={`Open ${call.path}`}
                    className="-mx-1 flex min-w-0 items-center gap-1.5 rounded-[4px] px-1 underline decoration-[color-mix(in_srgb,var(--theme-text)_22%,transparent)] underline-offset-[3px] transition-colors duration-100 hover:bg-[var(--theme-tint)] hover:decoration-[color-mix(in_srgb,var(--theme-text)_60%,transparent)]"
                    style={{ color: n.text }}
                >
                    <FileIcon path={call.path} size={14} />
                    <span className="truncate">{baseName(call.path)}</span>
                </button>
            ) : (
                <code className={`min-w-0 truncate ${mono} text-[12.5px]`} style={{ color: n.text }}>
                    {call.kind === "search" ? call.query : call.command}
                </code>
            )}
            <span className="ml-auto shrink-0 pl-3 text-[12.5px] tabular-nums" style={{ color: n.faint }}>
                {call.kind === "app" ? <AppCallSource call={call} /> : null}
                {call.kind === "read" ? `lines ${call.lines}` : null}
                {call.kind === "search" ? `${call.hits} hits` : null}
                {call.kind === "edit" ? <Counts added={call.added} removed={call.removed} /> : null}
                {call.kind === "bash" ? (
                    <span style={{ color: call.ok ? undefined : tones.red.dot }}>
                        {call.result}, {call.seconds}s
                    </span>
                ) : null}
            </span>
        </div>
    );
}

function ToolGroup({ block, id }: { block: Extract<ChatBlock, { type: "tools" }>; id: string }) {
    const { openTools } = useIde();
    const { toolsOpen } = useLook();
    // With "Open tool groups" on, a click folds a group instead of opening it.
    const open = openTools.has(id) !== toolsOpen;
    const only = block.calls.length === 1 ? block.calls[0] : null;
    return (
        <Toggle
            id={id}
            open={open}
            tools
            label={
                <span className="min-w-0 truncate" style={{ color: n.soft }}>
                    {block.summary}
                </span>
            }
            after={
                only && only.kind === "bash" ? (
                    <span className="ml-auto flex shrink-0 items-center gap-1.5 pl-3 text-[12.5px]" style={{ color: only.ok ? n.soft : tones.red.dot }}>
                        {only.ok ? <Check size={14} strokeWidth={2.25} style={{ color: tones.green.dot }} aria-hidden /> : <X size={14} strokeWidth={2.25} aria-hidden />}
                        {only.result}
                    </span>
                ) : null
            }
        >
            {block.calls.map((call, index) => (
                <ToolLine key={index} call={call} />
            ))}
        </Toggle>
    );
}

/** The thought, folded: its length, then its first words until it opens. */
function Thought({ block, id }: { block: Extract<ChatBlock, { type: "thinking" }>; id: string }) {
    const { openTools } = useIde();
    const open = openTools.has(id);
    return (
        <Toggle
            id={id}
            open={open}
            label={
                <span className="shrink-0" style={{ color: n.soft }}>
                    Thought for {block.seconds}s
                </span>
            }
            after={
                open ? null : (
                    <span className="min-w-0 truncate" style={{ color: n.faint }}>
                        {block.text}
                    </span>
                )
            }
        >
            <p className={`${quiet} leading-[1.6]`} style={{ color: n.soft }}>
                {block.text}
            </p>
        </Toggle>
    );
}

// The approval -----------------------------------------------------------------------------------------------------

/** The one warm thing on screen while the agent waits. Once answered, it cools down to one quiet line. */
function Approval({ block }: { block: Extract<ChatBlock, { type: "approval" }> }) {
    const { approval, answerApproval } = useIde();
    const host = hosts[block.host];
    if (approval !== "pending") {
        const denied = approval === "denied";
        return (
            <div data-demo="approval" className={`-ml-1.5 flex min-h-[30px] min-w-0 items-center gap-1.5 ${quiet}`}>
                <span className="flex size-5 shrink-0 items-center justify-center" aria-hidden>
                    {denied ? <X size={15} strokeWidth={2.25} style={{ color: tones.red.dot }} /> : <Check size={15} strokeWidth={2.25} style={{ color: tones.green.dot }} />}
                </span>
                <span className="shrink-0" style={{ color: n.soft }}>
                    {denied ? "Denied" : approval === "always" ? `Always allowed on ${host.name}` : `Allowed on ${host.name}`}
                </span>
                <code className={`ml-2 min-w-0 truncate ${mono} text-[12.5px]`} style={{ color: n.faint }}>
                    {block.command}
                </code>
            </div>
        );
    }
    return (
        <div data-demo="approval">
            <Callout
                tone="orange"
                icon={<SquareTerminal size={18} strokeWidth={stroke} />}
                actions={
                    <>
                        <Button tone="primary" data-demo="allow" onClick={() => answerApproval("allowed")}>
                            Allow
                        </Button>
                        <Button data-demo="always-allow" onClick={() => answerApproval("always")}>
                            Always allow
                        </Button>
                        <Button tone="ghost" className="ml-auto" onClick={() => answerApproval("denied")}>
                            Deny
                        </Button>
                    </>
                }
            >
                <p>
                    <span className="font-medium">{block.title}</span>
                    <span style={{ color: n.soft }}> on {host.name}</span>
                </p>
                <p className={`mt-2 rounded-[6px] px-3 py-2 ${mono} text-[12.5px] leading-[19px] [overflow-wrap:anywhere]`} style={{ background: "rgba(0,0,0,0.22)", color: n.text }}>
                    <span className="select-none" style={{ color: tones.orange.dot }}>
                        ${" "}
                    </span>
                    {block.command}
                </p>
            </Callout>
        </div>
    );
}

// Messages ---------------------------------------------------------------------------------------------------------

function Block({ block, id }: { block: ChatBlock; id: string }) {
    const { thinking } = useLook();
    if (block.type === "text") return <Prose text={block.text} />;
    if (block.type === "thinking") return thinking ? <Thought block={block} id={id} /> : null;
    if (block.type === "tools") return <ToolGroup block={block} id={id} />;
    return <Approval block={block} />;
}

function worked(seconds: number) {
    if (seconds < 60) return `${seconds}s`;
    if (seconds < 3600) return `${Math.round(seconds / 60)}m`;
    return `${Math.floor(seconds / 3600)}h ${Math.round((seconds % 3600) / 60)}m`;
}

function Message({ message, model, face }: { message: ChatMessage; model: string; face: string }) {
    const { times } = useLook();
    if (message.role === "user") {
        return (
            <div className="flex flex-col items-end">
                <div className="max-w-[min(84%,600px)] rounded-[16px] px-3.5 py-2" style={{ background: n.press }}>
                    {message.blocks.map((block, index) => (block.type === "text" ? <Prose key={index} text={block.text} className="!leading-[1.55]" /> : null))}
                </div>
                {times ? (
                    <span className="mt-1 pr-1.5 text-[12px] tabular-nums" style={{ color: n.faint }}>
                        {message.time}
                    </span>
                ) : null}
            </div>
        );
    }
    // The onboarding tour reads this structure: the blocks, then the time line as the last paragraph (onboarding/tour/stage.tsx).
    return (
        <div className="space-y-3">
            {message.blocks.map((block, index) => (
                <Block key={index} block={block} id={`${message.id}-${index}`} />
            ))}
            {message.artifacts?.map((id) => <ArtifactCard key={id} id={id} />)}
            {times ? (
                <p className="flex items-center gap-2 pt-0.5 text-[12.5px] tabular-nums" style={{ color: n.faint }}>
                    <AgentFace seed={face} />
                    {model} at {message.time}
                    {message.seconds ? `, worked for ${worked(message.seconds)}` : ""}
                </p>
            ) : null}
        </div>
    );
}

const starters: { icon: LucideIcon; label: string; text: string }[] = [
    { icon: FileSearch, label: "Review the changes", text: "Review the diff before I open the PR. Only real bugs." },
    { icon: FlaskConical, label: "Run the tests", text: "Run the tests and tell me what fails." },
    { icon: BookOpen, label: "Explain this branch", text: "Explain what this branch changes, in a few lines." },
];

/** A new chat: a kind question, where it runs, and three ways to start that fill the box. */
function EmptyChat({ chat, start }: { chat: Chat; start: (text: string) => void }) {
    const { workspace } = useIde();
    return (
        <div className="flex flex-1 flex-col justify-center pb-[6vh]">
            <AgentFace seed={chat.id} size={32} />
            <p className="mt-4 text-[22px] font-semibold tracking-[-0.015em]" style={{ color: n.text }}>
                What should we change?
            </p>
            <p className="mt-1 text-[14.5px]" style={{ color: n.soft }}>
                A new chat in {workspace.title}. It runs on {hosts[workspace.host].name}.
            </p>
            <div className="mt-5">
                {starters.map((item) => (
                    <button
                        key={item.label}
                        type="button"
                        onClick={() => start(item.text)}
                        className="-mx-2 flex h-9 w-[calc(100%+16px)] items-center gap-2.5 rounded-[6px] px-2 text-left text-[14.5px] transition-colors duration-100 hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)]"
                        style={{ color: n.soft }}
                    >
                        <item.icon size={17} strokeWidth={stroke} className="shrink-0" aria-hidden />
                        {item.label}
                    </button>
                ))}
            </div>
        </div>
    );
}

function Conversation({ chat, start }: { chat: Chat; start: (text: string) => void }) {
    const scrollRef = useRef<HTMLDivElement>(null);
    // A chat shows its newest message, and the line that says the agent is at work.
    useEffect(() => {
        const element = scrollRef.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [chat.id, chat.messages.length, chat.state]);
    return (
        <div ref={scrollRef} className="min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]" style={{ maskImage: fade, WebkitMaskImage: fade }}>
            <div className={`${column} flex min-h-full flex-col pb-8 pt-8`}>
                {chat.messages.length === 0 ? <EmptyChat chat={chat} start={start} /> : null}
                <div className="space-y-6">
                    {chat.messages.map((message) => (
                        <Message key={message.id} message={message} model={chat.model} face={chat.id} />
                    ))}
                    {chat.state === "working" ? (
                        <div className={`flex items-center gap-2.5 ${quiet}`} role="status">
                            <AgentFace seed={chat.id} working />
                            <span className="nchat-shimmer">{chat.model} is working</span>
                        </div>
                    ) : null}
                </div>
            </div>
        </div>
    );
}

// The composer: Notion AI's box, at the foot of the column ----------------------------------------------------------

function Menu({ open, left, width, children }: { open: boolean; left: number; width: number; children: ReactNode }) {
    const reduce = useReducedMotion();
    return (
        <AnimatePresence>
            {open ? (
                <motion.div
                    role="menu"
                    initial={{ opacity: 0, y: reduce ? 0 : 4 }}
                    animate={{ opacity: 1, y: 0 }}
                    exit={{ opacity: 0, transition: { duration: reduce ? 0 : 0.1 } }}
                    transition={{ duration: reduce ? 0 : 0.14, ease }}
                    className="absolute bottom-[calc(100%+6px)] z-40 rounded-[10px] p-1"
                    style={{ left, width, background: n.raised, boxShadow: popover }}
                >
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

function MenuLabel({ children }: { children: ReactNode }) {
    return (
        <div className="px-2 pb-1 pt-2 text-[12px] font-medium first:pt-1.5" style={{ color: n.soft }}>
            {children}
        </div>
    );
}

function MenuItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: ReactNode }) {
    return (
        <button type="button" role="menuitemradio" aria-checked={selected} onClick={onClick} className="flex min-h-8 w-full items-center gap-2.5 rounded-[6px] px-2 py-1 text-left text-[14px] transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: n.text }}>
            {children}
            <span className="ml-auto flex w-4 shrink-0 justify-center">{selected ? <Check size={15} strokeWidth={2} aria-hidden /> : null}</span>
        </button>
    );
}

/** The message box of one chat. Each chat keeps its own unsent text, so two chats can sit side by side. */
function Composer({ chat, draft, setDraft, input }: { chat: Chat; draft: string; setDraft: (text: string) => void; input: RefObject<HTMLTextAreaElement | null> }) {
    const { sendTo, model, setModel, effort, setEffort, workspace } = useIde();
    const { sendWithCmd } = useLook();
    const tags = useAgentTags();
    const onAccent = useOnAccent();
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const [menuLeft, setMenuLeft] = useState(0);
    const close = useCallback(() => setMenu(null), []);
    const ref = useDismiss<HTMLDivElement>(menu !== null, close);
    const ready = draft.trim().length > 0 || tags.length > 0;
    const agents = [...new Set(models.map((item) => item.agent))];

    // The box grows with the text, up to about eight lines.
    useLayoutEffect(() => {
        const element = input.current;
        if (!element) return;
        element.style.height = "0px";
        element.style.height = `${Math.min(element.scrollHeight, 216)}px`;
    }, [draft, input]);

    const send = () => {
        if (!ready) return;
        // The tags from the Data tab go with the message, as their labels (12.4).
        sendTo(chat.id, [tags.map((tag) => `\`${tag.label}\``).join(" "), draft.trim()].filter(Boolean).join("\n"));
        setDraft("");
        clearAgentTags();
    };
    // A menu opens above the box, its words in line with the words of its button.
    const toggle = (name: "model" | "effort", button: HTMLButtonElement) => {
        setMenuLeft(button.offsetLeft - 4);
        setMenu(menu === name ? null : name);
    };
    const picker = (open: boolean) => `flex h-7 shrink-0 items-center gap-1 rounded-[6px] pl-2 pr-1.5 text-[13px] transition-colors duration-100 hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)] ${open ? "bg-[var(--theme-press)]" : ""}`;

    return (
        <div className={`${column} shrink-0 pb-4`}>
            <div
                ref={ref}
                className="relative rounded-[12px] transition-shadow duration-150 [box-shadow:0_0_0_1px_var(--theme-line),0_10px_28px_-14px_rgba(0,0,0,0.55)] focus-within:[box-shadow:0_0_0_1px_color-mix(in_srgb,var(--theme-text)_24%,transparent),0_10px_28px_-14px_rgba(0,0,0,0.55)]"
                style={{ background: n.raised }}
            >
                {tags.length ? (
                    <div className="flex flex-wrap gap-1.5 px-3 pt-3">
                        {tags.map((tag) => (
                            <AgentTagChip key={tag.label} tag={tag} onRemove={() => removeAgentTag(tag.label)} />
                        ))}
                    </div>
                ) : null}
                <textarea
                    ref={input}
                    value={draft}
                    rows={1}
                    onChange={(event) => setDraft(event.target.value)}
                    onKeyDown={(event) => {
                        // Return sends, or ⌘ Return when the owner chose it (Chat: Send with); the other Return is a new line.
                        if (event.key === "Enter" && !event.shiftKey && !event.nativeEvent.isComposing && (!sendWithCmd || event.metaKey || event.ctrlKey)) {
                            event.preventDefault();
                            send();
                        }
                    }}
                    placeholder="Ask for a change"
                    aria-label="Message"
                    className={`block w-full resize-none bg-transparent px-3.5 pb-1 pt-3 ${body} outline-none placeholder:text-[var(--theme-faint)]`}
                    style={{ color: n.text }}
                />
                <div className="flex items-center gap-0.5 px-2 pb-2 pt-1">
                    <IconButton label="Attach a file">
                        <Paperclip size={16} strokeWidth={stroke} />
                    </IconButton>
                    <button type="button" data-shot="model" onClick={(event) => toggle("model", event.currentTarget)} aria-expanded={menu === "model"} aria-haspopup="menu" className={picker(menu === "model")} style={{ color: n.text }}>
                        {model.name}
                        <ChevronDown size={14} strokeWidth={stroke} style={{ color: n.faint }} aria-hidden />
                    </button>
                    <button type="button" onClick={(event) => toggle("effort", event.currentTarget)} aria-expanded={menu === "effort"} aria-haspopup="menu" aria-label={`Effort: ${effort}`} className={picker(menu === "effort")} style={{ color: menu === "effort" ? n.text : n.soft }}>
                        {effort}
                        <ChevronDown size={14} strokeWidth={stroke} style={{ color: n.faint }} aria-hidden />
                    </button>
                    <ProjectToolsButton repo={workspace.repo} size="notion" />
                    <span className="ml-auto mr-1.5 hidden min-w-0 items-center gap-1.5 truncate text-[12.5px] @[520px]:flex" style={{ color: n.faint }}>
                        <Monitor size={13} strokeWidth={stroke} className="shrink-0" aria-hidden />
                        <span className="truncate">Runs on {hosts[workspace.host].name}</span>
                    </span>
                    <span className="ml-auto @[520px]:ml-0">
                        <IconButton label="Dictate">
                            <Mic size={16} strokeWidth={stroke} />
                        </IconButton>
                    </span>
                    <button
                        type="button"
                        onClick={send}
                        disabled={!ready}
                        aria-label="Send"
                        title={sendWithCmd ? "Send (⌘ Return)" : "Send (Return)"}
                        className="ml-1 flex size-7 shrink-0 items-center justify-center rounded-full transition-[background-color,filter] duration-150 enabled:hover:brightness-110"
                        style={{ background: ready ? n.accent : n.press, color: ready ? onAccent : n.faint }}
                    >
                        <ArrowUp size={16} strokeWidth={2.25} />
                    </button>
                    <Menu open={menu === "model"} left={menuLeft} width={348}>
                        {agents.map((agent) => (
                            <div key={agent}>
                                <MenuLabel>{agent}</MenuLabel>
                                {models
                                    .filter((item) => item.agent === agent)
                                    .map((item) => (
                                        <MenuItem
                                            key={item.id}
                                            selected={item.id === model.id}
                                            onClick={() => {
                                                setModel(item.id);
                                                close();
                                            }}
                                        >
                                            <span className="shrink-0">{item.name}</span>
                                            <span className="min-w-0 truncate text-[12.5px]" style={{ color: n.soft }}>
                                                {item.note}
                                            </span>
                                        </MenuItem>
                                    ))}
                            </div>
                        ))}
                    </Menu>
                    <Menu open={menu === "effort"} left={menuLeft} width={200}>
                        <MenuLabel>Effort</MenuLabel>
                        {efforts.map((item) => (
                            <MenuItem
                                key={item}
                                selected={item === effort}
                                onClick={() => {
                                    setEffort(item);
                                    close();
                                }}
                            >
                                {item}
                            </MenuItem>
                        ))}
                    </Menu>
                </div>
            </div>
        </div>
    );
}

// The panel --------------------------------------------------------------------------------------------------------

export function NotionChatPanel({ params }: { params: { id?: string }; fallback: ReactNode }) {
    const { chats } = useIde();
    const chat = chats.find((item) => item.id === params.id);
    const [draft, setDraft] = useState("");
    const input = useRef<HTMLTextAreaElement>(null);
    if (!chat) return null;
    // A way to start fills the box and puts the cursor at its end, so it can be changed before it is sent.
    const start = (text: string) => {
        setDraft(text);
        requestAnimationFrame(() => {
            const element = input.current;
            if (!element) return;
            element.focus();
            element.setSelectionRange(text.length, text.length);
        });
    };
    return (
        <div className="@container flex h-full flex-col" style={{ color: n.text }}>
            <style href="notion-chat" precedence="default">
                {css}
            </style>
            <Conversation chat={chat} start={start} />
            <Composer chat={chat} draft={draft} setDraft={setDraft} input={input} />
        </div>
    );
}
