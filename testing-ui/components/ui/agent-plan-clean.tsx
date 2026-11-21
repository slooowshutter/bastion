"use client";

import {
  useEffect,
  useId,
  useLayoutEffect,
  useRef,
  useState,
  type KeyboardEvent as ReactKeyboardEvent,
  type PointerEvent as ReactPointerEvent,
} from "react";

/*
 * Agent Plan – an agent's step-by-step plan to review before it runs, in a single self-contained file.
 * In review (status "draft") people rename a step (double-click or Enter), drag it by its grip or move it
 * with Alt+arrows, remove it, or add one at the end – then press Run plan. While running, the numbers in
 * their hairline rings turn into a ray spinner and then into a check that draws itself, the line between
 * the steps fills segment by segment, every step shows its own live timer, and a failed step offers
 * "Retry from here". The footer swaps its actions for the run's status.
 * Clean style: one flat white card with hairline shadows, blue checks and a blue progress line, the footer under
 * a hairline. The styles are injected below, so no extra files are needed.
 */

export type PlanStepStatus = "pending" | "active" | "done" | "failed";

export type PlanStep = {
  /** Stable id – reorder animations, timers and announcements follow the id, not the index */
  id: string;
  /** What the step does, e.g. "Draft the board memo" */
  title: string;
  /** One quiet line under the title */
  detail?: string;
  /** The tool the step calls, shown as a mono chip – e.g. "docs.write" */
  tool?: string;
  /** Where the step is while the plan runs – "pending" when left out */
  status?: PlanStepStatus;
  /** How long the step took, in ms – leave it out to have it measured from when the step turned active */
  duration?: number;
  /** Why the step failed – shown under it in red */
  error?: string;
};

export type AgentPlanStatus = "draft" | "running" | "done";

export type AgentPlanProps = {
  /** Controlled steps: { id, title, detail?, tool?, status?, duration?, error? } – pair with onChange */
  steps?: PlanStep[];
  /** Initial steps when uncontrolled – edits are kept inside the component */
  defaultSteps?: PlanStep[];
  /** Review and edit, executing, or finished – editing is only possible in "draft" */
  status?: AgentPlanStatus;
  /** Every edit during review: rename, remove, reorder, add */
  onChange?: (steps: PlanStep[]) => void;
  /** "Run plan" pressed – gets the steps in their final order. Set status to "running" here. Also shows "Run again" on the tray once done */
  onRun?: (steps: PlanStep[]) => void;
  /** Shows a Cancel button next to Run plan */
  onCancel?: () => void;
  /** Shows "Retry from here" under failed steps */
  onRetry?: (stepId: string) => void;
  /** The goal of the plan, shown as the heading and used as the list's label */
  title?: string;
  /** Estimated run time shown in review, e.g. "~2 min" */
  estimate?: string;
  /** Extra class on the root */
  className?: string;
};

type Clock = { start: number; end?: number };
type Drag = { id: string; from: number; over: number; dy: number; startY: number; tops: number[]; heights: number[]; min: number; max: number };
type Leaving = { step: PlanStep; after: string | null; number: number };

const EASE = "cubic-bezier(0.22, 1, 0.36, 1)";
const RAYS = Array.from({ length: 8 }, (_, i) => i);
const num = new Intl.NumberFormat("en");
const reduced = () => typeof window !== "undefined" && window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
// Wall-clock time for the timers – read in the render that sees a step change, like a stopwatch press
const stamp = () => Date.now();
let seq = 0;
const newId = () => `step-${Date.now().toString(36)}-${(seq++).toString(36)}`;

