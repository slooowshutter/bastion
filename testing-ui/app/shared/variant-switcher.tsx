"use client";

import { AnimatePresence, motion, useMotionValue, useReducedMotion } from "framer-motion";
import { Check, ChevronDown, ChevronLeft, ChevronRight, SlidersHorizontal } from "lucide-react";
import { useEffect, useRef, useState, useSyncExternalStore } from "react";

type Item = { id: string; name: string; note: string; swatches?: string[] };
type Entry = { feature: string; label: string; items: Item[]; activeId: string; onSelect: (id: string) => void };

const DRAG_THRESHOLD = 6;
const POS_KEY = "pickers.trayPos";

/** What a picker is about, when it gives no label of its own. */
const fallbackLabels: Record<string, string> = { "bastion-ui": "Code colors", landing: "Look" };
const labelOf = (feature: string, label?: string) => (label === "Bar" ? "Status bar" : label) ?? fallbackLabels[feature] ?? (feature.startsWith("data.") ? "Data page" : "Design");

// Every picker of the page, in the order they appeared. They show in one tray, drawn by the first of them.
const entries = new Map<string, Entry>();
const listeners = new Set<() => void>();
let version = 0;
const notify = () => {
    version += 1;
    listeners.forEach((listener) => listener());
};
const subscribe = (listener: () => void) => {
    listeners.add(listener);
    return () => listeners.delete(listener);
};

/**
 * A picker of design variants, for development builds only. It no longer floats by itself: every picker of the page
 * joins one tray at the bottom right, one button that opens a list of them all (theme, status bar, code colors, the
 * Data page in front...). Each row steps with its arrows, or opens its full list.
 */
export function VariantSwitcher({
    feature,
    items,
    activeId,
    onSelect,
    label,
}: {
    feature: string;
    items: Item[];
    activeId: string;
    onSelect: (id: string) => void;
    /** Kept for the callers; the tray places every picker. */
    placement?: "default" | "beside" | "third";
    label?: string;
}) {
    const [mounted, setMounted] = useState(false);
    useSyncExternalStore(subscribe, () => version, () => 0);

    useEffect(() => setMounted(true), []);

    // Join the tray, and keep the entry fresh. Only a change that shows wakes the tray.
    useEffect(() => {
        const before = entries.get(feature);
        const next: Entry = { feature, label: labelOf(feature, label), items, activeId, onSelect };
        const shown = (entry?: Entry) => (entry ? `${entry.label}|${entry.activeId}|${entry.items.map((item) => item.id).join(",")}` : "");
        entries.set(feature, next);
        if (shown(before) !== shown(next)) notify();
    });
    useEffect(
        () => () => {
            entries.delete(feature);
            notify();
        },
        [feature],
    );

    if (process.env.NODE_ENV !== "development" || !mounted) return null;
    return entries.keys().next().value === feature ? <Tray /> : null;
}

function Tray() {
    const [open, setOpen] = useState(false);
    const [expanded, setExpanded] = useState<string | null>(null);
    const reduced = useReducedMotion();
    const x = useMotionValue(0);
    const y = useMotionValue(0);
    const pointerStart = useRef<{ x: number; y: number } | null>(null);
    const rootRef = useRef<HTMLDivElement>(null);
    const list = [...entries.values()];

    useEffect(() => {
        const saved = localStorage.getItem(POS_KEY);
        if (!saved) return;
        try {
            const pos = JSON.parse(saved) as { x: number; y: number };
            x.set(pos.x);
            y.set(pos.y);
        } catch (error) {
            console.warn("The saved place of the design tray could not be read, so it sits at the bottom right.", error);
        }
    }, [x, y]);

    useEffect(() => {
        if (!open) return;
        const onPointer = (event: PointerEvent) => {
            if (rootRef.current && !rootRef.current.contains(event.target as Node)) setOpen(false);
        };
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape") setOpen(false);
        };
        window.addEventListener("pointerdown", onPointer);
        window.addEventListener("keydown", onKey);
        return () => {
            window.removeEventListener("pointerdown", onPointer);
            window.removeEventListener("keydown", onKey);
        };
    }, [open]);

    const moved = (event: React.MouseEvent) => {
        const start = pointerStart.current;
        return start ? Math.hypot(event.clientX - start.x, event.clientY - start.y) > DRAG_THRESHOLD : false;
    };

    return (
        <motion.div
            ref={rootRef}
            drag
            dragMomentum={false}
            dragElastic={0}
            onPointerDown={(event) => {
                pointerStart.current = { x: event.clientX, y: event.clientY };
            }}
            onDragEnd={() => localStorage.setItem(POS_KEY, JSON.stringify({ x: x.get(), y: y.get() }))}
            // Above the status bar of v11, whatever its height (it sets --statusbar-h).
            style={{ x, y, bottom: "calc(16px + var(--statusbar-h, 0px))" }}
            className="fixed right-4 z-[1000] select-none font-inter"
        >
            <AnimatePresence>
                {open ? (
                    <motion.div
                        role="dialog"
                        aria-label="Designs"
                        initial={reduced ? false : { opacity: 0, y: 6, scale: 0.98 }}
                        animate={{ opacity: 1, y: 0, scale: 1 }}
                        exit={reduced ? { opacity: 0 } : { opacity: 0, y: 6, scale: 0.98 }}
                        transition={{ duration: reduced ? 0 : 0.14 }}
                        className="absolute bottom-[calc(100%+8px)] right-0 max-h-[72dvh] w-[360px] overflow-y-auto rounded-xl border border-white/10 bg-[#141416]/95 p-1.5 text-[13px] text-white shadow-[0_24px_60px_-12px_rgba(0,0,0,0.7)] backdrop-blur-xl"
                        onPointerDown={(event) => event.stopPropagation()}
                    >
                        {list.map((entry) => (
                            <PickerRow key={entry.feature} entry={entry} expanded={expanded === entry.feature} toggle={() => setExpanded(expanded === entry.feature ? null : entry.feature)} />
                        ))}
                    </motion.div>
                ) : null}
            </AnimatePresence>

            <button
                type="button"
                aria-haspopup="dialog"
                aria-expanded={open}
                aria-label="Designs"
                title="Designs: theme, status bar, code colors and the variants of the page. Drag to move."
                onClick={(event) => {
                    if (!moved(event)) setOpen((value) => !value);
                }}
                className="flex h-9 cursor-grab items-center gap-2 rounded-full border border-white/15 bg-[#141416]/95 pl-3 pr-3.5 text-[12.5px] font-medium text-white shadow-[0_10px_30px_-8px_rgba(0,0,0,0.7)] backdrop-blur-xl transition-colors hover:bg-[#1d1d20] active:cursor-grabbing"
            >
                <SlidersHorizontal className="size-3.5 text-white/70" />
                Designs
                <span className="rounded-full bg-white/10 px-1.5 font-mono text-[11px] tabular-nums text-white/60">{list.length}</span>
            </button>
        </motion.div>
    );
}

