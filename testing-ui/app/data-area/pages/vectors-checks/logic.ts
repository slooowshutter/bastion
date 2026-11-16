// What the checks of activity_notes find, derived from data.ts with fixed seeds, so the five variants and every
// screenshot show the same numbers. Nothing here draws: the variants and parts.tsx do.
//
// Derived here, to move into data.ts one day:
// - the 28,214 points beyond the 20,000 of the map's sample (the grid scrolls all 48,000);
// - `activity_id` in each payload (the strava_activities row the note came from), which "no source" points lack;
// - the 100 samples of the search quality check and their found counts for ef 64, 128 and 256;
// - the pgvector check results (ef_search 40 and 100, rows without a vector).

import { activityNote, appQueries, connectionById, hash, mapPoints, noteGroups, people, pgRows, pgvector, qdrantCollection, seeded, similarity, type Connection, type MapPoint, type SportType } from "../../data";

// The connections -------------------------------------------------------------------------------------------------

function connection(id: string): Connection {
    const found = connectionById.get(id);
    if (!found) throw new Error(`No connection ${id} in data.ts`);
    return found;
}
export const qdrant = connection("qdrant");
/** The pgvector numbers of data.ts are Production's (1,284,331 rows), so the pgvector tab opens on it. */
export const pgProd = connection("pg-prod");
export const collection = qdrantCollection;
export const noteVector = collection.vectors[0];

export const groupName = (group: number) => noteGroups[group]?.name ?? "Scattered";

/** When the checks last ran: they run when the collection opens and are kept until it changes. */
export const checkedAt = "Today 18:31";

// The points --------------------------------------------------------------------------------------------------------

export const TOTAL = collection.points;
const COPIES = 214;
const SAMPLE_ORIGINALS = collection.sample - COPIES;
const ORIGINALS = TOTAL - COPIES;

export type Payload = { athlete_id: number; sport_type: SportType; date: string; distance_km: number; text: string; activity_id?: number };
export type VPoint = MapPoint & { index: number; payload: Payload };

function normal(random: () => number): number {
    const u = Math.max(random(), 1e-9);
    return Math.sqrt(-2 * Math.log(u)) * Math.cos(2 * Math.PI * random());
}

/** A point beyond the map's sample, placed the way data.ts places the sample, so its neighbors make sense. */
function generated(index: number): MapPoint {
    const note = activityNote(index);
    const random = seeded(index * 7919 + 3);
    const [cx, cy] = note.group.center;
    const [sx, sy] = note.group.spread;
    const u = normal(random) * sx;
    const v = normal(random) * sy;
    const cos = Math.cos(note.group.tilt);
    const sin = Math.sin(note.group.tilt);
    const person = people[note.athleteIndex];
    return { id: 100_001 + index * 2, x: cx + u * cos - v * sin, y: cy + u * sin + v * cos, group: noteGroups.indexOf(note.group), sport: note.sport, date: note.date, distanceKm: note.distanceKm, athleteId: person.stravaAthleteId ?? 41_822_311, text: note.text };
}

/** The strava_activities row a note came from: the same index makes the same note there. */
function activityId(index: number): number {
    const row = pgRows("strava_activities", index, 1).rows[0];
    return typeof row?.id === "number" ? row.id : 12_400_000_000 + index * 7;
}

const cache = new Map<number, VPoint>();
/** The point at a place of the scroll (by ID, as Qdrant scrolls): the originals, then the 214 copies of the replay. */
export function pointAt(index: number): VPoint {
    const hit = cache.get(index);
    if (hit) return hit;
    const sample = mapPoints();
    const base = index < SAMPLE_ORIGINALS ? sample[index] : index < ORIGINALS ? generated(index) : sample[SAMPLE_ORIGINALS + (index - ORIGINALS)];
    const source = base.duplicateOf ? (base.duplicateOf - 100_001) / 2 : index;
    const payload: Payload = { athlete_id: base.athleteId, sport_type: base.sport, date: base.date, distance_km: base.distanceKm, text: base.text };
    if (base.broken !== "no-source") payload.activity_id = activityId(source);
    const point = { ...base, index, payload };
    cache.set(index, point);
    return point;
}

export function indexOfId(id: number): number {
    return id >= 900_000 ? ORIGINALS + (id - 900_000) : (id - 100_001) / 2;
}
export const pointById = (id: number) => pointAt(indexOfId(id));

/** One page of Qdrant's scroll, with an optional filter on sport_type (an indexed field, so the filter is cheap). */
export function scroll(offset: number, limit: number, sport: SportType | null): { points: VPoint[]; next: number | null } {
    const points: VPoint[] = [];
    let at = offset;
    while (at < TOTAL && points.length < limit) {
        const point = pointAt(at);
        if (!sport || point.sport === sport) points.push(point);
        at++;
    }
    return { points, next: at < TOTAL ? at : null };
}

