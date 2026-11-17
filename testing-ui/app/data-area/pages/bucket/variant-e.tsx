"use client";

// E, Address: the key is the address. One field holds the bucket and the path; typing in it lists by prefix, the way
// S3 itself searches, and Tab completes a folder. Keys read as keys, in the code font, the part already typed quiet.
// A row opens in place to show its headers. Every long job (uploads, moves, deletes, counts, links) runs in a column
// of its own, so nothing that takes time hides behind a menu.

import { ChevronDown, Info, Link2, PanelRight, X } from "lucide-react";
import { useLayoutEffect, useRef, useState } from "react";
import { Badge, Button, IconButton, MenuButton, ProductionFrame, Working, fmt, g, mono, say } from "../../kit";
import { signedLink } from "../../data";
import { connectionOf, leaf, shortKey } from "./logic";
import {
    ArchivedNote,
    BucketFacts,
    BucketMenuItems,
    DropZone,
    EditsButton,
    FileActions,
    FileFacts,
    FilePreview,
    FileTitle,
    FileVersions,
    FolderActions,
    FolderInfo,
    FolderNote,
    ListFooter,
    ListStatus,
    NewFolderButton,
    Sheets,
    SortMenu,
    Time,
    TransferRow,
    TypeNote,
    UploadButton,
    VersionsSwitch,
    VirtualRows,
    cold,
    listKeys,
    rowSelection,
    runningCount,
    selectedIndex,
} from "./parts";
import type { BucketApi, LinkMade, Row, Walk } from "./use-bucket";

const rowHeight = 34;
const folderOpen = 236;
/** The height of a file opened in place: its facts, and its versions when the bucket keeps them. */
const fileOpen = (row: Row) => (row.kind === "file" ? 268 + (row.info.versions ? 40 + row.info.versions.length * 32 : 0) + Object.keys(row.info.object.meta ?? {}).length * 22 + (row.info.wrongType || row.info.archived ? 24 : 0) : 0);

export function VariantE({ api, state }: { api: BucketApi; state: string | null }) {
    const root = useRef<HTMLDivElement>(null);
    const [wide, setWide] = useState(true);
    const [activityOpen, setActivityOpen] = useState(false);
    const [about, setAbout] = useState(state === "bucket");
    useLayoutEffect(() => {
        const element = root.current;
        if (!element) return;
        const observer = new ResizeObserver(() => setWide(element.clientWidth >= 1080));
        observer.observe(element);
        setWide(element.clientWidth >= 1080);
        return () => observer.disconnect();
    }, []);
    const rows = api.rows;
    const current = selectedIndex(api, rows);
    const expanded = api.selection && api.selection.kind !== "bucket" ? `${api.selection.bucket}/${api.selection.key}` : null;
    const open = (row: Row) => {
        if (row.kind === "folder") api.openFolder(row.bucket, row.key);
        else api.select(expanded === row.id ? null : rowSelection(row));
    };
    const showActivity = wide || activityOpen;
    return (
        <ProductionFrame on={api.production}>
            <div ref={root} className="@container relative flex h-full">
                <main className="flex min-w-0 flex-1 flex-col">
                    <header className="shrink-0 px-5 pb-2 pt-4">
                        <div className="flex items-center gap-2">
                            <Address api={api} />
                            <IconButton label={`About ${api.bucket.name}`} icon={Info} active={about} onClick={() => setAbout(!about)} />
                            <UploadButton api={api} compact />
                            <NewFolderButton api={api} />
                            <EditsButton api={api} compact={!wide} />
                            {wide ? null : <IconButton label="Activity" icon={PanelRight} active={activityOpen} onClick={() => setActivityOpen(!activityOpen)} />}
                        </div>
                        <div className="mt-2.5 flex min-h-7 items-center gap-3 pl-1">
                            <ListStatus api={api} className="min-w-0 flex-1" />
                            <VersionsSwitch api={api} />
                            <SortMenu api={api} />
                        </div>
                    </header>
                    {about ? (
                        <div className="mx-5 mb-2 shrink-0 rounded-[12px] px-5 py-4" style={{ background: "rgba(255,255,255,0.03)" }}>
                            <div className="mb-3 flex items-center">
                                <h3 className="text-[13.5px] font-semibold" style={{ color: g.text }}>
                                    {api.bucket.name}
                                </h3>
                                <span className="ml-2 text-[12.5px]" style={{ color: g.mute }}>
                                    read only
                                </span>
                                <IconButton label="Close" icon={X} className="ml-auto" onClick={() => setAbout(false)} />
                            </div>
                            <div className="max-h-[300px] overflow-y-auto [scrollbar-width:thin]">
                                <BucketFacts bucket={api.bucket} />
                            </div>
                        </div>
                    ) : null}
                    <DropZone api={api} bucket={api.place.bucket} prefix={api.place.prefix} shown={api.initialUi.drop} className="min-h-0 flex-1">
                        <VirtualRows
                            label={`Keys under ${api.bucket.name}/${api.place.prefix}`}
                            rows={rows}
                            heightOf={(row) => (expanded === row.id && row.kind === "file" ? rowHeight + Math.min(470, fileOpen(row)) : expanded === row.id && row.kind === "folder" ? rowHeight + folderOpen : row.kind === "version" ? 28 : rowHeight)}
                            focusIndex={current}
                            scrollEnd={api.initialUi.scrollEnd}
                            onKeyDown={listKeys(api, rows, current, open, (row) => api.select(rowSelection(row)))}
                            className="h-full px-3"
                            header={<ColumnHeads />}
                            render={(row) => <KeyRow api={api} row={row} open={expanded === row.id} onOpen={() => open(row)} />}
                            footer={<ListFooter api={api} className="px-3" />}
                        />
                    </DropZone>
                </main>
                {showActivity ? <Activity api={api} overlay={!wide} onClose={() => setActivityOpen(false)} /> : null}
            </div>
            <Sheets api={api} />
        </ProductionFrame>
    );
}