export function AgentPlan({
  steps: stepsProp,
  defaultSteps = [],
  status = "draft",
  onChange,
  onRun,
  onCancel,
  onRetry,
  title,
  estimate,
  className,
}: AgentPlanProps) {
  const uid = useId();
  const [own, setOwn] = useState<PlanStep[]>(defaultSteps);
  const steps = stepsProp ?? own;
  const draft = status === "draft";
  const total = steps.length;

  const commit = (next: PlanStep[]) => {
    if (stepsProp === undefined) setOwn(next);
    onChange?.(next);
  };

  /* ---------- Announcements ---------- */
  const [said, setSaid] = useState({ text: "", n: 0 });
  const say = (text: string) => setSaid((s) => ({ text, n: s.n + 1 }));

  /* ---------- Timers: when each step turned active and finished, and the run as a whole ---------- */
  const [clocks, setClocks] = useState(() => tickClocks({}, steps, draft, Date.now()));
  const [run, setRun] = useState(() => tickRun(null, status, Date.now()));
  const [now, setNow] = useState(() => Date.now());

  /* ---------- Rows that leave, arrive and finish – derived while rendering ---------- */
  const [prev, setPrev] = useState(steps);
  const [prevStatus, setPrevStatus] = useState(status);
  const [leaving, setLeaving] = useState<Leaving[]>([]);
  const [entering, setEntering] = useState<string[]>([]);
  if (steps !== prev || status !== prevStatus) {
    const ids = new Set(steps.map((s) => s.id));
    const before = new Map(prev.map((s) => [s.id, s]));
    const gone = prev
      .map((s, i) => ({ s, i }))
      .filter(({ s }) => !ids.has(s.id))
      .map(({ s, i }) => {
        // Sit right after the closest earlier step that is still there
        let after: string | null = null;
        for (let j = i - 1; j >= 0; j--) if (ids.has(prev[j].id)) { after = prev[j].id; break; }
        return { step: s, after, number: i + 1 };
      });
    if (gone.length && !reduced()) setLeaving((l) => [...l.filter((x) => !gone.some((g) => g.step.id === x.step.id)), ...gone]);
    const added = steps.filter((s) => !before.has(s.id)).map((s) => s.id);
    if (added.length && prev.length + leaving.length > 0) setEntering((e) => [...e, ...added]);
    // While running, say which steps finished or failed
    if (status !== "draft" && prevStatus !== "draft") {
      steps.forEach((s, i) => {
        const was = before.get(s.id)?.status ?? "pending";
        const now = s.status ?? "pending";
        if (now === was) return;
        if (now === "done") say(`Step ${i + 1} done: ${s.title}`);
        if (now === "failed") say(`Step ${i + 1} failed: ${s.title}${s.error ? ` – ${s.error}` : ""}`);
      });
    }
    if (status !== prevStatus && status === "running" && prevStatus === "draft") say(`Running the plan – ${total} ${total === 1 ? "step" : "steps"}`);
    // Clocks start when a step turns active and stop when it finishes – read in the same render as the change
    const t = stamp();
    setClocks((c) => tickClocks(c, steps, draft, t));
    setRun((r) => tickRun(r, status, t));
    setNow(t);
    setPrev(steps);
    setPrevStatus(status);
  }

  const failedIndex = draft ? -1 : steps.findIndex((s) => s.status === "failed");
  const ticking = status === "running" && failedIndex < 0;
  useEffect(() => {
    if (!ticking) return;
    const t = window.setInterval(() => setNow(Date.now()), 100);
    return () => window.clearInterval(t);
  }, [ticking]);

  const stepMs = (s: PlanStep): number | undefined => {
    const c = clocks[s.id];
    if (s.status === "active") return c ? Math.max(0, (c.end ?? now) - c.start) : 0;
    if (s.duration != null && Number.isFinite(s.duration)) return Math.max(0, s.duration);
    return c?.end !== undefined ? c.end - c.start : undefined;
  };

  /* ---------- Rows, focus and the FLIP glide ---------- */
  const list = useRef<HTMLOListElement>(null);
  const rows = useRef(new Map<string, HTMLLIElement>());
  const tops = useRef(new Map<string, number>());
  const snapshot = useRef<Map<string, number> | null>(null);
  const flips = useRef(new Map<string, Animation>());
  const focusAfter = useRef<string | null>(null);
  const addField = useRef<HTMLInputElement>(null);
  const [moves, setMoves] = useState(0);

  /** Where every row is on screen right now – taken right before a move, so the glide starts from there */
  const takeSnapshot = () => {
    const box = list.current?.getBoundingClientRect();
    if (!box) return;
    const map = new Map<string, number>();
    rows.current.forEach((el, id) => map.set(id, el.getBoundingClientRect().top - box.top));
    snapshot.current = map;
  };

  const order = steps.map((s) => s.id).join("\u241f");
  useLayoutEffect(() => {
    const host = list.current;
    if (!host) return;
    const box = host.getBoundingClientRect();
    const glide = !reduced();
    const next = new Map<string, number>();
    rows.current.forEach((el, id) => {
      const top = el.offsetTop;
      next.set(id, top);
      if (!glide) return;
      let from = snapshot.current?.get(id);
      if (from === undefined) {
        const was = tops.current.get(id);
        // A row already gliding keeps its offset, so a second move mid-glide starts where it is
        if (was !== undefined) from = was + (el.getBoundingClientRect().top - box.top - top);
      }
      if (from === undefined) return;
      const delta = from - top;
      if (Math.abs(delta) < 0.5) return;
      flips.current.get(id)?.cancel();
      const a = el.animate([{ transform: `translateY(${delta}px)` }, { transform: "translateY(0)" }], { duration: 420, easing: EASE });
      flips.current.set(id, a);
      a.onfinish = () => flips.current.get(id) === a && flips.current.delete(id);
    });
    tops.current = next;
    snapshot.current = null;
    if (focusAfter.current) {
      rows.current.get(focusAfter.current)?.focus({ preventScroll: false });
      focusAfter.current = null;
    }
  }, [order, moves]);

  const focusRow = (i: number) => {
    const s = steps[Math.max(0, Math.min(steps.length - 1, i))];
    if (s) rows.current.get(s.id)?.focus();
  };

  /* ---------- Edits ---------- */
  const move = (from: number, to: number, viaKeyboard: boolean) => {
    if (to < 0 || to >= steps.length || from === to) return;
    takeSnapshot();
    const next = steps.slice();
    const [item] = next.splice(from, 1);
    next.splice(to, 0, item);
    if (viaKeyboard) focusAfter.current = item.id;
    commit(next);
    setMoves((m) => m + 1);
    say(`Moved “${item.title}” to position ${to + 1} of ${next.length}`);
  };

  const remove = (id: string) => {
    const i = steps.findIndex((s) => s.id === id);
    if (i < 0) return;
    const el = rows.current.get(id);
    const hadFocus = !!el && el.contains(document.activeElement);
    const next = steps.filter((s) => s.id !== id);
    commit(next);
    say(`Removed “${steps[i].title}” – ${next.length} ${next.length === 1 ? "step" : "steps"} left`);
    if (hadFocus) {
      const target = steps[i + 1] ?? steps[i - 1];
      if (target) focusAfter.current = target.id;
      else window.requestAnimationFrame(() => addField.current?.focus());
      setMoves((m) => m + 1);
    }
  };

  const [editing, setEditing] = useState<{ id: string; text: string } | null>(null);
  // The id being renamed – cleared the moment it's saved, so a blur right after Enter can't save twice
  const renaming = useRef<string | null>(null);
  const startRename = (id: string) => {
    const s = steps.find((x) => x.id === id);
    if (!s || !draft) return;
    renaming.current = id;
    setEditing({ id, text: s.title });
  };
  const finishRename = (save: boolean, refocus: boolean) => {
    if (!editing || renaming.current !== editing.id) return;
    renaming.current = null;
    const text = editing.text.trim();
    const s = steps.find((x) => x.id === editing.id);
    setEditing(null);
    if (save && s && text && text !== s.title) {
      commit(steps.map((x) => (x.id === s.id ? { ...x, title: text } : x)));
      say(`Renamed to “${text}”`);
    }
    if (refocus && s) {
      focusAfter.current = s.id;
      setMoves((m) => m + 1);
    }
  };

  const [adding, setAdding] = useState("");
  const add = () => {
    const text = adding.trim();
    if (!text) return;
    const step: PlanStep = { id: newId(), title: text, status: "pending" };
    commit([...steps, step]);
    setAdding("");
    say(`Added “${text}” as step ${steps.length + 1}`);
  };

  /* ---------- Drag by the grip ---------- */
  const [drag, setDrag] = useState<Drag | null>(null);

  const onGripDown = (e: ReactPointerEvent<HTMLSpanElement>, id: string) => {
    if (!draft || e.button !== 0 || editing) return;
    const from = steps.findIndex((s) => s.id === id);
    if (from < 0) return;
    e.preventDefault();
    e.currentTarget.setPointerCapture(e.pointerId);
    flips.current.forEach((a) => a.finish());
    const els = steps.map((s) => rows.current.get(s.id));
    if (els.some((el) => !el)) return;
    const t = els.map((el) => el!.offsetTop);
    const h = els.map((el) => el!.offsetHeight);
    const last = t.length - 1;
    setDrag({ id, from, over: from, dy: 0, startY: e.clientY, tops: t, heights: h, min: t[0] - t[from], max: t[last] + h[last] - (t[from] + h[from]) });
  };
  const onGripMove = (e: ReactPointerEvent<HTMLSpanElement>) => {
    if (!drag) return;
    const dy = Math.max(drag.min, Math.min(drag.max, e.clientY - drag.startY));
    const { from, tops: t, heights: h } = drag;
    const center = t[from] + h[from] / 2 + dy;
    let over = from;
    for (let i = 0; i < from; i++) if (center < t[i] + h[i] / 2) { over = i; break; }
    for (let i = t.length - 1; i > from; i--) if (center > t[i] + h[i] / 2) { over = i; break; }
    setDrag({ ...drag, dy, over });
  };
  const onGripUp = () => {
    if (!drag) return;
    // Where everything is on screen when the pointer lets go – the dropped step glides into its slot from there
    takeSnapshot();
    const { from, over } = drag;
    setDrag(null);
    setMoves((m) => m + 1);
    if (over === from) return;
    const next = steps.slice();
    const [item] = next.splice(from, 1);
    next.splice(over, 0, item);
    commit(next);
    say(`Moved “${item.title}” to position ${over + 1} of ${next.length}`);
  };

  const shiftFor = (i: number) => {
    if (!drag) return 0;
    const { from, over, heights } = drag;
    if (i === from) return drag.dy;
    if (from < over && i > from && i <= over) return -heights[from];
    if (over < from && i >= over && i < from) return heights[from];
    return 0;
  };

  /* ---------- Rendering ---------- */
  const activeIndex = steps.findIndex((s) => s.status === "active");
  const doneCount = steps.filter((s) => s.status === "done").length;
  const position = activeIndex >= 0 ? activeIndex + 1 : Math.min(total, doneCount + 1);
  const runMs = run ? (run.end ?? now) - run.start : undefined;
  const summed = steps.every((s) => s.duration != null) ? steps.reduce((t, s) => t + (s.duration ?? 0), 0) : undefined;
  const doneIn = runMs ?? summed;
  const listLabel = title ? `Plan: ${title}` : "Plan";
  const hintId = `${uid}-hint`;
  const footKey = draft ? "draft" : status === "done" ? "done" : failedIndex >= 0 ? "failed" : "running";

  // Current steps with the ones that are folding away kept in their old place
  type Row = { step: PlanStep; leaving?: Leaving };
  const items: Row[] = [];
  const pushGhosts = (after: string | null) => leaving.filter((l) => l.after === after).forEach((l) => items.push({ step: l.step, leaving: l }));
  pushGhosts(null);
  steps.forEach((s) => {
    items.push({ step: s });
    pushGhosts(s.id);
  });
  // Ghosts whose neighbour left too go to the end
  leaving.filter((l) => l.after !== null && !steps.some((s) => s.id === l.after)).forEach((l) => items.push({ step: l.step, leaving: l }));

  return (
    <section
      className={["ui-aplc", className].filter(Boolean).join(" ")}
      data-status={status}
      data-dragging={drag ? "" : undefined}
      aria-labelledby={title ? `${uid}-title` : undefined}
      aria-label={title ? undefined : "Plan"}
    >
      {/* React 19 hoists this into <head> once, no matter how many plans render */}
      <style href="ui-agent-plan-clean" precedence="default">
        {css}
      </style>
      <p className="ui-aplc-sr" role="status" aria-live="polite" aria-atomic="true">
        {said.text}
        {said.n % 2 ? " " : ""}
      </p>
      <p className="ui-aplc-sr" id={hintId}>
        Press Enter to rename, Alt plus arrow keys to move, Delete to remove.
      </p>

      <div className="ui-aplc__card">
        <header className="ui-aplc__head">
          <div className="ui-aplc__eyebrow">
            <span className="ui-aplc__kicker">
              <ListIcon />
              <span>
                Plan · {num.format(total)} {total === 1 ? "step" : "steps"}
              </span>
            </span>
            {estimate && (
              <span className="ui-aplc__estimate" data-show={draft || undefined} aria-hidden={!draft || undefined}>
                <ClockIcon />
                <span className="ui-aplc-sr">Estimated time: </span>
                {estimate}
              </span>
            )}
          </div>
          {title && (
            <h3 className="ui-aplc__title" id={`${uid}-title`} dir="auto">
              {title}
            </h3>
          )}
        </header>

        <ol ref={list} className="ui-aplc__list" aria-label={listLabel}>
          {items.map(({ step: s, leaving: ghost }) => {
            const index = steps.indexOf(s);
            const number = ghost ? ghost.number : index + 1;
            const state: PlanStepStatus = draft ? "pending" : (s.status ?? "pending");
            const ms = !draft && !ghost ? stepMs(s) : undefined;
            const isEditing = editing?.id === s.id && draft && !ghost;
            const isLast = !ghost && index === steps.length - 1;
            const shift = ghost ? 0 : shiftFor(index);
            const dragged = drag?.id === s.id;
            const statusText =
              state === "done" ? `Done${ms != null ? `, took ${formatStep(ms)}` : ""}`
              : state === "active" ? "In progress"
              : state === "failed" ? `Failed${s.error ? `: ${s.error}` : ""}`
              : "Pending";
            return (
              <li
                key={s.id}
                ref={(el) => {
                  if (ghost) return;
                  if (el) rows.current.set(s.id, el);
                  else rows.current.delete(s.id);
                }}
                className="ui-aplc__step"
                data-state={state}
                data-last={isLast || undefined}
                data-leaving={ghost ? "" : undefined}
                data-entering={!ghost && entering.includes(s.id) ? "" : undefined}
                data-dragged={dragged || undefined}
                data-editing={isEditing || undefined}
                aria-current={!draft && state === "active" ? "step" : undefined}
                aria-hidden={ghost ? true : undefined}
                inert={ghost ? true : undefined}
                tabIndex={draft && !ghost && !isEditing ? 0 : undefined}
                aria-describedby={draft && !ghost ? hintId : undefined}
                style={shift ? { transform: `translateY(${shift}px)` } : undefined}
                onAnimationEnd={(e) => {
                  if (e.target !== e.currentTarget) return;
                  if (ghost) setLeaving((l) => l.filter((x) => x.step.id !== s.id));
                  else if (entering.includes(s.id)) setEntering((x) => x.filter((v) => v !== s.id));
                }}
                onDoubleClick={(e) => {
                  if (!draft || ghost || (e.target as HTMLElement).closest("button, input")) return;
                  startRename(s.id);
                }}
                onKeyDown={(e: ReactKeyboardEvent<HTMLLIElement>) => {
                  if (!draft || ghost || e.target !== e.currentTarget) return;
                  if (e.key === "ArrowUp" || e.key === "ArrowDown") {
                    e.preventDefault();
                    const to = index + (e.key === "ArrowUp" ? -1 : 1);
                    if (e.altKey) move(index, to, true);
                    else focusRow(to);
                  } else if (e.key === "Home" || e.key === "End") {
                    e.preventDefault();
                    focusRow(e.key === "Home" ? 0 : steps.length - 1);
                  } else if (e.key === "Enter" || e.key === "F2") {
                    e.preventDefault();
                    startRename(s.id);
                  } else if (e.key === "Delete" || e.key === "Backspace") {
                    e.preventDefault();
                    remove(s.id);
                  }
                }}
              >
                <div className="ui-aplc__row">
                  {draft && !ghost && (
                    <span
                      className="ui-aplc__grip"
                      aria-hidden="true"
                      onPointerDown={(e) => onGripDown(e, s.id)}
                      onPointerMove={onGripMove}
                      onPointerUp={onGripUp}
                      onPointerCancel={onGripUp}
                    >
                      <GripIcon />
                    </span>
                  )}

                  <span className="ui-aplc__rail" aria-hidden="true">
                    <span className="ui-aplc__marker">
                      <span className="ui-aplc__num">{num.format(number)}</span>
                      <svg className="ui-aplc__spin" viewBox="0 0 16 16">
                        {RAYS.map((i) => (
                          <line key={i} x1="8" y1="1.5" x2="8" y2="4.5" transform={`rotate(${i * 45} 8 8)`} style={{ animationDelay: `${(i - 8) * 100}ms` }} />
                        ))}
                      </svg>
                      <span className="ui-aplc__ok">
                        <svg viewBox="0 0 16 16">
                          <path d="M4.75 8.25 7 10.5l4.25-4.75" pathLength={1} />
                        </svg>
                      </span>
                      <span className="ui-aplc__err">
                        <svg viewBox="0 0 16 16">
                          <path d="M8 4.75v3.6" />
                          <circle cx="8" cy="11" r="0.6" />
                        </svg>
                      </span>
                    </span>
                    {!isLast && !ghost && <span className="ui-aplc__line" />}
                  </span>

                  <div className="ui-aplc__main">
                    {isEditing ? (
                      <input
                        className="ui-aplc__rename"
                        aria-label={`Rename step ${number}`}
                        value={editing.text}
                        dir="auto"
                        autoFocus
                        onFocus={(e) => e.currentTarget.select()}
                        onChange={(e) => setEditing({ id: s.id, text: e.target.value })}
                        onKeyDown={(e) => {
                          e.stopPropagation();
                          if (e.key === "Enter") {
                            e.preventDefault();
                            finishRename(true, true);
                          } else if (e.key === "Escape") {
                            e.preventDefault();
                            finishRename(false, true);
                          }
                        }}
                        onBlur={() => finishRename(true, false)}
                      />
                    ) : (
                      <p className="ui-aplc__name" dir="auto">
                        {s.title}
                      </p>
                    )}
                    {(s.detail || s.tool) && (
                      <p className="ui-aplc__meta">
                        {s.detail && (
                          <span className="ui-aplc__detail" dir="auto">
                            {s.detail}
                          </span>
                        )}
                        {s.detail && s.tool && <span className="ui-aplc-sr">, </span>}
                        {s.tool && <code className="ui-aplc__tool">{s.tool}</code>}
                      </p>
                    )}
                    {!draft && !ghost && <span className="ui-aplc-sr">, {statusText}</span>}
                    {state === "failed" && !ghost && (
                      <div className="ui-aplc__fail">
                        <p className="ui-aplc__error" dir="auto">
                          {s.error ?? "This step failed."}
                        </p>
                        {onRetry && status === "running" && (
                          <button type="button" className="ui-aplc__btn ui-aplc__btn--retry" onClick={() => onRetry(s.id)}>
                            <RetryIcon />
                            Retry from here
                          </button>
                        )}
                      </div>
                    )}
                  </div>

                  {ms != null && (state === "active" || state === "done") && (
                    <span className="ui-aplc__time" aria-hidden="true">
                      {formatStep(ms)}
                    </span>
                  )}

                  {draft && !ghost && !isEditing && (
                    <button
                      type="button"
                      className="ui-aplc__remove"
                      aria-label={`Remove “${s.title}”`}
                      title="Remove step"
                      onClick={() => remove(s.id)}
                      onKeyDown={(e) => {
                        if (e.key === "ArrowUp" || e.key === "ArrowDown") {
                          e.preventDefault();
                          focusRow(index + (e.key === "ArrowUp" ? -1 : 1));
                        }
                      }}
                    >
                      <CloseIcon />
                    </button>
                  )}
                </div>
              </li>
            );
          })}
        </ol>

        <div className="ui-aplc__add" data-open={draft || undefined} inert={!draft || undefined}>
          <div className="ui-aplc__add-clip">
            <label className="ui-aplc__add-row">
              <span className="ui-aplc__add-icon" aria-hidden="true">
                <PlusIcon />
              </span>
              <input
                ref={addField}
                className="ui-aplc__add-field"
                placeholder="Add step"
                aria-label="Add step"
                enterKeyHint="done"
                dir="auto"
                value={adding}
                onChange={(e) => setAdding(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === "Enter" && !e.nativeEvent.isComposing) {
                    e.preventDefault();
                    add();
                  } else if (e.key === "Escape" && adding) {
                    e.preventDefault();
                    setAdding("");
                  } else if (e.key === "ArrowUp" && !adding) {
                    e.preventDefault();
                    focusRow(steps.length - 1);
                  }
                }}
              />
            </label>
          </div>
        </div>
      </div>

      <footer className="ui-aplc__foot" key={footKey} data-kind={footKey}>
        {footKey === "draft" && (
          <>
            <span className="ui-aplc__hint">Drag to reorder · double-click to rename</span>
            {(onCancel || onRun) && (
              <span className="ui-aplc__actions">
                {onCancel && (
                  <button type="button" className="ui-aplc__btn ui-aplc__btn--ghost" onClick={onCancel}>
                    Cancel
                  </button>
                )}
                {onRun && (
                  <button type="button" className="ui-aplc__btn ui-aplc__btn--primary" disabled={total === 0} onClick={() => onRun(steps)}>
                    Run plan
                    <PlayIcon />
                  </button>
                )}
              </span>
            )}
          </>
        )}
        {footKey === "running" && (
          <>
            <span className="ui-aplc__state">
              <svg className="ui-aplc__spin ui-aplc__spin--foot" viewBox="0 0 16 16" aria-hidden="true">
                {RAYS.map((i) => (
                  <line key={i} x1="8" y1="1.5" x2="8" y2="4.5" transform={`rotate(${i * 45} 8 8)`} style={{ animationDelay: `${(i - 8) * 100}ms` }} />
                ))}
              </svg>
              <span>
                <span className="ui-aplc__shine" data-text="Running">
                  Running
                </span>
                <span className="ui-aplc__count">
                  {" "}
                  · {num.format(position)} of {num.format(total)}
                </span>
              </span>
            </span>
            {runMs != null && (
              <span className="ui-aplc__elapsed">
                <span className="ui-aplc-sr">Elapsed: </span>
                {formatRun(runMs)}
              </span>
            )}
          </>
        )}
        {footKey === "failed" && (
          <span className="ui-aplc__state ui-aplc__state--failed">
            <AlertIcon />
            <span>Stopped · step {num.format(failedIndex + 1)} failed</span>
          </span>
        )}
        {footKey === "done" && (
          <>
            <span className="ui-aplc__state ui-aplc__state--done">
              <DoneIcon />
              <span>{doneIn != null ? `Done in ${formatRun(doneIn)}` : "Done"}</span>
            </span>
            {onRun && (
              <button type="button" className="ui-aplc__btn ui-aplc__btn--again" onClick={() => onRun(steps)}>
                <RetryIcon />
                Run again
              </button>
            )}
          </>
        )}
      </footer>
    </section>
  );
}

