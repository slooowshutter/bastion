// Search (12.8.3): a small Meilisearch and a small Elasticsearch, run on the shared fake data, so the page answers
// like the app's own search. Everything here is deterministic: the same query gives the same hits, scores and times.
// Built locally from data.ts (and named in the report so it can move there): the 640 documents of the `fights` index,
// the 112,418 documents of `activity-notes-2026.11`, the settings of `fights`, the Elasticsearch mappings and queries,
// and the last update of the Elasticsearch indexes.

import { activityNote, elasticIndexes, fighterDocs, fights, hash, meiliIndexes, meiliSettings, people, personById } from "../../data";

export type Engine = "meili" | "elastic";
export type DocKind = "fighter" | "fight" | "note";
export type FieldValue = string | string[] | number | null;
export type SearchDoc = { at: number; id: string; kind: DocKind; values: Record<string, FieldValue> };
export type Health = "green" | "yellow" | "red";

export type IndexDef = {
    engine: Engine;
    uid: string;
    /** What its documents are; null for a system index the page does not search. */
    kind: DocKind | null;
    documents: number;
    bytes: number;
    updated: string;
    primaryKey: string;
    /** Meilisearch: the order is the attribute rule. Elasticsearch: the fields of the multi_match, with their boosts. */
    searchable: SearchField[];
    facets: string[];
    dateField: string | null;
    health?: Health;
    primaries?: number;
    replicas?: number;
    unassigned?: number;
    why?: string;
    hidden?: boolean;
};
export type SearchField = { field: string; boost: number };

// The indexes ---------------------------------------------------------------------------------------------------------

const fighterFields: SearchField[] = meiliSettings.searchableAttributes.map((field) => ({ field, boost: 1 }));
const esFighterFields: SearchField[] = [
    { field: "name", boost: 2 },
    { field: "username", boost: 1 },
    { field: "club", boost: 1 },
    { field: "city", boost: 1 },
    { field: "bio", boost: 0.5 },
];
const fightFields: SearchField[] = ["name", "created_by", "loser_action"].map((field) => ({ field, boost: 1 }));
const esFightFields: SearchField[] = [
    { field: "name", boost: 2 },
    { field: "created_by", boost: 1 },
    { field: "loser_action", boost: 0.5 },
];
const esUpdated: Record<string, string> = { "fights-v3": "Today 18:40", "fighters-v7": "Today 18:12", "activity-notes-2026.11": "Today 18:41", ".kibana_8.17.0_001": "Today 09:03" };

export const indexes: IndexDef[] = [
    ...meiliIndexes.map((index): IndexDef => {
        const fighter = index.uid === "fighters";
        return {
            engine: "meili",
            uid: index.uid,
            kind: fighter ? "fighter" : "fight",
            documents: index.documents,
            bytes: index.bytes,
            updated: index.updated,
            primaryKey: index.primaryKey,
            searchable: fighter ? fighterFields : fightFields,
            facets: fighter ? meiliSettings.filterableAttributes : ["status", "metric", "sport"],
            dateField: fighter ? "created_at" : "starts_at",
        };
    }),
    ...elasticIndexes.map((index): IndexDef => {
        const kind: DocKind | null = index.name.startsWith("fighters") ? "fighter" : index.name.startsWith("fights") ? "fight" : index.name.startsWith("activity") ? "note" : null;
        return {
            engine: "elastic",
            uid: index.name,
            kind,
            documents: index.docs,
            bytes: index.bytes,
            updated: esUpdated[index.name] ?? "Today",
            primaryKey: "_id",
            searchable: kind === "fighter" ? esFighterFields : kind === "fight" ? esFightFields : kind === "note" ? [{ field: "text", boost: 1 }] : [],
            facets: kind === "fighter" ? ["city", "club", "sports"] : kind === "fight" ? ["status", "metric", "sport"] : kind === "note" ? ["sport_type"] : [],
            dateField: kind === "fighter" ? "created_at" : kind === "fight" ? "starts_at" : kind === "note" ? "date" : null,
            health: index.health,
            primaries: index.primaries,
            replicas: index.replicas,
            unassigned: index.unassigned,
            why: "why" in index ? index.why : undefined,
            hidden: "hidden" in index ? index.hidden : undefined,
        };
    }),
];
export const indexesOf = (engine: Engine) => indexes.filter((index) => index.engine === engine);
export const indexById = (engine: Engine, uid: string) => indexes.find((index) => index.engine === engine && index.uid === uid) ?? indexesOf(engine)[0];

/** The settings of a Meilisearch index, as `GET /indexes/<uid>/settings` returns them. `fights` is built here. */
export function meiliSettingsOf(index: IndexDef) {
    return {
        rankingRules: meiliSettings.rankingRules,
        searchableAttributes: index.searchable.map((item) => item.field),
        filterableAttributes: index.facets,
        sortableAttributes: index.dateField ? [index.dateField] : [],
        synonyms: meiliSettings.synonyms,
        stopWords: meiliSettings.stopWords,
        typoTolerance: meiliSettings.typoTolerance,
    };
}

/** The draft of "Compare, another setting": Meilisearch puts `bio` first (data.ts), Elasticsearch boosts `bio` to 3. */
export function alternativeFields(index: IndexDef): SearchField[] {
    if (index.engine === "meili") {
        const order = index.kind === "fighter" ? meiliSettings.alternative.searchableAttributes : ["loser_action", "name", "created_by"];
        return order.map((field) => ({ field, boost: 1 }));
    }
    const long = index.kind === "fighter" ? "bio" : index.kind === "fight" ? "loser_action" : "text";
    return index.searchable.map((item) => (item.field === long ? { ...item, boost: 3 } : item));
}

// Elasticsearch, the cluster ---------------------------------------------------------------------------------------------

export type ShardCopy = { shard: number; primary: boolean; node: string | null };
/** Where each copy of an index's shards lives. The unassigned replica of fighters-v7 is the one of shard 2 (data.ts says why). */
export function shardCopies(index: IndexDef): ShardCopy[] {
    const nodes = ["es-0", "es-1", "es-2"];
    const copies: ShardCopy[] = [];
    const seed = hash(index.uid);
    for (let shard = 0; shard < (index.primaries ?? 0); shard++) {
        const home = (seed + shard) % nodes.length;
        copies.push({ shard, primary: true, node: nodes[home] });
        for (let replica = 0; replica < (index.replicas ?? 0); replica++) {
            const unassigned = index.unassigned && shard === (index.primaries ?? 1) - 1 && replica < index.unassigned;
            copies.push({ shard, primary: false, node: unassigned ? null : nodes[(home + 1 + replica) % nodes.length] });
        }
    }
    return copies;
}
export const clusterHealth = (): Health => (indexesOf("elastic").some((index) => index.health === "red") ? "red" : indexesOf("elastic").some((index) => index.health === "yellow") ? "yellow" : "green");

