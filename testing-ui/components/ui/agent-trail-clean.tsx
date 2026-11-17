"use client";

import {
  useCallback,
  useEffect,
  useId,
  useLayoutEffect,
  useRef,
  useState,
  type CSSProperties,
  type KeyboardEvent,
  type ReactNode,
} from "react";

/*
 * Agent Trail (clean style) – the steps an agent works through, as one quiet trail, in a single self-contained file.
 * One flat card with a 0.5px hairline: a header with the task, the agent and "3/5"; under it every step on a rail: done ones with a tinted
 * check and their time, the running one with a spinning ring, a shimmering status and a live timer,
 * branching into its sub-steps; a step that needs approval waits with a dashed orange ring and
 * "Approval", then "Needs you" – a button that opens Approve and Decline right under the row.
 * A short light runs down the branch into the sub-step the agent is on, and that dot rings as it arrives.
 * The rail is one SVG drawn from where the rows really are, so it follows every fold while it animates.
 * The styles are injected below, so no extra files are needed.
 */

export type TrailStepState = "done" | "running" | "pending" | "waiting" | "failed" | "declined";
export type TrailSubstepState = "done" | "running" | "pending";

export type TrailSubstep = {
  /** Stable id – falls back to the position */
  id?: string;
  /** What happened – "Found the empty-cart case" */
  title: string;
  /** done (default), running or pending – the light runs to the running one */
  state?: TrailSubstepState;
  /** A short fact on the right – a file, a diff, a count; long ones keep their end */
  detail?: string;
};

export type TrailStep = {
  /** Stable id – opening, closing and the live region track steps by it */
  id: string;
  title: string;
  state: TrailStepState;
  /** How long a done step took – ms as a number (12s, 1m 4s, 1h 2m, 3d 4h), or your own text */
  duration?: number | string;
  /** What a running step does right now, shimmering – one word in the present, "Testing" */
  status?: string;
  /** When a running step started (Date.now()) – a live timer counts up next to the status */
  startedAt?: number;
  /** Needs approval before it runs – a dashed orange ring and "Approval", then "Needs you" while waiting */
  gate?: boolean;
  /** The tool or system it works in – its logo sits before the title, faded while the step is to come */
  tool?: { logo: ReactNode; name: string };
  /** What the agent does inside the step */
  substeps?: TrailSubstep[];
  /** What a waiting step asks you to approve, shown above Approve and Decline */
  ask?: string;
};

export type AgentTrailLabels = {
  /** The list's name when there is no header title */
  title: string;
  running: string;
  approval: string;
  waiting: string;
  failed: string;
  declined: string;
  done: string;
  pending: string;
  /** No steps */
  empty: string;
  /** A step without a title */
  untitled: string;
  /** "+3 earlier" */
  earlier: string;
  /** "+2 more" */
  more: string;
  /** Folds a long sub-step list again */
  fewer: string;
  approve: string;
  decline: string;
};

export type AgentTrailProps = {
  /** Steps in the order the agent walks them */
  steps: TrailStep[];
  /** The task, in a header over the trail with how many steps are done – leave it out for no header */
  title?: string;
  /** Who works on it – logo and name in the header, before the count */
  agent?: { name: string; logo?: ReactNode };
  /** Which steps show their sub-steps (controlled). By default the running one opens, the rest with a click */
  expanded?: string[];
  onExpandedChange?: (ids: string[]) => void;
  /** A waiting step was approved – with this (or onDecline) "Needs you" becomes a button */
  onApprove?: (step: TrailStep) => void;
  /** A waiting step was declined – set its state to "declined" in your data */
  onDecline?: (step: TrailStep) => void;
  /** Every word, to translate or tune */
  labels?: Partial<AgentTrailLabels>;
  className?: string;
};

const DEFAULT_LABELS: AgentTrailLabels = {
  title: "Steps",
  running: "Running",
  approval: "Approval",
  waiting: "Needs you",
  failed: "Failed",
  declined: "Declined",
  done: "Done",
  pending: "To do",
  empty: "No steps yet",
  untitled: "Untitled step",
  earlier: "earlier",
  more: "more",
  fewer: "Show fewer",
  approve: "Approve",
  decline: "Decline",
};

// Rail geometry, from the start edge of the list: the step markers and the sub-step dots
const X0 = 9;
const X1 = 21;
const RAIL_W = 32;
const FOLD_AT = 6;
const WINDOW = 5;
// The light's layers: the longest is faintest, so it fades out towards the back
const LIGHT = [
  { d: "30px", o: 0.14 },
  { d: "22px", o: 0.24 },
  { d: "14px", o: 0.45 },
  { d: "7px", o: 1 },
];

