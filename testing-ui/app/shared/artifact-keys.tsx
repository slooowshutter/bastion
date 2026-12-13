"use client";

// An artifact that uses a key of the Vault (docs/TODO.md 109). The page names the key and asks through bastion.js
// (public/artifacts/bastion.js); this side asks the owner the first time, holds a cap in dollars for each day, makes the
// call through the dev server (api/artifact-keys, the engine's part), and hands back only the answer. The key never
// enters the page. Five ways to show the ask, the spend and the revoke, picked with the Designs tray.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ChevronDown, Globe, KeyRound, ShieldCheck, X } from "lucide-react";
import { useCallback, useEffect, useRef, useState, useSyncExternalStore, type ReactNode, type RefObject } from "react";
import { say } from "../data-area/kit";
import { Button, ease, n, stroke } from "../notion-layout/notion";
import type { Artifact } from "./artifacts";
import { VariantSwitcher } from "./variant-switcher";

// ---------- what a page may use, and the words every variant says ----------

/** The keys of the Vault a page may name, with where their calls go. The value itself stays with the engine. */
export const PAGE_KEYS: Record<string, { name: string; masked: string; host: string }> = {
    openrouter: { name: "OpenRouter", masked: "sk-or-v1-••••91ab", host: "openrouter.ai" },
};
/** What a call holds against the cap while it runs, in dollars: more than a call of 1,000 tokens of the demo's models. */
const RESERVE = 0.02;
/** The daily caps the owner picks from, in dollars. The first one asked is the middle one. */
const CAPS = [0.25, 1, 5];
const FIRST_CAP = 1;

const money = (value: number) => (value === 0 ? "$0" : value < 0.001 ? `$${value.toFixed(5)}` : value < 0.01 ? `$${value.toFixed(4)}` : `$${value.toFixed(2)}`);
const words = {
    ask: (page: string, key: string) => `${page} wants to use your ${key} key`,
    why: (host: string) => `Bastion makes each call to ${host} with the key. The page never sees it.`,
    stops: (cap: number) => `It stops at ${money(cap)} a day.`,
    allow: "Allow",
    deny: "Not now",
    revoke: "Revoke",
    cap: "Daily cap",
    spent: (spent: number, cap: number) => `${money(spent)} of ${money(cap)} today`,
    calls: (count: number) => (count === 1 ? "1 call" : `${count} calls`),
    waiting: (count: number) => (count === 1 ? "1 call waits for you" : `${count} calls wait for you`),
    unused: (key: string) => `Not allowed yet. The page asks when it first calls ${key}.`,
    allowed: (key: string) => `${key} allowed`,
    revoked: (page: string, key: string) => `${page} can no longer use ${key}. It asks again on its next call.`,
};

// ---------- the owner's yes, the cap and the spend, kept for each page and key ----------

type Call = { at: number; model: string; ms: number; cost: number; error?: string };
type Grant = { allowed: boolean; cap: number; day: string; spent: number; calls: Call[] };
type Store = Record<string, Grant>;

const STORE_KEY = "testing-ui.artifact-keys";
const today = () => new Date().toDateString();
let store: Store = {};
let loaded = false;
const listeners = new Set<() => void>();
const load = () => {
    if (loaded || typeof window === "undefined") return;
    loaded = true;
    try {
        store = JSON.parse(localStorage.getItem(STORE_KEY) ?? "{}") as Store;
    } catch (error) {
        console.warn("The saved keys of artifacts could not be read, so every page asks again.", error);
    }
};
const write = (id: string, change: (grant: Grant) => Grant) => {
    load();
    const before = store[id] ?? { allowed: false, cap: FIRST_CAP, day: today(), spent: 0, calls: [] };
    // A new day starts the spend again.
    const fresh = before.day === today() ? before : { ...before, day: today(), spent: 0 };
    store = { ...store, [id]: change(fresh) };
    try {
        localStorage.setItem(STORE_KEY, JSON.stringify(store));
    } catch (error) {
        console.warn("The keys of artifacts could not be saved:", error);
    }
    listeners.forEach((listener) => listener());
};
const subscribe = (listener: () => void) => {
    listeners.add(listener);
    return () => listeners.delete(listener);
};
function useGrant(id: string): Grant {
    const snapshot = useSyncExternalStore(
        subscribe,
        () => (load(), store[id]),
        () => undefined,
    );
    return snapshot && snapshot.day === today() ? snapshot : { allowed: snapshot?.allowed ?? false, cap: snapshot?.cap ?? FIRST_CAP, day: today(), spent: 0, calls: snapshot?.calls ?? [] };
}

