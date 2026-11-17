"use client";

// The pieces the five variants of Search are made of: the hit and its highlights, the score bar split into its rules,
// "Why this hit", the facets, Compare, the settings, the indexes with their health and shards. Each variant arranges
// them in its own way; the words, the numbers and the data stay the same.

import { ArrowDown, ArrowUp, ChevronDown, ChevronRight, Database, Minus, Plus, RotateCcw, Search, Settings2, X } from "lucide-react";
import { Fragment, useEffect, useLayoutEffect, useRef, useState } from "react";
import { elasticNodes, meiliSettings, searchExamples } from "../../data";
import { Badge, Button, CodeBlock, Facts, IconButton, MenuButton, MenuItem, MenuLabel, Meter, SendToAgent, Segmented, Switch, TagMark, Working, fmt, g, hues, mono, stroke, useDataNav } from "../../kit";
import {
    clusterHealth,
    cropAround,
    decidingPart,
    decidingRule,
    esExplain,
    esIndexSettings,
    esMapping,
    facetTitle,
    marksIn,
    meiliScoreDetails,
    meiliSettingsOf,
    monthsOf,
    requestOf,
    ruleFact,
    ruleIds,
    ruleName,
    shardCopies,
    textOf,
    titleOf,
    whyBelow,
    wordsInFacets,
    type ExplainNode,
    type Health,
    type Hit,
    type IndexDef,
    type RuleId,
    type SearchField,
    type Term,
} from "./logic";
import type { SearchPage, View } from "./use-search";

// Tones ---------------------------------------------------------------------------------------------------------------------

/** One hue per ranking rule, in the order of the rules: the score bar reads left to right like rankingRules. */
export const ruleColor: Record<RuleId, string> = { words: hues[0], typo: hues[1], proximity: hues[2], attribute: hues[3], exactness: hues[4] };
/** For Elasticsearch, one hue per searchable field, in the order of the index's fields. */
export const fieldColor = (index: IndexDef, field: string) => hues[Math.max(0, index.searchable.findIndex((item) => item.field === field)) % hues.length];
export const healthColor: Record<Health, string> = { green: g.green, yellow: "#E8C468", red: g.red };
const markStyle = { color: g.match, background: "rgba(157,189,255,0.13)" };

/** The width of a box, followed as it changes: a variant folds its side panels when the dock is narrow. */
export function useWidth<T extends HTMLElement>(): [React.RefObject<T | null>, number] {
    const ref = useRef<T>(null);
    const [width, setWidth] = useState(1400);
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

// Text ----------------------------------------------------------------------------------------------------------------------

/** A text with its matched words drawn as marks, as the store's `_formatted` highlights them. */
export function Marked({ text, marks, className = "" }: { text: string; marks: [number, number][]; className?: string }) {
    if (!marks.length) return <span className={className}>{text}</span>;
    const parts: React.ReactNode[] = [];
    let at = 0;
    marks.forEach(([from, to], i) => {
        if (from > at) parts.push(<Fragment key={`t${i}`}>{text.slice(at, from)}</Fragment>);
        parts.push(
            <mark key={`m${i}`} className="rounded-[3px] px-[1px]" style={markStyle}>
                {text.slice(from, to)}
            </mark>,
        );
        at = to;
    });
    if (at < text.length) parts.push(<Fragment key="end">{text.slice(at)}</Fragment>);
    return <span className={className}>{parts}</span>;
}

/** A sentence where `field` names are set in the code face. */
export function Sentence({ text, className = "" }: { text: string; className?: string }) {
    return (
        <span className={className}>
            {text.split(/(`[^`]+`)/).map((part, i) =>
                part.startsWith("`") ? (
                    <code key={i} className={`${mono} rounded-[4px] px-1 py-px text-[0.92em]`} style={{ background: "rgba(255,255,255,0.065)", color: g.text }}>
                        {part.slice(1, -1)}
                    </code>
                ) : (
                    <Fragment key={i}>{part}</Fragment>
                ),
            )}
        </span>
    );
}

const typosOn = (page: SearchPage, field: string) => page.engine === "elastic" || !meiliSettings.typoTolerance.disableOnAttributes.includes(field);
const searchableField = (page: SearchPage, field: string) => page.index.searchable.some((item) => item.field === field);
function markedField(page: SearchPage, hit: Hit, field: string, terms: Term[]) {
    const text = textOf(hit.doc.values[field]);
    return { text, marks: searchableField(page, field) ? marksIn(text, terms, typosOn(page, field)) : [] };
}

/** Initials on a soft disc, for the calm variants: a fighter is a person. */
export function Avatar({ name, size = 30 }: { name: string; size?: number }) {
    const initials = name
        .split(/\s+/)
        .map((word) => word[0])
        .filter(Boolean)
        .slice(0, 2)
        .join("");
    let sum = 0;
    for (const char of name) sum += char.charCodeAt(0);
    const hue = hues[sum % hues.length];
    return (
        <span aria-hidden className="flex shrink-0 items-center justify-center rounded-full font-medium" style={{ width: size, height: size, fontSize: Math.round(size * 0.38), color: hue, background: `color-mix(in srgb, ${hue} 14%, transparent)` }}>
            {initials}
        </span>
    );
}

// A hit -----------------------------------------------------------------------------------------------------------------------

/** The name of a hit, with its marks, and the quiet second name beside it (a username, a status). */
export function HitTitle({ page, hit, terms = page.result.terms, size = 13.5 }: { page: SearchPage; hit: Hit; terms?: Term[]; size?: number }) {
    const doc = hit.doc;
    if (doc.kind === "note") {
        const date = textOf(doc.values.date);
        return (
            <span className="flex min-w-0 items-baseline gap-2">
                <span className="truncate font-medium" style={{ fontSize: size, color: g.text }}>
                    {textOf(doc.values.athlete)}
                </span>
                <span className="shrink-0 text-[12px]" style={{ color: g.mute }} title={fmt.utc(date)}>
                    {fmt.local(date)}
                </span>
            </span>
        );
    }
    const name = markedField(page, hit, "name", terms);
    const second = doc.kind === "fighter" ? markedField(page, hit, "username", terms) : { text: textOf(doc.values.status), marks: [] as [number, number][] };
    return (
        <span className="flex min-w-0 items-baseline gap-2">
            <span className="min-w-0 truncate font-medium" style={{ fontSize: size, color: g.text }}>
                <Marked text={name.text} marks={name.marks} />
            </span>
            <span className="min-w-0 shrink truncate text-[12px]" style={{ color: g.mute }}>
                {doc.kind === "fighter" ? <>@<Marked text={second.text} marks={second.marks} /></> : statusWord(second.text)}
            </span>
        </span>
    );
}
const statusWord = (status: string) => status.charAt(0).toUpperCase() + status.slice(1);

/** The facts of a hit on one line: a club and a city, the creator of a fight, the sport and distance of a note. */
export function HitMeta({ page, hit, terms = page.result.terms, className = "", wrap = false }: { page: SearchPage; hit: Hit; terms?: Term[]; className?: string; wrap?: boolean }) {
    const doc = hit.doc;
    const items: React.ReactNode[] = [];
    if (doc.kind === "fighter") {
        const club = markedField(page, hit, "club", terms);
        const city = markedField(page, hit, "city", terms);
        if (club.text) items.push(<Marked key="club" text={club.text} marks={club.marks} />);
        items.push(<Marked key="city" text={city.text} marks={city.marks} />);
        items.push(<span key="sports">{(doc.values.sports as string[]).join(", ")}</span>);
    } else if (doc.kind === "fight") {
        const by = markedField(page, hit, "created_by", terms);
        items.push(
            <span key="by">
                by <Marked text={by.text} marks={by.marks} />
            </span>,
        );
        items.push(<span key="members">{doc.values.members} members</span>);
        items.push(<span key="metric">{textOf(doc.values.metric).replace("_", " ")}</span>);
        if (doc.values.sport) items.push(<span key="sport">{textOf(doc.values.sport)}</span>);
    } else {
        items.push(<span key="sport">{textOf(doc.values.sport_type)}</span>);
        if (Number(doc.values.distance_km)) items.push(<span key="km">{Number(doc.values.distance_km).toLocaleString("en-US")} km</span>);
    }
    return (
        <span className={`flex min-w-0 items-baseline gap-x-3 text-[12.5px] ${wrap ? "flex-wrap gap-y-0.5" : "overflow-hidden whitespace-nowrap"} ${className}`} style={{ color: g.mute }}>
            {items.map((item, i) => (
                <span key={i} className={wrap ? "" : i === 0 ? "min-w-0 truncate" : "shrink-0"} style={{ color: i === 0 ? g.soft : undefined }}>
                    {item}
                </span>
            ))}
        </span>
    );
}

/** The long text of a hit, cut around its first match: a bio, a fight's forfeit, a note. */
export function HitSnippet({ page, hit, terms = page.result.terms, words = 18, className = "" }: { page: SearchPage; hit: Hit; terms?: Term[]; words?: number; className?: string }) {
    const field = hit.doc.kind === "fighter" ? "bio" : hit.doc.kind === "fight" ? "loser_action" : "text";
    const { text, marks } = markedField(page, hit, field, terms);
    if (!text) return null;
    const cut = hit.doc.kind === "note" ? { text, marks } : cropAround(text, marks, words);
    return (
        <span className={`block text-[12.5px] leading-[1.55] ${className}`} style={{ color: g.soft }}>
            {hit.doc.kind === "fight" ? <span style={{ color: g.mute }}>The loser </span> : null}
            <Marked text={hit.doc.kind === "fight" ? cut.text.charAt(0).toLowerCase() + cut.text.slice(1) : cut.text} marks={cut.marks} />
        </span>
    );
}