/** The mapping of an Elasticsearch index, as `GET <index>/_mapping` returns it (built here from the fields of its documents). */
export function esMapping(index: IndexDef): Record<string, unknown> {
    const text = (analyzer = "fitfight_text") => ({ type: "text", analyzer, fields: { keyword: { type: "keyword", ignore_above: 256 } } });
    const properties: Record<string, unknown> =
        index.kind === "fighter"
            ? { name: text(), username: { type: "text", analyzer: "fitfight_text", fields: { keyword: { type: "keyword" } } }, city: text(), club: text(), sports: { type: "keyword" }, bio: { type: "text", analyzer: "fitfight_french" }, created_at: { type: "date" } }
            : index.kind === "fight"
              ? { name: text(), created_by: text(), loser_action: { type: "text", analyzer: "fitfight_text" }, status: { type: "keyword" }, metric: { type: "keyword" }, sport: { type: "keyword" }, members: { type: "integer" }, starts_at: { type: "date" } }
              : index.kind === "note"
                ? { text: { type: "text", analyzer: "fitfight_text" }, sport_type: { type: "keyword" }, distance_km: { type: "float" }, athlete: { type: "keyword" }, date: { type: "date" } }
                : { type: { type: "keyword" }, "config.buildNum": { type: "integer" }, updated_at: { type: "date" } };
    return { [index.uid]: { mappings: { dynamic: "strict", properties } } };
}
export const esIndexSettings = (index: IndexDef) => ({
    number_of_shards: index.primaries ?? 1,
    number_of_replicas: index.replicas ?? 1,
    refresh_interval: index.kind === "note" ? "30s" : "1s",
    analysis: { analyzer: { fitfight_text: { tokenizer: "standard", filter: ["lowercase", "asciifolding"] }, fitfight_french: { tokenizer: "standard", filter: ["lowercase", "asciifolding", "french_stop"] } } },
});

// The documents --------------------------------------------------------------------------------------------------------

const DAY = 86_400_000;
const docCache = new Map<DocKind, SearchDoc[]>();

function buildDocs(kind: DocKind): SearchDoc[] {
    if (kind === "fighter")
        return fighterDocs().map((doc, at) => ({ at, id: doc.id, kind, values: { name: doc.name, username: doc.username, city: doc.city, club: doc.club, sports: doc.sports, bio: doc.bio, created_at: doc.created_at } }));
    if (kind === "fight")
        // 640 fights: the 64 of the Postgres table, then the earlier rounds the same groups ran (a rerun takes a number).
        return Array.from({ length: 640 }, (_, at) => {
            const base = fights[at % fights.length];
            const round = Math.floor(at / fights.length);
            const name = round === 0 ? base.name : `${base.name.replace(/ \d+$/, "")} ${round + 1}`;
            const starts = Date.parse(base.startsAt) - round * 35 * DAY;
            const status = round === 0 ? base.status : base.status === "cancelled" ? "cancelled" : "finished";
            return {
                at,
                id: round === 0 ? base.id : `${base.id.slice(0, 24)}${(hash(`${base.id}${round}`) % 0xffffffffffff).toString(16).padStart(12, "0")}`,
                kind,
                values: { name, created_by: personById.get(base.createdBy)?.displayName ?? null, loser_action: base.loserAction, status, metric: base.metric, sport: base.sport, members: base.memberIds.length, starts_at: new Date(starts).toISOString() },
            };
        });
    return Array.from({ length: 112_418 }, (_, at) => {
        const note = activityNote(at);
        return { at, id: `note-${(41_200_000 + at * 7).toString(36)}`, kind, values: { text: note.text, sport_type: note.sport, distance_km: note.distanceKm, athlete: people[note.athleteIndex].displayName, date: note.date } };
    });
}
export const docsReady = (kind: DocKind) => docCache.has(kind);
export function docsOf(kind: DocKind): SearchDoc[] {
    let docs = docCache.get(kind);
    if (!docs) {
        docs = buildDocs(kind);
        docCache.set(kind, docs);
    }
    return docs;
}

export const textOf = (value: FieldValue | undefined): string => (value === null || value === undefined ? "" : Array.isArray(value) ? value.join(", ") : String(value));

// Words -----------------------------------------------------------------------------------------------------------------

export type Token = { word: string; start: number; end: number; pos: number };
const fold = (text: string) => text.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase();
const tokenCache = new Map<string, Token[]>();
export function tokenize(text: string): Token[] {
    const cached = tokenCache.get(text);
    if (cached) return cached;
    const tokens: Token[] = [];
    const pattern = /[\p{L}\p{N}]+/gu;
    let match: RegExpExecArray | null;
    let pos = 0;
    while ((match = pattern.exec(text))) tokens.push({ word: fold(match[0]), start: match.index, end: match.index + match[0].length, pos: pos++ });
    if (tokenCache.size < 60_000) tokenCache.set(text, tokens);
    return tokens;
}

/** Damerau-Levenshtein (adjacent swaps count as one), stopping as soon as the distance passes `max`. */
export function editDistance(a: string, b: string, max: number): number {
    if (Math.abs(a.length - b.length) > max) return max + 1;
    let before: number[] = [];
    let previous = Array.from({ length: b.length + 1 }, (_, j) => j);
    for (let i = 1; i <= a.length; i++) {
        const current = [i];
        let rowMin = i;
        for (let j = 1; j <= b.length; j++) {
            let value = Math.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
            if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) value = Math.min(value, before[j - 2] + 1);
            current[j] = value;
            rowMin = Math.min(rowMin, value);
        }
        if (rowMin > max) return max + 1;
        before = previous;
        previous = current;
    }
    return previous[b.length];
}

export type Term = { typed: string; word: string; prefix: boolean; typos: number; synonyms: string[] };
type WordMatch = { typos: number; exact: boolean; prefixLength?: number };

