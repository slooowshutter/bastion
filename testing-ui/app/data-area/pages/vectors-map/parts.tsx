"use client";

// The pieces the five variants of the vector map are made of: the title and the honest line, the color field and its
// legend, the date strip that filters, "Find similar" with its histogram and ranked hits, the panel of a point with
// its 10 neighbors, the list of a lasso. Each takes the map's state; the variants only place them.

import { ArrowLeft, Check, ChevronDown, Download, Lasso, Maximize, Minus, Plus, ScanSearch, Sparkles, Trash2, X } from "lucide-react";
import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { connectionById, NOW, type SportType } from "../../data";
import { Badge, Button, fmt, g, IconButton, Kbd, Menu, MenuButton, MenuItem, MenuLabel, mono, say, Segmented, SendToAgent, Source, SplitBar, stroke, TagMark, useDataNav, Working } from "../../kit";
import {
    appQueries,
    asCsv,
    asJson,
    asMarkdown,
    colorFields,
    dateBins,
    gapSentence,
    HITS,
    noteGroups,
    noteVector,
    SAMPLE,
    scoreBins,
    shortText,
    sportsOf,
    sportTypes,
    sportWord,
    TOP,
    TOTAL,
    vectorSearch,
    type ColorBy,
} from "./logic";
import { rampColor, rampCss, sportColor, type VectorMap } from "./map";

export const qdrant = (() => {
    const connection = connectionById.get("qdrant");
    if (!connection) throw new Error("data.ts has no qdrant connection");
    return connection;
})();
const DAY = 86_400_000;

/** The surface of what floats over the map: the menu's tone, a little see-through, blurred behind. */
export const glass: React.CSSProperties = {
    background: "rgba(42,42,41,0.82)",
    backdropFilter: "blur(16px) saturate(1.2)",
    WebkitBackdropFilter: "blur(16px) saturate(1.2)",
    boxShadow: "0 0 0 1px rgba(255,255,255,0.07), 0 18px 40px -18px rgba(8,8,6,0.9)",
};

/** The width of a box, live, so a variant can fold a column in the narrow dock. */
export function useWidth<T extends HTMLElement>(): [React.RefObject<T | null>, number] {
    const ref = useRef<T>(null);
    const [width, setWidth] = useState(1400);
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        setWidth(element.getBoundingClientRect().width);
        const observer = new ResizeObserver(([entry]) => setWidth(entry.contentRect.width));
        observer.observe(element);
        return () => observer.disconnect();
    }, []);
    return [ref, width];
}

// Title and the honest line --------------------------------------------------------------------------------------------

export function CollectionTitle({ source = true, size = "md" }: { source?: boolean; size?: "md" | "lg" }) {
    return (
        <div className="min-w-0">
            <div className="flex items-center gap-2.5">
                <h2 className={`truncate font-semibold tracking-[-0.01em] ${size === "lg" ? "text-[15px]" : "text-[14px]"}`} style={{ color: g.text }}>
                    activity_notes
                </h2>
                <TagMark tag={qdrant.tag} size="sm" />
            </div>
            {source ? (
                <div className="mt-0.5 flex min-w-0 items-center gap-2 text-[12px]" style={{ color: g.mute }}>
                    <span className="shrink-0">{qdrant.name}</span>
                    <Source connection={qdrant} className="truncate" />
                </div>
            ) : null}
        </div>
    );
}

/** The sentence the spec asks for: how much of the collection the map shows, and what to trust. */
export const honestText = `${fmt.int(SAMPLE)} of ${fmt.int(TOTAL)} points. Distances on the map are close, not exact; the scores in the lists are exact.`;
export function HonestLine({ className = "", style }: { className?: string; style?: React.CSSProperties }) {
    return (
        <p className={`text-[12.5px] leading-[1.5] ${className}`} style={{ color: g.mute, ...style }}>
            {honestText}
        </p>
    );
}
export const placedText = "Placed with UMAP on Home Mac and kept until the collection changes.";

// Color by ----------------------------------------------------------------------------------------------------------------

export function ColorBySegmented({ vm, size = "md" }: { vm: VectorMap; size?: "sm" | "md" }) {
    return <Segmented label="Color by" size={size} value={vm.colorBy} onChange={(id: ColorBy) => vm.setColorBy(id)} options={colorFields.map((field) => ({ id: field.id, label: field.label }))} />;
}

export function ColorByMenu({ vm, align = "right", className = "" }: { vm: VectorMap; align?: "left" | "right"; className?: string }) {
    return (
        <MenuButton
            label={`Color by ${vm.colorBy}`}
            align={align}
            width={268}
            className={`h-8 px-2.5 text-[12.5px] ${className}`}
            menu={(close) => (
                <>
                    <MenuLabel>Color by a payload field</MenuLabel>
                    {colorFields.map((field) => (
                        <MenuItem
                            key={field.id}
                            selected={vm.colorBy === field.id}
                            hint={field.id === "sport_type" ? "Categories" : "Gradient"}
                            onClick={() => {
                                vm.setColorBy(field.id);
                                close();
                            }}
                        >
                            <span className={`${mono} text-[12.5px]`}>{field.id}</span>
                        </MenuItem>
                    ))}
                    <div className="flex min-h-8 items-center gap-2.5 px-2.5 py-1 text-[13px]" title="214 athletes are too many to tell apart by color" aria-disabled>
                        <span className={`${mono} flex-1 text-[12.5px]`} style={{ color: g.mute }}>
                            athlete_id
                        </span>
                        <span className="text-[12px]" style={{ color: g.mute }}>
                            Too many values
                        </span>
                    </div>
                </>
            )}
        >
            <span style={{ color: g.mute }}>Color by</span>
            <span className={`${mono} text-[12.5px]`} style={{ color: g.text }}>
                {vm.colorBy}
            </span>
            <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
        </MenuButton>
    );
}

// Legends ------------------------------------------------------------------------------------------------------------------

