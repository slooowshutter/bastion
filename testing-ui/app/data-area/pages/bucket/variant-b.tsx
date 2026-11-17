"use client";

// B, Workbench: a dense grid between the bucket tree and an inspector that never closes. The tree opens one level at
// a time; the grid shows type and storage class for every key, so a wrong type or an archived file stands out in a
// column; the inspector shows the file, the folder or, when nothing is selected, the bucket itself.

import { ChevronDown, ChevronRight, Info, PanelLeft } from "lucide-react";
import { Fragment, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { Badge, Grid, IconButton, MenuButton, ProductionFrame, TagMark, fmt, g, mono, type GridColumn } from "../../kit";
import { ancestors, bucketGroups, bucketOf, folderName, storageName } from "./logic";
import {
    ArchivedNote,
    BucketFacts,
    BucketMenuItems,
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
    Time,
    TransferList,
    TypeNote,
    UploadButton,
    VersionsSwitch,
    cold,
    listKeys,
    overallProgress,
    rowSelection,
    runningCount,
    selectedIndex,
} from "./parts";
import type { BucketApi, Row } from "./use-bucket";

function useWidth<T extends HTMLElement>() {
    const ref = useRef<T>(null);
    const [width, setWidth] = useState(1200);
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const observer = new ResizeObserver(() => setWidth(element.clientWidth));
        observer.observe(element);
        setWidth(element.clientWidth);
        return () => observer.disconnect();
    }, []);
    return [ref, width] as const;
}

export function VariantB({ api }: { api: BucketApi }) {
    const [root, width] = useWidth<HTMLDivElement>();
    const narrow = width < 1080;
    const [treeOpen, setTreeOpen] = useState(false);
    const showTree = !narrow || treeOpen;
    return (
        <ProductionFrame on={api.production}>
            <div ref={root} className="@container relative flex h-full">
                {showTree ? <Tree api={api} overlay={narrow} onClose={() => setTreeOpen(false)} /> : null}
                <main className="flex min-w-0 flex-1 flex-col" style={{ boxShadow: `inset 1px 0 0 ${narrow ? "transparent" : g.line}, inset -1px 0 0 ${g.line}` }}>
                    <Header api={api} narrow={narrow} onTree={() => setTreeOpen(!treeOpen)} />
                    <DropZone api={api} bucket={api.place.bucket} prefix={api.place.prefix} shown={api.initialUi.drop} className="flex min-h-0 flex-1 flex-col">
                        <KeyGrid api={api} />
                    </DropZone>
                    <div className="flex h-9 shrink-0 items-center px-4" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                        <ListStatus api={api} />
                    </div>
                    <TransfersBand api={api} />
                </main>
                <Inspector api={api} width={narrow ? 320 : width > 1600 ? 392 : 364} />
            </div>
            <Sheets api={api} />
        </ProductionFrame>
    );
}

// The tree of buckets and folders, one level at a time ------------------------------------------------------------------

function Tree({ api, overlay, onClose }: { api: BucketApi; overlay: boolean; onClose: () => void }) {
    const [open, setOpen] = useState<Set<string>>(() => new Set(ancestors(api.place.prefix).map((prefix) => `${api.place.bucket}/${prefix}`)));
    // The folder that opens in the grid opens in the tree too.
    useEffect(() => {
        setOpen((set) => {
            const next = new Set(set);
            for (const prefix of ancestors(api.place.prefix)) next.add(`${api.place.bucket}/${prefix}`);
            return next;
        });
    }, [api.place]);
    const toggle = (id: string) =>
        setOpen((set) => {
            const next = new Set(set);
            if (next.has(id)) next.delete(id);
            else next.add(id);
            return next;
        });
    return (
        <nav aria-label="Buckets and folders" className={`flex w-[264px] shrink-0 flex-col overflow-y-auto py-3 [scrollbar-width:thin] ${overlay ? "absolute inset-y-0 left-0 z-40" : ""}`} style={{ background: overlay ? g.raised : undefined, boxShadow: overlay ? "12px 0 32px -12px rgba(8,8,6,0.7)" : undefined }}>
            {overlay ? (
                <div className="mb-1 flex justify-end px-2">
                    <IconButton label="Hide the buckets" icon={PanelLeft} onClick={onClose} />
                </div>
            ) : null}
            {bucketGroups.map((group) => (
                <section key={group.connection.id} className="mb-4 px-2">
                    <div className="px-2.5 pb-1">
                        <div className="flex h-6 items-center gap-2">
                            <TagMark tag={group.connection.tag} size="sm" />
                            <span className="truncate text-[12px]" style={{ color: g.soft }}>
                                {group.connection.name}
                            </span>
                        </div>
                        <div className={`${mono} truncate text-[11.5px]`} style={{ color: g.mute }}>
                            {group.connection.source.file}
                            <span style={{ color: g.faint }}> · </span>
                            {group.connection.source.key}
                        </div>
                    </div>
                    {group.buckets.map((bucket) => (
                        <TreeNode key={bucket.name} api={api} bucket={bucket.name} prefix="" depth={0} open={open} toggle={toggle} />
                    ))}
                </section>
            ))}
        </nav>
    );
}