/** The words of a search, as the engine reads them: stop words dropped, the last word a prefix while it is being typed. */
export function parseQuery(query: string, engine: Engine): Term[] {
    const tokens = tokenize(query);
    const kept = engine === "meili" && tokens.some((token) => !meiliSettings.stopWords.includes(token.word)) ? tokens.filter((token) => !meiliSettings.stopWords.includes(token.word)) : tokens;
    const typing = !/\s$/.test(query);
    const { oneTypo, twoTypos } = meiliSettings.typoTolerance;
    return kept.map((token, index) => {
        const length = token.word.length;
        // Elasticsearch's fuzziness AUTO: one edit from 3 letters, two from 6. Meilisearch's: one from 5, two from 9.
        const typos = engine === "meili" ? (length >= twoTypos ? 2 : length >= oneTypo ? 1 : 0) : length >= 6 ? 2 : length >= 3 ? 1 : 0;
        return { typed: query.slice(token.start, token.end), word: token.word, prefix: typing && index === kept.length - 1, typos, synonyms: engine === "meili" ? (meiliSettings.synonyms[token.word] ?? []).map(fold) : [] };
    });
}

function matchWord(term: Term, word: string, typosOn: boolean): WordMatch | null {
    if (word === term.word) return { typos: 0, exact: true };
    if (term.synonyms.includes(word)) return { typos: 0, exact: false };
    if (term.prefix && word.startsWith(term.word)) return { typos: 0, exact: false, prefixLength: term.word.length };
    if (!typosOn || !term.typos) return null;
    const distance = editDistance(term.word, word, term.typos);
    if (distance <= term.typos) return { typos: distance, exact: false };
    if (term.prefix && word.length > term.word.length) {
        const start = editDistance(term.word, word.slice(0, term.word.length), term.typos);
        if (start <= term.typos) return { typos: start, exact: false, prefixLength: term.word.length };
    }
    return null;
}

/** Each term's matching words, looked up once per search in a cache, then reused for every document. */
type Matcher = { terms: Term[]; match: (termIndex: number, word: string) => WordMatch | null };
function makeMatcher(terms: Term[]): Matcher {
    const caches = terms.map(() => new Map<string, WordMatch | null>());
    return {
        terms,
        match: (termIndex, word) => {
            const cache = caches[termIndex];
            let found = cache.get(word);
            if (found === undefined) {
                found = matchWord(terms[termIndex], word, true);
                cache.set(word, found);
            }
            return found;
        },
    };
}

/** The ranges of a text to draw as matched, for the highlights. A prefix lights only the typed letters. */
export function marksIn(text: string, terms: Term[], typosOn = true): [number, number][] {
    if (!text || !terms.length) return [];
    const marks: [number, number][] = [];
    for (const token of tokenize(text)) {
        for (const term of terms) {
            const found = matchWord(term, token.word, typosOn);
            if (found) {
                marks.push([token.start, found.prefixLength ? Math.min(token.end, token.start + found.prefixLength) : token.end]);
                break;
            }
        }
    }
    return marks;
}

/** A long text cut around its first match, as Meilisearch's crop does: about `words` words, with "…" where it was cut. */
export function cropAround(text: string, marks: [number, number][], words = 18): { text: string; marks: [number, number][] } {
    const tokens = tokenize(text);
    if (tokens.length <= words) return { text, marks };
    const first = marks.length ? tokens.findIndex((token) => token.start >= marks[0][0]) : 0;
    const from = Math.max(0, Math.min(Math.max(0, first - 4), tokens.length - words));
    const to = Math.min(tokens.length - 1, from + words - 1);
    const start = from === 0 ? 0 : tokens[from].start;
    const end = to === tokens.length - 1 ? text.length : tokens[to].end;
    const lead = start > 0 ? "…" : "";
    const cut = `${lead}${text.slice(start, end)}${end < text.length ? "…" : ""}`;
    return { text: cut, marks: marks.filter(([a, b]) => a >= start && b <= end).map(([a, b]) => [a - start + lead.length, b - start + lead.length]) };
}

// Meilisearch: the ranking rules --------------------------------------------------------------------------------------------

export type RuleId = "words" | "typo" | "proximity" | "attribute" | "exactness";
export const ruleIds: RuleId[] = ["words", "typo", "proximity", "attribute", "exactness"];
export const ruleName: Record<RuleId, string> = { words: "Words", typo: "Typos", proximity: "Proximity", attribute: "Attribute", exactness: "Exactness" };
export type RuleScore = { id: RuleId; rank: number; max: number; score: number };
type Occurrence = { field: string; fieldIndex: number; pos: number; typos: number; exact: boolean; word: string; typed: string };
export type MeiliDetail = {
    rules: RuleScore[];
    matched: number;
    total: number;
    missing: string[];
    typos: { typed: string; read: string }[];
    proximity: number;
    proximityFields: string[];
    bestField: string;
    bestFieldIndex: number;
    position: number;
    matchType: "exactMatch" | "matchesStart" | "noExactMatch";
    exactField: string | null;
    exactWords: number;
    fields: number;
};

function proximityCost(a: Occurrence, b: Occurrence): number {
    if (a.field !== b.field) return 8;
    return b.pos > a.pos ? Math.min(b.pos - a.pos, 7) : Math.min(a.pos - b.pos + 1, 7);
}