/** How many points match a sport_type filter: Qdrant's exact count, worked out here from a fixed sample. */
export function countFor(sport: SportType | null): number {
    if (!sport) return TOTAL;
    const sample = mapPoints();
    const share = sample.filter((point) => point.sport === sport).length / sample.length;
    return Math.round(share * TOTAL);
}

/** The first numbers of a vector (1,536 in all), for the point's panel. Zero vectors are zeros. */
export function vectorHead(point: VPoint, count = 6): number[] {
    if (point.broken === "zero-vector") return Array.from({ length: count }, () => 0);
    const random = seeded(hash(`v${point.payload.activity_id ?? point.id}${point.text}`));
    return Array.from({ length: count }, () => Math.round(normal(random) * 255) / 10_000);
}

// Scores and neighbors ---------------------------------------------------------------------------------------------

const isCopyPair = (a: MapPoint, b: MapPoint) => a.duplicateOf === b.id || b.duplicateOf === a.id || (a.duplicateOf !== undefined && a.duplicateOf === b.duplicateOf);

/** The exact cosine score, as data.ts gives it; a note and its copy score almost 1. */
export function score(a: MapPoint, b: MapPoint): number {
    if (isCopyPair(a, b)) return Math.min(0.9995, 0.9995 - Math.hypot(a.x - b.x, a.y - b.y) * 1.6);
    return similarity(a, b);
}

export type Neighbor = { point: VPoint; score: number };
const neighborCache = new Map<string, Neighbor[]>();
/** The exact top k of a point, from the map's sample. A vector of zeros has none: cosine cannot compare it. */
export function neighbors(point: MapPoint, k = 10): Neighbor[] {
    const key = `${point.id}:${k}`;
    const hit = neighborCache.get(key);
    if (hit) return hit;
    if (point.broken === "zero-vector") return [];
    const near: { point: MapPoint; d: number }[] = [];
    for (const other of mapPoints()) {
        if (other.id === point.id || other.broken === "zero-vector") continue;
        const d = (other.x - point.x) ** 2 + (other.y - point.y) ** 2;
        if (near.length < k + 8 || d < near[near.length - 1].d) {
            near.push({ point: other, d });
            near.sort((a, b) => a.d - b.d);
            if (near.length > k + 8) near.pop();
        }
    }
    const list = near
        .map((entry) => ({ point: pointById(entry.point.id), score: score(point, entry.point) }))
        .sort((a, b) => b.score - a.score)
        .slice(0, k);
    neighborCache.set(key, list);
    return list;
}

// Near duplicates --------------------------------------------------------------------------------------------------

export type Pair = { original: VPoint; copy: VPoint; score: number };
let pairCache: Pair[] | null = null;
export function duplicatePairs(): Pair[] {
    if (pairCache) return pairCache;
    pairCache = mapPoints()
        .filter((point) => point.duplicateOf !== undefined)
        .map((copy) => {
            const original = pointById(copy.duplicateOf ?? 0);
            const full = pointById(copy.id);
            return { original, copy: full, score: score(original, full) };
        })
        .sort((a, b) => a.original.id - b.original.id || a.copy.id - b.copy.id);
    return pairCache;
}
/** Originals with more than one copy: the replay ran over some activities twice. */
export function twiceCopied(): number {
    const counts = new Map<number, number>();
    for (const pair of duplicatePairs()) counts.set(pair.original.id, (counts.get(pair.original.id) ?? 0) + 1);
    return [...counts.values()].filter((count) => count > 1).length;
}

// Empty and broken points --------------------------------------------------------------------------------------------

export type BrokenKind = NonNullable<MapPoint["broken"]>;
export const brokenKinds: { kind: BrokenKind; title: string; why: string; fix: string }[] = [
    { kind: "empty-text", title: "Empty text", why: "An empty note still got a vector, and it answers searches with nothing to read.", fix: "Skip notes with no text before embedding." },
    { kind: "zero-vector", title: "A vector of zeros", why: "A vector with no direction cannot be compared by cosine, so a search never returns it. All three sit on the same spot in the middle of the map.", fix: "Embed these notes again." },
    { kind: "no-source", title: "No source in the payload", why: "The payload has no activity_id, so the app cannot open the activity a hit came from.", fix: "Write activity_id again from strava_activities." },
];
export function brokenPoints(kind: BrokenKind): VPoint[] {
    return mapPoints()
        .filter((point) => point.broken === kind)
        .map((point) => pointById(point.id));
}
export const brokenCount = () => brokenKinds.reduce((sum, item) => sum + brokenPoints(item.kind).length, 0);

// Search quality (Qdrant's check: the fast search against the exact one, on 100 samples) ------------------------------

