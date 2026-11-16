"use client";

// The bar over a file (16.2) and what sits around the viewer in every variant: the path that copies itself and has its
// menu on right-click, Source and Preview, Wrap lines, the zoom, Copy, the `⋯` menu, the facts of the object (its
// headers), "Send to agent", and a small picture of each file for the variants that list them.

import { motion, useReducedMotion } from "framer-motion";
import { Braces, ChevronDown, Copy, Ellipsis, FileText, Film, Image as ImageIcon, Info, ListFilter, PanelLeft, ScrollText, Search, Sheet, Table2, WrapText, type LucideIcon } from "lucide-react";
import { Fragment, useCallback, useState } from "react";
import { createPortal } from "react-dom";
import { Badge, Facts, IconButton, Menu, MenuItem, MenuLabel, SendToAgent, Segmented, TagMark, ease, floatShadow, fmt, g, hues, mono, say, stroke, useDataNav, useDismiss } from "../../kit";
import { agentTagOf, csvTable, headline, kindName, linkOf, parquetTable, pathParts, publicLinkOf, RANGE_BYTES, type FileEntry } from "./logic";
import page1 from "./pdf/page-1.png";
import { zoomSteps, type FileView } from "./view";

// Small parts --------------------------------------------------------------------------------------------------------------

const kindIcon: Record<FileEntry["kind"], LucideIcon> = { image: ImageIcon, video: Film, pdf: FileText, json: Braces, csv: Sheet, parquet: Table2, text: FileText, "base64-image": ImageIcon, big: ScrollText };

export function KindIcon({ file, size = 15, color = g.mute }: { file: FileEntry; size?: number; color?: string }) {
    const Icon = kindIcon[file.kind];
    return <Icon size={size} strokeWidth={1.5} className="shrink-0" style={{ color }} aria-hidden />;
}

/** How the cell stores its image, so the owner knows (16.4). */
export function Base64Mark() {
    return (
        <Badge tone="blue" className="font-normal">
            base64
        </Badge>
    );
}

/** Where the file came from: the store's tag and its name. */
export function OriginLine({ file, className = "" }: { file: FileEntry; className?: string }) {
    const where = file.origin.kind === "bucket" ? file.origin.bucket.name : `${file.origin.table}.${file.origin.column}`;
    return (
        <span className={`inline-flex min-w-0 items-center gap-2 ${className}`}>
            <TagMark tag={file.tag} size="sm" />
            <span className="min-w-0 truncate text-[12px]" style={{ color: g.mute }}>
                {where}
            </span>
        </span>
    );
}

function copyText(text: string, message: string) {
    navigator.clipboard?.writeText(text).catch((error: unknown) => console.warn("The clipboard refused the text", error));
    say(message);
}

const defaultApp: Record<string, string | null> = { png: "Preview", mp4: "QuickTime Player", pdf: "Preview", json: "TextEdit", csv: "Numbers", parquet: null, txt: "TextEdit", ndjson: "TextEdit" };

function download(file: FileEntry) {
    if (file.kind === "big") return say(`Downloading ${file.name}, ${fmt.bytes(file.size)}, to Downloads`);
    const href = file.src ?? (file.text && file.kind !== "base64-image" ? URL.createObjectURL(new Blob([file.text], { type: file.type })) : null);
    if (href) {
        const link = document.createElement("a");
        link.href = href;
        link.download = file.name;
        link.click();
        if (!file.src) setTimeout(() => URL.revokeObjectURL(href), 1000);
    }
    say(`Downloading ${file.name} to Downloads`);
}