// ---------- the bridge: the page's calls, held until the owner says yes ----------

type Ask = { id: number; key: string; path: string; body: Record<string, unknown> };
type Reply = { id: number; ok: true; data: unknown } | { id: number; ok: false; error: string };

export type KeyState = {
    /** The artifact's id, as its address shows it. */
    artifact: string;
    page: string;
    key: string;
    name: string;
    masked: string;
    host: string;
    allowed: boolean;
    cap: number;
    spent: number;
    calls: Call[];
    /** Calls the page made that wait for the owner's answer. */
    waiting: number;
    allow: (cap?: number) => void;
    deny: () => void;
    revoke: () => void;
    setCap: (cap: number) => void;
};

function useKeyBridge(artifact: Artifact, frame: RefObject<HTMLIFrameElement | null>): KeyState {
    const key = artifact.keys?.[0] ?? "openrouter";
    const info = PAGE_KEYS[key] ?? { name: key, masked: "", host: "" };
    const id = `${artifact.id}|${key}`;
    const grant = useGrant(id);
    const grantRef = useRef(grant);
    grantRef.current = grant;
    const [held, setHeld] = useState<Ask[]>([]);
    // Dollars held by calls still running: the cap counts them, so calls sent together cannot pass it.
    const running = useRef(0);

    const reply = useCallback((message: Reply) => frame.current?.contentWindow?.postMessage({ type: "bastion.api.reply", ...message }, "*"), [frame]);

    const run = useCallback(
        async (ask: Ask) => {
            const now = grantRef.current;
            if (now.spent + running.current + RESERVE > now.cap) return reply({ id: ask.id, ok: false, error: `The cap of ${money(now.cap)} a day is reached. Raise it to go on.` });
            running.current += RESERVE;
            const started = performance.now();
            const model = typeof ask.body.model === "string" ? ask.body.model : "?";
            try {
                const answer = await fetch("/api/artifact-keys", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ key: ask.key, path: ask.path, body: ask.body }) });
                const json = (await answer.json()) as { status?: number; data?: { usage?: { cost?: number }; error?: { message?: string } }; error?: string };
                const ms = Math.round(performance.now() - started);
                const cost = json.data?.usage?.cost ?? 0;
                const error = answer.ok ? undefined : (json.error ?? json.data?.error?.message ?? `the call failed (${answer.status})`);
                write(id, (g) => ({ ...g, spent: g.spent + cost, calls: [{ at: Date.now(), model, ms, cost, error }, ...g.calls].slice(0, 40) }));
                reply(error ? { id: ask.id, ok: false, error } : { id: ask.id, ok: true, data: json.data });
            } catch (error) {
                const why = error instanceof Error ? error.message : String(error);
                write(id, (g) => ({ ...g, calls: [{ at: Date.now(), model, ms: Math.round(performance.now() - started), cost: 0, error: why }, ...g.calls].slice(0, 40) }));
                reply({ id: ask.id, ok: false, error: why });
            } finally {
                running.current -= RESERVE;
            }
        },
        [id, reply],
    );

    useEffect(() => {
        const onMessage = (event: MessageEvent) => {
            // Only the page in this frame speaks here; its origin is "null", so the window itself is the proof.
            if (!frame.current || event.source !== frame.current.contentWindow) return;
            const data = event.data as { type?: string; id?: number; key?: string; path?: string; body?: unknown };
            if (data?.type !== "bastion.api" || typeof data.id !== "number") return;
            const ask: Ask = { id: data.id, key: String(data.key), path: String(data.path), body: data.body && typeof data.body === "object" ? (data.body as Record<string, unknown>) : {} };
            if (!artifact.keys?.includes(ask.key)) return reply({ id: ask.id, ok: false, error: `This page did not say it uses "${ask.key}".` });
            if (grantRef.current.allowed) void run(ask);
            else setHeld((all) => [...all, ask]);
        };
        window.addEventListener("message", onMessage);
        return () => window.removeEventListener("message", onMessage);
    }, [artifact.keys, frame, reply, run]);

    return {
        artifact: artifact.id,
        page: artifact.title,
        key,
        ...info,
        allowed: grant.allowed,
        cap: grant.cap,
        spent: grant.spent,
        calls: grant.calls,
        waiting: held.length,
        allow: (cap) => {
            write(id, (g) => ({ ...g, allowed: true, cap: cap ?? g.cap }));
            grantRef.current = { ...grantRef.current, allowed: true, cap: cap ?? grantRef.current.cap };
            held.forEach((ask) => void run(ask));
            setHeld([]);
        },
        deny: () => {
            held.forEach((ask) => reply({ id: ask.id, ok: false, error: `You did not allow ${info.name} for this page.` }));
            setHeld([]);
        },
        revoke: () => {
            write(id, (g) => ({ ...g, allowed: false }));
            say(words.revoked(artifact.title, info.name));
        },
        setCap: (cap) => write(id, (g) => ({ ...g, cap })),
    };
}

