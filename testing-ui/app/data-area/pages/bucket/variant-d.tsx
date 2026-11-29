"use client";

// D, Two panes: two folders side by side, as in Transmit and Commander. The pane in front takes the search, the sort
// and the keys; a click on the other brings it to the front. A move is a drag from one pane to the other. The details
// of the selection, and the transfers, sit in a drawer under both panes.

import { ChevronDown, ChevronRight, GripVertical } from "lucide-react";
import { Fragment, useLayoutEffect, useRef, useState } from "react";
import { Badge, MenuButton, MenuItem, ProductionFrame, Segmented, TagMark, fmt, g, mono, say } from "../../kit";
import { ancestors, bucketGroups, bucketOf, connectionOf, folderName, leaf, type Place } from "./logic";
import {
    ArchivedNote,
    BucketFacts,
    ConnectionLine,
    DropZone,
    EditsButton,
    FileActions,
    FileFacts,
    FileGlyph,
    FilePreview,
    FileTitle,
    FileVersions,
    FolderActions,
    FolderInfo,
    FolderNote,
    ListFooter,
    ListStatus,
    NewFolderButton,
    Ring,
    SearchField,
    Sheets,
    SortMenu,
    Thumb,
    Time,
    TransferList,
    TransferRow,
    TypeNote,
    UploadButton,
    VersionsSwitch,
    VirtualRows,
    cold,
    contents,
    listKeys,
    overallProgress,
    rowSelection,
    runningCount,
    selectedIndex,
} from "./parts";
import type { BucketApi, Row, Transfer } from "./use-bucket";

type Side = "left" | "right";
const dragType = "application/x-bastion-key";

function otherFor(state: string | null, place: Place): Place {
    if (state === "move") return { bucket: "fitfight-media", prefix: "archive/" };
    if (state === "uploads") return { bucket: "fitfight-media", prefix: "group-images/" };
    if (place.bucket === "fitfight-exports") return { bucket: "fitfight-exports", prefix: "exports/2026/10/" };
    if (place.bucket === "fitfight-uploads") return { bucket: "fitfight-media", prefix: "" };
    return { bucket: "fitfight-uploads", prefix: "" };
}

export function VariantD({ api, state }: { api: BucketApi; state: string | null }) {
    const [other, setOther] = useState<Place>(() => otherFor(state, api.place));
    const [otherPages, setOtherPages] = useState(1);
    const [front, setFront] = useState<Side>("left");
    const [drawer, setDrawer] = useState<"details" | "transfers">(api.initialUi.transfers ? "transfers" : "details");
    const [drawerOpen, setDrawerOpen] = useState(true);
    /** Brings the other pane to the front: it becomes the place the search, the sort and the keys act on. */
    const swap = () => {
        const previous = api.place;
        api.openFolder(other.bucket, other.prefix);
        setOther(previous);
        setOtherPages(1);
        setFront(front === "left" ? "right" : "left");
    };
    const production = api.production || connectionOf(bucketOf(other.bucket)).tag === "production";
    const moveBetween = (from: { bucket: string; key: string }, to: Place) => {
        if (bucketOf(from.bucket).connection !== bucketOf(to.bucket).connection) {
            say(`${connectionOf(bucketOf(from.bucket)).name} and ${connectionOf(bucketOf(to.bucket)).name} are two stores: download, then upload`);
            return;
        }
        if (from.bucket !== to.bucket) {
            say("A move between two buckets copies through the store: open both in the same bucket to move by drag");
            return;
        }
        const target = to.prefix + leaf(from.key);
        if (target === from.key || to.prefix.startsWith(from.key)) return;
        api.withEdits(from.bucket, () => api.setSheet({ kind: "move", bucket: from.bucket, key: from.key, folder: from.key.endsWith("/"), to: target }), "to move");
    };
    const panes: Record<Side, React.ReactNode> = {
        left: null,
        right: null,
    };
    panes[front] = <FrontPane api={api} moveBetween={moveBetween} />;
    panes[front === "left" ? "right" : "left"] = <BackPane api={api} place={other} pages={otherPages} setPlace={(place) => { setOther(place); setOtherPages(1); }} loadMore={() => setOtherPages(otherPages + 1)} swap={swap} moveBetween={moveBetween} />;
    return (
        <ProductionFrame on={production} className="@container flex flex-col">
            <Toolbar api={api} drawer={drawer} openTransfers={() => { setDrawer("transfers"); setDrawerOpen(true); }} />
            <div className="grid min-h-0 flex-1 grid-cols-2 gap-2 px-2 pt-2">
                {panes.left}
                {panes.right}
            </div>
            <Drawer api={api} tab={drawer} setTab={setDrawer} open={drawerOpen} setOpen={setDrawerOpen} />
            <Sheets api={api} />
        </ProductionFrame>
    );
}

