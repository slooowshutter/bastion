"use client";

// A, Columns: each folder opens in a new column to the right, one level at a time, as in Finder's column view and
// Transmit. The path is the columns themselves. The headers of a file, "Get info" on a folder and the bucket panel
// are the last column.

import { ChevronRight, Info } from "lucide-react";
import { useCallback, useLayoutEffect, useRef, useState } from "react";
import { Badge, IconButton, ProductionFrame, TagMark, fmt, g, mono, useDismiss } from "../../kit";
import { ancestors, bucketGroups, bucketOf, folderName } from "./logic";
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
    TypeNote,
    UploadButton,
    VersionsSwitch,
    VirtualRows,
    cold,
    listKeys,
    overallProgress,
    rowSelection,
    runningCount,
    selectedIndex,
} from "./parts";
import type { BucketApi, Row } from "./use-bucket";

const rowHeight = 32;

export function VariantA({ api }: { api: BucketApi }) {
    const columns = useRef<HTMLDivElement>(null);
    const levels = ancestors(api.place.prefix);
    // A new column scrolls into view, as Finder does.
    useLayoutEffect(() => {
        const element = columns.current;
        if (element) element.scrollLeft = element.scrollWidth;
    }, [api.place.prefix, api.place.bucket, api.selection?.key, api.selection?.kind]);
    return (
        <ProductionFrame on={api.production} className="@container flex flex-col">
            <Toolbar api={api} />
            <DropZone api={api} bucket={api.place.bucket} prefix={api.place.prefix} shown={api.initialUi.drop} className="min-h-0 flex-1">
                <div ref={columns} className="flex h-full overflow-x-auto [scrollbar-width:thin]">
                    <BucketsColumn api={api} />
                    {levels.slice(0, -1).map((prefix, index) => (
                        <LevelColumn key={prefix || "/"} api={api} prefix={prefix} openChild={levels[index + 1]} />
                    ))}
                    <CurrentColumn api={api} />
                    <DetailColumn api={api} />
                </div>
            </DropZone>
            <Sheets api={api} />
        </ProductionFrame>
    );
}

function Toolbar({ api }: { api: BucketApi }) {
    return (
        <header className="flex h-[52px] shrink-0 items-center gap-3 pl-5 pr-3" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
            <h2 className="shrink-0 text-[14px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                {api.bucket.name}
            </h2>
            <ConnectionLine bucket={api.bucket} />
            <div className="ml-auto flex shrink-0 items-center gap-1">
                <SearchField api={api} className="mr-1 w-[210px] @max-[900px]:w-[150px]" />
                <SortMenu api={api} />
                <VersionsSwitch api={api} />
                <TransfersButton api={api} />
                <UploadButton api={api} compact />
                <NewFolderButton api={api} />
                <EditsButton api={api} />
            </div>
        </header>
    );
}

function TransfersButton({ api }: { api: BucketApi }) {
    const [open, setOpen] = useState(api.initialUi.transfers);
    const close = useCallback(() => setOpen(false), []);
    const ref = useDismiss<HTMLDivElement>(open, close);
    if (!api.transfers.length) return null;
    const running = runningCount(api.transfers);
    return (
        <div ref={ref} className="relative">
            <button type="button" aria-expanded={open} onClick={() => setOpen(!open)} className="inline-flex h-7 items-center gap-2 rounded-lg px-2 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)] aria-expanded:bg-[var(--tint)]" style={{ color: g.text }}>
                <Ring value={overallProgress(api.transfers)} size={15} />
                {running ? `${running} running` : "Transfers"}
            </button>
            {open ? (
                <div className="absolute right-0 top-9 z-50 w-[392px] rounded-[14px] p-4" style={{ background: g.menu, boxShadow: "0 0 0 1px rgba(255,255,255,0.08), 0 28px 56px -16px rgba(8,8,6,0.9)" }}>
                    <div className="mb-3 flex items-center">
                        <h3 className="text-[13.5px] font-semibold" style={{ color: g.text }}>
                            Transfers
                        </h3>
                        {api.transfers.some((transfer) => transfer.state !== "running") ? (
                            <button type="button" onClick={api.clearDone} className="ml-auto rounded-md px-1.5 py-0.5 text-[12px] hover:bg-white/[0.06]" style={{ color: g.soft }}>
                                Clear finished
                            </button>
                        ) : null}
                    </div>
                    <TransferList api={api} />
                </div>
            ) : null}
        </div>
    );
}

// The columns -------------------------------------------------------------------------------------------------------------

const columnLine = `inset -1px 0 0 ${g.line}`;

