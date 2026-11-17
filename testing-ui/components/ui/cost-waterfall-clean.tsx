"use client";

import { useEffect, useId, useLayoutEffect, useRef, useState, type CSSProperties, type KeyboardEvent, type ReactNode } from "react";

/*
 * Cost Waterfall (Clean) – where the money and tokens of an agent run go, in a single self-contained file.
 * Every LLM call, tool call and sub-agent is a row with a bar that starts where the step before it ended, so the
 * bars step across to the run's total and the long ones show where the money went. Model, tokens in and out,
 * cost and time sit in columns on the right; a switch measures the bars by cost or by tokens. Sub-agents fold,
 * any row opens to its prompt and response, and "Most expensive" jumps to the step that cost the most.
 * Live runs: pass the whole list again as it changes – new steps slide in, running ones shimmer, the axis grows.
 * Clean style: one flat white card with 0.5px hairline shadows – title bar, totals and waterfall under hairlines.
 * The chevron and warning icons are drawn here. The styles are injected below, so no extra files are needed.
 */

export type CostStepKind = "agent" | "llm" | "tool";
export type CostStepStatus = "running" | "done" | "failed";
export type CostMode = "cost" | "tokens";

export type CostStep = {
  id: string;
  /** What the step did, e.g. "Plan the report" or "web_search" */
  name: string;
  /** Picks the bar's tint and what its details are called: Task/Result, Prompt/Response, Input/Output */
  kind: CostStepKind;
  /** Running steps shimmer, failed ones turn red with their error in the details */
  status: CostStepStatus;
  /** Muted after the name, e.g. "Opus 5.5" */
  model?: string;
  /** Muted after the name when there is no model, e.g. the tool's query */
  detail?: string;
  /** 14px mark in the tile, e.g. the provider's logo – defaults to a glyph for the kind */
  icon?: ReactNode;
  /** The step's own input tokens – sub-agents add up their children */
  tokensIn?: number;
  /** The step's own output tokens */
  tokensOut?: number;
  /** The step's own cost – sub-agents add up their children; a negative cost is a credit */
  cost?: number;
  /** In ms – how long it took or runs so far */
  duration?: number;
  /** The prompt, the task or the tool's input, shown when the row opens */
  input?: string;
  /** The response, the result or the tool's output */
  output?: string;
  /** Why it failed */
  error?: string;
  /** A sub-agent's own steps, in order */
  children?: CostStep[];
};

export type CostWaterfallProps = {
  /** The run's steps in order – sub-agents hold theirs as children */
  steps: CostStep[];
  /** What the run is about – muted next to the title */
  task?: string;
  /** Overrides the run's state in the bar – by default Live while a step runs */
  status?: CostStepStatus;
  /** What the bars measure (controlled) */
  mode?: CostMode;
  /** What the bars measure at first (uncontrolled) */
  defaultMode?: CostMode;
  /** The switch was used */
  onModeChange?: (mode: CostMode) => void;
  /** Ids of folded sub-agents (controlled) */
  collapsed?: string[];
  /** Ids of folded sub-agents at first (uncontrolled) */
  defaultCollapsed?: string[];
  /** A sub-agent was folded or opened */
  onCollapsedChange?: (collapsed: string[]) => void;
  /** The step whose details are open (controlled) */
  openId?: string | null;
  /** The step whose details are open at first (uncontrolled) */
  defaultOpenId?: string | null;
  /** Details opened (with the step) or closed */
  onOpenChange?: (id: string | null, step?: CostStep) => void;
  /** Long runs: the rows scroll past this height in px */
  maxHeight?: number;
  /** Formats every cost – dollars by default, e.g. "$0.04" */
  formatCost?: (amount: number) => string;
  /** Heading of the bar */
  title?: string;
  className?: string;
};

type Row = {
  step: CostStep;
  depth: number;
  parent: string | null;
  /** Folded away under a collapsed ancestor */
  hidden: boolean;
  posinset: number;
  setsize: number;
  cost: number;
  tin: number;
  tout: number;
  /** Where the bar starts and ends on the axis, for both measures */
  geo: Record<CostMode, { a: number; b: number }>;
};

const KIND_LABEL: Record<CostStepKind, string> = { agent: "Sub-agent", llm: "LLM call", tool: "Tool call" };
const STATUS_LABEL: Record<CostStepStatus, string> = { running: "Running", done: "Done", failed: "Failed" };
const DETAIL_LABELS: Record<CostStepKind, [string, string]> = { agent: ["Task", "Result"], llm: ["Prompt", "Response"], tool: ["Input", "Output"] };

