"use client";

// Files, Checks, Search and the terminals of a workspace, in the Notion layout. The branch reads as Notion's page tree,
// the checks as to-dos, the search as a quiet field over results that fold by file, and a terminal as one calm code
// surface that fills its panel. The state and every action are the workspace's own (app/shared/ide-state.tsx): only
// the drawing is new.

import { Fragment, useEffect, useRef, useState, type ReactNode } from "react";
import { Minus, Search, X } from "lucide-react";
import type { Check, GitMark, TermLine, TreeNode } from "../shared/data";
import { useIde } from "../shared/ide-state";
import { FileIcon, FolderIcon } from "../shared/icons";
import { MatchText, baseName, dirName, useSearchInputFocus } from "../shared/parts";
import { useLook } from "../variants/v11-palette";
import { Caret, Fold, Spinner, mono, n, stroke, tones } from "./notion";

// The fold triangle's slot. A file leaves it empty, so its icon lines up with the folder icons beside it.
const caretSlot = 20;
const indent = 16;
const row = "flex h-[30px] w-full items-center gap-1.5 rounded-[6px] pr-2.5 text-left text-[14px] transition-colors duration-100";

/** A quiet dot on a file the branch touched: grey when it changed, green when it is new. */
const markLook: Record<GitMark, { label: string; color: string }> = {
    M: { label: "Changed", color: n.soft },
    A: { label: "New", color: tones.green.dot },
    U: { label: "New, not added yet", color: tones.green.dot },
};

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

// Files -----------------------------------------------------------------------------------------------------------------

function Tree({ nodes, depth }: { nodes: TreeNode[]; depth: number }) {
    const { expanded, toggleFolder, openFile, activeFile } = useIde();
    return (
        <>
            {nodes.map((node) => {
                if (node.kind === "file") {
                    const active = node.path === activeFile;
                    const mark = node.mark ? markLook[node.mark] : null;
                    return (
                        <button
                            key={node.path}
                            type="button"
                            onClick={() => openFile(node.path)}
                            aria-current={active ? "true" : undefined}
                            title={node.path}
                            className={`${row} ${active ? "bg-[var(--theme-press)]" : "hover:bg-[var(--theme-tint)]"}`}
                            style={{ paddingLeft: 6 + caretSlot + 6 + depth * indent, color: n.text }}
                        >
                            <FileIcon path={node.path} size={16} />
                            <span className="ml-0.5 truncate">{node.name}</span>
                            {mark ? <span role="img" aria-label={mark.label} title={mark.label} className="ml-auto size-[6px] shrink-0 rounded-full" style={{ background: mark.color }} /> : null}
                        </button>
                    );
                }
                // A folder that holds only one folder shares its row with it, so a deep path reads as one line.
                const chain = [node];
                let last = node;
                while (expanded.has(last.path) && last.children?.length === 1 && last.children[0].kind === "dir") {
                    last = last.children[0];
                    chain.push(last);
                }
                const open = expanded.has(last.path);
                const target = last.path;
                return (
                    <div key={node.path}>
                        <button type="button" onClick={() => toggleFolder(target)} aria-expanded={open} title={target} className={`${row} hover:bg-[var(--theme-tint)]`} style={{ paddingLeft: 6 + depth * indent, color: n.text }}>
                            <Caret open={open} />
                            <FolderIcon path={last.path} open={open} size={16} />
                            <span className="ml-0.5 truncate">
                                {chain.map((item, index) => (
                                    <Fragment key={item.path}>
                                        {index > 0 ? <span style={{ color: n.faint }}> / </span> : null}
                                        {item.name}
                                    </Fragment>
                                ))}
                            </span>
                        </button>
                        {open && last.children ? <Tree nodes={last.children} depth={depth + 1} /> : null}
                    </div>
                );
            })}
        </>
    );
}

export function NotionFilesPanel(_: { fallback: ReactNode }) {
    const { fileTree } = useIde();
    return (
        <div className="h-full overflow-y-auto px-2 pb-6 pt-2 [scrollbar-width:thin]">
            <Tree nodes={fileTree} depth={0} />
        </div>
    );
}

// Checks ----------------------------------------------------------------------------------------------------------------

