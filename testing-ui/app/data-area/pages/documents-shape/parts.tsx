"use client";

// What the five variants of the Schema picture share: the page's state, the bar split by type, the charts of values,
// the small map, the documents a click keeps, and the header of the collection.

import { ChevronRight, X } from "lucide-react";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { Button, IconButton, Segmented, SendToAgent, Source, TagMark, fmt, g, mono, sendToAgent, useDataNav, useOnce } from "../../kit";
import { landRings, projection } from "./europe";
import {
    binFilter,
    collection,
    connection,
    docs,
    driftColor,
    driftFilter,
    focusOfState,
    matching,
    missingTone,
    partFilter,
    percent,
    sampleSize,
    shapeFields,
    shapeTag,
    typeColor,
    valueAt,
    valueFilter,
    type Bin,
    type BsonType,
    type DocFilter,
    type Field,
    type Part,
    type Place,
} from "./logic";

// The page's state --------------------------------------------------------------------------------------------------

export type ShapePage = {
    fields: Field[];
    filter: DocFilter | null;
    /** A second click on the same part clears the filter. */
    pick: (next: DocFilter | null) => void;
    focus: string | null;
    setFocus: (path: string | null) => void;
};

export function useShapePage(state: string | null, initialFocus: string | null = null): ShapePage {
    const fields = useOnce(shapeFields);
    const [filter, setFilter] = useState<DocFilter | null>(() => (state === "filtered" || state === "sent" ? driftFilter() : null));
    const [focus, setFocus] = useState<string | null>(() => focusOfState(state) ?? (state === "filtered" || state === "sent" ? driftFilter().path : initialFocus));
    const sent = useRef(false);
    useEffect(() => {
        if (state !== "sent" || sent.current) return;
        sent.current = true;
        sendToAgent(shapeTag(driftFilter()));
    }, [state]);
    const pick = useCallback((next: DocFilter | null) => setFilter((current) => (current && next && current.key === next.key ? null : next)), []);
    return { fields, filter, pick, focus, setFocus };
}

/** The width of an element, followed as it resizes, so the charts draw at their real size. */
export function useWidth<T extends HTMLElement>(): [React.RefObject<T | null>, number] {
    const ref = useRef<T>(null);
    const [width, setWidth] = useState(0);
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const observer = new ResizeObserver(() => setWidth(element.clientWidth));
        observer.observe(element);
        setWidth(element.clientWidth);
        return () => observer.disconnect();
    }, []);
    return [ref, width];
}

// The header -----------------------------------------------------------------------------------------------------

/** Documents or Schema: the two views of a collection. Documents opens its own page. */
export function ViewSwitch() {
    const nav = useDataNav();
    return (
        <Segmented
            label="View of the collection"
            size="sm"
            value="schema"
            onChange={(id) => (id === "documents" ? nav.open("documents") : undefined)}
            options={[
                { id: "documents", label: "Documents" },
                { id: "schema", label: "Schema" },
            ]}
        />
    );
}

export function CollectionName({ size = "md" }: { size?: "sm" | "md" }) {
    return (
        <h2 className={`flex min-w-0 items-baseline gap-1.5 ${size === "md" ? "text-[15px]" : "text-[14px]"}`}>
            <span className="shrink-0" style={{ color: g.mute }}>
                {connection.name}
            </span>
            <span aria-hidden style={{ color: g.faint }}>
                /
            </span>
            <span className="truncate font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                {collection.name}
            </span>
        </h2>
    );
}

export function ConnectionLine({ className = "" }: { className?: string }) {
    return (
        <div className={`flex min-w-0 items-center gap-3 ${className}`}>
            <TagMark tag={connection.tag} size="sm" />
            <Source connection={connection} className="truncate" />
        </div>
    );
}

/** "28 fields, from a sample of 1,000 documents": how much the picture is made of. */
export const fieldsWords = (count: number) => `${count} fields, from a sample of ${fmt.int(sampleSize)} documents`;
export const sizeWords = `${fmt.int(collection.documents)} documents, ${fmt.bytes(collection.bytes)}`;

export function ShapeToAgent({ filter, tone = "quiet", children }: { filter: DocFilter | null; tone?: "quiet" | "primary" | "ghost"; children?: React.ReactNode }) {
    return (
        <SendToAgent tagOf={() => shapeTag(filter)} production={connection.tag === "production"} tone={tone}>
            {children}
        </SendToAgent>
    );
}

