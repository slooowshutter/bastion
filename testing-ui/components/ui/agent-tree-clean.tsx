"use client";

import { useEffect, useId, useLayoutEffect, useMemo, useRef, useState, type KeyboardEvent, type ReactNode } from "react";

/*
 * Agent Tree (clean style) – who started whom, in a single self-contained file. An orchestrator and its
 * sub-agents as a live tree of white cards with hairline shadows: status, model, tools and task on every card,
 * cost and running time underneath, costs rolling up each branch, branches that fold to one line. A quiet bar
 * on top sums it up – agents, running, needs you, failed, cost – and opens a small window to answer the agents
 * that wait for you or failed. New agents grow in on a drawn connector, cards glide when the tree changes and the
 * connectors follow frame by frame. The styles are injected below, so no extra files are needed.
 */

export type TreeAgentStatus = "queued" | "running" | "waiting" | "done" | "failed" | "stopped";

export type TreeAgent = {
  /** Unique id – keeps the card in place when you pass the tree again */
  id: string;
  /** Who the agent is, e.g. "Researcher" */
  name: string;
  /** What it was asked to do */
  task: string;
  /** The model it runs on, under the name */
  model?: string;
  /** A small mark in the tile before the name – e.g. the model's logo; a string is used as an image URL */
  avatar?: ReactNode;
  /** Small marks of the tools it uses, shown as overlapping tiles before the task */
  tools?: ReactNode[];
  /** "waiting" reads "Needs you"; queued and stopped agents and their connectors are muted */
  status: TreeAgentStatus;
  /** What a waiting agent needs you to decide – shown in the window behind "needs you" */
  ask?: string;
  /** What went wrong for a failed agent – shown in the window behind "failed" */
  error?: string;
  /** Its own cost in dollars – a card with children shows the whole branch, so don't pre-sum it */
  cost?: number;
  /** When it started, ms since epoch */
  started?: number;
  /** When it ended, ms since epoch – otherwise the time keeps running */
  ended?: number;
  /** The sub-agents it started */
  children?: TreeAgent[];
};

export type TreeResolveAction = "approve" | "reject" | "retry" | "dismiss";

export type AgentTreeProps = {
  /** The whole tree, rebuilt as the run goes on */
  root: TreeAgent;
  /** Ids of folded branches (controlled) */
  collapsed?: string[];
  /** Ids of folded branches to start with (uncontrolled) */
  defaultCollapsed?: string[];
  /** A branch was folded or opened */
  onCollapsedChange?: (collapsed: string[]) => void;
  /** An answer from the "needs you" or "failed" window – update the agent's status in your data */
  onResolve?: (agent: TreeAgent, action: TreeResolveAction) => void;
  /** A click on a card – makes the cards clickable */
  onSelect?: (agent: TreeAgent) => void;
  /** The clock for running times, ms since epoch – without it the tree ticks every second while an agent runs */
  now?: number;
  /** Formats every cost – defaults to dollars, e.g. "$0.42" */
  formatCost?: (amount: number) => string;
  /** Heading of the bar – defaults to "Agents" */
  title?: string;
  className?: string;
};

/* ---------- Geometry ---------- */

const CARD_W = 216; // widest card
const MIN_W = 176; // narrower than this side by side, the tree switches to the indented layout
const BREAK = 560; // from this width the first level sits side by side
const GAP = 40; // between first-level columns
const V_GAP = 40; // between the root and the first level
const STACK = 12; // between cards hanging in a column
const INDENT = 32; // per level, for cards hanging below their parent
const DOT_X = 21; // where a hanging branch leaves its parent, from the card's left edge
const HEAD_Y = 18; // where a connector enters a hanging card, from its top
const CARD_H = 112; // until measured
const RADIUS = 8; // corners of the connectors
const GLIDE = 520; // ms

type Pt = { x: number; y: number };
type Kind = "fan" | "elbow";
type Vis = { agent: TreeAgent; depth: number; parent: string | null; kind: Kind; folded: boolean; kids: number };

/* ---------- Formatting ---------- */

const usd = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD", minimumFractionDigits: 2, maximumFractionDigits: 2 });
const defaultCost = (n: number) => usd.format(n);
const pad = (n: number) => String(n).padStart(2, "0");
const took = (ms: number) => {
  const s = Math.max(0, Math.floor(ms / 1000));
  if (s < 60) return `${s}s`;
  const m = Math.floor(s / 60);
  if (m < 60) return `${m}m ${pad(s % 60)}s`;
  const h = Math.floor(m / 60);
  return `${h}h ${pad(m % 60)}m`;
};
const STATUS: Record<TreeAgentStatus, string> = {
  queued: "Queued",
  running: "Running",
  waiting: "Needs you",
  done: "Done",
  failed: "Failed",
  stopped: "Stopped",
};
const kids = (a: TreeAgent) => (Array.isArray(a.children) ? a.children : []);
const branchCost = (a: TreeAgent): number => (Number.isFinite(a.cost) ? a.cost! : 0) + kids(a).reduce((s, c) => s + branchCost(c), 0);
const climbing = (a: TreeAgent): boolean => a.status === "running" || kids(a).some(climbing);
const all = (a: TreeAgent, out: TreeAgent[] = []) => {
  out.push(a);
  kids(a).forEach((c) => all(c, out));
  return out;
};
const ease = (t: number) => 1 - Math.pow(1 - t, 3);

/* ---------- Connectors ---------- */

function linkPath(kind: Kind, p: Pt, pw: number, ph: number, c: Pt, cw: number) {
  if (kind === "fan") {
    // Down from the parent's dot, along a shared rail, down into the top of the child
    const x1 = p.x + pw / 2;
    const y1 = p.y + ph;
    const x2 = c.x + cw / 2;
    const y2 = c.y;
    const mid = y1 + Math.max(8, (y2 - y1) / 2);
    const dx = x2 - x1;
    if (Math.abs(dx) < 1) return `M${x1} ${y1}V${y2}`;
    const s = Math.sign(dx);
    const r = Math.min(RADIUS, Math.abs(dx) / 2, (y2 - y1) / 2 - 1);
    return `M${x1} ${y1}V${mid - r}Q${x1} ${mid} ${x1 + s * r} ${mid}H${x2 - s * r}Q${x2} ${mid} ${x2} ${mid + r}V${y2}`;
  }
  // Down the left from under the parent's tile, then into the child's left edge
  const x1 = p.x + DOT_X;
  const y1 = p.y + ph;
  const x2 = c.x;
  const y2 = c.y + HEAD_Y;
  const r = Math.max(0, Math.min(RADIUS, x2 - x1, y2 - y1));
  return `M${x1} ${y1}V${y2 - r}Q${x1} ${y2} ${x1 + r} ${y2}H${x2}`;
}
const dotOf = (kind: Kind, p: Pt, pw: number, ph: number): Pt => (kind === "fan" ? { x: p.x + pw / 2, y: p.y + ph } : { x: p.x + DOT_X, y: p.y + ph });