export function CostWaterfall({
  steps,
  task,
  status: statusProp,
  mode: modeProp,
  defaultMode = "cost",
  onModeChange,
  collapsed: collapsedProp,
  defaultCollapsed = [],
  onCollapsedChange,
  openId: openProp,
  defaultOpenId = null,
  onOpenChange,
  maxHeight,
  formatCost = dollars,
  title = "Run cost",
  className,
}: CostWaterfallProps) {
  const uid = useId();
  const [modeState, setModeState] = useState<CostMode>(defaultMode);
  const mode = modeProp ?? modeState;
  const setMode = (m: CostMode) => {
    if (modeProp === undefined) setModeState(m);
    if (m !== mode) onModeChange?.(m);
  };
  const [collapsedState, setCollapsedState] = useState<string[]>(defaultCollapsed);
  const collapsed = collapsedProp ?? collapsedState;
  const setCollapsed = (next: string[]) => {
    if (collapsedProp === undefined) setCollapsedState(next);
    onCollapsedChange?.(next);
  };
  const [openState, setOpenState] = useState<string | null>(defaultOpenId);
  const openId = openProp !== undefined ? openProp : openState;

  // Totals and the waterfall's geometry for both measures – sub-agents add up their children
  const rows: Row[] = [];
  const parentOf = new Map<string, string | null>();
  const totals = { cost: 0, tin: 0, tout: 0 };
  let top: Row | null = null;
  const cursor: Record<CostMode, number> = { cost: 0, tokens: 0 };
  let lo = 0;
  let hi = 0;
  const walk = (list: CostStep[], depth: number, parent: string | null, hiddenAbove: boolean) => {
    list.forEach((s, i) => {
      const own = { cost: num(s.cost), tin: num(s.tokensIn), tout: num(s.tokensOut) };
      const row: Row = {
        step: s,
        depth,
        parent,
        hidden: hiddenAbove,
        posinset: i + 1,
        setsize: list.length,
        cost: own.cost,
        tin: own.tin,
        tout: own.tout,
        geo: { cost: { a: cursor.cost, b: cursor.cost }, tokens: { a: cursor.tokens, b: cursor.tokens } },
      };
      rows.push(row);
      parentOf.set(s.id, parent);
      cursor.cost += own.cost;
      cursor.tokens += own.tin + own.tout;
      totals.cost += own.cost;
      totals.tin += own.tin;
      totals.tout += own.tout;
      if (s.children?.length) {
        const before = { cost: row.cost, tin: row.tin, tout: row.tout, at: rows.length };
        const sums = { cost: totals.cost, tin: totals.tin, tout: totals.tout };
        walk(s.children, depth + 1, s.id, hiddenAbove || collapsed.includes(s.id));
        row.cost = before.cost + (totals.cost - sums.cost);
        row.tin = before.tin + (totals.tin - sums.tin);
        row.tout = before.tout + (totals.tout - sums.tout);
      } else if (s.kind !== "agent" && (!top || own.cost > top.cost)) {
        top = row;
      }
      row.geo.cost.b = cursor.cost;
      row.geo.tokens.b = cursor.tokens;
      lo = Math.min(lo, cursor[mode]);
      hi = Math.max(hi, cursor[mode]);
    });
  };
  walk(steps, 0, null, false);
  const topRow = top as Row | null;
  const topId = topRow && topRow.cost > 0 ? topRow.step.id : null;

  const running = rows.some((r) => r.step.status === "running");
  const state: CostStepStatus = statusProp ?? (running ? "running" : steps.some((s) => s.status === "failed") ? "failed" : "done");

  // The axis: grows to the next round value once the total outgrows it
  const axisMax = niceMax(hi, mode === "cost" ? 0.1 : 10_000);
  const axisMin = lo < 0 ? -niceMax(-lo, mode === "cost" ? 0.01 : 1000) : 0;
  const span = axisMax - axisMin || 1;
  const tickStep = niceStep(axisMax);
  const ticks: number[] = [];
  for (let t = 0; t < axisMax - tickStep * 0.1; t += tickStep) ticks.push(Number(t.toFixed(10)));
  for (let t = -tickStep; t > axisMin + tickStep * 0.1; t -= tickStep) ticks.unshift(Number(t.toFixed(10)));
  const pos = (v: number) => ((v - axisMin) / span) * 100;
  const fmtAxis = (v: number) => (mode === "cost" ? (v === 0 ? formatCost(0).replace(/\.0+$/, "") : formatCost(v)) : fmtTokens(v));

  const visible = rows.filter((r) => !r.hidden);

  // Roving focus: one row is in the tab order
  const [focusId, setFocusId] = useState<string | null>(null);
  const current = visible.find((r) => r.step.id === focusId) ?? visible[0];
  const rowRefs = useRef(new Map<string, HTMLElement>());
  const pendingFocus = useRef<string | null>(null);
  useLayoutEffect(() => {
    const id = pendingFocus.current;
    if (!id) return;
    pendingFocus.current = null;
    const el = rowRefs.current.get(id);
    el?.focus();
    el?.scrollIntoView?.({ block: "nearest" });
  });
  const focusRow = (id: string) => {
    setFocusId(id);
    pendingFocus.current = id;
  };

  const setOpen = (id: string | null) => {
    if (openProp === undefined) setOpenState(id);
    onOpenChange?.(id, id ? rows.find((r) => r.step.id === id)?.step : undefined);
  };
  const toggleOpen = (id: string) => setOpen(openId === id ? null : id);
  const fold = (id: string, folded: boolean) => {
    const has = collapsed.includes(id);
    if (folded && !has) setCollapsed([...collapsed, id]);
    if (!folded && has) setCollapsed(collapsed.filter((x) => x !== id));
  };

  const jumpToTop = () => {
    if (!topId) return;
    // Unfold every sub-agent above it, open it and move the focus to its row
    const above: string[] = [];
    for (let p = parentOf.get(topId) ?? null; p; p = parentOf.get(p) ?? null) above.push(p);
    if (above.some((id) => collapsed.includes(id))) setCollapsed(collapsed.filter((id) => !above.includes(id)));
    if (openId !== topId) setOpen(topId);
    focusRow(topId);
  };

  const onTreeKey = (e: KeyboardEvent) => {
    if (!current) return;
    const i = visible.indexOf(current);
    const s = current.step;
    const isAgent = !!s.children?.length;
    const folded = collapsed.includes(s.id);
    switch (e.key) {
      case "ArrowDown":
        if (visible[i + 1]) focusRow(visible[i + 1].step.id);
        break;
      case "ArrowUp":
        if (visible[i - 1]) focusRow(visible[i - 1].step.id);
        break;
      case "Home":
        if (visible[0]) focusRow(visible[0].step.id);
        break;
      case "End":
        if (visible.length) focusRow(visible[visible.length - 1].step.id);
        break;
      case "ArrowRight":
        if (isAgent && folded) fold(s.id, false);
        else if (isAgent && s.children?.[0]) focusRow(s.children[0].id);
        break;
      case "ArrowLeft":
        if (isAgent && !folded) fold(s.id, true);
        else if (current.parent) focusRow(current.parent);
        break;
      case "Enter":
      case " ":
        toggleOpen(s.id);
        break;
      case "Escape":
        if (openId) setOpen(null);
        else return;
        break;
      default:
        return;
    }
    e.preventDefault();
  };

  // The run's state is announced when it changes
  const [said, setSaid] = useState(state);
  const [announce, setAnnounce] = useState("");
  if (said !== state) {
    setSaid(state);
    setAnnounce(state === "running" ? "Live" : state === "done" ? "Done" : "Failed");
  }

  const statusText = state === "running" ? "Live" : state === "done" ? "Done" : "Failed";
  const tokensTotal = totals.tin + totals.tout;

  return (
    <>
      <style href="ui-cost-waterfall-clean" precedence="default">
        {css}
      </style>
      <section className={["ui-cwfc", className].filter(Boolean).join(" ")} data-mode={mode} data-state={state} aria-labelledby={`${uid}-t`}>
        <span className="ui-cwfc-sr" role="status" aria-live="polite">
          {announce}
        </span>
        <header className="ui-cwfc__bar">
          <Sparkle />
          <h3 className="ui-cwfc__title" id={`${uid}-t`} dir="auto">
            {title}
          </h3>
          {task && (
            <span className="ui-cwfc__task" dir="auto" title={task}>
              {task}
            </span>
          )}
          <span className="ui-cwfc__spacer" />
          <div className="ui-cwfc__switch" role="group" aria-label="Measure by">
            <span className="ui-cwfc__thumb" aria-hidden="true" />
            {(["cost", "tokens"] as const).map((m) => (
              <button key={m} type="button" className="ui-cwfc__seg" aria-pressed={mode === m} onClick={() => setMode(m)}>
                {m === "cost" ? "Cost" : "Tokens"}
              </button>
            ))}
          </div>
          <span className="ui-cwfc__state" data-state={state} key={state}>
            {state === "running" && <span className="ui-cwfc__live" aria-hidden="true" />}
            {statusText}
          </span>
        </header>

        <div className="ui-cwfc__card">
          <dl className="ui-cwfc__stats">
            <div className="ui-cwfc__stat">
              <dt>Total cost</dt>
              <dd>
                <span className="ui-cwfc__big" data-live={running || undefined} data-text={formatCost(totals.cost)}>
                  {formatCost(totals.cost)}
                </span>
              </dd>
            </div>
            <div className="ui-cwfc__stat">
              <dt>Total tokens</dt>
              <dd>
                <span className="ui-cwfc__big" data-live={running || undefined} data-text={fmtTokens(tokensTotal)}>
                  {fmtTokens(tokensTotal)}
                </span>
                <span className="ui-cwfc__sub">
                  <span>{fmtTokens(totals.tin)}</span> in · <span>{fmtTokens(totals.tout)}</span> out
                </span>
              </dd>
            </div>
            <div className="ui-cwfc__stat">
              <dt>Most expensive</dt>
              <dd>
                {topRow && topId ? (
                  <button type="button" className="ui-cwfc__top" onClick={jumpToTop}>
                    <span className="ui-cwfc__big ui-cwfc__top-name" dir="auto">
                      {topRow.step.name}
                    </span>
                    <span className="ui-cwfc__sub">{formatCost(topRow.cost)}</span>
                  </button>
                ) : (
                  <span className="ui-cwfc__big ui-cwfc__none">–</span>
                )}
              </dd>
            </div>
          </dl>

          <div className="ui-cwfc__table">
            <div className="ui-cwfc__head" aria-hidden="true">
              <span className="ui-cwfc__c-step">Step</span>
              <span className="ui-cwfc__c-fall">
                {ticks.map((t) => (
                  <span key={`${mode}${t}`} className="ui-cwfc__tick" style={{ left: `${pos(t)}%` }}>
                    {fmtAxis(t)}
                  </span>
                ))}
              </span>
              <span className="ui-cwfc__c-num ui-cwfc__c-io">In</span>
              <span className="ui-cwfc__c-num ui-cwfc__c-io">Out</span>
              <span className="ui-cwfc__c-num ui-cwfc__c-cost">{mode === "tokens" ? <><span className="ui-cwfc__wide">Cost</span><span className="ui-cwfc__narrow">Tokens</span></> : "Cost"}</span>
              <span className="ui-cwfc__c-num">Time</span>
            </div>

            <div
              className="ui-cwfc__rows"
              role="tree"
              aria-label={title}
              style={maxHeight ? { maxHeight } : undefined}
              data-scroll={maxHeight ? true : undefined}
              onKeyDown={onTreeKey}
            >
              {rows.length === 0 && <p className="ui-cwfc__empty">No steps yet – they show up here as the run goes.</p>}
              {rows.map((r) => {
                const s = r.step;
                const isAgent = !!s.children?.length;
                const folded = collapsed.includes(s.id);
                const g = r.geo[mode];
                const a = Math.min(g.a, g.b);
                const w = Math.abs(g.b - g.a);
                const isOpen = openId === s.id;
                const isTop = topId === s.id;
                const tokens = r.tin + r.tout;
                const [inLabel, outLabel] = DETAIL_LABELS[s.kind];
                const tabbable = current?.step.id === s.id;
                const label = [
                  s.name,
                  KIND_LABEL[s.kind],
                  STATUS_LABEL[s.status],
                  hasNum(s.cost) || isAgent ? formatCost(r.cost) : null,
                  tokens ? `${fmtTokens(tokens)} tokens` : null,
                  hasNum(s.duration) ? fmtTime(num(s.duration)) : null,
                  isTop ? "most expensive" : null,
                ]
                  .filter(Boolean)
                  .join(", ");
                const live = s.status === "running" || undefined;
                return (
                  <div key={s.id} className="ui-cwfc__item" data-hidden={r.hidden || undefined} data-depth={r.depth} inert={r.hidden}>
                    <div className="ui-cwfc__item-inner">
                      <div
                        ref={(el) => {
                          if (el) rowRefs.current.set(s.id, el);
                          else rowRefs.current.delete(s.id);
                        }}
                        className="ui-cwfc__row"
                        role="treeitem"
                        aria-level={r.depth + 1}
                        aria-posinset={r.posinset}
                        aria-setsize={r.setsize}
                        aria-expanded={isAgent ? !folded : undefined}
                        aria-selected={isOpen}
                        aria-label={label}
                        aria-controls={isOpen ? `${uid}-d-${s.id}` : undefined}
                        tabIndex={tabbable ? 0 : -1}
                        data-status={s.status}
                        data-kind={s.kind}
                        data-open={isOpen || undefined}
                        onClick={() => {
                          setFocusId(s.id);
                          toggleOpen(s.id);
                        }}
                        onFocus={() => setFocusId(s.id)}
                        style={{ "--depth": r.depth } as CSSProperties}
                      >
                        <span className="ui-cwfc__c-step ui-cwfc__name">
                          {Array.from({ length: r.depth }, (_, k) => (
                            <span key={k} className="ui-cwfc__guide" style={{ left: `${10 + k * 14}px` }} aria-hidden="true" />
                          ))}
                          {isAgent ? (
                            <button
                              type="button"
                              className="ui-cwfc__chev"
                              tabIndex={-1}
                              aria-hidden="true"
                              data-folded={folded || undefined}
                              onClick={(e) => {
                                e.stopPropagation();
                                fold(s.id, !folded);
                              }}
                            >
                              <svg viewBox="0 0 12 12">
                                <path d="M4.5 3 7.5 6l-3 3" />
                              </svg>
                            </button>
                          ) : (
                            <span className="ui-cwfc__chev-space" />
                          )}
                          <span className="ui-cwfc__icon" aria-hidden="true">
                            {s.icon ?? <KindIcon kind={s.kind} />}
                          </span>
                          <span className="ui-cwfc__label" dir="auto">
                            {s.name}
                          </span>
                          {(s.model || s.detail) && (
                            <span className="ui-cwfc__model" dir="auto">
                              {s.model ?? s.detail}
                            </span>
                          )}
                          {isAgent && folded && <span className="ui-cwfc__more">+{s.children?.length}</span>}
                          {isTop && <span className="ui-cwfc__badge">Top</span>}
                          {s.status === "running" && <Spinner />}
                          {s.status === "failed" && <WarnIcon />}
                        </span>

                        <span className="ui-cwfc__c-fall ui-cwfc__lane" aria-hidden="true">
                          {ticks.map((t) => (
                            <span key={`${mode}${t}`} className="ui-cwfc__grid" style={{ left: `${pos(t)}%` }} />
                          ))}
                          <span
                            className="ui-cwfc__barline"
                            data-zero={w <= 0 || undefined}
                            style={
                              {
                                left: `${pos(a)}%`,
                                width: `${(w / span) * 100}%`,
                                "--split": `${tokens > 0 && s.kind === "llm" ? (r.tin / tokens) * 100 : 100}%`,
                              } as CSSProperties
                            }
                          >
                            <span className="ui-cwfc__fill" />
                          </span>
                        </span>

                        <span className="ui-cwfc__c-num ui-cwfc__c-io" data-live={live}>
                          {r.tin || hasNum(s.tokensIn) ? fmtTokens(r.tin) : "–"}
                        </span>
                        <span className="ui-cwfc__c-num ui-cwfc__c-io" data-live={live}>
                          {r.tout || hasNum(s.tokensOut) ? fmtTokens(r.tout) : "–"}
                        </span>
                        <span className="ui-cwfc__c-num ui-cwfc__c-cost ui-cwfc__cost" data-live={live}>
                          <span className="ui-cwfc__wide">{hasNum(s.cost) || (isAgent && r.cost) ? formatCost(r.cost) : "–"}</span>
                          <span className="ui-cwfc__narrow">
                            {mode === "tokens" ? (tokens ? fmtTokens(tokens) : "–") : hasNum(s.cost) || (isAgent && r.cost) ? formatCost(r.cost) : "–"}
                          </span>
                        </span>
                        <span className="ui-cwfc__c-num ui-cwfc__time" data-live={live}>
                          {hasNum(s.duration) ? fmtTime(num(s.duration)) : "–"}
                        </span>
                      </div>

                      <div className="ui-cwfc__details" data-open={isOpen || undefined} inert={!isOpen}>
                        <div className="ui-cwfc__details-clip">
                          <div
                            className="ui-cwfc__details-body"
                            id={`${uid}-d-${s.id}`}
                            role="region"
                            aria-label={`${s.name} details`}
                            onKeyDown={(e) => {
                              if (e.key === "Escape") {
                                e.preventDefault();
                                e.stopPropagation();
                                setOpen(null);
                                focusRow(s.id);
                              }
                            }}
                          >
                            {s.status === "failed" && (
                              <Box label="Error" text={s.error ?? "The step failed."} tone="error" />
                            )}
                            <Box label={inLabel} text={s.input} />
                            <Box label={outLabel} text={s.output ?? (s.status === "running" ? "Still running…" : undefined)} quote={s.kind === "llm" && !!s.output} />
                          </div>
                        </div>
                      </div>
                    </div>
                  </div>
                );
              })}
            </div>
          </div>
        </div>
      </section>
    </>
  );
}

