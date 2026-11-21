"use client";

import {
  useCallback,
  useEffect,
  useId,
  useLayoutEffect,
  useRef,
  useState,
  useSyncExternalStore,
  type KeyboardEvent,
  type ReactNode,
  type RefObject,
} from "react";

/*
 * Approval Card (clean style) – an agent asks before it acts, in a single self-contained file.
 * One flat white card with 0.5px hairlines: the action with an icon tile and a risk badge, the
 * concrete values, then a footer row with "Always allow", Deny and Approve and their shortcuts
 * (⌘↵ / Esc). An optional countdown pauses while you look at the card. Once decided, the content
 * fades and blurs out and the card glides down to one quiet row with a check or a cross that
 * draws itself – "Approved · just now".
 * The styles are injected below, so no extra files are needed.
 */

export type ApprovalRisk = "low" | "medium" | "high";
export type ApprovalStatus = "pending" | "approved" | "denied";
export type ApprovalDenyReason = "user" | "timeout";

export type ApprovalDetail = {
  /** Short label in the left column, e.g. "To" */
  label: string;
  /** The concrete value – truncates instead of wrapping */
  value: ReactNode;
};

export type ApprovalCardProps = {
  /** The action, e.g. "Send campaign email" – also the card's accessible name */
  title: string;
  /** One line of context below the title; truncates */
  description?: ReactNode;
  /** Tinted badge in the header (gray, amber, red); leave out to hide it */
  risk?: ApprovalRisk;
  /** Icon in the 32px header tile – defaults to a shield; SVGs get a 16px stroke style */
  icon?: ReactNode;
  /** Key-value rows in the preview panel */
  details?: ApprovalDetail[];
  /** Custom content above the details, e.g. recipients or a diff */
  preview?: ReactNode;
  /** Used as the preview when preview isn't set */
  children?: ReactNode;
  /** Controlled status; setting it back to "pending" starts a fresh request */
  status?: ApprovalStatus;
  /** Starting status when uncontrolled */
  defaultStatus?: ApprovalStatus;
  /** Called on Approve or ⌘/Ctrl+Enter. Return a promise to show a spinner and lock the card; a rejection keeps it pending */
  onApprove?: (result: { always: boolean }) => void | Promise<unknown>;
  /** Called on Deny, Escape, or when the countdown runs out */
  onDeny?: (result: { reason: ApprovalDenyReason }) => void;
  /** Shows an Edit button before Deny */
  onEdit?: () => void;
  /** Seconds until the request expires – quiet "Expires in 0:42" text next to the buttons, paused while hovered or focused */
  expiresIn?: number;
  /** Called when the countdown runs out, right before onDeny({ reason: "timeout" }) */
  onExpire?: () => void;
  /** Show the "Always allow this action" checkbox */
  allowAlways?: boolean;
  /** Label of the checkbox */
  alwaysLabel?: string;
  /** Primary button label */
  approveLabel?: string;
  /** Quiet button label */
  denyLabel?: string;
  /** Edit button label */
  editLabel?: string;
  /** Show the ⌘↵ / Esc hints on the buttons – the shortcuts work either way */
  shortcuts?: boolean;
  /** Small label over the header, e.g. "Step 4 · gmail.send" */
  label?: ReactNode;
  /** Where the buttons sit: in a footer under a hairline ("tray"), or right under the content without one ("card") */
  actions?: "tray" | "card";
  className?: string;
};

type Phase = "pending" | "leaving" | "resolved";
type Outcome = { status: Exclude<ApprovalStatus, "pending">; at: number; always: boolean; reason?: ApprovalDenyReason };

const RISK_WORD: Record<ApprovalRisk, string> = { low: "Low", medium: "Medium", high: "High" };