// ---------- the variants ----------

const VARIANTS = [
    { id: "infobar", name: "Info bar", note: "A bar across the top of the page, as a browser asks for a permission" },
    { id: "sheet", name: "Sheet", note: "A sheet over the page on the first call, then a key chip in its corner" },
    { id: "inspector", name: "Inspector", note: "A panel beside the page: the key, the cap, the spend and every call" },
    { id: "pill", name: "Pill", note: "A small pill under the page that grows into the ask and the spend" },
    { id: "address", name: "Address bar", note: "The page's address with a key button, and its prompt drops from it" },
] as const;
type VariantId = (typeof VARIANTS)[number]["id"];
const VARIANT_KEY = "artifact-keys.variant";

/** The page of an artifact that uses a key, in the variant picked in the Designs tray. */
export function KeysStage({ artifact, src, frame: given, inline = false }: { artifact: Artifact; src: string; frame?: RefObject<HTMLIFrameElement | null>; inline?: boolean }) {
    // The viewer passes its own frame when the page also reads Bastion (artifact-reads.tsx): both bridges answer it.
    const own = useRef<HTMLIFrameElement>(null);
    const frame = given ?? own;
    const state = useKeyBridge(artifact, frame);
    const [variant, setVariant] = useState<VariantId>(() => {
        const saved = typeof window === "undefined" ? null : localStorage.getItem(VARIANT_KEY);
        return VARIANTS.some((item) => item.id === saved) ? (saved as VariantId) : "infobar";
    });
    const pick = (id: string) => {
        const next = VARIANTS.find((item) => item.id === id)?.id ?? "infobar";
        setVariant(next);
        try {
            localStorage.setItem(VARIANT_KEY, next);
        } catch (error) {
            console.warn("The key design could not be saved:", error);
        }
    };
    const page = <iframe ref={frame} src={src} title={artifact.title} sandbox="allow-scripts" className="size-full border-0" style={{ background: n.window }} />;
    // In a chat the page is small: the bar across its top fits it, and the Designs tray belongs to the full screen.
    if (inline) return <Infobar state={state} page={page} />;
    const View = { infobar: Infobar, sheet: Sheet, inspector: Inspector, pill: Pill, address: Address }[variant];
    return (
        <>
            <View state={state} page={page} />
            <VariantSwitcher feature="artifact-keys" label="Key UI" items={VARIANTS.map((item) => ({ ...item }))} activeId={variant} onSelect={pick} />
        </>
    );
}

type Props = { state: KeyState; page: ReactNode };
const frameStyle = { background: n.window, boxShadow: `0 0 0 1px ${n.line}, 0 30px 80px -40px rgba(0,0,0,0.6)` };

/** The cap, as three choices. */
function Caps({ state, compact = false }: { state: KeyState; compact?: boolean }) {
    return (
        <div role="radiogroup" aria-label={words.cap} className="inline-flex shrink-0 rounded-[7px] p-[2px]" style={{ background: n.tint }}>
            {CAPS.map((cap) => (
                <button
                    key={cap}
                    type="button"
                    role="radio"
                    aria-checked={state.cap === cap}
                    onClick={() => state.setCap(cap)}
                    className={`rounded-[5px] tabular-nums transition-colors duration-100 ${compact ? "h-6 px-2 text-[12px]" : "h-7 px-2.5 text-[12.5px]"}`}
                    style={state.cap === cap ? { background: n.raised, color: n.text, boxShadow: `0 0 0 1px ${n.line}` } : { color: n.soft }}
                >
                    {money(cap)}
                </button>
            ))}
        </div>
    );
}

