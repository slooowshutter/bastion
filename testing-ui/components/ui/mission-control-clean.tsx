"use client";

import {
  useCallback,
  useEffect,
  useId,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
  type KeyboardEvent as ReactKeyboardEvent,
  type ReactNode,
} from "react";

/*
 * Mission Control (Clean) – all agents at a glance, in a single self-contained file.
 * On top, "Since you looked": a curve of everything that happened since your last visit, one dot per event –
 * done, waiting on you or failed – with the counts beside it. In the middle, the fleet: every lead agent as a card,
 * the open one joined to its sub-agents by a line. On the side, what needs you: questions to answer and failures
 * to retry, each opening into its answer buttons. One filter – All, Running, Needs you, Failed – narrows all three.
 * An answer from anywhere changes the agent everywhere at once and holds until your data catches up.
 * Clean style: flat white cards on hairline shadows; the inbox sits on a faint wash with quiet status lines.
 * The styles are injected below, so no extra files are needed.
 */

/* ---------- Types ---------- */

export type MissionStatus = "running" | "waiting" | "failed" | "done" | "idle";

export type MissionAgent = {
  id: string;
  name: string;
  /** Shown under the name – Claude, GPT and Gemini models also get their mark */
  model?: string;
  /** Replaces the model mark in the tile */
  avatar?: ReactNode;
  status: MissionStatus;
  /** What it works on */
  task: string;
  /** A waiting agent's question – lands in the inbox */
  ask?: string;
  /** A failed agent's error – lands in the inbox */
  error?: string;
  /** Spend so far, in dollars – a lead's cost includes its sub-agents */
  cost?: number;
  /** When it started (epoch ms) – the card counts its running time from here */
  started?: number;
  /** When it finished (epoch ms) */
  ended?: number;
  /** Apps it works with – "slack", "notion", "github", "stripe", "figma", "linear", "hubspot", "gmail" or your own marks */
  tools?: (string | ReactNode)[];
  /** Sub-agents it started */
  children?: MissionAgent[];
};

export type MissionEvent = {
  id: string;
  /** Id of the agent it belongs to */
  agent: string;
  /** When it happened (epoch ms) */
  at: number;
  kind: "done" | "needs" | "failed";
  title: string;
  detail?: string;
  logo?: ReactNode;
  /** Several things at once – the curve rises higher */
  count?: number;
};

export type MissionFilter = "all" | "running" | "waiting" | "failed";

export type MissionControlProps = {
  /** The lead agents with their sub-agents */
  agents: MissionAgent[];
  /** What happened since you looked */
  events: MissionEvent[];
  /** When you last looked (epoch ms) – the curve starts here */
  since: number;
  /** The clock for running times and the end of the curve – defaults to now */
  now?: number;
  /** Controlled filter */
  filter?: MissionFilter;
  /** Uncontrolled start */
  defaultFilter?: MissionFilter;
  onFilterChange?: (filter: MissionFilter) => void;
  /** An answer to a waiting agent – update its status in your data */
  onApprove?: (agent: MissionAgent) => void;
  onReject?: (agent: MissionAgent) => void;
  /** Retry for a failed agent */
  onRetry?: (agent: MissionAgent) => void;
  /** Dismiss for a failed agent, from its card in the fleet – it then counts as done */
  onDismiss?: (agent: MissionAgent) => void;
  /** Heading above it all */
  title?: string;
  className?: string;
};

/* ---------- Helpers ---------- */

const FILTERS: { value: MissionFilter; label: string }[] = [
  { value: "all", label: "All" },
  { value: "running", label: "Running" },
  { value: "waiting", label: "Needs you" },
  { value: "failed", label: "Failed" },
];
const reduced = () => typeof window !== "undefined" && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const clockTime = (t: number) => new Intl.DateTimeFormat("en-US", { hour: "numeric", minute: "2-digit" }).format(t);
// 1_628_000 → "27m 08s", 2h → "2h 05m"
const span = (ms: number) => {
  const s = Math.max(0, Math.floor(ms / 1000));
  if (s < 60) return `${s}s`;
  const m = Math.floor(s / 60);
  if (m < 60) return `${m}m ${String(s % 60).padStart(2, "0")}s`;
  return `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, "0")}m`;
};
// The "45m" badge: minutes, then hours
const ago = (ms: number) => {
  const m = Math.max(0, Math.round(ms / 60_000));
  return m < 60 ? `${m}m` : `${Math.floor(m / 60)}h${m % 60 ? ` ${m % 60}m` : ""}`;
};
const money = (n = 0) => `$${n.toFixed(2)}`;
const matches = (status: MissionStatus, f: MissionFilter) =>
  f === "all" || (f === "running" && status === "running") || (f === "waiting" && (status === "waiting" || status === "failed")) || (f === "failed" && status === "failed");

/** Digits that roll in when they change */
function Roll({ text, className }: { text: string; className?: string }) {
  return (
    <span className={["ui-mscc__roll", className].filter(Boolean).join(" ")} aria-label={text}>
      {text.split("").map((ch, i) => (
        <span key={`${i}-${ch}`} aria-hidden="true" className={/\d/.test(ch) ? "ui-mscc__digit" : undefined}>
          {ch}
        </span>
      ))}
    </span>
  );
}

/* A clock that ticks once a second unless `now` is given */
function useClock(now?: number) {
  const [tick, setTick] = useState(() => Date.now());
  useEffect(() => {
    if (now != null) return;
    const t = window.setInterval(() => setTick(Date.now()), 1000);
    return () => window.clearInterval(t);
  }, [now]);
  return now ?? tick;
}

/* ---------- Component ---------- */

type Answer = { status: MissionStatus; from: MissionStatus };

export function MissionControl({
  agents,
  events,
  since,
  now: nowProp,
  filter: filterProp,
  defaultFilter = "all",
  onFilterChange,
  onApprove,
  onReject,
  onRetry,
  onDismiss,
  title = "Mission control",
  className,
}: MissionControlProps) {
  const uid = useId().replace(/[^a-zA-Z0-9_-]/g, "");
  const now = useClock(nowProp);
  const [filterState, setFilterState] = useState<MissionFilter>(defaultFilter);
  const filter = filterProp ?? filterState;
  const setFilter = (f: MissionFilter) => {
    if (filterProp === undefined) setFilterState(f);
    onFilterChange?.(f);
  };

  // Answers hold until the agent's status changes in your data
  const [answers, setAnswers] = useState<Record<string, Answer>>({});
  const [said, setSaid] = useState("");
  const statusOf = useCallback(
    (a: MissionAgent): MissionStatus => {
      const x = answers[a.id];
      return x && x.from === a.status ? x.status : a.status;
    },
    [answers],
  );
  const answer = (a: MissionAgent, kind: "approve" | "reject" | "retry" | "dismiss") => {
    const next: MissionStatus = kind === "approve" || kind === "retry" ? "running" : "done";
    setAnswers((s) => ({ ...s, [a.id]: { status: next, from: a.status } }));
    setSaid(`${kind === "approve" ? "Approved" : kind === "reject" ? "Rejected" : kind === "retry" ? "Retrying" : "Dismissed"} ${a.name}`);
    if (kind === "approve") onApprove?.(a);
    else if (kind === "reject") onReject?.(a);
    else if (kind === "retry") onRetry?.(a);
    else onDismiss?.(a);
  };

  // Every agent, flat, with its lead
  const flat = useMemo(() => {
    const out: { agent: MissionAgent; lead: MissionAgent; depth: number }[] = [];
    const walk = (a: MissionAgent, lead: MissionAgent, depth: number) => {
      out.push({ agent: a, lead, depth });
      a.children?.forEach((c) => walk(c, lead, depth + 1));
    };
    agents.forEach((a) => walk(a, a, 0));
    return out;
  }, [agents]);
  const byId = useMemo(() => new Map(flat.map((f) => [f.agent.id, f])), [flat]);

  const counts = {
    all: flat.length,
    running: flat.filter((f) => statusOf(f.agent) === "running").length,
    waiting: flat.filter((f) => ["waiting", "failed"].includes(statusOf(f.agent))).length,
    failed: flat.filter((f) => statusOf(f.agent) === "failed").length,
  };

  // An event whose question was answered or whose failure was handled counts as done
  const kindOf = (e: MissionEvent): MissionEvent["kind"] => {
    const f = byId.get(e.agent);
    if (!f || e.kind === "done") return e.kind;
    const st = statusOf(f.agent);
    if (e.kind === "needs" && st !== "waiting") return "done";
    if (e.kind === "failed" && st !== "failed") return "done";
    return e.kind;
  };
  const shownEvents = events.filter((e) => {
    const f = byId.get(e.agent);
    return e.at >= since && e.at <= now + 60_000 && (!f || matches(statusOf(f.agent), filter));
  });

  // Pointing at a dot narrows everything to its agent
  const [spot, setSpot] = useState<string | null>(null);
  const spotLead = spot ? byId.get(spot)?.lead.id : undefined;

  // The inbox: waiting and failed agents, in fleet order
  const inbox = flat.filter((f) => ["waiting", "failed"].includes(statusOf(f.agent)) && matches(statusOf(f.agent), filter)).map((f) => f.agent);
  const askedAt = (a: MissionAgent) => {
    const e = events.filter((x) => x.agent === a.id && x.kind !== "done").sort((x, y) => y.at - x.at)[0];
    return e?.at ?? a.started;
  };

  // A filter keeps the row as tall as it was with everything shown
  const row = useRef<HTMLDivElement>(null);
  const [rowMin, setRowMin] = useState<number>();
  useLayoutEffect(() => {
    const el = row.current;
    if (!el || typeof ResizeObserver === "undefined") return;
    const ro = new ResizeObserver(() => {
      if (filter === "all") setRowMin(el.offsetHeight);
    });
    ro.observe(el);
    return () => ro.disconnect();
  }, [filter]);

  return (
    <section className={["ui-mscc", className].filter(Boolean).join(" ")} aria-labelledby={`${uid}-title`} data-spot={spot ? true : undefined}>
      <style href="ui-mission-control-clean" precedence="default">
        {css}
      </style>

      <header className="ui-mscc__top">
        <h2 className="ui-mscc__title" id={`${uid}-title`}>
          {title}
        </h2>
        <Filter value={filter} counts={counts} onChange={setFilter} />
      </header>

      <Since
        uid={uid}
        events={shownEvents}
        since={since}
        now={now}
        kindOf={kindOf}
        spot={spot}
        onSpot={setSpot}
        logoOf={(e) => e.logo}
      />

      <div className="ui-mscc__row" ref={row} style={filter !== "all" && rowMin ? { minHeight: rowMin } : undefined}>
        <Fleet
          uid={uid}
          agents={agents}
          filter={filter}
          now={now}
          statusOf={statusOf}
          spot={spot}
          spotLead={spotLead}
          onAnswer={answer}
        />
        <Inbox
          uid={uid}
          items={inbox}
          now={now}
          statusOf={statusOf}
          askedAt={askedAt}
          spot={spot}
          onAnswer={answer}
          running={counts.running}
          said={said}
        />
      </div>
    </section>
  );
}

