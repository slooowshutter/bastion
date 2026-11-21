"use client";

// The two pictures of this page: a small map of the sample (the big one is the vectors-map page), and Qdrant's graph of
// neighbors, opened hop by hop from one point.

import { motion, useReducedMotion } from "framer-motion";
import { RotateCcw, Undo2 } from "lucide-react";
import { useLayoutEffect, useMemo, useRef, useState } from "react";
import { mapPoints, type MapPoint } from "../../data";
import { Button, SendToAgent, ease, g, mono } from "../../kit";
import { neighbors, pointById, type VPoint } from "./logic";
import { Dot, NoteText, Score, groupHue, shortText, tags, type Checks } from "./parts";

// The small map ---------------------------------------------------------------------------------------------------------

export type Project = (x: number, y: number) => [number, number];

function useBox<T extends HTMLElement>() {
    const ref = useRef<T>(null);
    const [size, setSize] = useState({ w: 0, h: 0 });
    useLayoutEffect(() => {
        const element = ref.current;
        if (!element) return;
        const update = () => setSize({ w: element.clientWidth, h: element.clientHeight });
        update();
        const observer = new ResizeObserver(update);
        observer.observe(element);
        return () => observer.disconnect();
    }, []);
    return [ref, size] as const;
}

const rgba = (hex: string, alpha: number) => {
    const n = parseInt(hex.slice(1), 16);
    return `rgba(${(n >> 16) & 255},${(n >> 8) & 255},${n & 255},${alpha})`;
};

let byGroup: Map<number, MapPoint[]> | null = null;
function pointsByGroup() {
    if (byGroup) return byGroup;
    byGroup = new Map();
    for (const point of mapPoints()) {
        const list = byGroup.get(point.group) ?? [];
        list.push(point);
        byGroup.set(point.group, list);
    }
    return byGroup;
}

/**
 * The 20,000 sampled points, each a soft dot of its group's color, so the piles read as density. `overlay` draws marks on
 * top in the same coordinates: the app's questions, a pair, the broken points.
 */
export function MiniMap({ className = "", fade = 1, pad = 16, overlay, label }: { className?: string; fade?: number; pad?: number; overlay?: (project: Project, size: { w: number; h: number }) => React.ReactNode; label: string }) {
    const [box, size] = useBox<HTMLDivElement>();
    const canvas = useRef<HTMLCanvasElement>(null);
    const project = useMemo<Project>(() => {
        const scale = Math.max(1, Math.min((size.w - pad * 2) / 2, (size.h - pad * 2) / 1.9));
        return (x, y) => [size.w / 2 + x * scale, size.h / 2 - y * scale];
    }, [size, pad]);
    useLayoutEffect(() => {
        const element = canvas.current;
        if (!element || !size.w) return;
        const ratio = window.devicePixelRatio || 1;
        element.width = Math.round(size.w * ratio);
        element.height = Math.round(size.h * ratio);
        const context = element.getContext("2d");
        if (!context) return;
        context.setTransform(ratio, 0, 0, ratio, 0, 0);
        context.clearRect(0, 0, size.w, size.h);
        const dot = size.w > 520 ? 1.7 : 1.4;
        for (const [group, list] of pointsByGroup()) {
            context.fillStyle = rgba(groupHue(group), 0.42 * fade);
            for (const point of list) {
                const [x, y] = project(point.x, point.y);
                context.fillRect(x - dot / 2, y - dot / 2, dot, dot);
            }
        }
    }, [size, project, fade]);
    return (
        <div ref={box} className={`relative min-h-0 overflow-hidden ${className}`}>
            <canvas ref={canvas} role="img" aria-label={label} className="absolute inset-0" style={{ width: size.w, height: size.h }} />
            {size.w && overlay ? (
                <svg className="absolute inset-0 overflow-visible" width={size.w} height={size.h} aria-hidden={false}>
                    {overlay(project, size)}
                </svg>
            ) : null}
        </div>
    );
}

