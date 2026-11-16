"use client";

import { useCallback, useEffect, useId, useLayoutEffect, useMemo, useRef, useState, type CSSProperties } from "react";
import { HugeiconsIcon, type IconSvgElement } from "@hugeicons/react";
import {
  Brain02Icon,
  Analytics01Icon,
  Calendar03Icon,
  CheckListIcon,
  Comment01Icon,
  InboxIcon,
  Task01Icon,
  PauseIcon,
  PlayIcon,
  RepeatIcon,
  Settings01Icon,
  Shield01Icon,
} from "@hugeicons/core-free-icons";
import { AppShell, EmptyState, Loading, Skeleton, useShellWorkArea, type WorkArea } from "@/components/ui/app-shell";

/*
 * Agent / Schedules – an app screen, in a single self-contained file.
 * What the agent does again and again. On top, the hours around now on one line: the agent's activity up to now,
 * every run a mark – done, running or still to come – and the line climbs at its glowing head while a run fills.
 * Below, every schedule as one row: its rhythm in words, its next run, how the last one ended, what a run costs and
 * a switch to pause it. The Schedule panel says what it does, lists the next five runs (skip any one) and the last
 * runs. It sits in the shared App Shell; the styles are injected below.
 */

/* ---------- Types ---------- */

export type ScheduleOutcome = "done" | "needs" | "failed";

export type AgentSchedule = {
  id: string;
  name: string;
  /** The project it belongs to – shown after the rhythm */
  project?: string;
  /** Its color: the mark in the row and on the line */
  tone?: string;
  /** What it does – the brief it runs with */
  prompt?: string;
  /** Its rhythm in words, e.g. "Every weekday at 7:45" */
  cadence: string;
  /** Its past and coming run times in ms – the line shows the ones around now, the panel the next five */
  runs: number[];
  /** How long a run takes in ms – the ring fills over it (default one minute) */
  duration?: number;
  /** Paused: no coming runs until it's resumed */
  paused?: boolean;
  /** How the last runs ended, newest first */
  history?: { at: number; outcome: ScheduleOutcome; summary: string; cost?: number }[];
  /** What a run costs on average, in euros */
  cost?: number;
};

export type ScheduleLabels = {
  schedules?: string;
  aroundNow?: string;
  agentActivity?: string;
  perTen?: string;
  runningNow?: string;
  next?: string;
  pause?: string;
  resume?: string;
  runNow?: string;
  skip?: string;
  restore?: string;
  skipped?: string;
  paused?: string;
  whatItDoes?: string;
  nextRuns?: string;
  lastRuns?: string;
  noRunsYet?: string;
  noComing?: string;
  perRun?: string;
  done?: string;
  needs?: string;
  failed?: string;
  showAll?: string;
  showLess?: string;
  inAMoment?: string;
  emptyTitle?: string;
  emptyText?: string;
  askInThread?: string;
  nothingOpen?: string;
  nothingOpenText?: string;
  schedule?: string;
  loading?: string;
};

export type AgentSchedulesScreenProps = {
  /** Every schedule. Pass a stable array (state) */
  schedules: AgentSchedule[];
  /** The schedule open on the right when the screen starts */
  defaultSelected?: string | null;
  /** Called when a schedule is paused or resumed – from its switch or the panel */
  onPause?: (id: string, paused: boolean) => void;
  /** Called with Run now – the run shows up on the line at once and fills over the schedule's duration */
  onRunNow?: (id: string) => void;
  /** Called when one coming run is skipped or restored */
  onSkip?: (id: string, at: number, skipped: boolean) => void;
  /** Called when a schedule is opened */
  onSelect?: (id: string) => void;
  /** Called with the label of a sidebar item */
  onNavigate?: (label: string) => void;
  /** Labels, e.g. for a translation */
  labels?: ScheduleLabels;
  /** While your schedules load: a gray chart, gray rows and a gray Schedule panel */
  loading?: boolean;
  /** No schedules at all: No schedules yet, with an Ask in Thread button */
  empty?: boolean;
  /** Extra class on the root */
  className?: string;
};

const L: Required<ScheduleLabels> = {
  schedules: "Schedules",
  aroundNow: "Around now",
  agentActivity: "Agent activity",
  perTen: "/ 10 min",
  runningNow: "Running now",
  next: "Next",
  pause: "Pause",
  resume: "Resume",
  runNow: "Run now",
  skip: "Skip",
  restore: "Restore",
  skipped: "Skipped",
  paused: "Paused",
  whatItDoes: "What it does",
  nextRuns: "Next runs",
  lastRuns: "Last runs",
  noRunsYet: "It hasn't run yet",
  noComing: "Nothing coming",
  perRun: "per run",
  done: "Done",
  needs: "Needs you",
  failed: "Failed",
  showAll: "Show all",
  showLess: "Show less",
  inAMoment: "in a moment",
  emptyTitle: "No schedules yet",
  emptyText: "Ask your agent in the Thread to do something every day, week or month – it shows up here.",
  askInThread: "Ask in Thread",
  nothingOpen: "Nothing open",
  nothingOpenText: "Pick a schedule to see its next runs and how the last ones went.",
  schedule: "Schedule",
  loading: "Loading schedules",
};

/* ---------- Time and money ---------- */

const MIN = 60_000;
const HOUR = 60 * MIN;
const DAY = 24 * HOUR;
const BEFORE = 4 * HOUR;
const AFTER = 8 * HOUR;
const dayStart = (ms: number) => {
  const d = new Date(ms);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
};
const clock = new Intl.DateTimeFormat("en-GB", { hour: "2-digit", minute: "2-digit", hourCycle: "h23" });

/** Today 17:50 · Tomorrow 07:45 · Mon 07:45 · Nov 19 17:50 – another year carries it */
function when(ms: number, now: number) {
  const days = Math.round((dayStart(ms) - dayStart(now)) / DAY);
  const t = clock.format(ms);
  if (days === 0) return `Today ${t}`;
  if (days === 1) return `Tomorrow ${t}`;
  if (days === -1) return `Yesterday ${t}`;
  const d = new Date(ms);
  if (Math.abs(days) < 7) return `${d.toLocaleDateString("en-US", { weekday: "short" })} ${t}`;
  const sameYear = d.getFullYear() === new Date(now).getFullYear();
  return `${d.toLocaleDateString("en-US", sameYear ? { month: "short", day: "numeric" } : { month: "short", day: "numeric", year: "numeric" })} ${t}`;
}

/** in a moment · in 9 min · in 14 h · in 7 days */
function inTime(ms: number, now: number, l: Required<ScheduleLabels>) {
  const m = Math.round((ms - now) / MIN);
  if (m < 1) return l.inAMoment;
  if (m < 60) return `in ${m} min`;
  const h = Math.round(m / 60);
  if (h < 36) return `in ${h} h`;
  const d = Math.round((dayStart(ms) - dayStart(now)) / DAY);
  return d === 1 ? "in 1 day" : `in ${d} days`;
}

const euro = new Intl.NumberFormat("en", { style: "currency", currency: "EUR", minimumFractionDigits: 2, maximumFractionDigits: 2 });
const euroShort = new Intl.NumberFormat("en", { style: "currency", currency: "EUR", notation: "compact", maximumFractionDigits: 1 });
/** €0.42 – a big cost shortens to €1.3K */
const money = (n: number) => (Math.abs(n) >= 1000 ? euroShort.format(n) : euro.format(n));

const isTyping = (t: EventTarget | null) =>
  t instanceof HTMLElement && (t.isContentEditable || t.tagName === "INPUT" || t.tagName === "TEXTAREA" || t.tagName === "SELECT");

function useLatest<T>(value: T) {
  const ref = useRef(value);
  useLayoutEffect(() => {
    ref.current = value;
  });
  return ref;
}

/* ---------- The agent's activity, drawn from the runs ---------- */

