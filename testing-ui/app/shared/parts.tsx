"use client";

import { Fragment, useEffect, useLayoutEffect, useMemo, useReducer, useRef, useState } from "react";
import { definitionOf, fileTokens, type CodeLink, type Token } from "./code";
import { colorMore, coloringOf, highlight, type ColoredToken, type Syntax } from "./highlight";
import { useIde } from "./ide-state";

export function baseName(path: string): string {
    return path.split("/").pop() ?? path;
}

export function dirName(path: string): string {
    return path.split("/").slice(0, -1).join("/");
}

/** 4112 -> "4.1k", 22014 -> "22k". */
export function compact(n: number): string {
    if (n < 1000) return String(n);
    if (n < 10000) return `${(n / 1000).toFixed(1).replace(/\.0$/, "")}k`;
    return `${Math.round(n / 1000)}k`;
}

// Code ----------------------------------------------------------------------

/** The nearest box around `element` that scrolls up and down. */
function scrollParent(element: HTMLElement): HTMLElement {
    for (let node = element.parentElement; node; node = node.parentElement) {
        if (/auto|scroll/.test(getComputedStyle(node).overflowY)) return node;
    }
    return document.documentElement;
}

/** Rows drawn past each edge of the view, and the step the drawn rows move by, so a scroll redraws every 30 rows, not every row. */
const OVERSCAN = 30;

/**
 * Only the rows in view, and 30 more each way, so a 20,000-line file or diff opens at once. Every row has the same height,
 * read from the first row drawn (mark rows with `data-row`). Put `ref` on the box of the rows, and `top` and `bottom` as its padding.
 */
export function useRowWindow(count: number) {
    const ref = useRef<HTMLDivElement>(null);
    const [view, setView] = useState({ start: 0, end: Math.min(count, OVERSCAN * 3), row: 20 });
    const measure = useRef<() => void>(() => {});
    useLayoutEffect(() => {
        const box = ref.current;
        if (!box) return;
        const scroller = scrollParent(box);
        const update = () => {
            const row = box.querySelector<HTMLElement>("[data-row]")?.offsetHeight || 20;
            const top = scroller.getBoundingClientRect().top - box.getBoundingClientRect().top;
            const first = Math.floor(top / row);
            const last = Math.ceil((top + scroller.clientHeight) / row);
            const start = Math.max(0, Math.floor((first - OVERSCAN) / OVERSCAN) * OVERSCAN);
            const end = Math.min(count, Math.ceil((last + OVERSCAN) / OVERSCAN) * OVERSCAN);
            setView((old) => (old.start === start && old.end === end && old.row === row ? old : { start, end, row }));
        };
        measure.current = update;
        update();
        scroller.addEventListener("scroll", update, { passive: true });
        const observer = new ResizeObserver(update);
        observer.observe(scroller);
        return () => {
            scroller.removeEventListener("scroll", update);
            observer.disconnect();
        };
    }, [count]);
    const start = Math.min(view.start, count);
    const end = Math.min(Math.max(view.end, start), count);
    return {
        ref,
        start,
        end,
        top: start * view.row,
        bottom: (count - end) * view.row,
        /** Scrolls so the row at `index` is in the middle of the view. */
        scrollTo: (index: number) => {
            const box = ref.current;
            if (!box) return;
            const scroller = scrollParent(box);
            const boxTop = box.getBoundingClientRect().top - scroller.getBoundingClientRect().top + scroller.scrollTop;
            scroller.scrollTop = boxTop + index * view.row - scroller.clientHeight / 2 + view.row / 2;
            measure.current();
        },
    };
}

/** The longest line, in characters, so the box is as wide as its widest row even while that row is not drawn. */
export function widest(lines: string[]): number {
    return lines.reduce((max, line) => Math.max(max, line.length), 0);
}

/** The editor colors that are not syntax colors. */
export type CodeChrome = {
    gutter: string;
    gutterActive: string;
    /** The current line: a 2 pixel frame (VS Code), a background, or both. */
    lineBorder?: string;
    activeLine?: string;
    /** Leave out for no indent guides. */
    indentGuide?: string;
    flash: string;
    link: string;
    hoverBg: string;
    hoverBorder: string;
    hoverFg: string;
};

type Segment = { text: string; color?: string; italic: boolean; link?: CodeLink; group: number };