// The score bar -----------------------------------------------------------------------------------------------------------------

/**
 * The score of a hit taken apart. Meilisearch: one part per ranking rule, in order, each filled to that rule's score.
 * Elasticsearch: the sum of BM25, one part per field and word, as long as its weight against the best hit.
 */
export function ScoreBar({ page, hit, width = 132, height = 6, quiet = false, max, decided }: { page: SearchPage; hit: Hit; width?: number | string; height?: number; quiet?: boolean; max?: number; decided?: RuleId | string | null }) {
    if (hit.meili) {
        const label = `Score ${hit.score.toFixed(3)}: ${hit.meili.rules.map((rule) => `${ruleName[rule.id]} ${rule.score.toFixed(2)}`).join(", ")}`;
        return (
            <span role="img" aria-label={label} data-score-bar className="flex shrink-0 items-center" style={{ width, gap: 2 }}>
                {hit.meili.rules.map((rule) => (
                    <span key={rule.id} data-rule={rule.id} title={`${ruleName[rule.id]}: ${hit.meili ? ruleFact(rule.id, hit.meili) : ""}`} className="relative min-w-0 flex-1 overflow-hidden" style={{ height, borderRadius: 2, background: "rgba(255,255,255,0.07)" }}>
                        <span className="absolute inset-y-0 left-0 transition-[width] duration-200" style={{ width: `${Math.max(rule.score * 100, 4)}%`, background: quiet ? g.soft : ruleColor[rule.id], opacity: quiet ? 0.5 : decided && decided !== rule.id ? 0.45 : 1, borderRadius: 2 }} />
                    </span>
                ))}
            </span>
        );
    }
    const parts = hit.es ?? [];
    const top = max ?? page.topScore ?? hit.score;
    const label = `Score ${hit.score.toFixed(2)}: ${parts.map((part) => `${part.field} ${part.word} ${part.weight.toFixed(2)}`).join(", ")}`;
    return (
        <span role="img" aria-label={label} data-score-bar className="flex shrink-0 overflow-hidden" style={{ width, height, borderRadius: 2, background: "rgba(255,255,255,0.07)", gap: 1 }}>
            {parts.map((part, i) => (
                <span
                    key={i}
                    data-rule={`${part.field}|${part.word}`}
                    title={`${part.field}: ${part.shown}, ${part.weight.toFixed(2)}`}
                    className="h-full shrink-0"
                    style={{ width: `${(part.weight / Math.max(top, 0.0001)) * 100}%`, background: quiet ? g.soft : fieldColor(page.index, part.field), opacity: quiet ? 0.5 : decided && decided !== `${part.field}|${part.term.toLowerCase()}` ? 0.45 : 1 }}
                />
            ))}
        </span>
    );
}

export const scoreText = (hit: Hit) => (hit.meili ? hit.score.toFixed(3) : hit.score.toFixed(2));

/** The names of the parts of the bar, once above a list. */
export function BarLegend({ page, className = "" }: { page: SearchPage; className?: string }) {
    const items = page.engine === "meili" ? ruleIds.map((id) => ({ key: id, label: ruleName[id], color: ruleColor[id] })) : page.index.searchable.map((item) => ({ key: item.field, label: item.field, color: fieldColor(page.index, item.field) }));
    return (
        <span className={`flex flex-wrap items-center gap-x-3 gap-y-1 text-[12px] ${className}`} style={{ color: g.mute }}>
            {items.map((item) => (
                <span key={item.key} className="inline-flex items-center gap-1.5">
                    <span aria-hidden className="h-[6px] w-[10px] rounded-[2px]" style={{ background: item.color }} />
                    {page.engine === "meili" ? item.label : <span className={mono}>{item.label}</span>}
                </span>
            ))}
        </span>
    );
}

// The search box, the counts, the sort, the filters ---------------------------------------------------------------------------

const placeholderOf = (page: SearchPage) => (page.index.kind === "fighter" ? "Search fighters" : page.index.kind === "fight" ? "Search fights" : "Search notes");

/** The box that searches as the owner types, with the index's own settings. */
export function SearchBox({ page, size = "md", className = "", autoFocus = false }: { page: SearchPage; size?: "sm" | "md" | "lg"; className?: string; autoFocus?: boolean }) {
    const height = size === "lg" ? "h-12 rounded-[13px] px-4 text-[15px]" : size === "md" ? "h-9 rounded-[10px] px-3 text-[13.5px]" : "h-7 rounded-[8px] px-2.5 text-[13px]";
    return (
        <label className={`flex items-center gap-2.5 shadow-[0_0_0_1px_rgba(255,255,255,0)] transition-shadow duration-150 focus-within:shadow-[0_0_0_1px_rgba(255,255,255,0.2)] ${height} ${className}`} style={{ background: size === "lg" ? g.raised : "rgba(255,255,255,0.055)" }}>
            <Search size={size === "lg" ? 17 : 14} strokeWidth={stroke} className="shrink-0" style={{ color: g.mute }} aria-hidden />
            <input
                type="search"
                value={page.query}
                onChange={(event) => page.setQuery(event.target.value)}
                placeholder={placeholderOf(page)}
                aria-label={placeholderOf(page)}
                autoFocus={autoFocus}
                spellCheck={false}
                autoComplete="off"
                name="search-query"
                className="min-w-0 flex-1 bg-transparent outline-none placeholder:text-[var(--mute)] [&::-webkit-search-cancel-button]:hidden"
                style={{ color: g.text }}
            />
            {page.query ? (
                <button type="button" aria-label="Clear the search" onClick={() => page.setQuery("")} className="flex size-5 shrink-0 items-center justify-center rounded-full text-[var(--mute)] hover:bg-[var(--tint)] hover:text-[var(--text)]">
                    <X size={12} strokeWidth={2} aria-hidden />
                </button>
            ) : null}
        </label>
    );
}

/** "43 hits in 2 ms", the engine's own count and time. */
export function ResultCount({ page, className = "", noun = false }: { page: SearchPage; className?: string; noun?: boolean }) {
    const total = page.result.total;
    const word = noun ? (page.index.kind === "fighter" ? (total === 1 ? "fighter" : "fighters") : page.index.kind === "fight" ? (total === 1 ? "fight" : "fights") : total === 1 ? "note" : "notes") : total === 1 ? "hit" : "hits";
    return (
        <span data-result-count className={`tabular-nums ${className}`}>
            <span style={{ color: g.text }}>{fmt.int(total)}</span> {word} in {page.result.ms} ms
        </span>
    );
}

/** The key the search runs with: the app's own search key, or read and search requests only. */
export function KeyNote({ page, className = "" }: { page: SearchPage; className?: string }) {
    const text = page.engine === "meili" ? "With the app's search key" : "Read and search requests only";
    const title = page.engine === "meili" ? ".env.local · MEILI_SEARCH_KEY: Meilisearch refuses any write with it" : "No read-only key in .env.production: the page sends only search and read requests";
    return (
        <span className={`text-[12px] ${className}`} style={{ color: g.mute }} title={title}>
            {text}
        </span>
    );
}

const sortLabel = { relevance: "Relevance", newest: "Newest first", oldest: "Oldest first" } as const;
export function SortMenu({ page, compact = false }: { page: SearchPage; compact?: boolean }) {
    if (!page.index.dateField) return null;
    return (
        <MenuButton
            label={`Sort: ${sortLabel[page.sort]}`}
            className={compact ? "h-7 px-1.5 text-[12.5px]" : "h-7 px-2 text-[12.5px]"}
            width={248}
            align="right"
            menu={(close) => (
                <>
                    <MenuLabel>{page.engine === "meili" ? "The sort rule comes after attribute" : "A sort replaces the score"}</MenuLabel>
                    {(["relevance", "newest", "oldest"] as const).map((sort) => (
                        <MenuItem
                            key={sort}
                            selected={page.sort === sort}
                            hint={sort === "relevance" ? undefined : <span className={mono}>{page.index.dateField}</span>}
                            onClick={() => {
                                page.setSort(sort);
                                close();
                            }}
                        >
                            {sortLabel[sort]}
                        </MenuItem>
                    ))}
                </>
            )}
        >
            <span style={{ color: g.mute }}>Sort</span>
            <span style={{ color: g.text }}>{sortLabel[page.sort]}</span>
            <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
        </MenuButton>
    );
}

