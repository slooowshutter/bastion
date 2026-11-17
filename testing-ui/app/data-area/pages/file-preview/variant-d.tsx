"use client";

// D: Quick Look. The list the files were opened from stays the page; Space shows the selected file in a panel over
// it, and up and down move the selection while the panel follows, as in the Finder. "Open full" gives the panel the
// whole page, as the peek of the code view does (16.1). The facts read as one sentence under the file.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ChevronLeft, ChevronRight, Maximize2, Minimize2, X } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { IconButton, Kbd, ProductionFrame, TagMark, ease, floatShadow, fmt, g } from "../../kit";
import { Base64Mark, CopyButton, FileActions, FileThumb, FindButton, InfoButton, ModeSwitch, MoreMenu, PathLabel, PdfPageControl, WrapButton, ZoomControl } from "./bar";
import { files, headline, kindName, readState, type FileEntry } from "./logic";
import { useFileNav, useFileView, useViewerKeys } from "./view";
import { FileBody } from "./viewer";

/** The facts as a sentence: "A PDF document of 3 pages, 1.1 MB, written on 1 Nov at 03:14." */
function sentence(file: FileEntry): string {
    const when = file.headers ? `, changed ${fmt.local(file.headers.modified)}` : "";
    if (file.origin.kind === "cell") return `A PNG of ${headline(file)} stored as base64 text in ${file.origin.table}.${file.origin.column}, ${fmt.bytes(file.size)} once decoded.`;
    return `${kindName[file.kind]}, ${headline(file)}, ${fmt.bytes(file.size)}${when}.`;
}

const stores = new Set(files.map((file) => (file.origin.kind === "bucket" ? file.origin.bucket.name : file.origin.connection.id))).size;

