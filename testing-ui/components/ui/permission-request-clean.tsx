"use client";

import { useEffect, useId, useLayoutEffect, useRef, useState, type CSSProperties, type KeyboardEvent, type ReactNode, type RefObject } from "react";

/*
 * Permission Request (clean style) – an agent asks for one specific right, in a single self-contained file.
 * The card says who asks, what it wants to do and where, why (in the agent's own words) and exactly what will
 * happen – the files, recipients or amounts. You pick how long (just once, for a while or always) and allow or
 * deny; the card then folds into one line with the time left and Revoke. A timed grant drains a thin bar and
 * turns into "Access expired" when it runs out. Destructive actions turn Allow red and never offer Always.
 * Clean style: one flat white card with 0.5px hairline shadows; the choices and buttons sit under a hairline.
 * Icons: Hugeicons Free (MIT, © Hugeicons, hugeicons.com), redrawn inline.
 * The styles are injected below, so no extra files are needed.
 */

export type PermissionScope = "once" | "timed" | "always";
export type PermissionRisk = "safe" | "risky" | "destructive";

export type PermissionDecision = {
  /** true = allowed, false = denied */
  allow: boolean;
  /** How long it was allowed for */
  scope: PermissionScope;
  /** When it was decided (epoch ms) */
  at: number;
  /** When a timed grant runs out (epoch ms) – only for scope "timed" */
  until?: number;
};

export type PermissionAgent = {
  name: string;
  /** e.g. "GPT-6 Sol" – shown as the avatar's title */
  model?: string;
  /** A small mark, e.g. the model maker's logo – defaults to the name's initials */
  avatar?: ReactNode;
};

export type PermissionPreviewItem = {
  id: string;
  /** What exactly happens – a file, a recipient, an amount */
  label: string;
  /** Right-aligned detail, e.g. "+12 −4" (+ and − counts are tinted) or "$120.00" */
  meta?: string;
  /** A 16px mark before the label – defaults to a small dot */
  icon?: ReactNode;
};

export type PermissionRequestProps = {
  /** Who asks */
  agent: PermissionAgent;
  /** What it wants to do, read after "wants to", e.g. "push to main" */
  action: string;
  /** Where, e.g. "acme/web" or "Stripe · live mode" – shown under the title with toolIcon */
  target?: string;
  /** The tool's mark next to the target */
  toolIcon?: ReactNode;
  /** Risky and destructive carry a tag; destructive also turns Allow red and leaves out Always */
  risk?: PermissionRisk;
  /** The agent's own words on why it needs this */
  reason?: string;
  /** Exactly what will happen – files, recipients, amounts */
  preview?: PermissionPreviewItem[];
  /** Heading of the preview */
  previewTitle?: string;
  /** Rows shown before "N more" */
  previewLimit?: number;
  /** The choices of how long – one choice hides the switch */
  scopes?: PermissionScope[];
  /** How long, controlled */
  scope?: PermissionScope;
  /** How long, uncontrolled start value */
  defaultScope?: PermissionScope;
  onScopeChange?: (scope: PermissionScope) => void;
  /** Minutes a timed grant holds */
  duration?: number;
  /** The decision, controlled – null while it waits */
  decision?: PermissionDecision | null;
  /** The decision, uncontrolled start value */
  defaultDecision?: PermissionDecision | null;
  /** Allow and Deny pass the decision – Revoke, Change and Ask again pass null */
  onDecisionChange?: (decision: PermissionDecision | null) => void;
  /** The clock for the time left (epoch ms) – without it the card ticks every second while a timed grant runs */
  now?: number;
  className?: string;
};

const ALL_SCOPES: PermissionScope[] = ["once", "timed", "always"];

