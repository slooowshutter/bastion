"use client";

// What every design needs and none should rewrite: sizes that survive a reload, the drag handle
// between two panels, and which panels are open (with the keyboard shortcuts).

import { useEffect, useState } from "react";
import { useIde } from "./ide-state";

/** A value kept in localStorage under `testing-ui.<key>`. Give each design its own key prefix. */
export function useStored<T extends string | number>(key: string, initial: T): [T, (value: T) => void] {
    const [value, setValue] = useState<T>(() => {
        const saved = localStorage.getItem(`testing-ui.${key}`);
        if (saved === null) return initial;
        return (typeof initial === "number" ? Number(saved) || initial : saved) as T;
    });
    useEffect(() => localStorage.setItem(`testing-ui.${key}`, String(value)), [key, value]);
    return [value, setValue];
}

/**
 * The drag handle on a panel edge: 7 pixels wide, invisible until the pointer is on it.
 * Put it inside a `relative` panel and place it over the edge with `className` (for example `-right-[4px]`).
 * `invert` is for a panel that grows when the pointer moves left or up.
 */
export function Sash({ axis, value, set, min, max, invert = false, className, color = "rgba(127,127,127,0.6)" }: { axis: "x" | "y"; value: number; set: (value: number) => void; min: number; max: number; invert?: boolean; className: string; color?: string }) {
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
            className={`group/sash absolute z-30 ${vertical ? "inset-y-0 w-[7px] cursor-col-resize" : "inset-x-0 h-[7px] cursor-row-resize"} ${className}`}
        >
            <div
                className={`absolute rounded-full opacity-0 transition-opacity duration-100 group-hover/sash:opacity-100 group-hover/sash:delay-300 group-active/sash:opacity-100 ${vertical ? "inset-y-0 left-[3px] w-[2px] -translate-x-1/2" : "inset-x-0 top-[3px] h-[2px] -translate-y-1/2"}`}
                style={{ background: color }}
            />
        </div>
    );
}

/**
 * Which panels are open. Cmd-B: workspaces. Cmd-Alt-B: the tools (changes, files, checks, search).
 * Cmd-J: the terminal. Cmd-Shift-F opens the tools, because the search lives there.
 */
export function usePanels(initial: { sidebar?: boolean; tools?: boolean; terminal?: boolean } = {}) {
    const { searchFocusKey } = useIde();
    const [sidebarOpen, setSidebarOpen] = useState(initial.sidebar ?? true);
    const [toolsOpen, setToolsOpen] = useState(initial.tools ?? true);
    const [terminalOpen, setTerminalOpen] = useState(initial.terminal ?? true);

    useEffect(() => {
        if (searchFocusKey > 0) setToolsOpen(true);
    }, [searchFocusKey]);

    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if (!(event.metaKey || event.ctrlKey) || event.shiftKey) return;
            if (event.code === "KeyB" && event.altKey) setToolsOpen((open) => !open);
            else if (event.code === "KeyB") setSidebarOpen((open) => !open);
            else if (event.code === "KeyJ") setTerminalOpen((open) => !open);
            else return;
            event.preventDefault();
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, []);

    return { sidebarOpen, setSidebarOpen, toolsOpen, setToolsOpen, terminalOpen, setTerminalOpen };
}
