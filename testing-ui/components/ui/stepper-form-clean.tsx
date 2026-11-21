"use client";

import {
  createContext,
  useContext,
  useEffect,
  useId,
  useLayoutEffect,
  useRef,
  useState,
  type ClipboardEvent,
  type CSSProperties,
  type InputHTMLAttributes,
  type KeyboardEvent,
  type ReactNode,
} from "react";

/*
 * Stepper Form (clean style) – a single self-contained file.
 * A multi-step flow for onboarding and setup, in one flat card: the steps are thin bars that fill in blue over small
 * caps labels, a finished step swaps its number for a check that draws itself in and becomes a button that jumps back. Steps slide in from the side
 * you're heading to while the old one slides out, the card glides to each step's height and the primary button
 * glides to the width of its label. Continue checks the step: an invalid field shakes once and its message folds
 * in. Comes with the pieces a step needs – StepperField, StepperInput, StepperTags, StepperChoices, StepperReview and
 * StepperSuccess. The styles are injected below, so no extra files are needed.
 */

/** Messages by field name – undefined or "" means the field is fine */
export type StepErrors = Partial<Record<string, string | undefined>>;

export type StepContext<V> = {
  /** Values shared by all steps */
  values: V;
  /** Merges a patch into the values */
  setValues: (patch: Partial<V>) => void;
  /** Messages shown right now (after a Continue found a problem) */
  errors: StepErrors;
  /** Jumps to a step by id or index – e.g. from a review's Edit link */
  goTo: (step: string | number) => void;
  /** Same as pressing Continue */
  next: () => void;
  /** Same as pressing Back */
  back: () => void;
  /** Index of this step */
  index: number;
};

export type Step<V> = {
  id: string;
  /** Short name in the step list */
  title: string;
  /** Heading of the step – defaults to the title */
  heading?: string;
  /** A quiet line under the heading */
  description?: string;
  /** The step's fields */
  render: (ctx: StepContext<V>) => ReactNode;
  /** Returns messages by field name; Continue only moves on when there are none */
  validate?: (values: V) => StepErrors;
};

export type StepperFormProps<V> = {
  /** { id, title, heading?, description?, render(ctx), validate?(values) } */
  steps: Step<V>[];
  /** Values shared by all steps, so Back and Edit keep what was entered */
  initialValues: V;
  /** Runs on the last step; a promise shows the submitting label until it settles, a thrown error is shown next to the button */
  onComplete?: (values: V) => void | Promise<void>;
  /** Index of the first step shown */
  initialStep?: number;
  /** Controlled step index – pair with onStepChange */
  step?: number;
  /** Called whenever the step changes */
  onStepChange?: (step: number) => void;
  /** Label of the button on the last step */
  submitLabel?: string;
  /** Label while onComplete runs */
  submittingLabel?: string;
  /** Replaces the steps once done – StepperSuccess gives the popping check, a heading and a line */
  success?: (values: V, reset: () => void) => ReactNode;
  /** Extra class on the root */
  className?: string;
};

/* ---------- Contexts the pieces read ---------- */

type FormState = { errors: StepErrors; shakes: Record<string, number>; submit: () => void };
const FormCtx = createContext<FormState | null>(null);

type FieldState = { id: string; describedBy?: string; invalid: boolean; setLocal: (message: string) => void };
const FieldCtx = createContext<FieldState | null>(null);

const clean = (e: StepErrors | undefined) => Object.fromEntries(Object.entries(e ?? {}).filter(([, m]) => !!m)) as Record<string, string>;

/* ---------- The form ---------- */

