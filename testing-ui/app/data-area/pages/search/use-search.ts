"use client";

// The state of the Search page, shared by its five variants: the connection, the index, the words, the filters, the
// sort, the hit being explained and the one it is compared with, Compare and its draft, and the state a screenshot asks.

import { useCallback, useEffect, useMemo, useState } from "react";
import { connectionById, type AgentTag, type Connection } from "../../data";
import { alternativeFields, docsOf, docsReady, indexById, indexesOf, movesOf, search, titleOf, type Engine, type Filters, type Hit, type IndexDef, type Result, type SearchField, type Sort } from "./logic";

export type View = "search" | "compare" | "settings" | "indexes";
export type CompareMode = "setting" | "phrasing";

type Start = { engine: Engine; index: string | null; query: string; filters: Filters; sort: Sort; view: View; compareMode: CompareMode; second: string; explain: boolean };
const start: Start = { engine: "meili", index: null, query: "léa runners", filters: {}, sort: "relevance", view: "search", compareMode: "setting", second: "", explain: false };

/** The states a screenshot can open, with what each one sets. */
const starts: Record<string, Partial<Start>> = {
    typing: { query: "léa run" },
    filtered: { filters: { city: ["Paris"] } },
    why: { explain: true },
    sorted: { sort: "newest" },
    empty: { query: "swim annecy" },
    compare: { view: "compare", query: "canal runners" },
    "compare-phrasing": { view: "compare", compareMode: "phrasing", query: "swim annecy", second: "annecy swim" },
    settings: { view: "settings" },
    indexes: { view: "indexes" },
    elastic: { engine: "elastic", view: "indexes" },
    "elastic-why": { engine: "elastic", explain: true },
};
export const pageStates = Object.keys(starts);

const firstIndex = (engine: Engine) => indexesOf(engine).find((index) => index.kind === "fighter")?.uid ?? indexesOf(engine)[0].uid;
const connectionOf = (engine: Engine): Connection => connectionById.get(engine === "meili" ? "meili" : "elastic") ?? [...connectionById.values()][0];
const noResult: Result = { hits: [], total: 0, ms: 0, facets: {}, terms: [], matchedBeforeFilters: 0 };

/** The rule ranks of a hit in one string, to find where the ranking takes a step. */
const signature = (hit: Hit) => (hit.meili ? hit.meili.rules.map((rule) => rule.rank).join(",") : hit.score.toFixed(4));
/** The hit the page explains first: the first one that ranks below the one above for a reason, not a tie. */
function telling(hits: Hit[]): Hit | undefined {
    for (let i = 1; i < Math.min(hits.length, 30); i++) if (signature(hits[i]) !== signature(hits[i - 1])) return hits[i];
    return hits[1] ?? hits[0];
}

