"use client";

// The body of the viewer for each kind of file (16.1), the same in all five variants:
// an image on its checkerboard, the video player, PDF pages with thumbnails and find, the code view (folds, wrap,
// line numbers, find), the grid of a CSV or a Parquet file with sort and the filter bar, and a Parquet file's schema.

import { ChevronDown, ChevronRight, ChevronUp, ListFilter, Maximize2, Pause, Play, Search, Volume2, VolumeX, X } from "lucide-react";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { highlight, syntaxForeground, type ColoredToken } from "../../../shared/highlight";
import { useLook } from "../../../variants/v11-palette";
import { Button, CellValue, Field, Grid, IconButton, Menu, MenuItem, fmt, floatShadow, g, hues, mono, stroke, type GridColumn } from "../../kit";
import { bigLines, csvTable, findAll, foldRanges, operators, parquetFooter, parquetStats, parquetTable, passes, RANGE_BYTES, visibleLines, type FileEntry, type Filter, type Hit, type Operator, type TableData } from "./logic";
import page1 from "./pdf/page-1.png";
import page2 from "./pdf/page-2.png";
import page3 from "./pdf/page-3.png";
import { pdfPageSize, pdfWords } from "./pdf/words";
import type { FileView } from "./view";

const pdfPages = [page1, page2, page3];

/** The size of a box, kept up to date. */
export function useBox<T extends HTMLElement>() {
    const ref = useRef<T>(null);
    const [size, setSize] = useState({ width: 0, height: 0 });
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const update = () => setSize((old) => (old.width === element.clientWidth && old.height === element.clientHeight ? old : { width: element.clientWidth, height: element.clientHeight }));
        update();
        const observer = new ResizeObserver(update);
        observer.observe(element);
        return () => observer.disconnect();
    }, []);
    return [ref, size] as const;
}

/** Pinch (ctrl and the wheel) zooms, as in Preview. React's wheel listener is passive, so this one is set by hand. */
function usePinch(ref: React.RefObject<HTMLElement | null>, step: (direction: 1 | -1) => void) {
    useEffect(() => {
        const element = ref.current;
        if (!element) return;
        let last = 0;
        const onWheel = (event: WheelEvent) => {
            if (!event.ctrlKey && !event.metaKey) return;
            event.preventDefault();
            if (Date.now() - last < 90) return;
            last = Date.now();
            step(event.deltaY < 0 ? 1 : -1);
        };
        element.addEventListener("wheel", onWheel, { passive: false });
        return () => element.removeEventListener("wheel", onWheel);
    }, [ref, step]);
}

/** Transparency shows as a checkerboard of two close greys, so it reads without noise. */
export const checker: React.CSSProperties = { backgroundColor: "#2B2B2A", backgroundImage: "conic-gradient(#232322 25%, transparent 0 50%, #232322 0 75%, transparent 0)", backgroundSize: "16px 16px" };

/** The stage behind an image, a video and PDF pages: a step darker than the sheet, so the file comes forward. */
export const stageTone = "#191918";

// Images ---------------------------------------------------------------------------------------------------------------

function ImageBody({ view, src, width, height, pixel, label }: { view: FileView; src: string; width: number; height: number; pixel: boolean; label: string }) {
    const [ref, box] = useBox<HTMLDivElement>();
    const pad = 40;
    const room = box.width ? Math.min((box.width - pad * 2) / width, (box.height - pad * 2) / height) : 0;
    // Fit never blows a photo past its pixels; a tiny image grows by whole steps, so every pixel stays square.
    const fit = pixel ? Math.max(1, Math.floor(room)) : Math.min(1, room);
    const { setFitScale, zoomStep } = view;
    useEffect(() => {
        if (box.width) setFitScale(fit);
    }, [fit, box.width, setFitScale]);
    usePinch(ref, zoomStep);
    const scale = view.zoom === "fit" ? fit : view.zoom;
    const w = Math.round(width * scale);
    const h = Math.round(height * scale);
    return (
        <div ref={ref} className="h-full overflow-auto [scrollbar-width:thin]" style={{ background: stageTone }}>
            {box.width ? (
                <div className="flex items-center justify-center" style={{ minWidth: "100%", minHeight: "100%", width: w + pad * 2, height: h + pad * 2 }}>
                    <div className="shrink-0" style={{ ...checker, width: w, height: h, boxShadow: "0 0 0 1px rgba(255,255,255,0.06), 0 24px 48px -20px rgba(8,8,6,0.9)" }}>
                        {/* eslint-disable-next-line @next/next/no-img-element */}
                        <img src={src} alt={label} draggable={false} className="block select-none" style={{ width: w, height: h, imageRendering: scale >= 2 ? "pixelated" : "auto" }} />
                    </div>
                </div>
            ) : null}
        </div>
    );
}

// Video ----------------------------------------------------------------------------------------------------------------

const clock = (seconds: number) => `${Math.floor(seconds / 60)}:${String(Math.floor(seconds % 60)).padStart(2, "0")}`;