export function StepperForm<V extends object>({
  steps,
  initialValues,
  onComplete,
  initialStep = 0,
  step: stepProp,
  onStepChange,
  submitLabel = "Finish",
  submittingLabel = "Creating…",
  success,
  className,
}: StepperFormProps<V>) {
  const id = useId();
  const count = steps.length;
  const [values, setAll] = useState<V>(initialValues);
  const [own, setOwn] = useState(() => Math.min(Math.max(0, initialStep), Math.max(0, count - 1)));
  const index = Math.min(Math.max(0, stepProp ?? own), Math.max(0, count - 1));
  const [reached, setReached] = useState(index);
  const [checked, setChecked] = useState(false);
  const [shakes, setShakes] = useState<Record<string, number>>({});
  const [leaving, setLeaving] = useState<{ index: number; dir: 1 | -1; done?: boolean } | null>(null);
  const [dir, setDir] = useState<1 | -1 | 0>(0);
  const [finished, setFinished] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [failure, setFailure] = useState("");
  const [live, setLive] = useState("");
  const [btnW, setBtnW] = useState<number>();
  // Height of the card before a step change, so it can glide to the new one; and whether the new step takes the focus
  const [glide, setGlide] = useState<{ from: number; to: string } | null>(null);
  const [focusView, setFocusView] = useState<string | null>(null);

  const body = useRef<HTMLDivElement | null>(null);
  const pane = useRef<HTMLDivElement | null>(null);
  const label = useRef<HTMLSpanElement | null>(null);
  const bodyId = `${id}-body`;
  const paneId = `${id}-pane`;
  const snapshot = (to: string) => {
    setGlide({ from: document.getElementById(bodyId)?.offsetHeight ?? 0, to });
    setFocusView(to);
  };
  const later = (fn: () => void, ms: number) => window.setTimeout(fn, ms);

  const current = steps[index];
  const problems = (i: number) => clean(steps[i]?.validate?.(values));
  const live_ = problems(index);
  const valid = Object.keys(live_).length === 0;
  const shown = checked ? live_ : {};
  const last = index === count - 1;

  const setValues = (patch: Partial<V>) => setAll((v) => ({ ...v, ...patch }));

  // Moving between steps: the old one slides out, the new one in, the card glides to its height
  const move = (to: number) => {
    snapshot(`s${to}`);
    const d: 1 | -1 = to >= index ? 1 : -1;
    setLeaving({ index, dir: d, done: finished });
    setDir(d);
    setChecked(false);
    setFailure("");
    later(() => setLeaving(null), 360);
    setReached((r) => Math.max(r, to));
    if (stepProp === undefined) setOwn(to);
    onStepChange?.(to);
    setLive(`Step ${to + 1} of ${count}: ${steps[to].title}`);
  };

  const fail = (i: number) => {
    const errs = problems(i);
    const names = Object.keys(errs);
    setChecked(true);
    setShakes((s) => ({ ...s, ...Object.fromEntries(names.map((n) => [n, (s[n] ?? 0) + 1])) }));
    // The first invalid field (in the order it shows) takes the focus
    const fields = [...(document.getElementById(paneId)?.querySelectorAll<HTMLElement>("[data-field]") ?? [])];
    const first = fields.find((f) => names.includes(f.dataset.field ?? "")) ?? null;
    const target = first?.querySelector<HTMLElement>('input:not([disabled]), textarea, select, [role="radio"][tabindex="0"], button');
    target?.focus({ preventScroll: true });
    const msg = errs[first?.dataset.field ?? names[0]];
    setLive(msg ? `${msg}` : "Check this step");
  };

  const submit = async () => {
    setFailure("");
    try {
      const result = onComplete?.(values);
      if (result && typeof (result as Promise<void>).then === "function") {
        setSubmitting(true);
        await result;
      }
      setSubmitting(false);
      snapshot("done");
      setLeaving({ index, dir: 1 });
      setDir(1);
      later(() => setLeaving(null), 360);
      setFinished(true);
      setReached(count);
      setLive("All done");
    } catch (err) {
      setSubmitting(false);
      const message = err instanceof Error && err.message ? err.message : "Something went wrong – try again";
      setFailure(message);
      setLive(message);
    }
  };

  const next = () => {
    if (submitting || finished) return;
    if (!valid) return fail(index);
    if (last) void submit();
    else move(index + 1);
  };
  const back = () => {
    if (index > 0 && !submitting) move(index - 1);
  };
  const goTo = (target: string | number) => {
    const to = typeof target === "number" ? target : steps.findIndex((s) => s.id === target);
    if (to < 0 || to >= count || to === index || submitting) return;
    // Going forward checks the steps in between and stops at the first one that isn't done
    if (to > index)
      for (let i = index; i < to; i++)
        if (Object.keys(problems(i)).length) {
          if (i === index) return fail(i);
          move(i);
          return;
        }
    move(to);
  };

  const reset = () => {
    snapshot("s0");
    setLeaving(null);
    setDir(-1);
    setAll(initialValues);
    setFinished(false);
    setChecked(false);
    setShakes({});
    setReached(0);
    if (stepProp === undefined) setOwn(0);
    onStepChange?.(0);
    setLive(`Step 1 of ${count}: ${steps[0]?.title ?? ""}`);
  };

  // The card glides from the old step's height to the new one's
  const view = finished ? "done" : `s${index}`;
  useLayoutEffect(() => {
    const b = body.current;
    const p = pane.current;
    if (!b || !p || !glide || glide.to !== view || !glide.from) return;
    const to = p.offsetHeight;
    b.style.height = `${glide.from}px`;
    b.dataset.moving = "";
    void b.offsetHeight;
    b.style.height = `${to}px`;
    const t = window.setTimeout(() => {
      b.style.height = "";
      delete b.dataset.moving;
    }, 360);
    return () => {
      window.clearTimeout(t);
      b.style.height = "";
      delete b.dataset.moving;
    };
  }, [view, glide]);

  // The new step's first field (or its heading) takes the focus
  useEffect(() => {
    if (focusView !== view) return;
    const p = pane.current;
    const target = p?.querySelector<HTMLElement>('input:not([disabled]):not([type="hidden"]), textarea, select, [role="radio"][tabindex="0"]') ?? p?.querySelector<HTMLElement>("h2");
    target?.focus({ preventScroll: true });
  }, [view, focusView]);

  // The primary button glides to the width of its label
  const primary = submitting ? submittingLabel : last ? submitLabel : "Continue";
  useLayoutEffect(() => {
    if (label.current) setBtnW(label.current.offsetWidth);
  }, [primary]);

  const ctxFor = (i: number): StepContext<V> => ({ values, setValues, errors: i === index ? shown : {}, goTo, next, back, index: i });

  const renderStep = (i: number) => {
    const s = steps[i];
    if (!s) return null;
    return (
      <>
        <div className="ui-stfc__head">
          <h2 className="ui-stfc__heading" tabIndex={-1}>
            {s.heading ?? s.title}
          </h2>
          {s.description && <p className="ui-stfc__desc">{s.description}</p>}
        </div>
        <div className="ui-stfc__fields">{s.render(ctxFor(i))}</div>
      </>
    );
  };

  const state = (i: number) => (finished || (i < reached && i !== index) ? "done" : i === index ? "current" : i <= reached ? "open" : "todo");

  return (
    <div className={["ui-stfc", className].filter(Boolean).join(" ")} data-finished={finished || undefined}>
      <style href="ui-stepper-form-clean" precedence="default">
        {css}
      </style>
      <nav className="ui-stfc__nav" aria-label="Progress">
        <ol className="ui-stfc__steps">
          {steps.map((s, i) => {
            const st = state(i);
            const inner = (
              <>
                <span className="ui-stfc__mark" aria-hidden="true">
                  {st === "done" ? <CheckIcon key="check" className="ui-stfc__tick" /> : <span className="ui-stfc__num">{i + 1}</span>}
                </span>
                <span className="ui-stfc__step-title">{s.title}</span>
              </>
            );
            return (
              <li key={s.id} className="ui-stfc__step" data-state={st} aria-current={st === "current" && !finished ? "step" : undefined}>
                {st === "done" || st === "open" ? (
                  <button type="button" className="ui-stfc__step-btn" aria-label={`${s.title}${st === "done" ? " (done)" : ""}`} disabled={finished || submitting} onClick={() => goTo(i)}>
                    {inner}
                  </button>
                ) : (
                  <span className="ui-stfc__step-btn">{inner}</span>
                )}
              </li>
            );
          })}
        </ol>
        <p className="ui-stfc__compact" aria-hidden="true">
          {finished ? (
            "All done"
          ) : (
            <>
              Step {index + 1} of {count} <span>·</span> <strong>{current?.title}</strong>
            </>
          )}
        </p>
      </nav>

      <FormCtx.Provider value={{ errors: shown, shakes, submit: next }}>
        <form
          className="ui-stfc__card"
          noValidate
          aria-label={finished ? "Done" : `Step ${index + 1} of ${count}: ${current?.title ?? ""}`}
          onSubmit={(e) => {
            e.preventDefault();
            next();
          }}
        >
          <div ref={body} id={bodyId} className="ui-stfc__body">
            <div ref={pane} key={view} id={paneId} className="ui-stfc__pane" data-dir={dir === 1 ? "next" : dir === -1 ? "prev" : undefined}>
              {finished ? (success ? success(values, reset) : <StepperSuccess title="All set" description="Everything is saved." action={{ label: "Start over", onClick: reset }} />) : renderStep(index)}
            </div>
            {leaving && (
              <div className="ui-stfc__pane ui-stfc__pane--out" data-dir={leaving.dir === 1 ? "next" : "prev"} aria-hidden="true" inert>
                <FormCtx.Provider value={{ errors: {}, shakes: {}, submit: () => {} }}>
                  {leaving.done && success ? success(values, reset) : renderStep(leaving.index)}
                </FormCtx.Provider>
              </div>
            )}
          </div>

          {!finished && (
            <div className="ui-stfc__foot">
              {index > 0 && (
                <button type="button" className="ui-stfc__back" onClick={back} disabled={submitting}>
                  <ChevronIcon />
                  Back
                </button>
              )}
              {failure && (
                <p className="ui-stfc__failure" role="alert">
                  {failure}
                </p>
              )}
              <button
                type="submit"
                className="ui-stfc__primary"
                data-dim={!valid || undefined}
                data-busy={submitting || undefined}
                aria-busy={submitting || undefined}
                style={btnW ? { width: `calc(${btnW}px + var(--ui-stfc-btn-px) * 2)` } : undefined}
              >
                <span ref={label} className="ui-stfc__primary-label" key={primary}>
                  {submitting && <Spinner />}
                  {primary}
                </span>
              </button>
            </div>
          )}
        </form>
      </FormCtx.Provider>
      <span className="ui-stfc__sr" role="status" aria-live="polite">
        {live}
      </span>
    </div>
  );
}