/** How much of the cap is spent, as a thin bar. */
function Meter({ state, width = 120 }: { state: KeyState; width?: number }) {
    const share = Math.min(1, state.cap ? state.spent / state.cap : 0);
    return (
        <span className="inline-block h-[5px] shrink-0 overflow-hidden rounded-full" style={{ width, background: n.tint }} role="meter" aria-valuemin={0} aria-valuemax={state.cap} aria-valuenow={state.spent} aria-label={words.spent(state.spent, state.cap)}>
            <span className="block h-full rounded-full transition-[width] duration-300" style={{ width: `${Math.max(share * 100, state.spent > 0 ? 2 : 0)}%`, background: share >= 0.9 ? "#e5857b" : n.accent }} />
        </span>
    );
}

const short = (model: string) => model.split("/").pop() ?? model;
const clock = (at: number) => new Date(at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit", hour12: false });

function CallList({ state, max = 6 }: { state: KeyState; max?: number }) {
    if (!state.calls.length) return <p className="text-[12.5px]" style={{ color: n.faint }}>No call yet.</p>;
    return (
        <ul className="text-[12.5px] tabular-nums">
            {state.calls.slice(0, max).map((call) => (
                <li key={`${call.at}-${call.model}`} className="flex items-center gap-2 py-[5px]" style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}>
                    <span className="w-[58px] shrink-0" style={{ color: n.faint }}>
                        {clock(call.at)}
                    </span>
                    <span className="min-w-0 flex-1 truncate" style={{ color: call.error ? "#e5857b" : n.text }} title={call.error}>
                        {short(call.model)}
                        {call.error ? " · failed" : ""}
                    </span>
                    <span style={{ color: n.soft }}>{(call.ms / 1000).toFixed(1)} s</span>
                    <span className="w-[58px] text-right" style={{ color: n.soft }}>
                        {money(call.cost)}
                    </span>
                </li>
            ))}
        </ul>
    );
}

// 1. Info bar: one line across the top of the page, as a browser asks.
function Infobar({ state, page }: Props) {
    const reduce = useReducedMotion();
    const asking = !state.allowed && state.waiting > 0;
    return (
        <div className="flex size-full flex-col overflow-hidden rounded-[12px]" style={frameStyle}>
            <AnimatePresence initial={false}>
                {asking ? (
                    <motion.div key="ask" initial={reduce ? false : { height: 0 }} animate={{ height: "auto" }} exit={{ height: 0 }} transition={{ duration: 0.18, ease }} className="shrink-0 overflow-hidden">
                        <div className="flex flex-wrap items-center gap-x-3 gap-y-2 px-4 py-2.5" style={{ background: `color-mix(in srgb, ${n.accent} 14%, ${n.raised})`, boxShadow: `inset 0 -1px 0 ${n.line}` }}>
                            <KeyRound size={16} strokeWidth={stroke} style={{ color: n.accent }} aria-hidden />
                            <p className="min-w-0 flex-1 text-[13px] leading-[1.45]">
                                <b className="font-semibold">{words.ask(state.page, state.name)}</b>
                                <span style={{ color: n.soft }}> · {words.why(state.host)}</span>
                            </p>
                            <span className="text-[12px]" style={{ color: n.soft }}>
                                {words.cap}
                            </span>
                            <Caps state={state} compact />
                            <Button small tone="ghost" onClick={state.deny}>
                                {words.deny}
                            </Button>
                            <Button small tone="primary" onClick={() => state.allow()}>
                                {words.allow}
                            </Button>
                        </div>
                    </motion.div>
                ) : state.allowed ? (
                    <motion.div key="on" initial={reduce ? false : { opacity: 0 }} animate={{ opacity: 1 }} className="flex h-9 shrink-0 items-center gap-3 px-4 text-[12.5px]" style={{ background: n.raised, boxShadow: `inset 0 -1px 0 ${n.line}`, color: n.soft }}>
                        <KeyRound size={14} strokeWidth={stroke} style={{ color: n.accent }} aria-hidden />
                        <span style={{ color: n.text }}>{words.allowed(state.name)}</span>
                        <Meter state={state} />
                        <span className="tabular-nums">
                            {words.spent(state.spent, state.cap)} · {words.calls(state.calls.length)}
                        </span>
                        <button type="button" onClick={state.revoke} className="ml-auto rounded-[5px] px-1.5 py-0.5 transition-colors hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)]">
                            {words.revoke}
                        </button>
                    </motion.div>
                ) : null}
            </AnimatePresence>
            <div className="min-h-0 flex-1">{page}</div>
        </div>
    );
}