/** Lays the Shiki colors over our tokens, which carry the cmd-click links. Both cover the same line text. */
function mergeTokens(ours: Token[], colored: ColoredToken[]): Segment[] {
    const segments: Segment[] = [];
    let i = 0;
    let j = 0;
    let atOurs = 0;
    let atColored = 0;
    while (i < ours.length) {
        const token = ours[i];
        const paint = colored[j];
        if (!paint) {
            segments.push({ text: token.text.slice(atOurs), italic: false, link: token.link, group: i });
            i += 1;
            atOurs = 0;
            continue;
        }
        const size = Math.min(token.text.length - atOurs, paint.content.length - atColored);
        segments.push({ text: token.text.slice(atOurs, atOurs + size), color: paint.color, italic: paint.italic, link: token.link, group: i });
        atOurs += size;
        atColored += size;
        if (atOurs === token.text.length) {
            i += 1;
            atOurs = 0;
        }
        if (atColored === paint.content.length) {
            j += 1;
            atColored = 0;
        }
    }
    return segments;
}

/** Indent levels of 4 spaces, with an empty line taking the level of the next line that has text, like VS Code's guides. */
function indentLevels(lines: string[]): number[] {
    const levels = lines.map((line) => (line.trim() ? Math.floor((line.length - line.trimStart().length) / 4) : -1));
    for (let index = levels.length - 1; index >= 0; index -= 1) {
        if (levels[index] === -1) levels[index] = levels[index + 1] ?? 0;
    }
    return levels;
}

/**
 * The editor body: line numbers, syntax colors (VS Code's grammars, see highlight.ts), indent guides, the current line,
 * and VS Code navigation. Hold cmd (or ctrl) and hover a name or an import path to underline it; cmd-click opens the definition.
 * Hovering a linked name for a moment shows a small definition card.
 */
