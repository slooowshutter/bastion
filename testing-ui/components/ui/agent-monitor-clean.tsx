"use client";

import { useEffect, useId, useLayoutEffect, useRef, useState, type CSSProperties, type KeyboardEvent, type ReactNode } from "react";

/*
 * Agent Monitor (clean style) – one agent at work, as a card, in a single self-contained file.
 * The header names the agent with its cost so far and a state pill; the well shows the current step with a clock;
 * a time strip and the finished steps (each with the logo of its tool) tell where the time went – a click on any of
 * them opens its details. When the agent needs an OK the well shows the exact command and takes Allow or Decline
 * from the keyboard. Fold it away into a small bar with the stack of tools it has used.
 * Flat: one white card with 0.5px hairlines, the controls inside it.
 * The styles are injected below, so no extra files are needed.
 * The plain step, pause, play, cancel, retry and log icons are Hugeicons Free (MIT, © Hugeicons, hugeicons.com).
 */

export type AgentMonitorState = "idle" | "running" | "waiting" | "paused" | "finished" | "failed" | "cancelled";
export type AgentStepKind = "read" | "search" | "edit" | "run" | "think" | "web";
export type AgentStepState = "queued" | "running" | "done" | "failed";

export type AgentRunStep = {
  id: string;
  /** What the step does or did – rename it once done ("Drafting the notes" → "Drafted the notes") */
  label: string;
  /** A plain icon for steps without a logo */
  kind?: AgentStepKind;
  /** The logo of the tool the step used – GitHub, Linear, Slack, Notion… */
  icon?: ReactNode;
  state: AgentStepState;
  /** When the step started (ms) */
  since?: number;
  /** How long it took (ms), once done or failed */
  took?: number;
  /** The tool's name, for the step's info card */
  tool?: string;
  /** A sentence on what happened, for the info card */
  detail?: string;
  /** The command it ran or the place it touched, shown as code in the info card */
  output?: string;
};

export type AgentMonitorProps = {
  /** Where the run is – a small pill next to the cost */
  state?: AgentMonitorState;
  /** Who's working: a name, a role or model, and a 16px logo – without one, the name's first letter */
  agent?: { name: string; role?: string; mark?: ReactNode };
  /** Every step, oldest first */
  steps?: AgentRunStep[];
  /** Overrides what the well says while running – by default it's the running step */
  current?: { label: string; kind?: AgentStepKind; icon?: ReactNode };
  /** When the run began (ms) */
  since?: number;
  /** When the run ended (ms) */
  until?: number;
  /** Time spent paused (ms), left out of the clock */
  pausedFor?: number;
  /** USD spent so far */
  cost?: number;
  /** While waiting: a short title, the exact command, and the logo of the tool it's about to use */
  ask?: { title: string; command?: string; icon?: ReactNode };
  /** Once finished: lines added and removed, files touched, or a short note */
  outcome?: { added?: number; removed?: number; files?: number; note?: string };
  /** Once failed: what went wrong, in a few words */
  error?: string;
  /** Allow while waiting – Enter does the same while the card has the focus */
  onAllow?: () => void;
  /** Decline while waiting – Escape does the same while the card has the focus */
  onDecline?: () => void;
  onPause?: () => void;
  onResume?: () => void;
  onCancel?: () => void;
  /** Try again after a failure */
  onRetry?: () => void;
  /** Shows Log, to jump to the full trace */
  onOpenLog?: () => void;
  /** Start folded, as the small bar */
  defaultFolded?: boolean;
  className?: string;
};

const PILL: Record<AgentMonitorState, string> = {
  idle: "Idle",
  running: "Running",
  waiting: "Needs you",
  paused: "Paused",
  finished: "Finished",
  failed: "Failed",
  cancelled: "Cancelled",
};

/* Clean: the controls sit inside the card */
const FOOT_IN_CARD: boolean = true;

/* Rows shown before the list scrolls, and their height */
const ROWS = 3;
const ROW_H = 30;

