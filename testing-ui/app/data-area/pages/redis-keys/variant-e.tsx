"use client";

// E, Outline: one calm column to read. A folder shows its share of the keys read, a key opens in place under its row,
// and lifetimes and sizes wait for the pointer. A big folder shows 200 keys at a time.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ChevronRight } from "lucide-react";
import { Fragment, useEffect, useMemo, useRef, useState } from "react";
import { ease, fmt, g, mono, stroke } from "../../kit";
import type { RedisKeys } from "./controller";
import { ConnectionMenu, DbMenu, DeleteMatchingButton, EditsSwitch, KeyBody, KeyHeader, Lifetime, LocalState, MoreMenu, PatternField, PendingBar, Size, TypeMenu, TypeMix, WalkLine } from "./parts";
import { chainOf, childrenOf, leafOf, typeColor, typeWord, type Folder, type KeyEntry } from "./logic";

const PER_FOLDER = 200;

type Line = { kind: "folder"; chain: Folder[]; depth: number; open: boolean } | { kind: "key"; entry: KeyEntry; depth: number } | { kind: "more"; folder: Folder; shown: number; depth: number };

export function VariantE({ rk }: { rk: RedisKeys }) {
    const [limits, setLimits] = useState<Record<string, number>>({});
    const lines = useMemo(() => {
        const out: Line[] = [];
        const walk = (folder: Folder, depth: number) => {
            const { folders, keys } = childrenOf(folder);
            for (const child of folders) {
                const chain = chainOf(child);
                const last = chain[chain.length - 1];
                const open = rk.expanded.has(last.path);
                out.push({ kind: "folder", chain, depth, open });
                if (open) walk(last, depth + 1);
            }
            // A big folder shows its keys 200 at a time; the open key always shows.
            const limit = limits[folder.path] ?? PER_FOLDER;
            const shown = keys.slice(0, limit);
            const selected = rk.selected ? keys.find((entry) => entry.name === rk.selected) : undefined;
            if (selected && !shown.includes(selected)) shown.push(selected);
            for (const entry of shown) out.push({ kind: "key", entry, depth });
            if (keys.length > limit) out.push({ kind: "more", folder, shown: limit, depth });
        };
        walk(rk.root, 0);
        return out;
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [rk.root, rk.version, rk.expanded, limits, rk.selected]);

    const scroller = useRef<HTMLDivElement>(null);
    const shownFor = useRef<string | null>(null);
    useEffect(() => {
        if (!rk.selected || shownFor.current === rk.selected) return;
        const box = scroller.current;
        const row = box?.querySelector<HTMLElement>(`[data-key="${CSS.escape(rk.selected)}"]`);
        const header = box?.querySelector<HTMLElement>("header");
        if (box && row) {
            shownFor.current = rk.selected;
            // scrollIntoView would also move the page's hidden overflow; set the scroller alone, under the sticky header.
            const top = row.getBoundingClientRect().top - box.getBoundingClientRect().top + box.scrollTop;
            box.scrollTop = Math.max(0, top - (header?.offsetHeight ?? 0) - 8);
        }
    }, [lines, rk.selected]);

    return (
        <div className="relative flex h-full min-h-0 flex-col">
            <div ref={scroller} className="min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                <div className="mx-auto w-full max-w-[920px] px-8 pb-28">
                    <header className="sticky top-0 z-10 -mx-3 px-3 pb-3 pt-5" style={{ background: `linear-gradient(${g.sheet} 86%, rgba(30,30,29,0))` }}>
                        <div className="flex items-center gap-3">
                            <ConnectionMenu rk={rk} />
                            {rk.connectionId === "upstash" ? <DbMenu rk={rk} /> : null}
                            <span className="flex-1" />
                            {rk.connectionId === "upstash" ? (
                                <>
                                    <EditsSwitch rk={rk} />
                                    <MoreMenu rk={rk} />
                                </>
                            ) : null}
                        </div>
                        {rk.connectionId === "upstash" ? (
                            <>
                                <div className="mt-4 flex items-center gap-2 rounded-[12px] p-1 pl-1" style={{ background: "rgba(255,255,255,0.045)" }}>
                                    <PatternField rk={rk} className="flex-1 [&_label]:h-9 [&_label]:bg-transparent" placeholder="Filter keys by pattern, like session:*" />
                                    <TypeMenu rk={rk} className="h-8 px-2.5" />
                                </div>
                                <div className="mt-3 flex items-center gap-3 px-1">
                                    <WalkLine rk={rk} meter className="min-w-0 flex-1" />
                                    <DeleteMatchingButton rk={rk} />
                                </div>
                            </>
                        ) : null}
                    </header>
                    {rk.connectionId === "local" ? (
                        <div className="h-[60vh]">
                            <LocalState rk={rk} />
                        </div>
                    ) : (
                        <div role="tree" aria-label="Keys by folder" className="pt-1">
                            {lines.map((line) =>
                                line.kind === "folder" ? (
                                    <FolderLine key={`f:${line.chain[line.chain.length - 1].path}`} rk={rk} line={line} />
                                ) : line.kind === "key" ? (
                                    <KeyLine key={`k:${line.entry.name}`} rk={rk} line={line} />
                                ) : (
                                    <button
                                        key={`m:${line.folder.path}`}
                                        type="button"
                                        onClick={() => setLimits((map) => ({ ...map, [line.folder.path]: line.shown + PER_FOLDER }))}
                                        className="flex h-9 items-center rounded-[8px] px-2.5 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)]"
                                        style={{ marginLeft: 6 + line.depth * 22 + 22, color: g.soft }}
                                    >
                                        Show {fmt.int(Math.min(PER_FOLDER, line.folder.keys.size - line.shown))} more of {fmt.int(line.folder.keys.size)}
                                    </button>
                                ),
                            )}
                            {lines.length === 0 ? (
                                <p className="px-2 py-8 text-[13.5px]" style={{ color: g.mute }}>
                                    {rk.filtering ? "No key read so far matches. Read more to look further." : "Reading the first batch."}
                                </p>
                            ) : null}
                        </div>
                    )}
                </div>
            </div>
            <div className="pointer-events-none absolute inset-x-0 bottom-4 z-20 flex justify-center px-6">
                <PendingBar rk={rk} className="pointer-events-auto w-full max-w-[520px] shadow-[0_18px_40px_-16px_rgba(8,8,6,0.9)] backdrop-blur" />
            </div>
        </div>
    );
}

function FolderLine({ rk, line }: { rk: RedisKeys; line: Extract<Line, { kind: "folder" }> }) {
    const folder = line.chain[line.chain.length - 1];
    const share = folder.count / Math.max(1, rk.root.count);
    return (
        <button type="button" role="treeitem" aria-expanded={line.open} onClick={() => rk.toggle(folder.path)} className="group flex h-10 w-full items-center gap-2 rounded-[10px] pr-3 text-left transition-colors duration-150 hover:bg-[var(--tint)]" style={{ paddingLeft: 6 + line.depth * 22 }} data-folder={folder.path}>
            <ChevronRight size={15} strokeWidth={stroke} className={`shrink-0 transition-transform duration-150 ${line.open ? "rotate-90" : ""}`} style={{ color: g.mute }} aria-hidden />
            <span className="min-w-0 flex-1 truncate text-[14px]" style={{ color: g.text }}>
                {line.chain.map((item, index) => (
                    <Fragment key={item.path}>
                        {index ? (
                            <span className="mx-1.5" style={{ color: g.faint }}>
                                /
                            </span>
                        ) : null}
                        {item.name}
                    </Fragment>
                ))}
            </span>
            {/* Its share of every key read: the length; the types inside: the colors. */}
            <span className="flex w-[34%] max-w-[300px] shrink-0 items-center" title={`${fmt.percent(share, share < 0.01 ? 1 : 0)} of the keys read`}>
                <span className="flex h-[6px] min-w-[3px]" style={{ width: `${share * 100}%` }}>
                    <TypeMix types={folder.types} count={folder.count} className="h-full w-full" />
                </span>
            </span>
            <span className="w-[76px] shrink-0 text-right text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                {fmt.int(folder.count)}
            </span>
        </button>
    );
}

function KeyLine({ rk, line }: { rk: RedisKeys; line: Extract<Line, { kind: "key" }> }) {
    const { entry } = line;
    const on = rk.selected === entry.name;
    const seconds = rk.remaining(entry);
    const gone = seconds !== null && seconds <= 0;
    const reduced = useReducedMotion();
    const indent = 6 + line.depth * 22;
    return (
        <div role="treeitem" aria-selected={on} aria-expanded={on}>
            <button
                type="button"
                onClick={() => rk.select(on ? null : entry.name)}
                title={entry.name}
                className={`group flex h-9 w-full items-center gap-2.5 rounded-[10px] pr-3 text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                style={{ paddingLeft: indent + 4, opacity: gone ? 0.5 : 1 }}
                data-key={entry.name}
            >
                <span className="flex w-[15px] shrink-0 justify-center" title={typeWord[entry.type]}>
                    <span aria-hidden className="size-[7px] rounded-full" style={{ background: typeColor[entry.type] }} />
                    <span className="sr-only">{typeWord[entry.type]}</span>
                </span>
                <span className={`${mono} min-w-0 flex-1 truncate text-[13px]`} style={{ color: on ? g.text : g.soft }}>
                    {leafOf(entry.name)}
                </span>
                <span className={`flex shrink-0 items-center gap-4 transition-opacity duration-150 ${on || gone || (seconds !== null && seconds < 60) ? "opacity-100" : "opacity-0 group-hover:opacity-100 group-focus-visible:opacity-100"}`}>
                    <span className="text-[12px]" style={{ color: g.mute }}>
                        {typeWord[entry.type]}
                    </span>
                    <Size bytes={entry.bytes} className="whitespace-nowrap" />
                    {entry.ttl !== null ? <Lifetime seconds={seconds} className="whitespace-nowrap" /> : null}
                </span>
            </button>
            <AnimatePresence initial={false}>
                {on ? (
                    <motion.div key="open" initial={reduced ? false : { opacity: 0, height: 0 }} animate={{ opacity: 1, height: "auto" }} exit={reduced ? undefined : { opacity: 0, height: 0 }} transition={{ duration: 0.18, ease }} className="overflow-hidden">
                        <div className="mb-3 mt-1.5 rounded-[12px] px-5 pb-4 pt-4" style={{ marginLeft: indent + 22, background: "rgba(255,255,255,0.035)" }}>
                            <KeyHeader rk={rk} entry={entry} value={rk.valueOf(entry)} layout="narrow" />
                            <div className="mt-4 max-h-[min(560px,58vh)] overflow-y-auto pr-1 [scrollbar-width:thin]">
                                <KeyBody rk={rk} entry={entry} value={rk.valueOf(entry)} />
                            </div>
                        </div>
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </div>
    );
}