/* ---------- Filter: a radio group ---------- */

function Filter({ value, counts, onChange }: { value: MissionFilter; counts: Record<MissionFilter, number>; onChange: (f: MissionFilter) => void }) {
  const refs = useRef<(HTMLButtonElement | null)[]>([]);
  const at = FILTERS.findIndex((f) => f.value === value);
  const go = (i: number) => {
    const n = (i + FILTERS.length) % FILTERS.length;
    onChange(FILTERS[n].value);
    refs.current[n]?.focus();
  };
  return (
    <div
      className="ui-mscc__filter"
      role="radiogroup"
      aria-label="Show agents"
      onKeyDown={(e) => {
        if (e.key === "ArrowRight" || e.key === "ArrowDown") go(at + 1);
        else if (e.key === "ArrowLeft" || e.key === "ArrowUp") go(at - 1);
        else if (e.key === "Home") go(0);
        else if (e.key === "End") go(FILTERS.length - 1);
        else return;
        e.preventDefault();
      }}
    >
      {FILTERS.map((f, i) => (
        <button
          key={f.value}
          ref={(el) => {
            refs.current[i] = el;
          }}
          type="button"
          role="radio"
          aria-checked={value === f.value}
          aria-label={`${f.label} ${counts[f.value]}`}
          tabIndex={value === f.value ? 0 : -1}
          className="ui-mscc__filter-opt"
          onClick={() => onChange(f.value)}
        >
          <span>{f.label}</span>
          <span className="ui-mscc__filter-count">{counts[f.value]}</span>
        </button>
      ))}
    </div>
  );
}

/* ---------- Since you looked: the curve ---------- */

const W = 1000;
const H = 100;

function Since({
  uid,
  events,
  since,
  now,
  kindOf,
  spot,
  onSpot,
  logoOf,
}: {
  uid: string;
  events: MissionEvent[];
  since: number;
  now: number;
  kindOf: (e: MissionEvent) => MissionEvent["kind"];
  spot: string | null;
  onSpot: (agent: string | null) => void;
  logoOf: (e: MissionEvent) => ReactNode;
}) {
  const total = Math.max(60_000, now - since);
  const x = (t: number) => ((t - since) / total) * W;
  const sigma = total * 0.028;
  const amp = (e: MissionEvent) => Math.sqrt(Math.max(1, e.count ?? 1));
  const level = (t: number) => events.reduce((s, e) => s + amp(e) * Math.exp(-((t - e.at) ** 2) / (2 * sigma * sigma)), 0);
  const samples = 160;
  const values = Array.from({ length: samples + 1 }, (_, i) => level(since + (total * i) / samples));
  const peak = Math.max(1.6, ...values);
  const y = (v: number) => H - 4 - (v / peak) * (H - 16);
  const pts = values.map((v, i) => [(W * i) / samples, y(v)] as const);
  // A smooth line through the samples (Catmull-Rom as cubic Béziers)
  let d = `M ${pts[0][0].toFixed(1)} ${pts[0][1].toFixed(2)}`;
  for (let i = 0; i < pts.length - 1; i++) {
    const p0 = pts[Math.max(0, i - 1)];
    const p1 = pts[i];
    const p2 = pts[i + 1];
    const p3 = pts[Math.min(pts.length - 1, i + 2)];
    const c1 = [p1[0] + (p2[0] - p0[0]) / 6, p1[1] + (p2[1] - p0[1]) / 6];
    const c2 = [p2[0] - (p3[0] - p1[0]) / 6, p2[1] - (p3[1] - p1[1]) / 6];
    d += ` C ${c1[0].toFixed(1)} ${c1[1].toFixed(2)} ${c2[0].toFixed(1)} ${c2[1].toFixed(2)} ${p2[0].toFixed(1)} ${p2[1].toFixed(2)}`;
  }
  const area = `${d} L ${W} ${H} L 0 ${H} Z`;

  const done = events.filter((e) => kindOf(e) === "done").length;
  const needs = events.filter((e) => kindOf(e) === "needs").length;
  const failed = events.filter((e) => kindOf(e) === "failed").length;

  const plot = useRef<HTMLDivElement>(null);
  const [hover, setHover] = useState<{ x: number; event?: MissionEvent } | null>(null);
  const onMove = (clientX: number) => {
    const el = plot.current;
    if (!el) return;
    const r = el.getBoundingClientRect();
    const px = Math.min(Math.max(0, clientX - r.left), r.width);
    let best: MissionEvent | undefined;
    let dist = 14;
    for (const e of events) {
      const ex = (x(e.at) / W) * r.width;
      if (Math.abs(ex - px) < dist) {
        dist = Math.abs(ex - px);
        best = e;
      }
    }
    setHover({ x: best ? (x(best.at) / W) * 100 : (px / r.width) * 100, event: best });
    onSpot(best ? best.agent : null);
  };

  const describe = `${events.length} ${events.length === 1 ? "event" : "events"} since ${clockTime(since)}: ${done} done, ${needs} need you, ${failed} failed`;

  return (
    <div className="ui-mscc__since-tray">
      <section className="ui-mscc__since" aria-labelledby={`${uid}-since`} aria-describedby={`${uid}-curve`}>
        <p className="ui-mscc__sr" id={`${uid}-curve`}>
          {describe}
        </p>
        <header className="ui-mscc__since-head">
          <div>
            <h2 className="ui-mscc__since-title" id={`${uid}-since`}>
              Since you looked
            </h2>
            <p className="ui-mscc__since-sub">
              <span>Since {clockTime(since)}</span>
              <span className="ui-mscc__pill">{ago(now - since)}</span>
            </p>
          </div>
          <ul className="ui-mscc__summary" aria-label="Summary">
            <li>
              <CheckIcon />
              <b>{done}</b> done
            </li>
            <li>
              <PersonIcon />
              <b>{needs}</b> need you
            </li>
            <li>
              <AlertIcon />
              <b>{failed}</b> failed
            </li>
          </ul>
        </header>

        <div
          ref={plot}
          className="ui-mscc__plot"
          aria-hidden="true"
          onPointerMove={(e) => onMove(e.clientX)}
          onPointerLeave={() => {
            setHover(null);
            onSpot(null);
          }}
        >
          <svg className="ui-mscc__chart" viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none">
            <defs>
              <linearGradient id={`${uid}-fill`} x1="0" y1="0" x2="0" y2="1">
                <stop offset="0" className="ui-mscc__fill-top" />
                <stop offset="1" className="ui-mscc__fill-bottom" />
              </linearGradient>
            </defs>
            {[0, 0.25, 0.5, 0.75, 1].map((g) => (
              <line key={g} className="ui-mscc__grid" x1="0" x2={W} y1={g * (H - 0.5) + 0.25} y2={g * (H - 0.5) + 0.25} vectorEffect="non-scaling-stroke" />
            ))}
            <path className="ui-mscc__area" d={area} style={{ d: `path("${area}")` } as CSSProperties} fill={`url(#${uid}-fill)`} />
            <path className="ui-mscc__line" d={d} style={{ d: `path("${d}")` } as CSSProperties} vectorEffect="non-scaling-stroke" />
          </svg>
          {hover && <span className="ui-mscc__cursor" style={{ left: `${hover.x}%` }} />}
          {events.map((e) => {
            const k = kindOf(e);
            const vx = (x(e.at) / W) * 100;
            const vy = (y(level(e.at)) / H) * 100;
            return (
              <span
                key={e.id}
                className="ui-mscc__dot"
                data-kind={k}
                data-on={hover?.event?.id === e.id || undefined}
                data-dim={spot && spot !== e.agent ? true : undefined}
                style={{ left: `${vx}%`, top: `${vy}%` }}
              />
            );
          })}
          {hover?.event && (
            <span className="ui-mscc__tip" style={{ left: `${hover.x}%`, top: `${(y(level(hover.event.at)) / H) * 100}%` }} data-edge={hover.x > 82 ? "end" : hover.x < 18 ? "start" : undefined}>
              {logoOf(hover.event) && <span className="ui-mscc__tip-logo">{logoOf(hover.event)}</span>}
              {clockTime(hover.event.at)} · {hover.event.title}
            </span>
          )}
        </div>
        <div className="ui-mscc__axis" aria-hidden="true">
          <span>{clockTime(since)}</span>
          <span>{clockTime(now)}</span>
        </div>
      </section>
    </div>
  );
}