function VideoBody({ file }: { file: FileEntry }) {
    const [ref, box] = useBox<HTMLDivElement>();
    const video = useRef<HTMLVideoElement>(null);
    const [ratio, setRatio] = useState((file.width ?? 16) / (file.height ?? 9));
    const [playing, setPlaying] = useState(false);
    const [time, setTime] = useState(0);
    const [duration, setDuration] = useState(file.seconds ?? 0);
    const [muted, setMuted] = useState(true);
    const pad = 40;
    const width = Math.max(0, Math.min(box.width - pad * 2, (box.height - pad * 2) * ratio));
    const toggle = () => {
        const element = video.current;
        if (!element) return;
        if (element.paused) void element.play().catch((error: unknown) => console.warn("The video did not start", error));
        else element.pause();
    };
    return (
        <div ref={ref} className="flex h-full items-center justify-center" style={{ background: stageTone }}>
            {box.width ? (
                <div className="group relative overflow-hidden rounded-[12px]" style={{ width, height: width / ratio, background: "#0E0E0D", boxShadow: "0 0 0 1px rgba(255,255,255,0.06), 0 24px 48px -20px rgba(8,8,6,0.9)" }}>
                    <video
                        ref={video}
                        src={file.src}
                        preload="auto"
                        muted={muted}
                        playsInline
                        aria-label={file.name}
                        onLoadedMetadata={(event) => {
                            const element = event.currentTarget;
                            if (element.videoWidth) setRatio(element.videoWidth / element.videoHeight);
                            if (Number.isFinite(element.duration)) setDuration(element.duration);
                        }}
                        onTimeUpdate={(event) => setTime(event.currentTarget.currentTime)}
                        onPlay={() => setPlaying(true)}
                        onPause={() => setPlaying(false)}
                        onClick={toggle}
                        className="block h-full w-full cursor-pointer object-contain"
                    />
                    <div className={`absolute inset-x-3 bottom-3 flex h-10 items-center gap-2 rounded-[10px] pl-1.5 pr-2 backdrop-blur-md transition-opacity duration-150 ${playing ? "opacity-0 group-hover:opacity-100 focus-within:opacity-100" : ""}`} style={{ background: "rgba(22,22,21,0.74)", boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.06)" }}>
                        <IconButton label={playing ? "Pause" : "Play"} icon={playing ? Pause : Play} onClick={toggle} />
                        <span className="w-[86px] shrink-0 text-[12px] tabular-nums" style={{ color: g.soft }}>
                            {clock(time)} / {clock(duration)}
                        </span>
                        <input
                            type="range"
                            aria-label="Position in the video"
                            min={0}
                            max={duration || 1}
                            step={0.05}
                            value={time}
                            onChange={(event) => {
                                const element = video.current;
                                if (element) element.currentTime = Number(event.target.value);
                                setTime(Number(event.target.value));
                            }}
                            className="h-1 min-w-0 flex-1 cursor-pointer accent-[#EDECEA]"
                        />
                        <IconButton label={muted ? "Sound on" : "Sound off"} icon={muted ? VolumeX : Volume2} onClick={() => setMuted(!muted)} />
                        <IconButton label="Full screen" icon={Maximize2} onClick={() => void video.current?.requestFullscreen().catch((error: unknown) => console.warn("Full screen was refused", error))} />
                    </div>
                </div>
            ) : null}
        </div>
    );
}

// Find, for the source and for a PDF -------------------------------------------------------------------------------------

function FindBar({ view, count }: { view: FileView; count: number }) {
    const { find, setQuery, stepFind, closeFind } = view;
    const shown = count ? Math.min(find.index, count - 1) + 1 : 0;
    return (
        <div data-own-arrows className="absolute right-4 top-3 z-20 flex h-9 items-center gap-1 rounded-[10px] pl-2.5 pr-1" style={{ background: g.menu, boxShadow: floatShadow }}>
            <Search size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            <input
                autoFocus
                aria-label="Find in the file"
                placeholder="Find…" spellCheck={false} autoComplete="off"
                value={find.query}
                onChange={(event) => setQuery(event.target.value)}
                onKeyDown={(event) => {
                    if (event.key === "Enter") {
                        event.preventDefault();
                        stepFind(event.shiftKey ? -1 : 1, count);
                    } else if (event.key === "Escape") {
                        event.preventDefault();
                        closeFind();
                    }
                }}
                className="w-[168px] bg-transparent px-1 text-[13px] outline-none placeholder:text-[var(--mute)]"
                style={{ color: g.text }}
            />
            <span className="w-[72px] shrink-0 text-right text-[12px] tabular-nums" style={{ color: count || !find.query ? g.mute : g.red }}>
                {find.query ? (count ? `${fmt.int(shown)} of ${count >= 10_000 ? "10,000+" : fmt.int(count)}` : "Not found") : ""}
            </span>
            <IconButton label="Previous match" icon={ChevronUp} size={26} onClick={() => stepFind(-1, count)} />
            <IconButton label="Next match" icon={ChevronDown} size={26} onClick={() => stepFind(1, count)} />
            <IconButton label="Close find" icon={X} size={26} onClick={closeFind} />
        </div>
    );
}

// PDF ----------------------------------------------------------------------------------------------------------------------

/** 100 percent is an A4 page at 96 dots an inch, as Preview shows it. */
const pdfBase = (pdfPageSize.width * 96) / 72;
const pdfGap = 20;
const pdfPadTop = 28;

const pageTexts = pdfWords.map((words) => {
    let text = "";
    const starts: number[] = [];
    for (const word of words) {
        starts.push(text.length);
        text += `${word[4]} `;
    }
    return { text, starts };
});

/** The rectangles of a match on a page, cut inside the words it starts and ends in. */
function hitRects(page: number, from: number, to: number) {
    const { starts } = pageTexts[page];
    return pdfWords[page].flatMap((word, index) => {
        const start = starts[index];
        const length = word[4].length;
        const a = Math.max(from, start);
        const b = Math.min(to, start + length);
        if (a >= b) return [];
        return [{ x: word[0] + ((a - start) / length) * word[2], y: word[1], w: ((b - a) / length) * word[2], h: word[3] }];
    });
}

function PdfBody({ view }: { view: FileView }) {
    const [ref, box] = useBox<HTMLDivElement>();
    // Fit the width, but never past 100 percent: a page wider than A4 at its size reads worse, not better.
    const fit = box.width ? Math.min(1, (box.width - 72) / pdfBase) : 1;
    const { setFitScale, zoomStep, setPage, find } = view;
    useEffect(() => {
        if (box.width) setFitScale(fit);
    }, [fit, box.width, setFitScale]);
    usePinch(ref, zoomStep);
    const scale = view.zoom === "fit" ? fit : view.zoom;
    const pageWidth = Math.round(pdfBase * scale);
    const pageHeight = Math.round((pageWidth * pdfPageSize.height) / pdfPageSize.width);
    const k = pageWidth / pdfPageSize.width;
    const hits = useMemo(() => {
        if (!find.open || !find.query.trim()) return [] as { page: number; from: number; to: number }[];
        const needle = find.query.toLowerCase();
        return pageTexts.flatMap(({ text }, page) => {
            const found: { page: number; from: number; to: number }[] = [];
            const hay = text.toLowerCase();
            let at = hay.indexOf(needle);
            while (at >= 0) {
                found.push({ page, from: at, to: at + needle.length });
                at = hay.indexOf(needle, at + needle.length);
            }
            return found;
        });
    }, [find.open, find.query]);
    const current = hits.length ? hits[Math.min(find.index, hits.length - 1)] : null;
    const pageTop = (page: number) => pdfPadTop + page * (pageHeight + pdfGap);
    useEffect(() => {
        const scroller = ref.current;
        if (!scroller || !current) return;
        const rect = hitRects(current.page, current.from, current.to)[0];
        if (rect) scroller.scrollTo({ top: pageTop(current.page) + rect.y * k - scroller.clientHeight / 2, behavior: "smooth" });
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [current?.page, current?.from, k]);
    const onScroll = () => {
        const scroller = ref.current;
        if (!scroller) return;
        const middle = scroller.scrollTop + scroller.clientHeight / 3 - pdfPadTop;
        setPage(Math.max(1, Math.min(pdfPages.length, Math.floor(middle / (pageHeight + pdfGap)) + 1)));
    };
    const go = (page: number) => ref.current?.scrollTo({ top: pageTop(page - 1) - 12, behavior: "smooth" });
    return (
        <div className="relative flex h-full min-h-0" style={{ background: stageTone }}>
            {view.thumbs ? (
                <nav aria-label="Pages" className="flex w-[132px] shrink-0 flex-col items-center gap-4 overflow-y-auto py-7 [scrollbar-width:none]">
                    {pdfPages.map((page, index) => {
                        const on = view.page === index + 1;
                        return (
                            <button key={page.src} type="button" onClick={() => go(index + 1)} aria-label={`Page ${index + 1}`} aria-current={on || undefined} className="group flex flex-col items-center gap-1.5">
                                {/* eslint-disable-next-line @next/next/no-img-element */}
                                <img src={page.src} alt="" width={84} height={119} draggable={false} className="block rounded-[3px] bg-white transition-shadow duration-150" style={{ boxShadow: on ? "0 0 0 2px rgba(237,236,234,0.85), 0 0 0 5px rgba(237,236,234,0.12)" : "0 0 0 1px rgba(255,255,255,0.08)" }} />
                                <span className="text-[11.5px] tabular-nums" style={{ color: on ? g.text : g.mute }}>
                                    {index + 1}
                                </span>
                            </button>
                        );
                    })}
                </nav>
            ) : null}
            <div ref={ref} onScroll={onScroll} className="relative min-w-0 flex-1 overflow-auto [scrollbar-width:thin]">
                <div className="flex flex-col items-center" style={{ paddingTop: pdfPadTop, paddingBottom: 40, gap: pdfGap, minWidth: pageWidth + 64 }}>
                    {pdfPages.map((page, index) => (
                        <div key={page.src} className="relative shrink-0 bg-white" style={{ width: pageWidth, height: pageHeight, boxShadow: "0 0 0 1px rgba(0,0,0,0.2), 0 18px 40px -18px rgba(8,8,6,0.95)" }}>
                            {/* eslint-disable-next-line @next/next/no-img-element */}
                            <img src={page.src} alt={`Page ${index + 1} of ${pdfPages.length}`} draggable={false} className="absolute inset-0 block size-full select-none" />
                            {hits
                                .filter((hit) => hit.page === index)
                                .flatMap((hit) => hitRects(index, hit.from, hit.to).map((rect) => ({ rect, on: hit === current })))
                                .map(({ rect, on }, i) => (
                                    <span key={i} aria-hidden className="absolute rounded-[2px] mix-blend-multiply" style={{ left: rect.x * k - 1, top: rect.y * k, width: rect.w * k + 2, height: rect.h * k, background: on ? "#F5C74E" : "rgba(245,199,78,0.42)" }} />
                                ))}
                            {/* The words, invisible over the image, so the text can be selected and copied. */}
                            <div className="absolute inset-0 selection:bg-[rgba(70,120,220,0.3)]" style={{ color: "transparent" }}>
                                {pdfWords[index].map((word, i) => (
                                    <span key={i} className="absolute whitespace-pre" style={{ left: word[0] * k, top: word[1] * k, height: word[3] * k, fontSize: word[3] * k * 0.84, lineHeight: `${word[3] * k}px`, fontFamily: "Helvetica, Arial, sans-serif" }}>
                                        {word[4]}{" "}
                                    </span>
                                ))}
                            </div>
                        </div>
                    ))}
                </div>
            </div>
            {find.open ? <FindBar view={view} count={hits.length} /> : null}
        </div>
    );
}

// The code view: text, JSON, a CSV's source, a cell's stored text, the first 4 MB of a big file ----------------------------------

type Lang = "json" | "text" | "csv" | "data-url";

/** The colored pieces of one line: Shiki for JSON (the owner's code colors), columns in turn for a CSV. */
function tokensOf(line: string, lang: Lang, syntax: ReturnType<typeof useLook>["syntax"], plain: string): ColoredToken[] {
    if (lang === "json") return highlight(line, "line.json", syntax)[0] ?? [];
    if (lang === "csv") {
        const tokens: ColoredToken[] = [];
        let column = 0;
        let cell = "";
        let quoted = false;
        for (const char of line) {
            if (char === '"') quoted = !quoted;
            if (char === "," && !quoted) {
                tokens.push({ content: cell, color: hues[column % hues.length], italic: false }, { content: ",", color: g.faint, italic: false });
                cell = "";
                column++;
            } else cell += char;
        }
        tokens.push({ content: cell, color: hues[column % hues.length], italic: false });
        return tokens;
    }
    if (lang === "data-url") {
        const comma = line.indexOf(",");
        return [
            { content: line.slice(0, comma + 1), color: hues[3], italic: false },
            { content: line.slice(comma + 1), color: plain, italic: false },
        ];
    }
    return [{ content: line, color: plain, italic: false }];
}

/** Cuts the tokens where matches start and end, and marks the matches. */
function paint(tokens: ColoredToken[], marks: { from: number; to: number; on: boolean }[]): React.ReactNode[] {
    if (!marks.length) return tokens.map((token, index) => (
        <span key={index} style={{ color: token.color, fontStyle: token.italic ? "italic" : undefined }}>
            {token.content}
        </span>
    ));
    const out: React.ReactNode[] = [];
    let offset = 0;
    tokens.forEach((token, index) => {
        const end = offset + token.content.length;
        let at = offset;
        const cuts = marks.filter((mark) => mark.to > offset && mark.from < end);
        for (const mark of cuts) {
            const a = Math.max(mark.from, offset);
            const b = Math.min(mark.to, end);
            if (a > at) out.push(<span key={`${index}-${at}`} style={{ color: token.color }}>{token.content.slice(at - offset, a - offset)}</span>);
            out.push(
                <mark key={`${index}-${a}-m`} className="rounded-[3px]" style={{ color: mark.on ? g.ink : token.color, background: mark.on ? g.match : "rgba(157,189,255,0.24)" }}>
                    {token.content.slice(a - offset, b - offset)}
                </mark>,
            );
            at = b;
        }
        if (at < end) out.push(<span key={`${index}-${at}`} style={{ color: token.color, fontStyle: token.italic ? "italic" : undefined }}>{token.content.slice(at - offset)}</span>);
        offset = end;
    });
    return out;
}

export function SourceBody({ view, lines, lang, foldable = false, end, startAtEnd = false }: { view: FileView; lines: string[]; lang: Lang; foldable?: boolean; end?: React.ReactNode; startAtEnd?: boolean }) {
    const { syntax } = useLook();
    const plain = syntaxForeground(syntax);
    const ranges = useMemo(() => (foldable ? foldRanges(lines) : new Map<number, number>()), [lines, foldable]);
    const [folded, setFolded] = useState<Set<number>>(() => new Set());
    const rows = useMemo(() => visibleLines(lines.length, folded, ranges), [lines.length, folded, ranges]);
    const rowOf = useMemo(() => new Map(rows.map((line, index) => [line, index])), [rows]);
    const hits = useMemo(() => (view.find.open ? findAll(lines, view.find.query) : []), [lines, view.find.open, view.find.query]);
    const current: Hit | null = hits.length ? hits[Math.min(view.find.index, hits.length - 1)] : null;
    const byLine = useMemo(() => {
        const map = new Map<number, Hit[]>();
        for (const hit of hits) map.set(hit.line, [...(map.get(hit.line) ?? []), hit]);
        return map;
    }, [hits]);
    const rowHeight = Math.round(view.size * 1.6);
    const gutter = view.numbers ? `${String(lines.length).length + 3}ch` : "16px";
    const widest = useMemo(() => lines.reduce((max, line) => Math.max(max, line.length), 0), [lines]);
    const scroller = useRef<HTMLDivElement>(null);
    const [win, setWin] = useState({ top: 0, height: 900 });
    const [shown, setShown] = useState(600);
    const sentinel = useRef<HTMLDivElement>(null);

    useLayoutEffect(() => {
        const element = scroller.current;
        if (!element) return;
        const update = () => setWin((old) => (old.top === element.scrollTop && old.height === element.clientHeight ? old : { top: element.scrollTop, height: element.clientHeight }));
        update();
        element.addEventListener("scroll", update, { passive: true });
        const observer = new ResizeObserver(update);
        observer.observe(element);
        return () => {
            element.removeEventListener("scroll", update);
            observer.disconnect();
        };
    }, []);

    // With wrap on, rows have their own heights: they are drawn 600 at a time, more as the end comes into view.
    useEffect(() => {
        const element = sentinel.current;
        if (!element || !view.wrap) return;
        const observer = new IntersectionObserver((entries) => {
            if (entries.some((entry) => entry.isIntersecting)) setShown((count) => count + 600);
        });
        observer.observe(element);
        return () => observer.disconnect();
    }, [view.wrap, shown]);

    useLayoutEffect(() => {
        if (!startAtEnd) return;
        if (view.wrap) setShown(rows.length);
        requestAnimationFrame(() => {
            const element = scroller.current;
            if (element) element.scrollTop = element.scrollHeight;
        });
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [startAtEnd]);

    // The match in view: open the fold that hides it, then bring it to the middle.
    useEffect(() => {
        if (!current) return;
        const hiding = [...folded].find((start) => start < current.line && (ranges.get(start) ?? -1) > current.line);
        if (hiding !== undefined) {
            setFolded((old) => new Set([...old].filter((start) => start !== hiding)));
            return;
        }
        const element = scroller.current;
        if (!element) return;
        if (view.wrap) {
            if (current.line >= shown) {
                setShown(current.line + 200);
                return;
            }
            element.querySelector(`[data-line="${current.line}"]`)?.scrollIntoView({ block: "center" });
        } else {
            const row = rowOf.get(current.line) ?? 0;
            element.scrollTop = row * rowHeight - element.clientHeight / 2;
            const x = current.from * view.size * 0.6;
            if (x < element.scrollLeft || x > element.scrollLeft + element.clientWidth - 120) element.scrollLeft = Math.max(0, x - 160);
        }
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [current?.line, current?.from, view.wrap, shown, folded]);

    const first = view.wrap ? 0 : Math.max(0, Math.floor(win.top / rowHeight) - 30);
    const last = view.wrap ? Math.min(rows.length, shown) : Math.min(rows.length, Math.ceil((win.top + win.height) / rowHeight) + 30);
    const toggleFold = (line: number) => setFolded((old) => {
        const next = new Set(old);
        if (next.has(line)) next.delete(line);
        else next.add(line);
        return next;
    });

    return (
        <div className="relative h-full min-h-0">
            <div ref={scroller} className={`h-full overflow-auto [scrollbar-width:thin] ${mono}`} style={{ fontSize: view.size, lineHeight: `${rowHeight}px` }} tabIndex={0} aria-label="The file's text">
                <div className="pb-6 pt-3" style={{ minWidth: view.wrap ? undefined : `calc(${gutter} + ${widest + 6}ch + 28px)` }}>
                    <div style={{ height: first * rowHeight }} />
                    {rows.slice(first, last).map((line) => {
                        const fold = ranges.get(line);
                        const isFolded = folded.has(line);
                        const marks = (byLine.get(line) ?? []).map((hit) => ({ from: hit.from, to: hit.to, on: hit === current }));
                        return (
                            <div key={line} data-line={line} className="group flex" style={{ minHeight: rowHeight, height: view.wrap ? undefined : rowHeight }}>
                                <span className="sticky left-0 z-[1] flex shrink-0 select-none items-start justify-end gap-0.5 pr-3 tabular-nums" style={{ width: gutter, color: g.faint, background: "var(--fp-surface)" }}>
                                    {view.numbers ? line + 1 : null}
                                </span>
                                {foldable ? (
                                    <span className="flex w-4 shrink-0 select-none justify-center">
                                        {fold !== undefined ? (
                                            <button type="button" aria-label={isFolded ? `Unfold lines ${line + 1} to ${fold + 1}` : `Fold lines ${line + 1} to ${fold + 1}`} aria-expanded={!isFolded} onClick={() => toggleFold(line)} className={`flex h-full items-center rounded transition-opacity duration-150 hover:text-[var(--text)] ${isFolded ? "opacity-100" : "opacity-0 group-hover:opacity-100 focus-visible:opacity-100"}`} style={{ color: g.mute }}>
                                                {isFolded ? <ChevronRight size={12} strokeWidth={2} /> : <ChevronDown size={12} strokeWidth={2} />}
                                            </button>
                                        ) : null}
                                    </span>
                                ) : null}
                                <span className={`min-w-0 pr-6 ${view.wrap ? "whitespace-pre-wrap [overflow-wrap:anywhere]" : "whitespace-pre"}`}>
                                    {paint(tokensOf(lines[line], lang, syntax, plain), marks)}
                                    {isFolded && fold !== undefined ? (
                                        <button type="button" onClick={() => toggleFold(line)} className="ml-1.5 rounded-[5px] px-1.5 font-system text-[11.5px] transition-colors duration-150 hover:bg-white/[0.1]" style={{ background: "rgba(255,255,255,0.06)", color: g.soft }}>
                                            {fmt.int(fold - line - 1)} lines
                                        </button>
                                    ) : null}
                                    {isFolded && fold !== undefined ? <span style={{ color: plain }}> {lines[fold].trim()}</span> : null}
                                </span>
                            </div>
                        );
                    })}
                    <div style={{ height: view.wrap ? 0 : Math.max(0, rows.length - last) * rowHeight }} />
                    {view.wrap && last < rows.length ? <div ref={sentinel} className="h-6" /> : null}
                    {end && last >= rows.length ? <div className="font-system">{end}</div> : null}
                </div>
            </div>
            {view.find.open ? <FindBar view={view} count={hits.length} /> : null}
        </div>
    );
}

// The big file: the first 4 MB, then the next ---------------------------------------------------------------------------

/** The band over a file that was read in part: what is shown, out of how much. */
export function RangeNote({ file, reads, onMore }: { file: FileEntry; reads: number; onMore: () => void }) {
    return (
        <div className="flex min-h-10 shrink-0 flex-wrap items-center gap-x-3 gap-y-1 px-5 py-1.5 text-[12.5px]" style={{ background: "rgba(255,255,255,0.03)", boxShadow: `inset 0 -1px 0 ${g.line}`, color: g.soft }}>
            <span className="size-[6px] shrink-0 rounded-full" style={{ background: hues[0] }} aria-hidden />
            <span>
                Showing the first {fmt.bytes(reads * RANGE_BYTES)} of {fmt.bytes(file.size)}
            </span>
            <span style={{ color: g.mute }}>The file is read in parts, so it opens at once.</span>
            <span className="ml-auto flex items-center gap-1">
                <Button tone="ghost" size="sm" onClick={onMore}>
                    Read the next {fmt.bytes(RANGE_BYTES)}
                </Button>
            </span>
        </div>
    );
}

function BigBody({ view }: { view: FileView }) {
    const { file, reads, readMore } = view;
    const read = useMemo(() => bigLines(reads), [reads]);
    const end = (
        <div className="mx-5 mb-2 mt-5 flex flex-wrap items-center gap-x-4 gap-y-2 rounded-[10px] px-4 py-3" style={{ background: "rgba(255,255,255,0.035)" }}>
            <div className="min-w-0 flex-1">
                <p className="text-[13px] font-medium" style={{ color: g.text }}>
                    The first {fmt.bytes(reads * RANGE_BYTES)} end here, after line {fmt.int(read.lines.length)}
                </p>
                <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                    {fmt.bytes(file.size - read.bytes)} more in the file. Each read asks the bucket for the next part only.
                </p>
            </div>
            <Button tone="quiet" size="sm" onClick={readMore}>
                Read the next {fmt.bytes(RANGE_BYTES)}
            </Button>
        </div>
    );
    return (
        <div className="flex h-full min-h-0 flex-col">
            <RangeNote file={file} reads={reads} onMore={readMore} />
            <div className="min-h-0 flex-1">
                <SourceBody key={`big-${reads}`} view={view} lines={read.lines} lang="json" end={end} startAtEnd={view.sub === "end" || reads > 1} />
            </div>
        </div>
    );
}

// Grids: a CSV and a Parquet file (12.2's grid) ----------------------------------------------------------------------------

type GridRow = Record<string, string | number | null>;
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-/;

/** What CellValue needs to draw a value: a uuid in grey mono, a time in Paris with UTC on hover, a decimal with one digit. */
function cellType(type: string, value: unknown): string {
    if (typeof value === "string" && uuidPattern.test(value)) return "uuid";
    if (/decimal|DOUBLE/.test(type)) return "numeric";
    if (/timestamp|TIMESTAMP/.test(type)) return "timestamp";
    return type;
}

/** The type under a column's name: a CSV's guessed type, a Parquet column's logical type when it has one. */
const typeLabel = (type: string) => (type.includes("(") ? type.slice(type.indexOf("(") + 1, -1) : type);

function FilterBar({ data, filter, onChange, count, onClose }: { data: TableData; filter: Filter; onChange: (filter: Filter) => void; count: number; onClose: () => void }) {
    const [menu, setMenu] = useState<{ which: "column" | "op"; anchor: DOMRect } | null>(null);
    const needsValue = filter.op !== "is null" && filter.op !== "is not null";
    const chip = "inline-flex h-7 shrink-0 items-center gap-1 rounded-[8px] px-2.5 text-[12.5px] transition-colors duration-150 hover:bg-white/[0.09]";
    return (
        <div data-own-arrows className="flex h-11 shrink-0 items-center gap-1.5 px-4" style={{ boxShadow: `inset 0 -1px 0 ${g.line}` }}>
            <ListFilter size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden className="mr-1 shrink-0" />
            <button type="button" aria-haspopup="menu" className={`${chip} ${mono}`} style={{ background: "rgba(255,255,255,0.06)", color: g.text }} onClick={(event) => setMenu({ which: "column", anchor: event.currentTarget.getBoundingClientRect() })}>
                {filter.column}
                <ChevronDown size={12} strokeWidth={2} style={{ color: g.mute }} aria-hidden />
            </button>
            <button type="button" aria-haspopup="menu" className={chip} style={{ background: "rgba(255,255,255,0.06)", color: g.soft }} onClick={(event) => setMenu({ which: "op", anchor: event.currentTarget.getBoundingClientRect() })}>
                {filter.op}
                <ChevronDown size={12} strokeWidth={2} style={{ color: g.mute }} aria-hidden />
            </button>
            {needsValue ? <Field icon={null} aria-label="Value" placeholder="Value…" spellCheck={false} autoComplete="off" value={filter.value} onChange={(event) => onChange({ ...filter, value: event.target.value })} className="h-7 w-[180px]" inputClassName={mono} autoFocus /> : null}
            <span className="ml-2 shrink-0 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                {fmt.int(count)} of {fmt.int(data.rows.length)} rows
            </span>
            <span className="flex-1" />
            <Button tone="ghost" size="sm" onClick={onClose}>
                Clear
            </Button>
            {menu ? (
                <Menu anchor={menu.anchor} onClose={() => setMenu(null)} width={menu.which === "column" ? 220 : 180}>
                    {menu.which === "column"
                        ? data.columns.map((column) => (
                              <MenuItem key={column.name} selected={column.name === filter.column} hint={typeLabel(column.type)} onClick={() => (onChange({ ...filter, column: column.name }), setMenu(null))}>
                                  <span className={mono}>{column.name}</span>
                              </MenuItem>
                          ))
                        : operators.map((op) => (
                              <MenuItem key={op} selected={op === filter.op} onClick={() => (onChange({ ...filter, op: op as Operator }), setMenu(null))}>
                                  {op}
                              </MenuItem>
                          ))}
                </Menu>
            ) : null}
        </div>
    );
}

export function TableBody({ view, data, density }: { view: FileView; data: TableData; density: "calm" | "dense" }) {
    const [sort, setSort] = useState<{ key: string; dir: "asc" | "desc" } | null>(null);
    const [selected, setSelected] = useState<string | null>(null);
    const filter = view.filterOpen ? (view.filter ?? { column: data.columns[0]?.name ?? "", op: "contains" as Operator, value: "" }) : null;
    const rows = useMemo(() => {
        const kept = data.rows.map((row, index) => ({ row, index })).filter(({ row }) => passes(row, filter));
        if (!sort) return kept;
        const sign = sort.dir === "asc" ? 1 : -1;
        return [...kept].sort((a, b) => {
            const x = a.row[sort.key];
            const y = b.row[sort.key];
            if (x === y) return a.index - b.index;
            if (x === null) return 1;
            if (y === null) return -1;
            return (x < y ? -1 : 1) * sign;
        });
    }, [data, filter, sort]);
    const columns: GridColumn<{ row: GridRow; index: number }>[] = useMemo(
        () =>
            data.columns.map((column) => {
                const sample = data.rows.slice(0, 40).map((row) => String(row[column.name] ?? ""));
                const numeric = data.rows.every((row) => typeof row[column.name] === "number");
                const chars = Math.max(column.name.length + 2, typeLabel(column.type).length * 0.9, ...sample.map((value) => (uuidPattern.test(value) ? value.length * 1.05 : /^\d{4}-\d{2}-\d{2}T/.test(value) ? 13 : value.length + (numeric ? 2 : 0))));
                return {
                    key: column.name,
                    label: column.name,
                    type: typeLabel(column.type),
                    width: Math.round(Math.min(320, Math.max(96, chars * 7.3 + 30))),
                    align: numeric ? "right" : "left",
                    render: ({ row }) => <CellValue value={row[column.name]} type={cellType(column.type, row[column.name])} />,
                } satisfies GridColumn<{ row: GridRow; index: number }>;
            }),
        [data],
    );
    const onSort = useCallback((key: string) => setSort((old) => (old?.key !== key ? { key, dir: "asc" } : old.dir === "asc" ? { key, dir: "desc" } : null)), []);
    return (
        <div className="flex h-full min-h-0 flex-col">
            {filter ? <FilterBar data={data} filter={filter} onChange={view.setFilter} count={rows.length} onClose={() => (view.setFilter(null), view.setFilterOpen(false))} /> : null}
            <Grid
                columns={columns}
                rows={rows}
                rowKey={({ index }) => String(index)}
                selected={selected}
                onSelect={(key) => setSelected(key === selected ? null : key)}
                density={density}
                sort={sort}
                onSort={onSort}
                numbered
                stripes={density === "dense"}
                className="min-h-0 flex-1"
                footer={
                    <p className="px-4 py-3 text-[12.5px]" style={{ color: g.mute }}>
                        {filter ? `${fmt.int(rows.length)} of ${fmt.int(data.rows.length)} rows match` : `${fmt.int(data.rows.length)} rows, the whole file`}
                    </p>
                }
            />
        </div>
    );
}

function ParquetSchema() {
    const stats = parquetStats();
    const footer = parquetFooter();
    const value = (label: string) => footer.find((item) => item.label === label)?.value ?? "";
    const head = "px-3 pb-2 text-left text-[12px] font-normal";
    return (
        <div className="h-full overflow-auto px-6 py-5 [scrollbar-width:thin]">
            <p className="max-w-[72ch] text-[13px] leading-[1.6]" style={{ color: g.soft }}>
                {value("Rows")} rows in {value("Columns")} columns, {value("Size")}, written by <span className={mono}>{value("Written by")}</span>. The types and the ranges come from the file&apos;s footer, so no row is read to show them.
            </p>
            <table className="mt-5 w-full min-w-[640px] border-collapse text-[13px]">
                <thead>
                    <tr style={{ color: g.mute }}>
                        <th className={head}>Column</th>
                        <th className={head}>Stored as</th>
                        <th className={head}>Read as</th>
                        <th className={`${head} text-right`}>Nulls</th>
                        <th className={head}>Smallest</th>
                        <th className={head}>Largest</th>
                        <th className={`${head} text-right`}>Distinct</th>
                    </tr>
                </thead>
                <tbody>
                    {stats.map((column, index) => (
                        <tr key={column.name} style={{ boxShadow: `inset 0 1px 0 ${g.line}` }}>
                            <td className={`${mono} px-3 py-2.5 text-[12.5px]`} style={{ color: g.text }}>
                                <span className="mr-2 inline-block size-[6px] rounded-full align-middle" style={{ background: hues[index % hues.length] }} aria-hidden />
                                {column.name}
                            </td>
                            <td className={`${mono} px-3 py-2.5 text-[12px]`} style={{ color: g.soft }}>
                                {column.physical}
                            </td>
                            <td className={`${mono} px-3 py-2.5 text-[12px]`} style={{ color: column.logical ? g.soft : g.faint }}>
                                {column.logical || "as stored"}
                            </td>
                            <td className="px-3 py-2.5 text-right tabular-nums" style={{ color: g.soft }}>
                                {fmt.int(column.nulls)}
                            </td>
                            <td className={`${mono} max-w-[220px] truncate px-3 py-2.5 text-[12px]`} style={{ color: g.soft }} title={column.min}>
                                {column.min}
                            </td>
                            <td className={`${mono} max-w-[220px] truncate px-3 py-2.5 text-[12px]`} style={{ color: g.soft }} title={column.max}>
                                {column.max}
                            </td>
                            <td className="px-3 py-2.5 text-right tabular-nums" style={{ color: g.soft }}>
                                {fmt.int(column.distinct)}
                            </td>
                        </tr>
                    ))}
                </tbody>
            </table>
        </div>
    );
}

// The body, by kind ----------------------------------------------------------------------------------------------------------

/** The file itself. `density` is the variant's: a calm reading grid or a dense working one. `surface` is the tone behind text. */
export function FileBody({ view, density = "calm", surface = g.sheet }: { view: FileView; density?: "calm" | "dense"; surface?: string }) {
    const { file } = view;
    const csv = useMemo(() => csvTable(), []);
    const parquet = useMemo(() => parquetTable(), []);
    const body = (() => {
        switch (file.kind) {
            case "image":
                return <ImageBody view={view} src={file.src ?? ""} width={file.width ?? 1} height={file.height ?? 1} pixel={false} label={file.name} />;
            case "base64-image":
                return view.mode === "preview" ? <ImageBody view={view} src={file.text ?? ""} width={file.width ?? 1} height={file.height ?? 1} pixel label={`${file.path}, decoded`} /> : <SourceBody view={view} lines={[file.text ?? ""]} lang="data-url" />;
            case "video":
                return <VideoBody file={file} />;
            case "pdf":
                return <PdfBody view={view} />;
            case "json":
                return <SourceBody view={view} lines={(file.text ?? "").split("\n")} lang="json" foldable startAtEnd={view.sub === "end"} />;
            case "text":
                return <SourceBody view={view} lines={(file.text ?? "").replace(/\n$/, "").split("\n")} lang="text" />;
            case "csv":
                return view.mode === "preview" ? <TableBody view={view} data={csv} density={density} /> : <SourceBody view={view} lines={(file.text ?? "").split("\n")} lang="csv" />;
            case "parquet":
                return view.mode === "preview" ? <TableBody view={view} data={parquet} density={density} /> : <ParquetSchema />;
            case "big":
                return <BigBody view={view} />;
        }
    })();
    return (
        <div className="h-full min-h-0" style={{ "--fp-surface": surface, background: surface } as React.CSSProperties}>
            {body}
        </div>
    );
}