export function AgentMonitor({
  state = "idle",
  agent = { name: "Agent" },
  steps = [],
  current,
  since,
  until,
  pausedFor = 0,
  cost,
  ask,
  outcome,
  error,
  onAllow,
  onDecline,
  onPause,
  onResume,
  onCancel,
  onRetry,
  onOpenLog,
  defaultFolded = false,
  className,
}: AgentMonitorProps) {
  const uid = useId();
  const [folded, setFolded] = useState(defaultFolded);
  const [info, setInfo] = useState<string | null>(null);
  const [hot, setHot] = useState<string | null>(null);
  const [edges, setEdges] = useState({ top: false, bottom: false });
  const [initial] = useState(() => new Set(steps.filter((s) => s.state === "done" || s.state === "failed").map((s) => s.id)));
  const list = useRef<HTMLUListElement>(null);
  const card = useRef<HTMLDivElement>(null);
  const rowRefs = useRef(new Map<string, HTMLButtonElement>());
  const focusNext = useRef<"fold" | "bar" | null>(null);
  const foldBtn = useRef<HTMLButtonElement>(null);
  const barBtn = useRef<HTMLButtonElement>(null);

  // The clock only moves while the agent works or waits – paused, it stands still where it stopped
  const live = state === "running" || state === "waiting";
  const now = useNow(live);

  // A step's own clock leaves out the pauses since it began
  const runningStep = steps.find((s) => s.state === "running");
  const [stepPause, setStepPause] = useState({ id: runningStep?.id, base: pausedFor });
  if (runningStep?.id !== stepPause.id) setStepPause({ id: runningStep?.id, base: pausedFor });

  const end = until ?? now;
  const runMs = since != null ? Math.max(0, end - since - pausedFor) : null;
  const durationOf = (s: AgentRunStep) =>
    s.state === "running" ? (s.since != null ? Math.max(0, end - s.since - (pausedFor - stepPause.base)) : 0) : (s.took ?? 0);

  const started = steps.filter((s) => s.state !== "queued");
  const finished = steps.filter((s) => s.state === "done" || s.state === "failed");
  const rows = [...finished].reverse();
  const total = started.reduce((t, s) => t + durationOf(s), 0);
  const now0 = current ?? (runningStep ? { label: runningStep.label, kind: runningStep.kind, icon: runningStep.icon } : undefined);
  const nowLabel = state === "waiting" ? (ask?.title ?? "Waiting for you") : state === "finished" ? "Finished" : state === "failed" ? (error ?? "Failed") : (now0?.label ?? (state === "idle" ? "No task yet" : PILL[state]));
  const name = `${agent.name}: ${PILL[state]} – ${nowLabel}`;

  /* ---------- The step list: fades at the edge that has more ---------- */
  const scrollable = rows.length > ROWS;
  useLayoutEffect(() => {
    const el = list.current;
    if (!el) return;
    const measure = () => setEdges({ top: el.scrollTop > 1, bottom: el.scrollTop + el.clientHeight < el.scrollHeight - 1 });
    measure();
    el.addEventListener("scroll", measure, { passive: true });
    return () => el.removeEventListener("scroll", measure);
  }, [rows.length, folded]);

  /* ---------- Focus handoff between the card and the folded bar ---------- */
  useLayoutEffect(() => {
    if (focusNext.current === "fold") foldBtn.current?.focus();
    if (focusNext.current === "bar") barBtn.current?.focus();
    focusNext.current = null;
  }, [folded]);

  /* ---------- Info card: a press outside closes it ---------- */
  useEffect(() => {
    if (!info) return;
    const onDown = (e: PointerEvent) => {
      const t = e.target as Node;
      if (card.current?.querySelector(".ui-amnc__info")?.contains(t) || rowRefs.current.get(info)?.contains(t)) return;
      if ((t as Element).closest?.(`[data-step="${CSS.escape(info)}"]`)) return;
      setInfo(null);
    };
    document.addEventListener("pointerdown", onDown);
    return () => document.removeEventListener("pointerdown", onDown);
  }, [info]);
  // A step that is gone takes its card with it
  if (info && !finished.some((s) => s.id === info)) setInfo(null);

  const openInfo = (id: string) => setInfo((o) => (o === id ? null : id));
  const closeInfo = () => {
    const id = info;
    setInfo(null);
    if (id) rowRefs.current.get(id)?.focus();
  };

  const point = (id: string | null, fromBar = false) => {
    setHot(id);
    if (!id || !fromBar) return;
    // A bar whose row has scrolled away brings it back into view
    const el = list.current;
    const row = rowRefs.current.get(id)?.parentElement;
    if (!el || !row) return;
    const top = row.offsetTop;
    if (top < el.scrollTop) el.scrollTo({ top, behavior: "smooth" });
    else if (top + row.offsetHeight > el.scrollTop + el.clientHeight) el.scrollTo({ top: top + row.offsetHeight - el.clientHeight, behavior: "smooth" });
  };

  const onKeyDown = (e: KeyboardEvent<HTMLElement>) => {
    if (e.key === "Escape" && info) {
      e.preventDefault();
      closeInfo();
      return;
    }
    if (state !== "waiting") return;
    const onControl = (e.target as HTMLElement).closest("button, a, input, textarea, select, [contenteditable]");
    if (e.key === "Enter" && !onControl && onAllow) {
      e.preventDefault();
      onAllow();
    } else if (e.key === "Escape" && onDecline) {
      e.preventDefault();
      onDecline();
    }
  };

  const onListKey = (e: KeyboardEvent<HTMLUListElement>) => {
    if (e.target !== e.currentTarget) return;
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault();
      e.currentTarget.scrollBy({ top: e.key === "ArrowDown" ? ROW_H : -ROW_H, behavior: "smooth" });
    }
  };

  const mark = agent.mark ?? <span className="ui-amnc__letter">{agent.name.trim().charAt(0).toUpperCase()}</span>;
  const costText = cost != null ? `$${cost < 1 ? cost.toFixed(3) : cost.toFixed(2)}` : null;
  const count = steps.length ? `${started.length}/${steps.length}` : null;
  const stripLabel = started.map((s) => `${s.label}, ${took(durationOf(s))}`).join("; ") + (state === "waiting" ? "; waiting for you" : "");

  const foot = (
    <Foot
      state={state}
      count={count}
      onAllow={onAllow}
      onDecline={onDecline}
      onPause={onPause}
      onResume={onResume}
      onCancel={onCancel}
      onRetry={onRetry}
      onOpenLog={onOpenLog}
    />
  );

  /* ---------- Folded: a small bar with the stack of tools ---------- */
  if (folded) {
    const tools: { key: string; icon: ReactNode; step: AgentRunStep }[] = [];
    for (const s of started) {
      const key = s.tool ?? s.kind ?? s.label;
      const at = tools.findIndex((t) => t.key === key);
      if (at >= 0) tools.splice(at, 1);
      tools.push({ key, icon: s.icon ?? <KindIcon kind={s.kind} />, step: s });
    }
    if (state === "waiting" && ask?.icon) tools.push({ key: "ask", icon: ask.icon, step: { id: "ask", label: ask.title, state: "running" } });
    const shown = tools.slice(-4);
    return (
      <>
        <style href="ui-agent-monitor-clean" precedence="default">
          {css}
        </style>
        <div className={["ui-amnc ui-amnc--folded", className].filter(Boolean).join(" ")} data-state={state}>
          <button
            ref={barBtn}
            type="button"
            className="ui-amnc__bar"
            aria-expanded={false}
            aria-label={`${name} – open`}
            onClick={() => {
              focusNext.current = "fold";
              setFolded(false);
            }}
          >
            <span className="ui-amnc__chip">
              <span className="ui-amnc__mark">{mark}</span>
              <span className="ui-amnc__chip-name" dir="auto">
                {agent.name}
              </span>
            </span>
            {shown.length > 0 && (
              <span className="ui-amnc__stack" aria-hidden="true">
                {shown.map((t, i) => (
                  <span key={t.key} className="ui-amnc__tool" data-current={i === shown.length - 1 || undefined}>
                    {t.icon}
                    <span className="ui-amnc__tip">
                      {t.step.label}
                      {t.step.state !== "running" && t.step.took != null ? ` · ${took(t.step.took)}` : ""}
                    </span>
                  </span>
                ))}
              </span>
            )}
            <Swap k={state === "running" || state === "paused" ? "clock" : state} className="ui-amnc__tag-slot">
              <FoldTag state={state} runMs={runMs} />
            </Swap>
          </button>
        </div>
      </>
    );
  }

  return (
    <>
      <style href="ui-agent-monitor-clean" precedence="default">
        {css}
      </style>
      <section
        className={["ui-amnc", className].filter(Boolean).join(" ")}
        data-state={state}
        aria-label={name}
        tabIndex={-1}
        onKeyDown={onKeyDown}
      >
        <div ref={card} className="ui-amnc__card">
          <header className="ui-amnc__head">
            <span className="ui-amnc__mark" aria-hidden="true">
              {mark}
            </span>
            <span className="ui-amnc__who">
              <span className="ui-amnc__name" dir="auto">
                {agent.name}
              </span>
              {agent.role && (
                <span className="ui-amnc__role" dir="auto">
                  {agent.role}
                </span>
              )}
            </span>
            {costText && (
              <span className="ui-amnc__cost" data-busy={state === "running" || undefined} data-text={costText}>
                <span aria-hidden="true">{costText}</span>
                <span className="ui-amnc__sr">{`${cost?.toFixed(3)} US dollars spent so far`}</span>
              </span>
            )}
            <Swap k={state} variant="roll" className="ui-amnc__pill-slot">
              <span className="ui-amnc__pill" data-state={state}>
                <span className="ui-amnc__pill-dot" aria-hidden="true" />
                {PILL[state]}
              </span>
            </Swap>
            <button
              ref={foldBtn}
              type="button"
              className="ui-amnc__fold"
              aria-label="Fold away"
              aria-expanded={true}
              onClick={() => {
                focusNext.current = "bar";
                setInfo(null);
                setFolded(true);
              }}
            >
              <FoldIcon />
            </button>
          </header>

          <div className="ui-amnc__well" data-kind={wellKind(state, !!now0)}>
            <Swap k={wellKey(state, runningStep?.id, now0?.label)} variant="roll" fill className="ui-amnc__well-swap">
              <Well state={state} now={now0} ask={ask} outcome={outcome} error={error} runMs={runMs} />
            </Swap>
          </div>

          <div className="ui-amnc__strip" role="img" aria-label={stripLabel || "No steps yet"} data-state={state}>
            {started.map((s) => (
              <span
                key={s.id}
                className="ui-amnc__seg"
                data-step={s.id}
                data-state={s.state}
                data-hot={hot === s.id || undefined}
                data-dim={(hot !== null && hot !== s.id) || undefined}
                data-open={info === s.id || undefined}
                style={{ flexGrow: Math.max(1, durationOf(s)) } as CSSProperties}
                onPointerEnter={() => s.state !== "running" && point(s.id, true)}
                onPointerLeave={() => point(null)}
                onClick={() => (s.state === "done" || s.state === "failed") && openInfo(s.id)}
              />
            ))}
            {state === "waiting" && <span className="ui-amnc__seg ui-amnc__seg--ask" />}
            {started.length === 0 && <span className="ui-amnc__seg ui-amnc__seg--empty" />}
          </div>

          {rows.length > 0 && (
            <div className="ui-amnc__steps" data-top={edges.top || undefined} data-bottom={edges.bottom || undefined}>
              <ul
                ref={list}
                className="ui-amnc__list"
                aria-label="Finished steps"
                tabIndex={scrollable ? 0 : undefined}
                onKeyDown={onListKey}
                style={{ maxHeight: ROWS * ROW_H }}
              >
                {rows.map((s) => (
                  <li
                    key={s.id}
                    className="ui-amnc__row"
                    data-state={s.state}
                    data-enter={!initial.has(s.id) || undefined}
                    data-hot={hot === s.id || info === s.id || undefined}
                    data-dim={(hot !== null && hot !== s.id) || undefined}
                  >
                    <button
                      ref={(el) => {
                        if (el) rowRefs.current.set(s.id, el);
                        else rowRefs.current.delete(s.id);
                      }}
                      type="button"
                      id={`${uid}-row-${s.id}`}
                      className="ui-amnc__row-btn"
                      aria-label={`${s.label} – details`}
                      aria-expanded={info === s.id}
                      aria-controls={info === s.id ? `${uid}-info` : undefined}
                      onPointerEnter={() => point(s.id)}
                      onPointerLeave={() => point(null)}
                      onFocus={() => point(s.id)}
                      onBlur={() => point(null)}
                      onClick={() => openInfo(s.id)}
                    >
                      <span className="ui-amnc__row-icon" aria-hidden="true">
                        {s.icon ?? <KindIcon kind={s.kind} />}
                      </span>
                      <span className="ui-amnc__row-label" dir="auto">
                        {s.label}
                      </span>
                      <span className="ui-amnc__row-time">{s.state === "failed" ? "Failed" : took(s.took ?? 0)}</span>
                    </button>
                  </li>
                ))}
              </ul>
            </div>
          )}

          {info && (
            <InfoCard
              key={info}
              id={`${uid}-info`}
              step={finished.find((s) => s.id === info) as AgentRunStep}
              anchorId={`${uid}-row-${info}`}
              offset={offsetOf(steps, info, since)}
              share={total ? Math.round(((finished.find((s) => s.id === info)?.took ?? 0) / total) * 100) : 0}
              onClose={closeInfo}
            />
          )}

          {FOOT_IN_CARD && foot}
        </div>
        {!FOOT_IN_CARD && foot}
      </section>
    </>
  );
}

/* ---------- Pieces ---------- */

