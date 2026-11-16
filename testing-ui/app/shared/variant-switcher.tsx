"use client";

import { AnimatePresence, motion, useMotionValue, useReducedMotion } from "framer-motion";
import { Check, ChevronLeft, ChevronRight } from "lucide-react";
import { useEffect, useRef, useState } from "react";

type Item = { id: string; name: string; note: string; swatches?: string[] };

const DRAG_THRESHOLD = 6;

/** Floating, draggable picker for design variants. Development builds only. */
export function VariantSwitcher({
    feature,
    items,
    activeId,
    onSelect,
    placement = "default",
    label,
}: {
    feature: string;
    items: Item[];
    activeId: string;
    onSelect: (id: string) => void;
    placement?: "default" | "beside" | "third";
    label?: string;
}) {
    const [mounted, setMounted] = useState(false);
    const [open, setOpen] = useState(false);
    const reduced = useReducedMotion();
    const x = useMotionValue(0);
    const y = useMotionValue(0);
    const pointerStart = useRef<{ x: number; y: number } | null>(null);
    const rootRef = useRef<HTMLDivElement>(null);
    const posKey = `${feature}.switcherPos`;

    useEffect(() => {
        setMounted(true);
        const saved = localStorage.getItem(posKey);
        if (saved) {
            const pos = JSON.parse(saved) as { x: number; y: number };
            x.set(pos.x);
            y.set(pos.y);
        }
    }, [posKey, x, y]);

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

    if (process.env.NODE_ENV !== "development" || !mounted) return null;

    const index = Math.max(0, items.findIndex((item) => item.id === activeId));
    const active = items[index];
    const step = (delta: number) => onSelect(items[(index + delta + items.length) % items.length].id);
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
            onDragEnd={() => localStorage.setItem(posKey, JSON.stringify({ x: x.get(), y: y.get() }))}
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
            initial={reduced ? false : { opacity: 0, y: 12 }}
            animate={{ opacity: 1 }}
            // Above the status bar of v11, whatever its height (it sets --statusbar-h).
            style={{ x, y, bottom: "calc(20px + var(--statusbar-h, 0px))" }}
            className={`fixed z-[1000] select-none font-inter ${placement === "beside" ? "right-[235px]" : placement === "third" ? "right-[450px]" : "right-5"}`}
        >
            <AnimatePresence>
                {open ? (
                    <motion.div
                        role="listbox"
                        aria-label="Designs"
                        initial={reduced ? false : { opacity: 0, y: 6, scale: 0.98 }}
                        animate={{ opacity: 1, y: 0, scale: 1 }}
                        exit={reduced ? { opacity: 0 } : { opacity: 0, y: 6, scale: 0.98 }}
                        transition={{ duration: reduced ? 0 : 0.14 }}
                        className="absolute bottom-[calc(100%+8px)] right-0 max-h-[70dvh] w-[340px] overflow-y-auto rounded-xl border border-white/10 bg-[#141416]/95 p-1.5 text-[13px] text-white shadow-[0_24px_60px_-12px_rgba(0,0,0,0.7)] backdrop-blur-xl"
                    >
                        {items.map((item, itemIndex) => {
                            const selected = item.id === activeId;
                            return (
                                <button
                                    key={item.id}
                                    type="button"
                                    role="option"
                                    aria-selected={selected}
                                    onClick={() => {
                                        onSelect(item.id);
                                        setOpen(false);
                                    }}
                                    className={`flex w-full items-start gap-2.5 rounded-lg px-2.5 py-2 text-left transition-colors ${selected ? "bg-white/10" : "hover:bg-white/[0.06]"}`}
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
                    </motion.div>
                ) : null}
            </AnimatePresence>

            <div className="flex h-9 w-[200px] items-center overflow-hidden rounded-full border border-white/15 bg-[#141416]/95 text-white shadow-[0_10px_30px_-8px_rgba(0,0,0,0.7)] backdrop-blur-xl">
                <button
                    type="button"
                    aria-label="Previous design"
                    onClick={(event) => {
                        if (!moved(event)) step(-1);
                    }}
                    className="flex h-full w-8 shrink-0 items-center justify-center text-white/60 hover:bg-white/10 hover:text-white"
                >
                    <ChevronLeft className="size-4" />
                </button>
                <button
                    type="button"
                    aria-haspopup="listbox"
                    aria-label={label ? `${label}: ${active.name}` : undefined}
                    aria-expanded={open}
                    onClick={(event) => {
                        if (!moved(event)) setOpen((value) => !value);
                    }}
                    className="flex h-full min-w-0 flex-1 cursor-grab items-center justify-center gap-1.5 px-1 text-[12.5px] active:cursor-grabbing"
                >
                    <span className="font-mono text-[11px] tabular-nums text-white/45">
                        {index + 1}/{items.length}
                    </span>
                    <span className="truncate font-medium">{label ? `${label}: ${active.name}` : active.name}</span>
                </button>
                <button
                    type="button"
                    aria-label="Next design"
                    onClick={(event) => {
                        if (!moved(event)) step(1);
                    }}
                    className="flex h-full w-8 shrink-0 items-center justify-center text-white/60 hover:bg-white/10 hover:text-white"
                >
                    <ChevronRight className="size-4" />
                </button>
            </div>
        </motion.div>
    );
}