function evaluateMeili(doc: SearchDoc, fields: SearchField[], matcher: Matcher): MeiliDetail | null {
    const terms = matcher.terms;
    const occurrences: Occurrence[][] = terms.map(() => []);
    const fieldWords: { field: string; words: string[] }[] = [];
    fields.forEach(({ field }, fieldIndex) => {
        const text = textOf(doc.values[field]);
        if (!text) return;
        const tokens = tokenize(text);
        fieldWords.push({ field, words: tokens.map((token) => token.word) });
        const typosOn = !meiliSettings.typoTolerance.disableOnAttributes.includes(field);
        for (const token of tokens) {
            for (let i = 0; i < terms.length; i++) {
                const found = typosOn ? matcher.match(i, token.word) : matchWord(terms[i], token.word, false);
                if (found) occurrences[i].push({ field, fieldIndex, pos: token.pos, typos: found.typos, exact: found.exact, word: token.word, typed: text.slice(token.start, token.end) });
            }
        }
    });
    // The matching strategy "last": the words are dropped from the end until the document matches.
    let matched = 0;
    while (matched < terms.length && occurrences[matched].length) matched++;
    if (!matched) return null;
    const total = terms.length;
    const best = occurrences.slice(0, matched).map((list) => list.reduce((a, b) => (b.typos < a.typos || (b.typos === a.typos && (b.fieldIndex < a.fieldIndex || (b.fieldIndex === a.fieldIndex && b.pos < a.pos))) ? b : a)));
    const typoCount = best.reduce((sum, occurrence) => sum + occurrence.typos, 0);
    const maxTypos = terms.reduce((sum, term) => sum + term.typos, 0);
    let proximity = 0;
    const proximityFields = new Set<string>();
    for (let i = 0; i + 1 < matched; i++) {
        let cheapest = 9;
        let pair: [Occurrence, Occurrence] | null = null;
        for (const a of occurrences[i])
            for (const b of occurrences[i + 1]) {
                const cost = proximityCost(a, b);
                if (cost < cheapest) {
                    cheapest = cost;
                    pair = [a, b];
                }
            }
        proximity += cheapest;
        if (pair) {
            proximityFields.add(pair[0].field);
            proximityFields.add(pair[1].field);
        }
    }
    const maxProximity = 8 * (matched - 1);
    const all = occurrences.slice(0, matched).flat();
    const bestFieldIndex = Math.min(...all.map((occurrence) => occurrence.fieldIndex));
    const position = Math.min(...all.filter((occurrence) => occurrence.fieldIndex === bestFieldIndex).map((occurrence) => occurrence.pos));
    const count = fields.length;
    const words = terms.map((term) => term.word);
    let matchType: MeiliDetail["matchType"] = "noExactMatch";
    let exactField: string | null = null;
    for (const item of fieldWords) {
        if (item.words.length === words.length && item.words.every((word, i) => word === words[i])) {
            matchType = "exactMatch";
            exactField = item.field;
            break;
        }
        if (matchType === "noExactMatch" && words.length > 0 && item.words.length > words.length && words.every((word, i) => item.words[i] === word)) {
            matchType = "matchesStart";
            exactField = item.field;
        }
    }
    const exactWords = best.filter((occurrence) => occurrence.exact).length;
    const exactnessRank = matchType === "exactMatch" ? total + 3 : matchType === "matchesStart" ? total + 2 : 1 + exactWords;
    const rules: RuleScore[] = [
        { id: "words", rank: matched, max: total, score: 0 },
        { id: "typo", rank: maxTypos - typoCount + 1, max: maxTypos + 1, score: 0 },
        { id: "proximity", rank: maxProximity - proximity + 1, max: maxProximity + 1, score: 0 },
        { id: "attribute", rank: (count - bestFieldIndex - 1) * 10 + (10 - Math.min(position, 9)), max: count * 10, score: 0 },
        { id: "exactness", rank: exactnessRank, max: total + 3, score: 0 },
    ];
    for (const rule of rules) rule.score = rule.rank / rule.max;
    return {
        rules,
        matched,
        total,
        missing: terms.slice(matched).map((term) => term.typed),
        typos: best.flatMap((occurrence, i) => (occurrence.typos ? [{ typed: terms[i].typed, read: occurrence.typed }] : [])),
        proximity,
        proximityFields: [...proximityFields],
        bestField: fields[bestFieldIndex].field,
        bestFieldIndex,
        position,
        matchType,
        exactField,
        exactWords,
        fields: count,
    };
}

/** Meilisearch's `_rankingScore`: the ranks of the rules read as one number in mixed radix, so the first rule weighs most. */
export function globalScore(rules: RuleScore[]): number {
    let rank = 1;
    let max = 1;
    for (const rule of rules) {
        rank = (rank - 1) * rule.max + rule.rank;
        max *= rule.max;
    }
    return rank / max;
}

// Elasticsearch: BM25 -------------------------------------------------------------------------------------------------------

export type EsPart = { field: string; term: string; word: string; /** The word as the document writes it. */ shown: string; weight: number; boost: number; idf: number; tf: number; freq: number; n: number; N: number; dl: number; avgdl: number; edits: number };
type FieldStats = { df: Map<string, number>; withField: number; avgdl: number };
const statsCache = new Map<string, Map<string, FieldStats>>();

function fieldStats(index: IndexDef, docs: SearchDoc[]): Map<string, FieldStats> {
    const key = `${index.engine}:${index.uid}`;
    const cached = statsCache.get(key);
    if (cached) return cached;
    const stats = new Map<string, FieldStats>();
    for (const { field } of index.searchable) {
        const df = new Map<string, number>();
        let withField = 0;
        let length = 0;
        for (const doc of docs) {
            const text = textOf(doc.values[field]);
            if (!text) continue;
            withField++;
            const tokens = tokenize(text);
            length += tokens.length;
            for (const word of new Set(tokens.map((token) => token.word))) df.set(word, (df.get(word) ?? 0) + 1);
        }
        stats.set(field, { df, withField, avgdl: withField ? length / withField : 1 });
    }
    statsCache.set(key, stats);
    return stats;
}

const K1 = 1.2;
const B = 0.75;
function evaluateEs(doc: SearchDoc, fields: SearchField[], terms: Term[], stats: Map<string, FieldStats>): EsPart[] | null {
    const parts: EsPart[] = [];
    for (const { field, boost } of fields) {
        if (boost <= 0) continue;
        const text = textOf(doc.values[field]);
        if (!text) continue;
        const tokens = tokenize(text);
        const fieldStat = stats.get(field);
        if (!fieldStat) continue;
        for (const term of terms) {
            const counts = new Map<string, { freq: number; edits: number; shown: string }>();
            for (const token of tokens) {
                let edits = token.word === term.word ? 0 : term.prefix && token.word.startsWith(term.word) ? 0 : -1;
                if (edits < 0 && term.typos) {
                    const distance = editDistance(term.word, token.word, term.typos);
                    if (distance <= term.typos) edits = distance;
                }
                if (edits < 0) continue;
                const entry = counts.get(token.word) ?? { freq: 0, edits, shown: text.slice(token.start, token.end) };
                entry.freq++;
                counts.set(token.word, entry);
            }
            for (const [word, { freq, edits, shown }] of counts) {
                const n = fieldStat.df.get(word) ?? 1;
                const N = fieldStat.withField;
                const idf = Math.log(1 + (N - n + 0.5) / (n + 0.5));
                const dl = tokens.length;
                const tf = freq / (freq + K1 * (1 - B + (B * dl) / fieldStat.avgdl));
                // A fuzzy match counts for less, as Elasticsearch's fuzzy query scales it by its edits.
                const scale = edits ? Math.max(0.1, 1 - edits / Math.max(term.word.length, 1)) : 1;
                const fullBoost = (K1 + 1) * boost * scale;
                parts.push({ field, term: term.typed, word, shown, weight: fullBoost * idf * tf, boost: fullBoost, idf, tf, freq, n, N, dl, avgdl: fieldStat.avgdl, edits });
            }
        }
    }
    return parts.length ? parts : null;
}

