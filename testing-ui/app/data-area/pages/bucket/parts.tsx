"use client";

// The parts the five variants of the bucket page are made of: the glyph of a file, the honest line under a listing,
// the header panel of a file, "Get info" on a folder, the bucket panel, the transfers, the sheets, the drop zone,
// and a list that draws only the rows in view.

import { Archive, ArrowDownToLine, ChevronRight, Clapperboard, Copy, Database, Ellipsis, File, FileImage, FileJson, FileSpreadsheet, FileText, Folder, FolderPlus, Link2, Lock, LockOpen, Upload } from "lucide-react";
import { Fragment, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import {
    Badge,
    Button,
    Field,
    IconButton,
    Menu,
    MenuButton,
    MenuItem,
    MenuLabel,
    Meter,
    Segmented,
    SendToAgent,
    Sheet,
    Switch,
    TagMark,
    Working,
    fmt,
    g,
    hues,
    mono,
    say,
    stroke,
    useCountdown,
    useDataNav,
    useNow,
} from "../../kit";
import { PAGE, bucketGroups, bucketOf, connectionOf, extensionOf, folderName, keysUnder, leaf, previewStateFor, restoreTiers, shortKey, storageName, type FileInfo, type FileKind, type RestoreTier, type Version } from "./logic";
import type { BucketApi, Delete, Move, Row, SortBy, Transfer, Upload as UploadTransfer, Walk } from "./use-bucket";
import { NOW, signedLink, type Bucket } from "../../data";

/** The ice blue of cold storage: "Archived" and "Restoring", nothing else. */
export const cold = hues[0];

// Small things -----------------------------------------------------------------------------------------------------------

const kindIcon: Record<FileKind, typeof File> = { image: FileImage, video: Clapperboard, pdf: FileText, table: FileSpreadsheet, json: FileJson, text: FileText, archive: Archive, backup: Database, other: File };

export function FileGlyph({ kind, size = 15, color = g.mute }: { kind: FileKind | "folder"; size?: number; color?: string }) {
    if (kind === "folder") return <Folder size={size} strokeWidth={stroke} className="shrink-0" style={{ color: g.soft, fill: "rgba(237,236,234,0.07)" }} aria-hidden />;
    const Icon = kindIcon[kind];
    return <Icon size={size} strokeWidth={stroke} className="shrink-0" style={{ color }} aria-hidden />;
}

/** A small picture of a file: the image itself when the bucket holds one we can show, else its glyph on a soft tile. */
export function Thumb({ info, size = 28, radius = 7 }: { info: FileInfo; size?: number; radius?: number }) {
    const src = info.kind === "image" ? info.object.preview : undefined;
    return (
        <span className="relative flex shrink-0 items-center justify-center overflow-hidden" style={{ width: size, height: size, borderRadius: radius, background: "rgba(255,255,255,0.05)", opacity: info.archived ? 0.55 : 1 }}>
            {src ? <img src={src} alt="" width={size} height={size} loading="lazy" decoding="async" className="size-full object-cover" /> : <FileGlyph kind={info.kind} size={Math.round(size * 0.52)} />}
        </span>
    );
}

const thisYear = new Date(NOW).getUTCFullYear();
/** A time in Paris, UTC on hover. A date of another year says its year, so "24 Nov" never reads as next week. */
export function Time({ iso, className = "" }: { iso: string; className?: string }) {
    const old = new Date(iso).getUTCFullYear() !== thisYear;
    return (
        <time dateTime={iso} title={fmt.utc(iso)} className={`tabular-nums ${className}`}>
            {old ? fmt.date(iso) : fmt.local(iso)}
        </time>
    );
}

/** The connection a bucket came from: its tag, its name, and where the engine found it. */
export function ConnectionLine({ bucket, source = true }: { bucket: Bucket; source?: boolean }) {
    const connection = connectionOf(bucket);
    return (
        <span className="flex min-w-0 items-center gap-2.5">
            <TagMark tag={connection.tag} size="sm" />
            <span className="truncate text-[12.5px]" style={{ color: g.soft }}>
                {connection.name}
            </span>
            {source ? (
                <span className={`${mono} hidden truncate text-[12px] @min-[880px]:inline`} style={{ color: g.mute }}>
                    {connection.source.file}
                    <span style={{ color: g.faint }}> · </span>
                    {connection.source.key}
                </span>
            ) : null}
        </span>
    );
}

/** Edits off: a lock and its word. A click asks to turn them on (12.1); on, a click turns them off. */
export function EditsButton({ api, compact = false }: { api: BucketApi; compact?: boolean }) {
    const on = api.edits.has(api.connection.id);
    const Icon = on ? LockOpen : Lock;
    return (
        <button
            type="button"
            aria-pressed={on}
            title={on ? `Edits are on for ${api.connection.name}. Click to turn them off.` : `Edits are off for ${api.connection.name}`}
            onClick={() => (on ? api.setEditsFor(api.connection.id, false) : api.setSheet({ kind: "edits", connection: api.connection.id }))}
            className="inline-flex h-7 shrink-0 items-center gap-1.5 rounded-lg px-2 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)]"
            style={{ color: on ? (api.production ? g.red : g.text) : g.mute }}
        >
            <Icon size={13} strokeWidth={stroke} aria-hidden />
            {compact ? null : on ? "Edits on" : "Edits off"}
        </button>
    );
}

const sortWords: Record<SortBy, string> = { name: "Name", size: "Size", modified: "Last modified" };

export function SortMenu({ api, size = "sm" }: { api: BucketApi; size?: "sm" | "md" }) {
    return (
        <MenuButton
            label={`Sort by ${sortWords[api.sort.by]}`}
            className={`${size === "sm" ? "h-7" : "h-8"} px-2 text-[12.5px]`}
            align="right"
            width={250}
            menu={(close) => (
                <>
                    <MenuLabel>S3 lists keys by name only</MenuLabel>
                    {(["name", "size", "modified"] as SortBy[]).map((by) => (
                        <MenuItem
                            key={by}
                            selected={api.sort.by === by}
                            hint={by === "name" ? "As S3 gives them" : "The pages loaded"}
                            onClick={() => {
                                api.setSort({ by, dir: by === "name" ? "asc" : api.sort.by === by && api.sort.dir === "desc" ? "asc" : "desc" });
                                close();
                            }}
                        >
                            {sortWords[by]}
                        </MenuItem>
                    ))}
                    {api.sort.by !== "name" ? (
                        <MenuItem
                            onClick={() => {
                                api.setSort({ ...api.sort, dir: api.sort.dir === "asc" ? "desc" : "asc" });
                                close();
                            }}
                        >
                            {api.sort.by === "size" ? (api.sort.dir === "desc" ? "Smallest first" : "Biggest first") : api.sort.dir === "desc" ? "Oldest first" : "Newest first"}
                        </MenuItem>
                    ) : null}
                </>
            )}
        >
            <span style={{ color: g.mute }}>Sort</span>
            <span style={{ color: g.text }}>{api.sort.by === "name" ? "Name" : api.sort.by === "size" ? (api.sort.dir === "desc" ? "Biggest" : "Smallest") : api.sort.dir === "desc" ? "Newest" : "Oldest"}</span>
        </MenuButton>
    );
}

/** "Show versions", as in the AWS console. Only for a bucket that keeps them: an extra shows when the store has it. */
export function VersionsSwitch({ api }: { api: BucketApi }) {
    if (!api.bucket.versions) return null;
    return (
        <label className="inline-flex h-7 shrink-0 cursor-default items-center gap-2 rounded-lg px-2 text-[12.5px]" style={{ color: api.showVersions ? g.text : g.soft }}>
            <Switch on={api.showVersions} onChange={api.setShowVersions} label="Show versions" />
            Show versions
        </label>
    );
}

export function SearchField({ api, className = "", placeholder }: { api: BucketApi; className?: string; placeholder?: string }) {
    return (
        <Field
            className={className}
            aria-label="Find keys that start with"
            placeholder={placeholder ?? (api.place.prefix ? `Starts with ${api.place.prefix}…` : "Starts with…")}
            value={api.query}
            onChange={(event) => api.setQuery(event.target.value)}
            onKeyDown={(event) => {
                if (event.key === "Escape" && api.query) {
                    event.stopPropagation();
                    api.setQuery("");
                }
                if (event.key === "Enter" && (event.metaKey || event.altKey)) api.searchNames();
            }}
            spellCheck={false}
            autoComplete="off"
        />
    );
}

/** A whole folder in words: "3 folders", "6 folders and 1 file", "All 2,411 files". */
export function contents(folders: number, files: number): string {
    const f = `${fmt.int(folders)} ${folders === 1 ? "folder" : "folders"}`;
    const o = `${fmt.int(files)} ${files === 1 ? "file" : "files"}`;
    if (!folders && !files) return "Empty folder";
    if (!files) return f;
    if (!folders) return files === 1 ? "1 file" : `All ${o}`;
    return `${f} and ${o}`;
}

// The honest line under a listing (12.5) -----------------------------------------------------------------------------------

/** What is loaded, said plainly: "First 1,000 keys", "Sorted 3,000 of more", "Read 15,089 keys, 11 names contain intro". */
export function ListStatus({ api, className = "" }: { api: BucketApi; className?: string }) {
    const link = "rounded-md px-1.5 py-0.5 -my-0.5 font-medium transition-colors duration-150 hover:bg-[var(--tint)]";
    const walk = api.namesWalk;
    if (api.namesMode && walk) {
        const found = api.rows.filter((row) => row.kind === "file").length;
        return (
            <p className={`flex flex-wrap items-center gap-x-2 gap-y-1 text-[12.5px] ${className}`} style={{ color: g.mute }} role="status">
                {walk.state === "running" ? (
                    <>
                        <Working label="Reading keys" />
                        <span>
                            Read <span className="tabular-nums" style={{ color: g.soft }}>{fmt.int(walk.read)}</span> keys, {fmt.int(found)} {found === 1 ? "name contains" : "names contain"} {walk.needle}
                        </span>
                        <button type="button" className={link} style={{ color: g.text }} onClick={api.stopNames}>
                            Stop
                        </button>
                    </>
                ) : (
                    <span>
                        {walk.state === "stopped" ? "Stopped after " : walk.read >= 100_000 ? "Stopped at the limit of " : "Read all "}
                        <span className="tabular-nums" style={{ color: g.soft }}>
                            {fmt.int(walk.read)}
                        </span>{" "}
                        keys{walk.prefix ? ` under ${walk.prefix}` : ""}: {fmt.int(found)} {found === 1 ? "name contains" : "names contain"} {walk.needle}
                    </span>
                )}
                <button type="button" className={link} style={{ color: g.text }} onClick={api.searchByStart}>
                    Search by start
                </button>
            </p>
        );
    }
    const loaded = api.loaded;
    const more = api.listing.next !== null;
    const sorted = api.sort.by !== "name";
    let text: React.ReactNode;
    if (api.query) text = more ? `First ${fmt.int(loaded)} keys that start with ${api.place.prefix}${api.query}` : loaded === 0 ? `No key starts with ${api.place.prefix}${api.query}` : `${fmt.int(loaded)} ${loaded === 1 ? "key starts" : "keys start"} with ${api.place.prefix}${api.query}, one request`;
    else if (sorted) text = more ? `Sorted ${fmt.int(loaded)} of more` : `Sorted all ${fmt.int(loaded)}`;
    else text = more ? `First ${fmt.int(loaded)} keys` : contents(api.listing.folders.length, api.listing.objects.length);
    return (
        <p className={`flex flex-wrap items-center gap-x-2 gap-y-1 text-[12.5px] ${className}`} style={{ color: g.mute }} role="status">
            <span>{text}</span>
            {api.loadingAll ? (
                <>
                    <Working label="Listing the whole folder" />
                    <span>Listing the whole folder…</span>
                    <button type="button" className={link} style={{ color: g.text }} onClick={api.stopLoadAll}>
                        Stop
                    </button>
                </>
            ) : more && sorted ? (
                <button type="button" className={link} style={{ color: g.text }} onClick={api.loadAll} title="Lists every key of the folder, up to 100,000, then sorts them all">
                    Load all
                </button>
            ) : more ? (
                <button type="button" className={link} style={{ color: g.text }} onClick={api.loadMore} disabled={api.loadingMore}>
                    {api.loadingMore ? "Loading…" : "Load more"}
                </button>
            ) : null}
            {api.query && !api.namesMode ? (
                <button type="button" className={link} style={{ color: g.text }} onClick={api.searchNames} title="S3 finds keys only by their start. This lists the keys and reads every name.">
                    Search inside names
                </button>
            ) : null}
            {api.hiddenDeleted ? (
                <button type="button" className={link} style={{ color: g.soft }} onClick={() => api.setShowVersions(true)}>
                    {api.hiddenDeleted} deleted {api.hiddenDeleted === 1 ? "file keeps its" : "files keep their"} old versions
                </button>
            ) : null}
        </p>
    );
}

/**
 * The end of a listing: "Load more", and the next page by itself when the owner scrolls to it (12.5). A sort by size or
 * date never loads by itself, because the rows would jump under the eye: it says so and offers "Load all".
 */
export function ListFooter({ api, className = "" }: { api: BucketApi; className?: string }) {
    const ref = useRef<HTMLDivElement>(null);
    const more = api.listing.next !== null && !api.namesMode;
    const auto = more && api.sort.by === "name" && !api.loadingMore;
    const { loadMore } = api;
    useEffect(() => {
        const element = ref.current;
        const scroller = element?.closest("[data-scroller]");
        if (!element || !scroller || !auto) return;
        let scrolled = false;
        const mark = () => (scrolled = true);
        scroller.addEventListener("wheel", mark, { passive: true });
        scroller.addEventListener("keydown", mark);
        scroller.addEventListener("touchmove", mark, { passive: true });
        const observer = new IntersectionObserver((entries) => {
            if (scrolled && entries.some((entry) => entry.isIntersecting)) loadMore();
        });
        observer.observe(element);
        return () => {
            observer.disconnect();
            scroller.removeEventListener("wheel", mark);
            scroller.removeEventListener("keydown", mark);
            scroller.removeEventListener("touchmove", mark);
        };
    }, [auto, loadMore]);
    if (!more && !api.loadingAll) return null;
    return (
        <div ref={ref} className={`flex items-center gap-3 py-4 text-[12.5px] ${className}`} style={{ color: g.mute }}>
            {api.loadingMore ? (
                <>
                    <Working label="Loading the next page" />
                    <span>Loading the next {fmt.int(PAGE)} keys…</span>
                </>
            ) : api.sort.by !== "name" ? (
                <>
                    <span>Sorted {fmt.int(api.loaded)} of more. The rest of the folder is not loaded yet.</span>
                    <Button size="sm" onClick={api.loadAll} disabled={api.loadingAll}>
                        {api.loadingAll ? "Listing…" : "Load all"}
                    </Button>
                </>
            ) : (
                <>
                    <span>{fmt.int(api.loaded)} keys loaded, more in the bucket</span>
                    <Button size="sm" onClick={loadMore}>
                        Load more
                    </Button>
                </>
            )}
        </div>
    );
}

// Folders: their state in a row, and "Get info" -------------------------------------------------------------------------

/** What a folder is doing, in a few words for its row: a count running, a move, a delete. Null when nothing. */
export function FolderNote({ api, bucket, prefix, idle }: { api: BucketApi; bucket: string; prefix: string; idle?: React.ReactNode }) {
    const state = api.folderState(bucket, prefix);
    if (state.del) return <ProgressNote value={state.del.done / state.del.total} text={`Deleting ${fmt.int(state.del.done)} of ${fmt.int(state.del.total)}`} color={g.red} />;
    if (state.move) return <ProgressNote value={state.move.transfer.done / state.move.transfer.total} text={state.move.role === "from" ? `Moving ${fmt.percent(state.move.transfer.done / state.move.transfer.total)}` : `Receiving ${fmt.int(state.move.transfer.done)} files`} />;
    if (state.walk) return <WalkNote walk={state.walk} api={api} />;
    return <>{idle ?? null}</>;
}

function ProgressNote({ value, text, color = g.soft }: { value: number; text: string; color?: string }) {
    return (
        <span className="flex min-w-0 items-center gap-2 text-[12px] tabular-nums" style={{ color: g.soft }}>
            <Meter value={value} color={color} className="h-1 w-12 shrink-0" />
            <span className="truncate">{text}</span>
        </span>
    );
}

function WalkNote({ walk, api }: { walk: Walk; api: BucketApi }) {
    const bytes = useWalkBytes(api, walk);
    return (
        <span className="flex min-w-0 items-center gap-1.5 truncate text-[12px] tabular-nums" style={{ color: walk.state === "running" ? g.soft : g.mute }}>
            {walk.state === "running" ? <Working label="Counting" /> : null}
            {walk.state === "done" ? `${fmt.int(walk.total)} files, ${fmt.bytes(bytes)}` : `${fmt.int(walk.read)} files so far`}
        </span>
    );
}

function useWalkBytes(api: BucketApi, walk: Walk): number {
    const keys = api.keysOf(walk.bucket);
    return useMemo(() => keysUnder(keys, walk.prefix).slice(0, walk.read).reduce((sum, object) => sum + object.size, 0), [keys, walk.prefix, walk.read]);
}

/** "Get info" on a folder (12.5): S3 does not know a folder's size, so the browser lists everything under it, counting. */
export function FolderInfo({ api, bucket, prefix, dense = false }: { api: BucketApi; bucket: string; prefix: string; dense?: boolean }) {
    const walk = api.walkOf(bucket, prefix);
    const keys = api.keysOf(bucket);
    const read = useMemo(() => (walk ? keysUnder(keys, prefix).slice(0, walk.read) : []), [keys, prefix, walk]);
    const summary = useMemo(() => {
        const byType = new Map<string, { count: number; bytes: number }>();
        let bytes = 0;
        let biggest = read[0];
        let newest = read[0];
        for (const object of read) {
            bytes += object.size;
            const ext = extensionOf(object.key) || "other";
            const entry = byType.get(ext) ?? { count: 0, bytes: 0 };
            entry.count++;
            entry.bytes += object.size;
            byType.set(ext, entry);
            if (!biggest || object.size > biggest.size) biggest = object;
            if (!newest || object.modified > newest.modified) newest = object;
        }
        const types = [...byType].sort((a, b) => b[1].bytes - a[1].bytes);
        const levels = new Set(read.map((object) => object.key.slice(prefix.length).split("/").length - 1)).size;
        return { bytes, types, biggest, levels };
    }, [read, prefix]);
    if (!walk)
        return (
            <div className="rounded-[10px] px-3.5 py-3" style={{ background: "rgba(255,255,255,0.035)" }}>
                <p className="text-[13px] leading-[1.55]" style={{ color: g.soft }}>
                    S3 does not know the size of a folder. Get info lists every key under {prefix} and adds them up.
                </p>
                <Button size="sm" className="mt-3" onClick={() => api.getInfo(bucket, prefix)}>
                    Get info
                </Button>
            </div>
        );
    const running = walk.state === "running";
    return (
        <div className={dense ? "" : "space-y-4"}>
            <div className="flex items-end gap-4">
                <div className="min-w-0">
                    <div className="text-[24px] font-semibold leading-none tracking-[-0.02em] tabular-nums" style={{ color: g.text }}>
                        {fmt.int(walk.read)}
                    </div>
                    <div className="mt-1.5 text-[12.5px]" style={{ color: g.mute }}>
                        {running ? "files so far" : walk.state === "stopped" ? "files when stopped, there are more" : `files at ${summary.levels} ${summary.levels === 1 ? "level" : "levels"}`}
                    </div>
                </div>
                <div className="min-w-0">
                    <div className="text-[24px] font-semibold leading-none tracking-[-0.02em] tabular-nums" style={{ color: g.text }}>
                        {fmt.bytes(summary.bytes)}
                    </div>
                    <div className="mt-1.5 text-[12.5px]" style={{ color: g.mute }}>
                        {running ? "so far" : "in all"}
                    </div>
                </div>
                <div className="ml-auto flex items-center gap-2 pb-0.5">
                    {running ? (
                        <>
                            <Working label="Counting" />
                            <Button size="sm" onClick={() => api.stopWalk(walk.id)}>
                                Stop
                            </Button>
                        </>
                    ) : (
                        <Button size="sm" tone="ghost" onClick={() => api.getInfo(bucket, prefix)}>
                            Count again
                        </Button>
                    )}
                </div>
            </div>
            <p className={`${dense ? "mt-2" : ""} text-[12.5px] tabular-nums`} style={{ color: g.mute }}>
                {fmt.int(Math.ceil(Math.max(1, walk.read) / PAGE))} {Math.ceil(Math.max(1, walk.read) / PAGE) === 1 ? "request" : "requests"} of 1,000 keys{running ? ", one after the other" : ""}.
            </p>
            {summary.types.length && !dense ? (
                <div>
                    <div className="mb-2 flex h-2 w-full gap-[2px] overflow-hidden rounded-full" role="img" aria-label="Size by kind of file">
                        {summary.types.slice(0, 5).map(([ext, entry], index) => (
                            <span key={ext} className="h-full" style={{ width: `${(entry.bytes / Math.max(1, summary.bytes)) * 100}%`, minWidth: 3, background: hues[index] }} />
                        ))}
                    </div>
                    <ul className="space-y-1">
                        {summary.types.slice(0, 5).map(([ext, entry], index) => (
                            <li key={ext} className="flex items-center gap-2 text-[12.5px]">
                                <span aria-hidden className="size-[7px] shrink-0 rounded-full" style={{ background: hues[index] }} />
                                <span style={{ color: g.text }}>{ext === "other" ? "No extension" : `.${ext}`}</span>
                                <span className="ml-auto tabular-nums" style={{ color: g.mute }}>
                                    {fmt.int(entry.count)} {entry.count === 1 ? "file" : "files"}, {fmt.bytes(entry.bytes)}
                                </span>
                            </li>
                        ))}
                    </ul>
                </div>
            ) : null}
            {summary.biggest && !running && !dense ? (
                <p className="text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                    The biggest is <span className={`${mono} text-[12px]`} style={{ color: g.soft }}>{summary.biggest.key.slice(prefix.length)}</span>, {fmt.bytes(summary.biggest.size)}.
                </p>
            ) : null}
        </div>
    );
}

/** A folder's actions: move and delete when edits are on, the prefix to copy, the agent. */
export function FolderActions({ api, bucket, prefix }: { api: BucketApi; bucket: string; prefix: string }) {
    const production = connectionOf(bucketOf(bucket)).tag === "production";
    return (
        <div className="flex flex-wrap items-center gap-1.5">
            <Button size="sm" tone="primary" onClick={() => api.openFolder(bucket, prefix)}>
                Open
            </Button>
            <Button size="sm" onClick={() => api.withEdits(bucket, () => api.setSheet({ kind: "move", bucket, key: prefix, folder: true }), "to move")}>
                Move
            </Button>
            <Button size="sm" tone="ghost" onClick={() => api.withEdits(bucket, () => api.setSheet({ kind: "delete", bucket, key: prefix, folder: true }), "to delete")} className="text-[#F1A79F]">
                Delete
            </Button>
            <IconButton label="Copy the prefix" icon={Copy} onClick={() => copy(prefix, "Copied the prefix")} />
            <SendToAgent production={production} size="sm" tone="ghost" tag={{ kind: "object", label: shortKey(prefix), detail: `A folder of ${bucket}: the prefix, and the first 1,000 keys under it` }} />
        </div>
    );
}

function copy(text: string, message: string) {
    navigator.clipboard?.writeText(text).catch(() => undefined);
    say(message);
}

// A file's header panel (12.5) ------------------------------------------------------------------------------------------

/** The picture of a file, or what stands for it: an archived file says it must be restored first. */
export function FilePreview({ info, height = 200, className = "" }: { info: FileInfo; height?: number; className?: string }) {
    const nav = useDataNav();
    const src = info.object.preview;
    const base = `relative flex w-full items-center justify-center overflow-hidden rounded-[12px] ${className}`;
    if (info.archived)
        return (
            <div className={base} style={{ height: Math.min(height, 128), background: "rgba(143,184,232,0.06)" }}>
                <div className="flex flex-col items-center gap-2 px-6 text-center">
                    <Archive size={22} strokeWidth={stroke} style={{ color: cold }} aria-hidden />
                    <span className="text-[12.5px]" style={{ color: g.soft }}>
                        {storageName[info.object.storageClass]}: no preview until it is restored
                    </span>
                </div>
            </div>
        );
    if (info.kind === "image" && src)
        return (
            <button type="button" onClick={() => nav.open("file-preview", previewStateFor(info))} className={`${base} group`} style={{ height, background: "#121211" }} aria-label={`Open ${info.name}`}>
                <img src={src} alt="" width={640} height={640} decoding="async" className="size-full object-cover transition-transform duration-200 group-hover:scale-[1.02] motion-reduce:transition-none" />
            </button>
        );
    if (info.kind === "video" && src)
        return (
            <button type="button" onClick={() => nav.open("file-preview", previewStateFor(info))} className={base} style={{ height, background: "#121211" }} aria-label={`Open ${info.name}`}>
                <video src={`${src}#t=0.5`} muted playsInline preload="auto" className="size-full object-cover" />
            </button>
        );
    return (
        <button type="button" onClick={() => nav.open("file-preview", previewStateFor(info))} className={`${base} group flex-col gap-2`} style={{ height: Math.min(height, 128), background: "rgba(255,255,255,0.035)" }} aria-label={`Open ${info.name}`}>
            <FileGlyph kind={info.kind} size={26} color={g.soft} />
            <span className="text-[12.5px] transition-colors duration-150 group-hover:text-[var(--text)]" style={{ color: g.mute }}>
                {info.object.size > 4 * 1024 * 1024 ? "Open, the first 4 MB" : "Open"}
            </span>
        </button>
    );
}

export function FileTitle({ info, size = "md" }: { info: FileInfo; size?: "md" | "lg" }) {
    return (
        <div className="min-w-0">
            <h3 className={`font-semibold leading-[1.3] tracking-[-0.01em] [overflow-wrap:anywhere] ${size === "lg" ? "text-[15px]" : "text-[14px]"}`} style={{ color: info.archived || info.deleted ? g.soft : g.text }}>
                {info.name}
            </h3>
            <p className={`${mono} mt-1 text-[12px] leading-[1.45] [overflow-wrap:anywhere]`} style={{ color: g.mute }}>
                {info.object.key}
            </p>
        </div>
    );
}

/** Open, Copy link, Send to agent, and the rest in a menu. */
export function FileActions({ api, info, wrap = true }: { api: BucketApi; info: FileInfo; wrap?: boolean }) {
    const nav = useDataNav();
    const bucket = bucketOf(info.bucket);
    const production = connectionOf(bucket).tag === "production";
    const blocked = info.archived && !api.restoring.has(`${info.bucket}/${info.object.key}`);
    return (
        <div className={`flex items-center gap-1.5 ${wrap ? "flex-wrap" : ""}`}>
            <Button size="sm" tone="primary" disabled={blocked || info.deleted} title={blocked ? "Archived: restore it first" : undefined} onClick={() => nav.open("file-preview", previewStateFor(info))}>
                Open
            </Button>
            <Button size="sm" icon={Link2} disabled={blocked || info.deleted} onClick={() => api.setSheet({ kind: "link", bucket: info.bucket, key: info.object.key })}>
                Copy link
            </Button>
            <SendToAgent production={production} size="sm" tone="ghost" tag={{ kind: "object", label: shortKey(info.object.key), detail: `${info.object.type}, ${fmt.bytes(info.object.size)}, a link signed for 1 hour` }} />
            <FileMenu api={api} info={info} />
        </div>
    );
}

export function FileMenu({ api, info, label = "More actions" }: { api: BucketApi; info: FileInfo; label?: string }) {
    const bucket = bucketOf(info.bucket);
    const editsOn = api.editsOn(info.bucket);
    return (
        <MenuButton
            label={label}
            className="size-7 justify-center text-[var(--mute)] hover:text-[var(--text)]"
            align="right"
            width={240}
            menu={(close) => (
                <>
                    <MenuItem
                        onClick={() => {
                            say(`Downloading ${info.name} to Downloads, through the engine`);
                            close();
                        }}
                    >
                        Download
                    </MenuItem>
                    <MenuItem
                        onClick={() => {
                            copy(info.object.key, "Copied the key");
                            close();
                        }}
                    >
                        Copy key
                    </MenuItem>
                    {bucket.publicUrl ? (
                        <MenuItem
                            onClick={() => {
                                copy(`${bucket.publicUrl}/${info.object.key}`, "Copied the public link");
                                close();
                            }}
                        >
                            Copy public link
                        </MenuItem>
                    ) : null}
                    <div className="my-1 h-px" style={{ background: g.line }} />
                    <MenuItem
                        hint={editsOn ? undefined : "Edits off"}
                        onClick={() => {
                            close();
                            api.withEdits(info.bucket, () => api.setSheet({ kind: "move", bucket: info.bucket, key: info.object.key, folder: false }), "to rename");
                        }}
                    >
                        Rename or move
                    </MenuItem>
                    <MenuItem
                        danger
                        hint={editsOn ? undefined : "Edits off"}
                        onClick={() => {
                            close();
                            api.withEdits(info.bucket, () => api.setSheet({ kind: "delete", bucket: info.bucket, key: info.object.key, folder: false }), "to delete");
                        }}
                    >
                        Delete
                    </MenuItem>
                </>
            )}
        >
            <Ellipsis size={15} strokeWidth={stroke} aria-hidden />
        </MenuButton>
    );
}

/** The type, in orange when it does not match the extension (12.5), with what that does and the fix. */
export function TypeNote({ api, info }: { api: BucketApi; info: FileInfo }) {
    if (!info.wrongType || !info.expectedType) return null;
    return (
        <div className="rounded-[10px] px-3.5 py-3 text-[12.5px] leading-[1.55]" style={{ background: "rgba(242,166,90,0.08)", color: g.soft }}>
            <p>
                The name ends in .{extensionOf(info.object.key)}, so its type should be <span style={{ color: g.text }}>{info.expectedType}</span>. A browser downloads this file instead of showing it.
            </p>
            <Button size="sm" className="mt-2.5" onClick={() => api.setTypeFromExtension(info.bucket, info.object.key)}>
                Set the type to {info.expectedType}
            </Button>
        </div>
    );
}

/** An archived file (Glacier, Deep Archive): greyed, "Archived", and what a restore takes (12.5). */
export function ArchivedNote({ api, info }: { api: BucketApi; info: FileInfo }) {
    if (!info.archived) return null;
    const restoring = api.restoring.get(`${info.bucket}/${info.object.key}`);
    const tiers = restoreTiers[info.object.storageClass as "GLACIER" | "DEEP_ARCHIVE"];
    const standard = tiers.find((tier) => tier.id === "Standard") ?? tiers[0];
    return (
        <div className="rounded-[10px] px-3.5 py-3 text-[12.5px] leading-[1.55]" style={{ background: "rgba(143,184,232,0.07)", color: g.soft }}>
            {restoring ? (
                <p>
                    <span style={{ color: cold }}>Restoring</span> with the {restoring.tier.id.toLowerCase()} speed: ready around{" "}
                    <span style={{ color: g.text }}>{new Date(restoring.at + restoring.tier.hours * 3_600_000).toLocaleTimeString("en-GB", { timeZone: "Europe/Paris", hour: "2-digit", minute: "2-digit" })}</span>, then readable for 7 days.
                </p>
            ) : (
                <>
                    <p>
                        <span style={{ color: cold }}>Archived</span> in {storageName[info.object.storageClass]}. It cannot be read until it is restored, which takes {standard.time}.
                    </p>
                    <Button size="sm" className="mt-2.5" onClick={() => api.withEdits(info.bucket, () => api.setSheet({ kind: "restore", bucket: info.bucket, key: info.object.key }), "to restore")}>
                        Restore
                    </Button>
                </>
            )}
        </div>
    );
}

/** The headers of a file, read only (12.5): type, size, date, storage, cache rule, the owner's own fields, tags. */
export function FileFacts({ info, labelWidth = 104 }: { info: FileInfo; labelWidth?: number }) {
    const object = info.object;
    const rows: [string, React.ReactNode][] = [
        [
            "Type",
            <span key="type" className={`${mono} text-[12.5px]`} style={{ color: info.wrongType ? g.apricot : g.text }}>
                {object.type}
            </span>,
        ],
        [
            "Size",
            <span key="size" className="tabular-nums" title={`${fmt.int(object.size)} bytes`}>
                {fmt.bytes(object.size)}
            </span>,
        ],
        ["Modified", <Time key="time" iso={info.modified} />],
        ["Storage", <span key="storage" style={{ color: info.archived ? cold : g.text }}>{storageName[object.storageClass]}</span>],
    ];
    if (object.cacheControl) rows.push(["Cache", <span key="cache" className={`${mono} text-[12px]`} style={{ color: g.soft }}>{object.cacheControl}</span>]);
    for (const [key, value] of Object.entries(object.meta ?? {}))
        rows.push([
            key,
            <span key={key} className={`${mono} text-[12px]`} style={{ color: g.soft }}>
                {value}
            </span>,
        ]);
    for (const [key, value] of Object.entries(object.tags ?? {})) rows.push([`Tag ${key}`, value]);
    rows.push([
        "ETag",
        <span key="etag" className={`${mono} block truncate text-[12px]`} style={{ color: g.mute }} title={object.etag}>
            {object.etag}
        </span>,
    ]);
    return (
        <dl className="grid gap-x-4 gap-y-2 text-[13px]" style={{ gridTemplateColumns: `${labelWidth}px minmax(0,1fr)` }}>
            {rows.map(([label, value]) => (
                <Fragment key={label}>
                    <dt className="truncate" style={{ color: g.mute }} title={label.includes("-") ? `x-amz-meta-${label}` : undefined}>
                        {label}
                    </dt>
                    <dd className="min-w-0 break-words" style={{ color: g.text }}>
                        {value}
                    </dd>
                </Fragment>
            ))}
        </dl>
    );
}

/** The versions of a file, newest first, with the delete marker; "Restore this version" when edits are on (12.5). */
export function FileVersions({ api, info }: { api: BucketApi; info: FileInfo }) {
    if (!info.versions) return null;
    return (
        <div>
            <h4 className="mb-1.5 text-[12.5px] font-medium" style={{ color: g.soft }}>
                {info.versions.length} {info.versions.length === 1 ? "version" : "versions"}
            </h4>
            <ul>
                {info.versions.map((version) => (
                    <VersionLine key={version.id} api={api} info={info} version={version} />
                ))}
            </ul>
        </div>
    );
}

function VersionLine({ api, info, version }: { api: BucketApi; info: FileInfo; version: Version }) {
    return (
        <li className="group -mx-2 flex h-8 items-center gap-2.5 rounded-lg px-2 text-[12.5px] hover:bg-[var(--tint)]">
            <Time iso={version.modified} className="w-[92px] shrink-0" />
            <span className={`${mono} min-w-0 flex-1 truncate text-[11.5px]`} style={{ color: g.mute }} title={`Version ${version.id}`}>
                {version.id}
            </span>
            {version.marker ? <Badge tone="red">Delete marker</Badge> : <span className="shrink-0 tabular-nums" style={{ color: g.soft }}>{fmt.bytes(version.size)}</span>}
            {version.latest ? (
                <Badge>Latest</Badge>
            ) : version.marker ? null : (
                <button type="button" className="shrink-0 rounded-md px-1.5 py-0.5 text-[12px] opacity-0 transition-opacity duration-150 hover:bg-white/[0.08] focus-visible:opacity-100 group-hover:opacity-100" style={{ color: g.text }} onClick={() => api.restoreVersion(info.bucket, info.object.key, version)}>
                    Restore this version
                </button>
            )}
        </li>
    );
}

// The bucket panel (12.5) -------------------------------------------------------------------------------------------------

/** Region, versions, public or not, CORS, read only. Only what the store answers. */
export function BucketFacts({ bucket, labelWidth = 112 }: { bucket: Bucket; labelWidth?: number }) {
    const connection = connectionOf(bucket);
    const host = connection.product === "Cloudflare R2" ? `${connection.address.split(",")[0]}/${bucket.name}` : `https://${bucket.name}.s3.${bucket.region.split(" ")[0]}.amazonaws.com`;
    const rows: [string, React.ReactNode][] = [
        ["Store", connection.product],
        ["Region", bucket.region],
        [
            "Versions",
            bucket.versions ? (
                <span key="v">
                    On<span style={{ color: g.mute }}>: a delete adds a marker, every old copy stays</span>
                </span>
            ) : (
                <span key="v">
                    Off<span style={{ color: g.mute }}>: a delete is for good</span>
                </span>
            ),
        ],
        [
            "Public",
            bucket.public && bucket.publicUrl ? (
                <span key="p">
                    Yes, at <span className={`${mono} text-[12.5px]`}>{bucket.publicUrl}</span>
                </span>
            ) : (
                <span key="p">
                    No<span style={{ color: g.mute }}>: a file opens only with a signed link</span>
                </span>
            ),
        ],
        ["Address", <span key="a" className={`${mono} text-[12px] [overflow-wrap:anywhere]`} style={{ color: g.soft }}>{host}</span>],
    ];
    if (bucket.lifecycle) rows.push(["Lifecycle", bucket.lifecycle]);
    rows.push(["Created", <Time key="c" iso={bucket.created} />]);
    rows.push(["Holds", <span key="h">about {fmt.int(bucket.approxObjects)} files, {fmt.bytes(bucket.approxBytes)}<span style={{ color: g.mute }}>, from the store&apos;s daily count</span></span>]);
    return (
        <div className="space-y-5">
            <dl className="grid gap-x-4 gap-y-2.5 text-[13px]" style={{ gridTemplateColumns: `${labelWidth}px minmax(0,1fr)` }}>
                {rows.map(([label, value]) => (
                    <Fragment key={label}>
                        <dt style={{ color: g.mute }}>{label}</dt>
                        <dd className="min-w-0" style={{ color: g.text }}>
                            {value}
                        </dd>
                    </Fragment>
                ))}
            </dl>
            <div>
                <h4 className="mb-2 text-[13px] font-medium" style={{ color: g.text }}>
                    CORS
                </h4>
                {bucket.cors.length ? (
                    bucket.cors.map((rule, index) => (
                        <div key={index} className="space-y-1.5 rounded-[10px] px-3.5 py-3 text-[12.5px]" style={{ background: "rgba(255,255,255,0.035)" }}>
                            <CorsLine label="Origins" values={rule.origins} />
                            <CorsLine label="Methods" values={rule.methods} />
                            <CorsLine label="Headers" values={rule.headers} />
                            <div className="flex gap-3">
                                <span className="w-[64px] shrink-0" style={{ color: g.mute }}>
                                    Cached
                                </span>
                                <span style={{ color: g.soft }}>{fmt.lifetime(rule.maxAge)} by the browser</span>
                            </div>
                        </div>
                    ))
                ) : (
                    <p className="rounded-[10px] px-3.5 py-3 text-[12.5px] leading-[1.55]" style={{ background: "rgba(255,255,255,0.035)", color: g.soft }}>
                        No rules. A web page cannot upload here: the browser refuses the request before it leaves.
                    </p>
                )}
            </div>
        </div>
    );
}

function CorsLine({ label, values }: { label: string; values: string[] }) {
    return (
        <div className="flex gap-3">
            <span className="w-[64px] shrink-0" style={{ color: g.mute }}>
                {label}
            </span>
            <span className={`${mono} flex min-w-0 flex-wrap gap-x-3 gap-y-0.5 text-[12px]`} style={{ color: g.text }}>
                {values.map((value) => (
                    <span key={value}>{value}</span>
                ))}
            </span>
        </div>
    );
}

/** The buckets of the project, under their connection, for a menu. */
export function BucketMenuItems({ api, close }: { api: BucketApi; close: () => void }) {
    return (
        <>
            {bucketGroups.map((group) => (
                <Fragment key={group.connection.id}>
                    <div className="flex items-center gap-2 px-2.5 pb-1 pt-2">
                        <TagMark tag={group.connection.tag} size="sm" />
                        <span className="text-[12px]" style={{ color: g.mute }}>
                            {group.connection.name}
                        </span>
                    </div>
                    {group.buckets.map((bucket) => (
                        <MenuItem
                            key={bucket.name}
                            selected={bucket.name === api.place.bucket}
                            hint={bucket.versions ? "Versions" : bucket.public ? "Public" : undefined}
                            onClick={() => {
                                api.openBucket(bucket.name);
                                close();
                            }}
                        >
                            {bucket.name}
                        </MenuItem>
                    ))}
                </Fragment>
            ))}
        </>
    );
}

// Transfers ------------------------------------------------------------------------------------------------------------------

export function runningCount(transfers: Transfer[]): number {
    return transfers.filter((transfer) => transfer.state === "running").length;
}

/** All running work as one share, for a small ring or bar. */
export function overallProgress(transfers: Transfer[]): number {
    const running = transfers.filter((transfer) => transfer.state === "running");
    if (!running.length) return 1;
    return running.reduce((sum, transfer) => sum + transferShare(transfer), 0) / running.length;
}

function transferShare(transfer: Transfer): number {
    if (transfer.kind === "upload") return transfer.progress / transfer.parts;
    return transfer.done / Math.max(1, transfer.total);
}

/** A ring of progress, for a button that opens the transfers. */
export function Ring({ value, size = 16 }: { value: number; size?: number }) {
    const r = size / 2 - 1.5;
    const length = 2 * Math.PI * r;
    return (
        <svg width={size} height={size} viewBox={`0 0 ${size} ${size}`} aria-hidden className="shrink-0 -rotate-90">
            <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke="rgba(255,255,255,0.12)" strokeWidth={2} />
            <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke={g.text} strokeWidth={2} strokeDasharray={length} strokeDashoffset={length * (1 - value)} strokeLinecap="round" className="transition-[stroke-dashoffset] duration-300" />
        </svg>
    );
}

/** The parts of a multipart upload: sent, in flight, the failed one sent again alone, waiting (12.5). */
export function PartsStrip({ upload }: { upload: UploadTransfer }) {
    const floor = Math.floor(upload.progress);
    return (
        <div className="flex h-[10px] w-full gap-[2px]" role="img" aria-label={`${partsSent(upload)} of ${upload.parts} parts sent`}>
            {Array.from({ length: upload.parts }, (_, index) => {
                const failed = upload.failedPart !== null && index === upload.failedPart - 1;
                const fill = failed ? upload.resend : index < floor ? 1 : Math.max(0, Math.min(1, (upload.progress + 2 - index) / 3));
                return (
                    <span key={index} title={failed ? `Part ${index + 1} failed, sent again` : `Part ${index + 1}`} className="relative min-w-0 flex-1 overflow-hidden rounded-[2px]" style={{ background: failed ? "rgba(242,166,90,0.22)" : "rgba(255,255,255,0.07)" }}>
                        <span className={`absolute inset-y-0 left-0 ${failed ? "ide-pulse" : ""}`} style={{ width: `${fill * 100}%`, background: failed ? g.apricot : index < floor ? "rgba(237,236,234,0.72)" : "rgba(237,236,234,0.45)" }} />
                    </span>
                );
            })}
        </div>
    );
}

function partsSent(upload: UploadTransfer): number {
    const floor = Math.floor(upload.progress);
    return floor - (upload.failedPart !== null && upload.failedPart - 1 < floor ? 1 : 0);
}

function uploadLine(upload: UploadTransfer): string {
    if (upload.state === "done") return upload.parts > 1 ? `Uploaded, ${fmt.bytes(upload.size)} in ${upload.parts} parts, as ${upload.type}` : `Uploaded, ${fmt.bytes(upload.size)}, as ${upload.type}`;
    const sentBytes = Math.min(upload.size, (upload.progress / upload.parts) * upload.size);
    const left = Math.max(1, (upload.size - sentBytes) / upload.speed) * 1000;
    const speed = `${(upload.speed / 1_000_000).toFixed(1)} MB/s`;
    if (upload.parts > 1) return `${partsSent(upload)} of ${upload.parts} parts, ${fmt.bytes(sentBytes)} of ${fmt.bytes(upload.size)}, ${speed}, about ${fmt.ms(left)} left`;
    return `${fmt.bytes(sentBytes)} of ${fmt.bytes(upload.size)}, ${speed}, as ${upload.type}`;
}

export function TransferRow({ api, transfer, compact = false }: { api: BucketApi; transfer: Transfer; compact?: boolean }) {
    const done = transfer.state === "done";
    if (transfer.kind === "upload") {
        return (
            <li className="space-y-2">
                <div className="flex items-baseline gap-2">
                    <Upload size={13} strokeWidth={stroke} className="shrink-0 translate-y-[2px]" style={{ color: done ? g.green : g.mute }} aria-hidden />
                    <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: g.text }}>
                        {transfer.name}
                    </span>
                    <span className="shrink-0 text-[12px] tabular-nums" style={{ color: done ? g.green : g.soft }}>
                        {done ? "Done" : fmt.percent(transfer.progress / transfer.parts)}
                    </span>
                </div>
                {done ? null : transfer.parts > 1 ? <PartsStrip upload={transfer} /> : <Meter value={transfer.progress} color="rgba(237,236,234,0.72)" className="h-[5px]" />}
                <p className="text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                    {compact ? null : (
                        <>
                            To <span className={`${mono} text-[11.5px]`}>{transfer.bucket}/{transfer.prefix}</span>.{" "}
                        </>
                    )}
                    {uploadLine(transfer)}
                </p>
                {transfer.failedPart !== null && !done ? (
                    <p className="text-[12px] leading-[1.5]" style={{ color: g.apricot }}>
                        Part {transfer.failedPart} failed at 90 percent and is being sent again alone. The other parts stay.
                    </p>
                ) : null}
            </li>
        );
    }
    if (transfer.kind === "move") return <MoveRow api={api} move={transfer} compact={compact} />;
    return <DeleteRow del={transfer} />;
}