/** Copy, by kind (16.2): text copies its contents, an image the image, anything else the file itself. */
export function copyFile(view: FileView) {
    const { file } = view;
    if (file.kind === "base64-image") return view.mode === "source" ? copyText(file.text ?? "", "Copied the data URL") : say("Copied the image");
    if (file.kind === "image") return say("Copied the image");
    if (file.kind === "csv") return copyText(file.text ?? "", view.mode === "preview" ? `Copied ${fmt.int(csvTable().rows.length)} rows as CSV` : "Copied the file's text");
    if (file.kind === "json" || file.kind === "text") return copyText(file.text ?? "", "Copied the file's text");
    if (file.kind === "big") return say(`Copied the first ${fmt.bytes(view.reads * RANGE_BYTES)}`);
    if (file.kind === "parquet" && view.mode === "preview") return say(`Copied ${fmt.int(parquetTable().rows.length)} rows`);
    say("Copied the file, ready to paste in Mail or the Finder");
}

const fileWord: Partial<Record<FileEntry["kind"], string>> = { image: "image", "base64-image": "image" };

// The path ----------------------------------------------------------------------------------------------------------------

/** The items of the path's right-click menu: what the owner does with the key of an object, or the place of a cell. */
export function PathMenuItems({ file, close }: { file: FileEntry; close: () => void }) {
    const nav = useDataNav();
    const run = (action: () => void) => () => {
        close();
        action();
    };
    if (file.origin.kind === "cell") {
        const { table, column, rowKey } = file.origin;
        return (
            <>
                <MenuItem onClick={run(() => copyText(`${table}.${column}`, "Copied the column"))}>Copy column</MenuItem>
                <MenuItem onClick={run(() => copyText(`SELECT ${column} FROM ${table} WHERE group_id = '${rowKey}';`, "Copied the query of this cell"))}>Copy reference</MenuItem>
                <MenuItem onClick={run(() => nav.open("sql-rows"))}>Open the row</MenuItem>
            </>
        );
    }
    const app = defaultApp[file.ext];
    const publicLink = publicLinkOf(file);
    return (
        <>
            <MenuItem onClick={run(() => copyText(file.path, "Copied the key"))}>Copy key</MenuItem>
            <MenuItem hint="1 hour" onClick={run(() => copyText(linkOf(file), "Copied a link signed for 1 hour"))}>
                Copy link
            </MenuItem>
            {publicLink ? <MenuItem onClick={run(() => copyText(publicLink, "Copied the public link"))}>Copy public link</MenuItem> : null}
            <MenuItem onClick={run(() => download(file))}>Download</MenuItem>
            {app ? <MenuItem onClick={run(() => say(`Opening ${file.name} in ${app}`))}>Open in {app}</MenuItem> : null}
            <MenuItem onClick={run(() => nav.open("bucket"))}>Show in the bucket</MenuItem>
        </>
    );
}

/**
 * The path at the left of the bar: the file's icon and its path. A click copies the path; right-click opens its menu.
 * `show` picks how much: the whole path with the bucket, or the name alone.
 */
export function PathLabel({ file, show = "path", className = "" }: { file: FileEntry; show?: "path" | "name"; className?: string }) {
    const [menu, setMenu] = useState<DOMRect | null>(null);
    const close = useCallback(() => setMenu(null), []);
    const parts = pathParts(file);
    const copied = file.origin.kind === "cell" ? `${file.origin.table}.${file.origin.column}` : file.path;
    return (
        <>
            <button
                type="button"
                title={`${copied}: click to copy, right-click for more`}
                onClick={() => copyText(copied, file.origin.kind === "cell" ? "Copied the column" : "Copied the key")}
                onContextMenu={(event) => {
                    event.preventDefault();
                    setMenu(new DOMRect(event.clientX, event.clientY, 0, 0));
                }}
                className={`flex h-8 min-w-0 items-center gap-2 rounded-lg px-2 text-[13px] transition-colors duration-150 hover:bg-[var(--tint)] ${className}`}
            >
                <KindIcon file={file} />
                <span className="flex min-w-0 items-center truncate">
                    {show === "name" ? (
                        <span className="truncate" style={{ color: g.text }}>
                            {file.origin.kind === "cell" ? `${file.origin.table}.${file.origin.column}` : file.name}
                        </span>
                    ) : (
                        parts.map((part, index) => (
                            <Fragment key={index}>
                                {index > 0 ? (
                                    <span className="mx-1" style={{ color: g.faint }}>
                                        /
                                    </span>
                                ) : null}
                                <span className={index === parts.length - 1 ? "truncate" : "shrink-0"} style={{ color: index === parts.length - 1 ? g.text : g.mute }}>
                                    {part}
                                </span>
                            </Fragment>
                        ))
                    )}
                </span>
            </button>
            {menu ? (
                <Menu anchor={menu} onClose={close} width={220}>
                    <PathMenuItems file={file} close={close} />
                </Menu>
            ) : null}
        </>
    );
}