/* ---------- Clocks ---------- */

function tickClocks(c: Record<string, Clock>, steps: PlanStep[], draft: boolean, t: number) {
  let next = c;
  const edit = () => (next === c ? (next = { ...c }) : next);
  for (const s of steps) {
    const st = draft ? "pending" : (s.status ?? "pending");
    const clock = next[s.id];
    if (st === "pending") {
      if (clock) delete edit()[s.id];
    } else if (st === "active") {
      if (!clock || clock.end !== undefined) edit()[s.id] = { start: t };
    } else if (clock && clock.end === undefined) {
      edit()[s.id] = { ...clock, end: t };
    }
  }
  return next;
}

function tickRun(r: Clock | null, status: AgentPlanStatus, t: number): Clock | null {
  if (status === "draft") return null;
  if (status === "running") return !r || r.end !== undefined ? { start: t } : r;
  return r && r.end === undefined ? { ...r, end: t } : r;
}

/* ---------- Formatting ---------- */

/** 0.4s, 12.3s, 2m 05s, 1h 04m – tenths below a minute, so a live timer visibly moves */
function formatStep(ms: number) {
  if (ms < 60_000) return `${(Math.floor(ms / 100) / 10).toFixed(1)}s`;
  const s = Math.floor(ms / 1000);
  if (s < 3600) return `${Math.floor(s / 60)}m ${String(s % 60).padStart(2, "0")}s`;
  return `${Math.floor(s / 3600)}h ${String(Math.floor(s / 60) % 60).padStart(2, "0")}m`;
}