// The address: bucket and path in one field ---------------------------------------------------------------------------------

function Address({ api }: { api: BucketApi }) {
    const input = useRef<HTMLInputElement>(null);
    const connection = connectionOf(api.bucket);
    const value = api.place.prefix + api.query;
    const change = (text: string) => {
        const slash = text.lastIndexOf("/");
        const prefix = text.slice(0, slash + 1);
        const rest = text.slice(slash + 1);
        if (prefix !== api.place.prefix) api.openFolder(api.place.bucket, prefix);
        api.setQuery(rest);
    };
    return (
        <div className="flex h-11 min-w-0 flex-1 items-center gap-1 rounded-[12px] pl-1.5 pr-3 shadow-[0_0_0_1px_rgba(255,255,255,0)] transition-shadow duration-150 focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.18)]" style={{ background: "rgba(255,255,255,0.05)" }}>
            <MenuButton label="Choose a bucket" className="h-8 shrink-0 px-2 text-[13px] font-medium" width={268} menu={(close) => <BucketMenuItems api={api} close={close} />}>
                <span aria-hidden className="size-[7px] rounded-full" style={{ background: connection.tag === "production" ? g.red : connection.tag === "remote" ? g.apricot : g.green }} />
                <span className={mono} style={{ color: g.text }}>
                    {api.bucket.name}
                </span>
                <ChevronDown size={13} style={{ color: g.mute }} aria-hidden />
            </MenuButton>
            <span className={`${mono} text-[14px]`} style={{ color: g.faint }} aria-hidden>
                /
            </span>
            <input
                ref={input}
                aria-label={`Path in ${api.bucket.name}: lists the keys that start with it`}
                value={value}
                onChange={(event) => change(event.target.value)}
                onKeyDown={(event) => {
                    if (event.key === "Tab" && !event.shiftKey) {
                        const first = api.rows.find((row) => row.kind === "folder");
                        if (api.query && first) {
                            event.preventDefault();
                            api.openFolder(first.bucket, first.key);
                        }
                    } else if (event.key === "Escape" && api.query) api.setQuery("");
                    else if (event.key === "Enter" && api.rows[0]) {
                        event.preventDefault();
                        const first = api.rows[0];
                        if (first.kind === "folder" && api.query) api.openFolder(first.bucket, first.key);
                        else if (first.kind === "file") api.select(rowSelection(first));
                    } else if (event.key === "Enter" && (event.metaKey || event.altKey)) api.searchNames();
                }}
                spellCheck={false}
                autoComplete="off"
                placeholder="a path, like avatars/…"
                className={`${mono} min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[var(--faint)]`}
                style={{ color: g.text }}
            />
            {api.query && !api.namesMode ? (
                <span className="hidden shrink-0 items-center gap-1.5 text-[12px] @min-[900px]:flex" style={{ color: g.mute }}>
                    <kbd className="inline-flex h-[19px] items-center rounded-[5px] bg-white/[0.07] px-1.5 font-system text-[11px] text-[var(--soft)]">Tab</kbd>
                    completes a folder
                </span>
            ) : null}
        </div>
    );
}