/** The colors of the types the sample has, and orange, which only means a field that changes type. */
export function TypeLegend({ fields, className = "" }: { fields: Field[]; className?: string }) {
    const present = useMemo(() => {
        const seen = new Set<BsonType>();
        for (const field of fields) for (const item of field.types) seen.add(item.type);
        return (Object.keys(typeColor) as BsonType[]).filter((type) => seen.has(type));
    }, [fields]);
    return (
        <ul className={`flex flex-wrap items-center gap-x-3.5 gap-y-1 text-[12px] ${className}`} aria-label="Types">
            {present.map((type) => (
                <li key={type} className="flex items-center gap-1.5">
                    <span aria-hidden className="size-[7px] rounded-[2px]" style={{ background: typeColor[type] }} />
                    <span className={mono} style={{ color: g.soft }}>
                        {type}
                    </span>
                </li>
            ))}
            <li className="flex items-center gap-1.5">
                <span aria-hidden className="size-[7px] rounded-[2px]" style={{ background: driftColor }} />
                <span style={{ color: g.soft }}>changes type</span>
            </li>
        </ul>
    );
}

// A field ----------------------------------------------------------------------------------------------------------

/** A dotted path: the parents quiet, the name in full. The name of a field that changes type is orange. */
export function FieldPath({ field, size = 13, full = true, className = "" }: { field: Field; size?: number; full?: boolean; className?: string }) {
    const prefix = full && field.parent ? `${field.parent}.` : "";
    return (
        <span translate="no" className={`${mono} min-w-0 truncate ${className}`} style={{ fontSize: size }} title={field.path}>
            {prefix ? <span style={{ color: g.mute }}>{prefix}</span> : null}
            <span style={{ color: field.drift ? driftColor : g.text }}>{field.name}</span>
        </span>
    );
}

const partWords = (field: Field, part: Part) => (part.kind === "missing" ? `${field.path} is missing in ${docs(part.count)}, ${percent(part.share)}` : `${field.path} is ${part.label} in ${docs(part.count)}, ${percent(part.share)}`);

/**
 * The bar of a field: one part per type and one for the documents without it, the whole bar being the 1,000 of the
 * sample. Thin, rounded, 2 px of surface between parts. A click on a part keeps the documents of that part.
 */
export function TypeBar({ field, filter, onPick, height = 6, className = "" }: { field: Field; filter: DocFilter | null; onPick?: (filter: DocFilter) => void; height?: number; className?: string }) {
    const lit = filter?.path === field.path ? filter.partId : null;
    const share = (part: Part) => `calc(${part.share * 100}% - ${((field.parts.length - 1) * 2) / field.parts.length}px)`;
    const fill = (part: Part, index: number) => {
        const first = index === 0;
        const last = index === field.parts.length - 1;
        return (
            <span
                className={`block w-full transition-[opacity,filter] duration-150 ${onPick ? "group-hover/part:brightness-125" : ""} ${first ? "rounded-l-full" : "rounded-l-[1px]"} ${last ? "rounded-r-full" : "rounded-r-[1px]"}`}
                style={{ height, background: part.kind === "missing" ? (lit === part.id ? "rgba(255,255,255,0.2)" : missingTone) : part.color, opacity: lit !== null && lit !== part.id ? 0.28 : 1 }}
            />
        );
    };
    // Without a click to offer, the bar is a picture: no buttons, so it can sit inside a row that is itself a button.
    if (!onPick)
        return (
            <span role="img" aria-label={field.parts.map((part) => partWords(field, part)).join(". ")} className={`flex w-full items-center ${className}`} style={{ gap: 2 }}>
                {field.parts.map((part, index) => (
                    <span key={part.id} className="flex shrink-0" style={{ width: share(part), minWidth: 3 }}>
                        {fill(part, index)}
                    </span>
                ))}
            </span>
        );
    return (
        <div role="group" aria-label={`Types of ${field.path}`} className={`flex w-full items-center ${className}`} style={{ gap: 2 }}>
            {field.parts.map((part, index) => (
                <button
                    key={part.id}
                    type="button"
                    onClick={(event) => {
                        event.stopPropagation();
                        onPick(partFilter(field, part));
                    }}
                    aria-label={`${partWords(field, part)}. Show these documents`}
                    aria-pressed={lit === part.id}
                    title={partWords(field, part)}
                    className="group/part relative flex shrink-0 cursor-pointer items-center py-[5px]"
                    style={{ width: share(part), minWidth: 4 }}
                >
                    {fill(part, index)}
                </button>
            ))}
        </div>
    );
}

