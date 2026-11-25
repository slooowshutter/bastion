"use client";

import { useEffect, useId, useLayoutEffect, useMemo, useRef, useState, type KeyboardEvent, type PointerEvent as ReactPointerEvent } from "react";

/*
 * KPI Chart (clean style) – a flat metric card with one headline number, its change and a multi-line chart, in a single
 * self-contained file. Hairline shadows instead of borders, a tinted change pill and a quiet footer row under a hairline.
 * The lines draw in from the left on mount. Moving the pointer (or a finger, or the arrow keys) across the plot shows a
 * guide, a dot on every line and a tooltip with the values of that point, largest first; guide, dots and tooltip glide
 * from point to point, and the tooltip flips to the other side of the guide when it would leave the card.
 * Lines are SVG with non-scaling strokes, so the plot stretches to any width while the lines stay crisp.
 * The styles are injected below, so no extra files are needed.
 */

export type KpiSeries = {
  /** Name in the tooltip, e.g. "Organic" */
  label: string;
  /** Line color – any CSS color */
  color: string;
  /** One value per label; null leaves a gap in the line */
  values: (number | null)[];
};

/** A list under a point's values in the tooltip, e.g. what made them: a head line, a column name, rows */
export type KpiTipList = {
  head: string;
  /** Name of the value column, at the right of the head line */
  side?: string;
  rows: { label: string; note?: string; value: string }[];
};

export type KpiChartProps = {
  /** Label above the number */
  title: string;
  /** Headline value, already formatted, e.g. "$96.4k" */
  value: string;
  /** Change against the previous period – green when positive, red when negative */
  delta?: number;
  /** One label per point; first, middle and last are shown on the axis */
  labels: string[];
  /** Longer labels for the tooltip header, e.g. "Wed, Mar 5" – falls back to labels */
  tooltipLabels?: string[];
  /** Lines with a label, a color and one value per label */
  series: KpiSeries[];
  /** Formats axis, tooltip and delta values – compact by default, e.g. 1.2k */
  format?: (n: number) => string;
  /** A list under the values of a point – the tooltip gets wider */
  tooltipList?: (index: number) => KpiTipList | null;
  /** Line under the chart */
  footer?: string;
  /** Point that stays highlighted while nobody hovers */
  defaultIndex?: number;
  /** Quiet text in the plot when there are no values, or only zeros (0% on a percent axis still draws) */
  emptyText?: string;
  /** Extra class on the card */
  className?: string;
};

/** Tooltip distance from the guide, and how far it may reach into the card's padding */
const GAP = 12;
const REACH = 16;