// 2. Sheet: the first call dims the page and asks in the middle; after, a key chip in the corner holds the spend.
function Sheet({ state, page }: Props) {
    const reduce = useReducedMotion();
    const [open, setOpen] = useState(false);
    const asking = !state.allowed && state.waiting > 0;
    return (
        <div className="relative size-full overflow-hidden rounded-[12px]" style={frameStyle}>
            {page}
            <AnimatePresence>
                {asking ? (
                    <motion.div key="sheet" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: reduce ? 0 : 0.16 }} className="absolute inset-0 flex items-center justify-center p-6" style={{ background: "rgba(0,0,0,0.42)", backdropFilter: "blur(2px)" }}>
                        <motion.div role="dialog" aria-label={words.ask(state.page, state.name)} initial={reduce ? false : { y: 10, scale: 0.98 }} animate={{ y: 0, scale: 1 }} transition={{ duration: 0.2, ease }} className="w-[400px] max-w-full rounded-[14px] p-5" style={{ background: n.raised, boxShadow: `0 0 0 1px ${n.line}, 0 30px 70px -20px rgba(0,0,0,0.7)` }}>
                            <span className="flex size-11 items-center justify-center rounded-[12px]" style={{ background: `color-mix(in srgb, ${n.accent} 18%, transparent)`, color: n.accent }}>
                                <KeyRound size={22} strokeWidth={stroke} aria-hidden />
                            </span>
                            <h3 className="mt-3.5 text-[16px] font-semibold tracking-[-0.01em]">{words.ask(state.page, state.name)}</h3>
                            <ul className="mt-2.5 space-y-1.5 text-[13px] leading-[1.45]" style={{ color: n.soft }}>
                                <li className="flex gap-2">
                                    <Globe size={15} strokeWidth={stroke} className="mt-[2px] shrink-0" aria-hidden />
                                    {words.why(state.host)}
                                </li>
                                <li className="flex gap-2">
                                    <ShieldCheck size={15} strokeWidth={stroke} className="mt-[2px] shrink-0" aria-hidden />
                                    {words.stops(state.cap)}
                                </li>
                            </ul>
                            <div className="mt-4 flex items-center justify-between gap-3">
                                <span className="text-[12.5px]" style={{ color: n.soft }}>
                                    {words.cap}
                                </span>
                                <Caps state={state} />
                            </div>
                            <div className="mt-5 flex justify-end gap-2">
                                <Button tone="ghost" onClick={state.deny}>
                                    {words.deny}
                                </Button>
                                <Button tone="primary" onClick={() => state.allow()}>
                                    {words.allow}
                                </Button>
                            </div>
                        </motion.div>
                    </motion.div>
                ) : null}
            </AnimatePresence>
            {state.allowed ? (
                <div className="absolute right-3 top-3">
                    <button type="button" onClick={() => setOpen((value) => !value)} aria-expanded={open} className="flex h-8 items-center gap-2 rounded-full pl-2.5 pr-3 text-[12.5px] tabular-nums" style={{ background: n.raised, boxShadow: `0 0 0 1px ${n.line}, 0 8px 24px -10px rgba(0,0,0,0.5)` }}>
                        <KeyRound size={14} strokeWidth={stroke} style={{ color: n.accent }} aria-hidden />
                        {state.name}
                        <span style={{ color: n.soft }}>{money(state.spent)}</span>
                        <ChevronDown size={13} strokeWidth={stroke} style={{ color: n.soft }} className={open ? "rotate-180" : ""} aria-hidden />
                    </button>
                    <AnimatePresence>
                        {open ? (
                            <motion.div initial={reduce ? false : { opacity: 0, y: -4 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -4 }} transition={{ duration: 0.14 }} className="absolute right-0 top-10 w-[320px] rounded-[12px] p-3.5" style={{ background: n.raised, boxShadow: `0 0 0 1px ${n.line}, 0 24px 60px -18px rgba(0,0,0,0.7)` }}>
                                <div className="flex items-center gap-2 text-[12.5px] tabular-nums" style={{ color: n.soft }}>
                                    <Meter state={state} width={110} />
                                    {words.spent(state.spent, state.cap)}
                                </div>
                                <div className="mt-3 flex items-center justify-between">
                                    <span className="text-[12.5px]" style={{ color: n.soft }}>
                                        {words.cap}
                                    </span>
                                    <Caps state={state} compact />
                                </div>
                                <div className="mt-3">
                                    <CallList state={state} max={5} />
                                </div>
                                <div className="mt-3 flex justify-end">
                                    <Button small tone="secondary" onClick={state.revoke}>
                                        {words.revoke}
                                    </Button>
                                </div>
                            </motion.div>
                        ) : null}
                    </AnimatePresence>
                </div>
            ) : null}
        </div>
    );
}

