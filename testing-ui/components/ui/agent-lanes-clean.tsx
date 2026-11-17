"use client";

import { useEffect, useId, useLayoutEffect, useRef, useState, type CSSProperties, type ReactNode } from "react";

/*
 * Agent Lanes (clean style) – where every agent is right now, in one flat white card, in a single self-contained file.
 * A live timeline with a lane per agent: tasks are blocks that grow into "now" while they run, finished ones slide
 * out to the left as the clock moves on, dashed curves show who handed work to whom, and a waiting task carries a
 * "Needs you" flag that opens Approve / Reject right on the block. A click on any other block shows what got done.
 * Blocks and hand-off curves sit on one track that moves with the clock, so they always move together.
 * The styles are injected below, so no extra files are needed.
 */

export type LaneTaskStatus = "done" | "running" | "waiting" | "failed";

export type LaneAgent = {
  id: string;
  name: string;
  /** The model under the name, e.g. "Opus 5.5" */
  model?: string;
  /** A logo (sits on a white tile) or an image URL – without one the initials show */
  avatar?: ReactNode;
};

export type LaneTask = {
  id: string;
  /** The lane it runs in */
  agentId: string;
  title: string;
  status: LaneTaskStatus;
  /** When it started, in ms since epoch */
  start: number;
  /** When it ended – without it the block reaches "now" */
  end?: number;
  /** The id of the next agent's task this one handed over to – draws a curve between them */
  handoffTo?: string;
  /** For a waiting task: one sentence on what needs deciding, shown above Approve / Reject */
  ask?: string;
  /** Two or three short points on what got done – shown in the tooltip a click opens */
  summary?: string | string[];
  /** Up to three small logos of the apps the task works in, on white tiles before the title */
  tools?: ReactNode[];
};

export type AgentLanesProps = {
  /** One lane each, top to bottom */
  agents: LaneAgent[];
  tasks: LaneTask[];
  /** How much time the lanes show, in ms – defaults to 30 minutes */
  span?: number;
  /** A clock you control (ms since epoch), e.g. a faster one for a demo – without it the lanes follow real time */
  now?: number;
  /** Approve on a waiting task – without handlers the lanes change the status themselves */
  onApprove?: (task: LaneTask) => void;
  /** Reject on a waiting task */
  onReject?: (task: LaneTask) => void;
  /** Shows an Open link in the tooltip of a block that doesn't wait */
  onOpen?: (task: LaneTask) => void;
  /** Heading in the bar */
  title?: string;
  className?: string;
};

const MIN = 60_000;
const STATUS_TEXT: Record<LaneTaskStatus, string> = { done: "Done", running: "Running", waiting: "Needs you", failed: "Failed" };

type Popover = { id: string; kind: "tip" | "ask" };
type Pos = { left: number; top: number; above: boolean };