/** A check as a to-do: ticked when it passed, red when it failed, turning while it runs, a dash when it was skipped. */
function CheckBox({ state }: { state: Check["state"] }) {
    if (state === "running") return <Spinner size={14} label="Running" />;
    if (state === "passed")
        return (
            <span role="img" aria-label="Passed" className="flex size-4 shrink-0 items-center justify-center rounded-[3px]" style={{ background: n.accent }}>
                <svg viewBox="0 0 12 12" width="10" height="10" aria-hidden>
                    <path d="M2.5 6.2 5 8.5 9.5 3.5" fill="none" stroke="var(--theme-window)" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" />
                </svg>
            </span>
        );
    if (state === "failed")
        return (
            <span role="img" aria-label="Failed" className="flex size-4 shrink-0 items-center justify-center rounded-[3px]" style={{ background: tones.red.dot }}>
                <X size={11} strokeWidth={3} color="#fff" aria-hidden />
            </span>
        );
    return (
        <span role="img" aria-label="Skipped" className="flex size-4 shrink-0 items-center justify-center rounded-[3px]" style={{ boxShadow: `inset 0 0 0 1.5px ${n.faint}` }}>
            <Minus size={11} strokeWidth={2.5} style={{ color: n.soft }} aria-hidden />
        </span>
    );
}

export function NotionChecksPanel(_: { fallback: ReactNode }) {
    const { checks } = useIde();
    if (!checks.length) return <Quiet title="No checks yet" detail="They run on GitHub once the branch has a pull request." />;
    return (
        <ul className="h-full overflow-y-auto px-2 pb-6 pt-2 [scrollbar-width:thin]">
            {checks.map((check) => {
                // What is still open (running, failed) keeps the text color; a done or skipped check steps back, as a ticked to-do does.
                const settled = check.state === "passed" || check.state === "skipped";
                return (
                    <li key={check.name} className="flex items-baseline gap-2.5 px-2.5 py-[7px] text-[14px] leading-5">
                        <span className="flex size-5 shrink-0 items-center justify-center self-center">
                            <CheckBox state={check.state} />
                        </span>
                        <span className="min-w-0 truncate" style={{ color: settled ? n.soft : n.text }}>
                            {check.name}
                        </span>
                        <span className="ml-auto shrink-0 whitespace-nowrap pl-3 text-[13px] tabular-nums" style={{ color: check.state === "failed" ? tones.red.dot : check.state === "running" ? n.soft : n.faint }}>
                            {check.state === "skipped" ? "Skipped" : check.state === "running" ? `Running, ${check.duration}` : check.duration}
                        </span>
                    </li>
                );
            })}
        </ul>
    );
}

// Search ----------------------------------------------------------------------------------------------------------------

const plural = (count: number, word: string) => `${count.toLocaleString("en-US")} ${word}${count === 1 ? "" : "s"}`;

