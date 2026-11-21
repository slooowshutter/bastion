"use client";

// The parts every Data page is made of, in Graphite (v11): the palette, the tags of a connection, buttons, menus,
// sheets, the grid, the cells, small charts, the completion menu and "Send to agent". Pages build their five
// variants from these, so the whole Data area speaks one language: the same words, the same tag colors, the same menus.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowUpRight, Braces, Check, ChevronRight, Hash, Info, KeyRound, Search, Sparkles, Table2, Type, Variable, X, type LucideIcon } from "lucide-react";
import { Fragment, createContext, useCallback, useContext, useEffect, useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore } from "react";
import { createPortal } from "react-dom";
import { modelVendor, type AgentTag, type Cell, type Connection, type Tag } from "./data";

// Palette -------------------------------------------------------------------------------------------------------

/** Graphite's palette, the same values as v11's `p`, plus the colors the Data area needs. */
export const g = {
    window: "var(--theme-window, #161615)",
    sheet: "var(--theme-sheet, #1E1E1D)",
    raised: "var(--theme-raised, #272726)",
    menu: "var(--theme-menu, #2A2A29)",
    line: "var(--theme-line, rgba(255,255,255,0.07))",
    tint: "var(--theme-tint, rgba(255,255,255,0.045))",
    press: "var(--theme-press, rgba(255,255,255,0.075))",
    text: "var(--theme-text, #EDECEA)",
    soft: "var(--theme-soft, #A9A8A4)",
    mute: "var(--theme-mute, #908F89)",
    faint: "var(--theme-faint, #63625E)",
    ink: "var(--theme-ink, #1A1A19)",
    apricot: "#F2A65A",
    green: "#7BC58F",
    red: "#E5857B",
    /** Edits waiting for cmd-S (12.3): a changed cell, a new row, a deleted row. */
    changed: "rgba(232,196,104,0.16)",
    changedText: "#E8C468",
    added: "rgba(123,197,143,0.12)",
    deleted: "rgba(229,133,123,0.12)",
    /** The search's matched letters, as in v11's palette. */
    match: "#9DBDFF",
};

/** The colors of the three tags (12.1): Local green, Remote orange, Production red. One meaning each, everywhere. */
export const tagColor: Record<Tag, string> = { local: g.green, remote: g.apricot, production: g.red };
export const tagName: Record<Tag, string> = { local: "Local", remote: "Remote", production: "Production" };

/**
 * Eight hues for categories (sports, groups of the vector map, key types, chart series), tuned to sit on Graphite:
 * the same lightness, soft saturation. Use them in this order.
 */
export const hues = ["#8FB8E8", "#8CC7A1", "#E8B07A", "#C9A6E8", "#E89AAE", "#D9C88C", "#72C4C0", "#B8B4AA"] as const;
/** A gradient for dates and numbers, from old and small (deep) to new and big (bright). */
export const ramp = ["#2E4057", "#3D5C7A", "#4F7C9C", "#69A0B8", "#8CC3CC", "#BFE3D0", "#EAF4C8"] as const;

export const mono = "font-[family-name:var(--code-font)]";
export const stroke = 1.6;
export const ease: [number, number, number, number] = [0.2, 0, 0, 1];
/** The shadow of anything that floats: menus, sheets, popovers. */
export const floatShadow = "0 0 0 1px rgba(255,255,255,0.08), 0 28px 56px -16px rgba(8,8,6,0.9), 0 6px 14px -6px rgba(8,8,6,0.6)";
/** The CSS variables the Tailwind classes of the Data area read. Set on the root of a page. */
export const dataVars = {
    "--tint": g.tint,
    "--press": g.press,
    "--text": g.text,
    "--soft": g.soft,
    "--mute": g.mute,
    "--faint": g.faint,
    "--focus": "rgba(237,236,234,0.6)",
    "--sb-thumb": "rgba(255,255,255,0.1)",
    "--selection": "rgba(237,236,234,0.2)",
} as React.CSSProperties;

// Numbers, sizes and times ---------------------------------------------------------------------------------------

export const fmt = {
    /** 1204000 -> "1,204,000" */
    int: (n: number) => Math.round(n).toLocaleString("en-US"),
    /** 1204000 -> "1.2 M", 48210 -> "48,210", 4100 -> "4,100" */
    compact: (n: number) => (n >= 1e9 ? `${(n / 1e9).toFixed(1).replace(/\.0$/, "")} B` : n >= 1e6 ? `${(n / 1e6).toFixed(1).replace(/\.0$/, "")} M` : Math.round(n).toLocaleString("en-US")),
    /** Bytes in the unit a person reads: "82 KB", "4.2 GB". Powers of 1,024, as storage consoles do. */
    bytes: (n: number) => {
        const units = ["bytes", "KB", "MB", "GB", "TB"];
        let value = n;
        let unit = 0;
        while (value >= 1024 && unit < units.length - 1) {
            value /= 1024;
            unit++;
        }
        return unit === 0 ? `${n} bytes` : `${value >= 100 || unit === 1 ? Math.round(value) : value.toFixed(1).replace(/\.0$/, "")} ${units[unit]}`;
    },
    /** 1940 -> "1.9 s", 14 -> "14 ms" */
    ms: (n: number) => (n < 1000 ? `${Math.round(n)} ms` : n < 60_000 ? `${(n / 1000).toFixed(1).replace(/\.0$/, "")} s` : `${Math.floor(n / 60_000)} min ${Math.round((n % 60_000) / 1000)} s`),
    /** A lifetime in words: 241 -> "4 min", 22918 -> "6 h", 1209311 -> "14 days". */
    lifetime: (seconds: number) => (seconds < 60 ? `${Math.max(0, Math.round(seconds))} s` : seconds < 3600 ? `${Math.round(seconds / 60)} min` : seconds < 172_800 ? `${Math.round(seconds / 3600)} h` : `${Math.round(seconds / 86_400)} days`),
    /** Dollars, with cents when small: "about 3 cents", "$1.24". */
    cost: (dollars: number) => (dollars < 0.01 ? "less than a cent" : dollars < 1 ? `about ${Math.round(dollars * 100)} cents` : `$${dollars.toFixed(2)}`),
    percent: (share: number, digits = 0) => `${(share * 100).toFixed(digits)} percent`,
    /** A time in the owner's zone (Paris), short. */
    local: (isoTime: string) => new Date(isoTime).toLocaleString("en-GB", { timeZone: "Europe/Paris", day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }),
    /** The same time in UTC, for the hover (12.2). */
    utc: (isoTime: string) => `${new Date(isoTime).toISOString().replace("T", " ").slice(0, 19)} UTC`,
    date: (isoTime: string) => new Date(isoTime).toLocaleDateString("en-GB", { timeZone: "Europe/Paris", day: "numeric", month: "short", year: "numeric" }),
};

