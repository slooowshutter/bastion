"use client";

// A, Tree and panel: the folders of ":" on the left with every fact on each row, the open key on the right.

import { ChevronRight } from "lucide-react";
import { Fragment, useMemo } from "react";
import { g, mono, stroke } from "../../kit";
import type { RedisKeys } from "./controller";
import { ConnectionMenu, DbMenu, EditsSwitch, KeyBody, KeyHeader, Lifetime, LocalState, MoreMenu, NoKey, PatternField, PendingBar, Size, TypeBadge, TypeMenu, WalkLine, useRevealSelected, useRows } from "./parts";
import { flatten, leafOf, type TreeRow } from "./logic";

const ROW = 30;

export function VariantA({ rk }: { rk: RedisKeys }) {
    return (
        <div className="flex h-full min-h-0 flex-col">
            <header className="flex h-14 shrink-0 items-center gap-3 pl-5 pr-3">
                <ConnectionMenu rk={rk} />
                {rk.connectionId === "upstash" ? <DbMenu rk={rk} /> : null}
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
                <div className="flex min-h-0 flex-1 gap-2 px-2 pb-2">
                    <TreePane rk={rk} />
                    <KeyPanel rk={rk} />
                </div>
            )}
        </div>
    );
}

function TreePane({ rk }: { rk: RedisKeys }) {
    // The rows follow the walk: a new batch adds keys and grows the counts.
    // eslint-disable-next-line react-hooks/exhaustive-deps
    const rows = useMemo(() => flatten(rk.root, rk.expanded), [rk.root, rk.expanded, rk.version]);
    const list = useRows(rows.length, ROW);
    useRevealSelected(rows, rk.selected, list.reveal);
    return (
        <aside className="flex w-[clamp(320px,34%,460px)] shrink-0 flex-col" aria-label="Keys">
            <div className="flex items-center gap-2 px-3">
                <PatternField rk={rk} className="flex-1" />
                <TypeMenu rk={rk} />
            </div>
            <WalkLine rk={rk} className="px-4 pb-2 pt-2.5" />
            <div ref={list.ref} className="min-h-0 flex-1 overflow-y-auto px-2 pb-3 [scrollbar-width:thin]" role="tree" aria-label="Keys by folder">
                <div style={{ height: list.before }} />
                {rows.slice(list.first, list.last).map((row) => (
                    <Row key={row.kind === "folder" ? `f:${row.folder.path}` : `k:${row.entry.name}`} rk={rk} row={row} />
                ))}
                <div style={{ height: list.after }} />
                {rows.length === 0 ? (
                    <p className="px-3 py-6 text-[13px]" style={{ color: g.mute }}>
                        {rk.filtering ? "No key read so far matches. Read more to look further." : "Reading the first batch."}
                    </p>
                ) : null}
            </div>
        </aside>
    );
}

function Row({ rk, row }: { rk: RedisKeys; row: TreeRow }) {
    const pad = 8 + row.depth * 16;
    if (row.kind === "folder") {
        return (
            <button type="button" role="treeitem" aria-expanded={row.open} onClick={() => rk.toggle(row.folder.path)} className="flex w-full items-center gap-1.5 rounded-[8px] pr-3 text-left text-[13px] transition-colors duration-150 hover:bg-[var(--tint)]" style={{ height: ROW, paddingLeft: pad, color: g.soft }} data-folder={row.folder.path}>
                <ChevronRight size={14} strokeWidth={stroke} className={`shrink-0 transition-transform duration-150 ${row.open ? "rotate-90" : ""}`} style={{ color: g.mute }} aria-hidden />
                <span className="min-w-0 flex-1 truncate">
                    {row.chain.map((item, index) => (
                        <Fragment key={item.path}>
                            {index ? (
                                <span className="mx-1" style={{ color: g.faint }}>
                                    /
                                </span>
                            ) : null}
                            <span style={{ color: g.text }}>{item.name}</span>
                        </Fragment>
                    ))}
                </span>
                <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {row.folder.count.toLocaleString("en-US")}
                </span>
            </button>
        );
    }
    const { entry } = row;
    const on = rk.selected === entry.name;
    const seconds = rk.remaining(entry);
    const gone = seconds !== null && seconds <= 0;
    return (
        <button
            type="button"
            role="treeitem"
            aria-selected={on}
            onClick={() => rk.select(entry.name)}
            title={entry.name}
            className={`flex w-full items-center gap-2 rounded-[8px] pr-2.5 text-left transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
            style={{ height: ROW, paddingLeft: pad + 20, opacity: gone ? 0.5 : 1 }}
            data-key={entry.name}
        >
            <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`} style={{ color: on ? g.text : g.soft }}>
                {leafOf(entry.name)}
            </span>
            <TypeBadge type={entry.type} />
            <Lifetime seconds={seconds} className="w-[52px] shrink-0 whitespace-nowrap text-right" />
            <Size bytes={entry.bytes} className="w-[62px] shrink-0 whitespace-nowrap text-right" />
        </button>
    );
}

function KeyPanel({ rk }: { rk: RedisKeys }) {
    const entry = rk.entryOf(rk.selected);
    return (
        <section className="flex min-w-0 flex-1 flex-col overflow-hidden rounded-[12px]" style={{ background: "rgba(255,255,255,0.028)" }} aria-label="The open key">
            {entry ? (
                <>
                    <div className="shrink-0 px-6 pb-4 pt-5">
                        <KeyHeader rk={rk} entry={entry} value={rk.valueOf(entry)} />
                    </div>
                    <div className="min-h-0 flex-1 overflow-y-auto px-5 pb-6 [scrollbar-width:thin]">
                        <KeyBody rk={rk} entry={entry} value={rk.valueOf(entry)} />
                    </div>
                </>
            ) : (
                <NoKey rk={rk} />
            )}
            <PendingBar rk={rk} className="m-3 mt-0 shrink-0" />
        </section>
    );
}