const wellKind = (state: AgentMonitorState, hasStep: boolean) =>
  state === "waiting" ? "ask" : state === "finished" ? "done" : state === "failed" || state === "cancelled" ? state : state === "idle" || !hasStep ? "idle" : state;

const wellKey = (state: AgentMonitorState, stepId: string | undefined, label: string | undefined) =>
  state === "running" || state === "paused" ? `step:${stepId ?? label ?? ""}` : state;

function Well({
  state,
  now,
  ask,
  outcome,
  error,
  runMs,
}: {
  state: AgentMonitorState;
  now?: { label: string; kind?: AgentStepKind; icon?: ReactNode };
  ask?: AgentMonitorProps["ask"];
  outcome?: AgentMonitorProps["outcome"];
  error?: string;
  runMs: number | null;
}) {
  const time = runMs != null ? <Clock ms={runMs} className="ui-amnc__well-time" /> : null;
  if (state === "waiting") {
    return (
      <div className="ui-amnc__well-row" data-kind="ask">
        <span className="ui-amnc__well-icon" aria-hidden="true">
          {ask?.icon ?? <KindIcon kind="run" />}
        </span>
        <span className="ui-amnc__well-label" dir="auto">
          {ask?.title ?? "Waiting for you"}
        </span>
        {ask?.command && (
          <code className="ui-amnc__cmd" title={ask.command}>
            {ask.command}
          </code>
        )}
        {time}
      </div>
    );
  }
  if (state === "finished") {
    const parts: ReactNode[] = [];
    if (outcome?.added != null) parts.push(<span key="a" className="ui-amnc__plus">+{outcome.added.toLocaleString("en-US")}</span>);
    if (outcome?.removed != null) parts.push(<span key="r" className="ui-amnc__minus">−{outcome.removed.toLocaleString("en-US")}</span>);
    if (outcome?.files != null) parts.push(<span key="f">{outcome.files} {outcome.files === 1 ? "file" : "files"}</span>);
    return (
      <div className="ui-amnc__well-row" data-kind="done">
        <span className="ui-amnc__well-label">Finished{runMs != null ? ` in ${spoken(runMs, true)}` : ""}</span>
        {(parts.length > 0 || outcome?.note) && (
          <span className="ui-amnc__note" dir="auto">
            {parts.map((p, i) => (
              <span key={i}>
                {i > 0 && " "}
                {p}
              </span>
            ))}
            {parts.length > 0 && outcome?.note ? " · " : ""}
            {outcome?.note}
          </span>
        )}
      </div>
    );
  }
  if (state === "failed") {
    return (
      <div className="ui-amnc__well-row" data-kind="failed">
        <span className="ui-amnc__err-dot" aria-hidden="true" />
        <span className="ui-amnc__well-label" dir="auto">
          {error ?? "The run failed"}
        </span>
        {time}
      </div>
    );
  }
  if (state === "idle" || (!now && state !== "cancelled")) {
    return (
      <div className="ui-amnc__well-row" data-kind="idle">
        <span className="ui-amnc__well-label">No task yet</span>
      </div>
    );
  }
  if (state === "cancelled") {
    return (
      <div className="ui-amnc__well-row" data-kind="cancelled">
        <span className="ui-amnc__well-label">Cancelled</span>
        {time}
      </div>
    );
  }
  return (
    <div className="ui-amnc__well-row" data-kind={state}>
      <span className="ui-amnc__well-icon" aria-hidden="true">
        {now?.icon ?? <KindIcon kind={now?.kind} />}
      </span>
      <span className="ui-amnc__well-label" dir="auto" data-shine={state === "running" || undefined} data-text={now?.label}>
        {now?.label}
      </span>
      {time}
    </div>
  );
}

function Foot({
  state,
  count,
  onAllow,
  onDecline,
  onPause,
  onResume,
  onCancel,
  onRetry,
  onOpenLog,
}: {
  state: AgentMonitorState;
  count: string | null;
} & Pick<AgentMonitorProps, "onAllow" | "onDecline" | "onPause" | "onResume" | "onCancel" | "onRetry" | "onOpenLog">) {
  let controls: ReactNode = null;
  let key = "none";
  if (state === "waiting" && (onAllow || onDecline)) {
    key = "ask";
    controls = (
      <>
        {onDecline && (
          <button type="button" className="ui-amnc__btn" onClick={onDecline}>
            Decline
            <kbd className="ui-amnc__kbd">Esc</kbd>
          </button>
        )}
        {onAllow && (
          <button type="button" className="ui-amnc__btn ui-amnc__btn--primary" onClick={onAllow}>
            Allow
            <kbd className="ui-amnc__kbd" aria-label="Enter">
              ↵
            </kbd>
          </button>
        )}
      </>
    );
  } else if ((state === "running" || state === "paused") && (onPause || onResume || onCancel)) {
    key = state;
    controls = (
      <>
        {state === "running" && onPause && (
          <button type="button" className="ui-amnc__btn" onClick={onPause}>
            <PauseIcon />
            Pause
          </button>
        )}
        {state === "paused" && onResume && (
          <button type="button" className="ui-amnc__btn" onClick={onResume}>
            <PlayIcon />
            Resume
          </button>
        )}
        {onCancel && (
          <button type="button" className="ui-amnc__btn" onClick={onCancel}>
            <CancelIcon />
            Cancel
          </button>
        )}
      </>
    );
  } else if ((state === "failed" || state === "cancelled") && onRetry) {
    key = "retry";
    controls = (
      <button type="button" className="ui-amnc__btn ui-amnc__btn--primary" onClick={onRetry}>
        <RetryIcon />
        Try again
      </button>
    );
  }
  return (
    <div className="ui-amnc__foot">
      <Swap k={key} className="ui-amnc__controls">
        <span className="ui-amnc__controls-row">{controls}</span>
      </Swap>
      <span className="ui-amnc__meta">
        {count && <span className="ui-amnc__count">{count}</span>}
        {onOpenLog && (
          <button type="button" className="ui-amnc__log" onClick={onOpenLog}>
            Log
            <LogIcon />
          </button>
        )}
      </span>
    </div>
  );
}

function FoldTag({ state, runMs }: { state: AgentMonitorState; runMs: number | null }) {
  if (state === "waiting")
    return (
      <span className="ui-amnc__tag" data-tone="amber">
        <AlertIcon />
        Needs you
      </span>
    );
  if (state === "finished")
    return (
      <span className="ui-amnc__tag" data-tone="green" aria-label="Finished">
        <TickIcon />
      </span>
    );
  if (state === "failed")
    return (
      <span className="ui-amnc__tag" data-tone="red">
        Failed
      </span>
    );
  if (state === "idle" || runMs == null) return <span className="ui-amnc__tag">{PILL[state]}</span>;
  return <Clock ms={runMs} className="ui-amnc__fold-clock" shine={state === "running"} />;
}

function InfoCard({
  id,
  step,
  anchorId,
  offset,
  share,
  onClose,
}: {
  id: string;
  step: AgentRunStep;
  anchorId: string;
  offset: number | null;
  share: number;
  onClose: () => void;
}) {
  const close = useRef<HTMLButtonElement>(null);
  const box = useRef<HTMLDivElement>(null);
  // Sits right under its row – measured once it's on screen, then the focus moves to its close button
  useLayoutEffect(() => {
    const el = box.current;
    const a = document.getElementById(anchorId);
    const c = el?.offsetParent;
    if (!a || !c || !el) return;
    el.style.top = `${a.getBoundingClientRect().bottom - c.getBoundingClientRect().top + 4}px`;
    el.style.visibility = "visible";
    close.current?.focus({ preventScroll: true });
  }, [anchorId]);
  return (
    <div ref={box} id={id} className="ui-amnc__info" role="dialog" aria-labelledby={`${id}-t`} style={{ visibility: "hidden" }}>
      <div className="ui-amnc__info-head">
        <span className="ui-amnc__info-icon" aria-hidden="true">
          {step.icon ?? <KindIcon kind={step.kind} />}
        </span>
        <span className="ui-amnc__info-title">
          <span id={`${id}-t`} className="ui-amnc__info-name" dir="auto">
            {step.label}
          </span>
          {step.tool && <span className="ui-amnc__info-tool">{step.tool}</span>}
        </span>
        <button ref={close} type="button" className="ui-amnc__info-close" aria-label="Close details" onClick={onClose}>
          <CancelIcon />
        </button>
      </div>
      <dl className="ui-amnc__facts">
        <div>
          <dt>Started</dt>
          <dd>{offset != null ? `+${clock(offset)}` : "–"}</dd>
        </div>
        <div>
          <dt>Took</dt>
          <dd>{took(step.took ?? 0)}</dd>
        </div>
        <div>
          <dt>Share</dt>
          <dd>{share}%</dd>
        </div>
        <div>
          <dt>State</dt>
          <dd data-failed={step.state === "failed" || undefined}>{step.state === "failed" ? "Failed" : "Done"}</dd>
        </div>
      </dl>
      {step.detail && (
        <p className="ui-amnc__info-detail" dir="auto">
          {step.detail}
        </p>
      )}
      {step.output && <code className="ui-amnc__info-out">{step.output}</code>}
    </div>
  );
}