/** A quiet base the agent keeps up between runs – the same for the same minute, so the line holds still as time moves */
const base = (t: number) => {
  const m = t / MIN;
  return Math.max(0.05, 0.5 + 0.32 * Math.sin(m / 7.3) + 0.22 * Math.sin(m / 2.9 + 1.3) + 0.14 * Math.sin(m / 1.37 + 0.4));
};
const easeOut = (p: number) => 1 - (1 - p) ** 3;
/** After a run the line settles back – quickly for a short run, over a few minutes for a long one */
const settle = (dur: number) => Math.min(Math.max(dur * 0.6, 20_000), 10 * MIN);

type RunSpan = { start: number; dur: number; amp: number };
function activityAt(t: number, spans: RunSpan[], now: number) {
  let v = base(t);
  for (const s of spans) {
    if (t < s.start) continue;
    const end = s.start + s.dur;
    if (t <= end) v += s.amp * easeOut(Math.min(1, (Math.min(t, now) - s.start) / s.dur));
    else if (now > end && t < end + settle(s.dur)) v += s.amp * (1 - (t - end) / settle(s.dur)) ** 2;
  }
  return v;
}

/** A smooth line through points that never overshoots (monotone cubic) */
function smooth(pts: [number, number][]) {
  if (pts.length < 2) return "";
  const n = pts.length;
  const dx = (i: number) => pts[i + 1][0] - pts[i][0];
  const slope = (i: number) => (dx(i) === 0 ? 0 : (pts[i + 1][1] - pts[i][1]) / dx(i));
  const m: number[] = new Array(n).fill(0);
  for (let i = 1; i < n - 1; i++) {
    const a = slope(i - 1);
    const b = slope(i);
    m[i] = a * b <= 0 ? 0 : (3 * (dx(i - 1) + dx(i))) / ((2 * dx(i) + dx(i - 1)) / a + (dx(i) + 2 * dx(i - 1)) / b);
  }
  m[0] = slope(0);
  m[n - 1] = slope(n - 2);
  let d = `M${pts[0][0].toFixed(1)},${pts[0][1].toFixed(1)}`;
  for (let i = 0; i < n - 1; i++) {
    const h = dx(i) / 3;
    d += `C${(pts[i][0] + h).toFixed(1)},${(pts[i][1] + m[i] * h).toFixed(1)} ${(pts[i + 1][0] - h).toFixed(1)},${(pts[i + 1][1] - m[i + 1] * h).toFixed(1)} ${pts[i + 1][0].toFixed(1)},${pts[i + 1][1].toFixed(1)}`;
  }
  return d;
}

/* ---------- Screen ---------- */

type View = AgentSchedule & {
  tone: string;
  dur: number;
  all: number[];
  /** The runs that weren't skipped */
  live: number[];
  next: number | null;
  running: { start: number; progress: number } | null;
  last?: ScheduleOutcome;
  isPaused: boolean;
};