// The search ---------------------------------------------------------------------------------------------------------------

export type Sort = "relevance" | "newest" | "oldest";
export type Filters = Record<string, string[]>;
export type Hit = { doc: SearchDoc; score: number; meili?: MeiliDetail; es?: EsPart[] };
export type FacetValue = { value: string; count: number };
export type Result = { hits: Hit[]; total: number; ms: number; facets: Record<string, FacetValue[]>; terms: Term[]; matchedBeforeFilters: number };

const valuesOf = (value: FieldValue | undefined): string[] => (value === null || value === undefined ? [] : Array.isArray(value) ? value : [String(value)]);

export function search(index: IndexDef, docs: SearchDoc[], query: string, filters: Filters, sort: Sort, fields: SearchField[] = index.searchable): Result {
    const terms = parseQuery(query, index.engine);
    const filterFields = Object.keys(filters).filter((field) => filters[field].length);
    const failing = (doc: SearchDoc) => filterFields.filter((field) => !valuesOf(doc.values[field]).some((value) => filters[field].includes(value)));
    const facets: Record<string, Map<string, number>> = Object.fromEntries(index.facets.map((field) => [field, new Map<string, number>()]));
    const count = (doc: SearchDoc, only?: string) => {
        for (const field of only ? [only] : index.facets) for (const value of valuesOf(doc.values[field])) facets[field]?.set(value, (facets[field].get(value) ?? 0) + 1);
    };
    const hits: Hit[] = [];
    let matchedBeforeFilters = 0;
    // The same text gives the same score: notes repeat, so their scores are worked out once per text.
    const memo = new Map<string, MeiliDetail | EsPart[] | null>();
    const matcher = makeMatcher(terms);
    const stats = index.engine === "elastic" ? fieldStats(index, docs) : null;
    for (const doc of docs) {
        let detail: MeiliDetail | EsPart[] | null = null;
        if (terms.length) {
            const key = doc.kind === "note" ? textOf(doc.values.text) : null;
            if (key !== null && memo.has(key)) detail = memo.get(key) ?? null;
            else {
                detail = index.engine === "meili" ? evaluateMeili(doc, fields, matcher) : stats ? evaluateEs(doc, fields, terms, stats) : null;
                if (key !== null) memo.set(key, detail);
            }
            if (!detail) continue;
        }
        matchedBeforeFilters++;
        const fails = failing(doc);
        if (fails.length === 1) count(doc, fails[0]);
        if (fails.length) continue;
        count(doc);
        if (!detail) hits.push({ doc, score: 1 });
        else if (Array.isArray(detail)) hits.push({ doc, score: detail.reduce((sum, part) => sum + part.weight, 0), es: detail });
        else hits.push({ doc, score: globalScore(detail.rules), meili: detail });
    }
    const dateField = index.dateField;
    const time = (hit: Hit) => (dateField ? Date.parse(textOf(hit.doc.values[dateField])) : 0);
    const bySort = (a: Hit, b: Hit) => (sort === "newest" ? time(b) - time(a) : sort === "oldest" ? time(a) - time(b) : 0);
    if (index.engine === "meili" && terms.length) {
        // The rules in their order; the sort rule sits where rankingRules puts it (after attribute).
        const order = meiliSettings.rankingRules;
        hits.sort((a, b) => {
            for (const rule of order) {
                if (rule === "sort") {
                    const sorted = bySort(a, b);
                    if (sorted) return sorted;
                    continue;
                }
                const ra = a.meili?.rules.find((item) => item.id === rule);
                const rb = b.meili?.rules.find((item) => item.id === rule);
                if (ra && rb && ra.rank !== rb.rank) return rb.rank / rb.max - ra.rank / ra.max || rb.rank - ra.rank;
            }
            return a.doc.at - b.doc.at;
        });
    } else if (sort !== "relevance" || !terms.length) hits.sort((a, b) => bySort(a, b) || a.doc.at - b.doc.at);
    else hits.sort((a, b) => b.score - a.score || a.doc.at - b.doc.at);
    const facetLists = Object.fromEntries(
        Object.entries(facets).map(([field, map]) => [
            field,
            [...map.entries()].map(([value, n]) => ({ value, count: n })).sort((a, b) => b.count - a.count || a.value.localeCompare(b.value)),
        ]),
    );
    // The time the engine reports: small, and the same for the same search.
    const seed = hash(`${index.uid}|${query}|${JSON.stringify(filters)}|${sort}`);
    const ms = index.engine === "meili" ? 1 + (seed % 3) + Math.floor(matchedBeforeFilters / 700) : 3 + (seed % 6) + Math.floor(matchedBeforeFilters / 2500);
    return { hits, total: hits.length, ms, facets: facetLists, terms, matchedBeforeFilters };
}

/** The request the page sends, as the store's own JSON: what "the key the app uses" would send. */
export function requestOf(index: IndexDef, query: string, filters: Filters, sort: Sort, fields: SearchField[], limit: number): Record<string, unknown> {
    const filterFields = Object.keys(filters).filter((field) => filters[field].length);
    if (index.engine === "meili") {
        const filter = filterFields.map((field) => (filters[field].length === 1 ? `${field} = ${JSON.stringify(filters[field][0])}` : `${field} IN [${filters[field].map((value) => JSON.stringify(value)).join(", ")}]`));
        return {
            q: query,
            limit,
            ...(filter.length ? { filter } : {}),
            facets: index.facets,
            ...(sort !== "relevance" && index.dateField ? { sort: [`${index.dateField}:${sort === "newest" ? "desc" : "asc"}`] } : {}),
            attributesToHighlight: ["*"],
            attributesToCrop: index.kind === "fighter" ? ["bio"] : index.kind === "note" ? ["text"] : [],
            showRankingScore: true,
            showRankingScoreDetails: true,
        };
    }
    return {
        size: limit,
        query: {
            bool: {
                must: [{ multi_match: { query, type: "most_fields", fuzziness: "AUTO", fields: fields.filter((item) => item.boost > 0).map((item) => (item.boost === 1 ? item.field : `${item.field}^${item.boost}`)) } }],
                ...(filterFields.length ? { filter: filterFields.map((field) => ({ terms: { [field === "sports" || field === "sport_type" || field === "status" || field === "metric" || field === "sport" ? field : `${field}.keyword`]: filters[field] } })) } : {}),
            },
        },
        aggs: Object.fromEntries(index.facets.map((field) => [field, { terms: { field: field === "city" || field === "club" ? `${field}.keyword` : field, size: 20 } }])),
        ...(sort !== "relevance" && index.dateField ? { sort: [{ [index.dateField]: sort === "newest" ? "desc" : "asc" }], track_scores: true } : {}),
        highlight: { fields: Object.fromEntries(fields.map((item) => [item.field, {}])) },
        explain: true,
    };
}