// 3. Inspector: a panel beside the page, always there: what the page may use, and every call it made.
function Inspector({ state, page }: Props) {
    const asking = !state.allowed && state.waiting > 0;
    return (
        <div className="flex size-full gap-3">
            <div className="min-w-0 flex-1 overflow-hidden rounded-[12px]" style={frameStyle}>
                {page}
            </div>
            <aside aria-label="Keys of this page" className="flex w-[300px] shrink-0 flex-col overflow-hidden rounded-[12px]" style={{ background: n.raised, boxShadow: `0 0 0 1px ${n.line}` }}>
                <header className="px-4 pb-2 pt-3.5 text-[11.5px] font-medium uppercase tracking-[0.04em]" style={{ color: n.faint }}>
                    Keys this page uses
                </header>
                <div className="mx-3 rounded-[10px] p-3" style={{ boxShadow: `inset 0 0 0 ${asking ? 2 : 1}px ${asking ? n.accent : n.line}`, background: asking ? `color-mix(in srgb, ${n.accent} 8%, transparent)` : undefined }}>
                    <div className="flex items-center gap-2">
                        <KeyRound size={15} strokeWidth={stroke} style={{ color: n.accent }} aria-hidden />
                        <span className="text-[13.5px] font-medium">{state.name}</span>
                        <span className="ml-auto rounded-full px-2 py-[1px] text-[11.5px]" style={state.allowed ? { background: "rgba(100,184,134,0.16)", color: "#7bc58f" } : { background: n.tint, color: n.soft }}>
                            {state.allowed ? "Allowed" : asking ? "Asks now" : "Asks first"}
                        </span>
                    </div>
                    <p className="mt-1 font-mono text-[11.5px]" style={{ color: n.faint }}>
                        {state.masked} · {state.host}
                    </p>
                    <p className="mt-2 text-[12.5px] leading-[1.45]" style={{ color: n.soft }}>
                        {asking ? `${words.waiting(state.waiting)}. ${words.why(state.host)}` : state.allowed ? words.why(state.host) : words.unused(state.name)}
                    </p>
                    {asking ? (
                        <div className="mt-3 flex gap-2">
                            <Button small tone="primary" onClick={() => state.allow()} className="flex-1 justify-center">
                                {words.allow}
                            </Button>
                            <Button small tone="secondary" onClick={state.deny}>
                                {words.deny}
                            </Button>
                        </div>
                    ) : null}
                </div>
                <div className="mx-4 mt-4 flex items-center justify-between">
                    <span className="text-[12.5px]" style={{ color: n.soft }}>
                        {words.cap}
                    </span>
                    <Caps state={state} compact />
                </div>
                <div className="mx-4 mt-3">
                    <Meter state={state} width={268} />
                    <p className="mt-1.5 text-[12px] tabular-nums" style={{ color: n.soft }}>
                        {words.spent(state.spent, state.cap)} · {words.calls(state.calls.length)}
                    </p>
                </div>
                <div className="mx-4 mt-4 min-h-0 flex-1 overflow-y-auto">
                    <p className="pb-1 text-[11.5px] font-medium uppercase tracking-[0.04em]" style={{ color: n.faint }}>
                        Calls
                    </p>
                    <CallList state={state} max={20} />
                </div>
                {state.allowed ? (
                    <div className="p-3" style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                        <Button small tone="secondary" onClick={state.revoke} className="w-full justify-center">
                            {words.revoke} {state.name}
                        </Button>
                    </div>
                ) : null}
            </aside>
        </div>
    );
}