/* ---------- Component ---------- */

export function AgentTree({
  root,
  collapsed,
  defaultCollapsed,
  onCollapsedChange,
  onResolve,
  onSelect,
  now,
  formatCost = defaultCost,
  title = "Agents",
  className,
}: AgentTreeProps) {
  const uid = useId().replace(/[^a-zA-Z0-9_-]/g, "");
  const wrapRef = useRef<HTMLDivElement>(null);
  const [width, setWidth] = useState(0);
  const [heights, setHeights] = useState<Record<string, number>>({});
  const [folded, setFolded] = useState<string[]>(() => defaultCollapsed ?? []);
  const fold = collapsed ?? folded;
  const [clock, setClock] = useState(() => Date.now());
  const [open, setOpen] = useState<"waiting" | "failed" | null>(null);

  const everyone = useMemo(() => all(root), [root]);
  const running = everyone.filter((a) => a.status === "running").length;
  const waiting = everyone.filter((a) => a.status === "waiting");
  const failed = everyone.filter((a) => a.status === "failed");
  const total = branchCost(root);
  const t = now ?? clock;

  // Running times tick every second while an agent runs – unless you drive the clock
  useEffect(() => {
    if (now !== undefined || running === 0) return;
    const id = window.setInterval(() => setClock(Date.now()), 1000);
    return () => window.clearInterval(id);
  }, [now, running]);

  // Width decides the layout; the cards' heights are measured, so any font or zoom lines up
  useLayoutEffect(() => {
    const el = wrapRef.current;
    if (!el) return;
    setWidth(el.clientWidth);
    const ro = new ResizeObserver(() => setWidth(el.clientWidth));
    ro.observe(el);
    return () => ro.disconnect();
  }, []);
  const cardEls = useRef(new Map<string, HTMLElement>());
  const ro = useRef<ResizeObserver | null>(null);
  useEffect(() => {
    ro.current = new ResizeObserver((entries) => {
      setHeights((h) => {
        let next = h;
        for (const e of entries) {
          const id = (e.target as HTMLElement).dataset.card!;
          const v = (e.target as HTMLElement).offsetHeight;
          if (v && h[id] !== v) next = { ...next, [id]: v };
        }
        return next;
      });
    });
    cardEls.current.forEach((el) => ro.current!.observe(el));
    return () => ro.current?.disconnect();
  }, []);
  const cardRef = (id: string) => (el: HTMLElement | null) => {
    const prev = cardEls.current.get(id);
    if (prev && prev !== el) ro.current?.unobserve(prev);
    if (el) {
      cardEls.current.set(id, el);
      ro.current?.observe(el);
    } else cardEls.current.delete(id);
  };

  /* ----- What is visible, and where it goes ----- */

  const visible = useMemo(() => {
    const out: Vis[] = [];
    const walk = (a: TreeAgent, depth: number, parent: string | null, kind: Kind) => {
      const isFolded = fold.includes(a.id);
      out.push({ agent: a, depth, parent, kind, folded: isFolded, kids: kids(a).length });
      if (!isFolded) kids(a).forEach((c) => walk(c, depth + 1, a.id, kind === "fan" && depth === 0 ? "fan" : "elbow"));
    };
    walk(root, 0, null, "fan");
    return out;
  }, [root, fold]);

  const layout = useMemo(() => {
    const h = (id: string) => heights[id] ?? CARD_H;
    const pos = new Map<string, Pt>();
    const kind = new Map<string, Kind>();
    const avail = Math.max(width, 0);
    const first = visible.filter((v) => v.depth === 1);
    const deepest = visible.reduce((m, v) => Math.max(m, v.depth), 0);
    const hang = Math.max(0, deepest - 1); // levels hanging below the first
    const gap = Math.max(GAP, INDENT * hang + 8);
    const n = first.length;
    let w = n ? Math.min(CARD_W, Math.floor((avail - (n - 1) * gap - INDENT * hang) / n)) : Math.min(CARD_W, avail);
    const wide = avail >= BREAK && (n === 0 || w >= MIN_W);
    let height = 0;
    if (wide) {
      const used = n ? n * w + (n - 1) * gap + INDENT * hang : w;
      const x0 = Math.max(0, (avail - used) / 2);
      const rootX = n ? x0 + ((n - 1) * (w + gap)) / 2 : x0;
      pos.set(root.id, { x: rootX, y: 0 });
      const y1 = h(root.id) + V_GAP;
      height = h(root.id);
      first.forEach((f, i) => {
        const cx = x0 + i * (w + gap);
        pos.set(f.agent.id, { x: cx, y: y1 });
        kind.set(f.agent.id, "fan");
        let y = y1 + h(f.agent.id);
        // Its own branch hangs below it, one level further in per generation
        const branch = visible.slice(visible.indexOf(f) + 1);
        for (const v of branch) {
          if (v.depth <= 1) break;
          y += STACK;
          pos.set(v.agent.id, { x: cx + INDENT * (v.depth - 1), y });
          kind.set(v.agent.id, "elbow");
          y += h(v.agent.id);
        }
        height = Math.max(height, y);
      });
    } else {
      // Narrow: every level indented under its parent; the cards shrink together so the deepest still fits
      w = Math.max(120, avail - INDENT * deepest);
      let y = 0;
      visible.forEach((v, i) => {
        if (i > 0) y += STACK;
        pos.set(v.agent.id, { x: INDENT * v.depth, y });
        if (v.parent) kind.set(v.agent.id, "elbow");
        y += h(v.agent.id);
      });
      height = y;
    }
    return { pos, kind, w, height, wide };
  }, [visible, heights, width, root.id]);

  /* ----- Gliding: positions animate frame by frame, connectors follow ----- */

  const shown = useRef(new Map<string, Pt>());
  // Last known place of every card, kept a while after it leaves so its ghost can fade out right there
  const known = useRef(new Map<string, Pt>());
  const show = (next: Map<string, Pt>) => {
    shown.current = next;
    next.forEach((p, id) => known.current.set(id, p));
  };
  const [, setFrame] = useState(0);
  const glideFor = useRef<Vis[] | null>(null);
  const layoutKey = [...layout.pos].map(([id, p]) => `${id}:${Math.round(p.x)},${Math.round(p.y)}`).join("|") + `|${layout.w}`;
  useLayoutEffect(() => {
    const target = layout.pos;
    const from = new Map<string, Pt>();
    let moving = false;
    target.forEach((p, id) => {
      const s = shown.current.get(id) ?? p;
      from.set(id, s);
      if (Math.abs(s.x - p.x) > 0.5 || Math.abs(s.y - p.y) > 0.5) moving = true;
    });
    // Only a change of the tree glides – a new width or freshly measured cards just settle
    const treeChanged = glideFor.current !== null && glideFor.current !== visible;
    glideFor.current = visible;
    const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (!moving || reduce || !treeChanged) {
      show(new Map(target));
      setFrame((f) => f + 1);
      return;
    }
    let raf = 0;
    const start = performance.now();
    const step = (time: number) => {
      const k = ease(Math.min(1, (time - start) / GLIDE));
      const next = new Map<string, Pt>();
      target.forEach((p, id) => {
        const a = from.get(id)!;
        next.set(id, { x: a.x + (p.x - a.x) * k, y: a.y + (p.y - a.y) * k });
      });
      show(next);
      setFrame((f) => f + 1);
      if (k < 1) raf = requestAnimationFrame(step);
    };
    raf = requestAnimationFrame(step);
    return () => cancelAnimationFrame(raf);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [layoutKey]);
  const at = (id: string): Pt => shown.current.get(id) ?? layout.pos.get(id) ?? { x: 0, y: 0 };
  const hOf = (id: string) => heights[id] ?? CARD_H;

  /* ----- Arriving and leaving ----- */

  const mounted = useRef(false);
  const seen = useRef(new Set<string>());
  const delays = useRef(new Map<string, number>());
  // New agents rise in one after another; the delay sticks to the card until its animation is over
  let order = 0;
  for (const v of visible) {
    const id = v.agent.id;
    if (!seen.current.has(id) && !delays.current.has(id)) delays.current.set(id, mounted.current ? order++ * 110 : -1);
  }

  type Ghost = { v: Vis; at: Pt; w: number; h: number; parentAt: Pt; parentH: number; parentW: number; delay: number };
  const [ghosts, setGhosts] = useState<Ghost[]>([]);
  const lastVisible = useRef<Vis[]>([]);
  const lastW = useRef(0);
  useLayoutEffect(() => {
    const ids = new Set(visible.map((v) => v.agent.id));
    const gone = lastVisible.current.filter((v) => !ids.has(v.agent.id));
    if (gone.length) {
      // Bottom first, a beat apart, while their connectors pull back into the parent
      const sorted = [...gone].sort((a, b) => (known.current.get(b.agent.id)?.y ?? 0) - (known.current.get(a.agent.id)?.y ?? 0));
      const add: Ghost[] = sorted.map((v, i) => ({
        v,
        at: known.current.get(v.agent.id) ?? { x: 0, y: 0 },
        w: lastW.current,
        h: hOf(v.agent.id),
        parentAt: known.current.get(v.parent ?? "") ?? { x: 0, y: 0 },
        parentH: hOf(v.parent ?? ""),
        parentW: lastW.current,
        delay: i * 70,
      }));
      setGhosts((g) => [...g.filter((x) => !ids.has(x.v.agent.id)), ...add]);
      const life = 360 + sorted.length * 70;
      window.setTimeout(() => setGhosts((g) => g.filter((x) => !add.includes(x))), life);
      gone.forEach((v) => {
        seen.current.delete(v.agent.id);
        delays.current.delete(v.agent.id);
      });
    }
    // Agents that come back drop their ghost at once
    setGhosts((g) => (g.some((x) => ids.has(x.v.agent.id)) ? g.filter((x) => !ids.has(x.v.agent.id)) : g));
    visible.forEach((v) => seen.current.add(v.agent.id));
    lastVisible.current = visible;
    lastW.current = layout.w;
    mounted.current = true;
    const timer = window.setTimeout(() => {
      delays.current.forEach((_, id) => ids.has(id) && delays.current.set(id, -1));
    }, 2400);
    return () => window.clearTimeout(timer);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [visible]);

  /* ----- Folding ----- */

  const toggle = (id: string) => {
    const next = fold.includes(id) ? fold.filter((x) => x !== id) : [...fold, id];
    if (collapsed === undefined) setFolded(next);
    onCollapsedChange?.(next);
  };

  /* ----- The window behind "needs you" and "failed" ----- */

  const list = open === "waiting" ? waiting : open === "failed" ? failed : [];
  useEffect(() => {
    if (open && list.length === 0) setOpen(null);
  }, [open, list.length]);
  const chipRefs = { waiting: useRef<HTMLButtonElement>(null), failed: useRef<HTMLButtonElement>(null) };
  const popRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!open) return;
    const first = popRef.current?.querySelector<HTMLElement>("[data-primary]") ?? popRef.current;
    first?.focus({ preventScroll: true });
    const away = (e: PointerEvent) => {
      const target = e.target as Node;
      if (!popRef.current?.contains(target) && !chipRefs[open].current?.contains(target)) setOpen(null);
    };
    document.addEventListener("pointerdown", away);
    return () => document.removeEventListener("pointerdown", away);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open]);
  const onPopKey = (e: KeyboardEvent) => {
    if (e.key === "Escape" && open) {
      e.stopPropagation();
      chipRefs[open].current?.focus();
      setOpen(null);
    }
  };

  // Totals are announced when the counts change, not on every cent
  const announce = useMemo(
    () => `${everyone.length} agents, ${running} running, ${waiting.length} need you, ${failed.length} failed, ${formatCost(total)}`,
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [everyone.length, running, waiting.length, failed.length],
  );

  /* ----- Rendering ----- */

  const w = layout.w;
  const renderNode = (v: Vis, parentAt: Pt | null): ReactNode => {
    const a = v.agent;
    const p = at(a.id);
    const rel = parentAt ? { x: p.x - parentAt.x, y: p.y - parentAt.y } : p;
    const children = !v.folded ? visible.filter((c) => c.parent === a.id) : [];
    const delay = delays.current.get(a.id) ?? -1;
    const cost = v.kids ? branchCost(a) : Number.isFinite(a.cost) ? a.cost! : undefined;
    const ms = a.started ? (a.ended ?? t) - a.started : undefined;
    const selectable = !!onSelect;
    return (
      <div
        key={a.id}
        role="treeitem"
        aria-level={v.depth + 1}
        aria-label={`${a.name}: ${STATUS[a.status] ?? a.status}`}
        aria-expanded={v.kids ? !v.folded : undefined}
        aria-selected={selectable ? false : undefined}
        tabIndex={selectable ? 0 : undefined}
        className="ui-agtc__slot"
        style={{ transform: `translate(${rel.x}px, ${rel.y}px)`, width: w }}
        onClick={selectable ? () => onSelect!(a) : undefined}
        onKeyDown={
          selectable
            ? (e) => {
                if (e.target === e.currentTarget && (e.key === "Enter" || e.key === " ")) {
                  e.preventDefault();
                  onSelect!(a);
                }
              }
            : undefined
        }
      >
        <div
          ref={cardRef(a.id)}
          data-card={a.id}
          className="ui-agtc__card"
          data-status={a.status}
          data-muted={a.status === "queued" || a.status === "stopped" || undefined}
          data-clickable={selectable || undefined}
          data-new={delay >= 0 || undefined}
          style={delay >= 0 ? { animationDelay: `${delay + 200}ms` } : undefined}
        >
          <Card agent={a} cost={cost} climbing={climbing(a)} ms={ms} formatCost={formatCost} />
          {v.kids > 0 && (
            <button
              type="button"
              className="ui-agtc__fold"
              aria-expanded={!v.folded}
              aria-label={v.folded ? `Show ${v.kids} sub-agent${v.kids === 1 ? "" : "s"} of ${a.name}` : `Fold the sub-agents of ${a.name}`}
              onClick={(e) => {
                e.stopPropagation();
                toggle(a.id);
              }}
              onKeyDown={(e) => e.stopPropagation()}
            >
              {v.folded ? `+${v.kids}` : v.kids}
              {v.folded ? <ChevronRight /> : <ChevronDown />}
            </button>
          )}
        </div>
        {children.length > 0 && <div role="group">{children.map((c) => renderNode(c, p))}</div>}
      </div>
    );
  };

  const links = visible
    .filter((v) => v.parent)
    .map((v) => {
      const pid = v.parent!;
      const kind = layout.kind.get(v.agent.id) ?? "elbow";
      const delay = delays.current.get(v.agent.id) ?? -1;
      return (
        <path
          key={v.agent.id}
          className="ui-agtc__link"
          data-muted={v.agent.status === "queued" || v.agent.status === "stopped" || undefined}
          data-new={delay >= 0 || undefined}
          style={delay >= 0 ? { animationDelay: `${delay}ms` } : undefined}
          d={linkPath(kind, at(pid), w, hOf(pid), at(v.agent.id), w)}
          pathLength={1}
        />
      );
    });
  const dots = visible
    .filter((v) => !v.folded && v.kids > 0)
    .map((v) => {
      const firstKid = visible.find((c) => c.parent === v.agent.id);
      if (!firstKid) return null;
      const d = dotOf(layout.kind.get(firstKid.agent.id) ?? "elbow", at(v.agent.id), w, hOf(v.agent.id));
      const muted = kids(v.agent).every((c) => c.status === "queued" || c.status === "stopped");
      return <circle key={v.agent.id} className="ui-agtc__dot" data-muted={muted || undefined} cx={d.x} cy={d.y} r={3} />;
    });

  const rootVis = visible[0];
  const canvasH = Math.max(layout.height, ...ghosts.map((g) => g.at.y + g.h));

  return (
    <>
      <style href="ui-agent-tree-clean" precedence="default">
        {css}
      </style>
      <section className={["ui-agtc", className].filter(Boolean).join(" ")} aria-labelledby={`${uid}-title`}>
        <div ref={wrapRef} className="ui-agtc__wrap">
          <header className="ui-agtc__bar">
            <span className="ui-agtc__heading">
              <SparkIcon />
              <span id={`${uid}-title`} dir="auto">
                {title}
              </span>
            </span>
            <span className="ui-agtc-sr" aria-live="polite">
              {announce}
            </span>
            <span className="ui-agtc__totals">
              <span className="ui-agtc__count">{everyone.length === 1 ? "1 agent" : `${everyone.length} agents`}</span>
              {running > 0 && <span className="ui-agtc__count ui-agtc__count--running">{running} running</span>}
              {waiting.length > 0 && (
                <button
                  ref={chipRefs.waiting}
                  type="button"
                  className="ui-agtc__chip ui-agtc__chip--waiting"
                  aria-expanded={open === "waiting"}
                  aria-haspopup="dialog"
                  aria-controls={open === "waiting" ? `${uid}-pop` : undefined}
                  onClick={() => setOpen(open === "waiting" ? null : "waiting")}
                >
                  {waiting.length} needs you
                  <ChevronDown />
                </button>
              )}
              {failed.length > 0 && (
                <button
                  ref={chipRefs.failed}
                  type="button"
                  className="ui-agtc__chip ui-agtc__chip--failed"
                  aria-expanded={open === "failed"}
                  aria-haspopup="dialog"
                  aria-controls={open === "failed" ? `${uid}-pop` : undefined}
                  onClick={() => setOpen(open === "failed" ? null : "failed")}
                >
                  {failed.length} failed
                  <ChevronDown />
                </button>
              )}
              <Amount className="ui-agtc__total" text={formatCost(total)} live={climbing(root)} />
            </span>

            {open && list.length > 0 && (
              <div
                ref={popRef}
                id={`${uid}-pop`}
                className="ui-agtc__pop"
                role="dialog"
                aria-label={open === "waiting" ? "Agents that need you" : "Agents that failed"}
                tabIndex={-1}
                onKeyDown={onPopKey}
              >
                {list.map((a) => (
                  <div key={a.id} className="ui-agtc__ask" data-kind={open}>
                    <div className="ui-agtc__ask-head">
                      <span className="ui-agtc__ask-icon" aria-hidden="true">
                        {open === "waiting" ? <ClockGlyph /> : <AlertGlyph />}
                      </span>
                      <span className="ui-agtc__ask-name" dir="auto">
                        {a.name}
                      </span>
                      <span className="ui-agtc__ask-task" dir="auto" title={a.task}>
                        {a.task}
                      </span>
                    </div>
                    <p className="ui-agtc__ask-text" dir="auto">
                      {(open === "waiting" ? a.ask : a.error) ??
                        (open === "waiting" ? "This agent waits for your answer." : "This agent stopped with an error.")}
                    </p>
                    {onResolve && (
                      <div className="ui-agtc__ask-actions">
                        <button type="button" className="ui-agtc__btn" onClick={() => onResolve(a, open === "waiting" ? "reject" : "dismiss")}>
                          {open === "waiting" ? "Reject" : "Dismiss"}
                        </button>
                        <button
                          type="button"
                          className="ui-agtc__btn ui-agtc__btn--primary"
                          data-primary
                          onClick={() => onResolve(a, open === "waiting" ? "approve" : "retry")}
                        >
                          {open === "waiting" ? "Approve" : "Retry"}
                        </button>
                      </div>
                    )}
                  </div>
                ))}
              </div>
            )}
          </header>

          <div className="ui-agtc__canvas" data-layout={layout.wide ? "wide" : "narrow"} style={{ height: canvasH }}>
            <svg className="ui-agtc__links" aria-hidden="true">
              {links}
              {ghosts.map((g) => (
                <path
                  key={`g-${g.v.agent.id}`}
                  className="ui-agtc__link"
                  data-gone
                  data-muted={g.v.agent.status === "queued" || g.v.agent.status === "stopped" || undefined}
                  style={{ animationDelay: `${g.delay}ms` }}
                  d={linkPath(
                    g.v.kind === "fan" && g.v.depth === 1 && layout.wide ? "fan" : "elbow",
                    shown.current.get(g.v.parent ?? "") ?? ghosts.find((x) => x.v.agent.id === g.v.parent)?.at ?? g.parentAt,
                    g.parentW,
                    g.parentH,
                    g.at,
                    g.w,
                  )}
                  pathLength={1}
                />
              ))}
              {dots}
            </svg>
            <div role="tree" aria-labelledby={`${uid}-title`} className="ui-agtc__tree">
              {rootVis && renderNode(rootVis, null)}
            </div>
            <div className="ui-agtc__ghosts" aria-hidden="true" inert>
              {ghosts.map((g) => (
                <div key={g.v.agent.id} className="ui-agtc__slot" style={{ transform: `translate(${g.at.x}px, ${g.at.y}px)`, width: g.w }}>
                  <div className="ui-agtc__card" data-status={g.v.agent.status} data-gone style={{ animationDelay: `${g.delay}ms` }}>
                    <Card
                      agent={g.v.agent}
                      cost={g.v.kids ? branchCost(g.v.agent) : g.v.agent.cost}
                      climbing={false}
                      ms={g.v.agent.started ? (g.v.agent.ended ?? t) - g.v.agent.started : undefined}
                      formatCost={formatCost}
                    />
                  </div>
                </div>
              ))}
            </div>
          </div>
        </div>
      </section>
    </>
  );
}

