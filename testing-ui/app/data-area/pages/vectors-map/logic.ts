// Vectors, the map (12.8.4): what the five variants compute from the shared data, the same way.
// The 20,000 sampled points of activity_notes as flat arrays, a grid to find the point under the pointer,
// the 10 nearest neighbors of a point, "Find similar" from a sentence or a point, the lasso, the payload filter,
// the density of the map and its contour lines. Everything is deterministic: the same picture on every reload.

import { appQueries, hash, mapPoints, NOW, noteGroups, qdrantCollection, similarity, sportTypes, vectorSearch, type MapPoint, type SportType } from "../../data";

export const SAMPLE = qdrantCollection.sample;
export const TOTAL = qdrantCollection.points;
export const noteVector = qdrantCollection.vectors[0];
export { vectorSearch, appQueries, noteGroups, sportTypes };

/** The payload fields a map can be colored by (12.8.4): a category gets one color each, a date or a number a gradient. */
export type ColorBy = "sport_type" | "date" | "distance_km";
export const colorFields: { id: ColorBy; label: string; kind: string }[] = [
    { id: "sport_type", label: "Sport", kind: "One color for each sport" },
    { id: "date", label: "Date", kind: "A gradient, old to new" },
    { id: "distance_km", label: "Distance", kind: "A gradient, short to long" },
];

/** A payload filter (12.8.4): sport_type in a set, and a date range. An empty set keeps every sport. */
export type Filter = { sports: SportType[]; from: number | null; to: number | null };
export const noFilter: Filter = { sports: [], from: null, to: null };
export const filterOn = (filter: Filter) => filter.sports.length > 0 || filter.from !== null || filter.to !== null;

// The points as flat arrays ------------------------------------------------------------------------------------------

const GRID = 72;
const STOP = new Set("a an the and or of to in on at for with after before is was it my i me we our this that up out by as be but so from what how do does".split(" "));
const stem = (word: string) => (word.length > 3 && word.endsWith("s") && !word.endsWith("ss") ? word.slice(0, -1) : word);
/** The words of a text that carry meaning, in order, lightly stemmed ("runs" and "run" are one word). */
export const words = (text: string) =>
    text
        .toLowerCase()
        .replace(/[^a-z0-9à-ÿ ]+/g, " ")
        .split(/\s+/)
        .filter((word) => word && !STOP.has(word))
        .map(stem);

export type MapIndex = {
    points: MapPoint[];
    n: number;
    xs: Float32Array;
    ys: Float32Array;
    sport: Uint8Array;
    time: Float64Array;
    km: Float32Array;
    group: Uint8Array;
    tokens: string[][];
    phrases: string[];
    df: Map<string, number>;
    cellStart: Int32Array;
    cellItems: Int32Array;
    byId: Map<number, number>;
    minTime: number;
    maxTime: number;
    maxKm: number;
    /** Points per sport, in the order of `sportTypes`. */
    sportCount: number[];
    groupCount: number[];
};

let cached: MapIndex | null = null;
export function mapIndex(): MapIndex {
    if (cached) return cached;
    const points = mapPoints();
    const n = points.length;
    const xs = new Float32Array(n);
    const ys = new Float32Array(n);
    const sport = new Uint8Array(n);
    const time = new Float64Array(n);
    const km = new Float32Array(n);
    const group = new Uint8Array(n);
    const tokens: string[][] = [];
    const phrases: string[] = [];
    const df = new Map<string, number>();
    const byId = new Map<number, number>();
    const sportCount = sportTypes.map(() => 0);
    const groupCount = noteGroups.map(() => 0);
    let minTime = Infinity;
    let maxKm = 0;
    points.forEach((point, i) => {
        xs[i] = point.x;
        ys[i] = point.y;
        sport[i] = Math.max(0, sportTypes.indexOf(point.sport));
        time[i] = Date.parse(point.date);
        km[i] = point.distanceKm;
        group[i] = point.group;
        const sequence = words(point.text);
        const unique = [...new Set(sequence)];
        tokens.push(unique);
        phrases.push(` ${sequence.join(" ")} `);
        unique.forEach((word) => df.set(word, (df.get(word) ?? 0) + 1));
        byId.set(point.id, i);
        sportCount[sport[i]]++;
        groupCount[point.group]++;
        minTime = Math.min(minTime, time[i]);
        maxKm = Math.max(maxKm, km[i]);
    });
    // A grid over [-1, 1] on both axes: the points of each cell, so the point under the pointer is found at once.
    const cellOf = (i: number) => cell(xs[i]) + cell(ys[i]) * GRID;
    const cellStart = new Int32Array(GRID * GRID + 1);
    for (let i = 0; i < n; i++) cellStart[cellOf(i) + 1]++;
    for (let c = 0; c < GRID * GRID; c++) cellStart[c + 1] += cellStart[c];
    const fill = cellStart.slice(0, GRID * GRID);
    const cellItems = new Int32Array(n);
    for (let i = 0; i < n; i++) cellItems[fill[cellOf(i)]++] = i;
    cached = { points, n, xs, ys, sport, time, km, group, tokens, phrases, df, cellStart, cellItems, byId, minTime, maxTime: NOW, maxKm, sportCount, groupCount };
    return cached;
}