// The controls at the right of the bar, in the order of 16.2 ----------------------------------------------------------------

/** Source and Preview (a CSV, a cell), or Rows and Schema (a Parquet file). cmd-shift-V switches. */
export function ModeSwitch({ view }: { view: FileView }) {
    if (!view.modes) return null;
    return <Segmented size="sm" label="Show" options={view.modes} value={view.mode} onChange={view.setMode} />;
}

export function WrapButton({ view }: { view: FileView }) {
    if (!view.textual) return null;
    return <IconButton label={view.wrap ? "Wrap lines: on (⌥Z)" : "Wrap lines: off (⌥Z)"} icon={WrapText} active={view.wrap} onClick={view.toggleWrap} />;
}

export function FindButton({ view }: { view: FileView }) {
    if (view.findable) return <IconButton label="Find (⌘F)" icon={Search} active={view.find.open} onClick={view.find.open ? view.closeFind : view.openFind} />;
    if (view.filterable) return <IconButton label="Filter rows (⌘F)" icon={ListFilter} active={view.filterOpen} onClick={() => view.setFilterOpen(!view.filterOpen)} />;
    return null;
}

/** The zoom of an image or a PDF: the percent opens Fit, 100 percent and the steps. Pinch and cmd-plus zoom too. */
export function ZoomControl({ view }: { view: FileView }) {
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const close = useCallback(() => setAnchor(null), []);
    if (!view.zoomable) return null;
    const percent = `${Math.round(view.scale * 100)}%`;
    const pick = (zoom: FileView["zoom"]) => () => {
        view.setZoom(zoom);
        close();
    };
    return (
        <>
            <button
                type="button"
                aria-label={`Zoom: ${percent}`}
                aria-haspopup="menu"
                aria-expanded={anchor !== null}
                onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())}
                className="inline-flex h-7 shrink-0 items-center gap-1 rounded-lg px-2 text-[12.5px] tabular-nums transition-colors duration-150 hover:bg-[var(--tint)] aria-expanded:bg-[var(--tint)]"
                style={{ color: g.soft }}
            >
                {view.zoom === "fit" ? <span style={{ color: g.mute }}>Fit</span> : null}
                {percent}
                <ChevronDown size={12} strokeWidth={2} style={{ color: g.mute }} aria-hidden />
            </button>
            {anchor ? (
                <Menu anchor={anchor} onClose={close} width={200} align="right">
                    <MenuItem selected={view.zoom === "fit"} hint="⌘0" onClick={pick("fit")}>
                        {view.file.kind === "pdf" ? "Fit the width" : "Fit"}
                    </MenuItem>
                    <MenuItem selected={view.zoom === 1} onClick={pick(1)}>
                        Actual size
                    </MenuItem>
                    <div className="mx-2 my-1 h-px" style={{ background: g.line }} />
                    <MenuItem hint="⌘+" onClick={() => (view.zoomStep(1), close())}>
                        Zoom in
                    </MenuItem>
                    <MenuItem hint="⌘−" onClick={() => (view.zoomStep(-1), close())}>
                        Zoom out
                    </MenuItem>
                    <MenuLabel>Steps</MenuLabel>
                    <div className="flex flex-wrap gap-1 px-1.5 pb-1">
                        {zoomSteps.filter((step) => (view.file.kind === "pdf" ? step <= 3 : true)).map((step) => (
                            <button key={step} type="button" onClick={pick(step)} className="h-7 rounded-md px-2 text-[12px] tabular-nums transition-colors duration-100 hover:bg-white/[0.08]" style={{ color: view.zoom === step ? g.text : g.soft, background: view.zoom === step ? "rgba(255,255,255,0.08)" : undefined }}>
                                {Math.round(step * 100)}%
                            </button>
                        ))}
                    </div>
                </Menu>
            ) : null}
        </>
    );
}