/* ---------- One card ---------- */

function Card({
  agent: a,
  cost,
  climbing: live,
  ms,
  formatCost,
}: {
  agent: TreeAgent;
  cost?: number;
  climbing: boolean;
  ms?: number;
  formatCost: (n: number) => string;
}) {
  const tools = Array.isArray(a.tools) ? a.tools.filter(Boolean) : [];
  return (
    <>
      <div className="ui-agtc__head">
        <span className="ui-agtc__avatar" aria-hidden="true">
          {typeof a.avatar === "string" ? <img src={a.avatar} alt="" /> : (a.avatar ?? <span className="ui-agtc__initial">{a.name.slice(0, 1)}</span>)}
        </span>
        <span className="ui-agtc__who">
          <span className="ui-agtc__name" dir="auto" title={a.name}>
            {a.name}
          </span>
          {a.model && (
            <span className="ui-agtc__model" dir="auto">
              {a.model}
            </span>
          )}
        </span>
        <Badge status={a.status} />
      </div>
      <p className="ui-agtc__task" dir="auto" title={a.task}>
        {tools.length > 0 && (
          <span className="ui-agtc__tools" aria-hidden="true">
            {tools.slice(0, 4).map((tool, i) => (
              <span key={i} className="ui-agtc__tool">
                {tool}
              </span>
            ))}
          </span>
        )}
        {a.task}
      </p>
      <div className="ui-agtc__foot">
        {cost !== undefined && <Amount className="ui-agtc__cost" text={formatCost(cost)} live={live} />}
        {ms !== undefined && <span className="ui-agtc__time">{took(ms)}</span>}
      </div>
    </>
  );
}