/** The filters on, as chips that remove themselves. */
export function FilterChips({ page, className = "" }: { page: SearchPage; className?: string }) {
    const on = Object.entries(page.filters).flatMap(([field, values]) => values.map((value) => ({ field, value })));
    if (!on.length) return null;
    return (
        <div className={`flex flex-wrap items-center gap-1.5 ${className}`}>
            {on.map(({ field, value }) => (
                <span key={`${field}${value}`} data-filter-chip className="inline-flex h-6 items-center gap-1.5 rounded-[7px] pl-2 pr-1 text-[12.5px]" style={{ background: "rgba(255,255,255,0.07)", color: g.text }}>
                    <span style={{ color: g.mute }}>{facetTitle[field] ?? field}</span>
                    {value}
                    <button type="button" aria-label={`Remove the filter ${value}`} onClick={() => page.toggleFilter(field, value)} className="flex size-[18px] items-center justify-center rounded-[5px] text-[var(--mute)] hover:bg-[var(--tint)] hover:text-[var(--text)]">
                        <X size={11} strokeWidth={2} aria-hidden />
                    </button>
                </span>
            ))}
            {on.length > 1 ? (
                <button type="button" onClick={page.clearFilters} className="h-6 rounded-[7px] px-2 text-[12.5px] text-[var(--mute)] hover:bg-[var(--tint)] hover:text-[var(--text)]">
                    Clear all
                </button>
            ) : null}
        </div>
    );
}

/** One facet: its values with their counts as bars. A click filters on the value; a second click removes it. */
export function Facet({ page, field, limit = 5, dense = false, title = true }: { page: SearchPage; field: string; limit?: number; dense?: boolean; title?: boolean }) {
    const [all, setAll] = useState(false);
    const values = page.result.facets[field] ?? [];
    const chosen = page.filters[field] ?? [];
    const visible = all ? values : values.slice(0, limit);
    // Values that are filtered on stay in view even when they fall below the fold.
    for (const value of chosen) if (!visible.some((item) => item.value === value)) visible.push({ value, count: values.find((item) => item.value === value)?.count ?? 0 });
    const max = Math.max(1, ...values.map((item) => item.count));
    return (
        <section aria-label={facetTitle[field] ?? field}>
            {title ? (
                <div className="mb-1 flex items-baseline gap-2 px-2">
                    <h3 className="text-[12.5px] font-medium" style={{ color: g.text }}>
                        {facetTitle[field] ?? field}
                    </h3>
                    <span className={`${mono} text-[11.5px]`} style={{ color: g.faint }}>
                        {field}
                    </span>
                </div>
            ) : null}
            {values.length ? null : (
                <p className="px-2 text-[12.5px]" style={{ color: g.mute }}>
                    No value in these hits.
                </p>
            )}
            <ul>
                {visible.map((item) => {
                    const on = chosen.includes(item.value);
                    const bar = (
                        <span className={`block overflow-hidden rounded-full ${dense ? "h-[5px]" : "h-[3px]"}`} style={{ background: dense ? "rgba(255,255,255,0.05)" : undefined }}>
                            <span className="block h-full rounded-full transition-[width] duration-200" style={{ width: `${(item.count / max) * 100}%`, background: on ? g.text : "rgba(237,236,234,0.4)" }} />
                        </span>
                    );
                    return (
                        <li key={item.value}>
                            <button
                                type="button"
                                data-facet={field}
                                data-facet-value={item.value}
                                aria-pressed={on}
                                onClick={() => page.toggleFilter(field, item.value)}
                                className={`w-full rounded-[7px] px-2 text-left transition-colors duration-100 ${dense ? "grid h-6 items-center gap-x-2.5 text-[12px]" : "block pb-[5px] pt-1 text-[12.5px]"} ${on ? "bg-[var(--press)]" : "hover:bg-[var(--tint)]"}`}
                                style={dense ? { gridTemplateColumns: "minmax(0,1fr) 30% 34px" } : undefined}
                            >
                                {dense ? (
                                    <>
                                        <span className="truncate" style={{ color: on ? g.text : g.soft }}>
                                            {item.value}
                                        </span>
                                        {bar}
                                        <span className="text-right tabular-nums" style={{ color: on ? g.text : g.mute }}>
                                            {fmt.int(item.count)}
                                        </span>
                                    </>
                                ) : (
                                    <>
                                        <span className="flex items-baseline gap-2">
                                            <span className="min-w-0 flex-1 truncate" style={{ color: on ? g.text : g.soft }}>
                                                {item.value}
                                            </span>
                                            <span className="shrink-0 tabular-nums" style={{ color: on ? g.text : g.mute }}>
                                                {fmt.int(item.count)}
                                            </span>
                                        </span>
                                        <span className="mt-1 block">{bar}</span>
                                    </>
                                )}
                            </button>
                        </li>
                    );
                })}
            </ul>
            {values.length > limit ? (
                <button type="button" onClick={() => setAll(!all)} className="mt-0.5 h-6 rounded-[6px] px-2 text-[12px] text-[var(--mute)] hover:bg-[var(--tint)] hover:text-[var(--text)]">
                    {all ? "Show fewer" : `Show all ${values.length}`}
                </button>
            ) : null}
        </section>
    );
}

/** The hits per month of the index's date field, as Kibana Discover draws them above the list. */
export function MonthBars({ page, height = 40, className = "" }: { page: SearchPage; height?: number; className?: string }) {
    const months = monthsOf(page.index, page.docs, page.result.hits);
    if (!months.length || !page.index.dateField) return null;
    const max = Math.max(1, ...months.map((month) => month.hits));
    const label = (key: string) => new Date(`${key}-15T12:00:00Z`).toLocaleDateString("en-GB", { month: "short", year: "numeric" });
    return (
        <div className={className}>
            <div role="img" aria-label={`Hits per month of ${page.index.dateField}`} className="flex items-end" style={{ height, gap: 2, boxShadow: `inset 0 -1px 0 ${g.line}` }}>
                {months.map((month) => (
                    <span key={month.label} title={`${label(month.label)}: ${fmt.int(month.hits)} ${month.hits === 1 ? "hit" : "hits"}`} className="min-w-0 flex-1 rounded-t-[2px] transition-[height] duration-200" style={{ height: month.hits ? `${Math.max(8, (month.hits / max) * 100)}%` : 0, background: hues[0], opacity: 0.75 }} />
                ))}
            </div>
            <div className="mt-1 flex justify-between text-[11.5px] tabular-nums" style={{ color: g.mute }}>
                <span>{label(months[0].label)}</span>
                <span className={mono}>{page.index.dateField}</span>
                <span>{label(months[months.length - 1].label)}</span>
            </div>
        </div>
    );
}

// The connection and the index -------------------------------------------------------------------------------------------------

/** The connection, its tag, where it came from; a menu switches between the search stores of the project. */
export function ConnectionMenu({ page, compact = false }: { page: SearchPage; compact?: boolean }) {
    const engines = [
        { engine: "meili" as const, name: "Meilisearch", tag: "local" as const, detail: "compose.yaml · meilisearch", server: "Meilisearch 1.12" },
        { engine: "elastic" as const, name: "Elasticsearch", tag: "production" as const, detail: ".env.production · ELASTIC_CLOUD_ID", server: "Elasticsearch 8.17, 3 nodes" },
    ];
    const current = engines.find((item) => item.engine === page.engine) ?? engines[0];
    return (
        <MenuButton
            label="Switch connection"
            width={300}
            className={compact ? "h-7 px-2 text-[13px]" : "h-8 px-2 text-[13px]"}
            menu={(close) => (
                <>
                    <MenuLabel>Search stores of this project</MenuLabel>
                    {engines.map((item) => (
                        <button
                            key={item.engine}
                            type="button"
                            role="menuitem"
                            onClick={() => {
                                page.setEngine(item.engine);
                                close();
                            }}
                            className="flex w-full flex-col items-start gap-0.5 rounded-lg px-2.5 py-1.5 text-left hover:bg-white/[0.06]"
                        >
                            <span className="flex w-full items-center gap-2 text-[13px]" style={{ color: g.text }}>
                                <span className="font-medium">{item.name}</span>
                                <TagMark tag={item.tag} size="sm" />
                                <span className="ml-auto text-[12px]" style={{ color: g.mute }}>
                                    {item.server}
                                </span>
                            </span>
                            <span className={`${mono} text-[11.5px]`} style={{ color: g.mute }}>
                                {item.detail}
                            </span>
                        </button>
                    ))}
                </>
            )}
        >
            <Database size={14} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
            <span className="font-medium" style={{ color: g.text }}>
                {current.name}
            </span>
            <TagMark tag={current.tag} size="sm" />
            <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
        </MenuButton>
    );
}

/** The index searched; a menu lists the others with their counts, sizes and health. */
export function IndexMenu({ page, className = "" }: { page: SearchPage; className?: string }) {
    return (
        <MenuButton
            label="Choose an index"
            width={320}
            className={`h-8 px-2 text-[13px] ${className}`}
            menu={(close) => (
                <>
                    <MenuLabel>Indexes</MenuLabel>
                    {page.indexes
                        .filter((index) => index.kind)
                        .map((index) => (
                            <MenuItem
                                key={index.uid}
                                selected={index.uid === page.index.uid}
                                hint={
                                    <span className="tabular-nums">
                                        {fmt.int(index.documents)}
                                        <span className="ml-2">{fmt.bytes(index.bytes)}</span>
                                    </span>
                                }
                                onClick={() => {
                                    page.openIndex(index.uid);
                                    close();
                                }}
                            >
                                <span className="inline-flex items-center gap-2">
                                    {index.health ? <span aria-label={`Health ${index.health}`} className="size-[7px] rounded-full" style={{ background: healthColor[index.health] }} /> : null}
                                    <span className={mono}>{index.uid}</span>
                                </span>
                            </MenuItem>
                        ))}
                    <div className="mx-2 my-1 h-px" style={{ background: g.line }} />
                    <MenuItem
                        onClick={() => {
                            page.setView("indexes");
                            close();
                        }}
                    >
                        All indexes, sizes and health
                    </MenuItem>
                </>
            )}
        >
            {page.index.health ? <span aria-hidden className="size-[7px] rounded-full" style={{ background: healthColor[page.index.health] }} /> : null}
            <span className={`${mono} text-[12.5px]`} style={{ color: g.text }}>
                {page.index.uid}
            </span>
            <span className="tabular-nums text-[12px]" style={{ color: g.mute }}>
                {fmt.int(page.index.documents)}
            </span>
            <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
        </MenuButton>
    );
}