/** The time now, refreshed every `everyMs`: for lifetimes that count down and messages that arrive. */
export function useNow(everyMs = 1000): number {
    const [now, setNow] = useState(() => Date.now());
    useEffect(() => {
        const id = setInterval(() => setNow(Date.now()), everyMs);
        return () => clearInterval(id);
    }, [everyMs]);
    return now;
}

/** Seconds left of a lifetime read when the page opened, counting down live. */
export function useCountdown(seconds: number | null): number | null {
    const [start] = useState(() => Date.now());
    const now = useNow(1000);
    return seconds === null ? null : Math.max(0, seconds - (now - start) / 1000);
}

// The Data area's own state: which variant of each page, the tags sent to the agent ---------------------------------

const listeners = new Set<() => void>();
const subscribe = (listener: () => void) => {
    listeners.add(listener);
    return () => listeners.delete(listener);
};
const emit = () => listeners.forEach((listener) => listener());

/** The variant of a page, kept in localStorage (`data.<page>.variant`), shared by the dock tab and `/data/<page>`. */
export function useVariant(page: string, ids: string[]): [string, (id: string) => void] {
    const key = `data.${page}.variant`;
    const read = () => (typeof window === "undefined" ? ids[0] : localStorage.getItem(key) ?? ids[0]);
    const value = useSyncExternalStore(subscribe, read, () => ids[0]);
    const set = useCallback(
        (id: string) => {
            localStorage.setItem(key, id);
            emit();
        },
        [key],
    );
    return [ids.includes(value) ? value : ids[0], set];
}

let sentTags: AgentTag[] = [];
let toast: { text: string; key: number } | null = null;
/** Puts a tag in the composer of the workspace's chat (12.4). In the dock the composer shows it; alone, a toast says so. */
export function sendToAgent(tag: AgentTag) {
    sentTags = [...sentTags.filter((item) => item.label !== tag.label), tag];
    say(`Added to the chat: ${tag.label}`);
}
export function removeAgentTag(label: string) {
    sentTags = sentTags.filter((item) => item.label !== label);
    emit();
}
export function clearAgentTags() {
    sentTags = [];
    emit();
}
export const useAgentTags = () => useSyncExternalStore(subscribe, () => sentTags, () => sentTags);
/** A short message at the bottom of the screen, for 3 seconds. */
export function say(text: string) {
    toast = { text, key: Date.now() };
    emit();
}
const useToast = () => useSyncExternalStore(subscribe, () => toast, () => null);

// Navigation between pages ----------------------------------------------------------------------------------------

/** How a page opens another one: a tab in the dock, or the next URL when the page is alone. */
export type DataNav = { open: (page: string, state?: string) => void; standalone: boolean };
const NavContext = createContext<DataNav>({ open: (page, state) => (window.location.href = `/data/${page}${state ? `?state=${state}` : ""}`), standalone: true });
export const DataNavProvider = NavContext.Provider;
export const useDataNav = () => useContext(NavContext);

/** The state asked in the URL (`?state=review`), so a screenshot can open a page in any of its states. */
export function useShotState(): string | null {
    const [state, setState] = useState<string | null>(null);
    useEffect(() => setState(new URLSearchParams(window.location.search).get("state")), []);
    return state;
}

// Atoms -------------------------------------------------------------------------------------------------------------

/** A connection's tag: a dot and its word. Production's word is red too. */
export function TagMark({ tag, size = "md" }: { tag: Tag; size?: "sm" | "md" }) {
    return (
        <span className={`inline-flex shrink-0 items-center gap-1.5 ${size === "sm" ? "text-[11.5px]" : "text-[12.5px]"}`} style={{ color: tag === "production" ? g.red : g.soft }}>
            <span aria-hidden className="size-[7px] rounded-full" style={{ background: tagColor[tag], boxShadow: tag === "production" ? "0 0 0 3px rgba(229,133,123,0.16)" : undefined }} />
            {tagName[tag]}
        </span>
    );
}

/** Where a connection came from, in grey: `.env.local · DATABASE_URL` (12.2). */
export function Source({ connection, className = "" }: { connection: Connection; className?: string }) {
    return (
        <span className={`${mono} text-[12px] ${className}`} style={{ color: g.mute }}>
            {connection.source.file}
            <span style={{ color: g.faint }}> · </span>
            {connection.source.key}
        </span>
    );
}

/** The red border around the whole screen of a Production connection (12.1). Put the page inside. */
export function ProductionFrame({ on, children, className = "" }: { on: boolean; children: React.ReactNode; className?: string }) {
    return (
        <div className={`relative h-full ${className}`}>
            {children}
            {on ? <div aria-hidden className="pointer-events-none absolute inset-0 z-40 rounded-[inherit]" style={{ boxShadow: `inset 0 0 0 2px ${g.red}, inset 0 0 24px -8px rgba(229,133,123,0.35)` }} /> : null}
        </div>
    );
}

type ButtonTone = "primary" | "quiet" | "ghost" | "danger";
const buttonTone: Record<ButtonTone, string> = {
    primary: "bg-[#EDECEA] text-[#1A1A19] hover:bg-white",
    quiet: "bg-white/[0.06] text-[var(--text)] hover:bg-white/[0.1]",
    ghost: "text-[var(--soft)] hover:bg-[var(--tint)] hover:text-[var(--text)]",
    danger: "bg-[rgba(229,133,123,0.16)] text-[#F1A79F] hover:bg-[rgba(229,133,123,0.24)]",
};

export function Button({ tone = "quiet", size = "md", icon: Icon, children, className = "", ...rest }: { tone?: ButtonTone; size?: "sm" | "md"; icon?: LucideIcon } & React.ButtonHTMLAttributes<HTMLButtonElement>) {
    return (
        <button
            type="button"
            {...rest}
            className={`inline-flex shrink-0 items-center justify-center gap-1.5 rounded-lg font-medium transition-colors duration-150 disabled:cursor-not-allowed disabled:opacity-40 ${size === "sm" ? "h-7 px-2.5 text-[12.5px]" : "h-8 px-3 text-[13px]"} ${buttonTone[tone]} ${className}`}
        >
            {Icon ? <Icon size={size === "sm" ? 13 : 14} strokeWidth={stroke} aria-hidden /> : null}
            {children}
        </button>
    );
}

