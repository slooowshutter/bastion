"use client";

// B, Breadcrumb and sheet: one folder at a time under a breadcrumb, calm rows, and a key opens in a sheet over the list.
// The list keeps its place underneath, so closing the sheet puts you back where you were.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ChevronRight, Folder as FolderIcon, X } from "lucide-react";
import { Fragment, useEffect, useMemo, useState } from "react";
import { IconButton, ease, floatShadow, fmt, g, mono, stroke } from "../../kit";
import type { RedisKeys } from "./controller";
import { ConnectionMenu, DbMenu, DeleteMatchingButton, EditsSwitch, KeyBody, KeyHeader, Lifetime, LocalState, MoreMenu, PatternField, PendingBar, Size, TypeDot, TypeMenu, WalkLine, useRevealSelected, useRows } from "./parts";
import { chainName, folderAt, levelOf, leafOf, splitter, typeOrder, typeWord, type TreeRow } from "./logic";

const ROW = 46;

export function VariantB({ rk }: { rk: RedisKeys }) {
    // Where the list is: a folder path, or "" for the database itself.
    const [path, setPath] = useState("");
    const folder = folderAt(rk.root, path) ?? rk.root;
    // A filter that empties the folder you stand in takes you up to the nearest one that still holds keys.
    useEffect(() => {
        if (path && !folderAt(rk.root, path)) setPath("");
    }, [rk.root, rk.version, path]);
    // eslint-disable-next-line react-hooks/exhaustive-deps
    const rows = useMemo(() => levelOf(folder), [folder, rk.version]);
    const crumbs = path ? path.split(splitter).slice(0, -1) : [];
    const entry = rk.entryOf(rk.selected);
    const reduced = useReducedMotion();

    return (
        <div className="relative flex h-full min-h-0 flex-col">
            <header className="flex h-14 shrink-0 items-center gap-3 pl-5 pr-3">
                <ConnectionMenu rk={rk} />
                <span className="flex-1" />
                {rk.connectionId === "upstash" ? (
                    <>
                        <EditsSwitch rk={rk} />
                        <MoreMenu rk={rk} />
                    </>
                ) : null}
            </header>
            {rk.connectionId === "local" ? (
                <LocalState rk={rk} />
            ) : (
                // The sheet floats over the right; the list moves aside so the filter and the rows stay in reach.
                <div className="flex min-h-0 flex-1 flex-col transition-[padding] duration-200 motion-reduce:transition-none" style={{ paddingRight: entry ? "calc(min(760px, 62%) + 8px)" : 0 }}>
                    <div className="mx-auto flex w-full max-w-[1180px] shrink-0 flex-wrap items-center gap-x-4 gap-y-2 px-8 pt-2">
                        <nav aria-label="Folder" className="flex min-w-0 flex-1 items-center gap-1 text-[15px]">
                            <span className="-ml-2 shrink-0">
                                <DbMenu rk={rk} large />
                            </span>
                            {crumbs.map((part, index) => {
                                const target = crumbs.slice(0, index + 1).join(splitter) + splitter;
                                const last = index === crumbs.length - 1;
                                return (
                                    <Fragment key={target}>
                                        <ChevronRight size={14} strokeWidth={stroke} style={{ color: g.faint }} aria-hidden className="shrink-0" />
                                        <button type="button" onClick={() => setPath(target)} aria-current={last ? "location" : undefined} className="min-w-0 truncate rounded-md px-1.5 py-0.5 font-medium transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: last ? g.text : g.soft }}>
                                            {part}
                                        </button>
                                    </Fragment>
                                );
                            })}
                        </nav>
                        <PatternField rk={rk} className="w-[min(300px,100%)]" />
                        <TypeMenu rk={rk} />
                    </div>
                    <div className="mx-auto flex w-full max-w-[1180px] shrink-0 items-center gap-3 px-8 pb-3 pt-3">
                        <WalkLine rk={rk} meter className="min-w-0 flex-1" />
                        <DeleteMatchingButton rk={rk} />
                    </div>
                    <List rk={rk} rows={rows} onOpenFolder={setPath} />
                </div>
            )}
            <AnimatePresence>
                {entry && rk.connectionId === "upstash"
                    ? [
                          // No scrim: the list stays bright and a click on another key swaps the sheet.
                        <motion.section
                            key="sheet"
                            aria-label="The open key"
                            initial={reduced ? false : { x: 24, opacity: 0 }}
                            animate={{ x: 0, opacity: 1 }}
                            exit={{ x: 24, opacity: 0 }}
                            transition={{ duration: 0.18, ease }}
                            className="absolute bottom-2 right-2 top-14 z-30 flex w-[min(760px,62%)] min-w-[440px] flex-col overflow-hidden rounded-[14px]"
                            style={{ background: "#232322", boxShadow: floatShadow }}
                        >
                            <KeySheet rk={rk} onClose={() => rk.select(null)} />
                        </motion.section>
                      ]
                    : null}
            </AnimatePresence>
            {entry ? null : (
                <div className="pointer-events-none absolute inset-x-0 bottom-4 z-40 flex justify-center px-6">
                    <PendingBar rk={rk} className="pointer-events-auto w-full max-w-[520px] shadow-[0_18px_40px_-16px_rgba(8,8,6,0.9)] backdrop-blur" />
                </div>
            )}
        </div>
    );
}