/** Search, Compare, Settings (and the indexes, for the variants that have no tree). */
export function ViewSwitch({ page, withIndexes = false, size = "md" }: { page: SearchPage; withIndexes?: boolean; size?: "sm" | "md" }) {
    const options: { id: View; label: string }[] = [
        { id: "search", label: "Search" },
        { id: "compare", label: "Compare" },
        { id: "settings", label: "Settings" },
        ...(withIndexes ? [{ id: "indexes" as const, label: "Indexes" }] : []),
    ];
    return <Segmented label="View" size={size} options={options} value={page.view === "indexes" && !withIndexes ? "search" : page.view} onChange={page.setView} />;
}

// Why this hit -------------------------------------------------------------------------------------------------------------------

/** The hits a hit can be compared with, in a menu: by default the one just above it. */
export function AgainstMenu({ page, hit }: { page: SearchPage; hit: Hit }) {
    const others = page.result.hits.slice(0, 40).filter((other) => other !== hit);
    return (
        <MenuButton
            label="Compare with another hit"
            width={300}
            align="right"
            className="h-7 px-2 text-[12.5px]"
            menu={(close) => (
                <>
                    <MenuLabel>Compare with</MenuLabel>
                    {others.map((other) => (
                        <MenuItem
                            key={other.doc.id}
                            selected={other === page.against}
                            hint={<span className="tabular-nums">{scoreText(other)}</span>}
                            onClick={() => {
                                page.setAgainst(other);
                                close();
                            }}
                        >
                            <span className="tabular-nums" style={{ color: g.mute }}>
                                #{page.rankOf(other)}
                            </span>{" "}
                            {titleOf(other.doc)}
                        </MenuItem>
                    ))}
                </>
            )}
        >
            <span style={{ color: g.mute }}>Compare with</span>
            <span className="tabular-nums" style={{ color: g.text }}>
                #{page.against ? page.rankOf(page.against) : ""}
            </span>
            <ChevronDown size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
        </MenuButton>
    );
}

/** The sentence that says why B ranks below A, with the pair named. */
export function whyText(page: SearchPage, hit: Hit): string | null {
    const other = page.against;
    if (!other) return null;
    const hitRank = page.rankOf(hit);
    const otherRank = page.rankOf(other);
    const [upper, lower, upperRank, lowerRank] = hitRank > otherRank ? [other, hit, otherRank, hitRank] : [hit, other, hitRank, otherRank];
    return whyBelow(upper, lower, upperRank, lowerRank, page.index, page.sort, page.index.searchable);
}

export function WhyLine({ page, hit, className = "" }: { page: SearchPage; hit: Hit; className?: string }) {
    const text = whyText(page, hit);
    if (!text) return null;
    return (
        <p data-why className={`text-[13px] leading-[1.6] ${className}`} style={{ color: g.text }}>
            <Sentence text={text} />
        </p>
    );
}

/** The rule (or the field and word) that tells the hit and the one compared apart, to light it in the bar. */
export function useDecided(page: SearchPage, hit: Hit | undefined): string | null {
    const other = page.against;
    if (!hit || !other) return null;
    const [upper, lower] = page.rankOf(hit) > page.rankOf(other) ? [other, hit] : [hit, other];
    if (page.engine === "meili") {
        const rule = decidingRule(upper, lower, page.index, page.sort);
        return rule === "tie" ? null : rule;
    }
    return decidingPart(upper, lower);
}

/** The score of the hit, rule by rule: a meter and a fact in words for each part of the bar. */
export function RuleRows({ page, hit, dense = false, columns = false }: { page: SearchPage; hit: Hit; dense?: boolean; columns?: boolean }) {
    const decided = useDecided(page, hit);
    if (hit.meili && columns) {
        const detail = hit.meili;
        return (
            <ul className="grid gap-x-5 gap-y-4" style={{ gridTemplateColumns: "repeat(auto-fill, minmax(118px, 1fr))" }}>
                {detail.rules.map((rule) => {
                    const on = decided === rule.id;
                    return (
                        <li key={rule.id} data-rule-row={rule.id} className="min-w-0">
                            <div className="flex items-baseline gap-2 text-[12.5px]">
                                <span style={{ color: on ? g.text : g.soft, fontWeight: on ? 600 : 400 }}>{ruleName[rule.id]}</span>
                                <span className="ml-auto tabular-nums text-[12px]" style={{ color: on ? g.text : g.mute }}>
                                    {rule.score.toFixed(2)}
                                </span>
                            </div>
                            <Meter value={rule.score} color={ruleColor[rule.id]} className="mt-1.5 h-[5px]" />
                            <p className="mt-1.5 text-[12px] leading-[1.45]" style={{ color: on ? g.soft : g.mute }}>
                                {ruleFact(rule.id, detail)}
                            </p>
                            {on ? (
                                <p className="mt-0.5 text-[12px] font-medium" style={{ color: g.text }}>
                                    This rule decides
                                </p>
                            ) : null}
                        </li>
                    );
                })}
            </ul>
        );
    }
    if (hit.meili) {
        const detail = hit.meili;
        return (
            <ul className={dense ? "space-y-1.5" : "space-y-2.5"}>
                {detail.rules.map((rule) => {
                    const on = decided === rule.id;
                    return (
                        <li key={rule.id} data-rule-row={rule.id}>
                            <div className="flex items-center gap-2.5">
                                <span className="w-[74px] shrink-0 text-[12.5px]" style={{ color: on ? g.text : g.soft, fontWeight: on ? 600 : 400 }}>
                                    {ruleName[rule.id]}
                                </span>
                                <Meter value={rule.score} color={ruleColor[rule.id]} className="h-[5px] min-w-0 flex-1" />
                                <span className="w-[34px] shrink-0 text-right text-[12px] tabular-nums" style={{ color: on ? g.text : g.mute }}>
                                    {rule.score.toFixed(2)}
                                </span>
                            </div>
                            <p className="mt-0.5 pl-[84px] text-[12px] leading-[1.45]" style={{ color: on ? g.soft : g.mute }}>
                                {ruleFact(rule.id, detail)}
                                {on ? <span style={{ color: g.text }}>. This rule decides.</span> : null}
                            </p>
                        </li>
                    );
                })}
            </ul>
        );
    }
    const parts = [...(hit.es ?? [])].sort((a, b) => b.weight - a.weight);
    return (
        <ul className={dense ? "space-y-1.5" : "space-y-2"}>
            {parts.map((part, i) => {
                const on = decided === `${part.field}|${part.term.toLowerCase()}`;
                return (
                    <li key={i} data-rule-row={`${part.field}|${part.word}`} className="flex items-center gap-2.5">
                        <span className={`w-[128px] shrink-0 truncate ${mono} text-[12px]`} style={{ color: on ? g.text : g.soft }} title={`${part.field}: ${part.word}`}>
                            {part.field}: {part.word}
                        </span>
                        <Meter value={part.weight / Math.max(page.topScore, 0.0001)} color={fieldColor(page.index, part.field)} className="h-[5px] min-w-0 flex-1" />
                        <span className="w-[38px] shrink-0 text-right text-[12px] tabular-nums" style={{ color: on ? g.text : g.mute }}>
                            {part.weight.toFixed(2)}
                        </span>
                    </li>
                );
            })}
        </ul>
    );
}

/** Elasticsearch's `_explain`, as its tree, each branch folding. */
export function ExplainTree({ node, depth = 0 }: { node: ExplainNode; depth?: number }) {
    const [open, setOpen] = useState(depth < 2);
    const has = Boolean(node.details?.length);
    return (
        <div className={depth ? "pl-4" : ""}>
            <button type="button" disabled={!has} onClick={() => setOpen(!open)} aria-expanded={has ? open : undefined} className="flex w-full items-start gap-1.5 rounded-[6px] py-[3px] pr-2 text-left enabled:hover:bg-[var(--tint)]">
                <span className="mt-[3px] w-3 shrink-0" style={{ color: g.mute }}>
                    {has ? open ? <ChevronDown size={12} strokeWidth={stroke} aria-hidden /> : <ChevronRight size={12} strokeWidth={stroke} aria-hidden /> : null}
                </span>
                <span className={`${mono} w-[54px] shrink-0 text-right text-[12px] tabular-nums`} style={{ color: g.text }}>
                    {Number.isInteger(node.value) ? node.value : node.value.toFixed(3)}
                </span>
                <span className={`${mono} min-w-0 text-[12px] leading-[1.5]`} style={{ color: g.soft }}>
                    {node.description}
                </span>
            </button>
            {has && open ? node.details?.map((child, i) => <ExplainTree key={i} node={child} depth={depth + 1} />) : null}
        </div>
    );
}