function MoveRow({ api, move, compact }: { api: BucketApi; move: Move; compact: boolean }) {
    const text = move.state === "done" ? `Moved ${fmt.int(move.total)} files` : move.state === "stopped" ? `Stopped: ${fmt.int(move.done)} moved, ${fmt.int(move.total - move.done)} still in ${move.from}` : `${fmt.int(move.done)} of ${fmt.int(move.total)} files, each copied then deleted`;
    return (
        <li className="space-y-2">
            <div className="flex items-baseline gap-2">
                <ChevronRight size={13} strokeWidth={stroke} className="shrink-0 translate-y-[2px]" style={{ color: move.state === "done" ? g.green : g.mute }} aria-hidden />
                <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: g.text }}>
                    Move {folderName(move.from)}
                </span>
                {move.state === "running" ? (
                    <button type="button" onClick={() => api.stopMove(move.id)} className="shrink-0 rounded-md px-1.5 text-[12px] hover:bg-white/[0.08]" style={{ color: g.text }}>
                        Stop
                    </button>
                ) : (
                    <span className="shrink-0 text-[12px]" style={{ color: move.state === "done" ? g.green : g.apricot }}>
                        {move.state === "done" ? "Done" : "Stopped"}
                    </span>
                )}
            </div>
            {move.state === "running" ? <Meter value={move.done / move.total} color="rgba(237,236,234,0.72)" className="h-[5px]" /> : null}
            <p className="text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                {compact ? null : (
                    <>
                        <span className={`${mono} text-[11.5px]`}>{move.from}</span> to <span className={`${mono} text-[11.5px]`}>{move.to}</span>.{" "}
                    </>
                )}
                {text}
            </p>
        </li>
    );
}