/** The page in view of a PDF, and its thumbnails. */
export function PdfPageControl({ view }: { view: FileView }) {
    if (view.file.kind !== "pdf") return null;
    return (
        <span className="flex items-center gap-1">
            <IconButton label={view.thumbs ? "Hide the thumbnails" : "Show the thumbnails"} icon={PanelLeft} active={view.thumbs} onClick={view.toggleThumbs} />
            <span className="px-1 text-[12.5px] tabular-nums" style={{ color: g.soft }}>
                Page {view.page} of {view.file.pages}
            </span>
        </span>
    );
}

export function CopyButton({ view, label = true }: { view: FileView; label?: boolean }) {
    const word = fileWord[view.file.kind] && !(view.file.kind === "base64-image" && view.mode === "source") ? `Copy ${fileWord[view.file.kind]}` : "Copy";
    if (!label) return <IconButton label={word} icon={Copy} onClick={() => copyFile(view)} />;
    return (
        <button type="button" onClick={() => copyFile(view)} className="inline-flex h-7 shrink-0 items-center gap-1.5 rounded-lg px-2.5 text-[12.5px] font-medium transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]" style={{ color: g.soft }}>
            <Copy size={13} strokeWidth={stroke} aria-hidden />
            {word}
        </button>
    );
}

/** The `⋯` menu: what the view can change, then what can be done with the file. */
export function MoreMenu({ view, open = false }: { view: FileView; open?: boolean }) {
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const [auto, setAuto] = useState(open);
    const close = useCallback(() => {
        setAnchor(null);
        setAuto(false);
    }, []);
    const { file } = view;
    const run = (action: () => void) => () => {
        close();
        action();
    };
    return (
        <>
            <span
                className="inline-flex"
                ref={(element) => {
                    // Opened by `?state=menu`, for a screenshot.
                    if (auto && element && !anchor) setAnchor(element.getBoundingClientRect());
                }}
            >
                <IconButton label="More" icon={Ellipsis} active={anchor !== null} onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())} />
            </span>
            {anchor ? <MoreItems view={view} anchor={anchor} close={close} run={run} file={file} /> : null}
        </>
    );
}