export function PermissionRequest({
  agent,
  action,
  target,
  toolIcon,
  risk = "risky",
  reason,
  preview,
  previewTitle = "What will happen",
  previewLimit = 3,
  scopes = ALL_SCOPES,
  scope: scopeProp,
  defaultScope = "once",
  onScopeChange,
  duration = 60,
  decision: decisionProp,
  defaultDecision = null,
  onDecisionChange,
  now: nowProp,
  className,
}: PermissionRequestProps) {
  const id = useId();
  const root = useRef<HTMLDivElement>(null);
  const destructive = risk === "destructive";
  const minutes = Number.isFinite(duration) && duration > 0 ? duration : 60;

  // Destructive actions are never allowed for always – the choice isn't offered, even if scopes lists it
  const choices = ALL_SCOPES.filter((s) => scopes.includes(s) && !(destructive && s === "always"));
  if (!choices.length) choices.push("once");
  const [scopeState, setScopeState] = useState<PermissionScope>(defaultScope);
  const wanted = scopeProp ?? scopeState;
  const scope = choices.includes(wanted) ? wanted : choices[0];
  const setScope = (next: PermissionScope) => {
    if (scopeProp === undefined) setScopeState(next);
    onScopeChange?.(next);
  };

  const [decisionState, setDecisionState] = useState<PermissionDecision | null>(defaultDecision);
  const decision = decisionProp !== undefined ? decisionProp : decisionState;
  const refocus = useRef(false);
  const decide = (next: PermissionDecision | null) => {
    refocus.current = !!root.current?.contains(document.activeElement);
    if (decisionProp === undefined) setDecisionState(next);
    onDecisionChange?.(next);
  };

  // The clock: the given one, or a tick every second while a timed grant runs
  const timed = !!decision?.allow && decision.scope === "timed" && decision.until != null;
  const [tick, setTick] = useState(() => Date.now());
  useEffect(() => {
    if (nowProp != null || !timed) return;
    const update = () => setTick(Date.now());
    update();
    const t = window.setInterval(update, 1000);
    return () => window.clearInterval(t);
  }, [nowProp, timed]);
  const now = nowProp ?? tick;

  const allow = () => {
    const at = stamp(nowProp);
    decide({ allow: true, scope, at, until: scope === "timed" ? at + minutes * 60_000 : undefined });
  };
  const deny = () => decide({ allow: false, scope, at: stamp(nowProp) });

  const view = decision ? "line" : "ask";
  useFold(root, view);

  // Keep the focus in the card when it folds or opens again
  useLayoutEffect(() => {
    if (!refocus.current) return;
    refocus.current = false;
    const el = root.current?.querySelector<HTMLElement>(view === "line" ? ".ui-prqc__undo" : ".ui-prqc__allow");
    el?.focus({ preventScroll: true });
  }, [view]);

  const titleId = `${id}-title`;
  const reasonId = `${id}-reason`;
  const scopeLabel = (s: PermissionScope) => (s === "once" ? "Just once" : s === "always" ? "Always" : durationLabel(minutes));
  const allowLabel = scope === "once" ? "Allow once" : scope === "always" ? "Allow always" : `Allow for ${durationLabel(minutes)}`;

  const onKeyDown = (e: KeyboardEvent<HTMLDivElement>) => {
    if (decision || e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey) return;
    const el = e.target as HTMLElement;
    if (el.closest("input, textarea, select, [contenteditable='true']")) return;
    if (e.key === "Escape") {
      e.preventDefault();
      deny();
    } else if (e.key === "Enter") {
      // Other buttons (Deny, "N more") keep their own Enter
      if (el.tagName === "BUTTON" && !el.hasAttribute("data-scope") && !el.classList.contains("ui-prqc__allow")) return;
      e.preventDefault();
      allow();
    } else if ((e.key === "ArrowLeft" || e.key === "ArrowRight") && choices.length > 1) {
      e.preventDefault();
      const rtl = getComputedStyle(e.currentTarget).direction === "rtl";
      const step = (e.key === "ArrowRight") !== rtl ? 1 : -1;
      const next = choices[(choices.indexOf(scope) + step + choices.length) % choices.length];
      setScope(next);
      if (el.hasAttribute("data-scope")) root.current?.querySelector<HTMLElement>(`[data-scope="${next}"]`)?.focus();
    }
  };

  return (
    <>
      <style href="ui-permission-request-clean" precedence="default">
        {css}
      </style>
      <div
        ref={root}
        className={["ui-prqc", className].filter(Boolean).join(" ")}
        data-view={view}
        data-risk={risk}
        {...(decision
          ? {}
          : { role: "dialog", "aria-labelledby": titleId, "aria-describedby": reason ? reasonId : undefined, tabIndex: -1, onKeyDown })}
      >
        {decision ? (
          <DecidedLine key="line" decision={decision} now={now} action={action} agent={agent.name} minutes={minutes} onUndo={() => decide(null)} />
        ) : (
          <div className="ui-prqc__ask" key="ask">
            <div className="ui-prqc__card">
              <div className="ui-prqc__head">
                <span className="ui-prqc__avatar" title={agent.model ? `${agent.name} · ${agent.model}` : agent.name} aria-hidden="true">
                  {agent.avatar ?? <span className="ui-prqc__initials">{initials(agent.name)}</span>}
                </span>
                <div className="ui-prqc__who">
                  <p className="ui-prqc__title" id={titleId} dir="auto">
                    <strong>{agent.name}</strong> <span className="ui-prqc__soft">wants to</span> <strong>{action}</strong>
                  </p>
                  {target && (
                    <p className="ui-prqc__target" dir="auto">
                      {toolIcon && <span className="ui-prqc__tool" aria-hidden="true">{toolIcon}</span>}
                      <span>{target}</span>
                    </p>
                  )}
                </div>
                {risk !== "safe" && (
                  <span className="ui-prqc__risk">
                    {destructive ? <StopIcon /> : <WarnIcon />}
                    {destructive ? "Destructive" : "Risky"}
                  </span>
                )}
              </div>
              {reason && (
                <p className="ui-prqc__reason" id={reasonId} dir="auto">
                  {reason}
                </p>
              )}
              {preview && preview.length > 0 && <Preview items={preview} title={previewTitle} limit={previewLimit} />}
            </div>

            <div className="ui-prqc__foot">
              {choices.length > 1 && (
                <div className="ui-prqc__scopes" role="radiogroup" aria-label="How long">
                  {choices.map((s) => (
                    <button
                      key={s}
                      type="button"
                      role="radio"
                      aria-checked={s === scope}
                      tabIndex={s === scope ? 0 : -1}
                      data-scope={s}
                      className="ui-prqc__scope"
                      onClick={() => setScope(s)}
                    >
                      {scopeLabel(s)}
                    </button>
                  ))}
                </div>
              )}
              {destructive && scopes.includes("always") && <p className="ui-prqc__note">Destructive actions can't be allowed for always</p>}
              <div className="ui-prqc__actions">
                <button type="button" className="ui-prqc__btn ui-prqc__deny" aria-keyshortcuts="Escape" onClick={deny}>
                  Deny
                  <kbd className="ui-prqc__kbd" aria-hidden="true">Esc</kbd>
                </button>
                <button type="button" className="ui-prqc__btn ui-prqc__allow" aria-keyshortcuts="Enter" aria-label={allowLabel} onClick={allow}>
                  <span className="ui-prqc__swap" key={allowLabel}>
                    {allowLabel}
                  </span>
                  <kbd className="ui-prqc__kbd" aria-hidden="true">↵</kbd>
                </button>
              </div>
            </div>
          </div>
        )}
      </div>
    </>
  );
}

/* ---------- Pieces ---------- */

function Preview({ items, title, limit }: { items: PermissionPreviewItem[]; title: string; limit: number }) {
  const [all, setAll] = useState(false);
  const cap = Math.max(1, Math.floor(limit) || 3);
  const shown = all ? items : items.slice(0, cap);
  const more = items.length - cap;
  return (
    <div className="ui-prqc__preview">
      <p className="ui-prqc__ptitle">
        <span dir="auto">{title}</span>
        <span className="ui-prqc__count">{items.length.toLocaleString("en-US")}</span>
      </p>
      <ul className="ui-prqc__rows">
        {shown.map((item, i) => (
          <li key={item.id} className="ui-prqc__row" style={{ "--i": i >= cap ? i - cap : i } as CSSProperties}>
            <span className="ui-prqc__ricon" aria-hidden="true">
              {item.icon ?? <DotIcon />}
            </span>
            <span className="ui-prqc__rlabel" dir="auto" title={item.label}>
              {item.label}
            </span>
            {item.meta && <Meta text={item.meta} />}
          </li>
        ))}
      </ul>
      {more > 0 && (
        <button type="button" className="ui-prqc__more" aria-expanded={all} onClick={() => setAll(!all)}>
          {all ? "Show less" : `${more.toLocaleString("en-US")} more`}
        </button>
      )}
    </div>
  );
}

/** "+12 −4" → a green and a red count; anything else stays muted */
function Meta({ text }: { text: string }) {
  const parts = text.split(/(\s+)/);
  return (
    <span className="ui-prqc__meta" dir="auto">
      {parts.map((p, i) =>
        /^\+\d/.test(p) ? (
          <span key={i} className="ui-prqc__plus">{p}</span>
        ) : /^[−-]\d/.test(p) ? (
          <span key={i} className="ui-prqc__minus">{p}</span>
        ) : (
          p
        ),
      )}
    </span>
  );
}

function DecidedLine({
  decision,
  now,
  action,
  agent,
  minutes,
  onUndo,
}: {
  decision: PermissionDecision;
  now: number;
  action: string;
  agent: string;
  minutes: number;
  onUndo: () => void;
}) {
  const { allow, scope, at, until } = decision;
  const timed = allow && scope === "timed" && until != null;
  const expired = timed && now >= until;
  const span = timed ? Math.max(1, until - at) : 1;
  const left = timed ? Math.min(1, Math.max(0, (until - now) / span)) : 0;

  let tone: "ok" | "no" | "off" = "ok";
  let title: string;
  let sub: string;
  let undo: string;
  if (!allow) {
    tone = "no";
    title = "Denied";
    sub = `${agent} was told and won't do it`;
    undo = "Change";
  } else if (expired) {
    tone = "off";
    title = "Access expired";
    sub = `${agent} will ask again`;
    undo = "Ask again";
  } else if (timed) {
    title = `Allowed for ${durationLabel(Math.round((until - at) / 60_000) || minutes)}`;
    sub = `${timeLeft(until - now)} · until ${clockTime(until)}`;
    undo = "Revoke";
  } else if (scope === "always") {
    title = "Allowed always";
    sub = `Since ${clockTime(at)} · until you revoke it`;
    undo = "Revoke";
  } else {
    title = "Allowed once";
    sub = `At ${clockTime(at)} · it won't carry over`;
    undo = "Change";
  }

  return (
    <div className="ui-prqc__line" data-tone={tone}>
      <div className="ui-prqc__linecard">
        <span className="ui-prqc__mark" key={tone} aria-hidden="true">
          {tone === "ok" ? <CheckIcon /> : tone === "no" ? <CrossIcon /> : <ClockIcon />}
        </span>
        <div className="ui-prqc__linetext" role="status">
          <p className="ui-prqc__linetitle" dir="auto">
            <strong>{title}</strong>
            <span className="ui-prqc__soft"> · {action}</span>
          </p>
          <p className="ui-prqc__linesub" dir="auto">
            {sub}
          </p>
        </div>
        <button type="button" className="ui-prqc__undo" onClick={onUndo}>
          {undo}
        </button>
      </div>
      {timed && !expired && (
        <span className="ui-prqc__drain" aria-hidden="true">
          <span style={{ width: `${left * 100}%` }} />
        </span>
      )}
    </div>
  );
}

/* ---------- Helpers ---------- */

/** Animates the card's height when it folds to one line or opens again */
function useFold(ref: RefObject<HTMLElement | null>, key: string) {
  const last = useRef(0);
  const busy = useRef(false);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    last.current = el.getBoundingClientRect().height;
    const ro = new ResizeObserver(() => {
      if (!busy.current) last.current = el.getBoundingClientRect().height;
    });
    ro.observe(el);
    return () => ro.disconnect();
  }, [ref]);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const from = last.current;
    const to = el.getBoundingClientRect().height;
    if (!from || Math.abs(from - to) < 1 || matchMedia("(prefers-reduced-motion: reduce)").matches) {
      last.current = to;
      return;
    }
    busy.current = true;
    el.setAttribute("data-folding", "");
    el.style.height = `${from}px`;
    void el.offsetHeight;
    el.style.height = `${to}px`;
    const end = () => {
      last.current = el.getBoundingClientRect().height;
      busy.current = false;
      el.style.height = "";
      el.removeAttribute("data-folding");
    };
    const t = window.setTimeout(end, 480);
    return () => {
      window.clearTimeout(t);
      end();
    };
  }, [ref, key]);
}