function DeleteRow({ del }: { del: Delete }) {
    return (
        <li className="space-y-2">
            <div className="flex items-baseline gap-2">
                <span aria-hidden className="size-[7px] shrink-0 translate-y-[-1px] rounded-full" style={{ background: del.state === "done" ? g.green : g.red }} />
                <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: g.text }}>
                    Delete <span className={`${mono} text-[12.5px]`}>{del.prefix}</span>
                </span>
                <span className="shrink-0 text-[12px] tabular-nums" style={{ color: del.state === "done" ? g.green : g.soft }}>
                    {del.state === "done" ? "Done" : fmt.percent(del.done / del.total)}
                </span>
            </div>
            {del.state === "running" ? <Meter value={del.done / del.total} color={g.red} className="h-[5px]" /> : null}
            <p className="text-[12px]" style={{ color: g.mute }}>
                {del.state === "done" ? `Deleted ${fmt.int(del.total)} files` : `${fmt.int(del.done)} of ${fmt.int(del.total)} files, 1,000 a request`}
            </p>
        </li>
    );
}

export function TransferList({ api, compact = false, className = "" }: { api: BucketApi; compact?: boolean; className?: string }) {
    if (!api.transfers.length)
        return (
            <p className={`text-[12.5px] leading-[1.55] ${className}`} style={{ color: g.mute }}>
                Nothing is moving. Drop files on a folder to upload them.
            </p>
        );
    return (
        <ul className={`space-y-4 ${className}`}>
            {api.transfers.map((transfer) => (
                <TransferRow key={transfer.id} api={api} transfer={transfer} compact={compact} />
            ))}
        </ul>
    );
}