/* ---------- Field ---------- */

export type StepperFieldProps = {
  /** The field name used in validate */
  name: string;
  label: ReactNode;
  /** A quiet line under the control – the message takes its place while there is one */
  hint?: ReactNode;
  /** "Optional" next to the label */
  optional?: boolean;
  children: ReactNode;
};

export function StepperField({ name, label, hint, optional, children }: StepperFieldProps) {
  const form = useContext(FormCtx);
  const id = useId();
  const [local, setLocal] = useState("");
  const error = form?.errors[name] || local || "";
  const shake = form?.shakes[name] ?? 0;
  const message = error || hint;
  const msgId = `${id}-msg`;
  return (
    <div className="ui-stfc__field" data-field={name} data-invalid={error ? "" : undefined}>
      <div className="ui-stfc__field-head">
        <label className="ui-stfc__label" htmlFor={`${id}-control`}>
          {label}
        </label>
        {optional && <span className="ui-stfc__optional">Optional</span>}
      </div>
      <FieldCtx.Provider value={{ id: `${id}-control`, describedBy: message ? msgId : undefined, invalid: !!error, setLocal }}>
        <div className="ui-stfc__control" data-shake={shake ? (shake % 2 ? "a" : "b") : undefined}>
          {children}
        </div>
      </FieldCtx.Provider>
      <div className="ui-stfc__msg-wrap" data-open={message ? "" : undefined}>
        <div className="ui-stfc__msg-clip">
          <p className="ui-stfc__msg" id={msgId} key={error ? `e-${error}` : "hint"} data-error={error ? "" : undefined}>
            {message}
          </p>
        </div>
      </div>
    </div>
  );
}

/* ---------- Input ---------- */

export type StepperInputProps = Omit<InputHTMLAttributes<HTMLInputElement>, "prefix"> & {
  /** Fixed text before the value, e.g. "acme.app/" */
  prefix?: string;
};

export function StepperInput({ prefix, className, id, ...rest }: StepperInputProps) {
  const field = useContext(FieldCtx);
  const ref = useRef<HTMLInputElement | null>(null);
  return (
    <div
      className={["ui-stfc__input", className].filter(Boolean).join(" ")}
      data-invalid={field?.invalid || undefined}
      onMouseDown={(e) => {
        if (e.target !== ref.current) {
          e.preventDefault();
          ref.current?.focus();
        }
      }}
    >
      {prefix && (
        <span className="ui-stfc__prefix" aria-hidden="true">
          {prefix}
        </span>
      )}
      <input
        ref={ref}
        id={id ?? field?.id}
        dir="auto"
        aria-invalid={field?.invalid || undefined}
        aria-describedby={field?.describedBy}
        aria-label={prefix && !field ? prefix : undefined}
        {...rest}
      />
    </div>
  );
}

/* ---------- Tags ---------- */

export type StepperTagsProps = {
  value: string[];
  onChange: (value: string[]) => void;
  /** Checks an entry – return a message to refuse it; emails by default */
  validate?: (entry: string) => string | undefined | void;
  /** At most this many entries */
  max?: number;
  placeholder?: string;
};

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;
const emailCheck = (e: string) => (EMAIL.test(e) ? undefined : `“${e}” isn't an email address`);

export function StepperTags({ value, onChange, validate = emailCheck, max, placeholder = "name@company.com" }: StepperTagsProps) {
  const field = useContext(FieldCtx);
  const [draft, setDraft] = useState("");
  const [leaving, setLeaving] = useState<Record<string, { width: number; index: number }>>({});
  const input = useRef<HTMLInputElement | null>(null);
  const box = useRef<HTMLDivElement | null>(null);
  const full = max != null && value.length >= max;

  const commit = (text: string, rest = "") => {
    const parts = text
      .split(/[,;\s]+/)
      .map((p) => p.trim())
      .filter(Boolean);
    const added: string[] = [];
    const left: string[] = [];
    let why = "";
    for (const p of parts) {
      const entry = validate === emailCheck ? p.toLowerCase() : p;
      const problem = validate(entry);
      if (problem) {
        left.push(p);
        why ||= problem;
      } else if (value.includes(entry) || added.includes(entry)) continue;
      else if (max != null && value.length + added.length >= max) {
        left.push(p);
        why ||= `Up to ${max} at a time`;
      } else added.push(entry);
    }
    if (added.length) onChange([...value, ...added]);
    setDraft([left.join(", "), rest].filter(Boolean).join(", "));
    field?.setLocal(why);
  };

  const remove = (entry: string) => {
    const index = value.indexOf(entry);
    const chip = box.current?.querySelector<HTMLElement>(`[data-chip="${CSS.escape(entry)}"]`);
    if (chip) setLeaving((l) => ({ ...l, [entry]: { width: chip.offsetWidth, index } }));
    onChange(value.filter((v) => v !== entry));
  };

  const onKeyDown = (e: KeyboardEvent<HTMLInputElement>) => {
    if (e.nativeEvent.isComposing) return;
    if ((e.key === "Enter" || e.key === ",") && draft.trim()) {
      // Enter adds the typed entry first – Continue only when the field is empty
      e.preventDefault();
      commit(draft);
    } else if (e.key === ",") {
      e.preventDefault();
    } else if (e.key === "Backspace" && !draft && value.length) {
      e.preventDefault();
      remove(value[value.length - 1]);
    }
  };

  const onPaste = (e: ClipboardEvent<HTMLInputElement>) => {
    const text = e.clipboardData.getData("text");
    if (!/[,;\s]/.test(text.trim())) return;
    e.preventDefault();
    commit(`${draft} ${text}`);
  };

  const chips: { entry: string; gone?: { width: number } }[] = value.map((entry) => ({ entry }));
  Object.entries(leaving)
    .sort((a, b) => a[1].index - b[1].index)
    .forEach(([entry, l]) => !value.includes(entry) && chips.splice(Math.min(l.index, chips.length), 0, { entry, gone: l }));

  return (
    <div
      ref={box}
      className="ui-stfc__tags"
      data-invalid={field?.invalid || undefined}
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) {
          e.preventDefault();
          input.current?.focus();
        }
      }}
    >
      {chips.map(({ entry, gone }) => (
        <span
          key={entry}
          className="ui-stfc__chip"
          data-chip={entry}
          data-gone={gone ? "" : undefined}
          style={gone ? ({ "--w": `${gone.width}px` } as CSSProperties) : undefined}
          onAnimationEnd={(e) => {
            if (gone && e.animationName.endsWith("-fold"))
              setLeaving((l) => {
                const n = { ...l };
                delete n[entry];
                return n;
              });
          }}
        >
          <span className="ui-stfc__chip-text" dir="auto" title={entry}>
            {entry}
          </span>
          {!gone && (
            <button
              type="button"
              className="ui-stfc__chip-x"
              aria-label={`Remove ${entry}`}
              tabIndex={-1}
              onMouseDown={(e) => e.preventDefault()}
              onClick={() => {
                remove(entry);
                input.current?.focus();
              }}
            >
              <XIcon />
            </button>
          )}
        </span>
      ))}
      <input
        ref={input}
        id={field?.id}
        className="ui-stfc__tags-input"
        type="text"
        inputMode="email"
        autoComplete="off"
        spellCheck={false}
        dir="auto"
        value={draft}
        disabled={full}
        placeholder={full ? "" : value.length ? "Add another" : placeholder}
        aria-invalid={field?.invalid || undefined}
        aria-describedby={field?.describedBy}
        onChange={(e) => {
          const v = e.target.value;
          field?.setLocal("");
          const parts = v.split(/[,;]/);
          if (parts.length > 1) commit(parts.slice(0, -1).join(","), parts[parts.length - 1].trimStart());
          else setDraft(v);
        }}
        onKeyDown={onKeyDown}
        onPaste={onPaste}
        onBlur={() => draft.trim() && commit(draft)}
      />
    </div>
  );
}

