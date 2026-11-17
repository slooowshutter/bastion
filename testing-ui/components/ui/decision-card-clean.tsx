"use client";

import { useId, useLayoutEffect, useRef, useState, type KeyboardEvent, type ReactNode } from "react";

/*
 * Decision Card (Clean) – an agent's question, asked right above the chat composer, in a single self-contained file.
 * Numbered options with one marked Recommended, Approve / Decline for an approval with its facts, preview tiles
 * for a pick, and a last row for your own words. A click or the number keys answer; Later (or Esc) folds the card
 * to one line. Several open decisions share the card with a pager; after the last answer the card folds away.
 * Clean style: one flat white card with 0.5px hairline shadows – the head is its first row, the question under it.
 * The styles are injected below, so no extra files are needed.
 */

/** One part of a preview tile's wireframe – drawn in gray when an option has no preview of its own */
export type DecisionPreviewBlock = "image" | "title" | "text" | "short" | "button" | "progress" | "check" | "todo" | "pill" | "chart";

export type DecisionOption = {
  id: string;
  title: string;
  /** One line under the title – cut with … when it's longer */
  summary?: string;
  /** Marks the option the agent recommends – at most one per decision */
  recommended?: boolean;
  /** For a pick: what goes into the tile, e.g. an image or a small drawing */
  preview?: ReactNode;
  /** For a pick without a preview: a wireframe drawn in gray, top to bottom */
  blocks?: DecisionPreviewBlock[];
};

export type Decision = {
  id: string;
  /** The question, one sentence */
  question: string;
  /** Which task or thread is asking, shown on the head next to "Needs you" */
  task?: string;
  /** "decision" (default): rows; "pick": preview tiles; "approval": facts with Approve / Decline */
  kind?: "decision" | "pick" | "approval";
  /** Three to five options – not used for an approval */
  options?: DecisionOption[];
  /** Two or three facts for an approval, e.g. To, Subject, Body */
  facts?: { label: string; value: string }[];
};

/** { option } for a row or tile, { text } for your own words, "approve" or "decline" for an approval */
export type DecisionAnswer = { option: string } | { text: string } | "approve" | "decline";

export type DecisionCardLabels = {
  needsYou: string;
  later: string;
  show: string;
  recommended: string;
  approve: string;
  decline: string;
  /** Placeholder of the last row, for your own words */
  own: string;
  send: string;
  previous: string;
  next: string;
  waiting: (n: number) => string;
  of: (i: number, n: number) => string;
};

export type DecisionCardProps = {
  /** The open decisions, oldest first – an answered one leaves the card at once; drop it from the array in onDecide */
  decisions: Decision[];
  /** An answer: { option } for a row or tile, { text } for your own words, "approve" or "decline" */
  onDecide?: (id: string, answer: DecisionAnswer) => void;
  /** Later or Esc folded the card to one line */
  onLater?: (id: string) => void;
  /** Start folded to "2 decisions waiting · Show" */
  defaultFolded?: boolean;
  /** Change it to bring the card up – it unfolds, pulses gray once and focuses the selected row */
  reveal?: number;
  /** Every text on the card */
  labels?: Partial<DecisionCardLabels>;
  className?: string;
};

const DEFAULT_LABELS: DecisionCardLabels = {
  needsYou: "Needs you",
  later: "Later",
  show: "Show",
  recommended: "Recommended",
  approve: "Approve",
  decline: "Decline",
  own: "Something else…",
  send: "Send",
  previous: "Previous decision",
  next: "Next decision",
  waiting: (n) => `${n} ${n === 1 ? "decision" : "decisions"} waiting`,
  of: (i, n) => `${i} of ${n}`,
};

type Row = { id: string; title: string; summary?: string; recommended?: boolean; answer: DecisionAnswer; option?: DecisionOption };