export function AgentLanes({
  agents,
  tasks,
  span = 30 * MIN,
  now: nowProp,
  onApprove,
  onReject,
  onOpen,
  title = "Agents",
  className,
}: AgentLanesProps) {
  const uid = useId();

  // Real time, every second – unless the parent drives the clock
  const [ownNow, setOwnNow] = useState(() => Date.now());
  useEffect(() => {
    if (nowProp !== undefined) return;
    const t = window.setInterval(() => setOwnNow(Date.now()), 1000);
    return () => window.clearInterval(t);
  }, [nowProp]);
  const now = nowProp ?? ownNow;

  // Approve / Reject without handlers: the lanes keep the new status themselves while the task still waits
  const [decided, setDecided] = useState<Record<string, { status: LaneTaskStatus; end?: number }>>({});
  const list = tasks.map((t) => (t.status === "waiting" && decided[t.id] ? { ...t, ...decided[t.id] } : t));

  // The track is laid out in fixed time coordinates and slides with the clock
  const [origin] = useState(now);
  const root = useRef<HTMLElement>(null);
  const view = useRef<HTMLDivElement>(null);
  const track = useRef<HTMLDivElement>(null);
  const [size, setSize] = useState({ width: 0, lane: 48 });
  const rows = agents.length;
  useLayoutEffect(() => {
    const el = view.current;
    if (!el) return;
    const measure = () => setSize({ width: el.clientWidth, lane: rows ? el.clientHeight / rows : 48 });
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => ro.disconnect();
  }, [rows]);
  const { width, lane } = size;
  const k = width / span; // px per ms
  const x = (t: number) => (t - origin) * k;

  // Every move lasts as long as the time between two clock ticks, so the track glides without stopping
  const last = useRef({ now, at: 0 });
  useLayoutEffect(() => {
    const el = track.current;
    const prev = last.current;
    if (!el || prev.now === now) return;
    const at = performance.now();
    const jump = now < prev.now || now - prev.now > span / 3 || prev.at === 0;
    el.style.setProperty("--ui-alnc-tick", jump ? "0ms" : `${Math.min(1500, Math.round(at - prev.at))}ms`);
    last.current = { now, at };
  }, [now, span]);

  /* ---------- Popovers ---------- */

  const [pop, setPop] = useState<Popover | null>(null);
  const [pos, setPos] = useState<Pos | null>(null);
  const blocks = useRef(new Map<string, HTMLButtonElement>());
  const popEl = useRef<HTMLDivElement>(null);
  const popTask = pop ? list.find((t) => t.id === pop.id) : undefined;
  // A decision closes once the task stops waiting
  const open = popTask && (pop?.kind === "tip" || popTask.status === "waiting") ? pop : null;

  const close = (focus: boolean) => {
    if (focus && open) blocks.current.get(open.id)?.focus();
    setPop(null);
  };

  // Follow the block while the track moves
  useLayoutEffect(() => {
    if (!open) return;
    const b = blocks.current.get(open.id);
    const r = root.current;
    const p = popEl.current;
    if (!b || !r || !p) return;
    const rr = r.getBoundingClientRect();
    const br = b.getBoundingClientRect();
    const vr = view.current?.getBoundingClientRect() ?? rr;
    const w = p.offsetWidth;
    const h = p.offsetHeight;
    // Centre on the part of the block that is on screen
    const visL = Math.max(br.left, vr.left);
    const visR = Math.min(br.right, vr.right);
    const centre = open.kind === "ask" ? visR - w / 2 - 4 : (visL + visR) / 2;
    const left = Math.max(8, Math.min(rr.width - w - 8, centre - rr.left - w / 2));
    const below = br.bottom - rr.top + 6;
    const above = br.top - rr.top - h - 6;
    const roomBelow = window.innerHeight - br.bottom > h + 12 && below + h <= rr.height + 40;
    const next = roomBelow || above < 0 ? { left, top: below, above: false } : { left, top: above, above: true };
    setPos((p0) => (p0 && Math.abs(p0.left - next.left) < 0.5 && Math.abs(p0.top - next.top) < 0.5 && p0.above === next.above ? p0 : next));
  }, [open, now, width, lane]);

  // Focus Approve when a decision opens; close on a click outside
  useEffect(() => {
    if (!open) return;
    if (open.kind === "ask") popEl.current?.querySelector<HTMLButtonElement>("[data-approve]")?.focus();
    const down = (e: PointerEvent) => {
      const t = e.target as Node;
      if (popEl.current?.contains(t) || blocks.current.get(open.id)?.contains(t)) return;
      setPop(null);
    };
    document.addEventListener("pointerdown", down);
    return () => document.removeEventListener("pointerdown", down);
  }, [open?.id, open?.kind]); // eslint-disable-line react-hooks/exhaustive-deps

  const decide = (task: LaneTask, approve: boolean) => {
    const handler = approve ? onApprove : onReject;
    if (handler) handler(task);
    else setDecided((d) => ({ ...d, [task.id]: approve ? { status: "running" } : { status: "failed", end: now } }));
    close(true);
  };

  /* ---------- Derived ---------- */

  const running = list.filter((t) => t.status === "running").length;
  const waiting = list.filter((t) => t.status === "waiting").length;
  const ticks = axisTicks(span, width);
  const laneOf = new Map(agents.map((a, i) => [a.id, i]));
  const byId = new Map(list.map((t) => [t.id, t]));
  const from = now - span;
  // Only what can still be seen (plus what a visible curve needs)
  const shown = list.filter((t) => laneOf.has(t.agentId) && (t.end ?? now) >= from - span * 0.1 && t.start <= now);

  const curves = shown
    .filter((t) => t.handoffTo && byId.has(t.handoffTo) && laneOf.has(byId.get(t.handoffTo)!.agentId))
    .map((t) => {
      const next = byId.get(t.handoffTo!)!;
      const x1 = x(t.end ?? now);
      const x2 = x(next.start);
      const y1 = ((laneOf.get(t.agentId) ?? 0) + 0.5) * lane;
      const y2 = ((laneOf.get(next.agentId) ?? 0) + 0.5) * lane;
      return { id: t.id, x1, x2, y1, y2, live: next.status === "running" };
    });

  const shift = -(from - origin) * k;

  return (
    <section
      ref={root}
      className={["ui-alnc", className].filter(Boolean).join(" ")}
      aria-labelledby={`${uid}-title`}
      style={{ "--ui-alnc-rows": agents.length } as CSSProperties}
    >
      <style href="ui-agent-lanes-clean" precedence="default">
        {css}
      </style>

      <header className="ui-alnc__bar">
        <SparkIcon />
        <h3 className="ui-alnc__title" id={`${uid}-title`}>
          {title}
        </h3>
        <span className="ui-alnc__counts">
          {running > 0 && (
            <span className="ui-alnc__count" data-tone="run">
              <i aria-hidden="true" />
              {running} running
            </span>
          )}
          {waiting > 0 && (
            <span className="ui-alnc__count" data-tone="wait">
              <i aria-hidden="true" />
              {waiting} needs you
            </span>
          )}
        </span>
        <span className="ui-alnc__span">
          Last <span>{formatSpan(span)}</span>
        </span>
      </header>

      <div className="ui-alnc__card">
        <ul className="ui-alnc__names">
          {agents.map((a) => {
            const mine = list.filter((t) => t.agentId === a.id);
            const wait = mine.some((t) => t.status === "waiting");
            const idle = !wait && !mine.some((t) => t.status === "running");
            return (
              <li key={a.id} className="ui-alnc__agent" data-wait={wait || undefined}>
                <span className="ui-alnc__avatar" aria-hidden="true">
                  {typeof a.avatar === "string" ? <img src={a.avatar} alt="" /> : (a.avatar ?? <span className="ui-alnc__initials">{initials(a.name)}</span>)}
                </span>
                <span className="ui-alnc__who">
                  <span className="ui-alnc__name-row">
                    <span className="ui-alnc__name" dir="auto" title={a.name}>
                      {a.name}
                    </span>
                    {wait ? (
                      <span className="ui-alnc__tag" data-tone="wait">
                        Needs you
                      </span>
                    ) : idle ? (
                      <span className="ui-alnc__tag">Idle</span>
                    ) : null}
                  </span>
                  {a.model && (
                    <span className="ui-alnc__model" dir="auto">
                      {a.model}
                    </span>
                  )}
                </span>
              </li>
            );
          })}
        </ul>

        <div className="ui-alnc__time">
          <div className="ui-alnc__axis" aria-hidden="true">
            {ticks.map((t) => (
              <span key={t} className="ui-alnc__tick" style={{ left: `${(1 - t / span) * 100}%` }}>
                −{formatSpan(t)}
              </span>
            ))}
            <span className="ui-alnc__now">now</span>
          </div>
          <div className="ui-alnc__view" ref={view}>
            <div className="ui-alnc__rows" aria-hidden="true">
              {agents.map((a) => (
                <div key={a.id} className="ui-alnc__row" />
              ))}
              {ticks.map((t) => (
                <span key={t} className="ui-alnc__grid" style={{ left: `${(1 - t / span) * 100}%` }} />
              ))}
            </div>
            <div className="ui-alnc__track" ref={track} style={{ transform: `translate3d(${shift}px, 0, 0)` }}>
              <svg className="ui-alnc__links" aria-hidden="true" width="1" height="1">
                {curves.map((c) => (
                  <Curve key={c.id} {...c} />
                ))}
              </svg>
              {agents.map((a) => (
                <ul key={a.id} className="ui-alnc__lane" aria-label={`${a.name}'s tasks`} style={{ "--ui-alnc-i": laneOf.get(a.id) } as CSSProperties}>
                  {shown
                    .filter((t) => t.agentId === a.id)
                    .map((t) => {
                      const end = t.end ?? now;
                      const isOpen = open?.id === t.id;
                      const label = `${a.name}: ${t.title} – ${STATUS_TEXT[t.status]}, ${t.status === "done" ? "took " : ""}${formatDuration(end - t.start)}`;
                      return (
                        <li key={t.id} className="ui-alnc__item" style={{ left: x(t.start), width: Math.max(2, (end - t.start) * k) }} data-live={t.end === undefined || undefined}>
                          <button
                            type="button"
                            ref={(el) => {
                              if (el) blocks.current.set(t.id, el);
                              else blocks.current.delete(t.id);
                            }}
                            className="ui-alnc__block"
                            data-status={t.status}
                            aria-label={label}
                            aria-expanded={isOpen}
                            aria-haspopup={t.status === "waiting" ? "dialog" : undefined}
                            aria-controls={isOpen ? `${uid}-pop` : undefined}
                            onClick={() => setPop(isOpen ? null : { id: t.id, kind: t.status === "waiting" ? "ask" : "tip" })}
                            onKeyDown={(e) => {
                              if (e.key === "Escape" && isOpen) {
                                e.stopPropagation();
                                close(true);
                              }
                            }}
                          >
                            {t.tools && t.tools.length > 0 && (
                              <span className="ui-alnc__tools" aria-hidden="true">
                                {t.tools.slice(0, 3).map((tool, i) => (
                                  <span key={i} className="ui-alnc__tool">
                                    {tool}
                                  </span>
                                ))}
                              </span>
                            )}
                            <span className="ui-alnc__label" dir="auto">
                              {t.title}
                            </span>
                            {t.status === "waiting" && (
                              <span className="ui-alnc__flag" aria-hidden="true">
                                <WarnIcon />
                                Needs you
                              </span>
                            )}
                          </button>
                        </li>
                      );
                    })}
                </ul>
              ))}
            </div>
          </div>
        </div>
      </div>

      {open && popTask && (
        <div
          ref={popEl}
          id={`${uid}-pop`}
          className={open.kind === "ask" ? "ui-alnc__ask" : "ui-alnc__tip"}
          data-above={pos?.above || undefined}
          data-ready={pos ? true : undefined}
          style={pos ? { left: pos.left, top: pos.top } : { left: 0, top: 0 }}
          role="dialog"
          aria-label={open.kind === "ask" ? `Decide: ${popTask.title}` : `${popTask.title} – ${STATUS_TEXT[popTask.status]}`}
          onKeyDown={(e) => {
            if (e.key === "Escape") {
              e.stopPropagation();
              close(true);
            }
          }}
        >
          {open.kind === "ask" ? (
            <>
              <p className="ui-alnc__ask-title" dir="auto">
                {popTask.title}
              </p>
              <p className="ui-alnc__ask-text" dir="auto">
                {popTask.ask ?? "This step waits for your go-ahead."}
              </p>
              <div className="ui-alnc__ask-actions">
                <button type="button" className="ui-alnc__btn" onClick={() => decide(popTask, false)}>
                  Reject
                </button>
                <button type="button" className="ui-alnc__btn ui-alnc__btn--primary" data-approve onClick={() => decide(popTask, true)}>
                  Approve
                </button>
              </div>
            </>
          ) : (
            <>
              <p className="ui-alnc__tip-head">
                {agents.find((a) => a.id === popTask.agentId)?.name} · {STATUS_TEXT[popTask.status]} · {formatDuration((popTask.end ?? now) - popTask.start)}
              </p>
              {popTask.summary && (
                <ul className="ui-alnc__tip-list">
                  {(Array.isArray(popTask.summary) ? popTask.summary : [popTask.summary]).map((s, i) => (
                    <li key={i} dir="auto">
                      {s}
                    </li>
                  ))}
                </ul>
              )}
              {onOpen && (
                <button type="button" className="ui-alnc__open" onClick={() => onOpen(popTask)}>
                  Open
                  <svg viewBox="0 0 16 16" aria-hidden="true">
                    <path d="M6 4h6v6M12 4l-7.5 7.5" />
                  </svg>
                </button>
              )}
            </>
          )}
        </div>
      )}

      <span className="ui-alnc-sr" role="status" aria-live="polite">
        {waiting === 0 ? "" : `${waiting} ${waiting === 1 ? "task needs" : "tasks need"} you`}
      </span>
    </section>
  );
}

