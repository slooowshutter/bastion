"use client";

import {
  useEffect,
  useId,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  useSyncExternalStore,
  type CSSProperties,
  type KeyboardEvent,
  type ReactNode,
} from "react";

/*
 * Compact Breakdown (clean style) – one total split into its parts in one flat card: the big number, a tinted change
 * pill, a slim stacked bar, the parts ranked by value and a quiet footer row under a hairline, in a single
 * self-contained file.
 * Switching the period rolls every number to its new value in one shared tween, so the total, the rows and the bar move
 * in step; the bar keeps each part's place and color and only glides to the new widths, rows slide to their new rank
 * and a part that is gone folds away. Hovering or focusing a part dims the others, lifts its segment and rolls the big
 * number to that part. The styles are injected below, so no extra files are needed.
 */

export type BreakdownItem = {
  /** Stable key across periods – give one when labels can change */
  id?: string;
  label: string;
  /** Raw number – formatting happens in `format`, so rolling values stay smooth */
  value: number;
  /** Any CSS color – without one the part gets a shade of the accent, then grays, and keeps it */
  color?: string;
};

export type BreakdownPeriod = { id: string; label: string };

export type CompactBreakdownProps = {
  /** The parts of the shown period – the list ranks them by value */
  items: BreakdownItem[];
  /** Heading of the card */
  title?: string;
  /** Options of the period switch – no switch when left out */
  periods?: BreakdownPeriod[];
  /** Controlled period id */
  period?: string;
  /** Starting period when uncontrolled – defaults to the first period */
  defaultPeriod?: string;
  /** Called with the new period – pass the matching items and delta back in */
  onPeriodChange?: (id: string) => void;
  /** Change against the previous period in percent (12.4 or -3) – a small green or red pill next to the total */
  delta?: number;
  /** Formats every value – the total, the rows and the hovered part. Defaults to whole numbers with separators */
  format?: (value: number) => string;
  /** Line under the big number while nothing is hovered */
  totalLabel?: string;
  /** Replaces the "Largest: <part>" line on the gray tray; null hides it */
  footer?: ReactNode | null;
  /** Extra class on the root */
  className?: string;
};

type Part = { key: string; label: string; value: number; color?: string };

/** Length of a roll: a new period, and the big number following the hover */
const ROLL = 720;
const FOLLOW = 380;
const HEAD = "\u241fhead";