/* ---------- The fleet ---------- */

function Fleet({
  uid,
  agents,
  filter,
  now,
  statusOf,
  spot,
  spotLead,
  onAnswer,
}: {
  uid: string;
  agents: MissionAgent[];
  filter: MissionFilter;
  now: number;
  statusOf: (a: MissionAgent) => MissionStatus;
  spot: string | null;
  spotLead?: string;
  onAnswer: (a: MissionAgent, kind: "approve" | "reject" | "retry" | "dismiss") => void;
}) {
  const leads = agents.filter((l) => matches(statusOf(l), filter) || l.children?.some((c) => matches(statusOf(c), filter)));
  const [openState, setOpen] = useState<string | null>(() => agents.find((a) => a.children?.length)?.id ?? agents[0]?.id ?? null);
  const open = spotLead ?? (leads.some((l) => l.id === openState) ? openState : (leads[0]?.id ?? null));
  const lead = leads.find((l) => l.id === open);
  const kids = (lead?.children ?? []).filter((c) => matches(statusOf(c), filter));

  const all = agents.flatMap((a) => a.children ?? []);
  const subs = all.filter((c) => matches(statusOf(c), filter)).length;
  const everyone = [...agents, ...all];
  const running = everyone.filter((a) => statusOf(a) === "running").length;
  const waiting = everyone.filter((a) => statusOf(a) === "waiting").length;
  const cost = agents.reduce((s, a) => s + (a.cost ?? 0), 0);

  // Connectors: from the open lead's right edge to every sub-agent, redrawn as the cards move
  const box = useRef<HTMLDivElement>(null);
  const [paths, setPaths] = useState<{ d: string; node: [number, number] } | null>(null);
  useLayoutEffect(() => {
    const el = box.current;
    if (!el) return;
    let raf = 0;
    const measure = () => {
      const from = el.querySelector<HTMLElement>(`[data-lead="${open}"]`);
      const tos = [...el.querySelectorAll<HTMLElement>("[data-sub]")];
      if (!from || !tos.length || getComputedStyle(el).getPropertyValue("--ui-mscc-side").trim() !== "1") {
        setPaths(null);
        return;
      }
      const b = el.getBoundingClientRect();
      const f = from.getBoundingClientRect();
      const x0 = f.right - b.left;
      const y0 = f.top - b.top + f.height / 2;
      let d = "";
      for (const t of tos) {
        const r = t.getBoundingClientRect();
        const x1 = r.left - b.left;
        const y1 = r.top - b.top + 26;
        const mid = x0 + (x1 - x0) * 0.5;
        const dy = y1 - y0;
        const rr = Math.min(10, Math.abs(dy) / 2, (x1 - x0) / 2);
        if (Math.abs(dy) < 1) d += `M${x0} ${y0}H${x1}`;
        else {
          const s = Math.sign(dy);
          d += `M${x0} ${y0}H${mid - rr}Q${mid} ${y0} ${mid} ${y0 + s * rr}V${y1 - s * rr}Q${mid} ${y1} ${mid + rr} ${y1}H${x1}`;
        }
      }
      setPaths({ d, node: [x0, y0] });
    };
    const loop = () => {
      measure();
      raf = requestAnimationFrame(loop);
    };
    // Follow the cards every frame for a moment after anything changes, then rest
    loop();
    const stop = window.setTimeout(() => cancelAnimationFrame(raf), 700);
    const ro = typeof ResizeObserver !== "undefined" ? new ResizeObserver(() => measure()) : null;
    ro?.observe(el);
    return () => {
      cancelAnimationFrame(raf);
      window.clearTimeout(stop);
      ro?.disconnect();
    };
  }, [open, kids.length, filter, leads.length, statusOf]);

  return (
    <section className="ui-mscc__fleet" aria-labelledby={`${uid}-fleet`}>
      <header className="ui-mscc__fleet-head">
        <Sparkle className="ui-mscc__fleet-icon" />
        <h3 className="ui-mscc__fleet-title" id={`${uid}-fleet`}>
          Agents
        </h3>
        <p className="ui-mscc__fleet-stats">
          <span>
            {leads.length} {leads.length === 1 ? "agent" : "agents"} / {subs} sub-agents
          </span>
          <span>{running} running</span>
          <span>{waiting} needs you</span>
          <Roll className="ui-mscc__fleet-cost" text={money(cost)} />
        </p>
      </header>
      <div className="ui-mscc__tree" ref={box} data-spot={spot ? true : undefined}>
        {paths && (
          <svg className="ui-mscc__links" aria-hidden="true">
            <path key={`${open}-${kids.length}`} d={paths.d} pathLength={1} className="ui-mscc__link" />
            <circle cx={paths.node[0]} cy={paths.node[1]} r="4" className="ui-mscc__node" />
          </svg>
        )}
        <div className="ui-mscc__leads">
          {leads.map((l) => {
            const st = statusOf(l);
            const isOpen = l.id === open;
            const children = l.children ?? [];
            const needs = children.filter((c) => statusOf(c) === "waiting").length;
            const fails = children.filter((c) => statusOf(c) === "failed").length;
            const runs = children.filter((c) => statusOf(c) === "running").length;
            const foot = !children.length ? (
              <span className="ui-mscc__foot-note">No sub-agents</span>
            ) : needs ? (
              <span className="ui-mscc__foot-note">
                <ClockIcon />
                {needs} needs you
              </span>
            ) : fails ? (
              <span className="ui-mscc__foot-note">
                <StopIcon />
                {fails} failed
              </span>
            ) : (
              <span className="ui-mscc__foot-note">
                <ClockIcon />
                {runs}/{children.length} running
              </span>
            );
            const dim = spot ? spot !== l.id && spotLead !== l.id : !isOpen;
            return (
              <div key={l.id} className="ui-mscc__lead-wrap" data-dim={dim || undefined}>
                <button
                  type="button"
                  className="ui-mscc__card ui-mscc__card--lead"
                  data-lead={l.id}
                  data-open={isOpen || undefined}
                  aria-expanded={isOpen}
                  aria-controls={`${uid}-subs`}
                  onClick={() => setOpen(l.id)}
                >
                  <AgentBody agent={l} status={st} />
                  <span className="ui-mscc__foot">
                    {foot}
                    <span className="ui-mscc__foot-meta">
                      <Roll className="ui-mscc__money" text={money(l.cost)} />
                      {l.started != null && <span> · {span((st === "done" || st === "failed") && l.ended ? l.ended - l.started : now - l.started)}</span>}
                    </span>
                  </span>
                </button>
                {/* Narrow: the open lead's sub-agents go under it */}
                {isOpen && kids.length > 0 && (
                  <div className="ui-mscc__under" role="group" aria-label={`Sub-agents of ${l.name}`}>
                    {kids.map((c) => (
                      <SubCard key={c.id} agent={c} status={statusOf(c)} now={now} spot={spot} onAnswer={onAnswer} />
                    ))}
                  </div>
                )}
              </div>
            );
          })}
        </div>
        <div className="ui-mscc__subs" id={`${uid}-subs`} role="tree" aria-label={lead ? `Sub-agents of ${lead.name}` : "Sub-agents"}>
          {kids.length ? (
            kids.map((c, i) => (
              <div key={`${open}-${c.id}`} role="treeitem" aria-selected={false} aria-label={`${c.name}: ${LABEL[statusOf(c)]}`} data-sub className="ui-mscc__sub" style={{ animationDelay: `${i * 60}ms` }}>
                <SubCard agent={c} status={statusOf(c)} now={now} spot={spot} onAnswer={onAnswer} />
              </div>
            ))
          ) : (
            <p className="ui-mscc__none">{lead?.children?.length ? "No sub-agents in this view" : "No sub-agents yet"}</p>
          )}
        </div>
      </div>
    </section>
  );
}