export function IconButton({ label, icon: Icon, onClick, active = false, className = "", size = 28 }: { label: string; icon: LucideIcon; onClick?: (event: React.MouseEvent<HTMLButtonElement>) => void; active?: boolean; className?: string; size?: number }) {
    return (
        <button
            type="button"
            aria-label={label}
            title={label}
            aria-pressed={active || undefined}
            onClick={onClick}
            className={`inline-flex shrink-0 items-center justify-center rounded-lg transition-colors duration-150 ${active ? "bg-[var(--press)] text-[var(--text)]" : "text-[var(--mute)] hover:bg-[var(--tint)] hover:text-[var(--text)]"} ${className}`}
            style={{ width: size, height: size }}
        >
            <Icon size={Math.round(size / 2)} strokeWidth={stroke} aria-hidden />
        </button>
    );
}

/** A switch between a few views: Rows, Structure, SQL. The chosen one sits on a raised chip. */
export function Segmented<T extends string>({ options, value, onChange, label, size = "md" }: { options: { id: T; label: React.ReactNode }[]; value: T; onChange: (id: T) => void; label: string; size?: "sm" | "md" }) {
    return (
        <div role="tablist" aria-label={label} className={`inline-flex shrink-0 items-center rounded-[9px] p-0.5 ${size === "sm" ? "h-7" : "h-8"}`} style={{ background: "rgba(255,255,255,0.045)" }}>
            {options.map((option) => {
                const on = option.id === value;
                return (
                    <button
                        key={option.id}
                        type="button"
                        role="tab"
                        aria-selected={on}
                        onClick={() => onChange(option.id)}
                        className={`h-full rounded-[7px] px-2.5 transition-colors duration-150 ${size === "sm" ? "text-[12px]" : "text-[12.5px]"} ${on ? "bg-white/[0.1] text-[var(--text)] shadow-[0_1px_2px_rgba(0,0,0,0.3)]" : "text-[var(--mute)] hover:text-[var(--text)]"}`}
                    >
                        {option.label}
                    </button>
                );
            })}
        </div>
    );
}

export function Switch({ on, onChange, label, disabled = false }: { on: boolean; onChange: (on: boolean) => void; label: string; disabled?: boolean }) {
    return (
        <button
            type="button"
            role="switch"
            aria-checked={on}
            aria-label={label}
            disabled={disabled}
            onClick={() => onChange(!on)}
            className="relative h-[18px] w-[30px] shrink-0 rounded-full transition-colors duration-150 disabled:opacity-40"
            style={{ background: on ? g.green : "rgba(255,255,255,0.14)" }}
        >
            <span className="absolute top-[2px] size-[14px] rounded-full bg-white shadow transition-[left] duration-150" style={{ left: on ? 14 : 2 }} />
        </button>
    );
}

/** A text field with a quiet icon. */
export function Field({ icon: Icon = Search, className = "", inputClassName = "", ...rest }: { icon?: LucideIcon | null; inputClassName?: string } & React.InputHTMLAttributes<HTMLInputElement>) {
    return (
        <label className={`flex h-8 items-center gap-2 rounded-[9px] px-2.5 shadow-[0_0_0_1px_rgba(255,255,255,0)] transition-shadow duration-150 focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.18)] ${className}`} style={{ background: "rgba(255,255,255,0.05)" }}>
            {Icon ? <Icon size={14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden /> : null}
            <input {...rest} className={`min-w-0 flex-1 bg-transparent text-[13px] outline-none placeholder:text-[var(--mute)] ${inputClassName}`} style={{ color: g.text }} />
        </label>
    );
}

export function Kbd({ children }: { children: React.ReactNode }) {
    return <kbd className="inline-flex h-[19px] min-w-[19px] items-center justify-center rounded-[5px] bg-white/[0.07] px-1.5 font-system text-[11px] leading-none text-[var(--soft)]">{children}</kbd>;
}

/** A small rounded label with a tone. */
export function Badge({ children, tone = "neutral", className = "" }: { children: React.ReactNode; tone?: "neutral" | "green" | "orange" | "red" | "blue"; className?: string }) {
    const tones = { neutral: [g.soft, "rgba(255,255,255,0.06)"], green: [g.green, "rgba(123,197,143,0.12)"], orange: [g.apricot, "rgba(242,166,90,0.13)"], red: [g.red, "rgba(229,133,123,0.13)"], blue: [hues[0], "rgba(143,184,232,0.12)"] } as const;
    const [color, background] = tones[tone];
    return (
        <span className={`inline-flex h-5 shrink-0 items-center rounded-[6px] px-1.5 text-[11.5px] font-medium ${className}`} style={{ color, background }}>
            {children}
        </span>
    );
}

/** A working sign: three soft dots, for a walk or a run in progress. */
export function Working({ label }: { label: string }) {
    return (
        <span role="status" aria-label={label} className="inline-flex items-center gap-[3px]">
            {[0, 1, 2].map((dot) => (
                <span key={dot} className="ide-pulse size-[4px] rounded-full" style={{ background: g.soft, animationDelay: `${dot * 160}ms` }} />
            ))}
        </span>
    );
}

/** A thin bar of progress or of a share. */
export function Meter({ value, color = g.soft, className = "h-1", track = "rgba(255,255,255,0.07)" }: { value: number; color?: string; className?: string; track?: string }) {
    return (
        <span className={`block overflow-hidden rounded-full ${className}`} style={{ background: track }}>
            <span className="block h-full rounded-full transition-[width] duration-300" style={{ width: `${Math.max(0, Math.min(1, value)) * 100}%`, background: color }} />
        </span>
    );
}

/** What a view says when it has nothing to show, with the way forward. */
export function Empty({ title, detail, action }: { title: string; detail?: string; action?: React.ReactNode }) {
    return (
        <div className="flex flex-col items-center justify-center px-8 py-12 text-center">
            <p className="text-[14px] font-medium" style={{ color: g.text }}>
                {title}
            </p>
            {detail ? (
                <p className="mt-1.5 max-w-[46ch] text-[13px] leading-[1.55]" style={{ color: g.mute }}>
                    {detail}
                </p>
            ) : null}
            {action ? <div className="mt-4">{action}</div> : null}
        </div>
    );
}

// Floating: menus, popovers, sheets ---------------------------------------------------------------------------------

/** Closes on a click outside and on Escape. */
export function useDismiss<T extends HTMLElement>(open: boolean, close: () => void) {
    const ref = useRef<T>(null);
    useEffect(() => {
        if (!open) return;
        const onPointer = (event: PointerEvent) => {
            if (ref.current && !ref.current.contains(event.target as Node)) close();
        };
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape") close();
        };
        window.addEventListener("pointerdown", onPointer, true);
        window.addEventListener("keydown", onKey);
        return () => {
            window.removeEventListener("pointerdown", onPointer, true);
            window.removeEventListener("keydown", onKey);
        };
    }, [open, close]);
    return ref;
}