/** The moment of a decision: the given clock, or the real one (called from event handlers) */
function stamp(now?: number) {
  return now ?? Date.now();
}

function durationLabel(min: number) {
  if (min % 60 === 0) {
    const h = min / 60;
    return `${h} ${h === 1 ? "hour" : "hours"}`;
  }
  return `${min} min`;
}

function timeLeft(ms: number) {
  const min = Math.max(1, Math.ceil(ms / 60_000));
  if (min < 60) return `${min} min left`;
  const h = Math.floor(min / 60);
  const m = min % 60;
  return m ? `${h} h ${m} min left` : `${h} h left`;
}

function clockTime(ms: number) {
  return new Date(ms).toLocaleTimeString("en-US", { hour: "2-digit", minute: "2-digit" });
}

function initials(name: string) {
  return (
    name
      .split(/\s+/)
      .filter(Boolean)
      .slice(0, 2)
      .map((w) => w[0]?.toUpperCase())
      .join("") || "?"
  );
}

/* ---------- Icons (Hugeicons Free, MIT) ---------- */

const WarnIcon = () => (
  <svg className="ui-prqc__ico" viewBox="0 0 24 24" aria-hidden="true">
    <path d="M5.32 9.8C7.73 5.53 8.94 3.4 10.6 2.85a4.4 4.4 0 0 1 2.8 0c1.66.55 2.87 2.68 5.28 6.95 2.41 4.26 3.62 6.4 3.26 8.13a4.5 4.5 0 0 1-1.4 2.48C19.24 21.5 16.82 21.5 12 21.5s-7.24 0-8.54-1.09a4.5 4.5 0 0 1-1.4-2.48c-.36-1.74.85-3.87 3.26-8.13Z" />
    <path d="M12 8.5v4.5M12 16.5v.01" />
  </svg>
);