export function NotionSearchPanel(_: { fallback: ReactNode }) {
    const { query, setQuery, results, resultCount, openFile, activeFile, flash, searchFocusKey } = useIde();
    const inputRef = useSearchInputFocus();
    const [folded, setFolded] = useState<Set<string>>(() => new Set());
    // ponytail: the first 500 matching lines, as a list to read, not to scroll through; window the rows if 500 is ever too few.
    let room = 500;
    const shown = results.flatMap((file) => {
        if (room <= 0) return [];
        const matches = file.matches.slice(0, room);
        room -= matches.length;
        return [{ ...file, matches }];
    });
    const hidden = results.reduce((sum, file) => sum + file.matches.length, 0) - shown.reduce((sum, file) => sum + file.matches.length, 0);
    // The search tab is for typing, so it takes the keyboard when it comes forward. The dock brings the tab forward only
    // after this runs, and a hidden input cannot take focus, so it waits one frame; cmd-shift-F also selects the query.
    useEffect(() => {
        const frame = requestAnimationFrame(() => {
            inputRef.current?.focus();
            if (searchFocusKey > 0) inputRef.current?.select();
        });
        return () => cancelAnimationFrame(frame);
    }, [inputRef, searchFocusKey]);
    const fold = (path: string) =>
        setFolded((old) => {
            const next = new Set(old);
            if (next.has(path)) next.delete(path);
            else next.add(path);
            return next;
        });
    return (
        <div className="flex h-full flex-col">
            <div className="shrink-0 px-3 pb-1.5 pt-2.5">
                <label
                    className="flex h-8 items-center gap-2 rounded-[6px] pl-2.5 pr-1 transition-shadow duration-100 focus-within:shadow-[inset_0_0_0_1px_color-mix(in_srgb,var(--theme-accent)_70%,transparent),0_0_0_2px_color-mix(in_srgb,var(--theme-accent)_25%,transparent)]"
                    style={{ background: n.tint }}
                >
                    <Search size={15} strokeWidth={stroke} className="shrink-0" style={{ color: n.soft }} aria-hidden />
                    <input
                        ref={inputRef}
                        value={query}
                        onChange={(event) => setQuery(event.target.value)}
                        onKeyDown={(event) => {
                            if (event.key === "Escape" && query) {
                                event.stopPropagation();
                                setQuery("");
                            }
                        }}
                        placeholder="Search in all files"
                        aria-label="Search in all files"
                        className="min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[var(--theme-faint)]"
                        style={{ color: n.text }}
                    />
                    {query ? (
                        <button
                            type="button"
                            aria-label="Clear the search"
                            title="Clear the search"
                            onClick={() => {
                                setQuery("");
                                inputRef.current?.focus();
                            }}
                            className="flex size-6 shrink-0 items-center justify-center rounded-[4px] transition-colors duration-100 hover:bg-[var(--theme-press)]"
                            style={{ color: n.soft }}
                        >
                            <X size={13} strokeWidth={2} />
                        </button>
                    ) : null}
                </label>
                <p className="mt-2 px-1 text-[13px]" style={{ color: n.soft }}>
                    {results.length ? `${plural(resultCount, "result")} in ${plural(results.length, "file")}` : query.trim().length < 2 ? "Type two letters or more." : "Nothing found."}
                </p>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto px-2 pb-6 [scrollbar-width:thin]">
                {shown.map((file) => {
                    const open = !folded.has(file.path);
                    const digits = String(file.matches.at(-1)?.line ?? 1).length;
                    return (
                        <section key={file.path} className="mt-1.5 first:mt-0.5">
                            <button type="button" onClick={() => fold(file.path)} aria-expanded={open} title={file.path} className="flex h-[30px] w-full items-center gap-1.5 rounded-[6px] pl-1.5 pr-2.5 text-left text-[14px] transition-colors duration-100 hover:bg-[var(--theme-tint)]">
                                <Caret open={open} />
                                <FileIcon path={file.path} size={16} />
                                <span className="ml-0.5 shrink-0 font-medium" style={{ color: n.text }}>
                                    {baseName(file.path)}
                                </span>
                                <span className="min-w-0 truncate text-[13px]" style={{ color: n.faint }}>
                                    {dirName(file.path)}
                                </span>
                                <span className="ml-auto shrink-0 pl-2 text-[13px] tabular-nums" style={{ color: n.faint }}>
                                    {file.matches.length}
                                </span>
                            </button>
                            <Fold open={open}>
                                <div className="pb-1">
                                    {file.matches.map((match) => {
                                        const current = activeFile === file.path && flash?.path === file.path && flash.line === match.line;
                                        return (
                                            <button
                                                key={match.line}
                                                type="button"
                                                onClick={() => openFile(file.path, match.line)}
                                                aria-current={current ? "true" : undefined}
                                                title={`Open ${baseName(file.path)} at line ${match.line}`}
                                                className={`flex h-7 w-full items-center gap-2.5 rounded-[6px] pr-2.5 text-left transition-colors duration-100 ${current ? "bg-[var(--theme-press)]" : "hover:bg-[var(--theme-tint)]"}`}
                                                style={{ paddingLeft: 6 + caretSlot + 6 }}
                                            >
                                                <span className={`min-w-4 shrink-0 text-right ${mono} text-[12px] tabular-nums`} style={{ color: n.faint, width: `${digits}ch` }}>
                                                    {match.line}
                                                </span>
                                                <span className={`truncate ${mono} text-[12.5px]`} style={{ color: n.soft }}>
                                                    <MatchText text={match.text} ranges={match.ranges} markClassName="rounded-[3px] bg-[color-mix(in_srgb,var(--theme-accent)_26%,transparent)] px-px text-[var(--theme-text)]" />
                                                </span>
                                            </button>
                                        );
                                    })}
                                </div>
                            </Fold>
                        </section>
                    );
                })}
                {hidden ? (
                    <p className="px-2.5 pt-4 text-[13px]" style={{ color: n.soft }}>
                        {hidden.toLocaleString("en-US")} more lines match. Type more to narrow the search.
                    </p>
                ) : null}
            </div>
        </div>
    );
}