/** A menu drawn on the window, under the element that opened it, so a panel's edge never cuts it. */
export function Menu({ anchor, onClose, children, width = 232, align = "left" }: { anchor: DOMRect; onClose: () => void; children: React.ReactNode; width?: number; align?: "left" | "right" }) {
    const ref = useDismiss<HTMLDivElement>(true, onClose);
    const reduced = useReducedMotion();
    const left = align === "right" ? Math.max(8, anchor.right - width) : Math.min(anchor.left, window.innerWidth - width - 8);
    const below = anchor.bottom + 6;
    const top = below + 320 > window.innerHeight ? Math.max(8, anchor.top - 6 - 320) : below;
    return createPortal(
        <motion.div
            ref={ref}
            role="menu"
            initial={reduced ? false : { opacity: 0, y: -4 }}
            animate={{ opacity: 1, y: 0 }}
            transition={{ duration: 0.14, ease }}
            className="fixed z-[200] max-h-[320px] overflow-y-auto rounded-[12px] p-1.5"
            style={{ left, top, width, background: g.menu, boxShadow: floatShadow, ...dataVars }}
        >
            {children}
        </motion.div>,
        document.body,
    );
}

export function MenuItem({ onClick, children, selected = false, danger = false, hint }: { onClick: () => void; children: React.ReactNode; selected?: boolean; danger?: boolean; hint?: React.ReactNode }) {
    return (
        <button type="button" role="menuitem" onClick={onClick} className="flex min-h-8 w-full items-center gap-2.5 rounded-lg px-2.5 py-1 text-left text-[13px] transition-colors duration-100 hover:bg-white/[0.06]" style={{ color: danger ? g.red : g.text }}>
            <span className="min-w-0 flex-1 truncate">{children}</span>
            {hint ? (
                <span className="shrink-0 text-[12px]" style={{ color: g.mute }}>
                    {hint}
                </span>
            ) : null}
            {selected ? <Check size={14} strokeWidth={2} className="shrink-0" style={{ color: g.soft }} aria-hidden /> : null}
        </button>
    );
}

export function MenuLabel({ children }: { children: React.ReactNode }) {
    return (
        <div className="px-2.5 pb-1 pt-2 text-[12px]" style={{ color: g.mute }}>
            {children}
        </div>
    );
}

/** A button that opens a menu under itself. */
export function MenuButton({ label, children, menu, width, align, className = "" }: { label: string; children: React.ReactNode; menu: (close: () => void) => React.ReactNode; width?: number; align?: "left" | "right"; className?: string }) {
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const close = useCallback(() => setAnchor(null), []);
    return (
        <>
            <button
                type="button"
                aria-label={label}
                aria-haspopup="menu"
                aria-expanded={anchor !== null}
                onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())}
                className={`inline-flex shrink-0 items-center gap-1.5 rounded-lg transition-colors duration-150 hover:bg-[var(--tint)] aria-expanded:bg-[var(--tint)] ${className}`}
            >
                {children}
            </button>
            {anchor ? (
                <Menu anchor={anchor} onClose={close} width={width} align={align}>
                    {menu(close)}
                </Menu>
            ) : null}
        </>
    );
}

/** A sheet over the page, for a decision: "Review 3 changes", "Delete 12,408 files?". Escape closes it. */
export function Sheet({ title, detail, onClose, children, actions, width = 560, danger = false }: { title: string; detail?: React.ReactNode; onClose: () => void; children?: React.ReactNode; actions: React.ReactNode; width?: number; danger?: boolean }) {
    const ref = useDismiss<HTMLDivElement>(true, onClose);
    const reduced = useReducedMotion();
    return createPortal(
        <div className="fixed inset-0 z-[150] flex items-start justify-center bg-[rgba(10,10,9,0.55)] pt-[12vh]" style={dataVars}>
            <motion.div
                ref={ref}
                role="dialog"
                aria-modal="true"
                aria-label={title}
                initial={reduced ? false : { opacity: 0, y: -8, scale: 0.99 }}
                animate={{ opacity: 1, y: 0, scale: 1 }}
                transition={{ duration: 0.16, ease }}
                className="max-h-[76vh] overflow-hidden rounded-[16px]"
                style={{ width, background: g.menu, boxShadow: danger ? `0 0 0 1px rgba(229,133,123,0.35), ${floatShadow}` : floatShadow, color: g.text }}
            >
                <div className="flex items-start gap-3 px-5 pb-3 pt-4">
                    <div className="min-w-0 flex-1">
                        <h2 className="text-[15px] font-semibold tracking-[-0.01em]">{title}</h2>
                        {detail ? (
                            <div className="mt-1 text-[13px] leading-[1.55]" style={{ color: g.soft }}>
                                {detail}
                            </div>
                        ) : null}
                    </div>
                    <IconButton label="Close" icon={X} onClick={onClose} />
                </div>
                {children ? <div className="max-h-[50vh] overflow-y-auto px-5 pb-2">{children}</div> : null}
                <div className="flex items-center justify-end gap-2 px-5 pb-4 pt-3">{actions}</div>
            </motion.div>
        </div>,
        document.body,
    );
}