function Toolbar({ api, drawer, openTransfers }: { api: BucketApi; drawer: string; openTransfers: () => void }) {
    const running = runningCount(api.transfers);
    return (
        <header className="flex h-12 shrink-0 items-center gap-2 pl-5 pr-3">
            <ConnectionLine bucket={api.bucket} />
            <div className="ml-auto flex shrink-0 items-center gap-1">
                <SearchField api={api} className="mr-1 w-[220px] @max-[900px]:w-[150px]" />
                <SortMenu api={api} />
                <VersionsSwitch api={api} />
                {api.transfers.length ? (
                    <button type="button" onClick={openTransfers} aria-pressed={drawer === "transfers"} className="inline-flex h-7 items-center gap-2 rounded-lg px-2 text-[12.5px] hover:bg-[var(--tint)]" style={{ color: g.text }}>
                        <Ring value={overallProgress(api.transfers)} size={14} />
                        {running ? `${running} running` : "Transfers"}
                    </button>
                ) : null}
                <UploadButton api={api} compact />
                <NewFolderButton api={api} />
                <EditsButton api={api} />
            </div>
        </header>
    );
}

// The panes -------------------------------------------------------------------------------------------------------------------

function PaneShell({ front, place, children, onBucket, onPrefix }: { front: boolean; place: Place; children: React.ReactNode; onBucket: (bucket: string) => void; onPrefix: (prefix: string) => void }) {
    const bucket = bucketOf(place.bucket);
    const connection = connectionOf(bucket);
    const levels = ancestors(place.prefix);
    return (
        <section
            aria-label={`${front ? "Front" : "Back"} pane, ${place.bucket}/${place.prefix}`}
            className="flex min-h-0 min-w-0 flex-col overflow-hidden rounded-[14px] transition-shadow duration-150"
            style={{ background: front ? "rgba(255,255,255,0.03)" : "rgba(255,255,255,0.012)", boxShadow: front ? "inset 0 0 0 1px rgba(237,236,234,0.13)" : `inset 0 0 0 1px ${g.line}` }}
        >
            <div className="flex h-11 shrink-0 items-center gap-1 px-2.5">
                <MenuButton
                    label="Choose a bucket"
                    className="h-7 shrink-0 px-1.5 text-[13px] font-semibold"
                    width={268}
                    menu={(close) => (
                        <>
                            {bucketGroups.map((group) => (
                                <Fragment key={group.connection.id}>
                                    <div className="flex items-center gap-2 px-2.5 pb-1 pt-2">
                                        <TagMark tag={group.connection.tag} size="sm" />
                                        <span className="text-[12px]" style={{ color: g.mute }}>
                                            {group.connection.name}
                                        </span>
                                    </div>
                                    {group.buckets.map((item) => (
                                        <MenuItem
                                            key={item.name}
                                            selected={item.name === place.bucket}
                                            onClick={() => {
                                                onBucket(item.name);
                                                close();
                                            }}
                                        >
                                            {item.name}
                                        </MenuItem>
                                    ))}
                                </Fragment>
                            ))}
                        </>
                    )}
                >
                    <span aria-hidden className="size-[7px] rounded-full" style={{ background: connection.tag === "production" ? g.red : connection.tag === "remote" ? g.apricot : g.green }} title={connection.tag} />
                    <span style={{ color: front ? g.text : g.soft }}>{bucket.name}</span>
                    <ChevronDown size={13} style={{ color: g.mute }} aria-hidden />
                </MenuButton>
                <nav aria-label="Path" className="flex min-w-0 items-center gap-0.5 overflow-hidden text-[13px]">
                    {levels.slice(1).map((prefix, index) => (
                        <Fragment key={prefix}>
                            <ChevronRight size={12} className="shrink-0" style={{ color: g.faint }} aria-hidden />
                            <button type="button" onClick={() => onPrefix(prefix)} className="min-w-0 truncate rounded-md px-1 py-0.5 hover:bg-[var(--tint)]" style={{ color: index === levels.length - 2 && front ? g.text : g.soft }}>
                                {folderName(prefix)}
                            </button>
                        </Fragment>
                    ))}
                </nav>
            </div>
            {children}
        </section>
    );
}