/** The types in words, with their color and share. The orange part is a button too, the easy way to its documents. */
export function TypeWords({ field, filter, onPick, missing = false, className = "" }: { field: Field; filter: DocFilter | null; onPick?: (filter: DocFilter) => void; missing?: boolean; className?: string }) {
    const parts = field.parts.filter((part) => part.kind === "type" || missing);
    return (
        <span className={`inline-flex flex-wrap items-center gap-x-3 gap-y-0.5 text-[12px] ${className}`}>
            {parts.map((part) => {
                const on = filter?.partId === part.id;
                const body = (
                    <>
                        <span aria-hidden className="size-[7px] shrink-0 rounded-[2px]" style={{ background: part.kind === "missing" ? "rgba(255,255,255,0.16)" : part.color }} />
                        <span className={part.kind === "missing" ? "" : mono} style={{ color: part.drift ? driftColor : g.soft }}>
                            {part.label}
                        </span>
                        <span className="tabular-nums" style={{ color: part.drift ? driftColor : g.mute }}>
                            {percent(part.share)}
                        </span>
                    </>
                );
                return part.drift && onPick ? (
                    <button
                        key={part.id}
                        type="button"
                        aria-pressed={on}
                        onClick={(event) => {
                            event.stopPropagation();
                            onPick(partFilter(field, part));
                        }}
                        className="-mx-1 inline-flex items-center gap-1.5 rounded-[5px] px-1 decoration-[rgba(242,166,90,0.5)] underline-offset-[3px] transition-colors duration-150 hover:bg-[rgba(242,166,90,0.1)] hover:underline"
                        style={{ background: on ? "rgba(242,166,90,0.14)" : undefined }}
                    >
                        {body}
                    </button>
                ) : (
                    <span key={part.id} className="inline-flex items-center gap-1.5">
                        {body}
                    </span>
                );
            })}
        </span>
    );
}

/** How often a field is there. `onlyMissing` says nothing for a field in every document, where the full bar says it. */
export function PresenceWords({ field, className = "", onlyMissing = false }: { field: Field; className?: string; onlyMissing?: boolean }) {
    const missing = field.present < sampleSize;
    if (onlyMissing && !missing) return null;
    return (
        <span className={`text-[12px] tabular-nums ${className}`} style={{ color: missing ? g.soft : g.mute }}>
            {missing ? `Missing in ${percent(1 - field.presence)}` : "In every document"}
        </span>
    );
}

/** The sentence of a field that changes type: what it is, and why it matters to a query. */
export function DriftSentence({ field, className = "" }: { field: Field; className?: string }) {
    if (!field.drift) return null;
    const { main, odd, mainCount, oddCount, examples } = field.drift;
    return (
        <p className={`text-[13px] leading-[1.6] ${className}`} style={{ color: g.soft }}>
            <span className={mono} style={{ color: g.text }}>
                {field.path}
            </span>{" "}
            is {main === "int" ? "an" : "a"} <span className={mono}>{main}</span> in {fmt.int(mainCount)} documents and a{" "}
            <span className={mono} style={{ color: driftColor }}>
                {odd}
            </span>{" "}
            in {fmt.int(oddCount)}, like{" "}
            <span className={mono} style={{ color: g.text }}>
                {examples[0]}
            </span>
            . A range query on it, like <span className={mono}>{`{ "$gt": … }`}</span>, skips the {odd}s.
        </p>
    );
}

// The values of a field ---------------------------------------------------------------------------------------------

export type ChartSize = "sm" | "md" | "lg";
const columnHeight: Record<ChartSize, number> = { sm: 40, md: 60, lg: 116 };

/** The color a field's values are drawn in: the color of its main type. */
export const valueColor = (field: Field) => typeColor[field.types[0].type];

/**
 * Columns over numbers or time: a histogram, a timeline. Hover or focus a column to read it; a click keeps its
 * documents. `extra` is one more column after a gap, for the values that are not numbers at all.
 */