function Amount({ text, live, className }: { text: string; live: boolean; className: string }) {
  return (
    <span className={live ? `${className} ui-agtc__shine` : className} data-text={text}>
      {text}
    </span>
  );
}

function Badge({ status }: { status: TreeAgentStatus }) {
  return (
    <span className="ui-agtc__badge" data-status={status} key={status}>
      {status === "running" ? (
        <span className="ui-agtc__spin" aria-hidden="true" />
      ) : status === "done" ? (
        <TickGlyph />
      ) : status === "failed" ? (
        <AlertGlyph />
      ) : status === "waiting" ? (
        <ClockGlyph />
      ) : status === "stopped" ? (
        <StopGlyph />
      ) : (
        <span className="ui-agtc__queued" aria-hidden="true" />
      )}
      {STATUS[status] ?? status}
    </span>
  );
}

/* ---------- Icons: status glyphs and chevrons are Hugeicons Free (MIT) ---------- */

const Glyph = ({ children, className }: { children: ReactNode; className?: string }) => (
  <svg
    className={className ?? "ui-agtc__glyph"}
    viewBox="0 0 24 24"
    fill="none"
    stroke="currentColor"
    strokeWidth="1.8"
    strokeLinecap="round"
    strokeLinejoin="round"
    aria-hidden="true"
  >
    {children}
  </svg>
);
const TickGlyph = () => (
  <Glyph>
    <path d="M5 14L8.5 17.5L19 6.5" />
  </Glyph>
);
const AlertGlyph = () => (
  <Glyph>
    <path d="M13.9248 21H10.0752C5.44476 21 3.12955 21 2.27636 19.4939C1.42317 17.9879 2.60736 15.9914 4.97574 11.9985L6.90057 8.75333C9.17559 4.91778 10.3131 3 12 3C13.6869 3 14.8244 4.91777 17.0994 8.75332L19.0243 11.9985C21.3926 15.9914 22.5768 17.9879 21.7236 19.4939C20.8704 21 18.5552 21 13.9248 21Z" />
    <path d="M12 9V13" />
    <path d="M12 16.9V17" />
  </Glyph>
);
const ClockGlyph = () => (
  <Glyph>
    <circle cx="12" cy="12" r="9.25" />
    <path d="M12 8V12L14 14" />
  </Glyph>
);
const StopGlyph = () => (
  <Glyph>
    <path d="M4 12C4 8.72077 4 7.08116 4.81382 5.91891C5.1149 5.48891 5.48891 5.1149 5.91891 4.81382C7.08116 4 8.72077 4 12 4C15.2792 4 16.9188 4 18.0811 4.81382C18.5111 5.1149 18.8851 5.48891 19.1862 5.91891C20 7.08116 20 8.72077 20 12C20 15.2792 20 16.9188 19.1862 18.0811C18.8851 18.5111 18.5111 18.8851 18.0811 19.1862C16.9188 20 15.2792 20 12 20C8.72077 20 7.08116 20 5.91891 19.1862C5.48891 18.8851 5.1149 18.5111 4.81382 18.0811C4 16.9188 4 15.2792 4 12Z" />
  </Glyph>
);
const ChevronDown = () => (
  <Glyph className="ui-agtc__chev">
    <path d="M18 9.00005C18 9.00005 13.5811 15 12 15C10.4188 15 6 9 6 9" />
  </Glyph>
);
const ChevronRight = () => (
  <Glyph className="ui-agtc__chev">
    <path d="M9.00005 6C9.00005 6 15 10.4189 15 12C15 13.5812 9 18 9 18" />
  </Glyph>
);
const SparkIcon = () => (
  <svg className="ui-agtc__spark" viewBox="0 0 16 16" aria-hidden="true">
    <path d="M6.5 1.5c.35 2.6 1.9 4.15 4.5 4.5-2.6.35-4.15 1.9-4.5 4.5C6.15 7.9 4.6 6.35 2 6c2.6-.35 4.15-1.9 4.5-4.5Z" />
    <path d="M12.25 9.75c.17 1.25.9 1.98 2.15 2.15-1.25.17-1.98.9-2.15 2.15-.17-1.25-.9-1.98-2.15-2.15 1.25-.17 1.98-.9 2.15-2.15Z" opacity="0.7" />
  </svg>
);

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-agtc */
.ui-agtc {
  --ui-agtc-card: var(--aui-surface, #ffffff);
  --ui-agtc-strong: var(--aui-ink, #000000);
  --ui-agtc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-agtc-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-agtc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-agtc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.27));
  --ui-agtc-line: var(--aui-border, rgba(0, 0, 0, 0.06));
  --ui-agtc-wash: var(--aui-subtle, rgba(0, 0, 0, 0.035));
  --ui-agtc-tile: #ffffff;
  /* The connectors: the soft blue of the Project Flow illustration */
  --ui-agtc-link: #82bcff;
  --ui-agtc-link-muted: rgba(0, 0, 0, 0.12);
  --ui-agtc-blue: #0c74ce;
  --ui-agtc-blue-bg: #e8f2fe;
  --ui-agtc-green: #1e8a4f;
  --ui-agtc-green-bg: #e6f6eb;
  --ui-agtc-red: #d9381e;
  --ui-agtc-red-bg: #fbe8e4;
  --ui-agtc-amber: #b25e00;
  --ui-agtc-amber-bg: #ffefd6;
  --ui-agtc-gray-bg: rgba(0, 0, 0, 0.045);
  --ui-agtc-solid: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-agtc-on-solid: var(--aui-on-primary, #fcfcfc);
  --ui-agtc-shine: rgba(255, 255, 255, 0.85);
  --ui-agtc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.07), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 3px 0 rgba(0, 0, 0, 0.05);
  --ui-agtc-shadow-hover: 0 0 0 0.5px rgba(0, 0, 0, 0.1), 0 2px 4px -1px rgba(0, 0, 0, 0.08), 0 4px 10px -2px rgba(0, 0, 0, 0.06);
  --ui-agtc-shadow-pop: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 4px 8px -2px rgba(0, 0, 0, 0.08), 0 12px 28px -6px rgba(0, 0, 0, 0.14);
  --ui-agtc-ring: 0 0 0 0.5px rgba(0, 0, 0, 0.1), 0 0 0 1.5px var(--ui-agtc-card);
  --ui-agtc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-agtc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  box-sizing: border-box;
  width: 100%;
  max-width: 760px;
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  color: var(--ui-agtc-ink);
  text-align: left;
  -webkit-font-smoothing: antialiased;
}
.ui-agtc *, .ui-agtc *::before, .ui-agtc *::after { box-sizing: border-box; }
:where(.ui-agtc) svg { display: block; flex: none; }
:where(.ui-agtc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
.ui-agtc button:focus-visible { outline: 2px solid var(--ui-agtc-focus); outline-offset: 2px; }
.ui-agtc-sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
.ui-agtc__wrap { position: relative; width: 100%; }

/* The bar: heading on the left, the totals on the right */
.ui-agtc__bar {
  position: relative;
  z-index: 3;
  display: flex;
  align-items: center;
  gap: 12px;
  min-height: 28px;
  margin-bottom: 12px;
  padding-left: 2px;
}
.ui-agtc__heading { display: flex; align-items: center; gap: 8px; min-width: 0; font-size: 14px; font-weight: 500; color: var(--ui-agtc-strong); }
.ui-agtc__heading > span { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-agtc__spark { width: 14px; height: 14px; fill: #3d8bfd; }
.ui-agtc__totals { display: flex; align-items: center; justify-content: flex-end; flex-wrap: wrap; gap: 4px 10px; margin-left: auto; font-variant-numeric: tabular-nums; white-space: nowrap; }
.ui-agtc__count { color: var(--ui-agtc-muted); }
.ui-agtc__count--running { color: var(--ui-agtc-blue); }
.ui-agtc__chip {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  height: 22px;
  padding: 0 6px 0 8px;
  border-radius: 6px;
  font-weight: 500;
  transition: filter 140ms ease, transform 160ms var(--ui-agtc-ease);
  animation: ui-agtc-pop 320ms var(--ui-agtc-ease) both;
}
.ui-agtc__chip:active { transform: scale(0.97); }
.ui-agtc__chip--waiting { background: var(--ui-agtc-amber-bg); color: var(--ui-agtc-amber); }
.ui-agtc__chip--failed { background: var(--ui-agtc-red-bg); color: var(--ui-agtc-red); }
.ui-agtc__chip:hover { filter: brightness(0.97); }
.ui-agtc__chip .ui-agtc__chev { width: 12px; height: 12px; transition: transform 240ms var(--ui-agtc-ease); }
.ui-agtc__chip[aria-expanded="true"] .ui-agtc__chev { transform: rotate(180deg); }
.ui-agtc__total { margin-left: 10px; font-weight: 500; color: var(--ui-agtc-strong); }

/* The window behind "needs you" and "failed" */
.ui-agtc__pop {
  position: absolute;
  top: calc(100% + 6px);
  right: 0;
  width: 300px;
  max-width: calc(100% - 8px);
  max-height: 360px;
  overflow-y: auto;
  border-radius: 10px;
  background: var(--ui-agtc-card);
  box-shadow: var(--ui-agtc-shadow-pop);
  outline: none;
  transform-origin: top right;
  animation: ui-agtc-drop 240ms var(--ui-agtc-ease) both;
}
.ui-agtc__ask { padding: 12px 12px 12px 14px; }
.ui-agtc__ask + .ui-agtc__ask { border-top: 0.5px solid var(--ui-agtc-line); }
.ui-agtc__ask-head { display: flex; align-items: center; gap: 8px; min-width: 0; }
.ui-agtc__ask-icon { display: grid; place-items: center; flex: none; width: 20px; height: 20px; border-radius: 6px; }
.ui-agtc__ask[data-kind="waiting"] .ui-agtc__ask-icon { background: var(--ui-agtc-amber-bg); color: var(--ui-agtc-amber); }
.ui-agtc__ask[data-kind="failed"] .ui-agtc__ask-icon { background: var(--ui-agtc-red-bg); color: var(--ui-agtc-red); }
.ui-agtc__ask-icon .ui-agtc__glyph { width: 13px; height: 13px; }
.ui-agtc__ask-name { flex: none; font-weight: 500; color: var(--ui-agtc-strong); }
.ui-agtc__ask-task { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-size: 12px; color: var(--ui-agtc-muted); }
.ui-agtc__ask-text { margin: 4px 0 0 28px; color: var(--ui-agtc-text); white-space: pre-line; overflow-wrap: anywhere; }
.ui-agtc__ask-actions { display: flex; justify-content: flex-end; gap: 6px; margin-top: 10px; }
.ui-agtc__btn {
  display: inline-flex;
  align-items: center;
  height: 28px;
  padding: 0 10px;
  border-radius: 6px;
  background: var(--ui-agtc-card);
  box-shadow: var(--ui-agtc-shadow);
  font-weight: 500;
  color: var(--ui-agtc-strong);
  transition: box-shadow 140ms ease, background-color 140ms ease, transform 160ms var(--ui-agtc-ease);
}
.ui-agtc__btn:hover { box-shadow: var(--ui-agtc-shadow-hover); }
.ui-agtc__btn:active { transform: scale(0.97); }
:where(.ui-agtc) .ui-agtc__btn--primary { background: var(--ui-agtc-solid); box-shadow: none; color: var(--ui-agtc-on-solid); }
.ui-agtc__btn--primary:hover { box-shadow: none; opacity: 0.9; }

/* The canvas: cards placed by the layout, connectors drawn under them */
.ui-agtc__canvas { position: relative; transition: height 520ms var(--ui-agtc-ease); }
.ui-agtc__links { position: absolute; inset: 0; width: 100%; height: 100%; overflow: visible; pointer-events: none; }
.ui-agtc__link { fill: none; stroke: var(--ui-agtc-link); stroke-width: 1.5; stroke-linejoin: round; transition: stroke 300ms ease; }
.ui-agtc__link[data-muted] { stroke: var(--ui-agtc-link-muted); }
.ui-agtc__link[data-new] { stroke-dasharray: 1; stroke-dashoffset: 1; animation: ui-agtc-draw 380ms var(--ui-agtc-ease) forwards; }
.ui-agtc__link[data-gone] { stroke-dasharray: 1; stroke-dashoffset: 0; animation: ui-agtc-retract 300ms ease-in forwards; }
.ui-agtc__dot { fill: var(--ui-agtc-card); stroke: var(--ui-agtc-link); stroke-width: 1.5; transition: stroke 300ms ease; }
.ui-agtc__dot[data-muted] { stroke: var(--ui-agtc-link-muted); }
.ui-agtc__tree, .ui-agtc__ghosts { position: absolute; inset: 0 auto auto 0; }
.ui-agtc__slot { position: absolute; top: 0; left: 0; outline: none; border-radius: 10px; }
.ui-agtc__slot:focus-visible > .ui-agtc__card { outline: 2px solid var(--ui-agtc-focus); outline-offset: 2px; }

/* One card: who, status, tools and task, then cost and time */
.ui-agtc__card {
  position: relative;
  display: flex;
  flex-direction: column;
  padding: 10px 10px 6px;
  border-radius: 10px;
  background: var(--ui-agtc-card);
  box-shadow: var(--ui-agtc-shadow);
  transition: box-shadow 160ms ease, opacity 300ms ease;
}
.ui-agtc__card[data-new] { animation: ui-agtc-rise 420ms var(--ui-agtc-ease) both; }
.ui-agtc__card[data-gone] { animation: ui-agtc-leave 300ms ease-in both; }
.ui-agtc__card[data-clickable] { cursor: pointer; }
@media (hover: hover) {
  .ui-agtc__card[data-clickable]:hover { box-shadow: var(--ui-agtc-shadow-hover); }
}
.ui-agtc__card[data-muted] .ui-agtc__head,
.ui-agtc__card[data-muted] .ui-agtc__task,
.ui-agtc__card[data-muted] .ui-agtc__foot { opacity: 0.55; }

.ui-agtc__head { display: flex; align-items: flex-start; gap: 8px; min-width: 0; min-height: 30px; }
.ui-agtc__avatar {
  display: grid;
  place-items: center;
  flex: none;
  width: 22px;
  height: 22px;
  margin-top: 3px;
  overflow: hidden;
  border-radius: 6px;
  background: var(--ui-agtc-tile);
  box-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.1), 0 1px 1px rgba(0, 0, 0, 0.04);
}
.ui-agtc__avatar > svg, .ui-agtc__avatar > img { width: 14px; height: 14px; }
.ui-agtc__initial { font-size: 11px; font-weight: 600; color: var(--ui-agtc-text); }
.ui-agtc__who { display: grid; flex: 1; min-width: 0; }
.ui-agtc__name { overflow: hidden; font-size: 14px; font-weight: 500; line-height: 16px; color: var(--ui-agtc-strong); white-space: nowrap; text-overflow: ellipsis; }
.ui-agtc__model { overflow: hidden; font-size: 11px; line-height: 14px; color: var(--ui-agtc-muted); white-space: nowrap; text-overflow: ellipsis; }

.ui-agtc__badge {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  flex: none;
  height: 18px;
  padding: 0 6px 0 5px;
  border-radius: 4px;
  font-size: 11px;
  font-weight: 500;
  line-height: 18px;
  white-space: nowrap;
  animation: ui-agtc-pop 320ms var(--ui-agtc-ease) both;
}
.ui-agtc__badge .ui-agtc__glyph { width: 11px; height: 11px; stroke-width: 2; }
.ui-agtc__badge[data-status="running"] { background: var(--ui-agtc-blue-bg); color: var(--ui-agtc-blue); }
.ui-agtc__badge[data-status="done"] { background: var(--ui-agtc-green-bg); color: var(--ui-agtc-green); }
.ui-agtc__badge[data-status="failed"] { background: var(--ui-agtc-red-bg); color: var(--ui-agtc-red); }
.ui-agtc__badge[data-status="waiting"] { background: var(--ui-agtc-amber-bg); color: var(--ui-agtc-amber); }
.ui-agtc__badge[data-status="queued"], .ui-agtc__badge[data-status="stopped"] { background: var(--ui-agtc-gray-bg); color: var(--ui-agtc-muted); }
.ui-agtc__spin {
  width: 10px;
  height: 10px;
  border-radius: 50%;
  border: 1.5px solid color-mix(in srgb, currentColor 25%, transparent);
  border-top-color: currentColor;
  border-right-color: currentColor;
  animation: ui-agtc-spin 900ms linear infinite;
}
.ui-agtc__queued { width: 4px; height: 4px; margin: 0 1px; border-radius: 50%; background: currentColor; }

.ui-agtc__task {
  display: -webkit-box;
  min-height: 32px;
  margin: 8px 0 0;
  overflow: hidden;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
  font-size: 12.5px;
  line-height: 16px;
  color: var(--ui-agtc-text);
  overflow-wrap: anywhere;
}
.ui-agtc__tools { display: inline-flex; vertical-align: -3px; margin-right: 6px; }
.ui-agtc__tool {
  display: inline-grid;
  place-items: center;
  width: 14px;
  height: 14px;
  overflow: hidden;
  border-radius: 4px;
  background: var(--ui-agtc-tile);
  box-shadow: var(--ui-agtc-ring);
}
.ui-agtc__tool + .ui-agtc__tool { margin-left: -2px; }
.ui-agtc__tool > svg, .ui-agtc__tool > img { width: 10px; height: 10px; }

.ui-agtc__foot { display: flex; align-items: center; height: 20px; margin-top: 6px; padding-right: 36px; font-size: 11.5px; font-variant-numeric: tabular-nums; white-space: nowrap; }
.ui-agtc__cost { position: relative; font-size: 12px; font-weight: 500; color: var(--ui-agtc-strong); }
.ui-agtc__time { color: var(--ui-agtc-muted); }
.ui-agtc__cost + .ui-agtc__time::before { content: "·"; content: "·" / ""; margin: 0 4px; }
.ui-agtc__fold {
  position: absolute;
  right: 6px;
  bottom: 6px;
  display: inline-flex;
  align-items: center;
  gap: 2px;
  height: 20px;
  padding: 0 3px 0 5px;
  border-radius: 5px;
  font-size: 11.5px;
  color: var(--ui-agtc-muted);
  font-variant-numeric: tabular-nums;
  transition: background-color 140ms ease, color 140ms ease;
}
.ui-agtc__fold:hover { background: var(--ui-agtc-wash); color: var(--ui-agtc-ink); }
.ui-agtc__fold .ui-agtc__chev { width: 12px; height: 12px; }

/* Costs that still climb carry a light shimmer */
.ui-agtc__shine { position: relative; }
.ui-agtc__shine::after {
  content: attr(data-text);
  content: attr(data-text) / "";
  position: absolute;
  inset: 0;
  white-space: nowrap;
  color: transparent;
  background: linear-gradient(90deg, transparent 30%, var(--ui-agtc-shine) 50%, transparent 70%) 100% 0 / 300% 100% no-repeat;
  -webkit-background-clip: text;
  background-clip: text;
  animation: ui-agtc-sweep 2s linear infinite;
  pointer-events: none;
}

@keyframes ui-agtc-rise {
  from { opacity: 0; transform: translateY(10px) scale(0.98); filter: blur(2px); }
  to { opacity: 1; transform: none; filter: none; }
}
@keyframes ui-agtc-leave {
  to { opacity: 0; transform: translateY(-6px) scale(0.98); filter: blur(2px); }
}
@keyframes ui-agtc-pop {
  from { opacity: 0; transform: scale(0.9); }
  to { opacity: 1; transform: none; }
}
@keyframes ui-agtc-drop {
  from { opacity: 0; transform: translateY(-4px) scale(0.98); }
  to { opacity: 1; transform: none; }
}
@keyframes ui-agtc-draw { to { stroke-dashoffset: 0; } }
@keyframes ui-agtc-retract { to { stroke-dashoffset: 1; } }
@keyframes ui-agtc-spin { to { transform: rotate(360deg); } }
@keyframes ui-agtc-sweep {
  from { background-position: 100% 0; }
  to { background-position: 0% 0; }
}

/* Touch screens: bigger targets */
@media (pointer: coarse) {
  .ui-agtc__chip { height: 30px; padding: 0 8px 0 10px; }
  .ui-agtc__btn { height: 36px; padding: 0 14px; }
  .ui-agtc__fold { height: 28px; padding: 0 6px 0 8px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-agtc *, .ui-agtc *::after { animation-duration: 1ms !important; animation-delay: 0ms !important; animation-iteration-count: 1 !important; transition-duration: 1ms !important; }
  .ui-agtc__shine::after { display: none; }
  .ui-agtc__spin { border-color: currentColor; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-agtc {
  --ui-agtc-card: var(--aui-surface, #1c1c1f);
  --ui-agtc-strong: var(--aui-ink, #ffffff);
  --ui-agtc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-agtc-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-agtc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-agtc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.3));
  --ui-agtc-line: var(--aui-border, rgba(255, 255, 255, 0.08));
  --ui-agtc-wash: var(--aui-subtle, rgba(255, 255, 255, 0.05));
  --ui-agtc-tile: #232326;
  --ui-agtc-link: #3d93f0;
  --ui-agtc-link-muted: rgba(255, 255, 255, 0.16);
  --ui-agtc-blue: #6cb2ff;
  --ui-agtc-blue-bg: rgba(43, 132, 255, 0.2);
  --ui-agtc-green: #5fc88a;
  --ui-agtc-green-bg: rgba(68, 190, 120, 0.16);
  --ui-agtc-red: #ff8a7a;
  --ui-agtc-red-bg: rgba(255, 99, 82, 0.16);
  --ui-agtc-amber: #f2a54a;
  --ui-agtc-amber-bg: rgba(242, 150, 46, 0.18);
  --ui-agtc-gray-bg: rgba(255, 255, 255, 0.07);
  --ui-agtc-solid: var(--aui-primary, rgba(255, 255, 255, 0.9));
  --ui-agtc-on-solid: var(--aui-on-primary, #161618);
  --ui-agtc-shine: rgba(28, 28, 31, 0.8);
  --ui-agtc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-agtc-shadow-hover: 0 0 0 0.5px rgba(255, 255, 255, 0.16), 0 4px 12px -2px rgba(0, 0, 0, 0.5);
  --ui-agtc-shadow-pop: 0 0 0 0.5px rgba(255, 255, 255, 0.12), 0 12px 28px -6px rgba(0, 0, 0, 0.6);
  --ui-agtc-ring: 0 0 0 0.5px rgba(255, 255, 255, 0.12), 0 0 0 1.5px var(--ui-agtc-card);
  --ui-agtc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
`;