/** The toast of the Data area, at the bottom center. Mount once per page (DataShell does). */
export function Toast() {
    const current = useToast();
    const [shown, setShown] = useState<typeof current>(null);
    useEffect(() => {
        if (!current) return;
        setShown(current);
        const id = setTimeout(() => setShown(null), 3000);
        return () => clearTimeout(id);
    }, [current]);
    return (
        <AnimatePresence>
            {shown ? (
                <motion.div key={shown.key} role="status" initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: 8 }} transition={{ duration: 0.16, ease }} className="pointer-events-none fixed bottom-6 left-1/2 z-[300] -translate-x-1/2 rounded-[10px] px-3.5 py-2 text-[13px]" style={{ background: g.menu, boxShadow: floatShadow, color: g.text }}>
                    {shown.text}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

// Send to agent (12.4) ----------------------------------------------------------------------------------------------

const tagIcon: Record<AgentTag["kind"], LucideIcon> = { structure: Table2, rows: Table2, "redis-key": KeyRound, object: ArrowUpRight, job: Info, chart: Sparkles, shape: Braces, points: Sparkles, query: Variable };

/** A tag as it sits in the composer and in a sent message: `fights: structure`. */
export function AgentTagChip({ tag, onRemove }: { tag: AgentTag; onRemove?: () => void }) {
    const Icon = tagIcon[tag.kind];
    return (
        <span title={tag.detail} className="inline-flex h-6 max-w-full items-center gap-1.5 rounded-[7px] pl-1.5 pr-2 text-[12.5px]" style={{ background: "rgba(255,255,255,0.07)", color: g.text }}>
            <Icon size={13} strokeWidth={stroke} className="shrink-0" style={{ color: g.soft }} aria-hidden />
            <span className="truncate">{tag.label}</span>
            {onRemove ? (
                <button type="button" aria-label={`Remove ${tag.label}`} onClick={onRemove} className="-mr-1 flex size-4 items-center justify-center rounded text-[var(--mute)] hover:text-[var(--text)]">
                    <X size={11} strokeWidth={2} />
                </button>
            ) : null}
        </span>
    );
}

/**
 * "Send to agent". On a Production connection it first says that the rows go to the model vendor (12.4).
 * `children` overrides the label.
 */
export function SendToAgent({ tag, tagOf, production = false, tone = "quiet", size = "sm", children, className }: { tag?: AgentTag; tagOf?: () => AgentTag; production?: boolean; tone?: ButtonTone; size?: "sm" | "md"; children?: React.ReactNode; className?: string }) {
    const [asking, setAsking] = useState(false);
    const send = () => {
        const value = tag ?? tagOf?.();
        if (value) sendToAgent(value);
    };
    return (
        <>
            <Button tone={tone} size={size} icon={Sparkles} className={className} onClick={() => (production ? setAsking(true) : send())}>
                {children ?? "Send to agent"}
            </Button>
            {asking ? (
                <Sheet
                    title="Send Production data to the agent?"
                    detail={
                        <>
                            These rows leave the Production database and go to {modelVendor.vendor}, the vendor of {modelVendor.model}, as part of the chat. Names, emails and notes in them go too.
                        </>
                    }
                    onClose={() => setAsking(false)}
                    danger
                    width={460}
                    actions={
                        <>
                            <Button tone="ghost" onClick={() => setAsking(false)}>
                                Cancel
                            </Button>
                            <Button
                                tone="danger"
                                onClick={() => {
                                    setAsking(false);
                                    send();
                                }}
                            >
                                Send to {modelVendor.vendor}
                            </Button>
                        </>
                    }
                />
            ) : null}
        </>
    );
}

// Cells (12.2, 16.4) -------------------------------------------------------------------------------------------------

/** NULL, in grey italic, the same everywhere. */
export function Null() {
    return (
        <span className="italic" style={{ color: g.faint }}>
            NULL
        </span>
    );
}

const isoPattern = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/;

/** A JSON value shown in one line: `{ visibility: "members", … }`. */
export function jsonLine(value: unknown, max = 80): string {
    const text = JSON.stringify(value) ?? "";
    return text.length > max ? `${text.slice(0, max - 1)}…` : text;
}

/**
 * One cell of a grid, drawn by what it holds: NULL, a number, a boolean, a time (local, UTC on hover), JSON on one line,
 * a uuid, long text cut at the edge. Pages draw storage keys, base64 images and foreign keys on top of this.
 */
export function CellValue({ value, type = "" }: { value: Cell | undefined; type?: string }) {
    if (value === null || value === undefined) return <Null />;
    if (typeof value === "boolean")
        return (
            <span className={mono} style={{ color: value ? g.text : g.mute }}>
                {String(value)}
            </span>
        );
    if (typeof value === "number") return <span className="tabular-nums">{type.startsWith("numeric") ? value.toLocaleString("en-US", { minimumFractionDigits: 1, maximumFractionDigits: 1 }) : value.toLocaleString("en-US")}</span>;
    if (typeof value === "object")
        return (
            <span className={`${mono} text-[0.93em]`} style={{ color: g.soft }}>
                {jsonLine(value)}
            </span>
        );
    if (isoPattern.test(value) && (type.startsWith("timestamp") || type === "" || type.includes("time")))
        return (
            <span title={fmt.utc(value)} className="tabular-nums">
                {fmt.local(value)}
            </span>
        );
    if (type === "uuid")
        return (
            <span className={`${mono} text-[0.93em]`} style={{ color: g.soft }}>
                {value}
            </span>
        );
    return <span>{value}</span>;
}

// The grid ---------------------------------------------------------------------------------------------------------

export type GridColumn<R> = {
    key: string;
    label: string;
    /** Shown under the name, grey (12.2): `uuid`, `timestamptz`, `jsonb`. */
    type?: string;
    width: number;
    align?: "left" | "right";
    render?: (row: R, index: number) => React.ReactNode;
    /** A small mark beside the name: a key for the primary key, an arrow for a foreign key. */
    mark?: React.ReactNode;
};

/** The state of a row with edits waiting for cmd-S (12.3). */
export type RowEdit = "changed" | "new" | "deleted" | undefined;

/**
 * The grid of the Data area: a sticky header with the type under each name, rows of one height, only the rows in view
 * drawn (so 48,210 rows scroll), a selected row, edits in yellow, green and red. Sizes: calm (36 px rows) or dense (28 px).
 */
export function Grid<R>({
    columns,
    rows,
    rowKey,
    selected,
    onSelect,
    density = "calm",
    rowEdit,
    cellEdit,
    sort,
    onSort,
    onEndReached,
    footer,
    stripes = false,
    numbered = false,
    className = "",
}: {
    columns: GridColumn<R>[];
    rows: R[];
    rowKey: (row: R, index: number) => string;
    selected?: string | null;
    onSelect?: (key: string, row: R) => void;
    density?: "calm" | "dense";
    rowEdit?: (row: R, index: number) => RowEdit;
    cellEdit?: (row: R, column: string) => boolean;
    sort?: { key: string; dir: "asc" | "desc" } | null;
    onSort?: (key: string) => void;
    onEndReached?: () => void;
    footer?: React.ReactNode;
    stripes?: boolean;
    numbered?: boolean;
    className?: string;
}) {
    const rowHeight = density === "calm" ? 36 : 28;
    const scroller = useRef<HTMLDivElement>(null);
    const [view, setView] = useState({ top: 0, height: 800 });
    useLayoutEffect(() => {
        const element = scroller.current;
        if (!element) return;
        const update = () => setView({ top: element.scrollTop, height: element.clientHeight });
        update();
        element.addEventListener("scroll", update, { passive: true });
        const observer = new ResizeObserver(update);
        observer.observe(element);
        return () => {
            element.removeEventListener("scroll", update);
            observer.disconnect();
        };
    }, []);
    const headerHeight = density === "calm" ? 46 : 40;
    const first = Math.max(0, Math.floor((view.top - headerHeight) / rowHeight) - 20);
    const last = Math.min(rows.length, Math.ceil((view.top + view.height) / rowHeight) + 20);
    const near = last >= rows.length - 30;
    useEffect(() => {
        if (near && onEndReached) onEndReached();
    }, [near, onEndReached]);
    const gutter = numbered ? 52 : 0;
    const width = gutter + columns.reduce((sum, column) => sum + column.width, 0);
    const cellPad = density === "calm" ? "px-3" : "px-2.5";
    return (
        <div ref={scroller} className={`relative min-h-0 overflow-auto [scrollbar-width:thin] ${className}`} role="grid" aria-rowcount={rows.length}>
            <div style={{ width, minWidth: "100%" }}>
                <div className="sticky top-0 z-10 flex" style={{ height: headerHeight, background: g.sheet, boxShadow: `inset 0 -1px 0 ${g.line}` }} role="row">
                    {numbered ? <div className="sticky left-0 shrink-0" style={{ width: gutter, background: g.sheet }} /> : null}
                    {columns.map((column) => {
                        const sorted = sort?.key === column.key ? sort.dir : null;
                        return (
                            <button
                                key={column.key}
                                type="button"
                                role="columnheader"
                                aria-sort={sorted === "asc" ? "ascending" : sorted === "desc" ? "descending" : "none"}
                                onClick={() => onSort?.(column.key)}
                                className={`flex shrink-0 flex-col justify-center ${cellPad} text-left transition-colors duration-150 ${onSort ? "hover:bg-[var(--tint)]" : "cursor-default"} ${column.align === "right" ? "items-end" : ""}`}
                                style={{ width: column.width }}
                            >
                                <span className="flex max-w-full items-center gap-1 text-[12.5px] font-medium" style={{ color: g.text }}>
                                    {column.mark}
                                    <span className="truncate">{column.label}</span>
                                    {sorted ? <span style={{ color: g.soft }}>{sorted === "asc" ? "↑" : "↓"}</span> : null}
                                </span>
                                {column.type && density === "calm" ? (
                                    <span className={`${mono} max-w-full truncate text-[11px]`} style={{ color: g.faint }}>
                                        {column.type}
                                    </span>
                                ) : column.type ? (
                                    <span className={`${mono} max-w-full truncate text-[10.5px] leading-[12px]`} style={{ color: g.faint }}>
                                        {column.type}
                                    </span>
                                ) : null}
                            </button>
                        );
                    })}
                </div>
                <div style={{ height: first * rowHeight }} />
                {rows.slice(first, last).map((row, offset) => {
                    const index = first + offset;
                    const key = rowKey(row, index);
                    const edit = rowEdit?.(row, index);
                    const on = selected === key;
                    const background = edit === "new" ? g.added : edit === "deleted" ? g.deleted : on ? "rgba(255,255,255,0.075)" : stripes && index % 2 ? "rgba(255,255,255,0.018)" : undefined;
                    return (
                        <div
                            key={key}
                            role="row"
                            aria-selected={on || undefined}
                            onClick={() => onSelect?.(key, row)}
                            className={`group flex ${onSelect ? "cursor-default hover:bg-[var(--tint)]" : ""} ${edit === "deleted" ? "line-through decoration-[rgba(229,133,123,0.7)]" : ""}`}
                            style={{ height: rowHeight, background, boxShadow: `inset 0 -1px 0 rgba(255,255,255,0.035)` }}
                        >
                            {numbered ? (
                                <div className="sticky left-0 flex shrink-0 items-center justify-end pr-3 text-[11.5px] tabular-nums" style={{ width: gutter, color: g.faint, background: on ? "#2a2a29" : g.sheet }}>
                                    {index + 1}
                                </div>
                            ) : null}
                            {columns.map((column) => {
                                const changed = cellEdit?.(row, column.key);
                                return (
                                    <div
                                        key={column.key}
                                        role="gridcell"
                                        className={`flex shrink-0 items-center overflow-hidden whitespace-nowrap ${cellPad} ${density === "calm" ? "text-[13px]" : "text-[12.5px]"} ${column.align === "right" ? "justify-end" : ""}`}
                                        style={{ width: column.width, color: g.text, background: changed ? g.changed : undefined, maskImage: column.align === "right" ? undefined : "linear-gradient(to right, #000 calc(100% - 18px), transparent)" }}
                                    >
                                        {column.render ? column.render(row, index) : null}
                                    </div>
                                );
                            })}
                        </div>
                    );
                })}
                <div style={{ height: Math.max(0, rows.length - last) * rowHeight }} />
                {footer}
            </div>
        </div>
    );
}

// Small charts (SVG, no library) ------------------------------------------------------------------------------------

/** A line over time, with a soft area under it. `marks` puts labelled ticks on the x axis. */
export function LineChart({ values, height = 120, color = hues[0], area = true, marks, highlight, className = "", label }: { values: number[]; height?: number; color?: string; area?: boolean; marks?: { index: number; label: string }[]; highlight?: number; className?: string; label: string }) {
    const max = Math.max(...values, 1);
    const width = 600;
    const step = width / Math.max(1, values.length - 1);
    const y = (value: number) => height - 6 - (value / max) * (height - 16);
    const path = values.map((value, index) => `${index ? "L" : "M"}${(index * step).toFixed(1)},${y(value).toFixed(1)}`).join(" ");
    return (
        <svg role="img" aria-label={label} viewBox={`0 0 ${width} ${height + (marks ? 18 : 0)}`} preserveAspectRatio="none" className={`w-full ${className}`} style={{ height: height + (marks ? 18 : 0) }}>
            {area ? <path d={`${path} L${width},${height} L0,${height} Z`} fill={color} opacity={0.12} /> : null}
            <path d={path} fill="none" stroke={color} strokeWidth={1.6} vectorEffect="non-scaling-stroke" strokeLinejoin="round" />
            {highlight !== undefined ? <circle cx={highlight * step} cy={y(values[highlight])} r={3.5} fill={color} vectorEffect="non-scaling-stroke" /> : null}
            {marks?.map((mark) => (
                <text key={mark.index} x={mark.index * step} y={height + 14} fontSize={11} fill={g.mute} textAnchor={mark.index === 0 ? "start" : mark.index >= values.length - 1 ? "end" : "middle"}>
                    {mark.label}
                </text>
            ))}
        </svg>
    );
}

/** Vertical bars, one per value; `lit` marks the bars that count (the partitions a query reads). */
export function Bars({ values, height = 64, color = g.soft, dim = "rgba(255,255,255,0.12)", lit, gap = 2, label, className = "" }: { values: number[]; height?: number; color?: string; dim?: string; lit?: (index: number) => boolean; gap?: number; label: string; className?: string }) {
    const max = Math.max(...values, 1);
    return (
        <div role="img" aria-label={label} className={`flex items-end ${className}`} style={{ height, gap }}>
            {values.map((value, index) => (
                <span key={index} className="min-w-0 flex-1 rounded-t-[2px] transition-colors duration-200" style={{ height: `${Math.max(2, (value / max) * 100)}%`, background: !lit || lit(index) ? color : dim }} />
            ))}
        </div>
    );
}

/** Horizontal bars with a label and a count, for top values and facets. */
export function BarList({ items, color = g.soft, max: givenMax, onPick, format = fmt.int }: { items: { label: string; value: number; tone?: string }[]; color?: string; max?: number; onPick?: (label: string) => void; format?: (n: number) => string }) {
    const max = givenMax ?? Math.max(...items.map((item) => item.value), 1);
    return (
        <ul className="space-y-1">
            {items.map((item) => (
                <li key={item.label}>
                    <button type="button" disabled={!onPick} onClick={() => onPick?.(item.label)} className="group flex w-full items-center gap-2.5 rounded-md py-0.5 text-left text-[12.5px] enabled:hover:bg-[var(--tint)]">
                        <span className="w-[38%] min-w-0 truncate" style={{ color: g.text }}>
                            {item.label}
                        </span>
                        <span className="h-[6px] min-w-0 flex-1 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.05)" }}>
                            <span className="block h-full rounded-full" style={{ width: `${(item.value / max) * 100}%`, background: item.tone ?? color }} />
                        </span>
                        <span className="w-[56px] shrink-0 text-right tabular-nums" style={{ color: g.mute }}>
                            {format(item.value)}
                        </span>
                    </button>
                </li>
            ))}
        </ul>
    );
}