/** The sports in the sample, most notes first. A click filters to it (sport_type = Run); a hover lights it. */
export function SportLegend({ vm, layout = "rows" }: { vm: VectorMap; layout?: "rows" | "chips" | "grid" }) {
    const sports = useMemo(
        () =>
            sportTypes
                .map((sport, index) => ({ sport, index, count: vm.ix.sportCount[index] }))
                .filter((entry) => entry.count > 0)
                .sort((a, b) => b.count - a.count),
        [vm.ix],
    );
    const picked = vm.filter.sports;
    return (
        <ul className={layout === "chips" ? "flex flex-wrap gap-x-1 gap-y-0.5" : layout === "grid" ? "grid grid-cols-2 gap-x-3 gap-y-0.5" : "space-y-px"} aria-label="Sports, a click filters">
            {sports.map(({ sport, index, count }) => {
                const on = picked.includes(sport);
                const faded = picked.length > 0 && !on;
                return (
                    <li key={sport}>
                        <button
                            type="button"
                            aria-pressed={on}
                            title={on ? `Stop filtering on ${sport}` : `Show only ${sport}`}
                            onClick={() => vm.toggleSport(sport)}
                            onPointerEnter={() => vm.setPeekSport(index)}
                            onPointerLeave={() => vm.setPeekSport(null)}
                            onFocus={() => vm.setPeekSport(index)}
                            onBlur={() => vm.setPeekSport(null)}
                            className={`group flex w-full items-center gap-2 rounded-[7px] text-left transition-colors duration-150 hover:bg-[var(--tint)] ${layout === "chips" ? "h-7 px-2 text-[12.5px]" : "h-7 px-2 text-[13px]"} ${on ? "bg-[var(--press)]" : ""}`}
                            style={{ opacity: faded ? 0.5 : 1 }}
                        >
                            <span className="size-[8px] shrink-0 rounded-full" style={{ background: sportColor(index) }} />
                            <span className="min-w-0 flex-1 truncate" style={{ color: g.text }}>
                                {sportWord[sport]}
                            </span>
                            <span className="shrink-0 tabular-nums text-[12px]" style={{ color: g.mute }}>
                                {fmt.int(count)}
                            </span>
                            {layout === "rows" ? <Check size={13} strokeWidth={2} className="shrink-0" style={{ color: g.soft, opacity: on ? 1 : 0 }} aria-hidden /> : null}
                        </button>
                    </li>
                );
            })}
        </ul>
    );
}

/** Distance as a gradient: the scale follows the square root, so walks and swims are not all one color. */
export function DistanceScale({ vm }: { vm: VectorMap }) {
    const ticks = [0, 5, 20, Math.round(vm.ix.maxKm)];
    return (
        <div>
            <div className="h-[8px] rounded-full" style={{ background: rampCss }} role="img" aria-label="Distance from 0 km, deep, to the longest, bright" />
            <div className="relative mt-1.5 h-4 text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                {ticks.map((km, index) => (
                    <span
                        key={km}
                        className="absolute top-0"
                        style={{ left: `${Math.sqrt(km / vm.ix.maxKm) * 100}%`, transform: index === 0 ? undefined : index === ticks.length - 1 ? "translateX(-100%)" : "translateX(-50%)" }}
                    >
                        {km} km
                    </span>
                ))}
            </div>
        </div>
    );
}

/** What the color means now: the sports, the dates or the distances. */
export function ColorLegend({ vm, sportLayout = "rows" }: { vm: VectorMap; sportLayout?: "rows" | "chips" | "grid" }) {
    if (vm.colorBy === "sport_type") return <SportLegend vm={vm} layout={sportLayout} />;
    if (vm.colorBy === "date") return <DateStrip vm={vm} colored />;
    return <DistanceScale vm={vm} />;
}

// The date strip: a filter, and the legend of the date gradient ------------------------------------------------------------

const monthYear = (ms: number) => new Date(ms).toLocaleDateString("en-GB", { timeZone: "Europe/Paris", month: "short", year: "numeric" });
const dayMonthYear = (ms: number) => new Date(ms).toLocaleDateString("en-GB", { timeZone: "Europe/Paris", day: "numeric", month: "short", year: "numeric" });
const presets = [
    { label: "Any date", days: null },
    { label: "Last 30 days", days: 30 },
    { label: "Last 6 months", days: 182 },
    { label: "Last year", days: 365 },
] as const;

/** Notes per two weeks over two years. Drag across it to keep a date range; a click outside the range clears it. */
export function DateStrip({ vm, colored = false, height = 40, presetsMenu = false }: { vm: VectorMap; colored?: boolean; height?: number; presetsMenu?: boolean }) {
    const bins = useMemo(() => dateBins(vm.ix), [vm.ix]);
    const max = Math.max(...bins.map((bin) => bin.count));
    const start = bins[0].from;
    const end = bins[bins.length - 1].to;
    const strip = useRef<HTMLDivElement>(null);
    const [drag, setDrag] = useState<[number, number] | null>(null);
    const from = drag ? Math.min(...drag) : vm.filter.from;
    const to = drag ? Math.max(...drag) : vm.filter.to;
    const ranged = from !== null || to !== null;
    const timeAt = (clientX: number) => {
        const rect = strip.current?.getBoundingClientRect();
        if (!rect) return start;
        return start + Math.max(0, Math.min(1, (clientX - rect.left) / rect.width)) * (end - start);
    };
    const inRange = (bin: { from: number; to: number }) => (from === null || bin.to > from) && (to === null || bin.from < to);
    const label = !ranged ? `${monthYear(start)} to today` : `${dayMonthYear(from ?? start)} to ${to === null || to >= NOW - DAY ? "today" : dayMonthYear(to)}`;
    return (
        <div>
            <div
                ref={strip}
                role="slider"
                tabIndex={0}
                aria-label="Dates of the notes: drag to keep a range"
                aria-valuetext={label}
                aria-valuemin={start}
                aria-valuemax={end}
                aria-valuenow={from ?? start}
                className="relative flex cursor-col-resize touch-none items-end gap-px rounded-[6px] outline-none focus-visible:shadow-[0_0_0_2px_rgba(237,236,234,0.35)]"
                style={{ height }}
                onPointerDown={(event) => {
                    event.currentTarget.setPointerCapture(event.pointerId);
                    const t = timeAt(event.clientX);
                    setDrag([t, t]);
                }}
                onPointerMove={(event) => {
                    if (!drag) return;
                    setDrag([drag[0], timeAt(event.clientX)]);
                }}
                onPointerUp={() => {
                    if (!drag) return;
                    const [a, b] = [Math.min(...drag), Math.max(...drag)];
                    setDrag(null);
                    if (b - a < (end - start) / 80) vm.setDates(null, null);
                    else vm.setDates(a <= start + DAY ? null : a, b >= end - DAY ? null : b);
                }}
                onKeyDown={(event) => {
                    const shift = event.key === "ArrowLeft" ? -14 * DAY : event.key === "ArrowRight" ? 14 * DAY : 0;
                    if (event.key === "Escape" || event.key === "Backspace") vm.setDates(null, null);
                    if (!shift) return;
                    event.preventDefault();
                    const next = Math.max(start, Math.min(end - 14 * DAY, (vm.filter.from ?? start) + shift));
                    vm.setDates(next <= start ? null : next, vm.filter.to);
                }}
            >
                {bins.map((bin, index) => {
                    const t = (bin.from + bin.to) / 2;
                    const lit = !ranged || inRange(bin);
                    const color = colored ? rampColor((t - vm.ix.minTime) / (vm.ix.maxTime - vm.ix.minTime)) : g.soft;
                    return (
                        <span
                            key={index}
                            className="min-w-0 flex-1 rounded-t-[2px] transition-opacity duration-150"
                            style={{ height: `${Math.max(6, (bin.count / max) * 100)}%`, background: color, opacity: lit ? (colored ? 1 : 0.55) : 0.16 }}
                        />
                    );
                })}
            </div>
            <div className="mt-1.5 flex items-center gap-2 text-[12px]" style={{ color: g.mute }}>
                <span className="tabular-nums" style={{ color: ranged ? g.soft : g.mute }}>
                    {label}
                </span>
                {ranged ? (
                    <button
                        type="button"
                        onClick={() => vm.setDates(null, null)}
                        className="rounded-md px-1 text-[12px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]"
                        style={{ color: g.mute }}
                    >
                        Any date
                    </button>
                ) : null}
                {presetsMenu ? (
                    <MenuButton
                        label="Date presets"
                        align="right"
                        width={200}
                        className="ml-auto h-6 px-1.5 text-[12px]"
                        menu={(close) =>
                            presets.map((preset) => (
                                <MenuItem
                                    key={preset.label}
                                    selected={preset.days === null ? !ranged : vm.filter.to === null && vm.filter.from !== null && Math.abs(vm.filter.from - (NOW - preset.days * DAY)) < DAY}
                                    onClick={() => {
                                        vm.setDates(preset.days === null ? null : NOW - preset.days * DAY, null);
                                        close();
                                    }}
                                >
                                    {preset.label}
                                </MenuItem>
                            ))
                        }
                    >
                        <span style={{ color: g.mute }}>Presets</span>
                        <ChevronDown size={12} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                    </MenuButton>
                ) : (
                    <span className="ml-auto tabular-nums">{monthYear(end)}</span>
                )}
            </div>
        </div>
    );
}