function List({ rk, rows, onOpenFolder }: { rk: RedisKeys; rows: TreeRow[]; onOpenFolder: (path: string) => void }) {
    const list = useRows(rows.length, ROW);
    useRevealSelected(rows, rk.selected, list.reveal);
    return (
        <div ref={list.ref} className="min-h-0 flex-1 overflow-y-auto pb-24 [scrollbar-width:thin]" aria-label="Keys in this folder">
            <div className="mx-auto w-full max-w-[1180px] px-6">
                <div style={{ height: list.before }} />
                {rows.slice(list.first, list.last).map((row) =>
                    row.kind === "folder" ? (
                        <button
                            key={row.folder.path}
                            type="button"
                            onClick={() => onOpenFolder(row.folder.path)}
                            className="group flex w-full items-center gap-3.5 rounded-[10px] px-3 text-left transition-colors duration-150 hover:bg-[var(--tint)]"
                            style={{ height: ROW }}
                            data-folder={row.folder.path}
                        >
                            <FolderIcon size={16} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden className="shrink-0" />
                            <span className="min-w-0 flex-1 truncate text-[14px]" style={{ color: g.text }}>
                                {chainName(row.chain)}
                            </span>
                            <span className="w-[28%] shrink-0 truncate text-[12.5px]" style={{ color: g.mute }}>
                                {typeOrder
                                    .filter((type) => row.folder.types[type] > 0)
                                    .map((type) => typeWord[type])
                                    .join(", ")}
                            </span>
                            <span className="w-[120px] shrink-0 text-right text-[13px] tabular-nums" style={{ color: g.mute }} title={`${fmt.int(row.folder.count)} keys read so far`}>
                                {fmt.int(row.folder.count)} {row.folder.count === 1 ? "key" : "keys"}
                            </span>
                            <ChevronRight size={15} strokeWidth={stroke} style={{ color: g.faint }} aria-hidden className="shrink-0 transition-transform duration-150 group-hover:translate-x-0.5" />
                        </button>
                    ) : (
                        <KeyRow key={row.entry.name} rk={rk} row={row} />
                    ),
                )}
                <div style={{ height: list.after }} />
                {rows.length === 0 ? (
                    <p className="px-3 py-8 text-[13px]" style={{ color: g.mute }}>
                        {rk.filtering ? "No key read so far matches. Read more to look further." : "Reading the first batch."}
                    </p>
                ) : null}
            </div>
        </div>
    );
}

function KeyRow({ rk, row }: { rk: RedisKeys; row: Extract<TreeRow, { kind: "key" }> }) {
    const { entry } = row;
    const on = rk.selected === entry.name;
    const seconds = rk.remaining(entry);
    const gone = seconds !== null && seconds <= 0;
    return (
        <button
            type="button"
            aria-current={on ? "true" : undefined}
            onClick={() => rk.select(entry.name)}
            title={entry.name}
            className={`group flex w-full items-center gap-3.5 rounded-[10px] px-3 text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
            style={{ height: ROW, opacity: gone ? 0.5 : 1 }}
            data-key={entry.name}
        >
            <span className="flex w-4 shrink-0 justify-center">
                <TypeDot type={entry.type} word={false} />
            </span>
            <span className={`${mono} min-w-0 flex-1 truncate text-[13px]`} style={{ color: g.text }}>
                {leafOf(entry.name)}
            </span>
            <span className="w-[28%] shrink-0 text-[12.5px]" style={{ color: g.mute }}>
                {typeWord[entry.type]}
            </span>
            <Size bytes={entry.bytes} className="w-[72px] shrink-0 whitespace-nowrap text-right opacity-0 transition-opacity duration-150 group-hover:opacity-100" />
            <Lifetime seconds={seconds} className="w-[56px] shrink-0 whitespace-nowrap text-right" />
            <span className="w-[15px] shrink-0" />
        </button>
    );
}

function KeySheet({ rk, onClose }: { rk: RedisKeys; onClose: () => void }) {
    const entry = rk.entryOf(rk.selected);
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape" && !rk.sheet && !(event.target instanceof HTMLInputElement || event.target instanceof HTMLTextAreaElement)) onClose();
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [onClose, rk.sheet]);
    if (!entry) return null;
    const value = rk.valueOf(entry);
    return (
        <>
            <div className="flex shrink-0 items-start gap-2 px-6 pb-4 pt-5">
                <div className="min-w-0 flex-1">
                    <KeyHeader rk={rk} entry={entry} value={value} />
                </div>
                <IconButton label="Close the key" icon={X} onClick={onClose} />
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-6 [scrollbar-width:thin]">
                <KeyBody rk={rk} entry={entry} value={value} />
            </div>
            <PendingBar rk={rk} className="m-3 mt-0 shrink-0" />
        </>
    );
}