/* ---------- Pieces ---------- */

/** A dashed S-curve from the end of one task to the start of the next agent's task */
function Curve({ x1, x2, y1, y2, live }: { x1: number; x2: number; y1: number; y2: number; live: boolean }) {
  const dx = Math.max(8, Math.min(24, Math.abs(x2 - x1) / 2 + 6));
  return <path className="ui-alnc__link" data-live={live || undefined} d={`M${x1} ${y1}C${x1 + dx} ${y1} ${x2 - dx} ${y2} ${x2} ${y2}`} />;
}

function SparkIcon() {
  return (
    <svg className="ui-alnc__mark" viewBox="0 0 16 16" aria-hidden="true">
      <path d="M6.5 2.5c.4 2.6 1.4 3.6 4 4-2.6.4-3.6 1.4-4 4-.4-2.6-1.4-3.6-4-4 2.6-.4 3.6-1.4 4-4Z" />
      <path d="M12 9.5c.2 1.3.7 1.8 2 2-1.3.2-1.8.7-2 2-.2-1.3-.7-1.8-2-2 1.3-.2 1.8-.7 2-2Z" opacity="0.6" />
    </svg>
  );
}

function WarnIcon() {
  return (
    <svg viewBox="0 0 16 16" aria-hidden="true">
      <path d="M7.13 2.5a1 1 0 0 1 1.74 0l5.2 9.02A1 1 0 0 1 13.2 13H2.8a1 1 0 0 1-.87-1.48Z" />
    </svg>
  );
}