const cell = (value: number) => Math.max(0, Math.min(GRID - 1, Math.floor(((value + 1) / 2) * GRID)));

/** The point nearest to a place of the map, within `radius` (in map units), among the points `accept` keeps. */
export function nearest(ix: MapIndex, x: number, y: number, radius: number, accept?: (i: number) => boolean): number | null {
    let best: number | null = null;
    let bestD = radius * radius;
    for (let cy = cell(y - radius); cy <= cell(y + radius); cy++) {
        for (let cx = cell(x - radius); cx <= cell(x + radius); cx++) {
            const c = cx + cy * GRID;
            for (let at = ix.cellStart[c]; at < ix.cellStart[c + 1]; at++) {
                const i = ix.cellItems[at];
                const d = (ix.xs[i] - x) ** 2 + (ix.ys[i] - y) ** 2;
                if (d < bestD && (!accept || accept(i))) {
                    bestD = d;
                    best = i;
                }
            }
        }
    }
    return best;
}

/** The points within `radius` of a place. */
function within(ix: MapIndex, x: number, y: number, radius: number): number[] {
    const found: number[] = [];
    const r2 = radius * radius;
    for (let cy = cell(y - radius); cy <= cell(y + radius); cy++) {
        for (let cx = cell(x - radius); cx <= cell(x + radius); cx++) {
            const c = cx + cy * GRID;
            for (let at = ix.cellStart[c]; at < ix.cellStart[c + 1]; at++) {
                const i = ix.cellItems[at];
                if ((ix.xs[i] - x) ** 2 + (ix.ys[i] - y) ** 2 <= r2) found.push(i);
            }
        }
    }
    return found;
}

// Filter ------------------------------------------------------------------------------------------------------------

export function matcher(ix: MapIndex, filter: Filter): (i: number) => boolean {
    if (!filterOn(filter)) return () => true;
    const sports = new Set(filter.sports.map((sport) => sportTypes.indexOf(sport)));
    const from = filter.from ?? -Infinity;
    const to = filter.to ?? Infinity;
    return (i) => (sports.size === 0 || sports.has(ix.sport[i])) && ix.time[i] >= from && ix.time[i] <= to;
}

export function countMatching(ix: MapIndex, filter: Filter): number {
    const keep = matcher(ix, filter);
    let count = 0;
    for (let i = 0; i < ix.n; i++) if (keep(i)) count++;
    return count;
}

// Neighbors (the exact scores of the lists) ---------------------------------------------------------------------------

/** A tiny fixed noise for a pair, the same both ways. */
function pairNoise(a: number, b: number): number {
    const low = Math.min(a, b);
    const high = Math.max(a, b);
    return ((Math.imul(low, 73_856_093) ^ Math.imul(high, 19_349_663)) >>> 0) / 4_294_967_296 - 0.5;
}

function overlap(a: string[], b: string[]): number {
    if (!a.length || !b.length) return 0;
    let shared = 0;
    for (const word of b) if (a.includes(word)) shared++;
    return shared / (a.length + b.length - shared);
}

const isCopyPair = (a: MapPoint, b: MapPoint) => a.duplicateOf === b.id || b.duplicateOf === a.id || (a.duplicateOf !== undefined && a.duplicateOf === b.duplicateOf);

/**
 * The cosine score of two notes. It starts from data.ts's `similarity` (close on the map scores high) and adds what the
 * words share, because the true neighbors in 1,536 numbers are close on the map but not always the closest dots:
 * the honest line of the page says so. A note and its copy from the webhook replay score almost 1.
 */