export function AgentSchedulesScreen({
  schedules,
  defaultSelected = "scan",
  onPause,
  onRunNow,
  onSkip,
  onSelect,
  onNavigate,
  labels,
  loading,
  empty,
  className,
}: AgentSchedulesScreenProps) {
  const l = useMemo(() => ({ ...L, ...labels }), [labels]);
  const uid = useId().replace(/[^a-zA-Z0-9_-]/g, "");
  const pageRef = useRef<HTMLDivElement>(null);
  const paneRef = useRef<HTMLDivElement>(null);
  const waRef = useRef<WorkArea | null>(null);
  const [selected, setSelected] = useState<string | null>(defaultSelected);
  const [live, setLive] = useState("");
  const [pauses, setPauses] = useState<Map<string, { base: AgentSchedule; paused: boolean }>>(() => new Map());
  const [extra, setExtra] = useState<Map<string, number[]>>(() => new Map());
  const [skipped, setSkipped] = useState<Set<string>>(() => new Set());

  const announce = (text: string) => setLive((prev) => (prev === text ? `${text} ` : text));

  /* ----- The clock: every second, four times a second while something runs ----- */

  const [now, setNow] = useState(() => Date.now());
  const anyRunning = useRef(false);
  useEffect(() => {
    let t = 0;
    const tick = () => {
      setNow(Date.now());
      t = window.setTimeout(tick, anyRunning.current ? 250 : 1000);
    };
    t = window.setTimeout(tick, 250);
    return () => window.clearTimeout(t);
  }, []);

  const views: View[] = useMemo(() => {
    if (loading || empty) return [];
    return schedules.map((s, i) => {
      const o = pauses.get(s.id);
      const isPaused = o && o.base === s ? o.paused : !!s.paused;
      const dur = Math.max(1000, s.duration ?? MIN);
      const all = [...new Set([...s.runs, ...(extra.get(s.id) ?? [])])].sort((a, b) => a - b);
      const live = all.filter((r) => !skipped.has(`${s.id}:${r}`));
      // A run already under way finishes even when the schedule is paused
      const runStart = [...live].reverse().find((r) => r <= now && now < r + dur);
      const next = isPaused ? null : (live.find((r) => r > now) ?? null);
      return {
        ...s,
        tone: s.tone ?? TONES[i % TONES.length],
        dur,
        all,
        live,
        next,
        running: runStart != null ? { start: runStart, progress: Math.min(1, (now - runStart) / dur) } : null,
        last: s.history?.[0]?.outcome,
        isPaused,
      };
    });
  }, [schedules, pauses, extra, skipped, now, loading, empty]);

  useLayoutEffect(() => {
    anyRunning.current = views.some((v) => v.running);
  });

  // Rows like a board's list: by next run, paused ones last
  const rows = useMemo(() => [...views].sort((a, b) => (a.next ?? Infinity) - (b.next ?? Infinity)), [views]);
  const open = views.find((v) => v.id === selected) ?? null;
  const active = views.filter((v) => !v.isPaused).length;

  /* ----- Actions ----- */

  const select = useCallback(
    (id: string) => {
      setSelected(id);
      onSelect?.(id);
      const narrow = (pageRef.current?.closest(".ui-as") as HTMLElement | null)?.dataset.narrow !== undefined;
      const wa = waRef.current;
      if (!narrow || !wa) return;
      if (wa.isOpen) {
        wa.setOpen(false);
        requestAnimationFrame(() => wa.show("panel"));
      } else wa.show("panel");
    },
    [onSelect],
  );

  const setPaused = (v: View, paused: boolean) => {
    const base = schedules.find((s) => s.id === v.id) ?? v;
    setPauses((m) => new Map(m).set(v.id, { base, paused }));
    onPause?.(v.id, paused);
    announce(`${v.name}: ${paused ? l.paused.toLowerCase() : "runs again"}`);
  };

  const runNow = (v: View) => {
    if (v.running) return;
    const at = Date.now();
    setExtra((m) => new Map(m).set(v.id, [...(m.get(v.id) ?? []), at]));
    setNow(at);
    onRunNow?.(v.id);
    announce(`${l.runningNow}: ${v.name}`);
  };

  const skip = (v: View, at: number) => {
    const key = `${v.id}:${at}`;
    const was = skipped.has(key);
    setSkipped((s) => {
      const n = new Set(s);
      if (was) n.delete(key);
      else n.add(key);
      return n;
    });
    onSkip?.(v.id, at, !was);
    announce(`${was ? l.restore : l.skipped}: ${v.name}, ${when(at, now)}`);
  };

  /* ----- Keyboard: J / K / ↑ / ↓ from schedule to schedule ----- */

  const lastPointerIn = useRef(false);
  const keyRef = useLatest((e: KeyboardEvent) => {
    if (e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey) return;
    const t = e.target as Node | null;
    const page = pageRef.current;
    const inside = !!t && (!!page?.contains(t) || !!paneRef.current?.contains(t));
    const onBody = t === document.body || t === document.documentElement;
    if (!inside && !(onBody && lastPointerIn.current)) return;
    if (isTyping(e.target) || (e.target as HTMLElement).closest?.("[role=menu], [role=separator], [role=switch]")) return;
    const k = e.key;
    const down = k === "j" || k === "J" || k === "ArrowDown";
    const up = k === "k" || k === "K" || k === "ArrowUp";
    if (!down && !up) return;
    if ((k === "ArrowDown" || k === "ArrowUp") && !(page?.contains(t) || onBody)) return;
    const list = [...(page?.querySelectorAll<HTMLButtonElement>("[data-asch-row]") ?? [])];
    if (!list.length) return;
    e.preventDefault();
    let i = list.findIndex((b) => b === document.activeElement || b.parentElement?.contains(document.activeElement));
    if (i < 0) i = list.findIndex((b) => b.dataset.aschRow === selected);
    const n = i < 0 ? (down ? 0 : list.length - 1) : Math.min(list.length - 1, Math.max(0, i + (down ? 1 : -1)));
    list[n].focus();
    list[n].scrollIntoView({ block: "nearest" });
  });
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => keyRef.current(e);
    const onDown = (e: PointerEvent) => {
      const t = e.target as Node;
      lastPointerIn.current = !!(pageRef.current?.closest(".ui-as")?.contains(t) || pageRef.current?.contains(t) || paneRef.current?.contains(t));
    };
    document.addEventListener("keydown", onKey);
    document.addEventListener("pointerdown", onDown, true);
    return () => {
      document.removeEventListener("keydown", onKey);
      document.removeEventListener("pointerdown", onDown, true);
    };
  }, [keyRef]);

  const outcomeWord = (o?: ScheduleOutcome) => (o === "done" ? l.done : o === "needs" ? l.needs : o === "failed" ? l.failed : "");

  /* ----- Page ----- */

  const page = (
    <div ref={pageRef} className={["ui-as-page ui-as-page--full ui-asch", className].filter(Boolean).join(" ")}>
      <style href="ui-agent-schedules" precedence="default">
        {css}
      </style>
      <ShellBridge onWorkArea={(wa) => (waRef.current = wa)} />
      <header className="ui-asch-head">
        <h1 className="ui-asch-title">{l.schedules}</h1>
        {!loading && (
          <span className="ui-asch-faint ui-asch-num" aria-label={`${active} of ${views.length} running on schedule`}>
            {active} / {views.length}
          </span>
        )}
      </header>
      <div className="ui-asch-scroll">
        <div className="ui-asch-col">
          {loading ? (
            <Loading label={l.loading} className="ui-asch-loading">
              <section className="ui-asch-section">
                <h2 className="ui-asch-label">{l.aroundNow}</h2>
                <div className="ui-asch-card ui-asch-line">
                  <div className="ui-asch-line__top">
                    <span>{l.agentActivity}</span>
                    <Skeleton width={88} height={8} />
                  </div>
                  <Skeleton width="100%" height={104} radius={6} className="ui-asch-skel-chart" />
                  <Skeleton width={220} height={8} />
                </div>
              </section>
              <section className="ui-asch-section">
                <h2 className="ui-asch-label">{l.schedules}</h2>
                <ul className="ui-asch-rows">
                  {Array.from({ length: 7 }, (_, i) => (
                    <li key={i} className="ui-asch-row ui-asch-row--skel">
                      <span className="ui-asch-row__main">
                        <Skeleton width={8} height={8} radius={2} />
                        <span className="ui-asch-row__text">
                          <Skeleton width={[124, 96, 140, 112, 104, 120, 132][i]} height={10} />
                          <Skeleton width={[132, 160, 124, 152, 120, 104, 132][i]} height={10} className="ui-asch-row__cadence" />
                        </span>
                        <span className="ui-asch-row__next">
                          <Skeleton width={[112, 128, 104, 120, 136, 116, 100][i]} height={10} />
                        </span>
                        <span className="ui-asch-row__last">
                          <Skeleton width={40} height={18} radius={4} />
                        </span>
                        <span className="ui-asch-row__cost">
                          <Skeleton width={32} height={8} />
                        </span>
                      </span>
                      <Skeleton width={30} height={18} radius={9} />
                    </li>
                  ))}
                </ul>
              </section>
            </Loading>
          ) : views.length === 0 ? (
            <EmptyState
              className="ui-asch-empty"
              icon={Calendar03Icon}
              title={l.emptyTitle}
              text={l.emptyText}
              action={{ label: l.askInThread, icon: Comment01Icon, onClick: () => onNavigate?.("Thread") }}
            />
          ) : (
            <>
              <section className="ui-asch-section" aria-labelledby={`${uid}-now`}>
                <h2 className="ui-asch-label" id={`${uid}-now`}>
                  {l.aroundNow}
                </h2>
                <Chart views={views} now={now} l={l} selected={selected} onOpen={select} />
              </section>

              <section className="ui-asch-section" aria-labelledby={`${uid}-list`}>
                <h2 className="ui-asch-label" id={`${uid}-list`}>
                  {l.schedules}
                </h2>
                <ul className="ui-asch-rows">
                  {rows.map((v) => (
                    <li key={v.id} className="ui-asch-row" data-selected={v.id === selected || undefined} data-paused={v.isPaused || undefined} data-running={v.running ? "" : undefined}>
                      <button
                        type="button"
                        className="ui-asch-row__main"
                        data-asch-row={v.id}
                        aria-current={v.id === selected || undefined}
                        aria-label={[v.name, v.cadence, v.isPaused ? l.paused : v.next != null ? `next ${when(v.next, now)}` : l.noComing, v.last ? `last run ${outcomeWord(v.last)}` : null]
                          .filter(Boolean)
                          .join(", ")}
                        onClick={() => select(v.id)}
                      >
                        <ToneMark v={v} />
                        <span className="ui-asch-row__text" aria-hidden="true">
                          <span className="ui-asch-row__name" dir="auto" title={v.name}>
                            {v.name}
                          </span>
                          <span className="ui-asch-row__cadence" dir="auto" title={v.cadence}>
                            {v.cadence}
                          </span>
                          <span className="ui-asch-row__nextline ui-asch-num">
                            {v.isPaused ? l.paused : v.next != null ? `${when(v.next, now)} · ${inTime(v.next, now, l)}` : l.noComing}
                          </span>
                        </span>
                        <span className="ui-asch-row__next ui-asch-num" aria-hidden="true">
                          {v.isPaused ? (
                            <span className="ui-asch-faint">{l.paused}</span>
                          ) : v.next != null ? (
                            <>
                              <span>{when(v.next, now)}</span>
                              <span className="ui-asch-faint ui-asch-row__rel">{inTime(v.next, now, l)}</span>
                            </>
                          ) : (
                            <span className="ui-asch-faint">{l.noComing}</span>
                          )}
                        </span>
                        <span className="ui-asch-row__last" aria-hidden="true">
                          {v.last && (
                            <span className="ui-asch-badge" data-outcome={v.last}>
                              {outcomeWord(v.last)}
                            </span>
                          )}
                        </span>
                        <span className="ui-asch-row__cost ui-asch-num" aria-hidden="true">
                          {v.cost != null ? money(v.cost) : ""}
                        </span>
                      </button>
                      <button
                        type="button"
                        role="switch"
                        className="ui-asch-switch"
                        aria-checked={!v.isPaused}
                        aria-label={`${v.name}: ${v.isPaused ? l.resume : l.pause}`}
                        title={v.isPaused ? l.resume : l.pause}
                        onClick={() => setPaused(v, !v.isPaused)}
                      >
                        <span className="ui-asch-switch__knob" />
                      </button>
                    </li>
                  ))}
                </ul>
              </section>
            </>
          )}
        </div>
      </div>
      <p className="ui-asch-sr" role="status" aria-live="polite">
        {live}
      </p>
    </div>
  );

  /* ----- Schedule panel ----- */

  const panel = (
    <div ref={paneRef} className="ui-asch-pane">
      <style href="ui-agent-schedules" precedence="default">
        {css}
      </style>
      {loading ? (
        <Loading label={l.loading} className="ui-asch-panel">
          <div className="ui-asch-phead">
            <span className="ui-asch-phead__title">
              <Skeleton width={8} height={8} radius={2} />
              <Skeleton width={136} height={12} />
            </span>
            <Skeleton width={184} height={8} className="ui-asch-skel-sub" />
          </div>
          <div className="ui-asch-actions">
            <Skeleton width={92} height={28} radius={6} />
            <Skeleton width={72} height={28} radius={6} />
          </div>
          <div className="ui-asch-psection">
            <h3 className="ui-asch-label">{l.whatItDoes}</h3>
            <div className="ui-asch-brief ui-asch-brief--skel">
              <Skeleton width="92%" height={10} />
              <Skeleton width="70%" height={10} />
            </div>
          </div>
          <div className="ui-asch-psection">
            <h3 className="ui-asch-label">{l.nextRuns}</h3>
            <div className="ui-asch-card ui-asch-list">
              {[0, 1].map((i) => (
                <div key={i} className="ui-asch-run">
                  <Skeleton width={[112, 100][i]} height={10} />
                  <Skeleton width={52} height={8} />
                </div>
              ))}
            </div>
          </div>
          <div className="ui-asch-psection">
            <h3 className="ui-asch-label">{l.lastRuns}</h3>
            <div className="ui-asch-card ui-asch-list">
              {[0, 1, 2].map((i) => (
                <div key={i} className="ui-asch-hist">
                  <span className="ui-asch-hist__text">
                    <Skeleton width={[180, 120, 150][i]} height={10} />
                    <Skeleton width={[92, 80, 96][i]} height={8} />
                  </span>
                  <Skeleton width={40} height={18} radius={4} />
                </div>
              ))}
            </div>
          </div>
        </Loading>
      ) : open ? (
        <SchedulePanel
          key={open.id}
          v={open}
          now={now}
          l={l}
          skipped={skipped}
          outcomeWord={outcomeWord}
          onRunNow={() => runNow(open)}
          onPause={() => setPaused(open, !open.isPaused)}
          onSkip={(at) => skip(open, at)}
        />
      ) : (
        <div className="ui-asch-pempty">
          <EmptyState bare title={l.nothingOpen} text={l.nothingOpenText} />
        </div>
      )}
    </div>
  );

  return (
    <AppShell
      active="Schedules"
      workspace="Fieldwork"
      user={{ name: "Alex Morgan" }}
      nav={NAV}
      groups={GROUPS}
      sideCards={false}
      onNavigate={onNavigate}
      panelTitle={l.schedule}
      panel={panel}
      panelHeading={
        <span className="ui-asch-ptab">
          <Icon icon={Comment01Icon} size={14} />
          <span>{!loading && open ? open.name : l.schedules}</span>
        </span>
      }
    >
      {page}
    </AppShell>
  );
}

