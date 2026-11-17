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
  type PointerEvent as ReactPointerEvent,
} from "react";

/*
 * Usage Meter (clean style) – plan usage and AI credits in a single self-contained file: a stacked credits meter by
 * category with its legend, a daily sparkline, thin meters for plan limits (seats, storage, unlimited projects) and a
 * button that speaks up near the limit – one flat card on hairlines, with the state and the button in a footer row.
 * On first view the bar fills from zero while every number counts up in one frame loop; switching periods rolls the
 * numbers and glides the parts to their new widths, and a category that drops out shrinks away while its legend row
 * folds. Near the limit a dot pops in (amber running low, red at the limit) and the button turns solid with a gentle
 * nudge. The styles are injected below, so no extra files are needed.
 */

export type UsagePart = {
  label: string;
  value: number;
  /** Any CSS color – without one the part gets a shade of the accent, then grays, and keeps it across periods */
  color?: string;
};

export type UsageLimit = {
  label: string;
  used: number;
  /** Leave out (or null) for unlimited – shown as "of ∞" on a striped track */
  total?: number | null;
  /** e.g. "GB" */
  unit?: string;
  /** Decimals of the used value – defaults to the decimals it comes with */
  decimals?: number;
};

export type UsageDay = {
  label: string;
  /** null for days still to come – shown as flat stubs */
  value: number | null;
};

export type UsagePeriod = { id: string; label: string };

export type UsageState = "ok" | "warn" | "limit";

export type UsageMeterProps = {
  /** Credits included in the plan – the bar's full width */
  total: number;
  /** What the credits went into in the shown period */
  used: UsagePart[];
  /** Thin meters below, e.g. seats and storage */
  limits?: UsageLimit[];
  /** Options of the period switch; no switch when left out */
  periods?: UsagePeriod[];
  /** Controlled period id – pass the matching used, limits and daily with it */
  period?: string;
  /** Starting period when uncontrolled; defaults to the first option */
  defaultPeriod?: string;
  /** Called when a period is picked */
  onPeriodChange?: (id: string) => void;
  /** When the credits reset – shown as "Resets in 9 days", the date on hover */
  resetAt?: Date | string | number;
  /** Usage per day for the sparkline; null for days still to come */
  daily?: UsageDay[];
  /** Called by the button with the current state */
  onUpgrade?: (state: UsageState) => void;
  /** Card title, e.g. the workspace or product name */
  title?: string;
  /** Plan name in front of the reset date */
  plan?: string;
  /** Unit of the main meter */
  unit?: string;
  /** Share (0–1) from which the meter and the limits warn */
  warnAt?: number;
  /** Button text while there is room left (a quiet button) */
  upgradeLabel?: string;
  /** Button text near and at the limit (a solid button) */
  topUpLabel?: string;
  /** Extra class on the root */
  className?: string;
};

type Part = { key: string; label: string; value: number; color?: string };

const ROLL = 760;
const HEAD = "\u241fused";
const AVG = "\u241favg";
const SHADES = 7;