/* ---------- Pieces ---------- */

/** A labelled text box in the details; when its text is longer than the box it scrolls and becomes a tab stop */
function Box({ label, text, tone, quote }: { label: string; text?: string; tone?: "error"; quote?: boolean }) {
  const ref = useRef<HTMLDivElement>(null);
  const [scrolls, setScrolls] = useState(false);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const measure = () => setScrolls(el.scrollHeight > el.clientHeight + 1);
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => ro.disconnect();
  }, [text]);
  return (
    <div className="ui-cwfc__box" data-tone={tone}>
      <span className="ui-cwfc__box-label">{label}</span>
      <div
        ref={ref}
        className="ui-cwfc__box-text"
        dir="auto"
        tabIndex={scrolls ? 0 : undefined}
        role={scrolls ? "group" : undefined}
        aria-label={scrolls ? label : undefined}
        data-empty={!text || undefined}
      >
        {text ? (quote ? `“${text}”` : text) : "Nothing recorded"}
      </div>
    </div>
  );
}

const KindIcon = ({ kind }: { kind: CostStepKind }) =>
  kind === "llm" ? (
    <svg viewBox="0 0 16 16" className="ui-cwfc__glyph">
      <path d="M8 2.5c.4 2.6 1.9 4.1 4.5 4.5-2.6.4-4.1 1.9-4.5 4.5-.4-2.6-1.9-4.1-4.5-4.5C6.1 6.6 7.6 5.1 8 2.5Z" />
    </svg>
  ) : kind === "agent" ? (
    <svg viewBox="0 0 16 16" className="ui-cwfc__glyph">
      <rect x="3" y="5" width="10" height="7.5" rx="2.2" />
      <path d="M8 2.6V5M6.2 8.4v.6M9.8 8.4v.6" />
    </svg>
  ) : (
    <svg viewBox="0 0 16 16" className="ui-cwfc__glyph">
      <path d="M10.2 2.4a3.5 3.5 0 0 0-4.3 4.6L2.6 10.3a1.4 1.4 0 0 0 2 2L7.9 9a3.5 3.5 0 0 0 4.6-4.3l-2 2-1.6-.4-.4-1.6 1.7-2.3Z" />
    </svg>
  );