export function Columns({
    bins,
    color,
    size,
    lit,
    onPick,
    extra,
    label,
    caption,
    axis,
}: {
    bins: Bin[];
    axis: [string, string];
    color: string;
    size: ChartSize;
    lit: number | null;
    onPick?: (bin: Bin) => void;
    extra?: { label: string; count: number; color: string; on: boolean; onPick?: () => void };
    label: string;
    caption: string;
}) {
    const [hover, setHover] = useState<number | null>(null);
    const max = Math.max(...bins.map((bin) => bin.count), extra?.count ?? 0, 1);
    const height = columnHeight[size];
    const gap = bins.length > 30 ? 1 : 2;
    const read = hover === -1 && extra ? `${extra.label}: ${docs(extra.count)}` : hover !== null && hover >= 0 ? `${bins[hover].readout}: ${docs(bins[hover].count)}` : null;
    const top = niceTop(max);
    // The values that are not numbers stand apart, in a slot of their own after the axis.
    const extraSlot = 56;
    return (
        <div className="min-w-0">
            <div className="relative flex items-end" style={{ height }} role="group" aria-label={`${label}. ${caption}`}>
                {size === "lg" ? (
                    <>
                        <span aria-hidden className="pointer-events-none absolute inset-x-0 top-0 h-px" style={{ background: "rgba(255,255,255,0.05)" }} />
                        <span aria-hidden className="pointer-events-none absolute right-0 -translate-y-full pb-0.5 text-[11px] tabular-nums" style={{ top: 0, color: g.mute }}>
                            {fmt.int(top)}
                        </span>
                    </>
                ) : null}
                <div className="flex h-full min-w-0 flex-1 items-end" style={{ gap }}>
                    {bins.map((bin, index) => {
                        const on = lit === bin.from;
                        const dim = lit !== null && !on;
                        return (
                            <button
                                key={bin.from}
                                type="button"
                                disabled={!onPick || bin.count === 0}
                                onMouseEnter={() => setHover(index)}
                                onMouseLeave={() => setHover(null)}
                                onFocus={() => setHover(index)}
                                onBlur={() => setHover(null)}
                                onClick={(event) => {
                                    event.stopPropagation();
                                    onPick?.(bin);
                                }}
                                aria-label={`${bin.readout}: ${docs(bin.count)}`}
                                aria-pressed={on}
                                className="flex h-full min-w-0 flex-1 items-end enabled:cursor-pointer"
                            >
                                <span
                                    className="block w-full rounded-t-[2px] transition-opacity duration-150"
                                    style={{ height: bin.count ? `${Math.max(3, (bin.count / top) * 100)}%` : 0, background: color, opacity: dim ? 0.25 : hover === index || on ? 1 : 0.74 }}
                                />
                            </button>
                        );
                    })}
                </div>
                {extra ? (
                    <span className="flex h-full shrink-0 items-end justify-center" style={{ width: extraSlot }}>
                        <button
                            type="button"
                            disabled={!extra.onPick}
                            onMouseEnter={() => setHover(-1)}
                            onMouseLeave={() => setHover(null)}
                            onFocus={() => setHover(-1)}
                            onBlur={() => setHover(null)}
                            onClick={(event) => {
                                event.stopPropagation();
                                extra.onPick?.();
                            }}
                            aria-label={`${extra.label}: ${docs(extra.count)}. Show these documents`}
                            aria-pressed={extra.on}
                            className="group/extra flex h-full items-end enabled:cursor-pointer"
                            style={{ width: Math.max(10, Math.min(18, 260 / bins.length)) }}
                        >
                            <span className="block w-full rounded-t-[2px] transition-[filter] duration-150 group-hover/extra:brightness-110" style={{ height: `${Math.max(4, (extra.count / top) * 100)}%`, background: extra.color }} />
                        </button>
                    </span>
                ) : null}
            </div>
            <div aria-hidden className="h-px" style={{ background: "rgba(255,255,255,0.09)", marginRight: extra ? extraSlot : 0 }} />
            <div className="mt-1.5 flex h-4 items-baseline text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                {read ? (
                    <span className="truncate" style={{ color: g.text }}>
                        {read}
                    </span>
                ) : (
                    <>
                        <span className="shrink-0">{axis[0]}</span>
                        <span className="min-w-0 flex-1" />
                        <span className="shrink-0">{axis[1]}</span>
                        {extra ? (
                            <span className={`shrink-0 text-center ${mono}`} style={{ color: driftColor, width: extraSlot }}>
                                {extra.label}
                            </span>
                        ) : null}
                    </>
                )}
            </div>
        </div>
    );
}

