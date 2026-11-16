"use client";

// Inspector: a working grid. Every connection is one dense row that sorts by any column and filters by words, tag
// and kind; up and down move, Return opens. The selected connection has every fact and every action in the panel on
// the right, and a Production one wears the red border there. "Add a connection" takes the place of the panel.

import { ChevronDown, Plus } from "lucide-react";
import { useEffect, useMemo, useState } from "react";
import type { Tag } from "../../data";
import { Button, Facts, Field, Grid, MenuButton, MenuItem, ProductionFrame, Segmented, Source, TagMark, g, mono, tagName, type GridColumn } from "../../kit";
import { families, makerOf, placeOf, rankOfFile, tagRule } from "./logic";
import { needsYou, type Home, type Item } from "./model";
import { AddActions, AddressField, ConnectionMenu, KindIcon, Lede, Recognition, StateWords, TagChoice, Trouble, useBringIntoView } from "./parts";

/** What "Open" opens, said on its button. */
const openWord: Record<string, string> = {
    "sql-rows": "Open its tables",
    "redis-keys": "Open its keys",
    bucket: "Open its buckets",
    "warehouse-table": "Open its datasets",
    documents: "Open its documents",
    search: "Open its indexes",
    "vectors-map": "Open its map",
    queues: "Open its queues",
};

const tagOrder: Record<Tag, number> = { local: 0, remote: 1, production: 2 };
const stateOrder = (item: Item) => (item.live.kind === "connected" ? 3 : item.found.kind === "failed" ? 0 : item.found.kind === "needs-password" ? 1 : 2);
const sorters: Record<string, (a: Item, b: Item) => number> = {
    name: (a, b) => a.connection.name.localeCompare(b.connection.name),
    kind: (a, b) => a.connection.product.localeCompare(b.connection.product),
    tag: (a, b) => tagOrder[a.connection.tag] - tagOrder[b.connection.tag],
    state: (a, b) => stateOrder(a) - stateOrder(b),
    holds: (a, b) => a.connection.summary.localeCompare(b.connection.summary),
    found: (a, b) => rankOfFile(a.connection.source.file) - rankOfFile(b.connection.source.file),
};

