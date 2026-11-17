"use client";

// Inside the frame: turns a Shot into the state of the app, and hands the wheel to the page around it.

import { useEffect, useRef } from "react";
import type { DockviewApi } from "dockview-react";
import type { DashboardPageId } from "../dashboard";
import { useIde, type Ide } from "../shared/ide-state";
import { closeOverlays, openPalette, openSettings } from "../variants/v11-palette";
import type { Demo, Shot } from "./shot";

type Dock = { api: DockviewApi; reset: () => void; openData: (page: string) => void; openDashboard: (page?: DashboardPageId) => void };
type Host = Window & { __dock?: Dock; __demo?: Demo };
type Outside = Window & { __landingWheel?: (dy: number) => void; __landingStep?: (direction: number) => void };

const frames = (count: number) => new Promise<void>((resolve) => {
    const step = (left: number) => (left <= 0 ? resolve() : requestAnimationFrame(() => step(left - 1)));
    step(count);
});

export function Bridge() {
    const ide = useIde();
    const latest = useRef<Ide>(ide);
    latest.current = ide;

    useEffect(() => {
        const host = window as Host;
        let run = 0;
        let overlay = "";
        // True once the visitor has pressed something in the app since the tour last set its state: the keys are then theirs.
        let touched = false;

        const apply = async (shot: Shot) => {
            touched = false;
            const mine = ++run;
            const live = () => mine === run;
            const dock = () => host.__dock;
            for (let tries = 0; tries < 120 && !dock() && live(); tries++) await frames(2);
            if (!dock() || !live()) return;

            if (shot.workspace && latest.current.workspace.id !== shot.workspace) {
                latest.current.selectWorkspace(shot.workspace);
                await frames(3);
            }
            if (!live()) return;
            if (shot.fresh) {
                latest.current.resetWorkspace(latest.current.workspace.id);
                await frames(2);
            }
            if (shot.layout === "default") {
                dock()?.reset();
                await frames(2);
            }
            if (!live()) return;

            const api = dock()!.api;
            // A tab the visitor closed comes back with the first layout.
            const wanted = [...(shot.front ?? []), ...(shot.maximize ? [shot.maximize] : [])];
            if (wanted.some((id) => !api.getPanel(id)) && shot.layout !== "default") {
                dock()?.reset();
                await frames(2);
            }
            if (!live()) return;
            if (api.hasMaximizedGroup() && !shot.maximize) api.exitMaximizedGroup();

            const now = latest.current;
            if (shot.change !== undefined && now.selectedChange !== shot.change) now.setSelectedChange(shot.change);
            if (shot.search !== undefined && now.query !== shot.search) now.setQuery(shot.search);
            if (shot.tools) {
                const want = new Set(shot.tools);
                for (const id of new Set([...want, ...now.openTools])) if (want.has(id) !== now.openTools.has(id)) now.toggleTools(id);
            }
            for (const id of shot.front ?? []) api.getPanel(id)?.api.setActive();
            if (shot.file && (now.activeFile !== shot.file.path || !api.getPanel(`file:${shot.file.path}`)?.api.isActive)) {
                now.openFile(shot.file.path, shot.file.line);
                await frames(2);
            }
            if (shot.data) dock()?.openData(shot.data);
            if (shot.dashboard) dock()?.openDashboard(shot.dashboard);
            if (shot.maximize) api.getPanel(shot.maximize)?.api.maximize();

            // The command bar and the Settings window: opened once, then left alone so typing in them is not undone.
            const next = shot.palette !== undefined ? `palette:${shot.palette}` : shot.settings ? `settings:${shot.settings}` : "";
            if (next !== overlay) {
                overlay = next;
                if (shot.palette !== undefined) openPalette(shot.palette);
                else if (shot.settings) openSettings(shot.settings);
                else closeOverlays();
            }
        };

        const demo: Demo = { apply, free: false };
        host.__demo = demo;

        // In the frame the wheel belongs to the page: each push of it is one step of the tour.
        const onWheel = (event: WheelEvent) => {
            const outside = window.parent as Outside;
            if (demo.free || outside === window || !outside.__landingWheel || event.ctrlKey) return;
            event.preventDefault();
            outside.__landingWheel(event.deltaMode === 1 ? event.deltaY * 16 : event.deltaY);
        };
        // A swipe over the app is a step of the page too: one for each swipe.
        let touch: { x: number; y: number } | null = null;
        const onTouchStart = (event: TouchEvent) => {
            touch = !demo.free && event.touches.length === 1 ? { x: event.touches[0].clientX, y: event.touches[0].clientY } : null;
        };
        const onTouchMove = (event: TouchEvent) => {
            const outside = window.parent as Outside;
            if (!touch || demo.free || outside === window) return;
            const dx = event.touches[0].clientX - touch.x;
            const dy = event.touches[0].clientY - touch.y;
            if (Math.abs(dy) < 30 || Math.abs(dy) < Math.abs(dx) * 1.2) return;
            touch = null;
            outside.__landingStep?.(dy < 0 ? 1 : -1);
        };
        // The keys step the page as well. The tour opens windows in the app that take the keyboard (the command bar, Settings):
        // unless the visitor went there to type, an arrow still means "next".
        const onPointerDown = () => {
            touched = true;
        };
        const onKeyDown = (event: KeyboardEvent) => {
            const outside = window.parent as Outside;
            if (demo.free || outside === window || !outside.__landingStep || event.metaKey || event.ctrlKey || event.altKey) return;
            const typing = (event.target as HTMLElement | null)?.closest("input, textarea, select, [contenteditable='true']");
            if (touched && typing) return;
            const key = event.key;
            const direction = key === "ArrowDown" || key === "PageDown" || (key === " " && !event.shiftKey) ? 1 : key === "ArrowUp" || key === "PageUp" || (key === " " && event.shiftKey) ? -1 : 0;
            if (!direction || (touched && key !== "PageDown" && key !== "PageUp")) return;
            event.preventDefault();
            event.stopPropagation();
            outside.__landingStep(direction);
        };
        window.addEventListener("pointerdown", onPointerDown, { capture: true });
        window.addEventListener("keydown", onKeyDown, { capture: true });
        window.addEventListener("wheel", onWheel, { passive: false, capture: true });
        window.addEventListener("touchstart", onTouchStart, { passive: true, capture: true });
        window.addEventListener("touchmove", onTouchMove, { passive: true, capture: true });
        return () => {
            window.removeEventListener("pointerdown", onPointerDown, { capture: true });
            window.removeEventListener("keydown", onKeyDown, { capture: true });
            window.removeEventListener("wheel", onWheel, { capture: true });
            window.removeEventListener("touchstart", onTouchStart, { capture: true });
            window.removeEventListener("touchmove", onTouchMove, { capture: true });
            host.__demo = undefined;
        };
    }, []);

    return null;
}