// 4. Pill: a small pill under the page; it grows into the ask, then shrinks to the spend.
function Pill({ state, page }: Props) {
    const reduce = useReducedMotion();
    const [open, setOpen] = useState(false);
    const asking = !state.allowed && state.waiting > 0;
    const big = asking || open;
    return (
        <div className="relative size-full overflow-hidden rounded-[12px]" style={frameStyle}>
            {page}
            <div className="pointer-events-none absolute inset-x-0 bottom-4 flex justify-center px-4">
                <motion.div layout={!reduce} transition={{ duration: 0.22, ease }} className="pointer-events-auto overflow-hidden" style={{ background: n.raised, boxShadow: `0 0 0 1px ${n.line}, 0 18px 50px -16px rgba(0,0,0,0.7)`, borderRadius: big ? 16 : 999, width: big ? 440 : "auto", maxWidth: "100%" }}>
                    {asking ? (
                        <motion.div layout="position" className="p-4">
                            <div className="flex items-start gap-3">
                                <span className="mt-0.5 flex size-8 shrink-0 items-center justify-center rounded-full" style={{ background: `color-mix(in srgb, ${n.accent} 18%, transparent)`, color: n.accent }}>
                                    <KeyRound size={16} strokeWidth={stroke} aria-hidden />
                                </span>
                                <div className="min-w-0">
                                    <p className="text-[13.5px] font-semibold">{words.ask(state.page, state.name)}</p>
                                    <p className="mt-0.5 text-[12.5px] leading-[1.45]" style={{ color: n.soft }}>
                                        {words.why(state.host)}
                                    </p>
                                </div>
                            </div>
                            <div className="mt-3 flex items-center gap-2">
                                <Caps state={state} compact />
                                <span className="text-[12px]" style={{ color: n.soft }}>
                                    a day
                                </span>
                                <span className="flex-1" />
                                <Button small tone="ghost" onClick={state.deny}>
                                    {words.deny}
                                </Button>
                                <Button small tone="primary" onClick={() => state.allow()}>
                                    {words.allow}
                                </Button>
                            </div>
                        </motion.div>
                    ) : (
                        <>
                            <button type="button" onClick={() => setOpen((value) => !value)} aria-expanded={open} className="flex h-9 w-full items-center gap-2.5 px-3.5 text-[12.5px] tabular-nums">
                                <span className="size-2 shrink-0 rounded-full" style={{ background: state.allowed ? "#7bc58f" : n.faint }} aria-hidden />
                                <span style={{ color: n.text }}>{state.name}</span>
                                {state.allowed ? (
                                    <>
                                        <Meter state={state} width={70} />
                                        <span style={{ color: n.soft }}>
                                            {money(state.spent)} / {money(state.cap)}
                                        </span>
                                    </>
                                ) : (
                                    <span style={{ color: n.soft }}>asks on its first call</span>
                                )}
                                <ChevronDown size={13} strokeWidth={stroke} style={{ color: n.soft }} className={`ml-auto ${open ? "rotate-180" : ""}`} aria-hidden />
                            </button>
                            {open ? (
                                <div className="px-3.5 pb-3.5">
                                    <CallList state={state} max={4} />
                                    <div className="mt-3 flex items-center gap-2">
                                        <Caps state={state} compact />
                                        <span className="flex-1" />
                                        {state.allowed ? (
                                            <Button small tone="secondary" onClick={state.revoke}>
                                                {words.revoke}
                                            </Button>
                                        ) : null}
                                    </div>
                                </div>
                            ) : null}
                        </>
                    )}
                </motion.div>
            </div>
        </div>
    );
}