/** A soft swap: the old content fades and shrinks away while the new one comes in, and the room eases to the new width */
function Swap({ k, children, className, variant = "fade", fill }: { k: string; children: ReactNode; className?: string; variant?: "fade" | "roll"; fill?: boolean }) {
  const [cur, setCur] = useState<{ k: string; node: ReactNode }>({ k, node: children });
  const [out, setOut] = useState<{ k: string; node: ReactNode } | null>(null);
  if (k !== cur.k) {
    setOut(cur);
    setCur({ k, node: children });
  }
  useEffect(() => {
    if (!out) return;
    const t = window.setTimeout(() => setOut(null), 320);
    return () => window.clearTimeout(t);
  }, [out]);

  const inner = useRef<HTMLSpanElement>(null);
  const [w, setW] = useState<number | null>(null);
  useLayoutEffect(() => {
    const el = inner.current;
    if (fill || !el) return;
    const ro = new ResizeObserver(() => setW(el.offsetWidth));
    ro.observe(el);
    return () => ro.disconnect();
  }, [k, fill]);

  return (
    <span className={["ui-amnc__swap", className].filter(Boolean).join(" ")} data-variant={variant} data-fill={fill || undefined} style={!fill && w != null ? { width: w } : undefined}>
      {out && (
        <span key={`out-${out.k}`} className="ui-amnc__swap-out" aria-hidden="true" inert>
          {out.node}
        </span>
      )}
      <span key={`in-${cur.k}`} ref={inner} className="ui-amnc__swap-in">
        {children}
      </span>
    </span>
  );
}

function Clock({ ms, className, shine }: { ms: number; className?: string; shine?: boolean }) {
  const text = clock(ms);
  return (
    <span className={className} data-shine={shine || undefined} data-text={text}>
      <span aria-hidden="true">{text}</span>
      <span className="ui-amnc__sr">{spoken(ms)}</span>
    </span>
  );
}

/* ---------- Helpers ---------- */

/** Ticks while on – ten times a second, so the running bar grows smoothly */
function useNow(on: boolean) {
  const [t, setT] = useState(() => Date.now());
  useEffect(() => {
    if (!on) return;
    const id = window.setInterval(() => setT(Date.now()), 100);
    return () => window.clearInterval(id);
  }, [on]);
  return t;
}

/** 0:06, 1:04, 1:02:03 */
function clock(ms: number) {
  const s = Math.max(0, Math.floor(ms / 1000));
  const h = Math.floor(s / 3600);
  const m = Math.floor(s / 60) % 60;
  const ss = String(s % 60).padStart(2, "0");
  return h ? `${h}:${String(m).padStart(2, "0")}:${ss}` : `${m}:${ss}`;
}

/** 1.7s, 41s, 2m 05s */
function took(ms: number) {
  if (ms < 10_000) return `${(Math.max(0, ms) / 1000).toFixed(1)}s`;
  if (ms < 60_000) return `${Math.round(ms / 1000)}s`;
  const s = Math.round(ms / 1000);
  return `${Math.floor(s / 60)}m ${String(s % 60).padStart(2, "0")}s`;
}

/** "6 seconds", "1 minute 5 seconds" – or short: 19s, 1m 05s */
function spoken(ms: number, short = false) {
  const s = Math.max(0, Math.round(ms / 1000));
  const m = Math.floor(s / 60);
  if (short) return m ? `${m}m ${String(s % 60).padStart(2, "0")}s` : `${s}s`;
  const sec = `${s % 60} ${s % 60 === 1 ? "second" : "seconds"}`;
  return m ? `${m} ${m === 1 ? "minute" : "minutes"} ${sec}` : sec;
}

/** When a step started, counted from the start of the run */
function offsetOf(steps: AgentRunStep[], id: string, since?: number) {
  const step = steps.find((s) => s.id === id);
  if (!step) return null;
  if (step.since != null && since != null) return Math.max(0, step.since - since);
  let t = 0;
  for (const s of steps) {
    if (s.id === id) return t;
    t += s.took ?? 0;
  }
  return null;
}

/* ---------- Icons ---------- */

const PATHS: Record<AgentStepKind, string[]> = {
  // File01, Search01, PencilEdit02, CommandLine, Bulb, Globe02 – Hugeicons Free (MIT, © Hugeicons, hugeicons.com)
  read: ["M8 7L16 7", "M8 11L12 11", "M13 21.5V21C13 18.1716 13 16.7574 13.8787 15.8787C14.7574 15 16.1716 15 19 15H19.5M20 13.3431V10C20 6.22876 20 4.34315 18.8284 3.17157C17.6569 2 15.7712 2 12 2C8.22877 2 6.34315 2 5.17157 3.17157C4 4.34314 4 6.22876 4 10L4 14.5442C4 17.7892 4 19.4117 4.88607 20.5107C5.06508 20.7327 5.26731 20.9349 5.48933 21.1139C6.58831 22 8.21082 22 11.4558 22C12.1614 22 12.5141 22 12.8372 21.886C12.9044 21.8623 12.9702 21.835 13.0345 21.8043C13.3436 21.6564 13.593 21.407 14.0919 20.9081L18.8284 16.1716C19.4065 15.5935 19.6955 15.3045 19.8478 14.9369C20 14.5694 20 14.1606 20 13.3431Z"],
  search: ["M17 17L21 21", "M19 11C19 6.58172 15.4183 3 11 3C6.58172 3 3 6.58172 3 11C3 15.4183 6.58172 19 11 19C15.4183 19 19 15.4183 19 11Z"],
  edit: ["M16.4249 4.60509L17.4149 3.6151C18.2351 2.79497 19.5648 2.79497 20.3849 3.6151C21.205 4.43524 21.205 5.76493 20.3849 6.58507L19.3949 7.57506M16.4249 4.60509L9.76558 11.2644C9.25807 11.772 8.89804 12.4078 8.72397 13.1041L8 16L10.8959 15.276C11.5922 15.102 12.228 14.7419 12.7356 14.2344L19.3949 7.57506M16.4249 4.60509L19.3949 7.57506", "M18.9999 13.5C18.9999 16.7875 18.9999 18.4312 18.092 19.5376C17.9258 19.7401 17.7401 19.9258 17.5375 20.092C16.4312 21 14.7874 21 11.4999 21H11C7.22876 21 5.34316 21 4.17159 19.8284C3.00003 18.6569 3 16.7712 3 13V12.5C3 9.21252 3 7.56879 3.90794 6.46244C4.07417 6.2599 4.2599 6.07417 4.46244 5.90794C5.56879 5 7.21252 5 10.5 5"],
  run: ["M14 4H10C6.22876 4 4.34315 4 3.17157 5.17157C2 6.34315 2 8.22876 2 12C2 15.7712 2 17.6569 3.17157 18.8284C4.34315 20 6.22876 20 10 20H14C17.7712 20 19.6569 20 20.8284 18.8284C22 17.6569 22 15.7712 22 12C22 8.22876 22 6.34315 20.8284 5.17157C19.6569 4 17.7712 4 14 4Z", "M7 9L8.83981 10.5858C9.61327 11.2525 10 11.5858 10 12C10 12.4142 9.61327 12.7475 8.83981 13.4142L7 15", "M13 16H17"],
  think: ["M17.2916 16C18.9525 14.5341 20 12.3894 20 10C20 5.58173 16.4182 2 12 2C7.58173 2 4 5.58173 4 10C4 12.3894 5.04751 14.5341 6.70836 16", "M12 11V16", "M8.5 19H15.5", "M10 22H14"],
  web: ["M22 12C22 17.5228 17.5228 22 12 22C6.47715 22 2 17.5228 2 12C2 6.47715 6.47715 2 12 2C17.5228 2 22 6.47715 22 12Z", "M8 12C8 18 12 22 12 22C12 22 16 18 16 12C16 6 12 2 12 2C12 2 8 6 8 12Z", "M21 15H3", "M21 9H3"],
};

function KindIcon({ kind = "think" }: { kind?: AgentStepKind }) {
  return (
    <svg className="ui-amnc__kind" viewBox="0 0 24 24" aria-hidden="true">
      {PATHS[kind].map((d) => (
        <path key={d} d={d} />
      ))}
    </svg>
  );
}

const Stroke = ({ d, className = "ui-amnc__ico" }: { d: string[]; className?: string }) => (
  <svg className={className} viewBox="0 0 24 24" aria-hidden="true">
    {d.map((p) => (
      <path key={p} d={p} />
    ))}
  </svg>
);