function niceTop(max: number): number {
    const power = 10 ** Math.floor(Math.log10(max));
    for (const m of [1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10]) if (m * power >= max) return m * power;
    return max;
}

/** The most common values, as bars with their counts. A click keeps the documents with that value. */
export function TopValues({ field, filter, onPick, rows = 5, dense = false }: { field: Field; filter: DocFilter | null; onPick?: (filter: DocFilter) => void; rows?: number; dense?: boolean }) {
    if (field.values.kind !== "top") return null;
    const { values, others, otherCount } = field.values;
    const max = Math.max(...values.map((value) => value.count));
    const color = valueColor(field);
    return (
        <div className="min-w-0">
            <ul className={dense ? "space-y-0" : "space-y-px"}>
                {values.slice(0, rows).map((value) => {
                    const on = filter?.path === field.path && filter.value === value.value;
                    return (
                        <li key={value.value}>
                            <button
                                type="button"
                                disabled={!onPick}
                                onClick={(event) => {
                                    event.stopPropagation();
                                    onPick?.(valueFilter(field, value.value, value.raw, value.count));
                                }}
                                aria-pressed={on}
                                aria-label={`${field.path} is ${value.value} in ${docs(value.count)}. Show these documents`}
                                className={`grid w-full grid-cols-[minmax(0,44%)_minmax(0,1fr)_52px] items-center gap-3 rounded-[6px] px-1.5 text-left transition-colors duration-150 enabled:hover:bg-[var(--tint)] ${dense ? "h-[22px]" : "h-6"}`}
                                style={{ background: on ? "rgba(255,255,255,0.07)" : undefined }}
                            >
                                <span className={`${mono} truncate text-[12px]`} style={{ color: g.text }} title={value.value}>
                                    {value.value}
                                </span>
                                <span className="h-[5px] overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.045)" }}>
                                    <span className="block h-full rounded-full" style={{ width: `${(value.count / max) * 100}%`, background: color, opacity: filter?.path === field.path && filter.value && !on ? 0.3 : 0.9 }} />
                                </span>
                                <span className="text-right text-[12px] tabular-nums" style={{ color: g.mute }}>
                                    {fmt.int(value.count)}
                                </span>
                            </button>
                        </li>
                    );
                })}
            </ul>
            {others > 0 || values.length > rows ? (
                <p className="mt-1 px-1.5 text-[12px]" style={{ color: g.mute }}>
                    {others + Math.max(0, values.length - rows)} more {others + Math.max(0, values.length - rows) === 1 ? "value" : "values"} in {docs(otherCount + values.slice(rows).reduce((sum, value) => sum + value.count, 0))}
                </p>
            ) : null}
        </div>
    );
}

/** A small map of Western Europe with a circle per place, its area by count. The places beyond it, in words. */
export function PlaceMap({ field, maxWidth = 520, labels = 4 }: { field: Field; maxWidth?: number; labels?: number }) {
    const [ref, measured] = useWidth<HTMLDivElement>();
    const [hover, setHover] = useState<Place | null>(null);
    if (field.values.kind !== "places") return null;
    const { places, elsewhere, count } = field.values;
    const width = Math.min(maxWidth, measured || maxWidth);
    const map = projection(width);
    const most = places[0]?.count ?? 1;
    const radius = (n: number) => Math.max(2.5, Math.sqrt(n / most) * width * 0.052);
    const named = new Set(places.slice(0, labels).map((place) => place.name));
    // Which side each label sits on, so neighbors never collide.
    const side: Record<string, "left" | "right"> = { London: "left", Lyon: "left", Bordeaux: "left", Nantes: "left", Lisbon: "right", Toulouse: "left" };
    const color = typeColor.array;
    return (
        <div ref={ref} className="min-w-0">
            {measured ? (
                <svg width={map.width} height={map.height} viewBox={`0 0 ${map.width} ${map.height}`} role="img" aria-label={`Where ${field.path} starts: ${places.map((place) => `${place.name} ${place.count}`).join(", ")}`} className="block overflow-hidden rounded-[10px]" style={{ background: "rgba(255,255,255,0.018)" }}>
                    {landRings.map((ring, index) => (
                        <path key={index} d={map.path(ring)} fill="rgba(255,255,255,0.055)" stroke="rgba(255,255,255,0.08)" strokeWidth={0.75} strokeLinejoin="round" />
                    ))}
                    {[...places].reverse().map((place) => {
                        const x = map.x(place.lon);
                        const y = map.y(place.lat);
                        const r = radius(place.count);
                        const on = hover?.name === place.name;
                        return (
                            <g key={place.name} onMouseEnter={() => setHover(place)} onMouseLeave={() => setHover(null)}>
                                <circle cx={x} cy={y} r={Math.max(r + 5, 10)} fill="transparent" />
                                <circle cx={x} cy={y} r={r} fill={color} fillOpacity={on ? 1 : 0.78} stroke="#1E1E1D" strokeWidth={1.5} />
                            </g>
                        );
                    })}
                    {places
                        .filter((place) => named.has(place.name))
                        .map((place) => {
                            const left = side[place.name] === "left";
                            const r = radius(place.count);
                            return (
                                <text key={place.name} x={map.x(place.lon) + (left ? -r - 5 : r + 5)} y={map.y(place.lat) + 4} textAnchor={left ? "end" : "start"} fontSize={11.5} fill={g.soft} style={{ paintOrder: "stroke" }} stroke="#1E1E1D" strokeWidth={3} strokeLinejoin="round" className="pointer-events-none">
                                    {place.name}
                                </text>
                            );
                        })}
                </svg>
            ) : (
                <div style={{ height: projection(maxWidth).height }} />
            )}
            <p className="mt-2 text-[11.5px] leading-[1.5]" style={{ color: hover ? g.text : g.mute }}>
                {hover
                    ? `${hover.name}: ${docs(hover.count)}`
                    : `${fmt.int(count)} starting points. Beyond the map: ${elsewhere.map((place) => `${place.count} in ${place.name}`).join(", ").replace(/, ([^,]*)$/, " and $1")}.`}
            </p>
        </div>
    );
}