export function CodeView({
    path,
    syntax,
    chrome,
    className = "font-mono text-[12px] leading-[18px]",
    gutterWidth = 64,
    padTop = 0,
}: {
    path: string;
    syntax: Syntax;
    chrome: CodeChrome;
    className?: string;
    gutterWidth?: number;
    padTop?: number;
}) {
    const { flash, openFile, metaDown, files } = useIde();
    const source = (files[path] ?? "").replace(/\n$/, "");
    const lines = fileTokens(files, path);
    const coloring = coloringOf(source, path, syntax);
    const [, redraw] = useReducer((n: number) => n + 1, 0);
    const levels = useMemo(() => indentLevels(source.split("\n")), [source]);
    const width = useMemo(() => widest(source.split("\n")), [source]);
    const rows = useRowWindow(lines.length);
    // The gutter grows with the number of digits, as VS Code's does, so line 19,753 never touches the edge.
    const gutter = `max(${gutterWidth}px, calc(${String(lines.length).length}ch + 30px))`;
    const [cursorLine, setCursorLine] = useState(1);
    const [hover, setHover] = useState<{ key: string; link: CodeLink; x: number; y: number } | null>(null);
    const [hoverKey, setHoverKey] = useState<string | null>(null);
    const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

    useEffect(() => {
        if (flash && flash.path === path) {
            setCursorLine(flash.line);
            rows.scrollTo(flash.line - 1);
        }
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [flash, path]);

    // Rows in view that have no colors yet get them 1,000 lines at a time, a task each, so the page stays responsive meanwhile.
    useEffect(() => {
        if (coloring.lines.length >= rows.end) return;
        const id = setTimeout(() => {
            colorMore(coloring);
            redraw();
        }, 0);
        return () => clearTimeout(id);
    });

    useEffect(() => () => {
        if (timer.current) clearTimeout(timer.current);
    }, []);

    const onEnter = (key: string, link: CodeLink | undefined, event: React.MouseEvent) => {
        setHoverKey(key);
        if (!link) return;
        const rect = (event.currentTarget as HTMLElement).getBoundingClientRect();
        if (timer.current) clearTimeout(timer.current);
        timer.current = setTimeout(() => setHover({ key, link, x: rect.left, y: rect.bottom + 6 }), 450);
    };
    const onLeave = () => {
        setHoverKey(null);
        if (timer.current) clearTimeout(timer.current);
        setHover(null);
    };

    const preview = hover ? (files[hover.link.path] ?? "").split("\n")[hover.link.line - 1] : "";

    return (
        <div className={`relative min-w-max ${className}`} style={{ paddingTop: padTop, paddingBottom: 120 }}>
            <div ref={rows.ref} style={{ paddingTop: rows.top, paddingBottom: rows.bottom, minWidth: `calc(${gutter} + ${width}ch + 40px)` }}>
                {lines.slice(rows.start, rows.end).map((tokens, offset) => {
                    const index = rows.start + offset;
                    const line = index + 1;
                    const isCursor = line === cursorLine;
                    const isFlash = flash && flash.path === path && flash.line === line;
                    const segments = mergeTokens(tokens, coloring.lines[index] ?? []);
                    return (
                        <div
                            key={isFlash ? `f${flash.key}` : line}
                            data-row
                            onClick={() => setCursorLine(line)}
                            className={`flex ${isFlash ? "ide-flash" : ""}`}
                            style={{
                                boxShadow: isCursor && chrome.lineBorder ? `inset 0 0 0 2px ${chrome.lineBorder}` : undefined,
                                background: isCursor ? chrome.activeLine : undefined,
                                ["--flash-color" as string]: chrome.flash,
                            }}
                        >
                            <span className="shrink-0 select-none pr-6 text-right tabular-nums" style={{ width: gutter, color: isCursor ? chrome.gutterActive : chrome.gutter }}>
                                {line}
                            </span>
                            <span className="relative whitespace-pre pr-10">
                                {Array.from({ length: chrome.indentGuide ? levels[index] : 0 }, (_, level) => (
                                    <span key={level} className="pointer-events-none absolute inset-y-0 w-px" style={{ left: `${level * 4}ch`, background: chrome.indentGuide }} />
                                ))}
                                {segments.length === 0 ? " " : null}
                                {segments.map((segment, segmentIndex) => {
                                    const key = `${line}:${segment.group}`;
                                    const armed = segment.link && metaDown && hoverKey === key;
                                    return (
                                        <span
                                            key={segmentIndex}
                                            onMouseEnter={(event) => onEnter(key, segment.link, event)}
                                            onMouseLeave={onLeave}
                                            onClick={(event) => {
                                                if (segment.link && (event.metaKey || event.ctrlKey)) {
                                                    event.stopPropagation();
                                                    setHover(null);
                                                    openFile(segment.link.path, segment.link.line);
                                                }
                                            }}
                                            style={{
                                                color: armed ? chrome.link : segment.color,
                                                fontStyle: segment.italic ? "italic" : undefined,
                                                textDecoration: armed ? "underline" : undefined,
                                                textUnderlineOffset: 3,
                                                cursor: armed ? "pointer" : undefined,
                                            }}
                                        >
                                            {segment.text}
                                        </span>
                                    );
                                })}
                            </span>
                        </div>
                    );
                })}
            </div>
            {hover ? (
                <div
                    className="pointer-events-none fixed z-50 max-w-[520px] border px-2.5 py-1.5 font-mono text-[12px] leading-[18px]"
                    style={{ left: hover.x, top: hover.y, background: chrome.hoverBg, borderColor: chrome.hoverBorder, color: chrome.hoverFg, boxShadow: "0 0 8px 2px rgba(0,0,0,0.36)" }}
                >
                    <div className="whitespace-pre">{preview.trim()}</div>
                    <div className="mt-1 font-sans text-[11px] opacity-60">
                        {hover.link.path}:{hover.link.line}, {"⌘"}-click to open
                    </div>
                </div>
            ) : null}
        </div>
    );
}

export { definitionOf };

// Chat text -------------------------------------------------------------------

/**
 * Renders agent and user text: paragraphs, "- " bullets, `inline code`, **bold**,
 * and [[path:line]] file links that open the file in the editor at that line.
 */
export function RichText({
    text,
    className = "",
    codeClassName = "rounded px-1 py-px font-mono text-[0.88em] bg-white/10",
    linkClassName = "font-mono text-[0.88em] underline decoration-dotted underline-offset-2 cursor-pointer",
    boldClassName = "font-semibold",
    bulletClassName = "",
    listClassName = "space-y-1.5",
    linkIcon,
}: {
    text: string;
    className?: string;
    codeClassName?: string;
    linkClassName?: string;
    boldClassName?: string;
    bulletClassName?: string;
    listClassName?: string;
    /** Draws something before the name in a file link, for example a file icon. */
    linkIcon?: (path: string) => React.ReactNode;
}) {
    const { openFile } = useIde();
    const lines = text.split("\n");
    const bullets = lines.every((line) => line.startsWith("- "));

    const inline = (value: string) =>
        value.split(/(`[^`]+`|\*\*[^*]+\*\*|\[\[(?:[^\]]|\](?!\]))+\]\])/g).map((part, index) => {
            if (part.startsWith("`")) {
                return (
                    <code key={index} className={codeClassName}>
                        {part.slice(1, -1)}
                    </code>
                );
            }
            if (part.startsWith("**")) {
                return (
                    <strong key={index} className={boldClassName}>
                        {part.slice(2, -2)}
                    </strong>
                );
            }
            if (part.startsWith("[[")) {
                const target = part.slice(2, -2);
                const [path, line] = target.split(/:(\d+)$/);
                return (
                    <button
                        key={index}
                        type="button"
                        title={`Open ${path}${line ? ` at line ${line}` : ""}`}
                        onClick={() => openFile(path, line ? Number(line) : undefined)}
                        className={linkClassName}
                    >
                        {linkIcon ? linkIcon(path) : null}
                        {baseName(path)}
                        {line ? `:${line}` : ""}
                    </button>
                );
            }
            return <Fragment key={index}>{part}</Fragment>;
        });

    if (bullets) {
        return (
            <ul className={`${listClassName} ${className}`}>
                {lines.map((line, index) => (
                    <li key={index} className="flex gap-2.5">
                        <span className={`select-none ${bulletClassName}`}>{"•"}</span>
                        <span>{inline(line.slice(2))}</span>
                    </li>
                ))}
            </ul>
        );
    }
    const intro = lines.filter((line) => !line.startsWith("- "));
    const items = lines.filter((line) => line.startsWith("- "));
    return (
        <div className={className}>
            {intro.map((line, index) => (
                <p key={index}>{inline(line)}</p>
            ))}
            {items.length ? (
                <ul className={`mt-1.5 ${listClassName}`}>
                    {items.map((line, index) => (
                        <li key={index} className="flex gap-2.5">
                            <span className={`select-none ${bulletClassName}`}>{"•"}</span>
                            <span>{inline(line.slice(2))}</span>
                        </li>
                    ))}
                </ul>
            ) : null}
        </div>
    );
}