export function AgentTrail({
  steps,
  title,
  agent,
  expanded: expandedProp,
  onExpandedChange,
  onApprove,
  onDecline,
  labels: labelsProp,
  className,
}: AgentTrailProps) {
  const id = useId();
  const L = { ...DEFAULT_LABELS, ...labelsProp };
  const list = useRef<HTMLOListElement>(null);
  const rail = useRef<SVGSVGElement>(null);
  const light = useRef<SVGGElement>(null);

  const done = steps.filter((s) => s.state === "done").length;
  const running = steps.find((s) => s.state === "running");

  /* ---- Which steps are open: the running one by itself, the rest by hand ---- */
  const [opened, setOpened] = useState<string[]>([]);
  const [closed, setClosed] = useState<string[]>([]);
  const hasSubs = (s: TrailStep) => !!s.substeps && s.substeps.length > 0;
  const isOpen = (s: TrailStep) =>
    hasSubs(s) && (expandedProp ? expandedProp.includes(s.id) : (s.state === "running" && !closed.includes(s.id)) || opened.includes(s.id));
  const toggle = (s: TrailStep) => {
    const was = isOpen(s);
    if (!expandedProp) {
      if (was) {
        setOpened((o) => o.filter((x) => x !== s.id));
        if (s.state === "running") setClosed((c) => [...c, s.id]);
      } else {
        setOpened((o) => [...o, s.id]);
        setClosed((c) => c.filter((x) => x !== s.id));
      }
    }
    onExpandedChange?.(steps.filter((x) => (x.id === s.id ? !was : isOpen(x))).map((x) => x.id));
  };

  /* ---- Long sub-step lists fold to five rows around the running one ---- */
  const [showAll, setShowAll] = useState<Record<string, "top" | "bottom">>({});

  /* ---- The answer panel under a waiting step ---- */
  const [asking, setAsking] = useState<string | null>(null);
  const needsBtn = useRef(new Map<string, HTMLButtonElement>());
  const approveBtn = useRef<HTMLButtonElement>(null);
  const actionable = !!(onApprove || onDecline);
  const openAsk = (s: TrailStep) => setAsking((a) => (a === s.id ? null : s.id));
  const closeAsk = (s: TrailStep, refocus: boolean) => {
    setAsking(null);
    if (refocus) requestAnimationFrame(() => needsBtn.current.get(s.id)?.focus({ preventScroll: true }));
  };
  const asked = asking ? steps.find((s) => s.id === asking && s.state === "waiting") : undefined;
  useEffect(() => {
    if (asked) approveBtn.current?.focus({ preventScroll: true });
  }, [asked]);

  /* ---- A live clock for running steps ---- */
  const [now, setNow] = useState(() => Date.now());
  const ticking = steps.some((s) => s.state === "running" && s.startedAt != null);
  useEffect(() => {
    if (!ticking) return;
    const tick = () => setNow(Date.now());
    const first = window.setTimeout(tick, 0);
    const t = window.setInterval(tick, 1000);
    return () => {
      window.clearTimeout(first);
      window.clearInterval(t);
    };
  }, [ticking]);

  /* ---- Announce finished, failed and waiting steps; remember which just finished, for the check's pop ---- */
  const sig = steps.map((s) => `${s.id}:${s.state}`).join("|");
  const [seen, setSeen] = useState(() => ({ sig, states: new Map(steps.map((s) => [s.id, s.state])) }));
  const [fresh, setFresh] = useState<string[]>([]);
  const [announce, setAnnounce] = useState("");
  if (seen.sig !== sig) {
    const said: string[] = [];
    const popped: string[] = [];
    steps.forEach((s) => {
      const was = seen.states.get(s.id);
      if (was === undefined || was === s.state) return;
      const name = s.title || L.untitled;
      if (s.state === "done") {
        popped.push(s.id);
        said.push(`${name} – ${L.done}${s.duration != null ? `, ${formatDuration(s.duration)}` : ""}`);
      } else if (s.state === "failed") said.push(`${name} – ${L.failed}`);
      else if (s.state === "waiting") said.push(`${name} – ${L.waiting}`);
    });
    setSeen({ sig, states: new Map(steps.map((s) => [s.id, s.state])) });
    if (said.length) setAnnounce(said.join(". "));
    if (popped.length) setFresh((f) => [...f.filter((id) => !popped.includes(id)), ...popped]);
  }

  /* ---- The rail: one SVG, drawn from where the rows are – every frame while something folds ---- */
  const lightKey = (() => {
    if (!running || !isOpen(running)) return "";
    const i = running.substeps?.findIndex((x) => x.state === "running") ?? -1;
    return i < 0 ? "" : `${running.id}:${running.substeps?.[i].id ?? i}`;
  })();

  const draw = useCallback(() => {
    const host = list.current;
    const svg = rail.current;
    if (!host || !svg) return;
    const box = host.getBoundingClientRect();
    const h = Math.max(1, box.height);
    svg.setAttribute("viewBox", `0 0 ${RAIL_W} ${h}`);
    svg.style.height = `${h}px`;
    const items = Array.from(host.querySelectorAll<HTMLElement>(":scope > .ui-atrc__step"));
    const marker = (el: HTMLElement) => {
      const r = el.querySelector<HTMLElement>(":scope > .ui-atrc__row")!.getBoundingClientRect();
      return r.top - box.top + r.height / 2;
    };
    const segs = svg.querySelectorAll<SVGGElement>(":scope > .ui-atrc__seg");
    items.forEach((el, i) => {
      const seg = segs[i];
      if (!seg) return;
      const next = items[i + 1];
      if (!next) {
        seg.querySelectorAll("path").forEach((p) => p.setAttribute("d", ""));
        return;
      }
      const a = marker(el) + 8;
      const b = marker(next) - 8;
      const clip = el.querySelector<HTMLElement>(":scope > .ui-atrc__subs > .ui-atrc__clip");
      const open = clip ? clip.getBoundingClientRect().height : 0;
      const t = Math.max(0, Math.min(1, open / 24));
      const xb = X0 + (X1 - X0) * t;
      const c = Math.max(0, Math.min(16, (b - a) / 2));
      const d =
        t === 0 || b - a < 4
          ? `M${X0} ${a}V${b}`
          : `M${X0} ${a}C${X0} ${a + c / 2} ${xb} ${a + c / 2} ${xb} ${a + c}V${b - c}C${xb} ${b - c / 2} ${X0} ${b - c / 2} ${X0} ${b}`;
      seg.querySelectorAll("path").forEach((p) => p.setAttribute("d", d));
    });
    // The light: from the running marker down its branch into the sub-step it is on
    const g = light.current;
    if (!g) return;
    const runEl = host.querySelector<HTMLElement>(":scope > .ui-atrc__step[data-state='running']");
    const dot = runEl?.querySelector<HTMLElement>(".ui-atrc__sub[data-state='running'] .ui-atrc__dot");
    const clip = runEl?.querySelector<HTMLElement>(":scope > .ui-atrc__subs > .ui-atrc__clip");
    const inner = clip?.firstElementChild as HTMLElement | null | undefined;
    const settled = !!clip && !!inner && clip.getBoundingClientRect().height >= inner.getBoundingClientRect().height - 1;
    if (!runEl || !dot || !settled) {
      g.dataset.off = "";
      return;
    }
    const a = marker(runEl) + 8;
    const dr = dot.getBoundingClientRect();
    const y = dr.top - box.top + dr.height / 2;
    if (y - a < 18) {
      g.dataset.off = "";
      return;
    }
    const d = `M${X0} ${a}C${X0} ${a + 8} ${X1} ${a + 8} ${X1} ${a + 16}V${y}`;
    const paths = g.querySelectorAll("path");
    paths.forEach((p) => p.setAttribute("d", d));
    const len = paths[0]?.getTotalLength() ?? 0;
    if (Math.abs(parseFloat(g.style.getPropertyValue("--len") || "0") - len) > 0.5) g.style.setProperty("--len", `${len.toFixed(1)}px`);
    delete g.dataset.off;
  }, []);

  useLayoutEffect(() => {
    draw();
  });
  useEffect(() => {
    const host = list.current;
    if (!host) return;
    let raf = 0;
    let until = 0;
    const loop = () => {
      draw();
      raf = performance.now() < until ? requestAnimationFrame(loop) : 0;
    };
    const kick = () => {
      until = performance.now() + 640;
      if (!raf) raf = requestAnimationFrame(loop);
    };
    host.addEventListener("transitionrun", kick);
    host.addEventListener("transitionend", kick);
    const ro = new ResizeObserver(kick);
    ro.observe(host);
    return () => {
      host.removeEventListener("transitionrun", kick);
      host.removeEventListener("transitionend", kick);
      ro.disconnect();
      cancelAnimationFrame(raf);
    };
  }, [draw]);

  const onMainKey = (e: KeyboardEvent<HTMLDivElement>, s: TrailStep) => {
    if (!hasSubs(s) || (e.key !== "Enter" && e.key !== " ")) return;
    e.preventDefault();
    toggle(s);
  };

  const listName = title || L.title;

  return (
    <section className={["ui-atrc", className].filter(Boolean).join(" ")} aria-label={title ? undefined : listName} aria-labelledby={title ? `${id}-title` : undefined}>
      <style href="ui-agent-trail-clean" precedence="default">
        {css}
      </style>
      <span className="ui-atrc-sr" role="status" aria-live="polite">
        {announce}
      </span>

      {title != null && (
        <header className="ui-atrc__head">
          <h3 className="ui-atrc__task" id={`${id}-title`} dir="auto" title={title}>
            {title}
          </h3>
          {agent && (
            <span className="ui-atrc__agent">
              {agent.logo != null && (
                <span className="ui-atrc__agent-logo" aria-hidden="true">
                  {agent.logo}
                </span>
              )}
              <span dir="auto">{agent.name}</span>
            </span>
          )}
          {steps.length > 0 && (
            <span className="ui-atrc__count">
              <span aria-hidden="true">
                {done}/{steps.length}
              </span>
              <span className="ui-atrc-sr">
                {done} of {steps.length} steps done
              </span>
            </span>
          )}
        </header>
      )}

      <div className="ui-atrc__card">
        {steps.length === 0 ? (
          <p className="ui-atrc__empty">{L.empty}</p>
        ) : (
          <div className="ui-atrc__body">
            <svg ref={rail} className="ui-atrc__rail" width={RAIL_W} aria-hidden="true" focusable="false">
              {steps.map((s, i) => (
                <g key={s.id} className="ui-atrc__seg" data-fill={(s.state === "done" && i < steps.length - 1) || undefined}>
                  <path className="ui-atrc__seg-base" />
                  <path className="ui-atrc__seg-fill" pathLength={1} />
                </g>
              ))}
              <g ref={light} key={lightKey || "none"} className="ui-atrc__light" data-off="">
                {LIGHT.map((l) => (
                  <path key={l.d} style={{ "--d": l.d, opacity: l.o } as CSSProperties} />
                ))}
              </g>
            </svg>

            <ol ref={list} className="ui-atrc__list" aria-label={listName}>
              {steps.map((s) => {
                const open = isOpen(s);
                const subs = s.substeps ?? [];
                const name = s.title || L.untitled;
                const showAsk = s.state === "waiting" && actionable;
                const askOpen = showAsk && asking === s.id;
                const time = s.state === "done" && s.duration != null ? formatDuration(s.duration) : null;
                const live = s.state === "running" && s.startedAt != null ? formatDuration(Math.max(0, now - s.startedAt)) : null;
                const stateWord =
                  s.state === "pending" && s.gate ? `${L.pending}, ${L.approval}` : s.state === "running" ? (s.status ?? L.running) : L[s.state];
                const spoken = `${name} – ${stateWord}${time ? `, ${time}` : live ? `, ${live}` : ""}`;
                return (
                  <li
                    key={s.id}
                    className="ui-atrc__step"
                    data-state={s.state}
                    data-gate={s.gate || undefined}
                    data-open={open || undefined}
                    aria-current={s.state === "running" ? "step" : undefined}
                  >
                    <div className="ui-atrc__row">
                      <Marker state={s.state} gate={!!s.gate} pop={fresh.includes(s.id)} />
                      <div
                        className="ui-atrc__main"
                        role={hasSubs(s) ? "button" : undefined}
                        tabIndex={hasSubs(s) ? 0 : -1}
                        aria-expanded={hasSubs(s) ? open : undefined}
                        aria-controls={hasSubs(s) ? `${id}-${s.id}-subs` : undefined}
                        onClick={() => hasSubs(s) && toggle(s)}
                        onKeyDown={(e) => onMainKey(e, s)}
                      >
                        <span className="ui-atrc-sr">{spoken}</span>
                        {s.tool && (
                          <span className="ui-atrc__tool" title={s.tool.name} aria-hidden="true">
                            {s.tool.logo}
                          </span>
                        )}
                        <span className="ui-atrc__title" dir="auto" title={name} aria-hidden="true">
                          {name}
                        </span>
                        <span className="ui-atrc__end" aria-hidden="true">
                          {s.state === "running" && (
                            <>
                              {s.status && (
                                <span className="ui-atrc__status" key={s.status} data-text={s.status} dir="auto">
                                  {s.status}
                                </span>
                              )}
                              {live && <span className="ui-atrc__time">{live}</span>}
                            </>
                          )}
                          {time && <span className="ui-atrc__time">{time}</span>}
                          {s.state === "pending" && s.gate && <span className="ui-atrc__badge">{L.approval}</span>}
                          {s.state === "waiting" && !showAsk && <span className="ui-atrc__badge">{L.waiting}</span>}
                          {s.state === "failed" && <span className="ui-atrc__failed">{L.failed}</span>}
                          {s.state === "declined" && <span className="ui-atrc__time">{L.declined}</span>}
                        </span>
                      </div>
                      {showAsk && (
                        <button
                          ref={(el) => {
                            if (el) needsBtn.current.set(s.id, el);
                            else needsBtn.current.delete(s.id);
                          }}
                          type="button"
                          className="ui-atrc__badge ui-atrc__needs"
                          aria-expanded={askOpen}
                          aria-controls={`${id}-${s.id}-ask`}
                          onClick={() => openAsk(s)}
                        >
                          {L.waiting}
                          <svg viewBox="0 0 12 12" aria-hidden="true">
                            <path d="m3.5 4.75 2.5 2.5 2.5-2.5" />
                          </svg>
                        </button>
                      )}
                    </div>

                    {showAsk && (
                      <div className="ui-atrc__fold" data-open={askOpen || undefined} inert={!askOpen}>
                        <div className="ui-atrc__fold-clip">
                          <div
                            className="ui-atrc__ask"
                            id={`${id}-${s.id}-ask`}
                            role="group"
                            aria-label={name}
                            onKeyDown={(e) => {
                              if (e.key !== "Escape") return;
                              e.preventDefault();
                              e.stopPropagation();
                              closeAsk(s, true);
                            }}
                          >
                            {s.ask && (
                              <p className="ui-atrc__ask-text" dir="auto">
                                {s.ask}
                              </p>
                            )}
                            <div className="ui-atrc__ask-buttons">
                              {onDecline && (
                                <button
                                  type="button"
                                  className="ui-atrc__btn"
                                  ref={onApprove ? undefined : approveBtn}
                                  onClick={() => {
                                    closeAsk(s, false);
                                    onDecline(s);
                                  }}
                                >
                                  {L.decline}
                                </button>
                              )}
                              {onApprove && (
                                <button
                                  type="button"
                                  className="ui-atrc__btn ui-atrc__btn--primary"
                                  ref={approveBtn}
                                  onClick={() => {
                                    closeAsk(s, false);
                                    onApprove(s);
                                  }}
                                >
                                  {L.approve}
                                </button>
                              )}
                            </div>
                          </div>
                        </div>
                      </div>
                    )}

                    {hasSubs(s) && (
                      <div className="ui-atrc__subs" id={`${id}-${s.id}-subs`} data-open={open || undefined} inert={!open}>
                        <div className="ui-atrc__clip">
                          <Substeps
                            subs={subs}
                            all={showAll[s.id]}
                            labels={L}
                            onShow={(where) => setShowAll((m) => ({ ...m, [s.id]: where }))}
                            onFold={() =>
                              setShowAll((m) => {
                                const next = { ...m };
                                delete next[s.id];
                                return next;
                              })
                            }
                          />
                        </div>
                      </div>
                    )}
                  </li>
                );
              })}
            </ol>
          </div>
        )}
      </div>
    </section>
  );
}