export function ApprovalCard({
  title,
  description,
  risk,
  icon,
  details,
  preview,
  children,
  status: statusProp,
  defaultStatus = "pending",
  onApprove,
  onDeny,
  onEdit,
  expiresIn,
  onExpire,
  allowAlways = true,
  alwaysLabel = "Always allow this action",
  approveLabel = "Approve",
  denyLabel = "Deny",
  editLabel = "Edit",
  shortcuts = true,
  label,
  actions = "tray",
  className,
}: ApprovalCardProps) {
  const id = useId();
  const root = useRef<HTMLDivElement>(null);
  const doneRow = useRef<HTMLDivElement>(null);
  const approveBtn = useRef<HTMLButtonElement>(null);

  const [statusState, setStatusState] = useState<ApprovalStatus>(defaultStatus);
  const status = statusProp ?? statusState;
  const [always, setAlways] = useState(false);
  const [busy, setBusy] = useState(false);
  const [outcome, setOutcome] = useState<Outcome | null>(() => (status === "pending" ? null : { status, at: 0, always: false }));
  const [phase, setPhase] = useState<Phase>(status === "pending" ? "pending" : "resolved");
  const [announce, setAnnounce] = useState("");
  // How the request is being answered – set by the handlers, read when the status lands
  const [answer, setAnswer] = useState<{ always: boolean; reason?: ApprovalDenyReason; at: number }>({ always: false, at: 0 });
  const focusAfter = useRef(false);

  // The countdown, in ms, paused while the card is hovered or focused
  const total = expiresIn != null && Number.isFinite(expiresIn) && expiresIn > 0 ? expiresIn * 1000 : null;
  const [left, setLeft] = useState(total);
  const [hovered, setHovered] = useState(false);
  const [focused, setFocused] = useState(false);

  // Status changed from outside (or by us): leave for the resolved row, or start a fresh request
  const [seen, setSeen] = useState(status);
  if (status !== seen) {
    setSeen(status);
    if (status === "pending") {
      setPhase("pending");
      setOutcome(null);
      setAlways(false);
      setBusy(false);
      setLeft(total);
    } else {
      setOutcome({ status, at: answer.at, always: status === "approved" && answer.always, reason: status === "denied" ? answer.reason : undefined });
      setPhase("leaving");
      setBusy(false);
      const verb = status === "approved" ? "Approved" : answer.reason === "timeout" ? "Expired" : "Denied";
      setAnnounce(`${verb}: ${title}`);
    }
  }

  const settle = useCallback(
    (next: Exclude<ApprovalStatus, "pending">) => {
      focusAfter.current ||= !!root.current?.contains(document.activeElement);
      if (statusProp === undefined) setStatusState(next);
    },
    [statusProp],
  );

  const approve = () => {
    if (phase !== "pending" || busy) return;
    // Remember now whether the keyboard is in the card – the row takes the focus once the answer lands
    focusAfter.current = !!root.current?.contains(document.activeElement);
    setAnswer({ always, at: Date.now() });
    let result: void | Promise<unknown>;
    try {
      result = onApprove?.({ always });
    } catch {
      return;
    }
    if (result && typeof (result as Promise<unknown>).then === "function") {
      setBusy(true);
      (result as Promise<unknown>).then(
        () => {
          setBusy(false);
          settle("approved");
        },
        () => {
          // The action didn't start – the request stays open
          setBusy(false);
          approveBtn.current?.focus({ preventScroll: true });
        },
      );
    } else {
      settle("approved");
    }
  };

  const deny = (reason: ApprovalDenyReason) => {
    if (phase !== "pending" || (busy && reason === "user")) return;
    setAnswer({ always: false, reason, at: Date.now() });
    if (reason === "timeout") onExpire?.();
    onDeny?.({ reason });
    settle("denied");
  };

  // Tick the countdown once per second of visible time; hover and focus pause it
  const paused = hovered || focused || busy || phase !== "pending";
  const denyRef = useRef(deny);
  useLayoutEffect(() => {
    denyRef.current = deny;
  });
  useEffect(() => {
    if (left == null || paused) return;
    if (left <= 0) {
      denyRef.current("timeout");
      return;
    }
    const t = window.setTimeout(() => setLeft((l) => (l == null ? l : Math.max(0, l - 1000))), Math.min(1000, left));
    return () => window.clearTimeout(t);
  }, [left, paused]);

  // The card leaves: blur it out while the tray glides down to the row, then drop it
  useEffect(() => {
    if (phase !== "leaving") return;
    const t = window.setTimeout(() => setPhase("resolved"), reducedMotion() ? 0 : 480);
    return () => window.clearTimeout(t);
  }, [phase]);

  // Focus follows the decision to the resolved row when it was inside the card
  useLayoutEffect(() => {
    if (phase !== "leaving") return;
    const inside = focusAfter.current || !!root.current?.contains(document.activeElement);
    focusAfter.current = false;
    if (inside) doneRow.current?.focus({ preventScroll: true });
  }, [phase]);

  useGlide(root, phase === "pending" ? "pending" : "done");

  // A decision that came in through the status prop gets its time stamp right after it lands
  useEffect(() => {
    if (!outcome || outcome.at) return;
    const t = window.setTimeout(() => setOutcome((o) => (o && !o.at ? { ...o, at: Date.now() } : o)), 0);
    return () => window.clearTimeout(t);
  }, [outcome]);

  // "just now", "2m ago" – kept fresh while the row is visible
  const [, setNow] = useState(0);
  useEffect(() => {
    if (!outcome) return;
    const t = window.setInterval(() => setNow((n) => n + 1), 30_000);
    return () => window.clearInterval(t);
  }, [outcome]);

  const mac = useIsMac();
  const seconds = left == null ? null : Math.ceil(left / 1000);
  const clock = seconds == null ? null : `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
  const content = preview ?? children;
  const hasPanel = content != null || (details && details.length > 0);
  const showPending = phase !== "resolved";

  const onKeyDown = (e: KeyboardEvent<HTMLDivElement>) => {
    if (phase !== "pending") return;
    if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) {
      e.preventDefault();
      approve();
    } else if (e.key === "Escape") {
      e.preventDefault();
      e.stopPropagation();
      deny("user");
    }
  };

  const buttons = (
    <div className="ui-apcc__buttons">
      {onEdit && (
        <button type="button" className="ui-apcc__btn ui-apcc__btn--ghost" aria-disabled={busy || undefined} onClick={() => !busy && onEdit()}>
          <PencilIcon />
          <span dir="auto">{editLabel}</span>
        </button>
      )}
      <button
        type="button"
        className="ui-apcc__btn ui-apcc__btn--ghost"
        aria-keyshortcuts="Escape"
        aria-disabled={busy || undefined}
        onClick={() => deny("user")}
      >
        <span dir="auto">{denyLabel}</span>
        {shortcuts && (
          <kbd className="ui-apcc__kbd" aria-hidden="true">
            Esc
          </kbd>
        )}
      </button>
      <button
        ref={approveBtn}
        type="button"
        className="ui-apcc__btn ui-apcc__btn--primary"
        aria-keyshortcuts="Meta+Enter Control+Enter"
        aria-disabled={busy || undefined}
        onClick={approve}
      >
        <span dir="auto">{approveLabel}</span>
        {busy ? (
          <Spinner />
        ) : (
          shortcuts && (
            <kbd className="ui-apcc__kbd" aria-hidden="true">
              {mac ? "⌘" : "Ctrl"}
              <EnterGlyph />
            </kbd>
          )
        )}
      </button>
    </div>
  );

  const countdown =
    clock != null && phase === "pending" ? (
      <span className="ui-apcc__clock" data-soon={(seconds ?? 99) <= 10 || undefined} data-paused={paused || undefined} aria-hidden="true">
        Expires in {clock}
      </span>
    ) : null;

  return (
    <div
      ref={root}
      role="group"
      aria-labelledby={`${id}-title`}
      aria-describedby={[description != null ? `${id}-desc` : "", clock != null ? `${id}-clock` : ""].filter(Boolean).join(" ") || undefined}
      aria-busy={busy || undefined}
      className={["ui-apcc", className].filter(Boolean).join(" ")}
      data-phase={phase}
      data-status={outcome?.status ?? "pending"}
      data-actions={actions}
      onKeyDown={onKeyDown}
      onPointerEnter={() => setHovered(true)}
      onPointerLeave={() => setHovered(false)}
      onFocus={() => setFocused(true)}
      onBlur={(e) => {
        if (!e.currentTarget.contains(e.relatedTarget as Node | null)) setFocused(false);
      }}
    >
      <style href="ui-approval-card-clean" precedence="default">
        {css}
      </style>
      <span className="ui-apcc-sr" role="status" aria-live="polite">
        {announce}
      </span>
      {clock != null && phase === "pending" && (
        <span className="ui-apcc-sr" id={`${id}-clock`}>
          {`Expires in ${seconds} ${seconds === 1 ? "second" : "seconds"} unless approved – then it is denied.${paused ? " Paused while you look at it." : ""}`}
        </span>
      )}

      {showPending && (
        <div className="ui-apcc__pending" inert={phase !== "pending"}>
          {label != null && (
            <div className="ui-apcc__label" dir="auto">
              {label}
            </div>
          )}
          <div className="ui-apcc__card">
            <div className="ui-apcc__head">
              <span className="ui-apcc__icon" aria-hidden="true">
                {icon ?? <ShieldIcon />}
              </span>
              <div className="ui-apcc__heading">
                <p className="ui-apcc__title" id={`${id}-title`} dir="auto" title={title}>
                  {title}
                </p>
                {description != null && (
                  <p className="ui-apcc__desc" id={`${id}-desc`} dir="auto">
                    {description}
                  </p>
                )}
              </div>
              {risk && (
                <span className="ui-apcc__risk" data-risk={risk}>
                  {RISK_WORD[risk]}
                  <span className="ui-apcc__risk-word"> risk</span>
                </span>
              )}
            </div>

            {hasPanel && (
              <div className="ui-apcc__panel">
                {content != null && <div className="ui-apcc__preview">{content}</div>}
                {details && details.length > 0 && (
                  <dl className="ui-apcc__details">
                    {details.map((d, i) => (
                      <div className="ui-apcc__detail" key={`${d.label}-${i}`}>
                        <dt dir="auto">{d.label}</dt>
                        <dd dir="auto" title={typeof d.value === "string" ? d.value : undefined}>
                          {d.value}
                        </dd>
                      </div>
                    ))}
                  </dl>
                )}
              </div>
            )}

            {/* One footer row in the card: the checkbox on the start side, the countdown and the buttons on the end */}
            <div className="ui-apcc__foot">
              {allowAlways && (
                <label className="ui-apcc__check" data-disabled={busy || undefined}>
                  <input type="checkbox" checked={always} aria-disabled={busy || undefined} onChange={(e) => !busy && setAlways(e.target.checked)} />
                  <span className="ui-apcc__box" aria-hidden="true">
                    <svg viewBox="0 0 16 16">
                      <path d="M4 8.4 6.6 11 12 5.2" />
                    </svg>
                  </span>
                  <span dir="auto">{alwaysLabel}</span>
                </label>
              )}
              <div className="ui-apcc__end">
                {countdown}
                {buttons}
              </div>
            </div>
          </div>
        </div>
      )}

      {outcome && phase !== "pending" && (
        <div ref={doneRow} className="ui-apcc__done" tabIndex={-1} aria-label={`${title} – ${resolvedWord(outcome)}`}>
          <span className="ui-apcc__done-icon" aria-hidden="true">
            {outcome.status === "approved" ? (
              <svg viewBox="0 0 16 16">
                <path d="M4.2 8.3 6.8 10.8 11.8 5.4" pathLength={1} />
              </svg>
            ) : (
              <svg viewBox="0 0 16 16">
                <path d="M5.2 5.2 10.8 10.8" pathLength={1} />
                <path d="M10.8 5.2 5.2 10.8" pathLength={1} />
              </svg>
            )}
          </span>
          <span className="ui-apcc__done-title" dir="auto" title={title}>
            {title}
          </span>
          <span className="ui-apcc__done-meta" aria-hidden="true">
            {resolvedWord(outcome)}
            <span className="ui-apcc__done-time"> · {ago(outcome.at)}</span>
          </span>
        </div>
      )}
    </div>
  );
}

/* ---------- Helpers ---------- */

function resolvedWord(o: Outcome) {
  if (o.status === "approved") return o.always ? "Always allowed" : "Approved";
  return o.reason === "timeout" ? "Expired" : "Denied";
}

function ago(at: number) {
  if (!at) return "just now";
  const s = Math.max(0, Math.round((Date.now() - at) / 1000));
  if (s < 45) return "just now";
  const m = Math.round(s / 60);
  if (m < 60) return `${m}m ago`;
  const h = Math.round(m / 60);
  return h < 24 ? `${h}h ago` : `${Math.round(h / 24)}d ago`;
}

function reducedMotion() {
  return typeof window !== "undefined" && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
}

const noSubscribe = () => () => {};
const isMacPlatform = () => {
  const nav = navigator as Navigator & { userAgentData?: { platform?: string } };
  return /mac|iphone|ipad|ipod/i.test(nav.userAgentData?.platform ?? nav.platform ?? "");
};
/** ⌘ on Apple platforms, Ctrl elsewhere – ⌘ while rendering on the server */
function useIsMac() {
  return useSyncExternalStore(noSubscribe, isMacPlatform, () => true);
}

/** Glides the element's height from what it was to what it is whenever `key` changes */
function useGlide(ref: RefObject<HTMLElement | null>, key: string) {
  const last = useRef(0);
  const busy = useRef(false);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    last.current = el.offsetHeight;
    const ro = new ResizeObserver(() => {
      if (!busy.current) last.current = el.offsetHeight;
    });
    ro.observe(el);
    return () => ro.disconnect();
  }, [ref]);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const from = last.current;
    el.style.height = "";
    const to = el.offsetHeight;
    if (!from || Math.abs(from - to) < 1 || reducedMotion()) {
      last.current = to;
      return;
    }
    busy.current = true;
    el.style.height = `${from}px`;
    void el.offsetHeight;
    el.style.height = `${to}px`;
    const end = () => {
      busy.current = false;
      el.style.height = "";
      last.current = el.offsetHeight;
    };
    const onEnd = (e: TransitionEvent) => e.target === el && e.propertyName === "height" && end();
    el.addEventListener("transitionend", onEnd);
    const t = window.setTimeout(end, 800);
    return () => {
      window.clearTimeout(t);
      el.removeEventListener("transitionend", onEnd);
    };
  }, [ref, key]);
}

/* ---------- Icons ---------- */

const ShieldIcon = () => (
  <svg viewBox="0 0 24 24">
    <path d="M18.7 3.5C16.8 2.55 14.5 2 12 2s-4.8.55-6.7 1.5C4.36 3.96 3.9 4.19 3.45 4.91 3 5.64 3 6.34 3 7.75v3.49c0 5.68 4.54 8.84 7.17 10.2.74.37 1.1.56 1.83.56s1.09-.19 1.83-.56C16.46 20.08 21 16.92 21 11.24V7.75c0-1.41 0-2.11-.45-2.84-.45-.72-.91-.95-1.84-1.41Z" />
    <path d="m9 12 2 2 4-4.5" />
  </svg>
);

const PencilIcon = () => (
  <svg className="ui-apcc__btn-icon" viewBox="0 0 16 16" aria-hidden="true">
    <path d="M10.9 3.1 12.9 5.1M3 13l.6-2.6 7.6-7.6a1.4 1.4 0 0 1 2 2l-7.6 7.6Z" />
  </svg>
);

const EnterGlyph = () => (
  <svg viewBox="0 0 12 12" width="11" height="11" aria-hidden="true">
    <path d="M9.5 2.5v3.8a1 1 0 0 1-1 1H2.8M4.6 5.3 2.6 7.3l2 2" />
  </svg>
);

const Spinner = () => (
  <svg className="ui-apcc__spinner" viewBox="0 0 16 16" aria-hidden="true">
    <circle cx="8" cy="8" r="5.6" />
    <path d="M8 2.4a5.6 5.6 0 0 1 5.6 5.6" />
  </svg>
);

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-apcc */
.ui-apcc {
  --ui-apcc-card: var(--aui-surface, #ffffff);
  --ui-apcc-strong: var(--aui-ink, #000000);
  --ui-apcc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-apcc-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-apcc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-apcc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.27));
  --ui-apcc-line: var(--aui-border, rgba(0, 0, 0, 0.08));
  --ui-apcc-wash: var(--aui-subtle, rgba(0, 0, 0, 0.04));
  --ui-apcc-kbd: rgba(0, 0, 0, 0.06);
  --ui-apcc-amber: #8f6a00;
  --ui-apcc-amber-bg: color-mix(in srgb, var(--aui-amber, #f5b800) 15%, transparent);
  --ui-apcc-red: var(--aui-danger, #c4320a);
  --ui-apcc-red-bg: color-mix(in srgb, var(--aui-red, #f04438) 10%, transparent);
  --ui-apcc-gray-bg: rgba(0, 0, 0, 0.05);
  --ui-apcc-ok: var(--aui-success, #1e8a4f);
  --ui-apcc-ok-bg: color-mix(in srgb, var(--aui-green, #5fc88a) 16%, transparent);
  --ui-apcc-no: rgba(0, 0, 0, 0.55);
  --ui-apcc-no-bg: rgba(0, 0, 0, 0.06);
  --ui-apcc-soon: var(--aui-warning, #b25e00);
  --ui-apcc-solid: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-apcc-solid-hover: rgba(0, 0, 0, 0.8);
  --ui-apcc-on-solid: var(--aui-on-primary, #fcfcfc);
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-apcc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-apcc-hairline: 0 0 0 0.5px rgba(0, 0, 0, 0.1);
  --ui-apcc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-apcc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  position: relative;
  box-sizing: border-box;
  container-type: inline-size;
  width: 100%;
  min-width: 0;
  overflow: hidden;
  border-radius: var(--aui-radius-lg, 12px);
  background: var(--ui-apcc-card);
  box-shadow: var(--aui-shadow-card, var(--ui-apcc-shadow));
  color: var(--ui-apcc-ink);
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  text-align: start;
  -webkit-font-smoothing: antialiased;
  transition: height 440ms var(--ui-apcc-ease);
}
.ui-apcc *, .ui-apcc *::before, .ui-apcc *::after { box-sizing: border-box; }
:where(.ui-apcc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-apcc) p, :where(.ui-apcc) dl, :where(.ui-apcc) dd { margin: 0; }
.ui-apcc :focus-visible { outline: 2px solid var(--ui-apcc-focus); outline-offset: 2px; }
.ui-apcc-sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }

/* The pending request – it fades and blurs out on a decision while the card glides down */
.ui-apcc__pending { padding: 16px; transition: opacity 260ms ease, filter 320ms ease, transform 420ms var(--ui-apcc-ease); }
.ui-apcc[data-phase="leaving"] .ui-apcc__pending {
  position: absolute;
  inset: 0 0 auto;
  opacity: 0;
  filter: blur(6px);
  transform: scale(0.985);
  pointer-events: none;
}
.ui-apcc[data-phase="pending"] .ui-apcc__pending { animation: ui-apcc-in 380ms var(--ui-apcc-ease) both; }

.ui-apcc__label {
  margin: -4px 0 10px;
  color: var(--ui-apcc-muted);
  font-size: 12px;
  line-height: 16px;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

/* Header: icon tile, title + description, risk badge */
.ui-apcc__head { display: flex; align-items: flex-start; gap: 12px; min-width: 0; padding-bottom: 14px; border-bottom: 0.5px solid var(--ui-apcc-line); }
.ui-apcc__icon {
  display: grid;
  place-items: center;
  flex: none;
  width: 32px;
  height: 32px;
  border-radius: 8px;
  background: var(--ui-apcc-card);
  box-shadow: var(--ui-apcc-shadow);
  color: var(--ui-apcc-strong);
}
.ui-apcc__icon > svg, .ui-apcc__icon > img { width: 16px; height: 16px; }
:where(.ui-apcc__icon) > svg:not([fill]) { fill: none; }
:where(.ui-apcc__icon) > svg:not([stroke]) { stroke: currentColor; stroke-width: 1.5; stroke-linecap: round; stroke-linejoin: round; }
.ui-apcc__head:has(+ .ui-apcc__foot) { padding-bottom: 0; border-bottom: 0; }
.ui-apcc__heading { flex: 1; min-width: 0; }
.ui-apcc__title, .ui-apcc__desc { overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-apcc__title { color: var(--ui-apcc-strong); font-size: 14px; font-weight: 600; line-height: 20px; letter-spacing: -0.006em; }
.ui-apcc__desc { color: var(--ui-apcc-muted); }

.ui-apcc__risk {
  display: inline-flex;
  align-items: center;
  flex: none;
  height: 22px;
  padding: 0 7px;
  border-radius: 6px;
  background: var(--ui-apcc-gray-bg);
  color: var(--ui-apcc-text);
  font-size: 12.5px;
  font-weight: 500;
  white-space: nowrap;
}
.ui-apcc__risk-word { margin-inline-start: 2px; white-space: pre; }
.ui-apcc__risk[data-risk="medium"] { background: var(--ui-apcc-amber-bg); color: var(--ui-apcc-amber); }
.ui-apcc__risk[data-risk="high"] { background: var(--ui-apcc-red-bg); color: var(--ui-apcc-red); }

/* The concrete values: custom preview, then the details – no box, just rows */
.ui-apcc__panel { display: grid; gap: 10px; padding: 14px 0 2px; }
.ui-apcc__preview { min-width: 0; overflow: hidden; }
.ui-apcc__details { display: grid; grid-template-columns: minmax(0, max-content) minmax(0, 1fr); gap: 5px 14px; }
.ui-apcc__detail { display: contents; }
.ui-apcc__detail dt { max-width: 132px; color: var(--ui-apcc-muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ui-apcc__detail dd { min-width: 0; color: var(--ui-apcc-ink); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }

/* Footer: checkbox on the start side, countdown and buttons on the end – under a hairline unless actions="card" */
.ui-apcc__foot {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 10px 12px;
  margin-top: 14px;
  padding-top: 14px;
  border-top: 0.5px solid var(--ui-apcc-line);
}
.ui-apcc[data-actions="card"] .ui-apcc__foot { padding-top: 2px; border-top: 0; }
.ui-apcc__end { display: flex; align-items: center; gap: 10px; margin-inline-start: auto; }
.ui-apcc__buttons { display: flex; align-items: center; gap: 6px; }

.ui-apcc__check {
  position: relative;
  display: inline-flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
  color: var(--ui-apcc-text);
  cursor: pointer;
  user-select: none;
  transition: opacity 200ms ease;
}
.ui-apcc__check[data-disabled] { opacity: 0.5; cursor: default; }
.ui-apcc__check input { position: absolute; opacity: 0; width: 16px; height: 16px; margin: 0; pointer-events: none; }
.ui-apcc__box {
  display: grid;
  place-items: center;
  flex: none;
  width: 16px;
  height: 16px;
  border-radius: 4px;
  background: var(--ui-apcc-card);
  box-shadow: inset 0 0 0 1px rgba(0, 0, 0, 0.18);
  transition: background-color 160ms ease, box-shadow 160ms ease;
}
.ui-apcc__box svg { width: 12px; height: 12px; fill: none; stroke: var(--ui-apcc-on-solid); stroke-width: 2; stroke-linecap: round; stroke-linejoin: round; transform: scale(0.4); opacity: 0; transition: transform 260ms var(--ui-apcc-ease), opacity 160ms ease; }
.ui-apcc__check:hover .ui-apcc__box { box-shadow: inset 0 0 0 1px rgba(0, 0, 0, 0.3); }
.ui-apcc__check input:checked + .ui-apcc__box { background: var(--ui-apcc-solid); box-shadow: none; }
.ui-apcc__check input:checked + .ui-apcc__box svg { transform: none; opacity: 1; }
.ui-apcc__check input:focus-visible + .ui-apcc__box { outline: 2px solid var(--ui-apcc-focus); outline-offset: 2px; }

.ui-apcc__clock { color: var(--ui-apcc-muted); font-size: 12.5px; font-variant-numeric: tabular-nums; white-space: nowrap; transition: color 200ms ease; }
.ui-apcc__clock[data-soon] { color: var(--ui-apcc-soon); }

.ui-apcc__btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  height: 34px;
  padding: 0 8px 0 10px;
  border-radius: 8px;
  font-size: 14px;
  font-weight: 500;
  line-height: 20px;
  white-space: nowrap;
  transition: background-color 140ms ease, box-shadow 140ms ease, transform 160ms var(--ui-apcc-ease), opacity 200ms ease;
}
.ui-apcc__btn:active:not([aria-disabled]) { transform: scale(0.97); }
.ui-apcc__btn[aria-disabled] { cursor: default; }
.ui-apcc__btn--ghost { color: var(--ui-apcc-strong); }
.ui-apcc__btn--ghost:hover:not([aria-disabled]) { background: var(--ui-apcc-wash); }
.ui-apcc__btn--ghost[aria-disabled] { opacity: 0.45; }
.ui-apcc__btn-icon { width: 14px; height: 14px; fill: none; stroke: currentColor; stroke-width: 1.3; stroke-linecap: round; stroke-linejoin: round; color: var(--ui-apcc-muted); }
:where(.ui-apcc) .ui-apcc__btn--primary { padding: 0 6px 0 12px; background: var(--ui-apcc-solid); color: var(--ui-apcc-on-solid); }
.ui-apcc__btn--primary:hover:not([aria-disabled]) { background: var(--ui-apcc-solid-hover); }
.ui-apcc__kbd {
  display: inline-flex;
  align-items: center;
  gap: 1px;
  height: 20px;
  padding: 0 5px;
  border-radius: 5px;
  background: var(--ui-apcc-kbd);
  color: var(--ui-apcc-muted);
  font-family: inherit;
  font-size: 11px;
  font-weight: 500;
  line-height: 1;
}
.ui-apcc__kbd svg { fill: none; stroke: currentColor; stroke-width: 1.3; stroke-linecap: round; stroke-linejoin: round; }
.ui-apcc__btn--primary .ui-apcc__kbd { background: rgba(255, 255, 255, 0.16); color: rgba(255, 255, 255, 0.72); }
.ui-apcc__spinner { width: 14px; height: 14px; margin: 0 4px; fill: none; stroke-width: 1.6; stroke-linecap: round; animation: ui-apcc-spin 800ms linear infinite; }
.ui-apcc__spinner circle { stroke: currentColor; opacity: 0.25; }
.ui-apcc__spinner path { stroke: currentColor; }
.ui-apcc[aria-busy="true"] .ui-apcc__btn--ghost, .ui-apcc[aria-busy="true"] .ui-apcc__clock { opacity: 0.45; }

/* Resolved: the card is one quiet row */
.ui-apcc__done {
  display: flex;
  align-items: center;
  gap: 10px;
  min-width: 0;
  height: 46px;
  padding: 0 14px;
  animation: ui-apcc-row 420ms var(--ui-apcc-ease) 120ms both;
}
.ui-apcc__done:focus-visible { outline-offset: -2px; border-radius: inherit; }
.ui-apcc__done-icon {
  display: grid;
  place-items: center;
  flex: none;
  width: 22px;
  height: 22px;
  border-radius: 50%;
  background: var(--ui-apcc-ok-bg);
  color: var(--ui-apcc-ok);
}
.ui-apcc[data-status="denied"] .ui-apcc__done-icon { background: var(--ui-apcc-no-bg); color: var(--ui-apcc-no); }
.ui-apcc__done-icon svg { width: 14px; height: 14px; fill: none; stroke: currentColor; stroke-width: 1.8; stroke-linecap: round; stroke-linejoin: round; }
.ui-apcc__done-icon path { stroke-dasharray: 1; stroke-dashoffset: 1; animation: ui-apcc-draw 380ms var(--ui-apcc-ease) 300ms forwards; }
.ui-apcc__done-icon path + path { animation-delay: 420ms; }
.ui-apcc__done-title { flex: 1; min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; color: var(--ui-apcc-strong); font-size: 14px; font-weight: 500; }
.ui-apcc__done-meta { flex: none; color: var(--ui-apcc-muted); white-space: nowrap; }

@keyframes ui-apcc-in { from { opacity: 0; transform: translateY(4px); } }
@keyframes ui-apcc-row { from { opacity: 0; transform: translateY(3px); filter: blur(2px); } }
@keyframes ui-apcc-draw { to { stroke-dashoffset: 0; } }
@keyframes ui-apcc-spin { to { transform: rotate(360deg); } }

/* Narrow cards: the buttons share one full-width row and the hints hide */
@container (max-width: 400px) {
  .ui-apcc__end { flex: 1 1 100%; flex-wrap: wrap; margin-inline-start: 0; }
  .ui-apcc__end .ui-apcc__clock { width: 100%; text-align: center; }
  .ui-apcc__buttons { flex: 1; }
  .ui-apcc__buttons .ui-apcc__btn { flex: 1; padding: 0 12px; }
  .ui-apcc__btn--ghost { box-shadow: var(--ui-apcc-shadow); }
  .ui-apcc__kbd { display: none; }
}
@container (max-width: 340px) {
  .ui-apcc__risk-word, .ui-apcc__done-time { display: none; }
  .ui-apcc__pending { padding: 14px; }
}
/* Touch screens: no hints, bigger targets */
@media (pointer: coarse) {
  .ui-apcc__kbd { display: none; }
  .ui-apcc__btn { height: 40px; padding: 0 14px; }
  .ui-apcc__check { min-height: 32px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-apcc, .ui-apcc *, .ui-apcc *::before, .ui-apcc *::after { transition-duration: 1ms !important; animation-duration: 1ms !important; animation-delay: 0ms !important; }
  .ui-apcc__done-icon path { stroke-dashoffset: 0; }
  /* Only the spinner keeps turning, slowly */
  .ui-apcc .ui-apcc__spinner { animation: ui-apcc-spin 2.4s linear infinite !important; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-apcc {
  --ui-apcc-card: var(--aui-surface, #1c1c1e);
  --ui-apcc-strong: var(--aui-ink, #ffffff);
  --ui-apcc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-apcc-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-apcc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-apcc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.3));
  --ui-apcc-line: var(--aui-border, rgba(255, 255, 255, 0.09));
  --ui-apcc-wash: var(--aui-subtle, rgba(255, 255, 255, 0.06));
  --ui-apcc-kbd: rgba(255, 255, 255, 0.08);
  --ui-apcc-amber: #f0c75e;
  --ui-apcc-amber-bg: rgba(240, 180, 40, 0.15);
  --ui-apcc-red: #ff8a7a;
  --ui-apcc-red-bg: rgba(255, 107, 95, 0.15);
  --ui-apcc-gray-bg: rgba(255, 255, 255, 0.07);
  --ui-apcc-ok: var(--aui-green, #5fc88a);
  --ui-apcc-ok-bg: rgba(95, 200, 138, 0.16);
  --ui-apcc-no: rgba(255, 255, 255, 0.6);
  --ui-apcc-no-bg: rgba(255, 255, 255, 0.08);
  --ui-apcc-soon: #f2a15c;
  /* The primary inverts: a light chip with dark text */
  --ui-apcc-solid: var(--aui-primary, rgba(255, 255, 255, 0.92));
  --ui-apcc-solid-hover: #ffffff;
  --ui-apcc-on-solid: var(--aui-on-primary, #161618);
  --ui-apcc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-apcc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
:where(.dark, [data-theme="dark"]) .ui-apcc__box { box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.22); }
:where(.dark, [data-theme="dark"]) .ui-apcc__check:hover .ui-apcc__box { box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.34); }
:where(.dark, [data-theme="dark"]) .ui-apcc__btn--primary .ui-apcc__kbd { background: rgba(0, 0, 0, 0.08); color: rgba(0, 0, 0, 0.5); }
`;