/** A tiny line for a row: the lag of a consumer, the throughput of a queue. */
export function Sparkline({ values, color = g.soft, width = 96, height = 24, label }: { values: number[]; color?: string; width?: number; height?: number; label: string }) {
    const max = Math.max(...values, 1);
    const step = width / Math.max(1, values.length - 1);
    const path = values.map((value, index) => `${index ? "L" : "M"}${(index * step).toFixed(1)},${(height - 2 - (value / max) * (height - 4)).toFixed(1)}`).join(" ");
    return (
        <svg role="img" aria-label={label} width={width} height={height} className="shrink-0 overflow-visible">
            <path d={path} fill="none" stroke={color} strokeWidth={1.4} strokeLinejoin="round" />
        </svg>
    );
}

// The completion menu (12.7, point 5): one menu for every console -------------------------------------------------------

export type CompletionKind = "table" | "view" | "column" | "function" | "keyword" | "value" | "snippet" | "join" | "command" | "key" | "field" | "operator";
export type CompletionItem = {
    id: string;
    kind: CompletionKind;
    /** What the row shows. The typed letters are found in it and drawn in bold. */
    label: string;
    /** What Tab or Return writes. */
    insert: string;
    /** The one quiet fact at the right: a type, a row estimate, the arguments. */
    fact?: string;
    /** A small mark before the fact: an indexed column in WHERE (12.7, point 1). */
    indexed?: boolean;
    /** The side panel of the selected row. */
    detail?: React.ReactNode;
    /** Why it ranks where it does, said quietly: "You used it yesterday". Shown for the selected row. */
    why?: string;
};