// Drag to upload (12.5) ------------------------------------------------------------------------------------------------------

/** The area a person drops files on. It shows where they go, and that big files go in parts. */
export function DropZone({ api, bucket, prefix, children, className = "", shown = false }: { api: BucketApi; bucket: string; prefix: string; children: React.ReactNode; className?: string; shown?: boolean }) {
    const [over, setOver] = useState(shown);
    const depth = useRef(0);
    const hasFiles = (event: React.DragEvent) => [...event.dataTransfer.types].includes("Files");
    const editsOn = api.editsOn(bucket);
    const connection = connectionOf(bucketOf(bucket));
    return (
        <div
            className={`relative ${className}`}
            data-drop={`${bucket}/${prefix}`}
            onDragEnter={(event) => {
                if (!hasFiles(event)) return;
                depth.current++;
                setOver(true);
            }}
            onDragOver={(event) => {
                if (!hasFiles(event)) return;
                event.preventDefault();
                event.dataTransfer.dropEffect = "copy";
            }}
            onDragLeave={() => {
                depth.current = Math.max(0, depth.current - 1);
                if (!depth.current) setOver(false);
            }}
            onDrop={(event) => {
                if (!hasFiles(event)) return;
                event.preventDefault();
                depth.current = 0;
                setOver(false);
                const files = [...event.dataTransfer.files].map((file) => ({ name: file.name, size: file.size }));
                if (files.length) api.upload(files, bucket, prefix);
            }}
        >
            {children}
            {over ? (
                <div className="pointer-events-none absolute inset-2 z-30 flex items-center justify-center rounded-[12px]" style={{ background: "rgba(30,30,29,0.88)", boxShadow: "inset 0 0 0 1.5px rgba(237,236,234,0.34)" }}>
                    <div className="flex max-w-[380px] flex-col items-center px-6 text-center">
                        <span className="flex size-10 items-center justify-center rounded-full" style={{ background: "rgba(255,255,255,0.07)" }}>
                            <ArrowDownToLine size={18} strokeWidth={stroke} style={{ color: g.text }} aria-hidden />
                        </span>
                        {editsOn ? (
                            <>
                                <p className="mt-3 text-[14px] font-medium" style={{ color: g.text }}>
                                    Drop to upload to <span className={mono}>{bucket}/{prefix}</span>
                                </p>
                                <p className="mt-1.5 text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                                    Each file gets the type of its extension. Files above 64 MB go in parts, so a part that fails is sent again alone.
                                </p>
                            </>
                        ) : (
                            <>
                                <p className="mt-3 text-[14px] font-medium" style={{ color: g.text }}>
                                    Edits are off for {connection.name}
                                </p>
                                <p className="mt-1.5 text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                                    Drop, and the browser asks to turn them on before it uploads.
                                </p>
                            </>
                        )}
                    </div>
                </div>
            ) : null}
        </div>
    );
}