/** Reads the shell's work area from inside the page, so a schedule can open the sheet on a phone */
function ShellBridge({ onWorkArea }: { onWorkArea: (wa: WorkArea | null) => void }) {
  const wa = useShellWorkArea();
  useEffect(() => {
    onWorkArea(wa);
  });
  return null;
}

/* ---------- Around now ---------- */

const CH = 136; // chart height with its time axis
const TOP = 30; // room for the run marks
const AXIS = 22;

function Chart({ views, now, l, selected, onOpen }: { views: View[]; now: number; l: Required<ScheduleLabels>; selected: string | null; onOpen: (id: string) => void }) {
  const ref = useRef<HTMLDivElement>(null);
  const [w, setW] = useState(640);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const ro = new ResizeObserver(([e]) => setW(Math.max(200, Math.round(e.contentRect.width))));
    ro.observe(el);
    setW(Math.max(200, Math.round(el.getBoundingClientRect().width)));
    return () => ro.disconnect();
  }, []);

  const start = now - BEFORE;
  const end = now + AFTER;
  const x = (t: number) => ((t - start) / (end - start)) * w;
  const plotH = CH - AXIS;
  const MAXV = 10;
  const y = (v: number) => plotH - 2 - (Math.min(v, MAXV) / MAXV) * (plotH - TOP - 4);

  // Runs that happened (or happen now) shape the line; a run's height follows what it costs
  const spans: RunSpan[] = [];
  for (const v of views) for (const r of v.live) if (r <= now && r + v.dur + settle(v.dur) > start - HOUR) spans.push({ start: r, dur: v.dur, amp: Math.min(7, 3 + (v.cost ?? 0.3) * 1.3) });

  const ts = new Set<number>();
  const step = 5 * MIN;
  for (let t = Math.ceil(start / step) * step; t < now; t += step) ts.add(t);
  ts.add(start);
  for (const s of spans) {
    const d = settle(s.dur);
    for (const t of [s.start - 1, s.start, s.start + s.dur * 0.5, s.start + s.dur, s.start + s.dur + d / 2, s.start + s.dur + d]) if (t > start && t < now) ts.add(t);
  }
  ts.add(now);
  const pts = [...ts].sort((a, b) => a - b).map((t) => [x(t), y(activityAt(t, spans, now))] as [number, number]);
  const line = smooth(pts);
  const head = pts[pts.length - 1];
  const perTen = Math.max(0, Math.round(activityAt(now, spans, now)));

  // The hours on the axis, every two
  const ticks: number[] = [];
  const first = new Date(start);
  first.setMinutes(0, 0, 0);
  for (let t = first.getTime() + HOUR; t <= end; t += HOUR) if (new Date(t).getHours() % 2 === 0) ticks.push(t);

  const marks = views.flatMap((v) =>
    v.live
      .filter((r) => r >= start && r <= end && !(v.isPaused && r > now))
      .map((r) => {
        const state: "past" | "running" | "coming" = v.running?.start === r ? "running" : r <= now ? "past" : "coming";
        const hist = v.history?.find((h) => Math.abs(h.at - r) < 2 * MIN);
        return { v, at: r, state, hist };
      }),
  );

  const running = views.filter((v) => v.running).sort((a, b) => b.running!.start - a.running!.start)[0];
  const next = views.filter((v) => v.next != null).sort((a, b) => a.next! - b.next!)[0];

  const words = (m: (typeof marks)[number]) =>
    m.state === "running"
      ? `running, ${Math.round(m.v.running!.progress * 100)}%`
      : m.state === "coming"
        ? inTime(m.at, now, l)
        : m.hist
          ? m.hist.outcome === "done"
            ? l.done
            : m.hist.outcome === "needs"
              ? l.needs
              : l.failed
          : "ran";

  // The chip sits beside the glowing head, inside the chart
  const chipLeft = Math.min(w - 170, head[0] + 12);
  const chipTop = Math.max(TOP - 6, head[1] - 34);

  return (
    <div className="ui-asch-card ui-asch-line">
      <div className="ui-asch-line__top">
        <span>{l.agentActivity}</span>
        <span className="ui-asch-num">
          <b>{perTen}</b> {perTen === 1 ? "action" : "actions"} {l.perTen}
        </span>
      </div>
      <div ref={ref} className="ui-asch-chart" style={{ height: CH }}>
        <svg width={w} height={CH} viewBox={`0 0 ${w} ${CH}`} aria-hidden="true" focusable="false">
          {[0.33, 0.66].map((f) => (
            <line key={f} className="ui-asch-grid" x1={0} x2={w} y1={TOP + (plotH - TOP) * f} y2={TOP + (plotH - TOP) * f} />
          ))}
          <line className="ui-asch-axis" x1={0} x2={w} y1={plotH} y2={plotH} />
          {ticks.map((t) => (
            <text key={t} className="ui-asch-tick" x={x(t)} y={CH - 6} textAnchor="middle">
              {clock.format(t)}
            </text>
          ))}
          {marks.map((m) => (
            <line
              key={`${m.v.id}-${m.at}-l`}
              className="ui-asch-mline"
              data-state={m.state}
              x1={x(m.at)}
              x2={x(m.at)}
              y1={TOP - 16}
              y2={plotH}
              style={{ stroke: m.v.tone }}
            />
          ))}
          <line className="ui-asch-now" x1={x(now)} x2={x(now)} y1={4} y2={plotH} />
          <path className="ui-asch-path" d={line} />
          <circle className="ui-asch-halo" data-running={running ? "" : undefined} cx={head[0]} cy={head[1]} r={7} />
          <circle className="ui-asch-head" cx={head[0]} cy={head[1]} r={3} />
        </svg>
        {marks.map((m) => (
          <button
            key={`${m.v.id}-${m.at}`}
            type="button"
            className="ui-asch-mark"
            data-state={m.state}
            data-selected={m.v.id === selected || undefined}
            style={{ left: x(m.at), ["--tone" as string]: m.v.tone } as CSSProperties}
            aria-label={`${m.v.name}, ${clock.format(m.at)}, ${words(m)}`}
            title={`${m.v.name} · ${clock.format(m.at)}`}
            onClick={() => onOpen(m.v.id)}
          >
            {m.state === "running" ? <Ring progress={m.v.running!.progress} tone={m.v.tone} size={12} /> : <span className="ui-asch-mark__dot" />}
          </button>
        ))}
        {running && (
          <span className="ui-asch-chip" style={{ left: chipLeft, top: chipTop }} aria-hidden="true">
            <Ring progress={running.running!.progress} tone="var(--ui-asch-line)" size={10} />
            <span className="ui-asch-chip__name">{running.name}</span>
            <span className="ui-asch-faint ui-asch-num">{Math.round(running.running!.progress * 100)}%</span>
          </span>
        )}
      </div>
      <p className="ui-asch-say" role="status">
        {running ? (
          <>
            <span className="ui-asch-say__dot" data-live="" aria-hidden="true" />
            <b>{l.runningNow}:</b>
            <span className="ui-asch-say__name" dir="auto">
              {running.name}
            </span>
            <span className="ui-asch-faint ui-asch-num" aria-hidden="true">
              · {Math.round(running.running!.progress * 100)}%
            </span>
          </>
        ) : next ? (
          <>
            <b>{l.next}:</b>
            <span className="ui-asch-say__name" dir="auto">
              {next.name}
            </span>
            <span className="ui-asch-faint ui-asch-num">
              · {clock.format(next.next!)}, {inTime(next.next!, now, l)}
            </span>
          </>
        ) : (
          <span className="ui-asch-faint">{l.noComing}</span>
        )}
      </p>
    </div>
  );
}