const kindIcon: Record<CompletionKind, LucideIcon> = { table: Table2, view: Table2, column: Hash, function: Variable, keyword: Type, value: Braces, snippet: Sparkles, join: ArrowUpRight, command: ChevronRight, key: KeyRound, field: Hash, operator: Braces };
const kindColor: Record<CompletionKind, string> = { table: hues[0], view: hues[0], column: hues[1], function: hues[3], keyword: g.mute, value: hues[2], snippet: hues[4], join: hues[6], command: hues[3], key: hues[2], field: hues[1], operator: g.mute };
export const kindWord: Record<CompletionKind, string> = { table: "Table", view: "View", column: "Column", function: "Function", keyword: "Keyword", value: "Value", snippet: "Snippet", join: "Join", command: "Command", key: "Key", field: "Field", operator: "Operator" };

/** The typed letters, loosely: `fgt` finds `fights`. A name that starts with the letters scores highest. */
export function looseMatch(typed: string, text: string): { score: number; hits: number[] } | null {
    if (!typed) return { score: 0, hits: [] };
    const query = typed.toLowerCase();
    const hay = text.toLowerCase();
    if (hay.startsWith(query)) return { score: 1000 - hay.length, hits: [...query].map((_, i) => i) };
    const at = hay.indexOf(query);
    if (at >= 0) return { score: 600 - at - hay.length * 0.1, hits: [...query].map((_, i) => at + i) };
    const hits: number[] = [];
    let from = 0;
    for (const char of query) {
        const next = hay.indexOf(char, from);
        if (next < 0) return null;
        hits.push(next);
        from = next + 1;
    }
    return { score: 300 - (hits[hits.length - 1] - hits[0]) * 4 - hay.length * 0.1, hits };
}

function Lit({ text, hits }: { text: string; hits: number[] }) {
    const set = new Set(hits);
    return (
        <>
            {[...text].map((char, index) =>
                set.has(index) ? (
                    <span key={index} className="font-semibold" style={{ color: g.text }}>
                        {char}
                    </span>
                ) : (
                    <Fragment key={index}>{char}</Fragment>
                ),
            )}
        </>
    );
}

/**
 * The menu itself: about 8 rows, an icon of the kind, the name with the typed letters in bold, one quiet fact at the
 * right, and a side panel for the selected row. Place it with `style` (a fixed or absolute position under the caret).
 * Keys are the caller's: use `completionKeys` in the editor's onKeyDown.
 */
export function CompletionMenu({ items, index, typed, onPick, onHover, side = true, style, className = "", footer }: { items: CompletionItem[]; index: number; typed: string; onPick: (item: CompletionItem) => void; onHover?: (index: number) => void; side?: boolean; style?: React.CSSProperties; className?: string; footer?: React.ReactNode }) {
    const list = useRef<HTMLDivElement>(null);
    useEffect(() => {
        list.current?.querySelector<HTMLElement>(`[data-index="${index}"]`)?.scrollIntoView({ block: "nearest" });
    }, [index]);
    const current = items[index];
    if (!items.length) return null;
    return (
        <div className={`z-[120] flex items-start gap-1.5 ${className}`} style={style} onMouseDown={(event) => event.preventDefault()}>
            <div className="w-[340px] overflow-hidden rounded-[11px]" style={{ background: g.menu, boxShadow: floatShadow }}>
                <div ref={list} role="listbox" aria-label="Suggestions" className="max-h-[272px] overflow-y-auto p-1">
                    {items.map((item, i) => {
                        const Icon = kindIcon[item.kind];
                        const match = looseMatch(typed, item.label);
                        const on = i === index;
                        return (
                            <div
                                key={item.id}
                                data-index={i}
                                role="option"
                                aria-selected={on}
                                onMouseEnter={() => onHover?.(i)}
                                onClick={() => onPick(item)}
                                className="flex h-[30px] cursor-default items-center gap-2 rounded-[7px] px-2 text-[13px]"
                                style={{ background: on ? "rgba(255,255,255,0.09)" : undefined }}
                            >
                                <Icon size={14} strokeWidth={stroke} className="shrink-0" style={{ color: kindColor[item.kind] }} aria-label={kindWord[item.kind]} />
                                <span className={`min-w-0 flex-1 truncate ${mono} text-[12.5px]`} style={{ color: g.soft }}>
                                    <Lit text={item.label} hits={match?.hits ?? []} />
                                </span>
                                {item.indexed ? (
                                    <span title="Indexed: a filter on it is fast" className="size-[5px] shrink-0 rounded-full" style={{ background: g.green }} />
                                ) : null}
                                {item.fact ? (
                                    <span className="max-w-[44%] shrink-0 truncate text-[11.5px]" style={{ color: g.mute }}>
                                        {item.fact}
                                    </span>
                                ) : null}
                            </div>
                        );
                    })}
                </div>
                {current?.why || footer ? (
                    <div className="flex items-center gap-2 px-3 py-1.5 text-[11.5px]" style={{ color: g.mute, boxShadow: `inset 0 1px 0 ${g.line}` }}>
                        {current?.why ? <span className="min-w-0 flex-1 truncate">{current.why}</span> : <span className="flex-1" />}
                        {footer}
                    </div>
                ) : null}
            </div>
            {side && current?.detail ? (
                <div className="w-[260px] rounded-[11px] p-3 text-[12.5px] leading-[1.5]" style={{ background: g.menu, boxShadow: floatShadow, color: g.soft }}>
                    {current.detail}
                </div>
            ) : null}
        </div>
    );
}

