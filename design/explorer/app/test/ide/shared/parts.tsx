"use client";

import { Fragment, useEffect, useRef, useState } from "react";
import { definitionOf, fileTokens, type CodeLink, type Token, type TokenKind } from "./code";
import { fileContents } from "./data";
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

export type CodeTheme = {
    fg: string;
    comment: string;
    keyword: string;
    string: string;
    number: string;
    type: string;
    fn: string;
    prop: string;
    punct: string;
    gutter: string;
    gutterActive: string;
    activeLine: string;
    flash: string;
    link: string;
    hoverBg: string;
    hoverBorder: string;
    hoverFg: string;
};

const kindColor: Record<TokenKind, keyof CodeTheme> = {
    kw: "keyword",
    str: "string",
    num: "number",
    com: "comment",
    type: "type",
    fn: "fn",
    prop: "prop",
    punct: "punct",
    id: "fg",
    plain: "fg",
};

/**
 * The editor body: line numbers, syntax colors, current line, and VS Code navigation.
 * Hold cmd (or ctrl) and hover a name or an import path to underline it; cmd-click opens the definition.
 * Hovering a linked name for a moment shows a small definition card.
 */
export function CodeView({
    path,
    theme,
    className = "font-mono text-[13px] leading-[21px]",
    gutterWidth = 56,
    padTop = 12,
    italicComments = false,
}: {
    path: string;
    theme: CodeTheme;
    className?: string;
    gutterWidth?: number;
    padTop?: number;
    italicComments?: boolean;
}) {
    const { flash, openFile, metaDown } = useIde();
    const lines = fileTokens(path);
    const [cursorLine, setCursorLine] = useState(1);
    const [hover, setHover] = useState<{ key: string; link: CodeLink; x: number; y: number } | null>(null);
    const [hoverKey, setHoverKey] = useState<string | null>(null);
    const rowRefs = useRef<(HTMLDivElement | null)[]>([]);
    const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

    useEffect(() => {
        if (flash && flash.path === path) {
            setCursorLine(flash.line);
            rowRefs.current[flash.line - 1]?.scrollIntoView({ block: "center" });
        }
    }, [flash, path]);

    useEffect(() => () => {
        if (timer.current) clearTimeout(timer.current);
    }, []);

    const onEnter = (key: string, token: Token, event: React.MouseEvent) => {
        setHoverKey(key);
        if (!token.link) return;
        const rect = (event.currentTarget as HTMLElement).getBoundingClientRect();
        if (timer.current) clearTimeout(timer.current);
        const link = token.link;
        timer.current = setTimeout(() => setHover({ key, link, x: rect.left, y: rect.bottom + 6 }), 450);
    };
    const onLeave = () => {
        setHoverKey(null);
        if (timer.current) clearTimeout(timer.current);
        setHover(null);
    };

    const preview = hover ? (fileContents[hover.link.path] ?? "").split("\n")[hover.link.line - 1] : "";

    return (
        <div className={`relative min-w-max ${className}`} style={{ color: theme.fg, paddingTop: padTop, paddingBottom: 120 }}>
            {lines.map((tokens, index) => {
                const line = index + 1;
                const isCursor = line === cursorLine;
                const isFlash = flash && flash.path === path && flash.line === line;
                return (
                    <div
                        key={isFlash ? `f${flash.key}` : line}
                        ref={(element) => {
                            rowRefs.current[index] = element;
                        }}
                        onClick={() => setCursorLine(line)}
                        className={`flex ${isFlash ? "ide-flash" : ""}`}
                        style={{
                            background: isCursor ? theme.activeLine : undefined,
                            ["--flash-color" as string]: theme.flash,
                        }}
                    >
                        <span
                            className="shrink-0 select-none pr-5 text-right tabular-nums"
                            style={{ width: gutterWidth, color: isCursor ? theme.gutterActive : theme.gutter }}
                        >
                            {line}
                        </span>
                        <span className="whitespace-pre pr-10">
                            {tokens.length === 0 ? " " : null}
                            {tokens.map((token, tokenIndex) => {
                                const key = `${line}:${tokenIndex}`;
                                const armed = token.link && metaDown && hoverKey === key;
                                return (
                                    <span
                                        key={tokenIndex}
                                        onMouseEnter={(event) => onEnter(key, token, event)}
                                        onMouseLeave={onLeave}
                                        onClick={(event) => {
                                            if (token.link && (event.metaKey || event.ctrlKey)) {
                                                event.stopPropagation();
                                                setHover(null);
                                                openFile(token.link.path, token.link.line);
                                            }
                                        }}
                                        style={{
                                            color: armed ? theme.link : theme[kindColor[token.kind]],
                                            fontStyle: italicComments && token.kind === "com" ? "italic" : undefined,
                                            textDecoration: armed ? "underline" : undefined,
                                            textUnderlineOffset: 3,
                                            cursor: armed ? "pointer" : undefined,
                                        }}
                                    >
                                        {token.text}
                                    </span>
                                );
                            })}
                        </span>
                    </div>
                );
            })}
            {hover ? (
                <div
                    className="pointer-events-none fixed z-50 max-w-[520px] rounded-md border px-3 py-2 font-mono text-[12px] leading-[18px] shadow-2xl"
                    style={{ left: hover.x, top: hover.y, background: theme.hoverBg, borderColor: theme.hoverBorder, color: theme.hoverFg }}
                >
                    <div className="whitespace-pre">{preview.trim()}</div>
                    <div className="mt-1.5 font-sans text-[11px] opacity-60">
                        {hover.link.path}:{hover.link.line} · {"⌘"}-click to open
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
}: {
    text: string;
    className?: string;
    codeClassName?: string;
    linkClassName?: string;
    boldClassName?: string;
    bulletClassName?: string;
    listClassName?: string;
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