const Sparkle = () => (
  <svg className="ui-cwfc__sparkle" viewBox="0 0 16 16" aria-hidden="true">
    <path d="M6.5 2c.45 2.9 1.95 4.4 4.8 4.85-2.85.45-4.35 1.95-4.8 4.85-.45-2.9-1.95-4.4-4.8-4.85C4.55 6.4 6.05 4.9 6.5 2Z" />
    <path d="M12.2 9.6c.2 1.25.8 1.85 2 2.05-1.2.2-1.8.8-2 2.05-.2-1.25-.8-1.85-2-2.05 1.2-.2 1.8-.8 2-2.05Z" opacity=".6" />
  </svg>
);

const Spinner = () => (
  <svg className="ui-cwfc__spinner" viewBox="0 0 16 16" aria-hidden="true">
    <circle cx="8" cy="8" r="5.5" />
    <path d="M8 2.5a5.5 5.5 0 0 1 5.5 5.5" />
  </svg>
);

const WarnIcon = () => (
  <svg className="ui-cwfc__warn" viewBox="0 0 16 16" aria-hidden="true">
    <path d="M7.13 2.9a1 1 0 0 1 1.74 0l5.3 9.3a1 1 0 0 1-.87 1.5H2.7a1 1 0 0 1-.87-1.5Z" />
    <path d="M8 6.4v2.9M8 11.3v.05" />
  </svg>
);

/* ---------- Helpers ---------- */

const hasNum = (n: number | undefined) => typeof n === "number" && Number.isFinite(n);
/** NaN, Infinity and missing numbers count as zero */
const num = (n: number | undefined) => (hasNum(n) ? (n as number) : 0);

/** $0.04 · $0.25 · $1.20 – below half a cent a third digit, e.g. $0.004 */
function dollars(n: number) {
  const v = Math.abs(n);
  const sign = n < 0 ? "−" : "";
  if (v === 0) return "$0.00";
  if (v < 0.005) return `${sign}$${v.toFixed(3)}`;
  if (v < 1000) return `${sign}$${v.toFixed(2)}`;
  return `${sign}$${Math.round(v).toLocaleString("en-US")}`;
}

/** 960 · 4.1k · 26.0k · 125k · 1.2M – one decimal below 100k, so the columns line up */
function fmtTokens(n: number) {
  const v = Math.abs(n);
  const sign = n < 0 ? "−" : "";
  if (v < 1000) return `${sign}${Math.round(v)}`;
  if (v < 99_950) return `${sign}${(v / 1000).toFixed(1)}k`;
  if (v < 999_500) return `${sign}${Math.round(v / 1000)}k`;
  return `${sign}${(v / 1_000_000).toFixed(1).replace(/\.0$/, "")}M`;
}

/** 875ms · 3.0s · 2m 05s */
function fmtTime(ms: number) {
  if (ms < 1000) return `${Math.max(0, Math.round(ms))}ms`;
  if (ms < 60_000) return `${(Math.floor(ms / 100) / 10).toFixed(1)}s`;
  const s = Math.floor(ms / 1000);
  if (s < 3600) return `${Math.floor(s / 60)}m ${String(s % 60).padStart(2, "0")}s`;
  return `${Math.floor(s / 3600)}h ${String(Math.floor(s / 60) % 60).padStart(2, "0")}m`;
}

