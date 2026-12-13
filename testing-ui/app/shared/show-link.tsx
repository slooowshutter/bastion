"use client";

// Show links: a link that opens one place of the app and lights up the part that was built, so the owner clicks it
// from a report and sees the change at once (testing-ui/README.md, "Show links"). On the main page only:
//   /?show=settings:machines.load.every          Settings on the section of that setting, its row lit up
//   /?show=settings:machines                     a section of Settings
//   /?show=settings:vault/elevenlabs             a section of Settings, its block "vault-elevenlabs" lit up
//   /?show=dashboard:machines/machines-history   a Dashboard page, and the block with that data-demo lit up
//   /?show=data:postgres                         a page of the Data tab
//   /?show=project:environment                   a tab inside the Settings tab of the dock (the project's settings)
//   /?show=project:project.check                 the Settings tab of the dock, that setting's row lit up
//   /?show=chat:chat-artifact                    the chat that has that block (its tab comes forward), the block lit up
//   /?show=sidebar:group-ui                      the Sidebar (layout notion), its block with that data-demo lit up
//   /?show=artifact:model-race                   that artifact open in its viewer, from the chat in front or Dashboard, Artifacts
//   /?show=feed:feed-header                      the Feed tab of the workspace, its block with that data-demo lit up
// &layout=notion or &layout=classic first picks how the pages are built.

import { useEffect } from "react";
import type { DashboardPageId } from "../dashboard";
import { setLayout } from "../notion-layout/store";
import { openSettings } from "../variants/v11-palette";
import { sections, settingById } from "../variants/v11-settings";
import { isProjectTab, projectTabOf, setProjectTab } from "../variants/v11-project-settings";

type Dock = { api: { panels: { id: string; api: { setActive: () => void } }[] }; openDashboard: (page?: DashboardPageId) => void; openData: (page: string) => void; openProjectSettings: () => void; openFeed: () => void };

/** Waits a frame at a time, up to 8 seconds, for something to exist. */
async function until<T>(find: () => T | null | undefined, ms = 8000): Promise<T | null> {
    const end = performance.now() + ms;
    while (performance.now() < end) {
        const found = find();
        if (found) return found;
        await new Promise((resolve) => requestAnimationFrame(resolve));
    }
    return null;
}

/** Finds a block in a chat: the chat in front first, then each chat tab of the dock brought forward in turn. */
async function inChats<T>(dock: Dock, find: () => T | null): Promise<T | null> {
    const found = await until(find, 1200);
    if (found) return found;
    for (const panel of dock.api.panels.filter((item) => item.id.startsWith("chat:"))) {
        panel.api.setActive();
        const there = await until(find, 1200);
        if (there) return there;
    }
    return null;
}

/**
 * An accent ring that pulses three times, then fades. Web Animations, so a render of React never cuts it short.
 * `around`: a block with no padding of its own gets its ring and its wash 8 px outside it, with round corners.
 */
function lightUp(element: HTMLElement, around: boolean) {
    const accent = getComputedStyle(document.documentElement).getPropertyValue("--theme-accent").trim() || "#5b9be6";
    const tint = (share: number) => `color-mix(in srgb, ${accent} ${share}%, transparent)`;
    const ring = (edge: number, wash: number): Keyframe =>
        around
            ? { borderRadius: "10px", backgroundColor: tint(wash), boxShadow: `0 0 0 8px ${tint(wash)}`, outline: `2px solid ${tint(edge)}`, outlineOffset: "8px" }
            : { backgroundColor: tint(wash), boxShadow: `inset 0 0 0 2px ${tint(edge)}` };
    const still = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    const frames = still ? [ring(100, 8), ring(100, 8), ring(0, 0)] : [ring(0, 0), ring(100, 10), ring(45, 4), ring(100, 10), ring(45, 4), ring(100, 10), ring(0, 0)];
    element.animate(frames, { duration: still ? 2400 : 3400, easing: "ease-in-out" });
}