/** The honest line of every map: what share it draws, and what its distances are worth. */
export function SampleLine({ of = "48,000 points", className = "" }: { of?: string; className?: string }) {
    return (
        <p className={`text-[12px] leading-[1.5] ${className}`} style={{ color: g.mute }}>
            20,000 of {of}. Distances on the map are close, not exact; the scores in the lists are exact.
        </p>
    );
}

// The graph of neighbors ------------------------------------------------------------------------------------------------

const PER_HOP = 8;
type GNode = { point: VPoint; hop: number; parent: number | null };
type GEdge = { from: number; to: number; score: number };
type Spot = { x: number; y: number };

function buildGraph(walk: number[]) {
    const nodes = new Map<number, GNode>();
    const edges = new Map<string, GEdge>();
    const root = pointById(walk[0]);
    nodes.set(root.id, { point: root, hop: 0, parent: null });
    for (const id of walk) {
        const node = nodes.get(id);
        if (!node) continue;
        for (const near of neighbors(node.point, PER_HOP)) {
            if (!nodes.has(near.point.id)) nodes.set(near.point.id, { point: near.point, hop: node.hop + 1, parent: id });
            const key = [id, near.point.id].sort((a, b) => a - b).join("-");
            if (!edges.has(key)) edges.set(key, { from: id, to: near.point.id, score: near.score });
        }
    }
    return { nodes, edges: [...edges.values()] };
}

/** A small force layout, from the last positions, so a new hop grows out of its point and the rest barely moves. */
function settle(nodes: Map<number, GNode>, edges: GEdge[], previous: Map<number, Spot>): Map<number, Spot> {
    const spots = new Map<number, Spot & { vx: number; vy: number }>();
    const children = new Map<number, number[]>();
    for (const [id, node] of nodes) {
        if (node.parent !== null && !previous.has(id)) children.set(node.parent, [...(children.get(node.parent) ?? []), id]);
    }
    const place = (id: number) => {
        if (spots.has(id)) return;
        const node = nodes.get(id);
        const old = previous.get(id);
        if (old) spots.set(id, { ...old, vx: 0, vy: 0 });
        else if (!node || node.parent === null) spots.set(id, { x: 0, y: 0, vx: 0, vy: 0 });
        else {
            place(node.parent);
            const parent = spots.get(node.parent) ?? { x: 0, y: 0 };
            const grand = nodes.get(node.parent)?.parent;
            const from = grand !== null && grand !== undefined ? spots.get(grand) ?? { x: 0, y: 0 } : null;
            const siblings = children.get(node.parent) ?? [id];
            const k = siblings.indexOf(id);
            const n = siblings.length;
            const angle = from ? Math.atan2(parent.y - from.y, parent.x - from.x) + (k - (n - 1) / 2) * (Math.PI * 0.85) / Math.max(1, n - 1) : (k / n) * Math.PI * 2 - Math.PI / 2;
            spots.set(id, { x: parent.x + Math.cos(angle) * 110, y: parent.y + Math.sin(angle) * 110, vx: 0, vy: 0 });
        }
    };
    for (const id of nodes.keys()) place(id);
    const list = [...spots.entries()];
    const rootId = list[0]?.[0];
    for (let step = 0; step < 260; step++) {
        const heat = 1 - step / 260;
        for (let i = 0; i < list.length; i++) {
            for (let j = i + 1; j < list.length; j++) {
                const a = list[i][1];
                const b = list[j][1];
                const dx = a.x - b.x;
                const dy = a.y - b.y;
                const d2 = Math.max(dx * dx + dy * dy, 64);
                const force = 5200 / d2;
                const d = Math.sqrt(d2);
                a.vx += (dx / d) * force;
                a.vy += (dy / d) * force;
                b.vx -= (dx / d) * force;
                b.vy -= (dy / d) * force;
            }
        }
        for (const edge of edges) {
            const a = spots.get(edge.from);
            const b = spots.get(edge.to);
            if (!a || !b) continue;
            const dx = b.x - a.x;
            const dy = b.y - a.y;
            const d = Math.max(1, Math.hypot(dx, dy));
            const rest = 62 + (1 - edge.score) * 760;
            const pull = (d - rest) * 0.05;
            a.vx += (dx / d) * pull;
            a.vy += (dy / d) * pull;
            b.vx -= (dx / d) * pull;
            b.vy -= (dy / d) * pull;
        }
        for (const [id, spot] of list) {
            if (id === rootId) {
                spot.x = 0;
                spot.y = 0;
                spot.vx = 0;
                spot.vy = 0;
                continue;
            }
            spot.vx -= spot.x * 0.004;
            spot.vy -= spot.y * 0.004;
            const speed = Math.hypot(spot.vx, spot.vy);
            const cap = 14 * heat + 0.5;
            if (speed > cap) {
                spot.vx = (spot.vx / speed) * cap;
                spot.vy = (spot.vy / speed) * cap;
            }
            spot.x += spot.vx * heat;
            spot.y += spot.vy * heat;
            spot.vx *= 0.55;
            spot.vy *= 0.55;
        }
    }
    return new Map(list.map(([id, spot]) => [id, { x: spot.x, y: spot.y }]));
}