// Pause, Play, Cancel01, ArrowReloadHorizontal, ArrowUpRight01, Alert02, Tick02 – Hugeicons Free (MIT, © Hugeicons, hugeicons.com)
const PauseIcon = () => <Stroke d={["M7 5v14", "M17 5v14"]} className="ui-amnc__ico ui-amnc__ico--tiny" />;
const PlayIcon = () => (
  <Stroke d={["M18.8906 12.846C18.5371 14.189 16.8667 15.138 13.5257 17.0361C10.296 18.8709 8.6812 19.7884 7.37983 19.4196C6.8418 19.2671 6.35159 18.9776 5.95624 18.5787C5 17.6139 5 15.7426 5 12C5 8.2574 5 6.3861 5.95624 5.42132C6.35159 5.02245 6.8418 4.73288 7.37983 4.58042C8.6812 4.21165 10.296 5.12907 13.5257 6.96393C16.8667 8.86197 18.5371 9.811 18.8906 11.154C19.0365 11.7084 19.0365 12.2916 18.8906 12.846Z"]} className="ui-amnc__ico ui-amnc__ico--tiny" />
);
const CancelIcon = () => <Stroke d={["M18.9991 19L5 5.00098", "M19 5L5.00092 18.999"]} className="ui-amnc__ico ui-amnc__ico--tiny" />;
const RetryIcon = () => <Stroke d={["M20.5 5.5H9.5C5.78672 5.5 3 8.18503 3 12", "M3.5 18.5H14.5C18.2133 18.5 21 15.815 21 12", "M18.5 3C18.5 3 21 4.84122 21 5.50002C21 6.15882 18.5 8 18.5 8", "M5.49998 16C5.49998 16 3.00001 17.8412 3 18.5C2.99999 19.1588 5.5 21 5.5 21"]} />;
const LogIcon = () => <Stroke d={["M9 6.65032C9 6.65032 15.9383 6.10759 16.9154 7.08463C17.8924 8.06167 17.3496 15 17.3496 15M16.5 7.5L6.5 17.5"]} className="ui-amnc__ico ui-amnc__ico--tiny" />;
const AlertIcon = () => <Stroke d={["M13.9248 21H10.0752C5.44476 21 3.12955 21 2.27636 19.4939C1.42317 17.9879 2.60736 15.9914 4.97574 11.9985L6.90057 8.75333C9.17559 4.91778 10.3131 3 12 3C13.6869 3 14.8244 4.91777 17.0994 8.75332L19.0243 11.9985C21.3926 15.9914 22.5768 17.9879 21.7236 19.4939C20.8704 21 18.5552 21 13.9248 21Z", "M12 9V13", "M12 16.75h.01"]} />;
const TickIcon = () => <Stroke d={["M5 14L8.5 17.5L19 6.5"]} />;
const FoldIcon = () => <Stroke d={["M8 4.5 12 8.5l4-4", "M8 19.5l4-4 4 4"]} className="ui-amnc__ico ui-amnc__ico--fold" />;

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-amnc */
.ui-amnc {
  --ui-amnc-card: var(--aui-surface, #ffffff);
  --ui-amnc-tile: var(--aui-surface, #ffffff);
  --ui-amnc-well: var(--aui-subtle, rgba(0, 0, 0, 0.035));
  --ui-amnc-strong: var(--aui-ink, #000000);
  --ui-amnc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-amnc-text: rgba(0, 0, 0, 0.64);
  --ui-amnc-muted: var(--aui-muted, rgba(0, 0, 0, 0.47));
  --ui-amnc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.32));
  --ui-amnc-line: var(--aui-border, rgba(0, 0, 0, 0.07));
  --ui-amnc-ring: rgba(0, 0, 0, 0.08);
  --ui-amnc-hover: rgba(0, 0, 0, 0.035);
  --ui-amnc-chip: rgba(0, 0, 0, 0.045);
  --ui-amnc-seg: rgba(0, 0, 0, 0.08);
  --ui-amnc-seg-hot: rgba(0, 0, 0, 0.3);
  --ui-amnc-blue: #1f7fe5;
  --ui-amnc-blue-ink: #1f6fd8;
  --ui-amnc-blue-bg: color-mix(in srgb, var(--aui-blue, #2f8cf0) 12%, transparent);
  --ui-amnc-run-from: #d4e5fb;
  --ui-amnc-run-to: #a3c6f6;
  --ui-amnc-amber: #b86200;
  --ui-amnc-amber-dot: #e8900c;
  --ui-amnc-amber-bg: color-mix(in srgb, var(--aui-amber, #f5a524) 16%, transparent);
  --ui-amnc-amber-well: color-mix(in srgb, var(--aui-amber, #f5a524) 10%, transparent);
  --ui-amnc-amber-seg: #e2a764;
  --ui-amnc-green: #1e8a4f;
  --ui-amnc-green-bg: color-mix(in srgb, var(--aui-green, #34c26f) 13%, transparent);
  --ui-amnc-green-seg: color-mix(in srgb, var(--aui-green, #34c26f) 22%, transparent);
  --ui-amnc-red: #e0402b;
  --ui-amnc-red-bg: color-mix(in srgb, var(--aui-red, #f04438) 10%, transparent);
  --ui-amnc-gray-bg: rgba(0, 0, 0, 0.05);
  --ui-amnc-shine: rgba(255, 255, 255, 0.9);
  --ui-amnc-solid: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-amnc-on-solid: var(--aui-on-primary, #fcfcfc);
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-amnc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-amnc-shadow-lift: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 2px 4px -1px rgba(0, 0, 0, 0.06), 0 8px 24px -6px rgba(0, 0, 0, 0.12);
  --ui-amnc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-amnc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  --ui-amnc-mono: var(--aui-font-mono, ui-monospace, "SF Mono", Menlo, monospace);
  position: relative;
  box-sizing: border-box;
  container-type: inline-size;
  width: 100%;
  max-width: 372px;
  min-width: 0;
  color: var(--ui-amnc-ink);
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  text-align: left;
  -webkit-font-smoothing: antialiased;
}
.ui-amnc:focus { outline: none; }
.ui-amnc:focus-visible { outline: 2px solid var(--ui-amnc-focus); outline-offset: 2px; }
.ui-amnc *, .ui-amnc *::before, .ui-amnc *::after { box-sizing: border-box; }
:where(.ui-amnc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; text-align: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-amnc) :is(p, ul, dl, dd) { margin: 0; padding: 0; }
:where(.ui-amnc) svg { display: block; flex: none; }
.ui-amnc button:focus-visible, .ui-amnc__list:focus-visible { outline: 2px solid var(--ui-amnc-focus); outline-offset: 2px; }
.ui-amnc__sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }

/* ---------- Card ---------- */
.ui-amnc__card {
  position: relative;
  padding: 14px 14px 10px;
  border-radius: var(--aui-radius-lg, 12px);
  background: var(--ui-amnc-card);
  box-shadow: var(--aui-shadow-card, var(--ui-amnc-shadow));
}

.ui-amnc__head { display: flex; align-items: center; gap: 8px; min-width: 0; }
.ui-amnc__head > .ui-amnc__mark {
  display: grid;
  place-items: center;
  flex: none;
  width: 28px;
  height: 28px;
  border-radius: 7px;
  background: var(--ui-amnc-tile);
  box-shadow: var(--ui-amnc-shadow);
}
.ui-amnc__mark {
  display: grid;
  place-items: center;
  flex: none;
  width: 30px;
  height: 30px;
  border-radius: 8px;
  background: var(--ui-amnc-tile);
  box-shadow: 0 0 0 1px var(--ui-amnc-ring), 0 1px 2px rgba(0, 0, 0, 0.05);
}
.ui-amnc__mark > svg, .ui-amnc__mark > img { width: 16px; height: 16px; }
.ui-amnc__letter { color: var(--ui-amnc-text); font-size: 13px; font-weight: 600; }
.ui-amnc__who { display: grid; flex: 1; min-width: 0; }
.ui-amnc__name { overflow: hidden; color: var(--ui-amnc-strong); font-size: 14px; font-weight: 500; line-height: 18px; text-overflow: ellipsis; white-space: nowrap; }
.ui-amnc__role { overflow: hidden; color: var(--ui-amnc-muted); font-size: 12px; line-height: 16px; text-overflow: ellipsis; white-space: nowrap; }
.ui-amnc__cost { position: relative; flex: none; font-size: 13px; font-weight: 500; font-variant-numeric: tabular-nums; }

.ui-amnc__pill-slot { flex: none; justify-items: end; }
.ui-amnc__pill {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 22px;
  padding: 0 7px;
  border-radius: calc(var(--aui-radius-sm, 5px) + 0px);
  background: var(--ui-amnc-gray-bg);
  color: var(--ui-amnc-text);
  font-size: 12px;
  font-weight: 500;
  white-space: nowrap;
}
.ui-amnc__pill-dot { width: 6px; height: 6px; border-radius: 1.5px; background: currentColor; }
.ui-amnc__pill[data-state="running"] { background: var(--ui-amnc-blue-bg); color: var(--ui-amnc-blue); }
.ui-amnc__pill[data-state="waiting"] { background: var(--ui-amnc-amber-bg); color: var(--ui-amnc-amber); }
.ui-amnc__pill[data-state="waiting"] .ui-amnc__pill-dot { background: var(--ui-amnc-amber-dot); }
.ui-amnc__pill[data-state="finished"] { background: var(--ui-amnc-green-bg); color: var(--ui-amnc-green); }
.ui-amnc__pill[data-state="failed"] { background: var(--ui-amnc-red-bg); color: var(--ui-amnc-red); }
.ui-amnc__pill[data-state="running"] .ui-amnc__pill-dot { animation: ui-amnc-blink 1.6s ease-in-out infinite; }

.ui-amnc__fold {
  display: grid;
  place-items: center;
  flex: none;
  width: 24px;
  height: 24px;
  margin-right: -4px;
  border-radius: 6px;
  color: var(--ui-amnc-muted);
  transition: background-color 160ms ease, color 160ms ease;
}
.ui-amnc__fold:hover { background: var(--ui-amnc-hover); color: var(--ui-amnc-ink); }
.ui-amnc__ico { width: 14px; height: 14px; fill: none; stroke: currentColor; stroke-width: 1.6; stroke-linecap: round; stroke-linejoin: round; }
.ui-amnc__ico--tiny { width: 11px; height: 11px; stroke-width: 2; }
.ui-amnc__ico--fold { width: 13px; height: 13px; stroke-width: 1.7; }

/* ---------- Well: the current step, the ask, or how it ended ---------- */
.ui-amnc__well {
  position: relative;
  display: grid;
  min-width: 0;
  height: 36px;
  margin-top: 12px;
  overflow: hidden;
  border-radius: 8px;
  background: var(--ui-amnc-well);
  transition: background-color 300ms ease;
}
.ui-amnc__well[data-kind="ask"] { background: var(--ui-amnc-amber-well); }
.ui-amnc__swap.ui-amnc__well-swap { margin: 0; padding: 0; overflow: visible; }
.ui-amnc__well-row { display: flex; align-items: center; gap: 10px; min-width: 0; height: 36px; padding: 0 10px 0 6px; }
.ui-amnc__well-row:is([data-kind="done"], [data-kind="idle"], [data-kind="cancelled"]) { padding-left: 10px; }
.ui-amnc__well-row[data-kind="failed"] { padding-left: 12px; }
.ui-amnc__well-row[data-kind="ask"] .ui-amnc__well-label { flex: none; max-width: 55%; }
.ui-amnc__well-icon {
  display: grid;
  place-items: center;
  flex: none;
  width: 24px;
  height: 24px;
  border-radius: 6px;
  background: var(--ui-amnc-tile);
  box-shadow: var(--ui-amnc-shadow);
  color: var(--ui-amnc-text);
}
.ui-amnc__well-icon > svg, .ui-amnc__well-icon > img { width: 13px; height: 13px; }
.ui-amnc__kind { width: 15px; height: 15px; fill: none; stroke: currentColor; stroke-width: 1.5; stroke-linecap: round; stroke-linejoin: round; }
.ui-amnc__well-label { position: relative; flex: 0 1 auto; min-width: 0; overflow: hidden; color: var(--ui-amnc-strong); font-size: 13px; font-weight: 500; text-overflow: ellipsis; white-space: nowrap; }
.ui-amnc__well-row:is([data-kind="idle"], [data-kind="cancelled"]) .ui-amnc__well-label { color: var(--ui-amnc-muted); font-weight: 400; }
.ui-amnc__well-row[data-kind="paused"] .ui-amnc__well-label { color: var(--ui-amnc-text); }
.ui-amnc__note { flex: 1; min-width: 0; overflow: hidden; color: var(--ui-amnc-muted); text-overflow: ellipsis; white-space: nowrap; }
.ui-amnc__plus { color: var(--ui-amnc-green); }
.ui-amnc__minus { color: var(--ui-amnc-red); }
.ui-amnc__cmd {
  flex: 1 1 auto;
  min-width: 40px;
  overflow: hidden;
  height: 22px;
  padding: 0 7px;
  border-radius: 5px;
  background: var(--ui-amnc-tile);
  box-shadow: var(--ui-amnc-shadow);
  color: var(--ui-amnc-ink);
  font-family: var(--ui-amnc-mono);
  font-size: 11px;
  line-height: 22px;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.ui-amnc__err-dot { flex: none; width: 7px; height: 7px; border-radius: 50%; background: var(--ui-amnc-red); }
.ui-amnc__well-time { flex: none; margin-left: auto; color: var(--ui-amnc-muted); font-size: 12.5px; font-variant-numeric: tabular-nums; }

/* A soft light sweeps over the busy label, the cost and the folded clock */
:is(.ui-amnc__well-label, .ui-amnc__cost, .ui-amnc__fold-clock)[data-shine]::after,
.ui-amnc__cost[data-busy]::after {
  content: attr(data-text);
  content: attr(data-text) / "";
  position: absolute;
  inset: 0;
  overflow: hidden;
  white-space: nowrap;
  color: transparent;
  background: linear-gradient(90deg, transparent 35%, var(--ui-amnc-shine) 50%, transparent 65%) 100% 0 / 300% 100% no-repeat;
  -webkit-background-clip: text;
  background-clip: text;
  animation: ui-amnc-sweep 2s linear infinite;
  pointer-events: none;
}

/* ---------- Time strip ---------- */
.ui-amnc__strip { display: flex; gap: 2px; height: 5px; margin: 14px 0 0; }
.ui-amnc__seg {
  position: relative;
  flex: 1 1 0;
  min-width: 5px;
  overflow: hidden;
  border-radius: 2.5px;
  background: var(--ui-amnc-seg);
  cursor: pointer;
  transition: flex-grow 140ms linear, background-color 360ms ease, opacity 200ms ease;
}
.ui-amnc__seg[data-dim] { opacity: 0.45; }
.ui-amnc__seg:is([data-hot], [data-open]) { background: var(--ui-amnc-seg-hot); }
.ui-amnc__seg[data-state="running"] {
  background: linear-gradient(90deg, var(--ui-amnc-run-from), var(--ui-amnc-run-to));
  box-shadow: 2px 0 6px -1px color-mix(in srgb, var(--ui-amnc-blue) 45%, transparent);
  cursor: default;
}
/* A sheen runs over the growing bar */
.ui-amnc__seg[data-state="running"]::after {
  content: "";
  position: absolute;
  inset: 0;
  background: linear-gradient(90deg, transparent, rgba(255, 255, 255, 0.65), transparent) -100% 0 / 50% 100% no-repeat;
  animation: ui-amnc-sheen 1.6s ease-in-out infinite;
}
.ui-amnc[data-state="paused"] .ui-amnc__seg[data-state="running"] { filter: saturate(0.3); box-shadow: none; }
.ui-amnc[data-state="paused"] .ui-amnc__seg[data-state="running"]::after { animation: none; }
.ui-amnc__seg[data-state="failed"] { background: repeating-linear-gradient(-45deg, var(--ui-amnc-red) 0 3px, color-mix(in srgb, var(--ui-amnc-red) 35%, transparent) 3px 6px); opacity: 0.75; }
.ui-amnc__seg--ask { flex: 0 0 16px; background: var(--ui-amnc-amber-seg); cursor: default; animation: ui-amnc-breathe 1.8s ease-in-out infinite; }
.ui-amnc__seg--empty { background: var(--ui-amnc-seg); opacity: 0.6; cursor: default; }
.ui-amnc__strip[data-state="finished"] .ui-amnc__seg:not([data-hot], [data-open]) { background: var(--ui-amnc-green-seg); }
.ui-amnc__seg { animation: ui-amnc-grow 420ms var(--ui-amnc-ease) backwards; transform-origin: left center; }

/* ---------- Finished steps: three rows, the rest scroll ---------- */
.ui-amnc__steps { position: relative; margin: 10px -6px 0; }
.ui-amnc__list {
  display: grid;
  list-style: none;
  overflow-y: auto;
  overscroll-behavior: contain;
  scrollbar-width: none;
  border-radius: 8px;
}
.ui-amnc__list::-webkit-scrollbar { display: none; }
.ui-amnc__steps[data-top] .ui-amnc__list { -webkit-mask-image: linear-gradient(to bottom, transparent, #000 18px); mask-image: linear-gradient(to bottom, transparent, #000 18px); }
.ui-amnc__steps[data-bottom] .ui-amnc__list { -webkit-mask-image: linear-gradient(to top, transparent, #000 18px); mask-image: linear-gradient(to top, transparent, #000 18px); }
.ui-amnc__steps[data-top][data-bottom] .ui-amnc__list { -webkit-mask-image: linear-gradient(to bottom, transparent, #000 18px, #000 calc(100% - 18px), transparent); mask-image: linear-gradient(to bottom, transparent, #000 18px, #000 calc(100% - 18px), transparent); }
.ui-amnc__row { display: grid; grid-template-rows: 1fr; list-style: none; transition: opacity 200ms ease; }
.ui-amnc__row[data-enter] { animation: ui-amnc-open 460ms var(--ui-amnc-ease) both; }
.ui-amnc__row[data-enter] .ui-amnc__row-btn { animation: ui-amnc-drop 460ms var(--ui-amnc-ease) backwards; }
.ui-amnc__row[data-dim] { opacity: 0.5; }
:where(.ui-amnc) .ui-amnc__row-btn {
  display: flex;
  align-items: center;
  gap: 10px;
  min-height: 0;
  height: 26px;
  overflow: hidden;
  padding: 0 8px;
  border-radius: 6px;
  color: var(--ui-amnc-text);
  transition: background-color 160ms ease;
}
.ui-amnc__row-btn:focus-visible { outline-offset: -2px !important; }
.ui-amnc__row[data-hot] .ui-amnc__row-btn { background: var(--ui-amnc-hover); }
.ui-amnc__row-icon {
  display: grid;
  place-items: center;
  flex: none;
  width: 16px;
  height: 16px;
  border-radius: 4px;
  background: var(--ui-amnc-tile);
  box-shadow: var(--ui-amnc-shadow);
  color: var(--ui-amnc-muted);
}
.ui-amnc__row-icon > svg, .ui-amnc__row-icon > img { width: 10px; height: 10px; }
.ui-amnc__row-icon .ui-amnc__kind { width: 10px; height: 10px; }
.ui-amnc__row-label { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ui-amnc__row-time { flex: none; color: var(--ui-amnc-muted); font-size: 12.5px; font-variant-numeric: tabular-nums; }
.ui-amnc__row[data-state="failed"] .ui-amnc__row-time { color: var(--ui-amnc-red); }

/* ---------- Info card: drops in under its row ---------- */
.ui-amnc__info {
  position: absolute;
  z-index: 5;
  left: 6px;
  right: 6px;
  padding: 10px;
  border-radius: 10px;
  background: var(--ui-amnc-card);
  box-shadow: var(--ui-amnc-shadow-lift);
  animation: ui-amnc-pop 260ms var(--ui-amnc-ease) both;
  transform-origin: top center;
}
.ui-amnc__info-head { display: flex; align-items: center; gap: 10px; }
.ui-amnc__info-icon {
  display: grid;
  place-items: center;
  flex: none;
  width: 28px;
  height: 28px;
  border-radius: 7px;
  background: var(--ui-amnc-tile);
  box-shadow: var(--ui-amnc-shadow);
  color: var(--ui-amnc-text);
}
.ui-amnc__info-icon > svg { width: 14px; height: 14px; }
.ui-amnc__info-title { display: grid; flex: 1; min-width: 0; }
.ui-amnc__info-name { overflow: hidden; color: var(--ui-amnc-strong); font-size: 13px; font-weight: 500; line-height: 18px; text-overflow: ellipsis; white-space: nowrap; }
.ui-amnc__info-tool { color: var(--ui-amnc-muted); font-size: 12px; line-height: 16px; }
:where(.ui-amnc) .ui-amnc__info-close {
  display: grid;
  place-items: center;
  flex: none;
  width: 24px;
  height: 24px;
  border-radius: 6px;
  color: var(--ui-amnc-muted);
}
.ui-amnc__info-close:hover { background: var(--ui-amnc-hover); color: var(--ui-amnc-ink); }
.ui-amnc__facts { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 4px; margin-top: 10px; }
.ui-amnc__facts > div { padding: 5px 8px; border-radius: 6px; background: var(--ui-amnc-well); }
.ui-amnc__facts dt { color: var(--ui-amnc-muted); font-size: 10px; font-weight: 500; letter-spacing: 0.05em; line-height: 16px; text-transform: uppercase; }
.ui-amnc__facts dd { overflow: hidden; font-size: 13px; font-weight: 500; font-variant-numeric: tabular-nums; text-overflow: ellipsis; white-space: nowrap; }
.ui-amnc__facts dd[data-failed] { color: var(--ui-amnc-red); }
.ui-amnc__info-detail { margin-top: 10px; padding: 0 2px; color: var(--ui-amnc-text); }
.ui-amnc__info-out {
  display: block;
  margin-top: 8px;
  padding: 7px 10px;
  overflow: hidden;
  border-radius: 8px;
  background: var(--ui-amnc-well);
  color: var(--ui-amnc-ink);
  font-family: var(--ui-amnc-mono);
  font-size: 11.5px;
  line-height: 18px;
  text-overflow: ellipsis;
  white-space: nowrap;
}

/* ---------- Foot: controls on the tray ---------- */
.ui-amnc__foot { display: flex; align-items: center; justify-content: space-between; gap: 8px; min-height: 28px; margin-top: 10px; }
.ui-amnc__controls { min-width: 0; }
.ui-amnc__controls-row { display: flex; align-items: center; gap: 4px; }
:where(.ui-amnc) .ui-amnc__btn {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 24px;
  padding: 0 9px;
  border-radius: 6px;
  background: var(--ui-amnc-chip);
  color: var(--ui-amnc-strong);
  font-size: 12.5px;
  font-weight: 500;
  white-space: nowrap;
  transition: background-color 160ms ease, transform 160ms var(--ui-amnc-ease);
}
.ui-amnc__btn .ui-amnc__ico--tiny { color: var(--ui-amnc-muted); }
.ui-amnc__btn:hover { background: rgba(0, 0, 0, 0.07); }
.ui-amnc__btn:active { transform: scale(0.97); }
:where(.ui-amnc) .ui-amnc__btn--primary {
  background: var(--ui-amnc-solid);
  color: var(--ui-amnc-on-solid);
}
.ui-amnc__btn--primary:hover { background: var(--ui-amnc-solid); opacity: 0.9; }
.ui-amnc__btn--primary .ui-amnc__ico { color: inherit; }
.ui-amnc__kbd {
  display: inline-grid;
  place-items: center;
  min-width: 18px;
  height: 16px;
  padding: 0 4px;
  border-radius: 4px;
  background: rgba(0, 0, 0, 0.05);
  color: var(--ui-amnc-muted);
  font-family: inherit;
  font-size: 11px;
  font-weight: 500;
}
.ui-amnc__btn--primary .ui-amnc__kbd { background: rgba(255, 255, 255, 0.16); color: rgba(255, 255, 255, 0.85); }
.ui-amnc__meta { display: flex; align-items: center; gap: 12px; flex: none; }
.ui-amnc__count { color: var(--ui-amnc-faint); font-size: 12.5px; font-variant-numeric: tabular-nums; }
:where(.ui-amnc) .ui-amnc__log { display: inline-flex; align-items: center; gap: 5px; height: 24px; padding: 0 4px; border-radius: 6px; color: var(--ui-amnc-text); font-size: 12.5px; font-weight: 500; transition: color 160ms ease; }
.ui-amnc__log:hover { color: var(--ui-amnc-ink); }
.ui-amnc__log .ui-amnc__ico--tiny { width: 10px; height: 10px; }

/* ---------- Soft swaps ---------- */
.ui-amnc__swap { display: inline-grid; align-items: center; transition: width 320ms var(--ui-amnc-ease); }
.ui-amnc__swap[data-fill] { display: grid; }
.ui-amnc__swap > * { grid-area: 1 / 1; min-width: 0; }
.ui-amnc__swap:not([data-fill]) > * { width: max-content; }
.ui-amnc__swap-in { animation: ui-amnc-in 320ms var(--ui-amnc-ease) both; }
.ui-amnc__swap-out { animation: ui-amnc-out 260ms ease both; pointer-events: none; }
.ui-amnc__swap[data-variant="roll"] { box-sizing: content-box; overflow: hidden; margin: -3px; padding: 3px; }
.ui-amnc__swap[data-variant="roll"] > .ui-amnc__swap-in { animation-name: ui-amnc-roll-in; animation-duration: 420ms; }
.ui-amnc__swap[data-variant="roll"] > .ui-amnc__swap-out { animation-name: ui-amnc-roll-out; animation-duration: 320ms; }
.ui-amnc__pill-slot.ui-amnc__swap > * { justify-self: end; }

/* ---------- Folded bar ---------- */
.ui-amnc--folded { container-type: normal; width: auto; max-width: 100%; }
:where(.ui-amnc) .ui-amnc__bar {
  display: inline-flex;
  align-items: center;
  gap: 12px;
  max-width: 100%;
  padding: 4px 14px 4px 4px;
  border-radius: 10px;
  background: var(--ui-amnc-card);
  box-shadow: var(--ui-amnc-shadow);
  transition: transform 200ms var(--ui-amnc-ease);
}
.ui-amnc__bar:active { transform: scale(0.985); }
.ui-amnc__chip {
  display: inline-flex;
  align-items: center;
  gap: 10px;
  min-width: 0;
  height: 32px;
  padding: 0 4px 0 2px;
}
.ui-amnc__chip .ui-amnc__mark { width: 26px; height: 26px; }
.ui-amnc__chip-name { overflow: hidden; color: var(--ui-amnc-strong); font-size: 13.5px; font-weight: 500; text-overflow: ellipsis; white-space: nowrap; }
.ui-amnc__stack { display: flex; align-items: center; flex: none; }
.ui-amnc__tool {
  position: relative;
  display: grid;
  place-items: center;
  width: 22px;
  height: 22px;
  border-radius: 6px;
  background: var(--ui-amnc-tile);
  box-shadow: var(--ui-amnc-shadow), 0 0 0 2px var(--ui-amnc-card);
  opacity: 0.55;
  filter: grayscale(0.7);
  animation: ui-amnc-slide 420ms var(--ui-amnc-ease) backwards;
  transition: transform 220ms var(--ui-amnc-ease), opacity 200ms ease, filter 200ms ease;
}
.ui-amnc__tool + .ui-amnc__tool { margin-left: -3px; }
.ui-amnc__tool > svg, .ui-amnc__tool > img { width: 13px; height: 13px; }
.ui-amnc__tool .ui-amnc__kind { width: 13px; height: 13px; color: var(--ui-amnc-muted); }
.ui-amnc__tool[data-current] { opacity: 1; filter: none; z-index: 1; }
.ui-amnc__tool:hover { z-index: 2; opacity: 1; filter: none; transform: translateY(-3px); }
.ui-amnc__tip {
  position: absolute;
  bottom: calc(100% + 8px);
  left: 50%;
  padding: 3px 8px;
  border-radius: 7px;
  background: #1f1f22;
  color: #fff;
  font-size: 12px;
  font-weight: 500;
  white-space: nowrap;
  opacity: 0;
  transform: translate(-50%, 3px);
  pointer-events: none;
  transition: opacity 160ms ease, transform 220ms var(--ui-amnc-ease);
}
.ui-amnc__tool:hover .ui-amnc__tip { opacity: 1; transform: translate(-50%, 0); }
.ui-amnc__tag-slot { flex: none; }
.ui-amnc__tag { display: inline-flex; align-items: center; gap: 5px; height: 22px; padding: 0 7px; border-radius: 5px; color: var(--ui-amnc-muted); font-size: 13px; font-weight: 500; white-space: nowrap; }
.ui-amnc__tag[data-tone="amber"] { background: var(--ui-amnc-amber-bg); color: var(--ui-amnc-amber); }
.ui-amnc__tag[data-tone="green"] { width: 22px; padding: 0; justify-content: center; background: var(--ui-amnc-green-bg); color: var(--ui-amnc-green); }
.ui-amnc__tag[data-tone="red"] { background: var(--ui-amnc-red-bg); color: var(--ui-amnc-red); }
.ui-amnc__tag .ui-amnc__ico { width: 13px; height: 13px; }
.ui-amnc__fold-clock { position: relative; display: inline-block; color: var(--ui-amnc-text); font-size: 13px; font-weight: 500; font-variant-numeric: tabular-nums; }

@keyframes ui-amnc-in { from { opacity: 0; transform: scale(0.94); filter: blur(2px); } to { opacity: 1; transform: none; filter: none; } }
@keyframes ui-amnc-out { from { opacity: 1; transform: none; } to { opacity: 0; transform: scale(0.9); filter: blur(2px); } }
@keyframes ui-amnc-roll-in { from { opacity: 0; transform: translateY(60%); filter: blur(2px); } to { opacity: 1; transform: none; filter: none; } }
@keyframes ui-amnc-roll-out { from { opacity: 1; transform: none; } to { opacity: 0; transform: translateY(-60%); filter: blur(2px); } }
@keyframes ui-amnc-open { from { grid-template-rows: 0fr; } to { grid-template-rows: 1fr; } }
@keyframes ui-amnc-drop { from { opacity: 0; transform: translateY(-8px); } }
@keyframes ui-amnc-pop { from { opacity: 0; transform: translateY(-4px) scale(0.98); } to { opacity: 1; transform: none; } }
@keyframes ui-amnc-slide { from { opacity: 0; transform: translateX(-8px) scale(0.8); } }
@keyframes ui-amnc-grow { from { opacity: 0; transform: scaleX(0.4); } }
@keyframes ui-amnc-sweep { from { background-position: 100% 0; } to { background-position: 0% 0; } }
@keyframes ui-amnc-sheen { from { background-position: -100% 0; } to { background-position: 250% 0; } }
@keyframes ui-amnc-breathe { 0%, 100% { opacity: 1; } 50% { opacity: 0.45; } }
@keyframes ui-amnc-blink { 0%, 100% { opacity: 1; } 50% { opacity: 0.45; } }
@keyframes ui-amnc-pulse { 0%, 100% { box-shadow: 0 0 0 2px color-mix(in srgb, currentColor 22%, transparent); } 50% { box-shadow: 0 0 0 3.5px color-mix(in srgb, currentColor 12%, transparent); } }

/* Narrow containers: long steps and commands end in an ellipsis, the cost gives way first */
@container (max-width: 320px) {
  .ui-amnc__card { padding: 12px 12px 10px; }
  .ui-amnc__head { gap: 8px; }
  .ui-amnc__role { display: none; }
  .ui-amnc__cmd { display: none; }
  .ui-amnc__btn { padding: 0 10px; }
}
/* Touch screens: bigger targets */
@media (pointer: coarse) {
  :where(.ui-amnc) .ui-amnc__btn { height: 34px; padding: 0 12px; }
  :where(.ui-amnc) .ui-amnc__row-btn { height: 34px; }
  :where(.ui-amnc) .ui-amnc__fold { width: 34px; height: 34px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-amnc *, .ui-amnc *::before, .ui-amnc *::after { animation: none !important; transition-duration: 1ms !important; }
  .ui-amnc__swap-out { display: none; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-amnc {
  --ui-amnc-card: var(--aui-surface, #1c1c1e);
  --ui-amnc-tile: rgba(255, 255, 255, 0.04);
  --ui-amnc-well: var(--aui-subtle, rgba(0, 0, 0, 0.22));
  --ui-amnc-strong: var(--aui-ink, #ffffff);
  --ui-amnc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-amnc-text: rgba(255, 255, 255, 0.68);
  --ui-amnc-muted: var(--aui-muted, rgba(255, 255, 255, 0.48));
  --ui-amnc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.3));
  --ui-amnc-line: var(--aui-border, rgba(255, 255, 255, 0.08));
  --ui-amnc-ring: rgba(255, 255, 255, 0.1);
  --ui-amnc-hover: rgba(255, 255, 255, 0.05);
  --ui-amnc-chip: rgba(0, 0, 0, 0.25);
  --ui-amnc-seg: rgba(255, 255, 255, 0.12);
  --ui-amnc-seg-hot: rgba(255, 255, 255, 0.42);
  --ui-amnc-blue: #5aa8ff;
  --ui-amnc-blue-bg: rgba(59, 130, 246, 0.2);
  --ui-amnc-run-from: #2b4064;
  --ui-amnc-run-to: #9ec0f5;
  --ui-amnc-amber: #f0b45c;
  --ui-amnc-amber-dot: #f2a03c;
  --ui-amnc-amber-bg: rgba(245, 158, 11, 0.18);
  --ui-amnc-amber-well: rgba(245, 158, 11, 0.1);
  --ui-amnc-amber-seg: #c98a3f;
  --ui-amnc-green: #62d08f;
  --ui-amnc-green-bg: rgba(52, 194, 111, 0.16);
  --ui-amnc-green-seg: rgba(52, 194, 111, 0.28);
  --ui-amnc-red: #ff7b6b;
  --ui-amnc-red-bg: rgba(240, 68, 56, 0.16);
  --ui-amnc-gray-bg: rgba(255, 255, 255, 0.08);
  --ui-amnc-shine: rgba(255, 255, 255, 0.95);
  /* The primary inverts: a light chip with dark text */
  --ui-amnc-solid: var(--aui-primary, rgba(255, 255, 255, 0.92));
  --ui-amnc-on-solid: var(--aui-on-primary, #161618);
  --ui-amnc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-amnc-shadow-lift: 0 0 0 0.5px rgba(255, 255, 255, 0.12), 0 14px 32px -8px rgba(0, 0, 0, 0.7);
  --ui-amnc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
:where(.dark, [data-theme="dark"]) .ui-amnc__btn:hover { background: rgba(255, 255, 255, 0.08); }
:where(.dark, [data-theme="dark"]) .ui-amnc__btn--primary .ui-amnc__kbd { background: rgba(0, 0, 0, 0.08); color: rgba(0, 0, 0, 0.55); }
:where(.dark, [data-theme="dark"]) .ui-amnc__kbd { background: rgba(255, 255, 255, 0.08); }
:where(.dark, [data-theme="dark"]) .ui-amnc__tip { background: #f2f2f3; color: #161618; }
`;