/** One picker in the tray: its name, the design in front with arrows to step, and its whole list on a click. */
function PickerRow({ entry, expanded, toggle }: { entry: Entry; expanded: boolean; toggle: () => void }) {
    const reduced = useReducedMotion();
    const listRef = useRef<HTMLDivElement>(null);
    const { items, activeId, onSelect, label } = entry;
    // A long list opens on the design in front, not on the first one.
    useEffect(() => {
        if (expanded) listRef.current?.querySelector('[aria-selected="true"]')?.scrollIntoView({ block: "nearest" });
    }, [expanded]);
    const index = Math.max(0, items.findIndex((item) => item.id === activeId));
    const active = items[index];
    const step = (delta: number) => onSelect(items[(index + delta + items.length) % items.length].id);
    if (!active) return null;
    return (
        <div className={`rounded-lg ${expanded ? "bg-white/[0.04]" : ""}`}>
            <div
                className="flex h-10 items-center gap-1 rounded-lg pl-2.5 pr-1"
                onKeyDown={(event) => {
                    if (event.key === "ArrowLeft") {
                        event.preventDefault();
                        step(-1);
                    }
                    if (event.key === "ArrowRight") {
                        event.preventDefault();
                        step(1);
                    }
                }}
            >
                <button type="button" onClick={toggle} aria-expanded={expanded} className="flex min-w-0 flex-1 items-center gap-2 rounded-md py-1 text-left">
                    <span className="w-[88px] shrink-0 text-[12px] text-white/50">{label}</span>
                    <span className="min-w-0 flex-1 truncate font-medium">{active.name}</span>
                    <span className="shrink-0 font-mono text-[11px] tabular-nums text-white/35">
                        {index + 1}/{items.length}
                    </span>
                    <ChevronDown className={`size-3.5 shrink-0 text-white/40 transition-transform ${expanded ? "rotate-180" : ""}`} />
                </button>
                <button type="button" aria-label={`Previous ${label}`} onClick={() => step(-1)} className="flex size-7 shrink-0 items-center justify-center rounded-md text-white/60 hover:bg-white/10 hover:text-white">
                    <ChevronLeft className="size-4" />
                </button>
                <button type="button" aria-label={`Next ${label}`} onClick={() => step(1)} className="flex size-7 shrink-0 items-center justify-center rounded-md text-white/60 hover:bg-white/10 hover:text-white">
                    <ChevronRight className="size-4" />
                </button>
            </div>
            <AnimatePresence initial={false}>
                {expanded ? (
                    <motion.div role="listbox" aria-label={label} initial={{ height: 0, opacity: 0 }} animate={{ height: "auto", opacity: 1 }} exit={{ height: 0, opacity: 0 }} transition={{ duration: reduced ? 0 : 0.14 }} className="overflow-hidden">
                        <div ref={listRef} className="max-h-[40dvh] overflow-y-auto px-1 pb-1.5">
                            {items.map((item, itemIndex) => {
                                const selected = item.id === activeId;
                                return (
                                    <button
                                        key={item.id}
                                        type="button"
                                        role="option"
                                        aria-selected={selected}
                                        onClick={() => onSelect(item.id)}
                                        className={`flex w-full items-start gap-2.5 rounded-lg px-2 py-1.5 text-left transition-colors ${selected ? "bg-white/10" : "hover:bg-white/[0.06]"}`}
                                    >
                                        <span className="mt-px w-5 shrink-0 text-right font-mono text-[11px] tabular-nums text-white/40">{itemIndex + 1}</span>
                                        <span className="min-w-0 flex-1">
                                            <span className="block font-medium">{item.name}</span>
                                            <span className="block text-[11.5px] leading-snug text-white/50">{item.note}</span>
                                            {item.swatches ? (
                                                <span className="mt-1.5 flex gap-1">
                                                    {item.swatches.map((color, swatchIndex) => (
                                                        <span key={swatchIndex} className="size-2.5 rounded-full" style={{ background: color }} />
                                                    ))}
                                                </span>
                                            ) : null}
                                        </span>
                                        {selected ? <Check className="mt-0.5 size-3.5 shrink-0 text-white/80" /> : null}
                                    </button>
                                );
                            })}
                        </div>
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </div>
    );
}
