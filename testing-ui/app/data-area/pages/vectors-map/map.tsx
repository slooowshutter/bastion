"use client";

// The map of activity_notes: its state (what is colored, filtered, selected, lassoed, searched), and the canvas that
// draws it. Two canvases: the points and their density underneath, redrawn when the view moves; the marks of the
// moment on top (hover, the neighbors' lines, the ranked hits, the lasso), redrawn alone when only they change.
// Wheel or pinch zooms at the pointer, drag pans, a click picks the nearest point, shift-drag or the lasso draws.

import { useReducedMotion } from "framer-motion";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { NOW, type SportType } from "../../data";
import { g, hues, ramp } from "../../kit";
import {
    contourSegments,
    densityGrid,
    DENSITY,
    DENSITY_EXTENT,
    filterOn,
    insidePolygon,
    mapIndex,
    matcher,
    neighborsOf,
    noFilter,
    noteGroups,
    runSearch,
    sportTypes,
    sportWord,
    vectorSearch,
    type ColorBy,
    type Filter,
    type MapIndex,
    type Neighbor,
    type Polygon,
    type SearchResult,
    type SearchSource,
} from "./logic";

// Colors ---------------------------------------------------------------------------------------------------------------

/** A sport keeps one color on every page of the Data area: the kit's hues, in the order of `sportTypes`. */
export const sportColor = (sport: number) => hues[sport] ?? g.soft;
const toRgb = (hex: string): [number, number, number] => [parseInt(hex.slice(1, 3), 16), parseInt(hex.slice(3, 5), 16), parseInt(hex.slice(5, 7), 16)];
const rampRgb = ramp.map(toRgb);
/** The ramp starts a little above its deepest step, so the oldest notes still read on the dark sheet. */
const RAMP_START = 0.16;
export const LEVELS = 28;
export function rampColor(t: number): string {
    const at = (RAMP_START + (1 - RAMP_START) * Math.max(0, Math.min(1, t))) * (rampRgb.length - 1);
    const low = Math.floor(at);
    const high = Math.min(rampRgb.length - 1, low + 1);
    const mix = at - low;
    const [r, gg, b] = rampRgb[low].map((value, c) => Math.round(value + (rampRgb[high][c] - value) * mix));
    return `#${[r, gg, b].map((value) => value.toString(16).padStart(2, "0")).join("")}`;
}
/** The CSS gradient of the ramp, for legends. */
export const rampCss = `linear-gradient(to right, ${Array.from({ length: 9 }, (_, i) => rampColor(i / 8)).join(", ")})`;

export type Coloring = { bucket: Uint8Array; palette: string[] };
export function coloring(ix: MapIndex, by: ColorBy): Coloring {
    const bucket = new Uint8Array(ix.n);
    if (by === "sport_type") {
        bucket.set(ix.sport);
        return { bucket, palette: sportTypes.map((_, s) => sportColor(s)) };
    }
    const palette = Array.from({ length: LEVELS }, (_, l) => rampColor(l / (LEVELS - 1)));
    for (let i = 0; i < ix.n; i++) {
        const t = by === "date" ? (ix.time[i] - ix.minTime) / (ix.maxTime - ix.minTime) : Math.sqrt(ix.km[i] / ix.maxKm);
        bucket[i] = Math.round(Math.max(0, Math.min(1, t)) * (LEVELS - 1));
    }
    return { bucket, palette };
}

// The state of the page --------------------------------------------------------------------------------------------------

export type Panel = "point" | "lasso" | "search" | null;
export type Lasso = { polygon: Polygon; indices: number[] };
export type MapApi = { zoomBy: (factor: number) => void; fit: () => void; flyTo: (x: number, y: number, zoom: number) => void; zoomLevel: () => number };
export type InitialView = { x: number; y: number; zoom: number } | null;

/** The note opened by `?state=point`: a note about knee pain that the webhook replay stored twice. */
function pointOfState(ix: MapIndex): number {
    for (let i = 0; i < ix.n; i++) {
        const copy = ix.points[i].duplicateOf;
        if (copy === undefined) continue;
        const original = ix.byId.get(copy);
        if (original !== undefined && ix.points[original].text.startsWith("Knee pain")) return original;
    }
    return 0;
}
/** The note hovered by `?state=hover`: a long run near the middle of its group. */
function hoverOfState(ix: MapIndex): number {
    let best = 0;
    let bestD = Infinity;
    for (let i = 0; i < ix.n; i++) {
        const d = (ix.xs[i] + 0.36) ** 2 + (ix.ys[i] - 0.25) ** 2;
        if (d < bestD && ix.points[i].text.length > 70 && ix.points[i].group === 0) {
            bestD = d;
            best = i;
        }
    }
    return best;
}
/** The lasso of `?state=lasso`: a loop drawn by hand around the race days. */
const lassoOfState: Polygon = [
    [-0.705, -0.06],
    [-0.69, -0.02],
    [-0.655, -0.005],
    [-0.61, -0.012],
    [-0.575, -0.04],
    [-0.565, -0.085],
    [-0.578, -0.13],
    [-0.61, -0.16],
    [-0.655, -0.165],
    [-0.69, -0.14],
    [-0.712, -0.1],
];
const DAY = 86_400_000;