export function pairScore(ix: MapIndex, i: number, j: number): number {
    const a = ix.points[i];
    const b = ix.points[j];
    if (isCopyPair(a, b)) return Math.min(0.9995, 0.9995 - Math.hypot(a.x - b.x, a.y - b.y) * 1.6);
    if (a.broken === "zero-vector" || b.broken === "zero-vector") return 0;
    const shared = overlap(ix.tokens[i], ix.tokens[j]);
    return Math.max(0.05, Math.min(0.989, similarity(a, b) + 0.12 * (shared - 0.4) + pairNoise(a.id, b.id) * 0.012));
}

export type Neighbor = { index: number; score: number; copy: boolean };

/** The exact top 10 of a point. A vector of zeros has none: cosine cannot compare it. */
export function neighborsOf(ix: MapIndex, i: number, k = 10): Neighbor[] {
    const point = ix.points[i];
    if (point.broken === "zero-vector") return [];
    let radius = 0.07;
    let candidates = within(ix, point.x, point.y, radius);
    while (candidates.length < k * 4 && radius < 1) {
        radius *= 1.8;
        candidates = within(ix, point.x, point.y, radius);
    }
    return candidates
        .filter((j) => j !== i)
        .map((j) => ({ index: j, score: pairScore(ix, i, j), copy: isCopyPair(point, ix.points[j]) }))
        .sort((a, b) => b.score - a.score)
        .slice(0, k);
}

// Find similar (12.8.4) ----------------------------------------------------------------------------------------------

export type SearchSource = { kind: "sentence"; text: string } | { kind: "point"; index: number };
export type Gap = { after: number; from: number; to: number };
export type SearchResult = {
    source: SearchSource;
    /** The score of every point of the sample. */
    scores: Float32Array;
    /** The best 500, best first: what the histogram draws. */
    top: number[];
    /** The 10 hits that light up on the map. */
    hits: number[];
    /** Where the sentence lands on the map, when it lands somewhere. */
    at: [number, number] | null;
    gap: Gap | null;
    embedMs: number;
    searchMs: number;
};

export const TOP = 500;
export const HITS = 10;

function idf(ix: MapIndex, word: string): number {
    return Math.log((ix.n + 1) / ((ix.df.get(word) ?? 0) + 1));
}

/**
 * The scores of a sentence against every note, as the project's model would give them: the words the note shares
 * (rare words count more), the phrases it shares in order, the topic of its group, and how close it sits to where the
 * sentence lands. A sentence with no word of the collection lands nowhere: its scores sit in a crowd.
 */
function sentenceScores(ix: MapIndex, text: string): { scores: Float32Array; at: [number, number] | null } {
    const sequence = words(text);
    const query = [...new Set(sequence)];
    const pairs = sequence.slice(1).map((word, i) => ` ${sequence[i]} ${word} `);
    const norm = query.reduce((sum, word) => sum + idf(ix, word), 0) || 1;
    const cover = new Float32Array(ix.n);
    const phrase = new Float32Array(ix.n);
    const groupSum = noteGroups.map(() => 0);
    for (let i = 0; i < ix.n; i++) {
        let sum = 0;
        for (const word of query) if (ix.tokens[i].includes(word)) sum += idf(ix, word);
        cover[i] = sum / norm;
        phrase[i] = pairs.length ? pairs.filter((pair) => ix.phrases[i].includes(pair)).length / pairs.length : 0;
        groupSum[ix.group[i]] += cover[i];
    }
    const groupAffinity = groupSum.map((sum, g) => sum / Math.max(1, ix.groupCount[g]));
    const groupMax = Math.max(...groupAffinity) || 1;
    // Where it lands: the app logged this sentence (its place is known), or the middle of the notes it matches best.
    const logged = appQueries.find((query) => query.text.toLowerCase() === text.trim().toLowerCase());
    let at: [number, number] | null = logged ? [logged.x, logged.y] : text.trim().toLowerCase() === vectorSearch.text ? vectorSearch.at : null;
    if (!at) {
        const best = Array.from({ length: ix.n }, (_, i) => i)
            .filter((i) => cover[i] > 0.34)
            .sort((a, b) => cover[b] + phrase[b] - (cover[a] + phrase[a]))
            .slice(0, 40);
        if (best.length >= 5) at = [best.reduce((sum, i) => sum + ix.xs[i], 0) / best.length, best.reduce((sum, i) => sum + ix.ys[i], 0) / best.length];
    }
    const salt = hash(text.trim().toLowerCase());
    const scores = new Float32Array(ix.n);
    for (let i = 0; i < ix.n; i++) {
        const point = ix.points[i];
        const near = at ? Math.exp(-((point.x - at[0]) ** 2 + (point.y - at[1]) ** 2) / (2 * 0.3 * 0.3)) : 0;
        const noise = pairNoise(point.id, salt % 1_000_003) * 0.03;
        const value = point.broken === "zero-vector" ? 0 : 0.06 + 0.3 * cover[i] + 0.22 * phrase[i] + 0.06 * (groupAffinity[point.group] / groupMax) + 0.1 * near + noise;
        scores[i] = Math.max(0.01, Math.min(0.97, value));
    }
    return { scores, at };
}