/** The whole explanation of a hit: Meilisearch's score details as JSON, Elasticsearch's `_explain` tree. */
export function WholeExplanation({ page, hit }: { page: SearchPage; hit: Hit }) {
    if (hit.meili) return <CodeBlock code={JSON.stringify(meiliScoreDetails(hit, page.index, page.sort), null, 2)} className="[--code-size:12px] [--code-leading:18px]" />;
    return (
        <div data-explain-tree className="rounded-[10px] py-2" style={{ background: "rgba(255,255,255,0.035)" }}>
            <ExplainTree node={esExplain(hit)} />
        </div>
    );
}

/**
 * "Why this hit": the score taken apart, the sentence against the hit compared, and the whole explanation on demand.
 * `header` false leaves the name to the variant (an inline row already shows it).
 */
export function WhyDetail({ page, hit, header = true, dense = false, columns = false, onClose }: { page: SearchPage; hit: Hit; header?: boolean; dense?: boolean; columns?: boolean; onClose?: () => void }) {
    const rank = page.rankOf(hit);
    const other = page.against;
    return (
        <div data-why-panel>
            {header ? (
                <div className="mb-4 flex items-start gap-3">
                    <div className="min-w-0 flex-1">
                        <div className="flex items-baseline gap-2">
                            <span className="text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                #{rank}
                            </span>
                            <h3 className="min-w-0 truncate text-[14.5px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                                {titleOf(hit.doc)}
                            </h3>
                        </div>
                        <HitMeta page={page} hit={hit} className="mt-1" wrap />
                    </div>
                    <div className="shrink-0 text-right">
                        <div className="text-[18px] font-semibold tabular-nums tracking-[-0.02em]" style={{ color: g.text }}>
                            {scoreText(hit)}
                        </div>
                        <div className="text-[11.5px]" style={{ color: g.mute }}>
                            {page.engine === "meili" ? "Ranking score" : "BM25 score"}
                        </div>
                    </div>
                    {onClose ? <IconButton label="Close" icon={X} onClick={onClose} /> : null}
                </div>
            ) : null}
            <RuleRows page={page} hit={hit} dense={dense} columns={columns} />
            {other ? (
                <div className={dense ? "mt-3" : "mt-5"}>
                    <div className="mb-1.5 flex items-center gap-2">
                        <span className="min-w-0 flex-1 truncate text-[12.5px]" style={{ color: g.mute }}>
                            {page.rankOf(other) < rank ? "Below" : "Above"} #{page.rankOf(other)} {titleOf(other.doc)}
                        </span>
                        <AgainstMenu page={page} hit={hit} />
                    </div>
                    <div className="rounded-[10px] px-3.5 py-3" style={{ background: "rgba(255,255,255,0.04)" }}>
                        <WhyLine page={page} hit={hit} />
                    </div>
                </div>
            ) : null}
            <div className={`flex flex-wrap items-center gap-2 ${dense ? "mt-3" : "mt-4"}`}>
                <Button size="sm" tone="ghost" aria-expanded={page.explain} onClick={() => page.setExplain(!page.explain)} className="-ml-2.5">
                    {page.explain ? <ChevronDown size={13} strokeWidth={stroke} aria-hidden /> : <ChevronRight size={13} strokeWidth={stroke} aria-hidden />}
                    {page.engine === "meili" ? "Whole explanation" : "The _explain tree"}
                </Button>
                <span className="flex-1" />
                <SendToAgent tag={page.whyTag(hit, other)} production={page.production} />
            </div>
            {page.explain ? <div className="mt-2">{<WholeExplanation page={page} hit={hit} />}</div> : null}
        </div>
    );
}

// Empty, reading ----------------------------------------------------------------------------------------------------------------

/** A search with no hit: what the engine did with the words, and the way forward. */
export function NoHits({ page }: { page: SearchPage }) {
    const terms = page.result.terms;
    const facetWords = wordsInFacets(page.index, page.docs, terms);
    const filtered = page.filterCount > 0 && page.result.matchedBeforeFilters > 0;
    return (
        <div data-no-hits className="mx-auto max-w-[520px] px-6 py-14 text-center">
            <p className="text-[14.5px] font-medium" style={{ color: g.text }}>
                {page.query.trim() ? `Nothing matches “${page.query.trim()}”` : "Type to search"}
            </p>
            <div className="mt-2 space-y-2 text-[13px] leading-[1.6]" style={{ color: g.soft }}>
                {filtered ? <p>{fmt.int(page.result.matchedBeforeFilters)} documents match the words, but none passes the filters.</p> : null}
                {!filtered && terms.length && page.engine === "meili" ? (
                    <p>
                        Meilisearch drops words from the end until something matches, so every hit needs “{terms[0].typed}”, and no document has it in a searchable field.
                    </p>
                ) : null}
                {facetWords.map((item) => (
                    <p key={item.term}>
                        <Sentence text={`“${item.term}” is a value of \`${item.field}\`, which is filterable but not searchable.`} />
                    </p>
                ))}
            </div>
            <div className="mt-4 flex flex-wrap items-center justify-center gap-2">
                {filtered ? (
                    <Button size="sm" onClick={page.clearFilters}>
                        Clear the filters
                    </Button>
                ) : null}
                {facetWords.map((item) => (
                    <Button
                        key={item.term}
                        size="sm"
                        onClick={() => {
                            page.setQuery(terms.filter((term) => term.typed !== item.term).map((term) => term.typed).join(" "));
                            page.toggleFilter(item.field, item.value);
                        }}
                    >
                        Filter on {facetTitle[item.field] ?? item.field}: {item.value}
                    </Button>
                ))}
            </div>
            {page.index.kind === "fighter" ? (
                <div className="mt-6 flex flex-wrap items-center justify-center gap-1.5 text-[12.5px]">
                    <span style={{ color: g.mute }}>Try</span>
                    {searchExamples
                        .filter((example) => example !== page.query.trim())
                        .map((example) => (
                            <button key={example} type="button" onClick={() => page.setQuery(example)} className="h-6 rounded-[7px] px-2 hover:bg-[var(--press)]" style={{ background: "rgba(255,255,255,0.05)", color: g.soft }}>
                                {example}
                            </button>
                        ))}
                </div>
            ) : null}
        </div>
    );
}

/** While a big index is read the first time. */
export function Reading({ page }: { page: SearchPage }) {
    return (
        <div className="flex flex-col items-center justify-center gap-3 py-16 text-[13px]" style={{ color: g.soft }}>
            <Working label="Reading" />
            Reading {fmt.int(page.index.documents)} documents of <span className={mono}>{page.index.uid}</span>
        </div>
    );
}

/** The Load more line under a list. */
export function LoadMore({ page, className = "" }: { page: SearchPage; className?: string }) {
    if (!page.result.total) return null;
    return (
        <div className={`flex items-center gap-3 text-[12.5px] ${className}`} style={{ color: g.mute }}>
            <span className="tabular-nums">
                {fmt.int(page.shown.length)} of {fmt.int(page.result.total)}
            </span>
            {page.more ? (
                <Button size="sm" tone="quiet" onClick={page.loadMore}>
                    Load more
                </Button>
            ) : null}
        </div>
    );
}

// Compare -----------------------------------------------------------------------------------------------------------------------

/** The draft of "another setting": the order of the searchable fields (Meilisearch) or their boosts (Elasticsearch). */
export function DraftEditor({ page }: { page: SearchPage }) {
    const draft = page.draft;
    const now = page.index.searchable;
    const move = (i: number, step: number) => {
        const next = [...draft];
        const [item] = next.splice(i, 1);
        next.splice(i + step, 0, item);
        page.setDraft(next);
    };
    const boost = (i: number, step: number) => page.setDraft(draft.map((item, j) => (j === i ? { ...item, boost: Math.max(0, Math.min(5, item.boost + step)) } : item)));
    const same = draft.every((item, i) => item.field === now[i]?.field && item.boost === now[i]?.boost);
    return (
        <div data-draft-editor>
            <div className="mb-1.5 flex items-baseline gap-2">
                <span className="text-[12.5px] font-medium" style={{ color: g.text }}>
                    {page.engine === "meili" ? "Searchable fields, in order" : "Fields and their boosts"}
                </span>
                <span className="flex-1" />
                <button type="button" disabled={same} onClick={page.resetDraft} className="inline-flex h-6 items-center gap-1 rounded-[6px] px-1.5 text-[12px] text-[var(--mute)] enabled:hover:bg-[var(--tint)] enabled:hover:text-[var(--text)] disabled:opacity-40">
                    <RotateCcw size={11} strokeWidth={stroke} aria-hidden />
                    Same as now
                </button>
            </div>
            <ol className="space-y-0.5">
                {draft.map((item, i) => {
                    const was = now.findIndex((other) => other.field === item.field);
                    const changed = page.engine === "meili" ? was !== i : now[was]?.boost !== item.boost;
                    return (
                        <li key={item.field} className="flex h-8 items-center gap-2 rounded-[8px] pl-2.5 pr-1" style={{ background: changed ? "rgba(143,184,232,0.09)" : "rgba(255,255,255,0.035)" }}>
                            {page.engine === "meili" ? (
                                <span className="w-4 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                    {i + 1}
                                </span>
                            ) : null}
                            <span className={`${mono} min-w-0 flex-1 truncate text-[12.5px]`} style={{ color: g.text }}>
                                {item.field}
                            </span>
                            {changed ? (
                                <span className="text-[11.5px]" style={{ color: hues[0] }}>
                                    {page.engine === "meili" ? `was ${was + 1}` : `was ${now[was]?.boost}`}
                                </span>
                            ) : null}
                            {page.engine === "meili" ? (
                                <>
                                    <IconButton label={`Move ${item.field} up`} icon={ArrowUp} size={24} onClick={() => i > 0 && move(i, -1)} className={i === 0 ? "pointer-events-none opacity-30" : ""} />
                                    <IconButton label={`Move ${item.field} down`} icon={ArrowDown} size={24} onClick={() => i < draft.length - 1 && move(i, 1)} className={i === draft.length - 1 ? "pointer-events-none opacity-30" : ""} />
                                </>
                            ) : (
                                <>
                                    <IconButton label={`Lower the boost of ${item.field}`} icon={Minus} size={24} onClick={() => boost(i, -0.5)} />
                                    <span className="w-7 text-center text-[12.5px] tabular-nums" style={{ color: g.text }}>
                                        {item.boost}
                                    </span>
                                    <IconButton label={`Raise the boost of ${item.field}`} icon={Plus} size={24} onClick={() => boost(i, 0.5)} />
                                </>
                            )}
                        </li>
                    );
                })}
            </ol>
        </div>
    );
}