export function useGraph(walk: number[]) {
    const last = useRef(new Map<number, Spot>());
    return useMemo(() => {
        const graph = buildGraph(walk);
        const spots = settle(graph.nodes, graph.edges, last.current);
        last.current = spots;
        return { ...graph, spots };
    }, [walk]);
}

/** The graph itself: points as dots of their group's color, links with their scores from the current point. */
export function GraphCanvas({ checks, className = "", labels = true }: { checks: Checks; className?: string; labels?: boolean }) {
    const { nodes, edges, spots } = useGraph(checks.walk);
    const [box, size] = useBox<HTMLDivElement>();
    const [hover, setHover] = useState<number | null>(null);
    const reduced = useReducedMotion();
    const transition = { duration: reduced ? 0 : 0.2, ease };
    const values = [...spots.values()];
    const minX = Math.min(...values.map((spot) => spot.x));
    const maxX = Math.max(...values.map((spot) => spot.x));
    const minY = Math.min(...values.map((spot) => spot.y));
    const maxY = Math.max(...values.map((spot) => spot.y));
    const pad = 64;
    const scale = Math.min((size.w - pad * 2) / Math.max(1, maxX - minX), (size.h - pad * 2) / Math.max(1, maxY - minY), 1.75);
    const at = (spot: Spot | undefined): [number, number] => (spot ? [size.w / 2 + (spot.x - (minX + maxX) / 2) * scale, size.h / 2 + (spot.y - (minY + maxY) / 2) * scale] : [0, 0]);
    const rootId = checks.walk[0];
    const expanded = new Set(checks.walk);
    const shown = hover ?? checks.current;
    const hovered = hover !== null ? nodes.get(hover) : null;
    return (
        <div ref={box} className={`relative min-h-0 overflow-hidden ${className}`}>
            {size.w ? (
                <svg width={size.w} height={size.h} className="absolute inset-0" role="img" aria-label={`The graph of neighbors: ${nodes.size} points, ${edges.length} links`}>
                    {edges.map((edge) => {
                        const [x1, y1] = at(spots.get(edge.from));
                        const [x2, y2] = at(spots.get(edge.to));
                        const lit = edge.from === shown || edge.to === shown;
                        const copy = edge.score > 0.99;
                        return (
                            <motion.line
                                key={`${edge.from}-${edge.to}`}
                                initial={false}
                                animate={{ x1, y1, x2, y2 }}
                                transition={transition}
                                stroke={copy ? g.apricot : lit ? "rgba(237,236,234,0.42)" : "rgba(237,236,234,0.12)"}
                                strokeWidth={lit ? 1.4 : 1}
                                strokeDasharray={copy ? "3 3" : undefined}
                            />
                        );
                    })}
                    {edges
                        .filter((edge) => edge.from === shown || edge.to === shown)
                        .map((edge) => {
                            const [x1, y1] = at(spots.get(edge.from));
                            const [x2, y2] = at(spots.get(edge.to));
                            const mx = x1 + (x2 - x1) * 0.55;
                            const my = y1 + (y2 - y1) * 0.55;
                            return (
                                <g key={`s${edge.from}-${edge.to}`} transform={`translate(${mx},${my})`} pointerEvents="none">
                                    <rect x={-19} y={-9} width={38} height={18} rx={6} fill={g.sheet} />
                                    <text textAnchor="middle" dy={4} fontSize={11} fill={g.soft} className={mono} style={{ fontVariantNumeric: "tabular-nums" }}>
                                        {edge.score.toFixed(3)}
                                    </text>
                                </g>
                            );
                        })}
                    {[...nodes.entries()].map(([id, node]) => {
                        const [x, y] = at(spots.get(id));
                        const root = id === rootId;
                        const current = id === checks.current;
                        const open = expanded.has(id);
                        const r = root ? 9 : open ? 7.5 : 6;
                        const hue = groupHue(node.point.group);
                        return (
                            <motion.g
                                key={id}
                                initial={reduced ? false : { opacity: 0, x, y }}
                                animate={{ opacity: 1, x, y }}
                                transition={transition}
                                onPointerEnter={() => setHover(id)}
                                onPointerLeave={() => setHover((value) => (value === id ? null : value))}
                                onClick={() => checks.expand(id)}
                                style={{ cursor: "pointer" }}
                                role="button"
                                tabIndex={0}
                                aria-label={`${open ? "Show" : "Open the neighbors of"} ${shortText(node.point)}`}
                                onKeyDown={(event) => {
                                    if (event.key === "Enter" || event.key === " ") {
                                        event.preventDefault();
                                        checks.expand(id);
                                    }
                                }}
                            >
                                <circle r={18} fill="transparent" />
                                {current ? <circle r={r + 6} fill="none" stroke={g.text} strokeOpacity={0.7} strokeWidth={1.4} /> : open ? <circle r={r + 4.5} fill="none" stroke={hue} strokeOpacity={0.55} strokeWidth={1.2} /> : null}
                                <circle r={r} fill={hue} stroke={g.sheet} strokeWidth={2} opacity={open || hover === id ? 1 : 0.85} />
                                {labels && (root || current) ? (
                                    <text y={r + 19} textAnchor="middle" fontSize={12} fill={g.text} style={{ paintOrder: "stroke", stroke: g.sheet, strokeWidth: 4, strokeLinejoin: "round" }}>
                                        {shortText(node.point, 34)}
                                    </text>
                                ) : null}
                            </motion.g>
                        );
                    })}
                </svg>
            ) : null}
            {hovered && hover !== null ? (
                <div
                    className="pointer-events-none absolute z-10 w-[260px] rounded-[10px] px-3 py-2.5 text-[12.5px] leading-[1.5]"
                    style={{ left: Math.min(size.w - 272, Math.max(8, at(spots.get(hover))[0] + 14)), top: Math.min(size.h - 96, Math.max(8, at(spots.get(hover))[1] + 12)), background: g.menu, color: g.text, boxShadow: "0 0 0 1px rgba(255,255,255,0.08), 0 16px 32px -12px rgba(8,8,6,0.8)" }}
                >
                    <NoteText point={hovered.point} />
                    <div className="mt-1 flex items-center gap-2 text-[12px]" style={{ color: g.mute }}>
                        <span className={mono}>{hovered.point.id}</span>
                        <span>hop {hovered.hop}</span>
                    </div>
                </div>
            ) : null}
        </div>
    );
}