export function UsageMeter({
  total,
  used,
  limits,
  periods,
  period,
  defaultPeriod,
  onPeriodChange,
  resetAt,
  daily,
  onUpgrade,
  title = "Usage",
  plan,
  unit = "credits",
  warnAt = 0.8,
  upgradeLabel = "Upgrade",
  topUpLabel = "Add credits",
  className,
}: UsageMeterProps) {
  const uid = useId();
  const titleId = `${uid}-title`;
  const cap = Number.isFinite(total) && total > 0 ? total : 0;
  const warn = Number.isFinite(warnAt) ? Math.min(1, Math.max(0, warnAt)) : 0.8;

  /* ---------- Parts: keyed by label, each keeps its place and shade ---------- */

  const parts = useMemo<Part[]>(() => {
    const seen = new Set<string>();
    const out: Part[] = [];
    for (const p of Array.isArray(used) ? used : []) {
      if (!p || p.label == null || seen.has(String(p.label))) continue;
      seen.add(String(p.label));
      out.push({ key: String(p.label), label: String(p.label), value: Number.isFinite(p.value) ? Math.max(0, p.value) : 0, color: p.color });
    }
    return out;
  }, [used]);
  const keys = parts.map((p) => p.key).join("\u241e");
  const [seen, setSeen] = useState<string[]>(() => parts.map((p) => p.key));
  const fresh = parts.filter((p) => !seen.includes(p.key)).map((p) => p.key);
  const order = fresh.length ? [...seen, ...fresh] : seen;
  if (fresh.length) setSeen(order);
  const place = (key: string) => Math.max(0, order.indexOf(key));
  const color = (p: Part) => p.color ?? `var(--ui-umc-c${Math.min(place(p.key), SHADES - 1)})`;

  // A category that drops out stays a moment: it shrinks to nothing on the bar while its row folds away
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
  const all = [...parts, ...ghosts.filter((g) => !parts.some((p) => p.key === g.key))].sort((a, b) => place(a.key) - place(b.key));
  const isLive = (key: string) => parts.some((p) => p.key === key);

  const sum = parts.reduce((s, p) => s + p.value, 0);
  const state: UsageState = cap > 0 && sum >= cap ? "limit" : cap > 0 && sum / cap >= warn ? "warn" : "ok";

  const lims = (Array.isArray(limits) ? limits : []).filter((l) => l && l.label != null);
  const days = (Array.isArray(daily) ? daily : [])
    .filter(Boolean)
    .map((d) => ({ label: String(d.label ?? ""), value: typeof d.value === "number" && Number.isFinite(d.value) ? Math.max(0, d.value) : null }));
  const counted = days.filter((d) => d.value !== null) as { label: string; value: number }[];
  const avg = counted.length ? counted.reduce((s, d) => s + d.value, 0) / counted.length : 0;
  const peak = Math.max(1, ...counted.map((d) => d.value));

  /* ---------- One frame loop for every number and width ---------- */

  const root = useRef<HTMLElement>(null);
  const [inView, setInView] = useState(false);
  useEffect(() => {
    const el = root.current;
    if (!el) return;
    // Counts up once it scrolls into view – and settles after a moment anyway, so no card is ever left at zero
    const fallback = window.setTimeout(() => setInView(true), 1200);
    if (typeof IntersectionObserver === "undefined") return () => clearTimeout(fallback);
    const io = new IntersectionObserver(([e]) => e.isIntersecting && (setInView(true), io.disconnect()), { threshold: 0.15 });
    io.observe(el);
    return () => {
      io.disconnect();
      clearTimeout(fallback);
    };
  }, []);

  const targets: Record<string, number> = { [HEAD]: sum, [AVG]: avg };
  for (const p of parts) targets[`p:${p.key}`] = p.value;
  for (const g of ghosts) if (!(`p:${g.key}` in targets)) targets[`p:${g.key}`] = 0;
  lims.forEach((l, i) => (targets[`l:${i}`] = Number.isFinite(l.used) ? l.used : 0));
  const shown = useRoll(targets, inView);
  const roll = (k: string) => shown[k] ?? 0;
  const rolledSum = all.reduce((s, p) => s + roll(`p:${p.key}`), 0);
  const scale = Math.max(cap, rolledSum, 1);
  // Where every part sits on the bar, in percent of the plan
  const layout = all.reduce<{ p: Part; left: number; width: number }[]>((acc, p) => {
    const prev = acc[acc.length - 1];
    acc.push({ p, left: prev ? prev.left + prev.width : 0, width: (roll(`p:${p.key}`) / scale) * 100 });
    return acc;
  }, []);
  const filled = layout.reduce((s, x) => s + x.width, 0);

  /* ---------- Hover, focus and touch ---------- */

  const [hotPart, setHotPart] = useState<string | null>(null);
  const [hotDay, setHotDay] = useState<number | null>(null);
  const hot = hotPart && isLive(hotPart) ? parts.find((p) => p.key === hotPart) : undefined;
  // The last part stays in the readout while it fades out
  const [held, setHeld] = useState<Part | undefined>(undefined);
  if (hot && (hot.key !== held?.key || hot.value !== held?.value || hot.color !== held?.color)) setHeld(hot);
  const tipPart = hot ?? held;
  const day = hotDay !== null && days[hotDay]?.value != null ? hotDay : null;

  // The category readout glides along the bar and stays inside the card
  const bar = useRef<HTMLDivElement>(null);
  const tip = useRef<HTMLDivElement>(null);
  const tipShown = useRef(false);
  const hotSpot = layout.find((x) => x.p.key === hot?.key);
  const hotCenter = hotSpot ? (hotSpot.left + hotSpot.width / 2) / 100 : 0;
  useLayoutEffect(() => {
    const b = bar.current;
    const t = tip.current;
    if (!hot || !b || !t) {
      tipShown.current = false;
      return;
    }
    const w = t.offsetWidth;
    const bw = b.clientWidth;
    const x = Math.min(bw - w + 8, Math.max(-8, hotCenter * bw - w / 2));
    if (!tipShown.current) t.style.transition = "none";
    t.style.transform = `translate3d(${Math.round(x)}px, 0, 0)`;
    if (!tipShown.current) {
      void t.offsetWidth;
      t.style.transition = "";
      tipShown.current = true;
    }
  });

  // A tap elsewhere puts readouts away on touch screens
  useEffect(() => {
    if (!hotPart && hotDay === null) return;
    const down = (e: PointerEvent) => {
      if (e.pointerType === "mouse") return;
      const t = e.target as Node;
      if (!root.current?.querySelector(".ui-umc__bar-wrap")?.contains(t) && !root.current?.querySelector(".ui-umc__rows")?.contains(t)) setHotPart(null);
      if (!root.current?.querySelector(".ui-umc__spark")?.contains(t)) setHotDay(null);
    };
    document.addEventListener("pointerdown", down, true);
    return () => document.removeEventListener("pointerdown", down, true);
  }, [hotPart, hotDay]);

  const stepPart = (e: KeyboardEvent<HTMLDivElement>) => {
    const live = all.filter((p) => isLive(p.key));
    if (!live.length) return;
    const at = live.findIndex((p) => p.key === hot?.key);
    let next = -2;
    if (e.key === "ArrowRight" || e.key === "ArrowDown") next = at < 0 ? 0 : Math.min(live.length - 1, at + 1);
    else if (e.key === "ArrowLeft" || e.key === "ArrowUp") next = at < 0 ? live.length - 1 : Math.max(0, at - 1);
    else if (e.key === "Home") next = 0;
    else if (e.key === "End") next = live.length - 1;
    else if (e.key === "Escape" && hot) next = -1;
    if (next === -2) return;
    e.preventDefault();
    setHotPart(next < 0 ? null : live[next].key);
  };

  const known = days.map((d, i) => (d.value !== null ? i : -1)).filter((i) => i >= 0);
  const stepDay = (e: KeyboardEvent<HTMLDivElement>) => {
    if (!known.length) return;
    const at = day === null ? -1 : known.indexOf(day);
    let next = -2;
    if (e.key === "ArrowRight" || e.key === "ArrowUp") next = at < 0 ? known.length - 1 : Math.min(known.length - 1, at + 1);
    else if (e.key === "ArrowLeft" || e.key === "ArrowDown") next = at < 0 ? known.length - 1 : Math.max(0, at - 1);
    else if (e.key === "Home") next = 0;
    else if (e.key === "End") next = known.length - 1;
    else if (e.key === "Escape" && day !== null) next = -1;
    if (next === -2) return;
    e.preventDefault();
    setHotDay(next < 0 ? null : known[next]);
  };
  const dayAt = (e: ReactPointerEvent<HTMLDivElement>) => {
    const r = e.currentTarget.getBoundingClientRect();
    const i = Math.min(days.length - 1, Math.max(0, Math.floor(((e.clientX - r.left) / (r.width || 1)) * days.length)));
    return days[i]?.value != null ? i : null;
  };
  const sparkDrag = useRef(false);

  /* ---------- Period switch ---------- */

  const options = (Array.isArray(periods) ? periods : []).filter((p) => p && p.id != null);
  const [ownPeriod, setOwnPeriod] = useState(() => defaultPeriod ?? options[0]?.id);
  const current = period !== undefined ? period : ownPeriod;
  const pick = (id: string) => {
    if (id === current) return;
    if (period === undefined) setOwnPeriod(id);
    setHotPart(null);
    setHotDay(null);
    onPeriodChange?.(id);
  };

  /* ---------- The button: quiet while there's room, solid near the limit ---------- */

  const button = useRef<HTMLButtonElement>(null);
  const buttonLabel = state === "ok" ? upgradeLabel : topUpLabel;
  const sized = useRef(false);
  useLayoutEffect(() => {
    const b = button.current;
    const label = b?.firstElementChild as HTMLElement | null;
    if (!b || !label) return;
    const cs = getComputedStyle(b);
    const w = label.offsetWidth + parseFloat(cs.paddingLeft) + parseFloat(cs.paddingRight) + parseFloat(cs.borderLeftWidth) + parseFloat(cs.borderRightWidth);
    if (!sized.current) b.style.transition = "none";
    b.style.width = `${Math.ceil(w)}px`;
    if (!sized.current) {
      void b.offsetWidth;
      b.style.transition = "";
      sized.current = true;
    }
  }, [buttonLabel]);
  const lastState = useRef(state);
  useEffect(() => {
    const before = lastState.current;
    lastState.current = state;
    const b = button.current;
    if (before !== "ok" || state === "ok" || !b || typeof b.animate !== "function") return;
    if (matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    // A gentle nudge as it turns solid
    b.animate([{ transform: "scale(1)" }, { transform: "scale(1.06)", offset: 0.35 }, { transform: "scale(0.98)", offset: 0.7 }, { transform: "scale(1)" }], {
      duration: 520,
      easing: "ease-out",
    });
  }, [state]);

  /* ---------- Text ---------- */

  const reset = resetText(resetAt);
  const share = (v: number, of: number) => (of > 0 ? Math.round((v / of) * 100) : 0);
  const pct = cap > 0 ? Math.round((roll(HEAD) / cap) * 100) : null;
  const left = Math.max(0, cap - sum);
  const announce = state === "limit" ? `${title}: credit limit reached` : state === "warn" ? `${title}: running low – ${int(left)} ${unit} left` : "";
  const valueText = `${int(sum)} of ${int(cap)} ${unit}`;

  return (
    <section
      ref={root}
      className={["ui-umc", className].filter(Boolean).join(" ")}
      aria-labelledby={titleId}
      data-state={state}
      data-live={inView || undefined}
    >
      <style href="ui-usage-meter-clean" precedence="default">
        {css}
      </style>
      <div className="ui-umc__card">
        <header className="ui-umc__head">
          <div className="ui-umc__heading">
            <h3 className="ui-umc__title" id={titleId} dir="auto">
              {title}
            </h3>
            {(plan || reset) && (
              <p className="ui-umc__plan">
                {plan && <span dir="auto">{plan}</span>}
                {plan && reset && (
                  <span className="ui-umc__sep" aria-hidden="true">
                    ·
                  </span>
                )}
                {reset && (
                  <time className="ui-umc__reset" dateTime={reset.iso} title={reset.date}>
                    <span className="ui-umc__reset-rel">{reset.relative}</span>
                    <span className="ui-umc__reset-date" aria-hidden="true">
                      Resets {reset.short}
                    </span>
                  </time>
                )}
              </p>
            )}
          </div>
          {options.length > 0 && <PeriodSwitch options={options} value={current} onPick={pick} label={`${title} period`} />}
        </header>

        <div className="ui-umc__total">
          <p className="ui-umc__used" aria-hidden="true">
            <span className="ui-umc__big">{int(roll(HEAD))}</span>
            <span className="ui-umc__of">
              of {int(cap)} {unit}
            </span>
          </p>
          <span className="ui-umc__pct" data-state={state} aria-hidden="true">
            {state !== "ok" && <i key={state} className="ui-umc__flag" />}
            {pct === null ? "–" : `${pct}%`}
          </span>
        </div>

        <div className="ui-umc__bar-wrap">
          <div
            ref={bar}
            className="ui-umc__bar"
            role="meter"
            aria-valuemin={0}
            aria-valuemax={cap || 1}
            aria-valuenow={Math.min(sum, cap || sum)}
            aria-valuetext={valueText}
            aria-label={`${unit[0]?.toUpperCase() ?? ""}${unit.slice(1)} used – arrow keys read each category`}
            tabIndex={0}
            onKeyDown={stepPart}
            onBlur={() => setHotPart(null)}
            data-hot={hot ? "" : undefined}
          >
            {layout.map(({ p, left, width }) => (
              <span
                key={p.key}
                className="ui-umc__seg"
                data-hot={hot?.key === p.key || undefined}
                style={{ left: `${left}%`, width: `max(0px, calc(${width}% - 2px))`, background: color(p) } as CSSProperties}
                onPointerEnter={(e) => e.pointerType === "mouse" && isLive(p.key) && setHotPart(p.key)}
                onPointerLeave={(e) => e.pointerType === "mouse" && setHotPart((h) => (h === p.key ? null : h))}
                onClick={() => isLive(p.key) && setHotPart((h) => (h === p.key ? null : p.key))}
              />
            ))}
            <span className="ui-umc__rest" style={{ left: `${filled}%`, width: `max(0px, calc(${100 - filled}% - 2px))` }} />
          </div>
          <div ref={tip} className="ui-umc__tipbox">
            <div className="ui-umc__tip" role="status" aria-live="polite" aria-atomic="true" data-on={hot ? "" : undefined}>
              {tipPart && (
                <>
                  <span className="ui-umc__tip-label">
                    <i className="ui-umc__dot" style={{ background: color(tipPart) }} />
                    <span dir="auto">{tipPart.label}</span>
                  </span>
                  <span className="ui-umc__tip-value">
                    <strong>
                      {int(tipPart.value)} {unit}
                    </strong>{" "}
                    · {share(tipPart.value, sum)}%
                  </span>
                </>
              )}
            </div>
          </div>
        </div>

        <ul className="ui-umc__rows" data-hot={hot ? "" : undefined}>
          {all.map((p) => {
            const gone = !isLive(p.key);
            const v = roll(`p:${p.key}`);
            return (
              <li
                key={p.key}
                className="ui-umc__row"
                data-gone={gone || undefined}
                data-hot={hot?.key === p.key || undefined}
                onPointerEnter={(e) => e.pointerType === "mouse" && !gone && setHotPart(p.key)}
                onPointerLeave={(e) => e.pointerType === "mouse" && setHotPart((h) => (h === p.key ? null : h))}
                onClick={() => !gone && setHotPart((h) => (h === p.key ? null : p.key))}
              >
                <div className="ui-umc__fold">
                  <div className="ui-umc__row-inner">
                    <i className="ui-umc__dot" style={{ background: color(p) }} aria-hidden="true" />
                    <span className="ui-umc__label" dir="auto">
                      {p.label}
                    </span>
                    <span className="ui-umc__value" aria-hidden="true">
                      {int(v)}
                    </span>
                    <span className="ui-umc__share" aria-hidden="true">
                      {share(v, rolledSum)}%
                    </span>
                    <span className="ui-umc__sr">{gone ? "" : `: ${int(p.value)} ${unit}, ${share(p.value, sum)}%`}</span>
                  </div>
                </div>
              </li>
            );
          })}
        </ul>

        {days.length > 0 && (
          <div className="ui-umc__daily">
            <div className="ui-umc__daily-head">
              <span className="ui-umc__caption">Per day</span>
              <span className="ui-umc__readout" role="status" aria-live="polite">
                {day !== null ? (
                  <span key={`d${day}`} className="ui-umc__readout-in">
                    <span dir="auto">{days[day].label}</span> · <strong>{int(days[day].value ?? 0)}</strong> {unit}
                  </span>
                ) : (
                  <span key="avg" className="ui-umc__readout-in">
                    Avg <strong>{int(roll(AVG))}</strong> / day
                  </span>
                )}
              </span>
            </div>
            <div
              className="ui-umc__spark"
              role="img"
              tabIndex={counted.length ? 0 : undefined}
              aria-label={`${title} per day, ${int(avg)} ${unit} on average – arrow keys read each day`}
              data-hot={day !== null ? "" : undefined}
              data-few={days.length <= 14 || undefined}
              onKeyDown={stepDay}
              onBlur={() => setHotDay(null)}
              onPointerDown={(e) => {
                if (e.pointerType === "mouse") return;
                sparkDrag.current = true;
                setHotDay(dayAt(e));
                try {
                  e.currentTarget.setPointerCapture(e.pointerId);
                } catch {
                  /* capture is a nicety */
                }
              }}
              onPointerMove={(e) => (e.pointerType === "mouse" || sparkDrag.current) && setHotDay(dayAt(e))}
              onPointerUp={() => (sparkDrag.current = false)}
              onPointerCancel={() => (sparkDrag.current = false)}
              onPointerLeave={(e) => e.pointerType === "mouse" && setHotDay(null)}
            >
              {days.map((d, i) => (
                <span
                  key={i}
                  className="ui-umc__day"
                  data-future={d.value === null || undefined}
                  data-hot={day === i || undefined}
                  style={d.value === null ? undefined : { height: `${Math.max(6, (d.value / peak) * 100)}%` }}
                />
              ))}
            </div>
          </div>
        )}

        {lims.length > 0 && (
          <ul className="ui-umc__limits">
            {lims.map((l, i) => {
              const max = typeof l.total === "number" && Number.isFinite(l.total) && l.total > 0 ? l.total : null;
              const usedNow = Number.isFinite(l.used) ? Math.max(0, l.used) : 0;
              const dec = Number.isFinite(l.decimals) ? Math.max(0, Math.min(3, l.decimals as number)) : decimalsOf(usedNow);
              const ratio = max ? usedNow / max : 0;
              const level = max && ratio >= 1 ? "limit" : max && ratio >= warn ? "warn" : "ok";
              const fill = max ? Math.min(100, (roll(`l:${i}`) / max) * 100) : 0;
              const unitText = l.unit ? ` ${l.unit}` : "";
              const text = `${num(usedNow, dec)} of ${max ? num(max, decimalsOf(max)) : "unlimited"}${unitText}`;
              return (
                <li key={`${l.label}-${i}`} className="ui-umc__limit" data-level={level}>
                  <span className="ui-umc__limit-label">
                    <span dir="auto">{l.label}</span>
                    {level !== "ok" && <i key={level} className="ui-umc__flag" aria-hidden="true" />}
                  </span>
                  <span className="ui-umc__limit-value" aria-hidden="true">
                    <strong>{num(roll(`l:${i}`), dec)}</strong> of {max ? num(max, decimalsOf(max)) : "∞"}
                    {unitText}
                  </span>
                  {max ? (
                    <span
                      className="ui-umc__meter"
                      role="meter"
                      aria-label={l.label}
                      aria-valuemin={0}
                      aria-valuemax={max}
                      aria-valuenow={Math.min(usedNow, max)}
                      aria-valuetext={`${text}${level === "limit" ? " – limit reached" : level === "warn" ? " – running low" : ""}`}
                    >
                      <span className="ui-umc__meter-fill" style={{ width: `${fill}%` }} />
                    </span>
                  ) : (
                    <span className="ui-umc__meter" data-unlimited="" role="img" aria-label={`${l.label}: ${text}`} />
                  )}
                </li>
              );
            })}
          </ul>
        )}
      </div>

      <footer className="ui-umc__foot">
        <p className="ui-umc__status" data-state={state}>
          {state === "ok" ? (
            <span key="ok" className="ui-umc__status-in">
              {int(left)} {unit} left
            </span>
          ) : (
            <span key={state} className="ui-umc__status-in">
              <i className="ui-umc__flag" aria-hidden="true" />
              <strong>{state === "limit" ? "Limit reached" : "Running low"}</strong>
              {state === "warn" && <span className="ui-umc__status-left"> · {int(left)} left</span>}
            </span>
          )}
        </p>
        <p className="ui-umc__sr" aria-live="polite">
          {announce}
        </p>
        <button ref={button} type="button" className="ui-umc__button" data-solid={state !== "ok" || undefined} onClick={() => onUpgrade?.(state)}>
          <span className="ui-umc__button-label">{buttonLabel}</span>
        </button>
      </footer>
    </section>
  );
}

/* ---------- Period switch: a radiogroup with one tab stop and a sliding pill ---------- */

function PeriodSwitch({ options, value, onPick, label }: { options: UsagePeriod[]; value?: string; onPick: (id: string) => void; label: string }) {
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
    p.style.transform = `translate(${btn.offsetLeft}px, ${btn.offsetTop}px)`;
    p.style.width = `${btn.offsetWidth}px`;
    p.style.height = `${btn.offsetHeight}px`;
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
    <div ref={track} className="ui-umc__switch" role="radiogroup" aria-label={label} onKeyDown={onKeyDown}>
      <span ref={pill} className="ui-umc__pill" aria-hidden="true" />
      {options.map((o, i) => (
        <button
          key={o.id}
          type="button"
          role="radio"
          className="ui-umc__opt"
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

/* ---------- Numbers and dates ---------- */

const intFormat = new Intl.NumberFormat("en-US", { maximumFractionDigits: 0 });
/** 7419.6 → "7,420" */
const int = (n: number) => intFormat.format(Math.round(Number.isFinite(n) ? n : 0));
const num = (n: number, decimals: number) =>
  new Intl.NumberFormat("en-US", { minimumFractionDigits: decimals, maximumFractionDigits: decimals }).format(Number.isFinite(n) ? n : 0);
const decimalsOf = (n: number) => {
  const s = String(n);
  const dot = s.indexOf(".");
  return dot < 0 || /e/i.test(s) ? 0 : Math.min(2, s.length - dot - 1);
};

const DAY = 86_400_000;
function resetText(at: UsageMeterProps["resetAt"]) {
  if (at == null || at === "") return null;
  // "2026-10-17" is a calendar day: read it as local midnight, not UTC
  const d = typeof at === "string" && /^\d{4}-\d{2}-\d{2}$/.test(at) ? new Date(`${at}T00:00:00`) : new Date(at);
  if (Number.isNaN(d.getTime())) return null;
  const today = new Date();
  today.setHours(0, 0, 0, 0);
  const that = new Date(d);
  that.setHours(0, 0, 0, 0);
  const n = Math.round((that.getTime() - today.getTime()) / DAY);
  const relative = n <= 0 ? "Resets today" : n === 1 ? "Resets tomorrow" : `Resets in ${n} days`;
  return {
    relative,
    iso: d.toISOString(),
    short: d.toLocaleDateString("en-US", { month: "short", day: "numeric" }),
    date: d.toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric", year: "numeric" }),
  };
}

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

/** Rolls every number to its target in one frame loop, so numbers and widths stay in step. Starts from zero on first view */
function useRoll(targets: Record<string, number>, start: boolean) {
  const reduce = useReducedMotion();
  const [shown, setShown] = useState<Record<string, number>>({});
  const latest = useRef<Record<string, number>>({});
  const signature = JSON.stringify(targets);

  useEffect(() => {
    if (!start || reduce) return;
    const to: Record<string, number> = JSON.parse(signature);
    const from = { ...latest.current };
    const t0 = performance.now();
    let frame = 0;
    const tick = (now: number) => {
      const t = Math.min(1, (now - t0) / ROLL);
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

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-umc */
.ui-umc {
  --ui-umc-card: var(--aui-surface, #ffffff);
  --ui-umc-strong: var(--aui-ink, #000000);
  --ui-umc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-umc-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-umc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-umc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.4));
  --ui-umc-line: var(--aui-border, rgba(0, 0, 0, 0.06));
  --ui-umc-wash: var(--aui-subtle, rgba(0, 0, 0, 0.03));
  --ui-umc-fill-soft: rgba(0, 0, 0, 0.06);
  --ui-umc-track: rgba(0, 0, 0, 0.06);
  --ui-umc-day: rgba(0, 0, 0, 0.12);
  --ui-umc-stub: rgba(0, 0, 0, 0.07);
  --ui-umc-hot: #3c85e9;
  --ui-umc-fill: #3c85e9;
  --ui-umc-amber: var(--aui-amber, #e8b000);
  --ui-umc-limit: var(--aui-red, #f04438);
  --ui-umc-limit-ink: var(--aui-danger, #d92d20);
  --ui-umc-limit-bg: color-mix(in srgb, var(--aui-red, #f04438) 9%, transparent);
  --ui-umc-amber-bg: color-mix(in srgb, var(--aui-amber, #e8b000) 14%, transparent);
  --ui-umc-amber-ink: #a86b00;
  --ui-umc-solid: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-umc-solid-hover: rgba(0, 0, 0, 0.8);
  --ui-umc-on-solid: var(--aui-on-primary, #fcfcfc);
  --ui-umc-tip: var(--aui-surface, #ffffff);
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-umc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.06), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-umc-shadow-hover: 0 0 0 0.5px rgba(0, 0, 0, 0.1), 0 1px 1px -1px rgba(0, 0, 0, 0.12), 0 1px 3px 0 rgba(0, 0, 0, 0.07);
  --ui-umc-tip-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 8px 24px -6px rgba(0, 0, 0, 0.14), 0 2px 6px -2px rgba(0, 0, 0, 0.06);
  --ui-umc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-umc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  --ui-umc-c0: #3c85e9;
  --ui-umc-c1: #7faff0;
  --ui-umc-c2: #adccf6;
  --ui-umc-c3: #d1e2fa;
  --ui-umc-c4: #dbdbdb;
  --ui-umc-c5: #e6e6e6;
  --ui-umc-c6: #cbcbcb;
  --ui-umc-row: 32px;
  box-sizing: border-box;
  container-type: inline-size;
  width: 100%;
  max-width: 460px;
  min-width: 0;
  border-radius: var(--aui-radius-lg, 10px);
  background: var(--ui-umc-card);
  box-shadow: var(--aui-shadow-card, var(--ui-umc-shadow));
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  color: var(--ui-umc-ink);
  text-align: left;
  -webkit-font-smoothing: antialiased;
}
.ui-umc *, .ui-umc *::before, .ui-umc *::after { box-sizing: border-box; }
:where(.ui-umc) :is(p, h3, ul) { margin: 0; padding: 0; }
:where(.ui-umc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
.ui-umc strong { font-weight: 500; color: var(--ui-umc-strong); }
.ui-umc__sr { position: absolute; width: 1px; height: 1px; margin: -1px; overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; }

.ui-umc__card { position: relative; padding: 16px 16px 16px; }

/* Head: title, plan and reset, the period switch */
.ui-umc__head { display: flex; align-items: flex-start; justify-content: space-between; gap: 8px 12px; }
.ui-umc__heading { min-width: 0; padding-top: 2px; }
.ui-umc__title { overflow: hidden; font-size: 14px; font-weight: 500; line-height: 20px; white-space: nowrap; text-overflow: ellipsis; color: var(--ui-umc-strong); }
.ui-umc__plan { display: flex; min-width: 0; overflow: hidden; font-size: 12.5px; line-height: 18px; white-space: nowrap; text-overflow: ellipsis; color: var(--ui-umc-muted); }
.ui-umc__plan > span:first-child { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
.ui-umc__sep { flex: none; padding: 0 5px; }
.ui-umc__reset { display: inline-grid; flex: none; cursor: default; }
.ui-umc__reset > span { grid-area: 1 / 1; transition: opacity 120ms ease; }
.ui-umc__reset-date { opacity: 0; }
.ui-umc__reset:hover .ui-umc__reset-rel { opacity: 0; }
.ui-umc__reset:hover .ui-umc__reset-date { opacity: 1; }

/* Period switch: separate chips on hairlines, a gray fill slides to the chosen one */
.ui-umc__switch { position: relative; display: inline-flex; flex: none; gap: 6px; }
.ui-umc__pill {
  position: absolute;
  top: 0;
  left: 0;
  width: 0;
  border-radius: calc(var(--aui-radius, 7px) - 1px);
  background: var(--ui-umc-fill-soft);
  opacity: 0;
  pointer-events: none;
  transition: transform 220ms var(--ui-umc-ease), width 220ms var(--ui-umc-ease), opacity 120ms ease;
}
.ui-umc__opt {
  position: relative;
  z-index: 1;
  height: 28px;
  padding: 0 10px;
  border-radius: calc(var(--aui-radius, 7px) - 1px);
  box-shadow: var(--ui-umc-shadow);
  font-size: 13px;
  font-weight: 500;
  line-height: 20px;
  color: var(--ui-umc-text);
  white-space: nowrap;
  transition: color 90ms ease, box-shadow 90ms ease, background-color 90ms ease;
}
.ui-umc__opt[data-active] { color: var(--ui-umc-strong); box-shadow: none; }
@media (hover: hover) { .ui-umc__opt:not([data-active]):hover { background: var(--ui-umc-wash); box-shadow: var(--ui-umc-shadow-hover); } }
.ui-umc__opt:focus-visible { outline: 2px solid var(--ui-umc-focus); outline-offset: 1px; }

/* The used total */
.ui-umc__total { display: flex; align-items: center; justify-content: space-between; gap: 12px; margin-top: 12px; }
.ui-umc__used { display: flex; align-items: baseline; gap: 8px; min-width: 0; }
.ui-umc__big { font-size: 24px; font-weight: 500; line-height: 30px; letter-spacing: -0.02em; font-variant-numeric: tabular-nums; white-space: nowrap; color: var(--ui-umc-strong); }
.ui-umc__of { min-width: 0; overflow: hidden; font-size: 12.5px; white-space: nowrap; text-overflow: ellipsis; color: var(--ui-umc-muted); }
.ui-umc__pct {
  display: inline-flex;
  flex: none;
  align-items: center;
  gap: 5px;
  height: 20px;
  padding: 0 6px;
  border-radius: var(--aui-radius-sm, 5px);
  background: var(--ui-umc-fill-soft);
  font-size: 12px;
  font-weight: 500;
  line-height: 16px;
  font-variant-numeric: tabular-nums;
  color: var(--ui-umc-text);
  transition: background-color 200ms ease, color 200ms ease;
}
.ui-umc__pct[data-state="warn"] { background: var(--ui-umc-amber-bg); color: var(--ui-umc-amber-ink); }
.ui-umc__pct[data-state="limit"] { background: var(--ui-umc-limit-bg); color: var(--ui-umc-limit-ink); }

/* The flag: pops in near the limit – amber when running low, red at the limit */
.ui-umc__flag { display: inline-block; flex: none; width: 6px; height: 6px; border-radius: 50%; background: var(--ui-umc-amber); animation: ui-umc-pop 320ms var(--ui-umc-ease) both; }
[data-state="limit"] > .ui-umc__flag, [data-state="limit"] .ui-umc__status-in > .ui-umc__flag, .ui-umc__limit[data-level="limit"] .ui-umc__flag { background: var(--ui-umc-limit); }

/* The stacked meter: square joins, round ends, the rest of the plan as a gray track */
.ui-umc__bar-wrap { position: relative; margin-top: 14px; }
.ui-umc__bar { position: relative; height: 7px; margin: 0 -1px; overflow: hidden; outline: none; cursor: default; clip-path: inset(0 1px round 3.5px); }
.ui-umc__bar-wrap::before { content: ""; position: absolute; inset: -4px -4px; border-radius: 7px; box-shadow: 0 0 0 2px var(--ui-umc-focus); opacity: 0; pointer-events: none; }
.ui-umc__bar-wrap:has(> .ui-umc__bar:focus-visible)::before { opacity: 1; }
.ui-umc__seg, .ui-umc__rest { position: absolute; top: 0; bottom: 0; margin-left: 1px; transition: opacity 160ms ease, background-color 240ms ease; }
.ui-umc__rest { background: var(--ui-umc-track); }
.ui-umc__bar[data-hot] .ui-umc__seg:not([data-hot]) { opacity: 0.3; }

.ui-umc__tipbox { position: absolute; bottom: calc(100% + 8px); left: 0; z-index: 3; pointer-events: none; transition: transform 200ms var(--ui-umc-ease); }
.ui-umc__tip {
  display: grid;
  padding: 5px 9px 6px;
  border-radius: calc(var(--aui-radius, 7px) + 1px);
  background: var(--ui-umc-tip);
  box-shadow: var(--ui-umc-tip-shadow);
  white-space: nowrap;
  opacity: 0;
  visibility: hidden;
  transform: translateY(2px);
  transition: opacity 120ms ease, transform 160ms var(--ui-umc-ease), visibility 0s linear 160ms;
}
.ui-umc__tip[data-on] { opacity: 1; visibility: visible; transform: none; transition: opacity 120ms ease, transform 160ms var(--ui-umc-ease), visibility 0s; }
.ui-umc__tip-label { display: inline-flex; align-items: center; gap: 6px; font-size: 12px; line-height: 16px; color: var(--ui-umc-muted); }
.ui-umc__tip-value { font-size: 13px; line-height: 20px; font-variant-numeric: tabular-nums; color: var(--ui-umc-muted); }

/* The legend */
.ui-umc__rows { margin-top: 14px; list-style: none; }
.ui-umc__row { display: grid; grid-template-rows: 1fr; margin: 0 -8px; border-radius: calc(var(--aui-radius, 7px) - 1px); transition: grid-template-rows 380ms var(--ui-umc-ease), opacity 220ms ease, background-color 90ms ease; }
.ui-umc__row[data-gone] { grid-template-rows: 0fr; opacity: 0; }
.ui-umc__row[data-hot] { background: var(--ui-umc-wash); }
.ui-umc__fold { min-height: 0; overflow: hidden; }
.ui-umc__row-inner { display: flex; align-items: center; gap: 10px; height: var(--ui-umc-row); padding: 0 8px; cursor: default; transition: opacity 160ms ease; }
.ui-umc__rows[data-hot] .ui-umc__row:not([data-hot]) .ui-umc__row-inner { opacity: 0.4; }
.ui-umc__dot { display: inline-block; flex: none; width: 7px; height: 7px; border-radius: 1.5px; transition: background-color 240ms ease; }
.ui-umc__label { flex: 1; min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; color: var(--ui-umc-ink); }
.ui-umc__value { flex: none; font-weight: 500; font-variant-numeric: tabular-nums; white-space: nowrap; color: var(--ui-umc-strong); }
.ui-umc__share { flex: none; width: 42px; text-align: right; font-size: 12px; font-variant-numeric: tabular-nums; color: var(--ui-umc-muted); }

/* Per day */
.ui-umc__daily { margin-top: 18px; }
.ui-umc__daily-head { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; font-size: 12.5px; line-height: 18px; color: var(--ui-umc-muted); }
.ui-umc__caption { flex: none; font-size: 11px; font-weight: 500; letter-spacing: 0.04em; text-transform: uppercase; }
.ui-umc__readout { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-variant-numeric: tabular-nums; }
.ui-umc__readout-in { animation: ui-umc-in 160ms var(--ui-umc-ease) both; }
.ui-umc__spark { display: flex; align-items: flex-end; gap: 3px; height: 32px; margin-top: 8px; border-radius: 3px; outline: none; touch-action: pan-y; -webkit-tap-highlight-color: transparent; }
.ui-umc__spark[data-few] { gap: 5px; }
.ui-umc__spark:focus-visible { box-shadow: 0 0 0 2px var(--ui-umc-card), 0 0 0 4px var(--ui-umc-focus); }
.ui-umc__day { flex: 1 1 0; min-width: 0; height: 6px; border-radius: 2px; background: var(--ui-umc-day); transition: height 560ms var(--ui-umc-ease), background-color 120ms ease, opacity 120ms ease; }
.ui-umc:not([data-live]) .ui-umc__day { height: 0 !important; }
.ui-umc__day[data-future] { height: 2px; background: var(--ui-umc-stub); border-radius: 1px; }
.ui-umc__spark[data-hot] .ui-umc__day:not([data-hot]) { opacity: 0.7; }
.ui-umc__day[data-hot] { background: var(--ui-umc-hot); }

/* Plan limits */
.ui-umc__limits {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 12px 18px;
  margin-top: 16px;
  padding-top: 14px;
  border-top: 0.5px solid var(--ui-umc-line);
  list-style: none;
}
.ui-umc__limit { display: grid; grid-template-areas: "label" "value" "meter"; min-width: 0; }
.ui-umc__limit-label { grid-area: label; display: flex; align-items: center; gap: 6px; min-width: 0; font-size: 12.5px; line-height: 18px; color: var(--ui-umc-muted); }
.ui-umc__limit-label > span { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-umc__limit-value { grid-area: value; font-size: 13px; line-height: 20px; white-space: nowrap; font-variant-numeric: tabular-nums; color: var(--ui-umc-muted); }
.ui-umc__meter { grid-area: meter; position: relative; display: block; height: 4px; margin-top: 6px; overflow: hidden; border-radius: 2px; background: var(--ui-umc-track); }
.ui-umc__meter-fill { position: absolute; inset: 0 auto 0 0; border-radius: inherit; background: var(--ui-umc-fill); transition: background-color 240ms ease; }
.ui-umc__limit[data-level="warn"] .ui-umc__meter-fill { background: var(--ui-umc-amber); }
.ui-umc__limit[data-level="limit"] .ui-umc__meter-fill { background: var(--ui-umc-limit); }
.ui-umc__meter[data-unlimited] { background: repeating-linear-gradient(-45deg, var(--ui-umc-track) 0 3px, transparent 3px 6px); }

/* The footer row under a hairline: state on the left, the button on the right */
.ui-umc__foot { display: flex; align-items: center; justify-content: space-between; gap: 12px; min-height: 44px; padding: 7px 8px 7px 16px; border-top: 0.5px solid var(--ui-umc-line); }
.ui-umc__status { min-width: 0; font-size: 12.5px; line-height: 18px; color: var(--ui-umc-muted); }
.ui-umc__status-in { display: inline-flex; align-items: center; gap: 7px; max-width: 100%; white-space: nowrap; animation: ui-umc-in 220ms var(--ui-umc-ease) both; }
.ui-umc__status-left { margin-left: -3px; }
.ui-umc__button {
  position: relative;
  display: inline-flex;
  flex: none;
  align-items: center;
  justify-content: center;
  height: 30px;
  padding: 0 10px;
  overflow: hidden;
  border-radius: calc(var(--aui-radius, 7px) - 1px);
  background: var(--ui-umc-card);
  box-shadow: var(--ui-umc-shadow);
  font-size: 13px;
  font-weight: 500;
  line-height: 20px;
  color: var(--ui-umc-strong);
  white-space: nowrap;
  transition: width 260ms var(--ui-umc-ease), background-color 160ms ease, color 160ms ease, box-shadow 160ms ease;
}
.ui-umc__button-label { display: inline-block; flex: none; }
.ui-umc__button:hover { box-shadow: var(--ui-umc-shadow-hover); }
.ui-umc__button:active { scale: 0.97; }
.ui-umc__button:focus-visible { outline: 2px solid var(--ui-umc-focus); outline-offset: 2px; }
.ui-umc__button[data-solid] { background: var(--ui-umc-solid); box-shadow: none; color: var(--ui-umc-on-solid); }
.ui-umc__button[data-solid]:hover { background: var(--ui-umc-solid-hover); }

@keyframes ui-umc-pop { 0% { opacity: 0; scale: 0.3; } 60% { opacity: 1; scale: 1.25; } 100% { scale: 1; } }
@keyframes ui-umc-in { from { opacity: 0; transform: translateY(2px); } }

/* 400px and below: the switch gets its own row, the limits stack as rows */
@container (max-width: 400px) {
  .ui-umc__head { flex-wrap: wrap; }
  .ui-umc__switch { order: 2; display: flex; width: 100%; }
  .ui-umc__opt { flex: 1 1 0; }
  .ui-umc__big { font-size: 22px; line-height: 28px; }
  .ui-umc__limits { grid-template-columns: minmax(0, 1fr); gap: 12px; }
  .ui-umc__limit { grid-template-columns: minmax(0, 1fr) auto; grid-template-areas: "label value" "meter meter"; column-gap: 12px; }
  .ui-umc__meter { margin-top: 4px; }
}
@container (max-width: 340px) {
  .ui-umc__card { padding: 14px 14px 14px; }
  .ui-umc__foot { padding-left: 14px; }
  .ui-umc__share { width: 34px; }
}
/* Touch: taller legend rows and controls */
@media (pointer: coarse) {
  .ui-umc { --ui-umc-row: 38px; }
  .ui-umc__opt { height: 36px; }
  .ui-umc__button { height: 36px; }
  .ui-umc__spark { height: 40px; }
}
@media (prefers-reduced-motion: reduce) {
  .ui-umc *, .ui-umc *::before, .ui-umc *::after { animation: none !important; transition: none !important; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-umc {
  --ui-umc-card: var(--aui-surface, #1c1c1e);
  --ui-umc-strong: var(--aui-ink, #ffffff);
  --ui-umc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-umc-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-umc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-umc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.4));
  --ui-umc-line: var(--aui-border, rgba(255, 255, 255, 0.08));
  --ui-umc-wash: var(--aui-subtle, rgba(255, 255, 255, 0.04));
  --ui-umc-fill-soft: rgba(255, 255, 255, 0.08);
  --ui-umc-track: rgba(255, 255, 255, 0.08);
  --ui-umc-day: rgba(255, 255, 255, 0.16);
  --ui-umc-stub: rgba(255, 255, 255, 0.08);
  --ui-umc-hot: #4fb0fe;
  --ui-umc-fill: #4fb0fe;
  --ui-umc-amber: var(--aui-amber, #e6c24d);
  --ui-umc-limit: #ff6b5f;
  --ui-umc-limit-ink: #ff7b70;
  --ui-umc-limit-bg: color-mix(in srgb, var(--aui-red, #ff6b5f) 16%, transparent);
  --ui-umc-amber-bg: color-mix(in srgb, var(--aui-amber, #e6c24d) 16%, transparent);
  --ui-umc-amber-ink: #e6c24d;
  /* The solid button inverts: a light chip with dark text */
  --ui-umc-solid: var(--aui-primary, rgba(255, 255, 255, 0.92));
  --ui-umc-solid-hover: rgba(255, 255, 255, 0.84);
  --ui-umc-on-solid: var(--aui-on-primary, #161618);
  --ui-umc-tip: #232326;
  --ui-umc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-umc-shadow-hover: 0 0 0 0.5px rgba(255, 255, 255, 0.16), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-umc-tip-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.12), 0 12px 28px -8px rgba(0, 0, 0, 0.7);
  --ui-umc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
  --ui-umc-c0: #4fb0fe;
  --ui-umc-c1: #3b62a9;
  --ui-umc-c2: #304978;
  --ui-umc-c3: #27354f;
  --ui-umc-c4: #404042;
  --ui-umc-c5: #343436;
  --ui-umc-c6: #4c4c4f;
}
`;