export function VariantD({ home }: { home: Home }) {
    useBringIntoView(home.focus);
    const [selected, setSelected] = useState<string | null>(home.focus ?? home.items[0]?.connection.id ?? null);
    useEffect(() => {
        if (home.focus) setSelected(home.focus);
    }, [home.focus]);
    const [tag, setTag] = useState<"all" | Tag>("all");
    const [family, setFamily] = useState<string | null>(null);
    const [sort, setSort] = useState<{ key: string; dir: "asc" | "desc" } | null>(null);
    const rows = useMemo(() => {
        const kept = home.items.filter((item) => home.shown(item) && (tag === "all" || item.connection.tag === tag) && (!family || families.find((entry) => entry.id === family)?.kinds.includes(item.connection.kind)));
        if (!sort) return kept;
        const sorted = [...kept].sort(sorters[sort.key]);
        return sort.dir === "asc" ? sorted : sorted.reverse();
    }, [home, tag, family, sort]);
    const item = home.items.find((entry) => entry.connection.id === selected) ?? null;
    const count = (value: Tag) => home.items.filter((entry) => entry.connection.tag === value).length;

    const columns: GridColumn<Item>[] = [
        {
            key: "name",
            label: "Name",
            width: 216,
            render: (row) => (
                <span className="flex min-w-0 items-center gap-2.5">
                    <KindIcon kind={row.connection.kind} size={20} />
                    <span className="truncate font-medium">{row.connection.name}</span>
                </span>
            ),
        },
        { key: "kind", label: "Kind", width: 168, render: (row) => <span style={{ color: g.soft }}>{row.connection.product}</span> },
        { key: "tag", label: "Tag", width: 116, render: (row) => <TagMark tag={row.connection.tag} size="sm" /> },
        {
            key: "state",
            label: "State",
            width: 168,
            render: (row) =>
                row.live.kind === "connected" ? (
                    <span className="text-[12.5px]" style={{ color: g.mute }}>
                        Connected
                    </span>
                ) : (
                    <StateWords item={row} size="sm" />
                ),
        },
        { key: "holds", label: "Holds", width: 196, render: (row) => <span style={{ color: g.soft }}>{row.connection.summary}</span> },
        { key: "found", label: "Found in", width: 268, render: (row) => <Source connection={row.connection} className="truncate" /> },
    ];

    const move = (step: number) => {
        const at = rows.findIndex((row) => row.connection.id === selected);
        const next = rows[Math.max(0, Math.min(rows.length - 1, at + step))];
        if (next) {
            setSelected(next.connection.id);
            home.setFocus(next.connection.id);
        }
    };

    return (
        <div data-variant="d" className="@container flex h-full">
            <div className="flex min-w-0 flex-1 flex-col">
                <div className="flex shrink-0 flex-wrap items-center gap-2 px-4 pb-2 pt-3">
                    <Field placeholder="Filter" aria-label="Filter connections" autoComplete="off" spellCheck={false} value={home.query} onChange={(event) => home.setQuery(event.target.value)} className="w-[200px]" />
                    <Segmented
                        label="Tag"
                        value={tag}
                        onChange={setTag}
                        options={[
                            { id: "all", label: <span className="tabular-nums">All {home.items.length}</span> },
                            ...(["local", "remote", "production"] as Tag[]).map((value) => ({
                                id: value,
                                label: (
                                    <span className="tabular-nums">
                                        {tagName[value]} {count(value)}
                                    </span>
                                ),
                            })),
                        ]}
                    />
                    <MenuButton
                        label="Kind"
                        className="h-8 px-2.5 text-[12.5px] text-[var(--soft)] hover:text-[var(--text)]"
                        menu={(close) => (
                            <>
                                <MenuItem
                                    selected={!family}
                                    onClick={() => {
                                        setFamily(null);
                                        close();
                                    }}
                                >
                                    Every kind
                                </MenuItem>
                                {families.map((entry) => (
                                    <MenuItem
                                        key={entry.id}
                                        selected={family === entry.id}
                                        hint={home.items.filter((value) => entry.kinds.includes(value.connection.kind)).length}
                                        onClick={() => {
                                            setFamily(entry.id);
                                            close();
                                        }}
                                    >
                                        {entry.name}
                                    </MenuItem>
                                ))}
                            </>
                        )}
                    >
                        {family ? families.find((entry) => entry.id === family)?.name : "Every kind"}
                        <ChevronDown size={13} strokeWidth={1.6} aria-hidden style={{ color: g.mute }} />
                    </MenuButton>
                    <span className="flex-1" />
                    <Button icon={Plus} onClick={() => home.setAdding(true)}>
                        Add a connection
                    </Button>
                </div>
                <div
                    tabIndex={0}
                    aria-label="Connections. Up and down move, Return opens."
                    className="flex min-h-0 flex-1 flex-col rounded-[10px] outline-none focus-visible:shadow-[inset_0_0_0_1.5px_rgba(237,236,234,0.35)]"
                    onKeyDown={(event) => {
                        if (event.key === "ArrowDown" || event.key === "ArrowUp") {
                            event.preventDefault();
                            move(event.key === "ArrowDown" ? 1 : -1);
                        } else if (event.key === "Enter" && item) home.open(item);
                    }}
                >
                    <Grid
                        density="dense"
                        columns={columns}
                        rows={rows}
                        rowKey={(row) => row.connection.id}
                        selected={selected}
                        onSelect={(key) => {
                            setSelected(key);
                            home.setAdding(false);
                        }}
                        sort={sort}
                        onSort={(key) => setSort((now) => (now?.key === key ? (now.dir === "asc" ? { key, dir: "desc" } : null) : { key, dir: "asc" }))}
                        className="min-h-0 flex-1 px-2"
                        footer={
                            <div className="px-3 py-3">
                                {rows.length ? (
                                    <Lede home={home} />
                                ) : (
                                    <span className="text-[13px]" style={{ color: g.mute }}>
                                        No connection matches these filters.
                                    </span>
                                )}
                            </div>
                        }
                    />
                </div>
            </div>
            <aside aria-label={home.adding ? "Add a connection" : "The selected connection"} className="my-2 mr-2 w-[312px] shrink-0 overflow-hidden rounded-[12px] @5xl:w-[348px]" style={{ background: "rgba(255,255,255,0.032)" }}>
                <ProductionFrame on={!home.adding && item?.connection.tag === "production"}>
                    <div className="h-full overflow-y-auto p-5 [scrollbar-width:thin]">{home.adding ? <AddPanel home={home} /> : item ? <Inspector item={item} home={home} /> : null}</div>
                </ProductionFrame>
            </aside>
        </div>
    );
}