function TreeNode({ api, bucket, prefix, depth, open, toggle }: { api: BucketApi; bucket: string; prefix: string; depth: number; open: Set<string>; toggle: (id: string) => void }) {
    const id = `${bucket}/${prefix}`;
    const expanded = open.has(id);
    const here = api.place.bucket === bucket && api.place.prefix === prefix;
    const children = expanded ? api.levelOf(bucket, prefix).rows.filter((row) => row.kind === "folder") : [];
    const label = prefix ? folderName(prefix) : bucket;
    return (
        <>
            <div className={`group flex h-7 items-center gap-1 rounded-lg pr-1 transition-colors duration-150 ${here ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`} style={{ paddingLeft: 6 + depth * 14 }}>
                <button type="button" aria-label={expanded ? `Fold ${label}` : `Unfold ${label}`} aria-expanded={expanded} onClick={() => toggle(id)} className="flex size-5 shrink-0 items-center justify-center rounded" style={{ color: g.mute }}>
                    <ChevronRight size={13} strokeWidth={1.8} className={`transition-transform duration-150 ${expanded ? "rotate-90" : ""}`} />
                </button>
                <button
                    type="button"
                    aria-current={here || undefined}
                    onClick={() => {
                        if (prefix) api.openFolder(bucket, prefix);
                        else api.openBucket(bucket);
                        if (!expanded) toggle(id);
                    }}
                    className="flex h-full min-w-0 flex-1 items-center gap-2 text-left text-[13px]"
                    style={{ color: here ? g.text : g.soft, fontWeight: here || !prefix ? 500 : 400 }}
                >
                    {prefix ? <FileGlyph kind="folder" size={14} /> : null}
                    <span className="truncate">{label}</span>
                </button>
                {!prefix ? (
                    <IconButton label={`About ${bucket}`} icon={Info} size={24} className="opacity-0 focus-visible:opacity-100 group-hover:opacity-100" onClick={() => (api.place.bucket === bucket ? api.select({ bucket, kind: "bucket", key: "" }) : api.openBucket(bucket))} />
                ) : null}
            </div>
            {children.map((row) => (
                <TreeNode key={row.key} api={api} bucket={bucket} prefix={row.key} depth={depth + 1} open={open} toggle={toggle} />
            ))}
            {expanded && api.levelOf(bucket, prefix).rows.length === 0 ? (
                <div className="h-7 text-[12px] leading-7" style={{ paddingLeft: 40 + depth * 14, color: g.mute }}>
                    No folders
                </div>
            ) : null}
        </>
    );
}

// The header: the path and the tools ---------------------------------------------------------------------------------------