function MoveMark({ kind, by }: { kind: "up" | "down" | "same" | "new" | "gone"; by: number }) {
    if (kind === "new") return <Badge tone="blue">New</Badge>;
    if (kind === "gone") return <Badge tone="red">Gone</Badge>;
    if (kind === "same")
        return (
            <span className="inline-flex w-9 justify-center" aria-label="Same place" title="Same place">
                <span className="h-px w-2.5" style={{ background: g.faint }} />
            </span>
        );
    const Icon = kind === "up" ? ArrowUp : ArrowDown;
    const color = kind === "up" ? g.green : g.apricot;
    return (
        <span className="inline-flex w-9 items-center justify-end gap-0.5 text-[12px] font-medium tabular-nums" style={{ color }} aria-label={`${kind === "up" ? "Up" : "Down"} ${by}`}>
            <Icon size={12} strokeWidth={2} aria-hidden />
            {by}
        </span>
    );
}

/**
 * Compare: two searches side by side, the same words with another setting or two phrasings. A line joins each hit
 * that is in both; arrows say how far it moved, and the hits that appear or leave are marked.
 */
export function CompareBoard({ page, dense = false, editor = "menu", showQuery = true, onPick, picked }: { page: SearchPage; dense?: boolean; editor?: "menu" | "none"; showQuery?: boolean; onPick?: (hit: Hit) => void; picked?: Hit }) {
    const [hot, setHot] = useState<string | null>(null);
    const compared = page.compared;
    if (!compared) return null;
    const { leftTop, rightTop, moves, left: gone, right } = compared;
    const row = dense ? 30 : 40;
    const counts = { up: 0, down: 0, new: 0 };
    for (const move of moves.values()) if (move.kind !== "same") counts[move.kind]++;
    const max = Math.max(page.topScore, right.hits.reduce((top, hit) => Math.max(top, hit.score), 0));
    const columnHead = (side: "now" | "try") => {
        const fields = (side === "now" || page.compareMode === "phrasing" ? page.index.searchable : page.draft).filter((item) => item.boost > 0);
        return (
            <div className="flex h-[52px] flex-col justify-center gap-1 px-2">
                <div className="flex items-center gap-2 text-[13px]">
                    <span className="font-medium" style={{ color: g.text }}>
                        {side === "now" ? "Now" : page.compareMode === "setting" ? "With the draft" : "Another phrasing"}
                    </span>
                    <span className="tabular-nums text-[12px]" style={{ color: g.mute }}>
                        {fmt.int(side === "now" ? page.result.total : right.total)} hits in {side === "now" ? page.result.ms : right.ms} ms
                    </span>
                    {side === "try" && page.compareMode === "setting" && editor === "menu" ? (
                        <MenuButton label="Edit the draft" width={300} align="right" className="ml-auto h-7 px-2 text-[12.5px]" menu={() => <div className="p-1.5"><DraftEditor page={page} /></div>}>
                            <Settings2 size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                            <span style={{ color: g.text }}>Edit the draft</span>
                        </MenuButton>
                    ) : null}
                </div>
                {side === "try" && page.compareMode === "phrasing" ? (
                    <label className="flex h-7 items-center gap-2 rounded-[8px] px-2.5" style={{ background: "rgba(255,255,255,0.055)" }}>
                        <Search size={13} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                        <input value={page.second} onChange={(event) => page.setSecond(event.target.value)} aria-label="The other phrasing" placeholder="Another phrasing" name="second-query" autoComplete="off" spellCheck={false} className="min-w-0 flex-1 bg-transparent text-[13px] outline-none placeholder:text-[var(--mute)]" style={{ color: g.text }} />
                    </label>
                ) : (
                    <span className={`${mono} truncate text-[12px]`} style={{ color: g.mute }}>
                        {side === "now" && showQuery ? <span style={{ color: g.soft }}>“{page.query}” </span> : null}
                        {fields.map((item, i) => (
                            <Fragment key={item.field}>
                                {i ? ", " : ""}
                                <span style={{ color: side === "try" && (page.index.searchable[i]?.field !== item.field || page.index.searchable.find((now) => now.field === item.field)?.boost !== item.boost) ? hues[0] : undefined }}>
                                    {item.field}
                                    {page.engine === "elastic" && item.boost !== 1 ? `^${item.boost}` : ""}
                                </span>
                            </Fragment>
                        ))}
                    </span>
                )}
            </div>
        );
    };
    const leftIndex = new Map(leftTop.map((hit, i) => [hit.doc.id, i]));
    const rowView = (hit: Hit, i: number, side: "now" | "try") => {
        const move = side === "try" ? moves.get(hit.doc.id) : undefined;
        const isGone = side === "now" && gone.has(hit.doc.id);
        const lit = hot === hit.doc.id;
        const pickable = side === "now" && onPick;
        const on = pickable && picked?.doc.id === hit.doc.id;
        return (
            <li
                key={hit.doc.id}
                data-move={move?.kind ?? (isGone ? "gone" : undefined)}
                aria-current={on || undefined}
                onMouseEnter={() => setHot(hit.doc.id)}
                onMouseLeave={() => setHot(null)}
                onClick={pickable ? () => onPick(hit) : undefined}
                className="flex items-center gap-2.5 rounded-[8px] px-2 transition-colors duration-100"
                style={{ height: row, background: on ? "rgba(255,255,255,0.085)" : lit ? "rgba(255,255,255,0.055)" : undefined, opacity: isGone ? 0.62 : 1 }}
            >
                <span className="w-5 shrink-0 text-right text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {i + 1}
                </span>
                {side === "try" && move ? <MoveMark kind={move.kind} by={move.by} /> : null}
                <span className="min-w-0 flex-1">
                    {pickable ? (
                        <button type="button" aria-pressed={on || false} onClick={(event) => (event.stopPropagation(), onPick(hit))} className="block w-full truncate text-left text-[13px]" style={{ color: g.text }}>
                            {titleOf(hit.doc)}
                        </button>
                    ) : (
                        <span className="block truncate text-[13px]" style={{ color: g.text }}>
                            {titleOf(hit.doc)}
                        </span>
                    )}
                    {dense ? null : <HitMeta page={page} hit={hit} terms={side === "try" ? right.terms : page.result.terms} className="text-[12px]" />}
                </span>
                {isGone ? <MoveMark kind="gone" by={0} /> : null}
                <ScoreBar page={page} hit={hit} width={dense ? 64 : 84} height={dense ? 4 : 5} max={max} />
            </li>
        );
    };
    const lines = rightTop.flatMap((hit, i) => {
        const from = leftIndex.get(hit.doc.id);
        if (from === undefined) return [];
        const move = moves.get(hit.doc.id);
        const color = move?.kind === "up" ? g.green : move?.kind === "down" ? g.apricot : "rgba(255,255,255,0.16)";
        const y1 = from * row + row / 2;
        const y2 = i * row + row / 2;
        return [{ id: hit.doc.id, d: `M0,${y1} C40,${y1} 40,${y2} 80,${y2}`, color, kind: move?.kind }];
    });
    return (
        <div data-compare className="flex min-h-0 flex-col">
            <div className="flex flex-wrap items-center gap-x-3 gap-y-2 pb-3">
                <Segmented
                    label="What to compare"
                    size="sm"
                    options={[
                        { id: "setting", label: "Another setting" },
                        { id: "phrasing", label: "Another phrasing" },
                    ]}
                    value={page.compareMode}
                    onChange={(mode) => {
                        page.setCompareMode(mode);
                        if (mode === "phrasing" && !page.second) page.setSecond(page.query.split(/\s+/).reverse().join(" "));
                    }}
                />
                <span className="text-[12.5px]" style={{ color: g.mute }}>
                    <span style={{ color: g.green }}>{counts.up} up</span>, <span style={{ color: g.apricot }}>{counts.down} down</span>, <span style={{ color: hues[0] }}>{counts.new} new</span>, <span style={{ color: g.red }}>{gone.size} gone</span> in the top 20
                </span>
                <span className="flex-1" />
                <SendToAgent tagOf={page.compareTag} production={page.production} />
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                <div className="grid" style={{ gridTemplateColumns: "minmax(0,1fr) 80px minmax(0,1fr)" }}>
                    {columnHead("now")}
                    <span />
                    {columnHead("try")}
                    <ol aria-label="Now">{leftTop.map((hit, i) => rowView(hit, i, "now"))}</ol>
                    <svg aria-hidden width={80} height={Math.max(leftTop.length, rightTop.length) * row} className="overflow-visible">
                        {lines.map((line) => (
                            <path key={line.id} d={line.d} fill="none" stroke={line.color} strokeWidth={hot === line.id ? 2.2 : 1.4} opacity={hot && hot !== line.id ? 0.25 : line.kind === "same" ? 1 : 0.85} />
                        ))}
                    </svg>
                    <ol aria-label="Compared">{rightTop.map((hit, i) => rowView(hit, i, "try"))}</ol>
                </div>
                {!leftTop.length || !rightTop.length ? (
                    <p className="px-2 py-6 text-[13px]" style={{ color: g.mute }}>
                        {!rightTop.length ? `Nothing matches “${page.compareMode === "phrasing" ? page.second : page.query}” on this side.` : "Nothing matches on the left side."}
                    </p>
                ) : null}
            </div>
        </div>
    );
}