// Reading a hit ------------------------------------------------------------------------------------------------------------

export const fieldLabel: Record<string, string> = {
    name: "name",
    username: "username",
    city: "city",
    club: "club",
    sports: "sports",
    bio: "bio",
    created_at: "created_at",
    created_by: "created_by",
    loser_action: "loser_action",
    status: "status",
    metric: "metric",
    sport: "sport",
    text: "text",
    sport_type: "sport_type",
};
export const facetTitle: Record<string, string> = { city: "City", club: "Club", sports: "Sport", status: "Status", metric: "Metric", sport: "Sport", sport_type: "Sport" };

/** The name a person reads for a document, in sentences and lists. */
export function titleOf(doc: SearchDoc): string {
    if (doc.kind === "note") {
        const date = new Date(textOf(doc.values.date)).toLocaleDateString("en-GB", { timeZone: "Europe/Paris", day: "numeric", month: "short" });
        return `${textOf(doc.values.athlete)}'s note of ${date}`;
    }
    return textOf(doc.values.name);
}

const ordinal = (n: number) => (n === 1 ? "1st" : n === 2 ? "2nd" : n === 3 ? "3rd" : `${n}th`);

/** One line in words for each rule of a Meilisearch hit: what the bar of that rule measures. */
export function ruleFact(rule: RuleId, detail: MeiliDetail): string {
    switch (rule) {
        case "words":
            return detail.matched === detail.total ? (detail.total === 1 ? "The word matches" : `All ${detail.total} words match`) : `${detail.matched} of ${detail.total} words, no ${detail.missing.join(" or ")}`;
        case "typo":
            return detail.typos.length ? detail.typos.map((typo) => `“${typo.typed}” read as “${typo.read}”`).join(", ") : "None, every word as typed";
        case "proximity":
            return detail.matched < 2 ? "One word, nothing to measure" : proximityWords(detail.proximity, detail.matched);
        case "attribute":
            return `In ${detail.bestField}, the ${ordinal(detail.bestFieldIndex + 1)} of ${detail.fields} fields${detail.position ? `, word ${detail.position + 1}` : ""}`;
        case "exactness":
            return detail.matchType === "exactMatch" ? `${detail.exactField} is exactly the search` : detail.matchType === "matchesStart" ? `${detail.exactField} starts with the search` : `${detail.exactWords} of ${detail.matched} words exact`;
    }
}

function proximityWords(cost: number, matched: number): string {
    const pairs = matched - 1;
    if (cost === pairs) return "Side by side";
    if (cost >= 8 * pairs) return "In different fields";
    const average = Math.round(cost / pairs);
    return average >= 7 ? "Far apart in the same field" : `${average} words apart`;
}

/** The sentence of "Why this hit": why the lower hit ranks below the upper one, the first rule that tells them apart. */
export function whyBelow(upper: Hit, lower: Hit, upperRank: number, lowerRank: number, index: IndexDef, sort: Sort, fields: SearchField[]): string {
    const a = titleOf(upper.doc);
    const b = titleOf(lower.doc);
    const head = `${b} is below ${a} because`;
    if (index.engine === "elastic" || !upper.meili || !lower.meili) return whyBelowEs(upper, lower, head, sort, index);
    const u = upper.meili;
    const l = lower.meili;
    for (const rule of meiliSettings.rankingRules) {
        if (rule === "sort") {
            if (sort === "relevance" || !index.dateField) continue;
            const ta = textOf(upper.doc.values[index.dateField]);
            const tb = textOf(lower.doc.values[index.dateField]);
            if (ta === tb) continue;
            const day = (iso: string) => new Date(iso).toLocaleDateString("en-GB", { timeZone: "Europe/Paris", day: "numeric", month: "short", year: "numeric" });
            return `${head} the sort on \`${index.dateField}\` puts ${sort === "newest" ? "newer" : "older"} first, and it comes before exactness: ${b} is from ${day(tb)}, ${a} from ${day(ta)}.`;
        }
        if (rule === "words" && l.matched < u.matched) return `${head} it does not contain ${l.missing.map((word) => `“${word}”`).join(" or ")}: it matches ${l.matched} of the ${l.total} words, ${a} matches ${u.matched === u.total ? (u.total === 2 ? "both" : "all of them") : u.matched}.`;
        if (rule === "typo" && l.typos.length > u.typos.length) {
            const typo = l.typos[0];
            return `${head} it needs ${l.typos.length === 1 ? "a typo fixed" : `${l.typos.length} typos fixed`}: “${typo.typed}” read as “${typo.read}”${u.typos.length ? "" : `, while ${a} matches every word as typed`}.`;
        }
        if (rule === "proximity" && l.proximity > u.proximity && l.matched > 1)
            return `${head} its words are ${proximityWords(l.proximity, l.matched).toLowerCase()}${l.proximityFields.length > 1 ? ` (${l.proximityFields.map((field) => `\`${field}\``).join(" and ")})` : ""}, while ${a}'s are ${proximityWords(u.proximity, u.matched).toLowerCase()}.`;
        if (rule === "attribute") {
            if (l.bestFieldIndex > u.bestFieldIndex) return `${head} its match is in \`${l.bestField}\`, which ranks after \`${u.bestField}\` in the searchable fields.`;
            if (l.bestFieldIndex === u.bestFieldIndex && l.position > u.position) return `${head} its match comes later in \`${l.bestField}\`: word ${l.position + 1}, against word ${u.position + 1}.`;
        }
        if (rule === "exactness") {
            if (u.matchType !== l.matchType && u.matchType !== "noExactMatch") return `${head} ${a}'s \`${u.exactField}\` ${u.matchType === "exactMatch" ? "is exactly the search" : "starts with the search"}, while ${b} only contains the words.`;
            if (l.exactWords < u.exactWords) return `${head} only ${l.exactWords} of its words match exactly, the others as a prefix or a synonym, against ${u.exactWords} for ${a}.`;
        }
    }
    if (upperRank > lowerRank) return whyBelow(lower, upper, lowerRank, upperRank, index, sort, fields);
    return `${b} ties with ${a} on every rule, so Meilisearch keeps the order the documents were added in: ${a} came first.`;
}

