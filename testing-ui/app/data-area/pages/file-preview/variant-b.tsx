"use client";

// B: Desk. Everything at once, for work: the files by the store they came from on the left, the bar always shown,
// a dense grid, and every header of the object at the right. Nothing waits for a hover.

import { Facts, ProductionFrame, TagMark, fmt, g } from "../../kit";
import { Base64Mark, CopyButton, FileActions, FindButton, InfoButton, KindIcon, ModeSwitch, MoreMenu, PathLabel, PdfPageControl, WrapButton, ZoomControl, factRows } from "./bar";
import { filesByOrigin, groupedOrder, kindName, middle, readState } from "./logic";
import { useFileNav, useFileView, useViewerKeys } from "./view";
import { FileBody } from "./viewer";

const groups = filesByOrigin();

export function VariantB({ state }: { state: string | null }) {
    const initial = readState(state);
    const nav = useFileNav(groupedOrder, initial.file);
    const file = groupedOrder[nav.index];
    const view = useFileView(file, initial.sub, { thumbs: true });
    useViewerKeys(view, nav);
    return (
        <ProductionFrame on={file.tag === "production"}>
            <div className="@container flex h-full">
                <nav
                    aria-label="Files"
                    data-own-arrows
                    onKeyDown={(event) => {
                        if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
                        event.preventDefault();
                        const next = groupedOrder[(nav.index + (event.key === "ArrowDown" ? 1 : -1) + groupedOrder.length) % groupedOrder.length];
                        nav.setId(next.id);
                        requestAnimationFrame(() => event.currentTarget.querySelector<HTMLElement>(`[data-file="${next.id}"]`)?.focus());
                    }}
                    className="w-[276px] shrink-0 overflow-y-auto @max-[900px]:w-[216px] px-2 pb-4 pt-2 [scrollbar-width:thin]"
                    style={{ boxShadow: `inset -1px 0 0 ${g.line}` }}
                >
                    {groups.map((group) => (
                        <section key={group.key} className="mb-2">
                            <div className="flex items-center gap-2 px-2.5 pb-1 pt-2.5">
                                <span className="min-w-0 flex-1 truncate text-[12.5px] font-medium" style={{ color: g.soft }} title={group.detail}>
                                    {group.label}
                                </span>
                                <TagMark tag={group.tag} size="sm" />
                            </div>
                            {group.files.map((item) => {
                                const on = item.id === file.id;
                                return (
                                    <button
                                        key={item.id}
                                        type="button"
                                        data-file={item.id}
                                        aria-current={on ? "true" : undefined}
                                        onClick={() => nav.setId(item.id)}
                                        className={`flex h-8 w-full items-center gap-2 rounded-lg px-2.5 text-left text-[13px] transition-colors duration-150 ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                                    >
                                        <KindIcon file={item} size={14} />
                                        <span className="min-w-0 flex-1 truncate" style={{ color: on ? g.text : g.soft }}>
                                            {item.origin.kind === "cell" ? `${item.origin.rowLabel}, group_id ${item.origin.rowKey.slice(0, 8)}` : middle(item.name, 27)}
                                        </span>
                                        <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                            {fmt.bytes(item.size)}
                                        </span>
                                    </button>
                                );
                            })}
                        </section>
                    ))}
                </nav>
                <main className="flex min-w-0 flex-1 flex-col">
                    <header className="flex h-11 shrink-0 items-center gap-1 pl-2 pr-2.5" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                        <PathLabel file={file} className="min-w-0 shrink" />
                        {file.kind === "base64-image" ? <Base64Mark /> : null}
                        <span className="min-w-4 flex-1" />
                        <ModeSwitch view={view} />
                        <PdfPageControl view={view} />
                        <ZoomControl view={view} />
                        <WrapButton view={view} />
                        <FindButton view={view} />
                        <CopyButton view={view} />
                        <span className="@min-[1120px]:hidden">
                            <InfoButton file={file} view={view} open={initial.sub === "info"} />
                        </span>
                        <MoreMenu view={view} open={initial.sub === "menu"} />
                    </header>
                    <div className="min-h-0 flex-1">
                        <FileBody view={view} density="dense" />
                    </div>
                </main>
                <aside aria-label="Headers" className="hidden w-[300px] shrink-0 overflow-y-auto px-5 pb-5 pt-4 [scrollbar-width:thin] @min-[1120px]:block" style={{ boxShadow: `inset 1px 0 0 ${g.line}` }}>
                    <p className="text-[14px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                        {file.origin.kind === "cell" ? "The cell" : "Headers"}
                    </p>
                    <p className="mb-4 mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                        {kindName[file.kind]}
                    </p>
                    <Facts rows={factRows(file, view)} labelWidth={78} />
                    <FileActions file={file} className="mt-5" />
                </aside>
            </div>
        </ProductionFrame>
    );
}