function FrontPane({ api, moveBetween }: { api: BucketApi; moveBetween: (from: { bucket: string; key: string }, to: Place) => void }) {
    const rows = api.rows;
    const current = selectedIndex(api, rows);
    const open = (row: Row) => (row.kind === "folder" ? api.openFolder(row.bucket, row.key) : api.select(rowSelection(row)));
    return (
        <PaneShell front place={api.place} onBucket={api.openBucket} onPrefix={(prefix) => api.openFolder(api.place.bucket, prefix)}>
            <KeyDrop place={api.place} moveBetween={moveBetween}>
                <DropZone api={api} bucket={api.place.bucket} prefix={api.place.prefix} shown={api.initialUi.drop} className="flex min-h-0 flex-1 flex-col">
                    <VirtualRows
                        label={`Keys of ${api.place.prefix || api.bucket.name}`}
                        rows={rows}
                        heightOf={(row) => (row.kind === "version" ? 28 : 32)}
                        focusIndex={current}
                        scrollEnd={api.initialUi.scrollEnd}
                        onKeyDown={listKeys(api, rows, current, open, (row) => api.select(rowSelection(row)))}
                        className="flex-1 px-1.5"
                        render={(row) => <PaneRow api={api} row={row} selected={row.kind !== "version" && api.selection?.kind !== "bucket" && api.selection?.bucket === row.bucket && api.selection?.key === row.key} onOpen={() => open(row)} />}
                        footer={<ListFooter api={api} className="px-3" />}
                    />
                </DropZone>
            </KeyDrop>
            <PaneFoot api={api} place={api.place}>
                <ListStatus api={api} />
            </PaneFoot>
        </PaneShell>
    );
}