function ColumnHeads() {
    return (
        <div className="flex h-8 items-center gap-4 px-3 text-[12px]" style={{ background: g.sheet, color: g.mute, boxShadow: `inset 0 -1px 0 ${g.line}` }}>
            <span className="flex-1">Key</span>
            <span className="w-[76px] text-right">Size</span>
            <span className="hidden w-[118px] text-right @min-[760px]:block">Modified</span>
        </div>
    );
}

// A key, and its headers opened in place -------------------------------------------------------------------------------------

function KeyRow({ api, row, open, onOpen }: { api: BucketApi; row: Row; open: boolean; onOpen: () => void }) {
    const base = `group flex h-[34px] w-full items-center gap-4 rounded-lg px-3 text-left transition-colors duration-150 ${open ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`;
    const prefix = api.namesMode ? api.place.prefix : row.key.slice(0, row.key.length - row.name.length);
    if (row.kind === "version")
        return (
            <div className={`${mono} flex h-full items-center gap-3 pl-9 pr-3 text-[12px]`} style={{ color: g.mute }}>
                {row.version.marker ? <Badge tone="red">Delete marker</Badge> : <span>version</span>}
                <span className="truncate" style={{ color: g.faint }}>
                    {row.version.id}
                </span>
                <span className="ml-auto w-[76px] shrink-0 text-right tabular-nums">{row.version.marker ? "" : fmt.bytes(row.version.size)}</span>
                <span className="hidden w-[118px] shrink-0 text-right font-system @min-[760px]:block">
                    <Time iso={row.version.modified} />
                </span>
            </div>
        );
    if (row.kind === "folder") {
        return (
            <div className="h-full">
                <div className={base}>
                    <button type="button" onClick={onOpen} className={`${mono} flex h-full min-w-0 flex-1 items-center text-left text-[13px]`}>
                        <span className="shrink-0" style={{ color: g.faint }}>
                            {prefix}
                        </span>
                        <span className="truncate" style={{ color: g.text }}>
                            {row.name}
                        </span>
                    </button>
                    <span className="flex shrink-0 justify-end">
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
                                    className="rounded-md px-1.5 py-0.5 text-[12px] opacity-0 transition-opacity duration-150 hover:bg-white/[0.08] focus-visible:opacity-100 group-hover:opacity-100"
                                    style={{ color: g.text }}
                                >
                                    Get info
                                </button>
                            }
                        />
                    </span>
                    <span className="hidden w-[118px] shrink-0 @min-[760px]:block" />
                </div>
                {open ? (
                    <div className="mx-3 mb-2 mt-1.5 grid h-[220px] gap-8 overflow-y-auto rounded-[12px] px-5 py-4 [scrollbar-width:thin] @min-[900px]:grid-cols-[minmax(0,1.3fr)_minmax(0,1fr)]" style={{ background: "rgba(255,255,255,0.03)" }}>
                        <FolderInfo api={api} bucket={row.bucket} prefix={row.key} />
                        <div className="space-y-3">
                            <p className={`${mono} text-[12px] [overflow-wrap:anywhere]`} style={{ color: g.mute }}>
                                {row.bucket}/{row.key}
                            </p>
                            <FolderActions api={api} bucket={row.bucket} prefix={row.key} />
                        </div>
                    </div>
                ) : null}
            </div>
        );
    }
    const { info } = row;
    const dim = info.archived || info.deleted;
    return (
        <div className="h-full">
            <button type="button" onClick={onOpen} aria-expanded={open} className={base}>
                <span className={`${mono} flex min-w-0 flex-1 items-center text-[13px]`}>
                    <span className="shrink-0" style={{ color: g.faint }}>
                        {prefix}
                    </span>
                    <span className="truncate" style={{ color: dim ? g.mute : g.text, textDecoration: info.deleted ? "line-through" : undefined, textDecorationColor: "rgba(229,133,123,0.6)" }}>
                        {row.name}
                    </span>
                    {info.wrongType ? (
                        <span className="ml-3 shrink-0 text-[11.5px]" style={{ color: g.apricot }} title={`The extension says ${info.expectedType}`}>
                            {info.object.type}
                        </span>
                    ) : null}
                    {info.archived ? (
                        <span className="ml-3 shrink-0 font-system text-[12px]" style={{ color: cold }}>
                            {api.restoring.has(row.id) ? "Restoring" : "Archived"}
                        </span>
                    ) : null}
                    {info.deleted ? (
                        <span className="ml-3 shrink-0 font-system">
                            <Badge tone="red">Delete marker</Badge>
                        </span>
                    ) : null}
                </span>
                <span className="w-[76px] shrink-0 text-right text-[12.5px] tabular-nums" style={{ color: g.soft }}>
                    {info.deleted ? "" : fmt.bytes(info.object.size)}
                </span>
                <span className="hidden w-[118px] shrink-0 text-right text-[12.5px] @min-[760px]:block" style={{ color: g.mute }}>
                    <Time iso={info.modified} />
                </span>
            </button>
            {open ? (
                <div className="mx-3 mb-2 mt-1.5 grid gap-6 overflow-y-auto rounded-[12px] px-5 py-4 [scrollbar-width:thin] @min-[900px]:grid-cols-[200px_minmax(0,1fr)_minmax(0,1.1fr)]" style={{ background: "rgba(255,255,255,0.03)", height: Math.min(470, fileOpen(row)) - 10 }}>
                    <FilePreview info={info} height={200} className="hidden @min-[900px]:flex" />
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
            ) : null}
        </div>
    );
}