function whyBelowEs(upper: Hit, lower: Hit, head: string, sort: Sort, index: IndexDef): string {
    const a = titleOf(upper.doc);
    const b = titleOf(lower.doc);
    // Two numbers with enough digits to tell them apart.
    const two = (x: number, y: number): [string, string] => {
        for (const digits of [2, 3, 4]) if (x.toFixed(digits) !== y.toFixed(digits)) return [x.toFixed(digits), y.toFixed(digits)];
        return [x.toFixed(2), y.toFixed(2)];
    };
    if (sort !== "relevance" && index.dateField) {
        const [sb, sa] = two(lower.score, upper.score);
        return `${head} the list is sorted on \`${index.dateField}\`, not on the score: ${b} scores ${sb}, ${a} ${sa}.`;
    }
    // The score is a sum: the field and word where the lower hit loses most against the upper one is the reason.
    type Group = { weight: number; parts: EsPart[] };
    const key = (part: EsPart) => `${part.field}|${part.term.toLowerCase()}`;
    const group = (parts: EsPart[]) => {
        const map = new Map<string, Group>();
        for (const part of parts) {
            const known = map.get(key(part)) ?? { weight: 0, parts: [] };
            known.weight += part.weight;
            known.parts.push(part);
            map.set(key(part), known);
        }
        return map;
    };
    const up = group(upper.es ?? []);
    const low = group(lower.es ?? []);
    const lowerTerms = new Set((lower.es ?? []).map((part) => part.term.toLowerCase()));
    const gaps = [...up.entries()].map(([id, item]) => ({ id, item, gap: item.weight - (low.get(id)?.weight ?? 0) })).sort((x, y) => y.gap - x.gap);
    const extras = [...low.entries()].filter(([id]) => !up.has(id)).map(([, item]) => item).sort((x, y) => y.weight - x.weight);
    const [sb, sa] = two(lower.score, upper.score);
    for (const { id, item, gap } of gaps) {
        if (gap < 0.0005) break;
        const part = item.parts[0];
        const mine = low.get(id);
        if (!lowerTerms.has(part.term.toLowerCase())) return `${head} it does not match “${part.term}”: ${a} gets ${item.weight.toFixed(2)} for it from \`${part.field}\`.`;
        if (!mine) {
            const back = extras[0];
            // A match elsewhere that gives back more than this one is not the reason: look further.
            if (back && back.weight >= item.weight) continue;
            return `${head} its \`${part.field}\` does not contain “${part.term}”, which gives ${a} ${item.weight.toFixed(2)}${back ? `, and its own match of “${back.parts[0].term}” in \`${back.parts[0].field}\` gives back only ${back.weight.toFixed(2)}` : ""}.`;
        }
        const [mw, uw] = two(mine.weight, item.weight);
        if (item.parts.length > mine.parts.length) {
            const words = item.parts.map((other) => (other.edits ? `“${other.shown}”, with ${other.edits === 1 ? "one edit" : `${other.edits} edits`}` : `“${other.shown}”`));
            return `${head} ${a}'s \`${part.field}\` matches “${part.term}” ${item.parts.length === 2 ? "twice" : `${item.parts.length} times`}, as ${words.join(" and as ")}: ${uw} against ${mw}.`;
        }
        const own = mine.parts[0];
        if (own.edits > part.edits) return `${head} it matches “${part.term}” only as “${own.shown}”, with ${own.edits === 1 ? "one edit" : `${own.edits} edits`}, which counts for less: ${mw} instead of ${uw}.`;
        if (own.dl > part.dl) return `${head} its \`${part.field}\` is longer, ${own.dl} words against ${part.dl}, so “${part.term}” weighs ${mw} there instead of ${uw}.`;
        if (own.n > part.n) return `${head} it matches “${part.term}” as “${own.shown}”, a commoner word in \`${part.field}\`, so it weighs ${mw} instead of ${uw}.`;
    }
    if (Math.abs(upper.score - lower.score) < 0.0005) return `${b} and ${a} score the same, ${upper.score.toFixed(2)}, so Elasticsearch keeps the order of the documents in the shard: ${a} came first.`;
    return `${head} its matches add up to ${sb}, against ${sa} for ${a}.`;
}

/** Meilisearch's own `_rankingScoreDetails` of a hit, the whole explanation. */
export function meiliScoreDetails(hit: Hit, index: IndexDef, sort: Sort): Record<string, unknown> {
    const detail = hit.meili;
    if (!detail) return {};
    const out: Record<string, unknown> = {};
    let order = 0;
    for (const rule of meiliSettings.rankingRules) {
        if (rule === "sort") {
            if (sort !== "relevance" && index.dateField) out[`${index.dateField}:${sort === "newest" ? "desc" : "asc"}`] = { order: order++, value: textOf(hit.doc.values[index.dateField]) };
            continue;
        }
        const score = detail.rules.find((item) => item.id === rule);
        if (!score) continue;
        const round = (n: number) => Math.round(n * 10_000) / 10_000;
        if (rule === "words") out.words = { order: order++, matchingWords: detail.matched, maxMatchingWords: detail.total, score: round(score.score) };
        if (rule === "typo") out.typo = { order: order++, typoCount: detail.typos.length, maxTypoCount: score.max - 1, score: round(score.score) };
        if (rule === "proximity") out.proximity = { order: order++, score: round(score.score) };
        if (rule === "attribute") out.attribute = { order: order++, attributeRankingOrderScore: round((detail.fields - detail.bestFieldIndex) / detail.fields), queryWordDistanceScore: round(1 - Math.min(detail.position, 9) / 10), score: round(score.score) };
        if (rule === "exactness") out.exactness = { order: order++, matchType: detail.matchType, ...(detail.matchType === "noExactMatch" ? { matchingWords: detail.exactWords, maxMatchingWords: detail.matched } : {}), score: round(score.score) };
    }
    return { _rankingScore: Math.round(hit.score * 10_000) / 10_000, _rankingScoreDetails: out };
}