function BackPane({ api, place, pages, setPlace, loadMore, swap, moveBetween }: { api: BucketApi; place: Place; pages: number; setPlace: (place: Place) => void; loadMore: () => void; swap: () => void; moveBetween: (from: { bucket: string; key: string }, to: Place) => void }) {
    const level = api.levelOf(place.bucket, place.prefix, pages);
    const more = level.more;
    return (
        <PaneShell front={false} place={place} onBucket={(bucket) => setPlace({ bucket, prefix: "" })} onPrefix={(prefix) => setPlace({ ...place, prefix })}>
            <KeyDrop place={place} moveBetween={moveBetween}>
                <DropZone api={api} bucket={place.bucket} prefix={place.prefix} className="flex min-h-0 flex-1 flex-col">
                    <VirtualRows
                        label={`Keys of ${place.prefix || place.bucket}`}
                        rows={level.rows}
                        heightOf={(row) => (row.kind === "version" ? 28 : 32)}
                        className="flex-1 px-1.5"
                        render={(row) => (
                            <PaneRow
                                api={api}
                                row={row}
                                selected={row.kind !== "version" && api.selection?.kind !== "bucket" && api.selection?.bucket === row.bucket && api.selection?.key === row.key}
                                onOpen={() => (row.kind === "folder" ? setPlace({ bucket: row.bucket, prefix: row.key }) : api.select(rowSelection(row)))}
                            />
                        )}
                        footer={
                            more ? (
                                <div className="flex items-center gap-3 px-3 py-4 text-[12.5px]" style={{ color: g.mute }}>
                                    {fmt.int(level.loaded)} keys loaded, more in the bucket
                                    <button type="button" onClick={loadMore} className="rounded-md px-1.5 py-0.5 font-medium hover:bg-[var(--tint)]" style={{ color: g.text }}>
                                        Load more
                                    </button>
                                </div>
                            ) : null
                        }
                    />
                </DropZone>
            </KeyDrop>
            <PaneFoot api={api} place={place}>
                <p className="flex items-center gap-2 text-[12.5px]" style={{ color: g.mute }}>
                    {more ? `First ${fmt.int(level.loaded)} keys` : contents(level.rows.filter((row) => row.kind === "folder").length, level.rows.filter((row) => row.kind === "file").length)}
                    <button type="button" onClick={swap} className="rounded-md px-1.5 py-0.5 font-medium hover:bg-[var(--tint)]" style={{ color: g.text }}>
                        Bring to front
                    </button>
                </p>
            </PaneFoot>
        </PaneShell>
    );
}

/** A pane accepts a key dragged from the other one: the move sheet opens with this folder as the place to go. */
function KeyDrop({ place, moveBetween, children }: { place: Place; moveBetween: (from: { bucket: string; key: string }, to: Place) => void; children: React.ReactNode }) {
    const [over, setOver] = useState(false);
    return (
        <div
            className="relative flex min-h-0 flex-1 flex-col"
            onDragOver={(event) => {
                if (![...event.dataTransfer.types].includes(dragType)) return;
                event.preventDefault();
                event.dataTransfer.dropEffect = "move";
                setOver(true);
            }}
            onDragLeave={() => setOver(false)}
            onDrop={(event) => {
                const raw = event.dataTransfer.getData(dragType);
                setOver(false);
                if (!raw) return;
                event.preventDefault();
                const from = JSON.parse(raw) as { bucket: string; key: string };
                moveBetween(from, place);
            }}
        >
            {children}
            {over ? (
                <div className="pointer-events-none absolute inset-1.5 z-20 flex items-end justify-center rounded-[10px] pb-5" style={{ boxShadow: "inset 0 0 0 1.5px rgba(237,236,234,0.34)", background: "rgba(237,236,234,0.04)" }}>
                    <span className="rounded-lg px-3 py-1.5 text-[12.5px]" style={{ background: g.menu, color: g.text }}>
                        Move to <span className={mono}>{place.bucket}/{place.prefix}</span>
                    </span>
                </div>
            ) : null}
        </div>
    );
}

/** The transfers that land in this pane or leave it, under its rows: state shown where it happens. */
function PaneFoot({ api, place, children }: { api: BucketApi; place: Place; children: React.ReactNode }) {
    const here = api.transfers.filter((transfer) => transfer.state === "running" && touches(transfer, place));
    return (
        <div className="shrink-0" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
            {here.length ? (
                <ul className="space-y-3 px-4 pb-1 pt-3">
                    {here.slice(0, 2).map((transfer) => (
                        <TransferRow key={transfer.id} api={api} transfer={transfer} compact />
                    ))}
                </ul>
            ) : null}
            <div className="flex min-h-9 items-center px-4 py-2">{children}</div>
        </div>
    );
}

function touches(transfer: Transfer, place: Place): boolean {
    if (transfer.bucket !== place.bucket) return false;
    if (transfer.kind === "upload") return transfer.prefix.startsWith(place.prefix);
    if (transfer.kind === "move") return transfer.from.startsWith(place.prefix) || transfer.to.startsWith(place.prefix);
    return transfer.prefix.startsWith(place.prefix);
}

