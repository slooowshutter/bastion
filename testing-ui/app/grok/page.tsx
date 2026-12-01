"use client";

// Grok Bot, mirrored in Bastion's Graphite look (TODO 29). Everything on this page is read from Grok Bot's
// accessibility tree about once a second, and every click here is a click in Grok Bot, through `agent-desktop`.
// Nothing is kept here: an open panel, a switch or a menu is open or on because it is in Grok Bot.

import { Fragment, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import {
    ArrowDownLeft,
    ArrowUp,
    ArrowUpRight,
    AudioLines,
    Box,
    ChevronDown,
    ChevronRight,
    FileText,
    Image as ImageIcon,
    Mic,
    MonitorUp,
    PanelRight,
    Plus,
    Search,
    Square,
    X,
} from "lucide-react";
import type { Block, Bot, Control, DetailRow, Entry, Grok, GrokError, Run, Section, Target } from "./map";

const p = {
    window: "#161615",
    sheet: "#1E1E1D",
    raised: "#272726",
    menu: "#2A2A29",
    line: "rgba(255,255,255,0.07)",
    tint: "rgba(255,255,255,0.045)",
    press: "rgba(255,255,255,0.075)",
    text: "#EDECEA",
    soft: "#A9A8A4",
    mute: "#908F89",
    faint: "#63625E",
    ink: "#1A1A19",
    apricot: "#F2A65A",
    green: "#7BC58F",
    red: "#E5857B",
};

const cssVars = {
    "--tint": p.tint,
    "--press": p.press,
    "--text": p.text,
    "--soft": p.soft,
    "--mute": p.mute,
    "--focus": "rgba(237,236,234,0.6)",
    "--sb-thumb": "rgba(255,255,255,0.1)",
} as React.CSSProperties;

const stroke = 1.6;
const fadeRight = "linear-gradient(to right, #000 calc(100% - 28px), transparent)";
const hover = "transition-colors duration-150 hover:bg-[var(--tint)] active:bg-[var(--press)]";
const focusRing = "outline-none focus-visible:ring-2 focus-visible:ring-[var(--focus)]";

// Reading and acting ---------------------------------------------------------------------------

type Op = "click" | "toggle" | "expand" | "collapse" | "type" | "clear" | "send" | "show" | "older";
type Result = { ok: boolean; code?: string; message?: string; added?: number };

async function post(op: Op, target?: Target, text?: string): Promise<Result> {
    try {
        const res = await fetch("/api/grok", {
            method: "POST",
            headers: { "content-type": "application/json" },
            body: JSON.stringify({ op, ref: target?.ref, role: target?.role, name: target?.name, text }),
        });
        return (await res.json()) as Result;
    } catch {
        return { ok: false, code: "OFFLINE", message: "The mirror server does not answer." };
    }
}

/** Reads Grok Bot again and again: every 1.2 s while this page is visible, every 6 s when it is not. `wake` reads at once. */
function useGrok() {
    const [grok, setGrok] = useState<Grok | null>(null);
    const [error, setError] = useState<GrokError | null>(null);
    const wakeRef = useRef<() => void>(() => undefined);

    useEffect(() => {
        let alive = true;
        let busy = false;
        let again = false;
        let timer: ReturnType<typeof setTimeout> | undefined;
        const tick = async () => {
            if (busy) {
                again = true;
                return;
            }
            busy = true;
            clearTimeout(timer);
            try {
                const res = await fetch("/api/grok", { cache: "no-store" });
                const body = (await res.json()) as Grok | GrokError;
                if (!alive) return;
                if (body.ok) {
                    setGrok(body);
                    setError(null);
                } else setError(body);
            } catch {
                if (alive) setError({ ok: false, code: "OFFLINE", message: "The mirror server does not answer." });
            }
            busy = false;
            if (!alive) return;
            if (again) {
                again = false;
                void tick();
            } else timer = setTimeout(tick, document.visibilityState === "visible" ? 1200 : 6000);
        };
        wakeRef.current = () => void tick();
        const onVisible = () => document.visibilityState === "visible" && void tick();
        document.addEventListener("visibilitychange", onVisible);
        void tick();
        return () => {
            alive = false;
            clearTimeout(timer);
            document.removeEventListener("visibilitychange", onVisible);
        };
    }, []);

    const wake = useCallback(() => wakeRef.current(), []);
    return { grok, error, wake };
}

/** The age of the last read, refreshed four times a second. */
function useAge(at: number | undefined) {
    const [now, setNow] = useState(() => Date.now());
    useEffect(() => {
        const id = setInterval(() => setNow(Date.now()), 250);
        return () => clearInterval(id);
    }, []);
    return at ? Math.max(0, now - at) : Infinity;
}

// Small parts ---------------------------------------------------------------------------------

const tones = ["#8FA6C8", "#C9A27E", "#94BF98", "#C79BB5", "#BDB07A", "#86BAB6", "#D09A8A", "#A49BD0"];
function tone(name: string) {
    let hash = 0;
    for (const ch of name) hash = (hash * 31 + ch.charCodeAt(0)) >>> 0;
    return tones[hash % tones.length];
}

function Avatar({ name, size = 28 }: { name: string; size?: number }) {
    const color = tone(name);
    const letter = (name.match(/[A-Za-z0-9]/)?.[0] ?? "?").toUpperCase();
    return (
        <span
            aria-hidden
            className="grid shrink-0 place-items-center rounded-full font-rounded font-semibold"
            style={{ width: size, height: size, fontSize: size * 0.42, color, background: `color-mix(in srgb, ${color} 16%, transparent)` }}
        >
            {letter}
        </span>
    );
}

function IconButton({ label, onClick, active, disabled, children }: { label: string; onClick: () => void; active?: boolean; disabled?: boolean; children: React.ReactNode }) {
    return (
        <button
            type="button"
            aria-label={label}
            title={label}
            disabled={disabled}
            onClick={onClick}
            className={`grid size-8 shrink-0 place-items-center rounded-lg ${hover} ${focusRing} disabled:opacity-40`}
            style={{ color: active ? p.text : p.mute, background: active ? p.press : undefined }}
        >
            {children}
        </button>
    );
}

/** A button that needs a second click within 3 s, for anything that logs out, installs or hides Grok Bot's window. */
function useArm() {
    const [armed, setArmed] = useState<string | null>(null);
    useEffect(() => {
        if (!armed) return;
        const id = setTimeout(() => setArmed(null), 3000);
        return () => clearTimeout(id);
    }, [armed]);
    return {
        armed,
        guard: (key: string, risky: boolean, run: () => void) => {
            if (!risky || armed === key) {
                setArmed(null);
                run();
            } else setArmed(key);
        },
    };
}

function Toggle({ on, label, onClick }: { on: boolean; label: string; onClick: () => void }) {
    return (
        <button
            type="button"
            role="switch"
            aria-checked={on}
            aria-label={label}
            onClick={onClick}
            className={`relative h-[22px] w-[38px] shrink-0 rounded-full transition-colors duration-200 ${focusRing}`}
            style={{ background: on ? p.green : "rgba(255,255,255,0.14)" }}
        >
            <span
                className="absolute top-[3px] size-4 rounded-full transition-[left] duration-200"
                style={{ left: on ? 19 : 3, background: on ? p.ink : p.soft, boxShadow: "0 1px 2px rgba(10,10,9,0.4)" }}
            />
        </button>
    );
}

/** One line of text that fades out at its end, only when it is cut. */
function Fade({ children, className = "", style }: { children: React.ReactNode; className?: string; style?: React.CSSProperties }) {
    const ref = useRef<HTMLSpanElement>(null);
    const [cut, setCut] = useState(false);
    useLayoutEffect(() => {
        const el = ref.current;
        if (!el) return;
        const check = () => setCut(el.scrollWidth > el.clientWidth + 1);
        check();
        const observer = new ResizeObserver(check);
        observer.observe(el);
        return () => observer.disconnect();
    }, [children]);
    return (
        <span ref={ref} className={`min-w-0 overflow-hidden whitespace-nowrap ${className}`} style={{ ...style, maskImage: cut ? fadeRight : undefined }}>
            {children}
        </span>
    );
}

// The sidebar ---------------------------------------------------------------------------------

function BotRow({ bot, opening, onOpen }: { bot: Bot; opening: boolean; onOpen: () => void }) {
    const current = bot.open || opening;
    return (
        <button
            type="button"
            onClick={onOpen}
            aria-current={bot.open ? "page" : undefined}
            className={`group flex w-full items-center gap-2.5 rounded-[10px] px-2.5 py-[7px] text-left ${hover} ${focusRing}`}
            style={{ background: current ? p.press : undefined }}
        >
            <Avatar name={bot.label} />
            <span className="min-w-0 flex-1">
                <span className="flex items-center gap-2">
                    <Fade className="text-[13.5px]" style={{ color: p.text, fontWeight: bot.unread ? 600 : 450 }}>
                        {bot.label}
                    </Fade>
                    {bot.badge ? (
                        <span className="shrink-0 text-[11.5px]" style={{ color: p.faint }}>
                            {bot.badge}
                        </span>
                    ) : null}
                </span>
                {bot.preview ? (
                    <span className="block overflow-hidden whitespace-nowrap text-[12.5px] leading-[18px]" style={{ color: bot.unread ? p.soft : p.mute, maskImage: fadeRight }}>
                        {bot.preview}
                    </span>
                ) : null}
            </span>
            {opening && !bot.open ? (
                <span className="size-3 shrink-0 animate-spin rounded-full border-[1.5px] border-t-transparent" style={{ borderColor: p.soft, borderTopColor: "transparent" }} />
            ) : bot.unread ? (
                <span className="size-[7px] shrink-0 rounded-full" style={{ background: p.apricot }} aria-label="Unread" />
            ) : null}
        </button>
    );
}

function SectionBlock({ section, filter, opening, onOpen, onToggle }: { section: Section; filter: string; opening: string | null; onOpen: (bot: Bot) => void; onToggle: () => void }) {
    const bots = section.bots.filter((bot) => match(bot.label, filter) || match(bot.preview, filter));
    if (filter && !bots.length) return null;
    const unread = section.bots.filter((bot) => bot.unread).length;
    return (
        <div className="mt-3">
            <button
                type="button"
                onClick={onToggle}
                aria-expanded={section.expanded}
                className={`flex w-full items-center gap-1.5 rounded-lg px-2.5 py-1 text-left text-[12.5px] ${hover} ${focusRing}`}
                style={{ color: p.mute }}
            >
                <span>{section.label}</span>
                {section.bots.length ? <span style={{ color: p.faint }}>{section.bots.length}</span> : null}
                {!section.expanded && unread ? <span className="size-[5px] rounded-full" style={{ background: p.apricot }} /> : null}
                <ChevronDown size={13} strokeWidth={stroke} className="ml-auto transition-transform duration-200" style={{ transform: section.expanded ? undefined : "rotate(-90deg)" }} />
            </button>
            {section.expanded ? (
                bots.length ? (
                    <div className="mt-0.5 flex flex-col gap-px">
                        {bots.map((bot) => (
                            <BotRow key={bot.label} bot={bot} opening={opening === bot.label} onOpen={() => onOpen(bot)} />
                        ))}
                    </div>
                ) : (
                    <p className="px-2.5 pb-1 pt-0.5 text-[12.5px]" style={{ color: p.faint }}>
                        No bots yet
                    </p>
                )
            ) : null}
        </div>
    );
}

const match = (text: string, filter: string) => !filter || text.toLowerCase().includes(filter.toLowerCase());

function Menu({ title, items, onPick, onClose, armed, className }: { title: string; items: Target[]; onPick: (item: Target) => void; onClose: () => void; armed: string | null; className: string }) {
    return (
        <div
            role="menu"
            aria-label={title}
            className={`absolute z-30 min-w-[220px] rounded-[14px] p-1.5 ${className}`}
            style={{ background: p.menu, boxShadow: "0 0 0 1px rgba(255,255,255,0.06), 0 18px 40px -12px rgba(8,8,7,0.7)" }}
        >
            {items.map((item) => (
                <button
                    key={item.ref}
                    type="button"
                    role="menuitem"
                    onClick={() => onPick(item)}
                    className={`flex w-full items-center rounded-[9px] px-2.5 py-[7px] text-left text-[13px] ${hover} ${focusRing}`}
                    style={{ color: armed === item.ref ? p.red : p.text }}
                >
                    {armed === item.ref ? `Click again: ${item.name}` : item.name}
                </button>
            ))}
            <div className="mx-2.5 my-1 h-px" style={{ background: p.line }} />
            <button type="button" onClick={onClose} className={`flex w-full rounded-[9px] px-2.5 py-[7px] text-left text-[13px] ${hover} ${focusRing}`} style={{ color: p.mute }}>
                Close this menu in Grok Bot
            </button>
        </div>
    );
}

// The conversation ---------------------------------------------------------------------------

function Runs({ runs, onLink }: { runs: Run[]; onLink: (target: Target) => void }) {
    return (
        <>
            {runs.map((run, index) =>
                run.kind === "strong" ? (
                    <strong key={index} className="font-semibold" style={{ color: p.text }}>
                        {run.text}
                    </strong>
                ) : run.kind === "code" ? (
                    <code key={index} className="rounded-[5px] px-[5px] py-px font-sf-mono text-[12.5px]" style={{ background: p.raised, color: p.text }}>
                        {run.text}
                    </code>
                ) : run.kind === "link" ? (
                    <button
                        key={index}
                        type="button"
                        onClick={() => onLink(run.target)}
                        title="Opens in Grok Bot"
                        className={`inline rounded-[3px] underline decoration-[rgba(237,236,234,0.35)] underline-offset-[3px] transition-colors hover:decoration-[rgba(237,236,234,0.8)] ${focusRing}`}
                        style={{ color: p.text }}
                    >
                        {run.text}
                    </button>
                ) : (
                    <Fragment key={index}>{run.text}</Fragment>
                ),
            )}
        </>
    );
}

/** A file, a preview or any clickable thing with several lines. A name that ends in an extension reads as a file. */
function CardBlock({ block, onLink }: { block: Extract<Block, { kind: "card" }>; onLink: (target: Target) => void }) {
    const [title, ...rest] = block.lines;
    const file = /\.[a-z0-9]{1,6}$/i.test(title ?? "");
    const Icon = file ? FileText : block.image ? ImageIcon : Box;
    const body = (
        <>
            <span className="grid size-9 shrink-0 place-items-center rounded-[10px]" style={{ background: p.window, color: p.soft }}>
                <Icon size={17} strokeWidth={stroke} />
            </span>
            <span className="min-w-0 flex-1 text-left">
                <Fade className="block text-[14px] leading-[20px]" style={{ color: p.text }}>
                    {title || block.image || "Attachment"}
                </Fade>
                {rest.length ? (
                    <span className="block text-[12.5px] leading-[18px]" style={{ color: p.mute }}>
                        {rest.join(", ")}
                    </span>
                ) : null}
            </span>
        </>
    );
    const box = "flex w-full max-w-[380px] items-center gap-3 rounded-[14px] p-2.5 pr-4";
    return block.target ? (
        <button type="button" onClick={() => block.target && onLink(block.target)} title="Opens in Grok Bot" className={`${box} ${hover} ${focusRing}`} style={{ background: p.raised }}>
            {body}
        </button>
    ) : (
        <div className={box} style={{ background: p.raised }}>
            {body}
        </div>
    );
}

function Blocks({ blocks, onLink }: { blocks: Block[]; onLink: (target: Target) => void }) {
    return (
        <div className="flex flex-col gap-3">
            {blocks.map((block, index) =>
                block.kind === "p" ? (
                    <p key={index} className="whitespace-pre-wrap">
                        <Runs runs={block.runs} onLink={onLink} />
                    </p>
                ) : block.kind === "card" ? (
                    <CardBlock key={index} block={block} onLink={onLink} />
                ) : (
                    <ul key={index} className="flex flex-col gap-1.5">
                        {block.items.map((item, i) => (
                            <li key={i} className="relative pl-4">
                                <span className="absolute left-0.5 top-[0.72em] size-[4px] rounded-full" style={{ background: p.mute }} />
                                <Runs runs={item} onLink={onLink} />
                            </li>
                        ))}
                    </ul>
                ),
            )}
        </div>
    );
}

function Message({ entry, onLink }: { entry: Extract<Entry, { kind: "message" }>; onLink: (target: Target) => void }) {
    const [open, setOpen] = useState(false);
    const long = entry.blocks.reduce((n, b) => n + JSON.stringify(b).length, 0) > 900;
    if (entry.mine)
        return (
            <div className="flex flex-col items-end">
                <div className="relative max-w-[86%] rounded-[18px] px-4 py-2.5 text-[15px] leading-[1.6]" style={{ background: p.raised, color: p.text }}>
                    <div className={long && !open ? "max-h-[11.5em] overflow-hidden" : undefined} style={long && !open ? { maskImage: "linear-gradient(to bottom, #000 70%, transparent)" } : undefined}>
                        <Blocks blocks={entry.blocks} onLink={onLink} />
                    </div>
                    {long ? (
                        <button type="button" onClick={() => setOpen(!open)} className={`mt-1 rounded text-[13px] ${focusRing}`} style={{ color: p.mute }}>
                            {open ? "Show less" : "Show more"}
                        </button>
                    ) : null}
                </div>
                <span className="mt-1.5 pr-1 text-[12px]" style={{ color: p.faint }}>
                    {entry.time}
                </span>
            </div>
        );
    return (
        <div className="text-[15px] leading-[1.65]" style={{ color: p.text }}>
            <Blocks blocks={entry.blocks} onLink={onLink} />
            <span className="mt-2 block text-[12px]" style={{ color: p.faint }}>
                {entry.author} at {entry.time}
            </span>
        </div>
    );
}

type Older = "idle" | "loading" | "start";

function Transcript({ grok, onClick, onOlder }: { grok: Grok; onClick: (target: Target) => void; onOlder: () => Promise<Result> }) {
    const scroller = useRef<HTMLDivElement>(null);
    const stick = useRef(true);
    const last = grok.entries[grok.entries.length - 1];
    const lastKey = `${grok.open.name}:${grok.entries.length}:${last?.id ?? ""}:${last && last.kind === "message" ? JSON.stringify(last.blocks).length : 0}`;
    const firstKey = grok.entries[0]?.id ?? "";
    const bot = useRef(grok.open.name);
    // Where the reader was, so older entries added on top do not move the text under their eyes.
    const before = useRef({ first: "", height: 0, top: 0 });
    const [older, setOlder] = useState<{ bot: string; state: Older }>({ bot: grok.open.name, state: "idle" });
    const olderState = older.bot === grok.open.name ? older.state : "idle";

    useLayoutEffect(() => {
        const el = scroller.current;
        if (!el) return;
        if (bot.current !== grok.open.name) {
            bot.current = grok.open.name;
            stick.current = true;
        }
        if (stick.current) el.scrollTop = el.scrollHeight;
        else if (before.current.first && before.current.first !== firstKey) el.scrollTop = before.current.top + (el.scrollHeight - before.current.height);
        before.current = { first: firstKey, height: el.scrollHeight, top: el.scrollTop };
    }, [lastKey, firstKey, grok.open.name]);

    const loadOlder = async () => {
        if (olderState === "loading") return;
        const name = grok.open.name;
        setOlder({ bot: name, state: "loading" });
        const result = await onOlder();
        setOlder({ bot: name, state: result.ok && !result.added ? "start" : "idle" });
    };

    return (
        <div
            ref={scroller}
            onScroll={(e) => {
                const el = e.currentTarget;
                stick.current = el.scrollHeight - el.scrollTop - el.clientHeight < 80;
                before.current = { first: firstKey, height: el.scrollHeight, top: el.scrollTop };
                if (el.scrollTop < 120 && olderState === "idle") void loadOlder();
            }}
            className="min-h-0 flex-1 overflow-y-auto"
            style={{ maskImage: "linear-gradient(to bottom, transparent, #000 20px)" }}
        >
            <div className="mx-auto flex w-full max-w-[760px] flex-col gap-6 px-7 pb-6 pt-4">
                <button
                    type="button"
                    onClick={() => void loadOlder()}
                    disabled={olderState === "loading"}
                    className={`mx-auto flex items-center gap-2 rounded-full px-3 py-1 text-[12.5px] ${hover} ${focusRing}`}
                    style={{ color: p.faint }}
                >
                    {olderState === "loading" ? (
                        <>
                            <span className="size-3 animate-spin rounded-full border-[1.5px] border-current border-t-transparent" />
                            Loading older messages from Grok Bot
                        </>
                    ) : olderState === "start" ? (
                        "No older messages in Grok Bot"
                    ) : (
                        "Scroll up for older messages"
                    )}
                </button>
                {grok.entries.map((entry) =>
                    entry.kind === "day" ? (
                        <div key={entry.id} className="text-center text-[12.5px]" style={{ color: p.mute }}>
                            {entry.text}
                        </div>
                    ) : entry.kind === "event" ? (
                        <button
                            key={entry.id}
                            type="button"
                            disabled={!entry.target}
                            onClick={() => entry.target && onClick(entry.target)}
                            className={`mx-auto flex max-w-full items-center gap-2 rounded-full px-3 py-1 text-[12.5px] ${hover} ${focusRing}`}
                            style={{ color: p.mute }}
                            title={entry.target ? "Open this exchange in Grok Bot" : undefined}
                        >
                            {entry.text.startsWith("Messaged") ? <ArrowUpRight size={13} strokeWidth={stroke} /> : <ArrowDownLeft size={13} strokeWidth={stroke} />}
                            <Fade>{entry.text}</Fade>
                            <span className="shrink-0" style={{ color: p.faint }}>
                                {entry.time}
                            </span>
                        </button>
                    ) : (
                        <Message key={entry.id} entry={entry} onLink={onClick} />
                    ),
                )}
                {grok.status ? (
                    <p className="text-[13px]" style={{ color: p.mute }}>
                        {grok.status}
                    </p>
                ) : null}
            </div>
        </div>
    );
}

function Composer({ grok, run, armed }: { grok: Grok; run: (op: Op, target?: Target, text?: string) => Promise<Result>; armed: string | null }) {
    const [text, setText] = useState("");
    const [sending, setSending] = useState(false);
    const box = useRef<HTMLTextAreaElement>(null);
    const { composer } = grok;
    const menu = grok.menus.find((m) => m.title === "Composer actions");

    useLayoutEffect(() => {
        const el = box.current;
        if (!el) return;
        el.style.height = "0px";
        el.style.height = `${Math.min(el.scrollHeight, 220)}px`;
    }, [text]);

    const send = async () => {
        const body = text.trim();
        if (!body || sending) return;
        setSending(true);
        const result = await run("send", undefined, body);
        setSending(false);
        if (result.ok) setText("");
    };

    return (
        <div className="mx-auto w-full max-w-[760px] px-7 pb-5">
            {composer.draft && !text ? (
                <div className="mb-2 flex items-center gap-2 px-1 text-[12.5px]" style={{ color: p.mute }}>
                    <span className="min-w-0 overflow-hidden whitespace-nowrap" style={{ maskImage: fadeRight }}>
                        Grok Bot&apos;s box already holds a draft: {composer.draft}
                    </span>
                    <button type="button" className={`shrink-0 rounded-md px-1.5 py-0.5 ${hover} ${focusRing}`} style={{ color: p.soft }} onClick={() => setText(composer.draft)}>
                        Use it
                    </button>
                    {composer.prompt ? (
                        <button type="button" className={`shrink-0 rounded-md px-1.5 py-0.5 ${hover} ${focusRing}`} style={{ color: p.soft }} onClick={() => composer.prompt && void run("clear", composer.prompt)}>
                            Clear it
                        </button>
                    ) : null}
                </div>
            ) : null}
            <div className="relative rounded-[18px] p-1.5" style={{ background: p.sheet, boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.06)" }}>
                {menu && composer.actions ? (
                    <Menu
                        title={menu.title}
                        items={menu.items}
                        armed={armed}
                        className="bottom-[calc(100%+8px)] left-0"
                        onPick={(item) => void run("click", item)}
                        onClose={() => composer.actions && void run("collapse", composer.actions)}
                    />
                ) : null}
                <textarea
                    ref={box}
                    value={text}
                    rows={1}
                    disabled={!composer.prompt}
                    onChange={(e) => setText(e.target.value)}
                    onKeyDown={(e) => {
                        if (e.key === "Enter" && !e.shiftKey && !e.nativeEvent.isComposing) {
                            e.preventDefault();
                            void send();
                        }
                    }}
                    placeholder={composer.prompt ? `Message ${grok.open.name}` : "Grok Bot shows no prompt here"}
                    className="block max-h-[220px] w-full resize-none bg-transparent px-3 pb-1 pt-2 text-[15px] leading-[1.55] outline-none placeholder:text-[#7a7975]"
                    style={{ color: p.text }}
                />
                <div className="flex items-center gap-1 pt-1">
                    {composer.actions ? (
                        <IconButton label="Attach files or teach a task" active={!!menu} onClick={() => composer.actions && void run(menu ? "collapse" : "expand", composer.actions)}>
                            <Plus size={17} strokeWidth={stroke} />
                        </IconButton>
                    ) : null}
                    <span className="ml-auto" />
                    {composer.voiceInput ? (
                        <IconButton label="Start voice input in Grok Bot" onClick={() => composer.voiceInput && void run("click", composer.voiceInput)}>
                            <Mic size={16} strokeWidth={stroke} />
                        </IconButton>
                    ) : null}
                    {composer.voiceChat ? (
                        <IconButton label="Start voice chat in Grok Bot" onClick={() => composer.voiceChat && void run("click", composer.voiceChat)}>
                            <AudioLines size={16} strokeWidth={stroke} />
                        </IconButton>
                    ) : null}
                    {composer.stop ? (
                        <button
                            type="button"
                            aria-label="Stop the answer"
                            onClick={() => composer.stop && void run("click", composer.stop)}
                            className={`grid size-8 place-items-center rounded-full ${focusRing}`}
                            style={{ background: p.text, color: p.ink }}
                        >
                            <Square size={11} strokeWidth={0} fill="currentColor" />
                        </button>
                    ) : (
                        <button
                            type="button"
                            aria-label="Send"
                            disabled={!text.trim() || sending || !composer.prompt}
                            onClick={() => void send()}
                            className={`grid size-8 place-items-center rounded-full transition-opacity duration-150 disabled:opacity-35 ${focusRing}`}
                            style={{ background: text.trim() ? p.text : p.raised, color: text.trim() ? p.ink : p.soft }}
                        >
                            {sending ? <span className="size-3 animate-spin rounded-full border-[1.5px] border-current border-t-transparent" /> : <ArrowUp size={16} strokeWidth={2} />}
                        </button>
                    )}
                </div>
            </div>
        </div>
    );
}

// The details column ---------------------------------------------------------------------------

function DetailRowView({ row, flipped, onRun }: { row: DetailRow; flipped: boolean | undefined; onRun: (op: Op, target: Target) => void }) {
    if (row.kind === "switch") {
        const on = flipped ?? row.on;
        return (
            <div className="flex items-center gap-3 px-3 py-2.5">
                <span className="min-w-0 flex-1">
                    <span className="block text-[13px] leading-[18px]" style={{ color: on ? p.text : p.mute }}>
                        {row.title}
                    </span>
                    <span className="block text-[12px] leading-[17px]" style={{ color: p.faint }}>
                        {row.detail}
                    </span>
                </span>
                <Toggle on={on} label={`${on ? "Pause" : "Resume"} ${row.title}`} onClick={() => onRun("toggle", row.target)} />
            </div>
        );
    }
    if (row.kind === "choice")
        return (
            <button type="button" onClick={() => onRun("expand", row.target)} className={`flex w-full items-center gap-3 px-3 py-2.5 text-left text-[13px] ${hover} ${focusRing}`}>
                <span style={{ color: p.soft }}>{row.title}</span>
                <span className="ml-auto truncate" style={{ color: p.mute }}>
                    {row.value || "Choose"}
                </span>
                <ChevronDown size={13} strokeWidth={stroke} style={{ color: p.faint }} />
            </button>
        );
    return (
        <button type="button" onClick={() => onRun("click", row.target)} className={`flex w-full items-center gap-3 px-3 py-2.5 text-left ${hover} ${focusRing}`}>
            <span className="min-w-0 flex-1">
                <span className="block overflow-hidden whitespace-nowrap text-[13px] leading-[18px]" style={{ color: p.text, maskImage: fadeRight }}>
                    {row.title}
                </span>
                {row.detail ? (
                    <span className="block text-[12px] leading-[17px]" style={{ color: p.faint }}>
                        {row.detail}
                    </span>
                ) : null}
            </span>
            <ChevronRight size={13} strokeWidth={stroke} style={{ color: p.faint }} />
        </button>
    );
}

function Details({ details, name, flips, onRun }: { details: NonNullable<Grok["details"]>; name: string; flips: Record<string, boolean>; onRun: (op: Op, target: Target) => void }) {
    return (
        <aside className="flex w-[300px] shrink-0 flex-col overflow-hidden rounded-[14px]" style={{ background: p.sheet, boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.045)" }}>
            <div className="flex items-center gap-2 px-3 pb-2 pt-3">
                <Avatar name={name} size={30} />
                <span className="truncate text-[14px] font-medium" style={{ color: p.text }}>
                    {name}
                </span>
                <span className="ml-auto" />
                {details.close ? (
                    <IconButton label="Close the details in Grok Bot" onClick={() => details.close && onRun("click", details.close)}>
                        <X size={15} strokeWidth={stroke} />
                    </IconButton>
                ) : null}
            </div>
            {details.tabs.length ? (
                <div className="mx-3 mb-2 flex gap-1 rounded-[10px] p-[3px]" style={{ background: p.window }}>
                    {details.tabs.map((tab) => (
                        <button
                            key={tab.ref}
                            type="button"
                            onClick={() => !tab.selected && onRun("click", tab)}
                            aria-pressed={tab.selected}
                            className={`flex-1 rounded-[7px] py-[5px] text-[12.5px] transition-colors ${focusRing}`}
                            style={{ background: tab.selected ? p.raised : undefined, color: tab.selected ? p.text : p.mute }}
                        >
                            {tab.name}
                        </button>
                    ))}
                </div>
            ) : null}
            <div className="min-h-0 flex-1 overflow-y-auto px-3 pb-4">
                {details.lists.map((list) => (
                    <section key={list.title} className="mt-3">
                        <div className="mb-1.5 flex items-center px-1">
                            <h3 className="text-[12.5px] font-normal" style={{ color: p.mute }}>
                                {list.title}
                            </h3>
                            {list.actions.map((action) => (
                                <button key={action.ref} type="button" onClick={() => onRun("click", action)} className={`ml-auto rounded-md px-1.5 text-[12.5px] ${hover} ${focusRing}`} style={{ color: p.faint }}>
                                    {action.name}
                                </button>
                            ))}
                        </div>
                        <div className="overflow-hidden rounded-[12px]" style={{ background: p.window }}>
                            {list.rows.map((row, index) => (
                                <div key={row.target.ref} style={{ borderTop: index ? `1px solid ${p.line}` : undefined }}>
                                    <DetailRowView row={row} flipped={flips[row.target.name]} onRun={onRun} />
                                </div>
                            ))}
                        </div>
                    </section>
                ))}
                {details.extra.length ? (
                    <div className="mt-3 flex flex-wrap gap-1.5 px-1">
                        {details.extra.map((item) => (
                            <button key={item.ref} type="button" onClick={() => onRun("click", item)} className={`rounded-lg px-2 py-1 text-[12.5px] ${hover} ${focusRing}`} style={{ color: p.mute }}>
                                {item.name}
                            </button>
                        ))}
                    </div>
                ) : null}
            </div>
        </aside>
    );
}

// Every control, made from the tree ------------------------------------------------------------

const AREAS = ["Sidebar", "Conversation", "Details", "Window", "App"];
const verbs: Record<string, [Op, string]> = { Click: ["click", "Click"], Toggle: ["toggle", "Toggle"], Expand: ["expand", "Open"], Collapse: ["collapse", "Close"] };

function ControlRow({ control, armed, onRun }: { control: Control; armed: string | null; onRun: (op: Op, control: Control, text?: string) => void }) {
    const [text, setText] = useState("");
    const typing = control.actions.includes("TypeText");
    const on = control.role === "switch" ? control.value === "1" : null;
    const chips = [
        on === null ? null : on ? "On" : "Off",
        control.states.includes("expanded") ? "Open" : null,
        control.states.includes("selected") || control.states.includes("checked") ? (on === null ? "Selected" : null) : null,
        control.value && control.role !== "switch" && control.role !== "radiobutton" ? control.value.trim() : null,
    ].filter(Boolean) as string[];
    // A menu control offers Click, Expand and Collapse: keep only the one that changes its state now.
    const opens = control.actions.includes("Expand");
    const expanded = control.states.includes("expanded");
    const buttons = control.actions
        .flatMap((action) => (verbs[action] ? [verbs[action]] : []))
        .filter(([op]) => !(typing && op === "click") && !(opens && (op === "click" || op === (expanded ? "expand" : "collapse"))));
    return (
        <div className="flex min-h-[40px] items-center gap-3 rounded-[10px] px-3 py-1.5 transition-colors hover:bg-[var(--tint)]">
            <span className="w-[86px] shrink-0 text-[12px]" style={{ color: p.faint }}>
                {control.role}
            </span>
            <span className="min-w-0 flex-1">
                <span className="block overflow-hidden whitespace-nowrap text-[13px]" style={{ color: control.named ? p.text : p.mute, maskImage: fadeRight }}>
                    {control.label || "No name"}
                </span>
            </span>
            {chips.map((chip) => (
                <span key={chip} className="max-w-[140px] shrink-0 truncate rounded-md px-1.5 py-0.5 text-[11.5px]" style={{ background: p.raised, color: p.soft }}>
                    {chip}
                </span>
            ))}
            {typing ? (
                <form
                    className="flex shrink-0 items-center gap-1"
                    onSubmit={(e) => {
                        e.preventDefault();
                        if (text.trim()) onRun("type", control, text);
                        setText("");
                    }}
                >
                    <input
                        value={text}
                        onChange={(e) => setText(e.target.value)}
                        placeholder="Text to type"
                        className="h-7 w-[150px] rounded-lg bg-transparent px-2 text-[12.5px] outline-none placeholder:text-[#6f6e6a] focus:ring-1 focus:ring-[rgba(237,236,234,0.3)]"
                        style={{ color: p.text, background: p.window }}
                    />
                    <button type="submit" className={`h-7 rounded-lg px-2.5 text-[12.5px] ${hover} ${focusRing}`} style={{ color: p.soft, background: p.raised }}>
                        Type
                    </button>
                </form>
            ) : null}
            {buttons.map(([op, label]) => {
                const key = `${control.ref}:${op}`;
                return (
                    <button
                        key={op}
                        type="button"
                        onClick={() => onRun(op, control)}
                        className={`h-7 shrink-0 rounded-lg px-2.5 text-[12.5px] ${hover} ${focusRing}`}
                        style={{ color: armed === key ? p.red : p.soft, background: p.raised }}
                    >
                        {armed === key ? "Click again" : label}
                    </button>
                );
            })}
        </div>
    );
}

function AllControls({ grok, armed, onRun }: { grok: Grok; armed: string | null; onRun: (op: Op, control: Control, text?: string) => void }) {
    const [filter, setFilter] = useState("");
    const [showUnnamed, setShowUnnamed] = useState(false);
    const shown = grok.controls.filter((c) => (showUnnamed || c.named) && (match(c.label, filter) || match(c.role, filter) || match(c.group, filter)));
    const unnamed = grok.controls.filter((c) => !c.named).length;
    const groups = useMemo(() => {
        const out = new Map<string, Map<string, Control[]>>();
        for (const c of shown) {
            const area = out.get(c.area) ?? new Map<string, Control[]>();
            out.set(c.area, area);
            area.set(c.group, [...(area.get(c.group) ?? []), c]);
        }
        return [...out.entries()].sort(([a], [b]) => AREAS.indexOf(a) - AREAS.indexOf(b));
    }, [shown]);

    return (
        <div className="min-h-0 flex-1 overflow-y-auto">
            <div className="mx-auto w-full max-w-[860px] px-7 pb-10 pt-3">
                <p className="mb-4 text-[13.5px] leading-[1.6]" style={{ color: p.soft }}>
                    Every control that Grok Bot puts in its accessibility tree, made into a button by itself, read {Math.round(grok.readMs)} ms ago in one pass.
                    {" "}
                    {grok.controls.length} controls, {unnamed} of them wrappers with no name. A menu shows up here only while it is open.
                </p>
                {grok.unmapped.length ? (
                    <p className="-mt-2 mb-4 text-[13px] leading-[1.6]" style={{ color: p.apricot }}>
                        Shown as plain text because the map does not know them yet: {grok.unmapped.join(", ")}.
                    </p>
                ) : null}
                <div className="mb-5 flex items-center gap-3">
                    <label className="flex h-9 flex-1 items-center gap-2 rounded-[10px] px-3" style={{ background: p.sheet }}>
                        <Search size={14} strokeWidth={stroke} style={{ color: p.mute }} />
                        <input
                            value={filter}
                            onChange={(e) => setFilter(e.target.value)}
                            placeholder="Find a control"
                            className="w-full bg-transparent text-[13px] outline-none placeholder:text-[#7a7975]"
                            style={{ color: p.text }}
                        />
                    </label>
                    <label className="flex shrink-0 cursor-pointer items-center gap-2 text-[12.5px]" style={{ color: p.mute }}>
                        <Toggle on={showUnnamed} label="Show the wrappers with no name" onClick={() => setShowUnnamed(!showUnnamed)} />
                        Wrappers with no name
                    </label>
                </div>
                {groups.map(([area, subs]) => (
                    <section key={area} className="mb-7">
                        <h2 className="mb-2 px-3 text-[14px] font-medium" style={{ color: p.text }}>
                            {area}
                        </h2>
                        {[...subs.entries()].map(([sub, controls]) => (
                            <div key={sub} className="mb-3">
                                {sub ? (
                                    <h3 className="mb-0.5 px-3 text-[12.5px] font-normal" style={{ color: p.mute }}>
                                        {sub}
                                    </h3>
                                ) : null}
                                {controls.map((control) => (
                                    <ControlRow key={control.ref} control={control} armed={armed} onRun={onRun} />
                                ))}
                            </div>
                        ))}
                    </section>
                ))}
                {!groups.length ? (
                    <p className="px-3 text-[13px]" style={{ color: p.mute }}>
                        No control matches.
                    </p>
                ) : null}
            </div>
        </div>
    );
}

// The page ---------------------------------------------------------------------------------------

// The window is closed, or on another desktop: the Mac shows no accessibility tree for it.
const OFF_SCREEN = new Set(["WINDOW_NOT_FOUND", "APP_NOT_FOUND", "ACTION_NOT_SUPPORTED"]);

function Gone({ error, onShow }: { error: GrokError; onShow: () => void }) {
    const missing = OFF_SCREEN.has(error.code);
    return (
        <div className="grid h-full place-items-center px-8" style={{ background: p.window }}>
            <div className="max-w-[420px] text-center">
                <MonitorUp size={28} strokeWidth={1.4} className="mx-auto mb-4" style={{ color: p.mute }} />
                <h1 className="mb-2 text-[17px] font-medium" style={{ color: p.text }}>
                    {missing ? "Grok Bot is not on this screen" : "Grok Bot could not be read"}
                </h1>
                <p className="mb-5 text-[14px] leading-[1.6]" style={{ color: p.soft }}>
                    {missing
                        ? "The mirror reads Grok Bot's window through the Mac's accessibility tree. The Mac gives that tree only for a window on the current desktop, and for none while the screen is locked. Its window is closed, on another desktop or full-screen space, or the Mac is locked."
                        : error.message}
                </p>
                <button type="button" onClick={onShow} className={`h-9 rounded-[10px] px-4 text-[13.5px] font-medium ${focusRing}`} style={{ background: p.text, color: p.ink }}>
                    Bring Grok Bot to this desktop
                </button>
            </div>
        </div>
    );
}

export default function GrokMirror() {
    const { grok, error, wake } = useGrok();
    const [view, setView] = useState<"chat" | "controls">("chat");
    const [filter, setFilter] = useState("");
    const [opening, setOpening] = useState<string | null>(null);
    const [flips, setFlips] = useState<Record<string, { on: boolean; until: number }>>({});
    const [toast, setToast] = useState<string | null>(null);
    const { armed, guard } = useArm();
    const age = useAge(grok?.at);

    useEffect(() => {
        if (!toast) return;
        const id = setTimeout(() => setToast(null), 5000);
        return () => clearTimeout(id);
    }, [toast]);

    useEffect(() => {
        if (opening && grok?.open.name === opening) setOpening(null);
    }, [grok?.open.name, opening]);
    useEffect(() => {
        if (!opening) return;
        const id = setTimeout(() => setOpening(null), 5000);
        return () => clearTimeout(id);
    }, [opening]);

    const run = useCallback(
        async (op: Op, target?: Target, text?: string) => {
            const result = await post(op, target, text);
            if (!result.ok) setToast(`Grok Bot did not take it. ${result.message ?? result.code ?? ""}`.trim());
            wake();
            return result;
        },
        [wake],
    );

    const toggle = useCallback(
        async (target: Target, current: boolean) => {
            setFlips((f) => ({ ...f, [target.name]: { on: !current, until: Infinity } }));
            const result = await run("toggle", target);
            setFlips((f) => (result.ok ? { ...f, [target.name]: { on: !current, until: Date.now() } } : (({ [target.name]: _, ...rest }) => rest)(f)));
        },
        [run],
    );

    // An optimistic switch holds until a read newer than the click arrives.
    const liveFlips = useMemo(() => {
        const out: Record<string, boolean> = {};
        for (const [name, flip] of Object.entries(flips)) if (!grok || grok.at < flip.until) out[name] = flip.on;
        return out;
    }, [flips, grok]);

    if (!grok && !error)
        return (
            <main className="grid h-dvh place-items-center font-system" style={{ ...cssVars, background: p.window, color: p.mute }}>
                <span className="text-[13px]">Reading Grok Bot</span>
            </main>
        );

    const gone = error && (OFF_SCREEN.has(error.code) || !grok);
    const accountMenu = grok?.menus.find((m) => m.title === "Account");
    const otherMenus = grok?.menus.filter((m) => m.title !== "Account" && m.title !== "Composer actions") ?? [];
    const fresh = !error && age < 4000;

    const onDetailRun = (op: Op, target: Target) => {
        if (op === "toggle" && grok) {
            const row = grok.details?.lists.flatMap((l) => l.rows).find((r) => r.target.ref === target.ref);
            if (row?.kind === "switch") return void toggle(target, liveFlips[target.name] ?? row.on);
        }
        void run(op, target);
    };

    return (
        <main className="flex h-dvh gap-2 p-2 font-system antialiased" style={{ ...cssVars, background: p.window, color: p.text }}>
            {/* Sidebar */}
            <nav className="flex w-[256px] shrink-0 flex-col overflow-hidden rounded-[14px]" style={{ background: p.sheet, boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.045)" }}>
                <div className="flex items-center gap-2 px-3.5 pb-2 pt-3.5">
                    <span className="text-[14.5px] font-semibold tracking-[-0.01em]" style={{ color: p.text }}>
                        Grok Bot
                    </span>
                    <span
                        className="size-[7px] rounded-full transition-colors"
                        style={{ background: error ? p.red : fresh ? p.green : p.apricot, boxShadow: fresh ? `0 0 0 3px color-mix(in srgb, ${p.green} 18%, transparent)` : undefined }}
                        title={error ? error.message : `Read ${(age / 1000).toFixed(1)} s ago, in ${grok?.readMs ?? 0} ms`}
                    />
                    <span className="ml-auto" />
                    {grok?.sidebar.newBot ? (
                        <IconButton label="New bot in Grok Bot" onClick={() => grok.sidebar.newBot && void run("click", grok.sidebar.newBot)}>
                            <Plus size={16} strokeWidth={stroke} />
                        </IconButton>
                    ) : null}
                </div>
                <label className="mx-2.5 mb-1 flex h-8 items-center gap-2 rounded-[9px] px-2.5" style={{ background: p.window }}>
                    <Search size={13} strokeWidth={stroke} style={{ color: p.mute }} />
                    <input
                        value={filter}
                        onChange={(e) => setFilter(e.target.value)}
                        placeholder="Find a bot"
                        className="w-full bg-transparent text-[13px] outline-none placeholder:text-[#7a7975]"
                        style={{ color: p.text }}
                    />
                </label>
                <div className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-3 pt-1 transition-opacity" style={{ opacity: gone ? 0.45 : 1, pointerEvents: gone ? "none" : undefined }}>
                    {grok ? (
                        <>
                            <div className="flex flex-col gap-px">
                                {grok.pinned
                                    .filter((bot) => match(bot.label, filter))
                                    .map((bot) => (
                                        <BotRow
                                            key={bot.label}
                                            bot={bot}
                                            opening={opening === bot.label}
                                            onOpen={() => {
                                                if (!bot.open) setOpening(bot.label);
                                                void run("click", bot);
                                            }}
                                        />
                                    ))}
                            </div>
                            {grok.sections.map((section) => (
                                <SectionBlock
                                    key={section.label}
                                    section={section}
                                    filter={filter}
                                    opening={opening}
                                    onToggle={() => void run("click", section)}
                                    onOpen={(bot) => {
                                        if (!bot.open) setOpening(bot.label);
                                        void run("click", bot);
                                    }}
                                />
                            ))}
                        </>
                    ) : null}
                </div>
                {grok?.sidebar.account ? (
                    <div className="relative px-1.5 pb-1.5 pt-1" style={{ borderTop: `1px solid ${p.line}` }}>
                        {accountMenu && !gone ? (
                            <Menu
                                title="Account"
                                items={accountMenu.items}
                                armed={armed}
                                className="bottom-[calc(100%+6px)] left-1.5 right-1.5"
                                onPick={(item) => guard(item.ref, /^(Log out|Add account|Install)$/.test(item.name), () => void run("click", item))}
                                onClose={() => grok.sidebar.account && void run("collapse", grok.sidebar.account)}
                            />
                        ) : null}
                        <div className="flex items-center gap-1">
                            <button
                                type="button"
                                onClick={() => grok.sidebar.account && void run(grok.sidebar.account.expanded ? "collapse" : "expand", grok.sidebar.account)}
                                className={`flex min-w-0 flex-1 items-center gap-2.5 rounded-[10px] px-2 py-1.5 text-left ${hover} ${focusRing}`}
                                aria-expanded={grok.sidebar.account.expanded}
                            >
                                <Avatar name={grok.sidebar.account.name} size={26} />
                                <span className="min-w-0 flex-1">
                                    <span className="block truncate text-[13px]" style={{ color: p.text }}>
                                        {grok.sidebar.account.name}
                                    </span>
                                    <span className="block text-[11.5px]" style={{ color: p.faint }}>
                                        {error ? "Not reading" : `Mirrored ${age < 1500 ? "just now" : `${Math.round(age / 1000)} s ago`}`}
                                    </span>
                                </span>
                            </button>
                            <IconButton label="Show Grok Bot itself" onClick={() => void run("show")}>
                                <ArrowUpRight size={15} strokeWidth={stroke} />
                            </IconButton>
                        </div>
                    </div>
                ) : null}
            </nav>

            {/* Conversation, or every control */}
            <section className="relative flex min-w-0 flex-1 flex-col overflow-hidden rounded-[14px]" style={{ background: p.sheet, boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.045)" }}>
                {gone && error ? (
                    <Gone error={error} onShow={() => void run("show")} />
                ) : grok ? (
                    <>
                        <header className="flex h-[52px] shrink-0 items-center gap-2.5 px-4">
                            <Avatar name={grok.open.name} size={26} />
                            <h1 className="min-w-0 truncate text-[15px] font-semibold tracking-[-0.01em]" style={{ color: p.text }}>
                                {opening && opening !== grok.open.name ? opening : grok.open.name}
                            </h1>
                            <span className="ml-auto" />
                            <div className="flex rounded-[10px] p-[3px]" style={{ background: p.window }} role="tablist">
                                {(["chat", "controls"] as const).map((v) => (
                                    <button
                                        key={v}
                                        type="button"
                                        role="tab"
                                        aria-selected={view === v}
                                        onClick={() => setView(v)}
                                        className={`rounded-[7px] px-2.5 py-1 text-[12.5px] transition-colors ${focusRing}`}
                                        style={{ background: view === v ? p.raised : undefined, color: view === v ? p.text : p.mute }}
                                    >
                                        {v === "chat" ? "Chat" : `All controls ${grok.controls.filter((c) => c.named).length}`}
                                    </button>
                                ))}
                            </div>
                            {grok.open.share ? (
                                <button type="button" onClick={() => grok.open.share && void run("expand", grok.open.share)} className={`h-8 rounded-lg px-2.5 text-[13px] ${hover} ${focusRing}`} style={{ color: p.soft }}>
                                    Share
                                </button>
                            ) : null}
                            {grok.open.details ? (
                                <IconButton
                                    label={grok.open.details.expanded ? "Hide the details in Grok Bot" : "Show the details in Grok Bot"}
                                    active={grok.open.details.expanded}
                                    onClick={() => grok.open.details && void run("click", grok.open.details)}
                                >
                                    <PanelRight size={16} strokeWidth={stroke} />
                                </IconButton>
                            ) : null}
                        </header>
                        {otherMenus.length ? (
                            <div className="mx-4 mb-2 flex flex-wrap items-center gap-1.5 rounded-[12px] px-3 py-2 text-[12.5px]" style={{ background: p.raised }}>
                                {otherMenus.map((menu) => (
                                    <Fragment key={menu.title}>
                                        <span style={{ color: p.mute }}>{menu.title} is open in Grok Bot:</span>
                                        {menu.items.map((item) => (
                                            <button key={item.ref} type="button" onClick={() => void run("click", item)} className={`rounded-md px-2 py-0.5 ${hover} ${focusRing}`} style={{ color: p.text }}>
                                                {item.name}
                                            </button>
                                        ))}
                                    </Fragment>
                                ))}
                            </div>
                        ) : null}
                        {view === "chat" ? (
                            <>
                                <Transcript grok={grok} onClick={(target) => void run("click", target)} onOlder={() => run("older")} />
                                <Composer grok={grok} run={run} armed={armed} />
                            </>
                        ) : (
                            <AllControls
                                grok={grok}
                                armed={armed}
                                onRun={(op, control, text) =>
                                    guard(`${control.ref}:${op}`, control.risky, () => {
                                        if (op === "toggle" && control.role === "switch") void toggle(control, liveFlips[control.name] ?? control.value === "1");
                                        else void run(op, control, text);
                                    })
                                }
                            />
                        )}
                    </>
                ) : null}
                {toast ? (
                    <div className="pointer-events-none absolute inset-x-0 bottom-24 flex justify-center px-6">
                        <div className="max-w-[480px] rounded-[12px] px-3.5 py-2 text-[13px] leading-[1.5]" role="status" style={{ background: p.menu, color: p.text, boxShadow: "0 0 0 1px rgba(255,255,255,0.06), 0 12px 30px -10px rgba(8,8,7,0.7)" }}>
                            {toast}
                        </div>
                    </div>
                ) : null}
            </section>

            {grok?.details && !gone && view === "chat" ? <Details details={grok.details} name={grok.open.name} flips={liveFlips} onRun={onDetailRun} /> : null}
        </main>
    );
}