/* ---------- Pieces ---------- */

function Substeps({
  subs,
  all,
  labels,
  onShow,
  onFold,
}: {
  subs: TrailSubstep[];
  all: "top" | "bottom" | undefined;
  labels: AgentTrailLabels;
  onShow: (where: "top" | "bottom") => void;
  onFold: () => void;
}) {
  const at = Math.max(0, subs.findIndex((x) => x.state === "running"));
  const fold = subs.length > FOLD_AT && !all;
  const start = fold ? Math.max(0, Math.min(at - Math.floor(WINDOW / 2), subs.length - WINDOW)) : 0;
  const end = fold ? start + WINDOW : subs.length;
  const before = start;
  const after = subs.length - end;
  const foldRow = (where: "top" | "bottom", text: string, onClick: () => void, expanded: boolean) => (
    <li className="ui-atrc__sub ui-atrc__more" key={`fold-${where}`}>
      <span className="ui-atrc__dot ui-atrc__dot--more" aria-hidden="true" />
      <button type="button" className="ui-atrc__more-btn" aria-expanded={expanded} onClick={onClick}>
        {text}
      </button>
    </li>
  );
  return (
    <ol className="ui-atrc__sublist">
      {fold && before > 0 && foldRow("top", `+${before} ${labels.earlier}`, () => onShow("top"), false)}
      {all === "top" && foldRow("top", labels.fewer, onFold, true)}
      {subs.slice(start, end).map((x, i) => {
        const state = x.state ?? "done";
        return (
          <li
            key={x.id ?? `i${start + i}`}
            className="ui-atrc__sub"
            data-state={state}
            aria-current={state === "running" ? "step" : undefined}
          >
            <span className="ui-atrc__dot" aria-hidden="true" />
            <span className="ui-atrc__sub-title" dir="auto" title={x.title}>
              {x.title}
            </span>
            {x.detail && (
              <span className="ui-atrc__detail" title={x.detail}>
                <span className="ui-atrc__detail-in">
                  <bdi>{x.detail}</bdi>
                </span>
              </span>
            )}
          </li>
        );
      })}
      {fold && after > 0 && foldRow("bottom", `+${after} ${labels.more}`, () => onShow("bottom"), false)}
      {all === "bottom" && foldRow("bottom", labels.fewer, onFold, true)}
    </ol>
  );
}