export function useSearchPage(state: string | null) {
    const asked = { ...start, ...(state ? starts[state] : undefined) };
    const [engine, setEngineState] = useState<Engine>(asked.engine);
    const [uid, setUid] = useState(asked.index ?? firstIndex(asked.engine));
    const [query, setQueryState] = useState(asked.query);
    const [filters, setFilters] = useState<Filters>(asked.filters);
    const [sort, setSortState] = useState<Sort>(asked.sort);
    const [view, setView] = useState<View>(asked.view);
    const [limit, setLimit] = useState(20);
    const [selectedId, setSelectedId] = useState<string | null>(null);
    const [againstId, setAgainstId] = useState<string | null>(null);
    const [explain, setExplain] = useState(asked.explain);
    const [compareMode, setCompareMode] = useState<CompareMode>(asked.compareMode);
    const [second, setSecond] = useState(asked.second);
    const [drafts, setDrafts] = useState<Record<string, SearchField[]>>({});
    const [showHidden, setShowHidden] = useState(false);
    // A variant that always compares (the bench) asks for the second search while it is shown.
    const [bench, setBench] = useState(false);

    const index: IndexDef = indexById(engine, uid);
    const connection = connectionOf(engine);
    const production = connection.tag === "production";

    // A big index (112,418 notes) is read once, after a frame, so the page can say it is reading.
    const [readyKind, setReadyKind] = useState<string | null>(() => (index.kind && docsReady(index.kind) ? index.kind : null));
    const ready = index.kind !== null && (readyKind === index.kind || docsReady(index.kind));
    useEffect(() => {
        if (!index.kind || ready) return;
        const kind = index.kind;
        const id = setTimeout(() => {
            docsOf(kind);
            setReadyKind(kind);
        }, 60);
        return () => clearTimeout(id);
    }, [index.kind, ready]);

    const docs = useMemo(() => (ready && index.kind ? docsOf(index.kind) : []), [ready, index.kind]);
    const result = useMemo(() => (ready ? search(index, docs, query, filters, sort) : noResult), [ready, index, docs, query, filters, sort]);
    const shown = result.hits.slice(0, limit);
    const rankOf = useCallback((hit: Hit) => result.hits.indexOf(hit) + 1, [result]);
    const topScore = useMemo(() => result.hits.reduce((top, hit) => Math.max(top, hit.score), 0), [result]);

    // The hit explained, and the one it is compared with: by default the hit just above it.
    const selected = result.hits.find((hit) => hit.doc.id === selectedId) ?? telling(result.hits);
    const selectedRank = selected ? rankOf(selected) : 0;
    const neighbour = selected ? (selectedRank > 1 ? result.hits[selectedRank - 2] : result.hits[1]) : undefined;
    const pickedAgainst = result.hits.find((hit) => hit.doc.id === againstId && hit !== selected);
    const against = pickedAgainst ?? neighbour;

    // Compare: the same words with the draft setting, or another phrasing with the same setting and filters.
    const draftKey = `${engine}:${uid}`;
    const draft = drafts[draftKey] ?? alternativeFields(index);
    const setDraft = (fields: SearchField[]) => setDrafts((all) => ({ ...all, [draftKey]: fields }));
    const resetDraft = () => setDrafts((all) => ({ ...all, [draftKey]: index.searchable }));
    const compared = useMemo(() => {
        if (!ready || (view !== "compare" && !(bench && view === "search"))) return null;
        const right = compareMode === "setting" ? search(index, docs, query, filters, sort, draft) : search(index, docs, second, filters, sort);
        const leftTop = result.hits.slice(0, 20);
        const rightTop = right.hits.slice(0, 20);
        return { right, leftTop, rightTop, ...movesOf(leftTop, rightTop) };
    }, [ready, view, bench, compareMode, index, docs, query, filters, sort, draft, second, result]);

    const setEngine = (next: Engine) => {
        if (next === engine) return;
        setEngineState(next);
        setUid(firstIndex(next));
        setFilters({});
        setSelectedId(null);
        setAgainstId(null);
        setLimit(20);
    };
    const openIndex = (next: string) => {
        setUid(next);
        setFilters({});
        setSelectedId(null);
        setAgainstId(null);
        setLimit(20);
        setView((current) => (current === "indexes" ? "search" : current));
    };
    const setQuery = (next: string) => {
        setQueryState(next);
        setLimit(20);
        setAgainstId(null);
    };
    const toggleFilter = (field: string, value: string) => {
        setFilters((all) => {
            const list = all[field] ?? [];
            const nextList = list.includes(value) ? list.filter((item) => item !== value) : [...list, value];
            return { ...all, [field]: nextList };
        });
        setLimit(20);
    };
    const clearFilters = () => setFilters({});
    const setSort = (next: Sort) => {
        setSortState(next);
        setLimit(20);
    };
    const select = (hit: Hit) => {
        setSelectedId(hit.doc.id);
        setAgainstId(null);
    };
    const filterCount = Object.values(filters).reduce((sum, list) => sum + list.length, 0);

    /** What "Send to agent" puts in the composer, for a hit explained or for a comparison. */
    const whyTag = (hit: Hit, other: Hit | undefined): AgentTag => ({
        kind: "query",
        label: `${uid}: why ${titleOf(hit.doc)} is #${rankOf(hit)}`,
        detail: `The search “${query}”, the settings of ${uid}, and the score details of #${rankOf(hit)}${other ? ` and #${rankOf(other)}` : ""}`,
    });
    const draftSummary = (): string => {
        if (compareMode === "phrasing") return `“${query}” against “${second}”`;
        if (engine === "meili") {
            const now = index.searchable.map((item) => item.field);
            const at = draft.findIndex((item, i) => item.field !== now[i]);
            return at < 0 ? "same settings" : `${draft[at].field} before ${now[at]}`;
        }
        const changed = draft.filter((item) => index.searchable.find((field) => field.field === item.field)?.boost !== item.boost);
        return changed.length ? changed.map((item) => `${item.field} boosted to ${item.boost}`).join(", ") : "same boosts";
    };
    const compareTag = (): AgentTag => {
        const moved = compared ? [...compared.moves.values()].filter((move) => move.kind !== "same").length : 0;
        return { kind: "query", label: `${uid}: ${draftSummary()}, ${moved} hits moved`, detail: "Both searches, both top 20 and what moved, to change the setup of the index in the code" };
    };

    return {
        state,
        engine,
        setEngine,
        connection,
        production,
        index,
        indexes: indexesOf(engine),
        openIndex,
        showHidden,
        setShowHidden,
        ready,
        docs,
        query,
        setQuery,
        filters,
        toggleFilter,
        clearFilters,
        filterCount,
        sort,
        setSort,
        view,
        setView,
        result,
        shown,
        more: result.hits.length > limit,
        loadMore: () => setLimit((value) => value + 20),
        rankOf,
        topScore,
        selected,
        select,
        against,
        setAgainst: (hit: Hit) => setAgainstId(hit.doc.id),
        explain,
        setExplain,
        compareMode,
        setCompareMode,
        second,
        setSecond,
        draft,
        setDraft,
        resetDraft,
        draftSummary,
        compared,
        setBench,
        whyTag,
        compareTag,
    };
}

export type SearchPage = ReturnType<typeof useSearchPage>;