function MoreItems({ view, anchor, close, run, file }: { view: FileView; anchor: DOMRect; close: () => void; run: (action: () => void) => () => void; file: FileEntry }) {
    const line = <div className="mx-2 my-1 h-px" style={{ background: g.line }} />;
    return (
        <Menu anchor={anchor} onClose={close} width={240} align="right">
            {view.textual ? (
                <>
                    <MenuItem selected={view.numbers} onClick={run(view.toggleNumbers)}>
                        Line numbers
                    </MenuItem>
                    <MenuItem selected={view.wrap} hint="⌥Z" onClick={run(view.toggleWrap)}>
                        Wrap lines
                    </MenuItem>
                    <MenuItem hint="⌘+" onClick={() => view.textSize(1)}>
                        Bigger text
                    </MenuItem>
                    <MenuItem hint="⌘−" onClick={() => view.textSize(-1)}>
                        Smaller text
                    </MenuItem>
                    <MenuItem hint="⌘F" onClick={run(view.openFind)}>
                        Find
                    </MenuItem>
                    {line}
                </>
            ) : null}
            {file.kind === "pdf" ? (
                <>
                    <MenuItem selected={view.thumbs} onClick={run(view.toggleThumbs)}>
                        Thumbnails
                    </MenuItem>
                    <MenuItem hint="⌘F" onClick={run(view.openFind)}>
                        Find
                    </MenuItem>
                    <MenuItem hint="⌘P" onClick={run(() => say(`Printing ${file.name}, ${file.pages} pages`))}>
                        Print
                    </MenuItem>
                    {line}
                </>
            ) : null}
            {view.filterable ? (
                <>
                    <MenuItem selected={view.filterOpen} hint="⌘F" onClick={run(() => view.setFilterOpen(!view.filterOpen))}>
                        Filter rows
                    </MenuItem>
                    {line}
                </>
            ) : null}
            {file.origin.kind === "cell" ? (
                <>
                    <MenuItem onClick={run(() => say(`Saving ${file.origin.kind === "cell" ? file.origin.table : ""}-thumbnail.png to Downloads`))}>Save as…</MenuItem>
                    <MenuItem onClick={run(() => copyText((file.text ?? "").replace(/^data:[^,]*,/, ""), "Copied the image as base64"))}>Copy as base64</MenuItem>
                    <MenuItem onClick={run(() => copyText(file.text ?? "", "Copied the image as a data URL"))}>Copy as data URL</MenuItem>
                    {line}
                </>
            ) : null}
            <PathMenuItems file={file} close={close} />
        </Menu>
    );
}

// Facts: the headers of an object, the place of a cell ------------------------------------------------------------------------

const storageWord = { STANDARD: "Standard", STANDARD_IA: "Infrequent access", GLACIER: "Glacier", DEEP_ARCHIVE: "Deep Archive" } as const;

/** What the viewer knows of the file, as label and value rows: the headers a HEAD request gives, or where a cell lives. */
export function factRows(file: FileEntry, view?: FileView): [React.ReactNode, React.ReactNode][] {
    const kindRows: [React.ReactNode, React.ReactNode][] = [];
    if (file.kind === "image" || file.kind === "base64-image") kindRows.push(["Pixels", `${file.width} × ${file.height}`]);
    if (file.kind === "video") kindRows.push(["Frame", `${file.width} × ${file.height}`], ["Length", `${file.seconds} seconds`]);
    if (file.kind === "pdf") kindRows.push(["Pages", String(file.pages)]);
    if (file.kind === "csv" || file.kind === "parquet" || file.kind === "json" || file.kind === "text") kindRows.push([file.kind === "csv" || file.kind === "parquet" ? "Rows" : "Lines", headline(file).replace(/ (rows|lines)$/, "")]);
    if (file.kind === "big") kindRows.push(["Read", `The first ${fmt.bytes((view?.reads ?? 1) * RANGE_BYTES)}, in parts of ${fmt.bytes(RANGE_BYTES)}`]);

    if (file.origin.kind === "cell") {
        const { connection, table, column, columnType, rowKey } = file.origin;
        return [
            ["Database", <span key="db" className="inline-flex items-center gap-2">{connection.name} <TagMark tag={connection.tag} size="sm" /></span>],
            ["Table", <span key="t" className={mono}>{table}</span>],
            ["Column", <span key="c" className={mono}>{column} <span style={{ color: g.mute }}>{columnType}</span></span>],
            ["Row", <span key="r" className={`${mono} break-all`} title={rowKey}>group_id {rowKey.slice(0, 8)}</span>],
            ["Stored as", <span key="s" className="inline-flex items-center gap-2">A data URL <Base64Mark /></span>],
            ["Text", `${fmt.int((file.text ?? "").length)} characters`],
            ["Decoded", `PNG, ${fmt.bytes(file.size)}`],
            ...kindRows,
        ];
    }
    const headers = file.headers;
    const { bucket, connection } = file.origin;
    const rows: [React.ReactNode, React.ReactNode][] = [
        ["Bucket", <span key="b" className="inline-flex flex-wrap items-center gap-x-2">{bucket.name} <TagMark tag={connection.tag} size="sm" /></span>],
        ["Type", <span key="ty" className={mono} style={{ color: headers?.wrongType ? g.apricot : g.text }}>{file.type}</span>],
        ["Size", <span key="si" title={`${fmt.int(file.size)} bytes`}>{fmt.bytes(file.size)}</span>],
        ...kindRows,
    ];
    if (headers) rows.push(["Modified", <span key="m" title={fmt.utc(headers.modified)}>{fmt.local(headers.modified)}</span>], ["Storage", storageWord[headers.storageClass]], ["ETag", <span key="e" className={`${mono} text-[12px]`} title={headers.etag} style={{ color: g.soft }}>{headers.etag.slice(0, 16)}</span>]);
    if (bucket.versions) rows.push(["Versions", `${file.versions} kept`]);
    if (headers?.cacheControl) rows.push(["Cache", <span key="cc" className={`${mono} text-[12px]`} style={{ color: g.soft }}>{headers.cacheControl}</span>]);
    for (const [key, value] of Object.entries(headers?.meta ?? {})) rows.push([<span key={key} className={`${mono} text-[12px]`}>{key}</span>, <span key={`${key}-v`} className={`${mono} text-[12px]`} style={{ color: g.soft }}>{value}</span>]);
    return rows;
}