// 5. Address bar: the page's address with a key button; the ask drops from it, as a browser's site permissions do.
function Address({ state, page }: Props) {
    const reduce = useReducedMotion();
    const [open, setOpen] = useState(false);
    const asking = !state.allowed && state.waiting > 0;
    const shown = asking || open;
    return (
        <div className="flex size-full flex-col overflow-hidden rounded-[12px]" style={frameStyle}>
            <div className="relative flex h-11 shrink-0 items-center gap-2 px-3" style={{ background: n.raised, boxShadow: `inset 0 -1px 0 ${n.line}` }}>
                <div className="flex h-8 min-w-0 flex-1 items-center gap-1 rounded-full pl-1 pr-3 text-[12.5px]" style={{ background: n.tint }}>
                    <button
                        type="button"
                        onClick={() => setOpen((value) => !value)}
                        aria-expanded={shown}
                        aria-label="Keys of this page"
                        className="flex size-6 items-center justify-center rounded-full transition-colors hover:bg-[var(--theme-tint)]"
                        style={{ color: state.allowed || asking ? n.accent : n.soft, background: asking ? `color-mix(in srgb, ${n.accent} 18%, transparent)` : undefined }}
                    >
                        <KeyRound size={14} strokeWidth={stroke} aria-hidden />
                    </button>
                    <span className="truncate" style={{ color: n.soft }}>
                        bastion://artifacts/<span style={{ color: n.text }}>{state.artifact}</span>
                    </span>
                    {state.allowed ? (
                        <span className="ml-auto shrink-0 tabular-nums" style={{ color: n.faint }}>
                            {state.name} · {money(state.spent)}
                        </span>
                    ) : null}
                </div>
                <AnimatePresence>
                    {shown ? (
                        <motion.div role="dialog" aria-label={asking ? words.ask(state.page, state.name) : "Keys of this page"} initial={reduce ? false : { opacity: 0, y: -6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: -6 }} transition={{ duration: 0.14 }} className="absolute left-3 top-[46px] z-10 w-[340px] rounded-[12px] p-3.5" style={{ background: n.raised, boxShadow: `0 0 0 1px ${n.line}, 0 24px 60px -18px rgba(0,0,0,0.75)` }}>
                            <div className="flex items-start justify-between gap-2">
                                <p className="text-[13px]" style={{ color: n.soft }}>
                                    {asking ? (
                                        <>
                                            <b className="font-semibold" style={{ color: n.text }}>
                                                {state.page}
                                            </b>{" "}
                                            wants to
                                        </>
                                    ) : (
                                        <>
                                            <b className="font-semibold" style={{ color: n.text }}>
                                                {state.page}
                                            </b>{" "}
                                            may
                                        </>
                                    )}
                                </p>
                                {!asking ? (
                                    <button type="button" aria-label="Close" onClick={() => setOpen(false)} className="flex size-6 items-center justify-center rounded-[5px] hover:bg-[var(--theme-tint)]" style={{ color: n.soft }}>
                                        <X size={14} strokeWidth={stroke} aria-hidden />
                                    </button>
                                ) : null}
                            </div>
                            <div className="mt-2 flex items-center gap-2.5 rounded-[8px] px-2.5 py-2" style={{ background: n.tint }}>
                                <KeyRound size={15} strokeWidth={stroke} style={{ color: n.accent }} aria-hidden />
                                <span className="min-w-0 flex-1 text-[13px]">Use your {state.name} key</span>
                                <span className="text-[12px] tabular-nums" style={{ color: n.soft }}>
                                    {state.allowed ? words.spent(state.spent, state.cap) : `up to ${money(state.cap)} a day`}
                                </span>
                            </div>
                            <p className="mt-2 text-[12px] leading-[1.45]" style={{ color: n.faint }}>
                                {words.why(state.host)}
                            </p>
                            <div className="mt-3 flex items-center gap-2">
                                <Caps state={state} compact />
                                <span className="flex-1" />
                                {asking ? (
                                    <>
                                        <Button small tone="ghost" onClick={state.deny}>
                                            Block
                                        </Button>
                                        <Button small tone="primary" onClick={() => state.allow()}>
                                            {words.allow}
                                        </Button>
                                    </>
                                ) : state.allowed ? (
                                    <Button small tone="secondary" onClick={state.revoke}>
                                        {words.revoke}
                                    </Button>
                                ) : null}
                            </div>
                            {!asking && state.calls.length ? (
                                <div className="mt-3">
                                    <CallList state={state} max={4} />
                                </div>
                            ) : null}
                        </motion.div>
                    ) : null}
                </AnimatePresence>
            </div>
            <div className="min-h-0 flex-1">{page}</div>
        </div>
    );
}