function PaneRow({ api, row, selected, onOpen }: { api: BucketApi; row: Row; selected: boolean; onOpen: () => void }) {
    const base = `group flex h-full w-full items-center gap-2 rounded-lg px-2 text-left text-[13px] transition-colors duration-150 ${selected ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`;
    const drag = (event: React.DragEvent) => {
        event.dataTransfer.setData(dragType, JSON.stringify({ bucket: row.bucket, key: row.key }));
        event.dataTransfer.effectAllowed = "move";
    };
    if (row.kind === "version")
        return (
            <div className="flex h-full items-center gap-2.5 pl-9 pr-2 text-[12px]" style={{ color: g.mute }}>
                {row.version.marker ? <Badge tone="red">Delete marker</Badge> : <span>Version</span>}
                <Time iso={row.version.modified} />
                <span className="ml-auto tabular-nums">{row.version.marker ? "" : fmt.bytes(row.version.size)}</span>
            </div>
        );
    if (row.kind === "folder")
        return (
            <div draggable onDragStart={drag} className={base}>
                <GripVertical size={12} className="-ml-1 shrink-0 opacity-0 group-hover:opacity-60" style={{ color: g.mute }} aria-hidden />
                <button type="button" onClick={onOpen} className="flex h-full min-w-0 flex-1 items-center gap-2 text-left">
                    <FileGlyph kind="folder" size={15} />
                    <span className="truncate" style={{ color: g.text }}>
                        {row.name.replace(/\/$/, "")}
                    </span>
                </button>
                <FolderNote
                    api={api}
                    bucket={row.bucket}
                    prefix={row.key}
                    idle={
                        <button
                            type="button"
                            onClick={() => {
                                api.select({ bucket: row.bucket, kind: "folder", key: row.key });
                                if (!api.walkOf(row.bucket, row.key)) api.getInfo(row.bucket, row.key);
                            }}
                            className="shrink-0 rounded-md px-1.5 py-0.5 text-[12px] opacity-0 transition-opacity duration-150 hover:bg-white/[0.08] focus-visible:opacity-100 group-hover:opacity-100"
                            style={{ color: g.text }}
                        >
                            Get info
                        </button>
                    }
                />
            </div>
        );
    const { info } = row;
    return (
        <div draggable onDragStart={drag} className={base} aria-current={selected || undefined}>
            <GripVertical size={12} className="-ml-1 shrink-0 opacity-0 group-hover:opacity-60" style={{ color: g.mute }} aria-hidden />
            <button type="button" onClick={onOpen} className="flex h-full min-w-0 flex-1 items-center gap-2 text-left">
                <Thumb info={info} size={20} radius={5} />
                <span className="min-w-0 flex-1 truncate" style={{ color: info.archived || info.deleted ? g.mute : g.text, textDecoration: info.deleted ? "line-through" : undefined, textDecorationColor: "rgba(229,133,123,0.6)" }}>
                    {row.name}
                </span>
            </button>
            {info.wrongType ? (
                <span className={`${mono} hidden shrink-0 text-[11.5px] @min-[1200px]:inline`} style={{ color: g.apricot }} title={`The extension says ${info.expectedType}`}>
                    {info.object.type}
                </span>
            ) : null}
            {info.deleted ? <Badge tone="red">Delete marker</Badge> : null}
            {info.archived ? (
                <span className="shrink-0 text-[12px]" style={{ color: cold }}>
                    {api.restoring.has(row.id) ? "Restoring" : "Archived"}
                </span>
            ) : null}
            <span className="w-[62px] shrink-0 text-right text-[12px] tabular-nums" style={{ color: g.mute }}>
                {info.deleted ? "" : fmt.bytes(info.object.size)}
            </span>
        </div>
    );
}

// The drawer: details of the selection, or the transfers ----------------------------------------------------------------------

