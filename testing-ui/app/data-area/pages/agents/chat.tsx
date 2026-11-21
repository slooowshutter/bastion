"use client";

// The chat of the workspace, drawn exactly as v11 draws it: the tabs of its group, the messages, the tool groups, the
// warm card that waits for the owner, and the composer. Two things are new here: the tags of 12.4 (in the composer and
// in a sent message), and the card of a read-only query (question 4 of 12.11), the same warm object as v11's command card.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowUp, Check, ChevronDown, ChevronRight, Mic, Paperclip, X } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { efforts, hosts, models } from "../../../shared/data";
import { useIde } from "../../../shared/ide-state";
import { RichText, baseName, useDismiss } from "../../../shared/parts";
import { useLook } from "../../../variants/v11-palette";
import { AgentTagChip, Source, TagMark, ease, floatShadow, g, mono, stroke } from "../../kit";
import { capWords, chatModel, chatTitles, queryAsks, scriptOf, vendorWords, type Answer, type ApprovalId, type Block, type ChatId, type Message, type QueryAsk, type ToolCall } from "./logic";
import { useStore } from "./store";

// v11's chat text and composer share one column: the width of the panel, up to a line that still reads well.
const column = "mx-auto w-full max-w-[1080px] px-7";
const warmMute = "#CDB9A3";

/** v11's working sign: a small arc that turns slowly, still when the owner asked for less motion. */
function Working({ label }: { label: string }) {
    return <span role="img" aria-label={label} title={label} className="size-[10px] shrink-0 animate-spin rounded-full border-[1.5px] [animation-duration:1.6s] motion-reduce:animate-none" style={{ borderColor: "rgba(169,168,164,0.28)", borderTopColor: g.soft }} />;
}

// Tabs of the chat's group ---------------------------------------------------------------------------------------------

/** The two chats of the workspace as v11's dock tabs: the one in front on a pressed chip, an apricot dot where an agent waits. */
export function ChatTabs({ className = "" }: { className?: string }) {
    const { chat, setChat, answers, working } = useStore();
    return (
        <div role="tablist" aria-label="Chats" className={`flex h-11 shrink-0 items-center gap-px px-2 ${className}`}>
            {(Object.keys(chatTitles) as ChatId[]).map((id) => {
                const on = id === chat;
                const waits = Object.values(queryAsks).some((ask) => ask.chat === id && answers[ask.id] === "pending" && isAsked(ask.id, answers));
                return (
                    <button
                        key={id}
                        type="button"
                        role="tab"
                        aria-selected={on}
                        onClick={() => setChat(id)}
                        className={`flex h-7 min-w-0 items-center gap-2 rounded-lg px-2.5 text-[13px] transition-colors duration-150 ${on ? "" : "hover:bg-[var(--tint)] hover:text-[var(--text)]"}`}
                        style={{ background: on ? g.press : undefined, color: on ? g.text : g.soft }}
                    >
                        <span className="truncate">{chatTitles[id]}</span>
                        {working[id] ? <Working label="Working" /> : waits ? <span role="img" aria-label="Needs you" title="Needs you" className="size-[7px] shrink-0 rounded-full" style={{ background: g.apricot, boxShadow: "0 0 0 3px rgba(242,166,90,0.16)" }} /> : null}
                    </button>
                );
            })}
        </div>
    );
}

/** A query card shows only once the agent reached it: the Production one waits for the Local one. */
function isAsked(id: ApprovalId, answers: Record<ApprovalId, Answer>) {
    return id !== "production" || answers.local === "allowed" || answers.local === "always";
}

// Messages --------------------------------------------------------------------------------------------------------------

