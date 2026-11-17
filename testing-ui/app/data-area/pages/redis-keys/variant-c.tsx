"use client";

// C, Working grid: every key with its full name in a dense grid that sorts by name, type, lifetime or memory.
// The folders of ":" are a narrow rail that sets the scope; the open key is docked under the grid.

import { ChevronRight } from "lucide-react";
import { useLayoutEffect, useMemo, useRef, useState } from "react";
import { Grid, fmt, g, stroke, type GridColumn } from "../../kit";
import type { RedisKeys } from "./controller";
import { ConnectionMenu, DbMenu, DeleteMatchingButton, EditsSwitch, KeyBody, KeyHeader, KeyName, Lifetime, LocalState, MoreMenu, NoKey, PatternField, PendingBar, Size, TypeBadge, TypeMenu, WalkLine } from "./parts";
import { chainName, chainOf, childrenOf, folderAt, typeOrder, type Folder, type KeyEntry } from "./logic";

type SortKey = "name" | "type" | "ttl" | "bytes";

export function VariantC({ rk }: { rk: RedisKeys }) {
    const [scope, setScope] = useState("");
    const [sort, setSort] = useState<{ key: SortKey; dir: "asc" | "desc" }>({ key: "name", dir: "asc" });
    const folder = folderAt(rk.root, scope) ?? rk.root;
    const entry = rk.entryOf(rk.selected);
    return (
        <div className="flex h-full min-h-0 flex-col">
            <header className="flex shrink-0 flex-wrap items-center gap-x-3 gap-y-2 px-3 pb-2.5 pt-3">
                <span className="pl-2">
                    <ConnectionMenu rk={rk} compact />
                </span>
                {rk.connectionId === "upstash" ? (
                    <>
                        <DbMenu rk={rk} />
                        <span className="mx-1 h-4 w-px" style={{ background: g.line }} aria-hidden />
                        <PatternField rk={rk} className="w-[260px]" placeholder="Pattern, like cache:*" />
                        <TypeMenu rk={rk} />
                        <WalkLine rk={rk} className="min-w-0" />
                        <span className="flex-1" />
                        <DeleteMatchingButton rk={rk} />
                        <EditsSwitch rk={rk} />
                        <MoreMenu rk={rk} />
                    </>
                ) : null}
            </header>
            {rk.connectionId === "local" ? (
                <LocalState rk={rk} />
            ) : (
                <div className="flex min-h-0 flex-1 gap-2 px-2 pb-2">
                    <Rail rk={rk} scope={scope} onScope={setScope} />
                    <div className="flex min-w-0 flex-1 flex-col overflow-hidden rounded-[12px]" style={{ background: "rgba(255,255,255,0.025)" }}>
                        <KeyGrid rk={rk} folder={folder} sort={sort} onSort={(key) => setSort((now) => ({ key, dir: now.key === key && now.dir === "asc" ? "desc" : "asc" }))} />
                        <section className="flex h-[46%] min-h-[240px] shrink-0 flex-col" style={{ boxShadow: `inset 0 1px 0 ${g.line}`, background: "rgba(255,255,255,0.015)" }} aria-label="The open key">
                            {entry ? (
                                <>
                                    <div className="shrink-0 px-5 pb-3 pt-3.5">
                                        <KeyHeader rk={rk} entry={entry} value={rk.valueOf(entry)} />
                                    </div>
                                    <div className="min-h-0 flex-1 overflow-y-auto px-4 pb-4 [scrollbar-width:thin]">
                                        <KeyBody rk={rk} entry={entry} value={rk.valueOf(entry)} density="dense" />
                                    </div>
                                </>
                            ) : (
                                <NoKey rk={rk} />
                            )}
                            <PendingBar rk={rk} className="m-2.5 mt-0 shrink-0" />
                        </section>
                    </div>
                </div>
            )}
        </div>
    );
}