// The activity column: everything that takes time ----------------------------------------------------------------------------

function Activity({ api, overlay, onClose }: { api: BucketApi; overlay: boolean; onClose: () => void }) {
    const running = api.transfers.filter((transfer) => transfer.state === "running");
    const finished = api.transfers.filter((transfer) => transfer.state !== "running");
    const counting = api.walks.filter((walk) => walk.state === "running");
    const counted = api.walks.filter((walk) => walk.state !== "running");
    const nothing = !running.length && !counting.length && !api.loadingAll && api.namesWalk?.state !== "running";
    return (
        <aside aria-label="Activity" className={`flex w-[320px] shrink-0 flex-col ${overlay ? "absolute inset-y-0 right-0 z-40" : ""}`} style={{ background: overlay ? g.raised : "rgba(255,255,255,0.015)", boxShadow: overlay ? "-12px 0 32px -12px rgba(8,8,6,0.7)" : `inset 1px 0 0 ${g.line}` }}>
            <div className="flex h-[60px] shrink-0 items-center gap-2 px-5">
                <h3 className="text-[13.5px] font-semibold" style={{ color: g.text }}>
                    Activity
                </h3>
                <span className="text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                    {runningCount(api.transfers) + counting.length ? `${runningCount(api.transfers) + counting.length} running` : null}
                </span>
                {overlay ? <IconButton label="Close the activity" icon={X} className="ml-auto" onClick={onClose} /> : null}
            </div>
            <div className="min-h-0 flex-1 space-y-6 overflow-y-auto px-5 pb-6 [scrollbar-width:thin]">
                {nothing && !finished.length && !counted.length && !api.links.length ? (
                    <p className="text-[12.5px] leading-[1.6]" style={{ color: g.mute }}>
                        Nothing running. Uploads, moves, deletes, counts and the links you make show here while they last.
                    </p>
                ) : null}
                {running.length || counting.length || api.loadingAll || api.namesWalk?.state === "running" ? (
                    <ul className="space-y-5">
                        {running.map((transfer) => (
                            <TransferRow key={transfer.id} api={api} transfer={transfer} />
                        ))}
                        {counting.map((walk) => (
                            <WalkLine key={walk.id} api={api} walk={walk} />
                        ))}
                        {api.namesWalk?.state === "running" ? (
                            <li className="flex items-center gap-2 text-[12.5px]" style={{ color: g.soft }}>
                                <Working label="Reading names" /> Reading names under {api.namesWalk.prefix || api.namesWalk.bucket}: {fmt.int(api.namesWalk.read)}
                            </li>
                        ) : null}
                        {api.loadingAll ? (
                            <li className="flex items-center gap-2 text-[12.5px]" style={{ color: g.soft }}>
                                <Working label="Listing" /> Listing {api.place.prefix || api.bucket.name}: {fmt.int(api.loaded)} keys
                            </li>
                        ) : null}
                    </ul>
                ) : null}
                {api.links.length ? (
                    <section>
                        <h4 className="mb-2 text-[12.5px] font-medium" style={{ color: g.soft }}>
                            Links you made
                        </h4>
                        <ul className="space-y-1">
                            {api.links.map((link) => (
                                <LinkLine key={link.id} link={link} />
                            ))}
                        </ul>
                    </section>
                ) : null}
                {finished.length || counted.length ? (
                    <section>
                        <div className="mb-2 flex items-center">
                            <h4 className="text-[12.5px] font-medium" style={{ color: g.soft }}>
                                Finished
                            </h4>
                            {finished.length ? (
                                <button type="button" onClick={api.clearDone} className="ml-auto rounded-md px-1.5 py-0.5 text-[12px] hover:bg-white/[0.06]" style={{ color: g.mute }}>
                                    Clear
                                </button>
                            ) : null}
                        </div>
                        <ul className="space-y-4">
                            {finished.map((transfer) => (
                                <TransferRow key={transfer.id} api={api} transfer={transfer} />
                            ))}
                            {counted.map((walk) => (
                                <WalkLine key={walk.id} api={api} walk={walk} />
                            ))}
                        </ul>
                    </section>
                ) : null}
            </div>
        </aside>
    );
}