// The filter, said in the payload's words ------------------------------------------------------------------------------------

export function filterWords(vm: VectorMap): React.ReactNode[] {
    const parts: React.ReactNode[] = [];
    const { sports, from, to } = vm.filter;
    if (sports.length === 1) parts.push(<span key="s">sport_type = {sports[0]}</span>);
    if (sports.length > 1) parts.push(<span key="s">sport_type in ({sports.join(", ")})</span>);
    if (from !== null) parts.push(<span key="f">date ≥ {new Date(from).toISOString().slice(0, 10)}</span>);
    if (to !== null) parts.push(<span key="t">date ≤ {new Date(to).toISOString().slice(0, 10)}</span>);
    return parts;
}

export function FilterLine({ vm, className = "", tone = "plain" }: { vm: VectorMap; className?: string; tone?: "plain" | "glass" }) {
    if (!vm.filtered) return null;
    const parts = filterWords(vm);
    return (
        <div className={`flex min-w-0 items-center gap-2.5 rounded-[10px] py-1 pl-3 pr-1 text-[12.5px] ${className}`} style={tone === "glass" ? glass : { background: "rgba(255,255,255,0.045)" }} role="status">
            <span className={`${mono} min-w-0 truncate text-[12px]`} style={{ color: g.text }}>
                {parts.map((part, index) => (
                    <span key={index}>
                        {index ? <span style={{ color: g.mute }}> and </span> : null}
                        {part}
                    </span>
                ))}
            </span>
            <span className="shrink-0 tabular-nums" style={{ color: g.mute }}>
                {fmt.int(vm.matching)} of {fmt.int(SAMPLE)}
            </span>
            <IconButton label="Clear the filter" icon={X} size={24} onClick={vm.clearFilter} />
        </div>
    );
}

// Find similar --------------------------------------------------------------------------------------------------------------

