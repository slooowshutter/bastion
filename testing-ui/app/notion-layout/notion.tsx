"use client";

// The parts of the Notion layout: Notion's style, our own pages. Tags and statuses, callout cards, buttons, the fold
// triangle, quiet segmented choices, facts, and the fold that opens a row in place. No Notion page header, no database
// table, no side peek: a page is ours, drawn in Notion's language (design/notion-layout.md). Every color comes from the
// theme in front (--theme-*), so the layout wears any theme; the Notion theme makes it Notion's greys and blue.

import { useMemo, type ReactNode } from "react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import type { LucideIcon } from "lucide-react";
import { useThemeLook } from "../variants/theme-explorer";

export const n = {
    text: "var(--theme-text)",
    soft: "var(--theme-soft)",
    faint: "var(--theme-faint)",
    line: "var(--theme-line)",
    tint: "var(--theme-tint)",
    press: "var(--theme-press)",
    accent: "var(--theme-accent)",
    raised: "var(--theme-raised)",
    window: "var(--theme-window)",
};
export const stroke = 1.75;
export const ease: [number, number, number, number] = [0.2, 0, 0, 1];
export const mono = "font-[family-name:var(--code-font,ui-monospace)]";

/** Notion's dark colors of a select option (the fill), of a status (its dot) and of a callout (the wash). */
export const tones = {
    default: { fill: "rgba(255,255,255,0.094)", dot: "#9B9B9B", wash: "rgba(255,255,255,0.035)" },
    gray: { fill: "#4A4A4A", dot: "#9B9B9B", wash: "rgba(155,155,155,0.1)" },
    blue: { fill: "#28456C", dot: "#5B9BE6", wash: "rgba(91,155,230,0.11)" },
    green: { fill: "#2B593F", dot: "#64B886", wash: "rgba(100,184,134,0.1)" },
    orange: { fill: "#854C1D", dot: "#E99A5C", wash: "rgba(233,154,92,0.11)" },
    yellow: { fill: "#89632A", dot: "#E2B455", wash: "rgba(226,180,85,0.1)" },
    red: { fill: "#6E3630", dot: "#EE6F66", wash: "rgba(238,111,102,0.1)" },
    purple: { fill: "#492F64", dot: "#AE85E0", wash: "rgba(174,133,224,0.11)" },
};
export type Tone = keyof typeof tones;

/** The color of text on the accent: white on a deep accent (Notion's blue), the window's color on a light one. */
function useOnAccent() {
    const { colors } = useThemeLook();
    return useMemo(() => {
        const hex = colors.accent.replace("#", "");
        const [r, g, b] = [0, 2, 4].map((at) => parseInt(hex.slice(at, at + 2), 16) / 255).map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
        return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.32 ? colors.window : "#ffffff";
    }, [colors.accent, colors.window]);
}

/** A page that fills its tab and scrolls inside it, using the whole width. */
export function Page({ children, top = 28, footer = 96 }: { children: ReactNode; top?: number; footer?: number }) {
    return (
        <div className="@container h-full overflow-y-auto [scrollbar-width:thin]">
            <div className="w-full px-[clamp(20px,2.5cqw,40px)]" style={{ paddingTop: top, paddingBottom: footer }}>
                {children}
            </div>
        </div>
    );
}

/** A heading of a part of a page, with its count. */
export function Heading({ children, count, className = "mt-9" }: { children: ReactNode; count?: number; className?: string }) {
    return (
        <h2 className={`flex items-baseline gap-2 text-[18px] font-semibold tracking-[-0.01em] ${className}`} style={{ color: n.text }}>
            {children}
            {count !== undefined ? (
                <span className="text-[15px] font-normal tabular-nums" style={{ color: n.faint }}>
                    {count}
                </span>
            ) : null}
        </h2>
    );
}

export function Spinner({ size = 12, label = "Working" }: { size?: number; label?: string }) {
    return (
        <span
            role="img"
            aria-label={label || undefined}
            aria-hidden={label ? undefined : true}
            title={label || undefined}
            className="shrink-0 animate-spin rounded-full border-[1.5px] [animation-duration:1.1s] motion-reduce:animate-none"
            style={{ width: size, height: size, borderColor: "color-mix(in srgb, var(--theme-soft) 30%, transparent)", borderTopColor: n.text }}
        />
    );
}

/** A select option. */
export function Tag({ tone = "default", children }: { tone?: Tone; children: ReactNode }) {
    return (
        <span className="inline-flex h-[21px] max-w-full shrink-0 items-center gap-1 truncate whitespace-nowrap rounded-[4px] px-1.5 text-[13px] leading-none" style={{ background: tones[tone].fill, color: "rgba(255,255,255,0.88)" }}>
            {children}
        </span>
    );
}