// Settings ------------------------------------------------------------------------------------------------------------------

function Ordered({ items, numbered = true }: { items: string[]; numbered?: boolean }) {
    return (
        <ol className="space-y-0.5">
            {items.map((item, i) => (
                <li key={item} className="flex h-7 items-center gap-2.5 text-[13px]">
                    {numbered ? (
                        <span className="w-4 text-right text-[12px] tabular-nums" style={{ color: g.mute }}>
                            {i + 1}
                        </span>
                    ) : null}
                    <span className={mono} style={{ color: g.text }}>
                        {item}
                    </span>
                </li>
            ))}
        </ol>
    );
}

/** The settings of the index, read only: the store refuses changes with the key the page uses. */
export function SettingsView({ page, dense = false }: { page: SearchPage; dense?: boolean }) {
    const nav = useDataNav();
    const [json, setJson] = useState(false);
    const meili = page.engine === "meili";
    const settings = meiliSettingsOf(page.index);
    const gap = dense ? "gap-x-8 gap-y-5" : "gap-x-12 gap-y-7";
    return (
        <div data-settings className={dense ? "text-[13px]" : "text-[13px]"}>
            <div className="mb-5 flex flex-wrap items-center gap-3 rounded-[10px] px-3.5 py-2.5" style={{ background: "rgba(255,255,255,0.04)" }}>
                <span className="min-w-0 flex-1 text-[13px] leading-[1.55]" style={{ color: g.soft }}>
                    <span style={{ color: g.text }}>Read only.</span>{" "}
                    {meili ? "The page uses the search key of .env.local · MEILI_SEARCH_KEY, so Meilisearch itself refuses changes." : "No read-only key in .env.production, so the page sends only read and search requests to Production."}
                </span>
                <Button size="sm" tone="ghost" onClick={() => nav.open("settings")}>
                    Connection settings
                </Button>
                <Button size="sm" tone="ghost" aria-pressed={json} onClick={() => setJson(!json)}>
                    {json ? "As a list" : "As JSON"}
                </Button>
            </div>
            {json ? (
                <CodeBlock code={JSON.stringify(meili ? settings : { settings: { index: esIndexSettings(page.index) }, ...esMapping(page.index) }, null, 2)} />
            ) : meili ? (
                <div className={`grid ${gap}`} style={{ gridTemplateColumns: "repeat(auto-fill, minmax(220px, 1fr))" }}>
                    <SettingBlock title="Searchable fields" note="A match in a field higher up ranks first.">
                        <Ordered items={settings.searchableAttributes} />
                    </SettingBlock>
                    <SettingBlock title="Ranking rules" note="Applied in this order; a later rule only breaks ties.">
                        <Ordered items={settings.rankingRules} />
                    </SettingBlock>
                    <SettingBlock title="Typo tolerance">
                        <Facts
                            labelWidth={92}
                            rows={[
                                ["Typos", settings.typoTolerance.enabled ? "On" : "Off"],
                                ["One typo", `from ${settings.typoTolerance.oneTypo} letters`],
                                ["Two typos", `from ${settings.typoTolerance.twoTypos} letters`],
                                ["Off on", <span key="off" className={mono}>{settings.typoTolerance.disableOnAttributes.join(", ")}</span>],
                            ]}
                        />
                    </SettingBlock>
                    <SettingBlock title="Filters and sort">
                        <Facts
                            labelWidth={92}
                            rows={[
                                ["Filterable", <span key="f" className={mono}>{settings.filterableAttributes.join(", ")}</span>],
                                ["Sortable", <span key="s" className={mono}>{settings.sortableAttributes.join(", ")}</span>],
                            ]}
                        />
                    </SettingBlock>
                    <SettingBlock title="Synonyms" note="A search for the word also finds these.">
                        <dl className="space-y-1.5">
                            {Object.entries(settings.synonyms).map(([word, list]) => (
                                <div key={word} className="flex gap-3">
                                    <dt className={`${mono} w-[72px] shrink-0 text-[12.5px]`} style={{ color: g.text }}>
                                        {word}
                                    </dt>
                                    <dd className={`${mono} text-[12.5px]`} style={{ color: g.soft }}>
                                        {list.join(", ")}
                                    </dd>
                                </div>
                            ))}
                        </dl>
                    </SettingBlock>
                    <SettingBlock title="Stop words" note="Ignored in a search, unless every word is one.">
                        <div className="flex flex-wrap gap-1">
                            {settings.stopWords.map((word) => (
                                <span key={word} className={`${mono} rounded-[6px] px-1.5 py-0.5 text-[12px]`} style={{ background: "rgba(255,255,255,0.06)", color: g.soft }}>
                                    {word}
                                </span>
                            ))}
                        </div>
                    </SettingBlock>
                </div>
            ) : (
                <div className={`grid ${gap}`} style={{ gridTemplateColumns: "repeat(auto-fill, minmax(260px, 1fr))" }}>
                    <SettingBlock title="The query the app sends" note="multi_match, most_fields, fuzziness AUTO.">
                        <ol className="space-y-0.5">
                            {page.index.searchable.map((item) => (
                                <li key={item.field} className="flex h-7 items-center gap-2.5 text-[13px]">
                                    <span className={`${mono} flex-1`} style={{ color: g.text }}>
                                        {item.field}
                                    </span>
                                    <span className="tabular-nums text-[12.5px]" style={{ color: g.soft }}>
                                        boost {item.boost}
                                    </span>
                                </li>
                            ))}
                        </ol>
                    </SettingBlock>
                    <SettingBlock title="Index">
                        <Facts
                            labelWidth={110}
                            rows={[
                                ["Shards", `${page.index.primaries} primary, ${page.index.replicas} replica each`],
                                ["Refresh", esIndexSettings(page.index).refresh_interval],
                                ["Analyzers", <span key="a" className={mono}>fitfight_text, fitfight_french</span>],
                                ["Mapping", "strict: a new field is refused"],
                            ]}
                        />
                    </SettingBlock>
                    <SettingBlock title="Mapping">
                        <CodeBlock code={JSON.stringify((esMapping(page.index)[page.index.uid] as { mappings: { properties: unknown } }).mappings.properties, null, 2)} className="[--code-size:12px] [--code-leading:18px]" />
                    </SettingBlock>
                </div>
            )}
            {json ? null : (
                <section className={dense ? "mt-6" : "mt-9"}>
                    <h3 className="text-[13.5px] font-semibold tracking-[-0.005em]" style={{ color: g.text }}>
                        The request of this search
                    </h3>
                    <p className="mb-2 mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                        What the page sends for “{page.query}”, with the same key as the app.
                    </p>
                    <div className="max-w-[640px]">
                        <RequestCode page={page} />
                    </div>
                </section>
            )}
        </div>
    );
}

function SettingBlock({ title, note, children }: { title: string; note?: string; children: React.ReactNode }) {
    return (
        <section>
            <h3 className="text-[13.5px] font-semibold tracking-[-0.005em]" style={{ color: g.text }}>
                {title}
            </h3>
            {note ? (
                <p className="mb-2 mt-0.5 text-[12.5px]" style={{ color: g.mute }}>
                    {note}
                </p>
            ) : (
                <div className="mb-2" />
            )}
            {children}
        </section>
    );
}

// The indexes ------------------------------------------------------------------------------------------------------------------