/** A ring that fills over a run */
function Ring({ progress, tone, size }: { progress: number; tone: string; size: number }) {
  const r = size / 2 - 1.25;
  const c = 2 * Math.PI * r;
  return (
    <svg className="ui-asch-ring" width={size} height={size} viewBox={`0 0 ${size} ${size}`} aria-hidden="true" focusable="false" style={{ color: tone }}>
      <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke="currentColor" strokeOpacity={0.25} strokeWidth={2} />
      <circle
        cx={size / 2}
        cy={size / 2}
        r={r}
        fill="none"
        stroke="currentColor"
        strokeWidth={2}
        strokeLinecap="round"
        strokeDasharray={`${(c * Math.max(0.02, progress)).toFixed(2)} ${c.toFixed(2)}`}
        transform={`rotate(-90 ${size / 2} ${size / 2})`}
      />
    </svg>
  );
}

function ToneMark({ v }: { v: View }) {
  if (v.running) return <Ring progress={v.running.progress} tone={v.tone} size={10} />;
  return <span className="ui-asch-tone" data-paused={v.isPaused || undefined} style={{ ["--tone" as string]: v.tone } as CSSProperties} aria-hidden="true" />;
}

/* ---------- Schedule panel ---------- */

function SchedulePanel({
  v,
  now,
  l,
  skipped,
  outcomeWord,
  onRunNow,
  onPause,
  onSkip,
}: {
  v: View;
  now: number;
  l: Required<ScheduleLabels>;
  skipped: Set<string>;
  outcomeWord: (o?: ScheduleOutcome) => string;
  onRunNow: () => void;
  onPause: () => void;
  onSkip: (at: number) => void;
}) {
  const coming = v.all.filter((r) => r > now).slice(0, 5);
  return (
    <div className="ui-asch-panel">
      <div className="ui-asch-phead">
        <span className="ui-asch-phead__title">
          <ToneMark v={v} />
          <h2 className="ui-asch-ptitle" dir="auto">
            {v.name}
          </h2>
        </span>
        <span className="ui-asch-psub" dir="auto">
          <Icon icon={RepeatIcon} size={12} />
          <span>{[v.cadence, v.project].filter(Boolean).join(" · ")}</span>
        </span>
      </div>

      <div className="ui-asch-actions">
        <button type="button" className="ui-asch-btn ui-asch-btn--dark" data-running={v.running ? "" : undefined} disabled={!!v.running} onClick={onRunNow}>
          <Icon icon={PlayIcon} size={14} />
          {v.running ? `${l.runningNow}` : l.runNow}
        </button>
        <button type="button" className="ui-asch-btn" aria-pressed={v.isPaused} onClick={onPause}>
          <Icon icon={v.isPaused ? PlayIcon : PauseIcon} size={14} />
          {v.isPaused ? l.resume : l.pause}
        </button>
        {v.cost != null && (
          <span className="ui-asch-faint ui-asch-num ui-asch-actions__cost">
            {money(v.cost)} {l.perRun}
          </span>
        )}
      </div>

      {v.prompt && (
        <section className="ui-asch-psection">
          <h3 className="ui-asch-label">{l.whatItDoes}</h3>
          <Brief text={v.prompt} l={l} />
        </section>
      )}

      <section className="ui-asch-psection">
        <h3 className="ui-asch-label">{l.nextRuns}</h3>
        {v.isPaused ? (
          <p className="ui-asch-faint ui-asch-note">{l.paused}</p>
        ) : coming.length ? (
          <ul className="ui-asch-card ui-asch-list">
            {coming.map((r) => {
              const isSkipped = skipped.has(`${v.id}:${r}`);
              return (
                <li key={r} className="ui-asch-run" data-skipped={isSkipped || undefined}>
                  <span className="ui-asch-run__when ui-asch-num">{when(r, now)}</span>
                  <span className="ui-asch-faint ui-asch-num">{isSkipped ? l.skipped : inTime(r, now, l)}</span>
                  <button type="button" className="ui-asch-textbtn" aria-label={`${isSkipped ? l.restore : l.skip}: ${when(r, now)}`} onClick={() => onSkip(r)}>
                    {isSkipped ? l.restore : l.skip}
                  </button>
                </li>
              );
            })}
          </ul>
        ) : (
          <p className="ui-asch-faint ui-asch-note">{l.noComing}</p>
        )}
      </section>

      <section className="ui-asch-psection">
        <h3 className="ui-asch-label">{l.lastRuns}</h3>
        {v.history?.length ? (
          <ul className="ui-asch-card ui-asch-list">
            {v.history.map((h, i) => (
              <li key={`${h.at}-${i}`} className="ui-asch-hist" data-fresh={now - h.at < 20_000 || undefined}>
                <span className="ui-asch-hist__text">
                  <span className="ui-asch-hist__sum" dir="auto">
                    {h.summary}
                  </span>
                  <span className="ui-asch-faint ui-asch-num">{[when(h.at, now), h.cost != null ? money(h.cost) : null].filter(Boolean).join(" · ")}</span>
                </span>
                <span className="ui-asch-badge" data-outcome={h.outcome}>
                  {outcomeWord(h.outcome)}
                </span>
              </li>
            ))}
          </ul>
        ) : (
          <p className="ui-asch-faint ui-asch-note">{l.noRunsYet}</p>
        )}
      </section>
    </div>
  );
}

