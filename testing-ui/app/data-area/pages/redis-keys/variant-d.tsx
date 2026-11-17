"use client";

// D, Columns: Finder's column view for key names. Each part of a name opens the next column, the open key fills the last.

import { ChevronRight } from "lucide-react";
import { useEffect, useMemo, useRef, useState } from "react";
import { fmt, g, mono, stroke } from "../../kit";
import type { RedisKeys } from "./controller";
import { ConnectionMenu, DbMenu, DeleteMatchingButton, EditsSwitch, KeyBody, KeyHeader, Lifetime, LocalState, MoreMenu, PatternField, PendingBar, TypeGlyph, TypeMenu, TypeMix, WalkLine, useRows } from "./parts";
import { chainName, chainOf, childrenOf, leafOf, levelOf, stemOf, typeColor, typeOrder, typeWord, type Folder, type TreeRow } from "./logic";

const ROW = 30;
const COLUMN = 236;

export function VariantD({ rk }: { rk: RedisKeys }) {
    // The deepest open folder. A key opens in the folder it sits in.
    const [trail, setTrail] = useState(() => (rk.selected ? stemOf(rk.selected) : ""));
    const lastSelected = useRef(rk.selected);
    useEffect(() => {
        if (rk.selected && rk.selected !== lastSelected.current) setTrail(stemOf(rk.selected));
        lastSelected.current = rk.selected;
    }, [rk.selected]);

    // The columns: the database, then each folder on the way to the trail (a chain of single folders is one step).
    const columns = useMemo(() => {
        const list: Folder[] = [rk.root];
        let current = rk.root;
        for (;;) {
            const next = childrenOf(current).folders.map((child) => chainOf(child)).find((chain) => trail.startsWith(chain[chain.length - 1].path));
            if (!next) break;
            current = next[next.length - 1];
            list.push(current);
        }
        return list;
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [rk.root, rk.version, trail]);

    const scroller = useRef<HTMLDivElement>(null);
    useEffect(() => {
        const element = scroller.current;
        if (element) element.scrollTo({ left: element.scrollWidth, behavior: "smooth" });
    }, [columns.length, rk.selected]);

    const entry = rk.entryOf(rk.selected);
    const open = columns[columns.length - 1];
    return (
        <div className="flex h-full min-h-0 flex-col">
            <header className="flex h-14 shrink-0 items-center gap-3 pl-5 pr-3">
                <ConnectionMenu rk={rk} />
                {rk.connectionId === "upstash" ? <DbMenu rk={rk} /> : null}
                <span className="flex-1" />
                {rk.connectionId === "upstash" ? (
                    <>
                        <PatternField rk={rk} className="w-[min(300px,30vw)]" />
                        <TypeMenu rk={rk} />
                        <span className="mx-1 h-4 w-px" style={{ background: g.line }} aria-hidden />
                        <EditsSwitch rk={rk} />
                        <MoreMenu rk={rk} />
                    </>
                ) : null}
            </header>
            {rk.connectionId === "local" ? (
                <LocalState rk={rk} />
            ) : (
                <>
                    <div className="mx-2 flex min-h-0 flex-1 overflow-hidden rounded-[12px]" style={{ background: "rgba(255,255,255,0.025)" }}>
                        <div ref={scroller} className="flex min-w-0 shrink overflow-x-auto [scrollbar-width:thin]">
                            {columns.map((folder, index) => (
                                <Column
                                    key={folder.path || "db"}
                                    rk={rk}
                                    folder={folder}
                                    openPath={columns[index + 1]?.path ?? null}
                                    last={index === columns.length - 1}
                                    onFolder={(path) => {
                                        setTrail(path);
                                        rk.select(null);
                                    }}
                                    onKey={(name) => {
                                        setTrail(folder.path);
                                        rk.select(name);
                                    }}
                                />
                            ))}
                        </div>
                        <section className="flex min-w-[460px] flex-1 flex-col" aria-label={entry ? "The open key" : "The open folder"} style={{ boxShadow: `inset 1px 0 0 ${g.line}` }}>
                            {entry ? (
                                <>
                                    <div className="shrink-0 px-6 pb-4 pt-5">
                                        <KeyHeader rk={rk} entry={entry} value={rk.valueOf(entry)} layout="narrow" />
                                    </div>
                                    <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-5 [scrollbar-width:thin]">
                                        <KeyBody rk={rk} entry={entry} value={rk.valueOf(entry)} />
                                    </div>
                                </>
                            ) : (
                                <FolderSummary rk={rk} folder={open} />
                            )}
                            <PendingBar rk={rk} className="m-3 mt-0 shrink-0" />
                        </section>
                    </div>
                    <footer className="flex h-11 shrink-0 items-center gap-3 px-5">
                        <nav aria-label="Path" className={`flex min-w-0 flex-1 items-center gap-1 truncate text-[12.5px] ${mono}`} style={{ color: g.mute }}>
                            <span>db{rk.db}</span>
                            {(entry ? entry.name.split(":") : open.path.split(":").slice(0, -1)).map((part, index) => (
                                <span key={index} className="inline-flex items-center gap-1">
                                    <ChevronRight size={12} strokeWidth={stroke} style={{ color: g.faint }} aria-hidden />
                                    <span style={{ color: g.soft }}>{part}</span>
                                </span>
                            ))}
                        </nav>
                        <DeleteMatchingButton rk={rk} />
                        <WalkLine rk={rk} className="shrink-0" />
                    </footer>
                </>
            )}
        </div>
    );
}

function Column({ rk, folder, openPath, last, onFolder, onKey }: { rk: RedisKeys; folder: Folder; openPath: string | null; last: boolean; onFolder: (path: string) => void; onKey: (name: string) => void }) {
    // eslint-disable-next-line react-hooks/exhaustive-deps
    const rows = useMemo(() => levelOf(folder), [folder, rk.version]);
    const list = useRows(rows.length, ROW);
    const revealed = useRef<string | null>(null);
    useEffect(() => {
        const target = openPath ?? rk.selected;
        if (!target || revealed.current === target) return;
        const index = rows.findIndex((row) => (row.kind === "folder" ? row.folder.path === openPath : row.entry.name === rk.selected));
        if (index >= 0) {
            revealed.current = target;
            requestAnimationFrame(() => list.reveal(index));
        }
    }, [rows, openPath, rk.selected, list]);
    return (
        <div ref={list.ref} className="h-full shrink-0 overflow-y-auto px-1.5 py-1.5 [scrollbar-width:thin]" style={{ width: COLUMN, boxShadow: `inset -1px 0 0 ${g.line}` }} aria-label={folder.path || `db${rk.db}`}>
            <div style={{ height: list.before }} />
            {rows.slice(list.first, list.last).map((row) => (
                <ColumnRow key={row.kind === "folder" ? row.folder.path : row.entry.name} rk={rk} row={row} on={row.kind === "folder" ? row.folder.path === openPath : row.entry.name === rk.selected} strong={row.kind === "key" || last || !openPath} onFolder={onFolder} onKey={onKey} />
            ))}
            <div style={{ height: list.after }} />
            {rows.length === 0 ? (
                <p className="px-2.5 py-4 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                    {rk.filtering ? "No key read so far matches." : "Reading the first batch."}
                </p>
            ) : null}
        </div>
    );
}

function ColumnRow({ rk, row, on, strong, onFolder, onKey }: { rk: RedisKeys; row: TreeRow; on: boolean; strong: boolean; onFolder: (path: string) => void; onKey: (name: string) => void }) {
    const background = on ? (strong ? "rgba(255,255,255,0.1)" : "rgba(255,255,255,0.055)") : undefined;
    if (row.kind === "folder")
        return (
            <button type="button" aria-current={on ? "true" : undefined} onClick={() => onFolder(row.folder.path)} className={`flex w-full items-center gap-2 rounded-[7px] pl-2.5 pr-1.5 text-left text-[13px] transition-colors duration-150 ${on ? "" : "hover:bg-[var(--tint)]"}`} style={{ height: ROW, background }} data-folder={row.folder.path}>
                <span className="min-w-0 flex-1 truncate" style={{ color: g.text }}>
                    {chainName(row.chain)}
                </span>
                <span className="shrink-0 text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                    {fmt.compact(row.folder.count)}
                </span>
                <ChevronRight size={13} strokeWidth={stroke} style={{ color: on ? g.soft : g.faint }} aria-hidden className="shrink-0" />
            </button>
        );
    const { entry } = row;
    const seconds = rk.remaining(entry);
    const gone = seconds !== null && seconds <= 0;
    return (
        <button type="button" aria-current={on ? "true" : undefined} onClick={() => onKey(entry.name)} title={entry.name} className={`flex w-full items-center gap-2 rounded-[7px] pl-1.5 pr-2 text-left transition-colors duration-150 ${on ? "" : "hover:bg-[var(--tint)]"}`} style={{ height: ROW, background, opacity: gone ? 0.5 : 1 }} data-key={entry.name}>
            <TypeGlyph type={entry.type} size={18} />
            <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`} style={{ color: on ? g.text : g.soft }}>
                {leafOf(entry.name)}
            </span>
            <Lifetime seconds={seconds} className="shrink-0 whitespace-nowrap text-[11.5px]" />
        </button>
    );
}

/** The last column when a folder is open and no key: what the walk found in it, by type. */
function FolderSummary({ rk, folder }: { rk: RedisKeys; folder: Folder }) {
    const types = typeOrder.filter((type) => folder.types[type] > 0);
    return (
        <div className="min-h-0 flex-1 overflow-y-auto px-7 pt-6" data-summary>
            <h2 className={`${mono} text-[14.5px]`} style={{ color: g.text }}>
                {folder.path || `db${rk.db}`}
                {folder.path ? <span style={{ color: g.mute }}>*</span> : null}
            </h2>
            <p className="mt-1.5 text-[13px] tabular-nums" style={{ color: g.mute }}>
                {fmt.int(folder.count)} {folder.count === 1 ? "key" : "keys"} in the {fmt.int(rk.read)} read so far
            </p>
            <TypeMix types={folder.types} count={folder.count} className="mt-5 h-[8px] w-full max-w-[420px]" />
            <ul className="mt-4 max-w-[420px] space-y-1.5">
                {types.map((type) => (
                    <li key={type} className="flex items-center gap-2.5 text-[13px]">
                        <span aria-hidden className="size-[7px] rounded-full" style={{ background: typeColor[type] }} />
                        <span className="flex-1" style={{ color: g.soft }}>
                            {typeWord[type]}
                        </span>
                        <span className="tabular-nums" style={{ color: g.mute }}>
                            {fmt.int(folder.types[type])}
                        </span>
                    </li>
                ))}
            </ul>
            <p className="mt-6 max-w-[48ch] text-[12.5px] leading-[1.6]" style={{ color: g.mute }}>
                Pick a key in the column to open it. Counts grow as the walk reads more keys.
            </p>
        </div>
    );
}