// A terminal ------------------------------------------------------------------------------------------------------------

const termColor: Record<TermLine["kind"], string> = { prompt: n.text, out: n.soft, ok: n.soft, err: tones.red.dot, dim: n.faint, head: n.text };
const fadeTop = "linear-gradient(to bottom, transparent, #000 14px)";

export function NotionTerminalPanel({ params }: { params: { id?: string }; fallback: ReactNode }) {
    const { terminals, terminalCwd } = useIde();
    const terminal = terminals.find((item) => item.id === params.id);
    const ref = useRef<HTMLDivElement>(null);
    // Whether the view sits on the last line. Scrolling up to read lets go of it; scrolling back down holds it again.
    const atEnd = useRef(true);
    const look = useLook();
    // A terminal shows its last line, where the caret is. A tab behind another has no size yet, so it scrolls again
    // when it comes forward or its panel is resized.
    useEffect(() => {
        const element = ref.current;
        if (!element) return;
        atEnd.current = true;
        element.scrollTop = element.scrollHeight;
        const observer = new ResizeObserver(() => {
            if (atEnd.current) element.scrollTop = element.scrollHeight;
        });
        observer.observe(element);
        return () => observer.disconnect();
    }, [terminal?.id]);
    useEffect(() => {
        const element = ref.current;
        if (element && atEnd.current) element.scrollTop = element.scrollHeight;
    }, [terminal?.lines.length, terminal?.running]);
    if (!terminal) return null;
    // The caret follows Terminal: Cursor and Blinking cursor, and scales with the font.
    const shape = look.cursor === "bar" ? "h-[1.15em] w-[2px] translate-y-[0.22em]" : look.cursor === "underline" ? "h-[2px] w-[0.6em]" : "h-[1.15em] w-[0.6em] translate-y-[0.22em]";
    const caret = <span className={`${look.blink ? "ide-caret " : ""}inline-block rounded-[1px] ${shape}`} style={{ background: n.soft }} />;
    const prompt = (
        <>
            <span style={{ color: n.soft }}>{terminalCwd}</span>
            <span style={{ color: n.faint }}> {"❯"} </span>
        </>
    );
    return (
        <div
            ref={ref}
            onScroll={(event) => {
                const element = event.currentTarget;
                // A hidden tab has no height: it says nothing about where the reader is.
                if (element.clientHeight) atEnd.current = element.scrollHeight - element.scrollTop - element.clientHeight < 8;
            }}
            className={`h-full overflow-y-auto px-5 pb-4 pt-3 ${mono} text-[length:var(--term-size)] leading-[var(--term-leading)] [scrollbar-width:thin]`}
            style={{ maskImage: fadeTop, WebkitMaskImage: fadeTop }}
        >
            {terminal.lines.map((line, index) =>
                line.kind === "prompt" ? (
                    <div key={index} className="mt-3 whitespace-pre-wrap [overflow-wrap:anywhere] first:mt-0">
                        {prompt}
                        <span style={{ color: termColor.prompt }}>{line.text}</span>
                    </div>
                ) : (
                    <div key={index} className="min-h-[1lh] whitespace-pre-wrap [overflow-wrap:anywhere]" style={{ color: termColor[line.kind] }}>
                        {line.text.split("✔").map((piece, pieceIndex) => (
                            <Fragment key={pieceIndex}>
                                {pieceIndex > 0 ? <span style={{ color: tones.green.dot }}>{"✔"}</span> : null}
                                {piece}
                            </Fragment>
                        ))}
                    </div>
                ),
            )}
            {/* A command that still runs holds the terminal: no prompt yet, only the caret. */}
            <div className={terminal.running ? "" : "mt-3"}>
                {terminal.running ? null : prompt}
                {caret}
            </div>
        </div>
    );
}