function Marker({ state, gate, pop }: { state: TrailStepState; gate: boolean; pop: boolean }) {
  return (
    <span className="ui-atrc__marker" data-state={state} data-gate={gate || undefined} data-pop={pop || undefined} aria-hidden="true">
      <svg viewBox="0 0 16 16" key={state}>
        {state === "done" && (
          <>
            <circle className="ui-atrc__m-fill" cx="8" cy="8" r="8" />
            <path className="ui-atrc__m-check" d="M4.9 8.3 7 10.3l4.1-4.5" pathLength={1} />
          </>
        )}
        {state === "running" && (
          <>
            <circle className="ui-atrc__m-track" cx="8" cy="8" r="6.9" />
            <path className="ui-atrc__m-arc" d="M8 1.1A6.9 6.9 0 0 1 14.9 8" />
          </>
        )}
        {state === "pending" && <circle className={gate ? "ui-atrc__m-gate" : "ui-atrc__m-ring"} cx="8" cy="8" r="6.9" />}
        {state === "waiting" && (
          <>
            <circle className="ui-atrc__m-wait" cx="8" cy="8" r="8" />
            <path className="ui-atrc__m-pause" d="M6.6 5.6v4.8M9.4 5.6v4.8" />
          </>
        )}
        {state === "failed" && (
          <>
            <circle className="ui-atrc__m-fail" cx="8" cy="8" r="8" />
            <path className="ui-atrc__m-x" d="m5.9 5.9 4.2 4.2m0-4.2-4.2 4.2" />
          </>
        )}
        {state === "declined" && (
          <>
            <circle className="ui-atrc__m-off" cx="8" cy="8" r="8" />
            <path className="ui-atrc__m-dash" d="M5.4 8h5.2" />
          </>
        )}
      </svg>
    </span>
  );
}