export function useVectorMap(state: string | null) {
    const ix = useMemo(mapIndex, []);
    const [colorBy, setColorBy] = useState<ColorBy>(() => (state === "date" ? "date" : state === "distance" ? "distance_km" : "sport_type"));
    const [filter, setFilter] = useState<Filter>(() => (state === "filter" ? { sports: ["Run"], from: NOW - 182 * DAY, to: null } : noFilter));
    const [selected, setSelected] = useState<number | null>(() => (state === "point" ? pointOfState(ix) : null));
    const [polygon, setPolygon] = useState<Polygon | null>(() => (state === "lasso" ? lassoOfState : null));
    const [lassoMode, setLassoMode] = useState(false);
    const [search, setSearch] = useState<SearchResult | null>(() => (state === "search" ? runSearch(ix, { kind: "sentence", text: vectorSearch.text }) : null));
    const [searching, setSearching] = useState<SearchSource | null>(null);
    const [hover, setHover] = useState<number | null>(() => (state === "hover" ? hoverOfState(ix) : null));
    const [peek, setPeek] = useState<number | null>(null);
    const [peekSport, setPeekSport] = useState<number | null>(null);
    const [peekGroup, setPeekGroup] = useState<number | null>(null);
    const [panel, setPanel] = useState<Panel>(() => (state === "point" ? "point" : state === "lasso" ? "lasso" : state === "search" ? "search" : null));
    const api = useRef<MapApi | null>(null);
    const initialView = useMemo<InitialView>(() => {
        if (state === "zoomed") return { x: -0.4, y: -0.3, zoom: 4.2 };
        if (state === "point" && selected !== null) return { x: ix.xs[selected], y: ix.ys[selected], zoom: 5 };
        return null;
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, []);

    const keep = useMemo(() => matcher(ix, filter), [ix, filter]);
    const matching = useMemo(() => {
        let count = 0;
        for (let i = 0; i < ix.n; i++) if (keep(i)) count++;
        return count;
    }, [ix, keep]);
    const lasso = useMemo<Lasso | null>(() => (polygon ? { polygon, indices: insidePolygon(ix, polygon, keep) } : null), [ix, polygon, keep]);
    const neighbors = useMemo<Neighbor[]>(() => (selected === null ? [] : neighborsOf(ix, selected)), [ix, selected]);

    const select = useCallback(
        (i: number | null) => {
            setSelected(i);
            setPanel(i !== null ? "point" : polygon ? "lasso" : search ? "search" : null);
        },
        [polygon, search],
    );
    const drawLasso = useCallback((next: Polygon | null) => {
        setPolygon(next);
        setLassoMode(false);
        setSelected(null);
        setPanel((current) => (next ? "lasso" : current === "lasso" ? null : current));
    }, []);
    const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
    const find = useCallback(
        (source: SearchSource) => {
            if (source.kind === "sentence" && !source.text.trim()) return;
            if (timer.current) clearTimeout(timer.current);
            setSearching(source);
            setPanel("search");
            setSelected(null);
            // The sentence goes to the project's embedding model first, then to Qdrant: a moment, not an instant.
            timer.current = setTimeout(
                () => {
                    setSearch(runSearch(ix, source));
                    setSearching(null);
                },
                source.kind === "sentence" ? 320 : 120,
            );
        },
        [ix],
    );
    useEffect(() => () => void (timer.current && clearTimeout(timer.current)), []);
    const clearSearch = useCallback(() => {
        if (timer.current) clearTimeout(timer.current);
        setSearch(null);
        setSearching(null);
        setPanel((current) => (current === "search" ? null : current));
    }, []);
    const toggleSport = useCallback((sport: SportType) => {
        setFilter((current) => ({ ...current, sports: current.sports.includes(sport) ? current.sports.filter((item) => item !== sport) : [...current.sports, sport] }));
    }, []);
    const setDates = useCallback((from: number | null, to: number | null) => setFilter((current) => ({ ...current, from, to })), []);
    const clearFilter = useCallback(() => setFilter(noFilter), []);
    /** Escape steps back: the lasso tool, then the point, then the lasso, then the search. */
    const back = useCallback(() => {
        if (lassoMode) setLassoMode(false);
        else if (selected !== null) select(null);
        else if (polygon) drawLasso(null);
        else if (search || searching) clearSearch();
    }, [lassoMode, selected, polygon, search, searching, select, drawLasso, clearSearch]);

    return {
        ix,
        colorBy,
        setColorBy,
        filter,
        filtered: filterOn(filter),
        setFilter,
        toggleSport,
        setDates,
        clearFilter,
        keep,
        matching,
        selected,
        select,
        neighbors,
        lasso,
        drawLasso,
        lassoMode,
        setLassoMode,
        search,
        searching,
        find,
        clearSearch,
        hover,
        setHover,
        peek,
        setPeek,
        peekSport,
        setPeekSport,
        peekGroup,
        setPeekGroup,
        panel,
        setPanel,
        api,
        initialView,
        back,
    };
}
export type VectorMap = ReturnType<typeof useVectorMap>;

// The engine: canvases, view, drawing, pointer ---------------------------------------------------------------------------

type View = { k: number; tx: number; ty: number };
export type Insets = { top: number; right: number; bottom: number; left: number };
export type MapLook = {
    /** How the piling up of points is shown: a soft colored glow, or contour lines like a relief map. */
    density: "glow" | "contours";
    /** The size of a point, as a share of the usual. */
    pointScale?: number;
    /** How bright the points are at rest. */
    pointAlpha?: number;
};

const EXTENT_X = 0.98;
const EXTENT_Y = 0.93;
const HIT_RADIUS = 10;
const LAYER = { faded: 0, dim: 1, on: 2 } as const;
const textFont = (size: number, weight = 500) => `${weight} ${size}px -apple-system, "SF Pro Text", system-ui, sans-serif`;
const clamp = (value: number, low: number, high: number) => Math.max(low, Math.min(high, value));

type Overlay = {
    hover: number | null;
    peek: number | null;
    selected: number | null;
    neighbors: Neighbor[];
    hits: number[];
    at: [number, number] | null;
    atLabel: string | null;
    lasso: Polygon | null;
};

class Engine {
    ix: MapIndex;
    box: HTMLDivElement;
    base: HTMLCanvasElement;
    over: HTMLCanvasElement;
    bctx: CanvasRenderingContext2D;
    octx: CanvasRenderingContext2D;
    w = 0;
    h = 0;
    dpr = 1;
    view: View = { k: 1, tx: 0, ty: 0 };
    fitK = 1;
    insets: Insets = { top: 0, right: 0, bottom: 0, left: 0 };
    look: MapLook = { density: "glow" };
    reduced = false;
    anim: { from: View; to: View; start: number; duration: number } | null = null;
    /** A wheel zoom glides to its target around the pointer. */
    glide: { k: number; ax: number; ay: number; dx: number; dy: number } | null = null;
    colors: Coloring | null = null;
    layer = new Uint8Array(0);
    order = new Int32Array(0);
    ranges: { bucket: number; layer: number; start: number; end: number }[] = [];
    densityImage: HTMLCanvasElement | null = null;
    contours: Path2D[] = [];
    sprites = new Map<string, HTMLCanvasElement>();
    overlay: Overlay = { hover: null, peek: null, selected: null, neighbors: [], hits: [], at: null, atLabel: null, lasso: null };
    drawing: [number, number][] | null = null;
    labels: (HTMLElement | null)[] = [];
    tip: HTMLElement | null = null;
    needBase = true;
    needOver = true;
    raf = 0;
    started = false;
    viewTimer: ReturnType<typeof setTimeout> | null = null;
    on = {
        hover: (_i: number | null) => {},
        click: (_i: number | null) => {},
        lasso: (_polygon: Polygon) => {},
        view: (_rect: [number, number, number, number]) => {},
        escape: () => {},
        lassoKey: () => {},
    };
    lassoMode = false;
    keep: (i: number) => boolean = () => true;

    constructor(ix: MapIndex, box: HTMLDivElement, base: HTMLCanvasElement, over: HTMLCanvasElement) {
        this.ix = ix;
        this.box = box;
        this.base = base;
        this.over = over;
        const bctx = base.getContext("2d");
        const octx = over.getContext("2d");
        if (!bctx || !octx) throw new Error("The map needs a 2D canvas");
        this.bctx = bctx;
        this.octx = octx;
    }

    // View ------------------------------------------------------------------------------------------------------

    toScreen(x: number, y: number): [number, number] {
        return [x * this.view.k + this.view.tx, -y * this.view.k + this.view.ty];
    }
    toData(sx: number, sy: number): [number, number] {
        return [(sx - this.view.tx) / this.view.k, -(sy - this.view.ty) / this.view.k];
    }
    fitView(): View {
        const { top, right, bottom, left } = this.insets;
        const width = Math.max(80, this.w - left - right);
        const height = Math.max(80, this.h - top - bottom);
        const k = Math.min(width / (2 * EXTENT_X), height / (2 * EXTENT_Y));
        return { k, tx: left + width / 2, ty: top + height / 2 };
    }
    resize(width: number, height: number) {
        const dpr = window.devicePixelRatio || 1;
        if (width === this.w && height === this.h && dpr === this.dpr) return;
        const firstTime = this.w === 0;
        const center = firstTime ? null : this.toData(this.w / 2, this.h / 2);
        const zoom = this.view.k / this.fitK;
        if (dpr !== this.dpr) this.sprites.clear();
        this.w = width;
        this.h = height;
        this.dpr = dpr;
        for (const canvas of [this.base, this.over]) {
            canvas.width = Math.max(1, Math.round(width * dpr));
            canvas.height = Math.max(1, Math.round(height * dpr));
        }
        const fit = this.fitView();
        this.fitK = fit.k;
        if (!center) this.view = fit;
        else {
            // The middle of the map stays the middle, at the same zoom, when the box changes size.
            const k = zoom * fit.k;
            this.view = { k, tx: width / 2 - center[0] * k, ty: height / 2 + center[1] * k };
        }
        this.invalidate(true);
    }
    setView(view: View, animate: boolean) {
        this.glide = null;
        if (!animate || this.reduced) {
            this.anim = null;
            this.view = view;
        } else this.anim = { from: { ...this.view }, to: view, start: performance.now(), duration: 200 };
        this.invalidate(true);
    }
    zoomAt(factor: number, sx: number, sy: number, animate: boolean) {
        const base = this.glide ? this.glide.k : this.anim ? this.anim.to.k : this.view.k;
        const k = clamp(base * factor, this.fitK * 0.6, this.fitK * 60);
        const [dx, dy] = this.toData(sx, sy);
        if (animate && !this.reduced) {
            this.anim = null;
            this.glide = { k, ax: sx, ay: sy, dx, dy };
            this.invalidate(true);
        } else this.setView({ k, tx: sx - dx * k, ty: sy + dy * k }, false);
    }
    zoomBy(factor: number) {
        const { top, right, bottom, left } = this.insets;
        this.zoomAt(factor, left + (this.w - left - right) / 2, top + (this.h - top - bottom) / 2, true);
    }
    flyTo(x: number, y: number, zoom: number, animate = true) {
        const { top, right, bottom, left } = this.insets;
        const k = clamp(this.fitK * zoom, this.fitK * 0.6, this.fitK * 60);
        this.setView({ k, tx: left + (this.w - left - right) / 2 - x * k, ty: top + (this.h - top - bottom) / 2 + y * k }, animate);
    }
    fit(animate = true) {
        this.setView(this.fitView(), animate);
    }
    /** Frames a few points (the hits of a search) so their ranks have room, without losing the map around them. */
    frameHits(indices: number[], extra: [number, number] | null, animate: boolean) {
        if (!indices.length) return;
        const xs = indices.map((i) => this.ix.xs[i]);
        const ys = indices.map((i) => this.ix.ys[i]);
        if (extra) {
            xs.push(extra[0]);
            ys.push(extra[1]);
        }
        const x0 = Math.min(...xs);
        const x1 = Math.max(...xs);
        const y0 = Math.min(...ys);
        const y1 = Math.max(...ys);
        const { top, right, bottom, left } = this.insets;
        const room = Math.min(this.w - left - right, this.h - top - bottom);
        const span = Math.max(x1 - x0, y1 - y0, 0.02);
        const zoom = clamp((room * 0.34) / (span * this.fitK), 1, 2.4);
        this.flyTo((x0 + x1) / 2, (y0 + y1) / 2, zoom, animate);
    }

    // Inputs ----------------------------------------------------------------------------------------------------

    /** Which layer each point draws on, and the order to draw them: faded first, then dim, then the rest, by color. */
    arrange(keep: (i: number) => boolean, dim: ((i: number) => boolean) | null) {
        const { ix, colors } = this;
        if (!colors) return;
        this.keep = keep;
        const layer = new Uint8Array(ix.n);
        const keys = colors.palette.length;
        const counts = new Int32Array(3 * keys + 1);
        for (let i = 0; i < ix.n; i++) {
            layer[i] = !keep(i) ? LAYER.faded : dim && dim(i) ? LAYER.dim : LAYER.on;
            counts[layer[i] * keys + colors.bucket[i] + 1]++;
        }
        for (let c = 0; c < 3 * keys; c++) counts[c + 1] += counts[c];
        const starts = counts.slice();
        const order = new Int32Array(ix.n);
        for (let i = 0; i < ix.n; i++) order[starts[layer[i] * keys + colors.bucket[i]]++] = i;
        this.ranges = [];
        for (let key = 0; key < 3 * keys; key++) if (counts[key + 1] > counts[key]) this.ranges.push({ layer: Math.floor(key / keys), bucket: key % keys, start: counts[key], end: counts[key + 1] });
        this.layer = layer;
        this.order = order;
        this.invalidate(true);
    }
    /** The density under the points, from the points that pass the filter, in their colors. */
    shade(keep: (i: number) => boolean) {
        const { ix, colors } = this;
        if (!colors) return;
        const rgb = colors.palette.map(toRgb);
        const grid = densityGrid(ix, keep, (i) => rgb[colors.bucket[i]]);
        const canvas = document.createElement("canvas");
        canvas.width = DENSITY;
        canvas.height = DENSITY;
        const context = canvas.getContext("2d");
        if (!context) return;
        const image = context.createImageData(DENSITY, DENSITY);
        const max = grid.max || 1;
        for (let y = 0; y < DENSITY; y++) {
            for (let x = 0; x < DENSITY; x++) {
                const c = y * DENSITY + x;
                // Rows of the image go down, the map's y goes up.
                const p = ((DENSITY - 1 - y) * DENSITY + x) * 4;
                const total = grid.total[c];
                const share = Math.pow(total / max, 0.55);
                image.data[p] = total > 0 ? grid.r[c] / total : 0;
                image.data[p + 1] = total > 0 ? grid.g[c] / total : 0;
                image.data[p + 2] = total > 0 ? grid.b[c] / total : 0;
                image.data[p + 3] = Math.round(Math.min(1, share) * 255 * 0.26);
            }
        }
        context.putImageData(image, 0, 0);
        this.densityImage = canvas;
        if (this.look.density === "contours") {
            const levels = [0.03, 0.08, 0.16, 0.28, 0.44, 0.64, 0.86].map((share) => share * max);
            this.contours = contourSegments(grid.total, levels).map((segments) => {
                const path = new Path2D();
                for (let s = 0; s < segments.length; s += 4) {
                    path.moveTo(segments[s], segments[s + 1]);
                    path.lineTo(segments[s + 2], segments[s + 3]);
                }
                return path;
            });
        } else this.contours = [];
        this.invalidate(true);
    }

    // Drawing ----------------------------------------------------------------------------------------------------

    invalidate(base: boolean) {
        if (base) this.needBase = true;
        this.needOver = true;
        if (!this.raf && this.started) this.raf = requestAnimationFrame(this.frame);
    }
    start() {
        this.started = true;
        this.invalidate(true);
    }
    stop() {
        this.started = false;
        cancelAnimationFrame(this.raf);
        this.raf = 0;
        if (this.viewTimer) clearTimeout(this.viewTimer);
    }
    frame = (now: number) => {
        this.raf = 0;
        let moving = false;
        if (this.anim) {
            const t = clamp((now - this.anim.start) / this.anim.duration, 0, 1);
            const e = 1 - Math.pow(1 - t, 3);
            const { from, to } = this.anim;
            const k = Math.exp(Math.log(from.k) + (Math.log(to.k) - Math.log(from.k)) * e);
            // Pan and zoom together, keeping the middle of the move on a straight line.
            const cx = this.w / 2;
            const cy = this.h / 2;
            const fx = (cx - from.tx) / from.k;
            const fy = (cy - from.ty) / from.k;
            const tx2 = (cx - to.tx) / to.k;
            const ty2 = (cy - to.ty) / to.k;
            const mx = fx + (tx2 - fx) * e;
            const my = fy + (ty2 - fy) * e;
            this.view = { k, tx: cx - mx * k, ty: cy - my * k };
            if (t >= 1) {
                this.view = to;
                this.anim = null;
            }
            this.needBase = true;
            moving = true;
        }
        if (this.glide) {
            const { k: target, ax, ay, dx, dy } = this.glide;
            const k = Math.exp(Math.log(this.view.k) + (Math.log(target) - Math.log(this.view.k)) * 0.32);
            const done = Math.abs(Math.log(target / k)) < 0.002;
            const next = done ? target : k;
            this.view = { k: next, tx: ax - dx * next, ty: ay + dy * next };
            if (done) this.glide = null;
            this.needBase = true;
            moving = true;
        }
        if (this.needBase) {
            this.drawBase();
            this.needBase = false;
            this.needOver = true;
            this.reportView();
        }
        if (this.needOver) {
            this.drawOverlay();
            this.needOver = false;
        }
        if (moving) this.raf = requestAnimationFrame(this.frame);
    };
    reportView() {
        if (this.viewTimer) clearTimeout(this.viewTimer);
        this.viewTimer = setTimeout(() => {
            const [x0, y1] = this.toData(0, 0);
            const [x1, y0] = this.toData(this.w, this.h);
            this.on.view([x0, y0, x1, y1]);
        }, 140);
    }
    zoom() {
        return this.view.k / this.fitK;
    }
    radius() {
        return clamp(1.2 * Math.pow(this.zoom(), 0.42), 1, 5.5) * (this.look.pointScale ?? 1);
    }
    sprite(color: string, radius: number): HTMLCanvasElement {
        const r = Math.round(radius * 4) / 4;
        const key = `${color}|${r}`;
        const hit = this.sprites.get(key);
        if (hit) return hit;
        const size = Math.ceil((r * 2 + 2) * this.dpr);
        const canvas = document.createElement("canvas");
        canvas.width = size;
        canvas.height = size;
        const context = canvas.getContext("2d");
        if (context) {
            context.fillStyle = color;
            context.beginPath();
            context.arc(size / 2, size / 2, r * this.dpr, 0, Math.PI * 2);
            context.fill();
        }
        this.sprites.set(key, canvas);
        return canvas;
    }
    drawBase() {
        const { bctx: c, ix, view, dpr, w, h, colors } = this;
        c.setTransform(dpr, 0, 0, dpr, 0, 0);
        c.clearRect(0, 0, w, h);
        if (!colors) return;
        const zoom = this.zoom();
        if (this.densityImage && this.look.density === "glow") {
            c.globalAlpha = clamp(1.1 - 0.3 * Math.log2(Math.max(1, zoom)), 0.25, 1);
            c.imageSmoothingEnabled = true;
            c.imageSmoothingQuality = "high";
            const [x0, y0] = this.toScreen(-DENSITY_EXTENT, DENSITY_EXTENT);
            const size = 2 * DENSITY_EXTENT * view.k;
            c.drawImage(this.densityImage, x0, y0, size, size);
        }
        if (this.contours.length) {
            c.save();
            c.setTransform(dpr * view.k, 0, 0, -dpr * view.k, dpr * view.tx, dpr * view.ty);
            c.lineWidth = 1 / view.k;
            c.lineJoin = "round";
            const fade = clamp(1.15 - 0.22 * Math.log2(Math.max(1, zoom)), 0.35, 1);
            this.contours.forEach((path, level) => {
                c.globalAlpha = fade;
                c.strokeStyle = `rgba(237,236,234,${(0.07 + level * 0.045).toFixed(3)})`;
                c.stroke(path);
            });
            c.restore();
        }
        const r = this.radius();
        const pad = r + 1;
        const alphaOn = this.look.pointAlpha ?? 0.78;
        const layerAlpha = [0.06, 0.2, alphaOn];
        for (const range of this.ranges) {
            const sprite = this.sprite(colors.palette[range.bucket], range.layer === LAYER.faded ? Math.max(1, r * 0.85) : r);
            const size = sprite.width / dpr;
            const half = size / 2;
            c.globalAlpha = layerAlpha[range.layer];
            for (let at = range.start; at < range.end; at++) {
                const i = this.order[at];
                const sx = ix.xs[i] * view.k + view.tx;
                const sy = -ix.ys[i] * view.k + view.ty;
                if (sx < -pad || sy < -pad || sx > w + pad || sy > h + pad) continue;
                c.drawImage(sprite, sx - half, sy - half, size, size);
            }
        }
        c.globalAlpha = 1;
        this.placeLabels();
    }
    placeLabels() {
        noteGroups.forEach((group, index) => {
            const element = this.labels[index];
            if (!element) return;
            const [sx, sy] = this.toScreen(group.center[0], group.center[1]);
            // A name under the title or the controls at the top would fight them: it waits until the map moves.
            const inside = sx > -40 && sy > Math.max(-20, this.insets.top * 0.8) && sx < this.w + 40 && sy < this.h + 20;
            element.style.transform = `translate(${sx.toFixed(1)}px, ${sy.toFixed(1)}px) translate(-50%, -50%)`;
            element.style.visibility = inside ? "visible" : "hidden";
        });
    }
    drawOverlay() {
        const { octx: c, ix, dpr, w, h, overlay } = this;
        c.setTransform(dpr, 0, 0, dpr, 0, 0);
        c.clearRect(0, 0, w, h);
        // Canvas colors cannot resolve CSS custom properties through fillStyle.
        const css = getComputedStyle(c.canvas);
        const canvasText = css.getPropertyValue("--theme-text").trim() || "#EDECEA";
        const canvasSoft = css.getPropertyValue("--theme-soft").trim() || "#A9A8A4";
        const canvasInk = css.getPropertyValue("--theme-ink").trim() || "#1A1A19";
        const r = this.radius();
        const at = (i: number) => this.toScreen(ix.xs[i], ix.ys[i]);
        const colorOf = (i: number) => (this.colors ? this.colors.palette[this.colors.bucket[i]] : canvasText);
        const halo = "rgba(22,22,21,0.92)";

        // The lasso: what was drawn, or what is being drawn.
        const loop = overlay.lasso ? overlay.lasso.map(([x, y]) => this.toScreen(x, y)) : this.drawing;
        if (loop && loop.length > 1) {
            c.beginPath();
            loop.forEach(([x, y], index) => (index ? c.lineTo(x, y) : c.moveTo(x, y)));
            if (overlay.lasso || (this.drawing && this.drawing.length > 2)) c.closePath();
            c.fillStyle = "rgba(237,236,234,0.045)";
            c.fill();
            c.setLineDash([5, 4]);
            c.lineWidth = 1.25;
            c.strokeStyle = "rgba(237,236,234,0.7)";
            c.stroke();
            c.setLineDash([]);
        }

        // The 10 nearest neighbors of the chosen point: a line to each, brighter for the closer ones.
        if (overlay.selected !== null && overlay.neighbors.length) {
            const [sx, sy] = at(overlay.selected);
            overlay.neighbors.forEach((neighbor, rank) => {
                const [nx, ny] = at(neighbor.index);
                c.beginPath();
                c.moveTo(sx, sy);
                c.lineTo(nx, ny);
                c.strokeStyle = `rgba(237,236,234,${(0.72 - rank * 0.045).toFixed(3)})`;
                c.lineWidth = 1;
                c.stroke();
            });
            overlay.neighbors.forEach((neighbor) => {
                const [nx, ny] = at(neighbor.index);
                c.beginPath();
                c.arc(nx, ny, r + 2.2, 0, Math.PI * 2);
                c.fillStyle = colorOf(neighbor.index);
                c.fill();
                c.lineWidth = 1.25;
                c.strokeStyle = canvasText;
                c.stroke();
            });
            // Their scores, where there is room for them.
            const taken: [number, number, number, number][] = [[sx - 12, sy - 12, 24, 24]];
            c.font = textFont(10.5, 500);
            c.textBaseline = "middle";
            overlay.neighbors.forEach((neighbor) => {
                const [nx, ny] = at(neighbor.index);
                if (Math.hypot(nx - sx, ny - sy) < 22) return;
                const label = neighbor.score.toFixed(2);
                const width = c.measureText(label).width;
                const spots: [number, number][] = [
                    [nx + 7, ny - 7],
                    [nx - 7 - width, ny - 7],
                    [nx + 7, ny + 7],
                    [nx - 7 - width, ny + 7],
                ];
                const spot = spots.find(([x, y]) => x > 2 && x + width < w - 2 && taken.every(([tx, ty, tw, th]) => x + width < tx || x > tx + tw || y + 6 < ty || y - 6 > ty + th));
                if (!spot) return;
                taken.push([spot[0] - 2, spot[1] - 7, width + 4, 14]);
                c.lineWidth = 3;
                c.strokeStyle = halo;
                c.strokeText(label, spot[0], spot[1]);
                c.fillStyle = canvasSoft;
                c.fillText(label, spot[0], spot[1]);
            });
        }

        // Where the sentence lands.
        if (overlay.at) {
            const [qx, qy] = this.toScreen(overlay.at[0], overlay.at[1]);
            c.beginPath();
            c.arc(qx, qy, 7, 0, Math.PI * 2);
            c.lineWidth = 1.5;
            c.strokeStyle = canvasText;
            c.setLineDash([2.5, 2.5]);
            c.stroke();
            c.setLineDash([]);
            c.beginPath();
            c.arc(qx, qy, 2, 0, Math.PI * 2);
            c.fillStyle = canvasText;
            c.fill();
            if (overlay.atLabel) {
                c.font = textFont(12, 500);
                c.textBaseline = "middle";
                const text = `“${overlay.atLabel}”`;
                const width = c.measureText(text).width;
                // Beside the hits rather than on them: left of the leftmost, or right of the rightmost.
                const hitXs = overlay.hits.map((i) => at(i)[0]);
                const leftEdge = Math.min(qx, ...hitXs) - 26;
                const rightEdge = Math.max(qx, ...hitXs) + 26;
                const lx = leftEdge - width > 8 ? leftEdge - width : rightEdge + width < w - 8 ? rightEdge : qx + 12;
                const leftOf = lx < qx;
                const from = leftOf ? lx + width + 6 : lx - 6;
                const to = leftOf ? qx - 9 : qx + 9;
                if (Math.abs(to - from) > 4) {
                    c.beginPath();
                    c.moveTo(from, qy);
                    c.lineTo(to, qy);
                    c.lineWidth = 1;
                    c.strokeStyle = "rgba(237,236,234,0.4)";
                    c.stroke();
                }
                c.lineWidth = 4;
                c.strokeStyle = halo;
                c.strokeText(text, lx, qy);
                c.fillStyle = canvasText;
                c.fillText(text, lx, qy);
            }
        }

        // The hits, lit with their rank.
        if (overlay.hits.length) {
            const badges: [number, number][] = [];
            const spots = [-0.25, 0.25, -0.75, 0.75, 0, 1, -0.5, 0.5].map((turn) => [Math.cos(turn * Math.PI), Math.sin(turn * Math.PI)] as const);
            overlay.hits.forEach((i) => {
                const [x, y] = at(i);
                c.beginPath();
                c.arc(x, y, r + 2.4, 0, Math.PI * 2);
                c.fillStyle = colorOf(i);
                c.fill();
                c.lineWidth = 1.5;
                c.strokeStyle = canvasText;
                c.stroke();
            });
            overlay.hits.forEach((i, rank) => {
                const [x, y] = at(i);
                const distance = 15;
                const place =
                    spots
                        .map(([dx, dy]) => [x + dx * distance, y + dy * distance] as [number, number])
                        .find(([bx, by]) => bx > 10 && by > 10 && bx < w - 10 && by < h - 10 && badges.every(([ox, oy]) => Math.hypot(ox - bx, oy - by) > 19)) ??
                    ([x + distance * 0.7, y - distance * 0.7] as [number, number]);
                badges.push(place);
                const [bx, by] = place;
                c.beginPath();
                c.moveTo(x, y);
                c.lineTo(bx, by);
                c.lineWidth = 1;
                c.strokeStyle = "rgba(237,236,234,0.55)";
                c.stroke();
                c.beginPath();
                c.arc(bx, by, 8.5, 0, Math.PI * 2);
                c.fillStyle = canvasText;
                c.fill();
                c.lineWidth = 2;
                c.strokeStyle = halo;
                c.stroke();
                c.font = textFont(10.5, 600);
                c.textAlign = "center";
                c.textBaseline = "middle";
                c.fillStyle = canvasInk;
                c.fillText(String(rank + 1), bx, by + 0.5);
                c.textAlign = "start";
            });
        }

        // The chosen point.
        if (overlay.selected !== null) {
            const [x, y] = at(overlay.selected);
            c.beginPath();
            c.arc(x, y, r + 9, 0, Math.PI * 2);
            c.fillStyle = "rgba(237,236,234,0.1)";
            c.fill();
            c.beginPath();
            c.arc(x, y, r + 3.5, 0, Math.PI * 2);
            c.fillStyle = colorOf(overlay.selected);
            c.fill();
            c.lineWidth = 2;
            c.strokeStyle = canvasText;
            c.stroke();
        }

        // Under the pointer, or under the pointer in a list.
        for (const i of [overlay.peek, overlay.hover]) {
            if (i === null || i === overlay.selected) continue;
            const [x, y] = at(i);
            c.beginPath();
            c.arc(x, y, r + 3, 0, Math.PI * 2);
            c.fillStyle = colorOf(i);
            c.fill();
            c.lineWidth = 1.75;
            c.strokeStyle = canvasText;
            c.stroke();
        }
        this.placeTip();
    }
    placeTip() {
        const tip = this.tip;
        const i = this.overlay.hover;
        if (!tip) return;
        if (i === null) {
            tip.style.visibility = "hidden";
            return;
        }
        const [x, y] = this.toScreen(this.ix.xs[i], this.ix.ys[i]);
        const width = tip.offsetWidth;
        const height = tip.offsetHeight;
        const left = x + 16 + width > this.w - 8 ? x - 16 - width : x + 16;
        const top = clamp(y + 14 + height > this.h - 8 ? y - 14 - height : y + 14, 8, Math.max(8, this.h - height - 8));
        tip.style.transform = `translate(${Math.max(8, left).toFixed(1)}px, ${top.toFixed(1)}px)`;
        tip.style.visibility = "visible";
    }

    // Pointer ------------------------------------------------------------------------------------------------------

    pickAt(sx: number, sy: number): number | null {
        const [x, y] = this.toData(sx, sy);
        return this.pick(x, y, HIT_RADIUS / this.view.k);
    }
    pick(x: number, y: number, radius: number): number | null {
        const { ix } = this;
        let best: number | null = null;
        let bestD = radius * radius;
        // The grid of logic.ts, read here directly so the pointer stays fast.
        for (const i of this.near(x, y, radius)) {
            const d = (ix.xs[i] - x) ** 2 + (ix.ys[i] - y) ** 2;
            if (d < bestD && this.layer[i] !== LAYER.faded) {
                bestD = d;
                best = i;
            }
        }
        return best;
    }
    *near(x: number, y: number, radius: number): Generator<number> {
        const { ix } = this;
        const grid = Math.round(Math.sqrt(ix.cellStart.length - 1));
        const cell = (value: number) => Math.max(0, Math.min(grid - 1, Math.floor(((value + 1) / 2) * grid)));
        for (let cy = cell(y - radius); cy <= cell(y + radius); cy++)
            for (let cx = cell(x - radius); cx <= cell(x + radius); cx++) {
                const c = cx + cy * grid;
                for (let at = ix.cellStart[c]; at < ix.cellStart[c + 1]; at++) yield ix.cellItems[at];
            }
    }
}

// The component -------------------------------------------------------------------------------------------------------

/**
 * The map itself: fills its box. `insets` keep the points clear of floating controls when the map fits.
 * `onView` hears the part of the map in view (for a list of what is in view).
 */
export function MapCanvas({
    vm,
    look,
    insets = { top: 24, right: 24, bottom: 24, left: 24 },
    onView,
    labels = "names",
    className = "",
    children,
}: {
    vm: VectorMap;
    look: MapLook;
    insets?: Insets;
    onView?: (rect: [number, number, number, number]) => void;
    labels?: "names" | "counts" | "places";
    className?: string;
    children?: React.ReactNode;
}) {
    const box = useRef<HTMLDivElement>(null);
    const baseRef = useRef<HTMLCanvasElement>(null);
    const overRef = useRef<HTMLCanvasElement>(null);
    const tipRef = useRef<HTMLDivElement>(null);
    const labelRefs = useRef<(HTMLDivElement | null)[]>([]);
    const engine = useRef<Engine | null>(null);
    const reduced = useReducedMotion() ?? false;
    const [cursor, setCursor] = useState<"grab" | "grabbing" | "pointer" | "crosshair">("grab");
    const { ix } = vm;

    // Keep the latest handlers without rebuilding the engine.
    const handlers = useRef({ vm, onView });
    handlers.current = { vm, onView };

    useLayoutEffect(() => {
        const element = box.current;
        const base = baseRef.current;
        const over = overRef.current;
        if (!element || !base || !over) return;
        const map = new Engine(ix, element, base, over);
        engine.current = map;
        map.insets = insets;
        map.look = look;
        map.labels = labelRefs.current;
        map.tip = tipRef.current;
        map.on = {
            hover: (i) => handlers.current.vm.setHover(i),
            click: (i) => handlers.current.vm.select(i),
            lasso: (polygon) => handlers.current.vm.drawLasso(polygon),
            view: (rect) => handlers.current.onView?.(rect),
            escape: () => handlers.current.vm.back(),
            lassoKey: () => handlers.current.vm.setLassoMode(!handlers.current.vm.lassoMode),
        };
        const rect = element.getBoundingClientRect();
        map.resize(rect.width, rect.height);
        const initial = handlers.current.vm.initialView;
        if (initial) map.flyTo(initial.x, initial.y, initial.zoom, false);
        handlers.current.vm.api.current = { zoomBy: (f) => map.zoomBy(f), fit: () => map.fit(), flyTo: (x, y, zoom) => map.flyTo(x, y, zoom), zoomLevel: () => map.zoom() };
        const observer = new ResizeObserver(([entry]) => map.resize(entry.contentRect.width, entry.contentRect.height));
        observer.observe(element);
        // A change of screen (a Retina display and an external one) changes the pixel ratio: redraw sharp.
        const media = window.matchMedia(`(resolution: ${window.devicePixelRatio}dppx)`);
        const onRatio = () => {
            const box = element.getBoundingClientRect();
            map.dpr = 0;
            map.resize(box.width, box.height);
        };
        media.addEventListener("change", onRatio);
        map.start();
        return () => {
            observer.disconnect();
            media.removeEventListener("change", onRatio);
            map.stop();
            engine.current = null;
        };
        // The engine is made once per map; its inputs follow in the effects below.
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [ix]);

    useEffect(() => {
        const map = engine.current;
        if (!map) return;
        map.reduced = reduced;
    }, [reduced]);

    useEffect(() => {
        const map = engine.current;
        if (!map) return;
        const changed = map.insets.top !== insets.top || map.insets.right !== insets.right || map.insets.bottom !== insets.bottom || map.insets.left !== insets.left;
        map.insets = insets;
        if (changed) {
            const zoom = map.zoom();
            map.fitK = map.fitView().k;
            if (Math.abs(zoom - 1) < 0.02) map.fit(true);
        }
    }, [insets]);

    // Colors and density follow the color field and the filter.
    const { colorBy, keep, search, lasso, peekSport, peekGroup } = vm;
    useEffect(() => {
        const map = engine.current;
        if (!map) return;
        map.look = look;
        map.colors = coloring(ix, colorBy);
        map.shade(keep);
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [ix, colorBy, keep, look.density]);

    // What is dim: the other sports while a sport is pointed at, the rest while a search or a lasso holds the eye.
    useEffect(() => {
        const map = engine.current;
        if (!map) return;
        const lit = search ? new Set(search.top) : lasso ? new Set(lasso.indices) : null;
        const dim = peekSport !== null ? (i: number) => ix.sport[i] !== peekSport : peekGroup !== null ? (i: number) => ix.group[i] !== peekGroup : lit ? (i: number) => !lit.has(i) : null;
        map.arrange(keep, dim);
    }, [ix, keep, search, lasso, peekSport, peekGroup, colorBy]);

    // The marks of the moment.
    const { hover, peek, selected, neighbors } = vm;
    useEffect(() => {
        const map = engine.current;
        if (!map) return;
        map.overlay = {
            hover,
            peek,
            selected,
            neighbors,
            hits: search?.hits ?? [],
            at: search?.source.kind === "sentence" ? search.at : null,
            atLabel: search?.source.kind === "sentence" ? search.source.text : null,
            lasso: lasso?.polygon ?? null,
        };
        map.lassoMode = vm.lassoMode;
        map.invalidate(false);
    }, [hover, peek, selected, neighbors, search, lasso, vm.lassoMode]);

    // A search that lands frames its hits; the first one (a search asked in the URL) frames them at once.
    const framed = useRef<typeof search>(null);
    const atMount = useRef(search);
    useEffect(() => {
        const map = engine.current;
        if (!map || !search || framed.current === search) return;
        framed.current = search;
        map.frameHits(search.hits, search.source.kind === "sentence" ? search.at : null, search !== atMount.current);
    }, [search]);

    useEffect(() => setCursor(vm.lassoMode ? "crosshair" : "grab"), [vm.lassoMode]);

    // Pointer and keys.
    useEffect(() => {
        const element = box.current;
        const map = engine.current;
        if (!element || !map) return;
        let press: { x: number; y: number; tx: number; ty: number; moved: boolean; lasso: boolean; id: number } | null = null;
        let hoverFrame = 0;
        const local = (event: PointerEvent | WheelEvent | MouseEvent): [number, number] => {
            const rect = element.getBoundingClientRect();
            return [event.clientX - rect.left, event.clientY - rect.top];
        };
        const onDown = (event: PointerEvent) => {
            if (event.button !== 0 || (event.target as HTMLElement).closest("[data-map-ui]")) return;
            const [x, y] = local(event);
            element.setPointerCapture(event.pointerId);
            map.anim = null;
            map.glide = null;
            const drawing = map.lassoMode || event.shiftKey;
            press = { x, y, tx: map.view.tx, ty: map.view.ty, moved: false, lasso: drawing, id: event.pointerId };
            if (drawing) {
                map.drawing = [[x, y]];
                map.overlay = { ...map.overlay, lasso: null };
            }
        };
        const onMove = (event: PointerEvent) => {
            const [x, y] = local(event);
            if (press) {
                if (!press.moved && Math.hypot(x - press.x, y - press.y) > 3) {
                    press.moved = true;
                    if (!press.lasso) setCursor("grabbing");
                    if (map.overlay.hover !== null) handlers.current.vm.setHover(null);
                }
                if (press.lasso && map.drawing) {
                    const last = map.drawing[map.drawing.length - 1];
                    if (Math.hypot(x - last[0], y - last[1]) > 2.5) map.drawing.push([x, y]);
                    map.invalidate(false);
                } else if (press.moved) {
                    map.view = { ...map.view, tx: press.tx + (x - press.x), ty: press.ty + (y - press.y) };
                    map.invalidate(true);
                }
                return;
            }
            if ((event.target as HTMLElement).closest("[data-map-ui]")) return;
            cancelAnimationFrame(hoverFrame);
            hoverFrame = requestAnimationFrame(() => {
                const found = map.pickAt(x, y);
                if (found !== map.overlay.hover) handlers.current.vm.setHover(found);
                if (!map.lassoMode) setCursor(found !== null ? "pointer" : "grab");
            });
        };
        const onUp = (event: PointerEvent) => {
            if (!press || event.pointerId !== press.id) return;
            const [x, y] = local(event);
            const done = press;
            press = null;
            if (element.hasPointerCapture(event.pointerId)) element.releasePointerCapture(event.pointerId);
            setCursor(map.lassoMode ? "crosshair" : "grab");
            if (done.lasso && map.drawing) {
                const loop = map.drawing;
                map.drawing = null;
                if (loop.length > 4) {
                    handlers.current.vm.drawLasso(loop.map(([sx, sy]) => map.toData(sx, sy)));
                    return;
                }
                map.invalidate(false);
            }
            if (!done.moved) handlers.current.vm.select(map.pickAt(x, y));
        };
        const onLeave = () => {
            cancelAnimationFrame(hoverFrame);
            if (!press && map.overlay.hover !== null) handlers.current.vm.setHover(null);
        };
        const onWheel = (event: WheelEvent) => {
            if ((event.target as HTMLElement).closest("[data-map-ui]")) return;
            event.preventDefault();
            const [x, y] = local(event);
            const lines = event.deltaMode === 1 ? 16 : 1;
            // A pinch on a trackpad comes as a wheel with ctrl held, in small steps.
            const speed = event.ctrlKey ? 0.012 : 0.0022;
            map.zoomAt(Math.exp(-event.deltaY * lines * speed), x, y, true);
            if (map.overlay.hover !== null) handlers.current.vm.setHover(null);
        };
        const onDouble = (event: MouseEvent) => {
            if ((event.target as HTMLElement).closest("[data-map-ui]")) return;
            const [x, y] = local(event);
            map.zoomAt(event.altKey ? 0.5 : 2, x, y, true);
        };
        const onKey = (event: KeyboardEvent) => {
            if (event.target !== element) return;
            const step = 80;
            const keys: Record<string, () => void> = {
                "+": () => map.zoomBy(1.5),
                "=": () => map.zoomBy(1.5),
                "-": () => map.zoomBy(1 / 1.5),
                "0": () => map.fit(),
                ArrowLeft: () => map.setView({ ...map.view, tx: map.view.tx + step }, true),
                ArrowRight: () => map.setView({ ...map.view, tx: map.view.tx - step }, true),
                ArrowUp: () => map.setView({ ...map.view, ty: map.view.ty + step }, true),
                ArrowDown: () => map.setView({ ...map.view, ty: map.view.ty - step }, true),
                l: () => map.on.lassoKey(),
                Escape: () => map.on.escape(),
            };
            const action = keys[event.key];
            if (!action || event.metaKey || event.ctrlKey) return;
            event.preventDefault();
            action();
        };
        element.addEventListener("pointerdown", onDown);
        element.addEventListener("pointermove", onMove);
        element.addEventListener("pointerup", onUp);
        element.addEventListener("pointercancel", onUp);
        element.addEventListener("pointerleave", onLeave);
        element.addEventListener("wheel", onWheel, { passive: false });
        element.addEventListener("dblclick", onDouble);
        element.addEventListener("keydown", onKey);
        return () => {
            cancelAnimationFrame(hoverFrame);
            element.removeEventListener("pointerdown", onDown);
            element.removeEventListener("pointermove", onMove);
            element.removeEventListener("pointerup", onUp);
            element.removeEventListener("pointercancel", onUp);
            element.removeEventListener("pointerleave", onLeave);
            element.removeEventListener("wheel", onWheel);
            element.removeEventListener("dblclick", onDouble);
            element.removeEventListener("keydown", onKey);
        };
    }, [ix]);

    // Group names fade where the filter leaves little of their group, and step back while a search or lasso leads.
    const groupShare = useMemo(() => {
        const kept = noteGroups.map(() => 0);
        for (let i = 0; i < ix.n; i++) if (keep(i)) kept[ix.group[i]]++;
        return kept.map((count, group) => count / Math.max(1, ix.groupCount[group]));
    }, [ix, keep]);
    const quiet = Boolean(search || lasso || selected !== null);

    const hovered = hover !== null ? ix.points[hover] : null;
    return (
        <div
            ref={box}
            tabIndex={0}
            role="application"
            aria-roledescription="map"
            aria-label={`Map of ${ix.n.toLocaleString("en-US")} notes of activity_notes. Drag to move, scroll or pinch to zoom, click a point for its neighbors, shift-drag to draw a lasso. Keys: plus and minus zoom, 0 fits, arrows move, L draws a lasso, Escape steps back.`}
            className={`relative h-full w-full touch-none select-none overflow-hidden outline-none focus-visible:shadow-[inset_0_0_0_2px_rgba(237,236,234,0.35)] ${className}`}
            style={{ cursor }}
            data-shot="vector-map"
        >
            <canvas ref={baseRef} aria-hidden className="pointer-events-none absolute inset-0 h-full w-full" />
            <div aria-hidden className="pointer-events-none absolute inset-0">
                {noteGroups.map((group, index) => (
                    <div
                        key={group.id}
                        ref={(element) => {
                            labelRefs.current[index] = element;
                        }}
                        className="absolute left-0 top-0 whitespace-nowrap text-center transition-opacity duration-200"
                        style={{
                            visibility: "hidden",
                            opacity: groupShare[index] < 0.08 ? 0.28 : quiet ? 0.5 : 1,
                            textShadow: "0 0 10px rgba(22,22,21,0.95), 0 0 3px rgba(22,22,21,0.95), 0 0 1px rgba(22,22,21,1)",
                        }}
                        data-group={group.id}
                    >
                        <div className={labels === "places" ? "text-[13.5px] font-semibold tracking-[0.005em]" : "text-[13px] font-medium"} style={{ color: g.text }}>
                            {group.name}
                        </div>
                        {labels !== "names" ? (
                            <div className="text-[11.5px] tabular-nums" style={{ color: g.soft }}>
                                {ix.groupCount[index].toLocaleString("en-US")} notes
                            </div>
                        ) : null}
                    </div>
                ))}
            </div>
            <canvas ref={overRef} aria-hidden className="pointer-events-none absolute inset-0 h-full w-full" />
            <div
                ref={tipRef}
                role="tooltip"
                className="pointer-events-none absolute left-0 top-0 z-20 w-max max-w-[300px] rounded-[10px] px-3 py-2.5"
                style={{ visibility: "hidden", background: g.menu, boxShadow: "0 0 0 1px rgba(255,255,255,0.08), 0 16px 32px -12px rgba(8,8,6,0.85)" }}
            >
                {hovered ? (
                    <>
                        <p className="line-clamp-3 text-[13px] leading-[1.45]" style={{ color: hovered.text ? g.text : g.mute, fontStyle: hovered.text ? undefined : "italic" }}>
                            {hovered.text || "Empty text"}
                        </p>
                        <p className="mt-1.5 flex items-center gap-1.5 text-[12px]" style={{ color: g.mute }}>
                            <span className="size-[7px] shrink-0 rounded-full" style={{ background: sportColor(ix.sport[hover ?? 0]) }} />
                            <span className="tabular-nums">
                                <span style={{ color: g.soft }}>{sportWord[hovered.sport]}</span>,{" "}
                                {new Date(hovered.date).toLocaleDateString("en-GB", { timeZone: "Europe/Paris", day: "numeric", month: "short", year: "numeric" })}
                                {hovered.distanceKm > 0 ? `, ${hovered.distanceKm} km` : ""}
                            </span>
                        </p>
                    </>
                ) : null}
            </div>
            {children}
        </div>
    );
}