function Drawer({ api, tab, setTab, open, setOpen }: { api: BucketApi; tab: "details" | "transfers"; setTab: (tab: "details" | "transfers") => void; open: boolean; setOpen: (open: boolean) => void }) {
    const ref = useRef<HTMLDivElement>(null);
    useLayoutEffect(() => {
        ref.current?.scrollTo({ top: 0 });
    }, [api.selection?.key, tab]);
    const running = runningCount(api.transfers);
    return (
        <section aria-label="Drawer" className="mx-2 mb-2 mt-2 shrink-0 overflow-hidden rounded-[14px]" style={{ background: "rgba(255,255,255,0.03)", boxShadow: `inset 0 0 0 1px ${g.line}` }}>
            <div className="flex h-11 items-center gap-3 pl-3 pr-2">
                <Segmented
                    size="sm"
                    label="Drawer"
                    value={tab}
                    onChange={(id) => {
                        setTab(id);
                        setOpen(true);
                    }}
                    options={[
                        { id: "details", label: "Details" },
                        { id: "transfers", label: running ? `Transfers ${running}` : "Transfers" },
                    ]}
                />
                <span className="min-w-0 truncate text-[12.5px]" style={{ color: g.mute }}>
                    {tab === "details" ? (api.selection ? (api.selection.kind === "bucket" ? `The bucket ${api.selection.bucket}` : `${api.selection.bucket}/${api.selection.key}`) : "Select a file or a folder. Drag one onto the other pane to move it.") : "Uploads, moves and deletes, newest first"}
                </span>
                <button type="button" aria-expanded={open} aria-label={open ? "Fold the drawer" : "Unfold the drawer"} onClick={() => setOpen(!open)} className="ml-auto flex size-7 items-center justify-center rounded-lg hover:bg-[var(--tint)]" style={{ color: g.mute }}>
                    <ChevronDown size={15} className={`transition-transform duration-150 ${open ? "" : "rotate-180"}`} />
                </button>
            </div>
            {open ? (
                <div ref={ref} className="h-[238px] overflow-y-auto px-4 pb-4 [scrollbar-width:thin]">
                    {tab === "transfers" ? <TransferList api={api} className="grid grid-cols-1 gap-x-8 gap-y-4 space-y-0 @min-[1100px]:grid-cols-2" /> : <Details api={api} />}
                </div>
            ) : null}
        </section>
    );
}

function Details({ api }: { api: BucketApi }) {
    const selection = api.selection;
    if (!selection)
        return (
            <div className="flex h-full items-center gap-8 px-1">
                <div className="max-w-[420px]">
                    <BucketFacts bucket={api.bucket} labelWidth={84} />
                </div>
            </div>
        );
    if (selection.kind === "bucket")
        return (
            <div className="max-w-[640px] px-1">
                <BucketFacts bucket={bucketOf(selection.bucket)} labelWidth={84} />
            </div>
        );
    if (selection.kind === "folder")
        return (
            <div className="grid gap-8 px-1 @min-[900px]:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
                <div>
                    <h3 className="text-[14px] font-semibold" style={{ color: g.text }}>
                        {folderName(selection.key)}
                    </h3>
                    <p className={`${mono} mb-4 mt-1 text-[12px] [overflow-wrap:anywhere]`} style={{ color: g.mute }}>
                        {selection.bucket}/{selection.key}
                    </p>
                    <FolderActions api={api} bucket={selection.bucket} prefix={selection.key} />
                </div>
                <FolderInfo api={api} bucket={selection.bucket} prefix={selection.key} />
            </div>
        );
    const info = api.selectedInfo;
    if (!info) return null;
    return (
        <div className="grid gap-6 px-1 @min-[900px]:grid-cols-[220px_minmax(0,1fr)_minmax(0,1fr)]">
            <FilePreview info={info} height={206} className="hidden @min-[900px]:flex" />
            <div className="min-w-0 space-y-3.5">
                <FileTitle info={info} />
                <FileActions api={api} info={info} />
                <TypeNote api={api} info={info} />
                <ArchivedNote api={api} info={info} />
            </div>
            <div className="min-w-0 space-y-5">
                <FileFacts info={info} labelWidth={92} />
                <FileVersions api={api} info={info} />
            </div>
        </div>
    );
}