/**
 * The keys of the menu, for the editor's onKeyDown: up and down move, Tab and Return take, Escape closes, ctrl-Space opens.
 * Returns true when it handled the key.
 */
export function completionKeys(event: React.KeyboardEvent, menu: { open: boolean; count: number; index: number; setIndex: (index: number) => void; pick: () => void; close: () => void; openMenu: () => void }): boolean {
    if (event.key === " " && event.ctrlKey) {
        event.preventDefault();
        menu.openMenu();
        return true;
    }
    if (!menu.open || !menu.count) return false;
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
        event.preventDefault();
        const step = event.key === "ArrowDown" ? 1 : -1;
        menu.setIndex((menu.index + step + menu.count) % menu.count);
        return true;
    }
    if (event.key === "Tab" || (event.key === "Enter" && !event.metaKey && !event.ctrlKey && !event.shiftKey)) {
        event.preventDefault();
        menu.pick();
        return true;
    }
    if (event.key === "Escape") {
        event.preventDefault();
        menu.close();
        return true;
    }
    return false;
}

/** Ranks items for the typed letters: the loose match first, then the item's own weight (what the owner uses). */
export function rankItems<T extends { label: string }>(items: T[], typed: string, weight: (item: T) => number = () => 0): T[] {
    return items
        .map((item) => ({ item, match: looseMatch(typed, item.label) }))
        .filter((entry): entry is { item: T; match: { score: number; hits: number[] } } => entry.match !== null)
        .sort((a, b) => b.match.score + weight(b.item) * 40 - (a.match.score + weight(a.item) * 40))
        .map((entry) => entry.item);
}

// Layout helpers ------------------------------------------------------------------------------------------------------

/** A titled block of a page: the title in the page's type, an optional quiet aside at the right. */
export function Section({ title, aside, children, className = "" }: { title: React.ReactNode; aside?: React.ReactNode; children: React.ReactNode; className?: string }) {
    return (
        <section className={className}>
            <div className="mb-2.5 flex items-baseline gap-3">
                <h3 className="text-[13.5px] font-semibold tracking-[-0.005em]" style={{ color: g.text }}>
                    {title}
                </h3>
                {aside ? (
                    <span className="ml-auto text-[12px]" style={{ color: g.mute }}>
                        {aside}
                    </span>
                ) : null}
            </div>
            {children}
        </section>
    );
}

/** Label and value rows, for a side panel: the details of a key, an object, a job. */
export function Facts({ rows, labelWidth = 120 }: { rows: [React.ReactNode, React.ReactNode][]; labelWidth?: number }) {
    return (
        <dl className="grid gap-x-4 gap-y-2 text-[13px]" style={{ gridTemplateColumns: `${labelWidth}px minmax(0,1fr)` }}>
            {rows.map(([label, value], index) => (
                <Fragment key={index}>
                    <dt style={{ color: g.mute }}>{label}</dt>
                    <dd className="min-w-0 break-words" style={{ color: g.text }}>
                        {value}
                    </dd>
                </Fragment>
            ))}
        </dl>
    );
}

/** A code block: SQL, JSON, a stack. Monospaced, soft surface, copy on hover. */
export function CodeBlock({ code, className = "", wrap = false }: { code: string; className?: string; wrap?: boolean }) {
    const [copied, setCopied] = useState(false);
    return (
        <div className={`group relative rounded-[10px] ${className}`} style={{ background: "rgba(255,255,255,0.035)" }}>
            <pre className={`${mono} overflow-auto px-3.5 py-3 text-[length:var(--code-size,12.5px)] leading-[var(--code-leading,20px)] ${wrap ? "whitespace-pre-wrap break-words" : ""}`} style={{ color: g.soft }}>
                {code}
            </pre>
            <button
                type="button"
                onClick={() => {
                    void navigator.clipboard?.writeText(code);
                    setCopied(true);
                    setTimeout(() => setCopied(false), 1200);
                }}
                className="absolute right-2 top-2 rounded-md px-2 py-1 text-[11.5px] opacity-0 transition-opacity duration-150 hover:bg-white/[0.08] focus-visible:opacity-100 group-hover:opacity-100"
                style={{ color: g.soft, background: g.raised }}
            >
                {copied ? "Copied" : "Copy"}
            </button>
        </div>
    );
}

/** The share of a whole, drawn as one bar split in parts (types of a field, memory by prefix). */
export function SplitBar({ parts, height = 8, onPick, label }: { parts: { label: string; share: number; color: string }[]; height?: number; onPick?: (label: string) => void; label: string }) {
    return (
        <div role="img" aria-label={label} className="flex w-full overflow-hidden rounded-full" style={{ height, background: "rgba(255,255,255,0.05)", gap: 2 }}>
            {parts.map((part) => (
                <button
                    key={part.label}
                    type="button"
                    title={`${part.label}: ${(part.share * 100).toFixed(1)} percent`}
                    disabled={!onPick}
                    onClick={() => onPick?.(part.label)}
                    className="h-full transition-opacity duration-150 enabled:hover:opacity-80"
                    style={{ width: `${part.share * 100}%`, minWidth: part.share > 0 ? 4 : 0, background: part.color }}
                />
            ))}
        </div>
    );
}

/** Memo for a value computed from the shared data once per page. */
export function useOnce<T>(make: () => T): T {
    // eslint-disable-next-line react-hooks/exhaustive-deps
    return useMemo(make, []);
}
