"use client";

// E: Stage. The file alone, edge to edge, on a stage a step darker than the page. Its name and its store stay in the
// corner; the bar and the arrows come up when the pointer or the keyboard is on the page, as in Quick Look full
// screen. A row of dots says where you are among the files, and each dot takes you there.

import { ChevronLeft, ChevronRight } from "lucide-react";
import { ProductionFrame, TagMark, g } from "../../kit";
import { Base64Mark, CopyButton, FindButton, InfoButton, KindIcon, ModeSwitch, MoreMenu, PathLabel, PdfPageControl, WrapButton, ZoomControl } from "./bar";
import { files, kindName, readState } from "./logic";
import { useFileNav, useFileView, useViewerKeys } from "./view";
import { FileBody, stageTone } from "./viewer";

export function VariantE({ state }: { state: string | null }) {
    const initial = readState(state);
    const nav = useFileNav(files, initial.file);
    const file = files[nav.index];
    const view = useFileView(file, initial.sub, { thumbs: false });
    useViewerKeys(view, nav);
    const visual = file.kind === "image" || file.kind === "video" || file.kind === "pdf" || (file.kind === "base64-image" && view.mode === "preview");
    const ground = visual ? stageTone : g.sheet;
    // A state asked by a screenshot keeps the controls in view, as a hover would.
    const pinned = initial.sub !== null;
    const reveal = pinned ? "opacity-100" : "opacity-0 group-hover/stage:opacity-100 group-focus-within/stage:opacity-100";
    const arrow = `absolute top-1/2 z-30 flex size-10 -translate-y-1/2 items-center justify-center rounded-full backdrop-blur-md transition-[opacity,background-color] duration-150 hover:bg-[rgba(48,48,46,0.9)] ${reveal}`;
    return (
        <ProductionFrame on={file.tag === "production"}>
            <div className="group/stage relative flex h-full flex-col" style={{ background: ground }}>
                <header className="relative z-30 flex h-12 shrink-0 items-center gap-1 pl-2.5 pr-3">
                    <PathLabel file={file} show="name" className="min-w-0 shrink" />
                    {file.kind === "base64-image" ? <Base64Mark /> : null}
                    <span className="ml-1.5 shrink-0">
                        <TagMark tag={file.tag} size="sm" />
                    </span>
                    <span className="min-w-4 flex-1" />
                    <div className={`flex shrink-0 items-center gap-1 transition-opacity duration-150 ${reveal}`}>
                        <ModeSwitch view={view} />
                        <PdfPageControl view={view} />
                        <ZoomControl view={view} />
                        <WrapButton view={view} />
                        <FindButton view={view} />
                        <CopyButton view={view} label={false} />
                        <InfoButton file={file} view={view} open={initial.sub === "info"} />
                        <MoreMenu view={view} open={initial.sub === "menu"} />
                    </div>
                </header>
                <div className="relative min-h-0 flex-1">
                    <FileBody view={view} surface={ground} />
                    <button type="button" aria-label="Previous file (←)" onClick={nav.prev} className={`${arrow} left-4`} style={{ background: "rgba(36,36,34,0.82)", color: g.text, boxShadow: "0 0 0 1px rgba(255,255,255,0.07)" }}>
                        <ChevronLeft size={18} strokeWidth={1.6} />
                    </button>
                    <button type="button" aria-label="Next file (→)" onClick={nav.next} className={`${arrow} right-4`} style={{ background: "rgba(36,36,34,0.82)", color: g.text, boxShadow: "0 0 0 1px rgba(255,255,255,0.07)" }}>
                        <ChevronRight size={18} strokeWidth={1.6} />
                    </button>
                </div>
                <footer className="flex h-11 shrink-0 items-center justify-center gap-3">
                    <nav aria-label="Files" className="flex items-center gap-1">
                        {files.map((item, index) => {
                            const on = index === nav.index;
                            return (
                                <button key={item.id} type="button" aria-label={`${item.name}, ${kindName[item.kind]}`} aria-current={on || undefined} title={item.origin.kind === "cell" ? `${item.origin.table}.${item.origin.column}` : item.name} onClick={() => nav.setId(item.id)} className="group/dot flex h-6 items-center justify-center px-[3px]">
                                    <span className="block h-[6px] rounded-full transition-[width,background-color] duration-200" style={{ width: on ? 18 : 6, background: on ? g.text : "rgba(255,255,255,0.22)" }} />
                                </button>
                            );
                        })}
                    </nav>
                    <span className={`flex items-center gap-1.5 text-[12px] transition-opacity duration-150 ${reveal}`} style={{ color: g.mute }}>
                        <KindIcon file={file} size={13} />
                        {kindName[file.kind]}
                    </span>
                </footer>
            </div>
        </ProductionFrame>
    );
}