export type ExplainNode = { value: number; description: string; details?: ExplainNode[] };
/** Elasticsearch's `_explain` of a hit, as its tree. */
export function esExplain(hit: Hit): ExplainNode {
    const parts = hit.es ?? [];
    const round = (n: number) => Math.round(n * 1000) / 1000;
    return {
        value: round(hit.score),
        description: "sum of:",
        details: parts.map((part) => ({
            value: round(part.weight),
            description: `weight(${part.field}:${part.word} in ${hit.doc.at}) [PerFieldSimilarity], result of:`,
            details: [
                {
                    value: round(part.weight),
                    description: `score(freq=${part.freq.toFixed(1)}), computed as boost * idf * tf from:`,
                    details: [
                        { value: round(part.boost), description: "boost" },
                        { value: round(part.idf), description: "idf, computed as log(1 + (N - n + 0.5) / (n + 0.5)) from:", details: [{ value: part.n, description: "n, number of documents containing term" }, { value: part.N, description: "N, total number of documents with field" }] },
                        {
                            value: round(part.tf),
                            description: "tf, computed as freq / (freq + k1 * (1 - b + b * dl / avgdl)) from:",
                            details: [
                                { value: part.freq, description: "freq, occurrences of term within document" },
                                { value: K1, description: "k1, term saturation parameter" },
                                { value: B, description: "b, length normalization parameter" },
                                { value: part.dl, description: "dl, length of field" },
                                { value: round(part.avgdl), description: "avgdl, average length of field" },
                            ],
                        },
                    ],
                },
            ],
        })),
    };
}

// Compare ------------------------------------------------------------------------------------------------------------------

export type Move = { kind: "up" | "down" | "same" | "new"; by: number; from: number | null };
/** How each hit of the second search moved against the first: up, down, the same, or new; and the hits that left. */
export function movesOf(left: Hit[], right: Hit[]): { moves: Map<string, Move>; left: Set<string> } {
    const before = new Map(left.map((hit, i) => [hit.doc.id, i]));
    const after = new Set(right.map((hit) => hit.doc.id));
    const moves = new Map<string, Move>();
    right.forEach((hit, i) => {
        const from = before.get(hit.doc.id);
        moves.set(hit.doc.id, from === undefined ? { kind: "new", by: 0, from: null } : from > i ? { kind: "up", by: from - i, from } : from < i ? { kind: "down", by: i - from, from } : { kind: "same", by: 0, from });
    });
    return { moves, left: new Set(left.filter((hit) => !after.has(hit.doc.id)).map((hit) => hit.doc.id)) };
}

/** Counts per month of the date field over the hits, and over every document, for the time histogram. */
export function monthsOf(index: IndexDef, docs: SearchDoc[], hits: Hit[]): { label: string; all: number; hits: number }[] {
    const field = index.dateField;
    if (!field) return [];
    const key = (doc: SearchDoc) => textOf(doc.values[field]).slice(0, 7);
    const all = new Map<string, number>();
    for (const doc of docs) all.set(key(doc), (all.get(key(doc)) ?? 0) + 1);
    const lit = new Map<string, number>();
    for (const hit of hits) lit.set(key(hit.doc), (lit.get(key(hit.doc)) ?? 0) + 1);
    const months = [...all.keys()].filter(Boolean).sort();
    if (!months.length) return [];
    const out: { label: string; all: number; hits: number }[] = [];
    const [y0, m0] = months[0].split("-").map(Number);
    const [y1, m1] = months[months.length - 1].split("-").map(Number);
    for (let y = y0, m = m0; y < y1 || (y === y1 && m <= m1); m === 12 ? (y++, (m = 1)) : m++) {
        const label = `${y}-${String(m).padStart(2, "0")}`;
        out.push({ label, all: all.get(label) ?? 0, hits: lit.get(label) ?? 0 });
    }
    return out;
}

/** The rule of Meilisearch that puts the lower hit below the upper one: the first one, in order, that tells them apart. */
export function decidingRule(upper: Hit, lower: Hit, index: IndexDef, sort: Sort): RuleId | "sort" | "tie" {
    if (!upper.meili || !lower.meili) return "tie";
    for (const rule of meiliSettings.rankingRules) {
        if (rule === "sort") {
            if (sort !== "relevance" && index.dateField && textOf(upper.doc.values[index.dateField]) !== textOf(lower.doc.values[index.dateField])) return "sort";
            continue;
        }
        const id = rule as RuleId;
        const a = upper.meili.rules.find((item) => item.id === id);
        const b = lower.meili.rules.find((item) => item.id === id);
        if (a && b && a.rank !== b.rank) return id;
    }
    return "tie";
}

/** For Elasticsearch: the field and word where the lower hit loses most, as `field|word`. */
export function decidingPart(upper: Hit, lower: Hit): string | null {
    const sum = (parts: EsPart[]) => {
        const map = new Map<string, number>();
        for (const part of parts) map.set(`${part.field}|${part.term.toLowerCase()}`, (map.get(`${part.field}|${part.term.toLowerCase()}`) ?? 0) + part.weight);
        return map;
    };
    const up = sum(upper.es ?? []);
    const low = sum(lower.es ?? []);
    let best: { key: string; gap: number } | null = null;
    for (const [key, weight] of up) {
        const gap = weight - (low.get(key) ?? 0);
        if (gap > 0.0005 && (!best || gap > best.gap)) best = { key, gap };
    }
    return best?.key ?? null;
}

/** For a search with no hit: the words that are values of a filterable field that is not searchable, to say why. */
export function wordsInFacets(index: IndexDef, docs: SearchDoc[], terms: Term[]): { term: string; field: string; value: string }[] {
    const searchable = new Set(index.searchable.map((item) => item.field));
    const found: { term: string; field: string; value: string }[] = [];
    for (const field of index.facets) {
        if (searchable.has(field)) continue;
        const values = new Set<string>();
        for (const doc of docs.slice(0, 5000)) for (const value of valuesOf(doc.values[field])) values.add(value);
        for (const term of terms) {
            const value = [...values].find((item) => fold(item) === term.word || fold(item).startsWith(term.word));
            if (value && !found.some((item) => item.term === term.typed)) found.push({ term: term.typed, field, value });
        }
    }
    return found;
}