const StopIcon = () => (
  <svg className="ui-prqc__ico" viewBox="0 0 24 24" aria-hidden="true">
    <circle cx="12" cy="12" r="9.5" />
    <path d="M12 7.5v5.5M12 16.5v.01" />
  </svg>
);

const CheckIcon = () => (
  <svg className="ui-prqc__ico" viewBox="0 0 24 24" aria-hidden="true">
    <circle cx="12" cy="12" r="9.5" />
    <path d="m8 12.5 2.6 2.5L16 9.5" />
  </svg>
);

const CrossIcon = () => (
  <svg className="ui-prqc__ico" viewBox="0 0 24 24" aria-hidden="true">
    <circle cx="12" cy="12" r="9.5" />
    <path d="m14.8 9.2-5.6 5.6M9.2 9.2l5.6 5.6" />
  </svg>
);

const ClockIcon = () => (
  <svg className="ui-prqc__ico" viewBox="0 0 24 24" aria-hidden="true">
    <circle cx="12" cy="12" r="9.5" />
    <path d="M12 7.5V12l2.5 2.5" />
  </svg>
);

const DotIcon = () => (
  <svg className="ui-prqc__ico" viewBox="0 0 24 24" aria-hidden="true">
    <circle cx="12" cy="12" r="2.5" fill="currentColor" stroke="none" />
  </svg>
);

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-prqc */
.ui-prqc {
  --ui-prqc-card: var(--aui-surface, #ffffff);
  --ui-prqc-strong: var(--aui-ink, #000000);
  --ui-prqc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-prqc-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-prqc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-prqc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.27));
  --ui-prqc-line: var(--aui-border, rgba(0, 0, 0, 0.07));
  --ui-prqc-wash: var(--aui-subtle, rgba(0, 0, 0, 0.05));
  --ui-prqc-chip: rgba(0, 0, 0, 0.055);
  --ui-prqc-amber: #b45309;
  --ui-prqc-amber-bg: color-mix(in srgb, var(--aui-amber, #f5a524) 20%, transparent);
  --ui-prqc-red: var(--aui-danger, #d92d20);
  --ui-prqc-red-bg: color-mix(in srgb, var(--aui-red, #f04438) 12%, transparent);
  --ui-prqc-ok: var(--aui-success, #1e8a4f);
  --ui-prqc-bar: var(--aui-green, #45a96b);
  --ui-prqc-plus: #1e8a4f;
  --ui-prqc-minus: #d92d20;
  --ui-prqc-solid: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-prqc-solid-hover: rgba(0, 0, 0, 0.8);
  --ui-prqc-on-solid: var(--aui-on-primary, #fcfcfc);
  --ui-prqc-danger: var(--aui-danger, #e5372a);
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-prqc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-prqc-shadow-hover: 0 0 0 0.5px rgba(0, 0, 0, 0.12), 0 1px 1px -1px rgba(0, 0, 0, 0.12), 0 1px 3px 0 rgba(0, 0, 0, 0.07);
  --ui-prqc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-prqc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  box-sizing: border-box;
  container-type: inline-size;
  position: relative;
  width: 100%;
  max-width: 420px;
  border-radius: calc(var(--aui-radius-lg, 10px) + 2px);
  background: var(--ui-prqc-card);
  box-shadow: var(--aui-shadow-card, var(--ui-prqc-shadow));
  color: var(--ui-prqc-ink);
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  text-align: start;
  -webkit-font-smoothing: antialiased;
  outline: none;
  transition: height 440ms var(--ui-prqc-ease);
}
.ui-prqc[data-folding] { overflow: hidden; }
.ui-prqc *, .ui-prqc *::before, .ui-prqc *::after { box-sizing: border-box; }
.ui-prqc p { margin: 0; }
:where(.ui-prqc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
.ui-prqc button:focus-visible, .ui-prqc:focus-visible { outline: 2px solid var(--ui-prqc-focus); outline-offset: 2px; }
.ui-prqc svg { display: block; flex: none; }
.ui-prqc .ui-prqc__ico { fill: none; stroke: currentColor; stroke-width: 1.5; stroke-linecap: round; stroke-linejoin: round; }

.ui-prqc__ask, .ui-prqc__line { animation: ui-prqc-in 360ms var(--ui-prqc-ease) 60ms both; }

/* Who, what, why and the preview */
.ui-prqc__head { display: flex; align-items: flex-start; gap: 10px; padding: 16px 16px 0; }
.ui-prqc__avatar {
  display: grid;
  place-items: center;
  flex: none;
  width: 32px;
  height: 32px;
  overflow: hidden;
  border-radius: 8px;
  background: var(--ui-prqc-card);
  box-shadow: var(--ui-prqc-shadow);
  color: var(--ui-prqc-strong);
}
.ui-prqc__avatar > svg, .ui-prqc__avatar > img { width: 18px; height: 18px; }
.ui-prqc__initials { font-size: 12px; font-weight: 500; letter-spacing: 0.02em; color: var(--ui-prqc-muted); }
.ui-prqc__who { flex: 1; min-width: 0; }
.ui-prqc__title { font-size: 14px; line-height: 20px; color: var(--ui-prqc-strong); overflow-wrap: anywhere; }
.ui-prqc__title strong { font-weight: 500; }
.ui-prqc__soft { color: var(--ui-prqc-muted); font-weight: 400; }
.ui-prqc__target { display: flex; align-items: center; gap: 5px; min-width: 0; color: var(--ui-prqc-muted); font-size: 13px; line-height: 18px; }
.ui-prqc__target > span:last-child { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ui-prqc__tool { display: grid; place-items: center; flex: none; width: 14px; height: 14px; color: var(--ui-prqc-strong); }
.ui-prqc__tool > svg { width: 14px; height: 14px; }

.ui-prqc__risk {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  flex: none;
  height: 20px;
  padding: 0 6px 0 5px;
  border-radius: calc(var(--aui-radius-sm, 5px));
  background: var(--ui-prqc-amber-bg);
  color: var(--ui-prqc-amber);
  font-size: 12px;
  font-weight: 500;
  line-height: 16px;
  white-space: nowrap;
}
.ui-prqc__risk svg { width: 12px; height: 12px; stroke-width: 1.8; }
.ui-prqc[data-risk="destructive"] .ui-prqc__risk { background: var(--ui-prqc-red-bg); color: var(--ui-prqc-red); }

.ui-prqc__reason {
  margin: 12px 16px 0 58px !important;
  padding: 0 0 0 12px;
  border-inline-start: 1px solid var(--ui-prqc-line);
  color: var(--ui-prqc-text);
  font-size: 13px;
  line-height: 19.5px;
  white-space: pre-line;
  overflow-wrap: anywhere;
}

.ui-prqc__preview { margin-top: 16px; padding: 12px 16px 8px; border-top: 0.5px solid var(--ui-prqc-line); }
.ui-prqc__ptitle { display: flex; align-items: center; gap: 6px; color: var(--ui-prqc-muted); font-size: 13px; }
.ui-prqc__count {
  display: inline-grid;
  place-items: center;
  min-width: 18px;
  height: 18px;
  padding: 0 4px;
  border-radius: 5px;
  box-shadow: var(--ui-prqc-shadow);
  color: var(--ui-prqc-ink);
  font-size: 11px;
  font-weight: 500;
  font-variant-numeric: tabular-nums;
}
.ui-prqc__rows { margin: 4px 0 0; padding: 0; list-style: none; }
.ui-prqc__row {
  display: flex;
  align-items: center;
  gap: 12px;
  min-height: 32px;
  animation: ui-prqc-rise 420ms var(--ui-prqc-ease) both;
  animation-delay: calc(var(--i, 0) * 70ms + 140ms);
}
.ui-prqc__ricon { display: grid; place-items: center; flex: none; width: 16px; height: 16px; color: var(--ui-prqc-muted); }
.ui-prqc__ricon > svg { width: 16px; height: 16px; }
.ui-prqc__rlabel { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 14px; color: var(--ui-prqc-strong); }
.ui-prqc__meta { flex: none; max-width: 45%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--ui-prqc-muted); font-size: 13px; font-variant-numeric: tabular-nums; }
.ui-prqc__plus { color: var(--ui-prqc-plus); }
.ui-prqc__minus { color: var(--ui-prqc-minus); }
.ui-prqc__more {
  margin: 0 0 4px 22px !important;
  padding: 2px 6px !important;
  border-radius: 5px;
  color: var(--ui-prqc-muted);
  font-size: 13px;
  transition: color 140ms ease, background-color 140ms ease;
  animation: ui-prqc-rise 420ms var(--ui-prqc-ease) 360ms both;
}
.ui-prqc__more:hover { color: var(--ui-prqc-ink); background: var(--ui-prqc-wash); }

/* How long, then Deny and Allow – under a hairline */
.ui-prqc__foot { padding: 12px 16px 16px; border-top: 0.5px solid var(--ui-prqc-line); }
.ui-prqc__card:not(:has(.ui-prqc__preview)) { padding-bottom: 16px; }
.ui-prqc__scopes { display: grid; grid-auto-columns: 1fr; grid-auto-flow: column; gap: 8px; }
:where(.ui-prqc) .ui-prqc__scope {
  height: 26px;
  padding: 0 8px;
  border-radius: calc(var(--aui-radius-sm, 5px) + 1px);
  background: var(--ui-prqc-wash);
  color: var(--ui-prqc-text);
  font-size: 13px;
  white-space: nowrap;
  transition: background-color 180ms ease, color 180ms ease, box-shadow 180ms ease;
}
.ui-prqc__scope:hover { color: var(--ui-prqc-strong); }
:where(.ui-prqc) .ui-prqc__scope[aria-checked="true"] { background: var(--ui-prqc-card); box-shadow: var(--ui-prqc-shadow); color: var(--ui-prqc-strong); font-weight: 500; }
.ui-prqc__note { margin: 8px 0 0 !important; color: var(--ui-prqc-muted); font-size: 12px; line-height: 16px; }
.ui-prqc__actions { display: flex; justify-content: flex-end; flex-wrap: wrap; gap: 8px; margin-top: 12px; }
:where(.ui-prqc) .ui-prqc__btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  min-width: 0;
  max-width: 100%;
  height: 30px;
  padding: 0 6px 0 12px;
  border-radius: calc(var(--aui-radius, 7px) - 1px);
  font-size: 14px;
  font-weight: 500;
  white-space: nowrap;
  transition: background-color 140ms ease, box-shadow 140ms ease, transform 160ms var(--ui-prqc-ease);
}
.ui-prqc__btn:active { transform: scale(0.97); }
:where(.ui-prqc) .ui-prqc__deny { background: var(--ui-prqc-card); box-shadow: var(--ui-prqc-shadow); color: var(--ui-prqc-strong); }
.ui-prqc__deny:hover { box-shadow: var(--ui-prqc-shadow-hover); }
:where(.ui-prqc) .ui-prqc__allow { background: var(--ui-prqc-solid); color: var(--ui-prqc-on-solid); }
.ui-prqc__allow:hover { background: var(--ui-prqc-solid-hover); }
:where(.ui-prqc[data-risk="destructive"]) .ui-prqc__allow { background: var(--ui-prqc-danger); color: #ffffff; }
.ui-prqc[data-risk="destructive"] .ui-prqc__allow:hover { background: color-mix(in srgb, var(--ui-prqc-danger) 88%, #000); }
.ui-prqc__swap { min-width: 0; overflow: hidden; text-overflow: ellipsis; animation: ui-prqc-swap 260ms var(--ui-prqc-ease) both; }
.ui-prqc__kbd {
  display: inline-grid;
  place-items: center;
  flex: none;
  min-width: 18px;
  height: 18px;
  padding: 0 4px;
  border-radius: 4px;
  background: var(--ui-prqc-chip);
  color: var(--ui-prqc-muted);
  font-family: inherit;
  font-size: 10.5px;
  font-weight: 500;
  line-height: 1;
}
.ui-prqc__allow .ui-prqc__kbd { background: rgba(255, 255, 255, 0.18); color: rgba(255, 255, 255, 0.78); }

/* Decided: the card itself becomes one line */
.ui-prqc__line { position: relative; }
.ui-prqc__linecard { display: flex; align-items: center; gap: 10px; min-height: 60px; padding: 10px 12px 10px 18px; }
.ui-prqc__mark { display: grid; place-items: center; flex: none; width: 17px; height: 17px; color: var(--ui-prqc-ok); animation: ui-prqc-pop 520ms cubic-bezier(0.34, 1.56, 0.64, 1) 140ms both; }
.ui-prqc__mark svg { width: 17px; height: 17px; stroke-width: 1.6; }
.ui-prqc__line[data-tone="no"] .ui-prqc__mark { color: var(--ui-prqc-red); }
.ui-prqc__line[data-tone="off"] .ui-prqc__mark { color: var(--ui-prqc-muted); }
.ui-prqc__linetext { flex: 1; min-width: 0; }
.ui-prqc__linetitle { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--ui-prqc-strong); font-size: 14px; line-height: 20px; }
.ui-prqc__linetitle strong { font-weight: 500; }
.ui-prqc__linesub { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--ui-prqc-muted); font-size: 13px; line-height: 18px; font-variant-numeric: tabular-nums; }
:where(.ui-prqc) .ui-prqc__undo {
  flex: none;
  height: 30px;
  padding: 0 10px;
  border-radius: calc(var(--aui-radius, 7px) - 1px);
  color: var(--ui-prqc-text);
  font-size: 13px;
  font-weight: 500;
  transition: background-color 140ms ease, color 140ms ease;
}
.ui-prqc__undo:hover { background: var(--ui-prqc-wash); color: var(--ui-prqc-strong); }
.ui-prqc__drain { position: absolute; left: 4px; right: 4px; bottom: 0; height: 2px; overflow: hidden; border-radius: 0 0 2px 2px; }
.ui-prqc__drain > span { display: block; height: 100%; border-radius: 2px; background: var(--ui-prqc-bar); transition: width 1s linear; }

@keyframes ui-prqc-in { from { opacity: 0; } }
@keyframes ui-prqc-rise { from { opacity: 0; transform: translateY(6px); } }
@keyframes ui-prqc-swap { from { opacity: 0; transform: translateY(3px); filter: blur(2px); } }
@keyframes ui-prqc-pop { from { opacity: 0; transform: scale(0.4); } }

/* Narrow cards (phones): the reason loses its indent, the buttons share the width, no keyboard hints */
@container (max-width: 340px) {
  .ui-prqc__reason { margin-inline-start: 14px !important; }
  .ui-prqc__head, .ui-prqc__preview { padding-inline: 14px; }
  .ui-prqc__foot { padding-inline: 14px; }
  .ui-prqc__actions > .ui-prqc__btn { flex: 1; padding: 0 10px; }
  .ui-prqc__kbd { display: none; }
}
/* Touch screens: taller choices and buttons, no keyboard hints */
@media (pointer: coarse) {
  :where(.ui-prqc) .ui-prqc__scope { height: 36px; }
  :where(.ui-prqc) .ui-prqc__btn { height: 40px; padding: 0 16px; }
  :where(.ui-prqc) .ui-prqc__undo { height: 36px; }
  .ui-prqc__kbd { display: none; }
}
@media (prefers-reduced-motion: reduce) {
  .ui-prqc, .ui-prqc * { transition: none !important; animation: none !important; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-prqc {
  --ui-prqc-card: var(--aui-surface, #1c1c1e);
  --ui-prqc-strong: var(--aui-ink, #ffffff);
  --ui-prqc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-prqc-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-prqc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-prqc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.3));
  --ui-prqc-line: var(--aui-border, rgba(255, 255, 255, 0.08));
  --ui-prqc-wash: var(--aui-subtle, rgba(255, 255, 255, 0.08));
  --ui-prqc-chip: rgba(255, 255, 255, 0.1);
  --ui-prqc-amber: #f5b25a;
  --ui-prqc-amber-bg: color-mix(in srgb, var(--aui-amber, #f5a524) 18%, transparent);
  --ui-prqc-red: #ff8a7a;
  --ui-prqc-red-bg: color-mix(in srgb, var(--aui-red, #ff6b5f) 18%, transparent);
  --ui-prqc-ok: var(--aui-green, #5fc88a);
  --ui-prqc-bar: #3fae6c;
  --ui-prqc-plus: #5fc88a;
  --ui-prqc-minus: #ff8a7a;
  --ui-prqc-solid: var(--aui-primary, rgba(255, 255, 255, 0.9));
  --ui-prqc-solid-hover: rgba(255, 255, 255, 0.82);
  --ui-prqc-on-solid: var(--aui-on-primary, #161618);
  --ui-prqc-danger: #e5483b;
  --ui-prqc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-prqc-shadow-hover: 0 0 0 0.5px rgba(255, 255, 255, 0.16), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-prqc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
:where(.dark, [data-theme="dark"]) .ui-prqc__allow .ui-prqc__kbd { background: rgba(0, 0, 0, 0.1); color: rgba(0, 0, 0, 0.55); }
:where(.dark, [data-theme="dark"]) .ui-prqc[data-risk="destructive"] .ui-prqc__allow .ui-prqc__kbd { background: rgba(255, 255, 255, 0.18); color: rgba(255, 255, 255, 0.8); }
`;