/** "Upload" with the file picker, for the keyboard and for those who do not drag. */
export function UploadButton({ api, tone = "quiet", compact = false }: { api: BucketApi; tone?: "quiet" | "ghost"; compact?: boolean }) {
    const input = useRef<HTMLInputElement>(null);
    return (
        <>
            {compact ? (
                <IconButton label="Upload" icon={Upload} onClick={() => api.withEdits(api.place.bucket, () => input.current?.click(), "to upload")} />
            ) : (
                <Button size="sm" tone={tone} icon={Upload} onClick={() => api.withEdits(api.place.bucket, () => input.current?.click(), "to upload")}>
                    Upload
                </Button>
            )}
            <input
                ref={input}
                type="file"
                multiple
                className="hidden"
                aria-hidden
                tabIndex={-1}
                onChange={(event) => {
                    const files = [...(event.target.files ?? [])].map((file) => ({ name: file.name, size: file.size }));
                    if (files.length) api.upload(files);
                    event.target.value = "";
                }}
            />
        </>
    );
}

export function NewFolderButton({ api }: { api: BucketApi }) {
    return <IconButton label="New folder" icon={FolderPlus} onClick={() => api.withEdits(api.place.bucket, () => api.setSheet({ kind: "new-folder", bucket: api.place.bucket, prefix: api.place.prefix }), "to make a folder")} />;
}

