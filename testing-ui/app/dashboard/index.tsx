"use client";

// The Dashboard tab of the dock: every workspace, agent and Mac on one page. This file is the contract with the dock
// (v11-graphite-dock.tsx) and with the landing page; the pages themselves live in ./pages.

import { useSyncExternalStore } from "react";

export type DashboardPageId = "overview" | "needs-you" | "agents" | "projects" | "machines" | "security" | "tools" | "habits" | "usage" | "memory" | "bookmarks" | "artifacts";

export const dashboardPages: { id: DashboardPageId; title: string }[] = [
    { id: "overview", title: "Overview" },
    { id: "needs-you", title: "Needs you" },
    { id: "agents", title: "Agents" },
    { id: "projects", title: "Projects" },
    { id: "machines", title: "Machines" },
    { id: "security", title: "Security" },
    { id: "tools", title: "Tools" },
    { id: "habits", title: "Habits" },
    { id: "usage", title: "Usage" },
    { id: "memory", title: "Memory" },
    { id: "bookmarks", title: "Bookmarks" },
    { id: "artifacts", title: "Artifacts" },
];

// The page in front, outside React so the dock, the palette and the landing page's tour can all set it.
const KEY = "testing-ui.dashboard.page";
let page: DashboardPageId | null = null;
const listeners = new Set<() => void>();
const read = (): DashboardPageId => {
    if (page) return page;
    const saved = typeof window === "undefined" ? null : window.localStorage.getItem(KEY);
    page = dashboardPages.some((item) => item.id === saved) ? (saved as DashboardPageId) : "overview";
    return page;
};
export function setDashboardPage(id: DashboardPageId) {
    if (!dashboardPages.some((item) => item.id === id) || read() === id) return;
    page = id;
    window.localStorage.setItem(KEY, id);
    listeners.forEach((listener) => listener());
}
export const useDashboardPage = () =>
    useSyncExternalStore(
        (listener) => {
            listeners.add(listener);
            return () => listeners.delete(listener);
        },
        read,
        () => "overview" as DashboardPageId,
    );

export { DashboardView } from "./shell";