/** A long brief shows six lines, with Show all */
function Brief({ text, l }: { text: string; l: Required<ScheduleLabels> }) {
  const ref = useRef<HTMLQuoteElement>(null);
  const [cut, setCut] = useState(false);
  const [all, setAll] = useState(false);
  useEffect(() => {
    const el = ref.current;
    if (!el || all) return;
    const check = () => setCut(el.scrollHeight > el.clientHeight + 1);
    check();
    const ro = new ResizeObserver(check);
    ro.observe(el);
    return () => ro.disconnect();
  }, [text, all]);
  return (
    <div>
      <blockquote ref={ref} className="ui-asch-brief" dir="auto" data-all={all || undefined}>
        {text}
      </blockquote>
      {(cut || all) && (
        <button type="button" className="ui-asch-textbtn ui-asch-brief__more" aria-expanded={all} onClick={() => setAll((x) => !x)}>
          {all ? l.showLess : l.showAll}
        </button>
      )}
    </div>
  );
}

const Icon = ({ icon, size = 14 }: { icon: IconSvgElement; size?: number }) => (
  <HugeiconsIcon icon={icon} size={size} strokeWidth={1.5} color="currentColor" aria-hidden="true" focusable="false" className="ui-asch-icon" />
);

const TONES = ["#f28a2e", "#a651f0", "#0090ff", "#30a46c", "#12a594", "#e5484d", "#8d8d8d"];