/** The folders only, as a rail: a click sets the scope of the grid. */
function Rail({ rk, scope, onScope }: { rk: RedisKeys; scope: string; onScope: (path: string) => void }) {
    const [open, setOpen] = useState<Set<string>>(() => new Set([...rk.expanded].filter((path) => path.split(":").length <= 2)));
    const rows = useMemo(() => {
        const out: { chain: Folder[]; depth: number }[] = [];
        const walk = (folder: Folder, depth: number) => {
            for (const child of childrenOf(folder).folders) {
                const chain = chainOf(child);
                const last = chain[chain.length - 1];
                out.push({ chain, depth });
                if (open.has(last.path) && last.folders.size <= 40) walk(last, depth + 1);
            }
        };
        walk(rk.root, 0);
        return out;
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [rk.root, rk.version, open]);
    const row = (path: string, label: React.ReactNode, count: number, depth: number, hasChildren: boolean) => {
        const on = scope === path;
        const isOpen = open.has(path);
        return (
            <div key={path || "all"} className={`group flex h-7 items-center rounded-[7px] pr-2 transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`} style={{ paddingLeft: 4 + depth * 12 }}>
                {hasChildren ? (
                    <button
                        type="button"
                        aria-label={isOpen ? `Fold ${path}` : `Open ${path}`}
                        aria-expanded={isOpen}
                        onClick={() =>
                            setOpen((set) => {
                                const next = new Set(set);
                                if (next.has(path)) next.delete(path);
                                else next.add(path);
                                return next;
                            })
                        }
                        className="flex size-5 shrink-0 items-center justify-center rounded"
                    >
                        <ChevronRight size={13} strokeWidth={stroke} className={`transition-transform duration-150 ${isOpen ? "rotate-90" : ""}`} style={{ color: g.mute }} aria-hidden />
                    </button>
                ) : (
                    <span className="w-5 shrink-0" />
                )}
                <button type="button" onClick={() => onScope(path)} aria-current={on ? "true" : undefined} className="flex h-full min-w-0 flex-1 items-center gap-2 text-left text-[12.5px]" data-scope={path}>
                    <span className="min-w-0 flex-1 truncate" style={{ color: on ? g.text : g.soft }}>
                        {label}
                    </span>
                    <span className="shrink-0 tabular-nums text-[11.5px]" style={{ color: g.mute }}>
                        {fmt.compact(count)}
                    </span>
                </button>
            </div>
        );
    };
    return (
        <nav className="w-[208px] shrink-0 overflow-y-auto py-1 [scrollbar-width:thin]" aria-label="Folders">
            {row("", "All keys", rk.root.count, 0, false)}
            <div className="h-1.5" />
            {rows.map(({ chain, depth }) => {
                const last = chain[chain.length - 1];
                // A folder that fans out into one folder per id (cache:fight:<id>:) stops here: the grid lists them.
                return row(last.path, chainName(chain), last.count, depth, last.folders.size > 0 && last.folders.size <= 40);
            })}
        </nav>
    );
}

const typeRank = Object.fromEntries(typeOrder.map((type, index) => [type, index])) as Record<KeyEntry["type"], number>;

function KeyGrid({ rk, folder, sort, onSort }: { rk: RedisKeys; folder: Folder; sort: { key: SortKey; dir: "asc" | "desc" }; onSort: (key: SortKey) => void }) {
    const box = useRef<HTMLDivElement>(null);
    const [width, setWidth] = useState(900);
    useLayoutEffect(() => {
        const element = box.current;
        if (!element) return;
        const observer = new ResizeObserver(() => setWidth(element.clientWidth));
        observer.observe(element);
        setWidth(element.clientWidth);
        return () => observer.disconnect();
    }, []);
    const keys = useMemo(() => {
        const out: KeyEntry[] = [];
        const gather = (item: Folder) => {
            for (const entry of item.keys.values()) out.push(entry);
            for (const child of item.folders.values()) gather(child);
        };
        gather(folder);
        const dir = sort.dir === "asc" ? 1 : -1;
        const by: Record<SortKey, (a: KeyEntry, b: KeyEntry) => number> = {
            name: (a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0),
            type: (a, b) => typeRank[a.type] - typeRank[b.type] || (a.name < b.name ? -1 : 1),
            // A key with no lifetime lives longest.
            ttl: (a, b) => (a.ttl ?? Infinity) - a.readAt / 1000 - ((b.ttl ?? Infinity) - b.readAt / 1000) || (a.name < b.name ? -1 : 1),
            bytes: (a, b) => a.bytes - b.bytes,
        };
        return out.sort((a, b) => by[sort.key](a, b) * dir);
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [folder, rk.version, sort]);

    // The open key in view, once, when the grid first holds it.
    const revealed = useRef<string | null>(null);
    useLayoutEffect(() => {
        if (!rk.selected || revealed.current === rk.selected) return;
        const index = keys.findIndex((entry) => entry.name === rk.selected);
        const scroller = box.current?.querySelector<HTMLElement>('[role="grid"]');
        if (index < 0 || !scroller) return;
        revealed.current = rk.selected;
        const top = 40 + index * 28;
        if (top < scroller.scrollTop || top > scroller.scrollTop + scroller.clientHeight - 40) scroller.scrollTop = Math.max(0, top - scroller.clientHeight / 3);
    }, [keys, rk.selected]);

    const fixed = 116 + 96 + 96;
    const columns: GridColumn<KeyEntry>[] = [
        { key: "name", label: "Key", width: Math.max(280, width - fixed - 2), render: (entry) => <KeyName name={entry.name} className="text-[12.5px]" /> },
        { key: "type", label: "Type", width: 116, render: (entry) => <TypeBadge type={entry.type} /> },
        { key: "ttl", label: "Lifetime", width: 96, align: "right", render: (entry) => (entry.ttl === null ? <span style={{ color: g.faint }}>None</span> : <Lifetime seconds={rk.remaining(entry)} className="whitespace-nowrap" />) },
        { key: "bytes", label: "Memory", width: 96, align: "right", render: (entry) => <Size bytes={entry.bytes} className="whitespace-nowrap" /> },
    ];
    return (
        <div ref={box} className="flex min-h-0 flex-1 flex-col">
            <Grid
                columns={columns}
                rows={keys}
                rowKey={(entry) => entry.name}
                selected={rk.selected}
                onSelect={(name) => rk.select(name)}
                density="dense"
                sort={sort}
                onSort={(key) => onSort(key as SortKey)}
                rowEdit={(entry) => (rk.pending.some((edit) => edit.key === entry.name && edit.op === "unlink") ? "deleted" : undefined)}
                cellEdit={(entry, column) => rk.pending.some((edit) => edit.key === entry.name && ((column === "ttl" && edit.op === "expire") || (column === "name" && edit.op === "rename")))}
                className="min-h-0 flex-1"
                footer={
                    keys.length === 0 ? (
                        <p className="px-3 py-6 text-[13px]" style={{ color: g.mute }}>
                            {rk.filtering ? "No key read so far matches. Read more to look further." : "Reading the first batch."}
                        </p>
                    ) : (
                        <p className="px-3 py-3 text-[12px] tabular-nums" style={{ color: g.mute }}>
                            {fmt.int(keys.length)} {keys.length === 1 ? "key" : "keys"} read in {folder.path ? folder.path : `db${rk.db}`}
                        </p>
                    )
                }
            />
        </div>
    );
}
