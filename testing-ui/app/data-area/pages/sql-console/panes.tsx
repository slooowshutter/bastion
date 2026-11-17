"use client";

// Small layout helpers the five variants share: the width of a box, a split that is dragged and kept, and the tabs of
// the output pane.

import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import { g } from "../../kit";
import type { Pane } from "./presets";

/** The width of a box, live. */
export function useWidth<T extends HTMLElement>(): [React.RefObject<T | null>, number] {
    const ref = useRef<T>(null);
    const [width, setWidth] = useState(1200);
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const read = () => setWidth(element.clientWidth);
        read();
        const observer = new ResizeObserver(read);
        observer.observe(element);
        return () => observer.disconnect();
    }, []);
    return [ref, width];
}

/** A split between two panes: a share of the box, dragged with its handle and kept across reloads. */
export function useSplit(key: string, initial: number, min = 0.2, max = 0.8) {
    const storageKey = `data.sql-console.${key}`;
    const [share, setShare] = useState(initial);
    useEffect(() => {
        const saved = Number(localStorage.getItem(storageKey));
        if (saved >= min && saved <= max) setShare(saved);
    }, [storageKey, min, max]);
    const box = useRef<HTMLDivElement>(null);
    const start = useCallback(
        (axis: "x" | "y") => (event: React.PointerEvent) => {
            const element = box.current;
            if (!element) return;
            event.preventDefault();
            const rect = element.getBoundingClientRect();
            const move = (next: PointerEvent) => {
                const value = axis === "x" ? (next.clientX - rect.left) / rect.width : (next.clientY - rect.top) / rect.height;
                const clamped = Math.max(min, Math.min(max, value));
                setShare(clamped);
                localStorage.setItem(storageKey, String(clamped));
            };
            const up = () => {
                window.removeEventListener("pointermove", move);
                window.removeEventListener("pointerup", up);
                document.body.style.cursor = "";
            };
            document.body.style.cursor = axis === "x" ? "col-resize" : "row-resize";
            window.addEventListener("pointermove", move);
            window.addEventListener("pointerup", up);
        },
        [max, min, storageKey],
    );
    return { box, share, start };
}

/** The handle between two panes: a quiet line that brightens under the pointer. */
export function Handle({ axis, onPointerDown, label }: { axis: "x" | "y"; onPointerDown: (event: React.PointerEvent) => void; label: string }) {
    return (
        <div
            role="separator"
            aria-label={label}
            aria-orientation={axis === "x" ? "vertical" : "horizontal"}
            onPointerDown={onPointerDown}
            className={`group relative z-[3] shrink-0 ${axis === "x" ? "w-[9px] -mx-[4px] cursor-col-resize" : "h-[9px] -my-[4px] cursor-row-resize"}`}
        >
            <span className={`absolute rounded-full transition-colors duration-150 group-hover:bg-white/[0.22] ${axis === "x" ? "inset-y-0 left-[4px] w-px" : "inset-x-0 top-[4px] h-px"}`} style={{ background: g.line }} />
        </div>
    );
}

export const paneOptions: { id: Pane; label: string }[] = [
    { id: "results", label: "Results" },
    { id: "plan", label: "Plan" },
    { id: "history", label: "History" },
];

/** Tabs as words, the chosen one in full white with a short line under it: for the side-by-side pane. */
export function WordTabs({ value, onChange, options, label }: { value: Pane; onChange: (pane: Pane) => void; options: { id: Pane; label: string }[]; label: string }) {
    return (
        <div role="tablist" aria-label={label} className="flex items-center gap-4">
            {options.map((option) => {
                const on = option.id === value;
                return (
                    <button key={option.id} type="button" role="tab" aria-selected={on} onClick={() => onChange(option.id)} className="relative h-9 text-[13px] transition-colors duration-150 hover:text-[var(--text)]" style={{ color: on ? g.text : g.mute, fontWeight: on ? 500 : 400 }}>
                        {option.label}
                        <span className="absolute inset-x-0 bottom-[3px] h-[2px] rounded-full transition-opacity duration-150" style={{ background: g.text, opacity: on ? 0.9 : 0 }} />
                    </button>
                );
            })}
        </div>
    );
}