/** "Find similar" from a sentence, with the searches the app logged this week as suggestions. Return runs it. */
export function FindSimilar({ vm, className = "", tone = "plain", autoFocusKey }: { vm: VectorMap; className?: string; tone?: "plain" | "glass"; autoFocusKey?: number }) {
    const current = vm.searching?.kind === "sentence" ? vm.searching.text : vm.search?.source.kind === "sentence" ? vm.search.source.text : "";
    const [text, setText] = useState(current);
    const [open, setOpen] = useState(false);
    const [index, setIndex] = useState(-1);
    const field = useRef<HTMLInputElement>(null);
    const anchor = useRef<HTMLLabelElement>(null);
    useEffect(() => setText(current), [current]);
    useEffect(() => {
        if (autoFocusKey) field.current?.focus();
    }, [autoFocusKey]);
    const suggestions = useMemo(() => {
        const typed = text.trim().toLowerCase();
        return [...appQueries]
            .sort((a, b) => b.count - a.count)
            .filter((query) => !typed || query.text.includes(typed))
            .slice(0, 7);
    }, [text]);
    const run = (value: string) => {
        setText(value);
        setOpen(false);
        setIndex(-1);
        vm.find({ kind: "sentence", text: value });
    };
    const active = Boolean(vm.search || vm.searching);
    return (
        <>
            <label
                ref={anchor}
                className={`flex h-9 items-center gap-2 rounded-[10px] pl-2.5 pr-1 transition-shadow duration-150 focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.2)] ${className}`}
                style={tone === "glass" ? glass : { background: "rgba(255,255,255,0.05)" }}
            >
                <ScanSearch size={15} strokeWidth={stroke} className="shrink-0" style={{ color: active ? g.text : g.mute }} aria-hidden />
                <input
                    ref={field}
                    value={text}
                    onChange={(event) => {
                        setText(event.target.value);
                        setOpen(true);
                        setIndex(-1);
                    }}
                    onFocus={() => setOpen(true)}
                    onBlur={() => setTimeout(() => setOpen(false), 120)}
                    onKeyDown={(event) => {
                        if (event.key === "ArrowDown" || event.key === "ArrowUp") {
                            event.preventDefault();
                            setOpen(true);
                            // -1 is the typed text itself; the list wraps around it.
                            const count = suggestions.length;
                            setIndex((at) => (event.key === "ArrowDown" ? (at + 1 >= count ? -1 : at + 1) : at - 1 < -1 ? count - 1 : at - 1));
                        } else if (event.key === "Enter") {
                            event.preventDefault();
                            const picked = index >= 0 ? suggestions[index]?.text : null;
                            run(picked ?? text);
                        } else if (event.key === "Escape") {
                            if (open) setOpen(false);
                            else if (active) vm.clearSearch();
                            else field.current?.blur();
                        }
                    }}
                    placeholder="Find similar to a sentence"
                    aria-label="Find similar to a sentence"
                    aria-autocomplete="list"
                    aria-expanded={open && suggestions.length > 0}
                    spellCheck={false}
                    className="min-w-0 flex-1 bg-transparent text-[13px] outline-none placeholder:text-[var(--mute)]"
                    style={{ color: g.text }}
                />
                {vm.searching ? <Working label="Searching" /> : null}
                {active ? (
                    <IconButton label="Clear the search" icon={X} size={26} onClick={() => vm.clearSearch()} />
                ) : (
                    <span className="hidden pr-1.5 sm:inline-flex">
                        <Kbd>Return</Kbd>
                    </span>
                )}
            </label>
            {open && suggestions.length && anchor.current ? (
                <Menu anchor={anchor.current.getBoundingClientRect()} onClose={() => setOpen(false)} width={Math.max(300, anchor.current.getBoundingClientRect().width)}>
                    <MenuLabel>Searched in the app this week</MenuLabel>
                    {suggestions.map((query, at) => (
                        <button
                            key={query.text}
                            type="button"
                            role="menuitem"
                            onMouseDown={(event) => event.preventDefault()}
                            onClick={() => run(query.text)}
                            className="flex min-h-8 w-full items-center gap-2.5 rounded-lg px-2.5 py-1 text-left text-[13px] transition-colors duration-100 hover:bg-white/[0.06]"
                            style={{ color: g.text, background: at === index ? "rgba(255,255,255,0.08)" : undefined }}
                        >
                            <span className="min-w-0 flex-1 truncate">{query.text}</span>
                            <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                {query.count} times
                            </span>
                        </button>
                    ))}
                    <p className="px-2.5 pb-1.5 pt-2 text-[12px] leading-[1.45]" style={{ color: g.mute }}>
                        Embedded with {noteVector.model}, the model of {noteVector.foundIn}.
                    </p>
                </Menu>
            ) : null}
        </>
    );
}

/** Where the sentence's numbers come from: the same model as the collection, the project's own key. */
export function ModelLine({ className = "" }: { className?: string }) {
    return (
        <p className={`text-[12px] leading-[1.5] ${className}`} style={{ color: g.mute }}>
            Embedded with <span style={{ color: g.soft }}>{vectorSearch.model}</span>, {fmt.int(noteVector.size)} numbers like the collection, with the key in{" "}
            <span className={`${mono} text-[11.5px]`}>{vectorSearch.key}</span>.
        </p>
    );
}

// The histogram of scores ------------------------------------------------------------------------------------------------------

/** The best 500 scores, one bar for each 0.01: the 10 hits bright, what stands clear with them soft, the rest faint. */
export function ScoreHistogram({ vm, height = 84 }: { vm: VectorMap; height?: number }) {
    const result = vm.search;
    const bins = useMemo(() => (result ? scoreBins(result) : []), [result]);
    const [hovered, setHovered] = useState<number | null>(null);
    if (!result) return null;
    const max = Math.max(...bins.map((bin) => bin.count), 1);
    const gapAt = result.gap ? result.gap.to : null;
    const low = bins[0].from;
    const high = bins[bins.length - 1].to;
    const at = (value: number) => ((value - low) / (high - low)) * 100;
    const ticks = [low, low + (high - low) / 2, high].map((value) => Math.round(value * 100) / 100);
    const shown = hovered !== null ? bins[hovered] : null;
    return (
        <figure>
            <div className="relative" style={{ height }} role="img" aria-label={`Scores of the best ${TOP}: ${gapSentence(result)}`} onPointerLeave={() => setHovered(null)}>
                {result.gap ? (
                    <div
                        className="absolute inset-y-0"
                        style={{ left: `${at(result.gap.to)}%`, width: `${at(result.gap.from) - at(result.gap.to)}%`, background: "repeating-linear-gradient(135deg, rgba(255,255,255,0.05) 0 1px, transparent 1px 5px)" }}
                    >
                        <span className="absolute left-1/2 top-0 -translate-x-1/2 whitespace-nowrap text-[11.5px]" style={{ color: g.soft }}>
                            Gap
                        </span>
                    </div>
                ) : null}
                <div className="absolute inset-0 flex items-end gap-px">
                    {bins.map((bin, index) => {
                        const clear = gapAt === null || bin.from >= gapAt - 0.0001;
                        const color = bin.hits ? g.text : clear && result.gap ? "rgba(237,236,234,0.5)" : "rgba(237,236,234,0.2)";
                        return (
                            <span key={index} className="relative flex h-full min-w-0 flex-1 items-end" onPointerEnter={() => setHovered(index)}>
                                <span
                                    className="block w-full rounded-t-[2px]"
                                    style={{ height: bin.count ? `${Math.max(4, (bin.count / max) * 82)}%` : 0, background: color, opacity: hovered === null || hovered === index ? 1 : 0.6 }}
                                />
                            </span>
                        );
                    })}
                </div>
            </div>
            <div className="relative mt-1 h-4 text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                {ticks.map((tick, index) => (
                    <span key={index} className="absolute top-0" style={{ left: `${at(tick)}%`, transform: index === 0 ? undefined : index === 2 ? "translateX(-100%)" : "translateX(-50%)" }}>
                        {tick.toFixed(2)}
                    </span>
                ))}
            </div>
            <figcaption className="mt-2 min-h-[38px] text-[12.5px] leading-[1.5]" style={{ color: g.soft }}>
                {shown ? (
                    <span className="tabular-nums">
                        Scores {shown.from.toFixed(2)} to {shown.to.toFixed(2)}: {shown.count} {shown.count === 1 ? "note" : "notes"}
                        {shown.hits ? `, ${shown.hits} of the ${HITS} hits` : ""}.
                    </span>
                ) : (
                    gapSentence(result)
                )}
            </figcaption>
        </figure>
    );
}