export function runSearch(ix: MapIndex, source: SearchSource): SearchResult {
    let scores: Float32Array;
    let at: [number, number] | null;
    if (source.kind === "sentence") {
        ({ scores, at } = sentenceScores(ix, source.text));
    } else {
        scores = new Float32Array(ix.n);
        for (let j = 0; j < ix.n; j++) scores[j] = j === source.index ? 0 : pairScore(ix, source.index, j);
        at = [ix.xs[source.index], ix.ys[source.index]];
    }
    const order = Array.from({ length: ix.n }, (_, i) => i)
        .filter((i) => source.kind === "sentence" || i !== source.index)
        .sort((a, b) => scores[b] - scores[a])
        .slice(0, TOP);
    const seed = source.kind === "sentence" ? hash(source.text) : source.index;
    return { source, scores, top: order, hits: order.slice(0, HITS), at, gap: findGap(order.map((i) => scores[i])), embedMs: source.kind === "sentence" ? 140 + (seed % 120) : 0, searchMs: 3 + (seed % 4) };
}

/** The biggest drop between two scores in a row, when it is big enough to say the hits above it stand clear. */
export function findGap(sorted: number[]): Gap | null {
    let best: Gap | null = null;
    for (let i = 0; i < sorted.length - 1; i++) {
        const drop = sorted[i] - sorted[i + 1];
        if (drop >= 0.05 && (!best || drop > best.from - best.to)) best = { after: i + 1, from: sorted[i], to: sorted[i + 1] };
    }
    return best;
}

/** The reading of the histogram, in one sentence. */
export function gapSentence(result: SearchResult): string {
    const { gap } = result;
    const score = (value: number) => value.toFixed(2);
    if (!gap) return "No hit stands clear: the scores sit in a crowd, so the collection may hold nothing close to this.";
    if (gap.after < HITS) return `Only the first ${gap.after} stand clear. After them, the score falls from ${score(gap.from)} to ${score(gap.to)}.`;
    return `The first ${gap.after} stand clear of the rest. After them, the score falls from ${score(gap.from)} to ${score(gap.to)}.`;
}

export type Bin = { from: number; to: number; count: number; hits: number };
/** The histogram of the best 500 scores, one bar for each 0.01. */
export function scoreBins(result: SearchResult): Bin[] {
    const values = result.top.map((i) => result.scores[i]);
    const low = Math.floor(Math.min(...values) * 50) / 50;
    const high = Math.ceil(Math.max(...values) * 50) / 50 + 0.01;
    const count = Math.max(1, Math.round((high - low) / 0.01));
    const bins: Bin[] = Array.from({ length: count }, (_, b) => ({ from: low + b * 0.01, to: low + (b + 1) * 0.01, count: 0, hits: 0 }));
    result.top.forEach((i, rank) => {
        const b = Math.min(count - 1, Math.max(0, Math.floor((result.scores[i] - low) / 0.01)));
        bins[b].count++;
        if (rank < HITS) bins[b].hits++;
    });
    return bins;
}

// The lasso -----------------------------------------------------------------------------------------------------------

export type Polygon = [number, number][];

export function insidePolygon(ix: MapIndex, polygon: Polygon, keep: (i: number) => boolean): number[] {
    if (polygon.length < 3) return [];
    let x0 = Infinity;
    let y0 = Infinity;
    let x1 = -Infinity;
    let y1 = -Infinity;
    for (const [x, y] of polygon) {
        x0 = Math.min(x0, x);
        y0 = Math.min(y0, y);
        x1 = Math.max(x1, x);
        y1 = Math.max(y1, y);
    }
    const found: number[] = [];
    for (let cy = cell(y0); cy <= cell(y1); cy++) {
        for (let cx = cell(x0); cx <= cell(x1); cx++) {
            const c = cx + cy * GRID;
            for (let at = ix.cellStart[c]; at < ix.cellStart[c + 1]; at++) {
                const i = ix.cellItems[at];
                const x = ix.xs[i];
                const y = ix.ys[i];
                if (x < x0 || x > x1 || y < y0 || y > y1 || !keep(i)) continue;
                let inside = false;
                for (let a = 0, b = polygon.length - 1; a < polygon.length; b = a++) {
                    const [ax, ay] = polygon[a];
                    const [bx, by] = polygon[b];
                    if (ay > y !== by > y && x < ((bx - ax) * (y - ay)) / (by - ay) + ax) inside = !inside;
                }
                if (inside) found.push(i);
            }
        }
    }
    return found.sort((a, b) => ix.time[b] - ix.time[a]);
}