/* ---------- Helpers ---------- */

/** 8000 → "8s", 64000 → "1m 4s", 3720000 → "1h 2m", 273600000 → "3d 4h"; text passes through */
function formatDuration(v: number | string) {
  if (typeof v === "string") return v;
  if (!Number.isFinite(v) || v < 1000) return "<1s";
  const s = Math.floor(v / 1000);
  if (s < 60) return `${s}s`;
  const m = Math.floor(s / 60);
  if (m < 60) return s % 60 ? `${m}m ${s % 60}s` : `${m}m`;
  const h = Math.floor(m / 60);
  if (h < 24) return m % 60 ? `${h}h ${m % 60}m` : `${h}h`;
  const d = Math.floor(h / 24);
  return h % 24 ? `${d}d ${h % 24}h` : `${d}d`;
}

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – --ui-atrc-accent and --ui-atrc-wash set the trail, --ui-atrc-loop the light's speed */
.ui-atrc {
  --ui-atrc-accent: var(--aui-blue, #0a84ff);
  --ui-atrc-wash: color-mix(in srgb, var(--ui-atrc-accent) 13%, #ffffff);
  --ui-atrc-loop: 2.6s;
  --ui-atrc-card: var(--aui-surface, #ffffff);
  --ui-atrc-line: rgba(0, 0, 0, 0.14);
  --ui-atrc-hair: var(--aui-border, rgba(0, 0, 0, 0.08));
  --ui-atrc-strong: var(--aui-ink, #000000);
  --ui-atrc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-atrc-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-atrc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-atrc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.3));
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-atrc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-atrc-chip: rgba(0, 0, 0, 0.05);
  --ui-atrc-hover: rgba(0, 0, 0, 0.03);
  --ui-atrc-solid: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-atrc-solid-hover: rgba(0, 0, 0, 0.8);
  --ui-atrc-on-solid: var(--aui-on-primary, #fcfcfc);
  --ui-atrc-orange: #ef8a2c;
  --ui-atrc-orange-ink: #b25e00;
  --ui-atrc-orange-bg: #fdeedd;
  --ui-atrc-red: #d92d20;
  --ui-atrc-red-bg: #fde6e3;
  --ui-atrc-off-bg: #ededed;
  --ui-atrc-shine: rgba(255, 255, 255, 0.85);
  --ui-atrc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-atrc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  --ui-atrc-step: 32px;
  --ui-atrc-sub: 24px;
  position: relative;
  box-sizing: border-box;
  container-type: inline-size;
  width: 100%;
  max-width: 360px;
  min-width: 0;
  border-radius: var(--aui-radius-lg, 12px);
  background: var(--ui-atrc-card);
  box-shadow: var(--aui-shadow-card, var(--ui-atrc-shadow));
  color: var(--ui-atrc-ink);
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  line-height: 20px;
  text-align: start;
  -webkit-font-smoothing: antialiased;
}
.ui-atrc *, .ui-atrc *::before, .ui-atrc *::after { box-sizing: border-box; }
:where(.ui-atrc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-atrc) h3, :where(.ui-atrc) p, :where(.ui-atrc) ol { margin: 0; padding: 0; }
:where(.ui-atrc) ol { list-style: none; }
.ui-atrc :focus-visible { outline: 2px solid var(--ui-atrc-focus); outline-offset: 2px; }
.ui-atrc-sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }

/* Header row in the card: task, agent, count */
.ui-atrc__head { display: flex; align-items: center; gap: 10px; min-width: 0; padding: 10px 16px 0; }
.ui-atrc__task { flex: 1; min-width: 0; overflow: hidden; color: var(--ui-atrc-strong); font-size: 14px; font-weight: 500; line-height: 20px; white-space: nowrap; text-overflow: ellipsis; }
.ui-atrc__agent {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex: none;
  max-width: 45%;
  height: 24px;
  padding: 0 8px;
  overflow: hidden;
  border-radius: 6px;
  background: var(--ui-atrc-chip);
  color: var(--ui-atrc-text);
  font-size: 13px;
  white-space: nowrap;
}
.ui-atrc__agent > span:last-child { overflow: hidden; text-overflow: ellipsis; }
.ui-atrc__agent-logo { display: grid; place-items: center; flex: none; width: 14px; height: 14px; }
.ui-atrc__agent-logo > svg, .ui-atrc__agent-logo > img { width: 14px; height: 14px; }
.ui-atrc__count { flex: none; color: var(--ui-atrc-muted); font-size: 13.5px; font-variant-numeric: tabular-nums; unicode-bidi: isolate; }

/* The trail */
.ui-atrc__body { position: relative; padding: 4px 16px 10px; }
.ui-atrc:not(:has(.ui-atrc__head)) .ui-atrc__body { padding-top: 10px; }
.ui-atrc:not(:has(.ui-atrc__head)) .ui-atrc__rail { top: 10px; }
.ui-atrc__empty { padding: 18px 16px; color: var(--ui-atrc-muted); text-align: center; }

/* The rail sits under the markers; its paths are drawn from the rows' real positions */
.ui-atrc__rail { position: absolute; top: 4px; inset-inline-start: 16px; overflow: visible; pointer-events: none; }
.ui-atrc__rail:dir(rtl) { transform: scaleX(-1); }
.ui-atrc__seg path { fill: none; stroke-width: 1.5; stroke-linecap: round; }
.ui-atrc__seg-base { stroke: var(--ui-atrc-line); }
.ui-atrc__seg-fill { stroke: var(--ui-atrc-accent); stroke-width: 2; stroke-dasharray: 1 1; stroke-dashoffset: 1; }
/* The line to the next step fills once a step is done */
.ui-atrc__seg[data-fill] .ui-atrc__seg-fill { stroke-dashoffset: 0; transition: stroke-dashoffset 560ms var(--ui-atrc-ease) 120ms; }

/* The light: four dashes of falling strength, ending together – bright at the front, gone at the back */
.ui-atrc__light path {
  fill: none;
  stroke: var(--ui-atrc-accent);
  stroke-width: 2;
  stroke-linecap: butt;
  stroke-dasharray: var(--d) 9999px;
  stroke-dashoffset: var(--d);
  animation: ui-atrc-light var(--ui-atrc-loop) linear infinite;
}
.ui-atrc__light path:last-child { stroke-linecap: round; }
.ui-atrc__light[data-off] { display: none; }

.ui-atrc__list { position: relative; }
.ui-atrc__row { display: flex; align-items: center; gap: 0; min-width: 0; height: var(--ui-atrc-step); }

/* Markers: 16px, on the rail */
.ui-atrc__marker { position: relative; z-index: 1; display: grid; place-items: center; flex: none; width: 18px; height: 16px; }
.ui-atrc__marker svg { width: 16px; height: 16px; overflow: visible; }
.ui-atrc__m-fill { fill: var(--ui-atrc-wash); }
.ui-atrc__m-check { fill: none; stroke: var(--ui-atrc-accent); stroke-width: 1.6; stroke-linecap: round; stroke-linejoin: round; }
.ui-atrc__marker[data-pop] svg { animation: ui-atrc-pop 420ms var(--ui-atrc-ease) both; }
.ui-atrc__marker[data-pop] .ui-atrc__m-check { stroke-dasharray: 1; stroke-dashoffset: 1; animation: ui-atrc-draw 360ms var(--ui-atrc-ease) 140ms forwards; }
.ui-atrc__m-track { fill: var(--ui-atrc-card); stroke: var(--ui-atrc-line); stroke-width: 1.5; }
.ui-atrc__m-arc { fill: none; stroke: var(--ui-atrc-accent); stroke-width: 1.6; stroke-linecap: round; transform-origin: 8px 8px; animation: ui-atrc-spin 900ms linear infinite; }
.ui-atrc__m-ring { fill: var(--ui-atrc-card); stroke: var(--ui-atrc-line); stroke-width: 1.5; }
.ui-atrc__m-gate { fill: var(--ui-atrc-card); stroke: var(--ui-atrc-orange); stroke-width: 1.5; stroke-dasharray: 2.55 2.15; }
.ui-atrc__m-wait { fill: var(--ui-atrc-orange-bg); }
.ui-atrc__m-pause { stroke: var(--ui-atrc-orange-ink); stroke-width: 1.6; stroke-linecap: round; }
.ui-atrc__m-fail { fill: var(--ui-atrc-red-bg); }
.ui-atrc__m-x { stroke: var(--ui-atrc-red); stroke-width: 1.6; stroke-linecap: round; }
.ui-atrc__m-off { fill: var(--ui-atrc-off-bg); }
.ui-atrc__m-dash { stroke: var(--ui-atrc-muted); stroke-width: 1.6; stroke-linecap: round; }
.ui-atrc__marker[data-state="waiting"] svg { animation: ui-atrc-pop 420ms var(--ui-atrc-ease) both; }

/* The row's text: tool logo, title, and the end side (never over 40%) */
.ui-atrc__main {
  position: relative;
  display: flex;
  align-items: center;
  gap: 6px;
  flex: 1;
  min-width: 0;
  height: 100%;
  margin-inline-start: 14px;
  border-radius: 8px;
  outline-offset: 0 !important;
}
.ui-atrc__main[role="button"] { cursor: pointer; }
.ui-atrc__main[role="button"]::before {
  content: "";
  position: absolute;
  inset: 2px -6px 2px -6px;
  border-radius: 8px;
  background: var(--ui-atrc-hover);
  opacity: 0;
  transition: opacity 140ms ease;
}
.ui-atrc__main[role="button"]:hover::before { opacity: 1; }
.ui-atrc__main:focus { outline: none; }
.ui-atrc__main:focus-visible { outline: 2px solid var(--ui-atrc-focus); outline-offset: 0; }
.ui-atrc__tool {
  position: relative;
  display: grid;
  place-items: center;
  flex: none;
  width: 20px;
  height: 20px;
  border-radius: 50%;
  background: var(--ui-atrc-card);
  box-shadow: 0 0 0 1px var(--ui-atrc-hair);
  color: var(--ui-atrc-ink);
  transition: opacity 240ms ease;
}
.ui-atrc__tool > svg, .ui-atrc__tool > img { width: 12px; height: 12px; }
.ui-atrc__step:is([data-state="pending"], [data-state="declined"]) .ui-atrc__tool > * { opacity: 0.55; }
.ui-atrc__title {
  position: relative;
  flex: 1;
  min-width: 0;
  overflow: hidden;
  color: var(--ui-atrc-text);
  font-size: 14px;
  line-height: 20px;
  white-space: nowrap;
  text-overflow: ellipsis;
  transition: color 300ms ease;
}
.ui-atrc__step:is([data-state="running"], [data-state="waiting"], [data-state="failed"]) .ui-atrc__title { color: var(--ui-atrc-strong); }
.ui-atrc__step[data-state="pending"] .ui-atrc__title { color: var(--ui-atrc-muted); }
.ui-atrc__step[data-state="declined"] .ui-atrc__title { color: var(--ui-atrc-faint); text-decoration: line-through; text-decoration-color: currentColor; }

.ui-atrc__end {
  position: relative;
  display: inline-flex;
  align-items: center;
  justify-content: flex-end;
  gap: 8px;
  flex: none;
  max-width: 40%;
  min-width: 0;
  overflow: hidden;
  white-space: nowrap;
  unicode-bidi: isolate;
}
.ui-atrc__end:empty { display: none; }
.ui-atrc__time { flex: none; color: var(--ui-atrc-faint); font-size: 13px; font-variant-numeric: tabular-nums; direction: ltr; unicode-bidi: isolate; }
.ui-atrc__step[data-state="running"] .ui-atrc__time { color: var(--ui-atrc-muted); }
.ui-atrc__failed { color: var(--ui-atrc-red); font-size: 13px; font-weight: 500; }
.ui-atrc__status {
  position: relative;
  min-width: 0;
  overflow: hidden;
  color: var(--ui-atrc-accent);
  font-size: 13px;
  font-weight: 500;
  text-overflow: ellipsis;
  animation: ui-atrc-in 320ms var(--ui-atrc-ease) both;
}
/* A soft light sweeping over the status */
.ui-atrc__status::after {
  content: attr(data-text);
  content: attr(data-text) / "";
  position: absolute;
  inset: 0;
  color: transparent;
  background: linear-gradient(90deg, transparent 35%, var(--ui-atrc-shine) 50%, transparent 65%) 100% 0 / 300% 100% no-repeat;
  -webkit-background-clip: text;
  background-clip: text;
  animation: ui-atrc-sweep 1.9s linear infinite;
  pointer-events: none;
}
.ui-atrc__badge {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  flex: none;
  height: 22px;
  padding: 0 7px;
  border-radius: 6px;
  background: var(--ui-atrc-orange-bg);
  color: var(--ui-atrc-orange-ink);
  font-size: 13px;
  font-weight: 500;
  line-height: 1;
  white-space: nowrap;
}
.ui-atrc__needs { position: relative; z-index: 1; margin-inline-start: 8px; padding-inline-end: 5px; box-shadow: inset 0 0 0 1px transparent; transition: box-shadow 160ms ease, background-color 160ms ease; animation: ui-atrc-in 320ms var(--ui-atrc-ease) both; }
.ui-atrc__needs:hover, .ui-atrc__needs[aria-expanded="true"] { box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--ui-atrc-orange) 45%, transparent); }
.ui-atrc__needs svg { width: 12px; height: 12px; fill: none; stroke: currentColor; stroke-width: 1.5; stroke-linecap: round; stroke-linejoin: round; transition: transform 300ms var(--ui-atrc-ease); }
.ui-atrc__needs[aria-expanded="true"] svg { transform: rotate(180deg); }

