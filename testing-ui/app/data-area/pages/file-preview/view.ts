"use client";

// The state of the viewer, shared by the bar and the body of every variant.
// The choices of the bar are kept for each kind of file, for the whole app (16.2): wrap, Source or Preview, line numbers
// and the text size. What belongs to one open file (zoom, page, find, filter, how much of a big file is read) starts
// fresh when the viewer moves to another file.

import { useCallback, useEffect, useState, useSyncExternalStore } from "react";
import type { FileEntry, Filter, Sub } from "./logic";

export type Mode = "preview" | "source";
type Prefs = { wrap: Record<string, boolean>; mode: Record<string, Mode>; numbers: boolean; size: number };

// Wrap is on for prose and for the one long line of a base64 cell, off for code and data (16.2, question 3 of 16.6).
let prefs: Prefs = { wrap: { text: true, "base64-image": true, json: false, csv: false, big: false }, mode: {}, numbers: true, size: 12.5 };
const listeners = new Set<() => void>();
const subscribe = (listener: () => void) => {
    listeners.add(listener);
    return () => listeners.delete(listener);
};
function setPrefs(change: (old: Prefs) => Prefs) {
    prefs = change(prefs);
    listeners.forEach((listener) => listener());
}
const usePrefs = () => useSyncExternalStore(subscribe, () => prefs, () => prefs);

export const textSizes = [11, 11.5, 12, 12.5, 13, 14, 15, 16];

/** How an image or a PDF is sized: fit to the box, or a scale (1 is 100 percent). */
export type Zoom = "fit" | number;
export const zoomSteps = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4, 6, 8, 12, 16];

type Local = {
    id: string;
    zoom: Zoom;
    fitScale: number;
    page: number;
    thumbs: boolean;
    find: { open: boolean; query: string; index: number };
    filterOpen: boolean;
    filter: Filter | null;
    /** How many 4 MB reads of a big file are shown. */
    reads: number;
    /** The state the page was opened in, for this file only. */
    sub: Sub;
};

function fresh(file: FileEntry, sub: Sub, thumbs: boolean): Local {
    return {
        id: file.id,
        zoom: sub === "actual" ? 1 : "fit",
        fitScale: 1,
        page: 1,
        thumbs,
        find: sub === "find" ? { open: true, query: file.kind === "pdf" ? "marc" : "Glacier", index: 0 } : { open: false, query: "", index: 0 },
        filterOpen: sub === "filter",
        filter: sub === "filter" ? { column: "steps", op: ">", value: "15000" } : null,
        reads: 1,
        sub,
    };
}

export type FileView = ReturnType<typeof useFileView>;