const LABEL: Record<MissionStatus, string> = { running: "Running", waiting: "Needs you", failed: "Failed", done: "Done", idle: "Idle" };

function AgentBody({ agent, status }: { agent: MissionAgent; status: MissionStatus }) {
  return (
    <span className="ui-mscc__body">
      <span className="ui-mscc__head">
        <span className="ui-mscc__tile">{agent.avatar ?? <ModelMark model={agent.model ?? ""} />}</span>
        <span className="ui-mscc__names">
          <span className="ui-mscc__name" dir="auto">
            {agent.name}
          </span>
          {agent.model && <span className="ui-mscc__model">{agent.model}</span>}
        </span>
        <Badge status={status} />
      </span>
      <span className="ui-mscc__task">
        {agent.tools && agent.tools.length > 0 && (
          <span className="ui-mscc__tools" aria-hidden="true">
            {agent.tools.slice(0, 3).map((t, i) => (
              <span key={i} className="ui-mscc__tool">
                {typeof t === "string" ? <Brand name={t} /> : t}
              </span>
            ))}
          </span>
        )}
        <span className="ui-mscc__task-text" dir="auto">
          {agent.task}
        </span>
      </span>
    </span>
  );
}

function SubCard({
  agent,
  status,
  now,
  spot,
  onAnswer,
}: {
  agent: MissionAgent;
  status: MissionStatus;
  now: number;
  spot: string | null;
  onAnswer: (a: MissionAgent, kind: "approve" | "reject" | "retry" | "dismiss") => void;
}) {
  const [asking, setAsking] = useState(false);
  const askable = status === "waiting" || status === "failed";
  useEffect(() => {
    if (!askable) setAsking(false);
  }, [askable]);
  const time = agent.started != null ? span((status === "done" || status === "failed") && agent.ended ? agent.ended - agent.started : now - agent.started) : null;
  return (
    <div
      className="ui-mscc__card ui-mscc__card--sub"
      data-status={status}
      data-dim={spot && spot !== agent.id ? true : undefined}
      onKeyDown={(e: ReactKeyboardEvent) => {
        if (e.key === "Escape" && asking) {
          setAsking(false);
          e.stopPropagation();
        }
      }}
    >
      <AgentBody agent={agent} status={status} />
      <span className="ui-mscc__foot">
        <span className="ui-mscc__foot-meta ui-mscc__foot-meta--start">
          <Roll className="ui-mscc__money" text={money(agent.cost)} />
          {time && <span> · {time}</span>}
        </span>
        {askable &&
          (asking ? (
            <span className="ui-mscc__answers">
              {status === "waiting" ? (
                <>
                  <button type="button" className="ui-mscc__btn" onClick={() => onAnswer(agent, "reject")}>
                    Reject
                  </button>
                  <button type="button" className="ui-mscc__btn ui-mscc__btn--primary" onClick={() => onAnswer(agent, "approve")}>
                    Approve
                  </button>
                </>
              ) : (
                <>
                  <button type="button" className="ui-mscc__btn" onClick={() => onAnswer(agent, "dismiss")}>
                    Dismiss
                  </button>
                  <button type="button" className="ui-mscc__btn ui-mscc__btn--primary" onClick={() => onAnswer(agent, "retry")}>
                    Retry
                  </button>
                </>
              )}
            </span>
          ) : (
            <button type="button" className="ui-mscc__btn" aria-label={`${status === "waiting" ? "Answer" : "Resolve"} ${agent.name}`} onClick={() => setAsking(true)}>
              {status === "waiting" ? "Answer" : "Resolve"}
            </button>
          ))}
      </span>
    </div>
  );
}

/* ---------- The inbox ---------- */

function Inbox({
  uid,
  items,
  now,
  statusOf,
  askedAt,
  spot,
  onAnswer,
  running,
  said,
}: {
  uid: string;
  items: MissionAgent[];
  now: number;
  statusOf: (a: MissionAgent) => MissionStatus;
  askedAt: (a: MissionAgent) => number | undefined;
  spot: string | null;
  onAnswer: (a: MissionAgent, kind: "approve" | "reject" | "retry" | "dismiss") => void;
  running: number;
  said: string;
}) {
  const [open, setOpen] = useState<string | null>(null);
  // Cards that leave fold away first
  const [leaving, setLeaving] = useState<MissionAgent[]>([]);
  const prev = useRef<MissionAgent[]>(items);
  const timers = useRef<number[]>([]);
  const ids = items.map((i) => i.id).join("|");
  useEffect(() => {
    const gone = prev.current.filter((p) => !items.some((i) => i.id === p.id));
    prev.current = items;
    if (!gone.length || reduced()) return;
    setLeaving((l) => [...l, ...gone]);
    // Each fold finishes on its own, however often the board re-renders meanwhile
    timers.current.push(window.setTimeout(() => setLeaving((l) => l.filter((x) => !gone.some((g) => g.id === x.id))), 460));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ids]);
  useEffect(() => () => timers.current.forEach((t) => window.clearTimeout(t)), []);

  const list = [...items];
  for (const g of leaving) if (!list.some((x) => x.id === g.id)) list.push(g);
  const order = (a: MissionAgent) => {
    const i = items.findIndex((x) => x.id === a.id);
    return i < 0 ? 999 : i;
  };
  list.sort((a, b) => order(a) - order(b));
  const waiting = items.filter((a) => statusOf(a) === "waiting").length;

  return (
    <section className="ui-mscc__inbox" aria-labelledby={`${uid}-inbox`} data-spot={spot ? true : undefined}>
      <header className="ui-mscc__inbox-head">
        <Sparkle className="ui-mscc__inbox-icon" />
        <h3 className="ui-mscc__inbox-title" id={`${uid}-inbox`}>
          Needs you
        </h3>
        <span className="ui-mscc__count">{items.length}</span>
      </header>
      <ul className="ui-mscc__inbox-list">
        {list.map((a) => {
          const gone = !items.some((x) => x.id === a.id);
          const st = gone ? a.status : statusOf(a);
          const isOpen = open === a.id && !gone;
          const t = askedAt(a);
          return (
            <li key={a.id} className="ui-mscc__item" data-gone={gone || undefined} data-dim={spot && spot !== a.id ? true : undefined}>
              <div className="ui-mscc__item-in">
                <div className="ui-mscc__ask" data-open={isOpen || undefined} data-status={st}>
                  <button
                    type="button"
                    className="ui-mscc__ask-btn"
                    aria-expanded={isOpen}
                    aria-controls={`${uid}-ans-${a.id}`}
                    disabled={gone}
                    onClick={() => setOpen(isOpen ? null : a.id)}
                  >
                    <Sparkle className="ui-mscc__ask-icon" />
                    <span className="ui-mscc__ask-main">
                      <span className="ui-mscc__ask-title" dir="auto">
                        {a.task}
                      </span>
                      <span className="ui-mscc__ask-text" dir="auto">
                        {st === "failed" ? a.error : a.ask}
                      </span>
                      {st === "failed" ? (
                        <span className="ui-mscc__chip ui-mscc__chip--failed">
                          <FailIcon />
                          Failed
                        </span>
                      ) : (
                        <span className="ui-mscc__chip">
                          <WarnIcon />
                          Waiting for you ·{t != null && <span> {span(now - t)}</span>}
                        </span>
                      )}
                    </span>
                  </button>
                  <div className="ui-mscc__ans" id={`${uid}-ans-${a.id}`} data-open={isOpen || undefined} inert={!isOpen}>
                    <div className="ui-mscc__ans-in">
                      <div className="ui-mscc__ans-row">
                        <span className="ui-mscc__ans-who" dir="auto">
                          {st === "failed" ? `Stopped in ${a.name}` : `Asked by ${a.name}`}
                        </span>
                        {st === "failed" ? (
                          <button type="button" className="ui-mscc__btn ui-mscc__btn--primary" onClick={() => onAnswer(a, "retry")}>
                            Retry
                          </button>
                        ) : (
                          <>
                            <button type="button" className="ui-mscc__btn" onClick={() => onAnswer(a, "reject")}>
                              Reject
                            </button>
                            <button type="button" className="ui-mscc__btn ui-mscc__btn--primary" onClick={() => onAnswer(a, "approve")}>
                              Approve
                            </button>
                          </>
                        )}
                      </div>
                    </div>
                  </div>
                </div>
              </div>
            </li>
          );
        })}
      </ul>
      {items.length === 0 && (
        <p className="ui-mscc__empty">
          <CheckIcon />
          Nothing needs you right now
        </p>
      )}
      <p className="ui-mscc__sr" role="status">
        {said ? `${said}. ` : ""}
        {waiting} need you, {running} running
      </p>
    </section>
  );
}

/* ---------- Badges and icons ---------- */

