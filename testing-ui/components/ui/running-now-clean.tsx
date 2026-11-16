"use client";

import { useEffect, useId, useLayoutEffect, useRef, useState, type KeyboardEvent as ReactKeyboardEvent, type ReactNode } from "react";

/*
 * Running Now (clean style) – a live status of background agent tasks for an app header or sidebar, in one white card with hairline shadows, in a single self-contained file.
 * One quiet pill says what runs and what waits for you – "3 running · 2 need you". Open it for the tasks: a ring that
 * fills like a pie as the steps go by (orange, amber, teal, blue once done), the step each task is on and its count,
 * Pause and Resume on the ones that run, a "Needs you" badge and Open on the ones that wait for you.
 * New steps and new counts crossfade in place; every row keeps its height, so nothing ever jumps.
 * The styles are injected below, so no extra files are needed.
 */

export type RunningTaskState = "running" | "paused" | "needs-you" | "done";

export type RunningTask = {
  /** Stable id – the crossfade, the focus and the live region track rows by it */
  id: string;
  title: string;
  /** What it does right now, short and in the present – "Embedding chunks"; for needs-you, what it waits for */
  step: string;
  /** Steps finished */
  done: number;
  /** Steps in all – with 0 the ring stays empty */
  total: number;
  /** running shows Pause, paused shows Resume, needs-you a badge and Open, done a full blue ring */
  state: RunningTaskState;
};

export type RunningNowLabels = {
  /** Heading of the list and name of the dialog */
  title: string;
  /** After the running count – "3 running" */
  running: string;
  /** After the waiting count – "2 need you" */
  needsYou: string;
  /** For exactly one – "1 needs you"; falls back to needsYou */
  needsYouOne: string;
  /** The badge on a row that waits for you */
  needsYouBadge: string;
  /** In front of the step of a paused task – "Paused · Running 212 tests" */
  paused: string;
  /** The trigger when only paused tasks are left – "5 paused" */
  pausedCount: string;
  /** The step of a finished task */
  done: string;
  pause: string;
  resume: string;
  open: string;
  /** The footer link */
  openAll: string;
  /** The list when there are no tasks */
  empty: string;
  /** The trigger when there is nothing at all */
  idle: string;
};

export type RunningNowProps = {
  /** In the order they should be listed – the list keeps that order, so rows never swap places */
  tasks: RunningTask[];
  /** The Pause button on a running row */
  onPause?: (id: string) => void;
  /** The Resume button on a paused row */
  onResume?: (id: string) => void;
  /** A click on a row, or Open on a task that needs you */
  onOpen?: (id: string) => void;
  /** Shows the "Open Tasks" footer and runs on click */
  onOpenAll?: () => void;
  /** Starts open (uncontrolled) */
  defaultOpen?: boolean;
  /** Open state (controlled) */
  open?: boolean;
  onOpenChange?: (open: boolean) => void;
  /** Which edge of the trigger the popover lines up with – end for a header's right side, start for a sidebar */
  align?: "start" | "end";
  /** Every word, e.g. for another language */
  labels?: Partial<RunningNowLabels>;
  className?: string;
};

const DEFAULT_LABELS: RunningNowLabels = {
  title: "Background tasks",
  running: "running",
  needsYou: "need you",
  needsYouOne: "needs you",
  needsYouBadge: "Needs you",
  paused: "Paused",
  pausedCount: "paused",
  done: "Done",
  pause: "Pause",
  resume: "Resume",
  open: "Open",
  openAll: "Open Tasks",
  empty: "Nothing runs in the background right now.",
  idle: "No tasks running",
};

const fmt = new Intl.NumberFormat("en");
const cx = (...c: (string | false | undefined)[]) => c.filter(Boolean).join(" ");

/* ---------- Ring: a circle with a pie inside that fills as the steps go by ---------- */

type Tone = "orange" | "amber" | "teal" | "blue" | "gray";
const toneOf = (t: RunningTask): Tone => {
  if (t.state === "done") return "blue";
  if (t.state === "paused") return "gray";
  if (t.state === "needs-you") return "amber";
  const f = t.total > 0 ? t.done / t.total : 0;
  return f >= 1 ? "blue" : f >= 0.55 ? "teal" : f >= 0.3 ? "amber" : "orange";
};
const fraction = (t: RunningTask) => (t.state === "done" ? 1 : t.total > 0 ? Math.min(1, Math.max(0, t.done / t.total)) : 0);