// The sheets: link, delete, move, edits, new folder, restore ------------------------------------------------------------------

export function Sheets({ api }: { api: BucketApi }) {
    const sheet = api.sheet;
    const close = useCallback(() => api.setSheet(null), [api]);
    if (!sheet) return null;
    if (sheet.kind === "link") return <LinkSheet api={api} bucket={sheet.bucket} objectKey={sheet.key} onClose={close} />;
    if (sheet.kind === "delete") return <DeleteSheet api={api} bucket={sheet.bucket} objectKey={sheet.key} folder={sheet.folder} onClose={close} />;
    if (sheet.kind === "move") return <MoveSheet api={api} bucket={sheet.bucket} objectKey={sheet.key} folder={sheet.folder} to={sheet.to} onClose={close} />;
    if (sheet.kind === "edits") return <EditsSheet api={api} connectionId={sheet.connection} then={sheet.then} reason={sheet.reason} onClose={close} />;
    if (sheet.kind === "new-folder") return <NewFolderSheet api={api} bucket={sheet.bucket} prefix={sheet.prefix} onClose={close} />;
    return <RestoreSheet api={api} bucket={sheet.bucket} objectKey={sheet.key} onClose={close} />;
}

const lifetimes = [
    { id: "900", label: "15 min" },
    { id: "3600", label: "1 hour" },
    { id: "86400", label: "1 day" },
    { id: "604800", label: "7 days" },
];