/* ---------- Choices ---------- */

export type StepperChoice = {
  value: string;
  title: string;
  /** Short text after the title, e.g. a price */
  aside?: ReactNode;
  description?: ReactNode;
  /** A small pill, e.g. "Popular" */
  badge?: ReactNode;
};

export type StepperChoicesProps = {
  value: string;
  onChange: (value: string) => void;
  options: StepperChoice[];
  /** Names the group for screen readers */
  label: string;
};

export function StepperChoices({ value, onChange, options, label }: StepperChoicesProps) {
  const form = useContext(FormCtx);
  const group = useRef<HTMLDivElement | null>(null);
  const [ring, setRing] = useState<{ x: number; y: number; w: number; h: number } | null>(null);
  const [ready, setReady] = useState(false);
  const at = Math.max(0, options.findIndex((o) => o.value === value));

  // The ring glides to the picked card
  useLayoutEffect(() => {
    const g = group.current;
    if (!g) return;
    const measure = () => {
      const card = g.querySelector<HTMLElement>(`[data-index="${at}"]`);
      if (card) setRing({ x: card.offsetLeft, y: card.offsetTop, w: card.offsetWidth, h: card.offsetHeight });
    };
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(g);
    return () => ro.disconnect();
  }, [at, options.length]);
  useEffect(() => {
    const t = window.setTimeout(() => setReady(true), 50);
    return () => window.clearTimeout(t);
  }, []);

  const onKeyDown = (e: KeyboardEvent<HTMLDivElement>, i: number) => {
    let to = -1;
    if (e.key === "ArrowRight" || e.key === "ArrowDown") to = (i + 1) % options.length;
    else if (e.key === "ArrowLeft" || e.key === "ArrowUp") to = (i - 1 + options.length) % options.length;
    else if (e.key === " ") {
      e.preventDefault();
      onChange(options[i].value);
      return;
    } else if (e.key === "Enter") {
      // Enter picks and continues
      e.preventDefault();
      onChange(options[i].value);
      form?.submit();
      return;
    } else return;
    e.preventDefault();
    onChange(options[to].value);
    group.current?.querySelector<HTMLElement>(`[data-index="${to}"]`)?.focus();
  };

  return (
    <div ref={group} className="ui-stfc__choices" role="radiogroup" aria-label={label} data-field="choices">
      {ring && <span className="ui-stfc__ring" data-ready={ready || undefined} aria-hidden="true" style={{ transform: `translate(${ring.x}px, ${ring.y}px)`, width: ring.w, height: ring.h }} />}
      {options.map((o, i) => {
        const on = i === at && o.value === value;
        return (
          <div
            key={o.value}
            className="ui-stfc__choice"
            role="radio"
            aria-checked={on}
            tabIndex={i === at ? 0 : -1}
            data-index={i}
            onClick={() => onChange(o.value)}
            onKeyDown={(e) => onKeyDown(e, i)}
          >
            <span className="ui-stfc__choice-top">
              <span className="ui-stfc__choice-title">{o.title}</span>
              <span className="ui-stfc__radio" aria-hidden="true" />
            </span>
            {o.badge && <span className="ui-stfc__badge">{o.badge}</span>}
            {o.aside && <span className="ui-stfc__aside">{o.aside}</span>}
            {o.description && <span className="ui-stfc__choice-desc">{o.description}</span>}
          </div>
        );
      })}
    </div>
  );
}

/* ---------- Review ---------- */

export type StepperReviewRow = {
  label: ReactNode;
  value: ReactNode;
  /** Quiet text after the value on the same line, e.g. the price */
  aside?: ReactNode;
  /** A quiet second line under the value */
  detail?: ReactNode;
  /** Step id or index – adds an Edit link */
  step?: string | number;
};

export type StepperReviewProps = {
  rows: StepperReviewRow[];
  /** Called with the row's step – pass goTo */
  onEdit?: (step: string | number) => void;
};

export function StepperReview({ rows, onEdit }: StepperReviewProps) {
  return (
    <dl className="ui-stfc__review">
      {rows.map((r, i) => (
        <div key={i} className="ui-stfc__review-row">
          <dt className="ui-stfc__review-label">{r.label}</dt>
          <dd className="ui-stfc__review-value">
            <span className="ui-stfc__review-main" dir="auto">
              {r.value}
              {r.aside != null && <span className="ui-stfc__review-aside"> · {r.aside}</span>}
            </span>
            {r.detail && (
              <span className="ui-stfc__review-detail" dir="auto">
                {r.detail}
              </span>
            )}
          </dd>
          {r.step != null && onEdit && (
            <button type="button" className="ui-stfc__edit" aria-label={`Edit ${typeof r.label === "string" ? r.label.toLowerCase() : "this"}`} onClick={() => onEdit(r.step as string | number)}>
              Edit
            </button>
          )}
        </div>
      ))}
    </dl>
  );
}

/* ---------- Success ---------- */

export type StepperSuccessProps = {
  title: ReactNode;
  /** One line under the heading */
  description?: ReactNode;
  /** A button under the line, e.g. { label: "Start over", onClick: reset } */
  action?: { label: string; onClick: () => void };
};