/** The points in a rectangle of the map, newest first: the reading list of what is in view. */
export function inRect(ix: MapIndex, x0: number, y0: number, x1: number, y1: number, keep: (i: number) => boolean): number[] {
    return insidePolygon(
        ix,
        [
            [x0, y0],
            [x1, y0],
            [x1, y1],
            [x0, y1],
        ],
        keep,
    );
}

/** Points per sport in a set of points, biggest first. */
export function sportsOf(ix: MapIndex, indices: number[]): { sport: number; count: number }[] {
    const counts = sportTypes.map(() => 0);
    indices.forEach((i) => counts[ix.sport[i]]++);
    return counts
        .map((count, sport) => ({ sport, count }))
        .filter((entry) => entry.count > 0)
        .sort((a, b) => b.count - a.count);
}

// Dates ---------------------------------------------------------------------------------------------------------------

const WEEK = 7 * 86_400_000;
export type DateBin = { from: number; to: number; count: number };
/** Notes per two weeks over the two years of the sample: the strip that filters by date and shows its gradient. */
export function dateBins(ix: MapIndex): DateBin[] {
    const width = 2 * WEEK;
    const end = ix.maxTime;
    const count = Math.ceil((end - ix.minTime) / width);
    const start = end - count * width;
    const bins: DateBin[] = Array.from({ length: count }, (_, b) => ({ from: start + b * width, to: start + (b + 1) * width, count: 0 }));
    for (let i = 0; i < ix.n; i++) bins[Math.min(count - 1, Math.floor((ix.time[i] - start) / width))].count++;
    return bins;
}

// Export --------------------------------------------------------------------------------------------------------------

export function payloadOf(ix: MapIndex, i: number) {
    const point = ix.points[i];
    return { id: point.id, athlete_id: point.athleteId, sport_type: point.sport, date: point.date, distance_km: point.distanceKm, text: point.text };
}

export function asCsv(ix: MapIndex, indices: number[]): string {
    const quote = (value: string | number) => (typeof value === "number" ? String(value) : `"${value.replace(/"/g, '""')}"`);
    const rows = indices.map((i) => {
        const p = payloadOf(ix, i);
        return [p.id, p.athlete_id, quote(p.sport_type), quote(p.date), p.distance_km, quote(p.text)].join(",");
    });
    return ["id,athlete_id,sport_type,date,distance_km,text", ...rows].join("\n");
}

export const asJson = (ix: MapIndex, indices: number[]) =>
    JSON.stringify(
        indices.map((i) => payloadOf(ix, i)),
        null,
        2,
    );

export function asMarkdown(ix: MapIndex, indices: number[]): string {
    const rows = indices.map((i) => {
        const p = payloadOf(ix, i);
        return `| ${p.id} | ${p.sport_type} | ${p.date.slice(0, 10)} | ${p.distance_km} | ${p.text.replace(/\|/g, "\\|")} |`;
    });
    return ["| id | sport_type | date | distance_km | text |", "| --- | --- | --- | --- | --- |", ...rows].join("\n");
}

// Density and contours --------------------------------------------------------------------------------------------------

export const DENSITY = 180;
export const DENSITY_EXTENT = 1.08;

/**
 * How the points pile up, on a grid over the map, smoothed: the total for the contour lines, and the mean color of
 * each place for the soft shading under the points.
 */