// Rows of points ----------------------------------------------------------------------------------------------------------------

function dateOf(iso: string) {
    return new Date(iso).toLocaleDateString("en-GB", { timeZone: "Europe/Paris", day: "numeric", month: "short", year: "numeric" });
}
/** "21 Feb 2025, 21:31", in Paris. */
export function dateTime(iso: string) {
    const time = new Date(iso).toLocaleTimeString("en-GB", { timeZone: "Europe/Paris", hour: "2-digit", minute: "2-digit" });
    return `${dateOf(iso)}, ${time}`;
}
/** One line that dissolves at its end, as v11 does, instead of three dots. */
const fadeEnd: React.CSSProperties = { maskImage: "linear-gradient(to right, #000 calc(100% - 28px), transparent)", WebkitMaskImage: "linear-gradient(to right, #000 calc(100% - 28px), transparent)" };

/** One note in a list: its text, then its sport, date and distance; a rank and a score when it has them. */
export function PointRow({ vm, index, rank, score, copy = false, lines = 2, size = "md" }: { vm: VectorMap; index: number; rank?: number; score?: number; copy?: boolean; lines?: 1 | 2 | 3; size?: "md" | "lg" }) {
    const point = vm.ix.points[index];
    const on = vm.selected === index;
    return (
        <button
            type="button"
            onClick={() => vm.select(index)}
            onPointerEnter={() => vm.setPeek(index)}
            onPointerLeave={() => vm.setPeek(null)}
            onFocus={() => vm.setPeek(index)}
            onBlur={() => vm.setPeek(null)}
            aria-current={on || undefined}
            className={`group flex w-full items-start gap-3 rounded-[10px] px-2.5 text-left transition-colors duration-150 hover:bg-[var(--tint)] ${size === "lg" ? "py-2.5" : "py-2"} ${on ? "bg-[var(--press)]" : ""}`}
        >
            {rank !== undefined ? (
                <span
                    className="mt-[1px] flex size-[19px] shrink-0 items-center justify-center rounded-full text-[11px] font-semibold tabular-nums"
                    style={{ background: rank <= HITS ? g.text : "rgba(255,255,255,0.08)", color: rank <= HITS ? g.ink : g.soft }}
                >
                    {rank}
                </span>
            ) : (
                <span className="mt-[6px] size-[8px] shrink-0 rounded-full" style={{ background: sportColor(vm.ix.sport[index]) }} />
            )}
            <span className="min-w-0 flex-1">
                <span
                    className={`block ${lines === 1 ? "overflow-hidden whitespace-nowrap" : lines === 2 ? "line-clamp-2" : "line-clamp-3"} ${size === "lg" ? "text-[13.5px] leading-[1.5]" : "text-[13px] leading-[1.45]"}`}
                    style={{ color: point.text ? g.text : g.mute, fontStyle: point.text ? undefined : "italic", ...(lines === 1 ? fadeEnd : {}) }}
                >
                    {point.text || "Empty text"}
                </span>
                <span className="mt-1 flex items-center gap-1.5 text-[12px]" style={{ color: g.mute }}>
                    {rank !== undefined ? <span className="size-[7px] shrink-0 rounded-full" style={{ background: sportColor(vm.ix.sport[index]) }} /> : null}
                    <span className="truncate">
                        {sportWord[point.sport]}, {dateOf(point.date)}
                        {point.distanceKm > 0 ? `, ${point.distanceKm} km` : ""}
                    </span>
                    {copy ? (
                        <Badge tone="orange" className="ml-1">
                            Near duplicate
                        </Badge>
                    ) : null}
                </span>
            </span>
            {score !== undefined ? (
                <span className="mt-[1px] shrink-0 text-[12.5px] tabular-nums" style={{ color: g.soft }}>
                    {score.toFixed(3)}
                </span>
            ) : null}
        </button>
    );
}

/** A long list that draws only the rows in view. Rows have one height. */
export function VirtualList({ count, rowHeight, render, className = "", label }: { count: number; rowHeight: number; render: (at: number) => React.ReactNode; className?: string; label: string }) {
    const scroller = useRef<HTMLDivElement>(null);
    const [view, setView] = useState({ top: 0, height: 600 });
    useLayoutEffect(() => {
        const element = scroller.current;
        if (!element) return;
        const update = () => setView({ top: element.scrollTop, height: element.clientHeight });
        update();
        element.addEventListener("scroll", update, { passive: true });
        const observer = new ResizeObserver(update);
        observer.observe(element);
        return () => {
            element.removeEventListener("scroll", update);
            observer.disconnect();
        };
    }, []);
    useEffect(() => {
        scroller.current?.scrollTo({ top: 0 });
    }, [count]);
    const first = Math.max(0, Math.floor(view.top / rowHeight) - 6);
    const last = Math.min(count, Math.ceil((view.top + view.height) / rowHeight) + 6);
    return (
        <div ref={scroller} className={`min-h-0 overflow-y-auto [scrollbar-width:thin] ${className}`} role="list" aria-label={label}>
            <div style={{ height: count * rowHeight, position: "relative" }}>
                {Array.from({ length: last - first }, (_, offset) => {
                    const at = first + offset;
                    return (
                        <div key={at} role="listitem" className="absolute inset-x-0" style={{ top: at * rowHeight, height: rowHeight }}>
                            {render(at)}
                        </div>
                    );
                })}
            </div>
        </div>
    );
}

// The panel of a point ----------------------------------------------------------------------------------------------------------

function BackLink({ vm }: { vm: VectorMap }) {
    if (!vm.search && !vm.lasso) return null;
    const to = vm.search ? "search" : "lasso";
    return (
        <button
            type="button"
            onClick={() => vm.select(null)}
            className="-ml-1 mb-2 inline-flex h-7 items-center gap-1.5 rounded-[7px] px-1.5 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]"
            style={{ color: g.soft }}
        >
            <ArrowLeft size={14} strokeWidth={stroke} aria-hidden />
            {to === "search" ? `Back to the ${HITS} hits` : `Back to the ${fmt.int(vm.lasso?.indices.length ?? 0)} points of the lasso`}
        </button>
    );
}

const brokenWords = { "empty-text": "Empty text", "zero-vector": "Vector of zeros", "no-source": "Payload without its source" } as const;