/** "Copy link": signed, 1 hour by default, at most 7 days; and the public link when the bucket has an address (12.5). */
function LinkSheet({ api, bucket: bucketName, objectKey, onClose }: { api: BucketApi; bucket: string; objectKey: string; onClose: () => void }) {
    const bucket = bucketOf(bucketName);
    const [seconds, setSeconds] = useState("3600");
    const [made, setMade] = useState(() => Date.now());
    const now = useNow(1000);
    const left = Math.max(0, Number(seconds) - (now - made) / 1000);
    const link = signedLink(bucketName, objectKey, Number(seconds));
    const until = new Date(made + Number(seconds) * 1000);
    const untilText = until.toLocaleString("en-GB", Number(seconds) > 86_399 ? { timeZone: "Europe/Paris", weekday: "long", day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" } : { timeZone: "Europe/Paris", hour: "2-digit", minute: "2-digit" });
    return (
        <Sheet
            title={`A link to ${leaf(objectKey)}`}
            detail={bucket.public ? "Anyone with the signed link can download the file until it stops working. The public link works for anyone, always." : "The bucket is private. Anyone with this link can download the file until it stops working."}
            onClose={onClose}
            width={600}
            actions={
                <>
                    <Button tone="ghost" onClick={onClose}>
                        Close
                    </Button>
                    <Button
                        tone="primary"
                        icon={Link2}
                        onClick={() => {
                            api.makeLink(bucketName, objectKey, Number(seconds));
                            copy(link, `Link copied, it works for ${lifetimes.find((item) => item.id === seconds)?.label}`);
                            onClose();
                        }}
                    >
                        Copy link
                    </Button>
                </>
            }
        >
            <div className="space-y-5 pb-2">
                <div className="flex flex-wrap items-center gap-3">
                    <span className="text-[13px]" style={{ color: g.soft }}>
                        Works for
                    </span>
                    <Segmented
                        label="How long the link works"
                        options={lifetimes}
                        value={seconds}
                        onChange={(id) => {
                            setSeconds(id);
                            setMade(Date.now());
                        }}
                    />
                    <span className="text-[12.5px]" style={{ color: g.mute }}>
                        7 days at most
                    </span>
                </div>
                <div>
                    <p className={`${mono} max-h-[84px] overflow-hidden break-all rounded-[10px] px-3.5 py-3 text-[12px] leading-[19px]`} style={{ background: "rgba(255,255,255,0.035)", color: g.soft, maskImage: "linear-gradient(to bottom, #000 60%, transparent)" }}>
                        {link}
                    </p>
                    <p className="mt-2 text-[12.5px] tabular-nums" style={{ color: g.mute }} role="timer">
                        Signed now. It stops working at <span style={{ color: g.text }}>{untilText}</span>, in {left > 3600 * 2 ? fmt.lifetime(left) : `${Math.floor(left / 60)} min ${String(Math.floor(left % 60)).padStart(2, "0")} s`}.
                    </p>
                </div>
                {bucket.publicUrl ? (
                    <div className="flex items-center gap-3 rounded-[10px] px-3.5 py-2.5" style={{ background: "rgba(255,255,255,0.035)" }}>
                        <span className={`${mono} min-w-0 flex-1 truncate text-[12px]`} style={{ color: g.text }}>
                            {bucket.publicUrl}/{objectKey}
                        </span>
                        <Button size="sm" onClick={() => copy(`${bucket.publicUrl}/${objectKey}`, "Copied the public link")}>
                            Copy public link
                        </Button>
                    </div>
                ) : null}
            </div>
        </Sheet>
    );
}

/** Delete: the count first, then a progress bar; on Production, the owner types the name (12.5). */
function DeleteSheet({ api, bucket: bucketName, objectKey, folder, onClose }: { api: BucketApi; bucket: string; objectKey: string; folder: boolean; onClose: () => void }) {
    const bucket = bucketOf(bucketName);
    const production = connectionOf(bucket).tag === "production";
    const walk = api.walkOf(bucketName, objectKey);
    const { getInfo } = api;
    useEffect(() => {
        if (folder && (!walk || walk.state === "stopped")) getInfo(bucketName, objectKey);
        // Counting starts once, when the sheet opens.
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, []);
    const [typed, setTyped] = useState("");
    const counted = !folder || walk?.state === "done";
    const total = walk?.total ?? 1;
    const bytes = useMemo(() => (folder && walk?.state === "done" ? keysUnder(api.keysOf(bucketName), objectKey).reduce((sum, object) => sum + object.size, 0) : 0), [api, bucketName, objectKey, folder, walk?.state]);
    const name = folder ? objectKey : leaf(objectKey);
    const ready = counted && (!production || typed === name);
    const title = folder ? (counted ? `Delete ${fmt.int(total)} files under ${objectKey}?` : `Delete everything under ${objectKey}?`) : `Delete ${leaf(objectKey)}?`;
    const after = bucket.versions ? "Versions are on: each file gets a delete marker and keeps its old copies." : "Versions are off: it cannot be undone.";
    return (
        <Sheet
            title={title}
            danger
            width={500}
            onClose={onClose}
            detail={
                folder ? (
                    counted ? (
                        <>
                            {fmt.bytes(bytes)} in {bucket.name}. S3 deletes 1,000 keys a request, so this takes {fmt.int(Math.ceil(total / PAGE))} {Math.ceil(total / PAGE) === 1 ? "request" : "requests"}. {after}
                        </>
                    ) : (
                        <span className="inline-flex items-center gap-2">
                            <Working label="Counting" /> Counting the files first: <span className="tabular-nums">{fmt.int(walk?.read ?? 0)}</span> so far.
                        </span>
                    )
                ) : (
                    <>
                        {after}
                    </>
                )
            }
            actions={
                <>
                    <Button tone="ghost" onClick={onClose}>
                        Cancel
                    </Button>
                    <Button
                        tone="danger"
                        disabled={!ready}
                        onClick={() => {
                            api.startDelete(bucketName, objectKey);
                            onClose();
                        }}
                    >
                        {folder ? (counted ? `Delete ${fmt.int(total)} files` : "Delete") : "Delete"}
                    </Button>
                </>
            }
        >
            {production ? (
                <div className="pb-2">
                    <p className="mb-2 text-[13px]" style={{ color: g.soft }}>
                        This is Production. Type <span className={`${mono} text-[12.5px]`} style={{ color: g.text }}>{name}</span> to delete.
                    </p>
                    <Field icon={null} aria-label={`Type ${name} to confirm`} value={typed} onChange={(event) => setTyped(event.target.value)} inputClassName={mono} autoFocus spellCheck={false} autoComplete="off" />
                </div>
            ) : null}
        </Sheet>
    );
}

/** Rename and move: S3 has neither, so a copy then a delete; a folder goes key by key with a progress bar (12.5). */
function MoveSheet({ api, bucket: bucketName, objectKey, folder, to, onClose }: { api: BucketApi; bucket: string; objectKey: string; folder: boolean; to?: string; onClose: () => void }) {
    const walk = api.walkOf(bucketName, objectKey);
    const { getInfo } = api;
    useEffect(() => {
        if (folder && (!walk || walk.state === "stopped")) getInfo(bucketName, objectKey);
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, []);
    const suggested = to ?? (folder ? (objectKey === "tmp/resize-cache/" ? "archive/resize-cache-2026-11/" : `archive/${objectKey}`) : objectKey);
    const [target, setTarget] = useState(suggested);
    const clean = folder ? `${target.replace(/\/+$/, "")}/` : target;
    const counted = !folder || walk?.state === "done";
    const total = walk?.total ?? 1;
    const valid = clean.length > 1 && clean !== objectKey && !clean.startsWith(objectKey);
    return (
        <Sheet
            title={folder ? `Move ${objectKey}` : `Rename or move ${leaf(objectKey)}`}
            width={520}
            onClose={onClose}
            detail={folder ? (counted ? `S3 has no rename and no move. Each of the ${fmt.int(total)} files is copied to the new place, then deleted here, with a progress bar.` : `S3 has no rename and no move. Counting the files first: ${fmt.int(walk?.read ?? 0)} so far.`) : "S3 has no rename: the file is copied to the new key, then deleted here."}
            actions={
                <>
                    <Button tone="ghost" onClick={onClose}>
                        Cancel
                    </Button>
                    <Button
                        tone="primary"
                        disabled={!counted || !valid}
                        onClick={() => {
                            api.startMove(bucketName, objectKey, clean);
                            onClose();
                        }}
                    >
                        {folder ? (counted ? `Move ${fmt.int(total)} files` : "Move") : "Move"}
                    </Button>
                </>
            }
        >
            <div className="pb-2">
                <label className="mb-2 block text-[13px]" style={{ color: g.soft }} htmlFor="bucket-move-target">
                    New {folder ? "prefix" : "key"} in {bucketName}
                </label>
                <Field id="bucket-move-target" icon={null} value={target} onChange={(event) => setTarget(event.target.value)} inputClassName={`${mono} text-[12.5px]`} spellCheck={false} autoFocus />
            </div>
        </Sheet>
    );
}

/** Turn on edits: Remote once for the project, Production again each time the screen opens (12.1). */
function EditsSheet({ api, connectionId, then, reason, onClose }: { api: BucketApi; connectionId: string; then?: () => void; reason?: string; onClose: () => void }) {
    const connection = bucketGroups.find((group) => group.connection.id === connectionId)?.connection ?? api.connection;
    const production = connection.tag === "production";
    return (
        <Sheet
            title={production ? `Turn on edits for ${connection.name}, Production?` : `Turn on edits for ${connection.name}?`}
            danger={production}
            width={500}
            onClose={onClose}
            detail={
                <>
                    {reason ? `Edits are off ${reason === "to upload" ? "here" : "for this connection"}. ` : null}
                    {production
                        ? "These are the files the live app reads. Uploads, moves and deletes go straight to them. Edits stay on only while this screen is open, and are asked again next time."
                        : "This connection is Remote. Uploads, new folders, moves and deletes go straight to the store. Edits stay on for this connection in this project."}
                </>
            }
            actions={
                <>
                    <Button tone="ghost" onClick={onClose}>
                        Keep them off
                    </Button>
                    <Button
                        tone={production ? "danger" : "primary"}
                        onClick={() => {
                            api.setEditsFor(connection.id, true);
                            onClose();
                            then?.();
                        }}
                    >
                        Turn on edits
                    </Button>
                </>
            }
        />
    );
}

function NewFolderSheet({ api, bucket, prefix, onClose }: { api: BucketApi; bucket: string; prefix: string; onClose: () => void }) {
    const [name, setName] = useState("");
    const clean = name.trim().replace(/^\/+|\/+$/g, "");
    return (
        <Sheet
            title="New folder"
            width={460}
            onClose={onClose}
            detail="S3 has no folders. This makes an empty object whose key ends in /, as the AWS console does."
            actions={
                <>
                    <Button tone="ghost" onClick={onClose}>
                        Cancel
                    </Button>
                    <Button
                        tone="primary"
                        disabled={!clean}
                        onClick={() => {
                            api.newFolder(bucket, prefix, clean);
                            onClose();
                        }}
                    >
                        Make {clean ? `${prefix}${clean}/` : "folder"}
                    </Button>
                </>
            }
        >
            <div className="pb-2">
                <Field icon={null} aria-label="Folder name" placeholder="exports-2027…" value={name} onChange={(event) => setName(event.target.value)} autoFocus spellCheck={false} />
            </div>
        </Sheet>
    );
}

function RestoreSheet({ api, bucket, objectKey, onClose }: { api: BucketApi; bucket: string; objectKey: string; onClose: () => void }) {
    const object = api.keysOf(bucket).find((item) => item.key === objectKey);
    const storage = object?.storageClass === "DEEP_ARCHIVE" ? "DEEP_ARCHIVE" : "GLACIER";
    const tiers = restoreTiers[storage];
    const [tier, setTier] = useState<RestoreTier["id"]>("Standard");
    const chosen = tiers.find((item) => item.id === tier) ?? tiers[0];
    return (
        <Sheet
            title={`Restore ${leaf(objectKey)}`}
            width={520}
            onClose={onClose}
            detail={`Archived in ${storageName[storage]}. A restore makes a copy that can be read for 7 days, then it goes back to the archive.`}
            actions={
                <>
                    <Button tone="ghost" onClick={onClose}>
                        Cancel
                    </Button>
                    <Button
                        tone="primary"
                        onClick={() => {
                            api.restore(bucket, objectKey, chosen);
                            onClose();
                        }}
                    >
                        Restore, {chosen.time}
                    </Button>
                </>
            }
        >
            <div className="flex flex-wrap items-center gap-3 pb-2">
                <Segmented label="How fast" options={tiers.map((item) => ({ id: item.id, label: item.id }))} value={tier} onChange={setTier} />
                <span className="text-[12.5px]" style={{ color: g.mute }}>
                    {chosen.time}
                    {chosen.id === "Expedited" ? ", for files under 250 MB" : ""}
                </span>
            </div>
        </Sheet>
    );
}

// Lists ------------------------------------------------------------------------------------------------------------------------

/** A list of rows of known heights that draws only what is in view, so 12,408 keys scroll. */
export function VirtualRows<R>({
    rows,
    heightOf,
    render,
    footer,
    header,
    focusIndex,
    className = "",
    label,
    onKeyDown,
    scrollEnd = false,
}: {
    rows: R[];
    heightOf: (row: R, index: number) => number;
    render: (row: R, index: number) => React.ReactNode;
    footer?: React.ReactNode;
    header?: React.ReactNode;
    /** A row to keep in view: the selected one. */
    focusIndex?: number;
    className?: string;
    label: string;
    onKeyDown?: (event: React.KeyboardEvent<HTMLDivElement>) => void;
    scrollEnd?: boolean;
}) {
    const scroller = useRef<HTMLDivElement>(null);
    const headerRef = useRef<HTMLDivElement>(null);
    const [view, setView] = useState({ top: 0, height: 900 });
    const offsets = useMemo(() => {
        const list = new Array<number>(rows.length + 1);
        list[0] = 0;
        for (let index = 0; index < rows.length; index++) list[index + 1] = list[index] + heightOf(rows[index], index);
        return list;
    }, [rows, heightOf]);
    useLayoutEffect(() => {
        const element = scroller.current;
        if (!element) return;
        const update = () => setView({ top: element.scrollTop, height: element.clientHeight });
        update();
        element.addEventListener("scroll", update, { passive: true });
        const observer = new ResizeObserver(update);
        observer.observe(element);
        return () => {
            element.removeEventListener("scroll", update);
            observer.disconnect();
        };
    }, []);
    // The selected row stays in view: centered when it is far, nudged when it is near.
    const settled = useRef(false);
    useLayoutEffect(() => {
        const element = scroller.current;
        if (!element || focusIndex === undefined || focusIndex < 0 || focusIndex >= rows.length) return;
        const head = headerRef.current?.offsetHeight ?? 0;
        const top = offsets[focusIndex] + head;
        const bottom = offsets[focusIndex + 1] + head;
        if (!settled.current) element.scrollTop = Math.max(0, top - element.clientHeight / 2 + (bottom - top) / 2);
        else if (top < element.scrollTop + head) element.scrollTop = top - head;
        else if (bottom > element.scrollTop + element.clientHeight) element.scrollTop = bottom - element.clientHeight;
        settled.current = true;
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [focusIndex]);
    useLayoutEffect(() => {
        if (scrollEnd && scroller.current) scroller.current.scrollTop = scroller.current.scrollHeight;
    }, [scrollEnd]);
    const head = headerRef.current?.offsetHeight ?? 0;
    const top = view.top - head;
    let first = 0;
    let low = 0;
    let high = rows.length;
    while (low < high) {
        const mid = (low + high) >> 1;
        if (offsets[mid + 1] < top) low = mid + 1;
        else high = mid;
    }
    first = Math.max(0, low - 8);
    let last = first;
    while (last < rows.length && offsets[last] < top + view.height + 400) last++;
    return (
        <div ref={scroller} data-scroller tabIndex={onKeyDown ? 0 : undefined} onKeyDown={onKeyDown} aria-label={label} role="region" className={`relative min-h-0 overflow-y-auto overscroll-contain outline-none [scrollbar-width:thin] focus-visible:shadow-[inset_0_0_0_1px_rgba(237,236,234,0.25)] ${className}`}>
            {header ? (
                <div ref={headerRef} className="sticky top-0 z-10">
                    {header}
                </div>
            ) : null}
            <div style={{ height: offsets[rows.length], position: "relative" }}>
                {rows.slice(first, last).map((row, offset) => {
                    const index = first + offset;
                    return (
                        <div key={index} style={{ position: "absolute", top: offsets[index], left: 0, right: 0, height: offsets[index + 1] - offsets[index] }}>
                            {render(row, index)}
                        </div>
                    );
                })}
            </div>
            {footer}
        </div>
    );
}

/** The keys of a list: up and down move, Return and right open, left and Backspace go up a level. */
export function listKeys(api: BucketApi, rows: Row[], current: number, open: (row: Row) => void, pick: (row: Row) => void) {
    return (event: React.KeyboardEvent) => {
        if (event.target instanceof HTMLInputElement) return;
        if (event.key === "ArrowDown" || event.key === "ArrowUp") {
            event.preventDefault();
            if (!rows.length) return;
            const next = current < 0 ? 0 : Math.max(0, Math.min(rows.length - 1, current + (event.key === "ArrowDown" ? 1 : -1)));
            pick(rows[next]);
        } else if ((event.key === "Enter" || event.key === "ArrowRight") && current >= 0) {
            event.preventDefault();
            open(rows[current]);
        } else if (event.key === "ArrowLeft" || event.key === "Backspace") {
            event.preventDefault();
            api.up();
        }
    };
}

/** The row a selection points at, in a list of rows. */
export function selectedIndex(api: BucketApi, rows: Row[]): number {
    const selection = api.selection;
    if (!selection || selection.kind === "bucket") return -1;
    return rows.findIndex((row) => row.kind !== "version" && row.bucket === selection.bucket && row.key === selection.key);
}

/** Selects a row: a file shows its headers, a folder opens one level down (the owner's picture of S3, 12.5). */
export function rowSelection(row: Row) {
    return { bucket: row.bucket, kind: row.kind === "folder" ? ("folder" as const) : ("object" as const), key: row.key };
}