export function CompactBreakdown({
  items,
  title = "Breakdown",
  periods,
  period,
  defaultPeriod,
  onPeriodChange,
  delta,
  format,
  totalLabel = "Total",
  footer,
  className,
}: CompactBreakdownProps) {
  const uid = useId();
  const titleId = `${uid}-title`;
  const fmt = (n: number) => {
    try {
      return (format ?? whole)(n);
    } catch {
      return whole(n);
    }
  };

  /* ---------- Parts: keyed, ranked, with a fixed place and shade from the first time they show up ---------- */

  const parts = useMemo<Part[]>(() => {
    const seen = new Set<string>();
    const out: Part[] = [];
    for (const it of Array.isArray(items) ? items : []) {
      if (!it || it.label == null) continue;
      const key = String(it.id ?? it.label);
      if (seen.has(key)) continue;
      seen.add(key);
      out.push({ key, label: String(it.label), value: Number.isFinite(it.value) ? Math.max(0, it.value) : 0, color: it.color });
    }
    return out;
  }, [items]);

  // Every part keeps the place and shade it got the first time it showed up
  const keys = parts.map((p) => p.key).join("\u241e");
  const [seen, setSeen] = useState<string[]>(() => parts.map((p) => p.key));
  const fresh = parts.filter((p) => !seen.includes(p.key)).map((p) => p.key);
  const known = fresh.length ? [...seen, ...fresh] : seen;
  if (fresh.length) setSeen(known);
  const place = (key: string) => Math.max(0, known.indexOf(key));

  const ranked = [...parts].sort((a, b) => b.value - a.value || place(a.key) - place(b.key));
  const total = parts.reduce((s, p) => s + p.value, 0);

  // Parts that left the period stay a moment: their value rolls to zero while the row folds away
  const [last, setLast] = useState({ keys, parts });
  const [ghosts, setGhosts] = useState<Part[]>([]);
  if (last.keys !== keys) {
    const now = new Set(parts.map((p) => p.key));
    const gone = last.parts.filter((p) => !now.has(p.key));
    setLast({ keys, parts });
    setGhosts((g) => [...g.filter((x) => !now.has(x.key) && !gone.some((o) => o.key === x.key)), ...gone]);
  }
  useEffect(() => {
    if (!ghosts.length) return;
    const leaving = ghosts.map((g) => g.key);
    const t = window.setTimeout(() => setGhosts((g) => g.filter((x) => !leaving.includes(x.key))), ROLL + 40);
    return () => clearTimeout(t);
  }, [ghosts]);

  /* ---------- Hover and focus ---------- */

  const [hot, setHot] = useState<string | null>(null);
  const hotPart = hot ? parts.find((p) => p.key === hot) : undefined;

  /* ---------- One shared tween for every number ---------- */

  const root = useRef<HTMLDivElement>(null);
  const [inView, setInView] = useState(false);
  useEffect(() => {
    const el = root.current;
    if (!el) return;
    // Counts up once it scrolls into view – and settles after a moment anyway, so no card is ever left at zero
    const fallback = window.setTimeout(() => setInView(true), 1200);
    if (typeof IntersectionObserver === "undefined") return () => clearTimeout(fallback);
    const io = new IntersectionObserver(([e]) => e.isIntersecting && (setInView(true), io.disconnect()), { threshold: 0.2 });
    io.observe(el);
    return () => {
      io.disconnect();
      clearTimeout(fallback);
    };
  }, []);

  const targets: Record<string, number> = { [HEAD]: hotPart ? hotPart.value : total };
  for (const p of parts) targets[p.key] = p.value;
  for (const g of ghosts) if (!(g.key in targets)) targets[g.key] = 0;
  const shown = useRoll(targets, inView);

  const value = (key: string) => shown[key] ?? 0;
  const live = [...parts, ...ghosts.filter((g) => !parts.some((p) => p.key === g.key))];
  const rolledTotal = live.reduce((s, p) => s + value(p.key), 0);
  const share = (v: number, of: number) => (of > 0 ? Math.round((v / of) * 100) : 0);
  const color = (p: Part) => p.color ?? `var(--ui-cbdc-c${Math.min(place(p.key), SHADES - 1)})`;

  /* ---------- Rows slide to their new rank ---------- */

  const list = useRef<HTMLOListElement>(null);
  const tops = useRef(new Map<string, number>());
  const order = ranked.map((p) => p.key).join("\u241e");
  const reduce = useReducedMotion();
  useLayoutEffect(() => {
    const next = new Map<string, number>();
    list.current?.querySelectorAll<HTMLElement>(":scope > [data-key]").forEach((el) => {
      const key = el.dataset.key ?? "";
      const top = el.offsetTop;
      next.set(key, top);
      const before = tops.current.get(key);
      if (!reduce && before !== undefined && before !== top && typeof el.animate === "function") {
        el.animate([{ transform: `translateY(${before - top}px)` }, { transform: "translateY(0)" }], {
          duration: 560,
          easing: "cubic-bezier(0.22, 1, 0.36, 1)",
        });
      }
    });
    tops.current = next;
  }, [order, ghosts.length, reduce]);

  /* ---------- Period switch ---------- */

  const options = (Array.isArray(periods) ? periods : []).filter((p) => p && p.id != null);
  const [ownPeriod, setOwnPeriod] = useState(() => defaultPeriod ?? options[0]?.id);
  const current = period !== undefined ? period : ownPeriod;
  const pick = (id: string) => {
    if (id === current) return;
    if (period === undefined) setOwnPeriod(id);
    onPeriodChange?.(id);
  };

  const tone = typeof delta === "number" && Number.isFinite(delta) ? (delta > 0 ? "up" : delta < 0 ? "down" : "flat") : null;
  const change = tone ? `${+Math.abs(delta as number).toFixed(1)}%` : "";
  const largest = ranked[0];
  const footLine =
    footer === undefined ? (
      largest ? (
        <>
          Largest: <strong dir="auto">{largest.label}</strong>
        </>
      ) : null
    ) : (
      footer
    );
  const summary = `${totalLabel} ${fmt(total)}${tone ? `, ${tone === "up" ? "up" : tone === "down" ? "down" : "unchanged"} ${change} against the previous period` : ""}`;

  return (
    <div ref={root} className={["ui-cbdc", className].filter(Boolean).join(" ")} role="group" aria-labelledby={titleId} data-hot={hotPart ? "" : undefined}>
      <style href="ui-compact-breakdown-clean" precedence="default">
        {css}
      </style>
      <div className="ui-cbdc__card">
        <div className="ui-cbdc__head">
          <h3 className="ui-cbdc__title" id={titleId} dir="auto">
            {title}
          </h3>
          {options.length > 0 && <PeriodSwitch options={options} value={current} onPick={pick} label={`${title} period`} />}
        </div>

        <div className="ui-cbdc__total">
          <span className="ui-cbdc__big" aria-hidden="true">
            {fmt(value(HEAD))}
          </span>
          {tone && (
            <span key={current ?? "delta"} className="ui-cbdc__delta" data-tone={tone} aria-hidden="true">
              {tone !== "flat" && <Arrow down={tone === "down"} />}
              {change}
            </span>
          )}
        </div>
        <p className="ui-cbdc__sub" aria-hidden="true">
          {hotPart ? (
            <span key={hotPart.key} className="ui-cbdc__sub-part">
              <i className="ui-cbdc__dot" style={{ background: color(hotPart) }} />
              <span className="ui-cbdc__sub-label" dir="auto">
                {hotPart.label}
              </span>
              <span className="ui-cbdc__sub-share">· {share(hotPart.value, total)}%</span>
            </span>
          ) : (
            <span key="total" className="ui-cbdc__sub-part" dir="auto">
              {totalLabel}
            </span>
          )}
        </p>
        <p className="ui-cbdc__sr" aria-live="polite">
          {summary}
        </p>

        <div className="ui-cbdc__bar" aria-hidden="true">
          {
            [...live]
              .sort((a, b) => place(a.key) - place(b.key))
              .reduce<{ left: number; el: ReactNode[] }>(
                (acc, p) => {
                  const w = rolledTotal > 0 ? (value(p.key) / rolledTotal) * 100 : 0;
                  acc.el.push(
                    <span
                      key={p.key}
                      className="ui-cbdc__seg"
                      data-hot={hot === p.key || undefined}
                      style={{ left: `${acc.left}%`, width: `max(0px, calc(${w}% - 2px))`, background: color(p) } as CSSProperties}
                      onPointerEnter={() => parts.some((x) => x.key === p.key) && setHot(p.key)}
                      onPointerLeave={() => setHot((h) => (h === p.key ? null : h))}
                    />,
                  );
                  acc.left += w;
                  return acc;
                },
                { left: 0, el: [] },
              ).el
          }
        </div>

        <ol ref={list} className="ui-cbdc__rows">
          {[...ranked, ...ghosts.filter((g) => !parts.some((p) => p.key === g.key))].map((p) => {
            const gone = !parts.some((x) => x.key === p.key);
            return (
              <li
                key={p.key}
                data-key={p.key}
                className="ui-cbdc__row"
                data-gone={gone || undefined}
                data-hot={hot === p.key || undefined}
                tabIndex={gone ? -1 : 0}
                inert={gone || undefined}
                onPointerEnter={() => !gone && setHot(p.key)}
                onPointerLeave={() => setHot((h) => (h === p.key ? null : h))}
                onFocus={() => !gone && setHot(p.key)}
                onBlur={() => setHot((h) => (h === p.key ? null : h))}
              >
                <div className="ui-cbdc__fold">
                  <div className="ui-cbdc__row-inner">
                    <i className="ui-cbdc__dot" style={{ background: color(p) }} aria-hidden="true" />
                    <span className="ui-cbdc__label" dir="auto">
                      {p.label}
                    </span>
                    <span className="ui-cbdc__value" aria-hidden="true">
                      {fmt(value(p.key))}
                    </span>
                    <span className="ui-cbdc__share" aria-hidden="true">
                      {share(value(p.key), rolledTotal)}%
                    </span>
                    <span className="ui-cbdc__sr">{`: ${fmt(p.value)}, ${share(p.value, total)}%`}</span>
                  </div>
                </div>
              </li>
            );
          })}
        </ol>
      </div>
      {footLine != null && footLine !== false && (
        <div className="ui-cbdc__foot" dir="auto">
          {footLine}
        </div>
      )}
    </div>
  );
}