/** One line of code with syntax colors, for a diff line or a snippet. */
export function CodeLine({ text, path, syntax }: { text: string; path: string; syntax: Syntax }) {
    const tokens = highlight(text, path, syntax)[0] ?? [];
    return (
        <>
            {tokens.map((token, index) => (
                <span key={index} style={{ color: token.color, fontStyle: token.italic ? "italic" : undefined }}>
                    {token.content}
                </span>
            ))}
        </>
    );
}

// Search ----------------------------------------------------------------------

/** One search result line with the matched parts wrapped in <mark>. Trims long leading space. */
export function MatchText({ text, ranges, markClassName }: { text: string; ranges: [number, number][]; markClassName: string }) {
    const indent = text.length - text.trimStart().length;
    const parts: React.ReactNode[] = [];
    let at = indent;
    ranges.forEach(([start, end], index) => {
        if (start > at) parts.push(text.slice(at, start));
        parts.push(
            <mark key={index} className={markClassName}>
                {text.slice(Math.max(start, indent), end)}
            </mark>,
        );
        at = end;
    });
    parts.push(text.slice(at));
    return <>{parts}</>;
}

/** Puts focus in the search box whenever cmd-shift-F is pressed. Use on the search input. */
export function useSearchInputFocus() {
    const { searchFocusKey } = useIde();
    const ref = useRef<HTMLInputElement>(null);
    useEffect(() => {
        if (searchFocusKey > 0) {
            ref.current?.focus();
            ref.current?.select();
        }
    }, [searchFocusKey]);
    return ref;
}

/** Scroll container ref that jumps to the newest message when the chat or its length changes. */
export function useChatScroll<T extends HTMLElement>() {
    const { chat } = useIde();
    const ref = useRef<T>(null);
    useEffect(() => {
        const element = ref.current;
        if (element) element.scrollTop = element.scrollHeight;
    }, [chat.id, chat.messages.length]);
    return ref;
}

/** Closes a popover when the user clicks outside it or presses Escape. */
export function useDismiss<T extends HTMLElement>(open: boolean, close: () => void) {
    const ref = useRef<T>(null);
    useEffect(() => {
        if (!open) return;
        const onPointer = (event: PointerEvent) => {
            if (ref.current && !ref.current.contains(event.target as Node)) close();
        };
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape") close();
        };
        window.addEventListener("pointerdown", onPointer);
        window.addEventListener("keydown", onKey);
        return () => {
            window.removeEventListener("pointerdown", onPointer);
            window.removeEventListener("keydown", onKey);
        };
    }, [open, close]);
    return ref;
}