/* Folds: sub-steps and the answer panel grow from 0fr to 1fr */
.ui-atrc__subs, .ui-atrc__fold { display: grid; grid-template-rows: 0fr; transition: grid-template-rows 420ms var(--ui-atrc-ease); }
.ui-atrc__subs[data-open], .ui-atrc__fold[data-open] { grid-template-rows: 1fr; }
.ui-atrc__clip, .ui-atrc__fold-clip { min-height: 0; overflow: hidden; }
.ui-atrc__sublist { padding: 2px 0 3px; transition: opacity 260ms ease; }
.ui-atrc__subs:not([data-open]) .ui-atrc__sublist { opacity: 0; }

.ui-atrc__sub { display: flex; align-items: center; min-width: 0; height: var(--ui-atrc-sub); padding-inline-start: 18px; }
.ui-atrc__dot { position: relative; flex: none; width: 6px; height: 6px; margin-inline-start: 0; border-radius: 50%; background: var(--ui-atrc-faint); transition: background-color 240ms ease; }
.ui-atrc__sub[data-state="pending"] .ui-atrc__dot { background: var(--ui-atrc-card); box-shadow: inset 0 0 0 1.25px var(--ui-atrc-line); }
.ui-atrc__sub[data-state="running"] .ui-atrc__dot { background: var(--ui-atrc-accent); }
/* The dot rings as the light arrives */
.ui-atrc__sub[data-state="running"] .ui-atrc__dot::after {
  content: "";
  position: absolute;
  inset: -3.5px;
  border-radius: 50%;
  box-shadow: 0 0 0 1.5px var(--ui-atrc-accent);
  opacity: 0;
  animation: ui-atrc-ring var(--ui-atrc-loop) linear infinite;
}
.ui-atrc__dot--more { background: transparent; }
.ui-atrc__sub-title {
  flex: 1;
  min-width: 0;
  margin-inline-start: 11px;
  overflow: hidden;
  color: var(--ui-atrc-muted);
  font-size: 13px;
  line-height: 20px;
  white-space: nowrap;
  text-overflow: ellipsis;
  transition: color 240ms ease;
}
.ui-atrc__sub[data-state="running"] .ui-atrc__sub-title { color: var(--ui-atrc-ink); }
.ui-atrc__sub[data-state="pending"] .ui-atrc__sub-title { color: var(--ui-atrc-faint); }
.ui-atrc__sub:not([data-state]) .ui-atrc__sub-title { color: var(--ui-atrc-muted); }
.ui-atrc__detail {
  display: flex;
  flex: none;
  max-width: 40%;
  margin-inline-start: 10px;
  overflow: hidden;
  color: var(--ui-atrc-faint);
  font-size: 12px;
  font-variant-numeric: tabular-nums;
}
/* Long details keep their end: "src/…Wrapper.tsx:1284" */
.ui-atrc__detail-in { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; direction: rtl; }
.ui-atrc__detail bdi { direction: ltr; unicode-bidi: isolate; }
.ui-atrc__more-btn {
  margin-inline-start: 6px;
  padding: 0 5px;
  border-radius: 5px;
  color: var(--ui-atrc-muted);
  font-size: 12.5px;
  line-height: 20px;
  transition: color 140ms ease, background-color 140ms ease;
}
.ui-atrc__more-btn:hover { background: var(--ui-atrc-hover); color: var(--ui-atrc-ink); }