/** 3s, 14s, 2m 05s, 1h 04m – whole seconds for the run as a whole */
function formatRun(ms: number) {
  const s = Math.max(0, Math.floor(ms / 1000));
  if (s < 60) return `${s}s`;
  if (s < 3600) return `${Math.floor(s / 60)}m ${String(s % 60).padStart(2, "0")}s`;
  return `${Math.floor(s / 3600)}h ${String(Math.floor(s / 60) % 60).padStart(2, "0")}m`;
}

/* ---------- Icons ---------- */

const ListIcon = () => (
  <svg className="ui-aplc__icon" viewBox="0 0 16 16" aria-hidden="true">
    <path d="M6.5 4h6.5M6.5 8h6.5M6.5 12h6.5" />
    <circle cx="3.4" cy="4" r="0.9" />
    <circle cx="3.4" cy="8" r="0.9" />
    <circle cx="3.4" cy="12" r="0.9" />
  </svg>
);

const ClockIcon = () => (
  <svg className="ui-aplc__icon" viewBox="0 0 16 16" aria-hidden="true">
    <circle cx="8" cy="8" r="5.75" />
    <path d="M8 5v3.2l2 1.3" />
  </svg>
);

const GripIcon = () => (
  <svg viewBox="0 0 16 16" aria-hidden="true">
    {[5.5, 10.5].map((x) => [4, 8, 12].map((y) => <circle key={`${x}-${y}`} cx={x} cy={y} r="1.1" />))}
  </svg>
);