/** The values of a field, drawn by what they are. */
export function ValuesChart({ field, size, filter, onPick, mapWidth }: { field: Field; size: ChartSize; filter: DocFilter | null; onPick?: (filter: DocFilter) => void; mapWidth?: number }) {
    const values = field.values;
    const lit = filter?.path === field.path ? filter.binFrom : null;
    if (values.kind === "numbers" || values.kind === "dates") {
        const driftPart = field.parts.find((part) => part.drift);
        return (
            <Columns
                bins={values.bins}
                color={valueColor(field)}
                size={size}
                lit={lit}
                label={`Values of ${field.path}`}
                caption={values.range}
                axis={values.axis}
                onPick={onPick ? (bin) => onPick(binFilter(field, bin)) : undefined}
                extra={
                    driftPart && field.drift
                        ? { label: field.drift.odd, count: driftPart.count, color: driftColor, on: filter?.partId === driftPart.id, onPick: onPick ? () => onPick(partFilter(field, driftPart)) : undefined }
                        : undefined
                }
            />
        );
    }
    if (values.kind === "top") return <TopValues field={field} filter={filter} onPick={onPick} rows={size === "sm" ? 3 : 5} dense={size === "sm"} />;
    if (values.kind === "places") return <PlaceMap field={field} maxWidth={mapWidth ?? (size === "lg" ? 560 : size === "md" ? 360 : 280)} labels={size === "sm" ? 3 : 5} />;
    if (values.kind === "unique")
        return (
            <p className="text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                Every value is different.{" "}
                <span className={`${mono} text-[12px]`} style={{ color: g.mute }}>
                    {values.examples[0]}
                </span>
            </p>
        );
    if (values.kind === "single")
        return (
            <p className="min-w-0 text-[12.5px] leading-[1.6]" style={{ color: g.soft }}>
                The same in all {fmt.int(values.count)}:{" "}
                <span className={`${mono} break-all text-[12px]`} style={{ color: g.text }}>
                    {values.value}
                </span>
            </p>
        );
    return (
        <p className="text-[12.5px] leading-[1.6]" style={{ color: g.mute }}>
            An object of {values.children.length} fields:{" "}
            <span className={`${mono} text-[12px]`} style={{ color: g.soft }}>
                {values.children.map((path) => path.slice(path.lastIndexOf(".") + 1)).join(", ")}
            </span>
        </p>
    );
}