function Header({ api, narrow, onTree }: { api: BucketApi; narrow: boolean; onTree: () => void }) {
    const levels = ancestors(api.place.prefix);
    return (
        <header className="flex h-[52px] shrink-0 items-center gap-2 pl-3 pr-3" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
            {narrow ? <IconButton label="Show the buckets" icon={PanelLeft} onClick={onTree} /> : null}
            <nav aria-label="Path" className="flex min-w-0 flex-1 items-center gap-0.5 overflow-hidden pl-1 text-[13.5px]">
                {narrow ? (
                    <MenuButton label="Choose a bucket" className="h-7 px-1.5 font-semibold" menu={(close) => <BucketMenuItems api={api} close={close} />} width={260}>
                        {api.bucket.name}
                        <ChevronDown size={13} style={{ color: g.mute }} aria-hidden />
                    </MenuButton>
                ) : (
                    <button type="button" onClick={() => api.openFolder(api.place.bucket, "")} className="shrink-0 rounded-md px-1.5 py-0.5 font-semibold hover:bg-[var(--tint)]" style={{ color: g.text }}>
                        {api.bucket.name}
                    </button>
                )}
                {levels.slice(1).map((prefix, index) => (
                    <Fragment key={prefix}>
                        <span style={{ color: g.faint }}>/</span>
                        <button type="button" onClick={() => api.openFolder(api.place.bucket, prefix)} className="min-w-0 truncate rounded-md px-1.5 py-0.5 hover:bg-[var(--tint)]" style={{ color: index === levels.length - 2 ? g.text : g.soft }}>
                            {folderName(prefix)}
                        </button>
                    </Fragment>
                ))}
            </nav>
            <SearchField api={api} className="w-[200px] @max-[1100px]:w-[150px]" />
            <VersionsSwitch api={api} />
            <UploadButton api={api} compact />
            <NewFolderButton api={api} />
            <EditsButton api={api} compact={narrow} />
        </header>
    );
}

// The grid ------------------------------------------------------------------------------------------------------------------

function KeyGrid({ api }: { api: BucketApi }) {
    const [box, width] = useWidth<HTMLDivElement>();
    const rows = api.rows;
    const current = selectedIndex(api, rows);
    const open = useCallback((row: Row) => (row.kind === "folder" ? api.openFolder(row.bucket, row.key) : api.select(rowSelection(row))), [api]);
    const pick = (row: Row) => api.select(rowSelection(row));
    const compact = width < 720;
    const fixed = compact ? 84 + 126 : 84 + 176 + 122 + 132;
    const columns = useMemo<GridColumn<Row>[]>(() => {
        const list: GridColumn<Row>[] = [
            { key: "name", label: "Name", width: Math.max(240, width - fixed - 4), render: (row) => <NameCell api={api} row={row} /> },
            { key: "size", label: "Size", width: 84, align: "right", render: (row) => <SizeCell api={api} row={row} /> },
        ];
        if (!compact) {
            list.push({ key: "type", label: "Type", width: 176, render: (row) => (row.kind === "folder" || (row.kind === "file" && row.info.deleted) ? null : row.kind === "version" ? <span style={{ color: g.mute }}>{row.version.marker ? "" : row.info.object.type}</span> : <span className={`${mono} text-[12px]`} style={{ color: row.info.wrongType ? g.apricot : g.soft }} title={row.info.wrongType ? `The extension says ${row.info.expectedType}` : undefined}>{row.info.object.type}</span>) });
            list.push({ key: "storage", label: "Storage", width: 122, render: (row) => (row.kind === "file" && !row.info.deleted ? <span style={{ color: row.info.archived ? cold : g.soft }}>{row.info.archived ? (api.restoring.has(row.id) ? "Restoring" : `${storageName[row.info.object.storageClass]}, archived`) : storageName[row.info.object.storageClass]}</span> : null) });
        }
        list.push({ key: "modified", label: "Modified", width: compact ? 126 : 132, render: (row) => (row.kind === "folder" ? null : <span style={{ color: g.soft }}><Time iso={row.kind === "version" ? row.version.modified : row.info.modified} /></span>) });
        return list;
    }, [api, width, compact, fixed]);
    const selectedId = api.selection && api.selection.kind !== "bucket" ? `${api.selection.bucket}/${api.selection.key}` : null;
    // The selected row stays in view: centered when the page opens on it.
    const settled = useRef(false);
    useLayoutEffect(() => {
        const scroller = box.current?.querySelector<HTMLElement>("[role=grid]");
        if (!scroller || current < 0) return;
        const top = 40 + current * 28;
        if (!settled.current) scroller.scrollTop = Math.max(0, top - scroller.clientHeight / 2);
        else if (top - 40 < scroller.scrollTop) scroller.scrollTop = top - 40;
        else if (top + 28 > scroller.scrollTop + scroller.clientHeight) scroller.scrollTop = top + 28 - scroller.clientHeight;
        settled.current = true;
    }, [current, box]);
    useLayoutEffect(() => {
        const scroller = box.current?.querySelector<HTMLElement>("[role=grid]");
        if (scroller && api.initialUi.scrollEnd) scroller.scrollTop = scroller.scrollHeight;
    }, [box, api.initialUi.scrollEnd]);
    useLayoutEffect(() => {
        box.current?.querySelector<HTMLElement>("[role=grid]")?.setAttribute("data-scroller", "");
    }, [box]);
    return (
        <div ref={box} className="flex min-h-0 flex-1 flex-col outline-none" tabIndex={0} aria-label={`Keys of ${api.place.prefix || api.bucket.name}`} onKeyDown={listKeys(api, rows, current, open, pick)}>
            {rows.length || api.namesMode ? (
                <Grid
                    columns={columns}
                    rows={rows}
                    rowKey={(row) => row.id}
                    selected={selectedId}
                    onSelect={(_, row) => (row.kind === "folder" ? api.openFolder(row.bucket, row.key) : api.select(rowSelection(row)))}
                    density="dense"
                    sort={api.sort.by === "name" ? { key: "name", dir: "asc" } : { key: api.sort.by, dir: api.sort.dir }}
                    onSort={(key) => {
                        if (key === "name") api.setSort({ by: "name", dir: "asc" });
                        if (key === "size" || key === "modified") api.setSort({ by: key, dir: api.sort.by === key && api.sort.dir === "desc" ? "asc" : "desc" });
                    }}
                    className="flex-1"
                    footer={<ListFooter api={api} className="px-3" />}
                />
            ) : (
                <div className="flex flex-1 items-center justify-center text-[13px]" style={{ color: g.mute }}>
                    {api.query ? `No key starts with ${api.place.prefix}${api.query}` : "An empty folder. Drop files here to upload them."}
                </div>
            )}
        </div>
    );
}