function Inspector({ item, home }: { item: Item; home: Home }) {
    const { connection } = item;
    const connected = item.live.kind === "connected";
    return (
        <div data-connection={connection.id}>
            <div className="flex items-start gap-3">
                <KindIcon kind={connection.kind} size={40} />
                <div className="min-w-0 flex-1 pt-0.5">
                    <h3 className="truncate text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                        {connection.name}
                    </h3>
                    <p className="truncate text-[12.5px]" style={{ color: g.mute }}>
                        {makerOf(connection) ?? connection.product}
                    </p>
                </div>
                <ConnectionMenu item={item} home={home} className="-mr-1.5" />
            </div>

            <div className="mt-5">
                {connected ? (
                    <Button tone="primary" className="w-full" onClick={() => home.open(item)}>
                        {openWord[connection.page] ?? "Open"}
                    </Button>
                ) : (
                    <div className="rounded-[10px] p-3" style={{ background: needsYou(item) ? "rgba(255,255,255,0.04)" : undefined }}>
                        <StateWords item={item} />
                        <div className="mt-2.5">
                            <Trouble item={item} home={home} />
                        </div>
                    </div>
                )}
            </div>

            <div className="mt-6">
                <Facts
                    labelWidth={72}
                    rows={[
                        ["Holds", connection.summary || <span style={{ color: g.mute }}>Read at the first connect</span>],
                        ["Server", connection.server || <span style={{ color: g.mute }}>Read at the first connect</span>],
                        ["Found in", <Source key="source" connection={connection} className="[overflow-wrap:anywhere]" />],
                        [
                            "Address",
                            <code key="address" className={`${mono} text-[12px] leading-[18px] [overflow-wrap:anywhere]`} style={{ color: g.soft }}>
                                {connection.address}
                            </code>,
                        ],
                        ["Runs on", placeOf(connection, home.machine)],
                        ["Edits", connection.edits ? "On, they wait for ⌘S" : "Off"],
                    ]}
                />
            </div>

            <div className="mt-6">
                <p className="mb-2 text-[12.5px]" style={{ color: g.mute }}>
                    Tag, for this project
                </p>
                <TagChoice value={connection.tag} onChange={(tag) => home.setTag(connection.id, tag)} />
                <p className="mt-2 text-[12.5px] leading-[18px]" style={{ color: g.mute }}>
                    {tagRule[connection.tag]}
                </p>
            </div>

            <button type="button" onClick={home.settings} className="mt-5 rounded-md text-[12.5px] underline decoration-white/20 underline-offset-[3px] transition-colors duration-150 hover:text-[var(--text)]" style={{ color: g.soft }}>
                Connection settings
            </button>
        </div>
    );
}

function AddPanel({ home }: { home: Home }) {
    return (
        <div>
            <h3 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                Add a connection
            </h3>
            <p className="mt-1 text-[12.5px] leading-[18px]" style={{ color: g.mute }}>
                For a store the engine did not find in the files of this workspace.
            </p>
            <AddressField home={home} autoFocus={!home.draft.text} className="mt-4" placeholder="Paste an address" />
            <div className="mt-4">
                <Recognition home={home} />
            </div>
            <div className="mt-5">
                <AddActions home={home} note={false} />
            </div>
            <p className="mt-3 text-[12px] leading-[18px]" style={{ color: g.mute }}>
                Kept in the Keychain of {home.machine}, not in a file.
            </p>
        </div>
    );
}