/* The answer panel under "Needs you" */
.ui-atrc__ask { display: grid; gap: 10px; padding: 2px 0 8px; padding-inline-start: 32px; }
.ui-atrc__ask-text { color: var(--ui-atrc-text); font-size: 13px; line-height: 19px; overflow-wrap: anywhere; }
.ui-atrc__ask-buttons { display: flex; justify-content: flex-end; gap: 6px; }
.ui-atrc__btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  height: 28px;
  padding: 0 10px;
  border-radius: 6px;
  background: var(--ui-atrc-card);
  box-shadow: var(--ui-atrc-shadow);
  color: var(--ui-atrc-strong);
  font-size: 13.5px;
  font-weight: 500;
  white-space: nowrap;
  transition: background-color 140ms ease, transform 160ms var(--ui-atrc-ease);
}
.ui-atrc__btn:hover { box-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.14), 0 1px 3px rgba(0, 0, 0, 0.08); }
.ui-atrc__btn:active { transform: scale(0.97); }
:where(.ui-atrc) .ui-atrc__btn--primary { background: var(--ui-atrc-solid, rgba(0, 0, 0, 0.88)); box-shadow: none; color: var(--ui-atrc-on-solid, #fcfcfc); }
.ui-atrc__btn--primary:hover { background: var(--ui-atrc-solid-hover, rgba(0, 0, 0, 0.8)); box-shadow: none; }

@keyframes ui-atrc-spin { to { transform: rotate(360deg); } }
@keyframes ui-atrc-pop { from { transform: scale(0.4); opacity: 0; } 60% { transform: scale(1.12); opacity: 1; } to { transform: none; } }
@keyframes ui-atrc-draw { to { stroke-dashoffset: 0; } }
@keyframes ui-atrc-in { from { opacity: 0; transform: translateY(2px); filter: blur(2px); } }
@keyframes ui-atrc-sweep { from { background-position: 100% 0; } to { background-position: 0% 0; } }
@keyframes ui-atrc-light {
  0% { stroke-dashoffset: var(--d); animation-timing-function: cubic-bezier(0.45, 0, 0.3, 1); }
  38% { stroke-dashoffset: calc(var(--d) - var(--len, 60px)); animation-timing-function: ease-in; }
  50%, 100% { stroke-dashoffset: calc(0px - var(--len, 60px)); }
}
@keyframes ui-atrc-ring {
  0%, 36% { opacity: 0; transform: scale(0.5); }
  40% { opacity: 1; transform: scale(0.8); }
  62% { opacity: 0.7; transform: scale(1.15); }
  78%, 100% { opacity: 0; transform: scale(1.5); }
}

/* Narrow cards */
@container (max-width: 320px) {
  .ui-atrc__agent { display: none; }
  .ui-atrc__body { padding-inline: 10px; }
}
/* Touch screens: taller rows */
@media (pointer: coarse) {
  .ui-atrc { --ui-atrc-step: 40px; --ui-atrc-sub: 28px; }
  .ui-atrc__btn { height: 38px; padding: 0 16px; }
  .ui-atrc__badge { height: 28px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-atrc *, .ui-atrc *::before, .ui-atrc *::after { transition-duration: 1ms !important; animation-duration: 1ms !important; animation-delay: 0ms !important; animation-iteration-count: 1 !important; }
  .ui-atrc__light, .ui-atrc__status::after, .ui-atrc__sub .ui-atrc__dot::after { display: none; }
  .ui-atrc__marker .ui-atrc__m-check { stroke-dashoffset: 0; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-atrc {
  --ui-atrc-accent: var(--aui-blue, #4da3ff);
  --ui-atrc-wash: color-mix(in srgb, var(--ui-atrc-accent) 24%, #1c1c1e);
  --ui-atrc-card: var(--aui-surface, #1c1c1e);
  --ui-atrc-line: rgba(255, 255, 255, 0.18);
  --ui-atrc-hair: var(--aui-border, rgba(255, 255, 255, 0.1));
  --ui-atrc-strong: var(--aui-ink, #ffffff);
  --ui-atrc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-atrc-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-atrc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-atrc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.32));
  --ui-atrc-chip: rgba(255, 255, 255, 0.08);
  --ui-atrc-hover: rgba(255, 255, 255, 0.04);
  --ui-atrc-orange: #f29a4a;
  --ui-atrc-orange-ink: #f5a35a;
  --ui-atrc-orange-bg: rgba(242, 138, 46, 0.17);
  --ui-atrc-red: #ff8a7a;
  --ui-atrc-red-bg: rgba(255, 107, 95, 0.16);
  --ui-atrc-off-bg: rgba(255, 255, 255, 0.08);
  --ui-atrc-shine: rgba(255, 255, 255, 0.9);
  --ui-atrc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-atrc-solid: rgba(255, 255, 255, 0.92);
  --ui-atrc-solid-hover: #ffffff;
  --ui-atrc-on-solid: #161618;
  --ui-atrc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
`;