export function KpiChart({
  title,
  value,
  delta,
  labels: rawLabels,
  tooltipLabels,
  tooltipList,
  series: rawSeries,
  format,
  footer,
  defaultIndex,
  emptyText = "No data yet",
  className,
}: KpiChartProps) {
  const uid = useId();
  const titleId = `${uid}-title`;
  const fmt = (v: number) => {
    try {
      return (format ?? compact)(v);
    } catch {
      return compact(v);
    }
  };

  const labels = Array.isArray(rawLabels) ? rawLabels : [];
  const series = useMemo(() => (Array.isArray(rawSeries) ? rawSeries : []).filter((s) => s && Array.isArray(s.values)), [rawSeries]);
  const count = labels.length || Math.max(0, ...series.map((s) => s.values.length));
  const at = (s: KpiSeries, i: number) => {
    const v = s.values[i];
    return typeof v === "number" && Number.isFinite(v) ? v : null;
  };

  // The scale: three ticks (0, middle, top) on round numbers
  const scale = useMemo(() => {
    const all: number[] = [];
    for (const s of series)
      for (let i = 0; i < count; i++) {
        const v = s.values[i];
        if (typeof v === "number" && Number.isFinite(v)) all.push(v);
      }
    return { has: all.length > 0, zero: all.every((v) => v === 0), ...domain(all) };
  }, [series, count]);
  // A percent axis (the format ends in %) still draws a flat 0% line; anything else with only zeros reads as empty
  const percent = /%\s*$/.test(safe(() => (format ?? compact)(1)));
  const empty = count === 0 || !scale.has || (scale.zero && !percent);

  const xAt = (i: number) => (count <= 1 ? 0.5 : i / (count - 1));
  const yAt = (v: number) => 1 - (v - scale.lo) / (scale.hi - scale.lo || 1);

  /* ---------- Which point is shown ---------- */

  const plot = useRef<HTMLDivElement>(null);
  const tipBox = useRef<HTMLDivElement>(null);
  const root = useRef<HTMLElement>(null);
  const [width, setWidth] = useState(0);
  const [hover, setHover] = useState<number | null>(null);
  // Esc hides the tooltip – even the default point – until the next move
  const [hushed, setHushed] = useState(false);
  const dragging = useRef(false);
  const touched = useRef(false);

  const fallback = typeof defaultIndex === "number" && defaultIndex >= 0 && defaultIndex < count ? Math.floor(defaultIndex) : null;
  const index = empty || hushed ? null : hover !== null && hover < count ? hover : fallback;
  // The last shown point stays in the tooltip and under the dots while they fade out
  const [held, setHeld] = useState<number | null>(null);
  if (index !== null && index !== held) setHeld(index);
  const shownAt = index ?? (held !== null && held < count ? held : null);

  useLayoutEffect(() => {
    const el = plot.current;
    if (!el) return;
    setWidth(el.clientWidth);
    const ro = new ResizeObserver(() => setWidth(el.clientWidth));
    ro.observe(el);
    return () => ro.disconnect();
  }, [empty]);

  // Places the tooltip beside the guide – on the right while it fits, else on the left. Appearing snaps, moving glides
  const shown = useRef(false);
  useLayoutEffect(() => {
    const box = tipBox.current;
    const card = root.current;
    if (index === null || !box || !card || !width) {
      shown.current = false;
      return;
    }
    if (!shown.current) card.setAttribute("data-snap", "");
    const x = xAt(index) * width;
    const w = box.offsetWidth;
    const left = x + GAP + w <= width + REACH ? x + GAP : x - GAP - w;
    box.style.transform = `translate3d(${Math.round(left)}px, 0, 0)`;
    if (!shown.current) {
      void box.offsetWidth;
      const frame = requestAnimationFrame(() => card.removeAttribute("data-snap"));
      shown.current = true;
      return () => cancelAnimationFrame(frame);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [index, width, count]);

  // A tap elsewhere puts the tooltip away on touch screens
  useEffect(() => {
    if (hover === null || !touched.current) return;
    const down = (e: PointerEvent) => {
      if (!plot.current?.contains(e.target as Node)) setHover(null);
    };
    document.addEventListener("pointerdown", down, true);
    return () => document.removeEventListener("pointerdown", down, true);
  }, [hover]);

  const indexAt = (clientX: number) => {
    const el = plot.current;
    if (!el || count <= 1) return 0;
    const r = el.getBoundingClientRect();
    const t = (clientX - r.left) / (r.width || 1);
    return Math.min(count - 1, Math.max(0, Math.round(t * (count - 1))));
  };

  const onPointerDown = (e: ReactPointerEvent<HTMLDivElement>) => {
    if (empty) return;
    touched.current = e.pointerType !== "mouse";
    if (e.pointerType === "mouse") return;
    // Touch and pen: tap shows the point, dragging reads across the chart
    dragging.current = true;
    setHushed(false);
    setHover(indexAt(e.clientX));
    try {
      e.currentTarget.setPointerCapture(e.pointerId);
    } catch {
      /* capture is a nicety */
    }
  };
  const onPointerMove = (e: ReactPointerEvent<HTMLDivElement>) => {
    if (empty || (e.pointerType !== "mouse" && !dragging.current)) return;
    if (e.pointerType === "mouse") touched.current = false;
    setHushed(false);
    const i = indexAt(e.clientX);
    setHover((h) => (h === i ? h : i));
  };
  const endDrag = () => {
    dragging.current = false;
  };
  const onPointerLeave = (e: ReactPointerEvent<HTMLDivElement>) => {
    if (e.pointerType === "mouse") setHover(null);
  };

  const onKeyDown = (e: KeyboardEvent<HTMLDivElement>) => {
    if (empty || !count) return;
    let next: number | null = null;
    if (e.key === "ArrowRight" || e.key === "ArrowUp") next = index === null ? 0 : Math.min(count - 1, index + 1);
    else if (e.key === "ArrowLeft" || e.key === "ArrowDown") next = index === null ? count - 1 : Math.max(0, index - 1);
    else if (e.key === "Home") next = 0;
    else if (e.key === "End") next = count - 1;
    else if (e.key === "Escape" && index !== null) {
      e.preventDefault();
      setHover(null);
      setHushed(true);
      return;
    }
    if (next === null) return;
    e.preventDefault();
    touched.current = false;
    setHushed(false);
    setHover(next);
  };

  /* ---------- Drawing ---------- */

  const paths = useMemo(
    () =>
      series.map((s) => {
        let d = "";
        let pen = false;
        for (let i = 0; i < count; i++) {
          const v = at(s, i);
          if (v === null) {
            pen = false;
            continue;
          }
          const x = +(xAt(i) * 1000).toFixed(2);
          const y = +(yAt(v) * 1000).toFixed(2);
          d += `${pen ? "L" : "M"}${x} ${y}`;
          pen = true;
        }
        // A lone point still shows as a short dash
        return /^M[^L]*$/.test(d) ? `${d}h0.01` : d;
      }),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [series, count, scale.lo, scale.hi],
  );

  const ticks = [scale.hi, (scale.hi + scale.lo) / 2, scale.lo];
  const middle = count >= 3 ? Math.round((count - 1) / 2) : -1;
  const axisLabels = count ? [0, middle, count - 1].filter((i, k, a) => i >= 0 && a.indexOf(i) === k) : [];

  const rows = shownAt === null ? [] : series.map((s, k) => ({ s, k, v: at(s, shownAt) })).sort((a, b) => (b.v ?? -Infinity) - (a.v ?? -Infinity) || a.k - b.k);
  const header = shownAt === null ? "" : (tooltipLabels?.[shownAt] ?? labels[shownAt] ?? "");
  const list = shownAt === null || !tooltipList ? null : tooltipList(shownAt);
  const tone = typeof delta === "number" && Number.isFinite(delta) ? (delta > 0 ? "up" : delta < 0 ? "down" : "flat") : null;

  return (
    <section ref={root} className={["ui-kpic", className].filter(Boolean).join(" ")} aria-labelledby={titleId}>
      <style href="ui-kpi-chart-clean" precedence="default">
        {css}
      </style>
      <h3 className="ui-kpic__title" id={titleId} dir="auto">
        {title}
      </h3>
      <div className="ui-kpic__headline">
        <span className="ui-kpic__value" dir="auto">
          {value}
        </span>
        {tone && (
          <span className="ui-kpic__delta" data-tone={tone}>
            {tone === "up" ? "+" : tone === "down" ? "−" : ""}
            {fmt(Math.abs(delta as number))}
          </span>
        )}
      </div>

      <div className="ui-kpic__chart" data-empty={empty || undefined}>
        <div className="ui-kpic__axis" aria-hidden="true">
          {ticks.map((t, i) => (
            <span key={i} className="ui-kpic__tick">
              {empty ? "" : fmt(t)}
            </span>
          ))}
        </div>
        <div
          ref={plot}
          className="ui-kpic__plot"
          role="group"
          tabIndex={empty ? undefined : 0}
          aria-label={empty ? `${title} chart – ${emptyText}` : `${title} chart – use the arrow keys to read the values per point`}
          onPointerDown={onPointerDown}
          onPointerMove={onPointerMove}
          onPointerUp={endDrag}
          onPointerCancel={endDrag}
          onPointerLeave={onPointerLeave}
          onKeyDown={onKeyDown}
          onBlur={() => {
            setHover(null);
            setHushed(false);
          }}
        >
          <span className="ui-kpic__grid" aria-hidden="true">
            <i />
            <i />
            <i />
          </span>
          {empty ? (
            <p className="ui-kpic__empty">{emptyText}</p>
          ) : (
            <>
              <svg className="ui-kpic__lines" viewBox="0 0 1000 1000" preserveAspectRatio="none" aria-hidden="true">
                {paths.map((d, i) => (
                  <path key={i} d={d} style={{ d: `path("${d}")`, stroke: series[i].color }} />
                ))}
              </svg>
              <span className="ui-kpic__marks" data-on={index !== null || undefined} aria-hidden="true">
                <span className="ui-kpic__guide" style={{ left: `${xAt(shownAt ?? 0) * 100}%` }} />
                {series.map((s, i) => {
                  const v = shownAt === null ? null : at(s, shownAt);
                  return (
                    <span
                      key={i}
                      className="ui-kpic__dot"
                      data-off={v === null || undefined}
                      style={{ left: `${xAt(shownAt ?? 0) * 100}%`, top: `${yAt(v ?? scale.lo) * 100}%`, background: s.color }}
                    />
                  );
                })}
              </span>
            </>
          )}
          <div ref={tipBox} className="ui-kpic__tipbox">
            <div className="ui-kpic__tip" role="status" aria-live="polite" aria-atomic="true" data-on={index !== null || undefined} data-wide={tooltipList ? "" : undefined}>
              {shownAt !== null && (
                <>
                  <p className="ui-kpic__tip-head" dir="auto">
                    {header}
                  </p>
                  <ul className="ui-kpic__tip-rows">
                    {rows.map(({ s, k, v }) => (
                      <li key={k} className="ui-kpic__tip-row">
                        <span className="ui-kpic__key" style={{ background: s.color }} aria-hidden="true" />
                        <span className="ui-kpic__tip-label" dir="auto">
                          {s.label}
                        </span>
                        <span className="ui-kpic__tip-value">{v === null ? "–" : fmt(v)}</span>
                      </li>
                    ))}
                  </ul>
                  {list && (
                    <div className="ui-kpic__tip-list">
                      <p className="ui-kpic__tip-sub">
                        <span dir="auto">{list.head}</span>
                        {list.side && <span>{list.side}</span>}
                      </p>
                      {list.rows.length > 0 && (
                        <ul className="ui-kpic__tip-rows">
                          {list.rows.map((row, k) => (
                            <li key={k} className="ui-kpic__tip-row">
                              <span className="ui-kpic__tip-name">{row.label}</span>
                              <span className="ui-kpic__tip-label" dir="auto">
                                {row.note}
                              </span>
                              <span className="ui-kpic__tip-value">{row.value}</span>
                            </li>
                          ))}
                        </ul>
                      )}
                    </div>
                  )}
                </>
              )}
            </div>
          </div>
        </div>
        <div className="ui-kpic__x" aria-hidden="true">
          {axisLabels.map((i) => (
            <span
              key={i}
              className="ui-kpic__x-label"
              data-edge={count > 1 ? (i === 0 ? "start" : i === count - 1 ? "end" : undefined) : undefined}
              style={{ left: `${xAt(i) * 100}%` }}
            >
              {labels[i]}
            </span>
          ))}
        </div>
      </div>

      {footer && (
        <p className="ui-kpic__footer" dir="auto">
          {footer}
        </p>
      )}
    </section>
  );
}

/* ---------- Numbers ---------- */

const compactFormat = new Intl.NumberFormat("en-US", { notation: "compact", maximumFractionDigits: 1 });
/** 1234 → "1.2k", 2500000 → "2.5M" */
const compact = (n: number) => compactFormat.format(n).replace(/K$/, "k");

const safe = (f: () => string) => {
  try {
    return f();
  } catch {
    return "";
  }
};

const NICE = [1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10];
/** The smallest round step ≥ x: 2950 → 3000, 1400 → 1500 */
const niceStep = (x: number) => {
  if (!(x > 0)) return 1;
  const p = 10 ** Math.floor(Math.log10(x));
  return (NICE.find((m) => m * p >= x - 1e-9) ?? 10) * p;
};

/** A domain from 0 (or the lowest value, if negative) to a round top, split in two equal steps */
function domain(values: number[]) {
  const max = Math.max(0, ...values);
  const min = Math.min(0, ...values);
  if (max === min) return { lo: 0, hi: 1 };
  let step = niceStep((max - min) / 2);
  for (let guard = 0; guard < 12; guard++) {
    const lo = Math.floor(min / step + 1e-9) * step;
    if (lo + 2 * step >= max - 1e-9) return { lo, hi: lo + 2 * step };
    step = niceStep(step * 1.0001);
  }
  return { lo: min, hi: max };
}

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-kpic */
.ui-kpic {
  --ui-kpic-card: var(--aui-surface, #ffffff);
  --ui-kpic-strong: var(--aui-ink, #000000);
  --ui-kpic-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-kpic-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-kpic-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-kpic-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.4));
  --ui-kpic-line: var(--aui-border, rgba(0, 0, 0, 0.06));
  --ui-kpic-grid: rgba(0, 0, 0, 0.06);
  --ui-kpic-guide: rgba(0, 0, 0, 0.14);
  --ui-kpic-up: var(--aui-success, #1e8a4f);
  --ui-kpic-up-bg: color-mix(in srgb, var(--aui-green, #5fc88a) 12%, transparent);
  --ui-kpic-down: var(--aui-danger, #d92d20);
  --ui-kpic-down-bg: color-mix(in srgb, var(--aui-red, #f04438) 9%, transparent);
  --ui-kpic-flat-bg: rgba(0, 0, 0, 0.04);
  --ui-kpic-tip: var(--aui-surface, #ffffff);
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-kpic-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.06), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-kpic-tip-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 8px 24px -6px rgba(0, 0, 0, 0.14), 0 2px 6px -2px rgba(0, 0, 0, 0.06);
  --ui-kpic-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-kpic-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  --ui-kpic-plot: 124px;
  --ui-kpic-pad: 16px;
  box-sizing: border-box;
  container-type: inline-size;
  position: relative;
  width: 100%;
  max-width: 460px;
  min-width: 0;
  padding: 15px var(--ui-kpic-pad) 0;
  overflow: visible;
  border-radius: var(--aui-radius-lg, 10px);
  background: var(--ui-kpic-card);
  box-shadow: var(--aui-shadow-card, var(--ui-kpic-shadow));
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  color: var(--ui-kpic-ink);
  text-align: left;
  -webkit-font-smoothing: antialiased;
}
.ui-kpic *, .ui-kpic *::before, .ui-kpic *::after { box-sizing: border-box; }
:where(.ui-kpic) :is(p, h3, ul) { margin: 0; padding: 0; }

.ui-kpic__title { font-size: 14px; font-weight: 500; line-height: 20px; color: var(--ui-kpic-strong); overflow-wrap: anywhere; }
.ui-kpic__headline { display: flex; flex-wrap: wrap; align-items: center; column-gap: 8px; margin-top: 7px; }
.ui-kpic__value {
  font-size: 26px;
  font-weight: 500;
  line-height: 34px;
  letter-spacing: -0.02em;
  font-variant-numeric: tabular-nums;
  color: var(--ui-kpic-strong);
  white-space: nowrap;
}
/* The change: a small tinted pill */
.ui-kpic__delta {
  display: inline-flex;
  align-items: center;
  height: 20px;
  padding: 0 6px;
  border-radius: var(--aui-radius-sm, 5px);
  background: var(--ui-kpic-flat-bg);
  font-size: 12px;
  font-weight: 500;
  line-height: 16px;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
  color: var(--ui-kpic-text);
}
.ui-kpic__delta[data-tone="up"] { background: var(--ui-kpic-up-bg); color: var(--ui-kpic-up); }
.ui-kpic__delta[data-tone="down"] { background: var(--ui-kpic-down-bg); color: var(--ui-kpic-down); }

/* The chart: y labels on the left, the plot, x labels underneath */
.ui-kpic__chart {
  display: grid;
  grid-template-columns: auto minmax(0, 1fr);
  grid-template-rows: var(--ui-kpic-plot) auto;
  column-gap: 10px;
  margin-top: 20px;
}
.ui-kpic__axis {
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  min-width: 20px;
  font-size: 11px;
  line-height: 14px;
  color: var(--ui-kpic-faint);
  font-variant-numeric: tabular-nums;
}
.ui-kpic__tick { display: flex; align-items: center; height: 0; white-space: nowrap; }

.ui-kpic__plot {
  position: relative;
  height: var(--ui-kpic-plot);
  border-radius: 3px;
  outline: none;
  cursor: crosshair;
  touch-action: pan-y;
  -webkit-tap-highlight-color: transparent;
  -webkit-user-select: none;
  user-select: none;
}
/* Appearing snaps to the point; only moving between points glides */
.ui-kpic[data-snap] .ui-kpic__tipbox, .ui-kpic[data-snap] .ui-kpic__guide { transition: none; }
.ui-kpic[data-snap] .ui-kpic__dot { transition: scale 160ms var(--ui-kpic-ease), opacity 120ms ease; }
.ui-kpic__plot:focus-visible { box-shadow: 0 0 0 2px var(--ui-kpic-card), 0 0 0 4px var(--ui-kpic-focus); }
.ui-kpic__chart[data-empty] .ui-kpic__plot { cursor: default; }

.ui-kpic__grid { position: absolute; inset: 0; display: flex; flex-direction: column; justify-content: space-between; pointer-events: none; }
.ui-kpic__grid i { display: block; height: 1px; margin: -0.5px 0; background: var(--ui-kpic-grid); }

.ui-kpic__lines {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  overflow: visible;
  pointer-events: none;
  animation: ui-kpic-draw 1000ms var(--ui-kpic-ease) both;
}
.ui-kpic__lines path {
  fill: none;
  stroke-width: 1.25px;
  stroke-linecap: round;
  stroke-linejoin: round;
  vector-effect: non-scaling-stroke;
  transition: d 420ms var(--ui-kpic-ease);
}
@keyframes ui-kpic-draw {
  from { clip-path: inset(-12px 100% -12px -12px); }
  to { clip-path: inset(-12px -12px -12px -12px); }
}

/* Guide and dots glide between points – short and crisp */
.ui-kpic__marks { position: absolute; inset: 0; pointer-events: none; opacity: 0; transition: opacity 120ms ease; }
.ui-kpic__marks[data-on] { opacity: 1; }
.ui-kpic__guide {
  position: absolute;
  top: 0;
  bottom: 0;
  width: 1px;
  margin-left: -0.5px;
  background: var(--ui-kpic-guide);
  transition: left 200ms var(--ui-kpic-ease);
}
.ui-kpic__dot {
  position: absolute;
  width: 8px;
  height: 8px;
  margin: -4px 0 0 -4px;
  border-radius: 50%;
  box-shadow: 0 0 0 1.5px var(--ui-kpic-card);
  transition: left 200ms var(--ui-kpic-ease), top 200ms var(--ui-kpic-ease), scale 160ms var(--ui-kpic-ease), opacity 120ms ease;
}
.ui-kpic__marks:not([data-on]) .ui-kpic__dot { scale: 0.5; }
.ui-kpic__dot[data-off] { opacity: 0; }

/* The tooltip: a small flat card beside the guide, flipping sides near the edge */
.ui-kpic__tipbox {
  position: absolute;
  top: -8px;
  left: 0;
  z-index: 2;
  pointer-events: none;
  transition: transform 200ms var(--ui-kpic-ease);
}
.ui-kpic__tip {
  min-width: 152px;
  max-width: min(232px, 70cqw);
  padding: 6px 10px 6px;
  border-radius: calc(var(--aui-radius, 7px) + 1px);
  background: var(--ui-kpic-tip);
  box-shadow: var(--ui-kpic-tip-shadow);
  opacity: 0;
  visibility: hidden;
  transform: translateY(2px);
  transition: opacity 120ms ease, transform 160ms var(--ui-kpic-ease), visibility 0s linear 160ms;
}
.ui-kpic__tip[data-on] { opacity: 1; visibility: visible; transform: none; transition: opacity 120ms ease, transform 160ms var(--ui-kpic-ease), visibility 0s; }
.ui-kpic__tip-head {
  margin: 0 -10px 4px;
  padding: 0 10px 5px;
  border-bottom: 0.5px solid var(--ui-kpic-line);
  font-size: 13px;
  font-weight: 500;
  line-height: 20px;
  color: var(--ui-kpic-strong);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.ui-kpic__tip-rows { list-style: none; }
.ui-kpic__tip-row { display: flex; align-items: center; gap: 8px; height: 20px; font-size: 12.5px; line-height: 18px; }
.ui-kpic__key { flex: none; width: 8px; height: 8px; border-radius: 2px; }
.ui-kpic__tip-label { flex: 1; min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; color: var(--ui-kpic-text); }
.ui-kpic__tip-value { flex: none; margin-left: 12px; font-variant-numeric: tabular-nums; color: var(--ui-kpic-ink); }
/* The list under the values: a fixed width, so the tooltip does not change size from point to point */
.ui-kpic__tip[data-wide] { width: min(272px, 80cqw); min-width: 0; max-width: none; }
.ui-kpic__tip-list { margin: 5px -10px 0; padding: 5px 10px 0; border-top: 0.5px solid var(--ui-kpic-line); }
.ui-kpic__tip-sub { display: flex; justify-content: space-between; gap: 12px; font-size: 12px; line-height: 20px; color: var(--ui-kpic-muted); font-variant-numeric: tabular-nums; }
.ui-kpic__tip-sub span:first-child { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-kpic__tip-name {
  flex: none;
  max-width: 50%;
  overflow: hidden;
  white-space: nowrap;
  text-overflow: ellipsis;
  font-family: var(--aui-font-mono, ui-monospace, "SF Mono", Menlo, monospace);
  font-size: 11.5px;
  color: var(--ui-kpic-ink);
}
.ui-kpic__tip-name:empty { display: none; }

.ui-kpic__empty {
  position: absolute;
  inset: 0;
  display: grid;
  place-items: center;
  font-size: 13px;
  color: var(--ui-kpic-muted);
  animation: ui-kpic-in 260ms var(--ui-kpic-ease) both;
}
@keyframes ui-kpic-in { from { opacity: 0; transform: translateY(3px); } }

.ui-kpic__x { position: relative; grid-column: 2; height: 16px; margin-top: 8px; font-size: 11.5px; line-height: 16px; color: var(--ui-kpic-muted); }
.ui-kpic__x-label { position: absolute; top: 0; translate: -50% 0; white-space: nowrap; }
.ui-kpic__x-label[data-edge="start"] { translate: 0 0; }
.ui-kpic__x-label[data-edge="end"] { translate: -100% 0; }

/* The footer: a quiet row under a hairline, edge to edge */
.ui-kpic__footer {
  margin: 12px calc(var(--ui-kpic-pad) * -1) 0;
  padding: 8px var(--ui-kpic-pad) 9px;
  border-top: 0.5px solid var(--ui-kpic-line);
  font-size: 13px;
  line-height: 20px;
  color: var(--ui-kpic-muted);
  overflow-wrap: anywhere;
}
.ui-kpic > .ui-kpic__chart:last-child { margin-bottom: 14px; }

/* Narrow cards (phones) */
@container (max-width: 340px) {
  .ui-kpic__value { font-size: 23px; line-height: 30px; }
  .ui-kpic__chart { margin-top: 16px; column-gap: 8px; }
}
@container (max-width: 300px) {
  .ui-kpic { --ui-kpic-pad: 14px; --ui-kpic-plot: 108px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-kpic__lines, .ui-kpic__empty { animation: none; }
  .ui-kpic__plot *, .ui-kpic__lines path { transition: none !important; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-kpic {
  --ui-kpic-card: var(--aui-surface, #1c1c1e);
  --ui-kpic-strong: var(--aui-ink, #ffffff);
  --ui-kpic-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-kpic-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-kpic-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-kpic-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.4));
  --ui-kpic-line: var(--aui-border, rgba(255, 255, 255, 0.08));
  --ui-kpic-grid: rgba(255, 255, 255, 0.08);
  --ui-kpic-guide: rgba(255, 255, 255, 0.18);
  --ui-kpic-up: var(--aui-green, #5fc88a);
  --ui-kpic-up-bg: color-mix(in srgb, var(--aui-green, #5fc88a) 14%, transparent);
  --ui-kpic-down: #ff7b70;
  --ui-kpic-down-bg: color-mix(in srgb, var(--aui-red, #ff6b5f) 16%, transparent);
  --ui-kpic-flat-bg: rgba(255, 255, 255, 0.06);
  --ui-kpic-tip: #232326;
  --ui-kpic-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-kpic-tip-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.12), 0 12px 28px -8px rgba(0, 0, 0, 0.7);
  --ui-kpic-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
`;