function Badge({ status }: { status: MissionStatus }) {
  return (
    <span className="ui-mscc__badge" data-status={status}>
      {status === "running" && (
        <svg viewBox="0 0 16 16" width="12" height="12" aria-hidden="true" className="ui-mscc__spin">
          <circle cx="8" cy="8" r="5.5" opacity="0.3" />
          <path d="M8 2.5a5.5 5.5 0 0 1 5.5 5.5" />
        </svg>
      )}
      {status === "done" && (
        <svg viewBox="0 0 16 16" width="12" height="12" aria-hidden="true">
          <path d="m3.5 8.5 3 3 6-7" />
        </svg>
      )}
      {status === "waiting" && <ClockIcon />}
      {status === "failed" && <AlertIcon />}
      {LABEL[status]}
    </span>
  );
}

const Sparkle = ({ className }: { className?: string }) => (
  <svg className={className} viewBox="0 0 16 16" width="14" height="14" aria-hidden="true">
    <path d="M7 2.5c.35 2.6 1.4 3.65 4 4-2.6.35-3.65 1.4-4 4-.35-2.6-1.4-3.65-4-4 2.6-.35 3.65-1.4 4-4Z" fill="currentColor" />
    <circle cx="12.25" cy="12.25" r="1.1" fill="currentColor" opacity="0.6" />
  </svg>
);
const CheckIcon = () => (
  <svg className="ui-mscc__icon" viewBox="0 0 16 16" width="14" height="14" aria-hidden="true">
    <circle cx="8" cy="8" r="6" />
    <path d="m5.6 8.2 1.7 1.7 3.2-3.5" />
  </svg>
);
const PersonIcon = () => (
  <svg className="ui-mscc__icon" viewBox="0 0 16 16" width="14" height="14" aria-hidden="true">
    <circle cx="8" cy="5.5" r="2.6" />
    <path d="M3 13.5c.6-2.4 2.6-3.8 5-3.8s4.4 1.4 5 3.8" />
  </svg>
);
const AlertIcon = () => (
  <svg className="ui-mscc__icon" viewBox="0 0 16 16" width="14" height="14" aria-hidden="true">
    <path d="M7 2.9a1.15 1.15 0 0 1 2 0l5 8.7a1.15 1.15 0 0 1-1 1.7H3a1.15 1.15 0 0 1-1-1.7Z" />
    <path d="M8 6.4v2.6M8 11.1v.1" />
  </svg>
);
const ClockIcon = () => (
  <svg className="ui-mscc__icon" viewBox="0 0 16 16" width="14" height="14" aria-hidden="true">
    <circle cx="8" cy="8" r="6" />
    <path d="M8 5v3.2l2 1.3" />
  </svg>
);
const StopIcon = () => (
  <svg className="ui-mscc__icon ui-mscc__icon--stop" viewBox="0 0 16 16" width="14" height="14" aria-hidden="true">
    <circle cx="8" cy="8" r="6" />
    <circle cx="8" cy="8" r="3.4" className="ui-mscc__solid" />
  </svg>
);
const WarnIcon = () => (
  <svg className="ui-mscc__chip-icon" viewBox="0 0 16 16" width="12" height="12" aria-hidden="true">
    <path d="M7.1 2.6a1 1 0 0 1 1.8 0l5.3 9.6a1 1 0 0 1-.9 1.5H2.7a1 1 0 0 1-.9-1.5Z" fill="currentColor" />
  </svg>
);
const FailIcon = () => (
  <svg className="ui-mscc__chip-icon" viewBox="0 0 16 16" width="12" height="12" aria-hidden="true">
    <circle cx="8" cy="8" r="7" fill="currentColor" />
    <path d="M8 4.6v4M8 10.9v.3" stroke="#fff" strokeWidth="1.8" strokeLinecap="round" />
  </svg>
);

/** Claude, GPT and Gemini marks for the agent tile */
function ModelMark({ model }: { model: string }) {
  const m = model.toLowerCase();
  if (/gpt|^o\d|openai/.test(m))
    return (
      <svg className="ui-mscc__mark ui-mscc__mark--gpt" viewBox="0 0 24 24" width="14" height="14" aria-hidden="true">
        <g fill="none" stroke="currentColor" strokeWidth="1.7">
          {[0, 60, 120, 180, 240, 300].map((r) => (
            <rect key={r} x="9" y="2.6" width="6" height="10.4" rx="3" transform={`rotate(${r} 12 12)`} />
          ))}
        </g>
      </svg>
    );
  if (/gemini|google/.test(m))
    return (
      <svg className="ui-mscc__mark" viewBox="0 0 24 24" width="14" height="14" aria-hidden="true">
        <path d="M12 2c.6 5.4 4.6 9.4 10 10-5.4.6-9.4 4.6-10 10-.6-5.4-4.6-9.4-10-10 5.4-.6 9.4-4.6 10-10Z" fill="#3f7ef3" />
      </svg>
    );
  return (
    <svg className="ui-mscc__mark" viewBox="0 0 24 24" width="14" height="14" aria-hidden="true">
      <g fill="#d97757">
        {[0, 30, 60, 90, 120, 150, 180, 210, 240, 270, 300, 330].map((r, i) => (
          <rect key={r} x="11.1" y={i % 2 ? 3.4 : 1.6} width="1.8" height={i % 2 ? 8.6 : 10.4} rx="0.9" transform={`rotate(${r + (i % 3) * 4} 12 12)`} />
        ))}
      </g>
    </svg>
  );
}

/** App marks for the tools row (simple-icons, CC0) */
function Brand({ name }: { name: string }) {
  const n = name.toLowerCase();
  const path = BRANDS[n];
  if (n === "slack")
    return (
      <svg viewBox="0 0 24 24" aria-hidden="true">
        {["#36c5f0", "#2eb67d", "#ecb22e", "#e01e5a"].map((c, i) => (
          <g key={c} fill={c} transform={`rotate(${i * 90} 12 12)`}>
            <rect x="2.6" y="9.2" width="8.4" height="3.3" rx="1.65" />
            <rect x="7.7" y="2.6" width="3.3" height="5.2" rx="1.65" />
          </g>
        ))}
      </svg>
    );
  if (n === "figma")
    return (
      <svg viewBox="0 0 24 24" aria-hidden="true">
        <path fill="#f24e1e" d="M8.5 1h3.5v7H8.5a3.5 3.5 0 0 1 0-7Z" />
        <path fill="#ff7262" d="M12 1h3.5a3.5 3.5 0 0 1 0 7H12Z" />
        <path fill="#a259ff" d="M8.5 8.5H12v7H8.5a3.5 3.5 0 0 1 0-7Z" />
        <circle fill="#1abcfe" cx="15.5" cy="12" r="3.5" />
        <path fill="#0acf83" d="M8.5 15.5H12V19a3.5 3.5 0 1 1-3.5-3.5Z" />
      </svg>
    );
  if (n === "stripe")
    return (
      <svg viewBox="0 0 24 24" aria-hidden="true">
        <rect width="24" height="24" rx="5" fill="#635bff" />
        <path fill="#fff" d="M11.4 9.6c0-.6.5-.8 1.2-.8 1.1 0 2.4.3 3.5.9V6.4a9.2 9.2 0 0 0-3.5-.6c-2.8 0-4.7 1.5-4.7 4 0 3.9 5.3 3.3 5.3 5 0 .7-.6.9-1.4.9-1.2 0-2.8-.5-4-1.2v3.4c1.4.6 2.7.8 4 .8 2.9 0 4.9-1.4 4.9-4 0-4.2-5.3-3.4-5.3-5.1Z" />
      </svg>
    );
  if (path)
    return (
      <svg viewBox="0 0 24 24" aria-hidden="true">
        <path d={path[0]} fill={path[1] ?? "currentColor"} />
      </svg>
    );
  return <span className="ui-mscc__letter">{name.slice(0, 1).toUpperCase()}</span>;
}