/** Copy link, Download and Send to agent: what goes with the facts. */
export function FileActions({ file, className = "" }: { file: FileEntry; className?: string }) {
    return (
        <div className={`flex flex-wrap items-center gap-1.5 ${className}`}>
            {file.origin.kind === "bucket" ? (
                <>
                    <button type="button" onClick={() => copyText(linkOf(file), "Copied a link signed for 1 hour")} className="inline-flex h-7 items-center rounded-lg px-2.5 text-[12.5px] font-medium transition-colors duration-150 hover:bg-white/[0.1]" style={{ background: "rgba(255,255,255,0.06)", color: g.text }}>
                        Copy link
                    </button>
                    <button type="button" onClick={() => download(file)} className="inline-flex h-7 items-center rounded-lg px-2.5 text-[12.5px] font-medium transition-colors duration-150 hover:bg-white/[0.1]" style={{ background: "rgba(255,255,255,0.06)", color: g.text }}>
                        Download
                    </button>
                </>
            ) : null}
            <SendToAgent tag={agentTagOf(file)} production={file.tag === "production"} />
        </div>
    );
}

/** A popover drawn on the window, for the facts: like a menu, but it holds content, not choices. */
export function Popover({ anchor, onClose, width = 340, children, label }: { anchor: DOMRect; onClose: () => void; width?: number; children: React.ReactNode; label: string }) {
    const ref = useDismiss<HTMLDivElement>(true, onClose);
    const reduced = useReducedMotion();
    const left = Math.max(8, Math.min(anchor.right - width, window.innerWidth - width - 8));
    return createPortal(
        <motion.div ref={ref} role="dialog" aria-label={label} initial={reduced ? false : { opacity: 0, y: -4 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.14, ease }} className="fixed z-[200] max-h-[78vh] overflow-y-auto rounded-[14px] p-4 [scrollbar-width:thin]" style={{ left, top: anchor.bottom + 6, width, background: g.menu, boxShadow: floatShadow, color: g.text }}>
            {children}
        </motion.div>,
        document.body,
    );
}