function WalkLine({ api, walk }: { api: BucketApi; walk: Walk }) {
    return (
        <li className="space-y-1.5">
            <div className="flex items-baseline gap-2">
                <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: g.text }}>
                    Get info on <span className={`${mono} text-[12.5px]`}>{walk.prefix}</span>
                </span>
                {walk.state === "running" ? (
                    <button type="button" onClick={() => api.stopWalk(walk.id)} className="shrink-0 rounded-md px-1.5 text-[12px] hover:bg-white/[0.08]" style={{ color: g.text }}>
                        Stop
                    </button>
                ) : null}
            </div>
            <FolderNote api={api} bucket={walk.bucket} prefix={walk.prefix} />
        </li>
    );
}

function LinkLine({ link }: { link: LinkMade }) {
    const [start] = useState(link.made);
    const left = Math.max(0, link.seconds - (Date.now() - start) / 1000);
    return (
        <li className="group -mx-2 flex h-8 items-center gap-2 rounded-lg px-2 text-[12.5px] hover:bg-[var(--tint)]">
            <Link2 size={13} className="shrink-0" style={{ color: g.mute }} aria-hidden />
            <span className={`${mono} min-w-0 flex-1 truncate text-[12px]`} style={{ color: g.text }} title={link.key}>
                {shortKey(leaf(link.key))}
            </span>
            <LinkLeft seconds={left} />
            <Button
                size="sm"
                tone="ghost"
                className="h-6 px-1.5 opacity-0 group-hover:opacity-100 focus-visible:opacity-100"
                onClick={() => {
                    void navigator.clipboard?.writeText(signedLink(link.bucket, link.key, link.seconds)).catch(() => undefined);
                    say("Copied the link again");
                }}
            >
                Copy
            </Button>
        </li>
    );
}

function LinkLeft({ seconds }: { seconds: number }) {
    const [start] = useState(() => Date.now());
    const [now, setNow] = useState(start);
    useLayoutEffect(() => {
        const id = setInterval(() => setNow(Date.now()), 1000);
        return () => clearInterval(id);
    }, []);
    const left = Math.max(0, seconds - (now - start) / 1000);
    return (
        <span className="shrink-0 tabular-nums" style={{ color: left < 300 ? g.apricot : g.mute }}>
            {left <= 0 ? "expired" : left < 3600 ? `${Math.floor(left / 60)} min left` : `${fmt.lifetime(left)} left`}
        </span>
    );
}