export function VariantD({ state }: { state: string | null }) {
    const initial = readState(state);
    const nav = useFileNav(files, initial.file);
    const file = files[nav.index];
    const view = useFileView(file, initial.sub, { thumbs: false });
    const [open, setOpen] = useState(initial.sub !== "list");
    const [full, setFull] = useState(false);
    const reduced = useReducedMotion();
    const list = useRef<HTMLDivElement>(null);
    useViewerKeys(view, open ? nav : undefined);

    // Space shows and hides the panel, up and down move, Escape puts it away: the Finder's keys.
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            const target = event.target as HTMLElement | null;
            if (target && (target.tagName === "INPUT" || target.tagName === "TEXTAREA" || target.closest("video, [role='slider']"))) return;
            if (document.querySelector('[role="dialog"], [role="menu"]')) return;
            if (event.key === " " && !event.metaKey && !target?.closest("button, [role='tab']")) {
                event.preventDefault();
                setOpen((value) => !value);
            } else if (event.key === "ArrowDown" || event.key === "ArrowUp") {
                if (open && target?.closest("[data-panel]") && view.textual) return;
                event.preventDefault();
                if (event.key === "ArrowDown") nav.next();
                else nav.prev();
            } else if (event.key === "Escape" && open && !view.find.open && !view.filterOpen) {
                setOpen(false);
                setFull(false);
            }
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [open, nav, view.textual, view.find.open, view.filterOpen]);

    useEffect(() => {
        list.current?.querySelector('[aria-selected="true"]')?.scrollIntoView({ block: "nearest" });
    }, [file.id]);

    const columns = "grid-cols-[minmax(0,2.4fr)_minmax(0,1.3fr)_minmax(0,1.1fr)_88px_120px] @max-[900px]:grid-cols-[minmax(0,2.4fr)_minmax(0,1.3fr)_80px_110px]";
    return (
        <ProductionFrame on={file.tag === "production"}>
            <div className="@container relative flex h-full flex-col">
                <header className="flex h-14 shrink-0 items-baseline gap-3 px-6 pt-4">
                    <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                        Recent files
                    </h2>
                    <span className="text-[12.5px]" style={{ color: g.mute }}>
                        {files.length} files from {stores} stores
                    </span>
                    <span className="ml-auto flex items-center gap-1.5 text-[12.5px]" style={{ color: g.mute }}>
                        <Kbd>Space</Kbd> to preview
                    </span>
                </header>
                <div className={`grid ${columns} h-9 shrink-0 items-center gap-4 px-6 text-[12px]`} style={{ color: g.mute, boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                    <span className="pl-[52px]">Name</span>
                    <span>From</span>
                    <span className="@max-[900px]:hidden">Kind</span>
                    <span className="text-right">Size</span>
                    <span>Changed</span>
                </div>
                <div ref={list} role="listbox" aria-label="Recent files" className="min-h-0 flex-1 overflow-y-auto px-3 py-1.5 [scrollbar-width:thin]">
                    {files.map((item) => {
                        const on = item.id === file.id;
                        return (
                            <div
                                key={item.id}
                                role="option"
                                aria-selected={on}
                                onClick={() => nav.setId(item.id)}
                                onDoubleClick={() => (nav.setId(item.id), setOpen(true))}
                                className={`grid ${columns} h-[52px] cursor-default items-center gap-4 rounded-[10px] px-3 transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                            >
                                <span className="flex min-w-0 items-center gap-3">
                                    <FileThumb file={item} width={40} height={30} className="rounded-[5px] shadow-[0_0_0_1px_rgba(255,255,255,0.08)]" />
                                    <span className="min-w-0">
                                        <span className="flex items-center gap-2">
                                            <span className="truncate text-[13px]" style={{ color: g.text }}>
                                                {item.origin.kind === "cell" ? `${item.origin.table}.${item.origin.column}` : item.name}
                                            </span>
                                            {item.kind === "base64-image" ? <Base64Mark /> : null}
                                        </span>
                                        <span className="block truncate text-[12px]" style={{ color: g.mute }}>
                                            {item.origin.kind === "cell" ? `${item.origin.rowLabel}, group_id ${item.origin.rowKey.slice(0, 8)}` : item.path.slice(0, item.path.lastIndexOf("/") + 1) || "the bucket's root"}
                                        </span>
                                    </span>
                                </span>
                                <span className="flex min-w-0 items-center gap-2">
                                    <TagMark tag={item.tag} size="sm" />
                                    <span className="truncate text-[12.5px]" style={{ color: g.soft }}>
                                        {item.origin.kind === "bucket" ? item.origin.bucket.name : item.origin.connection.name}
                                    </span>
                                </span>
                                <span className="truncate text-[12.5px] @max-[900px]:hidden" style={{ color: g.soft }}>
                                    {kindName[item.kind]}
                                </span>
                                <span className="text-right text-[12.5px] tabular-nums" style={{ color: g.soft }}>
                                    {fmt.bytes(item.size)}
                                </span>
                                <span className="truncate text-[12.5px] tabular-nums" style={{ color: g.soft }} title={item.headers ? fmt.utc(item.headers.modified) : undefined}>
                                    {item.headers ? fmt.local(item.headers.modified) : "In the row"}
                                </span>
                            </div>
                        );
                    })}
                </div>
                <AnimatePresence>
                    {open ? (
                        <motion.div key="shade" initial={reduced ? false : { opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.16, ease }} className="absolute inset-0 z-10" style={{ background: "rgba(14,14,13,0.5)" }} onClick={() => (setOpen(false), setFull(false))} aria-hidden />
                    ) : null}
                    {open ? (
                        <motion.section
                            key="panel"
                            data-panel
                            role="region"
                            aria-label={`Preview of ${file.name}`}
                            initial={reduced ? false : { opacity: 0, scale: 0.985 }}
                            animate={{ opacity: 1, scale: 1 }}
                            exit={{ opacity: 0, scale: 0.985 }}
                            transition={{ duration: 0.16, ease }}
                            className={`absolute z-20 flex flex-col overflow-hidden ${full ? "inset-0 rounded-[14px]" : "inset-x-[max(24px,6%)] bottom-6 top-10 mx-auto max-w-[1240px] rounded-[16px]"}`}
                            style={{ background: g.sheet, boxShadow: full ? undefined : floatShadow }}
                        >
                            <header className="flex h-12 shrink-0 items-center gap-1 pl-2 pr-2.5" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                                <IconButton label="Close (Space)" icon={X} onClick={() => (setOpen(false), setFull(false))} />
                                <IconButton label={full ? "Back to the panel" : "Open full"} icon={full ? Minimize2 : Maximize2} onClick={() => setFull(!full)} />
                                <PathLabel file={file} show="name" className="ml-1 min-w-0 shrink" />
                                {file.kind === "base64-image" ? <Base64Mark /> : null}
                                <span className="ml-1 shrink-0">
                                    <TagMark tag={file.tag} size="sm" />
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
                                <span className="mx-1 h-4 w-px" style={{ background: g.line }} aria-hidden />
                                <IconButton label="Previous file (↑)" icon={ChevronLeft} onClick={nav.prev} />
                                <span className="w-[42px] text-center text-[12px] tabular-nums" style={{ color: g.mute }}>
                                    {nav.index + 1} of {files.length}
                                </span>
                                <IconButton label="Next file (↓)" icon={ChevronRight} onClick={nav.next} />
                            </header>
                            <div className="min-h-0 flex-1">
                                <FileBody view={view} />
                            </div>
                            <footer className="flex min-h-11 shrink-0 flex-wrap items-center gap-x-4 gap-y-1.5 px-4 py-1.5" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                                <p className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: g.soft }}>
                                    {sentence(file)}
                                </p>
                                <FileActions file={file} />
                            </footer>
                        </motion.section>
                    ) : null}
                </AnimatePresence>
            </div>
        </ProductionFrame>
    );
}
