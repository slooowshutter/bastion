"use client";

// Home is a place, not a tab: while it is on, everything right of the Sidebar is Home, and the tabs, tools and terminals
// of the workspace wait behind it as they were. Picking a workspace turns it off. Kept for the session only, so a reload
// (and the landing page's frame) always opens on the workspace.

import { useSyncExternalStore } from "react";

let on = false;
const listeners = new Set<() => void>();

export function setHomeMode(next: boolean) {
    if (on === next) return;
    on = next;
    listeners.forEach((listener) => listener());
}

export const useHomeMode = () =>
    useSyncExternalStore(
        (listener) => {
            listeners.add(listener);
            return () => listeners.delete(listener);
        },
        () => on,
        () => false,
    );