function NameCell({ api, row }: { api: BucketApi; row: Row }) {
    if (row.kind === "folder")
        return (
            <span className="flex min-w-0 flex-1 items-center gap-2">
                <FileGlyph kind="folder" size={14} />
                <span className="truncate" style={{ color: g.text }}>
                    {row.name.replace(/\/$/, "")}
                </span>
                <span className="ml-auto flex min-w-0 shrink-0 pl-3">
                    <FolderNote api={api} bucket={row.bucket} prefix={row.key} />
                </span>
            </span>
        );
    if (row.kind === "version")
        return (
            <span className="flex min-w-0 items-center gap-2 pl-[22px] text-[12px]" style={{ color: g.mute }}>
                {row.version.marker ? <Badge tone="red">Delete marker</Badge> : <span>Version</span>}
                <span className={`${mono} truncate text-[11.5px]`} style={{ color: g.faint }}>
                    {row.version.id}
                </span>
            </span>
        );
    const { info } = row;
    return (
        <span className="flex min-w-0 items-center gap-2" style={{ opacity: info.archived ? 0.62 : 1 }}>
            <FileGlyph kind={info.kind} size={14} />
            <span className="truncate" style={{ color: info.deleted ? g.mute : g.text, textDecoration: info.deleted ? "line-through" : undefined, textDecorationColor: "rgba(229,133,123,0.6)" }}>
                {row.name}
            </span>
            {info.deleted ? <Badge tone="red">Delete marker</Badge> : null}
            {info.archived ? <Badge tone="blue">Archived</Badge> : null}
        </span>
    );
}