export function PointPanel({ vm, layout = "column", onClose }: { vm: VectorMap; layout?: "column" | "wide"; onClose?: () => void }) {
    const nav = useDataNav();
    if (vm.selected === null) return null;
    const i = vm.selected;
    const point = vm.ix.points[i];
    const hasCopy = point.duplicateOf !== undefined || vm.neighbors.some((neighbor) => neighbor.copy);
    const facts: [string, React.ReactNode][] = [
        [
            "id",
            <span key="id" className={`${mono} text-[12.5px]`}>
                {point.id}
            </span>,
        ],
        [
            "athlete_id",
            <span key="a" className={`${mono} text-[12.5px]`}>
                {point.athleteId}
            </span>,
        ],
        [
            "sport_type",
            <span key="s" className="inline-flex items-center gap-1.5">
                <span className="size-[7px] rounded-full" style={{ background: sportColor(vm.ix.sport[i]) }} />
                {point.sport}
            </span>,
        ],
        [
            "date",
            <span key="d" title={fmt.utc(point.date)} className="tabular-nums">
                {dateTime(point.date)}
            </span>,
        ],
        [
            "distance_km",
            <span key="k" className="tabular-nums">
                {point.distanceKm}
            </span>,
        ],
    ];
    const head = (
        <div>
            <BackLink vm={vm} />
            <div className="flex items-start gap-2">
                <p className="min-w-0 flex-1 text-[14px] leading-[1.55]" style={{ color: point.text ? g.text : g.mute, fontStyle: point.text ? undefined : "italic" }}>
                    {point.text || "Empty text: this point has a vector but no words to show."}
                </p>
                {onClose ? <IconButton label="Close the point" icon={X} size={26} onClick={onClose} /> : null}
            </div>
            {point.broken || hasCopy ? (
                <div className="mt-2.5 flex flex-wrap gap-1.5">
                    {hasCopy ? <Badge tone="orange">Stored twice by the webhook replay</Badge> : null}
                    {point.broken ? <Badge tone="orange">{brokenWords[point.broken]}</Badge> : null}
                </div>
            ) : null}
            <dl className="mt-4 grid grid-cols-[96px_minmax(0,1fr)] gap-x-3 gap-y-1.5 text-[13px]">
                {facts.map(([label, value]) => (
                    <div key={label} className="contents">
                        <dt className={`${mono} text-[12px] leading-[20px]`} style={{ color: g.mute }}>
                            {label}
                        </dt>
                        <dd className="min-w-0 leading-[20px]" style={{ color: g.text }}>
                            {value}
                        </dd>
                    </div>
                ))}
            </dl>
            <div className="mt-4 flex flex-wrap gap-2">
                <Button size="sm" icon={ScanSearch} onClick={() => vm.find({ kind: "point", index: i })} disabled={point.broken === "zero-vector"}>
                    Find similar
                </Button>
                <Button size="sm" tone="ghost" onClick={() => nav.open("vectors-checks", "explore")}>
                    Explore from here
                </Button>
            </div>
        </div>
    );
    const list = (
        <section aria-label="Nearest neighbors">
            <div className="mb-1.5 flex items-baseline gap-2 px-2.5">
                <h3 className="text-[13px] font-semibold" style={{ color: g.text }}>
                    {vm.neighbors.length ? `${vm.neighbors.length} nearest neighbors` : "No neighbors"}
                </h3>
                <span className="ml-auto text-[12px]" style={{ color: g.mute }}>
                    Cosine score
                </span>
            </div>
            {vm.neighbors.length ? (
                <ol>
                    {vm.neighbors.map((neighbor) => (
                        <li key={neighbor.index}>
                            <PointRow vm={vm} index={neighbor.index} score={neighbor.score} copy={neighbor.copy} lines={1} />
                        </li>
                    ))}
                </ol>
            ) : (
                <p className="px-2.5 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                    A vector of zeros has no direction, so cosine cannot compare it with anything.
                </p>
            )}
        </section>
    );
    if (layout === "wide")
        return (
            <div className="grid min-h-0 grid-cols-[minmax(260px,0.9fr)_minmax(0,1.3fr)] gap-6">
                <div className="min-h-0 overflow-y-auto pr-1">{head}</div>
                <div className="min-h-0 overflow-y-auto">{list}</div>
            </div>
        );
    return (
        <div className="space-y-5">
            {head}
            <div className="-mx-2.5">{list}</div>
        </div>
    );
}

// The panel of a search ---------------------------------------------------------------------------------------------------------

export function SearchHead({ vm, onClose }: { vm: VectorMap; onClose?: () => void }) {
    const source = vm.searching ?? vm.search?.source;
    if (!source) return null;
    const result = vm.search;
    return (
        <div className="flex items-start gap-2">
            <div className="min-w-0 flex-1">
                <h3 className="text-[14px] font-semibold leading-[1.45]" style={{ color: g.text }}>
                    {source.kind === "sentence" ? `“${source.text}”` : "Similar to this note"}
                </h3>
                {source.kind === "point" ? (
                    <p className="mt-0.5 line-clamp-2 text-[12.5px] leading-[1.45]" style={{ color: g.soft }}>
                        {vm.ix.points[source.index].text}
                    </p>
                ) : null}
                <p className="mt-1 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                    {vm.searching
                        ? source.kind === "sentence"
                            ? `Embedding with ${vectorSearch.model}`
                            : "Searching the collection"
                        : result
                          ? `The best ${HITS} of ${fmt.int(TOTAL)}, found in\u00a0${result.embedMs + result.searchMs}\u00a0ms`
                          : null}
                </p>
            </div>
            {onClose ? <IconButton label="Clear the search" icon={X} size={26} onClick={onClose} /> : null}
        </div>
    );
}

export function SearchHits({ vm, lines = 2, size = "md" }: { vm: VectorMap; lines?: 1 | 2 | 3; size?: "md" | "lg" }) {
    if (!vm.search) return null;
    const { hits, scores } = vm.search;
    return (
        <ol aria-label={`The ${HITS} hits`}>
            {hits.map((index, rank) => (
                <li key={index}>
                    <PointRow vm={vm} index={index} rank={rank + 1} score={scores[index]} lines={lines} size={size} />
                </li>
            ))}
        </ol>
    );
}