export function StepperSuccess({ title, description, action }: StepperSuccessProps) {
  return (
    <div className="ui-stfc__success">
      <span className="ui-stfc__success-mark" aria-hidden="true">
        <CheckIcon className="ui-stfc__success-tick" />
      </span>
      <h2 className="ui-stfc__success-title" tabIndex={-1}>
        {title}
      </h2>
      {description && <p className="ui-stfc__success-desc">{description}</p>}
      {action && (
        <button type="button" className="ui-stfc__secondary" onClick={action.onClick}>
          {action.label}
        </button>
      )}
    </div>
  );
}

/* ---------- Icons ---------- */

const CheckIcon = ({ className }: { className?: string }) => (
  <svg className={className} viewBox="0 0 16 16" width="14" height="14" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="m3.5 8.4 2.9 2.9 6.1-6.6" pathLength={1} />
  </svg>
);
const ChevronIcon = () => (
  <svg viewBox="0 0 16 16" width="14" height="14" fill="none" stroke="currentColor" strokeWidth="1.5" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M10 3.5 5.5 8l4.5 4.5" />
  </svg>
);
const XIcon = () => (
  <svg viewBox="0 0 12 12" width="10" height="10" fill="none" stroke="currentColor" strokeWidth="1.4" strokeLinecap="round" aria-hidden="true">
    <path d="M3 3l6 6M9 3l-6 6" />
  </svg>
);
const Spinner = () => (
  <svg className="ui-stfc__spinner" viewBox="0 0 16 16" width="14" height="14" fill="none" aria-hidden="true">
    <circle cx="8" cy="8" r="6" stroke="currentColor" strokeOpacity="0.25" strokeWidth="1.6" />
    <path d="M14 8a6 6 0 0 0-6-6" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" />
  </svg>
);

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-stfc */
.ui-stfc {
  --ui-stfc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-stfc-strong: var(--aui-ink, #000000);
  --ui-stfc-text: var(--aui-muted, rgba(0, 0, 0, 0.62));
  --ui-stfc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-stfc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.3));
  --ui-stfc-surface: var(--aui-surface, #ffffff);
  --ui-stfc-line: var(--aui-border, rgba(0, 0, 0, 0.07));
  --ui-stfc-track: rgba(0, 0, 0, 0.07);
  --ui-stfc-chip: rgba(0, 0, 0, 0.05);
  --ui-stfc-chip-strong: rgba(0, 0, 0, 0.1);
  --ui-stfc-hover: rgba(0, 0, 0, 0.04);
  --ui-stfc-accent: var(--aui-blue, #2f80ed);
  --ui-stfc-accent-wash: color-mix(in srgb, var(--aui-blue, #2f80ed) 6%, var(--ui-stfc-surface));
  --ui-stfc-accent-soft: color-mix(in srgb, var(--aui-blue, #2f80ed) 12%, var(--ui-stfc-surface));
  --ui-stfc-ok: var(--aui-success, #1e8a4f);
  --ui-stfc-ok-wash: color-mix(in srgb, var(--aui-green, #5fc88a) 14%, var(--ui-stfc-surface));
  --ui-stfc-danger: var(--aui-danger, #d92d20);
  --ui-stfc-danger-edge: color-mix(in srgb, var(--aui-red, #f04438) 60%, transparent);
  --ui-stfc-solid: var(--aui-primary, #1d1d1f);
  --ui-stfc-solid-hover: #2e2e31;
  --ui-stfc-on-solid: var(--aui-on-primary, #ffffff);
  --ui-stfc-shadow: 0 0 0 0.5px var(--aui-border, rgba(0, 0, 0, 0.08)), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-stfc-shadow-hover: 0 0 0 0.5px var(--aui-border-strong, rgba(0, 0, 0, 0.14)), 0 1px 1px -1px rgba(0, 0, 0, 0.12), 0 1px 2px 0 rgba(0, 0, 0, 0.06);
  --ui-stfc-shadow-focus: 0 0 0 1px var(--aui-border-strong, rgba(0, 0, 0, 0.24)), 0 0 0 3.5px rgba(0, 0, 0, 0.04);
  --ui-stfc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-stfc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  --ui-stfc-spring: cubic-bezier(0.34, 1.56, 0.64, 1);
  --ui-stfc-btn-px: 10px;

  position: relative;
  box-sizing: border-box;
  width: 100%;
  max-width: 520px;
  border-radius: calc(var(--aui-radius-lg, 10px) + 2px);
  background: var(--ui-stfc-surface);
  box-shadow: var(--aui-shadow-card, var(--ui-stfc-shadow));
  container-type: inline-size;
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  line-height: 20px;
  color: var(--ui-stfc-ink);
  text-align: start;
  -webkit-font-smoothing: antialiased;
}
.ui-stfc *, .ui-stfc *::before, .ui-stfc *::after { box-sizing: border-box; }
:where(.ui-stfc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-stfc) svg { display: block; flex: none; }
:where(.ui-stfc) :is(h2, p, ol, dl, dd) { margin: 0; padding: 0; }
.ui-stfc button:focus-visible, .ui-stfc [role="radio"]:focus-visible { outline: 2px solid var(--ui-stfc-focus); outline-offset: 2px; }

/* The steps: a thin bar over each label, blue once reached */
.ui-stfc__nav { padding: 16px 20px 0; }
.ui-stfc__steps { display: grid; grid-auto-columns: 1fr; grid-auto-flow: column; gap: 8px; list-style: none; }
.ui-stfc__step { position: relative; display: flex; min-width: 0; padding-top: 8px; }
.ui-stfc__step::before, .ui-stfc__step::after { content: ""; position: absolute; top: 0; left: 0; right: 0; height: 2px; border-radius: 2px; background: var(--ui-stfc-track); }
.ui-stfc__step::after { background: var(--ui-stfc-accent); transform: scaleX(0); transform-origin: left center; transition: transform 460ms var(--ui-stfc-ease); }
.ui-stfc__step:not([data-state="todo"]):not([data-state="open"])::after { transform: scaleX(1); }
.ui-stfc__step-btn {
  display: inline-flex;
  align-items: center;
  gap: 10px;
  min-width: 0;
  height: 24px;
  margin-left: -4px;
  padding: 0 4px;
  border-radius: 5px;
  font-size: 11px;
  font-weight: 500;
  letter-spacing: 0.06em;
  text-transform: uppercase;
  white-space: nowrap;
  color: var(--ui-stfc-muted);
  transition: color 240ms ease, background-color 140ms ease;
}
.ui-stfc__step-title { overflow: hidden; text-overflow: ellipsis; }
.ui-stfc__mark { display: grid; place-items: center; min-width: 8px; font-weight: 400; letter-spacing: 0; font-variant-numeric: tabular-nums; color: var(--ui-stfc-faint); }
.ui-stfc__step[data-state="current"] .ui-stfc__step-btn { color: var(--ui-stfc-strong); }
.ui-stfc__step[data-state="current"] .ui-stfc__mark, .ui-stfc__step[data-state="done"] .ui-stfc__mark { color: var(--ui-stfc-accent); }
.ui-stfc__step[data-state="done"] .ui-stfc__step-btn, .ui-stfc__step[data-state="open"] .ui-stfc__step-btn { color: var(--ui-stfc-text); }
button.ui-stfc__step-btn:hover:not(:disabled) { color: var(--ui-stfc-strong); background: var(--ui-stfc-hover); }
button.ui-stfc__step-btn:disabled { cursor: default; }
.ui-stfc__tick { width: 11px; height: 11px; }
.ui-stfc__tick path { stroke-width: 2; stroke-dasharray: 1; stroke-dashoffset: 1; animation: ui-stfc-draw 420ms var(--ui-stfc-ease) 80ms forwards; }
.ui-stfc__compact { display: none; height: 24px; font-size: 13px; line-height: 24px; color: var(--ui-stfc-muted); }
.ui-stfc__compact span { margin: 0 2px; color: var(--ui-stfc-faint); }
.ui-stfc__compact strong { font-weight: 500; color: var(--ui-stfc-strong); }

/* The body glides to each step's height; steps slide in and out */
.ui-stfc__card { border-radius: inherit; }
.ui-stfc__body { position: relative; }
.ui-stfc__body[data-moving] { overflow: hidden; transition: height 340ms var(--ui-stfc-ease); }
.ui-stfc__pane { padding: 22px 20px 20px; }
.ui-stfc__pane[data-dir="next"] { animation: ui-stfc-in-next 340ms var(--ui-stfc-ease) both; }
.ui-stfc__pane[data-dir="prev"] { animation: ui-stfc-in-prev 340ms var(--ui-stfc-ease) both; }
.ui-stfc__pane--out { position: absolute; inset: 0 0 auto; pointer-events: none; }
.ui-stfc__pane--out[data-dir="next"] { animation: ui-stfc-out-next 300ms var(--ui-stfc-ease) both; }
.ui-stfc__pane--out[data-dir="prev"] { animation: ui-stfc-out-prev 300ms var(--ui-stfc-ease) both; }

.ui-stfc__head { margin-bottom: 14px; }
.ui-stfc .ui-stfc__heading { margin: 0; font-size: 17px; font-weight: 500; line-height: 24px; letter-spacing: -0.01em; color: var(--ui-stfc-strong); outline: none; }
.ui-stfc__desc { margin-top: 1px; font-size: 14px; line-height: 20px; color: var(--ui-stfc-text); }
.ui-stfc__fields { display: grid; grid-template-columns: minmax(0, 1fr); gap: 14px; }

/* Field: label, control, message */
.ui-stfc__field { display: grid; grid-template-columns: minmax(0, 1fr); min-width: 0; }
.ui-stfc__field-head { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; margin-bottom: 6px; padding: 0 2px; }
.ui-stfc__label { min-width: 0; font-size: 13px; font-weight: 500; color: var(--ui-stfc-text); overflow-wrap: anywhere; }
.ui-stfc__optional { flex: none; font-size: 13px; color: var(--ui-stfc-muted); }
.ui-stfc__control[data-shake="a"] { animation: ui-stfc-shake-a 420ms ease; }
.ui-stfc__control[data-shake="b"] { animation: ui-stfc-shake-b 420ms ease; }
.ui-stfc__msg-wrap { display: grid; grid-template-rows: 0fr; transition: grid-template-rows 260ms var(--ui-stfc-ease); }
.ui-stfc__msg-wrap[data-open] { grid-template-rows: 1fr; }
.ui-stfc__msg-clip { min-height: 0; overflow: hidden; }
.ui-stfc__msg { padding: 6px 2px 0; font-size: 12.5px; line-height: 17px; color: var(--ui-stfc-muted); overflow-wrap: anywhere; }
.ui-stfc__msg[data-error] { color: var(--ui-stfc-danger); animation: ui-stfc-msg 260ms var(--ui-stfc-ease); }

/* Text field: white with a hairline edge that firms up on hover and focus */
.ui-stfc__input, .ui-stfc__tags {
  display: flex;
  align-items: center;
  min-width: 0;
  min-height: 32px;
  padding: 0 10px;
  border-radius: calc(var(--aui-radius, 7px) + 1px);
  background: var(--ui-stfc-surface);
  box-shadow: var(--ui-stfc-shadow);
  cursor: text;
  transition: box-shadow 140ms ease;
}
.ui-stfc__input:hover, .ui-stfc__tags:hover { box-shadow: var(--ui-stfc-shadow-hover); }
.ui-stfc__input:focus-within, .ui-stfc__tags:focus-within { box-shadow: var(--ui-stfc-shadow-focus); }
.ui-stfc__input[data-invalid], .ui-stfc__tags[data-invalid] { box-shadow: 0 0 0 1px var(--ui-stfc-danger-edge), 0 1px 2px 0 rgba(0, 0, 0, 0.05); }
.ui-stfc__input[data-invalid]:focus-within, .ui-stfc__tags[data-invalid]:focus-within { box-shadow: 0 0 0 1px var(--ui-stfc-danger-edge), 0 0 0 3.5px color-mix(in srgb, var(--ui-stfc-danger) 10%, transparent); }
.ui-stfc__prefix { flex: none; font-size: 14px; color: var(--ui-stfc-muted); user-select: none; }
.ui-stfc__input input, .ui-stfc__tags-input {
  flex: 1;
  width: 0;
  min-width: 0;
  height: 30px;
  margin: 0;
  padding: 0;
  border: 0;
  outline: 0;
  background: transparent;
  font: inherit;
  font-size: 14px;
  color: var(--ui-stfc-strong);
}
.ui-stfc__input input::placeholder, .ui-stfc__tags-input::placeholder { color: var(--ui-stfc-faint); opacity: 1; }

/* Tags: quiet chips that pop in and fold away */
.ui-stfc__tags { flex-wrap: wrap; gap: 4px; padding: 4px; }
.ui-stfc__tags-input { flex: 1 0 120px; height: 24px; padding: 0 6px; }
.ui-stfc__chip {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  max-width: 100%;
  height: 24px;
  padding: 0 3px 0 8px;
  border-radius: 6px;
  background: var(--ui-stfc-chip);
  font-size: 14px;
  white-space: nowrap;
  color: var(--ui-stfc-strong);
  animation: ui-stfc-pop 260ms var(--ui-stfc-spring) both;
}
.ui-stfc__chip[data-gone] { overflow: hidden; pointer-events: none; animation: ui-stfc-fold 240ms var(--ui-stfc-ease) forwards; }
.ui-stfc__chip-text { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
.ui-stfc__chip-x { position: relative; display: grid; place-items: center; flex: none; width: 18px; height: 18px; border-radius: 4px; color: var(--ui-stfc-muted); transition: background-color 140ms ease, color 140ms ease; }
.ui-stfc__chip-x::before { content: ""; position: absolute; inset: -3px; }
.ui-stfc__chip-x:hover { background: var(--ui-stfc-chip-strong); color: var(--ui-stfc-strong); }

/* Choices: flat cards, a blue ring that glides to the picked one */
.ui-stfc__choices { position: relative; display: grid; grid-template-columns: repeat(auto-fit, minmax(0, 1fr)); gap: 8px; }
.ui-stfc__ring {
  position: absolute;
  top: 0;
  left: 0;
  z-index: 1;
  border-radius: 8px;
  box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--ui-stfc-accent) 55%, transparent);
  pointer-events: none;
}
.ui-stfc__ring[data-ready] { transition: transform 360ms var(--ui-stfc-ease), width 360ms var(--ui-stfc-ease), height 360ms var(--ui-stfc-ease); }
.ui-stfc__choice {
  position: relative;
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 2px;
  min-width: 0;
  padding: 10px 10px 12px 12px;
  border-radius: 8px;
  background: var(--ui-stfc-surface);
  box-shadow: var(--ui-stfc-shadow);
  cursor: pointer;
  outline-offset: 3px;
  transition: background-color 220ms ease, box-shadow 140ms ease;
}
.ui-stfc__choice:hover { box-shadow: var(--ui-stfc-shadow-hover); }
.ui-stfc__choice[aria-checked="true"] { background: var(--ui-stfc-accent-wash); box-shadow: none; }
.ui-stfc__choice-top { display: flex; align-items: flex-start; justify-content: space-between; gap: 8px; width: 100%; }
.ui-stfc__choice-title { min-width: 0; font-size: 14px; font-weight: 500; line-height: 20px; color: var(--ui-stfc-strong); }
.ui-stfc__radio { flex: none; width: 14px; height: 14px; margin-top: 3px; border-radius: 50%; background: var(--ui-stfc-surface); box-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.18), 0 1px 1px rgba(0, 0, 0, 0.06); transition: box-shadow 220ms var(--ui-stfc-ease), background-color 220ms ease; }
.ui-stfc__choice[aria-checked="true"] .ui-stfc__radio { background: var(--ui-stfc-accent); box-shadow: inset 0 0 0 3.5px var(--ui-stfc-surface), 0 0 0 1px var(--ui-stfc-accent); }
.ui-stfc__badge { padding: 0 6px; border-radius: 4px; background: var(--ui-stfc-accent-soft); font-size: 12px; font-weight: 500; line-height: 18px; color: var(--ui-stfc-accent); }
.ui-stfc__aside { font-size: 14px; color: var(--ui-stfc-strong); }
.ui-stfc__choice-desc { margin-top: 2px; font-size: 13px; line-height: 18px; color: var(--ui-stfc-text); }

/* Review: label, value and Edit, one row each */
.ui-stfc__review { border-radius: 8px; box-shadow: var(--ui-stfc-shadow); }
.ui-stfc__review-row { display: grid; grid-template-columns: 120px minmax(0, 1fr) auto; align-items: start; gap: 4px 12px; padding: 10px 14px; }
.ui-stfc__review-row + .ui-stfc__review-row { border-top: 0.5px solid var(--ui-stfc-line); }
.ui-stfc__review-label { font-size: 14px; line-height: 20px; color: var(--ui-stfc-muted); }
.ui-stfc__review-value { display: grid; min-width: 0; }
.ui-stfc__review-main { overflow: hidden; font-size: 14px; line-height: 20px; text-overflow: ellipsis; white-space: nowrap; color: var(--ui-stfc-strong); }
.ui-stfc__review-aside { color: var(--ui-stfc-muted); }
.ui-stfc__review-detail { overflow: hidden; font-size: 13px; line-height: 18px; color: var(--ui-stfc-muted); text-overflow: ellipsis; white-space: nowrap; }
.ui-stfc__edit { margin: -2px -6px; padding: 2px 6px; border-radius: 5px; font-size: 14px; font-weight: 500; line-height: 20px; color: var(--ui-stfc-strong); transition: background-color 140ms ease; }
.ui-stfc__edit:hover { background: var(--ui-stfc-hover); }

/* Footer under a hairline: Back on the left, the primary button on the right */
.ui-stfc__foot {
  position: sticky;
  bottom: 0;
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 10px 12px;
  border-top: 0.5px solid var(--ui-stfc-line);
  border-radius: 0 0 calc(var(--aui-radius-lg, 10px) + 2px) calc(var(--aui-radius-lg, 10px) + 2px);
  background: var(--ui-stfc-surface);
}
.ui-stfc__back, .ui-stfc__secondary {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-height: 28px;
  padding: 0 10px 0 8px;
  border-radius: 6px;
  background: var(--ui-stfc-surface);
  box-shadow: var(--ui-stfc-shadow);
  font-size: 14px;
  font-weight: 500;
  color: var(--ui-stfc-strong);
  transition: box-shadow 140ms ease, transform 160ms var(--ui-stfc-ease);
}
.ui-stfc__back svg { color: var(--ui-stfc-muted); }
.ui-stfc__back:hover, .ui-stfc__secondary:hover { box-shadow: var(--ui-stfc-shadow-hover); }
.ui-stfc__back:active, .ui-stfc__secondary:active { transform: scale(0.97); }
.ui-stfc__secondary { padding: 0 10px; }
.ui-stfc__failure { flex: 1; min-width: 0; font-size: 13px; line-height: 18px; text-align: right; color: var(--ui-stfc-danger); animation: ui-stfc-msg 260ms var(--ui-stfc-ease); }
.ui-stfc__primary {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex: none;
  min-height: 28px;
  margin-left: auto;
  padding: 0 var(--ui-stfc-btn-px);
  overflow: hidden;
  border-radius: 6px;
  background: var(--ui-stfc-solid);
  font-size: 14px;
  font-weight: 500;
  color: var(--ui-stfc-on-solid);
  white-space: nowrap;
  transition: width 300ms var(--ui-stfc-ease), opacity 200ms ease, transform 160ms var(--ui-stfc-ease), background-color 140ms ease;
}
.ui-stfc__failure + .ui-stfc__primary { margin-left: 0; }
.ui-stfc__primary:hover { background: var(--ui-stfc-solid-hover); }
.ui-stfc__primary:active { transform: scale(0.97); }
.ui-stfc__primary[data-dim] { opacity: 0.35; }
.ui-stfc__primary[data-busy] { opacity: 0.7; cursor: progress; }
.ui-stfc__primary-label { display: inline-flex; align-items: center; gap: 8px; animation: ui-stfc-label 260ms var(--ui-stfc-ease); }
.ui-stfc__spinner { animation: ui-stfc-spin 800ms linear infinite; }

/* Success: a popping green check, a heading and a line */
.ui-stfc__success { display: flex; flex-direction: column; align-items: center; gap: 2px; padding: 12px 8px 8px; text-align: center; }
.ui-stfc__success-mark {
  display: grid;
  place-items: center;
  width: 40px;
  height: 40px;
  margin-bottom: 12px;
  border-radius: 50%;
  background: var(--ui-stfc-ok-wash);
  color: var(--ui-stfc-ok);
  animation: ui-stfc-success 520ms var(--ui-stfc-spring) both;
}
.ui-stfc__success-tick { width: 16px; height: 16px; }
.ui-stfc__success-tick path { stroke-dasharray: 1; stroke-dashoffset: 1; animation: ui-stfc-draw 420ms var(--ui-stfc-ease) 260ms forwards; }
.ui-stfc .ui-stfc__success-title { margin: 0; font-size: 17px; font-weight: 500; line-height: 24px; letter-spacing: -0.01em; color: var(--ui-stfc-strong); outline: none; }
.ui-stfc__success-desc { max-width: 46ch; font-size: 14px; line-height: 20px; color: var(--ui-stfc-text); }
.ui-stfc__success .ui-stfc__secondary { margin-top: 14px; }

.ui-stfc__sr { position: absolute; width: 1px; height: 1px; margin: -1px; padding: 0; overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; border: 0; }

/* Narrow cards: "Step 2 of 4 · Team" on screen (the list stays for screen readers), cards stack, rows wrap */
@container (max-width: 419px) {
  .ui-stfc__steps { position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; }
  .ui-stfc__compact { display: block; }
  .ui-stfc__nav { padding: 12px 16px 0; }
  .ui-stfc__pane { padding: 16px 16px 18px; }
  .ui-stfc__choices { grid-template-columns: 1fr; }
  .ui-stfc__review-row { grid-template-columns: minmax(0, 1fr) auto; }
  .ui-stfc__review-label { grid-column: 1 / -1; font-size: 13px; }
  .ui-stfc__review-value { grid-column: 1; }
}

/* Touch screens: 16px fields (no zoom on iOS) and buttons of at least 40px */
@media (pointer: coarse) {
  .ui-stfc__input, .ui-stfc__tags { min-height: 42px; }
  .ui-stfc__input input { height: 40px; font-size: 16px; }
  .ui-stfc__tags-input { height: 32px; font-size: 16px; }
  .ui-stfc__chip { height: 30px; }
  .ui-stfc__chip-x { width: 24px; height: 24px; }
  .ui-stfc__primary, .ui-stfc__back, .ui-stfc__secondary { min-height: 40px; }
  .ui-stfc__step-btn { height: 32px; }
}

@keyframes ui-stfc-in-next { from { opacity: 0; transform: translateX(28px); } }
@keyframes ui-stfc-in-prev { from { opacity: 0; transform: translateX(-28px); } }
@keyframes ui-stfc-out-next { to { opacity: 0; transform: translateX(-28px); } }
@keyframes ui-stfc-out-prev { to { opacity: 0; transform: translateX(28px); } }
@keyframes ui-stfc-draw { to { stroke-dashoffset: 0; } }
@keyframes ui-stfc-msg { from { opacity: 0; transform: translateY(-3px); } }
@keyframes ui-stfc-label { from { opacity: 0; transform: translateY(4px); } }
@keyframes ui-stfc-pop { from { opacity: 0; transform: scale(0.82); } }
@keyframes ui-stfc-fold { from { width: var(--w); } to { width: 0; padding-left: 0; padding-right: 0; margin-right: -4px; opacity: 0; transform: scale(0.85); } }
@keyframes ui-stfc-spin { to { transform: rotate(360deg); } }
@keyframes ui-stfc-success { from { opacity: 0; transform: scale(0.4); } }
@keyframes ui-stfc-shake-a { 15% { transform: translateX(-6px); } 35% { transform: translateX(5px); } 55% { transform: translateX(-3px); } 75% { transform: translateX(2px); } }
@keyframes ui-stfc-shake-b { 15% { transform: translateX(-6px); } 35% { transform: translateX(5px); } 55% { transform: translateX(-3px); } 75% { transform: translateX(2px); } }

@media (prefers-reduced-motion: reduce) {
  .ui-stfc *, .ui-stfc *::after { animation-duration: 1ms !important; animation-delay: 0ms !important; transition-duration: 1ms !important; }
  .ui-stfc__tick path, .ui-stfc__success-tick path { stroke-dashoffset: 0; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-stfc {
  --ui-stfc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-stfc-strong: var(--aui-ink, #ffffff);
  --ui-stfc-text: var(--aui-muted, rgba(255, 255, 255, 0.64));
  --ui-stfc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-stfc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.3));
  --ui-stfc-surface: var(--aui-surface, #1c1c1e);
  --ui-stfc-line: var(--aui-border, rgba(255, 255, 255, 0.09));
  --ui-stfc-track: rgba(255, 255, 255, 0.1);
  --ui-stfc-chip: rgba(255, 255, 255, 0.08);
  --ui-stfc-chip-strong: rgba(255, 255, 255, 0.15);
  --ui-stfc-hover: rgba(255, 255, 255, 0.06);
  --ui-stfc-accent: var(--aui-blue, #4fa3ff);
  --ui-stfc-accent-wash: color-mix(in srgb, var(--aui-blue, #4fa3ff) 9%, var(--ui-stfc-surface));
  --ui-stfc-accent-soft: color-mix(in srgb, var(--aui-blue, #4fa3ff) 18%, var(--ui-stfc-surface));
  --ui-stfc-ok: var(--aui-green, #5fc88a);
  --ui-stfc-ok-wash: color-mix(in srgb, var(--aui-green, #5fc88a) 16%, var(--ui-stfc-surface));
  --ui-stfc-danger: var(--aui-danger, #ff8a7a);
  --ui-stfc-danger-edge: color-mix(in srgb, var(--aui-red, #ff6b5f) 55%, transparent);
  --ui-stfc-solid: var(--aui-primary, rgba(255, 255, 255, 0.92));
  --ui-stfc-solid-hover: rgba(255, 255, 255, 0.82);
  --ui-stfc-on-solid: var(--aui-on-primary, #161618);
  --ui-stfc-shadow: 0 0 0 0.5px var(--aui-border, rgba(255, 255, 255, 0.14)), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-stfc-shadow-hover: 0 0 0 0.5px var(--aui-border-strong, rgba(255, 255, 255, 0.2)), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-stfc-shadow-focus: 0 0 0 1px var(--aui-border-strong, rgba(255, 255, 255, 0.3)), 0 0 0 3.5px rgba(255, 255, 255, 0.05);
  --ui-stfc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
:where(.dark, [data-theme="dark"]) .ui-stfc__radio { box-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.24); }
`;