// The pie is a thick stroke on a small circle: its dash grows with the share of steps done
const PIE_R = 1.9;
const PIE_C = 2 * Math.PI * PIE_R;

function Ring({ task, className }: { task: RunningTask; className: string }) {
  const f = fraction(task);
  return (
    <svg className={className} data-tone={toneOf(task)} viewBox="0 0 16 16" width="16" height="16" aria-hidden="true">
      <circle cx="8" cy="8" r="6.25" fill="none" strokeWidth="1.5" />
      <circle
        cx="8"
        cy="8"
        r={PIE_R}
        fill="none"
        strokeWidth={PIE_R * 2}
        strokeDasharray={`${(f * PIE_C).toFixed(3)} ${PIE_C.toFixed(3)}`}
        transform="rotate(-90 8 8)"
      />
    </svg>
  );
}

/* ---------- Roll: the old text slides up and out while the new one rises in ---------- */

function Roll({ value, className, dir }: { value: string; className?: string; dir?: "auto" }) {
  const [items, setItems] = useState([{ v: value, k: 0, out: false }]);
  const [prev, setPrev] = useState(value);
  if (value !== prev) {
    setPrev(value);
    setItems((list) => [...list.filter((i) => !i.out).map((i) => ({ ...i, out: true })), { v: value, k: list[list.length - 1].k + 1, out: false }]);
  }
  const leaving = items.some((i) => i.out);
  useEffect(() => {
    if (!leaving) return;
    const t = window.setTimeout(() => setItems((list) => list.filter((i) => !i.out)), 420);
    return () => window.clearTimeout(t);
  }, [leaving]);
  return (
    <span className={className} data-roll="">
      {items.map((i) => (
        <span key={i.k} data-out={i.out || undefined} data-in={items.length > 1 && !i.out ? true : undefined} aria-hidden={i.out || undefined} dir={dir}>
          {i.v}
        </span>
      ))}
    </span>
  );
}

/* ---------- Component ---------- */