/* ---------- Helpers ---------- */

function initials(name: string) {
  const parts = name.trim().split(/\s+/);
  return ((parts[0]?.[0] ?? "") + (parts.length > 1 ? (parts[parts.length - 1][0] ?? "") : "")).toUpperCase();
}

/** 30 min → "30m", 2 h → "2h", 90 min → "1h 30m" */
function formatSpan(ms: number) {
  const m = Math.round(ms / MIN);
  if (m < 60) return `${m}m`;
  const h = Math.floor(m / 60);
  return m % 60 ? `${h}h ${m % 60}m` : `${h}h`;
}

/** 40s, 12m, 1h 05m */
function formatDuration(ms: number) {
  const s = Math.max(0, Math.round(ms / 1000));
  if (s < 60) return `${s}s`;
  const m = Math.round(s / 60);
  if (m < 60) return `${m}m`;
  return `${Math.floor(m / 60)}h ${String(m % 60).padStart(2, "0")}m`;
}

/** Gridlines back from "now": up to 6 steps of a round size, fewer when the lanes are narrow */
function axisTicks(span: number, width: number) {
  const most = width ? Math.max(2, Math.min(6, Math.floor(width / 64))) : 6;
  const steps = [1, 2, 5, 10, 15, 30, 60, 120, 180, 360, 720, 1440].map((m) => m * MIN);
  const step = steps.find((s) => span / s <= most) ?? span / most;
  const out: number[] = [];
  for (let t = step; t < span - step * 0.4; t += step) out.push(t);
  return out;
}

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-alnc */
.ui-alnc {
  --ui-alnc-card: var(--aui-surface, #ffffff);
  --ui-alnc-strong: var(--aui-ink, #000000);
  --ui-alnc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-alnc-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-alnc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-alnc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.27));
  --ui-alnc-line: var(--aui-border, rgba(0, 0, 0, 0.06));
  --ui-alnc-grid: rgba(0, 0, 0, 0.1);
  --ui-alnc-wash: var(--aui-subtle, rgba(0, 0, 0, 0.05));
  --ui-alnc-tile: #ffffff;
  --ui-alnc-blue: #1f80dc;
  --ui-alnc-blue-edge: #4aa3f0;
  --ui-alnc-run-from: #eef6fe;
  --ui-alnc-run-to: #d9ebfc;
  --ui-alnc-done-bg: rgba(0, 0, 0, 0.055);
  --ui-alnc-done-ink: rgba(0, 0, 0, 0.6);
  --ui-alnc-wait-bg: #fdeedb;
  --ui-alnc-wait-ink: #a85b0a;
  --ui-alnc-wait-dot: #e0900e;
  --ui-alnc-wait-tag: #fdecd3;
  --ui-alnc-fail-bg: #fde5e2;
  --ui-alnc-fail-ink: #d4372b;
  --ui-alnc-link: #8ec2f2;
  --ui-alnc-now-bg: #e3f0fd;
  --ui-alnc-tip: #1c1c1e;
  --ui-alnc-tip-ink: #f5f5f7;
  --ui-alnc-tip-muted: #a1a1a6;
  --ui-alnc-shine: rgba(255, 255, 255, 0.6);
  --ui-alnc-solid: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-alnc-solid-hover: rgba(0, 0, 0, 0.8);
  --ui-alnc-on-solid: var(--aui-on-primary, #fcfcfc);
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-alnc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.06), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-alnc-shadow-hover: 0 0 0 0.5px rgba(0, 0, 0, 0.1), 0 1px 1px -1px rgba(0, 0, 0, 0.12), 0 1px 3px 0 rgba(0, 0, 0, 0.07);
  --ui-alnc-pop: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 12px 32px -8px rgba(0, 0, 0, 0.16), 0 2px 6px rgba(0, 0, 0, 0.05);
  --ui-alnc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-alnc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  --ui-alnc-lane: 50px;
  --ui-alnc-names: 176px;
  position: relative;
  box-sizing: border-box;
  container-type: inline-size;
  width: 100%;
  max-width: 760px;
  /* One white card – the edge is a shadow, not a border */
  border-radius: var(--aui-radius-lg, 10px);
  background: var(--ui-alnc-card);
  box-shadow: var(--aui-shadow-card, var(--ui-alnc-shadow));
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  color: var(--ui-alnc-ink);
  text-align: left;
  -webkit-font-smoothing: antialiased;
}
.ui-alnc *, .ui-alnc *::before, .ui-alnc *::after { box-sizing: border-box; }
:where(.ui-alnc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-alnc) svg { display: block; flex: none; }
.ui-alnc button:focus-visible { outline: 2px solid var(--ui-alnc-focus); outline-offset: 2px; }
:where(.ui-alnc) p { margin: 0; }
:where(.ui-alnc) ul { margin: 0; padding: 0; list-style: none; }
.ui-alnc-sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }

/* ---------- Bar: the heading row at the top of the card ---------- */
.ui-alnc__bar {
  display: flex;
  align-items: center;
  gap: 8px;
  min-height: 50px;
  padding: 8px 16px 8px 18px;
  border-bottom: 0.5px solid var(--ui-alnc-line);
}
.ui-alnc__mark { width: 16px; height: 16px; flex: none; fill: #3e9bff; }
.ui-alnc__title { margin: 0 4px 0 0; font-size: 14px; font-weight: 500; line-height: 20px; color: var(--ui-alnc-strong); }
.ui-alnc__counts { display: flex; flex-wrap: wrap; align-items: center; gap: 2px 14px; flex: 1; min-width: 0; }
.ui-alnc__count { display: inline-flex; align-items: center; gap: 6px; font-size: 13px; color: var(--ui-alnc-muted); white-space: nowrap; animation: ui-alnc-in 360ms var(--ui-alnc-ease) both; }
.ui-alnc__count i { width: 6px; height: 6px; border-radius: 50%; background: var(--ui-alnc-blue); }
.ui-alnc__count[data-tone="wait"] { color: var(--ui-alnc-wait-ink); }
.ui-alnc__count[data-tone="wait"] i { background: var(--ui-alnc-wait-ink); }
.ui-alnc__span {
  flex: none;
  padding: 2px 8px;
  border-radius: calc(var(--aui-radius-sm, 5px) + 1px);
  background: var(--ui-alnc-wash);
  font-size: 13px;
  font-weight: 500;
  color: var(--ui-alnc-ink);
  white-space: nowrap;
}

/* ---------- Lanes ---------- */
.ui-alnc__card {
  display: grid;
  grid-template-columns: var(--ui-alnc-names) minmax(0, 1fr);
  padding: 2px 16px 12px 0;
}

.ui-alnc__names { padding: 26px 0 0 16px; }
.ui-alnc__agent { display: flex; align-items: center; gap: 10px; height: var(--ui-alnc-lane); min-width: 0; }
.ui-alnc__avatar {
  display: grid;
  place-items: center;
  flex: none;
  width: 26px;
  height: 26px;
  overflow: hidden;
  border-radius: 7px;
  background: var(--ui-alnc-tile);
  box-shadow: var(--ui-alnc-shadow);
  color: var(--ui-alnc-ink);
}
.ui-alnc__avatar > svg { width: 15px; height: 15px; }
.ui-alnc__avatar > img { width: 100%; height: 100%; object-fit: cover; }
.ui-alnc__initials { font-size: 11px; font-weight: 500; color: var(--ui-alnc-muted); }
.ui-alnc__who { display: grid; min-width: 0; }
.ui-alnc__name-row { display: flex; align-items: center; gap: 6px; min-width: 0; }
.ui-alnc__name { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 14px; font-weight: 400; line-height: 19px; color: var(--ui-alnc-strong); }
.ui-alnc__model { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 13px; line-height: 18px; color: var(--ui-alnc-muted); }
.ui-alnc__tag {
  flex: none;
  padding: 0 5px;
  border-radius: 4px;
  background: var(--ui-alnc-wash);
  font-size: 12px;
  font-weight: 400;
  line-height: 18px;
  color: var(--ui-alnc-text);
  white-space: nowrap;
  animation: ui-alnc-in 320ms var(--ui-alnc-ease) both;
}
.ui-alnc__tag[data-tone="wait"] { background: var(--ui-alnc-wait-tag); color: var(--ui-alnc-wait-ink); }

.ui-alnc__time { position: relative; min-width: 0; }
.ui-alnc__axis { position: relative; height: 26px; font-size: 11px; line-height: 26px; color: var(--ui-alnc-muted); font-variant-numeric: tabular-nums; }
.ui-alnc__tick { position: absolute; top: 0; transform: translateX(-50%); white-space: nowrap; }
.ui-alnc__now {
  position: absolute;
  top: 6px;
  right: 0;
  padding: 0 5px;
  border-radius: 4px;
  background: var(--ui-alnc-now-bg);
  font-size: 10.5px;
  font-weight: 500;
  line-height: 15px;
  color: var(--ui-alnc-blue);
}
.ui-alnc__view {
  position: relative;
  height: calc(var(--ui-alnc-rows) * var(--ui-alnc-lane));
  overflow: hidden;
  /* Blocks fade out as they slide past the left edge */
  -webkit-mask-image: linear-gradient(90deg, transparent, #000 44px);
  mask-image: linear-gradient(90deg, transparent, #000 44px);
}
.ui-alnc__rows { position: absolute; inset: 0; }
.ui-alnc__row { height: var(--ui-alnc-lane); border-bottom: 0.5px solid var(--ui-alnc-line); }
.ui-alnc__grid { position: absolute; top: 0; bottom: 0; width: 0; border-left: 1px dashed var(--ui-alnc-grid); }

.ui-alnc__track {
  --ui-alnc-tick: 0ms;
  position: absolute;
  inset: 0;
  transition: transform var(--ui-alnc-tick) linear;
  will-change: transform;
}
.ui-alnc__lane { position: absolute; left: 0; right: 0; top: calc(var(--ui-alnc-i) * var(--ui-alnc-lane)); height: var(--ui-alnc-lane); }
.ui-alnc__item {
  position: absolute;
  top: calc((var(--ui-alnc-lane) - 28px) / 2);
  height: 28px;
  transition: width var(--ui-alnc-tick) linear;
  animation: ui-alnc-grow 420ms var(--ui-alnc-ease) both;
}

.ui-alnc__block {
  position: relative;
  display: flex;
  align-items: center;
  gap: 6px;
  width: 100%;
  height: 100%;
  padding: 0 8px;
  overflow: hidden;
  border-radius: calc(var(--aui-radius-sm, 5px) + 1px);
  background: var(--ui-alnc-done-bg);
  color: var(--ui-alnc-done-ink);
  font-size: 13px;
  font-weight: 400;
  line-height: 18px;
  text-align: left;
  white-space: nowrap;
  transition: background-color 300ms ease, color 300ms ease, box-shadow 200ms ease, filter 160ms ease;
}
.ui-alnc__block:hover { filter: brightness(0.98); }
.ui-alnc__block[aria-expanded="true"] { box-shadow: 0 0 0 1.5px var(--ui-alnc-blue-edge); }
.ui-alnc__block[data-status="running"] {
  background: linear-gradient(90deg, var(--ui-alnc-run-from), var(--ui-alnc-run-to));
  color: var(--ui-alnc-blue);
  box-shadow: inset -2px 0 0 var(--ui-alnc-blue-edge);
}
.ui-alnc__block[data-status="running"][aria-expanded="true"] { box-shadow: inset -2px 0 0 var(--ui-alnc-blue-edge), 0 0 0 1.5px var(--ui-alnc-blue-edge); }
.ui-alnc__block[data-status="waiting"] { background: var(--ui-alnc-wait-bg); color: var(--ui-alnc-wait-ink); }
.ui-alnc__block[data-status="failed"] { background: var(--ui-alnc-fail-bg); color: var(--ui-alnc-fail-ink); }
/* Running blocks shimmer */
.ui-alnc__block[data-status="running"]::after {
  content: "";
  position: absolute;
  inset: 0;
  background: linear-gradient(100deg, transparent 30%, var(--ui-alnc-shine) 50%, transparent 70%) 0 0 / 50% 100% no-repeat;
  animation: ui-alnc-shimmer 2.4s ease-in-out infinite;
  pointer-events: none;
}
.ui-alnc__tools { display: flex; gap: 3px; flex: none; }
.ui-alnc__tool {
  display: grid;
  place-items: center;
  width: 16px;
  height: 16px;
  border-radius: 4px;
  background: var(--ui-alnc-tile);
  box-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08);
  color: var(--ui-alnc-strong);
}
.ui-alnc__tool > svg { width: 12px; height: 12px; }
.ui-alnc__label { min-width: 0; overflow: hidden; }
.ui-alnc__flag {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  flex: none;
  margin-left: auto;
  margin-right: -4px;
  padding: 1px 7px 1px 6px;
  border-radius: 4px;
  background: var(--ui-alnc-tile);
  box-shadow: var(--ui-alnc-shadow);
  font-size: 13px;
  line-height: 18px;
  color: var(--ui-alnc-wait-ink);
  animation: ui-alnc-pulse 2s ease-in-out infinite;
}
.ui-alnc__flag svg { width: 11px; height: 11px; fill: var(--ui-alnc-wait-ink); }

/* Hand-off curves */
.ui-alnc__links { position: absolute; left: 0; top: 0; overflow: visible; pointer-events: none; }
.ui-alnc__link {
  fill: none;
  stroke: var(--ui-alnc-link);
  stroke-width: 1.25;
  stroke-dasharray: 3 3;
  stroke-linecap: round;
}
.ui-alnc__link[data-live] { stroke: var(--ui-alnc-blue-edge); animation: ui-alnc-flow 900ms linear infinite; }

/* ---------- Tooltip and decision ---------- */
.ui-alnc__tip,
.ui-alnc__ask { position: absolute; z-index: 5; opacity: 0; }
.ui-alnc__tip[data-ready],
.ui-alnc__ask[data-ready] { opacity: 1; animation: ui-alnc-pop 220ms var(--ui-alnc-ease) both; }
.ui-alnc__tip[data-above],
.ui-alnc__ask[data-above] { transform-origin: bottom center; }
.ui-alnc__tip {
  max-width: min(280px, calc(100% - 16px));
  padding: 9px 12px 10px;
  border-radius: 8px;
  background: var(--ui-alnc-tip);
  box-shadow: 0 8px 24px -6px rgba(0, 0, 0, 0.28), 0 2px 6px rgba(0, 0, 0, 0.1);
  color: var(--ui-alnc-tip-ink);
  transform-origin: top center;
}
.ui-alnc__tip-head { font-size: 12px; line-height: 17px; color: var(--ui-alnc-tip-muted); white-space: nowrap; }
.ui-alnc__tip-list { margin-top: 4px; display: grid; gap: 2px; }
.ui-alnc__tip-list li { position: relative; padding-left: 11px; font-size: 13px; line-height: 19px; }
.ui-alnc__tip-list li::before { content: ""; position: absolute; left: 1px; top: 8px; width: 4px; height: 4px; border-radius: 50%; background: var(--ui-alnc-tip-muted); }
.ui-alnc__open { display: inline-flex; align-items: center; gap: 4px; margin-top: 8px; font-size: 13px; font-weight: 500; color: #8cc4ff; }
.ui-alnc__open svg { width: 12px; height: 12px; fill: none; stroke: currentColor; stroke-width: 1.6; stroke-linecap: round; stroke-linejoin: round; }
.ui-alnc__open:hover { text-decoration: underline; text-underline-offset: 2px; }

.ui-alnc__ask {
  width: min(290px, calc(100% - 16px));
  padding: 12px 14px;
  border-radius: var(--aui-radius-lg, 10px);
  background: var(--ui-alnc-card);
  box-shadow: var(--ui-alnc-pop);
  transform-origin: top right;
}
.ui-alnc__ask-title { font-size: 13px; font-weight: 500; line-height: 20px; color: var(--ui-alnc-strong); }
.ui-alnc__ask-text { margin-top: 2px; font-size: 13px; line-height: 19px; color: var(--ui-alnc-text); }
.ui-alnc__ask-actions { display: flex; justify-content: flex-end; gap: 6px; margin-top: 12px; }
.ui-alnc__btn {
  min-height: 28px;
  padding: 4px 10px;
  border-radius: calc(var(--aui-radius, 7px) - 1px);
  background: var(--ui-alnc-card);
  box-shadow: var(--ui-alnc-shadow);
  font-size: 13px;
  font-weight: 500;
  line-height: 20px;
  color: var(--ui-alnc-strong);
  transition: background-color 140ms ease, box-shadow 140ms ease, transform 160ms var(--ui-alnc-ease);
}
.ui-alnc__btn:hover { box-shadow: var(--ui-alnc-shadow-hover); }
.ui-alnc__btn:active { transform: scale(0.97); }
.ui-alnc__btn--primary { background: var(--ui-alnc-solid); box-shadow: none; color: var(--ui-alnc-on-solid); }
.ui-alnc__btn--primary:hover { background: var(--ui-alnc-solid-hover); box-shadow: none; }

@keyframes ui-alnc-in { from { opacity: 0; transform: translateY(2px); } }
@keyframes ui-alnc-grow { from { opacity: 0; } }
@keyframes ui-alnc-pop { from { opacity: 0; transform: scale(0.96) translateY(-2px); } }
@keyframes ui-alnc-shimmer { from { background-position: -100% 0; } to { background-position: 250% 0; } }
@keyframes ui-alnc-flow { to { stroke-dashoffset: -12; } }
@keyframes ui-alnc-pulse { 50% { box-shadow: 0 0 0 3px color-mix(in srgb, var(--ui-alnc-wait-dot) 16%, transparent), var(--ui-alnc-shadow); } }

/* Narrow: the names column shrinks to the avatars */
@container (max-width: 520px) {
  .ui-alnc__card { grid-template-columns: 52px minmax(0, 1fr); }
  .ui-alnc__who { display: none; }
  .ui-alnc__names { padding-left: 14px; }
  .ui-alnc__agent { position: relative; }
  /* The tags give way to a dot on the avatar */
  .ui-alnc__agent[data-wait]::after {
    content: "";
    position: absolute;
    left: 21px;
    top: calc(50% - 15px);
    width: 9px;
    height: 9px;
    border-radius: 50%;
    background: var(--ui-alnc-wait-dot);
    box-shadow: 0 0 0 2px var(--ui-alnc-card);
  }
  .ui-alnc__bar { padding: 8px 12px 8px 14px; }
  .ui-alnc__counts { gap: 2px 10px; }
  .ui-alnc__flag { font-size: 0; gap: 0; padding: 3px 5px; }
}
@container (max-width: 380px) {
  .ui-alnc__count { font-size: 12px; }
}

/* Touch: taller blocks are easier to hit */
@media (pointer: coarse) {
  .ui-alnc { --ui-alnc-lane: 56px; }
  .ui-alnc__item { height: 34px; top: calc((var(--ui-alnc-lane) - 34px) / 2); }
  .ui-alnc__btn { min-height: 36px; padding: 8px 14px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-alnc__track, .ui-alnc__item { transition: none !important; }
  .ui-alnc__block[data-status="running"]::after { display: none; }
  .ui-alnc__link[data-live], .ui-alnc__flag, .ui-alnc__count, .ui-alnc__tag, .ui-alnc__item { animation: none !important; }
  .ui-alnc__tip[data-ready], .ui-alnc__ask[data-ready] { animation: none; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-alnc {
  --ui-alnc-card: var(--aui-surface, #1c1c1e);
  --ui-alnc-strong: var(--aui-ink, #ffffff);
  --ui-alnc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-alnc-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-alnc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-alnc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.3));
  --ui-alnc-line: var(--aui-border, rgba(255, 255, 255, 0.08));
  --ui-alnc-grid: rgba(255, 255, 255, 0.12);
  --ui-alnc-wash: var(--aui-subtle, rgba(255, 255, 255, 0.07));
  --ui-alnc-tile: #232326;
  --ui-alnc-blue: #5cb0ff;
  --ui-alnc-blue-edge: #4aa3f0;
  --ui-alnc-run-from: rgba(38, 112, 214, 0.3);
  --ui-alnc-run-to: rgba(38, 112, 214, 0.42);
  --ui-alnc-done-bg: rgba(255, 255, 255, 0.07);
  --ui-alnc-done-ink: rgba(255, 255, 255, 0.66);
  --ui-alnc-wait-bg: rgba(214, 120, 30, 0.22);
  --ui-alnc-wait-ink: #eea04f;
  --ui-alnc-wait-dot: #e8a33c;
  --ui-alnc-wait-tag: rgba(214, 120, 30, 0.2);
  --ui-alnc-fail-bg: rgba(220, 60, 50, 0.26);
  --ui-alnc-fail-ink: #ff7b6e;
  --ui-alnc-link: #3d78b8;
  --ui-alnc-now-bg: rgba(64, 150, 255, 0.2);
  --ui-alnc-tip: #2c2c2f;
  --ui-alnc-shine: rgba(255, 255, 255, 0.09);
  --ui-alnc-solid: var(--aui-primary, rgba(255, 255, 255, 0.9));
  --ui-alnc-solid-hover: rgba(255, 255, 255, 0.82);
  --ui-alnc-on-solid: var(--aui-on-primary, #161618);
  --ui-alnc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-alnc-shadow-hover: 0 0 0 0.5px rgba(255, 255, 255, 0.16), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-alnc-pop: 0 0 0 0.5px rgba(255, 255, 255, 0.12), 0 12px 32px -8px rgba(0, 0, 0, 0.6);
  --ui-alnc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
:where(.dark, [data-theme="dark"]) .ui-alnc__flag { background: rgba(0, 0, 0, 0.25); box-shadow: none; }
:where(.dark, [data-theme="dark"]) .ui-alnc__tool { box-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1); }
:where(.dark, [data-theme="dark"]) .ui-alnc__tip { box-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 8px 24px -6px rgba(0, 0, 0, 0.6); }
`;