function SizeCell({ api, row }: { api: BucketApi; row: Row }) {
    if (row.kind === "folder")
        return api.folderState(row.bucket, row.key).walk || api.folderState(row.bucket, row.key).move || api.folderState(row.bucket, row.key).del ? null : (
                    <button
                        type="button"
                        onClick={(event) => {
                            event.stopPropagation();
                            api.select({ bucket: row.bucket, kind: "folder", key: row.key });
                            api.getInfo(row.bucket, row.key);
                        }}
                        className="rounded-md px-1.5 text-[12px] opacity-0 transition-opacity duration-150 hover:bg-white/[0.08] focus-visible:opacity-100 group-hover:opacity-100"
                        style={{ color: g.text }}
                    >
                        Get info
                    </button>
        );
    const size = row.kind === "version" ? row.version.size : row.info.deleted ? 0 : row.info.object.size;
    return (
        <span className="tabular-nums" style={{ color: g.soft }}>
            {row.kind === "version" && row.version.marker ? "" : row.kind === "file" && row.info.deleted ? "" : fmt.bytes(size)}
        </span>
    );
}

// The inspector, always open ----------------------------------------------------------------------------------------------

function Inspector({ api, width }: { api: BucketApi; width: number }) {
    const selection = api.selection;
    let body: React.ReactNode;
    if (selection?.kind === "folder") {
        body = (
            <div className="space-y-5">
                <div>
                    <h3 className="text-[14px] font-semibold" style={{ color: g.text }}>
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
    } else if (selection?.kind === "object" && api.selectedInfo) {
        const info = api.selectedInfo;
        body = (
            <div className="space-y-4">
                <FilePreview info={info} height={168} />
                <FileTitle info={info} />
                <FileActions api={api} info={info} />
                <TypeNote api={api} info={info} />
                <ArchivedNote api={api} info={info} />
                <FileFacts info={info} labelWidth={92} />
                <FileVersions api={api} info={info} />
            </div>
        );
    } else {
        const bucket = bucketOf(selection?.bucket ?? api.place.bucket);
        body = (
            <>
                <h3 className="text-[14px] font-semibold" style={{ color: g.text }}>
                    {bucket.name}
                </h3>
                <p className="mb-5 mt-1 text-[12.5px]" style={{ color: g.mute }}>
                    The bucket, read only. Select a file for its headers.
                </p>
                <BucketFacts bucket={bucket} labelWidth={84} />
            </>
        );
    }
    return (
        <aside key={selection ? `${selection.kind}:${selection.bucket}/${selection.key}` : "bucket"} aria-label="Inspector" className="shrink-0 overflow-y-auto px-5 pb-6 pt-5 [scrollbar-width:thin]" style={{ width }}>
            {body}
        </aside>
    );
}

// The transfers, docked under the grid -------------------------------------------------------------------------------------

function TransfersBand({ api }: { api: BucketApi }) {
    const [open, setOpen] = useState(api.initialUi.transfers);
    if (!api.transfers.length) return null;
    const running = runningCount(api.transfers);
    const uploads = api.transfers.filter((transfer) => transfer.kind === "upload" && transfer.state === "running").length;
    const moves = api.transfers.filter((transfer) => transfer.kind === "move" && transfer.state === "running").length;
    const deletes = api.transfers.filter((transfer) => transfer.kind === "delete" && transfer.state === "running").length;
    const words = [uploads ? `uploading ${uploads} ${uploads === 1 ? "file" : "files"}` : "", moves ? `moving ${moves} ${moves === 1 ? "folder" : "folders"}` : "", deletes ? `deleting ${deletes} ${deletes === 1 ? "folder" : "folders"}` : ""].filter(Boolean).join(", ");
    return (
        <section aria-label="Transfers" className="shrink-0" style={{ boxShadow: `inset 0 1px 0 ${g.line}`, background: "rgba(255,255,255,0.015)" }}>
            <button type="button" aria-expanded={open} onClick={() => setOpen(!open)} className="flex h-10 w-full items-center gap-2.5 px-4 text-left text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)]">
                <Ring value={overallProgress(api.transfers)} size={14} />
                <span style={{ color: g.text }}>{running ? words.charAt(0).toUpperCase() + words.slice(1) : "Transfers finished"}</span>
                <ChevronDown size={14} className={`ml-auto transition-transform duration-150 ${open ? "" : "rotate-180"}`} style={{ color: g.mute }} aria-hidden />
            </button>
            {open ? (
                <div className="max-h-[300px] overflow-y-auto px-4 pb-4 pt-1 [scrollbar-width:thin]">
                    <TransferList api={api} />
                </div>
            ) : null}
        </section>
    );
}