export function RunningNow({
  tasks,
  onPause,
  onResume,
  onOpen,
  onOpenAll,
  defaultOpen = false,
  open: openProp,
  onOpenChange,
  align = "end",
  labels: labelsProp,
  className,
}: RunningNowProps) {
  const L = { ...DEFAULT_LABELS, ...labelsProp };
  const uid = useId();
  const popId = `ui-rnc-pop${uid}`;
  const [openState, setOpenState] = useState(defaultOpen);
  const open = openProp ?? openState;
  const setOpen = (next: boolean) => {
    if (openProp === undefined) setOpenState(next);
    onOpenChange?.(next);
  };

  const rootRef = useRef<HTMLDivElement>(null);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const popRef = useRef<HTMLDivElement>(null);
  const rowRefs = useRef(new Map<string, HTMLButtonElement>());
  // The task that had focus last, and where it sat – so focus can land on it (or its neighbour) when it changes
  const lastFocus = useRef<{ id: string; index: number } | null>(null);
  const pendingFocus = useRef<"first" | "last" | null>(null);

  // The popover stays mounted for its closing fade
  const [shown, setShown] = useState(open);
  if (open && !shown) setShown(true);
  useEffect(() => {
    if (open || !shown) return;
    const t = window.setTimeout(() => setShown(false), 200);
    return () => window.clearTimeout(t);
  }, [open, shown]);

  /* Counts for the trigger */
  const running = tasks.filter((t) => t.state === "running").length;
  const waiting = tasks.filter((t) => t.state === "needs-you").length;
  const paused = tasks.filter((t) => t.state === "paused").length;
  const waitWord = waiting === 1 ? L.needsYouOne || L.needsYou : L.needsYou;
  const summary = [running > 0 && `${fmt.format(running)} ${L.running}`, waiting > 0 && `${fmt.format(waiting)} ${waitWord}`].filter(Boolean).join(", ");
  const triggerText = summary || (paused > 0 ? `${fmt.format(paused)} ${L.pausedCount}` : L.idle);
  const both = running > 0 && waiting > 0;
  const bigCounts = both && (running >= 1000 || waiting >= 1000);

  /* Live region: say when a task starts waiting for you or finishes */
  const [announce, setAnnounce] = useState("");
  const [prevTasks, setPrevTasks] = useState(tasks);
  if (tasks !== prevTasks) {
    const before = new Map(prevTasks.map((t) => [t.id, t.state]));
    const said: string[] = [];
    for (const t of tasks) {
      const was = before.get(t.id);
      if (!was || was === t.state) continue;
      if (t.state === "needs-you") said.push(`${t.title} ${L.needsYouOne || L.needsYou}: ${t.step}`);
      if (t.state === "done") said.push(`${t.title}: ${L.done}`);
    }
    setPrevTasks(tasks);
    if (said.length) setAnnounce(said.join(". "));
  }

  /* The trigger glides to its new width when the counts come and go */
  const innerRef = useRef<HTMLSpanElement>(null);
  const [width, setWidth] = useState<number>();
  useLayoutEffect(() => {
    const el = innerRef.current;
    if (!el) return;
    const measure = () => setWidth(Math.ceil(el.scrollWidth));
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  /* Close on a click outside */
  useEffect(() => {
    if (!open) return;
    const down = (e: PointerEvent) => {
      if (!rootRef.current?.contains(e.target as Node)) setOpen(false);
    };
    document.addEventListener("pointerdown", down, true);
    return () => document.removeEventListener("pointerdown", down, true);
  });

  /* Focus: into the list when opened from the keyboard; back onto a row when its button or the row goes away */
  useLayoutEffect(() => {
    if (!open) return;
    const ids = tasks.map((t) => t.id);
    if (pendingFocus.current && ids.length) {
      const id = pendingFocus.current === "first" ? ids[0] : ids[ids.length - 1];
      pendingFocus.current = null;
      rowRefs.current.get(id)?.focus();
      return;
    }
    const active = document.activeElement;
    const lost = !active || active === document.body;
    if (lost && lastFocus.current) {
      const { id, index } = lastFocus.current;
      const target = rowRefs.current.get(id) ?? rowRefs.current.get(ids[Math.min(index, ids.length - 1)]);
      (target ?? triggerRef.current)?.focus();
    }
  });

  const rowIds = () => tasks.map((t) => t.id).filter((id) => rowRefs.current.get(id));
  const moveTo = (id: string | undefined) => id && rowRefs.current.get(id)?.focus();

  const onTriggerKey = (e: ReactKeyboardEvent) => {
    if (e.key === "Escape" && open) {
      e.preventDefault();
      setOpen(false);
      return;
    }
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault();
      pendingFocus.current = e.key === "ArrowDown" ? "first" : "last";
      if (open) {
        const ids = rowIds();
        moveTo(e.key === "ArrowDown" ? ids[0] : ids[ids.length - 1]);
        pendingFocus.current = null;
      } else setOpen(true);
    }
  };

  const onListKey = (e: ReactKeyboardEvent) => {
    if (e.key === "Escape") {
      e.preventDefault();
      e.stopPropagation();
      setOpen(false);
      triggerRef.current?.focus();
      return;
    }
    const keys = ["ArrowDown", "ArrowUp", "Home", "End"];
    if (!keys.includes(e.key)) return;
    const row = (e.target as HTMLElement).closest<HTMLElement>("[data-task]");
    if (!row) return;
    e.preventDefault();
    const ids = rowIds();
    const i = ids.indexOf(row.dataset.task ?? "");
    const next = e.key === "Home" ? 0 : e.key === "End" ? ids.length - 1 : e.key === "ArrowDown" ? Math.min(ids.length - 1, i + 1) : Math.max(0, i - 1);
    moveTo(ids[next]);
  };

  const rowLabel = (t: RunningTask) => {
    const state = t.state === "running" ? L.running : t.state === "needs-you" ? L.needsYouBadge : t.state === "paused" ? L.paused : L.done;
    const steps = t.total > 0 ? ` ${fmt.format(t.done)} of ${fmt.format(t.total)} steps` : "";
    return `${t.title} – ${state}. ${t.state === "done" ? L.done : t.step}.${steps}`;
  };

  return (
    <div
      ref={rootRef}
      className={cx("ui-rnc", className)}
      data-open={open || undefined}
      data-align={align}
      onBlur={(e) => {
        // Tabbing out of the list closes it
        const to = e.relatedTarget as Node | null;
        if (open && to && !rootRef.current?.contains(to)) setOpen(false);
      }}
    >
      <style href="ui-running-now-clean" precedence="default">
        {css}
      </style>

      <button
        ref={triggerRef}
        type="button"
        className="ui-rnc__trigger"
        aria-haspopup="dialog"
        aria-expanded={open}
        aria-controls={shown ? popId : undefined}
        aria-label={`${L.title}: ${triggerText}`}
        data-both={both || undefined}
        data-big={bigCounts || undefined}
        style={width ? { width: width + 22 } : undefined}
        onClick={(e) => {
          // Enter and Space arrive as a click with detail 0 – they also move into the list
          if (!open && e.detail === 0) pendingFocus.current = "first";
          setOpen(!open);
        }}
        onKeyDown={onTriggerKey}
      >
        <span ref={innerRef} className="ui-rnc__summary">
          {running > 0 && (
            <span className="ui-rnc__count" data-kind="running">
              <span className="ui-rnc__mark" aria-hidden="true" />
              <Roll className="ui-rnc__num" value={fmt.format(running)} />
              <span className="ui-rnc__word">{L.running}</span>
            </span>
          )}
          {both && (
            <span className="ui-rnc__sep" aria-hidden="true">
              ·
            </span>
          )}
          {waiting > 0 && (
            <span className="ui-rnc__count" data-kind="waiting">
              <span className="ui-rnc__mark" aria-hidden="true" />
              <Roll className="ui-rnc__num" value={fmt.format(waiting)} />
              <span className="ui-rnc__word">{waitWord}</span>
            </span>
          )}
          {running === 0 && waiting === 0 && (
            <span className="ui-rnc__count" data-kind={paused > 0 ? "paused" : "idle"}>
              <span className="ui-rnc__mark" aria-hidden="true" />
              {paused > 0 ? (
                <>
                  <Roll className="ui-rnc__num" value={fmt.format(paused)} />
                  <span className="ui-rnc__word">{L.pausedCount}</span>
                </>
              ) : (
                <span className="ui-rnc__word ui-rnc__word--keep">{L.idle}</span>
              )}
            </span>
          )}
          <ChevronIcon className="ui-rnc__chevron" />
        </span>
      </button>

      <span className="ui-rnc__sr" role="status" aria-live="polite">
        {announce}
      </span>

      {shown && (
        <div
          ref={popRef}
          id={popId}
          role="dialog"
          aria-label={L.title}
          className="ui-rnc__pop"
          data-state={open ? "open" : "closed"}
          inert={!open}
          onKeyDown={onListKey}
          onFocus={(e) => {
            const row = (e.target as HTMLElement).closest<HTMLElement>("[data-task]");
            const id = row?.dataset.task;
            if (id) lastFocus.current = { id, index: tasks.findIndex((t) => t.id === id) };
          }}
        >
          <div className="ui-rnc__head">
            <span>{L.title}</span>
            <span className="ui-rnc__total">{fmt.format(tasks.length)}</span>
          </div>
          <div className="ui-rnc__card">
            <ul className="ui-rnc__list" role="list">
              {tasks.length === 0 && <li className="ui-rnc__empty">{L.empty}</li>}
              {tasks.map((t) => (
                <li key={t.id} className="ui-rnc__row" data-task={t.id} data-state={t.state}>
                  <button
                    ref={(el) => {
                      if (el) rowRefs.current.set(t.id, el);
                      else rowRefs.current.delete(t.id);
                    }}
                    type="button"
                    className="ui-rnc__main"
                    aria-label={rowLabel(t)}
                    onClick={() => onOpen?.(t.id)}
                  >
                    <Ring task={t} className="ui-rnc__ring" />
                    <span className="ui-rnc__text">
                      <span className="ui-rnc__title" dir="auto">
                        {t.title}
                      </span>
                      <Roll
                        className="ui-rnc__step"
                        dir="auto"
                        value={t.state === "done" ? L.done : t.state === "paused" ? `${L.paused} · ${t.step}` : t.step}
                      />
                    </span>
                    {t.state === "needs-you" ? (
                      <span className="ui-rnc__badge">{L.needsYouBadge}</span>
                    ) : (
                      t.total > 0 && (
                        <Roll className="ui-rnc__steps" value={`${fmt.format(Math.min(t.done, t.total))}/${fmt.format(t.total)}`} />
                      )
                    )}
                  </button>
                  <span className="ui-rnc__action">
                    {t.state === "needs-you" ? (
                      <button type="button" className="ui-rnc__open" aria-label={`${L.open} ${t.title} – ${L.needsYouBadge.toLowerCase()}`} onClick={() => onOpen?.(t.id)}>
                        {L.open}
                      </button>
                    ) : t.state === "done" ? (
                      <span className="ui-rnc__check">
                        <CheckIcon />
                      </span>
                    ) : (
                      <button
                        type="button"
                        className="ui-rnc__icon"
                        aria-label={`${t.state === "paused" ? L.resume : L.pause} ${t.title}`}
                        title={t.state === "paused" ? L.resume : L.pause}
                        onClick={() => (t.state === "paused" ? onResume?.(t.id) : onPause?.(t.id))}
                      >
                        {t.state === "paused" ? <PlayIcon /> : <PauseIcon />}
                      </button>
                    )}
                  </span>
                </li>
              ))}
            </ul>
          </div>
          {onOpenAll && (
            <button type="button" className="ui-rnc__all" onClick={onOpenAll}>
              <TasksIcon />
              <span>{L.openAll}</span>
              <ChevronIcon className="ui-rnc__go" />
            </button>
          )}
        </div>
      )}
    </div>
  );
}

/* ---------- Icons ---------- */

const Svg = ({ children, className }: { children: ReactNode; className?: string }) => (
  <svg className={className} viewBox="0 0 16 16" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.25" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {children}
  </svg>
);
const ChevronIcon = ({ className }: { className?: string }) => (
  <Svg className={className}>
    <path d="m5 10 3-3 3 3" />
  </Svg>
);
const PauseIcon = () => (
  <Svg>
    <rect x="3.6" y="3.4" width="3.2" height="9.2" rx="1" />
    <rect x="9.2" y="3.4" width="3.2" height="9.2" rx="1" />
  </Svg>
);
const PlayIcon = () => (
  <Svg>
    <path d="M5 4.3v7.4a.9.9 0 0 0 1.35.78l6.1-3.7a.9.9 0 0 0 0-1.56l-6.1-3.7A.9.9 0 0 0 5 4.3Z" />
  </Svg>
);
const CheckIcon = () => (
  <Svg>
    <path d="m3.8 8.4 2.7 2.6 5.7-6" strokeWidth="1.4" />
  </Svg>
);
const TasksIcon = () => (
  <Svg className="ui-rnc__tasks">
    <path d="M5.5 3H4.6A1.6 1.6 0 0 0 3 4.6v8.3c0 .9.7 1.6 1.6 1.6h6.8c.9 0 1.6-.7 1.6-1.6V4.6c0-.9-.7-1.6-1.6-1.6h-.9" />
    <rect x="5.5" y="1.8" width="5" height="2.4" rx=".8" />
    <path d="M5.6 7.4h4.8M5.6 10h2.6M9.6 11.2l1 1 1.9-2" />
  </Svg>
);

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and sizes as variables – override them on .ui-rnc */
.ui-rnc {
  --ui-rnc-w: 340px;
  --ui-rnc-row: 52px;
  --ui-rnc-card: var(--aui-surface, #ffffff);
  --ui-rnc-strong: var(--aui-ink, #000000);
  --ui-rnc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-rnc-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-rnc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-rnc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.27));
  --ui-rnc-line: var(--aui-border, rgba(0, 0, 0, 0.06));
  --ui-rnc-wash: var(--aui-subtle, rgba(0, 0, 0, 0.03));
  --ui-rnc-orange: var(--aui-orange, #f08c2b);
  --ui-rnc-amber: var(--aui-amber, #e3a90b);
  --ui-rnc-teal: var(--aui-teal, #14a89a);
  --ui-rnc-blue: var(--aui-blue, #1a8cff);
  --ui-rnc-gray: rgba(0, 0, 0, 0.45);
  --ui-rnc-badge-bg: #fbf1cf;
  --ui-rnc-badge-ink: #8a6500;
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-rnc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-rnc-shadow-pop: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 12px 32px -8px rgba(0, 0, 0, 0.14), 0 4px 10px -4px rgba(0, 0, 0, 0.08);
  --ui-rnc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-rnc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  position: relative;
  display: inline-flex;
  box-sizing: border-box;
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  color: var(--ui-rnc-ink);
  -webkit-font-smoothing: antialiased;
}
.ui-rnc *, .ui-rnc *::before, .ui-rnc *::after { box-sizing: border-box; }
:where(.ui-rnc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-rnc) svg { display: block; flex: none; }
.ui-rnc button:focus-visible { outline: 2px solid var(--ui-rnc-focus); outline-offset: 2px; }
.ui-rnc__sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }

/* ---------- Trigger: one white pill on a hairline ---------- */
.ui-rnc__trigger {
  position: relative;
  display: inline-flex;
  align-items: center;
  height: 30px;
  max-width: 100%;
  overflow: hidden;
  padding: 0 10px;
  border-radius: 8px;
  background: var(--ui-rnc-card);
  box-shadow: var(--ui-rnc-shadow);
  color: var(--ui-rnc-muted);
  font-size: 13px;
  white-space: nowrap;
  transition: width 360ms var(--ui-rnc-ease), background-color 160ms ease, box-shadow 160ms ease;
}
.ui-rnc__trigger:hover, .ui-rnc[data-open] .ui-rnc__trigger { background: color-mix(in srgb, var(--ui-rnc-card) 96%, #000); }
.ui-rnc__summary { display: inline-flex; align-items: center; gap: 8px; }
.ui-rnc__count { flex: none; display: inline-flex; align-items: center; gap: 5px; animation: ui-rnc-fade 320ms var(--ui-rnc-ease) both; }
.ui-rnc__num { color: var(--ui-rnc-strong); font-weight: 500; font-variant-numeric: tabular-nums; }
.ui-rnc__mark { flex: none; width: 8px; height: 8px; margin-right: 3px; border-radius: 50%; }
.ui-rnc__count[data-kind="running"] .ui-rnc__mark { box-shadow: inset 0 0 0 1.6px var(--ui-rnc-teal); }
.ui-rnc__count[data-kind="waiting"] .ui-rnc__mark { width: 6px; height: 6px; margin-inline: 1px 4px; background: var(--ui-rnc-amber); }
.ui-rnc__count[data-kind="paused"] .ui-rnc__mark,
.ui-rnc__count[data-kind="idle"] .ui-rnc__mark { box-shadow: inset 0 0 0 1.6px var(--ui-rnc-faint); }
.ui-rnc__sep { color: var(--ui-rnc-faint); }
.ui-rnc__chevron { width: 14px; height: 14px; margin-inline-start: -1px; transform: rotate(180deg); transition: transform 300ms var(--ui-rnc-ease); }
.ui-rnc[data-open] .ui-rnc__chevron { transform: none; }

/* ---------- Rolling text: the old line slides up and out, the new one rises in ---------- */
.ui-rnc [data-roll] { display: inline-grid; overflow: hidden; vertical-align: top; }
.ui-rnc [data-roll] > span { grid-area: 1 / 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ui-rnc [data-roll] > span[data-in] { animation: ui-rnc-rise-in 380ms var(--ui-rnc-ease) both; }
.ui-rnc [data-roll] > span[data-out] { animation: ui-rnc-rise-out 300ms var(--ui-rnc-ease) both; }

/* ---------- Popover: one white card – a small caps heading, the tasks, a hairline, the footer link ---------- */
.ui-rnc__pop {
  position: absolute;
  top: calc(100% + 6px);
  z-index: 50;
  display: flex;
  flex-direction: column;
  width: min(var(--ui-rnc-w), calc(100vw - 32px));
  overflow: hidden;
  border-radius: 12px;
  background: var(--ui-rnc-card);
  box-shadow: var(--ui-rnc-shadow-pop);
  transform-origin: top right;
  animation: ui-rnc-pop-in 240ms var(--ui-rnc-ease) both;
}
.ui-rnc[data-align="end"] .ui-rnc__pop { inset-inline-end: 0; }
.ui-rnc[data-align="start"] .ui-rnc__pop { inset-inline-start: 0; transform-origin: top left; }
:where([dir="rtl"]) .ui-rnc[data-align="end"] .ui-rnc__pop { transform-origin: top left; }
:where([dir="rtl"]) .ui-rnc[data-align="start"] .ui-rnc__pop { transform-origin: top right; }
.ui-rnc__pop[data-state="closed"] { pointer-events: none; animation: ui-rnc-pop-out 180ms ease both; }

.ui-rnc__head {
  display: flex;
  align-items: center;
  gap: 6px;
  height: 32px;
  padding: 4px 12px 0;
  color: var(--ui-rnc-muted);
  font-size: 11px;
  font-weight: 500;
  letter-spacing: 0.06em;
  text-transform: uppercase;
}
.ui-rnc__total { color: var(--ui-rnc-faint); font-variant-numeric: tabular-nums; }

/* Five and a half rows, then it scrolls – the half row shows there is more */
.ui-rnc__list {
  margin: 0;
  padding: 0 4px 4px;
  list-style: none;
  max-height: min(calc(var(--ui-rnc-row) * 5.5 + 4px), calc(100dvh - 180px));
  overflow-y: auto;
  overscroll-behavior: contain;
  scrollbar-width: thin;
}
.ui-rnc__empty { display: flex; align-items: center; min-height: var(--ui-rnc-row); padding: 0 9px; color: var(--ui-rnc-muted); }

/* ---------- Rows: always 52px ---------- */
.ui-rnc__row {
  position: relative;
  display: flex;
  align-items: center;
  height: var(--ui-rnc-row);
  border-radius: 8px;
  transition: background-color 140ms ease;
}
.ui-rnc__row:hover { background: var(--ui-rnc-wash); }
.ui-rnc__main {
  display: flex;
  align-items: center;
  gap: 8px;
  flex: 1;
  min-width: 0;
  height: 100%;
  padding: 0 8px 0 9px;
  border-radius: 8px;
  text-align: start;
}
.ui-rnc__main:focus-visible { outline-offset: -2px; }
.ui-rnc__ring { width: 16px; height: 16px; }
.ui-rnc__ring circle:first-child { stroke: currentColor; transition: stroke 420ms ease; }
.ui-rnc__ring circle:last-child { stroke: currentColor; transition: stroke-dasharray 620ms var(--ui-rnc-ease), stroke 420ms ease; }
.ui-rnc__ring[data-tone="orange"] { color: var(--ui-rnc-orange); }
.ui-rnc__ring[data-tone="amber"] { color: var(--ui-rnc-amber); }
.ui-rnc__ring[data-tone="teal"] { color: var(--ui-rnc-teal); }
.ui-rnc__ring[data-tone="blue"] { color: var(--ui-rnc-blue); }
.ui-rnc__ring[data-tone="gray"] { color: var(--ui-rnc-gray); }

.ui-rnc__text { display: grid; flex: 1; min-width: 0; }
.ui-rnc__title {
  overflow: hidden;
  font-size: 13px;
  line-height: 18px;
  color: var(--ui-rnc-strong);
  text-overflow: ellipsis;
  white-space: nowrap;
  transition: color 300ms ease;
}
.ui-rnc__row[data-state="done"] .ui-rnc__title { color: var(--ui-rnc-muted); }
.ui-rnc__step { font-size: 12px; line-height: 17px; color: var(--ui-rnc-muted); }
.ui-rnc__steps {
  flex: none;
  margin-inline-start: 6px;
  font-size: 12.5px;
  color: var(--ui-rnc-muted);
  font-variant-numeric: tabular-nums;
}
.ui-rnc__badge {
  flex: none;
  padding: 1px 6px;
  border-radius: 4px;
  background: var(--ui-rnc-badge-bg);
  color: var(--ui-rnc-badge-ink);
  font-size: 12px;
  font-weight: 500;
  line-height: 18px;
  white-space: nowrap;
  animation: ui-rnc-fade 300ms var(--ui-rnc-ease) both;
}

.ui-rnc__action { display: flex; align-items: center; justify-content: center; flex: none; min-width: 36px; margin-inline-end: 6px; }
.ui-rnc__icon,
.ui-rnc__check {
  display: grid;
  place-items: center;
  width: 28px;
  height: 28px;
  border-radius: 7px;
  color: var(--ui-rnc-muted);
  transition: background-color 140ms ease, color 140ms ease;
}
.ui-rnc__icon svg, .ui-rnc__check svg { width: 16px; height: 16px; }
.ui-rnc__icon:hover { background: var(--ui-rnc-wash); color: var(--ui-rnc-ink); }
.ui-rnc__check { color: var(--ui-rnc-blue); animation: ui-rnc-pop 380ms cubic-bezier(0.34, 1.56, 0.64, 1) both; }
.ui-rnc__open {
  height: 28px;
  padding: 0 9px;
  border-radius: 7px;
  background: var(--ui-rnc-card);
  box-shadow: var(--ui-rnc-shadow);
  color: var(--ui-rnc-strong);
  font-size: 13px;
  font-weight: 500;
  white-space: nowrap;
  transition: background-color 140ms ease, transform 140ms ease;
  animation: ui-rnc-fade 300ms var(--ui-rnc-ease) both;
}
.ui-rnc__open:hover { background: color-mix(in srgb, var(--ui-rnc-card) 97%, #000); }
.ui-rnc__open:active, .ui-rnc__icon:active { transform: scale(0.96); }

/* ---------- Footer link under a hairline ---------- */
.ui-rnc__all {
  display: flex;
  align-items: center;
  gap: 8px;
  height: 40px;
  padding: 0 14px 0 12px;
  border-top: 0.5px solid var(--ui-rnc-line);
  color: var(--ui-rnc-ink);
  font-size: 13px;
  text-align: start;
  transition: background-color 140ms ease;
}
.ui-rnc__all > span { flex: 1; }
.ui-rnc__all:hover { background: var(--ui-rnc-wash); }
.ui-rnc__all:focus-visible { outline-offset: -2px; }
.ui-rnc__tasks { width: 15px; height: 15px; color: var(--ui-rnc-muted); }
.ui-rnc__go { width: 14px; height: 14px; color: var(--ui-rnc-muted); transform: rotate(90deg); }
:where([dir="rtl"]) .ui-rnc__go { transform: rotate(-90deg); }

@keyframes ui-rnc-pop-in { from { opacity: 0; transform: translateY(-4px) scale(0.97); } }
@keyframes ui-rnc-pop-out { to { opacity: 0; transform: translateY(-4px) scale(0.98); } }
@keyframes ui-rnc-fade { from { opacity: 0; } }
@keyframes ui-rnc-rise-in { from { opacity: 0; transform: translateY(70%); } }
@keyframes ui-rnc-rise-out { to { opacity: 0; transform: translateY(-70%); } }
@keyframes ui-rnc-pop { from { opacity: 0; transform: scale(0.5); } }

/* Touch screens: bigger targets */
@media (pointer: coarse) {
  .ui-rnc { --ui-rnc-row: 56px; }
  .ui-rnc__trigger { height: 36px; }
  .ui-rnc__icon, .ui-rnc__check, .ui-rnc__open { height: 36px; min-width: 36px; }
  .ui-rnc__all { height: 44px; }
}
/* Small phones: the trigger keeps only the numbers when both counts show – its label still reads the whole summary */
@media (max-width: 359px) {
  .ui-rnc__trigger[data-both] .ui-rnc__word { display: none; }
}
@media (max-width: 419px) {
  .ui-rnc__trigger[data-big] .ui-rnc__word { display: none; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-rnc *, .ui-rnc *::before, .ui-rnc *::after { animation: none !important; transition: none !important; }
  .ui-rnc [data-roll] > span[data-out] { display: none; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-rnc {
  --ui-rnc-card: var(--aui-surface, #1c1c1e);
  --ui-rnc-strong: var(--aui-ink, #ffffff);
  --ui-rnc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-rnc-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-rnc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-rnc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.3));
  --ui-rnc-line: var(--aui-border, rgba(255, 255, 255, 0.08));
  --ui-rnc-wash: var(--aui-subtle, rgba(255, 255, 255, 0.04));
  --ui-rnc-orange: #f5a25a;
  --ui-rnc-amber: #f2c94c;
  --ui-rnc-teal: #3fcfbf;
  --ui-rnc-blue: #4fb0fe;
  --ui-rnc-gray: rgba(255, 255, 255, 0.46);
  --ui-rnc-badge-bg: rgba(242, 201, 76, 0.14);
  --ui-rnc-badge-ink: #f2c94c;
  --ui-rnc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-rnc-shadow-pop: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 16px 40px -8px rgba(0, 0, 0, 0.6), 0 4px 12px rgba(0, 0, 0, 0.3);
  --ui-rnc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
:where(.dark, [data-theme="dark"]) .ui-rnc__trigger:hover,
:where(.dark, [data-theme="dark"]) .ui-rnc[data-open] .ui-rnc__trigger,
:where(.dark, [data-theme="dark"]) .ui-rnc__open:hover { background: color-mix(in srgb, var(--ui-rnc-card) 94%, #fff); }
`;