function ToolLine({ call }: { call: ToolCall }) {
    const { openFile } = useIde();
    const verb = call.kind === "read" ? "Read" : call.kind === "search" ? "Searched" : "Queried";
    return (
        <div className="flex h-7 items-center gap-3 text-[13px]">
            <span className="w-[58px] shrink-0" style={{ color: g.mute }}>
                {verb}
            </span>
            {call.kind === "read" ? (
                <button type="button" onClick={() => openFile(call.path)} title={`Open ${call.path}`} className="min-w-0 truncate rounded-sm underline decoration-transparent underline-offset-4 transition-colors duration-150 hover:decoration-white/40" style={{ color: g.text }}>
                    {baseName(call.path)}
                </button>
            ) : (
                <span className={`min-w-0 truncate ${mono} text-[12px]`} style={{ color: g.text }}>
                    {call.kind === "search" ? call.query : call.sql}
                </span>
            )}
            <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                {call.kind === "read" ? `lines ${call.lines}` : call.kind === "search" ? `${call.hits} hits` : call.result}
            </span>
        </div>
    );
}

function ToolGroup({ block }: { block: Extract<Block, { type: "tools" }> }) {
    const [open, setOpen] = useState(false);
    const reduce = useReducedMotion();
    const only = block.calls.length === 1 ? block.calls[0] : null;
    return (
        <div>
            <button
                type="button"
                onClick={() => setOpen(!open)}
                aria-expanded={open}
                className="group -mx-2 flex h-7 w-[calc(100%+16px)] items-center gap-2 rounded-lg px-2 text-left text-[13px] text-[var(--soft)] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]"
            >
                <ChevronRight size={14} strokeWidth={stroke} className={`shrink-0 transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ color: g.mute }} />
                <span className="min-w-0 truncate">{block.summary}</span>
                {only && only.kind === "query" ? (
                    <span className="ml-auto flex shrink-0 items-center gap-1.5 text-[12.5px]" style={{ color: g.mute }}>
                        <Check size={13} strokeWidth={2} style={{ color: g.green }} />
                        {only.result}
                    </span>
                ) : null}
            </button>
            <AnimatePresence initial={false}>
                {open ? (
                    <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: reduce ? 0 : 0.16, ease }} className="overflow-hidden">
                        <div className="mt-1 rounded-[10px] px-3 py-1" style={{ background: "rgba(255,255,255,0.03)" }}>
                            {block.calls.map((call, index) => (
                                <ToolLine key={index} call={call} />
                            ))}
                        </div>
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </div>
    );
}

const resultWords = (ask: QueryAsk, answer: Answer) =>
    answer === "denied" ? "Denied" : answer === "always" ? `Always allowed on ${ask.connection.name}` : `Allowed on ${ask.connection.name}`;

/**
 * The card of a read-only query: what it runs, where (the connection and its tag), how many rows come back, and for a
 * warehouse what it costs. The same warm object as v11's command card; it cools to one quiet line once answered.
 * Production never offers "Always allow": it asks each time, and says where the result goes.
 */
export function QueryCard({ ask }: { ask: QueryAsk }) {
    const { answers, answer } = useStore();
    const state = answers[ask.id];
    const production = ask.connection.tag === "production";
    if (state !== "pending") {
        const denied = state === "denied";
        return (
            <div className="flex max-w-[720px] items-center gap-4 rounded-[10px] px-3 py-2" style={{ background: "rgba(255,255,255,0.03)" }} data-ask={ask.id} data-answer={state}>
                <code className={`min-w-0 flex-1 truncate ${mono} text-[12.5px]`} style={{ color: g.soft }}>
                    {ask.sql.replace(/\s+/g, " ")}
                </code>
                <span className="flex shrink-0 items-center gap-1.5 text-[13px]" style={{ color: g.soft }}>
                    {denied ? <X size={14} strokeWidth={2} style={{ color: g.red }} /> : <Check size={14} strokeWidth={2} style={{ color: g.green }} />}
                    {resultWords(ask, state)}
                </span>
            </div>
        );
    }
    const rows = ask.rows === 1 ? "1 row" : `${ask.rows} rows`;
    return (
        <div
            role="group"
            aria-label={`Read-only query on ${ask.connection.name}`}
            data-ask={ask.id}
            data-answer="pending"
            className="max-w-[720px] rounded-[12px] p-3.5"
            style={{
                background: "linear-gradient(180deg, rgba(242,166,90,0.105), rgba(242,166,90,0.06))",
                boxShadow: "inset 0 0 0 1px rgba(242,166,90,0.2), 0 20px 44px -24px rgba(242,166,90,0.32)",
            }}
        >
            <div className="flex flex-wrap items-center gap-x-2.5 gap-y-1 text-[13.5px]">
                <span className="size-[7px] shrink-0 rounded-full" style={{ background: g.apricot, boxShadow: "0 0 0 3px rgba(242,166,90,0.18)" }} />
                <span className="font-medium" style={{ color: g.text }}>
                    Run a read-only query
                </span>
                <span style={{ color: warmMute }}>on {ask.connection.name}</span>
                <TagMark tag={ask.connection.tag} size="sm" />
            </div>
            <pre className={`mt-2.5 overflow-x-auto whitespace-pre rounded-[8px] px-3 py-2 ${mono} text-[12.5px] leading-5 [scrollbar-width:thin]`} style={{ background: "rgba(18,17,15,0.5)", color: g.text }}>
                {ask.sql}
            </pre>
            {ask.cost ? (
                // What a warehouse run costs is the one fact that decides: it gets its own line (12.8.1).
                <p className="mt-2.5 text-[13px]" style={{ color: warmMute }}>
                    <span className="font-medium" style={{ color: g.text }}>
                        {ask.cost.charAt(0).toUpperCase() + ask.cost.slice(1)}
                    </span>
                    , {capWords}
                </p>
            ) : null}
            <div className={`${ask.cost ? "mt-1" : "mt-2.5"} flex flex-wrap items-baseline gap-x-4 gap-y-1 text-[12.5px]`} style={{ color: warmMute }}>
                <span style={{ color: g.text }}>{rows}</span>
                <span>As {ask.runsAs}, read only</span>
                <Source connection={ask.connection} className="text-[11.5px]" />
            </div>
            {production ? (
                <p className="mt-2 text-[12.5px] leading-[1.5]" style={{ color: "#F1A79F" }}>
                    {vendorWords} Production asks each time.
                </p>
            ) : null}
            <div className="mt-3 flex items-center gap-2">
                <button type="button" onClick={() => answer(ask.id, "allowed")} className="h-[30px] rounded-[8px] px-3.5 text-[13px] font-medium transition-colors duration-150 hover:bg-white" style={{ background: g.text, color: g.ink }}>
                    Allow
                </button>
                {production ? null : (
                    <button type="button" onClick={() => answer(ask.id, "always")} className="h-[30px] rounded-[8px] bg-white/[0.08] px-3 text-[13px] transition-colors duration-150 hover:bg-white/[0.13]" style={{ color: g.text }}>
                        Always allow
                    </button>
                )}
                <button type="button" onClick={() => answer(ask.id, "denied")} className="ml-auto h-[30px] rounded-[8px] px-3 text-[13px] text-[#CDB9A3] transition-colors duration-150 hover:bg-white/[0.07] hover:text-[var(--text)]">
                    Deny
                </button>
            </div>
        </div>
    );
}

function AgentBlock({ block }: { block: Block }) {
    const look = useLook();
    if (block.type === "text")
        return (
            <RichText
                text={block.text}
                className="space-y-2.5 text-[length:var(--chat-size)] leading-[1.6]"
                codeClassName={`whitespace-nowrap rounded-[5px] bg-white/[0.07] px-[5px] py-[2px] ${mono} text-[0.87em]`}
                linkClassName="cursor-pointer rounded-sm font-medium underline decoration-white/25 decoration-1 underline-offset-4 transition-colors duration-150 hover:decoration-white/70"
                boldClassName="font-medium"
                bulletClassName="text-[var(--faint)]"
                listClassName="space-y-1.5"
            />
        );
    if (block.type === "thinking") {
        if (!look.thinking) return null;
        return (
            <p className="text-[length:calc(var(--chat-size)-0.5px)] leading-[1.55]" style={{ color: g.mute }}>
                <span style={{ color: g.soft }}>Thought for {block.seconds}s.</span> {block.text}
            </p>
        );
    }
    if (block.type === "tools") return <ToolGroup block={block} />;
    return <QueryCard ask={queryAsks[block.id]} />;
}

const worked = (seconds: number) => (seconds < 60 ? `${seconds}s` : `${Math.round(seconds / 60)}m`);

function ChatMessage({ message }: { message: Message }) {
    const { times } = useLook();
    if (message.role === "user") {
        const text = message.blocks.find((block) => block.type === "text");
        return (
            <div className="flex flex-col items-end" data-message="user">
                <div className="max-w-[80%] rounded-[14px] px-3.5 py-2" style={{ background: g.raised }}>
                    {message.tags?.length ? (
                        // The chips sit a little to the left, so their icons line up with the text under them.
                        <div className={`-ml-1.5 flex flex-wrap gap-1.5 ${text ? "pb-1.5 pt-0.5" : "py-0.5"}`} aria-label="Sent with this message">
                            {message.tags.map((tag) => (
                                <AgentTagChip key={tag.label} tag={tag} />
                            ))}
                        </div>
                    ) : null}
                    {text && text.type === "text" ? <RichText text={text.text} className="text-[length:var(--chat-size)] leading-[1.55]" codeClassName={`whitespace-nowrap rounded-[5px] bg-white/[0.08] px-[5px] py-[2px] ${mono} text-[0.87em]`} /> : null}
                </div>
                {times ? (
                    <span className="mt-1 pr-1 text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                        {message.time}
                    </span>
                ) : null}
            </div>
        );
    }
    return (
        <div className="space-y-3">
            {message.blocks.map((block, index) => (
                <AgentBlock key={index} block={block} />
            ))}
            {times ? (
                <p className="text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                    {chatModel} at {message.time}
                    {message.seconds ? `, worked for ${worked(message.seconds)}` : ""}
                </p>
            ) : null}
        </div>
    );
}

/** The messages of the chat in front, newest at the bottom, fading at both edges as v11's do. */
export function ChatThread({ className = "" }: { className?: string }) {
    const { chat, answers, sent, working } = useStore();
    const messages = [...scriptOf(chat, answers), ...sent[chat]];
    const scrollRef = useRef<HTMLDivElement>(null);
    const fade = "linear-gradient(to bottom, transparent, #000 20px, #000 calc(100% - 20px), transparent)";
    useEffect(() => {
        const element = scrollRef.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [chat, messages.length]);
    return (
        <div ref={scrollRef} className={`min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin] ${className}`} style={{ maskImage: fade, WebkitMaskImage: fade }}>
            <div className={`${column} flex min-h-full flex-col justify-end pb-6 pt-5`}>
                <div className="space-y-6">
                    {messages.map((message) => (
                        <ChatMessage key={message.id} message={message} />
                    ))}
                    {working[chat] ? (
                        <div className="flex items-center gap-2.5 text-[13px]" style={{ color: g.soft }} role="status">
                            <Working label="Working" />
                            {chatModel} is working
                        </div>
                    ) : null}
                </div>
            </div>
        </div>
    );
}

// The composer -------------------------------------------------------------------------------------------------------------

function PickerMenu({ open, left, className, children }: { open: boolean; left: number; className: string; children: React.ReactNode }) {
    const reduce = useReducedMotion();
    return (
        <AnimatePresence>
            {open ? (
                <motion.div
                    role="menu"
                    initial={{ opacity: 0, y: reduce ? 0 : 4, scale: reduce ? 1 : 0.98 }}
                    animate={{ opacity: 1, y: 0, scale: 1 }}
                    exit={{ opacity: 0, transition: { duration: reduce ? 0 : 0.1 } }}
                    transition={{ duration: reduce ? 0 : 0.14, ease }}
                    className={`absolute bottom-[calc(100%+8px)] z-40 origin-bottom-left rounded-[12px] p-1.5 ${className}`}
                    style={{ left, background: g.menu, boxShadow: floatShadow }}
                >
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

function PickerItem({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
    return (
        <button type="button" role="menuitemradio" aria-checked={selected} onClick={onClick} className="flex h-8 w-full items-center gap-2.5 rounded-lg px-2.5 text-left text-[13px] transition-colors duration-100 hover:bg-white/[0.06]" style={{ color: g.text }}>
            {children}
            {selected ? <Check size={14} strokeWidth={stroke} className="ml-auto shrink-0" /> : null}
        </button>
    );
}

function SmallIconButton({ label, children }: { label: string; children: React.ReactNode }) {
    return (
        <button type="button" aria-label={label} title={label} className="flex size-7 shrink-0 items-center justify-center rounded-lg text-[var(--mute)] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]">
            {children}
        </button>
    );
}

/** v11's message box, with the tags the Data tab put in it (12.4). Backspace in an empty box removes the last tag. */
export function Composer({ className = "" }: { className?: string }) {
    const { chat, composer, removeTag, send } = useStore();
    const { model, setModel, effort, setEffort, workspace } = useIde();
    const { sendWithCmd } = useLook();
    const reduce = useReducedMotion();
    const [draft, setDraft] = useState("");
    const [menu, setMenu] = useState<"model" | "effort" | null>(null);
    const [menuLeft, setMenuLeft] = useState(0);
    const ref = useDismiss<HTMLDivElement>(menu !== null, () => setMenu(null));
    const ready = draft.trim().length > 0 || composer.length > 0;
    const submit = () => {
        if (!ready) return;
        send(chat, draft);
        setDraft("");
    };
    const toggle = (name: "model" | "effort", button: HTMLButtonElement) => {
        setMenuLeft(button.offsetLeft - 8);
        setMenu(menu === name ? null : name);
    };
    const picker = "flex h-7 items-center gap-1 rounded-lg pl-2 pr-1.5 text-[12.5px] transition-colors duration-150 hover:bg-white/[0.06] hover:text-[var(--text)] aria-expanded:bg-white/[0.06] aria-expanded:text-[var(--text)]";
    return (
        <div className={`${column} shrink-0 pb-4 ${className}`}>
            <div
                ref={ref}
                data-composer
                className="relative rounded-[14px] shadow-[0_0_0_1px_rgba(255,255,255,0.05),0_20px_40px_-28px_rgba(8,8,6,0.9)] transition-shadow duration-150 focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.16),0_20px_40px_-28px_rgba(8,8,6,0.9)]"
                style={{ background: g.raised }}
            >
                {composer.length ? (
                    <div className="flex flex-wrap gap-1.5 px-3 pt-3" aria-label="Tags in the message">
                        <AnimatePresence initial={false}>
                            {composer.map((tag) => (
                                <motion.span key={tag.label} layout={!reduce} initial={reduce ? false : { opacity: 0, scale: 0.92 }} animate={{ opacity: 1, scale: 1 }} exit={{ opacity: 0, scale: 0.92, transition: { duration: 0.1 } }} transition={{ duration: 0.16, ease }} className="inline-flex max-w-full">
                                    <AgentTagChip tag={tag} onRemove={() => removeTag(tag.label)} />
                                </motion.span>
                            ))}
                        </AnimatePresence>
                    </div>
                ) : null}
                <textarea
                    value={draft}
                    onChange={(event) => setDraft(event.target.value)}
                    onKeyDown={(event) => {
                        if (event.key === "Enter" && !event.shiftKey && (!sendWithCmd || event.metaKey || event.ctrlKey)) {
                            event.preventDefault();
                            submit();
                        }
                        // As the code tag of 11.3: Backspace removes a tag as one block.
                        if (event.key === "Backspace" && draft === "" && composer.length) {
                            event.preventDefault();
                            removeTag(composer[composer.length - 1].label);
                        }
                    }}
                    rows={2}
                    placeholder="Ask for a change"
                    aria-label="Message"
                    className="block w-full resize-none bg-transparent px-3.5 pt-3 text-[13.5px] leading-[21px] outline-none placeholder:text-[var(--mute)]"
                    style={{ color: g.text }}
                />
                <div className="flex items-center gap-0.5 px-1.5 pb-1.5 pt-1">
                    <button type="button" data-shot="model" onClick={(event) => toggle("model", event.currentTarget)} aria-expanded={menu === "model"} aria-haspopup="menu" className={picker} style={{ color: menu === "model" ? undefined : g.text }}>
                        {model.name}
                        <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} />
                    </button>
                    <button type="button" onClick={(event) => toggle("effort", event.currentTarget)} aria-expanded={menu === "effort"} aria-haspopup="menu" aria-label={`Effort: ${effort}`} className={`${picker} text-[var(--soft)]`}>
                        {effort}
                        <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} />
                    </button>
                    <SmallIconButton label="Attach a file">
                        <Paperclip size={14} strokeWidth={stroke} />
                    </SmallIconButton>
                    <span className="ml-auto mr-1.5 truncate text-[12px]" style={{ color: g.mute }}>
                        Runs on {hosts[workspace.host].name}
                    </span>
                    <SmallIconButton label="Dictate">
                        <Mic size={14} strokeWidth={stroke} />
                    </SmallIconButton>
                    <button
                        type="button"
                        onClick={submit}
                        disabled={!ready}
                        aria-label="Send"
                        title="Send (Enter)"
                        className="ml-1 flex size-7 shrink-0 items-center justify-center rounded-full transition-colors duration-150"
                        style={{ background: ready ? g.text : "rgba(255,255,255,0.07)", color: ready ? g.ink : g.mute }}
                    >
                        <ArrowUp size={15} strokeWidth={2} />
                    </button>
                    <PickerMenu open={menu === "model"} left={menuLeft} className="w-[348px]">
                        {(["Claude Code", "OpenCode"] as const).map((agent, index) => (
                            <div key={agent} className={index > 0 ? "mt-1.5" : ""}>
                                <div className="px-2.5 pb-1 pt-1.5 text-[12px]" style={{ color: g.mute }}>
                                    {agent}
                                </div>
                                {models
                                    .filter((item) => item.agent === agent)
                                    .map((item) => (
                                        <PickerItem
                                            key={item.id}
                                            selected={item.id === model.id}
                                            onClick={() => {
                                                setModel(item.id);
                                                setMenu(null);
                                            }}
                                        >
                                            <span className="shrink-0">{item.name}</span>
                                            <span className="min-w-0 truncate text-[12px]" style={{ color: g.mute }}>
                                                {item.note}
                                            </span>
                                        </PickerItem>
                                    ))}
                            </div>
                        ))}
                    </PickerMenu>
                    <PickerMenu open={menu === "effort"} left={menuLeft} className="w-[176px]">
                        <div className="px-2.5 pb-1 pt-1.5 text-[12px]" style={{ color: g.mute }}>
                            Effort
                        </div>
                        {efforts.map((item) => (
                            <PickerItem
                                key={item}
                                selected={item === effort}
                                onClick={() => {
                                    setEffort(item);
                                    setMenu(null);
                                }}
                            >
                                {item}
                            </PickerItem>
                        ))}
                    </PickerMenu>
                </div>
            </div>
        </div>
    );
}

/** The whole chat panel: its tabs, its messages, its composer. */
export function ChatPanel({ className = "", tabs = true, children }: { className?: string; tabs?: boolean; children?: React.ReactNode }) {
    return (
        <section aria-label="Chat" className={`flex min-h-0 min-w-0 flex-col ${className}`}>
            {tabs ? <ChatTabs /> : null}
            <ChatThread />
            {children}
            <Composer />
        </section>
    );
}