const BRANDS: Record<string, [string, string?]> = {
  notion: [
    "M4.459 4.208c.746.606 1.026.56 2.428.466l13.215-.793c.28 0 .047-.28-.046-.326L17.86 1.968c-.42-.326-.981-.7-2.055-.607L3.01 2.295c-.466.046-.56.28-.374.466zm.793 3.08v13.904c0 .747.373 1.027 1.214.98l14.523-.84c.841-.046.935-.56.935-1.167V6.354c0-.606-.233-.933-.748-.887l-15.177.887c-.56.047-.747.327-.747.933zm14.337.745c.093.42 0 .84-.42.888l-.7.14v10.264c-.608.327-1.168.514-1.635.514-.748 0-.935-.234-1.495-.933l-4.577-7.186v6.952L12.21 19s0 .84-1.168.84l-3.222.186c-.093-.186 0-.653.327-.746l.84-.233V9.854L7.822 9.76c-.094-.42.14-1.026.793-1.073l3.456-.233 4.764 7.279v-6.44l-1.215-.139c-.093-.514.28-.887.747-.933zM1.936 1.035l13.31-.98c1.634-.14 2.055-.047 3.082.7l4.249 2.986c.7.513.934.653.934 1.213v16.378c0 1.026-.373 1.634-1.68 1.726l-15.458.934c-.98.047-1.448-.093-1.962-.747l-3.129-4.06c-.56-.747-.793-1.306-.793-1.96V2.667c0-.839.374-1.54 1.447-1.632z",
  ],
  github: [
    "M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12",
  ],
  hubspot: [
    "M18.164 7.93V5.084a2.198 2.198 0 001.267-1.978v-.067A2.2 2.2 0 0017.238.845h-.067a2.2 2.2 0 00-2.193 2.193v.067a2.196 2.196 0 001.252 1.973l.013.006v2.852a6.22 6.22 0 00-2.969 1.31l.012-.01-7.828-6.095A2.497 2.497 0 104.3 4.656l-.012.006 7.697 5.991a6.176 6.176 0 00-1.038 3.446c0 1.343.425 2.588 1.147 3.607l-.013-.02-2.342 2.343a1.968 1.968 0 00-.58-.095h-.002a2.033 2.033 0 102.033 2.033 1.978 1.978 0 00-.1-.595l.005.014 2.317-2.317a6.247 6.247 0 104.782-11.134l-.036-.005zm-.964 9.378a3.206 3.206 0 113.215-3.207v.002a3.206 3.206 0 01-3.207 3.207z",
    "#ff7a59",
  ],
  linear: [
    "M2.886 4.18A11.982 11.982 0 0 1 11.99 0C18.624 0 24 5.376 24 12.009c0 3.64-1.62 6.903-4.18 9.105L2.887 4.18ZM1.817 5.626l16.556 16.556c-.524.33-1.075.62-1.65.866L.951 7.277c.247-.575.537-1.126.866-1.65ZM.322 9.163l14.515 14.515c-.71.172-1.443.282-2.195.322L0 11.358a12 12 0 0 1 .322-2.195Zm-.17 4.862 9.823 9.824a12.02 12.02 0 0 1-9.824-9.824Z",
    "#5e6ad2",
  ],
  gmail: [
    "M24 5.457v13.909c0 .904-.732 1.636-1.636 1.636h-3.819V11.73L12 16.64l-6.545-4.91v9.273H1.636A1.636 1.636 0 0 1 0 19.366V5.457c0-2.023 2.309-3.178 3.927-1.964L5.455 4.64 12 9.548l6.545-4.91 1.528-1.145C21.69 2.28 24 3.434 24 5.457z",
    "#ea4335",
  ],
};

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-mscc */
.ui-mscc {
  --ui-mscc-tray: var(--aui-subtle, rgba(0, 0, 0, 0.04));
  --ui-mscc-well: #f6f6f6;
  --ui-mscc-card: var(--aui-surface, #ffffff);
  --ui-mscc-line: var(--aui-border, rgba(0, 0, 0, 0.06));
  --ui-mscc-strong: var(--aui-ink, #000000);
  --ui-mscc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-mscc-text: rgba(0, 0, 0, 0.66);
  --ui-mscc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-mscc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.3));
  --ui-mscc-wash: rgba(0, 0, 0, 0.04);
  --ui-mscc-blue: #2f7de1;
  --ui-mscc-blue-bg: color-mix(in srgb, #2f7de1 10%, transparent);
  --ui-mscc-link: #8ccaf7;
  --ui-mscc-green: var(--aui-success, #1e8a4f);
  --ui-mscc-green-bg: color-mix(in srgb, var(--aui-green, #5fc88a) 14%, transparent);
  --ui-mscc-amber: var(--aui-warning, #b25e00);
  --ui-mscc-amber-icon: var(--aui-amber, #e8b000);
  --ui-mscc-amber-bg: color-mix(in srgb, var(--aui-amber, #f5a524) 16%, transparent);
  --ui-mscc-red: var(--aui-red, #e5372b);
  --ui-mscc-red-bg: color-mix(in srgb, var(--aui-red, #f04438) 10%, transparent);
  --ui-mscc-dot-done: #3d3d3d;
  --ui-mscc-dot-needs: #f08a24;
  --ui-mscc-dot-failed: #ef4444;
  --ui-mscc-curve: #8a8a8a;
  --ui-mscc-grid: rgba(0, 0, 0, 0.05);
  --ui-mscc-area: rgba(0, 0, 0, 0.05);
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-mscc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-mscc-pop: 0 0 0 0.5px rgba(0, 0, 0, 0.12), 0 1px 1px -1px rgba(0, 0, 0, 0.12), 0 2px 4px 0 rgba(0, 0, 0, 0.06);
  --ui-mscc-primary: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-mscc-on-primary: var(--aui-on-primary, #fcfcfc);
  --ui-mscc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-mscc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  box-sizing: border-box;
  container-type: inline-size;
  display: grid;
  gap: 16px;
  width: 100%;
  min-width: 0;
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 14px;
  line-height: 20px;
  font-weight: 400;
  letter-spacing: -0.01em;
  color: var(--ui-mscc-ink);
  text-align: left;
  -webkit-font-smoothing: antialiased;
}
.ui-mscc *, .ui-mscc *::before, .ui-mscc *::after { box-sizing: border-box; }
:where(.ui-mscc) :is(h2, h3, p, ul) { margin: 0; padding: 0; font: inherit; }
/* Headings keep their own look inside pages that style h2 and h3 */
.ui-mscc :is(h2, h3) { margin: 0; font: inherit; letter-spacing: inherit; }
:where(.ui-mscc) ul { list-style: none; }
:where(.ui-mscc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; text-align: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-mscc) svg { display: block; flex: none; }
.ui-mscc :is(button, [tabindex]):focus-visible { outline: 2px solid var(--ui-mscc-focus); outline-offset: 2px; }
.ui-mscc__sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
.ui-mscc__icon { width: 14px; height: 14px; fill: none; stroke: currentColor; stroke-width: 1.3; stroke-linecap: round; stroke-linejoin: round; }
.ui-mscc__solid { fill: currentColor; stroke: none; }

.ui-mscc__roll { display: inline-flex; font-variant-numeric: tabular-nums; }
.ui-mscc__digit { display: inline-block; animation: ui-mscc-roll 420ms var(--ui-mscc-ease) both; }

/* ----- Top: title and filter ----- */
.ui-mscc__top { display: flex; align-items: center; justify-content: space-between; gap: 12px 16px; flex-wrap: wrap; }
.ui-mscc .ui-mscc__title { margin: 0; color: var(--ui-mscc-strong); font-size: 16px; font-weight: 500; line-height: 24px; }
.ui-mscc__filter { display: flex; gap: 2px; padding: 2px; border-radius: 10px; background: var(--ui-mscc-tray); }
:where(.ui-mscc) .ui-mscc__filter-opt {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 28px;
  padding: 0 10px;
  border-radius: 8px;
  color: var(--ui-mscc-text);
  font-size: 13px;
  white-space: nowrap;
  transition: background-color 220ms ease, color 220ms ease, box-shadow 220ms ease;
}
.ui-mscc__filter-opt:hover { color: var(--ui-mscc-strong); }
.ui-mscc__filter-opt[aria-checked="true"] { background: var(--ui-mscc-card); color: var(--ui-mscc-strong); box-shadow: var(--ui-mscc-pop); }
.ui-mscc__filter-count { color: var(--ui-mscc-muted); font-variant-numeric: tabular-nums; }

/* ----- Since you looked ----- */
.ui-mscc__since-tray { border-radius: var(--aui-radius-lg, 12px); background: var(--ui-mscc-card); box-shadow: var(--aui-shadow-card, var(--ui-mscc-shadow)); }
.ui-mscc__since { position: relative; padding: 16px 16px 10px; }
.ui-mscc__since-head { display: flex; align-items: flex-start; justify-content: space-between; gap: 8px 16px; flex-wrap: wrap; }
.ui-mscc .ui-mscc__since-title { margin: 0; color: var(--ui-mscc-strong); font-size: 15px; font-weight: 500; }
.ui-mscc__since-sub { display: flex; align-items: center; gap: 8px; margin-top: 2px; color: var(--ui-mscc-muted); }
.ui-mscc__pill { display: inline-flex; align-items: center; height: 20px; padding: 0 6px; border-radius: 6px; background: var(--ui-mscc-wash); color: var(--ui-mscc-text); font-size: 13px; font-weight: 500; font-variant-numeric: tabular-nums; }
.ui-mscc__summary { display: flex; align-items: center; gap: 16px; color: var(--ui-mscc-muted); }
.ui-mscc__summary li { display: inline-flex; align-items: center; gap: 6px; white-space: nowrap; }
.ui-mscc__summary b { color: var(--ui-mscc-strong); font-weight: 500; font-variant-numeric: tabular-nums; }

.ui-mscc__plot { position: relative; height: 94px; margin-top: 16px; cursor: crosshair; touch-action: pan-y; }
.ui-mscc__chart { position: absolute; inset: 0; width: 100%; height: 100%; overflow: visible; }
.ui-mscc__grid { stroke: var(--ui-mscc-grid); stroke-width: 1; }
.ui-mscc__fill-top { stop-color: var(--ui-mscc-area); }
.ui-mscc__fill-bottom { stop-color: var(--ui-mscc-area); stop-opacity: 0; }
.ui-mscc__line { fill: none; stroke: var(--ui-mscc-curve); stroke-width: 1.5; stroke-linejoin: round; }
.ui-mscc__line, .ui-mscc__area { transition: d 640ms var(--ui-mscc-ease); }
.ui-mscc__cursor { position: absolute; top: 0; bottom: 0; width: 1px; margin-left: -0.5px; background: var(--ui-mscc-line); pointer-events: none; }
.ui-mscc__dot {
  position: absolute;
  width: 7px;
  height: 7px;
  margin: -3.5px 0 0 -3.5px;
  border-radius: 50%;
  background: var(--ui-mscc-dot-done);
  box-shadow: 0 0 0 1.5px var(--ui-mscc-card);
  pointer-events: none;
  transition: left 640ms var(--ui-mscc-ease), top 640ms var(--ui-mscc-ease), background-color 300ms ease, transform 240ms var(--ui-mscc-ease), opacity 240ms ease;
}
.ui-mscc__dot[data-kind="needs"] { background: var(--ui-mscc-dot-needs); }
.ui-mscc__dot[data-kind="failed"] { background: var(--ui-mscc-dot-failed); }
.ui-mscc__dot[data-on] { transform: scale(1.6); }
.ui-mscc__dot[data-dim] { opacity: 0.35; }
.ui-mscc__tip {
  position: absolute;
  z-index: 2;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 26px;
  padding: 0 10px;
  translate: -50% calc(-100% - 12px);
  border-radius: 8px;
  background: #18181b;
  color: #fafafa;
  font-size: 13px;
  white-space: nowrap;
  pointer-events: none;
  animation: ui-mscc-pop 180ms var(--ui-mscc-ease) both;
}
.ui-mscc__tip[data-edge="end"] { translate: calc(-100% + 16px) calc(-100% - 12px); }
.ui-mscc__tip[data-edge="start"] { translate: -16px calc(-100% - 12px); }
.ui-mscc__tip-logo > svg { width: 12px; height: 12px; }
.ui-mscc__axis { display: flex; justify-content: space-between; margin-top: 4px; color: var(--ui-mscc-faint); font-size: 12px; line-height: 16px; font-variant-numeric: tabular-nums; }

/* ----- The row: fleet and inbox ----- */
.ui-mscc__row { display: grid; grid-template-columns: minmax(0, 1fr) 420px; gap: 16px; align-items: stretch; }

.ui-mscc__fleet { min-width: 0; border-radius: var(--aui-radius-lg, 12px); background: var(--ui-mscc-card); box-shadow: var(--aui-shadow-card, var(--ui-mscc-shadow)); }
.ui-mscc__fleet-head { display: flex; align-items: center; gap: 10px; min-height: 49px; padding: 0 16px; border-bottom: 0.5px solid var(--ui-mscc-line); }
.ui-mscc__fleet-icon { color: var(--ui-mscc-blue); }
.ui-mscc .ui-mscc__fleet-title { margin: 0; color: var(--ui-mscc-strong); font-size: 15px; font-weight: 500; }
.ui-mscc__fleet-stats { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; justify-content: flex-end; margin-left: auto; color: var(--ui-mscc-muted); font-size: 13px; white-space: nowrap; }
.ui-mscc__fleet-cost { margin-left: 12px; color: var(--ui-mscc-strong); font-size: 14px; font-weight: 500; }

.ui-mscc__tree {
  --ui-mscc-side: 1;
  position: relative;
  display: grid;
  grid-template-columns: minmax(0, 311fr) minmax(0, 272fr);
  column-gap: 48px;
  align-items: start;
  padding: 16px;
}
.ui-mscc__links { position: absolute; inset: 0; width: 100%; height: 100%; overflow: visible; pointer-events: none; }
.ui-mscc__link { fill: none; stroke: var(--ui-mscc-link); stroke-width: 1.5; stroke-dasharray: 1; stroke-dashoffset: 0; animation: ui-mscc-draw 620ms var(--ui-mscc-ease) both; }
.ui-mscc__node { fill: var(--ui-mscc-card); stroke: var(--ui-mscc-link); stroke-width: 1.5; }
.ui-mscc__leads, .ui-mscc__subs { display: grid; gap: 8px; min-width: 0; }
.ui-mscc__lead-wrap { display: grid; gap: 8px; transition: opacity 320ms var(--ui-mscc-ease); }
.ui-mscc__lead-wrap[data-dim] { opacity: 0.5; }
.ui-mscc__lead-wrap[data-dim]:hover { opacity: 0.8; }
.ui-mscc__under { display: none; }
.ui-mscc__sub { animation: ui-mscc-in 460ms var(--ui-mscc-ease) both; }
.ui-mscc__none { align-self: center; margin: 24px 0; color: var(--ui-mscc-muted); text-align: center; }

/* A card: the white part on a gray tray, the footer in the tray */
.ui-mscc__card {
  display: flex;
  flex-direction: column;
  width: 100%;
  padding: 0;
  border-radius: var(--aui-radius-lg, 10px);
  background: var(--ui-mscc-card);
  box-shadow: var(--ui-mscc-shadow);
  transition: opacity 320ms var(--ui-mscc-ease), box-shadow 200ms ease;
}
.ui-mscc__card[data-dim] { opacity: 0.4; }
.ui-mscc__body { display: grid; gap: 6px; padding: 10px 10px 2px 10px; }
.ui-mscc__head { display: flex; align-items: center; gap: 9px; min-width: 0; }
.ui-mscc__tile { display: grid; place-items: center; width: 26px; height: 26px; flex: none; overflow: hidden; border-radius: 7px; background: var(--ui-mscc-card); box-shadow: var(--ui-mscc-shadow); }
.ui-mscc__tile > img { width: 100%; height: 100%; object-fit: cover; }
.ui-mscc__mark { width: 14px; height: 14px; }
.ui-mscc__mark--gpt { color: var(--ui-mscc-strong); }
.ui-mscc__names { display: grid; flex: 1; min-width: 0; line-height: 16px; }
.ui-mscc__name { overflow: hidden; color: var(--ui-mscc-strong); font-weight: 500; text-overflow: ellipsis; white-space: nowrap; }
.ui-mscc__model { overflow: hidden; color: var(--ui-mscc-muted); font-size: 12.5px; text-overflow: ellipsis; white-space: nowrap; }
.ui-mscc__task { display: flex; align-items: center; gap: 8px; min-width: 0; }
.ui-mscc__task-text { overflow: hidden; color: var(--ui-mscc-text); font-size: 13px; text-overflow: ellipsis; white-space: nowrap; }
.ui-mscc__tools { display: flex; flex: none; padding-left: 2px; }
.ui-mscc__tool { display: grid; place-items: center; width: 18px; height: 18px; border-radius: 5px; background: var(--ui-mscc-card); box-shadow: var(--ui-mscc-shadow); color: var(--ui-mscc-strong); }
.ui-mscc__tool + .ui-mscc__tool { margin-left: -3px; }
.ui-mscc__tool > svg { width: 11px; height: 11px; }
.ui-mscc__letter { font-size: 10px; font-weight: 600; }

.ui-mscc__badge {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  flex: none;
  align-self: flex-start;
  height: 20px;
  padding: 0 7px 0 6px;
  border-radius: 6px;
  background: var(--ui-mscc-wash);
  color: var(--ui-mscc-text);
  font-size: 12px;
  line-height: 16px;
  white-space: nowrap;
}
.ui-mscc__badge svg { width: 12px; height: 12px; fill: none; stroke: currentColor; stroke-width: 1.5; stroke-linecap: round; stroke-linejoin: round; }
.ui-mscc__badge[data-status="running"] { background: var(--ui-mscc-blue-bg); color: var(--ui-mscc-blue); }
.ui-mscc__badge[data-status="done"] { background: var(--ui-mscc-green-bg); color: var(--ui-mscc-green); }
.ui-mscc__badge[data-status="waiting"] { background: var(--ui-mscc-amber-bg); color: var(--ui-mscc-amber); }
.ui-mscc__badge[data-status="failed"] { background: var(--ui-mscc-red-bg); color: var(--ui-mscc-red); }
.ui-mscc__spin { animation: ui-mscc-spin 900ms linear infinite; }

.ui-mscc__foot { display: flex; align-items: center; justify-content: space-between; gap: 8px; min-height: 36px; padding: 0 8px 2px 10px; font-size: 13px; }
.ui-mscc__foot-note { display: inline-flex; align-items: center; gap: 6px; min-width: 0; overflow: hidden; color: var(--ui-mscc-muted); white-space: nowrap; }
.ui-mscc__foot-meta { margin-left: auto; color: var(--ui-mscc-muted); font-variant-numeric: tabular-nums; white-space: nowrap; }
.ui-mscc__foot-meta--start { margin-left: 0; }
.ui-mscc__money { color: var(--ui-mscc-strong); font-weight: 500; }
.ui-mscc__answers { display: inline-flex; gap: 6px; animation: ui-mscc-pop 260ms var(--ui-mscc-ease) both; }
.ui-mscc__card--lead { text-align: left; }
.ui-mscc__card--lead:hover { box-shadow: var(--ui-mscc-pop); }
.ui-mscc__card--lead[data-open] { box-shadow: var(--ui-mscc-pop); }

:where(.ui-mscc) .ui-mscc__btn {
  display: inline-flex;
  align-items: center;
  height: 26px;
  padding: 0 10px;
  border-radius: 7px;
  background: var(--ui-mscc-card);
  box-shadow: var(--ui-mscc-shadow);
  color: var(--ui-mscc-strong);
  font-weight: 500;
  white-space: nowrap;
  transition: background-color 160ms ease, transform 160ms var(--ui-mscc-ease);
}
.ui-mscc__btn:hover { box-shadow: var(--ui-mscc-pop); }
.ui-mscc__btn:active { transform: scale(0.97); }
:where(.ui-mscc) .ui-mscc__btn--primary { background: var(--ui-mscc-primary); box-shadow: none; color: var(--ui-mscc-on-primary); }
.ui-mscc__btn--primary:hover { background: color-mix(in srgb, var(--ui-mscc-primary) 88%, transparent); box-shadow: none; }

/* ----- Inbox ----- */
.ui-mscc__inbox { display: flex; flex-direction: column; min-width: 0; padding: 0 4px 4px; border-radius: var(--aui-radius-lg, 12px); background: var(--ui-mscc-well); }
.ui-mscc__inbox-head { display: flex; align-items: center; gap: 10px; min-height: 40px; padding: 0 12px 0 14px; }
.ui-mscc__inbox-icon { color: #8cc0f5; }
.ui-mscc .ui-mscc__inbox-title { margin: 0; color: var(--ui-mscc-muted); font-size: 12px; font-weight: 500; letter-spacing: 0.08em; text-transform: uppercase; }
.ui-mscc__count { display: grid; place-items: center; min-width: 18px; height: 18px; margin-left: -4px; padding: 0 5px; border-radius: 5px; background: color-mix(in srgb, #7c6cf0 12%, transparent); color: var(--ui-mscc-ink); font-size: 12px; font-variant-numeric: tabular-nums; }
.ui-mscc__inbox-list { display: grid; }
.ui-mscc__item { display: grid; grid-template-rows: 1fr; transition: grid-template-rows 420ms var(--ui-mscc-ease), opacity 280ms ease; }
.ui-mscc__item[data-gone] { grid-template-rows: 0fr; opacity: 0; }
.ui-mscc__item[data-dim] { opacity: 0.4; }
.ui-mscc__item-in { min-height: 0; overflow: hidden; margin: -3px; padding: 3px; }
.ui-mscc__item + .ui-mscc__item .ui-mscc__ask { margin-top: 4px; }
.ui-mscc__ask { border-radius: var(--aui-radius-lg, 10px); background: var(--ui-mscc-card); box-shadow: var(--ui-mscc-shadow); transition: box-shadow 200ms ease; }
.ui-mscc__ask:hover { box-shadow: var(--ui-mscc-pop); }
.ui-mscc__ask-btn { display: flex; gap: 12px; width: 100%; padding: 9px 14px 10px; border-radius: var(--aui-radius-lg, 10px); }
.ui-mscc__ask-btn:disabled { cursor: default; }
.ui-mscc__ask-icon { margin-top: 3px; color: var(--ui-mscc-amber-icon); }
.ui-mscc__ask[data-status="failed"] .ui-mscc__ask-icon { color: var(--ui-mscc-red); }
.ui-mscc__ask-main { display: grid; gap: 3px; justify-items: start; min-width: 0; }
.ui-mscc__ask-title { color: var(--ui-mscc-strong); font-weight: 500; overflow-wrap: anywhere; }
.ui-mscc__ask-text { color: var(--ui-mscc-text); font-size: 13px; overflow-wrap: anywhere; }
.ui-mscc__chip { display: inline-flex; align-items: center; gap: 8px; height: 22px; margin-top: 1px; padding: 0; color: var(--ui-mscc-ink); font-size: 13px; font-weight: 400; font-variant-numeric: tabular-nums; white-space: nowrap; }
.ui-mscc__chip .ui-mscc__chip-icon { color: var(--ui-mscc-amber-icon); }
.ui-mscc__chip--failed .ui-mscc__chip-icon { color: var(--ui-mscc-red); }
.ui-mscc__chip-icon { width: 12px; height: 12px; }
.ui-mscc__ans { display: grid; grid-template-rows: 0fr; transition: grid-template-rows 380ms var(--ui-mscc-ease); }
.ui-mscc__ans[data-open] { grid-template-rows: 1fr; }
.ui-mscc__ans-in { min-height: 0; overflow: hidden; }
.ui-mscc__ans-row { display: flex; align-items: center; gap: 6px; margin: 0 8px 8px; padding: 5px 5px 5px 10px; border-radius: 8px; background: var(--ui-mscc-wash); }
.ui-mscc__ans-who { flex: 1; min-width: 0; overflow: hidden; color: var(--ui-mscc-muted); text-overflow: ellipsis; white-space: nowrap; }
.ui-mscc__empty { display: flex; align-items: center; justify-content: center; gap: 8px; flex: 1; min-height: 96px; color: var(--ui-mscc-muted); animation: ui-mscc-in 420ms var(--ui-mscc-ease) both; }

@keyframes ui-mscc-in { from { opacity: 0; transform: translateY(6px); } }
@keyframes ui-mscc-pop { from { opacity: 0; transform: scale(0.96); } }
@keyframes ui-mscc-roll { from { opacity: 0; transform: translateY(0.45em); filter: blur(1px); } }
@keyframes ui-mscc-draw { from { stroke-dashoffset: 1; } }
@keyframes ui-mscc-spin { to { transform: rotate(360deg); } }

/* Below 860px the inbox goes under the fleet; narrower, sub-agents go under their lead */
@container (max-width: 859px) {
  .ui-mscc__row { grid-template-columns: minmax(0, 1fr); }
}
@container (max-width: 640px) {
  .ui-mscc__tree { --ui-mscc-side: 0; grid-template-columns: minmax(0, 1fr); }
  .ui-mscc__subs { display: none; }
  .ui-mscc__under { display: grid; gap: 8px; padding-left: 20px; border-left: 1.5px solid var(--ui-mscc-link); margin-left: 18px; animation: ui-mscc-in 420ms var(--ui-mscc-ease) both; }
  .ui-mscc__fleet-head { flex-wrap: wrap; padding: 10px 16px; }
  .ui-mscc__summary { gap: 12px; }
}
@container (max-width: 420px) {
  .ui-mscc__since, .ui-mscc__tree { padding-left: 12px; padding-right: 12px; }
  .ui-mscc__fleet-stats { justify-content: flex-start; margin-left: 0; width: 100%; }
}
/* Touch screens: bigger tap targets */
@media (pointer: coarse) {
  :where(.ui-mscc) .ui-mscc__filter-opt { height: 36px; }
  :where(.ui-mscc) .ui-mscc__btn { height: 36px; padding: 0 14px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-mscc *, .ui-mscc *::before, .ui-mscc *::after { animation: none !important; transition: none !important; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-mscc {
  --ui-mscc-tray: var(--aui-subtle, rgba(255, 255, 255, 0.06));
  --ui-mscc-well: #19191b;
  --ui-mscc-card: var(--aui-surface, #1f1f22);
  --ui-mscc-line: var(--aui-border, rgba(255, 255, 255, 0.08));
  --ui-mscc-strong: var(--aui-ink, #ffffff);
  --ui-mscc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-mscc-text: rgba(255, 255, 255, 0.68);
  --ui-mscc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-mscc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.3));
  --ui-mscc-wash: rgba(255, 255, 255, 0.06);
  --ui-mscc-blue: #5aa7ff;
  --ui-mscc-blue-bg: rgba(74, 150, 255, 0.16);
  --ui-mscc-link: #3b82c4;
  --ui-mscc-green: var(--aui-green, #5fc88a);
  --ui-mscc-green-bg: rgba(95, 200, 138, 0.14);
  --ui-mscc-amber: var(--aui-amber, #f5b25c);
  --ui-mscc-amber-icon: #f0c14b;
  --ui-mscc-amber-bg: rgba(245, 158, 11, 0.16);
  --ui-mscc-red: #ff6b61;
  --ui-mscc-red-bg: rgba(255, 99, 88, 0.15);
  --ui-mscc-dot-done: #e8e8e8;
  --ui-mscc-dot-needs: #f59e3a;
  --ui-mscc-dot-failed: #f26d50;
  --ui-mscc-curve: #a3a3a8;
  --ui-mscc-grid: rgba(255, 255, 255, 0.06);
  --ui-mscc-area: rgba(255, 255, 255, 0.06);
  --ui-mscc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-mscc-pop: 0 0 0 0.5px rgba(255, 255, 255, 0.16), 0 2px 4px 0 rgba(0, 0, 0, 0.5);
  --ui-mscc-primary: var(--aui-primary, rgba(255, 255, 255, 0.9));
  --ui-mscc-on-primary: var(--aui-on-primary, #161618);
  --ui-mscc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
:where(.dark, [data-theme="dark"]) .ui-mscc__tip { background: #f4f4f5; color: #121213; }
`;