export async function show(link: string) {
    const at = link.indexOf(":");
    const place = at < 0 ? link : link.slice(0, at);
    const rest = at < 0 ? "" : link.slice(at + 1);

    if (place === "settings") {
        // settings:vault/elevenlabs opens the section on its block with data-demo "vault-elevenlabs".
        const [name, block] = rest.split("/");
        const setting = settingById.get(name);
        const section = setting?.section ?? sections.find((item) => item.id === name)?.id;
        if (!section) throw new Error(`no setting or section of Settings is called "${name}"`);
        openSettings(section, setting?.id);
        if (block) {
            const target = await until(() => document.querySelector<HTMLElement>(`[data-demo="${CSS.escape(`${section}-${block}`)}"]`));
            if (!target) throw new Error(`no block "${section}-${block}" in Settings`);
            target.scrollIntoView({ block: "center" });
            window.setTimeout(() => lightUp(target, false), 350);
            return;
        }
        if (!setting) return;
        const row = await until(() => document.getElementById(`v11-setting-${setting.id}`));
        if (!row) throw new Error(`the row of "${setting.id}" did not appear`);
        // Settings scrolls the row into view first.
        window.setTimeout(() => lightUp(row, false), 350);
        return;
    }

    const dock = await until(() => (window as unknown as { __dock?: Dock }).__dock);
    if (!dock) throw new Error("the window did not open");
    if (place === "project") {
        const setting = settingById.get(rest);
        const tab = setting ? projectTabOf(setting) : rest || "general";
        if (!tab || !isProjectTab(tab)) throw new Error(`"${rest}" is not a tab or a setting of the Settings tab`);
        dock.openProjectSettings();
        setProjectTab(tab);
        const target = await until(() => (setting ? document.getElementById(`v11-tab-setting-${setting.id}`) : document.querySelector<HTMLElement>(`[data-demo="project-${tab}"]`)));
        if (!target) throw new Error(`the Settings tab did not show "${rest}"`);
        window.setTimeout(() => lightUp(target, Boolean(setting)), 350);
        return;
    }
    if (place === "sidebar") {
        // The Sidebar is the Notion layout's: sidebar:group-ui, sidebar:sidebar-group-by, sidebar:ws-strava.
        const target = await until(() => document.querySelector<HTMLElement>(`[data-demo="${CSS.escape(rest || "workspaces")}"]`));
        if (!target) throw new Error(`no block "${rest}" in the Sidebar: add &layout=notion`);
        target.scrollIntoView({ block: "nearest" });
        window.setTimeout(() => lightUp(target, false), 350);
        return;
    }
    if (place === "artifact") {
        const find = () => document.querySelector<HTMLButtonElement>(`[data-artifact="${CSS.escape(rest)}"] button[aria-label^="Open"]`);
        // In the chat in front, or else on Dashboard, Artifacts, where every saved one is.
        if (!(await inChats(dock, find))) dock.openDashboard("artifacts");
        const open = await until(find);
        if (!open) throw new Error(`no artifact "${rest}" in the chat in front or in Dashboard, Artifacts`);
        open.scrollIntoView({ block: "center" });
        open.click();
        return;
    }
    if (place === "feed") {
        dock.openFeed();
        const target = await until(() => document.querySelector<HTMLElement>(`[data-demo="${CSS.escape(rest || "feed")}"]`));
        if (!target) throw new Error(`no block "${rest}" in the Feed tab`);
        target.scrollIntoView({ block: "nearest" });
        window.setTimeout(() => lightUp(target, Boolean(rest)), 450);
        return;
    }
    if (place === "chat") {
        const target = await inChats(dock, () => document.querySelector<HTMLElement>(`[data-demo="${CSS.escape(rest || "chat-artifact")}"]`));
        if (!target) throw new Error(`no block "${rest}" in a chat of the workspace in front`);
        target.scrollIntoView({ block: "center", behavior: "smooth" });
        window.setTimeout(() => lightUp(target, true), 500);
        return;
    }
    const [page, block] = rest.split("/");
    if (place === "dashboard") dock.openDashboard((page || undefined) as DashboardPageId | undefined);
    else if (place === "data") dock.openData(page);
    else throw new Error(`no place is called "${place}": use settings, project, chat, sidebar, artifact, feed, dashboard or data`);
    if (!block) return;
    const target = await until(() => document.querySelector<HTMLElement>(`[data-demo="${CSS.escape(block)}"]`));
    if (!target) throw new Error(`no block "${block}" on ${place} ${page}`);
    target.scrollIntoView({ block: "center", behavior: "smooth" });
    window.setTimeout(() => lightUp(target, true), 500);
}

/** Reads ?show= and &layout= once, when the window opens. */
export function ShowLink() {
    useEffect(() => {
        const params = new URLSearchParams(window.location.search);
        const layout = params.get("layout");
        if (layout === "notion" || layout === "classic") setLayout(layout);
        const link = params.get("show");
        if (link) show(link).catch((error: unknown) => console.error(`Show link "${link}" failed:`, error));
    }, []);
    return null;
}