function BucketsColumn({ api }: { api: BucketApi }) {
    return (
        <nav aria-label="Buckets" className="w-[212px] shrink-0 overflow-y-auto px-2 py-3" style={{ boxShadow: columnLine }}>
            {bucketGroups.map((group) => (
                <section key={group.connection.id} className="mb-4">
                    <div className="flex h-7 items-center gap-2 px-2.5">
                        <TagMark tag={group.connection.tag} size="sm" />
                        <span className="truncate text-[12px]" style={{ color: g.mute }}>
                            {group.connection.name}
                        </span>
                    </div>
                    {group.buckets.map((bucket) => {
                        const on = bucket.name === api.place.bucket;
                        return (
                            <div key={bucket.name} className={`group flex h-8 items-center rounded-lg transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                                <button type="button" aria-current={on || undefined} onClick={() => api.openBucket(bucket.name)} className="flex h-full min-w-0 flex-1 items-center gap-2 pl-2.5 text-left text-[13px]" style={{ color: on ? g.text : g.soft, fontWeight: on ? 500 : 400 }}>
                                    <span className="truncate">{bucket.name}</span>
                                </button>
                                <IconButton
                                    label={`About ${bucket.name}`}
                                    icon={Info}
                                    size={26}
                                    active={api.selection?.kind === "bucket" && api.selection.bucket === bucket.name}
                                    className="mr-0.5 opacity-0 focus-visible:opacity-100 group-hover:opacity-100 aria-pressed:opacity-100"
                                    onClick={() => {
                                        if (!on) api.openBucket(bucket.name);
                                        api.select({ bucket: bucket.name, kind: "bucket", key: "" });
                                    }}
                                />
                            </div>
                        );
                    })}
                </section>
            ))}
        </nav>
    );
}

/** A column above the current one: its first page, with the folder that is open marked. */
function LevelColumn({ api, prefix, openChild }: { api: BucketApi; prefix: string; openChild: string }) {
    const { rows } = api.levelOf(api.place.bucket, prefix);
    return (
        <div className="flex w-[226px] shrink-0 flex-col" style={{ boxShadow: columnLine }}>
            <ColumnTitle text={prefix ? folderName(prefix) : api.bucket.name} />
            <VirtualRows
                label={prefix || api.bucket.name}
                rows={rows}
                heightOf={() => rowHeight}
                focusIndex={rows.findIndex((row) => row.key === openChild)}
                className="flex-1 px-1.5 pb-3"
                render={(row) => <ColumnRow api={api} row={row} open={row.key === openChild} selected={false} dim />}
            />
        </div>
    );
}

function ColumnTitle({ text, aside }: { text: string; aside?: React.ReactNode }) {
    return (
        <div className="flex h-9 shrink-0 items-end gap-2 px-4 pb-1.5">
            <span className="truncate text-[12px]" style={{ color: g.mute }}>
                {text}
            </span>
            {aside ? <span className="ml-auto shrink-0">{aside}</span> : null}
        </div>
    );
}

/** The folder that is open now: its pages, sort, search and versions. */
function CurrentColumn({ api }: { api: BucketApi }) {
    const rows = api.rows;
    const current = selectedIndex(api, rows);
    const open = (row: Row) => (row.kind === "folder" ? api.openFolder(row.bucket, row.key) : api.select(rowSelection(row)));
    const pick = (row: Row) => (row.kind === "folder" ? api.select(rowSelection(row)) : api.select(rowSelection(row)));
    const wide = !api.selection || api.selection.kind === "bucket" ? "min-w-[420px]" : "min-w-[330px]";
    return (
        <div className={`flex ${wide} flex-1 flex-col`} style={{ boxShadow: columnLine }}>
            <ColumnTitle text={api.place.prefix ? folderName(api.place.prefix) : api.bucket.name} />
            <VirtualRows
                label={`Keys of ${api.place.prefix || api.bucket.name}`}
                rows={rows}
                heightOf={() => rowHeight}
                focusIndex={current}
                scrollEnd={api.initialUi.scrollEnd}
                onKeyDown={listKeys(api, rows, current, open, pick)}
                className="flex-1 px-1.5"
                render={(row) => <ColumnRow api={api} row={row} open={false} selected={api.selection?.kind !== "bucket" && row.kind !== "version" && api.selection?.key === row.key} detail dated={!api.selection} />}
                footer={<ListFooter api={api} className="px-3" />}
            />
            <div className="shrink-0 px-4 py-2.5" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                <ListStatus api={api} />
            </div>
        </div>
    );
}

function ColumnRow({ api, row, open, selected, dim = false, detail = false, dated = false }: { api: BucketApi; row: Row; open: boolean; selected: boolean; dim?: boolean; detail?: boolean; dated?: boolean }) {
    const base = "group flex h-8 w-full items-center gap-2 rounded-lg px-2.5 text-left text-[13px] transition-colors duration-150";
    if (row.kind === "folder") {
        const on = open || selected;
        return (
            <div className={`${base} ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
                <button type="button" onClick={() => api.openFolder(row.bucket, row.key)} className="flex h-full min-w-0 flex-1 items-center gap-2 text-left" style={{ color: on || !dim ? g.text : g.soft }}>
                    <FileGlyph kind="folder" />
                    <span className="truncate">{row.name.replace(/\/$/, "")}</span>
                </button>
                <FolderNote api={api} bucket={row.bucket} prefix={row.key} />
                <button
                    type="button"
                    aria-label={`Get info on ${row.name}`}
                    title="Get info"
                    onClick={() => {
                        api.select({ bucket: row.bucket, kind: "folder", key: row.key });
                        if (!api.walkOf(row.bucket, row.key)) api.getInfo(row.bucket, row.key);
                    }}
                    className="flex size-6 shrink-0 items-center justify-center rounded-md opacity-0 transition-opacity duration-150 hover:bg-white/[0.08] focus-visible:opacity-100 group-hover:opacity-100"
                    style={{ color: g.mute }}
                >
                    <Info size={13} aria-hidden />
                </button>
                <ChevronRight size={14} className="shrink-0" style={{ color: g.mute }} aria-hidden />
            </div>
        );
    }
    if (row.kind === "version") {
        const { version } = row;
        return (
            <button type="button" onClick={() => api.select(rowSelection(row))} className={`${base} hover:bg-[var(--tint)]`} style={{ paddingLeft: 30 }}>
                <span aria-hidden className="h-full w-px shrink-0" style={{ background: g.line }} />
                <span className="truncate text-[12.5px]" style={{ color: g.mute }}>
                    Version of <Time iso={version.modified} />
                </span>
                <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {fmt.bytes(version.size)}
                </span>
            </button>
        );
    }
    const { info } = row;
    const quiet = info.archived || info.deleted;
    return (
        <button type="button" onClick={() => api.select(rowSelection(row))} aria-current={selected || undefined} className={`${base} ${selected ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}>
            <Thumb info={info} size={20} radius={5} />
            <span className="min-w-0 flex-1 truncate" style={{ color: quiet ? g.mute : g.text, textDecoration: info.deleted ? "line-through" : undefined, textDecorationColor: "rgba(229,133,123,0.6)" }}>
                {row.name}
            </span>
            {info.wrongType ? <span role="img" aria-label="The type does not match the extension" title={`Type ${info.object.type}, expected ${info.expectedType}`} className="size-[6px] shrink-0 rounded-full" style={{ background: g.apricot }} /> : null}
            {info.deleted ? <Badge tone="red">Delete marker</Badge> : null}
            {info.archived ? (
                <span className="shrink-0 text-[12px]" style={{ color: cold }}>
                    {api.restoring.has(`${info.bucket}/${info.object.key}`) ? "Restoring" : "Archived"}
                </span>
            ) : null}
            {detail ? (
                <span className="hidden w-[64px] shrink-0 text-right text-[12px] tabular-nums @min-[1100px]:inline" style={{ color: g.mute }}>
                    {info.deleted ? "" : fmt.bytes(info.object.size)}
                </span>
            ) : null}
            {detail && dated ? (
                <span className="hidden w-[104px] shrink-0 text-right text-[12px] @min-[1100px]:inline" style={{ color: g.mute }}>
                    <Time iso={info.modified} />
                </span>
            ) : null}
        </button>
    );
}

// The last column: a file's headers, a folder's info, the bucket ---------------------------------------------------------

function DetailColumn({ api }: { api: BucketApi }) {
    const selection = api.selection;
    if (!selection) return null;
    let body: React.ReactNode = null;
    if (selection.kind === "bucket") {
        const bucket = bucketOf(selection.bucket);
        body = (
            <>
                <h3 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                    {bucket.name}
                </h3>
                <p className="mb-5 mt-1 text-[12.5px]" style={{ color: g.mute }}>
                    The bucket, read only
                </p>
                <BucketFacts bucket={bucket} labelWidth={84} />
            </>
        );
    } else if (selection.kind === "folder") {
        body = (
            <div className="space-y-5">
                <div>
                    <h3 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                        {folderName(selection.key)}
                    </h3>
                    <p className={`${mono} mt-1 text-[12px] [overflow-wrap:anywhere]`} style={{ color: g.mute }}>
                        {selection.bucket}/{selection.key}
                    </p>
                </div>
                <FolderInfo api={api} bucket={selection.bucket} prefix={selection.key} />
                <FolderActions api={api} bucket={selection.bucket} prefix={selection.key} />
            </div>
        );
    } else if (api.selectedInfo) {
        const info = api.selectedInfo;
        body = (
            <div className="space-y-4">
                <FilePreview info={info} height={196} />
                <FileTitle info={info} />
                <FileActions api={api} info={info} />
                <TypeNote api={api} info={info} />
                <ArchivedNote api={api} info={info} />
                <FileFacts info={info} labelWidth={88} />
                <FileVersions api={api} info={info} />
            </div>
        );
    }
    if (!body) return null;
    return (
        <aside key={`${selection.kind}:${selection.bucket}/${selection.key}`} aria-label="Details" className="w-[372px] shrink-0 overflow-y-auto px-5 pb-6 pt-5 [scrollbar-width:thin]" style={{ background: "rgba(255,255,255,0.012)" }}>
            {body}
        </aside>
    );
}