/** The walk so far: one step per hop, the current one bright. */
export function WalkTrail({ checks }: { checks: Checks }) {
    return (
        <ol className="flex min-w-0 flex-wrap items-center gap-x-1 gap-y-1 text-[12.5px]" aria-label="The walk, hop by hop">
            {checks.walk.map((id, hop) => {
                const point = pointById(id);
                const on = id === checks.current;
                return (
                    <li key={id} className="flex min-w-0 items-center gap-1">
                        {hop ? (
                            <span aria-hidden style={{ color: g.faint }}>
                                ›
                            </span>
                        ) : null}
                        <button type="button" onClick={() => checks.expand(id)} aria-current={on || undefined} className="flex min-w-0 items-center gap-1.5 rounded-md px-1.5 py-0.5 transition-colors duration-150 hover:bg-[var(--tint)]" style={{ color: on ? g.text : g.soft, background: on ? g.press : undefined }}>
                            <Dot color={groupHue(point.group)} size={6} />
                            <span className="max-w-[200px] truncate">{shortText(point, 30)}</span>
                        </button>
                    </li>
                );
            })}
        </ol>
    );
}

/** The list of the current hop: the point, its neighbors with their scores; a click opens the next hop. */
export function HopList({ checks, dense = false }: { checks: Checks; dense?: boolean }) {
    const point = pointById(checks.current);
    const near = neighbors(point, PER_HOP);
    const { nodes, edges } = useMemo(() => buildGraph(checks.walk), [checks.walk]);
    const hop = checks.walk.indexOf(checks.current) + 1 || checks.walk.length;
    return (
        <div className="flex min-h-0 flex-col">
            <div className="shrink-0">
                <div className="flex h-7 items-center gap-2">
                    <p className="text-[12px]" style={{ color: g.mute }}>
                        Hop {hop}, from
                    </p>
                    <SendToAgent tag={tags.graph(nodes.size)} tone="ghost" className="ml-auto" />
                </div>
                <p className={`mt-1 ${dense ? "text-[13px]" : "text-[14px]"} leading-[1.5]`} style={{ color: g.text }}>
                    <NoteText point={point} />
                </p>
                <p className="mt-1.5 text-[12px] tabular-nums" style={{ color: g.mute }}>
                    {nodes.size} points and {edges.length} links in the graph
                </p>
            </div>
            <ol className={`mt-3 min-h-0 flex-1 overflow-y-auto ${dense ? "space-y-0" : "space-y-0.5"}`}>
                {near.map((item) => {
                    const open = checks.walk.includes(item.point.id);
                    return (
                        <li key={item.point.id}>
                            <button
                                type="button"
                                onClick={() => checks.expand(item.point.id)}
                                className={`flex w-full items-start gap-2.5 rounded-lg px-2 text-left text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)] ${dense ? "py-1" : "py-1.5"}`}
                                title={open ? "Already opened" : "Open its neighbors"}
                            >
                                <span className="mt-[5px]">
                                    <Dot color={groupHue(item.point.group)} size={6} />
                                </span>
                                <span className="line-clamp-2 min-w-0 flex-1 leading-[1.45]" style={{ color: open ? g.soft : g.text }}>
                                    <NoteText point={item.point} />
                                </span>
                                <Score value={item.score} />
                            </button>
                        </li>
                    );
                })}
            </ol>
            <div className="mt-3 flex shrink-0 flex-wrap items-center gap-1.5">
                <Button size="sm" tone="ghost" icon={Undo2} onClick={checks.back} disabled={checks.walk.length < 2}>
                    Back one hop
                </Button>
                <Button size="sm" tone="ghost" icon={RotateCcw} onClick={checks.restart} disabled={checks.walk.length < 2}>
                    Start again
                </Button>
            </div>
        </div>
    );
}