/** One line under a chart, for the facts a chart cannot carry: distinct values, the range. */
export function ValuesFact({ field }: { field: Field }) {
    const values = field.values;
    const text =
        values.kind === "numbers"
            ? `${values.range}. ${fmt.int(values.distinct)} distinct values.`
            : values.kind === "dates"
              ? `${values.range}.`
              : values.kind === "top"
                ? `${fmt.int(values.distinct)} distinct values.`
                : values.kind === "unique"
                  ? `${fmt.int(values.count)} distinct values.`
                  : null;
    return text ? (
        <p className="text-[12px]" style={{ color: g.mute }}>
            {text}
        </p>
    ) : null;
}

// The documents a filter keeps --------------------------------------------------------------------------------------

type Doc = Record<string, unknown>;

function inline(value: unknown): string {
    if (value === null) return "null";
    if (Array.isArray(value)) return `[${value.map(inline).join(", ")}]`;
    if (typeof value === "object") {
        if ("$date" in value) return fmt.local(String((value as { $date: string }).$date));
        if ("$oid" in value) return `ObjectId("${String((value as { $oid: string }).$oid)}")`;
        return `{ ${Object.entries(value as Doc)
            .map(([key, item]) => `${key}: ${inline(item)}`)
            .join(", ")} }`;
    }
    return JSON.stringify(value);
}

const isObject = (value: unknown): value is Doc => value !== null && typeof value === "object" && !Array.isArray(value) && !("$date" in value) && !("$oid" in value);

function DocRows({ value, prefix, depth, path, tone, open, toggle }: { value: Doc; prefix: string; depth: number; path: string; tone: "drift" | "match"; open: Set<string>; toggle: (key: string) => void }) {
    return (
        <>
            {Object.entries(value).map(([key, item]) => {
                const here = prefix + key;
                if (depth === 0 && (key === "_id" || key === "received_at")) return null;
                const hit = here === path;
                const nested = isObject(item);
                const unfolded = nested && open.has(here);
                const date = item !== null && typeof item === "object" && "$date" in item ? String((item as { $date: string }).$date) : null;
                return (
                    <div key={here}>
                        <div className="flex min-w-0 items-start gap-3 rounded-[5px] px-1.5" style={{ background: hit ? (tone === "drift" ? "rgba(242,166,90,0.12)" : "rgba(255,255,255,0.07)") : undefined }}>
                            <span className="w-[150px] shrink-0 truncate" style={{ color: hit && tone === "drift" ? driftColor : g.mute, paddingLeft: depth * 12 }}>
                                {key}
                            </span>
                            {nested ? (
                                <button type="button" onClick={() => toggle(here)} aria-expanded={unfolded} className="flex min-w-0 flex-1 items-center gap-1 rounded-[4px] text-left hover:text-[var(--text)]" style={{ color: g.soft }}>
                                    <ChevronRight size={12} strokeWidth={2} className="shrink-0 transition-transform duration-150" style={{ transform: unfolded ? "rotate(90deg)" : undefined, color: g.mute }} aria-hidden />
                                    <span className="min-w-0 truncate">{unfolded ? `${Object.keys(item).length} fields` : inline(item)}</span>
                                </button>
                            ) : (
                                <span className="min-w-0 flex-1 truncate" title={date ? fmt.utc(date) : undefined} style={{ color: hit && tone === "drift" ? driftColor : item === null ? g.faint : g.text }}>
                                    {inline(item)}
                                </span>
                            )}
                        </div>
                        {unfolded ? <DocRows value={item} prefix={`${here}.`} depth={depth + 1} path={path} tone={tone} open={open} toggle={toggle} /> : null}
                    </div>
                );
            })}
        </>
    );
}