/* ---------- Period switch: a radiogroup with one tab stop and a sliding pill ---------- */

function PeriodSwitch({ options, value, onPick, label }: { options: BreakdownPeriod[]; value?: string; onPick: (id: string) => void; label: string }) {
  const track = useRef<HTMLDivElement>(null);
  const pill = useRef<HTMLSpanElement>(null);
  const active = options.findIndex((o) => o.id === value);
  const stop = active >= 0 ? active : 0;

  const placePill = (glide: boolean) => {
    const t = track.current;
    const p = pill.current;
    const btn = t?.children[active + 1] as HTMLElement | undefined;
    if (!t || !p) return;
    if (!btn || active < 0) {
      p.style.opacity = "0";
      return;
    }
    if (!glide) p.style.transition = "none";
    p.style.opacity = "1";
    p.style.transform = `translateX(${btn.offsetLeft}px)`;
    p.style.width = `${btn.offsetWidth}px`;
    if (!glide) {
      void p.offsetWidth;
      p.style.transition = "";
    }
  };

  const placed = useRef(false);
  useLayoutEffect(() => {
    placePill(placed.current);
    placed.current = true;
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [active, options.length]);
  useEffect(() => {
    const t = track.current;
    if (!t || typeof ResizeObserver === "undefined") return;
    const ro = new ResizeObserver(() => placePill(false));
    ro.observe(t);
    return () => ro.disconnect();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [active]);

  const onKeyDown = (e: KeyboardEvent<HTMLDivElement>) => {
    const n = options.length;
    let i = -1;
    if (e.key === "ArrowRight" || e.key === "ArrowDown") i = (stop + 1) % n;
    else if (e.key === "ArrowLeft" || e.key === "ArrowUp") i = (stop - 1 + n) % n;
    else if (e.key === "Home") i = 0;
    else if (e.key === "End") i = n - 1;
    if (i < 0) return;
    e.preventDefault();
    onPick(options[i].id);
    (track.current?.children[i + 1] as HTMLElement | undefined)?.focus();
  };

  return (
    <div ref={track} className="ui-cbdc__switch" role="radiogroup" aria-label={label} onKeyDown={onKeyDown}>
      <span ref={pill} className="ui-cbdc__pill" aria-hidden="true" />
      {options.map((o, i) => (
        <button
          key={o.id}
          type="button"
          role="radio"
          className="ui-cbdc__opt"
          aria-checked={i === active}
          data-active={i === active || undefined}
          tabIndex={i === stop ? 0 : -1}
          onClick={() => onPick(o.id)}
        >
          {o.label}
        </button>
      ))}
    </div>
  );
}

/* ---------- Numbers ---------- */

const wholeFormat = new Intl.NumberFormat("en-US", { maximumFractionDigits: 0 });
/** 16900.4 → "16,900" */
const whole = (n: number) => wholeFormat.format(Math.round(n));
const ease = (t: number) => 1 - Math.pow(1 - t, 3);

const motionQuery = "(prefers-reduced-motion: reduce)";
/** Follows the reduced-motion setting live */
function useReducedMotion() {
  return useSyncExternalStore(
    (onChange) => {
      const mq = matchMedia(motionQuery);
      mq.addEventListener("change", onChange);
      return () => mq.removeEventListener("change", onChange);
    },
    () => matchMedia(motionQuery).matches,
    () => false,
  );
}

/**
 * Rolls a set of numbers to their targets in one frame loop, so everything that reads them moves in step.
 * Only the hovered headline changed → a short roll; anything else → the full one. Starts from zero on first view;
 * with reduced motion the targets show at once.
 */
function useRoll(targets: Record<string, number>, start: boolean) {
  const reduce = useReducedMotion();
  const [shown, setShown] = useState<Record<string, number>>({});
  const latest = useRef<Record<string, number>>({});
  const last = useRef<Record<string, number>>({});
  const signature = JSON.stringify(targets);

  useEffect(() => {
    if (!start || reduce) return;
    const to: Record<string, number> = JSON.parse(signature);
    const from = { ...latest.current };
    const onlyHead = Object.keys(last.current).length > 0 && Object.keys(to).every((k) => k === HEAD || last.current[k] === to[k]);
    last.current = to;
    const ms = onlyHead ? FOLLOW : ROLL;
    const t0 = performance.now();
    let frame = 0;
    const tick = (now: number) => {
      const t = Math.min(1, (now - t0) / ms);
      const k = ease(t);
      const next: Record<string, number> = {};
      for (const key in to) {
        const a = from[key] ?? 0;
        next[key] = a + (to[key] - a) * k;
      }
      latest.current = next;
      setShown(next);
      if (t < 1) frame = requestAnimationFrame(tick);
    };
    frame = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(frame);
  }, [signature, start, reduce]);

  return reduce ? targets : shown;
}

const Arrow = ({ down }: { down: boolean }) => (
  <svg viewBox="0 0 12 12" width="12" height="12" aria-hidden="true" style={down ? { transform: "rotate(180deg)" } : undefined}>
    <path d="M6 10V2.5M2.75 5.5 6 2.25 9.25 5.5" fill="none" stroke="currentColor" strokeWidth="1.4" strokeLinecap="round" strokeLinejoin="round" />
  </svg>
);

/** Shades of the accent, then grays – every part keeps the shade it got first */
const SHADES = 7;

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-cbdc */
.ui-cbdc {
  --ui-cbdc-card: var(--aui-surface, #ffffff);
  --ui-cbdc-strong: var(--aui-ink, #000000);
  --ui-cbdc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-cbdc-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-cbdc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-cbdc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.4));
  --ui-cbdc-line: var(--aui-border, rgba(0, 0, 0, 0.06));
  --ui-cbdc-wash: var(--aui-subtle, rgba(0, 0, 0, 0.03));
  --ui-cbdc-fill: rgba(0, 0, 0, 0.06);
  --ui-cbdc-up: var(--aui-success, #1e8a4f);
  --ui-cbdc-up-bg: color-mix(in srgb, var(--aui-green, #5fc88a) 12%, transparent);
  --ui-cbdc-down: var(--aui-danger, #d92d20);
  --ui-cbdc-down-bg: color-mix(in srgb, var(--aui-red, #f04438) 8%, transparent);
  --ui-cbdc-flat-bg: rgba(0, 0, 0, 0.04);
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-cbdc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.06), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-cbdc-shadow-hover: 0 0 0 0.5px rgba(0, 0, 0, 0.1), 0 1px 1px -1px rgba(0, 0, 0, 0.12), 0 1px 3px 0 rgba(0, 0, 0, 0.07);
  --ui-cbdc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-cbdc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  --ui-cbdc-c0: #3c85e9;
  --ui-cbdc-c1: #7faff0;
  --ui-cbdc-c2: #adccf6;
  --ui-cbdc-c3: #d1e2fa;
  --ui-cbdc-c4: #dbdbdb;
  --ui-cbdc-c5: #e6e6e6;
  --ui-cbdc-c6: #cbcbcb;
  --ui-cbdc-row: 32px;
  box-sizing: border-box;
  container-type: inline-size;
  width: 100%;
  max-width: 360px;
  min-width: 0;
  overflow: hidden;
  border-radius: var(--aui-radius-lg, 10px);
  background: var(--ui-cbdc-card);
  box-shadow: var(--aui-shadow-card, var(--ui-cbdc-shadow));
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  color: var(--ui-cbdc-ink);
  text-align: left;
  -webkit-font-smoothing: antialiased;
}
.ui-cbdc *, .ui-cbdc *::before, .ui-cbdc *::after { box-sizing: border-box; }
:where(.ui-cbdc) :is(p, h3, ol) { margin: 0; padding: 0; }
:where(.ui-cbdc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
.ui-cbdc__sr { position: absolute; width: 1px; height: 1px; margin: -1px; overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; }

.ui-cbdc__card { position: relative; padding: 16px 16px 10px; }

.ui-cbdc__head { display: flex; align-items: center; justify-content: space-between; gap: 12px; min-height: 28px; }
.ui-cbdc__title { min-width: 0; overflow: hidden; font-size: 14px; font-weight: 500; line-height: 20px; white-space: nowrap; text-overflow: ellipsis; color: var(--ui-cbdc-strong); }

/* Period switch: separate chips on hairlines, a gray fill slides to the chosen one */
.ui-cbdc__switch { position: relative; display: inline-flex; flex: none; gap: 4px; }
.ui-cbdc__pill {
  position: absolute;
  top: 0;
  bottom: 0;
  left: 0;
  width: 0;
  border-radius: calc(var(--aui-radius, 7px) - 1px);
  background: var(--ui-cbdc-fill);
  opacity: 0;
  pointer-events: none;
  transition: transform 220ms var(--ui-cbdc-ease), width 220ms var(--ui-cbdc-ease), opacity 120ms ease;
}
.ui-cbdc__opt {
  position: relative;
  z-index: 1;
  height: 28px;
  min-width: 34px;
  padding: 0 9px;
  border-radius: calc(var(--aui-radius, 7px) - 1px);
  box-shadow: var(--ui-cbdc-shadow);
  font-size: 13px;
  font-weight: 500;
  line-height: 20px;
  font-variant-numeric: tabular-nums;
  color: var(--ui-cbdc-text);
  white-space: nowrap;
  transition: color 90ms ease, box-shadow 90ms ease, background-color 90ms ease;
}
.ui-cbdc__opt[data-active] { color: var(--ui-cbdc-strong); box-shadow: none; }
@media (hover: hover) { .ui-cbdc__opt:not([data-active]):hover { background: var(--ui-cbdc-wash); box-shadow: var(--ui-cbdc-shadow-hover); } }
.ui-cbdc__opt:focus-visible { outline: 2px solid var(--ui-cbdc-focus); outline-offset: 1px; }

/* The total */
.ui-cbdc__total { display: flex; align-items: center; gap: 8px; min-width: 0; margin-top: 14px; }
.ui-cbdc__big {
  font-size: 24px;
  font-weight: 500;
  line-height: 30px;
  letter-spacing: -0.02em;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
  color: var(--ui-cbdc-strong);
}
.ui-cbdc__delta {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  height: 20px;
  padding: 0 6px 0 4px;
  border-radius: var(--aui-radius-sm, 5px);
  background: var(--ui-cbdc-flat-bg);
  font-size: 12px;
  font-weight: 500;
  line-height: 16px;
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
  color: var(--ui-cbdc-text);
  animation: ui-cbdc-pop 320ms var(--ui-cbdc-ease) both;
  transition: opacity 160ms ease, scale 160ms var(--ui-cbdc-ease);
}
.ui-cbdc__delta[data-tone="up"] { background: var(--ui-cbdc-up-bg); color: var(--ui-cbdc-up); }
.ui-cbdc__delta[data-tone="down"] { background: var(--ui-cbdc-down-bg); color: var(--ui-cbdc-down); }
.ui-cbdc__delta svg { display: block; flex: none; }
.ui-cbdc[data-hot] .ui-cbdc__delta { opacity: 0; scale: 0.92; }

.ui-cbdc__sub { display: flex; height: 16px; min-width: 0; margin-top: 1px; font-size: 12px; line-height: 16px; color: var(--ui-cbdc-muted); }
.ui-cbdc__sub-part { display: inline-flex; align-items: center; gap: 6px; min-width: 0; animation: ui-cbdc-in 200ms var(--ui-cbdc-ease) both; }
.ui-cbdc__sub-label { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-cbdc__sub-share { flex: none; margin-left: -2px; }
.ui-cbdc__sub .ui-cbdc__dot { width: 6px; height: 6px; }

/* The bar: every part keeps its place; widths glide with the numbers */
.ui-cbdc__bar { position: relative; height: 6px; margin: 16px -1px 10px; }
.ui-cbdc__seg {
  position: absolute;
  top: 0;
  height: 6px;
  margin-left: 1px;
  border-radius: 2px;
  transition: opacity 160ms ease, transform 200ms var(--ui-cbdc-ease), background-color 240ms ease;
}
.ui-cbdc[data-hot] .ui-cbdc__seg:not([data-hot]) { opacity: 0.3; }
.ui-cbdc__seg[data-hot] { transform: scaleY(1.5); }

/* The rows: ranked by value */
.ui-cbdc__rows { list-style: none; }
.ui-cbdc__row { display: grid; grid-template-rows: 1fr; margin: 0 -8px; border-radius: calc(var(--aui-radius, 7px) - 1px); outline: none; transition: grid-template-rows 380ms var(--ui-cbdc-ease), opacity 220ms ease, background-color 90ms ease; }
.ui-cbdc__row[data-gone] { grid-template-rows: 0fr; opacity: 0; }
.ui-cbdc__row[data-hot] { background: var(--ui-cbdc-wash); }
.ui-cbdc__row:focus-visible { box-shadow: inset 0 0 0 2px var(--ui-cbdc-focus); }
.ui-cbdc__fold { min-height: 0; overflow: hidden; }
.ui-cbdc__row-inner {
  display: flex;
  align-items: center;
  gap: 10px;
  height: var(--ui-cbdc-row);
  padding: 0 8px;
  cursor: default;
  transition: opacity 160ms ease;
}
.ui-cbdc[data-hot] .ui-cbdc__row:not([data-hot]) .ui-cbdc__row-inner { opacity: 0.4; }
.ui-cbdc__dot { display: block; flex: none; width: 7px; height: 7px; border-radius: 1.5px; transition: background-color 240ms ease; }
.ui-cbdc__label { flex: 1; min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; color: var(--ui-cbdc-ink); }
.ui-cbdc__value { flex: none; font-weight: 500; font-variant-numeric: tabular-nums; white-space: nowrap; color: var(--ui-cbdc-strong); }
.ui-cbdc__share { flex: none; width: 34px; text-align: right; font-size: 12px; font-variant-numeric: tabular-nums; color: var(--ui-cbdc-muted); }

/* The footer row under a hairline */
.ui-cbdc__foot {
  min-width: 0;
  padding: 10px 16px 11px;
  overflow: hidden;
  border-top: 0.5px solid var(--ui-cbdc-line);
  font-size: 12.5px;
  line-height: 18px;
  white-space: nowrap;
  text-overflow: ellipsis;
  color: var(--ui-cbdc-muted);
}
.ui-cbdc__foot strong { font-weight: 500; color: var(--ui-cbdc-strong); }

@keyframes ui-cbdc-pop { 0% { opacity: 0; scale: 0.75; } 65% { opacity: 1; scale: 1.04; } 100% { scale: 1; } }
@keyframes ui-cbdc-in { from { opacity: 0; transform: translateY(2px); } }

/* Narrow: the share column goes, the values stay */
@container (max-width: 250px) {
  .ui-cbdc__share { display: none; }
  .ui-cbdc__head { flex-wrap: wrap; row-gap: 8px; }
  .ui-cbdc__card { padding: 14px 14px 8px; }
  .ui-cbdc__foot { padding-inline: 14px; }
  .ui-cbdc__big { font-size: 21px; line-height: 28px; }
}
/* Touch screens: taller rows and period options */
@media (pointer: coarse) {
  .ui-cbdc { --ui-cbdc-row: 40px; }
  .ui-cbdc__opt { height: 34px; padding: 0 12px; }
}
@media (prefers-reduced-motion: reduce) {
  .ui-cbdc *, .ui-cbdc *::before, .ui-cbdc *::after { animation: none !important; transition: none !important; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-cbdc {
  --ui-cbdc-card: var(--aui-surface, #1c1c1e);
  --ui-cbdc-strong: var(--aui-ink, #ffffff);
  --ui-cbdc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-cbdc-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-cbdc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-cbdc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.4));
  --ui-cbdc-line: var(--aui-border, rgba(255, 255, 255, 0.08));
  --ui-cbdc-wash: var(--aui-subtle, rgba(255, 255, 255, 0.04));
  --ui-cbdc-fill: rgba(255, 255, 255, 0.09);
  --ui-cbdc-up: var(--aui-green, #5fc88a);
  --ui-cbdc-up-bg: color-mix(in srgb, var(--aui-green, #5fc88a) 15%, transparent);
  --ui-cbdc-down: #ff7b70;
  --ui-cbdc-down-bg: color-mix(in srgb, var(--aui-red, #ff6b5f) 16%, transparent);
  --ui-cbdc-flat-bg: rgba(255, 255, 255, 0.06);
  --ui-cbdc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-cbdc-shadow-hover: 0 0 0 0.5px rgba(255, 255, 255, 0.16), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-cbdc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
  --ui-cbdc-c0: #4fb0fe;
  --ui-cbdc-c1: #3b62a9;
  --ui-cbdc-c2: #304978;
  --ui-cbdc-c3: #27354f;
  --ui-cbdc-c4: #404042;
  --ui-cbdc-c5: #343436;
  --ui-cbdc-c6: #4c4c4f;
}
`;