/** The viewer of one file. `sub` opens it in a state (from `?state=`); `thumbs` is the variant's choice for the PDF sidebar. */
export function useFileView(file: FileEntry, sub: Sub, options: { thumbs: boolean }) {
    const all = usePrefs();
    const [local, setLocal] = useState<Local>(() => fresh(file, sub, options.thumbs));
    // Moving to another file starts its own state, the React way: adjust during render, no effect.
    const current = local.id === file.id ? local : fresh(file, null, local.thumbs);
    if (current !== local) setLocal(current);
    // A change that changes nothing keeps the same state, so a size reported on every render does not loop.
    const patch = useCallback(
        (change: Partial<Local> | ((old: Local) => Partial<Local>)) =>
            setLocal((old) => {
                const next = typeof change === "function" ? change(old) : change;
                return (Object.keys(next) as (keyof Local)[]).some((key) => next[key] !== old[key]) ? { ...old, ...next } : old;
            }),
        [],
    );

    // Stable, because the bodies report their size and page from effects that list them.
    const setFitScale = useCallback((fitScale: number) => patch((old) => (Math.abs(old.fitScale - fitScale) < 0.001 ? {} : { fitScale })), [patch]);
    const setPage = useCallback((page: number) => patch({ page }), [patch]);
    const zoomStep = useCallback(
        (step: 1 | -1) =>
            patch((old) => {
                const now = old.zoom === "fit" ? old.fitScale : old.zoom;
                const next = step > 0 ? zoomSteps.find((value) => value > now + 0.001) : [...zoomSteps].reverse().find((value) => value < now - 0.001);
                return { zoom: next ?? now };
            }),
        [patch],
    );

    const kind = file.kind;
    const mode: Mode = all.mode[kind] ?? (current.sub === "source" || current.sub === "schema" ? "source" : "preview");
    // The source of a file is text when the file is text, or when a cell or a CSV shows its stored text.
    const textual = kind === "json" || kind === "text" || kind === "big" || ((kind === "csv" || kind === "base64-image") && mode === "source");

    return {
        file,
        sub: current.sub,
        /** Source and Preview, for a CSV and a cell (16.2). A Parquet file has its rows and its schema instead. */
        modes: kind === "csv" || kind === "base64-image" ? ([{ id: "preview", label: "Preview" }, { id: "source", label: "Source" }] as { id: Mode; label: string }[]) : kind === "parquet" ? ([{ id: "preview", label: "Rows" }, { id: "source", label: "Schema" }] as { id: Mode; label: string }[]) : null,
        mode,
        setMode: (next: Mode) => setPrefs((old) => ({ ...old, mode: { ...old.mode, [kind]: next } })),
        textual,
        wrap: textual ? (all.wrap[kind] ?? false) : false,
        toggleWrap: () => setPrefs((old) => ({ ...old, wrap: { ...old.wrap, [kind]: !(old.wrap[kind] ?? false) } })),
        numbers: all.numbers,
        toggleNumbers: () => setPrefs((old) => ({ ...old, numbers: !old.numbers })),
        size: all.size,
        textSize: (step: 1 | -1 | 0) =>
            setPrefs((old) => {
                const at = textSizes.indexOf(old.size);
                return { ...old, size: step === 0 ? 12.5 : textSizes[Math.max(0, Math.min(textSizes.length - 1, (at < 0 ? 3 : at) + step))] };
            }),
        /** Images, the cell and the PDF zoom; text grows and shrinks. */
        zoomable: kind === "image" || kind === "pdf" || (kind === "base64-image" && mode === "preview"),
        zoom: current.zoom,
        scale: current.zoom === "fit" ? current.fitScale : current.zoom,
        fitScale: current.fitScale,
        setFitScale,
        setZoom: (zoom: Zoom) => patch({ zoom }),
        zoomStep,
        page: current.page,
        setPage,
        thumbs: current.thumbs,
        toggleThumbs: () => patch((old) => ({ thumbs: !old.thumbs })),
        find: current.find,
        /** cmd-F finds in the source and in a PDF; on a grid it opens the filter bar (12.2). */
        findable: textual || kind === "pdf",
        openFind: () => patch((old) => ({ find: { ...old.find, open: true } })),
        closeFind: () => patch((old) => ({ find: { ...old.find, open: false } })),
        setQuery: (query: string) => patch((old) => ({ find: { ...old.find, query, index: 0 } })),
        stepFind: (step: 1 | -1, count: number) => patch((old) => ({ find: { ...old.find, index: count ? (old.find.index + step + count) % count : 0 } })),
        filterable: (kind === "csv" && mode === "preview") || (kind === "parquet" && mode === "preview"),
        filterOpen: current.filterOpen,
        setFilterOpen: (filterOpen: boolean) => patch({ filterOpen }),
        filter: current.filter,
        setFilter: (filter: Filter | null) => patch({ filter }),
        reads: current.reads,
        readMore: () => patch((old) => ({ reads: old.reads + 1 })),
    };
}

/** The keys of the viewer (16.2): option-Z wraps, cmd-shift-V switches Source and Preview, cmd-F finds, cmd-plus and cmd-minus zoom. */
export function useViewerKeys(view: FileView, move?: { prev: () => void; next: () => void }) {
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            const target = event.target as HTMLElement | null;
            const typing = !!target && (target.tagName === "INPUT" || target.tagName === "TEXTAREA" || target.isContentEditable);
            // A sheet or a menu owns the keys while it is open.
            if (document.querySelector('[role="dialog"], [role="menu"]')) return;
            const cmd = event.metaKey || event.ctrlKey;
            if (cmd && event.key.toLowerCase() === "f") {
                if (view.findable) {
                    event.preventDefault();
                    view.openFind();
                } else if (view.filterable) {
                    event.preventDefault();
                    view.setFilterOpen(true);
                }
                return;
            }
            if (event.altKey && event.code === "KeyZ" && view.textual) {
                event.preventDefault();
                view.toggleWrap();
                return;
            }
            if (cmd && event.shiftKey && event.key.toLowerCase() === "v" && view.modes) {
                event.preventDefault();
                view.setMode(view.mode === "preview" ? "source" : "preview");
                return;
            }
            if (cmd && (event.key === "=" || event.key === "+" || event.key === "-" || event.key === "0")) {
                event.preventDefault();
                const step = event.key === "-" ? -1 : event.key === "0" ? 0 : 1;
                if (view.zoomable) {
                    if (step === 0) view.setZoom("fit");
                    else view.zoomStep(step);
                } else if (view.textual) view.textSize(step);
                return;
            }
            if (typing || !move || event.metaKey || event.ctrlKey || event.altKey) return;
            if (target?.closest('[role="slider"], video, [data-own-arrows]')) return;
            if (event.key === "ArrowLeft") {
                event.preventDefault();
                move.prev();
            } else if (event.key === "ArrowRight") {
                event.preventDefault();
                move.next();
            }
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [view, move]);
}

/** Moves through a list of files, wrapping at the ends. */
export function useFileNav<T extends { id: string }>(list: T[], initial: string) {
    const [id, setId] = useState(initial);
    const index = Math.max(0, list.findIndex((item) => item.id === id));
    const prev = useCallback(() => setId(list[(index - 1 + list.length) % list.length].id), [list, index]);
    const next = useCallback(() => setId(list[(index + 1) % list.length].id), [list, index]);
    return { id: list[index].id, index, setId, prev, next };
}