export function searchTag(vm: VectorMap) {
    const source = vm.search?.source;
    const what = source?.kind === "sentence" ? `“${source.text}”` : "a note";
    return { kind: "points" as const, label: `activity_notes: ${HITS} hits`, detail: `Find similar to ${what}, with their scores and payloads` };
}

export function SearchPanel({ vm, layout = "column", onClose }: { vm: VectorMap; layout?: "column" | "wide"; onClose?: () => void }) {
    if (!vm.search && !vm.searching) return null;
    const close = onClose ?? (() => vm.clearSearch());
    if (vm.searching || !vm.search)
        return (
            <div>
                <SearchHead vm={vm} onClose={close} />
                <div className="mt-6 flex items-center gap-3 text-[13px]" style={{ color: g.soft }}>
                    <Working label="Searching" />
                    {vm.searching?.kind === "sentence" ? "The sentence goes to the project's model, then to Qdrant" : "Qdrant compares this note with every other"}
                </div>
            </div>
        );
    const chart = (
        <section aria-label="Scores">
            <ScoreHistogram vm={vm} height={layout === "wide" ? 96 : 80} />
        </section>
    );
    const actions = (
        <div className="flex flex-wrap items-center gap-2">
            <SendToAgent tagOf={() => searchTag(vm)} />
            <Button size="sm" tone="ghost" onClick={close}>
                Clear
            </Button>
        </div>
    );
    if (layout === "wide")
        return (
            <div className="grid h-full min-h-0 grid-cols-[minmax(280px,0.85fr)_minmax(0,1.3fr)] gap-7">
                <div className="flex min-h-0 flex-col gap-4 overflow-y-auto pr-1">
                    <SearchHead vm={vm} />
                    {chart}
                    {actions}
                </div>
                <div className="min-h-0 overflow-y-auto">
                    <SearchHits vm={vm} lines={1} />
                </div>
            </div>
        );
    return (
        <div className="space-y-4">
            <SearchHead vm={vm} onClose={close} />
            {chart}
            {actions}
            <div className="-mx-2.5">
                <SearchHits vm={vm} />
            </div>
        </div>
    );
}

// The panel of a lasso ------------------------------------------------------------------------------------------------------------

function download(name: string, type: string, text: string) {
    const url = URL.createObjectURL(new Blob([text], { type }));
    const link = document.createElement("a");
    link.href = url;
    link.download = name;
    link.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
}

export function lassoTag(count: number) {
    return { kind: "points" as const, label: `activity_notes: ${fmt.int(count)} points`, detail: "A lasso on the map, with their payloads" };
}

export function LassoActions({ vm }: { vm: VectorMap }) {
    const nav = useDataNav();
    const indices = vm.lasso?.indices ?? [];
    return (
        <div>
            <div className="flex flex-wrap items-center gap-2">
                <SendToAgent tagOf={() => lassoTag(indices.length)} />
                <MenuButton
                    label="Export the points"
                    width={220}
                    className="h-7 px-2.5 text-[12.5px] font-medium"
                    menu={(close) => (
                        <>
                            <MenuItem
                                hint="CSV"
                                onClick={() => {
                                    download("activity_notes-lasso.csv", "text/csv", asCsv(vm.ix, indices));
                                    close();
                                }}
                            >
                                Download as CSV
                            </MenuItem>
                            <MenuItem
                                hint="JSON"
                                onClick={() => {
                                    download("activity_notes-lasso.json", "application/json", asJson(vm.ix, indices));
                                    close();
                                }}
                            >
                                Download as JSON
                            </MenuItem>
                            <MenuItem
                                onClick={() => {
                                    void navigator.clipboard?.writeText(asMarkdown(vm.ix, indices));
                                    say(`Copied ${fmt.int(indices.length)} points as a Markdown table`);
                                    close();
                                }}
                            >
                                Copy as a Markdown table
                            </MenuItem>
                        </>
                    )}
                >
                    <Download size={13} strokeWidth={stroke} style={{ color: g.soft }} aria-hidden />
                    <span style={{ color: g.text }}>Export</span>
                </MenuButton>
                <Button size="sm" tone="ghost" icon={Trash2} disabled={!qdrant.edits} title="Edits are off for Qdrant Cloud">
                    Delete
                </Button>
            </div>
            {!qdrant.edits ? (
                <p className="mt-2 text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                    Delete waits for edits, which are off on this Remote connection.{" "}
                    <button
                        type="button"
                        onClick={() => nav.open("settings")}
                        className="underline decoration-[rgba(237,236,234,0.3)] underline-offset-2 transition-colors duration-150 hover:text-[var(--text)]"
                        style={{ color: g.soft }}
                    >
                        Connection settings
                    </button>
                </p>
            ) : null}
        </div>
    );
}

export function LassoSummary({ vm, onClose }: { vm: VectorMap; onClose?: () => void }) {
    const indices = vm.lasso?.indices ?? [];
    const parts = sportsOf(vm.ix, indices);
    const hidden = useMemo(() => (vm.lasso && vm.filtered ? countInside(vm) - indices.length : 0), [vm, indices.length]);
    return (
        <div>
            <div className="flex items-start gap-2">
                <div className="min-w-0 flex-1">
                    <h3 className="text-[14px] font-semibold" style={{ color: g.text }}>
                        {fmt.int(indices.length)} {indices.length === 1 ? "point" : "points"} in the lasso
                    </h3>
                    <p className="mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                        {hidden > 0 ? `${fmt.int(hidden)} more are hidden by the filter. ` : ""}Newest first.
                    </p>
                </div>
                {onClose ? <IconButton label="Clear the lasso" icon={X} size={26} onClick={onClose} /> : null}
            </div>
            {indices.length ? (
                <div className="mt-3">
                    <SplitBar label="Sports in the lasso" parts={parts.map((part) => ({ label: sportTypes[part.sport], share: part.count / indices.length, color: sportColor(part.sport) }))} />
                    <ul className="mt-2 flex flex-wrap gap-x-3 gap-y-1 text-[12px]" style={{ color: g.soft }}>
                        {parts.slice(0, 4).map((part) => (
                            <li key={part.sport} className="flex items-center gap-1.5">
                                <span className="size-[7px] rounded-full" style={{ background: sportColor(part.sport) }} />
                                {sportWord[sportTypes[part.sport]]}
                                <span className="tabular-nums" style={{ color: g.mute }}>
                                    {fmt.int(part.count)}
                                </span>
                            </li>
                        ))}
                    </ul>
                </div>
            ) : null}
        </div>
    );
}