const CloseIcon = () => (
  <svg viewBox="0 0 16 16" aria-hidden="true">
    <path d="M4.75 4.75l6.5 6.5M11.25 4.75l-6.5 6.5" />
  </svg>
);

const PlusIcon = () => (
  <svg viewBox="0 0 16 16" aria-hidden="true">
    <path d="M8 4v8M4 8h8" />
  </svg>
);

const PlayIcon = () => (
  <svg className="ui-aplc__play" viewBox="0 0 16 16" aria-hidden="true">
    <path d="M6 4.6v6.8a.5.5 0 0 0 .77.42l5.2-3.4a.5.5 0 0 0 0-.84l-5.2-3.4A.5.5 0 0 0 6 4.6Z" />
  </svg>
);

const RetryIcon = () => (
  <svg className="ui-aplc__icon" viewBox="0 0 16 16" aria-hidden="true">
    <path d="M12.9 8.6A5 5 0 1 1 11.4 4.4" />
    <path d="M12.2 2.4v2.6H9.6" />
  </svg>
);

const AlertIcon = () => (
  <svg className="ui-aplc__icon ui-aplc__icon--state" viewBox="0 0 16 16" aria-hidden="true">
    <circle cx="8" cy="8" r="6" />
    <path d="M8 5.1v3.3" />
    <circle className="ui-aplc__dot" cx="8" cy="10.9" r="0.55" />
  </svg>
);