/** The facts of the file behind an Info button, for the variants that keep them out of sight. */
export function InfoButton({ file, view, open: startOpen = false }: { file: FileEntry; view?: FileView; open?: boolean }) {
    const [anchor, setAnchor] = useState<DOMRect | null>(null);
    const [auto, setAuto] = useState(startOpen);
    const close = useCallback(() => {
        setAnchor(null);
        setAuto(false);
    }, []);
    return (
        <>
            <span
                ref={(element) => {
                    // Opened by `?state=info`, for a screenshot.
                    if (auto && element && !anchor) setAnchor(element.getBoundingClientRect());
                }}
                className="inline-flex"
            >
                <IconButton label="Info" icon={Info} active={anchor !== null} onClick={(event) => setAnchor(anchor ? null : event.currentTarget.getBoundingClientRect())} />
            </span>
            {anchor ? (
                <Popover anchor={anchor} onClose={close} label={`About ${file.name}`}>
                    <div className="mb-3 flex items-start gap-2.5">
                        <KindIcon file={file} size={16} color={g.soft} />
                        <div className="min-w-0">
                            <p className="truncate text-[14px] font-semibold tracking-[-0.01em]">{file.origin.kind === "cell" ? `${file.origin.table}.${file.origin.column}` : file.name}</p>
                            <p className="mt-0.5 text-[12px]" style={{ color: g.mute }}>
                                {kindName[file.kind]}
                            </p>
                        </div>
                    </div>
                    <Facts rows={factRows(file, view)} labelWidth={84} />
                    <FileActions file={file} className="mt-4" />
                </Popover>
            ) : null}
        </>
    );
}

// A small picture of each file ----------------------------------------------------------------------------------------------

/** The first lines of a text file, set small, as Finder draws a text file's icon. */
function TextThumb({ lines, colors = false }: { lines: string[]; colors?: boolean }) {
    return (
        <div className="absolute inset-0 overflow-hidden" style={{ background: "#2A2A28" }}>
            <div className={`${mono} origin-top-left whitespace-pre p-[9px] text-[10px] leading-[13px]`} style={{ width: "300%", transform: "scale(0.3333)", color: g.soft }}>
                {lines.slice(0, 14).map((line, index) => (
                    <div key={index} className="overflow-hidden">
                        {colors
                            ? line.split(",").map((cell, column) => (
                                  <span key={column} style={{ color: hues[column % hues.length] }}>
                                      {column ? "," : ""}
                                      {cell}
                                  </span>
                              ))
                            : line}
                    </div>
                ))}
            </div>
        </div>
    );
}

/** A picture of the file at a glance: the image itself, the video's first frame, the PDF's first page, the first lines of text. */
export function FileThumb({ file, width, height, className = "" }: { file: FileEntry; width: number; height: number; className?: string }) {
    const box = "relative shrink-0 overflow-hidden";
    const style = { width, height };
    const inner = (() => {
        switch (file.kind) {
            case "image":
            case "base64-image":
                // eslint-disable-next-line @next/next/no-img-element
                return <img src={(file.kind === "image" ? file.src : file.text) ?? ""} alt="" draggable={false} className="absolute inset-0 size-full object-cover" style={{ imageRendering: file.kind === "base64-image" ? "pixelated" : "auto" }} />;
            case "video":
                return <video src={file.src} muted preload="metadata" className="absolute inset-0 size-full object-cover" aria-hidden />;
            case "pdf":
                // eslint-disable-next-line @next/next/no-img-element
                return <img src={page1.src} alt="" draggable={false} className="absolute inset-0 size-full bg-white object-cover object-top" />;
            case "csv":
                return <TextThumb lines={(file.text ?? "").split("\n")} colors />;
            case "parquet":
                return <TextThumb lines={parquetTable().rows.slice(0, 14).map((row) => Object.values(row).map(String).join(","))} colors />;
            default:
                return <TextThumb lines={(file.text ?? "").split("\n")} />;
        }
    })();
    return (
        <span className={`block ${box} ${className}`} style={style} aria-hidden>
            {inner}
            {file.kind === "video" ? (
                <span className="absolute inset-0 flex items-center justify-center">
                    <span className="flex size-5 items-center justify-center rounded-full backdrop-blur" style={{ background: "rgba(22,22,21,0.6)" }}>
                        <svg width="8" height="9" viewBox="0 0 8 9" aria-hidden>
                            <path d="M1 1l6 3.5L1 8z" fill={g.text} />
                        </svg>
                    </span>
                </span>
            ) : null}
        </span>
    );
}

