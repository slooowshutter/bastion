"use client";

// The layout of the pages: how a page is built, apart from its colors (the theme) and its shapes (tabs, corners).
// Classic is the pages as they were drawn. Notion builds them as Notion does: a title, properties, databases, a side peek,
// callouts (design/notion-layout.md). It lives outside React, so Settings, the theme picker and every page share it.

import { useSyncExternalStore } from "react";

export type LayoutId = "classic" | "notion";
export const layouts: { id: LayoutId; label: string; note: string }[] = [
    { id: "classic", label: "Classic", note: "Cards and panels, as the pages were first drawn." },
    { id: "notion", label: "Notion", note: "Notion's style on our own pages: clean rows, tags, callouts and toggles." },
];

const KEY = "testing-ui.layout";
const listeners = new Set<() => void>();
let chosen: LayoutId | null = null;

const read = (): LayoutId => {
    if (chosen) return chosen;
    const saved = typeof window === "undefined" ? null : window.localStorage.getItem(KEY);
    chosen = saved === "notion" ? "notion" : "classic";
    return chosen;
};

export function setLayout(id: LayoutId) {
    if (read() === id) return;
    chosen = id;
    window.localStorage.setItem(KEY, id);
    listeners.forEach((listener) => listener());
}

export const useLayout = () =>
    useSyncExternalStore(
        (listener) => {
            listeners.add(listener);
            return () => listeners.delete(listener);
        },
        read,
        () => "classic" as LayoutId,
    );