export function densityGrid(ix: MapIndex, keep: (i: number) => boolean, rgb: (i: number) => [number, number, number]): { total: Float32Array; r: Float32Array; g: Float32Array; b: Float32Array; max: number } {
    const size = DENSITY;
    const total = new Float32Array(size * size);
    const r = new Float32Array(size * size);
    const g = new Float32Array(size * size);
    const b = new Float32Array(size * size);
    const place = (value: number) => Math.max(0, Math.min(size - 1, Math.floor(((value + DENSITY_EXTENT) / (2 * DENSITY_EXTENT)) * size)));
    for (let i = 0; i < ix.n; i++) {
        if (!keep(i)) continue;
        const c = place(ix.xs[i]) + place(ix.ys[i]) * size;
        const [cr, cg, cb] = rgb(i);
        total[c]++;
        r[c] += cr;
        g[c] += cg;
        b[c] += cb;
    }
    for (const field of [total, r, g, b]) blur(field, size, 2.4);
    let max = 0;
    for (let c = 0; c < total.length; c++) max = Math.max(max, total[c]);
    return { total, r, g, b, max };
}

function blur(field: Float32Array, size: number, sigma: number) {
    const radius = Math.ceil(sigma * 3);
    const kernel = Array.from({ length: radius * 2 + 1 }, (_, k) => Math.exp(-((k - radius) ** 2) / (2 * sigma * sigma)));
    const sum = kernel.reduce((a, b) => a + b, 0);
    const weights = kernel.map((w) => w / sum);
    const temp = new Float32Array(field.length);
    for (let y = 0; y < size; y++)
        for (let x = 0; x < size; x++) {
            let value = 0;
            for (let k = -radius; k <= radius; k++) {
                const xx = Math.max(0, Math.min(size - 1, x + k));
                value += field[y * size + xx] * weights[k + radius];
            }
            temp[y * size + x] = value;
        }
    for (let y = 0; y < size; y++)
        for (let x = 0; x < size; x++) {
            let value = 0;
            for (let k = -radius; k <= radius; k++) {
                const yy = Math.max(0, Math.min(size - 1, y + k));
                value += temp[yy * size + x] * weights[k + radius];
            }
            field[y * size + x] = value;
        }
}

/** The contour lines of the density (marching squares), as segments in map units: one list per level. */
export function contourSegments(total: Float32Array, levels: number[]): number[][] {
    const size = DENSITY;
    const step = (2 * DENSITY_EXTENT) / size;
    const at = (index: number) => -DENSITY_EXTENT + (index + 0.5) * step;
    return levels.map((level) => {
        const out: number[] = [];
        for (let y = 0; y < size - 1; y++) {
            for (let x = 0; x < size - 1; x++) {
                const a = total[y * size + x];
                const b = total[y * size + x + 1];
                const c = total[(y + 1) * size + x + 1];
                const d = total[(y + 1) * size + x];
                const code = (a >= level ? 8 : 0) | (b >= level ? 4 : 0) | (c >= level ? 2 : 0) | (d >= level ? 1 : 0);
                if (code === 0 || code === 15) continue;
                const lerp = (p: number, q: number) => (level - p) / (q - p || 1e-9);
                const top: [number, number] = [at(x) + lerp(a, b) * step, at(y)];
                const right: [number, number] = [at(x + 1), at(y) + lerp(b, c) * step];
                const bottom: [number, number] = [at(x) + lerp(d, c) * step, at(y + 1)];
                const left: [number, number] = [at(x), at(y) + lerp(a, d) * step];
                const segments: [number, number][][] =
                    {
                        1: [[left, bottom]],
                        2: [[bottom, right]],
                        3: [[left, right]],
                        4: [[top, right]],
                        5: [
                            [left, top],
                            [bottom, right],
                        ],
                        6: [[top, bottom]],
                        7: [[left, top]],
                        8: [[left, top]],
                        9: [[top, bottom]],
                        10: [
                            [left, bottom],
                            [top, right],
                        ],
                        11: [[top, right]],
                        12: [[left, right]],
                        13: [[bottom, right]],
                        14: [[left, bottom]],
                    }[code] ?? [];
                for (const [[x0, y0], [x1, y1]] of segments) out.push(x0, y0, x1, y1);
            }
        }
        return out;
    });
}

// Words ----------------------------------------------------------------------------------------------------------------

/** A sport as the payload writes it, and as a person reads it. */
export const sportWord: Record<SportType, string> = {
    Run: "Run",
    Ride: "Ride",
    Swim: "Swim",
    Walk: "Walk",
    Hike: "Hike",
    WeightTraining: "Weight training",
    TrailRun: "Trail run",
    VirtualRide: "Virtual ride",
    Yoga: "Yoga",
};

/** The beginning of a note, cut at a word. */
export function shortText(text: string, max = 96): string {
    if (text.length <= max) return text;
    const cut = text.slice(0, max);
    return `${cut.slice(0, cut.lastIndexOf(" "))}…`;
}

export const scoreText = (score: number) => score.toFixed(3);