export const efOptions = [64, 128, 256] as const;
export type Ef = (typeof efOptions)[number];
/** The run of data.ts is ef 128. The two others are what the same samples give with a smaller or a larger ef. */
export const efRuns: Record<Ef, { found: number; fastMs: number; spread: Record<number, number> }> = {
    64: { found: 91, fastMs: 1.9, spread: { 6: 1, 7: 5, 8: 15, 9: 41, 10: 38 } },
    128: { found: collection.quality.found, fastMs: collection.quality.fastMs, spread: { 7: 1, 8: 2, 9: 23, 10: 74 } },
    256: { found: 99, fastMs: 5.4, spread: { 9: 10, 10: 90 } },
};

export type Sample = { point: VPoint; order: number; hardness: number };
let sampleCache: Sample[] | null = null;
/** The 100 sample points, in the order they ran. The three worst of data.ts are places of the scroll. */
export function qualitySamples(): Sample[] {
    if (sampleCache) return sampleCache;
    const random = seeded(9_700);
    const worst = collection.quality.worst.map((item) => item.id);
    const picked = new Set<number>(worst);
    while (picked.size < collection.quality.samples) picked.add(Math.floor(random() * SAMPLE_ORIGINALS));
    const indexes = [...picked].sort((a, b) => hash(`s${a}`) - hash(`s${b}`));
    // Hardness: the worst three first, then a fixed shuffle. The hardest samples lose the most neighbors at any ef.
    const hardness = new Map<number, number>([...picked].map((index) => [index, worst.includes(index) ? -1 + worst.indexOf(index) / 10 : seeded(index)()]));
    sampleCache = indexes.map((index, order) => ({ point: pointAt(index), order, hardness: hardness.get(index) ?? 1 }));
    return sampleCache;
}

/** How many of its exact top 10 the fast search found for each sample, at an ef. */
export function foundCounts(ef: Ef): Map<number, number> {
    const counts = Object.entries(efRuns[ef].spread)
        .flatMap(([found, many]) => Array.from({ length: many }, () => Number(found)))
        .sort((a, b) => a - b);
    const byHardness = [...qualitySamples()].sort((a, b) => a.hardness - b.hardness);
    return new Map(byHardness.map((sample, i) => [sample.point.id, counts[i] ?? 10]));
}

/** For one sample: its exact top 10, which of them the fast search missed, and what it returned instead. */
export function sampleDetail(sample: Sample, ef: Ef): { exact: Neighbor[]; missed: Neighbor[]; instead: Neighbor[]; found: number } {
    const found = foundCounts(ef).get(sample.point.id) ?? 10;
    const list = neighbors(sample.point, 14);
    const exact = list.slice(0, 10);
    return { exact, missed: exact.slice(found), instead: list.slice(10, 10 + (10 - found)), found };
}

// The app's questions on the map --------------------------------------------------------------------------------------

export type AskedQuery = (typeof appQueries)[number] & { hole: boolean; top: Neighbor[]; average: number };
let queryCache: AskedQuery[] | null = null;
export function askedQueries(): AskedQuery[] {
    if (queryCache) return queryCache;
    queryCache = appQueries
        .map((query) => {
            const top = neighbors({ ...query, id: -1 - hash(query.text), group: -1, sport: "Run", date: "", distanceKm: 0, athleteId: 0 }, 10);
            return { ...query, hole: "hole" in query && query.hole === true, top, average: top.reduce((sum, item) => sum + item.score, 0) / Math.max(1, top.length) };
        })
        .sort((a, b) => b.count - a.count);
    return queryCache;
}
export const searchesThisWeek = appQueries.reduce((sum, query) => sum + query.count, 0);

// pgvector on strava_activities.embedding --------------------------------------------------------------------------------

export const pgv = {
    ...pgvector,
    without: pgvector.rows - pgvector.withVector,
    model: noteVector.model,
    checkedAt: "Today 17:12",
    /** ef_search 40 is Postgres's default; the exact search reads the whole table, so the run took minutes. */
    quality: { samples: 100, efSearch: 40, found: 94, fastMs: 4.8, exactMs: 3_420, took: "5 min 48 s", better: { efSearch: 100, found: 99, fastMs: 9.1 } },
};
export const pgvSql = {
    without: "SELECT count(*) FROM strava_activities\nWHERE embedding IS NULL;",
    zeros: "SELECT count(*) FROM strava_activities\nWHERE embedding = array_fill(0, ARRAY[1536])::vector;",
    fast: "SET LOCAL hnsw.ef_search = 40;\nSELECT id FROM strava_activities\nORDER BY embedding <=> $1\nLIMIT 10;",
    exact: "SET LOCAL enable_indexscan = off;\nSELECT id FROM strava_activities\nORDER BY embedding <=> $1\nLIMIT 10;",
};
export function pgvRows(offset: number, limit: number) {
    return pgRows("strava_activities", offset, limit, "production");
}