/** A status: a round pill with a dot. `busy` turns the dot into a small spinner. */
export function Status({ tone, children, busy = false }: { tone: Tone; children: ReactNode; busy?: boolean }) {
    return (
        <span className="inline-flex h-[21px] shrink-0 items-center gap-1.5 whitespace-nowrap rounded-full pl-2 pr-2.5 text-[13px] leading-none" style={{ background: tones[tone].fill, color: "rgba(255,255,255,0.88)" }}>
            {busy ? <Spinner size={9} label="" /> : <span className="size-[7px] shrink-0 rounded-full" style={{ background: tones[tone].dot }} />}
            {children}
        </span>
    );
}

type ButtonTone = "primary" | "secondary" | "ghost";
export function Button({ tone = "secondary", small = false, icon: Icon, children, className = "", ...rest }: { tone?: ButtonTone; small?: boolean; icon?: LucideIcon; children: ReactNode } & Omit<React.ButtonHTMLAttributes<HTMLButtonElement>, "children">) {
    const onAccent = useOnAccent();
    const look: Record<ButtonTone, { className: string; style: React.CSSProperties }> = {
        primary: { className: "font-medium hover:brightness-110", style: { background: n.accent, color: onAccent } },
        secondary: { className: "hover:bg-[var(--theme-tint)]", style: { color: n.text, boxShadow: `inset 0 0 0 1px ${n.line}` } },
        ghost: { className: "hover:bg-[var(--theme-tint)]", style: { color: n.soft } },
    };
    return (
        <button
            type="button"
            {...rest}
            className={`inline-flex shrink-0 items-center gap-1.5 rounded-[6px] transition-[background-color,filter] duration-100 disabled:pointer-events-none disabled:opacity-45 ${small ? "h-7 px-2.5 text-[13px]" : "h-8 px-3 text-[14px]"} ${look[tone].className} ${className}`}
            style={{ ...look[tone].style, ...rest.style }}
        >
            {Icon ? <Icon size={15} strokeWidth={stroke} className="shrink-0" aria-hidden /> : null}
            {children}
        </button>
    );
}

/** A callout card: an icon on the left, the words, and the actions under them, tinted by its tone. */
export function Callout({ tone = "default", icon, children, actions }: { tone?: Tone; icon: ReactNode; children: ReactNode; actions?: ReactNode }) {
    return (
        <div className="flex gap-3 rounded-[8px] py-3.5 pl-3.5 pr-4" style={{ background: tones[tone].wash, boxShadow: tone === "default" ? `inset 0 0 0 1px ${n.line}` : undefined }}>
            <span className="flex h-6 w-6 shrink-0 items-center justify-center" style={{ color: tones[tone].dot }}>
                {icon}
            </span>
            <div className="min-w-0 flex-1 text-[14.5px] leading-[1.55]" style={{ color: n.text }}>
                {children}
                {actions ? <div className="mt-3 flex flex-wrap items-center gap-2">{actions}</div> : null}
            </div>
        </div>
    );
}

/** Notion's fold: a small filled triangle that turns down when open. */
export function Caret({ open, size = 9 }: { open: boolean; size?: number }) {
    return (
        <span className="flex size-5 shrink-0 items-center justify-center" aria-hidden>
            <svg viewBox="0 0 100 100" width={size} height={size} className={`transition-transform duration-150 ${open ? "rotate-90" : ""}`} style={{ fill: n.soft }}>
                <polygon points="22,12 86,50 22,88" />
            </svg>
        </span>
    );
}

/** Opens a block in place, under what was clicked. */
export function Fold({ open, children }: { open: boolean; children: ReactNode }) {
    const reduce = useReducedMotion();
    return (
        <AnimatePresence initial={false}>
            {open ? (
                <motion.div initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: reduce ? 0 : 0.18, ease }} className="overflow-hidden">
                    {children}
                </motion.div>
            ) : null}
        </AnimatePresence>
    );
}

/** Two or three quiet choices side by side, the one in front lifted. */
export function Segmented<T extends string>({ options, value, onChange, label }: { options: { id: T; label: string }[]; value: T; onChange: (id: T) => void; label: string }) {
    return (
        <div role="radiogroup" aria-label={label} className="flex h-7 items-center rounded-[7px] p-0.5" style={{ background: n.tint }}>
            {options.map((option) => {
                const active = option.id === value;
                return (
                    <button
                        key={option.id}
                        type="button"
                        role="radio"
                        aria-checked={active}
                        onClick={() => onChange(option.id)}
                        className={`h-6 rounded-[5px] px-2.5 text-[13px] transition-colors duration-100 ${active ? "" : "hover:text-[var(--theme-text)]"}`}
                        style={{ background: active ? n.press : undefined, color: active ? n.text : n.soft }}
                    >
                        {option.label}
                    </button>
                );
            })}
        </div>
    );
}

/** What something is, as short facts: a quiet label, then the value. */
export function Facts({ rows }: { rows: [string, ReactNode][] }) {
    return (
        <dl className="grid grid-cols-[112px_minmax(0,1fr)] gap-x-4 gap-y-2 text-[14px]">
            {rows.map(([label, value]) => (
                <div key={label} className="contents">
                    <dt style={{ color: n.soft }}>{label}</dt>
                    <dd className="min-w-0" style={{ color: n.text }}>
                        {value}
                    </dd>
                </div>
            ))}
        </dl>
    );
}