const NAV = [
  { label: "Thread", icon: Comment01Icon },
  { label: "Inbox", icon: InboxIcon, count: 5 },
  { label: "Tasks", icon: CheckListIcon },
  { label: "Memory", icon: Brain02Icon },
];
const GROUPS = [
  {
    label: "Workspace",
    items: [
      { label: "Schedules", icon: Calendar03Icon },
      { label: "Activity", icon: Task01Icon },
      { label: "Usage", icon: Analytics01Icon },
      { label: "Permissions", icon: Shield01Icon },
      { label: "Settings", icon: Settings01Icon },
    ],
  },
];

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-asch */
.ui-asch, .ui-asch-pane {
  --ui-asch-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-asch-text: var(--aui-text, rgba(0, 0, 0, 0.61));
  --ui-asch-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-asch-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.27));
  --ui-asch-line-c: var(--aui-border, rgba(0, 0, 0, 0.06));
  --ui-asch-grid: rgba(0, 0, 0, 0.05);
  --ui-asch-wash: var(--aui-subtle, rgba(0, 0, 0, 0.04));
  --ui-asch-hover: rgba(0, 0, 0, 0.03);
  --ui-asch-card: var(--aui-surface, #ffffff);
  --ui-asch-line: var(--aui-blue, #0090ff);
  --ui-asch-switch: var(--aui-blue, #0090ff);
  --ui-asch-switch-off: rgba(0, 0, 0, 0.12);
  --ui-asch-chip: rgba(0, 0, 0, 0.05);
  --ui-asch-needs: #b25e00;
  --ui-asch-needs-bg: rgba(255, 156, 0, 0.14);
  --ui-asch-failed: #ce2c31;
  --ui-asch-failed-bg: rgba(229, 72, 77, 0.1);
  --ui-asch-solid: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-asch-solid-hover: rgba(0, 0, 0, 0.78);
  --ui-asch-on-solid: var(--aui-on-primary, #ffffff);
  --ui-asch-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 1px 2px rgba(0, 0, 0, 0.05);
  --ui-asch-shadow-hover: 0 0 0 0.5px rgba(0, 0, 0, 0.12), 0 1px 3px rgba(0, 0, 0, 0.07);
  --ui-asch-card-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 1px 2px rgba(0, 0, 0, 0.03);
  --ui-asch-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-asch-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  box-sizing: border-box;
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  line-height: 20px;
  color: var(--ui-asch-text);
  text-align: left;
  -webkit-font-smoothing: antialiased;
}
:where(.dark, [data-theme="dark"]) :is(.ui-asch, .ui-asch-pane) {
  --ui-asch-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-asch-text: var(--aui-text, rgba(255, 255, 255, 0.62));
  --ui-asch-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-asch-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.28));
  --ui-asch-line-c: var(--aui-border, rgba(255, 255, 255, 0.07));
  --ui-asch-grid: rgba(255, 255, 255, 0.05);
  --ui-asch-wash: var(--aui-subtle, rgba(255, 255, 255, 0.055));
  --ui-asch-hover: rgba(255, 255, 255, 0.035);
  --ui-asch-card: transparent;
  --ui-asch-line: var(--aui-blue, #3b9eff);
  --ui-asch-switch: var(--aui-blue, #3b9eff);
  --ui-asch-switch-off: rgba(255, 255, 255, 0.16);
  --ui-asch-chip: rgba(255, 255, 255, 0.07);
  --ui-asch-needs: #f0a73a;
  --ui-asch-needs-bg: rgba(255, 156, 0, 0.16);
  --ui-asch-failed: #ff9592;
  --ui-asch-failed-bg: rgba(229, 72, 77, 0.16);
  --ui-asch-solid: var(--aui-primary, rgba(255, 255, 255, 0.9));
  --ui-asch-solid-hover: rgba(255, 255, 255, 0.8);
  --ui-asch-on-solid: var(--aui-on-primary, #161618);
  --ui-asch-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px rgba(0, 0, 0, 0.4);
  --ui-asch-shadow-hover: 0 0 0 0.5px rgba(255, 255, 255, 0.16), 0 1px 2px rgba(0, 0, 0, 0.4);
  --ui-asch-card-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.09);
  --ui-asch-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
.ui-asch *, .ui-asch *::before, .ui-asch *::after,
.ui-asch-pane *, .ui-asch-pane *::before, .ui-asch-pane *::after { box-sizing: border-box; }
:where(.ui-asch, .ui-asch-pane) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; text-align: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-asch, .ui-asch-pane) :is(h1, h2, h3, p, ul, blockquote) { margin: 0; padding: 0; }
:where(.ui-asch, .ui-asch-pane) ul { list-style: none; }
:where(.ui-asch, .ui-asch-pane) svg { display: block; flex: none; }
:where(.ui-asch, .ui-asch-pane) button:focus-visible { outline: 2px solid var(--ui-asch-focus); outline-offset: -2px; }
.ui-asch-num { font-variant-numeric: tabular-nums; }
.ui-asch-faint { color: var(--ui-asch-faint); white-space: nowrap; }
.ui-asch-sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; }
/* Headings keep their own type wherever the screen is placed */
.ui-asch h2.ui-asch-label, .ui-asch-pane h2.ui-asch-ptitle, .ui-asch-pane h3.ui-asch-label { margin: 0; letter-spacing: normal; }
.ui-asch h2.ui-asch-label { font-size: 12px; font-weight: 500; }

/* ---------- Page ---------- */

.ui-asch { position: relative; display: flex; flex-direction: column; width: 100%; height: 100%; min-height: 0; container: asch / inline-size; }
.ui-asch-head {
  display: flex;
  align-items: center;
  gap: 10px;
  flex: none;
  height: calc(48px + var(--ui-as-reserve-start, 0px) / 12);
  padding: calc(var(--ui-as-reserve-start, 0px) / 12) max(12px, calc(var(--ui-as-reserve-end, 0px) + 4px)) 0 max(20px, calc(var(--ui-as-reserve-start, 0px) + 4px));
  border-bottom: 0.5px solid var(--ui-asch-line-c);
}
.ui-asch-title { font-size: 13px; font-weight: 500; line-height: 20px; color: var(--ui-asch-ink); }
.ui-asch-scroll { flex: 1; min-height: 0; overflow-y: auto; overscroll-behavior: contain; }
/* A readable 760px column; the line takes its full width */
.ui-asch-col { display: flex; flex-direction: column; gap: 28px; max-width: 760px; margin: 0 auto; padding: 24px 24px 48px; }
.ui-asch-loading { display: flex; flex-direction: column; gap: 28px; }
.ui-asch-section { display: flex; flex-direction: column; gap: 8px; }
.ui-asch-label { font-size: 12px; font-weight: 500; line-height: 16px; color: var(--ui-asch-muted); }
.ui-asch-card { border-radius: 10px; background: var(--ui-asch-card); box-shadow: var(--ui-asch-card-shadow); }
.ui-asch-empty { min-height: 268px; }

/* Around now */
.ui-asch-line { display: flex; flex-direction: column; gap: 10px; padding: 14px 16px; }
.ui-asch-line__top { display: flex; align-items: center; justify-content: space-between; gap: 12px; font-size: 12px; color: var(--ui-asch-muted); }
.ui-asch-line__top b { font-weight: 500; color: var(--ui-asch-ink); }
.ui-asch-skel-chart { display: block; }
.ui-asch-chart { position: relative; width: 100%; }
.ui-asch-chart > svg { position: absolute; inset: 0; overflow: visible; }
.ui-asch-grid { stroke: var(--ui-asch-grid); stroke-width: 1; }
.ui-asch-axis { stroke: var(--ui-asch-line-c); stroke-width: 1; }
.ui-asch-tick { font-size: 10.5px; fill: var(--ui-asch-faint); font-variant-numeric: tabular-nums; }
.ui-asch-now { stroke: var(--ui-asch-faint); stroke-width: 1; stroke-dasharray: 2 3; }
.ui-asch-mline { stroke-width: 1; opacity: 0.55; }
.ui-asch-mline[data-state="coming"] { stroke-dasharray: 2 3; opacity: 0.5; }
.ui-asch-mline[data-state="running"] { opacity: 0.9; stroke-width: 1.5; }
.ui-asch-path { fill: none; stroke: var(--ui-asch-line); stroke-width: 1.5; stroke-linejoin: round; stroke-linecap: round; }
.ui-asch-head { fill: var(--ui-asch-line); stroke: var(--aui-surface, #ffffff); stroke-width: 1.5; }
:where(.dark, [data-theme="dark"]) .ui-asch-head { stroke: #1b1b1e; }
.ui-asch-halo { fill: var(--ui-asch-line); opacity: 0.16; transform-box: fill-box; transform-origin: center; }
.ui-asch-halo[data-running] { opacity: 0.26; animation: ui-asch-glow 1400ms ease-in-out infinite; }

/* Run marks: done – a filled square; running – a ring that fills; coming – a hollow circle */
.ui-asch-mark {
  position: absolute;
  top: ${TOP - 26}px;
  display: grid;
  place-items: center;
  width: 20px;
  height: 20px;
  margin-left: -10px;
  border-radius: 6px;
  transition: background-color 140ms ease;
}
.ui-asch-mark:hover, .ui-asch-mark[data-selected] { background: var(--ui-asch-wash); }
.ui-asch-mark__dot { width: 6px; height: 6px; border-radius: 1.5px; background: var(--tone); }
.ui-asch-mark[data-state="coming"] .ui-asch-mark__dot { width: 7px; height: 7px; border-radius: 50%; background: var(--aui-surface, #ffffff); box-shadow: inset 0 0 0 1.5px var(--tone); }
:where(.dark, [data-theme="dark"]) .ui-asch-mark[data-state="coming"] .ui-asch-mark__dot { background: #1b1b1e; }
.ui-asch-chip {
  position: absolute;
  z-index: 1;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 22px;
  padding: 0 8px;
  border-radius: 6px;
  background: var(--aui-surface, #ffffff);
  box-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.1), 0 2px 8px rgba(0, 0, 0, 0.08);
  font-size: 12px;
  white-space: nowrap;
  pointer-events: none;
  transition: left 240ms linear, top 240ms linear;
  animation: ui-asch-in 320ms var(--ui-asch-ease);
}
:where(.dark, [data-theme="dark"]) .ui-asch-chip { background: #232326; box-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.12), 0 2px 8px rgba(0, 0, 0, 0.4); }
.ui-asch-chip__name { color: var(--ui-asch-ink); }
.ui-asch-say { display: flex; align-items: center; gap: 6px; min-height: 20px; color: var(--ui-asch-text); }
.ui-asch-say b { font-weight: 500; color: var(--ui-asch-ink); white-space: nowrap; }
.ui-asch-say__name { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-asch-say__dot { width: 6px; height: 6px; flex: none; border-radius: 50%; background: var(--ui-asch-line); animation: ui-asch-blink 1400ms ease-in-out infinite; }

/* Rows: one line like a board's list */
.ui-asch-rows { margin: 0 -10px; }
.ui-asch-row {
  display: flex;
  align-items: center;
  gap: 8px;
  min-height: 42px;
  margin-bottom: 2px;
  padding-right: 10px;
  border-radius: 10px;
  transition: background-color 140ms ease;
}
.ui-asch-row:hover { background: var(--ui-asch-hover); }
.ui-asch-row[data-selected] { background: var(--ui-asch-wash); }
.ui-asch-row__main { display: flex; align-items: center; gap: 12px; flex: 1; min-width: 0; align-self: stretch; padding-left: 12px; border-radius: 10px; text-align: start; }
.ui-asch-tone { width: 8px; height: 8px; flex: none; border-radius: 2px; background: var(--tone); }
.ui-asch-tone[data-paused] { background: transparent; box-shadow: inset 0 0 0 1.5px var(--tone); }
.ui-asch-row__main > .ui-asch-ring { margin: 0 -1px; }
.ui-asch-row__text { display: flex; align-items: baseline; gap: 10px; flex: 1; min-width: 0; }
.ui-asch-row--skel .ui-asch-row__text { align-items: center; }
.ui-asch-row__name { flex: none; max-width: 55%; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-weight: 500; color: var(--ui-asch-ink); }
.ui-asch-row[data-paused] .ui-asch-row__name { color: var(--ui-asch-text); }
.ui-asch-row__cadence { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; color: var(--ui-asch-muted); }
.ui-asch-row__nextline { display: none; }
.ui-asch-row__next { display: flex; justify-content: flex-end; align-items: baseline; gap: 6px; flex: none; width: 190px; color: var(--ui-asch-ink); white-space: nowrap; }
.ui-asch-row__rel { font-size: 12px; min-width: 44px; }
.ui-asch-row__last { display: flex; justify-content: flex-end; flex: none; width: 78px; }
.ui-asch-row__cost { flex: none; width: 52px; text-align: right; font-size: 12px; color: var(--ui-asch-muted); }
.ui-asch-badge { display: inline-flex; align-items: center; height: 18px; padding: 0 6px; border-radius: 4px; background: var(--ui-asch-chip); font-size: 11px; font-weight: 500; line-height: 18px; color: var(--ui-asch-muted); white-space: nowrap; }
.ui-asch-badge[data-outcome="needs"] { background: var(--ui-asch-needs-bg); color: var(--ui-asch-needs); }
.ui-asch-badge[data-outcome="failed"] { background: var(--ui-asch-failed-bg); color: var(--ui-asch-failed); }

/* The switch */
.ui-asch-switch { position: relative; flex: none; width: 30px; height: 18px; border-radius: 9px; background: var(--ui-asch-switch-off); transition: background-color 200ms ease; }
.ui-asch-switch[aria-checked="true"] { background: var(--ui-asch-switch); }
.ui-asch-switch__knob { position: absolute; top: 2px; left: 2px; width: 14px; height: 14px; border-radius: 50%; background: #ffffff; box-shadow: 0 1px 2px rgba(0, 0, 0, 0.2); transition: transform 240ms var(--ui-asch-ease); }
.ui-asch-switch[aria-checked="true"] .ui-asch-switch__knob { transform: translateX(12px); }
:where(.ui-asch) .ui-asch-switch:focus-visible { outline-offset: 2px; }

/* The panel's tab: this screen's own glyph and the open item's name */
.ui-asch-ptab { display: inline-flex; align-items: center; gap: 6px; min-width: 0; max-width: 100%; }
.ui-asch-ptab > span:last-child { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-asch-ptab > .ui-asch-icon { flex: none; color: var(--ui-as-muted, rgba(0, 0, 0, 0.45)); }

/* ---------- Schedule panel ---------- */

.ui-asch-pane { position: relative; width: 100%; min-height: 100%; padding: 16px 14px 14px; }
.ui-asch-panel { display: flex; flex-direction: column; gap: 20px; padding: 4px 4px 16px; }
.ui-asch-phead { display: flex; flex-direction: column; gap: 2px; }
.ui-asch-phead__title { display: flex; align-items: center; gap: 10px; min-height: 22px; }
.ui-asch-pane h2.ui-asch-ptitle { font-size: 15px; font-weight: 500; line-height: 22px; color: var(--ui-asch-ink); overflow-wrap: anywhere; }
.ui-asch-psub { display: flex; align-items: center; gap: 6px; padding-left: 18px; font-size: 12px; line-height: 16px; color: var(--ui-asch-muted); }
.ui-asch-skel-sub { margin-left: 18px; margin-top: 6px; }
.ui-asch-actions { display: flex; align-items: center; gap: 8px; margin-top: -6px; }
.ui-asch-actions__cost { margin-left: auto; font-size: 12px; }
.ui-asch-btn {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 28px;
  padding: 0 10px 0 8px;
  border-radius: 6px;
  font-weight: 500;
  white-space: nowrap;
  transition: background-color 140ms ease, box-shadow 140ms ease, transform 160ms var(--ui-asch-ease), color 140ms ease;
}
:where(.ui-asch-pane) .ui-asch-btn { background: var(--aui-surface, #ffffff); box-shadow: var(--ui-asch-shadow); color: var(--ui-asch-ink); }
:where(.dark, [data-theme="dark"]) :where(.ui-asch-pane) .ui-asch-btn { background: rgba(255, 255, 255, 0.04); }
.ui-asch-btn .ui-asch-icon { color: var(--ui-asch-muted); }
.ui-asch-btn:hover { box-shadow: var(--ui-asch-shadow-hover); }
.ui-asch-btn:active { transform: scale(0.97); }
:where(.ui-asch-pane) .ui-asch-btn--dark { background: var(--ui-asch-solid); box-shadow: none; color: var(--ui-asch-on-solid); }
.ui-asch-btn--dark .ui-asch-icon { color: inherit; }
.ui-asch-btn--dark:hover { background: var(--ui-asch-solid-hover); box-shadow: none; }
:where(.ui-asch-pane) .ui-asch-btn--dark[data-running] { background: color-mix(in srgb, var(--ui-asch-solid) 62%, transparent); cursor: default; transform: none; }
.ui-asch-textbtn { height: 24px; padding: 0 6px; margin-right: -6px; border-radius: 6px; font-size: 12px; color: var(--ui-asch-muted); transition: background-color 140ms ease, color 140ms ease; }
.ui-asch-textbtn:hover { background: var(--ui-asch-wash); color: var(--ui-asch-ink); }

.ui-asch-psection { display: flex; flex-direction: column; gap: 8px; }
.ui-asch-brief {
  display: -webkit-box;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 6;
  overflow: hidden;
  padding-left: 10px;
  border-left: 2px solid var(--ui-asch-line-c);
  color: var(--ui-asch-text);
  overflow-wrap: anywhere;
}
:where(.dark, [data-theme="dark"]) .ui-asch-brief { border-left-color: rgba(255, 255, 255, 0.14); }
.ui-asch-brief[data-all] { display: block; }
.ui-asch-brief--skel { display: flex; flex-direction: column; gap: 10px; padding-top: 4px; padding-bottom: 4px; }
.ui-asch-brief__more { margin: 4px 0 0 4px; }
.ui-asch-note { font-size: 13px; }
.ui-asch-list { margin: 0 -8px; padding: 0 12px; }
.ui-asch-run { display: flex; align-items: center; gap: 10px; min-height: 40px; }
.ui-asch-run + .ui-asch-run, .ui-asch-hist + .ui-asch-hist { border-top: 0.5px solid var(--ui-asch-line-c); }
.ui-asch-run__when { color: var(--ui-asch-ink); }
.ui-asch-run .ui-asch-faint { font-size: 12px; }
.ui-asch-run .ui-asch-textbtn { margin-left: auto; }
.ui-asch-run[data-skipped] .ui-asch-run__when { color: var(--ui-asch-faint); text-decoration: line-through; }
.ui-asch-hist { display: flex; align-items: center; gap: 12px; min-height: 52px; padding: 8px 0; }
.ui-asch-hist[data-fresh] { animation: ui-asch-in 420ms var(--ui-asch-ease); }
.ui-asch-hist__text { display: flex; flex-direction: column; flex: 1; min-width: 0; }
.ui-asch-hist__sum { color: var(--ui-asch-ink); overflow-wrap: anywhere; }
.ui-asch-hist__text .ui-asch-faint { font-size: 12px; line-height: 16px; }
.ui-asch-pempty { display: grid; place-items: center; min-height: 280px; height: 100%; padding: 24px; }

@keyframes ui-asch-glow { 50% { transform: scale(1.5); opacity: 0.1; } }
@keyframes ui-asch-blink { 50% { opacity: 0.35; } }
@keyframes ui-asch-in { from { opacity: 0; transform: translateY(3px); } }

/* ---------- Narrow ---------- */

@container asch (max-width: 640px) {
  .ui-asch-col { padding: 16px 14px 40px; }
  .ui-asch-row__last, .ui-asch-row__cost { display: none; }
  .ui-asch-row__next { width: auto; }
}
@container asch (max-width: 440px) {
  /* Three short lines – name, rhythm, next run – with the mark beside the first */
  .ui-asch-row { align-items: center; }
  .ui-asch-row__main { align-items: flex-start; padding-top: 8px; padding-bottom: 8px; }
  .ui-asch-row__main > :first-child { margin-top: 6px; }
  .ui-asch-row__text { flex-direction: column; gap: 0; }
  .ui-asch-row__name { max-width: 100%; }
  .ui-asch-row__cadence { font-size: 12px; line-height: 16px; }
  .ui-asch-row__nextline { display: block; font-size: 12px; line-height: 16px; color: var(--ui-asch-ink); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .ui-asch-row__next { display: none; }
}

/* Touch screens: bigger targets, a bigger switch */
@media (pointer: coarse) {
  .ui-asch-btn, .ui-asch-textbtn { height: 36px; }
  .ui-asch-row { min-height: 48px; }
  .ui-asch-switch { width: 40px; height: 24px; border-radius: 12px; }
  .ui-asch-switch__knob { width: 20px; height: 20px; }
  .ui-asch-switch[aria-checked="true"] .ui-asch-switch__knob { transform: translateX(16px); }
  .ui-asch-mark { width: 28px; height: 28px; margin-left: -14px; top: ${TOP - 30}px; }
  .ui-asch-head { height: 52px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-asch *, .ui-asch-pane * { transition: none !important; animation: none !important; }
  .ui-asch-halo { opacity: 0.16; }
}
`;