/** A document as a card: its id and arrival on top, its fields below, nested objects folded but the one that matters. */
export function DocCard({ doc, filter }: { doc: Doc; filter: DocFilter }) {
    const [open, setOpen] = useState<Set<string>>(() => {
        const parts = filter.path.split(".");
        return new Set(parts.slice(0, -1).map((_, index) => parts.slice(0, index + 1).join(".")));
    });
    const toggle = useCallback((key: string) => setOpen((current) => {
        const next = new Set(current);
        if (next.has(key)) next.delete(key);
        else next.add(key);
        return next;
    }), []);
    const id = (doc._id as { $oid?: string } | undefined)?.$oid ?? "";
    const received = (doc.received_at as { $date?: string } | undefined)?.$date ?? "";
    const missing = valueAt(doc, filter.path) === undefined;
    return (
        <article translate="no" className="rounded-[10px] px-2 pb-2 pt-2.5 [contain-intrinsic-size:auto_220px] [content-visibility:auto]" style={{ background: "rgba(255,255,255,0.03)" }}>
            <header className="flex items-baseline gap-3 px-1.5 pb-1.5">
                <span className={`${mono} min-w-0 truncate text-[11.5px]`} style={{ color: g.mute }}>
                    {String(id)}
                </span>
                {received ? (
                    <span className="ml-auto shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }} title={fmt.utc(received)}>
                        {fmt.local(received)}
                    </span>
                ) : null}
            </header>
            <div className={`${mono} text-[12px] leading-[20px]`}>
                <DocRows value={doc} prefix="" depth={0} path={filter.path} tone={filter.drift ? "drift" : "match"} open={open} toggle={toggle} />
                {missing ? (
                    <div className="flex gap-3 rounded-[5px] px-1.5" style={{ background: "rgba(255,255,255,0.05)" }}>
                        <span className="w-[150px] shrink-0 truncate" style={{ color: g.mute }}>
                            {filter.path}
                        </span>
                        <span className="font-system italic" style={{ color: g.mute }}>
                            not in this document
                        </span>
                    </div>
                ) : null}
            </div>
        </article>
    );
}

/** The query a filter writes, as the query bar of the Documents view would show it. */
export function QueryLine({ filter, className = "" }: { filter: DocFilter; className?: string }) {
    return (
        <code translate="no" className={`${mono} block truncate rounded-[8px] px-2.5 py-1.5 text-[12px] ${className}`} title={filter.query} style={{ background: "rgba(255,255,255,0.045)", color: g.soft }}>
            {filter.query}
        </code>
    );
}

/** The documents a filter keeps, from the whole collection: 200 at a time, as the Documents view reads them. */
export function DocumentList({ filter, className = "", gap = "gap-2" }: { filter: DocFilter; className?: string; gap?: string }) {
    const matches = useMemo(() => matching(filter), [filter]);
    const [shown, setShown] = useState(200);
    useEffect(() => setShown(200), [filter]);
    return (
        <div className={`flex flex-col ${gap} ${className}`}>
            {matches.docs.slice(0, shown).map((doc, index) => (
                <DocCard key={`${filter.key}:${index}`} doc={doc} filter={filter} />
            ))}
            {matches.total > shown ? (
                <div className="flex items-center justify-center gap-3 py-3">
                    <span className="text-[12px]" style={{ color: g.mute }}>
                        {fmt.int(shown)} of {fmt.int(matches.total)}
                    </span>
                    <Button size="sm" onClick={() => setShown((count) => count + 200)}>
                        Load more
                    </Button>
                </div>
            ) : (
                <p className="py-3 text-center text-[12px]" style={{ color: g.mute }}>
                    All {docs(matches.total)}
                </p>
            )}
        </div>
    );
}

/** What a filter keeps, in a sentence and in numbers: the whole collection, then the sample. */
export function MatchCount({ filter, className = "" }: { filter: DocFilter; className?: string }) {
    const matches = useMemo(() => matching(filter), [filter]);
    return (
        <p className={`text-[12.5px] tabular-nums ${className}`} style={{ color: g.soft }}>
            {docs(matches.total)} in the collection, {fmt.int(matches.inSample)} of them in the sample
        </p>
    );
}

/** The head of the documents of a filter: what it keeps, the query, the counts, "Send to agent" and a way out. */
export function FilterHead({ filter, onClose, className = "" }: { filter: DocFilter; onClose: () => void; className?: string }) {
    return (
        <div className={className}>
            <div className="flex items-start gap-2">
                <h3 className="min-w-0 flex-1 pt-1 text-[14px] font-semibold tracking-[-0.005em]" style={{ color: g.text }}>
                    <FilterTitle filter={filter} />
                </h3>
                <ShapeToAgent filter={filter} />
                <IconButton label="Clear the filter" icon={X} onClick={onClose} />
            </div>
            <QueryLine filter={filter} className="mt-2.5" />
            <MatchCount filter={filter} className="mt-2" />
        </div>
    );
}

/** "event_time is a string", with the path in the code face and the drift in orange. */
export function FilterTitle({ filter }: { filter: DocFilter }) {
    const rest = filter.title.slice(filter.path.length);
    return (
        <>
            <span className={`${mono} text-[13px] font-medium`} style={{ color: filter.drift ? driftColor : g.text }}>
                {filter.path}
            </span>
            <span>{rest}</span>
        </>
    );
}
