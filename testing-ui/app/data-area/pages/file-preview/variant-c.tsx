"use client";

// C: Tabs. Like a file in the editor: one tab per open file, as v11's tabs, and under them the path as a breadcrumb
// whose folders open the bucket. The one fact that matters sits beside the path; the headers wait behind Info.

import { X } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { ProductionFrame, TagMark, fmt, g, say, useDataNav } from "../../kit";
import { Base64Mark, CopyButton, FindButton, InfoButton, KindIcon, ModeSwitch, MoreMenu, PathLabel, PdfPageControl, WrapButton, ZoomControl } from "./bar";
import { files, headline, middle, readState, type FileEntry } from "./logic";
import { useFileNav, useFileView, useViewerKeys } from "./view";
import { FileBody } from "./viewer";

/** The folders of the path, each one a way into the bucket (or the table) it belongs to. */
function Crumbs({ file }: { file: FileEntry }) {
    const nav = useDataNav();
    const folders = file.origin.kind === "cell" ? [file.origin.connection.name, file.origin.table, file.origin.column] : [file.origin.bucket.name, ...file.path.split("/").slice(0, -1)];
    const page = file.origin.kind === "cell" ? "sql-rows" : "bucket";
    return (
        <span className="flex min-w-0 shrink items-center">
            {folders.map((folder, index) => (
                <span key={index} className={`flex items-center ${index > 0 ? "@max-[900px]:hidden" : ""}`}>
                    <button type="button" onClick={() => nav.open(page)} title={file.origin.kind === "cell" ? "Open the table" : "Open this folder in the bucket"} className="shrink-0 rounded-md px-1 py-0.5 text-[13px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]" style={{ color: g.mute }}>
                        {folder}
                    </button>
                    <span className="px-0.5 text-[13px]" style={{ color: g.faint }} aria-hidden>
                        /
                    </span>
                </span>
            ))}
        </span>
    );
}

export function VariantC({ state }: { state: string | null }) {
    const initial = readState(state);
    const [open, setOpen] = useState(() => files.map((file) => file.id));
    const list = files.filter((file) => open.includes(file.id));
    const nav = useFileNav(list, initial.file);
    const file = list[nav.index];
    const view = useFileView(file, initial.sub, { thumbs: false });
    useViewerKeys(view, nav);
    const tabs = useRef<HTMLDivElement>(null);
    useEffect(() => {
        tabs.current?.querySelector('[aria-selected="true"]')?.scrollIntoView({ block: "nearest", inline: "nearest" });
    }, [file.id]);
    const close = (id: string) => {
        if (open.length === 1) return say("The last file stays open");
        const at = list.findIndex((item) => item.id === id);
        if (id === file.id) nav.setId(list[at + 1]?.id ?? list[at - 1].id);
        setOpen(open.filter((item) => item !== id));
    };
    return (
        <ProductionFrame on={file.tag === "production"}>
            <div className="@container flex h-full flex-col">
                <div ref={tabs} role="tablist" aria-label="Open files" className="flex h-11 shrink-0 items-center gap-0.5 overflow-x-auto px-2 [scrollbar-width:none]">
                    {list.map((item) => {
                        const on = item.id === file.id;
                        return (
                            <div
                                key={item.id}
                                role="tab"
                                aria-selected={on}
                                tabIndex={0}
                                onClick={() => nav.setId(item.id)}
                                onKeyDown={(event) => {
                                    if (event.key === "Enter" || event.key === " ") nav.setId(item.id);
                                }}
                                onAuxClick={(event) => {
                                    if (event.button === 1) close(item.id);
                                }}
                                title={item.origin.kind === "cell" ? `${item.origin.table}.${item.origin.column}, ${item.origin.rowLabel}` : item.path}
                                className={`group flex h-7 max-w-[220px] shrink-0 cursor-default items-center gap-2 rounded-[8px] pl-2.5 pr-1.5 text-[13px] outline-none transition-colors duration-150 focus-visible:shadow-[0_0_0_2px_var(--focus)] ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                                style={{ color: on ? g.text : g.soft }}
                            >
                                <KindIcon file={item} size={14} />
                                <span className="truncate">{item.origin.kind === "cell" ? "thumbnail, row 1" : middle(item.name, 24)}</span>
                                <button type="button" aria-label={`Close ${item.name}`} onClick={(event) => (event.stopPropagation(), close(item.id))} className={`flex size-5 shrink-0 items-center justify-center rounded-md text-[var(--mute)] transition-[opacity,background-color] duration-150 hover:bg-white/[0.08] hover:text-[var(--text)] focus-visible:opacity-100 ${on ? "opacity-100" : "opacity-0 group-hover:opacity-100"}`}>
                                    <X size={13} strokeWidth={1.6} />
                                </button>
                            </div>
                        );
                    })}
                </div>
                <header className="flex h-11 shrink-0 items-center gap-1 pl-3 pr-3" style={{ boxShadow: `inset 0 -1px 0 ${g.line}, inset 0 1px 0 ${g.line}` }}>
                    <span className="mr-2 shrink-0">
                        <TagMark tag={file.tag} size="sm" />
                    </span>
                    <Crumbs file={file} />
                    <PathLabel file={file} show="name" className="-ml-1.5 min-w-0 shrink" />
                    {file.kind === "base64-image" ? <Base64Mark /> : null}
                    <span className="ml-2 hidden shrink-0 text-[12.5px] tabular-nums @min-[900px]:inline" style={{ color: g.mute }}>
                        {fmt.bytes(file.size)}, {headline(file)}
                    </span>
                    <span className="min-w-4 flex-1" />
                    <ModeSwitch view={view} />
                    <PdfPageControl view={view} />
                    <ZoomControl view={view} />
                    <WrapButton view={view} />
                    <FindButton view={view} />
                    <CopyButton view={view} label={false} />
                    <InfoButton file={file} view={view} open={initial.sub === "info"} />
                    <MoreMenu view={view} open={initial.sub === "menu"} />
                </header>
                <div className="min-h-0 flex-1">
                    <FileBody view={view} />
                </div>
            </div>
        </ProductionFrame>
    );
}