function countInside(vm: VectorMap): number {
    if (!vm.lasso) return 0;
    let count = 0;
    const polygon = vm.lasso.polygon;
    for (let i = 0; i < vm.ix.n; i++) {
        const x = vm.ix.xs[i];
        const y = vm.ix.ys[i];
        let inside = false;
        for (let a = 0, b = polygon.length - 1; a < polygon.length; b = a++) {
            const [ax, ay] = polygon[a];
            const [bx, by] = polygon[b];
            if (ay > y !== by > y && x < ((bx - ax) * (y - ay)) / (by - ay) + ax) inside = !inside;
        }
        if (inside) count++;
    }
    return count;
}

export function LassoList({ vm, rowHeight = 64, lines = 2, className = "" }: { vm: VectorMap; rowHeight?: number; lines?: 1 | 2; className?: string }) {
    const indices = vm.lasso?.indices ?? [];
    if (!indices.length)
        return (
            <p className={`px-2.5 text-[13px] leading-[1.55] ${className}`} style={{ color: g.mute }}>
                The lasso holds no point that passes the filter. Draw a wider loop, or clear the filter.
            </p>
        );
    return <VirtualList className={className} label="Points in the lasso" count={indices.length} rowHeight={rowHeight} render={(at) => <PointRow vm={vm} index={indices[at]} lines={lines} />} />;
}

export function LassoPanel({ vm, onClose }: { vm: VectorMap; onClose?: () => void }) {
    if (!vm.lasso) return null;
    return (
        <div className="flex h-full min-h-0 flex-col">
            <LassoSummary vm={vm} onClose={onClose ?? (() => vm.drawLasso(null))} />
            <div className="mt-3.5">
                <LassoActions vm={vm} />
            </div>
            <LassoList vm={vm} className="-mx-2.5 mt-3 flex-1" />
        </div>
    );
}

// Small controls ----------------------------------------------------------------------------------------------------------------

export function LassoButton({ vm, size = 30 }: { vm: VectorMap; size?: number }) {
    return <IconButton label={vm.lassoMode ? "Stop drawing a lasso" : "Draw a lasso (L, or shift-drag)"} icon={Lasso} size={size} active={vm.lassoMode} onClick={() => vm.setLassoMode(!vm.lassoMode)} />;
}

export function ZoomButtons({ vm, direction = "row", size = 30 }: { vm: VectorMap; direction?: "row" | "column"; size?: number }) {
    return (
        <div className={`flex ${direction === "column" ? "flex-col" : "flex-row"} items-center gap-0.5`}>
            <IconButton label="Zoom in" icon={Plus} size={size} onClick={() => vm.api.current?.zoomBy(1.6)} />
            <IconButton label="Zoom out" icon={Minus} size={size} onClick={() => vm.api.current?.zoomBy(1 / 1.6)} />
            <IconButton label="Fit the whole map" icon={Maximize} size={size} onClick={() => vm.api.current?.fit()} />
        </div>
    );
}

/** What the lasso tool says while it is on. */
export function LassoHint({ vm, className = "" }: { vm: VectorMap; className?: string }) {
    if (!vm.lassoMode) return null;
    return (
        <div data-map-ui className={`flex items-center gap-2.5 rounded-[10px] py-1.5 pl-3 pr-1.5 text-[12.5px] ${className}`} style={glass} role="status">
            <Lasso size={14} strokeWidth={stroke} style={{ color: g.text }} aria-hidden />
            <span style={{ color: g.text }}>Draw around the points to list them</span>
            <Button size="sm" tone="ghost" onClick={() => vm.setLassoMode(false)}>
                Cancel
            </Button>
        </div>
    );
}

/** The groups found on the map, with their names; a click flies to one. */
export function GroupList({ vm, dense = false }: { vm: VectorMap; dense?: boolean }) {
    const max = Math.max(...vm.ix.groupCount);
    const order = noteGroups.map((group, index) => ({ group, index })).sort((a, b) => vm.ix.groupCount[b.index] - vm.ix.groupCount[a.index]);
    return (
        <ul className="space-y-px">
            {order.map(({ group, index }) => (
                <li key={group.id}>
                    <button
                        type="button"
                        onClick={() => vm.api.current?.flyTo(group.center[0], group.center[1], 3)}
                        className={`group flex w-full items-center gap-2.5 rounded-[7px] px-2 text-left transition-colors duration-150 hover:bg-[var(--tint)] ${dense ? "h-7" : "h-8"}`}
                    >
                        <span className="min-w-0 flex-1 truncate text-[13px]" style={{ color: g.text }}>
                            {group.name}
                        </span>
                        <span className="h-[4px] w-14 shrink-0 overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.06)" }}>
                            <span className="block h-full rounded-full" style={{ width: `${(vm.ix.groupCount[index] / max) * 100}%`, background: sportColor(sportTypes.indexOf(group.sport)) }} />
                        </span>
                        <span className="w-11 shrink-0 text-right text-[12px] tabular-nums" style={{ color: g.mute }}>
                            {fmt.int(vm.ix.groupCount[index])}
                        </span>
                    </button>
                </li>
            ))}
        </ul>
    );
}

export const namedText = "Found on the map by themselves, and named by the agent from ten notes of each.";

/** The empty state of a details panel: what a click, a lasso and a search do. */
export function PanelIntro({ vm }: { vm: VectorMap }) {
    const rows: [React.ReactNode, string][] = [
        ["Click a point", "Its payload, and lines to its 10 nearest neighbors with their scores."],
        [
            <span key="l" className="inline-flex items-center gap-1.5">
                Draw a lasso <Kbd>L</Kbd>
            </span>,
            "The list of the points it holds, to send, export or delete.",
        ],
        ["Find similar", `The ${HITS} best notes light up with their rank, over a histogram of the scores.`],
    ];
    return (
        <div className="space-y-4">
            {rows.map(([title, text], index) => (
                <div key={index}>
                    <p className="text-[13px] font-medium" style={{ color: g.text }}>
                        {title}
                    </p>
                    <p className="mt-0.5 text-[12.5px] leading-[1.5]" style={{ color: g.mute }}>
                        {text}
                    </p>
                </div>
            ))}
            <Button size="sm" icon={Sparkles} onClick={() => vm.find({ kind: "sentence", text: vectorSearch.text })}>
                Try “{vectorSearch.text}”
            </Button>
        </div>
    );
}

export type { SportType };