export function DecisionCard({ decisions, onDecide, onLater, defaultFolded = false, reveal, labels: given, className }: DecisionCardProps) {
  const L = { ...DEFAULT_LABELS, ...given };
  const uid = useId();
  const root = useRef<HTMLElement>(null);
  const rowRefs = useRef(new Map<string, HTMLElement>());
  const fieldRef = useRef<HTMLInputElement>(null);
  const showRef = useRef<HTMLButtonElement>(null);

  // Answered ones leave at once, even before the parent drops them; ids that left the array are forgotten
  const [answered, setAnswered] = useState<Set<string>>(() => new Set());
  const stale = [...answered].filter((id) => !decisions.some((d) => d.id === id));
  if (stale.length) setAnswered((s) => new Set([...s].filter((id) => !stale.includes(id))));
  const open = decisions.filter((d) => !answered.has(d.id));

  const [page, setPage] = useState(0);
  const index = Math.min(page, Math.max(0, open.length - 1));
  const current = open[index];
  // After the last answer the card keeps showing it while it folds away
  const [lastShown, setLastShown] = useState<Decision | undefined>(current);
  if (current && current.id !== lastShown?.id) setLastShown(current);
  const d = current ?? lastShown;
  const gone = open.length === 0;

  const [folded, setFolded] = useState(defaultFolded);
  const [active, setActive] = useState<Record<string, number>>({});
  const [texts, setTexts] = useState<Record<string, string>>({});
  const [announce, setAnnounce] = useState("");
  const [pulse, setPulse] = useState(0);
  const focusNext = useRef<"row" | "show" | "field" | null>(null);

  // reveal: unfold, pulse once and focus the selected row
  const [seenReveal, setSeenReveal] = useState(reveal);
  if (reveal !== seenReveal) {
    setSeenReveal(reveal);
    if (reveal !== undefined) {
      setFolded(false);
      setPulse((p) => p + 1);
    }
  }

  const rowsOf = (x: Decision): Row[] =>
    x.kind === "approval"
      ? [
          { id: "approve", title: L.approve, answer: "approve" },
          { id: "decline", title: L.decline, answer: "decline" },
        ]
      : (x.options ?? []).slice(0, 5).map((o) => ({ id: o.id, title: o.title, summary: o.summary, recommended: o.recommended, answer: { option: o.id }, option: o }));

  const rows = d ? rowsOf(d) : [];
  const ownIndex = rows.length;
  const defaultIndex = Math.max(0, rows.findIndex((r) => r.recommended));
  const at = d ? Math.min(active[d.id] ?? defaultIndex, ownIndex) : 0;
  const text = d ? (texts[d.id] ?? "") : "";
  const isPick = d?.kind === "pick";

  // Focus moves where the last action points it – never back to the page
  const focusTo = (want: "row" | "show" | "field") => {
    if (want === "show") showRef.current?.focus();
    else if (want === "field" || (current && at === ownIndex)) fieldRef.current?.focus();
    else if (current) rowRefs.current.get(rows[at]?.id ?? "")?.focus();
  };
  useLayoutEffect(() => {
    const want = focusNext.current;
    if (!want) return;
    focusNext.current = null;
    focusTo(want);
  });
  // Brought up with reveal: the selected row takes the focus (not on the first render)
  const revealed = useRef(reveal);
  useLayoutEffect(() => {
    if (reveal === revealed.current) return;
    revealed.current = reveal;
    if (reveal !== undefined) focusTo("row");
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [reveal]);

  const inside = () => !!root.current && root.current.contains(document.activeElement);

  const answer = (x: Decision, a: DecisionAnswer, label: string) => {
    const left = open.length - 1;
    if (inside()) focusNext.current = left > 0 ? "row" : null;
    setAnswered((s) => new Set(s).add(x.id));
    setTexts((t) => ({ ...t, [x.id]: "" }));
    setAnnounce(`Answered: ${label}. ${left > 0 ? L.waiting(left) : "Nothing waiting"}`);
    onDecide?.(x.id, a);
  };

  const later = () => {
    if (!d) return;
    focusNext.current = inside() ? "show" : null;
    setFolded(true);
    setAnnounce(`${L.later} – ${L.waiting(open.length)}`);
    onLater?.(d.id);
  };

  const unfold = () => {
    setFolded(false);
    focusNext.current = "row";
  };

  const move = (to: number) => {
    if (!d) return;
    const next = Math.max(0, Math.min(ownIndex, to));
    setActive((s) => ({ ...s, [d.id]: next }));
    focusNext.current = next === ownIndex ? "field" : "row";
  };

  const go = (delta: number) => {
    if (open.length < 2) return;
    setPage(Math.max(0, Math.min(open.length - 1, index + delta)));
  };

  const pickRow = (r: Row) => d && answer(d, r.answer, r.title);

  const onListKey = (e: KeyboardEvent) => {
    if (!d) return;
    const k = e.key;
    const prev = isPick ? ["ArrowLeft", "ArrowUp"] : ["ArrowUp"];
    const next = isPick ? ["ArrowRight", "ArrowDown"] : ["ArrowDown"];
    if (next.includes(k)) move(at + 1);
    else if (prev.includes(k)) move(at - 1);
    else if (k === "Home") move(0);
    else if (k === "End") move(ownIndex - 1);
    else if (k === "Enter" || k === " ") {
      const r = rows[at];
      if (r) pickRow(r);
    } else if (/^[1-9]$/.test(k) && !e.metaKey && !e.ctrlKey && !e.altKey) {
      const n = Number(k) - 1;
      if (n < rows.length) pickRow(rows[n]);
      else if (n === ownIndex) move(ownIndex);
      else return;
    } else return;
    e.preventDefault();
  };

  const onFieldKey = (e: KeyboardEvent<HTMLInputElement>) => {
    if (!d) return;
    if (e.key === "Enter" && !e.shiftKey && !e.nativeEvent.isComposing) {
      e.preventDefault();
      if (text.trim()) answer(d, { text: text.trim() }, text.trim());
    } else if (e.key === "ArrowUp" && !text) {
      e.preventDefault();
      move(ownIndex - 1);
    }
  };

  const onRootKey = (e: KeyboardEvent) => {
    if (e.key === "Escape" && !folded && !gone) {
      e.preventDefault();
      later();
    }
  };

  const qId = `${uid}-q`;

  return (
    <>
      <style href="ui-decision-card-clean" precedence="default">
        {css}
      </style>
      <section
        ref={root}
        className={["ui-dcdc", className].filter(Boolean).join(" ")}
        data-gone={gone || undefined}
        data-folded={folded || undefined}
        aria-hidden={gone || undefined}
        inert={gone}
        onKeyDown={onRootKey}
      >
        <span className="ui-dcdc-sr" role="status" aria-live="polite">
          {announce}
        </span>
        <div className="ui-dcdc__clip">
          {d && (
            <div className="ui-dcdc__tray" data-pulse={pulse ? (pulse % 2 ? "a" : "b") : undefined}>
              <header className="ui-dcdc__head">
                <span className="ui-dcdc__badge">{L.needsYou}</span>
                {folded ? (
                  <span className="ui-dcdc__task">{L.waiting(open.length)}</span>
                ) : (
                  d.task && (
                    <span className="ui-dcdc__task" dir="auto" title={d.task} key={d.id}>
                      {d.task}
                    </span>
                  )
                )}
                <span className="ui-dcdc__spacer" />
                {folded ? (
                  <button type="button" ref={showRef} className="ui-dcdc__show" onClick={unfold}>
                    {L.show}
                  </button>
                ) : (
                  <>
                    {open.length > 1 && (
                      <span className="ui-dcdc__pager">
                        <button
                          type="button"
                          className="ui-dcdc__page"
                          aria-label={L.previous}
                          aria-disabled={index === 0 || undefined}
                          onClick={() => go(-1)}
                        >
                          <svg viewBox="0 0 12 12" aria-hidden="true">
                            <path d="M7.25 3.5 4.75 6l2.5 2.5" />
                          </svg>
                        </button>
                        <span className="ui-dcdc__count">{L.of(index + 1, open.length)}</span>
                        <button
                          type="button"
                          className="ui-dcdc__page"
                          aria-label={L.next}
                          aria-disabled={index >= open.length - 1 || undefined}
                          onClick={() => go(1)}
                        >
                          <svg viewBox="0 0 12 12" aria-hidden="true">
                            <path d="M4.75 3.5 7.25 6l-2.5 2.5" />
                          </svg>
                        </button>
                      </span>
                    )}
                    <button type="button" className="ui-dcdc__later" aria-keyshortcuts="Escape" onClick={later}>
                      {L.later}
                    </button>
                  </>
                )}
              </header>

              <div className="ui-dcdc__fold" data-open={!folded || undefined} inert={folded}>
                <div className="ui-dcdc__fold-inner">
                  <div className="ui-dcdc__card" role="group" aria-labelledby={qId} key={d.id}>
                    <p className="ui-dcdc__question" id={qId} dir="auto">
                      {d.question}
                    </p>

                    {d.kind === "approval" && d.facts && d.facts.length > 0 && (
                      <dl className="ui-dcdc__facts">
                        {d.facts.slice(0, 3).map((f) => (
                          <div key={f.label} className="ui-dcdc__fact">
                            <dt dir="auto">{f.label}</dt>
                            <dd dir="auto" title={f.value}>
                              {f.value}
                            </dd>
                          </div>
                        ))}
                      </dl>
                    )}

                    <div
                      className={isPick ? "ui-dcdc__list ui-dcdc__list--tiles" : "ui-dcdc__list"}
                      role="listbox"
                      aria-labelledby={qId}
                      aria-orientation={isPick ? "horizontal" : "vertical"}
                      onKeyDown={onListKey}
                    >
                      {rows.map((r, i) => (
                        <div
                          key={r.id}
                          ref={(el) => {
                            if (el) rowRefs.current.set(r.id, el);
                            else rowRefs.current.delete(r.id);
                          }}
                          className={isPick ? "ui-dcdc__tile" : "ui-dcdc__row"}
                          role="option"
                          aria-selected={i === at}
                          aria-keyshortcuts={String(i + 1)}
                          tabIndex={i === at ? 0 : -1}
                          data-kind={d.kind === "approval" ? "approval" : undefined}
                          onClick={() => pickRow(r)}
                          onFocus={() => i !== at && setActive((s) => ({ ...s, [d.id]: i }))}
                        >
                          {isPick && (
                            <span className="ui-dcdc__preview" aria-hidden="true">
                              <span className="ui-dcdc__preview-inner">{r.option?.preview ?? <Wireframe blocks={r.option?.blocks} />}</span>
                              {r.recommended && <span className="ui-dcdc__rec ui-dcdc__rec--tile">{L.recommended}</span>}
                            </span>
                          )}
                          <span className="ui-dcdc__line">
                            <kbd className="ui-dcdc__key" aria-hidden="true">
                              {i + 1}
                            </kbd>
                            <span className="ui-dcdc__text">
                              <span className="ui-dcdc__title" dir="auto">
                                {r.title}
                              </span>
                              {r.summary && !isPick && (
                                <span className="ui-dcdc__summary" dir="auto" title={r.summary}>
                                  {r.summary}
                                </span>
                              )}
                            </span>
                            {r.recommended && <span className={isPick ? "ui-dcdc__rec ui-dcdc__rec--row" : "ui-dcdc__rec"}>{L.recommended}</span>}
                          </span>
                        </div>
                      ))}
                    </div>

                    <div
                      className="ui-dcdc__own"
                      data-filled={text ? true : undefined}
                      onClick={() => fieldRef.current?.focus()}
                    >
                      <kbd className="ui-dcdc__key" aria-hidden="true">
                        {ownIndex + 1}
                      </kbd>
                      <input
                        ref={fieldRef}
                        className="ui-dcdc__field"
                        type="text"
                        autoComplete="off"
                        enterKeyHint="send"
                        dir="auto"
                        value={text}
                        placeholder={L.own}
                        aria-label={`${L.own.replace(/[….]+$/, "")}: ${d.question}`}
                        aria-keyshortcuts={String(ownIndex + 1)}
                        onChange={(e) => setTexts((t) => ({ ...t, [d.id]: e.target.value }))}
                        onKeyDown={onFieldKey}
                        onFocus={() => at !== ownIndex && setActive((s) => ({ ...s, [d.id]: ownIndex }))}
                      />
                      <button
                        type="button"
                        className="ui-dcdc__send"
                        aria-label={L.send}
                        disabled={!text.trim()}
                        onClick={(e) => {
                          e.stopPropagation();
                          if (text.trim()) answer(d, { text: text.trim() }, text.trim());
                        }}
                      >
                        <svg viewBox="0 0 16 16" aria-hidden="true">
                          <path d="M8 12.5v-9M4.25 7.25 8 3.5l3.75 3.75" />
                        </svg>
                      </button>
                    </div>
                  </div>
                </div>
              </div>
            </div>
          )}
        </div>
      </section>
    </>
  );
}

/* ---------- Wireframes for pick tiles ---------- */

function Wireframe({ blocks = ["image", "text", "short", "button"] }: { blocks?: DecisionPreviewBlock[] }) {
  return (
    <span className="ui-dcdc-wf">
      {blocks.map((b, i) =>
        b === "chart" ? (
          <span key={i} className="ui-dcdc-wf__chart">
            {[38, 62, 30, 78, 52, 92].map((h, j) => (
              <span key={j} style={{ height: `${h}%` }} />
            ))}
          </span>
        ) : b === "check" || b === "todo" ? (
          <span key={i} className="ui-dcdc-wf__check" data-done={b === "check" || undefined}>
            <span />
            <span />
          </span>
        ) : (
          <span key={i} className={`ui-dcdc-wf__${b}`} />
        ),
      )}
    </span>
  );
}

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-dcdc */
/* Colors and motion as variables – override them on .ui-dcdc */
.ui-dcdc {
  --ui-dcdc-tray: var(--aui-surface, #ffffff);
  --ui-dcdc-card: var(--aui-surface, #ffffff);
  --ui-dcdc-line: var(--aui-border, rgba(0, 0, 0, 0.06));
  --ui-dcdc-ink: var(--aui-ink, #000000);
  --ui-dcdc-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-dcdc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-dcdc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.32));
  --ui-dcdc-hover: var(--aui-subtle, rgba(0, 0, 0, 0.035));
  --ui-dcdc-key: rgba(0, 0, 0, 0.05);
  --ui-dcdc-badge: color-mix(in srgb, var(--aui-amber, #f5b53b) 22%, transparent);
  --ui-dcdc-badge-ink: #a35a00;
  --ui-dcdc-pulse: #f1f1f1;
  --ui-dcdc-wf: rgba(0, 0, 0, 0.08);
  --ui-dcdc-wf-strong: rgba(0, 0, 0, 0.36);
  --ui-dcdc-wf-bg: rgba(0, 0, 0, 0.025);
  --ui-dcdc-solid: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-dcdc-on-solid: var(--aui-on-primary, #fcfcfc);
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-dcdc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.06), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-dcdc-shadow-hover: 0 0 0 0.5px rgba(0, 0, 0, 0.1), 0 1px 1px -1px rgba(0, 0, 0, 0.12), 0 1px 3px 0 rgba(0, 0, 0, 0.07);
  --ui-dcdc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-dcdc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  box-sizing: border-box;
  container-type: inline-size;
  display: grid;
  grid-template-rows: 1fr;
  width: 100%;
  color: var(--ui-dcdc-ink);
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  text-align: left;
  -webkit-font-smoothing: antialiased;
  transition: grid-template-rows 420ms var(--ui-dcdc-ease), opacity 300ms ease, visibility 0ms linear 0ms;
}
/* After the last answer the card folds away – its height to zero, then gone */
.ui-dcdc[data-gone] {
  grid-template-rows: 0fr;
  opacity: 0;
  visibility: hidden;
  transition: grid-template-rows 420ms var(--ui-dcdc-ease), opacity 260ms ease, visibility 0ms linear 440ms;
}
.ui-dcdc *, .ui-dcdc *::before, .ui-dcdc *::after { box-sizing: border-box; }
:where(.ui-dcdc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-dcdc) svg { display: block; flex: none; }
.ui-dcdc button:focus-visible,
.ui-dcdc [role="option"]:focus-visible { outline: 2px solid var(--ui-dcdc-focus); outline-offset: 1px; }
.ui-dcdc-sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
.ui-dcdc__clip { min-height: 0; overflow: hidden; margin: -2px; padding: 2px; }

/* The gray tray holds the head, the white card sits on it */
/* One white card – the head is its first row; the edge is a shadow, not a border */
.ui-dcdc__tray {
  padding: 0 0 4px;
  border-radius: var(--aui-radius-lg, 10px);
  background: var(--ui-dcdc-card);
  box-shadow: var(--aui-shadow-card, var(--ui-dcdc-shadow));
}
.ui-dcdc__tray[data-pulse="a"] { animation: ui-dcdc-pulse 820ms ease both; }
.ui-dcdc__tray[data-pulse="b"] { animation: ui-dcdc-pulse-b 820ms ease both; }
.ui-dcdc[data-folded] .ui-dcdc__tray { padding-bottom: 0; }

.ui-dcdc__head {
  display: flex;
  align-items: center;
  gap: 8px;
  min-height: 38px;
  padding: 8px 8px 0 12px;
}
.ui-dcdc[data-folded] .ui-dcdc__head { min-height: 44px; padding: 0 8px 0 12px; }
.ui-dcdc__badge {
  flex: none;
  padding: 1px 6px;
  border-radius: calc(var(--aui-radius-sm, 5px));
  background: var(--ui-dcdc-badge);
  color: var(--ui-dcdc-badge-ink);
  font-size: 12px;
  font-weight: 500;
  line-height: 18px;
}
.ui-dcdc__task {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: var(--ui-dcdc-muted);
  font-size: 12.5px;
  animation: ui-dcdc-in 320ms var(--ui-dcdc-ease) both;
}
.ui-dcdc__spacer { flex: 1; }
.ui-dcdc__pager { display: inline-flex; align-items: center; gap: 2px; flex: none; color: var(--ui-dcdc-muted); }
.ui-dcdc__count { padding: 0 4px; font-size: 12.5px; font-variant-numeric: tabular-nums; white-space: nowrap; }
.ui-dcdc__page {
  position: relative;
  display: grid;
  place-items: center;
  width: 22px;
  height: 22px;
  border-radius: 6px;
  color: var(--ui-dcdc-muted);
  transition: color 160ms ease, background-color 160ms ease;
}
.ui-dcdc__page[aria-disabled] { opacity: 0.4; cursor: default; }
.ui-dcdc__page svg { width: 12px; height: 12px; fill: none; stroke: currentColor; stroke-width: 1.4; stroke-linecap: round; stroke-linejoin: round; }
.ui-dcdc__later {
  position: relative;
  flex: none;
  height: 26px;
  padding: 0 6px;
  border-radius: calc(var(--aui-radius-sm, 5px) + 1px);
  color: var(--ui-dcdc-ink);
  font-size: 13px;
  font-weight: 400;
  transition: color 140ms ease, background-color 140ms ease;
}
.ui-dcdc__show {
  position: relative;
  flex: none;
  height: 28px;
  padding: 0 10px;
  border-radius: calc(var(--aui-radius, 7px) - 1px);
  background: var(--ui-dcdc-card);
  box-shadow: var(--ui-dcdc-shadow);
  color: var(--ui-dcdc-ink);
  font-size: 13px;
  font-weight: 500;
  animation: ui-dcdc-in 300ms var(--ui-dcdc-ease) both;
  transition: box-shadow 140ms ease;
}

/* Later folds the card under the head */
.ui-dcdc__fold {
  display: grid;
  grid-template-rows: 0fr;
  opacity: 0;
  transition: grid-template-rows 380ms var(--ui-dcdc-ease), opacity 220ms ease;
}
.ui-dcdc__fold[data-open] { grid-template-rows: 1fr; opacity: 1; }
.ui-dcdc__fold-inner { min-height: 0; overflow: hidden; margin: 0 -4px -4px; padding: 0 4px 4px; }

.ui-dcdc__card {
  padding: 6px 6px 2px;
  animation: ui-dcdc-in 360ms var(--ui-dcdc-ease) both;
}
.ui-dcdc__question {
  margin: 0 6px 8px;
  font-size: 14px;
  font-weight: 500;
  line-height: 20px;
  color: var(--ui-dcdc-ink);
  overflow-wrap: anywhere;
}

/* An approval's facts: label and value, the value wraps to a second line and then ends in … */
.ui-dcdc__facts { display: grid; gap: 2px; margin: 0 6px 8px; }
.ui-dcdc__fact { display: grid; grid-template-columns: 68px minmax(0, 1fr); gap: 0 12px; }
.ui-dcdc__fact dt { color: var(--ui-dcdc-muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ui-dcdc__fact dd {
  display: -webkit-box;
  margin: 0;
  overflow: hidden;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
  color: var(--ui-dcdc-ink);
  overflow-wrap: anywhere;
}

/* Rows: number key, title with a one-line summary, and the Recommended tag */
.ui-dcdc__list { display: grid; gap: 0; }
.ui-dcdc__row {
  display: block;
  padding: 3px 6px;
  border-radius: calc(var(--aui-radius, 7px) + 1px);
  outline-offset: -1px;
  cursor: pointer;
  transition: background-color 140ms ease;
}
.ui-dcdc__line { display: flex; align-items: flex-start; gap: 10px; min-width: 0; }
.ui-dcdc__row .ui-dcdc__line { min-height: 32px; align-items: center; }
.ui-dcdc__key {
  display: grid;
  place-items: center;
  flex: none;
  width: 22px;
  height: 22px;
  border-radius: 6px;
  background: var(--ui-dcdc-key);
  color: var(--ui-dcdc-muted);
  font-family: inherit;
  font-size: 12px;
  font-variant-numeric: tabular-nums;
  line-height: 1;
  transition: background-color 140ms ease, color 140ms ease, box-shadow 140ms ease;
}
.ui-dcdc__text { display: grid; flex: 1; min-width: 0; }
.ui-dcdc__title {
  display: -webkit-box;
  overflow: hidden;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
  font-size: 13px;
  font-weight: 400;
  line-height: 20px;
  color: var(--ui-dcdc-ink);
  overflow-wrap: anywhere;
}
.ui-dcdc__summary {
  overflow: hidden;
  margin-top: -2px;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: var(--ui-dcdc-muted);
  font-size: 12.5px;
  line-height: 18px;
}
.ui-dcdc__rec {
  flex: none;
  align-self: center;
  margin-left: 8px;
  padding: 1px 6px;
  border-radius: 5px;
  background: var(--ui-dcdc-key);
  color: var(--ui-dcdc-text);
  font-size: 12px;
  font-weight: 400;
  line-height: 18px;
  white-space: nowrap;
}
.ui-dcdc__row[aria-selected="true"]:focus-visible,
.ui-dcdc__row:hover,
.ui-dcdc__tile[aria-selected="true"]:focus-visible,
.ui-dcdc__tile:hover { background: var(--ui-dcdc-hover); }
.ui-dcdc__row:hover .ui-dcdc__key,
.ui-dcdc__row:focus-visible .ui-dcdc__key,
.ui-dcdc__tile:hover .ui-dcdc__key,
.ui-dcdc__tile:focus-visible .ui-dcdc__key { background: var(--ui-dcdc-card); box-shadow: var(--ui-dcdc-shadow); color: var(--ui-dcdc-ink); }
.ui-dcdc__row:active, .ui-dcdc__tile:active { transform: scale(0.995); }

/* Tiles: three across – one or two keep the size of three; below 420px they turn into rows */
.ui-dcdc__list--tiles { grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 4px; }
.ui-dcdc__tile {
  display: grid;
  gap: 4px;
  min-width: 0;
  padding: 4px 4px 4px;
  border-radius: 10px;
  outline-offset: -1px;
  cursor: pointer;
  transition: background-color 140ms ease;
}
.ui-dcdc__tile .ui-dcdc__line { align-items: center; min-height: 26px; padding: 0 2px; }
.ui-dcdc__tile .ui-dcdc__title { -webkit-line-clamp: 1; display: block; white-space: nowrap; text-overflow: ellipsis; }
.ui-dcdc__preview {
  position: relative;
  display: block;
  aspect-ratio: 183 / 122;
  padding: 7px;
  border-radius: 8px;
  background: var(--ui-dcdc-wf-bg);
  box-shadow: inset 0 0 0 0.5px var(--ui-dcdc-line);
}
.ui-dcdc__preview-inner {
  display: grid;
  width: 100%;
  height: 100%;
  overflow: hidden;
  border-radius: 6px;
  background: var(--ui-dcdc-card);
}
.ui-dcdc__preview-inner > img, .ui-dcdc__preview-inner > svg { width: 100%; height: 100%; object-fit: cover; }
.ui-dcdc__rec--tile {
  position: absolute;
  top: 3px;
  right: 3px;
  margin: 0;
  padding: 2px 6px;
  border-radius: 6px;
  background: var(--ui-dcdc-card);
  box-shadow: var(--ui-dcdc-shadow);
}

/* On a tile the tag sits on the preview; it only moves into the line once tiles turn into rows */
.ui-dcdc__rec--row { display: none; }

/* Wireframe tiles: gray blocks in a white panel */
.ui-dcdc-wf {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 6px;
  width: 100%;
  height: 100%;
  padding: 10% 9%;
}
.ui-dcdc-wf > * { flex: none; border-radius: 3px; background: var(--ui-dcdc-wf); }
.ui-dcdc-wf__image { width: 22%; aspect-ratio: 1.05; border-radius: 5px !important; margin-bottom: 4px; }
.ui-dcdc-wf__text { width: 46%; height: 4px; }
.ui-dcdc-wf__short { width: 30%; height: 4px; }
.ui-dcdc-wf__button { width: 17%; height: 9px; border-radius: 3px !important; background: var(--ui-dcdc-wf-strong) !important; margin-top: 4px; }
.ui-dcdc-wf__title { align-self: stretch; width: 40%; height: 6px; }
.ui-dcdc-wf__progress {
  align-self: stretch;
  height: 4px;
  background: linear-gradient(90deg, var(--ui-dcdc-wf-strong) 0 30%, var(--ui-dcdc-wf) 30%) !important;
  margin-bottom: 4px;
}
.ui-dcdc-wf__check { display: flex; align-items: center; gap: 8%; align-self: stretch; height: 9px; background: none !important; }
.ui-dcdc-wf__check > span:first-child { width: 9px; height: 9px; flex: none; border-radius: 50%; background: var(--ui-dcdc-wf); }
.ui-dcdc-wf__check > span:last-child { width: 48%; height: 4px; border-radius: 3px; background: var(--ui-dcdc-wf); }
.ui-dcdc-wf__check[data-done] > span:first-child { background: var(--ui-dcdc-wf-strong); }
.ui-dcdc-wf__pill { width: 46%; height: 13px; border-radius: 7px !important; background: var(--ui-dcdc-wf-strong) !important; }
.ui-dcdc-wf__chart { display: flex; align-items: flex-end; gap: 7%; align-self: stretch; flex: 1; min-height: 0; background: none !important; padding: 0 2%; }
.ui-dcdc-wf__chart > span { flex: 1; border-radius: 2px; background: var(--ui-dcdc-wf); }

/* The last row: your own words – no ring, a firmer edge and a send button once there's text */
.ui-dcdc__own {
  display: flex;
  align-items: center;
  gap: 10px;
  min-height: 36px;
  margin-top: 2px;
  padding: 3px 6px;
  border-radius: 9px;
  cursor: text;
  transition: background-color 140ms ease, box-shadow 140ms ease;
}
.ui-dcdc__own:hover { background: var(--ui-dcdc-hover); }
.ui-dcdc__own:focus-within { background: var(--ui-dcdc-hover); box-shadow: inset 0 0 0 0.5px rgba(0, 0, 0, 0.14); }
.ui-dcdc__own:focus-within .ui-dcdc__key { background: var(--ui-dcdc-card); color: var(--ui-dcdc-text); }
.ui-dcdc__field {
  flex: 1;
  min-width: 0;
  height: 20px;
  margin: 0;
  padding: 0;
  border: 0;
  outline: 0;
  resize: none;
  overflow: hidden;
  background: none;
  color: var(--ui-dcdc-ink);
  font: inherit;
  font-size: 13px;
  line-height: 20px;
  white-space: nowrap;
}
.ui-dcdc__field::placeholder { color: var(--ui-dcdc-faint); opacity: 1; }
.ui-dcdc__send {
  position: relative;
  display: grid;
  place-items: center;
  flex: none;
  width: 24px;
  height: 24px;
  border-radius: 50%;
  background: var(--ui-dcdc-solid);
  color: var(--ui-dcdc-on-solid);
  opacity: 0;
  transform: scale(0.6);
  pointer-events: none;
  transition: opacity 180ms ease, transform 260ms var(--ui-dcdc-ease);
}
.ui-dcdc__own[data-filled] .ui-dcdc__send { opacity: 1; transform: none; pointer-events: auto; }
.ui-dcdc__send svg { width: 13px; height: 13px; fill: none; stroke: currentColor; stroke-width: 1.7; stroke-linecap: round; stroke-linejoin: round; }

@media (hover: hover) {
  .ui-dcdc__page:not([aria-disabled]):hover { color: var(--ui-dcdc-ink); background: var(--ui-dcdc-hover); }
  .ui-dcdc__later:hover { background: var(--ui-dcdc-hover); }
  .ui-dcdc__show:hover { box-shadow: var(--ui-dcdc-shadow-hover); }
}

@keyframes ui-dcdc-in { from { opacity: 0; transform: translateY(3px); } }
@keyframes ui-dcdc-pulse { 0%, 100% { background-color: var(--ui-dcdc-card); } 35% { background-color: var(--ui-dcdc-pulse); } }
@keyframes ui-dcdc-pulse-b { 0%, 100% { background-color: var(--ui-dcdc-card); } 35% { background-color: var(--ui-dcdc-pulse); } }

/* Narrow (phones): tiles turn into rows */
@container (max-width: 420px) {
  .ui-dcdc__list--tiles { grid-template-columns: minmax(0, 1fr); gap: 0; }
  .ui-dcdc__tile { display: block; padding: 3px 6px; border-radius: 9px; }
  .ui-dcdc__tile .ui-dcdc__preview { display: none; }
  .ui-dcdc__tile .ui-dcdc__rec--row { display: inline-block; margin-left: auto; }
  .ui-dcdc__tile .ui-dcdc__line { min-height: 32px; padding: 0; }
  .ui-dcdc__count { display: none; }
}
/* Touch screens: rows 44px tall, buttons 32px to see and 40px to hit */
@media (pointer: coarse) {
  .ui-dcdc__row .ui-dcdc__line, .ui-dcdc__tile .ui-dcdc__line, .ui-dcdc__own { min-height: 44px; }
  .ui-dcdc__page { width: 32px; height: 32px; }
  .ui-dcdc__later, .ui-dcdc__show { height: 32px; }
  .ui-dcdc__send { width: 32px; height: 32px; }
  .ui-dcdc__page::before, .ui-dcdc__later::before, .ui-dcdc__show::before, .ui-dcdc__send::before { content: ""; position: absolute; inset: -4px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-dcdc, .ui-dcdc *, .ui-dcdc *::before {
    animation-duration: 1ms !important;
    animation-delay: 0ms !important;
    transition-duration: 1ms !important;
    transition-delay: 0ms !important;
  }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-dcdc {
  --ui-dcdc-tray: var(--aui-surface, #1c1c1e);
  --ui-dcdc-card: var(--aui-surface, #1c1c1e);
  --ui-dcdc-line: var(--aui-border, rgba(255, 255, 255, 0.08));
  --ui-dcdc-ink: var(--aui-ink, #ffffff);
  --ui-dcdc-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-dcdc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-dcdc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.32));
  --ui-dcdc-hover: var(--aui-subtle, rgba(255, 255, 255, 0.04));
  --ui-dcdc-key: rgba(255, 255, 255, 0.08);
  --ui-dcdc-badge: color-mix(in srgb, #f2a54a 22%, transparent);
  --ui-dcdc-badge-ink: #f5b56a;
  --ui-dcdc-pulse: #26262a;
  --ui-dcdc-wf: rgba(255, 255, 255, 0.12);
  --ui-dcdc-wf-strong: rgba(255, 255, 255, 0.5);
  --ui-dcdc-wf-bg: rgba(255, 255, 255, 0.04);
  --ui-dcdc-solid: var(--aui-primary, rgba(255, 255, 255, 0.9));
  --ui-dcdc-on-solid: var(--aui-on-primary, #161618);
  --ui-dcdc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-dcdc-shadow-hover: 0 0 0 0.5px rgba(255, 255, 255, 0.16), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-dcdc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
:where(.dark, [data-theme="dark"]) .ui-dcdc__preview-inner { background: #18181a; }
:where(.dark, [data-theme="dark"]) .ui-dcdc__own:focus-within { box-shadow: inset 0 0 0 0.5px rgba(255, 255, 255, 0.18); }
`;