/** The next round value above v (1, 1.5, 2, 2.5, 3, 4, 5, 6, 8 × 10ⁿ), never below floor */
function niceMax(v: number, floor: number) {
  const target = Math.max(v * 1.04, floor);
  const p = Math.pow(10, Math.floor(Math.log10(target)));
  for (const m of [1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10]) if (m * p >= target - 1e-12) return m * p;
  return 10 * p;
}

/** Ticks every 1, 2 or 5 × 10ⁿ – two to four of them on the axis */
function niceStep(max: number) {
  const p = Math.pow(10, Math.floor(Math.log10(max)));
  for (const m of [0.1, 0.2, 0.5, 1, 2, 5]) {
    const step = m * p;
    if (max / step <= 4.0001) return step;
  }
  return max / 2;
}

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-cwfc, e.g. --ui-cwfc-llm-bg / --ui-cwfc-llm-edge */
.ui-cwfc {
  --ui-cwfc-tray: var(--aui-surface, #ffffff);
  --ui-cwfc-card: var(--aui-surface, #ffffff);
  --ui-cwfc-line: var(--aui-border, rgba(0, 0, 0, 0.07));
  --ui-cwfc-grid: rgba(0, 0, 0, 0.05);
  --ui-cwfc-ink: var(--aui-ink, #000000);
  --ui-cwfc-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-cwfc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-cwfc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.27));
  --ui-cwfc-hover: var(--aui-subtle, rgba(0, 0, 0, 0.015));
  --ui-cwfc-band: var(--aui-subtle, rgba(0, 0, 0, 0.025));
  --ui-cwfc-tile: #ffffff;
  --ui-cwfc-track: rgba(0, 0, 0, 0.05);
  --ui-cwfc-llm-bg: #f5f0fe;
  --ui-cwfc-llm-edge: #dccdf8;
  --ui-cwfc-llm-out: #e6d9fc;
  --ui-cwfc-llm-glow: rgba(170, 130, 245, 0.55);
  --ui-cwfc-agent-bg: rgba(0, 0, 0, 0.04);
  --ui-cwfc-agent-edge: rgba(0, 0, 0, 0.1);
  --ui-cwfc-tool-bg: #e6f7f3;
  --ui-cwfc-tool-edge: #b1e3d7;
  --ui-cwfc-tool-line: #52c4ab;
  --ui-cwfc-red: var(--aui-red, #f04438);
  --ui-cwfc-red-ink: var(--aui-danger, #d1362a);
  --ui-cwfc-amber-bg: color-mix(in srgb, var(--aui-amber, #f5b53b) 22%, transparent);
  --ui-cwfc-amber: #a35a00;
  --ui-cwfc-blue: rgba(0, 96, 226, 0.9);
  --ui-cwfc-blue-bg: color-mix(in srgb, var(--aui-blue, #2b8af7) 10%, transparent);
  --ui-cwfc-green: var(--aui-success, #1e8a4f);
  --ui-cwfc-green-bg: color-mix(in srgb, var(--aui-green, #5fc88a) 14%, transparent);
  --ui-cwfc-red-bg: color-mix(in srgb, var(--aui-red, #f04438) 9%, transparent);
  --ui-cwfc-shine: rgba(255, 255, 255, 0.85);
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-cwfc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.06), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-cwfc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-cwfc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  --ui-cwfc-step: 250px;
  box-sizing: border-box;
  container-type: inline-size;
  width: 100%;
  overflow: hidden;
  border-radius: var(--aui-radius-lg, 10px);
  background: var(--ui-cwfc-card);
  box-shadow: var(--aui-shadow-card, var(--ui-cwfc-shadow));
  color: var(--ui-cwfc-ink);
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  text-align: left;
  -webkit-font-smoothing: antialiased;
}
.ui-cwfc *, .ui-cwfc *::before, .ui-cwfc *::after { box-sizing: border-box; }
:where(.ui-cwfc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-cwfc) svg { display: block; flex: none; }
.ui-cwfc button:focus-visible, .ui-cwfc__box-text:focus-visible { outline: 2px solid var(--ui-cwfc-focus); outline-offset: 1px; }
.ui-cwfc-sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }

/* Title bar on the tray */
.ui-cwfc__bar { display: flex; align-items: center; gap: 8px; min-height: 48px; padding: 8px 12px 8px 16px; min-width: 0; border-bottom: 0.5px solid var(--ui-cwfc-line); }
.ui-cwfc__sparkle { width: 14px; height: 14px; fill: #4c9bf5; }
.ui-cwfc__title { flex: none; margin: 0; font-size: 14px; font-weight: 500; line-height: 20px; color: var(--ui-cwfc-ink); }
.ui-cwfc__task { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--ui-cwfc-muted); font-size: 13.5px; }
.ui-cwfc__spacer { flex: 1; }

/* The switch: two toggle buttons on a track, a white thumb glides between them */
.ui-cwfc__switch { position: relative; display: grid; grid-template-columns: 1fr 1fr; flex: none; padding: 2px; border-radius: calc(var(--aui-radius, 7px) + 1px); background: var(--ui-cwfc-track); }
.ui-cwfc__thumb {
  position: absolute;
  top: 2px;
  bottom: 2px;
  left: 2px;
  width: calc(50% - 2px);
  border-radius: calc(var(--aui-radius, 7px) - 1px);
  background: var(--ui-cwfc-card);
  box-shadow: var(--ui-cwfc-shadow);
  transition: transform 320ms var(--ui-cwfc-ease);
}
.ui-cwfc[data-mode="tokens"] .ui-cwfc__thumb { transform: translateX(100%); }
.ui-cwfc__seg { position: relative; min-width: 60px; height: 24px; padding: 0 10px !important; border-radius: calc(var(--aui-radius, 7px) - 1px); color: var(--ui-cwfc-text); font-size: 13px !important; font-weight: 400; transition: color 200ms ease; }
.ui-cwfc__seg[aria-pressed="true"] { color: var(--ui-cwfc-ink); }
.ui-cwfc__state {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  flex: none;
  height: 20px;
  padding: 0 6px;
  border-radius: var(--aui-radius-sm, 5px);
  font-size: 12.5px;
  font-weight: 500;
  animation: ui-cwfc-in 320ms var(--ui-cwfc-ease) both;
}
.ui-cwfc__state[data-state="running"] { background: var(--ui-cwfc-blue-bg); color: var(--ui-cwfc-blue); }
.ui-cwfc__state[data-state="done"] { background: var(--ui-cwfc-green-bg); color: var(--ui-cwfc-green); }
.ui-cwfc__state[data-state="failed"] { background: var(--ui-cwfc-red-bg); color: var(--ui-cwfc-red-ink); }
.ui-cwfc__live { width: 6px; height: 6px; border-radius: 50%; background: currentColor; animation: ui-cwfc-blink 1.6s ease-in-out infinite; }

.ui-cwfc__card { overflow: hidden; }

/* Totals */
.ui-cwfc__stats { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); margin: 0; padding: 12px 0; border-bottom: 0.5px solid var(--ui-cwfc-line); }
.ui-cwfc__stat { min-width: 0; padding: 0 18px 0 22px; }
.ui-cwfc__stat + .ui-cwfc__stat { border-left: 0.5px solid var(--ui-cwfc-line); }
.ui-cwfc__stat dt { color: var(--ui-cwfc-muted); font-size: 10.5px; font-weight: 500; line-height: 16px; letter-spacing: 0.5px; text-transform: uppercase; }
.ui-cwfc__stat dd { display: flex; align-items: baseline; gap: 8px; min-width: 0; margin: 2px 0 0; }
.ui-cwfc__big { position: relative; flex: none; font-size: 15px; font-weight: 500; line-height: 24px; font-variant-numeric: tabular-nums; color: var(--ui-cwfc-ink); white-space: nowrap; }
.ui-cwfc__sub { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--ui-cwfc-muted); font-size: 12.5px; font-variant-numeric: tabular-nums; }
.ui-cwfc__top { display: flex; align-items: baseline; gap: 8px; min-width: 0; max-width: 100%; margin: 0 -6px; padding: 0 6px !important; border-radius: 6px; text-align: left; transition: background-color 160ms ease; }
.ui-cwfc__top-name { flex: 0 1 auto; min-width: 0; overflow: hidden; text-overflow: ellipsis; }
.ui-cwfc__none { color: var(--ui-cwfc-faint); }

/* The table: Step | waterfall | In | Out | Cost | Time */
.ui-cwfc__head,
.ui-cwfc__row {
  display: grid;
  grid-template-columns: var(--ui-cwfc-step) minmax(0, 1fr) 56px 56px 64px 62px;
  align-items: center;
}
.ui-cwfc__head { height: 30px; border-bottom: 0.5px solid var(--ui-cwfc-line); color: var(--ui-cwfc-muted); font-size: 12.5px; }
.ui-cwfc__head > .ui-cwfc__c-step, .ui-cwfc__head > .ui-cwfc__c-num { font-size: 10.5px; font-weight: 500; letter-spacing: 0.5px; text-transform: uppercase; }
.ui-cwfc__head > .ui-cwfc__c-step { padding-left: 16px; }
.ui-cwfc__c-fall { position: relative; align-self: stretch; border-left: 0.5px solid var(--ui-cwfc-line); }
.ui-cwfc__c-num { padding-right: 14px; text-align: right; font-variant-numeric: tabular-nums; white-space: nowrap; }
.ui-cwfc__c-num:last-child { padding-right: 16px; }
.ui-cwfc__tick { position: absolute; top: 50%; padding-left: 6px; transform: translateY(-50%); white-space: nowrap; transition: left 600ms var(--ui-cwfc-ease); animation: ui-cwfc-fade 400ms ease both; }
.ui-cwfc__head .ui-cwfc__c-fall > .ui-cwfc__tick:not(:first-child)::before { content: ""; position: absolute; left: 0; top: -6px; bottom: -6px; width: 1px; background: var(--ui-cwfc-grid); }
.ui-cwfc__narrow { display: none; }

.ui-cwfc__rows { overscroll-behavior: contain; }
.ui-cwfc__rows[data-scroll] { overflow-y: auto; }
.ui-cwfc__empty { margin: 0; padding: 16px; color: var(--ui-cwfc-muted); }

/* A row folds away under a collapsed sub-agent */
.ui-cwfc__item { display: grid; grid-template-rows: 1fr; transition: grid-template-rows 320ms var(--ui-cwfc-ease), opacity 220ms ease; animation: ui-cwfc-slide 420ms var(--ui-cwfc-ease) both; }
.ui-cwfc__item[data-hidden] { grid-template-rows: 0fr; opacity: 0; }
.ui-cwfc__item-inner { min-height: 0; overflow: hidden; }
.ui-cwfc__row { position: relative; min-height: 32px; cursor: pointer; outline: none; transition: background-color 140ms ease; }
.ui-cwfc__row:hover { background: var(--ui-cwfc-hover); }
.ui-cwfc__row[data-open] { background: var(--ui-cwfc-band); }
.ui-cwfc__row:focus-visible { box-shadow: inset 0 0 0 2px var(--ui-cwfc-focus); }

.ui-cwfc__name { position: relative; display: flex; align-items: center; gap: 7px; min-width: 0; height: 100%; padding: 0 10px 0 calc(6px + var(--depth) * 14px); }
.ui-cwfc__guide { position: absolute; top: 0; bottom: 0; width: 1px; background: var(--ui-cwfc-line); }
.ui-cwfc__chev, .ui-cwfc__chev-space { display: grid; place-items: center; flex: none; width: 16px; height: 16px; border-radius: 4px; color: var(--ui-cwfc-muted); }
.ui-cwfc__chev svg { width: 12px; height: 12px; fill: none; stroke: currentColor; stroke-width: 1.3; stroke-linecap: round; stroke-linejoin: round; transform: rotate(90deg); transition: transform 280ms var(--ui-cwfc-ease); }
.ui-cwfc__chev[data-folded] svg { transform: none; }
.ui-cwfc__icon { display: grid; place-items: center; flex: none; width: 20px; height: 20px; border-radius: calc(var(--aui-radius-sm, 5px)); background: var(--ui-cwfc-tile); box-shadow: var(--ui-cwfc-shadow); color: var(--ui-cwfc-muted); }
.ui-cwfc__icon > svg, .ui-cwfc__icon > img { width: 12px; height: 12px; }
.ui-cwfc__glyph { fill: none; stroke: currentColor; stroke-width: 1.4; stroke-linecap: round; stroke-linejoin: round; }
.ui-cwfc__label { flex: 0 1 auto; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 13px; color: var(--ui-cwfc-ink); }
.ui-cwfc__row[data-kind="agent"] .ui-cwfc__label { font-weight: 500; }
.ui-cwfc__model { flex: 1 1 0; min-width: 24px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--ui-cwfc-muted); font-size: 12.5px; }
.ui-cwfc__more { flex: none; padding: 0 5px; border-radius: 4px; background: var(--ui-cwfc-agent-bg); box-shadow: inset 0 0 0 0.5px var(--ui-cwfc-line); color: var(--ui-cwfc-text); font-size: 11.5px; font-weight: 500; line-height: 18px; }
.ui-cwfc__badge { flex: none; padding: 0 4px; border-radius: 4px; background: var(--ui-cwfc-amber-bg); color: var(--ui-cwfc-amber); font-size: 10px; font-weight: 500; letter-spacing: 0.4px; line-height: 16px; text-transform: uppercase; }
.ui-cwfc__spinner { width: 12px; height: 12px; flex: none; fill: none; stroke-width: 1.8; stroke-linecap: round; animation: ui-cwfc-spin 800ms linear infinite; }
.ui-cwfc__spinner circle { stroke: var(--ui-cwfc-line); }
.ui-cwfc__spinner path { stroke: #4c9bf5; }
.ui-cwfc__warn { width: 13px; height: 13px; flex: none; fill: none; stroke: var(--ui-cwfc-red-ink); stroke-width: 1.3; stroke-linecap: round; stroke-linejoin: round; }

/* The lane: grid lines and the bar – it starts where the step before ended */
.ui-cwfc__lane { height: 100%; overflow: hidden; }
.ui-cwfc__grid { position: absolute; top: 0; bottom: 0; width: 1px; background: var(--ui-cwfc-grid); transition: left 600ms var(--ui-cwfc-ease); }
.ui-cwfc__grid:first-child { display: none; }
.ui-cwfc__barline {
  position: absolute;
  top: 50%;
  height: 16px;
  min-width: 2px;
  margin-top: -8px;
  transition: left 600ms var(--ui-cwfc-ease), width 600ms var(--ui-cwfc-ease);
}
.ui-cwfc__fill {
  position: absolute;
  inset: 0;
  border-radius: 4px;
  background: var(--bg);
  box-shadow: inset 0 0 0 0.5px var(--edge);
  transform-origin: left center;
  animation: ui-cwfc-grow 620ms var(--ui-cwfc-ease) both;
}
.ui-cwfc__row[data-kind="llm"] .ui-cwfc__fill { --bg: var(--ui-cwfc-llm-bg); --edge: var(--ui-cwfc-llm-edge); }
.ui-cwfc__row[data-kind="agent"] .ui-cwfc__fill { --bg: var(--ui-cwfc-agent-bg); --edge: var(--ui-cwfc-agent-edge); }
.ui-cwfc__row[data-kind="tool"] .ui-cwfc__fill { --bg: var(--ui-cwfc-tool-bg); --edge: var(--ui-cwfc-tool-edge); }
/* Tokens: an LLM call's bar shows its output as the deeper end */
.ui-cwfc[data-mode="tokens"] .ui-cwfc__row[data-kind="llm"] .ui-cwfc__fill { background: linear-gradient(90deg, var(--ui-cwfc-llm-bg) var(--split), var(--ui-cwfc-llm-out) var(--split)); }
/* Nothing to measure: a thin line in the step's tint */
.ui-cwfc__barline[data-zero] { width: 2px !important; }
.ui-cwfc__barline[data-zero] .ui-cwfc__fill { border-radius: 1px; background: var(--ui-cwfc-tool-line); box-shadow: none; }
.ui-cwfc__row[data-kind="llm"] .ui-cwfc__barline[data-zero] .ui-cwfc__fill { background: var(--ui-cwfc-llm-edge); }
.ui-cwfc__row[data-status="failed"] .ui-cwfc__fill { --bg: color-mix(in srgb, var(--ui-cwfc-red) 12%, transparent); --edge: color-mix(in srgb, var(--ui-cwfc-red) 45%, transparent); }
.ui-cwfc__row[data-status="failed"] .ui-cwfc__barline[data-zero] .ui-cwfc__fill { background: var(--ui-cwfc-red); }
/* Running: a sheen over the bar and a soft glow at its leading edge */
.ui-cwfc__row[data-status="running"] .ui-cwfc__fill { overflow: hidden; }
.ui-cwfc__row[data-status="running"] .ui-cwfc__fill::before {
  content: "";
  position: absolute;
  inset: 0;
  border-radius: inherit;
  background: linear-gradient(90deg, transparent 0%, var(--ui-cwfc-shine) 50%, transparent 100%) -100% 0 / 50% 100% no-repeat;
  animation: ui-cwfc-sheen 1.6s ease-in-out infinite;
}
.ui-cwfc__row[data-status="running"] .ui-cwfc__fill::after {
  content: "";
  position: absolute;
  top: 1px;
  right: 0;
  bottom: 1px;
  width: 14px;
  border-radius: 0 4px 4px 0;
  background: linear-gradient(90deg, transparent, var(--glow, var(--ui-cwfc-llm-glow)));
  animation: ui-cwfc-glow 1.4s ease-in-out infinite;
}
.ui-cwfc__row[data-kind="agent"] .ui-cwfc__fill { --glow: var(--ui-cwfc-agent-edge); }
.ui-cwfc__row[data-kind="tool"] .ui-cwfc__fill { --glow: var(--ui-cwfc-tool-edge); }

.ui-cwfc__row .ui-cwfc__c-num { color: var(--ui-cwfc-text); font-size: 12.5px; }
.ui-cwfc__row .ui-cwfc__cost { color: var(--ui-cwfc-ink); font-weight: 400; }
.ui-cwfc__row[data-status="failed"] .ui-cwfc__time { color: var(--ui-cwfc-red-ink); }
/* Numbers that still climb shimmer */
.ui-cwfc [data-live] { animation: ui-cwfc-pulse 1.4s ease-in-out infinite; }

/* Details: under the row, on the row's band – two boxes side by side */
.ui-cwfc__details { display: grid; grid-template-rows: 0fr; transition: grid-template-rows 360ms var(--ui-cwfc-ease); background: var(--ui-cwfc-band); }
.ui-cwfc__details[data-open] { grid-template-rows: 1fr; }
.ui-cwfc__details-clip { min-height: 0; overflow: hidden; }
.ui-cwfc__details-body {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(220px, 1fr));
  gap: 8px;
  padding: 2px 16px 10px calc(58px + var(--depth, 0) * 14px);
  opacity: 0;
  transition: opacity 240ms ease;
}
.ui-cwfc__details[data-open] .ui-cwfc__details-body { opacity: 1; }
.ui-cwfc__box { min-width: 0; padding: 8px 12px 10px; border-radius: calc(var(--aui-radius, 7px) + 1px); background: var(--ui-cwfc-card); box-shadow: var(--ui-cwfc-shadow); }
.ui-cwfc__box[data-tone="error"] { grid-column: 1 / -1; background: color-mix(in srgb, var(--ui-cwfc-red) 5%, var(--ui-cwfc-card)); box-shadow: 0 0 0 1px color-mix(in srgb, var(--ui-cwfc-red) 22%, transparent); }
.ui-cwfc__box-label { display: block; margin-bottom: 2px; color: var(--ui-cwfc-muted); font-size: 10.5px; font-weight: 500; letter-spacing: 0.5px; line-height: 18px; text-transform: uppercase; }
.ui-cwfc__box[data-tone="error"] .ui-cwfc__box-label, .ui-cwfc__box[data-tone="error"] .ui-cwfc__box-text { color: var(--ui-cwfc-red-ink); }
.ui-cwfc__box-text { max-height: 140px; overflow-y: auto; overscroll-behavior: contain; border-radius: 4px; color: var(--ui-cwfc-ink); font-size: 12.5px; line-height: 18px; white-space: pre-wrap; overflow-wrap: anywhere; }
.ui-cwfc__box-text[data-empty] { color: var(--ui-cwfc-faint); }

@media (hover: hover) {
  .ui-cwfc__seg:not([aria-pressed="true"]):hover { color: var(--ui-cwfc-ink); }
  .ui-cwfc__top:hover { background: rgba(0, 0, 0, 0.035); }
  .ui-cwfc__chev:hover { color: var(--ui-cwfc-ink); background: rgba(0, 0, 0, 0.04); }
}

/* "$0.25" shimmering while the run is live */
.ui-cwfc__big[data-live] { animation: none; }
.ui-cwfc__big[data-live]::after {
  content: attr(data-text);
  content: attr(data-text) / "";
  position: absolute;
  inset: 0;
  color: transparent;
  background: linear-gradient(90deg, transparent 35%, var(--ui-cwfc-shine) 50%, transparent 65%) 100% 0 / 300% 100% no-repeat;
  -webkit-background-clip: text;
  background-clip: text;
  animation: ui-cwfc-sweep 1.8s linear infinite;
}

@keyframes ui-cwfc-in { from { opacity: 0; transform: translateY(2px); } }
@keyframes ui-cwfc-fade { from { opacity: 0; } }
@keyframes ui-cwfc-slide { from { opacity: 0; transform: translateY(-4px); } }
@keyframes ui-cwfc-grow { from { transform: scaleX(0); } }
@keyframes ui-cwfc-spin { to { transform: rotate(360deg); } }
@keyframes ui-cwfc-blink { 0%, 100% { opacity: 1; } 50% { opacity: 0.35; } }
@keyframes ui-cwfc-pulse { 0%, 100% { opacity: 1; } 50% { opacity: 0.55; } }
@keyframes ui-cwfc-sheen { from { background-position: -100% 0; } to { background-position: 200% 0; } }
@keyframes ui-cwfc-glow { 0%, 100% { opacity: 0.5; } 50% { opacity: 1; } }
@keyframes ui-cwfc-sweep { from { background-position: 100% 0; } to { background-position: 0% 0; } }

/* Under 720px In and Out step aside – in the tokens view the step's tokens take the cost's place */
@container (max-width: 720px) {
  .ui-cwfc { --ui-cwfc-step: 210px; }
  .ui-cwfc__head, .ui-cwfc__row { grid-template-columns: var(--ui-cwfc-step) minmax(0, 1fr) 64px 62px; }
  .ui-cwfc__c-io { display: none; }
  .ui-cwfc[data-mode="tokens"] .ui-cwfc__wide { display: none; }
  .ui-cwfc[data-mode="tokens"] .ui-cwfc__narrow { display: inline; }
  .ui-cwfc__stat { padding: 0 16px; }
  .ui-cwfc__details-body { padding-left: 16px; }
}
/* Under 520px each row stacks: name, cost and time on one line, the bar across the whole width under it */
@container (max-width: 520px) {
  .ui-cwfc__bar { flex-wrap: wrap; row-gap: 6px; }
  .ui-cwfc__task { order: 9; flex-basis: 100%; padding-left: 22px; margin-top: -6px; }
  .ui-cwfc__stats { grid-template-columns: 1fr 1fr; row-gap: 10px; }
  .ui-cwfc__stat:nth-child(3) { grid-column: 1 / -1; border-left: 0; border-top: 0.5px solid var(--ui-cwfc-line); padding-top: 10px; }
  .ui-cwfc__head { display: none; }
  .ui-cwfc__row { grid-template-columns: minmax(0, 1fr) auto auto; grid-template-rows: 32px 14px; padding-bottom: 6px; }
  .ui-cwfc__name { grid-column: 1; grid-row: 1; }
  .ui-cwfc__row .ui-cwfc__cost { grid-column: 2; grid-row: 1; }
  .ui-cwfc__row .ui-cwfc__time { grid-column: 3; grid-row: 1; }
  .ui-cwfc__lane { grid-column: 1 / -1; grid-row: 2; margin: 0 16px 0 calc(35px + var(--depth) * 14px); border-left: 0; }
  .ui-cwfc__barline { height: 10px; margin-top: -5px; }
  .ui-cwfc__grid { display: none; }
}
/* Touch screens: larger targets for the switch and the chevrons */
@media (pointer: coarse) {
  .ui-cwfc__seg { height: 32px; }
  .ui-cwfc__chev { width: 28px; height: 28px; margin: 0 -6px; }
  .ui-cwfc__row { min-height: 40px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-cwfc *, .ui-cwfc *::before, .ui-cwfc *::after {
    animation-duration: 1ms !important;
    animation-delay: 0ms !important;
    animation-iteration-count: 1 !important;
    transition-duration: 1ms !important;
  }
  .ui-cwfc__big[data-live]::after { display: none; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-cwfc {
  --ui-cwfc-tray: var(--aui-surface, #1c1c1e);
  --ui-cwfc-card: var(--aui-surface, #1c1c1e);
  --ui-cwfc-line: var(--aui-border, rgba(255, 255, 255, 0.08));
  --ui-cwfc-grid: rgba(255, 255, 255, 0.05);
  --ui-cwfc-ink: var(--aui-ink, #ffffff);
  --ui-cwfc-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-cwfc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-cwfc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.3));
  --ui-cwfc-hover: var(--aui-subtle, rgba(255, 255, 255, 0.02));
  --ui-cwfc-band: var(--aui-subtle, rgba(255, 255, 255, 0.035));
  --ui-cwfc-tile: #232326;
  --ui-cwfc-track: rgba(255, 255, 255, 0.06);
  --ui-cwfc-llm-bg: #382a52;
  --ui-cwfc-llm-edge: #634b98;
  --ui-cwfc-llm-out: #4a3670;
  --ui-cwfc-llm-glow: rgba(190, 150, 255, 0.6);
  --ui-cwfc-agent-bg: rgba(255, 255, 255, 0.06);
  --ui-cwfc-agent-edge: rgba(255, 255, 255, 0.14);
  --ui-cwfc-tool-bg: #16352f;
  --ui-cwfc-tool-edge: #2a675b;
  --ui-cwfc-tool-line: #4fc7ad;
  --ui-cwfc-red: #ff6b5f;
  --ui-cwfc-red-ink: #ff8a7a;
  --ui-cwfc-amber-bg: color-mix(in srgb, #f2a54a 20%, transparent);
  --ui-cwfc-amber: #f5b56a;
  --ui-cwfc-blue: #79b8ff;
  --ui-cwfc-blue-bg: color-mix(in srgb, #4fa3ff 18%, transparent);
  --ui-cwfc-green: #5fc88a;
  --ui-cwfc-green-bg: color-mix(in srgb, #5fc88a 16%, transparent);
  --ui-cwfc-red-bg: color-mix(in srgb, #ff6b5f 16%, transparent);
  --ui-cwfc-shine: rgba(255, 255, 255, 0.35);
  --ui-cwfc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-cwfc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
:where(.dark, [data-theme="dark"]) .ui-cwfc__thumb { background: rgba(255, 255, 255, 0.1); }
@media (hover: hover) {
  :where(.dark, [data-theme="dark"]) .ui-cwfc__top:hover,
  :where(.dark, [data-theme="dark"]) .ui-cwfc__chev:hover { background: rgba(255, 255, 255, 0.06); }
}
`;