/** The copies of an index's shards: primaries filled, replicas hollow, an unassigned replica dashed in yellow. */
export function ShardMap({ index, size = 14 }: { index: IndexDef; size?: number }) {
    const copies = shardCopies(index);
    const shards = [...new Set(copies.map((copy) => copy.shard))];
    const color = healthColor.green;
    return (
        <div role="img" aria-label={`${index.primaries} primary shards, ${index.replicas} replica each, ${index.unassigned ?? 0} unassigned`} className="flex items-end gap-2">
            {shards.map((shard) => (
                <div key={shard} className="flex flex-col items-center gap-[3px]">
                    {copies
                        .filter((copy) => copy.shard === shard)
                        .map((copy, i) => (
                            <span
                                key={i}
                                data-shard={copy.node ? (copy.primary ? "primary" : "replica") : "unassigned"}
                                title={copy.node ? `Shard ${shard}, ${copy.primary ? "primary" : "replica"} on ${copy.node}` : `Shard ${shard}, replica unassigned`}
                                className="block rounded-[3px]"
                                style={{
                                    width: size,
                                    height: size,
                                    background: copy.primary ? color : copy.node ? "transparent" : "rgba(232,196,104,0.12)",
                                    boxShadow: copy.primary ? undefined : copy.node ? `inset 0 0 0 1.5px ${color}` : undefined,
                                    outline: copy.node ? undefined : `1.5px dashed ${healthColor.yellow}`,
                                    outlineOffset: -1.5,
                                }}
                            />
                        ))}
                    <span className="text-[10.5px] tabular-nums leading-none" style={{ color: g.mute }}>
                        {shard}
                    </span>
                </div>
            ))}
        </div>
    );
}

export function HealthMark({ health }: { health: Health }) {
    return (
        <span className="inline-flex items-center gap-1.5 text-[12.5px]" style={{ color: health === "green" ? g.soft : healthColor[health] }}>
            <span aria-hidden className="size-[7px] rounded-full" style={{ background: healthColor[health] }} />
            {health.charAt(0).toUpperCase() + health.slice(1)}
        </span>
    );
}

/** The fields of a Meilisearch index and how many documents have each, as Meilisearch's fieldDistribution. */
function FieldShare({ page, index }: { page: SearchPage; index: IndexDef }) {
    if (!index.kind || !page.ready || index.kind !== page.index.kind) return null;
    const fields = Object.keys(page.docs[0]?.values ?? {});
    const total = page.docs.length;
    return (
        <ul className="mt-3 grid gap-x-6 gap-y-1" style={{ gridTemplateColumns: "repeat(auto-fill, minmax(190px, 1fr))" }}>
            {fields.map((field) => {
                const count = page.docs.reduce((sum, doc) => sum + (textOf(doc.values[field]) ? 1 : 0), 0);
                return (
                    <li key={field} className="flex items-center gap-2 text-[12.5px]">
                        <span className={`${mono} w-[92px] shrink-0 truncate`} style={{ color: g.soft }}>
                            {field}
                        </span>
                        <Meter value={count / total} color="rgba(237,236,234,0.45)" className="h-[4px] min-w-0 flex-1" />
                        <span className="w-[44px] shrink-0 text-right tabular-nums" style={{ color: g.mute }}>
                            {fmt.int(count)}
                        </span>
                    </li>
                );
            })}
        </ul>
    );
}

/** Every index of the connection: documents, size, last update; for Elasticsearch its health and its shards. */
export function IndexesView({ page, dense = false }: { page: SearchPage; dense?: boolean }) {
    const list = page.indexes.filter((index) => page.showHidden || !index.hidden);
    const hidden = page.indexes.filter((index) => index.hidden).length;
    const elastic = page.engine === "elastic";
    const health = clusterHealth();
    return (
        <div data-indexes>
            <div className="mb-4 flex flex-wrap items-baseline gap-x-4 gap-y-1">
                <span className="text-[13px]" style={{ color: g.soft }}>
                    {page.connection.server}
                </span>
                <span className={`${mono} min-w-0 truncate text-[12px]`} style={{ color: g.mute }}>
                    {page.connection.address}
                </span>
                {elastic ? (
                    <span className="text-[12.5px]" style={{ color: g.soft }}>
                        Cluster <HealthMark health={health} />
                    </span>
                ) : null}
            </div>
            <ul className={dense ? "space-y-1" : "space-y-2"}>
                {list.map((index) => (
                    <li key={index.uid} data-index-row={index.uid} className={`rounded-[12px] ${dense ? "px-3 py-2.5" : "px-4 py-3.5"}`} style={{ background: index.uid === page.index.uid ? "rgba(255,255,255,0.055)" : "rgba(255,255,255,0.03)" }}>
                        <div className="flex flex-wrap items-center gap-x-5 gap-y-2">
                            <div className="min-w-[180px] flex-1">
                                <div className="flex items-center gap-2.5">
                                    <span className={`${mono} text-[13px] font-medium`} style={{ color: g.text }}>
                                        {index.uid}
                                    </span>
                                    {index.health ? <HealthMark health={index.health} /> : null}
                                    {index.hidden ? <Badge>Hidden</Badge> : null}
                                </div>
                                <div className="mt-0.5 flex flex-wrap gap-x-4 text-[12.5px] tabular-nums" style={{ color: g.mute }}>
                                    <span>
                                        <span style={{ color: g.soft }}>{fmt.int(index.documents)}</span> documents
                                    </span>
                                    <span>{fmt.bytes(index.bytes)}</span>
                                    <span>Updated {index.updated}</span>
                                    {!elastic ? <span>Primary key {index.primaryKey}</span> : null}
                                </div>
                            </div>
                            {elastic && index.primaries ? (
                                <div className="flex items-center gap-4">
                                    <ShardMap index={index} size={dense ? 11 : 13} />
                                    <span className="w-[112px] text-[12px] leading-[1.45]" style={{ color: g.mute }}>
                                        {index.primaries} primary, {index.replicas} replica{index.unassigned ? <span style={{ color: healthColor.yellow }}>, {index.unassigned} unassigned</span> : null}
                                    </span>
                                </div>
                            ) : null}
                            {index.kind ? (
                                <Button size="sm" tone="quiet" onClick={() => page.openIndex(index.uid)}>
                                    Search
                                </Button>
                            ) : (
                                <span className="text-[12px]" style={{ color: g.mute }}>
                                    System index
                                </span>
                            )}
                        </div>
                        {index.why ? (
                            <p className="mt-2.5 max-w-[78ch] text-[12.5px] leading-[1.55]" style={{ color: g.soft }}>
                                <span style={{ color: healthColor.yellow }}>Why yellow: </span>
                                {index.why}
                            </p>
                        ) : null}
                        {!elastic && !dense ? <FieldShare page={page} index={index} /> : null}
                    </li>
                ))}
            </ul>
            {hidden ? (
                <label className="mt-3 inline-flex items-center gap-2.5 px-1 text-[12.5px]" style={{ color: g.soft }}>
                    <Switch on={page.showHidden} onChange={page.setShowHidden} label="Show hidden indexes" />
                    Show hidden indexes ({hidden})
                </label>
            ) : null}
            {elastic ? <Nodes dense={dense} /> : null}
        </div>
    );
}

function Nodes({ dense }: { dense: boolean }) {
    const nodes = elasticNodes;
    return (
        <section className={dense ? "mt-5" : "mt-8"}>
            <h3 className="mb-2 text-[13.5px] font-semibold" style={{ color: g.text }}>
                Nodes
            </h3>
            <ul className="space-y-1">
                {nodes.map((node) => (
                    <li key={node.name} className="grid items-center gap-x-4 px-1 text-[12.5px]" style={{ gridTemplateColumns: "64px minmax(90px,1fr) minmax(120px,1.2fr) minmax(120px,1.2fr) 64px", height: dense ? 26 : 30 }}>
                        <span className={mono} style={{ color: g.text }}>
                            {node.name}
                        </span>
                        <span style={{ color: g.mute }}>{node.role}</span>
                        <span className="flex items-center gap-2" style={{ color: g.mute }}>
                            Heap <Meter value={node.heap} color={hues[0]} className="h-[4px] flex-1" />
                            <span className="w-8 text-right tabular-nums">{Math.round(node.heap * 100)}%</span>
                        </span>
                        <span className="flex items-center gap-2" style={{ color: g.mute }}>
                            Disk <Meter value={node.disk} color={hues[6]} className="h-[4px] flex-1" />
                            <span className="w-8 text-right tabular-nums">{Math.round(node.disk * 100)}%</span>
                        </span>
                        <span className="text-right tabular-nums" style={{ color: g.mute }}>
                            {node.shards} shards
                        </span>
                    </li>
                ))}
            </ul>
        </section>
    );
}

/** The request the page sends for this search, as the store's own JSON. */
export function RequestCode({ page }: { page: SearchPage }) {
    return <CodeBlock code={JSON.stringify(requestOf(page.index, page.query, page.filters, page.sort, page.index.searchable, 20), null, 2)} className="[--code-size:12px] [--code-leading:18px]" />;
}

/** Scrolls the selected row into view when the selection changes from outside the list. */
export function useScrollToSelected(selected: Hit | undefined) {
    const ref = useRef<HTMLDivElement>(null);
    useEffect(() => {
        ref.current?.querySelector('[aria-current="true"]')?.scrollIntoView({ block: "nearest" });
    }, [selected]);
    return ref;
}

export type { SearchField };
