"use client";

// A: Filmstrip. The file large in the middle, the bar of 16.2 over it, and under it a strip of every file's real
// picture (the image, the video's first frame, the PDF's first page, the first lines of text) to move by sight.

import { ChevronLeft, ChevronRight } from "lucide-react";
import { useEffect, useRef } from "react";
import { IconButton, ProductionFrame, TagMark, g } from "../../kit";
import { Base64Mark, CopyButton, FileThumb, FindButton, InfoButton, ModeSwitch, MoreMenu, PathLabel, PdfPageControl, WrapButton, ZoomControl } from "./bar";
import { files, kindName, readState } from "./logic";
import { useFileNav, useFileView, useViewerKeys } from "./view";
import { FileBody } from "./viewer";

export function VariantA({ state }: { state: string | null }) {
    const initial = readState(state);
    const nav = useFileNav(files, initial.file);
    const file = files[nav.index];
    const view = useFileView(file, initial.sub, { thumbs: true });
    useViewerKeys(view, nav);
    const strip = useRef<HTMLDivElement>(null);
    useEffect(() => {
        strip.current?.querySelector('[aria-current="true"]')?.scrollIntoView({ block: "nearest", inline: "nearest" });
    }, [file.id]);
    return (
        <ProductionFrame on={file.tag === "production"}>
            <div className="@container flex h-full flex-col">
                <header className="flex h-12 shrink-0 items-center gap-1.5 pl-2.5 pr-3">
                    <PathLabel file={file} className="min-w-0 shrink" />
                    {file.kind === "base64-image" ? <Base64Mark /> : null}
                    <span className="ml-1.5 shrink-0">
                        <TagMark tag={file.tag} size="sm" />
                    </span>
                    <span className="min-w-4 flex-1" />
                    <ModeSwitch view={view} />
                    <PdfPageControl view={view} />
                    <ZoomControl view={view} />
                    <WrapButton view={view} />
                    <FindButton view={view} />
                    <CopyButton view={view} />
                    <InfoButton file={file} view={view} open={initial.sub === "info"} />
                    <MoreMenu view={view} open={initial.sub === "menu"} />
                </header>
                <div className="min-h-0 flex-1">
                    <FileBody view={view} />
                </div>
                <footer className="flex h-[96px] shrink-0 items-center gap-3 px-4" style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                    <div className="w-[132px] shrink-0 @max-[960px]:hidden">
                        <p className="truncate text-[12.5px]" style={{ color: g.text }}>
                            {kindName[file.kind]}
                        </p>
                        <p className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                            {nav.index + 1} of {files.length}
                        </p>
                    </div>
                    <IconButton label="Previous file (←)" icon={ChevronLeft} onClick={nav.prev} />
                    <div ref={strip} role="tablist" aria-label="Files" className="flex min-w-0 flex-1 items-center gap-2.5 overflow-x-auto px-1 py-3 [scrollbar-width:none]" style={{ justifyContent: "safe center" }}>
                        {files.map((item) => {
                            const on = item.id === file.id;
                            return (
                                <button
                                    key={item.id}
                                    type="button"
                                    role="tab"
                                    aria-selected={on}
                                    aria-current={on ? "true" : undefined}
                                    aria-label={`${item.name}, ${kindName[item.kind]}`}
                                    title={item.origin.kind === "cell" ? `${item.origin.table}.${item.origin.column}` : item.name}
                                    onClick={() => nav.setId(item.id)}
                                    className={`shrink-0 overflow-hidden rounded-[8px] transition-[opacity,box-shadow] duration-150 ${on ? "" : "opacity-60 hover:opacity-100"}`}
                                    style={{ boxShadow: on ? "0 0 0 2px rgba(237,236,234,0.88), 0 0 0 5px rgba(237,236,234,0.1)" : "0 0 0 1px rgba(255,255,255,0.07)" }}
                                >
                                    <FileThumb file={item} width={76} height={54} />
                                </button>
                            );
                        })}
                    </div>
                    <IconButton label="Next file (→)" icon={ChevronRight} onClick={nav.next} />
                    <div className="w-[132px] shrink-0 @max-[960px]:hidden" />
                </footer>
            </div>
        </ProductionFrame>
    );
}