const DoneIcon = () => (
  <span className="ui-aplc__done-mark" aria-hidden="true">
    <svg viewBox="0 0 16 16">
      <path d="M4.75 8.25 7 10.5l4.25-4.75" pathLength={1} />
    </svg>
  </span>
);

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-aplc */
.ui-aplc {
  --ui-aplc-card: var(--aui-surface, #ffffff);
  --ui-aplc-strong: var(--aui-ink, #000000);
  --ui-aplc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-aplc-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-aplc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-aplc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.27));
  --ui-aplc-line: var(--aui-border, rgba(0, 0, 0, 0.06));
  --ui-aplc-ring: var(--aui-border-strong, rgba(0, 0, 0, 0.13));
  --ui-aplc-hover: var(--aui-subtle, rgba(0, 0, 0, 0.03));
  --ui-aplc-chip: rgba(0, 0, 0, 0.045);
  --ui-aplc-chip-ink: rgba(0, 0, 0, 0.7);
  --ui-aplc-rail: rgba(0, 0, 0, 0.08);
  --ui-aplc-accent: rgba(0, 96, 226, 0.765);
  --ui-aplc-on-accent: #ffffff;
  --ui-aplc-red: var(--aui-danger, #e5341f);
  --ui-aplc-red-bg: color-mix(in srgb, var(--aui-red, #f04438) 11%, transparent);
  --ui-aplc-solid: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-aplc-solid-hover: rgba(0, 0, 0, 0.8);
  --ui-aplc-on-solid: var(--aui-on-primary, #fcfcfc);
  --ui-aplc-shine: rgba(0, 0, 0, 0.88);
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-aplc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.06), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-aplc-shadow-hover: 0 0 0 0.5px rgba(0, 0, 0, 0.1), 0 1px 1px -1px rgba(0, 0, 0, 0.12), 0 1px 3px 0 rgba(0, 0, 0, 0.07);
  --ui-aplc-lift: 0 8px 20px -6px rgba(0, 0, 0, 0.14), 0 2px 5px rgba(0, 0, 0, 0.05), 0 0 0 0.5px rgba(0, 0, 0, 0.08);
  --ui-aplc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-aplc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  --ui-aplc-mono: var(--aui-font-mono, ui-monospace, "SF Mono", SFMono-Regular, Menlo, Consolas, monospace);

  container-type: inline-size;
  box-sizing: border-box;
  position: relative;
  width: 100%;
  max-width: 460px;
  /* One white card – the edge is a shadow, not a border */
  border-radius: var(--aui-radius-lg, 10px);
  background: var(--ui-aplc-card);
  box-shadow: var(--aui-shadow-card, var(--ui-aplc-shadow));
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  color: var(--ui-aplc-ink);
  text-align: left;
  -webkit-font-smoothing: antialiased;
}
.ui-aplc *, .ui-aplc *::before, .ui-aplc *::after { box-sizing: border-box; }
:where(.ui-aplc) :is(p, h3, ol) { margin: 0; }
:where(.ui-aplc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-aplc) svg { display: block; flex: none; }
.ui-aplc button:focus-visible { outline: 2px solid var(--ui-aplc-focus); outline-offset: 2px; }
.ui-aplc[data-dragging] { -webkit-user-select: none; user-select: none; cursor: grabbing; }
.ui-aplc-sr {
  position: absolute;
  width: 1px;
  height: 1px;
  overflow: hidden;
  clip-path: inset(50%);
  white-space: nowrap;
}

.ui-aplc__card { position: relative; padding-bottom: 7px; }

.ui-aplc__head { padding: 13px 16px 0; }
.ui-aplc__eyebrow {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  color: var(--ui-aplc-muted);
  font-size: 12.5px;
  line-height: 20px;
}
.ui-aplc__kicker, .ui-aplc__estimate { display: inline-flex; align-items: center; gap: 7px; min-width: 0; white-space: nowrap; }
.ui-aplc__kicker { padding-left: 1px; }
.ui-aplc__estimate { gap: 6px; font-variant-numeric: tabular-nums; transition: opacity 260ms ease, transform 360ms var(--ui-aplc-ease); }
.ui-aplc__estimate:not([data-show]) { opacity: 0; transform: translateY(-2px); pointer-events: none; }
.ui-aplc__icon { width: 14px; height: 14px; fill: none; stroke: currentColor; stroke-width: 1.3; stroke-linecap: round; stroke-linejoin: round; }
.ui-aplc__kicker .ui-aplc__icon circle { fill: currentColor; stroke: none; }
.ui-aplc__title {
  margin-top: 4px;
  font-size: 15px;
  font-weight: 500;
  line-height: 20px;
  letter-spacing: -0.006em;
  color: var(--ui-aplc-strong);
  overflow-wrap: anywhere;
}

/* ---------- Steps ---------- */
.ui-aplc__list {
  position: relative;
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  padding: 10px 6px 0;
  list-style: none;
}
.ui-aplc__step {
  position: relative;
  display: grid;
  grid-template-rows: 1fr;
  border-radius: calc(var(--aui-radius-sm, 6px) + 2px);
  outline: none;
  transition: transform 220ms var(--ui-aplc-ease);
}
.ui-aplc:not([data-dragging]) .ui-aplc__step { transition: none; }
.ui-aplc__step[data-dragged] { z-index: 2; transition: none; }
.ui-aplc__step[data-entering] { animation: ui-aplc-enter 460ms var(--ui-aplc-ease) both; }
.ui-aplc__step[data-leaving] { overflow: hidden; animation: ui-aplc-leave 340ms var(--ui-aplc-ease) forwards; pointer-events: none; }
.ui-aplc__step:focus-visible > .ui-aplc__row { box-shadow: inset 0 0 0 2px var(--ui-aplc-focus); }

.ui-aplc__row {
  position: relative;
  display: grid;
  grid-template-columns: 18px minmax(0, 1fr) auto;
  column-gap: 11px;
  min-height: 0;
  padding: 7px 10px 7px 11px;
  border-radius: inherit;
  transition: padding-left 420ms var(--ui-aplc-ease), background-color 90ms ease-out, box-shadow 200ms ease;
}
.ui-aplc[data-status="draft"] .ui-aplc__row { padding-left: 31px; padding-right: 36px; cursor: default; }
.ui-aplc[data-status="draft"] .ui-aplc__step:not([data-leaving]):hover > .ui-aplc__row,
.ui-aplc[data-status="draft"] .ui-aplc__step:focus-within > .ui-aplc__row { background: var(--ui-aplc-hover); }
.ui-aplc__step[data-dragged] > .ui-aplc__row,
.ui-aplc[data-status="draft"] .ui-aplc__step[data-dragged]:hover > .ui-aplc__row {
  background: var(--ui-aplc-card);
  box-shadow: var(--ui-aplc-lift);
}
.ui-aplc__step[data-editing] > .ui-aplc__row { background: var(--ui-aplc-hover); }

/* Grip and remove: show on hover and focus, always on touch screens */
.ui-aplc__grip {
  position: absolute;
  top: 7px;
  left: 6px;
  display: grid;
  place-items: center;
  width: 18px;
  height: 20px;
  border-radius: 5px;
  color: var(--ui-aplc-faint);
  cursor: grab;
  touch-action: none;
  opacity: 0;
  transition: opacity 140ms ease, color 140ms ease;
}
.ui-aplc__grip svg { width: 14px; height: 14px; fill: currentColor; }
.ui-aplc__grip:hover { color: var(--ui-aplc-muted); }
.ui-aplc__step[data-dragged] .ui-aplc__grip { cursor: grabbing; color: var(--ui-aplc-muted); }
.ui-aplc__remove {
  position: absolute;
  top: 5px;
  right: 7px;
  display: grid;
  place-items: center;
  width: 24px;
  height: 24px;
  border-radius: 6px;
  color: var(--ui-aplc-muted);
  opacity: 0;
  transition: opacity 140ms ease, background-color 140ms ease, color 140ms ease;
}
.ui-aplc__remove svg { width: 14px; height: 14px; fill: none; stroke: currentColor; stroke-width: 1.4; stroke-linecap: round; }
.ui-aplc__remove:hover { background: var(--ui-aplc-hover); color: var(--ui-aplc-strong); }
.ui-aplc__step:hover .ui-aplc__grip,
.ui-aplc__step:focus-within .ui-aplc__grip,
.ui-aplc__step[data-dragged] .ui-aplc__grip,
.ui-aplc__step:hover .ui-aplc__remove,
.ui-aplc__step:focus-within .ui-aplc__remove { opacity: 1; }
.ui-aplc[data-dragging] .ui-aplc__step:not([data-dragged]) .ui-aplc__grip,
.ui-aplc[data-dragging] .ui-aplc__remove { opacity: 0; }

/* The rail: marker plus the line down to the next step */
.ui-aplc__rail {
  position: relative;
  display: flex;
  flex-direction: column;
  align-items: center;
  padding-top: 1px;
}
.ui-aplc__marker {
  position: relative;
  flex: none;
  width: 18px;
  height: 18px;
}
.ui-aplc__num,
.ui-aplc__spin,
.ui-aplc__ok,
.ui-aplc__err {
  position: absolute;
  inset: 0;
  transition: opacity 220ms ease, transform 420ms var(--ui-aplc-ease);
}
.ui-aplc__num {
  display: grid;
  place-items: center;
  border-radius: 50%;
  box-shadow: inset 0 0 0 1px var(--ui-aplc-ring);
  color: var(--ui-aplc-muted);
  font-size: 11px;
  font-weight: 500;
  line-height: 1;
  font-variant-numeric: tabular-nums;
}
.ui-aplc__spin { inset: 2px; width: 14px; height: 14px; opacity: 0; transform: scale(0.6) rotate(-30deg); overflow: visible; }
.ui-aplc__spin line { stroke: var(--ui-aplc-accent); stroke-width: 1.5; stroke-linecap: round; opacity: 0.16; animation: ui-aplc-ray 800ms linear infinite; }
/* Done: the hairline ring fills blue, pops, and the tick draws itself */
.ui-aplc__ok {
  display: grid;
  place-items: center;
  border-radius: 50%;
  background: var(--ui-aplc-accent);
  opacity: 0;
  transform: scale(0.4);
}
.ui-aplc__ok svg { width: 12px; height: 12px; fill: none; stroke: var(--ui-aplc-on-accent); stroke-width: 2; stroke-linecap: round; stroke-linejoin: round; }
.ui-aplc__ok path { stroke-dasharray: 1; stroke-dashoffset: 1; transition: stroke-dashoffset 120ms ease; }
.ui-aplc__err {
  display: grid;
  place-items: center;
  border-radius: 50%;
  background: var(--ui-aplc-red-bg);
  opacity: 0;
  transform: scale(0.4);
}
.ui-aplc__err svg { width: 14px; height: 14px; fill: none; stroke: var(--ui-aplc-red); stroke-width: 1.6; stroke-linecap: round; }
.ui-aplc__err circle { fill: var(--ui-aplc-red); stroke-width: 1.2; }

.ui-aplc__step[data-state="active"] .ui-aplc__num,
.ui-aplc__step[data-state="done"] .ui-aplc__num,
.ui-aplc__step[data-state="failed"] .ui-aplc__num { opacity: 0; transform: scale(0.6); }
.ui-aplc__step[data-state="active"] .ui-aplc__spin { opacity: 1; transform: none; }
.ui-aplc__step[data-state="done"] .ui-aplc__ok { opacity: 1; transform: none; transition: opacity 160ms ease, transform 520ms cubic-bezier(0.34, 1.56, 0.64, 1); }
.ui-aplc__step[data-state="done"] .ui-aplc__ok path { stroke-dashoffset: 0; transition: stroke-dashoffset 420ms var(--ui-aplc-ease) 140ms; }
.ui-aplc__step[data-state="failed"] .ui-aplc__err { opacity: 1; transform: none; transition: opacity 160ms ease, transform 520ms cubic-bezier(0.34, 1.56, 0.64, 1); }

/* The progress line – only while running – fills blue segment by segment as steps finish */
.ui-aplc__line {
  position: relative;
  flex: 1;
  width: 1px;
  min-height: 6px;
  margin: 3px 0 -12px;
  background: var(--ui-aplc-rail);
  opacity: 0;
  transition: opacity 320ms ease;
}
.ui-aplc__line::after {
  content: "";
  position: absolute;
  inset: 0;
  background: var(--ui-aplc-accent);
  transform: scaleY(0);
  transform-origin: 50% 0;
  transition: transform 520ms var(--ui-aplc-ease);
}
.ui-aplc:not([data-status="draft"]) .ui-aplc__line { opacity: 1; }
.ui-aplc__step[data-state="done"] .ui-aplc__line::after { transform: none; }

/* Title, detail and tool */
.ui-aplc__main { min-width: 0; }
.ui-aplc__name {
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  color: var(--ui-aplc-strong);
  overflow-wrap: anywhere;
  transition: color 240ms ease;
}
.ui-aplc:not([data-status="draft"]) .ui-aplc__step[data-state="pending"] .ui-aplc__name { color: var(--ui-aplc-text); }
.ui-aplc__meta {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  column-gap: 8px;
  row-gap: 2px;
  min-width: 0;
  color: var(--ui-aplc-muted);
  font-size: 12.5px;
  line-height: 20px;
}
.ui-aplc__detail { min-width: 0; overflow-wrap: anywhere; }
.ui-aplc__tool {
  flex: none;
  max-width: 100%;
  overflow: hidden;
  padding: 0 5px;
  border-radius: 4px;
  background: var(--ui-aplc-chip);
  color: var(--ui-aplc-chip-ink);
  font-family: var(--ui-aplc-mono);
  font-size: 11px;
  line-height: 17px;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.ui-aplc__time {
  align-self: start;
  padding-left: 4px;
  color: var(--ui-aplc-muted);
  font-size: 12.5px;
  line-height: 20px;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
  animation: ui-aplc-fade 280ms ease both;
}
.ui-aplc__step[data-state="active"] .ui-aplc__time { color: var(--ui-aplc-strong); }

/* Rename in place: the input takes the title's exact type */
.ui-aplc__rename {
  display: block;
  width: 100%;
  margin: -1px 0 -1px -6px;
  padding: 0 5px;
  border: 0;
  border-radius: 5px;
  background: var(--ui-aplc-card);
  box-shadow: var(--ui-aplc-shadow), 0 0 0 3px color-mix(in srgb, var(--ui-aplc-focus) 20%, transparent);
  color: var(--ui-aplc-strong);
  font: inherit;
  font-size: 13px;
  line-height: 22px;
  outline: none;
}

/* A failed step: the reason and a way back in */
.ui-aplc__fail { display: grid; justify-items: start; gap: 7px; padding-top: 3px; animation: ui-aplc-enter 360ms var(--ui-aplc-ease) both; }
.ui-aplc__error { color: var(--ui-aplc-red); font-size: 12.5px; line-height: 18px; overflow-wrap: anywhere; }

/* ---------- Add step: folds away when the plan starts ---------- */
.ui-aplc__add {
  display: grid;
  grid-template-rows: 0fr;
  opacity: 0;
  transition: grid-template-rows 460ms var(--ui-aplc-ease), opacity 240ms ease;
}
.ui-aplc__add[data-open] { grid-template-rows: 1fr; opacity: 1; }
.ui-aplc__add-clip { min-height: 0; overflow: hidden; padding: 0 6px; }
.ui-aplc__add-row {
  display: flex;
  align-items: center;
  gap: 11px;
  min-height: 34px;
  margin: 2px 0 0;
  padding: 0 10px 0 31px;
  border-radius: calc(var(--aui-radius-sm, 6px) + 2px);
  cursor: text;
  transition: background-color 90ms ease-out;
}
.ui-aplc__add-row:hover { background: var(--ui-aplc-hover); }
.ui-aplc__add-row:focus-within { background: transparent; }
.ui-aplc__add-icon {
  display: grid;
  place-items: center;
  flex: none;
  width: 18px;
  height: 18px;
  color: var(--ui-aplc-muted);
  transition: color 140ms ease;
}
.ui-aplc__add-row:focus-within .ui-aplc__add-icon { color: var(--ui-aplc-strong); }
.ui-aplc__add-icon svg { width: 13px; height: 13px; fill: none; stroke: currentColor; stroke-width: 1.4; stroke-linecap: round; }
.ui-aplc__add-field {
  flex: 1;
  min-width: 0;
  height: 34px;
  padding: 0;
  border: 0;
  background: none;
  color: var(--ui-aplc-strong);
  font: inherit;
  font-size: 13px;
  outline: none;
}
.ui-aplc__add-field::placeholder { color: var(--ui-aplc-faint); opacity: 1; }

/* ---------- Footer under a hairline ---------- */
.ui-aplc__foot {
  display: flex;
  align-items: center;
  gap: 8px;
  min-height: 48px;
  padding: 8px 10px 8px 16px;
  border-top: 0.5px solid var(--ui-aplc-line);
  box-shadow: 0 -0.5px 0 var(--ui-aplc-line);
}
.ui-aplc__foot > * { animation: ui-aplc-swap 420ms var(--ui-aplc-ease) both; }
.ui-aplc__foot[data-kind="running"],
.ui-aplc__foot[data-kind="failed"] { padding-right: 16px; }
.ui-aplc__hint {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  color: var(--ui-aplc-muted);
  font-size: 12.5px;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.ui-aplc__actions { display: flex; align-items: center; gap: 8px; margin-left: auto; flex: none; }
.ui-aplc__state {
  display: inline-flex;
  align-items: center;
  gap: 9px;
  flex: 1;
  min-width: 0;
  color: var(--ui-aplc-strong);
  font-size: 13px;
  white-space: nowrap;
}
.ui-aplc__state > span:last-child { overflow: hidden; text-overflow: ellipsis; }
.ui-aplc__spin--foot { position: static; width: 14px; height: 14px; opacity: 1; transform: none; }
.ui-aplc__shine { position: relative; display: inline-block; color: var(--ui-aplc-muted); }
/* A darker band sweeping through the gray label while it works */
.ui-aplc__shine::after {
  content: attr(data-text);
  content: attr(data-text) / "";
  position: absolute;
  inset: 0;
  white-space: nowrap;
  color: transparent;
  background: linear-gradient(90deg, transparent 30%, var(--ui-aplc-shine) 50%, transparent 70%) 100% 0 / 300% 100% no-repeat;
  -webkit-background-clip: text;
  background-clip: text;
  animation: ui-aplc-sweep 1.8s linear infinite;
  pointer-events: none;
}
.ui-aplc__count { color: var(--ui-aplc-faint); font-variant-numeric: tabular-nums; }
.ui-aplc__state--failed { color: var(--ui-aplc-red); }
.ui-aplc__icon--state { width: 16px; height: 16px; stroke-width: 1.5; }
.ui-aplc__state--failed .ui-aplc__icon--state circle:first-child { fill: var(--ui-aplc-red-bg); stroke: none; }
.ui-aplc__dot { fill: currentColor; }
.ui-aplc__done-mark {
  display: grid;
  place-items: center;
  width: 16px;
  height: 16px;
  border-radius: 50%;
  background: var(--ui-aplc-accent);
  animation: ui-aplc-pop 520ms cubic-bezier(0.34, 1.56, 0.64, 1) both;
}
.ui-aplc__done-mark svg { width: 11px; height: 11px; fill: none; stroke: var(--ui-aplc-on-accent); stroke-width: 2; stroke-linecap: round; stroke-linejoin: round; }
.ui-aplc__done-mark path { stroke-dasharray: 1; stroke-dashoffset: 1; animation: ui-aplc-draw 420ms var(--ui-aplc-ease) 180ms forwards; }
.ui-aplc__elapsed { margin-left: auto; color: var(--ui-aplc-muted); font-size: 12.5px; font-variant-numeric: tabular-nums; white-space: nowrap; }

/* Buttons: a white chip with the card's hairline, and a dark solid one */
.ui-aplc__btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  min-height: 28px;
  padding: 4px 10px;
  border-radius: calc(var(--aui-radius, 7px) - 1px);
  font-size: 13px;
  font-weight: 500;
  line-height: 20px;
  white-space: nowrap;
  transition: background-color 140ms ease, color 140ms ease, box-shadow 140ms ease, transform 160ms var(--ui-aplc-ease), opacity 160ms ease;
}
.ui-aplc__btn:active { transform: scale(0.97); }
.ui-aplc__btn:disabled { opacity: 0.45; cursor: not-allowed; transform: none; }
:where(.ui-aplc) .ui-aplc__btn--ghost,
:where(.ui-aplc) .ui-aplc__btn--retry,
:where(.ui-aplc) .ui-aplc__btn--again { background: var(--ui-aplc-card); box-shadow: var(--ui-aplc-shadow); color: var(--ui-aplc-strong); }
.ui-aplc__btn--ghost:hover,
.ui-aplc__btn--retry:hover,
.ui-aplc__btn--again:hover { box-shadow: var(--ui-aplc-shadow-hover); }
:where(.ui-aplc) .ui-aplc__btn--primary { padding: 4px 9px 4px 11px; background: var(--ui-aplc-solid); color: var(--ui-aplc-on-solid); }
.ui-aplc__btn--primary:hover:not(:disabled) { background: var(--ui-aplc-solid-hover); }
.ui-aplc__play { width: 12px; height: 12px; fill: currentColor; transition: transform 200ms var(--ui-aplc-ease); }
.ui-aplc__btn--primary:hover:not(:disabled) .ui-aplc__play { transform: translateX(1px); }
.ui-aplc__btn--retry, .ui-aplc__btn--again { padding: 4px 10px 4px 8px; }
.ui-aplc__btn--again { margin-left: auto; }
.ui-aplc__btn--retry .ui-aplc__icon, .ui-aplc__btn--again .ui-aplc__icon { width: 13px; height: 13px; stroke-width: 1.5; }
.ui-aplc__btn--retry:active .ui-aplc__icon,
.ui-aplc__btn--again:active .ui-aplc__icon { transform: rotate(-60deg); transition: transform 200ms var(--ui-aplc-ease); }

/* ---------- Motion ---------- */
@keyframes ui-aplc-ray { 0% { opacity: 1; } 100% { opacity: 0.16; } }
@keyframes ui-aplc-enter { from { opacity: 0; transform: translateY(6px); } }
@keyframes ui-aplc-leave { to { grid-template-rows: 0fr; opacity: 0; } }
@keyframes ui-aplc-fade { from { opacity: 0; } }
@keyframes ui-aplc-swap { from { opacity: 0; transform: translateY(4px); filter: blur(2px); } }
@keyframes ui-aplc-pop { from { opacity: 0; transform: scale(0.5); } }
@keyframes ui-aplc-draw { to { stroke-dashoffset: 0; } }
@keyframes ui-aplc-sweep { from { background-position: 100% 0; } to { background-position: 0% 0; } }

/* Narrow: the hint drops away below 400px, gutters tighten below 340px */
@container (max-width: 400px) {
  .ui-aplc__hint { display: none; }
}
@container (max-width: 340px) {
  .ui-aplc__head { padding: 12px 12px 0; }
  .ui-aplc__list { padding: 8px 4px 0; }
  .ui-aplc__add-clip { padding: 0 4px; }
  .ui-aplc__row { column-gap: 9px; padding-left: 8px; padding-right: 8px; }
  .ui-aplc[data-status="draft"] .ui-aplc__row { padding-left: 27px; padding-right: 32px; }
  .ui-aplc__grip { left: 4px; }
  .ui-aplc__add-row { gap: 9px; padding-left: 27px; }
  .ui-aplc__foot { padding-left: 12px; }
}

/* Touch screens: grip and remove always there, bigger targets */
@media (pointer: coarse) {
  .ui-aplc__grip, .ui-aplc__remove { opacity: 1; }
  .ui-aplc__grip { top: 3px; height: 28px; }
  .ui-aplc__remove { top: 1px; right: 4px; width: 32px; height: 32px; }
  .ui-aplc[data-status="draft"] .ui-aplc__row { padding-right: 40px; }
  .ui-aplc__btn { min-height: 36px; padding-left: 14px; padding-right: 14px; }
  .ui-aplc__add-row, .ui-aplc__add-field { min-height: 44px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-aplc *, .ui-aplc *::before, .ui-aplc *::after {
    animation-duration: 1ms !important;
    animation-delay: 0ms !important;
    animation-iteration-count: 1 !important;
    transition-duration: 1ms !important;
    transition-delay: 0ms !important;
  }
  .ui-aplc__spin line { opacity: 0.55; }
  .ui-aplc__spin line:nth-child(-n + 3) { opacity: 1; }
  .ui-aplc__shine::after { display: none; }
  .ui-aplc__step[data-state="done"] .ui-aplc__ok path, .ui-aplc__done-mark path { stroke-dashoffset: 0; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-aplc {
  --ui-aplc-card: var(--aui-surface, #1c1c1e);
  --ui-aplc-strong: var(--aui-ink, #ffffff);
  --ui-aplc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-aplc-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-aplc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-aplc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.3));
  --ui-aplc-line: var(--aui-border, rgba(255, 255, 255, 0.08));
  --ui-aplc-ring: var(--aui-border-strong, rgba(255, 255, 255, 0.16));
  --ui-aplc-hover: var(--aui-subtle, rgba(255, 255, 255, 0.04));
  --ui-aplc-chip: rgba(255, 255, 255, 0.07);
  --ui-aplc-chip-ink: rgba(255, 255, 255, 0.78);
  --ui-aplc-rail: rgba(255, 255, 255, 0.1);
  --ui-aplc-accent: var(--aui-blue, #4fb0fe);
  --ui-aplc-on-accent: #ffffff;
  --ui-aplc-red: var(--aui-danger, #ff6b5f);
  --ui-aplc-red-bg: color-mix(in srgb, var(--aui-red, #ff6b5f) 16%, transparent);
  /* The primary inverts: a light chip with dark text */
  --ui-aplc-solid: var(--aui-primary, rgba(255, 255, 255, 0.9));
  --ui-aplc-solid-hover: rgba(255, 255, 255, 0.82);
  --ui-aplc-on-solid: var(--aui-on-primary, #161618);
  --ui-aplc-shine: #ffffff;
  --ui-aplc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-aplc-shadow-hover: 0 0 0 0.5px rgba(255, 255, 255, 0.16), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-aplc-lift: 0 12px 28px -6px rgba(0, 0, 0, 0.6), 0 0 0 0.5px rgba(255, 255, 255, 0.14);
  --ui-aplc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
`;
