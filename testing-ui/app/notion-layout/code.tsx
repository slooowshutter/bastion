"use client";

// A file and the Changes of a workspace, in the Notion layout. The file tab is a quiet path line, then the code over
// the whole panel. Changes is the changed files as clean rows with hairlines, then the diff of the one in front as one
// calm code surface, with the name of each place as a small grey heading. The state and every action are the
// workspace's own (app/shared/ide-state.tsx): only the drawing is new.

import { Fragment, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { ArrowLeft } from "lucide-react";
import type { Change, DiffLine } from "../shared/data";
import { isEnvFile } from "../shared/env-file";
import { FileIcon } from "../shared/icons";
import { useIde } from "../shared/ide-state";
import { CodeLine, CodeView, baseName, dirName, useRowWindow, widest, type CodeChrome } from "../shared/parts";
import { EnvView, useEnvMode, type EnvMode } from "../variants/v11-env";
import { useLook } from "../variants/v11-palette";
import { Segmented, Tag, mono, n, stroke, tones } from "./notion";

// The editor colors that are not syntax colors, from the theme in front.
const chrome: CodeChrome = {
    gutter: n.faint,
    gutterActive: n.soft,
    activeLine: "color-mix(in srgb, var(--theme-text) 3.5%, transparent)",
    flash: "color-mix(in srgb, var(--theme-accent) 26%, transparent)",
    link: n.text,
    hoverBg: n.raised,
    hoverBorder: n.line,
    hoverFg: n.text,
};

// The code font and size are settings (Editor: Code font, Font size), so they come from the root's variables.
const code = `${mono} text-[length:var(--code-size)] leading-[var(--code-leading)]`;

/** "57 KB", for a binary file. */
const size = (bytes: number) => (bytes < 1024 ? `${bytes} bytes` : bytes < 1024 * 1024 ? `${Math.round(bytes / 1024)} KB` : `${(bytes / 1024 / 1024).toFixed(1)} MB`);

/** Lines added and removed, in quiet green and red. A side with nothing stays grey, so only what moved has a color. */
function Counts({ added, removed }: { added: number; removed: number }) {
    return (
        <span className="shrink-0 whitespace-nowrap text-[13px] tabular-nums">
            <span style={{ color: added ? tones.green.dot : n.faint }}>+{added.toLocaleString("en-US")}</span>
            <span className="ml-1.5" style={{ color: removed ? tones.red.dot : n.faint }}>
                {"−"}
                {removed.toLocaleString("en-US")}
            </span>
        </span>
    );
}

/** What a panel says when it has nothing to show. */
function Quiet({ title, detail }: { title: string; detail: string }) {
    return (
        <div className="px-5 pt-4">
            <p className="text-[14px]" style={{ color: n.text }}>
                {title}
            </p>
            <p className="mt-1 text-[13.5px] leading-[1.5]" style={{ color: n.soft }}>
                {detail}
            </p>
        </div>
    );
}

// A file ----------------------------------------------------------------------------------------------------------------

export function NotionFilePanel({ params }: { params: { id?: string }; fallback: ReactNode }) {
    const { canGoBack, goBack, changes, files } = useIde();
    const look = useLook();
    const path = params.id ?? "";
    const parts = path.split("/");
    const change = changes.find((item) => item.path === path);
    const binary = change?.bytes;
    // An env file opens organized, with Raw beside it (v11-env.tsx).
    const env = isEnvFile(path) && binary === undefined;
    const envMode = useEnvMode();
    // A file the branch removed is in no tree and has no text left to show.
    const gone = change?.isDeleted && files[path] === undefined;
    return (
        <div className="@container flex h-full flex-col">
            {/* The back arrow sits over the line numbers, so the path starts where the code does (58 px in). */}
            <div className="flex h-10 shrink-0 items-center gap-2.5 pl-5 pr-3 text-[13px]">
                <button
                    type="button"
                    aria-label="Go back to the previous place"
                    title="Go back to the previous place"
                    disabled={!canGoBack}
                    onClick={goBack}
                    className="flex size-7 shrink-0 items-center justify-center rounded-[6px] transition-colors duration-100 hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)] disabled:pointer-events-none disabled:opacity-35"
                    style={{ color: n.soft }}
                >
                    <ArrowLeft size={15} strokeWidth={stroke} />
                </button>
                <span className="flex min-w-0 flex-1 items-center" title={path}>
                    <span className="min-w-0 truncate" style={{ color: n.soft }}>
                        {parts.slice(0, -1).map((part, index) => (
                            <Fragment key={index}>
                                {part}
                                <span className="mx-1.5" style={{ color: n.faint }}>
                                    /
                                </span>
                            </Fragment>
                        ))}
                    </span>
                    <span className="flex shrink-0 items-center gap-1.5" style={{ color: n.text }}>
                        <FileIcon path={path} size={15} />
                        {parts[parts.length - 1]}
                    </span>
                    {change && binary === undefined && change.diff.length ? (
                        <span className="ml-3 hidden @[520px]:inline">
                            <Counts added={change.added} removed={change.removed} />
                        </span>
                    ) : null}
                </span>
                {env ? (
                    <Segmented<EnvMode>
                        label="Show the file"
                        options={[
                            { id: "organized", label: "Organized" },
                            { id: "raw", label: "Raw" },
                        ]}
                        value={envMode.mode}
                        onChange={envMode.choose}
                    />
                ) : look.hint && binary === undefined && !gone ? (
                    <span className="hidden shrink-0 pl-4 text-[12.5px] @[720px]:block" style={{ color: n.faint }}>
                        Hold {"⌘"} and click a name to open its definition
                    </span>
                ) : null}
            </div>
            {binary !== undefined ? (
                <Quiet title={`A binary file, ${size(binary)}`} detail="There are no lines to show." />
            ) : gone ? (
                <Quiet title="Deleted on this branch" detail="Its last lines are in Changes, in red." />
            ) : env && envMode.mode === "organized" ? (
                <EnvView path={path} onRaw={() => envMode.show("raw")} />
            ) : (
                <div className="min-h-0 flex-1 overflow-auto [scrollbar-width:thin]">
                    <CodeView path={path} syntax={look.syntax} chrome={chrome} className={code} gutterWidth={58} padTop={4} />
                </div>
            )}
        </div>
    );
}

// Changes ---------------------------------------------------------------------------------------------------------------

export function NotionChangesPanel(_: { fallback: ReactNode }) {
    const { changes, selectedChange, setSelectedChange } = useIde();
    const change = changes.find((item) => item.path === selectedChange) ?? changes[0];
    const listRef = useRef<HTMLDivElement>(null);
    const [overflows, setOverflows] = useState(false);
    // A long list scrolls on its own and keeps the diff in view; the file picked elsewhere (a chat link) is scrolled to.
    useLayoutEffect(() => {
        const list = listRef.current;
        if (!list) return;
        setOverflows(list.scrollHeight > list.clientHeight);
        list.querySelector('[aria-current="true"]')?.scrollIntoView({ block: "nearest" });
    }, [change?.path, changes.length]);
    if (!change) return <Quiet title="No changes yet" detail="The agent has not edited a file on this branch." />;
    // A diff with lines draws its own top edge, so a scrolled list only draws one over a note.
    const surface = change.bytes === undefined && change.diff.length > 0;
    // The onboarding tour reads this shape: the list first, the diff second.
    return (
        <div className="flex h-full flex-col">
            <div ref={listRef} className="max-h-[40%] shrink-0 overflow-y-auto px-2 pb-2 pt-1.5 [scrollbar-width:thin]" style={{ boxShadow: overflows && !surface ? `inset 0 -1px 0 ${n.line}` : undefined }}>
                <ul>
                    {changes.map((item, index) => (
                        <ChangeRow key={item.path} item={item} selected={item.path === change.path} last={index === changes.length - 1} onSelect={() => setSelectedChange(item.path)} />
                    ))}
                </ul>
            </div>
            <Diff key={change.path} change={change} />
        </div>
    );
}

function ChangeRow({ item, selected, last, onSelect }: { item: Change; selected: boolean; last: boolean; onSelect: () => void }) {
    // A file moved in its folder says its old name; moved to another folder, its old folder.
    const from = item.oldPath ? (dirName(item.oldPath) === dirName(item.path) ? baseName(item.oldPath) : dirName(item.oldPath)) : null;
    const binary = item.bytes !== undefined;
    const moved = Boolean(item.oldPath) && !item.diff.length;
    return (
        <li style={{ boxShadow: last ? undefined : `inset 0 -1px 0 ${n.line}` }}>
            <button
                type="button"
                onClick={onSelect}
                aria-current={selected ? "true" : undefined}
                title={item.oldPath ? `${item.path}, moved from ${item.oldPath}` : item.isDeleted ? `${item.path}, deleted` : item.path}
                className={`flex h-10 w-full items-center gap-2.5 rounded-[6px] px-2.5 text-left text-[14px] transition-colors duration-100 focus-visible:outline-offset-[-2px] ${selected ? "bg-[var(--theme-press)]" : "hover:bg-[var(--theme-tint)]"}`}
            >
                <span className={item.isDeleted ? "opacity-50" : undefined}>
                    <FileIcon path={item.path} size={16} />
                </span>
                <span className={`min-w-0 shrink truncate font-medium ${item.isDeleted ? "line-through decoration-1" : ""}`} style={{ color: item.isDeleted ? n.soft : n.text }}>
                    {baseName(item.path)}
                </span>
                <span className="min-w-0 flex-[1_1_0] truncate text-[13px]" style={{ color: n.soft }}>
                    {from ? `from ${from}` : dirName(item.path)}
                </span>
                {binary || moved ? <Tag>{binary ? "Binary" : "Moved"}</Tag> : <Counts added={item.added} removed={item.removed} />}
            </button>
        </li>
    );
}

/**
 * The place a hunk is in, from git's line after the "@@": its kind and name (`function scoreFight`, `type Standing`),
 * or, when that line names nothing (an import, a call, a Markdown heading), the line itself.
 */
type Place = { kind?: string; name: string; code?: boolean };
function placeOf(text: string): Place | null {
    const line = text.replace(/^@@.*?@@\s*/, "").trim();
    if (!line) return null;
    const named = line.match(/\b(function|class|interface|type|enum|struct|trait|impl|fn|def|func|mod|extension|protocol|actor|message|service|const|let|var)\s+([A-Za-z_$][\w$]*)/);
    if (named) return { kind: named[1], name: named[2] };
    const name = line.replace(/[\s{(=:;]+$/, "");
    // A line of code keeps the code font; a heading or a sentence (Markdown, a card) reads in the interface font.
    return { name, code: /[(){};=<>[\]]/.test(name) || /^(import|from|use|require|export|package|#include)\b/.test(name) };
}

/** A diff as rows of one height, so only the rows in view are drawn: a hunk opens with a blank row (but the first) and the name of its place. */
type DiffRow = { kind: "gap" } | { kind: "place"; place: Place } | DiffLine;

const fadeRight = "linear-gradient(to right, #000 calc(100% - 40px), transparent)";

function Diff({ change }: { change: Change }) {
    const { openFile } = useIde();
    const look = useLook();
    const diffRows = useMemo(
        () =>
            change.diff.flatMap((line, index): DiffRow[] => {
                if (line.kind !== "hunk") return [line];
                // The raw "@@ -6,10 +6,14 @@" says nothing to a reader. The name of the place does.
                const place = { kind: "place" as const, place: placeOf(line.text) ?? { name: `From line ${change.diff[index + 1]?.newLine ?? 1}` } };
                return index === 0 ? [place] : [{ kind: "gap" }, place];
            }),
        [change],
    );
    const width = useMemo(() => widest(change.diff.map((line) => line.text)), [change]);
    const rows = useRowWindow(diffRows.length);

    if (change.bytes !== undefined) return <Quiet title={`A binary file, ${size(change.bytes)}`} detail="There are no lines to show." />;
    if (!change.diff.length) return <Quiet title={change.oldPath ? `Moved from ${change.oldPath}` : "Nothing changed inside"} detail={change.oldPath ? "Nothing changed inside." : "The file is the same on both sides."} />;
    // A new file, a moved one or a deleted one says so above its lines.
    const state = change.isDeleted ? <Tag tone="red">Deleted</Tag> : change.oldPath ? <Tag>Moved</Tag> : change.isNew ? <Tag tone="green">New</Tag> : null;
    return (
        <div className="min-h-0 flex-1" style={{ background: "color-mix(in srgb, var(--theme-text) 2.5%, transparent)", boxShadow: `inset 0 1px 0 ${n.line}` }}>
            <div className={`h-full overflow-auto ${code} [scrollbar-width:none]`} style={{ maskImage: fadeRight, WebkitMaskImage: fadeRight }}>
                {state ? (
                    <p className="flex items-center gap-2 whitespace-nowrap pl-4 pt-3 font-sans text-[13px]" style={{ color: n.soft }}>
                        {state}
                        {change.isDeleted ? "on this branch" : change.oldPath ? `from ${change.oldPath}` : "on this branch"}
                    </p>
                ) : null}
                <div ref={rows.ref} className="min-w-max" style={{ paddingTop: rows.top + 10, paddingBottom: rows.bottom + 32, minWidth: `calc(118px + ${width}ch)` }}>
                    {diffRows.slice(rows.start, rows.end).map((line, offset) => {
                        const index = rows.start + offset;
                        if (line.kind === "gap") return <div key={index} data-row aria-hidden className="h-[var(--code-leading)]" />;
                        if (line.kind === "place" || line.kind === "hunk") {
                            const place: Place = line.kind === "place" ? line.place : { name: line.text, code: true };
                            return (
                                <div key={index} data-row className={`flex h-[var(--code-leading)] items-center gap-1.5 whitespace-pre pl-4 pr-10 ${place.code ? "" : "font-sans text-[12.5px]"}`}>
                                    {place.kind ? <span style={{ color: n.faint }}>{place.kind}</span> : null}
                                    <span className={place.code ? "" : "font-medium"} style={{ color: n.soft }}>
                                        {place.name}
                                    </span>
                                </div>
                            );
                        }
                        const tone = line.kind === "add" ? tones.green : line.kind === "del" ? tones.red : null;
                        const body = (
                            <>
                                <span className="w-[46px] shrink-0 select-none text-right tabular-nums" style={{ color: tone ? tone.dot : n.faint, opacity: tone ? 0.65 : 1 }}>
                                    {line.newLine ?? line.oldLine}
                                </span>
                                <span className="w-7 shrink-0 select-none text-center" style={{ color: tone?.dot }}>
                                    {line.kind === "add" ? "+" : line.kind === "del" ? "−" : ""}
                                </span>
                                <span className="pr-12">
                                    <CodeLine text={line.text} path={change.path} syntax={look.syntax} />
                                </span>
                            </>
                        );
                        const background = tone?.wash;
                        // A deleted file is in no tree, so its lines open nothing.
                        if (change.isDeleted) {
                            return (
                                <div key={index} data-row className="flex h-[var(--code-leading)] w-full whitespace-pre" style={{ background }}>
                                    {body}
                                </div>
                            );
                        }
                        return (
                            <button
                                key={index}
                                type="button"
                                data-row
                                onClick={() => openFile(change.path, line.newLine)}
                                title={line.newLine ? `Open at line ${line.newLine}` : "Open the file"}
                                className="flex h-[var(--code-leading)] w-full whitespace-pre text-left transition-shadow duration-100 hover:shadow-[inset_0_0_0_999px_var(--theme-tint)] focus-visible:outline-offset-[-2px]"
                                style={{ background }}
                            >
                                {body}
                            </button>
                        );
                    })}
                </div>
            </div>
        </div>
    );
}
