"use client";

// C, Reading: a calm list under a breadcrumb. Roomy rows with a picture of each file, one quiet line under its name,
// and actions only on hover. A file opens as a sheet over the list (Quick Look), with its picture and its headers;
// "Get info" and the bucket panel open the same way. Transfers float in a tray at the bottom.

import { ChevronDown, Ellipsis, Info, Link2, X } from "lucide-react";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Fragment, useCallback, useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Badge, IconButton, MenuButton, MenuItem, ProductionFrame, dataVars, ease, floatShadow, fmt, g, mono } from "../../kit";
import { ancestors, bucketOf, connectionOf, folderName, storageName } from "./logic";
import {
    ArchivedNote,
    BucketFacts,
    BucketMenuItems,
    DropZone,
    FileActions,
    FileFacts,
    FileGlyph,
    FileMenu,
    FilePreview,
    FileVersions,
    FolderActions,
    FolderInfo,
    FolderNote,
    ListFooter,
    ListStatus,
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

type Look = "file" | "folder" | "bucket" | null;
const opensLook = new Set(["wrong-type", "versions", "archived", "info", "info-done", "bucket"]);

export function VariantC({ api, state }: { api: BucketApi; state: string | null }) {
    const [look, setLook] = useState<Look>(() => (state && opensLook.has(state) ? (api.selection?.kind === "bucket" ? "bucket" : api.selection?.kind === "folder" ? "folder" : "file") : null));
    const rows = api.rows;
    const current = selectedIndex(api, rows);
    const open = (row: Row) => {
        if (row.kind === "folder") api.openFolder(row.bucket, row.key);
        else {
            api.select(rowSelection(row));
            setLook("file");
        }
    };
    const closeLook = useCallback(() => setLook(null), []);
    return (
        <ProductionFrame on={api.production} className="@container flex flex-col">
            <Header api={api} onBucket={() => {
                api.select({ bucket: api.place.bucket, kind: "bucket", key: "" });
                setLook("bucket");
            }} />
            <DropZone api={api} bucket={api.place.bucket} prefix={api.place.prefix} shown={api.initialUi.drop} className="min-h-0 flex-1">
                <VirtualRows
                    label={`Files of ${api.place.prefix || api.bucket.name}`}
                    rows={rows}
                    heightOf={(row) => (row.kind === "version" ? 36 : 56)}
                    focusIndex={current}
                    scrollEnd={api.initialUi.scrollEnd}
                    onKeyDown={listKeys(api, rows, current, open, (row) => api.select(rowSelection(row)))}
                    className="h-full px-6 @min-[1100px]:px-10"
                    render={(row) => (
                        <div className="mx-auto h-full max-w-[940px]">
                            <ReadingRow
                                api={api}
                                row={row}
                                selected={row.kind !== "version" && api.selection?.kind !== "bucket" && api.selection?.bucket === row.bucket && api.selection?.key === row.key}
                                onOpen={() => open(row)}
                                onInfo={() => {
                                    api.select({ bucket: row.bucket, kind: "folder", key: row.key });
                                    if (!api.walkOf(row.bucket, row.key)) api.getInfo(row.bucket, row.key);
                                    setLook("folder");
                                }}
                            />
                        </div>
                    )}
                    footer={
                        <div className="mx-auto max-w-[940px]">
                            <ListFooter api={api} className="px-3" />
                            {!rows.length ? <EmptyNote api={api} /> : null}
                        </div>
                    }
                />
            </DropZone>
            <div className="shrink-0 px-6 py-3 @min-[1100px]:px-10">
                <div className="mx-auto max-w-[940px] px-3">
                    <ListStatus api={api} />
                </div>
            </div>
            <Tray api={api} />
            <Looks api={api} look={look} onClose={closeLook} />
            <Sheets api={api} />
        </ProductionFrame>
    );
}

function EmptyNote({ api }: { api: BucketApi }) {
    return (
        <p className="px-3 py-10 text-center text-[13px]" style={{ color: g.mute }}>
            {api.query ? `No key starts with ${api.place.prefix}${api.query}.` : "This folder is empty. Drop files here to upload them."}
        </p>
    );
}

// The breadcrumb ---------------------------------------------------------------------------------------------------------

function Header({ api, onBucket }: { api: BucketApi; onBucket: () => void }) {
    const levels = ancestors(api.place.prefix);
    const connection = connectionOf(api.bucket);
    const editsOn = api.edits.has(connection.id);
    return (
        <header className="shrink-0 px-6 pb-4 pt-5 @min-[1100px]:px-10">
            <div className="mx-auto flex max-w-[940px] flex-col gap-3 px-3">
                <div className="flex items-center gap-3">
                    <nav aria-label="Path" className="flex min-w-0 flex-1 items-center gap-1 text-[15px] font-semibold tracking-[-0.01em]">
                        <MenuButton label="Choose a bucket" className="-ml-2 h-8 shrink-0 px-2" width={268} menu={(close) => <BucketMenuItems api={api} close={close} />}>
                            <span aria-hidden className="size-[7px] rounded-full" style={{ background: connection.tag === "production" ? g.red : connection.tag === "remote" ? g.apricot : g.green }} />
                            <span style={{ color: levels.length > 1 ? g.soft : g.text }}>{api.bucket.name}</span>
                            <ChevronDown size={14} style={{ color: g.mute }} aria-hidden />
                        </MenuButton>
                        {levels.slice(1).map((prefix, index) => (
                            <Fragment key={prefix}>
                                <span className="font-normal" style={{ color: g.faint }}>
                                    /
                                </span>
                                <button type="button" onClick={() => api.openFolder(api.place.bucket, prefix)} className="min-w-0 truncate rounded-md px-1.5 py-0.5 hover:bg-[var(--tint)]" style={{ color: index === levels.length - 2 ? g.text : g.soft }}>
                                    {folderName(prefix)}
                                </button>
                            </Fragment>
                        ))}
                    </nav>
                    <SearchField api={api} className="w-[230px] @max-[900px]:w-[160px]" />
                    {editsOn ? <UploadButton api={api} tone="ghost" /> : null}
                    <MenuButton
                        label="More"
                        className="size-8 justify-center text-[var(--mute)] hover:text-[var(--text)]"
                        align="right"
                        width={250}
                        menu={(close) => (
                            <>
                                <MenuItem
                                    onClick={() => {
                                        close();
                                        onBucket();
                                    }}
                                >
                                    About {api.bucket.name}
                                </MenuItem>
                                <MenuItem
                                    hint={editsOn ? undefined : "Edits off"}
                                    onClick={() => {
                                        close();
                                        api.withEdits(api.place.bucket, () => api.setSheet({ kind: "new-folder", bucket: api.place.bucket, prefix: api.place.prefix }), "to make a folder");
                                    }}
                                >
                                    New folder
                                </MenuItem>
                                <div className="my-1 h-px" style={{ background: g.line }} />
                                <MenuItem
                                    selected={editsOn}
                                    onClick={() => {
                                        close();
                                        if (editsOn) api.setEditsFor(connection.id, false);
                                        else api.setSheet({ kind: "edits", connection: connection.id });
                                    }}
                                >
                                    Edits on {connection.name}
                                </MenuItem>
                            </>
                        )}
                    >
                        <Ellipsis size={16} aria-hidden />
                    </MenuButton>
                </div>
                <div className="flex min-h-7 items-center gap-3 text-[12.5px]" style={{ color: g.mute }}>
                    <span className="truncate">
                        <span style={{ color: connection.tag === "production" ? g.red : g.soft }}>{connection.tag === "production" ? "Production" : connection.tag === "remote" ? "Remote" : "Local"}</span>, {connection.name}.{" "}
                        {api.bucket.public && api.bucket.publicUrl ? `Public at ${api.bucket.publicUrl.replace("https://", "")}.` : "Private: files open with a signed link."} {editsOn ? <span style={{ color: g.text }}>Edits on.</span> : "Edits off."}
                    </span>
                    <span className="ml-auto flex shrink-0 items-center gap-1">
                        <VersionsSwitch api={api} />
                        <SortMenu api={api} />
                    </span>
                </div>
            </div>
        </header>
    );
}

// One row ------------------------------------------------------------------------------------------------------------------

function ReadingRow({ api, row, selected, onOpen, onInfo }: { api: BucketApi; row: Row; selected: boolean; onOpen: () => void; onInfo: () => void }) {
    const base = `group flex h-full items-center gap-3.5 rounded-[12px] px-3 transition-colors duration-150 ${selected ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`;
    if (row.kind === "version") {
        return (
            <div className="flex h-full items-center gap-3 pl-[60px] pr-3 text-[12.5px]" style={{ color: g.mute }}>
                <span aria-hidden className="h-full w-px" style={{ background: g.line }} />
                {row.version.marker ? <Badge tone="red">Delete marker</Badge> : <span style={{ color: g.soft }}>Version</span>}
                <Time iso={row.version.modified} />
                {row.version.marker ? null : <span className="tabular-nums">{fmt.bytes(row.version.size)}</span>}
                <span className={`${mono} min-w-0 truncate text-[11.5px]`} style={{ color: g.faint }}>
                    {row.version.id}
                </span>
                {row.version.marker ? null : (
                    <button type="button" onClick={() => api.restoreVersion(row.bucket, row.key, row.version)} className="ml-auto shrink-0 rounded-md px-2 py-1 text-[12px] opacity-0 transition-opacity duration-150 hover:bg-white/[0.08] focus-visible:opacity-100 group-hover:opacity-100 [div:hover>&]:opacity-100" style={{ color: g.text }}>
                        Restore this version
                    </button>
                )}
            </div>
        );
    }
    if (row.kind === "folder") {
        return (
            <div className={base}>
                <button type="button" onClick={onOpen} className="flex h-full min-w-0 flex-1 items-center gap-3.5 text-left">
                    <span className="flex size-9 shrink-0 items-center justify-center rounded-[9px]" style={{ background: "rgba(255,255,255,0.05)" }}>
                        <FileGlyph kind="folder" size={17} />
                    </span>
                    <span className="min-w-0">
                        <span className="block truncate text-[13.5px]" style={{ color: g.text }}>
                            {row.name.replace(/\/$/, "")}
                        </span>
                        <span className="mt-0.5 block text-[12px]" style={{ color: g.mute }}>
                            <FolderNote api={api} bucket={row.bucket} prefix={row.key} idle="Folder" />
                        </span>
                    </span>
                </button>
                <button type="button" onClick={onInfo} className="shrink-0 rounded-lg px-2.5 py-1.5 text-[12.5px] opacity-0 transition-opacity duration-150 hover:bg-white/[0.08] focus-visible:opacity-100 group-hover:opacity-100" style={{ color: g.text }}>
                    Get info
                </button>
            </div>
        );
    }
    const { info } = row;
    const restoring = api.restoring.has(row.id);
    return (
        <div className={base} aria-current={selected || undefined}>
            <button type="button" onClick={onOpen} className="flex h-full min-w-0 flex-1 items-center gap-3.5 text-left">
                <Thumb info={info} size={36} radius={9} />
                <span className="min-w-0">
                    <span className="block truncate text-[13.5px]" style={{ color: info.archived || info.deleted ? g.mute : g.text, textDecoration: info.deleted ? "line-through" : undefined, textDecorationColor: "rgba(229,133,123,0.6)" }}>
                        {row.name}
                    </span>
                    <span className="mt-0.5 block truncate text-[12px]" style={{ color: g.mute }}>
                        {info.deleted ? (
                            <span>
                                <span style={{ color: g.red }}>Deleted</span>, {(info.versions?.length ?? 1) - 1} old {(info.versions?.length ?? 1) - 1 === 1 ? "version" : "versions"} kept
                            </span>
                        ) : info.archived ? (
                            <span>
                                <span style={{ color: cold }}>{restoring ? "Restoring" : "Archived"}</span> in {storageName[info.object.storageClass]}, {fmt.bytes(info.object.size)}
                            </span>
                        ) : (
                            <span>
                                <span style={{ color: info.wrongType ? g.apricot : undefined }}>{info.object.type}</span>, {fmt.bytes(info.object.size)}
                            </span>
                        )}
                    </span>
                </span>
            </button>
            <span className="hidden shrink-0 text-[12.5px] @min-[760px]:inline group-hover:hidden" style={{ color: g.soft }}>
                <Time iso={info.modified} />
            </span>
            <span className="hidden shrink-0 items-center gap-0.5 group-focus-within:flex group-hover:flex">
                {info.archived || info.deleted ? null : <IconButton label="Copy link" icon={Link2} onClick={() => api.setSheet({ kind: "link", bucket: row.bucket, key: row.key })} />}
                <IconButton
                    label="Headers"
                    icon={Info}
                    onClick={() => {
                        api.select(rowSelection(row));
                        onOpen();
                    }}
                />
                <FileMenu api={api} info={info} />
            </span>
        </div>
    );
}

// The sheets of this variant: Quick Look of a file, Get info of a folder, the bucket -----------------------------------------

function Looks({ api, look, onClose }: { api: BucketApi; look: Look; onClose: () => void }) {
    const selection = api.selection;
    let title = "";
    let detail: React.ReactNode = null;
    let body: React.ReactNode = null;
    let actions: React.ReactNode = null;
    let width = 760;
    if (look === "file" && api.selectedInfo) {
        const info = api.selectedInfo;
        title = info.name;
        detail = <span className={`${mono} text-[12px] [overflow-wrap:anywhere]`}>{info.object.key}</span>;
        body = (
            <div className="grid gap-6 @min-[700px]:grid-cols-[minmax(0,1fr)_minmax(0,1.1fr)]">
                <div className="space-y-4">
                    <FilePreview info={info} height={260} />
                    <TypeNote api={api} info={info} />
                    <ArchivedNote api={api} info={info} />
                </div>
                <div className="space-y-5">
                    <FileFacts info={info} labelWidth={96} />
                    <FileVersions api={api} info={info} />
                </div>
            </div>
        );
        actions = <FileActions api={api} info={info} wrap={false} />;
    } else if (look === "folder" && selection?.kind === "folder") {
        title = `${folderName(selection.key)}`;
        detail = <span className={`${mono} text-[12px]`}>{selection.bucket}/{selection.key}</span>;
        body = <FolderInfo api={api} bucket={selection.bucket} prefix={selection.key} />;
        actions = <FolderActions api={api} bucket={selection.bucket} prefix={selection.key} />;
        width = 540;
    } else if (look === "bucket") {
        const bucket = bucketOf(selection?.bucket ?? api.place.bucket);
        title = bucket.name;
        detail = "The bucket, read only";
        body = <BucketFacts bucket={bucket} />;
        width = 580;
    }
    return <LookSheet open={Boolean(body)} title={title} detail={detail} actions={actions} width={width} onClose={onClose} hidden={api.sheet !== null}>{body}</LookSheet>;
}

/** A sheet over the list. Unlike a decision sheet it stays open while its own menus and sheets are used. */
function LookSheet({ open, title, detail, actions, width, onClose, hidden, children }: { open: boolean; title: string; detail: React.ReactNode; actions: React.ReactNode; width: number; onClose: () => void; hidden: boolean; children: React.ReactNode }) {
    const reduced = useReducedMotion();
    const panel = useRef<HTMLDivElement>(null);
    useEffect(() => {
        if (!open || hidden) return;
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape" && !document.querySelector('[role="menu"]')) onClose();
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [open, hidden, onClose]);
    if (typeof document === "undefined") return null;
    return createPortal(
        <AnimatePresence>
            {open ? (
                <motion.div key="look" className="fixed inset-0 z-[140] flex items-start justify-center bg-[rgba(10,10,9,0.5)] pt-[9vh]" style={dataVars} initial={reduced ? false : { opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.14, ease }} onPointerDown={(event) => event.target === event.currentTarget && onClose()}>
                    <motion.div
                        ref={panel}
                        role="dialog"
                        aria-modal="true"
                        aria-label={title}
                        initial={reduced ? false : { opacity: 0, y: -8, scale: 0.99 }}
                        animate={{ opacity: 1, y: 0, scale: 1 }}
                        transition={{ duration: 0.16, ease }}
                        className="@container flex max-h-[82vh] flex-col overflow-hidden rounded-[16px]"
                        style={{ width: `min(${width}px, calc(100vw - 48px))`, background: "#212120", boxShadow: floatShadow, color: g.text }}
                    >
                        <div className="flex items-start gap-3 px-6 pb-4 pt-5">
                            <div className="min-w-0 flex-1">
                                <h2 className="text-[15px] font-semibold [overflow-wrap:anywhere] tracking-[-0.01em]">{title}</h2>
                                {detail ? (
                                    <div className="mt-1 text-[13px]" style={{ color: g.mute }}>
                                        {detail}
                                    </div>
                                ) : null}
                            </div>
                            <IconButton label="Close" icon={X} onClick={onClose} />
                        </div>
                        <div className="min-h-0 flex-1 overflow-y-auto px-6 pb-5 [scrollbar-width:thin]">{children}</div>
                        {actions ? (
                            <div className="flex shrink-0 items-center px-6 py-4" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                                {actions}
                            </div>
                        ) : null}
                    </motion.div>
                </motion.div>
            ) : null}
        </AnimatePresence>,
        document.body,
    );
}

// The tray of transfers --------------------------------------------------------------------------------------------------------

function Tray({ api }: { api: BucketApi }) {
    const [open, setOpen] = useState(api.initialUi.transfers);
    const [hidden, setHidden] = useState(false);
    const running = runningCount(api.transfers);
    useEffect(() => {
        if (running) setHidden(false);
    }, [running]);
    if (!api.transfers.length || hidden) return null;
    return (
        <section aria-label="Transfers" className="absolute bottom-5 right-5 z-30 w-[372px] overflow-hidden rounded-[14px]" style={{ background: g.raised, boxShadow: floatShadow }}>
            <div className="flex h-11 items-center gap-2.5 pl-4 pr-2">
                <Ring value={overallProgress(api.transfers)} size={15} />
                <button type="button" aria-expanded={open} onClick={() => setOpen(!open)} className="min-w-0 flex-1 truncate text-left text-[13px] font-medium" style={{ color: g.text }}>
                    {running ? `${running} ${running === 1 ? "transfer" : "transfers"} running` : "Transfers finished"}
                </button>
                <IconButton label={open ? "Fold the transfers" : "Unfold the transfers"} icon={ChevronDown} onClick={() => setOpen(!open)} className={open ? "" : "rotate-180"} />
                {running ? null : <IconButton label="Close the transfers" icon={X} onClick={() => setHidden(true)} />}
            </div>
            {open ? (
                <div className="max-h-[340px] overflow-y-auto px-4 pb-4 pt-1 [scrollbar-width:thin]">
                    <TransferList api={api} />
                </div>
            ) : null}
        </section>
    );
}
